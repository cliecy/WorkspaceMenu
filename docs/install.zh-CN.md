# 安装、更新与卸载 WorkspaceMenu

[English](install.md) · [返回首页](../README.zh-CN.md) · [新手引导](getting-started.zh-CN.md) · [完整用户手册](manual.zh-CN.md)

WorkspaceMenu 3 需要 macOS 15.4 或更高版本，以及 Apple 芯片的 Mac。AeroSpace 已经内置，不用另装软件，也不用写配置文件。

**如果系统更旧（例如 macOS 14），或者是 Intel Mac，请用版本 2。**它是支持这些 Mac 的最后一个版本。Homebrew 会在这些 Mac 上自动安装它；ZIP 在[版本 2 的发布页](https://github.com/cliecy/WorkspaceMenu/releases?q=v2)。

## Homebrew

新安装时运行 `brew install --cask cliecy/tap/workspacemenu`。以后升级时运行 `brew update && brew upgrade --cask cliecy/tap/workspacemenu`。WorkspaceMenu 可以开着，Homebrew 会先退出它，升级后再打开。如果提示没能退出，请自己退出再打开。

Homebrew 自动核对下载包。若已手动安装相同版本，可用 `brew install --cask --adopt cliecy/tap/workspacemenu` 接管完全一致的应用。若文件不同，请继续用 ZIP 升级，避免覆盖本地构建。

## ZIP

1. 在[版本 3 的发布页](https://github.com/cliecy/WorkspaceMenu/releases?q=v3)找到最新的正式版（不是 beta 测试版），下载 `WorkspaceMenu-<版本号>-macOS15.4-arm64.zip` 和对应的 `.sha256` 文件，放在“下载”文件夹。
2. 解压前在终端运行以下命令，只有看到 `OK` 才继续。

   ```sh
   cd "$HOME/Downloads"
   shasum -a 256 -c WorkspaceMenu-*-arm64.zip.sha256
   ```

   版本 2 请在[版本 2 的发布页](https://github.com/cliecy/WorkspaceMenu/releases?q=v2)下载最新的 `WorkspaceMenu-<版本号>-macOS-universal.zip`，并改为核对 `WorkspaceMenu-*-macOS-universal.zip.sha256`。

3. 解压，把整个 `WorkspaceMenu.app` 拖入 `/Applications` 或 `~/Applications`，再从该目录打开。各篇文档里的命令以 `~/Applications` 为例。

## 首次打开

发布版采用**固定自签名，未经 Apple 公证**。若 macOS 提示无法验证开发者，请关闭提示。仅在确认下载来源可信时，打开**系统设置 → 隐私与安全性**，向下滚动，在 WorkspaceMenu 旁点**仍要打开**，再确认**打开**。详见 [Apple 官方说明](https://support.apple.com/en-us/102445)。

**校验失败或系统提示应用已损坏、含有恶意软件时，请停止操作。** 不要绕过警告。请从官方发布页重新下载并校验，或检查源码后自行编译。

随后 WorkspaceMenu 会打开引导卡片。[新手引导](getting-started.zh-CN.md#第-1-步完成首次启动引导卡片)会带你走一遍，包括辅助功能权限。

## 更新

用 ZIP 手动替换前，请先退出 WorkspaceMenu。用 [Homebrew](#homebrew) 升级时可以开着。如果你已有 AeroSpace 配置，在启用内置平铺前请先检查其中的 `after-startup-command` 启动命令，因为它们可以在你的 Mac 上执行脚本。

Homebrew 和 ZIP 使用同一份自签名应用，未经 Apple 公证。从 1.3.1 或更早版本升级或改用本地构建时，若无法控制窗口，请退出应用，在「系统设置 → 隐私与安全性 → 辅助功能」（macOS 27.0 到 27.2 叫「设备控制和数据访问」，27.3 起叫「系统与App保护覆盖」）移除旧条目，重新添加并启用 WorkspaceMenu，再打开应用。停在屏幕边缘的窗口会随之回到原来的工作区。以后沿用同一签名通常能保留授权。

内置的更新检查见[检查更新](manual.zh-CN.md#检查更新)。

## 从源码编译安装

需要 Apple 芯片、macOS 15.4 或更高版本、包含 macOS SDK 的 Xcode，以及 [Swift 6.4.2](../.swift-version)。首次编译时，Swift 包管理器会自动联网下载依赖。

```sh
git clone https://github.com/cliecy/WorkspaceMenu.git
cd WorkspaceMenu
make install
```

该命令会为当前 Mac 编译应用、安装到 `~/Applications/WorkspaceMenu.app`（替换旧版时自动保留带时间戳的备份），并立即打开。

> **源码编译提示：** 在每台 Mac 上运行一次 `./scripts/local-signing.sh`，会在登录钥匙串中创建本地签名证书 `"WorkspaceMenu Local Signing"`。之后重新编译会自动使用该证书，通常能保留辅助功能权限。

## 退出与卸载

点击面板底部的**退出**，或在面板、主窗口中按 **`⌘Q`**。内置平铺会停止，所有受管窗口都会重新显示（若台前调度曾被关闭也会恢复）。这一步需要权限，所以请先退出再删除授权，否则其他工作区的窗口会留在屏幕边缘。使用**独立 AeroSpace 应用**时，AeroSpace 会继续运行；如需一并退出，可在**设置 → 通用**的**退出 AeroSpace…** 中确认。

卸载时，请先[撤回可选快捷键](../examples/README.md#undo--恢复)，再将 `WorkspaceMenu.app` 移到废纸篓。如果你仍在使用独立版 AeroSpace，可保留共享的 `aerospace.toml` 配置文件。
