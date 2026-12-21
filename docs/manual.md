# WorkspaceMenu User Manual

[简体中文](manual.zh-CN.md) · [README](../README.md) · [Getting Started](getting-started.md) · [Window Behaviour](window-modes.md)

The complete handbook for **WorkspaceMenu** — covering all three window behaviours, conflict-free mode-aware shortcuts, Moom-style drag-to-snap and auto-snap, custom `layouts.json` recipes, multi-display fallback chains, app rules, CLI automation, and troubleshooting.

> **Tip inside the app:** Press **`⌘/`** anytime in WorkspaceMenu's main window (or open **Settings → Quick guide** from the menu bar panel) to open the interactive **Quick guide** with a live status checklist, drag-to-snap diagram, and your personal shortcut cheatsheet.

[Install WorkspaceMenu](../README.md#install) on macOS 14 or later. Verify the ZIP against its SHA-256 file before extracting it. For an unverified developer warning on a trusted download, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**. Stop if the checksum fails or macOS reports damage or malware.

New to WorkspaceMenu? With no existing `aerospace.toml`, a fresh install starts in **Manual**. Upgrades keep your settings. If you already have a config, WorkspaceMenu respects it and leaves the existing window behaviour unchanged.

1. **Choose how windows start.** Keep **Manual** to leave windows where you put them. Choose **Change window behaviour** if you want to explore other modes.
2. **Allow Accessibility.** Click **Open Accessibility Settings** to request access and enable WorkspaceMenu in **System Settings → Privacy & Security → Accessibility**. On macOS 27.3 and later the permission is **System & App Protection Override** and the button is **Open Privacy Settings**: click **+** below the list, drag the WorkspaceMenu icon from the small window that appears into the app picker and click **Add**, then choose **Override System Protections** and confirm each item. Tiling needs every app's windows, so **Choose Apps** is not enough. In Manual, granting access leaves existing windows in place.
3. **Switch and come back.** Use the keys shown in setup or the trial buttons. With the starter configuration, press `⌥2` (Option + 2) from workspace 1, then `⌥1` to return. Choose **Done** when ready, or **Set up later** to resume from **Quick guide → Open setup guide**.

---

## Table of Contents

1. [Core Concepts & Surfaces](#1-core-concepts--surfaces)
2. [Three Window Behaviours & Mode-Aware Shortcuts](#2-three-window-behaviours--mode-aware-shortcuts)
3. [Moom-Style Drag-to-Snap & Auto-Snap](#3-moom-style-drag-to-snap--auto-snap)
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
| Window gaps, Auto-tile defaults & App rules editor | Yes | Yes |
| Global workspace shortcuts (`⌥1–⌥9`) & Open panel | Yes | Yes |
| Per-workspace Window behaviour (Manual / By layout / Auto-tile) | Yes | No |
| Moom-style drag-to-snap & Auto-snap new windows | Yes | No |
| Custom `layouts.json` & 20-step layout Undo | Yes | No |
| Automatic Stage Manager cooperation | Yes | No |
| Collect native fullscreen windows on a desktop | Yes | No |
| GitHub update checks | Yes | Yes |
| Accessibility permission for WorkspaceMenu | Required | Required only for built-in mouse buttons |

Switch engines anytime under **Settings → General → Tiling engine** and click **Relaunch now**.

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

- **Click anywhere on the strip** (left or right click) to open the panel on that display, under the menu bar you clicked. Clicking a workspace opens the panel with it selected. The menu bar never switches workspaces: use your shortcuts or mouse buttons for that.
- **Width:** Every number and every icon is the same width, so the width depends only on which workspaces show and how many apps each has, up to the icon count you chose; more windows of the same app, or more apps than the cap (they become "+n"), never change it. Names show up to 2 characters (hover for the full name).
- WorkspaceMenu keeps the icon count you choose. If the strip disappears, try switching to Finder. When the strip is visible, hold `⌘` and drag it toward the clock. Hover over a number for the full workspace name.
- **Settings → Menu bar:** preview, **App icons** (off, 1, 2 or 3 per workspace), **Show empty workspaces**, **Show only the current workspace**.

### Panel and main window

1. **Panel** (click the strip): a problem row that appears only when something needs you (permission, engine, paused, a Health issue); an overview of your displays drawn where they really are, each workspace a chip with app icons and a window behaviour letter; the selected workspace with its window behaviour (Manual / Arrange by layout / Auto-tile, **Make it the default for all workspaces**), layout thumbnails for Arrange by layout, the **⇆** side by side ⇄ stacked toggle and its windows; a feedback line with **Undo** right after an action; and **Pause tiling**, **Settings** and **Quit**. It has no menus, and nothing in it switches workspaces or moves focus.
   - **Click a chip** to inspect its windows and settings in the panel. Every display keeps its current workspace. `↑`/`↓`/`←`/`→`, digits `1–9`/`0` or a first letter select a workspace in the panel; `Return` or `Esc` closes the panel.
   - Scroll to see all windows. Clicking a row leaves the window inactive. Hover for **Float** (Auto-tile and Manual only; in Arrange by layout it would have to focus the window, so use `⌥T` on the focused window instead) and **Always here** (an app rule for that app).
   - **Drag a workspace onto another display** to keep it there (that display first, the others as fallbacks); **drag a window row onto another workspace** to move that window.
2. **Main window** (**Settings** or `⌘,` in the panel): Multi-display map, right-hand **Inspector (`⌥⌘I`)**, and all 10 **Settings** pages (**General**, **Menu bar**, **Window behaviour**, **Displays**, **Layouts**, **App rules**, **Shortcuts**, **Health**, **Advanced**, **Quick guide**). Shape options, display pin details, rules, config reload and updates live here.
3. Settings apply immediately. Reversible changes offer **Undo (`⌘Z`)**.
4. **Language · 语言** (**Settings → General**, first row): **Follow system** (default), **English** or **简体中文**. Each choice is written in its own language and the label carries both, so you can find yours even when you can't read the current interface. The panel, menu bar tooltips, Settings, Quick guide and the setup card switch at once, with no relaunch. Follow system uses Chinese when your first preferred macOS language is Chinese and English otherwise.

#### ⇆ Side by side ⇄ stacked

**⇆** works on the focused workspace, like `⌥\`:

- **Auto-tile:** flips the root between side by side and stacked (*Focus* shapes stay *Focus*). The choice counts as yours: with `default-root-container-orientation = 'auto'` it is kept when the workspace moves to a display of the other shape. Undo with `⌘Z`.
- **Arrange by layout:** swaps *Columns* ⇄ *Rows* and *Main and stack* ⇄ *Main on top*, arranges once and saves the layout for that workspace, so a later change of the default layout leaves it alone. *Grid* switches between more columns than rows, filled row by row, and more rows than columns, filled column by column (5 windows: 3 columns × 2 rows ⇄ 2 columns × 3 rows; with a square grid such as 4 windows only the filling order changes). *Centered main* switches between the other windows on the left and right and above and below, which suits portrait displays. Both keep their layout and save the direction for that workspace; their thumbnails show the current direction. Until you pick a direction they follow the screen, like the Follow screen default: side by side on landscape, stacked on portrait, arranged again when the workspace moves to a display of the other shape. Switching between Grid and Centered main keeps the workspace's direction. Layouts with no direction (*Maximize all*, *Cascade*, custom layouts) show the button dimmed with "This layout has no direction", and `⌥\` does nothing there.
- **Manual:** not shown.
- **Separate AeroSpace app:** runs `layout horizontal vertical` on the focused window's container.
- From the CLI: `aerospace arrange flip`.

### Where each setting is stored

Every settings card displays a small icon showing where its values live:

- **Saved by WorkspaceMenu (`UserDefaults` & Application Support):** Menu bar style, mouse cycling, automatic update checks, per-workspace Window behaviour (`Manual` / `Arrange by layout` / `Auto-tile`), preferred layouts, drag-to-snap & auto-snap toggles, WorkspaceMenu global shortcuts, Stage Manager toggle, `~/Library/Application Support/WorkspaceMenu/layouts.json`, and `window-workspaces.json` next to it (which workspace each window is on, so a relaunch can put windows back).
- **Saved in `aerospace.toml`:** Display pins (`[workspace-to-monitor-force-assignment]`), Auto-tile default shape/direction, inner/outer gaps, App rules (`[[on-window-detected]]`), and your `aerospace.toml` key bindings.

### macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. Manual keeps restored sizes on screen, Arrange by layout applies the saved layout once and Auto-tile tiles eligible windows. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

---

## 2. Three Window Behaviours & Mode-Aware Shortcuts

In **Settings → Window behaviour**, choose **Manual → Arrange by layout → Auto-tile**. Layout and snap controls are always visible. Expand **Auto-tile defaults** for new workspaces’ shape and direction. Spacing is just below.

| Behaviour | Tag | Best for | Core feel |
| --- | --- | --- | --- |
| **Manual** | `Manual` | Design (Figma/Sketch), video editing | Windows stay where you put them. |
| **Arrange by layout** | `By layout` | Browsers, research, chat, Moom-style desks | Floating windows stay where you place them; snap into your workspace's layout automatically on open (optional), by dragging to edges or holding `⌥`, or via keyboard shortcuts. |
| **Auto-tile** | `Auto` | Coding, terminals, writing | Every window automatically divides the screen with zero overlap. Reflows live as windows open, close, or move. |

### Complete mode-aware shortcut matrix (zero contradictions)

The table shows the bundled keys unless marked custom. Your own `aerospace.toml` bindings take priority. The same command adapts to each workspace.

| AeroSpace command (example key) | In **Manual** | In **Arrange by layout** | In **Auto-tile** |
| --- | --- | --- | --- |
| `fullscreen` (`⌥F`) | **Maximizes & restores** focused window to its exact pre-fullscreen frame | **Maximizes & restores** focused window to its exact pre-fullscreen frame — **never pulled back by Auto-snap** | Fills screen & restores tile cleanly |
| `focus left/down/up/right` (`⌥H/J/K/L`) | **True 2D spatial focus** across floating windows & crosses monitors | **True 2D spatial focus** across slots (works in Grid, Main-and-stack, Rows, Columns) & crosses monitors | Moves focus across the tiling tree |
| `move left/down/up/right` (`⌥⇧H/J/K/L`) & `swap` | Drag freely with mouse | **Moves or swaps** the focused window with the adjacent layout slot (undoable with `⌃⌥Z`) | Moves or swaps window in the tiling tree |
| `resize smart / width / height` (`⌥-` / `⌥=`) | **Directly resizes** the focused window inside monitor bounds | **Directly resizes** the focused window inside monitor bounds (smart picks free axis) | Resizes tile weight in parent container |
| `layout tiles …` (`⌥/`) | No auto-layout | **Next layout** in the workspace | Switches tiling shape |
| `layout horizontal vertical` (`⌥\`) | No auto-layout | Swaps to the other direction (*Columns* ⇄ *Rows*, *Main and stack* ⇄ *Main on top*, *Grid* and *Centered main* in place), like **⇆** | Switches split direction |
| other single `layout …` keys; `arrange prev` (no default key) | No auto-layout | **Previous layout** | Switches tiling shape |
| `layout floating tiling` (`⌥T`) | All windows already float | **Excludes / re-includes** focused window from workspace layouts | Toggles focused window between floating & tiled |
| `flatten-workspace-tree` (`⌥⇧; → R`) / `balance-sizes` | No auto-layout | **Re-arranges** workspace immediately to its chosen layout | Flattens tiling tree / equalizes tile sizes |
| `macos-native-fullscreen` (custom binding) | macOS native fullscreen | macOS native fullscreen (exiting never triggers spurious Auto-snap) | macOS native fullscreen space |

> **Why `⌥F` works cleanly everywhere now:** On floating windows (in **Arrange by layout**, **Manual**, or manually floated windows in **Auto-tile**), `fullscreen` remembers your window's exact frame before expanding it to the screen bounds (respecting outer gaps unless `--no-outer-gaps` is passed). Pressing `⌥F` a second time restores the saved frame. If you manually drag or resize the maximized window away, the next `⌥F` maximizes cleanly from its new position instead of jumping back to an outdated frame.

### Default vs. per-workspace choices

- Every desktop workspace starts as **Follows the default** (controlled under **Settings → Window behaviour**).
- Picking a behaviour or layout for a specific workspace stores it explicitly (**Set for this workspace**), *even if it equals the current default*, so changing the global default later will not overwrite your tailored workspaces.
- Click **Use default** to follow the default again, or **Reset workspace…** (in the Inspector or right-click menu) to clear its behaviour, layout, and display pin together.

### Recommended hybrid workflows

- **Start gently.** Keep Manual on all desktops, then try one layout workspace.
- **Moom-style hybrid user:** Global default **Arrange by layout** (*Columns* or custom `1:2:1`), with **Snap windows while dragging** + **Auto-snap new windows** enabled; switch only your dedicated terminal workspace to **Auto-tile**.
- **Developer desk:** Workspaces `1–3` on **Auto-tile** (*Side by side* for IDE + terminal), Workspace `4` on **Arrange by layout** (*Columns* or *Main and stack* for browser, docs, and chat), Workspace `5` on **Manual** for design tools or preview canvases.

---

## 3. Moom-Style Drag-to-Snap & Auto-Snap

In **Arrange by layout** workspaces, WorkspaceMenu gives you two complementary ways to keep windows effortlessly aligned without locking them into rigid tiling.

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
- **Zero interference with normal mouse actions:** Drag-to-snap activates *only* when the focused window's position moves while its size stays constant — it never triggers during text selection, scrolling, or window edge resizing.
- **Every snap is undoable:** Press **`⌃⌥Z`** (or **`⌘Z`** in the app) to revert to the window's pre-snap frame.

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. If a workspace is hidden, switch back to it to undo. The undo step stays available. If all its windows have closed, undo leaves the current layout choice intact.

### Auto-snap new windows

Enable globally under **Settings → Window behaviour → Auto-snap new windows to layout**, or toggle per workspace in the **Inspector**:

- When a new normal window opens in (or moves into) a visible **Arrange by layout** workspace, WorkspaceMenu briefly coalesces multi-window launches (`150 ms`) and snaps windows cleanly into that workspace's chosen layout.
- **Dialogs** and windows you marked **Don't arrange this window** (`⌥T`) are never snapped.
- **Never fights your manual choices:** Switching workspaces, maximizing/restoring with `⌥F`, exiting macOS native fullscreen, or dragging a window manually will **never** trigger a surprise Auto-snap.

### Built-in layouts

| Layout | ID | How slots are arranged |
| --- | --- | --- |
| **Columns** | `columns` | Equal-width vertical columns side by side |
| **Rows** | `rows` | Equal-height horizontal bands stacked top to bottom |
| **Grid** | `grid` | Balanced 2D grid (`2×1`, `2×2`, `3×2`, …); **⇆** makes it taller than wide (`2×3`, filled column by column) |
| **Main and stack** | `main-left` | Focused window gets 60% on the left; other windows stack on the right 40% |
| **Main on top** | `main-top` | Focused window gets the top 60%; other windows sit side by side in the bottom 40% |
| **Centered main** | `centered` | Focused window gets center 50%; remaining windows flank left 25% and right 25%, or with **⇆** sit above and below |
| **Maximize all** | `maximize` | Every window fills the workspace inside outer gaps |
| **Cascade** | `cascade` | 70%×70% windows stepped diagonally by `32 pt` |

The factory default layout, **Follow screen**, uses *Main and stack* on landscape displays and *Main on top* on portrait displays. It applies to workspaces that haven't picked a layout of their own, and follows a workspace when it moves to a display of the other shape. Choose a fixed default in **Settings → Window behaviour** instead if you prefer.

> **Why windows stay stable when re-applying a layout:** WorkspaceMenu assigns windows to slots using minimum-movement matching (Hungarian algorithm) rather than arbitrary order, so applying the same layout twice keeps every window in place. Note that some macOS apps enforce minimum widths (for example, Finder refuses to shrink below ~580 pt); with many windows, macOS may constrain those apps slightly wider than their nominal slot.

---

## 4. Custom `layouts.json` Cookbook

All custom layouts live in:

```text
~/Library/Application Support/WorkspaceMenu/layouts.json
```

You can create custom layouts three ways under **Settings → Layouts**:

1. **Save current arrangement…** — Arrange windows by hand on an **Arrange by layout** workspace, then capture their exact proportions in one click (WorkspaceMenu's own windows are automatically excluded).
2. **New column layout** — Type colon-separated ratios like `1:2:1` or `2:3` (1–12 positive numbers) with live thumbnail preview.
3. **Edit `layouts.json` directly** — Expand **More options → Open layouts.json**; edits reload live while the Layouts page is open.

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

Apply any custom layout from the panel's layout thumbnails, the Inspector, your next-layout shortcut (e.g. **`⌥/`**), or CLI (`aerospace arrange reading-notes`). Custom layouts have no direction, so **⇆** and `⌥\` leave them alone.

---

## 5. Conflict-Free Shortcut Guide

With built-in tiling and no existing config, the [starter bindings](../WorkspaceMenu/default-config.toml) work immediately. `⌥1–9` switches workspaces, `⌥⇧1–9` moves the window and follows it, and `⌥Tab` switches back. Use `⌥F` to maximize or restore, `⌥T` to float or exclude, `⌥H/J/K/L` to focus, `⌥⇧H/J/K/L` to move, `⌥-` / `⌥=` to resize, and `⌥/` / `⌥\` to change layout or orientation. In Manual, drag to move windows. Layout, exclusion and tiling commands apply in the other two modes. `⌥⇧;` enters service mode. Press `Esc` to reload and return. Existing configurations take priority. Check `⌘/` in the main window for your actual bindings.

The starter template already binds `⌥1–9`. **Fill ⌥1–⌥9** is disabled when all eligible combinations are taken.

1. **One key per action — `aerospace.toml` always wins and is never duplicated.** If your config already binds a tiling layout key (such as `⌥/` for `layout tiles accordion`, `⌥\` for `layout horizontal vertical`, or `⌥T` for `layout floating tiling`), WorkspaceMenu reuses that exact key in **Arrange by layout** and **skips** seeding a second duplicate shortcut.
2. **Built-in defaults only fill gaps your config doesn't already cover** (using `⌃⌥` so they never collide with `⌥` bindings or macOS `⌘` shortcuts):

| Default key | Action | When seeded |
| --- | --- | --- |
| `⌃⌥M` | Switch Auto-tile ↔ Arrange by layout | When not bound in `aerospace.toml` |
| `⌃⌥\` | Arrange now | When main mode doesn't bind `flatten-workspace-tree` / `balance-sizes` / `arrange apply` |
| `⌃⌥Z` | Undo last arrangement | When not bound in `aerospace.toml` |
| `⌃⌥]` | Next layout *(fallback only)* | **Only** when `aerospace.toml` has no next-layout key (otherwise `⌥/` is reused directly). Previous layout has no default key. |

Click **Restore defaults** on **Settings → Shortcuts** anytime to fill only the un-covered actions without duplicating your `aerospace.toml` bindings.

### Built-in mouse buttons (zero external tools)

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Switch workspaces** for Back and Forward or **Forward only** to keep Back in your browser. To pick each button yourself, use the **Back button**, **Forward button** and **Middle button** menus (or choose **Custom**): each runs Previous or Next workspace, opens the panel, runs any window behaviour or layout action, or keeps its normal click. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required.

Side buttons cycle only occupied numbered desktop workspaces on the pointer’s display, including after upgrading. With fewer than two such workspaces, while paused or offline, or while holding `⌘`, clicks pass through to the app. The middle button keeps its normal click unless you give it an action.

### Inside WorkspaceMenu (Panel & Main Window)

| Shortcut | Where | Action |
| --- | --- | --- |
| Arrow keys | Panel | View workspace details in the panel |
| `1–9`, `0`, `A–Z` | Panel | Select a workspace in the panel by number or first letter |
| `Return` | Panel | Close the panel (it never switches workspaces) |
| `⌘F` | Main window | Focus sidebar search (matches EN + ZH synonyms) |
| `⌘0` | Main window | Jump to **All displays** |
| `⌘,` | Panel & Main window | Open **Settings → General** |
| `⌘/` | Main window | Open **Quick guide & live shortcut cheatsheet** |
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
- **Visual badges:** `🔒` = pinned to its current first-choice display · `↳` = temporarily resting on a fallback because its preferred display is unplugged.
- **Identical monitor models:** macOS numbers identical monitors `Model (1)` and `Model (2)`, which can swap on replug. Add the sibling monitor (and **Main display**) as fallbacks in **Try in order**.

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

### Hidden windows when WorkspaceMenu quits or crashes

- **Quitting** (**Quit** in the panel, `⌘Q`, an AppleScript `quit`, logging out, shutting down, or `kill`/SIGTERM) first brings every window hidden in a corner back onto its own display: where it was before it was hidden, at the same size, or centred when that spot is unknown. Visible windows in Manual and Arrange by layout workspaces stay where they are; other visible windows are centred on their display as before (tiled ones at the display's size). Windows in native fullscreen spaces are left alone. This takes at most two seconds, so an app that does not respond cannot hold up quitting. An app with many windows that answers slowly (a browser, for example) may not get all of them back in that time; the next launch of WorkspaceMenu pulls the rest back. If WorkspaceMenu itself hangs, a plain `kill` or `killall WorkspaceMenu` still ends it within about five seconds (a second `kill` ends it at once); windows left in corners then come back at the next launch.
- **While it runs**, WorkspaceMenu notes which workspace each window is on, by window number and app process, in `~/Library/Application Support/WorkspaceMenu/window-workspaces.json`. It writes at most every few seconds and only when something changed.
- **At the next launch**, once tiling has started, windows that are still stuck off screen (after a crash, or on a display that has since been unplugged) are pulled back onto the visible workspace of their display: to where they were before they were hidden if that is known, otherwise to its centre. Windows the note knows then go back to the workspaces they were on, and each workspace arranges them by its window behaviour as usual. A window whose app has restarted since gets a new identity and is treated as a new window; after the Mac restarts, the old note is ignored.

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
- Manage and restore backups anytime under **Settings → Advanced** (including 1-click **Restore** with **Undo** and **Delete backups older than 30 days**).

### Validate a config safely before loading

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config ~/.config/aerospace/aerospace.toml
```

### Bundled `aerospace` CLI reference

WorkspaceMenu ships its own `aerospace` binary that talks directly to WorkspaceMenu's local socket (set `WORKSPACEMENU_EXTERNAL=1` to target a separate AeroSpace app):

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"

# Window behaviour
"$cli" window-mode toggle                # Auto-tile ↔ Arrange by layout
"$cli" window-mode cycle                 # Auto-tile → Arrange by layout → Manual
"$cli" window-mode automatic             # Set Auto-tile
"$cli" window-mode on-demand             # Set Arrange by layout
"$cli" window-mode native                # Set Manual
"$cli" window-mode toggle-floating       # Float/tile or exclude/include focused window

# Layouts & directional slots (add --workspace <name> for any workspace)
"$cli" arrange next                      # Next layout / shape
"$cli" arrange prev                      # Previous layout / shape
"$cli" arrange apply                     # Re-apply workspace's preferred layout
"$cli" arrange reading-notes             # Apply a specific built-in or custom layout ID
"$cli" arrange move-left                 # Move or swap focused window to left layout slot
"$cli" arrange move-right                # Move or swap focused window to right layout slot
"$cli" arrange move-up                   # Move or swap focused window to upper layout slot
"$cli" arrange move-down                 # Move or swap focused window to lower layout slot
"$cli" arrange undo                      # Undo last arrangement (up to 20 steps)
```

### Stage Manager cooperation

If you keep Stage Manager off, you can skip this section. WorkspaceMenu leaves it off.

Stage Manager is a system-wide macOS switch that fights tiled layouts. When **Settings → General → Turn off Stage Manager while a workspace tiles** is enabled (default), WorkspaceMenu turns Stage Manager off whenever *any visible desktop workspace on any display* uses **Auto-tile** or **Arrange by layout**, and restores your original Stage Manager state when every visible desktop workspace is **Manual**, when you pause tiling, or when you quit (and recovers safely even after a crash).

---

## 9. Troubleshooting & FAQ

### Check for updates

Open **Settings → General → About → Check for updates** or choose **Check for updates…** in the main window's status bar **⋯** menu. **Check for updates automatically** is on by default. It quietly checks [GitHub Releases](https://github.com/cliecy/WorkspaceMenu/releases) at most once every 24 hours, starting about 15 seconds after launch. Disable it in About to check only on demand. Requests include the app version and send no telemetry.

When a stable update is available, look for the version beside **General** in the sidebar, in the status bar **⋯** menu or in the panel's top row. **Release notes** opens GitHub. **Download ZIP** opens the universal archive or the release page if the archive is missing. WorkspaceMenu checks that links point to this project’s GitHub releases. You download, verify the SHA-256 checksum and install the update yourself.

### Diagnostics

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

| Symptom | Cause & Fix |
| --- | --- |
| **Pressing `⌥F` in Arrange by layout used to snap back or couldn't restore** | Fixed: `fullscreen` now cleanly toggles maximize/restore on floating windows without triggering Auto-snap. Press `⌥F` once to fill the screen, and `⌥F` again to restore the exact prior frame. |
| **Windows stop moving after rebuilding from source** | macOS binds Accessibility permission to the app's code signature. Run `./scripts/local-signing.sh` once per Mac to create `"WorkspaceMenu Local Signing"` in your login keychain, then rebuild with `make install` so permissions can usually persist across updates. |
| **A hidden workspace's window peeks out at a monitor's bottom edge** | Both bottom corners of that display are blocked by another monitor in macOS Display Arrangement. Open **Settings → Health → Display arrangement** for the smallest adjustment that frees a bottom corner. |
| **A newly opened window wasn't auto-snapped in Arrange by layout** | Check three things: (1) **Auto-snap new windows** is enabled globally (**Settings → Window behaviour**) and for that workspace (Inspector); (2) the window isn't a dialog or excluded via **Don't arrange this window**; (3) the workspace is currently visible. |
| **Drag-to-snap overlay doesn't appear** | Confirm: (1) the current workspace uses **Arrange by layout** (not Auto-tile or Manual); (2) **Settings → Window behaviour → Snap windows while dragging** is ON; (3) Accessibility permission is granted; (4) you are dragging the window's titlebar (resizing an edge intentionally never activates snap). |
| **A shortcut doesn't fire or shows a yellow warning in Settings → Shortcuts** | Either your `aerospace.toml` already binds that key (config bindings always take priority) or macOS / another app reserved it globally. Open **Settings → Shortcuts** — the warning banner names the exact conflicting binding so you can record another key or edit your config. |
| **Menu bar item gets hidden behind the MacBook notch** | Try switching to Finder or temporarily hiding other menu bar items. To save more room, turn on **Settings → Menu bar → Show only the current workspace**, or hold `⌘` and drag WorkspaceMenu closer to the clock (see [docs/position.md](position.md)). |
| **Stage Manager didn't turn back on when switching one workspace to Manual** | Stage Manager is macOS-wide and only returns when *every visible desktop workspace across all displays* is **Manual** (or when tiling is paused). Check **Settings → General → Stage Manager compatibility** to see which visible desktop workspace is keeping it off. |
| **Two config files conflict** | WorkspaceMenu found both `~/.aerospace.toml` and `~/.config/aerospace/aerospace.toml`. Open **Settings → Health → Config file**, click **Show in Finder**, and keep only one file. |
| **Mouse side buttons don't switch workspaces** | Make sure the pointer’s display has at least two eligible targets. Open **Settings → Shortcuts → Mouse buttons** and confirm it is set to **Switch workspaces**, **Forward only** or a **Custom** choice with Previous or Next workspace, Accessibility permission is granted, and tiling is not paused. (Note: if another remapping tool already remapped your mouse side buttons to keyboard keys before macOS sees them, WorkspaceMenu simply honours whatever keys arrive.) |
