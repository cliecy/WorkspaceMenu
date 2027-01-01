import Common
import CoreGraphics
import Foundation
import Testing

/// The file a restart reads, which window is which in it, and how a saved tree and the one on screen come together.
struct SavedArrangementTest {
    // MARK: The file

    private static func tiles(_ sizes: [Double], _ windows: [Int], vertical: Bool = false) -> LayoutShape {
        .tiles(vertical: vertical, weighted: zip(sizes, windows).map { LayoutShapePart(weight: $0, shape: .slot($1)) })
    }

    private static let recipes: [LayoutRecipe] = [
        .columns, .rows, .grid(stacked: nil), .grid(stacked: true), .main, .mainTop, .centered(stacked: nil), .centered(stacked: false), .maximize,
        .followScreen, .evenSplit, .customColumns([0.5, 0.25, 0.25]), .customSlots([CGRect(x: 0, y: 0, width: 0.3, height: 1), CGRect(x: 0.3, y: 0, width: 0.7, height: 1)]),
    ]

    /// Something of everything.
    private static let rich: SavedArrangement = {
        let windows = [
            SavedWindow(id: 11, pid: 101, bundleId: "com.example.\"quoted\"", workspace: "1", frame: CGRect(x: -5.5, y: 25, width: 960, height: 1000), title: 0xFFFF_FFFF),
            SavedWindow(id: 12, pid: 101, bundleId: "com.example.a", workspace: "1", floating: true, float: .hand, maximized: true, before: CGRect(x: 1, y: 2, width: 300, height: 400)),
            SavedWindow(id: 13, pid: 102, workspace: "2", floating: true, float: .dialog),
            SavedWindow(id: 14, pid: 102, workspace: "窗口 | \"2\"", frame: CGRect(x: 0, y: 0, width: 1, height: 1), floating: true, float: .rule),
            SavedWindow(id: 15, pid: 103, workspace: "1", maximized: true, overGaps: true, minimized: true),
        ]
        var workspaces = recipes.enumerated().map { index, recipe in
            SavedWorkspace(name: "r\(index)", layout: recipe, tree: tiles([1, 2], [21, 22]), order: [22, 21, 23], recent: [21])
        }
        workspaces.append(SavedWorkspace(
            name: "1", root: LayoutRoot(vertical: true), followsDisplay: true,
            tree: .tiles(vertical: true, weighted: [
                LayoutShapePart(weight: 700.1234, shape: .slot(11)),
                LayoutShapePart(weight: 353.8766, shape: .accordion(vertical: false, [.slot(15), tiles([640, 1280], [16, 17], vertical: true)])),
            ]), whole: tiles([700.1234, 353.8766], [11, 18]), recent: [12, 11],
            scroll: SavedScroll(columns: [.init(windows: [11, 15], focused: 1, focusedHere: 0, width: 0.5, widthBefore: 0.6, ownWidthAlone: true, heights: [0.3, 0.7]), .init(windows: [16])],
                                focusedColumn: 0, offset: 0.25, view: "centered", portrait: true, away: [15])))
        workspaces.append(SavedWorkspace(name: "窗口 | \"2\"", keeps: false))
        return SavedArrangement(boot: 1_790_000_000.25, session: "A1B2/100022", saved: Date(timeIntervalSince1970: 1_800_000_000), salt: .max, focus: SavedFocus(workspace: "1", window: 11),
                                displays: [SavedDisplay(uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230", name: "Wide", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), shows: "1", workspaces: ["1", "r0"]),
                                           SavedDisplay(name: "", frame: CGRect(x: 1920, y: -367, width: 1080, height: 1920), shows: "2")],
                                workspaces: workspaces, windows: windows)
    }()

    @Test func everythingIsReadAsItWasWritten() {
        #expect(SavedArrangement.decode(Self.rich.encoded()) == Self.rich)
        #expect(SavedArrangement.decode(SavedArrangement(salt: 3).encoded())?.windows == [])
        let lines = String(decoding: Self.rich.encoded(), as: UTF8.self).split(separator: "\n")
        #expect(lines.count == 1 + 3 * 2 + Self.rich.windows.count + Self.rich.workspaces.count + Self.rich.displays.count + 1, "One line each")
    }

    /// A copy of what 2.x writes and reads.
    private struct OldRecord: Codable, Equatable {
        struct Entry: Codable, Equatable {
            var id: UInt64
            var pid: Int32
            var bundleId: String?
            var workspace: String
            var frame: CGRect?
            var floating: Bool?
        }

        var version = 1
        var boot: TimeInterval
        var saved: Date
        var windows: [Entry]
    }

    @Test func filesOfEarlierVersionsAreReadAndTheOtherWayRound() throws {
        let old = OldRecord(boot: 5, saved: Date(timeIntervalSince1970: 1_700_000_000), windows: [
            .init(id: 1, pid: 2, bundleId: "a", workspace: "3", frame: CGRect(x: 1, y: 2, width: 300, height: 400), floating: true),
            .init(id: 2, pid: 2, workspace: "4"),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let read = try #require(SavedArrangement.decode(try encoder.encode(old)))
        #expect(read.boot == 5 && read.workspaces.isEmpty && read.displays.isEmpty && read.focus == nil)
        #expect(read.windows == [SavedWindow(id: 1, pid: 2, bundleId: "a", workspace: "3", frame: CGRect(x: 1, y: 2, width: 300, height: 400), floating: true),
                                 SavedWindow(id: 2, pid: 2, workspace: "4")])
        // Going back to 2.x keeps what it knows
        let back = try JSONDecoder().decode(OldRecord.self, from: Self.rich.encoded())
        #expect(back.boot == Self.rich.boot && back.version == 1 && back.windows.map(\.id) == [11, 12, 13, 14, 15])
        #expect(back.windows.map(\.floating) == [nil, true, nil, true, nil], "Dialogs float by themselves there")
    }

    @Test func whatALaterVersionAddsIsIgnored() {
        var text = String(decoding: Self.rich.encoded(), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"keeps\":", with: "\"new\":{\"a\":[1]},\"keeps\":").replacingOccurrences(of: "\"pid\":", with: "\"new\":[2],\"pid\":")
        #expect(SavedArrangement.decode(Data(text.utf8)) == Self.rich)
        // A scrolling workspace whose columns look different now, a layout and a reason nobody knows
        text = text.replacingOccurrences(of: "\"columns\":[{", with: "\"columns\":[7,{").replacingOccurrences(of: "\"kind\":\"rows\"", with: "\"kind\":\"spiral\"")
            .replacingOccurrences(of: "\"float\":\"rule\"", with: "\"float\":\"whim\"")
        var expected = Self.rich
        expected.workspaces[Self.recipes.count].scroll?.columns.insert(.init(windows: []), at: 0) // Only that column is lost
        expected.workspaces[1].layout = nil
        expected.windows[3].float = nil
        #expect(SavedArrangement.decode(Data(text.utf8)) == expected)
        #expect(SavedArrangement.decode(Data(text.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)) == nil, "Another format")
    }

    @Test func aBrokenPartCostsOnlyItself() {
        let lines = String(decoding: Self.rich.encoded(), as: UTF8.self).components(separatedBy: "\n")
        for index in lines.indices where !lines[index].isEmpty {
            for broken in [String(lines[index].dropLast(3)), "", "\u{0}\u{1}", lines[index].replacingOccurrences(of: ":", with: ";")] {
                var text = lines
                text[index] = broken
                guard let read = SavedArrangement.decode(Data(text.joined(separator: "\n").utf8)) else { Issue.record("Nothing is left without line \(index)"); continue }
                #expect(read.windows.count >= Self.rich.windows.count - 1 && read.windows.allSatisfy(Self.rich.windows.contains), "line \(index)")
                #expect(read.workspaces.count >= Self.rich.workspaces.count - 1 && read.workspaces.allSatisfy(Self.rich.workspaces.contains), "line \(index)")
                #expect(read.displays.count >= Self.rich.displays.count - 1 && read.displays.allSatisfy(Self.rich.displays.contains), "line \(index)")
                let lost = Self.rich.windows.count + Self.rich.workspaces.count + Self.rich.displays.count - read.windows.count - read.workspaces.count - read.displays.count
                #expect(lost <= 1 && (read.boot == Self.rich.boot || index == 0), "line \(index)")
            }
        }
        #expect(SavedArrangement.decode(Data()) == nil && SavedArrangement.decode(Data("{\"broken\":".utf8)) == nil && SavedArrangement.decode(Data("[]".utf8)) == nil)
    }

    /// The disk was full, or a program that knows nothing of this wrote into it.
    @Test func halfAFileAndNoise() {
        let data = Self.rich.encoded()
        var windows = 0
        for length in Array(stride(from: 0, to: data.count, by: 7)) + [data.count] {
            guard let read = SavedArrangement.decode(data.prefix(length)) else { continue }
            #expect(read.windows.count >= windows && read.windows.allSatisfy(Self.rich.windows.contains), "The first \(length) bytes")
            windows = read.windows.count
        }
        #expect(windows == Self.rich.windows.count)
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 400 {
            var noisy = data
            for _ in 0 ..< 3 { noisy[Int.random(in: 0 ..< data.count, using: &random)] = UInt8.random(in: 0 ... 255, using: &random) }
            // Nothing in it may stop the program later
            guard let read = SavedArrangement.decode(noisy) else { continue }
            #expect(read.windows.allSatisfy { $0.id > 0 && !$0.workspace.isEmpty && $0.frame?.isInfinite != true })
            #expect(read.workspaces.allSatisfy { Set($0.tree?.slots ?? []).count == $0.tree?.slots.count ?? 0 })
            _ = read.fromAnotherSession
            #expect(SavedArrangement.decode(read.encoded()) != nil)
        }
    }

    @Test func impossibleValuesAreNoValues() {
        let text = #"{"version":1,"boot":5,"windows":[{"id":0,"pid":1,"workspace":"1"},{"id":-4,"pid":1,"workspace":"1"},"# +
            #"{"id":18446744073709551615,"pid":1,"workspace":"1"},{"id":3,"pid":1,"workspace":""},{"id":4,"pid":1,"workspace":"1","frame":[[1e300,0],[5,5]]},"# +
            #"{"id":5,"pid":1,"workspace":"1","frame":[[0,0],[-5,5]]},{"id":5,"pid":9,"workspace":"9"}],"# +
            #""workspaces":[{"name":"1","keeps":true,"tree":{"tiles":"h","of":[{"size":-1,"window":4},{"size":600,"window":4},{"size":600,"window":5},{"of":[]}]}}]}"#
        let read = SavedArrangement.decode(Data(text.utf8))
        #expect(read?.windows == [SavedWindow(id: 4, pid: 1, workspace: "1"), SavedWindow(id: 5, pid: 1, workspace: "1")])
        #expect(read?.workspaces.first?.tree == Self.tiles([600, 600], [4, 5]), "The one with a broken size is as large as the others")
    }

    @Test func titlesCanBeComparedButNotRead() {
        let hash = SavedArrangement.hash(title: "Letter to the bank.pdf", salt: 1)
        #expect(hash != nil && hash == SavedArrangement.hash(title: "Letter to the bank.pdf", salt: 1))
        #expect(hash != SavedArrangement.hash(title: "Letter to the bank.pdf", salt: 2) && hash != SavedArrangement.hash(title: "Letter to the bank", salt: 1))
        #expect(SavedArrangement.hash(title: "", salt: 1) == nil)
    }

    // MARK: Which window is which

    private let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]

