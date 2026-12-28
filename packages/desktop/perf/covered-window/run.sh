#!/usr/bin/env bash
# Covered-window check for #76343 on macOS. Records, side by side, for N seconds:
#   windows.csv     each app window's onscreen flag, order and how much of it is covered (covered_log.swift)
#   gpu.txt         powermetrics per-process GPU time for the app and WindowServer (needs sudo)
#   env.txt         macOS version, chip, power, Reduce motion setting
#   trace.trace     optional 15 s Metal System Trace (--trace), attached to the app
#
#   perf/covered-window/run.sh [--seconds 300] [--bundle ai.opencode.desktop] [--proc OpenCode] [--trace] [--out DIR]
#   perf/covered-window/run.sh --watch [--hours 8] ...    soak: see soak.sh (captures only when busy while covered)
#
# Before: open two OpenCode windows, then put an opaque window (a browser) over both at the same
# size and position, and do not touch the machine. Run on battery or charger, but say which.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SECONDS_TOTAL=300; BUNDLE=ai.opencode.desktop; TRACE=0; OUT=""; PROC=OpenCode
while [ $# -gt 0 ]; do
  case "$1" in
    --seconds) SECONDS_TOTAL=$2; shift 2 ;;
    --bundle) BUNDLE=$2; shift 2 ;;
    --trace) TRACE=1; shift ;;
    --proc) PROC=$2; shift 2 ;;
    --watch) shift; exec "$HERE/soak.sh" "$@" ;;   # hours-long soak: captures only when the app is busy while covered
    --out) OUT=$2; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
OUT=${OUT:-"$HOME/covered-window-$(date +%Y%m%d-%H%M%S)"}
mkdir -p "$OUT"

{
  date; sw_vers; sysctl -n machdep.cpu.brand_string; uname -m
  pmset -g batt | head -2
  echo "reduceMotion (universalaccess): $(defaults read com.apple.universalaccess reduceMotion 2>&1)"
  echo "bundle: $BUNDLE"; pgrep -il opencode || true   # names only: command lines can hold server URLs or passwords
  system_profiler SPDisplaysDataType | grep -E 'Resolution|Display Type|Main Display' || true
} > "$OUT/env.txt" 2>&1

PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT

swift "$HERE/covered_log.swift" --bundle "$BUNDLE" --seconds "$SECONDS_TOTAL" > "$OUT/windows.csv" &
PIDS+=($!)

echo "powermetrics needs sudo; enter your password if asked."
sudo -v
sudo powermetrics -i 1000 -n "$SECONDS_TOTAL" --samplers tasks,gpu_power --show-process-gpu --show-process-coalition \
  2>/dev/null | grep -iE 'Sampled system activity|^ai\.opencode|opencode|WindowServer|GPU Power' > "$OUT/gpu.txt" &
PIDS+=($!)

if [ "$TRACE" = 1 ]; then
  GUI=$(pgrep -x "$PROC" | head -1 || true)
  if [ -n "$GUI" ]; then
    sleep 5
    xcrun xctrace record --template 'Metal System Trace' --attach "$GUI" --time-limit 15s --output "$OUT/trace.trace" || true
  else
    echo "no process named $PROC found for --trace (pass --proc <name>)" >&2
  fi
fi

echo "recording for $SECONDS_TOTAL s into $OUT ..."
wait
echo "done: $OUT"
echo
echo "windows.csv summary (seconds by cover state; both windows fully covered means every row is >= 95):"
awk -F, 'NR>1 && $2!=0 && $14>=0 { n++; if ($14>=95) c++ } END { printf "  window-rows: %d, fully covered by opaque windows: %d\n", n, c }' "$OUT/windows.csv" || true
TGZ="$OUT.tgz"
tar czf "$TGZ" -C "$(dirname "$OUT")" --exclude='trace.trace' "$(basename "$OUT")"
echo "Share this file (no window titles, command lines or traces inside): $TGZ"
if [ "$TRACE" = 1 ]; then echo "The Metal trace is NOT in the .tgz (about 150 MB); share $OUT/trace.trace separately if asked."; fi
echo "Look at windows.csv (covered_opaque_pct near 100 while gpu.txt shows OpenCode busy = covered but drawing)."
