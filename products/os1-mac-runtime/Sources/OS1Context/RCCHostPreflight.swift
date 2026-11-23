import Foundation

/// Release 6b, lead decision S6-L15 A1/A2 (DIAG-CONCURRENCY-CLI.md): the task
/// preflight's loopback Ollama reads and the closed enum code of a host step
/// that failed before Core. Pure: `LocalRouterBridge` supplies the one request
/// (`fetch`) and the pause, so fixtures run every outcome without a network.
///
/// Stage 6 live check (2026-11-22): of 3-8 App submissions sent within
/// seconds, 3 failed before Core. With several tasks starting, the local
/// planner running and 16 GiB under memory pressure, the loopback Ollama
/// answered `/api/tags` later than the former 2 s cap (each request reached its
/// handler 1.2-1.5 s after it was sent; Ollama logs a client that hung up as a
/// 500). A slow or dropped loopback read is retried once within a wider bound.
/// A definite answer (any non-5xx status, with its body) returns at once, and
/// the caller judges it exactly as before. Build 449 learned the same for the
/// classifier's inventory read.
public enum RCCHostPreflight {
    /// A loopback read that still failed after its retry.
    public enum Failure: String, Error, Sendable {
        case ollamaTimeout = "rcc_host_ollama_timeout"
        case ollamaUnavailable = "rcc_host_ollama_unavailable"
    }
    public static let loopbackAttempts = 2
    /// Per attempt: 10 s per request, 12 s per resource (the former 2 s / 3 s).
    public static let loopbackRequestTimeout: TimeInterval = 10
    public static let loopbackResourceTimeout: TimeInterval = loopbackRequestTimeout + 2
    /// Between the two attempts.
    public static let loopbackPauseNanoseconds: UInt64 = 1_000_000_000
    /// Only these transport failures are retried: a timeout, a dropped
    /// connection, a refused connection (for example while launchd restarts
    /// Ollama). Any other error propagates at once, as before.
    public static let retriedCodes: [URLError.Code] = [.timedOut, .networkConnectionLost, .cannotConnectToHost]

    /// Lead decision S6-L28 (release 6b fix round 2): one deadline shared by
    /// every pre-Core loopback read of one configuration, 30 s from its
    /// first read. Each attempt is bounded by min(10 s, the time left), so
    /// the reads stay under the App's 45 s bound for status, cancel and
    /// correct, and the configuration's overall bound is again the seal
    /// check's.
    public static let loopbackDeadlineSeconds: TimeInterval = 30
    public final class LoopbackDeadline: @unchecked Sendable {
        public let seconds: TimeInterval
        private let clock: @Sendable () -> Date
        private let lock = NSLock()
        private var end: Date? // guarded by lock: set by the first read
        public init(seconds: TimeInterval = loopbackDeadlineSeconds, clock: @escaping @Sendable () -> Date = { Date() }) {
            self.seconds = seconds; self.clock = clock
        }
        /// The time left; the first call starts the deadline.
        public func remaining() -> TimeInterval {
            lock.lock(); defer { lock.unlock() }
            let now = clock()
            if end == nil { end = now.addingTimeInterval(seconds) }
            return end!.timeIntervalSince(now)
        }
    }

    /// The session configuration of one loopback read.
    public static func loopbackConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = loopbackRequestTimeout
        configuration.timeoutIntervalForResource = loopbackResourceTimeout
        return configuration
    }

    /// One loopback read with its retry. `fetch` makes one request and returns
    /// its body and HTTP status (0: no HTTP response); `pause` waits between
    /// attempts. A 5xx or a retried transport failure is tried again; after the
    /// last attempt it throws `Failure` (`ollamaTimeout` when the last attempt
    /// timed out, else `ollamaUnavailable`).
    public static func read(attempts: Int = loopbackAttempts, pause: () async throws -> Void,
                            fetch: () async throws -> (Data, Int)) async throws -> (data: Data, status: Int) {
        try await read(attempts: attempts, deadline: nil, pause: pause, attempt: { _ in try await fetch() })
    }
    /// Lead decision S6-L28: the same read under a configuration's shared
    /// `deadline`. `attempt(bound)` makes one request bounded by `bound`
    /// seconds (`bounded`: min(`attemptBound`, the time left)) and throws
    /// `URLError(.timedOut)` when it runs out. A read with no time left for
    /// an attempt fails with its step's own code, `rcc_host_ollama_timeout`.
    public static func read(attempts: Int = loopbackAttempts, deadline: LoopbackDeadline?,
                            attemptBound: TimeInterval = loopbackRequestTimeout, pause: () async throws -> Void,
                            attempt: (TimeInterval) async throws -> (Data, Int)) async throws -> (data: Data, status: Int) {
        var failure = Failure.ollamaUnavailable
        for number in 1...max(1, attempts) {
            if number > 1 {
                guard (deadline?.remaining() ?? attemptBound) > 0 else { throw Failure.ollamaTimeout }
                try await pause()
            }
            let left = deadline?.remaining() ?? attemptBound
            guard left > 0 else { throw Failure.ollamaTimeout }
            do {
                let (data, status) = try await attempt(min(attemptBound, left))
                guard (500...599).contains(status) else { return (data, status) }
                failure = .ollamaUnavailable
            } catch let error as URLError where retriedCodes.contains(error.code) {
                failure = error.code == .timedOut ? .ollamaTimeout : .ollamaUnavailable
            }
        }
        // S6-L28: a read whose time ran out reports the timeout, whatever its last attempt saw.
        if let deadline, deadline.remaining() <= 0 { throw Failure.ollamaTimeout }
        throw failure
    }
    /// S6-L28: one request bounded by `seconds`: its answer, or
    /// `URLError(.timedOut)` once `seconds` pass (the request is cancelled).
    /// Any error of the request itself propagates as it is.
    public static func bounded(_ seconds: TimeInterval,
                               _ fetch: @escaping @Sendable () async throws -> (Data, Int)) async throws -> (Data, Int) {
        guard seconds > 0 else { throw URLError(.timedOut) }
        return try await withThrowingTaskGroup(of: (Data, Int)?.self) { group in
            group.addTask { try await fetch() }
            group.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let answer = first else { throw URLError(.timedOut) }
            return answer
        }
    }

    /// A2: a run that never reached Core names the host step that failed,
    /// still as a closed enum code: provider stderr, paths and messages never
    /// cross the GUI boundary. nil keeps the generic code for anything else.
    public static func failureCode(_ error: Error) -> String? {
        if let failure = error as? Failure { return failure.rawValue }
        if let failure = error as? URLError {
            return failure.code == .timedOut ? "rcc_host_loopback_timeout" : "rcc_host_loopback_unavailable"
        }
        return nil
    }
}
