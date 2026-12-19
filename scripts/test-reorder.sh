#!/bin/bash
# Exercises card drag-to-reorder state machine, zone isolation, hysteresis,
# undo/persistence, scrolling visibility limits, and GrabView mouse routing.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-reorder.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/ReorderChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/files"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.reorder-checks</string>
<key>CFBundleExecutable</key><string>ReorderChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
SOURCES=()
for name in CardMotion Line LineView LinePanel PeggedView GrabArea Share Markup Trim QuickLook Localization ScreenshotWatcher SearchIndex NoteSheet Held Markdown; do
    SOURCES+=("Sources/Tendedero/$name.swift")
done
swiftc -module-name Tendedero -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${SOURCES[@]}" Tests/Reorder/main.swift \
    -o "$CHECK_APP/Contents/MacOS/ReorderChecks"
"$CHECK_APP/Contents/MacOS/ReorderChecks" "$CHECK_DIR/files"
