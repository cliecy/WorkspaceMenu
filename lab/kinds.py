"""The kinds of app and the scenes under test."""

# Colours are far apart, so one pixel tells whose window is there.
HOME, MATE, OTHER, KIND = (30, 60, 200), (20, 160, 60), (220, 200, 20), (210, 30, 30)
HELPERS = {"home": HOME, "mate": MATE, "other": OTHER}

# Everything not named is 0: answers at once, no smallest size, one window, tiled. On the owner's Mac
# AXEnhancedUserInterface is on in every app, so it is switched on once in every kind and helper except in `noflag`.
#   assist: a second program switches it on again 5 to 80 ms after every activation
#   app:    uses the app copy of another kind
#   scene:  drive.py does something else than going there and back
KINDS = {
    "d0": {},
    "d10": {"delay": 10},
    "d30": {"delay": 30},
    "d60": {"delay": 60},
    "d100": {"delay": 100},
    "d150": {"delay": 150},
    "noflag": {"flag": False},
    "assist": {"assist": True},
    "minwidth": {"min_width": 620},
    "slowdraw": {"draw": 80},
    "twospaces": {"windows": 2},
    "free": {"free": True},
    # Closest to what the owner's chat apps showed: the flag comes back, a size takes about 20 ms, and it refuses to
    # become as narrow as asked.
    "chat": {"assist": True, "delay": 3, "size_delay": 17, "min_width": 620},
    # The same app, while slower apps are parked on the other workspaces, as on a Mac in use. A build that asks each
    # parked window before it moves the focus brings the new app to the front later here.
    "crowd": {"app": "chat", "assist": True, "delay": 3, "size_delay": 17, "min_width": 620, "parked": {"3": ["d30"], "4": ["d10"]}},
    # The runner image has a Chromium browser. A real one, with one page in one colour; it does not say who has the keys.
    "chromium": {"chromium": True, "assist": True, "silent": True, "min_width": 500},
    # Another program brings the app to the front, as a click in the Dock does; the workspace has to follow.
    "outside": {"app": "chat", "assist": True, "delay": 3, "size_delay": 17, "min_width": 620, "scene": "outside"},
    # The app under test quits while its window arrives; the other window takes the whole place.
    "quit": {"app": "d30", "delay": 30, "scene": "quit"},
    # A different app on each of 5 workspaces, passed through in a hurry (4, 3, 2, 1, 9). An app that is slow to come to
    # the front must not pull the workspace back once a later one was asked for.
    "burst": {"scene": "burst"},
}
BURST = {"1": "assist", "2": "d60", "3": "chat", "4": "d30", "9": "home"}

# Jobs of about the same length. Every build runs in the same job, so all builds share one machine.
GROUPS = [["d0", "d60", "noflag", "assist"], ["d10", "d100", "minwidth", "quit"], ["d30", "d150", "slowdraw", "outside"],
          ["twospaces", "free", "chat", "crowd", "chromium", "burst"]]


def own_app(name):
    """Whether this kind needs an app copy of its own."""
    return not {"app", "scene", "chromium"} & set(KINDS[name])
