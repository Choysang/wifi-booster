# wifi-booster

> **Stop blaming Wi-Fi blindly. Find the real bottleneck and the highest-scoring FWA/5G spot in minutes.**  
> **English (Default)** | [中文说明](#中文说明)

An **evidence-first** home Wi-Fi, router, and 5G/4G FWA (CPE) diagnostic toolkit + cross-platform **AI Agent Skill**.  
Now in **v2.4** (**English Default** across all UIs, CLI scripts, and reports, with 1-click **EN / 中文** toggle) with a **Single-Entry One-Click All-in-One Launcher (`OneClick_WifiBooster.bat` / `.sh`)** + **Android Direct-Install `.apk` (GitHub Actions auto-built)** + **iPhone Zero-App-Store Suite** (Safari `Userscripts` auto-button, 30s Bookmarklet, or Add-to-Home-Screen) + **18-Factor Physics-Grounded FWA Signal Finder**.

---

## Real-World Verified Results (Before vs After)

Measured sequentially under identical conditions on a real home network (Windows 11 + Intel Wi-Fi 6 AX201 + 5G SA n78 100 MHz FWA CPE, sanitized):

| Metric (Strictly Sequential) | Before (Original Indoor Spot) | After (Window Placement + PC Tuning + IPv6 Fix) | Improvement |
|---|---:|---:|---|
| **5G Signal Power (RSRP)** | `-90 to -92 dBm` | **`-72 dBm`** | **+18 to +20 dB (~100× RF power)** |
| **5G Signal Quality (SINR)** | `4 to 7 dB` (co-channel rival only 5 dB below) | **`13 to 14 dB`** | **2× – 3.5× cleaner signal** |
| **5G MIMO Rank / BLER / CQI** | `Rank 1` / `8%` / `CQI 1` | **`Rank 2` / `0%` / `CQI 8`** | **Dual-stream unlocked, 0% block error** |
| **Sustained Download (Cloudflare 6-stream, 14s)** | `24.19 Mbps` | **`84.37 – 130.96 Mbps`** | **3.5× – 5.4× faster** |
| **1s Peak Download** | `28.18 Mbps` | **`112.56 – 178.39 Mbps`** | **4.0× – 6.3× faster** |
| **DL-Loaded WAN Loss / HTTP p95** | `7.7% loss` / `412.1 ms` | **`0% loss` / `286.4 ms`** | **Zero packet loss, -30.5% tail latency** |
| **Sustained Upload (Cloudflare 4-stream, 14s)** | `7.67 Mbps` | **`16.77 – 18.01 Mbps`** (peak `29.36 Mbps`) | **2.2× – 2.35× faster** |
| **UL-Loaded WAN Latency (P0 Bufferbloat)** | avg `380.2 ms` / p95 `623.7 ms` (RPM `158`) | avg **`61.7 – 182.7 ms`** (RPM **`328 – 972`**) | **2.1× – 6.15× higher responsiveness** |
| **50ms Active-State Jitter (C-DRX Check)** | 1pps idle ping median ~60 ms | Active WAN median **`26.0 ms`** (min `17 ms`), GW jitter **`0.6 ms`** | **60/60 packets, 0% loss** |
| **RRUL Bidirectional Load (4 DL + 4 UL)** | — | **`114.12 Mbps DL + 15.09 Mbps UL = 129.21 Mbps`** | **0% packet loss across GW/WAN/HTTP** |
| **Hidden Hardware/Firmware Catches** | Post-reboot **IPv6 Blackhole** (12/12 DNS timeouts) & **`79°C` windowsill heat alert** | Auto-detected WAN `fe80::` blackhole (fixed to **48.5 ms**) & added real-time thermal warning | Eliminated 1–4s stall & thermal throttling risk |

---

## Standalone Ready-to-Run Packages (PC & Mobile)

Download directly from the `releases/` folder (pure scripts, tiny ~40–65 KB zips, zero bloat):

| Package | File | Best For |
|---|---|---|
| **💻 PC Package** | [releases/wifi-booster-PC-v2.4.zip](releases/wifi-booster-PC-v2.4.zip) | **Single One-Click Entry (`OneClick_WifiBooster.bat` / `.sh`)**: English default, auto-elevates once, runs before-audit → safe PC tuning (60s auto-rollback) + opens mobile port 8765 → Visual FWA Finder v2.4 → after-audit → opens Before/After Visual HTML Report |
| **🤖 Android APK (No ZIP)** | [Direct Download `wifi-booster-android.apk`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-android.apk) | **1-tap direct Android `.apk`** (no unzipping!): native `CapacitorHttp` talks directly to `192.168.8.1` with **zero CORS, zero PC, zero bookmarks** |
| **🍎 iPhone (No ZIP · `$0`)** | [Direct Download `wifi-booster-fwa.user.js`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-fwa.user.js) · [Online Safari Guide](https://choysang.github.io/wifi-booster/) | **Zero-ZIP, Zero-App-Store iPhone flow**: ① 1-tap `.user.js` with free App Store `Userscripts` (auto-pops `📶 FWA Score` on `192.168.8.1`), ② Online Safari 1-tap Copy Bookmarklet, ③ PC-to-iPhone `Add to Home Screen` |

### What Makes the v2.3 One-Click Flow & 18-Factor FWA Signal Score Finder Complete?
- **True One-Click Lazy Mode**: Double-click **`OneClick_WifiBooster.bat`** (Windows) or run **`bash OneClick_WifiBooster.sh`** (macOS/Linux) — wait 5 seconds and all 5 phases run automatically end-to-end (press `F` for Finder-only or `R` for 1-click PC rollback right inside the same entry).
- **10s Bidirectional DL+UL Proof & Under-Load RF Collapse Watch**: Tests **4-stream Download + 3-stream Upload** (TCP slow-start trimmed) + **Idle / DL-Loaded / UL-Loaded Latency & Bufferbloat Grades (`A+ ~ F`)** while polling live CPE RF during load to catch spots that look strong idle yet drop MIMO Rank / spike BLER under real traffic.
- **Built-In Field-Physics Tools (Solves Real Indoor Traps)**:
  - **🚶 Step-Back 6s Sampler**: 4s countdown to put the router down and step 1.5m back, eliminating human-body absorption bias.
  - **🪟 Low-E Metallic Glass A/B Test**: 2-tap Closed vs Open window check catching 10–30 dB Low-E glass attenuation immediately.
  - **5G NSA (EN-DC) 4G Anchor + CA Bandwidth + Physical Tower ID (`gNB / PCI`)**: Ranks rooms by tower & time-of-day to beat peak-hour tower congestion, plus triggers an explicit **Indoor Physical Stop-Loss** verdict (`RSRP ≤ -100 dBm`) telling you when to switch to an external 4×4 MIMO antenna / outdoor CPE instead of wasting time indoors.
  - **Final 5-Point Field Checklist**: Vertical polarization posture, ±5–10 cm $\lambda/2$ standing-wave micro-shift & ≥15 cm clearance from metal frames, ≥50 cm away from water/appliances, daily closed-curtain/rain fade margin check, and desk 5 GHz Wi-Fi + daytime sun-heat check.
- **Guided Every Step of the Way**: Interactive **4-Step Action Guide Bar** (`Place Near Window` → `Spin 45° & Tap Compass` → `Save & Compare Rooms` → `5s Real-Speed Proof`) + dynamic **"👉 Next action"** coaching + **"✨ Expected Experience"** plain-language summary.
- **Physics-Grounded Scoring (Strong QoE Correlation)**:
  - **Multiplicative Effective Capacity (0–54 pts)**: `Carrier Bandwidth (5G/4G MHz) × 3GPP 256QAM-Capped Shannon SINR (^0.65 QoE curve) × MIMO Rank × (1 − BLER)` — mirrors real 5G NR throughput scaling instead of naive linear addition.
  - **Non-Linear Uplink Margin (0–22 pts)**: Captures the sharp real-world RSRP cliff below `-95 dBm` that drives upload Bufferbloat.
  - **Load, Co-Channel Isolation & Stability (0–24 pts)**: RSRQ cell load + neighbor dominance gap + 30s anti-ping-pong stability.
  - **Water-Bucket Hard Caps**: Fatal issues immediately cap the headline score (`IPv6 blackhole ≤54`, `BLER ≥10% ≤48`, `SINR ≤0 dB ≤42`, `RSRP ≤-108 dBm ≤40`, `Modem Temp ≥85°C ≤65`) so a bad experience can never hide behind a green score.
  - **5s Real QoE Calibration**: Verifies actual 4-stream Cloudflare download + idle/loaded ping & Bufferbloat grade and explicitly flags **cell-tower congestion** when RF score ≥78 yet real speed <30 Mbps (plus reminds you to verify indoor 5 GHz Wi-Fi backhaul at your desk).
- **Plain-Language Glossary for All 12 Factors** (tucked cleanly inside an expandable drawer with zero jargon barrier):
  1. Carrier Generation & Bandwidth (`5G SA/NSA` vs `4G`, `100 MHz` vs `20 MHz`, CA) — prevents narrow 4G from falsely outscoring 5G n78
  2. Signal Power (`RSRP`)
  3. Signal-to-Noise Ratio (`SINR`)
  4. Cell Load Quality (`RSRQ`)
  5. MIMO Spatial Streams (`Rank 1 / 2 / 4`)
  6. Block Error Rate (`BLER`) & Modulation (`MCS / CQI / QAM`)
  7. Co-channel Neighbor Dominance Gap (dB)
  8. 30-second Ping-Pong Handover Stability (`PCI flips` + SINR std-dev)
  9. **Modem Temperature Thermal Throttling Monitor** (`≥75°C` warm / `≥82°C` overheat alert)
  10. **Router CPU & Connected Client Load**
  11. **Live Dual-Stack IPv6 Blackhole & CGNAT Watchdog**
  12. **Local CPE Hop RTT & Indoor Wi-Fi Backhaul Check Reminder**
- **Web Audio Acoustic Aiming Beep** + **Multi-Spot PK Leaderboard** + **5s On-Demand Speed & Ping Check**.

---

## Install as an AI Agent Skill

1. **Ask your Agent directly (easiest)**:
   > Please install this Skill: `https://github.com/Choysang/wifi-booster`
2. **CLI install** (requires Node.js for `npx`; the Skill itself does not require Node.js):
   ```bash
   npx skills add Choysang/wifi-booster
   ```
3. **Manual install**: Clone this repo and place the root directory (`SKILL.md`, `references/`, `scripts/`) in your Agent skills folder.

## Usage

### With an AI Agent (Natural Language)
- *"Diagnose my home Wi-Fi and 5G CPE sequentially, find the real bottleneck without blaming Wi-Fi blindly, guide me step by step, and produce a before/after table."*
- *"Help me find the best indoor window spot and orientation for my 5G FWA router using the score finder, and tune my Windows Wi-Fi safely."*
- *"My upload saturates the network and causes lag spikes — run a Bufferbloat, RRUL, and dual-stack IPv6 blackhole audit."*

### Standalone Quick Usage (No AI Needed)
- **PC (Windows — True 1-Click)**: Unzip `wifi-booster-PC-v2.4.zip` and double-click **`OneClick_WifiBooster.bat`** (wait 5s to auto-run all 5 steps; press `F` for FWA Finder only or `R` to rollback). macOS/Linux: `bash OneClick_WifiBooster.sh`.
- **Android (1-Tap APK, No ZIP)**: Download [`wifi-booster-android.apk`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-android.apk) and install directly.
- **iPhone (No ZIP · No App Store · `$0`)**: Open the [Online Safari Guide](https://choysang.github.io/wifi-booster/) directly in iPhone Safari — tap to download [`wifi-booster-fwa.user.js`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-fwa.user.js) (for free App Store **Userscripts** auto-button) or 1-tap copy the Safari Bookmarklet!

---

## Privacy, Credentials & Data Boundaries

- **No API keys or cloud accounts required.**
- **Zero password persistence**: CPE router passwords are held strictly in RAM during your session and logged out cleanly on exit.
- **Network endpoints**: Diagnostic probes only talk to your local gateway, configured/public DNS (`1.1.1.1`, `8.8.8.8`), and Cloudflare speed edge (`speed.cloudflare.com`). Results are stored locally in `output/` (gitignored). Zero telemetry.

---

## Compatibility Matrix

| Target | Status | Notes |
|---|---|---|
| **Windows 11 + PowerShell 5.1 + Python 3.10+** | ✅ Verified on real hardware | Full 4-step audit, 50ms jitter, RRUL, IPv6 blackhole, AX201 tuning + 60s watchdog, Web & Terminal FWA Finder |
| **Mobile Zero-PC Bookmarklet (`mobile/`)** | ✅ Verified API protocol (Tozed/ZLT) | Same-origin injection on `http://192.168.8.1` (iOS Safari / Android Chrome, zero CORS) |
| **5G/4G CPE: Tozed / ZLT (e.g. ZLT X100M)** | ✅ Verified on real hardware | Reads all 12 factors including temperature (`cmd=1016`), CPU (`cmd=1015`), neighbors (`cmd=282`), WAN dual-stack (`cmd=133`) |
| **5G/4G CPE: ZTE / Huawei** | ⚠️ Extensible template (unverified) | Modular provider layer in `scripts/fwa_web_finder.py` & `scripts/cpe_providers.ps1` |
| **macOS / Linux (`scripts/net_audit.sh`)** | ⚠️ Syntax checked (unverified) | Standard POSIX/bash sequential audit (`fwa_web_finder.py` uses pure Python 3 stdlib) |

Run unit tests:
```bash
py -3 -m unittest discover -s tests -v     # Windows
python3 -m unittest discover -s tests -v   # macOS / Linux
```

---

## 中文说明

`wifi-booster` 是一套**证据优先**的家庭 Wi-Fi、路由器与 5G/4G 插卡 CPE（FWA）诊断优化工具集 + 标准 AI Agent Skill，支持 **默认英文 + 一键切换中/英双语（`EN / 中文`）**。

### 分别打包好的独立压缩包（下载解压即用）
- **电脑端一键懒人包**：[releases/wifi-booster-PC-v2.4.zip](releases/wifi-booster-PC-v2.4.zip)（全套默认英文，支持一键切中文）
  - 解压后只看**唯一入口 `OneClick_WifiBooster.bat`**（macOS/Linux 运行 `bash OneClick_WifiBooster.sh`），双击一次 5 秒自动串联：**改前诊断 → 电脑安全调优（60秒回滚 + 自动放行手机端口 8765）→ 自动打开 v2.4 18 因素可视化分数寻位仪 → 改后复测 → 自动弹出改前/改后网页报告**！
- **Android 直接安装版（免解压 `.apk`）**：直接点下载 [`wifi-booster-android.apk`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-android.apk) 安装即可（原生直连 `192.168.8.1`，零 CORS、免电脑、免配书签）。
- **iPhone 免解压、免上架（0 元）**：直接用 iPhone Safari 打开 [在线引导页](https://choysang.github.io/wifi-booster/)（不用下压缩包！），一键下载单文件 [`wifi-booster-fwa.user.js`](https://github.com/Choysang/wifi-booster/releases/latest/download/wifi-booster-fwa.user.js) 配合 App Store 免费 `Userscripts` 自动弹出按钮，或一键复制书签代码！

### 核心亮点
- **科学打分 × 新手直觉**：采用 **香农非线性 SINR 曲线 × MIMO × (1−BLER) 乘性有效容量 + 非线性上行 RSRP 曲线 + 木桶短板硬封顶（IPv6 黑洞≤54、BLER≥10%≤48、SINR≤0≤42、高温≥85°C≤65）**，并配「5 秒真机验速（Real QoE）」与书桌 Wi-Fi 回程核对，让 0–100 分与真实上网流畅度强正相关。
- 完整脱敏实测探索报告与竞品对标见 [docs/EXPLORATION_REPORT.md](docs/EXPLORATION_REPORT.md)。
