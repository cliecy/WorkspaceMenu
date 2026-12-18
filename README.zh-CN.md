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

*界面示例使用模拟数据。截图早于下文介绍的 0.5 版界面重新设计。*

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

WorkspaceMenu 默认使用**内置平铺**，首次启动时会打开主窗口，显示简短的设置卡片：

1. **允许辅助功能。** 请在“系统设置 → 隐私与安全性 → 辅助功能”中允许 **WorkspaceMenu**。WorkspaceMenu 会在两秒内发现授权，并提示“已授权，平铺已开启。”
2. **选择默认的窗口行为**（见下文）。
3. **试一试：** 点击菜单栏中的编号。

如果独立版 [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) 或兼容版本已在运行，WorkspaceMenu 本次会改用它（**独立 AeroSpace 应用**），提供菜单栏、面板和主窗口，无需单独授予辅助功能权限。使用内置平铺期间启动独立版 AeroSpace，WorkspaceMenu 会自动退出。可在**设置 → 通用 → 平铺引擎**中更改引擎，点击**立即重新启动**生效。

## 菜单栏

菜单栏按显示器分组，顺序与显示器在桌面上的摆放一致，每组以一个小显示器图标开头。当前工作区为实心，其他显示器上正在显示的工作区为描边，有窗口的工作区为普通样式。较长的名称在所有界面中统一缩短为八个字符，完整名称见提示。

- **点击编号**即可前往该工作区。也可在**设置 → 菜单栏**中改为点击编号时打开面板。
- **点击其他位置或右键**打开**面板**：显示引擎状态、需要处理的事项、各显示器及其工作区，以及当前工作区的卡片。暂停平铺时工作区仍会列出。
- 编号后面的标签显示当前工作区的**窗口行为**（自动、按布局或手动）。点击它会打开面板并定位到该卡片，不会直接更改任何设置。
- 空间不足时（例如刘海旁），依次隐藏应用图标和空工作区，最后每台显示器只显示当前工作区和其余数量。名称不会被进一步截短。
- **打开 WorkspaceMenu**（面板中按 ⌘O）打开主窗口：左侧是工作区地图，右侧是所选工作区的检查器，所有设置都在侧栏中。搜索可以查找工作区、应用和设置。

每项更改立即生效，并在一行消息中报告，可**撤销**（⌘Z）。没有“保存”按钮。面板和主窗口都未打开时，会改为显示简短提示（可在**通用**中关闭）。

界面跟随系统语言，支持简体中文和英文。你还可以[将菜单栏项目移到时钟旁边](docs/position.md)，或[添加键盘快捷键和鼠标侧键](examples/README.md)。

## 窗口行为

