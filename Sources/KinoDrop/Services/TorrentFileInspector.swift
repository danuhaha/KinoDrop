import Foundation

// MARK: - Minimal Native Bencode Decoder & Torrent File Inspector

enum TorrentInspectError: LocalizedError {
    case missingInfoHash
    case notFoundInCache
    case invalidTorrentFile
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingInfoHash:
            return L10n.t("Не удалось определить infohash этой раздачи.", "Could not determine this release's infohash.")
        case .notFoundInCache:
            return L10n.t("Список файлов для этой раздачи пока не найден в публичном кеше .torrent — её можно отправить целиком в торрент-клиент и выбрать серии там.", "File list for this release is not in the public .torrent cache yet — you can open it in your torrent client and pick episodes there.")
        case .invalidTorrentFile:
            return L10n.t("Не удалось прочитать структуру .torrent файла.", "Failed to read .torrent file structure.")
        case .networkError(let msg):
            return L10n.t("Ошибка загрузки списка файлов: \(msg)", "Failed to load file list: \(msg)")
        }
    }
}

enum TorrentFileKind: String, Hashable {
    case video
    case audio
    case subtitle
    case other

    var label: String {
        label(for: L10n.current)
    }

    func label(for lang: AppLanguage) -> String {
        switch self {
        case .video: return L10n.t("Видео", "Video", lang: lang)
        case .audio: return L10n.t("Озвучка (внеш.)", "Audio (ext.)", lang: lang)
        case .subtitle: return L10n.t("Субтитры", "Subtitles", lang: lang)
        case .other: return L10n.t("Прочее", "Other", lang: lang)
        }
    }

    var systemImage: String {
        switch self {
        case .video: return "film"
        case .audio: return "waveform"
        case .subtitle: return "captions.bubble"
        case .other: return "doc"
        }
    }
}

struct TorrentFileEntry: Identifiable, Hashable {
    let index: Int          // 0-based BEP 53 file index
    let path: String        // relative path inside torrent
    let fileName: String
    let folderPath: String
    let sizeBytes: Int64
    let kind: TorrentFileKind
    let seasonNumber: Int?
    let episodeNumber: Int?

    var id: Int { index }

    var sizeFormatted: String {
        TorrentParser.formatBytes(sizeBytes)
    }

    var episodeBadge: String? {
        if let s = seasonNumber, let e = episodeNumber {
            return String(format: "S%02dE%02d", s, e)
        }
        if let e = episodeNumber {
            return String(format: "E%02d", e)
        }
        return nil
    }
}

struct InspectedTorrent: Hashable {
    let infoHash: String
    let rootName: String
    let files: [TorrentFileEntry]
    let totalBytes: Int64
    let rawTorrentData: Data?

    var videoFiles: [TorrentFileEntry] { files.filter { $0.kind == .video } }
    var audioFiles: [TorrentFileEntry] { files.filter { $0.kind == .audio } }
    var subtitleFiles: [TorrentFileEntry] { files.filter { $0.kind == .subtitle } }
    var externalAudioFolders: [String] {
        let folders = audioFiles.map(\.folderPath).filter { !$0.isEmpty }
        return Array(Set(folders)).sorted()
    }
}

final class TorrentFileInspector {
    static let shared = TorrentFileInspector()

