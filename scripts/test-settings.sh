#!/bin/bash
# Exercises SettingsModel, SettingsWindowController, all 5 SwiftUI pages, and
# menu bar retention without touching user defaults or screenshot settings.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-settings.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/SettingsChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cp -R Sources/Tendedero/Resources/zh-Hans.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.settings-checks</string>
<key>CFBundleExecutable</key><string>SettingsChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.3.0</string>
<key>CFBundleVersion</key><string>17</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST

SOURCES=()
for f in Sources/Tendedero/*.swift; do
    [ "$(basename "$f")" = "main.swift" ] && continue
    SOURCES+=("$f")
done

swiftc -module-name Tendedero -target "$(uname -m)-apple-macosx14.0" -parse-as-library \
    "${SOURCES[@]}" Tests/Settings/main.swift -o "$CHECK_APP/Contents/MacOS/SettingsChecks"
"$CHECK_APP/Contents/MacOS/SettingsChecks"
