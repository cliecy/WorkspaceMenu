import Foundation

@MainActor func testUpdates() async throws {
    precondition(AppVersion("1.0.0")! < AppVersion("1.1.0")!)
    precondition(AppVersion("1.2.0")! < AppVersion("1.10.0")!)
    precondition(AppVersion("v1.1.0") == AppVersion("1.1"))
    for tag in ["", "1", "1..0", "1.-1", "1.0.0-beta", "1.0.0-beta.", "1.0.0-beta.0", "1.0.0-beta.01",
                "1.0.0-beta.1.2", "1.0.0-beta.1-beta.2", "1.0-beta.1", "-beta.1", "1.0.0-rc.1", "1.0.0beta.1", "v1.0.0.1", "v1.01", "1.0 ", "vv1.0"] {
        precondition(AppVersion(tag) == nil)
    }
    let order = ["2.1.1", "2.10.0", "3.0.0-beta.1", "3.0.0-beta.2", "3.0.0-beta.10", "3.0.0", "3.0.1-beta.1", "3.0.1", "3.1.0"]
    for (i, a) in order.enumerated() {
        for (j, b) in order.enumerated() {
            precondition((AppVersion(a)! < AppVersion("v" + b)!) == (i < j) && (AppVersion(a) == AppVersion(b)) == (i == j), "\(a) \(b)")
        }
    }
    // What a release needs comes from its ZIP's name.
    func need(_ file: String, _ version: String) -> String? {
        ReleaseNeed(file: file, version: version).map { "\($0.macOSName) \($0.appleSilicon ? "arm" : "any")" }
    }
    precondition(need("WorkspaceMenu-2.1.0-macOS-universal.zip", "2.1.0") == "14 any")
    precondition(need("WorkspaceMenu-3.0.0-macOS15.4-arm64.zip", "3.0.0") == "15.4 arm")
    precondition(need("WorkspaceMenu-4.0.0-macOS27-universal.zip", "4.0.0") == "27 any")
    precondition(need("WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip", "3.0.0-beta.1") == "15.4 arm")
    for (file, version) in [
        ("WorkspaceMenu-3.0.0-macOS-universal.zip", "3.0.0"), // the old name on a 3.x release
        ("WorkspaceMenu-2.2.0-macOS-arm64.zip", "2.2.0"),
        ("WorkspaceMenu-3.0.0-macOS15.4-riscv.zip", "3.0.0"),
        ("WorkspaceMenu-3.0.0-macOSnext-arm64.zip", "3.0.0"),
        ("WorkspaceMenu-3.0.0-macOSv15.4-arm64.zip", "3.0.0"),
        ("WorkspaceMenu-3.0.0-macOS15.4-arm64-debug.zip", "3.0.0"),
        ("WorkspaceMenu-3.0.0-macOS15.4-arm64.zip.sha256", "3.0.0"),
        ("WorkspaceMenu-3.0.0-macOS15.4-arm64.zip", "3.0.1"),
        ("WorkspaceMenu-3.0.0-beta.1-macOS15.4-arm64.zip", "3.0.0"), // a test version in the final release
        ("WorkspaceMenu-3.0.0-macOS15.4-arm64.zip", "3.0.0-beta.1"),
        ("WorkspaceMenu-3.0.0-beta.1-macOS-universal.zip", "3.0.0-beta.1"),
        ("Source.zip", "3.0.0"), ("", "3.0.0")
    ] {
        precondition(need(file, version) == nil, file)
    }

    let base = "https://github.com/cliecy/WorkspaceMenu/releases/"
    func entry(_ version: String, _ files: [String], draft: Bool = false, preview: Bool = false,
               page: String? = nil) -> [String: Any] {
        ["tag_name": "v" + version, "draft": draft, "prerelease": preview, "name": "New",
         "body": "## Highlights\n\nFirst\nSecond\nThird\nFourth\nFifth",
         "html_url": page ?? base + "tag/v" + version, "published_at": "2026-10-01",
         "assets": files.map { ["name": $0, "browser_download_url": base + "download/v\(version)/" + $0] }]
    }
    func old(_ version: String) -> [String: Any] { entry(version, ["WorkspaceMenu-\(version)-macOS-universal.zip"]) }
    func new(_ version: String, macOS: String = "15.4", draft: Bool = false, preview: Bool = false) -> [String: Any] {
        entry(version, ["WorkspaceMenu-\(version)-macOS\(macOS)-arm64.zip"], draft: draft, preview: preview)
    }
    func json(_ entries: [Any]) throws -> Data { try JSONSerialization.data(withJSONObject: entries) }
    func mac(_ arm: Bool, _ macOS: String) -> MacHost { MacHost(appleSilicon: arm, macOS: AppVersion(macOS)!) }

    // Chip × macOS × releases: what is offered, and the major version the quiet line names.
    let both = [new("3.0.0"), old("2.2.0"), old("2.1.0")]
    let cases: [(name: String, mac: MacHost, current: String, list: [[String: Any]], offer: String?, line: Int?)] = [
        ("arm 15.4 gets 3.0", mac(true, "15.4"), "2.1.0", both, "3.0.0", nil),
        ("arm 27.2.1 gets 3.0", mac(true, "27.2.1"), "2.1.0", both, "3.0.0", nil),
        ("arm 15.3.2 stays on 2.x", mac(true, "15.3.2"), "2.1.0", both, "2.2.0", 3),
        ("arm 14 stays on 2.x", mac(true, "14.0"), "2.1.0", both, "2.2.0", 3),
        ("Intel 14 stays on 2.x", mac(false, "14.7"), "2.1.0", both, "2.2.0", 3),
        ("Intel 15.4 stays on 2.x", mac(false, "15.4"), "2.1.0", both, "2.2.0", 3),
        ("Intel 26 stays on 2.x", mac(false, "26.0"), "2.1.0", both, "2.2.0", 3),
        ("Intel on the newest 2.x", mac(false, "26.0"), "2.2.0", both, nil, 3),
        ("arm 14 on the newest 2.x", mac(true, "14.0"), "2.2.0", both, nil, 3),
        ("arm on 3.0", mac(true, "15.4"), "3.0.0", both, nil, nil),
        ("a build of 3.0 and every later 2.x", mac(true, "26.0"), "3.0.0", [old("2.1.3"), old("2.99.0")], nil, nil),
        ("a later 2.x does not hide 3.0", mac(true, "15.4"), "2.1.0", [old("2.3.0"), new("3.0.0")], "3.0.0", nil),
        ("a later 2.x reaches Intel", mac(false, "15.4"), "2.2.0", [old("2.3.0"), new("3.0.0")], "2.3.0", 3),
        ("3.0 as a pre-release", mac(true, "15.4"), "2.1.0", [new("3.0.0", preview: true), old("2.2.0")], "2.2.0", nil),
        ("3.0 as a pre-release, Intel", mac(false, "15.4"), "2.1.0", [new("3.0.0", preview: true), old("2.1.0")], nil, nil),
        ("3.0 as a draft", mac(true, "15.4"), "2.1.0", [new("3.0.0", draft: true), old("2.1.0")], nil, nil),
        ("unknown need", mac(true, "27.0"), "2.1.0", [entry("3.0.0", ["App.zip"]), old("2.2.0")], "2.2.0", nil),
        ("3.0 under the old name", mac(false, "14.0"), "2.1.0", [old("3.0.0"), old("2.1.0")], nil, nil),
        ("no files yet", mac(true, "27.0"), "2.1.0", [entry("2.2.0", []), old("2.1.0")], nil, nil),
        ("a 3.x needing a newer macOS", mac(true, "15.4"), "2.1.0", [new("3.5.0", macOS: "26"), new("3.4.0")], "3.4.0", nil),
        ("order does not matter", mac(true, "15.4"), "2.1.0", [old("2.2.0"), new("3.0.0"), new("3.1.0")], "3.1.0", nil),
        ("today's list on Intel 14", mac(false, "14.0"), "2.0.4", [old("2.1.0"), old("2.0.4")], "2.1.0", nil),
        ("before today's oldest macOS", mac(false, "13.6"), "2.0.4", [old("2.1.0")], nil, nil)
    ]
    for test in cases {
        var list = ReleaseList()
        try list.add(json(test.list))
        let current = AppVersion(test.current)!
        precondition(list.newest(after: current, for: test.mac)?.version == test.offer, test.name)
        precondition(list.unsupported(after: current, for: test.mac)?.major == test.line, test.name)
    }

    // Every running version (rows) with every single release (columns), published the way releases are: test versions
    // as pre-releases, the rest normally. "x" means it is offered. Then the same with every release a pre-release.
    let versions = ["2.1.1", "2.2.0", "3.0.0-beta.1", "3.0.0-beta.2", "3.0.0", "3.0.1", "3.1.0-beta.1", "3.1.0", "4.0.0"]
    let pairs: [(current: String, normal: String, preview: String)] = [
        ("2.1.1",        ".x..xx.xx", "........."),
        ("2.2.0",        "....xx.xx", "........."),
        ("3.0.0-beta.1", "...xxx.xx", "...xxx.x."),
        ("3.0.0-beta.2", "....xx.xx", "....xx.x."),
        ("3.0.0",        ".....x.xx", ".....x.x."),
        ("3.0.1",        ".......xx", ".......x."),
        ("3.1.0-beta.1", ".......xx", ".......x."),
        ("3.1.0",        "........x", "........."),
        ("4.0.0",        ".........", ".........")
    ]
    precondition(pairs.map(\.current) == versions)
    for pair in pairs {
        for (marks, preview) in [(pair.normal, false), (pair.preview, true)] {
            for (version, mark) in zip(versions, marks) {
                let beta = version.contains("beta")
                var list = ReleaseList()
                try list.add(json([version.hasPrefix("2") ? entry(version, ["WorkspaceMenu-\(version)-macOS-universal.zip"], preview: preview)
                    : new(version, preview: preview || beta)]))
                let current = AppVersion(pair.current)!
                precondition((list.newest(after: current, for: mac(true, "15.4")) != nil) == (mark == "x"), "\(pair.current) \(version) \(preview)")
                // A Mac that cannot run it hears about a new major version only when it would have been offered.
                let line = mark == "x" && version.first != pair.current.first
                precondition((list.unsupported(after: current, for: mac(false, "15.4")) != nil) == line, "\(pair.current) \(version) \(preview)")
            }
        }
    }
    // The stages of 3.0 as one list each: what a 2.x copy, a first and a second test version and 3.0.0 are told.
    let beta1 = new("3.0.0-beta.1", preview: true), beta2 = new("3.0.0-beta.2", preview: true)
    let stages: [(name: String, list: [[String: Any]], offers: [String?])] = [
        ("first test version", [beta1, old("2.1.1")], [nil, nil, nil, nil]),
        ("second test version", [old("2.2.0"), beta2, beta1, old("2.1.1")], ["2.2.0", "3.0.0-beta.2", nil, nil]),
        ("3.0.0 waits to be promoted", [new("3.0.0", preview: true), beta2, old("2.2.0"), beta1], ["2.2.0", "3.0.0", "3.0.0", nil]),
        ("3.0.0 promoted", [new("3.0.0"), beta2, old("2.2.0"), beta1], ["3.0.0", "3.0.0", "3.0.0", nil]),
        ("3.0.0 and its fix both wait", [new("3.0.1", preview: true), new("3.0.0", preview: true), beta2, old("2.2.0")],
         ["2.2.0", "3.0.1", "3.0.1", "3.0.1"]),
        ("3.0.0 taken back, its fix waits", [old("2.2.0"), new("3.0.1", preview: true), new("3.0.0", preview: true)],
         ["2.2.0", "3.0.1", "3.0.1", "3.0.1"]),
        ("4.0.0 waits", [new("4.0.0", preview: true), new("3.0.0"), old("2.2.0")], ["3.0.0", "3.0.0", "3.0.0", nil]),
        ("a test version of 3.1", [new("3.1.0-beta.1", preview: true), new("3.0.0"), beta2, beta1], ["3.0.0", "3.0.0", "3.0.0", nil]),
        ("a test version not marked as one", [new("3.0.0-beta.2"), old("2.2.0")], ["2.2.0", "3.0.0-beta.2", nil, nil]),
        ("a draft", [new("3.0.0", draft: true), new("3.0.0-beta.2", draft: true)], [nil, nil, nil, nil])
    ]
    for stage in stages {
        var list = ReleaseList()
        try list.add(json(stage.list))
        for (current, offer) in zip(["2.1.1", "3.0.0-beta.1", "3.0.0-beta.2", "3.0.0"], stage.offers) {
            precondition(list.newest(after: AppVersion(current)!, for: mac(true, "27.0"))?.version == offer, "\(stage.name): \(current)")
        }
    }

    let language = AppLanguage.current
    defer { AppLanguage.current = language }
    let three = UnsupportedMajor(major: 3, need: ReleaseNeed(file: "WorkspaceMenu-3.0.0-macOS15.4-arm64.zip", version: "3.0.0")!)
    AppLanguage.current = .english
    precondition(three.line(current: 2, on: mac(false, "14.0")) ==
        "Version 3 needs a Mac with Apple silicon. This Mac keeps getting updates for version 2.")
    precondition(three.line(current: 2, on: mac(true, "15.3")) ==
        "Version 3 needs macOS 15.4 or later. Until you update macOS, this Mac keeps getting updates for version 2.")
    AppLanguage.current = .chinese
    precondition(three.line(current: 2, on: mac(false, "14.0")) ==
        "版本 3 需要 Apple 芯片的 Mac。这台 Mac 会继续收到版本 2 的更新。")
    precondition(three.line(current: 2, on: mac(true, "15.3")) ==
        "版本 3 需要 macOS 15.4 或更高版本。更新 macOS 之前，这台 Mac 会继续收到版本 2 的更新。")
    AppLanguage.current = language

    // Broken answers: one bad entry is left out, an answer with nothing readable fails.
    var partly = ReleaseList()
    try partly.add(json([["tag_name": 3], "text", NSNull(), entry("2.9.0", [], page: "https://example.com/"),
                         entry("nightly", []), old("2.2.0")]))
    precondition(partly.items.map(\.version) == ["2.2.0"])
    for broken in [Data(), Data("[".utf8), Data("{}".utf8), Data("[]".utf8), try json([["tag_name": 3]]),
                   try JSONSerialization.data(withJSONObject: old("2.2.0"))] {
        var list = ReleaseList()
        do {
            try list.add(broken)
            preconditionFailure("a broken answer was read")
        } catch {}
    }

    let zip = "WorkspaceMenu-1.10.0-macOS-universal.zip"
    let url = base + "download/v1.10.0/"
    let data = try json([entry("1.10.0", ["Intel.zip", zip + ".sha256", zip])])
    var one = ReleaseList()
    try one.add(data)
    let release = one.newest(after: AppVersion("1.2.0")!, for: mac(false, "14.0"))!
    precondition(release.version == "1.10.0" && release.title == "New" && release.publishedAt == "2026-10-01")
    precondition(release.downloadURL.absoluteString == url + zip)
    precondition(release.checksumURL?.absoluteString == url + zip + ".sha256")
    precondition(release.notesPreview == "Highlights\nFirst\nSecond\nThird\nFourth")
    let suite = testSuite("Update")
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = Date(timeIntervalSince1970: 123456789)
    var count = 0
    var status = 200
    var payload = data
    var current = "1.2.0"
    var failure: URLError.Code?
    let checker = UpdateChecker(defaults: defaults, currentVersion: { current }, mac: mac(false, "14.0"), now: { now }) { request in
        count += 1
        precondition(request.url?.absoluteString == "https://api.github.com/repos/cliecy/WorkspaceMenu/releases?per_page=100")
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

    // A copy that is a test version, from its own version number to the file it is given.
    var testCopy = "3.0.0-beta.1"
    let tester = UpdateChecker(defaults: defaults, currentVersion: { testCopy }, mac: mac(true, "15.4"), now: { now }) { request in
        (try json([old("2.2.0"), beta2, beta1]), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    await tester.checkNow().value
    precondition(tester.availableRelease?.downloadURL.absoluteString ==
        base + "download/v3.0.0-beta.2/WorkspaceMenu-3.0.0-beta.2-macOS15.4-arm64.zip")
    testCopy = "3.0.0-beta.2"
    await tester.checkNow().value
    precondition(tester.state == .upToDate(current: testCopy, checkedAt: now) && tester.unsupportedLine == nil)

    // Paging: on only while GitHub has more and the running version has not been listed yet, up to five pages.
    var pages: [Int: (status: Int, data: Data, more: Bool)] = [:]
    var asked: [String] = []
    let paged = UpdateChecker(defaults: defaults, currentVersion: { "2.1.0" }, mac: mac(false, "15.4"), now: { now }) { request in
        asked.append(request.url!.query!)
        let page = pages[asked.count]!
        // The address GitHub gives is not followed.
        let link = page.more ? ["Link": "<https://example.com/?page=9>; rel=\"next\", <https://example.com/>; rel=\"last\""] : [:]
        return (page.data, HTTPURLResponse(url: request.url!, statusCode: page.status, httpVersion: nil, headerFields: link)!)
    }
    pages = [1: (200, try json([new("3.0.0")]), true), 2: (200, try json([old("2.2.0"), old("2.1.0")]), true)]
    await paged.checkNow().value
    precondition(asked == ["per_page=100", "per_page=100&page=2"])
    precondition(paged.availableRelease?.version == "2.2.0" && paged.unsupported?.major == 3 && paged.unsupportedLine != nil)
    asked = []
    pages[2] = (403, Data(), false)
    await paged.checkNow().value
    guard case .failed = paged.state else { preconditionFailure() }
    precondition(asked.count == 2 && paged.unsupported?.major == 3)
    asked = []
    pages[1] = (200, try json([old("2.2.0")]), true)
    await paged.checkNow().value
    precondition(asked.count == 2 && paged.availableRelease?.version == "2.2.0" && paged.unsupportedLine == nil)
    asked = []
    for page in 1...5 { pages[page] = (200, try json([new("3.\(page).0")]), true) }
    await paged.checkNow().value
    precondition(asked.count == 5 && paged.availableRelease == nil && paged.unsupported?.major == 3)
}
