# robster7674/opencode fork

This fork tracks `anomalyco/opencode` `dev`. Changes are kept small and opt-in so upstream syncs stay clean.

## Changes from upstream

- **Strict CORS** (#1): set `OPENCODE_SERVER_STRICT_CORS=1` to trust only the server's own origin and origins listed with
  `--cors` / `opencode service set cors`, dropping the built-in localhost, desktop and opencode.ai origins. For the
  background service: `opencode service set env OPENCODE_SERVER_STRICT_CORS 1`. Also includes upstream PR
  anomalyco/opencode#55956 (exact `oc://renderer` match, anchored loopback origins).
