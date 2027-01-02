import SwiftUI

enum Theme {
    static let bg = Color(red: 0.031, green: 0.035, blue: 0.047)
    static let bgElevated = Color(red: 0.065, green: 0.072, blue: 0.092)
    static let surface = Color.white.opacity(0.05)
    static let surfaceHover = Color.white.opacity(0.095)
    static let surfaceRaised = Color.white.opacity(0.13)
    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.18)

    static let accent = Color.white
    static let mint = Color(red: 0.25, green: 0.85, blue: 0.56)
    static let sky = Color(red: 0.44, green: 0.72, blue: 1.0)
    static let toggleBlue = Color(red: 0.20, green: 0.54, blue: 1.0)
    static let coral = Color(red: 0.96, green: 0.42, blue: 0.44)

    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.64)
    static let textMuted = Color.white.opacity(0.40)

    static func ratingColor(_ score: Double) -> Color {
        if score >= 7.2 { return mint }
        if score >= 5.5 { return Color.white.opacity(0.85) }
        if score > 0 { return coral }
        return textMuted
    }

    static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let rf = RelativeDateTimeFormatter()
        rf.locale = Locale(identifier: "ru_RU")
        rf.unitsStyle = .short
        return rf
    }()
}

// MARK: - Native iOS/iPadOS 26+ Liquid Glass Modifiers (with graceful material fallback for iOS 17–18)

extension View {
    @ViewBuilder
    func liquidGlassCapsule(interactive: Bool = false, clear: Bool = false, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted = tint != nil ? base.tint(tint) : base
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: Capsule())
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func liquidGlassCircle(interactive: Bool = true, clear: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let finalGlass = interactive ? base.interactive() : base
            self.glassEffect(finalGlass, in: Circle())
        } else {
            self
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func liquidGlassRounded(_ radius: CGFloat = 18, interactive: Bool = false, clear: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let finalGlass = interactive ? base.interactive() : base
            self.glassEffect(finalGlass, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75))
        }
    }
}

struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct GlassPill: View {
    let text: String
    var icon: String? = nil
    var isSelected: Bool = false
    var badge: Int? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(text)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                if let badge = badge, badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .opacity(isSelected ? 0.65 : 0.48)
                }
            }
            .foregroundStyle(isSelected ? Color.black.opacity(0.92) : Theme.textPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule().fill(Color.white)
                }
            }
            .liquidGlassCapsule(interactive: true, clear: !isSelected)
        }
        .buttonStyle(.plain)
    }
}

struct QuietTag: View {
    let text: String
    var color: Color = Theme.textSecondary
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
    }
}

// MARK: - Smooth Cinema Skeleton Shimmer Placeholders (Zero Layout Jumps)

struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -0.85

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: Color.white.opacity(0.11), location: 0.45),
                            .init(color: Color.white.opacity(0.16), location: 0.50),
                            .init(color: Color.white.opacity(0.11), location: 0.55),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: w * 1.45)
                    .offset(x: phase * w * 1.65)
                }
                .clipped()
                .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                    phase = 1.15
                }
            }
    }
}

struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.white.opacity(0.075))
            .frame(width: width, height: height)
            .modifier(ShimmerModifier())
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct SkeletonCapsule: View {
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.075))
            .frame(width: width, height: height)
            .modifier(ShimmerModifier())
            .clipShape(Capsule())
    }
}
