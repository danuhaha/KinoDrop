import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var embeddedServer = EmbeddedTorrServer.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var torrStatus: String?
    @State private var torrOK = false
    @State private var isTestingTorr = false

    @State private var parserStatus: String?
    @State private var parserOK = false
    @State private var isTestingParser = false

    @State private var tmdbStatus: String?
    @State private var tmdbOK = false
    @State private var isTestingTMDB = false

    private var isCompact: Bool { sizeClass == .compact }
    private let cacheOptions = [24, 48, 64, 96]
    private let seekOptions = [5, 10, 15, 30]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Настройки")
                    .font(.system(size: isCompact ? 28 : 30, weight: .bold))
                    .foregroundStyle(.white)

                // 1. TorrServer Mode (Embedded In-App vs Remote Server)
                settingsCard(title: "TorrServer", icon: "server.rack") {
                    VStack(alignment: .leading, spacing: 14) {
                        // Mode Segmented Liquid Glass Picker
                        HStack(spacing: 4) {
                            ForEach(TorrServerMode.allCases) { mode in
                                let active = store.settings.torrServerMode == mode
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        store.settings.torrServerMode = mode
                                        if mode == .embedded {
                                            store.settings.player = .builtin
                                            store.warmUpEmbeddedTorrServerIfNeeded()
                                        }
                                    }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 13.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Color.black.opacity(0.92) : .white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background {
                                            if active { Capsule().fill(Color.white) }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))

                        Text(store.settings.torrServerMode.subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)

                        if store.settings.torrServerMode == .embedded {
                            embeddedTorrServerSection
                        } else {
                            remoteTorrServerSection
                        }
                    }
                }

                // 2. Player Selection & Built-in Player Defaults
                settingsCard(title: "Видеоплеер", icon: "play.tv") {
                    VStack(alignment: .leading, spacing: 12) {
                        if store.settings.torrServerMode == .remote {
                            VStack(spacing: 7) {
                                ForEach(IOSPlayerChoice.allCases) { choice in
                                    let selected = (store.settings.player == choice)
                                    Button {
                                        store.settings.player = choice
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 17))
                                                .foregroundStyle(selected ? Theme.mint : Theme.textMuted)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(choice.rawValue)
                                                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                                                    .foregroundStyle(.white)
                                                Text(choice.subtitle)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.textMuted)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(RoundedRectangle(cornerRadius: 11).fill(selected ? Color.white.opacity(0.11) : Color.clear))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Divider().background(Theme.border)
                        }

                        // Built-in player quick settings (equal-width pills -> zero truncation on iPhone!)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Шаг перемотки")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            HStack(spacing: 7) {
                                ForEach(seekOptions, id: \.self) { sec in
                                    let selected = (store.settings.seekStepSeconds == sec)
                                    Button {
                                        store.settings.seekStepSeconds = sec
                                    } label: {
                                        Text("\(sec) с")
                                            .font(.system(size: 13, weight: selected ? .semibold : .medium, design: .rounded))
                                            .foregroundStyle(selected ? Color.black.opacity(0.92) : Theme.textPrimary)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background {
                                                if selected { Capsule().fill(Color.white) }
                                            }
                                            .liquidGlassCapsule(interactive: true, clear: !selected)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Toggle("Аппаратное декодирование (VideoToolbox)", isOn: $store.settings.playerAdjustments.hwdecEnabled)
                            .font(.system(size: 14))
                            .tint(Theme.toggleBlue)

                        Toggle("HDR / расширенный динамический диапазон", isOn: $store.settings.playerAdjustments.hdrEnabled)
                            .font(.system(size: 14))
                            .tint(Theme.toggleBlue)

                        if store.settings.playerAdjustments.hasColorEdits || store.settings.playerAdjustments.aspectMode != .fit {
                            Button {
                                store.settings.playerAdjustments.resetPicture()
                                store.showToast("Настройки картинки сброшены", icon: "arrow.counterclockwise")
                            } label: {
                                Label("Сбросить яркость, контраст и масштаб", systemImage: "arrow.counterclockwise")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.sky)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 3. Parser
                settingsCard(title: "Парсер раздач", icon: "magnifyingglass.circle") {
                    VStack(alignment: .leading, spacing: 14) {
                        labeledField("URL парсера", placeholder: "https://jac.red", text: $store.settings.parserUrl)
                        labeledField("API-ключ", placeholder: "1", text: $store.settings.parserApiKey)

                        Toggle("Скрывать раздачи с 0 сидов", isOn: $store.settings.hideZeroSeedersByDefault)
                            .font(.system(size: 14))
                            .tint(Theme.toggleBlue)

                        HStack(spacing: 10) {
                            GlassPill(text: isTestingParser ? "Проверяем..." : "Проверить парсер", icon: "network") {
                                Task { await testParser() }
                            }
                            .disabled(isTestingParser)

                            if let s = parserStatus {
                                Text(s)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(parserOK ? Theme.mint : Theme.coral)
                                    .lineLimit(2)
                            }
                        }
                    }
                }

                // 4. TMDB
                settingsCard(title: "Каталог TMDB", icon: "film.stack") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Зеркала Lampa для TMDB", isOn: $store.settings.useLampaTmdbProxy)
                            .font(.system(size: 14))
                            .tint(Theme.toggleBlue)
                        labeledField("TMDB API Key", placeholder: "4ef0d7355d9ffb5151e987764708ce96", text: $store.settings.tmdbApiKey)

                        HStack(spacing: 10) {
                            GlassPill(text: isTestingTMDB ? "Проверяем..." : "Проверить TMDB", icon: "network") {
                                Task { await testTMDB() }
                            }
                            .disabled(isTestingTMDB)

                            if let s = tmdbStatus {
                                Text(s)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(tmdbOK ? Theme.mint : Theme.coral)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, isCompact ? 16 : 32)
            .padding(.top, isCompact ? 20 : 76)
            .padding(.bottom, isCompact ? 32 : 48)
            .frame(maxWidth: 740, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
    }

    // MARK: - Embedded TorrServer Controls

    private var embeddedTorrServerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Live Status Banner
            HStack(spacing: 10) {
                Circle()
                    .fill(embeddedServer.isRunning ? Theme.mint : (embeddedServer.isStarting ? Theme.sky : Theme.textMuted))
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(embeddedServer.statusText)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("http://127.0.0.1:\(embeddedServer.activePort) · RAM-кэш \(store.settings.torrServerCacheMB) МБ")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
                Spacer()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(embeddedServer.isRunning ? Theme.mint.opacity(0.32) : Theme.border, lineWidth: 0.75))

            if let err = embeddedServer.lastError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.coral)
            }

            // RAM Cache Size Selector (equal-width capsules -> zero truncation on iPhone!)
            VStack(alignment: .leading, spacing: 8) {
                Text("Буфер в оперативной памяти (RAM)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 7) {
                    ForEach(cacheOptions, id: \.self) { mb in
                        let selected = (store.settings.torrServerCacheMB == mb)
                        Button {
                            store.settings.torrServerCacheMB = mb
                            Task {
                                if embeddedServer.isRunning {
                                    await embeddedServer.applyMobileOptimizedSettings(
                                        port: embeddedServer.activePort,
                                        cacheMB: mb
                                    )
                                }
                            }
                        } label: {
                            Text("\(mb) МБ")
                                .font(.system(size: 12.5, weight: selected ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(selected ? Color.black.opacity(0.92) : Theme.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background {
                                    if selected { Capsule().fill(Color.white) }
                                }
                                .liquidGlassCapsule(interactive: true, clear: !selected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Start / Restart / Stop buttons
            HStack(spacing: 10) {
                GlassPill(
                    text: embeddedServer.isStarting
                        ? "Запускаем…"
                        : (embeddedServer.isRunning ? "Перезапустить" : "Запустить"),
                    icon: embeddedServer.isRunning ? "arrow.clockwise" : "play.fill",
                    isSelected: true
                ) {
                    Task {
                        do {
                            if embeddedServer.isRunning {
                                _ = try await embeddedServer.restart(
                                    port: store.settings.torrServerLocalPort,
                                    cacheMB: store.settings.torrServerCacheMB
                                )
                            } else {
                                _ = try await embeddedServer.ensureRunning(
                                    port: store.settings.torrServerLocalPort,
                                    cacheMB: store.settings.torrServerCacheMB
                                )
                            }
                            store.showToast("Встроенный TorrServer запущен", icon: "checkmark.circle.fill")
                        } catch {
                            store.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
                        }
                    }
                }
                .disabled(embeddedServer.isStarting)

                if embeddedServer.isRunning {
                    GlassPill(text: "Остановить", icon: "stop.fill", isSelected: false) {
                        Task { await embeddedServer.stop() }
                    }
                    .disabled(embeddedServer.isStarting)
                }
            }
        }
    }

    // MARK: - Remote TorrServer Controls

    private var remoteTorrServerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            labeledField("URL сервера", placeholder: "https://...", text: $store.settings.torrServerUrl)
            labeledField("Логин", placeholder: "kinodrop", text: $store.settings.torrServerUsername)
            labeledSecureField("Пароль", placeholder: "••••••••", text: $store.settings.torrServerPassword)

            HStack(spacing: 10) {
                GlassPill(
                    text: isTestingTorr ? "Проверяем..." : "Проверить TorrServer",
                    icon: "bolt.horizontal",
                    isSelected: true
                ) {
                    Task { await testTorrServer() }
                }
                .disabled(isTestingTorr)

                if let s = torrStatus {
                    Text(s)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(torrOK ? Theme.mint : Theme.coral)
                }
            }
        }
    }

    // MARK: - Card & Field Helpers

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Divider().background(Theme.border)
            content()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
    }

    private func labeledField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderStrong, lineWidth: 0.75))
        }
    }

    private func labeledSecureField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
            SecureField(placeholder, text: text)
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderStrong, lineWidth: 0.75))
        }
    }

    private func testTorrServer() async {
        isTestingTorr = true
        torrStatus = nil
        let res = await store.streamer.testConnection(settings: store.settings)
        switch res {
        case .success(let msg):
            torrOK = true
            torrStatus = msg
        case .failure(let err):
            torrOK = false
            torrStatus = err.localizedDescription
        }
        isTestingTorr = false
    }

    private func testParser() async {
        isTestingParser = true
        parserStatus = nil
        let res = await store.parser.testConnection(settings: store.settings)
        switch res {
        case .success(let msg):
            parserOK = true
            parserStatus = msg
        case .failure(let err):
            parserOK = false
            parserStatus = err.localizedDescription
        }
        isTestingParser = false
    }

    private func testTMDB() async {
        isTestingTMDB = true
        tmdbStatus = nil
        let res = await store.tmdb.testConnection(settings: store.settings)
        switch res {
        case .success(let msg):
            tmdbOK = true
            tmdbStatus = msg
        case .failure(let err):
            tmdbOK = false
            tmdbStatus = err.localizedDescription
        }
        isTestingTMDB = false
    }
}
