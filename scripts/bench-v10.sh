#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/build/Sutto.app/Contents/MacOS/Sutto"
IDLE_SECONDS="${1:-60}"

if [[ ! -x "$APP_BIN" ]]; then
  echo "ERROR: $APP_BIN not found. Run scripts/build-app.sh 1.0.0 first." >&2
  exit 1
fi

echo "==> [1/5] Unit tests"
swift test --package-path "$ROOT_DIR"

echo "==> [2/5] Launch (30 runs) & editor-only memory (10s)"
bash "$ROOT_DIR/scripts/bench-v01.sh" 30

echo "==> [3/5] Standard preview, split update, DOM patch, and settled split memory"
bash "$ROOT_DIR/scripts/bench-v02.sh" 10

echo "==> [4/5] Typing latency, GUI E2E, live WKWebView extensions, and 50x toggle stress test"
"$APP_BIN" --bench-typing
"$APP_BIN" --bench-e2e-gui
"$APP_BIN" --bench-extensions
"$APP_BIN" --bench-toggle-50

echo "==> [5/5] Idle CPU over ${IDLE_SECONDS}s after live split preview render (target < 0.5% of 1 core)"
python3 - "$APP_BIN" "$IDLE_SECONDS" <<'PY'
import re, select, subprocess, sys, time

bin_path = sys.argv[1]
idle_secs = int(sys.argv[2])

def get_webkit_pids():
    p = subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True)
    return set(int(x) for x in p.stdout.split() if x.isdigit())

def cpu_seconds(pid):
    p = subprocess.run(["ps", "-o", "cputime=", "-p", str(pid)], capture_output=True, text=True)
    if p.returncode != 0:
        return None
    s = p.stdout.strip()
    if not s:
        return None
    m = re.match(r"(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)", s)
    if not m:
        return None
    days = int(m.group(1) or 0)
    hours = int(m.group(2) or 0)
    mins = int(m.group(3) or 0)
    secs = float(m.group(4) or 0.0)
    return days * 86400 + hours * 3600 + mins * 60 + secs

before_wk = get_webkit_pids()
proc = subprocess.Popen(
    [bin_path, "--bench-preview", f"--hold-seconds={idle_secs + 10}"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True
)

# Wait until SUTTO_PREVIEW_BENCH confirms split preview actually rendered before starting idle window
rendered_line = None
deadline = time.monotonic() + 15.0
while time.monotonic() < deadline:
    if proc.poll() is not None:
        err = proc.stderr.read()
        print(f"ERROR: app exited before idle window (rc={proc.returncode}): {err}")
        sys.exit(1)
    rlist, _, _ = select.select([proc.stdout], [], [], 0.5)
    if not rlist:
        continue
    line = proc.stdout.readline()
    if "SUTTO_PREVIEW_BENCH" in line and "marker=true" in line:
        rendered_line = line.strip()
        break

if not rendered_line:
    proc.terminate()
    print("ERROR: did not observe rendered split preview before idle window")
    sys.exit(1)

time.sleep(2.0)
if proc.poll() is not None:
    print(f"ERROR: app exited before idle measurement started (rc={proc.returncode})")
    sys.exit(1)

after_wk = get_webkit_pids()
new_wk = sorted(after_wk - before_wk)
if not new_wk:
    proc.terminate()
    print("ERROR: no WebKit helper process detected for split preview")
    sys.exit(1)

tracked = [proc.pid] + new_wk
samples0 = [cpu_seconds(pid) for pid in tracked]
if any(v is None for v in samples0):
    proc.terminate()
    print("ERROR: failed to read initial CPU time for tracked processes")
    sys.exit(1)

t0 = time.monotonic()
time.sleep(idle_secs)
t1 = time.monotonic()

if proc.poll() is not None:
    print(f"ERROR: app exited during idle window (rc={proc.returncode})")
    sys.exit(1)

samples1 = [cpu_seconds(pid) for pid in tracked]
if any(v is None for v in samples1):
    proc.terminate()
    print("ERROR: tracked process vanished during idle window")
    sys.exit(1)

proc.terminate()
try:
    proc.wait(timeout=5)
except subprocess.TimeoutExpired:
    proc.kill()

elapsed = max(0.1, t1 - t0)
delta_cpu = max(0.0, sum(samples1) - sum(samples0))
avg_pct = (delta_cpu / elapsed) * 100.0
print(f"SUTTO_IDLE_CPU window_s={elapsed:.1f} tracked_pids={len(tracked)} (app+webkit={len(new_wk)}) cpu_s={delta_cpu:.3f} avg_cpu_pct={avg_pct:.3f}% (target < 0.500%)")
if avg_pct >= 0.5:
    sys.exit(1)
PY
