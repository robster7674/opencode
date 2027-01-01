#!/usr/bin/env bash
# Tries things that might start the bad state (#76343) while the app is covered, and measures the app's GPU ms/s after each.
#   perf/covered-window/trigger.sh --bundle ai.opencode.desktop.diag --proc opencode-desktop [--measure 20] [--only hide|cover|display|saver]
# Needs sudo (powermetrics). Covers the app with cover.swift first, like auto.sh. Actions: hide/unhide the app, remove and
# restore the cover, put the display to sleep and wake it, start and stop the screen saver. These are guesses, not known triggers.
# A result above the threshold after an action is a candidate trigger: repeat it. bash 3.2 compatible.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE=ai.opencode.desktop; PROC=OpenCode; M=20; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) BUNDLE=$2; shift 2 ;;
    --proc) PROC=$2; shift 2 ;;
    --measure) M=$2; shift 2 ;;
    --only) ONLY=$2; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
T=$(mktemp -d /tmp/covered-trigger.XXXXXX); PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; pkill -x ScreenSaverEngine 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT INT TERM
PFX=${PROC:0:15}
for n in cover act covered_log; do swiftc -O "$HERE/$n.swift" -o "$T/$n" || { echo "compile failed: $n"; exit 2; }; done
sudo -v || exit 1

start_cover() { "$T/cover" > "$T/cover.log" 2>&1 & CP=$!; PIDS+=("$CP"); for _ in $(seq 1 15); do grep -q 'cover ready' "$T/cover.log" && break; sleep 1; done; sleep 3; }
stop_cover() { kill "$CP" 2>/dev/null || true; wait "$CP" 2>/dev/null || true; }
cov() { "$T/covered_log" --bundle "$BUNDLE" --seconds 2 --interval 1 | awk -F, 'NR > 1 && $6 == "true" { if (m == "" || $14 + 0 < m) m = $14 + 0 } END { print (m == "" ? "no onscreen window" : m "% covered") }'; }
# mean GPU ms/s of the app over M one-second samples: per sample the larger of its process row and its coalition row (no row counts as 0)
gpu() {
  sudo powermetrics -i 1000 -n "$M" --samplers tasks --show-process-gpu 2>/dev/null |
    awk -v p1="  $PROC " -v p2="  $PFX " -v b="$BUNDLE " 'function flush() { s += (v > 0 ? v : 0); v = 0 } /^\*\*\* Sampled/ { if (n) flush(); n++ } index($0, p1) == 1 || index($0, p2) == 1 || index($0, b) == 1 { if ($NF + 0 > v) v = $NF + 0 } END { if (n) flush(); printf "%.1f\n", (n ? s / n : 0) }'
}
measure() { sleep 3; echo "  after $1: GPU $(gpu) ms/s over $M s; $(cov)"; }
want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

start_cover
echo "baseline (covered)"; measure "start"
if want hide; then
  "$T/act" hide --bundle "$BUNDLE"; sleep 5; "$T/act" unhide --bundle "$BUNDLE"; measure "hide, 5 s, unhide"
fi
if want cover; then
  stop_cover; sleep 5; start_cover; measure "cover removed 5 s and restored"
fi
if want display; then
  pmset displaysleepnow; sleep 10; caffeinate -u -t 2; sleep 3; measure "display sleep 10 s and wake"
fi
if want saver; then
  open -a ScreenSaverEngine; sleep 10; pkill -x ScreenSaverEngine; measure "screen saver 10 s"
fi
echo "done. Anything clearly above 0 after an action is worth repeating; send this output."
