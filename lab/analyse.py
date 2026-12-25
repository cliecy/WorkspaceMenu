"""Turns one recording into numbers per switch. Pure: reads lists of events, starts nothing (test_analyse.py covers it).

A window is `parked` when at most 2 points of it are on the display. All times are ms after `go`, the moment the key
was pressed or the command was started."""
import statistics

PARKED, OFF = 2, 2
GAP = 10  # Between and around tiled windows; every window manager's config in the lab uses it


def slots(area, count):
    """Where `count` windows side by side belong."""
    x, y, w, h = area
    width = (w - GAP * (count + 1)) / count
    return [(x + GAP + i * (width + GAP), y + GAP, width, h - 2 * GAP) for i in range(count)]


def grid(area):
    """The points that are watched: 4 across and 3 down, none near an edge."""
    x, y, w, h = area
    return [(int(x + w * (2 * i + 1) / 8), int(y + h * (2 * j + 1) / 6)) for j in range(3) for i in range(4)]


def overlap(rect, screen):
    x, y, w, h = rect
    sx, sy, sw, sh = screen
    return min(x + w, sx + sw) - max(x, sx), min(y + h, sy + sh) - max(y, sy)


def parked(rect, screen):
    """Out of sight. A small window of a fixed size (iPhone Mirroring) is never taken off the screen by macOS: it keeps a
    sliver of its title bar in the corner, for every window manager."""
    width, height = overlap(rect, screen)
    return min(width, height) <= PARKED or (rect[2] < 400 and width <= 20 and height <= 100)


def covers(rect, point):
    return rect[0] <= point[0] < rect[0] + rect[2] and rect[1] <= point[1] < rect[1] + rect[3]


def near(a, b, count=4):
    return all(abs(p - q) <= OFF for p, q in zip(a[:count], b[:count]))


def timeline(events, windows):
    """[(time, {window: rect})]: the state after each change, for the lab's own windows."""
    state, out = {}, []
    for e in events:
        if e["e"] != "win":
            continue
        for key, v in e["w"].items():
            if int(key) in windows:
                state[int(key)] = tuple(v[1:5]) if v[5] else (0, 0, 0, 0)
        for gone in e["gone"]:
            state.pop(gone, None)
        out.append((e["t"], dict(state)))
    return out


def at(steps, t):
    last = {}
    for time, state in steps:
        if time > t:
            break
        last = state
    return last


def resting(states, points):
    """Points that some window covers both before the first key and after the last change. Only these can be bare: a gap
    between two windows, or an empty workspace, is not a fault."""
    return [p for p in points if all(any(covers(r, p) for r in state.values()) for state in states)]


def uncovered(steps, start, end, points, whole):
    """ms between start and end in which no window covers any of the points (`whole`) or at least one of them is open."""
    points = resting([at(steps, start), at(steps, end)], points)
    if not points:
        return None
    cuts = [(start, at(steps, start))] + [(t, s) for t, s in steps if start < t < end] + [(end, None)]
    total = 0
    for (t, state), (following, _) in zip(cuts, cuts[1:]):
        open_points = [not any(covers(r, p) for r in state.values()) for p in points]
        if all(open_points) if whole else any(open_points):
            total += following - t
    return round(total * 1000, 1)


