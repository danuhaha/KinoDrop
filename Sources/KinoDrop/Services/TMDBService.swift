import Foundation

enum TMDBError: LocalizedError {
    case invalidURL
    case httpError(Int)
    case decodingError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.t("Некорректный адрес TMDB API.", "Invalid TMDB API URL.")
        case .httpError(let code):
            return L10n.t("TMDB вернул ошибку HTTP \(code). Проверьте API-ключ или прокси в настройках.", "TMDB returned HTTP \(code). Check your API key or proxy in Settings.")
        case .decodingError(let msg):
            return L10n.t("Ошибка разбора ответа TMDB: \(msg)", "Failed to decode TMDB response: \(msg)")
        case .networkError(let msg):
            return L10n.t("Не удалось подключиться к TMDB: \(msg)", "Could not connect to TMDB: \(msg)")
        }
    }
}

/// Thread-safe self-healing mirror pool for TMDB API & Image CDNs.
/// Prioritizes non-Cloudflare official Lampa RU mirrors and community mirrors so search,
/// posters, backdrops, and episode cards work reliably without VPN, while seamlessly
/// failing over if any mirror is blocked, slow, or offline.
final class TMDBMirrorPool: @unchecked Sendable {
    static let shared = TMDBMirrorPool()

    /// Ordered API mirrors: non-Cloudflare Lampa RU / community mirrors first, direct TMDB as final fallback.
    static let apiMirrors: [String] = [
        "https://apitmdb.cub.black/3/",
        "https://apitmdb.cubnotrip.top/3/",
        "https://lampa.maxvol.pro/tmdb/api/3/",
        "http://tmdb-api.rootu.top/3/",
        "https://apitmdb.cub.best/3/",
        "https://apitmdb.cub.red/3/",
        "https://api.themoviedb.org/3/"
    ]

    /// Ordered Image mirrors: non-Cloudflare Lampa RU / EU / community mirrors first, CF + direct as fallbacks.
    static let imageMirrors: [String] = [
        "https://imagetmdb.cub.black/t/p/",
        "https://imagetmdb.cubnotrip.top/t/p/",
        "https://nl.imagetmdb.com/t/p/",
        "https://pl.imagetmdb.com/t/p/",
        "https://lampa.maxvol.pro/tmdb/img/t/p/",
        "http://tmdb-img.rootu.top/t/p/",
        "https://imagetmdb.cub.red/t/p/",
        "https://imagetmdb.com/t/p/",
        "https://image.tmdb.org/t/p/"
    ]

    private let lock = NSLock()
    private var activeAPIMirror: String?
    private var activeImageMirror: String?
    private var cooldownUntil: [String: Date] = [:]
    private let cooldownSeconds: TimeInterval = 90

    private init() {}

    var pinnedAPIMirror: String? {
        lock.lock()
        defer { lock.unlock() }
        guard let m = activeAPIMirror else { return nil }
        if let until = cooldownUntil[m], until > Date() { return nil }
        return m
    }

    var pinnedImageMirror: String? {
        lock.lock()
        defer { lock.unlock() }
        guard let m = activeImageMirror else { return nil }
        if let until = cooldownUntil[m], until > Date() { return nil }
        return m
    }

    func preferredImageBase(preferDirect: Bool = false) -> String {
        if preferDirect {
            return "https://image.tmdb.org/t/p/"
        }
        return pinnedImageMirror ?? Self.imageMirrors[0]
    }

