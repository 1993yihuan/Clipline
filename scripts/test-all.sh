#!/bin/bash
# Single source of truth for running localization, hygiene, and all test suites.
# Shared by local checks, CI (.github/workflows/ci.yml), and Release (.github/workflows/release.yml).
set -euo pipefail
cd "$(dirname "$0")/.."

run_step() {
  local label="$1"
  shift
  echo "==> ${label}"
  "$@"
}

run_step "Localization strings" swift scripts/check-strings.swift
run_step "Code hygiene" ./scripts/check-hygiene.sh
run_step "Hygiene self-tests" ./scripts/test-hygiene.sh
run_step "Inbox checks" ./scripts/test-inbox.sh
run_step "Reveal checks" ./scripts/test-reveal.sh
run_step "Selection checks" ./scripts/test-selection.sh
run_step "Settings checks" ./scripts/test-settings.sh
run_step "Update checks" ./scripts/test-update.sh
run_step "Motion checks" ./scripts/test-motion.sh
run_step "Install checks" ./scripts/test-install.sh
run_step "Clipboard checks" ./scripts/test-clipboard.sh
run_step "File checks" ./scripts/test-files.sh
run_step "Drop checks" ./scripts/test-drop.sh
run_step "Release notes checks" ./scripts/test-release-notes.sh
