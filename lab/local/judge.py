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


def on(events, d):
    """The events of one display, and those that belong to none."""
    return [e for e in events if e.get("d", d) == d]


def elsewhere(events, scene, w, d):
    """(faults while it happened, faults at the end) on display `d`, to which the last workspace asked for does not belong."""
    display, key = scene["displays"][d], str(d)
    screen, before, after = display["screen"], w["before"].get(key), w["after"].get(key)
    steps = analyse.timeline(events, scene["windows"])
    role = lambda i: scene["windows"][i]["role"]
    here = lambda ws: scene["workspaces"].get(ws, {"windows": {}})["windows"]
    final, atend = analyse.at(steps, w["end"]), []
    for i, state in final.items():
        if i in here(after):
            if not analyse.near(state, here(after)[i]):
                atend.append(f"{role(i)} at {list(state)}, not {list(here(after)[i])}")
        elif not analyse.parked(state, screen):
            atend.append(f"{role(i)} visible on display {d + 1}")
    atend += [f"{role(i)} is gone" for i in here(after) if i not in final]
    if any(scene["workspaces"][ws]["display"] == d for ws in w["path"]):
        return [], atend  # The burst asked for something here
    during, start = [], analyse.at(steps, w["start"])
    cuts = [(t, state) for t, state in steps if w["start"] < t <= w["end"]]
    for i in here(before):
        if any(state.get(i) != start.get(i) for _, state in cuts):
            during.append(f"{role(i)} moved")
    for i in final:
        if i not in here(before) and any(i in state and not analyse.parked(state[i], screen) for _, state in cuts):
            during.append(f"{role(i)} showed up on display {d + 1}")
    bare = analyse.uncovered(steps, w["start"], w["end"], display["points"], whole=False)
    if bare:
        during.append(f"desktop bare for {bare} ms")
    if any(c[1] > w["start"] for c in covers(on(events, d), w["end"])):
        during.append("a cover came up")
    return during, atend


def switch(events, app_events, scene, w):
    """analyse.switch for the display of the last workspace asked for, twice where a cover was up: as it happened, and as
    it could be seen. Then the other displays."""
    everything = compact([e for e in events if e["t"] <= w["end"]], w["start"] - 0.5)
    d = scene["workspaces"][w["to"]]["display"]
    display = scene["displays"][d]
    scene = {**scene, "screen": display["screen"], "points": display["points"]}
    events = on(everything, d)
    app_events = [e for e in app_events if e["t"] <= w["end"]]
    raw = analyse.switch(events, app_events, scene, w["go"], w["end"], w["to"], w["start"])
    cover = [c for c in covers(events, w["end"]) if c[1] > w["start"]]
    r = analyse.switch(lifted(events, cover), app_events, scene, w["go"], w["end"], w["to"], w["start"]) if cover else raw
    r["display"], r["measured"] = d, raw["blind"] <= 1000 / display["hz"] + 0.5  # A look later than one picture may have missed it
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
        mine = {i for ws, p in scene["workspaces"].items() if p["display"] == d for i in p["windows"]}
        frames = analyse.timeline(events, mine)
        base = analyse.at(frames, w["start"])
        moved = next((t for t, state in frames if t > w["start"] and state != base), None)
        inside = [e for e in events if e["e"] == "seen" and under(cover, e["t"])]
        lab = lambda c: bool(c) and max(c) > 40
        r["cover"] = {"longest": round(max(b - a for a, b in cover) * 1000), "count": len(cover), "in_time": moved is None or cover[0][0] <= moved + 0.001,
                      "drawn": all(lab(c) for e in inside for c in e["c"]) if inside and scene.get("eyes") else None}
    if not scene.get("eyes"):
        r["seen_bare"] = None
    other = [elsewhere(everything, scene, w, n) for n in range(len(scene["displays"])) if n != d]
    r["other"] = [f for during, atend in other for f in during + atend] if other else None
    r["other_end"] = [f for _, atend in other for f in atend]
    r["moved"] = None
    if w.get("kind") == "focus":  # The workspace was visible already: nothing may move anywhere
        frames = analyse.timeline(everything, scene["windows"])
        base = analyse.at(frames, w["start"])
        r["moved"] = any(state != base for t, state in frames if w["start"] < t <= w["end"]) or any(e["e"] == "cover" and e["on"] and e["t"] > w["start"] for e in everything)
    r["wrong_ws"] = w.get("model", w["to"]) != w["to"]
    r["ok"] = r["ok"] and not r["wrong_ws"] and not r["other_end"]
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
    out += w["other_end"]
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


def switch_rows(found, title, need, hz=60):
    frame = 1000 / hz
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
        count(f"1 Bare desktop, {title}", "0", sum(b > 0 for b in bare), len(bare), need, f", longest {max(bare, default=0):g} ms, {sum(b >= frame for b in bare)} of at least one picture ({frame:.1f} ms)" if any(bare) else ""),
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
    out, displays = [], raw["displays"]
    by = lambda part, group=None: [w for w in raw["switches"] if w["part"] == part and (group is None or w["group"] == group)]
    several = len(displays) > 1
    for part, text in (("switch", ""), ("load", " under load")):
        if part not in raw["parts"]:
            continue
        real = [w for w in by(part) if w["kind"] == "switch"]
        for group, title, need in (("own", "own windows", 60), ("owner", "the owner's windows", 40)):
            for d, display in enumerate(displays):
                some = [w for w in real if w["group"] == group and w["display"] == d]
                out += switch_rows(some, title + text + (f", display {d + 1}" if several else ""), need // len(displays), display["hz"])
        out.append(times(f"5 Keyboard at the new window, own windows{text}", [w["keys_late"] for w in real if w["group"] == "own" and w["measured"]], 60, 100, 60))
        if several:
            out.append(count(f"D A switch changes nothing on the other display{text}", "0", sum(bool(w["other"]) for w in real), len(real), 60))
            jumps = [w for w in by(part) if w["kind"] == "focus"]
            out.append(count(f"D To a workspace visible on the other display: windows moved{text}", "0", sum(w["moved"] for w in jumps), len(jumps), 10))
            out.append(count(f"D The same: wrong window in front{text}", "0", sum(not w["ok"] for w in jumps), len(jumps), 10))
            out.append(times(f"D The same: window in front{text}", [w["window_front"] for w in jumps if w["measured"]], 60, 100, 10))
    if "burst" in raw["parts"]:
        found = by("burst", "burst")
        for name in dict.fromkeys(w["burst"] for w in found):
            some = [w for w in found if w["burst"] == name]
            out.append(count(f"6 Last key wins, {name}", "0 wrong", sum(not w["ok"] for w in some), len(some), 1))
        out.append(count("6 Last key wins, all", "0 wrong", sum(not w["ok"] for w in found), len(found), 50))
        if several:
            out.append(count("6 The other display after a burst", "0 wrong", sum(bool(w["other_end"]) for w in found), len(found), 50))
    return out + raw.get("rows", [])


def table(label, now, other=None, then=None):
    before = {r[0]: r for r in then or []}
    lines = [f"| check | {label} | limit | result |" + (f" {other} | result |" if other else ""), "|---|---|---|---|" + ("---|---|" if other else "")]
    for name, number, limit, verdict in now:
        old = before.get(name)
        lines.append(f"| {name} | {number} | {limit} | {f'**{verdict}**' if verdict == 'FAIL' else verdict} |"
                     + ((f" {old[1]} | {old[3]} |" if old else " not measured | |") if other else ""))
    return "\n".join(lines)
