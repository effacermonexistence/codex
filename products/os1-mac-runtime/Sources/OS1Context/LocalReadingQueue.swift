import Darwin
import Foundation

/// Ship review of 449 (majors 4 and 6, the owner's order: quality first, then
/// quota, then latency): concurrent requests' local readings take the local
/// model ONE AT A TIME, each with its whole reading bound.
///
/// Measured 2026-11-03 on the owner's Air (Ollama 0.35.1, qwen3.5:9b, the
/// host's Swift path, artifacts law449/ship2/bench): the server runs one slot
/// and refuses more for this model ("model architecture does not currently
/// support parallel requests", architecture qwen35, with
/// OLLAMA_NUM_PARALLEL=2), so two readings sent together queue inside Ollama
/// and the later one spends its 12 s bound waiting: 6 of 12 (two in flight)
/// and 8 of 12 (three) were cut and routed without a reading (the reference,
/// at full price; never a lower quality). Here a reading first takes the
/// host's reading lock (flock on ~/.os1/local-router/reading.lock, shared by
/// every `os1` process); its bound starts when it holds it, so a queued
/// reading is late, never lost. The wait is bounded by the queue itself:
/// every holder is bounded by its own reading bound, so a holder that keeps
/// the lock longer than that bound plus the inventory bound (both the
/// classifier's existing bounds; no new constant) is stuck, and the reading
/// then proceeds without the lock (build 449's behaviour). A crashed holder's
/// lock is released by the kernel. A reading behind a local GENERATION (one
/// slot, no preemption) still waits for it inside Ollama: that case is
/// reported, not hidden (the same artifacts).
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

    /// Waits for the turn. `holderBound`: how long one holder may keep it
    /// (its reading bound); a holder past it is stuck. Returns nil when the
    /// lock cannot be used (no private directory, an unreadable file, a stuck
    /// holder, a cancelled task): the reading then runs unqueued, exactly as
    /// before. `poll` is the wait's granularity.
    public func turn(holderBound: TimeInterval, poll: TimeInterval = 0.05) async -> Turn? {
        let started = Date()
        let directory = lockFile.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path),
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0 else { return nil }
        let descriptor = open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else {
            close(descriptor); return nil
        }
        var holder: String? = nil, holderSeen = Date()
        while true {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                let waited = max(0, Int(Date().timeIntervalSince(started) * 1000))
                let mark = "\(getpid()) \(Int64(Date().timeIntervalSince1970 * 1000))\n"
                _ = ftruncate(descriptor, 0)
                _ = mark.withCString { pwrite(descriptor, $0, strlen($0), 0) }
                return Turn(descriptor: descriptor, waitedMS: waited)
            }
            guard errno == EWOULDBLOCK, !Task.isCancelled else { close(descriptor); return nil }
            // The current holder (its mark); a new holder restarts its bound.
            var buffer = [UInt8](repeating: 0, count: 64)
            let count = pread(descriptor, &buffer, buffer.count, 0)
            let current = count > 0 ? String(decoding: buffer[0..<count], as: UTF8.self) : ""
            if current != holder { holder = current; holderSeen = Date() }
            if Date().timeIntervalSince(holderSeen) > holderBound { close(descriptor); return nil }
            try? await Task.sleep(nanoseconds: UInt64(poll * 1_000_000_000))
        }
    }
}
