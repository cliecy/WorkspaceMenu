<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu

[简体中文](README.zh-CN.md) · [Getting Started](docs/getting-started.md) · [User Manual](docs/manual.md) · [Window Behaviour](docs/window-modes.md) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases) · [MIT](LICENSE)

Tile Mac windows, see which apps are open on each display, and switch workspaces from the menu bar. **WorkspaceMenu 0.7.0** bundles the tiling engine, menu bar, panel, main window, and `aerospace` command-line tool in one app. It runs on macOS 14 or later with no separate AeroSpace installation required.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/overview-dark.png">
  <img src="assets/overview-light.png" width="964" alt="WorkspaceMenu showing 11 sample workspaces across three displays">
</picture>

*Interface example using sample data from an earlier release; the 0.5.0 unified panel and window redesign is described below.*

## Highlights

- **All-in-one tiling & menu bar.** Runs its own built-in AeroSpace-based engine out of the box, or works automatically with a separate AeroSpace app if one is already running.
- **Three window behaviours per workspace & conflict-free shortcuts.** Mix **Auto-tile**, **Arrange by layout** (Moom-style drag-to-snap, optional auto-snap for new windows, 20-step undo), and **Manual** across workspaces without restarting apps. Familiar `aerospace.toml` shortcuts (`⌥F` maximize/restore, 2D `⌥H/J/K/L` focus, `⌥⇧H/J/K/L` move/swap slot, `⌥-`/`⌥=` resize, `⌥/`/`⌥\` layout cycle, `⌥T` float/exclude) adapt coherently to each mode without fighting each other.
- **Two surfaces, built-in Quick guide (`⌘/`), zero clutter.** Quick switching and current-workspace controls live in the menu bar **panel**; multi-display mapping, workspace inspection, the interactive **Quick guide & live shortcut cheatsheet**, and all settings live in one **main window** — no Save buttons, instant **Undo (⌘Z)** everywhere.
- **Multi-display & laptop friendly.** Drag workspaces onto displays to pin them with ordered fallback chains (e.g. home monitor → office monitor → Main display), with clear indicators when a display is unplugged.
- **Lossless config & built-in Health checks.** Edits `aerospace.toml` in place while keeping your comments and formatting, backs up automatically before saving, and explains permission, monitor-corner, config, or mouse-button status in plain language.
- **Bilingual interface.** Follows your macOS language automatically in English and Simplified Chinese.

## Install

Quit any running copy of WorkspaceMenu before updating. If you already have an AeroSpace configuration, review its `after-startup-command` entries before choosing built-in tiling — they can run shell scripts on your Mac.

### From [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

1. Download the `WorkspaceMenu-0.7.0-macOS-universal.zip` archive (Apple silicon and Intel).
2. Unzip it and move the entire `WorkspaceMenu.app` to `~/Applications`.
3. Open `WorkspaceMenu.app` from `~/Applications`.

The release build uses an ad hoc signature and is not notarized by Apple. If macOS blocks opening it, build from source below.

### From source

Requires macOS 14+, Xcode with the macOS SDK, and [Swift 6.4.2](.swift-version). Swift Package Manager fetches pinned dependencies on the first build.

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

This builds for your Mac, installs `~/Applications/WorkspaceMenu.app` (keeping a timestamped backup if replacing a previous build), and opens it.

> **Tip for source builders:** Run `./scripts/local-signing.sh` once per Mac to create a local `"WorkspaceMenu Local Signing"` certificate in your login keychain. Future rebuilds will use it automatically so macOS keeps your Accessibility permission across updates.

## Quick start & first launch

> New to WorkspaceMenu or tiling window managers? Follow the step-by-step **[Getting Started Guide](docs/getting-started.md)** — it covers first-time setup, daily workflows, multi-display fallback pinning, app rules, shortcuts, and migrating from standalone AeroSpace.

WorkspaceMenu starts with **Built-in tiling** and opens its main window once with a **Set up WorkspaceMenu** card whose three steps check themselves off as you go:

1. **Allow Accessibility.** Click **Open Accessibility Settings** and enable **WorkspaceMenu** under *System Settings → Privacy & Security → Accessibility*. WorkspaceMenu detects the permission within two seconds and reports *Permission granted. Tiling is on.*
2. **Pick how windows behave by default.** Choose **Auto-tile**, **Arrange by layout**, or **Manual** — hover any option to preview what it does. You can still set any individual workspace differently later.
3. **Try it: click a number in the menu bar.** Click another workspace pill in the menu bar strip to switch, then click **Done** to dismiss the setup card.

Optional next steps once you are running:

- **Launch at login:** Turn on **Open WorkspaceMenu when you log in** under **Settings → General**.
- **Set up keyboard shortcuts:** Open **Settings → Shortcuts** and click **Fill ⌥1–⌥9** for instant workspace switching, or keep using any bindings in your `aerospace.toml`.
- **Using a separate AeroSpace app:** If [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) or a compatible app is already running when WorkspaceMenu launches, WorkspaceMenu attaches to it automatically (**Separate AeroSpace app**) and needs no Accessibility permission of its own. Starting standalone AeroSpace while built-in tiling is active causes WorkspaceMenu to quit. Switch engines anytime under **Settings → General → Tiling engine** and click **Relaunch now**.

## Menu bar, panel, and main window

### Menu bar

The menu bar strip shows one group per display in physical desk order, each starting with a display glyph (laptop, landscape, or portrait):

- **Solid pill** = focused workspace · **Outlined pill** = showing on another display · **Plain pill** = has windows · **Faint pill** = empty (optional).
- **Click a number** to switch to that workspace (under **Settings → Menu bar**, you can change number clicks to open the panel instead).
- **Click anywhere else, or right-click,** to open the **panel**.
- After the workspace numbers, a **behaviour tag** (`Auto`, `By layout`, or `Manual`) shows the focused workspace's effective behaviour. Clicking it opens the panel at the **This workspace** card; it never changes anything on its own.
- When menu bar space runs low (for example next to a MacBook notch), app icons hide first, then empty workspaces; at the tightest fit, each display shows its current workspace plus a `+N` count of the rest. Workspace names show up to 8 characters in the strip, compact pills, and sidebar (up to 16 characters in panel rows and tiles), with the full name in the tooltip.
- Customize density, empty workspaces, behaviour tag, maximum width (`Narrow` / `Medium` / `Wide`), and preview light/dark styles under **Settings → Menu bar**.

### Panel

The popover panel keeps everyday actions one click away:

- **Header:** Engine status, **Pause tiling / Resume tiling**, and a key-mode pill if a non-`main` AeroSpace key mode is active.
- **Needs attention:** Surfaces real issues (permissions, config errors, blocked display corners) with direct fix buttons.
- **Displays:** Every connected display with its occupied and empty workspaces, plus a note for unplugged displays that keep pinned workspaces. Navigate by keyboard (`↑`/`↓`, `Return`, `1–9`/`0`, or the first letter of a workspace name), or right-click any workspace for **Window behaviour ▸** and **Keep on display ▸**.
- **This workspace:** Switch behaviour, click an Auto-tile **Shape** or By-layout **Layout** thumbnail, run **Previous / Next / Arrange now**, or toggle **Don't arrange this window** / **Arrange this window** and **Always do this…** on the focused window.
- **Feedback & Undo:** Every change applies immediately and appears in one line with **Undo (`⌘Z`)**. When neither the panel nor the window is open, a brief heads-up appears instead (toggleable in **Settings → General**).

### Main window

Press **`⌘O`** in the panel (or click **Open WorkspaceMenu**) to open the unified main window:

- **Sidebar:** Search workspaces, apps, and settings (`⌘F`, with multilingual keyword synonyms), switch between **All displays (`⌘0`)**, individual connected or unplugged displays, and all 10 **Settings** pages (**General**, **Menu bar**, **Window behaviour**, **Displays**, **Layouts**, **App rules**, **Shortcuts**, **Health**, **Advanced**, **Quick guide**).
- **Workspaces map & Inspector:** Click a workspace tile to inspect and configure its behaviour, shape/layout, and display pin in the right-hand **Inspector** (`⌥⌘I`). Double-click, press `Return`, or click hover **Go** to switch to it. Drag any tile or pill onto another display card (or the **Any display** zone) to change where it opens.
- **Keyboard shortcuts:** `⌘F` search · `⌘0` All displays · `⌘,` General · `⌘/` Quick guide · `⌥⌘I` Inspector · `⌘R` Reload config · `⌘Z` Undo · `⌘W` hide window · `⌘Q` quit · `Esc` steps back (cancel choice → close Inspector → clear search → hide window).

## Window behaviour

With **Built-in tiling**, every workspace has one of three behaviours (saved by WorkspaceMenu, not in `aerospace.toml`). See [Window behaviour](docs/window-modes.md) for full details and CLI commands.

| Behaviour | Tag | What happens |
| --- | --- | --- |
| **Auto-tile** | `Auto` | New windows fill the screen side by side automatically and reflow when windows open, close, or move. Choose from four **Shapes** (*Side by side*, *Stacked*, *Focus, side by side*, *Focus, stacked*) or *Config default*. |
| **Arrange by layout** | `By layout` | Windows float freely and can snap to your workspace's **Layout** (*Columns*, *Rows*, *Grid*, *Main and stack*, *Centered main*, *Maximize all*, *Cascade*, or your own) — automatically when new windows open (**Auto-snap new windows**), when dragging to screen edges or holding `⌥` (**Snap windows while dragging**), or on demand via shortcuts. **Undo (`⌘Z`)** restores up to 20 steps. |
| **Manual** | `Manual` | Ordinary macOS windows. Nothing is arranged for you, while workspaces, display pins, and shortcuts keep working. |

- **Default vs. per-workspace settings:** **Default for workspaces** (**Settings → Window behaviour**) applies to every workspace that **Follows the default**. Picking a behaviour or layout for a specific workspace stores it explicitly (**Set for this workspace**), *even if it matches the current default*, so changing the default later won't overwrite it. Click **Use default** to follow the default again, or **Reset workspace…** to clear its behaviour, layout, and display pin.
- **Custom layouts:** In **Settings → Layouts**, click **Save current arrangement…** to capture a By-layout workspace's window positions, create a **New column layout** with ratios such as `1:2:1`, or edit `~/Library/Application Support/WorkspaceMenu/layouts.json` directly (live-reloaded while the page is open).
- **Leave one window out:** Use **Don't arrange this window** / **Arrange this window** in the panel (or a shortcut) on the focused window. While a window is left out, **Always do this…** lets you create an [app rule](#app-rules) for **Windows like this one** (matching its title), **Every `<App>` window**, or **Edit in App rules…**. The same two quick actions appear in the feedback line for 10 seconds right after leaving a window out.
- **Stage Manager:** Turned off automatically while any visible workspace on any display uses Auto-tile or Arrange by layout, and restored when every visible workspace is Manual, when tiling is paused, or on quit (and recovered after a crash). Every change caused by an action is noted in its feedback message. Disable this under **Settings → General → Turn off Stage Manager while a workspace tiles**.

## Displays, app rules, and shortcuts

### Displays

Pin workspaces to specific displays in the **Inspector**, by dragging tiles on the **Workspaces** map, or on **Settings → Displays** (which includes a scaled physical map of your displays, unplugged display cards, and an **Any display** tray).

- A workspace can list an ordered fallback chain — for example, *Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display.*
- **Fallback-safe pinning:** Dragging an unpinned workspace onto a display applies immediately. Dragging a workspace already pinned to one connected display asks **Replace** or **Add as a fallback**. When a workspace already lists multiple displays or its preferred display is unplugged, WorkspaceMenu asks **Add as a fallback**, **Make `<display>` the first choice**, or **Only `<display>`** — so dropping a home workspace onto an office monitor never wipes your home pin.
- Workspaces sitting on a connected display only as a fallback display a fallback arrow (`↳`) instead of a lock (`🔒`), and unplugged display cards show where their workspaces currently open. Raw regex patterns are available under **More options**.

### App rules

**Settings → App rules** displays your `[[on-window-detected]]` rules as plain sentences — for example, *When Safari opens, title contains “Picture in Picture” → float (never arranged)*.

- Match a specific app (running apps or **Choose app…**) or **Any app** by title, choosing **All its windows** or **Only some windows** (**Title contains**, with **Pick from open windows** to copy a live title).
- Actions: **Always float (never arranged)**, **Always tile**, or **Always open on workspace…**, with **Apply to open windows now** enabled by default.
- Rules run top to bottom; new rules go first so they take effect. Any rule shadowed by an earlier rule is flagged with a one-click **Move above it** button. Complex rules the form cannot represent stay untouched and read-only.
- **Suggested** lists the last three windows you stopped arranging during this session for one-click rule creation.

### Shortcuts

**Settings → Shortcuts** manages global shortcuts saved by WorkspaceMenu alongside a readable overview of bindings from your `aerospace.toml`:

- **Workspaces** (both engines): Record **Go to** and **Move window here** shortcuts per workspace, or click **Fill ⌥1–⌥9** to bind free `⌥1`–`⌥9` keys in one click. Workspace bindings already defined in `aerospace.toml` appear inline as **From config file**; config bindings always take priority and conflict messages name the exact config binding.
- **Quick arrange & window behaviour** (built-in tiling) & **Open the panel** (both engines): **One key per action, config first.** Your `aerospace.toml` bindings (`⌥F` maximize/restore, `⌥H/J/K/L` 2D focus, `⌥⇧H/J/K/L` move/swap slot, `⌥-`/`⌥=` resize, `⌥/` next layout, `⌥\` previous layout, `⌥T` float/exclude, `flatten-workspace-tree`/`balance-sizes`) are reused directly across all three modes — WorkspaceMenu never seeds duplicate layout shortcuts on top of them. Built-in defaults are only added for actions your config doesn't already cover (`⌃⌥M` switch Auto-tile ↔ Arrange by layout, `⌃⌥\` arrange now, `⌃⌥Z` undo last arrangement — plus `⌃⌥[`/`⌃⌥]` only if your config has no layout keys). See the live table inside **Settings → Shortcuts** or the **[User Manual](docs/manual.md#2-three-window-behaviours--mode-aware-shortcuts)**.
- **Built-in mouse side buttons (zero external tools):** Any 5-button mouse switches occupied workspaces on the display under your pointer out of the box (Back = previous, Forward = next; hold `⌘` to pass through to apps; passes through automatically when paused). Switch between **Switch workspaces**, **Forward only**, and **Off** under **Settings → Shortcuts → Mouse side buttons** — no Karabiner or helper scripts required.
- For optional example `aerospace.toml`, `workspace.sh`, and HTML cheatsheet, see [examples/README.md](examples/README.md).

## Configuration and CLI

Built-in tiling reads **one** AeroSpace config file: either `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml` (`XDG_CONFIG_HOME` replaces `~/.config`). Having both files causes a conflict flagged in **Settings → Health**. With neither file, WorkspaceMenu uses its bundled defaults; the first config-backed setting you change creates `~/.config/aerospace/aerospace.toml` and lets you know.

| Setting | Where in WorkspaceMenu | Config key in `aerospace.toml` |
| --- | --- | --- |
| Keep a workspace on a display | Inspector › Display, **Settings → Displays** | `[workspace-to-monitor-force-assignment]` |
| Auto-tile shape & direction in new workspaces | **Settings → Window behaviour** | `default-root-container-layout`, `default-root-container-orientation` |
| Window & screen-edge spacing | **Settings → Window behaviour** | `gaps.inner.*`, `gaps.outer.*` |
| App rules | **Settings → App rules** | `[[on-window-detected]]` |

- **Safe, lossless saving:** Edits coalesce briefly and rewrite only the changed lines — comments, ordering, and unrelated keys remain untouched. Before writing, WorkspaceMenu creates a backup beside the file (`aerospace.toml.bak-YYYYMMDD-HHMMSS`, at most one per 10 minutes, newest 20 kept), validates with `--check-config`, replaces the file atomically, and reloads the engine. If the file changed on disk meanwhile, WorkspaceMenu reloads and replays your edit cleanly.
- **Settings → Advanced** shows your config path, recent backups with one-click **Restore** (with Undo), **Delete backups older than 30 days**, your `layouts.json` path, the bundled CLI reference, integrations info, and a debug status-file toggle.
- Use **Open config file…** to edit in your default editor and **Reload config (`⌘R`)** to apply edits. Restart WorkspaceMenu to re-run `after-startup-command`.

Validate a config file before loading it (parses without running scripts or managing windows):

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config "$HOME/.aerospace.toml"
```

The bundled `aerospace` CLI talks to WorkspaceMenu's own local socket by default and supports every AeroSpace command plus `window-mode` and `arrange`:

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
"$cli" list-workspaces --all
"$cli" window-mode cycle
"$cli" arrange next
```

With a **Separate AeroSpace app**, use its CLI or set `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`. See [examples/README.md](examples/README.md) for configuring `AEROSPACE_CLI` in external scripts.

## Health

**Settings → Health** checks everything in plain language: Accessibility permission, tiling engine status, config file state, display arrangement, Stage Manager, and built-in mouse side buttons. Only genuine issues are counted and surfaced under **Needs attention** in the panel (expected states, such as having no config file yet, stay informational). Technical values live under **Details**.

- **Display arrangement:** AeroSpace hides windows just outside a bottom corner of their monitor, so each display needs a free bottom-left or bottom-right corner ([upstream guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)). If another display blocks both bottom corners, Health names the monitor and the smallest adjustment that frees a corner.
- **Mouse side buttons:** Shows whether the built-in mouse listener is active, paused, or turned off, with a one-click jump to **Settings → Shortcuts**.

## Quit or uninstall

Click **Quit** in the panel footer, or press **`⌘Q`** in the panel or main window. Built-in tiling stops and all managed windows return into view (Stage Manager is restored if WorkspaceMenu turned it off). With a **Separate AeroSpace app**, AeroSpace keeps running unless you choose **⋯ → Quit AeroSpace…** in the panel and confirm.

To uninstall, [undo any optional shortcuts](examples/README.md#undo--恢复) and move `WorkspaceMenu.app` to the Trash. Keep your `aerospace.toml` if you still use standalone AeroSpace.

## Guides & documentation

| Guide | Description |
| --- | --- |
| **[User Manual](docs/manual.md)** ([简体中文](docs/manual.zh-CN.md)) | Complete handbook: mode-aware shortcut matrix, Moom-style drag-to-snap & auto-snap, custom `layouts.json` cookbook, multi-display fallback playbook, app rules, CLI, and FAQ |
| **[Getting Started Guide](docs/getting-started.md)** ([简体中文](docs/getting-started.zh-CN.md)) | Step-by-step onboarding from first launch to multi-display layouts, app rules, shortcuts, and troubleshooting |
| **[Window Behaviour](docs/window-modes.md)** ([简体中文](docs/window-modes.md#简体中文)) | Deep dive into Auto-tile, Arrange by layout, Manual, custom `layouts.json`, Stage Manager, and CLI commands |
| **[Optional Scripts & Example Config](examples/README.md)** | Example `aerospace.toml`, `workspace.sh`, and searchable HTML cheatsheet |
| **[Move Menu Bar Item Closer to the Clock](docs/position.md)** | `⌘`-drag tips and macOS 27 position helper script |
| **[Two-App Menu Bar Handoff Patch](integrations/README.md)** | Optional patch if compiling a separate AeroSpace build |
| **[Contributing & Local Tests](CONTRIBUTING.md)** | Build commands, local signing, verification checklist, and architecture notes |

## Credits

WorkspaceMenu is an independent [MIT-licensed project](LICENSE). Its embedded tiling engine and CLI build on Nikita Bobko's [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) with changes from [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411). See the [AeroSpace MIT license](Vendor/AeroSpace/LICENSE.txt), [third-party notices](Vendor/AeroSpace/legal/third-party-license/), and [integration notes](Vendor/AeroSpace/UPSTREAM.md).
