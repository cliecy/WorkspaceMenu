@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// Direction keys over several displays, with real commands on the engine's tree. Each case also mirrored, turned, and with the
/// displays in any order.
@MainActor
@Suite(.serializedGlobally)
struct DirectionCasesTest {
    enum Step {
        case focus(CardinalDirection, Double, String)
        case move(CardinalDirection, Double, String)
        case close(String, String)
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let displays: [CGRect]
        let contents: [DirectionContent]
        let used: [String]
        let from: String
        let steps: [Step]
        let why: String

        init(_ name: String, _ displays: [CGRect], _ contents: [DirectionContent], used: [String] = [], from: String, _ steps: [Step], why: String) {
            (testDescription, self.displays, self.contents, self.used, self.from, self.steps, self.why) = (name, displays, contents, used, from, steps, why)
        }
    }

    init() { setUpWorkspacesForTests() }

    @Test(arguments: cases) func goesWhereOneExpects(_ it: Case) async {
        for var turn in DirectionTurn.all {
            turn.origin = turn(it.displays[0]).origin
            let contents = it.contents.compactMap { turn($0) }
            if contents.count < it.contents.count { continue }
            for order in permutations(Array(it.displays.indices)) {
                let world = DirectionWorld(it.displays.map { turn($0) }, contents, order: order, stacks: turn.quarters % 2 == 0 ? .v : .h)
                for name in it.used + [it.from] { world.focus(name) }
                for (number, step) in it.steps.enumerated() {
                    let expected: String
                    switch step {
                        case .focus(let direction, let second, let end):
                            (world.seconds, expected) = (second, end)
                            await world.run("focus --boundaries all-monitors-outer-frame \(turn(direction).rawValue)")
                        case .move(let direction, let second, let end):
                            (world.seconds, expected) = (second, end)
                            await world.run("move --boundaries all-monitors-outer-frame \(turn(direction).rawValue)")
                        case .close(let name, let end):
                            expected = end
                            world.window(name).closeAxWindow()
                    }
                    #expect(world.now == expected, "\(it.testDescription), step \(number + 1), \(turn), list \(order): \(it.why)")
                    if world.now != expected { return }
                }
            }
        }
        DirectionWorld.clear()
    }

    private func permutations(_ list: [Int]) -> [[Int]] {
        list.count < 2 ? [list] : list.indices.flatMap { index in
            var rest = list
            let first = rest.remove(at: index)
            return permutations(rest).map { [first] + $0 }
        }
    }

