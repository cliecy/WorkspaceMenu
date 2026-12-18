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

*Interface example using sample data. The screenshot predates the 0.5 redesign described below.*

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

WorkspaceMenu starts with **Built-in tiling** and opens its window once with a short setup card:

1. **Allow Accessibility.** Allow **WorkspaceMenu** in System Settings → Privacy & Security → Accessibility. WorkspaceMenu notices the permission within two seconds and says *Permission granted. Tiling is on.*
2. **Pick how windows behave by default** (see below).
3. **Try it:** click a number in the menu bar.

If a separate [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) or compatible app is already running, WorkspaceMenu uses it for that launch (**Separate AeroSpace app**). It then adds the menu bar, the panel and the window without needing its own Accessibility permission. Starting AeroSpace while built-in tiling is active causes WorkspaceMenu to quit. Change the engine under **Settings → General → Tiling engine**; **Relaunch now** applies it.

## Menu bar

The menu bar shows one group per display, in the order the displays stand on your desk, each starting with a small display glyph. The focused workspace is solid, the workspace shown on another display is outlined, and workspaces with windows are plain. Long names are shortened to eight characters on every surface; the full name is in the tooltip.

- **Click a number** to go to that workspace. Under **Settings → Menu bar** you can make a number click open the panel instead.
- **Click anywhere else, or right-click,** to open the **panel**: the status of the engine, anything that needs attention, every display with its workspaces, and a card for the focused workspace. Workspaces are listed even while tiling is paused.
- After the numbers, a tag shows the focused workspace's **window behaviour** (Auto, By layout or Manual). Clicking it opens the panel at that card; it never changes anything by itself.
- When space runs out (for example next to the notch), app icons go first, then empty workspaces; at the end each display shows its current workspace and a count of the rest. Names are never cut shorter.
- **Open WorkspaceMenu** (⌘O in the panel) opens the main window: the workspace map on the left, an inspector for the selected workspace, and all settings in the sidebar. Search finds workspaces, apps and settings.

Every change applies at once and is reported in one line with **Undo** (⌘Z). There is no Save button. When neither the panel nor the window is open, a short heads-up appears instead (you can turn it off under **General**).

The interface follows your system language and supports English and Simplified Chinese. [Move the item closer to the clock](docs/position.md) or [add keyboard and mouse shortcuts](examples/README.md).

## Window behaviour

With built-in tiling, every workspace has one of three behaviours. See [window behaviour](docs/window-modes.md) for the details.

| Behaviour | What happens |
| --- | --- |
| **Auto-tile** | New windows fill the screen side by side automatically. |
| **Arrange by layout** | Windows stay where you put them until you pick a layout (Columns, Grid, Main and stack, your own…). **Undo** puts them back. |
| **Manual** | Ordinary macOS windows. Nothing is arranged for you. |

- **Default for workspaces** (Settings → Window behaviour) applies to every workspace that **follows the default**.
- Picking a behaviour or a layout for one workspace is stored for that workspace, **even when it equals the current default**, so it keeps that behaviour when you change the default later. **Use default** makes it follow the default again; **Reset workspace…** clears its behaviour, layouts and display.
- **Don't arrange this window** / **Arrange this window** in the panel acts on the focused window. While a window is left out, **Always do this…** adds an [app rule](#app-rules) for **windows like this one** (same title text), for **every window of that app**, or opens **App rules** to fine-tune it. The same two choices appear for ten seconds after you leave a window out.
- Stage Manager is turned off while any visible workspace tiles and restored afterwards; each change caused by an action is named in its message.

## Configuration and CLI

