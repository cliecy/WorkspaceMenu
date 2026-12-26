@testable import AppBundle
import AppKit
import Common
import DefiMacOS
import Strip
import Testing

/// Notes what would be on screen. No window and no picture is made.
@MainActor final class FakeRowPictures: RowPicturing {
    var isAllowed: Bool
    /// Windows of which macOS gives no picture.
    var protected: Set<CGWindowID> = []
    private(set) var takes: [CGWindowID] = []
    private var kept: Set<CGWindowID> = []
    private var wanted: [RowPicture] = []
    private var keeping: Set<CGWindowID> = []
    var onPress: ((CGWindowID) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var overlayWindows: Set<CGWindowID> { Set(up.map { $0.window + 1_000_000 }) }

    init(isAllowed: Bool = true) { self.isAllowed = isAllowed }

    /// As the real one: only those it has a picture of.
    var up: [RowPicture] { wanted.filter { kept.contains($0.window) } }
    var pictures: Set<CGWindowID> { kept }

    func take(_ window: CGWindowID) async -> Bool {
        takes.append(window)
        await EngineTime.current.sleep(EngineTime.current.now() + .milliseconds(20))
        guard !protected.contains(window), keeping.contains(window) || wanted.contains(where: { $0.window == window }) else { return false }
        kept.insert(window)
        return true
    }

    func show(_ pictures: [RowPicture], keeping: Set<CGWindowID>) {
        (wanted, self.keeping) = (pictures, keeping)
        kept.formIntersection(keeping.union(pictures.map(\.window)))
    }
}

/// The room beside a column that no real window can fill.
@MainActor
@Suite(.serializedGlobally)
struct RowFillTest {
    private static let widths: [CGFloat] = [1456, 956, 1756, 1856, 1556]
    private static let labels = ["a", "b", "c", "d", "e"]

    /// The owner's five columns, with the focus on the first one.
    private func bench(_ displays: [BenchDisplay] = .sideBySide, style: WorkspaceMenuSwitchStyle? = nil, clips: Bool = true, isAllowed: Bool = true,
                       protected: Bool = false) async throws -> (PassBench, FakeRowPictures) {
        let host = FakeHost(Dictionary(uniqueKeysWithValues: displays.map { (CGDirectDisplayID($0.monitorAppKitNsScreenScreensId), $0.visibleRect.cgRect) }))
        host.liftsAtOnce = true
        SwitchMotion.style = style
        let bench = try await PassBench(displays, motion: { $0.makeMotion(host: host, blur: FakeBlur()) })
        displaysClipWindows = { clips }
        let pictures = FakeRowPictures(isAllowed: isAllowed)
        RowFill.shared = RowFill(pictures)
        bench.refreshesFollow = true
        workspaceMenuSetTilingLayouts(default: .free, workspaces: ["1": .scrolling])
        for label in Self.labels { bench.window(label, on: "1") }
        if protected { pictures.protected = Set(bench.windows.map(\.number)) }
        try await bench.onePass()
        while focused != "a" { bench.command("focus left"); try await bench.settle() }
        for (index, width) in Self.widths.enumerated() {
            if index > 0 { bench.command("focus right"); try await bench.settle() }
            bench.command("resize width \(Int(width))"); try await bench.settle()
        }
        while focused != "a" { bench.command("focus left"); try await bench.settle() }
        await bench.pass(1000)
        return (bench, pictures)
    }

    private var focused: String? { (globalFocus.windowOrNil as? BenchWindow)?.label }

    /// The widest part of the first display where neither a window nor a picture is.
    private func empty(_ bench: PassBench, _ pictures: FakeRowPictures) -> CGFloat {
        let area = bench.displays[0].visibleRect.cgRect
        let parts = bench.windows.map(\.frame.cgRect).filter { $0.minY < area.midY && $0.maxY > area.midY } + pictures.up.map(\.part)
        var end = area.minX, widest: CGFloat = 0
        for part in parts.map({ $0.intersection(area) }).filter({ !$0.isEmpty }).sorted(by: { $0.minX < $1.minX }) {
            widest = max(widest, part.minX - end)
            end = max(end, part.maxX)
        }
        return max(widest, area.maxX - end)
    }

    /// What must hold at every moment.
    private func check(_ bench: PassBench, _ pictures: FakeRowPictures, at location: SourceLocation = #_sourceLocation) {
        let own = bench.displays[0].rect.cgRect
        for picture in pictures.up {
            #expect(own.contains(picture.part), "\(picture) leaves its display", sourceLocation: location)
        }
    }

