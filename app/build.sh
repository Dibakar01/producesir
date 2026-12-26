#!/bin/sh
# Builds app/build/produceSir.app. Signed locally ("ad hoc") so macOS can ask for the microphone; no Apple account is used.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/produceSir.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/producesir "$APP/Contents/MacOS/producesir"
cp Info.plist "$APP/Contents/Info.plist"
# Sir: the mascot for inside the app, and the app icon made from the same drawing with macOS's own tools.
mkdir -p "$APP/Contents/Resources" build/icon.iconset
cp ../assets/mascot.svg "$APP/Contents/Resources/mascot.svg"
cp ../assets/ableton-settings.svg "$APP/Contents/Resources/ableton-settings.svg"
for size in 16 32 128 256 512; do
  sips -s format png -z $size $size ../assets/icon.svg --out build/icon.iconset/icon_${size}x${size}.png >/dev/null
  sips -s format png -z $((size * 2)) $((size * 2)) ../assets/icon.svg --out build/icon.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
# Where the server lives, until the installer bundles it (Milestone 4).
/usr/libexec/PlistBuddy -c "Add :ProduceSirRoot string $(cd .. && pwd)" "$APP/Contents/Info.plist"
# A local signature that covers the whole bundle. Without it macOS will not show the microphone prompt.
codesign --force --sign - --identifier com.producesir.app "$APP"
echo "Built $APP"
