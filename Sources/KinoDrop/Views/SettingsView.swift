import AppKit
import Darwin
import SwiftUI

enum NetworkDiagnostics {
    struct Status {
        let wifiInterfaces: [String]
        let vpnInterfaces: [String]
        var isVPNActive: Bool { !vpnInterfaces.isEmpty }
    }

    static func inspect() -> Status {
        var wifi: [String] = []
        var vpn: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let first = ifaddr {
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let current = ptr {
                let flags = Int32(current.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                if isUp, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                    let name = String(cString: current.pointee.ifa_name)
                    if name.hasPrefix("en") && !wifi.contains(name) {
                        wifi.append(name)
                    } else if (name.hasPrefix("utun") || name.hasPrefix("tun") || name.hasPrefix("ppp") || name.hasPrefix("ipsec")) && !vpn.contains(name) {
                        vpn.append(name)
                    }
                }
                ptr = current.pointee.ifa_next
            }
            freeifaddrs(first)
        }
        return Status(wifiInterfaces: wifi.sorted(), vpnInterfaces: vpn.sorted())
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var parserTestStatus: String?
    @State private var parserTestOK = false
    @State private var isTestingParser = false

    @State private var tmdbTestStatus: String?
    @State private var tmdbTestOK = false
    @State private var isTestingTMDB = false

    @State private var netStatus = NetworkDiagnostics.inspect()
    @State private var torrTestStatus: String?
    @State private var torrTestOK = false
    @State private var isTestingTorr = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Настройки")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Онлайн-стриминг (TorrServer + IINA), парсер, торрент-клиент и VPN.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textSecondary)
                }

                // 0. Online Streaming Card (TorrServer + IINA)
                torrServerSettingsCard

