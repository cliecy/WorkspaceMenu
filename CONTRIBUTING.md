# Contributing to WorkspaceMenu

[English README](README.md) · [简体中文说明](README.zh-CN.md) · [Getting Started](docs/getting-started.md)

## Build 2.1.2 locally

Use macOS 14 or later, Xcode with the macOS SDK, [Swift 6.4.2](.swift-version), and Python 3.11 or later as `python3`. Swift Package Manager downloads the versions pinned in [Package.resolved](Package.resolved) on the first build. No separate AeroSpace installation is required.

Run commands from the repository root. If your default `swift` points to another toolchain, set `SWIFT_EXECUTABLE` to the absolute path of the Swift 6.4.2 executable. The build also uses Xcode tools through `xcrun`.

| Command | Result |
| --- | --- |
| `make test` | Run Swift tests with a mock CLI, the embedded engine's own test suite, isolated handoff checks, and Python tests. Lint Karabiner rules when `karabiner_cli` is available. |
| `make build` | Compile the integrated app and its matching CLI for your Mac in `build/WorkspaceMenu.app`. |
| `make run` | Build and launch a local copy. Quit an installed copy first. |
| `make package` | Build for Apple silicon and Intel, verify both executables, and produce a universal ZIP and SHA-256 checksum under `build/`. |

The build runs [bundle checks](scripts/check-app.sh) for signatures, the CLI, configuration parsing, and license files. CI uses ad hoc signing. The maintainer signs the verified tag artifact locally with a pinned release certificate using `scripts/sign-package.sh release` before publication. Keep the private key in the maintainer’s login keychain. Never upload it to CI or commit it. They do not notarize, install, or publish the ZIP. Run `make build` as well as `make test` for changes to the embedded engine. The menu tests compile without the full engine. The engine tests live in `Vendor/AeroSpace/Sources/AppBundleTests` and run with `swift test`, without Accessibility access or a running window manager.

## Check a change

