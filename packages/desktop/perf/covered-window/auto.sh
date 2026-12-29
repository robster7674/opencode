#!/usr/bin/env bash
# One-command covered-window soak for #76343 on macOS: no manual window arranging.
#   perf/covered-window/auto.sh [--hours 2] [--bundle ai.opencode.desktop.diag] [--proc opencode-desktop] [--allow-sleep] [--no-cover]
# It (1) finds the app's pids and windows, (2) puts an opaque full-screen cover window (cover.swift)
# over them, (3) re-checks until every onscreen app window reads >= 95% covered, printing the front
# windows if it cannot, then (4) runs soak.sh. The cover and the sleep inhibitor are removed on exit.
# Cmd-Tab to Terminal to read the log: Terminal then sits above the cover, which stays above the app.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUNDLE=ai.opencode.desktop; PROC=OpenCode; COVER=1; SLEEP_OK=0; PASS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) BUNDLE=$2; PASS+=(--bundle "$2"); shift 2 ;;
    --proc) PROC=$2; PASS+=(--proc "$2"); shift 2 ;;
    --no-cover) COVER=0; shift ;;          # you cover it yourself; the check below still gates the soak
    --allow-sleep) SLEEP_OK=1; shift ;;    # default: keep the display awake so only coverage varies
    *) PASS+=("$1"); shift ;;
  esac
done

PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; rm -f /tmp/covered-cover.$.bin /tmp/covered-cover.$.log; }
trap cleanup EXIT INT TERM

# coverage_min SECONDS: lowest covered_opaque_pct of the app's onscreen windows in the last second; "none" if there is none
coverage_min() {
  swift "$HERE/covered_log.swift" --bundle "$BUNDLE" --seconds "$1" --interval 1 | awk -F, '
    NR > 1 { e[NR] = $1; s[NR] = $6; p[NR] = $14; if ($1 + 0 > mx) mx = $1 + 0 }
    END { m = "none"; for (i in e) if (e[i] + 0 >= mx - 1.5 && s[i] == "true") { if (m == "none" || p[i] + 0 < m) m = p[i] + 0 } print m }'
}

echo "== 1. app and windows"
if ! pgrep -x "$PROC" >/dev/null 2>&1 && ! pgrep -f "$PROC" >/dev/null 2>&1; then
  echo "no process named $PROC is running; start the app first (bundle $BUNDLE)" >&2; exit 1
fi
pgrep -il "$PROC" || true
swift "$HERE/covered_log.swift" --bundle "$BUNDLE" --seconds 1 --interval 1 | awk -F, 'NR > 1 { print "  pid " $2 "  window " $5 "  onscreen=" $6 "  at " $9 "," $10 " size " $11 "x" $12 "  order " $13 "  covered " $14 "%" }' | sort -u
echo "== 2. front windows now"
swift "$HERE/front.swift" || true

if [ "$SLEEP_OK" = 0 ]; then caffeinate -d -i -s & PIDS+=($!); fi
sudo -v   # ask for the password now, before the cover hides the Terminal window

if [ "$COVER" = 1 ]; then
  echo "== 3. starting the cover window"
  swiftc -O "$HERE/cover.swift" -o /tmp/covered-cover.$.bin   # compiled, so killing it really closes the window
  /tmp/covered-cover.$.bin > /tmp/covered-cover.$.log 2>&1 &
  PIDS+=($!)
  for _ in $(seq 1 30); do grep -q 'cover ready' /tmp/covered-cover.$$.log 2>/dev/null && break; sleep 1; done
  grep -q 'cover ready' /tmp/covered-cover.$$.log || { echo "cover did not start:"; cat /tmp/covered-cover.$$.log; exit 1; }
  sleep 3
fi

echo "== 4. verifying coverage"
OK=0
for try in 1 2 3 4 5; do
  M=$(coverage_min 3)
  echo "  try $try: lowest covered_opaque_pct of onscreen app windows = $M"
  if [ "$M" != none ] && [ "$(printf '%.0f' "$M")" -ge 95 ]; then OK=1; break; fi
  sleep 3
done
if [ "$OK" != 1 ]; then
  echo "NOT covered. Front windows and the app's windows (send me this):" >&2
  swift "$HERE/front.swift" >&2 || true
  swift "$HERE/covered_log.swift" --bundle "$BUNDLE" --seconds 1 --interval 1 >&2 || true
  exit 1
fi
echo "covered: starting the soak. Cmd-Tab to Terminal to watch; do not click OpenCode."
"$HERE/soak.sh" "${PASS[@]}"
