import SwiftUI

struct TorrentPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass

    let mediaItem: MediaItem?
    let isSeries: Bool
    let releases: [TorrentRelease]
    let isLoading: Bool
    let errorMessage: String?
    @Binding var selectedSeason: Int?
    var requestedEpisode: MediaEpisode? = nil
    let onInspectRelease: (TorrentRelease) -> Void
    let onRetry: () -> Void

    // Local sheet/search UI state; actual filters persist in store.savedFilters!
    @State private var showFiltersSheet = false
    @State private var quickFilterText: String = ""
    @State private var voiceSearchQuery: String = ""

    private var isCompact: Bool { sizeClass == .compact }

    private var selectedResolutions: Set<VideoResolution> { Set(store.savedFilters.resolutions) }
    private var selectedHDR: HDRType { store.savedFilters.hdr }
    private var selectedVoices: Set<String> { Set(store.savedFilters.voices) }
    private var singleVoiceOnly: Bool { store.savedFilters.singleVoiceOnly }
    private var selectedSubFilter: SubtitleFilter { store.savedFilters.subFilter }
    private var selectedTrackers: Set<String> { Set(store.savedFilters.trackers) }
    private var hideZeroSeeders: Bool { store.savedFilters.hideZeroSeeders }
    private var sortOption: TorrentSortOption { store.savedFilters.sortOption }

    private var availableSeasons: [Int] {
        var set = Set<Int>()
        for r in releases { for s in r.seasons { set.insert(s) } }
        return Array(set).sorted()
    }

    private var hasMultiSeasonPacks: Bool { releases.contains { $0.seasons.count > 1 } }

    private var availableResolutions: [VideoResolution] {
        let present = Set(releases.map(\.resolution)).union(selectedResolutions)
        return [.uhd, .qhd, .fhd, .hd, .sd].filter { present.contains($0) }
    }

    private var voiceCounts: [(voice: String, count: Int)] {
        var map: [String: (display: String, count: Int)] = [:]
        for r in releases {
            for v in r.voices {
                let key = v.lowercased()
                if let ex = map[key] { map[key] = (ex.display, ex.count + 1) }
                else { map[key] = (v, 1) }
            }
        }
        for saved in store.savedFilters.voices {
            let key = saved.lowercased()
            if map[key] == nil { map[key] = (saved, 0) }
        }
        return map.values.sorted { a, b in
            let aSel = selectedVoices.contains(where: { $0.lowercased() == a.display.lowercased() })
            let bSel = selectedVoices.contains(where: { $0.lowercased() == b.display.lowercased() })
            if aSel != bSel { return aSel }
            if a.count != b.count { return a.count > b.count }
            return a.display.localizedCaseInsensitiveCompare(b.display) == .orderedAscending
        }.map { ($0.display, $0.count) }
    }

    private var availableTrackers: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in releases { for t in r.trackers { counts[t, default: 0] += 1 } }
        for saved in store.savedFilters.trackers where counts[saved] == nil {
            counts[saved] = 0
        }
        return counts.sorted { a, b in
            let aSel = selectedTrackers.contains(a.key)
            let bSel = selectedTrackers.contains(b.key)
            if aSel != bSel { return aSel }
            if a.value != b.value { return a.value > b.value }
            return a.key.localizedCaseInsensitiveCompare(b.key) == .orderedAscending
        }.map { ($0.key, $0.value) }
    }

    private var activeFiltersCount: Int {
        var n = selectedResolutions.count + selectedVoices.count + selectedTrackers.count
        if selectedHDR != .any { n += 1 }
        if singleVoiceOnly { n += 1 }
        if selectedSubFilter != .any { n += 1 }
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
                if season == -1 { if r.seasons.count <= 1 { return false } }
                else if !r.seasons.contains(season) { return false }
            }

            if !selectedResolutions.isEmpty && !selectedResolutions.contains(r.resolution) { return false }

            switch selectedHDR {
            case .any: break
            case .hdr: if !r.isHDR { return false }
            case .dolbyVision: if !r.isDolbyVision { return false }
            case .sdr: if r.isHDR || r.isDolbyVision { return false }
            }

            if !selectedVoices.isEmpty {
                let targets = selectedVoices.map { $0.lowercased() }
                let ok = targets.contains { target in
                    r.voices.contains { $0.lowercased() == target } ||
                    r.audioTracks.contains { ($0.trackTitle ?? "").lowercased().contains(target) }
                }
                if !ok { return false }
            }

            switch selectedSubFilter {
            case .any: break
            case .withSubs: if !r.hasSubtitles { return false }
            case .russian: if !r.hasSubtitles || !r.subtitleLanguages.contains("RUS") { return false }
            case .english: if !r.hasSubtitles || !r.subtitleLanguages.contains("ENG") { return false }
            }

            if !selectedTrackers.isEmpty && !r.trackers.contains(where: { selectedTrackers.contains($0) }) { return false }

            if !needle.isEmpty {
                let hay = "\(r.title) \(r.voices.joined(separator: " ")) \(r.trackerDisplay) \(r.ripSource ?? "") \(r.videoCodec ?? "")".lowercased()
                if !hay.contains(needle) { return false }
            }

            return true
        }

        return filtered.sorted { a, b in
            switch sortOption {
            case .recommended: return a.smartScore > b.smartScore
            case .seeders: return a.seeders != b.seeders ? a.seeders > b.seeders : a.resolution > b.resolution
            case .sizeAsc: return a.sizeBytes != b.sizeBytes ? a.sizeBytes < b.sizeBytes : a.seeders > b.seeders
            case .sizeDesc: return a.sizeBytes != b.sizeBytes ? a.sizeBytes > b.sizeBytes : a.seeders > b.seeders
            case .quality: return a.resolution != b.resolution ? a.resolution > b.resolution : a.seeders > b.seeders
            case .date: return (a.publishDate ?? .distantPast) > (b.publishDate ?? .distantPast)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header row: Title + Filters button + Sort menu
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Раздачи")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    if !isLoading && !releases.isEmpty {
                        Text("\(filteredReleases.count)")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textMuted)
                    }
                }

                Spacer()

                if isLoading {
                    HStack(spacing: 8) {
                        SkeletonCapsule(width: 88, height: 32)
                        SkeletonCapsule(width: isCompact ? 38 : 112, height: 32)
                    }
                } else if !releases.isEmpty {
                    Button {
                        showFiltersSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .medium))
                            Text(activeFiltersCount > 0 ? "Фильтры · \(activeFiltersCount)" : "Фильтры")
                                .font(.system(size: 12.5, weight: activeFiltersCount > 0 ? .semibold : .medium))
                        }
                        .foregroundStyle(activeFiltersCount > 0 ? Color.black.opacity(0.92) : Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background { if activeFiltersCount > 0 { Capsule().fill(Color.white) } }
                        .liquidGlassCapsule(interactive: true, clear: activeFiltersCount == 0)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(TorrentSortOption.allCases, id: \.self) { opt in
                            Button {
                                store.savedFilters.sortOption = opt
                            } label: {
                                if sortOption == opt {
                                    Label(opt.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(opt.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .medium))
                            if !isCompact {
                                Text(sortOption.rawValue)
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(interactive: true, clear: true)
                    }
                }
            }
            .frame(minHeight: 34)

            // Compact Season Pills for TV Series (skeletonized while loading -> zero vertical jump!)
            if isSeries && isLoading {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        SkeletonCapsule(width: 52, height: 32)
                        SkeletonCapsule(width: 64, height: 32)
                        SkeletonCapsule(width: 64, height: 32)
                        SkeletonCapsule(width: 82, height: 32)
                    }
                    .padding(.vertical, 2)
                }
            } else if isSeries && !availableSeasons.isEmpty && !isLoading {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        GlassPill(text: "Все", isSelected: selectedSeason == nil) { selectedSeason = nil }
                        ForEach(availableSeasons, id: \.self) { season in
                            GlassPill(text: "\(season) сез.", isSelected: selectedSeason == season) {
                                selectedSeason = (selectedSeason == season) ? nil : season
                            }
                        }
                        if hasMultiSeasonPacks {
                            GlassPill(text: "Сборники", isSelected: selectedSeason == -1) {
                                selectedSeason = (selectedSeason == -1) ? nil : -1
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if isLoading {
                VStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { idx in
                        torrentRowSkeleton(index: idx)
                    }
                }
            } else if let err = errorMessage {
                HStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(Theme.coral)
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    GlassPill(text: "Повторить", isSelected: true, action: onRetry)
                }
                .padding(14)
                .liquidGlassRounded(14, clear: true)
            } else if releases.isEmpty {
                Text("Раздачи не найдены.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 22)
            } else if filteredReleases.isEmpty {
                VStack(spacing: 12) {
                    Text("Нет раздач под выбранные фильтры")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    GlassPill(text: "Сбросить фильтры", isSelected: true) { resetFilters() }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                if let ep = requestedEpisode {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.mint)
                        Text("Серия \(ep.code) — нажмите на раздачу, чтобы включить её.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .liquidGlassRounded(12, clear: true)
                }

                LazyVStack(spacing: 8) {
                    let lastAct = store.lastActivity(for: mediaItem)
                    ForEach(filteredReleases) { release in
                        let isLast = store.isLastUsedRelease(release, for: mediaItem)
                        StreamingReleaseRow(
                            release: release,
                            isSeries: isSeries,
                            isCompact: isCompact,
                            isLastUsed: isLast,
                            lastEpisodeLabel: isLast ? lastAct?.episodeLabel : nil,
                            isLoading: store.activeStreamingKey == AppStore.streamingKey(releaseId: release.id, fileIndex: nil),
                            isAnyLoading: store.activeStreamingKey != nil,
                            onPlay: {
                                if isSeries && requestedEpisode == nil {
                                    onInspectRelease(release)
                                } else {
                                    Task {
                                        await store.playOnline(
                                            release: release,
                                            mediaItem: mediaItem,
                                            selectionLabel: requestedEpisode?.code ?? "Онлайн",
                                            seasonNumber: requestedEpisode?.seasonNumber,
                                            episodeNumber: requestedEpisode?.episodeNumber
                                        )
                                    }
                                }
                            },
                            onInspectFiles: { onInspectRelease(release) },
                            onCopyLink: {
                                Task { await store.copyStream(release: release, mediaItem: mediaItem) }
                            }
                        )
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isLoading)
        .sheet(isPresented: $showFiltersSheet) {
            filtersSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private func torrentRowSkeleton(index: Int) -> some View {
        if isCompact {
            // Matches 2-tier iPhone StreamingReleaseRow height cleanly!
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    SkeletonBlock(width: 46, height: 36, cornerRadius: 9)
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonBlock(width: index % 2 == 0 ? 210 : 175, height: 14, cornerRadius: 5)
                        SkeletonBlock(width: index % 2 == 0 ? 130 : 160, height: 12, cornerRadius: 4)
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    SkeletonBlock(width: 145, height: 12, cornerRadius: 4)
                    Spacer()
                    SkeletonCapsule(width: isSeries ? 70 : 88, height: 28)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
        } else {
            let headlineW: CGFloat = index % 3 == 0 ? 260 : (index % 3 == 1 ? 210 : 290)
            let specsW: CGFloat = index % 2 == 0 ? 220 : 185

            HStack(alignment: .center, spacing: 16) {
                SkeletonBlock(width: 50, height: 38, cornerRadius: 9)

                VStack(alignment: .leading, spacing: 6) {
                    SkeletonBlock(width: headlineW, height: 15, cornerRadius: 5)
                    SkeletonBlock(width: specsW, height: 12, cornerRadius: 4)
                }

                Spacer(minLength: 6)

                SkeletonCapsule(
                    width: isSeries ? 132 : 102,
                    height: 34
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
        }
    }

    // MARK: - Multi-Select Filters Sheet

    private var filtersSheet: some View {
        let filteredVoices = voiceSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty
            ? voiceCounts
            : voiceCounts.filter { $0.voice.localizedCaseInsensitiveContains(voiceSearchQuery) }

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Quick text filter
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.textMuted)
                        TextField("Фильтр по названию (HEVC, IMAX...)", text: $quickFilterText)
                            .font(.system(size: 14))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))

                    // Quality (multi-select)
                    if !availableResolutions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Качество (можно несколько)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textMuted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    GlassPill(text: "Любое", isSelected: selectedResolutions.isEmpty) { store.savedFilters.resolutions.removeAll() }
                                    ForEach(availableResolutions, id: \.self) { res in
                                        let active = selectedResolutions.contains(res)
                                        GlassPill(text: res.label, isSelected: active) {
                                            if active { store.savedFilters.resolutions.removeAll { $0 == res } }
                                            else { store.savedFilters.resolutions.append(res) }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Switches (crisp iOS blue tint so white knob is clearly visible!)
                    VStack(spacing: 10) {
                        Toggle("Только 1 озвучка (компактнее)", isOn: $store.savedFilters.singleVoiceOnly)
                        Toggle("Скрыть без сидов", isOn: $store.savedFilters.hideZeroSeeders)
                    }
                    .font(.system(size: 14))
                    .tint(Theme.toggleBlue)

                    // HDR (clean pill row matching Quality & Trackers)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("HDR")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(HDRType.allCases, id: \.self) { opt in
                                    GlassPill(text: opt.rawValue, isSelected: store.savedFilters.hdr == opt) {
                                        store.savedFilters.hdr = opt
                                    }
                                }
                            }
                        }
                    }

                    // Subtitles (clean pill row)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Субтитры")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(SubtitleFilter.allCases, id: \.self) { opt in
                                    GlassPill(text: opt.rawValue, isSelected: store.savedFilters.subFilter == opt) {
                                        store.savedFilters.subFilter = opt
                                    }
                                }
                            }
                        }
                    }

                    // Trackers (multi-select)
                    if !availableTrackers.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Трекеры (можно несколько)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textMuted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    ForEach(availableTrackers, id: \.name) { item in
                                        let active = selectedTrackers.contains(item.name)
                                        GlassPill(text: item.name, isSelected: active, badge: item.count) {
                                            if active { store.savedFilters.trackers.removeAll { $0 == item.name } }
                                            else { store.savedFilters.trackers.append(item.name) }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Voices (multi-select)
                    if !voiceCounts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(selectedVoices.isEmpty ? "Озвучка (можно несколько)" : "Озвучка · выбрано \(selectedVoices.count)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textMuted)
                                Spacer()
                                if !selectedVoices.isEmpty {
                                    Button("Снять") { store.savedFilters.voices.removeAll() }
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sky)
                                }
                            }

                            TextField("Найти студию или Оригинал...", text: $voiceSearchQuery)
                                .font(.system(size: 13.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07)))

                            VStack(spacing: 4) {
                                ForEach(filteredVoices, id: \.voice) { vc in
                                    let active = selectedVoices.contains(where: { $0.lowercased() == vc.voice.lowercased() })
                                    Button {
                                        if active {
                                            store.savedFilters.voices.removeAll { $0.lowercased() == vc.voice.lowercased() }
                                        } else {
                                            store.savedFilters.voices.append(vc.voice)
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(active ? .white : Theme.textMuted)
                                            Text(vc.voice)
                                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                                .foregroundStyle(active ? .white : Theme.textSecondary)
                                            Spacer()
                                            Text("\(vc.count)")
                                                .font(.system(size: 12, design: .rounded))
                                                .foregroundStyle(Theme.textMuted)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 9).fill(active ? Color.white.opacity(0.12) : Color.clear))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Фильтры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if activeFiltersCount > 0 {
                        Button("Сбросить") { resetFilters() }
                            .foregroundStyle(Theme.coral)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { showFiltersSheet = false }
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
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

// MARK: - Streaming Release Row

private struct StreamingReleaseRow: View {
    let release: TorrentRelease
    let isSeries: Bool
    let isCompact: Bool
    let isLastUsed: Bool
    let lastEpisodeLabel: String?
    let isLoading: Bool
    let isAnyLoading: Bool
    let onPlay: () -> Void
    let onInspectFiles: () -> Void
    let onCopyLink: () -> Void

    private var primaryHeadline: String {
        if !release.voices.isEmpty {
            let shown = release.voices.prefix(3).joined(separator: " · ")
            let more = release.voices.count > 3 ? " +\(release.voices.count - 3)" : ""
            return shown + more
        }
        return String(release.title.prefix(58))
    }

    /// Strict 1-line compact headline for narrow iPhone cards — automatically shows fewer voices + "+N" so it never wraps!
    private var compactHeadline: String {
        if !release.voices.isEmpty {
            let first = release.voices[0]
            if release.voices.count == 1 { return first }
            let pair = "\(first) · \(release.voices[1])"
            if pair.count <= 24 {
                let more = release.voices.count > 2 ? " +\(release.voices.count - 2)" : ""
                return pair + more
            }
            return "\(first) +\(release.voices.count - 1)"
        }
        return release.title
    }

    private var secondarySpecLine: String {
        var parts: [String] = []
        if let season = release.seasonLabel {
            if let ep = release.episodesLabel {
                let epStr = ep.lowercased().contains("сер") ? ep : "серии \(ep)"
                parts.append("\(season) · \(epStr)")
            } else {
                parts.append(season)
            }
        }
        if let rip = release.ripSource { parts.append(rip) }
        if let codec = release.videoCodec { parts.append(codec) }
        if release.hasSubtitles { parts.append("SUB") }
        return parts.joined(separator: " · ")
    }

    private var isMultiEpisodeRelease: Bool {
        isSeries || !release.seasons.isEmpty || !(release.episodesLabel ?? "").isEmpty
    }

    var body: some View {
        Group {
            if isCompact {
                compactIPhoneCard
            } else {
                regularIPadRow
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
        .contentShape(Rectangle())
        .onTapGesture {
            if isMultiEpisodeRelease { onInspectFiles() } else { onPlay() }
        }
        .contextMenu {
            Button { onInspectFiles() } label: { Label("Открыть список файлов", systemImage: "list.bullet") }
            Button { onCopyLink() } label: { Label("Скопировать ссылку на поток", systemImage: "doc.on.doc") }
        }
    }

    // MARK: - iPhone 2-Tier Full-Width Card (Zero 5-Letter Truncation!)

    private var compactIPhoneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Tier 1: Quality badge + Strictly 1-line voices headline + 1-line specs
            HStack(alignment: .center, spacing: 11) {
                qualityBadge(width: 46, height: 36, fontSize: 11.5)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(compactHeadline)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if isLastUsed {
                            Circle()
                                .fill(Theme.mint)
                                .frame(width: 7, height: 7)
                                .fixedSize()
                        }
                    }

                    if !secondarySpecLine.isEmpty {
                        Text(secondarySpecLine)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }

            // Tier 2: Full-width Size + Seeders + Last Episode Pill | Crisp Action Button
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    if let epLabel = lastEpisodeLabel, !epLabel.isEmpty {
                        Text(epLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.mint)
                            .fixedSize()
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Theme.mint.opacity(0.14)))
                    }

                    Text(release.sizeFormatted)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary.opacity(0.85))
                        .fixedSize()

                    HStack(spacing: 2.5) {
                        Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold))
                        Text("\(release.seeders)")
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(release.seeders > 0 ? Theme.mint : Theme.coral)
                    .fixedSize()
                }

                Spacer(minLength: 6)

                if isMultiEpisodeRelease {
                    Button(action: onInspectFiles) {
                        HStack(spacing: 4) {
                            Text("Серии")
                                .font(.system(size: 12.5, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(interactive: true, clear: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onPlay) {
                        HStack(spacing: 5) {
                            if isLoading {
                                ProgressView()
                                    .tint(Color.black.opacity(0.9))
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10.5))
                            }
                            Text(isLoading ? "Запуск…" : "Смотреть")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.black.opacity(0.92))
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(release.hasDownloadTarget ? Color.white : Color.white.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!release.hasDownloadTarget || isAnyLoading)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
    }

    // MARK: - iPad Single-Row Layout

    private var regularIPadRow: some View {
        HStack(alignment: .center, spacing: 16) {
            qualityBadge(width: 50, height: 38, fontSize: 12.5)

            // Voices + Specs
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 6) {
                    Text(primaryHeadline)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if isLastUsed {
                        Circle()
                            .fill(Theme.mint)
                            .frame(width: 7, height: 7)
                    }
                    if let epLabel = lastEpisodeLabel, !epLabel.isEmpty {
                        Text(epLabel)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.mint)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.mint.opacity(0.14)))
                    }
                }

                HStack(spacing: 6) {
                    Text(secondarySpecLine)
                        .lineLimit(1)
                    Text("·")
                    Text(release.sizeFormatted)
                        .fontWeight(.medium)
                        .fixedSize()
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.up").font(.system(size: 8.5, weight: .bold))
                        Text("\(release.seeders)")
                    }
                    .foregroundStyle(release.seeders > 0 ? Theme.mint : Theme.coral)
                    .fixedSize()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMuted)
            }

            Spacer(minLength: 6)

            if isMultiEpisodeRelease {
                Button(action: onInspectFiles) {
                    Text("Посмотреть серии")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onPlay) {
                    HStack(spacing: 5) {
                        if isLoading {
                            ProgressView()
                                .tint(Color.black.opacity(0.9))
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11))
                        }
                        Text(isLoading ? "Запуск…" : "Смотреть")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color.black.opacity(0.92))
                    .fixedSize()
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(release.hasDownloadTarget ? Color.white : Color.white.opacity(0.25)))
                }
                .buttonStyle(.plain)
                .disabled(!release.hasDownloadTarget || isAnyLoading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func qualityBadge(width: CGFloat, height: CGFloat, fontSize: CGFloat) -> some View {
        VStack(spacing: 1) {
            Text(release.resolution != .unknown ? release.resolution.label : "SD")
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            if release.isDolbyVision {
                Text("DV").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
            } else if release.isHDR {
                Text("HDR").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(release.resolution == .uhd ? 0.14 : 0.07)))
    }
}
