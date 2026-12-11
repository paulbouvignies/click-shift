#!/bin/sh
# Builds dist/Click-Shift-<version>.dmg, for Apple silicon and Intel Macs.
# The signature is "ad hoc": free, and without any name or email address. macOS blocks the
# first launch of a downloaded copy, see "Install" in the README.
set -e
cd "$(dirname "$0")"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
DMG="../dist/Click-Shift-$VERSION.dmg"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
APP="$OUT/Click Shift.app" ARCHS="arm64 x86_64" IDENTITY=- sh build.sh
ln -s /Applications "$OUT/Applications"
mkdir -p ../dist
rm -f "$DMG"
hdiutil create -quiet -volname "Click Shift" -srcfolder "$OUT" -format UDZO "$DMG"
echo "$DMG"
shasum -a 256 "$DMG" | cut -d" " -f1
