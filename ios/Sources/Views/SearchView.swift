import SwiftUI
import UIKit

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
}

struct SearchView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass

    let onSelectMedia: (MediaItem) -> Void
    var isSearchFocusedOut: Binding<Bool>? = nil
    var focusRequestTrigger: UUID = UUID()

    @State private var query: String = ""
    @State private var scope: SearchScope = .all
    @State private var results: [MediaItem] = []
    @State private var isSearching = false
    @State private var hasCompletedSearch = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    // Direct parser search
    @State private var rawMode = false
    @State private var rawReleases: [TorrentRelease] = []
    @State private var rawSeason: Int? = nil
    @State private var rawInspectingRelease: TorrentRelease? = nil
    @State private var isLoadingRaw = false
    @State private var rawError: String?

    @FocusState private var isSearchFieldFocused: Bool

    private var isCompact: Bool { sizeClass == .compact }
    private var isQueryEmpty: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var showCompactScopeBar: Bool { isCompact && (!isQueryEmpty || isSearchFieldFocused) }

    private var gridColumns: [GridItem] {
        if isCompact {
            return [GridItem(.adaptive(minimum: 112, maximum: 165), spacing: 14)]
        } else {
            return [GridItem(.adaptive(minimum: 162, maximum: 205), spacing: 20)]
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            RadialGradient(
                colors: [
                    Color.white.opacity(isQueryEmpty ? 0.065 : 0.025),
                    Color.clear
                ],
                center: .top,
                startRadius: 30,
                endRadius: 460
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.4), value: isQueryEmpty)

            ScrollView {
                VStack(spacing: isCompact ? 16 : 28) {
                    if !isCompact {
                        searchHero
                            .animation(.spring(response: 0.44, dampingFraction: 0.86), value: isQueryEmpty)
                    } else {
                        iPhoneTopSearchRow
                    }

                    ZStack(alignment: .top) {
                        if isQueryEmpty {
                            idleShelves
                                .transition(.opacity)
                        } else if rawMode {
                            TorrentPickerView(
                                mediaItem: nil,
                                isSeries: false,
                                releases: rawReleases,
                                isLoading: isLoadingRaw,
                                errorMessage: rawError,
                                selectedSeason: $rawSeason,
                                onInspectRelease: { rel in rawInspectingRelease = rel },
                                onRetry: { Task { await performRawSearch(query) } }
                            )
                            .transition(.opacity)
                        } else {
                            resultsGrid
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.16), value: isQueryEmpty)
                }
                .animation(.snappy(duration: 0.28, extraBounce: 0), value: showCompactScopeBar)
                .padding(.horizontal, isCompact ? 16 : 32)
                .padding(.top, isCompact ? 8 : 76)
                .padding(.bottom, isCompact ? 32 : 52)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .sheet(item: $rawInspectingRelease) { rel in
            TorrentFilesSheet(
                release: rel,
                mediaItem: nil
            )
            .environmentObject(store)
        }
        .onChange(of: query) { _, newValue in
            scheduleSearch(newValue)
        }
        .onChange(of: scope) { _, _ in
            if !isQueryEmpty && !rawMode {
                scheduleSearch(query, immediate: true)
            }
        }
        .onChange(of: isSearchFieldFocused) { _, focused in
            isSearchFocusedOut?.wrappedValue = focused
        }
        .onChange(of: focusRequestTrigger) { _, _ in
            if isCompact {
                isSearchFieldFocused = true
            }
        }
        .onDisappear {
            dismissKeyboard()
        }
    }

    private func dismissKeyboard() {
        isSearchFieldFocused = false
        isSearchFocusedOut?.wrappedValue = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: - iPhone Top Search Bar (Right at the Top, Leaves Exact Room for Top-Right Settings Gear!)

    private var iPhoneTopSearchRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                searchInputCapsule

                if isSearchFieldFocused {
                    Button {
                        dismissKeyboard()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                } else {
                    // Exact 44pt slot matching MainView's top-right floating Settings gear button!
                    Color.clear
                        .frame(width: 44, height: 44)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.18), value: isSearchFieldFocused)

            // Smooth clipped curtain accordion — slides cleanly out from under SearchBar in 1:1 lockstep
            // with content below, NEVER bleeding over SearchBar or "Недавно искали"!
            scopePillsBar
                .padding(.top, showCompactScopeBar ? 10 : 0)
                .opacity(showCompactScopeBar ? 1 : 0)
                .offset(y: showCompactScopeBar ? 0 : -6)
                .frame(height: showCompactScopeBar ? 48 : 0, alignment: .top)
                .clipped()
                .allowsHitTesting(showCompactScopeBar)
        }
    }

    // MARK: - Search Hero (iPad Top Layout + Shared Input Components)

    private var searchHero: some View {
        VStack(spacing: 14) {
            searchInputCapsule
                .frame(maxWidth: isQueryEmpty ? 600 : .infinity)

            scopePillsBar
                .frame(maxWidth: isQueryEmpty ? 600 : .infinity)
        }
    }

    private var searchInputCapsule: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? .white : Theme.textMuted)

            TextField(
                "",
                text: $query,
                prompt: Text("Фильмы, сериалы…").foregroundStyle(Theme.textMuted)
            )
            .font(.system(size: 16.5))
            .foregroundStyle(.white)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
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
                ProgressView().controlSize(.small)
            } else if !query.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.22)) {
                        query = ""
                        results = []
                        rawMode = false
                        rawReleases = []
                        errorMessage = nil
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, isCompact ? 15 : 18)
        .frame(height: isCompact ? 44 : 50)
        .contentShape(Capsule())
        .onTapGesture {
            if !isSearchFieldFocused {
                isSearchFieldFocused = true
            }
        }
        // Non-interactive glass on text input so touches NEVER get eaten by glass press bounce -> instant 1st-tap focus!
        .liquidGlassCapsule(interactive: false)
        .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
    }

    private var scopePillsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases, id: \.self) { s in
                    GlassPill(text: s.rawValue, isSelected: !rawMode && scope == s) {
                        rawMode = false
                        scope = s
                    }
                }

                if !isQueryEmpty {
                    GlassPill(
                        text: rawMode ? "Карточки" : "В парсере",
                        icon: rawMode ? "square.grid.2x2" : "bolt.fill",
                        isSelected: rawMode
                    ) {
                        rawMode.toggle()
                        if rawMode {
                            Task { await performRawSearch(query) }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Idle Shelves (Recently Searched Only — Bookmarks Live in Their Own Tab!)

    private var idleShelves: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !store.recentMedia.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("Недавно искали")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                store.clearRecentMedia()
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 24, height: 24)
                                .liquidGlassCircle(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: isCompact ? 12 : 16) {
                            ForEach(store.recentMedia.prefix(12)) { item in
                                PosterCardView(item: item) {
                                    isSearchFieldFocused = false
                                    onSelectMedia(item)
                                }
                                .frame(width: isCompact ? 124 : 158)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                store.removeRecentMedia(item)
                                            }
                                        } label: {
                                            Label("Убрать из недавних", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Results Grid

    private var resultsGrid: some View {
        Group {
            if let err = errorMessage {
                VStack(spacing: 12) {
                    Text(err)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        GlassPill(text: "Повторить", isSelected: true) {
                            scheduleSearch(query, immediate: true)
                        }
                        GlassPill(text: "В парсере") {
                            rawMode = true
                            Task { await performRawSearch(query) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else if (isSearching || !hasCompletedSearch) && results.isEmpty {
                // Shimmering poster card skeletons while search is debouncing/loading -> NEVER flashes "ничего не найдено"!
                LazyVGrid(columns: gridColumns, spacing: isCompact ? 18 : 24) {
                    ForEach(0..<6, id: \.self) { idx in
                        VStack(alignment: .leading, spacing: 7) {
                            SkeletonBlock(height: isCompact ? 186 : 254, cornerRadius: 12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Theme.border, lineWidth: 0.75)
                                )
                            SkeletonBlock(width: idx % 2 == 0 ? 96 : 78, height: 13, cornerRadius: 4)
                            SkeletonBlock(width: 52, height: 10, cornerRadius: 3)
                        }
                    }
                }
            } else if results.isEmpty && hasCompletedSearch && !isSearching {
                VStack(spacing: 12) {
                    Text("В каталоге TMDB ничего не найдено")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    GlassPill(text: "Искать «\(query)» в парсере", isSelected: true) {
                        rawMode = true
                        Task { await performRawSearch(query) }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                LazyVGrid(columns: gridColumns, spacing: isCompact ? 18 : 24) {
                    ForEach(results) { item in
                        PosterCardView(item: item) {
                            isSearchFieldFocused = false
                            store.addRecentMedia(item)
                            onSelectMedia(item)
                        }
                    }
                }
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
            hasCompletedSearch = false
            return
        }

        if rawMode {
            isLoadingRaw = true
            searchTask = Task {
                if !immediate { try? await Task.sleep(nanoseconds: 420_000_000) }
                guard !Task.isCancelled else { return }
                await performRawSearch(trimmed)
            }
            return
        }

        // Immediately enter searching state BEFORE debounce sleep so "ничего не найдено" NEVER flashes early!
        isSearching = true
        hasCompletedSearch = false
        errorMessage = nil

        searchTask = Task {
            if !immediate { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            do {
                let found = try await store.tmdb.search(query: trimmed, filter: scope.mediaKind, settings: store.settings)
                guard !Task.isCancelled else { return }
                self.results = found
                self.hasCompletedSearch = true
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = error.localizedDescription
                self.hasCompletedSearch = true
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
