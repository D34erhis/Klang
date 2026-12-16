# Klang

Ein kostenloser Musik-Player für das iPhone im Stil von Apple Music – mit eigenem Design und ausschließlich legalen Musikquellen: frei verfügbare Musik und, wer ein eigenes Apple-Music-Abo hat, der Katalog von Apple Music. Klang selbst hat kein Abo, keine Paywall, keine In-App-Käufe und keine Werbung.

Auf dem iPhone heißt die App **Music**. Ihr Icon ist eine weiße Note auf einem Verlauf von Türkis zu Blau, mit eigenen Fassungen für den dunklen und den getönten Home-Bildschirm. Projekt, Code und Bundle-ID (`de.klang.app`) heißen weiter Klang, damit Updates die vorhandene Installation samt Mediathek ersetzen.

> **Stand:** Die App baut mit Xcode 26 ohne Fehler und startet im iPhone-15-Simulator. Das prüft der GitHub-Workflow bei jeder Änderung, samt Screenshots aller Tabs. Der Kern (`KlangCore`) hat 167 Tests, davon 15 Live-Tests gegen die echten Dienste. Noch nicht auf einem echten iPhone geprüft sind Ton, Sperrbildschirm, Bluetooth, Übergänge und die Wiedergabe über Apple Music, siehe [docs/STATUS.md](docs/STATUS.md).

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

### Musikquellen (alle legal)

