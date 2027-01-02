import SwiftUI

struct PosterCardView: View {
    @EnvironmentObject private var store: AppStore
    let item: MediaItem
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 7) {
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
                        .frame(height: 62)
                    }
                    .overlay(alignment: .bottom) {
                        HStack(alignment: .center, spacing: 6) {
                            if item.voteAverage > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(Theme.ratingColor(item.voteAverage))
                                    Text(item.ratingFormatted)
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3.5)
                                .liquidGlassCapsule(clear: true)
                            }

                            Spacer(minLength: 4)

                            if store.isBookmarked(item) {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .liquidGlassCircle(interactive: false, clear: true)
                            }
                        }
                        .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if let year = item.year {
                            Text(year)
                            Text("·")
                        }
                        Text(item.kind.localizedLabel)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
        }
        .buttonStyle(.plain)
    }
}
