import SwiftUI

enum HistoryFilter: String, CaseIterable {
    case all = "Все"
    case unwatched = "Непросмотренные"
    case watched = "Просмотренные"
}

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore
    let onSelectMedia: (MediaItem) -> Void

    @State private var filter: HistoryFilter = .all
    @State private var showClearConfirm = false

    private var entries: [HistoryEntry] {
        store.history.filter { entry in
            switch filter {
            case .all: return true
            case .unwatched: return !entry.watched
            case .watched: return entry.watched
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("История")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Скачанные фильмы и сериалы с отметками просмотра.")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Spacer()

                    if !store.history.isEmpty {
                        GlassPill(text: "Очистить") {
                            showClearConfirm = true
                        }
                    }
                }

                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(HistoryFilter.allCases, id: \.self) { f in
                            GlassPill(text: f.rawValue, isSelected: filter == f) {
                                filter = f
                            }
                        }
                    }
                }

                if entries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textMuted)
                        Text(store.history.isEmpty ? "История пуста" : "Нет записей в этом фильтре")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Все раздачи, отправленные в торрент-клиент, появятся здесь.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 90)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(entries) { entry in
                            historyRow(entry)
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 82)
            .padding(.bottom, 48)
        }
        .background(Theme.bg)
        .confirmationDialog("Очистить всю историю скачиваний?", isPresented: $showClearConfirm) {
            Button("Очистить", role: .destructive) { store.clearHistory() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 16) {
            Button {
                if let item = entry.mediaItem { onSelectMedia(item) }
            } label: {
                CachedAsyncImage(
                    url: TMDBService.imageURL(path: entry.mediaItem?.posterPath, size: "w185", settings: store.settings),
                    contentMode: .fill,
                    placeholderIcon: entry.mediaItem?.kind.systemImage ?? "film"
                )
                .frame(width: 52, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(entry.mediaItem == nil)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if let item = entry.mediaItem {
                        Button { onSelectMedia(item) } label: {
                            Text(item.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                    if entry.watched {
                        QuietTag(text: "Просмотрено", color: Theme.mint, icon: "checkmark.circle.fill")
                    }
                }

                Text(entry.releaseTitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if entry.resolutionLabel != "—" {
                        Text(entry.resolutionLabel)
                    }
                    if let s = entry.seasonLabel {
                        Text("· \(s)")
                    }
                    if !entry.voices.isEmpty {
                        Text("· \(entry.voices.prefix(3).joined(separator: ", "))")
                    }
                    Text("· \(entry.sizeFormatted)")
                    Text("· \(Theme.relativeDateFormatter.localizedString(for: entry.downloadedAt, relativeTo: Date()))")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    store.toggleHistoryWatched(entryId: entry.id)
                } label: {
                    Image(systemName: entry.watched ? "eye.fill" : "eye")
                        .font(.system(size: 13))
                        .foregroundStyle(entry.watched ? Theme.mint : Theme.textSecondary)
                        .frame(width: 34, height: 34)
                        .liquidGlassCircle(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
                .help(entry.watched ? "Снять отметку просмотра" : "Отметить просмотренным")

                if let magnet = entry.magnetUri, !magnet.isEmpty {
                    Button {
                        Task {
                            do {
                                try await store.launcher.launchMagnet(magnet, settings: store.settings)
                                store.showToast("Отправлено в торрент-клиент", icon: "arrow.down.circle.fill")
                            } catch {
                                store.showToast(error.localizedDescription, icon: "exclamationmark.triangle", isError: true)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .liquidGlassCircle(interactive: true, clear: true)
                    }
                    .buttonStyle(.plain)
                    .help("Отправить в торрент-клиент снова")
                }

                Button {
                    store.removeHistoryEntry(entryId: entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textMuted)
                        .frame(width: 34, height: 34)
                        .liquidGlassCircle(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
                .help("Удалить")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }
}
