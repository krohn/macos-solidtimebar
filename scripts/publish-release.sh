#!/bin/bash
# Baut SolidtimeBar.app, packt sie als DMG, veröffentlicht sie als GitHub-Release
# und schreibt den Cask in den Homebrew-Tap. Läuft in der GitLab-CI für Tags vX.Y.Z.
set -euo pipefail
cd "$(dirname "$0")/.."

GITHUB_REPO="krohn/macos-solidtimebar"
TAP_REPO="krohn/homebrew-tap"
TAG="${CI_COMMIT_TAG:?nur in einer Tag-Pipeline}"
# Fine-grained Token mit Contents: read and write auf $GITHUB_REPO und $TAP_REPO; gh liest GH_TOKEN
export GH_TOKEN="${GITHUB_TOKEN:?CI-Variable GITHUB_TOKEN fehlt}"
VERSION="${TAG#v}"
DMG="SolidtimeBar-${VERSION}.dmg"

PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
[ "$VERSION" = "$PLIST_VERSION" ] || { echo "Fehler: Tag $TAG passt nicht zu Version $PLIST_VERSION in Info.plist"; exit 1; }

./build_app.sh --build
# keine Zugangsdaten im Bundle
if find dist/SolidtimeBar.app -name ".env*" | grep -q .; then echo "Fehler: .env im Bundle"; exit 1; fi

# DMG mit App und Verknüpfung zu /Applications
STAGING=$(mktemp -d)
ditto dist/SolidtimeBar.app "$STAGING/SolidtimeBar.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "SolidtimeBar ${VERSION}" -srcfolder "$STAGING" -format UDZO -ov "dist/$DMG"
rm -rf "$STAGING"

# Release-Notes: Abschnitt dieser Version aus CHANGELOG.md
NOTES=$(awk -v heading="## [${VERSION}]" '
  index($0, heading) == 1 { found = 1; next }
  found && /^## \[/ { exit }
  found { print }
' CHANGELOG.md)

# Der Push-Mirror hat main schon auf GitHub; fehlt der Tag dort noch, legt GitHub ihn auf demselben Commit an
gh release create "$TAG" "dist/$DMG" --repo "$GITHUB_REPO" --target "$CI_COMMIT_SHA" --title "$TAG" --notes "$NOTES"
echo "Veröffentlicht: https://github.com/${GITHUB_REPO}/releases/tag/${TAG}"

# Cask im Tap: Vorlage mit Version und Prüfsumme
SHA256=$(shasum -a 256 "dist/$DMG" | cut -d ' ' -f 1)
TAP_DIR=$(mktemp -d)
git clone --quiet --depth 1 "https://x-access-token:${GH_TOKEN}@github.com/${TAP_REPO}.git" "$TAP_DIR"
mkdir -p "$TAP_DIR/Casks"
sed -e "s/@VERSION@/${VERSION}/" -e "s/@SHA256@/${SHA256}/" \
    -e '/^# Vorlage/d' -e '/^# scripts\/publish-release.sh/d' \
    packaging/solidtimebar.rb > "$TAP_DIR/Casks/solidtimebar.rb"
git -C "$TAP_DIR" add Casks/solidtimebar.rb
git -C "$TAP_DIR" -c user.name="GitLab CI" -c user.email="noreply@${CI_SERVER_HOST}" \
    commit --quiet -m "Update solidtimebar to ${VERSION}"
git -C "$TAP_DIR" push --quiet origin HEAD
rm -rf "$TAP_DIR"
echo "Casks/solidtimebar.rb in ${TAP_REPO} auf ${VERSION} gesetzt"
