import Foundation
import Combine

/// Stable numeric tags only. GitHub marks preview releases separately.
struct AppVersion: Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ tag: String) {
        let parts = tag.dropFirst(tag.hasPrefix("v") ? 1 : 0).split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && ($0.count == 1 || $0.first != "0") &&
                  $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers.count == 3 ? numbers[2] : 0
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct UpdateRelease: Equatable, Sendable {
    let version: String
    let tagName: String
    let title: String
    let releaseURL: URL
    let downloadURL: URL?
    let checksumURL: URL?
    let publishedAt: String?
    let notesPreview: String

    private struct Response: Decodable {
        struct Asset: Decodable { let name: String; let browserDownloadUrl: URL }
        let draft: Bool
        let prerelease: Bool
        let tagName: String
        let name: String?
        let htmlUrl: URL
        let publishedAt: String?
        let body: String?
        let assets: [Asset]?
    }

    static func decode(_ data: Data) throws -> Self? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let item = try decoder.decode(Response.self, from: data)
        guard !item.draft, !item.prerelease else { return nil }
        func trusted(_ url: URL) -> Bool {
            url.scheme == "https" && url.host == "github.com" && url.user == nil && url.password == nil &&
                url.standardized.path.hasPrefix("/cliecy/WorkspaceMenu/releases/")
        }
        guard AppVersion(item.tagName) != nil, trusted(item.htmlUrl) else { throw URLError(.cannotParseResponse) }
        let version = String(item.tagName.dropFirst(item.tagName.hasPrefix("v") ? 1 : 0))
        let assets = (item.assets ?? []).filter { trusted($0.browserDownloadUrl) }
        let zip = assets.first { $0.name == "WorkspaceMenu-\(version)-macOS-universal.zip" }
            ?? assets.first { $0.name.hasPrefix("WorkspaceMenu-") && $0.name.hasSuffix("-macOS-universal.zip") }
        let checksum = assets.first { asset in
            zip.map { asset.name == $0.name + ".sha256" } ?? asset.name.hasSuffix(".sha256")
        }
        let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "#*"))
        let notes = (item.body ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }.prefix(5).joined(separator: "\n")
        return Self(version: version, tagName: item.tagName, title: item.name ?? item.tagName,
                    releaseURL: item.htmlUrl, downloadURL: zip?.browserDownloadUrl,
                    checksumURL: checksum?.browserDownloadUrl, publishedAt: item.publishedAt,
                    notesPreview: String(notes.prefix(500)))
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
    private let now: () -> Date
    private var scheduled: Task<Void, Never>?
    private var request: Task<Void, Never>?
    @Published private(set) var state: UpdateState = .idle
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

    private func check() async -> UpdateState {
        let version = currentVersion()
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/cliecy/WorkspaceMenu/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("WorkspaceMenu/\(version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await fetch(request)
            let status = response.statusCode
            if status == 403 || status == 429 {
                return .failed(tr("GitHub request limit reached. Try again later.", "已达到 GitHub 请求上限，请稍后重试。"))
            }
            guard status == 200 else { return .failed(tr("GitHub returned HTTP \(status). Try again later.", "GitHub 返回 HTTP \(status)，请稍后重试。")) }
            guard let current = AppVersion(version) else { throw URLError(.cannotParseResponse) }
            if let release = try UpdateRelease.decode(data), let latest = AppVersion(release.version), latest > current {
                return .available(release)
            }
            return .upToDate(current: version, checkedAt: now())
        } catch let error as URLError where error.code == .timedOut {
            return .failed(tr("GitHub timed out. Try again.", "连接 GitHub 超时，请重试。"))
        } catch let error as URLError where error.code != .cannotParseResponse {
            return .failed(tr("Cannot reach GitHub. Check your connection.", "无法连接 GitHub，请检查网络。"))
        } catch {
            return .failed(tr("Cannot read the release information.", "无法读取版本信息。"))
        }
    }
}
