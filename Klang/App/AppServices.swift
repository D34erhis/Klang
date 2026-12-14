import Foundation
import SwiftData
import UIKit
import KlangCore

extension MusicCatalog {
    /// Der gemeinsame Katalog der App. Den Jamendo-Schlüssel liest er bei Bedarf aus der Keychain.
    static let shared = MusicCatalog(jamendoClientID: { CredentialStore.shared.jamendoClientID })
}

/// Erstellt und verbindet alle Dienste der App (einfache Dependency Injection).
@MainActor
final class AppServices {
    let container: ModelContainer
    let settings: AppSettings
    let network: NetworkMonitor
    let toasts: ToastCenter
    let router: AppRouter
    let library: LibraryStore
    let catalog: MusicCatalog
    let player: PlaybackController
    let downloads: DownloadManager
    let importer: LocalMusicImporter
    let routeMonitor: AudioRouteMonitor
    let transfer: LibraryTransferModel

    init() {
        // Ordner früh anlegen (inkl. „Klang Musik“ für die Dateien-App).
        _ = FileLocations.importedMusic
        _ = FileLocations.downloads

        container = KlangSchema.makeContainer()
        settings = AppSettings()
        network = NetworkMonitor()
        toasts = ToastCenter()
        router = AppRouter()
        library = LibraryStore(context: container.mainContext)
        catalog = MusicCatalog.shared
        player = PlaybackController(library: library, settings: settings, catalog: catalog, toasts: toasts, network: network)
        downloads = DownloadManager(library: library, settings: settings, network: network, toasts: toasts)
        importer = LocalMusicImporter(library: library, toasts: toasts)
        routeMonitor = AudioRouteMonitor()
        transfer = LibraryTransferModel(library: library, settings: settings, catalog: catalog, toasts: toasts)

        // Kurzer Hinweis, wenn Kopfhörer oder ein Lautsprecher verbunden werden.
        routeMonitor.onDeviceConnected = { [settings, toasts] device in
            guard settings.announceOutputChanges, UIApplication.shared.applicationState == .active else { return }
            toasts.show("Verbunden: \(device.displayName)", symbol: device.symbolName)
        }
    }
}
