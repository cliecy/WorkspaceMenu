"""The engine takes itself for a unit test until it is told otherwise. Every way into the app has to come after that."""
from pathlib import Path
import re
import unittest

project = Path(__file__).resolve().parents[1]


class Entry(unittest.TestCase):
    def test_the_app_says_what_it_is_before_anything_else(self):
        source = (project / "WorkspaceMenu/Engine.swift").read_text(encoding="utf-8")
        body = source.split("static func main() {", 1)[1]
        lines = [l.strip() for l in body.splitlines()]
        first = next(l for l in lines if l and not l.startswith("//"))
        self.assertEqual(first, "workspaceMenuIsTheApp()")

    def test_that_turns_both_marks_off(self):
        engine = project / "Vendor/AeroSpace/Sources/AppBundle"
        source = "\n".join(p.read_text(encoding="utf-8") for p in engine.rglob("*.swift"))
        body = re.search(r"func workspaceMenuIsTheApp\(\) \{(.*?)\n\}", source, re.S)
        self.assertIsNotNone(body)
        self.assertIn("_isUnitTest = false", body[1])
        self.assertIn("_isCli = false", body[1])


if __name__ == "__main__":
    unittest.main()
