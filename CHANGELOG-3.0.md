# WorkspaceMenu 3.0

Notes for 3.0 collect here while it is built on the `next` branch, so that 2.x releases do not conflict. They move to [CHANGELOG.md](CHANGELOG.md) with the 3.0.0 release.

## English

### Unreleased

- **WorkspaceMenu 3 needs macOS 15.4 or later and a Mac with Apple silicon.** On macOS 14 or on an Intel Mac, stay on 2.x.
- **Switching workspaces is rebuilt.** The windows of the new workspace come first, the one you type in gets the keyboard, and only then do the old ones go. An app that answers slowly no longer holds up the others, and when you press several shortcuts quickly, the last one wins.
- **Workspaces change under a soft blur, or slide.** Choose Slide, Soft or Instant under Settings → General → Switching workspaces. It is Soft until you choose. **To have it as before 3.0, without an animation, choose Instant.** Slide takes pictures of your windows, only in memory, so it needs Screen Recording and macOS shows its dot by the clock.
- **Scrolling, a new layout.** Windows line up in one long row and scroll sideways instead of getting narrower. A new window opens as a column of its own beside the one you are in, and the row moves only as far as needed to show it. On an upright display it opens below the window you are in if that is alone in its column, so you see two at a time. With Soft, the row glides to another column. Your shortcuts work along the row, dragging an edge changes that column only, and the panel says how many windows are out of view. Beside another display, a window that doesn't fit completely still shows the part that does, if that is more than half of it (with "Displays have separate Spaces" on, the macOS default), and the row stops where it leaves no empty strip. Widths, stacks and position are kept through a restart. Choose it in the panel or in Settings → Layouts, with Keep layout on.
- **Mouse buttons can do everything a shortcut can.** Give a button any key of your `aerospace.toml`, any action of WorkspaceMenu, also those without a key, such as the layouts and everything the Scrolling layout can do, or any other keys such as ⌘C. Use every button your mouse has, also with ⌃, ⌥ or ⇧ held. With Hold and move, a button does four more things: hold it and move the mouse left, down, up or right, for example to focus the window there. Keep moving and focus, move, next or previous workspace and size go on step by step. Your current buttons stay as they are.
- **Trackpad gestures.** Swipe or tap with three or four fingers, also with ⌃, ⌥ or ⇧ held, and give each gesture any action, any key of your `aerospace.toml` or any other keys. With Workspaces, three fingers left and right move the row in the Scrolling layout, which follows your fingers, and switch workspaces everywhere else. When you let go, the row stops where your arrow keys would leave it, and a short swipe goes one column on. Off until you choose it under Settings → Shortcuts → Trackpad.
- **Shortcut names follow your keyboard.** With `[key-mapping]` in the config (Dvorak, Colemak or your own names), the shortcut panel, Settings, mouse buttons and trackpad gestures show and use the right keys (#85).
- The starter config joins windows with ⌃⌥H/J/K/L; in the Scrolling layout, left and right stack a window onto the column beside it. Your own config isn't changed.
- **Direction keys go to the display you expect.** With several displays, the key goes to the nearest display the window faces, and the opposite key right after goes back. With several windows there, the one beside yours that you used last gets the focus. `swap` can go to the next display too, with `--boundaries all-monitors-outer-frame`, and both places keep their sizes. In a new installation the direction keys go over all displays from the start; an existing config stays as it is.
- **Move keys take floating windows to the next display.** With Keep layout off, ⌥⇧H/J/K/L moves a window between the slots on its display, and from the last one over the edge to the next display. The opposite key takes it back to its old place and size, unless you moved it meanwhile. A window you floated goes over at once. If you have your own config, the keys need `--boundaries all-monitors-outer-frame` for that.
- **After a restart, an update or a crash everything is as it was.** Windows are back in their workspaces in the same order, with the same splits and sizes, every display shows the workspace it showed, and the focused window has the focus. Nothing resizes when you first go to a workspace. Windows you closed stay closed, and a new window opens on the workspace you are on. After the Mac restarts, windows go to their places as their apps open them, for three minutes or until you go to another workspace.
- **A display that comes back gets its workspaces back.** Unplug a display and plug it in again, and it shows what it showed before. Workspaces you moved meanwhile stay where you put them.
- **Windows come back to their own place.** A window that returns from full screen, from the Dock or with its hidden app goes back to where it was, with its size, also after a restart.
- **Closing or minimizing a window keeps you where you are.** macOS then often brings another window of the same app, or another app, to the front. That no longer takes you to another workspace. An app that you choose yourself right after that, with ⌘Tab or in the Dock, is followed.
- **Windows come back even if WorkspaceMenu doesn't.** If it crashed and no longer starts, `open -n -a WorkspaceMenu --args --bring-windows-back` in Terminal brings back the windows it had hidden. Settings → Health offers the same when the tiling engine isn't running.
- Quitting leaves tiled windows where they are instead of centring them.
- After an unlock, a workspace you switched to while apps were still coming back stays. Windows no longer end up on the workspace in front when another window was closed before the lock, and floating windows no longer stay in a corner.
- Floating windows stay where you put them when the Dock appears or moves, when they lie across two displays, and when you move them while WorkspaceMenu is paused.
- Tiled windows no longer get narrower or lower than 100 points while there is room for it.
- An app that hung for a while puts its windows in their new place and size as soon as it answers again.
- A window you drag quickly to another display stays there and keeps the focus, also when its app is slow.
- Full screen (⌥F) can be undone for windows with a fixed size.
- **macOS 27.3: WorkspaceMenu says when it is allowed for chosen apps only.** Tiling needs every app's windows, so it doesn't start, and you see what to change.
- **Losing the permission no longer upsets your layout.** If macOS stops letting WorkspaceMenu move windows while it runs, tiling stops and goes on where it was once you allow it again. Meanwhile shortcuts say why they do nothing, and no key stays dead because a binding mode was on. Before, switching seemed to work while no window moved.
- **A restart is offered where only a restart helps:** when the app was replaced while it was running, and when macOS still says no some seconds after you allowed it.
- **Apps that macOS keeps from WorkspaceMenu keep their place in the layout.** Settings → Health names them.
- Hiding an app with ⌘H no longer shows another workspace on any display.
- After you close, minimize or quit the last window of a workspace, no hidden window gets what you type any more.
- `close` on a window with tabs closes one tab and stays with the next one. A second press no longer closes the window beside it.
- Right after you change tabs, the first `close` closes the tab in front.
- `close --quit-if-last-window` no longer quits an app that still has other tabs or hidden windows.
- After `close`, the window you used before gets the keyboard, also in apps that keep hidden windows.
- When `close` makes a slow app ask "Save?", the question keeps the keyboard. As long as the app asks, a second `close` closes nothing.
- `close` closes what you see in front: a popup or WorkspaceMenu's own settings, no longer the window behind them. If it can't be closed, nothing is.
- When you close the last window of a workspace and go straight on with ⌘Tab, the app you choose stays in front. If macOS itself brings the next app, you stay where you are.
- A tab that changes while a display or the workspace changes keeps its place in the layout.
- Of an app that always keeps a part of its hidden windows in view, the least possible shows once that has been seen.
- If you go to another app right after ⌘Q, you stay there.
- A window that a slow app opens right after a switch keeps the keyboard.
- `focus-monitor next` and `prev`, and `focus-monitor` with a display's name, go to the window in full screen when that display shows one, and no longer to a window hidden behind it.
- With Centered main or your own columns, two windows get their old sizes back after a third one opened and closed.
- If WorkspaceMenu crashes, the next start puts back what VoiceOver needs in the apps it was working on.
- A tile you nudge right after a switch goes back to its exact place.
- Windows hardly ever slide on their way into or out of view any more when an assistive program switches AXEnhancedUserInterface on in their app.
- After a window comes out of the Dock, shortcuts act on it.
- A tile you drag right before Mission Control opens goes back to its place afterwards.
- A window that you let go of while WorkspaceMenu is paused no longer stays in view on every workspace.
- When a tab closes or changes just before you pause or quit WorkspaceMenu, the tab behind it no longer stays off the edge of the screen.
- Switching tabs while a window is still moving no longer leaves an empty place in the layout, and a shortcut right after it acts on the window.
- A window in full screen or in the Dock no longer jumps into the layout when its app is slow to answer or the screen is locked.
- Long messages at the bottom of the screen are no longer cut off, and they stay for six seconds.
- Settings and messages name the permission as your macOS does: Accessibility, Device Control and Data Access (27.0 to 27.2) or System & App Protection Override (from 27.3).
- **The pointer stays where it is when you switch workspaces.** If your configuration moves the pointer to the focused window (`move-mouse` in `on-focus-changed`), it now does so between windows and to another display, not when a workspace changes on the same display. Settings → General explains it and can turn it off.
- **Turn off the macOS click that moves all windows aside.** By default macOS shows the desktop when you click the wallpaper, which happens easily on an empty workspace. Settings → General and the first setup now have the switch for it. WorkspaceMenu changes it only when you do.
- While you drag a window or a workspace in the panel, a dashed outline and a line of text say where it will go.
- Settings → Menu bar says on which display the menu bar has no room for all your workspaces, or may not have it, and what to change.
- On the Workspaces page, displays keep their places when the details open, the workspace you selected stays in view, and the arrow keys go to the workspace that is really beside it.

## 简体中文

### 未发布

- **WorkspaceMenu 3 需要 macOS 15.4 或更高版本，以及 Apple 芯片的 Mac。** 如果你用的是 macOS 14 或 Intel Mac，请继续用 2.x。
- **切换工作区的方式重写了。** 先显示新工作区的窗口，并把键盘交给你要用的那个，之后才收起旧窗口。反应慢的应用不再拖慢其他窗口；连续快速按快捷键时，以最后一次为准。
- **切换工作区时，窗口在柔和的模糊中更换，也可以滑动。** 在“设置 → 通用 → 切换工作区时”中选择滑动、柔和或无动画，没选时是柔和。**想和 3.0 以前一样没有动画，就选“无动画”。**滑动会给你的窗口拍画面，只留在内存里，所以需要“录屏”权限，macOS 会在时钟旁显示小圆点。
- **新布局：卷轴。** 窗口排成一长条，横向滚动，不会越挤越窄。新窗口在当前窗口旁边单独成一列，只滚动刚好够露出它的距离。竖屏上，当前窗口独占一列时，新窗口就开在它下面，一次能看到两个。选择柔和时，整排窗口会平滑地移到另一列。平时的快捷键沿着长条起作用，拖动边缘只改变那一列，面板会写出还有几个窗口没露出来。旁边有另一台显示器时，放不下的窗口只要能露出一半以上，就会显示放得下的部分（需要开启 macOS 默认的“显示器具有单独的空间”），整排窗口也会停在不留空白的位置。重启后，列宽、叠放和位置都会保留。保持布局打开时，在面板或“设置 → 布局”里选择。
- **快捷键能做的，鼠标按键都能做。** 可以给鼠标键指定 `aerospace.toml` 里的任意按键、WorkspaceMenu 的任意操作（没有快捷键的也行，例如各种布局和卷轴布局的全部功能），或 ⌘C 这样的其他按键。鼠标上的每个键都能用，也可以配合 ⌃、⌥ 或 ⇧。打开“按住并移动”，一个键就多出四个操作：按住它，把鼠标往左、下、上、右移，例如聚焦那边的窗口。继续移动，聚焦、移动、上一个或下一个工作区、调整大小会一步一步接着执行。你现在的按键设置保持不变。
- **触控板手势。** 用三指或四指轻扫、轻点，也可以同时按住 ⌃、⌥ 或 ⇧；每个手势都能指定任意操作、`aerospace.toml` 里的任意按键，或其他任意按键。选“工作区”后，三指左右轻扫在卷轴布局里会移动整排窗口，窗口跟着手指走，松手后停在方向键能停的位置，轻轻一扫就前进一列；在其他布局里则切换工作区。默认关闭，在“设置 → 快捷键 → 触控板”里打开。
- **快捷键的名字与你的键盘一致。** 配置里有 `[key-mapping]`（Dvorak、Colemak 或自定义名称）时，快捷键面板、设置、鼠标按键和触控板手势都显示并使用正确的按键（#85）。
- 初始配置用 ⌃⌥H/J/K/L 合并窗口；在卷轴布局里，左右两个会把窗口叠到旁边那一列。你自己的配置不会改动。
- **方向键会去你预想的那块显示器。** 有多块显示器时，方向键去窗口正对着的最近一块，紧接着按反方向的键就会回去。那边有多个窗口时，焦点落在旁边、你最近用过的那一个上。`swap` 加上 `--boundaries all-monitors-outer-frame` 也能与相邻显示器上的窗口交换，两边的大小都不变。新安装时方向键一开始就能跨显示器；已有的配置不会改动。
- **移动键也能把浮动窗口带到相邻的显示器。** 保持布局关闭时，⌥⇧H/J/K/L 先让窗口在本屏的槽位之间移动，到最后一个槽位后再按，就越过边缘去相邻的显示器。按反方向的键，窗口会回到原来的位置和大小，除非你中途移动过它。你自己浮动的窗口会直接过去。如果你用自己的配置，这些键需要加上 `--boundaries all-monitors-outer-frame`。
- **重启、更新或崩溃之后，一切照旧。** 窗口回到原来的工作区，顺序、分割和大小都不变；每块显示器还是显示原来的工作区；焦点也在原来的窗口上。第一次切到某个工作区时，窗口不会再变大小。关掉的窗口不会再回来，新窗口总是开在你所在的工作区。电脑重启后，各个应用的窗口一打开就回到原来的位置，直到三分钟后，或你切换到别的工作区为止。
- **接回来的显示器会拿回自己的工作区。** 拔掉显示器再接上，它显示的还是原来的内容。这期间你移动过的工作区留在你放的地方。
- **窗口会回到自己原来的位置。** 窗口从全屏、程序坞回来，或随隐藏的应用一起重新显示时，会回到原处，大小也不变，重启之后也一样。
- **关闭或最小化窗口后，你会留在原来的工作区。** 这时 macOS 常会把同一应用的另一个窗口或别的应用带到前面，现在不会再因此跳到别的工作区。如果你紧接着自己用 ⌘Tab 或程序坞选了应用，仍会切过去。
- **WorkspaceMenu 打不开时，窗口也能找回。** 如果它崩溃后无法启动，在“终端”里运行 `open -n -a WorkspaceMenu --args --bring-windows-back`，就能找回它藏起来的窗口。平铺引擎没有运行时，“设置 → 状态检查”里也有同样的按钮。
- 退出时，平铺的窗口留在原处，不再移到屏幕中间。
- 解锁后，如果你在应用陆续恢复时切换了工作区，会停在你切到的那个。锁屏前关过窗口时，其他窗口不会再跑到当前工作区；浮动窗口也不会再留在屏幕角落。
- Dock 出现或移动时，浮动窗口留在你放的地方；横跨两块显示器的窗口，以及在 WorkspaceMenu 暂停期间移动过的窗口也一样。
- 只要空间够，平铺窗口的宽和高不会再小于 100 点。
- 应用卡住一段时间后恢复时，窗口会立刻回到新的位置和大小。
- 把窗口快速拖到另一块显示器后，它会留在那里并保持焦点，应用反应慢时也一样。
- 大小固定的窗口铺满后，也能还原了。
- **macOS 27.3：只允许了部分应用时会说清楚。** 平铺需要控制所有应用的窗口，所以不会启动，WorkspaceMenu 会告诉你要改什么。
- **权限被收回时不再打乱布局。** 运行中如果 macOS 不再允许 WorkspaceMenu 移动窗口，平铺会停下，重新授权后从原来的样子继续。这期间按快捷键会说明原因，也不会因为停在某个按键模式里而让按键失灵。以前看起来还能切换，窗口其实没有动。
- **只有重新启动才有用时，会直接给出按钮：** 应用在运行时被替换，或者授权几秒后 macOS 仍然不放行。
- **macOS 不让控制的应用会保留在布局里的位置。** “设置 → 状态检查”会列出它们。
- 用 ⌘H 隐藏应用后，任何显示器都不会再切到别的工作区。
- 关闭、最小化或退出工作区里的最后一个窗口后，输入的内容不会再进入看不见的窗口。
- 对有标签页的窗口使用 `close` 时，只关闭一个标签页，焦点留在下一个标签页上；再按一次不会再关掉旁边的窗口。
- 切换标签页后，第一次按 `close` 就会关掉当前标签页。
- `close --quit-if-last-window` 不再退出还有其他标签页或隐藏窗口的应用。
- 用 `close` 关闭窗口后，键盘会回到之前用的窗口，有隐藏窗口的应用也一样。
- 用 `close` 关闭窗口时，如果反应慢的应用询问是否保存，键盘焦点会留在这个提示上；在你回答之前，再按一次 `close` 不会关闭任何窗口。
- `close` 关闭的是你眼前最前面的窗口：弹出窗口或 WorkspaceMenu 自己的设置窗口，不再是它们后面的窗口。如果它关不掉，就什么也不关。
- 关闭工作区里的最后一个窗口后立刻用 ⌘Tab 切换，你选的应用会留在最前面；如果是 macOS 自己换上了下一个应用，你会留在原来的工作区。
- 在显示器变化或切换工作区的同时换了标签页，新的标签页会留在布局里原来的位置。
- 有些应用总会让隐藏的窗口露出一部分；发现这一点后，露出的部分会尽量少。
- 按下 ⌘Q 后立刻切到别的应用，焦点会留在那里。
- 切换后，反应较慢的应用新开的窗口不会再丢掉键盘焦点。
- 显示器上正显示全屏窗口时，`focus-monitor next`、`prev` 或带显示器名称的 `focus-monitor` 会切到这个全屏窗口，不再切到它后面看不见的窗口。
- 使用“居中主窗口”或自定义分栏时，第三个窗口打开又关闭后，原来的两个窗口会恢复原来的大小。
- 如果 WorkspaceMenu 崩溃，下次启动时会恢复旁白（VoiceOver）在相关应用中需要的设置。
- 切换工作区后马上轻轻挪动一个平铺窗口，松手后它会准确回到原位。
- 辅助类程序在应用中打开 AXEnhancedUserInterface 时，窗口在显示或收起的途中几乎不会再滑动。
- 窗口从程序坞回来后，快捷键会作用在它上面。
- 在打开调度中心前刚拖动过的平铺窗口，之后会回到自己的位置。
- 暂停期间松开正在拖动的窗口后，它不会再出现在每个工作区里。
- 暂停或退出 WorkspaceMenu 之前刚好有标签页关闭或切换时，后面的那个标签页不会再留在屏幕边缘外。
- 窗口还在移动时切换标签页，布局里不会再留下空位；切换后马上按快捷键，也会作用在这个窗口上。
- 应用响应慢或屏幕锁定时，全屏的窗口或收进程序坞的窗口不会再被排进布局。
- 屏幕底部较长的提示不再被截断，并会停留六秒。
- 设置和提示按你的 macOS 版本称呼这项权限：辅助功能、设备控制和数据访问（27.0 到 27.2）或系统与App保护覆盖（27.3 起）。
- **切换工作区时，鼠标留在原处。** 如果你的配置会让鼠标跟到获得焦点的窗口上（`on-focus-changed` 里的 `move-mouse`），现在只在窗口之间移动焦点或换到另一台显示器时才跟过去，在同一台显示器上切换工作区时不会。“设置 → 通用”里有说明，也可以改回来。
- **可以关掉“点一下墙纸，窗口全部移开”。** macOS 默认在点按墙纸时显示桌面，在空的工作区里很容易误点。“设置 → 通用”和新手引导里现在有这个开关，只有你动它时才会改变。
- 在面板里拖动窗口或工作区时，虚线框和一行文字会说明松手后它会去哪里。
- “设置 → 菜单栏”会说明哪台显示器的菜单栏放不下或可能放不下所有工作区，以及可以怎么改。
- 在“工作区”页面打开详情时，显示器的位置不再变化，选中的工作区保持可见，方向键会移到真正相邻的工作区。
