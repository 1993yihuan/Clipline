#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

ROUNDS="${1:-7}"
BENCH_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tendedero-bench.XXXXXX")"
trap 'rm -rf "$BENCH_DIR"' EXIT

export HOME="$BENCH_DIR/home"
export CFFIXED_USER_HOME="$BENCH_DIR/home"
mkdir -p "$HOME/Library/Caches" "$HOME/Library/Application Support" "$BENCH_DIR/work"

# Build Release binary with same SDK fallback logic as build-app.sh
if [ -z "${SDKROOT:-}" ]; then
  BUILD_LOG="$(mktemp)"
  if ! swift build -c release -Xswiftc -enable-testing --product PerfBench >"$BUILD_LOG" 2>&1; then
    cat "$BUILD_LOG" >&2
    if grep -qiE "macro|plugin|SwiftUIMacros" "$BUILD_LOG"; then
      FALLBACK="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
      rm -f "$BUILD_LOG"
      if [ -z "$FALLBACK" ]; then exit 1; fi
      echo "Retrying with $FALLBACK" >&2
      export SDKROOT="$FALLBACK"
    else
      rm -f "$BUILD_LOG"
      exit 1
    fi
  else
    rm -f "$BUILD_LOG"
  fi
fi
if [ -n "${SDKROOT:-}" ]; then
  swift build -c release -Xswiftc -enable-testing --product PerfBench >&2
fi
BIN="$(swift build -c release --show-bin-path)/PerfBench"

APP="$BENCH_DIR/PerfBench.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PerfBench"
cp -R Sources/Tendedero/Resources/en.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tendedero.perf-bench</string>
<key>CFBundleExecutable</key><string>PerfBench</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
EXEC="$APP/Contents/MacOS/PerfBench"

echo "=== Environment ==="
uptime
echo "cores=$(sysctl -n hw.ncpu) physical=$(sysctl -n hw.physicalcpu) cpu=$(sysctl -n machdep.cpu.brand_string)"

echo "=== Setup ==="
"$EXEC" --setup "$BENCH_DIR/work"

echo "=== Restore Cold vs Warm (alternating $ROUNDS rounds each) ==="
COLD_SYNC=()
COLD_TOTAL=()
WARM_SYNC=()
WARM_TOTAL=()

for r in $(seq 1 "$ROUNDS"); do
  OUT_COLD="$("$EXEC" --restore-cold "$BENCH_DIR/work")"
  echo "round=$r $OUT_COLD"
  COLD_SYNC+=("$(echo "$OUT_COLD" | sed -n 's/.*sync_ms=\([0-9.]*\).*/\1/p')")
  COLD_TOTAL+=("$(echo "$OUT_COLD" | sed -n 's/.*total_ms=\([0-9.]*\).*/\1/p')")

  OUT_WARM="$("$EXEC" --restore-warm "$BENCH_DIR/work")"
  echo "round=$r $OUT_WARM"
  WARM_SYNC+=("$(echo "$OUT_WARM" | sed -n 's/.*sync_ms=\([0-9.]*\).*/\1/p')")
  WARM_TOTAL+=("$(echo "$OUT_WARM" | sed -n 's/.*total_ms=\([0-9.]*\).*/\1/p')")
done

python3 - "${COLD_SYNC[*]}" "${COLD_TOTAL[*]}" "${WARM_SYNC[*]}" "${WARM_TOTAL[*]}" <<'PY'
import sys, statistics
def stats(name, raw):
    vals = [float(x) for x in raw.split() if x]
    print(f"METRIC {name}: p50={statistics.median(vals):.3f} ms (min={min(vals):.3f}, max={max(vals):.3f})")
stats("restore_cold_sync", sys.argv[1])
stats("restore_cold_total", sys.argv[2])
stats("restore_warm_sync", sys.argv[3])
stats("restore_warm_total", sys.argv[4])
PY

echo "=== In-Process Suite ($ROUNDS rounds) ==="
"$EXEC" --suite "$BENCH_DIR/work" "$ROUNDS"

echo "=== Invariant Verification ==="
"$EXEC" --verify "$BENCH_DIR/work"