Built-in tiling reads **one** AeroSpace config, either `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. A custom `XDG_CONFIG_HOME` replaces `~/.config`. Having both files causes a conflict, which **Settings → Health** explains. With neither file, the app uses its bundled defaults, and the first setting you change creates `~/.config/aerospace/aerospace.toml` and says so.

These settings are saved in the config file the engine uses:

| Setting | Where | Config key |
| --- | --- | --- |
| Keep a workspace on a display | Inspector › Display, **Displays** (drag a workspace onto a display) | `[workspace-to-monitor-force-assignment]` |
| Auto-tile in new workspaces: shape and direction | **Window behaviour** | `default-root-container-layout`, `default-root-container-orientation` |
| Spacing | **Window behaviour** | `gaps.inner.*`, `gaps.outer.*` |
| App rules | **App rules** | `[[on-window-detected]]` |

A workspace can try several displays in order, for example *Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display.* Picking or dropping onto one display applies at once when nothing would be lost. When the workspace already lists several displays, or its display is not connected right now, WorkspaceMenu asks first: **Add as a fallback**, **Make DELL the first choice**, or **Only DELL**. So a workspace pinned to your home display keeps that pin when you drop it onto a display at work. Raw text patterns are under **More options**.

Edits are saved a moment after you make them, together with any edits made at the same time. Only the lines you change are rewritten; comments, ordering and everything else stay as they were. Before writing, WorkspaceMenu keeps a backup beside the file (`aerospace.toml.bak-YYYYMMDD-HHMMSS`, at most one every ten minutes, the newest 20 kept), checks the edited copy with `--check-config`, replaces the file in one step and reloads the engine. If the file changed on disk in the meantime, it reloads it and applies your edit again. **Settings → Advanced** lists backups with **Restore**. **Open config file…** opens the file in your default editor; **Reload config** (⌘R) applies edits made there. Restart the app for `after-startup-command`.

### App rules

**Settings → App rules** lists your `on-window-detected` rules as sentences, such as *When Safari opens, title contains “Picture in Picture” → float (never arranged)*. Rules run top to bottom; a rule that can never run because an earlier one catches the same windows is marked, with **Move above it**. New rules go first and can apply to the windows that are already open. Rules the form cannot express stay as they are, shown read-only.

To check a file before loading it, run the following command with its path. This parses the config without running scripts or managing windows.

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config "$HOME/.aerospace.toml"
```

The bundled CLI connects to WorkspaceMenu’s own local socket by default. With built-in tiling running, try this in Terminal.

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
"$cli" list-workspaces --all
```

With the separate AeroSpace app, use its CLI or run `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`. This variable selects the CLI destination for that command. See the [script examples](examples/README.md) for `AEROSPACE_CLI`.

## Health

**Settings → Health** checks, in plain words: Accessibility permission, the tiling engine, the config file, the display arrangement, Stage Manager, the mouse side buttons, `karabiner.json` and each connected mouse and keyboard. Anything that needs you also shows under **Needs attention** in the panel, with its fix. Raw values (device ids, Karabiner variables) are under **Details**.

- **Mouse side buttons** says whether they go to WorkspaceMenu or fall back to ⌃←/⌃→. Karabiner cannot report a variable back, so the app infers it from what sets it: `karabiner-sync.sh` holding its lock file while tiling is on.
- A mouse that no enabled device-specific rule in `~/.config/karabiner/karabiner.json` matches is listed; its side buttons fall through to the generic rule.
- A mouse or keyboard Karabiner does not handle, such as a keyboard that also reports a pointer, has a **Let Karabiner handle it** fix. After you confirm, it backs up `karabiner.json` as `karabiner.json.bak-YYYYMMDD-HHMMSS` and adds a `devices` entry with `"ignore": false`. Karabiner reloads the file on its own.
- AeroSpace hides windows just outside a bottom corner of their monitor, so every monitor needs a free bottom-left or bottom-right corner ([guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)). If a monitor has another monitor outside both bottom corners, Health names it with the smallest move that frees a corner.

## Quit or uninstall

Choose **Quit** in the panel footer, or press ⌘Q in the panel or the window. This stops built-in tiling and brings managed windows back into view. With the separate AeroSpace app, AeroSpace keeps running; **⋯ → Quit AeroSpace…** in the panel stops it after you confirm. To uninstall, [undo optional shortcuts](examples/README.md#undo--恢复) and move the app to the Trash. Keep any shared AeroSpace configuration you still use.

## Credits

WorkspaceMenu is an independent [MIT-licensed project](LICENSE). The engine and CLI build on Nikita Bobko’s [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) with changes from [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411). See the [AeroSpace MIT license](Vendor/AeroSpace/LICENSE.txt), [third-party notices](Vendor/AeroSpace/legal/third-party-license/), and [integration notes](Vendor/AeroSpace/UPSTREAM.md).

[Contributing and tests](CONTRIBUTING.md) · [Optional menu handoff for a custom, separate AeroSpace build](integrations/README.md)
