import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct KinoDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    @State private var activeTab: NavTab = .search
    @State private var searchFocusTrigger = 0

    var body: some Scene {
        WindowGroup {
            MainView(activeTab: $activeTab, searchFocusTrigger: $searchFocusTrigger)
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1020, minHeight: 700)
                .onAppear {
                    let storeRef = store
                    appDelegate.onTerminate = {
                        Task { @MainActor in
                            storeRef.torrServer.handleAppTermination(settings: storeRef.settings)
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1260, height: 840)
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Фокус на поиск") {
                    searchFocusTrigger += 1
                }
                .keyboardShortcut("k", modifiers: .command)
            }
            CommandMenu("Навигация") {
                Button("Поиск") {
                    searchFocusTrigger += 1
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Закладки") {
                    activeTab = .bookmarks
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("История") {
                    activeTab = .history
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("Настройки") {
                    activeTab = .settings
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
