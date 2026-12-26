"""Runs appears.swift for a normal and two slow apps, without a window manager and with WorkspaceMenu: run.py <out> [<app bundle>]"""
import os, pathlib, shutil, statistics, subprocess, sys, time

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import make_apps
from managers import WorkspaceMenu, home

out, app = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else None
m, build = WorkspaceMenu(), pathlib.Path("/tmp/lab/probe")  # Refuses to run on any other Mac
make_apps.compile_all({"LabApp": here.parent / "LabApp.swift", "appears": here / "appears.swift"}, build)
KINDS = {"normal": {}, "slowanswers": {"delay": 100}, "slowdrawing": {"draw": 150}}
for name, k in KINDS.items():
    make_apps.bundle(build, name, k, (60, 90, 230), "lab.gate", {"LabEvents": "/tmp/lab/events"})
text = []


def measure(who):
    for name in KINDS:
        subprocess.run(["open", "-n", build / f"Lab-{name}.app", "--args", "--watch", str(os.getpid())], check=True)
        time.sleep(3)
        pid = subprocess.run(["pgrep", "-n", "-f", f"Lab-{name}.app"], capture_output=True, text=True).stdout.strip()
        p = subprocess.run([build / "appears", pid, name, "40", f"{who} {name}"], capture_output=True, text=True, timeout=240)
        print(p.stdout, p.stderr, flush=True)
        rows = [l.split(",") for l in p.stdout.splitlines() if l.startswith(f"{who} {name},")]
        for what, column in (("created", 3), ("focused", 4)):
            waits = sorted((float(r[5]) - float(r[column]), float(r[6]) - float(r[column])) for r in rows if len(r) > 6 and "-" not in (r[column], r[5], r[6]))
            if waits:
                early, late = [sorted(v) for v in zip(*waits)]
                mid, most = statistics.median, lambda v: v[min(len(v) - 1, int(len(v) * 0.95))]
                text.append(f"| {who} | {name} | {what} | {len(waits)} of {len(rows)} | {mid(early):.1f} to {mid(late):.1f} | {most(early):.1f} to {most(late):.1f} | {early[0]:.1f} to {late[-1]:.1f} |")
            else:
                text.append(f"| {who} | {name} | {what} | 0 of {len(rows)} | | | |")
        subprocess.run(["kill", pid])
        time.sleep(1)


measure("alone")
if app and app.exists():
    m.install(app)
    shutil.copy(here.parent / "hosted.toml", home / ".config/aerospace/aerospace.toml")
    m._launch()
    measure("WorkspaceMenu")
    m.stop()
table = "\n".join(["ms from the notification until the window list has the window on screen (between two looks)", "",
                   "| window manager | app | from | windows | median | 95 % | least to most |", "|---|---|---|---|---|---|---|", *text])
(out / "table.md").write_text(table + "\n")
print(table)
