"""run-endslide.py <output folder>: the probe `endslide` on an AppKit app, Chrome and Electron. Only on a hosted Mac."""
import json, os, pathlib, platform, subprocess, sys, time, urllib.request
if os.environ.get("GITHUB_ACTIONS") != "true": sys.exit("Only for a hosted Mac")
here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import make_apps
out, work = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path("/tmp/lab/endslide")
work.mkdir(parents=True, exist_ok=True); out.mkdir(parents=True, exist_ok=True)
make_apps.compile_all({"LabApp": here.parent / "LabApp.swift", "endslide": here / "endslide.swift"}, work)
make_apps.bundle(work, "slide", {}, (60, 90, 230))
page = work / "page.html"; page.write_text("<title>Lab</title><body style='background: rgb(230,50,50)'>")
started = []

def probe(label, command):
    try:
        p = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); started.append(p)
        time.sleep(12)
        t = subprocess.run([work / "endslide", str(p.pid), label, "4"], capture_output=True, text=True, timeout=300)
        print(t.stdout + t.stderr, flush=True)
        (out / f"endslide-{label}.txt").write_text(t.stdout + t.stderr)
    except Exception as e: print(f"{label}: {e!r}", flush=True)
    finally:
        for p in started: p.kill()
        started.clear(); time.sleep(1)

probe("appkit", [work / "Lab-slide.app/Contents/MacOS/LabApp"])
probe("chrome", ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", f"--user-data-dir={work}/chrome", f"--app=file://{page}", "--no-first-run",
    "--no-default-browser-check", "--use-mock-keychain", "--password-store=basic", "--disable-sync", "--disable-component-update", "--disable-background-networking", "--window-size=700,500"])
try:
    version = json.load(urllib.request.urlopen("https://registry.npmjs.org/electron/latest", timeout=60))["version"]
    arch = "arm64" if platform.machine() == "arm64" else "x64"
    urllib.request.urlretrieve(f"https://github.com/electron/electron/releases/download/v{version}/electron-v{version}-darwin-{arch}.zip", work / "electron.zip")
    subprocess.run(["ditto", "-x", "-k", work / "electron.zip", work / "electron"], check=True)
    demo = work / "demo"; demo.mkdir(exist_ok=True)
    (demo / "package.json").write_text('{"name":"lab","main":"main.js"}')
    (demo / "main.js").write_text(f"const {{app,BrowserWindow}}=require('electron');app.whenReady().then(()=>new BrowserWindow({{width:700,height:500}}).loadFile('{page}'))")
    print("Electron", version, flush=True)
    probe("electron", [work / "electron/Electron.app/Contents/MacOS/Electron", str(demo)])
except Exception as e: print(f"electron: {e!r}", flush=True)
