"""Joins the result.json files of all jobs into one table: report.py <folder with artifacts> <summary.md> <summary.json>"""
import json, pathlib, sys
from analyse import middle, summary
from kinds import SCENES

folder, table, data = map(pathlib.Path, sys.argv[1:4])
runs, notes, calibration, order = {}, [], {}, []
for f in sorted(folder.rglob("result.json")):
    r = json.loads(f.read_text())
    system = "macOS " + r["info"]["macOS"].split()[1].split(".")[0]
    notes += [f"{system}: {p}" for p in r["problems"]]
    for kind, c in r["calibration"].items():
        calibration.setdefault(system, {})[kind] = c
    for run in r["runs"]:
        if run["label"] not in order:
            order.append(run["label"])
        runs.setdefault(system, {})[(run["kind"], run["label"])] = run

wanted = json.loads((pathlib.Path(__file__).parent / "run.json").read_text())["builds"].split()
order.sort(key=lambda label: wanted.index(label) if label in wanted else 99)
kinds = list(SCENES)
show = lambda v: "–" if v is None else f"{v:g}" if isinstance(v, float) else str(v)
lines, out = ["# Switch lab", ""], {"systems": {}, "problems": notes}


def rows(title, note, columns, sort, way=None):
    lines.extend([f"### {title}", "", note, "", "| app | build | n | " + " | ".join(c[0] for c in columns) + " |",
                  "|---|---|---|" + "---|" * len(columns)])
    for kind in kinds + ([] if sort == ["burst"] else ["all"]):
        for label in order:
            found = [w for (k, l), run in system_runs.items() if l == label and kind in (k, "all") for w in run["switches"]
                     if w["sort"] in sort and way in (None, w["way"])]
            if not found:
                continue
            s = summary(found)
            key = "+".join(sort) + (f" {way}" if way else "")
            out["systems"].setdefault(system, {}).setdefault(key, {}).setdefault(kind, {})[label] = s
            lines.append(f"| {kind} | {label[:7]} | {s['n']} | " + " | ".join(c[1](s) for c in columns) + " |")
    lines.append("")


arrival = [
    ("bare: times, median, max ms", lambda s: f"{s['bare_n']}, {show(s['bare_median'])}, {show(s['bare_max'])}"),
    ("part bare: times, median ms", lambda s: f"{s['partly_bare_n']}, {show(s['partly_bare_median'])}"),
    ("on pictures: median ms", lambda s: show(s["seen_bare_median"])),
    ("slides (over 3 steps), longest ms", lambda s: f"{s['slides_n']} ({s['long_slides_n']}), {show(s['slide_ms_max'])}"),
    ("went back and forth", lambda s: show(s["bounced_n"])), ("over 0.3 s", lambda s: show(s["late_n"])),
    ("size changed in view", lambda s: show(s["resized_n"])),
    ("spread ms", lambda s: show(s["spread_median"])),
    ("all in place ms, 9 in 10", lambda s: f"{show(s['ready_median'])}, {show(s['ready_90'])}"),
    ("in front ms", lambda s: show(s["front_median"])),
    ("front before in place: times, by ms", lambda s: f"{s['front_first_n']}, {show(s['front_first_median'])}"),
    ("keys to old window ms, 9 in 10", lambda s: f"{show(s['keys_median'])}, {show(s['keys_90'])}" + (f" ({s['keys_never']} never)" if s["keys_never"] else "")),
    ("wrong at the end", lambda s: show(s["failed"])),
]
wrong = [("wrong", lambda s: show(s["failed"])), ("ended on another workspace", lambda s: show(s["pulled_back"])), ("in corner", lambda s: show(s["in_corner"])), ("off by over 2", lambda s: show(s["off"])),
         ("left over", lambda s: show(s["left_over"])), ("order", lambda s: show(s["order_wrong"])), ("front app", lambda s: show(s["front_wrong"])),
         ("bare: times, median ms", lambda s: f"{s['bare_n']}, {show(s['bare_median'])}"), ("slides", lambda s: show(s["slides_n"])), ("back and forth", lambda s: show(s["bounced_n"]))]
short = [
    ("bare desktop", lambda s: f"{s['bare_n']} (longest {show(s['bare_max'])} ms)"), ("part of it bare", lambda s: show(s["partly_bare_n"])),
    ("slides", lambda s: f"{s['slides_n']} (longest {show(s['slide_ms_max'])} ms)"), ("went back and forth", lambda s: show(s["bounced_n"])), ("over 0.3 s", lambda s: show(s["late_n"])), ("all in place", lambda s: f"{show(s['ready_median'])} ms"),
    ("new app in front", lambda s: f"{show(s['front_median'])} ms"), ("front app changed first", lambda s: show(s["front_first_n"])),
    ("keys to old window", lambda s: f"{show(s['keys_median'])} ms, 9 in 10 under {show(s['keys_90'])}"), ("wrong at the end", lambda s: show(s["failed"]))]
