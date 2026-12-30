#!/usr/bin/env bash
# wifi-booster v2.4 — Android Termux Local FWA Signal Score Finder (Zero-PC)
set -e
echo "======================================================"
echo "  wifi-booster v2.4 · Android Termux FWA Score Finder"
echo "======================================================"
if ! command -v python3 >/dev/null 2>&1; then
    echo "Installing Python 3 (first run only)..."
    pkg update -y && pkg install -y python
fi
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "Open in your phone browser: http://127.0.0.1:8765"
python3 "$SCRIPT_DIR/fwa_web_finder.py" --host 127.0.0.1 --port 8765 --no-browser
