import Foundation

/// Liest Exportdateien anderer Musikdienste und macht daraus Playlists mit Titel-Metadaten.
///
/// Unterstützt:
/// - Spotify-Datenexport („Playlist1.json“, „YourLibrary.json“, „StreamingHistory_music_0.json“,
///   erweiterter Verlauf „Streaming_History_Audio_….json“)
/// - CSV von Exportify, TuneMyMusic, Soundiiz und ähnlichen Werkzeugen
/// - Google Takeout für YouTube Music („music library songs.csv“, Playlist-CSVs im alten und neuen Format,
///   „watch-history.json“)
/// - M3U/M3U8, PLS und Textlisten („Interpret - Titel“ oder Links von YouTube, SoundCloud, Spotify)
public enum TransferFileParser {
    /// Normalisierte Spaltennamen verschiedener Exportwerkzeuge.
    enum Columns {
        static let title = ["track name", "song title", "title", "song", "song name", "track title", "track", "name", "titel", "songtitel", "trackname", "master_metadata_track_name"]
        static let artist = ["artist name(s)", "artist names", "artist name", "artist", "artists", "artist(s)", "interpret", "interpreten", "künstler", "kuenstler", "creator", "album artist name(s)", "uploader"]
        static let album = ["album name", "album title", "album", "release", "albumtitel"]
        static let duration = ["duration (ms)", "track duration (ms)", "duration_ms", "duration ms", "length (ms)", "duration", "length", "dauer", "länge", "laenge", "time"]
        static let isrc = ["isrc"]
        static let videoID = ["video id", "videoid", "video_id", "youtube id", "youtube video id"]
        static let playlist = ["playlist name", "playlist", "playlist title", "playlistname"]
        static let url = ["url", "link", "track url", "permalink", "permalink url", "permalink_url", "source url", "youtube url", "soundcloud url", "spotify url"]
        static let spotifyURI = ["track uri", "spotify uri", "uri", "spotify id", "spotify - id"]
        static let playlistID = ["playlist id"]
        static let playlistMetaTitle = ["title", "playlist title (original)", "playlist title"]
    }

    /// Namen, die auf gelikte Titel hinweisen (normalisiert).
    static let likedNames: Set<String> = [
        "liked songs", "lieblingssongs", "liked music", "your likes", "liked videos", "gefallt mir",
        "mag ich", "favorites", "favourites", "favoriten", "likes", "liked", "liked tracks", "loved tracks"
    ]

    /// Unterstützte Dateiendungen (für die Ordnerauswahl in der App).
    public static let supportedExtensions: Set<String> = ["json", "csv", "tsv", "m3u", "m3u8", "pls", "txt"]

    // MARK: - Einstieg

