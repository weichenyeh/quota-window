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

    def test_empty_reset_means_not_started(self):
        # 2026-12-15 20:36 Antigravity › Claude 週重置後的真實輸出：重置時間欄為空
        u = load("reset-empty")
        self.assertEqual(u["Claude"]["weekly"], 100)
        self.assertIsNone(u["Claude"]["weekly_reset"])
        self.assertIsNone(u["Claude"]["five_reset"])
        self.assertIsNotNone(u["Gemini"]["weekly_reset"])

    def test_unknown_value_is_rejected(self):
        with self.assertRaises(ValueError):
            a.parse_usage("Gemini Models\tWeekly Limit Remaining\tsoon\t2026-12-13T01:08:15Z\n")

    def test_empty_is_rejected(self):
        with self.assertRaises(ValueError):
            a.parse_usage("")


TZ = a.dt.timezone(a.dt.timedelta(hours=8))


def at(text):
    return a.dt.datetime.fromisoformat(text).replace(tzinfo=TZ)


def snap(weekly, weekly_reset, five=100, five_reset=None):
    return {"weekly": weekly, "weekly_reset": weekly_reset and at(weekly_reset),
            "five": five, "five_reset": five_reset and at(five_reset)}


class DetectEarlyReset(unittest.TestCase):
    """臨時重置：週額度提前回滿，而原本的重置時間還沒到。"""

    def test_early_weekly_reset_is_detected(self):
        prev = {"Claude": snap(30, "2026-12-12T20:00")}
        cur = {"Claude": snap(100, None)}
        self.assertEqual(a.detect(prev, cur, at("2026-12-10T09:00")), [("Claude", "weekly")])

    def test_natural_weekly_reset_is_not_early(self):
        prev = {"Claude": snap(0, "2026-12-08T20:26")}
        cur = {"Claude": snap(100, None)}
        self.assertEqual(a.detect(prev, cur, at("2026-12-08T20:34")), [])

    def test_early_five_hour_reset_is_detected(self):
        prev = {"Gemini": snap(50, "2026-12-13T09:00", five=40, five_reset="2026-12-10T13:00")}
        cur = {"Gemini": snap(50, "2026-12-13T09:00", five=100)}
        self.assertEqual(a.detect(prev, cur, at("2026-12-10T10:00")), [("Gemini", "five_hour")])


class PollRightAfterReset(unittest.TestCase):
    def test_reset_before_next_poll_gets_its_own_poll(self):
        cur = {"Claude": snap(0, "2026-12-08T20:26:06")}
        target = a.watch_at_target(cur, {"Claude": {"weekly": True}}, at("2026-12-08T20:18:00"))
        self.assertEqual(target, at("2026-12-08T20:28"))

    def test_off_or_far_reset_gets_none(self):
        cur = {"Claude": snap(0, "2026-12-08T20:26:06")}
        self.assertIsNone(a.watch_at_target(cur, {"Claude": {"weekly": False}}, at("2026-12-08T20:18:00")))
        self.assertIsNone(a.watch_at_target(cur, {"Claude": {"weekly": True}}, at("2026-12-08T19:00:00")))


if __name__ == "__main__":
    unittest.main()
