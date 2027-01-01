import SwiftUI

enum NavTab: String, CaseIterable, Identifiable {
    case search = "Поиск"
    case bookmarks = "Закладки"
    case settings = "Настройки"

    var id: String { rawValue }

    func localizedTitle(_ lang: AppLanguage) -> String {
        switch self {
        case .search: return L10n.t("Поиск", "Search", lang: lang)
        case .bookmarks: return L10n.t("Закладки", "Bookmarks", lang: lang)
        case .settings: return L10n.t("Настройки", "Settings", lang: lang)
        }
    }

    var systemImage: String {
        switch self {
        case .search: return "magnifyingglass"
        case .bookmarks: return "bookmark"
        case .settings: return "gearshape"
        }
    }

    static var mainTabs: [NavTab] { [.search, .bookmarks] }
}

struct MainView: View {
    @EnvironmentObject private var store: AppStore

    @Binding var activeTab: NavTab
    @Binding var searchFocusTrigger: Int
    @State private var selectedMedia: MediaItem? = nil
    @Namespace private var navNamespace

    var body: some View {
        ZStack(alignment: .top) {
            // Pure full-bleed cinema content layer
            contentLayer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.bg)

            // Floating Liquid Glass Navigation Chrome:
            // Dead-center on Home/Tabs; slides cleanly to the left next to Back when viewing a Movie/Series!
            floatingTopBar
                .padding(.top, 12)
                .padding(.horizontal, 20)
                .animation(.spring(response: 0.36, dampingFraction: 0.86), value: selectedMedia != nil)

            // Floating Liquid Glass Streaming Progress / Toast at bottom
            VStack {
                Spacer()
                if let status = store.streamingStatus {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text(status)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .liquidGlassCapsule()
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 8)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let toast = store.toast {
                    HStack(spacing: 9) {
                        Image(systemName: toast.systemImage)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(toast.isError ? Theme.coral : Theme.mint)
                        Text(toast.text)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .liquidGlassCapsule()
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: activeTab) { _, _ in
            selectedMedia = nil
        }
        .onChange(of: searchFocusTrigger) { _, _ in
            activeTab = .search
            selectedMedia = nil
        }
    }

    // MARK: - Floating Liquid Glass Top Chrome

    private var floatingTopBar: some View {
        let isDetailOpen = (selectedMedia != nil)

        return ZStack {
            // Nav pill: mathematically centered on home, shifts left beside Back button on detail!
            HStack(spacing: 10) {
                if isDetailOpen {
                    Color.clear.frame(width: 78, height: 1)

                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            selectedMedia = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(L10n.t("Назад", "Back", lang: store.settings.language))
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8.5)
                        .liquidGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else {
                    Spacer(minLength: 0)
                }

                segmentedNavCapsule

                Spacer(minLength: 0)
            }

            // Right-pinned Settings glass circle
            HStack {
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        activeTab = .settings
                        selectedMedia = nil
                    }
                } label: {
                    Image(systemName: activeTab == .settings ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(activeTab == .settings ? .white : Theme.textSecondary)
                        .frame(width: 36, height: 36)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
                .help(L10n.t("Настройки (⌘,)", "Settings (⌘,)", lang: store.settings.language))
            }
        }
    }

    private var segmentedNavCapsule: some View {
        LiquidGlassGroup(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(NavTab.mainTabs) { tab in
                    let isSelected = (activeTab == tab && selectedMedia == nil)
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            activeTab = tab
                            selectedMedia = nil
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(tab.localizedTitle(store.settings.language))
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? .white : Theme.textSecondary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 7.5)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.white.opacity(0.18))
                                    .matchedGeometryEffect(id: "activeNavPill", in: navNamespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .liquidGlassCapsule()
        }
    }

    // MARK: - Content Layer

    @ViewBuilder
    private var contentLayer: some View {
        if let media = selectedMedia {
            DetailView(item: media)
                .id(media.uniqueKey)
                .transition(.opacity)
        } else {
            switch activeTab {
            case .search:
                SearchView(searchFocusTrigger: $searchFocusTrigger) { media in
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                        selectedMedia = media
                    }
                }
            case .bookmarks:
                BookmarksView { media in
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                        selectedMedia = media
                    }
                }
            case .settings:
                SettingsView()
            }
        }
    }
}
