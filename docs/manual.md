# WorkspaceMenu User Manual

[简体中文](manual.zh-CN.md) · [README](../README.md) · [Getting Started](getting-started.md) · [Layouts](window-modes.md)

The complete handbook for **WorkspaceMenu** — covering Keep layout, the layout list, conflict-free shortcuts, Moom-style drag-to-snap, custom `layouts.json` recipes, multi-display fallback chains, app rules, CLI automation, and troubleshooting.

> **Tip inside the app:** Press **`⌘/`** anytime in WorkspaceMenu's main window (or open **Settings → Quick guide** from the menu bar panel) to open the interactive **Quick guide** with a live status checklist, drag-to-snap diagram, and your personal shortcut cheatsheet.

[Install WorkspaceMenu](install.md) on macOS 15.4 or later with Apple silicon. On an older macOS or an Intel Mac, use [version 2](https://github.com/cliecy/WorkspaceMenu/releases?q=v2), the last one for these Macs. Verify the ZIP against its SHA-256 file before extracting it. For an unverified developer warning on a trusted download, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**. Stop if the checksum fails or macOS reports damage or malware.

New to WorkspaceMenu? With no existing `aerospace.toml`, a fresh install keeps layouts by default: once you grant access, the windows of the current desktop tile into **Follow screen**. With an existing config it keeps layouts with **Free tiling**, so your config's tree settings apply. Upgrades convert the former window behaviours (see [Upgrading](window-modes.md#upgrading-from-the-three-window-behaviours)).

1. **Choose how windows start.** **Keep layout in all workspaces** is on, and the card says windows tile as soon as access is granted. Turn it off to leave windows where they are; you can turn it on for single workspaces later.
2. **Allow Accessibility.** Click **Open Accessibility Settings** to request access and enable WorkspaceMenu in **System Settings → Privacy & Security → Accessibility**. From macOS 27 the button is **Open Privacy Settings**, and macOS 27.0 to 27.2 calls the list **Device Control and Data Access**. On macOS 27.3 and later the permission is **System & App Protection Override**: click **+** below the list and pick WorkspaceMenu. If it isn't offered, choose **Choose App…**, drag the WorkspaceMenu icon from the small window that appears into the app picker and click **Add**. Then choose **Override System Protections** and confirm each item. Tiling needs every app's windows, so **Choose Apps** is not enough. macOS 27.3 also shows an indicator in the menu bar while apps use this permission. A window manager uses it nearly all the time, so it is normal to see WorkspaceMenu there. With Keep layout off, granting access leaves existing windows in place.
3. **Switch and come back.** Use the keys shown in setup or the trial buttons. With the starter configuration, press `⌥2` (Option + 2) from workspace 1, then `⌥1` to return. Choose **Done** when ready, or **Set up later** to resume from **Quick guide → Open setup guide**.

---

## Table of Contents

1. [Core Concepts & Surfaces](#1-core-concepts--surfaces)
2. [Keep Layout & Shortcuts](#2-keep-layout--shortcuts)
3. [Drag-to-Snap & Layouts](#3-drag-to-snap--layouts)
4. [Custom `layouts.json` Cookbook](#4-custom-layoutsjson-cookbook)
5. [Conflict-Free Shortcut Guide](#5-conflict-free-shortcut-guide)
6. [Multi-Display & Commuter Playbook](#6-multi-display--commuter-playbook)
7. [App Rules Cookbook](#7-app-rules-cookbook)
8. [Configuration Safety, Backups & CLI Automation](#8-configuration-safety-backups--cli-automation)
9. [Troubleshooting & FAQ](#9-troubleshooting--faq)

---

## 1. Core Concepts & Surfaces

WorkspaceMenu combines an embedded AeroSpace tiling engine, a native macOS menu bar workspace strip, a quick popover panel, and a unified settings window into one app.

### Built-in tiling vs. Separate AeroSpace app

| Capability | Built-in tiling *(default)* | Separate AeroSpace app |
| --- | --- | --- |
| Menu bar workspace strip & panel | Yes | Yes |
| Multi-display workspace pinning & fallback chains | Yes | Yes |
| Window gaps, Free tiling options & App rules editor | Yes | Yes |
| Global workspace shortcuts (`⌥1–⌥9`) & Open panel | Yes | Yes |
| Per-workspace Keep layout & layouts | Yes | No |
| Moom-style drag-to-snap | Yes | No |
| Custom `layouts.json` & 20-step layout Undo | Yes | No |
| Automatic Stage Manager cooperation | Yes | No |
| Collect native fullscreen windows on a desktop | Yes | No |
| GitHub update checks | Yes | Yes |
| Accessibility permission for WorkspaceMenu | Required | Required only for built-in mouse buttons, trackpad gestures and showing shortcuts while holding `⌥` |

If AeroSpace is already running when WorkspaceMenu launches, WorkspaceMenu attaches to it for that launch. Starting standalone AeroSpace while built-in tiling is active causes WorkspaceMenu to quit. Switch engines anytime under **Settings → General → Tiling engine** and click **Relaunch now**.

### Menu bar strip anatomy

Displays appear in physical left-to-right desk order, separated by a thin line. Each workspace with windows shows its number and up to two app icons by default, stacked with the app you last used there on top, then "+n" (drawn as `◧` below):

```text
(1◧◧+1)  2◧   3◧◧  │  [4◧]  5◧   6◧   ⚠
│        │         │   │                └─ Only when something needs you: click for the panel
│        │         │   └─ Outlined = visible on another display
│        │         └─ Divider between displays
│        └─ Plain = has windows
└─ Filled tab = focused workspace
```

The whole strip dims while tiling is paused or still connecting.

- **Click anywhere on the strip** (left or right click) to open the panel on that display, under the menu bar you clicked. The panel starts with the workspace shown on that display; **Settings → Menu bar → Clicking the menu bar selects** can make it the workspace you click instead. The menu bar never switches workspaces: use your shortcuts or mouse buttons for that.
- **Width:** Every number and every icon is the same width, so the width depends only on which workspaces show and how many apps each has, up to the icon count you chose; more windows of the same app, or more apps than the cap (they become "+n"), never change it. Names show up to 2 characters (hover for the full name).
- WorkspaceMenu keeps the icon count you choose. If the strip disappears, try switching to Finder. When the strip is visible, hold `⌘` and drag it toward the clock. Hover over a number for the full workspace name.
- **Settings → Menu bar:** preview, **App icons** (off, 1, 2 or 3 per workspace), **Show empty workspaces**, **Show only the current workspace**, **Clicking the menu bar selects** (this display's workspace, or the one you click).

### Panel and main window

1. **Panel** (click the strip): a problem row that appears only when something needs you (permission, engine, paused, a Health issue); an overview of your displays drawn where they really are, each workspace a chip with app icons and a small lock when it keeps its layout; the selected workspace with its **Keep layout** switch (**All workspaces:** **Keep layout in all**, **Keep none**, **Use this layout**, **Restore previous**), layout thumbnails (Free tiling appears while Keep layout is on; **Custom…** opens Layouts), the direction line with its button (**Change to stacked**, **Follow the screen again**) and its windows; a feedback line with **Undo** right after an action; and **Pause tiling**, **Settings** and **Quit**. It has no menus, and nothing in it switches workspaces or moves focus.
   - **Click a chip** to inspect its windows and settings in the panel. Every display keeps its current workspace. `↑`/`↓`/`←`/`→`, digits `1–9`/`0` or a first letter select a workspace in the panel; `Return` or `Esc` closes the panel.
   - The workspace's windows are cards; scroll to see all of them when there are many. Clicking a card leaves the window inactive. Right-click a card to float it or return it to the layout (with the shortcut shown) or to always open that app on this workspace (an app rule); VoiceOver offers the same actions. In a workspace that keeps its layout, a window you floated is marked **Floating**, and a line under the layouts names it (or counts several) with **Return** (**Return all**). **Show window pictures…** (off by default) also shows what is in each window. macOS asks for Screen Recording when you turn it on, and System Settings opens with the same small helper as for Accessibility: turn WorkspaceMenu on, or add it with + by dragging the helper's icon into the window that opens. Each opening of the panel takes one picture of each window in the workspace you look at (up to 24); pictures stay in memory and are dropped when the panel closes. You can also change it in **Settings → Menu bar**.
   - **Drag a workspace onto another display** to keep it there (that display first, the others as fallbacks); **drag a window's card onto another workspace** to move that window.
2. **Main window** (**Settings** or `⌘,` in the panel): Multi-display map, right-hand **Inspector (`⌥⌘I`)**, and all 10 **Settings** pages (**General**, **Menu bar**, **Window behaviour**, **Displays**, **Layouts**, **App rules**, **Shortcuts**, **Health**, **Advanced**, **Quick guide**). Keep layout and layout per workspace, display pin details, rules, config reload and updates live here.
3. Settings apply immediately. Reversible changes offer **Undo (`⌘Z`)**.
4. **Language · 语言** (**Settings → General**, first row): **Follow system** (default), **English** or **简体中文**. Each choice is written in its own language and the label carries both, so you can find yours even when you can't read the current interface. The panel, menu bar tooltips, Settings, Quick guide and the setup card switch at once, with no relaunch. Follow system uses Chinese when your first preferred macOS language is Chinese (Simplified or Traditional; both get the Simplified text) and English otherwise. If you can't reach Settings, `defaults write local.cliecy.WorkspaceMenu workspaceMenu.language en` (or `zh-Hans`) sets the same option before WorkspaceMenu starts.
5. **Switching workspaces** (**Settings → General**): **Slide** moves the old windows out and the new ones in, up for a later workspace and down for an earlier one; a window that is on both stays where it is. It takes pictures of the windows on all your workspaces and renews them while you work, so it needs Screen Recording. The pictures stay in memory, and macOS shows its small dot by the clock. **Soft** blurs the display for a moment while its windows change, and needs no permission. If you have allowed Screen Recording, Soft also uses pictures, only in the Scrolling layout and only in memory: of the row, as long as it is in view and a trackpad gesture is set to move it; of a column that macOS can't draw beside the other display; and, when three fingers come down to move the row, of everything that display shows, until the gesture is over. Without the permission the windows themselves move. **Instant** changes them at once, without an animation, as before 3.0. Until you choose, it is Soft, also after an update and when macOS already allows Screen Recording. WorkspaceMenu never asks for the permission by itself. If you choose Slide without it, a line below offers to open the right pane in System Settings. With Reduce Motion or Low Power Mode on, Slide switches softly, and with Reduce Transparency there is no blur. In the Scrolling layout the choice also says how the row moves to another column: Slide moves pictures, Soft moves the windows themselves, and Instant, or Reduce Motion, puts them there at once.

#### Side by side ⇄ stacked

The button on the direction line (**Change to stacked**, **Change to side by side** or **Follow the screen again**, saying what the press does) works like `⌥\`, with Keep layout on or off:

- Swaps *Columns* ⇄ *Rows* (Even split) and *Main and stack* ⇄ *Main on top* (Main window) and saves the layout for that workspace. With Keep layout on the workspace keeps the new shape; with it off the windows are arranged once.
- *Grid* switches between more columns than rows, filled row by row, and more rows than columns, filled column by column (5 windows: 3 columns × 2 rows ⇄ 2 columns × 3 rows; with a square grid such as 4 windows only the filling order changes). *Centered main* switches between the other windows on the left and right and above and below, which suits portrait displays. Both keep their layout and save the direction for that workspace; their thumbnails show the current direction. - Every layout with a direction follows the screen until you flip it: side by side on landscape, stacked on portrait. A flip fixes the other direction; flipping back to the direction the screen gives follows the screen again. The line under the layouts says which it is. Commands that name a direction (`arrange columns`, `layout h_tiles`, …) keep it fixed, as before. Switching between layouts that are fixed keeps the workspace's direction.
- Layouts with no direction (*Maximize all*, *Cascade*, custom layouts, Free tiling) show the button dimmed, and `⌥\` does nothing there.
- **Separate AeroSpace app:** runs `layout horizontal vertical` on the focused window's container.
- From the CLI: `aerospace arrange flip`.

### Where each setting is stored

Every settings card displays a small icon showing where its values live:

- **Saved by WorkspaceMenu (`UserDefaults` & Application Support):** Menu bar style, mouse cycling, automatic update checks, per-workspace Keep layout and layouts (and the proportions you set while a layout is kept), the drag-to-snap toggle, WorkspaceMenu global shortcuts, Stage Manager toggle, `~/Library/Application Support/WorkspaceMenu/layouts.json`, and `window-workspaces.json` next to it (which workspace each window is on, so a relaunch can put windows back).
- **Saved in `aerospace.toml`:** Display pins (`[workspace-to-monitor-force-assignment]`), Free tiling default shape/direction, inner/outer gaps, App rules (`[[on-window-detected]]`), and your `aerospace.toml` key bindings.

### macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. A workspace that keeps its layout tiles eligible windows; otherwise restored sizes stay on screen. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- A window that comes back from native fullscreen, from the Dock or with its hidden app (`⌘H`) goes back to its own place: the same column or stack and the same share of the space, maximized or floating as before, also after a relaunch of WorkspaceMenu. If other windows were opened, closed or rearranged meanwhile, it goes back to the ones it was with. From the Dock a window comes to the workspace in front; if that is not its own, it joins the windows there.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

---

## 2. Keep Layout & Shortcuts

Every workspace can snap windows, and each has one switch, **Keep layout**. Change every workspace at once with **Keep layout in all**, **Keep none**, **Use this layout** or `⌃⌥⇧M`, and go back with **Restore previous**. **Settings → Window behaviour** also holds **Snap windows while dragging**, **Free tiling options** and spacing. See [Layouts and Keep layout](window-modes.md) for the full rules.

| Keep layout | Good for | Core feel |
| --- | --- | --- |
| **On** | Coding, terminals, writing, browsers | The workspace tiles and stays in the layout's shape: new windows take their slot, the others fill the gap when one closes, resizing moves neighbours and your proportions are kept, and apps that move their own window are pulled back. |
| **Off** | Design (Figma/Sketch), video editing, Moom-style desks | Windows stay where you put them. Drag to snap, or pick a layout to arrange once, with up to 20 steps of Undo. New windows are not snapped automatically. |

The layout list is the same in both states, plus **Free tiling** (stock AeroSpace tree) while Keep layout is on. `arrange promote` makes the focused window the main one. `join-with` and `split` in a shaped layout switch the workspace to Free tiling, with **Undo**.

### Complete shortcut matrix (zero contradictions)

The table shows the bundled keys unless marked custom. Your own `aerospace.toml` bindings take priority. The same command adapts to each workspace. In **Free tiling** every command behaves as in stock AeroSpace.

| AeroSpace command (example key) | Keep layout **off** | Keep layout **on** (shaped layout) |
| --- | --- | --- |
| `fullscreen` (`⌥F`) | **Maximizes & restores** focused window to its exact pre-fullscreen frame | Fills screen & restores the tile cleanly |
| `focus left/down/up/right` (`⌥H/J/K/L`) | **True 2D spatial focus** across floating windows & crosses monitors | Moves focus across the tiling tree |
| `move left/down/up/right` (`⌥⇧H/J/K/L`) & `swap` | **Moves or swaps** the focused window with the adjacent layout slot (undoable with `⌃⌥Z`) | **Swaps** the focused window with the window in the adjacent slot; the shape stays |
| `resize smart / width / height` (`⌥-` / `⌥=`) | **Directly resizes** the focused window inside monitor bounds | Resizes the tile; neighbours follow and the proportion is kept |
| `layout tiles …` (`⌥/`) | **Next layout**, arranged once | **Next layout**, kept |
| `layout horizontal vertical` (`⌥\`) | Flips the direction (*Columns* ⇄ *Rows*, *Main and stack* ⇄ *Main on top*, *Grid* and *Centered main* in place), like the direction button | Same, and the workspace keeps the flipped layout |
| other single `layout …` keys; `arrange prev` (no default key) | **Previous layout** | **Previous layout** |
| `layout floating tiling` (`⌥T`) | **Float / Return to layout:** leaves the focused window out of snapping and layouts, or lets it join them again | **Float / Return to layout:** floats the focused window, or returns it to the layout |
| `flatten-workspace-tree` (`⌥⇧; → R`) / `balance-sizes` | **Re-arranges** workspace immediately to its chosen layout | Restores the layout's shape / evens out the proportions |
| `join-with`, `split` | — | Switch the workspace to **Free tiling** (with Undo) |
| `macos-native-fullscreen` (custom binding) | macOS native fullscreen | macOS native fullscreen space |

At the edge of a display, `focus` and `move` go on to the next one, with Keep layout on or off; see [Direction keys and several displays](#direction-keys-and-several-displays).

> **Why `⌥F` works cleanly everywhere:** On floating windows (Keep layout off, or windows you floated yourself), `fullscreen` remembers your window's exact frame before expanding it to the screen bounds (respecting outer gaps unless `--no-outer-gaps` is passed). Pressing `⌥F` a second time restores the saved frame. If you manually drag or resize the maximized window away, the next `⌥F` maximizes cleanly from its new position instead of jumping back to an outdated frame.
>
> When a window you maximized this way covers other tiled windows, WorkspaceMenu says so once when you come back to the workspace after more than a minute, or after the screen wakes or is unlocked, and the panel shows a line with **Restore** for as long as it lasts. See [A maximized window that covers others](window-modes.md#float-a-window-or-return-it-to-the-layout).

### One workspace or all of them

- Each workspace has only its own state: Keep layout on or off, and a layout. Changing one workspace changes only that one.
- **Keep layout in all**, **Keep none** and **Use this layout** change every workspace and stay that way, also after a restart. Workspaces you haven't used yet start the same way. `⌃⌥⇧M` turns Keep layout off everywhere when any workspace keeps its layout, and on everywhere otherwise.
- **Restore previous** puts every workspace back as it was before the last change to all, including workspaces you changed one by one since, with Undo. **Reset workspace…** (in the Inspector or right-click menu) clears one workspace's Keep layout, layout, and display pin together.

### Recommended workflows

- **Start gently.** Click **Keep none**, then turn Keep layout on for one workspace.
- **Moom-style user:** Keep none, with *Columns* or a custom `1:2:1` layout and **Snap windows while dragging** on; keep the layout only on your terminal workspace.
- **Developer desk:** Workspaces `1–3` keep *Main and stack* or *Columns* for IDE + terminal, workspace `4` keeps *Free tiling* for hand-built splits, workspace `5` has Keep layout off for design tools or preview canvases.

---

## 3. Drag-to-Snap & Layouts

Snapping works in every workspace, with Keep layout on or off.

### Drag-to-snap zones

Enable or disable under **Settings → Window behaviour → Snap windows while dragging** (on by default):

```text
┌─────────────────────────────────────────────────────────┐
│ [Top-Left]        Top Edge → Maximize       [Top-Right] │
│ 72pt corner             (20pt)              72pt corner │
├──────────────┬───────────────────────────┬──────────────┤
│              │                           │              │
│  Left Edge   │   Drag normally = free    │  Right Edge  │
│  → Left slot │                           │  → Right slot│
│   (20pt)     │  Hold ⌥ while dragging:   │    (20pt)    │
│              │  reveals ALL numbered     │              │
│              │  slots of active layout   │              │
├──────────────┴───────────────────────────┴──────────────┤
│ [Bottom-Left]        Bottom Edge         [Bottom-Right] │
└─────────────────────────────────────────────────────────┘
```

- **Edge & corner snapping:** Drag any window's titlebar near a screen edge (`20 pt`) or corner (`72 pt`) to preview and snap directly into the matching slot of the workspace's active layout (respecting your AeroSpace inner and outer gaps). Dragging to the top edge maximizes (except on **Rows**, where top snaps to Row 1).
- **Hold `⌥` (Option) while dragging — All-Slots Mode:** Instantly overlays every numbered slot of the workspace's active layout (for example, all 3 columns of a `1:2:1` ultrawide layout, or all slots of a custom `layouts.json` grid). Release the mouse over any slot to drop straight in.
- **Keep layout on:** dropping a window on another window swaps the two; the shape stays.
- **Zero interference with normal mouse actions:** Drag-to-snap activates *only* when the focused window's position moves while its size stays constant — it never triggers during text selection, scrolling, or window edge resizing.
- **Every snap is undoable:** Press **`⌃⌥Z`** (or **`⌘Z`** in the app) to revert to the window's pre-snap frame.

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. If a workspace is hidden, switch back to it to undo. The undo step stays available. If all its windows have closed, undo leaves the current layout choice intact.

### New windows

- **Keep layout on:** a new normal window takes its slot straight away, without appearing elsewhere first. In *Main and stack* and *Main on top* it joins the end of the stack and the main window stays.
- **Keep layout off:** a new window opens where its app puts it. The former **Auto-snap new windows** option is gone; turn Keep layout on for that workspace instead.
- **Dialogs** and windows you floated with **Float / Return to layout** (`⌥T`) are never snapped or tiled into the layout.

### Built-in layouts

| Layout | ID | How slots are arranged |
| --- | --- | --- |
| **Main window** (follows the screen) | `follow-screen` | *Main and stack* on landscape, *Main on top* on portrait |
| **Even split** (follows the screen) | `even-split` | *Columns* on landscape, *Rows* on portrait |
| **Columns** | `columns` | Equal-width vertical columns side by side |
| **Rows** | `rows` | Equal-height horizontal bands stacked top to bottom |
| **Grid** | `grid` | Balanced 2D grid (`2×1`, `2×2`, `3×2`, …); the direction button makes it taller than wide (`2×3`, filled column by column) |
| **Main and stack** | `main-left` | Focused window gets 60% on the left; other windows stack on the right 40% |
| **Main on top** | `main-top` | Focused window gets the top 60%; other windows sit side by side in the bottom 40% |
| **Centered main** | `centered` | Focused window gets center 50%; remaining windows flank left 25% and right 25%, or with the direction button sit above and below |
| **Maximize all** | `maximize` | Every window fills the workspace inside outer gaps |
| **Cascade** | `cascade` | 70%×70% windows stepped diagonally by `32 pt`; can only be arranged once |
| **Free tiling** | `free` | Stock AeroSpace tree that splits wherever windows open; only with Keep layout on |
| **Scrolling** | `scrolling` | Windows line up in one long row and scroll sideways instead of getting narrower; only with Keep layout on |

The panel and Settings show six layouts: **Free tiling**, **Main window** (*Main and stack* / *Main on top*), **Even split** (*Columns* / *Rows*), **Grid**, **Centered main** and **Scrolling**, plus **More** (*Maximize all*, *Cascade*, custom layouts), which opens in place; a workspace that uses one of those shows it in More's place. The ids above all keep working in commands and settings. New installs start every workspace with Main window following the screen.

Every layout except *Cascade* can be kept. Custom layouts can be kept when their slots can be cut into tiles; **Settings → Layouts** marks each one **Can be kept** or **This layout can only be arranged once**, and the ones that can't are dimmed while Keep layout is on. A layout puts windows in the same places whether it is kept or arranged once, apart from app minimum sizes.

> **Why windows stay stable when re-applying a layout:** WorkspaceMenu assigns windows to slots using minimum-movement matching (Hungarian algorithm) rather than arbitrary order, so applying the same layout twice keeps every window in place. Note that some macOS apps enforce minimum widths (for example, Finder refuses to shrink below ~580 pt); with many windows, macOS may constrain those apps slightly wider than their nominal slot.

---

## 4. Custom `layouts.json` Cookbook

All custom layouts live in:

```text
~/Library/Application Support/WorkspaceMenu/layouts.json
```

You can create custom layouts three ways under **Settings → Layouts**:

1. **Save current arrangement…** — Arrange windows by hand on a workspace with Keep layout off, then capture their exact proportions in one click (WorkspaceMenu's own windows are automatically excluded).
2. **New column layout** — Type colon-separated ratios like `1:2:1` or `2:3` (1–12 positive numbers) with live thumbnail preview.
3. **Edit `layouts.json` directly** — Expand **More options → Edit layouts file…**; edits reload live while the Layouts page is open.

### JSON format & rules

- Each entry needs a unique ASCII `id` (cannot contain spaces, start with `-`, or collide with built-in IDs or `arrange` subcommands like `next`, `prev`, `undo`, `apply`, `move-left`).
- Provide **either** `columns` (1–12 positive numbers) **or** `slots` (1–24 rectangles `[x, y, width, height]` in `0…1` coordinates, top-left origin).
- If a workspace has fewer windows than `columns`, the leading columns scale to fill 100% of the width. If there are more windows than slots, extra windows share the last slot stacked vertically.
- If `layouts.json` has a JSON syntax or range error, WorkspaceMenu displays the exact error on **Settings → Layouts** and refuses to overwrite your file until you fix it.

### Ready-to-copy templates

```json
{
  "layouts": [
    {
      "id": "ultrawide-code",
      "name": "Ultrawide 1:2:1 (Docs · IDE · Terminal)",
      "columns": [1, 2, 1]
    },
    {
      "id": "reading-notes",
      "name": "Reading & Notes (62/38)",
      "slots": [
        [0, 0, 0.62, 1],
        [0.62, 0, 0.38, 0.55],
        [0.62, 0.55, 0.38, 0.45]
      ]
    },
    {
      "id": "meeting-desk",
      "name": "Video Call + Notes + Chat",
      "slots": [
        [0, 0, 0.68, 0.68],
        [0, 0.68, 0.68, 0.32],
        [0.68, 0, 0.32, 1]
      ]
    },
    {
      "id": "portrait-stack",
      "name": "Portrait Display (35% / 65%)",
      "slots": [
        [0, 0, 1, 0.35],
        [0, 0.35, 1, 0.65]
      ]
    },
    {
      "id": "dashboard-6",
      "name": "Monitoring Grid (3×2)",
      "slots": [
        [0, 0, 0.3333, 0.5], [0.3333, 0, 0.3334, 0.5], [0.6667, 0, 0.3333, 0.5],
        [0, 0.5, 0.3333, 0.5], [0.3333, 0.5, 0.3334, 0.5], [0.6667, 0.5, 0.3333, 0.5]
      ]
    },
    {
      "id": "focus-writer",
      "name": "Centered Writing Column",
      "slots": [
        [0.15, 0, 0.70, 1]
      ]
    }
  ]
}
```

Apply any custom layout from the panel's layout thumbnails, the Inspector, your next-layout shortcut (e.g. **`⌥/`**), or CLI (`aerospace arrange reading-notes`). Custom layouts have no direction, so the direction button and `⌥\` leave them alone.

---

## 5. Conflict-Free Shortcut Guide

With built-in tiling and no existing config, the [starter bindings](../WorkspaceMenu/default-config.toml) work immediately. `⌥1–9` switches workspaces, `⌥⇧1–9` moves the window and follows it, and `⌥Tab` switches back. Use `⌥F` to maximize or restore, `⌥T` to float or exclude, `⌥H/J/K/L` to focus, `⌥⇧H/J/K/L` to move, `⌃⌥H/J/K/L` to join a window with the one beside it, `⌥-` / `⌥=` to resize, and `⌥/` / `⌥\` to change layout or direction. Layout, exclusion and tiling commands work with Keep layout on or off. `⌥⇧;` enters service mode. Press `Esc` to reload and return. Existing configurations take priority. Check `⌘/` in the main window for your actual bindings.

The starter template already binds `⌥1–9`. **Fill ⌥1–⌥9** is disabled when all eligible combinations are taken.

1. **One key per action — `aerospace.toml` always wins and is never duplicated.** If your config already binds a tiling layout key (such as `⌥/` for `layout tiles accordion`, `⌥\` for `layout horizontal vertical`, or `⌥T` for `layout floating tiling`), WorkspaceMenu reuses that exact key for layouts and **skips** seeding a second duplicate shortcut.
2. **Built-in defaults only fill gaps your config doesn't already cover** (using `⌃⌥` so they never collide with `⌥` bindings or macOS `⌘` shortcuts):

| Default key | Action | When seeded |
| --- | --- | --- |
| `⌃⌥M` | Keep layout on or off for the workspace (shortcuts recorded for the former behaviour actions keep working and do the same) | When not bound in `aerospace.toml` |
| `⌃⌥\` | Arrange now | When main mode doesn't bind `flatten-workspace-tree` / `balance-sizes` / `arrange apply` |
| `⌃⌥Z` | Undo last arrangement | When not bound in `aerospace.toml` |
| `⌃⌥]` | Next layout *(fallback only)* | **Only** when `aerospace.toml` has no next-layout key (otherwise `⌥/` is reused directly). Previous layout has no default key. |

Click **Restore defaults** on **Settings → Shortcuts** anytime to fill only the un-covered actions without duplicating your `aerospace.toml` bindings.

### See your shortcuts while holding ⌥

Hold `⌥` for half a second in any app and a panel lists what your shortcuts with it do, from your `aerospace.toml` and from WorkspaceMenu, with your mouse buttons. Add `⇧`, `⌃` or `⌘` to see those combinations. Let go and it is gone; pressing a key, clicking or scrolling hides it too, and the shortcut runs as always. **Settings → Shortcuts → See your shortcuts anywhere** turns it off, changes the modifier or sets a shorter or longer wait.

In another key mode of your config, such as `service`, the panel lists that mode's keys. It only shows: it never takes focus, and clicks go through it. With the separate AeroSpace app it needs Accessibility for WorkspaceMenu, like the mouse buttons. To see every shortcut at once, set a mouse button to **Show shortcuts while held**; versions before 2.0 don't know that choice and keep the button's normal click.

Commands of your own (`exec-and-forget`) are named by your comments: the one at the end of the binding's line, or else the one right above it. Section headings don't count, nor does a comment above a binding that is followed by another one on the very next line, unless the comment names the key.

```toml
alt-y = 'exec-and-forget open -na Ghostty --args -e /opt/homebrew/bin/yazi' # File manager

# Read the text in a screenshot
alt-shift-x = 'exec-and-forget screencapture -i /tmp/shot.png && ~/bin/ocr.sh'
```

Without a comment, the name says what the command opens ("Open Ghostty: yazi"), and a shell script is "Run a custom script". **Settings → Shortcuts** shows the command itself below the name.

### Built-in mouse buttons (zero external tools)

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Workspaces** for Back and Forward or **Forward only** to keep Back in your browser. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required.

To set a button yourself, click what it does now. The list that opens has everything a shortcut can do, with a search:

- **Every key of your `aerospace.toml`**, in all modes, under the name it has everywhere in WorkspaceMenu. The button presses that shortcut: it does what the key does, on the focused window. Change the key in your config and the button follows. Remove the key and the row says so, and the click goes to the app. A `[key-mapping]` in the config (Dvorak, Colemak or your own names) counts here as it does for the keyboard.
- **Everything else WorkspaceMenu can do**, also without a key in your config: focus, move, join, make wider or narrower, promote, every layout, and the **Scrolling layout** group (scroll the row left and right, stack a window onto the column beside it, take it out again).
- **Previous and next workspace** on the pointer's display, **Last used workspace** (on any display, like `⌥Tab`; a normal click until you have switched once), **Show shortcuts while held**, and the normal click.
- **Any other keys**, such as `⌘C` or `⌃↑`: click **Record keys…** and press them. The app in front gets them as if you had typed them. If they are, or later become, one of your own shortcuts, that shortcut runs, and the row says so. Shortcuts with the 🌐 key can't be passed on.

**Add a button…** takes any other button of your mouse, and any button with `⌃`, `⌥` or `⇧` held. Press the one you want over the Settings window. The left and right buttons can't be used. A button without its own row for a modifier does the same with and without it. With `⌘` held, every button does its normal click.

**Hold and move** gives a button four more actions: hold it and move the mouse left, down, up or right. They start as focus left, down, up and right, if your config has keys for them, and each can be changed. The action runs as soon as the direction is clear. Keep going the same way and focus, move, next or previous workspace and size run again, step by step; everything else runs once until you let go. A quick flick is one step. The pointer stays where it is. A click still does the click's action, even if the mouse slips a little. Press `Esc` or another mouse button to stop without doing anything more. Locking the screen, sleep, a pause or a display change stops it too.

The list also works from the keyboard: type to search, `↑` and `↓` to move, `Return` to choose, `Esc` to close it.

Previous and next workspace go through the occupied numbered desktop workspaces on the pointer’s display, including after upgrading. With fewer than two such workspaces, or while paused or offline, clicks pass through to the app. The middle button keeps its normal click unless you give it an action.

An older version keeps the buttons and actions it knows; everything else is a normal click there.

### Trackpad gestures

Gestures are **off** until you choose something under **Settings → Shortcuts → Trackpad**. **Workspaces** uses three fingers left and right: in the Scrolling layout the row follows your fingers, and everywhere else you go to the next or previous workspace on the pointer's display.

**Add a gesture…** takes a swipe left, right, up or down, or a tap, with three or four fingers, also with `⌃`, `⌥` or `⇧` held. Make the gesture and it gets a row. Each row has the same list as the mouse buttons, and a swipe follows the same rule as **Hold and move**: a flick is one step, and only focus, move, next or previous workspace and size go on while you keep swiping. A thumb or palm that rests on the trackpad doesn't count, and scrolling or pinching with two fingers never triggers anything, even if a third one joins. With `⌘` held, while paused, or while the panel is open, gestures do nothing.

WorkspaceMenu only listens, so macOS does its own action for the same gesture too. The row of such a gesture says so, and a button opens the trackpad settings of macOS, where you can turn it off there. With three finger drag on in macOS, three fingers drag, and swipes with three fingers do nothing in WorkspaceMenu; use four. Choosing **Workspaces** or **Off** keeps the gestures you added for when you go back to **Custom**.

Gestures need Accessibility for WorkspaceMenu. If macOS doesn't let it notice them all the same, the card and **Settings → Health** say so, with a button that opens Input Monitoring.

### Inside WorkspaceMenu (Panel & Main Window)

| Shortcut | Where | Action |
| --- | --- | --- |
| Arrow keys | Panel | View workspace details in the panel |
| `1–9`, `0`, `A–Z` | Panel | Select a workspace in the panel by number or first letter |
| `Return` | Panel | Close the panel (it never switches workspaces) |
| `⌘F` | Main window | Focus sidebar search (matches EN + ZH synonyms) |
| `⌘0` | Main window | Jump to **All displays** |
| `⌘,` | Panel & Main window | Open **Settings → General** |
| `⌘/` | Main window | Open **Quick guide & shortcuts** |
| `⌥⌘I` | Main window | Toggle right-hand **Inspector** |
| `⌘R` | Main window | Reload `aerospace.toml` |
| `⌘Z` | Panel & Main window | Undo last setting or layout change |
| `⌘W` | Main window | Hide window (keeps running in menu bar) |
| `⌘Q` | Panel & Main window | Quit WorkspaceMenu |
| `Esc` | Panel | Close the panel |
| `Esc` | Main window | Step back: cancel inline prompt → close Inspector → clear search → hide window |

---

## 6. Multi-Display & Commuter Playbook

### Ordered fallback chains

In the **Inspector** or **Settings → Displays**, every desktop workspace can hold an ordered list of displays rather than a single rigid monitor:

```text
Workspace 1:  EV3895 (Home)  →  DELL U2723QE (Office)  →  Main display
```

- **Fallback-safe drag-to-pin:**
  - Dragging an unpinned workspace onto a display applies immediately.
  - Dragging a workspace already pinned to one connected display asks **Replace** or **Add as a fallback**.
  - Dragging a workspace with multiple displays or an unplugged first choice asks **Add as a fallback**, **Make `<display>` the first choice**, or **Only `<display>`** — so plugging in at the office never wipes your home monitor pin.
- **Visual badges:** `📌` = pinned to its current first-choice display · `↳` = temporarily resting on a fallback because its preferred display is unplugged.
- **Identical monitor models:** macOS numbers identical monitors `Model (1)` and `Model (2)`, which can swap on replug. Add the sibling monitor (and **Main display**) as fallbacks in **Try in order**.

### Direction keys and several displays

With `focus` and `move`, a direction key goes to the next display once there is no window left on that side. The shortcuts of a new install do this. In your own `aerospace.toml` it takes the option `--boundaries all-monitors-outer-frame`, for example `alt-l = 'focus --boundaries all-monitors-outer-frame right'`. `swap` has the option too, and both places keep their sizes.

- The key goes to the **nearest display that the focused window faces**, so with one display above two others, the window you are in decides which one it is. If the window faces none, the key takes a display beside yours or at its corner.
- The **opposite key goes back** to the display and the window you came from. This holds until you focus something else, or press no direction key for ten seconds.
- There you land in the window that faces the one you left; if several do, in the one used last. A maximized or floating window that lies on top comes first.
- **With Keep layout off**, `move` first goes through the slots of the display and then over the edge. A window you floated goes over at once. It comes in at the edge it crossed and keeps its size if it fits, and the opposite key puts it back in its old place, unless you moved it meanwhile.

### The Free Bottom Corner rule (preventing window peeking)

AeroSpace hides ordinary windows of inactive desktop workspaces just off one bottom corner of their display. Every display therefore needs **at least one bottom corner** (bottom-left or bottom-right) that does not touch another display:

```text
  Good: bottom-right of Left display is free      Bad: both bottom corners blocked
  ┌──────────────┐                                      ┌──────────────┐
  │ Left display │  ┌──────────────┐                    │ Top display  │
  │              │  │ Right display│           ┌────────┴──────────────┴────────┐
  └──────────────┘  └──────────────┘           │       Wide bottom display      │
          ↑ free corner!                       └────────────────────────────────┘
```

If macOS's Display Arrangement blocks both bottom corners of any screen, **Settings → Health** flags the exact monitor and tells you the smallest drag in *System Settings → Displays* that frees a corner.

### After a restart, an update or a crash

Everything is as it was: each window is in its workspace, in the same place and size, each display shows the workspace it showed, and the focused window has the focus.

- **Quitting** (**Quit** in the panel, `⌘Q`, an AppleScript `quit`, logging out, shutting down, or `kill`/SIGTERM) first brings every window hidden in a corner back onto its own display: tiled windows into their tile, others to where they were before they were hidden, or to the centre when that spot is unknown. Visible windows stay where they are, and so do windows in native fullscreen spaces. This takes at most two seconds, so an app that does not respond cannot hold up quitting. An app with many windows that answers slowly (a browser, for example) may not get all of them back in that time; the next launch of WorkspaceMenu pulls the rest back. If WorkspaceMenu itself hangs, a plain `kill` or `killall WorkspaceMenu` still ends it within about five seconds (a second `kill` ends it at once); windows left in corners then come back at the next launch.
- **While it runs**, WorkspaceMenu notes how your windows are arranged in `~/Library/Application Support/WorkspaceMenu/window-workspaces.json`: for each workspace its windows with their order, splits and sizes, and for each display the workspace it shows. It writes at most once a second and only when something changed. Window titles are not in it, only a short code made from each title that tells two windows of an app apart.
- **At the next launch** the windows go straight to their places, also in workspaces you are not looking at, so nothing resizes when you go there. A window you closed is gone, and its place with it. A window that opens after the launch is new and opens in the workspace you are in, as always. The one exception is an app that you started again while WorkspaceMenu was not running: a window it already shows at the launch goes to the old place. Windows that are stuck off screen and that the note doesn't know are pulled back to the centre of their display.
- **After the Mac restarts**, or you log out and in, windows have new numbers. WorkspaceMenu then recognizes them by their app, title and size, and for up to three minutes gives each its old place as its app opens it. Once you have gone to another workspace, with a shortcut or the mouse, new windows open where you are. Only the windows of apps that were already starting at that moment still go to their old places. When two windows look the same, they may swap places. A window you move yourself stays where you put it.
- **When a display is unplugged and comes back**, also after a restart, it gets its workspaces back and shows the one it showed. A workspace that you moved, or that another display shows by then, stays where it is. A display WorkspaceMenu has not seen before, such as a projector, starts with an empty workspace.
- **If WorkspaceMenu crashed and no longer starts**, windows it had hidden may still sit just off the edge of a display. This brings them back without starting it: open Terminal and run

  ```sh
  open -n -a WorkspaceMenu --args --bring-windows-back
  ```

  Each window goes to where it was noted last, or to the middle of its display. Windows you can see are not touched. If WorkspaceMenu runs but its tiling engine doesn't, **Settings → Health → Tiling engine** offers the same as **Quit and bring back lost windows**.
- **While the screen is locked** (or another user is at the Mac), macOS shows WorkspaceMenu no windows, so the note stays as it was. If WorkspaceMenu starts behind the lock screen, all of the above happens after you unlock, once your windows are back; a window that doesn't return holds up the others for 12 seconds at most. If it quits while the screen is locked, macOS may not let it move hidden windows back; the next launch does.
- **Without the permission** WorkspaceMenu can't move any window, also when it quits. Allow it again first. If it has already quit, start it and allow it: the windows go back to their places as after any other start.

---

## 7. App Rules Cookbook

**Settings → App rules** translates AeroSpace's `[[on-window-detected]]` rules into plain sentences and evaluates them **top to bottom**. New rules are inserted at the top, and if an earlier rule shadows a later one, WorkspaceMenu highlights the conflict with a one-click **Move above it** button.

### Common recipes

| Use case | In Settings → App rules | Equivalent `aerospace.toml` |
| --- | --- | --- |
| **Picture-in-Picture (all browsers)** | App: **Any app** · Title contains: `Picture` · Action: **Always float** | `[[on-window-detected]]`<br>`if.window-title-regex-substring = 'Picture'`<br>`run = 'layout floating'` |
| **System Settings & Calculator** | App: **System Settings** · All windows · **Always float** | `if.app-id = 'com.apple.systempreferences'`<br>`run = 'layout floating'` |
| **WeChat / Slack mini popups** | Focus popup → `⌥T` → **Windows like this one** in the feedback line | Matches `app-id` + exact escaped title substring → `layout floating` |
| **Always open Slack/Mail on workspace `4`** | App: **Slack** · All windows · **Always open on workspace `4`** | `if.app-id = 'com.tinyspeck.slackmacgap'`<br>`run = 'move-node-to-workspace 4'` |
| **Float WorkspaceMenu with separate AeroSpace** | **Settings → General → Add rule** | `if.app-id = 'local.cliecy.WorkspaceMenu'`<br>`run = 'layout floating'` |

> **One-click capture from any window:** When an annoying popup gets tiled, focus it, press `⌥T`, then pick **Windows like this one** or **Every `<App>` window** in the 10-second feedback line. **Settings → App rules → Suggested** also remembers the last three windows you excluded during the current session.

---

## 8. Configuration Safety, Backups & CLI Automation

### Single config file & lossless editing

- Built-in tiling reads **one** file: `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml` (`$XDG_CONFIG_HOME` replaces `~/.config`). Having both files triggers a Health alert.
- Edits made in WorkspaceMenu rewrite **only the modified lines** — your comments, indentation, keybindings, and custom sections stay completely intact.
- Before every write, WorkspaceMenu saves a backup beside the file (`aerospace.toml.bak-YYYYMMDD-HHMMSS`, at most one every 10 minutes, keeping the 20 newest), validates the output via `--check-config`, atomically replaces the file, and reloads the engine.
- **Settings → Advanced** shows your config path, recent backups with one-click **Restore** (with Undo), **Delete backups older than 30 days**, your `layouts.json` path, the bundled CLI reference, integrations info, and a debug status-file toggle.
- Use **Open config file…** to edit in your default editor and **Reload config (`⌘R`)** to apply edits. Restart WorkspaceMenu to re-run `after-startup-command`.
- With neither file, WorkspaceMenu uses its bundled defaults; the first config-backed setting you change creates `~/.config/aerospace/aerospace.toml` and lets you know.

| Setting | Where in WorkspaceMenu | Config key in `aerospace.toml` |
| --- | --- | --- |
| Keep a workspace on a display | Inspector › Display, **Settings → Displays** | `[workspace-to-monitor-force-assignment]` |
| Free tiling shape & direction in new workspaces | **Settings → Window behaviour → Free tiling options** | `default-root-container-layout`, `default-root-container-orientation` |
| Window & screen-edge spacing | **Settings → Window behaviour** | `gaps.inner.*`, `gaps.outer.*` |
| App rules | **Settings → App rules** | `[[on-window-detected]]` |

### Validate a config safely before loading

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config ~/.config/aerospace/aerospace.toml
```

### Bundled `aerospace` CLI reference

WorkspaceMenu ships its own `aerospace` binary that talks directly to WorkspaceMenu's local socket (set `WORKSPACEMENU_EXTERNAL=1` to target a separate AeroSpace app; [examples/README.md](../examples/README.md) covers `AEROSPACE_CLI` in external scripts):

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"

# Keep layout
"$cli" window-mode keep-layout           # Keep layout on ↔ off
"$cli" window-mode keep-layout-on        # Turn Keep layout on
"$cli" window-mode keep-layout-off       # Turn Keep layout off
"$cli" window-mode toggle-floating       # Float / Return to layout, for the focused window
# Former commands still work: automatic = on, on-demand / native = off, toggle / cycle = switch

# Layouts (add --workspace <name> for any workspace); kept with Keep layout on, arranged once with it off
"$cli" arrange next                      # Next layout
"$cli" arrange prev                      # Previous layout
"$cli" arrange flip                      # Side by side ⇄ stacked, like the panel's direction button
"$cli" arrange apply                     # Use the workspace's layout now
"$cli" arrange reading-notes             # Use a specific built-in or custom layout ID
"$cli" arrange free                      # Free tiling (turns Keep layout on)
"$cli" arrange promote                   # Make the focused window the main one
"$cli" arrange move-left                 # Move or swap focused window to left layout slot
"$cli" arrange move-right                # Move or swap focused window to right layout slot
"$cli" arrange move-up                   # Move or swap focused window to upper layout slot
"$cli" arrange move-down                 # Move or swap focused window to lower layout slot
"$cli" arrange undo                      # Undo last arrangement (up to 20 steps)
```

### Stage Manager cooperation

If you keep Stage Manager off, you can skip this section. WorkspaceMenu leaves it off.

Stage Manager is a system-wide macOS switch that fights tiled layouts. When **Settings → General → Turn off Stage Manager while a workspace tiles** is enabled (default), WorkspaceMenu turns Stage Manager off whenever *any visible desktop workspace on any display* keeps its layout, and restores your original Stage Manager state when none does, when you pause tiling, or when you quit (and recovers safely even after a crash). New installs keep layouts by default, so Stage Manager turns off there as soon as tiling starts; **Settings → General** explains the rule.

---

## 9. Troubleshooting & FAQ

### Check for updates

Open **Settings → General → About → Check for updates** or choose **Check for updates…** in the main window's status bar **⋯** menu. **Check for updates automatically** is on by default. It quietly checks [GitHub Releases](https://github.com/cliecy/WorkspaceMenu/releases) at most once every 24 hours, starting about 15 seconds after launch. Disable it in About to check only on demand. Requests include the app version and send no telemetry.

When a stable update is available, look for the version beside **General** in the sidebar, in the status bar **⋯** menu or in the panel's top row. **Release notes** opens GitHub. **Download ZIP** downloads the ZIP for your Mac or opens the release page if the ZIP is missing. WorkspaceMenu checks that links point to this project’s GitHub releases. You download, verify the SHA-256 checksum and install the update yourself.

### Health

**Settings → Health** checks everything in plain language: Accessibility permission, tiling engine status, config file state, display arrangement, Stage Manager, and built-in mouse side buttons. Only genuine issues are counted and surfaced in the panel's problem row (expected states, such as having no config file yet, stay informational). Technical values live under **Details**.

- **Display arrangement:** AeroSpace hides ordinary desktop windows just outside a bottom corner of their monitor, so each display needs a free bottom-left or bottom-right corner ([upstream guide](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)). If another display blocks both bottom corners, Health names the monitor and the smallest adjustment that frees a corner.
- **Mouse side buttons:** Shows whether the built-in mouse listener is active, paused, or turned off, with a one-click jump to **Settings → Shortcuts**.

### Diagnostics

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, a **Keep layout** line with counts only, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

| Symptom | Cause & Fix |
| --- | --- |
| **Windows stop moving after rebuilding from source** | macOS binds Accessibility permission to the app's code signature. Run `./scripts/local-signing.sh` once per Mac to create `"WorkspaceMenu Local Signing"` in your login keychain, then rebuild with `make install` so permissions can usually persist across updates. |
| **Tiling stops while WorkspaceMenu is running** | macOS no longer lets it move windows, for example because you removed the permission or because the app was updated while it was running. The panel and **Settings → Health** say which, with the button that helps. Allow it again before you quit: without the permission WorkspaceMenu can't bring back the windows of other workspaces, which wait at the edge of the screen. If you have already quit, start WorkspaceMenu and allow it, and they return to their workspaces. |
| **A hidden workspace's window peeks out at a monitor's bottom edge** | Both bottom corners of that display are blocked by another monitor in macOS Display Arrangement. Open **Settings → Health → Display arrangement** for the smallest adjustment that frees a bottom corner. |
| **A newly opened window wasn't snapped into the layout** | Windows only take a slot on their own when the workspace keeps its layout. Turn **Keep layout** on for that workspace (panel, Inspector or `⌃⌥M`); the former **Auto-snap new windows** option is gone. Dialogs and windows you floated with **Float / Return to layout** are never placed. |
| **Drag-to-snap overlay doesn't appear** | Confirm: (1) **Settings → Window behaviour → Snap windows while dragging** is ON; (2) Accessibility permission is granted; (3) you are dragging the window's titlebar (resizing an edge intentionally never activates snap). |
| **A shortcut doesn't fire or shows a yellow warning in Settings → Shortcuts** | Either your `aerospace.toml` already binds that key (config bindings always take priority) or macOS / another app reserved it globally. Open **Settings → Shortcuts** — the warning banner names the exact conflicting binding so you can record another key or edit your config. |
| **Menu bar item gets hidden behind the MacBook notch** | Try switching to Finder or temporarily hiding other menu bar items. To save more room, turn on **Settings → Menu bar → Show only the current workspace**, or hold `⌘` and drag WorkspaceMenu closer to the clock (see [docs/position.md](position.md)). |
| **Stage Manager didn't turn back on after turning Keep layout off for one workspace** | Stage Manager is macOS-wide and only returns when *no visible desktop workspace across all displays* keeps its layout (or when tiling is paused). Check **Settings → General → Stage Manager compatibility** to see which visible desktop workspace is keeping it off. |
| **I need the former three window behaviours back** | For this release only, run `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false` and relaunch WorkspaceMenu to bring back Manual, Arrange by layout and Auto-tile. Run `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` and relaunch to return to Keep layout. |
| **Two config files conflict** | WorkspaceMenu found both `~/.aerospace.toml` and `~/.config/aerospace/aerospace.toml`. Open **Settings → Health → Config file**, click **Show in Finder**, and keep only one file. |
| **Mouse side buttons don't switch workspaces** | Make sure the pointer’s display has at least two eligible targets. Open **Settings → Shortcuts → Mouse buttons** and confirm it is set to **Workspaces**, **Forward only** or a **Custom** choice with Previous or Next workspace, Accessibility permission is granted, and tiling is not paused. (Note: if another remapping tool already remapped your mouse side buttons to keyboard keys before macOS sees them, WorkspaceMenu simply honours whatever keys arrive.) |
