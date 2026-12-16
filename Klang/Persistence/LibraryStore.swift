import Foundation
import SwiftData
import KlangCore

/// Zugriff auf die persönliche Mediathek: Songs, Favoriten, Playlists, Verlauf, Downloads.
///
/// Häufig abgefragte Zustände (Favorit? In der Mediathek? Geladen?) werden als Mengen im
/// Speicher gehalten, damit Listen nicht für jede Zeile die Datenbank abfragen müssen.
@MainActor
@Observable
final class LibraryStore {
    let context: ModelContext

    private(set) var libraryIDs: Set<String> = []
    private(set) var favoriteIDs: Set<String> = []
    /// Track-ID → Dateiname im Download-Ordner.
    private(set) var downloadedFiles: [String: String] = [:]
    private(set) var savedKeys: Set<String> = []
    private(set) var favoriteStationIDs: Set<String> = []
    /// Wird bei jeder Änderung erhöht (z. B. um Mixe neu zu berechnen).
    private(set) var revision = 0

    private var insertsSincePrune = 0
    @ObservationIgnored private var profileCache: (revision: Int, profile: ListeningProfile)?
    private static let historyLimit = 3000
    private static let recentLimit = 60
    private static let searchHistoryLimit = 40

    init(context: ModelContext) {
        self.context = context
        reloadIndexes()
    }

    // MARK: - Indizes

    func reloadIndexes() {
        let records = (try? context.fetch(FetchDescriptor<LibraryTrack>())) ?? []
        var library = Set<String>()
        var favorites = Set<String>()
        var files: [String: String] = [:]
        for record in records {
            if record.isInLibrary { library.insert(record.trackID) }
            if record.isFavorite { favorites.insert(record.trackID) }
            if let file = record.downloadFileName { files[record.trackID] = file }
        }
        libraryIDs = library
        favoriteIDs = favorites
        downloadedFiles = files
        savedKeys = Set(((try? context.fetch(FetchDescriptor<SavedItem>())) ?? []).map(\.key))
        favoriteStationIDs = Set(((try? context.fetch(FetchDescriptor<FavoriteStation>())) ?? []).map(\.stationID))
    }

    private func commit() {
        revision &+= 1
        do {
            try context.save()
        } catch {
            print("Klang: Speichern der Mediathek fehlgeschlagen: \(error)")
        }
    }

    // MARK: - Titel

    func isInLibrary(_ trackID: String) -> Bool { libraryIDs.contains(trackID) }
    func isFavorite(_ trackID: String) -> Bool { favoriteIDs.contains(trackID) }
    func isDownloaded(_ trackID: String) -> Bool { downloadedFiles[trackID] != nil }

