import AppKit

// The panel's plain texts: the direction line's button says what the press does for every layout and stored
// state, the "all workspaces" actions have one name everywhere, the title says where the workspace is, and none of
// it is cut at the narrowest panel.

private func checkText(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/PanelTextTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testPanelTexts() {
    testDirectionButton()
    testAllWorkspaceNames()
    testTitleStatus()
    testNothingIsCut()
    AppLanguage.current = .english
    print("PASS: panel texts (direction button, all-workspace names, title, widths)")
}

/// The state the panel reads (`WindowModeController.directionState`), from a choice on a display.
private func state(_ choice: LayoutChoice, portrait: Bool) -> LayoutDirectionState {
    guard let stacked = choice.isStacked(portrait: portrait), let follows = choice.followsDisplay else { return .none }
    return follows ? .follows(stacked: stacked) : .fixed(stacked: stacked, likeDisplay: stacked == portrait)
}

private func testDirectionButton() {
    AppLanguage.current = .english
    let choices = [LayoutChoice(id: LayoutSpec.followScreen), LayoutChoice(id: "main-left"), LayoutChoice(id: "main-top"),
                   LayoutChoice(id: LayoutFamily.evenSplit), LayoutChoice(id: "columns"), LayoutChoice(id: "rows"),
                   LayoutChoice(id: "grid"), LayoutChoice(id: "grid", stacked: true), LayoutChoice(id: "grid", stacked: false),
                   LayoutChoice(id: "centered"), LayoutChoice(id: "centered", stacked: true),
                   LayoutChoice(id: "centered", stacked: false)]
    var seen: Set<String> = []
    for choice in choices {
        for portrait in [false, true] {
            let now = state(choice, portrait: portrait)
            guard let turned = choice.turned(portrait: portrait) else { checkText(false, "\(choice) turns"); continue }
            let after = state(turned, portrait: portrait)
            let label = L.flipButton(now)
            // The label must say what the press does.
            switch after {
            case .follows:
                checkText(label == "Follow the screen again", "\(choice) portrait \(portrait): \(now) → \(after), label \(label)")
            case .fixed(let stacked, _):
                checkText(label == (stacked ? "Change to stacked" : "Change to side by side"),
                          "\(choice) portrait \(portrait): \(now) → \(after), label \(label)")
            case .none:
                checkText(false, "\(choice) loses its direction")
            }
            seen.insert("\(now)")
        }
    }
    // Every state the line can show was met: following, fixed against the screen, fixed like the screen.
    checkText(seen.contains { $0.hasPrefix("follows") } && seen.contains { $0.contains("likeDisplay: true") }
              && seen.contains { $0.contains("likeDisplay: false") }, "All states covered: \(seen)")
    checkText(L.flipButton(.none).isEmpty, "No direction: no button text (the line is hidden)")
    for layout in ["maximize", "cascade"] {
        checkText(LayoutChoice(id: layout).turned(portrait: false) == nil, "\(layout) has no direction and no button")
    }
    AppLanguage.current = .chinese
    checkText(L.directionState(.follows(stacked: false)) == "左右排（随屏幕方向）"
              && L.flipButton(.follows(stacked: false)) == "改成上下排", "Chinese, following")
    checkText(L.directionState(.fixed(stacked: true, likeDisplay: false)) == "上下排（固定）"
              && L.flipButton(.fixed(stacked: true, likeDisplay: false)) == "改回跟随屏幕", "Chinese, fixed")
    checkText(L.flipButton(.fixed(stacked: false, likeDisplay: true)) == "改成上下排", "Chinese, fixed like the screen")
}

private func testAllWorkspaceNames() {
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        // The shortcut names and the messages use the panel's words after "All workspaces:".
        checkText(ModeAction.allKeepLayout(true).title == L.allWorkspacesLabel + " " + L.keepAll
                  || ModeAction.allKeepLayout(true).title == L.allWorkspacesLabel + L.keepAll, "\(language): keep all")
        checkText(ModeAction.allKeepLayout(false).title.hasSuffix(L.keepNone), "\(language): keep none")
        checkText(ModeAction.allLayout("columns", stacked: nil).title.hasSuffix(L.useLayoutForAll), "\(language): use this layout")
    }
    AppLanguage.current = .chinese
    checkText(L.keepAll == "都保持布局" && L.keepNone == "都不保持" && L.useLayoutForAll == "都用这个布局", "Chinese names")
}

private func testTitleStatus() {
    AppLanguage.current = .chinese
    func space(_ visible: Bool, _ focus: Bool) -> Workspace {
        Workspace(screen: 1, name: "1", visible: visible, focus: focus, display: "Built-in")
    }
    checkText(L.workspaceStatus(space(true, true)) == "当前", "Focused: 当前")
    checkText(L.workspaceStatus(space(true, false)) == "显示中", "Shown on another display")
    checkText(L.workspaceStatus(space(false, false)) == "未显示", "Hidden")
    checkText(L.goesBack(to: "Studio Display") == "接上 Studio Display 后自动回去", "Going back stays a line of its own")
    AppLanguage.current = .english
    checkText(L.panelHint == "Drag a window onto a workspace to move it · right-click for more", "English hint")
}

/// Widths at the narrowest panel (460 pt less the side padding), in both languages.
private func testNothingIsCut() {
    let room = DS.Width.panel - 2 * DS.Space.l
    func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        let caption = DS.NSFonts.caption
        checkText(width(L.panelHint, caption) <= room, "\(language): the hint line fits (\(width(L.panelHint, caption)))")
        for state in [LayoutDirectionState.follows(stacked: false), .follows(stacked: true),
                      .fixed(stacked: true, likeDisplay: false), .fixed(stacked: false, likeDisplay: true)] {
            // Icon, text, gap and the button.
            let line = 16 + width(L.directionState(state), caption) + DS.Space.s * 2 + width(L.flipButton(state), caption)
            checkText(line <= room, "\(language): the direction line fits: \(L.directionState(state)) \(L.flipButton(state)) (\(line))")
        }
        // The title keeps "Workspace 10 · … · current" whole; only the display name shortens.
        let fixed = width(L.workspace("10") + " ·  · " + L.workspaceStatus(Workspace(screen: 1, name: "10", visible: false, focus: false, display: "")), DS.NSFonts.title)
        checkText(fixed + 60 <= room, "\(language): the title leaves room for the display name (\(fixed))")
    }
}
