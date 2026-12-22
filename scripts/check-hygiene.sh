#!/bin/bash
# Read-only code hygiene guardrail for Tendedero.
# Enforces anti-recurrence checks:
#   1. Bilingual README source-file parity: every backtick-quoted *.swift file
#      referenced in README.md and docs/i18n/README.zh-Hans.md must exist.
#   2. Single-file line-count ratchet: new/regular Swift & shell files stay <= 800
#      lines (warning > 750); grandfathered legacy files are frozen at their
#      recorded ceilings so they can shrink but never grow.
#   3. Unified test & artifact verification entrypoints: every scripts/test-*.sh
#      (except test-all.sh) is wired into scripts/test-all.sh, and ci.yml /
#      release.yml delegate to ./scripts/test-all.sh and ./scripts/verify-artifacts.sh.
#   4. Screen-width test isolation: Tests/Selection/ configures panels only via
#      SelectionPanelHarness.swift instead of raw placeOnScreen(...) calls.
#
# Exits 2 on any violation.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${TENDEDERO_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
SOURCES_DIR="${TENDEDERO_SOURCES_DIR:-$ROOT/Sources}"
TESTS_DIR="${TENDEDERO_TESTS_DIR:-$ROOT/Tests}"
SCRIPTS_DIR="${TENDEDERO_SCRIPTS_DIR:-$ROOT/scripts}"
WORKFLOWS_DIR="${TENDEDERO_WORKFLOWS_DIR:-$ROOT/.github/workflows}"
README_PATH="${TENDEDERO_README_PATH:-$ROOT/README.md}"
README_ZH_PATH="${TENDEDERO_README_ZH_PATH:-$ROOT/docs/i18n/README.zh-Hans.md}"

DEFAULT_MAX_LINES=800
WARN_MAX_LINES=750
violations=0
warnings=0

violation() {
  echo "Hygiene violation: $1" >&2
  violations=$((violations + 1))
}

warning() {
  echo "Hygiene warning: $1" >&2
  warnings=$((warnings + 1))
}

# Grandfathered ceilings for existing oversized files (ratchet: shrink only, never grow).
legacy_line_limit() {
  case "$1" in
    Sources/Tendedero/Line.swift) echo 2047 ;;
    Sources/Tendedero/AppDelegate+RevealLoop.swift) echo 1011 ;;
    Sources/Tendedero/AppDelegate.swift) echo 822 ;;
    Tests/PerfBench/main.swift) echo 1096 ;;
    Tests/Update/main.swift) echo 1046 ;;
    Tests/Settings/main.swift) echo 928 ;;
    *) echo "$DEFAULT_MAX_LINES" ;;
  esac
}

# 1. Verify every backtick-quoted *.swift reference in bilingual READMEs exists.
check_readme_swift_refs() {
  local doc="$1"
  local label="$2"
  [ -f "$doc" ] || { violation "Missing documentation file: ${label}"; return; }

  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    if [[ "$ref" == *"*"* ]]; then
      if [[ "$ref" == */* ]]; then
        if ! compgen -G "$ROOT/$ref" >/dev/null; then
          violation "${label} references '${ref}', which matches no files"
        fi
      else
        if ! compgen -G "$SOURCES_DIR/Tendedero/$ref" >/dev/null; then
          violation "${label} references '${ref}', which matches no files in Sources/Tendedero/"
        fi
      fi
    elif [[ "$ref" == scripts/* ]]; then
      local base="${ref#scripts/}"
      if [ ! -f "$SCRIPTS_DIR/$base" ]; then
        violation "${label} references missing script '${ref}'"
      fi
    elif [[ "$ref" == Sources/* ]]; then
      local rel_src="${ref#Sources/}"
      if [ ! -f "$SOURCES_DIR/$rel_src" ]; then
        violation "${label} references missing source file '${ref}'"
      fi
    elif [[ "$ref" == */* ]]; then
      if [ ! -f "$ROOT/$ref" ]; then
        violation "${label} references missing file '${ref}'"
      fi
    else
      if [ ! -f "$SOURCES_DIR/Tendedero/$ref" ]; then
        violation "${label} references missing source file 'Sources/Tendedero/${ref}'"
      fi
    fi
  done < <(python3 - "$doc" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
seen = set()
for match in re.findall(r'`([^`\n]+?\.swift)`', text):
    ref = match.strip()
    if " " in ref:
        # Handle invocations like `swift scripts/check-strings.swift`
        ref = ref.split()[-1]
    if ref not in seen:
        seen.add(ref)
        print(ref)
PY
  )
}

check_readme_swift_refs "$README_PATH" "README.md"
check_readme_swift_refs "$README_ZH_PATH" "docs/i18n/README.zh-Hans.md"

# 2. Check single-file line-count ratchet across Sources/, Tests/, and scripts/.
checked_swift=0
checked_scripts=0

