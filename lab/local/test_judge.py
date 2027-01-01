"""Tests for judge.py and the flow of gate.py on a simulated Mac: no window, no key, no program is started."""
import io, contextlib, json, pathlib, sys, tempfile, threading, unittest, unittest.mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gate, judge

SCREEN, AREA = [0, 0, 1000, 800], [0, 30, 1000, 770]
A, B = 1, 2
SCENE = {"displays": [{"screen": SCREEN, "area": AREA, "points": [(500, 400)], "hz": 60}], "colors": [[200, 0, 0], [0, 0, 200]], "eyes": False,
         "windows": {A: {"pid": 11, "role": "a", "silent": False}, B: {"pid": 12, "role": "b", "silent": False}},
         "workspaces": {"1": {"windows": {A: [0, 30, 1000, 770]}, "tiled": [], "focus": A, "display": 0},
                        "2": {"windows": {B: [0, 30, 1000, 770]}, "tiled": [], "focus": B, "display": 0}}}
# With pictures: the first app is red, the second blue
SEEN = {**SCENE, "eyes": True, "windows": {A: {**SCENE["windows"][A], "color": [200, 0, 0]}, B: {**SCENE["windows"][B], "color": [0, 0, 200]}}}
# Four points and a wallpaper that was seen in the pictures
WALL = [[30, 90, 60], [31, 91, 61], [32, 92, 62], [33, 93, 63]]
FOUR = {**SEEN, "displays": [{**SCENE["displays"][0], "points": [(200, 200), (700, 200), (200, 600), (700, 600)]}], "blank": {"0": WALL}, "wallpaper": ["0"]}
# A second display to the right, with window 3 on workspace 3 in view and window 4 on workspace 4 hidden
FAR, FAR_OUT = [1000, 30, 800, 570], [1799, 599, 800, 570]
TWO = {**SCENE, "displays": [*SCENE["displays"], {"screen": [1000, 0, 800, 600], "area": [1000, 30, 800, 570], "points": [(1400, 300)], "hz": 120}],
       "windows": {**SCENE["windows"], 3: {"pid": 13, "role": "c", "silent": False}, 4: {"pid": 14, "role": "d", "silent": False}},
       "workspaces": {**SCENE["workspaces"], "3": {"windows": {3: FAR}, "tiled": [], "focus": 3, "display": 1}, "4": {"windows": {4: FAR_OUT[:0] + FAR}, "tiled": [], "focus": 4, "display": 1}}}
IN, OUT = [0, 30, 1000, 770], [999, 799, 1000, 770]
win = lambda t, w, r: {"t": t, "e": "win", "w": {str(w): [10 + w, *r, 1]}, "gone": []}
BOTH = [win(1, 3, FAR), win(1, 4, FAR_OUT)]


def recording(steps, focus=0.03):
    """A switch from 1 to 2 at second 10. `steps`: (seconds after it, window, place)"""
    start = [win(1, A, IN), win(1, B, OUT), {"t": 1, "e": "front", "pid": 11}, {"t": 1, "e": "top", "w": A}, {"t": 1, "e": "seen", "d": 0, "c": [[200, 0, 0]]}]
    return sorted(start + [win(10 + t, w, r) for t, w, r in steps] + ([{"t": 10 + focus, "e": "front", "pid": 12}, {"t": 10 + focus, "e": "top", "w": B}] if focus else []),
                  key=lambda e: e["t"])


def judged(events, scene=SCENE, **more):
    w = {"go": 10, "start": 10, "end": 12, "to": "2", "path": ["2"], "kind": "switch", "before": {"0": "1", "1": "3"}, "after": {"0": "2", "1": "3"}, **more}
    keys = [{"t": 10.05, "e": "key", "w": B}]
    return judge.switch(sorted(events, key=lambda e: e["t"]), keys, scene, w)


GOOD = [(0.02, B, IN), (0.06, A, OUT)]


