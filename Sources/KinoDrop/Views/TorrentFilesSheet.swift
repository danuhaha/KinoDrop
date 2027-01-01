import SwiftUI

struct TorrentFilesOverlay: View {
    @EnvironmentObject private var store: AppStore

    let release: TorrentRelease
    let mediaItem: MediaItem?
    var episodesLookup: [Int: [MediaEpisode]] = [:]
    var preselectedSeason: Int? = nil
    var preselectedEpisode: Int? = nil
    let onClose: () -> Void

    @State private var inspected: InspectedTorrent?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var selectedIndices: Set<Int> = []
    @State private var filterKind: TorrentFileKind? = nil
    @State private var selectedFileSeason: Int? = nil
    @State private var fetchedEpisodes: [Int: [MediaEpisode]] = [:]

    /// Seasons detected inside the actual .torrent file tree (crucial for multi-season packs like Seasons 1-6!)
    private var fileSeasons: [Int] {
        guard let t = inspected else { return [] }
        let set = Set(t.files.compactMap(\.seasonNumber))
        return Array(set).sorted()
    }

    private var filteredFiles: [TorrentFileEntry] {
        guard let torrent = inspected else { return [] }
        let kindRank: (TorrentFileKind) -> Int = { kind in
            switch kind {
            case .video: return 0
            case .audio: return 1
            case .subtitle: return 2
            case .other: return 3
            }
        }

        return torrent.files
            .filter { file in
                if let fk = filterKind, file.kind != fk { return false }
                if let fs = selectedFileSeason, file.seasonNumber != fs { return false }
                return true
            }
            .sorted { a, b in
                let ka = kindRank(a.kind)
                let kb = kindRank(b.kind)
                if ka != kb { return ka < kb }

                let sa = a.seasonNumber ?? Int.max
                let sb = b.seasonNumber ?? Int.max
                if sa != sb { return sa < sb }

                let ea = a.episodeNumber ?? Int.max
                let eb = b.episodeNumber ?? Int.max
                if ea != eb { return ea < eb }

                return a.path.localizedStandardCompare(b.path) == .orderedAscending
            }
    }

