#!/bin/sh
# Builds "Click Shift.app" in the project folder. It can then be moved anywhere.
# Signed with an "Apple Development" certificate when there is one: macOS then keeps the
# permissions after a new build. Without one, the app still works, but macOS asks again
# after each build.
set -e
cd "$(dirname "$0")"
APP="../Click Shift.app"
if [ -z "$IDENTITY" ]; then
  if security find-identity -v -p codesigning | grep -q "Apple Development"; then
    IDENTITY="Apple Development"
  else
    IDENTITY="-"
  fi
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns ui.html ../fonts/*.ttf ../fonts/OFL.txt "$APP/Contents/Resources/"
swiftc -O -target "$(uname -m)-apple-macosx14.0" *.swift -o "$APP/Contents/MacOS/ClickShift"
codesign --force --sign "$IDENTITY" "$APP"
