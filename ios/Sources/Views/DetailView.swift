import SwiftUI

struct DetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass

    let item: MediaItem

    @State private var detail: MediaDetail?
    @State private var releases: [TorrentRelease] = []
    @State private var isLoadingTorrents = true
    @State private var torrentError: String?

    @State private var selectedSeason: Int? = nil
    @State private var episodesBySeason: [Int: [MediaEpisode]] = [:]
    @State private var loadingEpisodesSeason: Int? = nil
    @State private var selectedEpisode: MediaEpisode? = nil

    @State private var inspectingRelease: TorrentRelease? = nil
    @State private var showFullOverview = false

    private var isCompact: Bool { sizeClass == .compact }
    private var displayItem: MediaItem { detail?.item ?? item }

    private var eyebrowMeta: String {
        var parts: [String] = [displayItem.kind.localizedLabel.uppercased()]
        if let year = displayItem.year { parts.append(year) }
        if let country = detail?.countries.first { parts.append(country) }
        if let rt = detail?.runtimeText { parts.append(rt) }
        return parts.joined(separator: "  ·  ")
    }

    private var activeSeasonForEpisodes: Int? {
        guard displayItem.kind == .tv else { return nil }
        if let s = selectedSeason, s > 0 { return s }
        return detail?.seasons.first?.seasonNumber
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection

                    VStack(alignment: .leading, spacing: 24) {
                        if displayItem.kind == .tv {
                            episodesShelf(seasonNumber: activeSeasonForEpisodes, scrollProxy: proxy)
                        }

                        TorrentPickerView(
                            mediaItem: displayItem,
                            isSeries: displayItem.kind == .tv,
                            releases: releases,
                            isLoading: isLoadingTorrents,
                            errorMessage: torrentError,
                            selectedSeason: $selectedSeason,
                            requestedEpisode: selectedEpisode,
                            onInspectRelease: { rel in inspectingRelease = rel },
                            onRetry: { Task { await loadTorrents() } }
                        )
                        .id("torrents-anchor")

                        if let cast = detail?.cast, !cast.isEmpty {
                            castSection(cast)
                        }
                    }
                    .padding(.horizontal, isCompact ? 16 : 32)
                    .padding(.top, 10)
                    .padding(.bottom, 54)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .background(Theme.bg.ignoresSafeArea())
        }
        .sheet(item: $inspectingRelease) { rel in
            TorrentFilesSheet(
                release: rel,
                mediaItem: displayItem,
                episodesLookup: episodesBySeason,
                preselectedSeason: selectedEpisode?.seasonNumber ?? selectedSeason,
                preselectedEpisode: selectedEpisode?.episodeNumber
            )
            .environmentObject(store)
            .onAppear { store.isFilesSheetPresented = true }
            .onDisappear { store.isFilesSheetPresented = false }
        }
        .onChange(of: store.dismissFilesSheetTrigger) { _, _ in
            inspectingRelease = nil
        }
        .task(id: item.uniqueKey) {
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

    // MARK: - Adaptive Hero (Side-by-side on iPad, Stacked Editorial on iPhone!)

    private var heroSection: some View {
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
                .opacity(0.6)
                .blur(radius: displayItem.backdropPath == nil ? 22 : 0)
            }

            LinearGradient(
                stops: [
                    .init(color: Theme.bg.opacity(0.32), location: 0.0),
                    .init(color: Theme.bg.opacity(0.18), location: 0.28),
                    .init(color: Theme.bg.opacity(0.82), location: 0.72),
                    .init(color: Theme.bg, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            if isCompact {
                iPhoneHeroContent
                    .padding(.horizontal, 16)
                    .padding(.top, 118)
                    .padding(.bottom, 18)
            } else {
                iPadHeroContent
                    .padding(.horizontal, 32)
                    .padding(.top, 92)
                    .padding(.bottom, 24)
            }
        }
        .frame(minHeight: isCompact ? 380 : 420)
    }

    private var iPadHeroContent: some View {
        HStack(alignment: .bottom, spacing: 24) {
            Color.clear
                .frame(width: 184, height: 276)
                .overlay {
                    CachedAsyncImage(
                        url: TMDBService.imageURL(path: displayItem.posterPath, size: "w500", settings: store.settings),
                        contentMode: .fill,
                        placeholderIcon: displayItem.kind.systemImage
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.65), radius: 24, y: 12)

            heroInfoColumn
        }
    }

    private var iPhoneHeroContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 14) {
                Color.clear
                    .frame(width: 108, height: 162)
                    .overlay {
                        CachedAsyncImage(
                            url: TMDBService.imageURL(path: displayItem.posterPath, size: "w342", settings: store.settings),
                            contentMode: .fill,
                            placeholderIcon: displayItem.kind.systemImage
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.6), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 6) {
                    Text(eyebrowMeta)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)

                    Text(displayItem.title)
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(3)

                    if displayItem.originalTitle.lowercased() != displayItem.title.lowercased() {
                        Text(displayItem.originalTitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }

                    metadataTagsRow
                }
            }

            if !displayItem.overview.isEmpty {
                Text(displayItem.overview)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.textPrimary.opacity(0.84))
                    .lineSpacing(3)
                    .lineLimit(showFullOverview ? nil : 3)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) { showFullOverview.toggle() }
                    }
            }

            actionButtonsRow
        }
    }

    private var heroInfoColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrowMeta)
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.textSecondary)

            Text(displayItem.title)
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)

            if displayItem.originalTitle.lowercased() != displayItem.title.lowercased() {
                Text(displayItem.originalTitle)
                    .font(.system(size: 15.5))
                    .foregroundStyle(Theme.textSecondary)
            }

            metadataTagsRow

            if !displayItem.overview.isEmpty {
                Text(displayItem.overview)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textPrimary.opacity(0.85))
                    .lineSpacing(3.5)
                    .lineLimit(showFullOverview ? nil : 3)
                    .frame(maxWidth: 640, alignment: .leading)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) { showFullOverview.toggle() }
                    }
            }

            actionButtonsRow
                .padding(.top, 4)
        }
    }

    private var metadataTagsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                if displayItem.voteAverage > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.ratingColor(displayItem.voteAverage))
                        Text(displayItem.ratingFormatted)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .liquidGlassCapsule(clear: true)
                }

                if let genres = detail?.genres {
                    ForEach(genres.prefix(3)) { g in
                        Text(g.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary.opacity(0.88))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .liquidGlassCapsule(clear: true)
                    }
                } else {
                    SkeletonCapsule(width: 68, height: 24)
                    SkeletonCapsule(width: 84, height: 24)
                }
            }
        }
        .frame(minHeight: 26)
    }

    private var actionButtonsRow: some View {
        let bookmarked = store.isBookmarked(displayItem)
        return Button {
            store.toggleBookmark(displayItem)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(bookmarked ? "В закладках" : "Сохранить в закладки")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(bookmarked ? Color.black.opacity(0.92) : .white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background {
                if bookmarked {
                    Capsule().fill(Color.white)
                }
            }
            .liquidGlassCapsule(interactive: true, clear: !bookmarked)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Episodes Shelf (Fixed-Geometry Skeletons -> Zero Layout Jumps!)

    private func episodesShelf(seasonNumber: Int?, scrollProxy: ScrollViewProxy) -> some View {
        let episodes = seasonNumber.flatMap { episodesBySeason[$0] } ?? []
        let allSeasons = detail?.seasons ?? []
        let cardW: CGFloat = isCompact ? 174 : 204
        let cardH: CGFloat = isCompact ? 98 : 114
        let isStillLoading = (detail == nil) || (seasonNumber != nil && loadingEpisodesSeason == seasonNumber && episodes.isEmpty)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("Серии")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)

                if detail == nil {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            SkeletonCapsule(width: 64, height: 32)
                            SkeletonCapsule(width: 64, height: 32)
                            SkeletonCapsule(width: 64, height: 32)
                        }
                        .padding(.vertical, 2)
                    }
                } else if allSeasons.count > 1, let activeSeason = seasonNumber {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(allSeasons) { s in
                                GlassPill(text: "\(s.seasonNumber) сез.", isSelected: activeSeason == s.seasonNumber) {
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
                }

                if selectedEpisode != nil {
                    Button("Сброс") { selectedEpisode = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(minHeight: 36)

            if isStillLoading {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(0..<5, id: \.self) { idx in
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    SkeletonBlock(width: cardW, height: cardH, cornerRadius: 12)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(Theme.border, lineWidth: 0.75)
                                        )
                                    Capsule()
                                        .fill(Color.white.opacity(0.09))
                                        .frame(width: 52, height: 19)
                                        .padding(7)
                                }
                                SkeletonBlock(
                                    width: cardW * (idx % 2 == 0 ? 0.78 : 0.64),
                                    height: 15,
                                    cornerRadius: 5
                                )
                            }
                            .frame(width: cardW)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else if !episodes.isEmpty, let activeSeason = seasonNumber {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(episodes) { ep in
                            let isChosen = selectedEpisode?.id == ep.id
                            Button {
                                if isChosen {
                                    selectedEpisode = nil
                                } else {
                                    selectedEpisode = ep
                                    selectedSeason = activeSeason
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        scrollProxy.scrollTo("torrents-anchor", anchor: .top)
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.clear
                                        .frame(width: cardW, height: cardH)
                                        .overlay {
                                            CachedAsyncImage(
                                                url: TMDBService.imageURL(path: ep.stillPath ?? displayItem.backdropPath, size: "w300", settings: store.settings),
                                                contentMode: .fill,
                                                placeholderIcon: "tv"
                                            )
                                        }
                                        .overlay(alignment: .bottom) {
                                            LinearGradient(colors: [Color.clear, Color.black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                                                .frame(height: 50)
                                        }
                                        .overlay(alignment: .bottom) {
                                            HStack {
                                                HStack(spacing: 4.5) {
                                                    if store.isLastUsedEpisode(ep, for: displayItem) {
                                                        Circle()
                                                            .fill(Theme.mint)
                                                            .frame(width: 6, height: 6)
                                                    }
                                                    Text(ep.code)
                                                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                                        .foregroundStyle(.white)
                                                }
                                                .padding(.horizontal, 7.5)
                                                .padding(.vertical, 3)
                                                .liquidGlassCapsule(clear: true)
                                                Spacer()
                                                if let rt = ep.runtime, rt > 0 {
                                                    Text("\(rt) мин")
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundStyle(.white.opacity(0.85))
                                                }
                                            }
                                            .padding(7)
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
                                        .frame(height: 15, alignment: .leading)
                                }
                                .frame(width: cardW)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isStillLoading)
    }

    private func castSection(_ cast: [CastMember]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("В ролях")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(cast) { person in
                        HStack(spacing: 8) {
                            CachedAsyncImage(
                                url: TMDBService.imageURL(path: person.profilePath, size: "w185", settings: store.settings),
                                contentMode: .fill,
                                placeholderIcon: "person.fill"
                            )
                            .frame(width: 32, height: 32)
                            .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 1) {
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
        }
    }

    // MARK: - Loading

    private func loadAll() async {
        isLoadingTorrents = true
        torrentError = nil

        do {
            let fetched = try await store.tmdb.fetchDetail(for: item, settings: store.settings)
            if fetched.item.kind == .tv, let firstSeason = fetched.seasons.first?.seasonNumber {
                self.loadingEpisodesSeason = firstSeason
                self.detail = fetched
                Task { await loadEpisodesIfNeeded(season: firstSeason) }
            } else {
                self.detail = fetched
            }
        } catch {
            self.detail = MediaDetail(
                item: item, tagline: nil, runtime: nil, numberOfSeasons: nil, numberOfEpisodes: nil,
                status: nil, genres: [], seasons: [], cast: [], imdbId: nil, countries: [], englishTitle: nil
            )
        }

        await loadTorrents()
    }

    private func loadEpisodesIfNeeded(season: Int) async {
        guard episodesBySeason[season] == nil else { return }
        loadingEpisodesSeason = season
        if let eps = try? await store.tmdb.fetchSeasonEpisodes(tvId: item.id, seasonNumber: season, settings: store.settings) {
            episodesBySeason[season] = eps
        }
        if loadingEpisodesSeason == season { loadingEpisodesSeason = nil }
    }

    private func loadTorrents() async {
        guard let currentDetail = detail else { return }
        isLoadingTorrents = true
        torrentError = nil
        do {
            self.releases = try await store.parser.searchTorrents(
                for: currentDetail,
                customQuery: nil,
                settings: store.settings
            )
        } catch {
            self.torrentError = error.localizedDescription
            self.releases = []
        }
        isLoadingTorrents = false
    }
}
