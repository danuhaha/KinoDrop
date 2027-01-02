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
    @Published var playbackPositions: [String: Double] {
        didSet { save(playbackPositions, to: playbackPositionsURL) }
    }
    @Published var trackPreferences: TrackSelectionPreference {
        didSet { save(trackPreferences, to: trackPreferencesURL) }
    }
    @Published var toast: ToastMessage?
    @Published var streamingStatus: String?
    @Published var activeStreamingKey: String?
    @Published var activePlayback: ActivePlaybackSession? = nil
    @Published var dismissFilesSheetTrigger = UUID()
    var isFilesSheetPresented: Bool = false

    let tmdb = TMDBService()
    let parser = JacRedService()
    let streamer = StreamService()
    let embeddedTorrServer = EmbeddedTorrServer.shared

    private let baseDir: URL
    private var settingsURL: URL { baseDir.appendingPathComponent("settings.json") }
    private var bookmarksURL: URL { baseDir.appendingPathComponent("bookmarks.json") }
    private var recentMediaURL: URL { baseDir.appendingPathComponent("recent_media.json") }
    private var lastActivityURL: URL { baseDir.appendingPathComponent("last_activity.json") }
    private var savedFiltersURL: URL { baseDir.appendingPathComponent("filters.json") }
    private var playbackPositionsURL: URL { baseDir.appendingPathComponent("playback_positions.json") }
    private var trackPreferencesURL: URL { baseDir.appendingPathComponent("track_preferences.json") }
    private var toastTask: Task<Void, Never>?

    init() {
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDir = docs.appendingPathComponent("KinoDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        self.settings = Self.load(AppSettings.self, from: baseDir.appendingPathComponent("settings.json")) ?? AppSettings()
        self.bookmarks = Self.load([BookmarkItem].self, from: baseDir.appendingPathComponent("bookmarks.json")) ?? []
        self.recentMedia = Self.load([MediaItem].self, from: baseDir.appendingPathComponent("recent_media.json")) ?? []
        self.lastActivityByMedia = Self.load([String: LastMediaActivity].self, from: baseDir.appendingPathComponent("last_activity.json")) ?? [:]
        self.savedFilters = Self.load(SavedTorrentFilters.self, from: baseDir.appendingPathComponent("filters.json")) ?? SavedTorrentFilters()
        self.playbackPositions = Self.load([String: Double].self, from: baseDir.appendingPathComponent("playback_positions.json")) ?? [:]
        self.trackPreferences = Self.load(TrackSelectionPreference.self, from: baseDir.appendingPathComponent("track_preferences.json")) ?? TrackSelectionPreference()
    }

    func warmUpEmbeddedTorrServerIfNeeded() {
        guard settings.torrServerMode == .embedded else { return }
        let port = settings.torrServerLocalPort
        let cache = settings.torrServerCacheMB
        Task {
            await embeddedTorrServer.recoverIfNeededOnForeground(port: port, cacheMB: cache)
        }
    }

    // MARK: - Playback Resume Positions

    private func playbackKey(for mediaItem: MediaItem?, fileName: String?) -> String {
        let mKey = mediaItem?.uniqueKey ?? "generic"
        let fKey = (fileName ?? "main").lowercased()
        return "\(mKey)#\(fKey)"
    }

    func savedPlaybackPosition(for mediaItem: MediaItem?, fileName: String?) -> Double {
        let key = playbackKey(for: mediaItem, fileName: fileName)
        return playbackPositions[key] ?? 0
    }

    func savePlaybackPosition(_ seconds: Double, for mediaItem: MediaItem?, fileName: String?) {
        let key = playbackKey(for: mediaItem, fileName: fileName)
        if seconds <= 5 {
            playbackPositions.removeValue(forKey: key)
        } else {
            playbackPositions[key] = seconds
            if playbackPositions.count > 120 {
                let excess = playbackPositions.count - 100
                for k in playbackPositions.keys.prefix(excess) {
                    playbackPositions.removeValue(forKey: k)
                }
            }
        }
    }

    // MARK: - Persistent Audio & Subtitle Track Preferences

    func recordAudioPreference(track: PlayerTrack, torrentKey: String) {
        var prefs = trackPreferences
        let normLang = track.normalizedLanguage
        let cleanTitle = track.title?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let normLang {
            prefs.preferredAudioLang = normLang
        }
        prefs.preferredAudioTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil

        var choice = prefs.perTorrent[torrentKey] ?? TorrentTrackChoice()
        choice.audioTrackId = track.id
        choice.audioLang = normLang
        choice.audioTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
        choice.updatedAt = Date()
        prefs.perTorrent[torrentKey] = choice
        trimPerTorrentTrackPrefs(&prefs)
        trackPreferences = prefs
    }

    func recordSubtitleDisabled(torrentKey: String) {
        var prefs = trackPreferences
        prefs.subtitlesDisabled = true
        prefs.preferredSubtitleLang = nil
        prefs.preferredSubtitleTitle = nil

        var choice = prefs.perTorrent[torrentKey] ?? TorrentTrackChoice()
        choice.subtitlesDisabled = true
        choice.subtitleTrackId = nil
        choice.subtitleLang = nil
        choice.subtitleTitle = nil
        choice.updatedAt = Date()
        prefs.perTorrent[torrentKey] = choice
        trimPerTorrentTrackPrefs(&prefs)
        trackPreferences = prefs
    }

    func recordSubtitlePreference(track: PlayerTrack, torrentKey: String) {
        var prefs = trackPreferences
        let normLang = track.normalizedLanguage
        let cleanTitle = track.title?.trimmingCharacters(in: .whitespacesAndNewlines)

        prefs.subtitlesDisabled = false
        if let normLang {
            prefs.preferredSubtitleLang = normLang
        }
        prefs.preferredSubtitleTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil

        var choice = prefs.perTorrent[torrentKey] ?? TorrentTrackChoice()
        choice.subtitlesDisabled = false
        choice.subtitleTrackId = track.id
        choice.subtitleLang = normLang
        choice.subtitleTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
        choice.updatedAt = Date()
        prefs.perTorrent[torrentKey] = choice
        trimPerTorrentTrackPrefs(&prefs)
        trackPreferences = prefs
    }

    private func trimPerTorrentTrackPrefs(_ prefs: inout TrackSelectionPreference) {
        guard prefs.perTorrent.count > 80 else { return }
        let sorted = prefs.perTorrent.sorted { $0.value.updatedAt > $1.value.updatedAt }
        prefs.perTorrent = Dictionary(uniqueKeysWithValues: sorted.prefix(64).map { ($0.key, $0.value) })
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

    // MARK: - Streaming

    static func streamingKey(releaseId: String, fileIndex: Int?) -> String {
        "\(releaseId)#\(fileIndex.map(String.init) ?? "main")"
    }

    func playOnline(
        release: TorrentRelease,
        mediaItem: MediaItem?,
        fileIndexZeroBased: Int? = nil,
        preferredFileName: String? = nil,
        selectionLabel: String? = nil,
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil
    ) async {
        guard activeStreamingKey == nil else { return }
        let key = Self.streamingKey(releaseId: release.id, fileIndex: fileIndexZeroBased)
        activeStreamingKey = key
        let initialStatus = settings.torrServerMode == .embedded
            ? "Запускаем встроенный TorrServer…"
            : "Подключаемся к TorrServer…"
        streamingStatus = initialStatus
        toast = nil
        defer {
            activeStreamingKey = nil
            streamingStatus = nil
        }

        do {
            let resume = savedPlaybackPosition(for: mediaItem, fileName: preferredFileName ?? release.title)
            let result = try await streamer.prepareAndLaunch(
                release: release,
                mediaItem: mediaItem,
                fileIndexZeroBased: fileIndexZeroBased,
                preferredFileName: preferredFileName,
                selectionLabel: selectionLabel,
                resumePosition: resume,
                settings: settings,
                onStatus: { [weak self] msg in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        self?.streamingStatus = msg
                    }
                }
            )
            let epLabel = (selectionLabel == "Онлайн") ? nil : selectionLabel
            recordActivity(
                mediaItem: mediaItem,
                release: release,
                fileIndex: fileIndexZeroBased,
                fileName: preferredFileName,
                seasonNumber: seasonNumber,
                episodeNumber: episodeNumber,
                episodeLabel: epLabel
            )
            switch result {
            case .builtIn(let session):
                await presentBuiltInPlayer(session)
            case .external:
                showToast("Открыто в \(settings.player.rawValue)", icon: "play.circle.fill")
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    func playPlaylistOnline(release: TorrentRelease, mediaItem: MediaItem?) async {
        guard activeStreamingKey == nil else { return }
        activeStreamingKey = "\(release.id)#playlist"
        streamingStatus = "Готовим плейлист…"
        toast = nil
        defer {
            activeStreamingKey = nil
            streamingStatus = nil
        }

        do {
            let result = try await streamer.playPlaylist(
                release: release,
                mediaItem: mediaItem,
                settings: settings,
                onStatus: { [weak self] msg in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        self?.streamingStatus = msg
                    }
                }
            )
            recordActivity(mediaItem: mediaItem, release: release)
            switch result {
            case .builtIn(let session):
                await presentBuiltInPlayer(session)
            case .external:
                showToast("Открыто в \(settings.player.rawValue)", icon: "play.circle.fill")
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func presentBuiltInPlayer(_ session: ActivePlaybackSession) async {
        if isFilesSheetPresented {
            dismissFilesSheetTrigger = UUID()
            try? await Task.sleep(nanoseconds: 340_000_000)
        }
        activePlayback = session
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

    func copyStream(release: TorrentRelease, mediaItem: MediaItem?, fileIndexZeroBased: Int? = nil, preferredFileName: String? = nil) async {
        do {
            _ = try await streamer.copyStreamURL(
                release: release,
                mediaItem: mediaItem,
                fileIndexZeroBased: fileIndexZeroBased,
                preferredFileName: preferredFileName,
                settings: settings
            )
            showToast("Ссылка на поток скопирована", icon: "doc.on.doc")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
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
            bookmarks.insert(BookmarkItem(item: item, addedAt: Date(), watched: false), at: 0)
        }
    }

    func toggleBookmarkWatched(_ item: MediaItem) {
        if let idx = bookmarks.firstIndex(where: { $0.id == item.uniqueKey }) {
            bookmarks[idx].watched.toggle()
        } else {
            bookmarks.insert(BookmarkItem(item: item, addedAt: Date(), watched: true), at: 0)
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
