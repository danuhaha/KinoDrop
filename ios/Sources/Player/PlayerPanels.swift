import SwiftUI

// MARK: - Live Translucent Picture, Screen & Playback Settings Panel (Top-Right Settings Button)

enum LivePanelTab: String, CaseIterable, Identifiable {
    case picture = "Картинка"
    case screen = "Экран"
    case playback = "Плеер"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .picture: return "sun.max"
        case .screen: return "aspectratio"
        case .playback: return "gauge.with.dots.needle.67percent"
        }
    }
}

struct LivePictureSettingsOverlay: View {
    @ObservedObject var engine: MPVPlayerEngine
    @Binding var selectedTab: LivePanelTab
    @Binding var seekStepSeconds: Int
    var fixedWidth: CGFloat = 440
    var maxScrollHeight: CGFloat = 280
    let onAdjustmentsChanged: (VideoAdjustments) -> Void
    let onClose: () -> Void

    private let speedPresets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private let seekPresets: [Int] = [5, 10, 15, 30]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header: Segmented Liquid Glass tabs + Reset Icon + Close (Zero clipping on narrow iPhone!)
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(LivePanelTab.allCases) { tab in
                        let active = selectedTab == tab
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(tab.rawValue)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .foregroundStyle(active ? Color.black.opacity(0.92) : .white.opacity(0.85))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background {
                                if active {
                                    Capsule().fill(Color.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.08)))

                Spacer(minLength: 4)

                // Always reserve 30x30 slot so header & card width NEVER shift when switching tabs!
                Button {
                    var next = engine.adjustments
                    next.resetPicture()
                    apply(next)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sky)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Сброс")
                .opacity(selectedTab != .playback ? 1 : 0)
                .allowsHitTesting(selectedTab != .playback)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .liquidGlassCircle(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
            }

            Divider().background(Color.white.opacity(0.14))

            ScrollView(showsIndicators: false) {
                switch selectedTab {
                case .picture:
                    pictureTab
                case .screen:
                    screenTab
                case .playback:
                    playbackTab
                }
            }
            .frame(height: maxScrollHeight)
        }
        .padding(16)
        .frame(width: fixedWidth)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.54))
        )
        .liquidGlassRounded(24, clear: true)
        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
    }

    // MARK: - Picture EQ Tab

    private var pictureTab: some View {
        VStack(spacing: 12) {
            adjustmentSlider(
                title: "Освещённость (Гамма)",
                icon: "light.max",
                value: binding(\.gamma),
                range: -50...50,
                defaultValue: 0,
                format: signedIntFormat
            )
            adjustmentSlider(
                title: "Яркость",
                icon: "sun.max",
                value: binding(\.brightness),
                range: -50...50,
                defaultValue: 0,
                format: signedIntFormat
            )
            adjustmentSlider(
                title: "Контраст",
                icon: "circle.lefthalf.filled",
                value: binding(\.contrast),
                range: -50...50,
                defaultValue: 0,
                format: signedIntFormat
            )
            adjustmentSlider(
                title: "Насыщенность",
                icon: "drop.halffull",
                value: binding(\.saturation),
                range: -50...50,
                defaultValue: 0,
                format: signedIntFormat
            )
            adjustmentSlider(
                title: "Оттенок",
                icon: "paintpalette",
                value: binding(\.hue),
                range: -50...50,
                defaultValue: 0,
                format: signedIntFormat
            )
            adjustmentSlider(
                title: "Резкость",
                icon: "sparkles",
                value: binding(\.sharpen),
                range: 0...1.0,
                defaultValue: 0,
                format: { "\(Int($0 * 100))%" }
            )
        }
        .padding(.vertical, 2)
    }

    // MARK: - Aspect Ratio & Zoom Tab

    private var screenTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Соотношение сторон")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                ForEach(VideoAspectMode.allCases) { mode in
                    let active = engine.adjustments.aspectMode == mode
                    Button {
                        var next = engine.adjustments
                        next.aspectMode = mode
                        apply(next)
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.black.opacity(0.92) : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(active ? Color.white : Color.white.opacity(0.10))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            adjustmentSlider(
                title: "Масштаб (Зум)",
                icon: "plus.magnifyingglass",
                value: binding(\.zoom),
                range: -0.35...0.75,
                defaultValue: 0,
                format: { String(format: "%+.0f%%", $0 * 100) }
            )

            Toggle(isOn: Binding(
                get: { engine.adjustments.deinterlace },
                set: { val in
                    var next = engine.adjustments
                    next.deinterlace = val
                    apply(next)
                }
            )) {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Деинтерлейсинг")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white)
                }
            }
            .tint(Theme.toggleBlue)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Playback Speed, Volume Boost, Sync & Subtitle Appearance Tab

    private var playbackTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Скорость воспроизведения")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(speedPresets, id: \.self) { spd in
                            let active = abs(engine.adjustments.playbackSpeed - spd) < 0.01
                            Button {
                                var next = engine.adjustments
                                next.playbackSpeed = spd
                                apply(next)
                            } label: {
                                Text(spd == 1.0 ? "1×" : String(format: "%.2g×", spd))
                                    .font(.system(size: 12.5, weight: active ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(active ? Color.black.opacity(0.92) : .white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(active ? Color.white : Color.white.opacity(0.11)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            adjustmentSlider(
                title: "Усиление звука",
                icon: "speaker.wave.3",
                value: binding(\.volumeBoost),
                range: 0...150,
                defaultValue: 100,
                format: { "\(Int($0))%" }
            )

            HStack(spacing: 10) {
                delayStepper(
                    title: "Задержка звука",
                    value: engine.adjustments.audioDelay,
                    step: 0.05
                ) { newVal in
                    var next = engine.adjustments
                    next.audioDelay = max(-5.0, min(5.0, newVal))
                    apply(next)
                }

                delayStepper(
                    title: "Задержка субт.",
                    value: engine.adjustments.subtitleDelay,
                    step: 0.1
                ) { newVal in
                    var next = engine.adjustments
                    next.subtitleDelay = max(-10.0, min(10.0, newVal))
                    apply(next)
                }
            }

            adjustmentSlider(
                title: "Размер субтитров",
                icon: "textformat.size",
                value: binding(\.subtitleScale),
                range: 0.55...1.85,
                defaultValue: 1.0,
                format: { "\(Int($0 * 100))%" }
            )

            adjustmentSlider(
                title: "Позиция субтитров",
                icon: "arrow.up.and.down",
                value: Binding(
                    get: { Double(engine.adjustments.subtitlePos) },
                    set: { val in
                        var next = engine.adjustments
                        next.subtitlePos = Int(val.rounded())
                        apply(next)
                    }
                ),
                range: 65...100,
                defaultValue: 96,
                format: { "\(Int($0))%" }
            )

            VStack(alignment: .leading, spacing: 7) {
                Text("Шаг перемотки")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(seekPresets, id: \.self) { sec in
                        let active = seekStepSeconds == sec
                        Button {
                            seekStepSeconds = sec
                        } label: {
                            Text("\(sec) с")
                                .font(.system(size: 12.5, weight: active ? .bold : .medium, design: .rounded))
                                .foregroundStyle(active ? Color.black.opacity(0.92) : .white)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(active ? Color.white : Color.white.opacity(0.11)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { engine.adjustments.hwdecEnabled },
                set: { val in
                    var next = engine.adjustments
                    next.hwdecEnabled = val
                    apply(next)
                }
            )) {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Аппаратное декодирование (VideoToolbox)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                }
            }
            .tint(Theme.toggleBlue)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Helpers

    private func adjustmentSlider(
        title: String,
        icon: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        defaultValue: Double,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(abs(value.wrappedValue - defaultValue) > 0.01 ? Theme.sky : Theme.textSecondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    value.wrappedValue = defaultValue
                } label: {
                    Text(format(value.wrappedValue))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(abs(value.wrappedValue - defaultValue) > 0.01 ? Theme.sky : Theme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            Slider(value: value, in: range)
                .tint(Theme.toggleBlue)
        }
    }

    private func delayStepper(title: String, value: Double, step: Double, onChange: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    onChange(0)
                } label: {
                    Text(String(format: "%+.2fс", value))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(abs(value) > 0.005 ? Theme.sky : .white)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                Button { onChange(value - step) } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.11)))
                }
                .buttonStyle(.plain)
                Button { onChange(value + step) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.11)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.06)))
    }

    private func binding(_ keyPath: WritableKeyPath<VideoAdjustments, Double>) -> Binding<Double> {
        Binding(
            get: { engine.adjustments[keyPath: keyPath] },
            set: { newVal in
                var next = engine.adjustments
                next[keyPath: keyPath] = newVal
                apply(next)
            }
        )
    }

    private func apply(_ next: VideoAdjustments) {
        engine.applyAdjustments(next)
        onAdjustmentsChanged(next)
    }

    private func signedIntFormat(_ v: Double) -> String {
        let i = Int(v.rounded())
        return i > 0 ? "+\(i)" : "\(i)"
    }
}

