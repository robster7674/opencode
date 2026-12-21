#!/usr/bin/env bash
# Repeatable Metal System Trace experiment for the desktop app's GPU cost (macOS, Apple Silicon).
#
#   perf/gpu-trace/run.sh [--runs 3] [--order blocks|interleaved|balanced] [--out DIR] [--app "<App>.app"] [--smoke]
#
# Per run: launch the app in a sealed scratch profile against your local OpenCode server, record an
# idle trace, then record a second trace while a scripted prompt streams (`--window-script` types it
# into the composer and presses Enter). Runs are `patched` (the app as built) and `control`
# (`OPENCODE_NO_RETAIN_LARGE_DAMAGE=1`). `--order blocks` (default) does all patched runs, then all
# control runs; `interleaved` alternates them (patched first each time); `balanced` runs patched,
# control, control, patched, patched, control, ...: the only order that does not put one condition
# first or last throughout, so slow drift (heat, server load) does not line up with a condition. After the
# runs, the trace tables are exported and `analyze.py` writes `summary.md` into the output folder.
#
# `--smoke` is one short patched run (about two minutes) to check the whole chain first.
# `--watch` launches the app once with the scripted prompt after 15 s, records no trace, takes
# screenshots at +20 s and +40 s, prints the app's own log and leaves the files in the output folder:
# use it to see what the script does when a run measures nothing.
#
# Before you start: quit other apps that draw (browsers, the installed OpenCode), plug in the
# charger, leave the machine alone while it runs, keep macOS Reduce motion as you want it for every
# run (it is logged), and put the sleep/lock screen out of the way (`caffeinate` is used).
#
# Environment (all optional):
#   OC_APP           the .app to run (default: ~/Applications/OpenCode GPU Test.app)
#   OC_SERVER        server URL, with OC_PASSWORD (default: read from the local service's service.json)
#   OC_PROJECT       the directory the session opens in (default: ~/oc-gpu-scratch, made if missing)
#   OC_PROMPT        the prompt text (default: a fixed 40-line, no-tools answer)
#   OC_MODEL         text to filter the model picker by; the script picks the first match before the prompt
#                    (a fresh profile uses the server's default model, which may be unreachable)
#   SETTLE           seconds from launch to the idle trace (default 30)
#   IDLE_LEN         idle trace seconds (default 30)
#   PROMPT_AT        seconds from the first frame to typing the prompt (default 90)
#   FIRST_FRAME      assumed seconds from launch to the first frame (default 5)
#   LEAD             seconds the second trace is started before the prompt; xctrace takes about 4 s to begin recording (default 10)
#   PROMPT_LEN       second trace seconds (default 45)
#   KEEP_TRACES=1    keep the .trace bundles (about 150 MB each) after exporting
#   OC_ALLOW_BATTERY=1  run on battery power (refused by default, except with --smoke or --watch)
set -euo pipefail

RUNS=3
ORDER=blocks
SMOKE=0
WATCH=0
OUT=
APP=${OC_APP:-$HOME/Applications/OpenCode GPU Test.app}
while [ $# -gt 0 ]; do
  case "$1" in
    --runs) RUNS=$2; shift 2 ;;
    --order) ORDER=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    --app) APP=$2; shift 2 ;;
    --smoke) SMOKE=1; shift ;;
    --watch) WATCH=1; shift ;;
    -h|--help) awk 'NR > 1 && /^#/ {sub(/^# ?/, ""); print; next} NR > 1 {exit}' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$ORDER" in blocks|interleaved|balanced) ;; *) echo "--order is blocks, interleaved or balanced" >&2; exit 2 ;; esac

HERE=$(cd "$(dirname "$0")" && pwd)
SETTLE=${SETTLE:-30}
IDLE_LEN=${IDLE_LEN:-30}
PROMPT_AT=${PROMPT_AT:-90}
FIRST_FRAME=${FIRST_FRAME:-5}
LEAD=${LEAD:-10}
PROMPT_LEN=${PROMPT_LEN:-45}
if [ "$WATCH" = 1 ]; then
  RUNS=1; PROMPT_AT=15
