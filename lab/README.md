# Switch lab

Measures how switching workspaces really looks: the real app, real windows and a real window server, on GitHub's hosted Macs. It exists so that faults are found and compared between commits without anyone's own Mac.

**Never run the lab on a Mac in use.** It replaces the installed window manager, writes the privacy databases and takes over the desktop. The scripts refuse to run outside a GitHub-hosted runner. Only `test_analyse.py`, `test_gate.py` and compiling are safe elsewhere.

## Start it

- **By push:** write the commits or tags to compare into `run.json`, and push to a branch whose name starts with `claude/switch-lab`. `kinds` is optional and limits the run to some kinds of app; `blocks` goes through the builds several times in turn. A push that only changes `lab/local` or this file starts nothing.
- **By hand:** Actions → Switch lab → Run workflow, once the workflow is on `main`. Commits that are only in a pull request work if their branch is in this repository.

Four builds with 20 arrivals took 2 h 20 min on macOS 26 and 27. One run at a time, at most 2 Mac jobs, so that pull request checks and releases always find a free machine. The table is in the job summary of `report`. The artifact `switch-lab-summary` has the same numbers as JSON; `measured-*` has every switch, every recorded change (`*.raw.json`) and a picture of the screen per scene.

## What happens

For each kind of app (`kinds.py`) and each build, one after the other on the same machine:

| Workspace | Windows |
|---|---|
| 1 | a fast app |
| 2 | the app under test on the left and a fast app on the right |
| 3 | another fast app |
| 4 | empty |

Every app has AXEnhancedUserInterface switched on, as on the Mac the faults were seen on, except in `noflag`.

The driver goes 1 → 2 → 1 with the bundled command line, then again with real key events, then 1-2-3 and 1-2-1 in quick succession. The first visit of each workspace after the start is measured, too. It waits until everything is still before the next switch. The build that goes first changes from kind to kind.

| Kind | Behaviour |
|---|---|
| `d0` … `d150` | answers each Accessibility request after that many ms |
| `noflag` | AXEnhancedUserInterface is off, in all apps |
| `assist` | a second program switches it on, and again 5 to 80 ms after each activation |
| `minwidth` | does not become narrower than 620 points, more than its place |
| `slowdraw` | takes 80 ms to draw at a new size |
| `twospaces` | has a window on workspace 1, too, and that one has the focus there |
| `free` | a floating window over the tiled one |
| `chat` | flag as in `assist`, 3 ms per request, 17 ms more for a size, smallest width 620: the times seen in real chat apps |
| `crowd` | `chat`, with two slower apps parked on workspaces 3 and 4 |
| `chromium` | the real Chromium browser of the runner image, one page in one colour |
| `outside` | `chat`, brought to the front by another program; the workspace has to follow |
| `quit` | an app that is asked to quit while its window arrives |
| `burst` | a different app on each of 1, 2, 3, 4 and 9, and the keys 4, 3, 2, 1, 9 with 40 ms in between; the last one must win |

## The numbers

Times count from the key press or the start of the command, so they include about 10 to 30 ms for starting the command.

- **desktop seen:** from pictures of the screen, about 60 a second. 12 points are watched. A point counts only if one of the lab's windows is there both before the first key and after everything is still, so the gap between two windows is not a fault. A burst counts as one piece.
- **no window:** the same from the window list, at all or at some of these points. The list does not know what is drawn.
- **first seen, until all seen:** when the first point, and then the last one, had its final colour.
- **slides:** the window was seen in more than one position on its way in. Over 3 steps it is a visible slide rather than a correction.
- **went back and forth:** a window came out of the corner twice, or an old one came back: the workspace changed more than once.
- **over 0.3 s:** switches that took longer than that until all windows were in place.
- **size changed in view:** the window came out with one size and got another.
- **spread:** between the first and the last window in place. **All in place:** the last one.
- **front before in place:** the new app was in front while its window was still on its way.
- **keys to old window:** until the new window became the key window; the app itself reports that (`chromium` does not).
- **told where to go more than once:** position requests per arriving window, counted by the app.
- **not measured:** the recorder looked more than one picture (17 ms) late, so something could have been missed. How such a switch ended still counts.
- **wrong at the end:** another workspace than the last one asked for, the keyboard at another window or nowhere, another window of the app on top, a window in the corner, more than 2 points off, left over from another workspace, in the wrong order, or the wrong app in front.

