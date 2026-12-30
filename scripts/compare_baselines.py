#!/usr/bin/env python3
"""Compare two wifi-booster JSON baselines and render a Markdown before/after table."""

from __future__ import annotations

import argparse
import html as html_lib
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


def fmt_num(val: Any, unit: str = "", lang: str = "en") -> str:
    if val is None:
        return "-"
    if isinstance(val, bool):
        return ("是" if val else "否") if lang == "zh" else ("Yes" if val else "No")
    if isinstance(val, float):
        text = f"{val:.2f}".rstrip("0").rstrip(".")
        return f"{text}{unit}"
    return f"{val}{unit}"


def fmt_delta(before: Any, after: Any, higher_is_better: bool | None = None, unit: str = "", lang: str = "en") -> str:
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
        tag = (" ↑改善" if lang == "zh" else " ↑Improved") if diff > 0 else ((" ↓变差" if lang == "zh" else " ↓Worse") if diff < 0 else "")
    elif higher_is_better is False:
        tag = (" ↓改善" if lang == "zh" else " ↓Improved") if diff < 0 else ((" ↑变差" if lang == "zh" else " ↑Worse") if diff > 0 else "")
    return f"{diff_str}{unit}{pct}{tag}"


def bufferbloat_grade(idle_ms: Any, loaded_ms: Any) -> str:
    if not isinstance(idle_ms, (int, float)) or not isinstance(loaded_ms, (int, float)):
        return "-"
    delta = max(0.0, float(loaded_ms) - float(idle_ms))
    if delta < 5.0:
        return "A+"
    if delta < 30.0:
        return "A"
    if delta < 60.0:
        return "B"
    if delta < 200.0:
        return "C"
    if delta < 400.0:
        return "D"
    return "F"


