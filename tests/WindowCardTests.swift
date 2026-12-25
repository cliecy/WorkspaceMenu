import AppKit
import SwiftUI

// The Panel's window cards (WindowCards.swift), its display map (PanelGrid) and the window pictures' rules
// (WindowPictures.swift): opt-in, never a prompt by themselves, and nothing kept after the Panel closes. No test
// touches ScreenCaptureKit or the real permission.

private func checkCards(_ ok: Bool, _ msg: String, line: UInt = #line) {
    if !ok {
        FileHandle.standardError.write(Data("tests/WindowCardTests.swift:\(line): \(msg)\n".utf8))
        exit(1)
    }
}

@MainActor
func testWindowCards() async {
    testCardLayout()
    testFittedCards()
    testCardLabels()
    testMapGrid()
    testBlankPictures()
    testPicturesNeverAskByThemselves()
    await testPicturesWithoutPermission()
    await testPicturesStopWithThePanel()
    await testPicturesOncePerOpening()
    await testPicturesRetryOnce()
    testWindowShapes()
    testSteadyOrder()
    await testPicturesRevoked()
    print("PASS: window cards, display map and window pictures")
}

private typealias Layout = WindowCardLayout

/// What holds for every layout: whole rows in window order, inside the width, never cropping or stretching.
private func checkRows(_ layout: Layout, count: Int, width: CGFloat, shapes: [CGFloat]? = nil) {
    checkCards(layout.rows.flatMap { $0.first..<($0.first + $0.cards.count) } == Array(0..<count), "Windows keep their order: \(layout)")
    checkCards(layout.height <= layout.contentHeight && layout.height > 0, "No more height than the cards need")
    for row in layout.rows {
        let used = row.cards.reduce(0) { $0 + $1.width } + Layout.gap * CGFloat(row.cards.count - 1)
        checkCards(used <= width + 0.5, "Cards fit \(width): \(row)")
        checkCards(used >= width - 0.5, "Cards fill the row: \(used) of \(width)")
        for card in row.cards {
            checkCards(card.width >= Layout.minCard, "A card is easy to grab and holds its buttons: \(card)")
            checkCards(card.stage.width <= card.width && card.stage.height <= row.height, "The picture stays in its card: \(card)")
            checkCards(row.beside ? card.width - card.stage.width >= Layout.text - 1 : row.height - card.stage.height == Layout.strip,
                       "There is room for the name: \(card)")
        }
    }
}

/// The part of the cards' picture areas that the pictures leave grey.
private func margin(_ layout: Layout, _ shapes: [CGFloat]) -> CGFloat {
    var area: CGFloat = 0, shown: CGFloat = 0
    for row in layout.rows {
        for (card, shape) in zip(row.cards, shapes[row.first...]) {
            let height = min(card.stage.height, card.stage.width / shape)
            area += card.stage.width * card.stage.height
            shown += height * height * shape
        }
    }
    return 1 - shown / area
}

