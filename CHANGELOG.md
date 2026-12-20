# WorkspaceMenu changelog · 更新日志

[English](#english) · [简体中文](#简体中文) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

## English

### Unreleased

- **Arrange by layout follows the screen.** The new factory default layout, **Follow screen**, uses Main and stack on landscape displays and the new **Main on top** layout on portrait ones, and switches when a workspace moves to a display of the other shape. Workspaces with a layout of their own keep it. Upgrades keep a default layout you picked; the old factory default, Columns, becomes Follow screen. Pick a fixed default in Settings → Window behaviour.
- Added maintainer rules for agents in [AGENTS.md](AGENTS.md).
- **Your split direction stays put.** With `default-root-container-orientation = 'auto'`, a split direction you set yourself (for example with `layout horizontal vertical`) is now kept when a workspace moves between landscape and portrait displays, including after closing the lid, sleep or unplugging a display. Directions that 'auto' picked still follow the display's shape.
- **Pick what each mouse button does.** Settings → Shortcuts → Mouse buttons now has a menu for the Back, Forward and Middle buttons: previous or next workspace on the pointer’s display, open the panel, any window behaviour or layout action, or the normal click. Choices that match a preset select it; anything else is **Custom**. Holding `⌘`, pausing tiling or going offline still passes clicks through.
- **iPhone Mirroring no longer flickers in the screen corner.** Hidden-workspace windows that move themselves back next to the screen corner, such as iPhone Mirroring, are left there instead of being parked again on every refresh.
- **A leaner menu bar.** The strip shows numbers only, every number the same width, so it no longer grows and shrinks as windows open; when it does not fit it switches to one compact form (current number plus dots), and a badge on the logo shows paused or problems. The panel keeps only workspace tiles with app icons, a **⇆** side by side ⇄ stacked button, Pause, Settings and Quit, plus a row that appears only when something needs fixing; it has no menus and never scrolls. **⇆** works like `⌥\` on Auto-tile (the direction is kept on every display) and on Arrange by layout (*Columns* ⇄ *Rows*, *Main and stack* ⇄ the new *Main on top*, saved per workspace). Window behaviour, layouts, display pins, config and update actions moved to the main window. The menu bar settings for width, density, behaviour tag and number click are removed.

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

- **按布局排列跟随屏幕。** 新的出厂默认布局「跟随屏幕」在横屏上用主窗口与堆叠，在竖屏上用新增的「主窗口在上」，工作区搬到形状不同的屏幕时自动切换。单独选过布局的工作区保持不变。升级时保留你选过的默认布局；旧的出厂默认「等宽分列」改为跟随屏幕。可在设置 → 窗口行为中改选固定的默认布局。
- 新增面向维护 agent 的规则文档 [AGENTS.md](AGENTS.md)。
- **手动设定的分割方向不再被翻回去。** 使用 `default-root-container-orientation = 'auto'` 时，你自己设定的分割方向（例如用 `layout horizontal vertical`）在工作区于横屏和竖屏之间移动时会保留，合盖、睡眠唤醒或拔插显示器后也一样。由 auto 自动选定的方向仍随屏幕形状变化。
- **自由设置每个鼠标按键。** 设置 → 快捷键 → 鼠标按键 现在为侧后键、侧前键和中键各提供一个菜单：切到指针所在屏幕的上一个或下一个工作区、打开面板、任意窗口行为或布局操作，或保持原功能。与预设一致时自动选中该预设，否则为**自定义**。按住 `⌘`、暂停平铺或离线时，点击仍交给应用。
- **iPhone 镜像不再在屏幕角落闪烁。** 隐藏工作区里会自己挪回屏幕角落附近的窗口（如 iPhone 镜像）会静止留在那里，不再每次刷新都被推回去、来回跳动。
- **更精简的菜单栏。** 菜单栏条只显示编号，每个编号一样宽，不会再随窗口开关忽宽忽窄；放不下时换成唯一的紧凑形态（当前编号加圆点），暂停或出问题时在标志上显示角标。面板只留带应用图标的工作区格子、**⇆** 左右排 ⇄ 上下排按钮、暂停、设置和退出，以及只在出问题时出现的一行；没有下拉菜单，也不会滚动。**⇆** 和 `⌥\` 一样，自动平铺时切换方向并在每块屏上保持，按布局排列时在*等宽分列* ⇄ *等高分行*、*主窗口与堆叠* ⇄ 新增的*主窗口在上*之间切换并按工作区保存。窗口行为、布局、固定到显示器、配置文件和检查更新移到主窗口。删除了菜单栏的宽度、显示密度、行为标签和点击编号设置。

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
