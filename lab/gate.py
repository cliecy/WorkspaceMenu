"""Judges a build by fixed limits and against a reference build that ran on the same machine.

A pass only counts where the check can fail: a check is `proven` for a kind of app when a build that is known to be bad
fails it there in the same run. Otherwise the table says so. Settings in run.json: `candidate`, `reference`, `bad`."""
from analyse import middle, summary
from kinds import KINDS

FRAME = 8.3  # Half a picture at 60 Hz: what two equal builds may differ by
NOT_MEASURED = ["an app reporting its focus late (only as far as `burst` goes)", "a real click or Cmd-Tab in between", "two displays",
                "wake, unplugging and other display changes", "requests after a switch has settled", "pause, minimising, native fullscreen"]


def fast(kind):
    """At most 10 ms per call. Absolute times are only fair to these."""
    k = KINDS[kind]
    return k.get("delay", 0) <= 10 and not k.get("draw")


def worse(a, b, key):
    """Whether a's median is over 10 % and half a picture above b's."""
    return a[key] is not None and b[key] is not None and a[key] > b[key] * 1.1 + FRAME


def within(key_median, median, key_95, most):
    """Absolute limits for fast apps, and for every app not worse than the reference."""
    def check(kind, s, ref):
        if s[key_median] is None:
            return None
        absolute = fast(kind) and (s[key_median] > median or s[key_95] > most)
        return f"{s[key_median]:g}, {s[key_95]:g}", not absolute and not (ref and worse(s, ref, key_median))
    return check


def none_of(key, of="n"):
    return lambda kind, s, ref: (f"{s[key]} of {s[of]}", not s[key])


GO, HURRY = ("arrive", "leave"), ("burst", "1-2-3", "1-2-1")
# name, the switches it looks at, how many it needs, the judgement: (what to show, passed) or None when nothing was measured
CHECKS = [
    ("Desktop seen where windows belong (pictures)", GO, 100, none_of("seen_bare_n", "seen_bare_of")),
    ("Slides", ("arrive",), 60, none_of("slides_n")),
    ("Size changes in view", ("arrive",), 60, none_of("resized_n")),
    ("Back and forth", GO, 100, none_of("bounced_n")),
    ("First new window seen, median and 95 % (65, 100 ms)", GO, 100, within("seen_first_median", 65, "seen_first_95", 100)),
    ("Then all of them, median and 95 % (60 ms)", GO, 100, within("seen_spread_median", 60, "seen_spread_95", 60)),
    ("Old ones gone after that, median and 95 % (100 ms)", GO, 100, within("old_after_median", 100, "old_after_95", 100)),
    ("Keys at the new window, median and 95 % (60, 100 ms)", GO, 100, within("keys_median", 60, "keys_95", 100)),
    ("Told where to go more than once", ("arrive",), 60, none_of("writes_over_1")),
    ("End picture and keyboard right", (*GO, "back", "again", "first", "quit"), 1, none_of("failed", "ended")),
    ("Last key wins", HURRY, 50, none_of("failed", "ended")),
]


def judge(runs, kind, label, reference, check):
    """(shown, 'pass' | 'fail' | 'too few' | None)"""
    name, sorts, need, rule = check
    pick = lambda l: [w for w in runs.get((kind, l), {"switches": []})["switches"] if w["sort"] in sorts]
    found = pick(label)
    if not found:
        return None, None
    other = pick(reference) if reference and reference != label else []
    result = rule(kind, summary(found), summary(other) if other else None)
    if result is None:
        return None, None
    shown, passed = result
    return shown, "fail" if not passed else "pass" if len(found) >= need else "too few"


def table(runs, labels, settings):
    candidate, reference = settings.get("candidate"), settings.get("reference")
    if candidate not in labels:
        return []
    bad = [b for b in settings.get("bad", "").split() if b in labels]
    lines = [f"### Checks for {candidate[:9]}" + (f", beside {reference[:9]}" if reference in labels else ""), "",
             "**ok** = passed, and a known bad build failed it here. (ok) = passed, but no bad build failed it here: not proven. "
             "Zero faults in 60 switches still allow a true rate of about 5 %.", "",
             "| check | " + " | ".join(k for k in KINDS if (k, candidate) in runs) + " |",
             "|---|" + "---|" * sum((k, candidate) in runs for k in KINDS)]
    for check in CHECKS:
        cells = []
        for kind in KINDS:
            if (kind, candidate) not in runs:
                continue
            shown, verdict = judge(runs, kind, candidate, reference, check)
            proven = any(judge(runs, kind, b, reference, check)[1] == "fail" for b in bad)
            cells.append({None: "–", "fail": f"**NO** {shown}", "too few": f"too few: {shown}",
                          "pass": f"**ok** {shown}" if proven else f"(ok) {shown}"}[verdict])
        lines.append(f"| {check[0]} | " + " | ".join(cells) + " |")
    return lines + ["", "Not measured here: " + "; ".join(NOT_MEASURED) + "."]
