import Common
import Foundation
import Synchronization

/// WorkspaceMenu: which apps have `AXEnhancedUserInterface` off because of us, in a small file. `AppWriter` gives every flag
/// back, but a crash can come between "off" and "on". Then nobody would set the flag until that app is started again,
/// and VoiceOver needs it. The next start reads here whose flags it owes, and its writers give them back.
///
/// An app is noted before "off" is sent and taken out after "on" was. So a crash leaves one too many at most, and that app
/// is told once more that its flag is on.
final class OwedFlags: Sendable {
    /// A process number alone can belong to another app by now, which never had the flag.
    struct Process: Equatable, Sendable {
        let pid: pid_t
        /// In microseconds, from the system. It is the same for as long as the process lives.
        let started: UInt64

        init(pid: pid_t, started: UInt64) {
            self.pid = pid
            self.started = started
        }

        init?(living pid: pid_t) {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard unsafe proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            self.init(pid: pid, started: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
        }
    }

    /// What a writer needs of it.
    struct Debt: Sendable {
        /// The flag is off since before this writer.
        var isOwed = false
        /// Called on the app's thread with every change.
        var note: @Sendable (Bool) -> Void = { _ in }
    }

    static let shared = OwedFlags(file: isUnitTest ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WorkspaceMenu", isDirectory: true)
        .appendingPathComponent("owed-flags"))

    /// The number of the process and its start, or zeros where nothing is owed.
    private static let length = 16

    /// It stays open: the note has to be quick, "off" and the window's position wait for it. Nothing waits until it is on the
    /// disk, because when the Mac itself crashes the apps are gone as well.
    private let file: FileHandle?
    /// By their place in the file.
    private let owed: Mutex<[Process?]>

    /// Without a file nothing outlives a crash, and all else is the same.
    init(file url: URL?, living: (pid_t) -> Process? = Process.init(living:)) {
        file = url.flatMap { url in
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let descriptor = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            return descriptor < 0 ? nil : FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        let bytes = [UInt8]((try? file?.readToEnd()) ?? Data())
        owed = Mutex(stride(from: 0, to: bytes.count - bytes.count % Self.length, by: Self.length).map { start in
            func number(_ offset: Int) -> UInt64 { bytes[start + offset ..< start + offset + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) } }
            guard let pid = pid_t(exactly: number(0)), pid > 0 else { return nil }
            let process = Process(pid: pid, started: number(8))
            return living(pid) == process ? process : nil
        })
    }

    /// The apps that still run and wait for their flag.
    var pids: Set<pid_t> { Set(owed.withLock { $0.compactMap { $0?.pid } }) }

    func debt(of pid: pid_t) -> Debt { Process(living: pid).map(debt) ?? Debt() }

    func debt(of process: Process) -> Debt {
        Debt(isOwed: owed.withLock { $0.contains(process) }, note: { self.note(process, $0) })
    }

    private func note(_ process: Process, _ isOwed: Bool) {
        owed.withLock { owed in
            let place: Int
            if let known = owed.firstIndex(of: process) {
                if isOwed { return }
                owed[known] = nil
                place = known
            } else {
                if !isOwed { return }
                place = owed.firstIndex(of: nil) ?? owed.count
                if place == owed.count { owed.append(process) } else { owed[place] = process }
            }
            guard let file else { return }
            let numbers = isOwed ? [UInt64(process.pid), process.started] : [0, 0]
            let bytes = numbers.flatMap { number in (0 ..< 8).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) } }
            _ = unsafe pwrite(file.fileDescriptor, bytes, bytes.count, off_t(place * Self.length))
        }
    }
}
