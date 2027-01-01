import SwiftUI

struct DetailView: View {
    @EnvironmentObject private var store: AppStore

    let item: MediaItem

    @State private var detail: MediaDetail?
    @State private var isLoadingDetail = true
    @State private var releases: [TorrentRelease] = []
    @State private var isLoadingTorrents = true
    @State private var torrentError: String?

    // TV Season & Episodes shelf
    @State private var selectedSeason: Int? = nil
    @State private var episodesBySeason: [Int: [MediaEpisode]] = [:]
    @State private var loadingEpisodesSeason: Int? = nil
    @State private var selectedEpisode: MediaEpisode? = nil

    // Floating Liquid Glass File/Episode Picker Overlay (guaranteed close via X, click outside, or Esc!)
    @State private var inspectingRelease: TorrentRelease? = nil
    @State private var showFullOverview = false

    private var displayItem: MediaItem { detail?.item ?? item }

    private var lang: AppLanguage { store.settings.language }

    private var eyebrowMeta: String {
        var parts: [String] = [displayItem.kind.localizedLabel(for: lang).uppercased()]
        if let year = displayItem.year { parts.append(year) }
        if let country = detail?.countries.first { parts.append(country) }
        if let rt = detail?.runtimeText(for: lang) { parts.append(rt) }
        return parts.joined(separator: "  ·  ")
    }

    private var activeSeasonForEpisodes: Int? {
        guard displayItem.kind == .tv else { return nil }
        if let s = selectedSeason, s > 0 { return s }
        return detail?.seasons.first?.seasonNumber
    }

