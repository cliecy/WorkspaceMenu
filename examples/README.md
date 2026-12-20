# Optional scripts & example configuration · 可选脚本与示例配置

The [example config](aerospace.toml) includes display assignments, app launch shortcuts and native Option–Tab cycling. It runs no startup scripts. Adapt display names and apps before merging. The [built-in template](../WorkspaceMenu/default-config.toml) is a smaller starting point.

[示例配置](aerospace.toml) 包含显示器分配、应用启动快捷键和原生 ⌥ Tab 工作区循环，不运行启动脚本。合并前请调整显示器名称和应用。也可从更精简的[内置模板](../WorkspaceMenu/default-config.toml)开始。

**Start gently.** A new install without an existing config starts in Manual. Upgrades and existing configs keep their settings. The starter `⌥Tab` returns to the previous desktop. The example uses next/previous instead. For an occupied-only cycle, use `list-workspaces --monitor all --empty no` with the bundled CLI. Its complement is `--empty yes`.

Enable **Settings → Shortcuts → Mouse side buttons → Switch workspaces** to cycle occupied numbered desktops on the pointer’s display. Fewer than two pass clicks through. Native fullscreen windows stay separate. With built-in tiling, open the panel or Workspaces to collect them on a visible desktop or expand **Show windows** to exit one (Workspaces can also visit one).

**温和起步。** 首次安装且没有配置时默认手动摆放，升级或已有配置时沿用原设置。初始 `⌥Tab` 返回上一个桌面工作区，示例配置则前后轮换。仅轮换在用桌面时，请用内置 CLI 的 `list-workspaces --monitor all --empty no`，反向筛选用 `--empty yes`。

在**设置 → 快捷键 → 鼠标侧键 → 切换工作区**开启侧键切换。只轮换指针所在屏幕上有桌面窗口的数字工作区，不足两个时透传。原生全屏窗口单独管理。内置平铺下可在面板或工作区页全部收回，也可展开**查看窗口**单独退出（工作区页还能单独前往）。

## Legacy Karabiner setup for standalone AeroSpace · 独立 AeroSpace 的旧版 Karabiner 配置

Use the following only to maintain legacy mappings. Disable built-in side buttons first to avoid conflicts.

仅在维护旧版映射时使用以下步骤。请先关闭内置侧键切换以免冲突。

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

The scripts use standalone AeroSpace on PATH. For a custom install, set AEROSPACE_CLI in the scripts.

脚本通过 PATH 查找独立 AeroSpace。自定义安装时，请在脚本中指定 AEROSPACE_CLI。

## 2. Merge into your configuration · 合并至现有配置

Use one config, normally `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. Copy the [default template](../Vendor/AeroSpace/docs/config-examples/default-config.toml) to one of those paths only if you have no config. The scripts above can stay in `~/.config/aerospace` either way.

通常只需使用 `~/.aerospace.toml` 或 `~/.config/aerospace/aerospace.toml` 中的一份。尚无配置时，将[默认模板](../Vendor/AeroSpace/docs/config-examples/default-config.toml)复制到其中一处。无论配置放在哪，上面的脚本均可保留在 `~/.config/aerospace`。

Only for legacy Karabiner mouse mappings, merge this entry into the top-level startup array.

仅使用旧版 Karabiner 鼠标规则时，将下列命令合并到顶层启动数组。

```toml
after-startup-command = [
    'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner-sync.sh"',
]
```

For legacy keyboard navigation, replace any colliding entries under [mode.main.binding]. Option–Tab cycles occupied numbered workspaces on the pointer’s display. Shift reverses direction. Option–I opens a text overview.

若需旧版键盘导航，请替换 [mode.main.binding] 中的冲突条目。⌥ Tab 循环切换鼠标所在屏幕上有窗口的数字工作区，加 ⇧ 反向切换。⌥ I 打开文字概览。

```toml
alt-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" next'
alt-shift-tab = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" prev'
alt-g = 'exec-and-forget open ~/.config/aerospace/cheatsheet.html'
alt-i = 'exec-and-forget /bin/bash "$HOME/.config/aerospace/karabiner/workspace.sh" overview'
```

Reload the config to apply key bindings. To run new startup commands, restart standalone **AeroSpace**. For a custom Karabiner installation, set `KARABINER_CLI` to the executable’s absolute path in the sync script.

重新载入配置即可应用快捷键。要执行新的启动命令，请重启独立版 **AeroSpace**。如果 Karabiner 安装在其他位置，请在同步脚本中将 `KARABINER_CLI` 指向其可执行文件的绝对路径。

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