- **Config parser.** After building, run `build/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu --check-config examples/aerospace.toml`. This parses the file without starting the window manager or running hooks. A successful parse does not verify commands, file paths, or installed apps.
- **Signing.** Builds are signed ad-hoc unless `scripts/local-signing.sh` has created the "WorkspaceMenu Local Signing" identity in your login keychain. With it, macOS can usually keep the Accessibility permission across rebuilds. Set `WORKSPACEMENU_SIGN_IDENTITY` to use another identity, or `-` for ad-hoc.
- **Built-in tiling.** Review any existing AeroSpace configuration before launching the app. Its startup commands can run scripts. Quit standalone AeroSpace, ensure **Built-in tiling** is selected under **Settings → General**, and allow Accessibility for WorkspaceMenu. Try moving a window, switching workspaces, pausing and resuming, then quitting normally. Managed windows should return to view.
- **Separate AeroSpace app.** If testing with a separate AeroSpace installation, start it first. WorkspaceMenu should attach automatically without starting its own engine. Quitting WorkspaceMenu should leave AeroSpace running. If AeroSpace starts during built-in tiling, WorkspaceMenu should exit.
- **First launch.** In a fresh profile without a config, verify **Keep layout in all workspaces** is on and the setup card says windows tile once access is granted. Grant access from setup, then switch to an empty workspace and back. Check an upgrade and a profile with a config separately.
- **Keep layout.** Run the [Keep layout checks](#keep-layout-checks) below.
- **Native fullscreen.** Check the panel and Workspaces with zero, one and multiple fullscreen windows, including Split View. Verify desktop-only cycling, individual Exit actions (the panel has no Go; Workspaces keeps it), and collection with Keep layout on and off across displays. Check failures and retries. The report should show `Fullscreen windows: N` without titles or IDs. Test real Space transitions separately from the mock engine.
- **Config editing.** Work on a copy of your config: start the app with `XDG_CONFIG_HOME` pointing at a temporary folder and no `~/.aerospace.toml`. Change a display pin, a gap, or an app rule (edits auto-save without a Save button), and compare the file with its `.bak-` copy. Only the edited lines should differ. Unplug a display or edit the copy to name a missing one; it should still be listed as not connected.
- **UI changes.** Check the menu bar strip, panel, and main window (including the Inspector and Settings pages) in English and Simplified Chinese (switch with **Settings → General → Language · 语言**). On a narrow menu bar, verify that the strip still draws the selected number of icons and that an occlusion hint never changes the layout. Open setup twice from both General and Quick guide. Try a sidebar search, and a switch to a workspace on another display if one is available.
- **Setup and shortcuts.** Check that only one permission button appears on the Workspaces page. Choose **Set up later**, then reopen setup from the Quick guide. Verify the outgoing and return keys with default and custom bindings. Without a binding the trial button should still work. Compare the Keep layout wording in setup, the panel, Inspector and Settings.
- **Long window lists.** On a small display, scroll to the last of at least nine windows, then drag that window onto a workspace chip without losing sight of the drop targets.
- **Window pictures.** Before the first use, launching the app and opening the panel must not bring up a permission prompt. Click **Show window pictures…**, then **Show pictures and ask macOS**: one Screen Recording prompt. Once allowed, open the panel on a workspace with a wide, a tall and a covered window: each card takes its window's shape, the pictures appear without moving the cards, and the visible workspace and focus stay put. Pictures don't change while the panel stays open and are new the next time. Turn Screen Recording off in System Settings: the cards show large icons.
- **Panel overview.** With two displays, select hidden workspaces on both displays by click and keyboard. Only panel details should change. Both displays should keep their visible workspaces, focus and the pointer should stay put, and automatic focus callbacks should never center the pointer during those clicks. With both lazy-center callbacks configured, immediately switch via keyboard and side buttons and verify normal pointer following. Try clicking another app while the panel is open as well. Clicking a window's card, or pressing Return, must not move focus either. On each display, left- and right-click the strip (a number, an app icon, a divider): the panel should open under that display's menu bar with the workspace visible on that display selected, or the clicked one with **Settings → Menu bar → Clicking the menu bar selects → The workspace you click**, and the workspace must not switch. Drag a workspace onto the other display, drag a window's card by its picture or icon and by its title onto another workspace, and right-click a card: try **Float this window**, **Return to layout** and **Always open <app> on workspace <n>**. With Keep layout on, a window you floated gets the **Floating** mark and the line under the layouts with **Return**; a dialog gets neither. Open the panel with its shortcut, and with a mouse button set to open it, with the pointer on each display: it should open on that display. Clicking the Settings → Menu bar preview should do nothing. With Keep layout on and off, `⌥\` should flip the direction like the panel's direction button, and previous layout should have no default key.

### Keep layout checks

Run these on your own Mac; each line says what should happen. Use *Main and stack* unless a step says otherwise.

Upgrading:

1. Upgrade from the previous release with an Auto-tile workspace: it becomes Keep layout on with Free tiling, its windows and tree are exactly as before, and `join-with` and `split` work as usual.
2. A former Manual workspace: windows don't move, Keep layout is off, and Stage Manager is unchanged.
3. A former Arrange by layout workspace: its layout is kept and Keep layout is off.
4. Go back to the previous release and upgrade again: no settings are lost and no workspace changes unexpectedly. A workspace that followed the default before the upgrade behaves exactly as before.

Keep layout on:

5. A new window appears straight in the stack, never somewhere else first.
6. Close the main window, then a window in the middle of the stack: the others fill the gap and the shape stays.
7. Widen the main window with `⌥-` / `⌥=` or by dragging its edge: the stack follows. Open and close a few windows: the main window keeps its width.
8. An app that moves its own window (for example restoring a saved position) is pulled back into its slot.
9. `⌥⇧H/J/K/L` swaps windows between slots without changing the shape.
10. Drag a window onto another: a slot preview shows while dragging, and the two swap.
11. Switch away and back: nothing moves. A window closed while the workspace was hidden leaves it already in shape when you return, with no slide.
12. With Main window following the screen, rotate a display to portrait, unplug a display or close the lid: the workspace becomes Main on top, and Main and stack again when you go back. Press **Change to stacked**: the line under the layouts says *(fixed)*, and it stays after rotating. Press **Follow the screen again**: it follows the screen. On a portrait display, a workspace upgraded with Main and stack stays side by side and says fixed.
13. Open 10 windows quickly: the layout settles without jitter and CPU use drops back.
14. Even split, Columns, Rows, Grid, Centered main, Maximize all and a custom layout that can be kept: open and close 4 windows in each; the shape is right every time.
15. `join-with`: the workspace switches to Free tiling with a message, and `⌘Z` undoes it.

Keep layout off:

16. A new window opens where its app puts it and is not moved.
17. Drag to an edge to snap, hold `⌥` to see every slot, click a layout thumbnail to arrange once, and `⌘Z` undoes it.
18. With the same layout and number of windows, arranging once puts windows where Keep layout on tiles them.
19. A window left out with `⌥T` is neither snapped nor arranged.

Switching:

20. Off → on: windows join the tree in their nearest slots without flicker. On → off: windows float in place without flicker. `⌃⌥M` switches with a message, and `⌘Z` undoes it.

All workspaces:

21. **Keep none** in the panel: every workspace stops keeping its layout and no window moves. **Keep layout in all**: the visible workspaces tile at once, and hidden ones are already tiled when you switch to them, with no slide.
22. After **Keep none**, turn one workspace on with `⌃⌥M`, then **Restore previous**: every workspace, that one included, is back as before **Keep none**; `⌘Z` undoes the restore. **Restore previous** is gone when there is nothing to restore.
23. `⌃⌥⇧M` turns Keep layout off everywhere while any workspace keeps its layout, and on everywhere otherwise. A shortcut you recorded earlier for all workspaces keeps working, and nothing is bound twice.
24. **Use this layout** on a workspace with Columns: every workspace uses Columns, also after a relaunch, and a workspace you haven't used yet starts with it.
25. Delete a custom layout that a workspace uses: the workspace uses Main window, following the screen.

Panel and the rest:

26. The panel shows one Keep layout switch, the five layouts and More on one row, in English and Chinese; More opens in place, and a workspace using Cascade shows it in More's place. With 1, 2, 3 and 5 windows the cards fill the width, and an empty workspace shows one line. Clicking anything there neither switches workspaces nor moves focus.
27. The strip is unchanged and its width doesn't change with window counts. In the panel overview, chips show a lock only when the workspace keeps its layout.
28. New install (settings deleted, no `aerospace.toml`): before access is granted, setup says windows will tile and lets you turn Keep layout off; after granting, the current desktop tiles with Main window following the screen and Stage Manager turns off with a message. A new install with an `aerospace.toml` defaults to Free tiling.
29. Stage Manager turns off while any visible workspace keeps its layout and comes back when none does.
30. **Settings → Health → Copy diagnostic report** has a Keep layout line with counts and no window titles.
31. Shortcuts bound to `window-mode cycle` or `window-mode automatic` in the config still work.
32. Quitting WorkspaceMenu brings windows back the same way as the previous release.
33. `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false` and a relaunch bring back the three behaviours; `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` and a relaunch return to Keep layout.

Hold to see shortcuts ([HoldShortcuts.swift](WorkspaceMenu/HoldShortcuts.swift), [ShortcutSheet.swift](WorkspaceMenu/UI/ShortcutSheet.swift)):

1. Hold `⌥` alone: the panel shows after half a second on the pointer's display and is gone when you let go. The app you were in keeps focus and a click goes through the panel.
2. `⌥1`, typing `é`, `⌥`-click, `⌥`-scroll and dragging a window with `⌥` never flash it. A shortcut pressed while it shows runs at once.
3. Add `⇧`, then `⌃`: the list follows. After `⌥⇧;` it lists the service keys.
4. Set the middle button to **Show shortcuts while held**: down shows everything, up hides it.
5. Lock the screen or put the Mac to sleep while it shows: it is gone afterwards.
6. With an app that takes a shortcut with `⌥` for itself (such as a dictation app on `⌥V`), press and release it, then hold it: no panel either way, none left on the screen, and holding `⌥` alone afterwards shows it as usual.

[Engine.swift](WorkspaceMenu/Engine.swift) handles launch mode and client selection. [Modes.swift](WorkspaceMenu/Modes.swift) holds Keep layout settings, layouts and actions, and [WindowModes.swift](Vendor/AeroSpace/Sources/AppBundle/workspaceMenu/WindowModes.swift) enforces them in the engine. [Menu.swift](WorkspaceMenu/Menu.swift) handles subscriptions and commands. [ConfigEditor.swift](WorkspaceMenu/ConfigEditor.swift) and [ConfigService.swift](WorkspaceMenu/UI/ConfigService.swift) handle lossless TOML editing and backups. The UI 2.0 menu bar strip, panel, main window, and settings pages live under [WorkspaceMenu/UI/](WorkspaceMenu/UI/) (see [docs/design/ui-2.md](docs/design/ui-2.md)). The [vendor notes](Vendor/AeroSpace/UPSTREAM.md) explain the separate sockets and the changes to the embedded AeroSpace sources. The [two-app handoff patch](integrations/README.md) is optional and belongs in a separate upstream checkout.

## Issues and pull requests

For a [bug report](https://github.com/cliecy/WorkspaceMenu/issues), describe the mode, a minimal sequence of actions, the expected result, and what happened. Use fictional app and workspace names if a sample is useful. You can include the sanitized text from **Settings → Health → Copy diagnostic report** after reviewing it. Please keep personal configuration files, logs, and system reports private.

Keep each pull request focused and add a line to both `Unreleased` sections of the [changelog](CHANGELOG.md) for user-visible changes. Maintainer and release rules are in [AGENTS.md](AGENTS.md). Add a regression test where practical, describe the checks you ran, and keep the two READMEs in sync. If the change touches the menu bar strip or panel, add the before/after images from `bash scripts/render-panel.sh --base origin/main` to the description; the script draws mock workspaces and never starts the app. Leave generated builds and local settings out of commits. Preserve the [project license](LICENSE), [AeroSpace license](Vendor/AeroSpace/LICENSE.txt), and [dependency notices](Vendor/AeroSpace/legal/third-party-license/).
