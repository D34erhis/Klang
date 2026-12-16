# Architektur

Klang besteht aus zwei Teilen:

1. **`Packages/KlangCore`** ist ein Swift-Paket, das nur Foundation nutzt. Es enthält alles, was keine Oberfläche braucht: Modelle, API-Clients, Suche, Warteschlange, Songtexte, Personalisierung und die Mediathek-Übertragung. Es läuft auch unter Linux und macOS und ist dort mit `swift test` geprüft.
2. **`Klang/`** ist die iOS-App (SwiftUI, AVFoundation, SwiftData, MVVM mit `@Observable`).

## Schichten der App

```
┌─────────────────────────────────────────────────────────────┐
│ Features (SwiftUI-Ansichten)                                 │
│  Home · Browse · Radio · Library · Search · NowPlaying ·     │
│  Settings · Transfer                                         │
├─────────────────────────────────────────────────────────────┤
│ Zustand & Dienste (@MainActor @Observable, per Environment)  │
│  AppRouter · AppSettings · LibraryStore · PlaybackController │
│  DownloadManager · LocalMusicImporter · NetworkMonitor ·     │
│  AudioRouteMonitor · LibraryTransferModel · ToastCenter ·    │
│  AppleMusicService                                           │
├─────────────────────────────────────────────────────────────┤
│ Plattform                                                    │
│  AVQueuePlayer · AVAudioSession · MPNowPlayingInfoCenter ·   │
│  MPMusicPlayerController (Musik-App) · SKCloudService ·      │
│  SwiftData · Keychain · URLSession (Hintergrund-Downloads)   │
├─────────────────────────────────────────────────────────────┤
│ KlangCore (actors/structs, async/await)                      │
│  MusicCatalog · Provider-Clients · PlaybackQueue · Search ·  │
│  Lyrics · Personalization · Transfer                         │
└─────────────────────────────────────────────────────────────┘
```

- **Dependency Injection:** `AppServices` erzeugt alle Dienste einmal. `KlangApp` reicht sie per `.environment(_:)` weiter, Ansichten lesen sie mit `@Environment(Typ.self)`.
- **Navigation:** `AppRouter` verwaltet pro Tab einen `NavigationStack`-Pfad (`Route`), die Sheets (`AppSheet`) und den Vollbild-Player. Ein erneutes Antippen eines Tabs springt zu seiner Startseite.
- **Nebenläufigkeit:** UI-Zustand liegt auf dem Main Actor. Netzwerk, Parsing und Abgleich laufen in Actors (`MusicCatalog`, `LibraryTransferEngine`) oder in `Task.detached`, etwa beim Einlesen großer Exportdateien. Die Parallelität ist begrenzt: höchstens drei Suchen gleichzeitig.

## Design: Cover statt Platzhalter

Die Oberfläche folgt dem Aufbau von Apple Music. Bilder kommen immer aus echten Covern, nicht aus generierten Farbverläufen.

- **Cover-Vorschauen** (`CoverPreviewStore`): Mixe, Endlos-Sender, Genres und Stimmungen haben kein eigenes Bild. Klang nimmt dafür die ersten vier unterschiedlichen Cover der enthaltenen Titel (Collage 2 × 2, wie bei Playlists ohne eigenes Bild) und die ersten Namen für die Beschreibung „Mit A, B und C“.
  - Genres, Stimmungen und Hits sind für alle gleich. Ihre Vorschau wird auf dem Gerät gespeichert und nach einem Tag im Hintergrund erneuert.
  - Mixe hängen von der eigenen Mediathek ab. Ihre Vorschau entsteht nach Änderungen neu.
  - Parallele Anfragen für dieselbe Sammlung werden zusammengefasst. Nach einem Fehler wartet Klang eine Minute, bevor es erneut lädt.
- **Anfragen:** Die Vorschauen nutzen dieselben Anfragen wie die Feeds („Angesagte Songs“, „Mehr <Genre>“) und kommen deshalb meist aus dem Cache. Stimmungskacheln laden mit einer einzelnen, kleinen Suche.
- **Farben aus dem Cover** (`ArtworkColorCache`): Die Top-Tipps bekommen einen Kartenfuß in der Farbe ihres Covers. Die Analyse läuft auf einer 120-Pixel-Fassung des Bildes.
- **Collagen:** Zuerst kommt je Künstler:in ein Cover in die Collage, erst danach weitere. So zeigt eine Collage nicht viermal dasselbe Albumbild.
- **Ersatz-Server für Cover** (`ArtworkMirrors` in KlangCore, genutzt von `ImagePipeline`): Audius verteilt jedes Bild auf mehrere Server und nennt sie in der Antwort („mirrors“). Klang merkt sich diese Server zu jedem Bildpfad, auch bei gespeicherten Titeln.
  - Liefert ein Server kein Bild, fragt die Pipeline sofort den nächsten. Antwortet er nicht innerhalb von 2,5 Sekunden, fragt sie parallel den nächsten; das erste gültige Bild gewinnt, die übrigen Anfragen werden abgebrochen. Höchstens vier Server je Bild, jede Anfrage nach 8 Sekunden ohne Daten abgebrochen.
  - Gestörte oder überholte Server kommen fünf Minuten lang zuletzt an die Reihe.
