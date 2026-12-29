# wifi-booster

> **Stop blaming Wi-Fi blindly. Find the real bottleneck and the highest-scoring FWA/5G spot in minutes.**  
> **English (Default)** | [中文说明](#中文说明)

An **evidence-first** home Wi-Fi, router, and 5G/4G FWA (CPE) diagnostic toolkit + cross-platform **AI Agent Skill**.  
Now in **v2.1** with a **Physics-Grounded (Shannon Capacity + Water-Bucket Hard Caps) Score-First Visual FWA Signal Finder** that works on **both Mobile (iOS / Android) and PC (Windows / macOS / Linux)**, with 4-step guided prompts, plain-language metric explanations, 5s Real QoE calibration, and 1-click **EN / 中文** switching.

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
| **💻 PC Package** | [releases/wifi-booster-PC-v2.1.zip](releases/wifi-booster-PC-v2.1.zip) | Windows 1-click `.bat` suite (Visual Web FWA Finder v2.1 + Full 4-step Audit + 60s Auto-Rollback PC Tuner + Zero-Python Terminal Finder); macOS/Linux via `python3 scripts/fwa_web_finder.py` |
| **📱 Mobile Package** | [releases/wifi-booster-Mobile-v2.1.zip](releases/wifi-booster-Mobile-v2.1.zip) | **iOS Safari & Android Chrome Zero-PC Bookmarklet** (runs same-origin on `192.168.8.1`, zero CORS, zero app install) + **Android Termux** full local web server |

### What Makes the v2.1 FWA Signal Score Finder Intuitive & Scientifically Sound?
- **Guided Every Step of the Way**: Interactive **4-Step Action Guide Bar** (`Place Near Window` → `Spin 45° & Tap Compass` → `Save & Compare Rooms` → `5s Real-Speed Proof`) + dynamic **"👉 Next action"** coaching + **"✨ Expected Experience"** plain-language summary.
- **Physics-Grounded Scoring (`v2.1` Strong QoE Correlation)**:
  - **Multiplicative Effective Capacity (0–54 pts)**: `Carrier Bandwidth (5G/4G MHz) × Shannon log2(1 + SNR_linear) × MIMO Rank × (1 − BLER)` — mirrors real 5G NR throughput scaling instead of naive linear addition.
  - **Non-Linear Uplink Margin (0–22 pts)**: Captures the sharp real-world RSRP cliff below `-95 dBm` that drives upload Bufferbloat.
  - **Load, Co-Channel Isolation & Stability (0–24 pts)**: RSRQ cell load + neighbor dominance gap + 30s anti-ping-pong stability.
  - **Water-Bucket Hard Caps**: Fatal issues immediately cap the headline score (`IPv6 blackhole ≤54`, `BLER ≥10% ≤48`, `SINR ≤0 dB ≤42`, `RSRP ≤-108 dBm ≤40`, `Modem Temp ≥85°C ≤65`) so a bad experience can never hide behind a green score.
  - **5s Real QoE Calibration**: Verifies actual Cloudflare download + 1.1.1.1 ping/jitter/loss and explicitly flags **cell-tower congestion** when RF score ≥78 yet real speed <30 Mbps (plus reminds you to verify indoor 5 GHz Wi-Fi backhaul at your desk).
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
- **PC (Windows)**: Unzip `wifi-booster-PC-v2.1.zip` and double-click `launchers\6_网页版FWA寻位仪_电脑手机通用_双击运行.bat` (macOS/Linux: `python3 scripts/fwa_web_finder.py`). Open the LAN URL on your phone if on the same Wi-Fi.
- **Mobile (Zero-PC)**: Unzip `wifi-booster-Mobile-v2.1.zip`, open `mobile-setup-guide.html` in Safari/Chrome, copy the bookmarklet, log in to `http://192.168.8.1`, and tap your saved `FWA Score` bookmark.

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
- **电脑端完整包**：[releases/wifi-booster-PC-v2.1.zip](releases/wifi-booster-PC-v2.1.zip)
  - 双击 `launchers\6_网页版FWA寻位仪_电脑手机通用_双击运行.bat` 启动可视化网页版（支持电脑本机 + 手机同 Wi-Fi 打开；若防火墙拦截可右键管理员运行 `7_允许手机局域网访问8765端口`）
  - 内置 4 步交互式操作引导条、v2.1 香农容量+木桶短板硬封顶打分、12 项白话指标解释、5 秒实测体感分校核（自动识别高信号低网速的基站拥堵），以及严格串行 4 步诊断与 60 秒断网自动回滚网卡调优
- **手机端独立包**：[releases/wifi-booster-Mobile-v2.1.zip](releases/wifi-booster-Mobile-v2.1.zip)
  - **iOS / Android 零电脑零 App 书签版**：打开 `mobile-setup-guide.html` 一键复制书签代码，登录 `http://192.168.8.1` 后点书签即弹出全屏 v2.1 分数寻位仪 + 3 步操作引导 + 白话指标解释 + 360° 朝向罗盘 + 音频蜂鸣（同源无 CORS、不存密码）
  - **Android Termux 本地完整版**：解压后执行 `bash Android_Termux_Start.sh`，浏览器打开 `http://127.0.0.1:8765`

### 核心亮点
- **科学打分 × 新手直觉**：采用 **香农非线性 SINR 曲线 × MIMO × (1−BLER) 乘性有效容量 + 非线性上行 RSRP 曲线 + 木桶短板硬封顶（IPv6 黑洞≤54、BLER≥10%≤48、SINR≤0≤42、高温≥85°C≤65）**，并配「5 秒真机验速（Real QoE）」与书桌 Wi-Fi 回程核对，让 0–100 分与真实上网流畅度强正相关。
- 完整脱敏实测探索报告与竞品对标见 [docs/EXPLORATION_REPORT.md](docs/EXPLORATION_REPORT.md)。
