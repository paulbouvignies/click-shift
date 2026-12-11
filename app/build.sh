#!/bin/sh
# Builds "Click Shift.app" in the project folder. It can then be moved anywhere.
# Signed with an "Apple Development" certificate when there is one: macOS then keeps the
# permissions after a new build. Without one, the app still works, but macOS asks again
# after each build.
set -e
cd "$(dirname "$0")"
APP="${APP:-../Click Shift.app}"
ARCHS="${ARCHS:-$(uname -m)}"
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
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 0)
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
cp AppIcon.icns ui.html strings.json ../fonts/*.ttf ../fonts/OFL.txt "$APP/Contents/Resources/"
# the reason shown by macOS in the Bluetooth question, in each language
for LANGUAGE in $(sed -n 's/^  "\([a-z]*\)": {$/\1/p' strings.json); do
  mkdir "$APP/Contents/Resources/$LANGUAGE.lproj"
  printf '"NSBluetoothAlwaysUsageDescription" = "%s";\n' "$(plutil -extract "$LANGUAGE.bluetooth_reason" raw strings.json)" \
    > "$APP/Contents/Resources/$LANGUAGE.lproj/InfoPlist.strings"
done
for ARCH in $ARCHS; do
  swiftc -O -target "$ARCH-apple-macosx14.0" *.swift -o "$APP/Contents/MacOS/ClickShift-$ARCH"
done
lipo -create "$APP/Contents/MacOS/ClickShift-"* -output "$APP/Contents/MacOS/ClickShift"
rm "$APP/Contents/MacOS/ClickShift-"*
codesign --force --sign "$IDENTITY" "$APP"
