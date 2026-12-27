# Diagnostic build with the frame log

Not tested by the author of this note (written on Linux); check each step before relying on it.

```sh
cd packages/desktop
cargo build --profile release-quick -p opencode-desktop --features frame-profile
OPENCODE_RUNE_APP_NAME="OpenCode Diag" OPENCODE_RUNE_BUNDLE_ID=ai.opencode.desktop.diag \
  apps/desktop/scripts/bundle.sh ../../target/release-quick/opencode-desktop
```

`bundle.sh` takes the binary path and installs an ad-hoc app in ~/Applications. Quit other OpenCode
apps first, then launch the diag app from a terminal with the log set:

```sh
RUNE_FRAME_LOG=$HOME/rune-frames.jsonl "$HOME/Applications/OpenCode Diag.app/Contents/MacOS/opencode-desktop"
```

Then cover the windows and run `perf/covered-window/run.sh --bundle ai.opencode.desktop.diag`. In
`rune-frames.jsonl`, look, for frames drawn while the windows are covered, at `animating`, `why` (what committed the frame),
`asked` and `wakers` (the code locations that asked for the frame or armed a timer), `loops`, and the
missed-frame count `occluded`. A `release-quick` build has no PGO and differs from the stock
build, so a bug that does not show here is not proof it is gone. The binary name may differ from
`target/release-quick/opencode-desktop`; check `target/`.