- **Platzhalter:** Solange ein Cover lädt, ist die Fläche grau mit Notensymbol. Künstler:innen ohne Foto zeigen ihre Initialen. Radiosender zeigen ihr Logo vor einer unscharfen Fassung desselben Logos.

## Wiedergabe

`PlaybackController` steuert zwei `AVQueuePlayer` („Decks“) im Wechsel:

- Ohne Übergang wird der nächste Titel im aktiven Deck hinter den aktuellen gehängt, damit der Wechsel lückenlos ist. Mit Überblenden oder AutoMix liegt er stumm und pausiert auf dem freien Deck (siehe *Übergänge*). Die Reihenfolge kommt aus `PlaybackQueue` (KlangCore): „Als Nächstes“, Zufall, Wiederholen, Verlauf.
- **Autoplay** und **Endlos-Sender** laden ähnliche Titel nach, wenn die Warteschlange endet. **Live-Radio** zeigt den aktuellen Titel aus den Stream-Metadaten an.
- `NowPlayingService` versorgt Sperrbildschirm, Kontrollzentrum, Dynamic Island und Kopfhörer-Tasten über `MPNowPlayingInfoCenter` und `MPRemoteCommandCenter`.
- `AudioSessionController` verwaltet die Audio-Session (Kategorie `.playback`), Unterbrechungen wie Anrufe, Routenwechsel und die bevorzugte Abtastrate.
- Warteschlange und Position werden gesichert und nach einem Neustart wiederhergestellt.

### Apple Music über die Musik-App von Apple

Apple-Music-Titel spielt nicht Klang selbst, sondern die Musik-App von Apple mit dem Abo des Nutzers. Klang braucht dafür weder einen Entwickler-Schlüssel (MusicKit-Token) noch eine besondere Berechtigung im Profil und funktioniert so auch mit kostenlosem Signieren über Sideloadly.

- **Katalog** (`AppleMusicCatalogClient` in KlangCore): öffentliche iTunes-Such- und Lookup-API (`itunes.apple.com/search` und `/lookup`).
  - Die Anfragen enthalten das Land des Apple-Music-Kontos (`SKCloudServiceController.requestStorefrontCountryCode`, Standard „de“).
  - Titel mit `isStreamable == false` (nur zum Kauf) werden weggelassen.
  - Die API erlaubt etwa 20 Anfragen pro Minute. `RequestBudget` (Actor) zählt mit: Suchen während des Tippens fallen bei vollem Budget aus, geöffnete Seiten warten bis zu 20 s. Ergebnisse werden zwischengespeichert (Suche 15 min, Diskografien 1 h).
  - Mehrere Alben samt Titeln kommen mit einer Lookup-Anfrage (bis zu 20 IDs).
  - Die Diskografie enthält nur eigene Veröffentlichungen und gemeinsame Alben, bei denen der Name als ganze Wörter vorkommt („Ye“ passt nicht zu „Kanye West“). Doppelte Ausgaben werden zusammengefasst: explizit vor sauber, Standard vor Deluxe.