使用内置平铺时，每个工作区可以选择三种行为之一，详见[窗口行为](docs/window-modes.md#简体中文)。

| 行为 | 效果 |
| --- | --- |
| **自动平铺** | 新窗口自动并排铺满屏幕。 |
| **按布局排列** | 窗口保持原位，选择布局（等宽分列、网格、主窗口与堆叠、你自己的布局……）时才排列，可**撤销**。 |
| **手动摆放** | 普通 macOS 窗口，不会自动排列。 |

- **工作区默认行为**（设置 → 窗口行为）适用于所有**跟随默认**的工作区。
- 为某个工作区选择的行为或布局会单独保存，**即使与当前默认相同**，之后更改默认时它也保持不变。**改为跟随默认**会让它重新跟随默认；**重置工作区…**会清除它的行为、布局和显示器设置。
- 面板中的**不排列此窗口** / **排列此窗口**作用于当前窗口。窗口不参与排列时，**以后总是这样…**可以添加[应用规则](#应用规则)：针对**类似的窗口**（标题包含相同文字）、该应用的**所有窗口**，或打开**应用规则**进一步调整。让窗口不参与排列后，消息中也会显示这两个选项十秒钟。
- 只要有可见工作区在平铺，台前调度就会关闭，之后再恢复；由操作引起的每次更改都会在消息中注明。

## 配置与命令行

内置平铺读取 AeroSpace 配置。请在 `~/.aerospace.toml` 和 `~/.config/aerospace/aerospace.toml` 中**选择一处**，同时存在会产生冲突，**设置 → 状态检查**会说明如何处理。设置了 `XDG_CONFIG_HOME` 时，用它替代 `~/.config`。两处均无配置时，应用使用内置默认值；你第一次更改设置时会创建 `~/.config/aerospace/aerospace.toml` 并提示。

以下设置保存在引擎使用的配置文件中：

| 设置 | 位置 | 配置项 |
| --- | --- | --- |
| 把工作区固定到显示器 | 检查器 › 显示器、**显示器**页（把工作区拖到显示器上） | `[workspace-to-monitor-force-assignment]` |
| 新工作区的自动平铺形状和方向 | **窗口行为** | `default-root-container-layout`、`default-root-container-orientation` |
| 间距 | **窗口行为** | `gaps.inner.*`、`gaps.outer.*` |
| 应用规则 | **应用规则** | `[[on-window-detected]]` |

工作区可以依次尝试多台显示器，例如“工作区 chat 依次在 LG ULTRAFINE、DELL U2723QE、主显示器上打开。”选择或拖放到一台显示器时，若不会丢失任何设置就立即生效。如果工作区已列出多台显示器，或它的显示器当前未连接，WorkspaceMenu 会先询问：**添加为备选**、**将 DELL 设为首选**或**仅使用 DELL**。这样，固定在家中显示器上的工作区，拖到公司的显示器上后也不会丢失原来的设置。原始匹配文字在**更多选项**中。

更改会在片刻后保存，同时进行的多项更改一起保存。只改写你修改过的行，注释、顺序和其他内容保持原样。写入前，WorkspaceMenu 会在同一目录保留备份（`aerospace.toml.bak-YYYYMMDD-HHMMSS`，每十分钟最多一份，保留最新 20 份），用 `--check-config` 检查修改后的副本，一次性替换原文件并重新载入引擎。如果文件在此期间被其他程序修改，会先重新读取，再应用你的更改。**设置 → 高级**中列出备份，可**恢复**。**打开配置文件…**会用你的默认编辑器打开文件；在那里编辑后用**重新载入配置**（⌘R）生效。修改 `after-startup-command` 需重启应用才能执行。

### 应用规则

**设置 → 应用规则**把你的 `on-window-detected` 规则显示为句子，例如“打开 Safari 时，标题包含“Picture in Picture” → 浮动（不排列）”。规则从上到下执行；如果某条规则因为前面的规则已匹配相同窗口而永远不会执行，会被标出，并提供**移到它上面**。新规则排在最前，并可应用到已经打开的窗口。表单无法表达的规则保持原样，只读显示。

载入前可以用以下命令检查配置，请将最后的路径改成实际文件位置。检查只解析配置，不执行脚本，也不会接管窗口。

```sh
"$HOME/Applications/WorkspaceMenu.app/Contents/MacOS/WorkspaceMenu" --check-config "$HOME/.aerospace.toml"
```

自带命令行工具默认通过独立的本地套接字连接 WorkspaceMenu。启用内置平铺后，可在终端运行以下命令。

```sh
cli="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
"$cli" list-workspaces --all
```

使用独立 AeroSpace 应用时，可用它的命令行工具，或运行 `WORKSPACEMENU_EXTERNAL=1 "$cli" list-workspaces --all`。这个变量只指定本次命令的连接目标。外部脚本如何设置 `AEROSPACE_CLI`，请看[脚本示例](examples/README.md)。

## 状态检查

**设置 → 状态检查**用通俗的语言检查：辅助功能权限、平铺引擎、配置文件、显示器排列、台前调度、鼠标侧键、`karabiner.json` 以及每个已连接的鼠标和键盘。需要你处理的事项也会显示在面板的**需要处理**中，并附带修复方法。原始数值（设备 ID、Karabiner 变量）在**详细信息**中。

- **鼠标侧键**说明侧键当前交给 WorkspaceMenu，还是走 ⌃←/⌃→ 兜底。Karabiner 无法读回变量，因此应用根据设置它的条件推断：平铺已开启，且 `karabiner-sync.sh` 持有其锁文件。
- `~/.config/karabiner/karabiner.json` 中没有任何已启用的设备专用规则匹配的鼠标会被列出，它的侧键将走通用规则。
- Karabiner 未接管的鼠标或键盘（例如同时报告指针设备的键盘）提供**让 Karabiner 接管**。确认后，会先把 `karabiner.json` 备份为 `karabiner.json.bak-YYYYMMDD-HHMMSS`，再添加 `"ignore": false` 的 `devices` 条目。Karabiner 会自动重新载入。
- AeroSpace 把隐藏的窗口放在所在显示器底角外侧，因此每块显示器都需要一个空闲的左下角或右下角（[指南](https://nikitabobko.github.io/AeroSpace/guide#proper-monitor-arrangement)）。若某块显示器两个底角外侧都有其他显示器，状态检查会指出它，以及空出一个底角所需的最小移动。

## 退出与卸载

在面板底部选择**退出**，或在面板或主窗口中按 ⌘Q。内置平铺会停止，受管理的窗口会重新显示。使用独立 AeroSpace 应用时，AeroSpace 会继续运行；在面板的 **⋯ → 退出 AeroSpace…** 中确认后可将其退出。卸载时，先[撤回可选快捷键](examples/README.md#undo--恢复)，再将应用移到废纸篓。仍在使用的 AeroSpace 共享配置可以保留。

## 致谢与许可

WorkspaceMenu 是采用 [MIT 许可证](LICENSE)的独立项目。内置平铺引擎和命令行工具基于 Nikita Bobko 的 [AeroSpace v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta)，包含 [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411) 的改动。详见 [AeroSpace 的 MIT 许可证](Vendor/AeroSpace/LICENSE.txt)、[第三方许可声明](Vendor/AeroSpace/legal/third-party-license/)和[集成说明](Vendor/AeroSpace/UPSTREAM.md)。

[参与开发与测试](CONTRIBUTING.md) · [自行编译独立版 AeroSpace 时可选的菜单栏接管补丁](integrations/README.md)
