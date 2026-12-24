"""python3 -B -m unittest lab/test_analyse.py (from lab/: python3 -B -m unittest test_analyse). Starts nothing."""
import pathlib, sys, unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import analyse
from analyse import slots

SCREEN = [0, 0, 1000, 800]
CORNER = (999, 750, 400, 700)
LEFT, RIGHT = (10, 40, 485, 700), (505, 40, 485, 700)
FULL = (10, 40, 980, 700)
SCENE = {
    "screen": SCREEN, "colors": [[30, 60, 200], [20, 160, 60], [210, 30, 30]],
    "windows": {1: {"role": "home", "pid": 11}, 2: {"role": "kind", "pid": 12}, 3: {"role": "mate", "pid": 13}},
    "workspaces": {"2": {"windows": {2: list(LEFT), 3: list(RIGHT)}, "tiled": [2, 3], "focus": 2, "points": [(252, 390), (747, 390)]}},
}


def win(t, **rects):
    return {"t": t, "e": "win", "w": {k[1:]: [0, *r, 1] for k, r in rects.items()}, "gone": []}


def front(t, pid):
    return {"t": t, "e": "front", "pid": pid}


START = [win(0, w1=FULL, w2=CORNER, w3=CORNER), front(0, 11)]


def judge(*events, keys=(), scene=SCENE):
    apps = [{"t": t, "e": "key", "w": w} for t, w in keys]
    return analyse.switch(START + list(events), apps, scene, 1.0, 3.0, "2")


class SwitchTests(unittest.TestCase):
    def test_clean(self):
        r = judge(win(1.02, w2=LEFT, w3=RIGHT), win(1.03, w1=CORNER), front(1.025, 12), keys=[(1.028, 2)])
        self.assertEqual((r["bare"], r["partly_bare"], r["slides"], r["spread"], r["ready"]), (0, 0, 0, 0, 20))
        self.assertEqual((r["front"], r["keys_late"], r["front_before_placed"], r["old_gone"]), (25, 28, 0, 30))
        self.assertTrue(r["ok"])

    def test_bare_desktop(self):
        r = judge(win(1.02, w1=CORNER), win(1.05, w3=RIGHT), win(1.12, w2=LEFT), front(1.02, 12))
        self.assertEqual((r["bare"], r["partly_bare"], r["spread"]), (30, 100, 70))
        self.assertEqual(r["front_before_placed"], 100)

    def test_slide(self):
        way = [win(1.02 + i * 0.02, w2=(999 - 200 * i, 750 - 140 * i, 485, 700)) for i in range(1, 5)]
        r = judge(win(1.02, w3=RIGHT), *way, win(1.15, w2=LEFT), win(1.2, w1=CORNER), front(1.0, 12))
        self.assertEqual((r["slides"], r["long_slides"], r["windows"]["kind"]["steps"]), (1, 1, 5))
        self.assertEqual(r["slide_ms"], 110)
        self.assertEqual(r["windows"]["kind"]["placed"], 150)

    def test_going_back_and_forth_is_not_a_slide(self):
        r = judge(win(1.02, w2=LEFT, w3=RIGHT, w1=CORNER), win(1.1, w1=FULL, w2=CORNER), win(1.2, w2=LEFT, w1=CORNER), front(1.0, 12))
        self.assertEqual((r["bounced"], r["slides"], r["windows"]["kind"]["visits"], r["ready"]), (True, 0, 2, 200))
        self.assertFalse(judge(win(1.02, w2=LEFT, w3=RIGHT, w1=CORNER), front(1.0, 12))["bounced"])

    def test_resizing_in_place_is_not_a_slide(self):
        r = judge(win(1.02, w2=(10, 40, 980, 700), w3=RIGHT), win(1.05, w2=LEFT), win(1.06, w1=CORNER), front(1.0, 12))
        self.assertEqual((r["slides"], r["resized_in_view"], r["ready"]), (0, 1, 50))

    def test_faults_at_the_end(self):
        r = judge(win(1.02, w3=(505, 40, 480, 700)))
        self.assertEqual((r["in_corner"], r["off"], r["left_over"], r["front_wrong_after"]), (1, 1, 1, True))
        self.assertFalse(r["ok"])
        swapped = judge(win(1.02, w2=RIGHT, w3=LEFT, w1=CORNER), front(1.1, 12))
        self.assertTrue(swapped["order_wrong"])
        self.assertEqual(swapped["off"], 2)

    def test_window_that_never_left_view(self):
        r = analyse.switch([win(0, w1=CORNER, w2=LEFT, w3=RIGHT), front(0, 12)], [], SCENE, 1.0, 3.0, "2")
        self.assertEqual((r["spread"], r["slides"], r["front"], r["ok"]), (None, 0, 0, True))

    def test_pictures(self):
        blue, red, black = [30, 60, 200], [208, 33, 30], [0, 0, 0]
        seen = [{"t": 0.5, "e": "seen", "c": [blue, blue]}, {"t": 1.1, "e": "seen", "c": [black, red]}, {"t": 1.15, "e": "seen", "c": [red, red]}]
        self.assertEqual(analyse.seen_uncovered(seen, 1.0, 3.0, SCENE["colors"]), 50)
        self.assertIsNone(analyse.seen_uncovered([], 1.0, 3.0, SCENE["colors"]))

    def test_late_app_pulls_back(self):
        r = judge(win(1.02, w2=LEFT, w3=RIGHT), win(1.03, w1=CORNER), front(1.02, 12), front(1.1, 11))
        self.assertEqual((r["front_wrong_after"], r["ok"], r["front_log"]), (True, False, [[20, "kind"], [100, "home"]]))
        self.assertEqual(analyse.summary([r | {"model": "1"}])["pulled_back"], 1)

    def test_slots(self):
        self.assertEqual(slots([0, 30, 1000, 720], 2), [(10, 40, 485, 700), (505, 40, 485, 700)])

    def test_summary(self):
        s = analyse.summary([judge(win(1.02, w2=LEFT, w3=RIGHT), win(1.03, w1=CORNER), front(1.02, 12))] * 3)
        self.assertEqual((s["n"], s["bare_n"], s["failed"], s["keys_never"]), (3, 0, 0, 3))


if __name__ == "__main__":
    unittest.main()
