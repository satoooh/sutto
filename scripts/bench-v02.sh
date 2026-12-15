#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/build/Sutto.app/Contents/MacOS/Sutto"
RUNS="${1:-10}"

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

echo "==> Running ${RUNS} end-to-end WKWebView preview & split update runs (100 KiB Japanese Markdown)"
python3 - "$APP_BIN" "$RUNS" <<'PY'
import math, re, subprocess, sys

bin_path = sys.argv[1]
runs = int(sys.argv[2])
first_ms_list, split_ms_list, dom_ms_list = [], [], []
errors = 0

for i in range(runs):
    p = subprocess.run([bin_path, "--bench-preview"], capture_output=True, text=True, timeout=20)
    m = re.search(
        r"SUTTO_PREVIEW_BENCH bytes=(\d+) first_preview_ms=([0-9.]+) split_update_ms=([0-9.]+) dom_patch_ms=([0-9.]+) shell_loads=(\d+) patches=(\d+) blocks=(\d+) loaded_exts=(\d+) marker=(true|false) app_mib=([0-9.]+) textkit2=(true|false)",
        p.stdout
    )
    if p.returncode != 0 or not m:
        errors += 1
        print(f"  run {i+1}: ERROR rc={p.returncode} out={p.stdout!r} err={p.stderr!r}")
        continue
    shell_loads = int(m.group(5))
    patches = int(m.group(6))
    blocks = int(m.group(7))
    loaded_exts = int(m.group(8))
    marker = m.group(9)
    tk2 = m.group(11)
    if shell_loads != 1 or patches != 2 or blocks < 100 or loaded_exts != 0 or marker != "true" or tk2 != "true":
        errors += 1
        print(f"  run {i+1}: INVARIANT FAIL shell_loads={shell_loads} patches={patches} blocks={blocks} loaded_exts={loaded_exts} marker={marker} tk2={tk2}")
        continue
    first_ms_list.append(float(m.group(2)))
    split_ms_list.append(float(m.group(3)))
    dom_ms_list.append(float(m.group(4)))

if not first_ms_list:
    print("ERROR: zero valid preview runs")
    sys.exit(1)

for arr in (first_ms_list, split_ms_list, dom_ms_list):
    arr.sort()

def pct(arr, q):
    return arr[min(len(arr)-1, max(0, math.ceil(q * len(arr)) - 1))]

first_p95 = pct(first_ms_list, 0.95)
split_p95 = pct(split_ms_list, 0.95)
dom_p95 = pct(dom_ms_list, 0.95)
print(f"SUTTO_PREVIEW_SUMMARY runs={runs} ok={len(first_ms_list)} errors={errors}")
print(f"  first_preview: min={first_ms_list[0]:.2f}ms p50={pct(first_ms_list,0.5):.2f}ms p95={first_p95:.2f}ms max={first_ms_list[-1]:.2f}ms (target <= 500ms)")
print(f"  split_update:  min={split_ms_list[0]:.2f}ms p50={pct(split_ms_list,0.5):.2f}ms p95={split_p95:.2f}ms max={split_ms_list[-1]:.2f}ms (target <= 100ms)")
print(f"  dom_patch:     min={dom_ms_list[0]:.2f}ms p50={pct(dom_ms_list,0.5):.2f}ms p95={dom_p95:.2f}ms max={dom_ms_list[-1]:.2f}ms (target <= 3ms)")

if errors > 0 or first_p95 > 500.0 or split_p95 > 100.0 or dom_p95 > 3.0:
    sys.exit(1)
PY

echo "==> Measuring settled split-mode memory (Sutto + WebKit helper delta)"
python3 - "$APP_BIN" <<'PY'
import re, subprocess, sys, time

def get_webkit_pids():
    p = subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True)
    return set(int(x) for x in p.stdout.split() if x.isdigit())

def phys_footprint_mib(pid):
    p = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True)
    m = re.search(r"phys_footprint:\s*([0-9.]+)\s*(KB|MB|GB|B)", p.stdout)
    if not m:
        m = re.search(r"Footprint:\s*([0-9.]+)\s*(KB|MB|GB|B)", p.stdout)
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2)
    if unit == "KB": return val / 1024.0
    if unit == "MB": return val
    if unit == "GB": return val * 1024.0
    return val / (1024.0 * 1024.0)

before_wk = get_webkit_pids()
proc = subprocess.Popen([sys.argv[1], "--bench-preview", "--hold"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
time.sleep(3.2)
after_wk = get_webkit_pids()
new_wk = sorted(after_wk - before_wk)
wk_mib = 0.0
unmeasured = 0
for pid in new_wk:
    v = phys_footprint_mib(pid)
    if v is None:
        unmeasured += 1
    else:
        wk_mib += v
out, err = proc.communicate(timeout=15)
text = out.decode()
m = re.search(r"SUTTO_PREVIEW_SETTLED app_mib=([0-9.]+)", text)
if not m:
    print("ERROR: missing settled memory output", text)
    sys.exit(1)
app_mib = float(m.group(1))
total_mib = app_mib + wk_mib
print(f"SUTTO_SPLIT_MEMORY app_mib={app_mib:.2f} webkit_helpers={len(new_wk)} unmeasured={unmeasured} webkit_mib={wk_mib:.2f} total_mib={total_mib:.2f} (target <= 150 MiB)")
if unmeasured > 0 or total_mib > 150.0:
    sys.exit(1)
PY
