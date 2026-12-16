# Arbeitsstand

*Stand: 16.12.2026*

| Bereich | Status |
|---|---|
| KlangCore: Modelle, API-Clients (Audius, Jamendo, Internet Archive, Openverse, Radio Browser) | ✅ fertig, getestet |
| KlangCore: Warteschlange, Songtexte (LRC), Suche/Ranking, Personalisierung | ✅ fertig, getestet |
| KlangCore: Lossless-Quellen (Jamendo-FLAC, Internet-Archive-Originale, Sperrvermerke) | ✅ fertig, getestet (auch live) |
| KlangCore: Mediathek-Übertragung (Parser, ZIP, oEmbed, Abgleich, Spotify-PKCE) | ✅ fertig, getestet (auch live) |
| KlangCore: Übergänge (Analyse von Pegel, Stille, Tempo und Schlaglage; AutoMix-Planung; MP3-Scanner) | ✅ fertig, getestet (künstliche Signale) |
| App: Xcode-Projekt, Designsystem, Navigation, alle fünf Tabs, Detailseiten | ✅ kompiliert, startet im Simulator |
| App: Player (AVQueuePlayer, Sperrbildschirm, Dynamic Island, Radio, Schlaf-Timer) | ✅ kompiliert, am Gerät offen |
| App: Mediathek, Playlists, Downloads, Datei-Import, Songtexte | ✅ kompiliert |
| App: Lossless-Wiedergabe mit Rückfall, Formatanzeige, Einstellungen | ✅ kompiliert, am Gerät offen |
| App: Bluetooth/Ausgabegeräte (Symbol, Gerätename, Hinweise, Fortsetzen) | ✅ kompiliert, am Gerät offen |
| App: Übertragungs-Oberfläche (Spotify, YouTube Music, SoundCloud, Dateien) | ✅ kompiliert |
| App: Überblenden & AutoMix (zwei Decks, Profil-Cache, Einstellungen, Schalter, Anzeige) | ✅ kompiliert, am Gerät offen |
| Build mit Xcode, Start im iPhone-15-Simulator | ✅ Xcode 26.3 (iOS-26.2-SDK): 0 Fehler, App startet ohne Absturz. Letzter Lauf 16.12.2026: Home-Bildschirm zeigt „Music“ mit dem neuen Icon, Cover laden vollständig |
| GitHub-Actions-Workflow (Tests, unsignierte IPA; Simulator-Start mit Screenshots auf Wunsch) | ⚠️ Tests und Simulator ✅ (Lauf 49855142432). Der IPA-Job wurde am 16.12.2026 von GitHub nicht gestartet: Das kostenlose Actions-Kontingent ist aufgebraucht, siehe unten |
| Name „Music“ und Icon (Note auf Türkis-Blau; hell, dunkel, getönt) | ✅ eingebaut, Bundle-ID unverändert |
| Cover-Ersatz-Server (Audius „mirrors“) | ✅ fertig, getestet |
| KlangCore: Apple-Music-Katalog (iTunes-Suche, Diskografien, Anfrage-Budget, Mehrfach-Lookup) | ✅ fertig, getestet (auch live) |
| App: Apple-Music-Wiedergabe über die Musik-App von Apple (eigenes Abo), Einstellungen | ✅ kompiliert (Xcode 26.3), am Gerät offen (der Simulator kann Apple Music nicht abspielen) |
| App: Kanye-West-Alben einmalig in der Mediathek (16 Alben, 245 Titel) | ✅ im Simulator geprüft: Mediathek zeigt die Alben, Albumseite mit Cover, Titeln und „Explicit“-Kennzeichnung |

## Tests

```
KlangCore: 167 Tests, 0 Fehler (15 Live-Tests werden ohne KLANG_LIVE_TESTS übersprungen)
Live-Tests (KLANG_LIVE_TESTS=1): 15 Tests, 0 Fehler
```

Getestet unter Linux mit Swift 6.4.3 und im Workflow mit Swift 6.1 (Linux).

## Was noch geprüft werden muss

Entwickelt wurde in einem Linux-Container ohne Mac. Gebaut und gestartet wird die App von GitHub Actions auf einem Mac:

