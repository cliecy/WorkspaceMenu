# WorkspaceMenu 3.0

Notes for 3.0 collect here while it is built on the `next` branch, so that 2.x releases do not conflict. They move to [CHANGELOG.md](CHANGELOG.md) with the 3.0.0 release.

## English

### Unreleased

- **WorkspaceMenu 3 needs macOS 15.4 or later and a Mac with Apple silicon.** On macOS 14 or on an Intel Mac, stay on 2.x.
- **Switching workspaces is rebuilt.** The windows of the new workspace come first, the one you type in gets the keyboard, and only then do the old ones go. An app that answers slowly no longer holds up the others, and when you press several shortcuts quickly, the last one wins.
- **Workspaces slide when you switch**, or change under a soft blur. Choose Slide, Soft or Off under Settings → General → Switching workspaces. Sliding needs Screen Recording; without it the switch is soft.
- **After a restart, an update or a crash everything is as it was.** Windows are back in their workspaces in the same order, with the same splits and sizes, every display shows the workspace it showed, and the focused window has the focus. Nothing resizes when you first go to a workspace. Windows you closed stay closed, and a new window opens on the workspace you are on. After the Mac restarts, windows go to their places as their apps open them, for three minutes or until you go to another workspace.
- **A display that comes back gets its workspaces back.** Unplug a display and plug it in again, and it shows what it showed before. Workspaces you moved meanwhile stay where you put them.
- **Windows come back even if WorkspaceMenu doesn't.** If it crashed and no longer starts, `open -n -a WorkspaceMenu --args --bring-windows-back` in Terminal brings back the windows it had hidden. Settings → Health offers the same when the tiling engine isn't running.
- Quitting leaves tiled windows where they are instead of centring them.
- After an unlock, a workspace you switched to while apps were still coming back stays. Windows no longer end up on the workspace in front when another window was closed before the lock, and floating windows no longer stay in a corner.
- Floating windows stay where you put them when the Dock appears or moves, when they lie across two displays, and when you move them while WorkspaceMenu is paused.
- Tiled windows no longer get narrower or lower than 100 points while there is room for it.

## 简体中文

### 未发布

- **WorkspaceMenu 3 需要 macOS 15.4 或更高版本，以及 Apple 芯片的 Mac。** 如果你用的是 macOS 14 或 Intel Mac，请继续用 2.x。
- **切换工作区的方式重写了。** 先显示新工作区的窗口，并把键盘交给你要用的那个，之后才收起旧窗口。反应慢的应用不再拖慢其他窗口；连续快速按快捷键时，以最后一次为准。
- **切换工作区时，窗口会滑动**，或在柔和的模糊中更换。在“设置 → 通用 → 切换工作区时”中选择滑动、柔和或关闭。滑动需要“录屏”权限，没有时改为柔和。
- **重启、更新或崩溃之后，一切照旧。** 窗口回到原来的工作区，顺序、分割和大小都不变；每块显示器还是显示原来的工作区；焦点也在原来的窗口上。第一次切到某个工作区时，窗口不会再变大小。关掉的窗口不会再回来，新窗口总是开在你所在的工作区。电脑重启后，各个应用的窗口一打开就回到原来的位置，直到三分钟后，或你切换到别的工作区为止。
- **接回来的显示器会拿回自己的工作区。** 拔掉显示器再接上，它显示的还是原来的内容。这期间你移动过的工作区留在你放的地方。
- **WorkspaceMenu 打不开时，窗口也能找回。** 如果它崩溃后无法启动，在“终端”里运行 `open -n -a WorkspaceMenu --args --bring-windows-back`，就能找回它藏起来的窗口。平铺引擎没有运行时，“设置 → 状态检查”里也有同样的按钮。
- 退出时，平铺的窗口留在原处，不再移到屏幕中间。
- 解锁后，如果你在应用陆续恢复时切换了工作区，会停在你切到的那个。锁屏前关过窗口时，其他窗口不会再跑到当前工作区；浮动窗口也不会再留在屏幕角落。
- Dock 出现或移动时，浮动窗口留在你放的地方；横跨两块显示器的窗口，以及在 WorkspaceMenu 暂停期间移动过的窗口也一样。
- 只要空间够，平铺窗口的宽和高不会再小于 100 点。
