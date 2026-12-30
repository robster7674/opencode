#!/usr/bin/env bash
# Harness: does what AppKit reports (NSWindow.occlusionState, which Rune reads) agree with what covered_log.swift computes,
# for each way a window can be covered? Starts probe.swift (prints its own occlusionState), covers it with cover.swift
# in several ways, and asserts both. Needs a macOS desktop session, no sudo and no permissions.
#   perf/covered-window/test.sh [--third-party]     --third-party also covers it with TextEdit's own window (CI uses this)
# Exit status 0 only if every case passes. bash 3.2 compatible.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d /tmp/covered-test.XXXXXX)
THIRD=0; [ "${1:-}" = --third-party ] && THIRD=1
PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$T"; }
trap cleanup EXIT INT TERM

for n in probe cover; do swiftc -O "$HERE/$n.swift" -o "$T/$n" || { echo "compile failed: $n"; exit 2; }; done
swiftc -O "$HERE/covered_log.swift" -o "$T/log" || { echo "compile failed: covered_log"; exit 2; }
"$T/probe" > "$T/probe.log" 2>&1 &
PROBE=$!; PIDS+=("$PROBE")
for _ in $(seq 1 20); do grep -q '^ready' "$T/probe.log" 2>/dev/null && break; sleep 1; done
grep -q '^ready' "$T/probe.log" || { echo "probe did not start"; cat "$T/probe.log"; exit 2; }
sleep 3

appkit() { tail -n 1 "$T/probe.log" | awk '{ print $2 }'; }
# opaque% and any% of the probe window as the window server sees it (last onscreen row)
logger() { "$T/log" --pid "$PROBE" --seconds 2 --interval 1 | awk -F, 'NR > 1 && $6 == "true" { o = $14; a = $15 } END { print (o == "" ? "none" : o), (a == "" ? "none" : a) }'; }

FAIL=0
# check NAME EXPECTED_APPKIT EXPECTED_OPAQUE(ge95|lt95)
check() {
  name=$1; want_state=$2; want_cov=$3
  state=$(appkit); read -r op any <<EOF
$(logger)
EOF
  if [ "$op" = none ]; then covres=none; elif [ "$(printf '%.0f' "$op")" -ge 95 ]; then covres=ge95; else covres=lt95; fi
  if [ "$state" = "$want_state" ] && [ "$covres" = "$want_cov" ]; then r=PASS; else r=FAIL; FAIL=$((FAIL + 1)); fi
  echo "$r  $name: AppKit=$state (want $want_state), logger opaque=$op% any=$any% (want $want_cov)"
}
# with_cover NAME EXPECTED_APPKIT EXPECTED_OPAQUE COVER_ARGS...
with_cover() {
  name=$1; ws=$2; wc=$3; shift 3
  "$T/cover" "$@" > "$T/cover.log" 2>&1 &
  CP=$!; PIDS+=("$CP")
  for _ in $(seq 1 15); do grep -q 'cover ready' "$T/cover.log" 2>/dev/null && break; sleep 1; done
  sleep 4
  check "$name" "$ws" "$wc"
  kill "$CP" 2>/dev/null || true; wait "$CP" 2>/dev/null || true
  sleep 3
}

check "nothing over it" visible lt95
with_cover "opaque cover, whole screen" occluded ge95
check "cover removed again" visible lt95
with_cover "translucent cover (alpha 0.5), whole screen" visible lt95 --alpha 0.5
with_cover "opaque cover over the left half only" visible lt95 --rect 0,0,300,2000
with_cover "opaque cover just larger than the window (titlebar included)" occluded ge95 --rect 140,110,320,260

if [ "$THIRD" = 1 ]; then
  open -a TextEdit; sleep 5   # TextEdit's own window (79,55 603x505 on the CI display) now sits above the probe
  check "another app's window (TextEdit) over it" occluded ge95
  pkill -x TextEdit 2>/dev/null || true
fi

if [ "$FAIL" = 0 ]; then echo "all cases passed"; else echo "$FAIL case(s) FAILED"; exit 1; fi