    /// Liest eine Datei.
    /// - Parameter service: Vom Nutzer gewählter Dienst; wird verwendet, wenn das Format keinen Dienst verrät.
    public static func parse(data: Data, fileName: String, service: TransferService = .file) -> TransferParseResult {
        let fileExtension = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        if fileExtension == "json" {
            return parseJSON(data: data, fileName: fileName, service: service)
        }
        guard let text = decodeText(data) else {
            return TransferParseResult(warnings: ["„\(fileName)“ konnte nicht gelesen werden (unbekannte Zeichenkodierung)."])
        }
        switch fileExtension {
        case "csv", "tsv":
            return parseCSV(text, fileName: fileName, service: service)
        case "m3u", "m3u8":
            return parseM3U(text, fileName: fileName, service: service)
        case "pls":
            return parsePLS(text, fileName: fileName, service: service)
        case "txt", "":
            return parseText(text, name: playlistName(fromFileName: fileName), service: service)
        default:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
                return parseJSON(data: data, fileName: fileName, service: service)
            }
            return TransferParseResult(warnings: ["„\(fileName)“: Dateiformat wird nicht unterstützt. Erlaubt sind CSV, JSON, M3U, PLS und TXT."])
        }
    }

    /// Liest eingefügten Text (Links, „Interpret - Titel“-Zeilen oder CSV).
    public static func parse(text: String, name: String = "Eingefügte Titel", service: TransferService = .file) -> TransferParseResult {
        parseText(text, name: name, service: service)
    }

    /// Erkennt UTF-8, UTF-16 (mit BOM) und Windows-1252.
    public static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Playlist-Name aus dem Dateinamen („Road_Trip-videos.csv“ → „Road Trip“).
    public static func playlistName(fromFileName fileName: String) -> String {
        var name = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        for suffix in ["-videos", " videos", "-Videos", " - Videos"] where name.hasSuffix(suffix) && name.count > suffix.count {
            name.removeLast(suffix.count)
        }
        name = name.replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if name == name.lowercased(), let first = name.first {
            name = first.uppercased() + name.dropFirst()
        }
        return name.isEmpty ? "Importierte Playlist" : name
    }

    // MARK: - JSON

    static func parseJSON(data: Data, fileName: String, service: TransferService) -> TransferParseResult {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return TransferParseResult(warnings: ["„\(fileName)“ ist keine gültige JSON-Datei."])
        }
        if let dictionary = object as? [String: Any] {
            if let playlists = dictionary["playlists"] as? [[String: Any]] {
                return spotifyPlaylists(playlists)
            }
            if dictionary["tracks"] is [[String: Any]] {
                return spotifyLibrary(dictionary)
            }
        }
        if let array = object as? [[String: Any]] {
            if array.isEmpty {
                return TransferParseResult(warnings: ["„\(fileName)“ enthält keine Einträge."])
            }
            if array.contains(where: { $0["msPlayed"] != nil || $0["ms_played"] != nil }) {
                return spotifyStreamingHistory(array)
            }
            if array.contains(where: { $0["titleUrl"] != nil || $0["header"] != nil }) {
                return youtubeWatchHistory(array, fileName: fileName)
            }
        }
        return TransferParseResult(warnings: [
            "„\(fileName)“ enthält keine bekannten Musikdaten. Erwartet werden Spotify-Playlists („Playlist1.json“), die Spotify-Mediathek („YourLibrary.json“), ein Wiedergabeverlauf oder der YouTube-Verlauf („watch-history.json“)."
        ])
    }

    static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let int as Int: return Double(int)
        case let double as Double: return double
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text)
        default: return nil
        }
    }

    static func spotifyPlaylists(_ playlists: [[String: Any]]) -> TransferParseResult {
        var result = TransferParseResult()
        var skippedOther = 0
        for playlist in playlists {
            let name = string(playlist["name"]) ?? "Spotify-Playlist"
            let items = playlist["items"] as? [[String: Any]] ?? []
            var entries: [TransferEntry] = []
            for item in items {
                if let track = item["track"] as? [String: Any], let title = string(track["trackName"]) {
                    entries.append(TransferEntry(
                        title: title,
                        artist: string(track["artistName"]) ?? "",
                        album: string(track["albumName"])
                    ))
                } else if let local = item["localTrack"] as? [String: Any],
                          let uri = string(local["uri"]),
                          let entry = spotifyLocalTrack(uri: uri) {
                    entries.append(entry)
                } else {
                    skippedOther += 1
                }
            }
            result.playlists.append(TransferPlaylist(
                name: name,
                details: string(playlist["description"])?.strippingHTML,
                kind: likedNames.contains(name.normalizedForSearch) ? .likedSongs : .playlist,
                service: .spotify,
                entries: entries
            ))
        }
        if skippedOther > 0 {
            result.warnings.append("\(skippedOther) Podcast-Folgen oder Hörbücher wurden übersprungen – übernommen werden nur Musiktitel.")
        }
        return result
    }

    static func spotifyLibrary(_ dictionary: [String: Any]) -> TransferParseResult {
        var result = TransferParseResult()
        let tracks = dictionary["tracks"] as? [[String: Any]] ?? []
        let entries = tracks.compactMap { track -> TransferEntry? in
            guard let title = string(track["track"]) else { return nil }
            return TransferEntry(title: title, artist: string(track["artist"]) ?? "", album: string(track["album"]))
        }
        if !entries.isEmpty {
            result.playlists.append(TransferPlaylist(
                name: "Lieblingssongs",
                details: "Gespeicherte Titel aus deiner Spotify-Mediathek",
                kind: .likedSongs,
                service: .spotify,
                entries: entries
            ))
        }
        let albums = (dictionary["albums"] as? [[String: Any]])?.count ?? 0
        let artists = (dictionary["artists"] as? [[String: Any]])?.count ?? 0
        if albums + artists > 0 {
            result.warnings.append("Gespeicherte Alben (\(albums)) und Künstler:innen (\(artists)) werden nicht automatisch übernommen – Klang übernimmt Titel und Playlists.")
        }
        return result
    }

    /// „spotify:local:Interpret:Album:Titel:215“ (Bestandteile URL-kodiert, „+“ = Leerzeichen).
    static func spotifyLocalTrack(uri: String) -> TransferEntry? {
        let parts = uri.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 5, parts[0] == "spotify", parts[1] == "local" else { return nil }
        func decode(_ value: String) -> String {
            let spaced = value.replacingOccurrences(of: "+", with: " ")
            return spaced.removingPercentEncoding ?? spaced
        }
        let title = decode(parts[4])
        guard !title.isEmpty else { return nil }
        let duration = parts.count > 5 ? Double(parts[5]) : nil
        return TransferEntry(title: title, artist: decode(parts[2]), album: decode(parts[3]).nonEmpty, duration: duration)
    }

    static func spotifyStreamingHistory(_ array: [[String: Any]]) -> TransferParseResult {
        var result = TransferParseResult()
        for element in array {
            guard let title = string(element["trackName"]) ?? string(element["master_metadata_track_name"]),
                  let artist = string(element["artistName"]) ?? string(element["master_metadata_album_artist_name"])
            else { continue }
            let milliseconds = number(element["msPlayed"]) ?? number(element["ms_played"]) ?? 0
            let entry = TransferEntry(title: title, artist: artist, album: string(element["master_metadata_album_album_name"]))
            result.addHistory(entry, service: .spotify, plays: milliseconds >= 30_000 ? 1 : 0, milliseconds: milliseconds)
        }
        if result.history.isEmpty {
            result.warnings.append("Der Wiedergabeverlauf enthält keine Musiktitel.")
        }
        return result
    }

    static func youtubeWatchHistory(_ array: [[String: Any]], fileName: String) -> TransferParseResult {
        var result = TransferParseResult()
        var otherVideos = 0
        for element in array {
            let header = string(element["header"]) ?? ""
            let products = element["products"] as? [String] ?? []
            guard header == "YouTube Music" || products.contains("YouTube Music") else {
                otherVideos += 1
                continue
            }
            guard let urlString = string(element["titleUrl"]),
                  let url = URL(string: urlString),
                  case .youtubeVideo(let id) = TransferLinkParser.classify(url)
            else { continue }
            let channel = (element["subtitles"] as? [[String: Any]])?.first.flatMap { string($0["name"]) }
            var entry = TransferEntry(title: "", artist: "", youtubeVideoID: id, link: url)
            if let rawTitle = string(element["title"]), let title = strippedHistoryTitle(rawTitle), title != urlString {
                let split = TrackTitleCleaner.splitVideoTitle(title, channel: channel)
                entry.title = split.title
                entry.artist = split.artist
            }
            result.addHistory(entry, service: .youtubeMusic, plays: 1, milliseconds: 0)
        }
        if result.history.isEmpty {
            result.warnings.append(otherVideos > 0
                ? "„\(fileName)“ enthält keine YouTube-Music-Einträge (nur YouTube-Videos)."
                : "„\(fileName)“ enthält keine Einträge.")
        }
        return result
    }

    /// Entfernt „Watched …“ bzw. „… angesehen“ aus Takeout-Verlaufstiteln. Unbekannte Formulierungen → `nil`
    /// (der Titel wird dann über die Video-ID ermittelt).
    static func strippedHistoryTitle(_ title: String) -> String? {
        let prefixes = ["Watched ", "Angesehen: ", "Hat sich ", "Du hast "]
        for prefix in prefixes where title.hasPrefix(prefix) {
            var value = String(title.dropFirst(prefix.count))
            for suffix in [" angesehen", " angeschaut"] where value.hasSuffix(suffix) {
                value.removeLast(suffix.count)
            }
            return value.trimmingCharacters(in: .whitespaces).nonEmpty
        }
        for suffix in [" angesehen", " angeschaut"] where title.hasSuffix(suffix) {
            return String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces).nonEmpty
        }
        return nil
    }

    // MARK: - CSV

    static func parseCSV(_ text: String, fileName: String, service: TransferService) -> TransferParseResult {
        let rows = CSVParser.parse(text)
        var blocks: [[[String]]] = [[]]
        for row in rows {
            if CSVParser.isBlank(row) {
                if !(blocks.last?.isEmpty ?? true) { blocks.append([]) }
            } else {
                blocks[blocks.count - 1].append(row)
            }
        }

        var result = TransferParseResult()
        var name = playlistName(fromFileName: fileName)
        var details: String?
        var foundTable = false
        var onlyPlaylistIndex = false

        for block in blocks {
            guard let table = CSVTable(rows: block) else { continue }

            // Google Takeout: Metadaten-Block (altes Format) oder „playlists.csv“ (neues Format)
            if table.has(Columns.playlistID), !table.has(Columns.videoID) {
                if table.rows.count == 1, let title = table.value(table.rows[0], table.column(Columns.playlistMetaTitle)) {
                    name = title
                    details = table.value(table.rows[0], table.column(["description"]))
                } else {
                    onlyPlaylistIndex = true
                }
                continue
            }

            let titleColumn = table.column(Columns.title)
            let videoColumn = table.column(Columns.videoID)
            let urlColumn = table.column(Columns.url)
            let uriColumn = table.column(Columns.spotifyURI)
            guard titleColumn != nil || videoColumn != nil || urlColumn != nil else { continue }
            foundTable = true

            let artistColumns: [Int] = table.has(["artist name 1"])
                ? table.columns(withPrefix: "artist name ")
                : (table.column(Columns.artist).map { [$0] } ?? [])
            let albumColumn = table.column(Columns.album)
            let durationColumn = table.column(Columns.duration)
            let durationHeader = durationColumn.map { table.headers[$0] }
            let isrcColumn = table.column(Columns.isrc)
            let playlistColumn = table.column(Columns.playlist)

            var detected = service
            if videoColumn != nil { detected = .youtubeMusic }
            if uriColumn != nil, table.rows.prefix(5).contains(where: { table.value($0, uriColumn)?.hasPrefix("spotify:") == true }) {
                detected = .spotify
            } else if uriColumn.map({ table.headers[$0] }) == "spotify id" {
                detected = .spotify
            }

            var grouped: [(name: String, entries: [TransferEntry])] = []
            var groupIndex: [String: Int] = [:]
            var skipped = 0

            for row in table.rows {
                guard let entry = makeEntry(
                    row: row,
                    table: table,
                    titleColumn: titleColumn,
                    artistColumns: artistColumns,
                    albumColumn: albumColumn,
                    durationColumn: durationColumn,
                    durationHeader: durationHeader,
                    isrcColumn: isrcColumn,
                    videoColumn: videoColumn,
                    urlColumn: urlColumn,
                    uriColumn: uriColumn
                ) else {
                    skipped += 1
                    continue
                }
                let groupName = table.value(row, playlistColumn) ?? name
                if let index = groupIndex[groupName] {
                    grouped[index].entries.append(entry)
                } else {
                    groupIndex[groupName] = grouped.count
                    grouped.append((groupName, [entry]))
                }
            }

            for group in grouped {
                let normalized = group.name.normalizedForSearch
                let isLibrary = normalized == "music library songs" || normalized == "music library"
                let kind: TransferPlaylist.Kind = isLibrary ? .library : (likedNames.contains(normalized) ? .likedSongs : .playlist)
                let displayName: String
                switch kind {
                case .library: displayName = "Mediathek"
                case .likedSongs: displayName = "Lieblingssongs"
                case .playlist: displayName = group.name
                }
                result.playlists.append(TransferPlaylist(
                    name: displayName,
                    details: details,
                    kind: kind,
                    service: detected,
                    entries: group.entries
                ))
            }
            if skipped > 0 {
                result.warnings.append("„\(fileName)“: \(skipped) Zeilen ohne Titel übersprungen.")
            }
        }

        if !foundTable {
            if onlyPlaylistIndex {
                result.warnings.append("„\(fileName)“ enthält nur die Liste deiner Playlists. Wähle zusätzlich die Dateien „…-videos.csv“ aus dem Takeout-Ordner „Playlists“ aus.")
            } else {
                result.warnings.append("„\(fileName)“: keine Spalten für Titel, Video-ID oder Link gefunden.")
            }
        }
        return result
    }

    static func makeEntry(
        row: [String],
        table: CSVTable,
        titleColumn: Int?,
        artistColumns: [Int],
        albumColumn: Int?,
        durationColumn: Int?,
        durationHeader: String?,
        isrcColumn: Int?,
        videoColumn: Int?,
        urlColumn: Int?,
        uriColumn: Int?
    ) -> TransferEntry? {
        let title = table.value(row, titleColumn) ?? ""
        let artist = artistColumns.compactMap { table.value(row, $0) }.joined(separator: ", ")
        let videoID = table.value(row, videoColumn).flatMap { TransferLinkParser.isValidVideoID($0) ? $0 : nil }
        let link = table.value(row, urlColumn).flatMap(TransferLinkParser.url(from:))

        if title.isEmpty {
            if let videoID {
                return TransferEntry(title: "", artist: "", youtubeVideoID: videoID)
            }
            if let link, let entry = TransferLinkParser.entry(for: link) {
                return entry
            }
            if let uri = table.value(row, uriColumn), let entry = spotifyLocalTrack(uri: uri) {
                return entry
            }
            return nil
        }
        return TransferEntry(
            title: title,
            artist: artist,
            album: table.value(row, albumColumn),
            duration: parseDuration(table.value(row, durationColumn), header: durationHeader),
            isrc: table.value(row, isrcColumn),
            youtubeVideoID: videoID,
            link: link
        )
    }

    /// Dauer aus Millisekunden, Sekunden oder „m:ss“/„h:mm:ss“.
    public static func parseDuration(_ value: String?, header: String?) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if value.contains(":") {
            let parts = value.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty, parts.count <= 3 else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        guard let number = Double(value.replacingOccurrences(of: ",", with: ".")), number > 0 else { return nil }
        if header?.contains("ms") == true || number > 36_000 {
            return number / 1000
        }
        return number
    }

    // MARK: - M3U / PLS / Text

    static func parseM3U(_ text: String, fileName: String, service: TransferService) -> TransferParseResult {
        var entries: [TransferEntry] = []
        var name = playlistName(fromFileName: fileName)
        var pending: (duration: TimeInterval?, artist: String, title: String)?
        var detected = service

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF:") {
                let info = String(line.dropFirst("#EXTINF:".count))
                guard let comma = info.firstIndex(of: ",") else { continue }
                let durationToken = info[..<comma].split(separator: " ").first.map(String.init) ?? ""
                let display = String(info[info.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                let split = splitArtistTitle(display)
                let duration = Double(durationToken).flatMap { $0 > 0 ? $0 : nil }
                pending = (duration, split.artist, split.title)
                continue
            }
            if line.hasPrefix("#PLAYLIST:") {
                name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespaces).nonEmpty ?? name
                continue
            }
            if line.hasPrefix("#") { continue }

            if TransferLinkParser.looksLikeLink(line), let url = TransferLinkParser.url(from: line) {
                if let info = pending, !info.title.isEmpty {
                    entries.append(TransferEntry(title: info.title, artist: info.artist, duration: info.duration, link: url))
                } else if let entry = TransferLinkParser.entry(for: url) {
                    entries.append(entry)
                }
                detected = detectService(for: url) ?? detected
            } else if let info = pending, !info.title.isEmpty {
                entries.append(TransferEntry(title: info.title, artist: info.artist, duration: info.duration))
            } else if let entry = entryFromPath(line) {
                entries.append(entry)
            }
            pending = nil
        }

        guard !entries.isEmpty else {
            return TransferParseResult(warnings: ["„\(fileName)“ enthält keine Titel."])
        }
        return TransferParseResult(playlists: [TransferPlaylist(name: name, service: detected, entries: entries)])
    }

    static func parsePLS(_ text: String, fileName: String, service: TransferService) -> TransferParseResult {
        var files: [Int: String] = [:]
        var titles: [Int: String] = [:]
        var lengths: [Int: Double] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].lowercased()
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("file"), let index = Int(key.dropFirst(4)) {
                files[index] = value
            } else if key.hasPrefix("title"), let index = Int(key.dropFirst(5)) {
                titles[index] = value
            } else if key.hasPrefix("length"), let index = Int(key.dropFirst(6)) {
                lengths[index] = Double(value)
            }
        }
        var entries: [TransferEntry] = []
        for index in Set(files.keys).union(titles.keys).sorted() {
            if let title = titles[index], !title.isEmpty {
                let split = splitArtistTitle(title)
                let duration = lengths[index].flatMap { $0 > 0 ? $0 : nil }
                let link = files[index].flatMap { TransferLinkParser.looksLikeLink($0) ? TransferLinkParser.url(from: $0) : nil }
                entries.append(TransferEntry(title: split.title, artist: split.artist, duration: duration, link: link))
            } else if let file = files[index] {
                if TransferLinkParser.looksLikeLink(file), let url = TransferLinkParser.url(from: file), let entry = TransferLinkParser.entry(for: url) {
                    entries.append(entry)
                } else if let entry = entryFromPath(file) {
                    entries.append(entry)
                }
            }
        }
        guard !entries.isEmpty else {
            return TransferParseResult(warnings: ["„\(fileName)“ enthält keine Titel."])
        }
        return TransferParseResult(playlists: [TransferPlaylist(name: playlistName(fromFileName: fileName), service: service, entries: entries)])
    }

    static func parseText(_ text: String, name: String, service: TransferService) -> TransferParseResult {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let firstLine = lines.first else {
            return TransferParseResult(warnings: ["Es wurden keine Titel gefunden."])
        }
        // Tabelle mit bekannter Kopfzeile → CSV
        let headerCells = CSVParser.parse(firstLine).first?.map(CSVTable.normalizeHeader) ?? []
        if headerCells.count > 1,
           headerCells.contains(where: { Columns.title.contains($0) || Columns.videoID.contains($0) }) {
            return parseCSV(text, fileName: name + ".csv", service: service)
        }

        var entries: [TransferEntry] = []
        var warnings: [String] = []
        var detected = service
        for line in lines {
            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let links = tokens.filter(TransferLinkParser.looksLikeLink)
            if !links.isEmpty {
                for token in links {
                    guard let url = TransferLinkParser.url(from: token) else { continue }
                    if let entry = TransferLinkParser.entry(for: url) {
                        entries.append(entry)
                        detected = detectService(for: url) ?? detected
                    } else if let warning = TransferLinkParser.warning(for: url), !warnings.contains(warning) {
                        warnings.append(warning)
                    }
                }
                continue
            }
            let cleaned = stripListMarker(line)
            guard !cleaned.isEmpty else { continue }
            let split = cleaned.contains("\t")
                ? splitArtistTitle(cleaned.replacingOccurrences(of: "\t", with: " - "))
                : splitArtistTitle(cleaned)
            entries.append(TransferEntry(title: split.title, artist: split.artist))
        }
        guard !entries.isEmpty else {
            return TransferParseResult(warnings: warnings.isEmpty ? ["Es wurden keine Titel gefunden."] : warnings)
        }
        return TransferParseResult(
            playlists: [TransferPlaylist(name: name, service: detected, entries: entries)],
            warnings: warnings
        )
    }

    // MARK: - Hilfsfunktionen

    /// „Interpret - Titel“ → (Interpret, Titel). Ohne Trenner: nur Titel.
    public static func splitArtistTitle(_ text: String) -> (artist: String, title: String) {
        for separator in [" - ", " – ", " — ", " -- "] {
            if let range = text.range(of: separator) {
                let artist = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let title = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !artist.isEmpty, !title.isEmpty { return (artist, title) }
            }
        }
        return ("", text.trimmingCharacters(in: .whitespaces))
    }

    /// Entfernt Aufzählungszeichen („1. “, „- “, „• “).
    static func stripListMarker(_ line: String) -> String {
        var value = line
        if let range = value.range(of: #"^(\d{1,4}[.)]\s+|[-•*·]\s+)"#, options: .regularExpression) {
            value.removeSubrange(range)
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    /// Eintrag aus einem Dateipfad („Interpret/Album/01 Titel.mp3“ oder „Interpret - Titel.flac“).
    static func entryFromPath(_ path: String) -> TransferEntry? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard let file = components.last else { return nil }
        var base = file.cleanedFileTitle
        if let range = base.range(of: #"^(\d{1,3}\s*[-.]\s+|\d{1,3}\s*_\s*|0\d\s+)"#, options: .regularExpression) {
            base.removeSubrange(range)
        }
        guard !base.isEmpty else { return nil }
        let split = splitArtistTitle(base)
        if !split.artist.isEmpty {
            return TransferEntry(title: split.title, artist: split.artist)
        }
        if components.count >= 3 {
            return TransferEntry(title: base, artist: components[components.count - 3], album: components[components.count - 2])
        }
        return TransferEntry(title: base, artist: "")
    }

    static func detectService(for url: URL) -> TransferService? {
        switch TransferLinkParser.classify(url) {
        case .youtubeVideo, .youtubePlaylist: return .youtubeMusic
        case .soundcloudTrack, .soundcloudCollection: return .soundcloud
        case .spotifyTrack, .spotifyCollection: return .spotify
        case .other: return nil
        }
    }
}

