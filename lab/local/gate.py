"""The switching checks on a Mac in use. gate.sh starts this; README.md here says what it does and does not touch."""
import json, os, pathlib, plistlib, signal, subprocess, sys, threading, time, tomllib, traceback

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import analyse, judge
from make_apps import bundle, compile_all

BUILD, RESULTS, EVENTS = here / "build", here / "results", here / "build/events"
TOOL = BUILD / "GateTool"
IDLE = float(os.environ.get("GATE_IDLE", 30))  # Seconds without a key, click or scroll before it starts
CODES = {"1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "10": 29, "S": 1}
PARTS = ["switch", "burst", "keys", "move", "load", "energy", "life", "strip", "daily"]
ONE_DISPLAY = ["behind", "daily1", "daily2", "daily3"]  # `daily` on that display only
KEYS = {**{k.lower(): v for k, v in CODES.items()}, "0": 29, "h": 4, "j": 38, "k": 40, "l": 37, "minus": 27, "equal": 24, "left": 123, "right": 124, "down": 125, "up": 126}
# Colours are far apart and none is dark: black is where none of these apps is.
APPS = {
    "plain": ({}, (60, 90, 230)),
    "chat": ({"assist": True, "delay": 3, "size_delay": 17, "min_width": 620}, (230, 50, 50)),
    "mate": ({}, (40, 190, 80)),
    "web": ({"assist": True, "delay": 1, "size_delay": 8, "min_width": 500}, (230, 210, 40)),
    "narrow": ({"min_width": 900}, (200, 60, 210)),
    "slider": ({"assist": True}, (60, 210, 220)),
    "extra": ({}, (240, 130, 60)),  # Only opened by `switch`, `move`, `strip` and `daily`, to be closed again
}
SETS = [["plain"], ["chat", "mate"], ["web", "narrow"], ["slider"]]
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)


class Stop(Exception):
    pass


class Tries(list):
    """What was wrong per try, and when that was seen, so a fault can be found in the recording and in the app's log."""

    def __init__(self, *some):
        super().__init__(*some)
        self.times = [clock()] * len(self)

    def append(self, faults):
        super().append(faults)
        self.times.append(clock())


SOURCES = {"LabApp": here.parent / "LabApp.swift", "GateTool": here / "GateTool.swift"}


def build():
    compile_all(SOURCES, BUILD)
    for name, (k, color) in APPS.items():
        bundle(BUILD, name, k, color, "lab.gate", {"LabEvents": str(EVENTS)})
    print(f"Built in {BUILD}")


def gate_name(pid):
    """The program of a process, for a note about who came to the front."""
    return subprocess.run(["ps", "-p", str(pid or 0), "-o", "comm="], capture_output=True, text=True).stdout.strip() or "unknown"


TRIES = 50


class Tool:
    """The recorder. Everything that waits goes through here, so a person's touch stops the run at once."""

    def __init__(self):
        self.events, self.rects, self.on, self.owners, self.changed, self.stopped = [], {}, {}, {}, 0, None
        self.armed, self.count, self.front, self.top = True, 0, None, None
        self.tracked, self.lock, self.over = set(), threading.Lock(), {}
        start = lambda mode: subprocess.Popen([str(TOOL), mode], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, start_new_session=True)
        self.process, self.second = start("record"), start("order")
        for process in (self.process, self.second):
            threading.Thread(target=self._read, args=(process,), daemon=True).start()

    def _read(self, process):
        for line in process.stdout:
            with self.lock:
                self.take(json.loads(line))
        self.stopped = self.stopped or "the recorder ended"

    def take(self, e):
        kind = e["e"]
        if kind == "win":
            for w, v in e["w"].items():
                v[5] = self.on.get(int(w), 1)
        elif kind == "on":  # From the other process: which of the tracked windows are on screen
            self.on |= {int(w): v for w, v in e["w"].items()}
            e = {**e, "e": "win", "gone": [], "w": {w: [0, *self.rects[int(w)], v] for w, v in e["w"].items() if int(w) in self.rects}}
        self.events.append(e)
        if e["e"] == "win":
            self.changed = e["t"]
            for w in e["gone"]:
                self.rects.pop(w, None)
            for w, v in e["w"].items():
                self.rects[int(w)] = v[1:5]
        elif kind == "front":
            self.changed, self.front = e["t"], e["pid"]
        elif kind == "top":
            self.changed, self.top = e["t"], e["w"]
        elif kind == "cover":  # Its `w` is the cover itself, never the window on top
            self.changed = e["t"]
            if not e["on"]:
                self.over.pop((e["d"], e["w"]), None)
            elif e.get("name") and e["name"] != judge.AT_REST:
                self.over[e["d"], e["w"]] = e["name"]
        elif kind in ("person", "locked", "wm gone", "refused") and not self.stopped:
            self.stopped = {"person": "somebody touched the Mac", "locked": "the screen is locked", "wm gone": "WorkspaceMenu ended",
                            "refused": f"an input was refused: {e.get('why')}"}[kind]

    def track(self, windows):
        """Only these are looked at, so nobody else's changing window keeps a step from ending."""
        self.tracked = set(windows)
        self.tell("track " + " ".join(map(str, sorted(self.tracked))))

    def both(self, line):
        for process in (self.process, self.second):
            process.stdin.write(line + "\n")
            process.stdin.flush()

    def check(self):
        if self.armed and self.stopped:
            raise Stop(self.stopped)

    def sleep(self, seconds):
        end = clock() + seconds
        while clock() < end:
            self.check()
            time.sleep(min(0.02, max(0, end - clock())))
        self.check()

    def tell(self, line):
        self.check()
        word = line.split(None, 1)[0]
        if word in ("track", "wm", "own", "display", "rest"):
            return self.both(line)
        process = self.second if word in ("eyes", "blind", "points") else self.process  # Pictures are for one of them only
        process.stdin.write(line + "\n")
        process.stdin.flush()

    def tag(self):
        self.count += 1
        return str(self.count)

    def when(self, kind, tag, most=4):
        end = clock() + most
        while clock() < end:
            self.check()
            for e in reversed(self.events[-400:]):
                if e["e"] == kind and e.get("tag") == tag:
                    return e
            time.sleep(0.002)
        raise Stop(f"the recorder never said {kind} for step {tag}")

    def quiet(self, start, least, still, most=4.0, arrived=lambda: True):
        """Until `arrived`, no blur is up and nothing has moved for `still` seconds, at least `least` and at most `most` after `start`."""
        while clock() - start < most:
            self.check()
            if clock() - start > least and clock() - max(self.changed, start) > still and not self.over and arrived():
                break
            time.sleep(0.005)
        return clock()


