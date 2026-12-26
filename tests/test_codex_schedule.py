"""Exercise actual plist/config round trips without touching launchd or sending requests."""
import importlib.util
import json
import plistlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def load(rel):
    spec = importlib.util.spec_from_file_location('test_service', ROOT / rel)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class ScheduleTests(unittest.TestCase):
    def setUp(self):
        self.server = load('server/prewarm.py')
        self.runner = load('server/codex/codex_autowake.py')
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        d = Path(tmp.name)
        s, r = self.server, self.runner
        r.ROOT = s.AGENTS = d
        s.CONFIG = d/'prewarm.json'
        s.SERVICES['codex']['config'] = r.CONFIG = d/'config.json'
        r.INSTALLED = d/'runner.py'
        r.CODEX = Path(__file__)
        r.PLIST = s.plist_path('codex')
        r.CONFIG.write_text(json.dumps(dict(enabled=False, keep=123)))
        r.PLIST.write_bytes(plistlib.dumps(dict(StartCalendarInterval=dict(Hour=7, Minute=0))))
        stub = patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess([], 0))
        self.run_cmd = stub.start()
        self.addCleanup(stub.stop)

    def test_split_then_reinstall_preserves_times_and_switch(self):
        s, r = self.server, self.runner
        self.assertEqual(r.schedule(), ('07:00','07:00'))
        s.set_times('codex',['08:15','10:30'])
        self.assertTrue(r.enabled())
        s.set_enabled('codex',False)
        r.install()
        self.assertFalse(r.enabled())
        self.assertEqual(s.read_schedule('codex'), ('08:15','10:30'))
        self.assertEqual(r.schedule(), s.read_schedule('codex'))
        self.assertEqual(json.loads(r.CONFIG.read_text()),dict(enabled=False,keep=123))
        s.set_enabled('codex',True)
        self.assertTrue(r.enabled())
        self.assertEqual(r.schedule(), ('08:15','10:30'))

    def test_failed_reload_rolls_back_and_stays_off(self):
        self.run_cmd.side_effect=[None,subprocess.CalledProcessError(1,'bootstrap'),None]
        with self.assertRaises(SystemExit):
            self.server.set_times('codex',['05:00','06:00'])
        self.assertEqual(self.runner.schedule(), ('07:00','07:00'))
        self.assertFalse(self.runner.enabled())

    def test_manual_does_not_enable_schedule(self):
        with patch.object(self.server,'run_in_login_session',return_value=0) as command:
            self.server.now('codex')
            self.assertEqual(command.call_args.args[0][-1], 'manual')
        self.assertFalse(self.runner.enabled())

    def test_cli_uses_shared_schedule(self):
        cli = load('cli/prewarm.py')
        with patch.object(cli,'run_remote',return_value=subprocess.CompletedProcess([],0)) as send:
            cli.dispatch_service('codex',['time','08:15','10:30'])
            send.assert_called_once_with(cli.PREWARM+' set codex 08:15 10:30')
