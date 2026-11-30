#!/bin/zsh
# Builds Petalpal.app (menu bar app) next to this script. Usage: ./build-app.sh [--open]
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=Petalpal.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS
cp .build/release/Petalpal $APP/Contents/MacOS/Petalpal
mkdir -p $APP/Contents/Resources && cp scripts/setup-kokoro.sh scripts/kokoro_server.py $APP/Contents/Resources/
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Petalpal</string>
  <key>CFBundleIdentifier</key><string>local.petalpal</string>
  <key>CFBundleExecutable</key><string>Petalpal</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Petalpal listens to your meetings to transcribe them on this Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Petalpal transcribes meetings on-device.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Petalpal hears your call audio to transcribe it.</string>
  <key>NSAppleEventsUsageDescription</key><string>Petalpal opens Terminal so you can sign in to Claude.</string>
</dict></plist>
PLIST
codesign --force --sign - $APP
echo "Built $PWD/$APP"
[[ "${1:-}" == "--open" ]] && open $APP || true
