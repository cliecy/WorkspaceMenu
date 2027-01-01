"""The gate of lab/local on a hosted Mac: one run per build and switch style, then every wrong row with its moments and
the piece of the app's own switch log.

hosted.py --candidate <label>=<app bundle> [--reference <label>=<app bundle>] --out <folder>"""
import argparse, os, pathlib, re, shutil, struct, sys, time, traceback, zlib

os.environ["GATE_IDLE"] = "0"  # Nobody uses this Mac
here = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(here / "local"), str(here)]
import gate
from managers import WorkspaceMenu, home, run

PARTS = ["switch", "burst", "keys", "move", "daily", "life", "kill"]
STYLES = ["slide", "soft", "off"]
LOGS = home / "Library/Logs/WorkspaceMenu"
WALL = (245, 245, 245)  # Far from every test app
TIMED = re.compile(r"^(3|4|5 (New window in front|Keyboard|First key))")  # Rows with milliseconds
WHY = "The owner's windows and a second display do not exist here, so their rows are missing. What happens with two displays is tried by features.py."


def day(uptime, offset):
    """Seconds since midnight by the wall clock, as the switch log counts them."""
    wall = uptime + offset
    at = time.localtime(wall)
    return at.tm_hour * 3600 + at.tm_min * 60 + at.tm_sec + wall % 1


def spoken(seconds):
    return f"{int(seconds // 3600):02}:{int(seconds // 60 % 60):02}:{seconds % 60:06.3f}"


def entries(text):
    """[(seconds of the day, lines)] of a switch log. Lines that start with a space belong to the one before."""
    out = []
    for line in text.splitlines():
        if m := re.match(r"(\d\d):(\d\d):(\d\d\.\d{3}) ", line):
            out.append((int(m[1]) * 3600 + int(m[2]) * 60 + float(m[3]), [line]))
        elif out and line.startswith(" "):
            out[-1][1].append(line)
    return out


def piece(log, start, end, most=60):
    """The lines between two moments, from the last command before them on."""
    wishes = [t for t, lines in log if t <= start + 0.25 and re.search(r" \+0 wish ", lines[0])]
    since = max([t for t in wishes if t > start - 1], default=start)
    lines = [l for t, some in log if min(since, start) <= t <= end for l in some]
    return lines[:most] + ([f"… {len(lines) - most} more lines"] if len(lines) > most else [])


def late_covers(log):
    """[seconds of the day] when a cover was given up because it had not come. For 30 s after that there is no slide."""
    out, asked = [], None
    for t, lines in log:
        if ", isUp: true)" in lines[0]:
            asked = None
        for line in lines[1:]:
            if re.match(r" +→ cover\(", line):
                asked = t
            elif re.match(r" +→ cancelCover\(", line):
                out += [t] if asked is not None and t - asked > 0.11 else []
                asked = None
    return out


def moments(name, judged, faulty):
    """[(start, end, what)] behind one row: the switches or tries that were wrong, for times the slowest ones."""
    if found := [(t - 2.5, t, what) for row, t, what in faulty if row == name]:
        return found
    title = name.split(",")[0]
    single = [w for w in judged if w["kind"] == "switch" and w["group"] != "burst" and w["measured"]]
    tell = lambda w, what: (w["start"], min(w["end"], w["go"] + 1.2), f"{'-'.join(w['path'])}: {what}")
    timed = {"3 First new window": "first", "4 New ones together": "together", "4 Old ones gone after": "old_after", "5 New window in front": "window_front", "5 Keyboard at the new window": "keys_late"}
    if title in timed:
        least = lambda v: v[0] if isinstance(v, (tuple, list)) else v
        some = sorted((w for w in single if w[timed[title]] is not None), key=lambda w: -least(w[timed[title]]))
        return [tell(w, f"{least(w[timed[title]]):g} ms") for w in some[:3]]
    if title == "1 Bare desktop":
        return [tell(w, f"bare for {w['bare_sure']:g} ms") for w in single if w["bare_sure"]]
    if title == "2 Pictures on the way that show a wrong window":
        return [tell(w, w["odd"][0][1]) for w in single if w["odd"]]
    if title == "2 Slides":
        return [tell(w, ", ".join(f"{r} {x['steps']} steps in {x['slide_ms']} ms" for r, x in w["windows"].items() if x["steps"] > 1)) for w in single if any(x["steps"] > 1 for x in w["windows"].values())]
    if title == "12 Cover missing or late":
        return [tell(w, "no cover" if not w["cover"] else "late") for w in single if not w["cover"] or not w["cover"]["in_time"]]
    if title == "12 Blur missing":
        return [tell(w, "no blur") for w in single if not w["cover"]]
    if title == "12 Cover up but nothing drawn":
        return [tell(w, "nothing drawn") for w in single if w["cover"] and w["cover"]["drawn"] is False]
    if title == "12 Longest cover":
        return [tell(w, f"{w['cover']['longest']} ms") for w in single if w["cover"] and w["cover"]["longest"] > 4500]
    wrong = [w for w in judged if not w["ok"]]
    if title == "6 Last key wins":
        sort = name.split(", ", 1)[1]
        some = [w for w in wrong if w["group"] == "burst" and (w["burst"] == sort or sort.startswith("all") and bool(w.get("held")) == sort.endswith("held"))]
    else:
        some = [w for w in wrong if w["group"] != "burst"]
    return [(w["start"], min(w["end"], w["go"] + 2.5), gate.judge.why(w)) for w in some]


