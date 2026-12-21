#!/usr/bin/env python3
"""Summarises the runs `run.sh` recorded: per-run GPU cost of the app's frames, per condition.

    python3 -I analyze.py <out dir>

Reads `<out>/r*/meta.json`, the exported `metal-gpu-intervals` and
`metal-application-command-buffer-submissions` tables (`*-gpu.xml`, `*-cb.xml`) and the
`footprint` samples, then writes `<out>/summary.json`, `<out>/summary.md` and one
`timeline-<run>-<kind>.csv` per trace. Standard library only.
"""
import csv
import json
import re
import statistics
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ACTIVE_SECONDS = 30  # the window after the prompt's first burst that "active" statistics cover
BURST_FRAMES = 15  # frames in one second that mark the prompt's arrival (idle draws 2 to 10)
CHEAP_MS = 1.0
EXPENSIVE_MS = 3.0


def main(out):
    runs = sorted(p for p in out.glob("r*") if p.is_dir())
    if not any((p / "meta.json").is_file() for p in runs):
        sys.exit(f"no r*/meta.json under {out}")
    results = [analyse_run(run) for run in runs]
    present = {r["cond"] for r in results}
    summary = {"runs": results, "conditions": {c: condition(results, c) for c in ("patched", "control") if c in present}}
    (out / "summary.json").write_text(json.dumps(summary, indent=2))
    md = render(summary)
    (out / "summary.md").write_text(md)
    print(md)


def analyse_run(run):
    if not (run / "meta.json").is_file():
        failed = run / "FAILED"
        return {"run": run.name, "cond": run.name.split("-", 1)[1], "pid": None, "notes": ["FAILED: " + (failed.read_text().strip() if failed.is_file() else "no meta.json")], "footprint": {}, "failed": True}
    meta = json.loads((run / "meta.json").read_text())
    result = {"run": run.name, "cond": meta["cond"], "pid": meta["pid"], "model_filter": meta.get("model_filter") or "server default", "notes": []}
    if meta.get("prompt_trace_late_s", 0) > 1:
        result["notes"].append(f"the prompt trace started {meta['prompt_trace_late_s']} s later than planned")
    for kind in ("idle", "prompt"):
        gpu, cb = run / f"{kind}-gpu.xml", run / f"{kind}-cb.xml"
        if not gpu.is_file():
            result["notes"].append(f"{kind}: no export")
            continue
        try:
            frames, seconds = read_frames(gpu, meta["pid"])
            trace = trace_stats(frames, seconds, run, kind, cb, meta["pid"], result["notes"])
        except ET.ParseError as error:
            result["notes"].append(f"{kind}: export unreadable ({error}); export it again from the kept .trace")
            continue
        if trace:
            result[kind] = trace
    result["footprint"] = footprints(run)
    return result


def read_frames(path, pid):
    """Per frame of the app: (start ns, GPU fragment ms); plus the trace's length in s."""
    tag = f"({pid})"
    process, text, channel = {}, {}, {}
    frames, lo, hi = {}, None, 0
    for _, el in ET.iterparse(path, events=("end",)):
        i = el.get("id")
        if el.tag == "process" and i:
            process[i] = el.get("fmt")
        elif i and el.text and el.tag in ("start-time", "duration", "gpu-frame-number"):
            text[i] = el.text
        elif el.tag == "gpu-channel-name" and i:
            channel[i] = el.text
        elif el.tag == "row":
            k = list(el)
            value = lambda e: int(e.text if e.text else text[e.get("ref")])
            start, dur = value(k[0]), value(k[1])
            lo = start if lo is None else min(lo, start)
            hi = max(hi, start + dur)
            name = k[2].text if k[2].get("id") else channel.get(k[2].get("ref"))
            who = next((x.get("fmt") if x.get("id") else process.get(x.get("ref")) for x in k[4:] if x.tag == "process"), None)
            if who and who.endswith(tag) and name == "Fragment":
                number = value(k[3])  # a repeated frame number is a `ref` to its first element
                f = frames.setdefault(number, [start, 0.0])
                f[0] = min(f[0], start)
                f[1] += dur / 1e6
            el.clear()
    if lo is None:
        return [], 0.0
    return sorted((f[0] - lo, f[1]) for f in frames.values()), (hi - lo) / 1e9


def count_cb(path, pid):
    tag, process, n = f"({pid})", {}, 0
    for _, el in ET.iterparse(path, events=("end",)):
        if el.tag == "process" and el.get("id"):
            process[el.get("id")] = el.get("fmt")
        elif el.tag == "row":
            who = next((x.get("fmt") if x.get("id") else process.get(x.get("ref")) for x in el if x.tag == "process"), None)
            n += bool(who and who.endswith(tag))
            el.clear()
    return n