fi
if [ "$SMOKE" = 1 ]; then
  RUNS=1; SETTLE=15; IDLE_LEN=10; PROMPT_AT=45; PROMPT_LEN=25
fi
PROJECT=${OC_PROJECT:-$HOME/oc-gpu-scratch}
MODEL=${OC_MODEL:-}
PROMPT=${OC_PROMPT:-Without using any tools, write exactly 40 numbered lines. Each line is one short sentence about a different colour.}
[ -n "$OUT" ] || OUT=$HOME/oc-gpu-trace-$(date +%Y%m%d-%H%M%S)

say() { echo "$(date '+%F %T') $*"; }
die() { echo "error: $*" >&2; exit 1; }
now() { python3 -I -c 'import time; print(f"{time.time():.3f}")'; }
sleep_until() { python3 -I -c 'import sys, time; time.sleep(max(0.0, float(sys.argv[1]) - time.time()))' "$1"; }

# --- preflight ---------------------------------------------------------------------------------
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || die "this needs an Apple Silicon Mac (uname -m: $(uname -m))"
command -v python3 > /dev/null || die "python3 is needed (Xcode command line tools)"
xcrun xctrace version > /dev/null 2>&1 || die "xcrun xctrace is not available (install Xcode)"
[ -d "$APP" ] || die "no app at $APP (build it with apps/desktop/scripts/dev.sh --release, or pass --app)"
EXE_NAME=${OC_EXE_NAME:-$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist" 2> /dev/null || echo opencode-desktop)}
[ "$(lipo -archs "$APP/Contents/MacOS/$EXE_NAME")" = arm64 ] || die "$APP is not an arm64 build"
if pgrep -x "$EXE_NAME" > /dev/null; then die "$EXE_NAME is already running: quit it first, so it neither draws nor shares load"; fi

SERVER=${OC_SERVER:-}
PASSWORD=${OC_PASSWORD:-}
if [ -z "$SERVER" ]; then
  FILE=${XDG_STATE_HOME:-$HOME/.local/state}/opencode/service.json
  [ -f "$FILE" ] || die "no local service registration at $FILE: start the background service, or set OC_SERVER and OC_PASSWORD"
  found=$(python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); print(d["url"]); print(d.get("password") or "")' "$FILE") ||
    die "cannot read a url from $FILE: set OC_SERVER and OC_PASSWORD"
  SERVER=$(printf '%s\n' "$found" | sed -n 1p)
  PASSWORD=$(printf '%s\n' "$found" | sed -n 2p)
fi
[ -n "$SERVER" ] || die "no server URL"
printf 'user = "opencode:%s"\n' "$PASSWORD" | curl -fsS -m 5 -o /dev/null -K - "${SERVER%/}/api/info" || die "the server at $SERVER does not answer /api/info with that password"

if [ ! -d "$PROJECT/.git" ]; then
  mkdir -p "$PROJECT"
  (cd "$PROJECT" && git init -q && echo "Scratch project for GPU trace runs." > README.md && git add README.md &&
    git -c user.name=gpu-trace -c user.email=gpu-trace@example.invalid commit -q -m "scratch")
fi

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
LOG=$OUT/run.log
exec > >(tee -a "$LOG") 2>&1
say "output: $OUT"
say "app: $APP ($(lipo -archs "$APP/Contents/MacOS/$EXE_NAME")), server: $SERVER, project: $PROJECT"
say "order: $ORDER, runs per condition: $RUNS, smoke: $SMOKE, model: ${MODEL:-the server default}"
say "timing: settle ${SETTLE}s, idle ${IDLE_LEN}s, prompt at ${PROMPT_AT}s after first frame (assumed ${FIRST_FRAME}s after launch), second trace starts ${LEAD}s earlier and lasts ${PROMPT_LEN}s"
say "reduce motion: $(defaults read com.apple.universalaccess reduceMotion 2> /dev/null || echo unknown), power: $(pmset -g ps | head -1), low power mode: $(pmset -g | awk '/lowpowermode/ {print $2}')"
say "display: $(system_profiler SPDisplaysDataType 2> /dev/null | awk '/Resolution/ {print; exit}' | sed 's/^ *//')"
if ! pmset -g ps | grep -q 'AC Power'; then
  [ "$SMOKE" = 1 ] || [ "$WATCH" = 1 ] || [ "${OC_ALLOW_BATTERY:-0}" = 1 ] || die "on battery power: GPU clocks differ, plug in the charger (or set OC_ALLOW_BATTERY=1)"
  say "WARNING: on battery: GPU clocks differ, plug in the charger"
fi
caffeinate -dis -w $$ &

# --- cleanup -----------------------------------------------------------------------------------
CUR_PID=
CUR_ROOT=
CUR_TRACE=
cleanup() {
  if [ -n "$CUR_TRACE" ] && kill -0 "$CUR_TRACE" 2> /dev/null; then kill -INT "$CUR_TRACE" 2> /dev/null || true; fi
  CUR_TRACE=
  if [ -n "$CUR_PID" ] && kill -0 "$CUR_PID" 2> /dev/null; then
    kill "$CUR_PID" 2> /dev/null || true
    sleep 1
    kill -9 "$CUR_PID" 2> /dev/null || true
  fi
  [ -z "$CUR_ROOT" ] || rm -rf "$CUR_ROOT"
  CUR_PID=
  CUR_ROOT=
}
trap 'cleanup; exit 130' INT TERM
trap cleanup EXIT

# --- one run -----------------------------------------------------------------------------------
trace() { # <bundle> <seconds>
  xcrun xctrace record --template 'Metal System Trace' --all-processes --time-limit "${2}s" --output "$1" > "$1.log" 2>&1
}

footprint_sample() { # <run dir> <name> <pid>
  footprint -p "$3" > "$1/fp-$2.txt" 2>&1 || true
}

run_one() { # <index> <condition>
  local idx=$1 cond=$2 dir root script pid t0 idle_at prompt_at planned late envs pattern
  dir=$OUT/$(printf 'r%02d-%s' "$idx" "$cond")
  mkdir -p "$dir"
  if pgrep -x "$EXE_NAME" > /dev/null; then die "$EXE_NAME is still running before run $idx: quit it and start again"; fi
  root=$(mktemp -d -t oc-gpu) || { echo "mktemp failed" | tee "$dir/FAILED" >&2; return 1; }
  CUR_ROOT=$root
  mkdir -p "$root/home" "$root/tmp" "$root/xdg/config/opencode" "$root/xdg/state" "$root/xdg/data" "$root/xdg/cache"
  script=$dir/window-script.json
  PROMPT="$PROMPT" PROMPT_AT="$PROMPT_AT" MODEL="$MODEL" python3 -I -c '
import json, os
at, text, model = float(os.environ["PROMPT_AT"]), os.environ["PROMPT"], os.environ["MODEL"]
every = 0.01
enter = at + 0.4 + len(text) * every + 0.6
events = [{"t": 0.5, "type": "mark", "name": "ready"}]
if model:
    events += [
        {"t": at - 8, "type": "tap", "key": "model"},
        {"t": at - 7.2, "type": "type", "text": model, "every": 0.05},
        {"t": at - 5.0, "type": "key", "name": "Enter"},
        {"t": at - 4.0, "type": "mark", "name": "model-picked"},
    ]
events += [
    {"t": at, "type": "tap", "key": "prompt"},
    {"t": at + 0.4, "type": "type", "text": text, "every": every},
    {"t": enter, "type": "key", "name": "Enter"},
    {"t": enter + 1.0, "type": "mark", "name": "sent"},
]
print(json.dumps({"events": events}, indent=2))' > "$script"
  [ -s "$script" ] || { echo "could not write the window script" | tee "$dir/FAILED" >&2; cleanup; return 1; }

  # Everything the app writes is under the scratch root, as the PGO trainer does (pgo-train-macos.sh).
  envs=(RUNE_DIRS_ROOT="$root" OPENCODE_RUNE_HOME="$root" HOME="$root/home" TMPDIR="$root/tmp"
    XDG_CONFIG_HOME="$root/xdg/config" XDG_STATE_HOME="$root/xdg/state" XDG_DATA_HOME="$root/xdg/data"
    XDG_CACHE_HOME="$root/xdg/cache" OPENCODE_CONFIG_DIR="$root/xdg/config/opencode" OPENCODE_RUNE_OTEL=0
    OPENCODE_BROWSER_MOCK_KEYCHAIN=1 OPENCODE_RUNE_HOLD_UPDATER_DORMANT=1 PATH=/usr/bin:/bin:/usr/sbin:/sbin
    OPENCODE_SERVER_PASSWORD="$PASSWORD")
  [ "$cond" != control ] || envs+=(OPENCODE_NO_RETAIN_LARGE_DAMAGE=1)
  local flags=() e
  for e in "${envs[@]}"; do flags+=(--env "$e"); done

  say "run $idx ($cond): launching"
  : > "$dir/app.log"; : > "$dir/app.err"
  t0=$(now)
  open -n -a "$APP" "${flags[@]}" --stdout "$dir/app.log" --stderr "$dir/app.err" \
    --args --server "$SERVER" --directory "$PROJECT" --window-script "$script" ||
    { echo "open failed" | tee "$dir/FAILED" >&2; cleanup; return 1; }
  pid=
  pattern=$(printf '%s' "--window-script $script" | sed 's/[][\.*^$+?(){}|/]/\\&/g')
  for _ in $(seq 1 60); do
    # `open` has the same arguments, so take the process whose executable is the app's.
    for p in $(pgrep -f -- "$pattern" || true); do
      case "$(ps -o comm= -p "$p" 2> /dev/null)" in *"$EXE_NAME") pid=$p ;; esac
    done
    [ -z "$pid" ] || break
    sleep 0.5
  done
  [ -n "$pid" ] || { echo "the app did not start" | tee "$dir/FAILED" >&2; cleanup; return 1; }
  CUR_PID=$pid
  if [ "$WATCH" = 1 ]; then
    say "run $idx ($cond): watching. The prompt is typed about $((PROMPT_AT + 3))s after launch; look at the window"
    sleep 20; screencapture -x "$dir/shot-20s.png" 2> /dev/null || true
    sleep 20; screencapture -x "$dir/shot-40s.png" 2> /dev/null || true
    sleep 25
    echo "--- app.log"; cat "$dir/app.log"; echo "--- app.err (tail)"; tail -30 "$dir/app.err"
    cleanup
    return 0
  fi
  say "run $idx ($cond): pid $pid"

  sleep_until "$(python3 -I -c "print($t0 + $SETTLE)")"
  idle_at=$(now)
  say "run $idx ($cond): idle trace ${IDLE_LEN}s"
  trace "$dir/idle.trace" "$IDLE_LEN" || echo "idle trace failed, see $dir/idle.trace.log" >&2
  footprint_sample "$dir" idle "$pid"

  planned=$(python3 -I -c "print($t0 + $PROMPT_AT + $FIRST_FRAME - $LEAD)")
  sleep_until "$planned"
  prompt_at=$(now)
  late=$(python3 -I -c "print(round(max(0.0, $prompt_at - $planned), 1))")
  python3 -I -c "import sys; sys.exit(0 if $late <= 1 else 1)" || say "WARNING: the prompt trace starts ${late}s late (the idle trace ran long): raise PROMPT_AT"
  say "run $idx ($cond): prompt trace ${PROMPT_LEN}s (the prompt is typed about ${LEAD}s in)"
  trace "$dir/prompt.trace" "$PROMPT_LEN" &
  local tpid=$!
  CUR_TRACE=$tpid
  sleep_until "$(python3 -I -c "print($prompt_at + $LEAD + 12)")"
  footprint_sample "$dir" streaming "$pid"
  wait "$tpid" || echo "prompt trace failed, see $dir/prompt.trace.log" >&2
  CUR_TRACE=
  footprint_sample "$dir" after "$pid"

  kill "$pid" 2> /dev/null || true
  for _ in $(seq 1 20); do kill -0 "$pid" 2> /dev/null || break; sleep 0.5; done
  cleanup

  IDX=$idx COND=$cond MODEL_FILTER=$MODEL PID=$pid T0=$t0 IDLE_AT=$idle_at PROMPT_AT_EPOCH=$prompt_at LATE=$late python3 -I -c '
import json, os
e = os.environ
print(json.dumps({"run": int(e["IDX"]), "cond": e["COND"], "model_filter": e["MODEL_FILTER"], "pid": int(e["PID"]), "launch_epoch": float(e["T0"]),
                  "idle_trace_epoch": float(e["IDLE_AT"]), "prompt_trace_epoch": float(e["PROMPT_AT_EPOCH"]), "prompt_trace_late_s": float(e["LATE"])}))' > "$dir/meta.json"
  [ -s "$dir/meta.json" ] || { echo "could not write meta.json" | tee "$dir/FAILED" >&2; return 1; }
  export_run "$dir"
}

