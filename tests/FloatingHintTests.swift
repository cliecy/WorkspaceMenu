import AppKit
import SwiftUI

// Floating windows in a workspace that keeps its layout: the card's mark (only windows a person floated), its
// right-click items and their commands, the line under the layouts and its button, and the message after a window
// floats or comes back.

private func checkFloating(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/FloatingHintTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testFloatingHint() {
    testWindowLayoutIsRead()
    testMarkAndButton()
    testCountAndReturnAll()
    testMessages()
    print("PASS: floating windows are marked, return to the layout, and are announced")
}

private func window(_ id: UInt64, floating: Bool = false, hand: Bool = false) -> Workspace.WindowEntry {
    Workspace.WindowEntry(id: id, app: "App \(id)", pid: Int32(id), bundleId: "test.\(id)", title: "W\(id)",
                          floating: floating, handFloated: hand)
}

private func testWindowLayoutIsRead() {
    let workspaces = #"[{"monitor-appkit-nsscreen-screens-id":1,"workspace":"4","workspace-is-visible":true,"workspace-is-focused":true,"monitor-name":"Built-in"}]"#
    let windows = #"""
    [{"workspace":"4","app-name":"Safari","app-pid":1,"window-id":11,"app-bundle-id":"com.apple.Safari","window-title":"YouTube","window-layout":"floating"},
     {"workspace":"4","app-name":"Ghostty","app-pid":2,"window-id":12,"app-bundle-id":"com.mitchellh.ghostty","window-title":"zsh","window-layout":"h_tiles"},
     {"workspace":"4","app-name":"Finder","app-pid":3,"window-id":13,"app-bundle-id":"com.apple.finder","window-title":"Copy","window-layout":"floating"}]
    """#
    let spaces = try! Workspace.parse(workspaces: Data(workspaces.utf8), windows: Data(windows.utf8))
    let entries = spaces[0].windows
    checkFloating(entries.map(\.floating) == [true, false, true], "window-layout floating is read: \(entries.map(\.floating))")
    // A snapshot without the field (an older separate AeroSpace) reads every window as tiled.
    let old = #"[{"workspace":"4","app-name":"Safari","app-pid":1,"window-id":11,"app-bundle-id":"x","window-title":"Y"}]"#
    checkFloating(try! Workspace.parse(workspaces: Data(workspaces.utf8), windows: Data(old.utf8))[0].windows[0].floating == false,
                  "No field: not floating")
    // The engine's hand-floated set marks only windows that float: YouTube was floated by a person, the Finder
    // copy dialog by AeroSpace, so only YouTube goes back with Return all.
    let marked = Workspace.markingHandFloated(spaces, [11, 12])
    checkFloating(marked[0].windows.map(\.handFloated) == [true, false, false], "Only floating windows are marked as a person's")
    checkFloating(marked[0].handFloatedWindows.map(\.id) == [11], "Return all takes YouTube only")
}

private func testMarkAndButton() {
    let floating = window(1, floating: true, hand: true), tiled = window(2), dialog = window(3, floating: true)
    checkFloating(WindowCardLabel.marksFloating(floating, keepsLayout: true), "A window a person floated is marked where the layout is kept")
    checkFloating(!WindowCardLabel.marksFloating(floating, keepsLayout: false), "…not where windows float anyway")
    checkFloating(!WindowCardLabel.marksFloating(tiled, keepsLayout: true), "A tiled window has no mark")
    checkFloating(!WindowCardLabel.marksFloating(dialog, keepsLayout: true), "A dialog or a rule float has no mark")
    let back = WindowCardLabel.floatingItem(floating), away = WindowCardLabel.floatingItem(tiled)
    checkFloating(back.title == L.returnToLayout && back.command == ["layout", "tiling", "--window-id", "1"],
                  "Return to layout runs layout tiling: \(back)")
    checkFloating(away.title == L.floatThisWindow && away.command == ["layout", "floating", "--window-id", "2"],
                  "Float this window runs layout floating: \(away)")
    checkFloating(WindowCardLabel.floatingItem(dialog).title == L.returnToLayout, "A dialog's menu can still return it")
    // The menu shows the bound key the way macOS draws menu shortcuts; named keys are left out.
    checkFloating(WindowCardLabel.menuShortcut("⌥T") == KeyboardShortcut("t", modifiers: .option), "⌥T in the menu")
    checkFloating(WindowCardLabel.menuShortcut("⌃⌥⇧M") == KeyboardShortcut("m", modifiers: [.control, .option, .shift]), "⌃⌥⇧M")
    checkFloating(WindowCardLabel.menuShortcut("T") == nil && WindowCardLabel.menuShortcut("⌥Space") == nil
                  && WindowCardLabel.menuShortcut(nil) == nil, "No modifier, a named key or no key: no menu shortcut")
    AppLanguage.current = .chinese
    checkFloating(L.floatThisWindow == "浮动这个窗口" && L.returnToLayout == "放回布局"
                  && L.alwaysOpenOn("QQ", workspace: "1") == "以后 QQ 都在工作区 1 打开", "Chinese menu items")
    AppLanguage.current = .english
    checkFloating(L.alwaysOpenOn("QQ", workspace: "1") == "Always open QQ on workspace 1", "English rule item")
    checkFloating(!(back.command.contains("floating") && back.command.contains("tiling"))
                  && !(away.command.contains("floating") && away.command.contains("tiling")), "Never the toggle")
    // The mark keeps its full width on the smallest card, with or without pictures, in both languages: on the
    // picture of a card with the name below (as wide as the card), or in the text column of a card beside it.
    for language in [AppLanguage.english, .chinese] {
        AppLanguage.current = language
        let mark = FloatingMark.width()
        checkFloating(mark + 8 <= WindowCardLayout.minCard, "\(language): the mark (\(mark) pt) fits a \(WindowCardLayout.minCard) pt picture")
        checkFloating(mark + 4 <= WindowCardLayout.text, "\(language): the mark fits the text column (\(WindowCardLayout.text) pt)")
        // Every card layout the Panel can make, with and without pictures, at every width.
        for width in [CGFloat(460), 570, 720] {
            for count in 1...9 {
                for shapes in [nil, Array(repeating: CGFloat(1.6), count: count)] {
                    guard let layout = WindowCardLayout.options(count: count, shapes: shapes, width: width).first else { continue }
                    for row in layout.rows {
                        for card in row.cards {
                            let room = row.beside ? card.width - card.stage.width - 8 : card.stage.width - 8
                            checkFloating(mark <= room, "\(language): mark fits \(count) windows at \(width) (room \(room))")
                        }
                    }
                }
            }
        }
    }
    AppLanguage.current = .english
    checkFloating(L.floatingMark == "Floating", "English mark")
}

private func testCountAndReturnAll() {
    var space = Workspace(screen: 1, name: "4", visible: true, focus: true, display: "Built-in")
    space.windows = [window(1, floating: true, hand: true), window(2), window(3, floating: true), window(4, floating: true, hand: true)]
    let two = FloatingLine.windows(space, keepsLayout: true)
    checkFloating(two.map(\.id) == [1, 4], "Two windows a person floated; the dialog is not counted")
    checkFloating(FloatingLine.windows(space, keepsLayout: false).isEmpty, "No line where windows float anyway")
    AppLanguage.current = .chinese
    checkFloating(FloatingLine.text(two) == ("2 个窗口在浮动", "全部放回"), "Several: a number and Return all: \(FloatingLine.text(two))")
    let youTube = Workspace.WindowEntry(id: 5, app: "YouTube", pid: 5, bundleId: "test.5", title: "Home",
                                        floating: true, handFloated: true)
    checkFloating(FloatingLine.text([youTube]) == ("YouTube 在浮动", "放回"), "One: its name and Return: \(FloatingLine.text([youTube]))")
    AppLanguage.current = .english
    checkFloating(FloatingLine.text(two) == ("2 windows are floating", "Return all")
                  && FloatingLine.text([youTube]) == ("YouTube is floating", "Return"), "English line")
    space.windows = [window(2), window(3, floating: true)]
    checkFloating(FloatingLine.windows(space, keepsLayout: true).isEmpty, "No line when only a dialog or a rule floats")
}

@MainActor
private func testMessages() {
    let suite = "WorkspaceMenu.floating.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let feedback = FeedbackCenter()
    feedback.surface = { .none }
    var hud: [String] = []
    var keys: [FeedbackCenter.KeyAction?] = []
    feedback.hud = { text, _, _ in hud.append(text) }
    feedback.hudWithKey = { text, _, _, key, _ in hud.append(text); keys.append(key) }
    feedback.hudEnabled = { true }
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: feedback, defaults: defaults)
    AppLanguage.current = .chinese
    let key = model.effectiveShortcutDisplay(for: .toggleFloating)
    model.windowFloatingChanged(11, app: "YouTube", floating: true, focused: true)
    checkFloating(hud.last == "YouTube 已浮动", "Floating is announced in a few words, no joined sentence: \(hud)")
    checkFloating(keys.last == key.map { FeedbackCenter.KeyAction(key: $0, label: "放回") }, "…then the key cap and 放回: \(keys)")
    model.windowFloatingChanged(11, app: "YouTube", floating: false, focused: false)
    checkFloating(hud.last == "YouTube 已放回布局", "Returned, without a key for a window that isn't focused: \(hud)")
    let returned = model.floatingMessage(app: "YouTube", floating: false, key: "⌥T")
    checkFloating(returned.text == "YouTube 已放回布局" && returned.key == FeedbackCenter.KeyAction(key: "⌥T", label: "浮动"),
                  "Returned: the key floats it again: \(returned)")
    checkFloating(model.floatingMessage(app: "YouTube", floating: false, key: nil).key == nil, "No key bound or not focused: no key cap")
    AppLanguage.current = .english
    let floated = model.floatingMessage(app: "YouTube", floating: true, key: "⌥T")
    checkFloating(floated.text == "YouTube is floating" && floated.key?.label == "Return", "English: \(floated)")
    // Other messages still go to the plain heads-up.
    let plain = hud.count, rich = keys.count
    feedback.post("Something else", kind: .info)
    checkFloating(hud.count == plain + 1 && keys.count == rich, "Other messages still use the plain heads-up")
    // The app's own toggle and app rules say nothing through this path.
    let before = hud.count
    model.quietFloatingAll += 1
    model.windowFloatingChanged(11, app: "YouTube", floating: true, focused: true)
    model.quietFloatingAll -= 1
    model.quietFloating = [12]
    model.windowFloatingChanged(12, app: "Finder", floating: true, focused: false)
    checkFloating(hud.count == before, "Quiet while the app moves windows itself")
    // The Hud setting turns these messages off.
    feedback.hudEnabled = { false }
    model.quietFloating = []
    model.windowFloatingChanged(13, app: "Notes", floating: true, focused: false)
    checkFloating(hud.count == before, "The Hud setting is respected")
}
