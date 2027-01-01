"""Every picture and file the documents point to must exist and reach GitHub.
docs/icons was once left out by a .gitignore pattern, so the README had broken pictures everywhere except on the maintainer's Mac."""
import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
LINK = re.compile(r'\]\((?!https?:|#|mailto:)([^)#\s]+)|src="(?!https?:)([^"]+)"')


def targets():
    for page in [*ROOT.glob("*.md"), *(ROOT / "docs").glob("*.md")]:
        for a, b in LINK.findall(page.read_text(encoding="utf-8")):
            yield page.name, (page.parent / (a or b)).resolve()


class Docs(unittest.TestCase):
    def test_links_exist(self):
        found = list(targets())
        self.assertGreater(len(found), 20)
        self.assertEqual([], [f"{p} -> {t}" for p, t in found if not t.exists()])

    def test_links_are_not_ignored(self):
        if not (ROOT / ".git").exists():
            self.skipTest("not a git checkout")
        files = sorted({str(t.relative_to(ROOT)) for _, t in targets()})
        out = subprocess.run(["git", "-C", str(ROOT), "check-ignore", "--no-index", *files], capture_output=True, text=True).stdout
        self.assertEqual("", out)


if __name__ == "__main__":
    unittest.main()
