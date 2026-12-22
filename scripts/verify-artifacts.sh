#!/bin/bash
# Verifies built universal Tendedero.app and versioned DMG artifacts.
# Shared by .github/workflows/ci.yml and .github/workflows/release.yml.
# Usage: scripts/verify-artifacts.sh [--expected-version <X.Y.Z>]
set -euo pipefail
cd "$(dirname "$0")/.."

EXPECTED_VERSION=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --expected-version)
      EXPECTED_VERSION="${2:?Missing value for --expected-version}"
      shift 2
      ;;
    *)
      echo "Usage: scripts/verify-artifacts.sh [--expected-version <X.Y.Z>]" >&2
      exit 2
      ;;
  esac
done

APP="build/Tendedero.app"
test -d "$APP"
test -s "$APP/Contents/MacOS/Tendedero"
test -s "$APP/Contents/Info.plist"

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
test -n "$APP_VERSION"
if [ -n "$EXPECTED_VERSION" ] && [ "$APP_VERSION" != "$EXPECTED_VERSION" ]; then
  echo "Error: Built app version '$APP_VERSION' does not match expected version '$EXPECTED_VERSION'" >&2
  exit 1
fi
VERSION="${EXPECTED_VERSION:-$APP_VERSION}"
VERSIONED_DMG="build/Tendedero-${VERSION}.dmg"

test -s "$VERSIONED_DMG"
test ! -e "build/Tendedero.dmg"

LIPO_OUT="$(lipo -info "$APP/Contents/MacOS/Tendedero")"
echo "$LIPO_OUT"
grep -q 'arm64' <<< "$LIPO_OUT"
grep -q 'x86_64' <<< "$LIPO_OUT"

codesign --verify --deep --strict --verbose=2 "$APP"

SHA_VERSIONED="$(shasum -a 256 "$VERSIONED_DMG" | awk '{print $1}')"
echo "SHA256 (${VERSIONED_DMG}): ${SHA_VERSIONED}"

MOUNT_DIR=""
cleanup_mount() {
  if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
    hdiutil detach -quiet "$MOUNT_DIR" || hdiutil detach -force -quiet "$MOUNT_DIR" || true
  fi
}
trap cleanup_mount EXIT

MOUNT_DIR="$(hdiutil attach -readonly -nobrowse -noverify -noautoopen "$VERSIONED_DMG" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
test -n "$MOUNT_DIR"
test -d "$MOUNT_DIR/Tendedero.app"
python3 scripts/make-dmg-dsstore.py verify "$MOUNT_DIR"

MOUNT_VER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MOUNT_DIR/Tendedero.app/Contents/Info.plist")"
echo "Mounted app version: $MOUNT_VER"
test "$MOUNT_VER" = "$VERSION"

MOUNT_LIPO="$(lipo -info "$MOUNT_DIR/Tendedero.app/Contents/MacOS/Tendedero")"
echo "$MOUNT_LIPO"
grep -q 'arm64' <<< "$MOUNT_LIPO"
grep -q 'x86_64' <<< "$MOUNT_LIPO"

codesign --verify --deep --strict --verbose=2 "$MOUNT_DIR/Tendedero.app"

detached=0
for attempt in 1 2 3; do
  if hdiutil detach -quiet "$MOUNT_DIR"; then
    detached=1
    break
  fi
  sleep 2
done
if [ "$detached" -ne 1 ]; then
  hdiutil detach -force -quiet "$MOUNT_DIR"
fi
MOUNT_DIR=""
