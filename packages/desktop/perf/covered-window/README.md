# Covered-window check (#76343)

Finds out whether OpenCode keeps rendering while its windows are fully covered on macOS, and lines
the GPU time up with what the window server says about each window. Stock OpenCode, Apple Silicon.
Related: https://github.com/anomalyco/opencode/issues/76343 (and #74577, #75599).

## Run it (testers)

Needs macOS on Apple Silicon, the Xcode command line tools (`xcode-select --install`) and sudo for `powermetrics`.
It reads only window geometry and GPU counters. It changes nothing and needs no screen-recording permission.

```sh
cd ~ && git clone --depth 1 --branch covered-window-check --filter=blob:none --sparse \
  https://github.com/robster7674/opencode.git oc-covered
cd oc-covered && git sparse-checkout set packages/desktop/perf/covered-window
cd packages/desktop && chmod +x perf/covered-window/run.sh
```

1. Open two OpenCode windows (stock app, `ai.opencode.desktop`; pass `--bundle <id>` if yours differs).
2. Cover both completely with an opaque window (a browser), same size and position. Don't touch the Mac afterwards.
3. `perf/covered-window/run.sh --seconds 300` (add `--trace` for a 15 s Metal System Trace). Enter your password for sudo.
4. It prints a summary and writes `~/covered-window-<time>.tgz`. Share that file (it has no window titles, command lines or traces).

The bug is intermittent, so a quiet run is still useful: say so. Please also report: macOS version and chip, time since the
last wake, Reduce motion setting (System Settings → Accessibility → Display; `env.txt` records it), whether the Mac was on battery,
and whether the cover was opaque.

## Automatic mode: no window arranging (recommended)

`auto.sh` finds the app's pids and windows, puts an opaque full-screen cover window (`cover.swift`, no Accessibility permission
needed) over them, checks that every onscreen app window reads at least 95% covered, and only then starts the soak. If it
cannot cover them it prints the front windows (`front.swift`) and stops instead of wasting hours.

```sh
perf/covered-window/auto.sh --hours 2 [--bundle ai.opencode.desktop] [--proc OpenCode] [--allow-sleep] [--no-cover]
```

The cover hides the screen: Cmd-Tab to Terminal to read the log (Terminal then sits above the cover, which stays above the app).
Do not click an OpenCode window. The display is kept awake (`caffeinate`) unless `--allow-sleep`; `--no-cover` leaves covering to you.
The Codemagic job in `codemagic.yaml` runs this against a TextEdit window on a macOS runner.

## Self-test

`perf/covered-window/test.sh [--third-party]` needs no sudo. It starts a probe window that prints its own
`NSWindow.occlusionState` (what Rune reads), covers it in several ways and checks that AppKit and the logger agree:
no cover, opaque full-screen cover, cover removed, translucent cover, half cover, a cover just larger than the window, and
(with `--third-party`) another app's window. All seven pass on a Codemagic M2 runner. The logger counts only windows in
layers 0 to 19 as covers (not the Dock, menu bar or desktop).

## Soak mode (catch the intermittent bad state)

A five-minute run usually misses it (it is intermittent). Soak mode watches for hours and captures only when it happens:

```sh
perf/covered-window/run.sh --watch --hours 8      # same as soak.sh; sudo for powermetrics, caffeinate keeps the Mac awake
```

Cover every OpenCode window with an opaque window, leave the Mac alone. When the GUI process uses at least 30 GPU ms/s
for three 2 s samples in a row while every window is at least 95% covered, it records a 15 s Metal System Trace
(`capture-N.trace`), a `sample` of the process, and the power assertions, wake history and window rows (`capture-N-state.txt`),
then waits 15 minutes (`--cooldown`) and stops capturing after four (`--max-captures`, traces are about 150 MB). `events.log`
has every decision plus a heartbeat every 10 minutes. At the end it writes `~/covered-soak-<time>.tgz` without traces; share the
`capture-N.trace` folder separately if asked. Tune with `--threshold`, `--need`, `--proc`. GPU time is the larger of the process row and the app's coalition row
(`powermetrics` can attribute it to the coalition only, so the process row alone can read 0 during a busy period).

## What it can and cannot tell you

- `windows.csv` comes from the window server (`CGWindowListCopyWindowInfo`): onscreen flag, front-to-back
  order (taken from the onscreen-only window list; the full list's order is not the stacking order) and the share of each window covered by opaque (alpha >= 0.99) and by any visible windows above it.
  It does **not** contain `NSWindow.occlusionState` or `isVisible`: those can only be read inside the app's own process,
  and a signed, hardened release build normally refuses a debugger.
- To see what Rune itself decided, use a diagnostic build with `RUNE_FRAME_LOG` (see `DIAGNOSTIC_BUILD.md`, for people who can build the app).

## Reading the result

Per second, compare `covered_opaque_pct` for each window with that second's OpenCode GPU ms/s in `gpu.txt`
(both are time-stamped; `gpu.txt` keeps the powermetrics sample headers). Fully covered (about 100) with OpenCode
busy is the bug.
