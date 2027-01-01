import SwiftUI

struct TorrentPickerView: View {
    @EnvironmentObject private var store: AppStore

    let mediaItem: MediaItem?
    let isSeries: Bool
    let knownSeasonsCount: Int
    let releases: [TorrentRelease]
    let isLoading: Bool
    let errorMessage: String?
    @Binding var selectedSeason: Int?
    var requestedEpisode: MediaEpisode? = nil
    let onInspectRelease: (TorrentRelease) -> Void
    let onRetry: () -> Void

    // Local popover/search UI state; actual filters live persistently in store.savedFilters!
    @State private var showFiltersPopover = false
    @State private var quickFilterText: String = ""
    @State private var voiceSearchQuery: String = ""

    @State private var expandedTracksIDs: Set<String> = []

    private var selectedResolutions: Set<VideoResolution> { Set(store.savedFilters.resolutions) }
    private var selectedHDR: HDRType { store.savedFilters.hdr }
    private var selectedVoices: Set<String> { Set(store.savedFilters.voices) }
    private var singleVoiceOnly: Bool { store.savedFilters.singleVoiceOnly }
    private var selectedSubFilter: SubtitleFilter { store.savedFilters.subFilter }
    private var selectedTrackers: Set<String> { Set(store.savedFilters.trackers) }
    private var hideZeroSeeders: Bool { store.savedFilters.hideZeroSeeders }
    private var sortOption: TorrentSortOption { store.savedFilters.sortOption }

    // MARK: - Facets

    private var availableSeasons: [Int] {
        var set = Set<Int>()
        for r in releases {
            for s in r.seasons { set.insert(s) }
        }
        return Array(set).sorted()
    }

    private var hasMultiSeasonPacks: Bool {
        releases.contains { $0.seasons.count > 1 }
    }

    private var availableResolutions: [VideoResolution] {
        let present = Set(releases.map(\.resolution)).union(selectedResolutions)
        return [.uhd, .qhd, .fhd, .hd, .sd].filter { present.contains($0) }
    }

    private var voiceCounts: [(voice: String, count: Int)] {
        var map: [String: (display: String, count: Int)] = [:]
        for r in releases {
            for v in r.voices {
                let key = v.lowercased()
                if let existing = map[key] {
                    map[key] = (existing.display, existing.count + 1)
                } else {
                    map[key] = (v, 1)
                }
            }
        }
        for saved in store.savedFilters.voices {
            let key = saved.lowercased()
            if map[key] == nil {
                map[key] = (saved, 0)
            }
        }
        return map.values
            .sorted { a, b in
                let aSel = selectedVoices.contains(where: { $0.lowercased() == a.display.lowercased() })
                let bSel = selectedVoices.contains(where: { $0.lowercased() == b.display.lowercased() })
                if aSel != bSel { return aSel }
                if a.count != b.count { return a.count > b.count }
                return a.display.localizedCaseInsensitiveCompare(b.display) == .orderedAscending
            }
            .map { ($0.display, $0.count) }
    }