// MARK: - Translucent Floating Liquid Glass Audio Tracks Overlay (Matches Settings Drawer!)

struct LiveAudioTracksOverlay: View {
    @ObservedObject var engine: MPVPlayerEngine
    var fixedWidth: CGFloat = 390
    var maxScrollHeight: CGFloat = 280
    var onSelectTrack: ((PlayerTrack) -> Void)? = nil
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("Озвучка")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .liquidGlassCircle(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
            }

            Divider().background(Color.white.opacity(0.14))

            let contentH = min(maxScrollHeight, CGFloat(max(1, engine.audioTracks.count)) * 56 + 10)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 7) {
                    if engine.audioTracks.isEmpty {
                        Text("Аудиодорожки не найдены или ещё загружаются…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else {
                        ForEach(engine.audioTracks) { track in
                            let isSelected = engine.selectedAudioTrackId == track.id
                            quickTrackRow(
                                title: track.displayTitle,
                                badge: track.technicalBadge,
                                isSelected: isSelected
                            ) {
                                engine.selectAudioTrack(track.id)
                                onSelectTrack?(track)
                                onClose()
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: contentH)
        }
        .padding(16)
        .frame(width: fixedWidth)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.54))
        )
        .liquidGlassRounded(24, clear: true)
        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
    }
}