private func testCardLayout() {
    let narrow: CGFloat = 436, wide: CGFloat = 696
    checkCards(Layout.options(count: 0, width: narrow).isEmpty, "No windows, no cards")
    let columns = { (count: Int, width: CGFloat) in Layout.options(count: count, width: width)[0].rows[0].cards.count }
    checkCards((1...7).map { columns($0, narrow) } == [1, 2, 3, 2, 3, 3, 3], "Up to three cards per row at 460 pt, rows even")
    checkCards(columns(3, wide) == 3 && columns(4, wide) == 4 && columns(8, wide) == 4, "More per row when the Panel is wider")
    checkCards(columns(4, 546) == 2 && columns(3, 546) == 3 && columns(5, 546) == 3, "Four are two by two, not three and one")
    for width in stride(from: narrow, through: wide, by: 20) {
        for count in 1...20 {
            let options = Layout.options(count: count, width: width)
            for option in options {
                checkRows(option, count: count, width: width)
                for row in option.rows {
                    let widths = row.cards.map(\.width)
                    checkCards(widths.max()! - widths.min()! <= 1, "Without pictures a row's cards are as wide: \(widths)")
                }
                let counts = option.rows.map(\.cards.count)
                checkCards(counts.max()! - counts.min()! <= 1, "Rows are even, no short last row: \(counts)")
            }
            checkCards(zip(options, options.dropFirst()).allSatisfy { $0.height > $1.height }, "Each fallback is shorter")
            if count <= 4 { checkCards(options.allSatisfy { !$0.scrolls }, "Up to four windows show without scrolling") }
            checkCards(options[0].height <= 256, "Many windows don't take over the Panel: \(options[0])")
        }
    }
    checkCards(!Layout.options(count: 9, width: narrow)[0].scrolls && Layout.options(count: 10, width: narrow)[0].scrolls,
               "Nine windows still fit at 460 pt; more scroll")
    let one = Layout.options(count: 1, width: wide)[0]
    checkCards(columns(1, wide) == 1 && one.rows[0].cards[0].width == wide && one.height <= 112,
               "One window gets a wide card across the Panel, not a giant one")
    checkCards(Layout.options(count: 5, width: narrow)[0].rows.map(\.cards.count) == [3, 2], "Five are three and two")

    let four = Layout.options(count: 4, width: narrow)
    checkCards(WindowCardSpace.pick(four, in: 1000) == four[0] && WindowCardSpace.pick(four, in: four[1].height) == four[1]
        && WindowCardSpace.pick(four, in: 10) == four.last && WindowCardSpace.pick(four, in: nil) == four.last
        && WindowCardSpace.pick([], in: 100) == nil, "The roomiest cards that fit, or the smallest")
}

/// With pictures, cards share their row's height and take their window's shape.
private func testFittedCards() {
    // A wide chat, a tall image and two nearly square chats.
    let mixed: [CGFloat] = [1.55, 0.55, 1.05, 0.95]
    let sets: [[CGFloat]] = [[1.6], [0.4], [3.8], [1.6, 1.6], [0.5, 0.5], [3.5, 0.4], [3.6, 3.6], mixed, [0.4, 0.4, 0.4],
                             [3.5, 3.5, 3.5], [0.4, 0.4, 0.4, 0.4], [4, 4, 4, 4], [0.2, 4], [0.2, 0.2, 0.2, 4], [0.2, 0.2, 0.2, 4, 0.2], [1.6, 1.6, 1.6, 1.6], mixed + [1.6],
                             mixed + mixed, mixed + mixed + mixed, Array(repeating: 0.4, count: 9), Array(repeating: 4, count: 20)]
    for width in stride(from: CGFloat(436), through: 696, by: 20) {
        for shapes in sets {
            let options = Layout.options(count: shapes.count, shapes: shapes, width: width)
            checkCards(!options.isEmpty, "There is always a layout for \(shapes) in \(width)")
            for option in options { checkRows(option, count: shapes.count, width: width, shapes: shapes) }
            checkCards(zip(options, options.dropFirst()).allSatisfy { $0.height > $1.height }, "Each fallback is shorter: \(options.map(\.height))")
            checkCards(options[0].height <= Layout.maxHeight, "Cards don't take over the Panel")
            if shapes.count <= 4 {
                checkCards(options.allSatisfy { !$0.scrolls } && options.last!.height <= 128,
                           "Up to four windows always show without scrolling: \(shapes) \(options.last!.height)")
            }
        }
    }
    let options = Layout.options(count: 4, shapes: mixed, width: 436)
    checkCards(margin(options[0], mixed) < 0.1, "The pictures fill their cards: \(margin(options[0], mixed))")
    let wide = options[0].rows[0].cards[0], tall = options[0].rows.flatMap(\.cards)[1]
    checkCards(wide.width > tall.width * 1.4, "A wide window gets a wide card, a tall one a narrow card")
    for shapes in [[1.6, 1.6], [1.6, 0.9, 1.2], mixed, mixed + [1.6]] as [[CGFloat]] {
        for width in [436, 546, 696] as [CGFloat] {
            let layout = Layout.options(count: shapes.count, shapes: shapes, width: width)[0]
            checkCards(margin(layout, shapes) < 0.16, "Little grey for \(shapes) in \(width): \(margin(layout, shapes))")
        }
    }
    for shape in [0.3, 1, 1.6, 4] as [CGFloat] {
        for width in [436, 696] as [CGFloat] {
            let one = Layout.options(count: 1, shapes: [shape], width: width)[0]
            checkCards(one.height <= 150 && one.rows[0].cards[0].width == width, "One window is wide, not huge: \(one)")
        }
    }
    checkCards(options[0].rows.map(\.cards.count) == [2, 2], "Four windows are two by two: \(options[0])")
    checkCards(Layout.options(count: 6, shapes: Array(repeating: 1.5, count: 6), width: 436)[0].rows.map(\.cards.count) == [3, 3],
               "Rows of similar height")
    checkCards(Layout.options(count: 3, shapes: [4, 1, 1], width: 436)[0].rows.map(\.cards.count) == [1, 2],
               "Only a very wide window has a row of its own")
    let squares = Layout.options(count: 3, shapes: [0.5, 0.5, 0.5], width: 436)[0]
    checkCards(squares.rows.count == 1, "Three narrow windows share a row: \(squares)")
    checkCards(Layout.options(count: 9, shapes: mixed + mixed + [1], width: 436)[0].scrolls, "Many windows scroll")
    checkCards(Layout.options(count: 2, shapes: [1.5, 1.5], width: 436) == Layout.options(count: 2, shapes: [1.5, 1.5], width: 436),
               "The same windows always get the same cards")
}