    private func saved(_ id: UInt64, pid: Int32 = 100, _ app: String? = "a", title: UInt32? = nil, x: CGFloat = 0, width: CGFloat = 800, float: SavedWindow.Float? = nil) -> SavedWindow {
        SavedWindow(id: id, pid: pid, bundleId: app, workspace: "1", frame: CGRect(x: x, y: 25, width: width, height: 600), float: float, title: title)
    }

    private func found(_ id: UInt64, pid: Int32 = 100, _ app: String? = "a", title: UInt32? = nil, x: CGFloat = 0, width: CGFloat = 800, dialog: Bool = false) -> FoundWindow {
        FoundWindow(id: id, pid: pid, bundleId: app, frame: CGRect(x: x, y: 25, width: width, height: 600), title: title, isDialog: dialog)
    }

    /// The saved number for each found one.
    private func recognise(_ found: [FoundWindow], _ saved: [SavedWindow], shown: Set<UInt64>? = nil, running: Set<Int32> = []) -> [UInt64: UInt64] {
        SavedArrangement.recognise(found, among: saved, shown: shown, screens: screens, isRunning: { running.contains($0.pid) }).mapValues(\.id)
    }

    @Test func theSameNumberOfTheSameProcess() {
        #expect(recognise([found(1), found(2, pid: 200, "b")], [saved(1), saved(2)], running: [100]) == [1: 1], "The other number belongs to another app now")
        #expect(recognise([found(1, nil), found(2)], [saved(1), saved(2, nil)]) == [1: 1, 2: 2], "Not every program has an identifier")
        #expect(recognise([found(1, "b")], [saved(1)]).isEmpty)
        #expect(recognise([found(5)], [saved(1)], running: [100]).isEmpty, "Another window of an app that still runs is a new one")
    }

