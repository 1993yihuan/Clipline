#!/bin/bash
# Checks where in the menu bar the line comes down from, without screens.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(./scripts/build-test-product.sh RevealChecks)"
"$BIN"
