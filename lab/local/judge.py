"""Turns a recording of gate.py into numbers and one table. Starts nothing; test_judge.py covers it."""
import pathlib, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import analyse
from analyse import middle, p95

MOST_COVER = 4500


def covers(events, end):
    """[(on, off)]: when the window manager's own cover lay over the display."""
    out, on = [], None
    for e in events:
        if e["e"] == "cover":
            if e["on"]:
                on = e["t"]
            elif on is not None:
                out.append((on, e["t"]))
                on = None
    return out + ([(on, end)] if on is not None else [])


def under(cover, t):
    return next((c for c in cover if c[0] <= t < c[1]), None)


def lifted(events, cover):
    """The same recording as somebody in front of the display sees it: what happens under a cover happens when it goes."""
    out, held = [], {}
    for e in events:
        c = under(cover, e["t"]) if e["e"] in ("win", "seen") else None
        if not c:
            out.append(e)
        elif e["e"] == "seen":
            held[c, "seen"] = {**e, "t": c[1]}
        else:
            h = held.setdefault((c, "win"), {"t": c[1], "e": "win", "w": {}, "gone": []})
            h["gone"] = [w for w in h["gone"] if str(w) not in e["w"]] + e["gone"]
            h["w"] = {k: v for k, v in h["w"].items() if int(k) not in e["gone"]} | e["w"]
    return sorted(out + list(held.values()), key=lambda e: e["t"])


def compact(events, start):
    """One event for everything before `start`, so a long recording is not read again for every switch."""
    state, last = {}, {}
    rest = []
    for e in events:
        if e["t"] >= start:
            rest.append(e)
        elif e["e"] == "win":
            for w in e["gone"]:
                state.pop(str(w), None)
            state |= e["w"]
        elif e["e"] in ("front", "top", "seen", "cover"):
            last[e["e"]] = e
    return [{"t": start - 1, "e": "win", "w": state, "gone": []}, *sorted(last.values(), key=lambda e: e["t"]), *rest]


def switch(events, app_events, scene, w):
    """analyse.switch, twice where a cover was up: as it happened, and as it could be seen."""
    events = compact([e for e in events if e["t"] <= w["end"]], w["start"] - 0.5)
    app_events = [e for e in app_events if e["t"] <= w["end"]]
    raw = analyse.switch(events, app_events, scene, w["go"], w["end"], w["to"], w["start"])
    cover = [c for c in covers(events, w["end"]) if c[1] > w["start"]]
    r = analyse.switch(lifted(events, cover), app_events, scene, w["go"], w["end"], w["to"], w["start"]) if cover else raw
    r["first"] = min((x["shown"] for x in raw["windows"].values() if x["shown"] is not None), default=None)
    ready = [x["placed"] for x in r["windows"].values() if x["shown"] is not None and x["placed"] is not None]
    seen_first = min((x["shown"] for x in r["windows"].values() if x["shown"] is not None), default=None)
    r["together"] = round(max(ready) - seen_first, 1) if len(ready) > 1 and seen_first is not None else None  # One window is always together
    r["old_after"] = round(r["old_gone"] - seen_first, 1) if r["old_gone"] is not None and seen_first is not None else None
    # In front means this window, not just its app
    focus = scene["workspaces"][w["to"]]["focus"]
    tops = [e for e in events if e["e"] == "top" and e["t"] <= w["end"]]
    before = [e["w"] for e in tops if e["t"] <= w["go"]]
    came = next((e["t"] for e in tops if e["t"] > w["go"] and e["w"] == focus), None)
    r["window_front"] = 0 if before and before[-1] == focus else None if came is None else round((came - w["go"]) * 1000, 1)
    r["cover"] = None
    if cover:
        moved = next((t for t, s in analyse.timeline(events, scene["windows"]) if t > w["start"]), None)
        inside = [e for e in events if e["e"] == "seen" and under(cover, e["t"])]
        lab = lambda c: bool(c) and max(c) > 40
        r["cover"] = {"longest": round(max(b - a for a, b in cover) * 1000), "count": len(cover), "in_time": moved is None or cover[0][0] <= moved + 0.001,
                      "drawn": all(lab(c) for e in inside for c in e["c"]) if inside and scene.get("eyes") else None}
    if not scene.get("eyes"):
        r["seen_bare"] = None
    r["wrong_ws"] = w.get("model", w["to"]) != w["to"]
    r["ok"] = r["ok"] and not r["wrong_ws"]
    return {**w, **r}


def why(w):
    """What was wrong at the end, in words."""
    out = [f"{role} {', '.join(x['wrong'])} {list(x['final'] or [])}" for role, x in w["windows"].items() if x["wrong"]]
    if w["wrong_ws"]:
        out.append(f"workspace {w['model']} shown")
    for key, text in (("left_over", "an old window still visible"), ("front_wrong_after", "another app in front"), ("top_wrong", "another window on top"),
                      ("keys_wrong", "keyboard elsewhere")):
        if w[key]:
            out.append(text)
    return f"{'-'.join(w['path'])} at {w['go']:.3f}: " + "; ".join(out)


# ---- the table: (check, number, limit, verdict)

