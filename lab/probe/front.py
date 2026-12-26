"""Which app does macOS put in front after the last window of an app has closed, with another app behind it? And after the app has hidden itself
or ended? When does Command-Tab change the app? Without any window manager, on a hosted Mac."""
import collections, os, pathlib, subprocess, sys, time

sys.path[:0] = [str(pathlib.Path(__file__).resolve().parent.parent)]
if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
    sys.exit("Only for a hosted Mac")
import features, starts
from features import App, COLORS, CHROMIUM, Hands, Lines, WORK
from managers import run

TRIES = 10
features.compile_all()
eyes, hands = Lines("/tmp/lab/probe/keys", "watch"), Hands(WORK / "Hands")
hands.wait(lambda e: e["e"] == "up")
behind = App("b", COLORS["b"], windows=2)
OURS = {"lab.features.b": "the app behind", "com.apple.finder": "Finder"}
chromium = None


def front():
    return next((e["app"] for e in reversed(eyes.events) if e["e"] == "front"), None)


def until(right, most):
    end = time.monotonic() + most
    while time.monotonic() < end:
        if right():
            return True
        time.sleep(0.01)
    return False


def start(kind):
    """(bundle id, how it is ended again)"""
    global chromium
    if kind.startswith("own"):
        app = App("a", COLORS["a"], windows=2 if "two" in kind else 1, closing=300 if "300" in kind else 0)
        return "lab.features.a", app.stop
    if kind == "TextEdit":
        page = WORK / "text.txt"
        page.write_text("Lab\n")
        run("open", "-e", page)
        return "com.apple.TextEdit", lambda: None
    if kind == "Chrome":
        started = subprocess.Popen([CHROMIUM, "--user-data-dir=/tmp/lab/chromium-front", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--password-store=basic",
                                    "--disable-sync", "--new-window", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        chromium = chromium or started
        return "com.google.Chrome", lambda: None
    app = starts.Electron("e", (150, 60, 200), "hides" in kind)
    return "com.github.Electron", app.stop


def act(kind, what, words, also=None):
    seen, late = collections.Counter(), []
    for _ in range(TRIES):
        run("open", WORK / "Lab-b.app")  # In front before, so it is the next one
        if not until(lambda: front() == "lab.features.b", 5):
            seen["not begun, the app behind did not come"] += 1
            continue
        time.sleep(0.3)
        bundle, end = start(kind)
        if not until(lambda: front() == bundle, 15):
            seen["not begun, in front: " + str(front())] += 1
            end()
            continue
        time.sleep(0.8)
        since = len(eyes.events)
        done = hands.do(words) if words else (also(bundle), {"t": time.clock_gettime(time.CLOCK_UPTIME_RAW)})[1]
        time.sleep(1.7)
        after = [(e["app"], round((e["t"] - done.get("from", done["t"])) * 1000)) for e in eyes.of("front", since)]
        seen["the app stays in front" if not after else "in front then: " + ", ".join(OURS.get(a, a) for a, _ in after)] += 1
        late += [ms for _, ms in after[:1]]
        end()
        time.sleep(0.4)
    print(f"{kind}, {what}: {dict(seen)}" + (f"; changed after ms {late}" if late else ""), flush=True)


for kind in ("TextEdit", "Chrome", "Electron"):  # The own app has no Hide in its menu
    act(kind, "Command-H", "command 4 0 100")
act("TextEdit", "it quits (as from the Dock)", None, lambda bundle: run("osascript", "-l", "JavaScript", "-e", f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationsWithBundleIdentifier("{bundle}").js.forEach(a => a.terminate)'))
act("own app", "it ends (SIGTERM)", None, lambda bundle: run("pkill", "-TERM", "-f", "Lab-a.app/Contents/MacOS/TabApp"))
if "all" in sys.argv:
    for kind in ("own app", "own app, needs 300 ms to close", "TextEdit", "Chrome", "Electron", "Electron that hides its window"):
        act(kind, "Command-W on its only window", "command 13 0 100")
    act("own app, two windows", "Command-W twice, both windows", "command 13,13 300 100")
    for held in (50, 400, 900):
        act("own app", f"Command-Tab, Command up {held} ms after Tab (times count from Command down, 50 ms before Tab)", f"command 48 0 {held}")
    for held in (100, 500):
        act("own app", f"Command-W, 300 ms, Tab, Command up {held} ms later", f"command 13,48 300 {held}")
behind.stop()
if chromium:
    chromium.kill()
hands.stop()
eyes.stop()