private func testCardLabels() {
    func window(_ id: UInt64, _ app: String, _ title: String) -> Workspace.WindowEntry {
        Workspace.WindowEntry(id: id, app: app, pid: 1, bundleId: nil, title: title)
    }
    let labels = WindowCardLabel.labels([window(1, "Notes", "List"), window(2, "Notes", "Ideas"), window(3, "QQ", "QQ"),
                                         window(4, "QQ", ""), window(5, "Mail", ""), window(6, "Pages", "List")])
    checkCards(labels[2] == WindowCardLabel(title: "Ideas", app: nil), "The title is enough; the icon names the app")
    checkCards(labels[3]?.title == "1 · QQ" && labels[4]?.title == "2 · QQ" && labels[3]?.app == nil,
               "Two windows of an app with the same name get numbers")
    checkCards(labels[5] == WindowCardLabel(title: "Mail", app: nil), "Without a title, the app's name")
    checkCards(labels[1] == WindowCardLabel(title: "List", app: "Notes") && labels[6] == WindowCardLabel(title: "List", app: "Pages"),
               "The same title in two apps adds the app")
}

/// Displays keep their places, never overlap, never leave the map, and always fit one readable chip.
private func testMapGrid() {
    let ev = CGRect(x: 0, y: 0, width: 1920, height: 800), mac = CGRect(x: 0, y: -982, width: 1512, height: 982)
    let portrait = CGRect(x: -1080, y: -1017, width: 1080, height: 1920)
    let row = (0..<5).map { CGRect(x: CGFloat($0) * 1920, y: 0, width: 1920, height: 1080) }
    let setups: [[CGRect]] = [[mac], [ev, mac], [ev, mac, portrait], row, Array(row.prefix(4)),
                              [ev, mac, portrait, CGRect(x: 1920, y: -280, width: 1920, height: 1080), CGRect(x: 0, y: 800, width: 1920, height: 1080)]]
    for frames in setups {
        let panel = Overview.panelWidth(frames: frames, visible: 1512)
        checkCards(panel >= DS.Width.panel && panel <= 720, "The Panel is 460 to 720 pt wide: \(panel)")
        checkCards(Overview.panelWidth(frames: frames, visible: 600) <= 584, "…and fits a small display")
        let width = panel - 24
        let named = frames.enumerated().map { ("\($0.offset)", $0.element) }
        for chips in [0, 1, 11, 30] {
            let layout = Overview.boxes(frames: named, chips: ["0": chips, "1": 3], width: width)
            for (index, box) in layout.boxes.enumerated() {
                checkCards(box.rect.minX >= -0.5 && box.rect.maxX <= width + 0.5 && box.rect.maxY <= layout.height + 0.5,
                           "A box stays inside the map: \(box) in \(width)×\(layout.height)")
                let room = (box.rect.width - 2 * Overview.padding - Overview.gap * CGFloat(box.columns - 1)) / CGFloat(box.columns)
                checkCards(room >= 95.5, "A chip has room for its number, icons and lock: \(room)")
                let count = index == 0 ? chips : index == 1 ? 3 : 0
                let rows = CGFloat(max(1, (count + box.columns - 1) / box.columns))
                checkCards(box.rect.height + 0.5 >= 2 * Overview.padding + Overview.header - Overview.gap + rows * 32, "A box holds its chips")
                for other in layout.boxes[(index + 1)...] {
                    checkCards(!box.rect.insetBy(dx: 0.5, dy: 0.5).intersects(other.rect), "Boxes don't overlap: \(box) \(other)")
                }
            }
        }
    }
    let one = Overview.boxes(frames: [("a", mac)], chips: ["a": 11], width: 436)
    checkCards(one.height < 130, "One display is as tall as its workspaces, not as its screen: \(one.height)")
}

