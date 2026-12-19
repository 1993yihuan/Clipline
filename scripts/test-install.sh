#!/bin/bash
# Exercises ApplicationsInstaller location assessment, copy/move modes,
# overwrite conflict & rollback, admin privilege escaping, detached relaunch
# helper timing, and deterministic DMG .DS_Store generation/verification.
set -euo pipefail
cd "$(dirname "$0")/.."

CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-install.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
CHECK_APP="$CHECK_DIR/InstallChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS" "$CHECK_APP/Contents/Resources" "$CHECK_DIR/work"
cp -R Sources/Tendedero/Resources/en.lproj "$CHECK_APP/Contents/Resources/"
cp -R Sources/Tendedero/Resources/zh-Hans.lproj "$CHECK_APP/Contents/Resources/"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.install-checks</string>
<key>CFBundleExecutable</key><string>InstallChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.0.2</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST

SOURCES=(
    "Sources/Tendedero/Localization.swift"
    "Sources/Tendedero/BundleOnDisk.swift"
    "Sources/Tendedero/UpdatePolicy.swift"
    "Sources/Tendedero/UpdateInstaller.swift"
    "Sources/Tendedero/UpdateHelperScript.swift"
    "Sources/Tendedero/ApplicationsInstaller.swift"
)

swiftc -module-name Tendedero -target "$(uname -m)-apple-macosx14.0" -parse-as-library \
    "${SOURCES[@]}" Tests/Install/main.swift -o "$CHECK_APP/Contents/MacOS/InstallChecks"
"$CHECK_APP/Contents/MacOS/InstallChecks" "$CHECK_DIR/work"

# Stage A: Verify headless .DS_Store layout generator and negative assertions.
DMG_STAGE="$CHECK_DIR/dmg-stage"
mkdir -p "$DMG_STAGE/Tendedero.app" "$DMG_STAGE/.background"
ln -s /Applications "$DMG_STAGE/Applications"
swift scripts/make-dmg-background.swift "$CHECK_DIR/bg1x.png" 1
swift scripts/make-dmg-background.swift "$CHECK_DIR/bg2x.png" 2
tiffutil -cathidpicheck "$CHECK_DIR/bg1x.png" "$CHECK_DIR/bg2x.png" -out "$DMG_STAGE/.background/background.tiff" >/dev/null
python3 scripts/make-dmg-dsstore.py write "$DMG_STAGE" "Tendedero"
VERIFY_OUTPUT="$(python3 scripts/make-dmg-dsstore.py verify "$DMG_STAGE")"
echo "$VERIFY_OUTPUT"
echo "$VERIFY_OUTPUT" | grep -q "vstl = b'icnv'"
python3 - <<'PY' "$DMG_STAGE/.DS_Store"
import importlib.util, sys
spec = importlib.util.spec_from_file_location("make_dmg_dsstore", "scripts/make-dmg-dsstore.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
with open(sys.argv[1], "rb") as f:
    records = mod.parse_dsstore(f.read())
assert records.get((".", "vstl")) == b"icnv", f"Expected vstl == b'icnv', got {records.get(('.', 'vstl'))!r}"
print("PASS: .DS_Store encodes vstl = b'icnv'")
PY

rm -f "$DMG_STAGE/Applications"
if python3 scripts/make-dmg-dsstore.py verify "$DMG_STAGE" >/dev/null 2>&1; then
    echo "FAIL: make-dmg-dsstore.py verify must fail when Applications symlink is missing" >&2
    exit 1
fi
echo "PASS: make-dmg-dsstore.py verify rejects missing Applications symlink"
