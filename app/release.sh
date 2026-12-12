#!/bin/sh
# Prepares a new version: sh app/release.sh 1.2.0
#
# Version numbers are MAJOR.MINOR.PATCH:
#   PATCH  bug fixes               1.2.0 -> 1.2.1
#   MINOR  new features            1.2.1 -> 1.3.0
#   MAJOR  something stops working as before, such as the settings file
#
# It dates the "Unreleased" part of CHANGELOG.md, sets the version of the app, runs the
# tests, builds the .dmg, then commits and tags. Nothing is sent: it prints the commands
# that publish the version.
set -e
cd "$(dirname "$0")/.."
VERSION=$1
stop() { echo "$1" >&2; exit 1; }
echo "$VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || stop "Usage: sh app/release.sh 1.2.0"
[ -z "$(git status --porcelain)" ] || stop "Commit or undo your changes first."
[ "$(git branch --show-current)" = main ] || stop "Switch to the main branch first."
git rev-parse -q --verify "refs/tags/v$VERSION" > /dev/null && stop "Version $VERSION already exists."
LAST=$(git tag --list 'v*' --sort=-v:refname | head -1)
[ "$(printf '%s\n' "${LAST#v}" "$VERSION" | sort -V | tail -1)" = "$VERSION" ] || stop "$VERSION is older than $LAST."
NOTES=$(awk '/^## /{on = ($0 == "## Unreleased"); next} on' CHANGELOG.md)
[ -n "$(echo "$NOTES" | tr -d '[:space:]')" ] || stop "Describe the changes under \"## Unreleased\" in CHANGELOG.md first."

sh tests/run.sh
# from here, undo the changes to these files if a step fails
trap 'git checkout -q HEAD -- CHANGELOG.md app/Info.plist windows/ClickShift.csproj; echo "Stopped, nothing was changed." >&2' EXIT
awk -v title="## $VERSION ($(date +%Y-%m-%d))" '{print} $0 == "## Unreleased" {print ""; print title}' CHANGELOG.md > CHANGELOG.new
mv CHANGELOG.new CHANGELOG.md
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $VERSION" app/Info.plist
sed -i '' "s#<Version>.*</Version>#<Version>$VERSION</Version>#" windows/ClickShift.csproj
sh app/package.sh
git commit -q -m "Version $VERSION" CHANGELOG.md app/Info.plist windows/ClickShift.csproj
git tag -a "v$VERSION" -m "Click Shift $VERSION"
trap - EXIT
echo "$NOTES" > "dist/notes-$VERSION.md"

echo
echo "Version $VERSION is ready. To publish it:"
echo "  git push origin main v$VERSION"
echo "  gh release create v$VERSION dist/Click-Shift-$VERSION.dmg --title \"Click Shift $VERSION\" --notes-file dist/notes-$VERSION.md"
