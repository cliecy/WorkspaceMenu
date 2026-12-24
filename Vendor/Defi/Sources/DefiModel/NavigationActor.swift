import Dispatch

/// Serial ownership of navigation state. Native I/O and AppKit execute elsewhere.
/// Enqueue callback messages directly to preserve their arrival order.
@globalActor
public actor NavigationActor {
  public static let shared = NavigationActor()
  public nonisolated let queue = DispatchSerialQueue(
    label: "com.qeude.defi.navigation", qos: .userInteractive
  )
  public nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  /// Like MainActor.assumeIsolated, bridge a synchronous Dispatch callback only
  /// after the runtime verifies that it is executing on our serial executor.
  public nonisolated static func assumeIsolated<T>(
    _ operation: @NavigationActor () throws -> T
  ) rethrows -> T {
    // WorkspaceMenu: not `preconditionIsolated`. In a program built with an SDK before 15, such as SwiftPM's
    // test runner, macOS 15 stops the program there, although this is the right queue.
    dispatchPrecondition(condition: .onQueue(shared.queue))
    return try withoutActuallyEscaping(operation) { isolatedOperation in
      try unsafeBitCast(isolatedOperation, to: (() throws -> T).self)()
    }
  }

  public nonisolated static func enqueue(
    _ operation: @escaping @NavigationActor @Sendable () -> Void
  ) {
    shared.queue.async {
      assumeIsolated(operation)
    }
  }
}