class Judging(unittest.TestCase):
    def test_a_good_switch_passes(self):
        r = judged(recording(GOOD))
        self.assertTrue(r["ok"])
        self.assertEqual((r["partly_bare"], r["slides"], r["first"], r["old_after"], r["window_front"]), (0, 0, (12, 20), (32, 48), (18, 30)))

    def test_bare_desktop_is_seen(self):
        self.assertEqual(judged(recording([(0.02, A, OUT), (0.06, B, IN)]))["partly_bare"], 40)

    def test_a_pause_gives_bounds(self):
        look = lambda t, w, r, p: {**win(10 + t, w, r), "p": 10 + p}
        rest = recording([])
        # The old one was seen leaving at 20 ms, the new one at 54 ms after a pause of 34
        r = judged(rest + [look(0.02, A, OUT, 0.017), look(0.054, B, IN, 0.02)])
        self.assertEqual((r["bare_span"], r["first"], r["measured"]), ((0, 37), (20, 54), True))
        # Longer than the pause: bare for sure
        r = judged(rest + [look(0.02, A, OUT, 0.017), look(0.1, B, IN, 0.066)])
        self.assertEqual(r["bare_span"], (46, 83))
        # Both in one pause
        r = judged(rest + [{**look(0.054, A, OUT, 0.02), "w": {"1": [11, *OUT, 1], "2": [12, *IN, 1]}}])
        self.assertEqual((r["bare_span"], r["measured"]), ((0, 34), True))
        # The whole switch in one pause
        r = judged(rest + [{**look(0.054, A, OUT, -0.01), "w": {"1": [11, *OUT, 1], "2": [12, *IN, 1]}}])
        self.assertFalse(r["measured"])
        # The new one came first and the old one left later: never bare, however long the pause
        self.assertEqual(judged(rest + [look(0.02, B, IN, 0.017), look(0.09, A, OUT, 0.02)])["bare_span"], (0, 0))

    def test_only_what_is_sure_fails(self):
        verdict = lambda *values: judge.times("x", list(values), 60, 100, 1)[3]
        self.assertEqual([verdict((61, 80)), verdict((50, 80)), verdict((50, 59))], ["FAIL", "not measured", "pass"])
        self.assertEqual([judge.count("x", "0", b, 9, 1, maybe=m)[1:4:2] for b, m in ((1, 2), (0, 2), (0, 0))], [["1 to 3 of 9", "FAIL"], ["0 to 2 of 9", "not measured"], ["0 of 9", "pass"]])

    def test_the_short_table_keeps_what_failed(self):
        now = [["a, g", "0 of 9", "0", "pass", "g"], ["b, g", "1 of 9", "0", "FAIL", "g"], ["c, g", "–", "0", "not measured", "g"]]
        text = judge.table("new", now, "old", [["a, g", "3 of 9", "0", "FAIL", "g"]])
        self.assertIn("| b, g | 1 of 9 | 0 | **FAIL** |", text)
        self.assertIn("| c, g | – | 0 | not measured |", text)
        self.assertIn("| g: 1 more | a 0 of 9 | | pass | failed there: a | |", text)

    def test_a_slide_is_seen(self):
        self.assertEqual(judged(recording([(0.02 + i / 100, B, [900 - 100 * i, 30, 1000, 770]) for i in range(10)] + [(0.2, A, OUT)]))["slides"], 1)

    def test_what_happens_under_a_cover_does_not_count(self):
        bad = recording([(0.02, A, OUT), (0.06, B, [300, 30, 1000, 770]), (0.07, B, [100, 30, 1000, 770]), (0.08, B, IN)])
        self.assertGreater(judged(bad)["partly_bare"], 0)
        cover = [{"t": 10.01, "e": "cover", "d": 0, "on": True}, {"t": 10.3, "e": "cover", "d": 0, "on": False}, {"t": 10.1, "e": "seen", "d": 0, "c": [[90, 90, 90]]}]
        r = judged(bad + cover, SEEN)
        self.assertEqual((r["bare_sure"], r["slides"], r["first"]), (None, 0, (52, 60)))
        self.assertEqual(judged(bad + cover)["bare_span"], (0, 0))  # Without pictures the list alone says so
        self.assertEqual(r["cover"], {"longest": 290, "count": 1, "by_colour": False, "blur": False, "in_time": True, "after": 0, "drawn": True})

    def blurred(self, steps, colours, on=10.01, off=10.3, **more):
        """A switch under the soft style's blur. `colours`: what the four points show while it is up."""
        cover = {"e": "cover", "d": 0, "w": 90}
        events = [e for e in recording(steps) if e["e"] != "seen"]
        events += [{"t": 5, "e": "seen", "d": 0, "c": more.pop("first", WALL)}, {"t": 10.02, "e": "seen", "d": 0, "c": colours}, {"t": 10.32, "e": "seen", "d": 0, "c": more.pop("last", WALL)},
                   {"t": on, "p": on - 0.008, **cover, "on": True, "name": judge.BLUR, "layer": 2}, {"t": off, "p": off - 0.008, **cover, "on": False}]
        return judged(events, more.pop("scene", FOUR), **more)

    def test_the_owners_windows_are_judged_by_the_list(self):
        names = lambda r: {x[0]: x for x in judge.switch_rows([{**r, "names": {}}], "g", 1)}
        # Their windows are not in the pictures, so the wallpaper is all that shows
        r = self.blurred(GOOD, WALL, group="owner")
        self.assertEqual((r["bare_sure"], r["bare_maybe"], r["old_after"]), (0, False, judged(recording(GOOD))["old_after"]))
        self.assertEqual({k for k in names(r) if k.startswith("12")}, {"12 Longest cover, g"})
        # A real gap in the list is bare, also beneath the blur, and a short one is only possible
        gap = [(0.02, A, OUT), (0.1, B, IN)]
        self.assertGreater(self.blurred(gap, WALL, group="owner")["bare_sure"], 50)
        r = self.blurred([(0.02, A, OUT), (0.034, B, IN)], WALL, group="owner")
        self.assertEqual((r["bare_sure"], r["bare_maybe"]), (0, True))
        # The same without any cover
        wall = {"t": 5, "e": "seen", "d": 0, "c": WALL}
        for scene in (FOUR, {**FOUR, "wallpaper": []}):  # Nor does it need the wallpaper
            for steps, bare in ((GOOD, False), (gap, True)):
                r = judged([e for e in recording(steps) if e["e"] != "seen"] + [wall], scene, group="owner")
                self.assertEqual((r["cover"], r["bare_sure"] > 50), (None, bare))

    def test_a_blur_hides_nothing(self):
        red, blue, mixed = [[200, 0, 0]] * 4, [[0, 0, 200]] * 4, [[120, 60, 90]] * 4
        r = self.blurred(GOOD, mixed, first=red, last=blue, group="own")
        self.assertEqual((r["old_after"], r["bare_sure"], r["cover"]["drawn"], r["cover"]["in_time"]), (judged(recording(GOOD))["old_after"], 0, True, True))
        r = self.blurred(GOOD, WALL, first=red, last=blue, group="own")
        self.assertEqual((r["bare_sure"] > 0, r["cover"]["drawn"]), (True, False))
        # From one of the owner's windows nothing can be said about what is drawn
        owners = {**FOUR, "windows": {**FOUR["windows"], A: {**FOUR["windows"][A], "color": None}}}
        self.assertIsNone(self.blurred(GOOD, WALL, last=blue, scene=owners, group="own")["cover"]["drawn"])

    def test_a_cover_is_late_only_if_the_look_before_says_so(self):
        for on, in_time in ((10.026, True), (10.05, False)):  # The first window moves at 10.02, a look takes 8 ms
            self.assertEqual(self.blurred(GOOD, WALL, on=on)["cover"]["in_time"], in_time)

    def test_a_cover_that_comes_late_or_draws_nothing_fails(self):
        cover = [{"t": 10.05, "e": "cover", "d": 0, "on": True}, {"t": 10.3, "e": "cover", "d": 0, "on": False}, {"t": 10.1, "e": "seen", "d": 0, "c": [[0, 0, 0]]}]
        r = judged(recording([(0.02, A, OUT), (0.1, B, IN)]) + cover, SEEN)
        self.assertEqual((r["cover"]["in_time"], r["cover"]["drawn"]), (False, False))
        self.assertGreater(r["partly_bare"], 0)  # Between the first write and the cover

    def test_each_display_keeps_its_own_cover(self):
        # Both went up and down long before: neither may look as if it was still there
        old = [{"t": 2 + d / 10 + (0 if up else 1), "e": "cover", "d": d, "w": 90 + d, "on": up, "name": "WorkspaceMenu Blur", "layer": 2} for d in (0, 1) for up in (True, False)]
        events = judge.compact(sorted(recording(GOOD) + BOTH + old, key=lambda e: e["t"]), 9.5)
        self.assertEqual([judge.covers(judge.on(events, d), 12) for d in (0, 1)], [[], []])
        r = judged(recording(GOOD) + BOTH + old, TWO)
        self.assertEqual((r["cover"], r["other"]), (None, []))
        # The same for colours: one display's picture does not replace the other's
        seen = [{"t": 2 + d, "e": "seen", "d": d, "c": [[d, d, d]]} for d in (0, 1)]
        self.assertEqual([e["d"] for e in judge.compact(seen, 9.5) if e["e"] == "seen"], [0, 1])

    def test_a_window_left_on_the_screen_is_named(self):
        blur = {"t": 1, "e": "cover", "d": 0, "w": 90, "on": True, "name": "WorkspaceMenu Blur", "layer": 2}
        rest = {**blur, "w": 91, "name": judge.AT_REST}
        found = judge.covers([blur, rest], 90)
        self.assertEqual(found, [(1, 90, "'WorkspaceMenu Blur' (layer 2)")])
        out = judge.rows({"covers": [found], "displays": [{}], "switches": [], "parts": []})
        self.assertEqual(out[0][0::3][:2], ["12 A window stays over display 1: 'WorkspaceMenu Blur' (layer 2)", "FAIL"])
        # And it is not taken for the cover of every switch
        bare = recording([(0.02, A, OUT), (0.06, B, IN)]) + [{"t": 10.025, "e": "seen", "d": 0, "c": [[0, 0, 0]]}, {"t": 10.065, "e": "seen", "d": 0, "c": [[0, 0, 200]]}]
        r = judged(bare + [blur, rest], {**SEEN, "covers": [found]})
        self.assertIsNone(r["cover"])
        self.assertGreater(r["bare_span"][0], 0)

    def test_colours_decide_about_a_bare_desktop(self):
        gap = recording([(0.02, A, OUT), (0.1, B, IN)])
        gap = [e for e in gap if e["e"] != "seen"]
        picture = lambda t, c: {"t": 10 + t, "e": "seen", "d": 0, "c": c}
        old, new, end = picture(-5, [[200, 0, 0]] * 4), [0, 0, 200], picture(0.105, [[0, 0, 200]] * 4)
        see = lambda during, scene=FOUR, group="own": judged(gap + [old, picture(0.022, during), end], scene, group=group)
        for group in ("own", "owner"):
            r = see([[120, 120, 120]] * 4, group=group)  # The slide was drawn there all the time
            self.assertEqual((r["bare_sure"], r["bare_maybe"]), (0, False), group)
            self.assertGreater(see(WALL, group=group)["bare_sure"], 50, group)
            # A slide that fades to black, a colour that is only near, and a single point are no wallpaper
            for during in ([[1, 1, 1]] * 4, [[c + 6 for c in p] for p in WALL], [WALL[0], new, new, new], [WALL[0], new, new, WALL[3]]):
                self.assertEqual(see(during, group=group)["bare_sure"], 0, (group, during))
            self.assertGreater(see([WALL[0], WALL[1], new, new], group=group)["bare_sure"], 0, group)
        # The wallpaper of the picture before, and the slide in the next one: nobody saw the gap between
        short = [e for e in recording([(0.02, A, OUT), (0.045, B, IN)]) if e["e"] != "seen"]
        r = judged(short + [picture(-5, WALL), picture(0.032, [[120, 120, 120]] * 4), end], FOUR, group="owner")
        self.assertEqual((r["bare_sure"], r["bare_span"][0] > 16), (0, True))
        # Without a real wallpaper nothing stands in for it
        for scene in ({**FOUR, "wallpaper": []}, {**FOUR, "wallpaper": False}, {**FOUR, "blank": {}}, {**FOUR, "blank": {"0": [[0, 0, 0]] * 4}}):
            r = see([[0, 0, 0]] * 4, scene)
            self.assertEqual((r["bare_sure"], r["bare_maybe"]), (None, True))
        out = {x[0]: x for x in judge.switch_rows([{**r, "names": {}}], "g", 1)}
        self.assertEqual((out["1 Bare desktop, g"][3], out["1 Bare desktop possible by the window list, g"][3]), ("not measured", "info"))

    def test_a_blur_in_place_of_a_slide_is_counted_apart(self):
        r = self.blurred(GOOD, WALL)
        late = {**r, "names": {}, "cover": {**r["cover"], "in_time": False}}
        rows = lambda slide: {x[0]: x for x in judge.switch_rows([late], "g", 1, slide=slide) if x[0].startswith(("12 Soft", "12 Cover missing"))}
        self.assertEqual(rows(False), {})  # With the soft style a late blur is meant so
        self.assertEqual({k: v[1::2][:2] for k, v in rows(True).items()}, {"12 Soft blur instead of the slide, g": ["1 of 1", "info"]})

    def test_a_soft_blur_may_come_after_the_keys_but_not_stay_away(self):
        late = {**self.blurred(GOOD, WALL, on=10.05), "names": {}}
        self.assertEqual((late["cover"]["in_time"], late["cover"]["after"]), (False, 30))
        rows = lambda *some: {x[0]: x for x in judge.switch_rows(list(some), "g", 1) if x[0].startswith("12 Blur")}
        self.assertEqual({k: v[1::2][:2] for k, v in rows(late).items()},
                         {"12 Blur missing, g": ["0 of 1", "pass"], "12 Blur up after the first window moved, g": ["median 30 ms, longest 30 ms", "info"]})
        self.assertEqual(rows(late, {**late, "cover": None})["12 Blur missing, g"][3], "FAIL")

    def test_with_a_slide_the_places_are_timed_beneath_it(self):
        slide = [{"t": 10 + t, "e": "seen", "d": 0, "c": [c]} for t, c in ((0.01, [120, 120, 120]), (0.3, [0, 0, 200]))]
        r = judged(recording(GOOD) + slide, SEEN)
        self.assertTrue(r["cover"]["by_colour"])
        self.assertEqual(r["old_after"], judged(recording(GOOD))["old_after"])

    def test_faults_of_a_scrolling_workspace(self):
        display, names = {"screen": SCREEN, "area": AREA}, {1: "a", 2: "b", 3: "c"}
        corner = [999, 799, 490, 770]
        good = {1: [0, 30, 495, 770], 2: [505, 30, 495, 770], 3: corner}
        see = lambda rects, top=1, others=(): judge.strip_faults({**good, **rects}, top, names, display, others, (10, 10))
        self.assertEqual(see({}), [])
        self.assertEqual(see({2: [505, 30, 495, 380], 3: [505, 420, 495, 380]}), [])
        for text, args in (("a has the focus and is not fully in view", ({1: [-100, 30, 595, 770]},)), ("c has the focus and is in a corner", ({}, 3)), ("overlap by 5", ({2: [490, 30, 510, 770]},)),
                           ("a gap of 15", ({2: [510, 30, 490, 770]},)), ("shows only 20 pt", ({1: [0, 30, 480, 770], 2: [490, 30, 480, 770], 3: [980, 30, 480, 770]},)),
                           ("where another display is", ({2: [505, 30, 700, 770]}, 1, [[1000, 0, 800, 600]])), ("b is gone", None), ("windows of a stack overlap", ({2: [505, 30, 495, 400], 3: [505, 420, 495, 380]},))):
            found = judge.strip_faults({1: good[1], 3: corner}, 1, names, display, (), (10, 10)) if args is None else see(*args)
            self.assertIn(text, "; ".join(found))
        # A display below does not count, and over a free edge a column may hang
        self.assertEqual(see({2: [505, 30, 700, 770]}, 1, [[190, 800, 1000, 700]]), [])

    def test_a_slide_that_only_the_colours_show(self):
        slide = [{"t": 10 + t, "e": "seen", "d": 0, "c": [c]} for t, c in ((0.02, [120, 120, 120]), (0.2, [0, 0, 200]))]
        r = judged(recording(GOOD) + slide, SEEN)
        self.assertEqual((r["cover"]["longest"], r["cover"]["by_colour"]), (180, True))
        # When it came is not known to the millisecond, so nothing is judged by it
        self.assertFalse([x for x in judge.switch_rows([{**r, "names": {}}], "g", 1) if x[0].startswith("12") and x[3] != "info"])

    def test_a_workspace_pulled_back_is_wrong(self):
        back = recording(GOOD + [(0.5, A, IN), (0.52, B, OUT)])
        self.assertFalse(judged(back)["ok"])
        self.assertFalse(judged(recording(GOOD), model="1")["ok"])

    def test_the_wrong_window_in_front(self):
        self.assertFalse(judged(recording(GOOD, focus=0))["ok"])

    def test_the_other_display_stays_as_it_is(self):
        r = judged(recording(GOOD) + BOTH, TWO)
        self.assertTrue(r["ok"])
        self.assertEqual((r["other"], r["partly_bare"]), ([], 0))

    def test_changes_on_the_other_display_are_seen(self):
        for more, text in (([win(10.1, 3, [1010, 30, 800, 570]), win(10.2, 3, FAR)], "c moved"), ([win(10.1, 4, [1700, 30, 800, 570]), win(10.2, 4, FAR_OUT)], "d showed up"),
                           ([win(10.01, B, [900, 30, 1000, 770]), win(10.015, B, OUT)], "b showed up"), ([win(10.1, 3, FAR_OUT), win(10.15, 3, FAR)], "bare for 50"),
                           ([{"t": 10.1, "e": "cover", "d": 1, "on": True}, {"t": 10.2, "e": "cover", "d": 1, "on": False}], "a cover came up")):
            r = judged(recording(GOOD) + BOTH + more, TWO)
            self.assertIn(text, "; ".join(r["other"]))
            self.assertTrue(r["ok"], text)  # It ended right

    def test_a_window_wider_than_its_display_may_reach_into_the_next(self):
        wide, places = [0, 30, 1100, 770], TWO["workspaces"]
        scene = {**TWO, "workspaces": {**places, "2": {**places["2"], "windows": {B: wide}}}}
        r = judged(recording([(0.02, B, wide), (0.06, A, OUT)]) + BOTH, scene)
        self.assertEqual((r["ok"], r["other"]), (True, []))
        # The same when the switch is on the display it reaches into
        there = [win(1, B, wide), win(1, A, OUT), {"t": 1, "e": "front", "pid": 13}, {"t": 1, "e": "top", "w": 3}, *BOTH]
        come = [win(10.02, 4, FAR), win(10.03, 3, FAR_OUT), {"t": 10.03, "e": "front", "pid": 14}, {"t": 10.03, "e": "top", "w": 4}]
        to = {"to": "4", "path": ["4"], "before": {"0": "2", "1": "3"}, "after": {"0": "2", "1": "4"}}
        self.assertEqual(judged(there + come, scene, **to)["left_over"], 0)
        self.assertEqual(judged(there + come + [win(10.04, B, [300, 30, 1100, 770])], scene, **to)["left_over"], 1)
        self.assertEqual(judged(there + come[:1] + come[2:], scene, **to)["left_over"], 1)  # The old one of this display
        # Anywhere else it is one, at the end and on the way
        for steps in ([(0.02, B, [300, 30, 1100, 770]), (0.06, A, OUT)], [(0.02, B, [300, 30, 1100, 770]), (0.05, B, wide), (0.06, A, OUT)]):
            self.assertIn("b showed up on display 2", judged(recording(steps) + BOTH, scene)["other"])

    def test_a_burst_over_two_displays(self):
        path = {"path": ["4", "2"], "after": {"0": "2", "1": "4"}}
        right = [win(10.01, 4, FAR), win(10.02, 3, FAR_OUT)]
        self.assertTrue(judged(recording(GOOD) + BOTH + right, TWO, **path)["ok"])
        self.assertFalse(judged(recording(GOOD) + BOTH, TWO, **path)["ok"])  # The other display never followed
        # Nor is the next burst blamed for that
        self.assertEqual(judged(recording(GOOD) + BOTH, TWO, before={"0": "1", "1": "4"}, after={"0": "2", "1": "4"})["other_end"], [])

    def test_only_the_focus_moves(self):
        events = [win(1, A, OUT), win(1, B, IN), *BOTH, {"t": 1, "e": "front", "pid": 13}, {"t": 1, "e": "top", "w": 3}, {"t": 10.03, "e": "front", "pid": 12}, {"t": 10.03, "e": "top", "w": B}]
        same = {"kind": "focus", "before": {"0": "2", "1": "3"}}
        r = judged(events, TWO, **same)
        self.assertEqual((r["ok"], r["moved"], r["window_front"]), (True, False, (18, 30)))
        self.assertTrue(judged(events + [win(10.1, 3, [1001, 30, 800, 570])], TWO, **same)["moved"])

    def test_a_broken_stream_is_not_a_clean_switch(self):
        eye = lambda t, ok: {"t": t, "e": "eyes", "d": 0, "ok": ok}
        see = lambda *states: judge.watching([eye(*s) for s in states], 0, 10, 12)
        self.assertEqual([see(), see((5, False)), see((5, False), (6, True)), see((6, True), (11, False)), see((11, True))], [False, False, True, False, False])

    def test_a_tiny_window_of_a_helper_may_have_the_keyboard(self):
        places = {**SCENE["workspaces"], "2": {**SCENE["workspaces"]["2"], "front": 99}}
        scene = {**SCENE, "workspaces": places, "windows": {**SCENE["windows"], B: {**SCENE["windows"][B], "silent": True}}}
        events = [{**e, "pid": 99} if e["e"] == "front" and e["t"] > 10 else e for e in recording(GOOD)]
        self.assertTrue(judged(events, scene)["ok"])
        self.assertFalse(judged(events)["ok"])

    def test_nothing_measured_is_never_a_pass(self):
        self.assertEqual(judge.count("x", "0", 0, 0, 1)[3], "not measured")
        self.assertEqual(judge.times("x", [None], 1, 1, 1)[3], "not measured")
        self.assertEqual(judge.count("x", "0", 0, 5, 50)[3], "too few")
        self.assertEqual(judge.count("x", "0", 1, 5, 50)[3], "FAIL")


