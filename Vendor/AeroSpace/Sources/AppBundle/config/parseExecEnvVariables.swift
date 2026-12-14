import AppKit
import Common

let testEnv = ["PATH": "AEROSPACE_TEST_PATH", "AEROSPACE_INHERITED_TEST_ENV": "inherited"]
private let bundledCLI = Bundle.main.bundleURL.appending(path: "Contents/Helpers/aerospace")

private var env: [String: String] {
    if isUnitTest { return testEnv }
    var result = ProcessInfo.processInfo.environment
    // A client's choice of server must not leak into embedded workspace hooks.
    result.removeValue(forKey: "WORKSPACEMENU_EXTERNAL")
    if result["AEROSPACE_CLI"] == nil, FileManager.default.isExecutableFile(atPath: bundledCLI.path) {
        result["AEROSPACE_CLI"] = bundledCLI.path
    }
    return result
}

private func prependBundledCLI(_ base: [String: String]) -> [String: String] {
    guard !isUnitTest, FileManager.default.isExecutableFile(atPath: bundledCLI.path) else { return base }
    let directory = bundledCLI.deletingLastPathComponent().path
    let path = base["PATH"] ?? ""
    return base + ["PATH": path.isEmpty ? directory : directory + ":" + path]
}

private let rawExecConfigParser: [String: any ParserProtocol<RawExecConfig>] = [
    "inherit-env-vars": Parser(\.inheritEnvVariables, parseBool),
    "env-vars": Parser(\.overriddenVars, parseEnvVariables),
]

let defaultOverriddenEnvVars = ["PATH": "/opt/homebrew/bin:/opt/homebrew/sbin:\(env["PATH"] ?? "")"]

struct ExecConfig: Equatable {
    var envVariables: [String: String] = prependBundledCLI(env + defaultOverriddenEnvVars)
}

struct RawExecConfig: Withable, Equatable {
    var inheritEnvVariables = true
    // Already interpolated value of overridden vars
    var overriddenVars: [String: String] = [:]

    func expand() -> ExecConfig {
        let base: [String: String] = inheritEnvVariables ? prependBundledCLI(env) : [:]
        return ExecConfig(envVariables: base + overriddenVars)
    }
}

func parseExecConfig(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> ExecConfig {
    parseNonEmptyTable(raw, RawExecConfig(), rawExecConfigParser, backtrace, &c).expand()
}

private func parseEnvVariables(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> [String: String] {
    guard let table = raw.asDictOrNil else {
        c.errors.append(expectedActualTypeDiagnostic(expected: .array, actual: raw.tomlType, backtrace))
        return [:]
    }
    let mutated = table.keys
    let fullEnv: [String: String] = env
    let baseEnv: [String: String] = fullEnv.filter { (key, _) -> Bool in !mutated.contains(key) }
    var result: [String: String] = [:]
    for (key, value) in table {
        let backtrace = backtrace + .key(key)
        if key == "PWD" { c.errors.append(.init(backtrace, "Changing 'PWD' is not allowed")) }
        guard let rawStr = parseString(value, backtrace).getOrNil(appendErrorTo: &c.errors) else { continue }
        var env = baseEnv
        if let add: String = fullEnv[key] {
            env[key] = add
        }
        switch rawStr.interpolate(with: env) {
            case .success(let interpolated): result[key] = interpolated
            case .failure(let _errros): c.errors += _errros.map { .init(backtrace, $0) }
        }
    }
    return result
}