- **Apple Music** – der Katalog mit Alben großer Labels (z. B. alle Alben von Kanye West). Abgespielt wird über die Musik-App von Apple mit **deinem eigenen Apple-Music-Abo**, siehe unten
- **Audius** – dezentrale Plattform, Künstler:innen stellen ihre Musik selbst kostenlos bereit
- **Jamendo** – über 600.000 Creative-Commons-Titel; ohne Schlüssel über Openverse, mit kostenloser Client-ID ([devportal.jamendo.com](https://devportal.jamendo.com)) inkl. Alben, Künstlerseiten und Songtexten
- **Internet Archive** – Live Music Archive, gemeinfreie Aufnahmen, Netlabels
- **Openverse** – Suchmaschine für offen lizenzierte Werke
- **Radio Browser** – freies Verzeichnis von Internetradiosendern
- **Eigene Dateien** – MP3, AAC/M4A, FLAC, WAV, AIFF (über die Dateien-App oder „Teilen“)

Klang spielt **nie kostenpflichtige Inhalte ohne Berechtigung** ab und lädt keine geschützten Inhalte. Apple-Music-Titel laufen ausschließlich über die Musik-App von Apple mit deinem eigenen Abo. Downloads gibt es nur für Titel, deren Lizenz es erlaubt. Songtexte stammen nur von Jamendo, aus eingebetteten Tags oder aus von dir importierten `.lrc`/`.txt`-Dateien. Für Apple-Music-Titel zeigt die Musik-App von Apple die Songtexte.

### Apple Music (mit eigenem Abo)

- **Katalog:** Suche, Alben und Künstlerseiten kommen aus der öffentlichen iTunes-Suche von Apple. Dafür braucht Klang keinen Schlüssel und kein Entwicklerkonto. Apple-Ergebnisse stehen in der Suche vorn. Künstlerseiten zeigen nur eigene Veröffentlichungen und gemeinsame Alben, keine Gastauftritte. Von mehreren Ausgaben eines Albums erscheint eine: die explizite Originalfassung vor der zensierten.
- **Kanye West:** Beim ersten Start legt Klang alle 16 Studio- und Gemeinschaftsalben samt Songs in die Mediathek. Das sind The College Dropout, Late Registration, Graduation, 808s & Heartbreak, My Beautiful Dark Twisted Fantasy, Watch the Throne, Yeezus, The Life of Pablo, ye, KIDS SEE GHOSTS, JESUS IS KING, Donda, VULTURES 1 und 2, DONDA 2 und BULLY. Das geschieht einmal; entfernte Alben kommen nicht zurück. Singles, EPs, Deluxe-Ausgaben und das Live-Album stehen auf der Künstlerseite.
- **Abspielen:** Beim ersten Titel fragt iOS nach der Erlaubnis „Medien & Apple Music“. Danach übergibt Klang der **Musik-App von Apple** den zusammenhängenden Apple-Music-Teil der Warteschlange (bis zu 150 folgende Titel). Die Musik-App spielt sie mit deinem Konto ab. Klang zeigt Titel, Fortschritt und Cover an und steuert Wiedergabe, Spulen, Vor/Zurück, Wiederholen, „Als Nächstes“ und den Schlaf-Timer.
- **Hintergrund:** Weil die Musik-App spielt, läuft die Musik auch weiter, wenn Klang geschlossen ist. Sperrbildschirm, Dynamic Island und Kopfhörertasten zeigen bzw. steuern dabei die Musik-App von Apple.
- **Ohne Abo** sind keine ganzen Titel möglich; Klang meldet das beim Abspielen. Status, Land des Kontos und die Erlaubnis findest du unter *Einstellungen › Apple Music*. Die Quelle lässt sich unter *Einstellungen › Musikquellen* abschalten.
- **Nicht für Apple-Music-Titel:** Downloads in Klang, Überblenden/AutoMix, Lossless-Anzeige und Songtexte in Klang. Das alles bietet die Musik-App von Apple selbst. Folgen in der Warteschlange auf Apple-Music-Titel freie Titel, spielt Klang diese nur weiter, wenn Klang dabei geöffnet ist. Im Hintergrund endet die Wiedergabe mit dem letzten Apple-Music-Titel.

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
- Anfragen gehen direkt an die jeweilige Quelle (bei Apple Music an die iTunes-Suche von Apple). Dabei sehen die Dienste deine IP-Adresse und den Suchbegriff.
- Apple Music: Klang bekommt weder Passwort noch Zahlungsdaten zu sehen, nur die Erlaubnis „Medien & Apple Music“. Die lässt sich in den iOS-Einstellungen jederzeit widerrufen.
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
   - Er erzeugt auf einem macOS-Runner eine **unsignierte IPA** (`Music-unsigniert-ipa`), etwa 8 Minuten nach dem Push.
   - Parallel dazu startet er die App in einem **iPhone-15-Simulator** (rund 30 Minuten). Als Artefakt `simulator-screenshots` liegen Screenshots der Einführung, aller Tabs, einer Genre-Seite, eines Apple-Music-Albums, des Players und des Home-Bildschirms mit dem Icon bei, hell und dunkel. Bei einem privaten Repo läuft dieser Teil nur, wenn du den Workflow von Hand mit dem Haken **simulator** startest.

   Von Hand startest du ihn unter *Actions › iOS-Build › Run workflow*. Dort wählst du auch den Runner (Intel oder Apple Silicon, falls einer ausgelastet ist).

   Reine Text-Änderungen (`*.md`, `docs/`) lösen keinen Build aus.

   **Kosten:** In öffentlichen Repos sind die Standard-Runner von GitHub kostenlos, auch macOS. Für private Repos enthält GitHub Free Rechenzeit im Wert von 12 US-Dollar im Monat. Eine macOS-Minute kostet 0,062 US-Dollar, das reicht für etwa 190 macOS-Minuten. Ist das Kontingent aufgebraucht und keine Zahlungsmethode hinterlegt, startet GitHub keine Jobs mehr, bis es zu Beginn des nächsten Abrechnungszeitraums zurückgesetzt wird. Im Lauf steht dann: „The job was not started because recent account payments have failed or your spending limit needs to be increased.“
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

Die Tests decken API-Clients und Decoding, den Apple-Music-Katalog (Diskografie ohne Gastauftritte und Doppelungen, Anfrage-Budget, mehrere Alben pro Anfrage, Übergabe an die Musik-App), Warteschlange (Zufall, Wiederholen), LRC-Songtexte, Suche und Ranking, Personalisierung, Lossless-Erkennung, CSV/JSON/M3U-Parser, Titelbereinigung, Abgleich, ZIP-Leser, PKCE (RFC-7636-Testvektor) und den Spotify-Client ab. Dazu kommen die Übergänge: Stille, Ein- und Ausblenden, Tempo und Schlaglage an synthetischen Signalen (auch mit menschlichem Timing), die Planung aller AutoMix-Fälle sowie MP3-Rahmen und ID3-Tags.

## Architektur

```
Klang/                       App (SwiftUI, MVVM, @Observable, SwiftData)
├── App/                     Einstieg, Dienste (DI), Router, Toasts
├── DesignSystem/            Farben, Maße, Karten, Zeilen, Cover-Pipeline
├── Features/                Jetzt hören, Entdecken, Radio, Mediathek, Suchen,
│                            Player, Einstellungen, Übertragung
├── Player/                  Zwei-Deck-Wiedergabe (AVQueuePlayer), Übergänge, Audio-Session,
│                            Ausgabegeräte, Formaterkennung, Sperrbildschirm, Songtexte
│                            Brücke zur Musik-App von Apple (Apple Music)
├── Persistence/             SwiftData-Modelle, Mediathek, Einstellungen
└── Services/                Downloads, Import, Netzwerk, Keychain, Dateien, Apple-Music-Zugang
Packages/KlangCore/          Plattformunabhängiger Kern (nur Foundation, getestet)
├── Providers/               Apple Music (iTunes-Suche), Audius, Jamendo, Internet Archive,
│                            Openverse, Radio Browser
├── Catalog/                 Zusammenführung der Quellen, Caching, Abgleich-Suche
├── Transfer/                Parser, oEmbed, Abgleich, Spotify-Client, PKCE, ZIP
├── Transitions/             AutoMix: Analyse (Stille, Blenden, Tempo), Planung, MP3-Rahmen
└── …                        Modelle, Warteschlange, Suche, Songtexte, Personalisierung
```

Ausführlich: [docs/ARCHITEKTUR.md](docs/ARCHITEKTUR.md).

## Rechtliches

Klang ist ein eigenständiges Projekt und nicht mit Apple, Spotify, Google/YouTube oder SoundCloud verbunden. Apple-Music-Inhalte spielt allein die Musik-App von Apple im Rahmen deines Abos ab. Name und Icon („Music“, Note auf Türkis-Blau) sind für die private Nutzung gedacht. Für eine Veröffentlichung im App Store bräuchte die App einen eigenen Namen und ein eigenes Motiv, weil beides an Apples Musik-App angelehnt ist. Markennamen werden nur genannt, um Importwege zu beschreiben. Die Musik gehört den jeweiligen Künstler:innen. Lizenz und Quelle jedes Titels stehen in den Titelinfos.