def count(name, limit, bad, of, need, extra=""):
    verdict = "not measured" if not of else "FAIL" if bad else "pass" if of >= need else "too few"
    return [name, f"{bad} of {of}{extra}" if of else "–", limit, verdict]


def times(name, values, median, most, need, limit=None):
    values = [v for v in values if v is not None]
    if not values:
        return [name, "–", limit or f"{median}, {most} ms", "not measured"]
    m, p = middle(values), p95(values)
    return [name, f"{m:g}, {p:g} ms", limit or f"{median}, {most} ms", "FAIL" if m > median or p > most else "pass" if len(values) >= need else "too few"]


def switch_rows(found, title, need):
    seen = [w for w in found if w["measured"]]
    blind = len(found) - len(seen)
    bare = [w["partly_bare"] for w in seen if w["partly_bare"] is not None]
    kinds = {}
    for w in seen:
        for role, x in w["windows"].items():
            if x["shown"] is not None:
                k = kinds.setdefault(w["names"].get(role, role), [0, 0])
                k[0] += x["steps"] > 1
                k[1] += 1
    slid = ", ".join(f"{k} {a} of {b}" for k, (a, b) in sorted(kinds.items()) if a)
    arrivals = sum(b for _, b in kinds.values())
    late = lambda key: [w[key] for w in seen]
    pixels = [w["seen_bare"] for w in seen if w["seen_bare"] is not None]
    rows = [
        count(f"1 Bare desktop, {title}", "0", sum(b > 0 for b in bare), len(bare), need, f", longest {max(bare, default=0):g} ms" if any(bare) else ""),
        count(f"1 Bare desktop by colour, {title}", "0", sum(b > 0 for b in pixels), len(pixels), need, f", longest {max(pixels):g} ms" if any(pixels) else ""),
        count(f"2 Slides, {title}", "0", sum(a for a, _ in kinds.values()), arrivals, need, f" ({slid})" if slid else ""),
        times(f"3 First new window, {title}", late("first"), 65, 100, need),
        times(f"4 New ones together, {title}", late("together"), 60, 60, need // 3, "95 % 60 ms"),
        times(f"4 Old ones gone after, {title}", late("old_after"), 100, 100, need, "95 % 100 ms"),
        times(f"5 New window in front, {title}", late("window_front"), 60, 100, need),
        count(f"5 Right window in front at the end, {title}", "0 wrong", sum(w["front_wrong_after"] or w["top_wrong"] or w["wrong_ws"] for w in found), len(found), need),
        count(f"9 Hidden windows seen, or shown ones in a corner, {title}", "0", sum(bool(w["left_over"] or w["in_corner"]) for w in found), len(found), need),
        count(f"- Place, size or order wrong, {title}", "0", sum(bool(w["off"]) for w in found), len(found), need),
    ]
    if any(w["cover"] for w in found):
        c = [w["cover"] for w in found if w["cover"]]
        drawn = [x["drawn"] for x in c if x["drawn"] is not None]
        rows += [count(f"12 Cover missing or late, {title}", "0", len(found) - sum(x["in_time"] for x in c), len(found), need),
                 count(f"12 Cover up but nothing drawn, {title}", "0", sum(not d for d in drawn), len(drawn), 1),
                 [f"12 Longest cover, {title}", f"{max(x['longest'] for x in c)} ms", f"{MOST_COVER} ms", "FAIL" if max(x["longest"] for x in c) > MOST_COVER else "pass"]]
    if blind:
        rows.append([f"- Switches the recorder missed a picture of, {title}", f"{blind} of {len(found)}", "left out above", "FAIL" if blind * 3 > len(found) else "info"])
    return rows


def rows(raw):
    """All rows of one run. `raw` is what gate.py writes."""
    out, by = [], lambda part, group=None: [w for w in raw["switches"] if w["part"] == part and (group is None or w["group"] == group)]
    for part, text in (("switch", ""), ("load", " under load")):
        if part in raw["parts"]:
            for group, title, need in (("own", "own windows", 60), ("owner", "the owner's windows", 40)):
                out += switch_rows(by(part, group), title + text, need)
            keys = [w["keys_late"] for w in by(part, "own") if w["measured"]]
            out.append(times(f"5 Keyboard at the new window, own windows{text}", keys, 60, 100, 60))
    if "burst" in raw["parts"]:
        found = by("burst")
        for name in dict.fromkeys(w["burst"] for w in found):
            some = [w for w in found if w["burst"] == name]
            out.append(count(f"6 Last key wins, {name}", "0 wrong", sum(not w["ok"] for w in some), len(some), 1))
        out.append(count("6 Last key wins, all", "0 wrong", sum(not w["ok"] for w in found), len(found), 50))
    return out + raw.get("rows", [])


def table(label, now, other=None, then=None):
    before = {r[0]: r for r in then or []}
    lines = [f"| check | {label} | limit | result |" + (f" {other} | result |" if other else ""), "|---|---|---|---|" + ("---|---|" if other else "")]
    for name, number, limit, verdict in now:
        old = before.get(name)
        lines.append(f"| {name} | {number} | {limit} | {f'**{verdict}**' if verdict == 'FAIL' else verdict} |"
                     + ((f" {old[1]} | {old[3]} |" if old else " not measured | |") if other else ""))
    return "\n".join(lines)