export_ok() { # <file>: a finished export has rows and its closing tag
  [ -s "$1" ] && grep -q '<row>' "$1" && tail -c 300 "$1" | grep -q '</trace-query-result>'
}

export_run() { # <run dir>
  local dir=$1 kind
  for kind in idle prompt; do
    [ -d "$dir/$kind.trace" ] || continue
    say "exporting $dir/$kind.trace"
    xcrun xctrace export --input "$dir/$kind.trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-gpu-intervals"]' --output "$dir/$kind-gpu.xml" > /dev/null 2>&1 || true
    xcrun xctrace export --input "$dir/$kind.trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-application-command-buffer-submissions"]' --output "$dir/$kind-cb.xml" > /dev/null 2>&1 || true
    if ! export_ok "$dir/$kind-gpu.xml" || ! export_ok "$dir/$kind-cb.xml"; then
      say "WARNING: the $kind export in $dir looks incomplete: keeping $kind.trace so it can be exported again"
    elif [ "${KEEP_TRACES:-0}" != 1 ]; then
      rm -rf "$dir/$kind.trace"
    fi
  done
}

# --- the plan ----------------------------------------------------------------------------------
PLAN=()
if [ "$SMOKE" = 1 ] || [ "$WATCH" = 1 ]; then
  PLAN=(patched)