    func orderedAPIMirrors(preferDirect: Bool = false) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let baseList: [String]
        if preferDirect {
            baseList = ["https://api.themoviedb.org/3/"] + Self.apiMirrors.filter { $0 != "https://api.themoviedb.org/3/" }
        } else {
            baseList = Self.apiMirrors
        }
        return order(mirrors: baseList, active: preferDirect ? nil : activeAPIMirror)
    }

    func orderedImageMirrors(preferDirect: Bool = false) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let baseList: [String]
        if preferDirect {
            baseList = ["https://image.tmdb.org/t/p/"] + Self.imageMirrors.filter { $0 != "https://image.tmdb.org/t/p/" }
        } else {
            baseList = Self.imageMirrors
        }
        return order(mirrors: baseList, active: preferDirect ? nil : activeImageMirror)
    }

    func markAPISuccess(_ mirror: String) {
        lock.lock()
        defer { lock.unlock() }
        activeAPIMirror = mirror
        cooldownUntil.removeValue(forKey: mirror)
    }

    func markAPIFailure(_ mirror: String) {
        lock.lock()
        defer { lock.unlock() }
        cooldownUntil[mirror] = Date().addingTimeInterval(cooldownSeconds)
        if activeAPIMirror == mirror {
            activeAPIMirror = nil
        }
    }

    func markImageSuccess(_ mirror: String) {
        lock.lock()
        defer { lock.unlock() }
        activeImageMirror = mirror
        cooldownUntil.removeValue(forKey: mirror)
    }

    func markImageFailure(_ mirror: String) {
        lock.lock()
        defer { lock.unlock() }
        cooldownUntil[mirror] = Date().addingTimeInterval(cooldownSeconds)
        if activeImageMirror == mirror {
            activeImageMirror = nil
        }
    }

    /// Extracts canonical TMDB image path suffix (`w342/abc.jpg`) from any TMDB / mirror URL.
    static func extractImageSuffix(from url: URL) -> String? {
        let abs = url.absoluteString
        guard let range = abs.range(of: "/t/p/") else { return nil }
        let suffix = String(abs[range.upperBound...])
        return suffix.isEmpty ? nil : suffix
    }

    /// Returns true if the URL points to one of our built-in image mirrors (as opposed to a user's custom proxy).
    static func isBuiltInImageURL(_ url: URL) -> Bool {
        let abs = url.absoluteString
        return imageMirrors.contains { abs.hasPrefix($0) }
    }

    private func order(mirrors: [String], active: String?) -> [String] {
        let now = Date()
        var healthy: [String] = []
        var cooled: [String] = []

        if let active, mirrors.contains(active) {
            if let until = cooldownUntil[active], until > now {
                cooled.append(active)
            } else {
                healthy.append(active)
            }
        }

        for m in mirrors where m != active {
            if let until = cooldownUntil[m], until > now {
                cooled.append(m)
            } else {
                healthy.append(m)
            }
        }

        return healthy + cooled
    }
}