- **Zugang** (`AppleMusicService`): Erlaubnis „Medien & Apple Music“ (`SKCloudServiceController.requestAuthorization`, Text in `NSAppleMusicUsageDescription`), Abo-Prüfung über `.musicCatalogPlayback` (10 min zwischengespeichert), Land des Kontos.
- **Wiedergabe** (`SystemMusicPlayerBridge`, `PlaybackController`):
  - Klang übergibt `MPMusicPlayerController.systemMusicPlayer` per `MPMusicPlayerStoreQueueDescriptor` den zusammenhängenden Apple-Music-Abschnitt der eigenen Warteschlange (`ExternalPlayerRun`, bis 100 Titel davor und 150 danach). Die Musik-App spielt dann auch weiter, wenn Klang im Hintergrund ruht.
  - Klang folgt der Musik-App über ihre Benachrichtigungen und, solange Klang aktiv ist, alle 0,5 s. Titelwechsel werden per Store-ID und Position erkannt und mit `PlaybackQueue.moveCurrent(toEntryID:)` übernommen. Spielt die Musik-App eine Ersatzfassung mit anderer Store-ID, zählt die gemeldete Position, wenn der Titel passt (Zusätze wie „feat.“ oder „Remastered“ sind erlaubt).
  - Spielt die Musik-App etwas anderes, löst sich Klang und zeigt „pausiert“ an.
  - Vor/Zurück um einen Titel, Spulen, Pause und Wiederholen gehen direkt an die Musik-App. „Als Nächstes“ und „Zuletzt spielen“ werden per `prepend`/`append` ergänzt. Andere Änderungen übergeben den Abschnitt neu.
  - Der Schlaf-Timer setzt eine Endzeit in der Warteschlange der Musik-App, so greift er auch im Hintergrund.
  - Die eigene Audio-Session wird freigegeben, „Jetzt läuft“ von Klang geleert. Sperrbildschirm und Dynamic Island gehören in dieser Zeit der Musik-App. Eigenes Autoplay ist aus, weil das Autoplay der Musik-App übernimmt.
  - Fehler der Musik-App (keine Erlaubnis, kein Abo, nicht verfügbar) erscheinen als verständliche Meldung. Bleibt ein Start 15 s ohne Rückmeldung, bricht Klang ihn mit Hinweis ab.
- **Mediathek:** `AppleMusicLibrarySeeder` legt beim ersten Start einmalig alle Studio- und Gemeinschaftsalben von Kanye West (auch unter „Ye“) samt Titeln in der Mediathek ab. Das kostet drei Anfragen. Gelingt es nicht, etwa ohne Netz, versucht Klang es beim nächsten Start oder sobald wieder Netz da ist.

### Übergänge (Überblenden & AutoMix)

Analyse und Planung sind reines Swift in KlangCore (`Transitions/`) und unter Linux getestet. Die App liefert nur die Samples und führt den Plan aus.

**Analyse** (`TransitionAnalyzer`) – im 10-ms-Raster aus Mono-Samples:

| Merkmal | Verfahren |
|---|---|
| Pegel | Lautheit über 400 ms; „typischer Pegel“ = 80. Perzentil |
| Stille | Kurzzeitpegel über 50 ms; hörbar ab 35 dB unter dem typischen Pegel (zwischen −65 und −45 dBFS) |
| Ein-/Ausblenden | Bereich unter „volle Lautstärke“ (6 dB unter dem typischen Pegel); Ausklang ab 2,5 s gilt als Ausblenden |
| Tempo | Einsatzkurve aus Anstiegen im tiefen Band (150 Hz) und im Gesamtband. Die Hüllkurven sind bei 10 Hz geglättet, damit Schwebungen gehaltener Akkorde nicht als Rhythmus erscheinen. Autokorrelation 60–200 BPM mit leichter Bevorzugung um 120 BPM |
| Schlaglage | Kammfilter über Periode (±3 %) und Phase, danach gewichtete Regression über die echten Einsatzspitzen. Sicherheit = Kontrast der Phase × Periodizität × Gleichmäßigkeit |

Die Zeiten am Songende werden in Sekunden **vor dem Dateiende** gespeichert. Damit stimmen sie auch dann, wenn nur das Ende der Datei geladen wurde.

**Planung** (`TransitionPlanner`):

- *Überblenden:* feste Dauer von 1 bis 12 Sekunden, gleichmäßige Leistung (cos/sin), Stille entfernt.
- *AutoMix:*
  - **Ausblendender Titel:** Der nächste setzt im Ausklang ein. Die Überlappung beträgt 45 % des Ausklangs (2,5–8 s), bei leisem Intro 60 % (3–12 s).
  - **Hartes Ende mit leisem Intro des nächsten:** Das Intro läuft unter dem Schluss (Stil *overlay*).
  - **Hartes Ende ohne leises Intro:** nahtloser Anschluss mit 0,35 s Mikro-Überblendung.
  - **Ohne Analyse:** 4 s Überblendung.
- *Pegelangleich:* Ein lauterer neuer Titel startet um bis zu 6 dB leiser.
- *Tempoangleich:* Liegen beide Raster mit Sicherheit ≥ 0,45 vor und weicht das (gefaltete) Tempo höchstens 6 % ab, wird die Rate des neuen Titels angepasst und sein erster Schlag auf einen Schlag des alten gelegt.
- *Grenzen:* Höchstens 45 s werden abgeschnitten, nie vor der Hälfte eines Titels. Die Überlappung beträgt höchstens die halbe Länge des neuen Titels.
- *Lückenlos:* aufeinanderfolgende Albumtitel und Titel unter 30 s.

