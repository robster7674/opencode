# Covered-window check (#76343)

Finds out whether OpenCode keeps rendering while its windows are fully covered on macOS, and lines
the GPU time up with what the window server says about each window.

```sh
cd packages/desktop
chmod +x perf/covered-window/run.sh
perf/covered-window/run.sh --seconds 300 [--trace]
```

Needs the Xcode command line tools (`swift`, `xctrace`) and `sudo` for `powermetrics`. The app is
the installed stock one (bundle `ai.opencode.desktop`); pass `--bundle` for another build.

## What it can and cannot tell you

- `windows.csv` comes from the window server (`CGWindowListCopyWindowInfo`): onscreen flag, front-to-back
  order and the share of each window covered by opaque (alpha >= 0.99) and by any visible windows above it.
  It needs no permission. It does **not** contain `NSWindow.occlusionState` or `isVisible`: those can only be
  read inside the app's own process, and a signed, hardened release build normally refuses a debugger.
- To see what Rune itself decided, use a diagnostic build: `RUNE_FRAME_LOG=FILE` writes one JSON line per
  drawn frame, including how many frames were missed as occluded since the last draw and which code
  asked for the frame. Ordinary builds compile none of it (`frame-profile` feature). See
  `DIAGNOSTIC_BUILD.md`.

## Reading the result

Per second, compare `covered_opaque_pct` for each window with that second's OpenCode GPU ms/s in `gpu.txt`
(both are time-stamped; `gpu.txt` has the powermetrics sample headers). Fully covered (about 100) with OpenCode
busy is the bug. Note also: time since wake, Reduce motion (`env.txt`), and whether the cover is opaque.
