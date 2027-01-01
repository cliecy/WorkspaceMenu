import AppKit

// What the trackpad gestures do. The same actions as the mouse buttons, chosen from the same list: a swipe or a tap with
// three or four fingers, also with ⌃, ⌥ or ⇧ held. Nothing is held back from macOS, which may use the same swipes.

enum TrackpadMode: String, CaseIterable, Sendable {
    case workspaces, custom, off

    var title: String {
        switch self {
        case .workspaces: return tr("Workspaces", "工作区")
        case .custom: return tr("Custom", "自定义")
        case .off: return tr("Off", "关闭")
        }
    }

    var symbol: String {
        switch self {
        case .workspaces: return "hand.draw"
        case .custom: return "slider.horizontal.3"
        case .off: return "nosign"
        }
    }
}

struct TrackpadGesture: Hashable, Sendable {
    /// Three or four.
    let fingers: Int
    /// Nil for a tap.
    let direction: MouseDirection?
    var modifiers: MouseModifiers = []

    static let left = TrackpadGesture(fingers: 3, direction: .left)
    static let right = TrackpadGesture(fingers: 3, direction: .right)
    /// The ones that always have a row.
    static let usual: [TrackpadGesture] = [.left, .right]

    init(fingers: Int, direction: MouseDirection?, modifiers: MouseModifiers = []) {
        self.fingers = fingers
        self.direction = direction
        self.modifiers = modifiers
    }

    /// "3.left", "ctrl-alt-4.tap".
    init?(rawValue: String) {
        let parts = rawValue.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let front = parts[0].split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let last = front.last, let fingers = Int(last), (3...4).contains(fingers),
              let modifiers = MouseModifiers(names: Array(front.dropLast())) else { return nil }
        let direction = MouseDirection(rawValue: parts[1])
        guard direction != nil || parts[1] == "tap" else { return nil }
        self.init(fingers: fingers, direction: direction, modifiers: modifiers)
    }

    var rawValue: String { (modifiers.names + ["\(fingers)"]).joined(separator: "-") + "." + (direction?.rawValue ?? "tap") }
    var isUsual: Bool { Self.usual.contains(self) }
    var isHorizontal: Bool { direction == .left || direction == .right }

    var title: String {
        let fingers = self.fingers == 3 ? tr("Three fingers", "三指") : tr("Four fingers", "四指")
        let way = direction.map { " " + $0.symbol } ?? tr(", tap", "轻点")
        return (modifiers.isEmpty ? "" : Shortcut.symbols(modifiers.flags) + " ") + fingers + way
    }

    /// As VoiceOver says it: the direction in a word instead of an arrow.
    var spoken: String {
        guard let direction else { return title }
        let plain = title.replacingOccurrences(of: " " + direction.symbol, with: "")
        return tr("\(plain), \(direction.title.lowercased())", "\(plain)向\(direction.title)")
    }

    fileprivate var place: (Int, Int, Int, Int) {
        let ways: [MouseDirection] = [.left, .right, .up, .down]
        return (isUsual ? 0 : 1, fingers, direction.flatMap(ways.firstIndex(of:)) ?? ways.count, modifiers.rawValue)
    }
}

/// What all gestures do, as it is stored: one dictionary of strings. What this version doesn't know stays in it, unused.
struct TrackpadBindings: Equatable, Codable, Sendable, CustomBindings {
    /// A usual gesture is here only while it does something, another one as long as it has a row.
    private var stored: [String: String] = [:]

    static let off = TrackpadBindings()
    /// Content follows the fingers: to the left comes the next one.
    static let workspaces: TrackpadBindings = {
        var bindings = TrackpadBindings()
        bindings[.left] = .followRow
        bindings[.right] = .followRow
        return bindings
    }()

    private init() {}

    init(from decoder: Decoder) throws {
        stored = try decoder.singleValueContainer().decode(StoredStrings.self).values
        for gesture in TrackpadGesture.usual where stored[gesture.rawValue] == MouseButtonAction.passThrough.rawValue {
            stored[gesture.rawValue] = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stored)
    }

    subscript(gesture: TrackpadGesture) -> MouseButtonAction {
        get { stored[gesture.rawValue].flatMap(MouseButtonAction.init(rawValue:)) ?? .passThrough }
        set { stored[gesture.rawValue] = newValue == .passThrough && gesture.isUsual ? nil : newValue.rawValue }
    }