def _collect_rows(before: dict[str, Any], after: dict[str, Any], lang: str = "en") -> list[tuple[str, Any, Any, str, bool | None]]:
    b_ul_grade = bufferbloat_grade(get_nested(before, "throughput", "idle_wan", "avg_ms"), get_nested(before, "throughput", "ul_wan", "avg_ms"))
    a_ul_grade = bufferbloat_grade(get_nested(after, "throughput", "idle_wan", "avg_ms"), get_nested(after, "throughput", "ul_wan", "avg_ms"))
    zh = lang == "zh"
    return [
        ("Wi-Fi 信道 / 频宽 (MHz)" if zh else "Wi-Fi Channel / Width (MHz)",
         f"{get_nested(before, 'wifi', 'channel') or '-'} / {get_nested(before, 'wifi', 'width_mhz') or '-'}MHz",
         f"{get_nested(after, 'wifi', 'channel') or '-'} / {get_nested(after, 'wifi', 'width_mhz') or '-'}MHz",
         "", None),
        ("Wi-Fi 信号 RSSI (dBm)" if zh else "Wi-Fi Signal RSSI (dBm)",
         get_nested(before, "wifi", "rssi_dbm"),
         get_nested(after, "wifi", "rssi_dbm"),
         " dBm", None),
        ("网关 Ping 均值 (ms)" if zh else "Gateway Ping Avg (ms)",
         get_nested(before, "latency", "gw_ping", "avg_ms"),
         get_nested(after, "latency", "gw_ping", "avg_ms"),
         " ms", False),
        ("外网 1.1.1.1 Ping 均值 (ms)" if zh else "WAN 1.1.1.1 Ping Avg (ms)",
         get_nested(before, "latency", "wan_ping", "avg_ms"),
         get_nested(after, "latency", "wan_ping", "avg_ms"),
         " ms", False),
        ("外网 1.1.1.1 Ping 峰值 (ms)" if zh else "WAN 1.1.1.1 Ping Max (ms)",
         get_nested(before, "latency", "wan_ping", "max_ms"),
         get_nested(after, "latency", "wan_ping", "max_ms"),
         " ms", False),
        ("50ms 激活态外网中位延迟 (ms)" if zh else "50ms Active WAN Median (ms)",
         get_nested(before, "latency", "active_wan", "p50_ms"),
         get_nested(after, "latency", "active_wan", "p50_ms"),
         " ms", False),
        ("50ms 激活态网关抖动 (ms)" if zh else "50ms Active Gateway Jitter (ms)",
         get_nested(before, "latency", "active_gw", "jitter_ms"),
         get_nested(after, "latency", "active_gw", "jitter_ms"),
         " ms", False),
        ("IPv6 黑洞状态" if zh else "IPv6 Blackhole",
         get_nested(before, "dual_stack", "ipv6_blackhole"),
         get_nested(after, "dual_stack", "ipv6_blackhole"),
         "", None),
        ("IPv4 Path MTU",
         get_nested(before, "dual_stack", "path_mtu_v4"),
         get_nested(after, "dual_stack", "path_mtu_v4"),
         "", True),
        ("下行稳态吞吐 (Mbps)" if zh else "Sustained Download (Mbps)",
         get_nested(before, "throughput", "dl_mbps_sustained"),
         get_nested(after, "throughput", "dl_mbps_sustained"),
         " Mbps", True),
        ("下行 1 秒峰值 (Mbps)" if zh else "1s Peak Download (Mbps)",
         get_nested(before, "throughput", "dl_mbps_peak"),
         get_nested(after, "throughput", "dl_mbps_peak"),
         " Mbps", True),
        ("下行满载 HTTP 响应度 (RPM)" if zh else "DL-Loaded HTTP Responsiveness (RPM)",
         get_nested(before, "throughput", "dl_http", "rpm"),
         get_nested(after, "throughput", "dl_http", "rpm"),
         "", True),
        ("下行满载网关延迟 (ms)" if zh else "DL-Loaded Gateway Ping (ms)",
         get_nested(before, "throughput", "dl_gw", "avg_ms"),
         get_nested(after, "throughput", "dl_gw", "avg_ms"),
         " ms", False),
        ("上行稳态吞吐 (Mbps)" if zh else "Sustained Upload (Mbps)",
         get_nested(before, "throughput", "ul_mbps_sustained"),
         get_nested(after, "throughput", "ul_mbps_sustained"),
         " Mbps", True),
        ("上行 1 秒峰值 (Mbps)" if zh else "1s Peak Upload (Mbps)",
         get_nested(before, "throughput", "ul_mbps_peak"),
         get_nested(after, "throughput", "ul_mbps_peak"),
         " Mbps", True),
        ("上行满载 WAN 延迟均值 (ms)" if zh else "UL-Loaded WAN Ping Avg (ms)",
         get_nested(before, "throughput", "ul_wan", "avg_ms"),
         get_nested(after, "throughput", "ul_wan", "avg_ms"),
         " ms", False),
        ("上行 Bufferbloat 评级 (A+ ~ F)" if zh else "UL Bufferbloat Grade (A+ ~ F)",
         b_ul_grade if b_ul_grade != "-" else None,
         a_ul_grade if a_ul_grade != "-" else None,
         "", None),
        ("上行满载 HTTP 响应度 (RPM)" if zh else "UL-Loaded HTTP Responsiveness (RPM)",
         get_nested(before, "throughput", "ul_http", "rpm"),
         get_nested(after, "throughput", "ul_http", "rpm"),
         "", True),
        ("RRUL 双向并发下行 (Mbps)" if zh else "RRUL Simultaneous DL (Mbps)",
         get_nested(before, "throughput", "rrul_dl_mbps"),
         get_nested(after, "throughput", "rrul_dl_mbps"),
         " Mbps", True),
        ("RRUL 双向并发上行 (Mbps)" if zh else "RRUL Simultaneous UL (Mbps)",
         get_nested(before, "throughput", "rrul_ul_mbps"),
         get_nested(after, "throughput", "rrul_ul_mbps"),
         " Mbps", True),
        ("RRUL 双向满载 HTTP RPM" if zh else "RRUL Simultaneous HTTP RPM",
         get_nested(before, "throughput", "rrul_http", "rpm"),
         get_nested(after, "throughput", "rrul_http", "rpm"),
         "", True),
    ]


