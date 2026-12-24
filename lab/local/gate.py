"""The switching checks on a Mac in use. gate.sh starts this; README.md here says what it does and does not touch."""
import json, os, pathlib, signal, subprocess, sys, threading, time, tomllib, traceback

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import analyse, judge
from make_apps import bundle, compile_all

BUILD, RESULTS, EVENTS = here / "build", here / "results", here / "build/events"
TOOL = BUILD / "GateTool"
IDLE = float(os.environ.get("GATE_IDLE", 30))  # Seconds without a key, click or scroll before it starts
CODES = {"1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "10": 29, "S": 1}
PARTS = ["switch", "burst", "keys", "move", "load", "energy", "life"]
READY = {"switch", "burst"}  # The others are not written yet
# Colours are far apart and none is dark: black is where none of these apps is.
APPS = {
    "plain": ({}, (60, 90, 230)),
    "chat": ({"assist": True, "delay": 3, "size_delay": 17, "min_width": 620}, (230, 50, 50)),
    "mate": ({}, (40, 190, 80)),
    "web": ({"assist": True, "delay": 1, "size_delay": 8, "min_width": 500}, (230, 210, 40)),
    "narrow": ({"min_width": 900}, (200, 60, 210)),
    "slider": ({"assist": True}, (60, 210, 220)),
}
SETS = [["plain"], ["chat", "mate"], ["web", "narrow"], ["slider"]]
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)


class Stop(Exception):
    pass


def build():
    compile_all({"LabApp": here.parent / "LabApp.swift", "GateTool": here / "GateTool.swift"}, BUILD)
    for name, (k, color) in APPS.items():
        bundle(BUILD, name, k, color, "lab.gate", {"LabEvents": str(EVENTS)})
    print(f"Built in {BUILD}")


