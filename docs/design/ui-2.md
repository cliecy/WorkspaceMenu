WORKSPACEMENU UI 2.0: FINAL SPEC (revision 3)
Status (3.0.0): sections 0-6 describe the shipped UI and are kept up to date with each change. Sections 7-11 (app model, services, MenuAction map, feature map, file plan) are the original 2.0 build plan and are kept as a historical record; some names there (Density, NumberClick, setDensity, setWidth) no longer exist. Where this file and the "Menu bar budget" in AGENTS.md disagree, AGENTS.md wins.
Platform: macOS 14+, AppKit + SwiftUI, Swift 5 language mode.
Every user-facing string goes through tr(en, zh), and the EN and 中文 strings must mean the same thing.
Rev 3 supersedes rev 2. Rev-2 fixes are marked [R2]. The three rev-3 fixes are marked [R3]: explicit overrides, window-kind rules, and fallback-safe pinning.

====================================================================
0. PRINCIPLES (acceptance criteria)
====================================================================
P1 Two surfaces, one look.
- T0/T1 live in the menu bar Strip and its Panel, a SwiftUI popover-style NSPanel.
- T2/T3 live in ONE main Window.
- Removed:
  - the second NSWindow (ConfigSettingsWindow)
  - every NSAlert: Quit AeroSpace, Karabiner fix, and the first-launch engine choice
  - the standard About panel
  - TextEdit
  - any feedback() call that opens a window
- Allowed exits: System Settings (Accessibility, Displays), the user's default editor via 'Open in editor', and the AeroSpace guide link.
- The fatal 'Incomplete installation' NSAlert stays.

P2 Places and commands look different. Sidebar rows are places only. Commands live in headers, footers, ⋯ menus, the status bar, or inline.

P3 One commit model.
- Every change applies instantly, is reported in one feedback line, and offers Undo where possible.
- aerospace.toml edits auto-save through ConfigService: debounced, lossless, validated, backed up, then reloaded.
- There is no Save or Revert button anywhere.

P4 One feedback channel: FeedbackCenter.post.
- If the Panel is open, the message shows in the Panel's feedback row.
- Else, if the Window is key, it shows in the status bar.
- Else it shows in the Hud, without Undo.
- Nothing ever opens a window to show a message.

P5 No silent one-click change to persistent or global state.
- These use InlineConfirm: delete, reset, restore backup, editing karabiner.json, quitting AeroSpace, and taking a shortcut that belongs to another action.
- [R3] Any pin change that would drop or reorder an existing display entry uses InlineChoice.
- Every Stage Manager change caused by a user action is named in the feedback.

P6 One name per concept, identical in EN and 中文 (§1).
- 'Mode' (窗口行为) is never used for the AeroSpace binding mode. That one is called Keys / 按键.
- 'Float' never names a workspace mode.

P7 Mode, layout and workspace switching stay independent controls.

P8 Every action that has a global shortcut shows a KeyHint. Actions without one offer 'Set shortcut…' on hover.

P9 Keyboard:
- The Panel and the Window are fully navigable by keyboard.
- Every icon-only control has an accessibilityLabel equal to its tooltip.

P10 Names are shortened the same way on every surface of one kind:
- L.stripName (2 characters) in the Strip and the Panel's tiles, where every number has the same width.
- L.shortName (8 characters) in compact pills and the sidebar.
- L.mediumName (16 characters) in non-compact pills and the main window's tiles.
- Built-in displays show as "Built-in display" / "内建显示器" (DisplayInfo.label) where width is tight (sidebar, Inspector caption), with the full name in the tooltip. Other sidebar names wrap to two lines instead of truncating.

P11 [R3] An explicit choice is stored explicitly.
- Picking a mode or layout for a workspace stores that value, even when it equals the current default.
- Only 'Use default' and 'Reset' make a workspace follow the default again.

====================================================================
1. VOCABULARY (UI/Vocabulary.swift `enum L`; mode, layout and engine titles live on their types)
====================================================================
Concept: Window behaviour / 窗口行为.

WindowMode.title / shortTitle / summary / symbol:
- automatic
  - title: "Auto-tile" / "自动平铺"
  - shortTitle: "Auto" / "自动"
  - summary: "New windows fill the screen side by side automatically." / "新窗口自动并排铺满屏幕。"
  - symbol: square.grid.2x2.fill
- onDemand
  - title: "Arrange by layout" / "按布局排列"
  - shortTitle: "By layout" / "按布局"
  - summary: "Windows stay where you put them until you pick a layout." / "窗口保持原位，选择布局时才排列。"
  - symbol: rectangle.3.group
- native
  - title: "Manual" / "手动摆放"
  - shortTitle: "Manual" / "手动"
  - summary: "Ordinary macOS windows. Nothing is arranged for you." / "普通 macOS 窗口，不会自动排列。"
  - symbol: hand.point.up.left

Follow line:
- When the stored value is nil: "Follows the default (Auto-tile)" / "跟随默认（自动平铺）", with the link "Change default…" / "更改默认…".
- [R3] When a value is stored, even one equal to the default: "Set for this workspace" / "本工作区单独设置", with the link "Use default" / "改为跟随默认".

Per-window action (one state-aware pair):
- When the window is arranged, the button reads "Float this window" / "浮动此窗口".
- When it is not arranged, the button reads "Return this window to the layout" / "把此窗口放回布局".
- A state line "<App> · <state>" sits above the button:
  - tiled: "this window is tiled" / "此窗口正在平铺"
  - floating: "this window floats" / "此窗口浮动"
  - excluded: "this window is left out of layouts" / "此窗口不参与布局"
  - arranged: "this window joins layouts" / "此窗口参与布局"
- Disabled reasons:
  - Manual: "Manual workspaces don't arrange any window." / "手动摆放的工作区不会排列任何窗口。"
  - No window: "No window is focused" / "没有聚焦的窗口"
  - Unsupported: "This window can't be arranged" / "无法排列此窗口"

[R3] Make-it-permanent menu (shown while the window is floating or excluded): "Always do this…" / "以后总是这样…". Items:
- "Windows like this one" / "类似的窗口", with the caption "Title contains “Picture in Picture”" / "标题包含“Picture in Picture”". Disabled when the title is empty, with the tooltip "This window has no title to match" / "此窗口没有可匹配的标题".
- "Every <App> window" / "所有 <App> 窗口"
- "Edit in App rules…" / "在应用规则中编辑…"

Shape / 形状 (Auto-tile only; "Layout" / "布局" is kept for Arrange by layout):
- In Auto-tile the Inspector titles the thumbs row "Shape" / "形状". It offers five choices: the four shapes and "Config default" / "配置默认".
- Auto-tile shapes (LayoutSpec.tilingTitle and tilingSymbol):
  - h_tiles: "Side by side" / "左右并排" (rectangle.split.2x1)
  - v_tiles: "Stacked" / "上下堆叠" (rectangle.split.1x2)
  - h_accordion: "Focus, side by side" / "聚焦·左右" (rectangle.stack)
  - v_accordion: "Focus, stacked" / "聚焦·上下" (square.stack)
- Focus summary: "The focused window gets most of the space; the others show as thin edges." / "当前窗口占据大部分空间，其他窗口只露出边缘。"
- The Behaviour page's config-wide segment uses the same words without the direction: "Side by side" / "并排" | "Focus" / "聚焦". Under it, the hovered or chosen shape's description (never the mode summary).
Layout / 布局 (Arrange by layout):
- Cascade is drawn as offset, outlined, overlapping rectangles, so it never looks like Maximize all.
- Layouts for Arrange by layout: Columns 等宽分列, Rows 等高分行, Grid 网格, Main and stack 主窗口与堆叠, Main on top 主窗口在上, Centered main 居中主窗口, Maximize all 全部最大化, Cascade 层叠.

Names: L.shortName(name)
- Returns the whole name if name.count ≤ 8, otherwise the first 7 characters followed by "…".
- The full name always goes in the tooltip and the accessibility label.
- Used by the strip, WorkspacePill, tiles and the sidebar.
- Titles use the full name, truncated in the middle only when the width runs out.

Displays:
- Display / 显示器
- Keep on display / 固定到显示器
- Any display / 任意显示器
- Main display / 主显示器
- Secondary display / 副显示器, with the caption "Any display except the main one" / "除主显示器外的任一显示器"
- Built-in display / 内建显示器
- "<name> (not connected)" / "<name>（未连接）". A name that already ends in a bracket gets "<name> · not connected" / "<name> · 未连接".
- [R3] A workspace belongs to an unplugged display only when that display is its first choice (AppModel.firstChoice/kept(for:)): the first entry of its pin list, before any connected one. The workspaces card, the Panel note and the sidebar all use this rule. Their sentence: "Workspaces 1–5 prefer EV3895, then LG ULTRAFINE (2); now on Built-in Retina Display." / "工作区 1–5 首选 EV3895，其次 LG ULTRAFINE (2)；现在在 Built-in Retina Display 上。" (bare names, runs of numbers joined by L.nameList).
- On a connected display, a workspace that is there only as a fallback shows an arrow (arrow.turn.down.right) instead of the lock, with that sentence as its tooltip.
- In Chinese sentences a Latin display name is followed by a space before the next Chinese character (L.zhName).
- [R3] Order sentence: "Workspace chat opens on LG ULTRAFINE, then DELL U2723QE, then Main display." / "工作区 chat 依次在 LG ULTRAFINE、DELL U2723QE、主显示器上打开。"

Engine:
- EngineMode.title: integrated "Built-in tiling" / "内置平铺"; companion "Separate AeroSpace app" / "独立 AeroSpace 应用".
- L.pause(engine): "Pause tiling" / "暂停平铺". Companion: "Pause AeroSpace" / "暂停 AeroSpace".
- L.resume(engine): "Resume tiling" / "恢复平铺". Companion: "Resume AeroSpace" / "恢复 AeroSpace".

Keys:
- Chip: "Keys: service" / "按键：service".
- Explanation: "Your config's “service” key mode is active. Shortcuts behave differently until you leave it." / "配置中的“service”按键模式已启用，退出前快捷键行为不同。"

