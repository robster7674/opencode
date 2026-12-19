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
  so windows whose retained frame texture is over 8 MiB (any Retina window over ~2.1 MP) can redraw partially instead of
  drawing every frame whole. While drawing it costs the retained texture, 21-41 MiB on a full Retina window (Rune's
  estimate); Rune releases it at rest. Set `OPENCODE_NO_RETAIN_LARGE_DAMAGE=1` to get Rune's default back.

  Measured on an M1 Pro, maximized window, Metal System Trace, patch off against on: 0 of 1,545 frames cost under 3 ms
  without it, 33% of 787 frames cost under 1 ms with it, and total GPU time fell by about 78% (10.1 s to 2.2 s in 30 s).
  Frames at matching frame rates cost about half as much (7.2 to 3.7 ms at 30 fps), so many frames are still drawn whole;
  the cause is not yet known. The two runs did not do identical work.

- **GPU trace harness** (#11): `packages/desktop/perf/gpu-trace/` runs repeatable Metal System Trace experiments
  (patched against `OPENCODE_NO_RETAIN_LARGE_DAMAGE=1`) on a Mac and summarises them. Tooling only; no app behaviour.
