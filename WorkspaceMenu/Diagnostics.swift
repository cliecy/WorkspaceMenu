import Foundation

// MARK: - Input device diagnostics
//
// Explains why a mouse button or key does not do what the Karabiner rules promise:
// a mouse matched by no device-specific rule falls through to the generic fallback,
// and a device Karabiner does not grab never reaches any rule at all.

struct InputDevice: Equatable {
    let name: String
    let vendor: Int
    let product: Int
    let keyboard: Bool
    let pointing: Bool
    let consumer: Bool
    let gamePad: Bool
    let virtual: Bool
    let builtIn: Bool
    var apple = false
    // Karabiner's own device_identifiers object, used verbatim for a devices entry.
    let identifiers: [String: Any]

    static func == (a: InputDevice, b: InputDevice) -> Bool {
        a.name == b.name && a.builtIn == b.builtIn && a.apple == b.apple
            && NSDictionary(dictionary: a.identifiers).isEqual(to: b.identifiers)
    }

    var label: String { vendor == 0 && product == 0 ? name : "\(name) (\(vendor):\(product))" }

    // Parses `karabiner_cli --list-connected-devices`.
    static func parse(_ data: Data) throws -> [InputDevice] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return rows.compactMap { row in
            guard let ids = row["device_identifiers"] as? [String: Any] else { return nil }
            func flag(_ key: String) -> Bool { (ids[key] as? Bool) ?? false }
            let product = (row["product"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return InputDevice(
                name: product ?? (row["manufacturer"] as? String) ?? "?",
                vendor: (ids["vendor_id"] as? Int) ?? 0, product: (ids["product_id"] as? Int) ?? 0,
                keyboard: flag("is_keyboard"), pointing: flag("is_pointing_device"),
                consumer: flag("is_consumer"), gamePad: flag("is_game_pad"),
                virtual: flag("is_virtual_device"),
                builtIn: (row["is_built_in_keyboard"] as? Bool) == true
                    || (row["is_built_in_pointing_device"] as? Bool) == true,
                apple: (row["is_apple"] as? Bool) == true, identifiers: ids)
        }
    }
}

enum KarabinerJSON {
    // devices[].identifiers must equal the device's identifiers; absent flags mean false.
    private static let flags = ["is_keyboard", "is_pointing_device", "is_game_pad", "is_consumer", "is_virtual_device"]
    private static let numbers = ["vendor_id", "product_id"]
    private static let optional = ["location_id", "device_address"]

    static func entryMatches(_ entry: [String: Any], _ device: InputDevice) -> Bool {
        let ids = device.identifiers
        for key in flags where ((entry[key] as? Bool) ?? false) != ((ids[key] as? Bool) ?? false) { return false }
        for key in numbers where ((entry[key] as? Int) ?? 0) != ((ids[key] as? Int) ?? 0) { return false }
        for key in optional where entry[key] != nil {
            guard let value = ids[key], "\(value)" == "\(entry[key]!)" else { return false }
        }
        return true
    }

    // device_if identifiers only constrain the keys they name.
    static func conditionMatches(_ identifier: [String: Any], _ device: InputDevice) -> Bool {
        guard !identifier.isEmpty else { return false }
        for (key, value) in identifier {
            if let expected = value as? Bool {
                if ((device.identifiers[key] as? Bool) ?? false) != expected { return false }
            } else if let other = device.identifiers[key] {
                if "\(other)" != "\(value)" { return false }
            } else {
                return false
            }
        }
        return true
    }

    static func selectedProfile(_ root: [String: Any]) -> [String: Any]? {
        let profiles = root["profiles"] as? [[String: Any]] ?? []
        return profiles.first { ($0["selected"] as? Bool) == true } ?? profiles.first
    }
}

struct KarabinerProfile {
    // Identifier sets from device_if conditions on enabled rules that remap mouse buttons.
    var mouseRules: [[String: Any]] = []
    // Descriptions of those rules; owners usually start them with the device's name.
    var mouseRuleNames: [String] = []
    var devices: [[String: Any]] = []

    init() {}

    init(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        guard let profile = KarabinerJSON.selectedProfile(root) else { return }
        devices = profile["devices"] as? [[String: Any]] ?? []
        let complex = profile["complex_modifications"] as? [String: Any]
        for rule in complex?["rules"] as? [[String: Any]] ?? [] where (rule["enabled"] as? Bool) != false {
            for manipulator in rule["manipulators"] as? [[String: Any]] ?? [] {
                guard let from = manipulator["from"] as? [String: Any], from["pointing_button"] != nil
                else { continue }
                for condition in manipulator["conditions"] as? [[String: Any]] ?? []
                where condition["type"] as? String == "device_if" {
                    mouseRules += condition["identifiers"] as? [[String: Any]] ?? []
                    if let name = rule["description"] as? String { mouseRuleNames.append(name) }
                }
            }
        }
    }

