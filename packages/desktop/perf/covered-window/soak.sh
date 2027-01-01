#!/bin/bash
# Soak mode for #76343: leave it running (hours) with the windows covered; when OpenCode's GUI process
# starts using the GPU while every window is covered, it captures a Metal System Trace, a `sample` of the
# process and the power assertions, then keeps watching. Nothing is captured while the app is quiet.
#
#   perf/covered-window/soak.sh [--hours 8] [--threshold 30] [--need 3] [--cooldown 900]
#                               [--max-captures 4] [--proc OpenCode] [--bundle ai.opencode.desktop]
#                               [--seconds N] [--out DIR]       (also: run.sh --watch ...)
#
# Needs: Xcode command line tools (swift, xctrace), sudo (powermetrics). Cover every OpenCode window with an
# opaque window first and leave the Mac alone; keep it awake (the script runs caffeinate itself).
#   --threshold  GPU ms/s of the GUI process that counts as busy (default 30; the reported bad state was 166)
#   --need       consecutive busy 2 s samples before capturing (default 3)
#   --cooldown   seconds between captures (default 900); --max-captures stops capturing after that many (traces are ~150 MB)
#   --proc       the GUI process name powermetrics lists (stock app: OpenCode)
# Bash 3.2 (the macOS default) compatible.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
HOURS=8; THRESH=30; NEED=3; COOL=900; MAXCAP=4; PROC=OpenCode; BUNDLE=ai.opencode.desktop; SECS=""; OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --hours) HOURS=$2; shift 2 ;;
    --threshold) THRESH=$2; shift 2 ;;
    --need) NEED=$2; shift 2 ;;
    --cooldown) COOL=$2; shift 2 ;;
    --max-captures) MAXCAP=$2; shift 2 ;;
    --proc) PROC=$2; shift 2 ;;
    --bundle) BUNDLE=$2; shift 2 ;;
    --seconds) SECS=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$SECS" ] || SECS=$((HOURS * 3600))
SAMPLES=$((SECS / 2 + 1))
[ -n "$OUT" ] || OUT="$HOME/covered-soak-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
EV="$OUT/events.log"
ev() { echo "$(date '+%F %T') $*" | tee -a "$EV"; }

{
  date; sw_vers; sysctl -n machdep.cpu.brand_string; uname -m
  pmset -g batt | head -2
  echo "reduceMotion (universalaccess): $(defaults read com.apple.universalaccess reduceMotion 2>&1)"
  echo "bundle: $BUNDLE proc: $PROC"; pgrep -il opencode || true
  echo "args: hours=$HOURS threshold=$THRESH need=$NEED cooldown=$COOL max-captures=$MAXCAP seconds=$SECS"
} > "$OUT/env.txt" 2>&1

echo "powermetrics needs sudo; enter your password if asked."
sudo -v || exit 1

LOGGER_PID=""
CAFF_PID=""
cleanup() {
  [ -n "$LOGGER_PID" ] && kill "$LOGGER_PID" 2>/dev/null
  [ -n "$CAFF_PID" ] && kill "$CAFF_PID" 2>/dev/null
  ev "stopped; captures: $(find "$OUT" -maxdepth 1 -name 'capture-*-state.txt' | wc -l | tr -d ' ')"
  TGZ="$OUT.tgz"
  tar czf "$TGZ" -C "$(dirname "$OUT")" --exclude='*.trace' "$(basename "$OUT")" 2>/dev/null \
    && echo "Share this (traces excluded; they are in $OUT): $TGZ"
}
CAPS=0
trap cleanup EXIT
trap 'exit 130' INT TERM

swift "$HERE/covered_log.swift" --bundle "$BUNDLE" --seconds "$SECS" > "$OUT/windows.csv" &
LOGGER_PID=$!
caffeinate -dims -t "$SECS" &
CAFF_PID=$!

