# Defi in WorkspaceMenu

Parts of [Defi](https://github.com/qeude/Defi) by Quentin Eude, under its [MIT license](LICENSE), taken from commit `d908b15bce01ded67b1e0f2e1e394a6055aef4de` (2026-12-24, 27 commits after v0.19.0).

The slides and the soft blur between workspaces use it (`SwitchMotion` in the engine), and so does the maths of scrolling workspaces (`Sources/Strip`).

## Files

[files.txt](files.txt) lists every file taken, with its original git blob hash. The paths are the same as in Defi.

| Part | What it is |
|---|---|
| `Sources/DefiModel`, `Sources/DefiCore` | The column strip's maths and the types it uses. Complete |
| `Sources/DefiMacOS/Motion` | The overlay that draws a motion. Complete |
| `Sources/DefiMacOS/Capture` | Window and wallpaper pictures. Complete |
| `Sources/DefiMacOS/Borders/TabIndicatorDrawing.swift` | The tab rail that Motion can draw. We give it no tabs |
| `Tests` | All tests of DefiModel and DefiCore, and the tests of Motion and Capture |

`Sources/DefiMacOS/WorkspaceMenu/PanResampler.swift` and `Tests/WorkspaceMenu/PanResamplerTests.swift` come from a newer Defi (commit 098934aa). Our resampler ignores older reports, clears history after a pause and advances the interpolation clock at a reversal. Keep these differences until covered upstream. See `TurnTests`.

Two files are ours and hold only pieces copied from Defi, each marked with the file it comes from:

- `Sources/DefiConfig/AnimationConfig.swift`: the spring's settings, the one thing Motion reads from Defi's configuration.
- `Sources/DefiMacOS/WorkspaceMenu/Shim.swift`: the helpers that Motion and Capture call elsewhere in Defi (SkyLight loader, window list, overlay panel, ring style), and `windowProxyMotion`, which plans where each picture starts and ends.

`Sources/DefiMacOS/WorkspaceMenu/Motion*.swift`, `SoftBlur.swift` and `RowPicture.swift` beside them and `Tests/WorkspaceMenu` are written by us. `MotionHost` is the only door to the slides and `SoftBlur` to the blur: the engine sees nothing else of Defi.

The Defi targets are built with Defi's own settings (Swift 6 mode, macOS 15.4), without the strict memory safety and isolation flags of the engine.

## Patches

Every change to a listed file is in [patches](patches), applied in order.

1. `01-no-screencapturekit.patch`: `slowCaptures` never takes a picture through ScreenCaptureKit, which lights the recording indicator and can ask for permission. The windows it is asked for count as failed, so a backlog ends as before.
2. `02-names.patch`: the overlay window's title and the log subsystem, notification and capture queue names are ours. The queue of `DefiModel` keeps its name `com.qeude.defi.navigation`; that name shows only in crash reports.
3. `03-tests-without-the-rest.patch`: removes the tests below, and builds the border style in two tests directly because Defi's border settings stayed behind.
4. `04-protected-windows.patch`: a window that its app protects from capture counts as failed, instead of showing what lies behind it.
5. `05-check-the-queue-on-macos-15.patch`: `NavigationActor` checks its queue with Dispatch, because macOS 15 can end SwiftPM's test runner in `preconditionIsolated`.
6. `06-moving-on-one-display.patch`: says whether pictures travel on one display, so that two displays end their motions independently.
7. `07-only-the-desktop-is-wallpaper.patch`: the wallpaper picture holds the desktop only, and not every window below layer 0. The main window of some apps is on layer -1.
8. `08-pictures-leave-no-surfaces.patch`: a picture is copied without Core Image, which kept a surface for every one, and a capture pass scales pictures down before its end once they take twice the cap.
9. `09-warm-again-after-a-pause.patch`: the loop that renews pictures goes on while nobody uses the Mac, and does nothing then. Defi ends it and wakes it from its event tap, which we did not take.
10. `10-the-theme-change-at-once.patch`: a change between light and dark renews the pictures at once, also while another app is active.
11. `11-pictures-in-the-order-of-the-windows.patch`: the pictures lie in the order of the window list, and follow it during a motion. Defi put floating windows and the selected column on top, so a slide showed windows that nobody saw before or after it.
12. `12-a-row-in-the-hand.patch`: for a row that the fingers move. Its place is worked out for the moment of the refresh, a frame that comes late can't move what has been let go, the wallpaper stays when the hand lets go, any window of the row says where it is drawn, and only the row gets the speed of the hand. While the hand has the row the display keeps its full rate: an animation that moves nothing runs on the overlay, because single commits let a ProMotion display fall to 60 Hz.
13. `13-only-the-windows-of-the-row.patch`: for the soft style. `WindowCaptureCache.only` names the windows that may have a picture that lasts; those of the others are dropped, and `forget` ends the list when the host is switched off.
14. `14-reverse.patch`: a display callback can move only the pan that started it. A slide retargeted from its presented frame carries forward velocity only towards the new destination.

`TickThread.swift` in our WorkspaceMenu folder supplies a display link on a separate run loop for patch 12 and the engine. Soft uses a timer capped at the display maximum (30–120 Hz), rejects delayed shows from older presses and retires the driver on removal.

## Tests left out

- From `RibbonProxyTests`: seven tests of Defi's per-display layout planning (`windowProxyDisplayMoves`, `windowProxyDeferredMoves`, `windowProxyTuckedTabs`, `windowProxyRibbonHistory`, `windowProxyMovedFloats`, `windowProxyDockingLean`) and of `outgrowsBubble`. We did not take those functions.
- From `OverviewPreviewTests`: nine tests of the Overview. The capture queue, picture budget and memory pressure tests of that file stay.
- Every other `DefiMacOSTests` file, and the tests of DefiConfig, DefiRuntime, DefiIPC, DefiCLI and DefiDaemon: they test parts we did not take.

## Checks and updates

`python3 scripts/check_defi.py` undoes the patches on a copy and compares every file with its original hash. `make test` runs it. With `--upstream <clone of Defi>` it also compares the hashes themselves, and every copied piece, with that clone.

To take a newer Defi: check out the listed files from the new commit, apply the patches, write the new hashes (`git ls-tree -r <commit>` prints them) and commit into `files.txt`, and run the check with `--upstream`.
