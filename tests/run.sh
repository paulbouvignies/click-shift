#!/bin/sh
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
swiftc -O app/Reader.swift app/Protocol.swift app/Settings.swift app/Updates.swift app/Overlay.swift app/Game.swift app/Keys.swift app/Presses.swift tests/main.swift -o "$OUT/tests"
"$OUT/tests" fonts/Rubik-Italic.ttf