    func record(for trackID: String) -> LibraryTrack? {
        let id = trackID
        var descriptor = FetchDescriptor<LibraryTrack>(predicate: #Predicate { $0.trackID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    private func upsert(_ track: Track) -> LibraryTrack {
        if let existing = record(for: track.id) {
            existing.update(with: track)
            return existing
        }
        let created = LibraryTrack(track: track)
        context.insert(created)
        return created
    }

    private func markInLibrary(_ record: LibraryTrack, at date: Date = Date()) {
        guard !record.isInLibrary else { return }
        record.isInLibrary = true
        record.addedAt = date
        libraryIDs.insert(record.trackID)
    }

    func addToLibrary(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let now = Date()
        for track in tracks {
            markInLibrary(upsert(track), at: now)
        }
        commit()
    }

    /// Entfernt Titel aus der Mediathek (inkl. Favorit und Download). Importierte Dateien bleiben erhalten.
    func removeFromLibrary(_ trackIDs: [String]) {
        for id in trackIDs {
            guard let record = record(for: id) else { continue }
            if let file = record.downloadFileName {
                deleteDownloadFile(file)
            }
            record.downloadFileName = nil
            record.downloadedAt = nil
            record.downloadSize = 0
            record.isFavorite = false
            record.favoritedAt = nil
            libraryIDs.remove(id)
            favoriteIDs.remove(id)
            downloadedFiles[id] = nil
            if record.localFileName == nil {
                context.delete(record)
            } else {
                record.isInLibrary = false
            }
        }
        commit()
    }

    @discardableResult
    func toggleFavorite(_ track: Track) -> Bool {
        let record = upsert(track)
        record.isFavorite.toggle()
        if record.isFavorite {
            record.favoritedAt = Date()
            favoriteIDs.insert(track.id)
            markInLibrary(record)
        } else {
            record.favoritedAt = nil
            favoriteIDs.remove(track.id)
        }
        commit()
        return record.isFavorite
    }

    /// Markiert mehrere Titel als Lieblingssongs (ohne bestehende Favoriten umzuschalten),
    /// z. B. bei der Übertragung gelikter Titel aus einem anderen Dienst.
    /// - Returns: Anzahl neu favorisierter Titel.
    @discardableResult
    func addToFavorites(_ tracks: [Track]) -> Int {
        guard !tracks.isEmpty else { return 0 }
        let now = Date()
        var added = 0
        for track in tracks {
            let record = upsert(track)
            markInLibrary(record, at: now)
            guard !record.isFavorite else { continue }
            record.isFavorite = true
            record.favoritedAt = now
            favoriteIDs.insert(track.id)
            added += 1
        }
        commit()
        return added
    }

    /// Alle Titel der Mediathek (neueste zuerst).
    func libraryRecords() -> [LibraryTrack] {
        let descriptor = FetchDescriptor<LibraryTrack>(
            predicate: #Predicate { $0.isInLibrary == true },
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func libraryTracks() -> [Track] {
        libraryRecords().compactMap(\.track)
    }

    func favoriteTracks() -> [Track] {
        let descriptor = FetchDescriptor<LibraryTrack>(
            predicate: #Predicate { $0.isFavorite == true },
            sortBy: [SortDescriptor(\.favoritedAt, order: .reverse)]
        )
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.track)
    }

    /// Titel der Mediathek eines Albums (für lokal gruppierte Alben).
    func libraryTracks(album: String, artist: String) -> [Track] {
        libraryRecords()
            .filter { $0.albumTitle == album && $0.artistName == artist }
            .compactMap(\.track)
            .sorted { ($0.trackNumber ?? Int.max, $0.title) < ($1.trackNumber ?? Int.max, $1.title) }
    }

    func libraryTracks(artist: String) -> [Track] {
        libraryRecords()
            .filter { $0.artistName == artist }
            .compactMap(\.track)
    }

    // MARK: - Gespeicherte Alben, Künstler:innen, Playlists

    func isSaved(_ item: MusicItem) -> Bool { savedKeys.contains(item.id) }

    private func savedRecord(key: String) -> SavedItem? {
        let target = key
        var descriptor = FetchDescriptor<SavedItem>(predicate: #Predicate { $0.key == target })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Speichert oder entfernt ein Element. Bei Alben werden die Titel mit in die Mediathek übernommen.
    @discardableResult
    func toggleSaved(_ item: MusicItem, tracks: [Track] = []) -> Bool {
        if let existing = savedRecord(key: item.id) {
            context.delete(existing)
            savedKeys.remove(item.id)
            if case .album(let album) = item {
                let albumTrackIDs = libraryRecords()
                    .filter { record in
                        guard !record.isFavorite, record.downloadFileName == nil, record.localFileName == nil else { return false }
                        return record.track?.albumID == album.id
                    }
                    .map(\.trackID)
                commit()
                removeFromLibrary(albumTrackIDs)
                return false
            }
            commit()
            return false
        }
        context.insert(SavedItem(item: item))
        savedKeys.insert(item.id)
        let now = Date()
        for track in tracks {
            markInLibrary(upsert(track), at: now)
        }
        commit()
        return true
    }

    /// Speichert Elemente, die noch nicht in der Mediathek sind (ohne Umschalten), mit einem
    /// einzigen Speichervorgang. Bei Alben kommen die Titel mit in die Mediathek.
    /// - Returns: IDs der neu gespeicherten Elemente.
    @discardableResult
    func saveIfNeeded(_ entries: [(item: MusicItem, tracks: [Track])]) -> Set<String> {
        var added = Set<String>()
        for entry in entries where savedRecord(key: entry.item.id) == nil && !added.contains(entry.item.id) {
            context.insert(SavedItem(item: entry.item))
            savedKeys.insert(entry.item.id)
            added.insert(entry.item.id)
            let now = Date()
            for track in entry.tracks {
                markInLibrary(upsert(track), at: now)
            }
        }
        if !added.isEmpty {
            commit()
        }
        return added
    }

    func savedItems(kind: String) -> [MusicItem] {
        let target = kind
        let descriptor = FetchDescriptor<SavedItem>(
            predicate: #Predicate { $0.kindRaw == target },
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.item)
    }

    /// Zuletzt gespeicherte Alben, Playlists, Künstler:innen und Sender (mit Datum).
    func recentlySaved(limit: Int = 30) -> [(item: MusicItem, savedAt: Date)] {
        var descriptor = FetchDescriptor<SavedItem>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).compactMap { saved in
            saved.item.map { (item: $0, savedAt: saved.savedAt) }
        }
    }

    // MARK: - Zuletzt gespielt & Verlauf

    func recordRecent(_ origin: PlaybackOrigin) {
        let key = origin.key
        var descriptor = FetchDescriptor<RecentItem>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            existing.lastPlayedAt = Date()
            existing.originData = ModelCoding.encode(origin)
            existing.title = origin.title
        } else {
            context.insert(RecentItem(origin: origin))
            var old = FetchDescriptor<RecentItem>(sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)])
            old.fetchOffset = Self.recentLimit
            for item in (try? context.fetch(old)) ?? [] {
                context.delete(item)
            }
        }
        commit()
    }

