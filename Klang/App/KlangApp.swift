import SwiftUI
import SwiftData

@main
struct KlangApp: App {
    @State private var services = AppServices()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services.settings)
                .environment(services.network)
                .environment(services.toasts)
                .environment(services.router)
                .environment(services.library)
                .environment(services.player)
                .environment(services.appleMusic)
                .environment(services.downloads)
                .environment(services.importer)
                .environment(services.routeMonitor)
                .environment(services.transfer)
                .modelContainer(services.container)
        }
    }
}
