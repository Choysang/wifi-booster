import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import fwa_web_finder  # noqa: E402


class TestFwaFinderV2(unittest.TestCase):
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
        self.assertIn("Overheating Risk", joined_en)
        self.assertIn("Ping-Pong Handover", joined_en)

        joined_zh = "\n".join(res_hot["warnings_zh"])
        self.assertIn("IPv6 黑洞", joined_zh)
        self.assertIn("高温热节流", joined_zh)
        self.assertIn("乒乓切换", joined_zh)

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
        self.assertIn("warnings_en", m)
        self.assertIn("warnings_zh", m)


if __name__ == "__main__":
    unittest.main()
