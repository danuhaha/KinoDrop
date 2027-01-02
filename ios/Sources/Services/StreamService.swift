import Foundation
import UIKit

enum StreamError: LocalizedError {
    case missingServerURL
    case embeddedStartFailed(String)
    case unreachable(String)
    case unauthorized
    case missingMagnet
    case noSeeders
    case externalNeedsRemoteServer
    case playerNotInstalled(String)

    var errorDescription: String? {
        switch self {
        case .missingServerURL:
            return "Укажите адрес внешнего TorrServer в Настройках или включите встроенный сервер."
        case .embeddedStartFailed(let msg):
            return "Не удалось запустить встроенный TorrServer: \(msg)"
        case .unreachable(let msg):
            return "TorrServer недоступен: \(msg)"
        case .unauthorized:
            return "Неверный логин или пароль TorrServer (HTTP 401)."
        case .missingMagnet:
            return "У этой раздачи нет magnet-ссылки."
        case .noSeeders:
            return "Сиды этой раздачи не отвечают. Выберите другую раздачу (лучше Rutor или с большим числом сидов)."
        case .externalNeedsRemoteServer:
            return "Внешние плееры не работают со встроенным TorrServer (iOS останавливает фоновый сервер). Используйте встроенный плеер или укажите внешний TorrServer."
        case .playerNotInstalled(let name):
            return "Плеер \(name) не установлен на устройстве. Установите его из App Store или выберите встроенный плеер."
        }
    }
}

struct TorrServerFileStat: Decodable, Hashable, Identifiable {
    let id: Int
    let path: String
    let length: Int64
}

struct TorrServerTorrentStatus: Decodable {
    let hash: String?
    let title: String?
    let stat: Int?
    let statString: String?
    let fileStats: [TorrServerFileStat]?
    let totalPeers: Int?
    let activePeers: Int?
    let connectedSeeders: Int?
    let preloadedBytes: Int64?
    let downloadSpeed: Double?

    enum CodingKeys: String, CodingKey {
        case hash, title, stat
        case statString = "stat_string"
        case fileStats = "file_stats"
        case totalPeers = "total_peers"
        case activePeers = "active_peers"
        case connectedSeeders = "connected_seeders"
        case preloadedBytes = "preloaded_bytes"
        case downloadSpeed = "download_speed"
    }
}

enum StreamLaunchResult {
    case builtIn(ActivePlaybackSession)
    case external(URL)
}

