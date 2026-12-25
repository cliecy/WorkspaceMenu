import AppKit

/// Fingers from a file in place of the trackpad, for the lab: nobody has to swipe, and every run is the same. Off unless
/// `defaults write local.cliecy.WorkspaceMenu playedSwipes <file>` was set when the app started. The file is played once each time
/// it is written.
///
/// One line for each word of the trackpad: milliseconds since the first, and how far three fingers have gone in widths of the
/// trackpad, to the right positive. They lift at the last line. Lines that begin with # say nothing.
@MainActor
final class PlayedGestures: GestureListening {
    struct Word: Equatable {
        var at: TimeInterval, x: CGFloat
    }

    private let handler: GestureHandler
    private let file: URL
    private var written: Date?
    private var timer: Timer?
    private var number = 0

    static var file: URL? { UserDefaults.standard.string(forKey: "playedSwipes").map { URL(fileURLWithPath: $0) } }

    init(_ file: URL, _ handler: @escaping GestureHandler) {
        (self.file, self.handler) = (file, handler)
        written = Self.written(file)
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        number += 1
    }

    /// Nil for a line that can't be read, or times that go back: half a swipe would be taken for a whole one.
    static func words(_ text: String) -> [Word]? {
        var words: [Word] = []
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let parts = line.split(separator: " ").map { Double($0) }
            guard parts.count == 2, let time = parts[0], let x = parts[1], time.isFinite, x.isFinite, time >= 0, time / 1000 >= words.last?.at ?? 0 else { return nil }
            words.append(Word(at: time / 1000, x: x))
        }
        return words.isEmpty ? nil : words
    }

    /// Three fingers side by side.
    static func fingers(at x: CGFloat, isNew: Bool) -> [TrackpadSwipe.Finger] {
        (0 ..< 3).map { (index: Int) in TrackpadSwipe.Finger(id: AnyHashable(index), x: 0.35 + 0.15 * CGFloat(index) + x, y: 0.4, isNew: isNew) }
    }

    private static func written(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    /// Plays the file if it was written since the last look.
    func look() {
        let now = Self.written(file)
        if now == written { return }
        written = now
        guard let text = try? String(contentsOf: file, encoding: .utf8), let words = Self.words(text) else { return }
        play(words)
    }

    /// The words come at their own times, also when one before was late: a trackpad doesn't wait either.
    func play(_ words: [Word]) {
        number += 1
        let current = number, start = ProcessInfo.processInfo.systemUptime + 0.05
        for (index, word) in words.enumerated() {
            let fingers = Self.fingers(at: word.x, isNew: index == 0), isLast = index == words.count - 1
            let deadline = DispatchTime(uptimeNanoseconds: UInt64((start + word.at) * 1e9))
            DispatchQueue.main.asyncAfter(deadline: deadline, qos: .userInteractive, flags: .enforceQoS) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.number == current else { return }
                    self.handler(fingers, "played", start + word.at)
                    if isLast { self.handler([], "played", start + word.at) }
                }
            }
        }
    }
}
