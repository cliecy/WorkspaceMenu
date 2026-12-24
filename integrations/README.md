# Optional handoff for two apps · 双应用菜单栏接管（可选）

[WorkspaceMenu 2.1.1](../README.md) includes a tiling engine and a single menu bar item. **Built-in tiling needs no patch.** This page is for people who compile a separate AeroSpace app and want its native menu to disappear while WorkspaceMenu is connected in **Separate AeroSpace app** mode.

[WorkspaceMenu 2.1.1](../README.zh-CN.md) 已内置平铺引擎，只有一个菜单栏项目。**内置平铺无需补丁。** 本页仅适用于自行编译独立版 AeroSpace、希望在 WorkspaceMenu 的**独立 AeroSpace 应用**模式连接后自动隐藏原菜单的用户。

Leave AeroSpace enabled in System Settings → Menu Bar. Turning it off on stock 0.22.1-Beta can quit the window manager. Stock 0.22.1-Beta and WorkspaceMenu’s embedded engine do not support the `show-menu-bar-icon` key.

请保留“系统设置 → 菜单栏”中的 AeroSpace 开关。关闭它可能导致官方 0.22.1-Beta 退出。官方 0.22.1-Beta 与 WorkspaceMenu 内置引擎均不支持 `show-menu-bar-icon`。

## Automatic handoff · 自动接管

The [patch](aerospace-menu.patch) applies to a **separate AeroSpace source checkout**. Leave `Vendor/AeroSpace` and the matching CLI inside WorkspaceMenu unchanged.

[补丁](aerospace-menu.patch)用于**另外下载的 AeroSpace 源码**。请保留 WorkspaceMenu 内的 `Vendor/AeroSpace` 和配套命令行工具。

- The native icon stays visible until AeroSpace has Accessibility permission and exactly one running copy of WorkspaceMenu signals readiness. The two processes exchange a local query and a single readiness bit. No window titles or app lists are included.
- AeroSpace 拥有辅助功能权限、且只有一个 WorkspaceMenu 实例正在运行并发出就绪信号时，原图标才会隐藏。两端只交换本机查询和就绪状态，不发送应用清单或窗口标题。
- Pausing AeroSpace keeps the **Resume** control in WorkspaceMenu. When the companion disconnects or quits, the native menu returns. The bridge also watches running applications to handle an unexpected exit.
- 暂停 AeroSpace 后仍可从 WorkspaceMenu 恢复。WorkspaceMenu 断连或退出时，原菜单会恢复。桥接代码还会监听进程变化，处理意外退出。
- This patch is independent of [upstream PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380). Leave the macOS menu bar switch on and omit `show-menu-bar-icon` when using this patch.
- 本补丁和[上游 PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380)可分别使用。使用本补丁时，请保留系统的菜单栏开关，不要添加 `show-menu-bar-icon` 配置项。

## Build from source · 源码编译

The patch applies to AeroSpace [v0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/tree/v0.22.1-Beta) and that version with the two [PR #2411](https://github.com/nikitabobko/AeroSpace/pull/2411) changes through `698c5d3e`. Use a clean clone and the [upstream build prerequisites](https://github.com/nikitabobko/AeroSpace/blob/v0.22.1-Beta/dev-docs/development.md), including signing setup. The upstream release script requires a clean working tree. Run from the WorkspaceMenu repository root. These commands create a local commit in a separate checkout and build the app without installing it.

补丁已在上述两个源码版本验证可应用。先按[上游开发说明](https://github.com/nikitabobko/AeroSpace/blob/v0.22.1-Beta/dev-docs/development.md)准备工具和签名证书。上游发布脚本要求工作区干净。以下命令从 WorkspaceMenu 仓库根目录执行，会在独立目录创建本地提交并编译，不会自动安装。

```sh
patch="$PWD/integrations/aerospace-menu.patch"
git clone --branch v0.22.1-Beta --depth 1 https://github.com/nikitabobko/AeroSpace.git ../AeroSpace-handoff
cd ../AeroSpace-handoff
git switch -c local/workspacemenu
git apply --check "$patch"
git apply --index "$patch"
git commit -m "Hand off the menu bar when WorkspaceMenu is ready"
./build-release.sh --build-version 0.22.1-Beta-handoff
```

Keep copies of the previous app and CLI. Quit both apps, install the matching `.release/AeroSpace.app` and `.release/aerospace` together, and launch AeroSpace. macOS may ask you to grant Accessibility access again after the signature changes. To undo the change, restore the previous app and CLI. No TOML changes are needed.

备份原应用和命令行程序，退出两个应用后换用本次编译的 `.release/AeroSpace.app` 和 `.release/aerospace`，再启动 AeroSpace。签名改变后，macOS 可能要求重新允许辅助功能。回滚时换回原来的两项即可，无需改动 TOML。

## Verification · 验证

Run `make test` in WorkspaceMenu for the isolated bridge tests. On a Mac, launch AeroSpace first and check its native menu. Open WorkspaceMenu. It automatically uses **Separate AeroSpace app** mode. Wait for the workspace strip. Pause and resume through the panel. Quit WorkspaceMenu and confirm the native menu returns.

在 WorkspaceMenu 仓库执行 `make test` 可运行隔离测试。实机验证时，先启动 AeroSpace，确认原菜单可见。再打开 WorkspaceMenu，它会自动使用**独立 AeroSpace 应用**模式。检查原图标是否隐藏，再通过面板暂停和恢复。退出 WorkspaceMenu 后，确认原菜单重新出现。

## Static icon setting in other builds · 其他版本的固定隐藏选项

Only a separate AeroSpace build that implements [PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380) can use `show-menu-bar-icon = false`. Place it before the first TOML section and reload the config. Set it to `true` to restore the native icon. Remove the key before using the same config with stock AeroSpace or built-in tiling. See [discussion #2072](https://github.com/nikitabobko/AeroSpace/discussions/2072).

仅当独立版 AeroSpace 实现了 [PR #2380](https://github.com/nikitabobko/AeroSpace/pull/2380) 时，才可在配置文件第一个 TOML 分区前写入 `show-menu-bar-icon = false`，然后重新载入配置。改回 `true` 可恢复原图标。换回官方版或内置平铺前，请先从共享配置中移除此项。背景见[讨论 #2072](https://github.com/nikitabobko/AeroSpace/discussions/2072)。