- **Build:** Xcode 26.3 mit dem iOS-26.2-SDK baut die App ohne Fehler. Das Log liegt im Artefakt `simulator-screenshots` (`build/xcodebuild.log`).
  - Der erste Build zeigte genau einen Fehler: Für `AVRoutePickerView` fehlte `import AVKit`. Der Fehler ist behoben.
  - Die einzige Swift-Warnung (eine Variable, die in einer nebenläufigen `refreshable`-Closure eingefangen wurde) ist ebenfalls behoben.
- **Simulator:** Die App startet im iPhone-15-Simulator und läuft ohne Absturz (zuletzt Lauf 49855142432). Mit „simulator“ macht der Workflow Screenshots der Einführung und aller fünf Tabs (hell, dazu dunkel für „Jetzt hören“ und „Radio“). Er prüft nach jedem Start, ob die App noch läuft.
  - Die Einführung überspringt er mit dem Startargument `-settings.didShowWelcome YES`.
  - Den Tab wählt er mit `-klang.startTab <tab>`. Dieses Argument gilt nur in Debug-Builds.
- **IPA:** Der Workflow erzeugt eine unsignierte IPA (iOS 18 oder neuer, Hintergrund-Audio aktiv). Installiert wird sie mit Sideloadly oder AltStore, siehe README.
  - **16.12.2026:** Für den Stand mit Apple Music und den Kanye-West-Alben (Commit `7fd7584`) gibt es noch keine IPA. GitHub hat den IPA-Job nicht gestartet, mit dem Hinweis: „The job was not started because recent account payments have failed or your spending limit needs to be increased. Please check the 'Billing & plans' section in your settings“.
  - Ursache laut GitHub-Dokumentation (Stand 16.12.2026): GitHub Free enthält für private Repos Rechenzeit im Wert von 12 US-Dollar im Monat. Ein macOS-Runner kostet 0,062 US-Dollar pro Minute, das sind etwa 190 macOS-Minuten. Ohne hinterlegte Zahlungsmethode blockiert GitHub weitere Jobs, bis das Kontingent zu Beginn des nächsten Abrechnungszeitraums zurückgesetzt wird. Ein voller Lauf mit Simulator dauerte 32 bis 41 macOS-Minuten, die IPA allein etwa 6.
  - Wege: auf das Zurücksetzen warten (Datum unter GitHub › Settings › Billing), das Repo öffentlich machen (Standard-Runner sind dort laut GitHub kostenlos und unbegrenzt, auch macOS; im Repo liegen keine Schlüssel und keine persönlichen Daten, alle Commits sind von „Claude“) oder eine Zahlungsmethode mit Budget hinterlegen (etwa 0,40 US-Dollar je IPA-Lauf). Danach den Workflow starten: Actions › iOS-Build › Run workflow.
  - Die letzte vorhandene IPA stammt aus Lauf 49798355433 (vor Apple Music).
  - Seit 16.12.2026 baut der Workflow bei jedem Push nur noch Tests und IPA. Den Simulator-Start mit Screenshots gibt es beim Start von Hand mit dem Haken „simulator“ (`gh workflow run ios-build.yml -f simulator=true`).
- **Runner-Engpässe:** Die macOS-Runner von GitHub waren am 15.12.2026 mehrfach ausgelastet. Jobs wurden nach 15 Minuten ohne Runner abgebrochen („not acquired by Runner of type hosted“). Der Workflow nutzt deshalb standardmäßig Intel-Macs (`macos-15-intel`). Beim manuellen Start lässt sich `macos-latest` wählen.
- **Am echten iPhone** lassen sich nur dort prüfen:
  - Ton und Hintergrundwiedergabe,
  - Sperrbildschirm und Dynamic Island,
  - Bluetooth/AirPlay und Lossless-Ausgabe,
  - Downloads im Hintergrund,
  - die Spotify-Anmeldung (braucht eine eigene Spotify-Developer-App),
  - die Wiedergabe über Apple Music (braucht ein aktives Abo; der Simulator hat keine Musik-App mit Abo).
