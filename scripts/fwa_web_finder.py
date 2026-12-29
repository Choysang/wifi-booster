#!/usr/bin/env python3
"""wifi-booster v2.0 Cross-Platform FWA/5G CPE Signal Finder Web Server.

Pure Python 3.10+ standard library (zero external dependencies).
Works on Windows, macOS, Linux, and Android Termux.
Default language: English (with 1-click EN/ZH toggle in Web UI).
"""

from __future__ import annotations

import argparse
import hashlib
import json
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
    if not parts:
        return None
    return parse_float(parts[-1])


def get_lan_ips(router_ip: str = "192.168.8.1") -> list[str]:
    """Return local LAN IPv4 addresses, prioritizing the NIC that reaches router_ip."""
    ips: list[str] = []
    # 1. Highest priority: interface routing directly to CPE LAN gateway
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
    # 2. Fallback: local hostname interfaces (prefer 192.168.x.x over virtual 172.x/10.x)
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
    # Re-sort so exact /24 match with router_ip always comes first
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


def compute_fwa_score(metrics: dict[str, Any], pci_flips: int, sinr_std: float) -> dict[str, Any]:
    """12-factor FWA/5G/4G RF scoring model (0-100) with bilingual alerts & tips."""
    mode = str(metrics.get("mode") or "")
    is_5g = "5G" in mode.upper()
    bw_mhz = parse_int(metrics.get("bandwidth_mhz")) or (20 if not is_5g else 40)
    ca_active = bool(metrics.get("ca_active"))
    rsrp = metrics.get("rsrp")
    rsrq = metrics.get("rsrq")
    sinr = metrics.get("sinr")
    rank = metrics.get("rank")
    bler = metrics.get("bler")
    dom_gap = metrics.get("dominance_gap")
    temp_c = metrics.get("temperature_c")

    # 1. Generation & Carrier Capacity (max 18)
    cap_pts = 0.0
    if is_5g:
        cap_pts = 16.0 if bw_mhz >= 80 else (13.0 if bw_mhz >= 40 else 10.0)
        if "SA" in mode.upper():
            cap_pts += 1.0
    else:
        cap_pts = min(9.0, 4.0 + (bw_mhz / 20.0) * 4.0)
    if ca_active:
        cap_pts += 1.0
    cap_pts = min(18.0, cap_pts)

    # 2. RSRP (max 22): -112 -> 0, -72 -> 22
    rsrp_pts = max(0.0, min(22.0, ((rsrp + 112.0) / 40.0) * 22.0)) if rsrp is not None else 0.0
    # 3. SINR (max 28): 0 -> 0, 22 -> 28
    sinr_pts = max(0.0, min(28.0, (sinr / 22.0) * 28.0)) if sinr is not None else 0.0
    # 4. RSRQ cell-load quality (max 5)
    rsrq_pts = max(0.0, min(5.0, ((rsrq + 18.0) / 12.0) * 5.0)) if rsrq is not None else 3.0
    # 5. MIMO Rank (max 10)
    rank_pts = 5.0 if rank is None else (10.0 if rank >= 4 else (8.0 if rank >= 2 else (2.5 if rank == 1 else 0.0)))
    # 6. BLER (max 7)
    bler_pts = 4.0 if bler is None else max(0.0, min(7.0, (1.0 - bler / 10.0) * 7.0))
    # 7. Co-channel Dominance Gap (max 5)
    dom_pts = 5.0 if dom_gap is None else max(0.0, min(5.0, (dom_gap / 12.0) * 5.0))
    # 8. Stability (max 5)
    stab_pts = max(0.0, 5.0 - min(3.0, pci_flips * 1.5) - min(2.0, max(0.0, sinr_std - 1.5) * 0.5))
    # Thermal throttling penalty (>= 82C)
    thermal_penalty = 6.0 if (temp_c is not None and temp_c >= 85) else (3.0 if (temp_c is not None and temp_c >= 82) else 0.0)

    total = max(0, min(100, round(cap_pts + rsrp_pts + sinr_pts + rsrq_pts + rank_pts + bler_pts + dom_pts + stab_pts - thermal_penalty)))

    warnings_en: list[str] = []
    warnings_zh: list[str] = []
    advice_en: list[str] = []
    advice_zh: list[str] = []

    if metrics.get("ipv6_blackhole"):
        warnings_en.append("IPv6 Blackhole: WAN has only link-local fe80::. Reconnect mobile data in router admin.")
        warnings_zh.append("IPv6 黑洞警报：WAN 仅本地链路 fe80::，请在路由器后台断开并重连一次移动网络。")
    if temp_c is not None:
        if temp_c >= 82:
            warnings_en.append(f"Overheating Risk ({temp_c:.0f}°C): Avoid direct sunlight and elevate the router for airflow.")
            warnings_zh.append(f"高温热节流风险（{temp_c:.0f}°C）：请避开窗台阳光直晒，垫高机身保持底部进风。")
        elif temp_c >= 75:
            warnings_en.append(f"Running Warm ({temp_c:.0f}°C): Keep away from direct sunlight or curtains blocking vents.")
            warnings_zh.append(f"机身偏热（{temp_c:.0f}°C）：避免太阳直晒或窗帘遮挡散热孔。")
    if pci_flips >= 2:
        warnings_en.append(f"Ping-Pong Handover ({pci_flips} cell flips in 30s): Move slightly or lock PCI after stabilizing.")
        warnings_zh.append(f"检测到乒乓切换（30 秒内小区跳变 {pci_flips} 次）：微调位置或稳定后考虑 PCI 锁区。")

    if not is_5g:
        advice_en.append("Dropped to 4G LTE — move closer to an outer window to re-lock 5G high-bandwidth carrier.")
        advice_zh.append("当前回落至 4G LTE，优先移到朝外高处窗边争取重新接入 5G 大带宽载波。")
    if dom_gap is not None and dom_gap <= 6 and (sinr is not None and sinr < 12):
        advice_en.append(f"Co-channel interference (gap only {dom_gap} dB) — rotate 45° clockwise and wait 6s to shield rival towers.")
        advice_zh.append(f"同频邻区竞争强（优势差仅 {dom_gap} dB）— 顺时针转 45° 停 6 秒，用墙体挡掉反方向干扰小区。")
    if rsrp is not None and rsrp < -88:
        advice_en.append("Weak signal — place near a window and away from metal grilles, concrete walls, or tinted film.")
        advice_zh.append("信号偏弱 — 尽量移到临街窗边，远离金属防盗网、承重墙和金属隔热膜。")
    if rank == 1 and (rsrp is not None and rsrp >= -85):
        advice_en.append("Stuck on single stream (Rank 1) — try rotating 30°–90° or raising 30 cm to unlock MIMO Rank 2.")
        advice_zh.append("仍为单流 Rank 1 — 试着微调机身角度 30°–90° 或垫高 30cm 激活双流 Rank 2。")
    if rsrq is not None and rsrq <= -14:
        advice_en.append(f"Congested cell (RSRQ {rsrq} dB) — try facing another window direction for a less loaded sector.")
        advice_zh.append(f"当前基站负载偏高（RSRQ {rsrq} dB）— 可换一面朝向不同的窗户尝试更空闲扇区。")
    if not advice_en:
        advice_en.append("Great spot! Tap Save Spot, test the 8-direction compass, and check Wi-Fi backhaul at your desk.")
        advice_zh.append("当前位置表现优秀！建议点「记录位置」、用 8 方向罗盘微调朝向，并回办公桌复核 Wi-Fi 信号。")

    grade_en = "Excellent" if total >= 82 else ("Good" if total >= 68 else ("Fair" if total >= 50 else "Weak"))
    grade_zh = "极佳" if total >= 82 else ("良好" if total >= 68 else ("一般" if total >= 50 else "较差"))

    return {
        "score": total,
        "grade": grade_en,
        "grade_en": grade_en,
        "grade_zh": grade_zh,
        "breakdown": {
            "capacity": round(cap_pts, 1),
            "rsrp": round(rsrp_pts, 1),
            "sinr": round(sinr_pts, 1),
            "rsrq": round(rsrq_pts, 1),
            "rank": round(rank_pts, 1),
            "bler": round(bler_pts, 1),
            "dominance": round(dom_pts, 1),
            "stability": round(stab_pts, 1),
            "thermal_penalty": round(thermal_penalty, 1),
        },
        "warnings": warnings_en,
        "warnings_en": warnings_en,
        "warnings_zh": warnings_zh,
        "advice": advice_en,
        "advice_en": advice_en,
        "advice_zh": advice_zh,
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
                        "cmd": 100,
                        "method": "POST",
                        "sessionId": sid,
                        "username": self.username,
                        "passwd": pw_hash,
                        "isAutoUpgrade": "0",
                        "language": "en",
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
            rsrp, sinr, rank, bler, nb_rsrp, temp = -91 + random.randint(-1, 1), 6 + random.randint(-1, 1), 1, 6, -96, 74
        elif phase == 1:
            rsrp, sinr, rank, bler, nb_rsrp, temp = -79 + random.randint(-1, 1), 12 + random.randint(-1, 1), 2, 1, -88, 76
        else:
            rsrp, sinr, rank, bler, nb_rsrp, temp = -72 + random.randint(-1, 1), 17 + random.randint(-1, 1), 2, 0, -85, 78
        return {
            "operator": "DEMO-5G", "mode": "5G(SA)", "band": "n78", "bandwidth_mhz": 100, "ca_active": False,
            "pci": "346", "freq": "620640", "rsrp": rsrp, "rssi": rsrp + 24, "rsrq": -9, "sinr": sinr,
            "rank": rank, "bler": bler, "dl_mcs": 15 if rank == 2 else 10, "ul_mcs": 25 if rank == 2 else 18,
            "cqi": 10 if rank == 2 else 3, "max_dl_qam": "64QAM",
            "neighbors": [{"freq": "620640", "pci": "347", "rsrp": nb_rsrp, "rsrq": -10, "sinr": 2, "same_freq": True}],
            "dominance_gap": rsrp - nb_rsrp, "temperature_c": float(temp), "cpu_pct": round(55.0 + random.uniform(-4, 8), 1),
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
                rsrq = parse_int(net.get("RSRQ_5G") if is_5g else net.get("RSRQ"))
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
                ca_active = bool(str(net.get("ca_state") or "").strip() not in ("", "0", "-") or str(net.get("CA_COMBINATION") or "").strip())

                raw = {
                    "operator": str(net.get("network_operator") or ""), "mode": mode, "band": band, "bandwidth_mhz": bw,
                    "ca_active": ca_active, "pci": pci, "freq": freq, "rsrp": rsrp, "rssi": rssi, "rsrq": rsrq,
                    "sinr": sinr, "rank": rank, "bler": bler,
                    "dl_mcs": parse_int(net.get("dl_mcs_5g") if is_5g else net.get("dl_mcs")),
                    "ul_mcs": parse_int(net.get("ul_mcs_5g") if is_5g else net.get("ul_mcs")),
                    "cqi": parse_int(net.get("CQI_5G") if is_5g else net.get("CQI")),
                    "max_dl_qam": str(net.get("max_dl_qam_5g") if is_5g else net.get("max_dl_qam") or "-"),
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
                raw = {
                    "operator": "ZTE", "mode": str(z.get("network_type") or ("5G" if is_5g else "4G")),
                    "band": str(z.get("nr5g_action_band") or "-"), "bandwidth_mhz": None, "ca_active": False,
                    "pci": str(z.get("nr5g_pci") if is_5g else z.get("lte_pci") or ""), "freq": "-",
                    "rsrp": parse_int(z.get("Z5g_rsrp") if is_5g else z.get("lte_rsrp")), "rssi": None,
                    "rsrq": parse_int(z.get("Z5g_rsrq") if is_5g else z.get("lte_rsrq")),
                    "sinr": parse_int(z.get("Z5g_SINR") if is_5g else z.get("lte_snr")),
                    "rank": None, "bler": None, "dl_mcs": None, "ul_mcs": None, "cqi": None, "max_dl_qam": "-",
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


def run_spot_speed_test(demo: bool = False) -> dict[str, Any]:
    """Sequential 5-second micro-benchmark: 8 pings to 1.1.1.1 -> 4s Cloudflare DL."""
    if demo:
        time.sleep(1.2)
        return {"ping_min_ms": 21.0, "ping_avg_ms": 34.5, "ping_max_ms": 52.0, "ping_loss": 0, "dl_mbps": 128.4}

    is_win = platform.system().lower() == "windows"
    ping_cmd = ["ping", "-n", "8", "-w", "1200", "1.1.1.1"] if is_win else ["ping", "-c", "8", "-W", "2", "1.1.1.1"]
    rtts: list[float] = []
    try:
        out = subprocess.run(ping_cmd, capture_output=True, text=True, timeout=14).stdout
        for m in re.finditer(r"(?:时间|time)[=<]\s*(\d+(?:\.\d+)?)\s*ms", out, re.IGNORECASE):
            rtts.append(float(m.group(1)))
    except Exception:
        pass

    loss = max(0, 8 - len(rtts))
    dl_mbps: float | None = None
    try:
        t0 = time.perf_counter()
        req = urllib.request.Request("https://speed.cloudflare.com/__down?bytes=25000000", headers={"User-Agent": "wifi-booster/2.0"})
        total = 0
        with urllib.request.urlopen(req, timeout=6) as resp:
            while time.perf_counter() - t0 < 4.0:
                chunk = resp.read(65536)
                if not chunk:
                    break
                total += len(chunk)
        elapsed = max(0.2, time.perf_counter() - t0)
        dl_mbps = round((total * 8.0) / (elapsed * 1_000_000.0), 2)
    except Exception:
        dl_mbps = None

    return {
        "ping_min_ms": round(min(rtts), 1) if rtts else None,
        "ping_avg_ms": round(sum(rtts) / len(rtts), 1) if rtts else None,
        "ping_max_ms": round(max(rtts), 1) if rtts else None,
        "ping_loss": loss,
        "dl_mbps": dl_mbps,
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
                self._send_json(HTTPStatus.OK, {"ok": True, "data": run_spot_speed_test(demo=cpe.demo)})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "Not found"})

    return Handler


def main(argv: list[str] | None = None) -> int:
    if sys.version_info < (3, 10):
        sys.stderr.write("Error: Python 3.10+ is required.\n")
        return 2

    parser = argparse.ArgumentParser(description="wifi-booster Cross-Platform FWA/5G CPE Signal Finder Web Server")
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
    print("  wifi-booster v2.0 FWA Signal Finder (EN / 中文)")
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
