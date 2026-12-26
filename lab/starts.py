"""First start on a clean Mac, the update from the released version with its settings and config, and a crash with hidden windows.
Only on a hosted Mac.

starts.py --candidate <label>=<app bundle> --old <label>=<app bundle> [--before <label>=<app bundle>] [--tries 3] --out <folder>"""
import argparse, hashlib, json, pathlib, platform, plistlib, shutil, subprocess, sys, time, traceback

import features
from features import App, KEY, Lab, Lines, WORK, here
from managers import WorkspaceMenu, home, run

CONFIG = home / ".config/aerospace/aerospace.toml"
OTHER_CONFIG = home / ".aerospace.toml"
SUPPORT = home / "Library/Application Support/WorkspaceMenu"
REPORTS = home / "Library/Logs/DiagnosticReports"
# What somebody who has used 2.1.3 for a while has: chosen, not the defaults
OLD_SETTINGS = {
    "workspaceMenu.strip.icons": 3, "workspaceMenu.strip.showEmpty": True, "workspaceMenu.strip.selects": "clicked", "workspaceMenu.hud": False, "workspaceMenu.autoCheckUpdates": False,
    "workspaceMenu.holdShortcuts.delay": 0.8, "switchLog": True, "workspaceMenu.mouseSideButtons": "custom",
    "workspaceMenu.mouseButtons": json.dumps({"back": "last-workspace", "forward": "next", "middle": "pass"}).encode(),
}
LAYOUTS = {"1": ["arrange", "main-left"], "2": ["window-mode", "keep-layout-off"], "3": ["arrange", "grid"], "4": ["arrange", "free"]}
HOMES = {"a": "1", "b": "1", "c": "2", "d": "3", "e": "3", "f": "4"}
AROUND = {"a": "1", "b": "1", "e1": "2", "e2": "4", "d": "4", "f": "3"}  # For replace and quitting; e1 and e2 are Electron's
ELECTRON = "45.8.2"
SUMS = {"arm64": "4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e", "x64": "5f24b6b10fdc4c40ca1ff4927cc4f7f29a3743f63230a4970d10c282f5b8ab2f"}


def electron():
    """The real one, fetched on the hosted Mac"""
    folder = WORK / "electron"
    program = folder / "Electron.app/Contents/MacOS/Electron"
    if not program.exists():
        arch = "arm64" if platform.machine() == "arm64" else "x64"
        folder.mkdir(parents=True, exist_ok=True)
        archive = folder / "electron.zip"
        run("curl", "-fsSL", "--retry", "3", "-o", archive, f"https://github.com/electron/electron/releases/download/v{ELECTRON}/electron-v{ELECTRON}-darwin-{arch}.zip", check=True, timeout=300)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != SUMS[arch]:
            raise RuntimeError("the Electron archive is not the expected one")
        run("ditto", "-x", "-k", archive, folder, check=True, timeout=120)
    return program


class Electron(Lines):
    def __init__(self, name, color, hides):
        super().__init__(electron(), here / "electron.js", name, ",".join(map(str, color)), "hides" if hides else "closes")
        self.name = name
        self.ready = self.wait(lambda e: e["e"] == "ready", most=60)
        self.pid, self.ids = self.ready["pid"], {int(n): w for n, w in self.ready["windows"].items()}

    look = App.look


