import SwiftUI
import KlangCore

/// Einstellungen: Quellen, Wiedergabe, Darstellung, Radio, Downloads, Speicher, Datenschutz und Infos.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(ToastCenter.self) private var toasts
    @Environment(AppRouter.self) private var router
    @Environment(PlaybackController.self) private var player
    @Environment(AudioRouteMonitor.self) private var route
    @Environment(AppleMusicService.self) private var appleMusic
    @Environment(\.dismiss) private var dismiss

    @State private var downloadSize: Int64 = 0
    @State private var cacheSize: Int64 = 0
    @State private var confirmsRemoveDownloads = false
    @State private var confirmsClearHistory = false

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                sourcesSection
                appleMusicSection

                Section {
                    Toggle(isOn: $settings.autoplay) {
                        Label("Autoplay", systemImage: "infinity")
                    }
                    Toggle(isOn: $settings.animatedBackground) {
                        Label("Animierter Player-Hintergrund", systemImage: "sparkles")
                    }
                } header: {
                    Text("Wiedergabe")
                } footer: {
                    Text("Autoplay spielt nach dem Ende der Warteschlange ähnliche Musik weiter. Der animierte Hintergrund lässt sich zum Energiesparen abschalten.")
                }

                transitionSection
                audioQualitySection
                outputSection
                transferSection

                Section("Darstellung") {
                    Picker(selection: $settings.appearance) {
                        ForEach(AppSettings.Appearance.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance)
                        }
                    } label: {
                        Label("Erscheinungsbild", systemImage: "circle.lefthalf.filled")
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Akzentfarbe", systemImage: "paintpalette")
                        AccentPicker(selection: $settings.accent)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Picker(selection: $settings.radioCountryCode) {
                        ForEach(AppSettings.radioCountries, id: \.code) { country in
                            Text(country.name).tag(country.code)
                        }
                    } label: {
                        Label("Land für Radio", systemImage: "globe.europe.africa")
                    }
                } header: {
                    Text("Radio")
                } footer: {
                    Text("Bestimmt die Sender unter „Radio in deiner Nähe“.")
                }

                Section {
                    Toggle(isOn: $settings.downloadOverCellular) {
                        Label("Über Mobilfunk laden", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    LabeledContent {
                        Text(KlangFormat.fileSize(downloadSize))
                    } label: {
                        Label("Geladene Musik", systemImage: "arrow.down.circle")
                    }
                    Button(role: .destructive) {
                        confirmsRemoveDownloads = true
                    } label: {
                        Label("Alle Downloads entfernen", systemImage: "trash")
                    }
                    .disabled(library.downloadedFiles.isEmpty && downloads.activeCount == 0)
                } header: {
                    Text("Downloads")
                } footer: {
                    Text("Geladen werden nur Titel, deren Lizenz die Offline-Nutzung erlaubt (z. B. Creative Commons oder vom Künstler freigegeben).")
                }

                Section {
                    LabeledContent {
                        Text(KlangFormat.fileSize(cacheSize))
                    } label: {
                        Label("Zwischenspeicher für Cover", systemImage: "photo.stack")
                    }
                    Button {
                        ImagePipeline.shared.clearMemoryCache()
                        ImagePipeline.shared.clearDiskCache()
                        Task {
                            await MusicCatalog.shared.clearCaches()
                            await TransitionProfileStore.shared.clearCache()
                            await refreshSizes()
                        }
                        toasts.show("Zwischenspeicher geleert", symbol: "checkmark")
                    } label: {
                        Label("Zwischenspeicher leeren", systemImage: "arrow.counterclockwise")
                    }
                } header: {
                    Text("Speicher")
                }

                Section {
                    Toggle(isOn: $settings.recordHistory) {
                        Label("Wiedergabeverlauf speichern", systemImage: "clock.arrow.circlepath")
                    }
                    Button(role: .destructive) {
                        confirmsClearHistory = true
                    } label: {
                        Label("Wiedergabeverlauf löschen", systemImage: "trash")
                    }
                    Button(role: .destructive) {
                        library.clearSearchHistory()
                        toasts.show("Suchverlauf gelöscht", symbol: "checkmark")
                    } label: {
                        Label("Suchverlauf löschen", systemImage: "magnifyingglass")
                    }
                    NavigationLink {
                        PrivacyInfoView()
                    } label: {
                        Label("Datenschutz bei Music", systemImage: "hand.raised")
                    }
                } header: {
                    Text("Datenschutz")
                } footer: {
                    Text("Verlauf, Mediathek und Einstellungen werden ausschließlich auf diesem iPhone gespeichert. Ohne Verlauf gibt es keine persönlichen Empfehlungen.")
                }

                Section("Über Music") {
                    HStack(spacing: 14) {
                        KlangLogo()
                            .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Music")
                                .font(.headline)
                            Text("Version \(appVersion)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    NavigationLink {
                        SourcesInfoView()
                    } label: {
                        Label("Musikquellen & Lizenzen", systemImage: "music.note.house")
                    }
                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            router.present(.welcome)
                        }
                    } label: {
                        Label("Einführung erneut anzeigen", systemImage: "sparkles")
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .task {
                await refreshSizes()
            }
            .task {
                appleMusic.refreshAccess()
                if appleMusic.isAuthorized && appleMusic.canPlayCatalog == nil {
                    await appleMusic.checkCapabilities()
                }
            }
            .confirmationDialog("Alle Downloads entfernen?", isPresented: $confirmsRemoveDownloads, titleVisibility: .visible) {
                Button("Downloads entfernen", role: .destructive) {
                    downloads.cancelAll()
                    library.removeAllDownloads()
                    toasts.show("Alle Downloads entfernt", symbol: "trash")
                    Task { await refreshSizes() }
                }
            } message: {
                Text("Die Titel bleiben in deiner Mediathek.")
            }
            .confirmationDialog("Wiedergabeverlauf löschen?", isPresented: $confirmsClearHistory, titleVisibility: .visible) {
                Button("Verlauf löschen", role: .destructive) {
                    library.clearHistory()
                    toasts.show("Verlauf gelöscht", symbol: "checkmark")
                }
            } message: {
                Text("Auch „Zuletzt gespielt“ und die darauf basierenden Mixe werden zurückgesetzt.")
            }
        }
    }

    // MARK: Übergänge

    private var transitionSection: some View {
        @Bindable var settings = settings
        return Section {
            Picker(selection: $settings.transitionMode) {
                ForEach(TransitionMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            } label: {
                Label("Übergänge", systemImage: "arrow.triangle.merge")
            }
            if settings.transitionMode == .crossfade {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Dauer")
                        Spacer()
                        Text("\(Int(settings.crossfadeDuration.rounded())) Sek.")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.crossfadeDuration, in: TransitionPlanner.crossfadeRange, step: 1) {
                        Text("Dauer der Überblendung")
                    } minimumValueLabel: {
                        Text("1").font(.caption).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("12").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityValue("\(Int(settings.crossfadeDuration.rounded())) Sekunden")
                }
            }
        } header: {
            Text("Übergänge")
        } footer: {
            Text(transitionFooter)
        }
        .onChange(of: settings.transitionMode) { _, _ in player.transitionSettingsChanged() }
        .onChange(of: settings.crossfadeDuration) { _, _ in player.transitionSettingsChanged() }
    }

    private var transitionFooter: String {
        switch settings.transitionMode {
        case .off:
            return "Titel folgen lückenlos aufeinander – ideal für Alben, Live-Aufnahmen und Hörspiele."
        case .crossfade:
            return "Jeder Titel blendet gleichmäßig in den nächsten über; Stille am Ende und am Anfang wird entfernt. Aufeinanderfolgende Titel eines Albums bleiben lückenlos."
        case .automix:
            return "AutoMix hört sich Ende und Anfang der Titel an: Der nächste Titel startet im Ausklang, Stille wird entfernt, die Lautstärke angeglichen und bei passendem Tempo liegen die Beats übereinander. Alben bleiben lückenlos, über AirPlay wird nicht überblendet. Für Streams lädt Music dazu kurze Ausschnitte (rund 1 MB pro Titel, im Datensparmodus keine)."
        }
    }

    // MARK: Audioqualität

    private var audioQualitySection: some View {
        @Bindable var settings = settings
        return Section {
            Toggle(isOn: $settings.losslessStreaming) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lossless-Audio")
                        Text("FLAC in CD-Qualität, wo verfügbar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "waveform")
                }
            }
            Toggle(isOn: $settings.losslessOnCellular) {
                Label("Lossless über Mobilfunk", systemImage: "antenna.radiowaves.left.and.right")
            }
            .disabled(!settings.losslessStreaming)
            Toggle(isOn: $settings.losslessDownloads) {
                Label("Downloads in Lossless", systemImage: "arrow.down.circle")
            }
            if player.isLosslessPausedForSession {
                Label("Wegen langsamer Verbindung vorübergehend pausiert", systemImage: "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Audioqualität")
        } footer: {
            Text("Lossless spielt FLAC-Dateien in CD-Qualität (16 Bit/44,1 kHz), wenn die Quelle sie anbietet – bei Jamendo und vielen Aufnahmen im Internet Archive. Ein Titel von vier Minuten braucht dafür etwa 25–35 MB statt 4–8 MB. Bei zu langsamer Verbindung wechselt Music automatisch auf Standardqualität. Über Bluetooth wird immer verlustbehaftet übertragen.")
        }
        .onChange(of: settings.losslessStreaming) { _, _ in player.resetLosslessState() }
        .onChange(of: settings.losslessOnCellular) { _, _ in player.resetLosslessState() }
    }

    // MARK: Ausgabe & Bluetooth

    private var outputSection: some View {
        @Bindable var settings = settings
        let device = route.current
        return Section {
            HStack(spacing: 12) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.displayName)
                        Text(device.isExternal ? "\(device.typeDescription) · \(device.losslessSupport.settingsText)" : "Lautsprecher des iPhones")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: device.symbolName)
                }
                Spacer()
                AirPlayButton(tint: .tintColor, activeTint: .tintColor)
                    .frame(width: 36, height: 36)
                    .accessibilityLabel("Ausgabegerät wählen")
            }
            Toggle(isOn: $settings.resumeOnReconnect) {
                Label("Beim Verbinden fortsetzen", systemImage: "play.circle")
            }
            Toggle(isOn: $settings.announceOutputChanges) {
                Label("Verbundene Geräte anzeigen", systemImage: "bell.badge")
            }
        } header: {
            Text("Ausgabe & Bluetooth")
        } footer: {
            Text("Bluetooth-Geräte koppelst du einmalig in den iOS-Einstellungen unter „Bluetooth“. Wird ein Kopfhörer getrennt, pausiert Music; auf Wunsch geht es weiter, wenn er innerhalb von 10 Minuten wieder verbunden wird.")
        }
        .onAppear { route.refresh() }
    }

    // MARK: Mediathek übertragen

    private var transferSection: some View {
        Section {
            Button {
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    router.present(.libraryTransfer)
                }
            } label: {
                Label("Mediathek übertragen", systemImage: "arrow.triangle.2.circlepath")
            }
        } header: {
            Text("Mediathek")
        } footer: {
            Text("Übernimm Playlists und Lieblingssongs aus Spotify, YouTube Music, SoundCloud oder aus Dateien. Gefunden werden Titel, die in den freien Quellen verfügbar sind.")
        }
    }

    // MARK: Quellen

    private var sourcesSection: some View {
        Section {
            ForEach(MusicSource.allCases.filter { $0 != .local }) { source in
                Toggle(isOn: Binding(
                    get: { settings.isEnabled(source) },
                    set: { settings.setSource(source, enabled: $0) }
                )) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.displayName)
                            if source == .jamendo && !settings.hasJamendoKey {
                                Text("Über Openverse – volle Suche mit Client-ID")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if source == .appleMusic {
                                Text("Abspielen mit deinem eigenen Apple-Music-Abo")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: source.symbolName)
                    }
                }
                .disabled(isLastEnabledCatalogSource(source))
            }
            NavigationLink {
                JamendoSetupView()
            } label: {
                LabeledContent {
                    Text(settings.hasJamendoKey ? "Eingerichtet" : "Nicht eingerichtet")
                } label: {
                    Label("Jamendo-Zugang", systemImage: "key")
                }
            }
        } header: {
            Text("Musikquellen")
        } footer: {
            Text("Music nutzt nur legale Quellen: frei zugängliche Musik sowie Apple Music über dein eigenes Abo. Deaktivierte Quellen erscheinen weder in der Suche noch in Empfehlungen.")
        }
    }

    // MARK: Apple Music

    private var appleMusicSection: some View {
        Section {
            LabeledContent {
                if appleMusic.isChecking {
                    ProgressView()
                } else {
                    Text(appleMusic.statusText)
                }
            } label: {
                Label("Status", systemImage: "music.note")
            }
            if let storefront = appleMusic.storefront, appleMusic.isAuthorized {
                LabeledContent {
                    Text(Locale.current.localizedString(forRegionCode: storefront.uppercased()) ?? storefront.uppercased())
                } label: {
                    Label("Land des Kontos", systemImage: "globe")
                }
            }
            switch appleMusic.access {
            case .notDetermined:
                Button {
                    Task { await appleMusic.connect() }
                } label: {
                    Label("Mit Apple Music verbinden", systemImage: "link")
                }
            case .denied:
                Button {
                    appleMusic.openSettings()
                } label: {
                    Label("Zugriff in den Einstellungen erlauben", systemImage: "gearshape")
                }
            case .restricted:
                EmptyView()
            case .authorized:
                Button {
                    Task { await appleMusic.checkCapabilities() }
                } label: {
                    Label("Abo-Status prüfen", systemImage: "arrow.clockwise")
                }
                .disabled(appleMusic.isChecking)
            }
            Button {
                appleMusic.openMusicApp()
            } label: {
                Label("Musik-App von Apple öffnen", systemImage: "arrow.up.forward.app")
            }
        } header: {
            Text("Apple Music")
        } footer: {
            Text(appleMusicFooter)
        }
    }

    private var appleMusicFooter: String {
        switch appleMusic.access {
        case .denied:
            return "Erlaube unter Einstellungen › Music den Zugriff auf „Medien & Apple Music“, damit Titel aus Apple Music abgespielt werden können."
        case .restricted:
            return "Apple Music ist auf diesem iPhone über die Bildschirmzeit eingeschränkt."
        default:
            return "Titel aus dem Apple-Music-Katalog spielt die Musik-App von Apple mit deinem eigenen Abo ab – auch im Hintergrund und auf dem Sperrbildschirm. Ohne Abo sind keine ganzen Titel möglich. Music sieht weder dein Passwort noch deine Zahlungsdaten."
        }
    }

    /// Mindestens eine Katalogquelle bleibt aktiv.
    private func isLastEnabledCatalogSource(_ source: MusicSource) -> Bool {
        guard MusicSource.catalogSources.contains(source), settings.isEnabled(source) else { return false }
        return MusicSource.catalogSources.filter { settings.isEnabled($0) }.count == 1
    }

    private func refreshSizes() async {
        let downloadsDirectory = FileLocations.downloads
        let result = await Task.detached(priority: .utility) { () -> (Int64, Int64) in
            (FileLocations.directorySize(downloadsDirectory), ImagePipeline.shared.diskUsage)
        }.value
        downloadSize = result.0
        cacheSize = result.1
    }
}