    nonisolated static let cases: [Case] = [
        Case("beside beats below", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 217, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: -516, width: 1080, height: 1920)],
             ["a", "b", "c"], from: "c", [.focus(.left, 0, "A:a")],
             why: "A touches C and fills more of its side; B is 191 points away and shows on 324 of 1920 rows"),
        Case("way back, but only right after", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 217, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: -516, width: 1080, height: 1920)],
             ["a", "b", "c"], from: "b", [.focus(.right, 0, "C:c"), .focus(.left, 3, "B:b"), .focus(.right, 4, "C:c"), .focus(.left, 64, "A:a")],
             why: "within 10 s the opposite key returns to the window one left; a minute later geometry decides again: A lies right beside C"),
        Case("the window decides, not the display", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 217, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: -516, width: 1080, height: 1920)],
             ["a", "b", .v("c", "strip", by: [1520, 400])], from: "strip", [.focus(.left, 0, "B:b")],
             why: "the strip's rows 1004-1404 face B on 324 rows and A on 76, less than a third of that, and A does not stand in front of B"),
        Case("side by side, there and back through several windows", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080)],
             [.v("editor", "term", by: [2, 1]), .h("b1", "b2")], used: ["editor"], from: "term", [.focus(.right, 0, "B:b1"), .focus(.right, 1, "B:b2"), .focus(.left, 2, "B:b1"), .focus(.left, 3, "A:term")],
             why: "n times right and n times left ends where one started"),
        Case("side by side, same height", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080)],
             [.v("a1", "a2"), .v("b1", "b2")], used: ["b1", "b2"], from: "a1", [.focus(.right, 0, "B:b1")],
             why: "b2 was used last but does not face the upper window"),
        Case("side by side, several alike", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080)],
             ["a", .v("b1", "b2", by: [1, 2])], used: ["b2", "b1"], from: "a", [.focus(.right, 0, "B:b1")],
             why: "both face the full-height window by at least a quarter, so the one used last, not the larger one"),
        Case("laptop below and to the left", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -200, y: 1080, width: 1512, height: 982)],
             ["a", "b"], from: "a", [.focus(.down, 0, "B:b"), .focus(.up, 60, "A:a"), .focus(.up, 120, "A:a")],
             why: "down leads down and up leads up; today down does nothing and up goes to the laptop"),
        Case("row of three, never jump", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080), CGRect(x: 3840, y: 0, width: 1920, height: 1080)],
             ["a", "b", "c"], from: "a", [.focus(.right, 0, "B:b"), .focus(.right, 1, "C:c"), .focus(.right, 2, "C:c"), .focus(.left, 60, "B:b")],
             why: "the display in between is next; at the end nothing happens"),
        Case("corner contact only", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 1080, width: 1512, height: 982)],
             ["a", "b"], from: "a", [.focus(.right, 0, "B:b"), .focus(.up, 60, "A:a"), .focus(.down, 120, "B:b"), .focus(.left, 180, "A:a")],
             why: "nothing is straight ahead, so the display at the corner; both keys lead there and both lead back"),
        Case("small display between two ultrawides", [CGRect(x: 0, y: 0, width: 3440, height: 1440), CGRect(x: 1079, y: -800, width: 1280, height: 800), CGRect(x: 738, y: -2240, width: 3440, height: 1440)],
             ["a", "b", "c"], used: ["c"], from: "a", [.focus(.up, 0, "B:b"), .focus(.up, 1, "C:c"), .focus(.down, 60, "B:b")],
             why: "nearest before largest and before last use: the small one is not jumped over"),
        Case("tall display beside two equal ones", [CGRect(x: 0, y: 0, width: 1440, height: 2560), CGRect(x: 1440, y: 0, width: 1920, height: 1080), CGRect(x: 1440, y: 1480, width: 1920, height: 1080)],
             [.h("a", .v("up", "low")), "b", "c"], used: ["b", "c"], from: "up", [.focus(.right, 0, "B:b"), .focus(.left, 1, "A:up"), .focus(.down, 60, "A:low"), .focus(.right, 61, "C:c")],
             why: "each window goes to the display it faces, although another one was used last"),
        Case("two equal ones and a full-size window", [CGRect(x: 0, y: 0, width: 1440, height: 2560), CGRect(x: 1440, y: 0, width: 1920, height: 1080), CGRect(x: 1440, y: 1480, width: 1920, height: 1080)],
             ["a", "b", "c"], used: ["b", "c"], from: "a", [.focus(.right, 0, "C:c")],
             why: "same distance, same size: the display used last"),
        Case("two stacked ones left of an upright one", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 1080, width: 1920, height: 1080), CGRect(x: 1920, y: 100, width: 1080, height: 1920)],
             ["a", "b", "c"], used: ["a"], from: "b", [.focus(.right, 0, "C:c"), .focus(.left, 1, "B:b")],
             why: "back to the lower one, although A and B are equally near"),
        Case("a few points of contact do not count", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1024, y: 1075, width: 1024, height: 768), CGRect(x: -2944, y: -5, width: 1920, height: 1080)],
             ["a", "b", "c"], from: "a", [.focus(.left, 0, "C:c")],
             why: "B shares 5 points with A; the same must hold for 0 and 10 points (B at y 1080 or 1070)"),
        Case("hardly farther, but larger", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1280, y: 648, width: 1280, height: 800), CGRect(x: -1956, y: -352, width: 1920, height: 1000)],
             ["a", "b", "c"], from: "a", [.focus(.left, 0, "C:c")],
             why: "B touches and fills 432 rows, C is 36 points away and fills 648: less than 100 points apart counts as equally near, then the larger one"),
        Case("clearly farther, although larger", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1280, y: 648, width: 1280, height: 800), CGRect(x: -2070, y: -352, width: 1920, height: 1000)],
             ["a", "b", "c"], from: "a", [.focus(.left, 0, "B:b")],
             why: "the same with 150 points: now the nearer one wins"),
        Case("small display on an ultrawide", [CGRect(x: 0, y: 0, width: 1080, height: 1920), CGRect(x: 638, y: 1920, width: 5120, height: 1440), CGRect(x: -740, y: -1440, width: 2560, height: 1440)],
             ["a", "b", "c"], from: "b", [.focus(.up, 0, "A:a")],
             why: "A faces only 442 of B's 5120 points, but 41 % of its own side: it counts and must not be jumped over"),
        Case("no display may stay unreachable", [CGRect(x: 0, y: 0, width: 1280, height: 800), CGRect(x: 0, y: -1440, width: 2560, height: 1440), CGRect(x: 1280, y: 800, width: 1920, height: 1080), CGRect(x: -3440, y: 0, width: 3440, height: 1440)],
             ["a", "b", "c", "d"], from: "c", [.focus(.left, 0, "A:a"), .focus(.left, 1, "D:d")],
             why: "by steps 1 and 2 C left goes to D and C up to B, and from both the key to A is the one that leads back to C: A, which touches C at the corner, would be cut off. Step 3 gives C left to A"),
        Case("window hanging over the edge", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080), CGRect(x: 3840, y: 0, width: 1920, height: 1080)],
             [.float("a", CGRect(x: 1000, y: 200, width: 1300, height: 700), over: .none), "b", "c"], from: "a", [.focus(.right, 0, "B:b")],
             why: "the frame is cut to its own display first, otherwise B would not lie beyond the edge"),
        Case("window that faces nothing", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 600, width: 1512, height: 982)],
             [.v("a1", "a2"), "b"], from: "a1", [.focus(.right, 0, "B:b"), .focus(.left, 1, "A:a1")],
             why: "B shares rows with the display, only not with the window: still reached"),
        Case("scrolling row", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080)],
             ["a", .row([("c1", 960), ("c2", 960), ("c3", 1920)], showing: "c3")], from: "a", [.focus(.right, 0, "B:c3"), .focus(.left, 1, "B:c2"), .focus(.left, 2, "B:c1"), .focus(.left, 3, "A:a")],
             why: "lands on the column completely in view; then the row decides first, so no column is shut off"),
        Case("focus and move mixed", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080), CGRect(x: 3840, y: 0, width: 1920, height: 1080)],
             ["a", .h("b", "b2"), .none], from: "a", [.focus(.right, 0, "B:b"), .focus(.right, 1, "B:b2"), .move(.right, 2, "C:b2"), .focus(.left, 3, "B:b"), .focus(.left, 4, "A:a")],
             why: "the entry of a move holds the display left, not the window; nothing is jumped over"),
        Case("remembered window is gone", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 217, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: -516, width: 1080, height: 1920)],
             ["a", .h("b", "b2"), "c"], from: "b2", [.focus(.right, 0, "C:c"), .close("b2", "C:c"), .focus(.left, 2, "B:b")],
             why: "back to the display one left, with the normal landing"),
        Case("empty display", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 217, y: 1080, width: 1512, height: 982), CGRect(x: 1920, y: -516, width: 1080, height: 1920)],
             ["a", .none, "c"], from: "B", [.focus(.right, 0, "C:c"), .focus(.left, 1, "B:-"), .focus(.up, 2, "A:a")],
             why: "an empty display is a start and a target like any other"),
        Case("stack and full screen", [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080), CGRect(x: 3840, y: 0, width: 1920, height: 1080)],
             ["a", .stack(["s1", "s2", "s3"]), .full("f", in: .h("f", .h("c1", "c2")))], used: ["s3", "s2", "s1"], from: "a", [.focus(.right, 0, "B:s1"), .focus(.right, 1, "C:f"), .focus(.left, 2, "B:s1")],
             why: "a stack is one cell, its front window; a full-screen window hides the others"),
    ]
}
