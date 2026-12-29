import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import fwa_web_finder  # noqa: E402


class TestFwaFinderV21(unittest.TestCase):
    def test_5g_100mhz_outscores_weak_bandwidth_4g(self) -> None:
        m_5g = {
            "mode": "5G(SA)", "bandwidth_mhz": 100, "ca_active": False,
            "rsrp": -76, "rsrq": -9, "sinr": 14, "rank": 2, "bler": 0,
            "dominance_gap": 10, "temperature_c": 68.0, "ipv6_blackhole": False,
        }
        m_4g = {
            "mode": "4G(LTE)", "bandwidth_mhz": 10, "ca_active": False,
            "rsrp": -70, "rsrq": -9, "sinr": 15, "rank": 2, "bler": 0,
            "dominance_gap": 12, "temperature_c": 68.0, "ipv6_blackhole": False,
        }
        s5 = fwa_web_finder.compute_fwa_score(m_5g, pci_flips=0, sinr_std=0.5)
        s4 = fwa_web_finder.compute_fwa_score(m_4g, pci_flips=0, sinr_std=0.5)
        self.assertGreater(s5["score"], s4["score"])
        self.assertEqual(s5["grade_en"], "Excellent")
        self.assertEqual(s5["grade_zh"], "极佳")
        self.assertIn("qoe_en", s5)
        self.assertIn("qoe_zh", s5)
        self.assertFalse(s5["capped"])

    def test_monotonic_real_world_qoe_ordering(self) -> None:
        """Scores must track real-world measured QoE monotonically."""
        base = {
            "mode": "5G(SA)", "bandwidth_mhz": 100, "ca_active": False,
            "rsrq": -9, "temperature_c": 70.0, "ipv6_blackhole": False,
        }
        # Real measured BEFORE (indoor, 24 Mbps DL / 380 ms UL bloat)
        indoor_weak = {**base, "rsrp": -91, "sinr": 5, "rank": 1, "bler": 8, "dominance_gap": 5}
        # Severe IPv6 blackhole (1-4s page stalls) even with strong RF
        blackhole = {**base, "rsrp": -72, "sinr": 14, "rank": 2, "bler": 0, "dominance_gap": 11, "ipv6_blackhole": True}
        # 4G narrow 10MHz fallback
        lte_10m = {**base, "mode": "4G(LTE)", "bandwidth_mhz": 10, "rsrp": -74, "sinr": 14, "rank": 2, "bler": 0, "dominance_gap": 12}
        # Good window spot but still single-stream Rank 1 & warm
        window_r1 = {**base, "rsrp": -78, "sinr": 12, "rank": 1, "bler": 1, "dominance_gap": 9, "temperature_c": 79.0}
        # Real measured AFTER (best cool window spot, 131-178 Mbps DL / 62 ms UL)
        window_best = {**base, "rsrp": -72, "sinr": 14, "rank": 2, "bler": 0, "dominance_gap": 11, "temperature_c": 71.0}

        s_indoor = fwa_web_finder.compute_fwa_score(indoor_weak, 0, 1.5)["score"]
        s_bh = fwa_web_finder.compute_fwa_score(blackhole, 0, 0.5)["score"]
        s_lte = fwa_web_finder.compute_fwa_score(lte_10m, 0, 0.5)["score"]
        s_wr1 = fwa_web_finder.compute_fwa_score(window_r1, 0, 0.8)["score"]
        s_best = fwa_web_finder.compute_fwa_score(window_best, 0, 0.5)["score"]

        self.assertLess(s_indoor, 55)
        self.assertLessEqual(s_bh, 54)
        self.assertLess(s_bh, s_lte)
        self.assertLess(s_lte, s_wr1)
        self.assertLess(s_wr1, s_best)
        self.assertGreaterEqual(s_best, 82)

    def test_water_bucket_hard_caps(self) -> None:
        strong = {
            "mode": "5G(SA)", "bandwidth_mhz": 100, "ca_active": False,
            "rsrp": -72, "rsrq": -9, "sinr": 18, "rank": 2, "bler": 0,
            "dominance_gap": 12, "temperature_c": 65.0, "ipv6_blackhole": False,
        }
        r_v6 = fwa_web_finder.compute_fwa_score({**strong, "ipv6_blackhole": True}, 0, 0.5)
        self.assertTrue(r_v6["capped"])
        self.assertLessEqual(r_v6["score"], 54)

        r_bler = fwa_web_finder.compute_fwa_score({**strong, "bler": 12}, 0, 0.5)
        self.assertTrue(r_bler["capped"])
        self.assertLessEqual(r_bler["score"], 48)

        r_sinr = fwa_web_finder.compute_fwa_score({**strong, "sinr": 0}, 0, 0.5)
        self.assertTrue(r_sinr["capped"])
        self.assertLessEqual(r_sinr["score"], 42)

        r_rsrp = fwa_web_finder.compute_fwa_score({**strong, "rsrp": -110}, 0, 0.5)
        self.assertTrue(r_rsrp["capped"])
        self.assertLessEqual(r_rsrp["score"], 40)

        r_hot = fwa_web_finder.compute_fwa_score({**strong, "temperature_c": 86.0}, 0, 0.5)
        self.assertTrue(r_hot["capped"])
        self.assertLessEqual(r_hot["score"], 65)

    def test_bilingual_overheating_ipv6_blackhole_and_pingpong_warnings(self) -> None:
        m = {
            "mode": "5G(SA)", "bandwidth_mhz": 100, "ca_active": False,
            "rsrp": -75, "rsrq": -10, "sinr": 16, "rank": 2, "bler": 0,
            "dominance_gap": 12, "temperature_c": 84.0, "ipv6_blackhole": True,
        }
        res_hot = fwa_web_finder.compute_fwa_score(m, pci_flips=2, sinr_std=2.5)
        m_cool = {**m, "temperature_c": 65.0, "ipv6_blackhole": False}
        res_cool = fwa_web_finder.compute_fwa_score(m_cool, pci_flips=0, sinr_std=0.5)
        self.assertLess(res_hot["score"], res_cool["score"])

        joined_en = "\n".join(res_hot["warnings_en"])
        self.assertIn("IPv6 Blackhole", joined_en)
        self.assertIn("Overheating", joined_en)
        self.assertIn("Ping-Pong Handover", joined_en)

        joined_zh = "\n".join(res_hot["warnings_zh"])
        self.assertIn("IPv6 黑洞", joined_zh)
        self.assertIn("高温过热", joined_zh)
        self.assertIn("乒乓切换", joined_zh)

    def test_real_qoe_score_calibration(self) -> None:
        fast = fwa_web_finder.compute_real_qoe_score(130.0, 26.0, 4.0, 0, loaded_delta_ms=15.0, ul_mbps=22.0, ul_loaded_delta_ms=35.0)
        slow = fwa_web_finder.compute_real_qoe_score(12.0, 140.0, 35.0, 2, loaded_delta_ms=320.0, ul_mbps=2.0, ul_loaded_delta_ms=420.0)
        collapsed = fwa_web_finder.compute_real_qoe_score(110.0, 28.0, 5.0, 0, loaded_delta_ms=20.0, ul_mbps=15.0, rf_collapsed=True)
        self.assertGreaterEqual(fast["qoe_score"], 84)
        self.assertEqual(fast["bloat_grade"], "A")
        self.assertEqual(fast["ul_bloat_grade"], "B")
        self.assertLess(slow["qoe_score"], 45)
        self.assertEqual(slow["ul_bloat_grade"], "F")
        self.assertLessEqual(collapsed["qoe_score"], 58)
        self.assertIn("Collapse", collapsed["verdict_en"])

    def test_nsa_anchor_cap_and_indoor_stop_loss_and_rf_collapse(self) -> None:
        nsa_weak = {
            "mode": "5G(NSA)", "is_nsa": True, "bandwidth_mhz": 100, "ca_active": False,
            "rsrp": -76, "rsrq": -9, "sinr": 16, "rank": 2, "bler": 0,
            "anchor_rsrp": -108, "anchor_sinr": -2, "dominance_gap": 10, "temperature_c": 66.0, "ipv6_blackhole": False,
        }
        r_nsa = fwa_web_finder.compute_fwa_score(nsa_weak, 0, 0.5)
        self.assertTrue(r_nsa["capped"])
        self.assertLessEqual(r_nsa["score"], 58)

        weak_indoor = {**nsa_weak, "is_nsa": False, "mode": "5G(SA)", "rsrp": -102, "sinr": 2, "anchor_rsrp": None, "anchor_sinr": None}
        r_sl = fwa_web_finder.compute_fwa_score(weak_indoor, 0, 0.5)
        self.assertTrue(r_sl["indoor_stop_loss"])
        self.assertIn("Indoor Physical Limit", "\n".join(r_sl["warnings_en"]))

        col, en_msg, zh_msg = fwa_web_finder._check_rf_collapse(
            {"mode": "5G(SA)", "rank": 2, "sinr": 15, "bler": 0},
            [{"mode": "5G(SA)", "rank": 1, "sinr": 8, "bler": 8}],
        )
        self.assertTrue(col)
        self.assertIn("Rank 2→1", en_msg)
        self.assertIn("SINR", zh_msg)

    def test_invalid_positive_rsrq_sanitized(self) -> None:
        m_pos = {
            "mode": "5G(SA)", "bandwidth_mhz": 100, "ca_active": False,
            "rsrp": -72, "rsrq": 2, "sinr": 14, "rank": 2, "bler": 0,
            "dominance_gap": 10, "temperature_c": 65.0, "ipv6_blackhole": False,
        }
        m_none = {**m_pos, "rsrq": None}
        r_pos = fwa_web_finder.compute_fwa_score(m_pos, 0, 0.5)
        r_none = fwa_web_finder.compute_fwa_score(m_none, 0, 0.5)
        self.assertEqual(r_pos["breakdown"]["rsrq_load"], r_none["breakdown"]["rsrq_load"])
        self.assertEqual(r_pos["breakdown"]["rsrq_load"], 3.8)

    def test_ping_output_parses_gbk_and_utf8(self) -> None:
        gbk_bytes = "来自 1.1.1.1 的回复: 字节=32 时间=28ms TTL=56\r\n来自 1.1.1.1 的回复: 字节=32 时间<1ms TTL=56".encode("gbk")
        utf8_bytes = b"64 bytes from 1.1.1.1: icmp_seq=1 ttl=56 time=24.3 ms\n"
        self.assertEqual(fwa_web_finder._parse_ping_rtts(gbk_bytes), [28.0, 1.0])
        self.assertEqual(fwa_web_finder._parse_ping_rtts(utf8_bytes), [24.3])

    def test_cgnat_detection(self) -> None:
        self.assertTrue(fwa_web_finder.is_cgnat("100.82.111.213"))
        self.assertTrue(fwa_web_finder.is_cgnat("10.0.0.5"))
        self.assertFalse(fwa_web_finder.is_cgnat("1.1.1.1"))
        self.assertFalse(fwa_web_finder.is_cgnat("131.226.73.22"))

    def test_demo_client_metrics(self) -> None:
        cpe = fwa_web_finder.CpeClient(demo=True)
        m = cpe.read_metrics()
        self.assertIn("score", m)
        self.assertGreaterEqual(m["score"], 0)
        self.assertLessEqual(m["score"], 100)
        self.assertIn("temperature_c", m)
        self.assertIn("qoe_en", m)
        self.assertIn("qoe_zh", m)
        self.assertIn("breakdown", m)


if __name__ == "__main__":
    unittest.main()
