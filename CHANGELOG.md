# Changelog

Alle nennenswerten Änderungen an SolidtimeBar. Format nach [Keep a Changelog](https://keepachangelog.com/de/1.1.0/).

## [Unreleased]

## [2.2.1] - 2026-12-19

### Geändert

- Tab „Allgemein“: Knopf „Vorschau“ beim Update-Check entfernt.

## [2.2.0] - 2026-12-19

### Neu

- **Einstellungen exportieren und importieren** als JSON-Datei (Tab „Allgemein“): Kunden, Projekte, Arbeitszeit, Benachrichtigungen und Meetings. URL, Organisation und API-Token sind nicht enthalten. Der Import prüft Format und Werte; fehlende Werte bleiben unverändert.

## [2.1.1] - 2026-12-19

### Sicherheit

- Unverschlüsseltes `http://` nur noch für localhost: Sonst ginge das API-Token im Klartext übers Netz.
- Fehler beim Speichern des Tokens im Schlüsselbund werden gemeldet statt still ignoriert.
- Zertifikatsfehler gelten nicht mehr als „offline“ und reihen keine Aktionen mehr still ein.
- Notifications öffnen nur noch https-Links.
- Release-CI: GitHub-Token nicht mehr in der Clone-URL, temporäre Dateien auch bei Abbruch entfernt.

### Behoben

- Möglicher Absturz beim Entfernen einer Warnung.

### Intern

- Unit-Tests (`swift test`), auch in der CI.
- Doppelten Code zusammengefasst, AGENTS.md und README aktualisiert.

## [2.1.0] - 2026-12-19

### Neu

- **Meetings:** optionale Nachfrage vor und nach dem Ende von Kalender-Terminen, Zeitabstand je 0–30 Min (Standard 5).
- **Arbeitszeit je Wochentag:** zweite Option neben der Wochenarbeitszeit, z. B. Mo und Mi 6 h, Di und Do frei, Fr 8 h. Soll-Linie je Tag in den Diagrammen.
- **Vorschau-Knopf** für jede Notification-Art: Nachfragen, Warnungen, Meetings, Update.
- **Warnungen** sortieren sich automatisch nach Uhrzeit (1 s nach der letzten Änderung).

### Behoben

- Tab „Benachrichtigungen“: doppelte Anführungszeichen und Umbrüche bei den Nachfragen, „Donnerstag“ nicht mehr getrennt.
- Absturz beim Ändern von Minutenwerten per Pfeil (Benachrichtigungen, Meetings).

## [2.0.0] - 2026-12-19

Erste öffentliche Version.

### Neu

- **Einstellungen mit Tabs:** Solidtime, Kunden, Projekte, Arbeitszeit, Benachrichtigungen, Meetings, Allgemein.
- **Eigene Solidtime-Instanz:** URL und API-Token im Tab „Solidtime“ mit Verbindungstest; das Token liegt im Schlüsselbund.
- **Offline-Modus:** zeigt den letzten Stand, Start/Stopp offline, Nachsenden bei Verbindung.
- **Tag/Woche blättern** im Hauptpanel; Kunden und Projekte zeigen den gewählten Zeitraum.
- **Arbeitszeit:** Arbeitstage, Wochenarbeitszeit, Tagessoll als rote Linie, Balken nach Projekt oder Kunde.
- **Benachrichtigungen:** Nachfrage-Intervalle, Zeitfenster je Wochentag, mehrere Warnungen.
- **Meetings (optional):** Nachfrage zu Beginn von Kalender-Terminen.
- **Kunden und Projekte:** Farben (Solidtime-Palette), MDI-Icons, Dropdown/Sticky/Super-Sticky.
- **Update-Check** über GitHub-Releases.
- **Installation per Homebrew:** `brew install --cask krohn/tap/solidtimebar`.