    private let session: URLSession
    private let lock = NSLock()
    private var cache: [String: InspectedTorrent] = [:]
    private var httpCacheCooldownUntil: Date?

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 5.0
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"
        ]
        self.session = URLSession(configuration: config)
    }

    private func cached(for key: String) -> InspectedTorrent? {
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    private func storeCache(_ value: InspectedTorrent, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        cache[key] = value
    }

    private var isHttpCacheInCooldown: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = httpCacheCooldownUntil else { return false }
        return until > Date()
    }

    private func markHttpCacheCooldown() {
        lock.lock()
        defer { lock.unlock() }
        httpCacheCooldownUntil = Date().addingTimeInterval(180)
    }

    private func clearHttpCacheCooldown() {
        lock.lock()
        defer { lock.unlock() }
        httpCacheCooldownUntil = nil
    }

    static func extractInfoHash(from magnetUri: String?) -> String? {
        guard let magnet = magnetUri else { return nil }
        let pattern = #"btih:([0-9a-fA-F]{40}|[A-Z2-7a-z2-7]{32})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: magnet, range: NSRange(magnet.startIndex..<magnet.endIndex, in: magnet)),
              let range = Range(match.range(at: 1), in: magnet) else {
            return nil
        }
        let raw = String(magnet[range])
        if raw.count == 40 {
            return raw.uppercased()
        }
        // Base32 -> hex conversion if magnet uses 32-char base32 hash
        if raw.count == 32, let decoded = base32Decode(raw) {
            return decoded.map { String(format: "%02X", $0) }.joined()
        }
        return nil
    }

    /// Builds a BEP 53 magnet URI with `so=` parameter restricting download to chosen file indices
    static func magnetWithSelectedFiles(baseMagnet: String, selectedIndices: Set<Int>, totalFiles: Int) -> String {
        guard !selectedIndices.isEmpty, selectedIndices.count < totalFiles else {
            return baseMagnet
        }
        let sorted = selectedIndices.sorted()
        // Compact consecutive indices into ranges per BEP 53: e.g. 0-2,5,8-10
        var ranges: [String] = []
        var start = sorted[0]
        var prev = sorted[0]
        for idx in sorted.dropFirst() {
            if idx == prev + 1 {
                prev = idx
            } else {
                ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
                start = idx
                prev = idx
            }
        }
        ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
        let soValue = ranges.joined(separator: ",")

        // Remove any existing so= parameter first
        let cleaned = baseMagnet.replacingOccurrences(of: #"&so=[^&]*"#, with: "", options: .regularExpression)
        return cleaned + "&so=\(soValue)"
    }

    func inspect(
        release: TorrentRelease,
        torrServerFallback: (() async throws -> InspectedTorrent?)? = nil
    ) async throws -> InspectedTorrent {
        let extractedHash = Self.extractInfoHash(from: release.magnetUri ?? release.torrentLink)
        if let h = extractedHash, let hit = cached(for: h) {
            return hit
        }

        // 1. If release has a direct HTTP .torrent link, try it quickly
        if let link = release.torrentLink, link.lowercased().hasPrefix("http"), let url = URL(string: link) {
            if let hit = cached(for: link) { return hit }
            if let (data, resp) = try? await session.data(from: url),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
               data.first == UInt8(ascii: "d"),
               let parsed = parseTorrent(data: data, infoHash: extractedHash ?? release.id) {
                storeCache(parsed, for: link)
                if let h = extractedHash { storeCache(parsed, for: h) }
                return parsed
            }
        }

        // 2. Try public .torrent cache (itorrents.org) with short timeout unless already known blocked without VPN
        if let infoHash = extractedHash, !isHttpCacheInCooldown {
            let candidateURLs = [
                "https://itorrents.org/torrent/\(infoHash).torrent",
                "https://itorrents.org/torrent/\(infoHash.lowercased()).torrent"
            ]
            var hadNetworkFailure = false

            for urlStr in candidateURLs {
                guard let url = URL(string: urlStr) else { continue }
                do {
                    let (data, response) = try await session.data(from: url)
                    if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       data.first == UInt8(ascii: "d"),
                       let parsed = parseTorrent(data: data, infoHash: infoHash) {
                        clearHttpCacheCooldown()
                        storeCache(parsed, for: infoHash)
                        return parsed
                    }
                    // HTTP 404 means cache host is reachable, just missing this torrent — don't cooldown.
                    // Any 403/5xx/HTML block page means cache host is blocked/broken -> cooldown & use TorrServer!
                    if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                        clearHttpCacheCooldown()
                        break
                    }
                    hadNetworkFailure = true
                    break
                } catch {
                    hadNetworkFailure = true
                    break
                }
            }

            if hadNetworkFailure {
                markHttpCacheCooldown()
            }
        }

        // 3. Zero-VPN fallback: fetch file tree directly via TorrServer (BitTorrent DHT + trackers)
        if let fallback = torrServerFallback {
            if let inspected = try? await fallback(), !inspected.files.isEmpty {
                let cacheKey = extractedHash ?? inspected.infoHash
                storeCache(inspected, for: cacheKey)
                return inspected
            }
        }

        if extractedHash == nil && (release.torrentLink?.isEmpty ?? true) {
            throw TorrentInspectError.missingInfoHash
        }
        throw TorrentInspectError.notFoundInCache
    }

    /// Builds an `InspectedTorrent` from TorrServer `file_stats` (works without VPN via BitTorrent DHT/trackers).
    func buildInspectedTorrent(infoHash: String, rootName: String, fileStats: [(id: Int, path: String, length: Int64)]) -> InspectedTorrent? {
        var entries: [TorrentFileEntry] = []
        for stat in fileStats {
            let comps = stat.path
                .replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/")
                .map(String.init)
            guard !comps.isEmpty else { continue }
            let fileName = comps.last ?? "file_\(stat.id)"
            if fileName.hasPrefix("_____padding_file") { continue }

            let folderPath = comps.dropLast().joined(separator: " / ")
            let fullPath = comps.joined(separator: "/")
            let kind = classifyFile(fileName: fileName, folderPath: folderPath)
            let (season, episode) = extractSeasonEpisode(from: fullPath)

            entries.append(TorrentFileEntry(
                index: max(0, stat.id - 1),
                path: fullPath,
                fileName: fileName,
                folderPath: folderPath,
                sizeBytes: stat.length,
                kind: kind,
                seasonNumber: season,
                episodeNumber: episode
            ))
        }

        guard !entries.isEmpty else { return nil }
        let total = entries.reduce(Int64(0)) { $0 + $1.sizeBytes }
        return InspectedTorrent(
            infoHash: infoHash.uppercased(),
            rootName: rootName,
            files: entries,
            totalBytes: total,
            rawTorrentData: nil
        )
    }

    // MARK: - Bencode Parsing

    private enum BValue {
        case int(Int64)
        case bytes(Data)
        case list([BValue])
        case dict([String: BValue])

        var stringValue: String? {
            if case .bytes(let d) = self {
                return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1251)
            }
            return nil
        }

        var intValue: Int64? {
            if case .int(let n) = self { return n }
            return nil
        }

        var listValue: [BValue]? {
            if case .list(let l) = self { return l }
            return nil
        }

        var dictValue: [String: BValue]? {
            if case .dict(let d) = self { return d }
            return nil
        }
    }

    private func parseTorrent(data: Data, infoHash: String) -> InspectedTorrent? {
        var cursor = 0
        guard let root = decodeBencode(data, index: &cursor)?.dictValue,
              let info = root["info"]?.dictValue else {
            return nil
        }

        let rootName = info["name.utf-8"]?.stringValue ?? info["name"]?.stringValue ?? "Torrent"
        var entries: [TorrentFileEntry] = []

        if let filesList = info["files"]?.listValue {
            for (idx, item) in filesList.enumerated() {
                guard let fdict = item.dictValue else { continue }
                let length = fdict["length"]?.intValue ?? 0
                let pathComps = (fdict["path.utf-8"]?.listValue ?? fdict["path"]?.listValue ?? [])
                    .compactMap(\.stringValue)
                guard !pathComps.isEmpty else { continue }

                let fileName = pathComps.last ?? "file_\(idx)"
                // Skip BitTorrent padding files
                if fileName.hasPrefix("_____padding_file") { continue }

                let folderPath = pathComps.dropLast().joined(separator: " / ")
                let fullPath = pathComps.joined(separator: "/")
                let kind = classifyFile(fileName: fileName, folderPath: folderPath)
                let (season, episode) = extractSeasonEpisode(from: fullPath)

                entries.append(TorrentFileEntry(
                    index: idx,
                    path: fullPath,
                    fileName: fileName,
                    folderPath: folderPath,
                    sizeBytes: length,
                    kind: kind,
                    seasonNumber: season,
                    episodeNumber: episode
                ))
            }
        } else if let length = info["length"]?.intValue {
            let kind = classifyFile(fileName: rootName, folderPath: "")
            let (season, episode) = extractSeasonEpisode(from: rootName)
            entries.append(TorrentFileEntry(
                index: 0,
                path: rootName,
                fileName: rootName,
                folderPath: "",
                sizeBytes: length,
                kind: kind,
                seasonNumber: season,
                episodeNumber: episode
            ))
        }

        guard !entries.isEmpty else { return nil }
        let total = entries.reduce(Int64(0)) { $0 + $1.sizeBytes }
        return InspectedTorrent(
            infoHash: infoHash,
            rootName: rootName,
            files: entries,
            totalBytes: total,
            rawTorrentData: data
        )
    }

    private func decodeBencode(_ data: Data, index: inout Int) -> BValue? {
        guard index < data.count else { return nil }
        let byte = data[index]

        if byte == UInt8(ascii: "i") {
            index += 1
            let start = index
            while index < data.count && data[index] != UInt8(ascii: "e") { index += 1 }
            guard index < data.count,
                  let s = String(data: data[start..<index], encoding: .ascii),
                  let val = Int64(s) else { return nil }
            index += 1
            return .int(val)
        }

        if byte == UInt8(ascii: "l") {
            index += 1
            var items: [BValue] = []
            while index < data.count && data[index] != UInt8(ascii: "e") {
                guard let v = decodeBencode(data, index: &index) else { return nil }
                items.append(v)
            }
            guard index < data.count else { return nil }
            index += 1
            return .list(items)
        }

        if byte == UInt8(ascii: "d") {
            index += 1
            var dict: [String: BValue] = [:]
            while index < data.count && data[index] != UInt8(ascii: "e") {
                guard let kVal = decodeBencode(data, index: &index),
                      let key = kVal.stringValue else { return nil }
                // Skip huge `pieces` byte blob fast without keeping it in memory if needed, still decode cleanly
                guard let v = decodeBencode(data, index: &index) else { return nil }
                if key != "pieces" {
                    dict[key] = v
                }
            }
            guard index < data.count else { return nil }
            index += 1
            return .dict(dict)
        }

        // Byte string: <len>:<bytes>
        if byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") {
            let start = index
            while index < data.count && data[index] != UInt8(ascii: ":") { index += 1 }
            guard index < data.count,
                  let lenStr = String(data: data[start..<index], encoding: .ascii),
                  let len = Int(lenStr), len >= 0 else { return nil }
            index += 1
            guard index + len <= data.count else { return nil }
            let slice = data.subdata(in: index..<(index + len))
            index += len
            return .bytes(slice)
        }

        return nil
    }

    private func classifyFile(fileName: String, folderPath: String) -> TorrentFileKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let videoExts: Set<String> = ["mkv", "mp4", "avi", "mov", "m4v", "ts", "m2ts", "wmv", "webm", "mpg", "mpeg", "iso"]
        let audioExts: Set<String> = ["mka", "ac3", "eac3", "dts", "dtshd", "aac", "flac", "mp3", "ogg", "opus", "wav", "thd"]
        let subExts: Set<String> = ["srt", "ass", "ssa", "sub", "idx", "vtt", "sup", "pgs"]

        if videoExts.contains(ext) { return .video }
        if audioExts.contains(ext) { return .audio }
        if subExts.contains(ext) { return .subtitle }
        return .other
    }

    private func extractSeasonEpisode(from path: String) -> (Int?, Int?) {
        // 1. Standard S01E05 or 1x05 anywhere in path
        let patterns = [
            #"S(\d{1,2})[\s._-]*E(\d{1,3})"#,
            #"\b(\d{1,2})x(\d{1,3})\b"#
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..<path.endIndex, in: path)),
               match.numberOfRanges >= 3,
               let r1 = Range(match.range(at: 1), in: path),
               let r2 = Range(match.range(at: 2), in: path) {
                return (Int(path[r1]), Int(path[r2]))
            }
        }

        // 2. Detect season from folder/path if present ("Season 3", "Сезон 3", "3 сезон", "S03")
        var detectedSeason: Int? = nil
        let seasonPatterns = [
            #"(?:season|сезон)\s*[:._-]?\s*(\d{1,2})\b"#,
            #"\b(\d{1,2})\s*(?:season|сезон)\b"#,
            #"\bS(\d{1,2})\b"#
        ]
        for pat in seasonPatterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..<path.endIndex, in: path)),
               let r1 = Range(match.range(at: 1), in: path),
               let s = Int(path[r1]), s > 0, s <= 50 {
                detectedSeason = s
                break
            }
        }

        // 3. Detect episode number from filename ("E04", "Episode 4", "4 серия", "серия 4", or leading "04. Name" / "04 - Name")
        let fileName = (path as NSString).lastPathComponent
        let epPatterns = [
            #"(?:^|[\s._\-\(\[])(?:E|Ep\.?\s*|Episode\s*|серия\s*)(\d{1,3})\b"#,
            #"\b(\d{1,3})\s*(?:серия|сер\.?)\b"#,
            #"^(\d{1,3})[\s._\-]+"#
        ]
        for pat in epPatterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: fileName, range: NSRange(fileName.startIndex..<fileName.endIndex, in: fileName)),
               let r1 = Range(match.range(at: 1), in: fileName),
               let e = Int(fileName[r1]), e > 0, e <= 500 {
                return (detectedSeason, e)
            }
        }

        return (detectedSeason, nil)
    }

    private static func base32Decode(_ input: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var lookup: [Character: UInt32] = [:]
        for (i, c) in alphabet.enumerated() { lookup[c] = UInt32(i) }

        var buffer: UInt32 = 0
        var bitsLeft = 0
        var out = Data()
        for ch in input.uppercased() {
            if ch == "=" { break }
            guard let val = lookup[ch] else { return nil }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                out.append(UInt8((buffer >> bitsLeft) & 0xFF))
            }
        }
        return out
    }
}