def pictures(events, start, go, end, colors):
    """What the pictures of the screen show: ms in which a point that has a window before and after shows none, and when
    the first and the last point got its final colour. Empty without pictures."""
    seen = [e for e in events if e["e"] == "seen" and e["t"] <= end]
    before = [e["c"] for e in seen if e["t"] <= start]
    if not before:
        return {"seen_bare": None, "seen_first": None, "seen_last": None}
    same = lambda a, b: max(abs(x - y) for x, y in zip(a, b)) <= 40
    lab = lambda c: bool(c) and any(same(c, k) for k in colors)
    old, final = before[-1], seen[-1]["c"]
    rest = [i for i in range(len(final)) if lab(old[i]) and lab(final[i])]
    cuts = [(start, old)] + [(e["t"], e["c"]) for e in seen if start < e["t"]] + [(end, final)]
    bare = sum(b[0] - a[0] for a, b in zip(cuts, cuts[1:]) if any(not lab(a[1][i]) for i in rest))
    changed = [i for i in rest if not same(old[i], final[i])]
    times = [next((t for t, c in cuts if t > go and same(c[i], final[i])), None) for i in changed]
    # The last point counts from when it stays right
    stays = [max([t for (_, c), (t, _) in zip(cuts, cuts[1:]) if not same(c[i], final[i])], default=go) for i in changed]
    ms = lambda t: round((t - go) * 1000, 1)
    return {"seen_bare": round(bare * 1000, 1) if rest else None,
            "seen_first": ms(min(t for t in times if t)) if any(times) else None, "seen_last": ms(max(stays)) if stays else None}


def pairs(values):
    return zip(values, values[1:])


