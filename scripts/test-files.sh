#!/bin/bash
# Exercises generic file classification, hanging, persistence/restore, undo,
# clipboard writing, synchronous SearchIndex matching, and custom-folder safety.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-files.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/FileChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/work"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.file-checks</string>
<key>CFBundleExecutable</key><string>FileChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
BIN="$(./scripts/build-test-product.sh FileChecks)"
cp "$BIN" "$CHECK_APP/Contents/MacOS/FileChecks"
"$CHECK_APP/Contents/MacOS/FileChecks" "$CHECK_DIR/work"
