import MediaPlayer
import UIKit
import KlangCore

/// Verbindet den Player mit Sperrbildschirm, Kontrollzentrum, Dynamic Island,
/// Kopfhörer-Tasten, CarPlay und Siri (über `MPNowPlayingInfoCenter` und `MPRemoteCommandCenter`).
@MainActor
final class NowPlayingService {
    struct Content: Equatable {
        var title: String
        var artist: String
        var album: String?
        var duration: TimeInterval
        var isLiveStream: Bool
        var queueIndex: Int?
        var queueCount: Int?
    }

    enum Command {
        case play
        case pause
        case togglePlayPause
        case next
        case previous
        case seek(TimeInterval)
        case setRepeat(RepeatMode)
        case setShuffle(Bool)
    }

    private var content: Content?
    private var artworkImage: UIImage?
    private var artwork: MPMediaItemArtwork?

    /// Registriert die Fernbedienungs-Befehle. Die Befehle werden auf dem Haupt-Thread ausgeführt.
    func registerCommands(_ handler: @escaping @MainActor @Sendable (Command) -> Void) {
        Self.register(center: MPRemoteCommandCenter.shared(), handler: handler)
    }

    /// Aktiviert oder deaktiviert das Spulen (bei Live-Radio nicht möglich).
    func setSeekingEnabled(_ enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.changePlaybackPositionCommand.isEnabled = enabled
        center.changeRepeatModeCommand.isEnabled = enabled
        center.changeShuffleModeCommand.isEnabled = enabled
    }

    func setNavigationEnabled(next: Bool, previous: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = next
        center.previousTrackCommand.isEnabled = previous
    }

    func update(content: Content, elapsed: TimeInterval, isPlaying: Bool) {
        self.content = content
        publish(elapsed: elapsed, isPlaying: isPlaying)
    }

    func updateArtwork(_ image: UIImage?, elapsed: TimeInterval, isPlaying: Bool) {
        guard image !== artworkImage else { return }
        artworkImage = image
        artwork = image.map(Self.makeArtwork)
        publish(elapsed: elapsed, isPlaying: isPlaying)
    }

    /// Aktualisiert nur Position und Rate (das System rechnet zwischen den Aktualisierungen selbst weiter).
    func updateTime(elapsed: TimeInterval, isPlaying: Bool) {
        publish(elapsed: elapsed, isPlaying: isPlaying)
    }

    func clear() {
        content = nil
        artwork = nil
        artworkImage = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func publish(elapsed: TimeInterval, isPlaying: Bool) {
        guard let content else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: content.title,
            MPMediaItemPropertyArtist: content.artist,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: content.isLiveStream
        ]
        if let album = content.album, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if !content.isLiveStream {
            info[MPMediaItemPropertyPlaybackDuration] = content.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        }
        if let index = content.queueIndex, let count = content.queueCount, count > 0 {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = count
        }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // Die folgenden Funktionen sind bewusst `nonisolated`: Das System ruft die Closures
    // auf beliebigen Threads auf, deshalb dürfen sie nicht an den Main Actor gebunden sein.

    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    nonisolated private static func register(
        center: MPRemoteCommandCenter,
        handler: @escaping @MainActor @Sendable (Command) -> Void
    ) {
        func send(_ command: Command) -> MPRemoteCommandHandlerStatus {
            Task { @MainActor in handler(command) }
            return .success
        }

        center.playCommand.addTarget { _ in send(.play) }
        center.pauseCommand.addTarget { _ in send(.pause) }
        center.togglePlayPauseCommand.addTarget { _ in send(.togglePlayPause) }
        center.nextTrackCommand.addTarget { _ in send(.next) }
        center.previousTrackCommand.addTarget { _ in send(.previous) }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            return send(.seek(event.positionTime))
        }
        center.changeRepeatModeCommand.addTarget { event in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: RepeatMode
            switch event.repeatType {
            case .one: mode = .one
            case .all: mode = .all
            default: mode = .off
            }
            return send(.setRepeat(mode))
        }
        center.changeShuffleModeCommand.addTarget { event in
            guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            return send(.setShuffle(event.shuffleType != .off))
        }

        // Spulen in 15-Sekunden-Schritten würde die Titel-Tasten ersetzen – wie in Musik-Apps üblich aus.
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.likeCommand.isEnabled = false
        center.dislikeCommand.isEnabled = false
        center.bookmarkCommand.isEnabled = false
    }

    /// Teilt dem System Zufalls- und Wiederholmodus mit (für CarPlay/Siri).
    func updateModes(repeatMode: RepeatMode, shuffled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        switch repeatMode {
        case .off: center.changeRepeatModeCommand.currentRepeatType = .off
        case .all: center.changeRepeatModeCommand.currentRepeatType = .all
        case .one: center.changeRepeatModeCommand.currentRepeatType = .one
        }
        center.changeShuffleModeCommand.currentShuffleType = shuffled ? .items : .off
    }
}