final class TMDBService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6.5
        config.timeoutIntervalForResource = 12
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
            "Accept": "application/json"
        ]
        self.session = URLSession(configuration: config)
    }

    static func imageURL(path: String?, size: String = "w342", settings: AppSettings) -> URL? {
        guard let path = path, !path.isEmpty else { return nil }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        if settings.useTmdbProxy {
            let proxy = settings.tmdbProxyImageUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !proxy.isEmpty {
                let normalizedProxy = proxy.hasPrefix("http") ? proxy : "https://\(proxy)"
                return URL(string: "\(normalizedProxy)/https://image.tmdb.org/t/p/\(size)\(cleanPath)")
            }
        }
        // Uses active non-Cloudflare Lampa mirror (ImageCache also automatically fails over across all mirrors!)
        let base = TMDBMirrorPool.shared.preferredImageBase(preferDirect: false)
        return URL(string: "\(base)\(size)\(cleanPath)")
    }

    private func buildURL(baseHost: String, endpoint: String, queryItems: [URLQueryItem], settings: AppSettings) throws -> URL {
        var components = URLComponents(string: "\(baseHost)\(endpoint)")
        var items = queryItems
        let key = settings.tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        items.append(URLQueryItem(name: "api_key", value: key.isEmpty ? "4ef0d7355d9ffb5151e987764708ce96" : key))
        components?.queryItems = items

        guard let url = components?.url else {
            throw TMDBError.invalidURL
        }
        return url
    }

    private func buildCustomProxyURL(endpoint: String, queryItems: [URLQueryItem], settings: AppSettings) -> URL? {
        guard settings.useTmdbProxy else { return nil }
        let proxy = settings.tmdbProxyApiUrl
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !proxy.isEmpty,
              let targetURL = try? buildURL(baseHost: "https://api.themoviedb.org/3/", endpoint: endpoint, queryItems: queryItems, settings: settings) else {
            return nil
        }
        let normalizedProxy = proxy.hasPrefix("http") ? proxy : "https://\(proxy)"
        return URL(string: "\(normalizedProxy)/\(targetURL.absoluteString)")
    }

    private func fetchOnce<T: Decodable>(_ url: URL) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw TMDBError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TMDBError.httpError(http.statusCode)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw TMDBError.decodingError(error.localizedDescription)
        }
    }

    /// Resilient multi-mirror TMDB fetch:
    /// 1. Honors user's custom proxy first (if enabled), falling back to mirrors on failure.
    /// 2. Uses pinned fastest working mirror directly when already discovered.
    /// 3. Races waves of non-Cloudflare Lampa mirrors in parallel on cold start or failover
    ///    so DPI-blackholed hosts never stall search, details, or episode cards.
    private func fetchAPI<T: Decodable & Sendable>(
        endpoint: String,
        queryItems: [URLQueryItem],
        settings: AppSettings
    ) async throws -> (value: T, mirror: String) {
        var lastError: Error = TMDBError.networkError("No reachable TMDB mirror")

        // 1. Custom user proxy if configured
        if let customURL = buildCustomProxyURL(endpoint: endpoint, queryItems: queryItems, settings: settings) {
            do {
                let decoded: T = try await fetchOnce(customURL)
                return (decoded, customURL.host ?? "custom-proxy")
            } catch {
                lastError = error
            }
        }

        let pool = TMDBMirrorPool.shared

        // 2. Fast single-hop path when a working mirror is already pinned
        if let pinned = pool.pinnedAPIMirror {
            if let url = try? buildURL(baseHost: pinned, endpoint: endpoint, queryItems: queryItems, settings: settings) {
                do {
                    let decoded: T = try await fetchOnce(url)
                    pool.markAPISuccess(pinned)
                    return (decoded, pinned)
                } catch {
                    pool.markAPIFailure(pinned)
                    lastError = error
                }
            }
        }

        // 3. Parallel wave racing across ordered mirrors (Wave 1: top 4, Wave 2: remaining)
        let ordered = pool.orderedAPIMirrors(preferDirect: false)
        let waves: [[String]] = stride(from: 0, to: ordered.count, by: 4).map {
            Array(ordered[$0..<min($0 + 4, ordered.count)])
        }

        for wave in waves {
            let result: (T, String)? = await withTaskGroup(of: Result<(T, String), Error>.self) { group in
                for mirror in wave {
                    guard let url = try? buildURL(baseHost: mirror, endpoint: endpoint, queryItems: queryItems, settings: settings) else {
                        continue
                    }
                    group.addTask {
                        do {
                            let val: T = try await self.fetchOnce(url)
                            return .success((val, mirror))
                        } catch {
                            pool.markAPIFailure(mirror)
                            return .failure(error)
                        }
                    }
                }

                while let outcome = await group.next() {
                    switch outcome {
                    case .success(let winner):
                        group.cancelAll()
                        pool.markAPISuccess(winner.1)
                        return winner
                    case .failure(let err):
                        lastError = err
                    }
                }
                return nil
            }

            if let winner = result {
                return winner
            }
        }

        throw lastError
    }

    func search(query: String, filter: MediaKind?, settings: AppSettings) async throws -> [MediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let items: [MediaItem]
        switch filter {
        case .movie:
            items = try await searchSingle(endpoint: "search/movie", forcedKind: .movie, query: trimmed, settings: settings)
        case .tv:
            items = try await searchSingle(endpoint: "search/tv", forcedKind: .tv, query: trimmed, settings: settings)
        case nil:
            // Query movies AND tv series in parallel so person results never crowd out movies/shows (fixes "Сопрано"!)
            async let moviesTask = searchSingle(endpoint: "search/movie", forcedKind: .movie, query: trimmed, settings: settings)
            async let tvTask = searchSingle(endpoint: "search/tv", forcedKind: .tv, query: trimmed, settings: settings)

            let movies = (try? await moviesTask) ?? []
            let shows = (try? await tvTask) ?? []

            if movies.isEmpty && shows.isEmpty {
                // Re-throw if both failed due to network error
                _ = try await searchSingle(endpoint: "search/multi", forcedKind: nil, query: trimmed, settings: settings)
            }
            items = movies + shows
        }

        let needle = trimmed.lowercased()
        // Transitive relevance scoring: exact title match > prefix/word match > popularity & votes > poster presence
        let scored = items.map { item -> (item: MediaItem, score: Double) in
            let t = item.title.lowercased()
            let orig = item.originalTitle.lowercased()
            var score = 0.0

            if t == needle || orig == needle {
                score += 1000
            } else if t.hasPrefix(needle) || orig.hasPrefix(needle) {
                score += 650
            } else if t.contains(" \(needle)") || orig.contains(" \(needle)") || t.contains("«\(needle)") {
                score += 480
            } else if t.contains(needle) || orig.contains(needle) {
                score += 320
            }

            if item.posterPath != nil { score += 120 }
            score += log2(Double(max(item.voteCount, 0)) + 1.0) * 42.0
            score += item.voteAverage * 8.0
            return (item, score)
        }

        return scored
            .sorted { $0.score > $1.score }
            .map(\.item)
    }

    private func searchSingle(endpoint: String, forcedKind: MediaKind?, query: String, settings: AppSettings) async throws -> [MediaItem] {
        let items = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: settings.language.tmdbCode),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: "1")
        ]
        let (decoded, _): (TMDBSearchResponse, String) = try await fetchAPI(
            endpoint: endpoint,
            queryItems: items,
            settings: settings
        )
        return decoded.results.compactMap { $0.toMediaItem(forcedKind: forcedKind) }
    }

    func fetchSeasonEpisodes(tvId: Int, seasonNumber: Int, settings: AppSettings) async throws -> [MediaEpisode] {
        let (raw, _): (TMDBRawSeasonDetail, String) = try await fetchAPI(
            endpoint: "tv/\(tvId)/season/\(seasonNumber)",
            queryItems: [URLQueryItem(name: "language", value: settings.language.tmdbCode)],
            settings: settings
        )
        return (raw.episodes ?? []).map { ep in
            MediaEpisode(
                id: ep.id,
                seasonNumber: ep.seasonNumber ?? seasonNumber,
                episodeNumber: ep.episodeNumber,
                name: (ep.name?.isEmpty == false ? ep.name! : L10n.t("Серия \(ep.episodeNumber)", "Episode \(ep.episodeNumber)", lang: settings.language)),
                overview: ep.overview,
                airDate: ep.airDate,
                runtime: ep.runtime,
                stillPath: ep.stillPath,
                voteAverage: ep.voteAverage ?? 0
            )
        }
    }

    func fetchDetail(for item: MediaItem, settings: AppSettings) async throws -> MediaDetail {
        let endpoint = "\(item.kind.rawValue)/\(item.id)"
        let (raw, _): (TMDBRawDetail, String) = try await fetchAPI(
            endpoint: endpoint,
            queryItems: [
                URLQueryItem(name: "language", value: settings.language.tmdbCode),
                URLQueryItem(name: "append_to_response", value: "credits,external_ids")
            ],
            settings: settings
        )

        let updatedItem = MediaItem(
            id: raw.id,
            kind: item.kind,
            title: (raw.title ?? raw.name ?? item.title),
            originalTitle: (raw.originalTitle ?? raw.originalName ?? item.originalTitle),
            overview: (raw.overview?.isEmpty == false ? raw.overview! : item.overview),
            posterPath: raw.posterPath ?? item.posterPath,
            backdropPath: raw.backdropPath ?? item.backdropPath,
            releaseDate: raw.releaseDate ?? raw.firstAirDate ?? item.releaseDate,
            voteAverage: raw.voteAverage ?? item.voteAverage,
            voteCount: raw.voteCount ?? item.voteCount,
            originalLanguage: raw.originalLanguage ?? item.originalLanguage,
            genreIds: raw.genres?.map(\.id) ?? item.genreIds
        )

        let genres = raw.genres ?? []
        let seasons = (raw.seasons ?? [])
            .filter { $0.seasonNumber > 0 }
            .map {
                MediaSeason(
                    id: $0.id,
                    seasonNumber: $0.seasonNumber,
                    name: $0.name,
                    episodeCount: $0.episodeCount ?? 0,
                    airDate: $0.airDate,
                    posterPath: $0.posterPath,
                    overview: $0.overview
                )
            }

        let cast = (raw.credits?.cast ?? [])
            .prefix(10)
            .map {
                CastMember(
                    id: $0.id,
                    name: $0.name,
                    character: $0.character,
                    profilePath: $0.profilePath
                )
            }

        let countries = (raw.productionCountries ?? []).compactMap(\.name)
        let runtime = raw.runtime ?? raw.episodeRunTime?.first

        // Just like Lampa: for Japanese/Chinese anime, also fetch English title for better torrent matching
        var englishTitle: String? = nil
        let isAsianAnim = (updatedItem.originalLanguage == "ja" || updatedItem.originalLanguage == "zh") && genres.contains(where: { $0.id == 16 })
        if isAsianAnim {
            if let (enRaw, _): (TMDBRawDetail, String) = try? await fetchAPI(
                endpoint: endpoint,
                queryItems: [URLQueryItem(name: "language", value: "en-US")],
                settings: settings
            ) {
                englishTitle = enRaw.title ?? enRaw.name
            }
        }

        return MediaDetail(
            item: updatedItem,
            tagline: raw.tagline?.isEmpty == false ? raw.tagline : nil,
            runtime: runtime,
            numberOfSeasons: raw.numberOfSeasons,
            numberOfEpisodes: raw.numberOfEpisodes,
            status: raw.status,
            genres: genres,
            seasons: seasons,
            cast: cast,
            imdbId: raw.externalIds?.imdbId,
            countries: countries,
            englishTitle: englishTitle
        )
    }

    private struct TMDBConfigurationPing: Decodable, Sendable {
        let images: TMDBImagesPing?
        struct TMDBImagesPing: Decodable, Sendable {
            let base_url: String?
        }
    }

    func testConnection(settings: AppSettings) async -> Result<String, Error> {
        do {
            let (_, mirror): (TMDBConfigurationPing, String) = try await fetchAPI(
                endpoint: "configuration",
                queryItems: [],
                settings: settings
            )
            let host = URL(string: mirror)?.host ?? mirror
            return .success(L10n.t("TMDB доступен · \(host)", "TMDB reachable · \(host)", lang: settings.language))
        } catch {
            return .failure(error)
        }
    }
}
