# AGENTS.md

Hinweise für Coding-Agents in diesem Repository.

## Was das ist

SolidtimeBar ist eine native macOS-Menubar-App (Swift, AppKit + SwiftUI), die die heute getrackte Arbeitszeit aus einer [Solidtime](https://www.solidtime.io)-Instanz anzeigt.

- **Pill:** Tagessumme als Segment in Statusfarbe (grün < 6:30, gelb < 7:30, sonst rot); bei laufendem Timer davor Punkt in Projektfarbe, Projektname und Zeit des Projekts heute.
- **Menü (Linksklick):** Kopfbereich mit Heute/Woche, Balken mit der Verteilung der heutigen Zeit auf Projekte (Hover zeigt Name/Stunden) und laufendem Timer, Projekte nach Kunde gruppiert (Klick startet/wechselt/stoppt den Timer), „Solidtime öffnen“, „Aktualisieren“, „Beim Anmelden starten“, „Beenden“.
- **Erinnerungen:** alle 15 Min Laufzeit, im Leerlauf, Feierabend-Nachfragen ab 6:30 / 7:30 / 7:42 / 8:00.

## Sprache

Projektsprache ist **Deutsch**: UI-Strings, Kommentare, Bezeichner und Commit-Messages auf Deutsch.

## Struktur

Swift-Package ohne Xcode-Projekt (`Package.swift`, Swift 6, macOS ≥ 14):

- `Sources/SolidtimeBar/main.swift` — App-Start (`.accessory`, kein Dock-Icon)
- `Sources/SolidtimeBar/AppController.swift` — Status-Item, Menü, 60-s-Refresh, Erinnerungen, Autostart (`SMAppService`)
- `Sources/SolidtimeBar/SolidtimeAPI.swift` — `actor` mit API-Client und Modellen
- `Sources/SolidtimeBar/Badge.swift` — Pill-Rendering, `WorkStatus`, `NSColor(hex:)`
- `Sources/SolidtimeBar/MenuHeader.swift` — SwiftUI-Kopfbereich des Menüs
- `Sources/SolidtimeBar/Notifier.swift` — `UserNotifications`
- `Sources/SolidtimeBar/Config.swift` — `.env`-Laden
- `Resources/Info.plist` — Bundle-Metadaten (`LSUIElement`)
- `assets/solidtime.icns` — App-Icon
- `build_app.sh` — baut das `.app`-Bundle

## Bauen & Ausführen

```bash
swift build                                           # Debug-Build
./build_app.sh --build && open dist/SolidtimeBar.app  # als Bundle testen
./build_app.sh                                        # nach /Applications installieren + starten
```

Notifications und Autostart funktionieren nur im Bundle (nicht mit `swift run`). Vor dem Start eines neuen Builds laufende Instanz beenden: `pkill -f SolidtimeBar.app`.

## Konfiguration

`.env` (Vorlage: `env.example`) mit `SOLIDTIME_URL`, `SOLIDTIME_TOKEN`, optional `SOLIDTIME_ORG_ID`. Suchreihenfolge: `$SOLIDTIMEBAR_ENV` → `~/.config/solidtimebar/.env` → Bundle-`.env` → Arbeitsverzeichnis. Ohne URL/Token zeigt die Pill `setup`.

## Gotchas

- Das Menü darf nie leer sein — ein leeres `NSMenu` öffnet macOS per Linksklick nicht.
- Laufende Time-Entries haben `end = null` und `duration = 0`.
- Time-Entries liefern kein `member_id`; beim Stoppen wird die eigene Membership-ID genutzt.
- Remote ist self-hosted (`git.example.com`, kein GitHub). Änderungen per Feature-Branch + Merge-Request.
