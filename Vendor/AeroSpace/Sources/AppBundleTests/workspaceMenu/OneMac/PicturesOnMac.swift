import AppKit
@testable import AppBundle
@testable import DefiMacOS

/// What stands beside a scrolling row where macOS shows no window: the pictures of `RowFill` on the fake Mac, as `RowPictures` has them on a real one.
/// The small windows lie below those of all apps, and one is up only once there is a picture for it.
@MainActor
final class PicturesOnMac: RowPicturing {
    private let mac: FakeMac
    private let sabotage: Sabotage
    private var images: [CGWindowID: (size: CGSize, at: Micro)] = [:]
    /// A picture that comes after `show` has left its window out is of no use.
    private var wanted: Set<CGWindowID> = []
    private var up: [RowPicture] = []
    private var isGranted = false, askedAt = Micro.min / 2
    /// Captures without an answer yet.
    private var open: [Int: CheckedContinuation<CGSize?, Never>] = [:]
    private var count = 0
    var onPress: ((CGWindowID) -> Void)?
    var onMove: ((CGPoint) -> Void)?

    init(_ mac: FakeMac, _ sabotage: Sabotage) { (self.mac, self.sabotage) = (mac, sabotage) }

    /// macOS is asked in the background every two seconds at most, and the answer counts from the next time on.
    var isAllowed: Bool {
        if mac.habits.allowsPictures, mac.clock.now - askedAt >= 2000.ms {
            askedAt = mac.clock.now
            mac.clock.after(12.ms) { [mac] in mac.main.post("may the program take pictures?") { self.isGranted = mac.habits.allowsPictures } }
        }
        return sabotage.mayTakePictures(isGranted)
    }

    func take(_ window: CGWindowID) async -> Bool {
        wanted.insert(window)
        count += 1
        let number = count
        let size: CGSize? = await withCheckedContinuation { goOn in
            open[number] = goOn
            // No random number, or a run with pictures would not be the one without them
            mac.clock.after((8 + number * 7 % 30).ms) { [mac] in
                let fake = mac.windows[window], size = fake.flatMap { $0.place == .closed || $0.app.traits.refusesPictures ? nil : $0.shown.size }
                mac.main.post("a picture") { self.open.removeValue(forKey: number)?.resume(returning: size) }
            }
        }
        guard let size, wanted.contains(window) else { return false }
        if !sabotage.takesPicture(number) { return true }
        images[window] = (size, mac.clock.now)
        tell()
        return true
    }

    func show(_ pictures: [RowPicture], keeping: Set<CGWindowID>) {
        wanted = keeping.union(pictures.map(\.window))
        up = sabotage.pictures(pictures, up)
        // A picture that a sabotage leaves up still shows something
        images = images.filter { image in wanted.contains(image.key) || up.contains { $0.window == image.key } }
        tell()
    }

    private func tell() {
        mac.showRowViews(up.compactMap { picture in
            guard let image = images[picture.window], !picture.part.isNull, !picture.part.isEmpty else { return nil }
            return FakeMac.RowView(window: picture.window, frame: picture.frame, part: picture.part, size: image.size, takenAt: image.at)
        })
    }

    var overlayWindows: Set<CGWindowID> { Set(mac.rowViews.keys.map { $0 + FakeMac.RowView.numbers }) }

    /// The run is over. Whoever waits goes on.
    func finish() {
        let open = open
        self.open = [:]
        for goOn in open.values { goOn.resume(returning: nil) }
    }
}

extension FakeMac {
    /// A small window of the program, below those of all apps. It shows what another window looked like a moment ago, where that one would stand.
    struct RowView: Equatable {
        /// The numbers of these windows begin here.
        static let numbers: UInt32 = 1_000_000

        let window: UInt32
        /// Where all of it would be, and the part that is on the screen.
        let frame, part: CGRect
        /// How large the window was when macOS took the picture.
        let size: CGSize
        let takenAt: Micro
    }

    /// Where a person sees this one and can click it: no window lies over it there.
    func openPoint(of view: RowView) -> CGPoint? {
        let steps = [0.5, 0.1, 0.9, 0.3, 0.7] as [CGFloat]
        return steps.flatMap { y in steps.map { x in CGPoint(x: view.part.minX + view.part.width * x, y: view.part.minY + view.part.height * y) } }.first { window(at: $0) == nil }
    }

    /// The one that lies there, if no window of an app does.
    func rowView(at point: CGPoint) -> RowView? {
        window(at: point) == nil ? rowViews.values.sorted { $0.window < $1.window }.first { $0.part.contains(point) } : nil
    }
}
