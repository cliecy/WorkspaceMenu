import Foundation
import Combine

/// A release (3.0.0) or a test version of it (3.0.0-beta.1), which comes before it. No other tag is a version.
struct AppVersion: Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let beta: Int?

    init?(_ tag: String) {
        func numbers(_ text: Substring) -> [Int]? {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.allSatisfy({ !$0.isEmpty && ($0.count == 1 || $0.first != "0") &&
                $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
            let read = parts.compactMap { Int($0) }
            return read.count == parts.count ? read : nil
        }
        var text = tag.dropFirst(tag.hasPrefix("v") ? 1 : 0)
        var beta: Int?
        if let mark = text.range(of: "-beta.") {
            guard let count = numbers(text[mark.upperBound...]), count.count == 1, count[0] > 0 else { return nil }
            beta = count[0]
            text = text[..<mark.lowerBound]
        }
        guard let parts = numbers(text), parts.count == 3 || parts.count == 2 && beta == nil else { return nil }
        major = parts[0]
        minor = parts[1]
        patch = parts.count == 3 ? parts[2] : 0
        self.beta = beta
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch, lhs.beta ?? .max) < (rhs.major, rhs.minor, rhs.patch, rhs.beta ?? .max)
    }

    /// Whether a copy of this version may be told about `other`, a release that GitHub marks as a pre-release or not.
    /// The mark is there for copies of version 2: a new 3.x keeps it until it is promoted. Whoever has 3.x already
    /// hears about every newer 3.x, because the fix for their version comes out with the mark too.
    /// Test versions are only for copies that test the same version.
    func offers(_ other: Self, prerelease: Bool) -> Bool {
        guard other > self else { return false }
        if other.beta != nil { return (other.major, other.minor, other.patch) == (major, minor, patch) }
        return !prerelease || major >= 3 && other.major == major
    }
}

/// The chip and macOS this copy is running on, read on the Mac and never sent anywhere.
struct MacHost: Equatable, Sendable {
    let appleSilicon: Bool
    let macOS: AppVersion

    static var current: Self {
        // Reads 1 on every Apple silicon Mac, also for a build running under Rosetta, and is missing on Intel.
        var arm: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let read = sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return Self(appleSilicon: read == 0 && arm == 1,
                    macOS: AppVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")!)
    }
}

/// What a release needs, read from its ZIP's name: WorkspaceMenu-<version>-macOS<oldest macOS>-<arm64 or universal>.zip.
/// Releases before 3.0 are named "-macOS-universal" and run on macOS 14 and either chip. From 3.0 on the name must
/// say the macOS version, so a file named the old way by mistake is not offered. Any other name means the need is
/// unknown, and such a file is never offered.
struct ReleaseNeed: Equatable, Sendable {
    let macOSName: String
    let macOS: AppVersion
    let appleSilicon: Bool

    init?(file: String, version: String) {
        let prefix = "WorkspaceMenu-\(version)-macOS"
        guard file.hasPrefix(prefix), file.hasSuffix(".zip"), let release = AppVersion(version) else { return nil }
        let parts = file.dropFirst(prefix.count).dropLast(4).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, ["arm64", "universal"].contains(parts[1]) else { return nil }
        appleSilicon = parts[1] == "arm64"
        if parts[0].isEmpty {
            guard release.major < 3, !appleSilicon else { return nil }
            macOSName = "14"
        } else {
            macOSName = String(parts[0])
        }
        guard macOSName.first != "v",
              let macOS = AppVersion(macOSName.contains(".") ? macOSName : macOSName + ".0") else { return nil }
        self.macOS = macOS
    }

    func runs(on mac: MacHost) -> Bool { mac.macOS >= macOS && (mac.appleSilicon || !appleSilicon) }
}

struct UpdateRelease: Equatable, Sendable {
    let version: String
    let tagName: String
    let title: String
    let releaseURL: URL
    let downloadURL: URL
    let checksumURL: URL?
    let publishedAt: String?
    let notesPreview: String
}

/// A newer major version this Mac cannot run.
struct UnsupportedMajor: Equatable, Sendable {
    let major: Int
    let need: ReleaseNeed

