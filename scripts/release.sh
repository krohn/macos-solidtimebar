#!/bin/bash
# Taggt die Version aus Resources/Info.plist, pusht main und den Tag nach GitHub
# (Remote „github“) und danach den Tag nach GitLab (origin). Die GitLab-CI baut
# daraufhin das DMG, veröffentlicht das GitHub-Release und aktualisiert den Cask
# im Homebrew-Tap (scripts/publish-release.sh).
#
# Vorher: CFBundleShortVersionString in Resources/Info.plist und CHANGELOG.md
# per Merge-Request auf main bringen.
set -euo pipefail
cd "$(dirname "$0")/.."

[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "Fehler: nicht auf main"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "Fehler: uncommittete Änderungen"; exit 1; }
git remote get-url github >/dev/null 2>&1 || { echo "Fehler: Remote „github“ fehlt (git remote add github https://github.com/krohn/macos-solidtimebar.git)"; exit 1; }
git fetch origin main --quiet
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "Fehler: main ≠ origin/main (git pull?)"; exit 1; }

# GitHub lehnt Commits mit privater Adresse ab (GH007). GitLab-Merge-Commits tragen
# die GitLab-Adresse: vorher auf die noreply-Adresse umschreiben.
NOREPLY="1763293+krohn@users.noreply.github.com"
git fetch github main --quiet
BAD=$(git log --format='%h %ae %ce %s' github/main..HEAD | awk -v n="$NOREPLY" '$2 != n || $3 != n')
if [ -n "$BAD" ]; then
    echo "Fehler: Commits ohne Adresse $NOREPLY (GitHub lehnt sie ab):"
    echo "$BAD"
    echo "Umschreiben: git filter-branch --env-filter mit Ersetzung über github/main..main,"
    echo "dann git push --force-with-lease origin main."
    exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
TAG="v$VERSION"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Fehler: Version $VERSION ist nicht X.Y.Z"; exit 1; }
grep -q "^## \[$VERSION\]" CHANGELOG.md || { echo "Fehler: CHANGELOG.md hat keinen Abschnitt ## [$VERSION]"; exit 1; }
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git ls-remote --tags origin | grep -q "refs/tags/$TAG$"; then
    echo "Fehler: Tag $TAG existiert schon"; exit 1
fi

git tag "$TAG"
# zuerst GitHub: das Release in der CI braucht dort Commit und Tag
git push github main "$TAG"
git push origin "$TAG"
echo "Fertig. Die GitLab-CI veröffentlicht jetzt $TAG auf GitHub und im Tap."