for system, system_runs in sorted(runs.items()):
    lines += [f"## {system}", "", "All kinds of app together, there and back. Counts are switches.", "",
              "| build | switches | " + " | ".join(c[0] for c in short) + " | quick succession wrong | five in a hurry wrong |", "|---|---|" + "---|" * (len(short) + 2)]
    for label in order:
        of = lambda *sorts: [w for (_, l), run in system_runs.items() if l == label for w in run["switches"] if w["sort"] in sorts]
        if single := of("arrive", "leave"):
            cells = [c[1](summary(single)) for c in short]
        else:
            cells = ["–"] * len(short)
        bad = lambda found: f"{sum(not w['ok'] for w in found)} of {len(found)}"
        lines.append(f"| {label[:7]} | {len(single)} | " + " | ".join(cells + [bad(of("1-2-3", "1-2-1")), bad(of("burst"))]) + " |")
    lines += ["", "<details><summary>Per kind of app</summary>", ""]
    for way in ("cli", "key"):  # Only in the JSON
        for sort in ("arrive", "leave"):
            for kind, label in system_runs:
                found = [w for w in system_runs[(kind, label)]["switches"] if w["sort"] == sort and w["way"] == way]
                if found:
                    out["systems"].setdefault(system, {}).setdefault(f"{sort} {way}", {}).setdefault(kind, {})[label] = summary(found)
    rows("Arriving at the app under test", "Medians over all arrivals, by command and by key together. Times count from the key press or the start of the command.", arrival, ["arrive"])
    rows("Leaving it", "Back to a fast app (for `twospaces`: to another window of the same app).", arrival, ["leave", "back"])
    rows("Quick succession, by key", "1-2-3 and 1-2-1 with 30 to 250 ms in between, judged after everything is still.", wrong, ["1-2-3", "1-2-1"])
    rows("Five in a hurry, by key", "4, 3, 2, 1, 9 with 40 ms in between, a different app on each. The last one asked for must win.", wrong, ["burst"])
    waits = sorted({w["assist"] for run in system_runs.values() for w in run["switches"] if w.get("assist")})
    if waits:
        lines += ["### Slides by how soon the second program switches the flag on", "", "Arrivals that slid, of all, by the ms between the activation and the second program's request.", "",
                  "| app | build | " + " | ".join(f"{w} ms" for w in waits) + " |", "|---|---|" + "---|" * len(waits)]
        for (kind, label), run in sorted(system_runs.items(), key=lambda i: (kinds.index(i[0][0]), order.index(i[0][1]))):
            cells = [[w["slides"] > 0 for w in run["switches"] if w["sort"] == "arrive" and w.get("assist") == wait] for wait in waits]
            if any(cells):
                lines.append(f"| {kind} | {label[:7]} | " + " | ".join(f"{sum(c)} of {len(c)}" for c in cells) + " |")
        lines.append("")
    lines += ["### How the test apps really answer", "", "Without a window manager. Median ms per request, then steps of one move with AXEnhancedUserInterface off and on.", "",
              "| app | read flag | set flag | read frame | set position | set size | steps, off | steps, on (ms) |", "|---|---|---|---|---|---|---|---|"]
    for kind in kinds:
        if c := calibration.get(system, {}).get(kind):
            lines.append("| " + " | ".join([kind] + [show(c.get(k)) for k in ("read flag", "set flag", "read frame", "set position", "set size", "steps without flag")]
                                           + [f"{show(c.get('steps with flag'))} ({show(c.get('slide ms with flag'))})"]) + " |")
    rate = [e for run in system_runs.values() for e in run["rate"]]
    lines += ["", f"Recorder: one look at the windows every {show(middle([e['median'] for e in rate]))} ms (median), 99 in 100 within {show(middle([e['p99'] for e in rate]))} ms, longest pause {show(max((e['max'] for e in rate), default=None))} ms. "
              f"Switches in which it was held up for more than 20 ms: {sum(w['blind'] > 20 for run in system_runs.values() for w in run['switches'])} of {sum(len(run['switches']) for run in system_runs.values())}. "
              f"Pictures of the screen: {sum(any(e['ok'] for e in run['eyes']) for run in system_runs.values())} of {len(system_runs)} runs.", "", "</details>", ""]
    out["systems"].setdefault(system, {})["calibration"] = calibration.get(system, {})
if notes:
    lines += ["## Problems", ""] + [f"- {n}" for n in notes]
table.write_text("\n".join(lines) + "\n")
data.write_text(json.dumps(out, indent=1))
