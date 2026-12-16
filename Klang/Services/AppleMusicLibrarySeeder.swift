import Foundation
import KlangCore

/// Legt einmalig vorgegebene Alben aus dem Apple-Music-Katalog in der Mediathek ab.
///
/// Gespeichert werden nur Katalogdaten (Titel, Cover, IDs). Abgespielt werden die Titel später
/// über die Musik-App von Apple mit dem eigenen Abo.
@MainActor
enum AppleMusicLibrarySeeder {
    struct Discography: Sendable {
        /// UserDefaults-Schlüssel: gesetzt, sobald die Alben einmal übernommen wurden.
        let doneKey: String
        /// Die Künstlerin/der Künstler, die/der zusätzlich gespeichert wird.
        let artistID: String
        let artistName: String
        /// Weitere Apple-Künstler-IDs derselben Person (z. B. ein neuer Künstlername).
        let aliasIDs: [String]
    }

    /// Kanye West – seit 2023 erscheinen neue Alben teils unter „Ye“.
    nonisolated static let kanyeWest = Discography(
        doneKey: "seed.kanyeWest.v1",
        artistID: "2715720",
        artistName: "Kanye West",
        aliasIDs: ["1714710847"]
    )

    private static var running = false

    /// Übernimmt die Alben, falls das noch nicht geschehen ist. Ohne Netz oder bei Fehlern
    /// wird es beim nächsten Start erneut versucht.
    static func runIfNeeded(
        _ collection: Discography = kanyeWest,
        library: LibraryStore,
        settings: AppSettings,
        network: NetworkMonitor,
        toasts: ToastCenter,
        catalog: MusicCatalog = .shared,
        defaults: UserDefaults = .standard
    ) async {
        guard !running, !defaults.bool(forKey: collection.doneKey) else { return }
        guard settings.isEnabled(.appleMusic), network.isOnline else { return }
        running = true
        defer { running = false }

        do {
            let entries = try await loadAlbums(collection, catalog: catalog)
            guard !entries.isEmpty else { return }
            var items: [(item: MusicItem, tracks: [Track])] = entries.map { (item: MusicItem.album($0.album), tracks: $0.tracks) }
            let newest = entries.last?.album
            let artist = Artist(
                source: .appleMusic,
                sourceID: collection.artistID,
                name: collection.artistName,
                artwork: newest?.artwork,
                permalink: URL(string: "https://music.apple.com/\(catalog.appleMusic.country)/artist/\(collection.artistID)")
            )
            items.append((item: MusicItem.artist(artist), tracks: []))
            let added = library.saveIfNeeded(items)
            defaults.set(true, forKey: collection.doneKey)
            let albumCount = items.prefix(entries.count).filter { added.contains($0.item.id) }.count
            if albumCount > 0 {
                toasts.show(
                    "\(albumCount) \(albumCount == 1 ? "Album" : "Alben") von \(collection.artistName) in der Mediathek",
                    symbol: "square.stack.fill"
                )
            }
        } catch {
            // Kein Hinweis: Der nächste Start versucht es erneut.
            print("Music: Alben von \(collection.artistName) konnten nicht geladen werden: \(error)")
        }
    }

    /// Alle Studio- und Gemeinschaftsalben (Standardausgaben, ohne Singles, EPs und Live-Alben),
    /// samt Titeln, älteste zuerst.
    static func loadAlbums(_ collection: Discography, catalog: MusicCatalog) async throws -> [AlbumDetail] {
        var albums: [Album] = []
        for id in [collection.artistID] + collection.aliasIDs {
            do {
                albums += try await catalog.appleMusicAlbums(artistID: id)
            } catch {
                // Die Haupt-ID muss klappen, ein Alias darf fehlen.
                if id == collection.artistID { throw error }
            }
        }
        let selected = AppleMusicCatalogClient.standardEditions(albums.uniqued(by: \.id))
            .sorted { ($0.releaseDate ?? .distantPast) < ($1.releaseDate ?? .distantPast) }
        guard !selected.isEmpty else { return [] }
        let details = try await catalog.appleMusicAlbumDetails(ids: selected.map(\.sourceID))
        let bySourceID = Dictionary(details.map { ($0.album.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
        return selected.compactMap { album in
            guard var detail = bySourceID[album.sourceID], !detail.tracks.isEmpty else { return nil }
            // Erscheinungsdatum und Art aus der Diskografie behalten (die Detailseite kennt dieselben Daten).
            detail.album.kind = album.kind
            if detail.album.releaseDate == nil { detail.album.releaseDate = album.releaseDate }
            return detail
        }
    }
}
