import Foundation

// MARK: - Raw JacRed / Jackett / Prowlarr Payloads

struct JacRedResponse: Decodable {
    let results: [JacRedRawItem]?

    enum CodingKeys: String, CodingKey {
        case results = "Results"
    }
}

struct JacRedRawItem: Decodable {
    let tracker: String?
    let details: String?
    let title: String?
    let size: Int64?
    let publishDate: String?
    let category: [Int]?
    let seeders: Int?
    let peers: Int?
    let magnetUri: String?
    let link: String?
    let ffprobe: [FFProbeStream]?
    let languages: [String]?
    let info: JacRedInfo?

    enum CodingKeys: String, CodingKey {
        case tracker = "Tracker"
        case details = "Details"
        case title = "Title"
        case size = "Size"
        case publishDate = "PublishDate"
        case category = "Category"
        case seeders = "Seeders"
        case peers = "Peers"
        case magnetUri = "MagnetUri"
        case link = "Link"
        case ffprobe
        case languages
        case info
    }
}

struct JacRedInfo: Decodable {
    let quality: Int?
    let videotype: String?
    let voices: [String]?
    let seasons: [Int]?
    let types: [String]?
    let sizeName: String?
    let name: String?
    let originalname: String?
    let relased: Int?
}

struct ProwlarrRawItem: Decodable {
    let title: String?
    let indexer: String?
    let size: Int64?
    let publishDate: String?
    let seeders: Int?
    let leechers: Int?
    let downloadUrl: String?
    let magnetUrl: String?
    let infoUrl: String?
    let `protocol`: String?
}

struct FFProbeStream: Decodable, Hashable, Identifiable {
    let index: Int?
    let codecName: String?
    let codecLongName: String?
    let codecType: String?
    let width: Int?
    let height: Int?
    let channels: Int?
    let channelLayout: String?
    let sampleRate: String?
    let tags: [String: String]?

    var id: String {
        "\(index ?? -1)-\(codecType ?? "")-\(codecName ?? "")-\(trackTitle ?? "")"
    }

    enum CodingKeys: String, CodingKey {
        case index
        case codecName = "codec_name"
        case codecLongName = "codec_long_name"
        case codecType = "codec_type"
        case width, height, channels
        case channelLayout = "channel_layout"
        case sampleRate = "sample_rate"
        case tags
    }

    var language: String? {
        tags?["language"] ?? tags?["LANGUAGE"]
    }

    var trackTitle: String? {
        tags?["title"] ?? tags?["TITLE"]
    }

    var channelBadge: String? {
        guard let ch = channels, ch > 0 else { return nil }
        switch ch {
        case 1: return "1.0"
        case 2: return "2.0"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(ch)ch"
        }
    }
}

// MARK: - Parsed & Enriched Release

enum VideoResolution: Int, CaseIterable, Comparable, Hashable, Codable {
    case unknown = 0
    case sd = 480
    case hd = 720
    case fhd = 1080
    case qhd = 1440
    case uhd = 2160

    static func < (lhs: VideoResolution, rhs: VideoResolution) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .uhd: return "4K"
        case .qhd: return "2K"
        case .fhd: return "1080p"
        case .hd: return "720p"
        case .sd: return "SD"
        case .unknown: return "—"
        }
    }
}

enum HDRType: String, CaseIterable, Hashable, Codable {
    case any = "Любой"
    case hdr = "HDR"
    case dolbyVision = "Dolby Vision"
    case sdr = "SDR"

    func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .any: return L10n.t("Любой", "Any", lang: lang)
        case .hdr: return "HDR"
        case .dolbyVision: return "Dolby Vision"
        case .sdr: return "SDR"
        }
    }
}

enum SubtitleFilter: String, CaseIterable, Hashable, Codable {
    case any = "Любые"
    case withSubs = "С субтитрами"
    case russian = "Русские"
    case english = "Английские"

    func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .any: return L10n.t("Любые", "Any", lang: lang)
        case .withSubs: return L10n.t("С субтитрами", "With subtitles", lang: lang)
        case .russian: return L10n.t("Русские", "Russian", lang: lang)
        case .english: return L10n.t("Английские", "English", lang: lang)
        }
    }
}

enum TorrentSortOption: String, CaseIterable, Hashable, Codable {
    case recommended = "Рекомендуемые"
    case seeders = "По сидам"
    case sizeAsc = "Размер ↑"
    case sizeDesc = "Размер ↓"
    case quality = "По качеству"
    case date = "По дате"

    func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .recommended: return L10n.t("Рекомендуемые", "Recommended", lang: lang)
        case .seeders: return L10n.t("По сидам", "Seeders", lang: lang)
        case .sizeAsc: return L10n.t("Размер ↑", "Size ↑", lang: lang)
        case .sizeDesc: return L10n.t("Размер ↓", "Size ↓", lang: lang)
        case .quality: return L10n.t("По качеству", "Quality", lang: lang)
        case .date: return L10n.t("По дате", "Date", lang: lang)
        }
    }
}

