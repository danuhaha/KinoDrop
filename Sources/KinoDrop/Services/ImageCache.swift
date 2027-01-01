import AppKit
import CryptoKit
import Foundation

final class ImageCache {
    static let shared = ImageCache()

    private let memoryCache = NSCache<NSURL, NSImage>()
    private let diskDirectory: URL
    private let session: URLSession

    private init() {
        memoryCache.countLimit = 250
        memoryCache.totalCostLimit = 120 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDirectory = caches.appendingPathComponent("KinoDrop/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: config)
    }

    func loadImage(from url: URL) async -> NSImage? {
        if let cached = memoryCache.object(forKey: url as NSURL) {
            return cached
        }

        let diskURL = diskPath(for: url)
        if let data = try? Data(contentsOf: diskURL), let img = NSImage(data: data) {
            memoryCache.setObject(img, forKey: url as NSURL)
            return img
        }

        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard let img = NSImage(data: data) else { return nil }
            memoryCache.setObject(img, forKey: url as NSURL)
            try? data.write(to: diskURL, options: .atomic)
            return img
        } catch {
            return nil
        }
    }

    private func diskPath(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(name)
    }
}
