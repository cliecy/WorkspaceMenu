"""Run the position helper only against a disposable home and synthetic preferences."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


script = Path(__file__).resolve().parents[1] / "scripts/position.sh"
group = "TrailingItemPreferredPositions"
key = "status:WorkspaceMenu::Item-0"
legacy = "local.cliecy.WorkspaceMenu::Item-0"


class Position(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="position home ")
        self.addCleanup(tmp.cleanup)
        home = Path(tmp.name)
        self.prefs = home / "Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist"
        self.backup = home / "Library/Application Support/WorkspaceMenu/position.json"
        self.prefs.parent.mkdir(parents=True)
        self.env = dict(HOME=str(home), PATH=f"{home}:{os.environ['PATH']}")
        self.tool("sw_vers", 'echo "${VERSION:-27.2.1}"')
        if sys.platform != "darwin":
            self.tool("plutil", "exit 91")
        self.seed({key: 48.75})

    def tool(self, name, body):
        path = Path(self.env["HOME"]) / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o700)

    def seed(self, positions):
        data = {group: {"module:Clock": 0.0, "other": 16.5, **positions}, "unrelated": [True]}
        self.prefs.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
        return data

    def invoke(self, *args, ok=True):
        before = self.prefs.read_bytes()
        proc = subprocess.run([str(script), *args], env=self.env, capture_output=True, text=True)
        self.assertEqual(proc.returncode == 0, ok, proc.stderr)
        if not ok or not args:
            self.assertEqual(self.prefs.read_bytes(), before)
        return proc.stdout

    def test_default_and_guardrails(self):
        self.assertIn("48.75", self.invoke())
        self.invoke("--restore", ok=False)
        self.invoke("--right", "--restore", ok=False)
        self.env["VERSION"] = "26.7"
        self.invoke("--right", ok=False)
        del self.env["VERSION"]
        for values in [{}, {legacy: 3, key: 4}, {"status:OtherWorkspaceMenu::Item-0": 3},
                       {key: "84"}, {key: False}, {key: float("nan")}]:
            self.seed(values)
            self.invoke("--right", ok=False)
        self.assertFalse(self.backup.exists())

    def test_writer_failure_and_verification(self):
        for result in ["exit 1", "exit 0"]:
            self.tool("plutil", result)
            self.invoke("--right", ok=False)
            self.assertEqual(json.loads(self.backup.read_text()), {"key": key, "value": 48.75})

    @unittest.skipUnless(sys.platform == "darwin", "uses macOS plutil on a temporary plist")
    def test_real_plutil_preserves_other_items_and_original_type(self):
        for item, value in [(key, 48.75), (legacy, 42), ("status:" + legacy, 29.5)]:
            with self.subTest(item=item):
                expected = self.seed({item: value})
                self.invoke("--right")
                self.invoke("--right")
                expected[group][item] = 1.0
                self.assertEqual(plistlib.loads(self.prefs.read_bytes()), expected)
                expected = self.seed({item: 1.0, "other": 27.0})
                self.invoke("--restore")
                expected[group][item] = value
                actual = plistlib.loads(self.prefs.read_bytes())
                self.assertEqual(actual, expected)
                self.assertIs(type(actual[group][item]), type(value))
                self.assertFalse(self.backup.exists())

    def test_stale_backup_cannot_move_a_different_or_manually_moved_item(self):
        self.backup.parent.mkdir(parents=True)
        self.backup.write_text(json.dumps({"key": key, "value": 42.0}))
        for values in [{legacy: 1.0}, {key: 9.0}, {key: 1.0, legacy: 8.0}]:
            self.seed(values)
            self.invoke("--restore", ok=False)
            self.assertTrue(self.backup.exists())


if __name__ == "__main__":
    unittest.main()
