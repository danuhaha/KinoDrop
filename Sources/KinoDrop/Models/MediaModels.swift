import Foundation

enum MediaKind: String, Codable, CaseIterable, Hashable {
    case movie
    case tv

    var localizedLabel: String {
        localizedLabel(for: L10n.current)
    }

    func localizedLabel(for lang: AppLanguage) -> String {
        switch self {
        case .movie: return L10n.t("Фильм", "Movie", lang: lang)
        case .tv: return L10n.t("Сериал", "Series", lang: lang)
        }
    }

    var systemImage: String {
        switch self {
        case .movie: return "film"
        case .tv: return "tv"
        }
    }
}

struct MediaItem: Identifiable, Codable, Hashable {
    let id: Int
    let kind: MediaKind
    let title: String
    let originalTitle: String
    let overview: String
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let voteAverage: Double
    let voteCount: Int
    let originalLanguage: String?
    let genreIds: [Int]

    var uniqueKey: String { "\(kind.rawValue)-\(id)" }

    var year: String? {
        guard let date = releaseDate, date.count >= 4 else { return nil }
        let y = String(date.prefix(4))
        return Int(y) != nil ? y : nil
    }

    var yearInt: Int? {
        year.flatMap { Int($0) }
    }

    var ratingFormatted: String {
        voteAverage > 0 ? String(format: "%.1f", voteAverage) : "—"
    }
}

struct MediaGenre: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
}

struct MediaSeason: Identifiable, Codable, Hashable {
    let id: Int
    let seasonNumber: Int
    let name: String
    let episodeCount: Int
    let airDate: String?
    let posterPath: String?
    let overview: String?

    var year: String? {
        guard let d = airDate, d.count >= 4 else { return nil }
        return String(d.prefix(4))
    }
}

struct CastMember: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    let character: String?
    let profilePath: String?
}

struct MediaDetail: Hashable {
    let item: MediaItem
    let tagline: String?
    let runtime: Int?
    let numberOfSeasons: Int?
    let numberOfEpisodes: Int?
    let status: String?
    let genres: [MediaGenre]
    let seasons: [MediaSeason]
    let cast: [CastMember]
    let imdbId: String?
    let countries: [String]
    let englishTitle: String?

    var isAnime: Bool {
        let isAsian = item.originalLanguage == "ja" || item.originalLanguage == "zh"
        let hasAnim = genres.contains { $0.id == 16 } || item.genreIds.contains(16)
        return isAsian && hasAnim
    }

    var runtimeText: String? {
        runtimeText(for: L10n.current)
    }

    func runtimeText(for lang: AppLanguage) -> String? {
        if item.kind == .movie, let r = runtime, r > 0 {
            let h = r / 60
            let m = r % 60
            if lang == .en {
                return h > 0 ? "\(h)h \(m)m" : "\(m)m"
            }
            return h > 0 ? "\(h) ч \(m) мин" : "\(m) мин"
        }
        if item.kind == .tv, let s = numberOfSeasons, s > 0 {
            let epText: String
            if let ep = numberOfEpisodes {
                epText = lang == .en ? " · \(ep) ep." : " · \(ep) сер."
            } else {
                epText = ""
            }
            return "\(s) \(L10n.pluralSeasons(s, lang: lang))\(epText)"
        }
        return nil
    }
}

// MARK: - Raw TMDB Decoding Structs

struct TMDBSearchResponse: Decodable {
    let page: Int
    let totalPages: Int?
    let totalResults: Int?
    let results: [TMDBRawSearchItem]

    enum CodingKeys: String, CodingKey {
        case page
        case totalPages = "total_pages"
        case totalResults = "total_results"
        case results
    }
}

