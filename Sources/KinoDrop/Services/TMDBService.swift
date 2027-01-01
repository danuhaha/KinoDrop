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

final class TMDBService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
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
        // Built-in public Lampa mirror: works reliably without VPN
        return URL(string: "https://imagetmdb.com/t/p/\(size)\(cleanPath)")
    }

    private func buildAPIURL(endpoint: String, queryItems: [URLQueryItem], settings: AppSettings, forceDirect: Bool = false) throws -> URL {
        let baseHost: String
        if !forceDirect && !settings.useTmdbProxy {
            baseHost = "https://apitmdb.cub.red/3/"
        } else {
            baseHost = "https://api.themoviedb.org/3/"
        }

        var components = URLComponents(string: "\(baseHost)\(endpoint)")
        var items = queryItems
        let key = settings.tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        items.append(URLQueryItem(name: "api_key", value: key.isEmpty ? "4ef0d7355d9ffb5151e987764708ce96" : key))
        components?.queryItems = items

        guard let targetURL = components?.url else {
            throw TMDBError.invalidURL
        }

        if !forceDirect && settings.useTmdbProxy {
            let proxy = settings.tmdbProxyApiUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !proxy.isEmpty {
                let normalizedProxy = proxy.hasPrefix("http") ? proxy : "https://\(proxy)"
                if let proxied = URL(string: "\(normalizedProxy)/\(targetURL.absoluteString)") {
                    return proxied
                }
            }
        }

        return targetURL
    }

    private func fetch<T: Decodable>(_ url: URL, fallbackURL: URL? = nil) async throws -> T {
        do {
            return try await fetchOnce(url)
        } catch {
            if let fallback = fallbackURL {
                return try await fetchOnce(fallback)
            }
            throw error
        }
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
        let url = try buildAPIURL(endpoint: endpoint, queryItems: items, settings: settings)
        let fallback = try? buildAPIURL(endpoint: endpoint, queryItems: items, settings: settings, forceDirect: !settings.useTmdbProxy)
        let decoded: TMDBSearchResponse = try await fetch(url, fallbackURL: fallback)
        return decoded.results.compactMap { $0.toMediaItem(forcedKind: forcedKind) }
    }

    func fetchSeasonEpisodes(tvId: Int, seasonNumber: Int, settings: AppSettings) async throws -> [MediaEpisode] {
        let url = try buildAPIURL(
            endpoint: "tv/\(tvId)/season/\(seasonNumber)",
            queryItems: [URLQueryItem(name: "language", value: settings.language.tmdbCode)],
            settings: settings
        )
        let raw: TMDBRawSeasonDetail = try await fetch(url)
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
        let url = try buildAPIURL(
            endpoint: endpoint,
            queryItems: [
                URLQueryItem(name: "language", value: settings.language.tmdbCode),
                URLQueryItem(name: "append_to_response", value: "credits,external_ids")
            ],
            settings: settings
        )

        let raw: TMDBRawDetail = try await fetch(url)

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
            if let enURL = try? buildAPIURL(
                endpoint: endpoint,
                queryItems: [URLQueryItem(name: "language", value: "en-US")],
                settings: settings
            ), let enRaw: TMDBRawDetail = try? await fetch(enURL) {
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

    func testConnection(settings: AppSettings) async -> Result<String, Error> {
        do {
            let url = try buildAPIURL(
                endpoint: "configuration",
                queryItems: [],
                settings: settings
            )
            let (_, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return .success(L10n.t("TMDB доступен (HTTP \(http.statusCode))", "TMDB reachable (HTTP \(http.statusCode))", lang: settings.language))
            } else if let http = response as? HTTPURLResponse {
                return .failure(TMDBError.httpError(http.statusCode))
            }
            return .success(L10n.t("TMDB доступен", "TMDB reachable", lang: settings.language))
        } catch {
            return .failure(error)
        }
    }
}
