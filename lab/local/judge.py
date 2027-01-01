"""Turns a recording of gate.py into numbers and one table. Starts nothing; test_judge.py covers it."""
import pathlib, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import analyse
from analyse import middle, p95

MOST_COVER = 4500
AT_REST = "WorkspaceMenu Motion"  # The slide overlay stays in the list with nothing drawn; only the colours say when it is used

BLUR = "WorkspaceMenu Blur"  # The soft style's cover. What happens beneath it can be seen, so it hides nothing


def covers(events, end):
    """[(on, off, which window)]: when a window of the window manager itself lay over the display."""
    out, on = [], {}
    for e in events:
        if e["e"] == "cover" and e.get("name") != AT_REST:
            key = e["d"], e.get("w")
            if e["on"]:
                on.setdefault(key, (e["t"], f"'{e['name']}' (layer {e['layer']})" if e.get("name") else f"a window without a name (layer {e['layer']})" if "layer" in e else "its name was not recorded"))
            elif key in on:
                since, name = on.pop(key)
                out.append((since, e["t"], name))
    return sorted(out + [(since, end, name) for since, name in on.values()])


SHORTEST_COVER = 0.06  # s; pictures follow the window list by up to two of them, which is no cover yet


def drawn_covers(shown, steps, scene, blank, frame):
    """[(on, off, name)] by colour: where a point shows something that is neither the empty desktop nor the test window
    that is there by the list, something lies on top."""
    colours = {i: w["color"] for i, w in scene["windows"].items() if w.get("color")}
    out = []
    for a, b, c in shown:
        state = analyse.at(steps, a)
        strange = 0
        for i, point in enumerate(scene["points"]):
            there = [colours[w] for w, rect in state.items() if w in colours and analyse.covers(rect, point)]
            strange += blank[i] is not None and not is_blank(c[i], blank[i]) and not any(max(abs(x - y) for x, y in zip(c[i], k)) <= 12 for k in there)
        if strange * 4 >= len(scene["points"]):
            if out and a - out[-1][1] <= 1.5 * frame:
                out[-1][1] = b
            else:
                out.append([a, b])
    return [(a, b, "seen by its colours") for a, b in out if b - a >= SHORTEST_COVER]


def odd_pictures(shown, points, colours, old, new, beside, height):
    """[(time, what)] of the pictures that no moment of a switch explains. In a slide the old windows leave as far as the new
    ones have come, up or down, so one offset has to explain all points at once; without a slide every point shows the
    old or the new window. What a hidden window does in the last picture before the cover goes shows here as well: that
    picture is offset 0. `old`, `new`: [(role, rect)] front to back; `beside`: windows of other displays that may reach in."""
    named = lambda c: next((role for role, k in colours.items() if c and max(abs(a - b) for a, b in zip(c, k)) <= 12), None)

    def seen(windows, x, y):
        """The one on top there. Two beside each other in a list without an order may overlap, so then both are right."""
        there = [role for role, rect in windows if analyse.covers(rect, (x, y))]
        return set(there[:1] if windows and isinstance(windows, tuple) else there)

    reach = [seen(beside, *p) for p in points]
    still = [seen(old, *p) | seen(new, *p) | r for p, r in zip(points, reach)]
    moves = [[seen(new, x, y - way * o) | seen(old, x, y - way * (o - height)) | r for (x, y), r in zip(points, reach)]
             for way in (1, -1) for o in range(-24, int(height) + 48, 6)]
    fits = lambda picture, right: all(role is None or role in r for role, r in zip(picture, right))
    out, last, fine = [], None, True
    for t, c in shown:
        picture = [named(x) for x in c]
        if picture != last:
            last, fine = picture, fits(picture, still) or any(fits(picture, m) for m in moves)
        if fine:
            continue
        wrong = [(role, r) for role, r in zip(picture, still) if role and role not in r]
        out.append((t, ", ".join(dict.fromkeys(f"{role} seen where {' or '.join(sorted(r)) or 'no test window'} is" for role, r in wrong))))
    return out


