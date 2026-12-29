#!/usr/bin/env bash
# wifi-booster v2.3 — macOS / Linux One-Click All-in-One Entry
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$ROOT_DIR/output"
mkdir -p "$OUT_DIR"

echo "=================================================================="
echo "  wifi-booster v2.3 · One-Click All-in-One (macOS / Linux)"
echo "=================================================================="
echo "  [1/4] Sequential Before Baseline Audit"
echo "  [2/4] Visual FWA Signal Score Finder (PC + Mobile Web UI)"
echo "  [3/4] Sequential After Re-Test"
echo "  [4/4] Before vs After Report"
echo "=================================================================="

if [ "${1:-}" = "--finder" ]; then
  exec python3 "$ROOT_DIR/scripts/fwa_web_finder.py"
fi

echo ""
echo "=== [1/4] Running Before Baseline Audit ==="
bash "$ROOT_DIR/scripts/net_audit.sh" before

echo ""
echo "=== [2/4] Launching FWA Signal Score Finder (Optional) ==="
if command -v python3 >/dev/null 2>&1; then
  python3 "$ROOT_DIR/scripts/fwa_web_finder.py" --no-browser &
  FINDER_PID=$!
  sleep 1
  echo "  Open http://127.0.0.1:8765 in your browser (or LAN URL printed above on your phone)."
  read -r -p "  Move/rotate your CPE or tune router channels, then press [Enter] to run After test (or type S to skip): " ANS || true
  kill "$FINDER_PID" 2>/dev/null || true
  wait "$FINDER_PID" 2>/dev/null || true
  if [ "${ANS:-}" = "S" ] || [ "${ANS:-}" = "s" ]; then
    echo "Skipped after re-test."
    exit 0
  fi
fi

echo ""
echo "=== [3/4] Running After Baseline Audit ==="
bash "$ROOT_DIR/scripts/net_audit.sh" after

echo ""
echo "=== [4/4] Done! Logs saved in: $OUT_DIR ==="
ls -la "$OUT_DIR"