- Apple Music am Gerät, darauf achten:
  - Erscheint beim ersten Titel die Frage nach „Medien & Apple Music“, und startet danach der richtige Titel an der richtigen Stelle?
  - Folgt die Anzeige in Klang der Musik-App bei Vor/Zurück, Titelende, Sperrbildschirm und Kopfhörertasten?
  - Läuft ein Album im Hintergrund bis zum Ende durch, auch wenn Klang geschlossen ist?
  - Greift der Schlaf-Timer im Hintergrund (Endzeit in der Warteschlange der Musik-App)?
  - Ohne Abo: kommt die Meldung „Für ganze Titel brauchst du ein aktives Apple-Music-Abo“?
- Übergänge (Überblenden/AutoMix): Analyse und Planung sind getestet. Das Timing der beiden Decks lässt sich nur am Gerät oder im Simulator mit Ton beurteilen. Darauf achten:
  - Setzt der neue Titel schlaggenau ein (`setRate(_:time:atHostTime:)`)? Gibt es keine Knackser beim Start und am Ende der Lautstärkekurve?
  - Bleiben beide Titel mit Bluetooth-Kopfhörern im Takt? Beide Decks laufen über dieselbe Ausgabe, die Verzögerung sollte für beide gleich sein.
  - Läuft das Zurückführen des Tempos nach einem Tempoangleich hörbar unauffällig (Algorithmus `spectral`)?
  - `preroll` und `setRate(_:time:atHostTime:)` werfen eine Objective-C-Ausnahme, wenn ihre Voraussetzungen fehlen. Der Code prüft diese vorher (Status bereit, kein automatisches Warten, Deck steht). Falls es doch abstürzt, liegt die Ursache dort.
  - Sperrbildschirm und Dynamic Island müssen beim Überblenden zum neuen Titel wechseln.

## Bekannte Grenzen (bewusst so)

- Apple Music: Abgespielt wird nur über die Musik-App von Apple mit eigenem Abo. In dieser Zeit zeigen Sperrbildschirm und Dynamic Island die Musik-App. Überblenden/AutoMix, Lossless-Anzeige, Downloads und Songtexte in Klang gibt es für diese Titel nicht, die Musik-App bietet sie selbst. Folgen auf Apple-Music-Titel freie Titel, geht es nur bei geöffnetem Klang nahtlos weiter.
- Der Apple-Music-Katalog kommt aus der öffentlichen iTunes-Suche (etwa 20 Anfragen pro Minute). Bei sehr vielen Suchen hintereinander fehlen die Apple-Ergebnisse kurz, die übrigen Quellen bleiben.

- Die Übertragung findet nur Titel, die in den freien Quellen liegen. Kommerzielle Musik ist dort in der Regel nicht verfügbar.
- Spotify-Verbindung: Nötig sind eine eigene Developer-App und, beim App-Inhaber, Spotify Premium (Regel von Spotify). Inhalte fremder Playlists gibt die Spotify-API nicht heraus. Ausweg ist der Datenexport.
- SoundCloud: Die Schnittstelle steht nur mit kostenpflichtigem Abo zur Verfügung. Deshalb gibt es nur Links und CSV-Exporte.
- Bluetooth ist technisch immer verlustbehaftet. Lossless gibt es über Kabel, USB-DAC und den iPhone-Lautsprecher; AirPlay überträgt in CD-Qualität.
- Viele Internet-Archive-Bestände, z. B. die meisten Grateful-Dead-Konzerte, sind nur als Stream freigegeben. Sie lassen sich nicht laden und haben keine Lossless-Fassung. Klang beachtet diese Sperrvermerke.
- AutoMix analysiert bei Streams das Songende nur für MP3. Bei anderen Formaten (z. B. AAC in MP4, FLAC) lässt sich ein Stück vom Dateiende ohne den Dateikopf nicht dekodieren. Dann wird 4 s übergeblendet. Gespeicherte und importierte Titel werden immer vollständig analysiert.
- Über AirPlay wird nicht übergeblendet: Zwei gleichzeitige Ströme lassen sich dort nicht synchron mischen. Im Datensparmodus lädt AutoMix keine Analyse-Ausschnitte.
- Die Tempo-Erkennung ist für Musik mit klarem Schlag gedacht. Bei freiem Rhythmus, Klassik oder Ambient erkennt sie bewusst kein Raster. Dann wird ohne Tempoangleich gemischt.
