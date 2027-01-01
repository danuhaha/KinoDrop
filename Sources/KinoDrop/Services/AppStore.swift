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
        didSet {
            L10n.current = settings.language
            save(settings, to: settingsURL)
        }
    }
    @Published var bookmarks: [BookmarkItem] {
        didSet { save(bookmarks, to: bookmarksURL) }
    }
    @Published var recentMedia: [MediaItem] {
        didSet { save(recentMedia, to: recentMediaURL) }
    }
    @Published var lastActivityByMedia: [String: LastMediaActivity] {
        didSet { save(lastActivityByMedia, to: lastActivityURL) }
    }
    @Published var savedFilters: SavedTorrentFilters {
        didSet { save(savedFilters, to: savedFiltersURL) }
    }
    @Published var toast: ToastMessage?
    @Published var streamingStatus: String?
    @Published var activeStreamingKey: String?

    let tmdb = TMDBService()
    let parser = JacRedService()
    let launcher = TorrentLauncher()
    let torrServer = TorrServerManager()

    private let baseDir: URL
    private var settingsURL: URL { baseDir.appendingPathComponent("settings.json") }
    private var bookmarksURL: URL { baseDir.appendingPathComponent("bookmarks.json") }
    private var recentMediaURL: URL { baseDir.appendingPathComponent("recent_media.json") }
    private var lastActivityURL: URL { baseDir.appendingPathComponent("last_activity.json") }
    private var savedFiltersURL: URL { baseDir.appendingPathComponent("filters.json") }
    private var toastTask: Task<Void, Never>?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDir = appSupport.appendingPathComponent("KinoDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        let loadedSettings = Self.load(AppSettings.self, from: baseDir.appendingPathComponent("settings.json")) ?? AppSettings()
        self.settings = loadedSettings
        L10n.current = loadedSettings.language
        self.bookmarks = Self.load([BookmarkItem].self, from: baseDir.appendingPathComponent("bookmarks.json")) ?? []
        self.recentMedia = Self.load([MediaItem].self, from: baseDir.appendingPathComponent("recent_media.json")) ?? []
        self.lastActivityByMedia = Self.load([String: LastMediaActivity].self, from: baseDir.appendingPathComponent("last_activity.json")) ?? [:]
        self.savedFilters = Self.load(SavedTorrentFilters.self, from: baseDir.appendingPathComponent("filters.json")) ?? SavedTorrentFilters()
    }

    // MARK: - Toast

    func showToast(_ text: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            toast = ToastMessage(text: text, systemImage: icon, isError: isError)
        }
        toastTask = Task { [weak self] in
            let durationNs: UInt64 = isError ? 4_500_000_000 : 2_800_000_000
            try? await Task.sleep(nanoseconds: durationNs)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toast = nil
            }
        }
    }

    // MARK: - Downloads & Streaming

    func download(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        customMagnet: String? = nil,
        selectionLabel: String? = nil,
        fileIndex: Int? = nil,
        fileName: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        episodeLabel: String? = nil
    ) async {
        do {
            let msg: String
            if let custom = customMagnet, !custom.isEmpty {
                try await launcher.launchMagnet(custom, settings: settings)
                msg = selectionLabel != nil
                    ? L10n.t("Отправлено (\(selectionLabel!))", "Sent (\(selectionLabel!))", lang: settings.language)
                    : L10n.t("Отправлено в торрент-клиент", "Sent to torrent client", lang: settings.language)
            } else {
                msg = try await launcher.launch(release: release, settings: settings)
            }
            recordActivity(
                mediaItem: mediaItem,
                release: release,
                fileIndex: fileIndex,
                fileName: fileName,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                episodeLabel: episodeLabel
            )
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
        let primaryEntry = Self.pickLatestEntry(from: selectedEntries)

        if isSubset,
           let appURL = TorrentLauncher.resolvedTorrentAppURL(settings: settings),
           TorrentLauncher.supportsDirectHTTPDownload(appURL: appURL) {
            let appName = appURL.deletingPathExtension().lastPathComponent
            showToast(L10n.t("Готовим загрузку выбранных серий...", "Preparing selected episodes...", lang: settings.language), icon: "arrow.down.circle.fill")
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
                recordActivity(
                    mediaItem: mediaItem,
                    release: release,
                    fileIndex: primaryEntry?.index,
                    fileName: primaryEntry?.fileName,
                    seasonNumber: primaryEntry?.seasonNumber ?? release.seasons.first,
                    episodeNumber: primaryEntry?.episodeNumber,
                    episodeLabel: primaryEntry?.episodeBadge ?? selectionLabel
                )
                let labelText = selectionLabel.map { " (\($0))" } ?? ""
                showToast(L10n.t("Отправлено в \(appName)\(labelText)", "Sent to \(appName)\(labelText)", lang: settings.language), icon: "arrow.down.circle.fill")
                return
            } catch {
                showToast(L10n.t("Не удалось через TorrServer: \(error.localizedDescription)", "TorrServer failed: \(error.localizedDescription)", lang: settings.language), icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
        }

        // Full torrent OR pure BitTorrent client (e.g. qBittorrent with BEP 53 &so= support)
        guard let baseMagnet = release.magnetUri, !baseMagnet.isEmpty else {
            await download(
                release: release,
                mediaItem: mediaItem,
                selectionLabel: selectionLabel,
                fileIndex: isSubset ? primaryEntry?.index : nil,
                fileName: isSubset ? primaryEntry?.fileName : nil,
                seasonNumber: isSubset ? (primaryEntry?.seasonNumber ?? release.seasons.first) : nil,
                episodeNumber: isSubset ? primaryEntry?.episodeNumber : nil,
                episodeLabel: isSubset ? (primaryEntry?.episodeBadge ?? selectionLabel) : nil
            )
            return
        }
        let indices = Set(selectedEntries.map(\.index))
        let targeted = TorrentFileInspector.magnetWithSelectedFiles(
            baseMagnet: baseMagnet,
            selectedIndices: indices,
            totalFiles: totalFilesInTorrent
        )
        await download(
            release: release,
            mediaItem: mediaItem,
            customMagnet: targeted,
            selectionLabel: isSubset ? selectionLabel : nil,
            fileIndex: isSubset ? primaryEntry?.index : nil,
            fileName: isSubset ? primaryEntry?.fileName : nil,
            seasonNumber: isSubset ? (primaryEntry?.seasonNumber ?? release.seasons.first) : nil,
            episodeNumber: isSubset ? primaryEntry?.episodeNumber : nil,
            episodeLabel: isSubset ? (primaryEntry?.episodeBadge ?? selectionLabel) : nil
        )
    }

    static func streamingKey(releaseId: String, fileIndex: Int?) -> String {
        "\(releaseId)#\(fileIndex.map(String.init) ?? "main")"
    }

    func playOnline(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        displayTitle: String? = nil,
        selectionLabel: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil
    ) async {
        guard activeStreamingKey == nil else { return }
        activeStreamingKey = Self.streamingKey(releaseId: release.id, fileIndex: fileIndexZeroBased)
        streamingStatus = L10n.t("Подключаемся к TorrServer…", "Connecting to TorrServer…", lang: settings.language)
        toast = nil
        defer {
            activeStreamingKey = nil
            streamingStatus = nil
        }

        do {
            try await torrServer.streamInPlayer(
                release: release,
                mediaItem: mediaItem,
                fileIndexZeroBased: fileIndexZeroBased,
                preferredFileName: preferredFileName,
                displayTitle: displayTitle,
                settings: settings,
                onStatus: { [weak self] status in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        self?.streamingStatus = status
                    }
                }
            )
            let epLabel = (selectionLabel == "Онлайн" || selectionLabel == "Online") ? nil : selectionLabel
            recordActivity(
                mediaItem: mediaItem,
                release: release,
                fileIndex: fileIndexZeroBased,
                fileName: preferredFileName,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                episodeLabel: epLabel
            )
            let effectivePath = settings.preferredPlayerAppPath.isEmpty ? TorrServerManager.autoDetectPlayerPath() : settings.preferredPlayerAppPath
            let fallbackName = L10n.t("плеере", "player", lang: settings.language)
            let playerName = (effectivePath as NSString).deletingPathExtension.components(separatedBy: "/").last ?? fallbackName
            showToast(L10n.t("Открыто в \(playerName)", "Opened in \(playerName)", lang: settings.language), icon: "play.circle.fill")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func playPlaylistOnline(release: TorrentRelease, mediaItem: MediaItem?) async {
        guard activeStreamingKey == nil else { return }
        activeStreamingKey = "\(release.id)#playlist"
        streamingStatus = L10n.t("Готовим плейлист…", "Preparing playlist…", lang: settings.language)
        toast = nil
        defer {
            activeStreamingKey = nil
            streamingStatus = nil
        }

        do {
            try await torrServer.streamPlaylistInPlayer(
                release: release,
                mediaItem: mediaItem,
                settings: settings,
                onStatus: { [weak self] status in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        self?.streamingStatus = status
                    }
                }
            )
            recordActivity(mediaItem: mediaItem, release: release)
            showToast(L10n.t("Плейлист открыт в плеере", "Playlist opened in player", lang: settings.language), icon: "play.circle.fill")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Per-Media Last Activity (Last Release & Episode)

    func recordActivity(
        mediaItem: MediaItem?,
        release: TorrentRelease,
        fileIndex: Int? = nil,
        fileName: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        episodeLabel: String? = nil
    ) {
        guard let mediaKey = mediaItem?.uniqueKey else { return }
        let hash = TorrentFileInspector.extractInfoHash(from: release.magnetUri ?? release.torrentLink ?? "")?.lowercased()
        let formattedLabel: String? = {
            if let l = episodeLabel, !l.isEmpty { return l }
            if let e = episodeNumber {
                if let s = seasonNumber {
                    return String(format: "S%02dE%02d", s, e)
                }
                return "E\(String(format: "%02d", e))"
            }
            return nil
        }()

        lastActivityByMedia[mediaKey] = LastMediaActivity(
            mediaKey: mediaKey,
            releaseId: release.id,
            infoHash: hash,
            releaseTitle: release.title,
            fileIndex: fileIndex,
            fileName: fileName,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeLabel: formattedLabel,
            updatedAt: Date()
        )
    }

    func lastActivity(for mediaItem: MediaItem?) -> LastMediaActivity? {
        guard let key = mediaItem?.uniqueKey else { return nil }
        return lastActivityByMedia[key]
    }

    func isLastUsedRelease(_ release: TorrentRelease, for mediaItem: MediaItem?) -> Bool {
        guard let act = lastActivity(for: mediaItem) else { return false }
        if act.releaseId == release.id { return true }
        if let savedHash = act.infoHash, !savedHash.isEmpty,
           let relHash = TorrentFileInspector.extractInfoHash(from: release.magnetUri ?? release.torrentLink ?? "")?.lowercased(),
           savedHash == relHash {
            return true
        }
        return act.releaseTitle == release.title
    }

    func isLastUsedFile(_ file: TorrentFileEntry, in release: TorrentRelease, for mediaItem: MediaItem?) -> Bool {
        guard isLastUsedRelease(release, for: mediaItem),
              let act = lastActivity(for: mediaItem) else {
            return false
        }
        if let savedName = act.fileName, !savedName.isEmpty,
           savedName.lowercased() == file.fileName.lowercased() {
            return true
        }
        if let savedIdx = act.fileIndex, savedIdx == file.index {
            return true
        }
        if let savedEp = act.episodeNumber, file.episodeNumber == savedEp {
            if let savedSeason = act.seasonNumber, let fileSeason = file.seasonNumber {
                return savedSeason == fileSeason
            }
            return true
        }
        return false
    }

    func isLastUsedEpisode(_ ep: MediaEpisode, for mediaItem: MediaItem?) -> Bool {
        guard let act = lastActivity(for: mediaItem),
              let savedEp = act.episodeNumber,
              savedEp == ep.episodeNumber else {
            return false
        }
        if let savedSeason = act.seasonNumber {
            return savedSeason == ep.seasonNumber
        }
        return ep.seasonNumber == 1
    }

    private static func pickLatestEntry(from entries: [TorrentFileEntry]) -> TorrentFileEntry? {
        let videos = entries.filter { $0.kind == .video }
        let pool = videos.isEmpty ? entries : videos
        return pool.max { a, b in
            let sa = a.seasonNumber ?? -1
            let sb = b.seasonNumber ?? -1
            if sa != sb { return sa < sb }
            let ea = a.episodeNumber ?? -1
            let eb = b.episodeNumber ?? -1
            if ea != eb { return ea < eb }
            return a.index < b.index
        }
    }

    // MARK: - Bookmarks

    func isBookmarked(_ item: MediaItem) -> Bool {
        bookmarks.contains { $0.id == item.uniqueKey }
    }

    func toggleBookmark(_ item: MediaItem) {
        if let idx = bookmarks.firstIndex(where: { $0.id == item.uniqueKey }) {
            bookmarks.remove(at: idx)
        } else {
            bookmarks.insert(BookmarkItem(item: item, addedAt: Date(), watched: false, note: nil), at: 0)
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
        bookmarks.first(where: { $0.id == item.uniqueKey })?.watched ?? false
    }

    // MARK: - Recent Search Cards

    func addRecentMedia(_ item: MediaItem) {
        recentMedia.removeAll { $0.uniqueKey == item.uniqueKey }
        recentMedia.insert(item, at: 0)
        if recentMedia.count > 20 {
            recentMedia = Array(recentMedia.prefix(20))
        }
    }

    func removeRecentMedia(_ item: MediaItem) {
        recentMedia.removeAll { $0.uniqueKey == item.uniqueKey }
    }

    func clearRecentMedia() {
        recentMedia.removeAll()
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
