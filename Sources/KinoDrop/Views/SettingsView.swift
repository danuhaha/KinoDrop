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

    private var settingsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Настройки")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)

                // 0. VPN Guide button at the top
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showGuide = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "network")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Инструкция по VPN")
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
        settingsCard(title: "Онлайн-просмотр", icon: "play.tv") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Режим TorrServer")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Picker("", selection: $store.settings.torrServerMode) {
                        ForEach(TorrServerMode.allCases, id: \.self) { m in
                            Text(m.shortTitle).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }

                if store.settings.torrServerMode == .remote {
                    labeledField("URL сервера", placeholder: "http://192.168.1.50:8090", text: $store.settings.torrServerRemoteUrl)
                    HStack(spacing: 12) {
                        labeledField("Логин", placeholder: "", text: $store.settings.torrServerUsername)
                        labeledField("Пароль", placeholder: "", text: $store.settings.torrServerPassword)
                    }
                    HStack(spacing: 10) {
                        GlassPill(text: isTestingTorr ? "Проверяем..." : "Проверить", icon: "bolt.horizontal", isSelected: true) {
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
                    title: "Видеоплеер",
                    selectedPath: store.settings.preferredPlayerAppPath,
                    detectedPath: TorrServerManager.autoDetectPlayerPath(),
                    notFoundLabel: "Не найден (установите IINA или VLC)",
                    onPick: pickPlayerApp,
                    onReset: { store.settings.preferredPlayerAppPath = "" }
                )
            }
        }
    }

    private var torrentClientCard: some View {
        settingsCard(title: "Торрент-клиент", icon: "arrow.down.circle") {
            appPickerRow(
                title: "Приложение для скачивания",
                selectedPath: store.settings.preferredTorrentAppPath,
                detectedPath: TorrentLauncher.autoDetectTorrentAppPath(),
                notFoundLabel: "Не найден",
                onPick: pickTorrentApp,
                onReset: { store.settings.preferredTorrentAppPath = "" }
            )
        }
    }

    private var parserCard: some View {
        settingsCard(title: "Парсер торрентов", icon: "server.rack") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Тип парсера")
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

                labeledField("Основной URL", placeholder: "https://jac.red", text: $store.settings.parserUrl)
                labeledField("API-ключ", placeholder: "1", text: $store.settings.parserApiKey)

                Toggle("Запасной парсер", isOn: $store.settings.useSecondaryParser)
                    .toggleStyle(.switch)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)

                if store.settings.useSecondaryParser {
                    labeledField("Второй URL", placeholder: "http://127.0.0.1:9117", text: $store.settings.secondaryParserUrl)
                    labeledField("API-ключ второго парсера", placeholder: "", text: $store.settings.secondaryParserApiKey)
                }

                HStack(spacing: 10) {
                    GlassPill(
                        text: isTestingParser ? "Проверяем..." : "Проверить",
                        icon: "bolt.horizontal",
                        isSelected: true
                    ) {
                        Task { await testParser() }
                    }
                    .disabled(isTestingParser)

                    GlassPill(text: "Сбросить") {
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
        settingsCard(title: "Каталог TMDB", icon: "film.stack") {
            VStack(alignment: .leading, spacing: 14) {
                labeledField("API-ключ TMDB", placeholder: "4ef0d7355d9ffb5151e987764708ce96", text: $store.settings.tmdbApiKey)

                Toggle("Свой прокси TMDB", isOn: $store.settings.useTmdbProxy)
                    .toggleStyle(.switch)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)

                if store.settings.useTmdbProxy {
                    labeledField("Прокси API", placeholder: "https://tmdbapi.example.com", text: $store.settings.tmdbProxyApiUrl)
                    labeledField("Прокси постеров", placeholder: "https://tmdbimg.example.com", text: $store.settings.tmdbProxyImageUrl)
                }

                HStack(spacing: 12) {
                    GlassPill(text: isTestingTMDB ? "Проверяем..." : "Проверить", icon: "network") {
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
                    Text(detectedPath.isEmpty ? notFoundLabel : "Авто: \(appDisplayName(detectedPath))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(detectedPath.isEmpty ? Theme.coral : Theme.textSecondary)
                } else {
                    Text(appDisplayName(selectedPath))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }
            Spacer()
            GlassPill(text: "Выбрать...", action: onPick)
            if !selectedPath.isEmpty {
                GlassPill(text: "Авто", action: onReset)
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
        panel.title = "Выберите видеоплеер"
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
        panel.title = "Выберите приложение для скачивания"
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
            torrTestStatus = "Доступен: \(base) (\(store.torrServer.serverVersion ?? "OK"))"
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
