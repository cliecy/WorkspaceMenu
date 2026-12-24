# The switching checks on a Mac in use

```sh
lab/local/gate.sh build              # once per checkout, and after a change here
lab/local/gate.sh <label>            # everything that is written so far
lab/local/gate.sh <label> switch     # one or more parts
lab/local/gate.sh table <label>      # judge the last recording of a label again
```

It uses the WorkspaceMenu that is running; it never installs or starts one. **It takes over the display and presses keys**, so run it only when nobody uses the Mac. The table is printed and stored with the raw data in `results/<label>/<time>/` (not in git; it holds app names and window places, no titles). The column beside it is the last run of another label. The exit code is 2 when the run was stopped early.

| Part | What | Time (estimate) |
|---|---|---|
| start | opens 6 test apps on 3 or 4 empty workspaces, then looks at every workspace once | 25 s |
| `switch` | 64 switches among the test apps with the real shortcuts, 42 among the owner's workspaces by command | 80 s |
| `burst` | 50 quick bursts with the real shortcuts, each judged 2.5 s after its last key | 150 s |
| `keys` `move` `load` `energy` `life` | not written yet: the table says "not measured" | |

## What it does not do

- It does not start when the screen is locked, more than one display is connected, somebody touched the Mac in the last 30 s (`GATE_IDLE`), WorkspaceMenu is paused, or fewer than 3 workspaces with a shortcut are empty.
- It stops at a key, click or scroll that no program made, when the screen locks, and when WorkspaceMenu ends or needs more than 4 s for an answer. Moving the pointer alone does not stop it, because WorkspaceMenu moves the pointer itself.
- It checks that WorkspaceMenu runs before every shortcut, and that it answers before every burst.
- It never closes, moves or resizes a window that isn't its own. Its apps open on a workspace that is in front and empty.
- It reads no window titles. Colours come from a stream with only the test apps and WorkspaceMenu in it; 12 single points are read and the picture is dropped. While that runs, macOS shows its recording dot. Without the permission this check is "not measured", and no question comes up.
- At the end, also after a stop, it ends the apps it started by their process ids and brings back the workspace and window from before. After a person's touch it only switches back if a test workspace is still in front. The apps also end by themselves when the gate is gone.

## Reading the table

- Numbers are the checks of the switching plan. Two numbers are the median and the value 95 of 100 stay under.
- "too few" passed, but with fewer switches than the check asks for. "not measured" is never a pass.
- Expected places are what each workspace showed on its first visit, so a window that is already wrong then is only mentioned below the table.
- With a cover over the display, checks 1, 2 and 4 are judged as somebody in front of it sees them: what happens under the cover counts when it goes. Check 3 is then the time under the cover.
- The test apps are plain AppKit apps. A pass on them says nothing certain about Slack, Chrome, QQ or WeChat; the rows about the owner's windows do.

`test_judge.py` tests the judging, and the whole flow on a simulated Mac, without a window or a key.
