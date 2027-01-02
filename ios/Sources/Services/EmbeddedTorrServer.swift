import Foundation
import TorrServerKit

@MainActor
final class EmbeddedTorrServer: ObservableObject {
    static let shared = EmbeddedTorrServer()

    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isStarting: Bool = false
    @Published private(set) var version: String?
    @Published private(set) var activePort: Int = 8090
    @Published private(set) var statusText: String = "Остановлен"
    @Published private(set) var lastError: String?

    private let dataDir: URL
    private let session: URLSession
    private var appliedCacheMB: Int = 0

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.dataDir = appSupport.appendingPathComponent("KinoDrop/TorrServer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.timeoutIntervalForResource = 8
        self.session = URLSession(configuration: cfg)
    }

    var baseURL: String {
        "http://127.0.0.1:\(activePort)"
    }

    func ensureRunning(port: Int = 8090, cacheMB: Int = 48, onStatus: ((String) -> Void)? = nil) async throws -> String {
        let safePort = (1024...65535).contains(port) ? port : 8090
        let safeCache = max(16, min(128, cacheMB))

        // If already running on the requested port and responsive, reuse immediately
        if TorrserverkitIsRunning(), activePort == safePort, let ver = await ping(port: safePort) {
            isRunning = true
            version = ver
            statusText = "Работает · \(ver)"
            if appliedCacheMB != safeCache {
                await applyMobileOptimizedSettings(port: safePort, cacheMB: safeCache)
            }
            return "http://127.0.0.1:\(safePort)"
        }

        // If running on a different port, restart cleanly
        if TorrserverkitIsRunning() && activePort != safePort {
            await stop()
        }

        // Wait if another start call is already in flight
        if isStarting {
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !isStarting { break }
            }
            if let ver = await ping(port: safePort) {
                isRunning = true
                version = ver
                statusText = "Работает · \(ver)"
                return "http://127.0.0.1:\(safePort)"
            }
        }

        isStarting = true
        lastError = nil
        statusText = "Запускаем встроенный TorrServer…"
        onStatus?("Запускаем встроенный TorrServer…")
        defer { isStarting = false }

        trimStaleLogs()

        let dirPath = dataDir.path
        let startErr: String = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let err = TorrserverkitStartServer(safePort, dirPath)
                cont.resume(returning: err)
            }
        }

        if !startErr.isEmpty && !startErr.lowercased().contains("already running") {
            lastError = startErr
            isRunning = false
            statusText = "Ошибка запуска"
            throw StreamError.embeddedStartFailed(startErr)
        }

        activePort = safePort

        // Wait up to ~6 seconds for embedded HTTP engine to answer /echo
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if let ver = await ping(port: safePort) {
                isRunning = true
                version = ver
                statusText = "Работает · \(ver)"
                await applyMobileOptimizedSettings(port: safePort, cacheMB: safeCache)
                return "http://127.0.0.1:\(safePort)"
            }
        }

        let errMsg = "Локальный TorrServer не ответил на порту \(safePort)"
        lastError = errMsg
        isRunning = false
        statusText = "Не отвечает"
        throw StreamError.embeddedStartFailed(errMsg)
    }

    func stop() async {
        guard TorrserverkitIsRunning() || isRunning else {
            isRunning = false
            statusText = "Остановлен"
            return
        }
        statusText = "Останавливаем…"
        _ = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let res = TorrserverkitStopServer()
                cont.resume(returning: res)
            }
        }
        isRunning = false
        statusText = "Остановлен"
    }

    func restart(port: Int, cacheMB: Int) async throws -> String {
        await stop()
        try? await Task.sleep(nanoseconds: 250_000_000)
        return try await ensureRunning(port: port, cacheMB: cacheMB)
    }

    func ping(port: Int? = nil) async -> String? {
        let p = port ?? activePort
        guard let url = URL(string: "http://127.0.0.1:\(p)/echo") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.8
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "OK"
                return text.isEmpty ? "OK" : text
            }
        } catch {}
        return nil
    }

    /// Configures embedded TorrServer for iOS/iPadOS memory & thermal safety (no Jetsam kills, fast startup & seek).
    func applyMobileOptimizedSettings(port: Int, cacheMB: Int) async {
        guard let url = URL(string: "http://127.0.0.1:\(port)/settings") else { return }

        // 1. Read existing settings so unknown fields stay intact
        var setsDict: [String: Any] = [:]
        do {
            var getReq = URLRequest(url: url)
            getReq.httpMethod = "POST"
            getReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            getReq.httpBody = try JSONSerialization.data(withJSONObject: ["action": "get"])
            let (data, _) = try await session.data(for: getReq)
            if let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                setsDict = parsed
            }
        } catch {}

        // 2. Apply iOS-safe streaming parameters
        setsDict["CacheSize"] = Int64(cacheMB) * 1024 * 1024
        setsDict["ReaderReadAHead"] = 95
        setsDict["PreloadCache"] = 45
        setsDict["ResponsiveMode"] = true
        setsDict["UseDisk"] = false
        setsDict["RemoveCacheOnDrop"] = true
        setsDict["RetrackersMode"] = 1
        setsDict["ConnectionsLimit"] = 25
        setsDict["TorrentDisconnectTimeout"] = 20
        setsDict["EnableDLNA"] = false
        setsDict["EnableBonjour"] = false
        setsDict["EnableLPD"] = false
        setsDict["EnableDebug"] = false

        do {
            var setReq = URLRequest(url: url)
            setReq.httpMethod = "POST"
            setReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            setReq.httpBody = try JSONSerialization.data(withJSONObject: [
                "action": "set",
                "sets": setsDict
            ])
            _ = try await session.data(for: setReq)
            appliedCacheMB = cacheMB
        } catch {}
    }

    private func trimStaleLogs() {
        let fm = FileManager.default
        for name in ["torrserver.log", "web.log"] {
            let fileURL = dataDir.appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? Int64,
               size > 2 * 1024 * 1024 {
                try? fm.removeItem(at: fileURL)
            }
        }
    }
}
