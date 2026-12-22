#!/bin/bash
# Self-tests for scripts/check-hygiene.sh using isolated temp fixtures.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-hygiene-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

checks=0
failures=0

record() {
  local name="$1" ok="$2" detail="${3:-}"
  checks=$((checks + 1))
  if [ "$ok" = "1" ]; then
    printf 'PASS %d: %s%s\n' "$checks" "$name" "${detail:+ — $detail}"
  else
    printf 'FAIL %d: %s%s\n' "$checks" "$name" "${detail:+ — $detail}" >&2
    failures=$((failures + 1))
  fi
}

make_fixture() {
  local dir="$1"
  mkdir -p "$dir/Sources/Tendedero" "$dir/Tests/Selection" "$dir/scripts" "$dir/.github/workflows" "$dir/docs/i18n"
  printf 'struct Placeholder {}\n' > "$dir/Sources/Tendedero/Line.swift"
  printf 'struct Harness { func place() { panel.placeOnScreen(s) } }\n' > "$dir/Tests/Selection/SelectionPanelHarness.swift"
  printf 'struct TestCase {}\n' > "$dir/Tests/Selection/SelectionChecksMain.swift"
  printf 'See `Line.swift`.\n' > "$dir/README.md"
  printf '参见 `Line.swift`。\n' > "$dir/docs/i18n/README.zh-Hans.md"
  printf '#!/bin/bash\n./scripts/test-sample.sh\n' > "$dir/scripts/test-all.sh"
  printf '#!/bin/bash\necho ok\n' > "$dir/scripts/test-sample.sh"
  printf 'steps:\n  - run: ./scripts/test-all.sh\n  - run: ./scripts/verify-artifacts.sh\n' > "$dir/.github/workflows/ci.yml"
  printf 'steps:\n  - run: ./scripts/test-all.sh\n  - run: ./scripts/verify-artifacts.sh --expected-version 1.0.0\n' > "$dir/.github/workflows/release.yml"
}

run_hygiene() {
  local dir="$1"
  TENDEDERO_ROOT="$dir" \
  TENDEDERO_SOURCES_DIR="$dir/Sources" \
  TENDEDERO_TESTS_DIR="$dir/Tests" \
  TENDEDERO_SCRIPTS_DIR="$dir/scripts" \
  TENDEDERO_WORKFLOWS_DIR="$dir/.github/workflows" \
  TENDEDERO_README_PATH="$dir/README.md" \
  TENDEDERO_README_ZH_PATH="$dir/docs/i18n/README.zh-Hans.md" \
    "$ROOT/scripts/check-hygiene.sh"
}

expect_reject() {
  local name="$1" dir="$2" pattern="$3"
  local code out
  set +e
  out="$(run_hygiene "$dir" 2>&1)"
  code=$?
  set -e
  if [ "$code" -eq 2 ] && printf '%s\n' "$out" | grep -Fq -- "$pattern"; then
    record "$name" 1 "$pattern"
  else
    record "$name" 0 "exit=${code}, output=${out}"
  fi
}

# 1. Real repository passes.
if live_out="$("$ROOT/scripts/check-hygiene.sh" 2>&1)"; then
  record "Live repository passes hygiene checks" 1 "$live_out"
else
  record "Live repository passes hygiene checks" 0 "$live_out"
fi

# 2. Clean synthetic fixture passes without warnings.
f_clean="$WORK/clean"
make_fixture "$f_clean"
set +e
clean_out="$(run_hygiene "$f_clean" 2>&1)"
clean_code=$?
set -e
if [ "$clean_code" -eq 0 ] && ! printf '%s\n' "$clean_out" | grep -Fq 'Hygiene warning:'; then
  record "Clean fixture passes without warnings" 1 "$clean_out"
else
  record "Clean fixture passes without warnings" 0 "exit=${clean_code}, output=${clean_out}"
fi

# 3. Deleted swift file referenced in README -> rejected.
f_readme="$WORK/stale-readme"
make_fixture "$f_readme"
printf 'See `Line.swift` and `Line+Reorder.swift`.\n' > "$f_readme/README.md"
expect_reject "README referencing missing Line+Reorder.swift is rejected" "$f_readme" "Line+Reorder.swift"

# 4. New Swift file > 800 lines -> rejected.
f_big="$WORK/oversized-new"
make_fixture "$f_big"
awk 'BEGIN { for (i=1; i<=805; i++) print "// line " i }' > "$f_big/Sources/Tendedero/NewBloat.swift"
expect_reject "New Swift file > 800 lines is rejected" "$f_big" "Sources/Tendedero/NewBloat.swift has 805 lines"

# 5. Grandfathered legacy file exceeding frozen ceiling -> rejected.
f_ratchet="$WORK/legacy-ratchet"
make_fixture "$f_ratchet"
awk 'BEGIN { for (i=1; i<=825; i++) print "// line " i }' > "$f_ratchet/Sources/Tendedero/AppDelegate.swift"
expect_reject "Grandfathered AppDelegate.swift growing past 822 lines is rejected" "$f_ratchet" "exceeding grandfathered ratchet ceiling 822"

# 6. File between 751 and 800 lines -> passes with warning.
f_warn="$WORK/warn-lines"
make_fixture "$f_warn"
awk 'BEGIN { for (i=1; i<=760; i++) print "// line " i }' > "$f_warn/Sources/Tendedero/NearLimit.swift"
set +e
warn_out="$(run_hygiene "$f_warn" 2>&1)"
warn_code=$?
set -e
if [ "$warn_code" -eq 0 ] && printf '%s\n' "$warn_out" | grep -Fq 'Hygiene warning: Sources/Tendedero/NearLimit.swift has 760 lines'; then
  record "760-line file emits non-fatal warning" 1 "warning emitted"
else
  record "760-line file emits non-fatal warning" 0 "exit=${warn_code}, output=${warn_out}"
fi

# 7. Unregistered scripts/test-*.sh -> rejected.
f_unreg="$WORK/unregistered-test"
make_fixture "$f_unreg"
printf '#!/bin/bash\necho hi\n' > "$f_unreg/scripts/test-orphan.sh"
expect_reject "Unregistered scripts/test-orphan.sh is rejected" "$f_unreg" "scripts/test-orphan.sh is not invoked by scripts/test-all.sh"

# 8. Workflow missing shared entry or inlining hdiutil attach -> rejected.
f_wf="$WORK/duplicated-workflow"
make_fixture "$f_wf"
printf 'steps:\n  - run: ./scripts/test-sample.sh\n  - run: hdiutil attach foo.dmg\n' > "$f_wf/.github/workflows/ci.yml"
expect_reject "Workflow duplicating test/DMG logic is rejected" "$f_wf" "must invoke ./scripts/test-all.sh"

# 9. Raw placeOnScreen in Tests/Selection outside SelectionPanelHarness.swift -> rejected.
f_panel="$WORK/raw-place-on-screen"
make_fixture "$f_panel"
printf 'func bad() { delegate.panel.placeOnScreen(NSScreen.main!) }\n' > "$f_panel/Tests/Selection/SelectionChecks+Bad.swift"
expect_reject "Direct placeOnScreen outside SelectionPanelHarness is rejected" "$f_panel" "use SelectionPanelHarness"

if [ "$failures" -ne 0 ]; then
  echo "FAILED: ${failures}/${checks} hygiene self-tests failed" >&2
  exit 1
fi
echo "${checks} hygiene checks passed"
