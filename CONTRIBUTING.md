# Contributing to WorkspaceMenu

[English README](README.md) · [简体中文说明](README.zh-CN.md)

## Report a bug

Open an [issue](https://github.com/cliecy/WorkspaceMenu/issues) with the steps to reproduce it, what you expected, and what happened. Include the macOS, WorkspaceMenu, and AeroSpace versions. For display issues, describe the screen arrangement and which workspace was visible on each screen. Remove personal details from screenshots, logs, and configuration snippets before sharing them.

## Build and test

Use macOS 14 or later, Xcode 16 or later with Swift 6, and Python 3.11 or later as `python3`. For manual checks, run AeroSpace 0.22.1-Beta or a compatible build with `aerospace subscribe --all`. Run the commands below from the repository root.

| Command | What it does |
| --- | --- |
| `make build` | Builds `build/WorkspaceMenu.app` for your Mac. |
| `make run` | Opens the local build. Quit any installed copy first. |
| `make test` | Runs Swift and Python tests and checks the Karabiner rules when `karabiner_cli` is available. |
| `make package` | Builds an ad hoc signed universal app for Apple silicon and Intel, then creates a ZIP and SHA-256 checksum in `build/`. |

The Swift tests use a stand-in for the AeroSpace CLI. You can run them without switching your own workspaces.

## Send a change

Keep the pull request focused. For a bug fix, include a test that reproduces it when practical. Run `make test` and describe any manual checks. For menu bar changes, check that clicking a workspace still selects the right one and that the paper plane opens the main window. For wording changes, keep the English and Simplified Chinese interfaces and READMEs in sync.

Leave generated builds and personal configurations out of the pull request. The project uses the [MIT license](LICENSE).