def switch(events, app_events, scene, go, end, target, start=None):
    """One switch, or a burst whose first key was at `start` and last at `go`. `scene`: screen, points, windows {id: {pid,
    role}}, workspaces {name: {windows: {id: expected rect}, focus}}."""
    start = go if start is None else start
    screen, place = scene["screen"], scene["workspaces"][target]
    steps = timeline(events, scene["windows"])
    ms = lambda t: None if t is None else round((t - go) * 1000, 1)
    first, final = at(steps, go), at(steps, end)
    result = {"to": target, "windows": {}}
    placed_times = []
    for w, expected in place["windows"].items():
        path = [(t, s[w]) for t, s in steps if go < t <= end and w in s]
        came_from_corner = w in first and parked(first[w], screen)
        shown = next((t for t, r in path if not parked(r, screen)), None) if came_from_corner else None
        # In place: the start of the last stretch in which the frame no longer changes by more than 2 points.
        placed, now = None, final.get(w)
        if now and not parked(now, screen):
            placed = go if w in first and near(first[w], now) else None
            for t, r in path:
                placed = None if not near(r, now) else t if placed is None else placed
        # Each time it comes out of the corner is a visit; more than one means the workspace went back and forth.
        visits, hidden = [], came_from_corner
        for t, r in path:
            if parked(r, screen):
                hidden = True
                continue
            if hidden:
                visits.append([])
                hidden = False
            if visits and (not visits[-1] or visits[-1][-1][1][:2] != r[:2] or visits[-1][-1][1][2:] != r[2:]):
                visits[-1].append((t, r))
        moves = [[v[0], *(b for a, b in zip(v, v[1:]) if a[1][:2] != b[1][:2])] for v in visits]
        places = max(moves, key=len, default=[])
        sizes = max(({r[2:] for _, r in v} for v in visits), key=len, default=set())
        wrong = []
        if not now or parked(now, screen):
            wrong.append("in corner")
        elif not near(now, expected, 2):
            wrong.append("wrong place")
        elif not near(now, expected):
            wrong.append("wrong size")
        result["windows"][scene["windows"][w]["role"]] = {
            "shown": ms(shown), "placed": ms(placed), "steps": len(places), "visits": len(visits), "sizes": len(sizes),
            "slide_ms": round((places[-1][0] - places[0][0]) * 1000, 1) if len(places) > 1 else 0, "wrong": wrong, "final": now}
        if placed is not None and came_from_corner:
            placed_times.append(placed)
    windows = result["windows"].values()
    result["slides"] = sum(w["steps"] > 1 for w in windows)
    result["long_slides"] = sum(w["steps"] > 3 for w in windows)
    result["slide_ms"] = max((w["slide_ms"] for w in windows), default=0)
    result["resized_in_view"] = sum(w["sizes"] > 1 for w in windows)
    result["spread"] = round((max(placed_times) - min(placed_times)) * 1000, 1) if placed_times else None
    result["ready"] = ms(max(placed_times)) if placed_times else None
    result["bare"] = uncovered(steps, start, end, scene["points"], whole=True)
    result["partly_bare"] = uncovered(steps, start, end, scene["points"], whole=False)
    result |= pictures(events, start, go, end, scene["colors"])
    result["in_corner"] = sum("in corner" in w["wrong"] for w in windows)
    result["off"] = sum(bool(set(w["wrong"]) & {"wrong place", "wrong size"}) for w in windows)
    others = [w for w in scene["windows"] if w not in place["windows"]]
    # `beside`: places on the other displays. A window at its own place there may be wide enough to reach into this one
    beside = scene.get("beside", {})
    result["left_over"] = sum(w in final and not parked(final[w], screen) and not (w in beside and near(final[w], beside[w], 2)) for w in others)
    back = lambda w: sum(parked(a, screen) and not parked(b, screen) for a, b in pairs([s[w] for t, s in steps if go < t <= end and w in s]))
    result["bounced"] = any(w["visits"] > 1 for w in windows) or any(back(w) for w in others if w in first and not parked(first[w], screen))
    leaves = [next((t for t, s in steps if go < t <= end and w in s and parked(s[w], screen)), None)
              for w in others if w in first and not parked(first[w], screen)]
    result["old_gone"] = ms(max(t for t in leaves if t)) if any(leaves) else None

    # Left to right order of the tiled windows, compared with the order they were put in.
    order = lambda frames: [w for w in sorted(place["tiled"], key=lambda w: frames.get(w, (0,))[0])]
    result["order_wrong"] = order(final) != order(place["windows"])

    focus, pid = place["focus"], scene["windows"][place["focus"]]["pid"]
    fronts = [e for e in events if e["e"] == "front" and e["t"] <= end]
    before = [e["pid"] for e in fronts if e["t"] <= go]
    came = [e["t"] for e in fronts if e["t"] > go and e["pid"] == pid]
    same_app = bool(before) and before[-1] == pid
    result["front"] = 0 if same_app else ms(came[0]) if came else None
    result["front_wrong_after"] = bool(fronts) and fronts[-1]["pid"] != pid
    roles = {w["pid"]: w["role"] for w in scene["windows"].values()}
    result["front_log"] = [[ms(e["t"]), roles.get(e["pid"], str(e["pid"]))] for e in fronts if e["t"] > go]
    place_time = result["windows"][scene["windows"][focus]["role"]]["placed"]
    result["front_before_placed"] = (round(place_time - result["front"], 1)
                                     if not same_app and result["front"] is not None and place_time is not None
                                     and result["front"] < place_time else 0)
    # Keys go to the window that is key in the active app; the apps themselves say when that is.
    keys = [e["t"] for e in app_events if e["e"] == "key" and e["w"] == focus and go < e["t"] <= end]
    result["keys_late"] = ms(keys[0]) if keys else None
    # Whose keyboard it is at the end, and which window of the front app is on top. Another program's app may not say.
    result["keys_wrong"] = not scene["windows"][focus].get("silent") and keyboard(app_events, end) != focus
    tops = [e for e in events if e["e"] == "top" and e["t"] <= end]
    result["top_wrong"] = bool(tops) and tops[-1]["w"] != focus
    # How often each arriving window was told where to go
    told = [sum(e["e"] == "set" and e["w"] == w and e["v"].startswith("AXPosition") and go < e["t"] <= end for e in app_events)
            for w in place["windows"] if not scene["windows"][w].get("silent")]
    result["writes"] = max(told, default=None)
    # A look that came more than a picture (1/60 s) late could have missed something: not measured rather than clean.
    result["blind"] = max((e["ms"] for e in events if e["e"] == "blind" and start < e["t"] < go + 0.6), default=0)
    result["measured"] = result["blind"] <= 17
    result["ok"] = not (result["keys_wrong"] or result["top_wrong"] or result["in_corner"] or result["off"] or result["left_over"] or result["order_wrong"] or result["front_wrong_after"])
    return result


