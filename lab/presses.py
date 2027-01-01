"""Judges up to four presses of `close` by what the window server said was in front. Starts nothing; features.py has the tries."""

NTH = ("first", "second", "third", "fourth")
COUNTS = ("tries", "presses", "closed the one in front", "during the close before", "WRONG window closed", *(f"{x} press closed nothing" for x in NTH),
          "front changed at the press", "only a window of the other display in view", "a dialog was in front")


def judge(presses, gone, known, around, brought=False, dialog=False):
    """presses: [{"before": windows from the front right before the key, "after": 30 ms later}]. gone: the windows that have closed.
    known: the windows that take part; others, for example the browser's own little ones, are looked through. around: windows that nobody
    meant; brought: the Dock may have brought one of them to the front, and then it counts as meant. dialog: what is in front and not known
    is a file dialog. ({count: n}, windows that were closed though not in front, [(number of the press, window in front) that closed nothing])"""
    n, allowed, due, idle = dict.fromkeys(COUNTS, 0), set(), set(), []
    n["tries"] = 1
    front = lambda windows: next((w for w in windows if w in known), None)
    for number, press in enumerate(presses, 1):
        n["presses"] += 1
        x, y = front(press["before"]), front(press["after"])
        if dialog and press["before"] and press["before"][0] not in known:
            n["a dialog was in front"] += 1
            continue
        if x in around and not brought:  # The workspace is empty. That one was never meant
            n["only a window of the other display in view"] += 1
            continue
        if x is None:
            continue
        allowed.add(x)
        if y is not None and x != y and x in press["after"]:  # Another window came to the front in these 30 ms
            allowed.add(y)
            n["front changed at the press"] += 1
        if x in due:
            n["during the close before"] += 1
        elif x in gone or y in gone & allowed - due:
            n["closed the one in front"] += 1
            due.add(x if x in gone else y)
        else:
            n[f"{NTH[number - 1]} press closed nothing"] += 1
            idle.append((number, x))
    wrong = gone - allowed | (set() if brought else gone & around)
    n["WRONG window closed"] = len(wrong)
    return n, wrong, idle
