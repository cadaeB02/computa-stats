#!/bin/zsh
set -eu
cd "${0:A:h}"
app="Computa Stats.app"
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 6 -O main.swift Metrics.swift More.swift -o "$app/Contents/MacOS/ComputaStats"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Computa Stats</string>
<key>CFBundleIdentifier</key><string>local.cade.ComputaStats</string>
<key>CFBundleExecutable</key><string>ComputaStats</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
mkdir -p "$app/Contents/Resources"
cp LICENSE "$app/Contents/Resources/LICENSE"
codesign --force --sign - "$app"
