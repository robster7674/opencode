# robster7674/opencode fork

This fork tracks `anomalyco/opencode` `dev`. Changes are kept small and opt-in so upstream syncs stay clean.

## Changes from upstream

- **Strict CORS** (#1): set `OPENCODE_SERVER_STRICT_CORS=1` to trust only the server's own origin and origins listed with
  `--cors` / `opencode service set cors`, dropping the built-in localhost, desktop and opencode.ai origins. For the
  background service: `opencode service set env OPENCODE_SERVER_STRICT_CORS 1`. Only the CLI server reads it; the
  workerd profile and SDK hosts do not.

  Use it only where clients are the TUI, the web UI the server serves itself, and SSH port forwards. It locks out the
  OpenCode desktop app (`oc://renderer`, which also starts servers that inherit your shell environment, so do not export
  the variable from a shell profile) and the hosted app on opencode.ai.

  Also includes upstream PR anomalyco/opencode#55956: `oc://renderer` must match exactly, and loopback origins use an
  anchored pattern. That pattern also accepts port-less, `https` and `[::1]` loopback origins in the default mode.