**Ausführung in der App:**

1. `preloadNext` legt den nächsten Titel stumm auf das freie Deck (Puffer 12 s).
2. `TransitionProfileStore` liefert die Profile:
   - lokale Dateien direkt über `AVAudioFile`,
   - bei Streams Ausschnitte per HTTP-Range: Anfang ab dem Ende des ID3-Tags, Ende per Suffix-Range nur bei MP3, Einstieg über `MPEGAudioScanner`,
   - zwischengespeichert als JSON in `Caches/Transitions`.

   Der Datensparmodus verhindert Analyse-Downloads (`allowsConstrainedNetworkAccess = false`).
3. Das freie Deck wird auf die Startposition gesetzt (Stille übersprungen) und mit `preroll` vorbereitet.
4. Ab drei Sekunden vor dem Startpunkt prüft eine Schleife im 20-ms-Takt. Am Startpunkt rechnet sie die Zielposition des laufenden Titels über dessen `timebase` in Host-Zeit um und startet das neue Deck mit `setRate(_:time:atHostTime:)`. So treffen die Schläge auch über Bluetooth genau aufeinander.
5. Die Decks tauschen sofort die Rollen; Anzeige, Sperrbildschirm und Verlauf wechseln zum neuen Titel. Eine Schleife im 20-ms-Takt fährt die Lautstärkekurven (`TransitionPlan.gains`). Danach wird das alte Deck geleert, Pegel und Tempo kehren über 6 s zu 1 zurück.
6. Pause, Spulen, Unterbrechungen und Titelwechsel beenden den Übergang sofort. Wird der Startpunkt verpasst, etwa nach dem Spulen, startet das vorbereitete Deck am Titelende direkt. Über AirPlay wird nicht überblendet.

### Lossless

1. `Track.losslessStreamURL` ist die FLAC-Adresse der Quelle. Bei Jamendo ist das der Stream mit `format=flac`, beim Internet Archive die Originaldatei aus den Metadaten. Gesperrte (`private`) Dateien und reine Streaming-Bestände (`stream_only`) werden ausgeschlossen.
2. `PlaybackController.makeItem` nimmt die FLAC-Adresse nur unter diesen Bedingungen:
   - Die Einstellung ist an.
   - Bei teurem Netz (Mobilfunk) ist zusätzlich „Lossless über Mobilfunk“ an.
   - Die Variante ist in dieser Sitzung noch nicht gescheitert.
3. **Rückfall:** Puffert ein FLAC-Stream länger als 9 Sekunden oder schlägt er fehl, lädt Klang denselben Titel an derselben Position in Standardqualität. Passiert das zweimal, pausiert Lossless für die Sitzung.
4. `AudioFormatInspector` liest Codec, Bittiefe und Abtastrate aus der Formatbeschreibung der Audiospur. Daraus entsteht die Anzeige „Lossless“ bzw. „Hi-Res Lossless“. Die Audio-Session bekommt die Abtastrate des Titels als bevorzugte Rate.
5. Downloads in Lossless sind optional. Scheitert ein solcher Download, wird er in Standardqualität wiederholt.

### Ausgabegeräte & Bluetooth

`AudioRouteMonitor` beobachtet `AVAudioSession.routeChangeNotification`:

- Er ordnet das aktive Gerät einer Art zu: iPhone, Kabel, USB, Bluetooth, AirPlay, CarPlay oder HDMI. Daraus ergibt sich, wie verlustfrei die Wiedergabe ist: Bluetooth verlustbehaftet, AirPlay CD-Qualität, Kabel/USB verlustfrei.
- Er wählt ein passendes Symbol (AirPods, Beats, Lautsprecher, Auto, HomePod …) und prüft, ob es vorhanden ist.

Die Geräteauswahl übernimmt das System-Steuerelement `AVRoutePickerView`, unsichtbar über dem eigenen Symbol.

Beim Trennen eines Geräts pausiert Klang. Wird innerhalb von 10 Minuten ein Gerät verbunden und ist „Beim Verbinden fortsetzen“ aktiv, geht die Wiedergabe weiter.

## Mediathek-Übertragung

