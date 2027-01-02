import CryptoKit
import Foundation
import UIKit

final class ImageCache {
    static let shared = ImageCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let session: URLSession
    private let probeActor = MirrorProbeActor()

    private init() {
        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 90 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDirectory = caches.appendingPathComponent("KinoDropImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6.0
        config.timeoutIntervalForResource = 12.0
        config.httpMaximumConnectionsPerHost = 8
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
        ]
        session = URLSession(configuration: config)
    }

    func loadImage(from url: URL) async -> UIImage? {
        let tmdbSuffix = TMDBMirrorPool.extractImageSuffix(from: url)
        let cacheKey = tmdbSuffix.map { "tmdb://\($0)" } ?? url.absoluteString

        if let cached = memoryCache.object(forKey: cacheKey as NSString) {
            return cached
        }

        let diskURL = diskPath(for: cacheKey)
        if let data = try? Data(contentsOf: diskURL), let img = UIImage(data: data) {
            memoryCache.setObject(img, forKey: cacheKey as NSString)
            return img
        }

        // Non-TMDB URL: single fetch
        guard let suffix = tmdbSuffix else {
            return await fetchAndCache(url: url, cacheKey: cacheKey, diskURL: diskURL)
        }

        // If user explicitly configured a custom image proxy (not one of our built-in mirrors), try it first
        if !TMDBMirrorPool.isBuiltInImageURL(url) {
            if let img = await fetchAndCache(url: url, cacheKey: cacheKey, diskURL: diskURL) {
                return img
            }
        }

        let pool = TMDBMirrorPool.shared
        let preferDirect = url.host == "image.tmdb.org"

        // Fast path: use pinned working image mirror
        if !preferDirect, let pinned = pool.pinnedImageMirror, let candidate = URL(string: "\(pinned)\(suffix)") {
            if let img = await fetchAndCache(url: candidate, cacheKey: cacheKey, diskURL: diskURL) {
                pool.markImageSuccess(pinned)
                return img
            }
            pool.markImageFailure(pinned)
        }

        // Single-flight discovery of fastest working non-CF image mirror on cold start or failover
        let discoveredMirror = await probeActor.discoverMirror {
            await self.raceImageMirrors(suffix: suffix, preferDirect: preferDirect, cacheKey: cacheKey, diskURL: diskURL)
        }

        // If discovery already cached our target image, return it right away!
        if let cached = memoryCache.object(forKey: cacheKey as NSString) {
            return cached
        }

        // Try discovered mirror
        if let mirror = discoveredMirror, let candidate = URL(string: "\(mirror)\(suffix)") {
            if let img = await fetchAndCache(url: candidate, cacheKey: cacheKey, diskURL: diskURL) {
                pool.markImageSuccess(mirror)
                return img
            }
            pool.markImageFailure(mirror)
        }

        // Final failover pass across remaining mirrors for this image
        for mirror in pool.orderedImageMirrors(preferDirect: preferDirect) where mirror != discoveredMirror {
            if Task.isCancelled { return nil }
            guard let candidate = URL(string: "\(mirror)\(suffix)") else { continue }
            if let img = await fetchAndCache(url: candidate, cacheKey: cacheKey, diskURL: diskURL) {
                pool.markImageSuccess(mirror)
                return img
            }
            pool.markImageFailure(mirror)
        }

        return nil
    }

    private func raceImageMirrors(suffix: String, preferDirect: Bool, cacheKey: String, diskURL: URL) async -> String? {
        let pool = TMDBMirrorPool.shared
        let ordered = pool.orderedImageMirrors(preferDirect: preferDirect)
        let waves: [[String]] = stride(from: 0, to: ordered.count, by: 4).map {
            Array(ordered[$0..<min($0 + 4, ordered.count)])
        }

        for wave in waves {
            let winner: String? = await withTaskGroup(of: (String, UIImage, Data)?.self) { group in
                for mirror in wave {
                    guard let candidate = URL(string: "\(mirror)\(suffix)") else { continue }
                    group.addTask {
                        if let (img, data) = await self.fetchImageData(from: candidate) {
                            return (mirror, img, data)
                        }
                        pool.markImageFailure(mirror)
                        return nil
                    }
                }

                while let outcome = await group.next() {
                    if let (mirror, img, data) = outcome {
                        group.cancelAll()
                        pool.markImageSuccess(mirror)
                        self.memoryCache.setObject(img, forKey: cacheKey as NSString)
                        try? data.write(to: diskURL, options: .atomic)
                        return mirror
                    }
                }
                return nil
            }
            if let winner { return winner }
        }
        return nil
    }

    private func fetchAndCache(url: URL, cacheKey: String, diskURL: URL) async -> UIImage? {
        guard let (img, data) = await fetchImageData(from: url) else { return nil }
        memoryCache.setObject(img, forKey: cacheKey as NSString)
        try? data.write(to: diskURL, options: .atomic)
        return img
    }

    private func fetchImageData(from url: URL) async -> (UIImage, Data)? {
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard !data.isEmpty, let img = UIImage(data: data), img.size.width > 0 else {
                return nil
            }
            return (img, data)
        } catch {
            return nil
        }
    }

    private func diskPath(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(name)
    }
}

private actor MirrorProbeActor {
    private var inFlight: Task<String?, Never>?

    func discoverMirror(_ work: @escaping @Sendable () async -> String?) async -> String? {
        if let pinned = TMDBMirrorPool.shared.pinnedImageMirror {
            return pinned
        }
        if let existing = inFlight {
            return await existing.value
        }
        let task = Task<String?, Never> {
            await work()
        }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }
}