# yes when the logger's last few seconds show windows of the app and all are >= 95% covered by opaque windows
covered_now() {
  if ! kill -0 "$LOGGER_PID" 2>/dev/null; then echo "no (window logger has exited)"; return; fi
  now=$(date +%s)
  tail -n 60 "$OUT/windows.csv" 2>/dev/null | awk -F, -v now="$now" '
    $1 ~ /^[0-9.]+$/ && $1 >= now - 4 && $2 != 0 && $6 == "true" { n++; if ($14 + 0 < 95) { bad++; why = why " window " $5 " " $14 "%" } }
    END { if (n > 0 && bad == 0) print "yes"; else if (n == 0) print "no (no onscreen window)"; else print "no (uncovered:" why ")" }'
}
covered_yes() { [ "$(covered_now | cut -c1-3)" = yes ]; }

capture() {
  CAPS=$((CAPS + 1))
  N=$CAPS
  GUI=$(pgrep -x "$PROC" | head -1)
  ev "CAPTURE $N: busy and covered; $PROC pid=${GUI:-none}"
  {
    echo "== time"; date
    echo "== last window rows"; tail -n 8 "$OUT/windows.csv"
    echo "== reduceMotion"; defaults read com.apple.universalaccess reduceMotion 2>&1
    echo "== power assertions"; pmset -g assertions 2>&1
    echo "== battery"; pmset -g batt 2>&1
    echo "== uptime / last wake"; uptime; pmset -g log 2>/dev/null | grep -E ' Wake | Sleep ' | tail -4
  } > "$OUT/capture-$N-state.txt" 2>&1
  if [ -n "$GUI" ]; then
    sample "$GUI" 5 -file "$OUT/capture-$N-sample.txt" > /dev/null 2>&1 || ev "sample failed (needs permission?)"
    xcrun xctrace record --template 'Metal System Trace' --attach "$GUI" --time-limit 15s \
      --output "$OUT/capture-$N.trace" > "$OUT/capture-$N-xctrace.txt" 2>&1 || ev "xctrace failed, see capture-$N-xctrace.txt"
  fi
  LASTCAP=$(date +%s)
  ev "capture $N done"
}

ev "watching $PROC for GPU >= $THRESH ms/s x$NEED while covered; $SECS s; output $OUT"
GPU=0; SEEN=0; BUSY=0; LASTCAP=0; LASTBEAT=$(date +%s); MAXGPU=0; ROWS=0
PFX=${PROC:0:15}   # the kernel keeps 15-16 characters of a process name; accept a truncated name too
sudo powermetrics -i 2000 -n "$SAMPLES" --samplers tasks,gpu_power --show-process-gpu --show-process-coalition 2>/dev/null |
while IFS= read -r line; do
  case "$line" in
    "*** Sampled system activity"*)
      if [ "$SEEN" = 1 ]; then
        # a sample just ended: evaluate it
        if awk -v g="$GPU" -v t="$THRESH" 'BEGIN { exit !(g + 0 >= t + 0) }'; then BUSY=$((BUSY + 1)); else BUSY=0; fi
        if awk -v g="$GPU" -v m="$MAXGPU" 'BEGIN { exit !(g + 0 > m + 0) }'; then MAXGPU=$GPU; fi
        if [ "$BUSY" -ge "$NEED" ]; then
          now=$(date +%s)
          if [ $((now - LASTCAP)) -ge "$COOL" ]; then
            if covered_yes; then
              if [ "$CAPS" -lt "$MAXCAP" ]; then capture; else ev "busy and covered (capture limit $MAXCAP reached), gpu=$GPU"; LASTCAP=$now; fi
            else
              ev "busy but not covered, gpu=$GPU: not captured; $(covered_now)"; LASTCAP=$now
            fi
          fi
        fi
        now=$(date +%s)
        if [ $((now - LASTBEAT)) -ge 600 ]; then
          ev "heartbeat: last gpu=$GPU ms/s, max so far=$MAXGPU, busy samples in a row=$BUSY, powermetrics rows for $PROC so far=$ROWS, covered=$(covered_now), captures=$CAPS"
          LASTBEAT=$now
        fi
      fi
      SEEN=1; GPU=0 ;;
    "  $PROC "*|"  $PFX "*|"$BUNDLE "*)
      # the indented process row and the coalition row (starts with the bundle id): GPU time can be on either
      ROWS=$((ROWS + 1))
      V=$(echo "$line" | awk '{ print $NF }')
      if awk -v v="$V" -v g="$GPU" 'BEGIN { exit !(v + 0 > g + 0) }'; then GPU=$V; fi ;;
  esac
done
ev "powermetrics ended"
