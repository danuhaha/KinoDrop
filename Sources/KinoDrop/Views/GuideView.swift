import AppKit
import SwiftUI

struct GuideView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: (() -> Void)? = nil

    var body: some View {
        let lang = store.settings.language
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    if let onBack {
                        Button(action: onBack) {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(L10n.t("Настройки", "Settings", lang: lang))
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .liquidGlassCapsule(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(L10n.t("Инструкция по VPN", "VPN & Torrents Guide", lang: lang))
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text(L10n.t(
                        "Поиск фильмов, постеры и раздачи работают без VPN. А вот качать и смотреть торренты через VPN не стоит — скорость падает, а сам VPN-сервер могут заблокировать за торрент-трафик.",
                        "Movie search, posters, and torrent listings work without a VPN. However, downloading or streaming torrents over a VPN is not recommended — speeds drop and VPN providers may block the server for torrent traffic.",
                        lang: lang
                    ))
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textPrimary.opacity(0.9))
                        .lineSpacing(4)

                    VStack(alignment: .leading, spacing: 12) {
                        guideItem(
                            number: "1",
                            title: L10n.t("Просто выключать VPN", "Simply turn off VPN", lang: lang),
                            detail: L10n.t("Самый простой способ — отключать VPN, пока вы смотрите или качаете.", "The easiest option is to pause your VPN while streaming or downloading.", lang: lang)
                        )
                        guideItem(
                            number: "2",
                            title: L10n.t("Добавить исключения в вашем VPN", "Add split-tunneling exclusions in your VPN", lang: lang),
                            detail: L10n.t(
                                "В настройках обхода VPN (маршрутизация / split tunneling) направьте напрямую мимо VPN:\n• само приложение KinoDrop (внутри него работает встроенный TorrServer для просмотра онлайн и скачивания серий)\n• ваш торрент-клиент или загрузчик (qBittorrent, Free Download Manager, Transmission и т.д.)\n\nЕсли ваш VPN умеет правила по протоколам, добавьте также правило bittorrent → Direct.",
                                "In your VPN's routing / split-tunneling settings, route these directly bypassing the VPN:\n• the KinoDrop app itself (it runs the built-in TorrServer for online streaming and episode downloads)\n• your torrent client or download manager (qBittorrent, Free Download Manager, Transmission, etc.)\n\nIf your VPN supports protocol rules, also add bittorrent → Direct.",
                                lang: lang
                            )
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.28)))

                    HStack(spacing: 8) {
                        GlassPill(text: L10n.t("Скопировать путь к KinoDrop", "Copy KinoDrop app path", lang: lang), icon: "doc.on.doc") {
                            let appPath = Bundle.main.bundleURL.path
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(appPath, forType: .string)
                            store.showToast(L10n.t("Путь к KinoDrop скопирован", "KinoDrop path copied", lang: lang), icon: "doc.on.doc")
                        }
                    }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.75))
            }
            .padding(.horizontal, 36)
            .padding(.top, 82)
            .padding(.bottom, 52)
            .frame(maxWidth: 800, alignment: .leading)
        }
        .background(Theme.bg)
    }

    private func guideItem(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.white.opacity(0.12)))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(3.5)
            }
        }
    }
}
