import AppKit
import SwiftUI

// Renders the menu bar strip and panel to PNG files from mock workspaces, for PR screenshots.
// scripts/render-panel.sh compiles this with the app's sources and `-D TESTING`, like the host tests.
//
// It never starts the app, the engine or the `aerospace` CLI: there is no MenuController and no status item,
// the app may not activate, and every window stays off screen and is never ordered in. Settings go to a
// throwaway UserDefaults suite that is removed afterwards.
//
// Usage: render-panel render <outdir>
//        render-panel pair <before.png> <after.png> <out.png>
//
// Keep this file to APIs that older checkouts have too: `--base` compiles it against the base ref's sources.

let arguments = CommandLine.arguments
NSApplication.shared.setActivationPolicy(.prohibited)

// MARK: - Mock workspaces

struct MockApp {
    let name: String
    let bundleId: String
    let path: String
    let pid: Int32
}

let mockApps = [
    MockApp(name: "Safari", bundleId: "com.apple.Safari", path: "/Applications/Safari.app", pid: 101),
    MockApp(name: "Terminal", bundleId: "com.apple.Terminal", path: "/System/Applications/Utilities/Terminal.app", pid: 102),
    MockApp(name: "Notes", bundleId: "com.apple.Notes", path: "/System/Applications/Notes.app", pid: 103),
    MockApp(name: "Mail", bundleId: "com.apple.mail", path: "/System/Applications/Mail.app", pid: 104),
    MockApp(name: "Music", bundleId: "com.apple.Music", path: "/System/Applications/Music.app", pid: 105),
]

func window(_ id: UInt64, _ app: Int, _ title: String) -> Workspace.WindowEntry {
    let app = mockApps[app]
    return Workspace.WindowEntry(id: id, app: app.name, pid: app.pid, bundleId: app.bundleId, title: title)
}

func workspace(_ name: String, screen: Int = 1, visible: Bool = false, focus: Bool = false,
               display: String, _ windows: [Workspace.WindowEntry]) -> Workspace {
    var space = Workspace(screen: screen, name: name, visible: visible, focus: focus, display: display)
    space.windows = windows
    space.apps = windows.map(\.app)
    space.pids = windows.map(\.pid)
    return space
}

let builtIn = "Built-in Retina Display", external = "Studio Display"

let mockSpaces = [
    workspace("1", visible: true, focus: true, display: builtIn,
              [window(1, 0, "Apple"), window(2, 1, "zsh — 80×24"), window(3, 2, "Shopping list")]),
    workspace("2", display: builtIn, [window(4, 3, "Inbox"), window(5, 0, "GitHub")]),
    workspace("3", display: builtIn, [window(6, 4, "Music")]),
    workspace("4", display: builtIn, []),
    workspace("5", screen: 2, visible: true, display: external, [window(7, 1, "make test")]),
]

/// Fixed displays, so the overview never shows the machine's own monitors.
let mockScreens = [
    ScreenSnapshot(number: 1, index: 0, name: builtIn, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), builtIn: true),
    ScreenSnapshot(number: 2, index: 1, name: external, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), builtIn: false),
]

/// Settings as 1.3.8 writes them with one state per workspace: 1 keeps Follow screen, 2 keeps Maximize all,
/// 3 doesn't keep its layout and arranges Columns.
let unifiedSettings = #"{"defaultMode":"automatic","defaultLayout":"follow-screen","version":3,"newWorkspaceKeepLayout":true,"newWorkspaceLayout":"follow-screen","defaultKeepLayout":true,"workspaces":{"1":{"mode":"automatic","keepLayout":true,"layout":"follow-screen","freeTiling":false},"2":{"mode":"automatic","keepLayout":true,"layout":"maximize","freeTiling":false},"3":{"mode":"on-demand","keepLayout":false,"layout":"columns","freeTiling":false,"autoSnap":false}}}"#

/// Made-up windows for the selected workspace when a scenario asks for a number of them.
let titles = ["Notes from Monday", "Project plan", "zsh — 80×24", "Inbox", "Weekend playlist", "Recipes", "Reading list", "Budget"]
func windows(_ count: Int) -> [Workspace.WindowEntry] {
    (0..<count).map { window(UInt64(100 + $0), $0 % mockApps.count, titles[$0 % titles.count]) }
}

/// Window behaviour settings (version 2): workspace 1 Auto-tile, 2 Arrange by layout (Rows), 3 Manual.
let mockSettings = #"{"defaultMode":"automatic","defaultLayout":"main-left","version":2,"autoSnap":true,"dragSnap":true,"workspaces":{"1":{"mode":"automatic"},"2":{"mode":"on-demand","layout":"rows"},"3":{"mode":"native"}}}"#

// MARK: - Scenarios