    func entry(for device: InputDevice) -> [String: Any]? {
        devices.first { KarabinerJSON.entryMatches($0["identifiers"] as? [String: Any] ?? [:], device) }
    }

    // Without a devices entry Karabiner grabs plain keyboards only: pointing and game-pad
    // interfaces, including keyboards that also report a pointer, pass through untouched.
    func grabbed(_ device: InputDevice) -> Bool {
        if device.virtual { return false }
        if let entry = entry(for: device) { return (entry["ignore"] as? Bool) != true }
        return (device.keyboard || device.consumer) && !device.pointing && !device.gamePad
    }

    func recognizedMouse(_ device: InputDevice) -> Bool {
        mouseRules.contains { KarabinerJSON.conditionMatches($0, device) }
    }

    func namesMouse(_ device: InputDevice) -> Bool {
        let name = device.name.lowercased()
        return name.count >= 3 && mouseRuleNames.contains { $0.lowercased().contains(name) }
    }
}

struct DeviceReport: Equatable {
    enum Issue: Equatable {
        case unrecognizedMouse   // side buttons use the fallback rule
        case ungrabbed           // Karabiner never sees this device; fixable
    }
    let device: InputDevice
    let issues: [Issue]
    let mouse: Bool
    var role: String { mouse || !device.keyboard ? "mouse" : "keyboard" }

    // Is this a mouse whose side buttons the rules are meant to handle? Built-in and Apple
    // pointers (trackpads, Magic Mouse) have no side buttons. A device reporting both a
    // keyboard and a pointer is either a mouse with a keyboard interface (MCHOSE over its
    // receiver) or a keyboard with a pointer (LT95PRO): it counts as a mouse when a rule
    // already maps it or a mouse rule's description names it.
    static func isMouse(_ device: InputDevice, _ profile: KarabinerProfile) -> Bool {
        guard device.pointing, !device.virtual, !device.builtIn, !device.apple else { return false }
        return !device.keyboard || profile.recognizedMouse(device) || profile.namesMouse(device)
    }

    // Mice and keyboards worth listing: physical, external or built-in, not consumer-only.
    static func analyze(_ devices: [InputDevice], _ profile: KarabinerProfile) -> [DeviceReport] {
        devices.filter { !$0.virtual && ($0.keyboard || $0.pointing) }.map { device in
            var issues: [Issue] = []
            let mouse = isMouse(device, profile)
            if mouse && !profile.recognizedMouse(device) { issues.append(.unrecognizedMouse) }
            // Explicit `ignore: true` is a deliberate choice; only a missing entry is a problem.
            if !device.builtIn && profile.entry(for: device) == nil && !profile.grabbed(device)
                && (device.keyboard || mouse)
            {
                issues.append(.ungrabbed)
            }
            return DeviceReport(device: device, issues: issues, mouse: mouse)
        }
    }
}

enum KarabinerFix {
    enum Failure: Error, Equatable { case malformed, noProfile }

    // Adds (or re-enables) a devices entry so Karabiner grabs this device. Everything
    // else in the file is preserved; keys are sorted like Karabiner's own writer.
    static func enable(_ device: InputDevice, in data: Data) throws -> Data {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            var profiles = root["profiles"] as? [[String: Any]]
        else { throw Failure.malformed }
        guard let index = profiles.firstIndex(where: { ($0["selected"] as? Bool) == true })
            ?? (profiles.isEmpty ? nil : 0)
        else { throw Failure.noProfile }
        var profile = profiles[index]
        var devices = profile["devices"] as? [[String: Any]] ?? []
        if let i = devices.firstIndex(where: {
            KarabinerJSON.entryMatches($0["identifiers"] as? [String: Any] ?? [:], device)
        }) {
            devices[i]["ignore"] = false
        } else {
            var ids: [String: Any] = [:]
            for key in ["vendor_id", "product_id"] { ids[key] = device.identifiers[key] }
            for key in ["is_keyboard", "is_pointing_device", "is_game_pad", "is_consumer"]
            where (device.identifiers[key] as? Bool) == true {
                ids[key] = true
            }
            devices.append(["identifiers": ids, "ignore": false])
        }
        profile["devices"] = devices
        profiles[index] = profile
        root["profiles"] = profiles
        var out = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        out.append(10)
        return out
    }

