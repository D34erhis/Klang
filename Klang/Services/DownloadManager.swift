import Foundation
import KlangCore

/// Lädt Titel für die Offline-Wiedergabe – nur wenn die Lizenz der Quelle das erlaubt
/// (`Track.isDownloadable`, z. B. Creative Commons oder vom Künstler freigegeben).
@MainActor
@Observable
final class DownloadManager {
    /// Fortschritt laufender Downloads (Track-ID → 0…1).
    private(set) var progress: [String: Double] = [:]
    /// Wartende Downloads.
    private(set) var pending: [Track] = []

    private let library: LibraryStore
    private let settings: AppSettings
    private let network: NetworkMonitor
    private let toasts: ToastCenter
    private let delegate: DownloadSessionDelegate
    private let session: URLSession
    private var running: [Int: (task: URLSessionDownloadTask, track: Track, isLossless: Bool)] = [:]
    /// Titel, deren verlustfreie Datei nicht geladen werden konnte (→ Standardqualität).
    private var standardQualityOnly: Set<String> = []
    private let maxConcurrent = 3

    init(library: LibraryStore, settings: AppSettings, network: NetworkMonitor, toasts: ToastCenter) {
        self.library = library
        self.settings = settings
        self.network = network
        self.toasts = toasts
        let delegate = DownloadSessionDelegate()
        self.delegate = delegate
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": HTTPClient.defaultUserAgent]
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        delegate.manager = self
    }

    var activeCount: Int { progress.count + pending.count }

    /// Laufende und wartende Downloads (für die Anzeige in „Geladen“).
    var activeTracks: [Track] {
        let runningTracks = running.values.map { $0.track }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return runningTracks + pending
    }

    func isDownloading(_ trackID: String) -> Bool {
        progress[trackID] != nil || pending.contains { $0.id == trackID }
    }

    /// Darf der Titel geladen werden?
    func canDownload(_ track: Track) -> Bool {
        track.isDownloadable && !track.isLocal && track.localFileName == nil && track.streamURL != nil
    }

    func download(_ track: Track) {
        download([track])
    }

    func download(_ tracks: [Track]) {
        let allowed = tracks.filter(canDownload)
        let candidates = allowed.filter { !library.isDownloaded($0.id) && !isDownloading($0.id) }
        guard !candidates.isEmpty else {
            if allowed.isEmpty, !tracks.isEmpty, tracks.allSatisfy({ !$0.isLocal }) {
                toasts.showError(tracks.count == 1
                    ? "Für diesen Titel erlaubt die Quelle keinen Download."
                    : "Für diese Titel erlaubt die Quelle keinen Download.")
            } else if !allowed.isEmpty {
                toasts.show("Bereits geladen", symbol: "arrow.down.circle.fill")
            }
            return
        }
        guard network.isOnline else {
            toasts.showError("Keine Internetverbindung")
            return
        }
        if network.isExpensive && !settings.downloadOverCellular {
            toasts.showError("Downloads über Mobilfunk sind ausgeschaltet (Einstellungen › Downloads).")
            return
        }
        pending.append(contentsOf: candidates)
        startNext()
        let skipped = tracks.count - allowed.count
        if skipped > 0 {
            toasts.show("\(candidates.count) Titel werden geladen – \(skipped) ohne Download-Freigabe", symbol: "arrow.down.circle")
        } else {
            toasts.show(candidates.count == 1 ? "Wird geladen" : "\(candidates.count) Titel werden geladen", symbol: "arrow.down.circle")
        }
    }

    func cancel(_ trackID: String) {
        pending.removeAll { $0.id == trackID }
        if let (identifier, entry) = running.first(where: { $0.value.track.id == trackID }) {
            entry.task.cancel()
            running[identifier] = nil
        }
        progress[trackID] = nil
        startNext()
    }

    func cancelAll() {
        pending.removeAll()
        for entry in running.values {
            entry.task.cancel()
        }
        running.removeAll()
        progress.removeAll()
    }