    @Test func anotherTabOfTheSameWindow() {
        #expect(recognise([found(5)], [saved(1)], shown: [5], running: [100]) == [5: 1])
        #expect(recognise([found(5)], [saved(1)], shown: [1, 5], running: [100]).isEmpty, "Both are there")
        #expect(recognise([found(5, x: 300)], [saved(1)], shown: [5], running: [100]).isEmpty, "Somewhere else")
        #expect(recognise([found(5, x: 1919)], [saved(1, x: 300)], shown: [5], running: [100]) == [5: 1], "A crash left it in its corner")
        #expect(recognise([found(5)], [saved(1)], running: [100]).isEmpty, "Nobody knows what is shown")
    }

    @Test func anAppThatWasStartedAgain() {
        // The title says it, whatever the order, the size and the place
        #expect(recognise([found(11, pid: 200, title: 7, x: 500), found(12, pid: 200, title: 8, width: 300)], [saved(1, title: 8, x: 500), saved(2, title: 7, width: 300)]) == [11: 2, 12: 1])
        // Then the size, then the place
        #expect(recognise([found(11, pid: 200, width: 500), found(12, pid: 200, width: 800)], [saved(1, width: 790), saved(2, width: 520)]) == [11: 2, 12: 1])
        #expect(recognise([found(11, pid: 200, x: 500), found(12, pid: 200, x: 10)], [saved(1, x: 0), saved(2, x: 510)]) == [11: 2, 12: 1])
        // All the same: in the order of their numbers, every time
        for _ in 0 ..< 5 { #expect(recognise([found(13, pid: 200), found(11, pid: 200), found(12, pid: 200)], [saved(3), saved(1), saved(2)]) == [11: 1, 12: 2, 13: 3]) }
        // More windows than before, and fewer
        #expect(recognise([found(11, pid: 200, title: 9), found(12, pid: 200, title: 8)], [saved(1, title: 8)]) == [12: 1])
        #expect(recognise([found(11, pid: 200, title: 8)], [saved(1, title: 9), saved(2, title: 8)]) == [11: 2])
        // A dialog doesn't take a window's place, and another app never does
        #expect(recognise([found(11, pid: 200, dialog: true), found(12, pid: 200, "b"), found(13, pid: 200, nil)], [saved(1), saved(2, nil)]).isEmpty)
        #expect(recognise([found(11, pid: 200, dialog: true)], [saved(1), saved(2, float: .dialog)]) == [11: 2])
    }

    @Test func numbersOfAnotherSessionMeanNothing() {
        let before = Self.rich, after = before.fromAnotherSession
        #expect(after.windows.allSatisfy { $0.pid == 0 && $0.id > 1 << 40 } && Set(after.windows.map(\.id)).count == before.windows.count)
        let numbers = Dictionary(uniqueKeysWithValues: zip(before.windows.map(\.id), after.windows.map(\.id)))
        #expect(after.focus?.window == numbers[11] && after.workspaces.last?.name == before.workspaces.last?.name)
        #expect(after.renumbered(Dictionary(uniqueKeysWithValues: numbers.map { ($0.value, $0.key) })).workspaces == before.workspaces)
        #expect(SavedArrangement.decode(after.encoded()) == after, "They can be saved again before anyone came back")
    }

    @Test func displays() {
        let wide = SavedDisplay(name: "Wide", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), shows: "1")
        let left = SavedDisplay(name: "Same", frame: CGRect(x: -1000, y: 0, width: 1000, height: 1000), shows: "2")
        let right = SavedDisplay(name: "Same", frame: CGRect(x: 1920, y: 0, width: 1000, height: 1000), shows: "3")
        func shows(_ now: [SavedDisplay], _ saved: [SavedDisplay]) -> [String?] {
            let found = SavedArrangement.recognise(now.map { ($0.uuid, $0.name, $0.frame) }, among: saved)
            return now.indices.map { found[$0].map { saved[$0].shows } }
        }
        #expect(shows([right, wide, left], [wide, left, right]) == ["3", "1", "2"])
        #expect(shows([wide], [left, right, wide]) == ["1"])
        // Moved, another resolution, another display in the same place
        #expect(shows([SavedDisplay(name: "Wide", frame: CGRect(x: 5, y: 5, width: 800, height: 600), shows: "")], [left, right, wide]) == ["1"])
        #expect(shows([SavedDisplay(name: "New", frame: right.frame, shows: "")], [wide, left, right]) == ["3"])
        #expect(shows([SavedDisplay(name: "New", frame: CGRect(x: 0, y: 0, width: 5, height: 5), shows: "")], [left, wide]) == ["1"], "The main one first")
        #expect(shows([wide, left], []) == [nil, nil])
        // One that had been away comes back by its name only: a projector doesn't show what was on the display at home
        var home = right
        (home.name, home.isAway) = ("Home", true)
        #expect(shows([wide, SavedDisplay(name: "Projector", frame: home.frame, shows: "")], [wide, home]) == ["1", nil])
        #expect(shows([wide, SavedDisplay(name: "Home", frame: left.frame, shows: "")], [wide, home]) == ["1", "3"])
        // Two of a model: macOS renames the one that stays, and moves it to where the main one was
        func twin(_ uuid: String, _ name: String, x: CGFloat, shows: String = "") -> SavedDisplay {
            SavedDisplay(uuid: uuid, name: name, frame: CGRect(x: x, y: 0, width: 1920, height: 1080), shows: shows)
        }
        let twins = [twin("A", "Twin (1)", x: 0, shows: "1"), twin("B", "Twin (2)", x: 1920, shows: "2")]
        #expect(shows([twin("B", "Twin", x: 0)], twins) == ["2"])
        #expect(shows([twin("B", "Twin (1)", x: 0), twin("A", "Twin (2)", x: 1920)], twins) == ["2", "1"])
        #expect(shows([twin("C", "Twin (1)", x: 0)], twins) == ["1"], "Behind another port it may have another number")
    }

