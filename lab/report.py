"""Joins the result.json files of all jobs into one table: report.py <folder with artifacts> <summary.md> <summary.json>"""
import json, os, pathlib, sys
from analyse import middle, summary
import gate
from kinds import KINDS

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
        if known := runs.setdefault(system, {}).get((run["kind"], run["label"])):  # Another block of the same
            for part in ("switches", "rate", "eyes"):
                known[part] += run[part]
        else:
            runs[system][(run["kind"], run["label"])] = run

settings = json.loads((pathlib.Path(__file__).parent / "run.json").read_text())
settings |= {k: os.environ[k.upper()] for k in ("builds", "candidate", "reference", "bad") if os.environ.get(k.upper())}
wanted = settings["builds"].split()
order.sort(key=lambda label: wanted.index(label) if label in wanted else 99)
kinds = list(KINDS)
show = lambda v: "–" if v is None else f"{v:g}" if isinstance(v, float) else str(v)
lines, out = ["# Switch lab", ""], {"systems": {}, "problems": notes}


def rows(title, note, columns, sort, way=None):
    lines.extend([f"### {title}", "", note, "", "| app | build | n | " + " | ".join(c[0] for c in columns) + " |",
                  "|---|---|---|" + "---|" * len(columns)])
    for kind in kinds + ([] if sort in (["burst"], ["quit"]) else ["all"]):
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
    ("desktop seen: times, longest ms", lambda s: f"{s['seen_bare_n']}, {show(s['seen_bare_max'])}"),
    ("no window: all, part, longest ms", lambda s: f"{s['bare_n']}, {s['partly_bare_n']}, {show(s['bare_max'])}"),
    ("slides (over 3 steps), longest ms", lambda s: f"{s['slides_n']} ({s['long_slides_n']}), {show(s['slide_ms_max'])}"),
    ("back and forth", lambda s: show(s["bounced_n"])), ("over 0.3 s", lambda s: show(s["late_n"])),
    ("size changed in view", lambda s: show(s["resized_n"])),
    ("first seen ms, 95 %", lambda s: f"{show(s['seen_first_median'])}, {show(s['seen_first_95'])}"),
    ("until all seen ms, 95 %", lambda s: f"{show(s['seen_spread_median'])}, {show(s['seen_spread_95'])}"),
    ("all in place ms", lambda s: show(s["ready_median"])), ("in front ms", lambda s: show(s["front_median"])),
    ("front before in place: times, by ms", lambda s: f"{s['front_first_n']}, {show(s['front_first_median'])}"),
    ("keys to old window ms, 95 %", lambda s: f"{show(s['keys_median'])}, {show(s['keys_95'])}"),
    ("told where to go more than once", lambda s: show(s["writes_over_1"])),
    ("wrong at the end", lambda s: f"{s['failed']} of {s['ended']}"), ("not measured", lambda s: show(s["not_measured"])),
]
wrong = [("wrong", lambda s: show(s["failed"])), ("ended on another workspace", lambda s: show(s["pulled_back"])), ("in corner", lambda s: show(s["in_corner"])),
         ("off by over 2", lambda s: show(s["off"])), ("left over", lambda s: show(s["left_over"])), ("order", lambda s: show(s["order_wrong"])),
         ("front app", lambda s: show(s["front_wrong"])), ("keys", lambda s: show(s["keys_wrong"])), ("window on top", lambda s: show(s["top_wrong"])),
         ("desktop seen: times, median ms", lambda s: f"{s['seen_bare_n']}, {show(s['seen_bare_median'])}"),
         ("slides", lambda s: show(s["slides_n"])), ("back and forth", lambda s: show(s["bounced_n"]))]
short = [
    ("desktop seen", lambda s: f"{s['seen_bare_n']} (longest {show(s['seen_bare_max'])} ms)"),
    ("slides", lambda s: f"{s['slides_n']} (longest {show(s['slide_ms_max'])} ms)"), ("back and forth", lambda s: show(s["bounced_n"])),
    ("over 0.3 s", lambda s: show(s["late_n"])), ("first new window seen", lambda s: f"{show(s['seen_first_median'])} ms"),
    ("all in place", lambda s: f"{show(s['ready_median'])} ms"), ("new app in front", lambda s: f"{show(s['front_median'])} ms"),
    ("front app changed first", lambda s: show(s["front_first_n"])),
    ("keys to old window", lambda s: f"{show(s['keys_median'])} ms, 9 in 10 under {show(s['keys_90'])}"),
    ("wrong at the end", lambda s: f"{s['failed']} of {s['ended']}")]
for system, system_runs in sorted(runs.items()):
    lines += [f"## {system}", "", "All kinds of app together, there and back. Counts are switches.", "",
              "| build | switches | " + " | ".join(c[0] for c in short) + " | quick succession wrong | five in a hurry wrong | first visits wrong | app quits: wrong |", "|---|---|" + "---|" * (len(short) + 4)]
    for label in order:
        of = lambda *sorts: [w for (_, l), run in system_runs.items() if l == label for w in run["switches"] if w["sort"] in sorts]
        if single := of("arrive", "leave"):
            cells = [c[1](summary(single)) for c in short]
        else:
            cells = ["–"] * len(short)
        bad = lambda found: f"{sum(not w['ok'] for w in found)} of {len(found)}"
        lines.append(f"| {label[:7]} | {len(single)} | " + " | ".join(cells + [bad(of("1-2-3", "1-2-1")), bad(of("burst")), bad(of("first")), bad(of("quit"))]) + " |")
    lines += ["", *gate.table(system_runs, order, settings), "", "<details><summary>Per kind of app</summary>", ""]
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
    rows("The app quits while its window arrives, by key", "Asked to quit 20 to 200 ms after the key. The other window must take the whole place.", wrong, ["quit"])
    rows("First visits", "Each workspace for the first time after the start, by focusing a window there.", wrong, ["first"])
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
              f"Switches in which it was held up for more than one picture (17 ms), left out above: {sum(not w['measured'] for run in system_runs.values() for w in run['switches'])} of {sum(len(run['switches']) for run in system_runs.values())}. "
              f"Pictures of the screen: {sum(any(e['ok'] for e in run['eyes']) for run in system_runs.values())} of {len(system_runs)} runs.", "", "</details>", ""]
    out["systems"].setdefault(system, {})["calibration"] = calibration.get(system, {})
if notes:
    lines += ["## Problems", ""] + [f"- {n}" for n in notes]
table.write_text("\n".join(lines) + "\n")
data.write_text(json.dumps(out, indent=1))
