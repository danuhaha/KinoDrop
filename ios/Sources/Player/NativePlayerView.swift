import AVKit
import SwiftUI
import UIKit

// MARK: - Native AirPlay Route Button

private struct AirPlayGlassButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 0.25, green: 0.85, blue: 0.56, alpha: 1.0)
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Outplayer-Inspired Minimalist Liquid Glass Native Player

struct NativePlayerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSizeClass

    let session: ActivePlaybackSession

    @StateObject private var engine: MPVPlayerEngine

    @State private var currentQueueIndex: Int
    @State private var currentDisplaySubtitle: String?

    // HUD & Smooth Auto-Hide
    @State private var showControls = true
    @State private var autoHideTask: Task<Void, Never>?

    // Translucent Floating Overlays (Settings, Audio, Subtitles — all share the exact same translucent glass drawer!)
    private enum ActivePlayerOverlay: Equatable { case settings, audio, subtitles }
    @State private var activeOverlay: ActivePlayerOverlay? = nil
    @State private var settingsPanelTab: LivePanelTab = .picture

    // Cinema Timeline Scrubber
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var scrubFraction: CGFloat = 0
    @State private var showRemainingTime = true

    // Fluid Outplayer Gesture Feedback
    @State private var skipRippleSide: SkipSide? = nil
    @State private var skipAccumulatedSeconds: Int = 0
    @State private var skipResetTask: Task<Void, Never>?

    @State private var isBoost2x = false
    @State private var verticalHUD: VerticalHUDState? = nil
    @State private var horizontalScrubHUD: HorizontalScrubHUD? = nil
    @State private var quickBadgeToast: String? = nil
    @State private var quickBadgeTask: Task<Void, Never>?

    // Drag gesture tracking
    @State private var activeDragKind: DragKind = .none
    @State private var dragStartBrightness: CGFloat = 0.5
    @State private var dragStartVolume: Double = 100
    @State private var dragStartTime: Double = 0

    // Live TorrServer Telemetry
    @State private var torrentStats: LiveTorrentStats? = nil

    private enum SkipSide { case left, right }
    private enum DragKind { case none, brightness, volume, scrub }

    private struct VerticalHUDState: Equatable {
        let icon: String
        let label: String
        let progress: Double
    }

    private struct HorizontalScrubHUD: Equatable {
        let targetTime: Double
        let delta: Double
    }

    init(session: ActivePlaybackSession, initialAdjustments: VideoAdjustments, seekStepSeconds: Int) {
        self.session = session
        _engine = StateObject(wrappedValue: MPVPlayerEngine(initialAdjustments: initialAdjustments, seekStepSeconds: seekStepSeconds))
        _currentQueueIndex = State(initialValue: session.currentQueueIndex)
        _currentDisplaySubtitle = State(initialValue: session.subtitle)
    }

    private var isCompact: Bool { hSizeClass == .compact }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var seekStep: Int { max(5, store.settings.seekStepSeconds) }
    private var activeTime: Double { isScrubbing ? scrubTime : engine.currentTime }
    private var hasCustomSettings: Bool {
        engine.adjustments.hasColorEdits
            || engine.adjustments.aspectMode != .fit
            || abs(engine.adjustments.playbackSpeed - 1.0) > 0.01
    }

    var body: some View {
        ZStack {
            // 0. True full-screen edge-to-edge video surface OUTSIDE GeometryReader so safe-area insets NEVER offset or clip video on rotation!
            Color.black.ignoresSafeArea()

            MPVMetalVideoSurface(engine: engine)
                .ignoresSafeArea()

            GeometryReader { geo in
                ZStack {
                    // 2. Fluid Outplayer Gesture Layer
                    gestureSurface(size: geo.size)
                        .ignoresSafeArea()

                    // 3. Cinema Vignettes (always mounted -> pure smooth opacity fade!)
                    vignetteOverlay
                        .ignoresSafeArea()
                        .opacity(showControls ? 1 : 0)
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 0.30), value: showControls)

                    // 4. Visual Gesture Feedback Overlays
                    gestureFeedbackOverlays

                    // 5. Minimalist Liquid Glass HUD Chrome (pure stationary opacity fade — zero scale/drift/glass morph glitches!)
                    hudChrome(size: geo.size, safeInsets: geo.safeAreaInsets)
                        .ignoresSafeArea()
                        .opacity(showControls ? 1 : 0)
                        .allowsHitTesting(showControls)
                        .animation(.easeInOut(duration: 0.28), value: showControls)

                    // 6. Clean Startup Status (only shows diagnostic fallback card if stalled > 5s)
                    if !engine.isFileLoaded && engine.errorMessage == nil {
                        VStack(spacing: 10) {
                            Spacer()
                            if let status = engine.loadingStatusText {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.8)
                                    Text(status)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .liquidGlassCapsule(clear: true)
                            }

                            if let diag = engine.diagnosticHint {
                                VStack(spacing: 8) {
                                    Text(diag)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.82))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: 500, alignment: .leading)

                                    HStack(spacing: 8) {
                                        GlassPill(text: "Рендер GPU", icon: "sparkles", isSelected: false) {
                                            engine.switchRendererMode("gpu", url: currentStreamURL)
                                        }
                                        GlassPill(text: "Рендер SW", icon: "cpu", isSelected: false) {
                                            engine.switchRendererMode("sw", url: currentStreamURL)
                                        }
                                    }
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.75)))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                                .padding(.horizontal, 16)
                            }

                            Spacer().frame(height: 92)
                        }
                    }

                    // 8. Fatal Playback Error Card (never silently black!)
                    if let err = engine.errorMessage {
                        errorOverlay(err)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }
                }
            }

            // 7. Live Translucent Floating Drawers inside a PERMANENT full-screen anchor ->
            // ZERO safe-area expansion animation and ZERO 20px jump on iPhone!
            // - iPhone: Dead center of the physical screen (pure fade, rock-steady!)
            // - iPad: Settings drops right below top-right Settings button; Audio & Subtitles rise in bottom-right!
            Color.clear
                .ignoresSafeArea()
                .allowsHitTesting(activeOverlay != nil)
                .overlay {
                    if let overlay = activeOverlay {
                        let screenBounds = UIScreen.main.bounds
                        let fullW = screenBounds.width
                        let fullH = screenBounds.height
                        let isNarrow = fullW < 560
                        let isLandscape = fullW > fullH
                        let hMargin: CGFloat = isPhone ? (isLandscape ? 54 : 16) : 26
                        let availableW = max(260, fullW - hMargin * 2)
                        let settingsW = isNarrow ? availableW : min(440, availableW)
                        let tracksW = isNarrow ? availableW : min(390, availableW)
                        let scrollMaxH: CGFloat = isPhone && isLandscape
                            ? max(140, min(210, fullH * 0.54))
                            : 280

                        let panelView = Group {
                            switch overlay {
                            case .settings:
                                LivePictureSettingsOverlay(
                                    engine: engine,
                                    selectedTab: $settingsPanelTab,
                                    seekStepSeconds: $store.settings.seekStepSeconds,
                                    fixedWidth: settingsW,
                                    maxScrollHeight: scrollMaxH,
                                    onAdjustmentsChanged: { updated in
                                        store.settings.playerAdjustments = updated
                                        scheduleAutoHide()
                                    },
                                    onClose: { closeActiveOverlay() }
                                )
                            case .audio:
                                LiveAudioTracksOverlay(
                                    engine: engine,
                                    fixedWidth: tracksW,
                                    maxScrollHeight: scrollMaxH,
                                    onSelectTrack: { track in
                                        store.recordAudioPreference(track: track, torrentKey: session.torrentPreferenceKey)
                                        engine.updateTrackPreferences(store.trackPreferences)
                                    },
                                    onClose: { closeActiveOverlay() }
                                )
                            case .subtitles:
                                LiveSubtitleTracksOverlay(
                                    engine: engine,
                                    fixedWidth: tracksW,
                                    maxScrollHeight: scrollMaxH,
                                    onSelectTrack: { track in
                                        if let track {
                                            store.recordSubtitlePreference(track: track, torrentKey: session.torrentPreferenceKey)
                                        } else {
                                            store.recordSubtitleDisabled(torrentKey: session.torrentPreferenceKey)
                                        }
                                        engine.updateTrackPreferences(store.trackPreferences)
                                    },
                                    onClose: { closeActiveOverlay() }
                                )
                            }
                        }

                        if isPhone {
                            // Pure stationary fade inside permanent full-screen overlay -> IMPOSSIBLE to shift!
                            panelView
                                .transition(.opacity)
                        } else if overlay == .settings {
                            VStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    panelView
                                }
                                .padding(.top, 70)
                                .padding(.trailing, 26)
                                Spacer(minLength: 0)
                            }
                            .transition(.move(edge: .top).combined(with: .opacity))
                        } else {
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                HStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    panelView
                                }
                                .padding(.bottom, 18)
                                .padding(.trailing, 26)
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            let fullTitle = currentDisplaySubtitle.map { "\(session.title) · \($0)" } ?? session.title
            engine.prepareToPlay(
                url: session.streamURL,
                title: fullTitle,
                resumePosition: session.resumePosition,
                torrentKey: session.torrentPreferenceKey,
                trackPreferences: store.trackPreferences
            )
            scheduleAutoHide()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            autoHideTask?.cancel()
            saveCurrentPlaybackPosition()
            engine.shutdown()
            if let hash = session.torrentHash, let base = session.torrServerBaseURL {
                let isLocal = session.isLocalTorrServer
                let settings = store.settings
                Task {
                    await store.streamer.dropTorrent(baseURL: base, isLocal: isLocal, hash: hash, settings: settings)
                }
            }
        }
        .onChange(of: engine.isPlaying) { _, playing in
            if playing { scheduleAutoHide() }
            else {
                autoHideTask?.cancel()
                withAnimation(.easeInOut(duration: 0.28)) {
                    showControls = true
                }
            }
        }
        .task(id: session.id) {
            await pollTorrServerStats()
        }
    }

    // MARK: - Fluid Outplayer Gesture Layer

    private func gestureSurface(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            // Double tap left/right to skip
            .simultaneousGesture(
                SpatialTapGesture(count: 2)
                    .onEnded { value in
                        let isLeft = value.location.x < size.width * 0.5
                        triggerDoubleTapSkip(side: isLeft ? .left : .right)
                    }
            )
            // Single tap toggles HUD smoothly (or closes any floating drawer)
            .onTapGesture(count: 1) {
                if activeOverlay != nil {
                    closeActiveOverlay()
                    return
                }
                withAnimation(.easeInOut(duration: 0.28)) {
                    showControls.toggle()
                }
                if showControls { scheduleAutoHide() }
                else { autoHideTask?.cancel() }
            }
            // Long press for temporary 2x speed
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        guard engine.isPlaying else { return }
                        if case .second(true, _) = value, !isBoost2x {
                            withAnimation(.easeInOut(duration: 0.2)) { isBoost2x = true }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            engine.setTemporarySpeed(2.0)
                        }
                    }
                    .onEnded { _ in
                        if isBoost2x {
                            withAnimation(.easeInOut(duration: 0.2)) { isBoost2x = false }
                            engine.setTemporarySpeed(engine.adjustments.playbackSpeed)
                        }
                    }
            )
            // Drag: left vertical = brightness, right vertical = volume, horizontal = scrub
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        guard activeOverlay == nil, !isBoost2x else { return }
                        if activeDragKind == .none {
                            let dx = abs(value.translation.width)
                            let dy = abs(value.translation.height)
                            if dx > dy * 1.25 {
                                activeDragKind = .scrub
                                dragStartTime = engine.currentTime
                            } else if dy > dx * 1.25 {
                                if value.startLocation.x < size.width * 0.45 {
                                    activeDragKind = .brightness
                                    dragStartBrightness = UIScreen.main.brightness
                                } else {
                                    activeDragKind = .volume
                                    dragStartVolume = engine.adjustments.volumeBoost
                                }
                            }
                        }

                        switch activeDragKind {
                        case .brightness:
                            let delta = -value.translation.height / max(220, size.height * 0.55)
                            let nextB = max(0.02, min(1.0, dragStartBrightness + delta))
                            UIScreen.main.brightness = nextB
                            verticalHUD = VerticalHUDState(
                                icon: nextB < 0.35 ? "sun.min.fill" : "sun.max.fill",
                                label: "\(Int(nextB * 100))%",
                                progress: Double(nextB)
                            )

                        case .volume:
                            let delta = Double(-value.translation.height / max(220, size.height * 0.55)) * 150.0
                            let nextV = max(0, min(150, dragStartVolume + delta))
                            var adj = engine.adjustments
                            adj.volumeBoost = nextV
                            engine.applyAdjustments(adj)
                            verticalHUD = VerticalHUDState(
                                icon: nextV < 1 ? "speaker.slash.fill" : (nextV > 100 ? "speaker.wave.3.fill" : "speaker.wave.2.fill"),
                                label: "\(Int(nextV))%",
                                progress: nextV / 150.0
                            )

                        case .scrub:
                            guard engine.duration > 0 else { return }
                            let secondsDelta = Double(value.translation.width / max(260, size.width)) * min(180.0, max(60.0, engine.duration * 0.12))
                            let target = max(0, min(engine.duration, dragStartTime + secondsDelta))
                            horizontalScrubHUD = HorizontalScrubHUD(targetTime: target, delta: target - dragStartTime)

                        case .none:
                            break
                        }
                    }
                    .onEnded { _ in
                        if activeDragKind == .scrub, let hud = horizontalScrubHUD {
                            engine.seek(to: hud.targetTime)
                        } else if activeDragKind == .volume {
                            store.settings.playerAdjustments.volumeBoost = engine.adjustments.volumeBoost
                        }
                        activeDragKind = .none
                        withAnimation(.easeOut(duration: 0.22)) {
                            verticalHUD = nil
                            horizontalScrubHUD = nil
                        }
                    }
            )
            // Pinch to toggle Fit <-> Fill
            .simultaneousGesture(
                MagnificationGesture()
                    .onEnded { scale in
                        var next = engine.adjustments
                        if scale > 1.12 && next.aspectMode != .fill {
                            next.aspectMode = .fill
                            engine.applyAdjustments(next)
                            store.settings.playerAdjustments = next
                            showQuickToast("Экран: Заполнить")
                        } else if scale < 0.88 && next.aspectMode != .fit {
                            next.aspectMode = .fit
                            engine.applyAdjustments(next)
                            store.settings.playerAdjustments = next
                            showQuickToast("Экран: По размеру")
                        }
                    }
            )
    }

    // MARK: - Minimalist HUD Chrome (Symmetric Edge Margins on iPad & iPhone Portrait/Landscape!)

    private func hudChrome(size: CGSize, safeInsets: EdgeInsets) -> some View {
        let isNarrow = size.width < 560
        let isLandscape = size.width > size.height

        // Compute true symmetric margins from physical screen edges (no double safe-area inset!)
        let topMargin: CGFloat
        let bottomMargin: CGFloat
        let horizontalMargin: CGFloat

        if isPhone {
            if isLandscape {
                // iPhone landscape: hug top & bottom equally tight, clear Dynamic Island symmetrically
                topMargin = 14
                bottomMargin = 14
                horizontalMargin = max(18, max(safeInsets.leading, safeInsets.trailing) - 8)
            } else {
                // iPhone portrait: hug right below Dynamic Island & right above home indicator symmetrically!
                topMargin = max(14, safeInsets.top > 0 ? safeInsets.top - 2 : 18)
                bottomMargin = max(14, safeInsets.bottom > 0 ? safeInsets.bottom - 12 : 18)
                horizontalMargin = 14
            }
        } else {
            // iPad: exact symmetric top & bottom margins matching the crisp top bar position!
            topMargin = 18
            bottomMargin = 18
            horizontalMargin = 26
        }

        return ZStack {
            // CENTER TRANSPORT CLUSTER: Always mathematically DEAD CENTER of the physical screen (= exact center of the video!)
            centerTransportCluster
                .opacity(activeOverlay != nil ? 0 : 1)
                .allowsHitTesting(activeOverlay == nil)
                .animation(.easeInOut(duration: 0.22), value: activeOverlay != nil)

            // TOP & BOTTOM BARS independently anchored to top and bottom edges
            VStack(spacing: 0) {
                topBar(isNarrow: isNarrow)
                    .padding(.horizontal, horizontalMargin)
                    .padding(.top, topMargin)

                Spacer()

                bottomBar(isNarrow: isNarrow)
                    .padding(.horizontal, horizontalMargin)
                    .padding(.bottom, bottomMargin)
                    .opacity(activeOverlay != nil ? 0 : 1)
                    .allowsHitTesting(activeOverlay == nil)
                    .animation(.easeInOut(duration: 0.22), value: activeOverlay != nil)
            }
        }
    }

    // MARK: - Top Bar (Close + Title | PiP + AirPlay + Settings; Two Clean Full-Width Rows on Narrow iPhone!)

    @ViewBuilder
    private func topBar(isNarrow: Bool) -> some View {
        let btnSize: CGFloat = isNarrow ? 38 : 42

        if isNarrow {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    closeButton(size: btnSize)

                    Text(session.title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 4, y: 1)

                    Spacer(minLength: 6)

                    topRightButtons(size: btnSize)
                }

                // Second full-width horizontal row for Episode + Resolution + Live Speed pills -> zero truncation!
                if hasMetadataBadges {
                    ScrollView(.horizontal, showsIndicators: false) {
                        metadataBadgesRow
                    }
                    .padding(.leading, 4)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 12) {
                closeButton(size: btnSize)

                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.system(size: 17.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.65), radius: 4, y: 1)

                    if hasMetadataBadges {
                        metadataBadgesRow
                    }
                }

                Spacer(minLength: 8)

                topRightButtons(size: btnSize)
            }
        }
    }

    private var hasMetadataBadges: Bool {
        (currentDisplaySubtitle?.isEmpty == false)
            || liveResolutionBadge != nil
            || (torrentStats?.speedFormatted != nil)
    }

    private var metadataBadgesRow: some View {
        HStack(spacing: 6) {
            if let sub = currentDisplaySubtitle, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .fixedSize()
            }
            if let res = liveResolutionBadge {
                Text(res)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
            if let stats = torrentStats, let speed = stats.speedFormatted {
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(Theme.mint)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(speed) · \(stats.connectedSeeders) сид.")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.mint)
                        .fixedSize()
                }
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Theme.mint.opacity(0.15)))
            }
        }
    }

    private func closeButton(size: CGFloat) -> some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: size < 40 ? 14.5 : 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .liquidGlassCircle(interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func topRightButtons(size: CGFloat) -> some View {
        HStack(spacing: 7) {
            if engine.isPiPSupported {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.togglePictureInPicture()
                } label: {
                    Group {
                        if engine.isPiPTransitioning {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: engine.isPiPActive ? "pip.exit" : "pip.enter")
                                .font(.system(size: size < 40 ? 14 : 15, weight: .semibold))
                                .foregroundStyle(engine.isFileLoaded ? .white : .white.opacity(0.4))
                        }
                    }
                    .frame(width: size, height: size)
                    .liquidGlassCircle(interactive: engine.isFileLoaded && !engine.isPiPTransitioning, clear: true)
                }
                .buttonStyle(.plain)
                .disabled(!engine.isFileLoaded || engine.isPiPTransitioning)
            }

            AirPlayGlassButton()
                .frame(width: size, height: size)
                .liquidGlassCircle(interactive: true, clear: true)

            Button {
                toggleOverlay(.settings)
            } label: {
                let isSettingsOpen = (activeOverlay == .settings)
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: size < 40 ? 14.5 : 15.5, weight: .semibold))
                        .foregroundStyle(isSettingsOpen ? Color.black.opacity(0.92) : .white)
                        .frame(width: size, height: size)
                        .background { if isSettingsOpen { Circle().fill(Color.white) } }
                        .liquidGlassCircle(interactive: true, clear: !isSettingsOpen)

                    if hasCustomSettings && !isSettingsOpen {
                        Circle()
                            .fill(Theme.mint)
                            .frame(width: 8, height: 8)
                            .offset(x: -2, y: 2)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Center Transport Cluster (-10s | Play/Pause | +10s)

    private var centerTransportCluster: some View {
        HStack(spacing: isCompact ? 24 : 38) {
            // Rewind
            Button {
                triggerButtonSkip(seconds: -seekStep)
            } label: {
                Image(systemName: skipSymbolName(forward: false))
                    .font(.system(size: isCompact ? 23 : 26, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: isCompact ? 56 : 64, height: isCompact ? 56 : 64)
                    .liquidGlassCircle(interactive: true)
            }
            .buttonStyle(.plain)

            // Hero Play / Pause / Buffering Ring
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                engine.togglePlayPause()
                scheduleAutoHide()
            } label: {
                ZStack {
                    if engine.isBuffering && !engine.isPlaying {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.2)
                    } else {
                        Image(systemName: engine.eofReached ? "arrow.counterclockwise" : (engine.isPlaying ? "pause.fill" : "play.fill"))
                            .font(.system(size: isCompact ? 30 : 35, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: (!engine.isPlaying && !engine.eofReached) ? 2.5 : 0)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: isCompact ? 76 : 86, height: isCompact ? 76 : 86)
                .liquidGlassCircle(interactive: true)
                .shadow(color: .black.opacity(0.32), radius: 18, y: 6)
            }
            .buttonStyle(.plain)

            // Forward
            Button {
                triggerButtonSkip(seconds: seekStep)
            } label: {
                Image(systemName: skipSymbolName(forward: true))
                    .font(.system(size: isCompact ? 23 : 26, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: isCompact ? 56 : 64, height: isCompact ? 56 : 64)
                    .liquidGlassCircle(interactive: true)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Compact Single-Row Bottom Bar (Slim Timeline Capsule + 2 Icon-Only Buttons!)

    private func bottomBar(isNarrow: Bool) -> some View {
        let btnSize: CGFloat = isNarrow ? 38 : 42

        return HStack(alignment: .center, spacing: isNarrow ? 7 : 12) {
            // Slim single-row Liquid Glass timeline pill: [ elapsed | ━━━━●──── | remaining ]
            HStack(spacing: isNarrow ? 8 : 10) {
                Text(formatPlayerTime(activeTime))
                    .font(.system(size: isNarrow ? 11 : 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize()

                cinemaTimelineSlider

                Button {
                    showRemainingTime.toggle()
                    scheduleAutoHide()
                } label: {
                    let rightText = (showRemainingTime && engine.duration > 0)
                        ? "-\(formatPlayerTime(max(0, engine.duration - activeTime)))"
                        : formatPlayerTime(engine.duration)
                    Text(rightText)
                        .font(.system(size: isNarrow ? 11 : 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, isNarrow ? 11 : 14)
            .frame(height: btnSize)
            .liquidGlassCapsule(clear: true)

            // Two Compact Icon-Only Liquid Glass Buttons right beside the slider: Audio & Subtitles!
            HStack(spacing: 7) {
                Button {
                    toggleOverlay(.audio)
                } label: {
                    Image(systemName: "waveform")
                        .font(.system(size: isNarrow ? 14.5 : 15.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: btnSize, height: btnSize)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Озвучка")

                Button {
                    toggleOverlay(.subtitles)
                } label: {
                    let subsOn = engine.selectedSubtitleTrackId != nil
                    Image(systemName: subsOn ? "captions.bubble.fill" : "captions.bubble")
                        .font(.system(size: isNarrow ? 14.5 : 15.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: btnSize, height: btnSize)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Субтитры")
            }
        }
        .frame(maxWidth: 920)
    }

    // MARK: - Apple TV / Outplayer Cinema Timeline Slider

    private var cinemaTimelineSlider: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let dur = max(1, engine.duration)
            let progress = max(0, min(1, CGFloat(activeTime / dur)))
            let bufferedEnd = max(progress, min(1, CGFloat((engine.currentTime + engine.cachedDuration) / dur)))
            let trackH: CGFloat = isScrubbing ? 11 : 6

            ZStack(alignment: .leading) {
                // Floating timecode bubble above finger while dragging
                if isScrubbing {
                    Text(formatPlayerTime(scrubTime))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule()
                        .position(x: max(36, min(width - 36, width * progress)), y: -22)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                // Translucent recessed glass rail
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                    .frame(height: trackH)

                // Buffered cache shimmer
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: max(trackH, width * bufferedEnd), height: trackH)

                // Played luminous bar
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.88), Color.white],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(trackH, width * progress), height: trackH)
                    .shadow(color: Color.white.opacity(isScrubbing ? 0.5 : 0.2), radius: isScrubbing ? 8 : 3)

                // Subtle chapter tick marks
                ForEach(engine.chapters) { chap in
                    let x = width * max(0, min(1, CGFloat(chap.startTime / dur)))
                    Capsule()
                        .fill(Color.black.opacity(0.5))
                        .frame(width: 1.5, height: trackH)
                        .offset(x: x)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard engine.duration > 0 else { return }
                        if !isScrubbing {
                            isScrubbing = true
                            autoHideTask?.cancel()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        let ratio = max(0, min(1, value.location.x / width))
                        scrubFraction = ratio
                        scrubTime = Double(ratio) * engine.duration
                    }
                    .onEnded { _ in
                        guard isScrubbing else { return }
                        let target = scrubTime
                        isScrubbing = false
                        engine.seek(to: target, exact: false)
                        scheduleAutoHide()
                    }
            )
        }
        .frame(height: 24)
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isScrubbing)
    }

    // MARK: - Gesture Feedback Overlays

    private var gestureFeedbackOverlays: some View {
        ZStack {
            if let side = skipRippleSide {
                HStack {
                    if side == .right { Spacer() }
                    VStack(spacing: 6) {
                        Image(systemName: side == .left ? "gobackward" : "goforward")
                            .font(.system(size: 28, weight: .semibold))
                        Text(side == .left ? "−\(abs(skipAccumulatedSeconds)) сек" : "+\(abs(skipAccumulatedSeconds)) сек")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .liquidGlassRounded(22)
                    .padding(side == .left ? .leading : .trailing, isCompact ? 34 : 84)
                    if side == .left { Spacer() }
                }
                .transition(.scale(scale: 0.88).combined(with: .opacity))
            }

            if isBoost2x {
                VStack {
                    HStack(spacing: 7) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("2× Ускорение")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .liquidGlassCapsule()
                    .padding(.top, 26)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let hud = verticalHUD {
                VStack(spacing: 10) {
                    Image(systemName: hud.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 7, height: 112)
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 7, height: max(6, 112 * max(0, min(1, hud.progress))))
                    }
                    Text(hud.label)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .liquidGlassRounded(20)
                .transition(.opacity)
            }

            if let scrub = horizontalScrubHUD {
                VStack(spacing: 4) {
                    Text(formatPlayerTime(scrub.targetTime))
                        .font(.system(size: 24, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    let sign = scrub.delta >= 0 ? "+" : "−"
                    Text("\(sign)\(Int(abs(scrub.delta).rounded())) сек")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.mint)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .liquidGlassRounded(18)
                .transition(.opacity)
            }

            if let toast = quickBadgeToast {
                VStack {
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule()
                        .padding(.top, 76)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Error Card & Vignette

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundStyle(Theme.coral)
            Text("Не удалось воспроизвести поток")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: 10) {
                GlassPill(text: "Повторить", icon: "arrow.clockwise", isSelected: true) {
                    engine.switchStream(url: currentStreamURL, title: session.title, resumePosition: engine.currentTime)
                }
                GlassPill(text: "Закрыть", isSelected: false) {
                    dismiss()
                }
            }
        }
        .padding(24)
        .liquidGlassRounded(22)
    }

    private var vignetteOverlay: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.black.opacity(0.68), Color.black.opacity(0.16), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 150)
            Spacer()
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.22), Color.black.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 170)
        }
    }

    // MARK: - Helpers

    private var currentStreamURL: URL {
        session.queue[safe: currentQueueIndex]?.streamURL ?? session.streamURL
    }

    private var liveResolutionBadge: String? {
        if engine.videoHeight > 0 {
            let label: String
            if engine.videoHeight >= 1800 { label = "4K" }
            else if engine.videoHeight >= 1300 { label = "2K" }
            else if engine.videoHeight >= 900 { label = "1080p" }
            else if engine.videoHeight >= 600 { label = "720p" }
            else { label = "\(engine.videoHeight)p" }
            return engine.isHDRContent ? "\(label) · HDR" : label
        }
        return session.qualityBadge
    }

    private func skipSymbolName(forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        switch seekStep {
        case 5, 10, 15, 30: return "\(base).\(seekStep)"
        default: return "\(base).10"
        }
    }

    private func triggerButtonSkip(seconds: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        engine.seek(by: Double(seconds))
        scheduleAutoHide()
    }

    private func triggerDoubleTapSkip(side: SkipSide) {
        let delta = (side == .left) ? -seekStep : seekStep
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        engine.seek(by: Double(delta))

        if skipRippleSide == side {
            skipAccumulatedSeconds += delta
        } else {
            skipAccumulatedSeconds = delta
        }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
            skipRippleSide = side
        }
        skipResetTask?.cancel()
        skipResetTask = Task {
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                skipRippleSide = nil
                skipAccumulatedSeconds = 0
            }
        }
    }

    private func saveCurrentPlaybackPosition() {
        guard engine.duration > 30 else { return }
        let currentFile = session.queue[safe: currentQueueIndex]?.fileName ?? session.release.title
        let remaining = engine.duration - engine.currentTime
        let posToSave = (remaining < 45 || (engine.currentTime / engine.duration) > 0.94) ? 0 : engine.currentTime
        store.savePlaybackPosition(posToSave, for: session.mediaItem, fileName: currentFile)
    }

    private func showQuickToast(_ text: String) {
        quickBadgeTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) { quickBadgeToast = text }
        quickBadgeTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.28)) { quickBadgeToast = nil }
        }
    }

    private func toggleOverlay(_ overlay: ActivePlayerOverlay) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            activeOverlay = (activeOverlay == overlay) ? nil : overlay
        }
        if activeOverlay != nil {
            autoHideTask?.cancel()
        } else {
            scheduleAutoHide()
        }
    }

    private func closeActiveOverlay() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
            activeOverlay = nil
        }
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        guard engine.isPlaying, activeOverlay == nil, !isScrubbing else { return }
        autoHideTask = Task {
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            guard !Task.isCancelled else { return }
            if engine.isPlaying && activeOverlay == nil && !isScrubbing {
                withAnimation(.easeInOut(duration: 0.36)) {
                    showControls = false
                }
            }
        }
    }

    private func pollTorrServerStats() async {
        var tick = 0
        while !Task.isCancelled {
            if !engine.isFileLoaded && tick >= 10 {
                engine.refreshDiagnosticSnapshot(streamURL: currentStreamURL)
            }
            if tick % 3 == 0, let hash = session.torrentHash, let base = session.torrServerBaseURL {
                if showControls || engine.isBuffering || !engine.isFileLoaded {
                    let stats = await store.streamer.fetchLiveStats(
                        baseURL: base,
                        isLocal: session.isLocalTorrServer,
                        hash: hash,
                        settings: store.settings
                    )
                    if let stats { torrentStats = stats }
                }
            }
            tick += 1
            try? await Task.sleep(nanoseconds: 550_000_000)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
