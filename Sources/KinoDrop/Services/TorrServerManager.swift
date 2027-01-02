import AppKit
import Darwin
import Foundation

enum TorrServerError: LocalizedError {
    case missingRemoteURL
    case downloadFailed(String)
    case startFailed(String)
    case unreachable(String)
    case missingMagnet
    case noSeeders
    case playerNotFound(String)

    var errorDescription: String? {
        switch self {
        case .missingRemoteURL:
            return L10n.t("Укажите адрес вашего TorrServer в Настройках или переключитесь на встроенный локальный сервер.", "Enter your TorrServer URL in Settings or switch to the built-in local server.")
        case .downloadFailed(let msg):
            return L10n.t("Не удалось скачать TorrServer: \(msg)", "Failed to download TorrServer: \(msg)")
        case .startFailed(let msg):
            return L10n.t("Не удалось запустить локальный TorrServer: \(msg)", "Failed to start local TorrServer: \(msg)")
        case .unreachable(let msg):
            return L10n.t("TorrServer не отвечает: \(msg)", "TorrServer is unreachable: \(msg)")
        case .missingMagnet:
            return L10n.t("У этой раздачи нет magnet-ссылки для стриминга.", "This release has no magnet link for streaming.")
        case .noSeeders:
            return L10n.t("Сиды этой раздачи не отвечают. Выберите другую раздачу (лучше Rutor или с большим числом сидов).", "Seeders are not responding for this release. Try another release with more seeders.")
        case .playerNotFound(let msg):
            return L10n.t("Не удалось открыть видеоплеер: \(msg)", "Failed to open video player: \(msg)")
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

@MainActor
final class TorrServerManager: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var isDownloadingBinary: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var serverVersion: String?
    @Published var statusText: String = L10n.t("Остановлен", "Stopped")
    /// Kept true when user hands off a selective episode HTTP download to an external download manager (like FDM)
    /// so closing KinoDrop doesn't cut off the active download in FDM!
    var keepAliveForExternalDownloads: Bool = false

    private var process: Process?
    private let torrDir: URL
    let downloadedBinaryURL: URL
    private let session: URLSession

    #if arch(arm64)
    private let assetName = "TorrServer-darwin-arm64"
    #else
    private let assetName = "TorrServer-darwin-amd64"
    #endif

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.torrDir = appSupport.appendingPathComponent("KinoDrop/TorrServer", isDirectory: true)
        try? FileManager.default.createDirectory(at: torrDir, withIntermediateDirectories: true)
        self.downloadedBinaryURL = torrDir.appendingPathComponent("TorrServer")

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: config)
    }

