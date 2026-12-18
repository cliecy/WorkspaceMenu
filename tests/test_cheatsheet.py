"""The cheatsheet's workspace-to-monitor note is generated from aerospace.toml."""
from pathlib import Path
import sys
import tempfile
import tomllib
import unittest

project = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(project / "scripts"))
import cheatsheet  # noqa: E402


class Cheatsheet(unittest.TestCase):
    def test_example_is_in_sync(self):
        self.assertEqual(cheatsheet.main(["--check"]), 0, "Run: python3 scripts/cheatsheet.py")

    def test_owner_layout(self):
        config = tomllib.loads("""
            [workspace-to-monitor-force-assignment]
            1 = ['EV3895', 'LG ULTRAFINE \\(2\\)', 'main']
            2 = ['EV3895', 'LG ULTRAFINE \\(2\\)', 'main']
            7 = ['EV3895', 'LG ULTRAFINE \\(2\\)', 'main']
            8 = ['U2718Q', 'LG ULTRAFINE \\(1\\)', 'main']
            9 = ['U2718Q', 'LG ULTRAFINE \\(1\\)', 'main']
            10 = ['U2718Q', 'LG ULTRAFINE \\(1\\)', 'main']
        """)
        self.assertEqual(
            cheatsheet.note(config),
            "<p>工作区固定在以下显示器，箭头后为找不到前一块时的备选："
            "1–2 EV3895 → LG ULTRAFINE (2) → 主屏；7 EV3895 → LG ULTRAFINE (2) → 主屏；"
            "8–10 U2718Q → LG ULTRAFINE (1) → 主屏。</p>")

    def test_patterns(self):
        config = {"workspace-to-monitor-force-assignment": {
            "S": "secondary", "2": 2, "10": "^built-in retina display$", "1": ["<b>&", "main"]}}
        self.assertEqual(
            cheatsheet.note(config),
            "<p>工作区固定在以下显示器，箭头后为找不到前一块时的备选："
            "1 &lt;b&gt;&amp; → 主屏；2 第 2 块屏；10 内置屏；S 副屏。</p>")
        self.assertEqual(cheatsheet.note({}), "<p>未固定工作区所在的显示器。</p>")

    def test_render(self):
        page = (f"<section>\n  <h2>x</h2>\n  {cheatsheet.BEGIN}\n  <p>stale</p>\n  {cheatsheet.END}\n"
                "  <ul></ul>\n</section>\n")
        config = {"workspace-to-monitor-force-assignment": {"1": "main"}}
        once = cheatsheet.render(page, config)
        self.assertIn(f"  {cheatsheet.BEGIN}\n  <p>工作区固定", once)
        self.assertNotIn("stale", once)
        self.assertTrue(once.endswith("  <ul></ul>\n</section>\n"))
        self.assertEqual(cheatsheet.render(once, config), once)
        with self.assertRaises(SystemExit):
            cheatsheet.render("<p>no markers</p>", config)

    def test_render_adjacent_markers(self):
        # The error message tells people to add the two marker lines; they work with nothing between them.
        page = f"<div>\n    {cheatsheet.BEGIN}\n    {cheatsheet.END}\n</div>\n"
        config = {"workspace-to-monitor-force-assignment": {"1": "main"}}
        once = cheatsheet.render(page, config)
        self.assertEqual(once, f"<div>\n    {cheatsheet.BEGIN}\n    {cheatsheet.note(config)}\n    {cheatsheet.END}\n</div>\n")
        self.assertEqual(cheatsheet.render(once, config), once)

    def test_check_and_write(self):
        with tempfile.TemporaryDirectory() as folder:
            toml, page = Path(folder, "a.toml"), Path(folder, "c.html")
            toml.write_text("[workspace-to-monitor-force-assignment]\n1 = 'main'\n")
            page.write_text(f"{cheatsheet.BEGIN}\n<p></p>\n{cheatsheet.END}\n")
            args = ["--config", str(toml), "--html", str(page)]
            self.assertEqual(cheatsheet.main([*args, "--check"]), 1)
            self.assertEqual(cheatsheet.main(args), 0)
            self.assertEqual(cheatsheet.main([*args, "--check"]), 0)
            self.assertIn("1 主屏", page.read_text())


if __name__ == "__main__":
    unittest.main()
