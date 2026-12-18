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

    /// The file already lets Karabiner handle the device, so nothing was written.
    struct AlreadyHandled: LocalizedError {
        var errorDescription: String? {
            tr("Karabiner already handles this device.", "Karabiner 已在接管此设备。")
        }
    }

    // A timestamped name next to the file. A taken name gets "-1", "-2" and so on, so two fixes in
    // the same second never overwrite a backup.
    static func backupName(_ file: URL, at date: Date, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) })
        -> URL
    {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let base = file.lastPathComponent + ".bak-" + format.string(from: date)
        let folder = file.deletingLastPathComponent()
        var candidate = folder.appendingPathComponent(base)
        var suffix = 1
        while exists(candidate) {
            candidate = folder.appendingPathComponent(base + "-\(suffix)")
            suffix += 1
        }
        return candidate
    }

    // Copies the original next to it, then replaces the real file (following a symlink)
    // atomically. Karabiner watches karabiner.json and reloads on change.
    @discardableResult
    static func apply(_ device: InputDevice, to file: URL, now: Date = Date()) throws -> URL {
        let target = file.resolvingSymlinksInPath()
        let original = try Data(contentsOf: target)
        let updated = try enable(device, in: original)
        guard (try? JSONSerialization.jsonObject(with: updated)) != nil else { throw Failure.malformed }
        guard updated != original else { throw AlreadyHandled() }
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
    enum Reason: Equatable {
        case karabinerMissing
        case helperNotRunning
        case tilingOff
    }

    case workspaceMenu
    case fallback(reason: Reason)

    static let lockFile = FileManager.default.temporaryDirectory.appendingPathComponent("mpanda-workspaces-\(getuid()).lock")

    static func syncRunning(lock: URL = lockFile) -> Bool {
        guard let text = try? String(contentsOf: lock, encoding: .utf8),
            let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    static func resolve(karabiner: Bool, sync: Bool, aerospaceEnabled: Bool) -> MouseMode {
        if !karabiner { return .fallback(reason: .karabinerMissing) }
        if !sync { return .fallback(reason: .helperNotRunning) }
        if !aerospaceEnabled { return .fallback(reason: .tilingOff) }
        return .workspaceMenu
    }

    /// What the mouse side buttons do right now, in plain words.
    var title: String {
        switch self {
        case .workspaceMenu:
            return tr("Switch workspaces through WorkspaceMenu", "通过 WorkspaceMenu 切换工作区")
        case .fallback(.karabinerMissing):
            return tr("Optional: install Karabiner-Elements to switch workspaces with mouse side buttons.",
                      "可选：安装 Karabiner-Elements 即可用鼠标侧键切换工作区。")
        case .fallback(.helperNotRunning):
            return tr("Switch macOS Spaces instead, because the Karabiner helper script isn't running",
                      "改为切换 macOS 桌面，因为 Karabiner 辅助脚本未运行")
        case .fallback(.tilingOff):
            return tr("Switch macOS Spaces instead, because tiling is paused or not connected",
                      "改为切换 macOS 桌面，因为平铺已暂停或未连接")
        }
    }

    /// The technical background: the Karabiner variable, the helper's lock file and the script.
    var details: String {
        let value = self == .workspaceMenu ? 1 : 0
        let running = MouseMode.syncRunning()
        return tr("""
            Karabiner variable mpanda_aero = \(value) (1 sends side buttons to WorkspaceMenu, 0 to macOS Spaces).
            Lock file: \(MouseMode.lockFile.path)
            karabiner-sync.sh: \(running ? "running" : "not running")
            """, """
            Karabiner 变量 mpanda_aero = \(value)（1 表示侧键交给 WorkspaceMenu，0 表示切换 macOS 桌面）。
            锁文件：\(MouseMode.lockFile.path)
            karabiner-sync.sh：\(running ? "运行中" : "未运行")
            """)
    }
}

struct InputDiagnostics: Equatable {
    var karabinerInstalled = true
    var configError: String?
    var reports: [DeviceReport] = []
    /// Whether karabiner.json has the side-button rule (it reads the mpanda_aero variable), so the user has
    /// set up switching workspaces with the mouse side buttons.
    var sideButtonRule = false

    var issueCount: Int { (configError == nil ? 0 : 1) + reports.reduce(0) { $0 + $1.issues.count } }

    static let configFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/karabiner/karabiner.json")

    static func collect(cli: URL?, config: URL = configFile) -> InputDiagnostics {
        guard let cli else { return InputDiagnostics(karabinerInstalled: false) }
        var result = InputDiagnostics()
        let text = try? Data(contentsOf: config)
        result.sideButtonRule = text.map { hasSideButtonRule($0) } ?? false
        guard let data = AeroSpace.run(cli, ["--list-connected-devices"]),
            let devices = try? InputDevice.parse(data)
        else {
            result.configError = tr("Karabiner couldn't list the connected devices.", "Karabiner 无法列出已连接的设备。")
            return result
        }
        let profile: KarabinerProfile
        if let text {
            guard let parsed = try? KarabinerProfile(text) else {
                result.configError = tr("karabiner.json can't be read.", "无法读取 karabiner.json。")
                return result
            }
            profile = parsed
        } else {
            profile = KarabinerProfile()
        }
        result.reports = DeviceReport.analyze(devices, profile)
        return result
    }

    /// Whether a karabiner.json uses the variable the side-button rule sets.
    static func hasSideButtonRule(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).contains("\"mpanda_aero\"")
    }

    /// The device's name and IDs followed by the plain sentence.
    static func message(_ report: DeviceReport, _ issue: DeviceReport.Issue) -> String {
        report.device.label + ": " + sentence(issue)
    }

    /// What is wrong with a device, in plain words.
    static func sentence(_ issue: DeviceReport.Issue) -> String {
        switch issue {
        case .unrecognizedMouse:
            return tr("Not recognised as a mouse, so side buttons use the fallback.", "未识别为鼠标，侧键使用备用方式。")
        case .ungrabbed:
            return tr("Karabiner ignores this device, so its buttons skip every rule.", "Karabiner 未接管此设备，按键不会经过任何规则。")
        }
    }
}
