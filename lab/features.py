"""What nobody can try without a hand at the Mac: mouse buttons, direction keys over two and three displays, closing right after a
change of tab, and a scrolling row beside another display. Only on a hosted Mac.

features.py --candidate <label>=<app bundle> [--also <label>=<app bundle> ...] [--parts mouse directions close edge] [--styles slide off] [--tries 10] --out <folder>"""
import argparse, json, os, pathlib, plistlib, re, shutil, subprocess, sys, threading, time, traceback

here = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(here / "local"), str(here)]
from drive import CHROMIUM
from managers import WorkspaceMenu, home, run
from presses import COUNTS, NTH, judge

PARTS = ["mouse", "close", "tab", "edge", "directions", "bystander", "clicks", "chrome", "clicked", "browser", "dialogs"]
WORK = pathlib.Path("/tmp/lab/features")
ACTS = WORK / "acts"
KEY = {"w": 13, "h": 4, "j": 38, "k": 40, "l": 37}
WAY = {"h": "left", "j": "down", "k": "up", "l": "right"}
COLORS = {"a": (220, 60, 50), "b": (60, 170, 70), "c": (60, 90, 230), "d": (230, 180, 30), "e": (150, 60, 200), "f": (40, 180, 190)}
MORE = "\n".join(
    ["", "alt-w = 'close'"]
    + [f"alt-{k} = 'focus --boundaries all-monitors-outer-frame {way}'" for k, way in WAY.items()]
    + [f"alt-shift-{k} = 'move --boundaries all-monitors-outer-frame {way}'" for k, way in WAY.items()]
    + [f"alt-ctrl-{k} = 'exec-and-forget echo {way} >> {ACTS}'" for k, way in WAY.items()]
    + [f"alt-ctrl-u = 'exec-and-forget echo click >> {ACTS}'", "",
       "[workspace-to-monitor-force-assignment]", *(f"{ws} = '{d}'" for ws, d in ((1, "main"), (2, "main"), (3, "main"), (4, "main"), (5, "Lab 2"), (6, "Lab 2"), (7, "Lab 3"), (8, "Lab 3"))), ""])
FOUR = lambda button: {f"{button}.{way}": f"config:main:alt-ctrl-{k}" for k, way in WAY.items()}
BUTTONS = {"back": "config:main:alt-ctrl-u", "middle": "pass", **FOUR("middle"), "forward": "config:main:alt-ctrl-u", **FOUR("forward"),
           "button5": "press:#79", "alt-back": "previous", "alt-forward": "next"}
BACK, FORWARD, MIDDLE, FIFTH = 3, 4, 2, 5


class Lines:
    """A program that is told lines and answers with JSON lines."""

    def __init__(self, *command):
        self.events, self.count = [], 0
        self.process = subprocess.Popen([str(c) for c in command], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.process.stdout:
            try:
                self.events.append(json.loads(line))
            except ValueError:
                print("?", line.strip(), flush=True)

    def tell(self, line):
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

    def wait(self, wanted, since=0, most=10):
        end = time.monotonic() + most
        while time.monotonic() < end:
            for e in self.events[since:]:
                if wanted(e):
                    return e
            time.sleep(0.005)
        raise RuntimeError(f"{self.process.args[0]} did not answer")

    def of(self, kind, since=0):
        return [e for e in self.events[since:] if e["e"] == kind]

    def stop(self):
        """Ours, by its own process."""
        try:
            self.process.stdin.close()
            self.process.wait(5)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


class Hands(Lines):
    def do(self, words, most=10):
        self.count += 1
        tag, since = f"t{self.count}", len(self.events)
        self.tell(f"{tag} {words}")
        return self.wait(lambda e: e["e"] == "done" and e.get("tag") == tag, since, most)


class App(Lines):
    def __init__(self, name, color, **options):
        bundle = WORK / f"Lab-{name}.app"
        if not bundle.exists():
            (bundle / "Contents/MacOS").mkdir(parents=True)
            shutil.copy(WORK / "TabApp", bundle / "Contents/MacOS/TabApp")
            (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": f"lab.features.{name}", "CFBundleName": f"Lab-{name}", "CFBundleExecutable": "TabApp", "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "NSHighResolutionCapable": True, "NSAppSleepDisabled": True}))
        super().__init__(bundle / "Contents/MacOS/TabApp", "--name", name, "--color", ",".join(map(str, color)), *(x for k, v in options.items() for x in (f"--{k}", v)))
        self.name = name
        self.ready = self.wait(lambda e: e["e"] == "ready", most=20)
        self.pid, self.ids = self.ready["pid"], {int(n): w for n, w in self.ready["windows"].items()}

    def look(self):
        since = len(self.events)
        self.tell("list")
        return self.wait(lambda e: e["e"] == "list", since)