def passing(odd, times, frame):
    """Whether only a single picture is odd and the next one came soon. Without a slide that is one app leaving a moment
    after the other. `times`: when the pictures came, and the end."""
    return len(odd) == 1 and next(t for t in times if t > odd[0][0]) - odd[0][0] <= 2.5 * frame


def slides(events):
    """Whether the slide style is on: its window is in the list from the start, also at rest."""
    return any(e["e"] == "cover" and e["on"] and e.get("name") == AT_REST for e in events)


def blurred(events, start, end):
    """Whether the soft blur came up between the two moments."""
    return any(e["e"] == "cover" and e["on"] and e.get("name") == BLUR and start < e["t"] <= end for e in events)


def standing(cover):
    """Whether this is no cover of a switch but a window that was left there."""
    return (cover[1] - cover[0]) * 1000 > MOST_COVER


def see_through(cover):
    return cover[2].startswith(f"'{BLUR}'")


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
            last[e["e"], e.get("d"), e.get("w") if e["e"] == "cover" else None] = e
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
    homes = {i: rect for p in scene["workspaces"].values() if p["display"] != d for i, rect in p["windows"].items()}
    # At its place on its own display, but wider than that has room for: not a fault of the switch
    reaches = lambda i, state: i in homes and analyse.near(state, homes[i], 2)

    def faults(states, ws):
        out = []
        for i, state in states.items():
            if i in here(ws):
                if not analyse.near(state, here(ws)[i]):
                    out.append(f"{role(i)} at {list(state)}, not {list(here(ws)[i])}")
            elif not analyse.parked(state, screen) and not reaches(i, state):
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
        if i not in here(before) and any(i in state and not analyse.parked(state[i], screen) and not reaches(i, state[i]) for _, state in cuts):
            during.append(f"{role(i)} showed up on display {d + 1}")
    bare = analyse.uncovered(steps, w["start"], w["end"], display["points"], whole=False)
    if bare:
        during.append(f"desktop bare for {bare} ms")
    during += [f"a cover came up: {c[2]}" for c in scene["covers"][d] if w["start"] < c[0] < w["end"] and not standing(c)]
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
                surely.append((open_since[1], p, point))
                maybe.append((open_since[0], t, point))
            elif has and had and not has & had:
                maybe.append((p, t, point))
            had = has
    return surely, maybe


def length(spans):
    """ms that the spans cover together."""
    total, reached = 0, 0
    for a, b, *_ in sorted(spans):
        total += max(0, b - max(a, reached))
        reached = max(reached, b)
    return round(total * 1000, 1)


def is_blank(color, blank, most=8):
    return bool(color) and blank is not None and max(abs(x - y) for x, y in zip(color, blank)) <= most


def neighbours(points):
    """{point: those directly beside, above or below it}, by index."""
    xs, ys = sorted({x for x, _ in points}), sorted({y for _, y in points})
    at = {(xs.index(x), ys.index(y)): i for i, (x, y) in enumerate(points)}
    return {i: [at[n] for n in ((a - 1, b), (a + 1, b), (a, b - 1), (a, b + 1)) if n in at] for (a, b), i in at.items()}


def pictures(events, start, end):
    """[(from, to, colours)] of one display."""
    seen = [e for e in events if e["e"] == "seen" and e["t"] <= end]
    return [(max(a["t"], start), b, a["c"]) for a, b in zip(seen, [e["t"] for e in seen[1:]] + [end]) if b > start]


def fading(shown, wall):
    """(picture before, pictures) at the end of `shown` in which the cover fades out: each is the same mix of the last full
    picture and the wallpaper everywhere. The owner's windows below are not in the pictures, so there the wallpaper comes
    through although a window is there."""
    def mix(c, full):
        known = [(x, k, w) for x, k, w in zip(c, full, wall) if w and x and k and max(abs(m - n) for m, n in zip(k, w)) > 12]
        if len(known) < 3:
            return None
        there = [(m - o, n - o) for x, k, w in known for m, n, o in zip(x, k, w)]
        part = sum(m * n for m, n in there) / sum(n * n for _, n in there)
        off = sum(max(abs(m - o - part * (n - o)) for m, n, o in zip(x, k, w)) > 8 for x, k, w in known)
        return part if off * 5 <= len(known) else None  # Something may move in a window meanwhile

    for n, (_, _, full, *_) in enumerate(shown[:-1]):
        parts = [mix(c, full) for _, _, c, *_ in shown[n + 1:]]
        if all(p is not None and p < 0.97 for p in parts) and any(p > 0.03 for p in parts):
            return shown[n], shown[n + 1:]
    return None, []


