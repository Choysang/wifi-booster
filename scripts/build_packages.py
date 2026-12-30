#!/usr/bin/env python3
"""Build standalone PC & Mobile release packages, iPhone/Android Userscript, and bilingual guide (Default EN + ZH)."""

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


def generate_userscript() -> Path:
    """Generate mobile/wifi-booster-fwa.user.js for iPhone Safari Userscripts & Android/Desktop extensions."""
    hud_js = (MOBILE_DIR / "fwa_mobile_hud.js").read_text(encoding="utf-8")
    userscript = f"""// ==UserScript==
// @name         wifi-booster FWA 5G Signal Score Finder
// @namespace    https://github.com/Choysang/wifi-booster
// @version      2.4.0
// @description  Auto-adds a 1-tap floating FWA 0-100 Signal Score Finder button on your 5G/4G CPE router admin page (Zero-CORS, iPhone Safari Userscripts + Android/Desktop).
// @match        http://192.168.8.1/*
// @match        http://192.168.0.1/*
// @match        http://192.168.1.1/*
// @grant        none
// @run-at       document-idle
// ==/UserScript==

(function () {{
  "use strict";
  function launchHud() {{
{hud_js}
  }}

  function ensureFloatingBtn() {{
    if (document.getElementById("wb-float-launch")) return;
    const btn = document.createElement("button");
    btn.id = "wb-float-launch";
    btn.textContent = "📶 FWA Score";
    btn.style.cssText =
      "position:fixed;right:14px;bottom:18px;z-index:999998;background:#2563eb;color:#fff;border:2px solid #38bdf8;" +
      "border-radius:999px;padding:10px 16px;font-size:14px;font-weight:800;box-shadow:0 6px 20px rgba(0,0,0,.45);" +
      "cursor:pointer;font-family:-apple-system,BlinkMacSystemFont,sans-serif;";
    btn.onclick = launchHud;
    document.body.appendChild(btn);
  }}

  ensureFloatingBtn();
  setInterval(ensureFloatingBtn, 3000);
}})();
"""
    out_path = MOBILE_DIR / "wifi-booster-fwa.user.js"
    out_path.write_text(userscript, encoding="utf-8", newline="\n")
    return out_path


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
<title>wifi-booster v2.4 · Mobile Setup (Android APK + iPhone Zero-App-Store)</title>
<style>
  body {{ margin:0; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif; background:#070c18; color:#f8fafc; padding:16px; line-height:1.55; }}
  .wrap {{ max-width:720px; margin:0 auto; }}
  .top {{ display:flex; justify-content:space-between; align-items:center; gap:8px; margin-bottom:12px; }}
  .card {{ background:#11192d; border:1px solid #253459; border-radius:14px; padding:16px; margin-bottom:14px; }}
  h1 {{ font-size:20px; margin:0; }}
  h2 {{ font-size:15px; margin:0 0 8px; color:#38bdf8; }}
  .muted {{ color:#94a3b8; font-size:13px; }}
  .btn {{ display:inline-block; cursor:pointer; background:#2563eb; color:#fff; border:none; border-radius:10px; padding:10px 15px; font-size:14px; font-weight:700; text-decoration:none; }}
  .btn.green {{ background:#16a34a; }}
  .lang {{ cursor:pointer; background:#1e293b; color:#38bdf8; border:1px solid #38bdf8; border-radius:999px; padding:6px 12px; font-weight:700; }}
  textarea {{ width:100%; height:100px; background:#0b1222; color:#93c5fd; border:1px solid #253459; border-radius:10px; padding:10px; font-size:11px; font-family:ui-monospace,monospace; }}
  ol {{ padding-left:20px; margin:6px 0; }}
  li {{ margin-bottom:6px; font-size:14px; }}
  code {{ background:#1e293b; padding:2px 6px; border-radius:5px; color:#7dd3fc; }}
  .badge {{ display:inline-block; font-size:11px; padding:2px 8px; border-radius:999px; background:rgba(34,197,94,.16); color:#4ade80; border:1px solid rgba(34,197,94,.4); font-weight:700; margin-left:6px; }}
  .hidden {{ display:none; }}
</style>
</head>
<body>
<div class="wrap">
  <div class="top">
    <h1>📱 wifi-booster v2.4 · Mobile Setup</h1>
    <button class="lang" id="lBtn" onclick="toggleL()">中文</button>
  </div>

  <!-- English (Default) -->
  <div id="sec-en">
    <div class="card">
      <div class="muted"><strong>Android:</strong> Install the standalone <code>.apk</code> directly from GitHub Releases (Zero CORS, Zero PC).<br/><strong>iPhone (No App Store Needed · $0):</strong> Pick the easiest path below — Safari Userscript auto-button, 30s Bookmarklet, or PC-to-iPhone Add-to-Home-Screen.</div>
    </div>

    <div class="card">
      <h2>🤖 Android · Direct APK Install <span class="badge">1-Tap · No ZIP</span></h2>
      <p style="margin:6px 0 10px;">
        <a class="btn green" href="https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-android.apk">⬇️ Download wifi-booster-android.apk</a>
      </p>
      <ol>
        <li>Tap the green button above to download <code>wifi-booster-android.apk</code> directly (no unzip needed).</li>
        <li>Install the APK, connect to your FWA router Wi-Fi, open <strong>wifi-booster</strong>, and enter your router password (RAM only, zero CORS!).</li>
      </ol>
    </div>

    <div class="card">
      <h2>🍎 iPhone Option 1 · Safari Auto-Button via Free Userscripts App <span class="badge">Best Zero-PC iPhone UX</span></h2>
      <p style="margin:6px 0 10px;">
        <a class="btn" href="https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-fwa.user.js">⬇️ Download wifi-booster-fwa.user.js</a>
      </p>
      <ol>
        <li>Install the free open-source <strong>Userscripts</strong> app from the iOS App Store and enable it in <em>Settings → Safari → Extensions</em>.</li>
        <li>Tap the blue button above to download <code>wifi-booster-fwa.user.js</code> directly (no ZIP!) and save it into your Userscripts folder in iOS Files.</li>
        <li>Connect to your FWA Wi-Fi and open <code>http://192.168.8.1</code> in Safari as usual — a floating <strong><code>📶 FWA Score</code></strong> button appears automatically! Log in and tap it.</li>
      </ol>
    </div>

    <div class="card">
      <h2>🍎 iPhone / Android Option 2 · Zero-App Browser Bookmarklet (30s Setup)</h2>
      <p style="margin:6px 0 10px;">
        <button class="btn green" onclick="copyBm('en')">📋 Copy Bookmarklet Code</button>
        <a class="btn" style="margin-left:8px;" href="{bm_attr}" onclick="event.preventDefault();alert('On PC drag this button to your bookmarks bar; on mobile tap the green Copy button.');">⭐ Drag to Bar (PC)</a>
      </p>
      <textarea id="bmCode" readonly>{bm_text}</textarea>
      <ol>
        <li>Tap <strong>Copy Bookmarklet Code</strong> above.</li>
        <li>Bookmark any page in Safari / Chrome and name it <code>FWA Score</code>.</li>
        <li>Edit that bookmark, clear its URL, paste the copied <code>javascript:...</code> code, and save.</li>
        <li>Log in to <code>http://192.168.8.1</code> on your FWA Wi-Fi, then tap your <strong><code>FWA Score</code></strong> bookmark!</li>
      </ol>
    </div>

    <div class="card">
      <h2>💻 iPhone Option 3 · With a PC on Same Wi-Fi (Includes 10s DL+UL Proof!)</h2>
      <ol>
        <li>Double-click <code>OneClick_WifiBooster.bat</code> on your PC (port 8765 opens automatically).</li>
        <li>Open the printed <code>http://192.168.x.x:8765</code> URL in iPhone Safari.</li>
        <li>Tap Safari's <strong>Share → Add to Home Screen</strong> to keep it as a full-screen icon!</li>
      </ol>
    </div>

    <div class="card">
      <h2>🛠️ Android Termux Full Local Server (Optional)</h2>
      <ol>
        <li>Install Termux, unzip this folder, and run <code>bash Android_Termux_Start.sh</code>.</li>
        <li>Open <code>http://127.0.0.1:8765</code> in your phone browser.</li>
      </ol>
    </div>
  </div>

  <!-- Chinese -->
  <div id="sec-zh" class="hidden">
    <div class="card">
      <div class="muted"><strong>Android 用户：</strong>直接在 GitHub Releases 下载安装 <code>.apk</code>（原生直连零 CORS、免电脑）。<br/><strong>iPhone 用户（无需上架 App Store · 0 元成本）：</strong>推荐下方三种零门槛方式——Safari 免费扩展自动弹窗、30 秒书签版、或电脑同 Wi-Fi 添加到主屏幕。</div>
    </div>

    <div class="card">
      <h2>🤖 Android · 直接安装 APK <span class="badge">免解压 · 一键安装</span></h2>
      <p style="margin:6px 0 10px;">
        <a class="btn green" href="https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-android.apk">⬇️ 直接下载 wifi-booster-android.apk</a>
      </p>
      <ol>
        <li>点上方绿色按钮直接下载 <code>wifi-booster-android.apk</code>（无需解压）并安装。</li>
        <li>连上 FWA 路由器 Wi-Fi，打开 App 输入路由器密码即可直连（不存密码、无跨域限制）。</li>
      </ol>
    </div>

    <div class="card">
      <h2>🍎 iPhone 方案一：免费 Safari 扩展自动弹出按钮 <span class="badge">iPhone 零电脑最顺手</span></h2>
      <p style="margin:6px 0 10px;">
        <a class="btn" href="https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-fwa.user.js">⬇️ 直接下载 wifi-booster-fwa.user.js</a>
      </p>
      <ol>
        <li>在苹果 App Store 免费下载开源插件 <strong>Userscripts</strong>，并在 <em>设置 → Safari 浏览器 → 扩展</em> 中开启。</li>
        <li>点上方蓝色按钮直接下载单文件 <code>wifi-booster-fwa.user.js</code>（无需解压），放进 iOS「文件」里的 Userscripts 目录。</li>
        <li>以后用 Safari 打开 <code>http://192.168.8.1</code> 登录后台，右下角会<strong>自动浮现 <code>📶 FWA Score</code> 按钮</strong>，点一下即弹出全屏寻位仪！</li>
      </ol>
    </div>

    <div class="card">
      <h2>🍎 iPhone / 安卓方案二：零装 App 浏览器书签版（30 秒搞定）</h2>
      <p style="margin:6px 0 10px;">
        <button class="btn green" onclick="copyBm('zh')">📋 一键复制书签代码</button>
      </p>
      <ol>
        <li>点击上方绿色 <strong>一键复制书签代码</strong> 按钮。</li>
        <li>把任意网页加入书签改名为 <code>FWA Score</code>，编辑书签清空网址并粘贴代码保存。</li>
        <li>连上 CPE Wi-Fi 登录 <code>http://192.168.8.1</code> 后，点一下 <code>FWA Score</code> 书签即可！</li>
      </ol>
    </div>

    <div class="card">
      <h2>💻 iPhone 方案三：电脑同 Wi-Fi 打开并「添加到主屏幕」（含 10 秒双向验速）</h2>
      <ol>
        <li>电脑双击 <code>OneClick_WifiBooster.bat</code>（自动放行 8765 端口）。</li>
        <li>iPhone Safari 打开终端显示的 <code>http://192.168.x.x:8765</code>。</li>
        <li>点底部分享按钮 → <strong>添加到主屏幕</strong>，以后像原生 App 一样一键全屏打开！</li>
      </ol>
    </div>

    <div class="card">
      <h2>🛠️ Android Termux 本地完整版（可选）</h2>
      <ol>
        <li>安装 Termux 解压后运行 <code>bash Android_Termux_Start.sh</code>，浏览器打开 <code>http://127.0.0.1:8765</code>。</li>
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
    out_path = MOBILE_DIR / "mobile-setup-guide.html"
    out_path.write_text(guide_html, encoding="utf-8", newline="\n")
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
    userscript_path = generate_userscript()
    guide_path = generate_mobile_guide_html()

    pc_readme = """wifi-booster v2.4 — PC Package (One-Click All-in-One · Default EN / 中文 Toggle)
================================================================================

[ONE-CLICK ALL-IN-ONE — Double-Click ONE File!]
- Windows      : Double-click  OneClick_WifiBooster.bat
- macOS / Linux: Run           bash OneClick_WifiBooster.sh

Automatic 5-step pipeline (starts in 5 seconds):
  [1/5] Strict Sequential Before-Baseline Audit (Wi-Fi scan, 50ms jitter, DNS,
        IPv6 blackhole, Path MTU, DL/UL Bufferbloat + RRUL)
  [2/5] Safe PC Network Tuning (single UAC prompt: wireless driver tuning +
        60s disconnect auto-rollback watchdog + disable P2P upload + auto-open
        TCP 8765 firewall for iPhone/Android LAN access)
  [3/5] Auto-detects 5G/4G CPE -> opens Visual FWA Signal Score Finder v2.4
        (PC + Phone on same Wi-Fi, 18-factor Shannon+EN-DC+Cap score, 4-step guide,
        360° compass, 10s DL+UL Proof + Under-Load RF Collapse watch, Step-Back 6s,
        Low-E Glass A/B test & Indoor Stop-Loss) & prints best free Wi-Fi channels
  [4/5] Identical Sequential After-Baseline Re-Test
  [5/5] Auto-generates & opens Before vs After Visual HTML + Markdown Report!

Shortcuts inside the SAME single entry (during the 5-second countdown):
  - Press [Enter] (or wait 5s): Full 5-step All-in-One automatic run
  - Press [F]                 : Open Visual FWA Signal Score Finder directly
  - Press [R]                 : 1-Click Rollback PC network settings

GitHub & Android APK Releases: https://github.com/Choysang/wifi-booster/releases
"""

    mobile_readme = """wifi-booster v2.4 — Mobile Package (Android + iPhone Zero-App-Store · Default EN)
================================================================================

[Android — Direct APK Install (Recommended)]
Download wifi-booster-android.apk from:
  https://github.com/Choysang/wifi-booster/releases
(Native HTTP direct to 192.168.8.1 — zero CORS, zero PC, zero bookmarks!)

[iPhone (No App Store Needed · $0)]
Option 1 (Auto-Button · Best Zero-PC iPhone UX):
  1. Install free open-source "Userscripts" from the iOS App Store and enable it in Safari Extensions.
  2. Copy wifi-booster-fwa.user.js into your Userscripts folder in iOS Files.
  3. Open http://192.168.8.1 in Safari -> a floating "FWA Score" button appears automatically!

Option 2 (Zero App Install · 30s Safari Bookmarklet):
  Open mobile-setup-guide.html in Safari, tap "Copy Bookmarklet Code", paste into a bookmark,
  and tap it while logged in to http://192.168.8.1.

Option 3 (With PC on Same Wi-Fi · Full 10s DL+UL Proof):
  Double-click OneClick_WifiBooster.bat on PC, open http://<PC_LAN_IP>:8765 in iPhone Safari,
  and tap Share -> Add to Home Screen!

[Android Termux Full Local Server (Optional)]
  bash Android_Termux_Start.sh  -> open http://127.0.0.1:8765

GitHub: https://github.com/Choysang/wifi-booster
"""

    for old_zip in (
        list(RELEASES_DIR.glob("wifi-booster-*-v2.0.zip"))
        + list(RELEASES_DIR.glob("wifi-booster-*-v2.1.zip"))
        + list(RELEASES_DIR.glob("wifi-booster-*-v2.2.zip"))
        + list(RELEASES_DIR.glob("wifi-booster-*-v2.3.zip"))
    ):
        old_zip.unlink()

    pc_zip = RELEASES_DIR / "wifi-booster-PC-v2.4.zip"
    pc_files = [
        (ROOT / "OneClick_WifiBooster.bat", "wifi-booster-PC/OneClick_WifiBooster.bat"),
        (ROOT / "OneClick_WifiBooster.sh", "wifi-booster-PC/OneClick_WifiBooster.sh"),
        (ROOT / "scripts" / "wifi_booster_all_in_one.ps1", "wifi-booster-PC/scripts/wifi_booster_all_in_one.ps1"),
        (ROOT / "scripts" / "fwa_web_finder.py", "wifi-booster-PC/scripts/fwa_web_finder.py"),
        (ROOT / "scripts" / "fwa_web_ui.html", "wifi-booster-PC/scripts/fwa_web_ui.html"),
        (ROOT / "scripts" / "net_audit.ps1", "wifi-booster-PC/scripts/net_audit.ps1"),
        (ROOT / "scripts" / "net_audit.sh", "wifi-booster-PC/scripts/net_audit.sh"),
        (ROOT / "scripts" / "optimize_pc_network.ps1", "wifi-booster-PC/scripts/optimize_pc_network.ps1"),
        (ROOT / "scripts" / "cpe_signal_finder.ps1", "wifi-booster-PC/scripts/cpe_signal_finder.ps1"),
        (ROOT / "scripts" / "cpe_providers.ps1", "wifi-booster-PC/scripts/cpe_providers.ps1"),
        (ROOT / "scripts" / "compare_baselines.py", "wifi-booster-PC/scripts/compare_baselines.py"),
        (ROOT / "references" / "diagnosis-protocol.md", "wifi-booster-PC/references/diagnosis-protocol.md"),
        (ROOT / "references" / "cpe-rf-and-ipv6.md", "wifi-booster-PC/references/cpe-rf-and-ipv6.md"),
    ]
    write_zip(pc_zip, pc_files, [("wifi-booster-PC/README.txt", pc_readme)])

    mobile_zip = RELEASES_DIR / "wifi-booster-Mobile-v2.4.zip"
    mobile_files = [
        (guide_path, "wifi-booster-Mobile/mobile-setup-guide.html"),
        (userscript_path, "wifi-booster-Mobile/wifi-booster-fwa.user.js"),
        (MOBILE_DIR / "fwa_mobile_hud.js", "wifi-booster-Mobile/fwa_mobile_hud.js"),
        (MOBILE_DIR / "Android_Termux_Start.sh", "wifi-booster-Mobile/Android_Termux_Start.sh"),
        (ROOT / "scripts" / "fwa_web_finder.py", "wifi-booster-Mobile/fwa_web_finder.py"),
        (ROOT / "scripts" / "fwa_web_ui.html", "wifi-booster-Mobile/fwa_web_ui.html"),
    ]
    write_zip(mobile_zip, mobile_files, [("wifi-booster-Mobile/README.txt", mobile_readme)])

    print(f"Built Userscript    : {userscript_path} ({userscript_path.stat().st_size:,} bytes)")
    print(f"Built PC package    : {pc_zip} ({pc_zip.stat().st_size:,} bytes)")
    print(f"Built Mobile package: {mobile_zip} ({mobile_zip.stat().st_size:,} bytes)")
    return pc_zip, mobile_zip


if __name__ == "__main__":
    build_all()
