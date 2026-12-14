import AVFoundation
import UIKit
import KlangCore

/// Die Wiedergabe-Engine der App.
///
/// * `AVQueuePlayer` mit vorgeladenem Folgetitel für nahtlose Übergänge
/// * Warteschlange mit „Als Nächstes“, Zufall, Wiederholen und Verlauf (`PlaybackQueue`)
/// * Autoplay: spielt am Ende ähnliche Musik weiter
/// * Endlos-Sender (Genre, Stimmung, Titel, Künstler:in) und Live-Radio mit Titelanzeige
/// * Sperrbildschirm, Kontrollzentrum, Dynamic Island, Kopfhörer-Tasten
/// * Merkt sich die Warteschlange über App-Neustarts hinweg
@MainActor
@Observable
final class PlaybackController {
    enum Mode: Equatable {
        case idle
        case tracks
        case radio
    }

    // MARK: - Beobachteter Zustand

    private(set) var queue = PlaybackQueue()
    private(set) var mode: Mode = .idle
    private(set) var currentTrack: Track?
    private(set) var currentStation: RadioStation?
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// Aktueller Titel eines Radiosenders (aus den Stream-Metadaten).
    private(set) var streamTitle: String?
    private(set) var origin: PlaybackOrigin?
    private(set) var stationSeed: StationSeed?
    /// Einträge, die durch Autoplay hinzugekommen sind.
    private(set) var autoplayEntryIDs: Set<UUID> = []
    private(set) var isLoadingMore = false
    private(set) var artwork: UIImage?
    private(set) var palette: ArtworkPalette = .fallback
    private(set) var radioContext: [RadioStation] = []
    private(set) var sleepTimerEnd: Date?
    /// Schlaf-Timer „Ende des Titels“.
    private(set) var stopAfterCurrentTrack = false
    /// Technisches Format des aktuellen Titels (Codec, Bittiefe, Abtastrate).
    private(set) var currentFormat: AudioFormatInfo?
    /// Lossless wurde wegen einer zu langsamen Verbindung für diese Sitzung pausiert.
    private(set) var isLosslessPausedForSession = false

    // MARK: - Abhängigkeiten

    private let library: LibraryStore
    private let settings: AppSettings
    private let catalog: MusicCatalog
    private let toasts: ToastCenter
    private let network: NetworkMonitor
    private let nowPlaying = NowPlayingService()
    private let audioSession = AudioSessionController()

    // MARK: - Engine

    private let player = AVQueuePlayer()
    @ObservationIgnored private var activeItem: AVPlayerItem?
    @ObservationIgnored private var activeEntryID: UUID?
    @ObservationIgnored private var preloadedItem: AVPlayerItem?
    @ObservationIgnored private var preloadedEntryID: UUID?
    @ObservationIgnored private var itemObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private var playerObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var pendingSeek: TimeInterval?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var hasRecordedPlay = false
    @ObservationIgnored private var awaitingMoreTracks = false
    @ObservationIgnored private var stationPage = 0
    @ObservationIgnored private var wasPlayingBeforeInterruption = false
    @ObservationIgnored private var radioReconnectAttempts = 0
    @ObservationIgnored private var metadataReceiver: StreamMetadataReceiver?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var lastSavedSecond = 0
    /// Möchte die Nutzerin/der Nutzer gerade Musik hören? (für das Fortsetzen nach Anrufen)
    @ObservationIgnored private var wantsPlayback = false
    @ObservationIgnored private var pausedAt: Date?
    /// Titel, deren verlustfreie Variante in dieser Sitzung nicht funktioniert hat.
    @ObservationIgnored private var losslessFailedTrackIDs: Set<String> = []
    @ObservationIgnored private var losslessStallFallbacks = 0
    @ObservationIgnored private var losslessStallTask: Task<Void, Never>?
    @ObservationIgnored private var formatTask: Task<Void, Never>?
    /// Zeitpunkt, zu dem die Wiedergabe wegen eines getrennten Geräts angehalten wurde.
    @ObservationIgnored private var pausedByRouteChangeAt: Date?

    init(library: LibraryStore, settings: AppSettings, catalog: MusicCatalog, toasts: ToastCenter, network: NetworkMonitor) {
        self.library = library
        self.settings = settings
        self.catalog = catalog
        self.toasts = toasts
        self.network = network

        player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .advance
        audioSession.configure()
        audioSession.onEvent = { [weak self] event in
            self?.handleAudioSessionEvent(event)
        }
        nowPlaying.registerCommands { [weak self] command in
            self?.handleRemoteCommand(command)
        }
        observePlayer()
        restoreState()
    }

    // MARK: - Abgeleitete Werte

    var hasContent: Bool { mode != .idle }
    var isRadio: Bool { mode == .radio }
    var canSeek: Bool { mode == .tracks && duration > 0 }
    var progress: Double { duration > 0 ? min(max(currentTime / duration, 0), 1) : 0 }
    var repeatMode: RepeatMode { queue.repeatMode }
    var isShuffled: Bool { queue.isShuffled }
    var hasNext: Bool { mode == .radio ? radioContext.count > 1 : (queue.hasNext || settings.autoplay || stationSeed != nil) }
    var hasPrevious: Bool { mode == .radio ? radioContext.count > 1 : true }

