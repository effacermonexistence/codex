import Darwin
import Foundation

/// Ship review of 449 (the owner's order: quality first, then quota, then
/// latency): concurrent requests' local readings take the local model ONE AT
/// A TIME, in arrival order, and no reading's wall time (its wait for a turn
/// plus the reading itself) passes the classifier's one bound (build 449 live
/// check: a reading that names self_test then adds its confirmation, a call
/// with a bound of its own, so at most twice that bound; owner order
/// 2026-11-04: the same call runs on every light, tool-free chat or
/// explanation reading, for the check-in).
///
/// Measured 2026-11-03 on the owner's Air (Ollama 0.35.1, qwen3.5:9b, the
/// host's Swift path, artifacts law449/ship2/bench): the server runs one slot
/// and refuses more for this model ("model architecture does not currently
/// support parallel requests", architecture qwen35, with
/// OLLAMA_NUM_PARALLEL=2), so two readings sent together queue inside Ollama.
/// Here a reading first takes the host's reading lock (flock on
/// ~/.os1/local-router/reading.lock, shared by every `os1` process) after
/// every earlier waiter (a ticket file per waiter in the same private
/// directory, served oldest first; a dead waiter's ticket, whose flock the
/// kernel released, is removed by the next waiter). Review 2 of the ship
/// round: the wait counts against the reading's own bound (the classifier's
/// `timeout`, the inventory read included), so the owner-facing wait is never
/// more than that bound whatever the queue depth; a reading whose bound runs
/// out in the queue is cut (`deadline`) and the request routes as an unread
/// one does (the conservative reference, never a lower quality). A holder
/// whose own mark is older than one holder bound (a reading bound plus the
/// inventory bound: the classifier's existing bounds, no new constant) is
/// stuck (build 449 live check: the holder bound also covers a self_test
/// reading's confirmation, 2 x timeout + the inventory bound; owner order
/// 2026-11-04: one second call, the confirmation or the check-in probe, on
/// any ask-back-shaped reading): the reading then runs unqueued (build 449's behaviour). A crashed
/// holder's lock is released by the kernel. A reading behind a local
/// GENERATION (one slot, no preemption) still waits for it inside Ollama.
public struct LocalReadingQueue: Sendable {
    public let lockFile: URL
    public init(lockFile: URL) { self.lockFile = lockFile }
    /// The host's queue: every `os1` process shares it.
    public static func shared(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> LocalReadingQueue {
        LocalReadingQueue(lockFile: home.appendingPathComponent(".os1/local-router/reading.lock"))
    }

    /// A held turn: release it when the reading is done.
    public final class Turn: @unchecked Sendable {
        private var descriptor: Int32
        /// How long the reading waited for its turn (milliseconds).
        public let waitedMS: Int
        init(descriptor: Int32, waitedMS: Int) { self.descriptor = descriptor; self.waitedMS = waitedMS }
        public func release() {
            guard descriptor >= 0 else { return }
            _ = ftruncate(descriptor, 0)
            _ = flock(descriptor, LOCK_UN)
            close(descriptor)
            descriptor = -1
        }
        deinit { release() }
    }

    /// What a wait for the turn ended with.
    public enum Wait: Sendable {
        /// The turn: hold it for the reading, release it after.
        case turn(Turn)
        /// The queue cannot be used (no private directory, an unreadable
        /// file, a stuck holder, a cancelled task): the reading runs
        /// unqueued, exactly as before the queue.
        case unqueued
        /// The reading's own deadline passed in the queue (milliseconds
        /// waited): it is cut, never run late.
        case deadline(waitedMS: Int)
    }

    /// The ticket prefix of a waiter in the lock's directory.
    static let ticketPrefix = "reading.ticket."

    /// Waits for the turn, after every earlier waiter, until `deadline`.
    /// `holderBound`: how long one holder may keep the turn (its reading
    /// bound, the second call's bound (a self_test reading's confirmation;
    /// owner order 2026-11-04: any other ask-back-shaped reading's check-in
    /// probe) and the inventory
    /// bound), read from the holder's own mark; a
    /// holder past it is stuck. `poll` is the wait's granularity.
    public func turn(until deadline: Date, holderBound: TimeInterval, poll: TimeInterval = 0.05) async -> Wait {
        let started = Date()
        func waited() -> Int { max(0, Int(Date().timeIntervalSince(started) * 1000)) }
        let directory = lockFile.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path),
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0 else { return .unqueued }
        let descriptor = open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .unqueued }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else {
            close(descriptor); return .unqueued
        }
        // This waiter's ticket: created under a private name, locked, then
        // renamed into the queue, so a ticket in the queue is always locked
        // by a live waiter (an unlocked one is a dead waiter's).
        guard let ticket = Ticket(directory: directory) else { close(descriptor); return .unqueued }
        defer { ticket.leave() }
        while true {
            if !ticket.anyLiveAhead(), flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                let mark = "\(getpid()) \(Int64(Date().timeIntervalSince1970 * 1000))\n"
                _ = ftruncate(descriptor, 0)
                _ = mark.withCString { pwrite(descriptor, $0, strlen($0), 0) }
                return .turn(Turn(descriptor: descriptor, waitedMS: waited()))
            }
            guard !Task.isCancelled else { close(descriptor); return .unqueued }
            // The current holder's mark ("pid acquired-at-ms"): a holder that
            // has kept the turn past one holder bound is stuck.
            var buffer = [UInt8](repeating: 0, count: 64)
            let count = pread(descriptor, &buffer, buffer.count, 0)
            let fields = (count > 0 ? String(decoding: buffer[0..<count], as: UTF8.self) : "").split(whereSeparator: \.isWhitespace)
            if fields.count == 2, let acquired = Double(fields[1]),
               Date().timeIntervalSince1970 - acquired / 1000 > holderBound { close(descriptor); return .unqueued }
            if Date() >= deadline { close(descriptor); return .deadline(waitedMS: waited()) }
            try? await Task.sleep(nanoseconds: UInt64(max(0.001, min(poll, deadline.timeIntervalSinceNow)) * 1_000_000_000))
        }
    }

    /// One waiter's place in the queue: a locked file named by its arrival
    /// time (milliseconds, zero-padded so names sort by arrival), the process
    /// and a unique suffix.
    final class Ticket {
        let directory: URL
        let name: String
        private var descriptor: Int32
        init?(directory: URL) {
            self.directory = directory
            let arrival = String(format: "%015lld", Int64(Date().timeIntervalSince1970 * 1000))
            name = LocalReadingQueue.ticketPrefix + arrival + "." + String(getpid()) + "." + UUID().uuidString
            let draft = directory.appendingPathComponent(".draft." + UUID().uuidString)
            let fd = open(draft.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return nil }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0,
                  rename(draft.path, directory.appendingPathComponent(name).path) == 0 else {
                unlink(draft.path); close(fd); return nil
            }
            descriptor = fd
        }
        /// Whether a live waiter arrived before this one; a dead waiter's
        /// ticket found on the way is removed.
        func anyLiveAhead() -> Bool {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for other in names.filter({ $0.hasPrefix(LocalReadingQueue.ticketPrefix) }).sorted() where other < name {
                let path = directory.appendingPathComponent(other).path
                let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                if flock(fd, LOCK_EX | LOCK_NB) == 0 { unlink(path); continue }
                return true
            }
            return false
        }
        func leave() {
            guard descriptor >= 0 else { return }
            unlink(directory.appendingPathComponent(name).path)
            close(descriptor)
            descriptor = -1
        }
        deinit { leave() }
    }
}
