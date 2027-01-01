import Foundation
import SwiftUI

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let systemImage: String
    let isError: Bool
}

@MainActor
final class AppStore: ObservableObject {
    @Published var settings: AppSettings {
        didSet { save(settings, to: settingsURL) }
    }
    @Published var history: [HistoryEntry] {
        didSet { save(history, to: historyURL) }
    }
    @Published var bookmarks: [BookmarkItem] {
        didSet { save(bookmarks, to: bookmarksURL) }
    }
    @Published var recentSearches: [String] {
        didSet { save(recentSearches, to: searchesURL) }
    }
    @Published var toast: ToastMessage?

    let tmdb = TMDBService()
    let parser = JacRedService()
    let launcher = TorrentLauncher()
    let torrServer = TorrServerManager()

    private let baseDir: URL
    private var settingsURL: URL { baseDir.appendingPathComponent("settings.json") }
    private var historyURL: URL { baseDir.appendingPathComponent("history.json") }
    private var bookmarksURL: URL { baseDir.appendingPathComponent("bookmarks.json") }
    private var searchesURL: URL { baseDir.appendingPathComponent("recent_searches.json") }
    private var toastTask: Task<Void, Never>?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDir = appSupport.appendingPathComponent("KinoDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        self.settings = Self.load(AppSettings.self, from: baseDir.appendingPathComponent("settings.json")) ?? AppSettings()
        self.history = Self.load([HistoryEntry].self, from: baseDir.appendingPathComponent("history.json")) ?? []
        self.bookmarks = Self.load([BookmarkItem].self, from: baseDir.appendingPathComponent("bookmarks.json")) ?? []
        self.recentSearches = Self.load([String].self, from: baseDir.appendingPathComponent("recent_searches.json")) ?? []
    }

    // MARK: - Toast