class Gate:
    def __init__(self, label, parts):
        self.label, self.parts, self.done = label, parts, []
        self.out = RESULTS / label / time.strftime("%Y%m%d-%H%M%S")
        self.tool, self.pids, self.windows, self.helpers = None, {}, {}, []
        self.switches, self.scenes, self.notes, self.rows = [], [], [], []
        self.home = self.home_window = self.last = None
        self.looked = []  # Every try of `behind`, with all its odd pictures
        self.faulty = []   # [row, when, what]
        self.places = {}   # workspace: what it shows when all is well
        self.own_ws, self.owner_ws, self.where = [], [], {}
        self.shown, self.display_of, self.displays = {}, {}, []  # What each display shows now, and which one a workspace belongs to
        self.blank, self.wallpaper, self.binding, self.scrolled = {}, [], {}, None
        self.left_alone = set()
        self.eyes = self.paused = self.down = False
        self.unhides = False  # The owner's setting: an app hidden with Cmd-H comes back at once
        self.number, self.keyless, self.ruled = {}, [], set()  # Number of a display for the window manager; test workspaces without a key; those with a rule

    # ---- the window manager

    def cli(self, *args, fail=True):
        try:
            p = subprocess.run([self.command, *map(str, args)], capture_output=True, text=True, timeout=4)
        except subprocess.TimeoutExpired:
            raise Stop("WorkspaceMenu does not answer")
        if p.returncode and fail:
            raise Stop(f"WorkspaceMenu refused '{' '.join(map(str, args))}': {p.stderr.strip()[:200]}")
        if args[0] == "workspace":
            self.shows(args[1])
        return p.stdout.strip()

    def shows(self, ws):
        self.shown[self.display_of[ws]] = ws

    def hidden(self, rect):
        """At most 2 points visible, on every display."""
        return all(analyse.parked(rect, d["screen"]) for d in self.displays)

    def read_displays(self):
        """Which workspace belongs to which display. The window manager counts displays its own way, so names decide."""
        names = [d["name"] for d in self.displays]
        self.number = number = {}
        for line in self.cli("list-monitors", "--format", "%{monitor-id}|%{monitor-appkit-nsscreen-screens-id}|%{monitor-name}").splitlines():
            monitor, index, name = line.split("|", 2)
            number[monitor] = names.index(name) if names.count(name) == 1 else int(index) - 1
        if sorted(number.values()) != list(range(len(names))):
            raise Stop("the displays of WorkspaceMenu and macOS do not match")
        for line in self.cli("list-workspaces", "--all", "--format", "%{workspace}|%{monitor-id}|%{workspace-is-visible}").splitlines():
            ws, monitor, visible = line.split("|")
            self.display_of[ws] = number[monitor]
            if visible == "true":
                self.shown[number[monitor]] = ws

    def current(self):
        return self.cli("list-workspaces", "--focused")

    def stand(self, ws):
        """There, and on the display it belongs to. A workspace without a rule that is empty and hidden does not exist
        any more: the engine makes it anew, on the main display."""
        self.cli("workspace", ws)
        if ws in self.keys:
            return
        for _ in range(2):
            now, monitor = (self.cli("list-workspaces", "--focused", "--format", "%{workspace}|%{monitor-id}") + "|").split("|")[:2]
            if now != ws:
                raise Stop(f"workspace {ws} did not come to the front")
            if self.number.get(monitor) == self.display_of[ws]:
                return
            self.cli("move-workspace-to-monitor", "--workspace", ws, next(m for m, d in self.number.items() if d == self.display_of[ws]))
            own = self.display_of[ws]
            time.sleep(0.2)
            self.read_displays()  # The other display shows something else now, too
            self.display_of[ws] = own
        raise Stop(f"workspace {ws} did not stay on display {self.display_of[ws] + 1}")

    def send(self, ws, tag):
        """The owner's key for that workspace, or the command where it has none."""
        self.tool.tell(f"key {CODES[ws]} {tag}" if ws in self.keys else "\t".join(["run", tag, self.command, "workspace", ws]))

    def listed(self):
        """{window: (workspace, pid, app)} as the window manager sees it. No titles."""
        rows = [r.split("|", 3) for r in self.cli("list-windows", "--all", "--format", "%{window-id}|%{workspace}|%{app-pid}|%{app-name}").splitlines()]
        return {int(r[0]): (r[1], int(r[2]), r[3]) for r in rows}

    def bound(self):
        """The workspaces that Option and a key really switches to, from the config file itself."""
        path = pathlib.Path(self.cli("config", "--config-path")).expanduser()
        config = tomllib.loads(path.read_text())
        self.unhides = config.get("automatically-unhide-macos-hidden-apps") is True
        self.ruled = set(config.get("workspace-to-monitor-force-assignment", {}))
        self.binding = binding = config.get("mode", {}).get("main", {}).get("binding", {})
        name = lambda ws: "0" if ws == "10" else ws.lower()
        return {ws for ws in CODES if binding.get(f"alt-{name(ws)}") in (f"workspace {ws}", [f"workspace {ws}"])}

    # ---- before and after

    def begin(self):
        if not TOOL.exists() or not all((BUILD / f"Lab-{n}.app").exists() for n in APPS):
            raise Stop("run 'gate.sh build' first")
        if any(p.startswith(("daily", "strip", "switch", "behind")) for p in self.parts) and any(source.stat().st_mtime > (BUILD / name).stat().st_mtime for name, source in SOURCES.items()):
            raise Stop("the parts 'switch', 'daily' and 'strip' need the newer test apps: run 'gate.sh build' first")
        info = json.loads(subprocess.run([str(TOOL), "idle"], capture_output=True, text=True, timeout=20).stdout)
        posted = RESULTS / "last-input"  # Our own keys count as a touch for macOS
        last = float(posted.read_text()) if posted.exists() else 0
        if info["locked"]:
            raise Stop("the screen is locked")
        if info["idle"] < IDLE and clock() - info["idle"] > last + 0.5:
            raise Stop(f"somebody used the Mac {info['idle']:.0f} s ago (GATE_IDLE={IDLE:.0f})")
        if len(info["wm"]) != 1:
            raise Stop(f"{len(info['wm'])} copies of WorkspaceMenu are running, not one")
        if not info["accessibility"]:
            raise Stop("this terminal has no Accessibility permission, so no key can be pressed")
        self.info, self.wm, self.displays = info, info["wm"][0], info["displays"]
        self.command = f"{info['app']}/Contents/Helpers/aerospace"
        self.home = self.current()
        if not self.home or self.cli("list-modes", "--current") != "main":
            raise Stop("WorkspaceMenu is paused or in another mode")
        self.home_window = self.cli("list-windows", "--focused", "--format", "%{window-id}", fail=False)
        self.read_displays()
        self.home_shown = dict(self.shown)
        self.keys = self.bound()
        before = self.listed()
        used = {ws for ws, _, _ in before.values()}
        free = [ws for ws in ("5", "8", "10", "S", "7", "6", "4", "3", "2", "1", "9") if ws in self.display_of and ws not in used and ws in self.keys and ws != self.home]
        self.pick(free, used)
        if len(self.own_ws) < 2:
            raise Stop(f"only {len(self.own_ws)} workspaces with a shortcut are empty; 2 are needed, better 4")
        self.out.mkdir(parents=True)
        subprocess.Popen(["/usr/bin/caffeinate", "-di", "-w", str(os.getpid())])
        self.tool = Tool()
        self.tool.tell(f"wm {self.wm}")
        for d in self.displays:
            self.tool.tell("display " + " ".join(map(str, d["screen"])))
        end = clock() + 5
        while sum(e["e"] == "up" for e in self.tool.events) < 2:
            self.tool.sleep(0.02)
            if clock() > end:
                raise Stop("the recorder did not start")
        self.start_apps()

    def pick(self, free, used):
        """The workspaces for the test apps and those of the owner, none of them on a display to keep off."""
        off = {n.strip() for n in os.environ.get("GATE_NOT", "").split(",")} - {""}  # GATE_NOT="name,name": displays the test keeps off
        if off - {d["name"] for d in self.displays}:
            raise Stop(f"GATE_NOT names no display of this Mac: {', '.join(sorted(off - {d['name'] for d in self.displays}))}. There are: {', '.join(d['name'] for d in self.displays)}")
        self.left_alone = {i for i, d in enumerate(self.displays) if d["name"] in off}
        self.own_ws = self.choose(self.more([ws for ws in free if self.display_of[ws] not in self.left_alone], used))
        self.owner_ws = sorted((ws for ws in used if self.display_of.get(ws) not in self.left_alone), key=lambda ws: (len(ws), ws))

    def more(self, free, used):
        """A display whose workspaces with a key are all in use gets some without one, from 11 on."""
        for d in range(len(self.displays) if len(self.displays) > 1 else 0):
            missing = 0 if d in self.left_alone else 2 - sum(self.display_of[ws] == d for ws in free)
            names = [str(n) for n in range(11, 30) if str(n) not in used and str(n) not in self.display_of and str(n) not in self.ruled]
            for ws in names[:max(missing, 0)]:
                self.display_of[ws] = d
                free = [*free, ws]
                self.keyless.append(ws)
        if self.keyless:
            self.notes.append(f"Workspaces {', '.join(self.keyless)} have no key: the gate switches to them with the command, and their times include the start of that program. "
                              "Rows 'by command' are only about them.")
        return free

    def choose(self, free):
        """At most 4 empty workspaces, two on each display where there are two."""
        each = [[ws for ws in free if self.display_of[ws] == d] for d in range(len(self.displays))]
        for d, some in enumerate(each):
            if len(some) < 2 and len(self.displays) > 1 and d not in self.left_alone:
                self.notes.append(f"Display {d + 1} ({self.displays[d]['name']}) has {len(some)} empty workspace(s) for the test apps, so fewer of their switches happen there.")
        chosen = [ws for turn in range(2) for some in each for ws in some[turn:turn + 1]]
        return (chosen + [ws for ws in free if ws not in chosen])[:4]

    def start_apps(self):
        EVENTS.mkdir(parents=True, exist_ok=True)
        plan = {ws: [] for ws in self.own_ws}
        for i, names in enumerate(SETS):
            plan[self.own_ws[i % len(self.own_ws)]] += names
        for ws, names in plan.items():
            for name in names:
                self.start_app(name, ws)
        self.tool.tell("own " + " ".join(map(str, self.pids.values())))
        for name, (k, _) in APPS.items():
            if k.get("assist") and name in self.pids:
                self.tool.tell(f"assist {self.pids[name]}")
        self.where = plan
        if self.info["pictures"]:
            self.tool.tell("eyes")
            for i, d in enumerate(self.displays):
                x, y, _, _ = d["screen"]
                self.tool.tell(f"points {i} " + " ".join(f"{px - x:.0f},{py - y:.0f}" for px, py in analyse.grid(d["area"])))
            end = clock() + 5
            state = lambda: {e["d"]: e for e in self.tool.events if e["e"] == "eyes"}  # The last word on each display
            while clock() < end and sum(e["ok"] for e in state().values()) < len(self.displays):
                self.tool.sleep(0.05)
            self.eyes = sum(e["ok"] for e in state().values()) == len(self.displays)
            if not self.eyes:
                reasons = {e.get("why", "") for e in self.tool.events if e["e"] == "eyes" and not e["ok"]}
                self.notes.append(f"Colours: the stream did not start in 5 s ({'; '.join(sorted(reasons)) or 'no answer'}). Switches after a later start still count.")
        else:
            self.notes.append("Colours could not be read: macOS says this terminal has no Screen Recording permission. Check 1 rests on the window list alone.")
        self.tool.track(self.listed())
        for ws in [*self.own_ws, *self.owner_ws]:
            self.learn(ws)
        self.known = {w for p in self.places.values() for w in p["windows"]}
        self.tool.track(self.known)
        if self.info["pictures"]:
            self.see_wallpaper()

    def see_wallpaper(self):
        """The colour of every point where no test app is, once per display: on a workspace without one. Other people's
        windows are not in the pictures, so an empty workspace is only the first choice."""
        t, self.blank = self.tool, {}
        for d in range(len(self.displays)):
            if d in self.left_alone:
                continue
            here = [ws for ws in self.display_of if self.display_of[ws] == d and ws not in self.own_ws and (ws in CODES or ws == self.home_shown.get(d))]
            ws = next((ws for ws in here if ws not in self.owner_ws), next(iter(here), None))
            if not ws:
                self.notes.append(f"Colours: display {d + 1} has no workspace without a test app, so its wallpaper is not known and check 1 is not measured there.")
                continue
            self.stand(ws)
            t.quiet(clock(), 0.6, 0.4, 3)
            if t.over:
                self.notes.append(f"Colours: {self.covers()} did not go away, so check 1 is not measured on display {d + 1}.")
                continue
            seen = next((e["c"] for e in reversed(t.events) if e["e"] == "seen" and e["d"] == d), None)
            if not seen:
                self.notes.append(f"Colours: no picture of display {d + 1} came, so check 1 is not measured there.")
                continue
            if not any(e["e"] == "eyes" and e["d"] == d and e.get("wallpaper") for e in t.events):
                there = next((e["of"] for e in reversed(t.events) if e["e"] == "behind" and e["d"] == d), [])
                self.notes.append(f"Colours: the wallpaper of display {d + 1} could not be brought into the pictures, so check 1 is not measured there. Windows at that depth: {', '.join(there) or 'none'}.")
                self.blank[str(d)] = seen
                continue
            self.wallpaper.append(str(d))
            # Where the wallpaper looks like a test app the two cannot be told apart
            clear = [c if c and all(max(abs(x - y) for x, y in zip(c, k)) > 60 for _, k in APPS.values()) else None for c in seen]
            if None in clear:
                self.notes.append(f"Colours: {clear.count(None)} of {len(clear)} points on display {d + 1} are left out, the wallpaper looks like a test app there.")
            if any(clear):
                self.blank[str(d)] = clear

    def start_app(self, name, ws, every=0.3, must=True):
        """Whether the window manager took the window. It is asked `every` so many seconds."""
        # New windows go to the workspace in front, so an empty one has to be there first: nobody else's window may move.
        self.stand(ws)
        self.tool.quiet(clock(), 0.1, 0.08, 1)
        there = [a for w, (at, pid, a) in self.listed().items() if at == ws and pid not in self.pids.values()]
        if self.current() != ws or there:
            raise Stop(f"workspace {ws} did not come up empty")
        log = EVENTS / f"{name}.jsonl"
        log.unlink(missing_ok=True)
        subprocess.run(["/usr/bin/open", "-g", "-n", str(BUILD / f"Lab-{name}.app"), "--args", "--watch", str(os.getpid())], check=True, timeout=10)
        end = clock() + 8
        while clock() < end:
            ready = [e for e in self.read(name) if e["e"] == "ready"]
            if ready:
                self.pids[name], window = ready[0]["pid"], int(ready[0]["v"].split()[0])
                break
            self.tool.sleep(0.05)
        else:
            raise Stop(f"the test app {name} did not start")
        self.windows[name], end = window, clock() + (8 if must else 4)
        while clock() < end:
            at = self.listed().get(window)
            if at:
                if at[0] != ws:
                    self.cli("move-node-to-workspace", "--window-id", window, ws)
                return True
            self.tool.sleep(every)
        if not must:
            return False
        raise Stop(f"WorkspaceMenu did not take the window of {name}")

    def read(self, name):
        log = EVENTS / f"{name}.jsonl"
        return [json.loads(l) for l in log.read_text().split("\n")[:-1]] if log.exists() else []

    def covers(self):
        return " and ".join(f"'{name}' on display {d + 1}" for (d, _), name in sorted(self.tool.over.items()))

    def there(self, w, ws):
        """The window is on the screen, at its place and not in a corner."""
        t, r = self.tool, self.tool.rects.get(w)
        return bool(r and t.on.get(w, 1) and min(r[2], r[3]) >= 20 and not analyse.parked(r, self.displays[self.display_of[ws]]["screen"]))

    def unsettled(self, ws, shown, top, front):
        """What was there instead. Test apps by name, others only as numbers."""
        t, names, pids = self.tool, {w: n for n, w in self.windows.items()}, {pid: n for n, pid in self.pids.items()}
        name = lambda w: names.get(w, f"window {w}")
        lost = [f"{name(self.windows[n])} is at {t.rects.get(self.windows[n], 'no known place')}{'' if t.on.get(self.windows[n], 1) else ', not on the screen'}"
                for n in self.where[ws] if self.windows[n] not in shown]
        return (f"the test windows on workspace {ws} did not settle: shown {', '.join(map(name, shown)) or 'none'} (expected {', '.join(self.where[ws])}), "
                f"on top {name(top)} (expected {self.where[ws][0]}), in front {pids.get(front, f'process {front}')}, "
                f"cover {self.covers() or 'none'}{''.join('; ' + l for l in lost)}")

    def learn(self, ws):
        """Goes there once and remembers what it shows. Every later visit has to look the same."""
        t = self.tool
        self.cli("workspace", ws)
        t.quiet(clock(), 0.5, 0.25, 3)
        if ws in self.own_ws:
            own = [self.windows[n] for n in self.where[ws]]
            self.cli("focus", "--window-id", own[0])
            t.quiet(clock(), 0.15, 0.12, 3, lambda: t.top == own[0] and all(self.there(w, ws) for w in own))
        if self.current() != ws:
            raise Stop(f"workspace {ws} did not stay in front")
        screen, shown = self.displays[self.display_of[ws]]["screen"], {}
        for w, (at, pid, app) in self.listed().items():
            r = t.rects.get(w)
            if at == ws and r and t.on.get(w, 1) and min(r[2], r[3]) >= 20:
                if analyse.parked(r, screen):
                    self.notes.append(f"Before the first check: a window of {app} was already in a corner of workspace {ws}.")
                else:
                    shown[w] = {"rect": r, "pid": pid, "app": app}
        front, top = t.front, t.top
        if ws in self.own_ws and (len(shown) != len(self.where[ws]) or top != own[0] or t.over):
            raise Stop(self.unsettled(ws, shown, top, front))
        if top not in shown:
            self.notes.append(f"Workspace {ws} is left out: none of its windows was in front at the first visit.")
            return
        self.places[ws] = {"windows": shown, "focus": top, "display": self.display_of[ws]}
        if shown[top]["pid"] != front:
            self.places[ws]["front"] = front
            self.notes.append(f"On workspace {ws} a tiny window of another program (process {front}) has the keyboard. It is judged by its topmost real window.")

    def scene(self):
        """What analyse.switch has to know. Roles are unique; names (apps) are only for the table."""
        names = {w: n for n, w in self.windows.items()}
        all_windows = {w: x for p in self.places.values() for w, x in p["windows"].items()}
        role = lambda w: names.get(w, f"{all_windows[w]['app']} {w}")
        return {"displays": [{"screen": d["screen"], "area": d["area"], "hz": d["hz"] or 60, "points": analyse.grid(d["area"])} for d in self.displays], "eyes": False,
                "colors": [list(c) for _, c in APPS.values()],
                "windows": {w: {"role": role(w), "pid": x["pid"], "silent": w not in names} for w, x in all_windows.items()},
                "workspaces": {ws: {"windows": {w: x["rect"] for w, x in p["windows"].items()}, "tiled": [], "focus": p["focus"], "display": p["display"], "front": p.get("front")} for ws, p in self.places.items()}}

    def end(self):
        """Always runs, also after a person's touch. Then only our own things are taken away."""
        t = self.tool
        if not t:
            return
        person = t.stopped in ("somebody touched the Mac", "the screen is locked")
        t.armed = False
        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(signum, signal.SIG_IGN)
        for helper in self.helpers:
            helper.kill()
        try:
            t.both("hold off")
            t.both("blind")
        except OSError:
            pass
        # The window manager itself comes first, also for somebody who just came back.
        try:
            if self.down:
                self.launch()
            if self.paused:
                self.cli("enable", "on", fail=False)
        except (Stop, OSError, subprocess.SubprocessError) as e:
            print(f"NOTE: WorkspaceMenu could not be brought back: {e}. Open it by hand.")
        try:
            self.unscroll()
        except (Stop, OSError, subprocess.SubprocessError) as e:
            print(f"NOTE: workspace {self.scrolled[0]} still scrolls: {e}. Before it was '{self.scrolled[1]}'.")
        # A person who is already somewhere else is left there.
        try:
            back = not person or self.current() in self.own_ws
        except Stop:
            back = False
        for name, pid in self.pids.items():
            if self.is_ours(pid, name):
                os.kill(pid, signal.SIGTERM)
        time.sleep(0.4)
        for name, pid in self.pids.items():
            if self.is_ours(pid, name):
                os.kill(pid, signal.SIGKILL)
        try:
            if back and self.home:
                for d, ws in self.home_shown.items():
                    if ws != self.home and (self.shown.get(d) != ws or self.keyless):
                        try:
                            self.stand(ws)
                        except Stop as e:
                            print(f"NOTE: display {d + 1} does not show workspace {ws} as before: {e}")
                self.cli("workspace", self.home, fail=False)
                if self.home_window:
                    self.cli("focus", "--window-id", self.home_window, fail=False)
                time.sleep(0.5)
                if self.current() != self.home:
                    print(f"NOTE: workspace {self.home} did not come back to the front.")
        except Stop as e:
            print(f"NOTE: the workspace from before could not be restored: {e}")
        try:
            t.both("quit")
        except OSError:
            pass
        for process in (t.process, t.second):
            try:
                process.wait(3)
            except subprocess.TimeoutExpired:
                process.kill()
        (RESULTS / "last-input").write_text(str(clock()) if not person else "0")

    def is_ours(self, pid, name):
        """The process still is the copy that was started, not somebody who got its number."""
        path = subprocess.run(["/bin/ps", "-o", "comm=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        return path == str(BUILD / f"Lab-{name}.app/Contents/MacOS/LabApp")

    # ---- the parts

    def go(self, path, how, part, group, gap=0.0, least=0.55, still=0.3, held=False, **more):
        """Asks for these workspaces `gap` seconds apart, waits until all is still and keeps what analyse needs."""
        t, tags = self.tool, []
        if held:  # Option stays down from before the first key until after the last
            t.tell("hold on")
            t.sleep(0.06)
        if how == "key" and path[-1] not in self.keys:
            more["keyless"] = True
        due = clock()
        for ws in path:
            while clock() < due:
                time.sleep(0.001)
            due += gap
            tags.append(t.tag())
            if how == "key":
                self.send(ws, tags[-1])
            else:
                t.tell("\t".join(["run", tags[-1], self.command, "workspace", ws]))
        if held:
            t.sleep(0.04)
            t.tell("hold off")
            more["held"] = True
        start, go = t.when("go", tags[0])["t"], t.when("go", tags[-1])["t"]
        before = dict(self.shown)
        for ws in path:
            self.shows(ws)
        kind = "focus" if len(path) == 1 and before == self.shown else "switch"
        known = {w: ws for ws, p in self.places.items() for w in p["windows"]}
        visible = lambda w: not self.hidden(t.rects[w])
        arrived = lambda: all(w in t.rects and visible(w) == (ws in self.shown.values()) for w, ws in known.items())
        end = t.quiet(go, least, still, max(3.0, least + 0.5), arrived)
        self.switches.append({"part": part, "group": group, "how": how, "to": path[-1], "path": path, "gap": gap, "start": start, "go": go, "end": end,
                              "scene": len(self.scenes) - 1, "kind": kind,
                              "before": {str(d): ws for d, ws in before.items()}, "after": {str(d): ws for d, ws in self.shown.items()}, **more})
        return self.switches[-1]

    def answers(self):
        if self.current() == "":
            raise Stop("WorkspaceMenu does not answer")

    def next(self, places, used):
        """The step made least often so far that really changes a display."""
        at = self.last if self.last in places else None
        ws = min((ws for ws in places if ws not in self.shown.values()), key=lambda ws: (used.get((at, ws), 0), sum(n for (_, b), n in used.items() if b == ws)))
        used[at, ws] = used.get((at, ws), 0) + 1
        self.last = ws
        return ws

    def part_switch(self, part="switch", own=64, owner=42):
        ours = [ws for ws in self.own_ws if ws in self.places]
        theirs = [ws for ws in self.owner_ws if ws in self.places]
        # Where a display has a single test workspace, one of the owner's takes turns with it.
        partners = []
        for d in range(len(self.displays)):
            here = [ws for ws in ours if self.display_of[ws] == d]
            if len(here) == 1:
                partners += [ws for ws in theirs if self.display_of[ws] == d][:1]
        for group, places, count in (("own", ours + partners, own), ("owner", theirs, owner)):
            here = [self.display_of[ws] for ws in places]
            if all(here.count(d) < 2 for d in set(here)):
                self.notes.append(f"{group}: no display has 2 workspaces to switch between.")
                continue
            self.last, used, made, turn = None, {}, 0, 0
            while made < count:
                ws = self.next([ws for ws in places if here.count(self.display_of[ws]) > 1], used)
                if turn % 8 == 0:
                    self.answers()
                turn += 1
                mine = ws in ours
                made += mine == (group == "own")
                # Over the owner's windows a command switches, so no key is needed there.
                self.go([ws], "key" if mine else "cli", part, "own" if mine else "owner")
        turns = [d for d in range(len(self.displays)) if d not in self.left_alone]
        after = lambda d: next((other for other in turns if other > d), turns[0])
        if len(turns) > 1:
            for i in range(12):  # From display to display, between workspaces that are visible already
                d = after(self.display_of[self.switches[-1]["to"]])
                ws = self.shown.get(d)
                if ws not in self.places:
                    ws = next((ws for ws in self.places if self.display_of[ws] == d), None)
                    if not ws:
                        continue
                    self.visit(ws)
                    self.visit(self.shown[after(d)])
                self.go([ws], "key" if ws in ours else "cli", part, "own" if ws in ours else "owner")

        if part == "switch":
            for d in turns:
                self.behind(d)

    def stack(self):
        """The test windows on screen, front to back, as the window server has them now."""
        tag = self.tool.tag()
        self.tool.tell(f"stack {tag}")
        return self.tool.when("stack", tag)["w"]

    def sleep_out(self, seconds=31):
        """In short steps, because `check` looks for a person in between."""
        for _ in range(int(seconds)):
            self.tool.sleep(1)

    def part_behind(self):
        """Only these switches, `TRIES` times each, to compare builds."""
        for d in sorted(set(range(len(self.displays))) - self.left_alone):
            self.behind(d, TRIES)

    def behind(self, d, tries=5):
        """A free test window that lies completely behind a tile must not be seen in any picture of a switch, and one in
        front of it has to be in the pictures too, not only afterwards. Only the colours can say that."""
        t, w = self.tool, self.windows
        where = f", display {d + 1}" if len(self.displays) > 1 else ""
        names = [f"15 A free window behind a tile is never seen, arriving{where}", f"15 Behind, leaving{where}",
                 f"15 A free window in front of a tile is in the pictures, too, arriving{where}", f"15 In front, leaving{where}"]
        ours = [ws for ws in self.own_ws if ws in self.places and self.display_of[ws] == d]
        why = "no pictures" if not self.blank else "fewer than 2 test workspaces there" if len(ours) < 2 else None
        if why:
            self.notes.append(f"15 A free window behind or in front of a tile{where}: not tried, {why}.")
            for name in names:
                self.rows.append([name, "–", "0 wrong", "not measured"])
            return
        host = min(ours, key=lambda ws: len(self.where[ws]))  # Best with a single tile
        partner = next(ws for ws in ours if ws != host)
        tile = self.where[host][0]
        self.start_app("extra", host)
        t.tell("own " + " ".join(map(str, self.pids.values())))
        t.track(self.known | {w["extra"]})
        self.cli("layout", "--window-id", w["extra"], "floating")
        self.settle()
        x, y, width, height = self.places[host]["windows"][w[tile]]["rect"]
        dx, dy = max(30, width * 0.08), max(30, height * 0.08)
        want = [x + dx, y + dy, width - 2 * dx, height - 2 * dy]
        for again in range(3):
            t.tell("say extra place:" + ",".join(f"{v:.0f}" for v in want))
            t.sleep(0.5 + again)
            now = t.rects.get(w["extra"])
            if now and analyse.near(now, want):
                break
            self.notes.append(f"15 The free window moved itself behind the tile{where} and is at {now and list(now)} instead, try {again + 1} of 3.")
        self.wait_pictured("extra")
        colours = {n: APPS[n][1] for n in w}
        points = analyse.grid(self.displays[d]["area"])
        put = lambda ws: [(n, self.places[ws]["windows"][w[n]]["rect"]) for n in self.where[ws]]
        beside = [some for ws in self.own_ws if ws in self.places and self.display_of[ws] != d for some in put(ws)]
        skipped = []

        def ready(front):
            """The rectangle of the free window if everything is as wanted, else None."""
            r, order = t.rects.get(w["extra"]), self.stack()
            tx, ty, tw, th = t.rects.get(w[tile], (0, 0, 0, 0))
            inside = bool(r) and r[0] > tx and r[1] > ty and r[0] + r[2] < tx + tw and r[1] + r[3] < ty + th
            both = w["extra"] in order and w[tile] in order
            bad = ("no picture has it" if self.pids["extra"] not in self.pictured(d) else "it is not inside the tile" if not inside else "it is not on the screen" if not both
                   else "the order is another one" if (order.index(w["extra"]) < order.index(w[tile])) != front else None)
            if bad:
                skipped.append(bad)
            return None if bad else list(r)

        def wrong(made, r, front, arriving):
            """What the pictures of this switch show that they should not."""
            if not judge.watching(t.events, d, made["start"], made["end"]):
                skipped.append("the pictures broke off")
                return None
            free, tiles = ("extra", r), put(host)
            hosts = tuple([free, *tiles] if front else [*tiles, free])
            pictures = [(e["t"], e["c"]) for e in list(t.events) if e["e"] == "seen" and e["d"] == d and made["go"] < e["t"] <= made["end"]]
            if not pictures:
                skipped.append("no picture came")
                return None
            if judge.slides(t.events) and judge.blurred(t.events, made["start"], made["end"]):
                skipped.append("the soft blur came instead of the slide, as meant after a late cover")
                return None
            old, new = (put(partner), hosts) if arriving else (hosts, put(partner))
            odd = judge.odd_pictures(pictures, points, colours, old, new, beside, self.displays[d]["area"][3])
            # With the slide style its window is in the list from the start, also at rest
            self.looked.append({"front": front, "arriving": arriving, "start": made["start"], "go": made["go"], "end": made["end"], "odd": odd, "pictures": [at for at, _ in pictures]})
            slides = any(e["e"] == "cover" and e["on"] and e.get("name") != judge.BLUR for e in t.events)
            if not slides and judge.passing(odd, [at for at, _ in pictures] + [made["end"]], 1 / self.displays[d]["hz"]):
                self.notes.append(f"15 {'In front' if front else 'Behind'}, {'arriving' if arriving else 'leaving'}{where}, a hint and not counted: one single picture {(odd[0][0] - made['go']) * 1000:.0f} ms after the key, {odd[0][1]}.")
                return []
            return list(dict.fromkeys(f"{(at - made['go']) * 1000:.0f} ms after the key: {what}" for at, what in odd))[:3]

        for front, title, other in ((False, *names[:2]), (True, *names[2:])):
            arriving, leaving = Tries(), Tries()
            waited = 0
            while len(arriving) < tries:
                self.visit(host)
                self.cli("focus", "--window-id", w["extra" if front else tile])
                self.settle()
                r = ready(front)
                out = self.go([partner], "key", "", "way")
                back = self.go([host], "key", "", "way")
                if waited < 3 and judge.slides(t.events) and judge.blurred(t.events, out["start"], back["end"]):
                    waited += 1  # A cover was late, and there is no slide for 30 s. This is about the slide
                    self.sleep_out()
                    continue
                after = ready(front)  # Hidden windows have no order to look at, so it counts if it is right before and after
                leaving.append(wrong(out, r, front, False) if r else None)
                arriving.append(wrong(back, after, front, True) if r and after and analyse.near(r, after) else None)
            self.tally(title, arriving, tries)
            self.tally(other, leaving, tries)
        for text in dict.fromkeys(skipped):
            self.notes.append(f"15 A free window behind or in front of a tile{where}: {skipped.count(text)} times not judged, {text}.")
        t.tell(f"end {self.pids['extra']}")
        self.settle(0.8)
        w.pop("extra")
        if not self.is_ours(self.pids["extra"], "extra"):
            self.pids.pop("extra")
        t.track(self.known)
        self.visit(host)
        self.cli("focus", "--window-id", self.places[host]["focus"])
        self.settle()

    def part_burst(self, count=50, held=30):
        ours = sorted((ws for ws in self.own_ws if ws in self.places), key=lambda ws: ws in self.keyless)
        # Two of the same display where there are two, so both have to change
        a, b = next(((x, y) for x in ours for y in ours if x != y and self.display_of[x] == self.display_of[y]), ours[:2])
        c = next((ws for ws in ours if ws not in (a, b) and self.display_of[ws] != self.display_of[a]), next((ws for ws in ours if ws not in (a, b)), a))
        d = next((ws for ws in ours if ws not in (a, b, c) and self.display_of[ws] == self.display_of[c]), None)
        by = lambda path: f" ({', '.join(dict.fromkeys(ws for ws in path if ws in self.keyless))} by command)" if set(path) & set(self.keyless) else ""
        usable = lambda path: all(ws in self.keys and ws in self.places for ws in path)
        sorts = []
        if usable("43219"):
            sorts.append(("4-3-2-1-9, 40 ms", list("43219"), 0.04, 20))
        else:
            self.notes.append("The burst 4-3-2-1-9 was made with the test apps: one of these workspaces is empty or has no shortcut.")
        if usable("123"):
            sorts += [("1-2-3, 60 ms", list("123"), 0.06, 5), ("1-2-1, 60 ms", list("121"), 0.06, 5)]
        rest = count - sum(s[3] for s in sorts)
        sorts += [(f"own a-b-c, 60 ms{by([c])}", [a, b, c], 0.06, rest // 3), ("own a-b-a, 60 ms", [a, b, a], 0.06, rest // 3),
                  ("own back and forth, 90 ms", [a, b, a, b], 0.09, rest - 2 * (rest // 3))]
        if d and self.display_of[c] != self.display_of[a]:
            # A command takes its time to start, so a key has to come a little later to be the last word
            gap = 0.15 if by([c, d]) else 0.06
            for name, path in (("from display to display and back", [a, c, b]), ("on the second display, there and back", [c, d, c]), ("both displays, twice", [a, c, b, d])):
                sorts.append((f"{name}, {gap * 1000:.0f} ms{by(path)}", path, gap, 8))
        # The same with Option held down all the time. Letting go of it between the keys can open what listens to Option twice.
        some = [("4-3-2-1-9, 40 ms", list("43219"), 0.04, 10)] if usable("43219") else []
        some += [("1-2-3, 60 ms", list("123"), 0.06, 5), ("1-2-1, 60 ms", list("121"), 0.06, 5)] if usable("123") else []
        rest = held - sum(s[3] for s in some)
        some += [("own a-b-a, 60 ms", [a, b, a], 0.06, rest // 2), ("own back and forth, 90 ms", [a, b, a, b], 0.09, rest - rest // 2)]
        sorts = [(*s, False) for s in sorts] + [(f"{s[0]}, Option held", *s[1:], True) for s in some]
        turn = [s for i in range(max(s[3] for s in sorts)) for s in sorts if i < s[3]]  # Mixed, so one bad minute hits all sorts
        for name, path, gap, _, hold in turn:
            self.answers()  # Right before keys are pressed over the owner's windows
            w = self.go(path, "key", "burst", "burst", gap, least=2.5, still=0, held=hold, burst=name)
            w["model"] = self.current()
            if w["model"] != path[-1] or any(self.hidden(self.tool.rects.get(i, [0, 0, 0, 0])) for ws in self.shown.values() if ws in self.places for i in self.places[ws]["windows"]):
                for ws in [*(ws for ws in self.shown.values() if ws != path[-1]), path[-1]]:
                    self.visit(ws)

        self.overlay(a)

    def overlay(self, ws):
        """Option twice opens an assistant's window on some Macs, and twice again closes it. Neither may change anything."""
        t, tries = self.tool, Tries()
        above = lambda: set(next((e["w"] for e in reversed(t.events) if e["e"] == "above"), []))
        for _ in range(3):
            self.visit(ws)
            self.answers()
            before, front, top, rects, start = above(), t.front, t.top, dict(t.rects), clock()
            tag = t.tag()
            t.tell(f"tap {tag}")
            t.when("go", tag)
            t.sleep(1)
            opened, bad = above() - before, self.faults(ws)
            t.tell(f"tap {t.tag()}")
            t.sleep(1.2)
            bad += self.faults(ws)
            known = {w: x["app"] for p in self.places.values() for w, x in p["windows"].items()}
            bad += [f"{known[int(w)]} moved" for e in list(t.events) if e["e"] == "win" and e["t"] > start for w, v in e["w"].items()
                    if int(w) in known and int(w) in rects and list(v[1:5]) != list(rects[int(w)])]
            if (t.front, t.top) != (front, top):
                bad.append("another window has the keyboard afterwards")
            left = opened & above()
            if left:
                bad.append("the overlay did not close")
            tries.append(list(dict.fromkeys(bad)) if opened or bad else None)
            if left:
                break
        if None in tries:
            self.notes.append("Option twice opened no window, so what an overlay does was not tried.")
        self.tally("6 An overlay opened with Option twice and closed again changes nothing", tries, 3)

    # ---- smaller tools of the parts below

    def settle(self, least=0.4, most=2.5):
        self.tool.quiet(clock(), least, 0.3, most)

    def visit(self, ws, how="cli"):
        """There without judging the way."""
        self.go([ws], how, "", "way")

    def faults(self, ws, moved=()):
        """What is wrong on the display while `ws` should show what it always shows. `moved`: windows not looked at."""
        t, out = self.tool, []
        expected = {**self.shown, self.display_of[ws]: ws}
        for at, place in self.places.items():
            for w, x in place["windows"].items():
                if w in moved:
                    continue
                r, name = t.rects.get(w), x["app"]
                if not r:
                    out.append(f"{name} is gone")
                elif expected[place["display"]] != at:
                    if not self.hidden(r):
                        out.append(f"{name} of workspace {at} still visible")
                elif self.hidden(r):
                    out.append(f"{name} in a corner")
                elif not analyse.near(r, x["rect"]):
                    out.append(f"{name} at {list(r)}, not {list(x['rect'])}")
        now = self.current()
        return ([f"workspace {now} shown, not {ws}"] if now != ws else []) + out

    def tally(self, name, tries, need=1, limit="0 wrong"):
        """`tries`: a list of faults per try, None where nothing could be tried."""
        done = [f for f in tries if f is not None]
        self.rows.append(judge.count(name, limit, sum(bool(f) for f in done), len(done), need))
        for when, faults in zip(getattr(tries, "times", [clock()] * len(tries)), tries):
            if faults:
                self.faulty.append([name, when, "; ".join(faults)])
        for text in list(dict.fromkeys("; ".join(f) for f in done if f))[:3]:
            self.notes.append(f"{name}: {text}")

    def lab_ws(self, name):
        return next(ws for ws, names in self.where.items() if name in names)

    def bring(self, name):
        """As a click in the Dock does: another program brings the app to the front."""
        t, tag = self.tool, self.tool.tag()
        t.tell("\t".join(["run", tag, "/usr/bin/open", str(BUILD / f"Lab-{name}.app")]))
        t.when("go", tag)

    # ---- the parts that need more than a switch

    def part_keys(self):
        """The test key every 15 ms while a switch runs: who gets it, and from when on. F20 types nothing anywhere."""
        t, ours = self.tool, [ws for ws in self.own_ws if ws in self.places]
        self.visit(ours[0])
        firsts, slower, wrong = [], [], Tries()
        for i in range(1, 41 if self.keyless else 21):
            ws = ours[i % len(ours)]
            self.answers()
            tag, last = t.tag(), None
            self.send(ws, tag)
            self.shows(ws)
            go = t.when("go", tag)["t"]
            for n in range(28):
                while clock() < go + 0.01 + n * 0.015:
                    time.sleep(0.001)
                last = t.tag()
                t.tell(f"probe {last}")
            t.sleep(0.25)
            focus = self.places[ws]["focus"]
            got = sorted((e["t"], e["w"]) for name in self.pids for e in self.read(name) if e["e"] == "typed" and e["v"] == "probe" and e["t"] > go)
            (slower if ws in self.keyless else firsts).append(next((round((at - go) * 1000, 1) for at, w in got if w == focus), None))
            unsent = any(e["e"] == "unsent" and e["tag"] == last for e in t.events[-200:])
            wrong.append(["another app was in front 0.4 s after the switch"] if unsent else [] if got and got[-1][1] == focus else
                         ["nobody got the last key"] if not got or got[-1][0] < go + 0.35 else ["another window got the last key"])
        self.rows.append(judge.times("5 First key that reaches the new window", firsts, 60, 100, 20))
        if slower:
            self.rows.append(judge.times("5 First key that reaches the new window, by command", slower, 60, 100, 20))
        self.tally("5 A key 0.4 s after a switch reaches the new window", wrong, 20)
        # An empty workspace: the last test app moves out for a moment
        there = self.lab_ws("slider")
        if there in self.keyless:  # It would end as soon as it is empty and hidden
            there = next((ws for ws in reversed(ours) if ws not in self.keyless), there)
            self.notes.append(f"5 On an empty workspace nobody gets the key: tried on display {self.display_of[there] + 1} only. An empty workspace without a rule does not outlive a switch.")
        base = next((ws for ws in ours if ws != there and self.display_of[ws] == self.display_of[there]), next(ws for ws in ours if ws != there))
        for n in self.where[there]:
            self.cli("move-node-to-workspace", "--window-id", self.windows[n], base)
        tries, others = Tries(), {x["pid"] for ws in self.owner_ws if ws in self.places for x in self.places[ws]["windows"].values()}
        for _ in range(5):
            self.cli("workspace", base)
            self.settle()
            self.cli("workspace", there)
            self.settle()
            tag = t.tag()
            t.tell(f"probe {tag} empty")
            go = t.when("go", tag)["t"]
            t.sleep(0.25)
            got = [name for name in self.pids for e in self.read(name) if e["e"] == "typed" and e["t"] >= go]
            tries.append([f"{got[0]} on {'the other display' if self.lab_ws(got[0]) in self.shown.values() else 'a hidden workspace'} got the key"] if got else ["an app with only hidden windows was in front"] if t.front in others else [])
        self.tally("5 On an empty workspace nobody gets the key", tries, 5)
        for n in self.where[there]:
            self.cli("move-node-to-workspace", "--window-id", self.windows[n], there)
        self.cli("workspace", there)
        self.cli("focus", "--window-id", self.places[there]["focus"])
        self.settle()

    def part_move(self):
        t, w = self.tool, self.windows
        a, c = self.lab_ws("plain"), self.lab_ws("chat")
        there = self.lab_ws("slider")
        # Where two test apps share a workspace the right one moves, so that the order is the same afterwards.
        mover = self.where[a][-1]
        beside = {w[n] for n in self.where[there]} | {i for i in self.places[c]["windows"]}
        corner = lambda name, ws: analyse.parked(t.rects[w[name]], self.displays[self.display_of[ws]]["screen"])
        follow, home, stay = Tries(), Tries(), Tries()
        for _ in range(5):
            self.visit(a)
            self.cli("focus", "--window-id", w[mover])
            self.cli("move-node-to-workspace", "--focus-follows-window", "--window-id", w[mover], c)
            self.shows(c)
            self.settle()
            bad = [f"workspace {self.current()} shown, not {c}"] if self.current() != c else []
            if corner(mover, c):
                bad.append("the moved window is in a corner")
            follow.append(bad + (["another window is on top"] if t.top != w[mover] else []))
            self.cli("move-node-to-workspace", "--focus-follows-window", "--window-id", w[mover], a)
            self.shows(a)
            self.settle()
            self.cli("focus", "--window-id", self.places[a]["focus"])
            back = self.faults(a)
            self.visit(c)
            home.append(back + self.faults(c))
            # Not followed: the window goes, the workspace stays
            self.visit(there)
            self.cli("move-node-to-workspace", "--window-id", w["slider"], c)
            self.settle()
            stay.append(self.faults(there, beside) + ([] if corner("slider", there) else ["the window that left is still visible"]))
            self.cli("move-node-to-workspace", "--window-id", w["slider"], there)
            self.settle()
        self.tally("8 A window moved to another workspace, followed", follow, 5)
        self.tally("8 And back: both workspaces as before", home, 5)
        self.tally("8 A window moved away, not followed", stay, 5)
        # A free window keeps its place
        self.visit(there)
        free = Tries()
        self.cli("layout", "--window-id", w["slider"], "floating")
        self.settle()
        place = t.rects[w["slider"]]
        for _ in range(5):
            self.visit(c)
            self.visit(there)
            now = t.rects[w["slider"]]
            free.append([] if analyse.near(now, place) else [f"at {list(now)}, not {list(place)}"])
        self.cli("layout", "--window-id", w["slider"], "tiling")
        self.settle()
        self.tally("8 A free window keeps its place", free, 5)
        # Closing
        closed = Tries()
        for _ in range(3):
            self.start_app("extra", a)
            t.tell("own " + " ".join(map(str, self.pids.values())))
            t.track(self.known | {w["extra"]})
            self.settle()
            t.tell(f"end {self.pids['extra']}")
            self.settle(1.0)
            closed.append(self.faults(a) + (["the window left over is not in front"] if t.top != w["plain"] else []))
            self.windows.pop("extra")
            if not self.is_ours(self.pids["extra"], "extra"):
                self.pids.pop("extra")
        self.tally("8 A window is closed, the other takes its place", closed, 3)
        # Asking all the time must not keep a new window from being taken
        polled = Tries()
        for _ in range(3):
            taken = self.start_app("extra", a, every=0.07, must=False)
            t.tell("own " + " ".join(map(str, self.pids.values())))
            if not taken:
                t.sleep(1.5)
                later = self.listed().get(w["extra"])
                polled.append(["not taken in 4 s, " + ("but 1.5 s after the last question" if later else "and not 1.5 s after the last question either")])
            else:
                polled.append([])
            t.tell(f"end {self.pids['extra']}")
            self.settle(0.8)
            self.windows.pop("extra")
            if not self.is_ours(self.pids["extra"], "extra"):
                self.pids.pop("extra")
        t.track(self.known)
        self.visit(a)
        self.tally("8 A new window is taken while a program asks list-windows every 70 ms", polled, 3)
        # Late, wanted and clicked
        late, wanted, clicked = Tries(), Tries(), Tries()
        for _ in range(8):
            self.visit(c)
            self.answers()
            tag = t.tag()
            self.send(a, tag)
            self.shows(a)
            t.when("go", tag)
            t.sleep(0.3)
            self.bring("chat")
            t.sleep(1.5)
            late.append(self.faults(a))
        for _ in range(5):
            self.visit(a)
            t.sleep(1.2)
            self.bring("chat")
            t.sleep(1.2)
            self.shows(c)
            wanted.append(self.faults(c))
        x, y, width, height = self.places[c]["windows"][w["mate"]]["rect"]
        for _ in range(5):
            self.visit(a)
            self.visit(c)
            tag = t.tag()
            t.tell(f"click {x + width * 0.85:.0f} {y + height / 2:.0f} {tag}")
            t.sleep(1)
            sent = any(e["e"] == "go" and e["tag"] == tag for e in t.events[-300:])
            if not sent:
                self.notes.append("The click was not made: " + next((e["why"] for e in t.events[-300:] if e["e"] == "unsent" and e["tag"] == tag), "no answer") + ".")
            clicked.append(self.faults(c) + (["the clicked window is not on top"] if t.top != w["mate"] else []) if sent else None)
            self.cli("focus", "--window-id", self.places[c]["focus"])
            self.settle()
        self.tally("7 An app that comes forward 0.3 s after a key changes nothing", late, 8)
        self.tally("7 An app brought forward later is followed", wanted, 5)
        self.tally("7 A click on the other window counts", clicked, 5)

    def part_load(self):
        for _ in range(8):
            self.helpers.append(subprocess.Popen([str(TOOL), "burn", str(os.getpid())]))
        try:
            self.part_switch("load")
        finally:
            for helper in self.helpers:
                helper.kill()
                helper.wait()
            self.helpers = []

    def usage(self):
        """{program: (processor seconds so far, MB)}"""
        server = subprocess.run(["/usr/bin/pgrep", "-x", "WindowServer"], capture_output=True, text=True).stdout.split()
        out = {}
        for name, pid in (("WorkspaceMenu", self.wm), ("WindowServer", server[0] if server else None)):
            line = subprocess.run(["/bin/ps", "-o", "time=,rss=", "-p", str(pid)], capture_output=True, text=True).stdout.split() if pid else []
            if line:
                seconds = 0.0
                for part in line[0].replace("-", ":").split(":"):
                    seconds = seconds * 60 + float(part)
                out[name] = (seconds, int(line[1]) / 1024)
        return out

    def part_energy(self, seconds=20):
        t, ours = self.tool, [ws for ws in self.own_ws if ws in self.places]
        self.visit(ours[0])
        t.tell("blind")
        t.tell("rest on")
        t.sleep(1.5)
        for name, busy in (("at rest", False), ("while switching twice a second", True)):
            before, start, i = self.usage(), clock(), 0
            while clock() - start < seconds:
                if busy:
                    i += 1
                    self.shows(ours[i % len(ours)])
                    self.send(ours[i % len(ours)], t.tag())
                t.sleep(0.5)
            after, took = self.usage(), clock() - start
            for program in after:
                if program in before:
                    self.rows.append([f"13 {program} {name}", f"{(after[program][0] - before[program][0]) / took * 100:.1f} % of a core, {after[program][1]:.0f} MB", "beside the other build", "info"])
        t.tell("rest off")
        if self.info["pictures"]:
            t.tell("eyes")
        t.sleep(0.5)

    def launch(self):
        """Starts WorkspaceMenu again and waits until it answers."""
        subprocess.run(["/usr/bin/open", self.info["app"]], check=True, timeout=20)
        end = clock() + 40
        while clock() < end:
            time.sleep(0.5)
            self.tool.check()
            if self.cli("list-workspaces", "--focused", fail=False):
                info = json.loads(subprocess.run([str(TOOL), "idle"], capture_output=True, text=True, timeout=20).stdout)
                self.wm, self.down = info["wm"][0], False
                self.tool.both(f"wm {self.wm}")
                return
        raise Stop("WorkspaceMenu did not answer 40 s after its start")

    def part_daily(self, only=None):
        sets, several = [("chat", "mate", "slider")], len(self.displays) > 1
        place = lambda n: self.display_of[self.lab_ws(n)]
        if len(self.own_ws) == 4 and place("web") == place("plain") != place("chat"):
            sets.append(("web", "narrow", "plain"))
        sets = [some for some in sets if only in (None, place(some[0]))]
        if not sets:
            raise Stop(f"display {only + 1} has no two workspaces with test apps, so daily{only + 1} cannot run")
        for some in sets:
            self.a_day(*some, f", display {place(some[0]) + 1}" if several else "")

    def part_tab(self):
        """Only the rows with Cmd-W, Cmd-Q or Cmd-H and Tab, many times. For a fault that comes now and then."""
        one, two, single = "chat", "mate", "slider"
        self.a_day(one, two, single, "", chosen_only=TRIES)

    def part_daily1(self):
        self.part_daily(0)

    def part_daily2(self):
        self.part_daily(1)

    def part_daily3(self):
        self.part_daily(2)

    def a_day(self, one, two, single, where, tries=5, chosen_only=0):
        """What a day brings besides switching, all with the test apps. Letters are real keys with Command, so they only
        go to a test app in front; the rest the apps do by themselves when told (`say`). `one` and `two` share a workspace, `single` has one of the same display."""
        t, w = self.tool, self.windows
        c, a = self.lab_ws(one), self.lab_ws(single)
        b = next(ws for ws in self.own_ws if ws not in (a, c)) if len(self.own_ws) > 2 else c
        H, Q, W, M, TAB = 4, 12, 13, 46, 48
        def name(pid):
            known = next((n for n, p in self.pids.items() if p == pid), None)
            return known or "another app (" + pathlib.Path(gate_name(pid)).name + ")"

        beside, doing = {d: ws for d, ws in self.shown.items() if d != self.display_of[c]}, [""]

        def strangers():
            """{display: workspace} where another display does not show what it did before this part."""
            if not beside:
                return {}
            rows = [r.split("|") for r in self.cli("list-workspaces", "--all", "--format", "%{workspace}|%{monitor-id}|%{workspace-is-visible}").splitlines()]
            now = {self.number[monitor]: ws for ws, monitor, visible in rows if visible == "true"}
            return {d: now.get(d) for d, ws in beside.items() if now.get(d) != ws}

        def shown(ws):
            now = self.current()
            return ([] if now == ws else [f"workspace {now} shown, not {ws}"]) + [f"display {d + 1} shows workspace {other}, not {beside[d]}" for d, other in strangers().items()]

        def press(*codes, held=100):
            """`held`: how long Command stays down after the last key, in ms."""
            return sent("command " + ",".join(map(str, codes)) + " {} " + str(held))

        def sent(line):
            """Whether the recorder did it. `line`: with {} where the tag goes."""
            tag = t.tag()
            t.tell(line.format(tag))
            end = clock() + 5
            while clock() < end:
                for e in reversed(t.events[-200:]):
                    if e.get("tag") == tag:
                        if e["e"] == "unsent":
                            self.notes.append(f"daily: a key or click was left out, {e['why']}.")
                        return e["e"] == "go"
                t.sleep(0.005)
            return False

        def keys():
            """[(app, window)] that got the test key, in order."""
            tag = t.tag()
            t.tell(f"probe {tag} empty")
            go = t.when("go", tag)["t"]
            t.sleep(0.25)
            return [(n, e["w"]) for n in self.pids for e in self.read(n) if e["e"] == "typed" and e["v"] == "probe" and e["t"] >= go]

        def to(*wanted):
            got = [n for n, _ in keys()]
            return [] if got and got[0] in wanted else [f"{got[0] if got else 'nobody'} got the key, not {' or '.join(wanted)}"] if wanted else [f"{got[0]} got the key"] if got else []

        def heard(app, kind, since, value=None, most=5):
            """The window of the app's own message, or None if it never came."""
            end = clock() + most
            while clock() < end:
                for e in self.read(app):
                    if e["e"] == kind and e["t"] >= since and value in (None, e["v"]):
                        return e["w"] or True
                t.sleep(0.05)
            return None

        def say(app, word):
            since = clock()
            t.tell(f"say {app} {word}")
            return since

        cleared = []

        def visit(ws):
            if not cleared:
                return self.visit(ws)
            self.stand(ws)  # Its windows are elsewhere, so nothing there can be waited for
            still()

        def still():
            """After what is not judged itself: until nothing has moved for 0.3 s."""
            self.settle(0.3)

        def focus(ws, app):
            for d, other in strangers().items():
                self.notes.append(f"daily{where}: display {d + 1} showed workspace {other}, not {beside[d]}, since '{doing[0]}'. Workspace {beside[d]} was shown there again by command.")
                self.stand(beside[d])
                self.shows(beside[d])
                still()
            if self.current() != ws:
                visit(ws)
            self.shows(ws)
            self.cli("focus", "--window-id", w[app])
            still()

        def extra(ws):
            self.start_app("extra", ws)
            t.tell("own " + " ".join(map(str, self.pids.values())))
            t.track(self.known | {w["extra"]})
            focus(ws, "extra")

        def away():
            """The extra app ends, if it is still there."""
            pid = self.pids["extra"]
            t.tell(f"end {pid}")
            self.settle(0.5)
            w.pop("extra")
            if not self.is_ours(pid, "extra"):
                self.pids.pop("extra")
            t.track(self.known)

        mended = set()

        def mend(row):
            """The two in their order again after a fault, so that the next try and the next row only show their own. The
            fault is told first, once per row. One of them always stays, or a workspace without a rule would end."""
            doing[0] = doing[0] or row  # `focus` tells first what the row before left on another display
            focus(c, one)
            doing[0] = row
            bad = self.faults(c)
            if not bad:
                return
            if row not in mended:
                mended.add(row)
                self.notes.append(f"daily{where}: put in order again before a try of '{row}', because of: {'; '.join(bad)}.")
            self.cli("move-node-to-workspace", "--window-id", w[two], b)
            self.settle()
            self.cli("move-node-to-workspace", "--window-id", w[two], c)
            self.stand(c)  # Also asks whether it still is on its display
            self.cli("focus", "--window-id", w[one])
            self.settle()
            bad = self.faults(c)
            if bad:
                self.notes.append(f"daily{where}: workspace {c} could not be put in order again, so later rows may show an earlier fault: {'; '.join(bad)}.")

        def empty(so):
            """The workspace of `single` for the extra app alone, or as it was."""
            for n in self.where[a]:
                self.cli("move-node-to-workspace", "--window-id", w[n], b if so else a)
            cleared[:] = [a] if so else []

        def last_window(tab, found, tries, key=W):
            """Cmd-W of the only window of a workspace, and with `tab` also Tab before Command goes up. `key`: or Cmd-Q or Cmd-H of its app."""
            for _ in range(tries):
                extra(a)
                focus(c, one)  # The app before this one, so Command and Tab choose it
                focus(a, "extra")
                doing[0] = f"Cmd-{'WQH'[(W, Q, H).index(key)]}{' and Tab' if tab else ' of the last window'}"
                since = clock()
                pressed = press(*([key, TAB] if tab else [key]))
                t.sleep(1.5)
                if not pressed:
                    found.append(None)
                elif not tab:
                    found.append(shown(a) + to())
                elif t.front == self.wm:  # Command and Tab never offer it, so it took the front from the chosen one
                    fronts = [e["pid"] for e in t.events if e["e"] == "front" and e["t"] >= since]
                    lost = next((name(p) for p in reversed(fronts) if p in self.pids.values() and p != self.pids["extra"]), None)
                    found.append([f"{lost} came to the front and WorkspaceMenu took it back" if lost else "WorkspaceMenu is in front, not the chosen app"])
                elif t.front not in self.pids.values() or t.front == self.pids["extra"]:
                    self.notes.append(f"daily: {doing[0]} chose {name(t.front)}.")
                    found.append(None)
                else:
                    app = name(t.front)
                    at = b if app in self.where[a] else self.lab_ws(app)
                    self.shows(at)
                    if self.display_of[at] in beside:
                        beside[self.display_of[at]] = at
                    found.append(shown(at) + to(app))
                visit(a)
                away()

        if chosen_only:
            for letter, key in (("W", W), ("Q", Q), ("H", H)):
                chosen = Tries()
                empty(True)
                still()
                last_window(True, chosen, chosen_only, key)
                empty(False)
                self.visit(a)
                self.settle()
                self.tally(f"14 Cmd-{letter} and Tab with Command held: the chosen app is followed{where}", chosen, chosen_only)
            return

        # 1 One of two is hidden, and comes back with Command and Tab, or at once if the owner has set that
        hidden, back = Tries(), Tries()
        for n in range(tries + 1):
            by_menu = n == tries  # Once more with the mouse: a click counts as a person's choice, too
            how = "through its menu: " if by_menu else ""
            told = lambda bad: [how + "; ".join(bad)] if bad else []
            mend("Hide in the menu of one of two" if by_menu else "Cmd-H of one of two")
            if not (sent("menu {}") if by_menu else press(H)):
                hidden.append(None)
                continue
            t.sleep(1)
            if self.unhides:
                hidden.append(told(shown(c) + self.faults(c) + to(one)))
                continue
            hidden.append(told(shown(c) + to(two)))
            if by_menu:
                self.bring(one)
                t.sleep(1)
                continue
            pressed = press(TAB)
            t.sleep(1.2)
            came = t.front == self.pids[one]
            if pressed and not came:
                self.notes.append(f"daily: Command and Tab chose {name(t.front)}, not the app that was hidden.")
            back.append(shown(c) + self.faults(c) + to(one) if pressed and came else None)
            if not came:
                self.bring(one)
                t.sleep(1)
        if self.unhides:
            self.notes.append("daily: automatically-unhide-macos-hidden-apps is on, so an app hidden with Cmd-H has to come back at once.")
            self.tally(f"14 Cmd-H of one of two (unhide is on): back at once in its own place, with the keys{where}", hidden, tries)
        else:
            self.tally(f"14 Cmd-H of one of two: the other gets the keys, the workspace stays{where}", hidden, tries)
            self.tally(f"14 Back with Cmd-Tab: in its own place, with the keys{where}", back, tries)

        # 7 Minimised with the key, back as from the Dock
        mini = Tries()
        for _ in range(tries):
            mend("Minimised with Cmd-M")
            since = clock()
            if not press(M) or not heard(one, "mini", since, "on"):
                mini.append(None)
                continue
            t.sleep(1)
            stayed = shown(c)
            since = say(one, "restore")
            self.bring(one)
            returned = heard(one, "mini", since, "off")
            t.sleep(1.2)
            mini.append(stayed + (self.faults(c) + to(one) if returned else ["it did not come back"]))
        self.tally(f"14 Minimised with Cmd-M and back: its own place{where}", mini, tries)

        # 6 Native fullscreen
        full = Tries()
        for _ in range(tries):
            mend("Native fullscreen")
            since = say(one, "fullscreen")
            if not heard(one, "full", since, "on"):
                full.append(None)
                continue
            still()
            since = say(one, "fullscreen")
            left = heard(one, "full", since, "off")
            t.sleep(2)
            full.append((shown(c) + self.faults(c)) if left else ["it did not leave fullscreen"])
        self.tally(f"14 Native fullscreen and back: every window at its old place, the same order{where}", full, tries)

        # 8 Something attached to a window
        for word, title in (("sheet", "A sheet"), ("picker", "A file picker")):
            stays = Tries()
            for _ in range(tries):
                mend(title)
                focus(c, two)
                since = say(two, word)
                sheet = heard(two, "sheet", since)
                if not sheet or sheet is True:
                    stays.append(None)
                    continue
                t.track(self.known | {sheet})
                t.sleep(1)
                before, parent = t.rects.get(sheet), t.rects[w[two]]
                out = [] if before else [f"{title.lower()} is not on the screen"]
                self.go([a], "key", "", "way")
                t.sleep(0.4)
                if before and sheet in t.rects and t.on.get(sheet, 1) and not self.hidden(t.rects[sheet]):
                    out.append("it stays in sight without its window")
                self.go([c], "key", "", "way")
                t.sleep(0.4)
                now = t.rects.get(sheet)
                if before and not now:
                    out.append("it is gone")
                elif before:
                    moved = [q - p for q, p in zip(t.rects[w[two]], parent)]
                    if not analyse.near(now, [before[0] + moved[0], before[1] + moved[1], *before[2:]]):
                        out.append(f"at {list(now)}, before {list(before)}")
                stays.append(out + shown(c) + self.faults(c))
                say(two, "unsheet")
                still()
                t.track(self.known)
            self.tally(f"14 {title} over a window stays with it over a switch away and back, no size changes{where}", stays, tries)

        mend("The app in front quits")
        # 4 An app ends by itself while it is in front
        ended = Tries()
        doing[0] = "The app in front quits"
        for _ in range(tries):
            extra(a)
            say("extra", "quit")
            t.sleep(1.2)
            ended.append(shown(a) + self.faults(a) + to(*self.where[a]))
            away()
        self.tally(f"14 The app in front quits by itself: the workspace stays, the neighbour gets the keys{where}", ended, tries)

        # 10 A window that comes and goes three times in a second
        flash = Tries()
        for _ in range(tries):
            focus(a, single)
            doing[0] = "A window opens and closes three times in a second"
            say(single, "flash")
            t.sleep(2.2)  # 1.4 s after the last one
            flash.append(shown(a) + self.faults(a))
        self.tally(f"14 A window opens and closes three times in a second: the others at their places{where}", flash, tries)

        # 5 A window opens where nobody looks
        late = Tries()
        extra(a)
        for _ in range(tries):
            focus(a, "extra")
            doing[0] = "A window opens on a hidden workspace"
            since, tag = clock(), t.tag()
            self.send(c, tag)
            self.shows(c)
            t.when("go", tag)
            t.sleep(0.1)
            say("extra", "open")
            opened = heard("extra", "opened", since)
            t.sleep(1.5)
            late.append(shown(c) if opened else None)
            say("extra", "close")
            still()
        self.tally(f"14 A window opens on a hidden workspace 0.1 s after a key: the workspace of the key stays{where}", late, tries)

        # 9 One app, two windows, two workspaces
        focus(a, "extra")
        doing[0] = "One app with a window on each of two workspaces"
        since = say("extra", "open")
        second = heard("extra", "opened", since)
        right = Tries()
        if second:
            t.sleep(1)
            self.cli("move-node-to-workspace", "--window-id", second, c, fail=False)
            t.track(self.known | {w["extra"], second})
            self.settle()
            focus(a, "extra")
            self.visit(c)
            self.cli("focus", "--window-id", second)
            self.settle()
            for i in range(tries * 2):
                ws, window = ((a, w["extra"]), (c, second))[i % 2]
                self.go([ws], "key", "", "way")
                t.sleep(0.3)
                got = keys()
                right.append(shown(ws) + ([] if t.top == window else ["another window is on top"])
                             + ([] if got and got[0][1] == window else [f"{got[0][0] if got else 'nobody'}{' on the other workspace' if got and got[0][0] == 'extra' else ''} got the key"]))
        self.tally(f"14 One app with a window on each of two workspaces: the right one in front, with the keys{where}", right, tries * 2)

        # 11 and 12 The front window goes with Command, M or W, while its app has another one on a hidden workspace
        elsewhere = {**{w[n]: n for n in self.where[c]}, second: "extra"}
        gone = {M: Tries(), W: Tries()}

        def goes(code, held, *left):
            """`left`: the test apps that stay on the workspace."""
            self.cli("move-node-to-workspace", "--window-id", w["extra"], a, fail=False)
            focus(a, "extra")
            doing[0] = f"Cmd-{'M' if code == M else 'W'} while the app has a window elsewhere"
            if t.top != w["extra"] or t.front != self.pids["extra"] or second not in t.rects or not self.hidden(t.rects[second]):
                self.notes.append("daily: Cmd-M or Cmd-W with another window elsewhere: one try left out, the two windows were not where they should be.")
                return gone[code].append(None)
            since = clock()
            if not press(code, held=held) or code == M and not heard("extra", "mini", since, "on"):
                return gone[code].append(None)
            t.sleep(max(0, since + 1.5 - clock()))
            seen = {elsewhere[int(i)]: e["t"] for e in reversed(t.events) if e["e"] == "win" and e["t"] >= since
                    for i, v in e["w"].items() if int(i) in elsewhere and v[5] and not self.hidden(v[1:5])}
            out = shown(a) + [f"{n} of workspace {c} seen {(at - since) * 1000:.0f} ms after the key" for n, at in seen.items()]
            if code == W and w["extra"] in t.rects and t.on.get(w["extra"], 1):  # The app keeps a closed window, so the list still has it
                out.append("the window did not close")
            out += to(*left)
            gone[code].append([f"Command let go after {held} ms, {'others left there' if left else 'the workspace empty'}: {'; '.join(out)}"] if out else [])

        def again():
            """The minimised window comes back."""
            since = say("extra", "restore")
            heard("extra", "mini", since, "off")
            still()

        if second:
            for held in (30, 200, 30):
                goes(M, held, *self.where[a])
                again()

        # The only app of a workspace. Its own test apps go to another one meanwhile
        empty(True)
        still()
        if second:
            for held in (200, 30, 200):
                goes(M, held)
                again()
            for i in range(6):
                goes(W, (30, 200)[i % 2])
                if i == 5:
                    break
                visit(a)
                new = heard("extra", "opened", say("extra", "open"))
                if not new:
                    break
                w["extra"] = new
                t.track(self.known | {new, second})
                still()
        self.tally(f"14 Cmd-M while the app has a window elsewhere: the workspace stays, nothing else is seen, the keys stay there{where}", gone[M], 6)
        self.tally(f"14 Cmd-W of the last window while the app has one elsewhere: the same, nobody gets the key{where}", gone[W], 6)
        visit(a)
        away()

        # 2 and 3
        alone, closed, chosen = Tries(), Tries(), Tries()
        extra(a)
        for _ in range(tries):
            focus(a, "extra")
            doing[0] = "Cmd-H of the only app"
            place = t.rects.get(w["extra"])
            if not press(H):
                alone.append(None)
                continue
            t.sleep(1)
            if self.unhides:
                now = t.rects.get(w["extra"])
                alone.append(shown(a) + ([] if place and now and analyse.near(now, place) else [f"extra at {now and list(now)}, before {place and list(place)}"]) + to("extra"))
                continue
            alone.append(shown(a) + to())
            self.bring("extra")
            t.sleep(1)
        self.tally(f"14 Cmd-H of the only app{' (unhide is on): back at once in its place, with the keys' if self.unhides else ': the workspace stays, nobody gets the key'}{where}", alone, tries)
        away()
        last_window(False, closed, tries)
        last_window(True, chosen, tries)
        self.tally(f"14 Cmd-W of the last window: the workspace stays, nobody gets the key{where}", closed, tries)
        self.tally(f"14 Cmd-W and Tab with Command held: the chosen app is followed{where}", chosen, tries)
        empty(False)
        self.visit(a)
        self.settle()
        self.tally(f"14 Afterwards every window is where it was{where}", [self.faults(a)], 1)

    def part_kill(self):
        """The window manager is killed and started again: twice 5 s after a switch, once 1.5 s and once 30 ms after one.
        It writes down 3 s after a change what a restart needs, so only after that the workspace has to be the same.
        Only on a hosted Mac: until it runs again, the windows of the other workspaces stay out of sight."""
        if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
            raise Stop("the part 'kill' is only for a hosted Mac")
        t, at = self.tool, self.lab_ws("chat")
        known = {w: x["app"] for p in self.places.values() for w, x in p["windows"].items()}
        before = {w: v[0] for w, v in self.listed().items()}
        front, members, places, hidden, soon = Tries(), Tries(), Tries(), 0, "none"
        for rest in (5, 5, 1.5, 0):
            hurry = not rest
            self.visit(self.lab_ws("plain"))
            t.sleep(1)
            if hurry:
                tag = t.tag()
                self.send(at, tag)
                self.shows(at)
                t.when("go", tag)
                t.sleep(0.03)
            else:
                self.visit(at)
                t.sleep(rest)
            old, self.down = self.wm, True
            t.both("wm 0")  # Or its end would stop the run
            os.kill(old, signal.SIGKILL)
            t.sleep(1.5)
            hidden = max(hidden, sum(w in t.rects and self.hidden(t.rects[w]) for w in known))
            self.launch()
            t.sleep(3)
            shown = self.current()
            if rest == 1.5:
                soon = shown
            if rest == 5:
                front.append([] if shown == at else [f"workspace {shown}, not {at}"])
            now = {w: v[0] for w, v in self.listed().items()}
            when = {5: "", 1.5: "1.5 s after a switch: ", 0: "30 ms after a key: "}[rest]
            members.append([f"{when}{known[w]} on workspace {now.get(w, 'none')}, not {before[w]}" for w in known if now.get(w) != before.get(w)])
            wrong = []
            for ws in self.places:
                self.visit(ws)
                wrong += [when + f for f in self.faults(ws)]
            places.append(wrong)
        self.rows.append(["8 Killed: windows out of sight until it runs again", f"{hidden} of {len(known)}", "nobody can bring them back then", "info"])
        self.tally("8 Killed 5 s after a switch and started again: the same workspace in front", front, 2)
        self.rows.append(["8 Killed 1.5 s after a switch and started again: workspace in front", f"{soon}, it was {at}", "saved 3 s after a change", "info"])
        self.tally("8 Killed and started again: every window on its workspace", members, 4)
        self.tally("8 Killed and started again: every window in its place", places, 4)

    def part_life(self):
        t = self.tool
        known = {w: x["app"] for p in self.places.values() for w, x in p["windows"].items()}
        corner = lambda: [f"{app} in a corner" for w, app in known.items() if w in t.rects and self.hidden(t.rects[w])]
        before, at = {w: v[0] for w, v in self.listed().items()}, self.lab_ws("chat")

        before_shown = [ws for ws in self.shown.values() if ws in self.places]

        def same():
            now = {w: v[0] for w, v in self.listed().items()}
            moved = [f"{known[w]} on workspace {now.get(w, 'none')}, not {before[w]}" for w in known if now.get(w) != before.get(w)]
            places = []
            for ws in before_shown:  # First what every display showed, then all
                self.visit(ws)
            for ws in self.places:
                self.visit(ws)
                places += self.faults(ws)
            return moved, places

        for ws in [ws for d, ws in self.shown.items() if d != self.display_of[at]] + [at]:
            self.visit(ws)
        self.paused = True
        self.cli("enable", "off")
        t.sleep(2)
        out = corner()
        self.cli("enable", "on")
        self.paused = False
        t.sleep(2)
        shown = self.current()
        moved, places = same()
        self.tally("8 Paused: no window in a corner", [out])
        self.tally("8 Resumed: the same workspace in front", [[] if shown == at else [f"workspace {shown}, not {at}"]])
        self.tally("8 Resumed: every window on its workspace and in its place", [moved + places])
        self.visit(at)
        self.down = True
        old = self.wm
        t.tell("leave")
        end = clock() + 12
        while clock() < end:
            t.sleep(0.1)
            try:
                os.kill(old, 0)
            except ProcessLookupError:
                break
        else:
            self.down = False
            self.rows.append(["8 WorkspaceMenu quits when asked", "not within 12 s", "", "FAIL"])
            t.tell(f"wm {old}")
            return
        t.sleep(1.5)
        out = corner()
        self.launch()
        t.sleep(3)
        shown = self.current()
        moved, places = same()
        self.tally("8 Quit: no window in a corner", [out])
        self.tally("8 Started again: the same workspace in front", [[] if shown == at else [f"workspace {shown}, not {at}"]])
        self.tally("8 Started again: every window on its workspace", [moved])
        self.tally("8 Started again: every window in its place", [places])

    # ---- the scrolling layout

    def saved(self):
        """The window manager's own stored settings, only read."""
        p = subprocess.run(["/usr/bin/defaults", "export", "local.cliecy.WorkspaceMenu", "-"], capture_output=True, timeout=10)
        try:
            return json.loads(plistlib.loads(p.stdout)["workspaceMenu.windowModes"])
        except (KeyError, ValueError, plistlib.InvalidFileException):
            return {}

    def unscroll(self):
        """The layout from before. 'arrange undo' does not take back a kept layout, so the old one is chosen again."""
        if self.scrolled:
            ws, old, before = self.scrolled
            self.cli("arrange", "--workspace", ws, old)
            self.scrolled = None
            time.sleep(0.3)
            now = self.saved().get("workspaces", {}).get(ws)
            if now != before:
                self.notes.append(f"The stored setting of workspace {ws} is not as before: {json.dumps(now)}, it was {json.dumps(before)}.")
            self.rows.append(judge.count("S The owner's setting is as before", "0 wrong", int(now != before), 1, 1))

    def chord(self, *words, empty=False):
        """Presses the owner's own key for a command, for example focus left. Whether there is one and it was sent.
        `empty`: also with no test app in front, on the way back from an empty workspace."""
        for name, command in self.binding.items():
            parts = command.split() if isinstance(command, str) else []
            *mods, last = name.split("-")
            if parts[:1] == [words[0]] and parts[-1:] == [words[-1]] and "alt" in mods and set(mods) <= {"alt", "shift", "ctrl"} and last in KEYS:
                tag = self.tool.tag()
                self.tool.tell(f"chord {KEYS[last]} {'+'.join(mods)} {tag}{' empty' if empty else ''}")
                end = clock() + 2
                while clock() < end:
                    for e in reversed(self.tool.events[-200:]):
                        if e.get("tag") == tag:
                            return e["e"] == "go"
                    self.tool.sleep(0.002)
                return False
        note = f"No key for '{' '.join(words)}' was found, so the command was sent instead."
        if note not in self.notes:
            self.notes.append(note)
        self.cli(*words, fail=False)
        return True

    def part_strip(self):
        t, title = self.tool, "S Scrolling layout"
        settings = self.saved()
        kept = settings.get("workspaces", {})
        # Choosing 'free' again gives back exactly this, and nothing else is as certain
        exact = lambda v: v and v.get("freeTiling") is True and v.get("keepLayout") is True and not {"tiling", "ratios", "layoutStacked", "scrolling"} & set(v)
        width = lambda ws: self.displays[self.display_of[ws]]["area"][2]
        usable = sorted((ws for ws in self.own_ws if ws in self.places and exact(kept.get(ws))), key=width, reverse=True)
        if not usable:
            self.notes.append(f"{title}: no empty workspace has a stored layout that can be put back exactly (Keep layout with Free tiling).")
            self.rows.append(judge.count(title, "0 wrong", 0, 0, 1))
            return
        ws = usable[0]
        if self.keyless:
            self.notes.append(f"{title}: tried on display {self.display_of[ws] + 1} only. {', '.join(self.keyless)} have no stored layout, and the app cannot be told to forget a new one.")
        names = ["plain", "chat", "mate", "web", "slider"]
        ids = {self.windows[n]: n for n in names}
        old_places = {n: self.lab_ws(n) for n in self.windows}
        self.cli("workspace", ws)
        self.settle()
        for n in names:
            if old_places[n] != ws:
                self.cli("move-node-to-workspace", "--window-id", self.windows[n], ws)
        for n in self.where[ws]:
            if n not in names:
                self.cli("move-node-to-workspace", "--window-id", self.windows[n], next(w for w in self.own_ws if w != ws))
        self.settle()
        self.scrolled = ws, "free", kept[ws]
        try:
            self.cli("arrange", "--workspace", ws, "scrolling")
        except Stop as e:
            if "refused" not in str(e):
                raise
            self.scrolled = None
            self.notes.append(f"{title}: this build has none ({e}).")
            self.rows.append(judge.count(title, "0 wrong", 0, 0, 1))
        else:
            self.settle(0.6)
            self.strip_steps(ws, ids)
            self.unscroll()
        # Everything back, for the parts after this one
        for home in self.own_ws:
            self.stand(home)
            self.settle()
            for n, at in old_places.items():
                if at == home:
                    self.cli("move-node-to-workspace", "--window-id", self.windows[n], home)
        t.track(self.known)
        self.settle()
        for home in self.own_ws:
            if home in self.places:
                self.learn(home)
        self.add_scene()

    def strip_steps(self, ws, ids):
        t = self.tool
        d = self.display_of[ws]
        display, others = self.displays[d], [o["screen"] for i, o in enumerate(self.displays) if i != d]
        look = lambda: {w: list(t.rects[w]) for w in ids if w in t.rects}
        shown = lambda: {w: r for w, r in look().items() if not self.hidden(r)}
        wrong = lambda: judge.strip_faults(look(), t.top, ids, display, others, self.strip_gaps) + self.faults(ws, set(self.windows.values())) + self.wall_seen(d, shown(), unseen)
        rows, unseen, blind = {}, [], {}

        def step(row, *extra, least=0.35):
            """`extra`: more faults, or functions that are asked once everything is still and give one or None."""
            self.settle(least)
            unseen.clear()
            rows.setdefault(row, Tries()).append(wrong() + [x for x in (e() if callable(e) else e for e in extra) if x])
            if unseen:
                blind.setdefault(row, []).append(unseen[0])

        def there(name):  # Not `visit`, which waits for the places from before the windows were gathered here
            self.cli("workspace", name)
            self.settle()

        def press(*words):
            self.answers()
            if not self.chord(*words):
                self.notes.append(f"The key for '{' '.join(words)}' was not sent: another program was in front.")

        def beside(way):
            """The display on that side, if the owner's key goes on to it."""
            x, y, width, height = display["screen"]
            command = next((c for c in self.binding.values() if isinstance(c, str) and c.split()[:1] == ["focus"] and c.split()[-1] == way), "")
            if "all-monitors" not in command:
                return None
            on = [(i, o["screen"]) for i, o in enumerate(self.displays) if i != d and min(y + height, o["screen"][1] + o["screen"][3]) > max(y, o["screen"][1])]
            return next((i for i, o in on if (o[0] >= x + width if way == "right" else o[0] + o[2] <= x)), None)

        ends = {}  # The outermost column on each side, once it is known

        def walk(way):
            """The windows that get the focus on the way to that end. It stops at the last column: one more key would go
            on to the next display. The first walk to a side finds that end, and its last key is the one check of it."""
            seen = [t.top]
            while len(seen) <= len(ids) and t.top != ends.get(way):
                press("focus", way)
                self.settle(0.35)
                if self.current() != ws or t.top == seen[-1]:
                    over(way, seen[-1])
                    break
                seen.append(t.top)
                rows.setdefault("each step of the walk", Tries()).append(wrong())
            return seen

        def over(way, column):
            """After the key past the last column: where it went, and the way back."""
            there, at, out = beside(way), self.current(), []
            if there is None:
                if at != ws:
                    out.append(f"the {way} end was left, workspace {at} shown")
            elif self.display_of.get(at) != there:
                out.append(f"over the {way} end came workspace {at}, not the display beside")
            if at != ws:
                self.answers()
                if not self.chord("focus", "left" if way == "right" else "right", empty=True):
                    out.append("the key back was not sent")
                self.settle(0.5)
                if self.current() != ws:
                    out.append(f"back came workspace {self.current()}, not {ws}")
                elif t.top != column:
                    out.append(f"back came {ids.get(t.top, 'another window')}, not {ids[column]}")
                self.cli("focus", "--window-id", column)
                self.settle()
            rows.setdefault("past the last column to the display beside, and back to the same column", Tries()).append(out + wrong())

        def middle():
            """Focus on a column with others on both sides."""
            walk("left")
            for _ in range(2):
                press("focus", "right")
                self.settle()

        self.cli("focus", "--window-id", next(iter(ids)))
        self.settle()
        gaps = judge.strip_gaps(shown())
        self.strip_gaps = (gaps[0][0] if gaps[0] else None, gaps[1][0] if gaps[1] else None)
        step("laid out")
        for way in ("left", "right"):
            ends[way] = walk(way)[-1]
        for _ in range(2):
            walk("left")
            passed = walk("right")
            back = walk("left")
            rows.setdefault("the walk passes every column, and back the same way", Tries()).append(
                ([] if set(passed) == set(ids) else [f"{len(set(passed))} of {len(ids)} windows had the focus"]) + ([] if back == passed[::-1] else ["another order on the way back"]))
        for _ in range(3):
            middle()
            before = look()
            size = lambda: t.rects[t.top][2]
            was = size()
            press("resize", "width", "+100")
            step("wider", lambda: size() <= was and "the column did not get wider")
            wide = size()
            press("resize", "width", "-100")
            step("narrower", lambda: size() >= wide and "the column did not get narrower", lambda: abs(size() - was) > 2 and f"{size()} wide, not {was} as before")
            order = lambda: [w for w, _ in sorted(shown().items(), key=lambda x: x[1][0])]
            start = order()
            press("move", "right")
            step("a column moved")
            moved = order()
            press("move", "left")
            step("and moved back", moved == start and "nothing had moved", lambda: t.rects[t.top][2] != before[t.top][2] and "another width than before")
            mine = t.top
            press("join-with", "right")
            stack = lambda: [w for w, r in shown().items() if w != mine and r[0] == t.rects[mine][0]]
            step("stacked", lambda: len(stack()) != 1 and f"{len(stack()) + 1} windows in the column, not 2")
            press("move", "left")
            step("unstacked", lambda: stack() and "still in one column")
        for _ in range(3):
            middle()
            known = dict(ids)
            taken = self.start_app("extra", ws, must=False)
            t.tell("own " + " ".join(map(str, self.pids.values())))
            extra = self.windows["extra"]
            ids[extra] = "extra"
            t.track(self.known | {extra})
            self.wait_pictured("extra")
            step("one opened", not taken and "not taken in 4 s")
            if taken:
                self.cli("focus", "--window-id", extra)
                step("the new one has the focus", lambda: t.top != extra and "another window is in front")
                self.cli("close", "--window-id", extra)
            ids.pop(extra)
            t.track(self.known)
            step("one in the middle closed", lambda: set(look()) != set(known) and "another window is gone, too", least=0.6)
            t.tell(f"end {self.pids['extra']}")
            t.sleep(0.4)
            self.windows.pop("extra")
            if not self.is_ours(self.pids["extra"], "extra"):
                self.pids.pop("extra")
        # Another workspace of the same display, so that this one is hidden
        away = next((o for o in [*self.own_ws, *self.owner_ws] if o != ws and o in self.places and self.display_of[o] == d), None)
        gone = lambda: [f"{ids[w]} still visible" for w in shown()]
        for _ in range(5 if away else 0):
            middle()
            before, front = look(), t.top
            there(away)
            left = gone()
            there(ws)
            step("away and back", *left, *[f"{ids[w]} at {r}, not {before[w]}" for w, r in look().items() if not analyse.near(r, before[w])], t.top != front and "another window has the focus")
            walk("left")
            press("focus", "right")
            press("focus", "right")  # This one scrolls
            t.sleep(0.04)
            there(away)
            left = gone() + ([] if self.current() == away else [f"workspace {self.current()} shown, not {away}"])
            there(ws)
            step("switched away in the middle of a scroll", *left)
        for _ in range(3):
            walk("left")
            hidden = [w for w, r in look().items() if self.hidden(r)]
            if not hidden:
                rows.setdefault("the app of a hidden column comes forward", Tries()).append(None)
                continue
            target = hidden[len(rows.get("the app of a hidden column comes forward", [])) % len(hidden)]
            t.sleep(1)  # Later than what a switch still answers for
            self.bring(ids[target])
            step("the app of a hidden column comes forward", least=0.8)
            rows["the app of a hidden column comes forward"][-1] += [] if t.top == target else [f"{ids[target]} is not in front"]
        if not away:
            rows["away and back"] = [None]
        for row, tries in rows.items():
            self.tally(f"S Scrolling: {row}", tries, len(tries))
        for row, names in blind.items():
            self.rows.append([f"S Scrolling: {row}, by its colours", f"{len(names)} of {len(rows[row])} not seen", "0 wrong", "not measured"])
            self.notes.append(f"S Scrolling: {row}: in {len(names)} of {len(rows[row])} tries no picture with Lab-{names[0]} came in 2 s, so its colours say nothing there. The window list was judged.")

    def pictured(self, d):
        """The programs that the pictures of display `d` show: those of the last filter that a picture was made with."""
        return next((set(e["own"]) for e in reversed(self.tool.events) if e["e"] == "filter" and e["d"] == d and e["ok"]), set())

    def wait_pictured(self, name, most=2):
        """Until the pictures of every display show this app, too."""
        end = clock() + (most if self.blank else 0)
        while clock() < end and not all(self.pids[name] in self.pictured(int(d)) for d in self.blank):
            self.tool.sleep(0.01)

    def wall_seen(self, d, windows, unseen=None):
        """Whether the wallpaper shows at two points side by side where the windows are by the list. Where a window
        stands whose app is in no picture yet, nobody can say; it goes to `unseen`."""
        seen = next((e["c"] for e in reversed(self.tool.events) if e["e"] == "seen" and e["d"] == d), None)
        blank = self.blank.get(str(d))
        if not seen or not blank or str(d) not in self.wallpaper:
            return []
        points = analyse.grid(self.displays[d]["area"])
        names, there = {w: n for n, w in self.windows.items()}, self.pictured(d)
        new = {w: r for w, r in windows.items() if self.pids.get(names.get(w)) not in there}
        if unseen is not None:
            unseen += [names.get(w, f"window {w}") for w in new]
        open_ = {i for i, p in enumerate(points) if any(analyse.covers(r, p) for r in windows.values()) and not any(analyse.covers(r, p) for r in new.values()) and judge.is_blank(seen[i], blank[i], 3)}
        beside = judge.neighbours(points)
        return ["wallpaper where a window should be"] if any(open_ & set(beside[i]) for i in open_) else []

    def add_scene(self):
        scene = self.scene()
        scene["eyes"] = self.info["pictures"]
        scene["blank"] = self.blank
        scene["wallpaper"] = self.wallpaper
        self.scenes.append(scene)

    def run(self):
        self.begin()
        self.add_scene()
        for part in self.parts:
            print(f"{part} …", flush=True)
            self.done.append(part)
            getattr(self, f"part_{part}")()

    def finish(self, stopped):
        if not self.tool:
            return
        raw = {"label": self.label, "parts": self.done, "stopped": stopped, "info": self.info, "scenes": self.scenes, "events": sorted(self.tool.events, key=lambda e: e["t"]),
               "apps": sorted((e for name in self.pids for e in self.read(name)), key=lambda e: e["t"]), "switches": self.switches, "rows": self.rows, "notes": self.notes, "faulty": self.faulty, "looked": self.looked}
        (self.out / "raw.json").write_text(json.dumps(raw))
        return report(self.out)


def report(folder):
    """Judges a raw.json (again), and puts the last run of another label beside it."""
    raw = json.loads((folder / "raw.json").read_text())
    if not raw["scenes"]:
        print(f"Stopped before the first check: {raw['stopped']}. What the recorder saw: {folder}/raw.json")
        return [], []
    for s in raw["scenes"]:  # JSON has no numbers as keys
        for w in s["windows"].values():
            w["color"] = APPS[w["role"]][1] if w["role"] in APPS else None
        s["windows"] = {int(w): v for w, v in s["windows"].items()}
        for p in s["workspaces"].values():
            p["windows"] = {int(w): v for w, v in p["windows"].items()}
    judged, last = [], raw["events"][-1]["t"]
    raw["covers"] = [judge.covers(judge.on(raw["events"], d), last) for d in range(len(raw["scenes"][-1]["displays"]))]
    for w in raw["switches"]:
        if w["group"] == "way":
            continue
        scene = raw["scenes"][w["scene"]]
        scene = {**scene, "covers": raw["covers"], "eyes": scene["eyes"] and judge.watching(raw["events"], scene["workspaces"][w["to"]]["display"], w["start"], w["end"])}
        names = {v["role"]: v["role"].rsplit(" ", 1)[0] if v["silent"] else v["role"] for v in scene["windows"].values()}
        judged.append({**judge.switch(raw["events"], raw["apps"], scene, w), "names": names})
    rows = judge.rows({**raw, "switches": judged, "displays": raw["scenes"][-1]["displays"]})
    (folder / "rows.json").write_text(json.dumps(rows, indent=1))
    others = sorted((p for p in RESULTS.glob("*/*/rows.json") if p.parent.parent.name != raw["label"] and p.parent.name < folder.name), key=lambda p: p.parent.name)
    # For every part the last run of another label that had it
    then, other = [], others[-1].parent.parent.name if others else None
    for p in reversed([p for p in others if p.parent.parent.name == other]):
        then += [r for r in json.loads(p.read_text()) if r[0] not in {t[0] for t in then}]
    text = [f"# {raw['label']}, {raw['info']['macOS']}, {folder.name}", ""]
    if raw["stopped"]:
        text += [f"**Stopped early: {raw['stopped']}.** What was measured until then:", ""]
    (folder / "table-full.md").write_text(judge.table(raw["label"], rows, other, then, short=False) + "\n")
    text += [judge.table(raw["label"], rows, other, then), ""]
    text += [f"- Display {i + 1}: {d['name']}, {d['screen'][2]:.0f}x{d['screen'][3]:.0f}, {d['hz']} Hz" for i, d in enumerate(raw["info"]["displays"])]
    text += [f"- {n}" for n in dict.fromkeys(raw["notes"])]
    for of, what in (("places", "where the windows are"), ("order", "their order and covers"), (None, "everything")):
        rate = [e for e in raw["events"] if e["e"] == "rate" and e.get("of") == of]
        if rate:
            text.append(f"- Recorder, {what}: one look every {analyse.middle([e['median'] for e in rate])} ms, 99 of 100 within {analyse.middle([e['p99'] for e in rate])} ms, longest pause {max(e['max'] for e in rate)} ms.")
    text.append("- 'a to b': the recorder paused in between, so the value lies in that range. FAIL only if even the lower end is over the limit, 'not measured' if the limit lies inside the range.")
    bad = [judge.why(w) for w in judged if not w["ok"]]
    if bad:
        text += ["", f"Wrong at the end ({len(bad)}):", *[f"- {b}" for b in bad[:25]]]
    touched = [w for w in judged if w["other"] and w["kind"] == "switch" and w["group"] != "burst"]
    if touched:
        text += ["", f"Changes on the other display ({len(touched)}):", *[f"- {'-'.join(w['path'])} at {w['go']:.3f}: {'; '.join(w['other'][:4])}" for w in touched[:25]]]
    shown = [w for w in judged if w["group"] != "burst" and w["measured"] and (w["bare_sure"] or w["slides"])]
    if shown:
        text += ["", f"Bare or sliding ({len(shown)}):", *[f"- {'-'.join(w['path'])} at {w['go']:.3f}, display {w['display'] + 1}: bare {w['bare_sure'] or 0:g} ms"
                 + "".join(f", {w['names'].get(r, r)} {x['steps']} steps in {x['slide_ms']} ms" for r, x in w["windows"].items() if x["steps"] > 1) for w in shown[:25]]]
    (folder / "table.md").write_text("\n".join(text) + "\n")
    print("\n".join(text) + f"\n\nAll rows: {folder}/table-full.md")
    return rows, judged


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith("-"):
        sys.exit("gate.sh <label> [" + " ".join(PARTS + ONE_DISPLAY) + "]  |  gate.sh build  |  gate.sh table <label>")
    if sys.argv[1] == "build":
        return build()
    if sys.argv[1] == "table":
        return report(max((p.parent for p in RESULTS.glob(f"{sys.argv[2]}/*/raw.json")), key=lambda p: p.name))
    label, parts = sys.argv[1], sys.argv[2:] or PARTS
    if "/" in label or label.startswith(".") or set(parts) - set(PARTS + ONE_DISPLAY):
        sys.exit("A label without slashes, and parts out of: " + " ".join(PARTS + ONE_DISPLAY))
    sys.exit(2 if go(label, parts)[1] else 0)


def go(label, parts):
    """One run with its report: (gate, why it stopped, (rows, judged switches))"""
    RESULTS.mkdir(exist_ok=True)
    gate, stopped = Gate(label, parts), None

    def halt(signum, frame):
        raise Stop("asked to stop")
    for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, halt)
    try:
        gate.run()
    except Stop as e:
        stopped = str(e)
    except Exception as e:
        traceback.print_exc()
        stopped = f"the gate itself failed: {e}"
    finally:
        gate.end()
    if stopped:
        print(f"STOPPED: {stopped}", file=sys.stderr)
    return gate, stopped, gate.finish(stopped) or ([], [])


if __name__ == "__main__":
    main()
