import SwiftUI

struct BookmarksView: View {
    @EnvironmentObject private var store: AppStore
    let onSelectMedia: (MediaItem) -> Void

    private let gridColumns = [
        GridItem(.adaptive(minimum: 168, maximum: 205), spacing: 22)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Закладки")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)

                if store.bookmarks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textMuted)
                        Text("Закладок пока нет")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Нажмите на значок закладки на карточке любого фильма или сериала.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 90)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 26) {
                        ForEach(store.bookmarks) { bm in
                            PosterCardView(item: bm.item) {
                                onSelectMedia(bm.item)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 82)
            .padding(.bottom, 48)
        }
        .background(Theme.bg)
    }
}