def build_markdown(before: dict[str, Any], after: dict[str, Any], lang: str = "en") -> str:
    rows = _collect_rows(before, after, lang=lang)
    zh = lang == "zh"
    lines = [
        "# wifi-booster 改前 vs 改后实测对比报告" if zh else "# wifi-booster Before vs After Comparison Report",
        "",
        (f"- 改前采集时间：`{before.get('captured_at', '-')}`" if zh else f"- Before Captured: `{before.get('captured_at', '-')}`"),
        (f"- 改后采集时间：`{after.get('captured_at', '-')}`" if zh else f"- After Captured: `{after.get('captured_at', '-')}`"),
        "",
        "| 指标 | 改前基线 | 改后复测 | 变化 |" if zh else "| Metric | Before | After | Delta |",
        "|---|---:|---:|---|",
    ]
    for label, b_val, a_val, unit, hib in rows:
        if b_val is None and a_val is None:
            continue
        b_num = float(b_val) if isinstance(b_val, (int, float)) and not isinstance(b_val, bool) else b_val
        a_num = float(a_val) if isinstance(a_val, (int, float)) and not isinstance(a_val, bool) else a_val
        delta = fmt_delta(b_num, a_num, hib, unit, lang=lang)
        lines.append(f"| {label} | {fmt_num(b_val, unit, lang=lang)} | {fmt_num(a_val, unit, lang=lang)} | {delta} |")

    b_bn = before.get("bottlenecks") or []
    a_bn = after.get("bottlenecks") or []
    if b_bn or a_bn:
        lines.extend(["", "## 自动瓶颈诊断对照" if zh else "## Automated Bottleneck Verdict", ""])
        lines.append(("- **改前判定**：" if zh else "- **Before**: ") + ("; ".join(str(x) for x in b_bn) if b_bn else ("无" if zh else "None")))
        lines.append(("- **改后判定**：" if zh else "- **After**: ") + ("; ".join(str(x) for x in a_bn) if a_bn else ("无" if zh else "None")))

    return "\n".join(lines) + "\n"