    private func startNext() {
        while running.count < maxConcurrent, !pending.isEmpty {
            let track = pending.removeFirst()
            // Verlustfrei laden, wenn eingestellt und von der Quelle angeboten.
            let losslessURL = settings.losslessDownloads && !standardQualityOnly.contains(track.id)
                ? track.resolvedLosslessURL
                : nil
            guard let url = losslessURL ?? track.streamURL else { continue }
            var request = URLRequest(url: url)
            request.allowsExpensiveNetworkAccess = settings.downloadOverCellular
            let task = session.downloadTask(with: request)
            running[task.taskIdentifier] = (task, track, losslessURL != nil)
            progress[track.id] = 0
            task.resume()
        }
    }

    // MARK: - Rückmeldungen der Session

    fileprivate func didWrite(taskID: Int, fraction: Double) {
        guard let entry = running[taskID] else { return }
        progress[entry.track.id] = fraction
    }

    fileprivate func didFinish(taskID: Int, stagedFile: URL?, fileExtension: String, error: Error?) {
        guard let entry = running.removeValue(forKey: taskID) else {
            if let stagedFile { try? FileManager.default.removeItem(at: stagedFile) }
            return
        }
        progress[entry.track.id] = nil
        defer { startNext() }

        if let stagedFile {
            let fileName = Self.fileName(for: entry.track, fileExtension: fileExtension)
            let destination = FileLocations.downloads.appendingPathComponent(fileName)
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: stagedFile, to: destination)
                let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
                library.registerDownload(entry.track, fileName: fileName, size: size)
            } catch {
                try? FileManager.default.removeItem(at: stagedFile)
                toasts.showError("„\(entry.track.title)“ konnte nicht gespeichert werden.")
            }
            return
        }

        if let urlError = error as? URLError, urlError.code == .cancelled {
            return
        }
        if entry.isLossless {
            // Verlustfreie Datei nicht verfügbar → in Standardqualität laden.
            standardQualityOnly.insert(entry.track.id)
            pending.insert(entry.track, at: 0)
            return
        }
        toasts.showError("Download von „\(entry.track.title)“ fehlgeschlagen.")
    }

    private static func fileName(for track: Track, fileExtension: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let base = String(track.id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return "\(base).\(fileExtension)"
    }

    /// Belegter Speicher aller Downloads.
    var totalSize: Int64 {
        FileLocations.directorySize(FileLocations.downloads)
    }
}

/// URLSession-Delegate: läuft auf einer Hintergrund-Queue und meldet an den Manager.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?

    private let lock = NSLock()
    private var staged: [Int: (url: URL, fileExtension: String)] = [:]

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 1)
        let identifier = downloadTask.taskIdentifier
        let manager = self.manager
        Task { @MainActor in
            manager?.didWrite(taskID: identifier, fraction: fraction)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let response = downloadTask.response as? HTTPURLResponse
        guard (200..<300).contains(response?.statusCode ?? 200) else { return }
        if let mime = response?.mimeType?.lowercased(), mime.hasPrefix("text/") || mime.contains("json") || mime.contains("html") {
            return
        }
        // Die temporäre Datei wird nach dieser Methode gelöscht – daher sofort verschieben.
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("klang-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: target)
        } catch {
            return
        }
        let fileExtension = Self.fileExtension(mimeType: response?.mimeType, url: response?.url ?? downloadTask.originalRequest?.url)
        lock.lock()
        staged[downloadTask.taskIdentifier] = (target, fileExtension)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let identifier = task.taskIdentifier
        lock.lock()
        let result = staged.removeValue(forKey: identifier)
        lock.unlock()
        let manager = self.manager
        let stagedURL = result?.url
        let fileExtension = result?.fileExtension ?? "mp3"
        let failure: Error? = result == nil ? (error ?? URLError(.badServerResponse)) : nil
        Task { @MainActor in
            manager?.didFinish(taskID: identifier, stagedFile: stagedURL, fileExtension: fileExtension, error: failure)
        }
    }

    static func fileExtension(mimeType: String?, url: URL?) -> String {
        switch mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3", "audio/mpeg3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac", "audio/aacp": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        default:
            let ext = url?.pathExtension.lowercased() ?? ""
            if ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "caf"].contains(ext) { return ext }
            // Jamendo: Format steht im Query-Parameter („format=flac“)
            if let format = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })?
                .queryItems?.first(where: { $0.name == "format" })?.value?.lowercased(), format == "flac" {
                return "flac"
            }
            return "mp3"
        }
    }
}