check_tree_sizes() {
  local dir="$1" prefix="$2" kind="$3"
  shift 3
  [ -d "$dir" ] || return 0
  local files=()
  while IFS= read -r -d '' f; do
    files+=("$f")
  done < <(find "$dir" -type f \( "$@" \) -print0 | sort -z)
  local count="${#files[@]}"
  [ "$count" -gt 0 ] || return 0

  if [ "$kind" = "swift" ]; then
    checked_swift=$((checked_swift + count))
  else
    checked_scripts=$((checked_scripts + count))
  fi

  local idx=0
  while IFS= read -r row; do
    idx=$((idx + 1))
    if [ "$count" -gt 1 ] && [ "$idx" -gt "$count" ]; then
      break
    fi
    local trimmed="${row#"${row%%[![:space:]]*}"}"
    local lines="${trimmed%%[[:space:]]*}"
    local file="${files[$((idx - 1))]}"
    local rel="${prefix}/${file#"$dir"/}"
    local limit
    limit="$(legacy_line_limit "$rel")"
    if [ "$lines" -gt "$limit" ]; then
      if [ "$limit" -gt "$DEFAULT_MAX_LINES" ]; then
        violation "${rel} has ${lines} lines, exceeding grandfathered ratchet ceiling ${limit} (shrink or split instead of growing)"
      else
        violation "${rel} has ${lines} lines, exceeding limit ${DEFAULT_MAX_LINES} (split into smaller modules)"
      fi
    elif [ "$limit" -eq "$DEFAULT_MAX_LINES" ] && [ "$lines" -gt "$WARN_MAX_LINES" ]; then
      warning "${rel} has ${lines} lines (approaching ${DEFAULT_MAX_LINES}-line limit; consider splitting)"
    fi
  done < <(wc -l "${files[@]}")
}

check_tree_sizes "$SOURCES_DIR" "Sources" "swift" -name '*.swift'
check_tree_sizes "$TESTS_DIR" "Tests" "swift" -name '*.swift'
check_tree_sizes "$SCRIPTS_DIR" "scripts" "script" -name '*.sh' -o -name '*.py' -o -name '*.swift'

# 3. Verify every scripts/test-*.sh (except test-all.sh) is registered in scripts/test-all.sh,
#    and CI/Release workflows delegate to ./scripts/test-all.sh and ./scripts/verify-artifacts.sh.
TEST_ALL_SCRIPT="$SCRIPTS_DIR/test-all.sh"
if [ ! -f "$TEST_ALL_SCRIPT" ]; then
  violation "Missing unified test runner scripts/test-all.sh"
else
  while IFS= read -r -d '' script_file; do
    base="$(basename "$script_file")"
    [ "$base" = "test-all.sh" ] && continue
    if ! grep -Fq -- "./scripts/${base}" "$TEST_ALL_SCRIPT"; then
      violation "scripts/${base} is not invoked by scripts/test-all.sh"
    fi
  done < <(find "$SCRIPTS_DIR" -maxdepth 1 -type f -name 'test-*.sh' -print0 | sort -z)
fi

for wf_name in ci.yml release.yml; do
  wf_file="$WORKFLOWS_DIR/$wf_name"
  [ -f "$wf_file" ] || continue
  if ! grep -Fq -- './scripts/test-all.sh' "$wf_file"; then
    violation ".github/workflows/${wf_name} must invoke ./scripts/test-all.sh instead of duplicating test script lists"
  fi
  if ! grep -Fq -- './scripts/verify-artifacts.sh' "$wf_file"; then
    violation ".github/workflows/${wf_name} must invoke ./scripts/verify-artifacts.sh instead of duplicating artifact checks"
  fi
  if grep -Fq -- 'hdiutil attach' "$wf_file"; then
    violation ".github/workflows/${wf_name} must not inline 'hdiutil attach'; keep DMG verification in scripts/verify-artifacts.sh"
  fi
done

# 4. Enforce fixed-width panel harness usage in Tests/Selection/.
if [ -d "$TESTS_DIR/Selection" ]; then
  while IFS= read -r -d '' sel_file; do
    base="$(basename "$sel_file")"
    [ "$base" = "SelectionPanelHarness.swift" ] && continue
    if awk 'BEGIN { found = 0 } { sub(/\/\/.*$/, ""); if ($0 ~ /placeOnScreen[[:space:]]*\(/) { found = 1; exit } } END { exit (found ? 0 : 1) }' "$sel_file"; then
      violation "Tests/Selection/${base} calls placeOnScreen(...) directly; use SelectionPanelHarness with an explicit panelWidth to isolate from host screen width"
    fi
  done < <(find "$TESTS_DIR/Selection" -maxdepth 1 -type f -name '*.swift' -print0 | sort -z)
fi

if [ "$violations" -gt 0 ]; then
  exit 2
fi

warn_suffix=""
if [ "$warnings" -gt 0 ]; then
  warn_suffix=" (${warnings} line-count warning(s) > ${WARN_MAX_LINES})"
fi
echo "OK hygiene: ${checked_swift} Swift files + ${checked_scripts} scripts checked (README refs, line-count ratchet, CI/Release single-entry, Selection harness clean)${warn_suffix}"