    /// Each picture is exactly where the row has the window.
    private func areInPlace(_ bench: PassBench, _ pictures: FakeRowPictures) -> Bool {
        let workspace = Workspace.get(byName: "1")
        let places = strips["1"]!.strip.placements(on: workspace.stripScreen)
        return pictures.up.allSatisfy { picture in
            guard let window = bench.windows.first(where: { $0.number == picture.window }) else { return false }
            return places.contains { $0.window == window.windowId.rawId && $0.isParked && abs($0.stripFrame.minX - picture.frame.minX) <= 1 && abs($0.stripFrame.width - picture.frame.width) <= 1 }
        }
    }

    static let left: [BenchDisplay] = [.wide, BenchDisplay(2, "Left", x: -1600, y: 0, 1600, 900)]
    static let both: [BenchDisplay] = left + [BenchDisplay(3, "Right", x: 1920, y: 0, 1600, 900)]
    static let desks: [[BenchDisplay]] = [.one, .sideBySide, left, both]

    @Test(arguments: 0 ..< 4, [true, false]) func nothingIsEmptyFromLeftToRightAndBack(_ desk: Int, _ clips: Bool) async throws {
        let (bench, pictures) = try await bench(Self.desks[desk], clips: clips)
        for command in ["", "focus right", "focus right", "focus right", "focus right", "focus left", "focus left", "focus left", "focus left"] {
            if !command.isEmpty { bench.command(command) }
            await bench.pass(1000) { check(bench, pictures) }
            #expect(empty(bench, pictures) <= 2, "\(focused ?? "") \(empty(bench, pictures)): \(pictures.up)")
            #expect(areInPlace(bench, pictures), "\(pictures.up)")
            let own = bench.displays[0].rect.cgRect
            #expect(own.insetBy(dx: -0.01, dy: 0).contains(bench[focused!].frame.cgRect), "\(command) \(focused!) \(bench[focused!].frame)")
        }
        #expect(desk > 0 || pictures.takes.isEmpty, "\(pictures.takes)")
        try await bench.finish()
    }

    @Test(arguments: ["permission", "off", "protected"]) func withoutPicturesTheColumnStandsInTheMiddle(_ why: String) async throws {
        let (bench, pictures) = try await bench(style: why == "off" ? .off : nil, isAllowed: why != "permission", protected: why == "protected")
        #expect(pictures.up == [] && pictures.pictures == [])
        #expect(why == "protected" || pictures.takes == [])
        #expect(abs(bench["a"].frame.cgRect.midX - 960) <= 1, "\(bench["a"].frame)")
        let count = pictures.takes.count
        await bench.pass(3000)
        #expect(pictures.takes.count == count) // Nobody asks again and again
        try await bench.finish()
    }

