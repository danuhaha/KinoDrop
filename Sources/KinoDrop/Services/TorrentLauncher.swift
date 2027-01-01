import AppKit
import Foundation

enum TorrentLaunchError: LocalizedError {
    case noLinkAvailable
    case invalidMagnet
    case downloadFailed(String)
    case openFailed(String)

    var errorDescription: String? {
        switch self {
        case .noLinkAvailable:
            return L10n.t("У этой раздачи нет magnet-ссылки или .torrent файла.", "This release has no magnet link or .torrent file.")
        case .invalidMagnet:
            return L10n.t("Некорректная magnet-ссылка.", "Invalid magnet link.")
        case .downloadFailed(let msg):
            return L10n.t("Не удалось скачать .torrent файл: \(msg)", "Failed to download .torrent file: \(msg)")
        case .openFailed(let msg):
            return L10n.t("Не удалось передать раздачу в торрент-клиент: \(msg)", "Failed to hand off release to torrent client: \(msg)")
        }
    }
}

final class TorrentLauncher {

    /// Opens the magnet link or downloads & opens the .torrent file directly in the user's macOS torrent client.
    @MainActor
    func launch(release: TorrentRelease, settings: AppSettings) async throws -> String {
        if let magnet = release.magnetUri, !magnet.isEmpty {
            guard let url = URL(string: magnet) else {
                throw TorrentLaunchError.invalidMagnet
            }
            try await openWithTorrentClient(url: url, settings: settings)
            return L10n.t("Отправлено в торрент-клиент", "Sent to torrent client", lang: settings.language)
        }

        if let linkStr = release.torrentLink, !linkStr.isEmpty {
            if linkStr.lowercased().hasPrefix("magnet:") {
                guard let url = URL(string: linkStr) else {
                    throw TorrentLaunchError.invalidMagnet
                }
                try await openWithTorrentClient(url: url, settings: settings)
                return L10n.t("Отправлено в торрент-клиент", "Sent to torrent client", lang: settings.language)
            }

            guard let remoteURL = URL(string: linkStr) else {
                throw TorrentLaunchError.noLinkAvailable
            }

            let fileURL = try await downloadTorrentFile(from: remoteURL, suggestedTitle: release.title)
            try await openWithTorrentClient(url: fileURL, settings: settings)
            return L10n.t("Файл .torrent открыт в клиенте", ".torrent file opened in client", lang: settings.language)
        }

        throw TorrentLaunchError.noLinkAvailable
    }

    @MainActor
    func launchMagnet(_ magnet: String, settings: AppSettings) async throws {
        guard let url = URL(string: magnet) else { throw TorrentLaunchError.invalidMagnet }
        try await openWithTorrentClient(url: url, settings: settings)
    }

    @MainActor
    func copyMagnet(_ release: TorrentRelease) -> Bool {
        let target = release.magnetUri ?? release.torrentLink
        guard let str = target, !str.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(str, forType: .string)
        return true
    }

    @MainActor
    func openTrackerPage(_ release: TorrentRelease) {
        guard let details = release.detailsUrl, let url = URL(string: details) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Auto-detects the default magnet: handler or a common installed Mac torrent client / download manager.
    static func autoDetectTorrentAppPath() -> String {
        if let magnetURL = URL(string: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000"),
           let appURL = NSWorkspace.shared.urlForApplication(toOpen: magnetURL),
           FileManager.default.fileExists(atPath: appURL.path) {
            return appURL.path
        }

        let appNames = [
            "qBittorrent.app",
            "Free Download Manager.app",
            "Transmission.app",
            "Folx.app",
            "WebTorrent.app",
            "Deluge.app",
            "uTorrent Web.app",
            "BitTorrent Web.app"
        ]
        let searchRoots = [
            "/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        ]
        for root in searchRoots {
            for name in appNames {
                let path = (root as NSString).appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: path) {
                    return path
                }
            }
        }
        return ""
    }

    /// Resolves the target download manager / torrent client `.app` URL
    static func resolvedTorrentAppURL(settings: AppSettings) -> URL? {
        let customPath = settings.preferredTorrentAppPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !customPath.isEmpty, FileManager.default.fileExists(atPath: customPath) {
            return URL(fileURLWithPath: customPath)
        }
        let detected = autoDetectTorrentAppPath()
        if !detected.isEmpty {
            return URL(fileURLWithPath: detected)
        }
        return nil
    }

    /// Returns true if the resolved download manager `.app` declares HTTP URL support (e.g. Free Download Manager, Folx)
    static func supportsDirectHTTPDownload(appURL: URL) -> Bool {
        guard let bundle = Bundle(url: appURL),
              let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return false
        }
        for entry in urlTypes {
            if let schemes = entry["CFBundleURLSchemes"] as? [String],
               schemes.contains(where: { $0.lowercased() == "http" }) {
                return true
            }
        }
        return false
    }

    /// Sends one or more direct HTTP episode URLs straight to the download manager (e.g. Free Download Manager)
    @MainActor
    func launchDirectHTTPDownloads(urls: [URL], appURL: URL) async throws {
        guard !urls.isEmpty else { throw TorrentLaunchError.noLinkAvailable }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        for (idx, url) in urls.enumerated() {
            do {
                try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
            } catch {
                throw TorrentLaunchError.openFailed(error.localizedDescription)
            }
            if idx + 1 < urls.count {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    // MARK: - Private

    @MainActor
    private func openWithTorrentClient(url: URL, settings: AppSettings) async throws {
        if let appURL = Self.resolvedTorrentAppURL(settings: settings) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
                return
            } catch {
                throw TorrentLaunchError.openFailed(error.localizedDescription)
            }
        }

        let success = NSWorkspace.shared.open(url)
        if !success {
            throw TorrentLaunchError.openFailed(L10n.t("macOS не нашёл клиент для открытия magnet-ссылок. Укажите приложение в Настройках.", "macOS could not find an app to open magnet links. Pick an app in Settings.", lang: settings.language))
        }
    }

    private func downloadTorrentFile(from remoteURL: URL, suggestedTitle: String) async throws -> URL {
        var request = URLRequest(url: remoteURL)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw TorrentLaunchError.downloadFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TorrentLaunchError.downloadFailed("HTTP \(http.statusCode)")
        }

        let safeName = suggestedTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .prefix(64)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("KinoDropTorrents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("\(safeName).torrent")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }
}
