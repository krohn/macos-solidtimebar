# SolidtimeBar

Native macOS-Menubar-App (Swift/AppKit), die die heute getrackte Arbeitszeit aus [Solidtime](https://www.solidtime.io) anzeigt.

- Pill in der Menubar: Tagessumme als farbiges Segment (grün < 6:30, gelb < 7:30, sonst rot); bei laufendem Timer davor Punkt in Projektfarbe, Projektname und Zeit des Projekts heute
- Menü mit Tages-/Wochensumme, Balken mit der Verteilung der heutigen Zeit auf Projekte und allen aktiven Projekten (nach Kunde gruppiert) – Klick startet/wechselt/stoppt den Timer
- Nachfragen per Notification (Intervalle und Zeitfenster je Wochentag einstellbar), Warnungen bei erreichter Tageszeit, optional zu Beginn von Kalender-Terminen
- Offline-Modus: zeigt den letzten Stand und sendet Start/Stopp später nach

## Installieren

macOS 14+ auf Apple Silicon.

```bash
brew tap krohn/tap
brew trust krohn/tap
brew install --cask solidtimebar
```

Die App ist nicht notarisiert: Beim ersten Start einmal unter Systemeinstellungen › Datenschutz & Sicherheit „Trotzdem öffnen“ wählen.

## Selbst bauen

Xcode bzw. Command Line Tools (Swift 6).

```bash
./build_app.sh        # baut, installiert nach /Applications und startet
```

## Einrichten

Beim ersten Start in der Pill auf `setup` klicken und im Tab „Solidtime“ URL und API-Token der eigenen Instanz eintragen, „Verbindung testen“, „Speichern“. Das Token liegt im macOS-Schlüsselbund.

Autostart: im Menü „Beim Anmelden starten“ anhaken.
