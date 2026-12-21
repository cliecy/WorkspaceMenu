# Window behaviour · 窗口行为

[README](../README.md) · [Getting Started](getting-started.md) · [User Manual](manual.md) · [简体中文](#简体中文)

With **built-in tiling**, each desktop workspace has one of three window behaviours. You can switch at any time without restarting WorkspaceMenu or your apps. Window behaviour is saved by WorkspaceMenu, not in your AeroSpace configuration file.

| Behaviour | Tag | What happens |
| --- | --- | --- |
| **Manual** | Manual | Ordinary macOS windows. Nothing is arranged for you. Workspaces, the panel and workspace navigation keep working. |
| **Arrange by layout** | By layout | Windows float freely and stay where you put them, with optional auto-snap for new windows, Moom-style drag-to-snap (edges, corners, or hold `⌥` for all slots), and keyboard layouts/slot moves. |
| **Auto-tile** | Auto | Stock AeroSpace. New windows fill the screen side by side automatically, and the layout reflows when windows open, close or move. Tree layouts and window navigation behave as configured. |

## macOS Fullscreen Spaces

With **Built-in tiling**, workspace shortcuts, starter `⌥Tab` and mouse side buttons switch between desktop workspaces without a macOS Space animation. For a bigger window that stays on your desktop, use **Maximize** (`⌥F` in the starter config). The green button or `⌃⌘F` in supported apps opens a separate macOS Space. Entering or leaving that Space can still animate.

When at least one window is in native fullscreen, the **panel** and **Workspaces** page show **N in macOS Fullscreen**. Split View counts each window. While a fullscreen window has focus, the panel hides controls for the desktop behind it. Move the pointer to the top edge if macOS hides the menu bar.

- **Exit all & bring to Workspace X** collects windows from all displays. If there are several destinations, click the button for a visible desktop. WorkspaceMenu processes windows one at a time, confirms each exit through Accessibility and checks desktop membership before moving it. Manual keeps restored sizes on screen, Arrange by layout applies the saved layout once and Auto-tile tiles eligible windows. If an app refuses, review the counts and retry.
- **Show windows** loads titles only when expanded. **Exit fullscreen** restores one window on its original workspace; macOS may bring that app to the front as the window leaves fullscreen. **Go**, which visits one fullscreen window, is only on the Workspaces page: in the panel it would switch to that window's Space, so use `⌘Tab`, Mission Control or a trackpad swipe instead.
- To leave an app fullscreen, switch to a desktop workspace instead. For an empty desktop, WorkspaceMenu tries a hidden AppKit window anchored to that display. If you launched in fullscreen or macOS cannot switch, swipe back or use Mission Control.

The separate AeroSpace app handles fullscreen independently.

For scripts, `list-workspaces --monitor all --empty no` lists workspaces with live tiled or floating desktop windows. `--empty yes` (or `--empty`) returns the complement. A workspace with only native fullscreen windows stays available as their origin but is skipped by occupied-only cycles. The starter `⌥Tab` returns to the previous desktop, including an intentionally visited empty one.

## First launch

[Install WorkspaceMenu](../README.md#install) on macOS 14 or later. Verify the ZIP against its SHA-256 file before extracting it. For an unverified developer warning on a trusted download, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**. Stop if the checksum fails or macOS reports damage or malware.

New to WorkspaceMenu? With no existing `aerospace.toml`, a fresh install starts in **Manual**. Upgrades keep your settings. If you already have a config, WorkspaceMenu respects it and leaves the existing window behaviour unchanged.

1. **Choose how windows start.** Keep **Manual** to leave windows where you put them. Choose **Change window behaviour** if you want to explore other modes.
2. **Allow Accessibility.** Click **Open Accessibility Settings** to request access and enable WorkspaceMenu in **System Settings → Privacy & Security → Accessibility**. On macOS 27.3 and later the permission is **System & App Protection Override** and the button is **Open Privacy Settings**: click **+** below the list, drag the WorkspaceMenu icon from the small window that appears into the app picker and click **Add**, then choose **Override System Protections** and confirm each item. Tiling needs every app's windows, so **Choose Apps** is not enough. In Manual, granting access leaves existing windows in place.
3. **Switch and come back.** Use the keys shown in setup or the trial buttons. With the starter configuration, press `⌥2` (Option + 2) from workspace 1, then `⌥1` to return. Choose **Done** when ready, or **Set up later** to resume from **Quick guide → Open setup guide**.

In **Settings → Window behaviour**, choose **Manual → Arrange by layout → Auto-tile**. Layout and snap controls are always visible. Expand **Auto-tile defaults** for new workspaces’ shape and direction. Spacing is just below.

## Change the behaviour

With built-in tiling and no existing config, the [starter bindings](../WorkspaceMenu/default-config.toml) work immediately. `⌥1–9` switches workspaces, `⌥⇧1–9` moves the window and follows it, and `⌥Tab` switches back. Use `⌥F` to maximize or restore, `⌥T` to float or exclude, `⌥H/J/K/L` to focus, `⌥⇧H/J/K/L` to move, `⌥-` / `⌥=` to resize, and `⌥/` / `⌥\` to change layout or orientation. In Manual, drag to move windows. Layout, exclusion and tiling commands apply in the other two modes. `⌥⇧;` enters service mode. Press `Esc` to reload and return. Existing configurations take priority. Check `⌘/` in the main window for your actual bindings.

Mouse switching is **off on a new install**. Upgrades keep your setting. Under **Settings → Shortcuts → Mouse buttons**, choose **Switch workspaces** for Back and Forward or **Forward only** to keep Back in your browser. To pick each button yourself, use the **Back button**, **Forward button** and **Middle button** menus (or choose **Custom**): each can go to the previous or next workspace on the pointer's display, open the panel, run any window behaviour or layout action, or keep its normal click. Grant Accessibility to WorkspaceMenu, even with a separate AeroSpace app. No Karabiner or helper script is required.

Side buttons cycle only occupied numbered desktop workspaces on the pointer’s display, including after upgrading. With fewer than two such workspaces, while paused or offline, or while holding `⌘`, clicks pass through to the app. The middle button keeps its normal click unless you give it an action.

- **Panel.** Click the menu bar strip, then click a workspace in the overview to select it (it shows without moving focus). The selected workspace switches between **Auto-tile**, **Arrange by layout** and **Manual** in one click, **Make it the default for all workspaces** changes the default, and on Arrange by layout its layout thumbnails apply a layout. On the focused workspace, **⇆** flips between side by side and stacked (Auto-tile), or between paired layouts such as **Columns** ↔ **Rows** and **Main and stack** ↔ **Main on top**, and turns **Grid** (more columns ↔ more rows) and **Centered main** (others left and right ↔ above and below) in place (Arrange by layout), like `⌥\`. Until you pick a direction, Grid and Centered main follow the screen. Auto-tile shapes, Auto-snap and display pin details are in the main window's **Inspector** and the settings pages.
- **Main window.** Select a desktop workspace to open its inspector: behaviour, shape or layout, display and **Reset workspace…**. Workspaces that are not running can be set too; the choice is used when you go to them. **Settings → Window behaviour** holds the **Default for workspaces**, the list of workspaces that keep their own setting, the default layout, the Auto-tile shape (**Side by side** or **Focus**) and direction for new workspaces, and spacing. **Settings → Layouts** manages your own layouts.
- **Global shortcuts (single set, config first).** **Settings → Shortcuts** lists every action below. Existing `aerospace.toml` bindings for `layout tiles`/`horizontal` (`⌥/` next layout, `⌥\` flip direction; previous layout, `arrange prev`, has no default key), `layout floating tiling` (`⌥T` exclude/include window), and `flatten-workspace-tree`/`balance-sizes` are reused directly in **Arrange by layout** — WorkspaceMenu never seeds duplicate shortcuts on top of them. Built-in defaults (`⌃⌥M` Switch Auto-tile ↔ Arrange by layout, `⌃⌥\` Arrange now, `⌃⌥Z` Undo last arrangement — plus `⌃⌥]` only if your config has no next-layout key) are seeded once where not already covered, and **Restore defaults** re-applies them anytime. Press a combination with ⌘, ⌥ or ⌃, or a function key; Escape cancels and Delete removes the shortcut. A binding in your configuration always keeps its keys: a matching shortcut is refused (naming the config binding when known) and is not registered. This is checked again after `reload-config`. If another action already uses the keys, WorkspaceMenu asks before moving them.
- **Command line and AeroSpace bindings.** The bundled CLI accepts two extra commands. You can bind them in your own configuration, for example `alt-shift-m = 'window-mode cycle'`.

| Action | Command |
| --- | --- |
| Switch between Auto-tile and Arrange by layout | `window-mode toggle` |
| Next window behaviour | `window-mode cycle` |
| Use Manual / Arrange by layout / Auto-tile | `window-mode native`, `window-mode on-demand`, `window-mode automatic` |
| Don't arrange / arrange the focused window | `window-mode toggle-floating` |
| Next / Previous layout | `arrange next`, `arrange prev` |
| Undo last arrangement | `arrange undo` |
| Arrange now with the workspace's layout, or a named one | `arrange apply`, `arrange <layout-id>` |
| Move or swap focused window across layout slots | `arrange move-left`, `arrange move-right`, `arrange move-up`, `arrange move-down` |

Both commands act on the focused workspace, or on `--workspace <name>`. They work only while WorkspaceMenu runs its built-in engine. Stock AeroSpace does not know them. Their results show in the heads-up.

Each behaviour change reports one line with **Undo** (⌘Z). Undoing a behaviour change restores exactly what was stored before, including "follows the default".

## Default and per-workspace choices

The **Default for workspaces** applies to every workspace that **follows the default**. A workspace follows the default until you pick something for it.

- Picking a behaviour or a layout for a workspace, from the inspector, a context menu, the panel's **⇆**, a shortcut or `window-mode`, **stores that choice for the workspace, even when it equals the current default.** It reads *Set for this workspace*, and it keeps that behaviour when you change the default later.
- **Use default** makes the workspace follow the default again. **Reset workspace…** clears its behaviour, its layouts and its display, with Undo.
- Changing the default says how many workspaces follow it and how many keep their own setting. **Settings → Window behaviour** lists the workspaces with their own setting, each with **Use default**.
- Example: workspace 1 Auto-tile for coding, 2 Arrange by layout for reading papers, 3 Manual for chat, and 4 Arrange by layout with a custom three-column layout. Switching the default from Auto-tile to Manual changes none of them.

Choices are stored by workspace name and restored when WorkspaceMenu starts. A chosen Auto-tile shape is applied again whenever AeroSpace recreates the workspace. Saved behaviours are installed before the engine sees the first window, so a By layout or Manual workspace is never tiled at startup. Choices saved by earlier versions that matched the default keep following the default.

## Layouts

In **Arrange by layout**, layouts arrange the windows of the workspace once, inside AeroSpace's gaps:

Columns · Rows · Grid · Main and stack · Main on top · Centered main · Maximize all · Cascade, plus your custom layouts.

Workspaces that haven't picked a layout use the default layout. Its factory setting, **Follow screen**, is *Main and stack* on a landscape display and *Main on top* on a portrait one. When such a workspace becomes visible on a display of the other shape (a display unplugged, the lid closed, waking from sleep, or moving the workspace), its windows are arranged again for the new shape if **Auto-snap new windows** is on; otherwise the next arrangement uses it. A layout picked for a workspace (in Settings, the inspector, Next / Previous or ⇆) is kept on every display. Upgrades keep a default layout you picked; the old factory default, Columns, becomes Follow screen.

Each window goes to the slot nearest to it (the smallest total movement), so windows keep their left-to-right order. Applying the same layout again to the same windows keeps each window in its slot: nothing moves if the windows are where the layout left them, and a window you moved returns to its own slot. Some apps refuse sizes below their minimum (Finder will not go narrower than about 580 points), so with many windows some slots overlap or reach past the screen edge, where macOS pushes the window back. **Main and stack**, **Main on top** and **Centered main** put the focused window in the main slot. Dialogs and windows you left out of layouts are not moved. **Next** / **Previous** applies the next layout and stores it for the workspace; on an empty workspace it does nothing. **Undo last arrangement** (also **Undo** in the message, and `⌘Z` in the panel) restores the frames from before the last arrangement, up to 20 steps per workspace. An arrangement that moves nothing adds no step. Steps from another behaviour are skipped, and switching a workspace's behaviour clears its history.

In **Auto-tile**, the **Shape** row in the inspector offers five choices: **Side by side**, **Stacked**, **Focus, side by side**, **Focus, stacked** (the focused window gets most of the space; the others show as thin edges), and **Config default** (uses the shape from your config file). Next and Previous cycle through the four shapes, and undo restores the previous one. In **Manual**, layout actions do nothing and say so.

- **Drag-to-snap & Auto-snap.** In **Arrange by layout**, dragging a window to a screen edge or corner shows a preview and snaps it into the matching slot of the workspace's layout (or halves/quarters/maximize for Maximize and Cascade); holding **⌥** while dragging reveals every slot of the workspace's layout so you can drop directly into any slot. Both snaps record an Undo step. With **Auto-snap new windows** enabled (default on, configurable globally under **Settings → Window behaviour** or per workspace in the Inspector), newly opened windows in a visible Arrange-by-layout workspace automatically snap into that workspace's layout while leaving later manual moves untouched.

Release over the highlighted slot on the display where you started dragging. Moving away from the target or releasing on another display cancels the snap. To snap on the other display, start a new drag there. If a workspace is hidden, switch back to it to undo. The undo step stays available. If all its windows have closed, undo leaves the current layout choice intact.

**Your layouts** live in `~/Library/Application Support/WorkspaceMenu/layouts.json`. On **Settings → Layouts**, **Save current arrangement…** turns the windows of the focused workspace into a layout (WorkspaceMenu's own windows are never included), **New column layout** takes ratios such as `1:2:1`, and layouts can be renamed or deleted with Undo. You can also edit the file; it is reloaded while the page is open:

```json
{
  "layouts": [
    { "id": "three-columns", "name": "Three columns 1:2:1", "columns": [1, 2, 1] },
    { "id": "reading", "name": "Reading", "slots": [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]] }
  ]
}
```

`columns` holds 1 to 12 weights. `slots` holds up to 24 rectangles `[x, y, width, height]` as fractions of the workspace, top-left origin. With fewer windows than columns, the leading columns fill the width. Extra windows share the last slot, stacked vertically. Invalid entries are listed on the Layouts page and skipped. While the file has errors, WorkspaceMenu never rewrites it: adding or removing layouts is refused until you fix it. Ids are ASCII; a name that would clash with an `arrange` keyword or a built-in layout gets a `custom-` prefix, and a taken id gets a number. If a layout a workspace uses disappears, the workspace returns to the default layout.

## Don't arrange this window

The **Don't arrange / arrange the focused window** shortcut (`⌥T` in the starter config) does the right thing for the focused window:

- **Auto-tile:** the first press floats it where it is; the next tiles it again.
- **Arrange by layout:** the first press leaves it out of layouts; the next lets it join them again. It keeps floating either way, and stays floating if the workspace returns to Auto-tile.
- **Manual:** every window already floats, so the shortcut says so and does nothing.
- A `layout floating` command or `on-window-detected` rule has the same effect as leaving a window out: the window floats in Auto-tile and layouts leave it alone. `layout tiling` in an Auto-tile workspace clears it.

### Always do this

A picture-in-picture window, a dialog or an overlay usually wants to float every time. Right after you leave a window out, the message offers two choices for ten seconds:

- **Windows like this one** adds a rule for this app's windows whose title contains this window's title, so a Safari *Picture in Picture* window floats without floating every Safari window. Disabled when the window has no title.
- **Every <App> window** adds a rule for all of that app's windows.

To change the title text, target **Any app** by title, or pick a different action, use **Settings → App rules**. Rules are written to your config file as `[[on-window-detected]]` and go first, so they take effect. **Undo** removes the rule and leaves open windows as they are. **Settings → App rules → Suggested** lists the last three windows you left out.

## Stage Manager

Stage Manager follows the desktop workspaces underneath macOS fullscreen windows.

Stage Manager shrinks windows and stacks them in a strip, which fights both arranging behaviours, but it is one
switch for the whole Mac. WorkspaceMenu therefore turns it off while any visible desktop workspace, on any display, uses Auto-tile
or Arrange by layout and puts your own setting back when every visible desktop workspace is Manual, when
tiling is paused and when WorkspaceMenu quits. Every change caused by something you did is named in its message, for example *Workspace 6 now uses Auto-tile · Stage Manager turned off*. The setting is remembered across a crash and restored
on the next launch. It only changes when that answer changes,
so turning Stage Manager on by hand in a tiling workspace stays that way until the next such change. If
Stage Manager is already off, it is never turned on. Turn this off with **Turn off Stage Manager while a workspace tiles**
under **Settings → General**; your setting comes back at once. **Settings → Health** shows which workspace keeps it off.

## How switching stays safe

One engine places desktop windows. macOS manages native fullscreen windows. By layout and Manual workspaces keep normal windows in AeroSpace's floating container, which AeroSpace never resizes. WorkspaceMenu only sets frames once when you choose a layout. No second layout engine runs.

- **Auto-tile → Arrange by layout or Manual.** Tiled windows become floating where they are, with the same position, size, focus and workspace. Nothing flickers. Their size is recorded so that later workspace switches restore it.
- **Arrange by layout or Manual → Auto-tile.** Windows that floated only because of the behaviour join the tiling tree in left-to-right order, and AeroSpace re-tiles the workspace. Dialogs, windows you floated yourself and windows you kept out of layouts stay floating. If you chose an Auto-tile shape for the workspace, it is applied.
- **Between Arrange by layout and Manual.** Nothing moves.

Every layout pass applies each workspace's behaviour first. A window that moves into another workspace, by command, by mouse or by a configuration rule, follows the target workspace's behaviour. On quit, WorkspaceMenu leaves visible windows of By layout and Manual workspaces where they are and restores hidden windows to view.

## Limitations

For a bug report, choose **Settings → Health → Copy diagnostic report**. It includes versions, display geometry, permissions, engine and mouse status, `Fullscreen windows: N`, `Auto-check updates: true/false`, config state and Health summaries. It omits names, paths, window titles, window IDs and config contents. Review the text before pasting it into an issue.

These come from how AeroSpace works and cannot be bypassed reliably:

- **The separate AeroSpace app** has no window behaviours. It tiles new windows before an outside client can react, and its `layout floating` command resizes windows to an older size. There is no command to read or set a floating window's frame. Use built-in tiling for window behaviours; the panel and the settings pages show **Switch…** where they need it. Display pins, spacing, App rules and workspace shortcuts still work.
- **Manual is native within a workspace.** AeroSpace implements desktop workspaces by moving ordinary windows of hidden workspaces to a screen corner and moving them back later. Positions come back proportionally and are clamped to the screen. A floating window that ends up on another display's visible desktop workspace is moved back to its own workspace's display. Dragging a window to another display moves it to that display's workspace. When a window closes, focus moves to the workspace's most recent window.
- **Navigation & window commands in By layout and Manual workspaces.** `focus left/right/up/down` uses true 2D spatial navigation across floating windows (crossing monitor boundaries when configured), `fullscreen` cleanly toggles maximize/restore without triggering auto-snap, `resize` resizes floating windows directly within monitor bounds, and in **Arrange by layout**, `move` / `swap` move or swap the focused window across adjacent layout slots (undoable), while `flatten-workspace-tree` / `balance-sizes` re-apply the workspace layout. `focus dfs-next/dfs-prev` remains tiling-tree-based.
- **Restarts.** AeroSpace does not remember which workspace a window was on. After WorkspaceMenu starts, existing windows join each display's visible desktop workspace, which then uses its saved behaviour.
- **Configuration rules.** `on-window-detected` rules that run `layout tiling` fail in By layout and Manual workspaces. The window keeps floating.
- **Names.** Settings follow workspace names. A different workspace with the same name gets the same settings.

## 简体中文

[返回首页](../README.zh-CN.md) · [新手引导](getting-started.zh-CN.md) · [完整用户手册](manual.zh-CN.md)

使用**内置平铺**时，每个桌面工作区可以选择三种窗口行为之一，并可随时切换，无需重启 WorkspaceMenu 或其他应用。窗口行为由 WorkspaceMenu 保存，不写入你的 AeroSpace 配置文件。

| 行为 | 标签 | 效果 |
| --- | --- | --- |
| **手动摆放** | 手动 | 普通 macOS 窗口，不会自动排列。工作区、面板和工作区导航照常可用。 |
| **按布局排列** | 按布局 | 窗口保持浮动可自由拖动，同时支持新窗口自动吸附（可选）、Moom 风格边缘/角落/`⌥` 全槽位拖拽吸附，以及快捷键切布局与移动槽位。 |
| **自动平铺** | 自动 | 与原版 AeroSpace 一致。新窗口自动并排铺满屏幕，新建、关闭或移动窗口时自动重排。树状布局和窗口导航照常可用。 |

### macOS 原生全屏空间

使用**内置平铺**时，工作区快捷键、初始快捷键 `⌥Tab` 和鼠标侧键只切换桌面工作区，桌面之间瞬切无需空间动画。想放大窗口又保留瞬切体验，请在工作区内用**最大化**（初始按键 `⌥F`）。绿色按钮或受支持应用中的 `⌃⌘F` 会进入独立的 macOS 空间，进出时仍可能有系统动画。

有原生全屏窗口时，**面板**和**工作区**页才会显示 **N 个系统原生全屏窗口**。分屏浏览的两个窗口分别计数。全屏窗口聚焦时，面板隐藏背后桌面的控制项。若菜单栏自动隐藏，请将指针移到屏幕顶部。

- **全部退出全屏并移至工作区 X** 会收回所有显示器上的全屏窗口。有多个目标时，点击对应可见桌面工作区的按钮。应用逐窗请求退出，通过辅助功能确认已退出并恢复普通桌面归属后再移动。手动摆放保留还原尺寸并将窗口移入屏幕，按布局排列套用一次已选布局，自动平铺会排列可平铺的窗口。若应用拒绝退出，请核对结果计数并重试。
- 展开**查看窗口**才会读取窗口标题。**退出全屏**把单个窗口还原到原工作区；macOS 让窗口退出全屏时，可能会把那个应用带到前台。访问单个全屏窗口的**前往**只在工作区页提供：在面板里它会切到那个窗口所在的空间，要去那里请用 `⌘Tab`、调度中心或在触控板上滑动。
- 只想切回桌面并保留应用全屏时，直接切换桌面工作区。若目标为空，WorkspaceMenu 会尝试激活预先锚定在该屏桌面的隐形 AppKit 窗口。若启动时已在全屏空间，或系统无法切换，请滑回桌面或使用调度中心。

独立 AeroSpace 应用沿用自身的全屏处理方式。

脚本可用 `list-workspaces --monitor all --empty no` 查询含有存活平铺或浮动桌面窗口的工作区。`--empty yes`（或 `--empty`）返回互补集合。仅有原生全屏窗口的工作区仍保留为来源，但只轮换在用桌面的脚本会跳过它。初始 `⌥Tab` 返回上一个桌面工作区，也可返回主动访问过的空桌面。

### 首次使用

在 macOS 14 或更高版本上[安装 WorkspaceMenu](../README.zh-CN.md#安装)。解压前用配套 SHA-256 文件校验压缩包。若来源可信且仅提示无法验证开发者，可按 [Apple 官方说明](https://support.apple.com/en-us/102445)在**系统设置 → 隐私与安全性**中选择**仍要打开**。校验失败或系统提示损坏、恶意软件时请停止。

首次安装且没有现成的 `aerospace.toml` 时，默认使用**手动摆放**。升级用户保留原设置，已有 AeroSpace 配置的用户也沿用原有窗口行为。

1. **选择起步方式**。保留**手动摆放**，窗口就留在你放的位置。想试其他模式时再点**更改窗口行为**。
2. **允许辅助功能**。点击**打开辅助功能设置**才会请求授权。在**系统设置 → 隐私与安全性 → 辅助功能**中启用 WorkspaceMenu。macOS 27.3 及以后这项权限叫**系统与App保护覆盖**，按钮为**打开隐私设置**：点击列表下方的 **+**，把弹出小窗口里的 WorkspaceMenu 图标拖进打开的选取窗口并点**添加**，再选择**覆盖系统保护**并逐项确认。平铺需要控制所有 App 的窗口，只**选取App**不够。手动模式下授权不会重排已有窗口。
3. **切过去，再切回来。** 跟着引导里显示的按键练习，也可以点试用按钮。使用初始配置时，从工作区 1 按 `⌥2`（Option + 2）切过去，按 `⌥1` 回来。做完点**完成**。选**稍后设置**后，可从**使用指南 → 打开新手引导**继续。

在**设置 → 窗口行为**中，按**手动摆放 → 按布局排列 → 自动平铺**的顺序选择。默认布局和拖动吸附直接可见。展开**自动平铺默认选项**可设置新工作区的形状和方向，下方是间距设置。

### 更改方式

使用内置平铺且没有现有配置时，[初始快捷键](../WorkspaceMenu/default-config.toml)可直接使用。`⌥1–9` 切换工作区，`⌥⇧1–9` 移动窗口并跟随，`⌥Tab` 返回上一个工作区。`⌥F` 最大化或还原，`⌥T` 让窗口浮动或排除窗口，`⌥H/J/K/L` 聚焦，`⌥⇧H/J/K/L` 移动，`⌥-` / `⌥=` 调整大小，`⌥/` / `⌥\` 切换布局或方向。手动摆放时请拖动窗口，布局、排除和平铺命令适用于另外两种模式。`⌥⇧;` 进入服务模式，按 `Esc` 重载配置并返回。已有配置优先，在主窗口按 `⌘/` 查看实际生效的按键。

全新安装时鼠标侧键切换**默认关闭**，升级保留原设置。在**设置 → 快捷键 → 鼠标按键**选择**切换工作区**，后退和前进键就能切换工作区。选**仅前进键**可保留浏览器的后退功能。想逐个设置时，用**侧后键**、**侧前键**和**中键**三个菜单（或选**自定义**）：每个键可以切到指针所在屏幕的上一个或下一个工作区、打开面板、执行任意窗口行为或布局操作，或保持原功能。即使使用独立 AeroSpace，也要为 WorkspaceMenu 授予辅助功能权限。无需 Karabiner 或辅助脚本。

升级后，侧键也只循环切换指针所在屏幕上有桌面窗口的数字工作区。这样的工作区不足两个、暂停、离线或按住 `⌘` 时，侧键交给原应用处理。中键默认保持原功能，除非你给它指定了操作。

- **面板：** 单击菜单栏条，在全景里单击一个工作区选中它（它会显示出来，焦点不动）。选中的工作区可以一键切换**自动平铺**、**按布局排列**和**手动**，**设为所有工作区的默认**修改默认，按布局排列时点布局缩略图应用布局。当前工作区的 **⇆** 和 `⌥\` 一样，在左右排和上下排之间切换（自动平铺），或在成对的布局之间切换，如**等宽分列** ↔ **等高分行**、**主窗口与堆叠** ↔ **主窗口在上**，**网格**（横向多列 ↔ 纵向多行）和**居中主窗口**（其余窗口在左右 ↔ 在上下）原地切换（按布局排列）。没单独选过方向时，网格和居中主窗口跟着屏幕走。自动平铺形状、自动吸附和固定显示器的细节在主窗口的**检查器**和设置页中设置。
- **主窗口：** 选中桌面工作区即可打开检查器，设置行为、形状或布局、显示器，或**重置工作区…**。未运行的工作区也可以设置，前往时生效。**设置 → 窗口行为**中有**工作区默认行为**、单独设置的工作区列表、默认布局、新工作区的自动平铺形状（**并排**或**聚焦**）与方向，以及间距。**设置 → 布局**管理你自己的布局。
- **全局快捷键（唯一一套，配置文件优先）：** **设置 → 快捷键**列出下表所有操作。`aerospace.toml` 中已有的 `layout tiles`/`horizontal`（`⌥/` 下一个布局、`⌥\` 翻转方向；上一个布局 `arrange prev` 没有默认键）、`layout floating tiling`（`⌥T` 排除/恢复窗口）与 `flatten-workspace-tree`/`balance-sizes` 会直接复用，绝不重复预置第二套快捷键。内置默认键仅补齐配置文件未覆盖的操作：`⌃⌥M`（切换自动平铺 ↔ 按布局排列）、`⌃⌥\`（立即排列）、`⌃⌥Z`（撤销上次排列）；仅当配置文件没有「下一个布局」键时才补充 `⌃⌥]`。随时可点击**恢复默认**。按下包含 ⌘、⌥ 或 ⌃ 的组合键或功能键；按 Esc 取消，按 Delete 清除。配置中的绑定始终优先：相同组合键会被拒绝注册（并指出配置文件中的对应绑定）；`reload-config` 后会重新检查。如果组合键已被其他操作使用，WorkspaceMenu 会先询问再移过来。
- **命令行与 AeroSpace 绑定：** 内置命令行工具新增 `window-mode` 和 `arrange` 两条命令，用法见上文英文表格。也可以写进你自己的配置，例如 `alt-shift-m = 'window-mode cycle'`。两条命令默认作用于当前工作区，也可用 `--workspace <名称>` 指定。只有 WorkspaceMenu 使用内置引擎时可用，原版 AeroSpace 不识别。结果显示在简短提示中。

每项行为更改都会显示一行消息，可**撤销**（⌘Z）。撤销行为更改会准确恢复之前保存的内容，包括“跟随默认”。

### 默认与单独设置

**工作区默认行为**适用于所有**跟随默认**的工作区。在你为工作区做出选择之前，它都跟随默认。

- 通过检查器、右键菜单、面板的 **⇆**、快捷键或 `window-mode` 为工作区选择行为或布局时，**会为该工作区单独保存，即使与当前默认相同。**它会显示“本工作区单独设置”，之后更改默认时保持不变。
- **改为跟随默认**会让工作区重新跟随默认。**重置工作区…**会清除它的行为、布局和显示器设置，可撤销。
- 更改默认时，消息会说明有多少工作区跟随默认、多少保持自己的设置。**设置 → 窗口行为**列出单独设置的工作区，每个都有**改为跟随默认**。
- 例如：工作区 1 用自动平铺写代码，2 用按布局排列读论文，3 手动摆放聊天，4 用按布局排列和自定义三栏布局。把默认从自动平铺改成手动摆放，它们都不会改变。

设置按工作区名称保存，重新启动后自动恢复。AeroSpace 重新创建工作区时，会再次应用所选的自动平铺形状。保存的行为会在引擎识别第一个窗口之前生效，因此按布局排列和手动摆放的工作区在启动时不会被平铺。旧版本中与默认相同的选择会继续跟随默认。

### 布局

没有单独选择布局的工作区使用默认布局。出厂设置为**跟随屏幕**：横屏用“主窗口与堆叠”，竖屏用“主窗口在上”。这样的工作区在形状不同的屏幕上显示时（拔掉显示器、合盖、睡眠唤醒或移动工作区），若开启了**新窗口自动按布局吸附**，会按新屏幕重新排列，否则下次排列时生效。为工作区单独选择的布局（设置、检查器、上一个 / 下一个或 ⇆）在任何屏幕上都保持不变。升级时保留你选过的默认布局；旧的出厂默认“等宽分列”会改为跟随屏幕。

**按布局排列**时，布局会在 AeroSpace 间距内排列当前工作区的窗口，只排列一次：等宽分列、等高分行、网格、主窗口与堆叠、主窗口在上、居中主窗口、全部最大化、层叠，以及你的自定义布局。每个窗口进入离它最近的槽位（总移动量最小），因此窗口保持从左到右的顺序。对同一组窗口再次应用同一布局时，每个窗口留在自己的槽位：窗口没动过就什么都不变，被你移动过的窗口会回到原来的槽位。有些应用不接受小于其最小尺寸的大小（访达宽度不小于约 580 点），窗口很多时部分槽位会重叠或超出屏幕边缘，macOS 会把窗口推回屏幕内。“主窗口与堆叠”“主窗口在上”和“居中主窗口”会把当前窗口放在主位置。对话框和不参与布局的窗口不会移动。**下一个** / **上一个**会应用相邻布局并为该工作区保存，工作区没有窗口时不做任何事。**撤销上次排列**（也可以用消息中的**撤销**，或在面板中按 `⌘Z`）会恢复排列前的窗口位置，每个桌面工作区最多保留 20 步。没有移动窗口的排列不计入撤销；其他行为下的步骤会被跳过，切换工作区行为会清空撤销记录。

**自动平铺**在检查器的**形状**行中提供五项选择：**左右并排**、**上下堆叠**、**聚焦·左右**、**聚焦·上下**（当前窗口占据大部分空间，其他窗口只露出边缘）以及**配置默认**（使用配置文件中的形状）。上一个 / 下一个在四种形状之间循环，撤销会恢复上一个形状。**手动摆放**时布局操作不会执行，并给出提示。

- **拖拽吸附与新窗口自动吸附：** 在**按布局排列**下，将窗口拖到屏幕边缘或角落会显示预览并吸附到当前工作区对应的布局槽位（全部最大化与层叠布局回退为常规半屏/四分屏/最大化）；拖动时按住 **⌥** 可显示当前工作区布局的全部槽位并直接拖入任意槽位，且每次吸附均可撤销。开启**新窗口自动按布局吸附**（默认开启，可在**设置 → 窗口行为**全局设置，或在检查器中按工作区单独开关）后，在可见的按布局排列工作区中打开新窗口会自动按该工作区布局吸附就位，之后的手动拖动仍完全自由。

**你的布局**保存在 `~/Library/Application Support/WorkspaceMenu/layouts.json`，格式见上文。在**设置 → 布局**中，**保存当前排列…**会把当前工作区的窗口保存为布局（不包括 WorkspaceMenu 自己的窗口），**新建分栏布局**接受 `1:2:1` 这样的比例，布局可以重命名或删除，均可撤销。也可以直接编辑文件，页面打开时会自动重新读取。`columns` 为 1 至 12 个权重，`slots` 为最多 24 个 `[x, y, 宽, 高]` 比例矩形，以左上角为原点。窗口少于列数时，前几列按比例占满宽度，多出的窗口共享最后一个槽位并纵向排列。无效条目会在布局页列出并被跳过。文件有错误时 WorkspaceMenu 不会改写它，在修正之前无法添加或删除布局。布局 id 只含 ASCII 字符；与 `arrange` 关键字或内置布局重名时会加上 `custom-` 前缀，id 已存在时会追加数字。工作区使用的布局被删除后，会改用默认布局。

在开始拖动的屏幕上，对准高亮槽位松手。移出吸附区域或跨屏松手会取消吸附。要在另一块屏幕吸附，请在那块屏幕上重新拖动。工作区隐藏时，撤销记录会保留，切回后即可重试。若相关窗口都已关闭，撤销不会更改当前布局选择。

### 不排列此窗口

**不排列/排列当前窗口**快捷键（初始配置为 `⌥T`）会按当前窗口的状态做对应的事：

- **自动平铺：** 第一次按让它原地浮动，再按一次让它重新平铺。
- **按布局排列：** 第一次按让它不参与布局，再按一次让它重新参与。窗口始终保持浮动，切回自动平铺后也仍然浮动。
- **手动摆放：** 所有窗口已经浮动，快捷键只给出提示，不做任何事。
- 通过 `layout floating` 命令或 `on-window-detected` 规则设为浮动的窗口效果相同：在自动平铺中浮动，布局也不移动它。在自动平铺工作区执行 `layout tiling` 可取消。

#### 以后总是这样

画中画窗口、对话框或悬浮层通常每次都需要浮动。让窗口不参与排列后，消息中会显示两个选项十秒钟：

- **类似的窗口**为该应用中标题包含此窗口标题的窗口添加规则，例如只让 Safari 的“画中画”窗口浮动，而不是所有 Safari 窗口。窗口没有标题时不可用。
- **所有 <应用> 窗口**为该应用的所有窗口添加规则。

想修改标题文字、改为按标题匹配**任意应用**或更改操作，请到**设置 → 应用规则**。规则以 `[[on-window-detected]]` 写入配置文件并排在最前，确保生效。**撤销**会移除规则，已打开的窗口保持不变。**设置 → 应用规则 → 建议**列出最近三个不参与排列的窗口。

### 台前调度

台前调度依据原生全屏窗口下方的桌面工作区判断。

台前调度会缩小窗口并堆在侧边栏里，和两种排列行为冲突，但它是整台 Mac 共用的一个开关。因此只要任一显示器上可见的桌面工作区为自动平铺或
按布局排列，WorkspaceMenu 就会关闭台前调度；所有可见桌面工作区都是手动摆放时、暂停平铺或退出 WorkspaceMenu 时，恢复你
原来的设置。由你的操作引起的每次更改都会在消息中注明，例如“工作区 6 已改为自动平铺 · 已关闭台前调度”。即使 WorkspaceMenu 崩溃，下次启动也会恢复。只有这一判断结果变化时才会改动，所以你在平铺
工作区里手动打开台前调度，会一直保持到下一次这样的切换。台前调度原本是关的，就永远不会被打开。在**设置 → 通用**中
关闭**工作区平铺时关闭台前调度**即可停用，你的设置会立即恢复。**设置 → 状态检查**会显示是哪个工作区让它保持关闭。

### 安全切换

桌面窗口由同一个引擎管理，原生全屏窗口交给 macOS 管理。按布局排列和手动摆放工作区中的普通窗口放在 AeroSpace 的浮动容器中，AeroSpace 不会调整它们的尺寸。只有在你选择布局时，WorkspaceMenu 才会设置一次窗口位置，不存在第二个布局引擎。

- **自动平铺 → 按布局排列或手动摆放：** 已平铺的窗口原地转为浮动，位置、尺寸、焦点和所属工作区都不变，也不会闪烁。
- **按布局排列或手动摆放 → 自动平铺：** 因行为而浮动的窗口按从左到右的顺序加入平铺树，由 AeroSpace 重新排列。对话框、你手动设为浮动或不参与布局的窗口保持浮动。若为该工作区选择过自动平铺形状，会一并应用。
- **按布局排列与手动摆放互切：** 窗口不移动。

每次布局前都会先应用各工作区的行为。通过命令、鼠标或配置规则移到其他工作区的窗口，会遵循目标工作区的行为。退出时，按布局排列和手动摆放工作区中可见的窗口保持原位，隐藏的窗口会恢复显示。

### 限制

反馈问题时，点击**设置 → 状态检查 → 复制诊断报告**。报告包含版本、屏幕尺寸与位置、权限、引擎和侧键状态、`Fullscreen windows: N`、`Auto-check updates: true/false`、配置状态及检查摘要，省略名称、路径、窗口标题、窗口 ID 和配置内容。粘贴到议题前请先检查。

以下限制源于 AeroSpace 的工作方式，无法可靠绕过：

- **独立 AeroSpace 应用不支持窗口行为。** 它会在外部程序响应之前平铺新窗口，其 `layout floating` 命令会把窗口恢复到旧尺寸，而且没有读取或设置浮动窗口位置的命令。请使用内置平铺；面板和设置页会在需要时提供**切换…**。固定显示器、间距、应用规则和工作区快捷键仍然可用。
- **手动摆放仅在工作区内是原生的。** AeroSpace 通过把隐藏工作区的普通窗口移到屏幕角落来实现工作区，切回时按比例恢复位置，并限制在屏幕范围内。浮动窗口如果落在其他显示器的可见桌面工作区上，会被移回所属工作区的显示器。把窗口拖到其他显示器会使它归入该显示器的工作区。关闭窗口后，焦点移到该工作区最近使用的窗口。
- **全浮动工作区中的导航与窗口命令：** `focus left/right/up/down` 在按布局排列与手动摆放工作区中已支持真正的 2D 空间方向聚焦（并兼容跨屏）；`fullscreen` 支持干净的最大化与还原切换，不会触发自动吸附把窗口拉回；`resize` 可直接缩放浮动窗口；在**按布局排列**中，`move` / `swap` 会沿方向移动或与相邻槽位交换（可撤销），`flatten-workspace-tree` / `balance-sizes` 会重新套用工作区布局。`focus dfs-next/dfs-prev` 仍基于平铺树顺序。
- **重新启动：** AeroSpace 不会记住窗口原来所在的工作区。WorkspaceMenu 启动后，现有窗口会归入各显示器当前可见的桌面工作区，并使用该工作区保存的行为。
- **配置规则：** 在按布局排列和手动摆放工作区中，执行 `layout tiling` 的 `on-window-detected` 规则会失败，窗口保持浮动。
- **名称：** 设置按工作区名称保存，同名的其他工作区会沿用相同设置。
