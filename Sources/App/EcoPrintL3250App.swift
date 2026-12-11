import SwiftUI

@main
struct EcoPrintL3250App: App {
    @StateObject private var manager = PrinterManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
                .onOpenURL { url in
                    manager.importIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        manager.handleAppBecameActive()
                    }
                }
        }
    }
}
