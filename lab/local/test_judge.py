"""Tests for judge.py and the flow of gate.py on a simulated Mac: no window, no key, no program is started."""
import io, contextlib, pathlib, sys, tempfile, threading, unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gate, judge

SCREEN, AREA = [0, 0, 1000, 800], [0, 30, 1000, 770]
A, B = 1, 2
SCENE = {"screen": SCREEN, "area": AREA, "points": [(500, 400)], "colors": [[200, 0, 0], [0, 0, 200]], "eyes": True,
         "windows": {A: {"pid": 11, "role": "a", "silent": False}, B: {"pid": 12, "role": "b", "silent": False}},
         "workspaces": {"1": {"windows": {A: [0, 30, 1000, 770]}, "tiled": [], "focus": A}, "2": {"windows": {B: [0, 30, 1000, 770]}, "tiled": [], "focus": B}}}
IN, OUT = [0, 30, 1000, 770], [999, 799, 1000, 770]
win = lambda t, w, r: {"t": t, "e": "win", "w": {str(w): [10 + w, *r, 1]}, "gone": []}


def recording(steps, focus=0.03):
    """A switch from 1 to 2 at second 10. `steps`: (seconds after it, window, place)"""
    start = [win(1, A, IN), win(1, B, OUT), {"t": 1, "e": "front", "pid": 11}, {"t": 1, "e": "top", "w": A}, {"t": 1, "e": "seen", "c": [[200, 0, 0]]}]
    return sorted(start + [win(10 + t, w, r) for t, w, r in steps] + ([{"t": 10 + focus, "e": "front", "pid": 12}, {"t": 10 + focus, "e": "top", "w": B}] if focus else []),
                  key=lambda e: e["t"])


def judged(events, **more):
    w = {"go": 10, "start": 10, "end": 12, "to": "2", "path": ["2"], **more}
    keys = [{"t": 10.05, "e": "key", "w": B}]
    return judge.switch(events, keys, SCENE, w)


GOOD = [(0.02, B, IN), (0.06, A, OUT)]


class Judging(unittest.TestCase):
    def test_a_good_switch_passes(self):
        r = judged(recording(GOOD))
        self.assertTrue(r["ok"])
        self.assertEqual((r["partly_bare"], r["slides"], r["first"], r["old_after"], r["window_front"]), (0, 0, 20, 40, 30))

    def test_bare_desktop_is_seen(self):
        self.assertEqual(judged(recording([(0.02, A, OUT), (0.06, B, IN)]))["partly_bare"], 40)

    def test_a_slide_is_seen(self):
        self.assertEqual(judged(recording([(0.02 + i / 100, B, [900 - 100 * i, 30, 1000, 770]) for i in range(10)] + [(0.2, A, OUT)]))["slides"], 1)

    def test_what_happens_under_a_cover_does_not_count(self):
        bad = recording([(0.02, A, OUT), (0.06, B, [300, 30, 1000, 770]), (0.07, B, [100, 30, 1000, 770]), (0.08, B, IN)])
        self.assertGreater(judged(bad)["partly_bare"], 0)
        cover = [{"t": 10.01, "e": "cover", "on": True}, {"t": 10.3, "e": "cover", "on": False}, {"t": 10.1, "e": "seen", "c": [[90, 90, 90]]}]
        r = judged(sorted(bad + cover, key=lambda e: e["t"]))
        self.assertEqual((r["partly_bare"], r["slides"], r["old_after"], r["first"]), (0, 0, 0, 60))
        self.assertEqual(r["cover"], {"longest": 290, "count": 1, "in_time": True, "drawn": True})

    def test_a_cover_that_comes_late_or_draws_nothing_fails(self):
        cover = [{"t": 10.05, "e": "cover", "on": True}, {"t": 10.3, "e": "cover", "on": False}, {"t": 10.1, "e": "seen", "c": [[0, 0, 0]]}]
        r = judged(sorted(recording([(0.02, A, OUT), (0.1, B, IN)]) + cover, key=lambda e: e["t"]))
        self.assertEqual((r["cover"]["in_time"], r["cover"]["drawn"]), (False, False))
        self.assertGreater(r["partly_bare"], 0)  # Between the first write and the cover

    def test_a_workspace_pulled_back_is_wrong(self):
        back = recording(GOOD + [(0.5, A, IN), (0.52, B, OUT)])
        self.assertFalse(judged(back)["ok"])
        self.assertFalse(judged(recording(GOOD), model="1")["ok"])

    def test_the_wrong_window_in_front(self):
        self.assertFalse(judged(recording(GOOD, focus=0))["ok"])

    def test_nothing_measured_is_never_a_pass(self):
        self.assertEqual(judge.count("x", "0", 0, 0, 1)[3], "not measured")
        self.assertEqual(judge.times("x", [None], 1, 1, 1)[3], "not measured")
        self.assertEqual(judge.count("x", "0", 0, 5, 50)[3], "too few")
        self.assertEqual(judge.count("x", "0", 1, 5, 50)[3], "FAIL")


