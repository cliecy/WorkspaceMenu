# Layouts and Keep layout · 布局与保持布局

[README](../README.md) · [Getting Started](getting-started.md) · [User Manual](manual.md) · [简体中文](#简体中文)

With **built-in tiling**, every desktop workspace works the same way: windows can always snap into the workspace's layout, and one switch per workspace, **Keep layout**, decides whether the layout is kept. You can change it at any time without restarting WorkspaceMenu or your apps. Keep layout and layouts are saved by WorkspaceMenu, not in your AeroSpace configuration file.

| Keep layout | What happens |
| --- | --- |
| **On** | The workspace tiles. Windows go into the layout's slots and stay in that shape as they open, close or move. |
| **Off** | Windows stay where you put them. Drag to snap, or pick a layout to arrange them once. |

## Snapping

Snapping works in every workspace. Drag a window to a screen edge or corner: a preview shows the slot of the workspace's layout it will take (halves, quarters or maximize for **Maximize all** and **Cascade**). Hold **⌥** while dragging to show every slot and drop into any of them. Turn drag snapping off with **Snap windows while dragging** in **Settings → Window behaviour**.

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. With Keep layout off, every snap records an Undo step. With Keep layout on, dropping a window on another swaps the two.

## Keep layout on

The workspace tiles with AeroSpace's tiling tree, and the engine keeps the tree in the shape of the chosen layout:

- **New windows** take their slot straight away, without appearing somewhere else first. In **Main and stack** and **Main on top** they join the end of the stack; the main window stays.
- **Closing a window** lets the others fill the gap, and the shape stays.
- **Resizing** a window (`⌥-` / `⌥=` or dragging its edge) moves its neighbours. The proportions you set, such as a wider main window, are kept when windows open or close. `balance-sizes` evens them out again.
- **Moving.** `⌥⇧H/J/K/L` and dragging a window onto another swap windows between slots; the shape doesn't change. At the edge, `move --boundaries all-monitors-outer-frame …` goes on to the next display, with Keep layout on or off.
- **Apps that move their own window**, for example to restore a saved position, are pulled back into their slot.
- `arrange promote` makes the focused window the main one. It has no default shortcut; record one in **Settings → Shortcuts**.
- `join-with` and `split` change the tree by hand, so in a shaped layout they switch the workspace to **Free tiling** and say so, with **Undo**.
- Switching to a hidden workspace shows it already in shape, without windows sliding into place.

## Keep layout off

Windows stay where you put them. New windows open where their app puts them and are not snapped automatically (the former **Auto-snap new windows** option is gone; turn Keep layout on instead).

- Picking a layout (a thumbnail, **Next** / **Previous**, `⌃⌥\` Arrange now or `arrange <layout-id>`) arranges the windows once. Each window goes to the slot nearest to it (the smallest total movement), so windows keep their left-to-right order. Applying the same layout again keeps each window in its own slot.
- **Undo last arrangement** (also **Undo** in the message, and `⌘Z` in the panel) restores the frames from before the last arrangement or snap, up to 20 steps per workspace. An arrangement that moves nothing adds no step.
- Some apps refuse sizes below their minimum (Finder will not go narrower than about 580 points), so with many windows some slots overlap or reach past the screen edge, where macOS pushes the window back.

A layout gives the same window positions in both states, apart from app minimum sizes, so you can arrange once and turn Keep layout on later without anything jumping.

## Layouts

One list serves both states, inside AeroSpace's gaps, and it is the same in the panel, the inspector and **Settings → Layouts**: six layouts and **More**.

**Free tiling** · **Main window** · **Even split** · **Grid** · **Centered main** · **Scrolling** · **More** (Maximize all · Cascade · your custom layouts)

- **Main window** is one large window with the others stacked beside it (*Main and stack*) or below it (*Main on top*). **Even split** gives every window the same size, side by side (*Columns*) or stacked (*Rows*). **Grid** puts windows in rows and columns. **Centered main** puts the main window in the middle and the others on both sides, or above and below.
- **The direction follows the screen**: side by side on a landscape display, stacked on a portrait one. When such a workspace shows on a display of the other shape (a display unplugged, the lid closed, waking from sleep, or moving the workspace), it turns with it: at once with Keep layout on, at the next arrangement with it off. The line under the layouts says which way the workspace runs and whether it follows the screen.
- **Change to stacked** or **Change to side by side** (the button on the direction line, like `⌥\` in the starter config) fixes the other direction, which then stays on every display. **Flipping back to the direction the screen gives follows the screen again**, so there is no separate setting: if the line says *fixed*, flip until it says *follows the screen*. A workspace upgraded from an earlier version keeps exactly what it had: a stored *Main and stack* stays side by side on a portrait display, and counts as a fixed direction until you flip it.
- Commands that name a direction (`arrange columns`, `arrange main-top`, `layout h_tiles`, `layout vertical` and the like) fix that direction, as before. Toggles (the direction button, `arrange flip`, `layout horizontal vertical`) follow the rule above.
- **More** opens in place under the six, with *Maximize all*, *Cascade*, your custom layouts and **Custom…**, which opens **Settings → Layouts**. When a workspace uses one of them, it shows in More's place, so you see it without opening More.
- **Free tiling** is stock AeroSpace: the tree splits wherever windows open, and `join-with`, `split` and `default-root-container-layout` behave as configured. It needs Keep layout on, so it is dimmed while Keep layout is off. **Settings → Window behaviour → Free tiling options** sets the shape and direction of new Free tiling workspaces.
- **Scrolling** lines the windows up in one long row. New windows open as a new column next to the focused one, half the screen wide on a landscape display. On a portrait one a column takes the full width, and a new window opens below the focused one if that is alone in its column, so you see two at a time. Nothing gets narrower because of a new window. The row moves sideways only as far as needed to show the window with the focus. A line in the panel says how many windows are out of view on the left and right. It needs Keep layout on, and has no direction to change. See [Scrolling workspaces](#scrolling-workspaces).
- **Cascade** and custom layouts that can't be cut into tiles can only be arranged once. While Keep layout is on they are dimmed; **Settings → Layouts** marks each custom layout **Can be kept** or **This layout can only be arranged once**.
- **Main and stack**, **Main on top** and **Centered main** put the focused window in the main slot when arranging once.
- Dialogs and windows you left out of layouts are never moved.
- **Next** / **Previous** steps through the list in the panel's order and stores the layout for the workspace (with Keep layout on, only layouts that can be kept). A new layout starts following the screen.
- The direction button works in both states. *Maximize all*, *Cascade*, custom layouts and Free tiling have no direction.
- **Use this layout** for all workspaces copies the direction too: following the screen, or the fixed one.

**Your layouts** live in `~/Library/Application Support/WorkspaceMenu/layouts.json`. On **Settings → Layouts**, **Save current arrangement…** turns the windows of the focused workspace into a layout (WorkspaceMenu's own windows are never included), **New column layout** takes ratios such as `1:2:1`, and layouts can be renamed or deleted with Undo. You can also edit the file; it is reloaded while the page is open:

```json
{
  "layouts": [
    { "id": "three-columns", "name": "Three columns 1:2:1", "columns": [1, 2, 1] },
    { "id": "reading", "name": "Reading", "slots": [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]] }
  ]
}
```

`columns` holds 1 to 12 weights. `slots` holds up to 24 rectangles `[x, y, width, height]` as fractions of the workspace, top-left origin. With fewer windows than columns, the leading columns fill the width. Extra windows share the last slot, stacked vertically. Invalid entries are listed on the Layouts page and skipped. While the file has errors, WorkspaceMenu never rewrites it: adding or removing layouts is refused until you fix it. Ids are ASCII; a name that would clash with an `arrange` keyword or a built-in layout gets a `custom-` prefix, and a taken id gets a number. If a layout a workspace uses disappears, the workspace uses Main window, following the screen.

## One workspace, or all of them

Each workspace has only its own state: Keep layout on or off, and a layout. The last thing you did applies, and the panel shows it. There is no default to follow.

| To | Do | Result |
| --- | --- | --- |
| Change one or a few workspaces | Use their own switch or layout: the panel, the inspector, a context menu, the direction button, `⌃⌥M` or the CLI | Only those change |
| Change all | **Keep layout in all** or **Keep none** (next to the panel's Keep layout switch, in **Settings → Window behaviour**, or `⌃⌥⇧M`), or **Use this layout** for the selected workspace's layout | Every workspace changes and stays that way, also after a restart. You can still change a single workspace afterwards |
| Go back | **Restore previous** | Every workspace returns to what it was before the last change to all, including workspaces you changed one by one since |

- `⌃⌥⇧M` turns Keep layout off everywhere when any workspace keeps its layout, and on everywhere otherwise.
- Several changes to all in a row (on, off, on) are undone together by **Restore previous**. A change to all after you changed a single workspace starts a new restore point. **Restore previous** shows only when it would change something, and it has **Undo** like every other change.
- A workspace you haven't used yet starts like the last change to all. On a new install that is Keep layout on with Follow screen.
- Turning all off leaves windows where they are. Turning all on tiles the visible workspaces at once and the others without visible movement.
- **Reset workspace…** clears a workspace's Keep layout, its layout and its display, with Undo.
- Example: workspace 1 keeps *Main and stack* for coding, 2 keeps *Columns* for reading papers, 3 leaves chat windows where you put them, and 4 keeps a custom three-column layout. **Keep none** before a screen share frees them all; **Restore previous** brings each one back.

Choices are stored by workspace name and restored when WorkspaceMenu starts, before the engine sees the first window, so a workspace with Keep layout off is never tiled at startup.

## Shortcuts and command line

With built-in tiling and no existing config, the [starter bindings](../WorkspaceMenu/default-config.toml) work immediately. `⌥1–9` switches workspaces, `⌥⇧1–9` moves the window and follows it, and `⌥Tab` switches back. Use `⌥F` to maximize or restore, `⌥T` to float or exclude, `⌥H/J/K/L` to focus, `⌥⇧H/J/K/L` to move, `⌃⌥H/J/K/L` to join a window with the one beside it, `⌥-` / `⌥=` to resize, and `⌥/` / `⌥\` to change layout or direction. `⌥⇧;` enters service mode. Press `Esc` to reload and return. Existing configurations take priority. Check `⌘/` in the main window for your actual bindings.

**Settings → Shortcuts** lists every action. Existing `aerospace.toml` bindings for `layout tiles`/`horizontal` (`⌥/` next layout, `⌥\` flip direction; previous layout, `arrange prev`, has no default key), `layout floating tiling` (`⌥T`) and `flatten-workspace-tree`/`balance-sizes` are reused directly; WorkspaceMenu never seeds duplicate shortcuts on top of them. Built-in defaults (`⌃⌥M` Keep layout on or off, `⌃⌥⇧M` the same for all workspaces, `⌃⌥\` Arrange now, `⌃⌥Z` Undo last arrangement, plus `⌃⌥]` only if your config has no next-layout key) are seeded once where not already covered, and **Restore defaults** re-applies them anytime. Shortcuts you recorded for the former behaviour actions keep working: they now turn Keep layout on or off. Press a combination with ⌘, ⌥ or ⌃, or a function key; Escape cancels and Delete removes the shortcut. A binding in your configuration always keeps its keys: a matching shortcut is refused and is not registered. This is checked again after `reload-config`. If another action already uses the keys, WorkspaceMenu asks before moving them.

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Workspaces** for Back and Forward or **Forward only** to keep Back in your browser. To set a button yourself, click what it does now: a list with a search opens, with every key of your `aerospace.toml`, every action of WorkspaceMenu, **Last used workspace** and any other keys, such as `⌘C`. **Add a button…** takes any other button of your mouse, also with `⌃`, `⌥` or `⇧` held, and **Hold and move** gives a button four more actions. Under **Trackpad**, below it, swipes and taps with three or four fingers can do the same things. The [manual](manual.md#built-in-mouse-buttons-zero-external-tools) has the details. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required. Side buttons cycle only occupied numbered desktop workspaces on the pointer’s display. With fewer than two such workspaces, while paused or offline, or while holding `⌘`, clicks pass through to the app. Last used workspace isn't tied to the pointer's display; until you have switched workspaces once, its click passes through too.

The bundled CLI adds two commands. **Restore previous** has no default shortcut; record one in **Settings → Shortcuts** or bind the command. You can bind them in your own configuration, for example `alt-shift-m = 'window-mode keep-layout'`.

| Action | Command |
| --- | --- |
| Keep layout on or off | `window-mode keep-layout` |
| Turn Keep layout on / off | `window-mode keep-layout-on`, `window-mode keep-layout-off` |
| Keep layout in all workspaces / in none / on or off for all | `window-mode keep-layout-all`, `window-mode keep-layout-none`, `window-mode keep-layout-all-toggle` |
| Restore every workspace as before the last change to all | `window-mode restore-previous` |
| Use a layout in all workspaces | `arrange all:<layout-id>`, for example `arrange all:columns` or `arrange all:free` |
| Float / Return to layout | `window-mode toggle-floating` |
| Use a layout: kept with Keep layout on, arranged once with it off | `arrange <layout-id>`: `follow-screen` (Main window) and `even-split` (Even split) follow the screen; `main-left`, `main-top`, `columns` and `rows` fix a direction; `grid`, `centered`, `maximize`, `cascade` and custom ids as before |
| Next / Previous layout | `arrange next`, `arrange prev` |
| Flip side by side ⇄ stacked | `arrange flip` |
| Use the workspace's layout now | `arrange apply` |
| Undo last arrangement | `arrange undo` |
| Free tiling | `arrange free` |
| Scrolling | `arrange scrolling` |
| Make the focused window the main one | `arrange promote` |

The former commands still work: `window-mode automatic` turns Keep layout on, `window-mode on-demand` and `window-mode native` turn it off, and `window-mode toggle` and `window-mode cycle` switch it. Both commands act on the focused workspace, or on `--workspace <name>`; the ones for all workspaces act on every workspace. They work only while WorkspaceMenu runs its built-in engine. Stock AeroSpace does not know them. Their results show in the heads-up, and each change of Keep layout or layout has **Undo** (⌘Z), which restores exactly what was stored before.

### Scrolling workspaces

The usual shortcuts and commands work on the row:

| Command | What it does in a scrolling workspace |
| --- | --- |
| `focus left` / `right` | Goes to the next column and scrolls to it |
| `move left` / `right` | Moves the window or its column along the row; at the end of the row, on to the next display |
| `join-with left` / `right` | Puts the window on top of or below those in the next column |
| `resize` | Changes the width of the column, or the height of a window in a stack |
| `fullscreen` | Full width and back |
| `balance-sizes`, `flatten-workspace-tree`, `swap` | The same as elsewhere, on the columns |
| `arrange width-next` | The next column width |
| `arrange center-column` | Puts the column in the middle of the screen |
| `arrange first-column`, `arrange last-column` | Goes to the first or last column |

The keys go on to another display with `--boundaries all-monitors-outer-frame`; the manual says [which one](manual.md#direction-keys-and-several-displays).

At the edge of the screen a column that doesn't fit completely shows the part that does. Beside another display it does so only if more than half of it is on this one, and only with **Displays have separate Spaces** on in System Settings → Desktop & Dock, the macOS default. Otherwise it stays out of view until you go there, so that it never shows on the other display. The row then stops where its columns fill the display best, with all of the focused one in view. Where macOS can't draw the next column beside the other display, a picture of it stands in its place; click it to go there. That needs Screen Recording and Slide or Soft; the picture stays in memory. Without it, and with no other column to see, the focused one stands in the middle.

`split`, directions such as `layout vertical`, and `join-with up` / `down` have no meaning there. They change nothing and say why. With the mouse, dragging the edge of a window changes its column only, and a window dropped on another one takes its place. Widths, stacks and the position of the row are kept through a restart. After the Mac itself restarts, windows come back one by one, so the row may stand at another position, with the focused window in view.

## Upgrading from the three window behaviours

Earlier versions had three window behaviours. They are converted once, when WorkspaceMenu first starts:

| Before | Now |
| --- | --- |
| **Auto-tile** | Keep layout on with **Free tiling**: the same tree as before. Pick a shaped layout to start keeping it. |
| **Arrange by layout** | Keep layout off, with its layout kept. New windows are no longer snapped automatically; turn Keep layout on if you want that. |
| **Manual** | Keep layout off. Windows can now snap when you drag them; turn off **Snap windows while dragging** if you don't want that. |

Each workspace keeps its Keep layout state and layout as its own setting, including workspaces that followed the default. Workspaces you haven't used yet start the way your default made them start. Your settings stay readable by the previous version if you go back.

For this release you can also bring the three behaviours back without downgrading: run `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false` and quit and reopen WorkspaceMenu. `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` turns Keep layout back on. The next version removes this switch.

On a new install without an `aerospace.toml`, workspaces keep their layout with **Follow screen**: once you grant access, the windows of the current desktop tile. The setup card's first step, **Keep layout in all workspaces**, says so before you grant access; turn it off there to leave windows in place. A new install with an existing `aerospace.toml` keeps layouts with **Free tiling**, so your config's tree settings apply.

## Float a window, or return it to the layout

The **Float / Return to layout** shortcut (`⌥T` in the starter config) does the right thing for the focused window:

- **Keep layout on:** the first press floats it where it is; the next returns it to the layout.
- **Keep layout off:** the first press leaves it out of snapping and layouts; the next lets it join them again. It keeps floating either way, and stays floating if Keep layout is turned on later.
- A `layout floating` command or `on-window-detected` rule has the same effect: the window floats and layouts leave it alone. `layout tiling` in a workspace that keeps its layout clears it.

In a workspace that keeps its layout, the panel marks the card of a window you floated **Floating**; dialogs and windows floated by an `on-window-detected` rule or an app rule get no mark. A line under the layouts names the window ("YouTube is floating") with **Return**, or counts several ("3 windows are floating") with **Return all**; the others stay floating. Right-click a card for **Float this window** or **Return to layout**, with the shortcut shown when one is bound. Floating or returning a window with the shortcut or the panel shows a short message with the app's icon and the key that undoes it ("YouTube is floating  ⌥T Return"). Turn the message off outside the panel with **Settings → General → Show a heads-up for shortcut actions**.

**A maximized window that covers others.** `fullscreen` (`⌥F` in the starter config) makes a tiled window fill the display, on top of the others. When you come back to such a workspace after more than a minute, or the screen wakes or is unlocked while it shows, a message says so once: "YouTube Music is maximized and covers 2 windows", with `⌥F Restore` when the key is bound and acts on that window. The panel's line under the layouts says the same for as long as it lasts, also right away, with **Restore**; it comes before the line about floating windows, which returns once the window is restored. Pressing `⌥F` to maximize shows "YouTube Music is maximized" with the key; going back shows nothing. WorkspaceMenu never restores the window by itself, but it returns to its place when you focus another tiled window of the workspace, as before. Windows stacked behind it by Maximize all are not counted, and macOS fullscreen windows and workspaces with Keep layout off get no such line. The heads-up setting above turns these messages off outside the panel too.

### Always do this

A picture-in-picture window, a dialog or an overlay usually wants to float every time. Right after you leave a window out, the message offers two choices for ten seconds:

- **Windows like this one** adds a rule for this app's windows whose title contains this window's title, so a Safari *Picture in Picture* window floats without floating every Safari window. Disabled when the window has no title.
- **Every <App> window** adds a rule for all of that app's windows.

To change the title text, target **Any app** by title, or pick a different action, use **Settings → App rules**. Rules are written to your config file as `[[on-window-detected]]` and go first, so they take effect. **Undo** removes the rule and leaves open windows as they are. **Settings → App rules → Suggested** lists the last three windows you left out.

## Stage Manager

Stage Manager follows the desktop workspaces underneath macOS fullscreen windows.

Stage Manager shrinks windows and stacks them in a strip, which fights a kept layout, but it is one switch for the whole Mac. WorkspaceMenu therefore turns it off while any visible desktop workspace, on any display, keeps its layout, and puts your own setting back when no visible desktop workspace does, when tiling is paused and when WorkspaceMenu quits. Since new installs keep layouts by default, Stage Manager is turned off on a new install as soon as tiling starts. Every change caused by something you did is named in its message, for example *Workspace 6 keeps its layout · Stage Manager turned off*. The setting is remembered across a crash and restored on the next launch. It only changes when that answer changes, so turning Stage Manager on by hand in a tiling workspace stays that way until the next such change. If Stage Manager is already off, it is never turned on. Turn this off with **Turn off Stage Manager while a workspace tiles** under **Settings → General**, which explains the rule; your setting comes back at once. **Settings → Health** shows which workspace keeps it off.

## macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. A workspace that keeps its layout tiles eligible windows; otherwise restored sizes stay on screen. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

## How switching stays safe

One engine places desktop windows. macOS manages native fullscreen windows. Workspaces with Keep layout off keep normal windows in AeroSpace's floating container, which AeroSpace never resizes; WorkspaceMenu only sets frames when you snap or pick a layout. No second layout engine runs.

- **Keep layout on → off.** Tiled windows become floating where they are, with the same position, size, focus and workspace. Nothing flickers.
- **Keep layout off → on.** Windows that floated only because Keep layout was off join the tree in the slots nearest to them, and the engine keeps the layout. Dialogs, windows you floated yourself and windows you kept out of layouts stay floating.

Every layout pass applies each workspace's Keep layout first. A window that moves into another workspace, by command, by mouse or by a configuration rule, follows the target workspace's setting. On quit, WorkspaceMenu leaves visible windows of workspaces with Keep layout off where they are and restores hidden windows to view.

## Limitations

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, how many workspaces keep their layout, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

These come from how AeroSpace works and cannot be bypassed reliably:

- **The separate AeroSpace app** has no Keep layout or layouts. It tiles new windows before an outside client can react, and its `layout floating` command resizes windows to an older size. There is no command to read or set a floating window's frame. Use built-in tiling for them; the panel and the settings pages show **Switch…** where they need it. Display pins, spacing, App rules and workspace shortcuts still work.
- **Keep layout off is native within a workspace.** AeroSpace implements desktop workspaces by moving ordinary windows of hidden workspaces to a screen corner and moving them back later. Positions come back proportionally and are clamped to the screen. A floating window that ends up on another display's visible desktop workspace is moved back to its own workspace's display. Dragging a window to another display moves it to that display's workspace. When a window closes, focus moves to the workspace's most recent window.
- **Navigation & window commands with Keep layout off.** `focus left/right/up/down` uses true 2D spatial navigation across floating windows (crossing monitor boundaries when configured), `fullscreen` cleanly toggles maximize/restore, `resize` resizes floating windows directly within monitor bounds, `move` / `swap` move or swap the focused window across adjacent layout slots (undoable), and `flatten-workspace-tree` / `balance-sizes` re-apply the workspace layout. `focus dfs-next/dfs-prev` remains tiling-tree-based.
- **Restarts.** Built-in tiling puts every window back in its workspace after WorkspaceMenu restarts. After the Mac itself restarts it recognizes windows by app, title and size, for up to three minutes, so two windows that look the same may swap places; see [After a restart, an update or a crash](manual.md#after-a-restart-an-update-or-a-crash). The separate AeroSpace app doesn't remember which workspace a window was on: its windows join the workspace each display shows.
- **Configuration rules.** `on-window-detected` rules that run `layout tiling` fail in workspaces with Keep layout off. The window keeps floating.
- **Names.** Settings follow workspace names. A different workspace with the same name gets the same settings.

## 简体中文

[返回首页](../README.zh-CN.md) · [新手引导](getting-started.zh-CN.md) · [完整用户手册](manual.zh-CN.md)

使用**内置平铺**时，所有桌面工作区用法相同：窗口随时可以吸附进工作区的布局，每个工作区有一个开关**保持布局**，决定要不要一直维持这个布局。随时可以切换，无需重启 WorkspaceMenu 或其他应用。保持布局和布局由 WorkspaceMenu 保存，不写入你的 AeroSpace 配置文件。

| 保持布局 | 效果 |
| --- | --- |
| **开** | 工作区平铺。窗口进入布局的槽位，新建、关闭或移动窗口时一直保持这个形状。 |
| **关** | 窗口留在你放的位置。拖动即可吸附，选一个布局可以排一次。 |

### 吸附

所有工作区都能吸附。把窗口拖到屏幕边缘或角落，预览会显示它将占据的工作区布局槽位（**全部最大化**和**层叠**用半屏、四分屏或最大化）。拖动时按住 **⌥** 会显示全部槽位，可以直接拖入任意一个。在**设置 → 窗口行为**中关闭**拖动窗口时自动吸附**即可停用拖动吸附。

在开始拖动的屏幕上，对准高亮槽位松手。移出吸附区域或跨屏松手会取消吸附。要在另一块屏幕吸附，请在那块屏幕上重新拖动。保持布局关时，每次吸附都会记一步撤销。保持布局开时，把窗口拖到另一个窗口上会交换两者。

### 保持布局：开

工作区使用 AeroSpace 平铺树，引擎让树一直保持所选布局的形状：

- **新窗口**直接出现在自己的槽位，不会先出现在别处再跳过去。在**主窗口与堆叠**和**主窗口在上**中，新窗口加到堆叠末尾，主窗口不变。
- **关闭窗口**后其余窗口补位，形状不变。
- **调整大小**（`⌥-` / `⌥=` 或拖动窗口边缘）时邻居跟着变。你调好的比例（例如更宽的主窗口）在开关窗口后保持不变。`balance-sizes` 重新均分。
- **移动：** `⌥⇧H/J/K/L` 或把窗口拖到另一个窗口上，会在槽位之间交换窗口，形状不变。到了边缘，`move --boundaries all-monitors-outer-frame …` 会继续去相邻的显示器，保持布局开着或关着都一样。
- **App 自己挪动窗口**（例如恢复上次的位置）时，会被拉回槽位。
- `arrange promote` 把当前窗口设为主窗口。它没有默认快捷键，可以在**设置 → 快捷键**中录制。
- `join-with` 和 `split` 会手动改树，所以在有形状的布局里执行时，会把工作区切到**自由平铺**并给出提示，可**撤销**。
- 切到隐藏的工作区时，它已经是正确的形状，不会有窗口滑动补位。

### 保持布局：关

窗口留在你放的位置。新窗口出现在 App 自己放的位置，不会自动吸附（原来的**新窗口自动按布局吸附**选项已移除，想要这样请打开保持布局）。

- 选一个布局（缩略图、**下一个** / **上一个**、`⌃⌥\` 立即排列或 `arrange <布局 id>`）会排列一次。每个窗口进入离它最近的槽位（总移动量最小），因此窗口保持从左到右的顺序。再次应用同一布局时，每个窗口留在自己的槽位。
- **撤销上次排列**（也可以用消息中的**撤销**，或在面板中按 `⌘Z`）会恢复上次排列或吸附之前的窗口位置，每个工作区最多 20 步。没有移动窗口的排列不计入撤销。
- 有些应用不接受小于其最小尺寸的大小（访达宽度不小于约 580 点），窗口很多时部分槽位会重叠或超出屏幕边缘，macOS 会把窗口推回屏幕内。

同一个布局在两种状态下的窗口位置相同（App 最小尺寸限制除外），所以你可以先排一次，之后再打开保持布局，窗口不会跳动。

### 布局

开关两种状态共用一份布局列表，都在 AeroSpace 间距内排列；面板、检查器和**设置 → 布局**里都是同一份：六种布局加**更多**。

**自由平铺** · **主窗口** · **平分** · **网格** · **居中主窗口** · **卷轴** · **更多**（全部最大化 · 层叠 · 你的自定义布局）

- **主窗口**是一个大窗口，其余窗口叠在旁边（主窗口与堆叠）或下面（主窗口在上）。**平分**让每个窗口一样大，左右并排（等宽分列）或上下排列（等高分行）。**网格**把窗口排成行和列。**居中主窗口**把主窗口放在中间，其余窗口在左右两边或上下。
- **方向跟随屏幕**：横屏左右排，竖屏上下排。这样的工作区在形状不同的屏幕上显示时（拔掉显示器、合盖、睡眠唤醒或移动工作区），方向跟着变：保持布局开时立即变，关时在下次排列时生效。布局下面的一行会写出工作区现在是左右排还是上下排，以及是否跟随屏幕。
- **改成上下排**或**改成左右排**（方向那一行的按钮，和初始配置的 `⌥\` 一样）会固定成另一个方向，之后在任何屏幕上都不变。**翻回屏幕本来的方向，就重新跟随屏幕**，所以不需要单独的设置：那一行写着“固定”时，翻到它写“跟随屏幕”为止。从旧版本升级的工作区保持原样：存着的“主窗口与堆叠”在竖屏上仍然左右排，算作固定方向，直到你翻转它。
- 指明方向的命令（`arrange columns`、`arrange main-top`、`layout h_tiles`、`layout vertical` 等）照旧固定那个方向。切换类的操作（方向按钮、`arrange flip`、`layout horizontal vertical`）遵循上面的规则。
- **更多**在六种布局下方原地展开，里面是全部最大化、层叠、你的自定义布局和**自定义…**（打开**设置 → 布局**）。工作区用着其中一个时，它会显示在“更多”的位置上，不用展开也能看到。
- **自由平铺**就是原版 AeroSpace：窗口在哪里打开就在哪里分割，`join-with`、`split` 和 `default-root-container-layout` 按配置工作。它需要打开保持布局，关时显示为灰色。**设置 → 窗口行为 → 自由平铺选项**设置新的自由平铺工作区的形状和方向。
- **卷轴**把窗口排成一长条。新窗口在当前窗口旁边单独成一列，横屏上占半个屏幕宽。竖屏上一列占满宽度，当前窗口独占一列时，新窗口就开在它下面，一次能看到两个。其他窗口不会因为新窗口变窄。只在需要露出当前窗口时才横向滚动，而且只滚动刚好够的距离。面板里有一行写着左边和右边还有几个窗口没露出来。它需要打开保持布局，也没有方向可改。用法见[卷轴工作区](#卷轴工作区)。
- **层叠**和不能切分成平铺的自定义布局只能排一次。保持布局开时它们显示为灰色；**设置 → 布局**为每个自定义布局标出**可以保持**或**这个布局只能排一次**。
- 排一次时，“主窗口与堆叠”“主窗口在上”和“居中主窗口”会把当前窗口放在主位置。
- 对话框和不参与布局的窗口不会被移动。
- **下一个** / **上一个**按面板里的顺序选择相邻布局并为该工作区保存（保持布局开时只在可以保持的布局之间切换）。新选的布局先跟随屏幕。
- 方向按钮在两种状态下都可用。全部最大化、层叠、自定义布局和自由平铺没有方向。
- 对所有工作区**都用这个布局**时，方向也一起复制：跟随屏幕，或者同样的固定方向。

**你的布局**保存在 `~/Library/Application Support/WorkspaceMenu/layouts.json`，格式见上文。在**设置 → 布局**中，**保存当前排列…**会把当前工作区的窗口保存为布局（不包括 WorkspaceMenu 自己的窗口），**新建分栏布局**接受 `1:2:1` 这样的比例，布局可以重命名或删除，均可撤销。也可以直接编辑文件，页面打开时会自动重新读取。`columns` 为 1 至 12 个权重，`slots` 为最多 24 个 `[x, y, 宽, 高]` 比例矩形，以左上角为原点。窗口少于列数时，前几列按比例占满宽度，多出的窗口共享最后一个槽位并纵向排列。无效条目会在布局页列出并被跳过。文件有错误时 WorkspaceMenu 不会改写它，在修正之前无法添加或删除布局。布局 id 只含 ASCII 字符；与 `arrange` 关键字或内置布局重名时会加上 `custom-` 前缀，id 已存在时会追加数字。工作区使用的布局被删除后，会改用跟随屏幕的**主窗口**。

### 单个工作区，或所有工作区

每个工作区只有自己的状态：保持布局开或关，以及一个布局。以最后一次操作为准，面板会显示出来。没有需要跟随的默认。

| 想要 | 操作 | 结果 |
| --- | --- | --- |
| 修改一个或几个工作区 | 用它们自己的开关或布局：面板、检查器、右键菜单、方向按钮、`⌃⌥M` 或命令行 | 只有这些工作区改变 |
| 修改全部 | **都保持布局**或**都不保持**（在面板的保持布局开关旁、**设置 → 窗口行为**中，或 `⌃⌥⇧M`），或对所选工作区的布局点**都用这个布局** | 每个工作区都改变并一直保持，重启后也一样。之后仍可单独修改某个工作区 |
| 回到之前 | **恢复之前** | 每个工作区回到上次修改全部之前的样子，包括之后单独改过的工作区 |

- 有任何工作区保持布局时，`⌃⌥⇧M` 在所有工作区关闭保持布局，否则在所有工作区打开。
- 连续几次修改全部（开、关、开）会被**恢复之前**一起撤回。单独改过某个工作区后再修改全部，会建立新的恢复点。**恢复之前**只在会改变什么时才显示，并且和其他更改一样可以**撤销**。
- 还没用过的工作区按上一次修改全部的方式开始。新安装时为保持布局开、**跟随屏幕**。
- 全部关闭时窗口留在原处。全部打开时，可见的工作区立即平铺，其他工作区在看不到移动的情况下平铺。
- **重置工作区…**会清除它的保持布局、布局和显示器设置，可撤销。
- 例如：工作区 1 保持“主窗口与堆叠”写代码，2 保持“等宽分列”读论文，3 的聊天窗口留在你放的位置，4 保持自定义三栏布局。共享屏幕前点**都不保持**，它们都会放开；点**恢复之前**，每个都会回来。

设置按工作区名称保存，在引擎识别第一个窗口之前恢复，因此保持布局关的工作区在启动时不会被平铺。

### 快捷键与命令行

使用内置平铺且没有现有配置时，[初始快捷键](../WorkspaceMenu/default-config.toml)可直接使用。`⌥1–9` 切换工作区，`⌥⇧1–9` 移动窗口并跟随，`⌥Tab` 回到刚才的工作区。`⌥F` 最大化或还原，`⌥T` 让窗口浮动或放回布局，`⌥H/J/K/L` 聚焦，`⌥⇧H/J/K/L` 移动，`⌃⌥H/J/K/L` 与旁边的窗口合并，`⌥-` / `⌥=` 调整大小，`⌥/` / `⌥\` 切换布局或方向。`⌥⇧;` 进入服务模式，按 `Esc` 重载配置并返回。已有配置优先，在主窗口按 `⌘/` 查看实际生效的按键。

**设置 → 快捷键**列出所有操作。`aerospace.toml` 中已有的 `layout tiles`/`horizontal`（`⌥/` 下一个布局、`⌥\` 翻转方向；上一个布局 `arrange prev` 没有默认键）、`layout floating tiling`（`⌥T`）与 `flatten-workspace-tree`/`balance-sizes` 会直接复用，绝不重复预置第二套快捷键。内置默认键仅补齐配置文件未覆盖的操作：`⌃⌥M`（开关保持布局）、`⌃⌥⇧M`（所有工作区开关保持布局）、`⌃⌥\`（立即排列）、`⌃⌥Z`（撤销上次排列）；仅当配置文件没有「下一个布局」键时才补充 `⌃⌥]`。随时可点击**恢复默认**。你为原来的窗口行为操作录制的快捷键仍然可用，现在用来开关保持布局。按下包含 ⌘、⌥ 或 ⌃ 的组合键或功能键；按 Esc 取消，按 Delete 清除。配置中的绑定始终优先：相同组合键会被拒绝注册；`reload-config` 后会重新检查。如果组合键已被其他操作使用，WorkspaceMenu 会先询问再移过来。

全新安装时鼠标侧键切换**默认关闭**，升级保留原设置。在**设置 → 快捷键 → 鼠标按键**选择**切换工作区**，后退和前进键就能切换工作区。选**仅前进键**可保留浏览器的后退功能。想自己设置某个键，点一下它现在的功能，会打开一个可以搜索的列表：`aerospace.toml` 里的每个按键、WorkspaceMenu 的每个操作、**回到刚才的工作区**，以及 `⌘C` 这样的任意按键。**添加按键…**可以加上鼠标的其他按键，也可以是按住 `⌃`、`⌥` 或 `⇧` 时的按键；**按住并移动**让一个键多出四个操作。下面的**触控板**里，三指或四指的轻扫和轻点也能做同样的事。详见[用户手册](manual.zh-CN.md#内置鼠标按键零外部软件)。即使使用独立 AeroSpace，也要为 WorkspaceMenu 授予辅助功能权限。无需 Karabiner 或辅助脚本。侧键只循环切换指针所在屏幕上有桌面窗口的数字工作区。这样的工作区不足两个、暂停、离线或按住 `⌘` 时，侧键交给原应用处理。“回到刚才的工作区”不看指针在哪个屏幕；还没切换过工作区时，点击也交给原应用。

内置命令行工具新增 `window-mode` 和 `arrange` 两条命令，用法见上文英文表格，也可以写进你自己的配置，例如 `alt-shift-m = 'window-mode keep-layout'`：`window-mode keep-layout` 开关保持布局，`keep-layout-on` / `keep-layout-off` 打开或关闭，`toggle-floating` 让当前窗口浮动或放回布局；`arrange <布局 id>` 使用该布局（保持布局开时一直保持，关时排一次；`follow-screen`（主窗口）和 `even-split`（平分）跟随屏幕，`main-left`、`main-top`、`columns`、`rows` 固定方向），`next` / `prev` 下一个 / 上一个布局，`flip` 翻转方向，`apply` 立即使用工作区的布局，`undo` 撤销上次排列，`free` 自由平铺，`promote` 设为主窗口。作用于所有工作区的有：`window-mode keep-layout-all` / `keep-layout-none` 在所有工作区打开 / 关闭保持布局，`keep-layout-all-toggle` 在两者之间切换，`restore-previous` 恢复上次修改全部之前的状态，`arrange all:<布局 id>`（例如 `arrange all:columns` 或 `arrange all:free`）让所有工作区使用该布局。**恢复之前**没有默认快捷键，可以在**设置 → 快捷键**中录制，或绑定这条命令。

旧命令仍然可用：`window-mode automatic` 打开保持布局，`window-mode on-demand` 和 `window-mode native` 关闭，`window-mode toggle` 和 `window-mode cycle` 切换。两条命令默认作用于当前工作区，也可用 `--workspace <名称>` 指定；作用于所有工作区的命令作用于每个工作区。只有 WorkspaceMenu 使用内置引擎时可用，原版 AeroSpace 不识别。结果显示在简短提示中；每次更改保持布局或布局都可**撤销**（⌘Z），准确恢复之前保存的内容。

### 卷轴工作区

平时的快捷键和命令照常使用，作用在这一长条上：`focus left` / `right` 到相邻的列并滚动过去；`move left` / `right` 沿长条移动窗口或整列，到了尽头再去相邻的屏幕；`join-with left` / `right` 把窗口叠进相邻的列；`resize` 改变列宽，或一叠窗口里某个窗口的高度；`fullscreen` 占满宽度，再按一次恢复；`balance-sizes`、`flatten-workspace-tree` 和 `swap` 作用于列。另有四条命令：`arrange width-next` 换下一种列宽，`arrange center-column` 让这一列居中，`arrange first-column` / `arrange last-column` 到第一列 / 最后一列。

加上 `--boundaries all-monitors-outer-frame`，这些键还会去另一块显示器，去哪一块见[用户手册](manual.zh-CN.md#方向键与多块显示器)。

屏幕边缘放不下的列会露出放得下的那部分。如果旁边是另一块显示器，只有超过一半在这块屏幕上时才会露出，而且要打开系统设置 → 桌面与程序坞里的**显示器具有单独的空间**（macOS 默认打开）。否则这一列先藏起来，等你过去再显示，不会出现在另一块显示器上。整排窗口会停在各列把屏幕填得最满的位置，当前窗口始终完整露出。macOS 在靠近另一块显示器的地方画不出下一列时，那里会显示它的画面，点一下就过去；这需要“录屏”权限，切换方式选滑动或柔和，画面只留在内存里。没有画面，旁边也没有别的列能露出来时，当前窗口才居中。

`split`、`layout vertical` 这类指定方向的命令和 `join-with up` / `down` 在这里没有意义，不会改变任何东西，并会说明原因。用鼠标拖动窗口边缘只改变那一列；把窗口放到另一个窗口上，两者交换位置。重启应用后，列宽、叠放和滚动位置都会保留。电脑本身重启后，窗口是一个个回来的，滚动位置可能不同，但当前窗口一定露在屏幕上。

### 从三种窗口行为升级

旧版本有三种窗口行为。WorkspaceMenu 首次启动时会一次性转换：

| 以前 | 现在 |
| --- | --- |
| **自动平铺** | 保持布局开，布局为**自由平铺**：平铺树与以前相同。选择有形状的布局后才开始保持它。 |
| **按布局排列** | 保持布局关，保留原来的布局。新窗口不再自动吸附；想要这样请打开保持布局。 |
| **手动摆放** | 保持布局关。现在拖动窗口也能吸附；不想要请关闭**拖动窗口时自动吸附**。 |

每个工作区保留原来的保持布局状态和布局，作为自己的设置，包括原来跟随默认的工作区。还没用过的工作区按你原来的默认开始。如果你退回上一个版本，设置仍然可以读取。

这个版本里，不降级也能换回三种行为：运行 `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false`，然后退出并重新打开 WorkspaceMenu。运行 `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` 可以重新启用保持布局。下个版本会去掉这个开关。

没有 `aerospace.toml` 的新安装默认保持布局，布局为**跟随屏幕**：授予权限后，当前桌面的窗口会马上平铺。新手引导的第一步**所有工作区保持布局**会在授权之前说明这一点；想让窗口留在原处，在那里关掉它。已有 `aerospace.toml` 的新安装默认保持布局，布局为**自由平铺**，按你配置中的平铺树设置工作。

### 让窗口浮动，或放回布局

**浮动 / 放回布局**快捷键（初始配置为 `⌥T`）会按当前窗口的状态做对应的事：

- **保持布局开：** 第一次按让它原地浮动，再按一次把它放回布局。
- **保持布局关：** 第一次按让它不参与吸附和布局，再按一次让它重新参与。窗口始终保持浮动，之后打开保持布局也仍然浮动。
- 通过 `layout floating` 命令或 `on-window-detected` 规则设为浮动的窗口效果相同：窗口浮动，布局不移动它。在保持布局的工作区执行 `layout tiling` 可取消。

在保持布局的工作区里，面板把你让它浮动的窗口的卡片标为**浮动中**；对话框和被 `on-window-detected` 规则或应用规则浮动的窗口不标。布局下方有一行写出窗口的名字（“YouTube 在浮动”）并提供**放回**，几个时写数量（“3 个窗口在浮动”）并提供**全部放回**；其余窗口保持浮动。在卡片上点右键有**浮动这个窗口**或**放回布局**，绑定了快捷键时会写出来。用快捷键或面板浮动或放回窗口时会短暂显示一条消息，带应用图标和撤销它的按键（“YouTube 已浮动  ⌥T 放回”）。面板外的这条消息可以在**设置 → 通用 → 使用快捷键时显示提示**里关掉。

**最大化的窗口盖住了别的窗口。** `fullscreen`（初始配置里是 `⌥F`）让一个平铺的窗口铺满屏幕，盖在其他窗口上面。离开一分钟以上再回到这样的工作区，或者屏幕唤醒、解锁时它正显示着，会提示一次：“YouTube Music 已最大化，盖住了 2 个窗口”；绑定了按键而且按键作用在这个窗口上时，后面写出 `⌥F 还原`。只要还盖着，面板里布局下方的那一行就写着同样的话（不用等一分钟），并提供**还原**；它排在“在浮动”那一行前面，还原之后才显示浮动的那一行。按 `⌥F` 最大化时显示“YouTube Music 已最大化”和按键，还原时不提示。WorkspaceMenu 不会自动还原窗口；和以前一样，切到这个工作区里另一个平铺的窗口时，它会回到原来的位置。在全部最大化里叠在后面的窗口不算被盖住；macOS 原生全屏的窗口和保持布局关的工作区没有这一行。上面的提示开关同样可以关掉面板外的这些消息。

#### 以后总是这样

画中画窗口、对话框或悬浮层通常每次都需要浮动。让窗口不参与排列后，消息中会显示两个选项十秒钟：

- **类似的窗口**为该应用中标题包含此窗口标题的窗口添加规则，例如只让 Safari 的“画中画”窗口浮动，而不是所有 Safari 窗口。窗口没有标题时不可用。
- **所有 <应用> 窗口**为该应用的所有窗口添加规则。

想修改标题文字、改为按标题匹配**任意应用**或更改操作，请到**设置 → 应用规则**。规则以 `[[on-window-detected]]` 写入配置文件并排在最前，确保生效。**撤销**会移除规则，已打开的窗口保持不变。**设置 → 应用规则 → 建议**列出最近三个不参与排列的窗口。

### 台前调度

台前调度依据原生全屏窗口下方的桌面工作区判断。

台前调度会缩小窗口并堆在侧边栏里，和保持布局冲突，但它是整台 Mac 共用的一个开关。因此只要任一显示器上可见的桌面工作区保持布局，WorkspaceMenu 就会关闭台前调度；没有可见桌面工作区保持布局时、暂停平铺或退出 WorkspaceMenu 时，恢复你原来的设置。新安装默认保持布局，所以平铺开始后台前调度就会被关闭。由你的操作引起的每次更改都会在消息中注明，例如“工作区 6 保持布局 · 已关闭台前调度”。即使 WorkspaceMenu 崩溃，下次启动也会恢复。只有这一判断结果变化时才会改动，所以你在平铺工作区里手动打开台前调度，会一直保持到下一次这样的切换。台前调度原本是关的，就永远不会被打开。在**设置 → 通用**中关闭**工作区平铺时关闭台前调度**即可停用（那里也说明了这条规则），你的设置会立即恢复。**设置 → 状态检查**会显示是哪个工作区让它保持关闭。

### macOS 原生全屏空间

使用**内置平铺**时，工作区快捷键、初始快捷键 `⌥Tab` 和鼠标侧键只切换桌面工作区，桌面之间瞬切无需空间动画。想放大窗口又保留瞬切体验，请在工作区内用**最大化**（初始按键 `⌥F`）。绿色按钮或受支持应用中的 `⌃⌘F` 会进入独立的 macOS 空间，进出时仍可能有系统动画。

有原生全屏窗口时，**面板**和**工作区**页才会显示 **N 个系统原生全屏窗口**。分屏浏览的两个窗口分别计数。全屏窗口聚焦时，面板隐藏背后桌面的控制项。若菜单栏自动隐藏，请将指针移到屏幕顶部。

- **全部退出全屏并移至工作区 X** 会收回所有显示器上的全屏窗口。有多个目标时，点击对应可见桌面工作区的按钮。应用逐窗请求退出，通过辅助功能确认已退出并恢复普通桌面归属后再移动。保持布局的工作区会平铺可平铺的窗口，其他工作区保留还原尺寸并将窗口移入屏幕。若应用拒绝退出，请核对结果计数并重试。
- 展开**查看窗口**才会读取窗口标题。**退出全屏**把单个窗口还原到原工作区；macOS 让窗口退出全屏时，可能会把那个应用带到前台。访问单个全屏窗口的**前往**只在工作区页提供：在面板里它会切到那个窗口所在的空间，要去那里请用 `⌘Tab`、调度中心或在触控板上滑动。
- 只想切回桌面并保留应用全屏时，直接切换桌面工作区。若目标为空，WorkspaceMenu 会尝试激活预先锚定在该屏桌面的隐形 AppKit 窗口。若启动时已在全屏空间，或系统无法切换，请滑回桌面或使用调度中心。

独立 AeroSpace 应用沿用自身的全屏处理方式。

脚本可用 `list-workspaces --monitor all --empty no` 查询含有存活平铺或浮动桌面窗口的工作区。`--empty yes`（或 `--empty`）返回互补集合。仅有原生全屏窗口的工作区仍保留为来源，但只轮换在用桌面的脚本会跳过它。初始 `⌥Tab` 回到刚才的桌面工作区，也可返回主动访问过的空桌面。

### 安全切换

桌面窗口由同一个引擎管理，原生全屏窗口交给 macOS 管理。保持布局关的工作区中的普通窗口放在 AeroSpace 的浮动容器中，AeroSpace 不会调整它们的尺寸；只有在你吸附或选择布局时，WorkspaceMenu 才会设置窗口位置。不存在第二个布局引擎。

- **保持布局开 → 关：** 已平铺的窗口原地转为浮动，位置、尺寸、焦点和所属工作区都不变，也不会闪烁。
- **保持布局关 → 开：** 只因保持布局关而浮动的窗口进入离它最近的槽位加入平铺树，之后由引擎保持布局。对话框、你手动设为浮动或不参与布局的窗口保持浮动。

每次布局前都会先应用各工作区的保持布局设置。通过命令、鼠标或配置规则移到其他工作区的窗口，会遵循目标工作区的设置。退出时，保持布局关的工作区中可见的窗口保持原位，隐藏的窗口会恢复显示。

### 限制

反馈问题时，点击**设置 → 状态检查 → 复制诊断报告**。报告包含版本、屏幕尺寸与位置、权限、引擎和侧键状态、保持布局的工作区数量、`Fullscreen windows: N`、`Auto-check updates: true/false`、配置状态及检查摘要，省略名称、路径、窗口标题、窗口 ID 和配置内容。粘贴到议题前请先检查。

以下限制源于 AeroSpace 的工作方式，无法可靠绕过：

- **独立 AeroSpace 应用不支持保持布局和布局。** 它会在外部程序响应之前平铺新窗口，其 `layout floating` 命令会把窗口恢复到旧尺寸，而且没有读取或设置浮动窗口位置的命令。请使用内置平铺；面板和设置页会在需要时提供**切换…**。固定显示器、间距、应用规则和工作区快捷键仍然可用。
- **保持布局关时仅在工作区内是原生的。** AeroSpace 通过把隐藏工作区的普通窗口移到屏幕角落来实现工作区，切回时按比例恢复位置，并限制在屏幕范围内。浮动窗口如果落在其他显示器的可见桌面工作区上，会被移回所属工作区的显示器。把窗口拖到其他显示器会使它归入该显示器的工作区。关闭窗口后，焦点移到该工作区最近使用的窗口。
- **保持布局关时的导航与窗口命令：** `focus left/right/up/down` 在浮动窗口间按真正的 2D 空间方向聚焦（并兼容跨屏）；`fullscreen` 干净地切换最大化与还原；`resize` 可直接缩放浮动窗口；`move` / `swap` 会沿方向移动或与相邻槽位交换（可撤销），`flatten-workspace-tree` / `balance-sizes` 会重新套用工作区布局。`focus dfs-next/dfs-prev` 仍基于平铺树顺序。
- **重新启动：** 使用内置平铺时，WorkspaceMenu 重启后每个窗口都回到原来的工作区。电脑本身重启后，它在三分钟之内按应用、标题和大小来认窗口，所以两个看起来一样的窗口可能互换位置，详见[重启、更新或崩溃之后](manual.zh-CN.md#重启更新或崩溃之后)。独立 AeroSpace 应用不记得窗口原来在哪个工作区，窗口会归入各显示器正在显示的工作区。
- **配置规则：** 在保持布局关的工作区中，执行 `layout tiling` 的 `on-window-detected` 规则会失败，窗口保持浮动。
- **名称：** 设置按工作区名称保存，同名的其他工作区会沿用相同设置。
