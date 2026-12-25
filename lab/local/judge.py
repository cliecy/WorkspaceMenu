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


def watching(events, d, start, end):
    """Whether pictures of display `d` came in all that time. Silence of a broken stream must not look like a clean switch."""
    states = [e for e in events if e["e"] == "eyes" and e["d"] == d and e["t"] <= end]
    before = [e["ok"] for e in states if e["t"] <= start]
    return bool(before) and before[-1] and all(e["ok"] for e in states if e["t"] > start)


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
    final = analyse.at(steps, w["end"])

    def faults(states, ws):
        out = []
        for i, state in states.items():
            if i in here(ws):
                if not analyse.near(state, here(ws)[i]):
                    out.append(f"{role(i)} at {list(state)}, not {list(here(ws)[i])}")
            elif not analyse.parked(state, screen):
                out.append(f"{role(i)} visible on display {d + 1}")
        return out + [f"{role(i)} is gone" for i in here(ws) if i not in states]

    atend = faults(final, after)
    if any(scene["workspaces"][ws]["display"] == d for ws in w["path"]):
        return [], atend  # The burst asked for something here
    during, start = [], analyse.at(steps, w["start"])
    old = faults(start, before)
    atend = [f for f in atend if f not in old]  # What an earlier burst left behind was counted there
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


HIDES_A_SLIDE = 100  # ms; macOS takes over 200 for one, so a shorter pause still shows two places


def looks(events, go):
    """{ms after go of an event: ms of the look before it}. What an event says happened between the two."""
    late = {e["t"]: e["ms"] for e in events if e["e"] == "blind"}
    out = {"win": {}, "top": {}, "cover": {}}
    for e in events:
        if e["e"] in out:
            p = e["p"] if "p" in e else e["t"] - late.get(e["t"], 8 if e["e"] == "win" else 12) / 1000  # Older recordings only name pauses over 8 ms
            out[e["e"]][round((e["t"] - go) * 1000, 1)] = round((p - go) * 1000, 1)
    return out


def between(a, b=None):
    """Bounds of a - b (or of a), each given as (at the earliest, at the latest)."""
    b = b or (0, 0)
    return max(0, round(a[0] - b[1], 1)), max(0, round(a[1] - b[0], 1))


def bare_bounds(steps, start, end, points, before):
    """(at least, at most) ms in which one of the points was open. A window that left and one that came between the same
    two looks may have left the desktop bare for all of that time."""
    points = analyse.resting([analyse.at(steps, start), analyse.at(steps, end)], points)
    if not points:
        return None
    cuts = [(t, state) for t, state in steps if start < t <= end]
    surely, maybe = [], []
    for point in points:
        over = lambda state: {i for i, r in state.items() if analyse.covers(r, point)}
        had, open_since = over(analyse.at(steps, start)), None
        for t, state in cuts:
            has, p = over(state), before(t)
            if had and not has:
                open_since = (p, t)
            elif has and not had and open_since:
                surely.append((open_since[1], p))
                maybe.append((open_since[0], t))
            elif has and had and not has & had:
                maybe.append((p, t))
            had = has
    def length(spans):
        total, reached = 0, start
        for a, b in sorted(spans):
            total += max(0, b - max(a, reached))
            reached = max(reached, b)
        return round(total * 1000, 1)
    return length(surely), length(maybe)


def switch(events, app_events, scene, w):
    """analyse.switch for the display of the last workspace asked for, twice where a cover was up: as it happened, and as
    it could be seen. Then the other displays."""
    everything = compact([e for e in events if e["t"] <= w["end"]], w["start"] - 0.5)
    d = scene["workspaces"][w["to"]]["display"]
    display = scene["displays"][d]
    place = scene["workspaces"][w["to"]]
    scene = {**scene, "screen": display["screen"], "points": display["points"]}
    if place.get("front"):  # Another program's tiny window has the keyboard there: that is how it should look again
        scene["windows"] = {**scene["windows"], place["focus"]: {**scene["windows"][place["focus"]], "pid": place["front"]}}
    events = on(everything, d)
    app_events = [e for e in app_events if e["t"] <= w["end"]]
    raw = analyse.switch(events, app_events, scene, w["go"], w["end"], w["to"], w["start"])
    cover = [c for c in covers(events, w["end"]) if c[1] > w["start"]]
    r = analyse.switch(lifted(events, cover), app_events, scene, w["go"], w["end"], w["to"], w["start"]) if cover else raw
    r["display"], r["hz"] = d, display["hz"]
    look = looks(events, w["go"])
    span = lambda ms, kind="win": None if ms is None else (look[kind].get(ms, ms), ms)
    # Useless only if one pause hides the whole switch
    changes = [round((t - w["go"]) * 1000, 1) for t, state in analyse.timeline(events, scene["windows"]) if w["go"] < t <= w["end"]]
    r["measured"] = not changes or span(changes[-1])[0] > 0
    shown = [x["shown"] for x in raw["windows"].values() if x["shown"] is not None]
    r["first"] = between(span(min(shown))) if shown else None
    arrived = [x for x in r["windows"].values() if x["shown"] is not None and x["placed"] is not None]
    # After a cover everything is seen at once, when it goes
    seen_first = span(min(x["shown"] for x in arrived)) if arrived else None
    r["together"] = between(span(max(x["placed"] for x in arrived)), seen_first) if len(arrived) > 1 else None  # One window is always together
    r["old_after"] = between(span(r["old_gone"]), seen_first) if r["old_gone"] is not None and seen_first else None
    seen = lifted(events, cover)
    p_of = lambda t: w["go"] + span(round((t - w["go"]) * 1000, 1))[0] / 1000
    r["bare_span"] = bare_bounds(analyse.timeline(seen, scene["windows"]), w["start"], w["end"], scene["points"], p_of)
    r["slide_unsure"] = [role for role, x in r["windows"].items() if x["shown"] is not None and x["steps"] < 2 and x["shown"] - span(x["shown"])[0] > HIDES_A_SLIDE]
    # In front means this window, not just its app
    focus = scene["workspaces"][w["to"]]["focus"]
    tops = [e for e in events if e["e"] == "top" and e["t"] <= w["end"]]
    before = [e["w"] for e in tops if e["t"] <= w["go"]]
    came = next((e["t"] for e in tops if e["t"] > w["go"] and e["w"] == focus), None)
    r["window_front"] = (0, 0) if before and before[-1] == focus else None if came is None else between(span(round((came - w["go"]) * 1000, 1), "top"))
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


