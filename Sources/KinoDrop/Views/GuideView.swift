import AppKit
import SwiftUI

struct GuideView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    if let onBack {
                        Button(action: onBack) {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Настройки")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .liquidGlassCapsule(interactive: true, clear: true)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("Инструкция по VPN")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text("Поиск фильмов, постеры и раздачи работают без VPN. А вот качать и смотреть торренты через VPN не стоит — скорость падает, а сам VPN-сервер могут заблокировать за торрент-трафик.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textPrimary.opacity(0.9))
                        .lineSpacing(4)

                    VStack(alignment: .leading, spacing: 12) {
                        guideItem(
                            number: "1",
                            title: "Просто выключать VPN",
                            detail: "Самый простой способ — отключать VPN, пока вы смотрите или качаете."
                        )
                        guideItem(
                            number: "2",
                            title: "Добавить исключения в вашем VPN",
                            detail: "В настройках обхода VPN (маршрутизация / split tunneling) направьте напрямую мимо VPN:\n• само приложение KinoDrop (внутри него работает встроенный TorrServer для просмотра онлайн и скачивания серий)\n• ваш торрент-клиент или загрузчик (qBittorrent, Free Download Manager, Transmission и т.д.)\n\nЕсли ваш VPN умеет правила по протоколам, добавьте также правило bittorrent → Direct."
                        )
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.28)))

                    HStack(spacing: 8) {
                        GlassPill(text: "Скопировать путь к KinoDrop", icon: "doc.on.doc") {
                            let appPath = Bundle.main.bundleURL.path
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(appPath, forType: .string)
                            store.showToast("Путь к KinoDrop скопирован", icon: "doc.on.doc")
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
