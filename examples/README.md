# Optional scripts & example configuration · 可选脚本与示例配置

> **Built-in mouse side buttons:** WorkspaceMenu now supports mouse side buttons natively out of the box (**Settings → Shortcuts → Mouse side buttons** — works with any 5-button mouse, no Karabiner-Elements or `karabiner-sync.sh` required). The legacy Karabiner files below are kept only as personal reference examples.
>
> **内置鼠标侧键：** WorkspaceMenu 现已原生内置鼠标侧键切工作区（**设置 → 快捷键 → 鼠标侧键**，任意带侧键鼠标开箱即用，无需安装 Karabiner-Elements 或运行 `karabiner-sync.sh`）。下方旧版 Karabiner 文件仅作个人参考留存。

[WorkspaceMenu](../README.md) ([Getting Started](../docs/getting-started.md)) tiles windows without these helpers. Use only the shortcuts you want. The [full example](aerospace.toml) includes placeholder displays, app launch commands, and a startup entry for a separate AeroSpace installation. Review scripts before running them.

[WorkspaceMenu](../README.zh-CN.md)（[新手引导](../docs/getting-started.zh-CN.md)）自带平铺功能，以下操作均为可选项。[完整示例](aerospace.toml) 包含显示器占位名称、应用启动命令和独立版 AeroSpace 的启动条目。请按需合并，先检查脚本再使用。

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

The cheatsheet's workspace-to-monitor note is generated from `[workspace-to-monitor-force-assignment]`. After changing your assignments, by hand or in **Settings → Displays**, run `python3 scripts/cheatsheet.py --config "$aero/aerospace.toml" --html "$aero/cheatsheet.html"` from this repository to refresh your copy. Run it without arguments (or `make cheatsheet`) to refresh this example; `make test` fails while the example is stale.

需要[中文快捷键手册](cheatsheet.html)时，执行 `cp -n examples/cheatsheet.html "$aero/"`，再合并下方的 ⌥ G 快捷键。完整示例中的 cmux、Ghostty、Chrome 等启动命令请按已安装的软件调整。

手册中「工作区与显示器」一段由 `[workspace-to-monitor-force-assignment]` 生成。手动或在**设置 → 显示器**中修改分配后，在本仓库中执行 `python3 scripts/cheatsheet.py --config "$aero/aerospace.toml" --html "$aero/cheatsheet.html"` 更新本机副本。不带参数执行（或 `make cheatsheet`）则更新本示例；示例过期时 `make test` 会失败。

### Choose the CLI · 选择命令行工具

**Built-in tiling** supplies `AEROSPACE_CLI` to configuration hooks by default and puts the bundled helper first on `PATH`. Custom `exec.env-vars` and `exec.inherit-env-vars = false` can override this. Scripts launched separately, including the Karabiner fallback, need their own CLI path.

**内置平铺**默认给配置中的脚本传入 `AEROSPACE_CLI`，并把自带命令行工具所在目录放在 `PATH` 最前面。自定义 `exec.env-vars` 或设置 `exec.inherit-env-vars = false` 会影响这些默认值。从外部启动的脚本（包括 Karabiner 的备用切换命令）需要单独指定工具路径。

For built-in tiling, add these lines before `aero=...` in your **local copy** of `workspace.sh`. Use the same lines in `karabiner-sync.sh` if you launch it outside WorkspaceMenu. Adjust the app path if needed. A Terminal export alone will not reach Karabiner.

使用内置平铺时，在**复制到本机的** `workspace.sh` 中找到 `aero=...`，将下面两行加在它之前。从外部启动 `karabiner-sync.sh` 时也需同样设置。应用装在其他目录时请调整路径。仅在终端设置环境变量不会传给 Karabiner。

```sh
unset WORKSPACEMENU_EXTERNAL
export AEROSPACE_CLI="$HOME/Applications/WorkspaceMenu.app/Contents/Helpers/aerospace"
```

**Separate AeroSpace app** uses the separate AeroSpace server. The scripts look for `aerospace` on `PATH`, including both Homebrew prefixes. If using the bundled helper with this mode, keep the `AEROSPACE_CLI` path above and replace `unset WORKSPACEMENU_EXTERNAL` with `export WORKSPACEMENU_EXTERNAL=1`. Keep the setting local to those scripts.

**独立 AeroSpace 应用**模式连接独立版 AeroSpace。脚本会在 `PATH` 中查找 `aerospace`，兼容两种 Homebrew 默认路径。若此模式也使用自带命令行工具，请保留上述 `AEROSPACE_CLI` 路径，将第一行改为 `export WORKSPACEMENU_EXTERNAL=1`，只在相关脚本中设置。

## 2. Merge into your configuration · 合并至现有配置

