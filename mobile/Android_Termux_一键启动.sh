#!/usr/bin/env bash
# Android Termux 零电脑本地启动 wifi-booster FWA 寻位仪
set -e
echo "======================================================"
echo " wifi-booster v2.0 Android Termux 本地寻位仪"
echo "======================================================"
if ! command -v python3 >/dev/null 2>&1; then
    echo "正在安装 Python 3（仅需首次运行）..."
    pkg update -y && pkg install -y python
fi
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "启动后请在手机浏览器打开: http://127.0.0.1:8765"
python3 "$SCRIPT_DIR/fwa_web_finder.py" --host 127.0.0.1 --port 8765 --no-browser