// MARK: - Verlauf & Nachbearbeitung

/// Aufsummierter Wiedergabeverlauf eines Titels.
public struct ListeningHistoryItem: Hashable, Sendable, Codable {
    public var entry: TransferEntry
    public var plays: Int
    public var milliseconds: Double
}

extension TransferParseResult {
    mutating func addHistory(_ entry: TransferEntry, service: TransferService, plays: Int, milliseconds: Double) {
        let key = "\(service.rawValue)|\(entry.youtubeVideoID ?? entry.matchKey)"
        if var item = history[key] {
            item.plays += plays
            item.milliseconds += milliseconds
            if item.entry.title.isEmpty, !entry.title.isEmpty { item.entry = entry }
            history[key] = item
        } else {
            history[key] = ListeningHistoryItem(entry: entry, plays: plays, milliseconds: milliseconds)
        }
    }

    /// Bereitet das Ergebnis nach dem Einlesen aller Dateien auf:
    /// - ergänzt Takeout-Playlists (nur Video-IDs) mit Titeln aus „music library songs.csv“
    /// - erzeugt „Meistgehört“-Playlists aus Wiedergabeverläufen (Top 100)
    /// - entfernt doppelte Einträge innerhalb einer Playlist und leere Playlists
    public func finalized(topHistoryCount: Int = 100) -> TransferParseResult {
        var output = self

        // 1. Video-IDs mit bekannten Metadaten auffüllen
        var known: [String: TransferEntry] = [:]
        for playlist in playlists {
            for entry in playlist.entries where !entry.title.isEmpty {
                if let id = entry.youtubeVideoID, known[id] == nil { known[id] = entry }
            }
        }
        for item in history.values where !item.entry.title.isEmpty {
            if let id = item.entry.youtubeVideoID, known[id] == nil { known[id] = item.entry }
        }
        if !known.isEmpty {
            for playlistIndex in output.playlists.indices {
                for entryIndex in output.playlists[playlistIndex].entries.indices {
                    let entry = output.playlists[playlistIndex].entries[entryIndex]
                    if entry.title.isEmpty, let id = entry.youtubeVideoID, var filled = known[id] {
                        filled.youtubeVideoID = id
                        filled.link = entry.link ?? filled.link
                        output.playlists[playlistIndex].entries[entryIndex] = filled
                    }
                }
            }
        }

        // 2. Verlauf → „Meistgehört“
        for service in TransferService.allCases {
            let items = history.filter { $0.key.hasPrefix(service.rawValue + "|") }.map(\.value)
            guard !items.isEmpty else { continue }
            let top = items
                .filter { $0.plays > 0 }
                .sorted { lhs, rhs in
                    if lhs.plays != rhs.plays, service == .youtubeMusic { return lhs.plays > rhs.plays }
                    if lhs.milliseconds != rhs.milliseconds { return lhs.milliseconds > rhs.milliseconds }
                    return lhs.plays > rhs.plays
                }
                .prefix(topHistoryCount)
                .map { item -> TransferEntry in
                    if item.entry.title.isEmpty, let id = item.entry.youtubeVideoID, var filled = known[id] {
                        filled.youtubeVideoID = id
                        return filled
                    }
                    return item.entry
                }
            guard !top.isEmpty else { continue }
            output.playlists.append(TransferPlaylist(
                name: "Meistgehört auf \(service.displayName)",
                details: "Deine \(top.count) meistgehörten Titel laut Wiedergabeverlauf",
                kind: .playlist,
                service: service,
                entries: Array(top)
            ))
        }
        output.history = [:]

        // 3. Duplikate und leere Playlists entfernen
        output.playlists = output.playlists.compactMap { playlist in
            var copy = playlist
            copy.entries = playlist.entries.uniqued(by: \.matchKey)
            return copy.entries.isEmpty ? nil : copy
        }
        return output
    }
}
