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

## What it can and cannot tell you

- `windows.csv` comes from the window server (`CGWindowListCopyWindowInfo`): onscreen flag, front-to-back
  order and the share of each window covered by opaque (alpha >= 0.99) and by any visible windows above it.
  It does **not** contain `NSWindow.occlusionState` or `isVisible`: those can only be read inside the app's own process,
  and a signed, hardened release build normally refuses a debugger.
- To see what Rune itself decided, use a diagnostic build with `RUNE_FRAME_LOG` (see `DIAGNOSTIC_BUILD.md`, for people who can build the app).

## Reading the result

Per second, compare `covered_opaque_pct` for each window with that second's OpenCode GPU ms/s in `gpu.txt`
(both are time-stamped; `gpu.txt` keeps the powermetrics sample headers). Fully covered (about 100) with OpenCode
busy is the bug.