class Chrome:
    """One window of the real browser, with a profile of its own. It says nothing itself: whether the window is there is asked of the window
    manager. All windows are of one process, as for a person."""
    process, profile = None, None

    def __init__(self, lab, ws):
        self.lab, self.ws, self.events = lab, ws, []
        self.open()

    def windows(self):
        rows = (r.split(" ", 1) for r in self.lab.cli("list-windows", "--all", "--format", "%{window-id} %{app-bundle-id}").splitlines())
        return {int(w) for w, bundle in rows if bundle.strip() == "com.google.Chrome"}

    def open(self):
        before = self.windows()
        if not Chrome.process:
            Chrome.profile = f"/tmp/lab/chromium-{time.time_ns()}"
        page = WORK / "page.html"
        page.write_text("<title>Lab</title><body style='background: rgb(60, 90, 230)'>")
        started = subprocess.Popen(
            [CHROMIUM, f"--user-data-dir={Chrome.profile}", f"--app=file://{page}", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain",
             "--password-store=basic", "--disable-sync", "--disable-component-update", "--disable-background-networking", "--window-size=700,500"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        Chrome.process = Chrome.process or started  # A later one hands its page to the first and ends
        if self.lab.until(lambda: self.windows() - before, 30) is None:
            raise RuntimeError("the browser showed no window")
        self.ids = {1: max(self.windows() - before)}
        self.lab.m.place(self.ids[1], self.ws)

    def look(self):
        return {"windows": {n: w for n, w in self.ids.items() if w in self.windows()}}

    def stop(self):
        if Chrome.process:
            Chrome.process.kill()
            Chrome.process.wait(10)
        Chrome.process = None


class Lab:
    def __init__(self, manager, tries, out):
        self.m, self.tries, self.out, self.rows, self.apps = manager, tries, out, [], []
        self.hands = Hands(WORK / "Hands")
        if not self.hands.wait(lambda e: e["e"] == "up")["tap"]:
            raise RuntimeError("macOS allows no event tap here")

    def cli(self, *words):
        return run(self.m.cli, *words)

    def app(self, name, ws=None, **options):
        app = App(name, COLORS[name], **options)
        self.apps.append(app)
        self.until(lambda: all(self.m.knows(w) for w in list(app.ids.values())[-1:]), 10)
        if ws:
            for w in app.ids.values():
                self.m.place(w, ws)
        return app

    def clear(self):
        for app in self.apps:
            app.stop()
        self.apps = []
        time.sleep(1)

    def until(self, right, most=1.5):
        """Seconds until it was so, or None."""
        start = time.monotonic()
        while time.monotonic() - start < most:
            if right():
                return time.monotonic() - start
            time.sleep(0.01)

    def focused(self):
        out = self.cli("list-windows", "--focused", "--format", "%{window-id}")
        return int(out) if out.isdigit() else None

    def key(self, code, modifiers):
        return self.hands.do(f"key {code} {modifiers}")

    def log_size(self):
        log = home / "Library/Logs/WorkspaceMenu/switches.log"
        return log.stat().st_size if log.exists() else 0

    def keep_log(self, name, since):
        """What WorkspaceMenu did in a try that went wrong: the whole log is too long to be kept."""
        time.sleep(0.5)
        with (home / "Library/Logs/WorkspaceMenu/switches.log").open("rb") as log:
            log.seek(since if since <= self.log_size() else 0)  # A new file began meanwhile
            (self.out / "wrong").mkdir(exist_ok=True)
            (self.out / "wrong" / (re.sub("[^A-Za-z0-9]+", "-", name) + ".log")).write_bytes(log.read())

    def row(self, name, tries):
        """tries: [(None or what was wrong, milliseconds or None)]"""
        wrong, times = [w for w, _ in tries if w], sorted(t for _, t in tries if t is not None)
        self.rows.append({"row": name, "tries": len(tries), "wrong": wrong, "median": times[len(times) // 2] if times else None, "longest": times[-1] if times else None})
        print(f"{'ok  ' if not wrong else 'FAIL'} {name}: {len(wrong)} of {len(tries)}" + (f", {times[len(times) // 2]:.0f} ms, longest {times[-1]:.0f}" if times else "") + "".join(f"\n       {w}" for w in wrong[:5]), flush=True)

    # ---- mouse

    def acts(self):
        return ACTS.read_text().split() if ACTS.exists() else []

    def mouse(self):
        app = self.app("a", 1)
        self.app("b", 2)
        self.cli("workspace", "1")
        self.cli("focus", "--window-id", app.ids[1])
        time.sleep(1)
        hands, home_at = self.hands, (500, 400)

        def one(steps, wanted, to_app=(), moved=None, after=0.35, stays=True, typed=()):
            """One go: the steps, then what ran, what apps heard, where the pointer is and which buttons are down."""
            ACTS.unlink(missing_ok=True)
            hands.do(f"go {home_at[0]} {home_at[1]}")
            time.sleep(0.12)  # macOS ignores the mouse for a moment after that
            start, mark, most, faults = len(hands.events), len(app.events), 0, []
            began = hands.do("state")["at"]
            for step in steps:
                if isinstance(step, (int, float)):
                    time.sleep(step)
                    continue
                last = hands.do(step)
                if step.startswith("move"):
                    most = max(most, last["most"])
            sent, ran = time.monotonic(), None
            if wanted:
                ran = self.until(lambda: len(self.acts()) >= len(wanted), 2)
            time.sleep(after)  # One too many may come later
            end = hands.do("state")
            heard = [("down " if e["down"] else "up ") + str(e["n"]) for e in hands.of("app", start)]
            if self.acts() != list(wanted):
                faults.append(f"ran {self.acts() or 'nothing'}, not {list(wanted) or 'nothing'}")
            if heard != list(to_app):
                faults.append(f"apps heard {heard or 'nothing'}, not {list(to_app) or 'nothing'}")
            # What the app itself got: a tap still hears keys that macOS then gives to a shortcut
            if (keys := [e["code"] for e in app.events[mark:] if e["e"] == "key"]) != list(typed):
                faults.append(f"apps got the keys {keys}, not {list(typed)}")
            off = max(abs(a - b) for a, b in zip(began, end["at"]))
            if stays and off > 2:
                faults.append(f"the pointer ended {off:.0f} pt away")
            if moved and most < moved:
                faults.append(f"the pointer was held: it got only {most:.0f} pt away")
            if end["hid"] or end["session"]:
                faults.append(f"buttons still down: {end['hid']} {end['session']}")
                for n in {*end["hid"], *end["session"]}:
                    hands.do(f"up {n}")
            self.farthest = max(getattr(self, "farthest", 0), most if stays else 0)
            return "; ".join(faults) or None, None if ran is None else ran * 1000

        many = lambda name, *a, times=1, **k: self.row(f"mouse: {name}", [one(*a, **k) for _ in range(self.tries * times)])
        down, up = f"down {FORWARD}", f"up {FORWARD}"
        go = lambda dx, dy, ms=8, button=FORWARD: f"move {dx} {dy} {max(abs(dx), abs(dy)) // 5} {ms} {button}"
        many("a click runs its keys once, no app hears it", [f"down {BACK}", 0.03, f"up {BACK}"], ["click"])
        many("with Command the click goes to the app", [f"down {BACK} cmd", 0.03, f"up {BACK} cmd"], [], [f"down {BACK}", f"up {BACK}"])
        many("a button that presses a key presses it once", [f"down {FIFTH}", 0.03, f"up {FIFTH}"], [], typed=[79])
        for way, (dx, dy) in {"left": (-60, 0), "down": (0, 60), "up": (0, -60), "right": (60, 0)}.items():
            many(f"held and moved {way} by 60 pt is one action, the pointer stays", [down, 0.05, go(dx, dy), 0.05, up], [way])
        many("fast, 60 pt in 24 ms", [down, f"move 60 0 6 4 {FORWARD}", up], ["right"])
        many("slow, 60 pt in 1.2 s", [down, f"move 60 0 60 20 {FORWARD}", up], ["right"])
        many("190 pt is three actions", [down, 0.05, go(190, 0), 0.05, up], ["right"] * 3)
        many("to and fro is one action", [down, 0.05, go(60, 0), go(-60, 0), 0.05, up], ["right"])
        many("three strokes in a row", [x for dx in (60, -60, 60) for x in (down, go(dx, 0, 4), up)], ["right", "left", "right"])
        many("Escape ends it without an action and reaches no app", [down, 0.08, "key 53", 0.05, go(60, 0), up], [], stays=False)
        many("a click that shakes 5 pt is a click", [down, f"move 5 0 5 8 {FORWARD}", f"move -5 0 5 8 {FORWARD}", up], ["click"])
        many("a button with directions only keeps its click", [f"down {MIDDLE}", 0.05, f"move 4 0 4 8 {MIDDLE}", 0.02, f"up {MIDDLE}"], [], [f"down {MIDDLE}", f"up {MIDDLE}"])
        many("a second button ends it, no app hears either", [down, 0.05, "down 1", 0.03, "up 1", go(60, 0), up], [], stays=False)
        locked, unlocked = "note com.apple.screenIsLocked", "note com.apple.screenIsUnlocked"
        many("the lock ends it: no action, the pointer is free, nothing stays down",
             [down, 0.08, locked, 0.15, go(60, 0), up, unlocked], [], moved=50, stays=False)
        many("and the next click works", [down, 0.08, locked, 0.1, up, unlocked, 0.3, f"down {BACK}", 0.03, f"up {BACK}"], ["click"])
        many("and the next stroke works", [down, 0.08, locked, 0.1, up, unlocked, 0.3, down, 0.05, go(-60, 0), up], ["left"])
        tries = []
        for i in range(self.tries * 2):
            before = self.m.current()
            button = BACK if i % 2 else FORWARD
            start = len(hands.events)
            hands.do(f"down {button} alt")
            time.sleep(0.03)
            hands.do(f"up {button} alt")
            other = "2" if before == "1" else "1"
            took = self.until(lambda: self.m.current() == other)
            heard = hands.of("app", start)
            tries.append((None if took is not None and not heard else f"from {before} to {self.m.current()}, apps heard {len(heard)}", took and took * 1000))
            time.sleep(0.5)
        self.row("mouse: next and previous workspace", tries)
        print(f"     the farthest the pointer got while it was held: {self.farthest:.0f} pt; the app itself heard {len(app.of('button'))} buttons", flush=True)
        # WorkspaceMenu ends in the middle of a hold: the pointer is free, and nothing stays down
        tries = []
        for _ in range(2):
            hands.do(f"go {home_at[0]} {home_at[1]}")
            time.sleep(0.12)
            hands.do(down)
            hands.do(go(30, 0))
            self.m.stop()
            most = hands.do(go(60, 0))["most"]
            hands.do(up)
            time.sleep(0.2)
            end = hands.do("state")
            tries.append((None if most > 40 and not end["hid"] and not end["session"] else f"the pointer moved {most:.0f} pt, down: {end['hid']} {end['session']}", None))
            self.m._launch()
            time.sleep(1)
        self.row("mouse: WorkspaceMenu killed in a hold", tries)

    # ---- closing after a change of tab

    def close(self):
        other = self.app("b", 1)
        for delay in (0, 100):
            for wait in (60, 300, 1000, 2500):
                first, second = [], []
                for i in range(self.tries):
                    app = self.app("a", 1, tabs=3, delay=delay)
                    self.cli("workspace", "1")
                    ids = list(app.ids.values())
                    self.cli("focus", "--window-id", ids[-1])
                    if self.until(lambda: self.focused() in ids and app.look()["active"], 5) is None:
                        first.append((f"not begun: window {self.focused()} has the focus, not one of the tabs {ids}", None))
                        self.apps.remove(app)
                        app.stop()
                        continue
                    time.sleep(1.2)
                    which = i % 3 + 1  # The one in front already, too
                    app.tell(f"select {which}")
                    start = time.monotonic()
                    app.wait(lambda e: e["e"] == "selected")
                    time.sleep(max(0, start + wait / 1000 - time.monotonic()))
                    closed = lambda: [e["n"] for e in app.of("closed")]
                    at = time.strftime("%H:%M:%S", time.gmtime()) + f".{int(time.time() % 1 * 1000):03}"  # As in switches.log
                    self.key(KEY["w"], "alt")
                    took = self.until(lambda: closed(), 3)
                    time.sleep(0.3)
                    now = app.look()
                    fault = None if closed() == [which] else f"tab {which} was in front, closed {closed() or 'none'}"
                    if not fault and not (now["active"] and now["key"] and now["key"] == now["front"]):
                        fault = f"after tab {which} the keyboard is at {now['key'] or 'no tab'}, in front {now['front']}, active {now['active']}"
                    if not closed():  # Does the key do it later?
                        focused = self.focused()
                        self.key(KEY["w"], "alt")
                        late = self.until(lambda: closed(), 3)
                        fault += f" within 3.3 s; the focus was at {'that tab' if focused == app.ids[which] else 'another tab' if focused in ids else 'another window'}; pressed again: {'closed ' + str(closed()) if late is not None else 'none'}"
                    first.append((fault and f"key at {at}: {fault}", took and took * 1000))
                    if not fault:
                        self.key(KEY["w"], "alt")
                        took = self.until(lambda: len(closed()) > 1, 3)
                        time.sleep(0.3)
                        second.append((None if closed() == [which, now["front"]] else f"tab {now['front']} was in front, closed {closed()[1:] or 'none'}", took and took * 1000))
                    if len(other.look()["windows"]) != 1:
                        first[-1] = ("the window beside it was closed", None)
                        other = self.app("b", 1)
                    self.apps.remove(app)
                    app.stop()
                    time.sleep(0.4)
                slow = f", {delay} ms per answer" if delay else ""
                self.row(f"close: {wait} ms after the tab changed{slow}", first)
                self.row(f"close: the next tab 0.3 s later, {wait} ms{slow}", second)

    # ---- Command, W and Tab in one go

    def tab(self):
        """The last window of a workspace closes, and Tab with Command still down chooses the app before it, on another workspace."""
        last, before = self.app("a", 1), self.app("b", 2)
        for between, held in ((100, 100), (200, 100), (300, 100), (450, 100), (600, 100)):
            tries = []
            for _ in range(self.tries):
                self.cli("focus", "--window-id", before.ids[1])
                time.sleep(0.5)
                ids = last.look()["windows"]
                if not ids:
                    since = len(last.events)
                    last.tell("open")
                    ids = last.wait(lambda e: e["e"] == "opened", since)["windows"]
                window = list(ids.values())[-1]
                self.until(lambda: self.m.knows(window), 5)
                self.m.place(window, 1)
                self.cli("focus", "--window-id", window)
                time.sleep(1)
                since = len(before.events)
                self.hands.do(f"command 13,48 {between} {held}")
                time.sleep(1.5)
                now, at, turns = before.look(), self.m.current(), [e["e"] for e in before.events[since:] if e["e"] in ("active", "inactive")]
                if last.look()["windows"]:
                    fault = "the window did not close"
                elif not turns:
                    fault = f"the app was never chosen; workspace {at}"
                elif not now["active"]:
                    fault = f"the app came to the front and lost it again; workspace {at}"
                else:
                    fault = None if at == "2" else f"the app is in front, but workspace {at} is shown"
                tries.append((fault, None))
            self.row(f"Cmd-W and Tab, {between} ms between, Command up {held} ms later", tries)

    # ---- displays

    def displays(self, *some):
        """[(name, x, y, width, height)], the main one first"""
        self.away()
        self.screens = subprocess.Popen([str(WORK / "displays"), *some], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        lines, info = [], None
        while line := self.screens.stdout.readline():
            lines.append(line.strip())
            if line.startswith("{"):
                info = json.loads(line)
                break
        if not info or len(info["displays"]) != len(some) + 1:
            raise RuntimeError(f"no such displays: {lines}")
        time.sleep(3)
        found = sorted(info["displays"], key=lambda d: (not d["main"], d["id"]))
        names = self.cli("list-monitors", "--format", "%{monitor-name}").splitlines()
        print("     displays:", [d["at"] for d in found], names, flush=True)
        if len(names) != len(found):
            raise RuntimeError(f"WorkspaceMenu sees {names}")
        return [d["at"] for d in found]

    def away(self):
        if screens := getattr(self, "screens", None):
            screens.stdin.close()
            try:
                screens.wait(5)
            except subprocess.TimeoutExpired:
                screens.kill()
            self.screens = None
            time.sleep(3)

    def pairs(self, *workspaces):
        """Two windows side by side in each: a b, c d, e f"""
        self.where, names = {}, iter("abcdef")
        for ws in workspaces:
            self.cli("workspace", ws)
            for name in (next(names), next(names)):
                self.where[self.app(name, ws).ids[1]] = name
                time.sleep(0.4)
            self.cli("workspace", ws)
        time.sleep(1)
        self.by = {name: w for w, name in self.where.items()}
        order = {}
        for ws in workspaces:
            order[ws] = [self.where.get(int(w)) for w in self.cli("list-windows", "--workspace", ws, "--format", "%{window-id}").split()]
        print("     windows:", order, flush=True)

    def walk(self, start, keys, wanted):
        """Each key from there on, and the window that has the focus and the keyboard after it."""
        self.cli("focus", "--window-id", self.by[start])
        self.until(lambda: self.focused() == self.by[start])
        time.sleep(1.2)  # Longer than the way back is remembered counts as a new start
        out, slowest = [], 0
        apps = {app.name: app for app in self.apps}
        for key, name in zip(keys, wanted):
            self.key(KEY[key], "alt")
            took = self.until(lambda: self.where.get(self.focused()) in tuple(name))  # Two letters: the window used last wins
            typing = took is not None and self.until(lambda: apps[self.where[self.focused()]].look()["active"])
            if took is None or typing is None:
                out.append(f"from {start} {' '.join(WAY[k] for k in keys[:len(out) + 1])}: at {self.where.get(self.focused())}, not {' or '.join(name)}" + ("" if took is None else ", without the keyboard"))
                return "; ".join(out[-1:]), None
            out.append("")
            slowest = max(slowest, took * 1000)
            time.sleep(0.15)
        return None, slowest

    def directions(self):
        some = [
            ("two side by side", ["1280x800@right"], ["1", "5"], [("a", "lllhhh", "bcdcba"), ("a", "llllh", "bcddc"), ("d", "hhhhl", "cbaab")]),
            ("three in a row", ["1280x800@right", "1024x768@left"], ["1", "5", "7"], [("e", "lllllhhhhh", "fabcddcbaf"[:5] + "cbafe"), ("a", "hhhl", "feef"), ("b", "lhlh", "cbcb")]),
            ("one above", ["1280x800@above"], ["1", "5"], [("b", "kj", "db"), ("c", "jk", "ac"), ("a", "l", "b"), ("c", "lh", "dc")]),
            ("two above a wide one", ["1280x800@right", "2560x1080@below"], ["1", "5", "7"], [("d", "jk", "fd"), ("a", "lll", "bcd"), ("e", "kj", ("ab", "e")), ("e", "l", "f")]),
        ]
        for name, screens, workspaces, walks in some:
            try:
                self.displays(*screens)
                self.pairs(*workspaces)
                for start, keys, wanted in walks:
                    self.row(f"directions, {name}: from {start} {' '.join(WAY[k] for k in keys)}", [self.walk(start, keys, wanted) for _ in range(self.tries)])
                if name == "two side by side":
                    tries = []
                    for _ in range(self.tries):  # A window goes over the shared edge and back
                        self.cli("focus", "--window-id", self.by["b"])
                        time.sleep(1.2)
                        place = lambda: self.cli("list-windows", "--focused", "--format", "%{window-id} %{workspace}")
                        self.key(KEY["l"], "alt+shift")
                        there = self.until(lambda: place() == f"{self.by['b']} 5")
                        time.sleep(0.5)
                        self.key(KEY["h"], "alt+shift")
                        back = there is not None and self.until(lambda: place() == f"{self.by['b']} 1")
                        tries.append((None if there is not None and back is not None else f"{'back' if there is not None else 'there'}: {place()} (window b is {self.by['b']})", there and there * 1000))
                        time.sleep(0.5)
                    self.row(f"directions, {name}: a window over the edge and back", tries)
            except Exception as e:
                traceback.print_exc()
                self.row(f"directions, {name}", [(f"the part itself failed: {e}", None)])
            self.clear()
        self.away()

    # ---- close must not reach a window that somebody else has open

    def dialogs(self):
        """A file dialog of a quick and of a slow app is in front: close may close it or nothing, never a window below it."""
        for delay in (0, 100):
            a = self.app("a", 1, windows=3, delay=delay)
            for kind in ("open", "save", "sheet"):
                rows = []
                for i in range(max(6, self.tries // 2)):
                    while len(a.look()["windows"]) < 3:
                        a.tell("open")
                        time.sleep(0.5)
                    windows = a.look()["windows"]
                    front = list(windows.values())[i % len(windows)]
                    self.until(lambda: self.m.knows(front), 5)
                    self.cli("focus", "--window-id", front)
                    time.sleep(1)
                    since, wait = len(a.events), (0.3, 0.6, 1, 2)[i % 4]
                    a.tell(f"panel {kind}")
                    panel = a.wait(lambda e: e["e"] == "panel", since)["n"]
                    if self.until(lambda: panel in self.hands.do("front")["windows"], 5) is None:
                        rows.append(("the dialog did not show", None))
                        continue
                    time.sleep(wait)
                    at = time.strftime("%H:%M:%S", time.gmtime()) + f".{int(time.time() % 1 * 1000):03}"
                    since, logged = len(a.events), self.log_size()
                    presses = [self.hands.do(f"press {KEY['w']} alt")]
                    time.sleep((0.1, 0.35, 0.6)[i % 3])
                    presses.append(self.hands.do(f"press {KEY['w']} alt"))
                    time.sleep(2 if delay else 1.2)
                    up = [panel in p["before"] for p in presses]
                    # A press after the dialog has gone may close the window that is in front then, one at most
                    asked = [e["n"] for e in a.of("asked", since)]
                    most = len([u for u in up if not u])
                    if len(asked) > most:
                        self.keep_log(f"dialog {kind} {delay} {i}", logged)
                    rows.append((f"{at}, {wait * 1000:.0f} ms after the dialog came: windows {asked} were told to close, the dialog was there at the presses: {up}" if len(asked) > most else None, None))
                    a.tell("endpanel")
                    time.sleep(0.5)
                self.row(f"close with a file dialog in front, {kind}" + (f", {delay} ms per answer" if delay else ""), rows)
            self.clear()

    def clicked(self):
        """Nothing but a click on a window of the other display, to see what the rows of clicks are worth on this macOS."""
        self.displays("1280x800@right")
        c, a = self.app("c", "3"), self.app("a", "5")
        rows = []
        for held, moved in ((0, False), (0.05, False), (0, True), (0.05, True)):  # Put there in one jump, or moved there at the end as by a hand
            for _ in range(min(self.tries, 8)):
                self.cli("focus", "--window-id", c.ids[1])
                self.cli("focus", "--window-id", a.ids[1])
                time.sleep(1)
                since = len(c.events)
                self.hands.do("go 940 560" if moved else "go 960 560")
                if moved:
                    self.hands.do("move 20 0 5 10")
                time.sleep(0.2)
                self.hands.do("down 0")
                time.sleep(held)
                self.hands.do("up 0")
                time.sleep(1.2)
                got = [e["e"] for e in c.events[since:]]
                at = self.focused()
                fault = None if at == c.ids[1] else f"window {at} has the focus; the clicked app said {got}, its window is at {c.look()['frames']}, active {c.look()['active']}"
                rows.append((fault, None))
            self.row(f"a click alone on a window of the other display, held {held * 1000:.0f} ms, the pointer {'moved' if moved else 'jumped'} there", rows)
            rows = []
        self.clear()
        self.away()

    # ---- close, with the real browser

    def browser(self):
        """The steps of 26 December, 04:40, with the browser's own windows of three tabs each. For every press the window server says what was
        in front right before it. Only that window may close. A press while the one before is still at it closes nothing, by design."""
        run("defaults", "write", "com.apple.dock", "autohide", "-bool", "false")
        run("killall", "Dock")
        self.displays("1280x800@right")
        profile, urls = f"/tmp/lab/chromium-{time.time_ns()}", []
        for n in range(3):
            page = WORK / f"tab{n + 1}.html"
            page.write_text(f"<title>Lab {n + 1}</title><body style='background: rgb(60, {90 + 60 * n}, 230)'>")
            urls.append(f"file://{page}")
        words = [CHROMIUM, f"--user-data-dir={profile}", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--password-store=basic",
                 "--disable-sync", "--disable-component-update", "--disable-background-networking", "--window-size=700,500", "--new-window", *urls]

        def listed():
            """{window: (bundle, workspace)}"""
            rows = (r.split("|") for r in self.cli("list-windows", "--all", "--format", "%{window-id}|%{app-bundle-id}|%{workspace}").splitlines())
            return {int(w): (b, ws) for w, b, ws in rows}
        of_browser = lambda: {w for w, (b, _) in listed().items() if b == "com.google.Chrome"}
        process = None

        def more(n, ws):
            nonlocal process
            before = of_browser()
            for _ in range(n):
                started = subprocess.Popen(words, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if not process:  # The later ones hand their pages to the first and end
                    process = started
                    self.until(of_browser, 40)
            if self.until(lambda: len(of_browser() - before) >= n, 25) is None:
                raise RuntimeError(f"the browser showed {len(of_browser() - before)} windows of {n}")
            new = of_browser() - before
            time.sleep(0.5)
            for w in new:
                self.m.place(w, ws)
            return new

        raw, counted = [], {}
        try:
            around = {"c": more(1, "3").pop(), "d": more(1, "4").pop()}
            f = self.app("f", "5", top=1)  # A window kept on top
            b, e = self.app("b", "5", windows=3), self.app("e", "6", windows=2)
            there = lambda: set(listed()) & set(self.hands.do("windows")["windows"])
            gaps, waits = (0.1, 0.15, 0.2, 0.27, 0.35, 0.45, 0.6), (0.03, 0.06, 0.1, 0.2, 0.3, 0.6)
            for kind in ("twice", "after a tab change", "after a click in the Dock", "after Cmd-Tab", "with a file dialog", "twice, a click in the Dock and twice more",
                         "leaving a window kept on top with Cmd-Tab", "under a note and a window kept on top"):
                if not any(word in kind for word in self.kinds or [""]):
                    continue
                if kind.startswith("under"):
                    f.tell("note 2300 300")  # Over the windows of workspace 5
                    around |= {"f": f.ids[1], "note": f.wait(lambda x: x["e"] == "note")["n"]}
                four, leaves = kind.startswith("twice,"), kind.startswith("leaving")
                if leaves:  # It has the keyboard first, and stays over everything when the browser gets it
                    around["f"] = f.ids[1]
                n = dict.fromkeys(COUNTS, 0)
                other, idle, broken = [], {1: [], 2: [], 3: [], 4: []}, 0
                while n["tries"] < self.tries and broken < 10:
                    i = n["tries"]
                    try:
                        now = listed()
                        mine = [w for w, (bundle, ws) in now.items() if bundle == "com.google.Chrome" and w not in around.values()]
                        if len(mine) < 3:
                            mine += more(4, "5")
                        for app, ws, least in ((b, "5", 2), (e, "6", 1)):
                            while len(app.look()["windows"]) < least:
                                since = len(app.events)
                                app.tell("open")
                                app.wait(lambda x: x["e"] == "opened", since)
                                w = max(app.look()["windows"].values())
                                self.until(lambda: self.m.knows(w), 5)
                                self.m.place(w, ws)
                        # Whose window is in front before, and which app is chosen
                        turn = i % 4  # From the browser to b on the same workspace, to e on another one, and from those to the browser
                        first = mine[i % len(mine)] if kind in ("twice", "after a tab change", "with a file dialog") or kind.startswith("under") or turn < 2 else list((b if turn == 2 else e).look()["windows"].values())[0]
                        app = b if turn in (0, 2) else e
                        if leaves:
                            first = f.ids[1]
                        self.cli("focus", "--window-id", around["c"])
                        if leaves:
                            self.cli("focus", "--window-id", mine[0])
                            time.sleep(0.5)
                        elif four or kind in ("after Cmd-Tab", "after a click in the Dock"):  # Cmd-Tab takes the app used before, and the Dock the window of it used last
                            self.cli("focus", "--window-id", list(app.look()["windows"].values())[0] if turn < 2 else mine[0])
                            time.sleep(0.5)
                        self.cli("focus", "--window-id", first)
                        front = lambda some: next((w for w in some if w in known), None)
                        known = set(listed())
                        if self.until(lambda: (leaves or front(self.hands.do("front")["windows"]) == first) and self.focused() == first, 5) is None:
                            raise RuntimeError(f"window {first} did not come to the front")
                        time.sleep(0.7)
                        before = there()
                        wait, gap = (0.03, 0.3)[i % 2] if leaves else waits[i % len(waits)], gaps[i % len(gaps)]
                        presses = []

                        def press_twice():
                            one = self.hands.do(f"press {KEY['w']} alt")
                            time.sleep(max(0, one["pressed"] + gap - one["t"]))
                            presses.extend((one, self.hands.do(f"press {KEY['w']} alt")))
                        since = self.log_size()
                        if four:
                            press_twice()
                        if kind == "after a tab change":
                            self.key((18, 19, 20)[i % 3], "cmd")
                        elif four or kind == "after a click in the Dock":
                            name = "Google Chrome" if turn >= 2 else f"Lab-{app.name}"
                            icon = self.hands.do(f"dock {name}")["icon"]
                            if not icon:
                                raise RuntimeError(f"no icon of {name} in the Dock")
                            self.hands.do(f"go {icon[0]:.0f} {icon[1]:.0f}")
                            time.sleep(0.1)
                            self.hands.do("down 0")
                            self.hands.do("up 0")
                        elif kind == "with a file dialog":  # Open or Save as
                            self.key(*((31, "cmd") if i % 2 else (1, "cmd")))
                            wait = (0.1, 0.3, 0.6, 1, 1.5, 2)[i % 6]
                        elif leaves or kind == "after Cmd-Tab":
                            self.hands.do("command 48 0 60")
                        if kind != "twice" and not kind.startswith("under"):
                            time.sleep(wait)
                        at = time.strftime("%H:%M:%S", time.gmtime()) + f".{int(time.time() % 1 * 1000):03}"
                        press_twice()
                        self.until(lambda: len(before - there()) >= len(presses), 1.6)
                        time.sleep(0.3)
                        gone = before - there()
                        if kind == "with a file dialog":
                            self.key(53, "")
                            time.sleep(0.4)
                    except (RuntimeError, IndexError) as error:
                        broken += 1
                        print(f"     a try that broke off: {error}", flush=True)
                        continue
                    # The Dock can bring the browser's window on the other display, which is then in front for the person, too
                    brought = (four or kind == "after a click in the Dock") and turn >= 2
                    some, wrong, nothing = judge(presses, gone, known, set(around.values()), brought, kind == "with a file dialog")
                    n = {what: n[what] + some[what] for what in n}
                    one, two = presses[-2:]
                    real = two["pressed"] - one["pressed"]
                    when = f"{at}, " + ("" if kind == "twice" or kind.startswith("under") else f"{wait * 1000:.0f} ms after it, ") + f"{real * 1000:.0f} ms between"
                    fault = f"{when}: closed {sorted(wrong)}, in front {', then '.join(str(front(p['before'])) for p in presses)}" if wrong else None
                    if fault:
                        self.keep_log(f"{kind}-{i}", since)
                        print(f"     WRONG {kind}, try {i}: {fault}; around {around}", flush=True)
                    other.append((fault, None))
                    windows = listed()
                    for number in range(1, len(presses) + 1):
                        x = next((x for k, x in nothing if k == number), None)
                        idle[number].append((x and f"{when}: window {x} ({now_name(windows, x)}) was in front", None))
                    raw.append({"kind": kind, "try": i, "at": at, "wait": wait, "gap": real, "one": one, "two": two, "presses": presses, "gone": sorted(gone), "known": sorted(known), "wrong": sorted(wrong), "nothing": nothing, "around": dict(around)})
                    if around.get("f") in gone or around.get("note") in gone:
                        print("     the note or the window kept on top is gone, so this kind ends here", flush=True)
                        break
                    for name, ws in (("c", "3"), ("d", "4")):
                        if around[name] in gone:
                            around[name] = more(1, ws).pop()
                counted[kind] = n
                print(f"     {kind}: {n}", flush=True)
                self.row(f"real browser, close {kind}: a window that was not in front closed", other or [("no try worked", None)])
                for number, name in enumerate(NTH[:4 if four else 2], 1):
                    self.row(f"real browser, close {kind}: the {name} press closed nothing", idle[number] or [("no try worked", None)])
                (self.out / "browser.json").write_text(json.dumps({"counted": counted, "raw": raw}))  # Now, in case the run is ended
        finally:
            (self.out / "browser.json").write_text(json.dumps({"counted": counted, "raw": raw}))
            if process:
                process.kill()
                process.wait(10)
            run("defaults", "write", "com.apple.dock", "autohide", "-bool", "true")
            run("killall", "Dock")
        self.clear()
        self.away()

    def clicks(self):
        self.bystander(steps=False, clicks=True)

    def chrome(self):
        self.bystander(browser=True, clicks=True)

    def bystander(self, browser=False, steps=True, clicks=False):
        """The steps of 26 December, 04:40, after which a window of the owner was gone. c is alone on workspace 3, in view on the main
        display, and had the focus before; d is on a hidden workspace, e on the one the test uses, out of view meanwhile."""
        kind = "browser windows" if browser else "bystanders"
        self.displays("1280x800@right")
        others = {}
        for name, ws in (("c", "3"), ("d", "4"), ("e", "5")):
            others[name] = Chrome(self, ws) if browser else self.app(name, ws)
            if browser:
                self.apps.append(others[name])
        time.sleep(1)
        rows = {}

        def stamp():
            return time.strftime("%H:%M:%S", time.gmtime()) + f".{int(time.time() % 1 * 1000):03}"

        def spared(row, fault=None, but=None):
            """Nothing of the others has closed, been asked to or got a key. but: the one that was meant to close"""
            faults = [fault] if fault else []
            for name, app in others.items():
                mark = getattr(app, "mark", 0)
                app.mark = len(app.events)
                bad = [(e["e"], e.get("n", e.get("code"))) for e in app.events[mark:app.mark] if e["e"] in ("asked", "closed", "key")]
                there = app.look()["windows"]
                if browser and not there:
                    bad = ["its window is gone"]
                if bad and name != but:
                    faults.append(f"BYSTANDER {name}: {bad}, before {stamp()}")
                if not there and browser:
                    app.open()
                elif not there:
                    since = len(app.events)
                    app.tell("open")
                    ids = app.wait(lambda e: e["e"] == "opened", since)["windows"]
                    app.ids = {1: list(ids.values())[-1]}
                    self.until(lambda: self.m.knows(app.ids[1]), 5)
                    self.m.place(app.ids[1], {"c": 3, "d": 4, "e": 5}[name])
            rows.setdefault(row, []).append(("; ".join(faults) or None, None))

        def begin():
            self.cli("workspace", "5")
            self.cli("focus", "--window-id", others["c"].ids[1])
            time.sleep(0.6)
            self.key(22, "alt")  # Workspace 6, empty, on the other display
            self.until(lambda: self.m.current() == "6")
            time.sleep(0.6)

        def new(name, **options):
            app = App(name, COLORS[name], **options)
            self.apps.append(app)
            ids = set(app.ids.values())
            if self.until(lambda: self.focused() in ids, 6) is None:
                raise RuntimeError(f"{name} did not get the focus, window {self.focused()} has it")
            return app

        def end(*some):
            """As the test on the owner's Mac did: SIGTERM, all at once"""
            for app in some:
                app.process.terminate()
            for app in some:
                app.process.wait(5)
                self.apps.remove(app)

        closed = lambda app: [e["n"] for e in app.of("closed")]
        w = lambda: self.key(KEY["w"], "alt")
        seconds = {}
        for i in range(self.tries if steps else 0):
            try:
                begin()
                b, a = new("b"), None
                a = new("a", tabs=3, closing=300)
                time.sleep(0.5)
                w()
                time.sleep(0.08)
                at = stamp()
                w()
                time.sleep(2.5)
                what = f"tabs {closed(a)}, b {closed(b)}"
                seconds[what] = seconds.get(what, 0) + 1
                spared("3: close in a slow app and again 80 ms later", None if closed(a)[:1] == [3] and not closed(b) else f"second key at {at}: {what}")
                end(a, b)
                time.sleep(3)
                spared("the two apps were killed, workspace 6 empty for 3 s")
                a = new("a", tabs=4, closing=100)
                a.tell("select 1")
                time.sleep(0.3)
                w()
                time.sleep(1.5)
                spared("4: close 300 ms after a change of tab", None if closed(a) == [1] else f"closed {closed(a)}")
                end(a)
                time.sleep(1)
                a = new("a", windows=3)
                time.sleep(0.5)
                w()
                time.sleep(0.35)
                w()
                time.sleep(1.5)
                spared("5: three windows, close and again 350 ms later", None if len(closed(a)) == 2 else f"closed {closed(a)}")
                end(a)
            except Exception as e:
                spared("a round that broke off", str(e))
                end(*[x for x in self.apps if x not in others.values()])
            time.sleep(0.5)
        if steps:
            print("     what the two keys of step 3 closed:", seconds, flush=True)
        # Keys at the moments in which there is no window of the workspace in front to close
        for name, wait in (("the moment the app is killed", 0), ("30 ms after it was killed", 0.03), ("150 ms after it was killed", 0.15), ("1 s after it was killed", 1)):
            for i in range(max(5, self.tries // 3) if steps else 0):
                try:
                    begin()
                    a = new("a", closing=300 if i % 2 else 0)
                    time.sleep(0.4)
                    a.process.terminate()
                    time.sleep(wait)
                    w()
                    time.sleep(0.08)
                    w()
                    time.sleep(1.2)
                    end(a)
                    spared(f"close twice, {name}: nothing else closes")
                except Exception as e:
                    spared("a round that broke off", str(e))
                    end(*[x for x in self.apps if x not in others.values()])
        for i in range(max(5, self.tries // 3) if steps else 0):
            try:
                begin()
                a = new("a", closing=300)
                time.sleep(0.4)
                for _ in range(4):  # The only window: from the second key on the workspace is empty
                    w()
                    time.sleep(0.08 if i % 2 else 0.25)
                time.sleep(1.2)
                end(a)
                spared("close four times on the only window: nothing else closes")
            except Exception as e:
                spared("a round that broke off", str(e))
                end(*[x for x in self.apps if x not in others.values()])
        # A click on c, which is on the other display, while the window that was in front may still be closing; then no key, or one more
        for wait in (0.03, 0.15, 0.4) if clicks else ():
            for gap in (None, 0.03, 0.1, 0.3, 1):
                what = f"close, a click on a window of the other display {wait * 1000:.0f} ms later, " + ("no more keys" if gap is None else f"close again {gap * 1000:.0f} ms after it")
                got = {}
                for i in range(max(5, self.tries // 5)):
                    try:
                        begin()
                        a = new("a", tabs=3, closing=300 if i % 2 else 0)
                        time.sleep(0.5)
                        self.hands.do("go 940 560")
                        self.hands.do("move 20 0 5 10")  # A jump alone moves nothing for macOS 26: clicks after it gave no focus
                        time.sleep(0.2)
                        at = stamp()
                        w()
                        time.sleep(wait)
                        self.hands.do("down 0")
                        self.hands.do("up 0")
                        if gap is not None:
                            time.sleep(gap)
                            w()
                        time.sleep(1.8)
                        gone = not others["c"].look()["windows"]
                        result = f"tabs {closed(a)}" + (", the clicked window" if gone else "")
                        got[result] = got.get(result, 0) + 1
                        # Right after the click either may be in front still. From 300 ms on it is the clicked one.
                        right = [([3], False)] if gap is None else [([3], True)] if gap >= 0.3 else [([3], True), ([3, 2], False)]
                        fault = None if (closed(a), gone) in right else f"first key at {at}: closed {result}"
                        if not fault and gap is None and self.focused() != others["c"].ids[1]:
                            fault = f"first key at {at}: the click did not give the window the focus, {self.focused()} has it"
                        end(a)
                        spared(what, fault, None if gap is None else "c")
                    except Exception as e:
                        spared("a round that broke off", str(e))
                        end(*[x for x in self.apps if x not in others.values()])
                print(f"     {what}: {got}", flush=True)
        for name, tries in rows.items():
            self.row(f"{kind}: {name}", tries)
        self.clear()
        self.away()

    # ---- a scrolling row beside another display

    def edge(self):
        for side in ("right", "left"):
            eyes = None
            try:
                screens = self.displays(f"1280x800@{side}")
                row, quiet = self.app("a", 1, windows=5), self.app("b", 5)
                self.cli("workspace", "5")
                self.cli("workspace", "1")
                self.cli("arrange", "--workspace", "1", "scrolling")
                time.sleep(2)
                eyes = Lines(WORK / "GateTool", "order")
                eyes.tell(f"wm {run('pgrep', '-x', 'WorkspaceMenu').split()[0]}")
                eyes.tell(f"own {row.pid} {quiet.pid}")
                for d in screens:
                    eyes.tell("display " + " ".join(map(str, d)))
                x, y, w, h = map(int, screens[1])
                # The other display's own side of the edge, from top to bottom, and its corners
                at = [(i if side == "right" else w - 1 - i, int(h * part)) for i in (0, 1, 4, 9, 30, 200) for part in (0.06, 0.3, 0.6, 0.9, 0.995)]
                eyes.tell("points 1 " + " ".join(f"{px},{py}" for px, py in at))
                main = list(map(int, screens[0]))
                eyes.tell("points 0 " + " ".join(f"{int(main[2] * part)},{int(main[3] / 2)}" for part in (0.1, 0.3, 0.5, 0.7, 0.9)))
                eyes.tell("eyes")
                eyes.wait(lambda e: e["e"] == "eyes" and e["ok"] and e["d"] == 1, most=20)
                near = lambda c, name: bool(c) and max(abs(p - q) for p, q in zip(c, COLORS[name])) < 45
                time.sleep(1)
                for what, keys, modifiers in (("focus along the row", "hhhhllll", "alt"), ("a window moved along the row", "hhll", "alt+shift")):
                    tries = []
                    self.cli("focus", "--window-id", row.ids[5])
                    self.cli("arrange", "--workspace", "1", "last-column")  # Five columns, so no step leaves the row
                    time.sleep(1)
                    blind = 0
                    for _ in range(self.tries):
                        since = len(eyes.events)
                        for key in keys:
                            self.key(KEY[key], modifiers)
                            time.sleep(0.45)
                        seen = [e for e in eyes.of("seen", since) if e["d"] == 1]
                        own = [e for e in eyes.of("seen", since) if e["d"] == 0]
                        strange = [(e["t"], [at[i] for i, c in enumerate(e["c"]) if near(c, "a")]) for e in seen]
                        strange = [(t, some) for t, some in strange if some]
                        fault = None
                        if strange:
                            ends = [next((e["t"] for e in seen if e["t"] > t), None) for t, _ in strange]
                            long = [round((end - t) * 1000) for (t, _), end in zip(strange, ends) if end]
                            fault = f"the row was seen on the other display {len(strange)} times, for {long} ms, first at {strange[0][1][:4]}"
                        if not fault and not own:  # macOS stopped the pictures for a while
                            blind += 1
                            continue
                        if self.cli("list-windows", "--workspace", "5", "--format", "%{window-id}").split() != [str(quiet.ids[1])]:
                            fault = "a window of the row went to the other display"
                        tries.append((fault, None))
                    self.row(f"edge, other display on the {side}: {what}", tries or [("no try could be seen", None)])
                    if blind:
                        print(f"     {blind} tries left out, macOS gave no pictures", flush=True)
                first = [e["c"] for e in eyes.of("seen") if e["d"] == 1][:1]
                print("     the other display at rest:", first, flush=True)
            except Exception as e:
                traceback.print_exc()
                self.row(f"edge, other display on the {side}", [(f"the part itself failed: {e}", None)])
            if eyes:
                (self.out / f"edge-{side}.json").write_text(json.dumps(eyes.events))
                eyes.tell("quit")
                eyes.stop()
            self.cli("arrange", "--workspace", "1", "free")
            self.clear()
        self.away()


def now_name(windows, w):
    return windows.get(w, ("gone by now",))[0]


def compile_all():
    WORK.mkdir(parents=True, exist_ok=True)
    swift = lambda source: ["swiftc", "-swift-version", "5", "-O", "-suppress-warnings", str(source), "-o", str(WORK / source.stem)]
    jobs = [subprocess.Popen(swift(source)) for source in (here / "TabApp.swift", here / "Hands.swift", here / "local/GateTool.swift")]
    jobs.append(subprocess.Popen(["clang", "-fobjc-arc", "-w", "-framework", "AppKit", str(here / "probe/displays.m"), "-o", str(WORK / "displays")]))
    if any([j.wait() for j in jobs]):
        sys.exit("The programs did not compile")


def prepare(m, build, style):
    m.install(build)
    (home / ".config/aerospace/aerospace.toml").write_text((here / "hosted.toml").read_text() + MORE)
    run("defaults", "write", m.id, "workspaceMenu.mouseSideButtons", "custom", check=True)
    run("defaults", "write", m.id, "workspaceMenu.mouseButtons", "-data", json.dumps(BUTTONS).encode().hex(), check=True)
    run("defaults", "write", m.id, "workspaceMenu.switchStyle", style, check=True)
    run("defaults", "write", m.id, "switchLog", "-bool", "YES", check=True)
    m._launch()


def write(out, name, title, rows):
    macos, ms = run("sw_vers", "-productVersion"), lambda v: "" if v is None else f"{v:.0f} ms"
    (out / f"{name}.json").write_text(json.dumps({"title": title, "macOS": macos, "rows": rows}))
    (out / f"{name}.md").write_text("\n".join([
        f"# {title} on macOS {macos}", "", "| Case | Wrong | Median | Longest |", "| --- | --- | --- | --- |",
        *(f"| {r['row']} | {len(r['wrong'])} of {r['tries']} | {ms(r['median'])} | {ms(r['longest'])} |" for r in rows), "",
        *(f"- {r['row']}: {w}" for r in rows for w in r["wrong"][:5]), ""]))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--candidate", required=True)
    a.add_argument("--also", nargs="+", default=[], help="Builds to compare it with")
    a.add_argument("--parts", nargs="+", default=PARTS)
    a.add_argument("--tries", type=int, default=10)
    a.add_argument("--kinds", nargs="+", help="Of the part browser: only those with one of these words in their name, for example Dock")
    a.add_argument("--styles", nargs="+", default=["slide"])
    a.add_argument("--out", type=pathlib.Path, required=True)
    a = a.parse_args()
    m = WorkspaceMenu()  # Refuses to run on any other Mac
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    compile_all()
    runs = [(*x.split("=", 1), style) for style in a.styles for x in (*a.also, a.candidate)]
    bad = [one(m, a, label, build, style, out if len(runs) == 1 else out / f"{label}-{style}") for label, build, style in runs]
    if len(runs) > 1:
        (out / "features.md").write_text("\n".join((out / f"{label}-{style}/features.md").read_text() for label, _, style in runs))
    sys.exit(any(bad))


def one(m, a, label, build, style, out):
    """Whether anything was wrong"""
    print(f"\n#### {label}, {style}", flush=True)
    out.mkdir(parents=True, exist_ok=True)
    logs = home / "Library/Logs/WorkspaceMenu"
    shutil.rmtree(logs, ignore_errors=True)
    lab, rows = None, []
    try:
        prepare(m, build, style)
        lab = Lab(m, a.tries, out)
        lab.kinds = a.kinds
        rows = lab.rows
        for part in a.parts:
            print(f"\n== {part}", flush=True)
            try:
                getattr(lab, part)()
            except Exception as e:
                traceback.print_exc()
                lab.row(part, [(f"the part itself failed: {e}", None)])
            lab.clear()
    except Exception as e:
        traceback.print_exc()
        rows = rows + [{"row": "the run itself", "tries": 1, "wrong": [str(e)], "median": None, "longest": None}]
    finally:
        if lab:
            lab.away()
            (out / "hands.json").write_text(json.dumps(lab.hands.events))
            lab.hands.stop()
        if logs.exists():
            shutil.copytree(logs, out / "log", dirs_exist_ok=True)
        write(out, "features", f"Mouse, directions, close and shared edges: {label}, {style}", rows)
        m.stop()
    return any(r["wrong"] for r in rows)


if __name__ == "__main__":
    main()
