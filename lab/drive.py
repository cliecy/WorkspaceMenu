"""Runs the scenes on a hosted runner and writes one JSON file per kind and build.

drive.py --apps <folder from make_apps.py> --builds <label>=<app bundle> ... --kinds d0 d60 ... --arrivals 20 --out <folder>"""
import argparse, json, os, pathlib, subprocess, sys, threading, time
import analyse
from analyse import slots
from kinds import BURST, HELPERS, KIND, KINDS, SCENES
from managers import MANAGERS, run

DIGITS = {"1": 18, "2": 19, "3": 20, "4": 21, "9": 25}
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)  # The same clock as systemUptime and the recorder
EVENTS = pathlib.Path("/tmp/lab/events")


class Recorder:
    def __init__(self, tool):
        self.events, self.changed, self.rects = [], 0, {}
        self.process = subprocess.Popen([tool, "record"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            e = json.loads(line)
            self.events.append(e)
            if e["e"] in ("win", "front"):
                self.changed = e["t"]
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
        self.folder, self.pids = folder, {}

    def start(self, name, windows=1):
        log = EVENTS / f"{name}.jsonl"
        log.unlink(missing_ok=True)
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

    def events(self, name):
        log = EVENTS / f"{name}.jsonl"
        # The last line can be half written.
        return [json.loads(l) for l in log.read_text().split("\n")[:-1]] if log.exists() else []

    def stop(self):
        for pid in self.pids.values():
            try:
                os.kill(pid, 9)
            except ProcessLookupError:
                pass
        self.pids = {}


def scene(manager, apps, recorder, tool, kind, info):
    """Puts the windows on their workspaces: 1 a fast app, 2 the kind under test beside a fast one, 3 another fast one.
    For "burst" one app on each workspace. Returns the helper programs and what analyse.switch needs to know."""
    burst = kind == "burst"
    k = {} if burst else KINDS[kind]
    # Roles from left to right per workspace, the app behind each role, and the role that has the focus there.
    where = {ws: [app] for ws, app in BURST.items()} if burst else {"1": ["home"], "2": ["kind", "mate"], "3": ["other"]}
    app_of = {r: r for roles in where.values() for r in roles}
    if not burst:
        app_of["kind"] = k.get("app", kind)
        for ws, names in k.get("parked", {}).items():
            where.setdefault(ws, []).extend(names)
            app_of |= {n: n for n in names}
    ids, helpers = {}, []
    for role, name in app_of.items():
        ids[role], *more = apps.start(name, KINDS.get(name, {}).get("windows", 1))
        if more:
            ids["kind2"] = more[0]
    if "kind2" in ids:
        app_of["kind2"] = app_of["kind"]
        where["1"].append("kind2")
    first = next(iter(ids.values()))
    for w in ids.values():
        # Seldom: each question makes some window managers start over looking at a slow app's windows, and then they
        # never finish.
        for _ in range(12):
            time.sleep(1.5 if w == first else 0.1)
            if manager.knows(w):
                break
            time.sleep(2)
        else:
            raise RuntimeError(f"The window manager never took window {w}")
    if k.get("free"):
        manager.make_free(ids["kind"])
    for ws, roles in where.items():
        for role in roles:
            manager.place(ids[role], ws)
            time.sleep(0.4)
    try:
        for name in set(app_of.values()):
            behaviour = KINDS.get(name, {})
            if behaviour.get("assist") or behaviour.get("flag"):
                helper = subprocess.Popen([tool, "assist", str(apps.pids[name])], stdout=open(EVENTS / f"assist-{name}.jsonl", "w"))
                helpers.append(helper)
                if behaviour.get("flag"):
                    time.sleep(1)
                    helper.kill()
        start = "9" if burst else "1"
        visit = [ws for ws in where if ws != start] + [start]
        focus = {ws: "kind2" if "kind2" in roles else roles[0] for ws, roles in where.items()}
        for ws in visit:
            manager.focus(ids[focus[ws]])
            recorder.quiet(clock(), 1, 0.7)
        info = json.loads(run(tool, "info"))  # The area can have changed since the start
        # Go and look at each workspace once: that is also where a free window's own place comes from.
        workspaces = {}
        for ws in visit:
            run(*manager.switch_command(ws), check=True)
            recorder.quiet(clock(), 1, 0.7)
            state = analyse.at(analyse.timeline(recorder.events, ids.values()), clock())
            here = [ids[r] for r in where[ws]]
            tiled = [w for w in here if not (k.get("free") and w == ids["kind"])]
            tiled.sort(key=lambda w: state[w][0])
            expected = {w: list(s) for w, s in zip(tiled, slots(info["area"], len(tiled)))}
            if k.get("min_width") and ids["kind"] in expected:
                expected[ids["kind"]][2] = max(expected[ids["kind"]][2], k["min_width"])
            for w in here:
                expected.setdefault(w, list(state[w]))
            points = [(int(x + w / 2), int(y + h / 2)) for x, y, w, h in slots(info["area"], 2)]  # The same two for one window: its middle can be the gap between two
            workspaces[ws] = {"windows": expected, "tiled": tiled, "focus": ids[focus[ws]], "points": points}
        return helpers, {"screen": info["screen"], "area": info["area"], "workspaces": workspaces,
                         "colors": [list(c) for c in HELPERS.values()] + [list(KIND)],
                         "windows": {w: {"role": r, "pid": apps.pids[app_of[r]]} for r, w in ids.items()}}
    except BaseException:
        for helper in helpers:
            helper.kill()
        raise


def measure(manager, apps, tool, kind, info, arrivals, out, label):
    manager.start()
    recorder = Recorder(tool)
    helpers, switches, count = [], [], 0
    names = set(BURST.values()) if kind == "burst" else {*HELPERS, KINDS[kind].get("app", kind), *(n for p in KINDS[kind].get("parked", {}).values() for n in p)}
    # An app that needs 150 ms per answer pauses between two steps of the same move.
    still = 0.35 + 5 * max(KINDS.get(n, {}).get("delay", 0) for n in names) / 1000
    try:
        helpers, s = scene(manager, apps, recorder, tool, kind, info)

        def switch(targets, way, sort, gap=0.0):
            nonlocal count
            recorder.tell("points " + " ".join(f"{x},{y}" for x, y in s["workspaces"][targets[-1]]["points"]))
            time.sleep(0.03 + 0.017 * (count % 7))  # Not in step with anything
            tags, due = [], clock()
            for ws in targets:
                time.sleep(max(0, due - clock()))
                due += gap
                count += 1
                tags.append(str(count))
                recorder.tell(f"key {DIGITS[ws]} {count}" if way == "key" else f"run {count} " + " ".join(manager.switch_command(ws)))
            started = recorder.go(tags[0]), recorder.go(tags[-1])
            shown = s["workspaces"][targets[-1]]["windows"]
            # A switch that starts late is late, not wrong
            end = recorder.quiet(started[1], 0.5, still, 4, lambda state: all(
                w in state and analyse.parked(state[w], s["screen"]) != (w in shown) for w in s["windows"]))
            done = {"sort": sort, "way": way, "to": targets[-1], "path": targets, "gap": gap, "start": started[0], "go": started[1], "end": end}
            if len(targets) > 1:  # Only here: asking makes some window managers lay everything out again
                done["model"] = manager.current()
            switches.append(done)

        if kind == "burst":
            for _ in range(max(1, arrivals * 4 // 5)):
                switch(["4", "3", "2", "1", "9"], "key", "burst", 0.04)
                if switches[-1]["model"] != "9":  # Start the next one from the same place
                    switch(["9"], "cli", "again")
        else:
            for way in ("cli", "key"):
                for _ in range(arrivals):
                    switch(["2"], way, "arrive")
                    switch(["1"], way, "leave")
            for i in range(max(1, arrivals // 2)):
                gap = [0.03, 0.06, 0.1, 0.16, 0.25][i % 5]
                switch(["2", "3"], "key", "1-2-3", gap)
                switch(["1"], "key", "back")
                switch(["2", "1"], "key", "1-2-1", gap)
                if switches[-1]["model"] != "1":
                    switch(["1"], "cli", "again")
        described = manager.describe()
        run("screencapture", "-x", out / f"{label}-{kind}.png")
    finally:
        recorder.stop()
        for helper in helpers:
            helper.kill()
        app_events = [e for name in names for e in apps.events(name)]
        assists = [e for name in names if KINDS.get(name, {}).get("assist") for e in apps.events(f"assist-{name}")]
        apps.stop()
        manager.stop()
    for w in switches:
        w |= analyse.switch(recorder.events, app_events, s, w["go"], w["end"], w["to"])
        # How long after this activation the second program switched the flag on
        w["assist"] = next((e["wait"] for e in assists if w["go"] < e["t"] < w["end"]), None)
        w["ok"] = w["ok"] and w.get("model", w["to"]) == w["to"]
    raw = {"label": label, "kind": kind, "scene": s, "events": recorder.events, "apps": app_events, "assists": assists, "described": described}
    (out / f"{label}-{kind}.raw.json").write_text(json.dumps(raw))
    return {"label": label, "kind": kind, "switches": switches,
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
    p.add_argument("--kinds", nargs="+", choices=SCENES, required=True)
    p.add_argument("--arrivals", type=int, default=20)
    p.add_argument("--out", type=pathlib.Path, required=True)
    p.add_argument("--manager", choices=MANAGERS, default="workspacemenu")
    a = p.parse_args()
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        sys.exit("This replaces the window manager and takes over the desktop. It only runs on a GitHub-hosted runner.")
    a.out.mkdir(parents=True, exist_ok=True)
    apps, tool, manager = Apps(a.apps), str(a.apps / "LabTool"), MANAGERS[a.manager]()
    info = json.loads(run(tool, "info"))
    print(info, flush=True)
    result = {"info": info, "calibration": calibrate(apps, tool, [k for k in a.kinds if "app" not in KINDS.get(k, {"app": ""})]), "runs": [], "problems": []}
    print(json.dumps(result["calibration"], indent=1), flush=True)
    builds = [b.split("=", 1) for b in a.builds]
    for i, kind in enumerate(a.kinds):
        # A different build goes first each time, so a machine that slows down over the job does not favour one.
        for label, build in builds[i % len(builds):] + builds[:i % len(builds)]:
            start = time.time()
            for attempt in (1, 2):
                try:
                    version = manager.install(build)
                    r = measure(manager, apps, tool, kind, info, a.arrivals, a.out, label)
                    r["version"] = version
                    result["runs"].append(r)
                    row = analyse.summary([w for w in r["switches"] if w["sort"] in ("arrive", "burst")])
                    print(f"{kind} {label}: {time.time() - start:.0f} s {json.dumps(row)}", flush=True)
                    break
                except Exception as error:  # One broken scene must not lose the others, but it must be reported
                    apps.stop()
                    manager.stop()
                    result["problems"].append(f"{kind} {label}, attempt {attempt}: {type(error).__name__}: {error}")
                    print("PROBLEM", result["problems"][-1], flush=True)
            (a.out / "result.json").write_text(json.dumps(result))


if __name__ == "__main__":
    main()
