import Foundation

enum ParserError: LocalizedError {
    case missingURL
    case invalidURL
    case httpError(Int, String)
    case networkError(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingURL:
            return L10n.t("Не указан адрес парсера в настройках.", "Parser URL is not configured in Settings.")
        case .invalidURL:
            return L10n.t("Некорректный URL парсера.", "Invalid parser URL.")
        case .httpError(let code, let host):
            return L10n.t("Парсер \(host) ответил ошибкой HTTP \(code).", "Parser \(host) returned HTTP \(code).")
        case .networkError(let msg):
            return L10n.t("Ошибка подключения к парсеру: \(msg)", "Failed to connect to parser: \(msg)")
        case .emptyResponse:
            return L10n.t("Парсер вернул пустой или нераспознанный ответ.", "Parser returned an empty or unrecognized response.")
        }
    }
}

final class JacRedService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 28
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Accept": "application/json, text/plain, */*"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Normalize parser URL just like Lampa: automatically migrates legacy `jacred.xyz` -> `jac.red`
    static func normalizeBaseURL(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if !cleaned.lowercased().hasPrefix("http://") && !cleaned.lowercased().hasPrefix("https://") {
            cleaned = "https://\(cleaned)"
        }
        cleaned = cleaned.replacingOccurrences(of: "jacred.xyz", with: "jac.red", options: .caseInsensitive)
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned
    }

    /// Search torrents for a TMDB Movie/Series detail
    func searchTorrents(for detail: MediaDetail, customQuery: String? = nil, settings: AppSettings) async throws -> [TorrentRelease] {
        let endpoints = activeEndpoints(settings: settings)
        guard !endpoints.isEmpty else { throw ParserError.missingURL }

        let isSeries = detail.item.kind == .tv
        let queryText = (customQuery?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customQuery!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (detail.englishTitle ?? detail.item.originalTitle)

        var allReleases: [TorrentRelease] = []
        var firstError: Error?

        for (baseUrl, apiKey) in endpoints {
            do {
                let releases: [TorrentRelease]
                switch settings.parserType {
                case .jackett:
                    releases = try await fetchJackett(
                        baseUrl: baseUrl,
                        apiKey: apiKey,
                        query: queryText,
                        title: customQuery == nil ? detail.item.title : nil,
                        originalTitle: customQuery == nil ? (detail.englishTitle ?? detail.item.originalTitle) : nil,
                        year: detail.item.year,
                        isSeries: isSeries,
                        isAnime: detail.isAnime,
                        genres: detail.genres.map(\.name)
                    )
                case .prowlarr:
                    releases = try await fetchProwlarr(
                        baseUrl: baseUrl,
                        apiKey: apiKey,
                        query: queryText,
                        isSeries: isSeries,
                        isAnime: detail.isAnime
                    )
                }
                allReleases.append(contentsOf: releases)
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        if allReleases.isEmpty, let err = firstError {
            throw err
        }

        return deduplicate(allReleases)
    }

    /// Direct raw search across the parser without TMDB card
    func searchRaw(query: String, settings: AppSettings) async throws -> [TorrentRelease] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let endpoints = activeEndpoints(settings: settings)
        guard !endpoints.isEmpty else { throw ParserError.missingURL }

        var allReleases: [TorrentRelease] = []
        var firstError: Error?

        for (baseUrl, apiKey) in endpoints {
            do {
                let releases: [TorrentRelease]
                switch settings.parserType {
                case .jackett:
                    releases = try await fetchJackett(
                        baseUrl: baseUrl,
                        apiKey: apiKey,
                        query: trimmed,
                        title: nil,
                        originalTitle: nil,
                        year: nil,
                        isSeries: false,
                        isAnime: false,
                        genres: [],
                        rawMode: true
                    )
                case .prowlarr:
                    releases = try await fetchProwlarr(
                        baseUrl: baseUrl,
                        apiKey: apiKey,
                        query: trimmed,
                        isSeries: false,
                        isAnime: false,
                        rawMode: true
                    )
                }
                allReleases.append(contentsOf: releases)
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        if allReleases.isEmpty, let err = firstError {
            throw err
        }

        return deduplicate(allReleases)
    }

    func testConnection(settings: AppSettings) async -> Result<String, Error> {
        let base = Self.normalizeBaseURL(settings.parserUrl)
        guard !base.isEmpty else { return .failure(ParserError.missingURL) }
        do {
            let sample = try await fetchJackett(
                baseUrl: base,
                apiKey: settings.parserApiKey,
                query: "Interstellar",
                title: "Интерстеллар",
                originalTitle: "Interstellar",
                year: "2014",
                isSeries: false,
                isAnime: false,
                genres: []
            )
            return .success(L10n.t("Подключено к \(base) — найдено \(sample.count) раздач", "Connected to \(base) — found \(sample.count) releases", lang: settings.language))
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Private

    private func activeEndpoints(settings: AppSettings) -> [(String, String)] {
        var list: [(String, String)] = []
        let primary = Self.normalizeBaseURL(settings.parserUrl)
        if !primary.isEmpty {
            list.append((primary, settings.parserApiKey))
        }
        if settings.useSecondaryParser {
            let secondary = Self.normalizeBaseURL(settings.secondaryParserUrl)
            if !secondary.isEmpty {
                list.append((secondary, settings.secondaryParserApiKey))
            }
        }
        return list
    }

    private func fetchJackett(
        baseUrl: String,
        apiKey: String,
        query: String,
        title: String?,
        originalTitle: String?,
        year: String?,
        isSeries: Bool,
        isAnime: Bool,
        genres: [String],
        rawMode: Bool = false
    ) async throws -> [TorrentRelease] {
        guard var components = URLComponents(string: "\(baseUrl)/api/v2.0/indexers/all/results") else {
            throw ParserError.invalidURL
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "apikey", value: apiKey.isEmpty ? "1" : apiKey),
            URLQueryItem(name: "Query", value: query)
        ]

        if !rawMode {
            if let title = title, !title.isEmpty {
                items.append(URLQueryItem(name: "title", value: title))
            }
            if let orig = originalTitle, !orig.isEmpty {
                items.append(URLQueryItem(name: "title_original", value: orig))
            }
            if let year = year, !year.isEmpty {
                items.append(URLQueryItem(name: "year", value: year))
            }
            items.append(URLQueryItem(name: "is_serial", value: isSeries ? "2" : "1"))
            if !genres.isEmpty {
                items.append(URLQueryItem(name: "genres", value: genres.joined(separator: ",")))
            }
            let cat = (isSeries ? "5000" : "2000") + (isAnime ? ",5070" : "")
            items.append(URLQueryItem(name: "Category[]", value: cat))
        }

        components.queryItems = items
        guard let url = components.url else { throw ParserError.invalidURL }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw ParserError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ParserError.httpError(http.statusCode, baseUrl)
        }

        let decoded: JacRedResponse
        do {
            decoded = try JSONDecoder().decode(JacRedResponse.self, from: data)
        } catch {
            throw ParserError.emptyResponse
        }

        let rawResults = decoded.results ?? []
        return rawResults.map { TorrentParser.parse(raw: $0, isSeries: isSeries) }
    }

    private func fetchProwlarr(
        baseUrl: String,
        apiKey: String,
        query: String,
        isSeries: Bool,
        isAnime: Bool,
        rawMode: Bool = false
    ) async throws -> [TorrentRelease] {
        guard var components = URLComponents(string: "\(baseUrl)/api/v1/search") else {
            throw ParserError.invalidURL
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "apikey", value: apiKey),
            URLQueryItem(name: "query", value: query)
        ]

        if !rawMode {
            items.append(URLQueryItem(name: "type", value: isSeries ? "tvsearch" : "search"))
            items.append(URLQueryItem(name: "categories", value: isSeries ? "5000" : "2000"))
            if isAnime {
                items.append(URLQueryItem(name: "categories", value: "5070"))
            }
        }

        components.queryItems = items
        guard let url = components.url else { throw ParserError.invalidURL }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw ParserError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ParserError.httpError(http.statusCode, baseUrl)
        }

        let decoded: [ProwlarrRawItem]
        do {
            decoded = try JSONDecoder().decode([ProwlarrRawItem].self, from: data)
        } catch {
            throw ParserError.emptyResponse
        }

        return decoded
            .filter { ($0.protocol ?? "torrent").lowercased() == "torrent" }
            .map { item in
                let raw = JacRedRawItem(
                    tracker: item.indexer,
                    details: item.infoUrl,
                    title: item.title,
                    size: item.size,
                    publishDate: item.publishDate,
                    category: nil,
                    seeders: item.seeders,
                    peers: item.leechers,
                    magnetUri: item.magnetUrl,
                    link: item.downloadUrl,
                    ffprobe: nil,
                    languages: nil,
                    info: nil
                )
                return TorrentParser.parse(raw: raw, isSeries: isSeries)
            }
    }

    /// Private/passkey-only trackers whose magnets cannot download via DHT/TorrServer without an account.
    private static let closedTrackers: Set<String> = [
        "toloka", "hurtom", "mazepa", "lostfilm", "baibako", "newstudio",
        "tapochek", "hdclub", "bluebird", "teamhd", "ultrahdclub", "uniongang", "rustorka"
    ]

    private static let closedTrackerHosts: [String] = [
        "toloka.to", "toloka.tv", "hurtom.com", "mazepa.to",
        "tapochek.net", "lostfilm.", "baibako.tv", "bluebird-hd.org",
        "teamhd.org", "ultrahdclub.org"
    ]

    private func isClosedTrackerOnly(_ item: TorrentRelease) -> Bool {
        if !item.trackers.isEmpty {
            return item.trackers.allSatisfy { Self.closedTrackers.contains($0) }
        }
        let target = (item.magnetUri ?? item.torrentLink ?? "").lowercased()
        guard !target.isEmpty else { return false }
        return Self.closedTrackerHosts.contains { target.contains($0) }
    }

    private func deduplicate(_ items: [TorrentRelease]) -> [TorrentRelease] {
        var seen = Set<String>()
        var output: [TorrentRelease] = []
        for item in items {
            if isClosedTrackerOnly(item) { continue }
            let key = item.magnetUri?.lowercased() ?? item.id
            if seen.insert(key).inserted {
                output.append(item)
            }
        }
        return output
    }
}
