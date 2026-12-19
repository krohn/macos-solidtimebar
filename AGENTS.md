# AGENTS.md

Hinweise für Coding-Agents (Claude Code, Codex usw.) in diesem Repository.

## Was das ist

Native macOS-Menubar-App (Swift, AppKit + SwiftUI), die die heutige Arbeitszeit aus einer [Solidtime](https://www.solidtime.io)-Instanz anzeigt und farbcodiert (grün < 6:30, gelb < 7:30, sonst rot).

- **Pill:** links die Tagessumme als Segment in Statusfarbe. Dahinter folgen Chips, je mit Icon, Kürzel und Zeit heute:
  - ein laufender Timer ohne Projekt (Klick stoppt ihn)
  - die Kunden aus den Einstellungen
  - alle übrigen heute gebuchten Kunden (Zeiten vom Server, auch von anderen Geräten)
  - die Super-Sticky-Projekte (Klick startet oder stoppt deren Timer)
- **Panels (`NSPopover`, kein `NSMenu`):** Klick auf einen Kunden-Chip öffnet dessen Projekte zum Starten und Stoppen. Klick auf den Rest der Pill öffnet das Hauptpanel: Tag/Woche blättern, Verteilungsbalken, Wochensäulen mit Soll-Linie, laufender Timer, Kunden mit Projekten.
- **Einstellungen (⌘,):** Fenster mit Toolbar-Tabs:
  - Solidtime: URL, Token, Organisation
  - Kunden: Pill-Reihenfolge, Kürzel, Farbe, MDI-Icon
  - Projekte: Farbe, Icon, drei unabhängige Schalter (Dropdown · Sticky · Super-Sticky)
  - Arbeitszeit: pro Woche oder Sollstunden je Wochentag
  - Benachrichtigungen: Nachfragen, Zeitfenster, Warnungen
  - Meetings: Nachfragen zu Beginn, vor und nach dem Ende
  - Allgemein: Autostart, Update-Check, Einstellungen exportieren/importieren (JSON, ohne Zugangsdaten)

  Nachfragen, Warnungen und Meeting-Nachfragen haben je einen Knopf „Vorschau“. Gespeichert wird lokal in `UserDefaults`, das Token im Schlüsselbund.

macOS ≥ 14.

## Sprache

Projektsprache ist **Deutsch**: UI-Strings, Kommentare, Bezeichner und Commit-Messages auf Deutsch.

## Struktur

Swift-Package ohne Xcode-Projekt (`Package.swift`, Swift 6). Code in `Sources/SolidtimeBar/`:

- `main.swift`: App-Start (`.accessory`, kein Dock-Icon), unsichtbares Bearbeiten-Menü für ⌘C/⌘V.
- `AppController.swift`: Status-Item mit Klick-Trefferzonen, `NSPopover` für Haupt- und Kunden-Panel, 60-s-Refresh, Nachfragen und Warnungen, Meeting-Prüfung alle 15 s, Notification-Texte (`notifyRunning` usw., dieselben für die Vorschau).
- `Panel.swift`: SwiftUI-Inhalte der Popover (`MainPanel`, `ClientPanel`).
- `MenuHeader.swift`: Kopf des Hauptpanels: `HistoryModel` (Tag/Woche, Wochen-Cache, Tagessoll je Wochentag), `DistributionBar`, `WeekChart`.
- `SolidtimeAPI.swift`: `actor` mit API-Client, Modelle, Start/Stopp, Auswertung (`summarizeToday`, `groupByDay`).
- `Badge.swift`: Pill-Rendering, `WorkStatus`, `NSColor(hex:)`, `shortNames`.
- `Notifier.swift`: `UserNotifications`. Klick öffnet das Hauptpanel bzw. einen https-Link. Knopf „Timer stoppen“.
- `Settings.swift`: `SettingsStore` (`load()` liest alles aus `UserDefaults`) und Einstellungsfenster mit allen Tabs.
- `SettingsTransfer.swift`: Export und Import der Einstellungen als JSON (Tab „Allgemein“). Schlüssel und Typen stehen in `SettingsStore.transferKeys`. Eine neue Einstellung muss dort eingetragen werden.
- `Connection.swift`: Zugangsdaten (URL/Organisation in `UserDefaults`, Token im Schlüsselbund: Dienst „SolidtimeBar“, Konto = URL) und `ConnectionModel` (Test, Speichern).
- `Offline.swift`: `OfflineCache` (`~/Library/Application Support/SolidtimeBar/cache.json`) und Warteschlange `PendingAction`.
- `Meetings.swift`: `MeetingWatcher` (EventKit): Kalenderzugriff, Kalenderliste, fällige Meetings je `Moment` (Beginn, vor Ende, nach Ende).
- `MDI.swift`: Material Design Icons aus `Resources/mdi` (Font und `icons.tsv`).
- `UpdateCheck.swift`: `AppVersion` und `UpdateChecker` (neuestes GitHub-Release).

Weitere Dateien:

- `Tests/SolidtimeBarTests/`: Unit-Tests (Swift Testing) für die reine Logik.
- `Resources/Info.plist`: Bundle-Metadaten (`LSUIElement`). Mit `sed` bearbeiten, nicht mit PlistBuddy, sonst gehen Reihenfolge und Kommentare verloren.
- `build_app.sh`: baut das Bundle.
- `scripts/`: Release (siehe unten).
- `packaging/solidtimebar.rb`: Cask-Vorlage.

## Bauen, Testen, Ausführen

```bash
swift build                                           # Debug-Build
swift test                                            # Unit-Tests
./build_app.sh --build && open dist/SolidtimeBar.app  # als Bundle testen
./build_app.sh                                        # bauen, nach /Applications installieren, starten
```

- Nach jeder Code-Änderung `./build_app.sh` neu ausführen. Das Bundle aktualisiert sich nicht selbst.
- `swift run` geht auch, aber ohne Bundle-ID gibt es keine Notifications (nur stdout) und keinen Autostart.
- Ad-hoc-Signatur: Nach jedem neuen Build fragt macOS einmal nach Schlüsselbund- und Kalenderzugriff.
- Neue reine Logik (Zeitrechnung, Parsing, Auswahl) bekommt einen Test in `Tests/SolidtimeBarTests/`.

## Konfiguration

Es gibt keine `.env`. Im Tab „Solidtime“ trägt jede Person URL und API-Token ihrer Instanz ein. Ein Verbindungstest ist Pflicht vor dem Speichern. Bei mehreren Organisationen ist eine wählbar. `http://` geht nur für localhost (`Connection.isInsecure`). Fehlt URL oder Token, zeigt die Pill `setup`.

Offline-Modus:

- Nur echte Netzwerkfehler (`isOfflineError`: kein Netz, Zeitüberschreitung, Host nicht erreichbar) gelten als offline. HTTP- und Zertifikatsfehler erscheinen als Fehler.
- Offline ändert Start/Stopp lokale Einträge (`OfflineCache.localPrefix`) und reiht `PendingAction`s ein.
- Jeder Refresh sendet sie zuerst nach (`sendPending`). Ein Stopp liegt nie vor dem Start des Server-Eintrags.
- Solange Aktionen warten, laufen auch Online-Klicks über die Warteschlange.

## Gotchas

- Feste Werte: `refreshSeconds = 60` (`AppController`), Farbschwellen `thresholdGreen`/`thresholdYellow` in `WorkStatus`.
- `@Published` mit `didSet`: Einen Wert nur neu setzen, wenn er außerhalb des Bereichs liegt. Ein bedingungsloses Neusetzen läuft beim Schreiben per Key-Path endlos und führt zum Absturz (Test `begrenzenOhneRekursion`).
- Nachfragen haben Zeitfenster je Wochentag (`reminderDays`, Ende exklusiv, über Mitternacht möglich, `reminderWindowContains`). Warnungen und Meeting-Nachfragen gelten immer.
- Kamera-Notch: `layoutBadge()` wählt die dichteste `Badge.Density`, die neben die Notch passt. Zu breite Status-Items blendet macOS komplett aus.
- Laufende Time-Entries haben in Solidtime `end = null` und `duration = 0`.
- `/time-entries` ignoriert `page` und blättert per `limit`/`offset` (`meta.total`). Abfrage mit `member_id` der eigenen Membership.
- Time-Entries liefern kein `member_id`. Beim Stoppen wird die eigene Membership-ID genommen.
- `fetchProjects` liefert auch archivierte Projekte. Pill, Panels und Einstellungen nutzen nur aktive, die Balken auch archivierte (Namen, Farben).
- Projektfarben liegen in Solidtime: `updateProjectColor` (`PUT …/projects/{id}`, Pflichtfelder name, color, is_billable, client_id; Farbe `#rrggbb` klein). Lokal gibt es nur `kunde` in `projectColors` (= Kundenfarbe übernehmen).

## Git

- Remote `origin` ist ein self-hosted GitLab, `github` ist das öffentliche Repo `krohn/macos-solidtimebar`.
- Änderungen auf einem Feature-Branch entwickeln und per Merge-Request auf `main` bringen, nicht direkt auf `main`.
- Merge-Methode ist Fast-forward: lokal auf `origin/main` rebasen, dann mergen.
- GitHub lehnt Commits mit privater E-Mail-Adresse ab. `scripts/release.sh` prüft das vor dem Push.

## Release & Homebrew

1. Version in `Resources/Info.plist` (`CFBundleShortVersionString`) und Abschnitt `## [X.Y.Z]` in `CHANGELOG.md` per Merge-Request auf `main` bringen.
2. `scripts/release.sh` ausführen. Es taggt `vX.Y.Z`, pusht `main` und Tag zu `github`, dann den Tag zu `origin`.
3. Die GitLab-CI (Runner mit Tag `macos`) führt bei Tags `scripts/publish-release.sh` aus:
   - Bundle und DMG bauen
   - GitHub-Release anlegen
   - Cask im Tap `krohn/homebrew-tap` aktualisieren

   Dafür braucht die CI die Variable `GITHUB_TOKEN` (Contents: write auf beiden GitHub-Repos).

Installation für andere: `brew install --cask krohn/tap/solidtimebar`.
