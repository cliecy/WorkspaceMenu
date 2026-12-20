# WorkspaceMenu changelog · 更新日志

[English](#english) · [简体中文](#简体中文) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

## English

### Unreleased

- **Hidden windows are no longer lost when WorkspaceMenu quits or crashes.** Quitting (Quit, `⌘Q`, AppleScript, logout, shutdown or SIGTERM) now brings every window hidden in a corner back to where it was before it was hidden, on its own display (centred when that spot is unknown), within two seconds even if an app does not respond. Before, they were all centred at full size, and a `kill` left them in their corners. While running, WorkspaceMenu notes which workspace each window is on; after a crash, the next launch pulls windows stuck off screen (including ones left on an unplugged display) back into view and returns them to their workspaces. Windows whose app restarted, and notes from before a restart of the Mac, are ignored.
- **Pick the interface language.** Settings → General → **Language · 语言** offers **Follow system** (the default and the old behaviour), **English** and **简体中文**, so an English macOS can show WorkspaceMenu in Chinese and the other way round. It switches at once, without a relaunch. The two languages are always written in their own script so you can find yours in either interface. Earlier versions ignore the setting.
- **No more crash when closing the app rule form.** Adding, saving or cancelling a rule in Settings → App rules, especially with quick clicks, could make WorkspaceMenu quit unexpectedly. The form now closes safely.
- **Arrange by layout follows the screen.** The new factory default layout, **Follow screen**, uses Main and stack on landscape displays and the new **Main on top** layout on portrait ones, and switches when a workspace moves to a display of the other shape. Workspaces with a layout of their own keep it. Upgrades keep a default layout you picked; the old factory default, Columns, becomes Follow screen. Pick a fixed default in Settings → Window behaviour.
- Added maintainer rules for agents in [AGENTS.md](AGENTS.md).
- **Your split direction stays put.** With `default-root-container-orientation = 'auto'`, a split direction you set yourself (for example with `layout horizontal vertical`) is now kept when a workspace moves between landscape and portrait displays, including after closing the lid, sleep or unplugging a display. Directions that 'auto' picked still follow the display's shape.
- **Pick what each mouse button does.** Settings → Shortcuts → Mouse buttons now has a menu for the Back, Forward and Middle buttons: previous or next workspace on the pointer’s display, open the panel, any window behaviour or layout action, or the normal click. Choices that match a preset select it; anything else is **Custom**. Holding `⌘`, pausing tiling or going offline still passes clicks through.
- **iPhone Mirroring no longer flickers in the screen corner.** Hidden-workspace windows that move themselves back next to the screen corner, such as iPhone Mirroring, are left there instead of being parked again on every refresh.
- **`⌥\` does nothing on Maximize all, Cascade and custom layouts.** Like the dimmed **⇆**, it no longer shows a "has no direction" message there; nothing moves and nothing is saved.
- **⇆ works on Grid and Centered main.** In Arrange by layout, **⇆** and `⌥\` now turn *Grid* between more columns and more rows (5 windows: 3 × 2 ⇄ 2 × 3; a square grid changes its filling order) and move *Centered main*'s other windows from left and right to above and below, handy on a portrait display. The direction is saved for the workspace and the thumbnails show it; until you pick one, they follow the screen (side by side on landscape, stacked on portrait). *Maximize all* and *Cascade* have no direction, so ⇆ stays dimmed with a tooltip that says so.
- **Menu bar: see everything, adjust in place.** The strip shows each display's workspaces with up to two app icons each and "+n" for the rest (Settings → Menu bar: off, 1, 2 or 3); when it does not fit it falls back to numbers only, then to the compact form, and a badge on the logo shows paused or problems. The panel opens with an overview of your displays drawn where they really are, each workspace a chip with its app icons and a window behaviour letter. Clicking anywhere on the strip, left or right, only opens the panel, on the display you clicked and under that menu bar; clicking a workspace in the strip opens the panel with it selected. Nothing in the menu bar switches workspaces or moves focus: switching is left to your shortcuts and mouse buttons. Clicking a chip or one of its windows only looks: the workspace shows on its display while focus and the pointer stay put; Return or Esc closes the panel. Below it, the selected workspace: switch between Auto-tile, Arrange by layout and Manual in one click, **Make it the default for all workspaces**, layout thumbnails for Arrange by layout (custom layouts after the built-in ones, **Custom…** opens Layouts), **⇆** side by side ⇄ stacked, and its windows, each with **Float** (Auto-tile and Manual; in Arrange by layout use `⌥T`, because floating there has to focus the window) and **Always here** (adds an app rule). The panel's fullscreen row keeps **Exit fullscreen** but drops **Go**, the panel shortcut and a mouse button set to open the panel open it on the display under the pointer, and the Settings → Menu bar preview is display only. Drag a workspace onto another display to keep it there (that display first, the others as fallbacks); drag an app icon onto another workspace to move that window. There are no menus; the problem row, Undo, Pause, Settings and Quit stay. The menu bar settings for width, density, behaviour tag and number click are removed.
- **Opening the panel no longer moves the pointer.** Clicking WorkspaceMenu in the menu bar of a display whose menu bar macOS counts as part of the desktop (often a secondary or portrait display) was treated as a click on that display's desktop: it focused the workspace there, and with the starter config the pointer jumped to the middle of the screen. Clicks in any menu bar now leave focus and the pointer alone; clicks below the menu bar on another display still focus its workspace.
- **`⌥\` flips the direction in every mode.** In Arrange by layout, `⌥\` (`layout horizontal vertical`) now swaps the layout for its other direction (*Columns* ⇄ *Rows*, *Main and stack* ⇄ *Main on top*), like **⇆** and like Auto-tile, instead of going to the previous layout. Previous layout no longer has a default shortcut: pick a layout directly in the panel, or record a key in Settings → Shortcuts (`arrange prev` in the config).

### v1.2.0

- **Start in Manual.** Fresh installs without an AeroSpace config keep your window positions and Stage Manager setting. Existing users and configs keep their behaviour. Choose a mode first, click to request Accessibility, then try switching.
- **Add automation one workspace at a time.** Setup, Window behaviour, the panel, Inspector, menus, shortcut table and Quick guide now progress from Manual to Arrange by layout to Auto-tile. Expand **Auto-tile defaults** for fine tuning. Switching to Manual no longer suggests switching back.
- **Upgrade note.** Native fullscreen pills and both fullscreen preferences are retired. The strip, starter `⌥Tab` and side buttons stay on the desktop. Side buttons cycle occupied numbered desktops only. `list-workspaces --empty no` and `--empty yes` now test complementary desktop occupancy, so occupied-only cycles skip fullscreen-only origins.
- **Collect fullscreen windows.** With built-in tiling, the panel and Workspaces show **Exit all & bring to Workspace X** only when needed. The app checks each exit through Accessibility, handles Split View partners and applies the destination’s behaviour. Expand **Show windows** for **Go** or **Exit fullscreen**. Health reports include `Fullscreen windows: N`. Stage Manager guidance now covers all visible desktops.

### v1.1.0

- **Native Fullscreen Spaces.** Built-in tiling shows each fullscreen window on its display in the menu bar, panel and main window. Split View gets two entries. Use the Inspector to go there or exit fullscreen. A desktop anchor helps return to empty workspaces. Mouse cycling can include fullscreen windows if enabled in Shortcuts.
- **GitHub Releases.** Check manually in General → About or keep quiet daily checks enabled. The built-in checker compares stable versions numerically, validates GitHub release and universal ZIP links, adds no dependencies and sends no telemetry. Installation stays manual.
- **Switching and diagnostics.** Desktop focus skips native fullscreen windows, which are never parked in screen corners. Space changes refresh the active entry. Health reports include fullscreen flags, a count and the automatic update preference without window titles or IDs.

### v1.0.0

- Start with nine workspaces and one set of shortcuts. The bundled engine and Quick guide (`⌘/`) use the same defaults until you supply a config. Existing bindings take priority.
- Mouse switching is opt-in on new installs. Upgrades keep your choice. Back and Forward reach your app when fewer than two numbered workspaces on the pointer’s display contain windows. No Karabiner or helper scripts are needed.
- Fixed a pointer jump to a bottom screen corner when switching workspaces with window centering enabled.
- Drag-to-snap checks the cursor and Option key at release. Dropping on another display cancels the snap. Hidden workspaces keep their undo history until you switch back.
- Copy a sanitized report from **Settings → Health**. Explore the [English](docs/manual.md) or [Simplified Chinese](docs/manual.zh-CN.md) manual.

### Earlier milestones

- **0.7.0** added built-in mouse buttons, shortcut conflict handling and the interactive Quick guide.
- **0.6.0** introduced drag-to-snap, auto-snap for new windows and shared layout shortcuts.
- **0.5.0** brought the workspace strip, panel and unified main window together.
- **0.4.0** introduced per-workspace window behaviours and Stage Manager coordination.

## 简体中文

### 未发布

- **退出或崩溃后不再丢窗口。** 退出时（面板里的退出、`⌘Q`、AppleScript、注销、关机或 SIGTERM），藏在角落里的窗口都会回到藏起来之前的位置和所在显示器（不知道原位置的放在屏幕中间），最多两秒，个别应用没有响应也不会卡住退出。以前退出时窗口都被居中铺满，被 `kill` 时更是留在角落里。运行时 WorkspaceMenu 会记下每个窗口在哪个工作区；崩溃后再打开，卡在屏幕外的窗口（包括留在已拔掉显示器上的）会被拉回来，并放回原来的工作区。应用重启过的窗口和电脑重启前的记录不会使用。
- **可以选择界面语言。** 设置 → 通用 → **语言 · Language** 可选**跟随系统**（默认，也就是以前的做法）、**English** 和 **简体中文**，英文系统也能用中文界面，反过来也行。切换立即生效，不用重新打开。两种语言的名字始终用各自的文字写，在哪种界面下都找得到。旧版本会忽略这个设置。
- **关闭应用规则表单不再崩溃。** 在设置 → 应用规则里添加、保存或取消规则时（尤其是连续快速点击），WorkspaceMenu 可能意外退出。现在表单可以安全关闭。
- **按布局排列跟随屏幕。** 新的出厂默认布局「跟随屏幕」在横屏上用主窗口与堆叠，在竖屏上用新增的「主窗口在上」，工作区搬到形状不同的屏幕时自动切换。单独选过布局的工作区保持不变。升级时保留你选过的默认布局；旧的出厂默认「等宽分列」改为跟随屏幕。可在设置 → 窗口行为中改选固定的默认布局。
- 新增面向维护 agent 的规则文档 [AGENTS.md](AGENTS.md)。
- **手动设定的分割方向不再被翻回去。** 使用 `default-root-container-orientation = 'auto'` 时，你自己设定的分割方向（例如用 `layout horizontal vertical`）在工作区于横屏和竖屏之间移动时会保留，合盖、睡眠唤醒或拔插显示器后也一样。由 auto 自动选定的方向仍随屏幕形状变化。
- **自由设置每个鼠标按键。** 设置 → 快捷键 → 鼠标按键 现在为侧后键、侧前键和中键各提供一个菜单：切到指针所在屏幕的上一个或下一个工作区、打开面板、任意窗口行为或布局操作，或保持原功能。与预设一致时自动选中该预设，否则为**自定义**。按住 `⌘`、暂停平铺或离线时，点击仍交给应用。
- **iPhone 镜像不再在屏幕角落闪烁。** 隐藏工作区里会自己挪回屏幕角落附近的窗口（如 iPhone 镜像）会静止留在那里，不再每次刷新都被推回去、来回跳动。
- **`⌥\` 在全部最大化、层叠和自定义布局上什么都不做。** 和灰掉的 **⇆** 一样，不再弹「没有方向」的提示，窗口不动，也不保存任何设置。
- **⇆ 支持网格和居中主窗口。** 按布局排列时，**⇆** 和 `⌥\` 现在能把*网格*在横向多列和纵向多行之间切换（5 个窗口时 3 × 2 ⇄ 2 × 3；行列数相同时改变填充顺序），把*居中主窗口*的其余窗口从左右两边换到上下两边，竖屏上很好用。方向为该工作区单独保存，缩略图也按当前方向画出；没单独选过方向时跟着屏幕走（横屏左右、竖屏上下）。*全部最大化*和*层叠*没有方向，⇆ 保持灰色，悬停提示会说明。
- **菜单栏：一眼看全，就地调整。** 菜单栏条按显示器分组显示工作区，每个工作区最多两个应用图标，其余用「+n」表示（设置 → 菜单栏：关闭、1、2 或 3 个）；放不下时先退回只显示编号，再退到紧凑形态，暂停或出问题时在标志上显示角标。面板顶部是按真实位置画出的显示器全景，每个工作区是一个小块，带应用图标和窗口行为的单字标记。单击菜单栏条任意位置（左键右键都一样）只会打开面板，而且是在你点的那块屏、那条菜单栏下方；单击菜单栏条上的工作区，面板打开时就选中它。菜单栏里的任何单击都不切换工作区、不移动焦点，切换交给快捷键和鼠标侧键。单击小块或它的某个窗口只是看：工作区在它的屏上显示出来，焦点和鼠标不动；按回车或 Esc 关闭面板。下方是选中的工作区：一键切换自动平铺、按布局排列和手动，**设为所有工作区的默认**，按布局排列时显示布局缩略图（自定义布局排在内置布局之后，**自定义…** 打开布局页），**⇆** 左右排 ⇄ 上下排，以及它的窗口列表，每个窗口可**浮动**（自动平铺和手动；按布局排列时浮动得先聚焦窗口，请用 `⌥T`）或**以后都放这里**（直接加一条应用规则）。面板里的全屏那一行保留**退出全屏**、去掉**前往**；面板快捷键和设成「打开面板」的鼠标按键都在鼠标所在的那块屏上打开面板；设置 → 菜单栏里的预览只做展示。把工作区拖到另一块屏上就长期放在那块屏（那块屏排第一，其余作为备选）；把应用图标拖到别的工作区就把窗口移过去。没有下拉菜单；问题行、撤销、暂停、设置和退出保留。删除了菜单栏的宽度、显示密度、行为标签和点击编号设置。
- **打开面板不再挪动鼠标。** 有些显示器（多为副屏或竖屏）的菜单栏被 macOS 算作桌面的一部分，在那里点 WorkspaceMenu 会被当成点了那块屏的桌面：焦点切到那块屏的工作区，用入门配置时鼠标还会跳到屏幕中央。现在点任何菜单栏都不动焦点和鼠标；在另一块屏上点菜单栏下方的桌面，仍会切到那块屏的工作区。
- **`⌥\` 在各模式下都是翻转方向。** 按布局排列时，`⌥\`（`layout horizontal vertical`）现在换成另一个方向的布局（*等宽分列* ⇄ *等高分行*，*主窗口与堆叠* ⇄ *主窗口在上*），和 **⇆**、自动平铺一致，不再是「上一个布局」。「上一个布局」不再有默认快捷键：可以在面板里直接点布局，或在设置 → 快捷键里录一个（配置里是 `arrange prev`）。

### v1.2.0 中文

- **从手动摆放开始。** 全新安装且没有 AeroSpace 配置时，保留现有窗口位置和台前调度设置。升级用户与已有配置的用户沿用原行为。先选起步方式，主动点击后再请求辅助功能权限，最后试切工作区。
- **按需增加自动化。** 引导卡片、窗口行为设置、面板、检查器、右键菜单、快捷键表和使用指南均按「手动摆放 → 按布局排列 → 自动平铺」展示。展开「自动平铺默认选项」可微调形状和方向。选择手动后不再提示切回平铺。
- **升级提示。** 移除原生全屏工作区条目和两个相关开关。菜单栏条、初始 `⌥Tab` 和侧键只切换桌面工作区。侧键只轮换有窗口的数字桌面。`list-workspaces --empty no` 和 `--empty yes` 仅按桌面窗口判断，结果互补，按占用轮换时跳过仅有原生全屏窗口的来源工作区。
- **一键收回全屏窗口。** 内置平铺下，有全屏窗口时面板和工作区页才显示「全部退出全屏并移至工作区 X」。通过辅助功能逐窗确认退出，处理分屏联动并按目标工作区的行为整理。展开「查看窗口」可单独「前往」或「退出全屏」。诊断报告记录 `Fullscreen windows: N`，台前调度提示说明了所有可见桌面的影响。

### v1.1.0 中文

- **原生全屏空间。** 内置平铺在菜单栏、面板和主窗口中按显示器列出全屏窗口，分屏浏览时每个窗口各一项。检查器支持前往和退出全屏，桌面锚点帮助切回空工作区。在快捷键设置中可让侧键循环包含全屏窗口。
- **GitHub 版本检查。** 在“通用 → 关于”手动检查，或保留默认的每日静默检查。按数字比较稳定版版本号，校验 GitHub 发布页和通用版 ZIP 链接，无新增依赖，不发送遥测数据。安装仍由你操作。
- **切换与诊断。** 桌面工作区选取最近聚焦窗口时跳过原生全屏窗口，也不会把它们移到屏幕角落。切换空间后刷新当前入口。诊断报告增加全屏设置、数量及自动检查更新开关，不含窗口标题或 ID。

### v1.0.0 中文

- 初始配置提供九个工作区和一套快捷键。没有自定义配置时，内置引擎与使用指南（`⌘/`）共用同一套默认按键。已有绑定优先。
- 全新安装时侧键切换默认关闭，升级保留原设置。指针所在屏幕上有窗口的数字工作区不足两个时，前进和后退键交给当前应用。无需 Karabiner 或辅助脚本。
- 修复启用鼠标随窗口居中时，切换工作区导致指针跳到屏幕底角的问题。
- 拖动吸附在松手时重新判断指针位置和 Option 键状态。跨屏松手会取消吸附。隐藏工作区会保留撤销记录，切回后即可重试。
- 在**设置 → 状态检查**复制脱敏诊断报告。完整手册提供[简体中文](docs/manual.zh-CN.md)与[英文](docs/manual.md)版本。

### 早期版本

- **0.7.0** 加入内置鼠标侧键切换、快捷键冲突处理和交互式使用指南。
- **0.6.0** 加入拖动吸附、新窗口自动吸附和共用布局快捷键。
- **0.5.0** 整合菜单栏工作区、面板与统一主窗口。
- **0.4.0** 加入按工作区设置窗口行为及台前调度协同。
