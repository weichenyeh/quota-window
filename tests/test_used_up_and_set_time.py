"""額度用完不算失敗、改時間就是開啟。

Claude 用完時的句子取自 MacBook 上 Claude Code 的真實訊息；`claude --print` 在 Mac mini 上的結束碼
還沒有真實樣本，所以結束碼 0 與 1 都測。第一次真的遇到時，把當天的 ping log 拿來核對。
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "server"))
sys.path.insert(0, str(ROOT / "server" / "antigravity"))
import agy_autowake as a  # noqa: E402
import prewarm as p  # noqa: E402

WEEKLY = "You've hit your weekly limit · resets Dec 22 at 12am (Asia/Taipei)"


def run_claude(says, code):
    """以假的 claude 與暫時的家目錄執行真正的 autowake.sh，再由 status.sh 讀回結果。不送 Kuma。"""
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp)
        fake = home / "claude"
        fake.write_text("#!/bin/bash\ncat <<'X'\n" + says + "\nX\nexit " + str(code) + "\n")
        fake.chmod(0o755)
        (home / "sleep").write_text("#!/bin/bash\nexit 0\n")   # 重試前不真的等 60 秒
        (home / "sleep").chmod(0o755)
        (home / ".claude-autowake").mkdir()
        (home / ".claude-autowake/local.env").write_text("ENABLED=true\nCLAUDE_BIN=" + str(fake) + "\n")
        env = {"HOME": str(home), "PATH": str(home) + ":/usr/bin:/bin:/usr/sbin:/sbin",
               "AUTOWAKE_LOCK_DIR": str(home / "lock"), "LANG": "en_US.UTF-8"}
        rc = subprocess.run(["/bin/bash", str(ROOT / "server/claude/autowake.sh")], env=env,
                            capture_output=True, timeout=30).returncode
        out = subprocess.run(["/bin/bash", str(ROOT / "server/claude/status.sh"), "--json"], env=env,
                             capture_output=True, text=True, timeout=30).stdout
        return rc, json.loads(out)["last_run"]


class ClaudeRunner(unittest.TestCase):
    def test_weekly_limit_is_not_a_failure(self):
        for code in (0, 1):
            rc, last = run_claude(WEEKLY, code)
            self.assertEqual((rc, last["outcome"]), (0, "used_up"))
            self.assertIn("resets Dec 22", last["detail"])

    def test_answer_is_ok(self):
        self.assertEqual(run_claude("Hi! How can I help?", 0)[1]["outcome"], "ok")

    def test_real_failure_still_fails(self):
        rc, last = run_claude("Not logged in · Please run /login", 1)
        self.assertNotEqual(rc, 0)
        self.assertEqual(last["outcome"], "failed")


class AntigravityWeekUsedUp(unittest.TestCase):
    now = a.parse_iso_dt("2026-12-25T16:00:00+08:00")

    def used(self, **g):
        return a.week_used_up({"Gemini": g}, "Gemini", self.now)

    def test_used_up_until_reset(self):
        self.assertTrue(self.used(weekly=0, weekly_reset="2026-12-27T01:08:15+00:00"))

    def test_sends_when_reset_passed_or_unknown_or_left(self):
        self.assertFalse(self.used(weekly=0, weekly_reset="2026-12-25T07:59:00+00:00"))
        self.assertFalse(self.used(weekly=0, weekly_reset=None))
        self.assertFalse(self.used(weekly=3, weekly_reset="2026-12-27T01:08:15+00:00"))
        self.assertFalse(a.week_used_up({}, "Gemini", self.now))


class SetTimeTurnsOn(unittest.TestCase):
    def call(self, svc, args, enabled=False, group_rc=0):
        with mock.patch.object(p, "write_schedule") as ws, mock.patch.object(p, "set_enabled") as se, \
             mock.patch.object(p, "remember"), mock.patch.object(p, "get_enabled", return_value=enabled), \
             mock.patch.object(p, "set_group", return_value=group_rc) as sg, mock.patch("builtins.print") as pr:
            p.set_times(svc, args)
            return ws, se, sg, " ".join(str(c.args[0]) for c in pr.call_args_list)

    def test_claude(self):
        ws, se, _, said = self.call("claude", ["17:00", "07:00"])
        ws.assert_called_once_with("claude", "17:00", "07:00")
        se.assert_called_once_with("claude", True)
        self.assertIn("已開啟", said)

    def test_antigravity_turns_on_only_the_named_group(self):
        _, se, sg, _ = self.call("antigravity", ["17:00", "06:00", "gemini"])
        sg.assert_called_once_with("antigravity", ["Gemini", "daily", "on"])
        se.assert_not_called()

    def test_antigravity_without_group_says_nothing_will_be_sent(self):
        _, se, sg, said = self.call("antigravity", ["17:00", "06:00"])
        sg.assert_not_called(); se.assert_not_called()
        self.assertIn("不會送出", said)

    def test_failed_switch_is_reported(self):
        with self.assertRaises(SystemExit):
            self.call("antigravity", ["17:00", "06:00", "Gemini"], group_rc=1)

    def test_schedule_failure_leaves_switch_alone(self):
        with mock.patch.object(p, "write_schedule", side_effect=SystemExit("launchctl")), \
             mock.patch.object(p, "set_enabled") as se, self.assertRaises(SystemExit):
            p.set_times("claude", ["17:00", "07:00"])
        se.assert_not_called()


if __name__ == "__main__":
    unittest.main()
