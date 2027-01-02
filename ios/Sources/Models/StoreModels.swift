import Foundation

enum ParserType: String, Codable, CaseIterable, Hashable {
    case jackett = "JacRed / Jackett"
    case prowlarr = "Prowlarr"
}

enum TorrServerMode: String, Codable, CaseIterable, Hashable, Identifiable {
    case embedded = "Встроенный"
    case remote = "Внешний сервер"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .embedded: return "Вшит прямо в приложение (работает локально на iPhone / iPad)"
        case .remote: return "Подключение к вашему удалённому TorrServer"
        }
    }
}

enum IOSPlayerChoice: String, Codable, CaseIterable, Hashable, Identifiable {
    case builtin = "Встроенный плеер"
    case outplayer = "Outplayer"
    case vlc = "VLC"
    case infuse = "Infuse"
    case senplayer = "SenPlayer"
    case vidhub = "VidHub"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .builtin: return "Нативный libmpv + Liquid Glass (работает со встроенным TorrServer)"
        case .outplayer: return "Внешний MKV-плеер (нужен внешний TorrServer)"
        case .vlc: return "Внешний VLC (нужен внешний TorrServer)"
        case .infuse: return "Внешний Infuse (нужен внешний TorrServer)"
        case .senplayer: return "Внешний SenPlayer (нужен внешний TorrServer)"
        case .vidhub: return "Внешний VidHub (нужен внешний TorrServer)"
        }
    }

    var isExternal: Bool { self != .builtin }
}

struct AppSettings: Codable, Equatable {
    // Parser (JacRed)
    var parserType: ParserType = .jackett
    var parserUrl: String = "https://jac.red"
    var parserApiKey: String = "1"
    var secondaryParserUrl: String = ""
    var secondaryParserApiKey: String = ""
    var useSecondaryParser: Bool = false

    // TMDB (uses Lampa public mirrors by default)
    var tmdbApiKey: String = "4ef0d7355d9ffb5151e987764708ce96"
    var useLampaTmdbProxy: Bool = true
    var tmdbProxyApiUrl: String = ""
    var tmdbProxyImageUrl: String = ""
    var useTmdbProxy: Bool = false

    // TorrServer (Embedded in-app by default, with Remote fallback!)
    var torrServerMode: TorrServerMode = .embedded
    var torrServerLocalPort: Int = 8090
    var torrServerCacheMB: Int = 48
    var torrServerUrl: String = ""
    var torrServerUsername: String = ""
    var torrServerPassword: String = ""

    // Player (Built-in libmpv Liquid Glass player by default!)
    var player: IOSPlayerChoice = .builtin
    var seekStepSeconds: Int = 10
    var playerAdjustments: VideoAdjustments = VideoAdjustments()

    // Preferences
    var hideZeroSeedersByDefault: Bool = false

    enum CodingKeys: String, CodingKey {
        case parserType, parserUrl, parserApiKey, secondaryParserUrl, secondaryParserApiKey, useSecondaryParser
        case tmdbApiKey, useLampaTmdbProxy, tmdbProxyApiUrl, tmdbProxyImageUrl, useTmdbProxy
        case torrServerMode, torrServerLocalPort, torrServerCacheMB
        case torrServerUrl, torrServerUsername, torrServerPassword
        case player, seekStepSeconds, playerAdjustments, hideZeroSeedersByDefault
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
        useLampaTmdbProxy = try c.decodeIfPresent(Bool.self, forKey: .useLampaTmdbProxy) ?? true
        tmdbProxyApiUrl = try c.decodeIfPresent(String.self, forKey: .tmdbProxyApiUrl) ?? ""
        tmdbProxyImageUrl = try c.decodeIfPresent(String.self, forKey: .tmdbProxyImageUrl) ?? ""
        useTmdbProxy = try c.decodeIfPresent(Bool.self, forKey: .useTmdbProxy) ?? false
        let hasModeKey = c.contains(.torrServerMode)
        torrServerMode = try c.decodeIfPresent(TorrServerMode.self, forKey: .torrServerMode) ?? .embedded
        torrServerLocalPort = try c.decodeIfPresent(Int.self, forKey: .torrServerLocalPort) ?? 8090
        torrServerCacheMB = try c.decodeIfPresent(Int.self, forKey: .torrServerCacheMB) ?? 48
        torrServerUrl = try c.decodeIfPresent(String.self, forKey: .torrServerUrl) ?? ""
        torrServerUsername = try c.decodeIfPresent(String.self, forKey: .torrServerUsername) ?? ""
        torrServerPassword = try c.decodeIfPresent(String.self, forKey: .torrServerPassword) ?? ""
        // On first upgrade from remote-only build, automatically switch to built-in player for embedded TorrServer!
        if !hasModeKey {
            player = .builtin
        } else {
            player = try c.decodeIfPresent(IOSPlayerChoice.self, forKey: .player) ?? .builtin
        }
        seekStepSeconds = try c.decodeIfPresent(Int.self, forKey: .seekStepSeconds) ?? 10
        playerAdjustments = try c.decodeIfPresent(VideoAdjustments.self, forKey: .playerAdjustments) ?? VideoAdjustments()
        hideZeroSeedersByDefault = try c.decodeIfPresent(Bool.self, forKey: .hideZeroSeedersByDefault) ?? false
    }
}

struct BookmarkItem: Identifiable, Codable, Hashable {
    var id: String { item.uniqueKey }
    let item: MediaItem
    let addedAt: Date
    var watched: Bool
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

struct TorrentTrackChoice: Codable, Equatable {
    var audioTrackId: Int? = nil
    var audioLang: String? = nil
    var audioTitle: String? = nil
    var subtitlesDisabled: Bool? = nil
    var subtitleTrackId: Int? = nil
    var subtitleLang: String? = nil
    var subtitleTitle: String? = nil
    var updatedAt: Date = Date()
}

struct TrackSelectionPreference: Codable, Equatable {
    var subtitlesDisabled: Bool = false
    var preferredSubtitleLang: String? = nil
    var preferredSubtitleTitle: String? = nil
    var preferredAudioLang: String? = nil
    var preferredAudioTitle: String? = nil
    var perTorrent: [String: TorrentTrackChoice] = [:]

    enum CodingKeys: String, CodingKey {
        case subtitlesDisabled, preferredSubtitleLang, preferredSubtitleTitle
        case preferredAudioLang, preferredAudioTitle, perTorrent
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subtitlesDisabled = try c.decodeIfPresent(Bool.self, forKey: .subtitlesDisabled) ?? false
        preferredSubtitleLang = try c.decodeIfPresent(String.self, forKey: .preferredSubtitleLang)
        preferredSubtitleTitle = try c.decodeIfPresent(String.self, forKey: .preferredSubtitleTitle)
        preferredAudioLang = try c.decodeIfPresent(String.self, forKey: .preferredAudioLang)
        preferredAudioTitle = try c.decodeIfPresent(String.self, forKey: .preferredAudioTitle)
        perTorrent = try c.decodeIfPresent([String: TorrentTrackChoice].self, forKey: .perTorrent) ?? [:]
    }
}
