import Compression
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import KlangCore

/// Ziele innerhalb des Übertragungs-Sheets.
enum TransferRoute: Hashable {
    /// Dienstauswahl (z. B. um weitere Daten hinzuzufügen).
    case services
    /// Anleitung und Importwege eines Dienstes.
    case service(TransferService)
    /// Direkte Verbindung mit dem Spotify-Konto.
    case spotify
    /// Links oder Titellisten einfügen.
    case paste(TransferService)
    /// Ein gespeicherter Bericht.
    case report(Date)
    /// Gefundene und fehlende Titel einer Playlist aus einem Bericht.
    case result(reportDate: Date, resultID: String)
    /// Eingelesene Titel einer Liste (vor dem Abgleich).
    case entries(String)
}

/// Steuert die Übertragung einer Mediathek aus Spotify, YouTube Music, SoundCloud oder Dateien:
/// Einlesen → Prüfen → Abgleich mit den freien Quellen → Playlists, Lieblingssongs und Mediathek anlegen.
///
/// Das Modell gehört zu `AppServices`, damit ein laufender Abgleich weiterläuft,
/// wenn das Sheet geschlossen wird.
@MainActor
@Observable
final class LibraryTransferModel {
    enum Step: Equatable {
        /// Dienst wählen und Daten einlesen.
        case start
        /// Eingelesene Playlists prüfen und auswählen.
        case review
        /// Links auflösen und Titel suchen.
        case working
        /// Ergebnis.
        case done
    }

    /// Hinweisfenster (z. B. wenn eine Datei nichts Verwertbares enthält).
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private(set) var step: Step = .start
    var path: [TransferRoute] = []

    /// Alle bisher eingelesenen Daten (zusammengeführt, aber noch nicht bereinigt).
    @ObservationIgnored private var collected = TransferParseResult()
    /// Bereinigte Playlists zur Auswahl (Duplikate entfernt, „Meistgehört“ ergänzt).
    private(set) var prepared = TransferParseResult()
    /// Herkunft der eingelesenen Daten („Playlist1.json“, „Spotify-Konto“ …).
    private(set) var importedSources: [String] = []
    var selectedPlaylistIDs: Set<String> = [] {
        didSet { updateSelectionCount() }
    }
    /// Anzahl unterschiedlicher Titel in der Auswahl (gleiche Titel werden nur einmal gesucht).
    private(set) var selectedUniqueEntryCount = 0
    /// Suchschlüssel je Playlist (einmal berechnet, da die Normalisierung aufwendig ist).
    @ObservationIgnored private var keysByPlaylist: [String: Set<String>] = [:]

    private(set) var isReadingFiles = false
    private(set) var progress: TransferProgress?
    /// Fehler des letzten Abgleichs (bereits gefundene Titel bleiben im Zwischenspeicher).
    private(set) var errorMessage: String?
    var notice: Notice?

    /// Ergebnis der aktuellen Übertragung.
    private(set) var report: TransferReport?
    /// Gespeicherte Berichte, neueste zuerst.
    private(set) var reports: [TransferReport] = []

    /// Ob das Sheet gerade sichtbar ist (sonst erscheint am Ende ein Hinweis).
    @ObservationIgnored var isSheetVisible = false

    private let library: LibraryStore
    private let settings: AppSettings
    private let catalog: MusicCatalog
    private let toasts: ToastCenter
    @ObservationIgnored private var engine: LibraryTransferEngine?
    @ObservationIgnored private var engineSources: Set<MusicSource> = []
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var didLoadReports = false

    /// Höchstens so viele Berichte werden aufbewahrt.
    private let maxStoredReports = 10

    init(library: LibraryStore, settings: AppSettings, catalog: MusicCatalog, toasts: ToastCenter) {
        self.library = library
        self.settings = settings
        self.catalog = catalog
        self.toasts = toasts
    }

    // MARK: - Abgeleitete Werte

    var isWorking: Bool { step == .working }

    var selectedPlaylists: [TransferPlaylist] {
        prepared.playlists.filter { selectedPlaylistIDs.contains($0.id) }
    }

    /// Grobe Schätzung der Dauer in Minuten.
    var estimatedMinutes: Int {
        let seconds = Double(selectedUniqueEntryCount) * 0.5
        return max(1, Int((seconds / 60).rounded(.up)))
    }