    /// Titelzeile für Mini-Player und Vollbild-Player.
    var displayTitle: String {
        switch mode {
        case .idle: return "Nicht abgespielt"
        case .tracks: return currentTrack?.title ?? "Nicht abgespielt"
        case .radio: return currentStation?.name ?? "Radio"
        }
    }

    var displaySubtitle: String {
        switch mode {
        case .idle: return ""
        case .tracks: return currentTrack?.artistName ?? ""
        case .radio:
            if let streamTitle, !streamTitle.isEmpty { return streamTitle }
            return currentStation?.subtitle ?? "Live-Radio"
        }
    }

    var artworkURL: URL? {
        switch mode {
        case .idle: return nil
        case .tracks: return currentTrack?.artwork?.url(forPointSize: 400)
        case .radio: return currentStation?.faviconURL?.upgradedToHTTPS
        }
    }

    /// Genaue Position direkt vom Player (für synchronisierte Songtexte, nicht beobachtet).
    var exactCurrentTime: TimeInterval {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : currentTime
    }

    func isCurrent(_ track: Track) -> Bool {
        mode == .tracks && currentTrack?.id == track.id
    }

    func isCurrent(_ station: RadioStation) -> Bool {
        mode == .radio && currentStation?.id == station.id
    }

    // MARK: - Wiedergabe starten

    /// Spielt eine Titelliste ab dem angegebenen Index.
    /// - Parameter shuffle: `true` = zufällig, `false` = der Reihe nach, `nil` = aktuellen Zufallsmodus beibehalten.
    func play(_ tracks: [Track], startingAt index: Int = 0, shuffle: Bool? = nil, origin: PlaybackOrigin? = nil, title: String? = nil) {
        let playable = tracks.filter { $0.streamURL != nil || $0.isLocal || $0.localFileName != nil }
        guard !playable.isEmpty else {
            toasts.showError("Keine abspielbaren Titel gefunden")
            return
        }
        let shuffled = shuffle ?? queue.isShuffled
        let startIndex: Int?
        if shuffle == true {
            // „Zufällig wiedergeben“: zufälliger Starttitel
            startIndex = nil
        } else if tracks.indices.contains(index), let position = playable.firstIndex(where: { $0.id == tracks[index].id }) {
            startIndex = position
        } else {
            startIndex = shuffled ? nil : 0
        }
        resetForNewContext()
        queue.start(with: playable, startIndex: startIndex, shuffle: shuffled, title: title ?? origin?.title)
        self.origin = origin
        if let origin {
            library.recordRecent(origin)
        }
        guard let entry = queue.current else { return }
        load(entry: entry, playWhenReady: true)
    }

    /// Spielt eine Liste in zufälliger Reihenfolge.
    func shuffle(_ tracks: [Track], origin: PlaybackOrigin? = nil, title: String? = nil) {
        play(tracks, startingAt: 0, shuffle: true, origin: origin, title: title)
    }

