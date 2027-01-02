import AVFoundation
@preconcurrency import AVKit
import CoreMedia
@preconcurrency import CoreVideo
import Darwin
import Foundation
import Libmpv
import MediaPlayer
import QuartzCore
import SwiftUI
import UIKit

// MARK: - MoltenVK-Safe MetalLayer (Zero Deadlock)

final class MPVMetalLayer: CAMetalLayer {
    /// Prevents MoltenVK from collapsing drawableSize to 1x1 during presentation transitions.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    /// EDR updates must happen on main thread — use async (never sync) to avoid deadlocks with mpv shutdown.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.wantsExtendedDynamicRangeContent = newValue
                }
            }
        }
    }
}

// MARK: - UIView Host (Guaranteed didMoveToWindow + layoutSubviews in SwiftUI fullScreenCover!)

final class MPVSurfaceView: UIView {
    let metalLayer = MPVMetalLayer()
    let pipDisplayLayer = AVSampleBufferDisplayLayer()
    var onSurfaceReady: ((MPVMetalLayer, AVSampleBufferDisplayLayer) -> Void)?
    var onBoundsChanged: ((CGSize) -> Void)?

    private var didNotifyReady = false
    private var lastReportedPixelSize: CGSize = .zero
    private var lastWasLandscape: Bool? = nil

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // PiP layer sits behind Metal layer (visible when PiP extracts it; invisible otherwise)
        pipDisplayLayer.videoGravity = .resizeAspect
        pipDisplayLayer.backgroundColor = UIColor.black.cgColor
        pipDisplayLayer.frame = bounds
        pipDisplayLayer.opacity = 0.001
        layer.addSublayer(pipDisplayLayer)

