#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
app="$PWD/build/BrewUpdater.app"
mkdir -p "$app/Contents/MacOS"
swiftc -module-cache-path "$PWD/build/ModuleCache" Sources/main.swift -o "$app/Contents/MacOS/BrewUpdater" -framework Cocoa
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>fi.local.BrewUpdater</string>
<key>CFBundleName</key><string>BrewUpdater</string>
<key>CFBundleExecutable</key><string>BrewUpdater</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Päivitykset suoritetaan Terminalissa.</string>
</dict></plist>
PLIST
identity="${CODE_SIGN_IDENTITY:-D3B8839543ED58527BAE5DE8EE42F4722538EDCA}"
codesign --force --sign "$identity" "$app"
echo "Valmis: $app"
