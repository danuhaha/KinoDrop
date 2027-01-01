import Foundation

enum ParserType: String, Codable, CaseIterable, Hashable {
    case jackett = "JacRed / Jackett"
    case prowlarr = "Prowlarr"
}

enum TorrServerMode: String, Codable, CaseIterable, Hashable {
    case local = "Встроенный на этом Mac"
    case remote = "Свой сервер (LAN / Tailscale)"

    var shortTitle: String {
        shortTitle(for: L10n.current)
    }

    func shortTitle(for lang: AppLanguage) -> String {
        switch self {
        case .local: return L10n.t("Встроенный", "Built-in", lang: lang)
        case .remote: return L10n.t("Свой сервер", "Remote server", lang: lang)
        }
    }
}

struct AppSettings: Codable, Equatable {
    var parserType: ParserType = .jackett
    var parserUrl: String = "https://jac.red"
    var parserApiKey: String = "1"
    var secondaryParserUrl: String = ""
    var secondaryParserApiKey: String = ""
    var useSecondaryParser: Bool = false

    // TMDB (uses built-in public proxy mirrors automatically unless custom proxy is enabled)
    var tmdbApiKey: String = "4ef0d7355d9ffb5151e987764708ce96"
    var tmdbProxyApiUrl: String = ""
    var tmdbProxyImageUrl: String = ""
    var useTmdbProxy: Bool = false

    // Torrent handoff
    var preferredTorrentAppPath: String = "" // empty = auto-detect

    // Online Streaming (TorrServer + IINA / VLC / custom player)
    var torrServerMode: TorrServerMode = .local
    var torrServerLocalPort: Int = 8090
    var torrServerBindWifiIP: Bool = true
    var torrServerRemoteUrl: String = ""
    var torrServerUsername: String = ""
    var torrServerPassword: String = ""
    var preferredPlayerAppPath: String = "" // empty = auto-detect IINA -> VLC -> Infuse -> Movist -> Elmedia

    // Preferences
    var preferRussianTitles: Bool = true
    var language: AppLanguage = .ru

    enum CodingKeys: String, CodingKey {
        case parserType, parserUrl, parserApiKey, secondaryParserUrl, secondaryParserApiKey, useSecondaryParser
        case tmdbApiKey, tmdbProxyApiUrl, tmdbProxyImageUrl, useTmdbProxy
        case preferredTorrentAppPath
        case torrServerMode, torrServerLocalPort, torrServerBindWifiIP, torrServerRemoteUrl, torrServerUsername, torrServerPassword, preferredPlayerAppPath
        case preferRussianTitles, language
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        parserType = try c.decodeIfPresent(ParserType.self, forKey: .parserType) ?? .jackett
        parserUrl = try c.decodeIfPresent(String.self, forKey: .parserUrl) ?? "https://jac.red"
        parserApiKey = try c.decodeIfPresent(String.self, forKey: .parserApiKey) ?? "1"
        secondaryParserUrl = try c.decodeIfPresent(String.self, forKey: .secondaryParserUrl) ?? ""
        secondaryParserApiKey = try c.decodeIfPresent(String.self, forKey: .secondaryParserApiKey) ?? ""
        useSecondaryParser = try c.decodeIfPresent(Bool.self, forKey: .useSecondaryParser) ?? false
        tmdbApiKey = try c.decodeIfPresent(String.self, forKey: .tmdbApiKey) ?? "4ef0d7355d9ffb5151e987764708ce96"
        tmdbProxyApiUrl = try c.decodeIfPresent(String.self, forKey: .tmdbProxyApiUrl) ?? ""
        tmdbProxyImageUrl = try c.decodeIfPresent(String.self, forKey: .tmdbProxyImageUrl) ?? ""
        useTmdbProxy = try c.decodeIfPresent(Bool.self, forKey: .useTmdbProxy) ?? false
        preferredTorrentAppPath = try c.decodeIfPresent(String.self, forKey: .preferredTorrentAppPath) ?? ""

        torrServerMode = try c.decodeIfPresent(TorrServerMode.self, forKey: .torrServerMode) ?? .local
        torrServerLocalPort = try c.decodeIfPresent(Int.self, forKey: .torrServerLocalPort) ?? 8090
        torrServerBindWifiIP = try c.decodeIfPresent(Bool.self, forKey: .torrServerBindWifiIP) ?? true
        torrServerRemoteUrl = try c.decodeIfPresent(String.self, forKey: .torrServerRemoteUrl) ?? ""
        torrServerUsername = try c.decodeIfPresent(String.self, forKey: .torrServerUsername) ?? ""
        torrServerPassword = try c.decodeIfPresent(String.self, forKey: .torrServerPassword) ?? ""
        preferredPlayerAppPath = try c.decodeIfPresent(String.self, forKey: .preferredPlayerAppPath) ?? ""

        preferRussianTitles = try c.decodeIfPresent(Bool.self, forKey: .preferRussianTitles) ?? true
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .ru
    }
}

struct BookmarkItem: Identifiable, Codable, Hashable {
    var id: String { item.uniqueKey }
    let item: MediaItem
    let addedAt: Date
    var watched: Bool
    var note: String?
}

struct LastMediaActivity: Codable, Equatable, Hashable {
    let mediaKey: String
    let releaseId: String
    let infoHash: String?
    let releaseTitle: String
    let fileIndex: Int?
    let fileName: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let episodeLabel: String?
    let updatedAt: Date
}

struct SavedTorrentFilters: Codable, Equatable {
    var resolutions: [VideoResolution] = []
    var hdr: HDRType = .any
    var voices: [String] = []
    var singleVoiceOnly: Bool = false
    var subFilter: SubtitleFilter = .any
    var trackers: [String] = []
    var hideZeroSeeders: Bool = false
    var sortOption: TorrentSortOption = .recommended

    enum CodingKeys: String, CodingKey {
        case resolutions, hdr, voices, singleVoiceOnly, subFilter, trackers, hideZeroSeeders, sortOption
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resolutions = try c.decodeIfPresent([VideoResolution].self, forKey: .resolutions) ?? []
        hdr = try c.decodeIfPresent(HDRType.self, forKey: .hdr) ?? .any
        voices = try c.decodeIfPresent([String].self, forKey: .voices) ?? []
        singleVoiceOnly = try c.decodeIfPresent(Bool.self, forKey: .singleVoiceOnly) ?? false
        subFilter = try c.decodeIfPresent(SubtitleFilter.self, forKey: .subFilter) ?? .any
        trackers = try c.decodeIfPresent([String].self, forKey: .trackers) ?? []
        hideZeroSeeders = try c.decodeIfPresent(Bool.self, forKey: .hideZeroSeeders) ?? false
        sortOption = try c.decodeIfPresent(TorrentSortOption.self, forKey: .sortOption) ?? .recommended
    }
}
