import Foundation

/// Lampa-inspired torrent metadata parser combining JacRed `info`, `ffprobe` streams, and title heuristics.
enum TorrentParser {

    // Curated high-signal voiceover & dubbing studio dictionary inspired by Lampa's voices.js
    private static let knownVoices: [String] = [
        "Дубляж", "Русский дубляж", "Пифагор", "Мосфильм", "Невафильм",
        "Red Head Sound", "RHS", "LostFilm", "Кубик в Кубе", "HDRezka", "Rezka",
        "NewStudio", "AlexFilm", "Amedia", "Амедиа", "TVShows", "Jaskier",
        "BaibaKo", "ColdFilm", "Kerob", "Flarrow Films", "TVG", "Octopus",
        "Дубляж (СНГ)", "СНГ", "СВ-Дубль", "Уолт Дисней", "Paramount",
        "AniLibria", "AniDUB", "SHIZA Project", "StudioBand", "Студийная Банда",
        "SovetRomantica", "Dream Cast", "Crunchyroll", "Wakanim",
        "Гоблин", "Д. Пучков", "Пучков", "Ю. Сербин", "Сербин", "А. Гаврилов", "Гаврилов",
        "Ю. Живов", "Живов", "В. Горчаков", "Горчаков", "Л. Володарский", "Володарский",
        "П. Гланц", "Гланц", "Кураж-Бамбей", "Сыендук", "ViruseProject",
        "IdeaFilm", "Novamedia", "Gear", "LineFilm", "RuDub", "LE-Production",
        "HDrezka Studio", "Кинопоиск", "Okko", "Иви", "Start", "Wink",
        "Netflix", "Apple TV", "Amazon", "Fox", "Selena International",
        "Omicron", "Омикрон", "Д. Есарев", "Есарев", "Оригинал"
    ]

