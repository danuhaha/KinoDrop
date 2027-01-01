import SwiftUI

enum SearchScope: String, CaseIterable {
    case all = "Всё"
    case movie = "Фильмы"
    case tv = "Сериалы"

    var mediaKind: MediaKind? {
        switch self {
        case .all: return nil
        case .movie: return .movie
        case .tv: return .tv
        }
    }

    func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .all: return L10n.t("Всё", "All", lang: lang)
        case .movie: return L10n.t("Фильмы", "Movies", lang: lang)
        case .tv: return L10n.t("Сериалы", "Series", lang: lang)
        }
    }
}

struct SearchView: View {
    @EnvironmentObject private var store: AppStore

    @Binding var searchFocusTrigger: Int
    let onSelectMedia: (MediaItem) -> Void

    @State private var query: String = ""
    @State private var scope: SearchScope = .all
    @State private var results: [MediaItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    // Direct raw parser search mode
    @State private var rawMode = false
    @State private var rawReleases: [TorrentRelease] = []
    @State private var rawSeason: Int? = nil
    @State private var rawInspectingRelease: TorrentRelease? = nil
    @State private var isLoadingRaw = false
    @State private var rawError: String?
    @State private var isClearRecentHovered = false

    @FocusState private var isSearchFieldFocused: Bool

    private let gridColumns = [
        GridItem(.adaptive(minimum: 168, maximum: 205), spacing: 22)
    ]

    private var isQueryEmpty: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Subtle ambient mist behind hero
            RadialGradient(
                colors: [
                    Color.white.opacity(isQueryEmpty ? 0.065 : 0.025),
                    Color.clear
                ],
                center: .top,
                startRadius: 40,
                endRadius: 540
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.45), value: isQueryEmpty)

            ScrollView {
                VStack(spacing: 28) {
                    searchHero
                        .animation(.spring(response: 0.46, dampingFraction: 0.86), value: isQueryEmpty)

                    ZStack(alignment: .top) {
                        if isQueryEmpty {
                            idleShelves
                                .transition(.opacity.combined(with: .offset(y: 12)))
                        } else if rawMode {
                            TorrentPickerView(
                                mediaItem: nil,
                                isSeries: false,
                                knownSeasonsCount: 0,
                                releases: rawReleases,
                                isLoading: isLoadingRaw,
                                errorMessage: rawError,
                                selectedSeason: $rawSeason,
                                onInspectRelease: { rel in
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                                        rawInspectingRelease = rel
                                    }
                                },
                                onRetry: {
                                    Task { await performRawSearch(query) }
                                }
                            )
                            .transition(.opacity.combined(with: .offset(y: 10)))
                        } else {
                            resultsGrid
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                    }
                    .animation(.spring(response: 0.42, dampingFraction: 0.88), value: isQueryEmpty)
                    .animation(.easeInOut(duration: 0.22), value: rawMode)
                }
                .padding(.horizontal, 36)
                .padding(.top, 78)
                .padding(.bottom, 52)
            }

