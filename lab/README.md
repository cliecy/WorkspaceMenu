# Switch lab

Measures how switching workspaces really looks: the real app, real windows and a real window server, on GitHub's hosted Macs. It exists so that faults are found and compared between commits without anyone's own Mac.

**Never run the lab on a Mac in use.** It replaces the installed window manager, writes the privacy databases and takes over the desktop. The scripts refuse to run outside a GitHub-hosted runner. Only `test_analyse.py` and compiling are safe elsewhere.

## Start it

- **By push:** write the commits or tags to compare into `run.json`, and push to a branch whose name starts with `claude/switch-lab`. `kinds` is optional and limits the run to some kinds of app.
- **By hand:** Actions → Switch lab → Run workflow, once the workflow is on `main`. Commits that are only in a pull request work if their branch is in this repository.

One run at a time, at most 4 macOS jobs. The table is in the job summary of `report`. The artifact `switch-lab-summary` has the same numbers as JSON; `measured-*` has every switch, every recorded change (`*.raw.json`) and a picture of the screen per scene.

## What happens

For each kind of app (`kinds.py`) and each build, one after the other on the same machine:

| Workspace | Windows |
|---|---|
| 1 | a fast app |
| 2 | the app under test on the left and a fast app on the right |
| 3 | another fast app |
| 4 | empty |

The scene `burst` is different: one app on each of the workspaces 1, 2, 3, 4 and 9, and the keys 4, 3, 2, 1, 9 with 40 ms in between. The last one must win; every change of the front app is recorded.

The driver goes 1 → 2 → 1 with the bundled command line, then again with real key events, then 1-2-3 and 1-2-1 in quick succession. It waits until everything is still before the next switch. The build that goes first changes from kind to kind.

| Kind | Behaviour |
|---|---|
| `d0` … `d150` | answers each Accessibility request after that many ms |
| `flag` | AXEnhancedUserInterface was switched on once |
| `assist` | a second program switches it on, and again 5 to 80 ms after each activation |
| `minwidth` | does not become narrower than 620 points, more than its place |
| `slowdraw` | takes 80 ms to draw at a new size |
| `twospaces` | has a window on workspace 1, too, and that one has the focus there |
| `free` | a floating window over the tiled one |
| `chat` | flag as in `assist`, 3 ms per request, 17 ms more for a size, smallest width 620: the times seen in real chat apps |
| `crowd` | `chat`, with two slower apps parked on workspaces 3 and 4 |

## The numbers

Times count from the key press or the start of the command, so they include about 10 to 30 ms for starting the command.

- **bare:** no window covers the middle of the left or of the right half of the area. **Part bare:** one of them is open.
- **on pictures:** the same as part bare, but judged by the colours in pictures of the screen, about 60 a second.
- **slides:** the window was seen in more than one position on its way in. Over 3 steps it is a visible slide rather than a correction.
- **went back and forth:** a window came out of the corner twice, or an old one came back: the workspace changed more than once.
- **over 0.3 s:** switches that took longer than that until all windows were in place.
- **size changed in view:** the window came out with one size and got another.
- **spread:** between the first and the last window in place. **All in place:** the last one.
- **front before in place:** the new app was in front while its window was still on its way.
- **keys to old window:** until the new window became the key window; the app itself reports that.
- **wrong at the end:** another workspace than the last one asked for, a window in the corner, more than 2 points off, left over from another workspace, in the wrong order, or the wrong app in front.

## Limits

One virtual display, 1024 × 768 at 1x and 60 Hz, on 3 shared virtual cores. Two displays, Retina, a real GPU and busy apps are not covered. Compare builds with each other; do not read the times as those of a real Mac. The test apps are AppKit windows with one colour. They repeat the behaviour that was observed in difficult apps, not the apps.

## Another window manager

`managers.py` holds everything the driver knows about one: install, start, stop, place, focus, switch. Write a class with the same methods, add it to `MANAGERS` and pass `--manager`. Ask a maintainer before running another product here.

## Files

`LabApp.swift` test app · `LabTool.swift` recorder, keys, second program, calibration · `make_apps.py` one copy per kind · `setup-mac.sh` permissions on the hosted Mac · `drive.py` scenes · `analyse.py` numbers · `report.py` table · `plan.py` job matrix