    /// Prefers the TorrServer binary embedded inside KinoDrop.app/Contents/Resources/TorrServer (zero download for friends!),
    /// falling back to ~/Library/Application Support/KinoDrop/TorrServer/TorrServer.
    var bundledBinaryURL: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("TorrServer"),
              FileManager.default.isExecutableFile(atPath: url.path) else {
            return nil
        }
        return url
    }

    var binaryURL: URL {
        bundledBinaryURL ?? downloadedBinaryURL
    }

    var isBinaryInstalled: Bool {
        bundledBinaryURL != nil || FileManager.default.isExecutableFile(atPath: downloadedBinaryURL.path)
    }

    static func autoDetectPlayerPath() -> String {
        let candidates = [
            "/Applications/IINA.app",
            "/Applications/VLC.app",
            "/Applications/Infuse.app",
            "/Applications/Movist Pro.app",
            "/Applications/Movist.app",
            "/Applications/Elmedia Player.app"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return path
        }
        return ""
    }

    func activeBaseURL(settings: AppSettings) throws -> String {
        switch settings.torrServerMode {
        case .local:
            let port = (1024...65535).contains(settings.torrServerLocalPort) ? settings.torrServerLocalPort : 8090
            return "http://127.0.0.1:\(port)"
        case .remote:
            var raw = settings.torrServerRemoteUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { throw TorrServerError.missingRemoteURL }
            if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
                raw = "http://\(raw)"
            }
            while raw.hasSuffix("/") { raw.removeLast() }
            return raw
        }
    }

    // MARK: - Lifecycle

    func ensureReady(settings: AppSettings, onStatus: ((String) -> Void)? = nil) async throws -> String {
        let baseURL = try activeBaseURL(settings: settings)

        // 1. Check if TorrServer is already up (local or remote!)
        if let ver = await ping(baseURL: baseURL, settings: settings) {
            isRunning = true
            serverVersion = ver
            statusText = L10n.t("Работает (\(ver))", "Running (\(ver))", lang: settings.language)
            return baseURL
        }

        if settings.torrServerMode == .remote {
            isRunning = false
            throw TorrServerError.unreachable(baseURL)
        }

        // 2. Local mode: download binary automatically if missing
        if !isBinaryInstalled {
            onStatus?(L10n.t("Скачиваем TorrServer для Mac (~60 МБ)...", "Downloading TorrServer for Mac (~60 MB)...", lang: settings.language))
            try await downloadLatestBinary()
        }

        // 3. Start local TorrServer process
        onStatus?(L10n.t("Запускаем встроенный TorrServer...", "Starting built-in TorrServer...", lang: settings.language))
        try startLocalProcess(settings: settings)

        // 4. Wait up to 8 seconds for /echo
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if let ver = await ping(baseURL: baseURL, settings: settings) {
                isRunning = true
                serverVersion = ver
                statusText = L10n.t("Запущен (\(ver))", "Started (\(ver))", lang: settings.language)
                return baseURL
            }
        }

        throw TorrServerError.startFailed(L10n.t("Сервер не ответил на \(baseURL)/echo", "Server did not respond at \(baseURL)/echo", lang: settings.language))
    }

    func ping(baseURL: String, settings: AppSettings) async -> String? {
        guard let url = URL(string: "\(baseURL)/echo") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        applyAuth(to: &req, settings: settings)
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "OK"
                return text.isEmpty ? "OK" : text
            }
        } catch {}
        return nil
    }

    func stopLocalProcess() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        isRunning = false
        statusText = L10n.t("Остановлен", "Stopped")
    }

    /// Called when KinoDrop quits:
    /// - If no active TCP stream/download is connected to local TorrServer right now -> stops it immediately.
    /// - If Free Download Manager or IINA is actively downloading/streaming -> leaves it running and spawns a tiny
    ///   watchdog that automatically stops TorrServer ~30 seconds after all transfers finish (unless KinoDrop reopens).
    func handleAppTermination(settings: AppSettings) {
        guard settings.torrServerMode == .local else { return }
        let port = (1024...65535).contains(settings.torrServerLocalPort) ? settings.torrServerLocalPort : 8090

        // Check if any client (FDM / IINA) currently has an ESTABLISHED connection to TorrServer
        let hasActiveConnection = Self.hasActiveConnections(onPort: port)
        if !hasActiveConnection && !keepAliveForExternalDownloads {
            stopLocalProcess()
            return
        }

        // Spawn tiny detached watchdog to terminate TorrServer once idle for 30s and KinoDrop is not running
        let script = """
        IDLE=0
        sleep 5
        while true; do
          if pgrep -x KinoDrop >/dev/null 2>&1; then
            exit 0
          fi
          CONN=$(lsof -nP -iTCP:\(port) -sTCP:ESTABLISHED 2>/dev/null | grep -c ESTABLISHED || true)
          if [ "$CONN" -gt 0 ]; then
            IDLE=0
          else
            IDLE=$((IDLE + 1))
            if [ "$IDLE" -ge 3 ]; then
              pkill -f "KinoDrop.*TorrServer" 2>/dev/null || true
              exit 0
            fi
          fi
          sleep 10
        done
        """

        let watchdog = Process()
        watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
        watchdog.arguments = ["-c", script]
        watchdog.standardOutput = FileHandle.nullDevice
        watchdog.standardError = FileHandle.nullDevice
        try? watchdog.run()
    }

    private static func hasActiveConnections(onPort port: Int) -> Bool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            return output.contains("ESTABLISHED")
        } catch {
            return false
        }
    }

    func downloadLatestBinary() async throws {
        isDownloadingBinary = true
        downloadProgress = 0.05
        statusText = L10n.t("Загрузка TorrServer...", "Downloading TorrServer...")
        defer { isDownloadingBinary = false }

        // Resolve latest release download URL from GitHub
        let releaseURL = URL(string: "https://api.github.com/repos/YouROK/TorrServer/releases/latest")!
        var req = URLRequest(url: releaseURL)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let downloadURL: URL
        do {
            let (metaData, _) = try await session.data(for: req)
            if let json = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
               let assets = json["assets"] as? [[String: Any]],
               let match = assets.first(where: { ($0["name"] as? String) == assetName }),
               let urlStr = match["browser_download_url"] as? String,
               let resolved = URL(string: urlStr) {
                downloadURL = resolved
            } else {
                downloadURL = URL(string: "https://github.com/YouROK/TorrServer/releases/latest/download/\(assetName)")!
            }
        } catch {
            downloadURL = URL(string: "https://github.com/YouROK/TorrServer/releases/latest/download/\(assetName)")!
        }

        downloadProgress = 0.15

        let (tempURL, response): (URL, URLResponse)
        do {
            let dlConfig = URLSessionConfiguration.default
            dlConfig.timeoutIntervalForRequest = 30
            dlConfig.timeoutIntervalForResource = 300
            let dlSession = URLSession(configuration: dlConfig)
            (tempURL, response) = try await dlSession.download(from: downloadURL)
        } catch {
            throw TorrServerError.downloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TorrServerError.downloadFailed("HTTP \(http.statusCode)")
        }

        downloadProgress = 0.9
        try? FileManager.default.removeItem(at: downloadedBinaryURL)
        try FileManager.default.moveItem(at: tempURL, to: downloadedBinaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: downloadedBinaryURL.path)

        // Remove quarantine attribute if any so macOS launches cleanly
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", downloadedBinaryURL.path]
        try? xattr.run()
        xattr.waitUntilExit()

        downloadProgress = 1.0
        statusText = L10n.t("Установлен", "Installed")
    }

    private func startLocalProcess(settings: AppSettings) throws {
        stopLocalProcess()

        let port = (1024...65535).contains(settings.torrServerLocalPort) ? settings.torrServerLocalPort : 8090
        let proc = Process()
        proc.executableURL = binaryURL

        var args = [
            "-p", "\(port)",
            "-i", "127.0.0.1",
            "-d", torrDir.path
        ]

        // Bind BitTorrent peer traffic to local Wi-Fi IPv4 when available & enabled
        if settings.torrServerBindWifiIP, let wifiIP = Self.primaryWifiIPv4() {
            args.append(contentsOf: ["--torrentaddr", "\(wifiIP):0"])
        }

        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.isRunning = false
                self?.statusText = L10n.t("Остановлен", "Stopped")
            }
        }

        do {
            try proc.run()
            self.process = proc
        } catch {
            throw TorrServerError.startFailed(error.localizedDescription)
        }
    }

    // MARK: - Streaming & File Resolution

    /// Fetches torrent file list directly via TorrServer (BitTorrent DHT/trackers) — works without VPN even when itorrents.org is blocked!
    func inspectFiles(release: TorrentRelease, settings: AppSettings) async throws -> InspectedTorrent? {
        guard let link = release.magnetUri ?? release.torrentLink, !link.isEmpty else {
            return nil
        }

        let baseURL = try await ensureReady(settings: settings)
        var resolvedHash = TorrentFileInspector.extractInfoHash(from: link)?.lowercased()

        let addResp = try await postTorrentAction(
            baseURL: baseURL,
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
                if let got = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "get", "hash": h], settings: settings),
                   let fs = got.fileStats, !fs.isEmpty {
                    stats = fs
                    break
                }
            }
        }

        if stats.isEmpty {
            if let h = resolvedHash {
                _ = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "drop", "hash": h], settings: settings)
            }
            return nil
        }

        return TorrentFileInspector.shared.buildInspectedTorrent(
            infoHash: resolvedHash ?? release.id,
            rootName: addResp.title ?? release.title,
            fileStats: stats.map { ($0.id, $0.path, $0.length) }
        )
    }

    /// Adds torrent to TorrServer, resolves exact 1-based file index (matching optional 0-based BEP53 index or filename),
    /// and returns a ready HTTP stream URL + opens it in IINA (or chosen video player)!
    func streamInPlayer(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        displayTitle: String? = nil,
        settings: AppSettings,
        onStatus: ((String) -> Void)? = nil
    ) async throws {
        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else {
            throw TorrServerError.missingMagnet
        }

        let baseURL = try await ensureReady(settings: settings, onStatus: onStatus)

        onStatus?(L10n.t("Подготавливаем поток…", "Preparing stream…", lang: settings.language))
        let poster = TMDBService.imageURL(path: mediaItem?.posterPath, size: "w342", settings: settings)?.absoluteString ?? ""
        let title = displayTitle ?? mediaItem?.title ?? release.title

        // Add torrent to TorrServer (non-persistent save_to_db = false so DB stays clean)
        var resolvedHash: String? = TorrentFileInspector.extractInfoHash(from: link)?.lowercased()
        var resolvedIndexOneBased: Int = (fileIndexZeroBased ?? 0) + 1
        var resolvedFileName: String = preferredFileName ?? "video.mkv"

        let addResp = try await postTorrentAction(
            baseURL: baseURL,
            payload: [
                "action": "add",
                "link": link,
                "title": title,
                "poster": poster,
                "save_to_db": false
            ],
            settings: settings
        )

        if let h = addResp.hash, !h.isEmpty {
            resolvedHash = h
        }

        // 1. Wait for torrent metadata with live peer status
        var stats = addResp.fileStats ?? []
        if stats.isEmpty, let h = resolvedHash {
            onStatus?(L10n.t("Загружаем метаданные…", "Loading metadata…", lang: settings.language))
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if let got = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "get", "hash": h], settings: settings) {
                    if let fs = got.fileStats, !fs.isEmpty {
                        stats = fs
                        break
                    }
                    let peers = got.totalPeers ?? 0
                    if peers > 0 {
                        onStatus?(L10n.t("Ищем сидов… (\(peers) пиров)", "Finding seeders… (\(peers) peers)", lang: settings.language))
                    }
                }
            }
        }

        if stats.isEmpty {
            if let h = resolvedHash {
                _ = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "drop", "hash": h], settings: settings)
            }
            throw TorrServerError.noSeeders
        }

        // Match by exact filename first, then by largest video file if no specific episode was requested
        if let wantedName = preferredFileName?.lowercased(),
           let match = stats.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == wantedName }) {
            resolvedIndexOneBased = match.id
            resolvedFileName = (match.path as NSString).lastPathComponent
        } else if let idx0 = fileIndexZeroBased {
            if let exact = stats.first(where: { $0.id == idx0 + 1 }) {
                resolvedIndexOneBased = exact.id
                resolvedFileName = (exact.path as NSString).lastPathComponent
            }
        } else {
            let videoExts: Set<String> = ["mkv", "mp4", "avi", "mov", "m4v", "ts", "webm"]
            let videos = stats.filter { videoExts.contains(($0.path as NSString).pathExtension.lowercased()) }
            if let best = (videos.isEmpty ? stats : videos).max(by: { $0.length < $1.length }) {
                resolvedIndexOneBased = best.id
                resolvedFileName = (best.path as NSString).lastPathComponent
            }
        }

        // 2. Short preload warm-up & live seeder verification before launching external player
        if let h = resolvedHash {
            onStatus?(L10n.t("Буферизация…", "Buffering…", lang: settings.language))
            var preComps = URLComponents(string: "\(baseURL)/stream")
            preComps?.queryItems = [
                URLQueryItem(name: "link", value: h),
                URLQueryItem(name: "index", value: "\(resolvedIndexOneBased)"),
                URLQueryItem(name: "preload", value: nil)
            ]
            let preloadTask: Task<Void, Never>? = preComps?.url.map { preloadURL in
                Task { [weak self] in
                    guard let self else { return }
                    var req = URLRequest(url: preloadURL)
                    req.timeoutInterval = 12
                    self.applyAuth(to: &req, settings: settings)
                    _ = try? await self.session.data(for: req)
                }
            }

            var hasData = false
            for _ in 0..<14 {
                try? await Task.sleep(nanoseconds: 550_000_000)
                if let got = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "get", "hash": h], settings: settings) {
                    let bytes = got.preloadedBytes ?? 0
                    let speed = got.downloadSpeed ?? 0
                    let seeders = got.connectedSeeders ?? 0
                    let peers = got.totalPeers ?? 0

                    if bytes >= 256 * 1024 || speed > 50_000 {
                        let mbps = (speed * 8.0) / 1_000_000.0
                        if mbps >= 0.5 {
                            let fmt = L10n.t("Открываем плеер · %.0f Мбит/с", "Opening player · %.0f Mbps", lang: settings.language)
                            onStatus?(String(format: fmt, mbps))
                        } else {
                            onStatus?(L10n.t("Открываем плеер…", "Opening player…", lang: settings.language))
                        }
                        hasData = true
                        break
                    } else if seeders > 0 {
                        onStatus?(L10n.t("Буферизация… (\(seeders) сид.)", "Buffering… (\(seeders) seeders)", lang: settings.language))
                    } else if peers > 0 {
                        onStatus?(L10n.t("Ждём ответа сидов… (\(peers) пиров)", "Waiting for seeders… (\(peers) peers)", lang: settings.language))
                    }
                }
            }
            preloadTask?.cancel()

            if !hasData {
                _ = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "drop", "hash": h], settings: settings)
                throw TorrServerError.noSeeders
            }
        }

        // Build final TorrServer /stream URL (exact format Lampa uses!)
        let safeFile = resolvedFileName
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "video.mkv"
        let linkParam = (resolvedHash ?? link)
        var comps = URLComponents(string: "\(baseURL)/stream/\(safeFile)")
        comps?.queryItems = [
            URLQueryItem(name: "link", value: linkParam),
            URLQueryItem(name: "index", value: "\(resolvedIndexOneBased)"),
            URLQueryItem(name: "play", value: nil)
        ]

        guard let streamURL = comps?.url else {
            throw TorrServerError.missingMagnet
        }

        // Inject Basic Auth into URL if remote server uses auth
        let finalURL = injectAuthIfNeeded(url: streamURL, settings: settings)
        try openInVideoPlayer(streamURL: finalURL, title: title, settings: settings)
    }

    /// Resolves direct HTTP download URLs from TorrServer for a specific list of selected files inside a torrent.
    /// This lets download managers like Free Download Manager download ONLY the chosen episode(s) instead of the entire season!
    func resolveDirectFileURLs(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        selectedFiles: [(indexZeroBased: Int, fileName: String)],
        settings: AppSettings,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> [URL] {
        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else {
            throw TorrServerError.missingMagnet
        }

        let baseURL = try await ensureReady(settings: settings, onStatus: onStatus)
        onStatus?(L10n.t("Получаем прямую ссылку на серию...", "Getting direct episode link...", lang: settings.language))

        let poster = TMDBService.imageURL(path: mediaItem?.posterPath, size: "w342", settings: settings)?.absoluteString ?? ""
        let title = mediaItem?.title ?? release.title

        var resolvedHash: String? = TorrentFileInspector.extractInfoHash(from: link)?.lowercased()
        var stats: [TorrServerFileStat] = []

        if let addResp = try? await postTorrentAction(
            baseURL: baseURL,
            payload: [
                "action": "add",
                "link": link,
                "title": title,
                "poster": poster,
                "save_to_db": false
            ],
            settings: settings
        ) {
            if let h = addResp.hash, !h.isEmpty { resolvedHash = h }
            stats = addResp.fileStats ?? []

            if stats.isEmpty, let h = resolvedHash {
                for _ in 0..<10 {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if let got = try? await postTorrentAction(baseURL: baseURL, payload: ["action": "get", "hash": h], settings: settings),
                       let fs = got.fileStats, !fs.isEmpty {
                        stats = fs
                        break
                    }
                }
            }
        }

        let linkParam = resolvedHash ?? link
        var urls: [URL] = []

        for item in selectedFiles {
            var resolvedId = item.indexZeroBased + 1
            var resolvedName = item.fileName

            if !stats.isEmpty {
                let wantedLower = item.fileName.lowercased()
                if let match = stats.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == wantedLower }) {
                    resolvedId = match.id
                    resolvedName = (match.path as NSString).lastPathComponent
                } else if let exact = stats.first(where: { $0.id == item.indexZeroBased + 1 }) {
                    resolvedId = exact.id
                    resolvedName = (exact.path as NSString).lastPathComponent
                }
            }

            let safeFile = resolvedName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "episode.mkv"
            var comps = URLComponents(string: "\(baseURL)/stream/\(safeFile)")
            comps?.queryItems = [
                URLQueryItem(name: "link", value: linkParam),
                URLQueryItem(name: "index", value: "\(resolvedId)"),
                URLQueryItem(name: "play", value: nil)
            ]
            if let rawURL = comps?.url {
                urls.append(injectAuthIfNeeded(url: rawURL, settings: settings))
            }
        }

        if settings.torrServerMode == .local && !urls.isEmpty {
            keepAliveForExternalDownloads = true
        }
        return urls
    }

    /// Streams a whole M3U playlist of all files in the torrent in IINA (great for watching multiple episodes back-to-back!)
    func streamPlaylistInPlayer(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        settings: AppSettings,
        onStatus: ((String) -> Void)? = nil
    ) async throws {
        let link = release.magnetUri ?? release.torrentLink
        guard let link = link, !link.isEmpty else {
            throw TorrServerError.missingMagnet
        }
        let baseURL = try await ensureReady(settings: settings, onStatus: onStatus)
        let title = mediaItem?.title ?? release.title
        let hashOrLink = TorrentFileInspector.extractInfoHash(from: link)?.lowercased() ?? link

        _ = try? await postTorrentAction(
            baseURL: baseURL,
            payload: [
                "action": "add",
                "link": link,
                "title": title,
                "save_to_db": false
            ],
            settings: settings
        )

        var comps = URLComponents(string: "\(baseURL)/stream/playlist.m3u")
        comps?.queryItems = [
            URLQueryItem(name: "link", value: hashOrLink),
            URLQueryItem(name: "m3u", value: nil)
        ]
        guard let m3uURL = comps?.url else { throw TorrServerError.missingMagnet }
        let finalURL = injectAuthIfNeeded(url: m3uURL, settings: settings)
        try openInVideoPlayer(streamURL: finalURL, title: title, settings: settings)
    }

    // MARK: - Video Player Launch (IINA / VLC / Infuse / Custom)

    private func openInVideoPlayer(streamURL: URL, title: String, settings: AppSettings) throws {
        var playerPath = settings.preferredPlayerAppPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if playerPath.isEmpty || !FileManager.default.fileExists(atPath: playerPath) {
            playerPath = Self.autoDetectPlayerPath()
        }

        guard !playerPath.isEmpty else {
            throw TorrServerError.playerNotFound(L10n.t("На Mac не найден MKV-плеер. Установите бесплатный IINA (iina.io) или VLC и повторите.", "No MKV video player found on Mac. Install free IINA (iina.io) or VLC and try again.", lang: settings.language))
        }

        // 1. IINA special integration: use iina-cli (sets clean media title!) or iina://weblink
        if playerPath.lowercased().contains("iina.app") {
            let cliPath = (playerPath as NSString).appendingPathComponent("Contents/MacOS/iina-cli")
            if FileManager.default.isExecutableFile(atPath: cliPath) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: cliPath)
                proc.arguments = [
                    "--no-stdin",
                    "--mpv-force-media-title=\(title)",
                    streamURL.absoluteString
                ]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    return
                } catch {}
            }

            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&+=?")
            if let encoded = streamURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed),
               let iinaURL = URL(string: "iina://weblink?url=\(encoded)") {
                if NSWorkspace.shared.open(iinaURL) {
                    return
                }
            }
        }

        // 2. Any other chosen/detected player .app (VLC, Infuse, Movist, Elmedia...)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", playerPath, streamURL.absoluteString]
        do {
            try proc.run()
            return
        } catch {
            throw TorrServerError.playerNotFound(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func postTorrentAction(baseURL: String, payload: [String: Any], settings: AppSettings) async throws -> TorrServerTorrentStatus {
        guard let url = URL(string: "\(baseURL)/torrents") else {
            throw TorrServerError.unreachable(baseURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &req, settings: settings)
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TorrServerError.unreachable("HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(TorrServerTorrentStatus.self, from: data)
    }

    private func applyAuth(to req: inout URLRequest, settings: AppSettings) {
        guard settings.torrServerMode == .remote, !settings.torrServerUsername.isEmpty else { return }
        let raw = "\(settings.torrServerUsername):\(settings.torrServerPassword)"
        if let encoded = raw.data(using: .utf8)?.base64EncodedString() {
            req.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
        }
    }

    private func injectAuthIfNeeded(url: URL, settings: AppSettings) -> URL {
        guard settings.torrServerMode == .remote, !settings.torrServerUsername.isEmpty,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        comps.user = settings.torrServerUsername
        comps.password = settings.torrServerPassword
        return comps.url ?? url
    }

    /// Detects the active IPv4 address of the primary Wi-Fi / Ethernet interface (en0, en1...)
    static func primaryWifiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("en") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostname)
                        if !ip.hasPrefix("169.254.") {
                            return ip
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }
}
