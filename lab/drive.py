"""Runs the scenes on a hosted runner and writes one JSON file per kind and build.

drive.py --apps <folder from make_apps.py> --builds <label>=<app bundle> ... --kinds d0 d60 ... --arrivals 20 --out <folder>"""
import argparse, copy, json, os, pathlib, subprocess, sys, threading, time, traceback
import analyse
from analyse import grid, slots
from kinds import BURST, HELPERS, KIND, KINDS, own_app
from managers import MANAGERS, run

DIGITS = {"1": 18, "2": 19, "3": 20, "4": 21, "9": 25}
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)  # The same clock as systemUptime and the recorder
CHROMIUM = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
EVENTS = pathlib.Path("/tmp/lab/events")


class Recorder:
    def __init__(self, tool):
        self.events, self.changed, self.rects, self.owners = [], 0, {}, {}
        self.process = subprocess.Popen([tool, "record"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            e = json.loads(line)
            self.events.append(e)
            if e["e"] in ("win", "front"):
                self.changed = e["t"]
                for w in e.get("gone", []):
                    self.rects.pop(w, None)
                self.owners |= {int(w): v[0] for w, v in e.get("w", {}).items()}
                self.rects |= {int(w): v[1:5] for w, v in e.get("w", {}).items()}

    def tell(self, line):
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

    def go(self, tag):
        for _ in range(2000):
            for e in reversed(self.events[-200:]):
                if e["e"] == "go" and e["tag"] == tag:
                    return e["t"]
            time.sleep(0.002)
        raise RuntimeError(f"The recorder never started {tag}")

    def quiet(self, start, least, still, most=5, arrived=lambda state: True):
        """Waits until `arrived` and nothing has moved for `still` seconds, at least `least` and at most `most` after `start`."""
        while clock() - start < most:
            if clock() - start > least and clock() - max(self.changed, start) > still and arrived(self.rects):
                break
            time.sleep(0.01)
        return clock()

    def stop(self):
        try:
            self.tell("quit")
            self.process.wait(5)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


class Apps:
    """Starts app copies, and remembers their processes so only those are ever stopped."""
    def __init__(self, folder):
        self.folder, self.pids, self.processes, self.recorder, self.kept = folder, {}, {}, None, []

    def start(self, name, windows=1):
        log = EVENTS / f"{name}.jsonl"
        self.kept += self.events(name)
        log.unlink(missing_ok=True)
        if KINDS.get(name, {}).get("chromium"):
            return [self.start_chromium(name)]
        run("open", "-n", self.folder / f"Lab-{name}.app", check=True)
        for _ in range(200):
            ready = [e for e in self.events(name) if e["e"] == "ready"]
            if ready:
                self.pids[name] = ready[0]["pid"]
                ids = [int(w) for w in ready[0]["v"].split()]
                assert len(ids) == windows
                return ids
            time.sleep(0.05)
        raise RuntimeError(f"Lab-{name} did not start")

    def start_chromium(self, name):
        profile = f"/tmp/lab/chromium-{time.time_ns()}"
        page = pathlib.Path("/tmp/lab/page.html")
        page.write_text(f"<title>Lab</title><body style='background: rgb{KIND}'>")
        self.processes[name] = subprocess.Popen(
            [CHROMIUM, f"--user-data-dir={profile}", f"--app=file://{page}", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain",
             "--password-store=basic", "--disable-sync", "--disable-component-update", "--disable-background-networking", "--window-size=700,500"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.pids[name] = self.processes[name].pid
        for _ in range(300):
            found = [w for w, pid in list(self.recorder.owners.items()) if pid == self.pids[name]]
            if found:
                return found[0]
            time.sleep(0.1)
        raise RuntimeError("The browser showed no window")

    def events(self, name):
        log = EVENTS / f"{name}.jsonl"
        # The last line can be half written.
        return [json.loads(l) for l in log.read_text().split("\n")[:-1]] if log.exists() else []

    def all_events(self):
        return self.kept + [e for name in self.pids for e in self.events(name)]

    def stop(self):
        for pid in self.pids.values():
            try:
                os.kill(pid, 9)
            except ProcessLookupError:
                pass
        for process in self.processes.values():
            process.wait(10)
        for name in self.pids:
            (EVENTS / f"{name}.jsonl").unlink(missing_ok=True)
        self.pids, self.processes, self.kept = {}, {}, []


class Scene:
    """The windows on their workspaces: 1 a fast app, 2 the app under test beside a fast one, 3 another fast one. For
    "burst" one app on each workspace."""

    def __init__(self, manager, apps, recorder, tool, kind):
        self.manager, self.apps, self.recorder, self.tool, self.kind = manager, apps, recorder, tool, kind
        self.k = KINDS[kind]
        self.burst = self.k.get("scene") == "burst"
        self.helpers, self.switches, self.scenes, self.count, self.ids = [], [], [], 0, {}
        # Roles from left to right per workspace, and the app behind each role
        self.where = {ws: [app] for ws, app in BURST.items()} if self.burst else {"1": ["home"], "2": ["kind", "mate"], "3": ["other"]}
        self.app_of = {r: r for roles in self.where.values() for r in roles}
        if not self.burst:
            self.app_of["kind"] = self.k.get("app", kind)
            for ws, names in self.k.get("parked", {}).items():
                self.where.setdefault(ws, []).extend(names)
                self.app_of |= {n: n for n in names}
        # An app that needs 150 ms per answer pauses between two steps of the same move.
        self.still = 0.35 + 5 * max(KINDS.get(n, {}).get("delay", 0) for n in self.app_of.values()) / 1000

    def build(self):
        for role, name in list(self.app_of.items()):
            self.ids[role], *more = self.apps.start(name, KINDS.get(name, {}).get("windows", 1))
            if more:
                self.ids["kind2"] = more[0]
        if "kind2" in self.ids:
            self.app_of["kind2"] = self.app_of["kind"]
            self.where["1"].append("kind2")
        time.sleep(1.5)
        for role in self.ids:
            self.wait_for(role)
        if self.k.get("free"):
            self.manager.make_free(self.ids["kind"])
        for ws, roles in self.where.items():
            for role in roles:
                self.manager.place(self.ids[role], ws)
                time.sleep(0.4)
        for name in set(self.app_of.values()):
            self.raise_flag(name)
        info = json.loads(run(self.tool, "info"))  # The area can have changed since the start
        self.screen, self.area = info["screen"], info["area"]
        self.recorder.tell("points " + " ".join(f"{x},{y}" for x, y in grid(self.area)))
        self.recorder.quiet(clock(), 1, 0.7)
        # The first visit of each workspace is measured, too, and shows where a free window's own place is.
        start = "9" if self.burst else "1"
        self.focus = {ws: "kind2" if "kind2" in roles else roles[0] for ws, roles in self.where.items()}
        self.workspaces = {}
        for ws in [ws for ws in self.where if ws != start] + [start]:
            self.go([ws], [self.manager.focus_command(self.ids[self.focus[ws]])], "first", "first", known=False)
            self.workspaces[ws] = self.expect(ws)
        self.scenes.append(self.snapshot())

    def wait_for(self, role):
        # Seldom: each question makes some window managers start over looking at a slow app's windows, and then they
        # never finish.
        for _ in range(10):
            if self.manager.knows(self.ids[role]):
                return
            time.sleep(2)
        raise RuntimeError(f"The window manager never took the window of {self.app_of[role]}")

    def raise_flag(self, name):
        if self.kind == "noflag":
            return
        pid = str(self.apps.pids[name])
        if KINDS.get(name, {}).get("assist"):
            self.helpers.append(subprocess.Popen([self.tool, "assist", pid], stdout=open(EVENTS / f"assist-{name}.jsonl", "w")))
        else:
            run(self.tool, "flag", pid)

    def expect(self, ws, without=()):
        here = [self.ids[r] for r in self.where[ws] if r not in without]
        state = self.recorder.rects
        tiled = [w for w in here if not (self.k.get("free") and w == self.ids["kind"])]
        tiled.sort(key=lambda w: state[w][0])
        expected = {w: list(s) for w, s in zip(tiled, slots(self.area, len(tiled)))}
        kind = self.ids.get("kind")
        if self.k.get("min_width") and kind in expected:
            expected[kind][2] = max(expected[kind][2], self.k["min_width"])
        for w in here:
            expected.setdefault(w, list(state[w]))
        focus = next(r for r in [self.focus[ws], *self.where[ws]] if r not in without)
        return {"windows": expected, "tiled": tiled, "focus": self.ids[focus]}

    def snapshot(self, without=()):
        """What analyse.switch needs to know, as it is now: an app that quits comes back with another window."""
        return {"screen": self.screen, "area": self.area, "points": grid(self.area), "workspaces": copy.deepcopy(self.workspaces),
                "colors": [list(c) for c in HELPERS.values()] + [list(KIND)],
                "windows": {w: {"role": r, "pid": self.apps.pids[self.app_of[r]], "silent": KINDS.get(self.app_of[r], {}).get("silent", False)}
                            for r, w in self.ids.items() if r not in without}}

    def go(self, targets, commands, way, sort, gap=0.0, known=True, end_app=None):
        """Sends the commands (a key code or a program with its arguments) `gap` seconds apart and waits until all is still."""
        time.sleep(0.03 + 0.017 * (self.count % 7))  # Not in step with anything
        tags, due = [], clock()
        for command in commands:
            time.sleep(max(0, due - clock()))
            due += gap
            self.count += 1
            tags.append(str(self.count))
            self.recorder.tell(f"key {command} {self.count}" if isinstance(command, int) else f"run {self.count} " + " ".join(command))
        without = ()
        if end_app is not None:
            time.sleep(end_app)
            self.recorder.tell(f"end {self.apps.pids[self.app_of['kind']]}")
            without = ("kind",)
        started = self.recorder.go(tags[0]), self.recorder.go(tags[-1])
        shown = {self.ids[r] for r in self.where[targets[-1]] if r not in without}
        # A switch that starts late is late, not wrong
        end = self.recorder.quiet(started[1], 0.5, self.still, 4, lambda state: all(
            (w in state and not analyse.parked(state[w], self.screen)) == (w in shown) for r, w in self.ids.items() if r not in without))
        done = {"sort": sort, "way": way, "to": targets[-1], "path": targets, "gap": gap, "start": started[0], "go": started[1], "end": end}
        if len(targets) > 1:  # Only here: asking makes some window managers lay everything out again
            done["model"] = self.manager.current()
        if known:
            if without:
                self.workspaces["2"] = self.expect("2", without)
            snap = self.snapshot(without)
            if not self.scenes or self.scenes[-1] != snap:
                self.scenes.append(snap)
        done["scene"] = max(0, len(self.scenes) - 1)
        self.switches.append(done)
        return done

    def switch(self, targets, way, sort, gap=0.0, **more):
        if way == "outside":
            commands = [["/usr/bin/open", str((self.apps.folder / f"Lab-{self.app_of[self.focus[ws]]}.app").resolve())] for ws in targets]
        else:
            commands = [DIGITS[ws] if way == "key" else self.manager.switch_command(ws) for ws in targets]
        done = self.go(targets, commands, way, sort, gap, **more)
        if done.get("model", targets[-1]) != targets[-1]:  # Start the next one from the right place
            self.switch([targets[-1]], "cli", "again")

    def run(self, arrivals):
        half = max(1, arrivals // 2)
        if self.burst:
            for _ in range(max(1, arrivals * 4 // 5)):
                self.switch(["4", "3", "2", "1", "9"], "key", "burst", 0.04)
        elif self.k.get("scene") == "outside":
            time.sleep(1.5)  # Within a second of a command an app that comes by itself is meant not to be followed
            for _ in range(arrivals * 3 // 2):
                self.switch(["2"], "outside", "arrive")
                self.switch(["1"], "outside", "leave")
        elif self.k.get("scene") == "quit":
            for i in range(half):
                self.switch(["2"], "key", "quit", end_app=[0.02, 0.05, 0.09, 0.14, 0.2][i % 5])
                self.switch(["1"], "cli", "again")
                self.revive()
        else:
            for way in ("cli", "key"):
                for _ in range(arrivals):
                    self.switch(["2"], way, "arrive")
                    self.switch(["1"], way, "leave")
            for i in range(half):
                gap = [0.03, 0.06, 0.1, 0.16, 0.25][i % 5]
                self.switch(["2", "3"], "key", "1-2-3", gap)
                self.switch(["1"], "key", "back")
                self.switch(["2", "1"], "key", "1-2-1", gap)

    def revive(self):
        name = self.app_of["kind"]
        self.ids["kind"], = self.apps.start(name)
        time.sleep(0.7)
        self.wait_for("kind")
        self.manager.place(self.ids["kind"], "2")
        self.raise_flag(name)
        self.go(["2"], [self.manager.focus_command(self.ids["kind"])], "first", "again", known=False)
        self.workspaces["2"] = self.expect("2")
        self.switches[-1]["scene"] = len(self.scenes)
        self.scenes.append(self.snapshot())
        self.switch(["1"], "cli", "again")


def measure(manager, apps, tool, kind, arrivals, out, label, block):
    manager.start()
    recorder = apps.recorder = Recorder(tool)
    s = Scene(manager, apps, recorder, tool, kind)
    try:
        s.build()
        s.run(arrivals)
        described = manager.describe()
        run("screencapture", "-x", out / f"{label}-{kind}-{block}.png")
    finally:
        recorder.stop()
        for helper in s.helpers:
            helper.kill()
        app_events = apps.all_events()
        assists = [e for name in set(s.app_of.values()) if KINDS.get(name, {}).get("assist") for e in apps.events(f"assist-{name}")]
        apps.stop()
        manager.stop()
    for w in s.switches:
        w |= analyse.switch(recorder.events, app_events, s.scenes[w["scene"]], w["go"], w["end"], w["to"], w["start"])
        # How long after this activation the second program switched the flag on
        w["assist"] = next((e["wait"] for e in assists if w["go"] < e["t"] < w["end"]), None)
        w["ok"] = w["ok"] and w.get("model", w["to"]) == w["to"]
    raw = {"label": label, "kind": kind, "scenes": s.scenes, "switches": s.switches, "events": recorder.events, "apps": app_events, "assists": assists, "described": described}
    (out / f"{label}-{kind}-{block}.raw.json").write_text(json.dumps(raw))
    return {"label": label, "kind": kind, "switches": s.switches,
            "rate": [e for e in recorder.events if e["e"] == "rate"], "eyes": [e for e in recorder.events if e["e"] == "eyes"]}


def calibrate(apps, tool, kinds):
    """How the app copies really answer, without a window manager. The two flag columns show that AppKit slides or not."""
    out = {}
    for kind in kinds:
        apps.start(kind, KINDS[kind].get("windows", 1))
        time.sleep(0.7)
        out[kind] = json.loads(run(tool, "ax", apps.pids[kind], timeout=60) or "{}")
        apps.stop()
        time.sleep(0.2)
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--apps", type=pathlib.Path, required=True)
    p.add_argument("--builds", nargs="+", required=True)
    p.add_argument("--kinds", nargs="+", choices=KINDS, required=True)
    p.add_argument("--arrivals", type=int, default=20)
    p.add_argument("--blocks", type=int, default=1, help="Go through the builds this many times, in turn, with the arrivals shared out")
    p.add_argument("--out", type=pathlib.Path, required=True)
    p.add_argument("--manager", choices=MANAGERS, default="workspacemenu")
    a = p.parse_args()
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        sys.exit("This replaces the window manager and takes over the desktop. It only runs on a GitHub-hosted runner.")
    a.out.mkdir(parents=True, exist_ok=True)
    apps, tool, manager = Apps(a.apps), str(a.apps / "LabTool"), MANAGERS[a.manager]()
    info = json.loads(run(tool, "info"))
    print(info, flush=True)
    result = {"info": info, "calibration": calibrate(apps, tool, [k for k in a.kinds if own_app(k)]), "runs": [], "problems": []}
    print(json.dumps(result["calibration"], indent=1), flush=True)
    builds = [b.split("=", 1) for b in a.builds]
    for i, kind in enumerate(a.kinds):
        for block in range(a.blocks):
            # A different build goes first each time, so a machine that slows down over the job does not favour one.
            first = (i + block) % len(builds)
            for label, build in builds[first:] + builds[:first]:
                start = time.time()
                for attempt in (1, 2):
                    try:
                        version = manager.install(build)
                        r = measure(manager, apps, tool, kind, -(-a.arrivals // a.blocks), a.out, label, block)
                        r["version"] = version
                        result["runs"].append(r)
                        row = analyse.summary([w for w in r["switches"] if w["sort"] in ("arrive", "burst", "quit")])
                        print(f"{kind} {label}: {time.time() - start:.0f} s {json.dumps(row)}", flush=True)
                        break
                    except Exception as error:  # One broken scene must not lose the others, but it must be reported
                        apps.stop()
                        manager.stop()
                        result["problems"].append(f"{kind} {label}, attempt {attempt}: {type(error).__name__}: {error}")
                        print("PROBLEM", result["problems"][-1], flush=True)
                        traceback.print_exc()
                (a.out / "result.json").write_text(json.dumps(result))


if __name__ == "__main__":
    main()