def keyboard(app_events, end):
    """The window that has the keyboard at the end. A slow app may get it late and give it back at once, while the app in
    front never lost it: then it is the one that still has it, not the one that got it last."""
    held, last = [], None
    for e in sorted((e for e in app_events if e["e"] in ("key", "unkey") and e["t"] <= end), key=lambda e: e["t"]):
        held = [w for w in held if w != e["w"]]
        if e["e"] == "key":
            held.append(e["w"])
            last = e["w"]
    return held[-1] if held else last


def middle(values):
    values = [v for v in values if v is not None]
    return round(statistics.median(values), 1) if values else None


def high(values):
    """The value that nine in ten stay at or below."""
    values = sorted(v for v in values if v is not None)
    return values[min(len(values) - 1, int(len(values) * 0.9))] if values else None


def p95(values):
    values = sorted(v for v in values if v is not None)
    return values[max(0, -(-len(values) * 95 // 100) - 1)] if values else None


def summary(results):
    """One row for many switches of the same sort. How it looked counts only where it was measured, how it ended always."""
    seen = [r for r in results if r["measured"]]
    col = lambda key: [r[key] for r in seen]
    many = lambda key: sum((r[key] or 0) > 0 for r in seen)
    gap = lambda a, b: [r[a] - r[b] for r in seen if r[a] is not None and r[b] is not None]
    longest = lambda key: max((v for v in col(key) if v is not None), default=None)
    return {
        "n": len(seen), "not_measured": len(results) - len(seen), "ended": len(results),
        "bare_n": many("bare"), "bare_median": middle(col("bare")), "bare_90": high(col("bare")), "bare_max": longest("bare"),
        "partly_bare_n": many("partly_bare"), "partly_bare_median": middle(col("partly_bare")), "partly_bare_90": high(col("partly_bare")),
        "seen_bare_n": many("seen_bare"), "seen_bare_of": sum(r["seen_bare"] is not None for r in seen),
        "seen_bare_median": middle(col("seen_bare")), "seen_bare_max": longest("seen_bare"),
        "seen_first_median": middle(col("seen_first")), "seen_first_95": p95(col("seen_first")),
        "seen_spread_median": middle(gap("seen_last", "seen_first")), "seen_spread_95": p95(gap("seen_last", "seen_first")),
        "old_after_median": middle(gap("old_gone", "seen_first")), "old_after_95": p95(gap("old_gone", "seen_first")),
        "slides_n": many("slides"), "long_slides_n": many("long_slides"), "slide_ms_max": longest("slide_ms"),
        "bounced_n": many("bounced"), "late_n": sum((r["ready"] or 0) > 300 for r in seen), "resized_n": many("resized_in_view"),
        "writes_median": middle(col("writes")), "writes_over_1": sum((r["writes"] or 0) > 1 for r in seen),
        "spread_median": middle(col("spread")), "ready_median": middle(col("ready")), "ready_90": high(col("ready")),
        "front_median": middle(col("front")), "keys_median": middle(col("keys_late")), "keys_90": high(col("keys_late")), "keys_95": p95(col("keys_late")),
        "front_first_n": many("front_before_placed"), "front_first_median": middle([v for v in col("front_before_placed") if v]),
        "old_gone_median": middle(col("old_gone")),
        **{k: sum(bool(r[k]) for r in results) for k in ("in_corner", "off", "left_over", "order_wrong", "keys_wrong", "top_wrong")},
        "front_wrong": sum(r["front_wrong_after"] for r in results), "failed": sum(not r["ok"] for r in results),
        # The model of the window manager itself, where it was asked: did the last request win?
        "pulled_back": sum(r.get("model", r["to"]) != r["to"] for r in results),
    }