def cover_holes(shown, cover, points, wall, frame, moved, there, crack):
    """[(from, to)] in which a slide itself shows the empty desktop. `shown`: [(from, to, colours, bare points)]. Not counted:
    - before the first real window moved, a point where one still is: the cover is not complete yet and they lie below
    - while the cover fades out, a point that the last full picture had, if a real window is there
    - the gap between two pages. It takes one row of points, for no longer than `crack` allows"""
    a, b = cover
    row, out, runs = lambda some: {points[i][1] for i in some}, [], []
    inside = [p for p in shown if p[0] >= a + frame and p[1] <= b]
    full, fades = fading(inside, wall)
    for picture in inside + [(b, b, None, set())]:
        x, y, _, bare = picture
        if x < moved:
            bare = bare - there(x)
        if picture in fades:
            bare = bare - (there(x) - full[3])
        if len(bare) * 4 >= len(points):
            runs.append((x, y, row(bare)))
            continue
        if runs and all(len(r) == 1 for *_, r in runs):
            for r in {min(r) for *_, r in runs}:
                times = [(x, y) for x, y, some in runs if r in some]
                # A picture stays until the next one comes, so what counts is from picture to picture. While pages move, the
                # next one is soon there, even if one is left out
                if times[-1][0] - times[0][0] > crack or times[-1][1] - times[-1][0] > 2.5 * frame:
                    out.append((times[0][0], times[-1][1]))
        elif runs and runs[-1][1] - runs[0][0] > 1.5 * frame:
            out.append((runs[0][0], runs[-1][1]))
        runs = []
    return out


def crack(old, new, area, points, lasts):
    """How long the gap between two pages can stay at one place, in s: as high as what the windows leave free at the edges,
    and never slower than half of the slide's mean speed."""
    top, bottom = area[1], area[1] + area[3]
    column = lambda rects, x: [r for r in rects if r[0] <= x < r[0] + r[2]]
    edge = lambda rects, side: max((min(map(side, column(rects, x))) for x, _ in points if column(rects, x)), default=0)
    above, below = lambda r: max(0, r[1] - top), lambda r: max(0, bottom - r[1] - r[3])
    height = max(edge(old, below) + edge(new, above), edge(old, above) + edge(new, below))
    return height * 2 * lasts / area[3]


