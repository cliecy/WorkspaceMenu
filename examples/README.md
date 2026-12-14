# Optional shortcuts and mouse buttons · 可选快捷键与鼠标侧键

[WorkspaceMenu](../README.md) works on its own. Pick the shortcuts you need. The [full example](aerospace.toml) includes placeholder display names and app bindings, so keep your existing config.

WorkspaceMenu 可独立使用。[完整示例](aerospace.toml) 包含显示器占位名称和应用快捷键，请保留自己的配置，按需合并下方片段。

## 1. Copy the helpers · 复制辅助文件

Run from the repository root. `cp -n` skips existing files. For keyboard shortcuts alone, copy only `workspace.sh`. For Varmilo remapping alone, copy only the JSON file.

从仓库根目录执行，已有同名文件会跳过。只用工作区快捷键时，仅需复制 `workspace.sh`。只改阿米洛键盘时，仅需复制 JSON 规则。

```sh
aero="$HOME/.config/aerospace"
rules="$HOME/.config/karabiner/assets/complex_modifications"
mkdir -p "$aero/karabiner" "$rules"
cp -n examples/karabiner/workspace.sh "$aero/karabiner/"
cp -n examples/karabiner-sync.sh "$aero/"
cp -n examples/karabiner/workspace.json "$rules/"
```

For the optional Chinese [shortcut reference](cheatsheet.html), copy it with `cp -n examples/cheatsheet.html "$aero/"` and merge the Option–G binding below. The full example includes launch shortcuts for cmux, Ghostty, Chrome and other apps. Adapt those entries to the software you use.

需要[中文快捷键手册](cheatsheet.html)时，执行 `cp -n examples/cheatsheet.html "$aero/"`，再合并下方的 ⌥ G 快捷键。完整示例中的 cmux、Ghostty、Chrome 等启动命令请按已安装的软件调整。

## 2. Merge into AeroSpace · 合并至现有配置

Add only the startup entries you need to the top-level `after-startup-command` array, before the first TOML section. The first launches the app if installed at the path shown. The second enables mouse integration.

在第一个 TOML 分区之前，将需要的命令追加到顶层 `after-startup-command` 数组。第一行启动菜单栏应用，请按实际安装位置调整。第二行用于同步鼠标侧键状态。

```toml
after-startup-command = [
    'exec-and-forget /usr/bin/open "$HOME/Applications/WorkspaceMenu.app"',
    'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner-sync.sh"',
]
```

Add any unused bindings to your existing `[mode.main.binding]` section. Option–Tab cycles forward, Shift reverses direction, and Option–I shows all displays and apps.

将未占用的快捷键加入已有的 `[mode.main.binding]` 分区。⌥ Tab 正向切换，加 ⇧ 反向切换。⌥ I 查看所有屏幕及应用。

```toml
alt-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" next'
alt-shift-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" prev'
alt-g = 'exec-and-forget open ~/.config/aerospace/cheatsheet.html'
alt-i = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" overview'
```

**Restart AeroSpace once** to run the startup commands. The scripts support both Homebrew prefixes. For custom paths, set `AEROSPACE_CLI` and `KARABINER_CLI` to absolute paths in the launching process’s environment.

**重启一次 AeroSpace** 才会执行启动命令。脚本支持 Apple Silicon 和 Intel 的 Homebrew 默认路径。自定义安装时，在启动进程的环境中为 `AEROSPACE_CLI` 和 `KARABINER_CLI` 设置绝对路径。

## 3. Choose devices · 选择设备

In Karabiner-Elements → **Complex Modifications**, add the matching [rules](karabiner/workspace.json). Check for older mappings of the same buttons first. IDs below are decimal vendor/product pairs.

在 Karabiner-Elements 的 **Complex Modifications（复杂修改）** 中添加匹配的[规则](karabiner/workspace.json)。先检查同一按键有无旧映射。下表列出十进制厂商及产品 ID。

| Device · 设备 | VID / PID | Rule · 规则 |
| --- | --- | --- |
| MpandaMouse PRO | 13652 / 62891 | Shared mouse rule · 双鼠共用规则 |
| MCHOSE A7 V3 Pro Bluetooth · 蓝牙 | 14391 / 16422 | Same rule, enable once · 同一规则，只启用一次 |
| Varmilo · 阿米洛 | 1241 / 41169 | Optional keyboard rules · 可选键盘规则 |

**Mouse · 鼠标**

- Middle click opens Mission Control. Hold Back for Option. Forward cycles through occupied numeric workspaces on the display under the pointer, skipping `S`. With WorkspaceMenu closed, the same action uses the CLI.
- 中键打开调度中心。按住后退键相当于 ⌥。前进键循环切换鼠标所在屏幕上有窗口的数字工作区，跳过 `S`。关闭 WorkspaceMenu 后由命令行接替。
- `karabiner-sync.sh` subscribes to `mode-changed`. When AeroSpace is disabled or quits, Forward sends ⌃← and Back sends ⌃→. Middle click stays active.
- `karabiner-sync.sh` 订阅模式变化。停用或退出 AeroSpace 后，前进键发送 ⌃←，后退键发送 ⌃→，中键仍打开调度中心。

**Varmilo · 阿米洛**

One rule maps Caps Lock to Option. Another maps both Alt keys to Command, right Win to Option and Menu to Fn. For left Win (`left_command`), enable **A → Fn** or **B → Option**, never both. Leave both off to keep the original key.

第一条键盘规则把 Caps Lock 映射为 Option。第二条将左右 Alt 映射为 Command、右 Win 映射为 Option、菜单键映射为 Fn。左 Win（`left_command`）**只选一项**，A 映射为 Fn，B 映射为 Option。两项都关则保留原键。

## Undo · 恢复

Remove the added rules from the active Karabiner profile, undo only the TOML entries you added, and restart AeroSpace. Remove only helper files you copied yourself.

从 Karabiner 当前配置中移除新增规则，撤回本次添加的 TOML 条目并重启 AeroSpace。清理时仅删除本次新复制的辅助文件。