def build_html(before: dict[str, Any], after: dict[str, Any], lang: str = "en") -> str:
    rows = _collect_rows(before, after, lang=lang)
    tr_html: list[str] = []
    for label, b_val, a_val, unit, hib in rows:
        if b_val is None and a_val is None:
            continue
        b_num = float(b_val) if isinstance(b_val, (int, float)) and not isinstance(b_val, bool) else b_val
        a_num = float(a_val) if isinstance(a_val, (int, float)) and not isinstance(a_val, bool) else a_val
        delta = fmt_delta(b_num, a_num, hib, unit, lang=lang)
        cls = "good" if ("改善" in delta or "Improved" in delta) else ("bad" if ("变差" in delta or "Worse" in delta) else "flat")
        tr_html.append(
            f"<tr><td>{html_lib.escape(label)}</td>"
            f"<td class='num'>{html_lib.escape(fmt_num(b_val, unit, lang=lang))}</td>"
            f"<td class='num strong'>{html_lib.escape(fmt_num(a_val, unit, lang=lang))}</td>"
            f"<td class='{cls}'>{html_lib.escape(delta)}</td></tr>"
        )

    b_dl = get_nested(before, "throughput", "dl_mbps_sustained")
    a_dl = get_nested(after, "throughput", "dl_mbps_sustained")
    b_ul = get_nested(before, "throughput", "ul_mbps_sustained")
    a_ul = get_nested(after, "throughput", "ul_mbps_sustained")
    b_bloat = get_nested(before, "throughput", "ul_wan", "avg_ms")
    a_bloat = get_nested(after, "throughput", "ul_wan", "avg_ms")

    b_bn = "; ".join(str(x) for x in (before.get("bottlenecks") or [])) or "None"
    a_bn = "; ".join(str(x) for x in (after.get("bottlenecks") or [])) or "None"
    html_lang = "zh-CN" if lang == "zh" else "en"

    return f"""<!DOCTYPE html>
<html lang="{html_lang}">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>wifi-booster · Before vs After Report</title>
<style>
  body {{ margin:0; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif; background:#070c18; color:#f8fafc; padding:20px; line-height:1.55; }}
  .wrap {{ max-width:920px; margin:0 auto; }}
  h1 {{ margin:0 0 4px; font-size:22px; }}
  .sub {{ color:#94a3b8; font-size:13px; margin-bottom:16px; }}
  .cards {{ display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:12px; margin-bottom:16px; }}
  @media(max-width:680px) {{ .cards {{ grid-template-columns:1fr; }} }}
  .card {{ background:#11192d; border:1px solid #253459; border-radius:14px; padding:14px; }}
  .k {{ font-size:12px; color:#94a3b8; }}
  .v {{ font-size:22px; font-weight:900; margin-top:4px; color:#38bdf8; }}
  .d {{ font-size:12px; margin-top:4px; color:#22c55e; font-weight:700; }}
  table {{ width:100%; border-collapse:collapse; font-size:13px; }}
  th, td {{ padding:9px 10px; border-bottom:1px solid #253459; text-align:left; }}
  th {{ color:#94a3b8; font-size:12px; }}
  .num {{ text-align:right; font-variant-numeric:tabular-nums; }}
  .strong {{ font-weight:800; color:#fff; }}
  .good {{ color:#22c55e; font-weight:700; }}
  .bad {{ color:#ef4444; font-weight:700; }}
  .flat {{ color:#94a3b8; }}
  .bn {{ margin-top:14px; font-size:13px; }}
</style>
</head>
<body>
<div class="wrap">
  <h1>🚀 wifi-booster · Before vs After Report</h1>
  <div class="sub">Before: {html_lib.escape(str(before.get('captured_at','-')))} &nbsp;|&nbsp; After: {html_lib.escape(str(after.get('captured_at','-')))}</div>
  <div class="cards">
    <div class="card"><div class="k">Sustained Download</div><div class="v">{html_lib.escape(fmt_num(b_dl,' Mbps',lang))} → {html_lib.escape(fmt_num(a_dl,' Mbps',lang))}</div><div class="d">{html_lib.escape(fmt_delta(b_dl, a_dl, True, ' Mbps', lang))}</div></div>
    <div class="card"><div class="k">Sustained Upload</div><div class="v">{html_lib.escape(fmt_num(b_ul,' Mbps',lang))} → {html_lib.escape(fmt_num(a_ul,' Mbps',lang))}</div><div class="d">{html_lib.escape(fmt_delta(b_ul, a_ul, True, ' Mbps', lang))}</div></div>
    <div class="card"><div class="k">UL Bufferbloat WAN Ping</div><div class="v">{html_lib.escape(fmt_num(b_bloat,' ms',lang))} → {html_lib.escape(fmt_num(a_bloat,' ms',lang))}</div><div class="d">{html_lib.escape(fmt_delta(b_bloat, a_bloat, False, ' ms', lang))}</div></div>
  </div>
  <div class="card" style="overflow-x:auto;">
    <table>
      <thead><tr><th>Metric</th><th class="num">Before</th><th class="num">After</th><th>Delta</th></tr></thead>
      <tbody>{''.join(tr_html)}</tbody>
    </table>
    <div class="bn">
      <div><strong>Before Verdict:</strong> {html_lib.escape(b_bn)}</div>
      <div style="margin-top:4px;"><strong>After Verdict:</strong> {html_lib.escape(a_bn)}</div>
    </div>
  </div>
</div>
</body>
</html>
"""


def main(argv: list[str] | None = None) -> int:
    if sys.version_info < (3, 10):
        sys.stderr.write("Error: Python 3.10+ is required.\n")
        return 2

    parser = argparse.ArgumentParser(description="Compare before/after wifi-booster JSON baselines.")
    parser.add_argument("before_json", type=Path, help="Path to baseline_before.json")
    parser.add_argument("after_json", type=Path, help="Path to baseline_after.json")
    parser.add_argument("--out", type=Path, default=None, help="Optional output Markdown file path")
    parser.add_argument("--html", type=Path, default=None, help="Optional output HTML visual report path")
    parser.add_argument("--lang", choices=("en", "zh"), default="en", help="Report language (default: en)")
    args = parser.parse_args(argv)

    before = json.loads(args.before_json.read_text(encoding="utf-8-sig"))
    after = json.loads(args.after_json.read_text(encoding="utf-8-sig"))
    md = build_markdown(before, after, lang=args.lang)

    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(md, encoding="utf-8")
    if args.html is not None:
        args.html.parent.mkdir(parents=True, exist_ok=True)
        args.html.write_text(build_html(before, after, lang=args.lang), encoding="utf-8")
    sys.stdout.write(md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
