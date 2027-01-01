import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var parserTestStatus: String?
    @State private var parserTestOK = false
    @State private var isTestingParser = false

    @State private var tmdbTestStatus: String?
    @State private var tmdbTestOK = false
    @State private var isTestingTMDB = false

    @State private var torrTestStatus: String?
    @State private var torrTestOK = false
    @State private var isTestingTorr = false
    @State private var showGuide = false

    var body: some View {
        if showGuide {
            GuideView {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showGuide = false
                }
            }
        } else {
            settingsBody
        }
    }

    private var lang: AppLanguage { store.settings.language }

    private var settingsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L10n.t("Настройки", "Settings", lang: lang))
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)

                // Language selector card right at the top
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text(L10n.t("Язык интерфейса и каталога", "Language (UI & Catalog)", lang: lang))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Picker("", selection: $store.settings.language) {
                        ForEach(AppLanguage.allCases) { l in
                            Text(l.displayName).tag(l)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))

                // 0. VPN Guide button
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showGuide = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "network")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text(L10n.t("Инструкция по VPN", "VPN & Torrents Guide", lang: lang))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                // 1. Online Streaming (TorrServer + Video Player)
                onlineStreamingCard

                // 2. Torrent Client
                torrentClientCard

                // 3. Torrent Parser
                parserCard

                // 4. TMDB Catalog
                tmdbCard
            }
            .padding(.horizontal, 36)
            .padding(.top, 82)
            .padding(.bottom, 52)
            .frame(maxWidth: 800, alignment: .leading)
        }
        .background(Theme.bg)
    }

    // MARK: - Cards

    private var onlineStreamingCard: some View {
        settingsCard(title: L10n.t("Онлайн-просмотр", "Online Streaming", lang: lang), icon: "play.tv") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.t("Режим TorrServer", "TorrServer Mode", lang: lang))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Picker("", selection: $store.settings.torrServerMode) {
                        ForEach(TorrServerMode.allCases, id: \.self) { m in
                            Text(m.shortTitle(for: lang)).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }

                if store.settings.torrServerMode == .remote {
                    labeledField(L10n.t("URL сервера", "Server URL", lang: lang), placeholder: "http://192.168.1.50:8090", text: $store.settings.torrServerRemoteUrl)
                    HStack(spacing: 12) {
                        labeledField(L10n.t("Логин", "Username", lang: lang), placeholder: "", text: $store.settings.torrServerUsername)
                        labeledField(L10n.t("Пароль", "Password", lang: lang), placeholder: "", text: $store.settings.torrServerPassword)
                    }
                    HStack(spacing: 10) {
                        GlassPill(text: isTestingTorr ? L10n.t("Проверяем...", "Testing...", lang: lang) : L10n.t("Проверить", "Test", lang: lang), icon: "bolt.horizontal", isSelected: true) {
                            Task { await testTorrServer() }
                        }
                        .disabled(isTestingTorr)

                        if let status = torrTestStatus {
                            Text(status)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(torrTestOK ? Theme.mint : Theme.coral)
                        }
                    }
                }

                Divider().background(Theme.border)

                appPickerRow(
                    title: L10n.t("Видеоплеер", "Video Player", lang: lang),
                    selectedPath: store.settings.preferredPlayerAppPath,
                    detectedPath: TorrServerManager.autoDetectPlayerPath(),
                    notFoundLabel: L10n.t("Не найден (установите IINA или VLC)", "Not found (install IINA or VLC)", lang: lang),
                    onPick: pickPlayerApp,
                    onReset: { store.settings.preferredPlayerAppPath = "" }
                )
            }
        }
    }

    private var torrentClientCard: some View {
        settingsCard(title: L10n.t("Торрент-клиент", "Torrent Client", lang: lang), icon: "arrow.down.circle") {
            appPickerRow(
                title: L10n.t("Приложение для скачивания", "Download App", lang: lang),
                selectedPath: store.settings.preferredTorrentAppPath,
                detectedPath: TorrentLauncher.autoDetectTorrentAppPath(),
                notFoundLabel: L10n.t("Не найден", "Not found", lang: lang),
                onPick: pickTorrentApp,
                onReset: { store.settings.preferredTorrentAppPath = "" }
            )
        }
    }

    private var parserCard: some View {
        settingsCard(title: L10n.t("Парсер торрентов", "Torrent Parser", lang: lang), icon: "server.rack") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.t("Тип парсера", "Parser Type", lang: lang))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Picker("", selection: $store.settings.parserType) {
                        ForEach(ParserType.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }

                labeledField(L10n.t("Основной URL", "Primary URL", lang: lang), placeholder: "https://jac.red", text: $store.settings.parserUrl)
                labeledField(L10n.t("API-ключ", "API Key", lang: lang), placeholder: "1", text: $store.settings.parserApiKey)

                Toggle(L10n.t("Запасной парсер", "Secondary Parser", lang: lang), isOn: $store.settings.useSecondaryParser)
                    .toggleStyle(.switch)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)

                if store.settings.useSecondaryParser {
                    labeledField(L10n.t("Второй URL", "Secondary URL", lang: lang), placeholder: "http://127.0.0.1:9117", text: $store.settings.secondaryParserUrl)
                    labeledField(L10n.t("API-ключ второго парсера", "Secondary API Key", lang: lang), placeholder: "", text: $store.settings.secondaryParserApiKey)
                }

                HStack(spacing: 10) {
                    GlassPill(
                        text: isTestingParser ? L10n.t("Проверяем...", "Testing...", lang: lang) : L10n.t("Проверить", "Test", lang: lang),
                        icon: "bolt.horizontal",
                        isSelected: true
                    ) {
                        Task { await testParser() }
                    }
                    .disabled(isTestingParser)

                    GlassPill(text: L10n.t("Сбросить", "Reset", lang: lang)) {
                        store.settings.parserType = .jackett
                        store.settings.parserUrl = "https://jac.red"
                        store.settings.parserApiKey = "1"
                    }

                    if let status = parserTestStatus {
                        Text(status)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(parserTestOK ? Theme.mint : Theme.coral)
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    private var tmdbCard: some View {
        settingsCard(title: L10n.t("Каталог TMDB", "TMDB Catalog", lang: lang), icon: "film.stack") {
            VStack(alignment: .leading, spacing: 14) {
                labeledField(L10n.t("API-ключ TMDB", "TMDB API Key", lang: lang), placeholder: "4ef0d7355d9ffb5151e987764708ce96", text: $store.settings.tmdbApiKey)

                Toggle(L10n.t("Свой прокси TMDB", "Custom TMDB Proxy", lang: lang), isOn: $store.settings.useTmdbProxy)
                    .toggleStyle(.switch)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)

                if store.settings.useTmdbProxy {
                    labeledField(L10n.t("Прокси API", "API Proxy", lang: lang), placeholder: "https://tmdbapi.example.com", text: $store.settings.tmdbProxyApiUrl)
                    labeledField(L10n.t("Прокси постеров", "Poster Proxy", lang: lang), placeholder: "https://tmdbimg.example.com", text: $store.settings.tmdbProxyImageUrl)
                }

                HStack(spacing: 12) {
                    GlassPill(text: isTestingTMDB ? L10n.t("Проверяем...", "Testing...", lang: lang) : L10n.t("Проверить", "Test", lang: lang), icon: "network") {
                        Task { await testTMDB() }
                    }
                    .disabled(isTestingTMDB)

                    if let status = tmdbTestStatus {
                        Text(status)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(tmdbTestOK ? Theme.mint : Theme.coral)
                    }
                }
            }
        }
    }

    // MARK: - Reusable Rows

    private func appPickerRow(
        title: String,
        selectedPath: String,
        detectedPath: String,
        notFoundLabel: String,
        onPick: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                if selectedPath.isEmpty {
                    Text(detectedPath.isEmpty ? notFoundLabel : "\(L10n.t("Авто", "Auto", lang: lang)): \(appDisplayName(detectedPath))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(detectedPath.isEmpty ? Theme.coral : Theme.textSecondary)
                } else {
                    Text(appDisplayName(selectedPath))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }
            Spacer()
            GlassPill(text: L10n.t("Выбрать...", "Choose...", lang: lang), action: onPick)
            if !selectedPath.isEmpty {
                GlassPill(text: L10n.t("Авто", "Auto", lang: lang), action: onReset)
            }
        }
    }

    private func appDisplayName(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Divider().background(Theme.border)
            content()
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    private func labeledField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.borderStrong, lineWidth: 0.75))
        }
    }

    // MARK: - Actions

    private func pickPlayerApp() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Выберите видеоплеер", "Choose Video Player", lang: lang)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.preferredPlayerAppPath = url.path
        }
    }

    private func pickTorrentApp() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("Выберите приложение для скачивания", "Choose Download App", lang: lang)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.preferredTorrentAppPath = url.path
        }
    }

    private func testTorrServer() async {
        isTestingTorr = true
        torrTestStatus = nil
        do {
            let base = try await store.torrServer.ensureReady(settings: store.settings) { msg in
                torrTestStatus = msg
            }
            torrTestOK = true
            torrTestStatus = "\(L10n.t("Доступен", "Reachable", lang: lang)): \(base) (\(store.torrServer.serverVersion ?? "OK"))"
        } catch {
            torrTestOK = false
            torrTestStatus = error.localizedDescription
        }
        isTestingTorr = false
    }

    private func testParser() async {
        isTestingParser = true
        parserTestStatus = nil
        let res = await store.parser.testConnection(settings: store.settings)
        switch res {
        case .success(let msg):
            parserTestOK = true
            parserTestStatus = msg
        case .failure(let err):
            parserTestOK = false
            parserTestStatus = err.localizedDescription
        }
        isTestingParser = false
    }

    private func testTMDB() async {
        isTestingTMDB = true
        tmdbTestStatus = nil
        let res = await store.tmdb.testConnection(settings: store.settings)
        switch res {
        case .success(let msg):
            tmdbTestOK = true
            tmdbTestStatus = msg
        case .failure(let err):
            tmdbTestOK = false
            tmdbTestStatus = err.localizedDescription
        }
        isTestingTMDB = false
    }
}