    private static let isoDateFormatters: [DateFormatter] = {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            return df
        }
    }()

    static func parse(raw: JacRedRawItem, isSeries: Bool) -> TorrentRelease {
        let title = (raw.title ?? L10n.t("Без названия", "Untitled")).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = title.lowercased()
        let ffprobe = raw.ffprobe ?? []

        let videoTrack = ffprobe.first { $0.codecType?.lowercased() == "video" }
        let audioTracks = ffprobe.filter { $0.codecType?.lowercased() == "audio" }
        let subtitleTracks = ffprobe.filter { $0.codecType?.lowercased() == "subtitle" }

        // 1. Resolution: max of title, info.quality, and ffprobe video dimensions (just like Lampa's quality.js)
        let titleRes = parseResolutionFromTitle(lower)
        let infoRes = mapHeightToResolution(raw.info?.quality ?? 0)
        let videoRes = mapDimensionsToResolution(width: videoTrack?.width ?? 0, height: videoTrack?.height ?? 0)
        let resolution = max(titleRes, max(infoRes, videoRes))

        // 2. Rip Source
        let ripSource = parseRipSource(title)

        // 3. Video Codec
        let videoCodec = parseVideoCodec(title: lower, videoTrack: videoTrack)

        // 4. HDR & Dolby Vision & 3D
        let videotype = raw.info?.videotype?.lowercased() ?? ""
        let isDolbyVision = videotype.contains("dolby") || videotype == "dv"
            || lower.contains("dolby vision") || matchesRegex(title, pattern: #"\b(dv|dovi)\b"#)
        let isHDR = isDolbyVision || videotype.contains("hdr")
            || matchesRegex(title, pattern: #"\b(hdr|hdr10|hdr10\+|hlg)\b"#)
        let is3D = matchesRegex(title, pattern: #"\b(3d|half-sbs|half-ou|anaglyph|bd3d)\b"#)

        // 5. Voices (union of info.voices + title matched voices + ffprobe hints)
        let voices = parseVoices(title: title, infoVoices: raw.info?.voices ?? [], audioTracks: audioTracks)

        // 6. Seasons & Episodes
        let parsedSeasons = parseSeasons(title: title, infoSeasons: raw.info?.seasons, isSeries: isSeries)
        let episodesLabel = isSeries ? parseEpisodes(title: title) : nil
        let seasonLabel = formatSeasonLabel(seasons: parsedSeasons, isSeries: isSeries)

        // 7. Subtitles & Languages
        var subLangs = Set<String>()
        for sub in subtitleTracks {
            if let lang = normalizeLanguage(sub.language) {
                subLangs.insert(lang)
            }
        }
        var audioLangs = Set<String>()
        for aud in audioTracks {
            if let lang = normalizeLanguage(aud.language) {
                audioLangs.insert(lang)
            }
        }
        for lang in raw.languages ?? [] {
            if let norm = normalizeLanguage(lang) {
                audioLangs.insert(norm)
            }
        }

        let hasSubInTitle = matchesRegex(title, pattern: #"(?:^|[\s,/\(\|])(ст|sub|subs|субтитры)(?:$|[\s,/\)\|])"#)
        let hasSubtitles = !subtitleTracks.isEmpty || hasSubInTitle
        if hasSubInTitle && subLangs.isEmpty {
            subLangs.insert("RUS")
        }

        // 8. Trackers
        let trackerRaw = raw.tracker ?? ""
        let trackers = trackerRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let trackerDisplay = trackers.isEmpty ? "tracker" : trackers.joined(separator: ", ")

        // 9. Size
        let sizeBytes = raw.size ?? 0
        let sizeFormatted: String
        if let sn = raw.info?.sizeName, !sn.isEmpty {
            sizeFormatted = sn
        } else {
            sizeFormatted = formatBytes(sizeBytes)
        }

        // 10. Publish Date
        let publishDate = parseDate(raw.publishDate)

        // 11. Parsed Year
        let parsedYear = raw.info?.relased ?? parseYear(title)

        // 12. Stable ID
        let idSource = raw.magnetUri ?? raw.link ?? "\(title)|\(sizeBytes)|\(trackerDisplay)"
        let id = stableHash(idSource)

        return TorrentRelease(
            id: id,
            title: title,
            trackers: trackers,
            trackerDisplay: trackerDisplay,
            detailsUrl: raw.details,
            magnetUri: raw.magnetUri,
            torrentLink: raw.link,
            sizeBytes: sizeBytes,
            sizeFormatted: sizeFormatted,
            publishDate: publishDate,
            seeders: raw.seeders ?? 0,
            peers: raw.peers ?? 0,
            resolution: resolution,
            ripSource: ripSource,
            videoCodec: videoCodec,
            isHDR: isHDR,
            isDolbyVision: isDolbyVision,
            is3D: is3D,
            voices: voices,
            seasons: parsedSeasons,
            seasonLabel: seasonLabel,
            episodesLabel: episodesLabel,
            hasSubtitles: hasSubtitles,
            subtitleLanguages: Array(subLangs).sorted(),
            audioLanguages: Array(audioLangs).sorted(),
            audioTracks: audioTracks,
            subtitleTracks: subtitleTracks,
            videoTrack: videoTrack,
            parsedYear: parsedYear
        )
    }

    // MARK: - Helpers

    static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", mb)
    }

    private static func parseResolutionFromTitle(_ lower: String) -> VideoResolution {
        if lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd") || matchesRegex(lower, pattern: #"\b2160\b"#) { return .uhd }
        if lower.contains("1440p") || lower.contains("2k") { return .qhd }
        if lower.contains("1080p") || lower.contains("1080i") || lower.contains("fhd") || matchesRegex(lower, pattern: #"(?:bdrip|web-?dl|webrip|hdtv|remux)[\s._/-]+1080\b"#) { return .fhd }
        if lower.contains("720p") || matchesRegex(lower, pattern: #"(?:bdrip|web-?dl|webrip|hdtv)[\s._/-]+720\b"#) { return .hd }
        if lower.contains("480p") || lower.contains("576p") || lower.contains("dvdrip") { return .sd }
        return .unknown
    }

    private static func mapHeightToResolution(_ h: Int) -> VideoResolution {
        switch h {
        case 2000...: return .uhd
        case 1300..<2000: return .qhd
        case 900..<1300: return .fhd
        case 650..<900: return .hd
        case 240..<650: return .sd
        default: return .unknown
        }
    }

    private static func mapDimensionsToResolution(width: Int, height: Int) -> VideoResolution {
        if width >= 3500 || height >= 1900 { return .uhd }
        if width >= 2400 || height >= 1300 { return .qhd }
        if width >= 1700 || height >= 900 { return .fhd }
        if width >= 1150 || height >= 650 { return .hd }
        if width > 0 || height > 0 { return .sd }
        return .unknown
    }

    private static func parseRipSource(_ title: String) -> String? {
        let patterns: [(String, String)] = [
            (#"bdremux|remux"#, "Remux"),
            (#"uhd\s*blu-?ray|blu-?ray\s*disc"#, "Blu-Ray"),
            (#"web-?dlrip"#, "WEB-DLRip"),
            (#"web-?dl"#, "WEB-DL"),
            (#"web-?rip"#, "WEBRip"),
            (#"bdrip"#, "BDRip"),
            (#"blu-?ray"#, "Blu-Ray"),
            (#"hdrip"#, "HDRip"),
            (#"hdtv"#, "HDTV"),
            (#"dvdrip"#, "DVDRip"),
            (#"ts|camrip|telecine"#, "TS/CAM")
        ]
        for (pat, label) in patterns {
            if matchesRegex(title, pattern: #"\b(?:"# + pat + #")\b"#) {
                return label
            }
        }
        return nil
    }

    private static func parseVideoCodec(title lower: String, videoTrack: FFProbeStream?) -> String? {
        if let codec = videoTrack?.codecName?.lowercased() {
            if codec.contains("hevc") || codec.contains("265") { return "HEVC" }
            if codec.contains("264") || codec.contains("avc") { return "H.264" }
            if codec.contains("av1") { return "AV1" }
            if codec.contains("vp9") { return "VP9" }
        }
        if lower.contains("hevc") || lower.contains("x265") || lower.contains("h.265") || lower.contains("h265") {
            return "HEVC"
        }
        if lower.contains("av1") { return "AV1" }
        if lower.contains("x264") || lower.contains("h.264") || lower.contains("h264") || lower.contains("avc") {
            return "H.264"
        }
        return nil
    }

    private static func parseVoices(title: String, infoVoices: [String], audioTracks: [FFProbeStream]) -> [String] {
        var result: [String] = []
        var seenLower = Set<String>()

        func add(_ v: String) {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if !seenLower.contains(key) {
                seenLower.insert(key)
                result.append(trimmed)
            }
        }

        // 1. Trust JacRed's pre-parsed info.voices first
        for v in infoVoices {
            add(v)
        }

        // 2. Match known studios in title
        let lowerTitle = title.lowercased()
        for studio in knownVoices {
            if lowerTitle.contains(studio.lowercased()) {
                add(studio)
            }
        }

        // 3. Abbreviations in Russian tracker titles (ДБ = Дубляж, ЛМ/ПМ/ПД)
        if matchesRegex(title, pattern: #"(?:^|[\s,/\(\|])(дб|дубляж|dub)(?:$|[\s,/\)\|])"#) {
            add("Дубляж")
        }

        // 4. Original audio detection via ffprobe or title (always surface "Оригинал (ENG)" when an English audio stream is present!)
        let hasEnglishAudio = audioTracks.contains { ($0.language?.lowercased() ?? "") == "eng" }
            || matchesRegex(title, pattern: #"(?:^|[\s,/\(\|\[+])(eng|англ|original|оригинал)(?:$|[\s,/\)\|\]+])"#)
        if hasEnglishAudio {
            // Remove generic "Оригинал" if we add the clearer "Оригинал (ENG)"
            result.removeAll { $0.lowercased() == "оригинал" }
            seenLower.remove("оригинал")
            add("Оригинал (ENG)")
        }

        return result
    }

    private static func parseSeasons(title: String, infoSeasons: [Int]?, isSeries: Bool) -> [Int] {
        if let info = infoSeasons, !info.isEmpty {
            return Array(Set(info.filter { $0 > 0 && $0 < 60 })).sorted()
        }
        guard isSeries else { return [] }

        // Range patterns: [S01-05], 1-5 сезон, Сезоны 1-5
        let rangePatterns = [
            #"\[S(\d{1,2})\s*[-–]\s*S?(\d{1,2})\]"#,
            #"(?:сезон[ы]?|seasons?)\s*:?\s*(\d{1,2})\s*[-–]\s*(\d{1,2})"#,
            #"(\d{1,2})\s*[-–]\s*(\d{1,2})\s*(?:сезон[а-я]*|seasons?)"#
        ]
        for pat in rangePatterns {
            if let groups = firstMatchGroups(in: title, pattern: pat), groups.count >= 2,
               let start = Int(groups[0]), let end = Int(groups[1]), start <= end, end <= 50 {
                return Array(start...end)
            }
        }

        // Single season patterns
        let singlePatterns = [
            #"(\d{1,2})\s*(?:сезон|season)"#,
            #"(?:сезон|season)\s*:?\s*(\d{1,2})"#,
            #"\b(\d{1,2})x\d{1,2}\b"#,
            #"\bS(\d{1,2})E\d{1,2}\b"#,
            #"\bS(\d{1,2})\b"#
        ]
        for pat in singlePatterns {
            if let groups = firstMatchGroups(in: title, pattern: pat), let num = Int(groups[0]), num > 0, num <= 50 {
                return [num]
            }
        }

        return []
    }

    private static func parseEpisodes(title: String) -> String? {
        let patterns = [
            #"(?:серии|серия|episodes?|ep\.?)\s*:?\s*(\d{1,3}\s*[-–]\s*\d{1,3}(?:\s*из\s*\d{1,3})?)"#,
            #"(\d{1,3}\s*[-–]\s*\d{1,3})\s*(?:сери[яий]|из\s*\d{1,3})"#,
            #"\[(\d{1,3}\s*[-–]\s*\d{1,3}\s*из\s*\d{1,3})\]"#,
            #"\((\d{1,3}\s*[-–]\s*\d{1,3}\s*из\s*\d{1,3})\)"#,
            #"S\d{1,2}(E\d{1,2}(?:[-–]E?\d{1,2})?)"#
        ]
        for pat in patterns {
            if let groups = firstMatchGroups(in: title, pattern: pat), !groups[0].isEmpty {
                return groups[0].replacingOccurrences(of: "  ", with: " ")
            }
        }
        return nil
    }

    private static func formatSeasonLabel(seasons: [Int], isSeries: Bool) -> String? {
        guard isSeries, !seasons.isEmpty else { return nil }
        if seasons.count == 1 {
            return "Сезон \(seasons[0])"
        }
        if let first = seasons.first, let last = seasons.last, last - first + 1 == seasons.count {
            return "Сезоны \(first)–\(last)"
        }
        return "Сезоны " + seasons.map(String.init).joined(separator: ", ")
    }

    private static func parseYear(_ title: String) -> Int? {
        if let g = firstMatchGroups(in: title, pattern: #"\(((?:19|20)\d{2})(?:[-–](?:19|20)\d{2})?\)"#), let y = Int(g[0]) {
            return y
        }
        if let g = firstMatchGroups(in: title, pattern: #"\b((?:19|20)\d{2})\b"#), let y = Int(g[0]) {
            return y
        }
        return nil
    }

    private static func normalizeLanguage(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return nil }
        switch raw {
        case "ru", "rus", "russian", "русский": return "RUS"
        case "en", "eng", "english", "английский": return "ENG"
        case "uk", "ukr", "ukrainian", "украинский": return "UKR"
        case "ja", "jpn", "japanese": return "JPN"
        case "ko", "kor", "korean": return "KOR"
        case "fr", "fre", "fra", "french": return "FRA"
        case "de", "ger", "deu", "german": return "DEU"
        case "es", "spa", "spanish": return "SPA"
        case "it", "ita", "italian": return "ITA"
        case "zh", "chi", "zho", "chinese": return "ZHO"
        case "und": return nil
        default: return raw.uppercased()
        }
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        for df in isoDateFormatters {
            if let d = df.date(from: raw) {
                return d
            }
        }
        return nil
    }

    private static func matchesRegex(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func firstMatchGroups(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range), match.numberOfRanges > 1 else {
            return nil
        }
        var groups: [String] = []
        for idx in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text) {
                groups.append(String(text[r]))
            }
        }
        return groups
    }

    private static func stableHash(_ input: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 16)
    }
}