            if let rel = rawInspectingRelease {
                TorrentFilesOverlay(
                    release: rel,
                    mediaItem: nil,
                    onClose: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            rawInspectingRelease = nil
                        }
                    }
                )
                .zIndex(50)
                .transition(.opacity)
            }
        }
        .background(Theme.bg)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: searchFocusTrigger) { _, _ in
            isSearchFieldFocused = true
        }
        .onChange(of: query) { _, newValue in
            scheduleSearch(newValue)
        }
        .onChange(of: scope) { _, _ in
            if !isQueryEmpty && !rawMode {
                scheduleSearch(query, immediate: true)
            }
        }
    }

    // MARK: - Smoothly Animated Liquid Glass Search Hero

    private var searchHero: some View {
        VStack(spacing: 14) {
            // Floating Liquid Glass Search Capsule — smoothly expands width on typing!
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(isSearchFieldFocused ? .white : Theme.textMuted)

                TextField("", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.white)
                    .focused($isSearchFieldFocused)
                    .onSubmit {
                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        if rawMode {
                            Task { await performRawSearch(trimmed) }
                        } else {
                            scheduleSearch(trimmed, immediate: true)
                        }
                    }

                if isSearching || isLoadingRaw {
                    ProgressView()
                        .controlSize(.small)
                } else if !query.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                            query = ""
                            results = []
                            rawMode = false
                            rawReleases = []
                            errorMessage = nil
                        }
                        isSearchFieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }

                Text("⌘K")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            .frame(maxWidth: isQueryEmpty ? 640 : .infinity)
            .liquidGlassCapsule(interactive: true)
            .shadow(color: .black.opacity(0.32), radius: 20, y: 8)

            // Scope Pills + Raw Parser Toggle
            HStack(spacing: 8) {
                if isQueryEmpty { Spacer(minLength: 0) }

                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(SearchScope.allCases, id: \.self) { s in
                            GlassPill(text: s.localizedTitle(store.settings.language), isSelected: !rawMode && scope == s) {
                                rawMode = false
                                scope = s
                            }
                        }
                    }
                }

                Spacer(minLength: 0)

                if !isQueryEmpty {
                    let lang = store.settings.language
                    GlassPill(
                        text: rawMode ? L10n.t("К карточкам", "Catalog view", lang: lang) : L10n.t("Напрямую в парсере", "Search parser directly", lang: lang),
                        icon: rawMode ? "square.grid.2x2" : "bolt.fill",
                        isSelected: rawMode
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            rawMode.toggle()
                        }
                        if rawMode {
                            Task { await performRawSearch(query) }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(maxWidth: isQueryEmpty ? 640 : .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Clean Idle Shelves (no random recent-search chips!)

    private var idleShelves: some View {
        let lang = store.settings.language
        return VStack(alignment: .leading, spacing: 32) {
            if !store.bookmarks.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.t("Закладки", "Bookmarks", lang: lang))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(store.bookmarks.prefix(12)) { bm in
                                PosterCardView(item: bm.item) {
                                    onSelectMedia(bm.item)
                                }
                                .frame(width: 162)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                    }
                    .padding(.horizontal, -12)
                    .padding(.vertical, -8)
                }
            }

            if !store.recentMedia.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text(L10n.t("Недавно искали", "Recently viewed", lang: lang))
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isClearRecentHovered = false
                                store.clearRecentMedia()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                if isClearRecentHovered {
                                    Text(L10n.t("Очистить", "Clear", lang: lang))
                                        .font(.system(size: 12, weight: .medium))
                                        .transition(.opacity)
                                }
                            }
                            .foregroundStyle(isClearRecentHovered ? .white : Theme.textSecondary)
                            .padding(.horizontal, isClearRecentHovered ? 10 : 7)
                            .frame(height: 24)
                            .liquidGlassCapsule(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                isClearRecentHovered = hovering
                            }
                        }
                        .help(L10n.t("Очистить историю поиска", "Clear recent history", lang: lang))
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(store.recentMedia.prefix(12)) { item in
                                RecentPosterCard(
                                    item: item,
                                    onSelect: { onSelectMedia(item) },
                                    onRemove: {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            store.removeRecentMedia(item)
                                        }
                                    }
                                )
                                .frame(width: 162)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                    }
                    .padding(.horizontal, -12)
                    .padding(.vertical, -8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Search Results Grid

    private var resultsGrid: some View {
        let lang = store.settings.language
        return Group {
            if let err = errorMessage {
                VStack(spacing: 14) {
                    Text(err)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        GlassPill(text: L10n.t("Повторить", "Retry", lang: lang), isSelected: true) {
                            scheduleSearch(query, immediate: true)
                        }
                        GlassPill(text: L10n.t("Искать в парсере", "Search in parser", lang: lang)) {
                            rawMode = true
                            Task { await performRawSearch(query) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
            } else if isSearching && results.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 90)
            } else if results.isEmpty && !isSearching {
                VStack(spacing: 14) {
                    Text(L10n.t("В каталоге TMDB ничего не найдено", "Nothing found in TMDB catalog", lang: lang))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    GlassPill(text: L10n.t("Искать «\(query)» напрямую в парсере", "Search \"\(query)\" directly in parser", lang: lang), isSelected: true) {
                        rawMode = true
                        Task { await performRawSearch(query) }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 26) {
                    ForEach(results) { item in
                        PosterCardView(item: item) {
                            store.addRecentMedia(item)
                            onSelectMedia(item)
                        }
                    }
                }
                .animation(.easeOut(duration: 0.22), value: results.map(\.uniqueKey))
            }
        }
    }

    // MARK: - Search Execution

    private func scheduleSearch(_ text: String, immediate: Bool = false) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            errorMessage = nil
            isSearching = false
            return
        }

        if rawMode {
            searchTask = Task {
                if !immediate { try? await Task.sleep(nanoseconds: 420_000_000) }
                guard !Task.isCancelled else { return }
                await performRawSearch(trimmed)
            }
            return
        }

        searchTask = Task {
            if !immediate { try? await Task.sleep(nanoseconds: 280_000_000) }
            guard !Task.isCancelled else { return }
            isSearching = true
            errorMessage = nil
            do {
                let found = try await store.tmdb.search(query: trimmed, filter: scope.mediaKind, settings: store.settings)
                guard !Task.isCancelled else { return }
                self.results = found
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
            }
            self.isSearching = false
        }
    }

    private func performRawSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isLoadingRaw = true
        rawError = nil
        do {
            self.rawReleases = try await store.parser.searchRaw(query: trimmed, settings: store.settings)
        } catch {
            self.rawError = error.localizedDescription
            self.rawReleases = []
        }
        isLoadingRaw = false
    }
}

private struct RecentPosterCard: View {
    @EnvironmentObject private var store: AppStore
    let item: MediaItem
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        let lang = store.settings.language
        PosterCardView(item: item, onSelect: onSelect)
            .overlay(alignment: .topTrailing) {
                if isHovered {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.black.opacity(0.68)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .help(L10n.t("Убрать из недавних", "Remove from recent", lang: lang))
                    .transition(.opacity)
                }
            }
            .contextMenu {
                Button(role: .destructive, action: onRemove) {
                    Label(L10n.t("Убрать из недавних", "Remove from recent", lang: lang), systemImage: "trash")
                }
            }
            .onHover { isHovered = $0 }
    }
}
