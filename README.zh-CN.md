<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu

[English](README.md) · [下载发布版](https://github.com/cliecy/WorkspaceMenu/releases) · [MIT 许可证](LICENSE)

在 Mac 上自动平铺窗口，从菜单栏查看每块屏幕上的应用，点击即可切换工作区。**WorkspaceMenu 0.4.0** 将平铺引擎、菜单栏和 `aerospace` 命令行工具装进同一个应用。支持 macOS 14 及以上版本，无需另装 AeroSpace。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/overview-dark-zh.png">
  <img src="assets/overview-light-zh.png" width="964" alt="WorkspaceMenu 界面示例，三块屏幕上的 11 个工作区">
</picture>

*界面示例使用模拟数据。蓝色标出当前焦点，青绿色标出其他屏幕正在显示的工作区。*

## 安装

更新前，请先退出正在运行的 WorkspaceMenu。如果你已有 AeroSpace 配置，选择内置平铺前请检查其中的启动命令。这些命令可以在你的 Mac 上执行脚本。

**从[发布页](https://github.com/cliecy/WorkspaceMenu/releases)下载** · 选择 0.4.0 的 macOS 通用版 ZIP，支持 Apple 芯片和 Intel。解压后将整个 `WorkspaceMenu.app` 移到 `~/Applications`，再打开应用。发布版使用本地临时签名（ad hoc），未经 Apple 公证。如果 macOS 阻止打开，请从源码编译。

**从源码安装** · 准备好 Xcode、macOS SDK 和 Swift 6.4.2。首次编译时，Swift 包管理器会联网下载依赖。

```sh
git clone --branch integrated-engine https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

这会为当前 Mac 编译应用，安装到 `~/Applications/WorkspaceMenu.app` 并启动。更新已有安装时，安装脚本会在同一目录备份旧版，文件名中带有时间戳。

## 首次启动

| 选择 | 运行方式 |
| --- | --- |
| **内置平铺** | WorkspaceMenu 负责排列窗口和管理快捷键。请在“系统设置 → 隐私与安全性 → 辅助功能”中允许 **WorkspaceMenu**。 |
| **仅菜单栏** | 由独立版 [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) 或兼容版本管理窗口。WorkspaceMenu 提供菜单栏和工作区概览，无需单独为它授予辅助功能权限。 |

如果 AeroSpace 已在运行，WorkspaceMenu 本次会自动采用**仅菜单栏**模式。其他情况下，首次启动时会询问并记住你的选择。使用内置平铺期间启动独立版 AeroSpace，WorkspaceMenu 会自动退出。重新打开 WorkspaceMenu 即可让两个应用配合使用。

想换到内置平铺时，点击纸飞机，选择**菜单栏外观 → 下次启动 → 内置平铺**。退出两个应用，然后只打开 WorkspaceMenu。请检查独立版 AeroSpace 是否也设置了登录时自动启动。

## 快速上手

- **点击菜单栏中的工作区**即可切换。使用[默认快捷键](Vendor/AeroSpace/docs/config-examples/default-config.toml)时，先按 **⌥⇧2** 将当前窗口移到工作区 2，再按 **⌥2** 切过去。
- **左键点击纸飞机**，按显示器浏览工作区。输入应用名或工作区名，按回车即可切换到首个搜索结果。
- **右键点击工作区栏**，可暂停或恢复平铺、打开或重新载入配置、修改[工作区设置](#工作区设置)，也能在“应用图标”“仅编号”和“仅可见”三种显示方式间切换。在主窗口的“菜单栏外观”中可以调整最大宽度。
- **为每个工作区选择窗口管理模式**（需内置平铺）：**自动平铺**、**按需平铺**（窗口自由浮动，仅在选择布局时排列，可撤销）或**原生浮动**。点击工作区栏右侧的徽标循环切换，右键徽标可选择布局。模式可随时切换、按工作区保存，并支持全局快捷键。平铺工作区会自动关闭台前调度，原生浮动时恢复。详见[窗口管理模式](docs/window-modes.md#简体中文)。

界面跟随系统语言，支持简体中文和英文。你还可以[将工作区栏移到时钟旁边](docs/position.md)，或[添加键盘快捷键和鼠标侧键](examples/README.md)。

## 配置与命令行

内置平铺读取 AeroSpace 配置。请在 `~/.aerospace.toml` 和 `~/.config/aerospace/aerospace.toml` 中**选择一处**，同时存在会产生冲突。设置了 `XDG_CONFIG_HOME` 时，用它替代 `~/.config`。两处均无配置时，应用使用内置默认值。点击“打开配置文件”可在访达中找到模板，请先复制到用户配置路径再编辑。保存后点击“重新载入配置”。修改 `after-startup-command` 需重启应用才能执行。

### 工作区设置

右键点击工作区栏选择**工作区设置…**，或在主窗口点击**工作区设置**。可为每个工作区指定显示器，并设置新工作区的布局、方向和间距。点击**保存并重新载入**会写入引擎正在使用的配置文件并重新载入。

| 设置 | 配置项 |
| --- | --- |
| 工作区 → 显示器 | `[workspace-to-monitor-force-assignment]`。可选已连接的显示器、**主显示器**、**副显示器**、**内建显示器**或**不指定**。配置中写到但当前未连接的显示器仍会列出，`['EV3895', 'main']` 这类后备列表也可整体选择。 |
| 新工作区布局 | `default-root-container-layout`：平铺或手风琴 |
| 方向 | `default-root-container-orientation`：自动、水平或垂直 |
| 窗口间距 | `gaps.inner.horizontal` 和 `gaps.inner.vertical` |
| 屏幕边缘间距 | `gaps.outer.left`、`bottom`、`top` 和 `right` |

只改写你修改过的配置项，注释、顺序和其他内容保持原样。保存前，WorkspaceMenu 会在同一目录备份为 `aerospace.toml.bak-YYYYMMDD-HHMMSS`，用 `--check-config` 检查修改后的副本，再一次性替换原文件。检查失败时原文件不变。重新载入失败时，窗口会显示错误和备份路径。按显示器分别设置的间距显示为**自定义**，除非你修改，否则保持不变。其他配置请用**打开配置文件**编辑。

载入前可以用以下命令检查配置，请将最后的路径改成实际文件位置。检查只解析配置，不执行脚本，也不会接管窗口。

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config "$HOME/.aerospace.toml"
```

自带命令行工具默认通过独立的本地套接字连接 WorkspaceMenu。启用内置平铺后，可在终端运行以下命令。

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
"$cli" list-workspaces --all
```

使用仅菜单栏模式时，可用独立版 AeroSpace 的命令行工具，或运行 `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`。这个变量只指定本次命令的连接目标。应用的运行方式请在“下次启动”中选择。外部脚本如何设置 `AEROSPACE_CLI`，请看[脚本示例](examples/README.md)。

## 诊断

鼠标按键或键盘按键与 Karabiner 规则不符时，右键菜单栏图标并打开**诊断**。它通过 `karabiner_cli --list-connected-devices` 列出已连接的鼠标和键盘，并显示：

- 侧键当前走 WorkspaceMenu 映射还是 ⌃←/⌃→ 兜底。Karabiner 无法读回变量，因此应用根据设置 `mpanda_aero` 的条件推断：AeroSpace 已启用，且 `karabiner-sync.sh` 持有其锁文件。
- `~/.config/karabiner/karabiner.json` 中没有任何已启用的设备专用鼠标按键规则匹配的鼠标。它的侧键将走兜底规则。
- Karabiner 未接管的鼠标或键盘，例如同时报告指针设备且没有 `devices` 条目的键盘。**修复**会先把 `karabiner.json` 备份为 `karabiner.json.bak-YYYYMMDD-HHMMSS`，再添加 `"ignore": false` 的 `devices` 条目。Karabiner 会自动重新载入。

AeroSpace 把隐藏的窗口放在所在显示器底角外侧，因此每块显示器都需要一个空闲的左下角或右下角（[指南](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)）。WorkspaceMenu 在启动时和显示器排列变化时检查。若某块显示器两个底角外侧都有其他显示器，菜单会显示警告并指出该显示器，以及空出一个底角所需的最小移动。

## 退出与卸载

右键点击工作区栏，选择**退出 WorkspaceMenu**。内置平铺会停止，受管理的窗口会重新显示。仅菜单栏模式下，独立版 AeroSpace 会继续运行。卸载时，先[撤回可选快捷键](examples/README.md#undo--恢复)，再将应用移到废纸篓。仍在使用的 AeroSpace 共享配置可以保留。

## 致谢与许可

WorkspaceMenu 是采用 [MIT 许可证](LICENSE)的独立项目。内置平铺引擎和命令行工具基于 Nikita Bobko 的 [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta)，包含 [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411) 的改动。详见 [AeroSpace 的 MIT 许可证](Vendor/AeroSpace/LICENSE.txt)、[第三方许可声明](Vendor/AeroSpace/legal/third-party-license/)和[集成说明](Vendor/AeroSpace/UPSTREAM.md)。

[参与开发与测试](CONTRIBUTING.md) · [自行编译独立版 AeroSpace 时可选的菜单栏接管补丁](integrations/README.md)
