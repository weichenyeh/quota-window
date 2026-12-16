"""以 `claude auth status --text` 的真實輸出驗證登入到期日的解析與提醒時機。

執行：python3 -m unittest discover -s tests
新增情境：把當下的輸出存進 tests/fixtures/claude-auth-status-<情境>.txt，再補一個測試。
"""
import datetime as dt
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "server"))
import prewarm as p  # noqa: E402

FIX = ROOT / "tests" / "fixtures"


def load(name):
    return p.parse_sign_in_ends((FIX / ("claude-auth-status-" + name + ".txt")).read_text())


class ParseSignInEnds(unittest.TestCase):
    def test_range(self):
        e = load("range")
        self.assertEqual(e["early"], "2027-01-10")
        self.assertEqual(e["late"], "2027-01-13")
        self.assertEqual(e["until"], "2027-01-13T06:07:08.484Z")
        self.assertFalse(e["urgent"])

    def test_old_version_has_no_line(self):
        self.assertIsNone(load("no-line"))

    def test_any_day_now_is_urgent(self):
        e = p.parse_sign_in_ends("Login method: Claude Pro account\nSign-in ends: any day now\n")
        self.assertTrue(e["urgent"])
        self.assertIsNone(e["early"])


class Warning(unittest.TestCase):
    entry = {"sign_in_ends": load("range")}

    def test_quiet_until_three_days_before_earlier_date(self):
        self.assertIsNone(p.sign_in_warning(self.entry, dt.date(2027, 1, 6)))

    def test_warns_three_days_before_earlier_date(self):
        msg = p.sign_in_warning(self.entry, dt.date(2027, 1, 7))
        self.assertIn("2027-01-10", msg)
        self.assertIn("claude auth login", msg)

    def test_urgent_always_warns(self):
        e = {"sign_in_ends": p.parse_sign_in_ends("Sign-in ends: may have ended\n")}
        self.assertIsNotNone(p.sign_in_warning(e, dt.date(2026, 1, 1)))

    def test_no_dates_no_warning(self):
        self.assertIsNone(p.sign_in_warning({}, dt.date(2027, 1, 12)))


if __name__ == "__main__":
    unittest.main()