## Judging a build

Put `candidate`, `reference` and `bad` (builds known to be bad) into `run.json`, all three among `builds`. The report then has a table of checks per kind of app (`gate.py`). Fixed times apply only to apps that need at most 10 ms per call; every kind must not be worse than the reference (median over 10 % and 8.3 ms above it). A passed check is called proven only where a bad build failed it in the same run. For enough switches use `"arrivals": 64` and `"blocks": 2`.

## Limits

One virtual display, 1024 × 768 at 1x and 60 Hz, on 3 shared virtual cores. Two displays, Retina, a real GPU and busy apps are not covered. Compare builds with each other; do not read the times as those of a real Mac. The test apps are AppKit windows with one colour. They repeat the behaviour that was observed in difficult apps, not the apps.

## Another window manager

`managers.py` holds everything the driver knows about one: install, start, stop, place, focus, switch. Write a class with the same methods, add it to `MANAGERS` and pass `--manager`. Ask a maintainer before running another product here.

## A Mac in use

[local/](local/README.md) has a separate gate that a maintainer runs on their own Mac. It uses the test apps from here, but none of the setup.

## Files

`LabApp.swift` test app · `LabTool.swift` recorder, keys, second program, calibration · `make_apps.py` one copy per kind · `setup-mac.sh` permissions on the hosted Mac · `drive.py` scenes · `analyse.py` numbers · `report.py` table · `gate.py` checks · `plan.py` job matrix

## What a hosted Mac tries besides switching

- `features.py`: mouse buttons, direction keys over two and three displays, `close` after a change of tab, a scrolling row beside another display, windows of others around a `close` (`bystander`, `clicks`, `chrome`), `close` with the real browser (`browser`) and with file dialogs (`dialogs`). `Hands.swift` posts the input, `TabApp.swift` is the app.
- `starts.py`: first start, crash, update from a released version, the app replaced, and quit during a `close`; `electron.js` is a real Electron window beside them.
- `hosted.py`: the gate of `local/` on a hosted Mac.

`run.json` chooses all of them, `plan.py` says what each key means. A push to `claude/switch-lab` that changes anything here except this file, `local/` and `probe/` starts a run. A push also starts the CI of the pull request, which needs a Mac; end that run if others wait.

## Still to do (26 December 2026)

Stopped before they ran. Put one line into `run.json` and push:

1. The whole gate and all features on the release commit 3.0.0. The gate has not run through on any build after c3e444d (x24), and on macOS 27 not on that one either.
   `{"builds": "c58a714a", "arrivals": 20, "candidate": "c58a714a", "gate": true, "gate_runners": ["xcode-27", "macos-26", "macos-15"], "gate_args": "--parts switch burst keys move daily life kill tab --tries 20", "measure": false, "features": true, "features_args": "--parts mouse close tab edge directions bystander clicks --tries 12", "starts": ""}`
2. The repaired `close` (draft PR #140) against 3.0.0 and 2.1.3: Dock, double press, dialogs, Command-W and Tab. To compare: on 721a7519, of 400 presses each, 252 closed nothing after a click in the Dock (macOS 26 and 27), 88 and 103 after a double press; a window below the file dialog of a slow app was told to close in 5 and 8 of 99 tries.
   `{"builds": "v2.1.3 5e3c8f35 8f6946b2", "arrivals": 20, "candidate": "8f6946b2", "reference": "v2.1.3 5e3c8f35", "bad": "", "gate": true, "gate_runners": ["xcode-27", "macos-26"], "gate_args": "--parts tab --styles slide --tries 50", "measure": false, "features": true, "features_runners": ["xcode-27", "macos-26"], "features_args": "--parts browser dialogs --kinds Dock twice --tries 50", "starts": ""}`
3. 200 tries of `close` per kind on the state that has the repair. Command-Tab, the browser's own dialogs, a note and a window kept on top, and all of macOS 15 have never run with the new `close`, except 12 tries each with the old one.
   `{"builds": "<commit>", "arrivals": 20, "candidate": "<commit>", "gate": false, "measure": false, "features": true, "features_runners": ["xcode-27", "macos-26", "macos-15"], "features_args": "--parts dialogs browser --tries 200", "starts": ""}`
4. Command-H and a normal quit: who is in front then. `probe/front.py` has it; any change in `probe/` starts it.