    // MARK: Two trees

    private func bringing(_ arriving: Set<Int>, _ current: LayoutShape?, _ saved: LayoutShape) -> LayoutShape? {
        .bringing(arriving, into: current, from: saved, root: LayoutRoot())
    }

    private static func row(_ parts: (Double, LayoutShape)...) -> LayoutShape { .tiles(vertical: false, weighted: parts.map { LayoutShapePart(weight: $0, shape: $1) }) }
    private static func column(_ parts: (Double, LayoutShape)...) -> LayoutShape { .tiles(vertical: true, weighted: parts.map { LayoutShapePart(weight: $0, shape: $1) }) }

    @Test func windowsComeBackInAnyOrder() {
        // 1 | 2 over 3 | (4 in front of 5)
        let saved = Self.row((800, .slot(1)), (500, Self.column((700, .slot(2)), (354, .slot(3)))), (620, .accordion(vertical: false, [.slot(4), .slot(5)])))
        for order in [[1, 2, 3, 4, 5], [5, 4, 3, 2, 1], [3, 5, 1, 2, 4], [2, 4, 5, 3, 1]] {
            var tree: LayoutShape?
            for window in order { tree = bringing([window], tree, saved) }
            #expect(tree?.isAbout(saved) == true, "\(order)")
            #expect(bringing(Set(order.prefix(3)), nil, saved).flatMap { bringing(Set(order.suffix(2)), $0, saved) }?.isAbout(saved) == true, "\(order)")
        }
    }

