#!/bin/sh
# Builds Equalizer.app (ad-hoc signed) next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=Equalizer.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Equalizer "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $APP"
