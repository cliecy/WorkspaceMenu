# WorkspaceMenu changelog · 更新日志

[English](#english) · [简体中文](#简体中文) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

## English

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
