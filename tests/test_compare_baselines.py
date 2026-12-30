import json
import re
import tempfile
import unittest
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import compare_baselines  # noqa: E402


class TestCompareBaselines(unittest.TestCase):
    def test_build_markdown_improvement_directions(self) -> None:
        before = {
            "captured_at": "2026-12-28T23:30:00+08:00",
            "wifi": {"channel": "153", "width_mhz": 80, "rssi_dbm": "-32"},
            "latency": {
                "gw_ping": {"avg_ms": 1.0},
                "wan_ping": {"avg_ms": 67.0, "max_ms": 245.0},
                "active_gw": {"jitter_ms": 1.2},
                "active_wan": {"p50_ms": 58.0},
            },
            "dual_stack": {"ipv6_blackhole": True, "path_mtu_v4": 1500},
            "throughput": {
                "dl_mbps_sustained": 24.19,
                "dl_mbps_peak": 28.18,
                "dl_http": {"rpm": 422},
                "dl_gw": {"avg_ms": 1.0},
                "ul_mbps_sustained": 7.67,
                "ul_mbps_peak": 12.58,
                "ul_wan": {"avg_ms": 380.2},
                "ul_http": {"rpm": 142},
                "rrul_dl_mbps": 20.0,
                "rrul_ul_mbps": 6.0,
                "rrul_http": {"rpm": 120},
            },
            "bottlenecks": ["P0: 严重上行 WAN Bufferbloat"],
        }
        after = {
            "captured_at": "2026-12-29T00:53:00+08:00",
            "wifi": {"channel": "149", "width_mhz": 80, "rssi_dbm": "-58"},
            "latency": {
                "gw_ping": {"avg_ms": 1.4},
                "wan_ping": {"avg_ms": 66.0, "max_ms": 188.0},
                "active_gw": {"jitter_ms": 0.6},
                "active_wan": {"p50_ms": 26.0},
            },
            "dual_stack": {"ipv6_blackhole": False, "path_mtu_v4": 1500},
            "throughput": {
                "dl_mbps_sustained": 130.96,
                "dl_mbps_peak": 178.39,
                "dl_http": {"rpm": 500},
                "dl_gw": {"avg_ms": 34.5},
                "ul_mbps_sustained": 18.01,
                "ul_mbps_peak": 29.36,
                "ul_wan": {"avg_ms": 61.7},
                "ul_http": {"rpm": 220},
                "rrul_dl_mbps": 114.12,
                "rrul_ul_mbps": 15.09,
                "rrul_http": {"rpm": 195},
            },
            "bottlenecks": ["整体链路健康"],
        }
        md = compare_baselines.build_markdown(before, after)
        self.assertIn("Sustained Download (Mbps) | 24.19 Mbps | 130.96 Mbps | +106.77 Mbps (+441.4%) ↑Improved", md)
        self.assertIn("UL-Loaded WAN Ping Avg (ms) | 380.2 ms | 61.7 ms | -318.5 ms (-83.8%) ↓Improved", md)
        self.assertIn("IPv6 Blackhole | Yes | No", md)
        self.assertIn("Automated Bottleneck Verdict", md)

        md_zh = compare_baselines.build_markdown(before, after, lang="zh")
        self.assertIn("下行稳态吞吐 (Mbps) | 24.19 Mbps | 130.96 Mbps | +106.77 Mbps (+441.4%) ↑改善", md_zh)
        self.assertIn("IPv6 黑洞状态 | 是 | 否", md_zh)

    def test_cli_writes_markdown_file(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            p = Path(td)
            b_path = p / "before.json"
            a_path = p / "after.json"
            o_path = p / "report.md"
            b_path.write_text(json.dumps({"throughput": {"dl_mbps_sustained": 25.0}}), encoding="utf-8")
            a_path.write_text(json.dumps({"throughput": {"dl_mbps_sustained": 125.0}}), encoding="utf-8")
            rc = compare_baselines.main([str(b_path), str(a_path), "--out", str(o_path), "--html", str(p / "report.html")])
            self.assertEqual(rc, 0)
            content = o_path.read_text(encoding="utf-8")
            self.assertIn("+100 Mbps (+400.0%) ↑Improved", content)
            html_content = (p / "report.html").read_text(encoding="utf-8")
            self.assertIn("Before vs After Report", html_content)
            self.assertIn('<html lang="en">', html_content)

    def test_bufferbloat_grade_scale(self) -> None:
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 28.0), "A+")
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 50.0), "A")
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 70.0), "B")
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 150.0), "C")
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 380.0), "D")
        self.assertEqual(compare_baselines.bufferbloat_grade(25.0, 500.0), "F")

    def test_no_personal_paths_or_secrets_in_tracked_files(self) -> None:
        forbidden_patterns = [
            re.compile(r"[A-Za-z]:\\Users\\[^\s\"']+"),
            re.compile(r"/Users/[^\s\"']+"),
            re.compile(r"IMEI\s*[:=]\s*\d{15}", re.IGNORECASE),
            re.compile(r"ICCID\s*[:=]\s*\d{18,22}", re.IGNORECASE),
        ]
        checked_dirs = [ROOT / "SKILL.md", ROOT / "README.md", ROOT / "OneClick_WifiBooster.bat", ROOT / "OneClick_WifiBooster.sh", ROOT / "references", ROOT / "scripts", ROOT / "mobile", ROOT / "mobile-app", ROOT / "docs"]
        files: list[Path] = []
        for item in checked_dirs:
            if item.is_file():
                files.append(item)
            elif item.is_dir():
                files.extend(
                    p for p in item.rglob("*")
                    if p.is_file() and "__pycache__" not in p.parts and p.suffix != ".pyc"
                )
        for fp in files:
            text = fp.read_text(encoding="utf-8", errors="ignore")
            for pat in forbidden_patterns:
                self.assertIsNone(pat.search(text), f"Sensitive/personal pattern {pat.pattern} found in {fp}")


if __name__ == "__main__":
    unittest.main()
