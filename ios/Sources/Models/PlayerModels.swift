import Foundation

// MARK: - Aspect Ratio Modes

enum VideoAspectMode: String, CaseIterable, Codable, Identifiable {
    case fit = "По размеру"
    case fill = "Заполнить"
    case stretch = "Растянуть"
    case ratio16_9 = "16:9"
    case ratio21_9 = "21:9"
    case ratio235 = "2.35:1"
    case ratio185 = "1.85:1"
    case ratio4_3 = "4:3"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .fit: return "Авто"
        case .fill: return "Зум"
        case .stretch: return "Раст."
        default: return rawValue
        }
    }

    var systemImage: String {
        switch self {
        case .fit: return "arrow.down.right.and.arrow.up.left"
        case .fill: return "arrow.up.left.and.arrow.down.right"
        case .stretch: return "arrow.left.and.right.square"
        default: return "aspectratio"
        }
    }
}

// MARK: - Video & Subtitle Adjustments

struct VideoAdjustments: Codable, Equatable {
    var aspectMode: VideoAspectMode = .fit
    var zoom: Double = 0.0              // -0.5 ... 1.0 (mpv video-zoom)
    var brightness: Double = 0.0        // -100 ... 100 (mpv brightness)
    var contrast: Double = 0.0          // -100 ... 100 (mpv contrast)
    var gamma: Double = 0.0             // -100 ... 100 (mpv gamma / освещённость)
    var saturation: Double = 0.0        // -100 ... 100 (mpv saturation)
    var hue: Double = 0.0               // -100 ... 100 (mpv hue)
    var sharpen: Double = 0.0           // 0 ... 1.0 (mpv sharpen)
    var playbackSpeed: Double = 1.0     // 0.5 ... 2.0
    var volumeBoost: Double = 100.0     // 0 ... 150 (mpv volume)
    var audioDelay: Double = 0.0        // -5.0 ... 5.0 sec
    var subtitleDelay: Double = 0.0     // -10.0 ... 10.0 sec
    var subtitleScale: Double = 1.0     // 0.5 ... 2.0
    var subtitlePos: Int = 96           // 50 ... 100
    var hdrEnabled: Bool = true
    var hwdecEnabled: Bool = true
    var deinterlace: Bool = false

    var hasColorEdits: Bool {
        abs(brightness) > 0.5 || abs(contrast) > 0.5 || abs(gamma) > 0.5 || abs(saturation) > 0.5 || abs(hue) > 0.5
    }

    mutating func resetPicture() {
        brightness = 0
        contrast = 0
        gamma = 0
        saturation = 0
        hue = 0
        sharpen = 0
        aspectMode = .fit
        zoom = 0
    }
}

// MARK: - Tracks & Chapters

enum PlayerTrackKind: String, Equatable, Hashable {
    case audio
    case subtitle
    case video
}

struct PlayerTrack: Identifiable, Equatable, Hashable {
    let id: Int
    let kind: PlayerTrackKind
    let title: String?
    let lang: String?
    let codec: String?
    let channels: Int?
    let isDefault: Bool
    let isForced: Bool
    let isExternal: Bool

