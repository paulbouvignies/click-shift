#!/bin/sh
# Builds dist/windows/Click Shift.exe, on a Mac or on Windows (Git Bash). Needs the .NET 10 SDK;
# DOTNET can give its place. The program runs on 64-bit Windows 10 and 11, with nothing else to install.
set -e
cd "$(dirname "$0")/.."
OUT=dist/windows
rm -rf "$OUT"
"${DOTNET:-dotnet}" publish windows/ClickShift.csproj -c Release -o "$OUT" --nologo -v quiet
rm -f "$OUT"/*.xml
ls -l "$OUT"