    @Test func aClickTakesTheRowThere() async throws {
        let (bench, pictures) = try await bench()
        let window = bench["b"], picture = try #require(pictures.up.first)
        #expect(pictures.up.map(\.window) == [window.number] && window.isInCorner)
        pictures.onPress?(window.number)
        var last = picture.frame.minX, isThere = false
        await bench.pass(1000) {
            check(bench, pictures)
            // Either its picture or the window itself is to be seen, and it only comes closer
            let place = pictures.up.first { $0.window == window.number }?.frame.minX
            isThere = !window.isInCorner
            #expect(place != nil || isThere)
            if let place { #expect(place <= last + 1); last = place }
        }
        #expect(isThere && focused == "b" && !pictures.up.contains { $0.window == window.number })
        try await bench.finish()
    }

    @Test func onlyAPointerThatRestsTakesTheRowThere() async throws {
        let (bench, pictures) = try await bench()
        config.focusFollowsMouse = .init(enabled: true)
        defer { config.focusFollowsMouse = .init(enabled: false) }
        for x in stride(from: 1500, through: 1900, by: 50) { // It only crosses the picture
            pictures.onMove?(CGPoint(x: x, y: 500))
            await bench.pass(40)
        }
        #expect(focused == "a")
        await bench.pass(1000)
        #expect(focused == "b")
        try await bench.finish()
    }

    @Test(arguments: ["pause", "lock", "switch", "off", "close", "other layout"]) func nothingIsLeft(_ by: String) async throws {
        let (bench, pictures) = try await bench()
        #expect(pictures.up.count == 1)
        switch by {
            case "pause": bench.command("enable off")
            case "lock": SwitchDriver.shared.locked()
            case "switch": bench.command("workspace 5")
            case "off": SwitchMotion.style = .off; SwitchDriver.shared.wish(isCommand: false)
            case "close": for label in ["b", "c", "d", "e"] { bench.close(bench[label]) }
            default: workspaceMenuSetTilingLayouts(default: .free, workspaces: [:]); SwitchDriver.shared.wish(isCommand: false)
        }
        await bench.pass(1000)
        #expect(pictures.up == [] && pictures.pictures == [])
        let count = pictures.takes.count
        await bench.pass(2000)
        #expect(pictures.takes.count == count)
    }

    /// A tile gets the size of its column in the corner, after its picture is up. The picture is as wide as the window, never stretched.
    @Test(arguments: [1100, 1300]) func aPictureIsAsWideAsItsWindow(_ width: Int) async throws {
        let (bench, pictures) = try await bench()
        let window = bench["b"]
        #expect(pictures.up.map(\.window) == [window.number])
        bench.command("resize --window-id \(window.windowId.rawId) width \(width)")
        await bench.pass(1500)
        #expect(focused == "a" && window.isInCorner && abs(window.frame.width - CGFloat(width)) <= 1)
        #expect(pictures.up.first { $0.window == window.number }.map { abs($0.frame.width - window.frame.width) <= 1 } ?? false, "\(pictures.up) \(window.frame)")
        #expect(empty(bench, pictures) <= 2 && areInPlace(bench, pictures))
        try await bench.finish()
    }

    /// Above a film in native fullscreen there is no picture, also if the row changes behind it. With the desktop it is back.
    @Test func nothingLiesOverANativeFullscreen() async throws {
        let (bench, pictures) = try await bench()
        #expect(pictures.up.count == 1)
        try await bench.away(bench["a"], .nativeFullscreen)
        for command in ["", "focus right", "focus left"] {
            if !command.isEmpty { bench.command(command) }
            await bench.pass(1500)
            #expect(pictures.up == [] && pictures.pictures == [], "\(command)")
        }
        try await bench.away(bench["a"], nil)
        while focused != "a" { bench.command("focus left"); try await bench.settle() }
        await bench.pass(1000)
        #expect(empty(bench, pictures) <= 2 && areInPlace(bench, pictures), "\(pictures.up)")
        try await bench.finish()
    }

    /// macOS gave no picture for a while. The row does without, stands still meanwhile, and has it again later.
    @Test func aPictureThatFailedIsTriedAgainLater() async throws {
        let (bench, pictures) = try await bench(protected: true)
        let place = bench["a"].frame.cgRect
        for _ in 1 ... 3 {
            await bench.pass(30000) { #expect(bench["a"].frame.cgRect == place) }
            try await bench.onePass()
            await bench.pass(1000) { #expect(bench["a"].frame.cgRect == place && pictures.up == []) }
        }
        #expect(pictures.takes.count <= 20, "\(pictures.takes.count)")
        pictures.protected = []
        await bench.pass(61000)
        try await bench.onePass()
        await bench.pass(2000)
        #expect(pictures.up.map(\.window) == [bench["b"].number])
        // It moves only with the person
        for command in ["focus right", "focus left"] { bench.command(command); await bench.pass(1000) }
        #expect(focused == "a" && empty(bench, pictures) <= 2, "\(pictures.up)")
        try await bench.finish()
    }

    @Test func freshTwiceASecond() async throws {
        let (bench, pictures) = try await bench()
        let count = pictures.takes.count
        await bench.pass(5000)
        #expect(8 ... 10 ~= pictures.takes.count - count, "\(pictures.takes.count - count)")
        #expect(Set(pictures.takes.suffix(8)) == [bench["b"].number])
        try await bench.finish()
    }

    @Test(arguments: [1, 2, 3], [true, false]) func underTheFingers(_ desk: Int, _ clips: Bool) async throws {
        let (bench, pictures) = try await bench(Self.desks[desk], clips: clips)
        let middle = CGPoint(x: 900, y: 500)
        #expect(workspaceMenuStripPan(.began, translation: 0, velocity: 0, at: middle) == .taken)
        await bench.pass(100) // The first pictures
        for step in 1 ... 60 {
            workspaceMenuStripPan(.changed, translation: CGFloat(-step * 40), velocity: 0, at: middle)
            await bench.pass(16) { check(bench, pictures) }
            await bench.pass(60)
            #expect(empty(bench, pictures) <= 60, "\(step): \(empty(bench, pictures)) \(pictures.up)")
        }
        workspaceMenuStripPan(.ended, translation: -2400, velocity: 0, at: middle)
        await bench.pass(1500) { check(bench, pictures) }
        #expect(empty(bench, pictures) <= 2 && areInPlace(bench, pictures), "\(empty(bench, pictures)) \(pictures.up)")
        try await bench.finish()
    }

    @Test func withSlideThePictureIsBackBelowTheCover() async throws {
        let (bench, pictures) = try await bench(style: .slide)
        for command in ["focus right", "focus left"] {
            bench.command(command)
            await bench.pass(1500) { check(bench, pictures) }
            #expect(empty(bench, pictures) <= 2 && areInPlace(bench, pictures))
        }
        try await bench.finish()
    }
}
