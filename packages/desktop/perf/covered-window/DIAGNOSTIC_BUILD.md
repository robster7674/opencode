# Diagnostic build with the frame log

The paths and flags below were checked by reading the repo and the pinned Rune checkout; the build itself has not been run by the author of this note (written on Linux).

Features match what `apps/desktop/scripts/build-app.sh` ships on macOS (`--no-default-features --features embed-plugins,knobs,office,perf-monitor`) plus `frame-profile`. Only the profile differs: `release-quick` (no LTO, no PGO) is faster to build; use `--release` for the shipped profile (long: 25-60 minutes, about 10 GB RAM, see README.md).

```sh
cd packages/desktop
cargo build --profile release-quick -p opencode-desktop --no-default-features \
  --features embed-plugins,knobs,office,perf-monitor,frame-profile
# the binary: packages/desktop/target/release-quick/opencode-desktop  (workspace root is packages/desktop)
OPENCODE_RUNE_APP_NAME="OpenCode Diag" OPENCODE_RUNE_BUNDLE_ID=ai.opencode.desktop.diag \
  apps/desktop/scripts/bundle.sh ../../target/release-quick/opencode-desktop
```

`bundle.sh` changes into `apps/desktop` itself, which is why the binary path is relative to there.
It installs an ad-hoc signed "OpenCode Diag.app" in ~/Applications through Rune's `mac-app` and **launches it**. Quit that launch
(it has no frame log), then start it from a terminal with the log set:

```sh
RUNE_FRAME_LOG=$HOME/rune-frames.jsonl "$HOME/Applications/OpenCode Diag.app/Contents/MacOS/opencode-desktop"
```

Cover the windows and run `perf/covered-window/run.sh --bundle ai.opencode.desktop.diag`. In `rune-frames.jsonl`, for frames drawn
while the windows are covered, look at `animating`, `why` (what committed the frame), `asked` and `wakers` (code locations that asked
for the frame or armed a timer), `loops`, and the missed-frame count `occluded`.

A build without PGO differs from the stock one, so a bug that does not show in it is not proof the bug is absent in stock.
