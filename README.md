# Klang

Ein kostenloser Musik-Player für das iPhone im Stil von Apple Music – mit eigenem Design und ausschließlich legalen, frei verfügbaren Musikquellen. Klang hat kein Abo, keine Paywall, keine In-App-Käufe und keine Werbung.

Auf dem iPhone heißt die App **Music**. Ihr Icon ist eine weiße Note auf einem Verlauf von Türkis zu Blau, mit eigenen Fassungen für den dunklen und den getönten Home-Bildschirm. Projekt, Code und Bundle-ID (`de.klang.app`) heißen weiter Klang, damit Updates die vorhandene Installation samt Mediathek ersetzen.

> **Stand:** Die App baut mit Xcode 26 ohne Fehler und startet im iPhone-15-Simulator. Das prüft der GitHub-Workflow bei jeder Änderung, samt Screenshots aller Tabs. Der Kern (`KlangCore`) hat 147 Tests, davon 13 Live-Tests gegen die echten Dienste. Noch nicht auf einem echten iPhone geprüft sind Ton, Sperrbildschirm, Bluetooth und Übergänge, siehe [docs/STATUS.md](docs/STATUS.md).

## Funktionen

| Bereich | Was Klang kann |
|---|---|
| **Jetzt hören** | „Top-Tipps für dich“ mit Collagen aus echten Covern, „Zuletzt gespielt“, persönliche Empfehlungen aus dem eigenen Verlauf, Mixe, Sender-Empfehlungen |
| **Entdecken** | Charts, Genres, Stimmungen, neue Musik, Playlists der Quellen |
| **Radio** | Tausende Live-Sender (Radio Browser), Sender in deiner Nähe, Genres, Lieblingssender, Endlos-Sender zu einem Titel oder Künstler |
| **Mediathek** | Eigene Playlists (bearbeiten, sortieren, Cover), Lieblingssongs, gespeicherte Alben, Künstler und Playlists, Verlauf, automatische Mixe, Import eigener Dateien, Offline-Downloads, **Mediathek-Übertragung** |
| **Suchen** | Vorschläge während der Eingabe, Suchverlauf, Filter (Songs, Alben, Künstler, Playlists, Sender), Sortierung |
| **Player** | Mini-Player mit Übergang zum Vollbild, Cover-Farben, Wiedergabe/Pause, Vor/Zurück, Zufall, Wiederholen, Fortschritt, Lautstärke, Warteschlange, Songtexte (sofern lizenziert), Schlaf-Timer, AirPlay/Bluetooth, **Lossless**, **Überblenden und AutoMix** |
| **System** | Hintergrundwiedergabe, Sperrbildschirm und Kontrollzentrum, Dynamic Island (über „Jetzt läuft“), Kopfhörer-Steuerung, Unterbrechungen (Anrufe), Hell-/Dunkelmodus |

### Musikquellen (alle frei und legal)

