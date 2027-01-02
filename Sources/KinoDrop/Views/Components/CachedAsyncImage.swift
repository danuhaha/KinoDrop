import AppKit
import SwiftUI

struct CachedAsyncImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var placeholderIcon: String = "film"

    @State private var image: NSImage?
    @State private var loadedURL: URL?

    var body: some View {
        ZStack {
            Theme.surface

            if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            } else {
                Image(systemName: placeholderIcon)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.textMuted.opacity(0.6))
            }
        }
        .task(id: url) {
            guard let url = url else {
                self.image = nil
                self.loadedURL = nil
                return
            }
            if loadedURL == url, self.image != nil { return }
            let fetched = await ImageCache.shared.loadImage(from: url)
            if !Task.isCancelled {
                self.image = fetched
                self.loadedURL = fetched != nil ? url : nil
            }
        }
    }
}