@MainActor
final class StreamService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config)
    }

    func activeBaseURL(settings: AppSettings, onStatus: ((String) -> Void)? = nil) async throws -> (base: String, isLocal: Bool) {
        switch settings.torrServerMode {
        case .embedded:
            let localBase = try await EmbeddedTorrServer.shared.ensureRunning(
                port: settings.torrServerLocalPort,
                cacheMB: settings.torrServerCacheMB,
                onStatus: onStatus
            )
            return (localBase, true)
        case .remote:
            return (try normalizedRemoteBaseURL(settings: settings), false)
        }
    }

    func normalizedRemoteBaseURL(settings: AppSettings) throws -> String {
        var raw = settings.torrServerUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw StreamError.missingServerURL }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "https://\(raw)"
        }
        while raw.hasSuffix("/") { raw.removeLast() }
        return raw
    }

    func testConnection(settings: AppSettings) async -> Result<String, Error> {
        do {
            let (base, isLocal) = try await activeBaseURL(settings: settings)
            guard let url = URL(string: "\(base)/echo") else { throw StreamError.missingServerURL }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            if !isLocal { applyAuth(to: &req, settings: settings) }

            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse {
                if http.statusCode == 401 { throw StreamError.unauthorized }
                guard (200...299).contains(http.statusCode) else {
                    throw StreamError.unreachable("HTTP \(http.statusCode)")
                }
            }
            let ver = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "OK"
            return .success(isLocal ? "Встроенный работает · \(ver)" : "Подключено · \(ver)")
        } catch {
            return .failure(error)
        }
    }

    /// Fetches torrent file list directly via embedded/remote TorrServer (BitTorrent DHT/trackers) — works without VPN!
    func inspectFiles(release: TorrentRelease, settings: AppSettings) async throws -> InspectedTorrent? {
        guard let link = release.magnetUri ?? release.torrentLink, !link.isEmpty else {
            return nil
        }

        let (base, isLocal) = try await activeBaseURL(settings: settings)
        var resolvedHash = TorrentFileInspector.extractInfoHash(from: link)?.lowercased()

        let addResp = try await postTorrentAction(
            baseURL: base,
            isLocal: isLocal,
            payload: [
                "action": "add",
                "link": link,
                "title": release.title,
                "save_to_db": false
            ],
            settings: settings
        )

        if let h = addResp.hash, !h.isEmpty {
            resolvedHash = h
        }

        var stats = addResp.fileStats ?? []
        if stats.isEmpty, let h = resolvedHash {
            for _ in 0..<32 {
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { break }
                if let got = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "get", "hash": h], settings: settings),
                   let fs = got.fileStats, !fs.isEmpty {
                    stats = fs
                    break
                }
            }
        }

        if stats.isEmpty {
            if let h = resolvedHash {
                _ = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "drop", "hash": h], settings: settings)
            }
            return nil
        }

        return TorrentFileInspector.shared.buildInspectedTorrent(
            infoHash: resolvedHash ?? release.id,
            rootName: addResp.title ?? release.title,
            fileStats: stats.map { ($0.id, $0.path, $0.length) }
        )
    }

    /// Resolves torrent stream on either Embedded or Remote TorrServer.
    /// Returns `.builtIn(session)` for our native libmpv Liquid Glass player (always used for embedded TorrServer),
    /// or launches an external player when Remote TorrServer + external player is chosen!
    func prepareAndLaunch(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        selectionLabel: String? = nil,
        resumePosition: Double = 0,
        settings: AppSettings,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> StreamLaunchResult {
        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else { throw StreamError.missingMagnet }

        let (base, isLocal) = try await activeBaseURL(settings: settings, onStatus: onStatus)
        let useBuiltInPlayer = isLocal || settings.player == .builtin

        onStatus?(isLocal ? "Добавляем торрент…" : "Подключаемся к TorrServer…")

        let poster = TMDBService.imageURL(path: mediaItem?.posterPath, size: "w342", settings: settings)?.absoluteString ?? ""
        let title = mediaItem?.title ?? release.title

        var resolvedHash: String? = TorrentFileInspector.extractInfoHash(from: link)?.lowercased()
        var resolvedIndexOneBased: Int = (fileIndexZeroBased ?? 0) + 1
        var resolvedFileName: String = preferredFileName ?? "video.mkv"

        let addResp = try await postTorrentAction(
            baseURL: base,
            isLocal: isLocal,
            payload: [
                "action": "add",
                "link": link,
                "title": title,
                "poster": poster,
                "save_to_db": false
            ],
            settings: settings
        )

        if let h = addResp.hash, !h.isEmpty { resolvedHash = h }
        var stats = addResp.fileStats ?? []

        // 1. Wait for torrent metadata (up to ~14s for embedded DHT/trackers)
        if stats.isEmpty, let h = resolvedHash {
            onStatus?("Загружаем метаданные…")
            for _ in 0..<28 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if let got = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "get", "hash": h], settings: settings) {
                    if let fs = got.fileStats, !fs.isEmpty {
                        stats = fs
                        break
                    }
                    let peers = got.totalPeers ?? 0
                    if peers > 0 {
                        onStatus?("Ищем сидов… (\(peers) пиров)")
                    }
                }
            }
        }

        if stats.isEmpty {
            if let h = resolvedHash {
                _ = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "drop", "hash": h], settings: settings)
            }
            throw StreamError.noSeeders
        }

        // Resolve video file list and target file
        let videoExts: Set<String> = ["mkv", "mp4", "avi", "mov", "m4v", "ts", "webm", "m2ts"]
        let videoStats = stats.filter { videoExts.contains(($0.path as NSString).pathExtension.lowercased()) }
        let candidateStats = videoStats.isEmpty ? stats : videoStats

        if let wantedName = preferredFileName?.lowercased(),
           let match = stats.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == wantedName }) {
            resolvedIndexOneBased = match.id
            resolvedFileName = (match.path as NSString).lastPathComponent
        } else if let idx0 = fileIndexZeroBased,
                  let exact = stats.first(where: { $0.id == idx0 + 1 }) {
            resolvedIndexOneBased = exact.id
            resolvedFileName = (exact.path as NSString).lastPathComponent
        } else if let best = candidateStats.max(by: { $0.length < $1.length }) {
            resolvedIndexOneBased = best.id
            resolvedFileName = (best.path as NSString).lastPathComponent
        }

        let linkParam = resolvedHash ?? link

        // 2. Short preload verification so we confirm live seeders & warm RAM cache before presenting player
        if let h = resolvedHash {
            onStatus?("Буферизация…")
            var preComps = URLComponents(string: "\(base)/stream")
            preComps?.queryItems = [
                URLQueryItem(name: "link", value: h),
                URLQueryItem(name: "index", value: "\(resolvedIndexOneBased)"),
                URLQueryItem(name: "preload", value: nil)
            ]
            let preloadTask: Task<Void, Never>? = preComps?.url.map { preloadURL in
                Task { [weak self] in
                    guard let self else { return }
                    var req = URLRequest(url: preloadURL)
                    req.timeoutInterval = 14
                    if !isLocal { self.applyAuth(to: &req, settings: settings) }
                    _ = try? await self.session.data(for: req)
                }
            }

            var hasData = false
            for _ in 0..<18 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if let got = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "get", "hash": h], settings: settings) {
                    let bytes = got.preloadedBytes ?? 0
                    let speed = got.downloadSpeed ?? 0
                    let seeders = got.connectedSeeders ?? 0
                    let peers = got.totalPeers ?? 0

                    if bytes >= 192 * 1024 || speed > 45_000 {
                        let mbps = (speed * 8.0) / 1_000_000.0
                        if mbps >= 0.5 {
                            onStatus?(String(format: "Запуск плеера · %.0f Мбит/с", mbps))
                        } else {
                            onStatus?("Открываем плеер…")
                        }
                        hasData = true
                        break
                    } else if seeders > 0 {
                        onStatus?("Буферизация… (\(seeders) сид.)")
                    } else if peers > 0 {
                        onStatus?("Ждём ответа сидов… (\(peers) пиров)")
                    }
                }
            }
            preloadTask?.cancel()

            if !hasData {
                _ = try? await postTorrentAction(baseURL: base, isLocal: isLocal, payload: ["action": "drop", "hash": h], settings: settings)
                throw StreamError.noSeeders
            }
        }

        // Build stream URLs using clean ASCII filename (preserving extension) so Cyrillic/brackets never break Gin/FFmpeg HTTP parsing
        func makeStreamURL(fileName: String, oneBasedIndex: Int) -> URL? {
            let ext = (fileName as NSString).pathExtension.lowercased()
            let cleanExt = (ext.isEmpty || ext.count > 6 || !ext.allSatisfy(\.isASCII)) ? "mkv" : ext
            var comps = URLComponents(string: "\(base)/stream/video.\(cleanExt)")
            comps?.queryItems = [
                URLQueryItem(name: "link", value: linkParam),
                URLQueryItem(name: "index", value: "\(oneBasedIndex)"),
                URLQueryItem(name: "play", value: nil)
            ]
            guard let rawURL = comps?.url else { return nil }
            return isLocal ? rawURL : injectAuthIfNeeded(url: rawURL, settings: settings)
        }

        guard let mainStreamURL = makeStreamURL(fileName: resolvedFileName, oneBasedIndex: resolvedIndexOneBased) else {
            throw StreamError.missingMagnet
        }

        if !useBuiltInPlayer {
            try await openInExternalPlayer(streamURL: mainStreamURL, player: settings.player)
            return .external(mainStreamURL)
        }

        // Build sorted episode queue for built-in player (Next/Prev episode right inside player!)
        let sortedCandidates = candidateStats.sorted { a, b in
            a.path.localizedStandardCompare(b.path) == .orderedAscending
        }
        let queue: [PlayerQueueItem] = sortedCandidates.compactMap { stat in
            let fname = (stat.path as NSString).lastPathComponent
            guard let url = makeStreamURL(fileName: fname, oneBasedIndex: stat.id) else { return nil }
            let parsed = Self.parseSeasonEpisode(from: stat.path)
            let badge: String? = {
                if let s = parsed.season, let e = parsed.episode {
                    return String(format: "S%02dE%02d", s, e)
                } else if let e = parsed.episode {
                    return String(format: "E%02d", e)
                }
                return nil
            }()
            let cleanTitle = (fname as NSString).deletingPathExtension
                .replacingOccurrences(of: ".", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            return PlayerQueueItem(
                id: stat.id,
                fileIndexZero: max(0, stat.id - 1),
                fileName: fname,
                title: cleanTitle,
                badge: badge,
                streamURL: url,
                seasonNumber: parsed.season,
                episodeNumber: parsed.episode
            )
        }

        let currentIdx = queue.firstIndex(where: { $0.id == resolvedIndexOneBased }) ?? 0

        var qualityParts: [String] = []
        if release.resolution != .unknown { qualityParts.append(release.resolution.label) }
        if release.isDolbyVision { qualityParts.append("Dolby Vision") }
        else if release.isHDR { qualityParts.append("HDR") }
        if let codec = release.videoCodec { qualityParts.append(codec) }

        let subtitleText: String? = {
            if let lbl = selectionLabel, !lbl.isEmpty, lbl != "Онлайн" { return lbl }
            if queue.count > 1, let badge = queue[safe: currentIdx]?.badge { return badge }
            return nil
        }()

        let playbackSession = ActivePlaybackSession(
            title: title,
            subtitle: subtitleText,
            qualityBadge: qualityParts.isEmpty ? nil : qualityParts.joined(separator: " · "),
            streamURL: mainStreamURL,
            torrentHash: resolvedHash,
            torrServerBaseURL: base,
            isLocalTorrServer: isLocal,
            mediaItem: mediaItem,
            release: release,
            queue: queue,
            currentQueueIndex: currentIdx,
            resumePosition: resumePosition
        )

        return .builtIn(playbackSession)
    }

    func playPlaylist(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        settings: AppSettings,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> StreamLaunchResult {
        if settings.torrServerMode == .embedded || settings.player == .builtin {
            // For built-in player, launching the first file already populates the full episode queue!
            return try await prepareAndLaunch(
                release: release,
                mediaItem: mediaItem,
                fileIndexZeroBased: 0,
                settings: settings,
                onStatus: onStatus
            )
        }

        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else { throw StreamError.missingMagnet }

        let base = try normalizedRemoteBaseURL(settings: settings)
        onStatus?("Готовим плейлист…")

        let hashOrLink = TorrentFileInspector.extractInfoHash(from: link)?.lowercased() ?? link
        _ = try await postTorrentAction(
            baseURL: base,
            isLocal: false,
            payload: [
                "action": "add",
                "link": link,
                "title": mediaItem?.title ?? release.title,
                "save_to_db": false
            ],
            settings: settings
        )

        var comps = URLComponents(string: "\(base)/stream/playlist.m3u")
        comps?.queryItems = [
            URLQueryItem(name: "link", value: hashOrLink),
            URLQueryItem(name: "m3u", value: nil)
        ]
        guard let m3uURL = comps?.url else { throw StreamError.missingMagnet }
        let authedURL = injectAuthIfNeeded(url: m3uURL, settings: settings)
        try await openInExternalPlayer(streamURL: authedURL, player: settings.player)
        return .external(authedURL)
    }

    func copyStreamURL(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        settings: AppSettings
    ) async throws -> URL {
        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else { throw StreamError.missingMagnet }
        let (base, isLocal) = try await activeBaseURL(settings: settings)
        let hash = TorrentFileInspector.extractInfoHash(from: link)?.lowercased() ?? link
        let safeFile = (preferredFileName ?? "video.mkv").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "video.mkv"
        var comps = URLComponents(string: "\(base)/stream/\(safeFile)")
        comps?.queryItems = [
            URLQueryItem(name: "link", value: hash),
            URLQueryItem(name: "index", value: "\((fileIndexZeroBased ?? 0) + 1)"),
            URLQueryItem(name: "play", value: nil)
        ]
        guard let url = comps?.url else { throw StreamError.missingMagnet }
        let finalURL = isLocal ? url : injectAuthIfNeeded(url: url, settings: settings)
        UIPasteboard.general.string = finalURL.absoluteString
        return finalURL
    }

    // MARK: - Live Player Telemetry & Cleanup

    func fetchLiveStats(baseURL: String, isLocal: Bool, hash: String, settings: AppSettings) async -> LiveTorrentStats? {
        guard let got = try? await postTorrentAction(
            baseURL: baseURL,
            isLocal: isLocal,
            payload: ["action": "get", "hash": hash],
            settings: settings
        ) else { return nil }
        return LiveTorrentStats(
            downloadSpeedBytesPerSec: got.downloadSpeed ?? 0,
            connectedSeeders: got.connectedSeeders ?? 0,
            totalPeers: got.totalPeers ?? 0,
            preloadedBytes: got.preloadedBytes ?? 0
        )
    }

    func dropTorrent(baseURL: String, isLocal: Bool, hash: String, settings: AppSettings) async {
        _ = try? await postTorrentAction(
            baseURL: baseURL,
            isLocal: isLocal,
            payload: ["action": "drop", "hash": hash],
            settings: settings
        )
    }

    // MARK: - External iOS/iPadOS Player URL Schemes

    private func openInExternalPlayer(streamURL: URL, player: IOSPlayerChoice) async throws {
        let raw = streamURL.absoluteString
        let targetURL: URL?

        var queryAllowed = CharacterSet.urlQueryAllowed
        queryAllowed.remove(charactersIn: "&+=?/@:")
        let encoded = raw.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? raw

        switch player {
        case .builtin:
            return
        case .outplayer:
            let stripped: String
            if raw.lowercased().hasPrefix("https://") {
                stripped = String(raw.dropFirst("https://".count))
            } else if raw.lowercased().hasPrefix("http://") {
                stripped = String(raw.dropFirst("http://".count))
            } else {
                stripped = raw
            }
            targetURL = URL(string: "outplayer://\(stripped)")
        case .vlc:
            targetURL = URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encoded)")
        case .infuse:
            targetURL = URL(string: "infuse://x-callback-url/play?url=\(encoded)")
        case .senplayer:
            targetURL = URL(string: "SenPlayer://x-callback-url/play?url=\(encoded)")
        case .vidhub:
            targetURL = URL(string: "open-vidhub://x-callback-url/open?url=\(encoded)")
        }

        guard let launchURL = targetURL else { throw StreamError.missingMagnet }
        let opened = await UIApplication.shared.open(launchURL)
        if !opened {
            throw StreamError.playerNotInstalled(player.rawValue)
        }
    }

    // MARK: - Helpers

    private func postTorrentAction(baseURL: String, isLocal: Bool, payload: [String: Any], settings: AppSettings) async throws -> TorrServerTorrentStatus {
        guard let url = URL(string: "\(baseURL)/torrents") else {
            throw StreamError.missingServerURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !isLocal { applyAuth(to: &req, settings: settings) }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw StreamError.unreachable(error.localizedDescription)
        }

        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 401 { throw StreamError.unauthorized }
            if !(200...299).contains(http.statusCode) {
                throw StreamError.unreachable("HTTP \(http.statusCode)")
            }
        }
        return try JSONDecoder().decode(TorrServerTorrentStatus.self, from: data)
    }

    private func applyAuth(to req: inout URLRequest, settings: AppSettings) {
        guard !settings.torrServerUsername.isEmpty else { return }
        let raw = "\(settings.torrServerUsername):\(settings.torrServerPassword)"
        if let encoded = raw.data(using: .utf8)?.base64EncodedString() {
            req.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
        }
    }

    private func injectAuthIfNeeded(url: URL, settings: AppSettings) -> URL {
        guard !settings.torrServerUsername.isEmpty,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        comps.user = settings.torrServerUsername
        comps.password = settings.torrServerPassword
        return comps.url ?? url
    }

    private static func parseSeasonEpisode(from path: String) -> (season: Int?, episode: Int?) {
        let ns = path as NSString
        let range = NSRange(location: 0, length: ns.length)
        if let rx = try? NSRegularExpression(pattern: #"(?i)S(\d{1,2})[\s._-]*E(\d{1,3})"#),
           let m = rx.firstMatch(in: path, range: range), m.numberOfRanges >= 3 {
            let s = Int(ns.substring(with: m.range(at: 1)))
            let e = Int(ns.substring(with: m.range(at: 2)))
            return (s, e)
        }
        if let rx = try? NSRegularExpression(pattern: #"(?i)(?:E|EP|Episode|Серия)[\s._-]*(\d{1,3})"#),
           let m = rx.firstMatch(in: path, range: range), m.numberOfRanges >= 2 {
            return (nil, Int(ns.substring(with: m.range(at: 1))))
        }
        return (nil, nil)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
