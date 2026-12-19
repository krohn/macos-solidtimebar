# SolidtimeBar

Native macOS-Menubar-App (Swift/AppKit), die die heute getrackte Arbeitszeit aus [Solidtime](https://www.solidtime.io) anzeigt.

- Pill in der Menubar: Tagessumme als farbiges Segment (grün < 6:30, gelb < 7:30, sonst rot), dahinter Chips für Kunden und Lieblingsprojekte mit Icon, Kürzel und Zeit heute. Klick auf einen Kunden öffnet seine Projekte, Klick auf ein Projekt startet oder stoppt den Timer
- Hauptpanel: Tag und Woche zum Blättern, Verteilung auf Projekte oder Kunden, Wochensäulen mit Soll-Linie, alle aktiven Projekte nach Kunde gruppiert
- Sollarbeitszeit pro Woche oder je Wochentag (z. B. Di frei, Fr 8 h)
- Nachfragen per Notification (Intervalle und Zeitfenster je Wochentag), Warnungen bei erreichter Tageszeit, optional zu Beginn sowie vor und nach dem Ende von Kalender-Terminen; jede Art mit Knopf „Vorschau“
- Offline-Modus: zeigt den letzten Stand und sendet Start/Stopp später nach
- Einstellungen als JSON-Datei exportieren und importieren, z. B. für einen zweiten Mac (ohne Zugangsdaten)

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
swift test            # Unit-Tests
./build_app.sh        # baut, installiert nach /Applications und startet
```

## Einrichten

Beim ersten Start in der Pill auf `setup` klicken und im Tab „Solidtime“ URL und API-Token der eigenen Instanz eintragen, „Verbindung testen“, „Speichern“. Die URL muss mit `https://` beginnen (`http://` nur für localhost). Das Token liegt im macOS-Schlüsselbund.

Alles Weitere unter „Einstellungen …“ (⌘,), Autostart im Tab „Allgemein“ („Beim Anmelden starten“).
