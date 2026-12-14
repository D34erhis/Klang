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
│  AudioRouteMonitor · LibraryTransferModel · ToastCenter      │
├─────────────────────────────────────────────────────────────┤
│ Plattform                                                    │
│  AVQueuePlayer · AVAudioSession · MPNowPlayingInfoCenter ·   │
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

## Wiedergabe

`PlaybackController` steuert einen `AVQueuePlayer`:

- Der nächste Titel wird vorgeladen, damit Übergänge nahtlos sind. Die Reihenfolge kommt aus `PlaybackQueue` (KlangCore): „Als Nächstes“, Zufall, Wiederholen, Verlauf.
- **Autoplay** und **Endlos-Sender** laden ähnliche Titel nach, wenn die Warteschlange endet. **Live-Radio** zeigt den aktuellen Titel aus den Stream-Metadaten an.
- `NowPlayingService` versorgt Sperrbildschirm, Kontrollzentrum, Dynamic Island und Kopfhörer-Tasten über `MPNowPlayingInfoCenter` und `MPRemoteCommandCenter`.
- `AudioSessionController` verwaltet die Audio-Session (Kategorie `.playback`), Unterbrechungen wie Anrufe, Routenwechsel und die bevorzugte Abtastrate.
- Warteschlange und Position werden gesichert und nach einem Neustart wiederhergestellt.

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
| UserDefaults | Einstellungen (`AppSettings`) |
| Keychain | Jamendo- und Spotify-Client-ID (`CredentialStore`) |
| Application Support | Downloads, Cover-Cache, Wiedergabezustand, Übertragungsberichte |
| Documents („Klang Musik“) | Importierte Musik (sichtbar in der Dateien-App) |

## Tests

`Packages/KlangCore/Tests` enthält 109 Tests, davon 13 Live-Tests, die nur mit `KLANG_LIVE_TESTS=1` laufen. Sie prüfen:

- das Decoding aller Provider anhand echter API-Antworten,
- Warteschlange, Suche/Ranking, LRC und Personalisierung,
- Lossless-Erkennung, Parser, Titelbereinigung und Abgleich,
- den ZIP-Leser und die Spotify-Logik (PKCE-Testvektor aus RFC 7636).

Die Live-Tests prüfen außerdem, dass die FLAC-Streams von Jamendo und dem Internet Archive erreichbar sind.
