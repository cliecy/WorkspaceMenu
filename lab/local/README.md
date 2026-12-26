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
| start | opens 6 test apps on up to 4 empty workspaces, two per display if there are, then looks at every workspace once | 20 s |
| `switch` | 64 switches to the test apps with the real shortcuts, 42 to the owner's workspaces by command; with two displays 12 more from one to the other between workspaces that are visible already. Every picture on the way has to be explained by the old and the new windows, moved by one distance. Then, per display, a free test window completely behind a tile (it must never be seen) and in front of it (the pictures must have it), 5 times each, arriving and leaving; the window order is read before every try. Needs `gate.sh build` | 90 s and 30 s per display |
| `burst` | 50 quick bursts with the real shortcuts, Option let go between the keys, and 30 with Option held down, in rows of their own; each judged 2.5 s after its last key. Then Option twice, 1 s, Option twice again, 3 times: an assistant's window that this opens and closes may change nothing | 250 s |
| `keys` | F20, which types nothing, every 15 ms during 20 switches: which test window gets it; 5 times on an empty workspace | 30 s |
| `move` | test windows moved with and without following, a free one, one closed, one that opens while a program asks `list-windows` every 70 ms; the chat app coming forward 0.3 s after a key and later; a click | 90 s |
| `load` | `switch` again while 8 cores are busy | 90 s |
| `energy` | processor time and memory of WorkspaceMenu and the window server, 20 s at rest and 20 s switching; the recorder looks only 4 times a second then | 45 s |
| `life` | pause and resume, **quit and start WorkspaceMenu**: every window where it was | 60 s |
| `strip` | five test apps on one test workspace with the scrolling layout, moved with the owner's own keys: walk, wider, narrower, move, stack and take out, open, close in the middle, away and back, away in the middle of a scroll, the app of a hidden column forward. After each step: the column with the focus is fully in view, no overlap, the same gaps, nothing hanging over an edge with another display or showing less than 40 pt, no wallpaper where a window should be. "Not measured" where a build has no such layout | 2 to 3 min |
| `daily` | the test apps hidden, minimised, closed and brought back with Command, H, M, W and Tab; one of them hidden once more through its menu, with two clicks; native fullscreen; a sheet and a file picker; an app that quits by itself; windows that open late or flash; one app on two workspaces; Cmd-M and Cmd-W on a window whose app has another one on a hidden workspace (6 tries, Command let go 30 or 200 ms after the key). 5 tries each. What a fault leaves on the other display is put back before the next try, with a note. With `automatically-unhide-macos-hidden-apps` on, a hidden app has to come back at once instead. Once per display; `daily1` or `daily2` takes one display only. Needs `gate.sh build` | 6 min each |

With two displays the test apps stand on both. Where every workspace of a display that has a shortcut is in use, the gate takes ones without a rule there (from 11 on, never one that is used or shown). They have no shortcut, so it switches to them with the command; their rows say "by command", and their times include the start of that program. `burst` then has 24 more over both displays, with 150 ms between the steps, because a command needs a moment to start; `daily` runs once per display; `strip` and the empty workspace of `keys` stay on the display with shortcuts, and the text below the table says so.

With two displays every row says which one it is about, each is judged by its own refresh rate, and the rows starting with D say what a switch did to the other display. A burst over both is right when the last workspace asked for is in front, and the other display shows the last one asked for there.

## What it does not do

- It does not start when the screen is locked, somebody touched the Mac in the last 30 s (`GATE_IDLE`), WorkspaceMenu is paused, or fewer than 2 workspaces with a shortcut are empty.
- `GATE_NOT="<display name>,…"` keeps it off those displays: no test window and no switch there, and their windows are not looked at. The scrolling part still presses the focus key at the last column, which may go on to such a display. `daily1`, `daily2` and `daily3` do `daily` on that display only.
- It stops at a key, click or scroll that no program made, when the screen locks, and when WorkspaceMenu ends or needs more than 4 s for an answer. Moving the pointer alone does not stop it, because WorkspaceMenu moves the pointer itself.
- Every wait lasts until no blur of the soft style is up. If one stays, or the test windows don't come up right at the first visit, it stops and says what it saw: the windows shown, the one on top, the app in front and the cover. `raw.json` is there after such a stop too.
- It checks that WorkspaceMenu runs before every shortcut, and that it answers before every burst.
- Command with H, M, W or Tab is pressed only by `daily`, and only while a test app is in front. Cmd-Tab should choose the test app used before; if macOS chooses another one, that try is left out and mentioned. `move` brings a test app forward through the system, as a click in the Dock does.
- It never closes, moves or resizes a window that isn't its own. Its apps open on a workspace that is in front and empty.
- It reads no window titles, only the names WorkspaceMenu gives its own overlays. Colours come from a stream with only the test apps, WorkspaceMenu and the wallpaper in it; 12 single points per display are read and the picture is dropped. An app that opens during a run counts only from the first picture that was made with it; until then its colours are "not measured". While that runs, macOS shows its recording dot. Without the permission this check is "not measured", and no question comes up.
- Option is never left down: it is let go at every end and stop, and by itself after 3 s.
- `strip` changes a stored setting, the layout of one empty workspace. It only takes one that keeps Free tiling, because choosing that again gives back exactly the old entry; it does so at every end and stop, and compares the entry afterwards. If anything differs, a row fails and the text says what. Its keys are only sent while a test app is in front.
- At the end, also after a stop, it ends the apps it started by their process ids and brings back the workspaces and the window from before. If WorkspaceMenu is paused or closed at that moment because of `life`, it is resumed or started first. After a person's touch it only switches back if a test workspace is still in front. The apps also end by themselves when the gate is gone.

## Reading the table

- Numbers are the checks of the switching plan. Two numbers are the median and the value 95 of 100 stay under.
- What passed stands in one line per group; `table-full.md` has every row.
- "a to b" is a range. Under load the recorder is sometimes held up, and what it sees next happened somewhere in that pause. A check fails only if even the lower end is over the limit, and is "not measured" if the limit lies inside the range. A switch is left out only if one pause hides all of it. 
- "too few" or "(few)" passed, but with fewer switches than the check asks for. "not measured" is never a pass.
- Expected places are what each workspace showed on its first visit, so a window that is already wrong then is only mentioned below the table.
- **Bare desktop** is decided by the colours: two points side by side show exactly the wallpaper's own colours, which are read once per display at the start. Other people's windows are not in the pictures, so over them the pictures only show the wallpaper or a slide, and the list of windows decides: it has to have no window at that point as well. If the wallpaper cannot be brought into the pictures, or is black, the check is "not measured" for the test apps; nothing stands in for it. What only the list suggests stands in the line "possible by the window list", which never fails.
- **Covers**: a window of WorkspaceMenu over the display for longer than 4.5 s is not the cover of a switch but was left there; it fails with its name and layer. "WorkspaceMenu Motion" is always in the list, also with nothing drawn, so only the colours say when it is used, and not to the millisecond.
- With a slide, check 4 is timed by the window list, so by what lies beneath the slide. A blur hides nothing: beneath it every check counts what happens when it happens, and whether it was late or drew nothing is only judged for the test apps, late only if the recorder's look before says so too. With any other cover over the display, checks 1, 2 and 4 are judged as somebody in front of it sees them: what happens under the cover counts when it goes. Check 3 is then the time under the cover.
- The test apps are plain AppKit apps. A pass on them says nothing certain about Slack, Chrome, QQ or WeChat; the rows about the owner's windows do.

`test_judge.py` tests the judging, and the whole flow on a simulated Mac, without a window or a key.
