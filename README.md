<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu

[简体中文](README.zh-CN.md) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases) · [MIT](LICENSE)

Tile Mac windows, see which apps are open on each display, and switch workspaces from the menu bar. **WorkspaceMenu 0.4.0** bundles the tiling engine, menu bar, and `aerospace` command-line tool in one app. It runs on macOS 14 or later without a separate AeroSpace installation.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/overview-dark.png">
  <img src="assets/overview-light.png" width="964" alt="WorkspaceMenu showing 11 sample workspaces across three displays">
</picture>

*Interface example using sample data. Blue marks the focused workspace. Teal marks workspaces visible on other displays.*

## Install

Quit any running copy of WorkspaceMenu before updating. If you have an AeroSpace configuration, review its startup commands before choosing built-in tiling. They can run scripts on your Mac.

**From [Releases](https://github.com/cliecy/WorkspaceMenu/releases)** · Download the 0.4.0 universal ZIP for Apple silicon and Intel. Unzip it and move the entire `WorkspaceMenu.app` to `~/Applications`. Open the app there. The build uses an ad hoc signature and has no Apple notarization. If macOS blocks it, build from source.

**From source** · Use Xcode with the macOS SDK and Swift 6.4.2. Swift Package Manager fetches dependencies on the first build.

```sh
git clone --branch integrated-engine https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

This builds for your Mac, installs `~/Applications/WorkspaceMenu.app`, and opens it. The installer keeps a dated backup when replacing a previous build.

## First launch

| Choose | What happens |
| --- | --- |
| **Built-in tiling** | WorkspaceMenu arranges windows and manages shortcuts. Allow **WorkspaceMenu** in System Settings → Privacy & Security → Accessibility. |
| **Companion only** | A separate [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) or compatible installation manages windows. WorkspaceMenu adds the menu bar and overview without needing its own Accessibility permission. |

If AeroSpace is already running, WorkspaceMenu automatically uses **Companion only** for that launch. Otherwise, it asks on first launch and remembers your choice. Starting AeroSpace while built-in tiling is active causes WorkspaceMenu to quit. Reopen it to use the two apps together.

To switch to built-in tiling, click the paper plane → **Menu bar → Next launch → Built-in tiling**. Quit both apps, then reopen only WorkspaceMenu. Check that AeroSpace is not also set to launch at login.

## Try it

- **Click a workspace** to switch. With the [default shortcuts](Vendor/AeroSpace/docs/config-examples/default-config.toml), press **⌥⇧2** to move the focused window to workspace 2, then **⌥2** to follow it.
- **Left-click the paper plane** to browse by display. Search for an app or workspace and press Return to switch to the first match.
- **Right-click the strip** to pause or resume tiling, open or reload the configuration, change [workspace settings](#workspace-settings), or choose **App icons**, **Numbers**, or **Visible only**. Adjust the maximum width under **Menu bar** in the main window.
- **Choose a window mode per workspace** with built-in tiling: **Automatic Tiling**, **On-Demand Tiling** (windows float and are arranged only when you pick a layout, with undo), or **Native Floating**. Click the badge after the strip to cycle modes, or right-click it for layouts. Modes switch at runtime, persist per workspace, and can have global shortcuts. Stage Manager is turned off in tiling workspaces and restored in Native Floating. See [window modes](docs/window-modes.md).

The interface follows your system language and supports English and Simplified Chinese. [Move the strip closer to the clock](docs/position.md) or [add keyboard and mouse shortcuts](examples/README.md).

## Configuration and CLI

Built-in tiling reads **one** AeroSpace config, either `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. A custom `XDG_CONFIG_HOME` replaces `~/.config`. Having both files causes a conflict. With neither file, the app uses its bundled defaults. **Open config** reveals the template in Finder so you can copy it to a user path before editing. Choose **Reload config** to apply edits. Restart the app for `after-startup-command`.

### Workspace settings

Right-click the strip and choose **Workspace settings…**, or click **Workspace settings** in the main window. Pick a display for each workspace, and set the layout, orientation, and gaps used by new workspaces. **Save and Reload** writes these to the config file the engine uses and reloads it.

| Setting | Config key |
| --- | --- |
| Workspace → display | `[workspace-to-monitor-force-assignment]`. Choose a connected display, **Main display**, **Secondary display**, **Built-in display**, or **No assignment**. Displays named in the file but not connected stay listed, and fallback lists such as `['EV3895', 'main']` stay selectable as a whole. |
| New workspace layout | `default-root-container-layout`: tiles or accordion |
| Orientation | `default-root-container-orientation`: auto, horizontal, or vertical |
| Gap between windows | `gaps.inner.horizontal` and `gaps.inner.vertical` |
| Gap at display edges | `gaps.outer.left`, `bottom`, `top`, and `right` |

Only the keys you change are rewritten. Comments, ordering, and everything else stay as they were. Before saving, WorkspaceMenu copies the file to `aerospace.toml.bak-YYYYMMDD-HHMMSS` beside it, checks the edited copy with `--check-config`, and then replaces the file in one step. If the check fails, the file is left unchanged. If the reload fails, the window shows the error and the backup path. Per-display gap values show as **Custom** and are kept unless you change them. For anything else, use **Open config**.

To check a file before loading it, run the following command with its path. This parses the config without running scripts or managing windows.

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config "$HOME/.aerospace.toml"
```

The bundled CLI connects to WorkspaceMenu’s own local socket by default. With built-in tiling running, try this in Terminal.

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
"$cli" list-workspaces --all
```

In companion mode, use the external AeroSpace CLI or run `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`. This variable selects the CLI destination for that command. Change the app’s mode in **Next launch**. See the [script examples](examples/README.md) for `AEROSPACE_CLI`.

## Diagnostics

Right-click the menu bar item and open **Diagnostics** when a mouse button or key does not do what your Karabiner rules say. It lists the connected mice and keyboards from `karabiner_cli --list-connected-devices` and shows:

- whether the side buttons use the WorkspaceMenu mapping or the ⌃←/⌃→ fallback. Karabiner cannot report a variable back, so the app infers `mpanda_aero` from what sets it: `karabiner-sync.sh` holding its lock file while AeroSpace is enabled.
- each mouse that no enabled device-specific mouse-button rule in `~/.config/karabiner/karabiner.json` matches. Its side buttons fall through to the generic fallback rule.
- each mouse or keyboard Karabiner does not grab, such as a keyboard that also reports a pointer and has no `devices` entry. **Fix** backs up `karabiner.json` as `karabiner.json.bak-YYYYMMDD-HHMMSS`, then adds a `devices` entry with `"ignore": false`. Karabiner reloads the file on its own.

AeroSpace hides windows just outside a bottom corner of their monitor, so every monitor needs a free bottom-left or bottom-right corner ([guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)). WorkspaceMenu checks the arrangement on launch and whenever it changes. If a monitor has another monitor outside both bottom corners, the menu shows a warning naming it, with the smallest move that frees a corner.

## Quit or uninstall

Right-click the strip and choose **Quit WorkspaceMenu**. This stops built-in tiling and brings managed windows back into view. In companion mode, AeroSpace keeps running. To uninstall, [undo optional shortcuts](examples/README.md#undo--恢复) and move the app to the Trash. Keep any shared AeroSpace configuration you still use.

## Credits

WorkspaceMenu is an independent [MIT-licensed project](LICENSE). The engine and CLI build on Nikita Bobko’s [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) with changes from [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411). See the [AeroSpace MIT license](Vendor/AeroSpace/LICENSE.txt), [third-party notices](Vendor/AeroSpace/legal/third-party-license/), and [integration notes](Vendor/AeroSpace/UPSTREAM.md).

[Contributing and tests](CONTRIBUTING.md) · [Optional menu handoff for a custom, separate AeroSpace build](integrations/README.md)
