# WorkspaceMenu changelog · 更新日志

[English](#english) · [简体中文](#简体中文) · [Releases](https://github.com/cliecy/WorkspaceMenu/releases)

## English

### Unreleased

- **`close` no longer closes a window other than the one in front of you.** In 3.0.0, with an app that answers slowly, it could close the window below a file dialog, or the window you had just left. It now closes the window that was in front when you pressed the key. If WorkspaceMenu can't tell which one that was, nothing closes; press it again.
- **`close` works right after a click in the Dock, and more often when you press it twice.** It took the press for an older one and did nothing. While the first window is still closing, a second press still closes nothing, because you can't see yet which window comes next.
- `close` works in an app that also has a window on top of all others in a workspace you don't see. If you leave such a window with ⌘Tab and press `close` at once, it no longer closes that window.
- **⌘W, then Tab with ⌘ still held, keeps the app you choose.** In 3.0.0 the empty workspace took the keyboard back. The same goes for ⌘Q and ⌘H, unless an app takes very long to quit.
- An app you open just before you switch workspaces keeps the keyboard once its window is there, and after you send a window to a display with an app in full screen, the keyboard has a window again.

### v3.0.0

3.0 rebuilds how windows are switched, moved and brought back, and adds a scrolling layout and trackpad gestures. It needs **macOS 15.4 or later and a Mac with Apple silicon**; on macOS 14 or an Intel Mac, stay on 2.x, which keeps getting fixes.

#### New

- **Switching workspaces with Slide, Soft or Instant.** The new windows come first, the one you type in gets the keyboard, and only then do the old ones go, so a slow app no longer holds up the others. Press several shortcuts quickly and the last one wins. Choose the style under Settings → General → Switching workspaces; Slide takes pictures of your windows, only in memory, so it needs Screen Recording and macOS shows its dot by the clock. If you allowed Screen Recording, Soft uses pictures too, but only in Scrolling: of the row you see, and of what else that display shows while your fingers move it.
- **Scrolling, a new layout.** Windows line up in one long row and scroll sideways instead of getting narrower. Your shortcuts work along the row, and the panel says how many windows are out of view. Choose it in the panel or in Settings → Layouts, with Keep layout on.
- **Mouse buttons can do everything a shortcut can.** Give any button of your mouse, also with ⌃, ⌥ or ⇧ held, any action, any key of your `aerospace.toml` or any other keys such as ⌘C. With Hold and move, a button does four more things: hold it and move the mouse left, down, up or right.
- **Trackpad gestures.** Swipe or tap with three or four fingers and give each gesture any action. In the Scrolling layout the row follows your fingers. If Screen Recording is allowed, it does so as pictures, and its windows move once, after you let go. Without the permission, or with Instant, the windows move themselves. Off until you choose it under Settings → Shortcuts → Trackpad.
- **Direction keys that go over displays.** The key goes to the nearest display the window faces, and the opposite key right after goes back. `swap` can go to the next display too, and with Keep layout off, the move keys take floating windows there. A new installation has this from the start; in your own `aerospace.toml`, add `--boundaries all-monitors-outer-frame` to the keys.
- **Everything is back after a restart, an update or a crash.** Windows are in their workspaces in the same order and sizes, every display shows what it showed, and the focused window has the focus. A display you plug in again gets its workspaces back, and a window that returns from full screen or the Dock its old place. If WorkspaceMenu no longer starts, `open -n -a WorkspaceMenu --args --bring-windows-back` in Terminal brings back the windows it had hidden.

#### Upgrading from 2.x

These are different without you choosing them:

- **Workspaces change under a soft blur.** To have it as before, choose **Instant** under Settings → General → Switching workspaces.
- **The pointer stays where it is when you switch workspaces.** This matters only if your configuration has `move-mouse` in `on-focus-changed`: it still moves the pointer between windows and to another display. Settings → General can turn this off.
- **Closing, minimizing or hiding a window keeps you where you are.** macOS then often brings another app to the front, and that no longer takes you to its workspace. An app you choose yourself, with ⌘Tab or in the Dock, is followed as before.
- **Your `aerospace.toml` isn't changed.** The keys of the new starter configuration, such as ⌃⌥H/J/K/L to join windows, are only in new installations. Your mouse buttons do what they did.
- **Going back to 2.1.3** is safe: quit 3.0, then install the 2.1.3 ZIP. It reads your settings and puts the windows back into their workspaces, though not in their order and sizes. A workspace with Scrolling has the layout from before it, mouse buttons with one of the new actions click normally, and gestures and the switching style are ignored. If you gave a key in your `aerospace.toml` a command that is new in 3.0, take it out first.

#### Fixed

*Closing and tabs*

- `close` closes the window that is in front when you press the key, no longer the one behind it, and on a window with tabs one tab. "Known in 3.0.0" says what is left. If that can't be closed, or WorkspaceMenu can't tell which window has the keyboard, nothing is.
- `close --quit-if-last-window` no longer quits an app that has other tabs or hidden windows.
- When an app asks "Save?", the question keeps the keyboard, and a second `close` closes nothing meanwhile.
- A tab that changes during a switch, a move or a change of displays keeps its place, and leaves no empty tile.
- Two windows get their old sizes back after a third one opened and closed.

*Keyboard and focus*

- Shortcuts, mouse buttons, gestures and commands from a script run in the order in which they come, also with a slow app in front.
- After you close, minimize or quit the last window of a workspace, no hidden window gets what you type.
- After `close`, the window you used before gets the keyboard, also in apps that keep hidden windows.
- With `focus-follows-mouse`, a small movement of the pointer no longer ends a full screen, and a floating window behind another one no longer comes to the front.

*Full screen, the Dock and hidden apps*

- Hiding an app with ⌘H no longer shows another workspace on any display.
- A window in full screen or in the Dock no longer jumps into the layout when its app is slow or the screen is locked.
- After a window comes out of the Dock, shortcuts act on it.
- From a window in full screen, `workspace-back-and-forth` goes to the last desktop you used.
- Full screen (⌥F) can be undone for windows with a fixed size.

*Displays*

- `focus-monitor` goes to the window in full screen there, not to one hidden behind it, and otherwise to the one you used last.
- A window you drag quickly to another display stays there and keeps the focus.
- A tile that you move a little and let go no longer jumps to another display when you click elsewhere right after.
- Floating windows stay where you put them when the Dock moves or when they lie across two displays.

*Slow apps*

- The edge of a window stays where you let it go, also when the app is slow.
- An app that hung for a while puts its windows in their place as soon as it answers again.
- A window that a slow app opens right after a switch keeps the keyboard, and a new window or dialog stays on the workspace where it came up when you go on to another one.
- After a crash or an update, slow apps no longer hold up the others, and an app that always opens on another workspace no longer brings that workspace to the front.
- Windows hardly ever slide into or out of view any more while an assistive program is on, and after a crash the next start puts back what VoiceOver needs.
- Tiled windows no longer get narrower or lower than 100 points while there is room for it.

*Pause, lock and permission*

- After Pause, Quit or an unlock, no window stays in a corner or on the wrong workspace, and quitting leaves tiled windows where they are.
- If macOS stops letting WorkspaceMenu move windows, tiling pauses, shortcuts say why, and it goes on where it was once you allow it again. On macOS 27.3 it says when it is allowed for chosen apps only.
- A restart is offered only where a restart helps, and Settings → Health names the apps that macOS keeps from WorkspaceMenu.

*Settings and messages*

- With `[key-mapping]` (Dvorak, Colemak or your own names), every shortcut is shown and recorded with the right keys (#85).
- Settings → General and the first setup have the switch for the macOS click on the wallpaper that moves all windows aside (#90).
- Settings → Menu bar says on which display the menu bar has no room for all your workspaces (#25).
- While you drag in the panel, a dashed outline and a line of text say where it will go (#40). On the Workspaces page, displays keep their places when the details open (#43).
- Long messages are no longer cut off and stay for six seconds, and they name the permission as your macOS does.

#### Known in 3.0.0

Two faults are known. 3.0.1 will repair them.

- Press ⌘W on the last window of a workspace and then Tab with ⌘ still held, and the app you chose is taken back: the empty workspace stays, and nothing has the keyboard. Choose the app once more. The same can happen if you let go of ⌘ but press ⌘Tab at once.
- If you leave a window that stays on top of all others (a note, a player) with ⌘Tab and press the `close` shortcut within a moment, the window on top can close instead of the one you went to. With slow apps, a `close` pressed right after going to another window can reach the wrong one too. Wait until the new window is in front.

### v2.1.3

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.1.3.

Both fixes come from AeroSpace v0.23.0-Beta.

- **Typeless no longer shows up as a window of its own.** Its invisible status window was listed on a workspace, made an empty workspace look used and could take the focus when you closed the last window there.
- **Empty workspaces that you pinned to a display no longer pile up in the panel.** This concerns workspaces under `[workspace-to-monitor-force-assignment]` that are not in `persistent-workspaces`. They come back when you use them, and switching to the next or previous workspace skips them until then. To always see one, add it to `persistent-workspaces`.

### v2.1.2

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.1.2.

- **Two rare crashes are fixed.** WorkspaceMenu could quit by itself when you moved on to another workspace while a slow app had not yet said where its floating window was, or when you disconnected a display at that moment. Windows of hidden workspaces then stayed in the corner of the screen until you opened WorkspaceMenu again.

### v2.1.1

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.1.1.

2.1.1 runs on the same Macs as 2.1.0: macOS 14 or later, on Apple silicon or Intel.

- **Switching workspaces shows the empty desktop far less often.** The old windows now stay until the new ones are there, for at most 0.3 seconds. Before, they left at once, and you could see the desktop for a moment. Now only an app slower than that can still leave a short gap. In our test on one Mac, the desktop showed in 15 of 81 switches before and in 3 of 82 with this change, and the new app came to the front in about 0.05 seconds or less instead of 0.08 (median).
- **Less work on every switch.** If your config pins workspaces to displays (`[workspace-to-monitor-force-assignment]`), each switch and command is faster, and the most recently used workspace of a display is now really the one you used last. The menu bar also reads its lists without making every window lay out again.
- **Updates always fit your Mac.** The update check only offers versions that run on your Mac's chip and macOS. If a new major version needs more, one line in **Settings → General** says so, and you keep getting updates for the version you have.

### v2.1.0

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.1.0.

- **A mouse button can go back to the workspace you were just on.** Choose **Last used workspace** for the Back, Forward or Middle button under **Settings → Shortcuts → Mouse buttons**. From workspace 2 to 5, the button returns to 2, and the next click to 5. It works across displays, like `⌥Tab` in the starter shortcuts. Your buttons stay as they are until you choose it. The other two choices are now called **Previous workspace (by number)** and **Next workspace (by number)**, and `workspace-back-and-forth` has the new name in the shortcut lists too.
- **Clicking the menu bar opens the panel on the workspace you are using.** A click anywhere on the strip now selects the workspace shown on the display whose menu bar you clicked, instead of the one under the pointer. Other workspaces are one click away in the panel. To go back, choose **The workspace you click** under **Settings → Menu bar → Clicking the menu bar selects**. A click still never switches workspaces.

### v2.0.4

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.0.4.

- **The shortcuts panel stays out of the way of other apps' shortcuts.** If another app uses a shortcut with `⌥`, such as `⌥V` for dictation, the panel you see while holding `⌥` no longer appears because of it or stays on the screen after you let go. Holding `⌥` alone works as before. WorkspaceMenu only notices that a key was pressed, never which one, and needs no new permission.

### v2.0.3

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.0.3.

- **A drag helper for Screen Recording too.** When window pictures need Screen Recording, System Settings opens on that list with the same small helper as for Accessibility: turn WorkspaceMenu on, or, if it isn't listed, click + below the list and drag the helper's icon into the window that opens. Both helpers say what to do when the switch was already on but doesn't work, which happens after moving from another copy: remove the old entry with − and add WorkspaceMenu again. The Screen Recording helper also offers to restart WorkspaceMenu, in case pictures only show after a restart; windows go back to their workspaces. A helper closes by itself when the permission is on, when System Settings quits, or when you turn pictures off. The Accessibility helper's longer steps no longer touch the edges of its window.

### v2.0.2

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.0.2.

- **The main window speaks of Keep layout only.** With Keep layout on, the workspaces in the main window no longer say Auto-tile: each shows the layout it keeps after a small lock, as in the panel, or "Free placement". A workspace pinned to a display shows a pin instead of the lock it used to share with Keep layout. The box of workspaces that aren't open no longer mentions settings of their own, and a display that isn't connected says in one line that its workspaces go back to it when it is connected. A move-slot key in a workspace that keeps its layout and the diagnostic report no longer name the former behaviours.

### v2.0.1

Coming from 1.3.8? 2.0 changes how windows are kept in order: read [what's new in 2.0.0 and what upgrading changes](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0). All of it applies to 2.0.1.

- **WorkspaceMenu no longer quits when it reads your config.** In 2.0.0 it could crash when Settings opened, or whenever it read the config, if a comment in the config names its shortcut's key, such as `# ⌥ + I: open notes`.

### v2.0.0

2.0 changes how windows are kept in order. Each workspace has one switch to keep its layout or not, and five layouts that follow the screen's direction. The panel is wider and shows each workspace's windows as cards, and holding ⌥ shows your shortcuts. Nothing needs setting up after the update: each workspace keeps how it looked, and the few differences are under "Upgrading from 1.3.8".

- **Breaking: one Keep layout switch replaces the three window behaviours.** Manual, Arrange by layout and Auto-tile are gone. Every workspace snaps windows you drag (hold ⌥ to pick any slot) and has one **Keep layout** switch. On, the workspace tiles and keeps its layout's shape: new windows take their slot, the others fill the gap when one closes, resizing keeps your proportions, dragging a window onto another swaps them, and apps that move their own window are pulled back. Off, windows stay where you put them and picking a layout arranges them once, with up to 20 steps of Undo. See [Layouts and Keep layout](https://github.com/cliecy/WorkspaceMenu/blob/v2.0.0/docs/window-modes.md).
- **Each workspace has its own state, and you can change all at once.** Changing one workspace changes only that one; there is no default to follow. **Keep layout in all**, **Keep none** and **Use this layout** change every workspace, also the ones you haven't used yet, and last after a restart. **Restore previous** puts every workspace back as it was before the last change to all, also the ones you changed since. The default Keep layout switch, the Default layout setting and the list of workspaces with their own setting are gone.
- **Five layouts, the same everywhere.** The panel, the inspector and **Settings → Layouts** offer **Free tiling** (stock AeroSpace tiling, with Keep layout on), **Main window**, **Even split**, **Grid** and **Centered main**; **More** opens in place with Maximize all, Cascade and your custom layouts. The others work with Keep layout on or off, except that Cascade and custom layouts that can't be cut into tiles only arrange once; **Settings → Layouts** says which ones can be kept. They replace the Auto-tile shapes (Side by side, Stacked, Focus).
- **The direction follows the screen.** Layouts run side by side on a landscape display and stacked on a portrait one, and turn when the workspace shows on a display of the other shape. The line under the layouts says which way the workspace runs, and its button changes it: **Change to stacked** (or side by side) fixes the other direction, **Follow the screen again** goes back; `⌥\` does the same. **Use this layout**, **Restore previous** and Undo carry the direction too (workspaces you haven't used yet start a fixed Grid or Centered main following the screen).
- **A wider panel that fills its space.** The panel is 460 points wide, and up to 720 with several displays side by side. Displays keep their places, every row is shared evenly, and the height follows the content. The selected workspace's title says where it is ("Workspace 1 · Built-in display · current"), and a small lock in the overview marks workspaces that keep their layout. The list of preferred displays under the map is gone; the selected workspace says which display it goes back to. The menu bar strip is unchanged.
- **Windows are cards.** The selected workspace shows its windows as cards with the app's icon and the window's title. Drag a card onto a workspace to move the window; right-click it to float it or return it to the layout, or to always open the app on that workspace. VoiceOver offers the same actions.
- **Floating windows say so.** In a workspace that keeps its layout, a window you floated is marked **Floating**, and a line under the layouts names it with **Return** (or **Return all** for several). Floating or returning a window with `⌥T` or the panel shows the app's icon and the key that undoes it; **Settings → General → Show a heads-up for shortcut actions** turns this off outside the panel.
- **A maximized window says that it covers others.** When you come back to a workspace after more than a minute, or the screen wakes or unlocks, and a window you maximized with `⌥F` covers other tiled windows, a message says so once ("YouTube Music is maximized and covers 2 windows", `⌥F Restore`), and the panel says it with **Restore** for as long as it lasts. Pressing `⌥F` says so too, with the key that puts it back. Nothing is restored by itself; the same heads-up setting turns these messages off outside the panel.
- **Optional window pictures.** The cards can show what is in each window. This stays off until you choose **Show window pictures…** in the panel or turn it on in **Settings → Menu bar**. Each time the panel opens, it takes one picture of each window in the workspace you look at; pictures stay in memory and are dropped when the panel closes.
- **Hold ⌥ to see your shortcuts.** Hold `⌥` for half a second in any app to see your config's shortcuts and WorkspaceMenu's, grouped by purpose, and your mouse buttons; add `⇧`, `⌃` or `⌘` for those combinations. Let go or press a key and it is gone. It is on by default, also after upgrading. **Settings → Shortcuts** turns it off or changes the modifier and the wait, and a mouse button can do the same with **Show shortcuts while held**.
- **Plain names for shortcuts and commands.** Each shortcut has one name everywhere: `⌥T` is **Float / Return to layout** and `⌃⌥M` is **Keep layout on or off**. Your own `exec-and-forget` commands take their name from their line's comment, such as `# yazi`, or say what they open, such as "Open Ghostty: nvim".
- **Every window returns to its workspace after a restart.** After an update, a crash, a login or a relaunch, windows of apps that answer slowly (often Electron and Chrome apps), or all windows if the screen was locked, could end up on one workspace, and that place was remembered. WorkspaceMenu now waits for the unlock, puts late windows back as soon as they appear (for up to a minute), leaves windows you moved meanwhile where you put them, and never records what it sees while the screen is locked. Windows that floated in a workspace that keeps its layout float again.
- **Stage Manager follows Keep layout.** WorkspaceMenu turns Stage Manager off while any visible workspace keeps its layout and restores your setting when none does (before, while any workspace wasn't Manual). **Settings → General** explains this and lets you turn it off.
- **Health report.** The diagnostic report adds a **Keep layout** line with counts only.

#### Upgrading from 1.3.8

- **What the first launch changes.** Each workspace keeps how it looked: Auto-tile workspaces, and an Auto-tile default, become Keep layout on with Free tiling, the same tiling as before. Arrange by layout workspaces become Keep layout off with their layout, and **their new windows are no longer snapped automatically**: the **Auto-snap new windows** option is gone, so turn Keep layout on where you want that. Manual workspaces become Keep layout off and **now snap when you drag a window** to a screen edge; turn off **Snap windows while dragging** in **Settings → Window behaviour** if you don't want that. Workspaces that followed the default get the default's state as their own.
- **What it doesn't change.** Your layouts and their directions stay as they were: a Main and stack workspace on a portrait display stays side by side and counts as a fixed direction until you flip it. Your custom layouts, app rules, display pins and `aerospace.toml` are untouched.
- **New installs tile.** Without an `aerospace.toml`, a new install keeps layouts with Main window following the screen (Main and stack on landscape displays, Main on top on portrait ones), so windows tile as soon as Accessibility is granted; the first setup step, **Keep layout in all workspaces**, lets you turn this off. With an `aerospace.toml`, a new install keeps layouts with Free tiling, so your config's tree settings apply. If Stage Manager is on, it is turned off as soon as tiling starts.
- **Screen Recording only for pictures.** WorkspaceMenu asks for the Screen Recording permission only when you turn window pictures on. macOS then shows a small dot by the clock for about ten seconds after pictures are taken, and may ask again from time to time whether to keep allowing it. If you move from a copy you built yourself to a release, allow it again.
- **Shortcuts and commands.** `⌃⌥M` now turns Keep layout on or off for the workspace, and shortcuts you recorded for the former behaviour actions do the same. `⌃⌥⇧M` turns Keep layout off in every workspace when any workspace keeps its layout, and on in every workspace otherwise. **Restore previous** can be bound in **Settings → Shortcuts** and has no default key. The direction button, `⌥\` (`layout horizontal vertical`) and `arrange flip` toggle the direction as described above; commands that name a direction, such as `arrange columns` or `layout h_tiles`, fix it as before. New commands: `window-mode keep-layout`, `keep-layout-on`, `keep-layout-off`, `keep-layout-all`, `keep-layout-none`, `keep-layout-all-toggle` and `restore-previous`; `arrange all:<layout>`, `arrange free`, `arrange even-split` and `arrange promote` (makes the focused window the main one; no default shortcut). `arrange <layout>`, `next`, `prev`, `flip`, `undo` and `apply` work in both states, and every former layout id still works. `window-mode automatic` turns Keep layout on, `on-demand` and `native` turn it off, `toggle` and `cycle` switch it. `join-with` and `split` in a shaped layout switch the workspace to Free tiling, with Undo.
- **Going back.** For this release only, `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false` and a relaunch bring back the three behaviours; `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` and a relaunch return to Keep layout. Going back to 1.3.8 is safe: it reads your settings, opens workspaces that keep their layout as Auto-tile in the nearest direction and the others as Arrange by layout with their layout, and shows Even split as Columns or Rows.

### v1.3.8

- **A window with tabs counts as one window.** In Ghostty, Finder and other apps with native macOS tabs, a tab you had switched away from could keep a place of its own, so Columns showed an empty third. Background tabs no longer take space in Auto-tile or in a kept layout, switching tabs moves and resizes nothing, and layout undo and **Exit all** for fullscreen windows treat the tabs as one window. `close` still closes only the visible tab, and `on-window-detected` rules still run for each tab.

### v1.3.7

- **The Quick guide explains stacked windows.** A new card in Settings → Quick guide says why tiled windows can sit on top of each other (a Focus layout, chosen or set by a key some time ago) and names your key that puts them side by side again.

### v1.3.6

- **Windows no longer shake after the displays change.** When one display took another's place, for example the built-in display after an external one at the same position, or a display changed resolution, WorkspaceMenu kept laying windows out for the old display. macOS pushed them back, and they jumped between the two positions many times a second while WorkspaceMenu used a lot of CPU. WorkspaceMenu now reads the new display. Windows also resize when the Dock moves to another display.
- **Exit all & bring to a workspace waits for macOS.** When the fullscreen window's Space wasn't the one on screen (for example after you swiped back to the desktop), macOS first slides it in and then animates the exit, which takes about three seconds. WorkspaceMenu gave up after two, so the window came back in the workspace it came from, often on the other display. It now waits up to six seconds per window and brings it to the workspace you chose.

### v1.3.5

- **`close` now closes Discord.** Apps like Discord hide themselves when you close their window. With "automatically unhide hidden apps" on, WorkspaceMenu used to bring them straight back, so the window only flashed. Now the app stays hidden, its space in the layout closes up, and it returns when you switch back to it.

### v1.3.4

- **A simpler menu bar strip.** The paper plane and the display icons are gone: the strip is just your workspaces, one group per display with a thin line between displays. The focused workspace is a filled tab. App icons now overlap in a compact stack, with the app you last used on that workspace on top. The strip dims while tiling is paused or connecting, and a ⚠ mark appears at its end only when something needs you.

### v1.3.3

- **Set up window control on macOS 27.3.** macOS 27.3 moved this permission to **Privacy & Security → System & App Protection Override**. **Open Privacy Settings** now shows a small window with the WorkspaceMenu icon and the steps: click **+**, drag the icon into the window that opens, click **Add**, then choose **Override System Protections** and confirm. Tiling has to reach every app's windows, so allowing only chosen apps shows the permission problem instead of tiling some windows and silently skipping the rest.

### v1.3.2

- **Install and update with Homebrew.** Run `brew install --cask cliecy/tap/workspacemenu` for the same universal app as the ZIP, with automatic checksum verification. Quit WorkspaceMenu before running `brew upgrade --cask cliecy/tap/workspacemenu`.
- **Keep a consistent signing identity across releases.** Starting with 1.3.2, updates use a dedicated self-signed certificate so macOS can recognize the app across builds. You may need to grant Accessibility again when switching from an earlier build. Apple has not notarized the app. Local builds use a separate identity.

### v1.3.1

#### Menu bar and panel

- **Inspect any workspace without switching.** Click a number or a window row, or browse with the arrow keys. Only the panel details change. Every display keeps its current workspace, even when you inspect a workspace on a different display.
- **Keep the pointer where you clicked.** With built-in tiling, focus callbacks associated with a strip or panel click skip `move-mouse`. Your configured pointer behaviour still applies when you switch by shortcut or mouse side button.
- **Keep your icon settings.** The strip no longer hides app icons or replaces workspace numbers with dots when it estimates that space is tight. Choose numbers only or up to one, two or three icons per workspace. If macOS hides the strip, try switching to Finder, then hold `⌘` and drag the strip toward the clock.
- **Drag workspaces and windows again.** Drop a workspace anywhere in another display’s box, including on a workspace tile, to keep it on that display. Drag a window by its icon or title onto another workspace to move it.
- **Reach every window.** Scroll past the first eight windows without losing sight of the drop targets. The panel now lists window modes in the same order as Settings — Manual, Arrange by layout, Auto-tile.

#### Getting started

- **Learn your own shortcuts.** Setup shows the keys for switching and returning when available. The Quick guide pairs real shortcuts with their destinations and links to the full list.
- **Finish setup at your own pace.** Manual starts with the other modes tucked away. Choose **Set up later** to skip unfinished steps. **Open setup guide** stays available in both General and Quick guide, even when the checklist is already open.
- **Stage Manager remains optional.** Manual and pause tips focus on window placement. General settings explain when WorkspaceMenu has temporarily turned Stage Manager off. The compatibility setting is unchanged.

### v1.3.0

- **Menu bar: see everything, adjust in place.** Each workspace in the strip shows up to two app icons and "+n" (Settings → Menu bar: off, 1, 2 or 3). When the menu bar runs out of room it drops to numbers only, then to a compact form; a badge on the logo shows paused or problems. Clicking the strip, left or right, opens the panel on the display you clicked; clicking a workspace opens it with that workspace selected.
- **A new panel.** It shows your displays where they really are, each workspace with its app icons and a window behaviour letter. Clicking a workspace or one of its windows only looks: it shows on its display while focus and the pointer stay put. Below, the selected workspace: Auto-tile, Arrange by layout or Manual in one click, **Make it the default for all workspaces**, layout thumbnails, **⇆** and its windows with **Float** and **Always here**. Drag a workspace onto another display to keep it there, or an app icon onto another workspace to move that window. Return or Esc closes the panel.
- **Nothing in the menu bar switches workspaces.** Switching is left to your shortcuts and mouse buttons. The panel shortcut and a mouse button set to open the panel open it on the display under the pointer. The panel's fullscreen row keeps **Exit fullscreen** but no longer has **Go** (the Workspaces page still has it).
- **`⌥\` and ⇆ flip the direction.** In Arrange by layout, `⌥\` now swaps *Columns* ⇄ *Rows* and *Main and stack* ⇄ *Main on top*, turns *Grid* between more columns and more rows, and moves *Centered main*'s other windows from left and right to above and below, like Auto-tile. The direction is saved for the workspace. *Maximize all*, *Cascade* and custom layouts have no direction, so ⇆ is dimmed there and `⌥\` does nothing: no message, nothing moves and nothing is saved. Previous layout no longer has a default key; record one in Settings → Shortcuts (`arrange prev`) or click a layout in the panel.
- **Portrait displays get stacked layouts.** The new factory default layout, **Follow screen**, uses *Main and stack* on landscape displays and the new *Main on top* on portrait ones, and switches when a workspace moves to a display of the other shape. Until you pick a direction, *Grid* and *Centered main* follow the screen the same way. Workspaces with a layout of their own keep it.
- **Pick what each mouse button does.** Settings → Shortcuts → Mouse buttons has a menu for the Back, Forward and Middle buttons: previous or next workspace on the pointer's display, open the panel, any window behaviour or layout action, or the normal click. Holding `⌘`, pausing tiling or going offline still passes clicks through.
- **Pick the interface language.** Settings → General → **Language · 语言** offers **Follow system** (the default and the old behaviour), **English** and **简体中文**, so an English macOS can show WorkspaceMenu in Chinese and the other way round. It switches at once, without a relaunch. The two languages are always written in their own script so you can find yours in either interface. Earlier versions ignore the setting.
- **Your split direction stays put.** With `default-root-container-orientation = 'auto'`, a split direction you set yourself is kept when a workspace moves between landscape and portrait displays, including after closing the lid, sleep or unplugging a display.
- **Hidden windows are no longer lost when WorkspaceMenu quits or crashes.** Quitting (Quit, `⌘Q`, AppleScript, logout, shutdown or SIGTERM) now brings every window hidden in a corner back to where it was before it was hidden, on its own display (centred when that spot is unknown), within two seconds even if an app does not respond. Before, they were all centred at full size, and a `kill` left them in their corners. While running, WorkspaceMenu notes which workspace each window is on; after a crash, the next launch pulls windows stuck off screen (including ones left on an unplugged display) back into view and returns them to their workspaces. Windows whose app restarted, and notes from before a restart of the Mac, are ignored.
- **Opening the panel no longer moves the pointer.** Clicking WorkspaceMenu in the menu bar of a display whose menu bar macOS counts as part of the desktop (often a secondary or portrait display) was treated as a click on that display's desktop: it focused the workspace there, and with the starter config the pointer jumped to the middle of the screen. Clicks in any menu bar now leave focus and the pointer alone; clicks below the menu bar on another display still focus its workspace.
- **No more crash when closing the app rule form.** Adding, saving or cancelling a rule in Settings → App rules, especially with quick clicks, could make WorkspaceMenu quit unexpectedly. The form now closes safely.
- **iPhone Mirroring no longer flickers in the screen corner.** Hidden windows that move themselves back next to the corner are left there instead of being parked again on every refresh.
- **Clearer guides.** The README, getting started guide, manual, cheatsheet and in-app setup text describe the new menu bar and panel, ⇆, mouse buttons and the Follow screen default, and the Quick guide (`⌘/`) has a new card about the menu bar and panel.
- **Upgrade notes.** Settings from 1.2.0 carry over. The menu bar settings for width, density, behaviour tag and number click are removed and ignored; if you chose numbers only or the current workspace only in 1.2.0, set **App icons** or **Show only the current workspace** again in Settings → Menu bar. A default layout of Columns, the old factory default, becomes Follow screen (1.2.0 did not record whether you picked it); pick Columns again in Settings → Window behaviour to keep it. Any other default stays.
- Added maintainer rules for agents in [AGENTS.md](AGENTS.md).

### v1.2.0

- **Start in Manual.** Fresh installs without an AeroSpace config keep your window positions and Stage Manager setting. Existing users and configs keep their behaviour. Choose a mode first, click to request Accessibility, then try switching.
- **Add automation one workspace at a time.** Setup, Window behaviour, the panel, Inspector, menus, shortcut table and Quick guide now progress from Manual to Arrange by layout to Auto-tile. Expand **Auto-tile defaults** for fine tuning. Switching to Manual no longer suggests switching back.
- **Upgrade note.** Native fullscreen pills and both fullscreen preferences are retired. The strip, starter `⌥Tab` and side buttons stay on the desktop. Side buttons cycle occupied numbered desktops only. `list-workspaces --empty no` and `--empty yes` now test complementary desktop occupancy, so occupied-only cycles skip fullscreen-only origins.
- **Collect fullscreen windows.** With built-in tiling, the panel and Workspaces show **Exit all & bring to Workspace X** only when needed. The app checks each exit through Accessibility, handles Split View partners and applies the destination’s behaviour. Expand **Show windows** for **Go** or **Exit fullscreen**. Health reports include `Fullscreen windows: N`. Stage Manager guidance now covers all visible desktops.

### v1.1.0

- **Native Fullscreen Spaces.** Built-in tiling shows each fullscreen window on its display in the menu bar, panel and main window. Split View gets two entries. Use the Inspector to go there or exit fullscreen. A desktop anchor helps return to empty workspaces. Mouse cycling can include fullscreen windows if enabled in Shortcuts.
- **GitHub Releases.** Check manually in General → About or keep quiet daily checks enabled. The built-in checker compares stable versions numerically, validates GitHub release and universal ZIP links, adds no dependencies and sends no telemetry. Installation stays manual.
- **Switching and diagnostics.** Desktop focus skips native fullscreen windows, which are never parked in screen corners. Space changes refresh the active entry. Health reports include fullscreen flags, a count and the automatic update preference without window titles or IDs.

### v1.0.0

- Start with nine workspaces and one set of shortcuts. The bundled engine and Quick guide (`⌘/`) use the same defaults until you supply a config. Existing bindings take priority.
- Mouse switching is opt-in on new installs. Upgrades keep your choice. Back and Forward reach your app when fewer than two numbered workspaces on the pointer’s display contain windows. No Karabiner or helper scripts are needed.
- Fixed a pointer jump to a bottom screen corner when switching workspaces with window centering enabled.
- Drag-to-snap checks the cursor and Option key at release. Dropping on another display cancels the snap. Hidden workspaces keep their undo history until you switch back.
- Copy a sanitized report from **Settings → Health**. Explore the [English](docs/manual.md) or [Simplified Chinese](docs/manual.zh-CN.md) manual.

### Earlier milestones

- **0.7.0** added built-in mouse buttons, shortcut conflict handling and the interactive Quick guide.
- **0.6.0** introduced drag-to-snap, auto-snap for new windows and shared layout shortcuts.
- **0.5.0** brought the workspace strip, panel and unified main window together.
- **0.4.0** introduced per-workspace window behaviours and Stage Manager coordination.

## 简体中文

### 未发布

- **`close` 不会再关错窗口。** 在 3.0.0 里，应用反应慢时，它可能关掉文件对话框下面的窗口，或者你刚离开的窗口。现在它只关你按键时最前面的那个。WorkspaceMenu 看不出是哪一个时，什么都不关，再按一次即可。
- **点了程序坞里的应用后，马上按 `close` 也有用；连按两次时，第二次也更常有用。** 之前它把这次按键当成了更早的一次，所以什么都不做。第一个窗口还在关闭时，第二次按键仍然什么都不关，因为这时你还看不到接下来是哪个窗口。
- 应用在你看不到的工作区里有一个总在最前面的窗口时，`close` 也能用了。用 ⌘Tab 离开这样的窗口后立刻按 `close`，也不会再关掉它。
- **用 ⌘W 关闭窗口后，按着 ⌘ 不放再按 Tab，你选的应用会留在前面。** 在 3.0.0 里，空的工作区会把键盘抢回去。⌘Q 和 ⌘H 之后也一样，除非应用退出得特别慢。
- 切换工作区之前刚打开的应用，窗口出现后会保住键盘；把窗口移到有全屏应用的显示器后，键盘也不会再落空。

### v3.0.0

3.0 重写了窗口的切换、移动和恢复，并新增卷轴布局和触控板手势。它需要 **macOS 15.4 或更高版本，以及 Apple 芯片的 Mac**；macOS 14 或 Intel Mac 请继续用 2.x，它会继续得到修复。

#### 新功能

- **切换工作区有三种方式：滑动、柔和、无动画。** 先显示新工作区的窗口，把键盘交给你要用的那个，之后才收起旧窗口，所以反应慢的应用不再拖慢其他窗口。连续快速按快捷键时，以最后一次为准。在“设置 → 通用 → 切换工作区时”里选择；滑动会给你的窗口拍画面，只留在内存里，所以需要“录屏”权限，macOS 会在时钟旁显示小圆点。如果你允许了“录屏”，柔和也会用到画面，但只在卷轴布局里：眼前这一排的窗口，以及手指移动它时那块屏幕上看得见的其他窗口。
- **新布局：卷轴。** 窗口排成一长条，横向滚动，不会越挤越窄。平时的快捷键沿着长条起作用，面板会写出还有几个窗口没露出来。保持布局打开时，在面板或“设置 → 布局”里选择。
- **快捷键能做的，鼠标按键都能做。** 鼠标上的每个键，也可以配合 ⌃、⌥ 或 ⇧，都能指定任意操作、`aerospace.toml` 里的任意按键，或 ⌘C 这样的其他按键。打开“按住并移动”，一个键就多出四个操作：按住它，把鼠标往左、下、上、右移。
- **触控板手势。** 用三指或四指轻扫、轻点，每个手势都能指定任意操作。在卷轴布局里，整排窗口跟着手指走。允许“录屏”后，移动的是画面，松手后窗口才一次移到位；没有权限或选了“无动画”时，移动的是窗口本身。默认关闭，在“设置 → 快捷键 → 触控板”里打开。
- **方向键可以跨显示器。** 方向键去窗口正对着的最近一块显示器，紧接着按反方向的键就会回去。`swap` 也能与相邻显示器上的窗口交换；保持布局关闭时，移动键能把浮动窗口移过去。新安装一开始就是这样；已有的 `aerospace.toml` 需要给这些键加上 `--boundaries all-monitors-outer-frame`。
- **重启、更新或崩溃后，一切照旧。** 窗口回到原来的工作区，顺序和大小不变，每台显示器显示原来的工作区，焦点也在原来的窗口。重新接上的显示器会拿回它的工作区，从全屏或程序坞回来的窗口会回到原位。如果 WorkspaceMenu 再也打不开，在“终端”运行 `open -n -a WorkspaceMenu --args --bring-windows-back`，就能找回它收起的窗口。

#### 从 2.x 升级

下面这些不用你选择就会不同：

- **切换工作区时有柔和的模糊。** 想和以前一样，在“设置 → 通用 → 切换工作区时”里选**无动画**。
- **切换工作区时，鼠标留在原处。** 只有配置的 `on-focus-changed` 里写了 `move-mouse` 时才有区别：在窗口之间移动焦点或换到另一台显示器时，鼠标仍会跟过去。可以在“设置 → 通用”里改回来。
- **关闭、最小化或隐藏窗口后，你留在原来的工作区。** 这时 macOS 常会把别的应用带到前面，现在不会再因此切到它的工作区。你自己用 ⌘Tab 或程序坞选的应用，仍会像以前一样跟过去。
- **你的 `aerospace.toml` 不会改动。** 新初始配置里的按键（例如合并窗口的 ⌃⌥H/J/K/L）只有新安装才有。鼠标按键的作用也和以前一样。
- **可以放心退回 2.1.3**：先退出 3.0，再安装 2.1.3 的 ZIP。它能读取你的设置，并把窗口放回原来的工作区，但不恢复顺序和大小。用卷轴的工作区会变回之前的布局，指定了新操作的鼠标按键变回普通点击，手势和切换方式会被忽略。如果你在 `aerospace.toml` 里用了 3.0 才有的命令，请先删掉。

#### 修复

*关闭窗口与标签页*

- `close` 关闭你按键时最前面的窗口，不再关掉它后面的；有标签页时只关一个标签页。还没解决的情况见“3.0.0 的已知问题”。它关不掉，或者看不出键盘在哪个窗口时，什么都不关。
- 应用还有其他标签页或隐藏的窗口时，`close --quit-if-last-window` 不再退出它。
- 应用询问是否保存时，键盘留在这个询问上，这期间再按 `close` 不会关闭任何窗口。
- 在切换、移动窗口或显示器变化时换了标签页，它仍留在原位，不会空出一块。
- 第三个窗口打开又关闭后，原来的两个窗口恢复原来的大小。

*键盘与焦点*

- 快捷键、鼠标按键、手势和脚本发来的命令按先后顺序执行，前台应用反应慢时也一样。
- 关闭、最小化或退出工作区里的最后一个窗口后，你打的字不会再进到隐藏的窗口里。
- `close` 之后，键盘回到你之前用的窗口，应用还有隐藏的窗口时也一样。
- 开启 `focus-follows-mouse` 时，稍微移动鼠标不再让窗口退出全屏，被挡住的浮动窗口也不会再自己跑到前面。

*全屏、程序坞与隐藏的应用*

- 用 ⌘H 隐藏应用后，任何显示器都不会再跳到别的工作区。
- 应用反应慢或屏幕锁定时，全屏或在程序坞里的窗口不再跳进布局。
- 窗口从程序坞出来后，快捷键就对它起作用。
- 在全屏窗口中使用 `workspace-back-and-forth`，会回到你上次使用的桌面。
- 大小固定的窗口按 ⌥F 最大化后可以还原。

*显示器*

- `focus-monitor` 会切到那块显示器上的全屏窗口，不再切到它后面看不见的窗口；没有全屏窗口时，切到你最后使用的那个。
- 快速拖到另一台显示器的窗口会留在那里，焦点也不变。
- 轻轻挪动平铺窗口后松手、随即点击别处时，窗口不再跳到另一台显示器。
- 程序坞移动，或浮动窗口横跨两台显示器时，窗口留在你放的位置。

*反应慢的应用*

- 拖动窗口边缘后松手，边缘会停在松手的位置，应用反应慢时也一样。
- 卡住一阵的应用恢复响应后，窗口马上回到该在的位置。
- 切换后，慢应用刚打开的窗口不会再丢掉键盘；它打开新窗口或对话框后，即使你马上切到别的工作区，窗口也会留在原来的工作区。
- 崩溃或更新后，反应慢的应用不再拖慢其他应用；设为“总是在某个工作区打开”的应用，也不会再把那个工作区带到最前面。
- 开着辅助类程序时，窗口几乎不再滑进滑出；崩溃后，下次启动会恢复旁白（VoiceOver）需要的设置。
- 只要还有空间，平铺窗口的宽和高不会小于 100 点。

*暂停、锁屏与权限*

- 暂停、退出或解锁后，不会再有窗口留在屏幕角落或跑到别的工作区；退出时，平铺窗口留在原位。
- macOS 不再允许 WorkspaceMenu 移动窗口时，平铺会暂停，快捷键会说明原因，重新允许后接着原来的状态继续。在 macOS 27.3 上，只允许了部分应用时也会提醒。
- 只有重新打开才有用时，才会建议重新打开。“设置 → 状态检查”会列出 macOS 不让 WorkspaceMenu 控制的应用。

*设置与提示*

- 配置里有 `[key-mapping]`（Dvorak、Colemak 或自定义名称）时，快捷键的显示和录制都用正确的按键（#85）。
- “设置 → 通用”和首次设置里可以关掉 macOS 点击墙纸时移开所有窗口的功能（#90）。
- “设置 → 菜单栏”会写明哪台显示器的菜单栏放不下你的全部工作区（#25）。
- 在面板里拖动时，虚线框和一行字会说明将放到哪里（#40）。在“工作区”页打开详情时，显示器不再移位（#43）。
- 较长的提示不再被截断，会显示六秒，权限的名称也与你的 macOS 一致。

#### 3.0.0 的已知问题

已知有两个问题，会在 3.0.1 里修复。

- 用 ⌘W 关闭工作区里的最后一个窗口后，如果按着 ⌘ 不放，接着按 Tab 选别的应用，刚选的应用会又被收走，留下空的工作区，键盘也不在任何窗口上。再选一次那个应用即可。松开过 ⌘ 但马上按 ⌘Tab 时，也可能这样。
- 用 ⌘Tab 离开一个总在最前面的窗口（便笺、播放器等）后，如果立刻按 `close` 的快捷键，关掉的可能是那个窗口，而不是你刚切过去的。应用反应慢时，刚切到另一个窗口就按 `close`，也可能关错。请等新窗口到了最前面再按。

### v2.1.3

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.1.3。

这两处修复都来自 AeroSpace v0.23.0-Beta。

- **Typeless 不再多出一个窗口。** 它有一个看不见的状态窗口，以前会列在某个工作区里，让空工作区看起来有内容，关掉那里最后一个窗口时还可能抢走焦点。
- **固定到显示器的空工作区不再堆在面板里。** 只涉及写在 `[workspace-to-monitor-force-assignment]`、但不在 `persistent-workspaces` 里的工作区。用到时它们会再出现；在那之前，切换到上一个或下一个工作区时也会跳过它们。想一直看到某个工作区，就把它加进 `persistent-workspaces`。

### v2.1.2

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.1.2。

- **修复了两种少见的崩溃。** 某个反应慢的 App 还没报告浮动窗口的位置时，如果你切到了别的工作区，或者刚好断开了一块屏幕，WorkspaceMenu 可能会自己退出。这时隐藏工作区的窗口会一直留在屏幕角落，直到你重新打开 WorkspaceMenu。

### v2.1.1

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.1.1。

2.1.1 能用的 Mac 和 2.1.0 一样：macOS 14 或更高版本，Apple 芯片和 Intel 都可以。

- **切换工作区时，很少再露出空桌面。** 现在旧窗口会等新窗口出来再走，最多等 0.3 秒。以前旧窗口会马上收走，你可能会看到一下桌面；现在只有比这更慢的 App 才可能留下短暂的空档。我们在一台 Mac 上测过：以前 81 次切换有 15 次露出桌面，改动后 82 次里有 3 次；新 App 来到最前面的时间，中位数从 0.08 秒降到约 0.05 秒或更短。
- **每次切换要做的事更少。** 如果你在配置里把工作区固定到了屏幕（`[workspace-to-monitor-force-assignment]`），每次切换和每条命令都更快，每块屏幕“最近用过的工作区”现在也真的是你最后用的那个。菜单栏读取列表时，也不再让所有窗口重新排一遍。
- **只提示这台 Mac 能用的更新。** 检查更新时会看芯片和 macOS 版本，装不了的版本不再提示。如果新的大版本要求更高，**设置 → 通用**里会用一行字说明，你仍会收到现在这个大版本的更新。

### v2.1.0

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.1.0。

- **鼠标按键可以回到刚才的工作区。** 在**设置 → 快捷键 → 鼠标按键**里，给侧后键、侧前键或中键选**回到刚才的工作区**。从工作区 2 切到 5 后，按一下回到 2，再按一下又到 5。它不限屏幕，和初始快捷键 `⌥Tab` 一样。你不选它，按键就保持原样。另外两个选项改叫**上一个工作区（按编号）**和**下一个工作区（按编号）**，快捷键列表里的 `workspace-back-and-forth` 也用这个新名字。
- **点菜单栏，面板直接打开你正在用的工作区。** 现在点菜单栏条的任何位置，面板都会选中那块屏上正在显示的工作区，而不是指针下的那个。其他工作区在面板里再点一下就到。想改回来，在**设置 → 菜单栏 → 点菜单栏时选中**里选**点到的工作区**。点击仍然不会切换工作区。

### v2.0.4

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.0.4。

- **快捷键面板不再受其他应用快捷键的影响。** 其他应用使用带 `⌥` 的快捷键时（例如用 `⌥V` 听写），按住 `⌥` 显示的面板不会再因此弹出，松手后也不会停在屏幕上。单独按住 `⌥` 和以前一样。WorkspaceMenu 只知道有键按下，不看是哪个键，也不需要新的权限。

### v2.0.3

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.0.3。

- **「录屏」权限也有拖动小帮手。** 窗口画面需要「录屏」权限时，系统设置会打开到那个列表，旁边是和辅助功能一样的小帮手：打开 WorkspaceMenu 的开关；列表里没有时，点列表下方的 +，把小帮手的图标拖进打开的窗口。从别的副本换过来后，旧条目的开关可能开着却不起作用，两个小帮手都会说明这时用 − 删掉旧条目再重新添加。「录屏」小帮手还提供重新启动 WorkspaceMenu，以防画面要重启后才出现；窗口会回到原来的工作区。权限打开、系统设置退出或你关掉窗口画面时，小帮手会自己关上。辅助功能小帮手较长的步骤也不再贴着窗口边缘。

### v2.0.2

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.0.2。

- **主窗口只说保持布局。** 保持布局时，主窗口里的工作区不再写「自动平铺」，而是像面板一样在小锁后面写出它保持的布局，或写「自由摆放」。固定到显示器的工作区改用图钉，不再和保持布局共用小锁。未打开的工作区那一栏不再提「自己的设置」，未连接的显示器只用一行说明接上后哪些工作区会回到它上面。保持布局的工作区里按移动槽位的键、以及诊断报告，都不再提原来的三种行为。

### v2.0.1

从 1.3.8 升级？2.0 改变了窗口的排法，请先看 [2.0.0 的更新内容和升级会改变什么](https://github.com/cliecy/WorkspaceMenu/releases/tag/v2.0.0)，这些同样适用于 2.0.1。

- **读取配置时 WorkspaceMenu 不再退出。** 在 2.0.0 中，如果配置里某个快捷键的注释写出了它的按键（例如 `# ⌥ + I：打开笔记`），打开设置或读取配置时 WorkspaceMenu 可能会崩溃。

### v2.0.0

2.0 改变了窗口的排法：每个工作区用一个开关决定是否保持布局，五种布局跟随屏幕方向。面板更宽，用卡片显示每个工作区的窗口；按住 ⌥ 就能看到你的快捷键。更新后不用重新设置：每个工作区保持原来的样子，少数不同之处写在「从 1.3.8 升级」里。

- **破坏性变化：一个「保持布局」开关取代三种窗口行为。** 手动摆放、按布局排列和自动平铺已移除。每个工作区都能拖动窗口吸附（按住 ⌥ 可选任意槽位），并有一个**保持布局**开关。打开时工作区平铺并保持布局的形状：新窗口直接进入槽位，关闭窗口后其余补位，调整大小时保留你调好的比例，把窗口拖到另一个窗口上会交换两者，App 自己挪动窗口会被拉回。关闭时窗口留在你放的位置，选一个布局会排列一次，最多可撤销 20 步。详见[布局与保持布局](https://github.com/cliecy/WorkspaceMenu/blob/v2.0.0/docs/window-modes.md#简体中文)。
- **每个工作区有自己的状态，也可以一次改全部。** 修改一个工作区只改变它自己，没有需要跟随的默认。**都保持布局**、**都不保持**和**都用这个布局**改变每个工作区，包括还没用过的，重启后也一样。**恢复之前**让每个工作区回到上次修改全部之前的样子，之后单独改过的也一样。默认保持布局开关、默认布局设置和单独设置的工作区列表已移除。
- **五种布局，在哪里选都一样。** 面板、检查器和**设置 → 布局**提供**自由平铺**（原版 AeroSpace 平铺，保持布局开时可用）、**主窗口**、**平分**、**网格**和**居中主窗口**；**更多**在原地展开，里面是全部最大化、层叠和你的自定义布局。其余布局在保持布局开或关时都能用，只是层叠和不能切分成平铺的自定义布局只能排一次，**设置 → 布局**会标出哪些可以保持。原来自动平铺的形状（左右并排、上下堆叠、聚焦）由这些布局取代。
- **方向跟随屏幕。** 布局在横屏上左右排，在竖屏上上下排，工作区显示在形状不同的屏幕上时跟着变。布局下面的一行写出工作区现在怎么排，旁边的按钮改方向：**改成上下排**（或左右排）固定成另一个方向，**改回跟随屏幕**回到跟随；`⌥\` 也一样。**都用这个布局**、**恢复之前**和撤销也包括方向（还没用过的工作区会让固定方向的网格或居中主窗口从跟随屏幕开始）。
- **面板更宽，铺满空间。** 面板宽 460 点，几块屏幕并排时最宽 720 点。屏幕保持原来的位置，每一行平均分配，面板高度跟着内容走。选中工作区的标题写明它在哪里（“工作区 1 · 内建显示器 · 当前”），全景里保持布局的工作区显示一把小锁。全景下面的首选屏幕清单已移除；选中的工作区会写明接上哪块屏后自动回去。菜单栏条不变。
- **窗口变成卡片。** 选中的工作区用卡片显示窗口，带应用图标和窗口标题。把卡片拖到工作区上就能移动窗口；点右键可以让它浮动或放回布局，或以后都在这个工作区打开这个应用。VoiceOver 也提供同样的操作。
- **浮动的窗口会标出来。** 在保持布局的工作区里，你让它浮动的窗口标着**浮动中**，布局下方有一行写出它的名字并提供**放回**（几个时是**全部放回**）。用 `⌥T` 或面板浮动或放回窗口时，会显示应用图标和撤销它的按键；**设置 → 通用 → 使用快捷键时显示提示**可以关掉面板外的这条消息。
- **最大化的窗口盖住别的窗口时会说明。** 离开一分钟以上再回到工作区，或者屏幕唤醒、解锁时，如果你用 `⌥F` 最大化的窗口盖住了其他平铺的窗口，会提示一次（“YouTube Music 已最大化，盖住了 2 个窗口”，`⌥F 还原`）；只要还盖着，面板里就一直有这句话和**还原**按钮。按 `⌥F` 时也会提示，并写出还原的按键。窗口不会自动还原；同一个提示设置可以关掉面板外的这些消息。
- **可选的窗口画面。** 卡片可以显示每个窗口里的内容。默认关闭，在面板里点**显示窗口画面…**或在**设置 → 菜单栏**里打开后才会启用。每次打开面板，只给你正在看的工作区里每个窗口拍一张；画面只留在内存里，面板关上就丢掉。
- **按住 ⌥ 查看快捷键。** 在任何应用里按住 `⌥` 半秒，就会按用途分组显示配置文件和 WorkspaceMenu 的快捷键，以及你的鼠标按键；再按住 `⇧`、`⌃` 或 `⌘` 可以看对应的组合。松开或按下其他键就消失。默认开启，升级后也是。在**设置 → 快捷键**里可以关闭，或更改修饰键和等待时间；鼠标按键选**按住显示快捷键**也能这样用。
- **快捷键和命令的名字更好懂。** 每个快捷键到处只用一个名字：`⌥T` 叫**浮动 / 放回布局**，`⌃⌥M` 叫**开关保持布局**。你自己的 `exec-and-forget` 命令用该行的注释（例如 `# yazi`）作名字，没有注释时说明它打开什么，例如「打开 Ghostty：nvim」。
- **重新启动后，每个窗口都回到原来的工作区。** 以前更新、崩溃、登录或重新打开后，响应较慢的应用（多为 Electron 和 Chrome 应用）的窗口，或者锁屏时的所有窗口，可能都挤到一个工作区，还被当成新位置记下来。现在 WorkspaceMenu 会等到解锁，迟到的窗口一出现就放回去（最多等一分钟），这期间你移动过的窗口留在你放的地方，锁屏期间看到的状态也不会存下来。在保持布局的工作区里浮动的窗口，放回后仍然浮动。
- **台前调度跟随保持布局。** 只要有可见工作区保持布局，WorkspaceMenu 就关闭台前调度，没有时恢复你的设置（以前是只要有非手动摆放的工作区）。**设置 → 通用**中有说明，也可以在那里停用。
- **诊断报告。** 诊断报告新增一行只含数量的 **Keep layout**。

#### 从 1.3.8 升级

- **第一次启动会改变什么。** 每个工作区保持原来的样子：自动平铺工作区以及默认的自动平铺变为保持布局开 + 自由平铺，平铺效果与以前相同。按布局排列工作区变为保持布局关并保留原布局，**新窗口不再自动吸附**：**新窗口自动按布局吸附**选项已移除，需要的话请为该工作区打开保持布局。手动摆放工作区变为保持布局关，**现在拖动窗口到屏幕边缘会吸附**；不想要的话请在**设置 → 窗口行为**中关闭**拖动窗口时自动吸附**。原来跟随默认的工作区把默认的状态变成自己的。
- **不会改变什么。** 布局和方向保持原样：竖屏上的“主窗口与堆叠”工作区仍然左右排，算作固定方向，直到你翻转它。自定义布局、应用规则、显示器固定和 `aerospace.toml` 都不动。
- **新安装直接平铺。** 没有 `aerospace.toml` 的新安装默认保持布局，用跟随屏幕的主窗口（横屏主窗口与堆叠，竖屏主窗口在上），授予辅助功能权限后窗口马上平铺；新手引导第一步**所有工作区保持布局**可以关掉。已有 `aerospace.toml` 的新安装默认保持布局并使用自由平铺，按你配置中的平铺树设置工作。台前调度开着时，平铺一开始就会被关闭。
- **只有窗口画面需要「录屏」权限。** 只有打开窗口画面时，WorkspaceMenu 才会请求“录屏”权限。拍完后，macOS 在时钟旁显示的小圆点会停留十秒左右，以后还可能不时询问是否继续允许。从自己构建的版本换到正式版后，需要重新允许一次。
- **快捷键与命令。** `⌃⌥M` 现在开关当前工作区的保持布局，你为原来的窗口行为操作录制的快捷键效果相同。有任何工作区保持布局时，`⌃⌥⇧M` 在所有工作区关闭保持布局，否则在所有工作区打开。**恢复之前**可以在**设置 → 快捷键**中绑定，没有默认键。方向按钮、`⌥\`（`layout horizontal vertical`）和 `arrange flip` 按上面的规则切换方向；指明方向的命令（如 `arrange columns`、`layout h_tiles`）照旧固定方向。新命令：`window-mode keep-layout`、`keep-layout-on`、`keep-layout-off`、`keep-layout-all`、`keep-layout-none`、`keep-layout-all-toggle` 和 `restore-previous`；`arrange all:<布局>`、`arrange free`、`arrange even-split` 和 `arrange promote`（把当前窗口设为主窗口，没有默认快捷键）。`arrange <布局>`、`next`、`prev`、`flip`、`undo` 和 `apply` 在两种状态下都可用，原来所有的布局 id 照常可用。`window-mode automatic` 打开保持布局，`on-demand` 和 `native` 关闭，`toggle` 和 `cycle` 切换。在有形状的布局里执行 `join-with` 和 `split` 会把工作区切到自由平铺，可撤销。
- **退回。** 仅限本版本：运行 `defaults write local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode -bool false` 并重新打开，可回到三种窗口行为；运行 `defaults delete local.cliecy.WorkspaceMenu workspaceMenu.unifiedMode` 并重新打开即可回到保持布局。退回 1.3.8 是安全的：它能读取你的设置，保持布局的工作区以最接近的方向变为自动平铺，其余变为按布局排列并保留布局，平分显示为等宽分列或等高分行。

### v1.3.8

- **带标签页的窗口算一个窗口。** 在 Ghostty、访达等使用 macOS 原生标签页的应用里，切走的标签页可能仍单独占一格，例如等宽分列会空出三分之一。现在后台标签页在自动平铺和保持布局里都不占位置，切换标签页时窗口不会移动或改变大小，撤销布局和“全部退出全屏”也把这些标签页当作一个窗口。`close` 仍然只关闭当前显示的标签页，`on-window-detected` 规则仍会对每个标签页执行。

### v1.3.7

- **使用指南说明了窗口叠放。** 设置 → 使用指南新增一张卡片，说明平铺窗口为什么会互相叠放（聚焦布局，可能是你选的，也可能是之前按键设置的），并给出让它们恢复并排的按键。

### v1.3.6

- **显示器变化后窗口不再抖动。** 一块显示器取代另一块（例如外接屏拔掉后，同一位置换成内置屏）或分辨率变化时，WorkspaceMenu 仍按旧显示器排列窗口，macOS 又把窗口推回去，窗口在两个位置之间每秒来回跳很多次，WorkspaceMenu 也占用大量 CPU。现在 WorkspaceMenu 会读取新的显示器。程序坞移到另一块显示器时，窗口也会随之调整大小。
- **“全部退出全屏并移至工作区”会等 macOS 完成。** 全屏窗口所在的空间不是当前显示的空间时（比如你已经滑回了桌面），macOS 会先把那个空间滑出来，再播放退出动画，前后约三秒。WorkspaceMenu 以前两秒就放弃，窗口于是回到它原来的工作区，常常在另一块显示器上。现在每个窗口最多等六秒，并移到你选的工作区。

### v1.3.5

- **`close` 现在能关掉 Discord 了。** Discord 这类 app 在关窗口时会把自己隐藏起来。开启“自动取消隐藏 app”时，WorkspaceMenu 以前会立刻把它显示回来，窗口只是闪一下。现在它会保持隐藏，布局里留下的空位会合上，切回这个 app 时它再出现。

### v1.3.4

- **更简洁的菜单栏。** 去掉了纸飞机和显示器图标：菜单栏只显示你的工作区，每块显示器一组，组间用细线分隔。当前聚焦的工作区是一个填充标签。应用图标改为紧凑的层叠样式，你在该工作区最近使用的应用在最上层。平铺暂停或正在连接时整条变淡，只有需要你处理时末尾才会出现 ⚠ 标记。

### v1.3.3

- **适配 macOS 27.3 的窗口控制授权。** macOS 27.3 把这项权限移到了**隐私与安全性 → 系统与App保护覆盖**。点击**打开隐私设置**会弹出带 WorkspaceMenu 图标和步骤的小窗口：点击 **+**，把图标拖进打开的窗口并点**添加**，再选择**覆盖系统保护**并逐项确认即可。平铺需要控制所有 App 的窗口，所以只允许部分 App 时会提示权限问题，而不是只平铺部分窗口、悄悄跳过其余窗口。

### v1.3.2

- **通过 Homebrew 安装和升级。** 运行 `brew install --cask cliecy/tap/workspacemenu`，即可安装与 ZIP 相同的通用版，下载时自动校验。升级前先退出应用，再运行 `brew upgrade --cask cliecy/tap/workspacemenu`。
- **后续版本沿用同一签名。** 从 1.3.2 起，公开版使用固定的专用自签证书，方便 macOS 在更新后识别应用。从旧版升级时可能需要重新授予辅助功能权限。应用仍未经 Apple 公证，本地构建使用独立证书。

### v1.3.1 中文

#### 菜单栏与面板

- **查看工作区时，所有屏幕保持原样。** 单击工作区编号、窗口行，或用方向键浏览，只更新面板详情。即使查看另一块屏幕上的工作区，那块屏幕也不会跟着切换。
- **点击菜单栏时，鼠标留在原处。** 使用内置平铺时，菜单栏条或面板点击引起的焦点回调会跳过 `move-mouse`。用快捷键或鼠标侧键切换工作区时，鼠标仍按你的配置跟随。
- **应用图标按你的设置显示。** 可以只显示编号，也可以为每个工作区显示最多 1、2 或 3 个图标。应用不再根据估算宽度隐藏图标或把编号换成圆点。如果 macOS 隐藏了整条 WorkspaceMenu，可先切到访达，看到它后按住 `⌘` 向右拖到时钟旁。
- **修复面板拖拽失效。** 把工作区拖到另一块显示器的框内即可固定，松在框内的工作区格子上也有效。拖住窗口图标或标题，放到目标工作区就能移动窗口。
- **窗口超过八个也能逐一操作。** 滚动窗口列表时，上方的工作区仍可接收拖放。面板里的窗口模式顺序也与设置页统一为「手动摆放 → 按布局排列 → 自动平铺」。

#### 首次使用与设置

- **用自己的快捷键练习。** 如果已绑定快捷键，新手引导会显示如何切过去、再切回来。使用指南的速查表也会列出实际按键和目标工作区，并提供查看全部快捷键的入口。
- **可以稍后继续设置。** 默认手动摆放时，其他模式先收起。步骤没做完可以选「稍后设置」。无论引导是否已打开，都能从「通用」或「使用指南」再次点击「打开新手引导」。
- **台前调度仍是可选功能。** 手动摆放和暂停提示只说明窗口如何变化。若 WorkspaceMenu 暂时关闭了台前调度，可在「通用」查看原因。原有兼容设置保持不变。

### v1.3.0 中文

- **菜单栏：一眼看全，就地调整。** 菜单栏条上每个工作区最多显示两个应用图标，其余用「+n」表示（设置 → 菜单栏：关闭、1、2 或 3 个）；放不下时先只显示编号，再换成紧凑形态；暂停或出问题时标志上有角标。单击菜单栏条（左键右键都一样）会在你点的那块屏上打开面板；单击某个工作区，面板打开时就选中它。
- **全新的面板。** 按真实位置画出你的显示器，每个工作区带应用图标和窗口行为的单字标记。单击工作区或它的某个窗口只是看：它在自己的屏上显示出来，焦点和鼠标不动。下方是选中的工作区：一键切换自动平铺、按布局排列或手动，**设为所有工作区的默认**，布局缩略图，**⇆**，以及它的窗口列表（**浮动**、**以后都放这里**）。把工作区拖到另一块屏上就固定在那里，把应用图标拖到别的工作区就把窗口移过去。按回车或 Esc 关闭面板。
- **菜单栏里的点击都不切换工作区。** 切换交给快捷键和鼠标按键。面板快捷键和设成「打开面板」的鼠标按键都在鼠标所在的那块屏上打开面板。面板里的全屏那一行保留**退出全屏**，去掉了**前往**（工作区页仍有）。
- **`⌥\` 和 ⇆ 翻转方向。** 按布局排列时，`⌥\` 现在在*等宽分列* ⇄ *等高分行*、*主窗口与堆叠* ⇄ *主窗口在上*之间切换，把*网格*在横向多列和纵向多行之间切换，把*居中主窗口*的其余窗口从左右两边换到上下两边，和自动平铺一致。方向为该工作区单独保存。*全部最大化*、*层叠*和自定义布局没有方向，⇆ 在那里是灰色的，`⌥\` 也什么都不做：不弹提示，窗口不动，也不保存任何设置。「上一个布局」不再有默认快捷键：可在设置 → 快捷键里录一个（`arrange prev`），或在面板里直接点布局。
- **竖屏用上下排的布局。** 新的出厂默认布局「跟随屏幕」在横屏上用*主窗口与堆叠*，在竖屏上用新增的*主窗口在上*，工作区搬到形状不同的屏幕时自动切换。没单独选过方向时，*网格*和*居中主窗口*也这样跟着屏幕走。单独选过布局的工作区保持不变。
- **自由设置每个鼠标按键。** 设置 → 快捷键 → 鼠标按键 为侧后键、侧前键和中键各提供一个菜单：切到指针所在屏幕的上一个或下一个工作区、打开面板、任意窗口行为或布局操作，或保持原功能。按住 `⌘`、暂停平铺或离线时，点击仍交给应用。
- **可以选择界面语言。** 设置 → 通用 → **语言 · Language** 可选**跟随系统**（默认，也就是以前的做法）、**English** 和 **简体中文**，英文系统也能用中文界面，反过来也行。切换立即生效，不用重新打开。两种语言的名字始终用各自的文字写，在哪种界面下都找得到。旧版本会忽略这个设置。
- **手动设定的分割方向不再被翻回去。** 使用 `default-root-container-orientation = 'auto'` 时，你自己设定的分割方向在工作区于横屏和竖屏之间移动时会保留，合盖、睡眠唤醒或拔插显示器后也一样。
- **退出或崩溃后不再丢窗口。** 退出时（面板里的退出、`⌘Q`、AppleScript、注销、关机或 SIGTERM），藏在角落里的窗口都会回到藏起来之前的位置和所在显示器（不知道原位置的放在屏幕中间），最多两秒，个别应用没有响应也不会卡住退出。以前退出时窗口都被居中铺满，被 `kill` 时更是留在角落里。运行时 WorkspaceMenu 会记下每个窗口在哪个工作区；崩溃后再打开，卡在屏幕外的窗口（包括留在已拔掉显示器上的）会被拉回来，并放回原来的工作区。应用重启过的窗口和电脑重启前的记录不会使用。
- **打开面板不再挪动鼠标。** 有些显示器（多为副屏或竖屏）的菜单栏被 macOS 算作桌面的一部分，在那里点 WorkspaceMenu 会被当成点了那块屏的桌面：焦点切到那块屏的工作区，用入门配置时鼠标还会跳到屏幕中央。现在点任何菜单栏都不动焦点和鼠标；在另一块屏上点菜单栏下方的桌面，仍会切到那块屏的工作区。
- **关闭应用规则表单不再崩溃。** 在设置 → 应用规则里添加、保存或取消规则时（尤其是连续快速点击），WorkspaceMenu 可能意外退出。现在表单可以安全关闭。
- **iPhone 镜像不再在屏幕角落闪烁。** 隐藏工作区里会自己挪回屏幕角落附近的窗口会留在那里，不再每次刷新都被推回去。
- **说明文档更清楚。** README、新手引导、用户手册、速查表和应用内引导文字都改成了新的菜单栏和面板、⇆、鼠标按键和「跟随屏幕」默认布局的说法；使用指南（`⌘/`）新增一张介绍菜单栏和面板的卡片。
- **升级说明。** 1.2.0 的设置照常读取。菜单栏的宽度、显示密度、行为标签和点击编号设置已删除，旧值会被忽略；如果你在 1.2.0 选过「仅编号」或「仅当前工作区」，请在设置 → 菜单栏里重新设置**应用图标**或**只显示当前工作区**。默认布局是等宽分列（旧的出厂默认）时会改为跟随屏幕，因为 1.2.0 没有记录它是不是你自己选的；想继续用等宽分列，请在设置 → 窗口行为里重新选一次。其他默认布局保持不变。
- 新增面向维护 agent 的规则文档 [AGENTS.md](AGENTS.md)。

### v1.2.0 中文

- **从手动摆放开始。** 全新安装且没有 AeroSpace 配置时，保留现有窗口位置和台前调度设置。升级用户与已有配置的用户沿用原行为。先选起步方式，主动点击后再请求辅助功能权限，最后试切工作区。
- **按需增加自动化。** 引导卡片、窗口行为设置、面板、检查器、右键菜单、快捷键表和使用指南均按「手动摆放 → 按布局排列 → 自动平铺」展示。展开「自动平铺默认选项」可微调形状和方向。选择手动后不再提示切回平铺。
- **升级提示。** 移除原生全屏工作区条目和两个相关开关。菜单栏条、初始 `⌥Tab` 和侧键只切换桌面工作区。侧键只轮换有窗口的数字桌面。`list-workspaces --empty no` 和 `--empty yes` 仅按桌面窗口判断，结果互补，按占用轮换时跳过仅有原生全屏窗口的来源工作区。
- **一键收回全屏窗口。** 内置平铺下，有全屏窗口时面板和工作区页才显示「全部退出全屏并移至工作区 X」。通过辅助功能逐窗确认退出，处理分屏联动并按目标工作区的行为整理。展开「查看窗口」可单独「前往」或「退出全屏」。诊断报告记录 `Fullscreen windows: N`，台前调度提示说明了所有可见桌面的影响。

### v1.1.0 中文

- **原生全屏空间。** 内置平铺在菜单栏、面板和主窗口中按显示器列出全屏窗口，分屏浏览时每个窗口各一项。检查器支持前往和退出全屏，桌面锚点帮助切回空工作区。在快捷键设置中可让侧键循环包含全屏窗口。
- **GitHub 版本检查。** 在“通用 → 关于”手动检查，或保留默认的每日静默检查。按数字比较稳定版版本号，校验 GitHub 发布页和通用版 ZIP 链接，无新增依赖，不发送遥测数据。安装仍由你操作。
- **切换与诊断。** 桌面工作区选取最近聚焦窗口时跳过原生全屏窗口，也不会把它们移到屏幕角落。切换空间后刷新当前入口。诊断报告增加全屏设置、数量及自动检查更新开关，不含窗口标题或 ID。

### v1.0.0 中文

- 初始配置提供九个工作区和一套快捷键。没有自定义配置时，内置引擎与使用指南（`⌘/`）共用同一套默认按键。已有绑定优先。
- 全新安装时侧键切换默认关闭，升级保留原设置。指针所在屏幕上有窗口的数字工作区不足两个时，前进和后退键交给当前应用。无需 Karabiner 或辅助脚本。
- 修复启用鼠标随窗口居中时，切换工作区导致指针跳到屏幕底角的问题。
- 拖动吸附在松手时重新判断指针位置和 Option 键状态。跨屏松手会取消吸附。隐藏工作区会保留撤销记录，切回后即可重试。
- 在**设置 → 状态检查**复制脱敏诊断报告。完整手册提供[简体中文](docs/manual.zh-CN.md)与[英文](docs/manual.md)版本。

### 早期版本

- **0.7.0** 加入内置鼠标侧键切换、快捷键冲突处理和交互式使用指南。
- **0.6.0** 加入拖动吸附、新窗口自动吸附和共用布局快捷键。
- **0.5.0** 整合菜单栏工作区、面板与统一主窗口。
- **0.4.0** 加入按工作区设置窗口行为及台前调度协同。