    /// The one line General shows. A chip cannot be changed, so it is named before the macOS version.
    func line(current: Int, on mac: MacHost) -> String {
        if need.appleSilicon && !mac.appleSilicon {
            return tr("Version \(major) needs a Mac with Apple silicon. This Mac keeps getting updates for version \(current).",
                      "版本 \(major) 需要 Apple 芯片的 Mac。这台 Mac 会继续收到版本 \(current) 的更新。")
        }
        return tr("Version \(major) needs macOS \(need.macOSName) or later. Until you update macOS, this Mac keeps getting updates for version \(current).",
                  "版本 \(major) 需要 macOS \(need.macOSName) 或更高版本。更新 macOS 之前，这台 Mac 会继续收到版本 \(current) 的更新。")
    }
}

/// One page of GitHub's release list. Entries that cannot be read or trusted are left out. Drafts are never
/// offered, and pre-releases never to version 2, so promoting one is what starts offering it there.
struct ReleaseList {
    struct Item: Decodable {
        struct Asset: Decodable { let name: String; let browserDownloadUrl: URL }
        let draft: Bool
        let prerelease: Bool
        let tagName: String
        let name: String?
        let htmlUrl: URL
        let publishedAt: String?
        let body: String?
        let assets: [Asset]?

        var version: String { String(tagName.dropFirst(tagName.hasPrefix("v") ? 1 : 0)) }
        var files: [(asset: Asset, need: ReleaseNeed)] {
            (assets ?? []).filter { ReleaseList.trusted($0.browserDownloadUrl) }
                .compactMap { asset in ReleaseNeed(file: asset.name, version: version).map { (asset, $0) } }
        }

        func release(for mac: MacHost) -> UpdateRelease? {
            guard let zip = files.first(where: { $0.need.runs(on: mac) })?.asset else { return nil }
            let checksum = assets?.first { $0.name == zip.name + ".sha256" && ReleaseList.trusted($0.browserDownloadUrl) }
            let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "#*"))
            let notes = (body ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }.prefix(5).joined(separator: "\n")
            return UpdateRelease(version: version, tagName: tagName, title: name ?? tagName, releaseURL: htmlUrl,
                                 downloadURL: zip.browserDownloadUrl, checksumURL: checksum?.browserDownloadUrl,
                                 publishedAt: publishedAt, notesPreview: String(notes.prefix(500)))
        }
    }

    private struct Entry: Decodable {
        let item: Item?
        init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
    }

    private(set) var items: [Item] = []

    static func trusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.user == nil && url.password == nil &&
            url.standardized.path.hasPrefix("/cliecy/WorkspaceMenu/releases/")
    }

    /// Fails when the answer is not a list or nothing in it can be read, so a broken answer is not "up to date".
    mutating func add(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let read = try decoder.decode([Entry].self, from: data).compactMap(\.item)
            .filter { AppVersion($0.tagName) != nil && Self.trusted($0.htmlUrl) }
        guard !read.isEmpty else { throw URLError(.cannotParseResponse) }
        items += read
    }

    func contains(_ version: AppVersion) -> Bool { items.contains { AppVersion($0.tagName) == version } }

    /// Published releases that a copy of `current` may be told about, newest first.
    private func newer(than current: AppVersion) -> [(version: AppVersion, item: Item)] {
        items.filter { !$0.draft }
            .compactMap { item in AppVersion(item.tagName).map { ($0, item) } }
            .filter { current.offers($0.0, prerelease: $0.1.prerelease) }.sorted { $0.0 > $1.0 }
    }

    func newest(after current: AppVersion, for mac: MacHost) -> UpdateRelease? {
        newer(than: current).lazy.compactMap { $0.item.release(for: mac) }.first
    }

    /// The newest major version above both `current` and anything this Mac can be offered.
    func unsupported(after current: AppVersion, for mac: MacHost) -> UnsupportedMajor? {
        let reachable = newest(after: current, for: mac).flatMap { AppVersion($0.version) } ?? current
        for (version, item) in newer(than: reachable) where version.major > reachable.major {
            if let need = item.files.first?.need { return UnsupportedMajor(major: version.major, need: need) }
        }
        return nil
    }
}

enum UpdateState: Equatable {
    case idle, checking, upToDate(current: String, checkedAt: Date), available(UpdateRelease), failed(String)
}

