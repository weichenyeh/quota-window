"""Compare reset times without logging in or sending a real prewarm."""
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / 'server/codex/codex_autowake.py'
spec = importlib.util.spec_from_file_location('codex_autowake', path)
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)


def sample(reset):
    return {'window_minutes': 300, 'resets_at': reset, 'used_percent': 0}


class CodexWindowTests(unittest.TestCase):
    def test_timing(self):
        for old, new, confirm, result in [
            (19000, 19000, 19000, 'unchanged'), (19000, 19001, 19001, 'unchanged'),
            (19000, 19005, 19006, 'aligned'), (19000, 19005, 19010, 'unknown'),
            (19000, 19005, None, 'unknown'), (None, 19005, 19005, 'unknown'),
            (18900, 18990, 18990, 'unknown'), (19000, 19012, 19012, 'unknown')]:
            run = dict(before=sample(old), after=sample(new), confirm=sample(confirm),
                       sent_at=1000, answered_at=1010)
            self.assertEqual(app.compare_window(run), result, run)
        run['after']['window_minutes'] = 10080
        self.assertEqual(app.compare_window(run), 'unknown')

    def test_daily_one_request_even_when_quota_is_missing(self):
        ok = subprocess.CompletedProcess([], 0, '{"type":"item.completed","item":{"type":"agent_message","text":"OK"}}\n{"type":"turn.completed"}', '')
        login = subprocess.CompletedProcess([], 0, 'Logged in using ChatGPT', '')
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with patch.multiple(app, ROOT=root, RUNS=root/'runs', RESULT=root/'last',
                                DAILY_RESULT=root/'daily', CODEX=path), \
                 patch.object(app, 'enabled', return_value=True), \
                 patch.object(app, 'kuma_push', return_value='offline'), patch.object(app, 'save_events', return_value=('a','b')), \
                 patch.object(app, 'quota_snapshot', side_effect=[{},sample(19005)]) as read, \
                 patch.object(app.subprocess, 'run', side_effect=[login,ok]) as send:
                self.assertEqual(app.run(), 0)
                self.assertEqual(read.call_count, 2)
                self.assertEqual([c.args[0][1] for c in send.call_args_list], ['login','exec'])
                self.assertEqual(json.loads((root/'daily').read_text())['comparison'], 'unknown')