Status sentences (L.status):
- Online:
  - integrated: "WorkspaceMenu is on" / "WorkspaceMenu 已开启"
  - companion: "AeroSpace is on" / "AeroSpace 已开启"
- Paused: "Tiling is paused. Windows stay where they are." / "平铺已暂停，窗口保持原位。"
  - companion: "AeroSpace is paused. Windows stay where they are." / "AeroSpace 已暂停，窗口保持原位。"
- Connecting: "Connecting…" / "正在连接…"
- Problems:
  - accessibility, by its reason (`AccessProblem`):
    - notAllowed: "WorkspaceMenu needs Accessibility permission to move windows." / "WorkspaceMenu 需要辅助功能权限才能移动窗口。"
    - chosenApps (macOS 27.3): "Only the apps you chose are allowed. Tiling needs all of them." / "只允许了你选取的 App。平铺需要控制所有 App。"
    - replaced, the app's files were replaced while it runs: "WorkspaceMenu was updated while it was running. Restart it to go on tiling." / "WorkspaceMenu 在运行时被更新了。重新启动后，平铺会继续。"
  - aeroSpaceNotRunning: "AeroSpace isn't running." / "AeroSpace 未运行。"
  - aeroSpaceNotInstalled: "AeroSpace isn't installed." / "未安装 AeroSpace。"
  - cliMissing: "The aerospace command-line tool wasn't found. Install AeroSpace or set AEROSPACE_CLI to its full path." / "找不到 aerospace 命令行工具。请安装 AeroSpace，或将 AEROSPACE_CLI 设为其完整路径。"
  - cliFailed: "The aerospace command-line tool couldn't start. Check its path and permissions." / "aerospace 命令行工具无法启动，请检查路径和权限。"
  - unreadable: "Can't read workspaces right now." / "暂时无法读取工作区。"
- Retry caption: "Retrying in 8 s" / "8 秒后重试"

Storage badges (icon only in card headers, with the text as tooltip and accessibility label; full text only in the Inspector):
- "Saved by WorkspaceMenu" / "由 WorkspaceMenu 保存"
- "Saved in aerospace.toml" / "保存在 aerospace.toml"

Common:
- Undo / 撤销
- Cancel / 取消
- Go / 前往
- Done / 完成
- Details / 详细信息
- Learn why / 了解原因
- Open in editor / 在编辑器中打开
- Show in Finder / 在 Finder 中显示
- Reload config / 重新载入配置
- Open config file… / 打开配置文件…
- Settings / 设置
- Shortcuts… / 快捷键…
- Set shortcut… / 设置快捷键…
- Open WorkspaceMenu / 打开 WorkspaceMenu
- Quit WorkspaceMenu / 退出 WorkspaceMenu
- Quit / 退出
- About WorkspaceMenu / 关于 WorkspaceMenu
- Needs attention / 需要处理
- Empty / 空闲
- Workspace N / 工作区 N

Forbidden in default views:
- float as a mode name
- accordion
- root container
- force-assignment
- pattern/regex (allowed only under "More options")
- binding mode
- mpanda
- CLI (allowed only in Advanced)
- companion
- normalization

====================================================================
2. DESIGN SYSTEM (UI/DesignSystem.swift + UI/Components.swift)
====================================================================
2.1 Colour tokens
`enum DS` holds Color/NSColor pairs built with NSColor(name:dynamicProvider:) and appearance.bestMatch([.darkAqua,.aqua]). Values are light / dark.

| Token | Light | Dark |
|---|---|---|
| frame | #F5F5F5 | #0A0A0A |
| sidebar | #FAFAFA | #2A2A2A |
| card | #FFFFFF | #171717 |
| raised | #FFFFFF | #1F1F23 |
| muted | #F5F5F5 | #262626 |
| hover | #F0F0F0 | #FFFFFF0D |
| selected | #EBEBEB | #353535 |
| text | #0A0A0A | #FAFAFA |
| textMuted | #696969 | #ACACAC |
| textFaint (disabled only) | #A3A3A3 | #6B6B6B |
| hairline | #E5E5E5 | #FFFFFF12 |
| divider | #E5E5E5 | #FFFFFF24 |
| input | #E5E5E5 | #FFFFFF26 |
| primary | #171717 | #FAFAFA |
| onPrimary | #FFFFFF | #0A0A0A |

Status colours:
- ok #16A34A / #86EFAC
- warn #CA8A04 / #EAB308
- error #E40014 / #FF6568
- info #2563EB / #60A5FA
- statusTint(x) = x at 12% opacity

No other hues, gradients or per-display tints. App icons are the only full-colour elements.

2.2 Type (system font; SF Mono only for paths, raw patterns and the CLI)
- title: 15 semibold
- body: 13 regular
- bodyStrong: 13 medium
- caption: 11 regular, textMuted
- section: 11 semibold, textMuted, sentence case, tracking 0.2
- mono: 11
- number: 13 semibold, monospacedDigit
- tileNumber: 15 semibold

2.3 Metrics
- Spacing: 2/4/6/8/12/16/24. gutter = 6.
- Radii: card 10, control 8, pill 6, keyCap 4.
- Heights: windowHeader 36, row 32, pill 26, statusBar 24, cardHeader 24, segmented 26, panelRow 32.
- Widths: sidebar 220, inspector 300, panel 400.
- Window: default 980×640, minimum 760×500.
- Icons: SF Symbols at 13 in rows and 11 in captions, hierarchical style, textMuted unless selected.

2.4 Motion
- DS.Motion.quick = easeOut(0.15), for hover and press.
- DS.Motion.reveal = easeOut(0.18), for selection, the inspector and panel sections.
- Both are nil under Reduce Motion.
- Under Reduce Transparency the Panel uses a solid `raised` background instead of .popover.

2.5 Components (exact APIs; views use only these plus Text and Image)
- `DSCard(header:trailing:badge:content)`: card fill, radius 10, 1 px hairline border, optional 24 pt header.
- `enum StorageBadge { case app, config }`: caption plus a symbol (internaldrive / doc.text). DSCard headers show `badge.iconOnly` (the symbol, with the caption as tooltip and accessibility label); the Inspector, where both stores sit side by side, shows the full badge.
- `DSSection(_:trailing:content)`
- `DSRow(icon:title:subtitle:selected:trailing:action)`: 32 pt, inset 6, radius 8, hover and selected fills.
- `DSButton(_:symbol:kind:shortcut:action)`: kinds .primary, .secondary, .plain, .destructive. Height 26.
- `DSIconButton(symbol:help:action)`: 26×26. The help text is also the accessibilityLabel.
- `DSSegmented<T>(selection:options:[(T,String,String)], onHover:)`: muted track. The selected segment uses the card colour with a 1 px input stroke. ←/→ move the selection.
- `DSToggleRow(title:caption:isOn:)`
- `DSPickerRow(title:caption:content)`
- `WorkspacePill(name:state:.focused|.shown|.occupied|.empty, compact:)`
  - Height 26 (20 when compact), radius 6, label L.shortName.
  - focused: primary fill with onPrimary text.
  - shown: 1 px outline in the text colour.
  - occupied: text colour.
  - empty: textMuted with a hover fill, still clickable.
  - The tooltip shows the full name.
- `AppIconStack(icons:max:size:)`: icons overlap by 3 pt, then "+N".
- `LayoutThumb(kind:.tiling(String)|.spec(LayoutSpec), chosen:, enabled:, action)`
  - 44×28, using LayoutMath.slots(spec, count: 3) or a fixed tiling drawing.
  - chosen: 1.5 pt ring in the text colour plus a check.
  - The tooltip shows the title.
- `KeyHint(_:)`: mono 11 on muted, radius 4.
- `SetShortcutLink(key:)`: faint "Set shortcut…" / "设置快捷键…". Shown on hover or focus. Calls perform(.showWindow(.shortcuts, record: key)).
- `StatusDot(.ok|.warn|.error|.idle|.info)`: 6 pt.
- `StatusPill(text:symbol:status:action:)`: 20 pt, statusTint background.
- `InlineNotice(message:)`: icon, text, optional Undo, optional Details, optional follow-up buttons (at most 2).
- `InlineConfirm(confirmTitle:explanation:role:action:label)`
  - The first click replaces the label with the explanation plus Cancel and the confirm button.
  - It reverts after 6 s, or on Esc or Cancel.
- `InlineChoice(title:caption:options:[ChoiceOption], defaultIndex:)` with `struct ChoiceOption { title; detail: String?; role: .normal|.destructive; action }`
  - Lays out 2–4 options plus Cancel.
  - The option at defaultIndex is the primary button and receives Return.
  - Esc cancels. No timeout.
- `DSBanner(status:title:caption:primary:details:)`
- `DSEmptyState(symbol:title:message:primary:secondary:)`
- `Disclosure(id:title:content)`: default title "More options" / "更多选项". Open state persisted in AppStorage "workspaceMenu.disclosure.<id>".
- `DSSearchField(text:prompt:)`: 28 pt.

2.6 The Strip is drawn in AppKit with NSColor.labelColor, inside button.effectiveAppearance.performAsCurrentDrawingAppearance.

2.7 Hud
- Same API: show(_:symbol:failed:).
- .hudWindow material, radius 10, 15 pt symbol, 13 pt medium text. Failed messages use the DS warn tint.
- Shows for 1.6 s, then fades over 0.2 s. A text that needs more than one line at 640 pt wraps and shows for 6 s.
- Placed under the pointer at 12% of the screen height.
- Never shows Undo and never captures ⌘Z.

====================================================================
3. MENU BAR: STRIP + PANEL
====================================================================
The menu bar budget in AGENTS.md limits what the Strip and the Panel may hold.

3.1 STRIP (UI/MenuBarStrip.swift, `struct MenuBarStrip`)
API:
- `init(content:, appearance:, icons: [Int32: NSImage])`; `static func content(_ model:) -> StripContent`
- Properties: `image`, `targets: [(NSRect, StripTarget)]`, `tooltips`, `accessibilityItems`, `width`
- `static func measure(_ content: StripContent) -> CGFloat`
- `enum StripTarget: Equatable { case workspace(String), panel }`