// MARK: - Translucent Floating Liquid Glass Subtitle Tracks Overlay (Matches Settings Drawer!)

struct LiveSubtitleTracksOverlay: View {
    @ObservedObject var engine: MPVPlayerEngine
    var fixedWidth: CGFloat = 390
    var maxScrollHeight: CGFloat = 280
    var onSelectTrack: ((PlayerTrack?) -> Void)? = nil
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "captions.bubble")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("Субтитры")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .liquidGlassCircle(interactive: true, clear: true)
                }
                .buttonStyle(.plain)
            }

            Divider().background(Color.white.opacity(0.14))

            let subRows = engine.subtitleTracks.count + 1
            let contentH = min(maxScrollHeight, CGFloat(subRows) * 56 + 10)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 7) {
                    quickTrackRow(
                        title: "Выключены",
                        badge: nil,
                        isSelected: engine.selectedSubtitleTrackId == nil
                    ) {
                        engine.selectSubtitleTrack(nil)
                        onSelectTrack?(nil)
                        onClose()
                    }

                    ForEach(engine.subtitleTracks) { track in
                        let isSelected = engine.selectedSubtitleTrackId == track.id
                        quickTrackRow(
                            title: track.displayTitle,
                            badge: track.technicalBadge,
                            isSelected: isSelected
                        ) {
                            engine.selectSubtitleTrack(track.id)
                            onSelectTrack?(track)
                            onClose()
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: contentH)
        }
        .padding(16)
        .frame(width: fixedWidth)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.54))
        )
        .liquidGlassRounded(24, clear: true)
        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
    }
}

private func quickTrackRow(
    title: String,
    badge: String?,
    isSelected: Bool,
    action: @escaping () -> Void
) -> some View {
    Button(action: action) {
        HStack(spacing: 11) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 17))
                .foregroundStyle(isSelected ? .white : Theme.textMuted)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.white.opacity(0.28) : Color.white.opacity(0.08),
                    lineWidth: 0.75
                )
        )
    }
    .buttonStyle(.plain)
}

// MARK: - Time Formatter Utility

func formatPlayerTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%d:%02d", m, s)
}
