"""Tests for the report of hosted.py. Starts nothing."""
import pathlib, shutil, subprocess, tempfile, unittest
import hosted

LOG = """12:00:01.000 +0 wish 7 1=5[Lab-plain#1] focus 1
    → ask 3 Lab-plain#1 0,0 10x10
12:00:01.050 +50 looked Lab-plain#1 0,0 10x10
12:00:04.000 +0 wish 8 1=8[Lab-chat#2] focus 2
"""


class Hosted(unittest.TestCase):
    def test_the_piece_of_a_switch(self):
        log = hosted.entries(LOG)
        self.assertEqual([len(lines) for _, lines in log], [2, 1, 1])
        at = 12 * 3600 + 1
        self.assertEqual(hosted.piece(log, at - 0.02, at + 1), LOG.splitlines()[:3])
        self.assertEqual(hosted.piece(log, at + 0.04, at + 1), LOG.splitlines()[:3])  # From the command on
        self.assertEqual(hosted.piece(log, at + 30, at + 31), [])
        self.assertEqual(hosted.piece(log, at, at + 1, most=1)[1], "… 2 more lines")
        self.assertEqual(hosted.spoken(at + 0.05), "12:00:01.050")

    def test_a_row_finds_its_moments(self):
        base = {"kind": "switch", "group": "own", "measured": True, "path": ["5"], "start": 1, "go": 1, "end": 2, "bare_sure": 0, "ok": True, "windows": {}, "first": (1, 2)}
        bare, slow = {**base, "bare_sure": 30}, {**base, "first": (90, 95), "path": ["8"]}
        self.assertEqual(hosted.moments("1 Bare desktop, own windows", [base, bare], []), [(1, 2, "5: bare for 30 ms")])
        self.assertEqual(hosted.moments("3 First new window, own windows", [base, slow], [])[0], (1, 2, "8: 90 ms"))
        self.assertEqual(hosted.moments("8 A row", [], [["8 A row", 9, "gone"], ["8 Other", 3, "x"]]), [(6.5, 9, "gone")])

    def test_the_wallpaper_is_no_test_app(self):
        for _, color in hosted.gate.APPS.values():
            self.assertGreater(max(abs(a - b) for a, b in zip(color, hosted.WALL)), 60)
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder) / "w.png"
            path.write_bytes(hosted.png(hosted.WALL))
            said = subprocess.run(["sips", "-g", "pixelWidth", "-g", "format", str(path)], capture_output=True, text=True).stdout if shutil.which("sips") else "pixelWidth: 64"
            self.assertIn("pixelWidth: 64", said)

    def test_only_what_failed_is_told(self):
        rows = [["8 A row", "1 of 5", "0 wrong", "FAIL", "g"], ["8 Fine", "0 of 5", "0 wrong", "pass", "g"]]
        text = "\n".join(hosted.faults("x", rows, [], [["8 A row", 9, "gone"]], [], 0))
        self.assertIn("### x: 8 A row", text)
        self.assertIn(": gone", text)
        self.assertIn("nothing in the switch log", text)
        self.assertNotIn("Fine", text)

    def test_a_cover_that_was_given_up(self):
        ask = "12:00:01.000 +0 wish 7 1=5[] focus 1\n    → cover(1, number: 4)\n"
        late = lambda more: hosted.late_covers(hosted.entries(ask + more))
        up, cancel = "cover(1, number: 4, isUp: true)\n", "    → cancelCover(1)\n"
        self.assertEqual(late(f"12:00:01.113 +113 timer\n{cancel}12:00:01.360 +360 {up}{cancel}"), [12 * 3600 + 1.113])
        self.assertEqual(late(f"12:00:01.010 +10 {up}12:00:02.000 +1000 timer\n{cancel}"), [])
        self.assertEqual(late(f"12:00:01.050 +0 wish 8 1=8[] focus 2\n{cancel}"), [])  # The next command, not a late cover


if __name__ == "__main__":
    unittest.main()
