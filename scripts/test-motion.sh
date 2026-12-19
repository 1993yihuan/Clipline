#!/bin/bash
# Exercises CardMotionEngine physics, 3D/2D sign conventions, tail waves,
# hover-stillness/suppression convergence, Reduce Motion, and HitRectsKey stability.
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-motion.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/MotionChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/files"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.motion-checks</string>
<key>CFBundleExecutable</key><string>MotionChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
SOURCES=()
for name in CardMotion Line LineView LinePanel PeggedView GrabArea Share Markup Trim QuickLook Localization ScreenshotWatcher SearchIndex NoteSheet Held Markdown; do
    SOURCES+=("Sources/Tendedero/$name.swift")
done
swiftc -module-name Tendedero -target "$(uname -m)-apple-macosx14.0" -parse-as-library "${SOURCES[@]}" Tests/Motion/main.swift \
    -o "$CHECK_APP/Contents/MacOS/MotionChecks"
"$CHECK_APP/Contents/MacOS/MotionChecks" "$CHECK_DIR/files"
