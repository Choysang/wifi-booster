#!/usr/bin/env python3
"""wifi-booster v2.3 Cross-Platform FWA/5G CPE Signal Score Finder Web Server.

Pure Python 3.10+ standard library (zero external dependencies).
Scoring model v2.3: 3GPP-256QAM Shannon capacity + multiplicative airtime efficiency +
EN-DC 4G anchor + CA bandwidth + water-bucket hard caps + indoor stop-loss verdict +
10s bidirectional DL/UL Real QoE & under-load RF collapse calibration.
Default language: English (1-click EN/中文 toggle in Web UI).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import platform
import random
import re
import socket
import statistics
import subprocess
import sys
import threading
import time
import urllib.request
import uuid
import webbrowser
from collections import deque
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


def parse_int(val: Any) -> int | None:
    if val is None:
        return None
    s = re.sub(r"[^0-9\-]", "", str(val).strip())
    if not s or s == "-":
        return None
    try:
        return int(s)
    except ValueError:
        return None


def parse_float(val: Any) -> float | None:
    if val is None:
        return None
    m = re.search(r"-?\d+(?:\.\d+)?", str(val).strip())
    if not m:
        return None
    try:
        return float(m.group(0))
    except ValueError:
        return None


def last_csv_number(val: Any) -> float | None:
    if not val:
        return None
    parts = [p.strip() for p in str(val).strip().split(",") if p.strip()]
    return parse_float(parts[-1]) if parts else None


def get_lan_ips(router_ip: str = "192.168.8.1") -> list[str]:
    """Return local LAN IPv4 addresses, prioritizing the NIC reaching router_ip."""
    ips: list[str] = []
    for probe_target in (router_ip, "192.168.1.1", "1.1.1.1"):
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect((probe_target, 80))
            ip = s.getsockname()[0]
            s.close()
            if ip and not ip.startswith("127.") and not ip.startswith("169.254.") and ip not in ips:
                ips.append(ip)
        except OSError:
            pass
    extra: list[str] = []
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip and not ip.startswith("127.") and not ip.startswith("169.254.") and ip not in ips and ip not in extra:
                extra.append(ip)
    except OSError:
        pass
    extra.sort(key=lambda x: (0 if x.startswith("192.168.") else 1, x))
    all_ips = ips + extra
    prefix = ".".join(router_ip.split(".")[:3]) + "." if router_ip.count(".") == 3 else "192.168."
    all_ips.sort(key=lambda x: (0 if x.startswith(prefix) else (1 if x.startswith("192.168.") else 2)))
    return all_ips


def is_cgnat(ip_str: str) -> bool:
    if not ip_str:
        return False
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)\.(\d+)$", ip_str.strip())
    if not m:
        return False
    a, b = int(m.group(1)), int(m.group(2))
    return (a == 100 and 64 <= b <= 127) or a == 10 or (a == 192 and b == 168) or (a == 172 and 16 <= b <= 31)


def _shannon_sinr_eff(sinr_db: float | None) -> float:
    """Map SINR (dB) to [0.05, 1.0] using 3GPP NR 256QAM-capped Shannon + Weber-Fechner QoE concavity.

    Real 5G NR spectral efficiency follows log2(1 + SNR_linear) up to the 3GPP 256QAM ceiling
    (7.406 bits/s/Hz), and perceived user QoE exhibits diminishing returns at very high speeds (^0.65):
      -5 dB -> ~0.15 (near drop)
       0 dB -> ~0.27 (very noisy; also hard-capped <=42)
       5 dB -> ~0.44 (sluggish)
      10 dB -> ~0.61 (fair)
      14 dB -> ~0.75 (strong 64QAM / 130+ Mbps on 100 MHz 2x2 MIMO)
      18 dB -> ~0.87 (fast 256QAM)
      23+dB ->  1.00 (256QAM ceiling)
    """
    if sinr_db is None:
        return 0.55
    clamped = max(-8.0, min(26.0, float(sinr_db)))
    snr_lin = 10.0 ** (clamped / 10.0)
    se = min(7.406, math.log2(1.0 + snr_lin))
    eff = (se / 7.406) ** 0.65
    return max(0.05, min(1.0, eff))


def _rsrp_margin_norm(rsrp_dbm: float | None) -> float:
    """Non-linear RSRP curve [0, 1] reflecting real uplink Tx power headroom.

    Below -105 dBm: cliff drop (uplink bufferbloat & disconnects)
    -95 to -75 dBm: steep real-world gain in UL MCS & stability
    Above -72 dBm : diminishing returns (already saturated)
    """
    if rsrp_dbm is None:
        return 0.5
    x = float(rsrp_dbm)
    if x <= -115.0:
        return 0.0
    if x >= -70.0:
        return 1.0
    # Smooth logistic-like piecewise curve
    if x < -95.0:
        return 0.25 * ((x + 115.0) / 20.0)
    if x < -78.0:
        return 0.25 + 0.62 * ((x + 95.0) / 17.0)
    return 0.87 + 0.13 * ((x + 78.0) / 8.0)


def compute_fwa_score(metrics: dict[str, Any], pci_flips: int, sinr_std: float) -> dict[str, Any]:
    """v2.1 Physics-Grounded FWA Score (0-100): Shannon Capacity + Water-Bucket Caps.

    Structure (designed for strong correlation with real user QoE):
      A. Multiplicative Effective Downlink Capacity (0..54 pts):
         Carrier Capacity (5G/4G + MHz + CA) x Shannon SINR Efficiency x MIMO Rank Factor x (1 - BLER)
      B. Uplink & Coverage Headroom (0..22 pts):
         Non-linear RSRP curve (primary driver of UL MCS & upload bufferbloat resistance)
      C. Quality, Interference Isolation & Stability (0..24 pts):
         - RSRQ cell load (0..6)
         - Co-channel dominance gap (0..8)
         - Stability: zero ping-pong PCI flips & low SINR jitter (0..10)
      D. Water-Bucket Bottleneck Hard Caps & Thermal Penalties:
         Prevents a single fatal issue (IPv6 blackhole, BLER>=10%, SINR<=0dB,
         critical overheating >=85C) from hiding behind a high additive score!
    """
    mode = str(metrics.get("mode") or "")
    is_5g = "5G" in mode.upper()
    is_nsa = bool(metrics.get("is_nsa")) or ("NSA" in mode.upper())
    bw_mhz = parse_int(metrics.get("bandwidth_mhz")) or (40 if is_5g else 15)
    ca_active = bool(metrics.get("ca_active"))
    ca_bw_mhz = parse_int(metrics.get("ca_bandwidth_mhz")) or 0
    rsrp = metrics.get("rsrp")
    rsrq = metrics.get("rsrq")
    sinr = metrics.get("sinr")
    rank = metrics.get("rank")
    bler = metrics.get("bler")
    ul_mcs = metrics.get("ul_mcs")
    anchor_rsrp = metrics.get("anchor_rsrp")
    anchor_sinr = metrics.get("anchor_sinr")
    dom_gap = metrics.get("dominance_gap")
    temp_c = metrics.get("temperature_c")
    dial_time_sec = parse_int(metrics.get("dial_time_sec"))
    ipv6_blackhole = bool(metrics.get("ipv6_blackhole"))

    # A. Multiplicative Effective Capacity (max 54 pts)
    eff_bw = bw_mhz + (ca_bw_mhz if ca_bw_mhz > 0 else (20 if ca_active else 0))
    if is_5g:
        # 100MHz -> 1.0, 60MHz -> 0.86, 40MHz -> 0.76, 20MHz -> 0.62
        bw_factor = min(1.0, 0.48 + 0.52 * math.sqrt(max(5.0, min(100.0, float(eff_bw))) / 100.0))
        if "SA" in mode.upper() and not is_nsa:
            bw_factor = min(1.0, bw_factor + 0.03)
    else:
        # 4G LTE caps lower than 100MHz 5G NR (20MHz LTE -> ~0.55, 10MHz -> ~0.42)
        bw_factor = min(0.66, 0.28 + 0.30 * math.sqrt(max(5.0, min(60.0, float(eff_bw))) / 20.0))
    if ca_active or ca_bw_mhz > 0:
        bw_factor = min(1.0, bw_factor + (0.08 if is_5g else 0.06))

    sinr_eff = _shannon_sinr_eff(sinr)
    if rank is None:
        rank_factor = 0.85
    elif rank >= 4:
        rank_factor = 1.00
    elif rank == 2:
        rank_factor = 0.93
    elif rank == 1:
        rank_factor = 0.66
    else:
        rank_factor = 0.35

    bler_eff = 0.96 if bler is None else max(0.30, 1.0 - (max(0.0, float(bler)) / 100.0) * 2.2)
    # Combine multiplicatively: bad SINR OR bad Rank OR high BLER drags capacity realistically
    capacity_pts = 54.0 * bw_factor * (0.18 + 0.82 * sinr_eff) * rank_factor * bler_eff

    # B. Uplink & Coverage Margin (max 22 pts)
    rsrp_pts = 22.0 * _rsrp_margin_norm(rsrp)

    # C. Load, Isolation & Stability (max 24 pts)
    # 3GPP NR/LTE valid RSRQ is strictly <= 0 dB (some CPE firmwares report bogus positive ints like +2)
    valid_rsrq = float(rsrq) if (rsrq is not None and -43.0 <= float(rsrq) <= 0.0) else None
    rsrq_pts = 3.8 if valid_rsrq is None else max(0.0, min(6.0, ((valid_rsrq + 18.0) / 11.0) * 6.0))
    dom_pts = 6.5 if dom_gap is None else max(0.0, min(8.0, ((float(dom_gap) + 2.0) / 14.0) * 8.0))
    stab_pts = max(0.0, 10.0 - min(6.0, pci_flips * 2.5) - min(4.0, max(0.0, sinr_std - 1.2) * 0.9))

    raw_score = capacity_pts + rsrp_pts + rsrq_pts + dom_pts + stab_pts

    # D. Thermal penalty + Water-Bucket Hard Caps
    thermal_penalty = 0.0
    if temp_c is not None:
        if temp_c >= 85:
            thermal_penalty = 10.0
        elif temp_c >= 82:
            thermal_penalty = 6.0
        elif temp_c >= 78:
            thermal_penalty = 2.0
    score_after_thermal = raw_score - thermal_penalty

    cap_reasons_en: list[str] = []
    cap_reasons_zh: list[str] = []
    cap_limit = 100.0

    if ipv6_blackhole:
        cap_limit = min(cap_limit, 54.0)
        cap_reasons_en.append("Score capped ≤54 due to IPv6 Blackhole (causes 1–4s stalls on every new site)")
        cap_reasons_zh.append("因存在 IPv6 黑洞（每次开新网页卡顿 1–4 秒），总分硬封顶 ≤54 分")
    if bler is not None and bler >= 10:
        cap_limit = min(cap_limit, 48.0)
        cap_reasons_en.append(f"Score capped ≤48 due to severe block errors (BLER {bler}%)")
        cap_reasons_zh.append(f"因误块率过高（BLER {bler}% 导致频繁丢包重传），总分硬封顶 ≤48 分")
    if sinr is not None and sinr <= 0:
        cap_limit = min(cap_limit, 42.0)
        cap_reasons_en.append(f"Score capped ≤42 due to noise floor exceeding signal (SINR {sinr} dB)")
        cap_reasons_zh.append(f"因噪声压过信号（SINR {sinr} dB），总分硬封顶 ≤42 分")
    if rsrp is not None and rsrp <= -108:
        cap_limit = min(cap_limit, 40.0)
        cap_reasons_en.append(f"Score capped ≤40 due to near-disconnect signal ({rsrp} dBm)")
        cap_reasons_zh.append(f"因信号濒临断线边缘（RSRP {rsrp} dBm），总分硬封顶 ≤40 分")
    if temp_c is not None and temp_c >= 85:
        cap_limit = min(cap_limit, 65.0)
        cap_reasons_en.append(f"Score capped ≤65 due to critical overheating ({temp_c:.0f}°C)")
        cap_reasons_zh.append(f"因机身严重过热（{temp_c:.0f}°C 极易热降频掉速），总分硬封顶 ≤65 分")
    if is_nsa and ((anchor_rsrp is not None and anchor_rsrp <= -105) or (anchor_sinr is not None and anchor_sinr <= 0)):
        cap_limit = min(cap_limit, 58.0)
        cap_reasons_en.append(f"Score capped ≤58 due to weak 4G EN-DC anchor leg (RSRP {anchor_rsrp} dBm, SINR {anchor_sinr} dB)")
        cap_reasons_zh.append(f"因 5G NSA 的 4G 锚点腿过弱（RSRP {anchor_rsrp} dBm / SINR {anchor_sinr} dB，极易掉回 4G），总分硬封顶 ≤58 分")

    total = max(0, min(100, round(min(score_after_thermal, cap_limit))))
    indoor_stop_loss = (rsrp is not None and rsrp <= -100) or (sinr is not None and sinr <= 3 and rsrp is not None and rsrp <= -95)

    warnings_en: list[str] = []
    warnings_zh: list[str] = []
    advice_en: list[str] = []
    advice_zh: list[str] = []

    if ipv6_blackhole:
        warnings_en.append("IPv6 Blackhole: Router WAN lost global IPv6 (fe80:: only). Reconnect mobile data in router admin.")
        warnings_zh.append("IPv6 黑洞警报：路由器外网丢失全局 IPv6（仅剩 fe80::），请在后台断开并重连一次移动网络。")
    if temp_c is not None:
        if temp_c >= 82:
            warnings_en.append(f"Overheating ({temp_c:.0f}°C): Keep out of direct sun & raise router base for airflow to prevent throttling.")
            warnings_zh.append(f"高温过热（{temp_c:.0f}°C）：立即避开窗台直射阳光并垫高底部通风，防止热降频掉速。")
        elif temp_c >= 75:
            warnings_en.append(f"Running Warm ({temp_c:.0f}°C): Avoid direct sunlight or curtains blocking vents.")
            warnings_zh.append(f"机身偏热（{temp_c:.0f}°C）：避免阳光直晒或窗帘遮挡散热孔。")
    if pci_flips >= 2:
        warnings_en.append(f"Ping-Pong Handover ({pci_flips} cell flips in 30s): Move slightly to stabilize or lock PCI.")
        warnings_zh.append(f"检测到乒乓切换（30 秒内基站跳变 {pci_flips} 次）：微调位置避开边缘区，或稳定后锁定小区。")
    if is_nsa and ((anchor_rsrp is not None and anchor_rsrp <= -102) or (anchor_sinr is not None and anchor_sinr <= 2)):
        warnings_en.append(f"Weak 5G NSA 4G Anchor ({anchor_rsrp} dBm / SINR {anchor_sinr} dB): May drop 5G aggregation under load.")
        warnings_zh.append(f"5G NSA 4G 锚点偏弱（{anchor_rsrp} dBm / SINR {anchor_sinr} dB）：满载时容易断开 5G 聚合掉回纯 4G。")
    if dial_time_sec is not None and 0 < dial_time_sec < 300:
        warnings_en.append(f"Recent Cellular Reconnect ({dial_time_sec}s ago): Watch for silent drops at this spot.")
        warnings_zh.append(f"检测到近期重拨（{dial_time_sec} 秒前刚重新拨号）：留意该点位是否存在静默掉线。")
    if indoor_stop_loss:
        warnings_en.append("Indoor Physical Limit Reached: If every window (even opened) stays this weak, stop moving indoors and use an external 4×4 MIMO antenna, outdoor PoE CPE, or another carrier SIM.")
        warnings_zh.append("已接近室内信号物理极限：若全屋所有窗位（含开窗）均低于此值，建议停止室内折腾，改用外置 4×4 MIMO 天线、室外防水 CPE 或更换本地信号更好的运营商 SIM 卡。")

    if not is_5g:
        advice_en.append("Currently on 4G LTE — move closer to an outer window to reconnect to faster 5G.")
        advice_zh.append("当前回落到了 4G — 请往朝外窗边或高处移动，争取重新连上大带宽 5G。")
    if dom_gap is not None and dom_gap <= 6 and (sinr is not None and sinr < 12):
        advice_en.append(f"Competing nearby towers (gap {dom_gap} dB) — rotate 45° clockwise and wait 6s so walls shield rival towers.")
        advice_zh.append(f"周边同频基站打架（仅差 {dom_gap} dB）— 顺时针转 45° 停 6 秒，利用墙体挡住反方向干扰塔。")
    if rsrp is not None and rsrp < -88:
        advice_en.append("Weak signal — run the '🪟 Low-E Glass Test' (open vs closed window) and keep ≥15 cm from metal frames.")
        advice_zh.append("信号偏弱 — 建议点下方「🪟 玻璃测试」对比开/关窗排查 Low-E 镀膜衰减，并远离金属窗框 ≥15 cm。")
    if ul_mcs is not None and ul_mcs <= 8 and (rsrp is not None and rsrp < -85):
        advice_en.append(f"Uplink modulation strained (UL_MCS {ul_mcs}) — move closer to window & keep router upright to prevent upload lag.")
        advice_zh.append(f"上行调制偏低（UL_MCS {ul_mcs}）— 请移近窗边并保持机身竖直正放，避免上传卡顿。")
    if rank == 1 and (rsrp is not None and rsrp >= -85):
        advice_en.append("Single-stream mode (Rank 1) — shift 5–10 cm (λ/2 standing wave) or rotate 30°–90° to unlock Rank 2.")
        advice_zh.append("当前单通道（Rank 1）— 沿窗台左右微移 5–10 cm（躲开半波长驻波波谷）或旋转 30°–90° 尝试激活双通道 Rank 2。")
    if valid_rsrq is not None and valid_rsrq <= -14:
        advice_en.append(f"Busy cell tower (RSRQ {valid_rsrq:.0f} dB) — try a window facing another direction to catch a quieter tower.")
        advice_zh.append(f"当前连接的基站较拥堵（RSRQ {valid_rsrq:.0f} dB）— 可换另一扇不同朝向的窗户连接更空闲的物理基站。")
    if not advice_en:
        advice_en.append("Strong spot! Try a ±5 cm micro-shift, step back 1.5m to sample, then run '⚡ 10s DL+UL Proof'.")
        advice_zh.append("表现很棒！建议先左右微移 5 cm 找波峰、用「🚶 退后采样」排除人体遮挡，再跑「⚡ 10秒双向验速」。")

    if total >= 80:
        grade_en, grade_zh = "Excellent", "极佳"
        qoe_en = "Silky smooth: 4K streaming, crisp video calls, low-lag gaming & fast uploads"
        qoe_zh = "丝滑流畅：4K 超清、高清视频会议、低延迟游戏与大文件上传都很稳"
    elif total >= 68:
        grade_en, grade_zh = "Good", "良好"
        qoe_en = "Smooth daily use: HD/4K video & calls work well; fine-tune angle for extra headroom"
        qoe_zh = "日常顺畅：刷视频、开会流畅；微调角度或散热还能再榨出更高峰值"
    elif total >= 52:
        grade_en, grade_zh = "Fair", "一般"
        qoe_en = "Usable with occasional stutter: browsing OK, heavy uploads or calls may spike"
        qoe_zh = "勉强够用：普通浏览还行，但上传文件或打视频容易抖动卡顿，建议继续找窗位"
    else:
        grade_en, grade_zh = "Weak", "较差"
        qoe_en = "Slow or unstable: high risk of buffering & lag spikes — move closer to a window or fix red alerts"
        qoe_zh = "偏慢或不稳定：容易转圈、卡顿丢包 — 请移到窗边高处或先解决上方红色告警"

    return {
        "score": total,
        "grade": grade_en,
        "grade_en": grade_en,
        "grade_zh": grade_zh,
        "qoe_en": qoe_en,
        "qoe_zh": qoe_zh,
        "capped": cap_limit < 100.0,
        "indoor_stop_loss": indoor_stop_loss,
        "fade_margin_db": round(float(rsrp) - (-95.0), 1) if rsrp is not None else None,
        "cap_reasons_en": cap_reasons_en,
        "cap_reasons_zh": cap_reasons_zh,
        "breakdown": {
            "effective_capacity": round(capacity_pts, 1),
            "uplink_rsrp": round(rsrp_pts, 1),
            "rsrq_load": round(rsrq_pts, 1),
            "cochannel_isolation": round(dom_pts, 1),
            "stability": round(stab_pts, 1),
            "thermal_penalty": round(thermal_penalty, 1),
            "hard_cap": None if cap_limit >= 100.0 else int(cap_limit),
        },
        "warnings": warnings_en,
        "warnings_en": warnings_en,
        "warnings_zh": warnings_zh,
        "advice": advice_en,
        "advice_en": advice_en,
        "advice_zh": advice_zh,
    }


def bufferbloat_grade(delta_ms: float | None) -> str:
    """Waveform/Speedtest-style Bufferbloat letter grade from loaded latency increase."""
    if delta_ms is None:
        return "-"
    if delta_ms < 5.0:
        return "A+"
    if delta_ms < 30.0:
        return "A"
    if delta_ms < 60.0:
        return "B"
    if delta_ms < 200.0:
        return "C"
    if delta_ms < 400.0:
        return "D"
    return "F"


def compute_real_qoe_score(
    dl_mbps: float | None,
    ping_avg_ms: float | None,
    ping_jitter_ms: float | None,
    loss_count: int,
    loaded_delta_ms: float | None = None,
    ul_mbps: float | None = None,
    ul_loaded_delta_ms: float | None = None,
    rf_collapsed: bool = False,
) -> dict[str, Any]:
    """Convert actual 10s bidirectional DL/UL speed + idle/loaded ping into a 0-100 Real QoE Score."""
    if dl_mbps is None and ping_avg_ms is None:
        return {"qoe_score": None, "bloat_grade": "-", "ul_bloat_grade": "-", "verdict_en": "Test failed", "verdict_zh": "测速失败"}
    # Downlink term (0..38) + Uplink term (0..14 if measured else folded into DL 50)
    if ul_mbps is not None:
        dl_pts = min(38.0, 38.0 * (math.log10(1.0 + max(0.0, dl_mbps or 0.0)) / math.log10(1.0 + 160.0)))
        ul_pts = min(14.0, 14.0 * (math.log10(1.0 + max(0.0, ul_mbps)) / math.log10(1.0 + 35.0)))
        sp_pts = dl_pts + ul_pts
    else:
        sp_pts = min(50.0, 50.0 * (math.log10(1.0 + max(0.0, dl_mbps or 0.0)) / math.log10(1.0 + 160.0)))
    # Idle Latency term (0..23)
    lat_pts = 12.0
    if ping_avg_ms is not None:
        lat_pts = max(0.0, min(23.0, 23.0 * (1.0 - max(0.0, ping_avg_ms - 22.0) / 165.0)))
    # Worst Loaded Latency / Bufferbloat term (0..15)
    worst_delta = loaded_delta_ms
    if ul_loaded_delta_ms is not None:
        worst_delta = ul_loaded_delta_ms if worst_delta is None else max(worst_delta, ul_loaded_delta_ms)
    bloat_pts = 12.0
    if worst_delta is not None:
        bloat_pts = max(0.0, min(15.0, 15.0 * (1.0 - max(0.0, worst_delta - 10.0) / 190.0)))
    # Jitter + Loss term (0..10)
    jit_pen = min(5.0, max(0.0, (ping_jitter_ms or 0.0) - 8.0) * 0.2)
    loss_pen = min(10.0, loss_count * 4.0)
    stab_pts = max(0.0, 10.0 - jit_pen - loss_pen)
    raw_total = sp_pts + lat_pts + bloat_pts + stab_pts
    if rf_collapsed:
        raw_total = min(raw_total - 10.0, 58.0)
    total = max(0, min(100, round(raw_total)))
    return {
        "qoe_score": total,
        "bloat_grade": bufferbloat_grade(loaded_delta_ms),
        "ul_bloat_grade": bufferbloat_grade(ul_loaded_delta_ms),
        "verdict_en": "Under-Load RF Collapse!" if rf_collapsed else ("Confirmed Fast & Smooth" if total >= 78 else ("Confirmed Good" if total >= 60 else "Real Speed Limited (Check Tower Load / Wi-Fi)")),
        "verdict_zh": "满载瞬间射频掉级！" if rf_collapsed else ("实测极速流畅" if total >= 78 else ("实测表现良好" if total >= 60 else "实测速率受限（可能基站拥堵或 Wi-Fi 隔墙）")),
    }


class CpeClient:
    """Thread-safe CPE API client keeping session credentials strictly in RAM."""

    def __init__(self, demo: bool = False) -> None:
        self.lock = threading.Lock()
        self.demo = demo
        self.provider = "zlt"
        self.router_ip = "192.168.8.1"
        self.username = "admin"
        self._password = ""
        self.session_id = ""
        self.token = ""
        self.logged_in = demo
        self.pci_history: deque[tuple[float, str]] = deque(maxlen=20)
        self.sinr_history: deque[float] = deque(maxlen=15)
        self._demo_step = 0

    def _zlt_post(self, router_ip: str, payload: dict[str, Any], timeout: float = 5.0) -> dict[str, Any]:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        req = urllib.request.Request(
            f"http://{router_ip}/cgi-bin/http.cgi",
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8", errors="replace"))

    def login(self, provider: str, router_ip: str, username: str, password: str) -> dict[str, Any]:
        with self.lock:
            self.provider = provider
            self.router_ip = router_ip.strip() or "192.168.8.1"
            self.username = username.strip() or "admin"
            self._password = password
            self.pci_history.clear()
            self.sinr_history.clear()

            if self.demo or provider == "demo":
                self.demo = True
                self.logged_in = True
                return {"ok": True, "provider": "demo", "router_ip": self.router_ip}

            if provider == "zlt":
                t_resp = self._zlt_post(self.router_ip, {"cmd": 232, "method": "GET", "sessionId": ""})
                if not t_resp.get("success"):
                    raise RuntimeError("Cannot reach ZLT/Tozed router. Connect to its Wi-Fi first.")
                sid = hashlib.sha256(uuid.uuid4().hex.encode("utf-8")).hexdigest()
                pw_hash = hashlib.sha256((str(t_resp.get("token", "")) + password).encode("utf-8")).hexdigest()
                l_resp = self._zlt_post(
                    self.router_ip,
                    {
                        "cmd": 100, "method": "POST", "sessionId": sid, "username": self.username,
                        "passwd": pw_hash, "isAutoUpgrade": "0", "language": "en",
                    },
                )
                if not l_resp.get("success") or not l_resp.get("sessionId"):
                    remain = l_resp.get("login_times")
                    hint = f" (attempts: {remain})" if remain else ""
                    raise RuntimeError(f"Login failed{hint}. Check case-sensitive router password.")
                self.session_id = str(l_resp["sessionId"])
                self.token = str(l_resp.get("token", ""))
                self.logged_in = True
                return {"ok": True, "provider": "zlt", "router_ip": self.router_ip}

            if provider == "zte":
                self.logged_in = True
                return {"ok": True, "provider": "zte", "router_ip": self.router_ip}

            raise RuntimeError(f"Unsupported provider: {provider} (use zlt, zte, or demo)")

    def logout(self) -> None:
        with self.lock:
            if self.provider == "zlt" and self.session_id and not self.demo:
                try:
                    self._zlt_post(
                        self.router_ip,
                        {"cmd": 101, "method": "POST", "sessionId": self.session_id, "token": self.token, "language": "en"},
                        timeout=3.0,
                    )
                except Exception:
                    pass
            self.session_id = ""
            self.token = ""
            self._password = ""
            self.logged_in = False

    def _read_demo(self) -> dict[str, Any]:
        self._demo_step += 1
        phase = (self._demo_step // 4) % 3
        if phase == 0:
            rsrp, sinr, rank, bler, nb_rsrp, temp = -91 + random.randint(-1, 1), 5 + random.randint(-1, 1), 1, 7, -95, 73
        elif phase == 1:
            rsrp, sinr, rank, bler, nb_rsrp, temp = -79 + random.randint(-1, 1), 12 + random.randint(-1, 1), 2, 1, -88, 75
        else:
            rsrp, sinr, rank, bler, nb_rsrp, temp = -72 + random.randint(-1, 1), 18 + random.randint(-1, 1), 2, 0, -86, 71
        return {
            "operator": "DEMO-5G", "mode": "5G(SA)", "is_nsa": False, "band": "n78", "bandwidth_mhz": 100, "ca_active": False, "ca_bandwidth_mhz": 0,
            "pci": "346", "enodeb_id": "3146513", "cell_id": "300311001", "plmn": "51566", "freq": "620640",
            "rsrp": rsrp, "rssi": rsrp + 24, "rsrq": -9, "sinr": sinr,
            "anchor_band": "", "anchor_rsrp": None, "anchor_sinr": None,
            "rank": rank, "bler": bler, "dl_mcs": 15 if rank == 2 else 10, "ul_mcs": 25 if rank == 2 else 18,
            "cqi": 10 if rank == 2 else 3, "max_dl_qam": "64QAM", "max_ul_qam": "64QAM", "dial_time_sec": 7200,
            "neighbors": [{"freq": "620640", "pci": "347", "rsrp": nb_rsrp, "rsrq": -10, "sinr": 2, "same_freq": True}],
            "dominance_gap": rsrp - nb_rsrp, "temperature_c": float(temp), "cpu_pct": round(52.0 + random.uniform(-4, 8), 1),
            "wan_ip": "100.82.0.10", "is_cgnat": True, "wan_ipv6": "2405:8d40:demo::1", "ipv6_blackhole": False,
            "connected_clients": 4, "cpe_hop_ms": round(random.uniform(1.0, 2.5), 1),
            "wan_rx_kbps": round(random.uniform(80, 900), 1), "wan_tx_kbps": round(random.uniform(20, 200), 1),
        }

    def read_metrics(self) -> dict[str, Any]:
        with self.lock:
            if not self.logged_in:
                raise RuntimeError("NOT_LOGGED_IN")
            t0 = time.perf_counter()
            if self.demo or self.provider == "demo":
                raw = self._read_demo()
            elif self.provider == "zlt":
                net = self._zlt_post(self.router_ip, {"cmd": 205, "method": "GET", "sessionId": self.session_id, "language": "en"})
                if not net.get("success"):
                    if self._password:
                        self.lock.release()
                        try:
                            self.login(self.provider, self.router_ip, self.username, self._password)
                        finally:
                            self.lock.acquire()
                        net = self._zlt_post(self.router_ip, {"cmd": 205, "method": "GET", "sessionId": self.session_id, "language": "en"})
                    else:
                        raise RuntimeError("SESSION_EXPIRED")
                cpe_hop_ms = round((time.perf_counter() - t0) * 1000.0, 1)

                nb = self._zlt_post(self.router_ip, {"cmd": 282, "method": "GET", "sessionId": self.session_id, "language": "en"})
                r133 = self._zlt_post(self.router_ip, {"cmd": 133, "method": "GET", "sessionId": self.session_id, "language": "en"})
                cpu_r = self._zlt_post(self.router_ip, {"cmd": 1015, "method": "GET", "sessionId": self.session_id, "language": "en"})
                tmp_r = self._zlt_post(self.router_ip, {"cmd": 1016, "method": "GET", "sessionId": self.session_id, "language": "en"})
                dash = self._zlt_post(self.router_ip, {"cmd": 401, "method": "GET", "sessionId": self.session_id, "language": "en"})

                mode = str(net.get("network_type_str") or "")
                is_5g = ("5G" in mode.upper()) or bool(str(net.get("RSRP_5G") or "").strip())
                freq = str(net.get("FREQ_5G") if is_5g else net.get("FREQ") or "")
                rsrp = parse_int(net.get("RSRP_5G") if is_5g else net.get("RSRP"))
                rssi = parse_int(net.get("RSSI_5G") if is_5g else net.get("RSSI"))
                rsrq_raw = parse_int(net.get("RSRQ_5G") if is_5g else net.get("RSRQ"))
                rsrq = rsrq_raw if (rsrq_raw is not None and -43 <= rsrq_raw <= 0) else None
                sinr = parse_int(net.get("SINR_5G") if is_5g else net.get("SINR"))
                rank = parse_int(net.get("rank_5g") if is_5g else net.get("rank_4g"))
                bler = parse_int(net.get("bler_5g") if is_5g else net.get("bler_4g"))
                bw = parse_int(net.get("bandwidth_5g") if is_5g else net.get("bandwidth"))
                pci = str(net.get("PCI_5G") if is_5g else net.get("PCI") or "")
                band = ("n" + str(net.get("currentband_5g") or "")) if is_5g else ("B" + str(net.get("currentband") or ""))

                neighbors: list[dict[str, Any]] = []
                strongest_co: int | None = None
                nb_raw = str(nb.get("nr_info") if is_5g else nb.get("lte_info") or "").strip()
                if nb_raw:
                    for item in nb_raw.split(";"):
                        parts = [p.strip() for p in item.split(",")]
                        if len(parts) >= 3:
                            n_freq, n_pci = parts[0], parts[1]
                            n_rsrp = parse_int(parts[2])
                            n_rsrq = parse_int(parts[3]) if len(parts) >= 4 else None
                            n_sinr = parse_int(parts[4]) if len(parts) >= 5 else None
                            same = (n_freq == freq)
                            neighbors.append({"freq": n_freq, "pci": n_pci, "rsrp": n_rsrp, "rsrq": n_rsrq, "sinr": n_sinr, "same_freq": same})
                            if same and n_rsrp is not None:
                                if strongest_co is None or n_rsrp > strongest_co:
                                    strongest_co = n_rsrp

                dom_gap = (rsrp - strongest_co) if (rsrp is not None and strongest_co is not None) else None
                wan_ip = str(r133.get("wan_ip") or "")
                wan_v6 = str(r133.get("wan_ipv6_ip") or "")
                v6_dns = str(r133.get("wan_ipv6_dns") or "")
                ipv6_blackhole = bool(v6_dns) and (not wan_v6 or wan_v6.lower().startswith("fe80:"))
                clients = dash.get("dhcp_list_info") if isinstance(dash.get("dhcp_list_info"), list) else []
                ca_bw = parse_int(net.get("ca_bandwidth")) or 0
                ca_active = bool(ca_bw > 0 or str(net.get("ca_state") or "").strip() not in ("", "0", "-") or str(net.get("CA_COMBINATION") or "").strip())
                anchor_rsrp = parse_int(net.get("RSRP")) if is_5g else None
                anchor_sinr = parse_int(net.get("SINR")) if is_5g else None
                is_nsa = ("NSA" in mode.upper()) or (is_5g and anchor_rsrp is not None)
                anchor_band = ("B" + str(net.get("currentband") or "")) if (is_nsa and str(net.get("currentband") or "").strip()) else ""

                raw = {
                    "operator": str(net.get("network_operator") or ""), "mode": mode, "is_nsa": is_nsa, "band": band,
                    "bandwidth_mhz": bw, "ca_active": ca_active, "ca_bandwidth_mhz": ca_bw,
                    "pci": pci, "enodeb_id": str((net.get("ENODEBID_5G") if is_5g else net.get("ENODEBID")) or ""),
                    "cell_id": str((net.get("CELL_ID_5G") if is_5g else net.get("CELL_ID")) or ""),
                    "plmn": str(net.get("PLMN") or ""), "freq": freq,
                    "rsrp": rsrp, "rssi": rssi, "rsrq": rsrq, "sinr": sinr,
                    "anchor_band": anchor_band, "anchor_rsrp": anchor_rsrp, "anchor_sinr": anchor_sinr,
                    "rank": rank, "bler": bler,
                    "dl_mcs": parse_int(net.get("dl_mcs_5g") if is_5g else net.get("dl_mcs")),
                    "ul_mcs": parse_int(net.get("ul_mcs_5g") if is_5g else net.get("ul_mcs")),
                    "cqi": parse_int(net.get("CQI_5G") if is_5g else net.get("CQI")),
                    "max_dl_qam": str(net.get("max_dl_qam_5g") if is_5g else net.get("max_dl_qam") or "-"),
                    "max_ul_qam": str(net.get("max_ul_qam_5g") if is_5g else net.get("max_ul_qam") or "-"),
                    "dial_time_sec": parse_int(net.get("dial_time")),
                    "neighbors": neighbors, "dominance_gap": dom_gap,
                    "temperature_c": last_csv_number(tmp_r.get("graph_temperature")) if tmp_r.get("success") else None,
                    "cpu_pct": last_csv_number(cpu_r.get("graph_usage_rate")) if cpu_r.get("success") else None,
                    "wan_ip": wan_ip, "is_cgnat": is_cgnat(wan_ip), "wan_ipv6": wan_v6, "ipv6_blackhole": ipv6_blackhole,
                    "connected_clients": len(clients), "cpe_hop_ms": cpe_hop_ms,
                    "wan_rx_kbps": round((parse_float(r133.get("netWanRxRate")) or 0.0) * 8.0 / 1000.0, 1),
                    "wan_tx_kbps": round((parse_float(r133.get("netWanTxRate")) or 0.0) * 8.0 / 1000.0, 1),
                }
            elif self.provider == "zte":
                url = f"http://{self.router_ip}/goform/goform_get_cmd_process?isTest=false&cmd=network_type,nr5g_pci,nr5g_action_band,Z5g_rsrp,Z5g_rsrq,Z5g_SINR,lte_rsrp,lte_rsrq,lte_snr,lte_pci,wan_ipaddr&multi_data=1"
                req = urllib.request.Request(url, headers={"Referer": f"http://{self.router_ip}/index.html"})
                with urllib.request.urlopen(req, timeout=5.0) as resp:
                    z = json.loads(resp.read().decode("utf-8", errors="replace"))
                cpe_hop_ms = round((time.perf_counter() - t0) * 1000.0, 1)
                is_5g = bool(str(z.get("Z5g_rsrp") or "").strip())
                z_anchor_rsrp = parse_int(z.get("lte_rsrp")) if is_5g else None
                z_anchor_sinr = parse_int(z.get("lte_snr")) if is_5g else None
                raw = {
                    "operator": "ZTE", "mode": str(z.get("network_type") or ("5G" if is_5g else "4G")),
                    "is_nsa": is_5g and z_anchor_rsrp is not None,
                    "band": str(z.get("nr5g_action_band") or "-"), "bandwidth_mhz": None, "ca_active": False, "ca_bandwidth_mhz": 0,
                    "pci": str(z.get("nr5g_pci") if is_5g else z.get("lte_pci") or ""), "enodeb_id": "", "cell_id": "", "plmn": "", "freq": "-",
                    "rsrp": parse_int(z.get("Z5g_rsrp") if is_5g else z.get("lte_rsrp")), "rssi": None,
                    "rsrq": parse_int(z.get("Z5g_rsrq") if is_5g else z.get("lte_rsrq")),
                    "sinr": parse_int(z.get("Z5g_SINR") if is_5g else z.get("lte_snr")),
                    "anchor_band": "LTE" if (is_5g and z_anchor_rsrp is not None) else "", "anchor_rsrp": z_anchor_rsrp, "anchor_sinr": z_anchor_sinr,
                    "rank": None, "bler": None, "dl_mcs": None, "ul_mcs": None, "cqi": None, "max_dl_qam": "-", "max_ul_qam": "-", "dial_time_sec": None,
                    "neighbors": [], "dominance_gap": None, "temperature_c": None, "cpu_pct": None,
                    "wan_ip": str(z.get("wan_ipaddr") or ""), "is_cgnat": is_cgnat(str(z.get("wan_ipaddr") or "")),
                    "wan_ipv6": "", "ipv6_blackhole": False, "connected_clients": None, "cpe_hop_ms": cpe_hop_ms,
                    "wan_rx_kbps": None, "wan_tx_kbps": None,
                }
            else:
                raise RuntimeError("UNSUPPORTED_PROVIDER")

            now = time.time()
            pci_str = str(raw.get("pci") or "")
            if pci_str:
                self.pci_history.append((now, pci_str))
            while self.pci_history and now - self.pci_history[0][0] > 30.0:
                self.pci_history.popleft()
            pci_flips = sum(1 for i in range(1, len(self.pci_history)) if self.pci_history[i][1] != self.pci_history[i - 1][1])

            if raw.get("sinr") is not None:
                self.sinr_history.append(float(raw["sinr"]))
            sinr_std = round(statistics.pstdev(self.sinr_history), 2) if len(self.sinr_history) >= 3 else 0.0

            eval_res = compute_fwa_score(raw, pci_flips, sinr_std)
            raw["pci_flips_30s"] = pci_flips
            raw["sinr_std"] = sinr_std
            raw["timestamp"] = time.strftime("%H:%M:%S")
            raw.update(eval_res)
            return raw


def _parse_ping_rtts(raw_bytes: bytes) -> list[float]:
    """Decode ping stdout across UTF-8, GBK/CP936 (Chinese Windows), and Latin-1."""
    text = ""
    for enc in ("utf-8", "gbk", "cp936"):
        try:
            text = raw_bytes.decode(enc)
            break
        except UnicodeDecodeError:
            continue
    if not text:
        text = raw_bytes.decode("latin-1", errors="replace")
    return [float(m.group(1)) for m in re.finditer(r"(?:时间|time)\s*[=<]\s*(\d+(?:\.\d+)?)\s*ms", text, re.IGNORECASE)]


def _run_ping_batch(count: int, timeout_sec: float = 12.0) -> list[float]:
    is_win = platform.system().lower() == "windows"
    ping_cmd = ["ping", "-n", str(count), "-w", "1200", "1.1.1.1"] if is_win else ["ping", "-c", str(count), "-W", "2", "1.1.1.1"]
    try:
        res = subprocess.run(ping_cmd, capture_output=True, timeout=timeout_sec)
        return _parse_ping_rtts(res.stdout or b"")
    except Exception:
        return []


def _check_rf_collapse(idle_rf: dict[str, Any] | None, loaded_rfs: list[dict[str, Any]]) -> tuple[bool, str, str]:
    """Compare idle RF vs RF under DL/UL load to catch 'looks good idle, collapses under load'."""
    if not idle_rf or not loaded_rfs:
        return False, "", ""
    notes_en: list[str] = []
    notes_zh: list[str] = []
    idle_5g = "5G" in str(idle_rf.get("mode") or "").upper()
    idle_rank = idle_rf.get("rank")
    idle_sinr = idle_rf.get("sinr")
    idle_bler = idle_rf.get("bler") or 0

    for lr in loaded_rfs:
        if idle_5g and "5G" not in str(lr.get("mode") or "").upper():
            notes_en.append("dropped from 5G to 4G")
            notes_zh.append("满载掉回 4G")
        if idle_rank is not None and lr.get("rank") is not None and lr["rank"] < idle_rank:
            notes_en.append(f"MIMO Rank {idle_rank}→{lr['rank']}")
            notes_zh.append(f"MIMO 降流 Rank {idle_rank}→{lr['rank']}")
        if idle_sinr is not None and lr.get("sinr") is not None and (idle_sinr - lr["sinr"]) >= 5:
            notes_en.append(f"SINR {idle_sinr}→{lr['sinr']} dB")
            notes_zh.append(f"SINR 暴跌 {idle_sinr}→{lr['sinr']} dB")
        if lr.get("bler") is not None and (lr["bler"] - idle_bler) >= 5 and lr["bler"] >= 6:
            notes_en.append(f"BLER {idle_bler}%→{lr['bler']}%")
            notes_zh.append(f"误块率飙升 {idle_bler}%→{lr['bler']}%")

    if notes_en:
        return True, "; ".join(dict.fromkeys(notes_en)), "；".join(dict.fromkeys(notes_zh))
    return False, "", ""


def run_spot_speed_test(demo: bool = False, cpe: CpeClient | None = None) -> dict[str, Any]:
    """v2.3 10s Bidirectional Real QoE + Under-Load RF Collapse Calibration:
    1) Idle RF snapshot + 4-packet Idle Ping to 1.1.1.1
    2) 4-stream parallel 4.5s DL (discards first 1.2s slow-start) + loaded ping + RF sample
    3) 3-stream parallel 3.5s UL (discards first 0.8s slow-start) + loaded ping + RF sample
    """
    if demo:
        time.sleep(1.2)
        qoe = compute_real_qoe_score(134.8, 28.5, 4.8, 0, loaded_delta_ms=18.2, ul_mbps=22.6, ul_loaded_delta_ms=42.0, rf_collapsed=False)
        return {
            "ping_min_ms": 21.0, "ping_avg_ms": 28.5, "ping_max_ms": 42.0,
            "ping_jitter_ms": 4.8, "ping_loss": 0, "loaded_ping_avg_ms": 46.7,
            "loaded_delta_ms": 18.2, "ul_loaded_ping_avg_ms": 70.5, "ul_loaded_delta_ms": 42.0,
            "dl_mbps": 134.8, "ul_mbps": 22.6, "rf_collapsed": False,
            "rf_collapse_en": "", "rf_collapse_zh": "", **qoe,
        }

    idle_rf: dict[str, Any] | None = None
    loaded_rfs: list[dict[str, Any]] = []
    if cpe is not None and cpe.logged_in:
        try:
            idle_rf = cpe.read_metrics()
        except Exception:
            idle_rf = None

    # 1. Idle latency (4 packets ~ 3s)
    rtts = _run_ping_batch(4, timeout_sec=8.0)
    loss = max(0, 4 - len(rtts))
    jitter = round(sum(abs(rtts[i] - rtts[i - 1]) for i in range(1, len(rtts))) / (len(rtts) - 1), 1) if len(rtts) > 1 else None
    ping_avg = round(sum(rtts) / len(rtts), 1) if rtts else None

    # 2. 4-stream parallel download (4.5s, discard 1.2s warm-up) + loaded ping + RF probe
    warmup_dl, total_dl = 1.2, 4.5
    steady_dl_bytes = [0]
    byte_lock = threading.Lock()
    dl_rtts: list[float] = []
    t_dl = time.perf_counter()

    def dl_worker() -> None:
        try:
            req = urllib.request.Request("https://speed.cloudflare.com/__down?bytes=50000000", headers={"User-Agent": "wifi-booster/2.3"})
            with urllib.request.urlopen(req, timeout=7) as resp:
                while (time.perf_counter() - t_dl) < total_dl:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    if (time.perf_counter() - t_dl) >= warmup_dl:
                        with byte_lock:
                            steady_dl_bytes[0] += len(chunk)
        except Exception:
            pass

    def dl_probe_worker() -> None:
        time.sleep(1.0)
        dl_rtts.extend(_run_ping_batch(3, timeout_sec=5.0))
        if cpe is not None and cpe.logged_in:
            try:
                loaded_rfs.append(cpe.read_metrics())
            except Exception:
                pass

    dl_workers = [threading.Thread(target=dl_worker, daemon=True) for _ in range(4)]
    p_dl = threading.Thread(target=dl_probe_worker, daemon=True)
    for w in dl_workers:
        w.start()
    p_dl.start()
    for w in dl_workers:
        w.join(timeout=7.0)
    p_dl.join(timeout=5.0)

    dl_dur = max(0.5, min(total_dl, time.perf_counter() - t_dl) - warmup_dl)
    dl_mbps = round((steady_dl_bytes[0] * 8.0) / (dl_dur * 1_000_000.0), 2) if steady_dl_bytes[0] > 0 else None
    dl_loaded_avg = round(sum(dl_rtts) / len(dl_rtts), 1) if dl_rtts else None
    dl_loaded_delta = round(max(0.0, dl_loaded_avg - ping_avg), 1) if (dl_loaded_avg is not None and ping_avg is not None) else None

    # Brief 0.6s queue drain before Uplink phase
    time.sleep(0.6)

    # 3. 3-stream parallel upload (3.5s, discard 0.8s warm-up) + UL loaded ping + RF probe
    warmup_ul, total_ul = 0.8, 3.5
    steady_ul_bytes = [0]
    ul_rtts: list[float] = []
    ul_payload = b"0" * 524288  # 512 KB per POST burst
    t_ul = time.perf_counter()

    def ul_worker() -> None:
        while (time.perf_counter() - t_ul) < total_ul:
            t_req0 = time.perf_counter()
            try:
                req = urllib.request.Request(
                    "https://speed.cloudflare.com/__up",
                    data=ul_payload,
                    headers={"Content-Type": "application/octet-stream", "User-Agent": "wifi-booster/2.3"},
                    method="POST",
                )
                with urllib.request.urlopen(req, timeout=5) as resp:
                    resp.read(64)
                t_req1 = time.perf_counter()
                if (t_req1 - t_ul) >= warmup_ul:
                    # Prorate if request started before warmup_ul
                    overlap = max(0.0, t_req1 - max(t_req0, t_ul + warmup_ul))
                    frac = min(1.0, overlap / max(0.01, t_req1 - t_req0))
                    with byte_lock:
                        steady_ul_bytes[0] += int(len(ul_payload) * frac)
            except Exception:
                break

    def ul_probe_worker() -> None:
        time.sleep(0.8)
        ul_rtts.extend(_run_ping_batch(3, timeout_sec=5.0))
        if cpe is not None and cpe.logged_in:
            try:
                loaded_rfs.append(cpe.read_metrics())
            except Exception:
                pass

    ul_workers = [threading.Thread(target=ul_worker, daemon=True) for _ in range(3)]
    p_ul = threading.Thread(target=ul_probe_worker, daemon=True)
    for w in ul_workers:
        w.start()
    p_ul.start()
    for w in ul_workers:
        w.join(timeout=6.0)
    p_ul.join(timeout=5.0)

    ul_dur = max(0.5, min(total_ul, time.perf_counter() - t_ul) - warmup_ul)
    ul_mbps = round((steady_ul_bytes[0] * 8.0) / (ul_dur * 1_000_000.0), 2) if steady_ul_bytes[0] > 0 else None
    ul_loaded_avg = round(sum(ul_rtts) / len(ul_rtts), 1) if ul_rtts else None
    ul_loaded_delta = round(max(0.0, ul_loaded_avg - ping_avg), 1) if (ul_loaded_avg is not None and ping_avg is not None) else None

    rf_collapsed, col_en, col_zh = _check_rf_collapse(idle_rf, loaded_rfs)
    qoe = compute_real_qoe_score(
        dl_mbps, ping_avg, jitter, loss,
        loaded_delta_ms=dl_loaded_delta, ul_mbps=ul_mbps,
        ul_loaded_delta_ms=ul_loaded_delta, rf_collapsed=rf_collapsed,
    )
    return {
        "ping_min_ms": round(min(rtts), 1) if rtts else None,
        "ping_avg_ms": ping_avg,
        "ping_max_ms": round(max(rtts), 1) if rtts else None,
        "ping_jitter_ms": jitter,
        "ping_loss": loss,
        "loaded_ping_avg_ms": dl_loaded_avg,
        "loaded_delta_ms": dl_loaded_delta,
        "ul_loaded_ping_avg_ms": ul_loaded_avg,
        "ul_loaded_delta_ms": ul_loaded_delta,
        "dl_mbps": dl_mbps,
        "ul_mbps": ul_mbps,
        "rf_collapsed": rf_collapsed,
        "rf_collapse_en": col_en,
        "rf_collapse_zh": col_zh,
        **qoe,
    }


def make_handler(cpe: CpeClient, ui_html: bytes, server_info: dict[str, Any]):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            return

        def _send_json(self, code: int, data: dict[str, Any]) -> None:
            body = json.dumps(data, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0") or 0)
            return json.loads(self.rfile.read(length).decode("utf-8")) if length > 0 else {}

        def do_GET(self) -> None:
            if self.path in ("/", "/index.html"):
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(ui_html)))
                self.end_headers()
                self.wfile.write(ui_html)
            elif self.path == "/api/info":
                self._send_json(HTTPStatus.OK, {**server_info, "logged_in": cpe.logged_in, "provider": cpe.provider, "router_ip": cpe.router_ip, "demo": cpe.demo})
            elif self.path == "/api/metrics":
                try:
                    self._send_json(HTTPStatus.OK, {"ok": True, "data": cpe.read_metrics()})
                except Exception as exc:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": str(exc)})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "Not found"})

        def do_POST(self) -> None:
            try:
                body = self._read_json()
            except Exception:
                self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": "Invalid JSON"})
                return

            if self.path == "/api/login":
                try:
                    res = cpe.login(
                        str(body.get("provider", "zlt")),
                        str(body.get("router_ip", "192.168.8.1")),
                        str(body.get("username", "admin")),
                        str(body.get("password", "")),
                    )
                    self._send_json(HTTPStatus.OK, res)
                except Exception as exc:
                    self._send_json(HTTPStatus.UNAUTHORIZED, {"ok": False, "error": str(exc)})
            elif self.path == "/api/logout":
                cpe.logout()
                self._send_json(HTTPStatus.OK, {"ok": True})
            elif self.path == "/api/spot-test":
                self._send_json(HTTPStatus.OK, {"ok": True, "data": run_spot_speed_test(demo=cpe.demo, cpe=cpe)})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "Not found"})

    return Handler


def main(argv: list[str] | None = None) -> int:
    if sys.version_info < (3, 10):
        sys.stderr.write("Error: Python 3.10+ is required.\n")
        return 2

    parser = argparse.ArgumentParser(description="wifi-booster v2.3 Cross-Platform FWA/5G CPE Signal Score Finder")
    parser.add_argument("--host", default="0.0.0.0", help="Bind host (default 0.0.0.0 for LAN mobile access)")
    parser.add_argument("--port", type=int, default=8765, help="Bind port (default 8765)")
    parser.add_argument("--router-ip", default="192.168.8.1", help="CPE router IP used to prioritize matching LAN IP")
    parser.add_argument("--demo", action="store_true", help="Start with simulated 5G FWA telemetry")
    parser.add_argument("--no-browser", action="store_true", help="Do not auto-open local browser")
    args = parser.parse_args(argv)

    ui_path = Path(__file__).resolve().parent / "fwa_web_ui.html"
    if not ui_path.is_file():
        sys.stderr.write(f"Error: UI file not found at {ui_path}\n")
        return 1
    ui_html = ui_path.read_bytes()

    lan_ips = get_lan_ips(args.router_ip)
    mobile_urls = [f"http://{ip}:{args.port}" for ip in lan_ips]
    local_url = f"http://127.0.0.1:{args.port}"
    server_info = {"local_url": local_url, "mobile_urls": mobile_urls, "os": platform.system()}

    cpe = CpeClient(demo=args.demo)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(cpe, ui_html, server_info))

    print("==================================================================")
    print("  wifi-booster v2.3 FWA Signal Score Finder (EN / 中文)")
    print("==================================================================")
    print(f"  PC Browser    : {local_url}")
    if mobile_urls:
        print(f"  Mobile (Wi-Fi): {mobile_urls[0]}")
        if len(mobile_urls) > 1:
            print(f"  Other LAN IPs : {', '.join(mobile_urls[1:])}")
    print("------------------------------------------------------------------")
    print(f"  Tip: If your phone cannot open the LAN URL, allow TCP {args.port}")
    print("       in Windows Firewall or use the Zero-PC Mobile Bookmarklet.")
    print("  Press Ctrl+C to stop cleanly and log out from the router.")
    print("==================================================================")

    if not args.no_browser:
        threading.Timer(0.6, lambda: webbrowser.open(local_url)).start()

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping server and logging out CPE session...")
    finally:
        cpe.logout()
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
