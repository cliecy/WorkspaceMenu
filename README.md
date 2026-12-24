<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu

[简体中文](README.zh-CN.md) · [Getting Started](docs/getting-started.md) · [User Manual](docs/manual.md) · [Layouts](docs/window-modes.md) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

**See every workspace and its apps from the Mac menu bar.** The strip shows what’s open on each display. Click it for the panel, where you can inspect any workspace’s window list and adjust its windows in place. Switch workspaces with your shortcuts or mouse buttons.

New to WorkspaceMenu? With no existing `aerospace.toml`, a fresh install keeps layouts by default: once you grant access, windows tile into **Follow screen**. Turn **Keep layout in all workspaces** off in setup to leave windows where they are. With an existing config, workspaces keep layouts with **Free tiling**, so your config's tree settings apply. Upgrades convert the former window behaviours (see [Upgrading](docs/window-modes.md#upgrading-from-the-three-window-behaviours)).

1. **Snap anywhere.** Drag a window to a screen edge or corner, Rectangle or Moom-style, or hold `⌥` while dragging to choose a numbered slot.
2. **Keep layout on** tiles the workspace and keeps the layout's shape as windows open, close or move. Try `⌥F` to maximize, `⌥H/J/K/L` to focus by direction and `⌥-` / `⌥=` to resize.
3. **Keep layout off** leaves windows where you put them. Pick a layout to arrange them once and undo up to 20 steps.

**WorkspaceMenu 2.0.4** runs on macOS 14+ and bundles AeroSpace. No separate installation or config file is required. Start with `⌥1–9`, `⌥Tab` and `⌥F`. One set of shortcuts adapts to each workspace, with your config taking priority. Press `⌘/` in the main window for the interactive **Quick guide** or set up mouse buttons in Settings.

## Why WorkspaceMenu?

