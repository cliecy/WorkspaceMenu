<p align="center">
  <img src="assets/WorkspaceMenu.png" width="88" height="88" alt="">
</p>

# WorkspaceMenu for AeroSpace

[English](README.md) · [下载发布版](https://github.com/cliecy/WorkspaceMenu/releases) · [MIT 许可证](LICENSE)

在 macOS 菜单栏直接查看每个 [AeroSpace](https://github.com/nikitabobko/AeroSpace) 工作区里有哪些应用，点一下就能切换。连接多台显示器时，还能同时看到每块屏幕当前显示的工作区。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/overview-dark-zh.png">
  <img src="assets/overview-light-zh.png" width="964" alt="WorkspaceMenu 菜单栏和主窗口，三块屏幕上的 11 个工作区">
</picture>

预览使用示例数据。蓝色是当前焦点，青绿色是其他屏幕正在显示的工作区。

## 使用方法

- **点击菜单栏中的工作区**，直接切换过去。
- **左键点击纸飞机**，打开主窗口。可以按显示器浏览工作区，也可以搜索应用名或工作区名，再点击结果切换。
- **右键点击工作区栏任意位置**，可以暂停或恢复 AeroSpace、打开配置文件或重新载入配置，也能在“应用图标”“仅编号”和“仅可见”三种显示方式间切换。

菜单栏空间有限时，可在主窗口的“菜单栏外观”中设置最大宽度。界面跟随系统语言，支持简体中文和英文。

## 安装 0.1.0

需要 macOS 14 或更高版本。请先启动 [AeroSpace 0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) 或支持 `aerospace subscribe --all` 的兼容版本。安装时保留现有 AeroSpace 配置即可。更新前，请先右键点击菜单栏中的 WorkspaceMenu 并退出。

### 从源码安装

安装带有 Swift 6 的 Xcode 16 或更高版本，然后在终端运行以下命令。

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

这会为当前 Mac 编译应用，安装到 `~/Applications/WorkspaceMenu.app` 并启动。更新已有安装时，安装脚本会在同一目录备份旧版，文件名中带有时间戳。

### 使用发布版 ZIP

从[发布页](https://github.com/cliecy/WorkspaceMenu/releases)下载 macOS 通用版 ZIP，解压后将 `WorkspaceMenu.app` 移到 `~/Applications`，再打开应用。发布版使用本地临时签名（ad hoc），未经 Apple 公证。如果 macOS 阻止打开，请使用上面的源码安装方式。

## 菜单栏设置

### 自动接管

[可选的 AeroSpace 补丁](integrations/README.md)让原图标在 WorkspaceMenu 就绪后自动隐藏，退出时恢复。使用此功能需要编译对应的 AeroSpace。单独安装 WorkspaceMenu 不会改动 AeroSpace。

### 其他版本

**使用官方 0.22.1-Beta 时，请保留 AeroSpace 自带的图标。** 在“系统设置 → 菜单栏”里关闭 AeroSpace 可能导致窗口管理器退出。

如果你的 AeroSpace 版本已包含 [PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380)，可以只保留 WorkspaceMenu 来显示工作区。把下面这行写到 AeroSpace 配置文件的顶层，放在第一个 TOML 分区之前，然后重新加载配置。改回 `true` 即可恢复原图标。

```toml
show-menu-bar-icon = false
```

官方 0.22.1-Beta 不支持此选项。相关讨论见 [AeroSpace #2072](https://github.com/nikitabobko/AeroSpace/discussions/2072)。

- [将 WorkspaceMenu 移到时钟旁边](docs/position.md)
- [跟随 AeroSpace 启动，或添加可选的快捷键和鼠标侧键](examples/README.md)

## 退出与卸载

右键点击菜单栏图标，选择**退出 WorkspaceMenu**。

如需卸载，请先恢复你隐藏过的 AeroSpace 原图标，[移除自行添加的启动命令或快捷键](examples/README.md#undo--恢复)，再将 `~/Applications/WorkspaceMenu.app` 移到废纸篓。

[参与开发与测试](CONTRIBUTING.md) · [MIT 许可证](LICENSE)