    var displayTitle: String {
        var parts: [String] = []
        if let langName = Self.humanLanguage(lang) {
            parts.append(langName)
        }
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            if parts.isEmpty || !t.lowercased().contains(parts[0].lowercased()) {
                parts.append(t)
            } else {
                parts = [t]
            }
        }
        if parts.isEmpty {
            parts.append(kind == .audio ? "Дорожка \(id)" : "Субтитры \(id)")
        }
        return parts.joined(separator: " · ")
    }

    var technicalBadge: String? {
        var items: [String] = []
        if let c = codec?.uppercased(), !c.isEmpty {
            let clean = c
                .replacingOccurrences(of: "SUBRIP", with: "SRT")
                .replacingOccurrences(of: "HDMV_PGS_SUBTITLE", with: "PGS")
                .replacingOccurrences(of: "DVD_SUBTITLE", with: "VOBSUB")
                .replacingOccurrences(of: "EAC3", with: "E-AC3")
            items.append(clean)
        }
        if let ch = channels, ch > 0 {
            switch ch {
            case 1: items.append("1.0")
            case 2: items.append("2.0")
            case 6: items.append("5.1")
            case 8: items.append("7.1")
            default: items.append("\(ch)ch")
            }
        }
        if isForced { items.append("Forced") }
        return items.isEmpty ? nil : items.joined(separator: " · ")
    }

    var shortChipLabel: String {
        if let lang = lang?.uppercased(), !lang.isEmpty {
            return String(lang.prefix(3))
        }
        return "#\(id)"
    }

    /// Canonical ISO-639-1 language key (with smart fallback from track title for Russian/English MKV packs).
    var normalizedLanguage: String? {
        if let raw = lang?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !raw.isEmpty, raw != "und" {
            switch raw {
            case "ru", "rus": return "ru"
            case "en", "eng": return "en"
            case "uk", "ukr": return "uk"
            case "ja", "jpn": return "ja"
            case "ko", "kor": return "ko"
            case "fr", "fre", "fra": return "fr"
            case "de", "ger", "deu": return "de"
            case "es", "spa": return "es"
            case "it", "ita": return "it"
            case "pt", "por": return "pt"
            case "zh", "chi", "zho": return "zh"
            case "pl", "pol": return "pl"
            case "tr", "tur": return "tr"
            default: return raw
            }
        }
        if let t = title?.lowercased() {
            if t.contains("english") || t.contains("англ") || t.contains("orig") || t.contains("оригин") {
                return "en"
            }
            if t.contains("рус") || t.contains("russian") || t.contains("дубляж")
                || t.contains("lostfilm") || t.contains("hdrezka") || t.contains("кубик")
                || t.contains("гоблин") || t.contains("амедиа") || t.contains("пифагор")
                || t.contains("rhs") || t.contains("newstudio") || t.contains("jaskier") {
                return "ru"
            }
            if t.contains("укр") || t.contains("ukrain") {
                return "uk"
            }
        }
        return nil
    }

    static func humanLanguage(_ code: String?) -> String? {
        guard let raw = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty, raw != "und" else {
            return nil
        }
        switch raw {
        case "ru", "rus": return "Русский"
        case "en", "eng": return "English"
        case "uk", "ukr": return "Українська"
        case "ja", "jpn": return "日本語"
        case "ko", "kor": return "한국어"
        case "fr", "fre", "fra": return "Français"
        case "de", "ger", "deu": return "Deutsch"
        case "es", "spa": return "Español"
        case "it", "ita": return "Italiano"
        case "pt", "por": return "Português"
        case "zh", "chi", "zho": return "中文"
        case "pl", "pol": return "Polski"
        case "tr", "tur": return "Türkçe"
        default: return raw.uppercased()
        }
    }
}

struct PlayerChapter: Identifiable, Equatable, Hashable {
    let id: Int
    let title: String
    let startTime: Double
}

// MARK: - Playback Session Model

struct PlayerQueueItem: Identifiable, Equatable, Hashable {
    let id: Int            // 1-based TorrServer index
    let fileIndexZero: Int // 0-based index
    let fileName: String
    let title: String
    let badge: String?
    let streamURL: URL
    let seasonNumber: Int?
    let episodeNumber: Int?
}

struct ActivePlaybackSession: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let subtitle: String?
    let qualityBadge: String?
    let streamURL: URL
    let torrentHash: String?
    let torrServerBaseURL: String?
    let isLocalTorrServer: Bool
    let mediaItem: MediaItem?
    let release: TorrentRelease
    let queue: [PlayerQueueItem]
    let currentQueueIndex: Int
    let resumePosition: Double

    /// Stable key identifying the same torrent pack across episodes (hash first, fallback release id).
    var torrentPreferenceKey: String {
        if let hash = torrentHash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !hash.isEmpty {
            return hash
        }
        return release.id.lowercased()
    }

    static func == (lhs: ActivePlaybackSession, rhs: ActivePlaybackSession) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Live TorrServer Telemetry inside Player

struct LiveTorrentStats: Equatable {
    var downloadSpeedBytesPerSec: Double = 0
    var connectedSeeders: Int = 0
    var totalPeers: Int = 0
    var preloadedBytes: Int64 = 0

    var speedFormatted: String? {
        let mbps = (downloadSpeedBytesPerSec * 8.0) / 1_000_000.0
        if mbps >= 1.0 {
            return String(format: "%.1f Мбит/с", mbps)
        } else if downloadSpeedBytesPerSec > 10_000 {
            return String(format: "%.0f КБ/с", downloadSpeedBytesPerSec / 1024.0)
        }
        return nil
    }
}