| If you use… | What you may want from WorkspaceMenu |
| --- | --- |
| [macOS Spaces](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac) for separate desktops | A persistent menu bar map of apps across displays. AeroSpace workspaces are separate from Mission Control desktops. |
| [Rectangle](https://rectangleapp.com/) for snapping or [Moom](https://manytricks.com/moom/) for saved layouts | Snap by dragging on one workspace and let another keep its layout as windows open and close. |
| [Standalone AeroSpace](https://nikitabobko.github.io/AeroSpace/guide) for keyboard tiling | Keep your config and add a visual workspace map, display pinning and rules editor. Keep layout and layouts require the bundled engine. |

## Install

Quit any running copy of WorkspaceMenu before updating. If you already have an AeroSpace configuration, review its `after-startup-command` entries before choosing built-in tiling — they can run shell scripts on your Mac.

### Install with [Homebrew](https://github.com/cliecy/homebrew-tap)

Run `brew install --cask cliecy/tap/workspacemenu`. For updates, quit the app and run `brew update && brew upgrade --cask cliecy/tap/workspacemenu`.

Homebrew verifies the download. To adopt an identical manual installation, use `brew install --cask --adopt cliecy/tap/workspacemenu`. If the files differ, keep using ZIP updates to avoid overwriting a local build.

**First launch and upgrades** · Homebrew and the ZIP deliver the same self-signed app without Apple notarization. See step 4 below for first launch. If window control stops after upgrading from 1.3.1 or earlier or switching to a local build, quit the app, remove and re-add WorkspaceMenu under **System Settings → Privacy & Security → Accessibility**, enable it and reopen. Subsequent updates with the same signing identity can usually retain permission.

### From [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

1. Download `WorkspaceMenu-2.0.4-macOS-universal.zip` and its matching `.sha256` file from the same release. Keep both in Downloads. The ZIP supports Apple silicon and Intel.
2. In Terminal, verify the archive before unzipping it. Continue only if you see `OK`.

   ```sh
   cd "$HOME/Downloads"
   shasum -a 256 -c WorkspaceMenu-2.0.4-macOS-universal.zip.sha256
   ```

3. Unzip the archive, drag the entire `WorkspaceMenu.app` into `/Applications` or `~/Applications`, and open it there. The command examples below assume `~/Applications`.
4. The release is **self-signed and not notarized by Apple**. If macOS can’t verify the developer, close the warning. Only if you trust the download, open **System Settings → Privacy & Security**, scroll to **Open Anyway** for WorkspaceMenu and confirm **Open**. See [Apple’s instructions](https://support.apple.com/en-us/102445).

**Stop** if the checksum fails or macOS reports damage or malicious software. Don’t override that warning. Download again from the official release and recheck the checksum, or build from reviewed source.

### From source

Requires macOS 14+, Xcode with the macOS SDK, and [Swift 6.4.2](.swift-version). Swift Package Manager fetches pinned dependencies on the first build.

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

This builds for your Mac, installs `~/Applications/WorkspaceMenu.app` (keeping a timestamped backup if replacing a previous build), and opens it.

> **Tip for source builders:** Run `./scripts/local-signing.sh` once per Mac to create a local `"WorkspaceMenu Local Signing"` certificate in your login keychain. Future rebuilds will use it automatically so macOS can usually retain Accessibility permission across updates.

## Quick start & first launch

> New to WorkspaceMenu or tiling window managers? Follow the step-by-step **[Getting Started Guide](docs/getting-started.md)** — it covers first-time setup, daily workflows, multi-display fallback pinning, app rules, shortcuts, and migrating from standalone AeroSpace.

1. **Choose how windows start.** **Keep layout in all workspaces** is on, and the card says windows tile as soon as access is granted. Turn it off to leave windows where they are; you can turn it on for single workspaces later.
2. **Allow Accessibility.** Click **Open Accessibility Settings** to request access and enable WorkspaceMenu in **System Settings → Privacy & Security → Accessibility**. On macOS 27.3 and later the permission is **System & App Protection Override** and the button is **Open Privacy Settings**: click **+** below the list, drag the WorkspaceMenu icon from the small window that appears into the app picker and click **Add**, then choose **Override System Protections** and confirm each item. Tiling needs every app's windows, so **Choose Apps** is not enough. With Keep layout off, granting access leaves existing windows in place.
3. **Switch and come back.** Use the keys shown in setup or the trial buttons. With the starter configuration, press `⌥2` (Option + 2) from workspace 1, then `⌥1` to return. Choose **Done** when ready, or **Set up later** to resume from **Quick guide → Open setup guide**.

Optional next steps once you are running:

- **Launch at login:** Turn on **Open WorkspaceMenu when you log in** under **Settings → General**.
- **See your shortcuts:** Press `⌘/`. The [starter config](WorkspaceMenu/default-config.toml) already binds `⌥1–9`. **Fill ⌥1–⌥9** is disabled when there are no free assignments.
- **Using a separate AeroSpace app:** If [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) or a compatible app is already running when WorkspaceMenu launches, WorkspaceMenu attaches to it automatically (**Separate AeroSpace app**) and only needs its own Accessibility permission for optional mouse buttons. Starting standalone AeroSpace while built-in tiling is active causes WorkspaceMenu to quit. Switch engines anytime under **Settings → General → Tiling engine** and click **Relaunch now**.

### Language

Choose the interface language under **Settings → General → Language · 语言**: **Follow system** (the default), **English** or **简体中文**. It switches at once, without a relaunch, and the choices are written in their own language so you can find yours in either interface. **Follow system** shows Chinese when the first language in **System Settings → General → Language & Region → Preferred Languages** is Chinese (Simplified or Traditional; both get the Simplified text) and English otherwise. If you can't reach Settings, `defaults write local.cliecy.WorkspaceMenu workspaceMenu.language en` (or `zh-Hans`) sets the same option before WorkspaceMenu starts.

## Menu bar, panel, and main window

### Menu bar

The menu bar strip shows one group of workspaces per display in physical desk order, separated by a thin line. Each workspace with windows shows its number and up to two app icons by default, stacked with the app you last used there on top, then "+n" for the other apps. Every number and every icon is the same width, so the strip's width depends only on the workspaces it shows and how many apps each has, up to that cap:

- **Filled tab** = focused workspace · **Outlined** = showing on another display · **Plain number** = has windows · **Faint number** = empty (optional).
- **Click anywhere on the strip** (left or right click) to open the panel on that display, under the menu bar you clicked. The panel starts with the workspace shown on that display; **Settings → Menu bar → Clicking the menu bar selects** can make it the workspace you click instead. The menu bar never switches workspaces: use your shortcuts or mouse buttons for that.
- The strip dims while tiling is paused or still connecting. A ⚠ mark appears at its end when something needs you; click it for the panel's problem row.
- WorkspaceMenu keeps the icon count you choose. If the strip disappears, try switching to Finder. When the strip is visible, hold `⌘` and drag it toward the clock. Hover over a number for the full workspace name.
- **Settings → Menu bar** has a light/dark preview, **App icons** (off, 1, 2 or 3 per workspace), **Show empty workspaces**, **Show only the current workspace** and **Clicking the menu bar selects** (this display's workspace, or the one you click).

### Panel

The panel is an overview of your displays plus the controls for one workspace. It has no menus:

- **A problem row, only when something needs you:** no Accessibility permission, the engine is offline or not installed, tiling is paused (with **Resume tiling**), or a [Health](#health) issue with its fix. Otherwise it is not there.
- **Overview:** every connected display drawn where it really is on your desk, with its workspaces as chips: number, up to two app icons and "+n", and a small lock when the workspace keeps its layout (nothing when windows stay where you put them).
  - **Click a chip** to see its windows and settings in the panel. Every display keeps its current workspace.
  - **Drag a workspace onto another display** to keep it there: that display goes first and the others stay as fallbacks. If one of its displays is unplugged, the panel asks first.
  - **Drag a window's card onto another workspace** to move that window.
  - Keyboard: arrow keys select a workspace in the panel, `Return` or `Esc` closes, `1–9`/`0` or a workspace's first letter picks.
- **The selected workspace** (the focused one when the panel opens):
  - **Keep layout** turns keeping its layout on or off for this workspace. Next to it, **All workspaces:** **Keep layout in all** or **Keep none**, **Use this layout** for its layout, and **Restore previous** to undo the last change to all; each shows only when it would change something.
  - Layout thumbnails: built-in layouts, then your custom ones, at most two rows, with **Free tiling** while Keep layout is on; **Custom…** opens Settings → Layouts. With Keep layout on the workspace keeps the picked layout; with it off the windows are arranged once.
  - **The direction line** under the layouts (for example *Side by side (follows the screen)* with **Change to stacked**) flips like `⌥\`, with Keep layout on or off: it swaps *Columns* ⇄ *Rows* and *Main and stack* ⇄ *Main on top*, turns *Grid* between more columns and more rows, and moves *Centered main*'s other windows from left and right to above and below, and saves the choice for that workspace. Until you pick a direction, *Grid* and *Centered main* follow the screen: side by side on landscape, stacked on portrait. *Maximize all*, *Cascade*, custom layouts and Free tiling have no direction.
  - **Its windows** as cards: scroll to see all of them when there are many. Clicking a card keeps its workspace selected in the panel without activating the window. Right-click a card to float it or return it to the layout (with the shortcut shown) or to always open that app on this workspace (an app rule); VoiceOver offers the same actions. In a workspace that keeps its layout, a window you floated is marked **Floating**, and a line under the layouts names it (or counts several) with **Return** (**Return all**). **Show window pictures…** (off by default) also shows what is in each window. macOS asks for Screen Recording when you turn it on, and System Settings opens with the same small helper as for Accessibility: turn WorkspaceMenu on, or add it with + by dragging the helper's icon into the window that opens. Each opening of the panel takes one picture of each window in the workspace you look at (up to 24); pictures stay in memory and are dropped when the panel closes. You can also change it in **Settings → Menu bar**.
- **Pause tiling**, **Settings (`⌘,`)** and **Quit (`⌘Q`)** at the bottom. Right after an action, a feedback line offers **Undo (`⌘Z`)**. `Esc` or `Return` closes the panel.
- Nothing in the panel switches workspaces or moves focus; switching is for your shortcuts and mouse buttons.
- Everything else (Free tiling options, display pin details, app rules, reload or open the config, the Quick guide, updates) lives in the main window.

### Main window

Click **Settings** in the panel (`⌘,`) to open the unified main window:

- **Sidebar:** Search workspaces, apps, and settings (`⌘F`, with multilingual keyword synonyms), switch between **All displays (`⌘0`)**, individual connected or unplugged displays, and all 10 **Settings** pages (**General**, **Menu bar**, **Window behaviour**, **Displays**, **Layouts**, **App rules**, **Shortcuts**, **Health**, **Advanced**, **Quick guide**).
- **Workspaces map & Inspector:** Click a desktop workspace tile to inspect and configure its Keep layout, layout, and display pin in the right-hand **Inspector** (`⌥⌘I`). Double-click, press `Return`, or click hover **Go** to switch to it. Drag any desktop workspace tile or pill onto another display card (or the **Any display** zone) to change where it opens.
- **Keyboard shortcuts:** `⌘F` search · `⌘0` All displays · `⌘,` General · `⌘/` Quick guide · `⌥⌘I` Inspector · `⌘R` Reload config · `⌘Z` Undo · `⌘W` hide window · `⌘Q` quit · `Esc` steps back (cancel choice → close Inspector → clear search → hide window).

### macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. A workspace that keeps its layout tiles eligible windows; otherwise restored sizes stay on screen. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

## Layouts and Keep layout

With **Built-in tiling**, every desktop workspace can snap windows and has one switch, **Keep layout** (saved by WorkspaceMenu, not in `aerospace.toml`). See [Layouts and Keep layout](docs/window-modes.md) for full details, CLI commands and how upgrades map the former three behaviours.

Each workspace has only its own state: Keep layout on or off, and a layout. Change one workspace in the panel, the Inspector or with `⌃⌥M`; change all of them with **Keep layout in all**, **Keep none** or **Use this layout** in the panel (the first two also in **Settings → Window behaviour**) or `⌃⌥⇧M`, and go back with **Restore previous**. **Settings → Window behaviour** also holds **Snap windows while dragging**, **Free tiling options** and spacing.

| Keep layout | What happens |
| --- | --- |
| **On** | The workspace tiles and keeps the layout's shape. New windows take their slot without jumping, the others fill the gap when one closes, resizing a window moves its neighbours and your proportions are kept, dragging a window onto another swaps them, and apps that move their own window are pulled back. |
| **Off** | Windows stay where you put them. Drag to a screen edge or hold `⌥` to snap, or pick a layout to arrange once. **Undo (`⌘Z`)** restores up to 20 steps. New windows are not snapped automatically. |

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. If a workspace is hidden, switch back to it to undo. The undo step stays available. If all its windows have closed, undo leaves the current layout choice intact.

- **Layouts:** five, the same everywhere: **Free tiling** (stock AeroSpace tree, only with Keep layout on), **Main window**, **Even split**, **Grid** and **Centered main**, plus **More** with *Maximize all*, *Cascade* and your own. *Cascade* and custom layouts that can't be cut into tiles can only be arranged once.
- **Direction:** a layout runs side by side on landscape displays and stacked on portrait ones, and turns when a workspace moves to a display of the other shape. **Change to stacked** (or side by side) fixes the other direction; **Follow the screen again** goes back. New installs start every workspace with Main window following the screen.
- **One workspace or all of them:** a change to one workspace changes only that one. **Keep layout in all**, **Keep none** and **Use this layout** change every workspace and stay that way, also after a restart; workspaces you haven't used yet start the same way. **Restore previous** puts every workspace back as it was before the last change to all, with Undo. **Reset workspace…** clears one workspace's Keep layout, layout, and display pin.
- **Custom layouts:** In **Settings → Layouts**, click **Save current arrangement…** to capture a workspace's window positions, create a **New column layout** with ratios such as `1:2:1`, or edit `~/Library/Application Support/WorkspaceMenu/layouts.json` directly (live-reloaded while the page is open). Each layout is marked **Can be kept** or **This layout can only be arranged once**.
- **Leave one window out:** Press the **Float / Return to layout** shortcut (`⌥T` in the starter config). For 10 seconds afterwards the feedback line offers an [app rule](#app-rules) for **Windows like this one** (matching its title) or **Every `<App>` window**.
- **Optional Stage Manager compatibility.** If you keep Stage Manager off, it stays off. Otherwise it is turned off automatically while any visible desktop workspace on any display keeps its layout, and restored when none does, when tiling is paused, or on quit (and recovered after a crash). New installs keep layouts by default, so Stage Manager turns off as soon as tiling starts. Every change caused by an action is noted in its feedback message. Disable this under **Settings → General → Turn off Stage Manager while a workspace tiles**.

## Displays, app rules, and shortcuts

### Displays

Pin workspaces to specific displays in the **Inspector**, by dragging tiles on the **Workspaces** map, or on **Settings → Displays** (which includes a scaled physical map of your displays, unplugged display cards, and an **Any display** tray).

- A workspace can list an ordered fallback chain — for example, *Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display.*
- **Fallback-safe pinning:** Dragging an unpinned workspace onto a display applies immediately. Dragging a workspace already pinned to one connected display asks **Replace** or **Add as a fallback**. When a workspace already lists multiple displays or its preferred display is unplugged, WorkspaceMenu asks **Add as a fallback**, **Make `<display>` the first choice**, or **Only `<display>`** — so dropping a home workspace onto an office monitor never wipes your home pin.
- Workspaces sitting on a connected display only as a fallback display a fallback arrow (`↳`) instead of a pin (`📌`), and unplugged display cards list the workspaces that go back to them when they are connected. Raw regex patterns are available under **More options**.

### App rules

**Settings → App rules** displays your `[[on-window-detected]]` rules as plain sentences — for example, *When Safari opens, title contains “Picture in Picture” → float (never arranged)*.

- Match a specific app (running apps or **Choose app…**) or **Any app** by title, choosing **All its windows** or **Only some windows** (**Title contains**, with **Pick from open windows** to copy a live title).
- Actions: **Always float (never arranged)**, **Always tile**, or **Always open on workspace…**, with **Apply to open windows now** enabled by default.
- Rules run top to bottom; new rules go first so they take effect. Any rule shadowed by an earlier rule is flagged with a one-click **Move above it** button. Complex rules the form cannot represent stay untouched and read-only.
- **Suggested** lists the last three windows you stopped arranging during this session for one-click rule creation.

### Shortcuts

**Settings → Shortcuts** manages global shortcuts saved by WorkspaceMenu alongside a readable overview of bindings from your `aerospace.toml`:

- **Workspace and panel shortcuts** work with either engine. Record a key for an unbound action or fill free number keys. Existing config bindings take priority.
- **Window shortcuts** adapt to the active workspace. For example, `⌥/` goes to the next layout and `⌥\` flips the direction, like the direction button in the panel. WorkspaceMenu adds `⌃⌥M` to turn Keep layout on or off, `⌃⌥\` to arrange and `⌃⌥Z` to undo only when those actions lack config bindings; shortcuts recorded for the former behaviour actions keep working. Check `⌘/` for your keys and the [manual](docs/manual.md#2-keep-layout--shortcuts) for the full table.

Hold `⌥` for half a second in any app and a panel lists what your shortcuts with it do, from your `aerospace.toml` and from WorkspaceMenu, with your mouse buttons. Add `⇧`, `⌃` or `⌘` to see those combinations. Let go and it is gone; pressing a key, clicking or scrolling hides it too, and the shortcut runs as always. **Settings → Shortcuts → See your shortcuts anywhere** turns it off, changes the modifier or sets a shorter or longer wait.

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Switch workspaces** for Back and Forward or **Forward only** to keep Back in your browser. To pick each button yourself, use the **Back button**, **Forward button** and **Middle button** menus (or choose **Custom**): each switches to the previous or next workspace by number, goes back to the last used workspace (on any display, like `⌥Tab`), opens the panel, shows your shortcuts while held, runs Keep layout or any layout action, or keeps its normal click. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required.

Side buttons cycle only occupied numbered desktop workspaces on the pointer’s display, including after upgrading. With fewer than two such workspaces, while paused or offline, or while holding `⌘`, clicks pass through to the app. Last used workspace isn't tied to the pointer's display; until you have switched workspaces once, its click passes through too. The middle button keeps its normal click unless you give it an action.

See the [example config and legacy scripts](examples/README.md).

## Configuration and CLI

Built-in tiling reads **one** AeroSpace config file: either `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml` (`XDG_CONFIG_HOME` replaces `~/.config`). Having both files causes a conflict flagged in **Settings → Health**. With neither file, WorkspaceMenu uses its bundled defaults; the first config-backed setting you change creates `~/.config/aerospace/aerospace.toml` and lets you know.

| Setting | Where in WorkspaceMenu | Config key in `aerospace.toml` |
| --- | --- | --- |
| Keep a workspace on a display | Inspector › Display, **Settings → Displays** | `[workspace-to-monitor-force-assignment]` |
| Free tiling shape & direction in new workspaces | **Settings → Window behaviour → Free tiling options** | `default-root-container-layout`, `default-root-container-orientation` |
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
"$cli" window-mode keep-layout
"$cli" arrange next
```

With a **Separate AeroSpace app**, use its CLI or set `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`. See [examples/README.md](examples/README.md) for configuring `AEROSPACE_CLI` in external scripts.

## Health

**Settings → Health** checks everything in plain language: Accessibility permission, tiling engine status, config file state, display arrangement, Stage Manager, and built-in mouse side buttons. Only genuine issues are counted and surfaced in the panel's problem row (expected states, such as having no config file yet, stay informational). Technical values live under **Details**.

- **Display arrangement:** AeroSpace hides ordinary desktop windows just outside a bottom corner of their monitor, so each display needs a free bottom-left or bottom-right corner ([upstream guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)). If another display blocks both bottom corners, Health names the monitor and the smallest adjustment that frees a corner.
- **Mouse side buttons:** Shows whether the built-in mouse listener is active, paused, or turned off, with a one-click jump to **Settings → Shortcuts**.

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

## Check for updates

Open **Settings → General → About → Check for updates** or choose **Check for updates…** in the main window's status bar **⋯** menu. **Check for updates automatically** is on by default. It quietly checks [GitHub Releases](https://github.com/cliecy/WorkspaceMenu/releases) at most once every 24 hours, starting about 15 seconds after launch. Disable it in About to check only on demand. Requests include the app version and send no telemetry.

When a stable update is available, look for the version beside **General** in the sidebar, in the status bar **⋯** menu or in the panel's top row. **Release notes** opens GitHub. **Download ZIP** opens the universal archive or the release page if the archive is missing. WorkspaceMenu checks that links point to this project’s GitHub releases. You download, verify the SHA-256 checksum and install the update yourself.

## Quit or uninstall

Click **Quit** in the panel, or press **`⌘Q`** in the panel or main window. Built-in tiling stops and all managed windows return into view (Stage Manager is restored if WorkspaceMenu turned it off). With a **Separate AeroSpace app**, AeroSpace keeps running unless you choose **Quit AeroSpace…** in **Settings → General** and confirm.

To uninstall, [undo any optional shortcuts](examples/README.md#undo--恢复) and move `WorkspaceMenu.app` to the Trash. Keep your `aerospace.toml` if you still use standalone AeroSpace.

## Guides & documentation

| Guide | Description |
| --- | --- |
| **[User Manual](docs/manual.md)** ([简体中文](docs/manual.zh-CN.md)) | Complete handbook: Keep layout and shortcut matrix, Moom-style drag-to-snap, custom `layouts.json` cookbook, multi-display fallback playbook, app rules, CLI, and FAQ |
| **[Getting Started Guide](docs/getting-started.md)** ([简体中文](docs/getting-started.zh-CN.md)) | Step-by-step onboarding from first launch to multi-display layouts, app rules, shortcuts, and troubleshooting |
| **[Layouts](docs/window-modes.md)** ([简体中文](docs/window-modes.md#简体中文)) | Deep dive into Keep layout, the layout list, snapping, custom `layouts.json`, upgrading from the three behaviours, Stage Manager, and CLI commands |
| **[Optional Scripts & Example Config](examples/README.md)** | Example `aerospace.toml`, `workspace.sh`, and searchable HTML cheatsheet |
| **[Move Menu Bar Item Closer to the Clock](docs/position.md)** | `⌘`-drag tips and macOS 27 position helper script |
| **[Two-App Menu Bar Handoff Patch](integrations/README.md)** | Optional patch if compiling a separate AeroSpace build |
| **[Contributing & Local Tests](CONTRIBUTING.md)** | Build commands, local signing, verification checklist, and architecture notes |

## Credits

WorkspaceMenu is an independent [MIT-licensed project](LICENSE). Its embedded tiling engine and CLI build on Nikita Bobko's [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) with changes from [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411). See the [AeroSpace MIT license](Vendor/AeroSpace/LICENSE.txt), [third-party notices](Vendor/AeroSpace/legal/third-party-license/), and [integration notes](Vendor/AeroSpace/UPSTREAM.md).