/// Auswahl der Akzentfarbe.
private struct AccentPicker: View {
    @Binding var selection: AppSettings.AccentChoice

    var body: some View {
        HStack(spacing: 12) {
            ForEach(AppSettings.AccentChoice.allCases) { choice in
                Button {
                    withAnimation(.snappy) {
                        selection = choice
                    }
                } label: {
                    Circle()
                        .fill(choice.color)
                        .frame(width: 30, height: 30)
                        .overlay {
                            if selection == choice {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(.white)
                            }
                        }
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(selection == choice ? 0.35 : 0), lineWidth: 2)
                                .padding(-4)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.displayName)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }
        .padding(.leading, 4)
    }
}

// MARK: - Jamendo

/// Hinterlegen der kostenlosen Jamendo-Client-ID (wird nur in der Keychain gespeichert).
struct JamendoSetupView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ToastCenter.self) private var toasts

    @State private var clientID = ""
    @State private var isChecking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Jamendo", systemImage: "music.note.house")
                        .font(.headline)
                    Text("Jamendo bietet über 600.000 Titel unabhängiger Künstler:innen unter Creative-Commons-Lizenzen. Ohne Zugang findet Music Jamendo-Musik über Openverse; mit einer eigenen, kostenlosen Client-ID stehen Alben, Künstlerseiten, Playlists und Songtexte zur Verfügung.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if settings.hasJamendoKey {
                Section {
                    Label("Client-ID ist sicher in der Keychain gespeichert.", systemImage: "checkmark.shield")
                        .foregroundStyle(.green)
                    Button(role: .destructive) {
                        settings.setJamendoClientID(nil)
                        toasts.show("Jamendo-Zugang entfernt", symbol: "key")
                    } label: {
                        Label("Client-ID entfernen", systemImage: "trash")
                    }
                }
            } else {
                Section {
                    SecureField("Client-ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .submitLabel(.done)
                        .onSubmit { Task { await verifyAndSave() } }
                    Button {
                        Task { await verifyAndSave() }
                    } label: {
                        HStack {
                            Text("Prüfen und sichern")
                            if isChecking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty || isChecking)
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Client-ID")
                } footer: {
                    Text("Die ID wird nur in der Keychain dieses iPhones gespeichert und ausschließlich an api.jamendo.com gesendet.")
                }
            }

            Section("So erhältst du eine Client-ID") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Kostenloses Konto im Jamendo-Developer-Portal anlegen.")
                    Text("2. Eine neue Anwendung registrieren (z. B. „Music privat“).")
                    Text("3. Die angezeigte Client-ID hier einfügen.")
                }
                .font(.subheadline)
                if let portal = JamendoClient.developerPortal {
                    Link(destination: portal) {
                        Label("Developer-Portal öffnen", systemImage: "safari")
                    }
                }
            }
        }
        .navigationTitle("Jamendo-Zugang")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func verifyAndSave() async {
        let candidate = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        isChecking = true
        errorText = nil
        let valid = await MusicCatalog.shared.jamendo.validate(clientID: candidate)
        isChecking = false
        if valid {
            settings.setJamendoClientID(candidate)
            clientID = ""
            toasts.show("Jamendo ist eingerichtet", symbol: "checkmark.seal")
        } else {
            errorText = "Die Client-ID wurde von Jamendo nicht akzeptiert oder es besteht keine Verbindung."
        }
    }
}

