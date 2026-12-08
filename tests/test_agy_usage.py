"""以 `agy -p /usage` 的真實輸出驗證解析；Antigravity 改格式時先在這裡失敗，而不是讓輪詢靜默中斷。

執行：python3 -m unittest discover -s tests
新增情境：把當下的 `agy -p /usage` 輸出存進 tests/fixtures/agy-usage-<情境>.tsv，再補一個測試。
"""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "server" / "antigravity"))
import agy_autowake as a  # noqa: E402

FIX = ROOT / "tests" / "fixtures"


def load(name):
    return a.parse_usage((FIX / ("agy-usage-" + name + ".tsv")).read_text())


class ParseUsage(unittest.TestCase):
    def test_normal(self):
        u = load("normal")
        self.assertEqual(set(u), {"Gemini", "Claude"})
        self.assertEqual(u["Claude"]["weekly"], 100)
        self.assertEqual(u["Claude"]["five"], 99)
        self.assertIsNotNone(u["Claude"]["weekly_reset"])

    def test_week_used_up_keeps_other_group(self):
        u = load("week-used-up")
        self.assertEqual(u["Claude"]["weekly"], 0)
        self.assertIsNone(u["Claude"]["five"])
        self.assertTrue(u["Claude"].get("five_disabled"))
        self.assertEqual(u["Gemini"]["five"], 100)

    def test_not_started_means_no_reset(self):
        u = load("not-started")
        self.assertIsNone(u["Claude"]["weekly_reset"])
        self.assertIsNone(u["Claude"]["five_reset"])

    def test_unknown_value_is_rejected(self):
        with self.assertRaises(ValueError):
            a.parse_usage("Gemini Models\tWeekly Limit Remaining\tsoon\t2026-12-13T01:08:15Z\n")

    def test_empty_is_rejected(self):
        with self.assertRaises(ValueError):
            a.parse_usage("")


if __name__ == "__main__":
    unittest.main()
