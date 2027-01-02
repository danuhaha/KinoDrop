import SwiftUI

struct BookmarksView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    let onSelectMedia: (MediaItem) -> Void

    private var isCompact: Bool { sizeClass == .compact }

    private var gridColumns: [GridItem] {
        isCompact
            ? [GridItem(.adaptive(minimum: 112, maximum: 165), spacing: 14)]
            : [GridItem(.adaptive(minimum: 162, maximum: 205), spacing: 20)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Закладки")
                    .font(.system(size: isCompact ? 28 : 30, weight: .bold))
                    .foregroundStyle(.white)

                if store.bookmarks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textMuted)
                        Text("Закладок пока нет")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 90)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: isCompact ? 18 : 24) {
                        ForEach(store.bookmarks) { bm in
                            PosterCardView(item: bm.item) { onSelectMedia(bm.item) }
                        }
                    }
                }
            }
            .padding(.horizontal, isCompact ? 16 : 32)
            .padding(.top, isCompact ? 20 : 76)
            .padding(.bottom, isCompact ? 32 : 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
    }
}