    static func backupName(_ file: URL, at date: Date) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return file.deletingLastPathComponent()
            .appendingPathComponent(file.lastPathComponent + ".bak-" + format.string(from: date))
    }

    // Copies the original next to it, then replaces the real file (following a symlink)
    // atomically. Karabiner watches karabiner.json and reloads on change.
    @discardableResult
    static func apply(_ device: InputDevice, to file: URL, now: Date = Date()) throws -> URL {
        let target = file.resolvingSymlinksInPath()
        let original = try Data(contentsOf: target)
        let updated = try enable(device, in: original)
        guard (try? JSONSerialization.jsonObject(with: updated)) != nil else { throw Failure.malformed }
        let backup = backupName(target, at: now)
        try FileManager.default.copyItem(at: target, to: backup)
        try updated.write(to: target, options: .atomic)
        return backup
    }
}

// MARK: - Side-button mode

// Karabiner offers no way to read a variable back, so infer mpanda_aero from what sets
// it: karabiner-sync.sh holds its shlock file while subscribed and writes 1 only while
// AeroSpace is enabled, and 0 when AeroSpace pauses or the script exits.
enum MouseMode: Equatable {
    case workspaceMenu
    case fallback(reason: String)

    static func syncRunning(lock: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mpanda-workspaces-\(getuid()).lock")) -> Bool
    {
        guard let text = try? String(contentsOf: lock, encoding: .utf8),
            let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    static func resolve(karabiner: Bool, sync: Bool, aerospaceEnabled: Bool) -> MouseMode {
        if !karabiner {
            return .fallback(reason: tr("Karabiner-Elements is not installed", "未安装 Karabiner-Elements"))
        }
        if !sync {
            return .fallback(reason: tr("karabiner-sync.sh is not running", "karabiner-sync.sh 未运行"))
        }
        if !aerospaceEnabled {
            return .fallback(reason: tr("AeroSpace is paused or offline", "AeroSpace 已暂停或未连接"))
        }
        return .workspaceMenu
    }

    var title: String {
        switch self {
        case .workspaceMenu:
            return tr("Side buttons: WorkspaceMenu mapping (mpanda_aero = 1)",
                      "侧键：WorkspaceMenu 映射（mpanda_aero = 1）")
        case .fallback(let reason):
            return tr("Side buttons: fallback, ⌃←/⌃→ switch Spaces (mpanda_aero = 0): \(reason)",
                      "侧键：兜底，⌃←/⌃→ 切换桌面（mpanda_aero = 0）：\(reason)")
        }
    }
}

struct InputDiagnostics: Equatable {
    var karabinerInstalled = true
    var configError: String?
    var reports: [DeviceReport] = []

    var issueCount: Int { (configError == nil ? 0 : 1) + reports.reduce(0) { $0 + $1.issues.count } }

    static let configFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/karabiner/karabiner.json")

    static func collect(cli: URL?, config: URL = configFile) -> InputDiagnostics {
        guard let cli else { return InputDiagnostics(karabinerInstalled: false) }
        var result = InputDiagnostics()
        guard let data = AeroSpace.run(cli, ["--list-connected-devices"]),
            let devices = try? InputDevice.parse(data)
        else {
            result.configError = tr("Could not list devices from karabiner_cli", "无法通过 karabiner_cli 列出设备")
            return result
        }
        let profile: KarabinerProfile
        if let text = try? Data(contentsOf: config) {
            guard let parsed = try? KarabinerProfile(text) else {
                result.configError = tr("karabiner.json is not valid JSON", "karabiner.json 不是有效的 JSON")
                return result
            }
            profile = parsed
        } else {
            profile = KarabinerProfile()
        }
        result.reports = DeviceReport.analyze(devices, profile)
        return result
    }

    static func message(_ report: DeviceReport, _ issue: DeviceReport.Issue) -> String {
        let name = report.device.label
        switch issue {
        case .unrecognizedMouse:
            return tr("Mouse \(name) is not recognized; side buttons use the fallback",
                      "鼠标 \(name) 未被识别，侧键将走兜底")
        case .ungrabbed:
            return report.role == "mouse"
                ? tr("Karabiner does not grab mouse \(name); its buttons skip every rule",
                     "Karabiner 未接管鼠标 \(name)，按键不会经过任何规则")
                : tr("Karabiner does not grab keyboard \(name); its keys skip every rule",
                     "Karabiner 未接管键盘 \(name)，按键不会经过任何规则")
        }
    }
}
