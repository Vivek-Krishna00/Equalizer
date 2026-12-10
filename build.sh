#!/bin/sh
# Builds Equalizer.app (ad-hoc signed) next to this script.
#   ./build.sh            build only
#   ./build.sh install    also copy it to /Applications and open it
#   ./build.sh dmg        also make Equalizer.dmg for sharing
set -e
cd "$(dirname "$0")"
swift build -c release
APP=Equalizer.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Equalizer "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"

case "$1" in
install)
    pkill -x Equalizer 2>/dev/null || true
    sleep 1
    rm -rf /Applications/Equalizer.app
    cp -R "$APP" /Applications/
    open /Applications/Equalizer.app
    echo "Installed /Applications/Equalizer.app"
    ;;
dmg)
    STAGE=$(mktemp -d)
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f Equalizer.dmg
    hdiutil create -volname Equalizer -srcfolder "$STAGE" -ov -format UDZO Equalizer.dmg >/dev/null
    rm -rf "$STAGE"
    echo "Made Equalizer.dmg"
    ;;
esac