def bare_by_colour(shown, surely, maybe, points, rest, wall, frame, own, cover, start, end, moved=0, there=lambda t: set(), gap=0):
    """(ms for sure, whether more is possible). What the pictures show decides about each moment in which the window list
    leaves room for a bare desktop:
    - something is drawn at that point in every picture of that moment: not bare
    - the empty desktop is drawn there, and the list has no window there for longer than one picture: bare
    - else: possible. The owner's windows are not in the pictures, so there the empty desktop alone proves nothing.
    Between test apps the pictures alone are enough.
    `cover`, `moved`, `there`, `gap`: see `cover_holes`. `wall`: the wallpaper's colour at each point. It counts only where two points side by side show exactly that, so a
    window that happens to have such a colour somewhere is not taken for it. `rest`: the points that belong to windows."""
    beside = neighbours(points)
    if not any(wall[i] and wall[j] for i in rest for j in beside[i] if j in rest):
        return None, bool(maybe)

    def empty(c):
        some = {i for i in rest if is_blank(c[i], wall[i], 3)}
        return {i for i in some if some & set(beside[i])}

    shown = [(x, y, c, empty(c)) for x, y, c in shown]
    sure, possible = [], False
    index = {tuple(p): i for i, p in enumerate(points)}
    for a, b, point in maybe:
        i = index[tuple(point)]
        # What happens between two pictures is only seen in the next one
        following = next((t for t, *_ in shown if a < t <= a + frame + 0.002), None)
        since = following if following is not None else a
        if since >= b:
            since = a if following is None else None
        looks = [] if since is None else [(max(x, since), min(y, b)) for x, y, _, bare in shown if y > since and x < b and i in bare]
        if not looks:
            continue
        certain = next(((x, y) for x, y, q in surely if q == point and x >= a and y <= b), (0, 0))
        if certain[1] - certain[0] > frame:
            # At least one whole picture has to fall into the gap. A shorter one was over before the next picture was made.
            sure += [(max(x, certain[0]), min(y, certain[1])) for x, y in looks if min(y, certain[1]) - max(x, certain[0]) > frame]
        elif b - a > frame:
            possible = True
    if own and shown:
        lit = [i for i in range(len(points)) if own(shown[0][2][i]) and own(shown[-1][2][i])]
        rows = [{points[i][1] for i in bare} for *_, bare in shown]

        def gap_of_pages(n):
            """The strip of desktop between two pages of a slide: one whole row of points, in one picture only."""
            x, y, _, bare = shown[n]
            one = rows[n]
            return (len(one) == 1 and {i for i in rest if points[i][1] in one} <= bare and y - x <= 2.5 * frame and any(a <= x <= b for a, b, _ in cover)
                    and 0 < n < len(shown) - 1 and not one & (rows[n - 1] | rows[n + 1]))

        sure += [(x, y) for n, (x, y, _, bare) in enumerate(shown) if bare & set(lit) and not gap_of_pages(n)]
    for a, b, _ in cover:  # Only where neither page has a hole
        sure += cover_holes(shown, (a, b), points, wall, frame, moved, there, gap)
    return length(sure), possible