private func samplePicture(blank: Bool = false) -> CGImage {
    let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    if !blank {
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 5, y: 5, width: 20, height: 15))
    }
    return context.makeImage()!
}

private func testBlankPictures() {
    checkCards(ScreenCaptureSource.isBlank(samplePicture(blank: true)) && !ScreenCaptureSource.isBlank(samplePicture()),
               "A window that shows nothing falls back to its icon")
}

/// Hands out pictures and counts. A step in `holding` waits for `release()`, so a test decides when a capture ends
/// and never has to be faster than one.
private final class FakeSource: WindowPictureSource, @unchecked Sendable {
    enum Step { case picture, reset }
    private struct State {
        var asked: [UInt64] = []
        var failing: Set<UInt64> = []
        var failingOnce: Set<UInt64> = []
        var holding: Set<Step> = []
        var held: [CheckedContinuation<Void, Never>] = []
    }
    private let lock = NSLock()
    private var state = State()

    init(failing: Set<UInt64> = [], failingOnce: Set<UInt64> = [], holding: Set<Step> = []) {
        state.failing = failing
        state.failingOnce = failingOnce
        state.holding = holding
    }
    var asked: [UInt64] { lock.withLock { state.asked } }
    /// How many steps wait for `release()`.
    var held: Int { lock.withLock { state.held.count } }

    /// Lets the held steps go on. Later ones are held too, unless `holding` changes.
    func release(holding: Set<Step>? = nil) {
        let held = lock.withLock {
            if let holding { state.holding = holding }
            defer { state.held = [] }
            return state.held
        }
        held.forEach { $0.resume() }
    }
    func hold(_ steps: Set<Step>) { lock.withLock { state.holding = steps } }

    func picture(of window: UInt64) async -> CGImage? {
        let fails = lock.withLock {
            state.asked.append(window)
            return state.failingOnce.remove(window) != nil || state.failing.contains(window)
        }
        await pass(.picture)
        return fails ? nil : samplePicture()
    }
    func reset() async { await pass(.reset) }

    /// Like a real capture, a held step doesn't end early when its round is cancelled.
    private func pass(_ step: Step) async {
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                guard state.holding.contains(step) else { return false }
                state.held.append(continuation)
                return true
            }
            if !held { continuation.resume() }
        }
    }
}

@MainActor
private final class Fixture {
    let suite = "WindowCardTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let pictures: WindowPictures
    let source: FakeSource
    var allowed: Bool
    var prompts = 0
    var count: Int { source.asked.count }

