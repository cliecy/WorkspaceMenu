# Window management modes · 窗口管理模式

[README](../README.md) · [简体中文](#简体中文)

With **built-in tiling**, each workspace can use one of three modes. You can switch at any time without restarting WorkspaceMenu or your apps. WorkspaceMenu never edits your AeroSpace configuration file.

| Mode | Icon | What happens |
| --- | --- | --- |
| **Automatic Tiling** | filled grid | Stock AeroSpace. Windows tile, and the layout reflows when windows open, close or move. Tree layouts, accordion layouts and window navigation behave as configured. |
| **On-Demand Tiling** | outlined grid | Every normal window floats. Opening or closing a window never rearranges others. Choose a layout to arrange the windows once. The windows are then free to move, resize and overlap again. |
| **Native Floating** | overlapping windows | Windows keep macOS behaviour and are never arranged. Workspaces, the overview and workspace navigation keep working. |

## Switch modes

- **Menu bar.** The badge after the workspace strip shows the focused workspace's mode. Click it to cycle through the three modes. Right-click it to choose a mode, apply or cycle layouts, undo a layout, change the default for other workspaces, or open settings. Workspace pills only switch workspaces. Right-clicking elsewhere on the strip also offers a **Window mode** submenu.
- **Overview.** Open **Window modes** in the sidebar. Set the default mode and default on-demand layout, override any workspace, choose its preferred layout, manage custom layouts, and record shortcuts.
- **Global shortcuts.** Every action below can have its own shortcut. None is assigned by default. Click **Record** and press a combination with ⌘, ⌥ or ⌃, or a function key. Press Escape to cancel, or Delete to remove the shortcut. Recording stops when WorkspaceMenu loses focus. Shortcuts start after the engine has registered your AeroSpace bindings, and a binding in your configuration always keeps its keys: a matching shortcut shows **In use** and is skipped until you change one of them. This is checked again after `reload-config`. **In use** also appears when another app holds the combination.
- **Command line and AeroSpace bindings.** The bundled CLI accepts two extra commands. You can bind them in your own configuration, for example `alt-shift-m = 'window-mode cycle'`.

| Action | Command |
| --- | --- |
| Toggle Automatic / On-Demand Tiling | `window-mode toggle` |
| Cycle Window Management Mode | `window-mode cycle` |
| Switch to Automatic Tiling / On-Demand Tiling / Native Floating | `window-mode automatic`, `window-mode on-demand`, `window-mode native` |
| Toggle Focused Window Floating | `window-mode toggle-floating` |
| Cycle Next / Previous Layout | `arrange next`, `arrange prev` |
| Undo Last Layout | `arrange undo` |
| Arrange with the preferred layout, or a named one | `arrange apply`, `arrange <layout-id>` |

Both commands act on the focused workspace, or on `--workspace <name>`. They work only while WorkspaceMenu runs its built-in engine. Stock AeroSpace does not know them.

## Workspaces and persistence

The global default applies to every workspace without an override. Overrides, preferred layouts and preferred tiling layouts are stored by workspace name and restored when WorkspaceMenu starts. Choosing the default mode or default layout for a workspace removes its override, so it follows later default changes. A preferred tiling layout is applied again whenever AeroSpace recreates the workspace. Saved modes are installed before the engine sees the first window, so an on-demand or native workspace is never tiled at startup. Example: workspace 1 Automatic for coding, 2 On-Demand for reading papers, 3 Native for chat, and 4 On-Demand with a custom three-column layout.

## Layouts

In **On-Demand Tiling**, layouts arrange the floating windows of the workspace once, inside AeroSpace's gaps:

Columns · Rows · Grid · Main and stack · Centered main · Maximize all · Cascade, plus your custom layouts.

Each window goes to the slot nearest to it (the smallest total movement), so windows keep their left-to-right order. Applying the same layout again to the same windows keeps each window in its slot: nothing moves if the windows are where the layout left them, and a window you moved returns to its own slot. Some apps refuse sizes below their minimum (Finder will not go narrower than about 580 points), so with many windows some slots overlap or reach past the screen edge, where macOS pushes the window back. **Main and stack** and **Centered main** put the focused window in the main slot. Dialogs and windows you kept out of layouts are not moved. **Cycle Next / Previous Layout** applies the next preset and remembers it for the workspace; on an empty workspace it does nothing. **Undo Last Layout** restores the frames from before the last arrangement, up to 20 steps per workspace. An arrangement that moves nothing adds no step. Steps from another mode are skipped, and switching a workspace's mode clears its history.

In **Automatic Tiling**, layout actions cycle the workspace's root container through tiles and accordion, side by side or stacked, and undo restores the previous one. In **Native Floating**, layout actions do nothing and say so.

**Custom layouts** live in `~/Library/Application Support/WorkspaceMenu/layouts.json`. Add column layouts from the settings page with ratios such as `1:2:1`, or edit the file and choose **Reload**:

```json
{
  "layouts": [
    { "id": "three-columns", "name": "Three columns 1:2:1", "columns": [1, 2, 1] },
    { "id": "reading", "name": "Reading", "slots": [[0, 0, 0.62, 1], [0.62, 0, 0.38, 0.5], [0.62, 0.5, 0.38, 0.5]] }
  ]
}
```

`columns` holds 1 to 12 weights. `slots` holds up to 24 rectangles `[x, y, width, height]` as fractions of the workspace, top-left origin. With fewer windows than columns, the leading columns fill the width. Extra windows share the last slot, stacked vertically. Invalid entries are listed on the settings page and skipped. While the file has errors, WorkspaceMenu never rewrites it: adding or removing layouts from the settings page is refused until you fix it. Ids are ASCII; a name that would clash with an `arrange` keyword or a built-in layout gets a `custom-` prefix, and a taken id gets a number. If a layout a workspace uses disappears, the workspace returns to the default layout.

## Toggle Focused Window Floating

- **Automatic:** floats or tiles the focused window. A window that starts floating keeps its current frame.
- **On-Demand:** keeps the focused window out of layouts, or lets it join them again. It stays floating either way and stays floating if the workspace returns to Automatic Tiling.
- A `layout floating` command or `on-window-detected` rule has the same effect as keeping a window out: the window stays floating in Automatic Tiling and on-demand layouts leave it alone. `layout tiling` in an automatic workspace clears it.
- **Native:** every window already floats, so nothing changes.

## Stage Manager

Stage Manager shrinks windows and stacks them in a strip, which fights both tiling modes, but it is one
switch for the whole Mac. WorkspaceMenu therefore turns it off while the focused workspace uses Automatic
or On-Demand Tiling and puts your own setting back when you focus a Native Floating workspace, when
AeroSpace is disabled and when WorkspaceMenu quits. The setting is remembered across a crash and restored
on the next launch. It only changes when the focused workspace moves between tiling and Native Floating,
so turning Stage Manager on by hand in a tiling workspace stays that way until the next such change. If
Stage Manager is already off, it is never turned on. Turn this off with **Turn off Stage Manager in tiling
workspaces** on the Window modes page; your setting comes back at once.

## How switching stays safe

One engine places every window. On-demand and native workspaces keep normal windows in AeroSpace's floating container, which AeroSpace never resizes. WorkspaceMenu only sets frames once when you choose a layout. No second layout engine runs.

- **Automatic → On-Demand or Native.** Tiled windows become floating where they are, with the same position, size, focus and workspace. Nothing flickers. Their size is recorded so that later workspace switches restore it.
- **On-Demand or Native → Automatic.** Windows that floated only because of the mode join the tiling tree in left-to-right order, and AeroSpace re-tiles the workspace. Dialogs, windows you floated yourself and windows you kept out of layouts stay floating. If you chose a preferred tiling layout for the workspace, it is applied.
- **Between On-Demand and Native.** Nothing moves.

Every layout pass applies each workspace's mode first. A window that moves into another workspace, by command, by mouse or by a configuration rule, follows the target workspace's mode. On quit, WorkspaceMenu leaves visible windows of on-demand and native workspaces where they are and restores hidden windows to view.

## Limitations

These come from how AeroSpace works and cannot be bypassed reliably:

- **Companion only mode** has no window modes. A separate AeroSpace tiles new windows before an outside client can react, and its `layout floating` command resizes windows to an older size. There is no command to read or set a floating window's frame. Use built-in tiling for window modes.
- **Native Floating is native within a workspace.** AeroSpace implements workspaces by moving windows of hidden workspaces to a screen corner and moving them back later. Positions come back proportionally and are clamped to the screen. A floating window that ends up on another display's visible workspace is moved back to its own workspace's display. Dragging a window to another display moves it to that display's workspace. When a window closes, focus moves to the workspace's most recent window.
- **Navigation in all-floating workspaces.** `focus left/right/up/down` treats floating windows as if they were tiled along the root orientation only, and `focus dfs-next/dfs-prev` does not visit floating windows.
- **Restarts.** AeroSpace does not remember which workspace a window was on. After WorkspaceMenu starts, existing windows join each display's visible workspace, which then uses its saved mode.
- **`fullscreen` on floating windows.** In on-demand and native workspaces, AeroSpace's `fullscreen` fills the workspace once instead of keeping a fullscreen state, so a later layout arranges that window like the others. macOS native fullscreen windows are left alone.
- **Configuration rules.** `on-window-detected` rules that run `layout tiling` fail in on-demand and native workspaces. The window keeps floating.
- **Names.** Settings follow workspace names. A different workspace with the same name gets the same settings.

## 简体中文

使用**内置平铺**时，每个工作区都可以单独选择以下三种模式之一，并可随时切换，无需重启 WorkspaceMenu 或其他应用。WorkspaceMenu 不会修改你的 AeroSpace 配置文件。

| 模式 | 图标 | 行为 |
| --- | --- | --- |
| **自动平铺** | 实心网格 | 与原版 AeroSpace 一致。新建、关闭或移动窗口时自动维护平铺布局，树状布局、手风琴布局和窗口导航照常可用。 |
| **按需平铺** | 空心网格 | 所有普通窗口自由浮动，新建或关闭窗口不会重排。仅在你选择布局时排列一次，之后窗口可以自由移动、缩放和重叠。 |
| **原生浮动** | 重叠窗口 | 保留 macOS 原生窗口行为，从不排列。工作区、概览和工作区导航照常可用。 |

### 切换方式

- **菜单栏：** 工作区栏右侧的徽标显示当前工作区的模式。左键点击依次切换三种模式。右键点击可选择模式、应用或循环布局、撤销布局、设置其他工作区的默认模式或打开设置。工作区按钮只负责切换工作区。在工作区栏其他位置右键，也有“窗口模式”子菜单。
- **主窗口：** 在侧栏打开“窗口管理模式”，可设置默认模式与默认按需布局、为任意工作区单独设置、选择偏好布局、管理自定义布局和录制快捷键。
- **全局快捷键：** 上表每个操作都可以设置独立快捷键，默认均未分配。点击“录制”，按下包含 ⌘、⌥ 或 ⌃ 的组合键或功能键。按 Esc 取消，按 Delete 清除。WorkspaceMenu 失去焦点时录制会结束。快捷键在引擎注册完 AeroSpace 绑定后才生效，配置中的绑定始终优先：相同组合键的快捷键会显示“已被占用”并暂不生效，`reload-config` 后会重新检查。其他应用占用该组合键时也会显示“已被占用”。
- **命令行与 AeroSpace 绑定：** 内置命令行工具新增 `window-mode` 和 `arrange` 两条命令，用法见上文英文表格。也可以写进你自己的配置，例如 `alt-shift-m = 'window-mode cycle'`。两条命令默认作用于当前工作区，也可用 `--workspace <名称>` 指定。只有 WorkspaceMenu 使用内置引擎时可用，原版 AeroSpace 不识别。

### 工作区设置与保存

全局默认模式适用于所有未单独设置的工作区。单独设置、偏好的按需布局和自动平铺布局均按工作区名称保存，重新启动后自动恢复。为工作区选择与默认相同的模式或布局时会取消单独设置，之后跟随默认值变化。AeroSpace 重新创建工作区时，会再次应用其偏好的自动平铺布局。保存的模式会在引擎识别第一个窗口之前生效，因此按需平铺和原生浮动工作区在启动时不会被平铺。

### 布局

**按需平铺**下的布局会在 AeroSpace 间距内排列当前工作区的浮动窗口，只排列一次：等宽分列、等高分行、网格、主窗口与堆叠、居中主窗口、全部最大化、层叠，以及你的自定义布局。每个窗口进入离它最近的槽位（总移动量最小），因此窗口保持从左到右的顺序。对同一组窗口再次应用同一布局时，每个窗口留在自己的槽位：窗口没动过就什么都不变，被你移动过的窗口会回到原来的槽位。有些应用不接受小于其最小尺寸的大小（访达宽度不小于约 580 点），窗口很多时部分槽位会重叠或超出屏幕边缘，macOS 会把窗口推回屏幕内。“主窗口与堆叠”和“居中主窗口”会把当前窗口放在主位置。对话框和设为“不参与布局”的窗口不会移动。“下一个布局 / 上一个布局”会应用相邻预设并记住它，工作区没有窗口时不做任何事。“撤销上次布局”会恢复排列前的窗口位置，每个工作区最多保留 20 步。没有移动窗口的排列不计入撤销；其他模式下的步骤会被跳过，切换工作区模式会清空撤销记录。

**自动平铺**下，布局操作在左右平铺、上下平铺、左右手风琴、上下手风琴之间循环，撤销会恢复上一个布局。**原生浮动**下布局操作不会执行，并给出提示。

**自定义布局**保存在 `~/Library/Application Support/WorkspaceMenu/layouts.json`，格式见上文。可以在设置页用 `1:2:1` 这样的比例添加分列布局，也可以直接编辑文件后点击“重新载入”。`columns` 为 1 至 12 个权重，`slots` 为最多 24 个 `[x, y, 宽, 高]` 比例矩形，以左上角为原点。窗口少于列数时，前几列按比例占满宽度，多出的窗口共享最后一个槽位并纵向排列。无效条目会在设置页列出并被跳过。文件有错误时 WorkspaceMenu 不会改写它，在修正之前无法从设置页添加或删除布局。布局 id 只含 ASCII 字符；与 `arrange` 关键字或内置布局重名时会加上 `custom-` 前缀，id 已存在时会追加数字。工作区使用的布局被删除后，会改用默认布局。

### 切换当前窗口浮动

- **自动平铺：** 在平铺和浮动之间切换。改为浮动时保持当前位置和尺寸。
- **按需平铺：** 让当前窗口不参与布局，或重新参与布局。窗口始终保持浮动，切回自动平铺后也仍然浮动。
- 通过 `layout floating` 命令或 `on-window-detected` 规则设为浮动的窗口效果相同：在自动平铺中保持浮动，按需布局也不移动它。在自动平铺工作区执行 `layout tiling` 可取消。
- **原生浮动：** 所有窗口已经浮动，不做改变。

### 台前调度

台前调度会缩小窗口并堆在侧边栏里，和两种平铺模式冲突，但它是整台 Mac 共用的一个开关。因此焦点工作区为自动平铺或
按需平铺时，WorkspaceMenu 会关闭台前调度；切到原生浮动工作区、停用 AeroSpace 或退出 WorkspaceMenu 时，恢复你
原来的设置。即使 WorkspaceMenu 崩溃，下次启动也会恢复。只有焦点在平铺与原生浮动之间切换时才会改动，所以你在平铺
工作区里手动打开台前调度，会一直保持到下一次这样的切换。台前调度原本是关的，就永远不会被打开。在“窗口管理模式”页
关闭 **在平铺工作区关闭台前调度** 即可停用，你的设置会立即恢复。

### 安全切换

所有窗口由同一个引擎管理。按需平铺和原生浮动工作区中的普通窗口放在 AeroSpace 的浮动容器中，AeroSpace 不会调整它们的尺寸。只有在你选择布局时，WorkspaceMenu 才会设置一次窗口位置，不存在第二个布局引擎。

- **自动平铺 → 按需平铺或原生浮动：** 已平铺的窗口原地转为浮动，位置、尺寸、焦点和所属工作区都不变，也不会闪烁。
- **按需平铺或原生浮动 → 自动平铺：** 因模式而浮动的窗口按从左到右的顺序加入平铺树，由 AeroSpace 重新排列。对话框、你手动设为浮动或不参与布局的窗口保持浮动。若为该工作区选择过自动平铺布局，会一并应用。
- **按需平铺与原生浮动互切：** 窗口不移动。

每次布局前都会先应用各工作区的模式。通过命令、鼠标或配置规则移到其他工作区的窗口，会遵循目标工作区的模式。退出时，按需平铺和原生浮动工作区中可见的窗口保持原位，隐藏的窗口会恢复显示。

### 限制

以下限制源于 AeroSpace 的工作方式，无法可靠绕过：

- **仅菜单栏模式不支持窗口管理模式。** 独立运行的 AeroSpace 会在外部程序响应之前平铺新窗口，其 `layout floating` 命令会把窗口恢复到旧尺寸，而且没有读取或设置浮动窗口位置的命令。请使用内置平铺。
- **原生浮动仅在工作区内是原生的。** AeroSpace 通过把隐藏工作区的窗口移到屏幕角落来实现工作区，切回时按比例恢复位置，并限制在屏幕范围内。浮动窗口如果落在其他显示器的可见工作区上，会被移回所属工作区的显示器。把窗口拖到其他显示器会使它归入该显示器的工作区。关闭窗口后，焦点移到该工作区最近使用的窗口。
- **全浮动工作区的导航：** `focus left/right/up/down` 只沿根容器方向识别浮动窗口，`focus dfs-next/dfs-prev` 不经过浮动窗口。
- **重新启动：** AeroSpace 不会记住窗口原来所在的工作区。WorkspaceMenu 启动后，现有窗口会归入各显示器当前可见的工作区，并使用该工作区保存的模式。
- **浮动窗口的 `fullscreen`：** 在按需平铺和原生浮动工作区中，AeroSpace 的 `fullscreen` 只会让窗口填满工作区一次，不保持全屏状态，之后的布局会像其他窗口一样排列它。macOS 原生全屏窗口不受影响。
- **配置规则：** 在按需平铺和原生浮动工作区中，执行 `layout tiling` 的 `on-window-detected` 规则会失败，窗口保持浮动。
- **名称：** 设置按工作区名称保存，同名的其他工作区会沿用相同设置。
