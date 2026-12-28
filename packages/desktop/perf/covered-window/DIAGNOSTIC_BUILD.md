# Diagnostic build with the frame log

Verified on a GitHub macOS runner (`macos-15-intel`, x86_64, 2026-12-28, run 52239153320): the build, the bundling and a 40 s smoke run
with the frame log all worked (49 minutes for `release-quick`). Not yet verified on Apple Silicon, where the build has to be done on a
real M-series Mac (an Intel binary runs under Rosetta there and is not representative of the bug).

Features match what `apps/desktop/scripts/build-app.sh` ships on macOS (`--no-default-features --features embed-plugins,knobs,office,perf-monitor`)
plus `frame-profile`. Only the profile differs: `release-quick` (no LTO, no PGO). Use `--release` for the shipped profile (25-60 minutes, about 10 GB RAM).

```sh
cd packages/desktop
cargo build --profile release-quick --locked -p opencode-desktop --no-default-features \
  --features embed-plugins,knobs,office,perf-monitor,frame-profile
# binary: packages/desktop/target/release-quick/opencode-desktop  (the workspace root is packages/desktop)

# install as "OpenCode Diag.app" in ~/Applications, ad hoc signed, WITHOUT launching it
cd apps/desktop
../../scripts/mac-app --name "OpenCode Diag" --id ai.opencode.desktop.diag --exe opencode-desktop \
  --bin ../../target/release-quick/opencode-desktop --icon assets/icon-dev/icon.icns --only-relaunch --no-rune-ready
```

(`apps/desktop/scripts/bundle.sh` does the same but opens the app after installing it, without the frame log.) Quit any other OpenCode,
then start the diag app from a terminal with the log set:

```sh
RUNE_FRAME_LOG=$HOME/rune-frames.jsonl "$HOME/Applications/OpenCode Diag.app/Contents/MacOS/opencode-desktop"
```

The log is JSON lines, one per drawn frame. The smoke run on the runner confirmed fields such as `asked` and `wakers` (the code locations that
asked for the frame or armed a timer, with file:line). Cover the windows and run `perf/covered-window/run.sh --bundle ai.opencode.desktop.diag`
(or `--watch`). For frames drawn while the windows are covered, look at `animating`, `why` (what committed the frame), `asked`, `wakers`,
`loops`, and the missed-frame count `occluded`.

A build without PGO differs from the stock one, so a bug that does not show in it is not proof the bug is absent in stock.
