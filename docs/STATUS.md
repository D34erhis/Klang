# Arbeitsstand

*Stand: 15.12.2026*

| Bereich | Status |
|---|---|
| KlangCore: Modelle, API-Clients (Audius, Jamendo, Internet Archive, Openverse, Radio Browser) | ✅ fertig, getestet |
| KlangCore: Warteschlange, Songtexte (LRC), Suche/Ranking, Personalisierung | ✅ fertig, getestet |
| KlangCore: Lossless-Quellen (Jamendo-FLAC, Internet-Archive-Originale, Sperrvermerke) | ✅ fertig, getestet (auch live) |
| KlangCore: Mediathek-Übertragung (Parser, ZIP, oEmbed, Abgleich, Spotify-PKCE) | ✅ fertig, getestet (auch live) |
| KlangCore: Übergänge (Analyse von Pegel, Stille, Tempo und Schlaglage; AutoMix-Planung; MP3-Scanner) | ✅ fertig, getestet (künstliche Signale) |
| App: Xcode-Projekt, Designsystem, Navigation, alle fünf Tabs, Detailseiten | ✅ geschrieben, Syntax geprüft |
| App: Player (AVQueuePlayer, Sperrbildschirm, Dynamic Island, Radio, Schlaf-Timer) | ✅ geschrieben, Syntax geprüft |
| App: Mediathek, Playlists, Downloads, Datei-Import, Songtexte | ✅ geschrieben, Syntax geprüft |
| App: Lossless-Wiedergabe mit Rückfall, Formatanzeige, Einstellungen | ✅ geschrieben, Syntax geprüft |
| App: Bluetooth/Ausgabegeräte (Symbol, Gerätename, Hinweise, Fortsetzen) | ✅ geschrieben, Syntax geprüft |
| App: Übertragungs-Oberfläche (Spotify, YouTube Music, SoundCloud, Dateien) | ✅ geschrieben, Syntax geprüft |
| App: Überblenden & AutoMix (zwei Decks, Profil-Cache, Einstellungen, Schalter, Anzeige) | ✅ geschrieben, Syntax geprüft |
| Build mit Xcode, Test im iPhone-15-Simulator | ⚠️ **offen** – siehe unten |
| GitHub-Actions-Workflow (Tests, Simulator-Start mit Screenshots, unsignierte IPA) | ✅ angelegt, noch nicht gelaufen |

## Tests

```
KlangCore: 143 Tests, 0 Fehler (13 Live-Tests werden ohne KLANG_LIVE_TESTS übersprungen)
Live-Tests (KLANG_LIVE_TESTS=1): 13 Tests, 0 Fehler
```

Getestet unter Linux mit Swift 6.4.3.

## Was noch geprüft werden muss

Die Entwicklungsumgebung war ein Linux-Container ohne Mac, ohne Xcode und ohne iOS-SDK. Daraus folgt:

- Der Kern (`KlangCore`) ist vollständig gebaut und getestet.
- Die App-Dateien (SwiftUI, UIKit, AVFoundation, SwiftData) konnten nur mit `swiftc -parse` auf **Syntax** geprüft werden. Typen und API-Aufrufe sind nicht kompiliert worden.
- Ersatzweise wurden alle Zugriffe auf App-Objekte, Initialisierer und Methoden-Labels per Skript mit den Deklarationen abgeglichen. Die Dateien mit dem höchsten Risiko (Player, Now Playing, Audio-Session, Downloads, Datei-Import, Menüs, Karten, Suche, Mediathek-Listen, Übertragung samt Spotify-Anmeldung) wurden zusätzlich von Hand auf Compiler-Fehler durchgesehen. Unsichere Sprachkonstrukte wurden mit dem Swift-Compiler unter Linux nachgestellt. Ergebnis: keine Fehler gefunden. Einen echten Build ersetzt das nicht.
- Beim ersten Build in Xcode oder per GitHub Actions (`.github/workflows/ios-build.yml`) können deshalb noch Compiler-Fehler auftreten. Sie sollten sich jeweils mit wenigen Zeilen beheben lassen. Der Workflow zeigt sie im Schritt „Bauen“ und hängt das Log an.
- Das Repository hat noch kein GitHub-Ziel (kein `origin`). Für den Workflow muss es zuerst auf GitHub hochgeladen werden.
- Test auf dem iPhone-15-Simulator: Der Workflow baut die App, startet sie und prüft, dass sie nach dem Start noch läuft. Screenshots in hell und dunkel liegen als Artefakt bei.
- Übergänge (Überblenden/AutoMix): Analyse und Planung sind getestet. Das Timing der beiden Decks lässt sich nur am Gerät oder im Simulator mit Ton beurteilen. Darauf achten:
  - Setzt der neue Titel schlaggenau ein (`setRate(_:time:atHostTime:)`)? Gibt es keine Knackser beim Start und am Ende der Lautstärkekurve?
  - Bleiben beide Titel mit Bluetooth-Kopfhörern im Takt? Beide Decks laufen über dieselbe Ausgabe, die Verzögerung sollte für beide gleich sein.
  - Läuft das Zurückführen des Tempos nach einem Tempoangleich hörbar unauffällig (Algorithmus `spectral`)?
  - `preroll` und `setRate(_:time:atHostTime:)` werfen eine Objective-C-Ausnahme, wenn ihre Voraussetzungen fehlen. Der Code prüft diese vorher (Status bereit, kein automatisches Warten, Deck steht). Falls es doch abstürzt, liegt die Ursache dort.
  - Sperrbildschirm und Dynamic Island müssen beim Überblenden zum neuen Titel wechseln.

## Bekannte Grenzen (bewusst so)

- Die Übertragung findet nur Titel, die in den freien Quellen liegen. Kommerzielle Musik ist dort in der Regel nicht verfügbar.
- Spotify-Verbindung: Nötig sind eine eigene Developer-App und, beim App-Inhaber, Spotify Premium (Regel von Spotify). Inhalte fremder Playlists gibt die Spotify-API nicht heraus. Ausweg ist der Datenexport.
- SoundCloud: Die Schnittstelle steht nur mit kostenpflichtigem Abo zur Verfügung. Deshalb gibt es nur Links und CSV-Exporte.
- Bluetooth ist technisch immer verlustbehaftet. Lossless gibt es über Kabel, USB-DAC und den iPhone-Lautsprecher; AirPlay überträgt in CD-Qualität.
- Viele Internet-Archive-Bestände, z. B. die meisten Grateful-Dead-Konzerte, sind nur als Stream freigegeben. Sie lassen sich nicht laden und haben keine Lossless-Fassung. Klang beachtet diese Sperrvermerke.
- AutoMix analysiert bei Streams das Songende nur für MP3. Bei anderen Formaten (z. B. AAC in MP4, FLAC) lässt sich ein Stück vom Dateiende ohne den Dateikopf nicht dekodieren. Dann wird 4 s übergeblendet. Gespeicherte und importierte Titel werden immer vollständig analysiert.
- Über AirPlay wird nicht übergeblendet: Zwei gleichzeitige Ströme lassen sich dort nicht synchron mischen. Im Datensparmodus lädt AutoMix keine Analyse-Ausschnitte.
- Die Tempo-Erkennung ist für Musik mit klarem Schlag gedacht. Bei freiem Rhythmus, Klassik oder Ambient erkennt sie bewusst kein Raster. Dann wird ohne Tempoangleich gemischt.