class FakeTool(gate.Tool):
    """The simulated Mac's recorder. Every command takes effect at once."""

    def __init__(self, mac):
        self.events, self.rects, self.on, self.owners, self.changed, self.stopped = [], {}, {}, {}, 0, None
        self.armed, self.count, self.mac, self.pid, self.front, self.top, self.over = True, 0, mac, 0, None, None, {}
        self.seen, self.blurs = list(mac.shown), 0
        if mac.style == "slide":
            for d in range(len(mac.displays)):
                self.take({"t": self.t(), "e": "cover", "d": d, "w": 7000 + d, "on": True, "name": "WorkspaceMenu Motion", "layer": 2})
        self.process = self.second = self
        self.stdin = self
        self.show()

    t = staticmethod(gate.clock)
    write = lambda self, text: self.mac.log.append(text)
    flush = lambda self: None
    wait = lambda self, seconds=0: 0
    kill = lambda self: None
    both = lambda self, line: None
    sleep = lambda self, seconds: gate.Tool.sleep(self, seconds * 0.01)
    quiet = lambda self, start, least, still, most=4, arrived=lambda: True: gate.Tool.quiet(self, start, least * 0.01, still * 0.01, 0.3, arrived)

    def show(self):
        m, moved, now = self.mac, {}, self.t()
        beside = {}
        strip = m.strip_places()
        for w, v in m.windows.items():
            ws, pid, app = v
            x, y, width, height = m.displays[m.display(ws)]["screen"]
            if m.shown[m.display(ws)] != ws and not m.paused and not m.left:
                r = [x + 1 - width if m.display(ws) == 0 else x + width - 1, y + height - 1, width, height]
            else:
                n = max(1, sum(o[0] == ws and other not in m.free for other, o in m.windows.items()))  # A free one takes no room
                i = beside[ws] = beside.get(ws, -1) + (w not in m.free)
                r = [x + i * width // n, y, width // n, height]
            if w in m.free:
                r = m.free[w] if r[1] == y else r
            if m.shown[m.display(ws)] == ws and w in strip:
                r = strip[w] or [x + 1 - width, y + height - 1, 400, height]
            if self.rects.get(w) != r:
                moved[str(w)] = [pid, *r, 1]
                self.rects[w], self.on[w] = r, 1
        gone = [w for w in self.rects if w not in m.windows and w not in m.kept]
        for w in gone:
            del self.rects[w]
        self.events.append({"t": now, "e": "win", "w": moved, "gone": gone})
        for sheet, w in m.sheets.items():
            x, y, *_ = self.rects[w]
            self.rects[sheet] = [x + 50, y + 40, 260, 160 + m.stretch * m.switched]
        here = [w for w, v in m.windows.items() if v[0] == m.at and w not in m.asleep]
        top = m.focus.get(m.at) if m.focus.get(m.at) in here else next(iter(here), None)
        if m.style in ("soft", "stuck") and self.seen != m.shown:
            for d in [d for d in range(len(m.shown)) if self.seen[d] != m.shown[d]]:
                self.blur(d)
        if m.hung and self.seen != m.shown:  # A slide's cover came too late a moment ago, so the blur stands in for it
            m.hung -= 1
            self.blur(0)
        self.seen = list(m.shown)
        m.order = [w for w in m.order if w in m.windows] + [w for w in m.windows if w not in m.order]
        if top:
            m.order.sort(key=lambda w: w != top)
        if top and top != self.top:
            m.last = self.top if self.top in m.windows else m.last  # What Command and Tab choose
            self.take({"t": now, "e": "front", "pid": m.windows[top][1]})
            self.take({"t": now, "e": "top", "w": top})
            m.said.append({"t": now, "e": "key", "w": top, "v": ""})
        if not here:
            self.top = self.front = None
        self.changed = now

    def blur(self, d):
        """The soft style: a window over the display that goes away by itself, long after the new windows are there."""
        self.blurs += 1
        cover = {"e": "cover", "d": d, "w": 8000 + self.blurs}
        self.take({"t": self.t(), **cover, "on": True, "name": "WorkspaceMenu Blur", "layer": 2})
        if self.mac.style != "stuck":
            timer = threading.Timer(0.03, lambda: self.take({"t": self.t(), **cover, "on": False}))
            timer.daemon = True
            timer.start()

    def tell(self, line):
        self.check()
        m = self.mac
        m.log.append(line)
        p = line.split("\t" if "\t" in line else " ")
        tag = {"key": p[-1], "run": p[1] if len(p) > 1 else "", "probe": p[1] if len(p) > 1 else "", "click": p[-1], "tap": p[-1], "chord": p[3] if p[0] == "chord" else ""}.get(p[0])
        if tag:
            self.events.append({"t": self.t(), "e": "go", "tag": tag})
        if m.paint and p[0] in ("eyes", "own"):
            for d in range(len(m.displays)):
                if p[0] == "eyes":
                    self.events.append({"t": self.t(), "e": "eyes", "d": d, "ok": True, "wallpaper": True})
                self.events.append({"t": self.t(), "e": "filter", "d": d, "ok": True, "own": [v[1] for v in m.windows.values()]})
        if p[0] == "stack":
            self.events.append({"t": self.t(), "e": "stack", "tag": p[1], "w": [w for w in m.order if w in m.windows]})
        if p[0] == "say" and p[2].startswith("place:"):
            m.free[next(w for w, v in m.windows.items() if v[2] == p[1])] = [int(x) for x in p[2][6:].split(",")]
        if p[0] == "chord":
            m.scroll_key(int(p[1]), p[2])
        if p[0] == "hold":
            m.held = p[1] == "on"
        if p[0] == "key":
            m.keys.append(m.held)
        if p[0] == "tap" and m.overlay:
            m.open = not m.open
            self.events.append({"t": self.t(), "e": "above", "w": [999] if m.open else []})
            if m.overlay == "bad":
                m.go("6")
        if p[0] == "probe" and self.top:
            m.said.append({"t": self.t(), "e": "typed", "w": self.top, "v": "probe"})
        if p[0] == "click":
            m.focus[m.at] = next(w for w, r in self.rects.items() if m.windows[w][0] == m.at and analyse_covers(r, (float(p[1]), float(p[2]))))
        if p[0] == "menu":
            m.menus += 1
            if m.no_menu:
                self.events.append({"t": self.t(), "e": "unsent", "tag": p[1], "why": "Hide was not found in its menu"})
            else:
                p = ["command", "4", p[1], "100"]
        if p[0] == "command":
            self.events.append({"t": self.t(), "e": "go", "tag": p[2]})
            m.helds.append(int(p[3]))
            for code in p[1].split(","):
                w, app = self.top, m.windows[self.top][2] if self.top in m.windows else ""
                if code == "4" and m.strays:
                    m.shown[0], m.strays = m.strays, None
                if code == "4" and m.unhides:
                    if m.unhides == "swapped":  # Back, but behind the other window
                        m.windows[w] = m.windows.pop(w)
                elif code in ("4", "46"):
                    m.asleep.add(w)
                    if code == "46":
                        m.said.append({"t": self.t(), "e": "mini", "w": w, "v": "on", "app": app})
                elif code == "12":
                    m.windows = {o: v for o, v in m.windows.items() if v[2] != app}
                    self.on[w] = 0
                elif code == "13" and not m.clings:
                    del m.windows[w]
                    m.kept.add(w)
                    self.on[w] = 0
                if code in ("13", "46") and m.throws:
                    other = next((o for o, v in m.windows.items() if v[2] == app and v[0] != m.at), None)
                    if other:
                        m.go(m.windows[other][0])
                        m.focus[m.at] = other
                if code == "48":
                    m.asleep.discard(m.last)
                    m.go(m.windows[m.last][0])
                    m.focus[m.at] = m.last
                self.show()
                if code == "48" and m.takes_back and "13" in p[1]:  # The chosen app was in front for a moment
                    self.take({"t": self.t(), "e": "front", "pid": m.wm})
        if p[0] == "say":
            app = p[1]
            mine = [w for w, v in m.windows.items() if v[2] == app]
            tell = lambda e, w, v="": m.said.append({"t": self.t(), "e": e, "w": w, "v": v, "app": app})
            if p[2] == "quit":
                m.windows = {w: v for w, v in m.windows.items() if v[2] != app}
                if m.follows:
                    m.go("6")
            elif p[2] == "open":
                m.windows[700 + len(m.said)] = (m.at, m.windows[mine[0]][1], app)
                tell("opened", 700 + len(m.said))
            elif p[2] == "close" and len(mine) > 1:
                del m.windows[mine[-1]]
            elif p[2] == "fullscreen":
                m.full = not m.full
                tell("full", mine[0], "on" if m.full else "off")
            elif p[2] == "restore":
                w = next((w for w in mine if w in m.asleep), mine[0])
                m.asleep.discard(w)
                tell("mini", w, "off")
            elif p[2] in ("sheet", "picker"):
                m.sheets[990] = mine[0]
                tell("sheet", 990)
            elif p[2] == "unsheet":
                m.sheets = {}
        if p[0] == "end":
            m.windows = {w: v for w, v in m.windows.items() if v[1] != int(p[1])}
        if p[0] == "leave":
            m.left = True
        if p[0] == "run" and p[2] == "/usr/bin/open":
            name = p[3].rsplit("Lab-")[1][:-4]
            if not m.stubborn or m.asked != "key":  # Late activations are the ones that come right after a key
                w, ws = next((w, v[0]) for w, v in m.windows.items() if v[2] == name)
                m.asleep.discard(w)  # An app that is opened again is no longer hidden
                m.go(ws)
                m.focus[ws] = w
        elif p[0] in ("key", "run"):
            ws = next(k for k, v in gate.CODES.items() if v == int(p[1])) if p[0] == "key" else p[-1]
            m.switched += 1
            m.asked = p[0]
            if m.touched_at == m.switched:
                self.stopped = "somebody touched the Mac"
            old = list(m.shown)
            m.go(ws)
            self.show()
            return [self.slide(d, old[d], m.shown[d]) for d in range(len(old)) if m.paint and old[d] != m.shown[d]]
        self.show()
        if m.paint and p[0] not in ("probe", "stack", "say"):
            for d in range(len(m.displays)):
                self.picture(d, m.shown[d], None, 0, self.t())

    def slide(self, d, old, new):
        """Five pictures of a slide, the last one held, and then the real windows."""
        height = self.mac.displays[d]["area"][3]
        if self.mac.paint == "one after the other":  # The tile is gone already or not there yet, the free window is
            free = [self.mac.windows[w][0] for w in self.mac.free]
            self.mac.paint = "floats on top"
            self.picture(d, next((ws for ws in (new, old) if ws in free), new), None, 0, self.t(), True)
            self.mac.paint = "one after the other"
            return self.picture(d, new, None, 0, self.t())
        for i, left in enumerate((0.8, 0.5, 0.2, 0.05, 0)):
            self.picture(d, new, old, int(height * left), self.t(), True)
        self.picture(d, new, None, 0, self.t())

    def picture(self, d, new, old, offset, t, drawn=False):
        m, colours = self.mac, {n: list(c) for n, (_, c) in gate.APPS.items()}
        height, out = m.displays[d]["area"][3], []
        for i, (x, y) in enumerate(gate.analyse.grid(m.displays[d]["area"])):
            there = []
            for ws, by in ((new, offset), (old, offset - height)):
                some = [w for w in m.order if w in m.windows and m.windows[w][0] == ws and analyse_covers(self.home(w), (x, y - by))]
                if drawn and m.paint == "floats on top":
                    some.sort(key=lambda w: w not in m.free)
                if drawn and m.paint == "floats missing":
                    some = [w for w in some if w not in m.free]
                there += some
            out.append(colours.get(m.windows[there[0]][2]) if there and m.windows[there[0]][2] in colours else [20 + i, 90, 140])
        self.events.append({"t": t, "e": "seen", "d": d, "c": out})

    def home(self, w):
        """Where it stands while its workspace is shown."""
        m = self.mac
        ws, here = m.windows[w][0], [o for o, v in m.windows.items() if v[0] == m.windows[w][0] and o not in m.free]
        x, y, width, height = m.displays[m.display(ws)]["screen"]
        return m.free[w] if w in m.free else [x + here.index(w) * width // len(here), y, width // len(here), height]


analyse_covers = judge.analyse.covers
ONE = [{"name": "Main", "screen": SCREEN, "area": AREA, "hz": 60}]
PAIR = [*ONE, {"name": "Built-in", "screen": [1000, 0, 800, 600], "area": [1000, 30, 800, 570], "hz": 120}]


class TwoProcesses(unittest.TestCase):
    """gate.Tool with a script in place of the real recorder: what both processes say becomes one state."""

    def test_both_are_heard_and_told(self):
        with tempfile.TemporaryDirectory() as folder:
            script = pathlib.Path(folder) / "recorder"
            script.write_text('''#!/bin/bash
echo "{\\"t\\": 1, \\"e\\": \\"up\\"}"
while read -r line; do case "$line" in
  track*) if [ $1 = record ]; then echo '{"t": 2, "p": 1.9, "e": "win", "w": {"7": [0, 1, 2, 3, 4, 1]}, "gone": []}'; else sleep 0.2; echo '{"t": 3, "p": 2.9, "e": "on", "w": {"7": 0}}'; fi ;;
  key*) [ $1 = record ] && echo '{"t": 4, "e": "go", "tag": "1"}' || echo '{"t": 4, "e": "go", "tag": "wrong"}' ;;
  eyes*) echo "{\\"t\\": 5, \\"e\\": \\"eyes\\", \\"of\\": \\"$1\\"}" ;;
  quit) exit 0 ;;
esac; done
''')
            script.chmod(0o755)
            kept, gate.TOOL = gate.TOOL, script
            try:
                tool = gate.Tool()
                tool.track([7])
                end = gate.clock() + 5
                while tool.on.get(7) != 0 and gate.clock() < end:
                    gate.time.sleep(0.01)
                self.assertEqual((tool.rects[7], tool.on[7]), ([1, 2, 3, 4], 0))
                self.assertEqual([e["w"]["7"][5] for e in tool.events if e["e"] == "win"], [1, 0])
                tool.tell("key 18 1")
                self.assertEqual(tool.when("go", "1")["t"], 4)
                self.assertFalse(any(e.get("tag") == "wrong" for e in tool.events))
                tool.tell("eyes")
                while not any(e["e"] == "eyes" for e in tool.events) and gate.clock() < end:
                    gate.time.sleep(0.01)
                tool.armed = False
                tool.both("quit")
                self.assertEqual((tool.process.wait(3), tool.second.wait(3)), (0, 0))
                self.assertEqual([e["of"] for e in tool.events if e["e"] == "eyes"], ["order"])
            finally:
                gate.TOOL = kept
                for p in (tool.process, tool.second):
                    p.kill()
                    p.wait()
                    p.stdin.close()
                    p.stdout.close()


class Mac:
    """`stubborn`: an app that comes forward right after a key does not change the workspace, as it should be."""

    def __init__(self, displays=ONE, touched_at=0, stubborn=True, deaf=False, overlay="good", style="slide"):
        self.menus, self.no_menu, self.takes_back, self.wm = 0, False, False, 1
        self.hung, self.kept, self.clings = 0, set(), False  # Windows that are closed but still known to macOS; `clings`: Cmd-W does nothing
        self.throws, self.strays, self.helds = False, None, []  # `throws`: a window that goes takes the person to the app's other one; `strays`: what the first Cmd-H shows on display 1
        self.unhides, self.paint, self.order = False, None, []  # `paint`: pictures come, "right", "floats on top" or "floats missing"
        self.style, self.crosses, self.placed = style, False, {}
        self.asleep, self.sheets, self.stretch, self.last, self.full, self.follows = set(), {}, 0, None, False, False
        self.displays, self.log, self.said, self.switched, self.touched_at, self.stubborn, self.deaf = displays, [], [], 0, touched_at, stubborn, deaf
        self.at, self.focus, self.free, self.paused, self.left, self.asked = "6", {}, {}, False, False, ""
        self.scrolls, self.columns, self.sizes, self.view, self.broken, self.can_scroll = None, [], {}, 0, 0, True
        self.settings = {"workspaces": {ws: {"freeTiling": True, "keepLayout": True, "layout": "rows"} for ws in ("5", "8", "10", "S")}}
        self.overlay, self.open, self.held, self.keys = overlay, False, False, []
        self.shown = ["6"] if len(displays) == 1 else ["1", "6", "20"][:len(displays)]
        if len(displays) > 2:
            self.placed["20"] = 2
        self.windows = {100 + i: (ws, 900 + i, f"App{i}") for i, ws in enumerate(["1", "2", "3", "4", "9", "6"])}

    def display(self, ws):
        if ws.isdigit() and int(ws) > 10:  # No rule: a new one comes up on the main display
            return self.placed.setdefault(ws, 0)
        return 1 if len(self.displays) >= 2 and ws in ("6", "7", "8", "9", "10") else 0

    # A small scrolling layout: columns of windows on a strip, the one with the focus always in view
    def strip_places(self):
        ws = self.scrolls
        if not ws:
            return {}
        here = [w for w, v in self.windows.items() if v[0] == ws]
        columns = [[w for w in c if w in here] for c in self.columns]
        new = [w for w in here if not any(w in c for c in columns)]
        self.columns = columns = [c for c in columns if c]
        focus = self.focus.get(ws) if self.focus.get(ws) in here else here[0]
        at = next((i for i, c in enumerate(columns) if focus in c), -1)
        columns[at + 1:at + 1] = [[w] for w in new]
        x, y, width, height = self.displays[self.display(ws)]["area"]
        at, left, places = next(i for i, c in enumerate(columns) if focus in c), 0, []
        for c in columns:
            size = max(self.sizes.get(w, width // 2 - 5) for w in c)
            places.append((left, size))
            left += size + 10
        low, size = places[at]
        self.view = min(max(self.view, low + size - width), low)
        out = {}
        for c, (left, size) in zip(columns, places):
            r = [x + left - self.view, size]
            seen = min(r[0] + size, x + width) - max(r[0], x)
            if len(self.displays) == 2 and (r[0] + size > x + width if x == 0 else r[0] < x):
                seen = 0  # The other display is there
            for i, w in enumerate(c):
                tall = (height - 10 * (len(c) - 1)) // len(c)
                out[w] = [r[0] + self.broken * i, y + i * (tall + 10), size, tall] if seen >= 40 else None
        return out

    def scroll_key(self, code, mods):
        way = {4: -1, 37: 1}.get(code)
        if self.at != self.scrolls:  # On the display beside: back over the edge
            return self.go(self.scrolls) if way == -1 and mods == "alt" else None
        here = [w for w, v in self.windows.items() if v[0] == self.at]
        focus = self.focus[self.at] = self.focus.get(self.at) if self.focus.get(self.at) in here else here[0]
        at = next(i for i, c in enumerate(self.columns) if focus in c)
        if way is None:
            self.sizes[focus] = self.sizes.get(focus, self.displays[self.display(self.at)]["area"][2] // 2 - 5) + (100 if code == 24 else -100)
        elif mods == "alt" and self.crosses and way == 1 and at == len(self.columns) - 1 and len(self.shown) > 1:
            self.go(self.shown[1])
            if self.crosses == "lost":
                self.focus[self.scrolls] = self.columns[0][0]
        elif mods == "alt" and 0 <= at + way < len(self.columns):
            self.focus[self.at] = self.columns[at + way][0]
        elif mods == "alt+shift" and len(self.columns[at]) > 1:
            self.columns[at].remove(focus)
            self.columns.insert(at + max(way, 0), [focus])
        elif mods == "alt+shift":
            self.columns[at], self.columns[at + way] = self.columns[at + way], self.columns[at]
        elif mods == "alt+ctrl":
            self.columns[at].remove(focus)
            self.columns[at + way].append(focus)
            self.columns = [c for c in self.columns if c]

    def go(self, ws):
        self.at = self.shown[self.display(ws)] = ws
        self.sweep()

    def sweep(self):
        used = {v[0] for v in self.windows.values()} | set(self.shown)
        self.placed = {w: d for w, d in self.placed.items() if w in used}  # Empty and hidden: gone

    def carry(self, ws, d):
        old = self.placed[ws]
        self.placed[ws], self.shown[d] = d, ws
        self.shown[old] = "1"


class FakeGate(gate.Gate):
    def __init__(self, mac, parts):
        super().__init__("simulated", parts)
        self.mac = mac

    def begin(self):
        self.displays = self.mac.displays
        self.info = {"displays": self.displays, "pictures": bool(self.mac.paint), "macOS": "simulated"}
        ended = gate.subprocess.Popen(["/usr/bin/true"])
        ended.wait()
        self.wm = self.mac.wm = ended.pid
        self.command, self.home, self.home_window, self.keys = "/a path/aerospace", self.current(), "105" if self.mac.at == "6" else "100", set(gate.CODES)
        how = "all-monitors-outer-frame" if self.mac.crosses else "workspace"
        self.binding = {"alt-h": f"focus --boundaries {how} left", "alt-l": f"focus --boundaries {how} right", "alt-shift-h": "move left", "alt-shift-l": "move right",
                        "alt-ctrl-l": "join-with right", "alt-minus": "resize width -100", "alt-equal": "resize width +100", "alt-1": "workspace 1"}
        self.unhides = bool(self.mac.unhides)
        self.read_displays()
        self.home_shown = dict(self.shown)
        used = {v[0] for v in self.mac.windows.values()}
        self.pick([ws for ws in ("5", "8", "10", "S") if ws not in used], used)
        self.out.mkdir(parents=True)
        self.tool = FakeTool(self.mac)
        self.start_apps()

    def cli(self, *args, fail=True):
        m = self.mac
        window = int(args[args.index("--window-id") + 1]) if "--window-id" in args else None
        if args[0] == "workspace":
            m.go(args[1])
            self.shows(args[1])
        elif args[0] == "list-monitors":
            return "\n".join(f"{i + 1}|{i + 1}|{d['name']}" for i, d in enumerate(m.displays))
        elif args[0] == "list-workspaces" and "--all" in args:
            return "\n".join(f"{ws}|{m.display(ws) + 1}|{'true' if ws in m.shown else 'false'}" for ws in [*gate.CODES, *m.placed])
        elif args[0] == "list-workspaces" and "--format" in args:
            return f"{m.at}|{m.display(m.at) + 1}"
        elif args[0] == "list-workspaces":
            return m.at
        elif args[0] == "move-workspace-to-monitor":
            m.carry(args[2], int(args[3]) - 1)
        elif args[0] == "list-windows":
            return "\n".join(f"{w}|{ws}|{pid}|{app}" for w, (ws, pid, app) in m.windows.items())
        elif args[0] == "focus" and (fail or window in m.windows):
            m.focus[m.windows[window][0]] = window
            m.go(m.windows[window][0])  # The window's workspace comes with it
        elif args[0] == "arrange":
            kept = m.settings["workspaces"][args[2]]
            if args[3] == "scrolling":
                if not m.can_scroll:
                    raise gate.Stop("WorkspaceMenu refused 'arrange'")
                m.scrolls, kept["scrolling"] = args[2], True
            else:
                m.scrolls = None
                kept.pop("scrolling", None)
        elif args[0] == "close":
            del m.windows[window]
        elif args[0] == "enable":
            m.paused = args[1] == "off"
        elif args[0] == "layout":
            m.free = {window: list(self.tool.rects[window])} if args[-1] == "floating" else {}
        elif args[0] == "move-node-to-workspace":
            _, pid, app = m.windows.pop(window)
            m.windows[window] = (args[-1], pid, app)  # Last there
            m.sweep()
            m.display(args[-1])  # Made anew if it was gone
            if "--focus-follows-window" in args:
                m.go(args[-1])
                m.focus[args[-1]] = window
        self.tool.show()
        return ""

    def start_app(self, name, ws, every=0.3, must=True):
        self.stand(ws)
        n = 200 + len(self.mac.said) + len(self.pids)
        while n in self.mac.windows:
            n += 1
        self.pids[name], self.windows[name] = 5000 + n, n
        self.mac.windows[n] = (ws, 5000 + n, name)
        self.tool.show()
        return must or not self.mac.deaf

    def launch(self):
        self.mac.left = self.down = False
        self.tool.show()

    def read(self, name):
        mine = [w for w, v in self.mac.windows.items() if v[2] == name]
        return [e for e in self.mac.said if e.get("app") == name or e["w"] == self.windows.get(name) or e["w"] in mine]

    is_ours = lambda self, pid, name: False
    saved = lambda self: gate.json.loads(gate.json.dumps(self.mac.settings))


class Flow(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.kept, gate.RESULTS = gate.RESULTS, pathlib.Path(self.folder.name)

    def tearDown(self):
        gate.RESULTS = self.kept
        self.folder.cleanup()

    def run_gate(self, mac, parts=("switch", "burst")):
        g, stopped, said = FakeGate(mac, list(parts)), None, io.StringIO()
        old = [(s, gate.signal.getsignal(s)) for s in (gate.signal.SIGINT, gate.signal.SIGTERM, gate.signal.SIGHUP)]
        with contextlib.redirect_stdout(said):
            try:
                g.run()
            except gate.Stop as e:
                stopped = str(e)
            finally:
                g.end()
                for s, handler in old:
                    gate.signal.signal(s, handler)
            g.finish(stopped)
        return g, stopped, said.getvalue()

    def test_every_switch_style_settles(self):
        for style in ("slide", "soft", "off"):
            with self.subTest(style):
                g, stopped, said = self.run_gate(Mac(PAIR, style=style), ["switch", "move"])
                self.assertIsNone(stopped)
                self.assertEqual({ws: g.places[ws]["focus"] for ws in g.own_ws}, {ws: g.windows[g.where[ws][0]] for ws in g.own_ws})
                self.assertEqual(bool(g.tool.blurs), style == "soft")
                self.assertNotIn("**FAIL**", said, said)

    def keyless(self, parts, empty=False):
        """Every workspace with a key is in use on the second display, where 11 is shown."""
        mac = Mac(PAIR)
        mac.windows.update({107: ("8", 907, "App7"), 108: ("10", 908, "App8"), 109: ("7", 909, "App9")})
        if not empty:
            mac.windows[110] = ("11", 910, "App10")
        mac.placed, mac.shown, mac.at = {"11": 1}, ["1", "11"], "1"
        g, stopped, said = self.run_gate(mac, parts)
        self.assertIsNone(stopped)
        self.assertEqual({ws: g.display_of[ws] for ws in g.own_ws}, {"5": 0, "S": 0, "12": 1, "13": 1})
        self.assertNotIn("**FAIL**", said, said)
        self.assertEqual((mac.shown, mac.at, mac.placed["11"]), (["1", "11"], "1", 1))
        return g, (g.out / "table-full.md").read_text()

    def test_a_display_without_a_free_key_switch(self):
        g, text = self.keyless(["switch", "burst"])
        self.assertIn("own windows, display 2, by command", text)
        self.assertNotIn("own windows, display 1, by command", text)
        self.assertIn("from display to display and back, 150 ms (12 by command) | 0 of 8", text)

    def test_a_display_without_a_free_key_move(self):
        g, text = self.keyless(["keys", "move", "life"], empty=True)
        self.assertIn("First key that reaches the new window, by command", text)

    def test_a_display_without_a_free_key_strip(self):
        self.keyless(["strip"])

    def test_only_command_w_and_tab(self):
        with unittest.mock.patch.object(gate, "TRIES", 3):
            g, stopped, said = self.run_gate(Mac(), ["tab"])
        self.assertIsNone(stopped, said)
        self.assertEqual([(r[0], r[3]) for r in g.rows if r[0].startswith("14")], [(f"14 Cmd-{key} and Tab with Command held: the chosen app is followed", "pass") for key in "WQH"], said)

    def test_a_display_without_a_free_key_daily(self):
        g, text = self.keyless(["daily"], empty=True)
        self.assertEqual({d: sum(r[0].endswith(f"display {d}") for r in g.rows) for d in (1, 2)}, {1: 16, 2: 16})
        self.assertNotIn("put in order again", "".join(g.notes))

    def test_a_day_on_one_display_with_a_fault(self):
        """The two test windows are put in order again, and workspace 12 stays on its display meanwhile."""
        mac = Mac(PAIR)
        mac.windows.update({107: ("8", 907, "App7"), 108: ("10", 908, "App8"), 109: ("7", 909, "App9"), 110: ("11", 910, "App10")})
        mac.placed, mac.shown, mac.at, mac.unhides = {"11": 1}, ["1", "11"], "1", "swapped"
        g, stopped, said = self.run_gate(mac, ["daily2"])
        self.assertIsNone(stopped)
        self.assertEqual({r[0]: r[1] for r in g.rows if r[3] == "FAIL"}, {"14 Cmd-H of one of two (unhide is on): back at once in its own place, with the keys, display 2": "6 of 6"}, said)
        self.assertTrue(all(r[0].endswith("display 2") for r in g.rows))
        told = [n for n in g.notes if "put in order again" in n]
        self.assertEqual(len(told), 3, told)  # Once for the keys, once for the menu, once before the next row
        self.assertIn("because of: chat at", told[0])
        self.assertEqual({g.lab_ws(n): mac.placed.get(g.lab_ws(n)) for n in ("chat", "slider")}, {"12": 1, "13": 1})

    def test_a_day(self):
        for displays in (ONE, PAIR):
            g, stopped, said = self.run_gate(Mac(displays), ["daily"])
            self.assertIsNone(stopped)
            rows = {r[0]: r for r in g.rows}
            self.assertEqual(len(rows), 16 * len(displays))
            self.assertEqual({n: r[1] for n, r in rows.items() if r[3] not in ("pass", "too few")}, {}, said)

    def test_a_day_where_hidden_apps_come_back(self):
        mac = Mac()
        mac.unhides = True
        g, stopped, said = self.run_gate(mac, ["daily"])
        self.assertIsNone(stopped)
        self.assertEqual({r[0]: r[1] for r in g.rows if r[3] not in ("pass", "too few")}, {}, said)
        self.assertEqual(sorted(r[1] for r in g.rows if "unhide is on" in r[0]), ["0 of 5", "0 of 6"])
        self.assertFalse([r for r in g.rows if "Back with Cmd-Tab" in r[0]])

    def test_a_hidden_app_in_the_wrong_place(self):
        """The fault stands in its own row, and the rows after it start in order."""
        mac = Mac()
        mac.unhides = "swapped"
        g, stopped, said = self.run_gate(mac, ["daily"])
        self.assertIsNone(stopped)
        self.assertEqual({r[0]: r[1] for r in g.rows if r[3] == "FAIL"}, {"14 Cmd-H of one of two (unhide is on): back at once in its own place, with the keys": "6 of 6"}, said)

    def test_a_window_that_goes_takes_nobody_along(self):
        m, w = (f"14 Cmd-{k} while the app has a window elsewhere: the workspace stays, nothing else is seen, the keys stay there" if k == "M" else
                "14 Cmd-W of the last window while the app has one elsewhere: the same, nobody gets the key" for k in "MW")
        for throws, found in ((False, "0 of 6"), (True, "6 of 6")):
            mac = Mac()
            mac.throws = throws
            g, stopped, said = self.run_gate(mac, ["daily"])
            self.assertIsNone(stopped)
            self.assertEqual({r[0]: r[1] for r in g.rows if r[0] in (m, w)}, {m: found, w: found}, said)
            self.assertEqual((mac.helds.count(30), mac.helds.count(200)), (6, 6))
            self.assertEqual({r[0] for r in g.rows if r[3] == "FAIL"}, {m, w} if throws else set(), said)
        mac = Mac()
        mac.clings = True
        g, stopped, said = self.run_gate(mac, ["daily"])
        self.assertTrue(all("the window did not close" in f for name, _, f in g.faulty if name == w))
        self.assertEqual({r[1] for r in g.rows if r[0] == w}, {"6 of 6"})
        mac = Mac()
        mac.throws = True
        g, stopped, said = self.run_gate(mac, ["daily"])
        told = [f for name, _, f in g.faulty if name == m]
        self.assertIn("Command let go after 30 ms, others left there: workspace ", told[0])
        self.assertIn("extra of workspace ", told[0])
        self.assertIn("extra got the key", told[0])
        self.assertIn("the workspace empty", told[-1])

    def test_the_chosen_app_is_sent_back(self):
        """Command and Tab never offer WorkspaceMenu, so in front it is a fault and not another choice."""
        mac = Mac()
        mac.takes_back = True
        g, stopped, said = self.run_gate(mac, ["daily"])
        row, = [r for r in g.rows if r[0].startswith("14 Cmd-W and Tab")]
        self.assertEqual((row[1], row[3]), ("5 of 5", "FAIL"), said)
        self.assertIn("came to the front and WorkspaceMenu took it back", g.faulty[-1][2])

    def test_hiding_through_the_menu(self):
        """Once per day, and without a menu the row stands on the keys alone."""
        for no_menu, number in ((False, "0 of 6"), (True, "0 of 5")):
            mac = Mac()
            mac.no_menu = no_menu
            g, stopped, said = self.run_gate(mac, ["daily"])
            row, = [r for r in g.rows if r[0].startswith("14 Cmd-H of one of two: the other gets")]
            self.assertEqual((mac.menus, row[1], row[3]), (1, number, "pass"), said)
            self.assertEqual(no_menu, any("Hide was not found in its menu" in n for n in g.notes))

    def test_what_a_fault_leaves_on_the_other_display(self):
        """It stands in its own row and note, and the rows after it start with the workspace that was there."""
        mac = Mac(PAIR)
        mac.unhides, mac.strays = True, "3"
        g, stopped, said = self.run_gate(mac, ["daily2"])
        self.assertIsNone(stopped)
        self.assertEqual({r[0]: r[1] for r in g.rows if r[3] == "FAIL"}, {"14 Cmd-H of one of two (unhide is on): back at once in its own place, with the keys, display 2": "1 of 6"}, said)
        told = [n for n in g.notes if "showed workspace 3" in n]
        self.assertEqual(len(told), 1, g.notes)
        self.assertIn("since 'Cmd-H of one of two'", told[0])

    def test_a_day_with_faults(self):
        mac = Mac()
        mac.follows, mac.stretch = True, 10
        g, stopped, said = self.run_gate(mac, ["daily"])
        rows = {r[0]: r for r in g.rows}
        self.assertIsNone(stopped)
        self.assertEqual(rows["14 A sheet over a window stays with it over a switch away and back, no size changes"][1], "5 of 5")
        self.assertEqual(rows["14 The app in front quits by itself: the workspace stays, the neighbour gets the keys"][1], "5 of 5")

    def test_a_display_to_keep_off(self):
        """Nothing is opened or switched to on it, and the switches from display to display go on between the others."""
        three = [*PAIR, {"name": "TV", "screen": [1800, 0, 800, 600], "area": [1800, 30, 800, 570], "hz": 60}]
        mac = Mac(three)
        mac.at = "1"
        with unittest.mock.patch.dict(gate.os.environ, {"GATE_NOT": "Built-in"}):
            g, stopped, said = self.run_gate(mac, ["switch"])
        self.assertIsNone(stopped, said)
        self.assertEqual({g.display_of[ws] for ws in g.own_ws}, {0, 2})
        went = [g.display_of[w["to"]] for w in g.switches]
        self.assertEqual(set(went), {0, 2})
        self.assertGreaterEqual(sum(a != b for a, b in zip(went, went[1:])), 11)
        self.assertEqual(mac.shown[1], "6")
        with unittest.mock.patch.dict(gate.os.environ, {"GATE_NOT": "Biult-in"}):
            self.assertIn("GATE_NOT names no display of this Mac: Biult-in", self.run_gate(Mac(PAIR), ["switch"])[1])

    def test_a_kill_is_only_for_a_hosted_mac(self):
        with unittest.mock.patch.dict(gate.os.environ, {"RUNNER_ENVIRONMENT": ""}), unittest.mock.patch.object(gate.os, "kill") as kill:
            self.assertIn("only for a hosted Mac", self.run_gate(Mac(), ["kill"])[1])
            self.assertFalse([c for c in kill.call_args_list if c.args[1] == gate.signal.SIGKILL])

    def test_a_kill_and_a_start(self):
        mac = Mac()
        with unittest.mock.patch.dict(gate.os.environ, {"RUNNER_ENVIRONMENT": "github-hosted"}), unittest.mock.patch.object(gate.os, "kill") as kill:
            g, stopped, said = self.run_gate(mac, ["kill"])
        self.assertIsNone(stopped)
        self.assertEqual([c.args for c in kill.call_args_list].count((g.wm, gate.signal.SIGKILL)), 4)
        self.assertIn("8 Killed and started again: every window in its place 0 of 4", said)

    def behind(self, displays, paint, style="slide", hung=0):
        mac = Mac(displays, style=style)
        mac.paint = paint
        g, stopped = FakeGate(mac, []), None
        old = [(s, gate.signal.getsignal(s)) for s in (gate.signal.SIGINT, gate.signal.SIGTERM, gate.signal.SIGHUP)]
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                g.begin()
                mac.hung = hung
                for d in range(len(displays)):
                    g.behind(d)
            finally:
                g.end()
                for s, handler in old:
                    gate.signal.signal(s, handler)
        self.assertNotIn("extra", g.windows)
        return {r[0]: r[1:4:2] for r in g.rows}, g

    def test_a_free_window_behind_a_tile(self):
        rows, g = self.behind(PAIR, "right")
        self.assertEqual(len(rows), 8)
        self.assertEqual({tuple(r) for r in rows.values()}, {("0 of 5", "pass")}, g.notes)

    def test_the_part_that_only_does_this(self):
        mac = Mac(ONE, style="soft")
        mac.paint = "right"
        with unittest.mock.patch.object(gate, "TRIES", 3):
            g, stopped, said = self.run_gate(mac, ["behind"])
        self.assertEqual([(r[1], r[3]) for r in g.rows], [("0 of 3", "pass")] * 4, said)
        self.assertEqual(len(g.looked), 12)

    def test_a_blur_in_place_of_the_slide_is_no_try(self):
        with unittest.mock.patch.object(gate.Gate, "sleep_out") as slept:
            rows, g = self.behind(ONE, "right", hung=2)
        self.assertTrue(slept.called)
        self.assertEqual({tuple(r) for r in rows.values()}, {("0 of 5", "pass")}, g.notes)
        with unittest.mock.patch.object(gate.Gate, "sleep_out"):
            rows, g = self.behind(ONE, "right", hung=10**6)
        self.assertNotIn("pass", {r[1] for r in rows.values()})
        self.assertIn("the soft blur came instead of the slide", "; ".join(g.notes))

    def test_a_free_window_drawn_over_the_tile(self):
        """What x14 does: the pictures have every free window on top, whatever the real order is."""
        rows, g = self.behind(ONE, "floats on top")
        self.assertEqual({n: tuple(r) for n, r in rows.items()}, {
            "15 A free window behind a tile is never seen, arriving": ("5 of 5", "FAIL"), "15 Behind, leaving": ("5 of 5", "FAIL"),
            "15 A free window in front of a tile is in the pictures, too, arriving": ("0 of 5", "pass"), "15 In front, leaving": ("0 of 5", "pass")}, g.notes)
        self.assertIn("extra seen where", g.faulty[0][2])

    def test_a_free_window_missing_from_the_pictures(self):
        rows, g = self.behind(ONE, "floats missing")
        self.assertEqual([tuple(r) for r in rows.values()], [("0 of 5", "pass")] * 2 + [("5 of 5", "FAIL")] * 2, g.notes)

    def test_a_single_picture_counts_only_in_a_slide(self):
        for style, found in (("slide", "5 of 5"), ("off", "0 of 5"), ("soft", "0 of 5")):
            rows, g = self.behind(ONE, "one after the other", style)
            self.assertEqual([r[0] for n, r in rows.items() if "ehind" in n], [found] * 2, (style, g.notes))
            self.assertEqual(sum("a hint and not counted" in n for n in g.notes) >= 10, style != "slide", g.notes)
        odd = [(1.0, "x")]
        self.assertTrue(judge.passing(odd, [0.9, 1.0, 1.017, 2], 1 / 120))
        self.assertFalse(judge.passing(odd, [0.9, 1.0, 1.03, 2], 1 / 120))  # It stayed
        self.assertFalse(judge.passing(odd + [(1.008, "x")], [1.0, 1.008, 1.016], 1 / 120))

    def test_without_the_right_order_nothing_is_judged(self):
        with unittest.mock.patch.object(FakeGate, "stack", lambda self: []):
            rows, g = self.behind(ONE, "floats on top")
        self.assertEqual({tuple(r) for r in rows.values()}, {("–", "not measured")})
        self.assertIn("it is not on the screen", " ".join(g.notes))

    def test_what_a_slide_may_show_of_the_desktop(self):
        area, frame = [0, 0, 800, 600], 1 / 120
        points = gate.analyse.grid(area)
        wall = [[20 + 9 * i, 80, 120] for i in range(12)]
        page, new = [[200, 200 - 5 * i, 60] for i in range(12)], [[90, 220, 20 * i] for i in range(12)]
        top, left, everything = {0, 1, 2, 3}, {0, 4, 8}, set(range(12))
        with_hole = lambda colours, hole: [wall[i] if i in hole else c for i, c in enumerate(colours)]
        mix = lambda part, colours: [[round(w + part * (c - w)) for c, w in zip(some, base)] for some, base in zip(colours, wall)]

        def holes(*pictures, moved=0.052, there=everything, crack=0.004, end=0.38):
            """Pictures as (ms, colours) under a cover from 40 ms on."""
            shown = [(a / 1000, b / 1000, c, {i for i in range(12) if c[i] == wall[i]})
                     for (a, c), b in zip(pictures, [t for t, _ in pictures[1:]] + [end * 1000])]
            return judge.cover_holes(shown, (0.04, end), points, wall, frame, moved, lambda t: there, crack)

        # The first pictures of the cover have only one column, and the real windows are still there below
        early = [(49, with_hole(page, everything - left)), (66, page), (90, new)]
        self.assertEqual(holes(*early, moved=0.07), [])
        self.assertEqual(len(holes(*early, moved=0.045)), 1)  # They had left already
        self.assertEqual(len(holes(*early, moved=0.07, there=left)), 1)  # There was none
        # The gap between two pages passes a row, and the next picture may come late
        self.assertEqual(holes((60, page), (150, with_hole(page, top)), (167, new)), [])
        self.assertEqual(holes((60, page), (150, with_hole(page, top)), (158, with_hole(page, {4, 5, 6, 7})), (167, new)), [])  # Row after row
        self.assertEqual(len(holes((60, page), (150, with_hole(page, top)), (158, with_hole(new, top)), (167, new))), 1)  # It stays there
        self.assertEqual(len(holes((60, page), (150, with_hole(page, top)), (190, new))), 1)
        # A hole in a page is no gap, whatever the list says
        self.assertEqual(len(holes((60, page), (150, with_hole(page, left)), (158, with_hole(new, left)), (167, new))), 1)
        # At the end the cover fades out over the owner's windows
        fade = [(320, mix(0.7, new)), (330, mix(0.3, new)), (340, mix(0.02, new)), (350, wall)]
        self.assertEqual(holes((60, page), (200, new), *fade), [])
        self.assertEqual(len(holes((60, page), (200, new), *fade, there=everything - left)), 1)  # No window behind it
        self.assertEqual(len(holes((60, page), (200, with_hole(new, left)), *[(t, with_hole(c, left)) for t, c in fade])), 1)  # A hole before the fade
        self.assertEqual(len(holes((60, page), (200, new), (320, wall))), 1)  # That is no fade

    def test_the_gap_between_two_pages_is_no_bare_desktop(self):
        points, wall = gate.analyse.grid([0, 0, 800, 600]), [[245, 245, 245]] * 12
        old, new = [[200, 0, 0]] * 4, [[0, 0, 200]] * 4
        own = lambda c: c in (old[0], new[0])

        def bare(*pictures, cover=(0.05, 0.12)):
            """Pictures as rows of the old page, the new one or the wallpaper, one every 17 ms from 50 ms on."""
            shown = [(0, 0.05, old * 3)] + [(0.05 + 0.017 * n, 0.05 + 0.017 * (n + 1), [c for r in rows for c in {"o": old, "n": new, "-": wall[:4], "h": new[:2] + wall[:2]}[r]])
                                            for n, rows in enumerate(pictures)] + [(0.05 + 0.017 * len(pictures), 0.6, new * 3)]
            return judge.bare_by_colour(shown, [], [], points, set(range(12)), wall, 1 / 60, own, [(*cover, "a slide")] if cover else [], 0, 0.6)[0]

        self.assertEqual(bare("oo-", "oon", "o-n", "onn", "-nn"), 0)
        self.assertGreater(bare("oo-", "oo-", "onn"), 0)  # It stays
        self.assertGreater(bare("o--", "onn"), 0)  # More than a gap
        self.assertGreater(bare("ooh", "onn"), 0)  # A hole in the new page
        self.assertGreater(bare("oo-", "onn", cover=None), 0)  # Without a slide no page moves

    def test_how_long_the_gap_between_pages_lasts(self):
        area = [0, 0, 800, 600]
        crack = lambda old, new: judge.crack(old, new, area, gate.analyse.grid(area), 0.3)
        self.assertAlmostEqual(crack([[4, 3, 792, 593]], [[4, 3, 792, 593]]), 0.007)
        halves = [[4, 3, 792, 295], [4, 302, 792, 294]]
        self.assertAlmostEqual(crack(halves, [[4, 3, 792, 593]]), 0.007)  # What lies between two windows of a page is not at its edge

    def test_every_picture_of_a_slide_is_explained(self):
        area, tall = [0, 0, 800, 600], [0, 0, 800, 600]
        colours, points = {"a": [200, 0, 0], "b": [0, 200, 0], "f": [240, 130, 60]}, gate.analyse.grid(area)
        free = [60, 48, 680, 504]
        line = lambda *rows: [colours[r] if r else [255, 255, 255] for r in rows for _ in range(4)]
        odd = lambda pictures, new: judge.odd_pictures([(i, p) for i, p in enumerate(pictures)], points, colours, [("a", tall)], new, [], 600)
        plain, behind, front = [("b", tall)], (("b", tall), ("f", free)), (("f", free), ("b", tall))
        self.assertEqual(odd([line("a", "a", "a"), line("a", "a", "b"), line("a", None, "b"), line("b", "b", "b")], plain), [])
        self.assertEqual(odd([line("b", "a", "a"), line("b", "b", "b")], plain), [])  # Down
        self.assertEqual(odd([line("a", "a", "f"), line("a", "f", "f"), line("f", "f", "f"), line("b", "b", "b")], behind),
                         [(0, "f seen where a or b is"), (1, "f seen where a or b is"), (2, "f seen where a or b is")])
        self.assertEqual(odd([line("a", "a", "f"), line("f", "f", "f")], front), [])
        self.assertEqual(odd([line("b", "b", "b"), line("f", "f", "f")], front), [(0, "b seen where a or f is")])  # The held picture lacks it

    def test_no_colour_speaks_for_an_app_that_is_in_no_picture(self):
        g = gate.Gate("x", [])
        g.displays, g.wallpaper = [{"screen": SCREEN, "area": AREA}], ["0"]
        points = gate.analyse.grid(AREA)
        wall = [[9 + i, 99, 50] for i in range(len(points))]
        g.blank, g.windows, g.pids = {"0": wall}, {"plain": 1, "extra": 2}, {"plain": 11, "extra": 12}
        x, y, width, height = AREA
        left, right = [x, y, width // 2, height], [x + width // 2, y, width // 2, height]
        blue = lambda p: [60, 90, 230] if p[0] < x + width // 2 else None
        colours = [blue(p) or wall[i] for i, p in enumerate(points)]
        told = lambda *own: {"e": "filter", "d": 0, "ok": True, "own": list(own), "t": 1}
        g.tool = unittest.mock.Mock(events=[told(11), {"e": "seen", "d": 0, "c": colours, "t": 2}])
        unseen = []
        self.assertEqual((g.wall_seen(0, {1: left, 2: right}, unseen), unseen), ([], ["extra"]))
        # The app that is in the pictures still counts beside it
        g.tool.events[1] = {"e": "seen", "d": 0, "c": wall, "t": 2}
        self.assertEqual(g.wall_seen(0, {1: left, 2: right}), ["wallpaper where a window should be"])
        # And the new one as soon as a picture was made with it
        g.tool.events = [told(11), {"e": "seen", "d": 0, "c": colours, "t": 3}, told(11, 12)]
        unseen = []
        self.assertEqual((g.wall_seen(0, {1: left, 2: right}, unseen), unseen), (["wallpaper where a window should be"], []))
        start = gate.clock()
        g.wait_pictured("extra")
        self.assertLess(gate.clock() - start, 0.5)
        g.tool.events, g.tool.sleep = [told(11), {"e": "filter", "d": 0, "ok": False, "why": "x"}], gate.time.sleep
        g.wait_pictured("extra", most=0.05)
        self.assertEqual(g.pictured(0), {11})

    def test_a_wrong_try_keeps_its_moment(self):
        g = FakeGate(Mac(), [])
        tries = gate.Tries()
        tries.append([])
        tries.append(["gone", "late"])
        g.tally("a row", tries)
        self.assertEqual(g.faulty, [["a row", tries.times[1], "gone; late"]])

    def test_a_cover_is_never_the_window_on_top(self):
        t = FakeTool(Mac(PAIR, style="off"))
        top = t.top
        t.take({"t": 1, "e": "cover", "d": 1, "w": 8001, "on": True, "name": "WorkspaceMenu Blur", "layer": 2})
        self.assertEqual((t.top, t.over), (top, {(1, 8001): "WorkspaceMenu Blur"}))
        t.take({"t": 2, "e": "cover", "d": 1, "w": 8001, "on": False})
        t.take({"t": 3, "e": "cover", "d": 1, "w": 7001, "on": True, "name": "WorkspaceMenu Motion", "layer": 2})
        self.assertEqual((t.top, t.over, t.changed), (top, {}, 3))

    def test_a_blur_that_stays_stops_the_run_and_leaves_the_events(self):
        g, stopped, said = self.run_gate(Mac(PAIR, style="stuck"))
        ws = g.own_ws[0]
        first = g.where[ws][0]
        self.assertIn(f"workspace {ws} did not settle: shown {', '.join(g.where[ws])} (expected {', '.join(g.where[ws])}), on top {first} (expected {first}), in front {first}, cover 'WorkspaceMenu Blur' on display", stopped)
        raw = json.loads((g.out / "raw.json").read_text())
        self.assertEqual((raw["stopped"], raw["scenes"]), (stopped, []))
        self.assertTrue(any(e["e"] == "cover" for e in raw["events"]))
        self.assertIn("raw.json", said)

    def test_a_whole_run(self):
        for displays, shown in ((PAIR, ["1", "6"]), (ONE, ["6"])):
            mac = Mac(displays)
            g, stopped, said = self.run_gate(mac, ["switch", "burst", "keys", "move", "life"])
            both = 24 if len(displays) == 2 else 0  # Bursts from display to display
            self.assertIsNone(stopped)
            self.assertEqual((mac.at, mac.shown), ("6", shown))
            real = [w for w in g.switches if w["kind"] == "switch"]
            self.assertEqual(sum(w["group"] == "own" for w in real), 64)
            self.assertGreaterEqual(sum(w["group"] == "owner" for w in real), 42)
            self.assertEqual(sum(w["group"] == "burst" for w in g.switches), 80 + both)
            self.assertEqual(sum(bool(w.get("held")) for w in g.switches), 30)
            self.assertFalse(mac.held or mac.open)
            self.assertIn("4-3-2-1-9, 40 ms, Option held | 0 of 10 | 0 wrong | pass", (g.out / "table-full.md").read_text())
            said += (g.out / "table-full.md").read_text()
            self.assertIn(f"6 Last key wins, all | 0 of {50 + both} | 0 wrong | pass", said)
            self.assertNotIn("**FAIL**", said, said)
            self.assertNotIn("Wrong at the end", said)
            self.assertIn("6 Last key wins, all, Option held | 0 of 30 | 0 wrong | pass", said)
            self.assertIn("An overlay opened with Option twice and closed again changes nothing | 0 of 3 | 0 wrong | pass", said)
            for line in ("8 Started again: every window in its place", "7 A click on the other window counts", "5 On an empty workspace nobody gets the key"):
                self.assertIn(line, said)
            if len(displays) == 2:
                self.assertEqual(sum(w["kind"] == "focus" for w in g.switches if w["group"] != "way"), 12)
                self.assertIn("windows moved | 0 of 12 | 0 | pass", said)
                self.assertRegex(said, r"changes nothing on the other display \| 0 of \d+ \| 0 \| pass")

    def test_the_scrolling_layout(self):
        for displays in (PAIR, ONE):
            mac = Mac(displays)
            before = gate.json.dumps(mac.settings)
            g, stopped, said = self.run_gate(mac, ["strip"])
            self.assertIsNone(stopped)
            self.assertNotIn("**FAIL**", said, said)
            self.assertNotIn("No key for", said)
            said += (g.out / "table-full.md").read_text()
            for row in ("each step of the walk", "stacked", "unstacked", "one in the middle closed", "switched away in the middle of a scroll", "the app of a hidden column comes forward"):
                self.assertRegex(said, rf"S Scrolling: {row} \| 0 of [1-9]\d* \| 0 wrong \| pass")
            self.assertEqual((gate.json.dumps(mac.settings), mac.scrolls, mac.at), (before, None, "6"))

    def test_the_walk_stops_at_the_last_column(self):
        row = "S Scrolling: past the last column to the display beside, and back to the same column"
        for crosses, empty, wrong in ((True, False, 0), (True, True, 0), ("lost", False, 1)):
            mac = Mac(PAIR)
            mac.crosses = crosses
            if empty:  # Nothing is open on the display beside
                mac.windows = {w: v for w, v in mac.windows.items() if v[0] != "6"}
            real, went = mac.go, []
            mac.go = lambda ws: (went.append(ws) if mac.scrolls and mac.at == mac.scrolls and mac.display(ws) == 1 else None, real(ws))
            g, stopped, said = self.run_gate(mac, ["strip"])
            self.assertIsNone(stopped)
            self.assertEqual(next(r for r in g.rows if r[0] == row)[1], f"{wrong} of 2", said)
            self.assertEqual(len(went), 1)
            self.assertNotIn("was not sent", said)
            if not wrong:
                self.assertNotIn("**FAIL**", said, said)

    def test_a_scrolling_layout_with_a_fault_or_none_at_all(self):
        mac = Mac()
        mac.broken = 30  # The lower window of a stack stands to the side
        _, _, said = self.run_gate(mac, ["strip"])
        self.assertRegex(said, r"S Scrolling: stacked \| 3 of 3 \| 0 wrong \| \*\*FAIL")
        mac = Mac()
        mac.can_scroll = False
        _, stopped, said = self.run_gate(mac, ["strip"])
        self.assertIsNone(stopped)
        self.assertIn("S Scrolling layout | – | 0 wrong | not measured", said)
        mac = Mac()  # A setting that could not be put back exactly is not touched
        for v in mac.settings["workspaces"].values():
            v["ratios"] = [1]
        _, _, said = self.run_gate(mac, ["strip"])
        self.assertIn("no empty workspace has a stored layout", said)

    def test_a_stop_brings_the_layout_back(self):
        mac = Mac()
        real = mac.scroll_key
        def touched(*key):
            real(*key)
            self.tool.stopped = "somebody touched the Mac"
        mac.scroll_key = touched
        kept = FakeTool.__init__
        def remember(tool, m):
            kept(tool, m)
            self.tool = tool
        FakeTool.__init__ = remember
        self.addCleanup(setattr, FakeTool, "__init__", kept)
        _, stopped, _ = self.run_gate(mac, ["strip"])
        self.assertEqual((stopped, mac.scrolls), ("somebody touched the Mac", None))

    def test_energy_is_only_reported(self):
        real, gate.Gate.part_energy = gate.Gate.part_energy, lambda g: real(g, 0.05)
        self.addCleanup(setattr, gate.Gate, "part_energy", real)
        _, stopped, said = self.run_gate(Mac(PAIR), ["energy"])
        self.assertIsNone(stopped)
        self.assertRegex(said, r"13 WindowServer at rest \| .* % of a core, \d+ MB \|.*\| info")

    def test_an_overlay_that_moves_the_workspace_is_found(self):
        _, _, said = self.run_gate(Mac(overlay="bad"), ["burst"])
        self.assertRegex(said, r"An overlay opened .* \| [1-3] of [1-3] \| 0 wrong \| \*\*FAIL\*\*")
        _, _, said = self.run_gate(Mac(overlay=None), ["burst"])
        self.assertRegex(said, r"An overlay opened .* \| – \| 0 wrong \| not measured")

    def test_option_is_let_go_when_somebody_comes_back(self):
        real = FakeTool.both
        said = []
        FakeTool.both = lambda tool, line: said.append(line)
        self.addCleanup(setattr, FakeTool, "both", real)
        self.run_gate(Mac(touched_at=5), ["burst"])
        self.assertEqual(said[0], "hold off")

    def test_a_late_app_that_wins_is_found(self):
        _, _, said = self.run_gate(Mac(stubborn=False), ["move"])
        self.assertIn("comes forward 0.3 s after a key changes nothing | 8 of 8 | 0 wrong | **FAIL**", said)

    def test_a_window_not_taken_while_somebody_asks_fails_only_that(self):
        _, stopped, said = self.run_gate(Mac(deaf=True), ["move"])
        self.assertIsNone(stopped)
        self.assertIn("asks list-windows every 70 ms | 3 of 3 | 0 wrong | **FAIL**", said)
        self.assertEqual(said.count("**FAIL**"), 1)

    def test_over_the_owners_windows_only_bursts_press_keys(self):
        g, _, _ = self.run_gate(Mac(PAIR), ["switch"])
        self.assertEqual({w["how"] for w in g.switches if w["group"] == "owner"}, {"cli"})

    def test_a_touch_stops_everything_and_judges_the_rest(self):
        mac = Mac(touched_at=30)
        g, stopped, said = self.run_gate(mac)
        self.assertEqual(stopped, "somebody touched the Mac")
        self.assertEqual(mac.switched, 30)
        self.assertIn("Stopped early", said)
        self.assertIn("(few)", said)
        self.assertEqual(mac.at, "6")  # It was on one of the test workspaces

    def test_the_last_other_label_stands_beside_it(self):
        self.run_gate(Mac(), ["switch"])
        for p in gate.RESULTS.glob("simulated/*"):
            (gate.RESULTS / "older").mkdir()
            p.rename(gate.RESULTS / "older" / "20200101-000000")
        _, _, said = self.run_gate(Mac(), ["switch"])
        self.assertIn("| check | simulated | limit | result | older | result |", said)


if __name__ == "__main__":
    unittest.main()
