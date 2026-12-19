#!/bin/bash
# Exercises folder switching and restoration without touching macOS preferences.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(./scripts/build-test-product.sh InboxChecks)"
"$BIN"