def switch(events, app_events, scene, w):
    """analyse.switch for the display of the last workspace asked for, twice where a slide was up: as it happened, and as
    it could be seen. A blur is no slide: beneath it everything counts when it happens. Then the other displays."""
    everything = compact([e for e in events if e["t"] <= w["end"]], w["start"] - 0.5)
    d = scene["workspaces"][w["to"]]["display"]
    display = scene["displays"][d]
    place = scene["workspaces"][w["to"]]
    scene = {**scene, "screen": display["screen"], "points": display["points"],
             "beside": {i: rect for p in scene["workspaces"].values() if p["display"] != d for i, rect in p["windows"].items()}}
    if place.get("front"):  # Another program's tiny window has the keyboard there: that is how it should look again
        scene["windows"] = {**scene["windows"], place["focus"]: {**scene["windows"][place["focus"]], "pid": place["front"]}}
    events = on(everything, d)
    app_events = [e for e in app_events if e["t"] <= w["end"]]
    raw = analyse.switch(events, app_events, scene, w["go"], w["end"], w["to"], w["start"])
    if "covers" not in scene:
        scene["covers"] = [covers(on(everything, n), w["end"]) for n in range(len(scene["displays"]))]
    frame, shown_colours = 1 / display["hz"], []
    # What the pictures show where nothing is: the wallpaper, or black if it could not be brought into them. Then no
    # colour can say that the desktop is bare, and nothing stands in for it.
    blank = (scene.get("blank") or {}).get(str(d)) or [[0, 0, 0]] * len(scene["points"])
    real = str(d) in (scene.get("wallpaper") or [])
    wall = [c if real and c and max(c) > 8 else None for c in blank]
    cover = [(a, min(b, w["end"]), name) for a, b, name in scene["covers"][d] if b > w["start"] and a < w["end"] and not standing((a, b))]
    by_colour = False
    if scene.get("eyes"):
        shown_colours = pictures(events, w["start"], w["end"])
        if not cover:
            cover = drawn_covers(shown_colours, analyse.timeline(events, scene["windows"]), scene, blank, frame)
            by_colour = bool(cover)
    solid = [c for c in cover if not see_through(c)]
    r = analyse.switch(lifted(events, solid), app_events, scene, w["go"], w["end"], w["to"], w["start"]) if solid else raw
    r["display"], r["hz"] = d, display["hz"]
    look = looks(events, w["go"])
    span = lambda ms, kind="win": None if ms is None else (look[kind].get(ms, ms), ms)
    # Useless only if one pause hides the whole switch
    changes = [round((t - w["go"]) * 1000, 1) for t, state in analyse.timeline(events, scene["windows"]) if w["go"] < t <= w["end"]]
    r["measured"] = not changes or span(changes[-1])[0] > 0
    shown = [x["shown"] for x in raw["windows"].values() if x["shown"] is not None]
    r["first"] = between(span(min(shown))) if shown else None
    # A slide is drawn over the windows for much longer than they take. What the list says is the time beneath it.
    timed = raw if by_colour else r
    arrived = [x for x in timed["windows"].values() if x["shown"] is not None and x["placed"] is not None]
    # After a cover everything is seen at once, when it goes
    seen_first = span(min(x["shown"] for x in arrived)) if arrived else None
    r["together"] = between(span(max(x["placed"] for x in arrived)), seen_first) if len(arrived) > 1 else None  # One window is always together
    r["old_after"] = between(span(timed["old_gone"]), seen_first) if timed["old_gone"] is not None and seen_first else None
    seen = events if shown_colours else lifted(events, solid)  # The colours know themselves what lay on top
    p_of = lambda t, kind="win": w["go"] + span(round((t - w["go"]) * 1000, 1), kind)[0] / 1000
    spans = bare_bounds(analyse.timeline(seen, scene["windows"]), w["start"], w["end"], scene["points"], p_of)
    r["bare_span"] = (length(spans[0]), length(spans[1])) if spans else None  # By the window list alone
    r["bare_sure"], r["bare_maybe"] = None, bool(spans) and r["bare_span"][1] > frame * 1000
    # Points with a test app before and after. Only there the pictures show what a person sees.
    in_view = lambda state, p: any(scene["windows"][i].get("color") and analyse.covers(rect, p) for i, rect in state.items())
    both = lambda: [p for p in scene["points"] if all(in_view(state, p) for state in ends)]
    if scene.get("eyes"):
        ends = [analyse.at(analyse.timeline(events, scene["windows"]), t) for t in (w["start"], w["end"])]
        rest = {scene["points"].index(p) for p in analyse.resting(ends, scene["points"])}
        lab = lambda c: any(max(abs(x - y) for x, y in zip(c, k)) <= 40 for k in scene["colors"]) if c else False
        if shown_colours:
            real = analyse.timeline(events, scene["windows"])
            moved = next((t for t, state in real if t > w["start"] and state != analyse.at(real, w["start"])), w["end"])
            there = lambda t: {i for i, p in enumerate(scene["points"]) if any(analyse.covers(rect, p) for rect in analyse.at(real, t).values())}
            page = lambda ws: list(scene["workspaces"].get(ws, {"windows": {}})["windows"].values())
            gap = crack(page((w.get("before") or {}).get(str(d))), page(w["to"]), display["area"], scene["points"], max((b - a for a, b, _ in solid), default=0))
            r["bare_sure"], r["bare_maybe"] = bare_by_colour(shown_colours, *(spans or ([], [])), scene["points"], rest, wall, frame,
                                                             lab if w.get("group", "own") != "owner" else None, solid if len(rest) == len(scene["points"]) else [], w["start"], w["end"], moved, there, gap)
            if r["bare_sure"] is None and spans and w.get("group") == "owner" and not solid:
                # The owner's windows are not in the pictures anyway. Without a slide the list alone decides
                r["bare_sure"] = length([x for x in spans[0] if x[1] - x[0] > frame])
    r["odd"] = None
    if shown_colours and w.get("group") == "own":
        role = lambda i: scene["windows"][i]["role"]
        here = lambda ws: [(role(i), rect) for i, rect in scene["workspaces"].get(ws, {"windows": {}})["windows"].items() if scene["windows"][i].get("color")]
        colours = {x["role"]: x["color"] for x in scene["windows"].values() if x.get("color")}
        r["odd"] = odd_pictures([(a, c) for a, _, c in shown_colours if a > w["go"]], scene["points"], colours, here(w["before"].get(str(d))), here(w["to"]),
                                [(role(i), rect) for i, rect in scene["beside"].items() if scene["windows"][i].get("color")], display["area"][3])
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
        drawn, blur = None, not solid
        if scene.get("eyes") and shown_colours and (not blur or both()):
            inside = [c for a, b, _ in cover for x, y, c in shown_colours if y > a + frame * 1.5 and x < b - frame]
            drawn = all(any(blank[i] is not None and not is_blank(k, blank[i]) for i, k in enumerate(c)) for c in inside) if inside else None
        r["cover"] = {"longest": round(max(b - a for a, b, _ in cover) * 1000), "count": len(cover), "by_colour": by_colour,
                      "blur": blur, "drawn": drawn,
                      # Late only if it was not there yet at the look before, when the first window had moved already
                      "in_time": moved is None or p_of(cover[0][0], "cover") <= moved + 0.001,
                      "after": 0 if moved is None else max(0, round((cover[0][0] - moved) * 1000))}
    other = [elsewhere(everything, scene, w, n) for n in range(len(scene["displays"])) if n != d]
    r["other"] = [f for during, atend in other for f in during + atend] if other else None
    r["other_end"] = [f for _, atend in other for f in atend]
    r["moved"] = None
    if w.get("kind") == "focus":  # The workspace was visible already: nothing may move anywhere
        frames = analyse.timeline(everything, scene["windows"])
        base = analyse.at(frames, w["start"])
        r["moved"] = any(state != base for t, state in frames if w["start"] < t <= w["end"]) or any(w["start"] < c[0] < w["end"] and not standing(c) for some in scene["covers"] for c in some)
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