                // 1. Network & VPN Card (directly answers VPN bypass + TMDB without VPN!)
                settingsCard(title: "Сеть, VPN и TMDB без VPN", icon: "network.badge.shield.half.filled") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(netStatus.isVPNActive ? Theme.sky : Theme.mint)
                                .frame(width: 8, height: 8)
                            if netStatus.isVPNActive {
                                Text("VPN-туннель активен (\(netStatus.vpnInterfaces.joined(separator: ", "))) · Прямой интерфейс: \(netStatus.wifiInterfaces.first ?? "en0")")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                            } else {
                                Text("Прямое подключение (\(netStatus.wifiInterfaces.first ?? "en0")), VPN-туннели не обнаружены")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                            Spacer()
                            Button {
                                netStatus = NetworkDiagnostics.inspect()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Toggle("Встроенный TMDB-прокси Lampa (работает без VPN)", isOn: $store.settings.useLampaTmdbProxy)
                            .toggleStyle(.switch)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)

                        Text("Использует публичные зеркала Lampa (`apitmdb.cub.red` и `imagetmdb.com`). KinoDrop ищет фильмы и загружает постеры даже с полностью выключенным VPN.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)

                        Divider().background(Theme.border)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Как пустить скачивание и стриминг торрентов в обход Happ VPN")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)

                            Text("KinoDrop сам торренты не качает. Весь P2P-трафик идёт из Free Download Manager (при скачивании) и локального TorrServer (при нажатии ▶). Чтобы они шли строго мимо VPS:")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("1. В Happ → Настройки → Per-App Proxy (Прокси для приложений) выберите режим Bypass (Обход) и добавьте Free Download Manager и бинарник TorrServer.")
                                Text("2. В Happ → Маршрутизация (Routing) включите Sniffing и добавьте правило для протокола bittorrent → Direct (либо откройте конструктор routing.happ.su), затем переподключите VPN.")
                                Text("3. Для стриминга без нагрузки на Mac: подключите свой домашний TorrServer по LAN или Tailscale в карточке выше.")
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textPrimary.opacity(0.86))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.28)))

                            HStack(spacing: 8) {
                                GlassPill(text: "Путь к TorrServer", icon: "doc.on.doc") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(store.torrServer.binaryURL.path, forType: .string)
                                    store.showToast("Путь к TorrServer скопирован", icon: "doc.on.doc")
                                }
                                GlassPill(text: "Домены Direct для Happ", icon: "list.bullet") {
                                    let domains = "jac.red, itorrents.org, apitmdb.cub.red, imagetmdb.com"
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(domains, forType: .string)
                                    store.showToast("Домены скопированы", icon: "doc.on.doc")
                                }
                            }
                        }
                    }
                }

                // 2. Parser Card
                settingsCard(title: "Парсер торрентов", icon: "server.rack") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Тип парсера")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Picker("", selection: $store.settings.parserType) {
                                ForEach(ParserType.allCases, id: \.self) { t in
                                    Text(t.rawValue).tag(t)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 260)
                        }

                        labeledField("Основной URL парсера", placeholder: "https://jac.red", text: $store.settings.parserUrl)
                        Text("jacred.xyz автоматически перенаправляется на актуальный домен jac.red.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)

                        labeledField("API-ключ", placeholder: "1", text: $store.settings.parserApiKey)

                        Toggle("Использовать запасной (второй) парсер", isOn: $store.settings.useSecondaryParser)
                            .toggleStyle(.switch)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textPrimary)

                        if store.settings.useSecondaryParser {
                            labeledField("Второй URL парсера", placeholder: "http://127.0.0.1:9117", text: $store.settings.secondaryParserUrl)
                            labeledField("API-ключ второго парсера", placeholder: "", text: $store.settings.secondaryParserApiKey)
                        }

                        HStack(spacing: 10) {
                            GlassPill(
                                text: isTestingParser ? "Проверяем..." : "Проверить парсер",
                                icon: "bolt.horizontal",
                                isSelected: true
                            ) {
                                Task { await testParser() }
                            }
                            .disabled(isTestingParser)

                            GlassPill(text: "Сбросить на jac.red") {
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

                // 3. Torrent Client Card
                settingsCard(title: "Торрент-клиент на Mac", icon: "arrow.down.circle") {
                    VStack(alignment: .leading, spacing: 14) {
                        let systemDefault = TorrentLauncher.defaultMagnetAppName()
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Приложение для скачивания")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                if store.settings.preferredTorrentAppPath.isEmpty {
                                    Text("По умолчанию в macOS: \(systemDefault ?? "не определён")")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textSecondary)
                                } else {
                                    Text(store.settings.preferredTorrentAppPath)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(.white)
                                }
                            }
                            Spacer()
                            GlassPill(text: "Выбрать .app...") {
                                pickTorrentApp()
                            }
                            if !store.settings.preferredTorrentAppPath.isEmpty {
                                GlassPill(text: "По умолчанию") {
                                    store.settings.preferredTorrentAppPath = ""
                                }
                            }
                        }

                        Toggle("Скачивать отдельные серии через TorrServer (точно по файлам)", isOn: $store.settings.selectiveDownloadViaTorrServer)
                            .toggleStyle(.switch)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textPrimary)

                        Text("Если выбраны 1 или несколько серий, KinoDrop передаёт в Free Download Manager прямую HTTP-ссылку на конкретный файл через TorrServer — скачается только нужная серия, а не весь сезон.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)

                        Toggle("По умолчанию скрывать раздачи с 0 сидов", isOn: $store.settings.hideZeroSeedersByDefault)
                            .toggleStyle(.switch)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }

                // 4. Custom TMDB Card
                settingsCard(title: "Каталог TMDB (дополнительно)", icon: "film.stack") {
                    VStack(alignment: .leading, spacing: 14) {
                        labeledField("TMDB API Key", placeholder: "4ef0d7355d9ffb5151e987764708ce96", text: $store.settings.tmdbApiKey)

                        Toggle("Использовать свой кастомный прокси TMDB", isOn: $store.settings.useTmdbProxy)
                            .toggleStyle(.switch)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textPrimary)

                        if store.settings.useTmdbProxy {
                            labeledField("Прокси для TMDB API", placeholder: "https://tmdbapi.example.com", text: $store.settings.tmdbProxyApiUrl)
                            labeledField("Прокси для постеров TMDB", placeholder: "https://tmdbimg.example.com", text: $store.settings.tmdbProxyImageUrl)
                        }

                        HStack(spacing: 12) {
                            GlassPill(text: isTestingTMDB ? "Проверяем..." : "Проверить TMDB", icon: "network") {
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
            .padding(.horizontal, 36)
            .padding(.top, 82)
            .padding(.bottom, 52)
            .frame(maxWidth: 800, alignment: .leading)
        }
        .background(Theme.bg)
    }

    private var torrServerSettingsCard: some View {
        settingsCard(title: "Онлайн-просмотр (TorrServer + плеер)", icon: "play.tv") {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Режим TorrServer")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Picker("", selection: $store.settings.torrServerMode) {
                        ForEach(TorrServerMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 340)
                }

                if store.settings.torrServerMode == .local {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(store.torrServer.isRunning ? Theme.mint : Theme.textMuted)
                            .frame(width: 8, height: 8)
                        Text(store.torrServer.isRunning
                             ? "Локальный TorrServer запущен (\(store.torrServer.serverVersion ?? "OK")) · порт \(store.settings.torrServerLocalPort)"
                             : (store.torrServer.isBinaryInstalled
                                ? "Установлен — запустится автоматически при нажатии ▶"
                                : "Скачается и запустится автоматически при первом нажатии ▶"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                    }

                    Toggle("Привязывать пиры к Wi-Fi IP (\(TorrServerManager.primaryWifiIPv4() ?? "en0"))", isOn: $store.settings.torrServerBindWifiIP)
                        .toggleStyle(.switch)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textPrimary)

                    Text("В Happ (VPN) добавьте в исключения (Per-App Proxy → Bypass) приложение Free Download Manager и бинарник TorrServer (путь копируется кнопкой ниже), а в маршрутизации включите Direct для BitTorrent. Либо переключитесь выше на ваш домашний TorrServer по LAN/Tailscale — тогда трафик вообще не пойдёт через VPN.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)

                    HStack(spacing: 8) {
                        GlassPill(
                            text: isTestingTorr ? "Запускаем..." : (store.torrServer.isRunning ? "Перезапустить" : "Запустить сейчас"),
                            icon: "play.fill",
                            isSelected: true
                        ) {
                            Task { await startOrTestTorrServer() }
                        }
                        .disabled(isTestingTorr)

                        if store.torrServer.isRunning {
                            GlassPill(text: "Остановить", icon: "stop.fill") {
                                store.torrServer.stopLocalProcess()
                                torrTestStatus = "Остановлен"
                                torrTestOK = true
                            }
                        }

                        GlassPill(text: "Путь к TorrServer", icon: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(store.torrServer.binaryURL.path, forType: .string)
                            store.showToast("Путь скопирован для исключения в VPN", icon: "doc.on.doc")
                        }
                    }
                } else {
                    labeledField("Адрес вашего TorrServer (домашний / Tailscale)", placeholder: "http://192.168.1.50:8090", text: $store.settings.torrServerRemoteUrl)
                    HStack(spacing: 12) {
                        labeledField("Логин (если есть auth)", placeholder: "", text: $store.settings.torrServerUsername)
                        labeledField("Пароль (если есть auth)", placeholder: "", text: $store.settings.torrServerPassword)
                    }
                    HStack(spacing: 10) {
                        GlassPill(text: isTestingTorr ? "Проверяем..." : "Проверить TorrServer", icon: "bolt.horizontal", isSelected: true) {
                            Task { await startOrTestTorrServer() }
                        }
                        .disabled(isTestingTorr)
                    }
                }

                if let status = torrTestStatus {
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(torrTestOK ? Theme.mint : Theme.coral)
                }

                Divider().background(Theme.border)

                // Player picker (auto-detects IINA / VLC / Infuse / Movist / Elmedia)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Видеоплеер для просмотра онлайн")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        let detected = TorrServerManager.autoDetectPlayerPath()
                        if store.settings.preferredPlayerAppPath.isEmpty {
                            Text(detected.isEmpty ? "Не найден — установите IINA (iina.io) или VLC" : "Авто: \(detected)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(detected.isEmpty ? Theme.coral : Theme.textSecondary)
                        } else {
                            Text(store.settings.preferredPlayerAppPath)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                    GlassPill(text: "Выбрать плеер...") {
                        pickPlayerApp()
                    }
                    if !store.settings.preferredPlayerAppPath.isEmpty {
                        GlassPill(text: "Авто") {
                            store.settings.preferredPlayerAppPath = ""
                        }
                    }
                }
            }
        }
    }

    private func pickPlayerApp() {
        let panel = NSOpenPanel()
        panel.title = "Выберите видеоплеер (IINA, VLC, Infuse...)"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.preferredPlayerAppPath = url.path
        }
    }

    private func startOrTestTorrServer() async {
        isTestingTorr = true
        torrTestStatus = nil
        do {
            let base = try await store.torrServer.ensureReady(settings: store.settings) { msg in
                torrTestStatus = msg
            }
            torrTestOK = true
            torrTestStatus = "Готов к стримингу: \(base) (\(store.torrServer.serverVersion ?? "OK"))"
        } catch {
            torrTestOK = false
            torrTestStatus = error.localizedDescription
        }
        isTestingTorr = false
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

    private func pickTorrentApp() {
        let panel = NSOpenPanel()
        panel.title = "Выберите торрент-клиент (.app)"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.preferredTorrentAppPath = url.path
        }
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