- **Audius** – dezentrale Plattform, Künstler:innen stellen ihre Musik selbst kostenlos bereit
- **Jamendo** – über 600.000 Creative-Commons-Titel; ohne Schlüssel über Openverse, mit kostenloser Client-ID ([devportal.jamendo.com](https://devportal.jamendo.com)) inkl. Alben, Künstlerseiten und Songtexten
- **Internet Archive** – Live Music Archive, gemeinfreie Aufnahmen, Netlabels
- **Openverse** – Suchmaschine für offen lizenzierte Werke
- **Radio Browser** – freies Verzeichnis von Internetradiosendern
- **Eigene Dateien** – MP3, AAC/M4A, FLAC, WAV, AIFF (über die Dateien-App oder „Teilen“)

Klang verwendet **keine Apple-Music-API** und lädt keine geschützten Inhalte. Downloads gibt es nur für Titel, deren Lizenz es erlaubt. Songtexte stammen nur von Jamendo, aus eingebetteten Tags oder aus von dir importierten `.lrc`/`.txt`-Dateien.

### Lossless-Audio

- Verlustfreie FLAC-Wiedergabe in CD-Qualität (16 Bit/44,1 kHz), wo die Quelle sie anbietet: **Jamendo** sowie viele Aufnahmen im **Internet Archive**. Höhere Auflösungen werden als „Hi-Res Lossless“ angezeigt.
- Eigene FLAC-, WAV- und AIFF-Dateien werden immer verlustfrei abgespielt.
- Im Player erscheint die Kennzeichnung **Lossless**. Ein Tippen darauf zeigt Codec, Bittiefe, Abtastrate und ob das aktuelle Ausgabegerät verlustfrei wiedergibt.
- Bei langsamer Verbindung wechselt Klang automatisch und ohne Unterbrechung auf Standardqualität. Über Mobilfunk ist Lossless nur aktiv, wenn du es einschaltest. Downloads in Lossless sind optional.
- **Wichtig:** Bluetooth überträgt technisch bedingt immer verlustbehaftet (AAC/SBC), auch bei AirPods. Echtes Lossless gibt es über Kabel, einen USB-DAC oder den iPhone-Lautsprecher. AirPlay überträgt in CD-Qualität.

### Übergänge: Überblenden und AutoMix

*Einstellungen › Übergänge* oder der Schalter ⤨ in der Warteschlange.

- **AutoMix** (Standard) arbeitet wie bei Apple Music: Klang analysiert das Ende des laufenden und den Anfang des nächsten Titels. Blendet ein Song aus, startet der nächste in seinem Ausklang. Endet er hart, schließt der nächste ohne Pause an, ein leises Intro läuft schon unter dem Schlussakkord. Stille am Ende und am Anfang wird entfernt.
- **Lautstärke und Tempo:** Ist der neue Titel lauter, setzt er leiser ein und erreicht über einige Sekunden seine normale Lautstärke. Liegen die Tempi nah beieinander (bis ±6 %, auch halbes oder doppeltes Tempo), passt Klang das Tempo des neuen Titels kurz an und legt die Schläge übereinander. Die Tonhöhe bleibt dabei erhalten. Danach kehrt das Tempo unmerklich zum Original zurück.
- **Überblenden:** klassische, gleichmäßige Überblendung mit fester Dauer von 1 bis 12 Sekunden.
- **Lückenlos bleibt**, was zusammengehört: aufeinanderfolgende Titel eines Albums, „Titel wiederholen“, der Schlaf-Timer „Ende des Titels“ und sehr kurze Titel. Über AirPlay wird nicht überblendet.
- Im Player steht während eines Übergangs **AutoMix** bzw. **Überblenden**. Pause, Spulen oder Titelwechsel beenden ihn sofort.
- **Daten:** Lokale Dateien und Downloads werden direkt analysiert. Bei Streams lädt Klang nur kurze Ausschnitte (Anfang bzw. Ende, im WLAN rund 1 MB pro Titel, über Mobilfunk etwa die Hälfte, im Datensparmodus gar nichts). Jedes Ergebnis wird gespeichert, damit jeder Titel nur einmal analysiert wird.

### Bluetooth & Ausgabegeräte

- Der Ausgabe-Knopf im Player zeigt das verbundene Gerät (AirPods, Beats, Lautsprecher, Auto, HomePod …) und öffnet die System-Auswahl für AirPlay und Bluetooth.
- Unter der Lautstärke steht der Name des aktiven Geräts. Beim Verbinden erscheint ein kurzer Hinweis (abschaltbar).
- Wird ein Kopfhörer getrennt, pausiert Klang. Auf Wunsch geht es weiter, wenn er innerhalb von 10 Minuten wieder verbunden wird (*Einstellungen › Ausgabe & Bluetooth*).
- Bluetooth-Geräte koppelst du einmalig in den iOS-Einstellungen. Apps dürfen das Koppeln nicht selbst übernehmen.

### Mediathek-Übertragung (Spotify, YouTube Music, SoundCloud)

*Mediathek › + › Mediathek übertragen* oder *Einstellungen › Mediathek übertragen*.

Klang liest nur Titelinformationen ein und sucht jeden Titel in den freien Quellen. **Gefunden wird nur, was dort legal verfügbar ist.** Kommerzielle Hits fehlen meist. Der Bericht zeigt deshalb genau, was gefunden wurde und was nicht. Für fehlende Titel startet die Lupe eine Suche nach ähnlicher Musik.

| Dienst | Wege |
|---|---|
| **Spotify** | 1. Direkt verbinden: eigene Playlists und Lieblingssongs. Nötig ist eine kostenlose Developer-App mit Redirect-URI `klang://spotify-callback`. Spotify verlangt dafür beim App-Inhaber ein Premium-Konto. Fremde Playlists gibt Spotify nicht heraus.<br>2. Datenexport (*Konto › Datenschutz › Daten herunterladen*): die ZIP-Datei direkt auswählen, sie enthält Playlists, Lieblingssongs und Verlauf („Meistgehört“).<br>3. CSV aus Exportify, TuneMyMusic oder Soundiiz, oder einzelne Links. |
| **YouTube Music** | Google Takeout („YouTube und YouTube Music“, Verlauf als JSON): ZIP-Datei oder entpackten Ordner auswählen. Titel zu Video-IDs ermittelt Klang über die öffentliche oEmbed-Schnittstelle. Einzelne Links lassen sich einfügen. |
| **SoundCloud** | Track-Links einfügen (Titel und Interpret per oEmbed) oder CSV aus TuneMyMusic/Soundiiz. Die SoundCloud-API steht kostenlosen Apps nicht zur Verfügung. |
| **Andere** | CSV, M3U/M3U8, PLS, Textlisten („Interpret – Titel“), ZIP-Archive |

Playlists werden als eigene Playlists angelegt, Lieblingssongs als Favoriten markiert. Bei einer erneuten Übertragung ergänzt Klang bereits übertragene Playlists, statt sie doppelt anzulegen. „Nicht gefundene erneut suchen“ lohnt sich z. B. nach dem Hinterlegen einer Jamendo-Client-ID.

## Datenschutz

- Kein Konto, kein Tracking, keine Analyse-SDKs, keine Werbung.
- Mediathek, Verlauf, Einstellungen und Übertragungsberichte liegen nur auf dem iPhone.
- Schlüssel (Jamendo- und Spotify-Client-ID) liegen ausschließlich in der **iOS-Keychain**. Das Spotify-Zugriffstoken bleibt nur im Arbeitsspeicher. Die Anmeldung läuft in einem privaten Browserfenster (PKCE, kein Client-Secret).
- Anfragen gehen direkt an die jeweilige Quelle. Dabei sehen die Dienste deine IP-Adresse und den Suchbegriff.
- Die Analyse für AutoMix läuft vollständig auf dem iPhone. Abgerufen werden nur die öffentlichen Audio-Dateien der freien Quellen, ohne Cookies und ohne Kennungen.
- `PrivacyInfo.xcprivacy` (Privacy Manifest) ist enthalten.

## Installation

### Mit Mac (empfohlen)

1. Xcode 16 oder neuer installieren (iOS-18-SDK oder neuer; mit Xcode 26 werden die Liquid-Glass-Effekte von iOS 26 genutzt).
2. `Klang.xcodeproj` öffnen. Das lokale Paket `Packages/KlangCore` wird automatisch eingebunden.
3. Unter *Signing & Capabilities* das eigene Team wählen. Bei Bedarf die Bundle-ID ändern (Standard: `de.klang.app`).
4. Das Ziel **iPhone 15** (Simulator) oder ein eigenes iPhone wählen und mit ⌘R starten.

### Ohne Mac (Windows): GitHub Actions + Sideloadly

1. Das Projekt in ein eigenes GitHub-Repository hochladen.
2. Der Workflow [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml) startet bei jedem Push:
   - Er führt die Tests auf Linux aus.
   - Er baut die App auf einem macOS-Runner und startet sie in einem **iPhone-15-Simulator**. Als Artefakt `simulator-screenshots` liegen Screenshots der Einführung, aller Tabs, einer Genre-Seite, des Players und des Home-Bildschirms mit dem Icon bei, hell und dunkel.
   - Er erzeugt eine **unsignierte IPA** (`Music-unsigniert-ipa`).

   Reine Text-Änderungen (`*.md`, `docs/`) lösen keinen Build aus. Sind die macOS-Runner von GitHub ausgelastet, lässt sich der Lauf unter *Actions › iOS-Build › Run workflow* von Hand starten und dabei der andere Runner wählen (Intel oder Apple Silicon). Bei privaten Repos verbrauchen macOS-Minuten das kostenlose Kontingent deutlich schneller als Linux.
3. Die IPA mit [Sideloadly](https://sideloadly.io) oder AltStore und der eigenen Apple-ID auf das iPhone übertragen. Sideloadly kann die Bundle-ID automatisch anpassen.
4. Mit einer kostenlosen Apple-ID läuft die Signatur nach **7 Tagen** ab. Danach die App erneut übertragen; die Daten bleiben dabei erhalten. Mit einem bezahlten Entwicklerkonto gilt sie ein Jahr.
5. Auf dem iPhone unter *Einstellungen › Datenschutz & Sicherheit* den **Entwicklermodus** aktivieren und dem Entwicklerprofil unter *Allgemein › VPN & Geräteverwaltung* vertrauen.

### Optional: Jamendo-Client-ID

Ohne Schlüssel findet Klang Jamendo-Musik über Openverse. Mit einer kostenlosen Client-ID von [devportal.jamendo.com](https://devportal.jamendo.com) stehen die volle Suche, Alben, Künstlerseiten, Playlists und Songtexte zur Verfügung. Du trägst die ID unter *Einstellungen › Musikquellen › Jamendo-Zugang* ein, gespeichert wird sie in der Keychain.

### Optional: Spotify direkt verbinden

1. Auf [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) eine App anlegen (*Create app*).
2. Als Redirect-URI `klang://spotify-callback` eintragen und „Web API“ wählen.
3. Die Client-ID in Klang unter *Mediathek übertragen › Spotify › Mit Spotify verbinden* eintragen.

Apps im Entwicklungsmodus erlaubt Spotify nur, wenn der Inhaber Spotify Premium hat, und nur für wenige freigeschaltete Nutzer. Ohne Premium nimmst du den Datenexport.

## Tests

```bash
cd Packages/KlangCore
swift test                                            # Unit-Tests (ohne Netzwerk)
KLANG_LIVE_TESTS=1 swift test --filter LiveAPITests   # gegen die echten Dienste
```

Die Tests decken API-Clients und Decoding, Warteschlange (Zufall, Wiederholen), LRC-Songtexte, Suche und Ranking, Personalisierung, Lossless-Erkennung, CSV/JSON/M3U-Parser, Titelbereinigung, Abgleich, ZIP-Leser, PKCE (RFC-7636-Testvektor) und den Spotify-Client ab. Dazu kommen die Übergänge: Stille, Ein- und Ausblenden, Tempo und Schlaglage an synthetischen Signalen (auch mit menschlichem Timing), die Planung aller AutoMix-Fälle sowie MP3-Rahmen und ID3-Tags.

## Architektur

```
Klang/                       App (SwiftUI, MVVM, @Observable, SwiftData)
├── App/                     Einstieg, Dienste (DI), Router, Toasts
├── DesignSystem/            Farben, Maße, Karten, Zeilen, Cover-Pipeline
├── Features/                Jetzt hören, Entdecken, Radio, Mediathek, Suchen,
│                            Player, Einstellungen, Übertragung
├── Player/                  Zwei-Deck-Wiedergabe (AVQueuePlayer), Übergänge, Audio-Session,
│                            Ausgabegeräte, Formaterkennung, Sperrbildschirm, Songtexte
├── Persistence/             SwiftData-Modelle, Mediathek, Einstellungen
└── Services/                Downloads, Import, Netzwerk, Keychain, Dateien
Packages/KlangCore/          Plattformunabhängiger Kern (nur Foundation, getestet)
├── Providers/               Audius, Jamendo, Internet Archive, Openverse, Radio Browser
├── Catalog/                 Zusammenführung der Quellen, Caching, Abgleich-Suche
├── Transfer/                Parser, oEmbed, Abgleich, Spotify-Client, PKCE, ZIP
├── Transitions/             AutoMix: Analyse (Stille, Blenden, Tempo), Planung, MP3-Rahmen
└── …                        Modelle, Warteschlange, Suche, Songtexte, Personalisierung
```

Ausführlich: [docs/ARCHITEKTUR.md](docs/ARCHITEKTUR.md).

## Rechtliches

Klang ist ein eigenständiges Projekt und nicht mit Apple, Spotify, Google/YouTube oder SoundCloud verbunden. Name und Icon („Music“, Note auf Türkis-Blau) sind für die private Nutzung gedacht. Für eine Veröffentlichung im App Store bräuchte die App einen eigenen Namen und ein eigenes Motiv, weil beides an Apples Musik-App angelehnt ist. Markennamen werden nur genannt, um Importwege zu beschreiben. Die Musik gehört den jeweiligen Künstler:innen. Lizenz und Quelle jedes Titels stehen in den Titelinfos.
