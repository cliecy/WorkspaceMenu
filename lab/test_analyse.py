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
    "workspaces": {"2": {"windows": {2: list(LEFT), 3: list(RIGHT)}, "tiled": [2, 3], "focus": 2}},
    "points": [(252, 390), (500, 390), (747, 390)],
}


def win(t, **rects):
    return {"t": t, "e": "win", "w": {k[1:]: [0, *r, 1] for k, r in rects.items()}, "gone": []}


def front(t, pid):
    return {"t": t, "e": "front", "pid": pid}


START = [win(0, w1=FULL, w2=CORNER, w3=CORNER), front(0, 11)]


def judge(*events, keys=((1.03, 2),), scene=SCENE):
    apps = [{"t": t, "e": "key", "w": w} for t, w in keys]
    return analyse.switch(START + list(events), apps, scene, 1.0, 3.0, "2")


class SwitchTests(unittest.TestCase):
    def test_who_has_the_keyboard(self):
        said = lambda *lines: [{"t": t, "e": e, "w": w} for t, e, w in lines]
        slow = said((1, "key", 7), (2, "key", 9), (2, "unkey", 9))
        self.assertEqual(analyse.keyboard(slow, 3), 7)  # The slow app got it late and gave it back at once
        self.assertEqual(analyse.keyboard(slow[:2], 3), 9)
        self.assertEqual(analyse.keyboard(slow + said((2.5, "key", 9)), 3), 9)
        self.assertEqual(analyse.keyboard(said((1, "key", 7), (2, "unkey", 7)), 3), 7)
        self.assertIsNone(analyse.keyboard([], 3))

    def test_the_sliver_of_a_small_window_is_out_of_sight(self):
        parked = lambda x, y, w, h: analyse.parked((x, y, w, h), (0, 0, 1000, 800))
        self.assertTrue(parked(982, 722, 226, 503))  # iPhone Mirroring: macOS keeps 18 x 78 points
        self.assertTrue(parked(999, 799, 900, 700))
        self.assertFalse(parked(982, 722, 900, 503))  # Nothing excuses a big window
        self.assertFalse(parked(970, 722, 226, 503) or parked(982, 600, 226, 503) or parked(300, 300, 226, 503))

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
        r = analyse.switch([win(0, w1=CORNER, w2=LEFT, w3=RIGHT), front(0, 12)], [{"t": 0, "e": "key", "w": 2}], SCENE, 1.0, 3.0, "2")
        self.assertEqual((r["spread"], r["slides"], r["front"], r["ok"]), (None, 0, 0, True))

    def test_gap_between_windows_is_not_bare(self):
        """Leaving two windows for one: the middle of the one lies in the gap between the two."""
        scene = SCENE | {"workspaces": {"2": {"windows": {1: list(FULL)}, "tiled": [1], "focus": 1}}}
        r = analyse.switch([win(0, w1=CORNER, w2=LEFT, w3=RIGHT), front(0, 12), win(1.03, w1=FULL), win(1.04, w2=CORNER, w3=CORNER), front(1.02, 11)],
                           [], scene, 1.0, 3.0, "2")
        self.assertEqual((r["bare"], r["partly_bare"]), (0, 0))

    def test_burst_is_one_piece(self):
        """Bare between the first key and the last counts, too."""
        events = START + [win(1.1, w1=CORNER), win(1.15, w1=FULL), win(1.22, w2=LEFT, w3=RIGHT, w1=CORNER), front(1.2, 12)]
        self.assertEqual(analyse.switch(events, [], SCENE, 1.2, 3.0, "2", start=1.0)["bare"], 50)
        self.assertEqual(analyse.switch(events, [], SCENE, 1.2, 3.0, "2")["bare"], 0)

    def test_pictures(self):
        blue, red, green, black = [30, 60, 200], [208, 33, 30], [20, 160, 60], [0, 0, 0]
        look = lambda t, *c: {"t": t, "e": "seen", "c": list(c)}
        # The middle point shows the desktop in the end (a gap), so black there is no fault.
        seen = [look(0.5, blue, blue, blue), look(1.1, black, black, green), look(1.15, red, black, green)]
        r = analyse.pictures(seen, 1.0, 1.0, 3.0, SCENE["colors"])
        self.assertEqual(r, {"seen_bare": 50, "seen_first": 100, "seen_last": 150})
        self.assertIsNone(analyse.pictures([], 1.0, 1.0, 3.0, SCENE["colors"])["seen_bare"])

    def test_keys_must_reach_the_window(self):
        clean = [win(1.02, w2=LEFT, w3=RIGHT, w1=CORNER), front(1.02, 12)]
        self.assertTrue(judge(*clean)["ok"])
        self.assertFalse(judge(*clean, keys=())["ok"])
        self.assertFalse(judge(*clean, keys=[(1.03, 2), (1.2, 1)])["ok"])
        self.assertFalse(judge(*clean, {"t": 1.5, "e": "top", "w": 3})["ok"])

    def test_late_look_is_not_measured(self):
        r = judge(win(1.02, w2=LEFT, w3=RIGHT, w1=CORNER), front(1.02, 12), {"t": 1.02, "e": "blind", "ms": 40})
        self.assertEqual((r["measured"], analyse.summary([r])["n"], analyse.summary([r])["not_measured"]), (False, 0, 1))

    def test_window_showing_five_points_is_left_over(self):
        self.assertEqual(judge(win(1.02, w2=LEFT, w3=RIGHT, w1=(995, 40, 980, 700)), front(1.02, 12))["left_over"], 1)

    def test_late_app_pulls_back(self):
        r = judge(win(1.02, w2=LEFT, w3=RIGHT), win(1.03, w1=CORNER), front(1.02, 12), front(1.1, 11))
        self.assertEqual((r["front_wrong_after"], r["ok"], r["front_log"]), (True, False, [[20, "kind"], [100, "home"]]))
        self.assertEqual(analyse.summary([r | {"model": "1"}])["pulled_back"], 1)

    def test_slots(self):
        self.assertEqual(slots([0, 30, 1000, 720], 2), [(10, 40, 485, 700), (505, 40, 485, 700)])

    def test_summary(self):
        s = analyse.summary([judge(win(1.02, w2=LEFT, w3=RIGHT), win(1.03, w1=CORNER), front(1.02, 12))] * 3)
        self.assertEqual((s["n"], s["bare_n"], s["failed"], s["keys_median"]), (3, 0, 0, 30))


if __name__ == "__main__":
    unittest.main()
