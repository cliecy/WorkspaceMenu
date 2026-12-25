# Getting Started with WorkspaceMenu

[简体中文](getting-started.zh-CN.md) · [README](../README.md) · [Full User Manual](manual.md) · [Layouts](window-modes.md)

This guide walks you from first launch to a comfortable daily setup — whether you are trying macOS window tiling for the first time, switching between multiple monitors, or bringing over an existing AeroSpace configuration.

[Install WorkspaceMenu](install.md) on macOS 15.4 or later with Apple silicon. On an older macOS or an Intel Mac, use [version 2](https://github.com/cliecy/WorkspaceMenu/releases?q=v2), the last one for these Macs. Use `brew install --cask cliecy/tap/workspacemenu` for automatic checksum verification. For manual downloads verify the ZIP against its SHA-256 file before extracting it. For an unverified developer warning on a trusted download, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**. Stop if the checksum fails or macOS reports damage or malware.

---

## Before you start: choose your engine

WorkspaceMenu supports two engines, selectable anytime under **Settings → General → Tiling engine**:

| Engine | Best for | What is available |
| --- | --- | --- |
| **Built-in tiling** *(default)* | Most users — no separate AeroSpace app needed | Everything: menu bar, panel, main window, per-workspace **Keep layout**, layouts and snapping, custom layouts, display pinning, app rules, and shortcuts. |
| **Separate AeroSpace app** | Users already running AeroSpace 0.22.1-Beta (or a custom AeroSpace build) | Menu bar, panel, main window, display pinning, spacing, app rules, workspace shortcuts, and the panel shortcut. Keep layout, layouts, and their shortcuts require built-in tiling. |

- If a separate AeroSpace app is **already running** when you open WorkspaceMenu, WorkspaceMenu attaches to it automatically for that launch.
- If you already have `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`, review its `after-startup-command` entries before launching with built-in tiling — those commands run shell scripts on your Mac.

---

## Step 1: Complete the first-launch setup card

On your first launch, WorkspaceMenu opens its main window with the **Set up WorkspaceMenu** card at the top. Each step ticks itself off automatically as you finish it:

New to WorkspaceMenu? With no existing `aerospace.toml`, a fresh install keeps layouts by default: once you grant access, the windows of the current desktop tile into **Follow screen** (*Main and stack* on landscape displays, *Main on top* on portrait ones). With an existing config it keeps layouts with **Free tiling**, so your config's tree settings apply. Upgrades convert the former window behaviours (see [Upgrading](window-modes.md#upgrading-from-the-three-window-behaviours)).

1. **Choose how windows start.** **Keep layout in all workspaces** is on, and the card says windows tile as soon as access is granted. Turn it off to leave windows where they are; you can turn it on for single workspaces later.
2. **Allow Accessibility.** Click **Open Accessibility Settings** to request access and enable WorkspaceMenu in **System Settings → Privacy & Security → Accessibility**. From macOS 27 the button is **Open Privacy Settings**, and macOS 27.0 to 27.2 calls the list **Device Control and Data Access**. On macOS 27.3 and later the permission is **System & App Protection Override**: click **+** below the list and pick WorkspaceMenu. If it isn't offered, choose **Choose App…**, drag the WorkspaceMenu icon from the small window that appears into the app picker and click **Add**. Then choose **Override System Protections** and confirm each item. Tiling needs every app's windows, so **Choose Apps** is not enough. macOS 27.3 also shows an indicator in the menu bar while apps use this permission. A window manager uses it nearly all the time, so it is normal to see WorkspaceMenu there. With Keep layout off, granting access leaves existing windows in place.
3. **Switch and come back.** Use the keys shown in setup or the trial buttons. With the starter configuration, press `⌥2` (Option + 2) from workspace 1, then `⌥1` to return. Choose **Done** when ready, or **Set up later** to resume from **Quick guide → Open setup guide**.

The separate AeroSpace app handles its own permissions. WorkspaceMenu still needs Accessibility for mouse buttons.

**Recommended right after setup:** Open **Settings → General** and turn on **Open WorkspaceMenu when you log in**.

> **Rebuilding from source?** macOS ties Accessibility permission to an app's code signature. Run `./scripts/local-signing.sh` once from the repository root to create a local `"WorkspaceMenu Local Signing"` certificate in your login keychain so future rebuilds can usually retain permission.

---

## Step 2: Learn the two surfaces

WorkspaceMenu has just **two surfaces**, designed so everyday controls stay one click away while advanced tools stay neatly organized:

### 1. Menu bar & Panel (see everything, adjust the current workspace)

In the **menu bar**, displays appear in physical left-to-right desk order, separated by a thin line:

- **Filled tab** — The focused workspace.
- **Outlined number** — Visible on another display.
- **Plain number** — Occupied workspace on that display.
- **Faint number** — Empty workspace (shown only if **Show empty workspaces** is enabled under **Settings → Menu bar**).
- **Dimmed strip** — Paused or connecting. **⚠ at the end** — Something needs you.

Each workspace with windows also shows up to two app icons by default, stacked with the app you last used there on top, then "+n" (Settings → Menu bar: off, 1, 2 or 3). How to interact with it:

- **Click anywhere on the strip** (left or right click) to open the panel on that display. The panel starts with the workspace shown on that display; **Settings → Menu bar → Clicking the menu bar selects** can make it the workspace you click instead.
- The menu bar never switches workspaces; use your shortcuts or mouse buttons for that.
- WorkspaceMenu keeps the icon count you choose. If the strip disappears, try switching to Finder. When the strip is visible, hold `⌘` and [drag it toward the clock](position.md). Hover over a number for the full workspace name.

Inside the **Panel** (no menus):

- A row at the top appears **only when something needs you**: permission, engine, paused (with **Resume**), a Health issue, or an available update.
- An **overview** of your displays where they really are. **Click a workspace** to inspect its windows in the panel. All displays keep their current workspaces. Scroll to see more windows. Arrow keys, digits `1–9`/`0` or a first letter pick; `Return` or `Esc` closes the panel.
- In the overview, a small lock on a workspace means it keeps its layout.
- Below it, the selected workspace: the **Keep layout** switch with the **All workspaces** controls (**Keep layout in all**, **Keep none**, **Use this layout**, **Restore previous**), layout thumbnails (Free tiling appears while Keep layout is on; **Custom…** opens Layouts), the direction line with its button (**Change to stacked**, **Follow the screen again**; like `⌥\`), and its windows as cards (right-click one to float it, return it or always open its app here).
- **Drag a workspace onto another display** to keep it there; **drag a window's card onto another workspace** to move that window.
- **Pause tiling**, **Settings** and **Quit** sit at the bottom.

### 2. Main window (overview & all settings)

Click **Settings** in the panel (or press **`⌘,`**) to open the main window:

- **Sidebar:**
  - Press **`⌘F`** to search workspaces, open apps, and settings (search matches common synonyms in both English and Chinese, such as `gap` / `间距`, `PiP` / `画中画`, `focus` / `聚焦`, `display` / `显示器`).
  - Switch between **All displays (`⌘0`)**, individual connected displays, unplugged displays that keep pinned workspaces, and all 10 **Settings** pages (including the interactive **Quick guide (`⌘/`)**).
- **Workspaces map & Inspector:**
  - **Single-click** any desktop workspace tile (or compact empty pill, or a not-running workspace) to inspect and configure it in the right-hand **Inspector** (`⌥⌘I`).
  - **Double-click**, press **`Return`**, or click the hover **Go** button to switch to it.
  - **Drag** any desktop workspace onto another display card (or onto the **Any display** zone) to change where it opens.
- Settings apply immediately. Reversible changes offer **Undo (`⌘Z`)**.

### macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. A workspace that keeps its layout tiles eligible windows; otherwise restored sizes stay on screen. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

---

## Step 3: Pick layouts and Keep layout

Every workspace has one switch, **Keep layout**, and one list of layouts.

1. **Snapping works everywhere.** Drag a window to a screen edge or corner to snap it into the workspace's layout (with a live preview), or **hold `⌥` while dragging** to show every slot and drop into any of them. Turn it off with **Settings → Window behaviour → Snap windows while dragging**.
2. **Keep layout on** tiles the workspace and keeps the layout's shape: new windows take their slot without jumping (in *Main and stack* they join the end of the stack), the others fill the gap when one closes, resizing a window moves its neighbours and your proportions are kept, dragging a window onto another swaps them, and apps that move their own window are pulled back.
3. **Keep layout off** leaves windows where you put them. Pick a layout to arrange them once, and click **↶ Undo last arrangement** (or press **`⌘Z`** / **`⌃⌥Z`**) to step back through up to 20 previous frames. New windows are not snapped automatically; turn Keep layout on for that.

Turn Keep layout on or off from the panel, the Inspector or `⌃⌥M`. Change every workspace at once with **Keep layout in all**, **Keep none**, **Use this layout** or `⌃⌥⇧M`. **Settings → Window behaviour** holds **Keep layout in all**, **Keep none** and **Restore previous**, **Snap windows while dragging**, **Free tiling options** and spacing. See [Layouts and Keep layout](window-modes.md) for how upgrades map the former Manual, Arrange by layout and Auto-tile.

### One workspace or all of them

- Each workspace has only its own state: Keep layout on or off, and a layout. The last thing you did applies.
- A change in the panel, inspector, context menu, the direction button, shortcut or CLI changes only that workspace.
- **Keep layout in all**, **Keep none** and **Use this layout** change every workspace and stay that way, also after a restart. Workspaces you haven't used yet start the same way.
- **Restore previous** puts every workspace back as it was before the last change to all, including workspaces you changed one by one since. **Reset workspace…** (in the inspector footer or right-click menu) clears one workspace's Keep layout, layout, and display pin at once.

### The layout list

- **Layouts:** **Free tiling** (stock AeroSpace: the tree splits wherever windows open; only with Keep layout on), **Main window**, **Even split**, **Grid**, **Centered main** and **Scrolling** (windows line up in one long row and scroll sideways; only with Keep layout on), plus **More** with *Maximize all*, *Cascade* and your custom layouts. Except for Free tiling and Scrolling, each runs side by side on landscape displays and stacked on portrait ones, and turns when a workspace moves to a display of the other shape. **Change to stacked** (or side by side) fixes the other direction; **Follow the screen again** goes back. New installs start with Main window.
- *Cascade* and custom layouts that can't be cut into tiles can only be arranged once, so they are dimmed while Keep layout is on.
- `arrange promote` makes the focused window the main one (no default shortcut). `join-with` and `split` in a shaped layout switch the workspace to Free tiling, with Undo.
- **The direction button / `⌥\` flips the direction** with Keep layout on or off: *Columns* ⇄ *Rows*, *Main and stack* ⇄ *Main on top*; *Grid* turns between more columns and more rows and *Centered main* moves its other windows from left and right to above and below. The choice is saved for that workspace. Until you pick one, *Grid* and *Centered main* follow the screen (side by side on landscape, stacked on portrait). *Maximize all*, *Cascade*, custom layouts and Free tiling have no direction.

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. If a workspace is hidden, switch back to it to undo. The undo step stays available. If all its windows have closed, undo leaves the current layout choice intact.

### Save your own layouts

Open **Settings → Layouts**:

- **Capture a live arrangement:** Arrange your windows by hand on a workspace with Keep layout off, then click **Save current arrangement…** and give it a name. WorkspaceMenu's own windows are never captured.
- **Create a proportional column layout:** Under **New column layout**, enter a name and colon-separated weights such as `1:2:1` (1–12 numbers) with a live thumbnail preview.
- **Edit JSON directly:** Expand **More options** to open `~/Library/Application Support/WorkspaceMenu/layouts.json`. Changes reload automatically while the Layouts page is open.

### Stage Manager cooperation

If you keep Stage Manager off, you can skip this section. WorkspaceMenu leaves it off.

macOS Stage Manager is a system-wide toggle that conflicts with tiled layouts. By default (**Settings → General → Turn off Stage Manager while a workspace tiles**), WorkspaceMenu turns Stage Manager off whenever *any visible desktop workspace on any display* keeps its layout, and restores your setting when none does, when you pause tiling, or when you quit. New installs keep layouts by default, so Stage Manager turns off as soon as tiling starts; turn this off under **Settings → General**.

For deep technical details and CLI usage, see [Layouts and Keep layout](window-modes.md).

---

## Step 4: Pin workspaces to displays (multi-display & laptop workflow)

If you use external monitors — or carry your MacBook between home and work — you can tell each workspace which display it prefers, with automatic fallbacks when monitors are unplugged.

1. **Quick drag-to-pin:** Open the **Workspaces** page or **Settings → Displays** and drag a workspace pill onto any display card.
2. **Ordered fallback chains:** In the **Inspector** or **Settings → Displays → Where each workspace opens**, pick **Several, in order…** to build a priority list — for example:
   > *Workspace 1 opens on EV3895, then LG ULTRAFINE (2), then Main display.*
3. **Safe choices when dragging:**
   - Dropping an unpinned workspace onto a display applies immediately.
   - Dropping a workspace already pinned to one connected display asks **Replace** or **Add as a fallback**.
   - Dropping a workspace that already lists multiple displays, or whose preferred display is currently unplugged, asks **Add as a fallback**, **Make `<display>` the first choice**, or **Only `<display>`** — so pinning at the office never erases your home monitor.
   - Dropping onto the **Any display** zone removes display pins (asking first if multiple or unplugged entries exist).
4. **Reading fallback indicators:**
   - A **pin (`📌`)** means the workspace is pinned to its current display. The lock at the bottom of a workspace means it keeps its layout, as in the panel.
   - A **fallback arrow (`↳`)** means its first-choice display is unplugged, so it is temporarily open on a fallback display (hover to see the full priority chain).
   - **Dashed unplugged display cards** group the workspaces that go back to that display when it is connected.

> **Tip for identical monitor models:** macOS numbers identical monitors such as `DELL U2723QE (1)` and `DELL U2723QE (2)`, and those numbers can swap after replugging. Add the other display (or **Main display**) as a fallback in **Try in order** so workspaces always land cleanly.

---

## Step 5: Leave a window out — or create an App rule

Some windows (Picture-in-Picture players, floating utilities, Steam overlays, login popups) should never be tiled.

### One-off for the current window

1. Focus the window.
2. Press the **Float / Return to layout** shortcut (`⌥T` in the starter config).
   - With **Keep layout on**, the window floats in place.
   - With **Keep layout off**, snapping and future layouts skip it.
3. Press it again later to bring it back.

### Make it permanent in one click

Right after you leave a window out, the feedback bar offers two buttons for 10 seconds:

- **Windows like this one** — Floats only windows of that app whose title contains this window's title (for example, Safari's *Picture in Picture* without floating every Safari browser window).
- **Every `<App>` window** — Floats all windows of that app.
- To refine the title text or action, use **Settings → App rules**.

### Managing all rules in Settings → App rules

- Add rules for a specific app (running apps or **Choose app…**) or **Any app** (matches windows of every app by title — for example, title contains `"picture"` matches both *Picture in Picture* and *Picture-in-Picture*, ignoring case).
- Choose **Only some windows** and use **Pick from open windows** to grab an exact window title without typing.
- Pick **Always float (never arranged)**, **Always tile**, or **Always open on workspace…**, and leave **Apply to open windows now** checked to apply immediately.
- Rules run top to bottom, and new rules are inserted at the top. If an earlier rule already catches the same windows, WorkspaceMenu warns you and offers **Move above it**.
- Check **Suggested** at the bottom of the page for the last three windows you stopped arranging during this session.

---

## Step 6: Set up keyboard shortcuts (and optional mouse buttons)

### Built-in AeroSpace shortcuts (default config)

With built-in tiling and no user config, the [starter template](../WorkspaceMenu/default-config.toml) supplies nine persistent workspaces and eight-point gaps. No file is written until you edit a config-backed setting or explicitly create a config.

| Keys | Action |
| --- | --- |
| `⌥1`–`⌥9` | Switch workspaces |
| `⌥⇧1`–`⌥⇧9` | Move the focused window and follow it |
| `⌥H` / `⌥J` / `⌥K` / `⌥L` | Focus window left / down / up / right |
| `⌥⇧H` / `⌥⇧J` / `⌥⇧K` / `⌥⇧L` | Move left / down / up / right (swap slots in a kept layout) |
| `⌃⌥H` / `⌃⌥J` / `⌃⌥K` / `⌃⌥L` | Join with the window on the left / below / above / on the right; in the Scrolling layout, left and right stack it onto that column |
| `⌥Tab` | Last used workspace |
| `⌥F` / `⌥T` | Maximize or restore / toggle floating or inclusion in layouts |
| `⌥/` / `⌥\` | Next layout / flip the direction (side by side ⇄ stacked), with Keep layout on or off |
| `⌥-` / `⌥=` | Shrink / grow the focused window |
| `⌥⇧;` | Enter service mode. `Esc` reloads, `R` flattens the tree, `F` toggles floating. Each returns to main mode. |

### Recording shortcuts in WorkspaceMenu

Open **Settings → Shortcuts**:

1. **Workspaces.** The starter template already assigns `⌥1–9`. **Fill ⌥1–⌥9** only fills gaps and is disabled when no eligible keys are free. You can also record a shortcut for an unbound action.
   - Bindings already defined in your `aerospace.toml` show inline as **From config file** and always keep priority; if you try to record a key used by your config, WorkspaceMenu names the exact config binding.
2. **Quick arrange, Keep layout, and Panel (single shortcut set, config first):**
   - **Existing `aerospace.toml` keys are reused directly — never duplicated:** `⌥/` (`layout tiles accordion`) switches to the next layout, `⌥\` (`layout horizontal vertical`) flips the direction (*Columns* ⇄ *Rows*, *Main and stack* ⇄ *Main on top*), previous layout (`arrange prev`) has no default key but can be recorded in Settings → Shortcuts, `⌥T` (`layout floating tiling`) excludes/includes the focused window, `⌥F` maximizes & restores, `⌥H/J/K/L` focuses in 2D space, `⌥⇧H/J/K/L` moves or swaps layout slots (undoable), and `⌥-`/`⌥=` resizes directly.
   - **Defaults only for actions your config doesn't already cover:**
     - `⌃⌥M` — Keep layout on or off for the workspace (shortcuts you recorded for the former behaviour actions keep working)
     - `⌃⌥\` — Arrange now *(skipped if main mode already binds `flatten-workspace-tree` / `balance-sizes`)*
     - `⌃⌥Z` — Undo last arrangement
     - *(Only if your `aerospace.toml` has no layout keys at all, `⌃⌥]` is seeded as a fallback for Next layout. Previous layout has no default key.)*
   - Click **Restore defaults** anytime, or record any combination with `⌘`, `⌥`, or `⌃` (or an F-key). Press `Esc` to cancel or `Delete` to clear. See the full matrix in the **[User Manual](manual.md#2-keep-layout--shortcuts)** or press **`⌘/`** in the app.
   - Tip: Bind **Open the panel** so you can toggle the menu bar panel from anywhere without reaching for the mouse.

### Built-in mouse buttons (no Karabiner needed)

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Workspaces** for Back and Forward or **Forward only** to keep Back in your browser. To set a button yourself, click what it does now: a list with a search opens, with every key of your `aerospace.toml`, every action of WorkspaceMenu, **Last used workspace** and any other keys, such as `⌘C`. **Add a button…** takes any other button of your mouse, also with `⌃`, `⌥` or `⇧` held, and **Hold and move** gives a button four more actions. Under **Trackpad**, below it, swipes and taps with three or four fingers can do the same things. The [manual](manual.md#built-in-mouse-buttons-zero-external-tools) has the details. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required.

Side buttons cycle only occupied numbered desktop workspaces on the pointer’s display, including after upgrading. With fewer than two such workspaces, while paused or offline, or while holding `⌘`, clicks pass through to the app. Last used workspace isn't tied to the pointer's display; until you have switched workspaces once, its click passes through too. The middle button keeps its normal click unless you give it an action.

---

## Step 7: Troubleshoot with Health

### Check for updates

Open **Settings → General → About → Check for updates** or choose **Check for updates…** in the main window's status bar **⋯** menu. When an update is out, the panel shows it in its top row. **Check for updates automatically** is on by default. It quietly checks [GitHub Releases](https://github.com/cliecy/WorkspaceMenu/releases) at most once every 24 hours, starting about 15 seconds after launch. Disable it in About to check only on demand. Requests include the app version and send no telemetry.

When a stable update is available, look for the version beside **General** in the sidebar, in the status bar **⋯** menu or in the panel's top row. **Release notes** opens GitHub. **Download ZIP** downloads the ZIP for your Mac or opens the release page if the ZIP is missing. WorkspaceMenu checks that links point to this project’s GitHub releases. You download, verify the SHA-256 checksum and install the update yourself.

### Diagnostics

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, a **Keep layout** line with counts only, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

Whenever something feels off, open **Settings → Health** (or click the problem row at the top of the panel). Everything is checked automatically and explained in plain language:

| Symptom | Where to check | Fix |
| --- | --- | --- |
| Windows don't tile or move | **Health → Accessibility permission** | Click **Open Accessibility Settings** (**Open Privacy Settings** from macOS 27) and enable **WorkspaceMenu**. On macOS 27.3 and later, follow the small window to add WorkspaceMenu under **System & App Protection Override** with **Override System Protections**. If it is there with **Choose Apps**, remove it with **−** first and add it again. If it is allowed and windows still don't move, restart WorkspaceMenu. If you rebuild from source often, run `./scripts/local-signing.sh` once. |
| Windows from hidden workspaces peek out at a monitor's bottom edge | **Health → Display arrangement** | AeroSpace hides ordinary windows from inactive desktop workspaces just outside a bottom corner of each monitor. Click **Open Displays Settings** and apply the smallest move Health suggests so every display has at least one free bottom corner. |
| Stage Manager stayed on even though tiling is running | **Settings → General → Stage Manager compatibility** or **Health → Stage Manager** | Stage Manager turns off only while *at least one visible desktop workspace* keeps its layout. If no visible desktop workspace does, WorkspaceMenu intentionally keeps your macOS Stage Manager setting. |
| Two config files conflict, or a syntax error blocks saving | **Health → Config file** or **Settings → Advanced** | Keep only one of `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml` (**Show in Finder**), fix syntax errors (**Open in editor**), or click **Restore** on any automatic backup under **Settings → Advanced**. |
| Config was edited in a text editor and hasn't applied | **Health → Config file** or the status bar **⋯** | Click **Load changes** or press **`⌘R`** (**Reload config**). Restart WorkspaceMenu to re-run `after-startup-command`. |
| Mouse side buttons don't switch workspaces | **Health → Mouse side buttons** / **Settings → Shortcuts** | Check that the pointer’s display has at least two eligible targets, **Mouse buttons** is set to **Workspaces**, **Forward only** or a **Custom** choice with Previous or Next workspace, Accessibility permission is granted, and tiling is not paused. Hold `⌘` only when you want normal browser Back/Forward. |

---

## Migrating from standalone AeroSpace

Already using AeroSpace with your own `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`?

1. **Test your config safely first** (parses without running startup scripts):
   ```sh
   "$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config ~/.config/aerospace/aerospace.toml
   ```
2. **Review `after-startup-command`:** If you had an entry that opens `WorkspaceMenu.app` when AeroSpace starts, remove that line before switching to built-in tiling.
3. **Disable standalone AeroSpace auto-launch** (e.g. `start-at-login = false` or macOS Login Items) so the two engines don't race at login.
4. **Quit AeroSpace**, open **WorkspaceMenu → Settings → General → Tiling engine**, choose **Built-in tiling**, and click **Relaunch now**.
5. **Your file stays yours:** WorkspaceMenu rewrites only the exact lines you edit from the UI, preserves all comments and bindings, and stores automatic backups beside the file (accessible under **Settings → Advanced**).

Prefer to keep running standalone AeroSpace? WorkspaceMenu works alongside it automatically; under **Settings → General**, click **Add rule** next to **Keep AeroSpace from tiling WorkspaceMenu's window** so the main window always floats cleanly.

---

## Keyboard reference

### Inside the Panel

| Shortcut | Action |
| --- | --- |
| Arrow keys | View workspace details in the panel |
| `1`–`9`, `0`, `A`–`Z` | Select a workspace in the panel by number or first letter |
| `Return` | Close the panel (it never switches workspaces) |
| `⌘,` | Open **Settings → General** |
| `⌘Z` | Undo last action |
| `⌘Q` | Quit WorkspaceMenu |
| `Esc` | Close the panel |

### Inside the Main Window

| Shortcut | Action |
| --- | --- |
| `⌘F` | Search workspaces, apps, and settings |
| `⌘0` | Go to **All displays** |
| `⌘,` | Go to **Settings → General** |
| `⌘/` | Open **Quick guide & live shortcut cheatsheet** |
| `⌥⌘I` | Show or hide the **Inspector** |
| `⌘R` | Reload config |
| `⌘Z` | Undo last action |
| `⌘W` | Hide the main window (WorkspaceMenu keeps running in the menu bar) |
| `⌘Q` | Quit WorkspaceMenu |
| `Esc` | Step back: cancel inline choice → close Inspector → clear search → hide window |