    private var selectedBytes: Int64 {
        guard let torrent = inspected else { return 0 }
        return torrent.files
            .filter { selectedIndices.contains($0.index) }
            .reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    private var hasMultipleKinds: Bool {
        guard let t = inspected else { return false }
        let kinds = [t.videoFiles.isEmpty, t.audioFiles.isEmpty, t.subtitleFiles.isEmpty].filter { !$0 }.count
        return kinds > 1
    }

    private var selectionLabel: String {
        guard let torrent = inspected else { return "" }
        let chosen = torrent.files.filter { selectedIndices.contains($0.index) }
        if chosen.count == 1, let only = chosen.first {
            return only.episodeBadge ?? cleanDisplayName(for: only)
        }
        let codes = chosen.compactMap(\.episodeBadge)
        if !codes.isEmpty && codes.count <= 3 {
            return codes.joined(separator: ", ")
        }
        return "\(chosen.count) из \(torrent.files.count)"
    }

    private var cleanHeaderTitle: String {
        let base = mediaItem?.title ?? release.title
        var parts = [base]
        if let s = release.seasonLabel {
            if let ep = release.episodesLabel {
                let epStr = ep.lowercased().contains("сер") ? ep : "серии \(ep)"
                parts.append("\(s) (\(epStr))")
            } else {
                parts.append(s)
            }
        }
        if release.resolution != .unknown { parts.append(release.resolution.label) }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        ZStack {
            // Click-outside dimmed backdrop — ALWAYS dismisses cleanly!
            Color.black.opacity(0.50)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onClose() }

            // Floating Dark Liquid Glass Modal Panel
            VStack(spacing: 0) {
                header
                Divider().background(Theme.border)

                if isLoading {
                    loadingView
                } else if let err = errorMessage {
                    errorView(err)
                } else if let torrent = inspected {
                    contentView(torrent)
                }

                Divider().background(Theme.border)
                footer
            }
            .frame(width: 640, height: 560)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black.opacity(0.48))
            )
            .liquidGlassRounded(22, interactive: false, clear: false, tint: Color.black.opacity(0.5))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.70), radius: 44, y: 20)
        }
        .task(id: release.id) {
            await loadFiles()
        }
    }

    // MARK: - Minimal Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(cleanHeaderTitle)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    if !release.voices.isEmpty {
                        Text(release.voices.prefix(4).joined(separator: " · ") + (release.voices.count > 4 ? " +\(release.voices.count - 4)" : ""))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text(release.sizeFormatted)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Закрыть (Esc)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    // MARK: - Clean Episode/File List

    private func contentView(_ torrent: InspectedTorrent) -> some View {
        VStack(spacing: 0) {
            // Season tabs inside picker whenever torrent has multiple seasons (e.g. Seasons 1-6 pack!)
            if fileSeasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        GlassPill(text: "Все (\(fileSeasons.count) сез.)", isSelected: selectedFileSeason == nil) {
                            selectedFileSeason = nil
                        }
                        ForEach(fileSeasons, id: \.self) { s in
                            GlassPill(text: "Сезон \(s)", isSelected: selectedFileSeason == s) {
                                selectedFileSeason = (selectedFileSeason == s) ? nil : s
                                Task { await ensureSeasonEpisodesLoaded(s) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                }
            }

            // Compact bar
            HStack(spacing: 8) {
                if hasMultipleKinds {
                    GlassPill(text: "Все", isSelected: filterKind == nil) { filterKind = nil }
                    if !torrent.videoFiles.isEmpty {
                        GlassPill(text: "Видео", isSelected: filterKind == .video) {
                            filterKind = (filterKind == .video) ? nil : .video
                        }
                    }
                    if !torrent.audioFiles.isEmpty {
                        GlassPill(text: "Озвучки", isSelected: filterKind == .audio) {
                            filterKind = (filterKind == .audio) ? nil : .audio
                        }
                    }
                    if !torrent.subtitleFiles.isEmpty {
                        GlassPill(text: "Субтитры", isSelected: filterKind == .subtitle) {
                            filterKind = (filterKind == .subtitle) ? nil : .subtitle
                        }
                    }
                } else {
                    Text("Показано \(filteredFiles.count) из \(torrent.files.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                }

                Spacer()

                let visibleIndices = Set(filteredFiles.map(\.index))
                let allVisibleSelected = !visibleIndices.isEmpty && visibleIndices.isSubset(of: selectedIndices)
                Button(allVisibleSelected ? "Снять выбор" : "Выбрать показанные") {
                    if allVisibleSelected {
                        selectedIndices.subtract(visibleIndices)
                    } else {
                        selectedIndices.formUnion(visibleIndices)
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            // External voiceover folders (only if present in torrent!)
            if !torrent.externalAudioFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(torrent.externalAudioFolders, id: \.self) { folder in
                            let indices = Set(torrent.audioFiles.filter { $0.folderPath == folder }.map(\.index))
                            let active = !indices.isEmpty && indices.isSubset(of: selectedIndices)
                            GlassPill(text: folder, icon: "waveform", isSelected: active) {
                                if active { selectedIndices.subtract(indices) }
                                else { selectedIndices.formUnion(indices) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }
            }

            Divider().background(Theme.border)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredFiles) { file in
                        let rowKey = AppStore.streamingKey(releaseId: release.id, fileIndex: file.index)
                        let isRowLoading = (store.activeStreamingKey == rowKey)
                        CleanFileRow(
                            file: file,
                            displayTitle: cleanDisplayName(for: file),
                            isChecked: selectedIndices.contains(file.index),
                            isLastUsed: store.isLastUsedFile(file, in: release, for: mediaItem),
                            isLoading: isRowLoading,
                            loadingStatus: isRowLoading ? store.streamingStatus : nil,
                            isAnyLoading: store.activeStreamingKey != nil,
                            onToggle: {
                                if selectedIndices.contains(file.index) {
                                    selectedIndices.remove(file.index)
                                } else {
                                    selectedIndices.insert(file.index)
                                }
                            },
                            onPlayThis: {
                                Task {
                                    let title = [mediaItem?.title, file.episodeBadge, cleanDisplayName(for: file)]
                                        .compactMap { $0 }
                                        .joined(separator: " · ")
                                    await store.playOnline(
                                        release: release,
                                        mediaItem: mediaItem,
                                        fileIndexZeroBased: file.index,
                                        preferredFileName: file.fileName,
                                        displayTitle: title,
                                        selectionLabel: file.episodeBadge ?? cleanDisplayName(for: file),
                                        seasonNumber: file.seasonNumber ?? selectedFileSeason ?? preselectedSeason ?? release.seasons.first,
                                        episodeNumber: file.episodeNumber
                                    )
                                }
                            },
                            onDownloadOnlyThis: {
                                Task {
                                    await downloadIndices([file.index], torrent: torrent, label: file.episodeBadge ?? cleanDisplayName(for: file))
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if let status = store.streamingStatus {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(status)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.mint)
                        .lineLimit(1)
                }
            } else if let toast = store.toast, toast.isError {
                HStack(spacing: 6) {
                    Image(systemName: toast.systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.coral)
                    Text(toast.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.coral)
                        .lineLimit(2)
                }
            } else if let torrent = inspected {
                Text(selectedIndices.isEmpty
                     ? "Нажмите ▶ для просмотра или выберите серии"
                     : "\(selectedIndices.count) из \(torrent.files.count)  ·  \(TorrentParser.formatBytes(selectedBytes))")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(selectedIndices.isEmpty ? Theme.textMuted : Theme.textPrimary)
                    .monospacedDigit()
            } else {
                Text(release.sizeFormatted)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            if let torrent = inspected {
                // Play Online button (streams selected single video or whole M3U playlist in IINA!)
                Button {
                    Task {
                        let chosenVideos = torrent.files.filter { selectedIndices.contains($0.index) && $0.kind == .video }
                        if chosenVideos.count == 1, let only = chosenVideos.first {
                            let title = [mediaItem?.title, only.episodeBadge, cleanDisplayName(for: only)]
                                .compactMap { $0 }
                                .joined(separator: " · ")
                            await store.playOnline(
                                release: release,
                                mediaItem: mediaItem,
                                fileIndexZeroBased: only.index,
                                preferredFileName: only.fileName,
                                displayTitle: title,
                                selectionLabel: only.episodeBadge ?? cleanDisplayName(for: only),
                                seasonNumber: only.seasonNumber ?? selectedFileSeason ?? preselectedSeason ?? release.seasons.first,
                                episodeNumber: only.episodeNumber
                            )
                        } else {
                            await store.playPlaylistOnline(release: release, mediaItem: mediaItem)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                        Text(selectedIndices.count == 1 ? "Смотреть" : "Смотреть плейлист")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color.black.opacity(0.92))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)

                // Download selected to external torrent client
                Button {
                    Task {
                        let label = selectedIndices.count < torrent.files.count ? selectionLabel : nil
                        await downloadIndices(selectedIndices, torrent: torrent, label: label)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                        Text(selectedIndices.count == torrent.files.count ? "Скачать всё" : "Скачать")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(selectedIndices.isEmpty ? Theme.textMuted : .white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .liquidGlassCapsule(interactive: !selectedIndices.isEmpty, clear: true)
                }
                .buttonStyle(.plain)
                .disabled(selectedIndices.isEmpty)
            } else {
                Button {
                    Task {
                        await store.playPlaylistOnline(release: release, mediaItem: mediaItem)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.system(size: 11))
                        Text("Смотреть онлайн")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color.black.opacity(0.92))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        await store.download(release: release, mediaItem: mediaItem)
                        onClose()
                    }
                } label: {
                    Text("Скачать в клиенте")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.regular)
            Text("Загружаем список серий...")
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ msg: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.questionmark")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.textMuted)
            Text("Список файлов недоступен заранее")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Text("Нажмите «Открыть в клиенте» — выбрать нужные серии можно прямо в окне торрент-клиента.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - Helpers

    private func cleanDisplayName(for file: TorrentFileEntry) -> String {
        if file.kind == .video, let epNum = file.episodeNumber {
            let sNum = file.seasonNumber ?? selectedFileSeason ?? preselectedSeason ?? release.seasons.first
            if let s = sNum {
                let list = episodesLookup[s] ?? fetchedEpisodes[s]
                if let match = list?.first(where: { $0.episodeNumber == epNum }) {
                    return match.name
                }
            }
            return "Серия \(epNum)"
        }
        let noExt = (file.fileName as NSString).deletingPathExtension
        let cleaned = noExt
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? file.fileName : cleaned
    }

    private func ensureSeasonEpisodesLoaded(_ season: Int) async {
        guard let item = mediaItem, item.kind == .tv else { return }
        if episodesLookup[season] != nil || fetchedEpisodes[season] != nil { return }
        if let eps = try? await store.tmdb.fetchSeasonEpisodes(tvId: item.id, seasonNumber: season, settings: store.settings) {
            fetchedEpisodes[season] = eps
        }
    }

    private func loadFiles() async {
        isLoading = true
        errorMessage = nil
        do {
            let result = try await TorrentFileInspector.shared.inspect(release: release)
            self.inspected = result

            // Auto-load TMDB episode names for the primary season(s) inside this torrent
            let detectedSeasons = Array(Set(result.files.compactMap(\.seasonNumber))).sorted()
            let lastActSeason = store.isLastUsedRelease(release, for: mediaItem)
                ? store.lastActivity(for: mediaItem)?.seasonNumber
                : nil
            if let pre = preselectedSeason, pre > 0, detectedSeasons.contains(pre) {
                selectedFileSeason = pre
                Task { await ensureSeasonEpisodesLoaded(pre) }
            } else if let lastS = lastActSeason, detectedSeasons.contains(lastS) {
                selectedFileSeason = lastS
                Task { await ensureSeasonEpisodesLoaded(lastS) }
            } else if detectedSeasons.count == 1, let onlySeason = detectedSeasons.first {
                Task { await ensureSeasonEpisodesLoaded(onlySeason) }
            } else if let first = detectedSeasons.first {
                Task { await ensureSeasonEpisodesLoaded(first) }
            }

            if let ep = preselectedEpisode {
                let matching = result.files.filter { file in
                    file.kind == .video && file.episodeNumber == ep && (preselectedSeason == nil || file.seasonNumber == nil || file.seasonNumber == preselectedSeason)
                }
                selectedIndices = matching.isEmpty ? [] : Set(matching.map(\.index))
            } else if result.videoFiles.count == 1 {
                selectedIndices = Set(result.videoFiles.map(\.index))
            } else {
                selectedIndices = []
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func downloadIndices(_ indices: Set<Int>, torrent: InspectedTorrent, label: String?) async {
        let chosenEntries = torrent.files.filter { indices.contains($0.index) }
        await store.downloadSelectedFiles(
            release: release,
            mediaItem: mediaItem,
            selectedEntries: chosenEntries,
            totalFilesInTorrent: torrent.files.count,
            selectionLabel: label
        )
        onClose()
    }
}

private struct CleanFileRow: View {
    let file: TorrentFileEntry
    let displayTitle: String
    let isChecked: Bool
    let isLastUsed: Bool
    let isLoading: Bool
    let loadingStatus: String?
    let isAnyLoading: Bool
    let onToggle: () -> Void
    let onPlayThis: () -> Void
    let onDownloadOnlyThis: () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(isChecked ? Color.white : Theme.textMuted)

            if let badge = file.episodeBadge {
                Text(badge)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(isLoading ? 0.22 : 0.10)))
            } else {
                Image(systemName: file.kind.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textMuted)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    if isLastUsed {
                        Circle()
                            .fill(Theme.mint)
                            .frame(width: 7, height: 7)
                    }
                    Text(displayTitle)
                        .font(.system(size: 13.5, weight: (isChecked || isLastUsed || isLoading) ? .medium : .regular))
                        .foregroundStyle((isChecked || isLastUsed || isLoading) ? .white : Theme.textPrimary.opacity(0.85))
                        .lineLimit(1)
                }

                if let status = loadingStatus {
                    Text(status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.mint)
                        .lineLimit(1)
                } else if !file.folderPath.isEmpty {
                    Text(file.folderPath)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(file.sizeFormatted)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .frame(width: 20, height: 20)
            } else if hovered {
                HStack(spacing: 8) {
                    if file.kind == .video {
                        Button(action: onPlayThis) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(isAnyLoading ? Color.white.opacity(0.35) : .white)
                        }
                        .buttonStyle(.plain)
                        .disabled(isAnyLoading)
                        .help("Смотреть онлайн в плеере")
                    }

                    Button(action: onDownloadOnlyThis) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Скачать только этот файл")
                }
                .transition(.opacity)
            }
        }
        .frame(minHeight: 22)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isLoading ? Theme.mint.opacity(0.12) : (isChecked ? Color.white.opacity(0.08) : (hovered ? Color.white.opacity(0.045) : Color.clear)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isLoading ? Theme.mint.opacity(0.45) : Color.clear, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { hovered = $0 }
    }
}
