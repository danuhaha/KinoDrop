import SwiftUI

struct TorrentFilesSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let release: TorrentRelease
    let mediaItem: MediaItem?
    var episodesLookup: [Int: [MediaEpisode]] = [:]
    var preselectedSeason: Int? = nil
    var preselectedEpisode: Int? = nil

    @State private var inspected: InspectedTorrent?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var selectedFileSeason: Int? = nil
    @State private var fetchedEpisodes: [Int: [MediaEpisode]] = [:]

    private var fileSeasons: [Int] {
        guard let t = inspected else { return [] }
        return Array(Set(t.files.compactMap(\.seasonNumber))).sorted()
    }

    private var sortedVideoFiles: [TorrentFileEntry] {
        guard let torrent = inspected else { return [] }
        let base = torrent.videoFiles.isEmpty ? torrent.files : torrent.videoFiles
        return base
            .filter { file in
                if let fs = selectedFileSeason, file.seasonNumber != fs { return false }
                return true
            }
            .sorted { a, b in
                let sa = a.seasonNumber ?? Int.max
                let sb = b.seasonNumber ?? Int.max
                if sa != sb { return sa < sb }
                let ea = a.episodeNumber ?? Int.max
                let eb = b.episodeNumber ?? Int.max
                if ea != eb { return ea < eb }
                return a.path.localizedStandardCompare(b.path) == .orderedAscending
            }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !release.voices.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                        Text(release.voices.prefix(4).joined(separator: " · ") + (release.voices.count > 4 ? " +\(release.voices.count - 4)" : ""))
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    Divider().background(Theme.border)
                }

                if isLoading {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(0..<8, id: \.self) { idx in
                                HStack(spacing: 12) {
                                    SkeletonBlock(width: 52, height: 24, cornerRadius: 7)

                                    VStack(alignment: .leading, spacing: 6) {
                                        SkeletonBlock(width: idx % 2 == 0 ? 170 : 135, height: 14, cornerRadius: 5)
                                        SkeletonBlock(width: 68, height: 11, cornerRadius: 4)
                                    }

                                    Spacer(minLength: 8)

                                    SkeletonCapsule(width: 26, height: 26)
                                }
                                .frame(height: 36)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.surface))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                            }
                        }
                        .padding(14)
                    }
                } else if errorMessage != nil {
                    VStack(spacing: 16) {
                        Image(systemName: "play.tv")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textMuted)
                        Text("Список файлов недоступен заранее")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Вы можете сразу запустить раздачу плейлистом в \(store.settings.player.rawValue).")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        GlassPill(text: "Смотреть плейлист", icon: "play.fill", isSelected: true) {
                            Task {
                                await store.playPlaylistOnline(release: release, mediaItem: mediaItem)
                                dismiss()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        if fileSeasons.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    GlassPill(text: "Все (\(fileSeasons.count))", isSelected: selectedFileSeason == nil) {
                                        selectedFileSeason = nil
                                    }
                                    ForEach(fileSeasons, id: \.self) { s in
                                        GlassPill(text: "Сезон \(s)", isSelected: selectedFileSeason == s) {
                                            selectedFileSeason = (selectedFileSeason == s) ? nil : s
                                            Task { await ensureSeasonEpisodesLoaded(s) }
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            }
                            Divider().background(Theme.border)
                        }

                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(sortedVideoFiles) { file in
                                    episodeRow(file)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                sheetStatusOverlay
            }
            .navigationTitle(mediaItem?.title ?? "Серии")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await store.playPlaylistOnline(release: release, mediaItem: mediaItem)
                        }
                    } label: {
                        Label("Плейлист", systemImage: "play.square.stack")
                            .font(.system(size: 13.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.textPrimary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: release.id) {
            await loadFiles()
        }
    }

    @ViewBuilder
    private var sheetStatusOverlay: some View {
        // Show floating status only for playlist (no specific row) or completion/error toasts —
        // individual episode rows show their own inline spinner + status without duplicating it here!
        if let status = store.streamingStatus, store.activeStreamingKey?.hasSuffix("#playlist") == true {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(0.85)
                Text(status)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .liquidGlassCapsule()
            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if store.streamingStatus == nil, let toast = store.toast {
            HStack(spacing: 8) {
                Image(systemName: toast.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(toast.isError ? Theme.coral : Theme.mint)
                Text(toast.text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .liquidGlassCapsule()
            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func episodeRow(_ file: TorrentFileEntry) -> some View {
        let isHighlighted = preselectedEpisode != nil && file.episodeNumber == preselectedEpisode
        let isLastUsed = store.isLastUsedFile(file, in: release, for: mediaItem)
        let rowKey = AppStore.streamingKey(releaseId: release.id, fileIndex: file.index)
        let isThisLoading = (store.activeStreamingKey == rowKey)

        return Button {
            Task {
                await store.playOnline(
                    release: release,
                    mediaItem: mediaItem,
                    fileIndexZeroBased: file.index,
                    preferredFileName: file.fileName,
                    selectionLabel: file.episodeBadge ?? cleanDisplayName(for: file),
                    seasonNumber: file.seasonNumber ?? selectedFileSeason ?? preselectedSeason ?? release.seasons.first,
                    episodeNumber: file.episodeNumber
                )
            }
        } label: {
            HStack(spacing: 12) {
                if let badge = file.episodeBadge {
                    Text(badge)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(isHighlighted || isThisLoading ? 0.22 : 0.10)))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(cleanDisplayName(for: file))
                            .font(.system(size: 14.5, weight: (isHighlighted || isLastUsed || isThisLoading) ? .semibold : .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if isLastUsed {
                            Circle()
                                .fill(Theme.mint)
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text(isThisLoading ? (store.streamingStatus ?? "Загрузка…") : file.sizeFormatted)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(isThisLoading ? Theme.mint : Theme.textMuted)
                        .lineLimit(1)
                        .frame(height: 15, alignment: .leading)
                }

                Spacer(minLength: 8)

                ZStack {
                    if isThisLoading {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.95)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 28, height: 28)
            }
            .frame(height: 36)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isThisLoading ? Color.white.opacity(0.14) : (isHighlighted ? Color.white.opacity(0.11) : Theme.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(isThisLoading ? Theme.mint.opacity(0.55) : (isHighlighted ? Color.white.opacity(0.3) : Theme.border), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                Task {
                    await store.copyStream(
                        release: release,
                        mediaItem: mediaItem,
                        fileIndexZeroBased: file.index,
                        preferredFileName: file.fileName
                    )
                }
            } label: {
                Label("Скопировать ссылку на серию", systemImage: "doc.on.doc")
            }
        }
    }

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
        return (file.fileName as NSString).deletingPathExtension
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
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
            let result = try await TorrentFileInspector.shared.inspect(release: release) {
                try await store.streamer.inspectFiles(release: release, settings: store.settings)
            }
            self.inspected = result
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
            } else if let first = detectedSeasons.first {
                Task { await ensureSeasonEpisodesLoaded(first) }
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
