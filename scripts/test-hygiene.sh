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
  mkdir -p "$dir/Sources/Tendedero" "$dir/Tests/Selection" "$dir/Tests/Update" "$dir/scripts" "$dir/.github/workflows" "$dir/docs/i18n"
  printf 'struct Placeholder {}\n' > "$dir/Sources/Tendedero/Line.swift"
  printf 'struct Harness { func place() { panel.placeOnScreen(s) } }\n' > "$dir/Tests/Selection/SelectionPanelHarness.swift"
  printf 'struct TestCase {}\n' > "$dir/Tests/Selection/SelectionChecksMain.swift"
  printf '> Forked from [alejandrobujan/tendedero](https://github.com/alejandrobujan/tendedero)\nSee `Line.swift` and `Sources/Tendedero/Resources/`.\nOriginal Tendedero name and icon are not included in MIT.\n' > "$dir/README.md"
  printf '> Forked from [alejandrobujan/tendedero](https://github.com/alejandrobujan/tendedero)\n参见 `Line.swift`。\n原项目 Tendedero 的名称与图标不在 MIT 授权范围内。\n' > "$dir/docs/i18n/README.zh-Hans.md"
  printf '# Contributing to Clipline\nUse `open build/Clipline.app`.\n' > "$dir/CONTRIBUTING.md"
  printf '#!/bin/bash\n./scripts/test-sample.sh\n' > "$dir/scripts/test-all.sh"
  printf '#!/bin/bash\necho ok\n' > "$dir/scripts/test-sample.sh"
  printf 'let title = "Clipline"\n' > "$dir/scripts/make-readme-art.swift"
  printf '#!/bin/bash\nPROFILE="${NOTARY_PROFILE:-clipline-notary}"\nCASK="$TAP_DIR/Casks/clipline.rb"\n' > "$dir/scripts/make-dmg.sh"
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
  TENDEDERO_CONTRIBUTING_PATH="$dir/CONTRIBUTING.md" \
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

# 5. Grandfathered legacy file exceeding tightened ceiling -> rejected.
f_ratchet="$WORK/legacy-ratchet"
make_fixture "$f_ratchet"
awk 'BEGIN { for (i=1; i<=995; i++) print "// line " i }' > "$f_ratchet/Tests/Update/main.swift"
expect_reject "Grandfathered Tests/Update/main.swift growing past 992 lines is rejected" "$f_ratchet" "exceeding grandfathered ratchet ceiling 992"

# 5b. AppDelegate.swift graduated from grandfathered list and is now capped at 800 lines.
f_appdel="$WORK/appdelegate-graduated"
make_fixture "$f_appdel"
awk 'BEGIN { for (i=1; i<=805; i++) print "// line " i }' > "$f_appdel/Sources/Tendedero/AppDelegate.swift"
expect_reject "AppDelegate.swift exceeding standard 800-line limit is rejected" "$f_appdel" "Sources/Tendedero/AppDelegate.swift has 805 lines, exceeding limit 800"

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

# 10. Legacy brand in artwork generator -> rejected.
f_art="$WORK/brand-art"
make_fixture "$f_art"
printf 'text("Tendedero", size: 88)\n' > "$f_art/scripts/make-readme-art.swift"
expect_reject "Legacy Tendedero brand in make-readme-art.swift is rejected" "$f_art" "make-readme-art.swift still contains legacy brand"

# 11. Legacy notary/cask names in make-dmg.sh -> rejected.
f_dmg="$WORK/brand-dmg"
make_fixture "$f_dmg"
printf '#!/bin/bash\nPROFILE="${NOTARY_PROFILE:-tendedero-notary}"\n' > "$f_dmg/scripts/make-dmg.sh"
expect_reject "Legacy tendedero-notary in make-dmg.sh is rejected" "$f_dmg" "make-dmg.sh still contains legacy Tendedero"

# 12. Stale build/Tendedero.app or unexempted brand in CONTRIBUTING.md -> rejected.
f_contrib="$WORK/brand-contributing"
make_fixture "$f_contrib"
printf '# Contributing to Tendedero\nopen build/Tendedero.app\n' > "$f_contrib/CONTRIBUTING.md"
expect_reject "Legacy brand/build command in CONTRIBUTING.md is rejected" "$f_contrib" "CONTRIBUTING.md:1: unexpected legacy brand"

if [ "$failures" -ne 0 ]; then
  echo "FAILED: ${failures}/${checks} hygiene self-tests failed" >&2
  exit 1
fi
echo "${checks} hygiene checks passed"