// MARK: - Informationen

/// Übersicht der Musikquellen mit Lizenzhinweisen.
struct SourcesInfoView: View {
    var body: some View {
        List {
            Section {
                Text("Music spielt Musik, die von den Rechteinhaber:innen frei zum Streamen angeboten wird, und – mit deinem eigenen Abo – Titel aus Apple Music über die Musik-App von Apple. Es werden keine kostenpflichtigen Dienste umgangen und keine geschützten Inhalte geladen. Downloads sind nur möglich, wenn die Lizenz es erlaubt.")
                    .font(.subheadline)
            }
            ForEach(MusicSource.allCases) { source in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(source.displayName, systemImage: source.symbolName)
                            .font(.headline)
                        Text(source.licenseSummary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    if let url = source.websiteURL {
                        Link(destination: url) {
                            Label(url.host() ?? url.absoluteString, systemImage: "safari")
                        }
                    }
                }
            }
            Section("Songtexte") {
                Text("Songtexte stammen nur aus lizenzierten bzw. eigenen Quellen: von Jamendo bereitgestellte Texte, in Musikdateien eingebettete Texte sowie von dir importierte .lrc-/.txt-Dateien. Für Titel aus Apple Music zeigt die Musik-App von Apple die Songtexte.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Quellen & Lizenzen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Datenschutzinformationen.
struct PrivacyInfoView: View {
    var body: some View {
        List {
            Section {
                privacyRow("Kein Konto, kein Tracking", "Music benötigt keine Anmeldung, enthält keine Werbung und keine Analyse- oder Tracking-Dienste.", symbol: "person.crop.circle.badge.xmark")
                privacyRow("Alles bleibt auf dem Gerät", "Mediathek, Playlists, Verlauf, Suchverlauf und Einstellungen liegen nur in der App auf diesem iPhone.", symbol: "iphone")
                privacyRow("Direkte Anfragen", "Suchen und Wiedergabe gehen direkt an die jeweilige Musikquelle (iTunes-Suche von Apple, Audius, Jamendo, Internet Archive, Openverse, Radio Browser bzw. den Radiosender). Dabei sind deine IP-Adresse und der Suchbegriff für die Quelle sichtbar.", symbol: "arrow.left.arrow.right")
                privacyRow("Apple Music", "Titel aus Apple Music spielt die Musik-App von Apple mit deinem Konto ab. Music bekommt dabei weder dein Passwort noch deine Zahlungsdaten zu sehen – nur die Erlaubnis „Medien & Apple Music“, die du jederzeit widerrufen kannst.", symbol: "music.note")
                privacyRow("Sichere Schlüssel", "Optionale Zugangsdaten (Jamendo- und Spotify-Client-ID) werden ausschließlich in der iOS-Keychain gespeichert. Das Spotify-Zugriffstoken bleibt nur im Arbeitsspeicher.", symbol: "key")
                privacyRow("Mediathek-Übertragung", "Exportdateien werden nur auf dem iPhone ausgewertet. Zur Suche gehen Titel und Interpret an die freien Musikquellen; Links zu YouTube, SoundCloud und Spotify werden über deren öffentliche oEmbed-Schnittstelle aufgelöst.", symbol: "arrow.triangle.2.circlepath")
                privacyRow("Volle Kontrolle", "Verlauf und Suchverlauf lassen sich jederzeit löschen oder abschalten.", symbol: "slider.horizontal.3")
            }
        }
        .navigationTitle("Datenschutz")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func privacyRow(_ title: String, _ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}
