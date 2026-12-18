#!/bin/bash
# Baut SolidtimeBar.app (Swift) und installiert sie nach /Applications.
#
# Nutzung:
#   ./build_app.sh            bauen + nach /Applications installieren + starten
#   ./build_app.sh --build    nur bauen (Ergebnis: dist/SolidtimeBar.app)
#
# Nach jeder Code-Änderung neu ausführen – das Bundle aktualisiert sich nicht selbst.
set -euo pipefail
cd "$(dirname "$0")"

APP=dist/SolidtimeBar.app

echo "==> Kompiliere (release) ..."
swift build -c release
BIN="$(swift build -c release --show-bin-path)/SolidtimeBar"

echo "==> Baue Bundle ..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SolidtimeBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Build-Nummer = Anzahl Commits, dazu Commit-Hash (Suffix „+“ bei uncommitteten Änderungen)
BUILD="$(git rev-list --count HEAD)"
COMMIT="$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- Sources Resources Package.swift || echo +)"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :SolidtimeBarCommit string $COMMIT" "$APP/Contents/Info.plist"
cp assets/solidtime.icns "$APP/Contents/Resources/solidtime.icns"
# Die .env (mit Token!) wird ins Bundle eingebettet. Sie kann zur Laufzeit von
# ~/.config/solidtimebar/.env überschrieben werden – siehe Config.load().
if [ -f .env ]; then
    cp .env "$APP/Contents/Resources/.env"
fi
# Ad-hoc-Signatur: nötig, damit macOS Notifications für das Bundle zulässt
codesign --force --sign - "$APP"

if [ "${1:-}" = "--build" ]; then
    echo "==> Fertig: $APP"
    exit 0
fi

echo "==> Beende laufende Instanz ..."
pkill -f "/Applications/SolidtimeBar.app" 2>/dev/null || true
sleep 1

echo "==> Installiere nach /Applications ..."
rm -rf /Applications/SolidtimeBar.app
ditto "$APP" /Applications/SolidtimeBar.app

echo "==> Starte App ..."
open /Applications/SolidtimeBar.app

echo "==> Fertig. SolidtimeBar läuft aus /Applications."