    @Test func aTreeTheUserHasChangedStaysAsItIs() {
        let saved = Self.row((640, .slot(1)), (640, .slot(2)), (640, .slot(3)))
        // Resized meanwhile: that stays, and the one that is back gets its share of the whole
        let resized = bringing([3], Self.row((1400, .slot(1)), (520, .slot(2))), saved)
        #expect(resized?.slots == [1, 2, 3])
        guard case .tiles(false, let parts)? = resized else { Issue.record("\(resized as Any)"); return }
        #expect(abs(parts[0].weight / parts[1].weight - 1400.0 / 520) < 1e-9 && abs(parts[2].weight / parts.reduce(0) { $0 + $1.weight } - 1 / 3.0) < 1e-9)
        // Swapped or split another way: as many are in front of it as before, and its part is as large
        #expect(bringing([3], Self.row((960, .slot(2)), (960, .slot(1))), saved)?.isAbout(Self.row((1, .slot(2)), (1, .slot(1)), (1, .slot(3)))) == true)
        #expect(bringing([2], Self.row((960, .slot(3)), (960, .slot(1))), saved)?.slots == [3, 2, 1])
        #expect(bringing([1], Self.column((500, .slot(3)), (500, .slot(2))), saved)?.isAbout(Self.row((1, .slot(1)), (2, Self.column((1, .slot(3)), (1, .slot(2)))))) == true)
        // New windows stay behind the one they follow
        #expect(bringing([2], Self.row((640, .slot(1)), (640, .slot(9)), (640, .slot(3))), saved)?.slots == [1, 9, 2, 3])
        #expect(bringing([1, 2], Self.row((640, .slot(9))), saved)?.slots == [1, 9, 2])
        #expect(bringing([7], Self.row((640, .slot(9))), saved) == Self.row((640, .slot(9))), "Nothing of it is known here")
    }