class Starts(Lab):
    def __init__(self, m, tries, out, new, old, before=None):
        super().__init__(m, tries, out)
        self.new, self.old, self.before, self.crashes = new, old, before or new, self.reports()

    def reports(self):
        return {p.name for p in REPORTS.glob("WorkspaceMenu*")} if REPORTS.exists() else set()

    def fresh_crash(self):
        time.sleep(1)
        now = self.reports()
        new, self.crashes = now - self.crashes, now
        for name in new:
            shutil.copy(REPORTS / name, self.out)
        return [f"crash reports: {sorted(new)}"] if new else []

    def pid(self):
        return run("pgrep", "-x", "WorkspaceMenu")

    def bundle(self, build):
        shutil.rmtree(self.m.app, ignore_errors=True)
        run("ditto", build, self.m.app, check=True)

    def allow(self):
        run("bash", here / "setup-mac.sh", "allow", self.m.app, check=True)

    def wipe(self):
        self.m.stop()
        run("defaults", "delete", self.m.id)
        shutil.rmtree(SUPPORT, ignore_errors=True)
        for path in (CONFIG, OTHER_CONFIG):
            path.unlink(missing_ok=True)

    def frames(self):
        return {app.name: app.look()["frames"]["1"] for app in self.apps}

    def seen(self, frame):
        """How much of it is on the one display"""
        x, y, w, h = frame
        width, height = self.size
        return max(0, min(x + w, width) - max(x, 0)) * max(0, min(y + h, height) - max(y, 0)) / (w * h)

    def workspaces(self):
        ids = {str(app.ids[1]): app.name for app in self.apps}
        rows = (r.split("|") for r in self.cli("list-windows", "--all", "--format", "%{window-id}|%{workspace}").splitlines())
        return {ids[w]: ws for w, ws in rows if w in ids}

    def open_all(self, homes, **options):
        for name in homes:
            self.apps.append(App(name, features.COLORS[name], **options))
            time.sleep(0.3)

    def settle(self, homes=HOMES):
        """Every app on its workspace, also when it takes its time."""
        for app in self.apps:
            self.until(lambda: self.m.knows(app.ids[1]), 15)
        for _ in range(4):
            if (now := self.workspaces()) == homes:
                return
            for app in self.apps:
                if now.get(app.name) != homes[app.name]:
                    self.m.place(app.ids[1], homes[app.name])
            time.sleep(2)
        raise RuntimeError(f"the windows did not go to their workspaces: {self.workspaces()}")

    def main_size(self):
        out = run("osascript", "-l", "JavaScript", "-e", 'ObjC.import("AppKit"); const f = $.NSScreen.screens.js[0].frame; f.size.width + " " + f.size.height')
        self.size = [float(x) for x in out.split()]

    def keep(self, name, what, files=False):
        """Writes down when it was, the windows as the window manager and the apps see them, and with files what it has saved so far."""
        folder = self.out / "saved" / name
        folder.mkdir(parents=True, exist_ok=True)
        with (folder / "steps.jsonl").open("a") as f:
            f.write(json.dumps({"at": self.clock(), "what": what, "workspace": self.m.current(), "workspaces": self.workspaces(), "frames": self.frames(),
                                "ids": {app.name: app.ids[1] for app in self.apps}, "wm": self.m.describe().splitlines()}) + "\n")
        if files:
            if SUPPORT.exists():
                shutil.copytree(SUPPORT, folder / "support", dirs_exist_ok=True)
            (folder / "preferences.plist").write_bytes(subprocess.run(["defaults", "export", self.m.id, "-"], capture_output=True).stdout)

    # ---- the first start

    def first(self):
        for allowed in (True, False):
            tries = []
            for _ in range(self.tries):
                faults = []
                self.wipe()
                self.bundle(self.new)
                self.allow() if allowed else run("bash", here / "setup-mac.sh", "forget", self.m.id)
                self.open_all("abc")
                before = self.frames()
                start = time.monotonic()
                run("open", self.m.app, check=True)
                answers = lambda: self.cli("list-workspaces", "--focused")
                if not allowed:
                    time.sleep(8)
                    if not self.pid():
                        faults.append("it ended without the permission")
                    if (now := self.frames()) != before:
                        faults.append(f"windows moved without the permission: {now}")
                    self.allow()
                    # What System Settings says to everybody when a switch there changes
                    run("osascript", "-l", "JavaScript", "-e", 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.apple.accessibility.api", $(), $(), true)')
                    start = time.monotonic()
                took = self.until(answers, 40)
                if took is None and not allowed:
                    self.m.stop()
                    run("open", self.m.app, check=True)
                    faults.append(f"after a restart it {'answers' if self.until(answers, 40) is not None else 'does not answer either'}")
                if took is None:
                    faults.append("it did not answer within 40 s" + ("" if allowed else " after it was allowed"))
                else:
                    took = (time.monotonic() - start) * 1000
                    first = self.pid()
                    time.sleep(4)
                    if self.pid() != first:
                        faults.append("it did not keep running")
                    places = self.workspaces()
                    if set(places) != set("abc") or len(set(places.values())) != 1:
                        faults.append(f"the open windows are on workspaces {places}")
                    faults += [f"window {n} is out of sight at {f}" for n, f in self.frames().items() if self.seen(f) < 0.6]
                    at = self.m.current()
                    self.cli("workspace", "2" if at != "2" else "3")
                    time.sleep(1)
                    gone = [n for n, f in self.frames().items() if self.seen(f) > 0.1]
                    self.cli("workspace", at)
                    time.sleep(1)
                    faults += [f"windows {gone} stayed on another workspace"] if gone else []
                    faults += [f"window {n} did not come back: {f}" for n, f in self.frames().items() if self.seen(f) < 0.6]
                self.config_in_use = self.cli("config", "--config-path")
                tries.append(("; ".join(faults + self.fresh_crash()) or None, took))
                self.m.stop()
                self.clear()
            self.row("first start on a clean Mac" + (", allowed" if allowed else ", allowed only while it runs"), tries)
        print("     config in use:", self.config_in_use, flush=True)

    # ---- the update

    def settings(self):
        return plistlib.loads(subprocess.run(["defaults", "export", self.m.id, "-"], capture_output=True).stdout)

    def quit(self):
        run("osascript", "-l", "JavaScript", "-e", f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationsWithBundleIdentifier("{self.m.id}").js.forEach(a => a.terminate)')
        return self.until(lambda: not self.pid(), 12)

    def update(self):
        for how in ("quit", "killed"):
            rows = {what: [] for what in ("it starts and says no crash", "settings and config are kept", "every window on its workspace", "the same workspace in front", "every window in its place")}
            for _ in range(self.tries):
                self.wipe()
                self.m.install(self.old)
                CONFIG.write_text((here / "hosted.toml").read_text() + features.MORE)
                for key, value in OLD_SETTINGS.items():
                    kind = "-bool" if isinstance(value, bool) else "-int" if isinstance(value, int) else "-float" if isinstance(value, float) else "-data" if isinstance(value, bytes) else "-string"
                    run("defaults", "write", self.m.id, key, kind, value.hex() if isinstance(value, bytes) else str(value).lower() if isinstance(value, bool) else value, check=True)
                self.m._launch()
                self.open_all(HOMES)
                self.settle()
                for ws, words in LAYOUTS.items():
                    self.cli("workspace", ws)
                    self.cli(*words)
                    time.sleep(0.6)
                self.cli("workspace", "4")
                self.cli("workspace", "3")
                time.sleep(5)  # What a restart needs is written down 3 s after a change

                def round_trip():
                    out = {}
                    for ws in ("1", "2", "4", "3"):
                        self.cli("workspace", ws)
                        time.sleep(1)
                        out |= {n: f for n, f in self.frames().items() if HOMES[n] == ws}
                    return out
                before = round_trip()
                time.sleep(4)
                case = f"update-{how}-{len(rows['every window in its place']) + 1}"
                self.keep(case, "the old version runs, workspace 3 in front")
                old_places, old, config = self.workspaces(), self.settings(), CONFIG.read_bytes()
                faults = []
                if how == "quit":
                    if self.quit() is None:
                        faults.append("the old version did not quit within 12 s")
                        self.m.stop()
                    faults += [f"window {n} out of sight after the old version quit" for n, f in self.frames().items() if self.seen(f) < 0.3]
                else:
                    self.m.stop()
                self.bundle(self.new)
                self.allow()
                self.keep(case, "right before the first start of 3.0", files=True)
                run("open", self.m.app, check=True)
                took = self.until(lambda: self.m.current(), 40)
                self.keep(case, "3.0 answers for the first time")
                if took is None:
                    rows["it starts and says no crash"].append(("it did not answer within 40 s", None))
                    self.fresh_crash()
                    self.clear()
                    continue
                time.sleep(4)
                rows["it starts and says no crash"].append(("; ".join(faults + self.fresh_crash()) or None, took * 1000))
                self.keep(case, "4 s later")
                shown = self.m.current()
                rows["the same workspace in front"].append((None if shown == "3" else f"workspace {shown}, not 3", None))
                places = self.workspaces()
                rows["every window on its workspace"].append((None if places == old_places == HOMES else f"{places}, before {old_places}", None))
                after = round_trip()
                moved = [f"{n} on {HOMES[n]}: {list(map(round, after[n]))}, before {list(map(round, before[n]))}" for n in before if n in after and max(abs(a - b) for a, b in zip(before[n], after[n])) > 3]
                rows["every window in its place"].append(("; ".join(moved) or None, None))
                now = self.settings()
                ignore = ("workspaceMenu.lastUpdateCheck", "workspaceMenu.windowModes", "NSWindow", "NSStatusItem")
                lost = [f"{k}: {str(old[k])[:120]} became {str(now.get(k))[:120]}" for k in old if not k.startswith(ignore) and now.get(k) != old[k]]
                modes = [json.loads(s.get("workspaceMenu.windowModes") or b"{}").get("workspaces", {}) for s in (old, now)]
                lost += [f"workspace {ws} was {v}, is {modes[1].get(ws)}" for ws, v in modes[0].items() if any((modes[1].get(ws) or {}).get(k) != x for k, x in v.items())]
                lost += ["the config file changed"] if CONFIG.read_bytes() != config else []
                rows["settings and config are kept"].append(("; ".join(lost) or None, None))
                self.new_keys = sorted(set(now) - set(old))
                self.m.stop()
                self.clear()
            for what, tries in rows.items():
                self.row(f"update, the old version {how}: {what}", tries)
        print("     settings the new version added:", getattr(self, "new_keys", None), flush=True)

    # ---- a crash

    def crash(self):
        self.wipe()
        self.m.install(self.new)
        CONFIG.write_text((here / "hosted.toml").read_text() + features.MORE)
        run("defaults", "write", self.m.id, "switchLog", "-bool", "YES", check=True)
        for delay in (0, 100):
            back, after = [], []
            for _ in range(self.tries):
                self.m._launch()
                self.open_all(HOMES, delay=delay)
                self.settle()
                self.cli("workspace", "1")
                time.sleep(5)
                shown = self.frames()
                case = f"crash-{delay}ms-{len(back) + 1}"
                self.keep(case, "it runs, right before it is killed", files=True)
                self.m.stop()  # Killed
                time.sleep(1)
                hidden = [n for n, f in self.frames().items() if self.seen(f) < 0.1]
                start = time.monotonic()
                said = WORK / "brought-back.txt"
                said.unlink(missing_ok=True)
                run("open", "-n", "--stderr", said, "-a", self.m.app, "--args", "--bring-windows-back", check=True)
                there = self.until(lambda: all(self.seen(f) > 0.6 for f in self.frames().values()), 12)
                ended = self.until(lambda: not self.pid(), 12)
                now, faults = self.frames(), []
                if len(hidden) < 4:
                    faults.append(f"only {hidden} were hidden, so little was tried")
                if there is None:
                    faults.append(f"still out of sight: { {n: f for n, f in now.items() if self.seen(f) <= 0.6} }")
                if ended is None:
                    faults.append("it did not end by itself")
                    self.m.stop()
                words = said.read_text(errors="replace") if said.exists() else ""
                if "Windows brought back" not in words:
                    faults.append("it said " + " ".join(l.strip() for l in words.splitlines() if "Message:" in l or "Coordinate:" in l or "Fatal" in l)[:300])
                faults += [f"window {n} moved although it was in sight" for n in ("a", "b") if max(abs(p - q) for p, q in zip(shown[n], now[n])) > 2]
                back.append(("; ".join(faults + self.fresh_crash()) or None, there and there * 1000))
                self.keep(case, "--bring-windows-back has ended, right before the next start", files=True)
                self.m._launch()
                self.keep(case, "it answers again, and 1 s")
                faults, last = [], 0
                for seconds in (4, 10, 20):
                    time.sleep(seconds - last)
                    last = seconds
                    places, at = self.workspaces(), self.m.current()
                    self.keep(case, f"{seconds} s later")
                    if places != HOMES or at != "1":
                        faults.append(f"after {seconds} s workspace {at} in front, windows on {places}")
                after.append(("; ".join(faults) or None, None))
                self.m.stop()
                self.clear()
            slow = f", apps that need {delay} ms per answer" if delay else ""
            self.row(f"crash{slow}: --bring-windows-back brings all back and ends", back)
            self.row(f"crash{slow}: started again after that, every window on its workspace", after)

    # ---- the app is replaced, and it quits while a close is on its way

    def around(self, **options):
        """Windows in view and out of view, two of them of a real Electron app"""
        for name in ("a", "b", "d", "f"):
            self.apps.append(App(name, features.COLORS[name], **(options if name == "a" else {})))
            time.sleep(0.3)
        self.apps += [Electron("e1", (150, 60, 200), False), Electron("e2", (230, 120, 30), True)]
        if len(self.apps[0].ids) > 1:  # Tabs: the window manager knows the one in front
            self.apps[0].ids = {1: self.apps[0].ids[len(self.apps[0].ids)]}
        self.settle(AROUND)
        self.cli("workspace", "1")
        time.sleep(1.5)
        for app in self.apps:
            app.mark = len(app.events)

    def touched(self, but=()):
        """What happened to the windows since the last time: one that closed, was asked to, was hidden, went into the Dock, or is no longer there"""
        out = []
        for app in self.apps:
            if app.name in but:
                continue
            what = [f"{e['e']} {e.get('at', '')}".strip() for e in app.events[app.mark:] if e["e"] in ("asked", "closed", "minimize", "quits", "key")]  # "hide" says Electron also of a covered window
            app.mark = len(app.events)
            if app.process.poll() is not None:
                out.append(f"{app.name} has ended")
                continue
            now = app.look()
            if not now["windows"] or not now.get("visible", True) or now.get("minimized"):
                what.append("its window is gone" if not now["windows"] else "its window cannot be seen")
            if what:
                out.append(f"{app.name}: {', '.join(what)}")
        return out

    def in_sight(self, but=()):
        return {n: self.seen(f) for n, f in self.frames_there().items() if n not in but}

    def frames_there(self):
        return {app.name: f["1"] for app in self.apps if "1" in (f := app.look()["frames"])}

    def clock(self):
        return time.strftime("%H:%M:%S", time.gmtime()) + f".{int(time.time() % 1 * 1000):03}"

    def fresh_config(self, build):
        self.wipe()
        self.m.install(build)
        CONFIG.write_text((here / "hosted.toml").read_text() + features.MORE)
        self.m._launch()

    def start_again(self):
        """Faults of a start with everything open: windows lost, on another workspace, not in sight there, or on top where they should not be"""
        faults = []
        run("open", self.m.app, check=True)
        if self.until(lambda: self.m.current(), 40) is None:
            return ["it did not answer within 40 s"]
        time.sleep(4)
        if (at := self.m.current()) != "1":
            faults.append(f"workspace {at} in front, not 1")
        wanted = {app.name: AROUND[app.name] for app in self.apps}
        if (places := self.workspaces()) != wanted:
            faults.append(f"windows on {places}")
        for ws in ("2", "3", "4", "1"):
            self.cli("workspace", ws)
            time.sleep(0.8)
            for n, part in self.in_sight().items():
                if wanted[n] == ws and part < 0.6:
                    faults.append(f"{n} not in sight on workspace {ws}")
                elif wanted[n] != ws and part > 0.1:
                    faults.append(f"{n} in sight on workspace {ws}")
        return faults

    def replace(self):
        """As a new build is put in: the old one ends, the bundle is another, the new one starts. The apps go on all the time."""
        rounds = max(10, self.tries)
        for how in ("quit", "ended with SIGTERM", "killed"):
            self.fresh_config(self.before)
            self.around()
            tries = {"the old one ends: every window there and in sight": [], "the new one starts: every window there, in its workspace, in sight": []}
            for i in range(rounds):
                time.sleep(3.5)  # What a restart needs is written down 3 s after a change
                self.touched()
                at, faults = self.clock(), []
                if how == "quit":
                    took = self.quit()
                else:
                    subprocess.run(["kill", "-TERM" if how != "killed" else "-KILL", *self.pid().split()])
                    took = self.until(lambda: not self.pid(), 12)
                if took is None:
                    faults.append("it did not end within 12 s")
                    self.m.stop()
                time.sleep(1)
                if how != "killed":
                    faults += [f"{n} out of sight" for n, part in self.in_sight().items() if part < 0.3]
                faults += self.touched() + self.fresh_crash()
                first, second = tries.values()
                first.append((f"round {i + 1}, {at}: " + "; ".join(faults) if faults else None, took and took * 1000))
                at = self.clock()
                self.bundle(self.new if i % 2 == 0 else self.before)
                self.allow()
                faults = self.start_again() + self.touched() + self.fresh_crash()
                second.append((f"round {i + 1}, {at}: " + "; ".join(faults) if faults else None, None))
                if faults:  # Every round begins with all windows where they belong
                    self.clear()
                    self.fresh_config(self.new if i % 2 == 0 else self.before)
                    self.around()
            for what, some in tries.items():
                self.row(f"replaced, the old one {how}: {what}", some)
            self.clear()

    def quitting(self):
        """Close is pressed, the app takes its time to close the window or to answer, and WorkspaceMenu quits meanwhile."""
        self.fresh_config(self.new)
        for what, options in (("an app that needs 1.5 s to close", {"closing": 1500}), ("an app that needs 100 ms per answer and 1.5 s to close", {"closing": 1500, "delay": 100}), ("tabs that need 1.5 s to close", {"closing": 1500, "tabs": 3})):
            for wait in (0, 0.3, 1):
                rows = []
                for _ in range(max(5, self.tries)):
                    self.around(**options)
                    a = self.apps[0]
                    ids, faults = list(a.ids.values()), []
                    self.cli("focus", "--window-id", ids[-1])
                    if self.until(lambda: self.focused() in ids and a.look()["active"], 6) is None:
                        faults.append("not begun: the app did not get the focus")
                    time.sleep(0.6)
                    at = self.clock()
                    self.key(KEY["w"], "alt")
                    time.sleep(wait)
                    took = self.quit()
                    if took is None:
                        faults.append("it did not quit within 12 s")
                        self.m.stop()
                    time.sleep(2)
                    closed = [e["n"] for e in a.of("closed")]
                    if len(closed) > 1:
                        faults.append(f"closed {closed}")
                    faults += self.touched(but=("a",))
                    faults += [f"{n} out of sight" for n, part in self.in_sight(but=("a",)).items() if part < 0.3]
                    faults += self.fresh_crash()
                    a.stop()
                    self.apps.remove(a)
                    faults += [f"after the next start: {x}" for x in self.start_again() + self.touched() + self.fresh_crash()]
                    rows.append((f"key at {at}: " + "; ".join(faults) if faults else None, took and took * 1000))
                    self.clear()
                self.row(f"quit {wait * 1000:.0f} ms after close, {what}", rows)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--candidate", required=True)
    a.add_argument("--old", required=True)
    a.add_argument("--before", help="The build that is replaced in the part replace; without it the candidate itself")
    a.add_argument("--parts", nargs="+", default=["first", "crash", "update", "replace", "quitting"])
    a.add_argument("--tries", type=int, default=3)
    a.add_argument("--out", type=pathlib.Path, required=True)
    a = a.parse_args()
    m = WorkspaceMenu()  # Refuses to run on any other Mac
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    features.compile_all()
    (label, new), (old_label, old) = a.candidate.split("=", 1), a.old.split("=", 1)
    lab = Starts(m, a.tries, out, new, old, a.before and a.before.split("=", 1)[1])
    lab.main_size()
    for part in a.parts:
        print(f"\n== {part}", flush=True)
        try:
            getattr(lab, part)()
        except Exception as e:
            traceback.print_exc()
            lab.row(part, [(f"the part itself failed: {e}", None)])
        lab.clear()
    logs = home / "Library/Logs/WorkspaceMenu"  # All parts one after the other, by the times in saved/*/steps.jsonl
    if logs.exists():
        shutil.copytree(logs, out / "log-starts", dirs_exist_ok=True)
    features.write(out, "starts", f"Start, update from {old_label} and crash: {label}", lab.rows)
    m.stop()
    sys.exit(any(r["wrong"] for r in lab.rows))


if __name__ == "__main__":
    main()
