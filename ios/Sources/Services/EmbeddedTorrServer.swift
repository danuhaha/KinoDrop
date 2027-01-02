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
    private var inFlightStart: Task<String, Error>?
    private var inFlightPort: Int = 8090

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

    /// Ensures the embedded TorrServer is actually alive and answering HTTP /echo.
    /// Coalesces concurrent callers, automatically recovers stale sockets killed by iOS background suspension,
    /// and falls back to a neighboring port if the primary port is stuck.
    func ensureRunning(port: Int = 8090, cacheMB: Int = 48, onStatus: ((String) -> Void)? = nil) async throws -> String {
        let safePort = (1024...65535).contains(port) ? port : 8090
        let safeCache = max(16, min(128, cacheMB))

        // 1. Fast path: already running and responsive on the requested port
        if let ver = await ping(port: safePort) {
            activePort = safePort
            isRunning = true
            version = ver
            lastError = nil
            statusText = "Работает · \(ver)"
            if appliedCacheMB != safeCache {
                await applyMobileOptimizedSettings(port: safePort, cacheMB: safeCache)
            }
            return "http://127.0.0.1:\(safePort)"
        }

        // 2. If we fell back to a neighboring port earlier and it's still responsive, reuse it
        if activePort != safePort, let ver = await ping(port: activePort) {
            isRunning = true
            version = ver
            lastError = nil
            statusText = "Работает · \(ver)"
            if appliedCacheMB != safeCache {
                await applyMobileOptimizedSettings(port: activePort, cacheMB: safeCache)
            }
            return "http://127.0.0.1:\(activePort)"
        }

        // 3. Single-flight coalescing: if a start is already in progress, await it instead of racing!
        if let existing = inFlightStart, inFlightPort == safePort {
            onStatus?("Запускаем встроенный TorrServer…")
            return try await existing.value
        }

        // If another start was running on a different port, let it finish before switching
        if let existing = inFlightStart {
            _ = try? await existing.value
        }

        let startTask = Task<String, Error> { @MainActor [weak self] in
            guard let self else {
                throw StreamError.embeddedStartFailed("Сервис недоступен")
            }
            return try await self.performStartWithRecovery(port: safePort, cacheMB: safeCache, onStatus: onStatus)
        }
        inFlightStart = startTask
        inFlightPort = safePort

        defer {
            if inFlightStart == startTask {
                inFlightStart = nil
            }
        }

        return try await startTask.value
    }

    /// Silently checks server health when app returns to foreground (e.g. after screen lock or app switch)
    /// and automatically restarts it if iOS reclaimed its listening socket while suspended.
    func recoverIfNeededOnForeground(port: Int = 8090, cacheMB: Int = 48) async {
        let safePort = (1024...65535).contains(port) ? port : 8090
        if inFlightStart != nil { return }

        var aliveVer = await ping(port: activePort)
        if aliveVer == nil && activePort != safePort {
            aliveVer = await ping(port: safePort)
        }
        if let ver = aliveVer {
            isRunning = true
            version = ver
            lastError = nil
            statusText = "Работает · \(ver)"
            return
        }

        // Socket died while backgrounded or server wasn't started yet -> auto-start cleanly
        isRunning = false
        _ = try? await ensureRunning(port: safePort, cacheMB: cacheMB)
    }

    private func performStartWithRecovery(port safePort: Int, cacheMB safeCache: Int, onStatus: ((String) -> Void)?) async throws -> String {
        isStarting = true
        lastError = nil
        statusText = "Запускаем встроенный TorrServer…"
        onStatus?("Запускаем встроенный TorrServer…")
        defer { isStarting = false }

        trimStaleLogs()

        // Ensure data directory always exists before invoking Go runtime
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        // If Go still thinks it's running (e.g. iOS suspended app and killed the TCP socket),
        // stop cleanly first so we never get stuck on "already running" with a dead socket!
        if TorrserverkitIsRunning() {
            statusText = "Перезапускаем встроенный TorrServer…"
            onStatus?("Перезапускаем встроенный TorrServer…")
            await stopInternal()
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        // Try requested port first, then a quick clean retry, then fallback neighboring ports if port is occupied
        let candidatePorts = [safePort, safePort, safePort + 1, safePort + 2].filter { (1024...65535).contains($0) }
        var lastErrMsg = "Локальный TorrServer не ответил на порту \(safePort)"

        for (attemptIdx, targetPort) in candidatePorts.enumerated() {
            if attemptIdx > 0 {
                // Tear down any partial state before retrying
                if TorrserverkitIsRunning() {
                    await stopInternal()
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            let dirPath = dataDir.path
            let startErr: String = await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    let err = TorrserverkitStartServer(targetPort, dirPath)
                    cont.resume(returning: err)
                }
            }

            let lowerErr = startErr.lowercased()
            if !startErr.isEmpty && !lowerErr.contains("already running") {
                lastErrMsg = startErr
                // If port is in use, immediately try next candidate port
                if lowerErr.contains("already in use") || lowerErr.contains("address already in use") {
                    continue
                }
                continue
            }

            // Wait up to ~6 seconds for /echo (checks immediately at 0ms, then every 150ms)
            for poll in 0..<40 {
                if poll > 0 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
                if let ver = await ping(port: targetPort) {
                    activePort = targetPort
                    isRunning = true
                    version = ver
                    lastError = nil
                    statusText = "Работает · \(ver)"
                    appliedCacheMB = 0
                    await applyMobileOptimizedSettings(port: targetPort, cacheMB: safeCache)
                    return "http://127.0.0.1:\(targetPort)"
                }
            }

            lastErrMsg = "Локальный TorrServer не ответил на порту \(targetPort)"
        }

        lastError = lastErrMsg
        isRunning = false
        statusText = "Не отвечает"
        throw StreamError.embeddedStartFailed(lastErrMsg)
    }

    func stop() async {
        // Wait for any in-flight start to settle so Go Start/Stop never collide
        if let existing = inFlightStart {
            _ = try? await existing.value
        }
        guard TorrserverkitIsRunning() || isRunning else {
            isRunning = false
            statusText = "Остановлен"
            return
        }
        statusText = "Останавливаем…"
        await stopInternal()
        isRunning = false
        appliedCacheMB = 0
        statusText = "Остановлен"
    }

    private func stopInternal() async {
        _ = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let res = TorrserverkitStopServer()
                cont.resume(returning: res)
            }
        }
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
        req.timeoutInterval = 1.5
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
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
