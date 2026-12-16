import MediaPlayer
import UIKit
import KlangCore

/// Steuert die Musik-App von Apple, die Apple-Music-Titel über das eigene Abo abspielt.
///
/// Die App lädt oder streamt diese Titel nicht selbst: Sie übergibt der Musik-App eine Warteschlange
/// aus Store-IDs (`MPMusicPlayerController.systemMusicPlayer`). Dadurch laufen Hintergrundwiedergabe,
/// Sperrbildschirm, Dynamic Island und Kopfhörer-Tasten über die Musik-App – auch wenn diese App pausiert ist.
@MainActor
final class SystemMusicPlayerBridge {
    /// Momentaufnahme des Zustands der Musik-App.
    struct Snapshot: Equatable {
        /// Store-ID des laufenden Titels (`nil`, wenn nichts oder etwas ohne Store-ID läuft).
        var storeID: String?
        /// Position in der Warteschlange der Musik-App.
        var index: Int?
        /// Angezeigter Titel (erkennt Ersatzfassungen mit anderer Store-ID).
        var title: String?
        var state: MPMusicPlaybackState
        var time: TimeInterval
        var duration: TimeInterval

        var isPlaying: Bool {
            state == .playing || state == .seekingForward || state == .seekingBackward
        }
    }

    /// Wird bei Titel- oder Statuswechseln der Musik-App aufgerufen.
    var onChange: (() -> Void)?

    private var player: MPMusicPlayerController { MPMusicPlayerController.systemMusicPlayer }
    private var observers: [NSObjectProtocol] = []

    var isObserving: Bool { !observers.isEmpty }

    func startObserving() {
        guard observers.isEmpty else { return }
        let player = self.player
        player.beginGeneratingPlaybackNotifications()
        let names: [Notification.Name] = [
            .MPMusicPlayerControllerPlaybackStateDidChange,
            .MPMusicPlayerControllerNowPlayingItemDidChange
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(forName: name, object: player, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onChange?()
                }
            }
            observers.append(token)
        }
    }

    func stopObserving() {
        guard !observers.isEmpty else { return }
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        player.endGeneratingPlaybackNotifications()
    }

    func snapshot() -> Snapshot {
        let player = self.player
        let item = player.nowPlayingItem
        let rawID = item?.playbackStoreID ?? ""
        let index = player.indexOfNowPlayingItem
        let time = player.currentPlaybackTime
        let duration = item?.playbackDuration ?? 0
        return Snapshot(
            storeID: rawID.isEmpty || rawID == "0" ? nil : rawID,
            index: index == NSNotFound || index < 0 ? nil : index,
            title: item?.title,
            state: player.playbackState,
            time: time.isFinite ? max(0, time) : 0,
            duration: duration.isFinite ? max(0, duration) : 0
        )
    }

    /// Übergibt der Musik-App eine neue Warteschlange.
    /// - Parameters:
    ///   - storeIDs: Apple-Music-IDs in Abspielreihenfolge
    ///   - index: Starttitel
    ///   - startTime: Startposition im Starttitel
    ///   - endTime: optionales Ende (Titelposition und Sekunde), z. B. für den Schlaf-Timer
    ///   - repeatMode: Wiederholen in der Musik-App
    func setQueue(
        storeIDs: [String],
        startAt index: Int,
        startTime: TimeInterval,
        endTime: (index: Int, time: TimeInterval)?,
        repeatMode: RepeatMode
    ) {
        guard storeIDs.indices.contains(index) else { return }
        let descriptor = MPMusicPlayerStoreQueueDescriptor(storeIDs: storeIDs)
        descriptor.startItemID = storeIDs[index]
        if startTime > 1 {
            descriptor.setStartTime(startTime, forItemWithStoreID: storeIDs[index])
        }
        if let endTime, storeIDs.indices.contains(endTime.index), endTime.time > 0 {
            descriptor.setEndTime(endTime.time, forItemWithStoreID: storeIDs[endTime.index])
        }
        let player = self.player
        // Unsere Reihenfolge gilt (Zufallswiedergabe mischt bereits die App selbst).
        player.shuffleMode = .off
        player.repeatMode = Self.systemRepeatMode(repeatMode)
        player.setQueue(with: descriptor)
    }

    /// Bereitet die Warteschlange vor; meldet Fehler wie fehlendes Abo oder fehlende Berechtigung.
    func prepare(completion: @escaping @MainActor (Error?) -> Void) {
        player.prepareToPlay { error in
            Task { @MainActor in
                completion(error)
            }
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func skipToNext() { player.skipToNextItem() }
    func skipToPrevious() { player.skipToPreviousItem() }

    func seek(to time: TimeInterval) {
        player.currentPlaybackTime = max(0, time)
    }

    func setRepeatMode(_ mode: RepeatMode) {
        let target = Self.systemRepeatMode(mode)
        if player.repeatMode != target {
            player.repeatMode = target
        }
    }

    /// Hängt Titel an das Ende der Warteschlange der Musik-App an.
    func append(storeIDs: [String]) {
        guard !storeIDs.isEmpty else { return }
        player.append(MPMusicPlayerStoreQueueDescriptor(storeIDs: storeIDs))
    }

    /// Fügt Titel direkt nach dem laufenden Titel ein („Als Nächstes“).
    func insertAfterCurrent(storeIDs: [String]) {
        guard !storeIDs.isEmpty else { return }
        player.prepend(MPMusicPlayerStoreQueueDescriptor(storeIDs: storeIDs))
    }

    static func systemRepeatMode(_ mode: RepeatMode) -> MPMusicRepeatMode {
        switch mode {
        case .off: return .none
        case .all: return .all
        case .one: return .one
        }
    }

    // MARK: - Fehler

    /// Abgebrochen, weil inzwischen eine neue Warteschlange gesetzt wurde.
    static func isCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == "MPErrorDomain" && nsError.code == 6
    }

    /// Fehler, bei denen ein erneuter Startversuch nichts bringt.
    static func isPermanent(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == "MPErrorDomain" else { return false }
        return [1, 2, 4, 5].contains(nsError.code)
    }

    /// Verständliche Meldung zu einem Fehler der Musik-App.
    static func message(for error: Error?) -> String {
        guard let error else {
            return "Apple Music hat den Titel nicht gestartet. Öffne einmal die Musik-App von Apple und versuche es erneut."
        }
        let nsError = error as NSError
        guard nsError.domain == "MPErrorDomain" else {
            return "Apple Music hat den Titel nicht gestartet (\(nsError.localizedDescription))."
        }
        switch nsError.code {
        case 1: return "Music darf Apple Music nicht verwenden. Erlaube den Zugriff in den Einstellungen unter „Music“ › „Medien & Apple Music“."
        case 2: return "Für ganze Titel brauchst du ein aktives Apple-Music-Abo."
        case 3: return "Keine Verbindung zu Apple Music."
        case 4: return "Dieser Titel ist bei Apple Music in deinem Land nicht verfügbar."
        case 5: return "Die Musik-App von Apple ist auf diesem Gerät nicht verfügbar."
        case 7: return "Apple Music antwortet gerade nicht. Versuche es gleich noch einmal."
        default: return "Apple Music hat den Titel nicht gestartet. Öffne einmal die Musik-App von Apple und versuche es erneut."
        }
    }
}
