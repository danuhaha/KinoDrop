import SwiftUI

struct PosterCardView: View {
    @EnvironmentObject private var store: AppStore
    let item: MediaItem
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 9) {
                // Guaranteed strict 2:3 geometry regardless of source image natural aspect ratio!
                // Putting `.fill` inside `.overlay` prevents SwiftUI from expanding layout bounds before `.clipped()`.
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        CachedAsyncImage(
                            url: TMDBService.imageURL(path: item.posterPath, size: "w342", settings: store.settings),
                            contentMode: .fill,
                            placeholderIcon: item.kind.systemImage
                        )
                    }
                    .overlay(alignment: .bottom) {
                        LinearGradient(
                            colors: [Color.clear, Color.black.opacity(0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 68)
                    }
                    .overlay(alignment: .bottom) {
                        HStack(alignment: .center, spacing: 6) {
                            if item.voteAverage > 0 {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Theme.ratingColor(item.voteAverage))
                                    Text(item.ratingFormatted)
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .liquidGlassCapsule(clear: true)
                            }

                            Spacer(minLength: 4)

                            if isHovered || store.isBookmarked(item) {
                                Button {
                                    store.toggleBookmark(item)
                                } label: {
                                    Image(systemName: store.isBookmarked(item) ? "bookmark.fill" : "bookmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 28)
                                        .liquidGlassCircle(interactive: true, clear: true)
                                }
                                .buttonStyle(.plain)
                                .help(store.isBookmarked(item) ? "Убрать из закладок" : "В закладки")
                                .transition(.opacity)
                            }
                        }
                        .padding(9)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(isHovered ? 0.38 : 0.08), lineWidth: isHovered ? 1.25 : 0.75)
                    )
                    .shadow(color: .black.opacity(isHovered ? 0.58 : 0.28), radius: isHovered ? 18 : 8, y: isHovered ? 9 : 4)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if let year = item.year {
                            Text(year)
                        }
                        if item.year != nil {
                            Text("·")
                        }
                        Text(item.kind.localizedLabel)
                        if store.hasDownloadedMedia(item.uniqueKey) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.mint)
                        }
                    }
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .scaleEffect(isHovered ? 1.028 : 1.0)
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