    private var availableTrackers: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in releases {
            for t in r.trackers { counts[t, default: 0] += 1 }
        }
        for saved in store.savedFilters.trackers where counts[saved] == nil {
            counts[saved] = 0
        }
        return counts
            .sorted { a, b in
                let aSel = selectedTrackers.contains(a.key)
                let bSel = selectedTrackers.contains(b.key)
                if aSel != bSel { return aSel }
                if a.value != b.value { return a.value > b.value }
                return a.key.localizedCaseInsensitiveCompare(b.key) == .orderedAscending
            }
            .map { ($0.key, $0.value) }
    }

    private var activeHiddenFiltersCount: Int {
        var n = 0
        n += selectedResolutions.count
        if selectedHDR != .any { n += 1 }
        n += selectedVoices.count
        if singleVoiceOnly { n += 1 }
        if selectedSubFilter != .any { n += 1 }
        n += selectedTrackers.count
        if !quickFilterText.trimmingCharacters(in: .whitespaces).isEmpty { n += 1 }
        if hideZeroSeeders { n += 1 }
        return n
    }

    private var filteredReleases: [TorrentRelease] {
        let needle = quickFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = releases.filter { r in
            if hideZeroSeeders && r.seeders <= 0 { return false }
            if singleVoiceOnly && !r.isSingleVoice { return false }

            if let season = selectedSeason {
                if season == -1 {
                    if r.seasons.count <= 1 { return false }
                } else {
                    if !r.seasons.contains(season) { return false }
                }
            }

            if !selectedResolutions.isEmpty && !selectedResolutions.contains(r.resolution) {
                return false
            }

            switch selectedHDR {
            case .any: break
            case .hdr: if !r.isHDR { return false }
            case .dolbyVision: if !r.isDolbyVision { return false }
            case .sdr: if r.isHDR || r.isDolbyVision { return false }
            }

            if !selectedVoices.isEmpty {
                let targets = selectedVoices.map { $0.lowercased() }
                let matchesAny = targets.contains { target in
                    r.voices.contains { $0.lowercased() == target } ||
                    r.audioTracks.contains { ($0.trackTitle ?? "").lowercased().contains(target) }
                }
                if !matchesAny { return false }
            }

            switch selectedSubFilter {
            case .any: break
            case .withSubs: if !r.hasSubtitles { return false }
            case .russian: if !r.hasSubtitles || !r.subtitleLanguages.contains("RUS") { return false }
            case .english: if !r.hasSubtitles || !r.subtitleLanguages.contains("ENG") { return false }
            }

            if !selectedTrackers.isEmpty {
                let matchesAnyTracker = r.trackers.contains { selectedTrackers.contains($0) }
                if !matchesAnyTracker { return false }
            }

            if !needle.isEmpty {
                let hay = "\(r.title) \(r.voices.joined(separator: " ")) \(r.trackerDisplay) \(r.ripSource ?? "") \(r.videoCodec ?? "")".lowercased()
                if !hay.contains(needle) { return false }
            }

            return true
        }

        return filtered.sorted { a, b in
            switch sortOption {
            case .recommended:
                return a.smartScore > b.smartScore
            case .seeders:
                if a.seeders != b.seeders { return a.seeders > b.seeders }
                return a.resolution > b.resolution
            case .sizeAsc:
                if a.sizeBytes != b.sizeBytes { return a.sizeBytes < b.sizeBytes }
                return a.seeders > b.seeders
            case .sizeDesc:
                if a.sizeBytes != b.sizeBytes { return a.sizeBytes > b.sizeBytes }
                return a.seeders > b.seeders
            case .quality:
                if a.resolution != b.resolution { return a.resolution > b.resolution }
                return a.seeders > b.seeders
            case .date:
                return (a.publishDate ?? .distantPast) > (b.publishDate ?? .distantPast)
            }
        }
    }

    private var lang: AppLanguage { store.settings.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Ultra-clean Header: Title + Compact Season Pills + ONE "Filters" Button + Sort
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(L10n.t("Раздачи", "Releases", lang: lang))
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)

                    if !isLoading && !releases.isEmpty {
                        Text("\(filteredReleases.count)")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textMuted)
                    }
                }

                // Compact Season Pills inline for series
                if isSeries && !availableSeasons.isEmpty && !isLoading {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            GlassPill(text: L10n.t("Все", "All", lang: lang), isSelected: selectedSeason == nil) {
                                selectedSeason = nil
                            }
                            ForEach(availableSeasons, id: \.self) { season in
                                GlassPill(text: lang == .en ? "S\(season)" : "\(season) сез.", isSelected: selectedSeason == season) {
                                    selectedSeason = (selectedSeason == season) ? nil : season
                                }
                            }
                            if hasMultiSeasonPacks {
                                GlassPill(text: L10n.t("Сборники", "Packs", lang: lang), isSelected: selectedSeason == -1) {
                                    selectedSeason = (selectedSeason == -1) ? nil : -1
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else if isSeries && isLoading {
                    HStack(spacing: 5) {
                        SkeletonCapsule(width: 46, height: 28, delay: 0.0)
                        SkeletonCapsule(width: 54, height: 28, delay: 0.08)
                        SkeletonCapsule(width: 54, height: 28, delay: 0.16)
                    }
                }

                Spacer()

                if isLoading && releases.isEmpty {
                    HStack(spacing: 8) {
                        SkeletonCapsule(width: 88, height: 30, delay: 0.1)
                        SkeletonCapsule(width: 118, height: 30, delay: 0.18)
                    }
                } else if !releases.isEmpty {
                    let filtersWord = L10n.t("Фильтры", "Filters", lang: lang)
                    Button {
                        showFiltersPopover.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .medium))
                            Text(activeHiddenFiltersCount > 0 ? "\(filtersWord) · \(activeHiddenFiltersCount)" : filtersWord)
                                .font(.system(size: 12.5, weight: activeHiddenFiltersCount > 0 ? .semibold : .medium))
                        }
                        .foregroundStyle(activeHiddenFiltersCount > 0 ? Color.black.opacity(0.92) : Theme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7.5)
                        .background {
                            if activeHiddenFiltersCount > 0 { Capsule().fill(Color.white) }
                        }
                        .liquidGlassCapsule(interactive: true, clear: activeHiddenFiltersCount == 0)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showFiltersPopover, arrowEdge: .bottom) {
                        filtersPopoverContent
                    }

                    // Sort menu
                    Menu {
                        ForEach(TorrentSortOption.allCases, id: \.self) { opt in
                            Button {
                                store.savedFilters.sortOption = opt
                            } label: {
                                HStack {
                                    Text(opt.localizedTitle(lang))
                                    if sortOption == opt { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .medium))
                            Text(sortOption.localizedTitle(lang))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7.5)
                        .liquidGlassCapsule(interactive: true, clear: true)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .frame(height: 34)

            if isLoading {
                loadingState
            } else if let err = errorMessage {
                errorState(err)
            } else if releases.isEmpty {
                emptyState
            } else {
                if let ep = requestedEpisode {
                    episodeHintBanner(ep)
                }
                releaseRows
            }
        }
    }

    // MARK: - Hidden Filters Popover (clean, organized, zero page clutter!)

    private var filtersPopoverContent: some View {
        let filteredVoices = voiceSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty
            ? voiceCounts
            : voiceCounts.filter { $0.voice.localizedCaseInsensitiveContains(voiceSearchQuery) }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.t("Фильтры", "Filters", lang: lang))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if activeHiddenFiltersCount > 0 {
                    Button(L10n.t("Сбросить", "Reset", lang: lang)) {
                        resetFilters()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.coral)
                }
            }

            // Quick text filter
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMuted)
                TextField(L10n.t("Поиск по названию (HEVC, IMAX...)", "Filter by title (HEVC, IMAX...)", lang: lang), text: $quickFilterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))

            // Quality (multi-select!)
            if !availableResolutions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Качество (можно несколько)", "Quality (multi-select)", lang: lang))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        Spacer()
                        if !selectedResolutions.isEmpty {
                            Button(L10n.t("Любое", "Any", lang: lang)) { store.savedFilters.resolutions.removeAll() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sky)
                        }
                    }
                    HStack(spacing: 6) {
                        GlassPill(text: L10n.t("Любое", "Any", lang: lang), isSelected: selectedResolutions.isEmpty) {
                            store.savedFilters.resolutions.removeAll()
                        }
                        ForEach(availableResolutions, id: \.self) { res in
                            let active = selectedResolutions.contains(res)
                            GlassPill(text: res.label, isSelected: active) {
                                if active {
                                    store.savedFilters.resolutions.removeAll { $0 == res }
                                } else {
                                    store.savedFilters.resolutions.append(res)
                                }
                            }
                        }
                    }
                }
            }

            // Single voice + live seeders switches
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L10n.t("Только 1 озвучка (компактнее)", "Single audio track only (smaller)", lang: lang), isOn: $store.savedFilters.singleVoiceOnly)
                    .toggleStyle(.switch)
                    .font(.system(size: 12.5))
                Toggle(L10n.t("Скрыть без сидов", "Hide 0 seeders", lang: lang), isOn: $store.savedFilters.hideZeroSeeders)
                    .toggleStyle(.switch)
                    .font(.system(size: 12.5))
            }

            // HDR pills
            VStack(alignment: .leading, spacing: 6) {
                Text("HDR")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(HDRType.allCases, id: \.self) { h in
                            let active = (selectedHDR == h)
                            GlassPill(text: h.localizedTitle(lang), isSelected: active) {
                                store.savedFilters.hdr = (active && h != .any) ? .any : h
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // Subtitles pills
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Субтитры", "Subtitles", lang: lang))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SubtitleFilter.allCases, id: \.self) { s in
                            let active = (selectedSubFilter == s)
                            GlassPill(text: s.localizedTitle(lang), isSelected: active) {
                                store.savedFilters.subFilter = (active && s != .any) ? .any : s
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // Trackers (multi-select chips!)
            if !availableTrackers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Трекеры (можно несколько)", "Trackers (multi-select)", lang: lang))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        Spacer()
                        if !selectedTrackers.isEmpty {
                            Button(L10n.t("Все", "All", lang: lang)) { store.savedFilters.trackers.removeAll() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sky)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(availableTrackers, id: \.name) { item in
                                let active = selectedTrackers.contains(item.name)
                                GlassPill(text: item.name, isSelected: active, badge: item.count) {
                                    if active {
                                        store.savedFilters.trackers.removeAll { $0 == item.name }
                                    } else {
                                        store.savedFilters.trackers.append(item.name)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            // Voiceover multi-select list
            if !voiceCounts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(selectedVoices.isEmpty
                             ? L10n.t("Озвучка (можно несколько)", "Audio / Voiceover (multi-select)", lang: lang)
                             : L10n.t("Озвучка · выбрано \(selectedVoices.count)", "Audio · \(selectedVoices.count) selected", lang: lang))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        Spacer()
                        if !selectedVoices.isEmpty {
                            Button(L10n.t("Снять все", "Clear all", lang: lang)) { store.savedFilters.voices.removeAll() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sky)
                        }
                    }

                    TextField(L10n.t("Найти студию или Оригинал...", "Search studio or Original...", lang: lang), text: $voiceSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(filteredVoices, id: \.voice) { vc in
                                let active = selectedVoices.contains(where: { $0.lowercased() == vc.voice.lowercased() })
                                Button {
                                    if active {
                                        store.savedFilters.voices.removeAll { $0.lowercased() == vc.voice.lowercased() }
                                    } else {
                                        store.savedFilters.voices.append(vc.voice)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(active ? .white : Theme.textMuted)
                                        Text(vc.voice)
                                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? .white : Theme.textSecondary)
                                        Spacer()
                                        Text("\(vc.count)")
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundStyle(Theme.textMuted)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5.5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(active ? Color.white.opacity(0.14) : Color.clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: 150)
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(Theme.bgElevated)
    }

    private func episodeHintBanner(_ ep: MediaEpisode) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.mint)
            Text(L10n.t(
                "Выбрана серия \(ep.code) — нажмите на любую раздачу, чтобы скачать только её.",
                "Episode \(ep.code) selected — click any release to watch or download just this episode.",
                lang: lang
            ))
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .liquidGlassRounded(12, clear: true)
    }

    // MARK: - Release Rows

    private var releaseRows: some View {
        Group {
            if filteredReleases.isEmpty {
                VStack(spacing: 12) {
                    Text(L10n.t("Нет раздач под выбранные фильтры", "No releases match the active filters", lang: lang))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    GlassPill(text: L10n.t("Сбросить фильтры", "Reset filters", lang: lang), isSelected: true) {
                        resetFilters()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                LazyVStack(spacing: 7) {
                    let lastAct = store.lastActivity(for: mediaItem)
                    ForEach(filteredReleases) { release in
                        let isLast = store.isLastUsedRelease(release, for: mediaItem)
                        CompactReleaseRow(
                            release: release,
                            isSeries: isSeries,
                            isExpanded: expandedTracksIDs.contains(release.id),
                            isLastUsed: isLast,
                            lastEpisodeLabel: isLast ? lastAct?.episodeLabel : nil,
                            lang: lang,
                            onInspectFiles: {
                                onInspectRelease(release)
                            },
                            onPlayOnline: {
                                Task {
                                    if isSeries && requestedEpisode == nil {
                                        onInspectRelease(release)
                                    } else {
                                        let title = [mediaItem?.title, requestedEpisode?.code, requestedEpisode?.name]
                                            .compactMap { $0 }
                                            .joined(separator: " · ")
                                        await store.playOnline(
                                            release: release,
                                            mediaItem: mediaItem,
                                            displayTitle: title.isEmpty ? nil : title,
                                            selectionLabel: requestedEpisode?.code ?? L10n.t("Онлайн", "Online", lang: lang),
                                            seasonNumber: requestedEpisode?.seasonNumber,
                                            episodeNumber: requestedEpisode?.episodeNumber
                                        )
                                    }
                                }
                            },
                            onToggleTracks: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    if expandedTracksIDs.contains(release.id) {
                                        expandedTracksIDs.remove(release.id)
                                    } else {
                                        expandedTracksIDs.insert(release.id)
                                    }
                                }
                            },
                            onDownload: {
                                Task { await store.download(release: release, mediaItem: mediaItem) }
                            },
                            onCopyMagnet: {
                                if store.launcher.copyMagnet(release) {
                                    store.showToast(L10n.t("Magnet-ссылка скопирована", "Magnet link copied", lang: lang), icon: "doc.on.doc")
                                }
                            },
                            onOpenTracker: {
                                store.launcher.openTrackerPage(release)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - States

    private var loadingState: some View {
        VStack(spacing: 7) {
            let widths: [CGFloat] = [250, 195, 280, 220, 240, 185]
            ForEach(Array(widths.enumerated()), id: \.offset) { idx, w in
                ReleaseRowSkeleton(isSeries: isSeries, headlineWidth: w, index: idx)
            }
        }
    }

    private func errorState(_ msg: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 18))
                .foregroundStyle(Theme.coral)
            Text(msg)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            GlassPill(text: L10n.t("Повторить", "Retry", lang: lang), isSelected: true, action: onRetry)
        }
        .padding(14)
        .liquidGlassRounded(14, clear: true)
    }

    private var emptyState: some View {
        Text(L10n.t("Раздачи не найдены.", "No releases found.", lang: lang))
            .font(.system(size: 13.5))
            .foregroundStyle(Theme.textSecondary)
            .padding(.vertical, 28)
    }

    private func resetFilters() {
        store.savedFilters.resolutions.removeAll()
        store.savedFilters.hdr = .any
        store.savedFilters.voices.removeAll()
        store.savedFilters.singleVoiceOnly = false
        store.savedFilters.subFilter = .any
        store.savedFilters.trackers.removeAll()
        store.savedFilters.hideZeroSeeders = false
        quickFilterText = ""
    }
}

// MARK: - Clean, Low-Text Release Row (80% less visual noise!)

private struct CompactReleaseRow: View {
    let release: TorrentRelease
    let isSeries: Bool
    let isExpanded: Bool
    let isLastUsed: Bool
    let lastEpisodeLabel: String?
    let lang: AppLanguage
    let onInspectFiles: () -> Void
    let onPlayOnline: () -> Void
    let onToggleTracks: () -> Void
    let onDownload: () -> Void
    let onCopyMagnet: () -> Void
    let onOpenTracker: () -> Void

    @State private var hovered = false

    /// Clean synthesized primary headline instead of dumping 180-char raw RuTracker title
    private var primaryHeadline: String {
        if !release.voices.isEmpty {
            let shown = release.voices.prefix(3).joined(separator: " · ")
            let more = release.voices.count > 3 ? " +\(release.voices.count - 3)" : ""
            return shown + more
        }
        // Fallback: trimmed release title
        return String(release.title.prefix(64))
    }

    private var secondarySpecLine: String {
        var parts: [String] = []
        if let season = release.formattedSeasonLabel(for: lang) {
            if let epStr = release.formattedEpisodesLabel(for: lang) {
                parts.append("\(season) · \(epStr)")
            } else {
                parts.append(season)
            }
        }
        if let rip = release.ripSource { parts.append(rip) }
        if let codec = release.videoCodec { parts.append(codec) }
        if release.hasSubtitles { parts.append("SUB") }
        if let firstTracker = release.trackers.first { parts.append(firstTracker) }
        return parts.joined(separator: "  ·  ")
    }

    private var hasTracksInfo: Bool {
        !release.audioTracks.isEmpty || !release.subtitleTracks.isEmpty || release.videoTrack != nil
    }

    private var isMultiEpisodeRelease: Bool {
        isSeries || !release.seasons.isEmpty || !(release.episodesLabel ?? "").isEmpty
    }

    private var truncatedMenuTitle: String {
        let maxLen = 46
        guard release.title.count > maxLen else { return release.title }
        return String(release.title.prefix(maxLen - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                // Quality badge (clean monochrome)
                VStack(spacing: 1) {
                    Text(release.resolution != .unknown ? release.resolution.label : "SD")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if release.isDolbyVision {
                        Text("DV")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    } else if release.isHDR {
                        Text("HDR")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(width: 50, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(release.resolution == .uhd ? 0.13 : 0.06))
                )

                // Crisp 2-line summary (voices + compact specs)
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 7) {
                        if isLastUsed {
                            Circle()
                                .fill(Theme.mint)
                                .frame(width: 7.5, height: 7.5)
                        }
                        Text(primaryHeadline)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let epLabel = lastEpisodeLabel, !epLabel.isEmpty {
                            Text(epLabel)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.mint)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.mint.opacity(0.14)))
                        }
                    }

                    Text(secondarySpecLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                // Size + Seeders
                VStack(alignment: .trailing, spacing: 2.5) {
                    Text(release.sizeFormatted)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()

                    HStack(spacing: 7) {
                        if let perEp = release.perEpisodeSizeFormatted(for: lang) {
                            Text(perEp)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                        }
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 9, weight: .bold))
                            Text("\(release.seeders)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        .foregroundStyle(release.seeders > 0 ? Theme.mint : Theme.coral)
                    }
                }
                .frame(minWidth: 100, alignment: .trailing)

                // Actions: single button for series, Play + Download for single-file movies, plus clean ellipsis menu
                HStack(spacing: 7) {
                    if isMultiEpisodeRelease {
                        Button(action: onInspectFiles) {
                            Text(L10n.t("Посмотреть серии", "Browse episodes", lang: lang))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .liquidGlassCapsule(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button(action: onPlayOnline) {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10.5))
                                Text(L10n.t("Смотреть", "Watch", lang: lang))
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.black.opacity(0.92))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(release.hasDownloadTarget ? Color.white : Color.white.opacity(0.25)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!release.hasDownloadTarget)
                        .help(L10n.t("Смотреть онлайн в плеере", "Stream online in video player", lang: lang))

                        Button(action: onDownload) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text(L10n.t("Скачать", "Download", lang: lang))
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .liquidGlassCapsule(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(!release.hasDownloadTarget)
                        .help(L10n.t("Отправить раздачу в торрент-клиент", "Send release to torrent client", lang: lang))
                    }

                    Menu {
                        Text(truncatedMenuTitle)
                        Divider()
                        if !isMultiEpisodeRelease {
                            Button { onInspectFiles() } label: {
                                Label(L10n.t("Файлы раздачи", "Inspect files", lang: lang), systemImage: "doc.text")
                            }
                        }
                        if hasTracksInfo {
                            Button {
                                onToggleTracks()
                            } label: {
                                Label(isExpanded
                                      ? L10n.t("Скрыть дорожки", "Hide tracks", lang: lang)
                                      : L10n.t("Дорожки MediaInfo", "MediaInfo tracks", lang: lang), systemImage: "waveform.path")
                            }
                        }
                        Button { onCopyMagnet() } label: {
                            Label(L10n.t("Копировать magnet", "Copy magnet", lang: lang), systemImage: "link")
                        }
                        if release.detailsUrl != nil {
                            Button { onOpenTracker() } label: {
                                Label(L10n.t("Открыть на трекере", "Open on tracker", lang: lang), systemImage: "safari")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 28, height: 28)
                            .liquidGlassCircle(interactive: true, clear: true)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .frame(height: 34)
            .frame(height: 38)
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: onInspectFiles)
            .help(release.title)

            if isExpanded && hasTracksInfo {
                Divider().background(Theme.border)
                VStack(alignment: .leading, spacing: 6) {
                    Text(release.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .padding(.bottom, 2)
                    ForEach(Array(release.audioTracks.enumerated()), id: \.offset) { idx, track in
                        HStack(spacing: 8) {
                            Text(idx == 0 ? L10n.t("АУДИО", "AUDIO", lang: lang) : "")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.textMuted)
                                .frame(width: 60, alignment: .leading)
                            QuietTag(text: (track.language ?? "UND").uppercased(), color: .white)
                            if let ch = track.channelBadge { QuietTag(text: ch) }
                            if let title = track.trackTitle, !title.isEmpty {
                                Text(title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.22))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(hovered ? Theme.surfaceHover : Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(hovered ? Theme.borderStrong : Theme.border, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .onHover { hovered = $0 }
    }
}
