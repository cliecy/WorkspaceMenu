"""The kinds of app under test. Each becomes its own app copy with its own bundle id."""

# Colours are far apart, so one pixel tells whose window is there.
HOME, MATE, OTHER, KIND = (30, 60, 200), (20, 160, 60), (220, 200, 20), (210, 30, 30)

# Everything not named is 0: answers at once, no smallest size, one window, tiled, flag off.
#   assist: a second program switches AXEnhancedUserInterface on, at the start and again after every activation
#   flag:   it is switched on once at the start; the window manager's own off and on are the only later changes
KINDS = {
    "d0": {},
    "d10": {"delay": 10},
    "d30": {"delay": 30},
    "d60": {"delay": 60},
    "d100": {"delay": 100},
    "d150": {"delay": 150},
    "flag": {"flag": True},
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
}

# Not a kind of app but a scene: a different app on each of 5 workspaces, passed through in a hurry (4, 3, 2, 1, 9). An
# app that is slow to come to the front must not pull the workspace back once a later one was asked for.
BURST = {"1": "assist", "2": "d60", "3": "chat", "4": "d30", "9": "home"}
SCENES = [*KINDS, "burst"]

# Jobs of about the same length. Every build runs in the same job, so all builds share one machine.
GROUPS = [["d0", "d60", "flag"], ["d10", "d100", "assist"], ["d30", "d150"], ["slowdraw", "twospaces", "free"],
          ["minwidth", "chat", "crowd", "burst"]]

HELPERS = {"home": HOME, "mate": MATE, "other": OTHER}
