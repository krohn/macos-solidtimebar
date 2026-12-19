# SolidtimeBar

Native macOS-Menubar-App (Swift/AppKit), die die heute getrackte Arbeitszeit aus [Solidtime](https://www.solidtime.io) anzeigt.

- Pill in der Menubar: Tagessumme als farbiges Segment (grün < 6:30, gelb < 7:30, sonst rot); bei laufendem Timer davor Punkt in Projektfarbe, Projektname und Zeit des Projekts heute
- Menü mit Tages-/Wochensumme, Balken mit der Verteilung der heutigen Zeit auf Projekte und allen aktiven Projekten (nach Kunde gruppiert) – Klick startet/wechselt/stoppt den Timer
- Erinnerungen per Notification: alle 15 Min Laufzeit, im Leerlauf, und Feierabend-Nachfragen ab 6:30 / 7:30 / 7:42 / 8:00

## Voraussetzungen

macOS 14+, Xcode bzw. Command Line Tools (Swift 6).

## Einrichten

```bash
./build_app.sh        # baut, installiert nach /Applications und startet
```

Beim ersten Start in der Pill auf `setup` klicken und im Tab „Solidtime“ URL und API-Token der eigenen Instanz eintragen, „Verbindung testen“, „Speichern“. Das Token liegt im macOS-Schlüsselbund.

Autostart: im Menü „Beim Anmelden starten“ anhaken.
