import SwiftUI

struct BookmarksView: View {
    @EnvironmentObject private var store: AppStore
    let onSelectMedia: (MediaItem) -> Void

    private let gridColumns = [
        GridItem(.adaptive(minimum: 168, maximum: 205), spacing: 22)
    ]

    var body: some View {
        let lang = store.settings.language
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(L10n.t("Закладки", "Bookmarks", lang: lang))
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)

                if store.bookmarks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textMuted)
                        Text(L10n.t("Закладок пока нет", "No bookmarks yet", lang: lang))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(L10n.t("Нажмите на значок закладки на карточке любого фильма или сериала.", "Click the bookmark button on any movie or series card.", lang: lang))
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