def trace_stats(frames, seconds, run, kind, cb, pid, notes):
    out = {"seconds": round(seconds, 1), "frames": len(frames)}
    if cb.is_file():
        n = count_cb(cb, pid)
        out["command_buffers"] = n
        if abs(n - len(frames)) > max(2, 0.02 * len(frames)):
            notes.append(f"{kind}: {len(frames)} frames but {n} command buffers")
    per_second = {}
    for start, frag in frames:
        s = per_second.setdefault(int(start / 1e9), [0, 0.0])
        s[0] += 1
        s[1] += frag
    with open(run / f"timeline-{run.name}-{kind}.csv", "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["second", "frames", "fragment_ms"])
        for s in range(int(seconds) + 1):
            w.writerow([s, *per_second.get(s, [0, 0.0])])
    out["whole"] = stats(frames, seconds)
    if kind == "prompt":
        burst = next((s for s in sorted(per_second) if s >= 1 and per_second[s][0] >= BURST_FRAMES), None)
        if burst is None:
            notes.append("prompt: no burst of frames, so the prompt probably never arrived")
        else:
            window = [f for f in frames if burst * 1e9 <= f[0] < (burst + ACTIVE_SECONDS) * 1e9]
            out["burst_at_s"] = burst
            out["active"] = stats(window, min(ACTIVE_SECONDS, seconds - burst))
    return out


def stats(frames, seconds):
    if not frames or seconds <= 0:
        return {"frames": 0, "fps": 0.0, "fragment_ms_per_s": 0.0}
    ms = sorted(f[1] for f in frames)
    n = len(ms)
    return {
        "frames": n,
        "fps": round(n / seconds, 1),
        "fragment_ms_per_s": round(sum(ms) / seconds, 1),
        "frame_ms_mean": round(sum(ms) / n, 2),
        "frame_ms_median": round(statistics.median(ms), 2),
        "frame_ms_p90": round(ms[int(n * 0.9)], 2),
        "share_under_1ms": round(sum(x < CHEAP_MS for x in ms) / n, 3),
        "share_3ms_or_more": round(sum(x >= EXPENSIVE_MS for x in ms) / n, 3),
    }


def footprints(run):
    out = {}
    for f in sorted(run.glob("fp-*.txt")):
        text = f.read_text()
        total = re.search(r"Footprint: ([\d.]+) (\w+)", text)
        out[f.stem[3:]] = {
            "total": f"{total.group(1)} {total.group(2)}" if total else None,
            "IOSurface": category(text, "IOSurface"),
            "IOAccelerator": category(text, "IOAccelerator"),
        }
    return out


def category(text, name):
    """The Dirty column of a `footprint` category row, such as `66 MB        0 B  0 B  3    IOSurface`."""
    row = re.search(rf"^\s*([\d.]+) (\w+)\s+[\d.]+ \w+\s+[\d.]+ \w+\s+\d+\s+{name}\b", text, re.M)
    return f"{row.group(1)} {row.group(2)}" if row else None


def condition(results, cond):
    mine = [r for r in results if r["cond"] == cond and not r.get("failed")]
    metrics = {}
    for kind, part in (("idle", "whole"), ("prompt", "whole"), ("prompt", "active")):
        rows = [r[kind][part] for r in mine if kind in r and part in r[kind] and r[kind][part]["frames"]]
        for key in ("fps", "fragment_ms_per_s", "frame_ms_mean", "frame_ms_median", "share_under_1ms", "share_3ms_or_more"):
            vals = [x[key] for x in rows if key in x]
            if vals:
                metrics[f"{kind}.{part}.{key}"] = {"mean": round(sum(vals) / len(vals), 2), "min": min(vals), "max": max(vals), "n": len(vals)}
    return metrics


def render(summary):
    conds = list(summary["conditions"])
    lines = ["# GPU trace summary", ""]
    for r in summary["runs"]:
        lines.append(f"- {r['run']} ({r['cond']}, pid {r['pid']}, model: {r.get('model_filter', '?')}): " + ("; ".join(r["notes"]) or "ok"))
    lines += ["", "Per condition: mean (min to max) over runs.", "", "| metric | " + " | ".join(conds) + " |" + (" control / patched |" if len(conds) == 2 else ""), "|---|" + "---|" * len(conds) + ("---|" if len(conds) == 2 else "")]
    keys = sorted({k for c in summary["conditions"].values() for k in c})
    for k in keys:
        cells, means = [], []
        for c in conds:
            m = summary["conditions"][c].get(k)
            means.append(m["mean"] if m else None)
            cells.append(f"{m['mean']} ({m['min']} to {m['max']}, n={m['n']})" if m else "")
        ratio = " |" if len(conds) == 2 else ""
        if len(conds) == 2 and all(means):
            ratio = f" {means[1] / means[0]:.2f} |"
        lines.append(f"| {k} | " + " | ".join(cells) + " |" + ratio)
    lines += ["", "## Per run", "", "| run | cond | trace | frames | fps | fragment ms/s | ms/frame mean | median | p90 | under 1 ms | 3 ms or more |", "|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in summary["runs"]:
        for kind, part in (("idle", "whole"), ("prompt", "whole"), ("prompt", "active")):
            s = r.get(kind, {}).get(part)
            if s and s["frames"]:
                lines.append(f"| {r['run']} | {r['cond']} | {kind}/{part} | {s['frames']} | {s['fps']} | {s['fragment_ms_per_s']} | {s['frame_ms_mean']} | {s['frame_ms_median']} | {s['frame_ms_p90']} | {s['share_under_1ms']:.0%} | {s['share_3ms_or_more']:.0%} |")
    lines += ["", "## Footprint (`footprint -p <app>`)", "", "| run | cond | sample | total | IOSurface | IOAccelerator |", "|---|---|---|---|---|---|"]
    for r in summary["runs"]:
        for name, f in r["footprint"].items():
            lines.append(f"| {r['run']} | {r['cond']} | {name} | {f['total']} | {f['IOSurface']} | {f['IOAccelerator']} |")
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(Path(sys.argv[1]))