    func report(for date: Date) -> TransferReport? {
        if let report, report.date == date { return report }
        return reports.first { $0.date == date }
    }

    // MARK: - Einlesen

    /// Dateitypen für den Import (Exporte, Listen, ZIP-Archive).
    static var fileTypes: [UTType] {
        var types: [UTType] = [.zip, .json, .commaSeparatedText, .tabSeparatedText, .plainText, .text, .m3uPlaylist]
        for fileExtension in ["csv", "tsv", "m3u8", "pls"] {
            if let type = UTType(filenameExtension: fileExtension), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    /// Liest ausgewählte Dateien, Ordner oder ZIP-Archive ein.
    func importFiles(_ urls: [URL], service: TransferService) async {
        guard !urls.isEmpty, !isReadingFiles else { return }
        isReadingFiles = true
        let result = await Task.detached(priority: .userInitiated) {
            Self.readFiles(urls, service: service)
        }.value
        isReadingFiles = false
        let names = urls.map(\.lastPathComponent)
        add(result, sources: names)
    }

    /// Übernimmt eingefügten Text (Links, „Interpret – Titel“-Zeilen oder CSV).
    func importText(_ text: String, service: TransferService) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let name: String
        switch service {
        case .youtubeMusic: name = "Von YouTube Music"
        case .soundcloud: name = "Von SoundCloud"
        case .spotify: name = "Von Spotify"
        case .file: name = "Eingefügte Titel"
        }
        add(TransferFileParser.parse(text: trimmed, name: name, service: service), sources: ["Eingefügter Text"])
    }

    /// Übernimmt Daten aus dem Spotify-Konto.
    func importSpotifyLibrary(_ result: TransferParseResult, accountName: String?) {
        let source = accountName.map { "Spotify-Konto „\($0)“" } ?? "Spotify-Konto"
        add(result, sources: [source])
    }

    private func add(_ result: TransferParseResult, sources: [String]) {
        guard result.entryCount > 0 || !result.history.isEmpty else {
            let details = result.warnings.isEmpty
                ? "Es wurden keine Titel gefunden. Prüfe, ob die richtige Datei gewählt wurde."
                : result.warnings.prefix(4).joined(separator: "\n\n")
            notice = Notice(title: "Keine Titel gefunden", message: details)
            return
        }
        collected.merge(result)
        let previousIDs = Set(prepared.playlists.map(\.id))
        setPrepared(collected.finalized())
        // Neue Playlists sind vorausgewählt; bestehende Auswahl bleibt erhalten.
        for playlist in prepared.playlists where !previousIDs.contains(playlist.id) {
            selectedPlaylistIDs.insert(playlist.id)
        }
        selectedPlaylistIDs.formIntersection(prepared.playlists.map(\.id))
        for source in sources where !importedSources.contains(source) {
            importedSources.append(source)
        }
        errorMessage = nil
        withAnimation(.snappy) {
            step = .review
            path = []
        }
    }

    private func setPrepared(_ result: TransferParseResult) {
        prepared = result
        keysByPlaylist = Dictionary(
            result.playlists.map { ($0.id, Set($0.entries.map(\.matchKey))) },
            uniquingKeysWith: { $0.union($1) }
        )
        updateSelectionCount()
    }

    private func updateSelectionCount() {
        var keys = Set<String>()
        for id in selectedPlaylistIDs {
            if let playlistKeys = keysByPlaylist[id] {
                keys.formUnion(playlistKeys)
            }
        }
        if keys.count != selectedUniqueEntryCount {
            selectedUniqueEntryCount = keys.count
        }
    }

    /// Verwirft alle eingelesenen Daten.
    func startOver() {
        cancel()
        collected = TransferParseResult()
        setPrepared(TransferParseResult())
        importedSources = []
        selectedPlaylistIDs = []
        progress = nil
        errorMessage = nil
        report = nil
        withAnimation(.snappy) {
            step = .start
            path = []
        }
    }

    func setAllSelected(_ isSelected: Bool) {
        selectedPlaylistIDs = isSelected ? Set(prepared.playlists.map(\.id)) : []
    }

    func toggleSelection(_ id: String) {
        if selectedPlaylistIDs.contains(id) {
            selectedPlaylistIDs.remove(id)
        } else {
            selectedPlaylistIDs.insert(id)
        }
    }

    // MARK: - Abgleich

    /// Startet den Abgleich der ausgewählten Playlists.
    func start() {
        let playlists = selectedPlaylists
        guard !playlists.isEmpty, workTask == nil else { return }
        let service = Self.dominantService(of: playlists)
        let engine = currentEngine()
        errorMessage = nil
        progress = TransferProgress(phase: .resolving, completed: 0, total: 0, currentText: "")
        withAnimation(.snappy) {
            step = .working
            path = []
        }
        beginBackgroundExecution()

        let reporter = Self.progressReporter(for: self)
        workTask = Task { [weak self] in
            do {
                let resolved = await engine.resolveLinks(in: playlists, progress: reporter)
                try Task.checkCancellation()
                let results = try await engine.match(resolved, progress: reporter)
                try Task.checkCancellation()
                self?.finish(results: results, service: service, replacing: nil)
            } catch {
                self?.fail(error, fallbackStep: .review)
            }
        }
    }

    /// Sucht die nicht gefundenen Titel eines Berichts erneut (z. B. nach Aktivierung von Jamendo).
    func rematch(_ existing: TransferReport) {
        guard workTask == nil, existing.unmatchedCount > 0 else { return }
        let engine = currentEngine()
        errorMessage = nil
        report = existing
        progress = TransferProgress(phase: .matching, completed: 0, total: existing.unmatchedCount, currentText: "")
        withAnimation(.snappy) {
            step = .working
            path = []
        }
        beginBackgroundExecution()

        let reporter = Self.progressReporter(for: self)
        workTask = Task { [weak self] in
            do {
                let results = try await engine.rematch(existing.results, progress: reporter)
                try Task.checkCancellation()
                self?.finish(results: results, service: existing.service, replacing: existing)
            } catch {
                self?.fail(error, fallbackStep: .done)
            }
        }
    }

    func cancel() {
        workTask?.cancel()
    }

    /// Fortschritt aus dem Abgleich auf den Main Actor bringen (ohne Rücksprünge durch Umsortierung).
    private nonisolated static func progressReporter(for model: LibraryTransferModel) -> LibraryTransferEngine.ProgressHandler {
        { [weak model] progress in
            Task { @MainActor in
                model?.apply(progress)
            }
        }
    }

    private func apply(_ newValue: TransferProgress) {
        guard step == .working else { return }
        if let current = progress, current.phase == newValue.phase, current.total == newValue.total, newValue.completed < current.completed {
            return
        }
        progress = newValue
    }

    private func currentEngine() -> LibraryTransferEngine {
        let sources = settings.enabledSources
        if let engine, engineSources == sources {
            return engine
        }
        let engine = LibraryTransferEngine(catalog: catalog, sources: sources)
        self.engine = engine
        engineSources = sources
        return engine
    }

    private func fail(_ error: Error, fallbackStep: Step) {
        workTask = nil
        endBackgroundExecution()
        let klangError = KlangError(error)
        progress = nil
        if !klangError.isCancellation {
            errorMessage = klangError.localizedDescription
            if !isSheetVisible {
                toasts.showError("Übertragung unterbrochen")
            }
        }
        withAnimation(.snappy) {
            step = fallbackStep == .done && report == nil ? .review : fallbackStep
        }
    }

    // MARK: - Ergebnis übernehmen

    private func finish(results: [TransferPlaylistResult], service: TransferService, replacing previous: TransferReport?) {
        workTask = nil
        endBackgroundExecution()
        let applied = results.map { applyToLibrary($0) }
        let newReport = TransferReport(date: previous?.date ?? Date(), service: service, results: applied)
        report = newReport
        store(newReport)
        progress = nil
        if previous == nil {
            // Eingelesene Daten werden nicht mehr gebraucht.
            collected = TransferParseResult()
            setPrepared(TransferParseResult())
            importedSources = []
            selectedPlaylistIDs = []
        }
        withAnimation(.snappy) {
            step = .done
            path = []
        }
        if !isSheetVisible {
            toasts.show("Übertragung fertig: \(newReport.matchedCount) von \(newReport.totalCount) Titeln gefunden", symbol: "checkmark.circle")
        }
    }

    /// Legt Playlists an bzw. ergänzt sie, markiert Lieblingssongs und füllt die Mediathek.
    private func applyToLibrary(_ result: TransferPlaylistResult) -> TransferPlaylistResult {
        var result = result
        var seen = Set<String>()
        let tracks = result.matchedTracks.filter { seen.insert($0.id).inserted }
        switch result.kind {
        case .likedSongs:
            library.addToFavorites(tracks)
        case .library:
            library.addToLibrary(tracks)
        case .playlist:
            let knownID = result.createdPlaylistID ?? transferredPlaylistID(for: result.id)
            if let knownID, let playlist = library.playlist(id: knownID) {
                let existing = Set(playlist.entries.map(\.trackID))
                let missing = tracks.filter { !existing.contains($0.id) }
                library.addTracks(missing, to: playlist)
                library.updatePlaylist(playlist, name: playlist.name, details: playlistDetails(for: result), coverImageData: playlist.coverImageData)
                result.createdPlaylistID = knownID
            } else if !tracks.isEmpty {
                let playlist = library.createPlaylist(name: result.name, details: playlistDetails(for: result), tracks: tracks)
                result.createdPlaylistID = playlist.playlistID
            } else {
                result.createdPlaylistID = nil
            }
        }
        return result
    }

    private func playlistDetails(for result: TransferPlaylistResult) -> String {
        "Übertragen von \(result.service.displayName) · \(result.matchedCount) von \(result.matches.count) Titeln gefunden"
    }

    /// Bereits früher angelegte Playlist zur selben Quell-Playlist (wird ergänzt statt doppelt angelegt).
    private func transferredPlaylistID(for resultID: String) -> UUID? {
        loadReportsIfNeeded()
        for report in reports {
            if let id = report.results.first(where: { $0.id == resultID })?.createdPlaylistID {
                return id
            }
        }
        return nil
    }

    /// Schließt das Ergebnis ab und kehrt zum Anfang (bzw. zur noch offenen Auswahl) zurück.
    func close() {
        guard step == .done else { return }
        report = nil
        step = prepared.playlists.isEmpty ? .start : .review
        path = []
    }

    // MARK: - Berichte

    private static var reportsFile: URL {
        FileLocations.applicationSupport.appendingPathComponent("transfer-reports.json")
    }

    func loadReportsIfNeeded() {
        guard !didLoadReports else { return }
        didLoadReports = true
        guard let data = try? Data(contentsOf: Self.reportsFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        reports = ((try? decoder.decode([TransferReport].self, from: data)) ?? [])
            .sorted { $0.date > $1.date }
    }

    private func store(_ report: TransferReport) {
        loadReportsIfNeeded()
        reports.removeAll { $0.date == report.date }
        reports.insert(report, at: 0)
        if reports.count > maxStoredReports {
            reports.removeLast(reports.count - maxStoredReports)
        }
        let snapshot = reports
        let file = Self.reportsFile
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func deleteReport(_ report: TransferReport) {
        reports.removeAll { $0.date == report.date }
        let snapshot = reports
        let file = Self.reportsFile
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Text zum Teilen: Zusammenfassung und alle nicht gefundenen Titel.
    static func shareText(for report: TransferReport) -> String {
        var lines = [
            "Klang – Übertragung von \(report.service.displayName) (\(report.date.formatted(date: .abbreviated, time: .shortened)))",
            "\(report.matchedCount) von \(report.totalCount) Titeln in freien Quellen gefunden."
        ]
        let missing = report.results.filter { !$0.unmatchedEntries.isEmpty }
        if !missing.isEmpty {
            lines.append("")
            lines.append("Nicht gefunden:")
            for result in missing {
                lines.append("")
                lines.append("\(result.name):")
                for entry in result.unmatchedEntries {
                    lines.append("• \(entry.displayText)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Hintergrund

    /// Etwas Zeit erbitten, falls die App während des Abgleichs in den Hintergrund wechselt.
    private func beginBackgroundExecution() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Mediathek-Übertragung") { [weak self] in
            MainActor.assumeIsolated {
                self?.endBackgroundExecution()
            }
        }
    }

    private func endBackgroundExecution() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Dateien lesen (im Hintergrund)

    private static func dominantService(of playlists: [TransferPlaylist]) -> TransferService {
        var counts: [TransferService: Int] = [:]
        for playlist in playlists {
            counts[playlist.service, default: 0] += max(playlist.entries.count, 1)
        }
        return counts.max { $0.value < $1.value }?.key ?? .file
    }

    /// Größte Datei, die eingelesen wird (Schutz vor versehentlich gewählten Riesendateien).
    nonisolated private static let maxFileSize: Int = 64 * 1024 * 1024
    nonisolated private static let maxFilesPerFolder = 2_000

    nonisolated private static func readFiles(_ urls: [URL], service: TransferService) -> TransferParseResult {
        var result = TransferParseResult()
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                result.warnings.append("„\(url.lastPathComponent)“ konnte nicht geöffnet werden.")
                continue
            }
            if isDirectory.boolValue {
                result.merge(readFolder(url, service: service))
            } else {
                result.merge(readFile(url, service: service))
            }
        }
        return result
    }

    nonisolated private static func readFile(_ url: URL, service: TransferService) -> TransferParseResult {
        if url.pathExtension.lowercased() == "zip" || ZipArchive.isZipFile(url) {
            do {
                let archive = try ZipArchive(url: url)
                return TransferFileParser.parseArchive(
                    archive,
                    archiveName: url.lastPathComponent,
                    service: service,
                    inflater: { compressed, size in try Self.inflate(compressed, uncompressedSize: size) }
                )
            } catch {
                return TransferParseResult(warnings: ["„\(url.lastPathComponent)“ ist kein lesbares ZIP-Archiv: \(KlangError(error).localizedDescription)"])
            }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxFileSize else {
            return TransferParseResult(warnings: ["„\(url.lastPathComponent)“ ist zu groß und wurde übersprungen."])
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return TransferParseResult(warnings: ["„\(url.lastPathComponent)“ konnte nicht gelesen werden."])
        }
        return TransferFileParser.parse(data: data, fileName: url.lastPathComponent, service: service)
    }

    /// Liest alle relevanten Dateien eines (z. B. entpackten Takeout-)Ordners.
    nonisolated private static func readFolder(_ folder: URL, service: TransferService) -> TransferParseResult {
        var result = TransferParseResult()
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return TransferParseResult(warnings: ["Der Ordner „\(folder.lastPathComponent)“ konnte nicht gelesen werden."])
        }
        var count = 0
        var parsed = 0
        // Symlinks auflösen (/var ↔ /private/var), damit der relative Pfad stimmt.
        let base = folder.resolvingSymlinksInPath().deletingLastPathComponent().path
        for case let fileURL as URL in enumerator {
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            count += 1
            if count > maxFilesPerFolder {
                result.warnings.append("Der Ordner enthält sehr viele Dateien – es wurden nur die ersten \(maxFilesPerFolder) geprüft.")
                break
            }
            // Pfad ab dem gewählten Ordner (z. B. „Takeout/YouTube …/playlists/Mix-videos.csv“)
            let filePath = fileURL.resolvingSymlinksInPath().path
            let relativePath = filePath.hasPrefix(base) ? String(filePath.dropFirst(base.count)) : fileURL.lastPathComponent
            let isArchive = fileURL.pathExtension.lowercased() == "zip"
            guard isArchive || TransferFileParser.isRelevantImportPath(relativePath) else { continue }
            result.merge(readFile(fileURL, service: service))
            parsed += 1
        }
        if parsed == 0 {
            result.warnings.append("Im Ordner „\(folder.lastPathComponent)“ wurden keine Exportdateien gefunden (Spotify-Datenexport, Google Takeout, CSV, M3U).")
        }
        return result
    }

    /// Entpackt DEFLATE-Daten aus ZIP-Archiven (Compression-Framework, „ZLIB“ = rohes DEFLATE).
    nonisolated static func inflate(_ compressed: Data, uncompressedSize: Int) throws -> Data {
        guard uncompressedSize > 0 else { return Data() }
        guard !compressed.isEmpty else {
            throw KlangError.fileSystem("Die Datei im Archiv ist leer oder beschädigt.")
        }
        var output = Data(count: uncompressedSize)
        let written = output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            compressed.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                      let sourceBase = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(destinationBase, uncompressedSize, sourceBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == uncompressedSize else {
            throw KlangError.fileSystem("Die Datei im Archiv ist beschädigt.")
        }
        return output
    }
}