    func showToast(_ text: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            toast = ToastMessage(text: text, systemImage: icon, isError: isError)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toast = nil
            }
        }
    }

    // MARK: - Downloads & History

    func download(release: TorrentRelease, mediaItem: MediaItem?, customMagnet: String? = nil, selectionLabel: String? = nil) async {
        do {
            let msg: String
            if let custom = customMagnet, !custom.isEmpty {
                try await launcher.launchMagnet(custom, settings: settings)
                msg = selectionLabel != nil ? "Отправлено (\(selectionLabel!))" : "Отправлено в торрент-клиент"
            } else {
                msg = try await launcher.launch(release: release, settings: settings)
            }
            recordDownload(release: release, mediaItem: mediaItem, selectionLabel: selectionLabel)
            showToast(msg, icon: "arrow.down.circle.fill")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Downloads ONLY the chosen subset of files (e.g. 1 specific episode).
    /// When using an HTTP-capable download manager (like Free Download Manager), resolves direct per-episode HTTP links
    /// via TorrServer so FDM downloads ONLY the exact selected episode(s) instead of the entire season!
    func downloadSelectedFiles(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        selectedEntries: [TorrentFileEntry],
        totalFilesInTorrent: Int,
        selectionLabel: String?
    ) async {
        let isSubset = !selectedEntries.isEmpty && selectedEntries.count < totalFilesInTorrent

        if isSubset,
           settings.selectiveDownloadViaTorrServer,
           let appURL = TorrentLauncher.resolvedTorrentAppURL(settings: settings),
           TorrentLauncher.supportsDirectHTTPDownload(appURL: appURL) {
            let appName = appURL.deletingPathExtension().lastPathComponent
            showToast("Готовим загрузку выбранных серий...", icon: "arrow.down.circle.fill")
            do {
                let pairs = selectedEntries.map { (indexZeroBased: $0.index, fileName: $0.fileName) }
                let urls = try await torrServer.resolveDirectFileURLs(
                    release: release,
                    mediaItem: mediaItem,
                    selectedFiles: pairs,
                    settings: settings,
                    onStatus: { [weak self] msg in
                        self?.showToast(msg, icon: "arrow.down.circle.fill")
                    }
                )
                try await launcher.launchDirectHTTPDownloads(urls: urls, appURL: appURL)
                let sizeSum = selectedEntries.reduce(Int64(0)) { $0 + $1.sizeBytes }
                recordDownload(
                    release: release,
                    mediaItem: mediaItem,
                    selectionLabel: selectionLabel,
                    overrideSizeFormatted: TorrentParser.formatBytes(sizeSum)
                )
                let labelText = selectionLabel.map { " (\($0))" } ?? ""
                showToast("Отправлено в \(appName)\(labelText)", icon: "arrow.down.circle.fill")
                return
            } catch {
                showToast("Не удалось через TorrServer: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
        }

        // Full torrent OR pure BitTorrent client (e.g. qBittorrent with BEP 53 &so= support)
        guard let baseMagnet = release.magnetUri, !baseMagnet.isEmpty else {
            await download(release: release, mediaItem: mediaItem, selectionLabel: selectionLabel)
            return
        }
        let indices = Set(selectedEntries.map(\.index))
        let targeted = TorrentFileInspector.magnetWithSelectedFiles(
            baseMagnet: baseMagnet,
            selectedIndices: indices,
            totalFiles: totalFilesInTorrent
        )
        await download(release: release, mediaItem: mediaItem, customMagnet: targeted, selectionLabel: isSubset ? selectionLabel : nil)
    }

    func playOnline(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        displayTitle: String? = nil,
        selectionLabel: String? = nil
    ) async {
        showToast("Запускаем стрим...", icon: "play.circle.fill")
        do {
            try await torrServer.streamInPlayer(
                release: release,
                mediaItem: mediaItem,
                fileIndexZeroBased: fileIndexZeroBased,
                preferredFileName: preferredFileName,
                displayTitle: displayTitle,
                settings: settings,
                onStatus: { [weak self] status in
                    self?.showToast(status, icon: "play.circle.fill")
                }
            )
            recordDownload(release: release, mediaItem: mediaItem, selectionLabel: selectionLabel ?? "Онлайн")
            let effectivePath = settings.preferredPlayerAppPath.isEmpty ? TorrServerManager.autoDetectPlayerPath() : settings.preferredPlayerAppPath
            let playerName = (effectivePath as NSString).deletingPathExtension.components(separatedBy: "/").last ?? "плеере"
            showToast("Открыто в \(playerName)", icon: "play.circle.fill")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func playPlaylistOnline(release: TorrentRelease, mediaItem: MediaItem?) async {
        showToast("Запускаем плейлист...", icon: "play.circle.fill")
        do {
            try await torrServer.streamPlaylistInPlayer(
                release: release,
                mediaItem: mediaItem,
                settings: settings,
                onStatus: { [weak self] status in
                    self?.showToast(status, icon: "play.circle.fill")
                }
            )
            recordDownload(release: release, mediaItem: mediaItem, selectionLabel: "Плейлист онлайн")
            showToast("Плейлист открыт в плеере", icon: "play.circle.fill")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func recordDownload(release: TorrentRelease, mediaItem: MediaItem?, selectionLabel: String? = nil, overrideSizeFormatted: String? = nil) {
        let entry = HistoryEntry(
            id: release.id,
            mediaKey: mediaItem?.uniqueKey ?? "raw-\(release.id)",
            mediaItem: mediaItem,
            releaseTitle: selectionLabel != nil ? "\(release.title) [\(selectionLabel!)]" : release.title,
            magnetUri: release.magnetUri,
            torrentLink: release.torrentLink,
            resolutionLabel: release.resolution.label,
            voices: release.voices,
            seasonLabel: selectionLabel ?? release.seasonLabel,
            sizeFormatted: overrideSizeFormatted ?? release.sizeFormatted,
            trackerDisplay: release.trackerDisplay,
            downloadedAt: Date(),
            watched: false
        )
        history.removeAll { $0.id == entry.id }
        history.insert(entry, at: 0)
        if history.count > 300 {
            history = Array(history.prefix(300))
        }
    }

    func hasDownloaded(releaseId: String) -> Bool {
        history.contains { $0.id == releaseId }
    }

    func hasDownloadedMedia(_ mediaKey: String) -> Bool {
        history.contains { $0.mediaKey == mediaKey }
    }

    func toggleHistoryWatched(entryId: String) {
        guard let idx = history.firstIndex(where: { $0.id == entryId }) else { return }
        history[idx].watched.toggle()
    }

    func removeHistoryEntry(entryId: String) {
        history.removeAll { $0.id == entryId }
    }

    func clearHistory() {
        history.removeAll()
    }

    // MARK: - Bookmarks

    func isBookmarked(_ item: MediaItem) -> Bool {
        bookmarks.contains { $0.id == item.uniqueKey }
    }

    func toggleBookmark(_ item: MediaItem) {
        if let idx = bookmarks.firstIndex(where: { $0.id == item.uniqueKey }) {
            bookmarks.remove(at: idx)
            showToast("Убрано из закладок", icon: "bookmark.slash")
        } else {
            bookmarks.insert(BookmarkItem(item: item, addedAt: Date(), watched: false, note: nil), at: 0)
            showToast("Добавлено в закладки", icon: "bookmark.fill")
        }
    }

    func toggleBookmarkWatched(_ item: MediaItem) {
        if let idx = bookmarks.firstIndex(where: { $0.id == item.uniqueKey }) {
            bookmarks[idx].watched.toggle()
        } else {
            bookmarks.insert(BookmarkItem(item: item, addedAt: Date(), watched: true, note: nil), at: 0)
        }
    }

    func isWatched(_ item: MediaItem) -> Bool {
        if let b = bookmarks.first(where: { $0.id == item.uniqueKey }), b.watched {
            return true
        }
        return history.contains { $0.mediaKey == item.uniqueKey && $0.watched }
    }

    // MARK: - Recent Searches

    func addRecentSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        recentSearches.removeAll { $0.lowercased() == trimmed.lowercased() }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 12 {
            recentSearches = Array(recentSearches.prefix(12))
        }
    }

    func removeRecentSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
    }

    // MARK: - Persistence

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