Contents, left to right:
1. Key mode ≠ main: a capsule with a keyboard glyph and the mode name.
2. Display groups, in physical order (NSScreen frame.minX, then maxY descending). No logo and no display glyph.
   - Each workspace is one tab, radius 5, 3 pt apart: the number in a fixed 20 pt slot, label L.stripName (2 characters) in 11 pt monospacedDigit, shrunk to fit when two wide characters do not.
     - focused: the tab filled with labelColor 16%, the number bold
     - shown: the tab outlined with a 1 px stroke at 45%
     - occupied: plain, semibold
     - empty: hidden unless showEmpty is on, then drawn at 45%.
   - App icons: after the number, up to model.stripIcons (0–3, default 2, Settings → Menu bar) distinct apps by pid at 16 pt (the artwork without its transparent margin), each tucked 7 pt under the one before, with a 1.25 pt ring cut around every front icon. The app last focused on that workspace (model.recentApps, noted from the frontmost app after each snapshot, one pid per workspace, dropped when the app leaves) is first and on top. Then "+n" in 11 pt medium at 70% for the rest. No behaviour tag.
   - Groups are separated by a 1×12 divider at 25% with 6 pt of space on each side.
   - currentOnly: each display shows only its focused or shown workspace.
3. Condition:
   - paused or connecting: the whole strip at 45%
   - offline, or no Accessibility (integrated): an exclamationmark.triangle mark in DS warn after the last group
   - no workspace to show: a square.grid.2x2 symbol, so the strip stays clickable

Icon count and visibility
- Render the configured workspaces and app icons regardless of estimated width. Numbers only is an explicit user choice.
- If the status item may be hidden, show a tip in the main window about switching to Finder and dragging it toward the clock with Command. Visibility never changes the strip layout.

Tooltips:
- number: "Workspace 6 · Built-in Retina Display · Claude, Safari"
- warning mark and empty-strip symbol: the status sentence
- key chip: the Keys explanation

Accessibility:
- `final class StripElement: NSAccessibilityElement` (role button, label, frame, press).
- button.accessibilityLabel = "WorkspaceMenu, workspace 6 focused".

