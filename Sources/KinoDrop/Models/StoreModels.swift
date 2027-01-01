import Foundation

enum ParserType: String, Codable, CaseIterable, Hashable {
    case jackett = "JacRed / Jackett"
    case prowlarr = "Prowlarr"
}

enum TorrServerMode: String, Codable, CaseIterable, Hashable {
    case local = "Встроенный на этом Mac"
    case remote = "Свой сервер (LAN / Tailscale)"
}

struct AppSettings: Codable, Equatable {
    var parserType: ParserType = .jackett
    var parserUrl: String = "https://jac.red"
    var parserApiKey: String = "1"
    var secondaryParserUrl: String = ""
    var secondaryParserApiKey: String = ""
    var useSecondaryParser: Bool = false

    // TMDB (works without VPN via Lampa's public cub.red / imagetmdb.com mirrors!)
    var tmdbApiKey: String = "4ef0d7355d9ffb5151e987764708ce96"
    var useLampaTmdbProxy: Bool = true
    var tmdbProxyApiUrl: String = ""
    var tmdbProxyImageUrl: String = ""
    var useTmdbProxy: Bool = false

    // Torrent handoff
    var preferredTorrentAppPath: String = "" // empty = macOS default handler for magnet:/torrent

    // Online Streaming (TorrServer + IINA / VLC / custom player)
    var torrServerMode: TorrServerMode = .local
    var torrServerLocalPort: Int = 8090
    var torrServerBindWifiIP: Bool = true
    var torrServerRemoteUrl: String = ""
    var torrServerUsername: String = ""
    var torrServerPassword: String = ""
    var preferredPlayerAppPath: String = "" // empty = auto-detect IINA -> VLC -> Infuse -> Movist -> Elmedia
    var selectiveDownloadViaTorrServer: Bool = true

    // Preferences
    var hideZeroSeedersByDefault: Bool = false
    var preferRussianTitles: Bool = true

    enum CodingKeys: String, CodingKey {
        case parserType, parserUrl, parserApiKey, secondaryParserUrl, secondaryParserApiKey, useSecondaryParser
        case tmdbApiKey, useLampaTmdbProxy, tmdbProxyApiUrl, tmdbProxyImageUrl, useTmdbProxy
        case preferredTorrentAppPath
        case torrServerMode, torrServerLocalPort, torrServerBindWifiIP, torrServerRemoteUrl, torrServerUsername, torrServerPassword, preferredPlayerAppPath, selectiveDownloadViaTorrServer
        case hideZeroSeedersByDefault, preferRussianTitles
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
        preferredTorrentAppPath = try c.decodeIfPresent(String.self, forKey: .preferredTorrentAppPath) ?? ""

        torrServerMode = try c.decodeIfPresent(TorrServerMode.self, forKey: .torrServerMode) ?? .local
        torrServerLocalPort = try c.decodeIfPresent(Int.self, forKey: .torrServerLocalPort) ?? 8090
        torrServerBindWifiIP = try c.decodeIfPresent(Bool.self, forKey: .torrServerBindWifiIP) ?? true
        torrServerRemoteUrl = try c.decodeIfPresent(String.self, forKey: .torrServerRemoteUrl) ?? ""
        torrServerUsername = try c.decodeIfPresent(String.self, forKey: .torrServerUsername) ?? ""
        torrServerPassword = try c.decodeIfPresent(String.self, forKey: .torrServerPassword) ?? ""
        preferredPlayerAppPath = try c.decodeIfPresent(String.self, forKey: .preferredPlayerAppPath) ?? ""
        selectiveDownloadViaTorrServer = try c.decodeIfPresent(Bool.self, forKey: .selectiveDownloadViaTorrServer) ?? true

        hideZeroSeedersByDefault = try c.decodeIfPresent(Bool.self, forKey: .hideZeroSeedersByDefault) ?? false
        preferRussianTitles = try c.decodeIfPresent(Bool.self, forKey: .preferRussianTitles) ?? true
    }
}

struct HistoryEntry: Identifiable, Codable, Hashable {
    let id: String              // unique release id or mediaKey
    let mediaKey: String        // "movie-157336" or "raw-<hash>"
    let mediaItem: MediaItem?
    let releaseTitle: String
    let magnetUri: String?
    let torrentLink: String?
    let resolutionLabel: String
    let voices: [String]
    let seasonLabel: String?
    let sizeFormatted: String
    let trackerDisplay: String
    let downloadedAt: Date
    var watched: Bool
}

struct BookmarkItem: Identifiable, Codable, Hashable {
    var id: String { item.uniqueKey }
    let item: MediaItem
    let addedAt: Date
    var watched: Bool
    var note: String?
}
