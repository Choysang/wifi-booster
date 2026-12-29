#!/usr/bin/env python3
"""Build standalone PC & Mobile release packages and generate bilingual mobile guide (Default EN + ZH)."""

from __future__ import annotations

import html
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RELEASES_DIR = ROOT / "releases"
MOBILE_DIR = ROOT / "mobile"


def minify_js_for_bookmarklet(js_src: str) -> str:
    no_block = re.sub(r"/\*[\s\S]*?\*/", "", js_src)
    lines = [raw.strip() for raw in no_block.splitlines() if raw.strip() and not raw.strip().startswith("//")]
    return "javascript:" + "\n".join(lines)


def generate_mobile_guide_html() -> Path:
    hud_js = (MOBILE_DIR / "fwa_mobile_hud.js").read_text(encoding="utf-8")
    bookmarklet = minify_js_for_bookmarklet(hud_js)
    bm_attr = html.escape(bookmarklet, quote=True)
    bm_text = html.escape(bookmarklet)

    guide_html = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>wifi-booster v2.1 · Mobile FWA Score Finder Setup (EN / 中文)</title>
<style>
  body {{ margin:0; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif; background:#070c18; color:#f8fafc; padding:16px; line-height:1.55; }}
  .wrap {{ max-width:680px; margin:0 auto; }}
  .top {{ display:flex; justify-content:space-between; align-items:center; gap:8px; margin-bottom:12px; }}
  .card {{ background:#11192d; border:1px solid #253459; border-radius:14px; padding:16px; margin-bottom:14px; }}
  h1 {{ font-size:20px; margin:0; }}
  h2 {{ font-size:15px; margin:0 0 8px; color:#38bdf8; }}
  .muted {{ color:#94a3b8; font-size:13px; }}
  .btn {{ display:inline-block; cursor:pointer; background:#2563eb; color:#fff; border:none; border-radius:10px; padding:11px 16px; font-size:15px; font-weight:700; text-decoration:none; }}
  .btn.green {{ background:#16a34a; }}
  .lang {{ cursor:pointer; background:#1e293b; color:#38bdf8; border:1px solid #38bdf8; border-radius:999px; padding:6px 12px; font-weight:700; }}
  textarea {{ width:100%; height:105px; background:#0b1222; color:#93c5fd; border:1px solid #253459; border-radius:10px; padding:10px; font-size:11px; font-family:ui-monospace,monospace; }}
  ol {{ padding-left:20px; margin:6px 0; }}
  li {{ margin-bottom:6px; font-size:14px; }}
  code {{ background:#1e293b; padding:2px 6px; border-radius:5px; color:#7dd3fc; }}
  .hidden {{ display:none; }}
</style>
</head>
<body>
<div class="wrap">
  <div class="top">
    <h1>📱 wifi-booster · Mobile FWA Score Finder</h1>
    <button class="lang" id="lBtn" onclick="toggleL()">中文</button>
  </div>

  <!-- English (Default) -->
  <div id="sec-en">
    <div class="card">
      <div class="muted">Zero-PC, Zero-App, Zero-CORS: Runs right inside your router admin page (<code>http://192.168.8.1</code>) on iOS Safari &amp; Android Chrome. Combines all 12 cellular &amp; thermal factors via our <strong>v2.1 Shannon + Bottleneck-Capped 0–100 Score</strong>, 3-step guide, plain-language metric glossary &amp; 360° compass.</div>
    </div>
    <div class="card">
      <h2>Option 1: iOS / Android Browser Bookmarklet (Recommended · 30s Setup)</h2>
      <p style="margin:6px 0 10px;">
        <button class="btn green" onclick="copyBm('en')">📋 Copy Bookmarklet Code</button>
        <a class="btn" style="margin-left:8px;" href="{bm_attr}" onclick="event.preventDefault();alert('On PC drag this button to your bookmarks bar; on mobile tap the green Copy button.');">⭐ Drag to Bar (PC)</a>
      </p>
      <textarea id="bmCode" readonly>{bm_text}</textarea>
      <ol>
        <li>Tap the green <strong>Copy Bookmarklet Code</strong> button above.</li>
        <li>Bookmark any page in Safari / Chrome and name it <code>FWA Score</code>.</li>
        <li>Edit that bookmark, clear its URL field, paste the copied <code>javascript:...</code> code, and save.</li>
        <li>Connect your phone to your FWA router Wi-Fi and log in to <code>http://192.168.8.1</code> as usual.</li>
        <li>While on the router page, tap your <strong><code>FWA Score</code></strong> bookmark — the full-screen 0–100 Score Finder &amp; 360° Compass opens instantly (with 1-tap EN/中文 switch &amp; audio beep)!</li>
      </ol>
    </div>
    <div class="card">
      <h2>Option 2: Android Termux Full Web Server (Includes 60s Chart &amp; 5s Speed Check)</h2>
      <ol>
        <li>Install Termux on Android and unzip this package.</li>
        <li>Run: <code>bash Android_Termux_Start.sh</code></li>
        <li>Open <code>http://127.0.0.1:8765</code> in your phone browser.</li>
      </ol>
    </div>
  </div>

  <!-- Chinese -->
  <div id="sec-zh" class="hidden">
    <div class="card">
      <div class="muted">零电脑、免装 App、无跨域限制：直接注入路由器后台 <code>http://192.168.8.1</code> 同源运行，支持 iPhone Safari 与 Android Chrome，采用 <strong>v2.1 香农物理容量 + 木桶短板硬封顶 0–100 分模型</strong>，内置 3 步操作引导、白话指标解释与 360° 朝向罗盘！</div>
    </div>
    <div class="card">
      <h2>方式一：iOS / Android 浏览器书签版（推荐 · 30 秒搞定）</h2>
      <p style="margin:6px 0 10px;">
        <button class="btn green" onclick="copyBm('zh')">📋 一键复制书签代码</button>
      </p>
      <ol>
        <li>点击上方绿色 <strong>一键复制书签代码</strong> 按钮。</li>
        <li>在手机浏览器里把任意网页加入书签，改名为 <code>FWA Score</code>（或 <code>5G寻位</code>）。</li>
        <li>编辑刚保存的书签，清空网址栏，粘贴复制的 <code>javascript:...</code> 代码并保存。</li>
        <li>手机连上 CPE 的 Wi-Fi，正常打开 <code>http://192.168.8.1</code> 登录管理后台。</li>
        <li>在后台页面里点一下书签 <strong><code>FWA Score</code></strong>，立刻弹出全屏 0–100 分数寻位仪与 360° 罗盘（右上角支持一键切换中英文）！</li>
      </ol>
    </div>
    <div class="card">
      <h2>方式二：Android Termux 本地完整版（含 60 秒走势图 + 5 秒测速）</h2>
      <ol>
        <li>在安卓安装 Termux 并解压本压缩包。</li>
        <li>执行：<code>bash Android_Termux_Start.sh</code></li>
        <li>手机浏览器打开 <code>http://127.0.0.1:8765</code> 即可。</li>
      </ol>
    </div>
  </div>
</div>
<script>
let cur = "en";
function toggleL() {{
  cur = cur === "en" ? "zh" : "en";
  document.getElementById("sec-en").classList.toggle("hidden", cur !== "en");
  document.getElementById("sec-zh").classList.toggle("hidden", cur !== "zh");
  document.getElementById("lBtn").textContent = cur === "en" ? "中文" : "EN";
}}
function copyBm(l) {{
  const el = document.getElementById("bmCode");
  el.select(); el.setSelectionRange(0, el.value.length);
  const msg = l === "zh" ? "✅ 已复制！请去浏览器编辑任意书签并将网址替换为此代码。" : "✅ Copied! Edit any bookmark in your browser and replace its URL with this code.";
  if (navigator.clipboard) navigator.clipboard.writeText(el.value).then(() => alert(msg));
  else {{ document.execCommand("copy"); alert(msg); }}
}}
</script>
</body>
</html>
"""
    # Clean old Chinese-only guide filename if present
    old_cn = MOBILE_DIR / "手机零电脑使用向导.html"
    if old_cn.exists():
        old_cn.unlink()
    out_path = MOBILE_DIR / "mobile-setup-guide.html"
    out_path.write_text(guide_html, encoding="utf-8")
    return out_path


def write_zip(zip_path: Path, file_map: list[tuple[Path, str]], text_files: list[tuple[str, str]]) -> None:
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for src, arcname in file_map:
            if not src.is_file():
                raise FileNotFoundError(f"Missing package asset: {src}")
            zf.write(src, arcname=arcname)
        for arcname, content in text_files:
            zf.writestr(arcname, content.encode("utf-8"))


def build_all() -> tuple[Path, Path]:
    guide_path = generate_mobile_guide_html()

    pc_readme = """wifi-booster v2.1 — PC Package (English Default / 支持一键切换中文)
================================================================================

[1. Visual Web FWA Signal Score Finder — Works on BOTH PC & Phone on Same Wi-Fi]
- Windows: Double-click  launchers\\6_网页版FWA寻位仪_电脑手机通用_双击运行.bat
- macOS / Linux: Run     python3 scripts/fwa_web_finder.py
- Opens a Score-First guided dashboard (default English, 1-click EN/中文 switch):
  * Interactive 4-Step Action Guide Bar (always tells you what to do next)
  * Physics-grounded v2.1 0-100 Score (Shannon non-linear SINR + multiplicative
    airtime capacity + non-linear RSRP + water-bucket hard caps for fatal issues)
  * Plain-language "Expected Experience" line + instant BEST / WORSE verdict
  * 360° interactive 8-direction Score Compass + Web Audio Aiming Beep
  * Saved Spots Leaderboard + 5s Real QoE Speed/Ping Calibration (flags tower congestion)
  * Expandable 12-Factor Plain-Language Metric Guide & Formula Breakdown
- Phone Access: Open the http://192.168.x.x:8765 URL shown in the terminal on
  your phone browser (same Wi-Fi). If Windows Firewall blocks it, right-click
  and run launchers\\7_允许手机局域网访问8765端口_右键管理员运行.bat as Admin.

[2. Full Network Bottleneck Audit & Safe PC Optimizer (Windows 1-Click)]
- launchers\\1_全自动网络诊断与生成基线_双击运行.bat (Strict sequential 4-step + 50ms jitter + RRUL + IPv6 blackhole)
- launchers\\3_优化电脑网络_右键管理员运行.bat (Driver enum check + 60s disconnect auto-rollback watchdog + disable P2P upload)
- launchers\\4_还原电脑网络默认设置_右键管理员运行.bat (1-click rollback)
- launchers\\2_改后复测并生成对比表_双击运行.bat (Generates before/after Markdown table)
- launchers\\5_实时5G寻位测信号_双击运行.bat (Zero-Python PowerShell terminal finder, v2.1 scoring)

GitHub: https://github.com/Choysang/wifi-booster
"""

    mobile_readme = """wifi-booster v2.1 — Mobile Package (iOS & Android · Default EN / 中文切换)
================================================================================

[Option 1: Zero-PC Browser Bookmarklet (iPhone Safari & Android Chrome)]
1. Open  mobile-setup-guide.html  in your phone browser (1-click EN/中文 toggle).
2. Tap "Copy Bookmarklet Code".
3. Bookmark any page as "FWA Score", edit it, and replace its URL with the copied code.
4. Connect to your 5G/4G CPE Wi-Fi and log in to http://192.168.8.1 as usual.
5. Tap the "FWA Score" bookmark — instant full-screen v2.1 0-100 Score Finder,
   3-step guide, plain-language metric explanations, 360° Orientation Compass,
   Audio Beep, Thermal/IPv6 Blackhole hard-cap alerts & Spot Ranking!
   (Same-origin = Zero CORS, Zero PC needed, Zero password saved!)

[Option 2: Android Termux Full Web Server (Includes 60s Chart & 5s Real QoE Check)]
1. Install Termux on Android and unzip this folder.
2. Run:  bash Android_Termux_Start.sh
3. Open  http://127.0.0.1:8765  in your phone browser.

[Option 3: With a PC on Same Wi-Fi]
Run the PC package's web launcher and open http://<PC_LAN_IP>:8765 on your phone.

GitHub: https://github.com/Choysang/wifi-booster
"""

    # Remove older versioned ZIPs so releases/ stays clean
    for old_zip in RELEASES_DIR.glob("wifi-booster-*-v2.0.zip"):
        old_zip.unlink()

    pc_zip = RELEASES_DIR / "wifi-booster-PC-v2.1.zip"
    pc_files = [
        (ROOT / "scripts" / "fwa_web_finder.py", "wifi-booster-PC/scripts/fwa_web_finder.py"),
        (ROOT / "scripts" / "fwa_web_ui.html", "wifi-booster-PC/scripts/fwa_web_ui.html"),
        (ROOT / "scripts" / "net_audit.ps1", "wifi-booster-PC/scripts/net_audit.ps1"),
        (ROOT / "scripts" / "net_audit.sh", "wifi-booster-PC/scripts/net_audit.sh"),
        (ROOT / "scripts" / "optimize_pc_network.ps1", "wifi-booster-PC/scripts/optimize_pc_network.ps1"),
        (ROOT / "scripts" / "cpe_signal_finder.ps1", "wifi-booster-PC/scripts/cpe_signal_finder.ps1"),
        (ROOT / "scripts" / "cpe_providers.ps1", "wifi-booster-PC/scripts/cpe_providers.ps1"),
        (ROOT / "scripts" / "compare_baselines.py", "wifi-booster-PC/scripts/compare_baselines.py"),
        (ROOT / "launchers" / "1_全自动网络诊断与生成基线_双击运行.bat", "wifi-booster-PC/launchers/1_全自动网络诊断与生成基线_双击运行.bat"),
        (ROOT / "launchers" / "2_改后复测并生成对比表_双击运行.bat", "wifi-booster-PC/launchers/2_改后复测并生成对比表_双击运行.bat"),
        (ROOT / "launchers" / "3_优化电脑网络_右键管理员运行.bat", "wifi-booster-PC/launchers/3_优化电脑网络_右键管理员运行.bat"),
        (ROOT / "launchers" / "4_还原电脑网络默认设置_右键管理员运行.bat", "wifi-booster-PC/launchers/4_还原电脑网络默认设置_右键管理员运行.bat"),
        (ROOT / "launchers" / "5_实时5G寻位测信号_双击运行.bat", "wifi-booster-PC/launchers/5_实时5G寻位测信号_双击运行.bat"),
        (ROOT / "launchers" / "6_网页版FWA寻位仪_电脑手机通用_双击运行.bat", "wifi-booster-PC/launchers/6_网页版FWA寻位仪_电脑手机通用_双击运行.bat"),
        (ROOT / "launchers" / "7_允许手机局域网访问8765端口_右键管理员运行.bat", "wifi-booster-PC/launchers/7_允许手机局域网访问8765端口_右键管理员运行.bat"),
        (ROOT / "references" / "diagnosis-protocol.md", "wifi-booster-PC/references/diagnosis-protocol.md"),
        (ROOT / "references" / "cpe-rf-and-ipv6.md", "wifi-booster-PC/references/cpe-rf-and-ipv6.md"),
    ]
    write_zip(pc_zip, pc_files, [("wifi-booster-PC/README.txt", pc_readme)])

    mobile_zip = RELEASES_DIR / "wifi-booster-Mobile-v2.1.zip"
    mobile_files = [
        (guide_path, "wifi-booster-Mobile/mobile-setup-guide.html"),
        (MOBILE_DIR / "fwa_mobile_hud.js", "wifi-booster-Mobile/fwa_mobile_hud.js"),
        (MOBILE_DIR / "Android_Termux_一键启动.sh", "wifi-booster-Mobile/Android_Termux_Start.sh"),
        (ROOT / "scripts" / "fwa_web_finder.py", "wifi-booster-Mobile/fwa_web_finder.py"),
        (ROOT / "scripts" / "fwa_web_ui.html", "wifi-booster-Mobile/fwa_web_ui.html"),
    ]
    write_zip(mobile_zip, mobile_files, [("wifi-booster-Mobile/README.txt", mobile_readme)])

    print(f"Built PC package    : {pc_zip} ({pc_zip.stat().st_size:,} bytes)")
    print(f"Built Mobile package: {mobile_zip} ({mobile_zip.stat().st_size:,} bytes)")
    return pc_zip, mobile_zip


if __name__ == "__main__":
    build_all()