    /// One comes back out of a tree that the user has rearranged since. `saved` is 1 | 2 over 3 over 4, and 2 is a third of
    /// its stack.
    @Test func aWindowGoesBackToThoseItWasWith() {
        let saved = Self.row((500, .slot(1)), (500, Self.column((300, .slot(2)), (300, .slot(3)), (300, .slot(4)))))
        func check(_ slot: Int, _ current: LayoutShape, gone: Set<Int> = [], _ expected: LayoutShape, sourceLocation: SourceLocation = #_sourceLocation) {
            let back = LayoutShape.bringing([slot], into: current, from: saved, root: LayoutRoot(), gone: gone)
            #expect(back?.isAbout(expected) == true, "\(back as Any)", sourceLocation: sourceLocation)
        }
        let one = LayoutShape.slot(1), three = LayoutShape.slot(3), four = LayoutShape.slot(4), new = LayoutShape.slot(9), two = LayoutShape.slot(2)
        // The stack is on the other side, or in another order
        check(2, Self.row((1, Self.column((1, three), (1, four))), (1, one)), Self.row((1, Self.column((1, two), (1, three), (1, four))), (1, one)))
        check(3, Self.row((1, one), (1, Self.column((1, four), (1, two)))), Self.row((1, one), (1, Self.column((1, four), (1, three), (1, two)))))
        // Only one is left of it, and it has moved
        check(2, Self.row((1, three), (1, one)), gone: [4], Self.row((1, Self.column((1, two), (1, three))), (1, one)))
        // A new window has joined it
        check(2, Self.row((1, Self.column((2, three), (1, new), (1, four))), (1, one)), Self.row((1, Self.column((1.5, two), (2, three), (1, new), (1, four))), (1, one)))
        // The others of the stack are columns now
        check(3, Self.row((1, two), (1, one), (1, four)), Self.row((1, Self.column((1, two), (1, three))), (1, one), (1, four)))
        // The stack is gone: 2 takes its part. 1 was the column beside it, whatever the stack is now
        check(2, Self.column((1, one), (1, new)), gone: [3, 4], Self.row((1, Self.column((1, one), (1, new))), (1, two)))
        check(1, Self.column((1, four), (1, three), (1, two)), Self.row((1, one), (1, Self.column((1, four), (1, three), (1, two)))))
        // None of the others is left. The column on the left is another window now
        check(3, new, gone: [1, 2, 4], Self.row((1, new), (1, three)))
        check(1, new, gone: [2, 3, 4], Self.row((1, one), (1, new)))
        check(3, new, Self.row((1, three), (1, new)))
    }