        metalLayer.frame = bounds
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(metalLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var bounds: CGRect {
        didSet {
            if oldValue.size != bounds.size {
                updateLayerGeometry()
            }
        }
    }

    override var frame: CGRect {
        didSet {
            if oldValue.size != frame.size {
                updateLayerGeometry()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateLayerGeometry()
        notifyReadyIfPossible()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayerGeometry()
        notifyReadyIfPossible()
    }

    func updateLayerGeometry() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = window?.screen.nativeScale ?? UIScreen.main.nativeScale
        let pixelSize = CGSize(
            width: max(2, floor(bounds.width * scale)),
            height: max(2, floor(bounds.height * scale))
        )

        let isLandscape = bounds.width > bounds.height
        let didFlipOrientation = didNotifyReady && lastWasLandscape != nil && lastWasLandscape != isLandscape
        lastWasLandscape = isLandscape

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.contentsScale = scale
        metalLayer.frame = bounds
        metalLayer.drawableSize = pixelSize
        if didFlipOrientation {
            // Hide stale pre-rotation frame immediately so video NEVER flashes in a corner during rotation!
            metalLayer.opacity = 0.0
        }
        pipDisplayLayer.frame = bounds
        CATransaction.commit()

        if didNotifyReady && pixelSize != lastReportedPixelSize {
            lastReportedPixelSize = pixelSize
            onBoundsChanged?(pixelSize)
        } else if lastReportedPixelSize == .zero {
            lastReportedPixelSize = pixelSize
        }
    }

    private func notifyReadyIfPossible() {
        guard !didNotifyReady,
              window != nil,
              bounds.width > 1,
              bounds.height > 1 else { return }
        didNotifyReady = true
        onSurfaceReady?(metalLayer, pipDisplayLayer)
    }
}

// MARK: - libmpv Engine with Hardware Metal Playback + Background-Safe Software PiP

@MainActor
final class MPVPlayerEngine: NSObject, ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var isBuffering: Bool = true
    @Published var bufferPercent: Int = 0
    @Published var loadingStatusText: String? = "Подключение к потоку…"
    @Published var diagnosticHint: String? = nil
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var cachedDuration: Double = 0
    @Published var isFileLoaded: Bool = false
    @Published var eofReached: Bool = false
    @Published var errorMessage: String?

    @Published var audioTracks: [PlayerTrack] = []
    @Published var subtitleTracks: [PlayerTrack] = []
    @Published var chapters: [PlayerChapter] = []

    @Published var selectedAudioTrackId: Int? = nil
    @Published var selectedSubtitleTrackId: Int? = nil
    @Published var selectedSecondarySubTrackId: Int? = nil

    @Published var videoWidth: Int = 0
    @Published var videoHeight: Int = 0
    @Published var isHDRContent: Bool = false

    @Published var isPiPSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    @Published var isPiPActive: Bool = false
    @Published var isPiPTransitioning: Bool = false

    @Published var adjustments: VideoAdjustments

    nonisolated(unsafe) private var mpv: OpaquePointer?
    nonisolated(unsafe) private var swRenderCtx: OpaquePointer?
    nonisolated(unsafe) private var isDestroyed = false
    nonisolated(unsafe) private var isSWPiPRendering = false
    nonisolated(unsafe) private var pipFrameInFlight = false
    nonisolated(unsafe) private var pipNeedsRender = false
    nonisolated(unsafe) private var pipTargetWidth: Int32 = 480
    nonisolated(unsafe) private var pipTargetHeight: Int32 = 270
    nonisolated(unsafe) private var lastMPVErrorLine: String? = nil
    nonisolated(unsafe) private var isPlayingSnapshot: Bool = false
    nonisolated(unsafe) private var isPausedRaw: Bool = true
    nonisolated(unsafe) private var durationSnapshot: Double = 0
    nonisolated(unsafe) private var recentStartupLogs: [String] = []
    nonisolated(unsafe) private var drainedEventsCount: Int = 0
    nonisolated(unsafe) private var lastEventName: String = "none"
    nonisolated(unsafe) private var loadCmdStatus: Int32 = -999
    nonisolated(unsafe) private var mpvInitStatus: Int32 = -999
    nonisolated(unsafe) private var renderMode: String = "gpu-next" // "gpu-next", "gpu", "sw"
    nonisolated(unsafe) private var pixelBufferPool: CVPixelBufferPool?
    nonisolated(unsafe) private var poolWidth: Int = 0
    nonisolated(unsafe) private var poolHeight: Int = 0
    private let logLock = NSLock()
    private let pipRenderLock = NSLock()
    private let poolLock = NSLock()
    @MainActor private var headProbeResult: String = "…"

    private let mpvQueue = DispatchQueue(label: "local.kinodrop.mpv.events", qos: .userInitiated)
    private let commandQueue = DispatchQueue(label: "local.kinodrop.mpv.commands", qos: .userInitiated)
    private let pipRenderQueue = DispatchQueue(label: "local.kinodrop.mpv.pip", qos: .userInteractive)
    private var startupWatchdogTask: Task<Void, Never>?
    private var pipStartFallbackTask: Task<Void, Never>?
    private var resizeReconfigTask: Task<Void, Never>?

    private weak var attachedMetalLayer: MPVMetalLayer?
    private weak var attachedPiPLayer: AVSampleBufferDisplayLayer?
    private var pipController: AVPictureInPictureController?
    private var pipTimebase: CMTimebase?

    private var pendingURL: URL?
    private var activeStreamURL: URL?
    private var pendingTitle: String = ""
    private var pendingResumePosition: Double = 0
    private var pendingStartOffset: Double = 0
    private var pendingStartPaused: Bool = false
    private var isInSWPiPMode: Bool = false
    private var pipStartPending: Bool = false
    private var currentTitle: String = ""
    private var currentTorrentKey: String = ""
    private var trackPreferences: TrackSelectionPreference = TrackSelectionPreference()
    private var hasPendingTrackOverride: Bool = false
    private var pendingTrackOverrideAid: Int? = nil
    private var pendingTrackOverrideSid: Int? = nil
    private var seekStep: Int = 10
    private var observers: [NSObjectProtocol] = []

    init(initialAdjustments: VideoAdjustments, seekStepSeconds: Int = 10) {
        self.adjustments = initialAdjustments
        self.seekStep = seekStepSeconds
        super.init()
        configureAudioSession()
        configureRemoteCommands()
        observeSystemNotifications()
    }

    deinit {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - Surface Attachment & Initialization (Main Thread, Guaranteed Non-Zero Window Layer)

    func prepareToPlay(
        url: URL,
        title: String,
        resumePosition: Double = 0,
        torrentKey: String = "",
        trackPreferences: TrackSelectionPreference = TrackSelectionPreference()
    ) {
        isDestroyed = false
        pendingURL = url
        activeStreamURL = url
        pendingTitle = title
        currentTitle = title
        currentTorrentKey = torrentKey
        self.trackPreferences = trackPreferences
        pendingResumePosition = resumePosition
        pendingStartOffset = 0
        pendingStartPaused = false
        hasPendingTrackOverride = false
        errorMessage = nil
        diagnosticHint = nil
        isBuffering = true
        isPlaying = false
        loadingStatusText = "Подключение к потоку…"
        isFileLoaded = false
        eofReached = false
        currentTime = resumePosition
        duration = 0
        cachedDuration = 0
        drainedEventsCount = 0
        lastEventName = "prepare"
        headProbeResult = "…"

        if let metal = attachedMetalLayer, let pip = attachedPiPLayer {
            attachSurfaceAndStartIfPending(metalLayer: metal, pipLayer: pip)
        }
    }

    func updateTrackPreferences(_ prefs: TrackSelectionPreference) {
        self.trackPreferences = prefs
    }

    func attachSurfaceAndStartIfPending(metalLayer: MPVMetalLayer, pipLayer: AVSampleBufferDisplayLayer) {
        isDestroyed = false
        attachedMetalLayer = metalLayer
        attachedPiPLayer = pipLayer

        setupPiPControllerIfNeeded(pipLayer: pipLayer)

        if mpv == nil {
            loadingStatusText = "Запуск плеера…"
            guard initializeMPVOnMainThread(metalLayer: metalLayer) else { return }
        }

        if let url = pendingURL {
            pendingURL = nil
            loadingStatusText = "Подключение к потоку…"
            loadStreamURL(url)
        }
    }

    private func initializeMPVOnMainThread(
        metalLayer: MPVMetalLayer,
        overrideRenderMode: String? = nil,
        swWidth: Int32 = 480,
        swHeight: Int32 = 270,
        startOffset: Double = 0,
        startPaused: Bool = false
    ) -> Bool {
        // CRITICAL: Always clear isDestroyed when creating a fresh mpv instance (fixes transient SwiftUI onDisappear!)
        isDestroyed = false
        // REQUIRED by libmpv (mpv/client.h): LC_NUMERIC must be "C" (critical on Russian locale!)
        setlocale(LC_NUMERIC, "C")

        guard let ctx = mpv_create() else {
            errorMessage = "Не удалось создать контекст libmpv (mpv_create == nil)."
            return false
        }

        mpv_request_log_messages(ctx, "v")

        let effectiveMode = overrideRenderMode ?? renderMode

        // Core rendering options (set BEFORE mpv_initialize)
        if effectiveMode == "sw" {
            mpv_set_option_string(ctx, "vo", "libmpv")
            mpv_set_option_string(ctx, "hwdec", "no")
            mpv_set_option_string(ctx, "video-timing-offset", "0")
            // Proper anti-aliased multi-tap downscaler (eliminates film-grain aliasing/shimmering noise!)
            mpv_set_option_string(ctx, "sws-scaler", "bicubic")
            mpv_set_option_string(ctx, "sws-fast", "no")
            mpv_set_option_string(ctx, "sws-allow-zimg", "yes")
            mpv_set_option_string(ctx, "vd-lavc-threads", "0")
        } else {
            // Pass exact CAMetalLayer* address as int64_t wid (matches MPVKit official iOS demo)
            let layerPtr = Unmanaged.passUnretained(metalLayer).toOpaque()
            var widValue = Int64(bitPattern: UInt64(UInt(bitPattern: layerPtr)))
            mpv_set_option(ctx, "wid", MPV_FORMAT_INT64, &widValue)

            mpv_set_option_string(ctx, "vo", effectiveMode)
            mpv_set_option_string(ctx, "gpu-api", "vulkan")
            mpv_set_option_string(ctx, "gpu-context", "moltenvk")
            mpv_set_option_string(ctx, "hwdec", adjustments.hwdecEnabled ? "videotoolbox" : "no")
        }
        mpv_set_option_string(ctx, "video-rotate", "no")
        mpv_set_option_string(ctx, "keep-open", "yes")
        mpv_set_option_string(ctx, "idle", "yes")
        if startPaused {
            mpv_set_option_string(ctx, "pause", "yes")
        }
        if startOffset > 1.0 {
            mpv_set_option_string(ctx, "start", String(format: "%.3f", startOffset))
        }

        // Audio & Subtitle language preferences (honoring user's persisted selection from startup!)
        mpv_set_option_string(ctx, "audio-pitch-correction", "yes")
        let effectiveAudioLang = effectivePreferredAudioLanguage()
        mpv_set_option_string(ctx, "alang", buildLanguagePriorityString(primary: effectiveAudioLang, fallback: "ru,rus,en,eng"))

        if hasPendingTrackOverride {
            if let aid = pendingTrackOverrideAid {
                mpv_set_option_string(ctx, "aid", "\(aid)")
            }
            if let sid = pendingTrackOverrideSid {
                mpv_set_option_string(ctx, "sid", "\(sid)")
            } else {
                mpv_set_option_string(ctx, "sid", "no")
            }
        } else if effectiveSubtitlesDisabled() {
            // Prevents subtitles from flashing even for 1 frame when user prefers subtitles off!
            mpv_set_option_string(ctx, "sid", "no")
        } else {
            let effectiveSubLang = effectivePreferredSubtitleLanguage()
            mpv_set_option_string(ctx, "slang", buildLanguagePriorityString(primary: effectiveSubLang, fallback: "ru,rus,en,eng"))
            mpv_set_option_string(ctx, "subs-match-os-language", "yes")
            mpv_set_option_string(ctx, "subs-fallback", "yes")
        }
        mpv_set_option_string(ctx, "sub-auto", "fuzzy")

        // Balanced RAM cache for in-process TorrServer + iOS Jetsam safety
        mpv_set_option_string(ctx, "cache", "yes")
        mpv_set_option_string(ctx, "demuxer-max-bytes", "48MiB")
        mpv_set_option_string(ctx, "demuxer-max-back-bytes", "16MiB")
        mpv_set_option_string(ctx, "demuxer-readahead-secs", "15")
        mpv_set_option_string(ctx, "force-seekable", "yes")
        mpv_set_option_string(ctx, "network-timeout", "25")

        // Cinema subtitle defaults
        mpv_set_option_string(ctx, "sub-font", "Helvetica Neue")
        mpv_set_option_string(ctx, "sub-bold", "yes")
        mpv_set_option_string(ctx, "sub-font-size", "46")
        mpv_set_option_string(ctx, "sub-border-size", "2.4")
        mpv_set_option_string(ctx, "sub-border-color", "0.0/0.0/0.0/0.78")
        mpv_set_option_string(ctx, "sub-shadow-offset", "1.4")
        mpv_set_option_string(ctx, "sub-shadow-color", "0.0/0.0/0.0/0.55")
        mpv_set_option_string(ctx, "sub-margin-y", "26")

        let initStatus = mpv_initialize(ctx)
        self.mpvInitStatus = initStatus
        if initStatus < 0 {
            let msg = String(cString: mpv_error_string(initStatus))
            mpv_terminate_destroy(ctx)
            errorMessage = "Ошибка инициализации libmpv: \(msg)"
            return false
        }

        self.mpv = ctx

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        mpv_set_wakeup_callback(ctx, { userdata in
            guard let userdata else { return }
            let engine = Unmanaged<MPVPlayerEngine>.fromOpaque(userdata).takeUnretainedValue()
            engine.drainEvents()
        }, selfPtr)

        registerObservedProperties(ctx: ctx)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if effectiveMode == "sw", let pipLayer = attachedPiPLayer {
            pipLayer.opacity = 1.0
            attachedMetalLayer?.opacity = 0.0
            setupSWRenderContext(ctx: ctx, width: swWidth, height: swHeight)
        } else {
            attachedPiPLayer?.opacity = 0.001
            attachedMetalLayer?.opacity = 1.0
        }
        CATransaction.commit()

        drainEvents()
        return true
    }

    private func destroyMPVInstanceSynchronously(markDestroyed: Bool) {
        if markDestroyed {
            self.isDestroyed = true
        }
        self.isSWPiPRendering = false
        pipRenderLock.lock()
        self.pipNeedsRender = false
        pipRenderLock.unlock()

        // Ensure no SW render call is in flight before freeing swRenderCtx
        pipRenderQueue.sync {}

        mpvQueue.sync {
            if let rctx = self.swRenderCtx {
                mpv_render_context_set_update_callback(rctx, nil, nil)
                mpv_render_context_free(rctx)
                self.swRenderCtx = nil
            }
            if let ctx = self.mpv {
                mpv_set_wakeup_callback(ctx, nil, nil)
                mpv_terminate_destroy(ctx)
                self.mpv = nil
            }
        }
    }

    /// Switches renderer dynamically ("sw", "gpu", "gpu-next") and reloads stream cleanly.
    func switchRendererMode(_ mode: String, url: URL) {
        startupWatchdogTask?.cancel()
        pipStartFallbackTask?.cancel()
        isInSWPiPMode = false
        pipStartPending = false
        isPiPTransitioning = false
        destroyMPVInstanceSynchronously(markDestroyed: false)
        renderMode = mode
        isDestroyed = false
        prepareToPlay(
            url: url,
            title: currentTitle,
            resumePosition: currentTime,
            torrentKey: currentTorrentKey,
            trackPreferences: trackPreferences
        )
    }

    private func setupSWRenderContext(ctx: OpaquePointer, width: Int32, height: Int32) {
        pipTargetWidth = width
        pipTargetHeight = height
        _ = ensurePixelBufferPool(width: Int(width), height: Int(height))

        var rctx: OpaquePointer?
        let apiType = strdup(MPV_RENDER_API_TYPE_SW)
        var params = [
            mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: apiType),
            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
        ]
        let rc = mpv_render_context_create(&rctx, ctx, &params)
        if let apiType { free(apiType) }
        guard rc == 0, let created = rctx else { return }
        swRenderCtx = created
        isSWPiPRendering = true
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        mpv_render_context_set_update_callback(created, { userdata in
            guard let userdata else { return }
            let eng = Unmanaged<MPVPlayerEngine>.fromOpaque(userdata).takeUnretainedValue()
            eng.schedulePiPFrameRender()
        }, selfPtr)
    }

    private func loadStreamURL(_ url: URL, startPaused: Bool = false) {
        activeStreamURL = url
        let urlString = url.absoluteString
        logLock.lock()
        recentStartupLogs = []
        logLock.unlock()

        guard let ctx = self.mpv, !self.isDestroyed else { return }
        let status = self.sendCommandAsync(ctx: ctx, args: ["loadfile", urlString, "replace"])
        self.loadCmdStatus = status
        if status < 0 {
            let errStr = String(cString: mpv_error_string(status))
            self.isBuffering = false
            self.loadingStatusText = nil
            self.errorMessage = "Ошибка loadfile: \(errStr)"
            return
        }
        var pauseFlag: Int32 = startPaused ? 1 : 0
        mpv_set_property_async(ctx, 0, "pause", MPV_FORMAT_FLAG, &pauseFlag)
        drainEvents()
        updateNowPlayingInfo()
    }

    /// Called only if video takes > 5 seconds to load, showing clean fallback options.
    func refreshDiagnosticSnapshot(streamURL: URL) {
        guard !isFileLoaded else {
            diagnosticHint = nil
            return
        }
        drainEvents()
        let surfOK = attachedMetalLayer != nil ? "OK" : "WAIT"
        let mpvOK = mpv != nil ? "OK(\(mpvInitStatus))" : "NO(\(mpvInitStatus))"
        logLock.lock()
        let mpvTail = recentStartupLogs.suffix(3).joined(separator: "\n")
        logLock.unlock()

        var lines: [String] = [
            "surf:\(surfOK) mpv:\(mpvOK) vo:\(renderMode) cmd:\(loadCmdStatus) ev:\(drainedEventsCount) last:\(lastEventName)"
        ]
        if !mpvTail.isEmpty { lines.append(mpvTail) }
        diagnosticHint = lines.joined(separator: "\n")
    }

    private func probeStreamHead(url: URL) async -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 3.5
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                let len = http.expectedContentLength
                let mb = len > 0 ? String(format: "%.0fMB", Double(len) / 1_048_576.0) : "len=\(len)"
                return "HTTP \(http.statusCode) (\(mb))"
            }
            return "HTTP ok"
        } catch {
            return "ERR: \(error.localizedDescription)"
        }
    }

    func switchStream(url: URL, title: String, resumePosition: Double = 0) {
        currentTitle = title
        pendingResumePosition = resumePosition
        errorMessage = nil
        isBuffering = true
        loadingStatusText = "Загрузка видео…"
        isFileLoaded = false
        eofReached = false
        currentTime = resumePosition
        duration = 0
        cachedDuration = 0
        audioTracks = []
        subtitleTracks = []
        chapters = []
        lastMPVErrorLine = nil

        if mpv == nil {
            pendingURL = url
            return
        }
        loadStreamURL(url)
    }

    func shutdown() {
        startupWatchdogTask?.cancel()
        pipStartFallbackTask?.cancel()
        resizeReconfigTask?.cancel()
        pipStartPending = false
        isInSWPiPMode = false
        isPiPTransitioning = false
        if let pip = pipController, pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        }
        pipController = nil
        clearRemoteCommands()
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()

        destroyMPVInstanceSynchronously(markDestroyed: true)
        attachedPiPLayer?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Picture-in-Picture (Clean Instance Swap: Metal <-> Background-Safe Pooled SW Render!)

    private func setupPiPControllerIfNeeded(pipLayer: AVSampleBufferDisplayLayer) {
        if pipTimebase == nil {
            var tb: CMTimebase?
            if CMTimebaseCreateWithSourceClock(
                allocator: kCFAllocatorDefault,
                sourceClock: CMClock.hostTimeClock,
                timebaseOut: &tb
            ) == noErr, let tb {
                CMTimebaseSetTime(tb, time: .zero)
                CMTimebaseSetRate(tb, rate: 0.0)
                pipLayer.controlTimebase = tb
                self.pipTimebase = tb
            }
        }
        guard pipController == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: pipLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        self.pipController = controller
        self.isPiPSupported = true
    }

    private func syncPiPTimebase() {
        guard let tb = pipTimebase else { return }
        CMTimebaseSetTime(tb, time: CMTime(seconds: max(0, currentTime), preferredTimescale: 600))
        let rate: Double = (isPlaying && !isBuffering) ? adjustments.playbackSpeed : 0.0
        CMTimebaseSetRate(tb, rate: rate)
    }

    func togglePictureInPicture() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
            return
        }
        guard !isPiPTransitioning, isFileLoaded, activeStreamURL != nil else { return }
        startPictureInPictureBridge()
    }

    private func startPictureInPictureBridge() {
        guard let pip = pipController,
              let metalLayer = attachedMetalLayer,
              let pipLayer = attachedPiPLayer,
              let url = activeStreamURL else { return }

        isPiPTransitioning = true
        isInSWPiPMode = true
        pipStartPending = true

        // Snapshot live state BEFORE tearing down Metal mpv instance
        let resumePos = max(0, currentTime)
        let startPaused = isPausedRaw
        let keepAid = selectedAudioTrackId
        let keepSid = selectedSubtitleTrackId

        // Compute Retina-sharp PiP dimensions matching aspect ratio (864px wide for crisp iPad Retina PiP, never upscaling source)
        let aspect: Double = (videoWidth > 0 && videoHeight > 0) ? (Double(videoWidth) / Double(videoHeight)) : (16.0 / 9.0)
        let maxW = videoWidth > 0 ? min(videoWidth, 864) : 864
        let w = max(320, (maxW / 16) * 16)
        let h = max(180, min(640, (Int((Double(w) / aspect).rounded()) + 1) & ~1))

        // 1. Cleanly destroy Metal mpv instance (releases 100% of Vulkan/MoltenVK resources for iOS background safety!)
        destroyMPVInstanceSynchronously(markDestroyed: false)

        // 2. Make AVSampleBufferDisplayLayer visible & ready for PiP extraction
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pipLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        pipLayer.opacity = 1.0
        metalLayer.opacity = 0.0
        CATransaction.commit()

        // 3. Preserve exact tracks & playback state across the clean instance swap
        hasPendingTrackOverride = true
        pendingTrackOverrideAid = keepAid
        pendingTrackOverrideSid = keepSid
        pendingResumePosition = 0
        pendingStartOffset = resumePos
        pendingStartPaused = startPaused

        syncPiPTimebase()
        pip.invalidatePlaybackState()

        // 4. Create fresh libmpv instance born with vo=libmpv (MPV_RENDER_API_TYPE_SW)
        guard initializeMPVOnMainThread(
            metalLayer: metalLayer,
            overrideRenderMode: "sw",
            swWidth: Int32(w),
            swHeight: Int32(h),
            startOffset: resumePos,
            startPaused: startPaused
        ) else {
            teardownPiPBridgeAndRestoreMetal()
            return
        }

        loadStreamURL(url, startPaused: startPaused)

        // Safety timeout: if first SW frame does not arrive within 5s, cleanly restore Metal fullscreen
        pipStartFallbackTask?.cancel()
        pipStartFallbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.pipStartPending else { return }
                self.teardownPiPBridgeAndRestoreMetal()
            }
        }
    }

    private func teardownPiPBridgeAndRestoreMetal() {
        guard isInSWPiPMode || isPiPActive || isPiPTransitioning else { return }

        pipStartFallbackTask?.cancel()
        pipStartPending = false
        isInSWPiPMode = false
        isPiPActive = false
        isPiPTransitioning = false

        let resumePos = max(0, currentTime)
        let startPaused = isPausedRaw
        let keepAid = selectedAudioTrackId
        let keepSid = selectedSubtitleTrackId
        let url = activeStreamURL

        // 1. Cleanly destroy SW libmpv instance + render context
        destroyMPVInstanceSynchronously(markDestroyed: false)

        // 2. Restore Metal layer visibility & flush PiP layer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        attachedPiPLayer?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        attachedPiPLayer?.opacity = 0.001
        attachedMetalLayer?.opacity = 1.0
        CATransaction.commit()

        guard let metalLayer = attachedMetalLayer, let url else { return }

        // 3. Preserve exact tracks & timestamp and re-init hardware Metal mpv cleanly
        hasPendingTrackOverride = true
        pendingTrackOverrideAid = keepAid
        pendingTrackOverrideSid = keepSid
        pendingResumePosition = 0
        pendingStartOffset = resumePos
        pendingStartPaused = startPaused

        guard initializeMPVOnMainThread(
            metalLayer: metalLayer,
            overrideRenderMode: nil,
            startOffset: resumePos,
            startPaused: startPaused
        ) else { return }

        loadStreamURL(url, startPaused: startPaused)
    }

    nonisolated private func schedulePiPFrameRender() {
        guard isSWPiPRendering, !isDestroyed else { return }
        pipRenderLock.lock()
        let alreadyRunning = pipFrameInFlight
        pipNeedsRender = true
        if !alreadyRunning {
            pipFrameInFlight = true
        }
        pipRenderLock.unlock()

        guard !alreadyRunning else { return }
        pipRenderQueue.async { [weak self] in
            guard let self else { return }
            while true {
                self.pipRenderLock.lock()
                let shouldRun = self.pipNeedsRender && self.isSWPiPRendering && !self.isDestroyed
                self.pipNeedsRender = false
                if !shouldRun {
                    self.pipFrameInFlight = false
                    self.pipRenderLock.unlock()
                    return
                }
                self.pipRenderLock.unlock()

                self.renderSingleSWFrameToPiP()
            }
        }
    }

    nonisolated private func renderSingleSWFrameToPiP() {
        guard isSWPiPRendering, !isDestroyed, let rctx = swRenderCtx else { return }
        let flags = mpv_render_context_update(rctx)
        if (flags & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue)) == 0 {
            return
        }

        let w = Int(pipTargetWidth)
        let h = Int(pipTargetHeight)
        guard let pb = makePooledPixelBuffer(width: w, height: h) else { return }

        CVPixelBufferLockBaseAddress(pb, [])
        guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else {
            CVPixelBufferUnlockBaseAddress(pb, [])
            return
        }
        var stride = CVPixelBufferGetBytesPerRow(pb)
        var size: [Int32] = [Int32(w), Int32(h)]
        var blockForTargetTime: Int32 = 0
        let fmt = strdup("bgr0")

        let status: Int32 = size.withUnsafeMutableBytes { sizeBuf in
            withUnsafeMutableBytes(of: &stride) { strideBuf in
                withUnsafeMutableBytes(of: &blockForTargetTime) { blockBuf in
                    var rparams = [
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: sizeBuf.baseAddress),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: fmt),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: strideBuf.baseAddress),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: baseAddr),
                        mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: blockBuf.baseAddress),
                        mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                    ]
                    return mpv_render_context_render(rctx, &rparams)
                }
            }
        }
        if let fmt { free(fmt) }

        if status >= 0 {
            // Guarantee opaque alpha (0xFF) on every pixel (2 pixels at a time via UInt64 -> ~0.1ms on Apple Silicon!)
            let rowUInt64Count = stride / 8
            let pairsPerRow = w / 2
            let raw64 = baseAddr.assumingMemoryBound(to: UInt64.self)
            for row in 0..<h {
                let rowPtr = raw64.advanced(by: row * rowUInt64Count)
                for col in 0..<pairsPerRow {
                    rowPtr[col] |= 0xFF00_0000_FF00_0000
                }
            }
            if (w & 1) != 0 {
                let rowUInt32Count = stride / 4
                let raw32 = baseAddr.assumingMemoryBound(to: UInt32.self)
                for row in 0..<h {
                    raw32[row * rowUInt32Count + (w - 1)] |= 0xFF00_0000
                }
            }
        }

        CVPixelBufferUnlockBaseAddress(pb, [])
        guard status >= 0 else { return }

        // Tag Rec.709 color space so AVSampleBufferDisplayLayer renders accurate cinema contrast without lifting grain
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

        // Inform libmpv that the frame was presented so video timing runs smoothly at native FPS!
        mpv_render_context_report_swap(rctx)

        nonisolated(unsafe) let frameBuffer = pb
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isSWPiPRendering, let layer = self.attachedPiPLayer else { return }
            self.enqueuePixelBuffer(frameBuffer, to: layer)
            if self.pipStartPending {
                self.pipStartPending = false
                self.pipStartFallbackTask?.cancel()
                self.syncPiPTimebase()
                self.pipController?.invalidatePlaybackState()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self, self.isInSWPiPMode, let pip = self.pipController else { return }
                    if !pip.isPictureInPictureActive {
                        pip.startPictureInPicture()
                    }
                }
            }
        }
    }

    nonisolated private func ensurePixelBufferPool(width: Int, height: Int) -> CVPixelBufferPool? {
        poolLock.lock()
        defer { poolLock.unlock() }
        if let existing = pixelBufferPool, poolWidth == width, poolHeight == height {
            return existing
        }
        pixelBufferPool = nil
        let poolAttrs: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 4
        ]
        let pbAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferBytesPerRowAlignmentKey as String: 64,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pool: CVPixelBufferPool?
        if CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, pbAttrs as CFDictionary, &pool) == kCVReturnSuccess {
            pixelBufferPool = pool
            poolWidth = width
            poolHeight = height
        }
        return pixelBufferPool
    }

    nonisolated private func makePooledPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if let pool = ensurePixelBufferPool(width: width, height: height) {
            var pb: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess, let pb {
                return pb
            }
        }
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferBytesPerRowAlignmentKey as String: 64,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        return pb
    }

    private func enqueuePixelBuffer(_ pixelBuffer: CVPixelBuffer, to layer: AVSampleBufferDisplayLayer) {
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed {
            renderer.flush()
        }
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else { return }

        var timing = CMSampleTimingInfo(
            duration: CMTime.invalid,
            presentationTimeStamp: CMClock.hostTimeClock.time,
            decodeTimeStamp: CMTime.invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        if renderer.isReadyForMoreMediaData {
            renderer.enqueue(sampleBuffer)
        }
    }

    // MARK: - Transport Controls

    func togglePlayPause() {
        if eofReached {
            seek(to: 0)
            setPaused(false)
            return
        }
        setPaused(isPlaying)
    }

    func setPaused(_ paused: Bool) {
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            var flag: Int32 = paused ? 1 : 0
            mpv_set_property(ctx, "pause", MPV_FORMAT_FLAG, &flag)
        }
    }

    func seek(by deltaSeconds: Double) {
        let target = max(0, min(duration > 0 ? duration - 1 : currentTime + deltaSeconds, currentTime + deltaSeconds))
        currentTime = target
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            self.sendCommand(ctx: ctx, args: ["seek", String(format: "%.3f", deltaSeconds), "relative+keyframes"])
        }
        updateNowPlayingInfo()
        syncPiPTimebase()
        pipController?.invalidatePlaybackState()
    }

    func seek(to seconds: Double, exact: Bool = false) {
        let clamped = max(0, duration > 0 ? min(duration, seconds) : seconds)
        currentTime = clamped
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            self.sendCommand(ctx: ctx, args: ["seek", String(format: "%.3f", clamped), exact ? "absolute+exact" : "absolute"])
        }
        updateNowPlayingInfo()
        syncPiPTimebase()
        pipController?.invalidatePlaybackState()
    }

    func jumpToChapter(_ chapter: PlayerChapter) {
        seek(to: chapter.startTime, exact: false)
    }

    // MARK: - Track Selection

    func selectAudioTrack(_ id: Int) {
        selectedAudioTrackId = id
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(ctx, "aid", "\(id)")
        }
    }

    func selectSubtitleTrack(_ id: Int?) {
        selectedSubtitleTrackId = id
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(ctx, "sid", id.map(String.init) ?? "no")
        }
    }

    func selectSecondarySubtitleTrack(_ id: Int?) {
        selectedSecondarySubTrackId = id
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(ctx, "secondary-sid", id.map(String.init) ?? "no")
        }
    }

    // MARK: - Saved Audio & Subtitle Track Preference Matching

    private func effectivePreferredAudioLanguage() -> String? {
        if !currentTorrentKey.isEmpty, let choice = trackPreferences.perTorrent[currentTorrentKey], let lang = choice.audioLang {
            return lang
        }
        return trackPreferences.preferredAudioLang
    }

    private func effectiveSubtitlesDisabled() -> Bool {
        if !currentTorrentKey.isEmpty, let choice = trackPreferences.perTorrent[currentTorrentKey], let disabled = choice.subtitlesDisabled {
            return disabled
        }
        return trackPreferences.subtitlesDisabled
    }

    private func effectivePreferredSubtitleLanguage() -> String? {
        if !currentTorrentKey.isEmpty, let choice = trackPreferences.perTorrent[currentTorrentKey], let lang = choice.subtitleLang {
            return lang
        }
        return trackPreferences.preferredSubtitleLang
    }

    private func buildLanguagePriorityString(primary: String?, fallback: String) -> String {
        guard let p = primary?.lowercased(), !p.isEmpty else { return fallback }
        let aliases: [String]
        switch p {
        case "ru": aliases = ["ru", "rus"]
        case "en": aliases = ["en", "eng"]
        case "uk": aliases = ["uk", "ukr"]
        case "ja": aliases = ["ja", "jpn"]
        case "ko": aliases = ["ko", "kor"]
        case "fr": aliases = ["fr", "fre", "fra"]
        case "de": aliases = ["de", "ger", "deu"]
        case "es": aliases = ["es", "spa"]
        case "it": aliases = ["it", "ita"]
        default: aliases = [p]
        }
        return (aliases + [fallback]).joined(separator: ",")
    }

    private func applyTrackPreferencesOnLoad(audioTracks: [PlayerTrack], subtitleTracks: [PlayerTrack]) {
        // 0. Exact PiP <-> Metal restoration takes precedence over preferences
        if hasPendingTrackOverride {
            let aid = pendingTrackOverrideAid
            let sid = pendingTrackOverrideSid
            hasPendingTrackOverride = false
            pendingTrackOverrideAid = nil
            pendingTrackOverrideSid = nil
            if let aid, audioTracks.contains(where: { $0.id == aid }), selectedAudioTrackId != aid {
                selectAudioTrack(aid)
            }
            if let sid {
                if subtitleTracks.contains(where: { $0.id == sid }), selectedSubtitleTrackId != sid {
                    selectSubtitleTrack(sid)
                }
            } else if selectedSubtitleTrackId != nil {
                selectSubtitleTrack(nil)
            }
            return
        }

        let perTorrentChoice = currentTorrentKey.isEmpty ? nil : trackPreferences.perTorrent[currentTorrentKey]

        // 1. Audio track resolution (Per-torrent exact match -> Global language/title preference)
        if !audioTracks.isEmpty {
            var chosenAudioId: Int? = nil

            if let pt = perTorrentChoice {
                if let exactId = pt.audioTrackId,
                   let match = audioTracks.first(where: {
                       $0.id == exactId && (pt.audioLang == nil || $0.normalizedLanguage == pt.audioLang)
                   }) {
                    chosenAudioId = match.id
                } else if let title = pt.audioTitle?.lowercased(), !title.isEmpty,
                          let match = audioTracks.first(where: {
                              ($0.title?.lowercased() == title) && (pt.audioLang == nil || $0.normalizedLanguage == pt.audioLang)
                          }) {
                    chosenAudioId = match.id
                } else if let exactId = pt.audioTrackId, audioTracks.contains(where: { $0.id == exactId }) {
                    chosenAudioId = exactId
                } else if let lang = pt.audioLang,
                          let match = bestTrack(in: audioTracks, lang: lang, preferredTitle: pt.audioTitle) {
                    chosenAudioId = match.id
                }
            }

            if chosenAudioId == nil, let globalLang = trackPreferences.preferredAudioLang {
                chosenAudioId = bestTrack(
                    in: audioTracks,
                    lang: globalLang,
                    preferredTitle: trackPreferences.preferredAudioTitle
                )?.id
            }

            if let targetAid = chosenAudioId, targetAid != selectedAudioTrackId {
                selectAudioTrack(targetAid)
            }
        }

        // 2. Subtitle track resolution (Per-torrent exact match -> Global off / language preference)
        if let pt = perTorrentChoice, let ptDisabled = pt.subtitlesDisabled {
            if ptDisabled {
                if selectedSubtitleTrackId != nil { selectSubtitleTrack(nil) }
            } else {
                var chosenSubId: Int? = nil
                if let exactId = pt.subtitleTrackId,
                   let match = subtitleTracks.first(where: {
                       $0.id == exactId && (pt.subtitleLang == nil || $0.normalizedLanguage == pt.subtitleLang)
                   }) {
                    chosenSubId = match.id
                } else if let title = pt.subtitleTitle?.lowercased(), !title.isEmpty,
                          let match = subtitleTracks.first(where: {
                              ($0.title?.lowercased() == title) && (pt.subtitleLang == nil || $0.normalizedLanguage == pt.subtitleLang)
                          }) {
                    chosenSubId = match.id
                } else if let exactId = pt.subtitleTrackId, subtitleTracks.contains(where: { $0.id == exactId }) {
                    chosenSubId = exactId
                } else if let lang = pt.subtitleLang,
                          let match = bestTrack(in: subtitleTracks, lang: lang, preferredTitle: pt.subtitleTitle) {
                    chosenSubId = match.id
                }
                if let targetSid = chosenSubId, targetSid != selectedSubtitleTrackId {
                    selectSubtitleTrack(targetSid)
                }
            }
        } else if trackPreferences.subtitlesDisabled {
            // User explicitly turned off subtitles -> ALWAYS keep them off across all movies & series!
            if selectedSubtitleTrackId != nil {
                selectSubtitleTrack(nil)
            }
        } else if let globalSubLang = trackPreferences.preferredSubtitleLang {
            if let match = bestTrack(
                in: subtitleTracks,
                lang: globalSubLang,
                preferredTitle: trackPreferences.preferredSubtitleTitle
            ), match.id != selectedSubtitleTrackId {
                selectSubtitleTrack(match.id)
            }
        }
    }

    private func bestTrack(in tracks: [PlayerTrack], lang: String, preferredTitle: String?) -> PlayerTrack? {
        let sameLang = tracks.filter { $0.normalizedLanguage == lang }
        guard !sameLang.isEmpty else { return nil }
        if let title = preferredTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !title.isEmpty {
            if let exact = sameLang.first(where: { $0.title?.lowercased() == title }) {
                return exact
            }
            if let contains = sameLang.first(where: { ($0.title?.lowercased() ?? "").contains(title) }) {
                return contains
            }
        }
        // Prefer non-commentary, non-forced tracks
        if let clean = sameLang.first(where: {
            let t = $0.title?.lowercased() ?? ""
            return !$0.isForced && !t.contains("comment") && !t.contains("коммент")
        }) {
            return clean
        }
        return sameLang.first
    }

    // MARK: - Live Adjustments

    func setTemporarySpeed(_ speed: Double) {
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            var val = speed
            mpv_set_property(ctx, "speed", MPV_FORMAT_DOUBLE, &val)
        }
    }

    func applyAdjustments(_ adj: VideoAdjustments) {
        adjustments = adj
        mpvQueue.async { [weak self] in
            guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
            self.applyAdjustmentsLocked(ctx: ctx, adj: adj)
        }
        updateNowPlayingInfo()
    }

    func handleSurfaceBoundsChanged() {
        // Upstream MPVKit context_moltenvk.m returns VO_NOTIMPL in moltenvk_control and ONLY calls
        // ra_vk_ctx_resize(ctx, layer.drawableSize.w, h) inside moltenvk_reconfig() (via vo_reconfig2).
        // Hide stale corner frame during the ~90ms rotation settle, re-sync drawableSize, toggle vid
        // to trigger moltenvk_reconfig() -> ra_vk_ctx_resize(), then cleanly fade centered video back in!
        guard mpv != nil, !isDestroyed, !isSWPiPRendering, isFileLoaded else { return }
        resizeReconfigTask?.cancel()
        resizeReconfigTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.mpv != nil, !self.isDestroyed, !self.isSWPiPRendering, self.isFileLoaded else { return }
                if let metal = self.attachedMetalLayer {
                    let scale = metal.contentsScale > 0 ? metal.contentsScale : UIScreen.main.nativeScale
                    let px = CGSize(
                        width: max(2, floor(metal.bounds.width * scale)),
                        height: max(2, floor(metal.bounds.height * scale))
                    )
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    metal.drawableSize = px
                    CATransaction.commit()
                }
                let adj = self.adjustments
                let wasPaused = self.isPausedRaw
                self.mpvQueue.async { [weak self] in
                    guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
                    let currentVid = self.getStringProp(ctx, "vid") ?? "auto"
                    if currentVid != "no" {
                        mpv_set_property_string(ctx, "vid", "no")
                        usleep(18_000)
                        guard !self.isDestroyed else { return }
                        mpv_set_property_string(ctx, "vid", currentVid)
                    }
                    self.setDouble(ctx, "video-align-x", 0.0)
                    self.setDouble(ctx, "video-align-y", 0.0)
                    self.setDouble(ctx, "video-pan-x", 0.0)
                    self.setDouble(ctx, "video-pan-y", 0.0)
                    self.applyAdjustmentsLocked(ctx: ctx, adj: adj)
                    if wasPaused {
                        self.sendCommand(ctx: ctx, args: ["seek", "0", "relative+exact"])
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                        self?.revealMetalLayerAfterRotation()
                    }
                }
            }
        }
    }

    private func revealMetalLayerAfterRotation() {
        guard !isSWPiPRendering, let metal = attachedMetalLayer, metal.opacity < 0.99 else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        metal.opacity = 1.0
        CATransaction.commit()
    }

    func toggleFitFill() {
        var next = adjustments
        next.aspectMode = (next.aspectMode == .fill) ? .fit : .fill
        applyAdjustments(next)
    }

    // MARK: - Private MPV Helpers

    nonisolated private func applyAdjustmentsLocked(ctx: OpaquePointer, adj: VideoAdjustments) {
        switch adj.aspectMode {
        case .fit:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "no")
            setDouble(ctx, "panscan", 0.0)
        case .fill:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "no")
            setDouble(ctx, "panscan", 1.0)
        case .stretch:
            mpv_set_property_string(ctx, "keepaspect", "no")
            mpv_set_property_string(ctx, "video-aspect-override", "no")
            setDouble(ctx, "panscan", 0.0)
        case .ratio16_9:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "16:9")
            setDouble(ctx, "panscan", 0.0)
        case .ratio21_9:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "21:9")
            setDouble(ctx, "panscan", 0.0)
        case .ratio235:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "2.35")
            setDouble(ctx, "panscan", 0.0)
        case .ratio185:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "1.85")
            setDouble(ctx, "panscan", 0.0)
        case .ratio4_3:
            mpv_set_property_string(ctx, "keepaspect", "yes")
            mpv_set_property_string(ctx, "video-aspect-override", "4:3")
            setDouble(ctx, "panscan", 0.0)
        }

        setDouble(ctx, "video-zoom", adj.zoom)
        setDouble(ctx, "brightness", adj.brightness)
        setDouble(ctx, "contrast", adj.contrast)
        setDouble(ctx, "gamma", adj.gamma)
        setDouble(ctx, "saturation", adj.saturation)
        setDouble(ctx, "hue", adj.hue)
        setDouble(ctx, "sharpen", adj.sharpen)
        setDouble(ctx, "speed", adj.playbackSpeed)
        setDouble(ctx, "volume", adj.volumeBoost)
        setDouble(ctx, "audio-delay", adj.audioDelay)
        setDouble(ctx, "sub-delay", adj.subtitleDelay)
        setDouble(ctx, "sub-scale", adj.subtitleScale)

        var subPos = Int64(adj.subtitlePos)
        mpv_set_property(ctx, "sub-pos", MPV_FORMAT_INT64, &subPos)

        if !isSWPiPRendering {
            mpv_set_property_string(ctx, "hwdec", adj.hwdecEnabled ? "videotoolbox" : "no")
        }
        mpv_set_property_string(ctx, "deinterlace", adj.deinterlace ? "yes" : "no")
    }

    nonisolated private func setDouble(_ ctx: OpaquePointer, _ name: String, _ value: Double) {
        var v = value
        mpv_set_property(ctx, name, MPV_FORMAT_DOUBLE, &v)
    }

    nonisolated private func registerObservedProperties(ctx: OpaquePointer) {
        mpv_observe_property(ctx, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 3, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 4, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 5, "cache-buffering-state", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 6, "demuxer-cache-duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 7, "eof-reached", MPV_FORMAT_FLAG)
        mpv_observe_property(ctx, 8, "video-params/w", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 9, "video-params/h", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 10, "video-params/sig-peak", MPV_FORMAT_DOUBLE)
        mpv_observe_property(ctx, 11, "track-list/count", MPV_FORMAT_INT64)
        mpv_observe_property(ctx, 12, "aid", MPV_FORMAT_STRING)
        mpv_observe_property(ctx, 13, "sid", MPV_FORMAT_STRING)
        mpv_observe_property(ctx, 14, "secondary-sid", MPV_FORMAT_STRING)
    }

    @discardableResult
    nonisolated private func sendCommand(ctx: OpaquePointer, args: [String]) -> Int32 {
        let duped: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        var constPtrs: [UnsafePointer<CChar>?] = duped.map { $0.map { UnsafePointer($0) } } + [nil]
        defer {
            for ptr in duped where ptr != nil { free(ptr) }
        }
        return mpv_command(ctx, &constPtrs)
    }

    @discardableResult
    nonisolated private func sendCommandAsync(ctx: OpaquePointer, args: [String]) -> Int32 {
        let duped: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        var constPtrs: [UnsafePointer<CChar>?] = duped.map { $0.map { UnsafePointer($0) } } + [nil]
        defer {
            for ptr in duped where ptr != nil { free(ptr) }
        }
        return mpv_command_async(ctx, 0, &constPtrs)
    }

    // MARK: - Event Loop

    nonisolated private func drainEvents() {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            while let ctx = self.mpv, !self.isDestroyed {
                guard let eventPtr = mpv_wait_event(ctx, 0) else { break }
                let event = eventPtr.pointee
                if event.event_id == MPV_EVENT_NONE { break }
                self.drainedEventsCount += 1
                if event.event_id != MPV_EVENT_LOG_MESSAGE && event.event_id != MPV_EVENT_PROPERTY_CHANGE {
                    self.lastEventName = String(cString: mpv_event_name(event.event_id))
                }

                switch event.event_id {
                case MPV_EVENT_START_FILE:
                    DispatchQueue.main.async {
                        self.loadingStatusText = "Открытие видео…"
                    }

                case MPV_EVENT_FILE_LOADED:
                    mpv_request_log_messages(ctx, "warn")
                    mpv_set_property_string(ctx, "start", "none")
                    let (aud, sub, chaps, activeAid, activeSid, activeSecSid) = self.readTracksAndChaptersLocked(ctx: ctx)
                    DispatchQueue.main.async {
                        self.startupWatchdogTask?.cancel()
                        self.isFileLoaded = true
                        self.isPlaying = !self.isPausedRaw
                        self.isBuffering = false
                        self.loadingStatusText = nil
                        self.diagnosticHint = nil
                        self.audioTracks = aud
                        self.subtitleTracks = sub
                        self.chapters = chaps
                        self.selectedAudioTrackId = activeAid
                        self.selectedSubtitleTrackId = activeSid
                        self.selectedSecondarySubTrackId = activeSecSid
                        // Apply persisted audio & subtitle preferences (or exact PiP swap track IDs)
                        self.applyTrackPreferencesOnLoad(audioTracks: aud, subtitleTracks: sub)
                        // Apply saved picture/subtitle adjustments once stream is loaded
                        self.applyAdjustments(self.adjustments)
                        if self.pendingResumePosition > 5 {
                            let target = self.pendingResumePosition
                            self.pendingResumePosition = 0
                            self.seek(to: target)
                        }
                        self.updateNowPlayingInfo()
                        self.syncPiPTimebase()
                        self.pipController?.invalidatePlaybackState()
                    }

                case MPV_EVENT_VIDEO_RECONFIG:
                    DispatchQueue.main.async {
                        self.revealMetalLayerAfterRotation()
                    }

                case MPV_EVENT_PLAYBACK_RESTART:
                    DispatchQueue.main.async {
                        self.isBuffering = false
                        self.loadingStatusText = nil
                    }

                case MPV_EVENT_LOG_MESSAGE:
                    if let msgPtr = event.data?.assumingMemoryBound(to: mpv_event_log_message.self) {
                        let lvl = String(cString: msgPtr.pointee.level)
                        let pref = String(cString: msgPtr.pointee.prefix)
                        let text = String(cString: msgPtr.pointee.text).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            if lvl == "error" || lvl == "fatal" {
                                self.lastMPVErrorLine = "[\(pref)] \(text)"
                            }
                            if lvl == "error" || lvl == "fatal" || lvl == "warn"
                                || pref.contains("ffmpeg") || pref.contains("vo") || pref.contains("ao")
                                || pref.contains("stream") || pref.contains("cplayer") || pref.contains("demux") {
                                let line = "[\(pref)/\(lvl)] \(text)"
                                self.logLock.lock()
                                self.recentStartupLogs.append(line)
                                if self.recentStartupLogs.count > 14 {
                                    self.recentStartupLogs.removeFirst()
                                }
                                self.logLock.unlock()
                            }
                        }
                    }

                case MPV_EVENT_END_FILE:
                    if let endPtr = event.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                        let reason = endPtr.pointee.reason
                        let errCode = endPtr.pointee.error
                        let lastErr = self.lastMPVErrorLine
                        DispatchQueue.main.async {
                            if reason == MPV_END_FILE_REASON_ERROR {
                                let errStr = String(cString: mpv_error_string(errCode))
                                self.isBuffering = false
                                self.loadingStatusText = nil
                                self.errorMessage = lastErr != nil ? "\(errStr)\n\(lastErr!)" : errStr
                            } else if reason == MPV_END_FILE_REASON_EOF && !self.isFileLoaded {
                                self.isBuffering = false
                                self.loadingStatusText = nil
                                self.errorMessage = lastErr ?? "Поток закрылся до начала воспроизведения. Попробуйте другую раздачу."
                            }
                        }
                    }

                case MPV_EVENT_PROPERTY_CHANGE:
                    guard let propPtr = event.data?.assumingMemoryBound(to: mpv_event_property.self) else { continue }
                    let prop = propPtr.pointee
                    let name = String(cString: prop.name)
                    self.handlePropertyChangeLocked(ctx: ctx, name: name, prop: prop)

                case MPV_EVENT_SHUTDOWN:
                    return

                default:
                    break
                }
            }
        }
    }

    nonisolated private func handlePropertyChangeLocked(ctx: OpaquePointer, name: String, prop: mpv_event_property) {
        switch name {
        case "time-pos":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                let val = ptr.pointee
                DispatchQueue.main.async {
                    if abs(self.currentTime - val) >= 0.25 {
                        self.currentTime = val
                    }
                }
            }
        case "duration":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                let val = ptr.pointee
                self.durationSnapshot = val
                DispatchQueue.main.async {
                    self.duration = val
                    self.updateNowPlayingInfo()
                    self.pipController?.invalidatePlaybackState()
                }
            }
        case "pause":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                let paused = ptr.pointee != 0
                self.isPausedRaw = paused
                self.isPlayingSnapshot = !paused
                DispatchQueue.main.async {
                    self.isPlaying = self.isFileLoaded && !paused
                    self.updateNowPlayingInfo()
                    self.syncPiPTimebase()
                    self.pipController?.invalidatePlaybackState()
                }
            }
        case "paused-for-cache":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                let buffering = ptr.pointee != 0
                DispatchQueue.main.async {
                    self.isBuffering = buffering
                    self.loadingStatusText = buffering ? "Буферизация…" : nil
                }
            }
        case "cache-buffering-state":
            if prop.format == MPV_FORMAT_INT64, let ptr = prop.data?.assumingMemoryBound(to: Int64.self) {
                let pct = Int(ptr.pointee)
                DispatchQueue.main.async {
                    self.bufferPercent = pct
                    if self.isBuffering && pct > 0 && pct < 100 {
                        self.loadingStatusText = "Буферизация \(pct)%…"
                    }
                }
            }
        case "demuxer-cache-duration":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                let val = ptr.pointee
                DispatchQueue.main.async { self.cachedDuration = val }
            }
        case "eof-reached":
            if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data?.assumingMemoryBound(to: Int32.self) {
                let reached = ptr.pointee != 0
                DispatchQueue.main.async { self.eofReached = reached }
            }
        case "video-params/w":
            if prop.format == MPV_FORMAT_INT64, let ptr = prop.data?.assumingMemoryBound(to: Int64.self) {
                let w = Int(ptr.pointee)
                DispatchQueue.main.async { self.videoWidth = w }
            }
        case "video-params/h":
            if prop.format == MPV_FORMAT_INT64, let ptr = prop.data?.assumingMemoryBound(to: Int64.self) {
                let h = Int(ptr.pointee)
                DispatchQueue.main.async { self.videoHeight = h }
            }
        case "video-params/sig-peak":
            if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data?.assumingMemoryBound(to: Double.self) {
                let peak = ptr.pointee
                DispatchQueue.main.async { self.isHDRContent = peak > 1.0 }
            }
        case "track-list/count":
            let (aud, sub, chaps, activeAid, activeSid, activeSecSid) = readTracksAndChaptersLocked(ctx: ctx)
            DispatchQueue.main.async {
                self.audioTracks = aud
                self.subtitleTracks = sub
                if !chaps.isEmpty { self.chapters = chaps }
                self.selectedAudioTrackId = activeAid
                self.selectedSubtitleTrackId = activeSid
                self.selectedSecondarySubTrackId = activeSecSid
            }
        case "aid":
            let idVal = readTrackId(prop)
            DispatchQueue.main.async { self.selectedAudioTrackId = idVal }
        case "sid":
            let idVal = readTrackId(prop)
            DispatchQueue.main.async { self.selectedSubtitleTrackId = idVal }
        case "secondary-sid":
            let idVal = readTrackId(prop)
            DispatchQueue.main.async { self.selectedSecondarySubTrackId = idVal }
        default:
            break
        }
    }

    nonisolated private func readTrackId(_ prop: mpv_event_property) -> Int? {
        guard prop.format == MPV_FORMAT_STRING,
              let ptr = prop.data?.assumingMemoryBound(to: UnsafeMutablePointer<CChar>?.self),
              let cStr = ptr.pointee else { return nil }
        return Int(String(cString: cStr))
    }

    nonisolated private func getStringProp(_ ctx: OpaquePointer, _ name: String) -> String? {
        guard let cStr = mpv_get_property_string(ctx, name) else { return nil }
        defer { mpv_free(cStr) }
        return String(cString: cStr)
    }

    nonisolated private func getIntProp(_ ctx: OpaquePointer, _ name: String) -> Int? {
        var val: Int64 = 0
        guard mpv_get_property(ctx, name, MPV_FORMAT_INT64, &val) >= 0 else { return nil }
        return Int(val)
    }

    nonisolated private func getBoolProp(_ ctx: OpaquePointer, _ name: String) -> Bool {
        var val: Int32 = 0
        guard mpv_get_property(ctx, name, MPV_FORMAT_FLAG, &val) >= 0 else { return false }
        return val != 0
    }

    nonisolated private func getDoubleProp(_ ctx: OpaquePointer, _ name: String) -> Double? {
        var val: Double = 0
        guard mpv_get_property(ctx, name, MPV_FORMAT_DOUBLE, &val) >= 0 else { return nil }
        return val
    }

    nonisolated private func readTracksAndChaptersLocked(ctx: OpaquePointer) -> ([PlayerTrack], [PlayerTrack], [PlayerChapter], Int?, Int?, Int?) {
        var aud: [PlayerTrack] = []
        var sub: [PlayerTrack] = []
        var activeAid: Int? = getStringProp(ctx, "aid").flatMap(Int.init)
        var activeSid: Int? = getStringProp(ctx, "sid").flatMap(Int.init)
        let activeSecSid: Int? = getStringProp(ctx, "secondary-sid").flatMap(Int.init)

        let count = getIntProp(ctx, "track-list/count") ?? 0
        for i in 0..<count {
            let prefix = "track-list/\(i)"
            guard let typeStr = getStringProp(ctx, "\(prefix)/type"),
                  let id = getIntProp(ctx, "\(prefix)/id") else { continue }

            let title = getStringProp(ctx, "\(prefix)/title")
            let lang = getStringProp(ctx, "\(prefix)/lang")
            let codec = getStringProp(ctx, "\(prefix)/codec")
            let channels = getIntProp(ctx, "\(prefix)/demux-channel-count")
            let isDefault = getBoolProp(ctx, "\(prefix)/default")
            let isForced = getBoolProp(ctx, "\(prefix)/forced")
            let isExternal = getBoolProp(ctx, "\(prefix)/external")
            let isSelected = getBoolProp(ctx, "\(prefix)/selected")

            if typeStr == "audio" {
                aud.append(PlayerTrack(id: id, kind: .audio, title: title, lang: lang, codec: codec, channels: channels, isDefault: isDefault, isForced: isForced, isExternal: isExternal))
                if isSelected { activeAid = id }
            } else if typeStr == "sub" {
                sub.append(PlayerTrack(id: id, kind: .subtitle, title: title, lang: lang, codec: codec, channels: nil, isDefault: isDefault, isForced: isForced, isExternal: isExternal))
                if isSelected && activeSid == nil { activeSid = id }
            }
        }

        var chaps: [PlayerChapter] = []
        let chapCount = getIntProp(ctx, "chapter-list/count") ?? 0
        for i in 0..<chapCount {
            let title = getStringProp(ctx, "chapter-list/\(i)/title") ?? "Глава \(i + 1)"
            let time = getDoubleProp(ctx, "chapter-list/\(i)/time") ?? 0
            chaps.append(PlayerChapter(id: i, title: title, startTime: time))
        }

        return (aud, sub, chaps, activeAid, activeSid, activeSecSid)
    }

    // MARK: - Audio Session (FIXED: no invalid .playback options!), AirPods & Background Lifecycle

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // IMPORTANT: .playback implicitly enables AirPlay & Bluetooth A2DP!
            // Passing .allowAirPlay / .allowBluetoothA2DP throws OSStatus -50 (paramErr) and breaks audio startup.
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Fallback without mode if needed
            try? session.setCategory(.playback)
            try? session.setActive(true)
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.setPaused(false) }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.setPaused(true) }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seek(by: Double(self.seekStep))
            }
            return .success
        }
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seek(by: -Double(self.seekStep))
            }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func clearRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? adjustments.playbackSpeed : 0.0
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func observeSystemNotifications() {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard let info = note.userInfo,
                      let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
                if type == .began {
                    Task { @MainActor in self?.setPaused(true) }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                guard let info = note.userInfo,
                      let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal) else { return }
                if reason == .oldDeviceUnavailable {
                    Task { @MainActor in self?.setPaused(true) }
                }
            }
        )
        // Prevent iOS Metal background crash when backgrounded WITHOUT PiP
        observers.append(
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.isPiPActive && !self.isSWPiPRendering else { return }
                    self.setPaused(true)
                    self.mpvQueue.async { [weak self] in
                        guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
                        mpv_set_property_string(ctx, "vid", "no")
                    }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.isPiPActive && !self.isSWPiPRendering else { return }
                    self.mpvQueue.async { [weak self] in
                        guard let self, let ctx = self.mpv, !self.isDestroyed else { return }
                        mpv_set_property_string(ctx, "vid", "auto")
                    }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.isFileLoaded, !self.isSWPiPRendering else { return }
                    self.handleSurfaceBoundsChanged()
                }
            }
        )
    }
}

