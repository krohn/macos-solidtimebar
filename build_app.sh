#!/bin/bash
# Baut SolidtimeBar.app mit py2app und installiert sie nach /Applications.
#
# Nutzung:
#   ./build_app.sh            bauen + nach /Applications installieren + starten
#   ./build_app.sh --build    nur bauen (Ergebnis: dist/SolidtimeBar.app)
#
# Nach jeder Code-Änderung in solidtimebar.py neu ausführen – py2app erzeugt
# ein statisches Bundle, das sich nicht automatisch aktualisiert.
set -euo pipefail
cd "$(dirname "$0")"

PY=.venv/bin/python

# Die globale ~/.config/pip/pip.conf setzt "user = true"; das bricht Builds im
# venv. Für diesen Prozess abschalten.
export PIP_USER=0

echo "==> Baue Bundle mit py2app ..."
rm -rf build dist
"$PY" setup.py py2app >/dev/null

if [ "${1:-}" = "--build" ]; then
    echo "==> Fertig: dist/SolidtimeBar.app"
    exit 0
fi

echo "==> Beende laufende Instanz ..."
pkill -f "/Applications/SolidtimeBar.app" 2>/dev/null || true
sleep 1

echo "==> Installiere nach /Applications ..."
ditto dist/SolidtimeBar.app /Applications/SolidtimeBar.app

echo "==> Starte App ..."
open /Applications/SolidtimeBar.app

echo "==> Fertig. SolidtimeBar läuft aus /Applications."