struct TMDBRawSearchItem: Decodable {
    let id: Int
    let mediaType: String?
    let title: String?
    let name: String?
    let originalTitle: String?
    let originalName: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let originalLanguage: String?
    let genreIds: [Int]?

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
        case title, name
        case originalTitle = "original_title"
        case originalName = "original_name"
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case voteCount = "vote_count"
        case originalLanguage = "original_language"
        case genreIds = "genre_ids"
    }

    func toMediaItem(forcedKind: MediaKind? = nil) -> MediaItem? {
        let resolvedKind: MediaKind
        if let forced = forcedKind {
            resolvedKind = forced
        } else if mediaType == "movie" {
            resolvedKind = .movie
        } else if mediaType == "tv" {
            resolvedKind = .tv
        } else {
            return nil
        }

        let displayTitle = (title ?? name ?? originalTitle ?? originalName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayTitle.isEmpty else { return nil }

        let orig = (originalTitle ?? originalName ?? displayTitle).trimmingCharacters(in: .whitespacesAndNewlines)

        return MediaItem(
            id: id,
            kind: resolvedKind,
            title: displayTitle,
            originalTitle: orig,
            overview: overview ?? "",
            posterPath: posterPath,
            backdropPath: backdropPath,
            releaseDate: releaseDate ?? firstAirDate,
            voteAverage: voteAverage ?? 0,
            voteCount: voteCount ?? 0,
            originalLanguage: originalLanguage,
            genreIds: genreIds ?? []
        )
    }
}

struct TMDBRawDetail: Decodable {
    let id: Int
    let title: String?
    let name: String?
    let originalTitle: String?
    let originalName: String?
    let tagline: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let originalLanguage: String?
    let runtime: Int?
    let episodeRunTime: [Int]?
    let numberOfSeasons: Int?
    let numberOfEpisodes: Int?
    let status: String?
    let genres: [MediaGenre]?
    let seasons: [TMDBRawSeason]?
    let credits: TMDBRawCredits?
    let externalIds: TMDBRawExternalIds?
    let productionCountries: [TMDBRawCountry]?

    enum CodingKeys: String, CodingKey {
        case id, title, name, tagline, overview, runtime, status, genres, seasons, credits
        case originalTitle = "original_title"
        case originalName = "original_name"
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case voteCount = "vote_count"
        case originalLanguage = "original_language"
        case episodeRunTime = "episode_run_time"
        case numberOfSeasons = "number_of_seasons"
        case numberOfEpisodes = "number_of_episodes"
        case externalIds = "external_ids"
        case productionCountries = "production_countries"
    }
}

struct TMDBRawSeason: Decodable {
    let id: Int
    let seasonNumber: Int
    let name: String
    let episodeCount: Int?
    let airDate: String?
    let posterPath: String?
    let overview: String?

    enum CodingKeys: String, CodingKey {
        case id, name, overview
        case seasonNumber = "season_number"
        case episodeCount = "episode_count"
        case airDate = "air_date"
        case posterPath = "poster_path"
    }
}

struct TMDBRawCredits: Decodable {
    let cast: [TMDBRawCast]?
}

struct TMDBRawCast: Decodable {
    let id: Int
    let name: String
    let character: String?
    let profilePath: String?

    enum CodingKeys: String, CodingKey {
        case id, name, character
        case profilePath = "profile_path"
    }
}

struct TMDBRawExternalIds: Decodable {
    let imdbId: String?

    enum CodingKeys: String, CodingKey {
        case imdbId = "imdb_id"
    }
}

struct MediaEpisode: Identifiable, Codable, Hashable {
    let id: Int
    let seasonNumber: Int
    let episodeNumber: Int
    let name: String
    let overview: String?
    let airDate: String?
    let runtime: Int?
    let stillPath: String?
    let voteAverage: Double

    var code: String {
        String(format: "S%02dE%02d", seasonNumber, episodeNumber)
    }
}

struct TMDBRawSeasonDetail: Decodable {
    let id: Int?
    let seasonNumber: Int?
    let episodes: [TMDBRawEpisode]?

    enum CodingKeys: String, CodingKey {
        case id
        case seasonNumber = "season_number"
        case episodes
    }
}

struct TMDBRawEpisode: Decodable {
    let id: Int
    let seasonNumber: Int?
    let episodeNumber: Int
    let name: String?
    let overview: String?
    let airDate: String?
    let runtime: Int?
    let stillPath: String?
    let voteAverage: Double?

    enum CodingKeys: String, CodingKey {
        case id, name, overview, runtime
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case airDate = "air_date"
        case stillPath = "still_path"
        case voteAverage = "vote_average"
    }
}

struct TMDBRawCountry: Decodable {
    let iso: String?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case iso = "iso_3166_1"
        case name
    }
}
