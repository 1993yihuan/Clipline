#!/bin/bash
# Exercises reverse Drop-to-Hang payload parsing, security rejections, zone
# calculation, idempotent pinning, NSDraggingDestination, and empty-line wakeup.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-drop.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/DropChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/work"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.drop-checks</string>
<key>CFBundleExecutable</key><string>DropChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
BIN="$(./scripts/build-test-product.sh DropChecks)"
cp "$BIN" "$CHECK_APP/Contents/MacOS/DropChecks"
"$CHECK_APP/Contents/MacOS/DropChecks" "$CHECK_DIR/work"
