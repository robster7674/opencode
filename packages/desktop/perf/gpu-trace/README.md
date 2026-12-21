# perf: GPU trace harness

Repeatable Metal System Trace runs of the desktop app on Apple Silicon, `patched` (as built: `retain_large_damage` on) against `control` (`OPENCODE_NO_RETAIN_LARGE_DAMAGE=1`). It exists because hand-run traces differed in workload; here every run launches a sealed scratch profile, records an idle trace, then records a second trace while the same scripted prompt streams.

```sh
cd packages/desktop
apps/desktop/scripts/dev.sh --release                # or OPENCODE_RUNE_APP_NAME="OpenCode GPU Test" ... for a separate app
perf/gpu-trace/run.sh --smoke                        # one short run, about two minutes: checks the whole chain
perf/gpu-trace/run.sh                                # 3 patched runs, then 3 control runs; --order balanced runs P C C P P C instead
```

Each run, in order: `open -n` the app with `--server <your local service> --directory ~/oc-gpu-scratch --window-script <generated>` (a fresh profile runs first-launch onboarding, which opens the draft in a throwaway `Default Project` under the scratch root instead; the session lands there, so it will not show under `oc-gpu-scratch`) and its folders under a scratch root (`RUNE_DIRS_ROOT`, as `pgo-train-macos.sh` does); wait `SETTLE` s; `xctrace record` the idle trace; start the second trace `LEAD` s before the script types the prompt (xctrace needs about 4 s to begin recording) and presses Enter; `footprint` samples at idle, mid-stream and after; quit the app; `xctrace export` `metal-gpu-intervals` and `metal-application-command-buffer-submissions`; delete the `.trace` bundle (`KEEP_TRACES=1` keeps it). `analyze.py` then writes `summary.md`, `summary.json` and a per-second `timeline-*.csv` per trace, and `results.zip` bundles those (small).

What it measures, for the app's process only: frames (one command buffer each; the harness cross-checks the two exports), fragment GPU ms per second, ms per frame (mean, median), and the share of frames under 1 ms and at 3 ms or more. `prompt/active` covers the 30 s from the first second with 15 or more frames, which is when the prompt arrives.

`OC_MODEL="<filter text>"` makes the script open the model picker, type the text and press Enter before the prompt (the first match wins), because a fresh profile uses the server's default model. Check it with `--watch`.

Needs: Apple Silicon Mac, Xcode (for `xctrace`), `python3`, a running local OpenCode service with a provider (the prompt is a real model call, about a cent). The runs create sessions in the scratch project. The server password is passed to the app with `open --env` and to the preflight check through `curl -K -`, so it is briefly visible in the process list; use this on a machine only you use. Quit other graphics-heavy apps, plug in the charger (a run on battery is refused, except `--smoke` and `--watch`) and leave the machine alone while it runs; keep macOS Reduce motion the same for every run (it is logged).

Limits: the second trace starts on a wall-clock estimate of when the app draws its first frame (`FIRST_FRAME`), so the prompt lands a few seconds either side of `LEAD` s in; the analysis finds the burst from the data instead. With three runs per condition the summary gives mean and range, no significance test.