    /// Startet einen Endlos-Sender.
    func playStation(_ seed: StationSeed) async {
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let tracks = try await catalog.stationTracks(for: seed, page: 0)
            guard !tracks.isEmpty else {
                toasts.showError("Für diesen Sender wurde keine Musik gefunden")
                return
            }
            play(tracks, startingAt: 0, origin: .stationSeed(seed), title: seed.title)
            stationSeed = seed
            stationPage = 0
            scheduleSave()
        } catch {
            toasts.showError(KlangError(error).localizedDescription)
        }
    }

    /// Spielt einen Live-Radiosender. `context` erlaubt Weiter/Zurück zwischen Sendern.
    func playRadio(_ station: RadioStation, context: [RadioStation] = []) {
        resetForNewContext()
        queue.reset()
        mode = .radio
        currentStation = station
        currentTrack = nil
        radioContext = context.contains(where: { $0.id == station.id }) ? context : [station]
        origin = .item(.station(station))
        library.recordRecent(.item(.station(station)))
        startRadio(station, playWhenReady: true)
        Task { [catalog] in
            await catalog.radio.registerClick(stationUUID: station.uuid)
        }
    }

    func playNext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if mode != .tracks || queue.current == nil {
            play(tracks)
            return
        }
        queue.playNext(tracks)
        queueDidChange()
        toasts.show(tracks.count == 1 ? "Wird als Nächstes gespielt" : "\(tracks.count) Titel werden als Nächstes gespielt", symbol: "text.line.first.and.arrowtriangle.forward")
    }

    func playLater(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if mode != .tracks || queue.current == nil {
            play(tracks)
            return
        }
        queue.playLater(tracks)
        queueDidChange()
        toasts.show(tracks.count == 1 ? "Wird zuletzt gespielt" : "\(tracks.count) Titel werden zuletzt gespielt", symbol: "text.line.last.and.arrowtriangle.forward")
    }

    // MARK: - Transport

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func play() {
        switch mode {
        case .idle:
            return
        case .radio:
            guard let station = currentStation else { return }
            // Nach längerer Pause neu verbinden, damit wieder live gespielt wird.
            let pausedLong = pausedAt.map { Date().timeIntervalSince($0) > 10 } ?? false
            if activeItem == nil || activeItem?.status == .failed || pausedLong {
                startRadio(station, playWhenReady: true)
                return
            }
        case .tracks:
            if activeItem == nil || activeItem?.status == .failed, let entry = queue.current {
                load(entry: entry, startAt: currentTime, playWhenReady: true)
                return
            }
        }
        audioSession.activate()
        player.play()
        isPlaying = true
        wantsPlayback = true
        pausedAt = nil
        pausedByRouteChangeAt = nil
        publishTime()
    }

    func pause() {
        player.pause()
        isPlaying = false
        wantsPlayback = false
        pausedAt = Date()
        publishTime()
        saveNow()
    }

    func stop() {
        pause()
        clearItems()
        resetForNewContext()
        queue.reset()
        mode = .idle
        currentTrack = nil
        currentStation = nil
        currentTime = 0
        duration = 0
        artwork = nil
        palette = .fallback
        nowPlaying.clear()
        saveNow()
    }

    func next() {
        switch mode {
        case .idle:
            return
        case .radio:
            switchStation(by: 1)
        case .tracks:
            consecutiveFailures = 0
            let shouldPlay = isPlaying || isBuffering
            if let entry = queue.advance(automatic: false) {
                load(entry: entry, playWhenReady: shouldPlay)
            } else {
                handleEndOfQueue(userInitiated: true)
            }
        }
    }

    func previous() {
        switch mode {
        case .idle:
            return
        case .radio:
            switchStation(by: -1)
        case .tracks:
            if currentTime > 3 || !queue.hasPrevious {
                seek(to: 0)
                return
            }
            let shouldPlay = isPlaying || isBuffering
            if let entry = queue.goBack() {
                load(entry: entry, playWhenReady: shouldPlay)
            } else {
                seek(to: 0)
            }
        }
    }

    func seek(to time: TimeInterval) {
        guard mode == .tracks else { return }
        let upperBound = duration > 0 ? max(duration - 0.5, 0) : time
        let target = min(max(0, time), upperBound)
        currentTime = target
        guard let item = activeItem, item.status == .readyToPlay else {
            pendingSeek = target
            return
        }
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.isSeeking = false
                self?.publishTime()
            }
        }
        publishTime()
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    func toggleShuffle() {
        guard mode == .tracks else { return }
        queue.setShuffle(!queue.isShuffled)
        queueDidChange()
    }

    func setShuffle(_ enabled: Bool) {
        guard mode == .tracks, queue.isShuffled != enabled else { return }
        queue.setShuffle(enabled)
        queueDidChange()
    }

    func cycleRepeatMode() {
        setRepeatMode(queue.repeatMode.next)
    }

    func setRepeatMode(_ mode: RepeatMode) {
        queue.repeatMode = mode
        queueDidChange()
    }

    // MARK: - Warteschlange bearbeiten

    func jumpToUserQueue(index: Int) {
        guard let entry = queue.jumpToUserQueue(index: index) else { return }
        load(entry: entry, playWhenReady: true)
    }

    func jumpToUpcoming(offset: Int) {
        guard let entry = queue.jumpToUpcomingContext(offset: offset) else { return }
        load(entry: entry, playWhenReady: true)
    }

    func removeFromUserQueue(at offsets: IndexSet) {
        queue.removeFromUserQueue(at: offsets)
        queueDidChange()
    }

    func moveInUserQueue(from source: IndexSet, to destination: Int) {
        queue.moveInUserQueue(from: source, to: destination)
        queueDidChange()
    }

    func removeUpcoming(at offsets: IndexSet) {
        queue.removeUpcomingContext(at: offsets)
        queueDidChange()
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        queue.moveUpcomingContext(from: source, to: destination)
        queueDidChange()
    }

    func clearUserQueue() {
        queue.clearUserQueue()
        queueDidChange()
    }

    func clearUpcoming() {
        queue.clearUpcoming()
        autoplayEntryIDs.removeAll()
        queueDidChange()
    }

    func clearHistory() {
        queue.clearHistory()
        scheduleSave()
    }

    /// Spielt einen Titel aus dem Verlauf erneut (als Nächstes einreihen und springen).
    func replay(_ entry: QueueEntry) {
        queue.playNext([entry.track])
        if let next = queue.advance(automatic: false) {
            load(entry: next, playWhenReady: true)
        }
    }

    // MARK: - Schlaf-Timer

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        if stopAfterCurrentTrack {
            stopAfterCurrentTrack = false
            preloadNext()
        }
        guard let minutes else {
            sleepTimerEnd = nil
            return
        }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimerEnd = end
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pause()
            self?.sleepTimerEnd = nil
            self?.toasts.show("Schlaf-Timer: Wiedergabe angehalten", symbol: "moon.zzz.fill")
        }
        toasts.show("Schlaf-Timer: \(minutes) Min.", symbol: "moon.zzz.fill")
    }

    func setSleepAtEndOfTrack() {
        sleepTask?.cancel()
        sleepTimerEnd = nil
        stopAfterCurrentTrack = true
        removePreloaded()
        toasts.show("Wiedergabe stoppt nach diesem Titel", symbol: "moon.zzz.fill")
    }

    // MARK: - Laden der Titel

    private func resetForNewContext() {
        origin = nil
        stationSeed = nil
        stationPage = 0
        autoplayEntryIDs.removeAll()
        awaitingMoreTracks = false
        consecutiveFailures = 0
        radioReconnectAttempts = 0
        radioContext = []
        streamTitle = nil
    }

    private func makeItem(for track: Track) -> AVPlayerItem? {
        guard let baseURL = library.playbackURL(for: track) else { return nil }
        if !baseURL.isFileURL && !network.isOnline {
            return nil
        }
        var url = baseURL
        var isLosslessVariant = false
        if !baseURL.isFileURL, let losslessURL = losslessURL(for: track) {
            url = losslessURL
            isLosslessVariant = true
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: url.isFileURL])
        return KlangPlayerItem(asset: asset, trackID: track.id, isLosslessVariant: isLosslessVariant)
    }

    /// Verlustfreie Adresse, wenn die Einstellungen es erlauben und sie in dieser Sitzung nicht gescheitert ist.
    private func losslessURL(for track: Track) -> URL? {
        guard !isLosslessPausedForSession,
              settings.allowsLosslessStreaming(onExpensiveNetwork: network.isExpensive),
              !losslessFailedTrackIDs.contains(track.id)
        else { return nil }
        return track.resolvedLosslessURL
    }

    /// Spielt den Titel in Standardqualität weiter (Lossless-Variante defekt oder Verbindung zu langsam).
    private func fallBackToStandardQuality(for item: KlangPlayerItem, notify: Bool) {
        losslessFailedTrackIDs.insert(item.trackID)
        if item === preloadedItem {
            removePreloaded()
            preloadNext()
            return
        }
        guard item === activeItem, let entry = queue.current, entry.track.id == item.trackID else { return }
        let position = currentTime
        let resume = wantsPlayback
        let recorded = hasRecordedPlay
        load(entry: entry, startAt: position, playWhenReady: resume)
        hasRecordedPlay = recorded
        if notify {
            toasts.show(
                isLosslessPausedForSession
                    ? "Lossless pausiert – die Verbindung ist zu langsam"
                    : "Verbindung zu langsam für Lossless – weiter in Standardqualität",
                symbol: "waveform"
            )
        }
    }

    /// Nach Änderungen an den Lossless-Einstellungen wieder alles erlauben
    /// und den vorgeladenen nächsten Titel mit den neuen Einstellungen laden.
    func resetLosslessState() {
        losslessFailedTrackIDs.removeAll()
        losslessStallFallbacks = 0
        isLosslessPausedForSession = false
        removePreloaded()
        preloadNext()
    }

    /// Bricht Lossless ab, wenn der Stream zu lange puffert.
    private func watchLosslessStall() {
        guard isBuffering, let item = activeItem as? KlangPlayerItem, item.isLosslessVariant else {
            losslessStallTask?.cancel()
            losslessStallTask = nil
            return
        }
        guard losslessStallTask == nil else { return }
        losslessStallTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.losslessStallTask = nil
            guard self.isBuffering, self.activeItem === item else { return }
            self.losslessStallFallbacks += 1
            if self.losslessStallFallbacks >= 2 {
                self.isLosslessPausedForSession = true
            }
            self.fallBackToStandardQuality(for: item, notify: true)
        }
    }

    /// Liest Codec und Auflösung des aktiven Titels aus.
    private func inspectFormat(of item: AVPlayerItem) {
        formatTask?.cancel()
        let asset = item.asset
        formatTask = Task { [weak self] in
            let info = await AudioFormatInspector.inspect(asset)
            guard !Task.isCancelled, let self, self.activeItem === item else { return }
            self.currentFormat = info
            if let info, info.isLossless {
                self.audioSession.preferSampleRate(info.sampleRate)
            }
        }
    }

    /// Lädt einen Eintrag als aktuellen Titel (ersetzt alles im Player).
    private func load(entry: QueueEntry, startAt time: TimeInterval = 0, playWhenReady: Bool) {
        mode = .tracks
        currentStation = nil
        streamTitle = nil
        clearItems()

        guard let item = makeItem(for: entry.track) else {
            handleUnavailable(entry: entry, playWhenReady: playWhenReady)
            return
        }

        currentTrack = entry.track
        currentTime = time
        duration = entry.track.duration ?? 0
        hasRecordedPlay = false
        pendingSeek = time > 1 ? time : nil
        currentFormat = nil

        activeItem = item
        activeEntryID = entry.id
        observe(item)
        player.insert(item, after: nil)

        if playWhenReady {
            audioSession.activate()
            player.play()
            isPlaying = true
            wantsPlayback = true
            pausedAt = nil
        } else {
            player.pause()
            isPlaying = false
            wantsPlayback = false
        }

        updateNowPlayingContent()
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))
        preloadNext()
        ensureUpcomingTracks()
        scheduleSave()
    }

    /// Titel ist nicht abspielbar (offline oder Datei fehlt) → zum nächsten verfügbaren springen.
    private func handleUnavailable(entry: QueueEntry, playWhenReady: Bool) {
        currentTrack = entry.track
        let offline = !network.isOnline
        consecutiveFailures += 1
        if consecutiveFailures <= 25, let next = queue.advance(automatic: false) {
            load(entry: next, playWhenReady: playWhenReady)
            return
        }
        consecutiveFailures = 0
        isPlaying = false
        player.pause()
        toasts.showError(offline ? "Keine Internetverbindung – geladene Titel findest du unter „Mediathek › Geladen“." : "Der Titel ist nicht verfügbar.")
    }

    private func clearItems() {
        let items = [activeItem, preloadedItem].compactMap { $0 }
        activeItem = nil
        activeEntryID = nil
        preloadedItem = nil
        preloadedEntryID = nil
        for item in items {
            itemObservations[ObjectIdentifier(item)] = nil
        }
        metadataReceiver = nil
        player.removeAllItems()
    }

    /// Lädt den nächsten Titel vor, damit der Übergang ohne Pause erfolgt.
    private func preloadNext() {
        guard mode == .tracks, let active = activeItem else { return }
        if stopAfterCurrentTrack {
            removePreloaded()
            return
        }
        let next = queue.peekNext
        if let preloadedItem {
            if let next, next.id == preloadedEntryID, player.items().contains(preloadedItem) {
                return
            }
            removePreloaded()
        }
        guard let next, let item = makeItem(for: next.track) else { return }
        guard player.canInsert(item, after: active) else { return }
        player.insert(item, after: active)
        preloadedItem = item
        preloadedEntryID = next.id
        observe(item)
    }

    private func removePreloaded() {
        guard let item = preloadedItem else { return }
        itemObservations[ObjectIdentifier(item)] = nil
        player.remove(item)
        preloadedItem = nil
        preloadedEntryID = nil
    }

    private func queueDidChange() {
        preloadNext()
        nowPlaying.updateModes(repeatMode: queue.repeatMode, shuffled: queue.isShuffled)
        updateNowPlayingContent()
        ensureUpcomingTracks()
        scheduleSave()
    }

    // MARK: - Autoplay & Endlos-Sender

    /// Lädt weitere Titel, wenn die Warteschlange zu Ende geht.
    private func ensureUpcomingTracks(force: Bool = false) {
        guard mode == .tracks, !isLoadingMore else { return }
        guard force || (queue.userQueue.isEmpty && queue.remainingContextCount < 3 && queue.repeatMode == .off) else { return }
        guard network.isOnline else { return }

        if let seed = stationSeed {
            loadMoreStationTracks(seed)
        } else if settings.autoplay, let seedTrack = currentTrack {
            loadAutoplayTracks(similarTo: seedTrack)
        } else if awaitingMoreTracks {
            awaitingMoreTracks = false
            finishPlaybackAtEnd()
        }
    }

    private func excludedTrackIDs() -> Set<String> {
        var ids = Set(queue.context.map(\.track.id))
        ids.formUnion(queue.history.map(\.track.id))
        ids.formUnion(queue.userQueue.map(\.track.id))
        return ids
    }

    private func loadAutoplayTracks(similarTo track: Track) {
        isLoadingMore = true
        let excluded = excludedTrackIDs()
        Task { [weak self, catalog] in
            let tracks = await catalog.similarTracks(to: track, excluding: excluded, limit: 20)
            self?.appendLoadedTracks(tracks, markAsAutoplay: true)
        }
    }

    private func loadMoreStationTracks(_ seed: StationSeed) {
        isLoadingMore = true
        let excluded = excludedTrackIDs()
        let page = stationPage + 1
        Task { [weak self, catalog] in
            let tracks = (try? await catalog.stationTracks(for: seed, page: page, excluding: excluded)) ?? []
            guard let self else { return }
            if self.stationSeed == seed {
                self.stationPage = page
            }
            self.appendLoadedTracks(tracks, markAsAutoplay: false)
        }
    }

    private func appendLoadedTracks(_ tracks: [Track], markAsAutoplay: Bool) {
        isLoadingMore = false
        guard mode == .tracks else { return }
        guard !tracks.isEmpty else {
            if awaitingMoreTracks {
                awaitingMoreTracks = false
                finishPlaybackAtEnd()
            }
            return
        }
        let before = Set(queue.context.map(\.id))
        queue.appendToContext(tracks)
        if markAsAutoplay {
            for entry in queue.context where !before.contains(entry.id) {
                autoplayEntryIDs.insert(entry.id)
            }
        }
        if awaitingMoreTracks {
            awaitingMoreTracks = false
            if let entry = queue.advance(automatic: false) {
                load(entry: entry, playWhenReady: true)
                return
            }
        }
        preloadNext()
        scheduleSave()
    }

    private func handleEndOfQueue(userInitiated: Bool) {
        if stationSeed != nil || settings.autoplay, network.isOnline {
            awaitingMoreTracks = true
            if isLoadingMore { return }
            ensureUpcomingTracks(force: true)
            return
        }
        finishPlaybackAtEnd()
    }

    /// Ende erreicht: zurück an den Anfang und pausieren.
    private func finishPlaybackAtEnd() {
        wantsPlayback = false
        if let entry = queue.rewindToStart() {
            load(entry: entry, playWhenReady: false)
        } else {
            player.pause()
            isPlaying = false
        }
        publishTime()
    }

    // MARK: - Radio

    private func startRadio(_ station: RadioStation, playWhenReady: Bool) {
        clearItems()
        mode = .radio
        currentStation = station
        currentTrack = nil
        streamTitle = nil
        currentTime = 0
        duration = 0
        currentFormat = nil

        guard network.isOnline else {
            isPlaying = false
            toasts.showError("Radio benötigt eine Internetverbindung")
            updateNowPlayingContent()
            return
        }

        let item = AVPlayerItem(url: station.streamURL)
        let receiver = StreamMetadataReceiver { [weak self] title in
            self?.handleStreamTitle(title)
        }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(receiver, queue: .main)
        item.add(output)
        metadataReceiver = receiver

        activeItem = item
        activeEntryID = nil
        observe(item)
        player.insert(item, after: nil)
        if playWhenReady {
            audioSession.activate()
            player.play()
            isPlaying = true
            wantsPlayback = true
            pausedAt = nil
        }
        updateNowPlayingContent()
        loadArtwork(url: station.faviconURL?.upgradedToHTTPS)
        scheduleSave()
    }

    private func switchStation(by offset: Int) {
        guard let station = currentStation, radioContext.count > 1,
              let index = radioContext.firstIndex(where: { $0.id == station.id }) else { return }
        let nextIndex = (index + offset + radioContext.count) % radioContext.count
        let target = radioContext[nextIndex]
        radioReconnectAttempts = 0
        currentStation = target
        origin = .item(.station(target))
        library.recordRecent(.item(.station(target)))
        startRadio(target, playWhenReady: true)
    }

    /// Verbindung zum Sender verloren → bis zu zwei neue Versuche.
    private func reconnectRadio() {
        guard let station = currentStation else { return }
        guard radioReconnectAttempts < 2 else {
            radioReconnectAttempts = 0
            player.pause()
            isPlaying = false
            wantsPlayback = false
            toasts.showError("Der Sender ist gerade nicht erreichbar")
            return
        }
        radioReconnectAttempts += 1
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, self.mode == .radio, self.currentStation?.id == station.id else { return }
            self.startRadio(station, playWhenReady: true)
        }
    }

    private func handleStreamTitle(_ title: String?) {
        guard mode == .radio else { return }
        let cleaned = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned
        guard value != streamTitle else { return }
        streamTitle = value
        updateNowPlayingContent()
    }

    // MARK: - Beobachtung des Players

    private func observePlayer() {
        playerObservations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updatePlaybackStatus() }
        })
        playerObservations.append(player.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.handleCurrentItemChange() }
        })
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(time)
            }
        }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations[ObjectIdentifier(item)] = item.observe(\.status, options: [.new]) { [weak self, weak item] _, _ in
            Task { @MainActor in
                guard let item else { return }
                self?.handleStatusChange(of: item)
            }
        }
    }

    private func updatePlaybackStatus() {
        let status = player.timeControlStatus
        isBuffering = status == .waitingToPlayAtSpecifiedRate && player.currentItem != nil
        if status == .playing {
            isPlaying = true
            consecutiveFailures = 0
            radioReconnectAttempts = 0
        } else if status == .paused {
            isPlaying = false
        }
        publishTime()
        watchLosslessStall()
    }

    private func handleStatusChange(of item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay:
            guard item === activeItem else { return }
            if let pendingSeek {
                self.pendingSeek = nil
                item.seek(to: CMTime(seconds: pendingSeek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
            }
            let itemDuration = item.duration.seconds
            if mode == .tracks, itemDuration.isFinite, itemDuration > 0 {
                duration = itemDuration
                updateNowPlayingContent()
            }
            if mode == .tracks {
                inspectFormat(of: item)
            }
        case .failed:
            handleFailure(of: item)
        default:
            break
        }
    }

    private func handleFailure(of item: AVPlayerItem) {
        if let klangItem = item as? KlangPlayerItem, klangItem.isLosslessVariant,
           klangItem === activeItem || klangItem === preloadedItem {
            // Verlustfreie Variante nicht abspielbar → dieselbe Stelle in Standardqualität.
            fallBackToStandardQuality(for: klangItem, notify: false)
            return
        }
        if item === preloadedItem {
            // Der vorgeladene Titel ist defekt: entfernen; beim Übergang wird er übersprungen.
            removePreloaded()
            return
        }
        guard item === activeItem else { return }
        let message = item.error.map { KlangError($0).localizedDescription }

        if mode == .radio {
            reconnectRadio()
            return
        }

        consecutiveFailures += 1
        if consecutiveFailures >= 4 {
            consecutiveFailures = 0
            player.pause()
            isPlaying = false
            toasts.showError(message ?? "Wiedergabe nicht möglich")
            return
        }
        toasts.showError("„\(currentTrack?.title ?? "Titel")“ kann nicht abgespielt werden – weiter zum nächsten Titel")
        if let entry = queue.advance(automatic: false) {
            load(entry: entry, playWhenReady: true)
        } else {
            handleEndOfQueue(userInitiated: false)
        }
    }

    private func handleCurrentItemChange() {
        let current = player.currentItem
        if current === activeItem { return }

        if let current, current === preloadedItem {
            // Automatischer Übergang zum vorgeladenen Titel.
            if let previous = activeItem {
                itemObservations[ObjectIdentifier(previous)] = nil
            }
            let expectedID = preloadedEntryID
            activeItem = current
            activeEntryID = expectedID
            preloadedItem = nil
            preloadedEntryID = nil

            guard let entry = queue.advance(automatic: true) else {
                handleEndOfQueue(userInitiated: false)
                return
            }
            if entry.id != expectedID {
                load(entry: entry, playWhenReady: true)
                return
            }
            didStartAutomatically(entry)
            return
        }

        if current == nil, let finished = activeItem {
            // Der letzte Titel im Player ist zu Ende.
            itemObservations[ObjectIdentifier(finished)] = nil
            activeItem = nil
            activeEntryID = nil
            if mode == .radio {
                if wantsPlayback {
                    reconnectRadio()
                }
                return
            }
            if stopAfterCurrentTrack {
                stopAfterCurrentTrack = false
                if let entry = queue.advance(automatic: true) {
                    load(entry: entry, playWhenReady: false)
                } else {
                    finishPlaybackAtEnd()
                }
                toasts.show("Schlaf-Timer: Wiedergabe angehalten", symbol: "moon.zzz.fill")
                return
            }
            if let entry = queue.advance(automatic: true) {
                load(entry: entry, playWhenReady: true)
            } else {
                handleEndOfQueue(userInitiated: false)
            }
        }
    }

    private func didStartAutomatically(_ entry: QueueEntry) {
        currentTrack = entry.track
        currentTime = 0
        duration = entry.track.duration ?? 0
        hasRecordedPlay = false
        currentFormat = nil
        if let item = activeItem, item.status == .readyToPlay {
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 {
                duration = seconds
            }
            inspectFormat(of: item)
        }
        updateNowPlayingContent()
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))
        preloadNext()
        ensureUpcomingTracks()
        scheduleSave()
    }

    private func handleTick(_ time: CMTime) {
        guard !isSeeking else { return }
        let seconds = time.seconds
        if seconds.isFinite, mode == .tracks {
            currentTime = max(0, seconds)
        }
        guard mode == .tracks else { return }

        if let item = activeItem, item.status == .readyToPlay {
            let itemDuration = item.duration.seconds
            if itemDuration.isFinite, itemDuration > 0, abs(itemDuration - duration) > 0.5 {
                duration = itemDuration
                updateNowPlayingContent()
            }
        }

        if !hasRecordedPlay, isPlaying, let track = currentTrack {
            let threshold = duration > 0 ? min(30, duration * 0.5) : 30
            if currentTime >= threshold {
                hasRecordedPlay = true
                if settings.recordHistory {
                    library.recordPlay(track, contextTitle: queue.contextTitle)
                }
            }
        }

        let second = Int(currentTime)
        if abs(second - lastSavedSecond) >= 15 {
            lastSavedSecond = second
            scheduleSave()
        }
    }

    // MARK: - Unterbrechungen & Fernbedienung

    private func handleAudioSessionEvent(_ event: AudioSessionController.Event) {
        switch event {
        case .interruptionBegan:
            wasPlayingBeforeInterruption = wantsPlayback
            isPlaying = false
            publishTime()
        case .interruptionEnded(let shouldResume):
            if shouldResume && wasPlayingBeforeInterruption {
                play()
            }
            wasPlayingBeforeInterruption = false
        case .outputDeviceRemoved:
            let wasPlaying = wantsPlayback
            pause()
            pausedByRouteChangeAt = wasPlaying ? Date() : nil
        case .outputDeviceAdded:
            // Optional: weiterspielen, wenn das Gerät innerhalb von 10 Minuten wieder verbunden wird.
            if settings.resumeOnReconnect, hasContent, !isPlaying,
               let pausedAt = pausedByRouteChangeAt, Date().timeIntervalSince(pausedAt) < 600 {
                play()
            }
            pausedByRouteChangeAt = nil
        case .mediaServicesReset:
            let wasPlaying = isPlaying
            if mode == .radio, let station = currentStation {
                startRadio(station, playWhenReady: wasPlaying)
            } else if let entry = queue.current {
                load(entry: entry, startAt: currentTime, playWhenReady: wasPlaying)
            }
        }
    }

    private func handleRemoteCommand(_ command: NowPlayingService.Command) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .togglePlayPause: togglePlayPause()
        case .next: next()
        case .previous: previous()
        case .seek(let time): seek(to: time)
        case .setRepeat(let mode): setRepeatMode(mode)
        case .setShuffle(let enabled): setShuffle(enabled)
        }
    }

    // MARK: - Sperrbildschirm / Dynamic Island

    private func updateNowPlayingContent() {
        switch mode {
        case .idle:
            nowPlaying.clear()
            return
        case .tracks:
            guard let track = currentTrack else { return }
            let content = NowPlayingService.Content(
                title: track.title,
                artist: track.artistName,
                album: track.albumTitle,
                duration: duration,
                isLiveStream: false,
                queueIndex: max(queue.position, 0),
                queueCount: queue.order.count
            )
            nowPlaying.update(content: content, elapsed: currentTime, isPlaying: isPlaying)
            nowPlaying.setSeekingEnabled(true)
            nowPlaying.setNavigationEnabled(next: true, previous: true)
        case .radio:
            guard let station = currentStation else { return }
            let content = NowPlayingService.Content(
                title: streamTitle ?? station.name,
                artist: streamTitle == nil ? (station.subtitle.isEmpty ? "Live-Radio" : station.subtitle) : station.name,
                album: nil,
                duration: 0,
                isLiveStream: true,
                queueIndex: nil,
                queueCount: nil
            )
            nowPlaying.update(content: content, elapsed: 0, isPlaying: isPlaying)
            nowPlaying.setSeekingEnabled(false)
            let canSwitch = radioContext.count > 1
            nowPlaying.setNavigationEnabled(next: canSwitch, previous: canSwitch)
        }
    }

    private func publishTime() {
        nowPlaying.updateTime(elapsed: mode == .radio ? 0 : currentTime, isPlaying: isPlaying)
    }

    private func loadArtwork(url: URL?) {
        artworkTask?.cancel()
        guard let url else {
            artwork = nil
            palette = .fallback
            nowPlaying.updateArtwork(nil, elapsed: currentTime, isPlaying: isPlaying)
            return
        }
        artworkTask = Task { [weak self] in
            let image = await ImagePipeline.shared.largeImage(for: url)
            guard !Task.isCancelled, let self else { return }
            self.artwork = image
            self.nowPlaying.updateArtwork(image, elapsed: self.currentTime, isPlaying: self.isPlaying)
            let palette = await ArtworkPalette.extract(from: image)
            guard !Task.isCancelled else { return }
            self.palette = palette
        }
    }

    // MARK: - Zustand speichern & wiederherstellen

    private struct SavedState: Codable {
        var queue: PlaybackQueue
        var currentTime: TimeInterval
        var origin: PlaybackOrigin?
        var stationSeed: StationSeed?
        var stationPage: Int
        var station: RadioStation?
        var radioContext: [RadioStation]
        var autoplayEntryIDs: [UUID]
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Speichert Warteschlange und Position (z. B. wenn die App in den Hintergrund geht).
    func saveNow() {
        saveTask?.cancel()
        let url = FileLocations.playbackStateFile
        guard mode != .idle else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let state = SavedState(
            queue: queue,
            currentTime: currentTime,
            origin: origin,
            stationSeed: stationSeed,
            stationPage: stationPage,
            station: mode == .radio ? currentStation : nil,
            radioContext: mode == .radio ? radioContext : [],
            autoplayEntryIDs: Array(autoplayEntryIDs)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    private func restoreState() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: FileLocations.playbackStateFile),
              let state = try? decoder.decode(SavedState.self, from: data) else { return }

        if let station = state.station {
            mode = .radio
            currentStation = station
            radioContext = state.radioContext.isEmpty ? [station] : state.radioContext
            origin = state.origin
            updateNowPlayingContent()
            loadArtwork(url: station.faviconURL?.upgradedToHTTPS)
            return
        }

        guard let entry = state.queue.current else { return }
        queue = state.queue
        origin = state.origin
        stationSeed = state.stationSeed
        stationPage = state.stationPage
        autoplayEntryIDs = Set(state.autoplayEntryIDs)
        mode = .tracks
        currentTrack = entry.track
        currentTime = state.currentTime
        duration = entry.track.duration ?? 0
        nowPlaying.updateModes(repeatMode: queue.repeatMode, shuffled: queue.isShuffled)
        // Der Titel wird erst beim Abspielen geladen (spart Daten beim App-Start).
        updateNowPlayingContent()
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))
    }
}

/// Empfängt Titel-Informationen aus Radio-Streams (ICY-Metadaten).
final class StreamMetadataReceiver: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private let onTitle: @MainActor (String?) -> Void

    init(onTitle: @escaping @MainActor (String?) -> Void) {
        self.onTitle = onTitle
    }

    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        let items = groups.flatMap(\.items)
        let preferred = items.first { $0.identifier == .icyMetadataStreamTitle }
            ?? items.first { $0.commonKey == .commonKeyTitle }
        guard let preferred else { return }
        let callback = onTitle
        Task {
            let value = try? await preferred.load(.stringValue)
            await MainActor.run {
                callback(value)
            }
        }
    }
}


/// Player-Eintrag mit Zusatzinformationen (z. B. ob die verlustfreie Variante gespielt wird).
final class KlangPlayerItem: AVPlayerItem {
    let trackID: String
    let isLosslessVariant: Bool

    init(asset: AVAsset, trackID: String, isLosslessVariant: Bool) {
        self.trackID = trackID
        self.isLosslessVariant = isLosslessVariant
        super.init(asset: asset, automaticallyLoadedAssetKeys: nil)
    }
}