    /// Everything with a row: three fingers left and right, then what was added.
    var gestures: [TrackpadGesture] {
        Set(stored.keys.compactMap(TrackpadGesture.init(rawValue:))).union(TrackpadGesture.usual).sorted { $0.place < $1.place }
    }

    func has(_ gesture: TrackpadGesture) -> Bool { gesture.isUsual || stored[gesture.rawValue] != nil }
    mutating func add(_ gesture: TrackpadGesture) { if !has(gesture) { stored[gesture.rawValue] = MouseButtonAction.passThrough.rawValue } }
    mutating func remove(_ gesture: TrackpadGesture) { stored[gesture.rawValue] = nil }

    /// What answers: the gesture with exactly these modifiers, or else the gesture by itself.
    func action(_ gesture: TrackpadGesture) -> MouseButtonAction {
        self[has(gesture) ? gesture : TrackpadGesture(fingers: gesture.fingers, direction: gesture.direction)]
    }

    var hasActions: Bool { gestures.contains { self[$0] != .passThrough } }

    func usable(integrated: Bool) -> TrackpadBindings {
        var result = self
        for gesture in gestures where !self[gesture].isAvailable(integrated: integrated) { result[gesture] = .passThrough }
        return result
    }

    static func preset(_ mode: TrackpadMode) -> TrackpadBindings? {
        switch mode {
        case .workspaces: return .workspaces
        case .off: return .off
        case .custom: return nil
        }
    }

    var isCustom: Bool { mode == .custom }

    mutating func addHidden(from other: Self) {
        stored.merge(other.stored.filter { !(TrackpadGesture(rawValue: $0.key)?.isUsual ?? false) }) { mine, _ in mine }
    }

    var mode: TrackpadMode { self == .workspaces ? .workspaces : self == .off ? .off : .custom }

    func rows(_ catalogue: ShortcutCatalogue) -> [(keys: String, title: String)] {
        gestures.compactMap { gesture in
            let action = self[gesture]
            guard action != .passThrough, let title = catalogue.title(action) else { return nil }
            return (gesture.title, title)
        }
    }

    /// "Three fingers ←: Next workspace · …", nil if they do nothing.
    func summary(_ catalogue: ShortcutCatalogue) -> String? {
        let parts = rows(catalogue).map { tr("\($0.keys): \($0.title)", "\($0.keys)：\($0.title)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// For the diagnostic report, without anything the user has written.
    var report: String { gestures.map { "\($0.rawValue)=\(self[$0].kindForReport)" }.joined(separator: " ") }
}

/// What macOS itself does with the trackpad. Only read, never changed.
enum TrackpadSettings {
    static let pane = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    /// Where macOS lets an app listen, if the Accessibility permission isn't enough for that.
    static let listening = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")

    enum Use {
        /// It does something of its own with the gesture too.
        case shared
        /// It drags with three fingers. That holds the left button down, and meanwhile no gesture counts.
        case drag
    }

    private static let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    /// Those of these gestures that macOS uses too.
    static func used(_ gestures: [TrackpadGesture]) -> [TrackpadGesture: Use] {
        guard !gestures.isEmpty else { return [:] }
        for domain in domains { CFPreferencesAppSynchronize(domain as CFString) }
        return used(gestures, isOn: isOn)
    }

    static func used(_ gestures: [TrackpadGesture], isOn: (_ key: String, _ standard: Bool) -> Bool) -> [TrackpadGesture: Use] {
        gestures.reduce(into: [:]) { result, gesture in
            if gesture.direction == nil {
                if gesture.fingers == 3, isOn("TrackpadThreeFingerTapGesture", false) { result[gesture] = .shared }
            } else if gesture.fingers == 3, isOn("TrackpadThreeFingerDrag", false) {
                result[gesture] = .drag
            } else {
                let name = "Trackpad" + (gesture.fingers == 3 ? "Three" : "Four") + "Finger" + (gesture.isHorizontal ? "Horiz" : "Vert")
                if isOn(name + "SwipeGesture", true) { result[gesture] = .shared }
            }
        }
    }

    /// `standard` as long as nobody has changed it.
    private static func isOn(_ key: String, _ standard: Bool) -> Bool {
        let values = domains.compactMap { (CFPreferencesCopyAppValue(key as CFString, $0 as CFString) as? NSNumber)?.intValue }
        return values.isEmpty ? standard : values.contains { $0 != 0 }
    }
}
