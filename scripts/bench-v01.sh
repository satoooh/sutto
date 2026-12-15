#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/build/Sutto.app/Contents/MacOS/Sutto"
RUNS="${1:-30}"

if [[ ! -x "$APP_BIN" ]]; then
  echo "ERROR: $APP_BIN not found. Run scripts/build-app.sh first." >&2
  exit 1
fi

echo "==> Machine & Environment"
sysctl -n machdep.cpu.brand_string
sw_vers
uptime

echo "==> Running SuttoBench (Release)"
swift run --package-path "$ROOT_DIR" -c release SuttoBench

echo "==> Measuring launch time (${RUNS} runs, true spawn-to-ready wall time including dyld)"
python3 - "$APP_BIN" "$RUNS" <<'PY'
import math, re, subprocess, sys, time

bin_path = sys.argv[1]
runs = int(sys.argv[2])
wall_times = []
inproc_times = []
tk2_ok = 0
errors = 0

for i in range(runs):
    t0 = time.monotonic_ns()
    p = subprocess.run([bin_path, "--bench-launch"], capture_output=True, text=True, timeout=15)
    wall_ms = (time.monotonic_ns() - t0) / 1_000_000.0
    m = re.search(r"SUTTO_LAUNCH_READY in_process_ms=([0-9.]+).*textkit2=(true|false).*focused=(true|false)", p.stdout)
    if p.returncode != 0 or not m:
        errors += 1
        print(f"  run {i+1}: ERROR rc={p.returncode} out={p.stdout!r} err={p.stderr!r}")
        continue
    inproc_ms = float(m.group(1))
    wall_times.append(wall_ms)
    inproc_times.append(inproc_ms)
    if m.group(2) == "true" and m.group(3) == "true":
        tk2_ok += 1

if not wall_times:
    print("ERROR: zero successful launch runs")
    sys.exit(1)

wall_times.sort()
inproc_times.sort()
def pct(arr, q):
    idx = min(len(arr)-1, max(0, math.ceil(q * len(arr)) - 1))
    return arr[idx]

wall_p50 = pct(wall_times, 0.50)
wall_p95 = pct(wall_times, 0.95)
inproc_p50 = pct(inproc_times, 0.50)
inproc_p95 = pct(inproc_times, 0.95)
print(f"SUTTO_LAUNCH_SUMMARY runs={runs} ok={len(wall_times)} errors={errors} textkit2_focused={tk2_ok}/{len(wall_times)} wall_min={wall_times[0]:.2f}ms wall_p50={wall_p50:.2f}ms wall_p95={wall_p95:.2f}ms wall_max={wall_times[-1]:.2f}ms inproc_p50={inproc_p50:.2f}ms inproc_p95={inproc_p95:.2f}ms")
if errors > 0 or tk2_ok != len(wall_times) or wall_p95 > 300.0:
    sys.exit(1)
PY

echo "==> Measuring editor-only physical memory footprint (10s after blank launch)"
MEM_OUT="$("$APP_BIN" --bench-mem)"
echo "$MEM_OUT"
python3 - "$MEM_OUT" <<'PY'
import re, sys
m = re.search(r"SUTTO_MEMORY_FOOTPRINT bytes=(\d+) mib=([0-9.]+)", sys.argv[1])
if not m:
    print("ERROR: missing memory output")
    sys.exit(1)
raw_bytes = int(m.group(1))
mib = float(m.group(2))
if raw_bytes == 0:
    print("ERROR: task_info returned 0 bytes")
    sys.exit(1)
if mib > 50.0:
    print(f"ERROR: memory footprint {mib:.2f} MiB exceeds 50 MiB target")
    sys.exit(1)
print(f"SUTTO_MEMORY_CHECK PASS ({mib:.2f} MiB <= 50.00 MiB)")
PY