def faults(label, rows, judged, faulty, log, offset, most=3):
    out = []
    for name, number, limit, verdict, *_ in rows:
        if verdict != "FAIL":
            continue
        out += [f"### {label}: {name}", "", f"{number}, limit {limit}" + (". Times here say little about a real Mac; compare them with the reference." if TIMED.match(name) else ""), ""]
        found = moments(name, judged, faulty)
        for start, end, what in found[:most]:
            start, end = day(start, offset), day(end, offset)
            lines = piece(log, start - 0.05, end + 0.1)
            out += [f"- {spoken(start)} to {spoken(end)}: {what}", "", "```", *(lines or ["nothing in the switch log"]), "```", ""]
        if not found:
            out += ["No single moment was kept for this row.", ""]
        elif len(found) > most:
            out += [f"{len(found) - most} more: " + "; ".join(f"{spoken(day(s, offset))} {w}" for s, _, w in found[most:most + 12]), ""]
    return out


def png(color, size=64):
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    lines = (b"\0" + bytes(color) * size) * size
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(lines)) + chunk(b"IEND", b"")


def plain_wallpaper(folder):
    """The hosted Mac's own wallpaper has the colour of a test app, and then nobody can tell a bare desktop from a window."""
    path = folder / "wallpaper.png"
    path.write_bytes(png(WALL))
    run("osascript", "-l", "JavaScript", "-e", f"""ObjC.import("AppKit");
        const url = $.NSURL.fileURLWithPath("{path}"), all = $.NSScreen.screens.js;
        if (!all.every(s => $.NSWorkspace.sharedWorkspace.setDesktopImageURLForScreenOptionsError(url, s, $(), null))) throw "refused";""", check=True)
    time.sleep(3)


def prepare(m, build, style):
    m.install(build)
    shutil.copy(here / "hosted.toml", home / ".config/aerospace/aerospace.toml")
    if style:
        run("defaults", "write", m.id, "workspaceMenu.switchStyle", style, check=True)
    run("defaults", "write", m.id, "switchLog", "-bool", "YES", check=True)
    shutil.rmtree(LOGS, ignore_errors=True)
    m._launch()


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--candidate", required=True)
    a.add_argument("--reference", nargs="+", default=[])
    a.add_argument("--rounds", type=int, default=1, help="With --compare: go through all builds this often, in turn")
    a.add_argument("--tries", type=int, default=gate.TRIES, help="Of the part behind")
    a.add_argument("--parts", nargs="+", default=PARTS)
    a.add_argument("--compare", action="store_true")
    a.add_argument("--styles", nargs="+", default=STYLES)
    a.add_argument("--out", type=pathlib.Path, required=True)
    a = a.parse_args()
    m = WorkspaceMenu()  # Refuses to run on any other Mac
    gate.TRIES = a.tries
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    gate.RESULTS = out / "results"
    # This display is two thirds as wide as the one the test apps were made for
    for name, width in (("chat", 420), ("web", 340), ("narrow", 610)):
        gate.APPS[name][0]["min_width"] = width
    gate.build()
    try:
        plain_wallpaper(pathlib.Path("/tmp/lab"))
    except Exception as e:  # Then only the bare desktop is not measured, and the table says so
        print(f"The wallpaper stays: {e}", flush=True)
    name, app = a.candidate.split("=", 1)
    todo = [(f"{name}-{style}", app, style) for style in a.styles]
    others = [x.split("=", 1) for x in a.reference]
    if a.compare:  # Every build in every style and in turn, so all have the same Mac under the same conditions
        todo = [(f"{n}-{style}" + (f"-{r + 1}" if a.rounds > 1 else ""), b, style)
                for r in range(a.rounds) for style in a.styles for n, b in ([[name, app], *others][::-1] if r % 2 else [[name, app], *others])]
    else:
        todo += [(n, b, None) for n, b in others]
    text, wrong, bad = [], [], 0
    for label, app, style in todo:
        print(f"\n== {label}", flush=True)
        try:
            prepare(m, app, style)
            offset = time.time() - gate.clock()
            g, stopped, (rows, judged) = gate.go(label, a.parts)
        except Exception:
            traceback.print_exc()
            wrong += [f"### {label}", "", "The run itself failed: " + traceback.format_exc().strip().splitlines()[-1], ""]
            bad += 1
            continue
        time.sleep(0.5)
        if LOGS.exists():
            shutil.copytree(LOGS, g.out / "log" if g.out.exists() else out / f"log-{label}", dirs_exist_ok=True)
        log = [e for f in ("switches.old.log", "switches.log") if (LOGS / f).exists() for e in entries((LOGS / f).read_text(errors="replace"))]
        if stopped:
            wrong += [f"### {label}", "", f"Stopped early: {stopped}", ""]
        if (g.out / "table.md").exists():
            text += [(g.out / "table.md").read_text(), ""]
        if style == "slide":
            late = late_covers(log)
            after = [w for w in judged if any(t - 0.5 < day(w["go"], offset) < t + 30 for t in late)]
            text += [f"{label}: {len(late)} covers came later than 112 ms and were given up, {', '.join(map(spoken, late)) or 'none'}. "
                     f"{len(after)} of {len(judged)} switches of the parts switch and burst were within 30 s of one, where no slide is meant to come.", ""]
        wrong += faults(label, rows, judged, g.faulty, log, offset)
    m.stop()
    (out / "gate.md").write_text("\n".join(["# The gate on a hosted Mac", "", WHY, "", *text, "## What was wrong, and when", "", *wrong]) + "\n")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
