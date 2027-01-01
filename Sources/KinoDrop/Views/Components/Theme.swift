import SwiftUI

enum Theme {
    // Pure cinema obsidian — zero muddy slate, zero orange slop
    static let bg = Color(red: 0.031, green: 0.035, blue: 0.047)               // #08090C
    static let bgElevated = Color(red: 0.065, green: 0.072, blue: 0.092)     // #101217
    static let surface = Color.white.opacity(0.045)
    static let surfaceHover = Color.white.opacity(0.09)
    static let surfaceRaised = Color.white.opacity(0.12)
    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.18)

    // Monochrome crystal white primary + quiet semantic micro-accents only
    static let accent = Color.white
    static let mint = Color(red: 0.25, green: 0.85, blue: 0.56)
    static let sky = Color(red: 0.44, green: 0.72, blue: 1.0)
    static let coral = Color(red: 0.96, green: 0.42, blue: 0.44)

    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.62)
    static let textMuted = Color.white.opacity(0.38)

    static func ratingColor(_ score: Double) -> Color {
        if score >= 7.2 { return mint }
        if score >= 5.5 { return Color.white.opacity(0.85) }
        if score > 0 { return coral }
        return textMuted
    }

    static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "d MMM yyyy"
        return df
    }()

    static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let rf = RelativeDateTimeFormatter()
        rf.locale = Locale(identifier: "ru_RU")
        rf.unitsStyle = .short
        return rf
    }()
}

// MARK: - Native macOS 26/27 Liquid Glass Modifiers (with graceful material fallback)

extension View {
    @ViewBuilder
    func liquidGlassCapsule(interactive: Bool = false, clear: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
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
        if #available(macOS 26.0, *) {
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
    func liquidGlassRounded(_ radius: CGFloat = 18, interactive: Bool = false, clear: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted = tint != nil ? base.tint(tint) : base
            let finalGlass = interactive ? tinted.interactive() : tinted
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
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - Refined Glass Controls

struct GlassPill: View {
    let text: String
    var icon: String? = nil
    var isSelected: Bool = false
    var badge: Int? = nil
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(text)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                if let badge = badge, badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .opacity(isSelected ? 0.65 : 0.48)
                }
            }
            .foregroundStyle(isSelected ? Color.black.opacity(0.92) : Theme.textPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    Capsule().fill(Color.white)
                } else {
                    Capsule().fill(hovered ? Color.white.opacity(0.10) : Color.clear)
                }
            }
            .liquidGlassCapsule(interactive: true, clear: !isSelected)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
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
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
    }
}