struct TorrentRelease: Identifiable, Hashable {
    let id: String
    let title: String
    let trackers: [String]
    let trackerDisplay: String
    let detailsUrl: String?
    let magnetUri: String?
    let torrentLink: String?
    let sizeBytes: Int64
    let sizeFormatted: String
    let publishDate: Date?
    let seeders: Int
    let peers: Int

    // Enriched Lampa-grade metadata
    let resolution: VideoResolution
    let ripSource: String?          // WEB-DL, BDRip, Blu-Ray, Remux, HDRip...
    let videoCodec: String?         // HEVC, H.264, AV1
    let isHDR: Bool
    let isDolbyVision: Bool
    let is3D: Bool
    let voices: [String]
    let seasons: [Int]              // Empty for movies, [1] or [1,2,3] for series
    let seasonLabel: String?        // e.g. "1 сезон" or "1–5 сезоны"
    let episodesLabel: String?      // e.g. "1–8 из 8"
    let hasSubtitles: Bool
    let subtitleLanguages: [String]
    let audioLanguages: [String]
    let audioTracks: [FFProbeStream]
    let subtitleTracks: [FFProbeStream]
    let videoTrack: FFProbeStream?
    let parsedYear: Int?

    var hasDownloadTarget: Bool {
        (magnetUri != nil && !(magnetUri?.isEmpty ?? true)) ||
        (torrentLink != nil && !(torrentLink?.isEmpty ?? true))
    }

    var isSingleVoice: Bool {
        voices.count == 1 || (voices.isEmpty && audioTracks.count <= 2)
    }

    var estimatedEpisodeCount: Int? {
        guard let ep = episodesLabel else { return nil }
        // Parse "1-13 из 13" or "1-13"
        let pattern = #"(\d{1,3})\s*[-–]\s*(\d{1,3})"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let m = regex.firstMatch(in: ep, range: NSRange(ep.startIndex..<ep.endIndex, in: ep)),
           m.numberOfRanges >= 3,
           let r1 = Range(m.range(at: 1), in: ep),
           let r2 = Range(m.range(at: 2), in: ep),
           let a = Int(ep[r1]), let b = Int(ep[r2]), b >= a {
            return b - a + 1
        }
        return nil
    }

    var perEpisodeSizeFormatted: String? {
        perEpisodeSizeFormatted(for: L10n.current)
    }

    func perEpisodeSizeFormatted(for lang: AppLanguage) -> String? {
        guard sizeBytes > 0, let count = estimatedEpisodeCount, count > 1 else { return nil }
        let suffix = lang == .en ? "ep." : "сер."
        return "~\(TorrentParser.formatBytes(sizeBytes / Int64(count))) / \(suffix)"
    }

    func formattedSeasonLabel(for lang: AppLanguage) -> String? {
        guard !seasons.isEmpty else { return seasonLabel }
        if seasons.count == 1 {
            return lang == .en ? "Season \(seasons[0])" : "Сезон \(seasons[0])"
        }
        if let first = seasons.first, let last = seasons.last, last - first + 1 == seasons.count {
            return lang == .en ? "Seasons \(first)–\(last)" : "Сезоны \(first)–\(last)"
        }
        let prefix = lang == .en ? "Seasons " : "Сезоны "
        return prefix + seasons.map(String.init).joined(separator: ", ")
    }

    func formattedEpisodesLabel(for lang: AppLanguage) -> String? {
        guard let ep = episodesLabel, !ep.isEmpty else { return nil }
        if lang == .en {
            let cleaned = ep.replacingOccurrences(of: " из ", with: " of ", options: .caseInsensitive)
            if cleaned.lowercased().hasPrefix("e") {
                return cleaned
            }
            return "ep. \(cleaned)"
        }
        return ep.lowercased().contains("сер") ? ep : "серии \(ep)"
    }

    /// Smart score balancing seeders, resolution, and practical file size (penalizes bloated 100GB+ Remuxes so sane rips appear near top)
    var smartScore: Double {
        let seedScore = log2(Double(max(seeders, 0)) + 1.0) * 16.0
        let qualityScore: Double = {
            switch resolution {
            case .uhd: return 19
            case .qhd: return 17
            case .fhd: return 22
            case .hd: return 14
            case .sd: return 4
            case .unknown: return 0
            }
        }()
        let gb = Double(sizeBytes) / 1_073_741_824.0
        let bloatPenalty: Double
        if gb > 100 { bloatPenalty = -22 }
        else if gb > 60 { bloatPenalty = -10 }
        else { bloatPenalty = 0 }

        let voiceBonus = isSingleVoice ? 6.0 : (voices.isEmpty ? 0.0 : 3.0)
        let deadPenalty = seeders == 0 ? -45.0 : 0.0
        return seedScore + qualityScore + voiceBonus + bloatPenalty + deadPenalty
    }
}
