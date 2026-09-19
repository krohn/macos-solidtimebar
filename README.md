# solidtime-bar

Eine kleine **macOS-Menubar-App**, die die heutige Arbeitszeit aus einer [Solidtime](https://solidtime.io)-Instanz anzeigt – farbcodiert und live aktualisiert.

Der gesamte Code steckt in einer einzigen Datei: [`solidtime_menubar.py`](solidtime_menubar.py).

## Features

- Zeigt die heute erfasste Gesamtzeit als Badge in der Menubar (z. B. `● 5:47`)
- **Farbcodierung** je nach Arbeitszeit:
  - 🟢 **Grün** – unter 6:30 h
  - 🟡 **Gelb** – 6:30 bis 7:30 h
  - 🔴 **Rot** – ab 7:30 h
- Badge-Präfix zeigt den Timer-Status: `●` bei laufendem Timer, `II` (gedimmt) wenn keiner läuft
- Menü mit heutiger Gesamtzeit, laufendem Timer, manuellem Aktualisieren und Beenden
- **Schnell-Tracking direkt aus dem Menü:** Projekte, deren Name mit `Office` oder `Remote` beginnt, erscheinen als Menüpunkte. Ein Klick startet das Tracking, ein erneuter Klick stoppt es; ein Klick auf ein anderes Projekt stoppt das laufende und startet das neue. Das aktive Projekt ist mit einem Häkchen markiert.
- macOS-Notification beim Statuswechsel (grün → gelb → rot)
- Aktualisiert automatisch alle 60 Sekunden

## Voraussetzungen

- **macOS** (nutzt `AppKit`/`Foundation`/`rumps` – läuft nicht auf Linux/Windows)
- Python 3
- Zugang zu einer Solidtime-Instanz mit API-Token

## Installation

```bash
git clone https://github.com/krohn/macos-solidtimebar.git
cd solidtime-bar

python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

## Konfiguration

Die App liest ihre Einstellungen aus einer `.env`-Datei im Projektverzeichnis. Lege sie auf Basis von [`env.example`](env.example) an:

```bash
cp env.example .env
```

Anschließend `.env` ausfüllen:

| Variable            | Pflicht | Beschreibung                                                                 |
| ------------------- | ------- | --------------------------------------------------------------------------- |
| `SOLIDTIME_URL`     | ja      | Basis-URL der Solidtime-Instanz (z. B. `https://time.example.com`)             |
| `SOLIDTIME_TOKEN`   | ja      | Persönlicher API-Bearer-Token                                                |
| `SOLIDTIME_ORG_ID`  | nein    | Organisations-ID; wird sonst automatisch über die API ermittelt             |

> Fehlt URL oder Token, zeigt das Badge `setup`.

## Verwenden

```bash
python3 solidtime_menubar.py
```

Das Badge erscheint oben rechts in der Menubar. Über den Menüpunkt **„Beenden"** wird die App geschlossen.

## Konfiguration im Code

Einige Werte sind fest oben in `solidtime_menubar.py` hinterlegt (nicht per `.env` konfigurierbar):

- `REFRESH_SECONDS = 60` – Aktualisierungsintervall
- `THRESHOLD_GREEN` / `THRESHOLD_YELLOW` – Farbschwellen (6:30 h bzw. 7:30 h)
- `PROJECT_PREFIXES = ("Office", "Remote")` – Namenspräfixe der Projekte, die als Schnell-Tracking-Menüpunkte erscheinen

## Entwicklung

Formatierung und Linting laufen über [ruff](https://docs.astral.sh/ruff/):

```bash
ruff format solidtime_menubar.py
ruff check solidtime_menubar.py
```

Änderungen bitte auf einem Feature-Branch entwickeln und per Merge-Request einbringen.
