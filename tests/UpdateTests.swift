import Foundation

@MainActor func testUpdates() async throws {
    precondition(AppVersion("1.0.0")! < AppVersion("1.1.0")!)
    precondition(AppVersion("1.2.0")! < AppVersion("1.10.0")!)
    precondition(AppVersion("v1.1.0") == AppVersion("1.1"))
    for tag in ["", "1", "1..0", "1.-1", "1.0.0-beta", "v1.0.0.1", "v1.01", "1.0 ", "vv1.0"] {
        precondition(AppVersion(tag) == nil)
    }
    let base = "https://github.com/cliecy/WorkspaceMenu/releases/"
    let zip = "WorkspaceMenu-1.10.0-macOS-universal.zip"
    let url = base + "download/v1.10.0/"
    func json(_ files: [String] = [], draft: Bool = false, preview: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tag_name": "v1.10.0", "draft": draft, "prerelease": preview, "name": "New",
            "body": "## Highlights\n\nFirst\nSecond\nThird\nFourth\nFifth",
            "html_url": base + "tag/v1.10.0", "published_at": "2026-10-01",
            "assets": files.map { ["name": $0, "browser_download_url": url + $0] }
        ])
    }
    let data = try json(["Intel.zip", zip + ".sha256", zip])
    let release = try UpdateRelease.decode(data)!
    precondition(release.version == "1.10.0" && release.title == "New" && release.publishedAt == "2026-10-01")
    precondition(release.downloadURL?.absoluteString == url + zip)
    precondition(release.checksumURL?.absoluteString == url + zip + ".sha256")
    precondition(release.notesPreview == "Highlights\nFirst\nSecond\nThird\nFourth")
    let fallback = try UpdateRelease.decode(json())!
    precondition((fallback.downloadURL ?? fallback.releaseURL).absoluteString == base + "tag/v1.10.0")
    let draft = try UpdateRelease.decode(json(draft: true))
    let preview = try UpdateRelease.decode(json(preview: true))
    precondition(draft == nil && preview == nil)
    let suite = "Update-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = Date(timeIntervalSince1970: 123456789)
    var count = 0
    var status = 200
    var payload = data
    var current = "1.2.0"
    var failure: URLError.Code?
    let checker = UpdateChecker(defaults: defaults, currentVersion: { current }, now: { now }) { request in
        count += 1
        precondition(request.url?.absoluteString == "https://api.github.com/repos/cliecy/WorkspaceMenu/releases/latest")
        precondition(request.timeoutInterval == 10)
        precondition(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        precondition(request.value(forHTTPHeaderField: "User-Agent") == "WorkspaceMenu/" + current)
        if let failure { throw URLError(failure) }
        return (payload, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
    precondition(checker.shouldAutoCheck)
    let first = checker.checkNow()
    precondition(checker.state == .checking)
    let second = checker.checkNow()
    await first.value
    await second.value
    precondition(count == 1 && checker.availableRelease == release && !checker.shouldAutoCheck)
    now.addTimeInterval(86399)
    precondition(!checker.shouldAutoCheck)
    now.addTimeInterval(1)
    precondition(checker.shouldAutoCheck)
    checker.autoCheckUpdates = false
    precondition(!checker.shouldAutoCheck && !defaults.bool(forKey: UpdateChecker.autoKey))
    current = "1.10.0"
    await checker.checkNow().value
    precondition(count == 2 && checker.state == .upToDate(current: current, checkedAt: now))
    for code in [403, 500, 200] {
        status = code
        payload = Data("private garbage".utf8)
        await checker.checkNow().value
        guard case .failed(let message) = checker.state, !message.contains("private") else { preconditionFailure() }
    }
    for error in [URLError.Code.timedOut, .notConnectedToInternet] {
        failure = error
        await checker.checkNow().value
        guard case .failed(let message) = checker.state, !message.isEmpty else { preconditionFailure() }
    }
    checker.cancel()
}
