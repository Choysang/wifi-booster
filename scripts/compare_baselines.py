#!/usr/bin/env python3
"""Compare two wifi-booster JSON baselines and render a Markdown before/after table."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any


def get_nested(data: dict[str, Any], *keys: str) -> Any:
    cur: Any = data
    for key in keys:
        if not isinstance(cur, dict) or key not in cur:
            return None
        cur = cur[key]
    return cur


def fmt_num(val: Any, unit: str = "") -> str:
    if val is None:
        return "-"
    if isinstance(val, bool):
        return "是" if val else "否"
    if isinstance(val, float):
        text = f"{val:.2f}".rstrip("0").rstrip(".")
        return f"{text}{unit}"
    return f"{val}{unit}"


def fmt_delta(before: Any, after: Any, higher_is_better: bool | None = None, unit: str = "") -> str:
    if not isinstance(before, (int, float)) or not isinstance(after, (int, float)):
        return "-"
    if before < 0 or after < 0:
        return "-"
    diff = after - before
    sign = "+" if diff > 0 else ""
    pct = f" ({(diff / before) * 100:+.1f}%)" if before != 0 else ""
    diff_str = f"{sign}{diff:.2f}".rstrip("0").rstrip(".")
    if diff_str in ("", "+", "-"):
        diff_str = "0"
    tag = ""
    if higher_is_better is True:
        tag = " ↑改善" if diff > 0 else (" ↓变差" if diff < 0 else "")
    elif higher_is_better is False:
        tag = " ↓改善" if diff < 0 else (" ↑变差" if diff > 0 else "")
    return f"{diff_str}{unit}{pct}{tag}"


def build_markdown(before: dict[str, Any], after: dict[str, Any]) -> str:
    rows: list[tuple[str, Any, Any, str, bool | None]] = [
        ("Wi-Fi 信道 / 频宽 (MHz)",
         f"{get_nested(before, 'wifi', 'channel') or '-'} / {get_nested(before, 'wifi', 'width_mhz') or '-'}MHz",
         f"{get_nested(after, 'wifi', 'channel') or '-'} / {get_nested(after, 'wifi', 'width_mhz') or '-'}MHz",
         "", None),
        ("Wi-Fi 信号 RSSI (dBm)",
         get_nested(before, "wifi", "rssi_dbm"),
         get_nested(after, "wifi", "rssi_dbm"),
         " dBm", None),
        ("网关 Ping 均值 (ms)",
         get_nested(before, "latency", "gw_ping", "avg_ms"),
         get_nested(after, "latency", "gw_ping", "avg_ms"),
         " ms", False),
        ("外网 1.1.1.1 Ping 均值 (ms)",
         get_nested(before, "latency", "wan_ping", "avg_ms"),
         get_nested(after, "latency", "wan_ping", "avg_ms"),
         " ms", False),
        ("外网 1.1.1.1 Ping 峰值 (ms)",
         get_nested(before, "latency", "wan_ping", "max_ms"),
         get_nested(after, "latency", "wan_ping", "max_ms"),
         " ms", False),
        ("50ms 激活态外网中位延迟 (ms)",
         get_nested(before, "latency", "active_wan", "p50_ms"),
         get_nested(after, "latency", "active_wan", "p50_ms"),
         " ms", False),
        ("50ms 激活态网关抖动 (ms)",
         get_nested(before, "latency", "active_gw", "jitter_ms"),
         get_nested(after, "latency", "active_gw", "jitter_ms"),
         " ms", False),
        ("IPv6 黑洞状态",
         get_nested(before, "dual_stack", "ipv6_blackhole"),
         get_nested(after, "dual_stack", "ipv6_blackhole"),
         "", None),
        ("IPv4 Path MTU",
         get_nested(before, "dual_stack", "path_mtu_v4"),
         get_nested(after, "dual_stack", "path_mtu_v4"),
         "", True),
        ("下行稳态吞吐 (Mbps)",
         get_nested(before, "throughput", "dl_mbps_sustained"),
         get_nested(after, "throughput", "dl_mbps_sustained"),
         " Mbps", True),
        ("下行 1 秒峰值 (Mbps)",
         get_nested(before, "throughput", "dl_mbps_peak"),
         get_nested(after, "throughput", "dl_mbps_peak"),
         " Mbps", True),
        ("下行满载 HTTP 响应度 (RPM)",
         get_nested(before, "throughput", "dl_http", "rpm"),
         get_nested(after, "throughput", "dl_http", "rpm"),
         "", True),
        ("下行满载网关延迟 (ms)",
         get_nested(before, "throughput", "dl_gw", "avg_ms"),
         get_nested(after, "throughput", "dl_gw", "avg_ms"),
         " ms", False),
        ("上行稳态吞吐 (Mbps)",
         get_nested(before, "throughput", "ul_mbps_sustained"),
         get_nested(after, "throughput", "ul_mbps_sustained"),
         " Mbps", True),
        ("上行 1 秒峰值 (Mbps)",
         get_nested(before, "throughput", "ul_mbps_peak"),
         get_nested(after, "throughput", "ul_mbps_peak"),
         " Mbps", True),
        ("上行满载 WAN 延迟均值 (ms)",
         get_nested(before, "throughput", "ul_wan", "avg_ms"),
         get_nested(after, "throughput", "ul_wan", "avg_ms"),
         " ms", False),
        ("上行满载 HTTP 响应度 (RPM)",
         get_nested(before, "throughput", "ul_http", "rpm"),
         get_nested(after, "throughput", "ul_http", "rpm"),
         "", True),
        ("RRUL 双向并发下行 (Mbps)",
         get_nested(before, "throughput", "rrul_dl_mbps"),
         get_nested(after, "throughput", "rrul_dl_mbps"),
         " Mbps", True),
        ("RRUL 双向并发上行 (Mbps)",
         get_nested(before, "throughput", "rrul_ul_mbps"),
         get_nested(after, "throughput", "rrul_ul_mbps"),
         " Mbps", True),
        ("RRUL 双向满载 HTTP RPM",
         get_nested(before, "throughput", "rrul_http", "rpm"),
         get_nested(after, "throughput", "rrul_http", "rpm"),
         "", True),
    ]

    lines = [
        "# wifi-booster 改前 vs 改后实测对比报告",
        "",
        f"- 改前采集时间：`{before.get('captured_at', '-')}`",
        f"- 改后采集时间：`{after.get('captured_at', '-')}`",
        "",
        "| 指标 | 改前基线 | 改后复测 | 变化 |",
        "|---|---:|---:|---|",
    ]
    for label, b_val, a_val, unit, hib in rows:
        if b_val is None and a_val is None:
            continue
        b_num = float(b_val) if isinstance(b_val, (int, float)) and not isinstance(b_val, bool) else b_val
        a_num = float(a_val) if isinstance(a_val, (int, float)) and not isinstance(a_val, bool) else a_val
        delta = fmt_delta(b_num, a_num, hib, unit)
        lines.append(f"| {label} | {fmt_num(b_val, unit)} | {fmt_num(a_val, unit)} | {delta} |")

    b_bn = before.get("bottlenecks") or []
    a_bn = after.get("bottlenecks") or []
    if b_bn or a_bn:
        lines.extend(["", "## 自动瓶颈诊断对照", ""])
        lines.append("- **改前判定**：" + ("；".join(str(x) for x in b_bn) if b_bn else "无"))
        lines.append("- **改后判定**：" + ("；".join(str(x) for x in a_bn) if a_bn else "无"))

    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    if sys.version_info < (3, 10):
        sys.stderr.write("Error: Python 3.10+ is required.\n")
        return 2

    parser = argparse.ArgumentParser(description="Compare before/after wifi-booster JSON baselines.")
    parser.add_argument("before_json", type=Path, help="Path to baseline_before.json")
    parser.add_argument("after_json", type=Path, help="Path to baseline_after.json")
    parser.add_argument("--out", type=Path, default=None, help="Optional output Markdown file path")
    args = parser.parse_args(argv)

    before = json.loads(args.before_json.read_text(encoding="utf-8-sig"))
    after = json.loads(args.after_json.read_text(encoding="utf-8-sig"))
    md = build_markdown(before, after)

    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(md, encoding="utf-8")
    sys.stdout.write(md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