elif [ "$ORDER" = blocks ]; then
  for _ in $(seq 1 "$RUNS"); do PLAN+=(patched); done
  for _ in $(seq 1 "$RUNS"); do PLAN+=(control); done
elif [ "$ORDER" = balanced ]; then
  for k in $(seq 0 $((2 * RUNS - 1))); do
    case $((k % 4)) in 0|3) PLAN+=(patched) ;; *) PLAN+=(control) ;; esac
  done
else
  for _ in $(seq 1 "$RUNS"); do PLAN+=(patched control); done
fi

i=0
for cond in "${PLAN[@]}"; do
  i=$((i + 1))
  run_one "$i" "$cond" || say "run $i ($cond) failed, continuing"
done

if [ "$WATCH" = 1 ]; then
  say "watch run done: files are in $OUT/r01-patched"
  exit 0
fi
say "analysing"
python3 -I "$HERE/analyze.py" "$OUT" > "$OUT/summary.txt" || say "analysis failed: see the exports in $OUT"
(cd "$OUT" && zip -q -r results.zip summary.md summary.json run.log r*/meta.json r*/timeline-*.csv r*/fp-*.txt r*/window-script.json 2> /dev/null || true)
say "done: $OUT/summary.md and $OUT/results.zip (send me results.zip, or paste summary.md)"