@MainActor final class UpdateChecker: ObservableObject {
    static let autoKey = "workspaceMenu.autoCheckUpdates"
    static let lastCheckedKey = "workspaceMenu.lastUpdateCheck"
    typealias Fetch = (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let defaults: UserDefaults
    private let fetch: Fetch
    private let currentVersion: () -> String
    private let mac: MacHost
    private let now: () -> Date
    private var scheduled: Task<Void, Never>?
    private var request: Task<Void, Never>?
    @Published private(set) var state: UpdateState = .idle
    /// A newer major version this Mac cannot run, from the last check that worked.
    @Published private(set) var unsupported: UnsupportedMajor?
    var unsupportedLine: String? {
        AppVersion(currentVersion()).flatMap { unsupported?.line(current: $0.major, on: mac) }
    }
    @Published var autoCheckUpdates: Bool {
        didSet {
            defaults.set(autoCheckUpdates, forKey: Self.autoKey)
            schedule()
        }
    }
    var availableRelease: UpdateRelease? {
        if case .available(let release) = state { return release }
        return nil
    }

    init(defaults: UserDefaults = .standard,
         currentVersion: @escaping () -> String = { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" },
         mac: MacHost = .current,
         now: @escaping () -> Date = Date.init,
         fetch: @escaping Fetch = { request in
             let session = URLSession(configuration: .ephemeral)
             defer { session.finishTasksAndInvalidate() }
             let (data, response) = try await session.data(for: request)
             guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
             return (data, http)
         }) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.mac = mac
        self.now = now
        self.fetch = fetch
        autoCheckUpdates = defaults.object(forKey: Self.autoKey) as? Bool ?? true
    }

    var shouldAutoCheck: Bool {
        guard autoCheckUpdates else { return false }
        guard let last = defaults.object(forKey: Self.lastCheckedKey) as? Date else { return true }
        return now().timeIntervalSince(last) >= 86400
    }

    func schedule() {
        scheduled?.cancel()
        guard autoCheckUpdates else { return }
        scheduled = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self, self.autoCheckUpdates else { return }
                if self.shouldAutoCheck { await self.checkNow().value }
                let last = self.defaults.object(forKey: Self.lastCheckedKey) as? Date ?? self.now()
                let remaining = min(86400, max(0, 86400 - self.now().timeIntervalSince(last)))
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
        }
    }

    func cancel() {
        scheduled?.cancel()
        request?.cancel()
    }

    @discardableResult func checkNow() -> Task<Void, Never> {
        if let request { return request }
        state = .checking
        defaults.set(now(), forKey: Self.lastCheckedKey)
        let work = Task { @MainActor in
            let result = await self.check()
            self.request = nil
            self.state = Task.isCancelled ? .idle : result
        }
        request = work
        return work
    }

    /// GitHub's largest page. One request covers a day's check until the running version is over 100 releases old.
    private static let pageSize = 100
    private static let maxPages = 5

    private func check() async -> UpdateState {
        let version = currentVersion()
        guard let current = AppVersion(version) else {
            return .failed(tr("Cannot read the release information.", "无法读取版本信息。"))
        }
        var list = ReleaseList()
        var failure: UpdateState?
        for page in 1...Self.maxPages {
            let (more, failed) = await load(page: page, into: &list, version: version)
            failure = failed
            // GitHub lists newer releases first, so everything after the running version has been read.
            if !more || list.contains(current) { break }
        }
        guard !Task.isCancelled else { return .idle }
        // A later page that fails does not hide an update an earlier page already showed.
        let release = list.newest(after: current, for: mac)
        if let failure, release == nil { return failure }
        unsupported = list.unsupported(after: current, for: mac)
        return release.map(UpdateState.available) ?? .upToDate(current: version, checkedAt: now())
    }

    /// Reads one page. Says whether GitHub has another, or why this one could not be read.
    private func load(page: Int, into list: inout ReleaseList, version: String) async -> (more: Bool, failure: UpdateState?) {
        let query = "per_page=\(Self.pageSize)" + (page > 1 ? "&page=\(page)" : "")
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/cliecy/WorkspaceMenu/releases?\(query)")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("WorkspaceMenu/\(version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await fetch(request)
            let status = response.statusCode
            if status == 403 || status == 429 {
                return (false, .failed(tr("GitHub request limit reached. Try again later.", "已达到 GitHub 请求上限，请稍后重试。")))
            }
            guard status == 200 else {
                return (false, .failed(tr("GitHub returned HTTP \(status). Try again later.", "GitHub 返回 HTTP \(status)，请稍后重试。")))
            }
            try list.add(data)
            return (response.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true, nil)
        } catch let error as URLError where error.code == .timedOut {
            return (false, .failed(tr("GitHub timed out. Try again.", "连接 GitHub 超时，请重试。")))
        } catch let error as URLError where error.code != .cannotParseResponse {
            return (false, .failed(tr("Cannot reach GitHub. Check your connection.", "无法连接 GitHub，请检查网络。")))
        } catch {
            return (false, .failed(tr("Cannot read the release information.", "无法读取版本信息。")))
        }
    }
}