struct Scenario {
    let name: String
    let dark: Bool
    let unified: Bool
    /// The workspace selected in the panel; nil shows the focused one.
    let selected: String?
    var width: CGFloat = DS.Width.panel
    var chinese = false
    /// Replaces the selected (or focused) workspace's windows with this many made-up ones.
    var windowCount: Int? = nil
    /// Starts from `unifiedSettings` (version 3, one state per workspace) instead of `mockSettings`.
    var perWorkspace = false
    /// The first window of the selected workspace is maximized and covers the others.
    var maximized = false
    /// Workspace 1 scrolls. Older checkouts don't know the key and show its layout before.
    var scrolling = false
    /// A window of the selected workspace is dragged over this workspace. Older checkouts show the panel without the drag.
    var draggedOver: String? = nil
}

let scenarios: [Scenario] = [
    Scenario(name: "autotile-light", dark: false, unified: false, selected: nil),
    Scenario(name: "layout-light", dark: false, unified: false, selected: "2"),
    Scenario(name: "manual-light", dark: false, unified: false, selected: "3"),
    Scenario(name: "autotile-dark", dark: true, unified: false, selected: nil),
    // The hidden unified window mode flag (workspaceMenu.unifiedMode); ignored by checkouts without it.
    Scenario(name: "unified-autotile-light", dark: false, unified: true, selected: nil),
    Scenario(name: "unified-layout-light", dark: false, unified: true, selected: "2"),
    // Keep layout as 1.3.8 stores it: the layout list, and how the Panel fills its width.
    Scenario(name: "keep-3-windows", dark: false, unified: true, selected: nil, perWorkspace: true),
    Scenario(name: "keep-3-windows-zh", dark: false, unified: true, selected: nil, chinese: true, perWorkspace: true),
    Scenario(name: "keep-more-in-use", dark: false, unified: true, selected: "2", perWorkspace: true),
    Scenario(name: "keep-off-columns-zh", dark: false, unified: true, selected: "3", chinese: true, perWorkspace: true),
    Scenario(name: "keep-1-window", dark: false, unified: true, selected: nil, windowCount: 1, perWorkspace: true),
    Scenario(name: "keep-2-windows", dark: false, unified: true, selected: nil, windowCount: 2, perWorkspace: true),
    Scenario(name: "keep-5-windows", dark: false, unified: true, selected: nil, windowCount: 5, perWorkspace: true),
    Scenario(name: "keep-maximized", dark: false, unified: true, selected: nil, windowCount: 3, perWorkspace: true, maximized: true),
    Scenario(name: "keep-maximized-zh", dark: false, unified: true, selected: nil, chinese: true, windowCount: 3, perWorkspace: true, maximized: true),
    Scenario(name: "keep-empty", dark: false, unified: true, selected: "4", perWorkspace: true),
    Scenario(name: "keep-570", dark: false, unified: true, selected: nil, width: 570, perWorkspace: true),
    Scenario(name: "keep-720", dark: false, unified: true, selected: nil, width: 720, windowCount: 5, perWorkspace: true),
    Scenario(name: "keep-scrolling", dark: false, unified: true, selected: nil, windowCount: 5, perWorkspace: true, scrolling: true),
    Scenario(name: "keep-scrolling-zh-dark", dark: true, unified: true, selected: nil, chinese: true, windowCount: 5, perWorkspace: true, scrolling: true),
    Scenario(name: "keep-drag", dark: false, unified: true, selected: "2", perWorkspace: true, draggedOver: "3"),
    Scenario(name: "keep-drag-zh-dark", dark: true, unified: true, selected: "2", chinese: true, perWorkspace: true, draggedOver: "3"),
    Scenario(name: "keep-720-dark", dark: true, unified: true, selected: nil, width: 720, windowCount: 2, perWorkspace: true),
]

@MainActor
func makeModel(_ scenario: Scenario, defaults: UserDefaults, folder: URL) -> AppModel {
    let settings = scenario.perWorkspace ? unifiedSettings : mockSettings
    let scrolls = settings.replacingOccurrences(of: #""1":{"#, with: #""1":{"scrolling":true,"#)
    defaults.set(Data((scenario.scrolling ? scrolls : settings).utf8), forKey: "workspaceMenu.windowModes")
    defaults.set(scenario.unified, forKey: "workspaceMenu.unifiedMode")
    defaults.set(scenario.chinese ? "zh-Hans" : "en", forKey: "workspaceMenu.language")
    AppLanguage.current = scenario.chinese ? .chinese : .english
    defaults.set(2, forKey: "workspaceMenu.strip.icons")
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: defaults)
    model.engine = .integrated
    model.connection = .online
    model.axTrusted = true
    model.modes = WindowModeController(defaults: defaults, layoutsFile: folder.appendingPathComponent("layouts.json"))
    for app in mockApps { model.icons[app.pid] = NSWorkspace.shared.icon(forFile: app.path) }
    model.screens = { mockScreens }
    var spaces = mockSpaces
    if let count = scenario.windowCount, let index = spaces.firstIndex(where: { $0.name == (scenario.selected ?? "1") }) {
        spaces[index].windows = windows(count)
        spaces[index].apps = spaces[index].windows.map(\.app)
        spaces[index].pids = spaces[index].windows.map(\.pid)
    }
    #if WINDOWS_ASIDE
    if scenario.scrolling, let index = spaces.firstIndex(where: { $0.name == (scenario.selected ?? "1") }) {
        spaces[index].aside = WindowsAside(left: 1, right: 2)
    }
    #endif
    #if MAXIMIZED_HINT
    if scenario.maximized, let index = spaces.firstIndex(where: { $0.name == (scenario.selected ?? "1") }) {
        let window = spaces[index].windows[0]
        spaces[index].maximized = MaximizedWindow(id: window.id, app: window.app, covered: spaces[index].windows.count - 1, focused: true)
    }
    #endif
    model.spaces = spaces
    return model
}

