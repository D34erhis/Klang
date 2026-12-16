import SwiftUI
import KlangCore

/// Die fünf Hauptbereiche der App.
enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case home
    case browse
    case radio
    case library
    case search

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Jetzt hören"
        case .browse: return "Entdecken"
        case .radio: return "Radio"
        case .library: return "Mediathek"
        case .search: return "Suchen"
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "play.circle.fill"
        case .browse: return "square.grid.2x2.fill"
        case .radio: return "dot.radiowaves.left.and.right"
        case .library: return "square.stack.fill"
        case .search: return "magnifyingglass"
        }
    }
}

/// Alle Navigationsziele innerhalb eines Tabs.
enum Route: Hashable {
    case album(Album)
    case albumID(id: String, title: String)
    case playlist(Playlist)
    case artist(Artist)
    case artistID(id: String, name: String)
    case genre(Genre)
    case mood(Mood)
    case charts
    case tracks(title: String, tracks: [Track])
    case albums(title: String, albums: [Album])
    case playlists(title: String, playlists: [Playlist])
    case artists(title: String, artists: [Artist])
    case stations(title: String, stations: [RadioStation])
    case radioTag(tag: String, title: String)
    case userPlaylist(UUID)
    case smartMix(SmartMix)
    case librarySection(LibrarySection)
    case localAlbum(title: String, artist: String)
    case localArtist(name: String)
}

/// Modale Ansichten.
enum AppSheet: Identifiable {
    case addToPlaylist([Track])
    case newPlaylist([Track])
    case editPlaylist(UUID)
    case trackInfo(Track)
    case settings
    case welcome
    case libraryTransfer

    var id: String {
        switch self {
        case .addToPlaylist(let tracks): return "add-\(tracks.map(\.id).joined(separator: ","))"
        case .newPlaylist(let tracks): return "new-\(tracks.map(\.id).joined(separator: ","))"
        case .editPlaylist(let id): return "edit-\(id.uuidString)"
        case .trackInfo(let track): return "info-\(track.id)"
        case .settings: return "settings"
        case .welcome: return "welcome"
        case .libraryTransfer: return "library-transfer"
        }
    }
}

/// Zentrale Navigation: Tabs, Navigationspfade, Player und Sheets.
@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .home
    var paths: [AppTab: [Route]] = [:]
    var isPlayerPresented = false
    var sheet: AppSheet?
    /// Sheets, die aus dem Vollbild-Player heraus geöffnet werden.
    var playerSheet: AppSheet?
    /// Suchbegriff, der beim nächsten Öffnen des Such-Tabs übernommen wird.
    var pendingSearchQuery: String?

    init() {
        #if DEBUG
        // Für automatische Screenshots im Simulator: Start-Tab per Startargument (`-klang.startTab radio`).
        if let raw = UserDefaults.standard.string(forKey: "klang.startTab"), let tab = AppTab(rawValue: raw) {
            selectedTab = tab
        }
        // Genre-Seite direkt öffnen (`-klang.openGenre electronic`).
        if let genreID = UserDefaults.standard.string(forKey: "klang.openGenre"), let genre = Genre.with(id: genreID) {
            paths[selectedTab] = [.genre(genre)]
        }
        // Albumseite direkt öffnen (`-klang.openAlbum appleMusic:1440742903`).
        if let albumID = UserDefaults.standard.string(forKey: "klang.openAlbum"), !albumID.isEmpty {
            paths[selectedTab] = [.albumID(id: albumID, title: "")]
        }
        #endif
    }

    func path(for tab: AppTab) -> [Route] {
        paths[tab] ?? []
    }

    func binding(for tab: AppTab) -> Binding<[Route]> {
        Binding(
            get: { self.paths[tab] ?? [] },
            set: { self.paths[tab] = $0 }
        )
    }

    /// Tab-Auswahl; erneutes Antippen springt zur Startseite des Tabs.
    var tabSelection: Binding<AppTab> {
        Binding(
            get: { self.selectedTab },
            set: { newValue in
                if newValue == self.selectedTab {
                    self.popToRoot(newValue)
                } else {
                    self.selectedTab = newValue
                }
            }
        )
    }

    /// Öffnet ein Ziel im aktuellen Tab (schließt dafür ggf. den Player).
    func open(_ route: Route) {
        if isPlayerPresented {
            isPlayerPresented = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 380_000_000)
                self.paths[self.selectedTab, default: []].append(route)
            }
        } else {
            paths[selectedTab, default: []].append(route)
        }
    }

    func popToRoot(_ tab: AppTab) {
        paths[tab] = []
    }

    func present(_ sheet: AppSheet) {
        if isPlayerPresented {
            playerSheet = sheet
        } else {
            self.sheet = sheet
        }
    }

    /// Öffnet die Suche mit einem Begriff.
    func search(_ query: String) {
        isPlayerPresented = false
        pendingSearchQuery = query
        selectedTab = .search
        paths[.search] = []
    }
}