# ---- the scrolling layout

def strip_columns(shown):
    """[[(window, rect), ...]] from left to right, each from top to bottom."""
    out = []
    for w, r in sorted(shown.items(), key=lambda x: (x[1][0], x[1][1])):
        if out and abs(out[-1][0][1][0] - r[0]) <= 2 and abs(out[-1][0][1][2] - r[2]) <= 2:
            out[-1].append((w, r))
        else:
            out.append([(w, r)])
    return out


def strip_gaps(shown):
    """(between columns, within stacks), a negative one is an overlap."""
    columns = strip_columns(shown)
    return ([b[0][1][0] - a[0][1][0] - a[0][1][2] for a, b in zip(columns, columns[1:])],
            [q[1] - p[1] - p[3] for c in columns for (_, p), (_, q) in zip(c, c[1:])])


def strip_faults(rects, top, names, display, others, gaps):
    """What is wrong with a scrolling workspace that is shown and at rest. `gaps`: as they were at the start."""
    out, screen, (ax, ay, aw, ah) = [], display["screen"], display["area"]
    shown = {w: r for w, r in rects.items() if not analyse.parked(r, screen)}
    out += [f"{names[w]} is gone" for w in names if w not in rects]
    if top not in names:
        out.append("another window has the focus")
    elif top not in shown:
        out.append(f"{names[top]} has the focus and is in a corner")
    else:
        x, y, w, h = rects[top]
        if x < ax - 1 or y < ay - 1 or x + w > ax + aw + 1 or y + h > ay + ah + 1:
            out.append(f"{names[top]} has the focus and is not fully in view: {list(rects[top])}")
    for found, first, what in zip(strip_gaps(shown), gaps, ("columns", "windows of a stack")):
        for gap in found:
            if gap < 0:
                out.append(f"{what} overlap by {-gap}")
            elif first is not None and abs(gap - first) > 1:
                out.append(f"a gap of {gap} between {what}, not {first}")
    for w, (x, y, width, height) in shown.items():
        for over, side, beyond in ((ax - x, "left", lambda o: o[0] < screen[0]), (x + width - ax - aw, "right", lambda o: o[0] + o[2] > screen[0] + screen[2])):
            if over > 1:
                if width - over < 40:
                    out.append(f"{names[w]} shows only {width - over} pt at the {side} edge")
                if any(beyond(o) and min(o[1] + o[3], screen[1] + screen[3]) > max(o[1], screen[1]) for o in others):
                    out.append(f"{names[w]} hangs over the {side} edge, where another display is")
    return out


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