// MARK: - AVPictureInPictureControllerDelegate & SampleBufferPlaybackDelegate

extension MPVPlayerEngine: AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.isPiPTransitioning = false
            self.syncPiPTimebase()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.isPiPTransitioning = false
            self.syncPiPTimebase()
            pictureInPictureController.invalidatePlaybackState()
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.teardownPiPBridgeAndRestoreMetal()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.teardownPiPBridgeAndRestoreMetal()
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // Let iOS smoothly animate the PiP window back into pipDisplayLayer first;
        // Metal is cleanly restored immediately afterward in pictureInPictureControllerDidStopPictureInPicture!
        Task { @MainActor in
            completionHandler(true)
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor in
            self.setPaused(!playing)
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        let dur = durationSnapshot
        if dur > 1 {
            return CMTimeRange(start: .zero, duration: CMTime(seconds: dur, preferredTimescale: 600))
        }
        return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        return !isPlayingSnapshot
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        let reqW = Int(newRenderSize.width)
        guard reqW > 0 else { return }
        Task { @MainActor in
            guard self.isInSWPiPMode else { return }
            let aspect: Double = (self.videoWidth > 0 && self.videoHeight > 0)
                ? (Double(self.videoWidth) / Double(self.videoHeight))
                : (16.0 / 9.0)
            let sourceCap = self.videoWidth > 0 ? min(self.videoWidth, 960) : 960
            // Keep Retina crispness (at least 640px wide, up to 960px when enlarged on iPad)
            let desiredW = min(sourceCap, max(640, reqW))
            let alignedW = max(320, (desiredW / 16) * 16)
            let alignedH = max(180, min(720, (Int((Double(alignedW) / aspect).rounded()) + 1) & ~1))
            if abs(Int(self.pipTargetWidth) - alignedW) >= 32 {
                self.pipTargetWidth = Int32(alignedW)
                self.pipTargetHeight = Int32(alignedH)
            }
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        let secs = CMTimeGetSeconds(skipInterval)
        Task { @MainActor in
            self.seek(by: secs)
            completionHandler()
        }
    }
}

// MARK: - SwiftUI Bridge (UIViewRepresentable -> Reliable didMoveToWindow + layoutSubviews)

struct MPVMetalVideoSurface: UIViewRepresentable {
    let engine: MPVPlayerEngine

    func makeUIView(context: Context) -> MPVSurfaceView {
        let view = MPVSurfaceView(frame: .zero)
        view.onSurfaceReady = { [weak engine] metal, pip in
            engine?.attachSurfaceAndStartIfPending(metalLayer: metal, pipLayer: pip)
        }
        view.onBoundsChanged = { [weak engine] _ in
            engine?.handleSurfaceBoundsChanged()
        }
        return view
    }

    func updateUIView(_ uiView: MPVSurfaceView, context: Context) {
        uiView.onSurfaceReady = { [weak engine] metal, pip in
            engine?.attachSurfaceAndStartIfPending(metalLayer: metal, pipLayer: pip)
        }
        uiView.onBoundsChanged = { [weak engine] _ in
            engine?.handleSurfaceBoundsChanged()
        }
        uiView.updateLayerGeometry()
    }
}