class FakeTool(gate.Tool):
    """A Mac in which every switch takes 1 ms. `pull`: a late app brings that workspace back after a burst."""

    def __init__(self, mac):
        self.events, self.rects, self.on, self.owners, self.changed, self.stopped = [], {}, {}, {}, 0, None
        self.armed, self.count, self.watched, self.mac, self.pid = True, 0, set(), mac, 0
        self.process = self
        self.stdin = self
        self.events.append({"t": self.t(), "e": "up"})
        self.show()

    t = staticmethod(gate.clock)
    write = lambda self, text: self.mac.log.append(text)
    flush = lambda self: None
    wait = lambda self, seconds=0: 0
    kill = lambda self: None

    def show(self):
        m = self.mac
        moved = {}
        for w, (ws, pid, app, rect) in m.windows.items():
            r = rect if ws == m.at else [999, 799, rect[2], rect[3]]
            if self.rects.get(w) != r:
                moved[str(w)] = [pid, *r, 1]
                self.rects[w], self.on[w] = r, 1
        top = next((w for w, v in m.windows.items() if v[0] == m.at), None)
        now = self.t()
        self.events.append({"t": now, "e": "win", "w": moved, "gone": []})
        if top:
            self.events += [{"t": now, "e": "front", "pid": m.windows[top][1]}, {"t": now, "e": "top", "w": top}]
            m.keys.append({"t": now, "e": "key", "w": top})
        self.changed = now

    def tell(self, line):
        self.check()
        self.mac.log.append(line)
        p = line.split("\t" if "\t" in line else " ")
        if p[0] in ("key", "run"):
            ws = next(k for k, v in gate.CODES.items() if v == int(p[1])) if p[0] == "key" else p[-1]
            self.events.append({"t": self.t(), "e": "go", "tag": p[2] if p[0] == "key" else p[1]})
            self.mac.switched += 1
            if self.mac.touched_at == self.mac.switched:
                self.stopped = "somebody touched the Mac"
            self.mac.at = ws
            self.show()


class Mac:
    def __init__(self, touched_at=0):
        self.at, self.log, self.keys, self.switched, self.touched_at = "6", [], [], 0, touched_at
        self.windows = {100 + i: (ws, 900 + i, f"App{i}", [0, 30, 1000, 770]) for i, ws in enumerate(["1", "2", "3", "4", "9", "6"])}


class FakeGate(gate.Gate):
    def __init__(self, mac, parts):
        super().__init__("simulated", parts)
        self.mac = mac

    def begin(self):
        self.info = {"screen": SCREEN, "area": AREA, "pictures": False, "macOS": "simulated"}
        self.command, self.home, self.home_window, self.keys = "/a path/aerospace", self.current(), "105", set(gate.CODES)
        self.own_ws, self.owner_ws = ["5", "8", "10", "S"], ["1", "2", "3", "4", "6", "9"]
        self.out.mkdir(parents=True)
        self.tool = FakeTool(self.mac)
        self.start_apps()

    def cli(self, *args, fail=True):
        m = self.mac
        if args[0] == "workspace":
            m.at = args[1]
            self.tool.show()
        if args[0] == "list-workspaces":
            return m.at
        if args[0] == "list-windows":
            return "\n".join(f"{w}|{ws}|{pid}|{app}" for w, (ws, pid, app, _) in m.windows.items())
        m.log.append(" ".join(map(str, args)))
        return ""

    def start_app(self, name, ws):
        n = len(self.pids)
        self.pids[name], self.windows[name] = 500 + n, 200 + n
        beside = [w for w, v in self.mac.windows.items() if v[0] == ws]
        self.mac.windows[200 + n] = (ws, 500 + n, name, [505 if beside else 0, 30, 495, 770])

    def read(self, name):
        return [e for e in self.mac.keys if e["w"] == self.windows[name]]

    is_ours = lambda self, pid, name: False


class Flow(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.kept, gate.RESULTS = gate.RESULTS, pathlib.Path(self.folder.name)
        real = gate.Gate.go
        self.addCleanup(setattr, gate.Gate, "go", real)
        gate.Gate.go = lambda s, path, how, part, group, gap=0.0, least=0, still=0, **more: real(s, path, how, part, group, 0.001 * bool(gap), 0.003, 0.002, **more)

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

    def test_a_whole_run(self):
        mac = Mac()
        g, stopped, said = self.run_gate(mac)
        self.assertIsNone(stopped)
        self.assertEqual(mac.at, "6")
        self.assertEqual(sum(w["group"] == "own" for w in g.switches), 64)
        self.assertEqual(sum(w["group"] == "owner" for w in g.switches), 42)
        self.assertEqual(sum(w["group"] == "burst" for w in g.switches), 50)
        for line in ("6 Last key wins, all | 0 of 50 | 0 wrong | pass", "1 Bare desktop, own windows | 0 of 64 | 0 | pass", "by colour, own windows | – | 0 | not measured"):
            self.assertIn(line, said)
        self.assertNotIn("Wrong at the end", said)

    def test_over_the_owners_windows_only_bursts_press_keys(self):
        g, _, _ = self.run_gate(Mac(), ["switch"])
        self.assertEqual({w["how"] for w in g.switches if w["group"] == "owner"}, {"cli"})

    def test_a_touch_stops_everything_and_judges_the_rest(self):
        mac = Mac(touched_at=30)
        g, stopped, said = self.run_gate(mac)
        self.assertEqual(stopped, "somebody touched the Mac")
        self.assertEqual(mac.switched, 30)
        self.assertIn("Stopped early", said)
        self.assertIn("too few", said)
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
