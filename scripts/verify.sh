#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== [1/3] swift test ==="
swift test --package-path "$ROOT_DIR"

echo "=== [2/3] Release build & bundle Sutto.app (${VERSION}) ==="
bash "$ROOT_DIR/scripts/build-app.sh" "$VERSION"

echo "=== [3/3] Release SuttoBench ==="
swift run --package-path "$ROOT_DIR" -c release SuttoBench