Clicks (nothing in the menu bar switches workspaces or moves focus; switching is for shortcuts and mouse buttons):
- Every click, left, right or ctrl, returns StripClick.togglePanel(select:). On a number it carries that name, so the Panel opens with it selected (PanelState.shown(select:)); no look, no go, no engine command.
- The Panel opens on the display under NSEvent.mouseLocation, under the clicked copy of the status item (PanelPlacement.place: the home button on its own screen, otherwise its estimated copy at the same offset from the clicked screen's top-right corner, otherwise under the pointer x), clamped to that screen.
- A mouse-down on another display's copy first hits the global outside-click monitor; a toggle within 0.5 s of that hide stays closed (MenuPanelController.closedByThisClick).
- Global shortcut key "panel" (unbound by default) and a mouse button set to open the panel: toggle the Panel on the display under NSEvent.mouseLocation, under that display's copy of the status item (PanelPlacement.place(pointer:)). Only without a pointer position (VoiceOver pressing the strip) does it open under the button on its own screen.

The debug status file is written only when "workspaceMenu.debugStatusFile" is true.

3.2 PANEL (UI/MenuPanel.swift `MenuPanelController`, UI/PanelView.swift)
Window:
- NSPanel subclass, styleMask [.borderless,.nonactivatingPanel], canBecomeKey, level .popUpMenu, collectionBehavior [.canJoinAllSpaces,.fullScreenAuxiliary,.transient].
- Radius 10, 1 px hairline, .popover material (`raised` under Reduce Transparency).
- Width 400. Height fits the content. No Menu anywhere in it.
- Placed 4 pt below the clicked status item copy (or the pointer), right-aligned to it, clamped to that screen; the height is cut to fit short screens.
- API: show(relativeTo:click:select:), hide(), toggle(relativeTo:click:select:), isVisible, onVisibilityChange.
- Closes on Esc, a mouse-down outside (global and local monitors), Return and the ⌘, action. Stays open after a look, a mode or layout change, a move or a pin.
- On show:
  - capture model.frontmostApp
  - Task { await model.refreshFocusedWindowState() } (also reads model.focusedRootLayout)
  - health.refresh(after: 0)
  - config.reloadIfChangedOnDisk()

Sections, top to bottom:

A. PROBLEM ROW (`PanelProblem.of(model)`, only when something needs the user; one DSBanner)
- Engine or permission (PanelBody ≠ normal): the sentence and the one action that helps (Open Accessibility Settings, or Restart WorkspaceMenu when its files were replaced; Try again now with the retry caption, Open AeroSpace, Get AeroSpace), plus Details where useful. The tiles are hidden.
- Paused: L.status(.paused) with L.resume.
- Otherwise the first model.attention check other than engine and accessibility, with its fix and Details, then "N more in Health" / "状态检查中还有 N 项".

B. MACOS FULLSCREEN (only when native fullscreen windows exist): FullscreenEscapeBar(inPanel: true). Several destinations are buttons, never a menu. Window rows offer Exit fullscreen only (macOS may bring the app to the front as it leaves fullscreen); Go would switch to that window's Space, so only the Workspaces page offers it.

C. OVERVIEW (`Overview`)
- Every connected display drawn where it really is (Overview.boxes): beside, above or below the others. Its width follows the real one but never drops below one chip, and its height is what its chips need. The Panel is 460 pt wide, up to 720 with several displays side by side (Overview.panelWidth). Displays without a frame stack below.
- Box: glyph, name, "· main"; chips in a grid whose column count follows the box width (chip min 96 pt).
- Chip (26 pt): L.stripName, up to 2 app icons at 14 pt, "+n", and a mode letter (A/L/M, 自/布/手), filled in DS.info when the workspace's stored mode differs from the default. Focused is filled with primary, shown on another display has a muted ring, selected a 2 pt info ring.
- Clicking a chip, a window card or navigating by keyboard calls PanelState.pick. It changes the selection in the panel only. No display changes workspace. The embedded engine skips move-mouse in automatic focus callbacks associated with a strip or panel click.
- Drag a chip (its name as text) onto a display box or one of its chips: AppModel.requestPanelPin, which puts that display first and keeps the others as fallbacks; it asks with PinChoiceView (Make first / Only) under the overview only when a current entry is not connected.
- Drag a window card (text "window:<id>", PanelDrag) onto a chip: .moveWindowById.
- No not-connected note here: the selected workspace's caption says which display it goes back to. One caption line explains click, drag window and drag workspace.
- Arrow keys, digits and letters select details. Return or Esc closes the panel.

D. SELECTED WORKSPACE (`WorkspaceDetail`; PanelState.selected, else the focused workspace; set from the strip click on every showing, else reset)
- Header: "Workspace N · display", a caption (current / showing without moving focus / not showing) . There is no Go button.
- Integrated only: DSSegmented Manual / Arrange by layout / Auto-tile (InspectorView.setMode), the follow line with Use default, and "Make it the default for all workspaces" (.setDefaultMode) when the mode differs from the default.
- Arrange by layout: LayoutThumb grid, 5 columns, at most two rows: built-in layouts, then custom ones, the last cell "Custom…" opens Layouts. Click applies (.applyLayout(id)) or, for a workspace that is not running, stores it.
- On the focused workspace: the DirectionToggle.
- Windows as cards (WindowCards; Workspace.windows from list-windows: id, app, pid, bundle id, title; titles stay in memory): click → selects its workspace, like a chip; it never focuses the window. Hover: Float (.toggleWindowFloating: `layout floating tiling --window-id`; only in Auto-tile, Manual and the separate app, via PanelWindowActions.canFloat. Arrange by layout keeps its left-out state per focused window, so floating there would focus the window and an on-focus-changed callback could move the pointer; the Panel never offers it there, and ⌥T floats the focused window) and Always here (AppModel.ruleForWindow, an app rule with action workspace N; hidden without a bundle id). The whole card drags the window. Up to four show without scrolling their list; all are reachable by scrolling. They keep their order while the Panel is open.
- Window pictures (WindowPictures; off by default): with Screen Recording allowed, each card shows a still of its window and takes its shape (WindowCardLayout). One picture per window per opening, in memory only, dropped on close. Until they are on or declined, the line "Show window pictures…" / "显示窗口画面…" unfolds the explanation and the only button here that may bring up the system prompt; without the permission it reads "Window pictures need Screen Recording…" / "窗口画面需要「录屏」权限…".

DirectionToggle ("▯ Side by side ⇆" / "▯ 左右排 ⇆"), ModeAction.flipOrientation, like ⌥\:
- Auto-tile: flips the root with LayoutSpec.flipped (h_tiles ⇄ v_tiles, h_accordion ⇄ v_accordion) through setTiling, which records undo, stores settings.tiling and calls workspaceMenuSetRootLayout. The engine then treats the orientation as the user's (TilingContainer.autoRootOrientation = nil), so 'auto' never turns it back on a monitor of the other shape.
- Arrange by layout: LayoutSpec.counterpart (directionPairs: columns ⇄ rows, main-left ⇄ main-top) arranged and stored as the workspace's layout [R3], the same place Next layout stores it. Grid and Centered main (LayoutSpec.mirroredKinds) keep their id and flip WorkspacePreference.layoutStacked; the stacked version mirrors the slots across the diagonal (Grid: ⌈√n⌉ rows filled column by column instead of ⌈√n⌉ columns filled row by row; Centered main: the others above and below). true and false are explicit picks; nil follows the display like the Follow screen default (side by side on landscape, stacked on portrait; directionFollowsScreen re-arranges it through workspaceMenuWorkspaceShapeChanged). ⇆ flips from what shows and stores true or false; undo restores the previous value, nil included; switching between Grid and Centered main keeps the stored value. Settings from 1.2.0 have no key and so follow the display; 1.2.0 ignores the key. Panel and Inspector thumbnails draw Grid and Centered main in the stored direction. Maximize all, Cascade and custom layouts show the button dimmed with "This layout has no direction" / "这个布局没有方向"; ⌥\ (arrange flip) returns an empty failed Outcome there, so nothing is announced, arranged, stored or recorded for undo.
- Manual: hidden. Paused: dimmed.
- Separate AeroSpace app: the bundled CLI runs `layout horizontal vertical` on the focused window's container.
- CLI: `arrange flip`.

E. FEEDBACK ROW (only while feedback.current is set): InlineNotice with Undo.

F. FOOTER (40 pt)
- Left: "Pause tiling" while online.
- Right: "Settings ⌘," and "Quit ⌘Q".
- Panel-local keys: ⌘, (comma), ⌘Q, ⌘Z (feedback.performUndo), Esc.

In the main window only: Auto-tile shapes and Auto-snap (Inspector, Window behaviour), the Keep on display list (Inspector, Displays), Always do this… (feedback follow-ups, App rules), reload and open config (Advanced, status bar ⋯), Quick guide and Shortcuts, updates and About (General, status bar ⋯), Quit AeroSpace (General). Don't arrange this window and Previous / Next / Arrange now stay on their shortcuts.

====================================================================
4. MAIN WINDOW (UI/Window/*)
====================================================================
4.1 Shell
- `MainWindowController` with an NSWindow subclass: titled, closable, miniaturizable, resizable, fullSizeContentView, transparent titlebar, title hidden.
- Size: 980×640 default, 760×500 minimum. Autosave "WorkspaceMenu.Main". isReleasedWhenClosed = false.
- Esc and ⌘W hide the window. show() activates the app, which stays accessory.
- API: show(page:select:record:), hide(), isKey, isVisible, onKeyChange.
- Layout: HStack of sidebar 220 | content DSCard | Inspector DSCard 300 (Workspaces pages only), with a 24 pt status bar below.
- The embedded engine never manages WorkspaceMenu's own windows (Vendor/AeroSpace/Sources/AppBundle/tree/MacApp.swift `if pid == myPid { return nil }`). Opening the window never re-tiles a workspace, and captureLayout never includes it. With a separate AeroSpace app, General offers a rule (§4.7).

4.2 SIDEBAR (places only)
- Search: "Search workspaces, apps, settings" / "搜索工作区、应用和设置" (⌘F). Settings synonyms:
  - gap 间距 spacing
  - accordion focus 手风琴 聚焦
  - monitor display 显示器
  - shortcut hotkey key 快捷键
  - float tile rule window title PiP 浮动 平铺 规则 画中画
  - manual 手动
- "Workspaces" / "工作区":
  - "All displays" / "所有显示器" with the occupied count.
  - Connected displays in physical order, each with its glyph, name and the shown pill.
  - Muted not-connected displays that have pins, labelled "Not connected" / "未连接".
- Divider.
- "Settings" / "设置":
  - General 通用 (gearshape)
  - Menu bar 菜单栏 (menubar.rectangle)
  - Window behaviour 窗口行为 (square.grid.2x2)
  - Displays 显示器 (display.2)
  - Layouts 布局 (rectangle.3.group)
  - App rules 应用规则 (list.bullet.rectangle)
  - Shortcuts 快捷键 (keyboard)
  - Health 状态检查 (heart.text.square, with a warn count pill)
  - Advanced 高级 (wrench.and.screwdriver)
- ↑/↓ move between rows. ⌘0 selects All displays.

4.3 CONTENT HEADER (36 pt)
- One title.
- Page commands on the right. On Workspaces pages:
  - "Show empty" / "显示空工作区" chip (AppStorage "workspaceMenu.window.showEmpty")
  - inspector toggle ⌥⌘I

4.4 STATUS BAR (24 pt)
Left to right:
- InlineNotice slot. A pending PinRequest from the Window shows here as an InlineChoice when it starts outside a card.
- StatusDot + "Built-in tiling · running" / "内置平铺 · 运行中". The suffix also reads paused, connecting or not connected. " · Keys: service" is appended when relevant.
- "· 3 of 12 workspaces in use · 2 displays" / "· 12 个工作区中 3 个在用 · 2 台显示器", joined to the engine line with " · ". Hidden below 900 pt.
- Issue pill "Needs attention: N" / "需要处理 N 项" → Health.
- "Stage Manager off" / "台前调度已关闭" pill → General.
- Pause/resume button.
- ⋯ menu: Reload config ⌘R, Open config file…, Show config in Finder, Shortcuts…, About WorkspaceMenu, Quit WorkspaceMenu ⌘Q.

4.5 PAGE: WORKSPACES
Title: "All displays" / "所有显示器", or the display name.

First-run setup card (shown when !onboarded): "Set up WorkspaceMenu" / "设置 WorkspaceMenu". Steps tick themselves off:
1. "Choose how windows start" / "选择起步方式". Manual → By layout → Auto. Start in Manual on fresh installs without a user config. When Manual is selected, show the other choices on request.
2. "Allow Accessibility" / "允许辅助功能". Companion caption: "Not needed with the separate AeroSpace app" / "使用独立 AeroSpace 应用时不需要".
3. "Try switching workspaces" / "试一试：切换工作区". Offer a switch and return button. Include the actual shortcuts if assigned.
The header shows progress. Incomplete setup offers Set up later. General and Quick guide always offer Open setup guide.
Once complete, show "Done" / "完成", plus an engine caption with "Change…" / "更改…".

Body:
- One DSCard per display. With 2 or more displays and width ≥ 600, cards sit side by side in physical order.
- Card header: glyph, name, " · built-in/portrait", " · 3 in use" / " · 3 个在用", and "Main display" on the main one.
- WorkspaceTile (88 pt):
  - pill
  - "Focused" / "当前" or "Showing" / "显示中"
  - lock.fill when the workspace is pinned to this display. Tooltip: the §1 order sentence, then "Drag it to another display to change that." / "拖到其他显示器即可更改。" A fallback shows arrow.turn.down.right instead (§1).
  - On hover (not on the focused one): a plain "Go" / "前往" button.
  - AppIconStack (5, 18 pt)
  - app names (2 lines)
  - behaviour caption, e.g. "Auto-tile · Side by side", or with "(default)" / "（默认）" when following
- Empty row of compact pills.
- Dashed cards for not-connected displays, listing the workspaces whose first choice they are (§1).
- Above the cards, a one-line legend: filled "Focused" / "当前", outlined "Showing on its display" / "在其显示器上显示中", "Double-click to go" / "双击前往". The sidebar's All displays count has the tooltip "3 in use" / "3 个在用".
- Sidebar icons: All displays square.grid.2x2; Window behaviour macwindow.on.rectangle.

Interactions:
- Click: select (opens the inspector).
- Double-click or Return: go to the workspace.
- Arrows: move the selection.
- Context menu: the same as the Panel's, plus "Reset workspace…" / "重置工作区…".

Drag and drop [R3: fallback-safe]:
- Tiles and pills are draggable(name). Display cards, not-connected cards and an "Any display" zone (shown while dragging) are drop targets.
- The target shows a 1.5 pt ring and "Keep workspace 3 on DELL U2723QE" / "将工作区 3 固定到 DELL U2723QE".
- On drop: model.requestPin(ws, choice).
  - Applied immediately (with Undo) when the workspace has no pin. A drop of a workspace with exactly one connected entry asks "Replace" / "替换" (default) or "Add as a fallback" / "添加为备选". Menu picks of a single connected entry still apply at once.
  - Otherwise it returns a PinRequest, shown as an InlineChoice anchored in the target card. Ask whenever there are 2 or more entries, or any current entry is not connected. Options:
    1. "Add as a fallback" / "添加为备选". Detail: "Keep LG ULTRAFINE first, then DELL U2723QE" / "仍优先 LG ULTRAFINE，其次 DELL U2723QE". Appends the pattern if absent. This is the default option when the current first entry is not connected.
    2. "Make DELL U2723QE the first choice" / "将 DELL U2723QE 设为首选". Detail: "Then LG ULTRAFINE" / "其次 LG ULTRAFINE". Moves or inserts it at index 0 and keeps the rest. Default otherwise.
    3. "Only DELL U2723QE" / "仅使用 DELL U2723QE" (destructive). Detail: "LG ULTRAFINE will no longer be used" / "将不再使用 LG ULTRAFINE".
    4. Cancel.
  - Dropping on the Any display zone with existing pins asks: "Remove all display pins" / "移除所有显示器固定" (destructive), or Cancel.
- Feedback after any pin change states the resulting order using the §1 sentence, with Undo.

Search: no-match state "Nothing matches “xyz”" / "没有匹配“xyz”的内容", with "Clear search" / "清除搜索".

States: offline, connecting, no Accessibility and companion-not-running look the same as in the Panel.

4.6 INSPECTOR (any selected workspace)
Header:
- Title: "Workspace 6".
- Caption, one of:
  - "On Built-in Retina Display · focused" / "在 Built-in Retina Display 上 · 当前"
  - "· showing" / "· 显示中"
  - "Not running · used when you go to it" / "未运行 · 前往时生效"
- Go (primary, Return) and close buttons.

Apps: one row per app, or "No apps yet. Go to this workspace and open one." / "还没有应用。前往该工作区并打开应用。"

Window behaviour (badge .app; integrated engine only):
- The Panel's segmented control, hover summary and follow line.
- [R3] Picking a mode stores it explicitly.
  - Running workspace: perform(.setMode).
  - Not running: model.setOverride(m, ws). Feedback: "Workspace 9 will use Manual" / "工作区 9 将使用手动摆放", with Undo.
- "Use default" → model.useDefault.

Layout (badge .app):
- Running: applies now. Not running: setPreferredLayout / setPreferredTiling (explicit), with the caption "Used when you go to this workspace." / "前往该工作区时使用。"
- Auto-tile adds a "Config default" / "配置默认" chip that calls setPreferredTiling(nil).
- By layout adds a "Default (Columns)" / "默认（等宽分列）" chip that calls setPreferredLayout(nil) [R3].
- The action row, as in the Panel.

Display (badge .config; both engines): DisplayPicker "Keep on display" / "固定到显示器".
- Options:
  - Any display
  - Main display
  - Secondary display
  - Built-in display
  - each connected display by name
  - each not-connected display "(not connected)"
  - "Several, in order…" / "按顺序尝试多个…"
- [R3] Single-option picks go through model.requestPin, so the same InlineChoice appears inline under the picker when needed.
- Connected displays are keyed by CGDirectDisplayID, titled with NSScreen.localizedName. macOS numbers identical models, e.g. "DELL U2723QE (1)".
- Numbered-name caption: "macOS numbers identical displays. The numbers can swap after replugging; add a fallback below if that happens." / "macOS 会为相同型号的显示器编号，重新插拔后编号可能互换；如有需要请在下方添加备选。"
- "Try in order" / "依次尝试" list:
  - rows with move up, move down and remove
  - an "Add display" / "添加显示器" menu
  - caption: the §1 order sentence
- More options › "Match text" / "匹配文字": mono fields, committed on Return. Caption: "Display names are matched without regard to case; this is a regular expression." / "按显示器名称匹配（不区分大小写），使用正则表达式。"
- Every change shows feedback with the order sentence and Undo. "Workspace 6 can open on any display" / "工作区 6 可在任意显示器上打开".
- A missing config is created on the first change. The feedback then adds " · created ~/.config/aerospace/aerospace.toml" / " · 已创建 ~/.config/aerospace/aerospace.toml".

Footer: InlineConfirm "Reset workspace 6" / "重置工作区 6".
- Explanation: "Clears its window behaviour, layout and display. It will follow the defaults." / "清除其窗口行为、布局和显示器设置，之后跟随默认。"
- Undo restores both.

4.7 PAGE: GENERAL / 通用
Cards in order: Language, startup and heads-up, Stage Manager, Tiling engine, About.

Language, startup and heads-up / 语言、启动与提示:
- "Language · 语言" / "语言 · Language": Follow system / 跟随系统 (default), English, 简体中文. "English" and "简体中文" never change with the interface language. Key "workspaceMenu.language" ("en", "zh-Hans"; missing means Follow system). Switching rebuilds the panel and main window at once and is reported with Undo.
- "Open WorkspaceMenu when you log in" / "登录时打开 WorkspaceMenu" (SMAppService.mainApp).
- "Show a heads-up for shortcut actions" / "使用快捷键时显示提示" (key "workspaceMenu.hud", default true).

Stage Manager compatibility / 台前调度兼容性
- Toggle: "Turn off Stage Manager while a workspace tiles" / "工作区平铺时关闭台前调度".
- Explain that only users who already use Stage Manager are affected.
- Show a reason only while WorkspaceMenu has suspended Stage Manager.
- Integrated only. Otherwise: "Only with built-in tiling" / "仅适用于内置平铺".

Tiling engine / 平铺引擎: a segmented control. The caption describes the hovered option, else the chosen one.
- Integrated caption: "WorkspaceMenu arranges windows itself. Everything is available, including window behaviour and layouts." / "由 WorkspaceMenu 自行排列窗口，所有功能都可使用，包括窗口行为和布局。"
- Companion caption: "Use your installed AeroSpace app. WorkspaceMenu shows your workspaces, edits your config and keeps workspace shortcuts. Not available: window behaviour, layouts, behaviour and layout shortcuts." / "使用已安装的 AeroSpace 应用，WorkspaceMenu 显示工作区、编辑配置，工作区快捷键照常可用。不可用：窗口行为、布局、行为与布局快捷键。"
- If the choice differs from the running engine: banner "Takes effect after a relaunch" / "重新启动后生效" with "Relaunch now" / "立即重新启动".
- If an external AeroSpace is running: the integrated option is disabled with "AeroSpace is running, so WorkspaceMenu works with it." / "AeroSpace 正在运行，WorkspaceMenu 将配合它使用。", and InlineConfirm "Quit AeroSpace" / "退出 AeroSpace".
- Companion only: the row "Keep AeroSpace from tiling WorkspaceMenu's window" / "让 AeroSpace 不平铺 WorkspaceMenu 窗口".
  - Button "Add rule" / "添加规则" → addRule(.make(.float, appId: Bundle.main.bundleIdentifier!), applyNow: true).
  - Afterwards it shows "Rule added" / "已添加规则" with a link to App rules.

About / 关于:
- 48 pt icon, "WorkspaceMenu", "Version X (build)".
- "Built on AeroSpace by Nikita Bobko." / "基于 Nikita Bobko 的 AeroSpace。"
- Documentation / 文档, Licenses / 许可证.

4.8 PAGE: MENU BAR / 菜单栏
- Live preview on a light (#F5F5F5) and a dark (#1F1F23) sample. It is display only: hovering a number shows its name, and clicking does nothing (StripPreview.action(for:) is nil).
- Show / 显示: "Show empty workspaces" / "显示空工作区" (disabled while the next one is on) and "Show only the current workspace" / "只显示当前工作区".
- App icons can be off or limited to 1, 2 or 3 per workspace. The preview scrolls horizontally when needed. Clicking a workspace opens its details without switching.
- No width, density, behaviour tag or click setting; their old UserDefaults keys are ignored.

4.9 PAGE: WINDOW BEHAVIOUR / 窗口行为
Card "Default for workspaces" / "工作区默认行为" (badge .app; integrated only, otherwise a banner and disabled controls):
- Segmented control → .setDefaultMode.
- [R3] Feedback: "Default is now Arrange by layout · affects 8 workspaces · 3 keep their own setting" / "默认已改为按布局排列 · 影响 8 个工作区 · 3 个保留单独设置", with Undo.
- Caption: "Workspaces that follow the default use this, including the current one if it follows. Workspaces you set yourself keep their setting." / "跟随默认的工作区（包括当前工作区，如果它跟随默认）都使用此项；你单独设置过的工作区保持不变。"
- List "Workspaces with their own setting" / "单独设置的工作区": rows such as "3 · Manual", including values equal to the default, each with a "Use default" button. Empty: "None" / "无".

Card "Default layout for Arrange by layout" / "按布局排列的默认布局" (badge .app): thumbs, each with its title underneath.

Card "Auto-tile in new workspaces" / "新工作区的自动平铺" (badge .config):
- Shape / 形状: "Side by side" / "并排" | "Focus" / "聚焦", with the hovered or chosen shape's description below.
- Direction / 方向: "Match display shape" / "随显示器方向" | "Left to right" / "从左到右" | "Top to bottom" / "从上到下".
- Unknown values found in the config appear as an extra option.

Card "Spacing" / "间距" (badge .config):
- "Between windows" / "窗口之间" and "At screen edges" / "屏幕边缘": slider 0–64 plus a field 0–200 pt. Commits on release or Return.
- If the config has mixed values: "Different per side or display" / "各边或各显示器不同", InlineConfirm "Use one value everywhere" / "统一为一个值", and "Edit in config file…" / "在配置文件中编辑…".

4.10 PAGE: DISPLAYS / 显示器
- A scaled map keyed by CGDirectDisplayID. Each display card shows its pinned workspaces with a lock and is a drop target with the §4.5 rules, using model.requestPin.
- An "Any display" tray that lists the unpinned workspaces (configured or running), so they can be dragged onto a display.
- Pills wrap with PillFlow and are sized to their content.
- A "Not connected" row of dashed cards. These are also drop targets, so a home display can be added as a fallback while at the lab.
- Arrangement banners with "Open Displays Settings" / "打开显示器设置".
- Table "Where each workspace opens" / "各工作区的显示器" (badge .config): one DisplayPicker per row; the picker takes the free width and its tooltip is the order sentence, which is also the row caption. The expanded "Try in order" box does not repeat it.
- More options › "Match rules" / "匹配规则".
- When no config exists: "Your first change creates ~/.config/aerospace/aerospace.toml from the built-in defaults." / "第一次更改时会以内置默认设置创建 ~/.config/aerospace/aerospace.toml。"

4.11 PAGE: LAYOUTS / 布局
Header command "Save current arrangement…" / "保存当前排列…":
- Enabled when the engine is integrated and the focused workspace runs onDemand with at least one window.
- Otherwise the instruction "Switch the current workspace to Arrange by layout first" / "请先把当前工作区切到按布局排列" shows once, inline next to the disabled button, with a "Switch workspace 6 to Arrange by layout" / "把工作区 6 切到按布局排列" button.
- Caption: "Captures the windows in workspace 6. WorkspaceMenu's own windows are never included." / "保存工作区 6 中的窗口排列，不包括 WorkspaceMenu 自身的窗口。"
- Clicking shows an inline name field with the default "Arrangement 1" / "排列 1", then Save → captureLayout, with Undo.

"Built-in" / "内置": a catalogue of layouts at full contrast, each titled. Clicking applies a layout only while the current workspace uses Arrange by layout. The column-layout preview shows a dashed placeholder while the widths field is empty or invalid.

"Your layouts" / "我的布局" (badge .app):
- Inline rename.
- "Used by 6, 9" / "使用中：6、9".
- InlineConfirm Delete: "Workspaces using it switch to Columns." / "使用它的工作区将改用等宽分列。" Undo re-adds it.

"New column layout" / "新建分栏布局":
- Name / 名称.
- "Column widths, e.g. 1:2:1" / "列宽比例，如 1:2:1", with a live preview.
- Validation: "Use 1–12 numbers separated by colons." / "用冒号分隔 1–12 个数字。"
- Add / 添加.

More options:
- "Edit layouts file…" / "编辑布局文件…".
- File-watch reload (0.3 s debounce) while visible, plus a Reload / 重新载入 button.
- Errors are localized.

Banners: broken file ("Your layouts file has an error. Fix it to change layouts here." / "布局文件有错误，修复后才能在此修改。") and companion mode.

4.12 PAGE: APP RULES / 应用规则 (badge .config; both engines)
Intro: "Rules run when a window opens, from top to bottom. A rule that matches stops the ones below it unless it says to keep checking." / "窗口打开时从上到下执行规则。匹配的规则会阻止下方规则，除非设置了继续检查。"

Rows are sentences:
- "When Steam opens → float (never arranged)" / "打开 Steam 时 → 浮动（不排列）"
- "→ tile" / "→ 平铺"
- "→ open on workspace 3" / "→ 在工作区 3 打开"
- With a title condition: ", title contains “Picture in Picture”" / "，标题包含“Picture in Picture”"
- Rules the editor cannot express: "Custom rule (edit in config file)" / "自定义规则（请在配置文件中编辑）", read-only, kept in place, shown with a mono summary.

Editable rows have:
- "Move up" / "上移"
- "Move down" / "下移"
- "Edit" / "编辑" (opens the inline form prefilled)
- InlineConfirm "Remove" / "移除"
All of these give feedback with Undo.

Shadow warning:
- Condition: rule E comes before rule R, E matches every window that R matches (no conditions, or the same app-id and no title), and E lacks check-further-callbacks.
- Message: "Never runs: “When Steam opens → tile” above catches these windows first." / "不会生效：上方的“打开 Steam 时 → 平铺”会先匹配这些窗口。"
- Button: "Move above it" / "移到它上面".

"Add rule" / "添加规则" form (inline):
- App: "Any app" / "任意应用" first (no if.app-id; a title is required), then running regular apps, or "Choose app…" / "选择应用…" (NSOpenPanel; reads the bundle id).
- [R3] Which windows / 哪些窗口 (visible, not under More options): segmented "All its windows" / "所有窗口" | "Only some windows" / "部分窗口".
  - "Only some windows" shows:
    - the field "Title contains" / "标题包含"
    - the menu "Pick from open windows" / "从已打开的窗口中选择", which lists that app's open window titles from model.openWindowTitles(appId:) and fills the field
  - Caption: "Matches anywhere in the title, ignoring case. For example, “picture” matches both “Picture in Picture” and “Picture-in-Picture”." / "不区分大小写，标题中任意位置包含即可匹配。例如“picture”可同时匹配“Picture in Picture”和“Picture-in-Picture”。"
- More options shows the TOML the rule is written as.
  - The text is regex-escaped and written as if.window-title-regex-substring.
- Action:
  - "Always float (never arranged)" / "总是浮动（不排列）"
  - "Always tile" / "总是平铺"
  - "Always open on workspace…" / "总是在工作区…打开"
- Toggle "Apply to open windows now" / "立即应用到已打开的窗口" (default on).
- Add / 添加.

On add:
- The rule is inserted before the first [[on-window-detected]].
  - Caption: "New rules go first so they take effect. Move them if you want an existing rule to win." / "新规则排在最前面以确保生效；如需让已有规则优先，可移动顺序。"
- applyRuleNow runs, through model.runCommand:
  - `list-windows --all --app-bundle-id <id> --format %{window-id}%{tab}%{window-title}`, filtered by the title text
  - then, per window: `layout floating --window-id N`, `layout tiling --window-id N`, or `move-node-to-workspace --window-id N <ws>`
- Feedback: "Added: When Safari opens, title contains “Picture in Picture” → float · applied to 1 open window" / "已添加：打开 Safari 且标题包含“Picture in Picture”时 → 浮动 · 已应用到 1 个打开的窗口".
- Undo removes the rule, with the message "Rule removed; open windows stay as they are" / "已移除规则，已打开的窗口保持不变".
- A missing config is created first, and the feedback adds " · created your settings file" / " · 已创建配置文件".

"Suggested" / "建议" section: model.floatedThisSession holds the last 3 apps, each with the title of the window that was toggled. Each entry has two buttons, "Windows like this one" and "Every <App> window".

Toggle follow-up [R3]:
- When toggleFloating returns .floated (Auto-tile) or .excluded (By layout), and the app has a bundle id, the feedback carries two follow-ups: "Windows like this one" and "Every <App> window".
  - Message: "Window is floating. Do this every time?" / "窗口已浮动。以后都这样？"
  - Shown for 10 s.
  - The follow-ups add the rule with applyNow false, because the current window is already done.
- The Panel's window card keeps "Always do this…" for as long as the state stays floating or excluded.

4.13 PAGE: SHORTCUTS / 快捷键
Group "Workspaces" / "工作区" (both engines; keys "workspace.go.<name>" and "workspace.move.<name>"):
- One row per workspace in config.workspaces, in workspaceOrder.
- Each row has two recorders: "Go to" / "切换到" and "Move window here" / "把窗口移到此处". When the config binds `workspace <name>` or `move-node-to-workspace <name>` and WorkspaceMenu has no shortcut for it, the cell shows that key read-only with "From config file" / "来自配置文件" and "Edit in config file…" instead of the recorder. Row title "Workspace 3" / "工作区 3" (L.shortName).
- go → .select(name). move → .moveWindow(to: name), which runs `move-node-to-workspace <name>` with feedback "Moved window to workspace 3" / "已把窗口移到工作区 3".
- "Fill ⌥1–⌥9" / "一键设为 ⌥1–⌥9" sets Go-to 1–9 to ⌥1…⌥9 where those are free, with Undo.

Built-in engine only:
- "Window behaviour" / "窗口行为": toggle, cycle, set ×3.
- "Layout" / "布局": previous, next, arrange now, undo.
- "Windows" / "窗口": "Float / Return to layout" / "浮动 / 放回布局".
- In companion mode these groups are replaced by a banner. The Workspaces group stays.

Group "WorkspaceMenu": "Open the panel" / "打开面板" (key "panel").

KeyRecorder:
- "Record" / "录制" → "Press keys…" / "请按键…".
- Hint: "Esc cancels · Delete clears · needs ⌘, ⌥ or ⌃ (or an F-key)" / "Esc 取消 · Delete 清除 · 需包含 ⌘、⌥ 或 ⌃（或 F 键）".
- Conflicts:
  - "⌥3 is used in your config file for workspace 3" / "⌥3 已在配置文件中用于 workspace 3" (or "Used by your config file" / "已被配置文件占用" when the binding can't be named)
  - "macOS or another app uses this" / "系统或其他应用已占用"
- Taking a combo from another action asks inline: "Move ⌥⇧T from Next layout?" / "把 ⌥⇧T 从“下一个布局”移过来？", with Move / 移过来 and Cancel.
- record:key focuses that recorder and starts recording.

"From your config file" / "来自配置文件" (badge .config): read-only translated rows, then "Edit in config file…". More options › "From Terminal" / "终端命令".

4.14 PAGE: HEALTH / 状态检查
Each row has a StatusDot, a title, a detail, at most one fix, and a Details disclosure. The page refreshes on appear, shows a spinner, and has "Check again" / "重新检查".
1. Accessibility permission / 辅助功能权限
   - ok: "Allowed" / "已允许"
   - error: "Not allowed. WorkspaceMenu can't move windows." / "未允许，WorkspaceMenu 无法移动窗口。" → Open Accessibility Settings
   - error, for one of the other reasons: its sentence (§1) → the same, or "Restart WorkspaceMenu" / "重新启动 WorkspaceMenu" when the files were replaced
   - After ten seconds without the permission: " If System Settings shows that it is allowed, restart WorkspaceMenu." / "如果系统设置里显示已经允许，请重新启动 WorkspaceMenu。", with a second button for that. macOS can go on saying no after it was allowed.
   - The name is the pane's in System Settings (`Permission.Pane`): it changed in macOS 27.0 and again in 27.3.
   - Apps that can't be moved / 无法移动的 App, a row of its own while macOS keeps apps from the engine. info: "macOS keeps the windows of <apps> from WorkspaceMenu." / "macOS 不让 WorkspaceMenu 控制 <App> 的窗口。" warn, when the app's files were replaced while it runs: the reason → "Restart WorkspaceMenu" / "重新启动 WorkspaceMenu"
2. Tiling engine / 平铺引擎
   - ok: "Running" / "运行中"
   - idle: "Paused" / "已暂停" → resume
   - error: the problem sentence → "Reconnect" / "重新连接"
3. Config file / 配置文件
   - ok: "Using <path>" / "正在使用 <路径>"
   - info missing (not an issue): "No config file. Built-in defaults are in use. One is created when you first change a setting that lives there." / "没有配置文件，正在使用内置默认设置。首次更改相关设置时会自动创建。" → "Create config file" / "创建配置文件"
   - error duplicate: "Two config files exist. Keep only one." / "存在两个配置文件，请只保留一个。" → Show in Finder
   - error broken: "Line 12: <message>" → Open in editor
   - warn changed: "The config file changed outside WorkspaceMenu." / "配置文件已在外部修改。" → "Load changes" / "载入更改"
4. Display arrangement / 显示器排列
   - warn: "Windows from other workspaces can peek out at the bottom of <display>." / "其他工作区的窗口可能会从 <display> 底部露出。" Detail: plain advice. Actions: Open Displays Settings and Learn why.
   - ok: "Every display has a free bottom corner" / "每台显示器都有空闲的底角"
5. Stage Manager / 台前调度: "Off while workspace 6 tiles" / "工作区 6 平铺时已关闭", or "Left alone (your system setting applies)" / "未干预（使用你的系统设置）" → Settings…
6. Mouse side buttons / 鼠标侧键
   - ok: "Switch workspaces through WorkspaceMenu" / "通过 WorkspaceMenu 切换工作区"
   - warn (only when karabiner.json has the side-button rule, otherwise info): "Switch macOS Spaces instead, because the Karabiner helper script isn't running" / "改为切换 macOS 桌面，因为 Karabiner 辅助脚本未运行", or "…because tiling is paused or not connected" / "…因为平铺已暂停或未连接"
   - info, when Karabiner is absent: "Optional: install Karabiner-Elements to switch workspaces with mouse side buttons." / "可选：安装 Karabiner-Elements 即可用鼠标侧键切换工作区。"
   - Details: mpanda_aero, the lock file, karabiner-sync.sh
7. karabiner.json: "karabiner.json can't be read." / "无法读取 karabiner.json。" → Open in editor
8. Devices
   - "Not recognised as a mouse, so side buttons use the fallback." / "未识别为鼠标，侧键使用备用方式。"
   - "Karabiner ignores this device, so its buttons skip every rule." / "Karabiner 未接管此设备，按键不会经过任何规则。" → InlineConfirm "Let Karabiner handle it" / "让 Karabiner 接管" ("Edits karabiner.json; a backup is kept." / "将修改 karabiner.json，并保留备份。")
   - Feedback: "Karabiner now handles MX Master · backup kept", with "Show backup" / "显示备份"
   - Details: vendor:product

4.15 PAGE: ADVANCED / 高级
Config file / 配置文件:
- Path in mono (~ for the home folder), with Open in editor, Show in Finder and Reload config.
- Caption: "WorkspaceMenu changes only the lines it needs and keeps your comments and formatting. It backs the file up before saving." / "只改动相关行，保留注释和格式；保存前自动备份。"
- Banners: missing ("Create config file"), duplicate, and changed outside ("Load changes").

Backups / 备份:
- "12 backups next to your config" / "配置旁有 12 个备份", with Show in Finder.
- Disclosure listing the newest 10, each with Restore / 恢复. InlineConfirm: "Replaces your config with this backup. The current file is backed up first." / "用此备份替换配置，当前文件会先备份。"
- InlineConfirm "Delete backups older than 30 days" / "删除 30 天前的备份" (moves them to the Trash).

Layouts file / 布局文件: path and Open in editor.

Command line / 命令行: reference.

Integrations / 集成: the side-button signal, the mpanda_menu variable and the companion menu-hide broadcast, explained in plain text.

Debug / 调试: "Write a status file for debugging" / "写入调试状态文件".

4.16 Window keyboard
- ⌘F search, ⌘0 All displays, ⌘, (comma) General, ⌥⌘I inspector, ⌘R reload, ⌘Z feedback.performUndo, ⌘W hide, ⌘Q quit.
- Return: Go, or the primary or default option of a pending InlineChoice.
- Esc steps back: cancel a pending choice, then close the inspector, then clear the search, then hide the window.
- Tab cycles sidebar → content → inspector.
- A hidden NSApp.mainMenu provides the app menu and an Edit menu (Undo → FeedbackCenter, Cut, Copy, Paste, Select All).

====================================================================
5. STATES MATRIX
====================================================================
- Connecting:
  - Strip: dimmed to 45%.
  - Panel and Window: the connecting empty state.
  - Status bar: "· connecting".
- Online: normal. A non-main key mode shows on the strip chip, the Panel pill and the status bar suffix.
- Paused:
  - Strip: dimmed to 45%.
  - Panel: Resume button and banner. Displays stays usable. This workspace is dimmed.
  - Window: the map is dimmed to 60% but stays selectable, and offline edits still work.
  - The feedback names the Stage Manager restore.
- Offline: a single-action empty state, mirrored in Health row 2. Strip: the warning mark.
- No Accessibility:
  - Strip: the warning mark.
  - Panel and Window: the empty state, plus setup step 1.
  - The 2 s poll reconnects and posts "Permission granted. Workspace switching is ready."
  - Lost while tiling runs: the same states at once. If it is still missing 2 s later, or as soon as a shortcut does nothing because of it: "macOS no longer lets WorkspaceMenu move windows. Allow it again before you quit: the windows of other workspaces wait at the edge of the screen." / "macOS 不再允许 WorkspaceMenu 移动窗口。请先重新授权再退出：其他工作区的窗口还停在屏幕边缘。" The other reasons have their own text. The first shortcut after that message says why it does nothing; later ones say nothing, as the menu bar shows it.
  - After ten seconds the Panel's caption, the Window's empty state, the guide and Health offer a restart.
- Companion online:
  - No tag in the strip. Panel D shows "needs built-in tiling · Switch…".
  - The Window behaviour and Layouts pages and the mode/layout shortcut groups show a banner with their controls disabled.
  - Still working: display pins, spacing, App rules (including apply-now), Workspaces shortcuts, the panel shortcut, config bindings, and the General self-rule.
- Companion, not running or not installed: as in §3.2.
- No focused workspace: the Panel D caption. No windows: a line saying so instead of the cards.
- Config:
  - Missing: controls stay enabled. The first change creates the file and says so. Health shows warn.
  - Duplicate or broken: config-backed controls are disabled with a link to the fix.
  - Changed outside: reload silently when nothing is pending. Otherwise rebase (reload, then replay once, else show an error).
  - Save failure: "Couldn't save the config: <reason>" / "无法保存配置：<原因>", with Details → Health.
- Pending PinRequest: shown in the surface where it started. It is cancelled when that surface closes. Nothing is written until the user picks an option.
- Also: layouts file broken, empty search, empty workspace, all empty ("No apps open on this display yet." / "这台显示器上还没有打开的应用。"), single display, unplugged display (dashed card, pins kept), light/dark (re-render on effectiveAppearance KVO), Reduce Motion and Reduce Transparency (§2.4).

====================================================================
6. FEEDBACK + UNDO (UI/Feedback.swift)
====================================================================
FeedbackCenter (@MainActor ObservableObject):
- Kind { info, success, warning, error }
- Surface { panel, window, none }
- Message { id, text, symbol, kind, undo, followUps: [(String, () -> Void)] (≤ 2), details: AppAction?, duration }
- post(_:symbol:kind:undo:followUps:details:duration:)
- performUndo() -> Bool, which posts "Undone" / "已撤销"
- clear(), the surface and hudEnabled closures, hovering

Routing:
- Surface none: Hud only, and only if hudEnabled is on or the kind is error. Undo and follow-ups are dropped.
- Otherwise the message stays 6 s, 8 s with Undo, or 10 s with follow-ups. Hover pauses the timer.

Undo recipes:
- setMode / cycle / toggle: prev = settings.workspaces[ws]?.mode, which may be nil. Undo = model.setOverrideLive(prev, ws): setOverride(prev), then trigger(.applyLayout(nil)) only if the workspace is running onDemand. [R3] Restoring nil returns the workspace to following the default.
- useDefault: Undo = setOverride(prev).
- applyLayout / next / previous: Undo = trigger(.undoLayout, ws).
- toggleFloating: Undo = toggle again.
- setOverride, setPreferredLayout, setPreferredTiling, setDefault, setDefaultLayout: restore the previous stored value, nil included.
- Config changes: ConfigService.change returns its undo. Pin changes restore the previous pattern list.
- Delete layout: addCustomLayout(entry).
- Reset: restore the WorkspacePreference and the assignment.
- Rules: remove the added rule, or restore the previous rule order.
- Shortcuts: restore the previous entries.

Stage Manager suffix: compare overriding before and after the render, then append " · Stage Manager turned off" / " · 已关闭台前调度" or " · Stage Manager restored" / " · 已恢复台前调度".

====================================================================
7. APP MODEL (UI/AppModel.swift)
====================================================================
```
enum Page: Hashable { case workspaces(display: String?), general, menuBar, behaviour, displays, layouts, rules, shortcuts, health, advanced }
enum NumberClick: String { case switchWorkspace, openPanel }
enum Problem: Equatable { case none, accessibility, aeroSpaceNotRunning, aeroSpaceNotInstalled, cliMissing, cliFailed, unreadable }
struct DisplayInfo: Identifiable, Hashable { let id: String /* "cg:<CGDirectDisplayID>" connected, "name:<pattern title>" otherwise */
  let screen: Int?; let name: String; let builtIn, portrait, main, connected: Bool; let frame: CGRect? }
// [R3] Pinning
struct PinRequest: Identifiable { let id = UUID(); let workspace: String; let target: MonitorChoice
  let current: [String] /*patterns*/; let options: [PinOption]; let defaultIndex: Int; let origin: PinOrigin }
enum PinOption { case addFallback, makeFirst, only, removeAll }
enum PinOrigin { case panel, window }
struct RuleDraft { var appId: String; var appName: String; var title: String?; var action: WindowRule.Action }
enum AppAction {
  case select(String), moveWindow(to: String), togglePause, reload, reconnect, quit, quitAeroSpace, relaunch
  case openConfigFile, revealConfigFile, createConfigFile, openAccessibilitySettings, openDisplaysSettings, launchAeroSpace
  case setEngine(EngineMode), setDensity(Density), setWidth(Int)
  case windowMode(ModeAction, workspace: String?), setDefaultMode(WindowMode)
  case enableDevice(InputDevice), openURL(URL)
  case showWindow(Page?, select: String? = nil, record: String? = nil), showPanel(PanelFocus?)
  case editRule(RuleDraft)   // [R3] opens App rules with the add form prefilled
  var modeKey: String?
}
@MainActor final class AppModel: ObservableObject {
  enum Connection { connecting, online, paused, offline }
  @Published engine, nextEngine, spaces, connection, problem, retryAt, keyMode = "main", focusMode, modeRevision, axTrusted
  @Published showEmpty ("workspaceMenu.strip.showEmpty", false), currentOnly ("workspaceMenu.strip.currentOnly", false),
    focusedRootLayout: String?,
    page, selection, inspectorVisible, onboarded ("workspaceMenu.onboarded"), frontmostApp: (name, bundleId?)?,
    focusedWindowState: FocusedWindowInfo?, recordingKey: String?, ruleDraft: RuleDraft? [R3],
    floatedThisSession: [(name: String, bundleId: String, title: String)] [R3], pinRequest: PinRequest? [R3]
  var icons, logo, modes: WindowModeController?, stageManager: StageManagerGuard?
  let config: ConfigService; let health: HealthModel; let feedback: FeedbackCenter
  var perform: (AppAction) -> Void
  var runCommand: ([String], @escaping (Data?) -> Void) -> Void
  // derived: connected, focused, displays, spaces(on:), display(of:), mode(of:), followsDefault(ws) (= stored mode == nil),
  //   pinnedPatterns(ws), orderSentence(ws), attention, issueCount, stageManagerReason, followingCount, overrideCount, filtered(...)
  // edits (feedback + Undo): setOverride (explicit), useDefault(ws) = setOverride(nil), setOverrideLive, setPreferredLayout, setPreferredTiling,
  //   setDefaultLayout, assign(ws, patterns:), requestPin(ws, choice, origin) -> Void (applies or sets pinRequest) [R3],
  //   resolvePin(_ option: PinOption?) [R3], reset, addRule(_:applyNow:), updateRule, moveRule(_:before:), removeRule,
  //   applyRuleNow(_:), openWindowTitles(appId:) async -> [String] [R3], setGap, setAutoTile, addWorkspaceBindings,
  //   setShortcut(key:shortcut:), refreshFocusedWindowState(), setShowEmpty, setShowModeTag, setNumberClick, setOnboarded
  func healthContext() -> HealthContext; func action(for: HealthFix) -> AppAction?
}
```

requestPin rule [R3]:
- Let `cur` be the current patterns. Let `p` be the target's pattern list; it has one entry unless the target is "Several…" or Any.
- Target Any display:
  - If `cur` is empty: do nothing.
  - If `cur` has 1 entry and that entry is connected: assign([]) immediately.
  - Otherwise: a PinRequest with options [removeAll].
- Otherwise:
  - If `cur` is empty, or `cur` has 1 entry that matches a connected display and differs from p: assign(p) immediately.
  - If `cur` already equals p: show the info message "Already kept there" / "已固定在此" and do nothing else.
  - Otherwise: a PinRequest with options [addFallback, makeFirst, only].
    - defaultIndex = addFallback if cur.first does not match any connected display, else makeFirst.
    - addFallback is omitted when p is already in `cur`.
- resolvePin(option), where nil means cancel:
  - addFallback: cur + p
  - makeFirst: p + (cur − p)
  - only: p
  - removeAll: []
  - It then calls assign with Undo, posts the order sentence, and sets pinRequest = nil.
- "Matches a connected display" is decided with the existing MonitorChoice.matches against the connected screen names.

openWindowTitles(appId:): runCommand(["list-windows","--all","--app-bundle-id",id,"--format","%{window-title}"]), split by line, deduplicated, empty titles dropped, at most 20.

Display ordering: NSScreen.screens sorted by frame.minX. builtIn comes from CGDisplayIsBuiltin(NSScreenNumber). main = NSScreen.screens.first.

====================================================================
8. SERVICES (verified against the code; new APIs)
====================================================================
8.1 ConfigService (replaces ConfigSettingsModel)
- State { loading, ready(URL), missing, duplicate([URL]), broken(URL, String) }
- Properties: config, choices, saving, changedOutside, backups, workspaces, configFile.
- load(), reloadIfChangedOnDisk(), refreshMonitors().
- change(edit, completion) -> undo: 0.6 s coalescing, then ConfigStore.save, then `reload-config --no-gui` if anything was written. A "changed on disk" error triggers a reload and one replay. Calls ensureConfig() first, and the completion reports `created`.
- ensureConfig() throws -> Bool.
- createConfigFile(): copies the Bundle "default-config.toml" to $XDG_CONFIG_HOME or ~/.config/aerospace/aerospace.toml. Never overwrites an existing file.
- restore(backup), trashBackups(olderThan:).

8.2 ConfigEditor.swift
- WindowRule:
  - Fields: id (header lineStart, −1 for new), appId, appName, title, commands, checkFurther, editable, action (.float / .tile / .workspace(String))?
  - `static make(_:appId:title:)`
  - Title: when a substring is given, it is regex-escaped (NSRegularExpression.escapedPattern) and written as if.window-title-regex-substring. When parsed back, a title is decoded only if the stored value un-escapes cleanly; otherwise the rule is not editable.
  - `shadowed(by:)`
- WorkspaceConfig.rules, WorkspaceConfig.bindings.
- TOMLDocument: arrayTables, appendArrayTable, insertArrayTable(_:entries:before:), removeArrayTable(startingAt:), moveArrayTable(startingAt:before:).
- apply diffs rules by identity and order. New bindings go through set(["mode","main","binding",key]). merging covers rules and bindings.
- ConfigStore.save:
  - returns Saved.written
  - 600 s backup throttle (injectable)
  - prunes to 20 backups via trashItem
  - static backups(for:)
- tr() on every TOMLEditError message.
- `extension Shortcut { init?(aerospace:) }`

8.3 Modes.swift
Vocabulary per §1, plus the Outcome messages:
- switchMode: "Workspace N now uses <title>" / "工作区 N 已改为<title>"
- native: "Manual workspaces are never arranged." / "手动摆放的工作区不会被排列。"
- automatic preset: "Auto-tile arranges windows already. Switch to Arrange by layout to use these layouts." / "自动平铺已在排列窗口。切到按布局排列后才能使用这些布局。"
- floating: "Window is floating and stays out of the layout" / "窗口已浮动，不参与布局" (floated, excluded), "Window is back in the layout" / "窗口已放回布局" (tiled, included), plus the §1 disabled sentences

[R3] Explicit storage (the semantics change):
- setOverride(mode, ws): stores `mode` as given. nil means follow the default. It no longer compares with defaultMode.
- switchMode(to:workspace:): stores `target`, so explicit picks via setMode, cycleMode, toggleAutomaticOnDemand and the CLI `window-mode` are all stored.
- setPreferredLayout(id, ws): stores `id` as given. nil means the default layout.
- setDefault and setDefaultLayout are unchanged. Workspaces with nil keep following the default.
- installModes is unchanged. settings.overrides now includes values equal to the default, which the engine treats as the same mode.
- WindowModeSettings decoding is unchanged, so old nil entries keep following the default.
- New helpers:
  - `func followsDefault(_ ws: String) -> Bool { settings.workspaces[ws]?.mode == nil }`
  - `func storedMode(_ ws: String) -> WindowMode?`
  - `var followingWorkspaces(known:) -> [String]`

Also new:
- captureLayout(name:workspace:) async throws -> String
- renameCustomLayout, addCustomLayout, customEntry, usage(of:), shortTitle, tilingSymbol

WindowEngine protocol: `func focusedWindowState() async -> FocusedWindowInfo` [R3], where:
- `struct FocusedWindowInfo: Equatable { var state: FocusedWindowState; var app: String?; var bundleId: String?; var title: String? }`
- `enum FocusedWindowState { case none, tiled, floating, excluded, arranged, unsupported }`

WindowModeController.focusedWindowState() returns .none when there is no engine.

ToggleFloating Outcome gains `toggled: WindowEngineFloatingToggle?`, so the integration can detect .floated and .excluded without parsing messages.

MenuAction.modeKey is deleted.

8.4 Vendor/AeroSpace/Sources/AppBundle/workspaceMenu/WindowModes.swift
Add:
- `public enum WorkspaceMenuFocusedWindowState: Sendable { case none, tiled, floating, excluded, arranged, unsupported }`
- `@MainActor public func workspaceMenuFocusedWindowState() async -> (state: WorkspaceMenuFocusedWindowState, app: String?, bundleId: String?, title: String?)`

It mirrors workspaceMenuToggleFocusedFloating without mutating:
- native → unsupported
- onDemand:
  - dialog, or not floating → unsupported
  - pinnedWindows contains it → excluded
  - otherwise → arranged
- automatic:
  - parent is a tilingContainer → tiled
  - parent is floatingWindowsContainer → floating
  - otherwise → unsupported

app, bundleId and title come from window.app.name, window.app.rawAppBundleId and `try? await window.title`.

Note: config `layout floating` rules also insert into pinnedWindows (file comment, line 34). So a float rule both floats in Auto-tile and keeps the window out of By-layout arrangements.

EngineBridge implements the new method.

8.5 HealthModel: unchanged from rev 2 (§4.14).
- HealthContext, HealthCheck
- HealthFix { openAccessibility, reconnect, resume, createConfig, revealConfigs([URL]), openConfig, loadConfigChanges, openDisplays, openGuide, openGeneral, enableDevice(InputDevice), openKarabinerConfig }
- HealthStatus
- enable(device)
- issueCount

8.6 Diagnostics.swift: plain MouseMode text plus `details`. Plain device messages. The KarabinerFix backup name gets a collision suffix.

8.7 Arrangement.swift: plain message and advice: "In Displays settings, move <neighbour> up by at least N pt, or move <display> so one bottom corner is free." / "在显示器设置中把 <neighbour> 至少上移 N pt，或移动 <display> 让一个底角空出来。"

8.8 Engine.swift:
- EngineMode.title.
- No first-launch NSAlert. Default to .integrated unless an external AeroSpace is running, and set onboarded = false.
- static relaunch().
- The fatal alert stays.

8.9 Hotkeys.swift:
- owner(of:)
- `var isEnabled: (String) -> Bool`, checked by registerAll
- In companion mode: enable only workspace.* and panel, set reserved from the config bindings, and call start() on ready.

====================================================================
9. MENUACTION → APPACTION
====================================================================
- select → select. Never hides the Window, and the Panel stays open. Failure: "Couldn't switch to workspace N" / "无法切换到工作区 N".
- toggle → togglePause.
  - Feedback: "Tiling paused" / "平铺已暂停" (plus the Stage Manager suffix) or "Tiling resumed" / "平铺已恢复".
  - Failure: "The tiling engine didn't respond" / "平铺引擎没有响应". Companion: "AeroSpace didn't respond".
- reload → reload. "Config reloaded" / "已重新载入配置", or "Couldn't reload the config" / "无法重新载入配置" with Details.
- edit → openConfigFile (default editor). If the file is missing, offers createConfigFile.
- launch → launchAeroSpace or openAccessibilitySettings.
- reconnect → reconnect, with "Connected" / "已连接".
- about → showWindow(.general).
- quit → quit.
- quitAeroSpace → inline confirm.
- configure → removed.
- style → setDensity. width → setWidth. engine → setEngine.
- grab → enableDevice.
- open → openURL.
- windowMode → windowMode, plus the §6 recipes. Stores explicitly [R3].
- defaultMode → setDefaultMode.
- modeSettings → showWindow(.behaviour).
- New actions: moveWindow, relaunch, createConfigFile, revealConfigFile, openDisplaysSettings, showPanel, editRule.

====================================================================
10. FEATURE MAP: see featureMap.
====================================================================
11. FILE PLAN
====================================================================
New files:
- WorkspaceMenu/UI/{DesignSystem, Components, Vocabulary, AppModel, Feedback, ConfigService, HealthModel, MenuBarStrip, MenuPanel, PanelView, Shared}.swift
- UI/Window/{MainWindow, Sidebar, StatusBar, WorkspacesPage, Inspector, SetupCard}.swift
- UI/Settings/{GeneralPage, MenuBarPage, BehaviourPage, DisplaysPage, DisplayPicker, DisplayDrop, LayoutsPage, RulesPage, ShortcutsPage, KeyRecorder, HealthPage, AdvancedPage}.swift

The integration unit deletes Overview.swift, ModesView.swift, Settings.swift, Strip.swift and DiagnosticsMenu.swift. tr and Density move to UI/Shared.swift.

scripts/test.sh compiles `$(find WorkspaceMenu -name '*.swift')`.