func writePNG(_ rep: NSBitmapImageRep, _ url: URL) {
    guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
    do { try data.write(to: url) } catch { fatalError("cannot write \(url.path): \(error)") }
    print("wrote \(url.path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
}

/// SwiftUI's ImageRenderer leaves native controls (switches, scroll views) blank, so the panel is drawn by AppKit
/// from a hosting view in a borderless window that is never ordered in.
@MainActor
func renderPanel(_ model: AppModel, _ scenario: Scenario, to url: URL) {
    let state = PanelState()
    state.selected = scenario.selected
    state.width = scenario.width
    #if DROP_CHIP
    state.dropChip = scenario.draggedOver
    state.dropHint = scenario.draggedOver.flatMap { PanelDrop.hint(workspace: nil, chip: $0, display: "") }
    #endif
    let view = PanelView(model: model, state: state).background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: view)
    let appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)!
    let panel = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 900),
                         styleMask: [.borderless], backing: .buffered, defer: true)
    panel.appearance = appearance
    panel.contentView = host
    let size = host.fittingSize
    panel.setContentSize(size)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    // Let SwiftUI finish its first update passes (icons, async state) before drawing.
    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("no bitmap for the panel") }
    appearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
    writePNG(rep, url)
}

/// The strip is an image the app draws itself; put it on a menu-bar-coloured band at 2x.
@MainActor
func renderStrip(_ model: AppModel, _ scenario: Scenario, to url: URL) {
    let appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)!
    let strip = MenuBarStrip(content: MenuBarStrip.content(model), appearance: appearance, icons: model.icons)
    let padding: CGFloat = 12
    let size = NSSize(width: strip.width + padding * 2, height: MenuBarStrip.height + 8)
    let scale: CGFloat = 2
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                     pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("no bitmap for the strip") }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    (scenario.dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
    NSRect(origin: .zero, size: size).fill()
    strip.image.draw(in: NSRect(x: padding, y: 4, width: strip.width, height: MenuBarStrip.height))
    NSGraphicsContext.restoreGraphicsState()
    writePNG(rep, url)
}

@MainActor
func render(into outDir: URL) {
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    for scenario in scenarios {
        let suite = testSuite("WorkspaceMenu.render-panel")
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("no defaults suite") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("render-panel-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let model = makeModel(scenario, defaults: defaults, folder: folder)
        renderPanel(model, scenario, to: outDir.appendingPathComponent("panel-\(scenario.name).png"))
        if scenario.selected == nil && !scenario.unified {
            renderStrip(model, scenario, to: outDir.appendingPathComponent("strip-\(scenario.dark ? "dark" : "light").png"))
        }
    }
}

// MARK: - Before/after pairs

func pair(_ beforePath: String, _ afterPath: String, _ outPath: String) {
    let before = NSImage(contentsOfFile: beforePath)
    let after = NSImage(contentsOfFile: afterPath)
    guard before != nil || after != nil else { fatalError("neither \(beforePath) nor \(afterPath) exists") }
    func pixels(_ image: NSImage?) -> NSSize {
        guard let rep = image?.representations.first else { return NSSize(width: 360, height: 120) }
        return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
    let left = pixels(before), right = pixels(after)
    let gap: CGFloat = 40, top: CGFloat = 70
    let size = NSSize(width: left.width + right.width + gap * 3, height: max(left.height, right.height) + top + gap)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError() }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.82, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    let label: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.black]
    let missing: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.darkGray]
    for (index, (title, image, box)) in [("Before", before, left), ("After", after, right)].enumerated() {
        let x = index == 0 ? gap : gap * 2 + left.width
        (title as NSString).draw(at: NSPoint(x: x, y: size.height - top + 18), withAttributes: label)
        let rect = NSRect(x: x, y: size.height - top - box.height, width: box.width, height: box.height)
        if let image { image.draw(in: rect) } else { ("Not in this version" as NSString).draw(at: NSPoint(x: x, y: rect.midY), withAttributes: missing) }
    }
    NSGraphicsContext.restoreGraphicsState()
    writePNG(rep, URL(fileURLWithPath: outPath))
}

// MARK: - Main

switch arguments.dropFirst().first {
case "render" where arguments.count == 3:
    MainActor.assumeIsolated { render(into: URL(fileURLWithPath: arguments[2])) }
case "pair" where arguments.count == 5:
    pair(arguments[2], arguments[3], arguments[4])
default:
    FileHandle.standardError.write(Data("usage: render-panel render <outdir> | pair <before> <after> <out>\n".utf8))
    exit(2)
}