    init(allowed: Bool = true, enabled: Bool = true, source: FakeSource = FakeSource()) {
        defaults = UserDefaults(suiteName: suite)!
        defaults.set(enabled, forKey: WindowPictures.enabledKey)
        pictures = WindowPictures(defaults: defaults)
        self.source = source
        self.allowed = allowed
        wire(pictures)
    }
    func wire(_ pictures: WindowPictures) {
        pictures.source = source
        pictures.retryDelay = .milliseconds(30)
        pictures.sizes = { ids in Dictionary(uniqueKeysWithValues: ids.map { ($0, CGSize(width: 800, height: 600)) }) }
        pictures.access = { [unowned self] in allowed }
        pictures.request = { [unowned self] in prompts += 1 }
    }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
}

/// Waits for something that has to happen. The limit only ends a broken run, so it is long enough for a busy machine.
@MainActor
private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) async {
    let limit = ContinuousClock.now + .seconds(30)
    while !done() {
        guard ContinuousClock.now < limit else { return checkCards(false, "Timed out: \(what)", line: line) }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// Waits for a round, also a cancelled one, to be over: after that it can't capture anything.
@MainActor
private func ended(_ round: Task<Void, Never>?, line: UInt = #line) async {
    guard let round else { return checkCards(false, "A round is running", line: line) }
    var over = false
    Task {
        await round.value
        over = true
    }
    await wait("the round ends", line: line) { over }
}

@MainActor
private func testPicturesNeverAskByThemselves() {
    let fixture = Fixture(allowed: false, enabled: false)
    let pictures = fixture.pictures
    checkCards(pictures.status == .off && !pictures.offerHidden, "Pictures are off until the user turns them on")
    pictures.show([1, 2])
    pictures.stop()
    pictures.setEnabled(true)
    pictures.show([1])
    checkCards(pictures.status == .needsPermission && !pictures.capturing && fixture.prompts == 0,
               "Launching, opening the Panel and the stored choice never bring up the prompt")
    var opened = 0
    pictures.allow { opened += 1 }
    checkCards(fixture.prompts == 1 && opened == 1, "The button asks macOS once, which lists the app, and opens the pane with the guide")
    pictures.allow { opened += 1 }
    checkCards(fixture.prompts == 1 && opened == 2, "Later it only opens the pane with the guide, because macOS doesn't prompt again")
    pictures.hideOffer()
    checkCards(pictures.status == .off && pictures.offerHidden, "No thanks turns pictures and the offer off")
    let again = WindowPictures(defaults: fixture.defaults)
    checkCards(!again.enabled && again.offerHidden, "…also after a restart")

    // Granted before pictures were turned on, so the app never asked, and turned off in System Settings later.
    let granted = Fixture(enabled: false)
    opened = 0
    granted.pictures.allow { opened += 1 }
    checkCards(granted.pictures.status == .on && granted.prompts == 0 && opened == 0, "Nothing to ask when macOS allows it already")
    granted.pictures.stop()
    granted.allowed = false
    granted.pictures.allow { opened += 1 }
    checkCards(granted.prompts == 0 && opened == 1, "The first click opens the privacy pane when a granted permission is gone")
    checkCards(PanelState.leavesPanel(.allowWindowPictures), "The Panel makes way for the system prompt")
}

@MainActor
private func testPicturesWithoutPermission() async {
    for (allowed, enabled) in [(false, true), (true, false)] {
        let fixture = Fixture(allowed: allowed, enabled: enabled)
        fixture.pictures.show([1, 2])
        try? await Task.sleep(for: .milliseconds(60))
        checkCards(fixture.source.asked.isEmpty && fixture.pictures.images.isEmpty && !fixture.pictures.capturing && fixture.prompts == 0,
                   "Nothing is captured without the permission or the user's choice")
    }
}

/// Time for a capture that shouldn't happen. A slow machine can only make this miss one, never report a wrong one.
@MainActor
private func quiet() async { try? await Task.sleep(for: .milliseconds(150)) }

@MainActor
private func testPicturesOncePerOpening() async {
    let fixture = Fixture()
    let pictures = fixture.pictures, source = fixture.source
    pictures.show([1, 2])
    await wait("pictures arrive") { pictures.images.count == 2 }
    pictures.show([1, 2])
    checkCards(!pictures.capturing, "Showing the same windows again starts nothing")
    await quiet()
    checkCards(source.asked == [1, 2], "One picture of each window, and nothing more while the Panel stays open: \(source.asked)")

    pictures.show([1, 2, 3])
    await wait("a new window") { pictures.images[3] != nil }
    pictures.show([4])
    await wait("another workspace") { pictures.images[4] != nil }
    pictures.show([])
    pictures.show([3, 1, 2])
    checkCards(Set([1, 2, 3]).isSubset(of: pictures.images.keys) && !pictures.capturing, "Going back shows the pictures at once")
    await quiet()
    checkCards(source.asked == [1, 2, 3, 4], "New windows once, earlier ones never again: \(source.asked)")

    pictures.stop()
    checkCards(pictures.images.isEmpty && !pictures.capturing, "Closing the Panel drops every picture at once")
    await quiet()
    checkCards(source.asked.count == 4 && pictures.images.isEmpty, "...and nothing is captured afterwards")
    pictures.show([1, 2])
    await wait("fresh pictures") { pictures.images.count == 2 }
    checkCards(source.asked == [1, 2, 3, 4, 1, 2], "The next opening takes new ones: \(source.asked)")
    pictures.show((1...40).map { UInt64($0) })
    await wait("many windows") { pictures.images.count == WindowPictures.maxWindows }
    pictures.stop()
}

@MainActor
private func testPicturesRetryOnce() async {
    let fixture = Fixture(source: FakeSource(failing: [2], failingOnce: [5]))
    let pictures = fixture.pictures, source = fixture.source
    pictures.show([1, 2])
    await wait("the round ends") { !pictures.capturing }
    checkCards(source.asked == [1, 2, 2] && Set(pictures.images.keys) == [1],
               "A window that can't be captured is tried once more, then keeps its icon: \(source.asked)")
    pictures.show([1, 2, 3])
    await wait("another window") { pictures.images[3] != nil && !pictures.capturing }
    checkCards(source.asked == [1, 2, 2, 3], "It isn't tried again for another window: \(source.asked)")
    pictures.show([5])
    await wait("the retry") { pictures.images[5] != nil }
    checkCards(source.asked == [1, 2, 2, 3, 5, 5], "The retry can succeed: \(source.asked)")
    pictures.stop()
}

@MainActor
private func testPicturesStopWithThePanel() async {
    // The Panel closes in the middle of a round.
    let fixture = Fixture(source: FakeSource(holding: [.picture]))
    let pictures = fixture.pictures, source = fixture.source
    pictures.show([1, 2, 3])
    await wait("the first capture starts") { source.held == 1 }
    source.release()
    await wait("the second capture starts") { source.held == 1 }
    var round = pictures.task
    pictures.stop()
    checkCards(pictures.images.isEmpty && !pictures.capturing, "Closing stops the round")
    source.release()
    await ended(round)
    checkCards(source.asked == [1, 2] && pictures.images.isEmpty,
               "The late picture isn't kept and the rest isn't taken: \(source.asked)")

    // Another workspace in the middle of a round, and back: finished windows aren't taken twice.
    pictures.show([1, 2])
    await wait("the first capture starts") { source.held == 1 }
    source.release()
    await wait("the second capture starts") { source.held == 1 }
    pictures.show([7])
    source.release()
    await wait("the other workspace's capture starts") { source.held == 1 }
    source.release()
    await wait("the other workspace") { pictures.images[7] != nil }
    checkCards(pictures.images[1] != nil, "A finished picture is kept when the workspace changes mid-round")
    pictures.show([1, 2])
    checkCards(pictures.images[2] != nil && !pictures.capturing && source.asked == [1, 2, 1, 2, 7],
               "The window being captured during the switch isn't captured again: \(source.asked)")

    // Closing while a retry waits, here for longer than the test would.
    let failing = Fixture(source: FakeSource(failing: [1]))
    failing.pictures.retryDelay = .seconds(3600)
    failing.pictures.show([1, 2])
    await wait("the window that works") { failing.pictures.images[2] != nil }
    failing.pictures.show([1, 2, 3])
    await wait("a new window doesn't wait for the retry") { failing.pictures.images[3] != nil }
    round = failing.pictures.task
    failing.pictures.stop()
    await ended(round)
    checkCards(failing.source.asked == [1, 2, 3], "No retry after closing: \(failing.source.asked)")

    // Closing while the round forgets the old window list, just before a capture.
    let early = Fixture(source: FakeSource(holding: [.reset]))
    early.pictures.show([1])
    await wait("the round starts") { early.source.held == 1 }
    round = early.pictures.task
    early.pictures.stop()
    early.source.release(holding: [])
    await ended(round)
    checkCards(early.source.asked.isEmpty, "Closing before the first capture takes none")
}

@MainActor
private func testPicturesRevoked() async {
    let fixture = Fixture()
    fixture.pictures.show([1])
    await wait("a picture") { !fixture.pictures.images.isEmpty }
    fixture.allowed = false
    fixture.pictures.show([1, 2])
    checkCards(fixture.pictures.images.isEmpty && !fixture.pictures.capturing, "The pictures go with the permission")

    // The permission goes during a capture, then just before the first one, then just before a retry.
    let during = Fixture(source: FakeSource(holding: [.picture]))
    during.pictures.show([1, 2, 3])
    await wait("a capture starts") { during.source.held == 1 }
    await revoke(during, asked: [1])

    let before = Fixture(source: FakeSource(holding: [.reset]))
    before.pictures.show([1, 2])
    await wait("the round starts") { before.source.held == 1 }
    await revoke(before, asked: [])

    let retry = Fixture(source: FakeSource(failing: [1], holding: [.picture]))
    retry.pictures.show([1])
    await wait("the first try") { retry.source.held == 1 }
    retry.source.release(holding: [.reset])
    await wait("the retry starts") { retry.source.held == 1 }
    await revoke(retry, asked: [1])
    checkCards([fixture, during, before, retry].allSatisfy { $0.prompts == 0 }, "Losing the permission doesn't bring up the prompt")
}

/// Takes the permission away while a step is held, then lets the round go on.
@MainActor
private func revoke(_ fixture: Fixture, asked: [UInt64], line: UInt = #line) async {
    let round = fixture.pictures.task
    fixture.allowed = false
    fixture.source.release(holding: [])
    await ended(round, line: line)
    checkCards(fixture.source.asked == asked && fixture.pictures.images.isEmpty && !fixture.pictures.capturing,
               "A round ends when the permission goes: \(fixture.source.asked)", line: line)
}

/// Shapes come from the windows' sizes, before any picture, and stay for the whole opening.
@MainActor
private func testWindowShapes() {
    let fixture = Fixture()
    var reads = 0
    fixture.pictures.sizes = { ids in
        reads += 1
        return ids.contains(1) ? [1: CGSize(width: 900, height: 600), 2: .zero] : [:]
    }
    checkCards(fixture.pictures.shape(of: [1, 2]) == [1.5, 1.5] && fixture.pictures.shape(of: [2, 1]) == [1.5, 1.5] && reads == 1,
               "Read once; an unknown size counts as an ordinary window")
    fixture.pictures.sizes = { _ in [1: CGSize(width: 300, height: 600)] }
    checkCards(fixture.pictures.shape(of: [1]) == [1.5], "Resizing a window doesn't move the cards")
    fixture.pictures.stop()
    checkCards(fixture.pictures.shape(of: [1]) == [0.5], "The next opening reads it again")
    checkCards(WindowPictures.windowSizes([UInt64(UInt32.max)]).isEmpty && WindowPictures.windowSizes([]).isEmpty, "A closed window has no size")
}

/// A title that changes re-sorts the engine's list; the cards keep their places until the next opening.
@MainActor
private func testSteadyOrder() {
    func window(_ id: UInt64) -> Workspace.WindowEntry { Workspace.WindowEntry(id: id, app: "A", pid: 1) }
    let state = PanelState()
    state.shown()
    checkCards(state.steady([window(5), window(3)]).map(\.id) == [5, 3] && state.steady([window(3), window(5)]).map(\.id) == [5, 3],
               "Cards stay where they are")
    checkCards(state.steady([window(1), window(3), window(5)]).map(\.id) == [5, 3, 1], "New windows come last")
    checkCards(state.steady([window(1), window(3)]).map(\.id) == [3, 1], "Closed windows leave no gap")
    state.hidden()
    state.shown()
    checkCards(state.steady([window(1), window(3), window(5)]).map(\.id) == [1, 3, 5], "The next opening starts anew")
}

/// The real Panel view: opening captures the selected workspace's windows, closing stops, and nothing it does
/// reaches the window manager. Needs the main thread, so it runs before dispatchMain(). The window is never shown.
@MainActor
func testPanelCapturesOnlyWhileOpen() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let fixture = Fixture()
    let model = AppModel(config: ConfigService(), health: HealthModel(), feedback: FeedbackCenter(), defaults: fixture.defaults)
    fixture.wire(model.pictures)
    var actions: [AppAction] = []
    model.perform = { actions.append($0) }
    model.connection = .online
    model.noteAccess(.all)
    model.screens = { [ScreenSnapshot(number: 1, index: 0, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), builtIn: true)] }
    var one = Workspace(screen: 1, name: "1", visible: true, focus: true, display: "Built-in")
    one.windows = [Workspace.WindowEntry(id: 11, app: "A", pid: 1), Workspace.WindowEntry(id: 12, app: "A", pid: 1)]
    var two = Workspace(screen: 1, name: "2", visible: false, focus: false, display: "Built-in")
    two.windows = [Workspace.WindowEntry(id: 21, app: "B", pid: 2)]
    model.spaces = [one, two]
    let state = PanelState()
    state.availableHeight = 900
    state.perform = { model.perform($0) }
    var heights: [CGFloat] = []
    state.resize = { heights.append($0) }
    let host = NSHostingView(rootView: PanelView(model: model, state: state))
    let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 460, height: 900), styleMask: [.borderless],
                          backing: .buffered, defer: true)
    window.contentView = host
    func settle(_ seconds: TimeInterval = 0.06) {
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }
    func wait(_ what: String, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(30)
        while !done(), Date() < limit { settle(0.02) }
        checkCards(done(), "Timed out: \(what)")
    }
    settle()
    checkCards(model.pictures.images.isEmpty && !model.pictures.capturing, "A Panel that isn't open captures nothing")
    state.shown()
    wait("the focused workspace's windows") { Set(model.pictures.images.keys) == [11, 12] }
    state.pick("2")
    wait("the selected workspace's windows") { Set(model.pictures.images.keys) == [11, 12, 21] }
    state.pick("1")
    settle(0.15)
    checkCards(!model.pictures.capturing && fixture.count == 3, "Nothing is captured while the Panel stays open: \(fixture.count)")
    // The icon stands in until the pictures arrive. Closed and opened again before the view noticed:
    state.hidden()
    model.pictures.stop()
    fixture.source.hold([.picture])
    state.shown()
    wait("the new opening's first capture") { fixture.source.held == 1 }
    checkCards(model.pictures.images.isEmpty, "A new opening starts without the old pictures")
    settle()
    heights.removeAll()
    fixture.source.release(holding: [])
    wait("fresh pictures") { model.pictures.images.count == 2 }
    settle()
    checkCards(heights.isEmpty, "Arriving pictures don't change the Panel's height: \(heights)")
    checkCards(fixture.count == 5, "The next opening takes new pictures: \(fixture.count)")
    state.hidden()
    wait("a closed Panel drops the pictures") { model.pictures.images.isEmpty && !model.pictures.capturing }
    settle()
    checkCards(fixture.count == 5, "A closed Panel captures nothing: \(fixture.count)")
    checkCards(actions.isEmpty, "Browsing windows sends nothing to the window manager")
    window.contentView = nil
    print("PASS: the Panel takes window pictures only while it is open")
}
