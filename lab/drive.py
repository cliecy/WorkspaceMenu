"""Runs the scenes on a hosted runner and writes one JSON file per kind and build.

drive.py --apps <folder from make_apps.py> --builds <label>=<app bundle> ... --kinds d0 d60 ... --arrivals 20 --out <folder>"""
import argparse, json, os, pathlib, subprocess, sys, threading, time
import analyse
from analyse import slots
from kinds import HELPERS, KIND, KINDS
from managers import MANAGERS, run

DIGITS = {"1": 18, "2": 19, "3": 20, "4": 21}
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)  # The same clock as systemUptime and the recorder
EVENTS = pathlib.Path("/tmp/lab/events")


class Recorder:
    def __init__(self, tool):
        self.events, self.changed, self.ran = [], 0, {}
        self.process = subprocess.Popen([tool, "record"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            e = json.loads(line)
            self.events.append(e)
            if e["e"] in ("win", "front"):
                self.changed = e["t"]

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

    def quiet(self, start, least, still, most=5):
        """Waits until nothing has moved for `still` seconds, at least `least` and at most `most` after `start`."""
        while clock() - start < most:
            if clock() - start > least and clock() - max(self.changed, start) > still:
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
    """Puts the windows on their workspaces: 1 home, 2 the kind under test beside a fast app, 3 another fast app."""
    k = KINDS[kind]
    ids = {}
    ids["home"], = apps.start("home")
    ids["other"], = apps.start("other")
    ids["kind"], *more = apps.start(kind, k.get("windows", 1))
    ids["mate"], = apps.start("mate")
    if more:
        ids["kind2"] = more[0]
    for w in ids.values():
        for _ in range(100):
            if manager.knows(w):
                break
            time.sleep(0.1)
        else:
            raise RuntimeError(f"The window manager never took window {w}")
    if k.get("free"):
        manager.make_free(ids["kind"])
    manager.place(ids["other"], "3")
    for role in ("kind", "mate"):
        manager.place(ids[role], "2")
        time.sleep(0.4)
    helper = None
    if k.get("assist"):
        helper = subprocess.Popen([tool, "assist", str(apps.pids[kind])])
    elif k.get("flag"):
        helper = subprocess.Popen([tool, "assist", str(apps.pids[kind])])
        time.sleep(1)
        helper.kill()
        helper = None
    try:
        for ws, w in (("3", ids["other"]), ("2", ids["kind"]), ("1", ids.get("kind2", ids["home"]))):
            manager.focus(w)
            recorder.quiet(clock(), 1, 0.7)
        area, screen = info["area"], info["screen"]
        steps = analyse.timeline(recorder.events, ids.values())
        # Go and look at each workspace once: that is also where a free window's own place comes from.
        workspaces = {}
        for ws in ("2", "3", "1"):
            run(*manager.switch_command(ws), check=True)
            recorder.quiet(clock(), 1, 0.7)
            state = analyse.at(analyse.timeline(recorder.events, ids.values()), clock())
            here = {"1": ["home", "kind2"], "2": ["kind", "mate"], "3": ["other"]}[ws]
            here = [ids[r] for r in here if r in ids]
            tiled = [w for w in here if not (k.get("free") and w == ids["kind"])]
            tiled.sort(key=lambda w: state[w][0])
            expected = {w: list(s) for w, s in zip(tiled, slots(area, len(tiled)))}
            if k.get("min_width") and ids["kind"] in expected:
                expected[ids["kind"]][2] = max(expected[ids["kind"]][2], k["min_width"])
            for w in here:
                expected.setdefault(w, list(state[w]))
            points = [(int(x + w / 2), int(y + h / 2)) for x, y, w, h in slots(area, len(tiled))]
            focus = {"1": ids.get("kind2", ids["home"]), "2": ids["kind"], "3": ids["other"]}[ws]
            workspaces[ws] = {"windows": expected, "tiled": tiled, "focus": focus, "points": points}
        names = {"home": "home", "mate": "mate", "other": "other", "kind": kind, "kind2": kind}
        return helper, {"screen": screen, "area": area, "workspaces": workspaces, "colors": [list(c) for c in HELPERS.values()] + [list(KIND)],
                        "windows": {w: {"role": r, "pid": apps.pids[names[r]]} for r, w in ids.items()}}
    except BaseException:
        if helper:
            helper.kill()
        raise


def measure(manager, apps, tool, kind, info, arrivals, out, label):
    k = KINDS[kind]
    manager.start()
    recorder = Recorder(tool)
    helper = None
    # An app that needs 150 ms per answer pauses between two steps of the same move.
    still = 0.35 + 5 * k.get("delay", 0) / 1000
    switches, count = [], 0
    try:
        helper, s = scene(manager, apps, recorder, tool, kind, info)

        def switch(targets, way, sort, gap=0.0):
            nonlocal count
            recorder.tell("points " + " ".join(f"{x},{y}" for x, y in s["workspaces"][targets[-1]]["points"]))
            time.sleep(0.03 + 0.017 * (count % 7))  # Not in step with anything
            tags = []
            for i, ws in enumerate(targets):
                if i:
                    time.sleep(gap)
                count += 1
                tags.append(f"{count}")
                recorder.tell(f"key {DIGITS[ws]} {count}" if way == "key" else f"run {count} " + " ".join(manager.switch_command(ws)))
            started = recorder.go(tags[0]), recorder.go(tags[-1])
            end = recorder.quiet(started[1], 0.5, still)
            switches.append({"sort": sort, "way": way, "to": targets[-1], "path": targets, "gap": gap, "start": started[0], "go": started[1], "end": end})

        for way in ("cli", "key"):
            for _ in range(arrivals):
                switch(["2"], way, "arrive")
                switch(["1"], way, "leave")
        for i in range(max(1, arrivals // 2)):
            gap = [0.03, 0.06, 0.1, 0.16, 0.25][i % 5]
            switch(["2", "3"], "key", "1-2-3", gap)
            switch(["1"], "key", "back")
            switch(["2", "1"], "key", "1-2-1", gap)
        described = manager.describe()
        run("screencapture", "-x", out / f"{label}-{kind}.png")
    finally:
        recorder.stop()
        if helper:
            helper.kill()
        app_events = [e for name in (*HELPERS, kind) for e in apps.events(name)]
        apps.stop()
        manager.stop()
    for w in switches:
        w |= analyse.switch(recorder.events, app_events, s, w["go"], w["end"], w["to"])
        w["bare_from_first"] = analyse.uncovered(analyse.timeline(recorder.events, s["windows"]), w["start"], w["end"], s["workspaces"][w["to"]]["points"], True)
    raw = {"label": label, "kind": kind, "scene": s, "events": recorder.events, "apps": app_events, "described": described}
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
    p.add_argument("--kinds", nargs="+", required=True)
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
    result = {"info": info, "calibration": calibrate(apps, tool, a.kinds), "runs": [], "problems": []}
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
                    row = analyse.summary([w for w in r["switches"] if w["sort"] == "arrive"])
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
