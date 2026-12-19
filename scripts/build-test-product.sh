#!/bin/bash
# Builds one SwiftPM executable product for the host architecture, reusing
# TendederoCore across all test runs, and prints its binary path.
set -euo pipefail

PRODUCT="${1:?Usage: build-test-product.sh <product>}"
if [ -z "${SDKROOT:-}" ]; then
  BUILD_LOG="$(mktemp)"
  trap 'rm -f "$BUILD_LOG"' EXIT
  if ! swift build --product "$PRODUCT" >"$BUILD_LOG" 2>&1; then
    cat "$BUILD_LOG" >&2
    if grep -qiE "macro|plugin|SwiftUIMacros" "$BUILD_LOG"; then
      FALLBACK="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
      if [ -z "$FALLBACK" ]; then exit 1; fi
      echo "Retrying with $FALLBACK" >&2
      export SDKROOT="$FALLBACK"
    else
      exit 1
    fi
  else
    cat "$BUILD_LOG" >&2
  fi
fi
if [ -n "${SDKROOT:-}" ]; then
  swift build --product "$PRODUCT" >&2
fi
echo "$(swift build --show-bin-path)/$PRODUCT"
