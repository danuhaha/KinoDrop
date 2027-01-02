import SwiftUI
import UIKit

enum NavTab: String, CaseIterable, Identifiable {
    case search = "Поиск"
    case bookmarks = "Закладки"
    case settings = "Настройки"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .search: return "magnifyingglass"
        case .bookmarks: return "bookmark"
        case .settings: return "gearshape"
        }
    }

    static var iPadMainTabs: [NavTab] { [.search, .bookmarks] }
}

// MARK: - Window-Level Left-Edge Interactive Swipe-Back Gesture (Zero Tap Blocking, Zero ScrollView Conflicts!)

private struct WindowEdgeSwipeBackGesture: UIViewRepresentable {
    var isEnabled: Bool
    var edgeWidth: CGFloat = 40
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: InstallerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.panGesture?.isEnabled = isEnabled
    }

    static func dismantleUIView(_ uiView: InstallerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class InstallerView: UIView {
        weak var coordinator: Coordinator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let win = window {
                coordinator?.attach(to: win)
            } else {
                coordinator?.detach()
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: WindowEdgeSwipeBackGesture
        weak var attachedWindow: UIWindow?
        var panGesture: UIPanGestureRecognizer?

        init(parent: WindowEdgeSwipeBackGesture) {
            self.parent = parent
        }

        func attach(to window: UIWindow) {
            if attachedWindow === window, panGesture != nil { return }
            detach()
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = true
            pan.maximumNumberOfTouches = 1
            pan.isEnabled = parent.isEnabled
            window.addGestureRecognizer(pan)
            self.attachedWindow = window
            self.panGesture = pan
        }

        func detach() {
            if let pan = panGesture, let win = attachedWindow {
                win.removeGestureRecognizer(pan)
            }
            panGesture = nil
            attachedWindow = nil
        }

        private func hasPresentedModal(in window: UIWindow) -> Bool {
            window.rootViewController?.presentedViewController != nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let win = attachedWindow,
                  !hasPresentedModal(in: win) else {
                return false
            }
            let loc = pan.location(in: win)
            let vel = pan.velocity(in: win)
            return loc.x <= parent.edgeWidth && vel.x > 0 && vel.x > abs(vel.y) * 1.25
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard parent.isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let win = attachedWindow,
                  !hasPresentedModal(in: win),
                  otherGestureRecognizer is UIPanGestureRecognizer else {
                return false
            }
            let loc = pan.location(in: win)
            return loc.x <= parent.edgeWidth
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let win = attachedWindow else { return }
            let tx = max(0, pan.translation(in: win).x)
            let vx = pan.velocity(in: win).x

            switch pan.state {
            case .began, .changed:
                parent.onChanged(tx)
            case .ended, .cancelled, .failed:
                parent.onEnded(tx, vx)
            default:
                break
            }
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var activeTab: NavTab = .search
    @State private var selectedMedia: MediaItem? = nil
    @State private var detailSwipeOffset: CGFloat = 0
    @State private var isIPhoneSearchFocused: Bool = false
    @State private var searchFocusTrigger = UUID()
    @State private var showIPhoneSettingsSheet: Bool = false

    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        GeometryReader { geo in
            let screenW = max(1, geo.size.width)
            let swipeProgress = max(0, min(1, detailSwipeOffset / screenW))

            ZStack {
                // 1. Root tab layer stays mounted underneath DetailView -> preserves search query, scroll & enables true iOS parallax swipe-back!
                rootTabLayer
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.bg.ignoresSafeArea())
                    .offset(x: selectedMedia != nil ? -screenW * 0.22 * (1 - swipeProgress) : 0)
                    .opacity(selectedMedia != nil ? (0.45 + 0.55 * swipeProgress) : 1.0)
                    .allowsHitTesting(selectedMedia == nil)

                // 2. Detail layer with interactive left-edge swipe back on BOTH iPhone & iPad!
                if let media = selectedMedia {
                    DetailView(item: media)
                        .id(media.uniqueKey)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.bg.ignoresSafeArea())
                        .background(
                            WindowEdgeSwipeBackGesture(
                                isEnabled: true,
                                edgeWidth: 40,
                                onChanged: { tx in
                                    detailSwipeOffset = tx
                                },
                                onEnded: { tx, vx in
                                    let shouldPop = tx > screenW * 0.28 || vx > 450
                                    if shouldPop {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                                            detailSwipeOffset = screenW
                                        }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                                            var txNoAnim = Transaction()
                                            txNoAnim.disablesAnimations = true
                                            withTransaction(txNoAnim) {
                                                selectedMedia = nil
                                                detailSwipeOffset = 0
                                            }
                                        }
                                    } else {
                                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                            detailSwipeOffset = 0
                                        }
                                    }
                                }
                            )
                        )
                        .offset(x: detailSwipeOffset)
                        .shadow(color: .black.opacity(detailSwipeOffset > 0 ? 0.55 : 0), radius: 22, x: -8)
                        .transition(.move(edge: .trailing))
                        .zIndex(2)
                }

                // 3. Adaptive Navigation Chrome:
                // - iPad (.regular): Classic floating top bar ([Поиск | Закладки] centered + [⚙] top-right + Back on Detail)
                // - iPhone (.compact): Native iOS 26 TabView with Tab(role: .search) + Back button on Detail
                VStack(spacing: 0) {
                    if !isCompact {
                        iPadTopBar(swipeProgress: swipeProgress)
                            .padding(.top, 10)
                            .padding(.horizontal, 22)
                            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: selectedMedia != nil)
                    } else if selectedMedia != nil {
                        detailTopBackBar
                            .padding(.top, 8)
                            .padding(.horizontal, 16)
                            .offset(x: detailSwipeOffset)
                            .opacity(1 - swipeProgress * 0.85)
                    } else {
                        // iPhone top-right floating Liquid Glass Settings button (aligned pixel-for-pixel with SearchBar!)
                        HStack {
                            Spacer()
                            Button {
                                showIPhoneSettingsSheet = true
                            } label: {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 15.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 44, height: 44)
                                    .liquidGlassCircle(interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                        .opacity(isIPhoneSearchFocused ? 0 : 1)
                        .allowsHitTesting(!isIPhoneSearchFocused)
                        .animation(.easeOut(duration: 0.18), value: isIPhoneSearchFocused)
                    }

                    Spacer()

                    // Floating Streaming Progress / Toast
                    if let status = store.streamingStatus {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                            Text(status)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .liquidGlassCapsule()
                        .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
                        .padding(.horizontal, 20)
                        .padding(.bottom, toastBottomPadding)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if let toast = store.toast {
                        HStack(spacing: 8) {
                            Image(systemName: toast.systemImage)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(toast.isError ? Theme.coral : Theme.mint)
                            Text(toast.text)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(3)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .liquidGlassCapsule()
                        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
                        .padding(.horizontal, 20)
                        .padding(.bottom, toastBottomPadding)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .zIndex(3)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showIPhoneSettingsSheet) {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $store.activePlayback) { session in
            NativePlayerView(
                session: session,
                initialAdjustments: store.settings.playerAdjustments,
                seekStepSeconds: store.settings.seekStepSeconds
            )
            .environmentObject(store)
        }
    }

    private var toastBottomPadding: CGFloat {
        if !isCompact || selectedMedia != nil { return 24 }
        return 84
    }

    // MARK: - iPad Floating Top Bar ([Поиск | Закладки] Centered + [⚙] Top-Right)

    private func iPadTopBar(swipeProgress: CGFloat) -> some View {
        let isDetailOpen = (selectedMedia != nil)

        return ZStack {
            HStack(spacing: 10) {
                if isDetailOpen {
                    Button {
                        popDetailView()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Назад")
                                .font(.system(size: 13.5, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .opacity(1 - swipeProgress * 0.85)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else {
                    Spacer(minLength: 0)
                }

                IPadDraggableLiquidGlassBar(
                    tabs: NavTab.iPadMainTabs,
                    selectedTab: selectedMedia == nil ? activeTab : nil,
                    onSelect: { tab in
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            activeTab = tab
                            selectedMedia = nil
                            detailSwipeOffset = 0
                        }
                    }
                )

                Spacer(minLength: 0)
            }

            HStack {
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        activeTab = .settings
                        selectedMedia = nil
                        detailSwipeOffset = 0
                    }
                } label: {
                    Image(systemName: activeTab == .settings ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(activeTab == .settings ? .white : Theme.textSecondary)
                        .frame(width: 40, height: 40)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - iPhone Detail Back Bar

    private var detailTopBackBar: some View {
        HStack {
            Button {
                popDetailView()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Назад")
                        .font(.system(size: 13.5, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .liquidGlassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    // MARK: - Root Tab Layer (iPhone: Native iOS 26 Tab(role: .search) | iPad: Clean Full-Width Tabs under iPadTopBar)

    @ViewBuilder
    private var rootTabLayer: some View {
        if isCompact {
            TabView(selection: $activeTab) {
                Tab(NavTab.bookmarks.rawValue, systemImage: NavTab.bookmarks.systemImage, value: NavTab.bookmarks) {
                    BookmarksView { media in pushDetailView(media) }
                }

                Tab(NavTab.search.rawValue, systemImage: NavTab.search.systemImage, value: NavTab.search, role: .search) {
                    SearchView(
                        onSelectMedia: { media in pushDetailView(media) },
                        isSearchFocusedOut: $isIPhoneSearchFocused,
                        focusRequestTrigger: searchFocusTrigger
                    )
                    .background(
                        TabBarReselectObserver(isSearchTabActive: activeTab == .search) {
                            searchFocusTrigger = UUID()
                        }
                    )
                }
            }
            .tint(.white)
        } else {
            switch activeTab {
            case .search:
                SearchView(onSelectMedia: { media in pushDetailView(media) })
            case .bookmarks:
                BookmarksView { media in pushDetailView(media) }
            case .settings:
                SettingsView()
            }
        }
    }

    private func pushDetailView(_ media: MediaItem) {
        detailSwipeOffset = 0
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            selectedMedia = media
        }
    }

    private func popDetailView() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            selectedMedia = nil
            detailSwipeOffset = 0
        }
    }
}

// MARK: - Native UITabBar Second-Tap Detector (Re-tapping already-selected Search tab focuses the SearchBar!)

private struct TabBarReselectObserver: UIViewRepresentable {
    var isSearchTabActive: Bool
    var onReselectSearch: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        context.coordinator.parent = self
        uiView.attachIfPossible()
    }

    static func dismantleUIView(_ uiView: ObserverView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ObserverView: UIView {
        weak var coordinator: Coordinator?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                attachIfPossible()
            } else {
                coordinator?.detach()
            }
        }

        func attachIfPossible() {
            guard let tabBar = findTabBar() else { return }
            coordinator?.attach(to: tabBar)
        }

        private func findTabBar() -> UITabBar? {
            var responder: UIResponder? = self
            while let r = responder {
                if let tbc = r as? UITabBarController {
                    return tbc.tabBar
                }
                responder = r.next
            }
            return nil
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TabBarReselectObserver
        weak var attachedTabBar: UITabBar?
        var tapGesture: UITapGestureRecognizer?

        init(parent: TabBarReselectObserver) {
            self.parent = parent
        }

        func attach(to tabBar: UITabBar) {
            if attachedTabBar === tabBar, tapGesture != nil { return }
            detach()
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            tabBar.addGestureRecognizer(tap)
            self.attachedTabBar = tabBar
            self.tapGesture = tap
        }

        func detach() {
            if let tap = tapGesture, let bar = attachedTabBar {
                bar.removeGestureRecognizer(tap)
            }
            tapGesture = nil
            attachedTabBar = nil
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handleTap(_ tap: UITapGestureRecognizer) {
            guard parent.isSearchTabActive, let bar = attachedTabBar else { return }
            let loc = tap.location(in: bar)
            // Detached Search tab sits on the right side of the UITabBar
            if loc.x >= bar.bounds.width * 0.58 {
                parent.onReselectSearch()
            }
        }
    }
}

// MARK: - iPad Draggable Liquid Glass Top Pill ([Поиск | Закладки] with Apple-Style Magnifying Droplet!)

private struct IPadDraggableLiquidGlassBar: View {
    let tabs: [NavTab]
    let selectedTab: NavTab?
    let onSelect: (NavTab) -> Void

    @State private var isDragging = false
    @State private var dragCenterX: CGFloat? = nil
    @State private var hoveredIndex: Int? = nil

    private let inset: CGFloat = 4
    private let selectionHaptic = UISelectionFeedbackGenerator()

    private var selectedIndex: Int? {
        guard let selectedTab else { return nil }
        return tabs.firstIndex(of: selectedTab)
    }

    private var activeIndex: Int? {
        hoveredIndex ?? selectedIndex
    }

    var body: some View {
        GeometryReader { geo in
            let count = max(1, tabs.count)
            let innerW = max(1, geo.size.width - inset * 2)
            let pillW = innerW / CGFloat(count)
            let pillH = max(1, geo.size.height - inset * 2)

            let pillCenterX: CGFloat? = {
                if let dragX = dragCenterX {
                    return max(pillW * 0.5, min(innerW - pillW * 0.5, dragX))
                }
                if let idx = selectedIndex {
                    return pillW * (CGFloat(idx) + 0.5)
                }
                return nil
            }()

            ZStack(alignment: .leading) {
                if let cx = pillCenterX, !isDragging {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: pillW, height: pillH)
                        .offset(x: inset + cx - pillW * 0.5)
                        .animation(.spring(response: 0.34, dampingFraction: 0.80), value: cx)
                }

                HStack(spacing: 0) {
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                        let isLit = (activeIndex == idx)
                        let iconName: String = {
                            if tab == .bookmarks && isLit { return "bookmark.fill" }
                            return tab.systemImage
                        }()
                        HStack(spacing: 6) {
                            Image(systemName: iconName)
                                .font(.system(size: 13, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 13.5, weight: isLit ? .semibold : .medium))
                        }
                        .foregroundStyle(isLit ? .white : Theme.textSecondary)
                        .frame(width: pillW, height: pillH)
                        .scaleEffect(isDragging && isLit ? 1.07 : 1.0)
                        .animation(.spring(response: 0.22, dampingFraction: 0.76), value: isLit)
                    }
                }
                .padding(.horizontal, inset)

                if let cx = pillCenterX, isDragging {
                    magnifyingDropletLens
                        .frame(width: pillW, height: pillH)
                        .scaleEffect(x: 1.15, y: 1.24)
                        .offset(x: inset + cx - pillW * 0.5)
                        .allowsHitTesting(false)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                        .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.84), value: cx)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let localX = value.location.x - inset
                        let idx = max(0, min(count - 1, Int(localX / pillW)))
                        if !isDragging {
                            selectionHaptic.prepare()
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                                isDragging = true
                            }
                        }
                        dragCenterX = localX
                        if hoveredIndex != idx {
                            hoveredIndex = idx
                            selectionHaptic.selectionChanged()
                        }
                    }
                    .onEnded { value in
                        let localX = value.location.x - inset
                        let idx = max(0, min(count - 1, Int(localX / pillW)))
                        let targetTab = tabs[idx]
                        let moved = abs(value.translation.width) > 4

                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            isDragging = false
                            dragCenterX = nil
                            hoveredIndex = nil
                        }

                        if targetTab != selectedTab {
                            if !moved { selectionHaptic.selectionChanged() }
                            onSelect(targetTab)
                        }
                    }
            )
        }
        .frame(width: 236, height: 44)
        .liquidGlassCapsule(interactive: false)
    }

    @ViewBuilder
    private var magnifyingDropletLens: some View {
        let rim = Capsule()
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.65),
                        Color.white.opacity(0.12),
                        Color.white.opacity(0.35)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.0
            )
            .shadow(color: Color.black.opacity(0.28), radius: 12, y: 4)

        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(.clear, in: Capsule())
                .overlay(rim)
        } else {
            Color.white.opacity(0.14)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(rim)
        }
    }
}