```
Dateien / ZIP / Ordner / Text / Spotify-Konto
        │  TransferFileParser · ZipArchive · SpotifyLibraryClient (PKCE)
        ▼
TransferParseResult  ──finalized()──▶  Playlists ohne Duplikate + „Meistgehört“
        │  Auswahl in der App
        ▼
LibraryTransferEngine
  1. resolveLinks: oEmbed (YouTube, SoundCloud, Spotify) für reine Links/Video-IDs
  2. match: MusicCatalog.matchCandidates → TransferMatcher (Titel, Interpret, Dauer)
        ▼
TransferReport ──▶ Playlists anlegen/ergänzen, Favoriten, Mediathek, Bericht (JSON)
```

- **Formate:** Spotify-Datenexport (`Playlist*.json`, `YourLibrary.json`, Streaming-Verlauf), Google Takeout (Playlist-CSVs, `music library songs.csv`, `watch-history.json`), CSV von Exportify, TuneMyMusic und Soundiiz, M3U/M3U8, PLS, Textlisten, ZIP-Archive (auch ZIP64). Entpackt wird mit dem Compression-Framework.
- **Abgleich:** Titel werden von Zusätzen wie „Official Video“ oder „Remastered“ bereinigt, Interpreten von „feat.“. Gewertet werden Ähnlichkeit von Titel und Interpret sowie die Dauer. Ein Treffer gilt erst ab einer Gesamtbewertung von 0,78 und einer Titelähnlichkeit von 0,75. Bekannte Ergebnisse werden zwischengespeichert, sodass ein abgebrochener Abgleich dort weitermacht, wo er aufgehört hat.
- **Spotify:** Autorisierung per Code-Flow mit PKCE über `ASWebAuthenticationSession` (ephemer) mit dem Callback-Schema `klang`. Klang fragt nur Lesezugriff an. Playlist-Inhalte kommen über `/v1/playlists/{id}/items` (seit 2026), bei Bedarf über `/tracks`. Das Token bleibt im Arbeitsspeicher.
- **Rechtliches:** Es werden nur Metadaten verarbeitet. Audio wird nie von fremden Diensten geladen.

## Persistenz

| Speicher | Inhalt |
|---|---|
| SwiftData | `LibraryTrack` (Mediathek, Favoriten, Downloads), `UserPlaylist`/`PlaylistEntry`, `SavedItem` (Alben, Künstler, Playlists), `PlayEvent` (Verlauf), `RecentItem`, `SearchHistoryEntry`, `FavoriteStation` |
| UserDefaults | Einstellungen (`AppSettings`), Land des Apple-Music-Kontos, einmalige Übernahmen (`seed.*`) |
| Keychain | Jamendo- und Spotify-Client-ID (`CredentialStore`) |
| Application Support | Downloads, Cover-Cache, Wiedergabezustand, Übertragungsberichte |
| Documents („Musik“) | Importierte Musik, sichtbar in der Dateien-App unter „Music“. Frühere Versionen nutzten „Klang Musik“; der Ordner zieht beim ersten Start um. In der Datenbank stehen nur Dateinamen. |

## Tests

`Packages/KlangCore/Tests` enthält 166 Tests, davon 15 Live-Tests, die nur mit `KLANG_LIVE_TESTS=1` laufen. Sie prüfen:

- das Decoding aller Provider anhand echter API-Antworten, samt Ersatz-Servern für Cover,
- den Apple-Music-Katalog: Abbildung von Alben und Titeln, Diskografie ohne Gastauftritte und Doppelungen, Standardausgaben, Anfrage-Budget, mehrere Alben pro Anfrage, den Abschnitt für die Musik-App (Grenzen, „Als Nächstes“, Schlaf-Timer-Ende, doppelte Titel) und das Nachführen der Warteschlange,
- Warteschlange, Suche/Ranking, LRC und Personalisierung,
- Lossless-Erkennung, Parser, Titelbereinigung und Abgleich,
- den ZIP-Leser und die Spotify-Logik (PKCE-Testvektor aus RFC 7636),
- die Übergänge:
  - Die Analyse wird mit künstlichen Signalen geprüft (Schlagzeug mit und ohne menschliche Ungenauigkeit, Flächenklang, Rauschen, Ein- und Ausblenden, Stille). Tempo und Schlaglage müssen auf wenige Millisekunden stimmen. Bei Klangflächen und Rauschen darf kein Raster erkannt werden.
  - Die Planung wird für alle AutoMix-Fälle sowie für Pegel- und Tempoangleich und die Grenzen geprüft.
  - Der MP3-Rahmenscanner wird mit ID3-Tags und Störbytes geprüft.

Die Live-Tests prüfen außerdem, dass die FLAC-Streams von Jamendo und dem Internet Archive erreichbar sind und dass der Apple-Music-Katalog alle Kanye-West-Alben samt Titeln liefert.