    func recentOrigins(limit: Int = 20) -> [PlaybackOrigin] {
        var descriptor = FetchDescriptor<RecentItem>(sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.origin)
    }

    func recordPlay(_ track: Track, contextTitle: String?) {
        context.insert(PlayEvent(track: track, contextTitle: contextTitle))
        if let record = record(for: track.id) {
            record.playCount += 1
            record.lastPlayedAt = Date()
        }
        insertsSincePrune += 1
        if insertsSincePrune >= 50 {
            insertsSincePrune = 0
            var old = FetchDescriptor<PlayEvent>(sortBy: [SortDescriptor(\.playedAt, order: .reverse)])
            old.fetchOffset = Self.historyLimit
            for event in (try? context.fetch(old)) ?? [] {
                context.delete(event)
            }
        }
        commit()
    }

    func deletePlayEvent(_ event: PlayEvent) {
        context.delete(event)
        commit()
    }

    func clearHistory() {
        try? context.delete(model: PlayEvent.self)
        try? context.delete(model: RecentItem.self)
        commit()
    }

    func listeningEvents(limit: Int = 1500) -> [ListeningEvent] {
        var descriptor = FetchDescriptor<PlayEvent>(sortBy: [SortDescriptor(\.playedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return ((try? context.fetch(descriptor)) ?? []).compactMap { event in
            event.track.map { ListeningEvent(track: $0, playedAt: event.playedAt) }
        }
    }

    func recentlyPlayedTracks(limit: Int = 30) -> [Track] {
        var descriptor = FetchDescriptor<PlayEvent>(sortBy: [SortDescriptor(\.playedAt, order: .reverse)])
        descriptor.fetchLimit = limit * 3
        let tracks = ((try? context.fetch(descriptor)) ?? []).compactMap(\.track)
        return Array(tracks.uniqued(by: \.id).prefix(limit))
    }

    /// Hörprofil (Top-Genres und -Künstler:innen); zwischengespeichert bis zur nächsten Änderung.
    func listeningProfile() -> ListeningProfile {
        if let cache = profileCache, cache.revision == revision {
            return cache.profile
        }
        let profile = ListeningProfile.build(events: listeningEvents(limit: 800), favorites: favoriteTracks())
        profileCache = (revision, profile)
        return profile
    }

    // MARK: - Eigene Playlists

    func playlist(id: UUID) -> UserPlaylist? {
        let target = id
        var descriptor = FetchDescriptor<UserPlaylist>(predicate: #Predicate { $0.playlistID == target })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func allPlaylists() -> [UserPlaylist] {
        let descriptor = FetchDescriptor<UserPlaylist>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    @discardableResult
    func createPlaylist(name: String, details: String = "", tracks: [Track] = [], coverImageData: Data? = nil) -> UserPlaylist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = UserPlaylist(name: trimmed.isEmpty ? "Neue Playlist" : trimmed, details: details)
        playlist.coverImageData = coverImageData
        context.insert(playlist)
        append(tracks, to: playlist)
        commit()
        return playlist
    }

    func addTracks(_ tracks: [Track], to playlist: UserPlaylist) {
        guard !tracks.isEmpty else { return }
        append(tracks, to: playlist)
        playlist.updatedAt = Date()
        commit()
    }

    private func append(_ tracks: [Track], to playlist: UserPlaylist) {
        var position = (playlist.entries.map(\.position).max() ?? -1) + 1
        for track in tracks {
            let entry = PlaylistEntry(track: track, position: position)
            context.insert(entry)
            playlist.entries.append(entry)
            position += 1
        }
    }

    func removeEntries(at offsets: IndexSet, from playlist: UserPlaylist) {
        let ordered = playlist.orderedEntries
        let doomed = offsets.compactMap { ordered.indices.contains($0) ? ordered[$0] : nil }
        let doomedIDs = Set(doomed.map(\.entryID))
        playlist.entries.removeAll { doomedIDs.contains($0.entryID) }
        for entry in doomed {
            context.delete(entry)
        }
        for (index, entry) in playlist.orderedEntries.enumerated() {
            entry.position = index
        }
        playlist.updatedAt = Date()
        commit()
    }

    func moveEntries(in playlist: UserPlaylist, from source: IndexSet, to destination: Int) {
        var ordered = playlist.orderedEntries
        ordered.relocate(fromOffsets: source, toOffset: destination)
        for (index, entry) in ordered.enumerated() {
            entry.position = index
        }
        playlist.updatedAt = Date()
        commit()
    }

    func updatePlaylist(_ playlist: UserPlaylist, name: String, details: String, coverImageData: Data?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        playlist.name = trimmed.isEmpty ? playlist.name : trimmed
        playlist.details = details
        playlist.coverImageData = coverImageData
        playlist.updatedAt = Date()
        commit()
    }

    func deletePlaylist(_ playlist: UserPlaylist) {
        let key = PlaybackOrigin.userPlaylist(id: playlist.playlistID, name: playlist.name).key
        var descriptor = FetchDescriptor<RecentItem>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let recent = try? context.fetch(descriptor).first {
            context.delete(recent)
        }
        context.delete(playlist)
        commit()
    }

    @discardableResult
    func duplicatePlaylist(_ playlist: UserPlaylist) -> UserPlaylist {
        createPlaylist(
            name: "\(playlist.name) (Kopie)",
            details: playlist.details,
            tracks: playlist.tracks,
            coverImageData: playlist.coverImageData
        )
    }

    // MARK: - Suchverlauf

    func recordSearch(query: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return }
        let key = "q|\(text.lowercased())"
        upsertSearch(key: key) { SearchHistoryEntry(query: text) }
    }

    func recordSearch(item: MusicItem) {
        upsertSearch(key: "i|\(item.id)") { SearchHistoryEntry(item: item) }
    }

    private func upsertSearch(key: String, make: () -> SearchHistoryEntry) {
        let target = key
        var descriptor = FetchDescriptor<SearchHistoryEntry>(predicate: #Predicate { $0.key == target })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            existing.searchedAt = Date()
        } else {
            context.insert(make())
            var old = FetchDescriptor<SearchHistoryEntry>(sortBy: [SortDescriptor(\.searchedAt, order: .reverse)])
            old.fetchOffset = Self.searchHistoryLimit
            for entry in (try? context.fetch(old)) ?? [] {
                context.delete(entry)
            }
        }
        commit()
    }

    func recentSearchQueries(limit: Int = 8) -> [String] {
        var descriptor = FetchDescriptor<SearchHistoryEntry>(sortBy: [SortDescriptor(\.searchedAt, order: .reverse)])
        descriptor.fetchLimit = 40
        return Array(((try? context.fetch(descriptor)) ?? []).filter { $0.itemData == nil }.map(\.text).prefix(limit))
    }

    func deleteSearchEntry(_ entry: SearchHistoryEntry) {
        context.delete(entry)
        commit()
    }

    func clearSearchHistory() {
        try? context.delete(model: SearchHistoryEntry.self)
        commit()
    }

    // MARK: - Radiosender

    func isFavoriteStation(_ stationID: String) -> Bool { favoriteStationIDs.contains(stationID) }

    @discardableResult
    func toggleFavoriteStation(_ station: RadioStation) -> Bool {
        let target = station.id
        var descriptor = FetchDescriptor<FavoriteStation>(predicate: #Predicate { $0.stationID == target })
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            context.delete(existing)
            favoriteStationIDs.remove(station.id)
            commit()
            return false
        }
        context.insert(FavoriteStation(station: station))
        favoriteStationIDs.insert(station.id)
        commit()
        return true
    }

    func favoriteStations() -> [RadioStation] {
        let descriptor = FetchDescriptor<FavoriteStation>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.station)
    }

    // MARK: - Downloads

    /// Lokale Datei eines geladenen Titels (falls vorhanden).
    func downloadedFileURL(for trackID: String) -> URL? {
        guard let name = downloadedFiles[trackID] else { return nil }
        let url = FileLocations.downloads.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func registerDownload(_ track: Track, fileName: String, size: Int64) {
        let record = upsert(track)
        record.downloadFileName = fileName
        record.downloadedAt = Date()
        record.downloadSize = size
        markInLibrary(record)
        downloadedFiles[track.id] = fileName
        commit()
    }

    func removeDownload(_ trackID: String) {
        guard let record = record(for: trackID) else { return }
        if let file = record.downloadFileName {
            deleteDownloadFile(file)
        }
        record.downloadFileName = nil
        record.downloadedAt = nil
        record.downloadSize = 0
        downloadedFiles[trackID] = nil
        commit()
    }

    func removeAllDownloads() {
        let descriptor = FetchDescriptor<LibraryTrack>(predicate: #Predicate { $0.downloadFileName != nil })
        for record in (try? context.fetch(descriptor)) ?? [] {
            if let file = record.downloadFileName {
                deleteDownloadFile(file)
            }
            record.downloadFileName = nil
            record.downloadedAt = nil
            record.downloadSize = 0
        }
        downloadedFiles = [:]
        commit()
    }

    func downloadedRecords() -> [LibraryTrack] {
        let descriptor = FetchDescriptor<LibraryTrack>(
            predicate: #Predicate { $0.downloadFileName != nil },
            sortBy: [SortDescriptor(\.downloadedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    private func deleteDownloadFile(_ name: String) {
        try? FileManager.default.removeItem(at: FileLocations.downloads.appendingPathComponent(name))
    }

    // MARK: - Importierte Dateien

    func addLocalTracks(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let now = Date()
        for track in tracks {
            let record = upsert(track)
            record.localFileName = track.localFileName
            markInLibrary(record, at: now)
        }
        commit()
    }

    func localRecords() -> [LibraryTrack] {
        let descriptor = FetchDescriptor<LibraryTrack>(
            predicate: #Predicate { $0.localFileName != nil },
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func knownLocalFileNames() -> Set<String> {
        Set(localRecords().compactMap(\.localFileName))
    }

    /// Löscht eine importierte Datei samt Eintrag, Cover und Songtext.
    func deleteLocalTrack(_ trackID: String) {
        guard let record = record(for: trackID) else { return }
        if let file = record.localFileName {
            let url = FileLocations.importedMusic.appendingPathComponent(file)
            try? FileManager.default.removeItem(at: url)
            let lrc = url.deletingPathExtension().appendingPathExtension("lrc")
            try? FileManager.default.removeItem(at: lrc)
        }
        if let track = record.track, let artworkURL = track.artwork?.best, let fileURL = FileLocations.resolveLocalArtwork(artworkURL) {
            try? FileManager.default.removeItem(at: fileURL)
        }
        libraryIDs.remove(trackID)
        favoriteIDs.remove(trackID)
        downloadedFiles[trackID] = nil
        context.delete(record)
        commit()
    }

    // MARK: - Wiedergabe-Adressen

    /// Beste Wiedergabe-Adresse: importierte Datei → Download → Stream.
    func playbackURL(for track: Track) -> URL? {
        if let localName = track.localFileName ?? (track.isLocal ? track.sourceID : nil) {
            let url = FileLocations.importedMusic.appendingPathComponent(localName)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            return nil
        }
        if let file = downloadedFileURL(for: track.id) {
            return file
        }
        return track.streamURL
    }

    /// Ist der Titel ohne Internet abspielbar?
    func isAvailableOffline(_ track: Track) -> Bool {
        track.isLocal || track.localFileName != nil || downloadedFiles[track.id] != nil
    }

    // MARK: - Automatische Mixe

    func smartMixTracks(_ mix: SmartMix, catalog: MusicCatalog) async -> [Track] {
        switch mix {
        case .favoritesMix:
            let mostPlayed = SmartMixBuilder.mostPlayed(events: listeningEvents(limit: 1500), limit: 40)
            let favorites = favoriteTracks()
            // Ohne genug Lieblingssongs füllen Songs aus der Mediathek den Mix auf.
            let fill = favorites.count + mostPlayed.count < 50 ? libraryTracks() : []
            return SmartMixBuilder.favoritesMix(
                favorites: favorites,
                mostPlayed: mostPlayed,
                library: fill,
                seed: SmartMixBuilder.weekSeed()
            )
        case .rediscover:
            return SmartMixBuilder.rediscover(events: listeningEvents(limit: Self.historyLimit))
        case .mostPlayed:
            return SmartMixBuilder.mostPlayed(events: listeningEvents(limit: Self.historyLimit))
        case .recentlyAdded:
            return Array(libraryTracks().prefix(50))
        case .discoveryMix:
            let profile = listeningProfile()
            let known = libraryIDs.union(listeningEvents(limit: 500).map(\.track.id))
            return await catalog.discoveryMix(profile: profile, knownTrackIDs: known, limit: 40)
        case .chillMix:
            return await catalog.chillMix(profile: listeningProfile(), limit: 40)
        }
    }

    /// Kann der Mix mit den vorhandenen Daten gefüllt werden?
    func canBuild(_ mix: SmartMix) -> Bool {
        switch mix {
        case .favoritesMix: return !favoriteIDs.isEmpty || !libraryIDs.isEmpty
        case .rediscover, .mostPlayed: return !listeningEvents(limit: 2).isEmpty
        case .recentlyAdded: return !libraryIDs.isEmpty
        case .discoveryMix, .chillMix: return true
        }
    }
}
