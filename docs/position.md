# 菜单栏靠右显示 / Move WorkspaceMenu to the right

先按住 **⌘ Command**，把 WorkspaceMenu 拖到时钟旁边。若位置总是复原，可在 **macOS 27** 上尝试这个非官方方法。先启动一次 WorkspaceMenu，再在仓库根目录执行。需要 Python 3。

Hold **⌘ Command** and drag WorkspaceMenu next to the clock first. If the position keeps resetting, this unofficial workaround is available on **macOS 27 only**. Launch WorkspaceMenu once, then run from the repository root with Python 3 installed.

| 命令 / Command | 效果 / Effect |
| --- | --- |
| `./scripts/position.sh` | 只查看当前位置 / Inspect without writing |
| `./scripts/position.sh --right` | 备份原值，将位置设为 1 / Save the original position and request position 1 |
| `./scripts/position.sh --restore` | 只恢复这一项 / Restore only this item |

脚本只调整当前用户的 WorkspaceMenu 排序值，备份保存在 `~/Library/Application Support/WorkspaceMenu/position.json`。找不到唯一条目或检测到手动改动时会停止。系统可能缓存排序，实际位置还受菜单栏空间影响。若画面没变，先保存工作，再注销并重新登录。脚本不会重启任何进程。

The script changes only the current user's WorkspaceMenu position. It saves that one entry in `~/Library/Application Support/WorkspaceMenu/position.json`. It stops if the entry is missing, ambiguous, or conflicts with a manual move. macOS can cache the order, and available space affects placement. If needed, save your work and sign out and back in. The script never restarts a process.
