import AVFoundation
import MediaPlayer
import UIKit
import KlangCore

/// Die Wiedergabe-Engine der App.
///
/// * `AVQueuePlayer` mit vorgeladenem Folgetitel für nahtlose Übergänge
/// * Überblenden und AutoMix: zwei Player („Decks“) im Wechsel, uhrgenauer Start des nächsten Titels,
///   Lautstärke- und Tempoangleich nach der Analyse in `TransitionProfileStore`/`TransitionPlanner`
/// * Warteschlange mit „Als Nächstes“, Zufall, Wiederholen und Verlauf (`PlaybackQueue`)
/// * Autoplay: spielt am Ende ähnliche Musik weiter
/// * Endlos-Sender (Genre, Stimmung, Titel, Künstler:in) und Live-Radio mit Titelanzeige
/// * Sperrbildschirm, Kontrollzentrum, Dynamic Island, Kopfhörer-Tasten
/// * Apple-Music-Titel spielt die Musik-App von Apple über das eigene Abo (`SystemMusicPlayerBridge`);
///   die Warteschlange der App bleibt dabei maßgeblich und folgt der Musik-App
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
    /// Laufender Übergang (Anzeige „AutoMix“ bzw. „Überblenden“ im Player).
    private(set) var mixIndicator: MixIndicator?
    /// Der aktuelle Titel kommt von Apple Music und wird von der Musik-App von Apple abgespielt.
    private(set) var isUsingAppleMusic = false

    struct MixIndicator: Equatable {
        let title: String
        /// Tempo und Schläge beider Titel wurden angeglichen.
        let isBeatMatched: Bool
    }

    // MARK: - Abhängigkeiten

    private let library: LibraryStore
    private let settings: AppSettings
    private let catalog: MusicCatalog
    private let toasts: ToastCenter
    private let network: NetworkMonitor
    private let nowPlaying = NowPlayingService()
    private let audioSession = AudioSessionController()
    private let appleMusic: AppleMusicService
    private let systemPlayer = SystemMusicPlayerBridge()

    // MARK: - Engine

    /// Zwei Player („Decks“) im Wechsel: eines spielt, das andere bereitet den nächsten Titel für eine
    /// Überblendung vor. Ohne Übergang arbeitet nur das aktive Deck (lückenlos über die Warteschlange).
    private let decks = [AVQueuePlayer(), AVQueuePlayer()]
    @ObservationIgnored private var activeDeckIndex = 0
    /// Das spielende Deck.
    private var player: AVQueuePlayer { decks[activeDeckIndex] }
    /// Das freie Deck für den nächsten Titel.
    private var standbyDeck: AVQueuePlayer { decks[1 - activeDeckIndex] }
    @ObservationIgnored private var activeItem: AVPlayerItem?
    @ObservationIgnored private var activeEntryID: UUID?
    @ObservationIgnored private var preloadedItem: AVPlayerItem?
    @ObservationIgnored private var preloadedEntryID: UUID?
    @ObservationIgnored private var itemObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private var playerObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var timeObservers: [Any] = []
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

    // MARK: - Übergänge (Überblenden & AutoMix)

    private struct RunningTransition {
        let plan: TransitionPlan
        let fadingDeckIndex: Int
        let fadingItem: AVPlayerItem
        /// Tatsächlich verwendete Rate des neuen Titels.
        let rate: Double
    }

    /// Auf dem freien Deck vorbereiteter nächster Titel.
    @ObservationIgnored private var standbyItem: AVPlayerItem?
    @ObservationIgnored private var standbyEntryID: UUID?
    /// Startposition, auf die das freie Deck gesetzt wurde (übersprungene Stille).
    @ObservationIgnored private var standbyPosition: TimeInterval?
    @ObservationIgnored private var transitionProfiles: (tail: TransitionTail?, head: TransitionHead?) = (nil, nil)
    @ObservationIgnored private var plannedTransition: TransitionPlan?
    @ObservationIgnored private var runningTransition: RunningTransition?
    @ObservationIgnored private var profileTask: Task<Void, Never>?
    @ObservationIgnored private var armTask: Task<Void, Never>?
    @ObservationIgnored private var rampTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    // MARK: - Apple Music (Musik-App von Apple)

    /// Abschnitt der Warteschlange, den die Musik-App gerade als eigene Warteschlange hat (`nil` = nicht verbunden).
    @ObservationIgnored private var appleRun: ExternalPlayerRun?
    /// Erhöht sich bei jedem Start; ältere Rückmeldungen werden ignoriert.
    @ObservationIgnored private var appleStartToken = 0
    /// Neue Warteschlange übergeben, die Musik-App meldet aber noch nicht den richtigen Titel.
    @ObservationIgnored private var appleStartPending = false
    @ObservationIgnored private var appleStartDeadline: Date?
    @ObservationIgnored private var appleStartError: Error?
    @ObservationIgnored private var applePollTask: Task<Void, Never>?
    @ObservationIgnored private var applePollID = 0
    /// Der letzte Titel des Abschnitts war kurz vor dem Ende (erkennt das Ende des Abschnitts).
    @ObservationIgnored private var appleNearEndOfRun = false
    @ObservationIgnored private var appleMissingSince: Date?
    @ObservationIgnored private var appleLastTime: TimeInterval = 0
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []

    init(
        library: LibraryStore,
        settings: AppSettings,
        catalog: MusicCatalog,
        toasts: ToastCenter,
        network: NetworkMonitor,
        appleMusic: AppleMusicService
    ) {
        self.library = library
        self.settings = settings
        self.catalog = catalog
        self.toasts = toasts
        self.network = network
        self.appleMusic = appleMusic

        for deck in decks {
            deck.automaticallyWaitsToMinimizeStalling = true
            deck.actionAtItemEnd = .advance
        }
        audioSession.configure()
        audioSession.onEvent = { [weak self] event in
            self?.handleAudioSessionEvent(event)
        }
        nowPlaying.registerCommands { [weak self] command in
            self?.handleRemoteCommand(command)
        }
        observePlayer()
        systemPlayer.onChange = { [weak self] in
            self?.syncFromSystemPlayer()
        }
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applicationDidBecomeActive()
            }
        })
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
        if isUsingAppleMusic { return currentTime }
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
        let playable = tracks.filter(\.hasPlaybackSource)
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
        if isUsingAppleMusic, mode == .tracks {
            resumeAppleMusic()
            return
        }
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
        if isUsingAppleMusic {
            pauseAppleMusic()
            return
        }
        completeTransitionNow()
        player.pause()
        isPlaying = false
        wantsPlayback = false
        pausedAt = Date()
        publishTime()
        saveNow()
    }

    func stop() {
        pause()
        leaveAppleMusic(pauseSystemPlayer: true)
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
        if isUsingAppleMusic {
            seekAppleMusic(to: time)
            return
        }
        completeTransitionNow()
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
            refreshAppleMusicQueueForSleepTimer()
            return
        }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimerEnd = end
        // Die Musik-App spielt auch weiter, wenn diese App ruht: Ende direkt in ihre Warteschlange schreiben.
        refreshAppleMusicQueueForSleepTimer()
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.sleepTimerEnd = nil
            self?.pause()
            self?.toasts.show("Schlaf-Timer: Wiedergabe angehalten", symbol: "moon.zzz.fill")
        }
        toasts.show("Schlaf-Timer: \(minutes) Min.", symbol: "moon.zzz.fill")
    }

    func setSleepAtEndOfTrack() {
        sleepTask?.cancel()
        sleepTimerEnd = nil
        stopAfterCurrentTrack = true
        removePreloaded()
        cancelStandby()
        refreshAppleMusicQueueForSleepTimer()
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
        let item = KlangPlayerItem(asset: asset, trackID: track.id, isLosslessVariant: isLosslessVariant)
        // Beste Qualität bei Tempoanpassung (AutoMix gleicht das Tempo um wenige Prozent an).
        item.audioTimePitchAlgorithm = .spectral
        return item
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
        if item === standbyItem {
            cancelStandby()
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
        cancelStandby()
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
        if entry.track.isAppleMusic {
            loadAppleMusic(entry: entry, startAt: time, playWhenReady: playWhenReady)
            return
        }
        leaveAppleMusic(pauseSystemPlayer: true)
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
        cancelTransitionWork()
        let items = [activeItem, preloadedItem, standbyItem].compactMap { $0 }
        activeItem = nil
        activeEntryID = nil
        preloadedItem = nil
        preloadedEntryID = nil
        standbyItem = nil
        standbyEntryID = nil
        standbyPosition = nil
        for item in items {
            itemObservations[ObjectIdentifier(item)] = nil
        }
        metadataReceiver = nil
        standbyDeck.pause()
        for deck in decks {
            deck.removeAllItems()
        }
    }

    /// Bereitet den nächsten Titel vor: für eine Überblendung auf dem freien Deck,
    /// sonst lückenlos hinter dem aktuellen Titel in der Warteschlange des Players.
    private func preloadNext() {
        guard mode == .tracks, !isUsingAppleMusic, let active = activeItem else { return }
        // Während einer Überblendung ist das zweite Deck noch mit dem Ausklang belegt.
        guard runningTransition == nil else { return }
        if stopAfterCurrentTrack {
            removePreloaded()
            cancelStandby()
            return
        }
        let next = queue.peekNext
        if let next, wantsTransition(to: next) {
            removePreloaded()
            prepareStandby(next)
            return
        }
        cancelStandby()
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
        syncAppleMusicQueue()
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
        } else if settings.autoplay, let seedTrack = currentTrack, !seedTrack.isAppleMusic {
            // Nach Apple-Music-Titeln übernimmt die Autoplay-Funktion der Musik-App von Apple.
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
        // Neue Sender-Titel aus Apple Music hängt auch die Musik-App an (läuft dann im Hintergrund weiter).
        syncAppleMusicQueue()
        scheduleSave()
    }

    private func handleEndOfQueue(userInitiated: Bool) {
        let ownAutoplay = settings.autoplay && currentTrack?.isAppleMusic != true
        if stationSeed != nil || ownAutoplay, network.isOnline {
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
        leaveAppleMusic(pauseSystemPlayer: true)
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

    /// Beobachtet beide Decks; Ereignisse zählen nur vom gerade spielenden Deck.
    private func observePlayer() {
        for (index, deck) in decks.enumerated() {
            playerObservations.append(deck.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, self.activeDeckIndex == index else { return }
                    self.updatePlaybackStatus()
                }
            })
            playerObservations.append(deck.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, self.activeDeckIndex == index else { return }
                    self.handleCurrentItemChange()
                }
            })
            let observer = deck.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, self.activeDeckIndex == index else { return }
                    self.handleTick(time)
                }
            }
            timeObservers.append(observer)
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
            if item === standbyItem {
                // Dauer des nächsten Titels bekannt → Übergang planen und Startposition setzen.
                updateTransitionPlan()
                return
            }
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
                updateTransitionPlan()
            }
        case .failed:
            handleFailure(of: item)
        default:
            break
        }
    }

    private func handleFailure(of item: AVPlayerItem) {
        if let klangItem = item as? KlangPlayerItem, klangItem.isLosslessVariant,
           klangItem === activeItem || klangItem === preloadedItem || klangItem === standbyItem {
            // Verlustfreie Variante nicht abspielbar → dieselbe Stelle in Standardqualität.
            fallBackToStandardQuality(for: klangItem, notify: false)
            return
        }
        if item === preloadedItem {
            // Der vorgeladene Titel ist defekt: entfernen; beim Übergang wird er übersprungen.
            removePreloaded()
            return
        }
        if item === standbyItem {
            // Ebenso auf dem freien Deck: keine Überblendung, der Titel wird beim Wechsel übersprungen.
            cancelStandby()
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
            // Vorbereiteter Titel auf dem freien Deck (Überblendung verpasst, z. B. nach dem Spulen).
            if promoteStandby() {
                return
            }
            if let entry = queue.advance(automatic: true) {
                load(entry: entry, playWhenReady: true)
            } else {
                handleEndOfQueue(userInitiated: false)
            }
        }
    }

    private func didStartAutomatically(_ entry: QueueEntry, at startTime: TimeInterval = 0) {
        currentTrack = entry.track
        currentTime = startTime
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
                updateTransitionPlan()
            }
        }

        // Kurz vor dem geplanten Übergang den genauen Start überwachen.
        if let plan = plannedTransition, runningTransition == nil, armTask == nil, isPlaying,
           currentTime >= plan.startTime - 3, currentTime < plan.endTime - 0.2 {
            armTransition()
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

    // MARK: - Übergänge: Überblenden & AutoMix

    /// Nach Änderungen an „Übergänge“ (Einstellungen oder Schalter in der Warteschlange) neu vorbereiten.
    func transitionSettingsChanged() {
        guard mode == .tracks, runningTransition == nil else { return }
        preloadNext()
        updateTransitionPlan()
    }

    /// Soll zum nächsten Titel übergeblendet werden?
    private func wantsTransition(to next: QueueEntry) -> Bool {
        guard settings.transitionMode != .off, mode == .tracks, queue.repeatMode != .one, !isUsingAppleMusic,
              !next.track.isAppleMusic, next.id != activeEntryID, let current = currentTrack,
              !audioSession.isUsingAirPlay else { return false }
        return TransitionPlanner.allowsTransition(from: current, to: next.track)
    }

    /// Woher die Analyse ihre Audiodaten bekommt: lokale Datei oder Ausschnitt des Streams.
    private func analysisSource(for track: Track) -> TransitionProfileStore.Source {
        guard let url = library.playbackURL(for: track) else { return .unavailable }
        if url.isFileURL {
            return .file(url)
        }
        guard network.isOnline, !network.isConstrained, let stream = track.streamURL else { return .unavailable }
        return .remote(stream, budget: network.isExpensive ? .cellular : .wifi)
    }

    /// Lädt den nächsten Titel stumm und pausiert auf das freie Deck.
    private func prepareStandby(_ entry: QueueEntry) {
        if standbyEntryID == entry.id, standbyItem != nil {
            updateTransitionPlan()
            return
        }
        cancelStandby()
        guard let item = makeItem(for: entry.track) else { return }
        // Solange der Titel wartet, nur wenige Sekunden vorpuffern (spart Daten, falls geskippt wird).
        item.preferredForwardBufferDuration = 12
        let deck = standbyDeck
        deck.pause()
        deck.removeAllItems()
        deck.volume = 0
        deck.defaultRate = 1
        deck.automaticallyWaitsToMinimizeStalling = true
        deck.insert(item, after: nil)
        standbyItem = item
        standbyEntryID = entry.id
        standbyPosition = nil
        observe(item)
        loadTransitionProfiles(for: entry)
        updateTransitionPlan()
    }

    /// Verwirft den vorbereiteten Titel auf dem freien Deck.
    private func cancelStandby() {
        profileTask?.cancel()
        profileTask = nil
        armTask?.cancel()
        armTask = nil
        plannedTransition = nil
        transitionProfiles = (nil, nil)
        guard let item = standbyItem else { return }
        itemObservations[ObjectIdentifier(item)] = nil
        standbyItem = nil
        standbyEntryID = nil
        standbyPosition = nil
        guard runningTransition == nil else { return }
        let deck = standbyDeck
        deck.pause()
        deck.removeAllItems()
        deck.volume = 1
    }

    /// Holt Ende des aktuellen und Anfang des nächsten Titels (Cache, Datei oder Stream-Ausschnitt).
    private func loadTransitionProfiles(for entry: QueueEntry) {
        profileTask?.cancel()
        guard let current = currentTrack else { return }
        let outgoingSource = analysisSource(for: current)
        let incomingSource = analysisSource(for: entry.track)
        let outgoingID = current.id
        let incomingID = entry.track.id
        let entryID = entry.id
        profileTask = Task { [weak self] in
            // Kurz warten: wer schnell durch Titel skippt, löst keine Analyse-Downloads aus.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            async let tail = TransitionProfileStore.shared.profile(for: outgoingID, part: .tail, source: outgoingSource)
            async let head = TransitionProfileStore.shared.profile(for: incomingID, part: .head, source: incomingSource)
            let (outgoing, incoming) = await (tail, head)
            guard !Task.isCancelled, let self, self.standbyEntryID == entryID, self.currentTrack?.id == outgoingID else { return }
            self.transitionProfiles = (outgoing?.tail, incoming?.head)
            self.updateTransitionPlan()
        }
    }

    /// Berechnet den Übergang neu (Dauer des Titels, Profile oder Einstellungen haben sich geändert).
    private func updateTransitionPlan() {
        guard mode == .tracks, runningTransition == nil, let entryID = standbyEntryID,
              let next = queue.peekNext, next.id == entryID, duration > 0 else {
            plannedTransition = nil
            return
        }
        var incomingDuration = next.track.duration
        if let item = standbyItem, item.status == .readyToPlay {
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 {
                incomingDuration = seconds
            }
        }
        plannedTransition = TransitionPlanner.plan(TransitionPlanner.Input(
            mode: settings.transitionMode,
            crossfadeDuration: settings.crossfadeDuration,
            outgoingDuration: duration,
            incomingDuration: incomingDuration,
            tail: transitionProfiles.tail,
            head: transitionProfiles.head
        ))
        positionStandby()
    }

    /// Setzt das freie Deck auf die Startposition des nächsten Titels und füllt die Puffer vor.
    private func positionStandby() {
        guard runningTransition == nil, let item = standbyItem, item.status == .readyToPlay else { return }
        let target = plannedTransition?.incomingStart ?? 0
        if let standbyPosition, abs(standbyPosition - target) < 0.001 { return }
        standbyPosition = target
        let deckIndex = 1 - activeDeckIndex
        let rate = Float(plannedTransition?.incomingRate ?? 1)
        decks[deckIndex].seek(
            to: CMTime(seconds: target, preferredTimescale: 48_000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self, weak item] finished in
            Task { @MainActor in
                guard finished, let self, let item, self.standbyItem === item, self.activeDeckIndex != deckIndex else { return }
                let deck = self.decks[deckIndex]
                guard deck.status == .readyToPlay, deck.rate == 0, deck.currentItem === item else { return }
                deck.preroll(atRate: rate, completionHandler: nil)
            }
        }
    }

    /// Überwacht die letzten Sekunden vor dem Übergang im 20-ms-Takt und startet ihn pünktlich.
    private func armTransition() {
        armTask?.cancel()
        armTask = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.armTask = nil }
            }
            while !Task.isCancelled {
                guard let self, let plan = self.plannedTransition, self.runningTransition == nil, self.mode == .tracks else { return }
                let now = self.exactCurrentTime
                // Zurückgespult oder Übergang verpasst → beim nächsten Takt neu bewerten bzw. am Titelende wechseln.
                if now < plan.startTime - 4 || now > plan.endTime - 0.2 { return }
                if self.isPlaying, now >= plan.startTime - 0.25, self.beginTransition(plan) { return }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    /// Startet den nächsten Titel uhrgenau und tauscht die Decks.
    private func beginTransition(_ plannedPlan: TransitionPlan) -> Bool {
        guard mode == .tracks, runningTransition == nil,
              let incomingItem = standbyItem, let incomingEntryID = standbyEntryID,
              incomingItem.status == .readyToPlay,
              let outgoingItem = activeItem,
              queue.peekNext?.id == incomingEntryID,
              !audioSession.isUsingAirPlay else { return false }
        let outgoingIndex = activeDeckIndex
        let incomingIndex = 1 - outgoingIndex
        let incomingDeck = decks[incomingIndex]
        guard incomingDeck.status == .readyToPlay, incomingDeck.currentItem === incomingItem else { return false }

        // Zu spät dran (z. B. nach dem Spulen): ab jetzt starten, Überblendung verkürzen, ohne Tempoangleich.
        var plan = plannedPlan
        let outgoingNow = outgoingItem.currentTime().seconds
        let isLate = outgoingNow.isFinite && outgoingNow > plan.startTime + 0.3
        if isLate {
            plan.duration = max(0.3, plan.endTime - outgoingNow)
            plan.startTime = outgoingNow
            plan.incomingRate = 1
            plan.isBeatMatched = false
        }

        var rate = plan.incomingRate
        if (rate > 1 && !incomingItem.canPlayFastForward) || (rate < 1 && !incomingItem.canPlaySlowForward) {
            rate = 1
        }
        incomingDeck.volume = 0
        incomingDeck.automaticallyWaitsToMinimizeStalling = false
        let startPosition = CMTime(seconds: plan.incomingStart, preferredTimescale: 48_000)
        if !isLate, let hostTime = hostTime(forItemTime: plan.startTime, of: outgoingItem, on: decks[outgoingIndex]) {
            // Der neue Titel startet genau dann, wenn der alte die geplante Stelle erreicht (Schlag auf Schlag).
            incomingDeck.setRate(Float(rate), time: startPosition, atHostTime: hostTime)
        } else {
            // Alter Titel puffert gerade oder Start verspätet: sofort starten.
            incomingDeck.playImmediately(atRate: Float(rate))
        }

        // Rollen tauschen – der neue Titel ist ab jetzt der aktuelle.
        incomingItem.preferredForwardBufferDuration = 0
        itemObservations[ObjectIdentifier(outgoingItem)] = nil
        runningTransition = RunningTransition(plan: plan, fadingDeckIndex: outgoingIndex, fadingItem: outgoingItem, rate: rate)
        activeDeckIndex = incomingIndex
        activeItem = incomingItem
        activeEntryID = incomingEntryID
        standbyItem = nil
        standbyEntryID = nil
        standbyPosition = nil
        plannedTransition = nil
        transitionProfiles = (nil, nil)
        profileTask?.cancel()
        profileTask = nil
        mixIndicator = MixIndicator(
            title: settings.transitionMode == .automix ? "AutoMix" : "Überblenden",
            isBeatMatched: plan.isBeatMatched
        )

        guard let entry = queue.advance(automatic: true) else {
            handleEndOfQueue(userInitiated: false)
            return true
        }
        guard entry.id == incomingEntryID else {
            load(entry: entry, playWhenReady: true)
            return true
        }
        didStartAutomatically(entry, at: plan.incomingStart)
        updatePlaybackStatus()
        startTransitionRamp()
        return true
    }

    /// Host-Zeit, zu der ein laufendes Item die angegebene Position erreicht.
    private func hostTime(forItemTime seconds: TimeInterval, of item: AVPlayerItem, on deck: AVQueuePlayer) -> CMTime? {
        guard deck.timeControlStatus == .playing, deck.rate > 0, deck.currentItem === item,
              let timebase = item.timebase else { return nil }
        let itemTime = CMTime(seconds: seconds, preferredTimescale: 48_000)
        let host = CMSyncConvertTime(itemTime, from: timebase, to: CMClockGetHostTimeClock())
        guard host.isValid, host.isNumeric else { return nil }
        return host
    }

    /// Lautstärkekurven im 20-ms-Takt.
    private func startTransitionRamp() {
        rampTask?.cancel()
        rampTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.stepTransition() else { return }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    /// Ein Schritt der Überblendung; `false`, sobald sie beendet ist.
    private func stepTransition() -> Bool {
        guard let running = runningTransition else { return false }
        let plan = running.plan
        let fadingDeck = decks[running.fadingDeckIndex]
        let length = max(plan.duration, 0.05)
        var progress = 1.0
        if fadingDeck.currentItem === running.fadingItem {
            let outgoingTime = running.fadingItem.currentTime().seconds
            if outgoingTime.isFinite {
                progress = (outgoingTime - plan.startTime) / length
            }
            // Puffert der alte Titel, richtet sich der Fortschritt nach dem neuen.
            if fadingDeck.timeControlStatus != .playing {
                let incomingTime = player.currentTime().seconds
                if incomingTime.isFinite {
                    progress = max(progress, (incomingTime - plan.incomingStart) / max(running.rate, 0.5) / length)
                }
            }
        }
        let gains = plan.gains(at: progress)
        fadingDeck.volume = Float(gains.outgoing)
        player.volume = Float(gains.incoming * plan.incomingGain)
        if progress >= 1 {
            finishTransition()
            return false
        }
        return true
    }

    /// Übergang beendet: altes Deck leeren, Lautstärke und Tempo des neuen Titels zurückführen.
    private func finishTransition() {
        guard let running = runningTransition else { return }
        runningTransition = nil
        rampTask?.cancel()
        rampTask = nil
        let fadingDeck = decks[running.fadingDeckIndex]
        fadingDeck.pause()
        fadingDeck.removeAllItems()
        fadingDeck.volume = 1
        fadingDeck.automaticallyWaitsToMinimizeStalling = true
        player.automaticallyWaitsToMinimizeStalling = true
        mixIndicator = nil
        startSettling(gain: running.plan.incomingGain, rate: running.rate)
        preloadNext()
    }

    /// Führt Pegel und Tempo des neuen Titels über 6 Sekunden unauffällig auf normal zurück.
    private func startSettling(gain startGain: Double, rate startRate: Double) {
        settleTask?.cancel()
        settleTask = nil
        guard startGain < 0.999 || abs(startRate - 1) > 0.0005 else {
            player.volume = 1
            return
        }
        let deckIndex = activeDeckIndex
        settleTask = Task { [weak self] in
            let steps = 60
            var appliedRate = startRate
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self, self.activeDeckIndex == deckIndex else { return }
                let deck = self.decks[deckIndex]
                let x = Double(step) / Double(steps)
                deck.volume = Float(startGain + (1 - startGain) * x)
                let rate = startRate + (1 - startRate) * x
                if abs(rate - appliedRate) >= 0.004 || step == steps {
                    appliedRate = rate
                    if deck.rate > 0 {
                        deck.rate = Float(rate)
                    }
                }
            }
            if !Task.isCancelled {
                self?.settleTask = nil
            }
        }
    }

    /// Bricht das Zurückführen ab und stellt sofort normale Lautstärke und Tempo her.
    private func finishSettling() {
        settleTask?.cancel()
        settleTask = nil
        player.volume = 1
        if player.rate > 0, abs(player.rate - 1) > 0.0001 {
            player.rate = 1
        }
        player.defaultRate = 1
    }

    /// Schließt einen laufenden Übergang sofort ab (Pause, Spulen, Unterbrechung).
    private func completeTransitionNow() {
        armTask?.cancel()
        armTask = nil
        if runningTransition != nil {
            finishTransition()
        }
        finishSettling()
    }

    /// Bricht alles rund um Übergänge ab (neuer Titel, Radio, Stopp).
    private func cancelTransitionWork() {
        armTask?.cancel()
        armTask = nil
        profileTask?.cancel()
        profileTask = nil
        rampTask?.cancel()
        rampTask = nil
        settleTask?.cancel()
        settleTask = nil
        runningTransition = nil
        plannedTransition = nil
        transitionProfiles = (nil, nil)
        mixIndicator = nil
        for deck in decks {
            deck.volume = 1
            deck.defaultRate = 1
            deck.automaticallyWaitsToMinimizeStalling = true
        }
    }

    /// Startet den vorbereiteten Titel des freien Decks direkt – wenn keine Überblendung stattfand
    /// (Übergang verpasst, z. B. nach dem Spulen, oder Ausgabe über AirPlay).
    private func promoteStandby() -> Bool {
        guard runningTransition == nil, let item = standbyItem, let entryID = standbyEntryID,
              queue.peekNext?.id == entryID else { return false }
        let startTime = standbyPosition ?? 0
        armTask?.cancel()
        armTask = nil
        profileTask?.cancel()
        profileTask = nil
        plannedTransition = nil
        transitionProfiles = (nil, nil)
        standbyItem = nil
        standbyEntryID = nil
        standbyPosition = nil
        item.preferredForwardBufferDuration = 0
        activeDeckIndex = 1 - activeDeckIndex
        activeItem = item
        activeEntryID = entryID
        player.volume = 1
        player.defaultRate = 1
        player.automaticallyWaitsToMinimizeStalling = true
        guard let entry = queue.advance(automatic: true) else {
            handleEndOfQueue(userInitiated: false)
            return true
        }
        guard entry.id == entryID else {
            load(entry: entry, playWhenReady: true)
            return true
        }
        if wantsPlayback {
            audioSession.activate()
            player.play()
        }
        didStartAutomatically(entry, at: startTime)
        updatePlaybackStatus()
        return true
    }

    // MARK: - Unterbrechungen & Fernbedienung

    private func handleAudioSessionEvent(_ event: AudioSessionController.Event) {
        if isUsingAppleMusic {
            // Anrufe, getrennte Kopfhörer usw. behandelt die Musik-App von Apple selbst.
            // Unterbrechungen unserer Audio-Sitzung kommen hier von der Musik-App und werden ignoriert.
            return
        }
        switch event {
        case .interruptionBegan:
            wasPlayingBeforeInterruption = wantsPlayback
            completeTransitionNow()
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
            // Über AirPlay wird nicht überblendet – Vorbereitung an das neue Gerät anpassen.
            preloadNext()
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
            if isUsingAppleMusic {
                // Sperrbildschirm und Dynamic Island zeigt die Musik-App von Apple.
                nowPlaying.clear()
                return
            }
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
        guard !isUsingAppleMusic else { return }
        nowPlaying.updateTime(elapsed: mode == .radio ? 0 : currentTime, isPlaying: isPlaying)
    }

    private func loadArtwork(url: URL?) {
        artworkTask?.cancel()
        guard let url else {
            artwork = nil
            palette = .fallback
            if !isUsingAppleMusic {
                nowPlaying.updateArtwork(nil, elapsed: currentTime, isPlaying: isPlaying)
            }
            return
        }
        artworkTask = Task { [weak self] in
            let image = await ImagePipeline.shared.largeImage(for: url)
            guard !Task.isCancelled, let self else { return }
            self.artwork = image
            if !self.isUsingAppleMusic {
                self.nowPlaying.updateArtwork(image, elapsed: self.currentTime, isPlaying: self.isPlaying)
            }
            let palette = await ArtworkPalette.extract(from: image)
            guard !Task.isCancelled else { return }
            self.palette = palette
        }
    }

    // MARK: - Apple Music über die Musik-App von Apple

    /// Lädt einen Apple-Music-Titel: Die Musik-App von Apple übernimmt, der eigene Player ruht.
    private func loadAppleMusic(entry: QueueEntry, startAt time: TimeInterval, playWhenReady: Bool) {
        let wasNative = !isUsingAppleMusic
        clearItems()
        player.pause()
        if wasNative {
            // Eigene Audio-Sitzung freigeben, damit die Musik-App ungestört spielt.
            audioSession.deactivate()
            mixIndicator = nil
        }
        isUsingAppleMusic = true
        systemPlayer.startObserving()
        currentTrack = entry.track
        currentTime = time
        duration = entry.track.duration ?? 0
        hasRecordedPlay = false
        currentFormat = nil
        isBuffering = false
        appleNearEndOfRun = false
        appleMissingSince = nil
        appleLastTime = time
        nowPlaying.clear()
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))

        if playWhenReady {
            isPlaying = true
            wantsPlayback = true
            pausedAt = nil
            startAppleMusicPlayback()
        } else {
            appleStartToken &+= 1
            appleStartPending = false
            if let run = appleRun, systemPlayingIndex(in: run) != nil {
                systemPlayer.pause()
            }
            appleRun = nil
            stopApplePolling()
            isPlaying = false
            wantsPlayback = false
        }
        ensureUpcomingTracks()
        scheduleSave()
    }

    /// Prüft Berechtigung und Abo, dann übernimmt die Musik-App den Abschnitt um den aktuellen Titel.
    private func startAppleMusicPlayback() {
        systemPlayer.startObserving()
        appleStartToken &+= 1
        let token = appleStartToken
        appleStartPending = true
        appleStartDeadline = nil
        appleStartError = nil
        isBuffering = true
        Task { [weak self] in
            guard let self else { return }
            let readiness = await self.appleMusic.prepareForPlayback()
            guard token == self.appleStartToken, self.isUsingAppleMusic, self.mode == .tracks else { return }
            guard readiness == .ready else {
                self.failAppleMusicStart(message: readiness.message)
                return
            }
            guard let built = self.buildAppleRun() else {
                self.appleStartPending = false
                self.isBuffering = false
                return
            }
            self.pushRunToSystem(built.run, end: built.end, time: self.currentTime, play: self.wantsPlayback, token: token)
        }
    }

    /// Abschnitt der Warteschlange für die Musik-App, ggf. gekürzt auf das Ende des Schlaf-Timers.
    private func buildAppleRun() -> (run: ExternalPlayerRun, end: (index: Int, time: TimeInterval)?)? {
        guard let base = queue.contiguousRun(includeUpcoming: !stopAfterCurrentTrack, where: \.isAppleMusic)?
            .trimmedForUniqueStart() else { return nil }
        if let end = sleepTimerEnd {
            let seconds = end.timeIntervalSinceNow
            if seconds > 0, let point = base.endPoint(after: seconds, currentTime: currentTime) {
                return (base.truncated(after: point.index), point)
            }
        }
        return (base, nil)
    }

    /// Wiederholen in der Musik-App: „Alle“ nur, wenn der Abschnitt die ganze Warteschlange umfasst.
    private func appleRepeatMode(for run: ExternalPlayerRun) -> RepeatMode {
        if stopAfterCurrentTrack || sleepTimerEnd != nil { return .off }
        switch queue.repeatMode {
        case .off: return .off
        case .one: return .one
        case .all: return queue.runCoversWholeQueue(run) ? .all : .off
        }
    }

    /// Position der Musik-App im Abschnitt (`nil`, wenn sie gerade etwas anderes spielt).
    private func systemPlayingIndex(in run: ExternalPlayerRun, snapshot: SystemMusicPlayerBridge.Snapshot? = nil) -> Int? {
        let snapshot = snapshot ?? systemPlayer.snapshot()
        guard let storeID = snapshot.storeID else { return nil }
        return run.indexOfPlaying(sourceID: storeID, reportedIndex: snapshot.index, expectedIndex: run.currentIndex)
    }

    /// Übergibt den Abschnitt an die Musik-App. Hat sie ihn schon, genügt Weiter/Zurück bzw. Fortsetzen.
    private func pushRunToSystem(
        _ run: ExternalPlayerRun,
        end: (index: Int, time: TimeInterval)?,
        time: TimeInterval,
        play: Bool,
        token: Int,
        force: Bool = false
    ) {
        let snapshot = systemPlayer.snapshot()
        if !force, end == nil, let current = appleRun, current.hasSameEntries(as: run),
           let playing = systemPlayingIndex(in: current, snapshot: snapshot) {
            let target = run.currentIndex
            var handled = true
            if target == playing {
                if abs(snapshot.time - time) > 2 {
                    systemPlayer.seek(to: time)
                }
            } else if target == playing + 1 {
                systemPlayer.skipToNext()
            } else if target == playing - 1 {
                systemPlayer.skipToPrevious()
            } else {
                handled = false
            }
            if handled {
                appleRun = run
                systemPlayer.setRepeatMode(appleRepeatMode(for: run))
                if play {
                    systemPlayer.play()
                }
                appleStartPending = target != playing
                appleStartDeadline = Date().addingTimeInterval(15)
                if !appleStartPending {
                    isBuffering = false
                }
                startApplePolling()
                return
            }
        }

        appleRun = run
        appleStartPending = true
        appleStartDeadline = Date().addingTimeInterval(15)
        appleNearEndOfRun = false
        appleMissingSince = nil
        appleLastTime = time
        systemPlayer.setQueue(
            storeIDs: run.entries.map(\.track.sourceID),
            startAt: run.currentIndex,
            startTime: time,
            endTime: end,
            repeatMode: appleRepeatMode(for: run)
        )
        systemPlayer.prepare { [weak self] error in
            guard let self, token == self.appleStartToken else { return }
            if let error {
                if SystemMusicPlayerBridge.isCancellation(error) { return }
                self.appleStartError = error
                if SystemMusicPlayerBridge.isPermanent(error) {
                    self.failAppleMusicStart(message: SystemMusicPlayerBridge.message(for: error))
                    return
                }
            }
            if self.wantsPlayback {
                self.systemPlayer.play()
            }
        }
        startApplePolling()
    }

    private func resumeAppleMusic() {
        guard let entry = queue.current, entry.track.isAppleMusic else { return }
        wantsPlayback = true
        isPlaying = true
        pausedAt = nil
        if appleStartPending { return }
        if let run = appleRun, systemPlayingIndex(in: run) == run.currentIndex {
            systemPlayer.play()
            startApplePolling()
            return
        }
        startAppleMusicPlayback()
    }

    private func pauseAppleMusic() {
        if appleStartPending {
            // Laufenden Start abbrechen: die Musik-App soll nicht mehr loslegen.
            appleStartToken &+= 1
            appleStartPending = false
        }
        if let run = appleRun, systemPlayingIndex(in: run) != nil {
            systemPlayer.pause()
        }
        isPlaying = false
        isBuffering = false
        wantsPlayback = false
        pausedAt = Date()
        saveNow()
    }

    private func seekAppleMusic(to time: TimeInterval) {
        let upperBound = duration > 0 ? max(duration - 0.5, 0) : time
        let target = min(max(0, time), upperBound)
        currentTime = target
        appleLastTime = target
        if let run = appleRun, !appleStartPending, systemPlayingIndex(in: run) == run.currentIndex {
            systemPlayer.seek(to: target)
        }
        // Sonst gilt die Position beim nächsten Start (Startzeit in der Warteschlange der Musik-App).
    }

    /// Zurück zum eigenen Player (anderer Titel, Radio oder Stopp).
    private func leaveAppleMusic(pauseSystemPlayer: Bool) {
        guard isUsingAppleMusic else { return }
        appleStartToken &+= 1
        appleStartPending = false
        if pauseSystemPlayer, let run = appleRun {
            let snapshot = systemPlayer.snapshot()
            if snapshot.isPlaying, systemPlayingIndex(in: run, snapshot: snapshot) != nil {
                systemPlayer.pause()
            }
        }
        appleRun = nil
        appleNearEndOfRun = false
        appleMissingSince = nil
        stopApplePolling()
        systemPlayer.stopObserving()
        isUsingAppleMusic = false
    }

    private func failAppleMusicStart(message: String) {
        appleStartToken &+= 1
        appleStartPending = false
        appleStartDeadline = nil
        appleRun = nil
        stopApplePolling()
        isPlaying = false
        isBuffering = false
        wantsPlayback = false
        toasts.showError(message)
    }

    /// Die Musik-App spielt nicht mehr unseren Abschnitt (dort etwas anderes gewählt): Anzeige pausiert.
    private func detachFromSystemPlayer() {
        appleStartToken &+= 1
        appleStartPending = false
        appleRun = nil
        appleNearEndOfRun = false
        appleMissingSince = nil
        stopApplePolling()
        isPlaying = false
        isBuffering = false
        wantsPlayback = false
        scheduleSave()
    }

    /// Gleicht Titel, Position und Status mit der Musik-App ab (Benachrichtigungen und alle 0,5 s).
    private func syncFromSystemPlayer() {
        guard isUsingAppleMusic, mode == .tracks, let run = appleRun else { return }
        let snapshot = systemPlayer.snapshot()
        let playing = systemPlayingIndex(in: run, snapshot: snapshot)

        if appleStartPending {
            if let playing, playing == run.currentIndex, snapshot.isPlaying || !wantsPlayback {
                appleStartPending = false
                appleStartDeadline = nil
                isBuffering = false
            } else {
                if let deadline = appleStartDeadline, Date() > deadline {
                    failAppleMusicStart(message: SystemMusicPlayerBridge.message(for: appleStartError))
                }
                return
            }
        }

        guard let playing else {
            handleSystemPlayerLeftRun()
            return
        }
        appleMissingSince = nil

        // Nach dem letzten Titel springt die Musik-App an den Anfang zurück und hält an.
        let lastIndex = run.entries.count - 1
        if appleNearEndOfRun, !snapshot.isPlaying, playing != lastIndex || snapshot.time < 1 {
            appleRunDidFinish()
            return
        }

        if playing != run.currentIndex {
            // Die Musik-App hat weitergeschaltet (Titelende, Sperrbildschirm, Kopfhörer, Hintergrund).
            let entry = run.entries[playing]
            guard queue.moveCurrent(toEntryID: entry.id) else {
                detachFromSystemPlayer()
                return
            }
            var moved = run
            moved.currentIndex = playing
            appleRun = moved
            appleTrackDidChange(to: entry)
        }

        let time = snapshot.time
        if time + 5 < appleLastTime {
            // Titel beginnt von vorn (Wiederholen oder Zurückspulen): erneut als gehört zählen.
            hasRecordedPlay = false
        }
        appleLastTime = time
        currentTime = time
        if snapshot.duration > 0 {
            duration = snapshot.duration
        }
        let systemIsPlaying = snapshot.isPlaying
        if isPlaying != systemIsPlaying {
            isPlaying = systemIsPlaying
        }
        if systemIsPlaying {
            wantsPlayback = true
            pausedAt = nil
        } else if snapshot.state == .paused {
            wantsPlayback = false
        }
        isBuffering = false
        appleNearEndOfRun = playing == lastIndex && queue.repeatMode != .one && duration > 0 && duration - time < 3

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

    private func handleSystemPlayerLeftRun() {
        if appleNearEndOfRun {
            // Letzter Titel zu Ende; ggf. spielt die Autoplay-Funktion der Musik-App weiter.
            appleRunDidFinish()
            return
        }
        let now = Date()
        guard let since = appleMissingSince else {
            appleMissingSince = now
            return
        }
        guard now.timeIntervalSince(since) > 2.5 else { return }
        detachFromSystemPlayer()
    }

    private func appleTrackDidChange(to entry: QueueEntry) {
        currentTrack = entry.track
        duration = entry.track.duration ?? 0
        currentTime = 0
        appleLastTime = 0
        hasRecordedPlay = false
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))
        ensureUpcomingTracks()
        scheduleSave()
    }

    /// Der Abschnitt ist zu Ende: in der eigenen Warteschlange weiter (z. B. mit freien Titeln) oder anhalten.
    private func appleRunDidFinish() {
        appleNearEndOfRun = false
        appleRun = nil
        stopApplePolling()
        if stopAfterCurrentTrack || sleepTimerEnd.map({ $0.timeIntervalSinceNow < 5 }) == true {
            stopAfterCurrentTrack = false
            sleepTask?.cancel()
            sleepTimerEnd = nil
            isPlaying = false
            wantsPlayback = false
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

    /// Nach Änderungen an der Warteschlange: der Musik-App nur das Nötige mitteilen.
    private func syncAppleMusicQueue() {
        guard isUsingAppleMusic, mode == .tracks, let current = appleRun, !appleStartPending else { return }
        guard let built = buildAppleRun() else { return }
        let run = built.run
        if built.end == nil, run.currentIndex == current.currentIndex {
            let oldIDs = current.entries.map(\.id)
            let newIDs = run.entries.map(\.id)
            if newIDs == oldIDs {
                appleRun = run
                systemPlayer.setRepeatMode(appleRepeatMode(for: run))
                return
            }
            if newIDs.count > oldIDs.count {
                let head = current.currentIndex + 1
                let inserted = newIDs.count - oldIDs.count
                if Array(newIDs.prefix(oldIDs.count)) == oldIDs {
                    // Hinten angehängt („Zuletzt spielen“, weitere Sender-Titel).
                    systemPlayer.append(storeIDs: run.entries[oldIDs.count...].map(\.track.sourceID))
                    appleRun = run
                    systemPlayer.setRepeatMode(appleRepeatMode(for: run))
                    return
                }
                if Array(newIDs.prefix(head)) == Array(oldIDs.prefix(head)),
                   Array(newIDs[(head + inserted)...]) == Array(oldIDs[head...]) {
                    // Direkt nach dem laufenden Titel eingefügt („Als Nächstes“).
                    systemPlayer.insertAfterCurrent(storeIDs: run.entries[head..<(head + inserted)].map(\.track.sourceID))
                    appleRun = run
                    systemPlayer.setRepeatMode(appleRepeatMode(for: run))
                    return
                }
            }
        }
        // Sonst den neuen Abschnitt übergeben (kurze Unterbrechung möglich).
        appleStartToken &+= 1
        pushRunToSystem(run, end: built.end, time: currentTime, play: wantsPlayback, token: appleStartToken, force: true)
    }

    /// Schlaf-Timer gesetzt oder geändert: Ende in die Warteschlange der Musik-App schreiben.
    private func refreshAppleMusicQueueForSleepTimer() {
        guard isUsingAppleMusic, mode == .tracks, appleRun != nil, !appleStartPending,
              let built = buildAppleRun() else { return }
        appleStartToken &+= 1
        pushRunToSystem(built.run, end: built.end, time: currentTime, play: wantsPlayback, token: appleStartToken, force: true)
    }

    /// Spielt die Musik-App noch unseren Abschnitt (z. B. nachdem die App beendet war)? Dann wieder verbinden.
    private func attachToSystemPlayerIfPlaying() {
        guard isUsingAppleMusic, mode == .tracks, appleRun == nil, appleMusic.isAuthorized,
              let built = buildAppleRun() else { return }
        let snapshot = systemPlayer.snapshot()
        guard snapshot.isPlaying, let storeID = snapshot.storeID,
              let index = built.run.indexOfPlaying(sourceID: storeID, reportedIndex: nil, expectedIndex: built.run.currentIndex)
        else { return }
        let entry = built.run.entries[index]
        if index != built.run.currentIndex {
            guard queue.moveCurrent(toEntryID: entry.id) else { return }
        }
        var run = built.run
        run.currentIndex = index
        appleRun = run
        systemPlayer.startObserving()
        if currentTrack?.id != entry.track.id || index != built.run.currentIndex {
            appleTrackDidChange(to: entry)
        }
        appleStartPending = false
        currentTime = snapshot.time
        appleLastTime = snapshot.time
        if snapshot.duration > 0 {
            duration = snapshot.duration
        }
        // Bereits gehörte Zeit nicht doppelt zählen.
        hasRecordedPlay = snapshot.time > 30
        isPlaying = true
        wantsPlayback = true
        pausedAt = nil
        startApplePolling()
    }

    private func applicationDidBecomeActive() {
        appleMusic.refreshAccess()
        guard isUsingAppleMusic, mode == .tracks else { return }
        if appleRun != nil {
            syncFromSystemPlayer()
            startApplePolling()
        } else {
            attachToSystemPlayerIfPlaying()
        }
    }

    private func startApplePolling() {
        guard applePollTask == nil else { return }
        applePollID &+= 1
        let id = applePollID
        applePollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.isUsingAppleMusic, self.appleRun != nil else {
                    if self.applePollID == id {
                        self.applePollTask = nil
                    }
                    return
                }
                if UIApplication.shared.applicationState != .background {
                    self.syncFromSystemPlayer()
                }
            }
        }
    }

    private func stopApplePolling() {
        applePollTask?.cancel()
        applePollTask = nil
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
        isUsingAppleMusic = entry.track.isAppleMusic
        nowPlaying.updateModes(repeatMode: queue.repeatMode, shuffled: queue.isShuffled)
        // Der Titel wird erst beim Abspielen geladen (spart Daten beim App-Start).
        updateNowPlayingContent()
        loadArtwork(url: entry.track.artwork?.url(forPointSize: 400))
        // Spielt die Musik-App unseren Apple-Music-Abschnitt noch (App war beendet)? Dann anschließen.
        attachToSystemPlayerIfPlaying()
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