Use one config, normally `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. Copy the [default template](../Vendor/AeroSpace/docs/config-examples/default-config.toml) to one of those paths only if you have no config. The scripts above can stay in `~/.config/aerospace` either way.

通常只需使用 `~/.aerospace.toml` 或 `~/.config/aerospace/aerospace.toml` 中的一份。尚无配置时，将[默认模板](../Vendor/AeroSpace/docs/config-examples/default-config.toml)复制到其中一处。无论配置放在哪，上面的脚本均可保留在 `~/.config/aerospace`。

For **mouse buttons**, merge the sync command into the existing top-level `after-startup-command` array before the first TOML section. Built-in tiling starts with WorkspaceMenu itself. Omit the `open` command from the full example in that mode.

如需**鼠标侧键**，把同步命令加入第一个 TOML 分区前的顶层 `after-startup-command` 数组。内置平铺随 WorkspaceMenu 启动，无需完整示例中打开 WorkspaceMenu 的 `open` 命令。

```toml
after-startup-command = [
    'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner-sync.sh"',
]
```

**Separate AeroSpace app** · To open WorkspaceMenu automatically when the separate AeroSpace app starts, merge the following entry into the same array. Keep a single `after-startup-command` key.

**独立 AeroSpace 应用** · 如果希望独立版 AeroSpace 启动时自动打开 WorkspaceMenu，请将下列条目合并到同一数组中。只保留一个 `after-startup-command` 键。

```toml
after-startup-command = [
    'exec-and-forget /usr/bin/open "$HOME/Applications/WorkspaceMenu.app"',
]
```

The default `[mode.main.binding]` already defines these four keys. Replace only the bindings you want or choose unused keys. Option–Tab cycles through occupied numeric workspaces on the display under the pointer. Shift reverses direction. Option–I opens a text overview.

默认配置的 `[mode.main.binding]` 已占用下列四个快捷键，请按需替换原条目或换用空闲按键。⌥ Tab 循环切换鼠标所在显示器上有窗口的数字工作区，加 ⇧ 反向切换。⌥ I 打开文字概览。

```toml
alt-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" next'
alt-shift-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" prev'
alt-g = 'exec-and-forget open ~/.config/aerospace/cheatsheet.html'
alt-i = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" overview'
```

Reload the config to apply key bindings. To run new startup commands, restart **WorkspaceMenu** for built-in tiling or **AeroSpace** when using a separate AeroSpace app. For a custom Karabiner installation, set `KARABINER_CLI` to the executable’s absolute path in the sync script.

重新载入配置即可应用快捷键。要执行新的启动命令，内置平铺模式请重启 **WorkspaceMenu**，使用独立 AeroSpace 应用时请重启 **AeroSpace**。如果 Karabiner 安装在其他位置，请在同步脚本中将 `KARABINER_CLI` 指向其可执行文件的绝对路径。

## 3. Choose devices · 选择设备

In Karabiner-Elements → **Complex Modifications**, add the matching [rules](karabiner/workspace.json). Check for older mappings of the same buttons first. IDs below are decimal vendor/product pairs.

在 Karabiner-Elements 的 **Complex Modifications（复杂修改）** 中添加匹配的[规则](karabiner/workspace.json)。先检查同一按键有无旧映射。下表列出十进制厂商及产品 ID。

| Device · 设备 | VID / PID | Rule · 规则 |
| --- | --- | --- |
| MpandaMouse PRO | 13652 / 62891 | Shared mouse rule · 双鼠共用规则 |
| MCHOSE A7 V3 Pro Bluetooth · 蓝牙 | 14391 / 16422 | Same rule, enable once · 同一规则，只启用一次 |
| Varmilo · 阿米洛 | 1241 / 41169 | Optional keyboard rules · 可选键盘规则 |

**Mouse · 鼠标**

- Middle click opens Mission Control. Hold Back for Option. Forward cycles through occupied numeric workspaces on the display under the pointer, skipping `S`. If the menu is unavailable while the tiler is running, Forward uses the CLI fallback.
- 中键打开调度中心。按住后退键相当于 ⌥。前进键循环切换鼠标所在屏幕上有窗口的数字工作区，跳过 `S`。平铺引擎仍在运行、菜单栏暂不可用时，前进键通过命令行切换。
- `karabiner-sync.sh` subscribes to `mode-changed`. When the tiler pauses or quits, Forward sends ⌃← and Back sends ⌃→. Middle click stays active.
- `karabiner-sync.sh` 订阅模式变化。暂停或退出平铺引擎后，前进键发送 ⌃←，后退键发送 ⌃→，中键仍打开调度中心。

**Varmilo · 阿米洛**

One rule maps Caps Lock to Option. Another maps both Alt keys to Command, right Win to Option and Menu to Fn. For left Win (`left_command`), enable **A → Fn** or **B → Option**, never both. Leave both off to keep the original key.

第一条键盘规则把 Caps Lock 映射为 Option。第二条将左右 Alt 映射为 Command、右 Win 映射为 Option、菜单键映射为 Fn。左 Win（`left_command`）**只选一项**，A 映射为 Fn，B 映射为 Option。两项都关则保留原键。

## Undo · 恢复

Remove the added rules from the active Karabiner profile, undo only the TOML entries you added, and restart the app that manages windows. Remove only helper files you copied yourself.

从 Karabiner 当前配置中移除新增规则，撤回本次添加的 TOML 条目并重启负责平铺的应用。清理时仅删除本次新复制的辅助文件。