def switch_rows(found, title, need, hz=60, slide=False):
    """`slide`: the build ran with the slide style."""
    frame = 1000 / hz
    seen = [w for w in found if w["measured"]]
    if not found:
        return []
    of = len(found)
    bare = [w["bare_sure"] for w in seen if w["bare_sure"] is not None]
    perhaps = [w for w in seen if w["bare_maybe"] and not w["bare_sure"]]
    kinds = {}
    for w in seen:
        for role, x in w["windows"].items():
            if x["shown"] is not None:
                k = kinds.setdefault(w["names"].get(role, role), [0, 0])
                k[0] += x["steps"] > 1
                k[1] += 1
    slid = ", ".join(f"{k} {a} of {b}" for k, (a, b) in sorted(kinds.items()) if a)
    late = lambda key: [w[key] for w in seen]
    a = {"group": title}
    rows = [
        count(f"1 Bare desktop, {title}", "0", sum(b > 0 for b in bare), len(bare), need, f", longest {max(bare):g} ms" if any(bare) else "", **a),
        count(f"2 Slides, {title}", "0", sum(k for k, _ in kinds.values()), sum(k for _, k in kinds.values()), need, f" ({slid})" if slid else "", sum(len(w["slide_unsure"]) for w in seen), **a),
        *([count(f"2 Pictures on the way that show a wrong window, {title}", "0", sum(bool(w["odd"]) for w in seen if w["odd"] is not None), sum(w["odd"] is not None for w in seen), need, **a)]
          if any(w.get("group", "own") == "own" for w in found) else []),
        times(f"3 First new window, {title}", late("first"), 65, 100, need, **a),
        times(f"4 New ones together, {title}", late("together"), 60, 60, need // 3, "95 % 60 ms", **a),
        times(f"4 Old ones gone after, {title}", late("old_after"), 100, 100, need, "95 % 100 ms", **a),
        times(f"5 New window in front, {title}", late("window_front"), 60, 100, need, **a),
        count(f"5 Right window in front at the end, {title}", "0 wrong", sum(w["front_wrong_after"] or w["top_wrong"] or w["wrong_ws"] for w in found), of, need, **a),
        count(f"9 Hidden windows seen, or shown ones in a corner, {title}", "0", sum(bool(w["left_over"] or w["in_corner"]) for w in found), of, need, **a),
        count(f"- Place, size or order wrong, {title}", "0", sum(bool(w["off"]) for w in found), of, need, **a),
    ]
    if perhaps:
        most = max((w["bare_span"] or (0, 0) for w in perhaps), key=lambda x: x[1])
        rows.insert(1, [f"1 Bare desktop possible by the window list, {title}", f"{len(perhaps)} of {len(seen)}, longest {text(*most)} ms", "only a hint", "info", title])
    listed = [w["cover"] for w in found if w["cover"] and not w["cover"]["by_colour"]]
    # Meant so: a cover that comes too late counts as hung, and for 30 s the soft blur stands in for the slide
    instead = slide and any(x["blur"] for x in listed)
    if instead:
        rows.append([f"12 Soft blur instead of the slide, {title}", f"{sum(x['blur'] for x in listed)} of {of}", "meant so for 30 s after a late cover", "info", title])
    if listed:
        drawn = [x["drawn"] for x in listed if x["drawn"] is not None]
        longest = max(x["longest"] for x in listed)
        if not (found[0].get("group") == "owner" and all(x["blur"] for x in listed)):  # A blur over windows that are not in the pictures
            # Since 3.0.0 the blur waits until the keys have been asked for, so only a missing one is a fault
            soft = not slide and all(x["blur"] for x in listed)
            if soft:
                after = sorted(x["after"] for x in listed)
                rows += [count(f"12 Blur missing, {title}", "0", of - len(listed), of, need, **a),
                         [f"12 Blur up after the first window moved, {title}", f"median {middle(after):g} ms, longest {after[-1]} ms", "after the keys, meant so", "info", title]]
            elif not instead:
                rows.append(count(f"12 Cover missing or late, {title}", "0", of - sum(x["in_time"] for x in listed), of, need, **a))
            rows.append(count(f"12 Cover up but nothing drawn, {title}", "0", sum(not d for d in drawn), len(drawn), 1, **a))
        rows += [[f"12 Longest cover, {title}", f"{longest} ms", f"{MOST_COVER} ms", "FAIL" if longest > MOST_COVER else "pass", title]]
    # Pictures say that something lay on top, but not to the millisecond since when, so this is no judgement
    coloured = [w["cover"]["longest"] for w in found if w["cover"] and w["cover"]["by_colour"]]
    if coloured:
        rows.append([f"12 Slide or blur seen by its colours, {title}", f"{len(coloured)} of {of}, median {middle(coloured):g} ms, longest {max(coloured)} ms", "only a hint", "info", title])
    if len(seen) < of:
        rows.append([f"- Hidden whole by one pause of the recorder, {title}", f"{of - len(seen)} of {of}", "left out above", "info", title])
    return rows


def rows(raw):
    """All rows of one run. `raw` is what gate.py writes."""
    out, displays = [], raw["displays"]
    for d, some in enumerate(raw.get("covers", [])):
        for a, b, name in [c for c in some if standing(c)][:4]:
            # Without a name it may be the slide overlay at rest
            out.append([f"12 A window stays over display {d + 1}: {name}", f"{b - a:.0f} s", f"{MOST_COVER / 1000:g} s", "FAIL" if name.startswith("'") else "info", "covers"])
    by = lambda part, group=None: [w for w in raw["switches"] if w["part"] == part and (group is None or w["group"] == group)]
    several = len(displays) > 1
    for part, more in (("switch", ""), ("load", " under load")):
        if part not in raw["parts"]:
            continue
        real = [w for w in by(part) if w["kind"] == "switch"]
        for group, title, need in (("own", "own windows", 60), ("owner", "the owner's windows", 40)):
            for d, display in enumerate(displays):
                some = [w for w in real if w["group"] == group and w["display"] == d]
                out += switch_rows(some, title + more + (f", display {d + 1}" if several else "") + (", by command" if any(w.get("keyless") for w in some) else ""), need // len(displays), display["hz"], slides(raw.get("events", [])))
        a = {"group": "both displays" + more if several else "own windows" + more}
        out.append(times(f"5 Keyboard at the new window, own windows{more}", [w["keys_late"] for w in real if w["group"] == "own" and not w.get("keyless")], 60, 100, 30 if any(w.get("keyless") for w in real) else 60, **a))
        if any(w.get("keyless") for w in real):
            out.append(times(f"5 Keyboard at the new window, own windows{more}, by command", [w["keys_late"] for w in real if w.get("keyless")], 60, 100, 30, **a))
        if several:
            out.append(count(f"D A switch changes nothing on the other display{more}", "0", sum(bool(w["other"]) for w in real), len(real), 60, **a))
            jumps = [w for w in by(part) if w["kind"] == "focus"]
            out.append(count(f"D To a workspace visible on the other display: windows moved{more}", "0", sum(w["moved"] for w in jumps), len(jumps), 10, **a))
            out.append(count(f"D The same: wrong window in front{more}", "0", sum(not w["ok"] for w in jumps), len(jumps), 10, **a))
            out.append(times(f"D The same: window in front{more}", [w["window_front"] for w in jumps], 60, 100, 10, **a))
    if "burst" in raw["parts"]:
        found, a = by("burst", "burst"), {"group": "bursts"}
        held = [w for w in found if w.get("held")]
        for name in dict.fromkeys(w["burst"] for w in found):
            some = [w for w in found if w["burst"] == name]
            out.append(count(f"6 Last key wins, {name}", "0 wrong", sum(not w["ok"] for w in some), len(some), 1, **a))
        tapped = [w for w in found if not w.get("held")]
        out.append(count("6 Last key wins, all", "0 wrong", sum(not w["ok"] for w in tapped), len(tapped), 50, **a))
        if held:
            out.append(count("6 Last key wins, all, Option held", "0 wrong", sum(not w["ok"] for w in held), len(held), 30, **a))
        if several:
            out.append(count("6 The other display after a burst", "0 wrong", sum(bool(w["other_end"]) for w in found), len(found), 50, **a))
    return out + [[*r[:4], (r[4:] or [""])[0] or "other parts"] for r in raw.get("rows", [])]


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
