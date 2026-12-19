#!/bin/bash
# Exercises ClipboardWatcher plain text, link, async RTF/HTML rich text parsing,
# deduplication, rapid-overwrite cancellation, and stop/disable cancellation.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-clipboard.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/ClipboardChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/work"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.clipboard-checks</string>
<key>CFBundleExecutable</key><string>ClipboardChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
BIN="$(./scripts/build-test-product.sh ClipboardChecks)"
cp "$BIN" "$CHECK_APP/Contents/MacOS/ClipboardChecks"
"$CHECK_APP/Contents/MacOS/ClipboardChecks" "$CHECK_DIR/work"