# ---- the table: [check, number, limit, verdict, group]

def text(low, high):
    return f"{low:g}" if high - low <= 3.5 else f"{low:g} to {high:g}"


def count(name, limit, bad, of, need, extra="", maybe=0, group=""):
    """`bad` for sure, and `maybe` more that a pause of the recorder could hide."""
    verdict = "not measured" if not of else "FAIL" if bad else "not measured" if maybe else "pass" if of >= need else "too few"
    return [name, f"{f'{bad} to {bad + maybe}' if maybe else bad} of {of}{extra}" if of else "–", limit, verdict, group]


def times(name, values, median, most, need, limit=None, group=""):
    """`values`: (at the earliest, at the latest). Fails if even the earliest are over the limit."""
    values = [v if isinstance(v, (tuple, list)) else (v, v) for v in values if v is not None]
    limit = limit or f"{median}, {most} ms"
    if not values:
        return [name, "–", limit, "not measured", group]
    (m0, p0), (m1, p1) = [(middle(v), p95(v)) for v in ([a for a, _ in values], [b for _, b in values])]
    verdict = "FAIL" if m0 > median or p0 > most else "not measured" if m1 > median or p1 > most else "pass" if len(values) >= need else "too few"
    return [name, f"{text(m0, m1)}, {text(p0, p1)} ms", limit, verdict, group]


