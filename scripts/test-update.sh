#!/bin/bash
# Exercises update policy, reminder/skip persistence, download lifecycle,
# bundle identity checks, UpdateModel state machine, real UpdateHelperScript
# execution/rollback, and real hdiutil DMG extraction.
set -euo pipefail
cd "$(dirname "$0")/.."

CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-update.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/UpdateChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cp -R Sources/Tendedero/Resources/zh-Hans.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.update-checks</string>
<key>CFBundleExecutable</key><string>UpdateChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST

SOURCES=()
for name in Localization ApplicationsInstaller UpdatePolicy BundleOnDisk UpdateDownloadLifecycle UpdateReminderPolicy UpdateHelperScript UpdateClient UpdateInstaller UpdateModel UpdateCoordinator UpdatePromptView SettingsTheme SettingsPages SettingsRootView SettingsModel SettingsWindowController AppDelegate AppDelegate+Settings AppDelegate+Updates CardMotion GrabArea Held HotKey Inbox InboxSettings Line LinePanel LineView Markdown Markup NoteSheet PeggedView QuickLook RevealArea RevealOverlay ScreenshotWatcher SearchBar SearchIndex Share Trim Zoom ClipboardWatcher DoubleTapMonitor FullScreen CaptureFlight; do
    SOURCES+=("Sources/Tendedero/$name.swift")
done

swiftc -module-name Tendedero -target "$(uname -m)-apple-macosx14.0" -parse-as-library \
    "${SOURCES[@]}" Tests/Update/main.swift -o "$CHECK_APP/Contents/MacOS/UpdateChecks"
"$CHECK_APP/Contents/MacOS/UpdateChecks" "$CHECK_DIR"
