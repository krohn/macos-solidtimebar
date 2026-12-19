# AGENTS.md

Hinweise für Coding-Agents in diesem Repository.

## Was das ist

SolidtimeBar ist eine native macOS-Menubar-App (Swift, AppKit + SwiftUI), die die heute getrackte Arbeitszeit aus einer [Solidtime](https://www.solidtime.io)-Instanz anzeigt.

- **Pill:** links Tagessumme als Segment in Statusfarbe (grün < 6:30, gelb < 7:30, sonst rot); dahinter Chips für Favoriten, alle heute gebuchten Projekte und einen laufenden Timer ohne Projekt (Punkt in Projektfarbe, Name, Zeit heute). Klick auf Chip startet/wechselt/stoppt den Timer, sonst öffnet sich das Menü. Kunden in der Pill, Reihenfolge, Kürzel, Farbe und MDI-Icon je Kunde/Projekt, Sticky-Stufe je Projekt (Dropdown · Sticky · Super-Sticky = zusätzlich Chip in der Pill), Arbeitszeit, Update-Check und Autostart im Fenster „Einstellungen …“ (lokal in `UserDefaults`).
- **Menü (Linksklick):** Kopfbereich mit Heute/Woche, Balken mit der Verteilung der heutigen Zeit auf Projekte (Hover zeigt Name/Stunden) und laufendem Timer, Projekte nach Kunde gruppiert (Klick startet/wechselt/stoppt den Timer), „Solidtime öffnen“, „Aktualisieren“, „Einstellungen …“, „Beenden“. Ausgeblendete Projekte (keine Sticky-Stufe aktiv) fehlen im Menü (außer dem laufenden).
- **Erinnerungen:** alle 15 Min Laufzeit, im Leerlauf, Feierabend-Nachfragen ab 6:30 / 7:30 / 7:42 / 8:00.

## Sprache

Projektsprache ist **Deutsch**: UI-Strings, Kommentare, Bezeichner und Commit-Messages auf Deutsch.

## Struktur

Swift-Package ohne Xcode-Projekt (`Package.swift`, Swift 6, macOS ≥ 14):

- `Sources/SolidtimeBar/main.swift` — App-Start (`.accessory`, kein Dock-Icon)
- `Sources/SolidtimeBar/AppController.swift` — Status-Item, Menü, 60-s-Refresh, Erinnerungen
- `Sources/SolidtimeBar/SolidtimeAPI.swift` — `actor` mit API-Client und Modellen
- `Sources/SolidtimeBar/Badge.swift` — Pill-Rendering, `WorkStatus`, `NSColor(hex:)`
- `Sources/SolidtimeBar/MenuHeader.swift` — SwiftUI-Kopfbereich des Menüs
- `Sources/SolidtimeBar/Notifier.swift` — `UserNotifications`
- `Sources/SolidtimeBar/Settings.swift` — `SettingsStore` und Einstellungsfenster (SwiftUI) inkl. Autostart (`SMAppService`)
- `Sources/SolidtimeBar/Connection.swift` — Zugangsdaten (Einstellungen + Schlüsselbund), Verbindungstest
- `Sources/SolidtimeBar/Offline.swift` — Zwischenspeicher und Warteschlange für den Offline-Modus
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

Im Einstellungsfenster, Tab „Solidtime“: URL, API-Token (macOS-Schlüsselbund), Organisation; „Verbindung testen“ vor „Speichern“. Ohne URL/Token zeigt die Pill `setup`. Ohne Verbindung zeigt die App den zwischengespeicherten Stand und sendet offline ausgeführte Starts/Stopps später nach.

## Gotchas

- Das Menü darf nie leer sein — ein leeres `NSMenu` öffnet macOS per Linksklick nicht.
- Kamera-Notch: zu breite Status-Items blendet macOS aus; `layoutBadge()` verdichtet die Pill stufenweise (`Badge.Density`).
- Laufende Time-Entries haben `end = null` und `duration = 0`.
- `/time-entries` ignoriert `page` und blättert per `limit`/`offset` (`meta.total`).
- Time-Entries liefern kein `member_id`; beim Stoppen wird die eigene Membership-ID genutzt.
- Remote: GitHub (`krohn/macos-solidtimebar`). Änderungen per Feature-Branch + Pull-Request.