def switch_rows(found, title, need, hz=60):
    frame = 1000 / hz
    seen = [w for w in found if w["measured"]]
    if not found:
        return []
    of = len(found)
    bare = [w["bare_span"] for w in seen if w["bare_span"] is not None]
    # Bare for sure fails. Perhaps bare for less than one picture passes: nobody can have seen more than one.
    sure, perhaps = [b for b in bare if b[0] > 0], [b for b in bare if not b[0] and b[1] > frame]
    longest = max(sure or perhaps, key=lambda b: b[1], default=None)
    kinds = {}
    for w in seen:
        for role, x in w["windows"].items():
            if x["shown"] is not None:
                k = kinds.setdefault(w["names"].get(role, role), [0, 0])
                k[0] += x["steps"] > 1
                k[1] += 1
    slid = ", ".join(f"{k} {a} of {b}" for k, (a, b) in sorted(kinds.items()) if a)
    late = lambda key: [w[key] for w in seen]
    pixels = [w["seen_bare"] for w in seen if w["seen_bare"] is not None]
    a = {"group": title}
    rows = [
        count(f"1 Bare desktop, {title}", "0", len(sure), len(bare), need, f", longest {text(*longest)} ms" if longest else "", len(perhaps), **a),
        count(f"2 Slides, {title}", "0", sum(k for k, _ in kinds.values()), sum(k for _, k in kinds.values()), need, f" ({slid})" if slid else "", sum(len(w["slide_unsure"]) for w in seen), **a),
        times(f"3 First new window, {title}", late("first"), 65, 100, need, **a),
        times(f"4 New ones together, {title}", late("together"), 60, 60, need // 3, "95 % 60 ms", **a),
        times(f"4 Old ones gone after, {title}", late("old_after"), 100, 100, need, "95 % 100 ms", **a),
        times(f"5 New window in front, {title}", late("window_front"), 60, 100, need, **a),
        count(f"5 Right window in front at the end, {title}", "0 wrong", sum(w["front_wrong_after"] or w["top_wrong"] or w["wrong_ws"] for w in found), of, need, **a),
        count(f"9 Hidden windows seen, or shown ones in a corner, {title}", "0", sum(bool(w["left_over"] or w["in_corner"]) for w in found), of, need, **a),
        count(f"- Place, size or order wrong, {title}", "0", sum(bool(w["off"]) for w in found), of, need, **a),
    ]
    if any(w["group"] == "own" for w in found):
        rows.insert(1, count(f"1 Bare desktop by colour, {title}", "0", sum(b > 0 for b in pixels), len(pixels), need, f", longest {max(pixels):g} ms" if any(pixels) else "", **a))
    if any(w["cover"] for w in found):
        c = [w["cover"] for w in found if w["cover"]]
        drawn = [x["drawn"] for x in c if x["drawn"] is not None]
        rows += [count(f"12 Cover missing or late, {title}", "0", of - sum(x["in_time"] for x in c), of, need, **a),
                 count(f"12 Cover up but nothing drawn, {title}", "0", sum(not d for d in drawn), len(drawn), 1, **a),
                 [f"12 Longest cover, {title}", f"{max(x['longest'] for x in c)} ms", f"{MOST_COVER} ms", "FAIL" if max(x["longest"] for x in c) > MOST_COVER else "pass", title]]
    if len(seen) < of:
        rows.append([f"- Hidden whole by one pause of the recorder, {title}", f"{of - len(seen)} of {of}", "left out above", "info", title])
    return rows


def rows(raw):
    """All rows of one run. `raw` is what gate.py writes."""
    out, displays = [], raw["displays"]
    by = lambda part, group=None: [w for w in raw["switches"] if w["part"] == part and (group is None or w["group"] == group)]
    several = len(displays) > 1
    for part, more in (("switch", ""), ("load", " under load")):
        if part not in raw["parts"]:
            continue
        real = [w for w in by(part) if w["kind"] == "switch"]
        for group, title, need in (("own", "own windows", 60), ("owner", "the owner's windows", 40)):
            for d, display in enumerate(displays):
                some = [w for w in real if w["group"] == group and w["display"] == d]
                out += switch_rows(some, title + more + (f", display {d + 1}" if several else ""), need // len(displays), display["hz"])
        a = {"group": "both displays" + more if several else "own windows" + more}
        out.append(times(f"5 Keyboard at the new window, own windows{more}", [w["keys_late"] for w in real if w["group"] == "own"], 60, 100, 60, **a))
        if several:
            out.append(count(f"D A switch changes nothing on the other display{more}", "0", sum(bool(w["other"]) for w in real), len(real), 60, **a))
            jumps = [w for w in by(part) if w["kind"] == "focus"]
            out.append(count(f"D To a workspace visible on the other display: windows moved{more}", "0", sum(w["moved"] for w in jumps), len(jumps), 10, **a))
            out.append(count(f"D The same: wrong window in front{more}", "0", sum(not w["ok"] for w in jumps), len(jumps), 10, **a))
            out.append(times(f"D The same: window in front{more}", [w["window_front"] for w in jumps], 60, 100, 10, **a))
    if "burst" in raw["parts"]:
        found, a = by("burst", "burst"), {"group": "bursts"}
        for name in dict.fromkeys(w["burst"] for w in found):
            some = [w for w in found if w["burst"] == name]
            out.append(count(f"6 Last key wins, {name}", "0 wrong", sum(not w["ok"] for w in some), len(some), 1, **a))
        out.append(count("6 Last key wins, all", "0 wrong", sum(not w["ok"] for w in found), len(found), 50, **a))
        if several:
            out.append(count("6 The other display after a burst", "0 wrong", sum(bool(w["other_end"]) for w in found), len(found), 50, **a))
    return out + [[*r, "other parts"][:5] for r in raw.get("rows", [])]


def table(label, now, other=None, then=None, short=True):
    """`short`: what passed in one line per group, everything else in full."""
    before = {r[0]: r for r in then or []}
    lines = [f"| check | {label} | limit | result |" + (f" {other} | result |" if other else ""), "|---|---|---|---|" + ("---|---|" if other else "")]
    good = lambda r: short and r[3] in ("pass", "too few")
    for name, number, limit, verdict, _ in [r for r in now if not good(r)]:
        old = before.get(name)
        lines.append(f"| {name} | {number} | {limit} | {f'**{verdict}**' if verdict == 'FAIL' else verdict} |"
                     + ((f" {old[1]} | {old[3]} |" if old else " not measured | |") if other else ""))
    for group in dict.fromkeys(r[4] for r in now if good(r)):
        some = [r for r in now if good(r) and r[4] == group]
        said = "; ".join(f"{r[0].replace(f', {group}', '')} {r[1]}{' (few)' if r[3] == 'too few' else ''}" for r in some)
        worse = [r[0].replace(f", {group}", "") for r in some if r[0] in before and before[r[0]][3] == "FAIL"]
        lines.append(f"| {group}: {len(some)} more | {said} | | pass |" + ((f" {'failed there: ' + '; '.join(worse) if worse else '–'} | |") if other else ""))
    return "\n".join(lines)
