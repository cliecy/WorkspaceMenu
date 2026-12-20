# Contributing to WorkspaceMenu

[English README](README.md) · [简体中文说明](README.zh-CN.md) · [Getting Started](docs/getting-started.md)

## Build 1.3.0 locally

Use macOS 14 or later, Xcode with the macOS SDK, [Swift 6.4.2](.swift-version), and Python 3.11 or later as `python3`. Swift Package Manager downloads the versions pinned in [Package.resolved](Package.resolved) on the first build. No separate AeroSpace installation is required.

Run commands from the repository root. If your default `swift` points to another toolchain, set `SWIFT_EXECUTABLE` to the absolute path of the Swift 6.4.2 executable. The build also uses Xcode tools through `xcrun`.

| Command | Result |
| --- | --- |
| `make test` | Run Swift tests with a mock CLI, the embedded engine's own test suite, isolated handoff checks, and Python tests. Lint Karabiner rules when `karabiner_cli` is available. |
| `make build` | Compile the integrated app and its matching CLI for your Mac in `build/WorkspaceMenu.app`. |
| `make run` | Build and launch a local copy. Quit an installed copy first. |
| `make package` | Build for Apple silicon and Intel, verify both executables, and produce a universal ZIP and SHA-256 checksum under `build/`. |

The build runs [bundle checks](scripts/check-app.sh) for signatures, the CLI, configuration parsing, and license files. The release scripts use ad hoc signing. They do not notarize, install, or publish the ZIP. Run `make build` as well as `make test` for changes to the embedded engine. The menu tests compile without the full engine. The engine tests live in `Vendor/AeroSpace/Sources/AppBundleTests` and run with `swift test`, without Accessibility access or a running window manager.

## Check a change

- **Config parser.** After building, run `build/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu --check-config examples/aerospace.toml`. This parses the file without starting the window manager or running hooks. A successful parse does not verify commands, file paths, or installed apps.
- **Signing.** Builds are signed ad-hoc unless `scripts/local-signing.sh` has created the "WorkspaceMenu Local Signing" identity in your login keychain. With it, macOS keeps the Accessibility permission across rebuilds. Set `WORKSPACEMENU_SIGN_IDENTITY` to use another identity, or `-` for ad-hoc.
- **Built-in tiling.** Review any existing AeroSpace configuration before launching the app. Its startup commands can run scripts. Quit standalone AeroSpace, ensure **Built-in tiling** is selected under **Settings → General**, and allow Accessibility for WorkspaceMenu. Try moving a window, switching workspaces, pausing and resuming, then quitting normally. Managed windows should return to view.
- **Separate AeroSpace app.** If testing with a separate AeroSpace installation, start it first. WorkspaceMenu should attach automatically without starting its own engine. Quitting WorkspaceMenu should leave AeroSpace running. If AeroSpace starts during built-in tiling, WorkspaceMenu should exit.
- **First launch.** In a fresh profile without a config, verify Manual is selected before the Accessibility request. Grant access from setup, then switch to an empty workspace and back. Check an upgrade and a profile with a config separately.
- **Window behaviour.** Start with Manual, try edge snapping and a saved layout in Arrange by layout, then switch to Auto-tile. Check undo, **Auto-tile defaults** and per-workspace overrides after restarting. Stage Manager should return to its previous setting when every visible desktop is Manual, on pause or on quit.
- **Native fullscreen.** Check the panel and Workspaces with zero, one and multiple fullscreen windows, including Split View. Verify desktop-only cycling, individual Exit actions (the panel has no Go; Workspaces keeps it), and collection to each mode across displays. Check failures and retries. The report should show `Fullscreen windows: N` without titles or IDs. Test real Space transitions separately from the mock engine.
- **Config editing.** Work on a copy of your config: start the app with `XDG_CONFIG_HOME` pointing at a temporary folder and no `~/.aerospace.toml`. Change a display pin, a gap, or an app rule (edits auto-save without a Save button), and compare the file with its `.bak-` copy. Only the edited lines should differ. Unplug a display or edit the copy to name a missing one; it should still be listed as not connected.
- **UI changes.** Check the menu bar strip, panel, and main window (including the Inspector and Settings pages) in English and Simplified Chinese ([README → Language](README.md#language) shows how to switch WorkspaceMenu alone). Try a narrow menu bar, a sidebar search, and a switch to a workspace on another display if one is available.
- **Panel overview.** With two displays, click a workspace on the other display in the panel: it should show there while focus and the pointer stay put, and no `on-focus-changed` or `on-focused-monitor-changed` command should run. Clicking a window in the list, or pressing Return, must not move focus either. On each display, left- and right-click the strip (logo, a number, empty space): the panel should open under that display's menu bar with the clicked workspace selected, and the workspace must not switch. Drag a workspace onto the other display, drag an app icon onto another workspace, and try **Float** and **Always here** on a window (Float should not appear under Arrange by layout). Open the panel with its shortcut, and with a mouse button set to open it, with the pointer on each display: it should open on that display. Clicking the Settings → Menu bar preview should do nothing. With **Arrange by layout**, `⌥\` should flip the direction like **⇆**, and previous layout should have no default key.

[Engine.swift](WorkspaceMenu/Engine.swift) handles launch mode and client selection. [Modes.swift](WorkspaceMenu/Modes.swift) holds window behaviour settings, layouts and actions, and [WindowModes.swift](Vendor/AeroSpace/Sources/AppBundle/workspaceMenu/WindowModes.swift) enforces them in the engine. [Menu.swift](WorkspaceMenu/Menu.swift) handles subscriptions and commands. [ConfigEditor.swift](WorkspaceMenu/ConfigEditor.swift) and [ConfigService.swift](WorkspaceMenu/UI/ConfigService.swift) handle lossless TOML editing and backups. The UI 2.0 menu bar strip, panel, main window, and settings pages live under [WorkspaceMenu/UI/](WorkspaceMenu/UI/) (see [docs/design/ui-2.md](docs/design/ui-2.md)). The [vendor notes](Vendor/AeroSpace/UPSTREAM.md) explain the separate sockets and the changes to the embedded AeroSpace sources. The [two-app handoff patch](integrations/README.md) is optional and belongs in a separate upstream checkout.

## Issues and pull requests

For a [bug report](https://github.com/cliecy/WorkspaceMenu/issues), describe the mode, a minimal sequence of actions, the expected result, and what happened. Use fictional app and workspace names if a sample is useful. You can include the sanitized text from **Settings → Health → Copy diagnostic report** after reviewing it. Please keep personal configuration files, logs, and system reports private.

Keep each pull request focused and add a line to both `Unreleased` sections of the [changelog](CHANGELOG.md) for user-visible changes. Maintainer and release rules are in [AGENTS.md](AGENTS.md). Add a regression test where practical, describe the checks you ran, and keep the two READMEs in sync. Leave generated builds and local settings out of commits. Preserve the [project license](LICENSE), [AeroSpace license](Vendor/AeroSpace/LICENSE.txt), and [dependency notices](Vendor/AeroSpace/legal/third-party-license/).
