# Contributing to WorkspaceMenu

[English README](README.md) · [简体中文说明](README.zh-CN.md)

## Build 0.3.0 locally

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
- **Built-in tiling.** Review any existing AeroSpace configuration before launching the app. Its startup commands can run scripts. Quit standalone AeroSpace, choose **Built-in tiling**, and allow Accessibility for WorkspaceMenu. Try moving a window, switching workspaces, pausing and resuming, then quitting normally. Managed windows should return to view.
- **Companion only.** If testing with a separate AeroSpace installation, start it first. WorkspaceMenu should attach without starting its own engine. Quitting WorkspaceMenu should leave AeroSpace running. If AeroSpace starts during built-in tiling, WorkspaceMenu should exit.
- **Window modes.** With built-in tiling, put a few windows on a workspace and switch it from Automatic to On-Demand. Windows should keep their frames. Apply a layout, move a window, open a new one, then undo. Nothing should rearrange except the layout you chose. Switch to Native, then back to Automatic, and check that windows re-tile. Move a window to a workspace in another mode. Record a shortcut, restart the app and check that modes and shortcuts return. `make test` covers the layout math and controller with a fake engine. The engine hooks need a real session.
- **Workspace settings.** Work on a copy of your config: start the app with `XDG_CONFIG_HOME` pointing at a temporary folder and no `~/.aerospace.toml`. Change an assignment and a gap, save, and compare the file with its `.bak-` copy. Only the edited lines should differ. Unplug a display or edit the copy to name a missing one; it should still be listed.
- **Menu changes.** Check the strip and overview in English and Simplified Chinese. Try a narrow menu bar, a workspace search, and a switch to a workspace on another display if one is available.

[Engine.swift](WorkspaceMenu/Engine.swift) handles launch mode and client selection. [Modes.swift](WorkspaceMenu/Modes.swift) holds window mode settings, layouts and actions, and [WindowModes.swift](Vendor/AeroSpace/Sources/AppBundle/workspaceMenu/WindowModes.swift) enforces them in the engine. [Menu.swift](WorkspaceMenu/Menu.swift) handles subscriptions and commands. The [vendor notes](Vendor/AeroSpace/UPSTREAM.md) explain the separate sockets and the changes to the embedded AeroSpace sources. The [two-app handoff patch](integrations/README.md) is optional and belongs in a separate upstream checkout.

## Issues and pull requests

For a [bug report](https://github.com/cliecy/WorkspaceMenu/issues), describe the mode, a minimal sequence of actions, the expected result, and what happened. Use fictional app and workspace names if a sample is useful. Please keep personal configuration files, logs, and system reports private.

Keep each pull request focused. Add a regression test where practical, describe the checks you ran, and keep the two READMEs in sync. Leave generated builds and local settings out of commits. Preserve the [project license](LICENSE), [AeroSpace license](Vendor/AeroSpace/LICENSE.txt), and [dependency notices](Vendor/AeroSpace/legal/third-party-license/).
