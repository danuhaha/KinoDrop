import SwiftUI

@main
struct KinoDropiOSApp: App {
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onAppear {
                    store.warmUpEmbeddedTorrServerIfNeeded()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        store.warmUpEmbeddedTorrServerIfNeeded()
                    }
                }
        }
    }
}