    @Test func anOrderWithSomeMissing() {
        #expect([5, 6].bringing([1, 3], by: [1, 5, 3, 6]) == [1, 5, 3, 6])
        #expect([6, 5].bringing([1, 3], by: [1, 5, 3, 6]) == [1, 6, 3, 5])
        #expect([Int]().bringing([3, 1], by: [1, 2, 3]) == [1, 3])
        #expect([9].bringing([1], by: [1, 2]) == [1, 9] && [1].bringing([1, 7], by: [1, 2]) == [1])
        #expect([9].bringing([2], by: [1, 2]) == [2, 9] && [9].bringing([2], by: [1, 2], gone: [1]) == [9, 2])
    }

    @Test func aKeptLayoutTakesItsWindowsBack() {
        let before = SavedWorkspace(name: "1", layout: .main, tree: Self.row((1300, .slot(1)), (620, Self.column((700, .slot(2)), (354, .slot(3))))), order: [1, 2, 3], recent: [3, 1, 2])
        var now = SavedWorkspace(name: "1", layout: .main)
        for window: UInt64 in [3, 1, 2] { now = now.bringing([window], from: before, portrait: false, settled: now.tree) }
        #expect(now.order == before.order && now.recent == before.recent)
        guard case .tiles(false, let parts)? = now.tree, case .tiles(true, let stack) = parts[1].shape else { Issue.record("\(now.tree as Any)"); return }
        #expect(abs(parts[0].weight / parts[1].weight - 1300.0 / 620) < 1e-9 && abs(stack[0].weight / stack[1].weight - 700.0 / 354) < 1e-9)
        // Another layout since: its own proportions
        let other = SavedWorkspace(name: "1", layout: .columns).bringing([1, 2, 3], from: before, portrait: false, settled: nil)
        #expect(other.tree?.slots == [1, 2, 3] && other.tree?.hasStructure(of: LayoutRecipe.columns.shape(of: [1, 2, 3], portrait: false)!) == true)
        guard case .tiles(_, let even)? = other.tree else { return }
        #expect(Set(even.map(\.weight)).count == 1)
        // A workspace that keeps no layout any more has no tree
        #expect(SavedWorkspace(name: "1", keeps: false).bringing([1], from: before, portrait: false, settled: nil).tree == nil)
    }

    @Test func whatIsMissingStaysInTheFile() {
        let before = SavedArrangement(
            salt: 1, displays: [SavedDisplay(name: "Wide", frame: screens[0], shows: "1", workspaces: ["1", "2"])],
            workspaces: [SavedWorkspace(name: "1", tree: Self.tiles([3, 1], [1, 2]), recent: [1, 2]), SavedWorkspace(name: "2", layout: .columns, tree: Self.tiles([1], [3]), order: [3], recent: [3])],
            windows: [saved(1), saved(2), SavedWindow(id: 3, pid: 100, workspace: "2"), SavedWindow(id: 4, pid: 100, workspace: "1", minimized: true)])
        let now = SavedArrangement(
            salt: 1, displays: [SavedDisplay(name: "Wide", frame: screens[0], shows: "5", workspaces: ["5", "1"])],
            workspaces: [SavedWorkspace(name: "1", tree: Self.tiles([1], [2]), recent: [2]), SavedWorkspace(name: "5", tree: Self.tiles([1], [9]), recent: [9])],
            windows: [saved(2), SavedWindow(id: 9, pid: 100, workspace: "5")])
        let whole = now.keeping(before.windows, from: before)
        #expect(whole.windows.map(\.id) == [2, 9, 1, 3, 4] && whole.displays == now.displays)
        #expect(whole.workspaces.first { $0.name == "1" }?.tree == Self.tiles([3, 1], [1, 2]))
        #expect(whole.workspaces.first { $0.name == "2" } == before.workspaces[1])
        #expect(now.keeping([], from: before) == now && now.keeping([saved(2)], from: before) == now)
    }
}