class Tool:
    """The recorder. Everything that waits goes through here, so a person's touch stops the run at once."""

    def __init__(self):
        self.events, self.rects, self.on, self.owners, self.changed, self.stopped = [], {}, {}, {}, 0, None
        self.armed, self.count, self.watched = True, 0, set()
        self.process = subprocess.Popen([str(TOOL), "record"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, start_new_session=True)
        threading.Thread(target=self._read, daemon=True).start()
        self.pid = self.process.pid

    def _read(self):
        for line in self.process.stdout:
            e = json.loads(line)
            self.events.append(e)
            kind = e["e"]
            if kind == "win":
                if not self.watched or self.watched & {int(w) for w in [*e["w"], *e["gone"]]}:
                    self.changed = e["t"]
                for w in e["gone"]:
                    self.rects.pop(w, None)
                    self.on.pop(w, None)
                for w, v in e["w"].items():
                    self.owners[int(w)], self.rects[int(w)], self.on[int(w)] = v[0], v[1:5], v[5]
            elif kind in ("front", "top", "cover"):
                self.changed = e["t"]
            elif kind in ("person", "locked", "wm gone", "refused") and not self.stopped:
                self.stopped = {"person": "somebody touched the Mac", "locked": "the screen is locked", "wm gone": "WorkspaceMenu ended",
                                "refused": f"an input was refused: {e.get('why')}"}[kind]
        self.stopped = self.stopped or "the recorder ended"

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
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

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
        """Until `arrived` and nothing has moved for `still` seconds, at least `least` and at most `most` after `start`."""
        while clock() - start < most:
            self.check()
            if clock() - start > least and clock() - max(self.changed, start) > still and arrived():
                break
            time.sleep(0.005)
        return clock()


class Gate:
    def __init__(self, label, parts):
        self.label, self.parts, self.done = label, parts, []
        self.out = RESULTS / label / time.strftime("%Y%m%d-%H%M%S")
        self.tool, self.pids, self.windows, self.helpers = None, {}, {}, []
        self.switches, self.scenes, self.notes, self.rows = [], [], [], []
        self.home = self.home_window = None
        self.places = {}   # workspace: what it shows when all is well
        self.own_ws, self.owner_ws, self.where = [], [], {}
        self.eyes = False

    # ---- the window manager

    def cli(self, *args, fail=True):
        try:
            p = subprocess.run([self.command, *map(str, args)], capture_output=True, text=True, timeout=4)
        except subprocess.TimeoutExpired:
            raise Stop("WorkspaceMenu does not answer")
        if p.returncode and fail:
            raise Stop(f"WorkspaceMenu refused '{' '.join(map(str, args))}': {p.stderr.strip()[:200]}")
        return p.stdout.strip()

    def current(self):
        return self.cli("list-workspaces", "--focused")

    def listed(self):
        """{window: (workspace, pid, app)} as the window manager sees it. No titles."""
        rows = [r.split("|", 3) for r in self.cli("list-windows", "--all", "--format", "%{window-id}|%{workspace}|%{app-pid}|%{app-name}").splitlines()]
        return {int(r[0]): (r[1], int(r[2]), r[3]) for r in rows}

    def bound(self):
        """The workspaces that Option and a key really switches to, from the config file itself."""
        path = pathlib.Path(self.cli("config", "--config-path")).expanduser()
        binding = tomllib.loads(path.read_text()).get("mode", {}).get("main", {}).get("binding", {})
        name = lambda ws: "0" if ws == "10" else ws.lower()
        return {ws for ws in CODES if binding.get(f"alt-{name(ws)}") in (f"workspace {ws}", [f"workspace {ws}"])}

    # ---- before and after

    def begin(self):
        if not TOOL.exists() or not all((BUILD / f"Lab-{n}.app").exists() for n in APPS):
            raise Stop("run 'gate.sh build' first")
        info = json.loads(subprocess.run([str(TOOL), "idle"], capture_output=True, text=True, timeout=20).stdout)
        posted = RESULTS / "last-input"  # Our own keys count as a touch for macOS
        last = float(posted.read_text()) if posted.exists() else 0
        if info["locked"]:
            raise Stop("the screen is locked")
        if info["idle"] < IDLE and clock() - info["idle"] > last + 0.5:
            raise Stop(f"somebody used the Mac {info['idle']:.0f} s ago (GATE_IDLE={IDLE:.0f})")
        if info["displays"] != 1:
            raise Stop(f"{info['displays']} displays are connected; this gate can judge one")
        if len(info["wm"]) != 1:
            raise Stop(f"{len(info['wm'])} copies of WorkspaceMenu are running, not one")
        if not info["accessibility"]:
            raise Stop("this terminal has no Accessibility permission, so no key can be pressed")
        self.info, self.wm = info, info["wm"][0]
        self.command = f"{info['app']}/Contents/Helpers/aerospace"
        self.home = self.current()
        if not self.home or self.cli("list-modes", "--current") != "main":
            raise Stop("WorkspaceMenu is paused or in another mode")
        self.home_window = self.cli("list-windows", "--focused", "--format", "%{window-id}", fail=False)
        self.keys = self.bound()
        before = self.listed()
        used = {ws for ws, _, _ in before.values()}
        free = [ws for ws in ("5", "8", "10", "S", "7", "6", "4", "3", "2", "1", "9") if ws not in used and ws in self.keys and ws != self.home]
        if len(free) < 3:
            raise Stop(f"only {len(free)} workspaces with a shortcut are empty; 3 are needed")
        self.own_ws = free[:4]
        self.owner_ws = sorted(used, key=lambda w: (len(w), w))
        self.out.mkdir(parents=True)
        subprocess.Popen(["/usr/bin/caffeinate", "-di", "-w", str(os.getpid())])
        self.tool = Tool()
        self.tool.tell(f"wm {self.wm}")
        self.tool.tell("display " + " ".join(map(str, info["screen"])))
        self.tool.sleep(0.6)
        if not any(e["e"] == "up" for e in self.tool.events):
            raise Stop("the recorder did not start")
        self.start_apps()

    def start_apps(self):
        EVENTS.mkdir(parents=True, exist_ok=True)
        plan = {ws: [] for ws in self.own_ws}
        for i, names in enumerate(SETS):
            plan[self.own_ws[i % len(self.own_ws)]] += names
        for ws, names in plan.items():
            for name in names:
                self.start_app(name, ws)
            self.tool.sleep(0.2)
        self.tool.tell("own " + " ".join(map(str, self.pids.values())))
        for name, (k, _) in APPS.items():
            if k.get("assist"):
                self.tool.tell(f"assist {self.pids[name]}")
        self.where = plan
        if self.info["pictures"]:
            self.tool.tell("eyes")
            end = clock() + 5
            while clock() < end and not any(e["e"] == "eyes" for e in self.tool.events):
                self.tool.sleep(0.05)
            self.eyes = any(e["e"] == "eyes" and e["ok"] for e in self.tool.events)
        if not self.eyes:
            self.notes.append("Colours could not be read (no Screen Recording permission for this terminal, or the stream failed), so check 1 rests on the window list alone.")
        else:
            points = analyse.grid(self.info["area"])
            self.tool.tell("points " + " ".join(f"{x},{y}" for x, y in points))
        for ws in [*self.own_ws, *self.owner_ws]:
            self.learn(ws)

    def start_app(self, name, ws):
        # New windows go to the workspace in front, so an empty one has to be there first: nobody else's window may move.
        self.cli("workspace", ws)
        self.tool.sleep(0.25)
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
        while clock() < end:
            at = self.listed().get(window)
            if at:
                if at[0] != ws:
                    self.cli("move-node-to-workspace", "--window-id", window, ws)
                self.windows[name] = window
                return
            self.tool.sleep(0.3)
        raise Stop(f"WorkspaceMenu did not take the window of {name}")

    def read(self, name):
        log = EVENTS / f"{name}.jsonl"
        return [json.loads(l) for l in log.read_text().split("\n")[:-1]] if log.exists() else []

    def learn(self, ws):
        """Goes there once and remembers what it shows. Every later visit has to look the same."""
        t = self.tool
        self.cli("workspace", ws)
        t.quiet(clock(), 0.7, 0.4, 3)
        if ws in self.own_ws:
            self.cli("focus", "--window-id", self.windows[self.where[ws][0]])
            t.quiet(clock(), 0.4, 0.3, 2)
        if self.current() != ws:
            raise Stop(f"workspace {ws} did not stay in front")
        screen = self.info["screen"]
        shown = {}
        for w, (at, pid, app) in self.listed().items():
            r = t.rects.get(w)
            if at == ws and r and t.on.get(w):
                if analyse.parked(r, screen):
                    self.notes.append(f"Before the first check: a window of {app} was already in a corner of workspace {ws}.")
                else:
                    shown[w] = {"rect": r, "pid": pid, "app": app}
        front = next((e["pid"] for e in reversed(t.events) if e["e"] == "front"), None)
        top = next((e["w"] for e in reversed(t.events) if e["e"] == "top"), None)
        if ws in self.own_ws and (len(shown) != len(self.where[ws]) or top != self.windows[self.where[ws][0]]):
            raise Stop(f"the test windows on workspace {ws} did not settle")
        if top not in shown or shown[top]["pid"] != front:
            self.notes.append(f"Workspace {ws} is left out: none of its windows was in front at the first visit.")
            return
        self.places[ws] = {"windows": shown, "focus": top}

    def scene(self):
        """What analyse.switch has to know. Roles are unique; names (apps) are only for the table."""
        names = {w: n for n, w in self.windows.items()}
        all_windows = {w: x for p in self.places.values() for w, x in p["windows"].items()}
        role = lambda w: names.get(w, f"{all_windows[w]['app']} {w}")
        return {"screen": self.info["screen"], "area": self.info["area"], "points": analyse.grid(self.info["area"]), "eyes": False,
                "colors": [list(c) for _, c in APPS.values()],
                "windows": {w: {"role": role(w), "pid": x["pid"], "silent": w not in names} for w, x in all_windows.items()},
                "workspaces": {ws: {"windows": {w: x["rect"] for w, x in p["windows"].items()}, "tiled": [], "focus": p["focus"]} for ws, p in self.places.items()}}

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
            t.process.stdin.write("blind\npoints\n")
            t.process.stdin.flush()
        except OSError:
            pass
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
                self.cli("workspace", self.home, fail=False)
                if self.home_window:
                    self.cli("focus", "--window-id", self.home_window, fail=False)
                time.sleep(0.5)
                if self.current() != self.home:
                    print(f"NOTE: workspace {self.home} did not come back to the front.")
        except Stop as e:
            print(f"NOTE: the workspace from before could not be restored: {e}")
        try:
            t.process.stdin.write("quit\n")
            t.process.stdin.flush()
            t.process.wait(3)
        except (OSError, subprocess.TimeoutExpired):
            t.process.kill()
        (RESULTS / "last-input").write_text(str(clock()) if not person else "0")

    def is_ours(self, pid, name):
        """The process still is the copy that was started, not somebody who got its number."""
        path = subprocess.run(["/bin/ps", "-o", "comm=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        return path == str(BUILD / f"Lab-{name}.app/Contents/MacOS/LabApp")

    # ---- the parts

    def go(self, path, how, part, group, gap=0.0, least=0.55, still=0.3, **more):
        """Asks for these workspaces `gap` seconds apart, waits until all is still and keeps what analyse needs."""
        t, tags, due = self.tool, [], clock()
        for ws in path:
            while clock() < due:
                time.sleep(0.001)
            due += gap
            tags.append(t.tag())
            t.tell(f"key {CODES[ws]} {tags[-1]}" if how == "key" else "\t".join(["run", tags[-1], self.command, "workspace", ws]))
        start, go = t.when("go", tags[0])["t"], t.when("go", tags[-1])["t"]
        want, screen = set(self.places[path[-1]]["windows"]), self.info["screen"]
        known = {w for p in self.places.values() for w in p["windows"]}
        arrived = lambda: all((w in t.rects and not analyse.parked(t.rects[w], screen)) == (w in want) for w in known)
        end = t.quiet(go, least, still, max(3.0, least + 0.5), arrived)
        self.switches.append({"part": part, "group": group, "how": how, "to": path[-1], "path": path, "gap": gap, "start": start, "go": go, "end": end,
                              "scene": len(self.scenes) - 1, **more})
        return self.switches[-1]

    def answers(self):
        if self.current() == "":
            raise Stop("WorkspaceMenu does not answer")

    def tour(self, places, count):
        """`count` switches in which every workspace follows every other one."""
        pairs = [(a, b) for i in range(1, len(places)) for a in places for b in [places[(places.index(a) + i) % len(places)]]]
        out, at, left = [], places[0], list(pairs)
        for _ in range(count):
            left = left or list(pairs)
            step = next((p for p in left if p[0] == at), None)
            if not step:
                step = (at, next(b for a, b in pairs if a == at))
            else:
                left.remove(step)
            out.append(step[1])
            at = step[1]
        return out

    def part_switch(self, part="switch", own=64, owner=42):
        ours = [ws for ws in self.own_ws if ws in self.places]
        theirs = [ws for ws in self.owner_ws if ws in self.places]
        for group, places, count in (("own", ours, own), ("owner", theirs, owner)):
            if len(places) < 2:
                self.notes.append(f"{group}: fewer than 2 workspaces to switch between.")
                continue
            self.go([places[0]], "cli", part, "way")
            for i, ws in enumerate(self.tour(places, count)):
                if i % 8 == 0:
                    self.answers()
                # The owner's apps are in front there, so no key is pressed: a command switches.
                self.go([ws], "key" if group == "own" else "cli", part, group)

    def part_burst(self, count=50):
        ours = [ws for ws in self.own_ws if ws in self.places]
        a, b, c = ours[:3]
        usable = lambda path: all(ws in self.keys and ws in self.places for ws in path)
        sorts = []
        if usable("43219"):
            sorts.append(("4-3-2-1-9, 40 ms", list("43219"), 0.04, 20))
        else:
            self.notes.append("The burst 4-3-2-1-9 was made with the test apps: one of these workspaces is empty or has no shortcut.")
        if usable("123"):
            sorts += [("1-2-3, 60 ms", list("123"), 0.06, 5), ("1-2-1, 60 ms", list("121"), 0.06, 5)]
        rest = count - sum(s[3] for s in sorts)
        sorts += [("own a-b-c, 60 ms", [a, b, c], 0.06, rest // 3), ("own a-b-a, 60 ms", [a, b, a], 0.06, rest // 3),
                  ("own back and forth, 90 ms", [a, b, a, b], 0.09, rest - 2 * (rest // 3))]
        turn = [s for i in range(max(s[3] for s in sorts)) for s in sorts if i < s[3]]  # Mixed, so one bad minute hits all sorts
        for name, path, gap, _ in turn:
            self.answers()  # Right before keys are pressed over the owner's windows
            w = self.go(path, "key", "burst", "burst", gap, least=2.5, still=0, burst=name)
            w["model"] = self.current()
            if w["model"] != path[-1]:
                self.go([path[-1]], "cli", "burst", "way")

    def run(self):
        self.begin()
        scene = self.scene()
        scene["eyes"] = self.eyes
        self.scenes.append(scene)
        for part in self.parts:
            if part not in READY:
                self.rows.append([f"- {part}", "–", "", "not measured"])
                continue
            print(f"{part} …", flush=True)
            self.done.append(part)
            getattr(self, f"part_{part}")()

    def finish(self, stopped):
        if not self.scenes:
            return
        raw = {"label": self.label, "parts": self.done, "stopped": stopped, "info": self.info, "scenes": self.scenes, "events": self.tool.events,
               "apps": sorted((e for name in self.pids for e in self.read(name)), key=lambda e: e["t"]), "switches": self.switches, "rows": self.rows, "notes": self.notes}
        (self.out / "raw.json").write_text(json.dumps(raw))
        report(self.out)


def report(folder):
    """Judges a raw.json (again), and puts the last run of another label beside it."""
    raw = json.loads((folder / "raw.json").read_text())
    for s in raw["scenes"]:  # JSON has no numbers as keys
        s["windows"] = {int(w): v for w, v in s["windows"].items()}
        for p in s["workspaces"].values():
            p["windows"] = {int(w): v for w, v in p["windows"].items()}
    judged = []
    for w in raw["switches"]:
        if w["group"] == "way":
            continue
        scene = raw["scenes"][w["scene"]]
        if w["group"] != "own":  # Colours are only read where every window is ours
            scene = {**scene, "eyes": False}
        names = {v["role"]: v["role"].rsplit(" ", 1)[0] if v["silent"] else v["role"] for v in scene["windows"].values()}
        judged.append({**judge.switch(raw["events"], raw["apps"], scene, w), "names": names})
    rows = judge.rows({**raw, "switches": judged})
    (folder / "rows.json").write_text(json.dumps(rows, indent=1))
    others = sorted((p for p in RESULTS.glob("*/*/rows.json") if p.parent.parent.name != raw["label"] and p.parent.name < folder.name), key=lambda p: p.parent.name)
    # For every part the last run of another label that had it
    then, other = [], others[-1].parent.parent.name if others else None
    for p in reversed([p for p in others if p.parent.parent.name == other]):
        then += [r for r in json.loads(p.read_text()) if r[0] not in {t[0] for t in then}]
    text = [f"# {raw['label']}, {raw['info']['macOS']}, {folder.name}", ""]
    if raw["stopped"]:
        text += [f"**Stopped early: {raw['stopped']}.** What was measured until then:", ""]
    text += [judge.table(raw["label"], rows, other, then), ""]
    text += [f"- {n}" for n in raw["notes"]]
    rate = [e for e in raw["events"] if e["e"] == "rate"]
    if rate:
        text.append(f"- Recorder: one look every {analyse.middle([e['median'] for e in rate])} ms, longest pause {max(e['max'] for e in rate)} ms.")
    bad = [judge.why(w) for w in judged if not w["ok"]]
    if bad:
        text += ["", f"Wrong at the end ({len(bad)}):", *[f"- {b}" for b in bad[:25]]]
    shown = [w for w in judged if w["measured"] and (w["partly_bare"] or 0) > 0 or w["slides"]]
    if shown:
        text += ["", f"Bare or sliding ({len(shown)}):", *[f"- {'-'.join(w['path'])} at {w['go']:.3f}: bare {w['partly_bare']} ms, "
                 + ", ".join(f"{w['names'].get(r, r)} {x['steps']} steps in {x['slide_ms']} ms" for r, x in w["windows"].items() if x["steps"] > 1) for w in shown[:25]]]
    (folder / "table.md").write_text("\n".join(text) + "\n")
    print("\n".join(text) + f"\n\nRaw data: {folder}")


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith("-"):
        sys.exit("gate.sh <label> [" + " ".join(PARTS) + "]  |  gate.sh build  |  gate.sh table <label>")
    if sys.argv[1] == "build":
        return build()
    if sys.argv[1] == "table":
        return report(max((p.parent for p in RESULTS.glob(f"{sys.argv[2]}/*/raw.json")), key=lambda p: p.name))
    label, parts = sys.argv[1], sys.argv[2:] or PARTS
    if "/" in label or label.startswith(".") or set(parts) - set(PARTS):
        sys.exit("A label without slashes, and parts out of: " + " ".join(PARTS))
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
    gate.finish(stopped)
    sys.exit(2 if stopped else 0)


if __name__ == "__main__":
    main()
