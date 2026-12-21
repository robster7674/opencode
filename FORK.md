# robster7674/opencode fork

This fork tracks `anomalyco/opencode` `dev`. Changes are kept small and opt-in so upstream syncs stay clean.

## Changes from upstream

- **Strict CORS** (#1): set `OPENCODE_SERVER_STRICT_CORS=1` to trust only the server's own origin and origins listed with
  `--cors` / `opencode service set cors`, dropping the built-in localhost, desktop and opencode.ai origins. For the
  background service: `opencode service set env OPENCODE_SERVER_STRICT_CORS 1`. Only the CLI server reads it; the
  workerd profile and SDK hosts do not.

  Use it only where clients are the TUI, the web UI the server serves itself, and SSH port forwards. It locks out the
  hosted app on opencode.ai and a Rune Web page served from anywhere else (such as `scripts/web.ps1` on port 8790). The
  native Rune desktop app sends no `Origin` header, so strict mode does not affect it; `oc://renderer` was the origin of
  the Electron desktop app upstream removed on 2026-12-13. The desktop app can still start servers that inherit your
  shell environment, so do not export the variable from a shell profile.

  Also includes upstream PR anomalyco/opencode#55956: `oc://renderer` must match exactly, and loopback origins use an
  anchored pattern. That pattern also accepts port-less, `https` and `[::1]` loopback origins in the default mode.

- **`opencode unpair`** (#2): rotates the background service password and restarts the service, which signs out every
  paired browser and device (the simple option from upstream anomalyco/opencode#63142). It asks first; `--yes` skips
  the prompt. Revoking a single device is tracked in #3.

- **Large-window partial redraws on Apple Silicon** (#8, #10): the desktop app calls Rune's `App::retain_large_damage(true)`,
  so windows whose retained frame texture is over 8 MiB (any Retina window over ~2.1 MP; the default 1280x800 pt window
  at 2x is 15.6 MiB) can redraw partially instead of drawing every frame whole. Set `OPENCODE_NO_RETAIN_LARGE_DAMAGE=1`
  to get Rune's default back.

  Measured with `perf/gpu-trace` on an M1 Pro (Metal System Trace, default window, DeepSeek V4.1 Flash streaming 40
  lines, charger in, 3 runs each, patched then control; mean over runs, app process only):

  | | patched | control |
  |---|---|---|
  | idle window, GPU ms per frame | 0.26 | 4.4 |
  | streaming trace, GPU ms per frame (median) | 0.33 | 5.7 |
  | streaming trace, frames at 3 ms or more | 12% (7-21%) | 97% |
  | streaming trace, fragment GPU ms per second | 17 | 108 |

  Memory: the retained texture shows up as about +14-16 MiB of IOAccelerator memory once the window draws, and it was
  still held about 30 s after the stream ended (footprint 103-112 MB patched against 93-102 MB control, during and
  after streaming). Rune's docs say it is released at rest; that was not seen within 30 s.

  Not explained: 7-21% of patched frames still cost 3 ms or more, clustered when the message is sent and late in the
  stream.
- **GPU trace harness** (#11): `packages/desktop/perf/gpu-trace/` runs repeatable Metal System Trace experiments
  (patched against `OPENCODE_NO_RETAIN_LARGE_DAMAGE=1`) on a Mac and summarises them. Tooling only; no app behaviour.
