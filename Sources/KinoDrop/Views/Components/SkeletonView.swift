import SwiftUI

// MARK: - Calm Cinema Pulse + Unified Surface Sheen
// Applied ONCE to a whole card/row so every shape inside breathes & glides in perfect sync.

struct SkeletonWaveModifier: ViewModifier {
    var delay: Double = 0
    @State private var breathing = false
    @State private var sweep: CGFloat = -1.0

    func body(content: Content) -> some View {
        content
            .opacity(breathing ? 1.0 : 0.52)
            .overlay {
                GeometryReader { geo in
                    let w = max(geo.size.width, 180)
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: Color.white.opacity(0.05), location: 0.42),
                            .init(color: Color.white.opacity(0.085), location: 0.50),
                            .init(color: Color.white.opacity(0.05), location: 0.58),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: w * 0.9)
                    .offset(x: sweep * w * 1.4)
                }
                .allowsHitTesting(false)
            }
            .clipped()
            .onAppear {
                withAnimation(
                    .easeInOut(duration: 1.25)
                    .delay(delay)
                    .repeatForever(autoreverses: true)
                ) {
                    breathing = true
                }
                withAnimation(
                    .easeInOut(duration: 1.9)
                    .delay(delay)
                    .repeatForever(autoreverses: false)
                ) {
                    sweep = 1.4
                }
            }
    }
}

extension View {
    func skeletonWave(delay: Double = 0) -> some View {
        modifier(SkeletonWaveModifier(delay: delay))
    }
}

// MARK: - Clean Quiet Primitives (no per-bar jitter, no harsh borders)

struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat? = nil
    var opacity: Double = 0.085

    var body: some View {
        let r = cornerRadius ?? (height / 2)
        RoundedRectangle(cornerRadius: r, style: .continuous)
            .fill(Color.white.opacity(opacity))
            .frame(width: width, height: height)
            .allowsHitTesting(false)
    }
}

struct SkeletonCapsule: View {
    var width: CGFloat
    var height: CGFloat = 28
    var delay: Double = 0

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.06))
            .frame(width: width, height: height)
            .skeletonWave(delay: delay)
            .clipShape(Capsule())
            .allowsHitTesting(false)
    }
}

// MARK: - Pixel-Matched Cinema Skeletons

/// Matches `DetailView` episode card: exact 204x114 preview + 7pt gap + 16pt title slot = 137pt total.
struct EpisodeCardSkeleton: View {
    var index: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.075), Color.white.opacity(0.035)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 204, height: 114)
                .skeletonWave(delay: Double(index) * 0.07)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75)
                )

            SkeletonBar(width: index % 2 == 0 ? 148 : 124, height: 11, opacity: 0.08)
                .frame(height: 16, alignment: .leading)
                .skeletonWave(delay: Double(index) * 0.07)
                .clipShape(Capsule())
        }
        .frame(width: 204, height: 137, alignment: .top)
        .allowsHitTesting(false)
    }
}

/// Matches `DetailView` cast pill: exact 34pt avatar + 12pt vertical padding = 46pt height.
struct CastPillSkeleton: View {
    var nameWidth: CGFloat = 86
    var index: Int = 0

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(Color.white.opacity(0.085))
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 4) {
                SkeletonBar(width: nameWidth, height: 10.5, opacity: 0.09)
                SkeletonBar(width: nameWidth * 0.68, height: 8.5, opacity: 0.05)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.surface))
        .skeletonWave(delay: Double(index) * 0.06)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.border.opacity(0.75), lineWidth: 0.5))
        .allowsHitTesting(false)
    }
}

/// Matches `CompactReleaseRow`: exact 38pt inner height + 24pt vertical padding = 62pt total.
struct ReleaseRowSkeleton: View {
    var isSeries: Bool = false
    var headlineWidth: CGFloat = 220
    var index: Int = 0

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.075))
                .frame(width: 50, height: 38)

            VStack(alignment: .leading, spacing: 6) {
                SkeletonBar(width: headlineWidth, height: 12.5, opacity: 0.095)
                SkeletonBar(width: headlineWidth * 0.68, height: 9.5, opacity: 0.05)
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 6) {
                SkeletonBar(width: 58, height: 11.5, opacity: 0.08)
                SkeletonBar(width: 42, height: 9.5, opacity: 0.045)
            }
            .frame(minWidth: 100, alignment: .trailing)

            HStack(spacing: 7) {
                if isSeries {
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .frame(width: 124, height: 29)
                } else {
                    Capsule()
                        .fill(Color.white.opacity(0.085))
                        .frame(width: 90, height: 29)
                    Capsule()
                        .fill(Color.white.opacity(0.055))
                        .frame(width: 82, height: 29)
                }
                Circle()
                    .fill(Color.white.opacity(0.055))
                    .frame(width: 28, height: 28)
            }
        }
        .frame(height: 38)
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.surface))
        .skeletonWave(delay: Double(index) * 0.06)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.border.opacity(0.8), lineWidth: 0.75))
        .allowsHitTesting(false)
    }
}

/// Matches `CleanFileRow` inside `TorrentFilesOverlay`
struct FileRowSkeleton: View {
    var titleWidth: CGFloat = 210
    var index: Int = 0

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.white.opacity(0.07))
                .frame(width: 16, height: 16)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 52, height: 20)
            SkeletonBar(width: titleWidth, height: 11.5, opacity: 0.085)
            Spacer()
            SkeletonBar(width: 54, height: 10.5, opacity: 0.055)
        }
        .frame(height: 22)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .skeletonWave(delay: Double(index) * 0.045)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .allowsHitTesting(false)
    }
}