    var body: some View {
        ZStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        heroBackdropSection

                        VStack(alignment: .leading, spacing: 26) {
                            if displayItem.kind == .tv {
                                if let seasonNum = activeSeasonForEpisodes {
                                    episodesShelf(seasonNumber: seasonNum, scrollProxy: proxy)
                                } else if isLoadingDetail {
                                    episodesShelfSkeleton
                                }
                            }

                            TorrentPickerView(
                                mediaItem: displayItem,
                                isSeries: displayItem.kind == .tv,
                                knownSeasonsCount: detail?.numberOfSeasons ?? detail?.seasons.count ?? 0,
                                releases: releases,
                                isLoading: isLoadingTorrents,
                                errorMessage: torrentError,
                                selectedSeason: $selectedSeason,
                                requestedEpisode: selectedEpisode,
                                onInspectRelease: { rel in
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                                        inspectingRelease = rel
                                    }
                                },
                                onRetry: {
                                    Task { await loadTorrents() }
                                }
                            )
                            .id("torrents-anchor")

                            if let cast = detail?.cast, !cast.isEmpty {
                                castSection(cast)
                            } else if isLoadingDetail && detail == nil {
                                castSectionSkeleton
                            }
                        }
                        .padding(.horizontal, 36)
                        .padding(.top, 10)
                        .padding(.bottom, 56)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
                .background(Theme.bg)
            }

            // Floating Liquid Glass File / Episode Picker Modal Overlay
            if let rel = inspectingRelease {
                TorrentFilesOverlay(
                    release: rel,
                    mediaItem: displayItem,
                    episodesLookup: episodesBySeason,
                    preselectedSeason: selectedEpisode?.seasonNumber ?? selectedSeason,
                    preselectedEpisode: selectedEpisode?.episodeNumber,
                    onClose: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            inspectingRelease = nil
                        }
                    }
                )
                .zIndex(50)
                .transition(.opacity)
            }
        }
        .task(id: "\(item.uniqueKey)-\(lang.rawValue)") {
            episodesBySeason = [:]
            await loadAll()
        }
        .onChange(of: selectedSeason) { _, newVal in
            if let s = newVal, s > 0 {
                selectedEpisode = nil
                if episodesBySeason[s] == nil {
                    loadingEpisodesSeason = s
                }
                Task { await loadEpisodesIfNeeded(season: s) }
            }
        }
    }

    // MARK: - Full-Bleed Hero

    private var heroBackdropSection: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                CachedAsyncImage(
                    url: TMDBService.imageURL(
                        path: displayItem.backdropPath ?? displayItem.posterPath,
                        size: "w1280",
                        settings: store.settings
                    ),
                    contentMode: .fill,
                    placeholderIcon: displayItem.kind.systemImage
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .opacity(0.62)
                .blur(radius: displayItem.backdropPath == nil ? 24 : 0)
            }

            LinearGradient(
                stops: [
                    .init(color: Theme.bg.opacity(0.32), location: 0.0),
                    .init(color: Theme.bg.opacity(0.18), location: 0.28),
                    .init(color: Theme.bg.opacity(0.75), location: 0.72),
                    .init(color: Theme.bg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                colors: [
                    Theme.bg.opacity(0.82),
                    Theme.bg.opacity(0.28),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            HStack(alignment: .bottom, spacing: 28) {
                CachedAsyncImage(
                    url: TMDBService.imageURL(path: displayItem.posterPath, size: "w500", settings: store.settings),
                    contentMode: .fill,
                    placeholderIcon: displayItem.kind.systemImage
                )
                .frame(width: 196, height: 294)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.7), radius: 30, y: 14)

                VStack(alignment: .leading, spacing: 11) {
                    Text(eyebrowMeta)
                        .font(.system(size: 11.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .frame(height: 15, alignment: .leading)

                    Text(displayItem.title)
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    if displayItem.originalTitle.lowercased() != displayItem.title.lowercased() {
                        Text(displayItem.originalTitle)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    HStack(spacing: 8) {
                        if displayItem.voteAverage > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.ratingColor(displayItem.voteAverage))
                                Text(displayItem.ratingFormatted)
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text("TMDB")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlassCapsule(clear: true)
                        }

                        if let genres = detail?.genres {
                            ForEach(genres.prefix(4)) { g in
                                Text(g.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary.opacity(0.88))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .liquidGlassCapsule(clear: true)
                            }
                        } else if isLoadingDetail {
                            SkeletonCapsule(width: 72, height: 24, delay: 0.0)
                            SkeletonCapsule(width: 86, height: 24, delay: 0.08)
                            SkeletonCapsule(width: 64, height: 24, delay: 0.16)
                        }

                        if let imdb = detail?.imdbId, !imdb.isEmpty {
                            Button {
                                if let url = URL(string: "https://www.imdb.com/title/\(imdb)/") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Text("IMDb ↗")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .liquidGlassCapsule(interactive: true, clear: true)
                            }
                            .buttonStyle(.plain)
                        } else if isLoadingDetail && detail == nil {
                            SkeletonCapsule(width: 58, height: 24, delay: 0.24)
                        }
                    }
                    .frame(height: 26)

                    if !displayItem.overview.isEmpty {
                        Text(displayItem.overview)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textPrimary.opacity(0.84))
                            .lineSpacing(3.5)
                            .lineLimit(showFullOverview ? nil : 3)
                            .frame(maxWidth: 660, alignment: .leading)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showFullOverview.toggle()
                                }
                            }
                    } else if isLoadingDetail {
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBar(width: 560, height: 12, opacity: 0.08)
                            SkeletonBar(width: 510, height: 12, opacity: 0.07)
                            SkeletonBar(width: 340, height: 12, opacity: 0.055)
                        }
                        .skeletonWave()
                        .padding(.vertical, 2)
                    }

                    let bookmarked = store.isBookmarked(displayItem)
                    Button {
                        store.toggleBookmark(displayItem)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(bookmarked
                                 ? L10n.t("В закладках", "Bookmarked", lang: lang)
                                 : L10n.t("Сохранить в закладки", "Save to Bookmarks", lang: lang))
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(bookmarked ? Color.black.opacity(0.92) : .white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background {
                            if bookmarked {
                                Capsule().fill(Color.white)
                            }
                        }
                        .liquidGlassCapsule(interactive: true, clear: !bookmarked)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 88)
            .padding(.bottom, 28)
        }
        .frame(minHeight: 440)
    }

    // MARK: - Episodes Shelf

    private func episodesShelf(seasonNumber: Int, scrollProxy: ScrollViewProxy) -> some View {
        let episodes = episodesBySeason[seasonNumber] ?? []
        let allSeasons = detail?.seasons ?? []

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(L10n.t("Серии", "Episodes", lang: lang))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)

                if allSeasons.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(allSeasons) { s in
                                GlassPill(
                                    text: lang == .en ? "S\(s.seasonNumber)" : "\(s.seasonNumber) сез.",
                                    isSelected: seasonNumber == s.seasonNumber
                                ) {
                                    selectedSeason = s.seasonNumber
                                    selectedEpisode = nil
                                    if episodesBySeason[s.seasonNumber] == nil {
                                        loadingEpisodesSeason = s.seasonNumber
                                    }
                                    Task { await loadEpisodesIfNeeded(season: s.seasonNumber) }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text(lang == .en ? "Season \(seasonNumber)" : "Сезон \(seasonNumber)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                }

                Spacer()

                if selectedEpisode != nil {
                    Button(L10n.t("Сбросить серию", "Clear episode", lang: lang)) {
                        selectedEpisode = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(height: 34)

            if loadingEpisodesSeason == seasonNumber && episodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<6, id: \.self) { idx in
                            EpisodeCardSkeleton(index: idx)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 141)
            } else if !episodes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(episodes) { ep in
                            let isChosen = selectedEpisode?.id == ep.id
                            Button {
                                if isChosen {
                                    selectedEpisode = nil
                                } else {
                                    selectedEpisode = ep
                                    selectedSeason = seasonNumber
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        scrollProxy.scrollTo("torrents-anchor", anchor: .top)
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Color.clear
                                        .frame(width: 204, height: 114)
                                        .overlay {
                                            CachedAsyncImage(
                                                url: TMDBService.imageURL(path: ep.stillPath ?? displayItem.backdropPath, size: "w300", settings: store.settings),
                                                contentMode: .fill,
                                                placeholderIcon: "tv"
                                            )
                                        }
                                        .overlay(alignment: .bottom) {
                                            LinearGradient(
                                                colors: [Color.clear, Color.black.opacity(0.7)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                            .frame(height: 54)
                                        }
                                        .overlay(alignment: .bottom) {
                                            HStack {
                                                HStack(spacing: 5) {
                                                    if store.isLastUsedEpisode(ep, for: displayItem) {
                                                        Circle()
                                                            .fill(Theme.mint)
                                                            .frame(width: 6.5, height: 6.5)
                                                    }
                                                    Text(ep.code)
                                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                                        .foregroundStyle(.white)
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3.5)
                                                .liquidGlassCapsule(clear: true)
                                                Spacer()
                                                if let rt = ep.runtime, rt > 0 {
                                                    Text(lang == .en ? "\(rt)m" : "\(rt) мин")
                                                        .font(.system(size: 10.5, weight: .medium))
                                                        .foregroundStyle(.white.opacity(0.85))
                                                }
                                            }
                                            .padding(8)
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isChosen ? Color.white : Color.white.opacity(0.1), lineWidth: isChosen ? 1.75 : 0.75)
                                        )

                                    Text("\(ep.episodeNumber). \(ep.name)")
                                        .font(.system(size: 12.5, weight: isChosen ? .semibold : .medium))
                                        .foregroundStyle(isChosen ? .white : Theme.textPrimary)
                                        .lineLimit(1)
                                        .frame(height: 16, alignment: .leading)
                                }
                                .frame(width: 204, height: 137, alignment: .top)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 141)
            }
        }
    }

    private func castSection(_ cast: [CastMember]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("В ролях", "Cast", lang: lang))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(cast) { person in
                        HStack(spacing: 9) {
                            CachedAsyncImage(
                                url: TMDBService.imageURL(path: person.profilePath, size: "w185", settings: store.settings),
                                contentMode: .fill,
                                placeholderIcon: "person.fill"
                            )
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(person.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                if let ch = person.character, !ch.isEmpty {
                                    Text(ch)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.surface))
                        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
                    }
                }
            }
            .frame(height: 46)
        }
    }

    private var episodesShelfSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(L10n.t("Серии", "Episodes", lang: lang))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)

                HStack(spacing: 5) {
                    SkeletonCapsule(width: 54, height: 28, delay: 0.0)
                    SkeletonCapsule(width: 54, height: 28, delay: 0.08)
                    SkeletonCapsule(width: 54, height: 28, delay: 0.16)
                }
                Spacer()
            }
            .frame(height: 34)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(0..<6, id: \.self) { idx in
                        EpisodeCardSkeleton(index: idx)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 141)
        }
    }

    private var castSectionSkeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("В ролях", "Cast", lang: lang))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    let widths: [CGFloat] = [92, 108, 82, 98, 88, 104, 76]
                    ForEach(Array(widths.enumerated()), id: \.offset) { idx, w in
                        CastPillSkeleton(nameWidth: w, index: idx)
                    }
                }
            }
            .frame(height: 46)
        }
    }

    // MARK: - Data Loading

    private func loadAll() async {
        isLoadingDetail = true
        isLoadingTorrents = true
        torrentError = nil

        do {
            let fetched = try await store.tmdb.fetchDetail(for: item, settings: store.settings)
            if fetched.item.kind == .tv, let firstSeason = fetched.seasons.first?.seasonNumber {
                if episodesBySeason[firstSeason] == nil {
                    self.loadingEpisodesSeason = firstSeason
                }
                self.detail = fetched
                self.isLoadingDetail = false
                Task { await loadEpisodesIfNeeded(season: firstSeason) }
            } else {
                self.detail = fetched
                self.isLoadingDetail = false
            }
        } catch {
            self.detail = MediaDetail(
                item: item,
                tagline: nil,
                runtime: nil,
                numberOfSeasons: nil,
                numberOfEpisodes: nil,
                status: nil,
                genres: [],
                seasons: [],
                cast: [],
                imdbId: nil,
                countries: [],
                englishTitle: nil
            )
            self.isLoadingDetail = false
        }

        await loadTorrents()
    }

    private func loadEpisodesIfNeeded(season: Int) async {
        guard episodesBySeason[season] == nil else { return }
        loadingEpisodesSeason = season
        if let eps = try? await store.tmdb.fetchSeasonEpisodes(tvId: item.id, seasonNumber: season, settings: store.settings) {
            episodesBySeason[season] = eps
        }
        if loadingEpisodesSeason == season {
            loadingEpisodesSeason = nil
        }
    }

    private func loadTorrents() async {
        guard let currentDetail = detail else { return }
        isLoadingTorrents = true
        torrentError = nil

        do {
            let found = try await store.parser.searchTorrents(
                for: currentDetail,
                customQuery: nil,
                settings: store.settings
            )
            self.releases = found
        } catch {
            self.torrentError = error.localizedDescription
            self.releases = []
        }
        isLoadingTorrents = false
    }
}
