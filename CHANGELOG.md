# WorkspaceMenu changelog · 更新日志

[English](#english) · [简体中文](#简体中文) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

## English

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
