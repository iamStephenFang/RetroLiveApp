#!/usr/bin/env python3
"""Summarize or compare RetroLive schema 1 diagnostic JSONL files."""

import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import statistics
import sys


METRICS = {
    "capture": (
        ("shutter → session queue", None, "session_start"),
        ("shutter → JPEG", None, "jpeg_ready"),
        ("JPEG encode", "jpeg_encode_started", "jpeg_encode_finished"),
        ("frame recorder append (sum)", None, "@frame_append_ms"),
        ("audio recorder append (sum)", None, "@audio_append_ms"),
        ("stop recording → start export", "stop_recording_requested", "motion_export_started"),
        ("motion export", "motion_export_started", "motion_export_finished"),
        ("save queue wait", "save_enqueued", "save_started"),
        ("generate thumbnail", "thumbnail_generation_started", "thumbnail_generation_finished"),
        ("pre-commit validation", "precommit_validation_started", "precommit_validation_finished"),
        ("shutter → commit", None, "asset_committed"),
        ("shutter → shutter ready", None, "shutter_ready"),
        ("thumbnail lookup", "thumbnail_lookup_started", "thumbnail_lookup_finished"),
        ("shutter → thumbnail ready", None, "thumbnail_ready"),
    ),
    "library": (
        ("library → assets loaded", None, "assets_loaded"),
        ("library → first tile", None, "first_tile_ready"),
    ),
}


def read_records(paths, build):
    records = {}
    for path in paths:
        with path.open(encoding="utf-8") as stream:
            for line_number, line in enumerate(stream, 1):
                if not line.strip():
                    continue
                try:
                    row = json.loads(line)
                except ValueError as error:
                    print(f"{path}:{line_number}: skipped malformed JSON: {error}", file=sys.stderr)
                    continue
                if not isinstance(row, dict) or row.get("schema") != 1:
                    raise ValueError(f"{path}:{line_number}: unsupported record schema")
                if build is not None and row.get("build") != build:
                    continue
                required = ("target", "model", "os", "build", "kind", "id", "result", "bundle")
                if any(not isinstance(row.get(key), str) or not row[key] for key in required):
                    raise ValueError(f"{path}:{line_number}: missing record identity or result")
                if row["kind"] not in METRICS or not isinstance(row.get("context"), dict):
                    raise ValueError(f"{path}:{line_number}: invalid kind or context")
                elapsed = row.get("elapsed_ms")
                if not isinstance(elapsed, dict) or any(
                    type(value) not in (int, float) or not math.isfinite(value) or value < 0
                    for value in elapsed.values()
                ):
                    raise ValueError(f"{path}:{line_number}: invalid elapsed time")
                key = (row["target"], row["model"], row["os"], row["id"])
                if key in records and records[key] != row:
                    raise ValueError(f"{path}:{line_number}: conflicting duplicate {row['id']}")
                records[key] = row
    if not records:
        raise ValueError("no usable records matched the selected files and build")
    return records


def group_records(records):
    groups = defaultdict(list)
    for row in records.values():
        elapsed = row["elapsed_ms"]
        context = row["context"]
        group = (row["target"], row["model"], row["os"], row["kind"])
        if row["kind"] == "capture":
            live = "live off"
            if context.get("live_enabled"):
                if "motion_ready" in elapsed:
                    live = "live with motion"
                elif context.get("motion_requested"):
                    live = "live requested, no motion"
                else:
                    live = "live not recording"
            group += (live, str(context.get("camera", "?")),
                      str(context.get("ratio", "?")), str(context.get("flash", "?")),
                      str(context.get("filter", "?")))
        groups[group].append(row)
    return groups


def describe(rows):
    if not rows:
        return "n=0"
    results = Counter(row["result"] for row in rows)
    builds = ", ".join(sorted({f"{row['bundle']}:{row['build']}" for row in rows}))
    counts = ", ".join(f"{result}={count}" for result, count in sorted(results.items()))
    return f"n={len(rows)} ({counts}) [{builds}]"


def values_for(rows, start, end):
    if end.startswith("@"):
        stage = end[1:]
        return sorted(row["elapsed_ms"][stage] for row in rows
                      if stage in row["elapsed_ms"] and row["elapsed_ms"][stage] >= 0)
    values = []
    for row in rows:
        elapsed = row["elapsed_ms"]
        if end not in elapsed or (start is not None and start not in elapsed):
            continue
        # Save sub-phases are emitted on error paths too. Only use them for
        # captures that reached the atomic commit.
        if row["kind"] == "capture" and start in (
            "save_enqueued", "thumbnail_generation_started", "precommit_validation_started",
            "asset_committed",
        ) and "asset_committed" not in elapsed:
            continue
        if start == "asset_committed" and row["result"] == "save_failed":
            continue
        duration = elapsed[end] - (elapsed[start] if start is not None else 0)
        if duration >= 0:
            values.append(duration)
    return sorted(values)


def timing(values):
    if not values:
        return "—"
    slowest = "/".join(f"{value:.1f}" for value in reversed(values[-3:]))
    return f"{statistics.median(values):.1f} median, {slowest} slowest (n={len(values)})"


def show_report(baseline, candidate):
    groups_a = group_records(baseline)
    groups_b = group_records(candidate or {})
    for group in sorted(groups_a.keys() | groups_b.keys()):
        rows_a = groups_a.get(group, [])
        rows_b = groups_b.get(group, [])
        print("\n" + " / ".join(group))
        print("  A", describe(rows_a))
        if candidate is not None:
            print("  B", describe(rows_b))
        for label, start, end in METRICS[group[3]]:
            a = values_for(rows_a, start, end)
            b = values_for(rows_b, start, end)
            if not (a or b):
                continue
            detail = timing(a)
            if candidate is not None:
                detail = f"A {detail} | B {timing(b)}"
                if a and b:
                    delta = statistics.median(b) - statistics.median(a)
                    detail += f" | B−A {delta:+.1f}"
            print(f"  {label}: {detail} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", nargs="+", type=Path, metavar="A.jsonl")
    parser.add_argument("--candidate", nargs="+", type=Path, metavar="B.jsonl")
    parser.add_argument("--baseline-build", help="select CFBundleVersion from A files")
    parser.add_argument("--candidate-build", help="select CFBundleVersion from B files")
    args = parser.parse_args()
    try:
        baseline = read_records(args.baseline, args.baseline_build)
        candidate = read_records(args.candidate, args.candidate_build) if args.candidate else None
        for label, records in (("baseline", baseline), ("candidate", candidate or {})):
            if len({row["build"] for row in records.values()}) > 1:
                raise ValueError(f"multiple build numbers in {label}; select --{label}-build")
        if candidate and baseline.keys() & candidate.keys():
            raise ValueError("A and B share sample IDs; filter by build or use separate exports")
        show_report(baseline, candidate)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
