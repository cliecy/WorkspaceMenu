import Foundation

/// WorkspaceMenu: the clock for the engine's own time limits, so that tests can bring their own.
@MainActor
struct EngineTime {
    var now: @MainActor () -> ContinuousClock.Instant
    /// Returns early when the task is cancelled.
    var sleep: @MainActor (_ until: ContinuousClock.Instant) async -> Void

    static let real = EngineTime(now: { .now }, sleep: { try? await Task.sleep(until: $0, clock: .continuous) })
    static var current = real

    /// Runs this on the main thread after what runs there now, in the order asked for. From any thread. Tests that make up the
    /// main thread bring their own.
    nonisolated(unsafe) static var soon = realSoon
    nonisolated static let realSoon: @Sendable (@escaping @MainActor () -> Void) -> Void = { body in
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
    }
}
