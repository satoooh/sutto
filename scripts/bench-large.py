#!/usr/bin/env python3
"""Compare two Release SuttoBench binaries. Save the raw run log for later analysis."""
import argparse
import json
import math
import statistics
import subprocess
import sys


def percentile(samples, p):
    return sorted(samples)[math.ceil(len(samples) * p / 100) - 1]


def compare(log):
    rows = {}
    for line in log:
        record = json.loads(line)
        key = record["bytes"] // 1024, record["scenario"]
        rows.setdefault(key, {"A": [], "B": []})[record["build"]].append(record)

    print("KiB scenario build p50 p95 p99 max p95_gain live_blocks live_bytes peak_MiB fast_hits inserted noop_hunks extra_maps")
    for (size, scenario), pair in rows.items():
        for name, runs in pair.items():
            times = [t for run in runs for t in run["ms"]]
            p50, p95, p99 = (percentile(times, p) for p in (50, 95, 99))
            if name == "A":
                baseline = p95
            print(size, scenario, name, f"{p50:.4f} {p95:.4f} {p99:.4f} {max(times):.4f}",
                  f"{100 * (1 - p95 / baseline):+.1f}%",
                  statistics.median(r["liveBlocks"] for r in runs),
                  statistics.median(r["liveBytes"] for r in runs),
                  f'{max(r["peakRSS"] for r in runs) / 2**20:.1f}',
                  *(sum(r[k] for r in runs) for k in ("fastHits", "inserted", "noopHunks", "unnecessaryMaps")))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline")
    parser.add_argument("candidate")
    parser.add_argument("output")
    parser.add_argument("--iterations", type=int, default=24)
    parser.add_argument("--scenario")
    parser.add_argument("--profile", action="store_true")
    args = parser.parse_args()
    binaries = {"A": args.baseline, "B": args.candidate}
    flags = ["--large-doc", "--iterations", str(args.iterations)]
    if args.scenario:
        flags += ["--scenario", args.scenario]
    if args.profile:
        flags += ["--profile"]
    with open(args.output, "x", encoding="utf-8") as log:
        for n, order in enumerate(["AB", "BA", "AB", "BA", "AB"], 1):
            for name in order:
                print(f"pair {n} {order} running {name}", file=sys.stderr, flush=True)
                result = subprocess.check_output([binaries[name], *flags], text=True)
                for line in result.splitlines():
                    row = json.loads(line)
                    assert len(row["ms"]) == args.iterations
                    print(json.dumps(dict(row, pair=n, build=name)), file=log, flush=True)
    with open(args.output, encoding="utf-8") as log:
        compare(log)


if __name__ == "__main__":
    main()
