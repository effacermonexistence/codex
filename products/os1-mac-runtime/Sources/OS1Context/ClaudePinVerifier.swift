import Foundation
import CryptoKit
import Darwin

/// Release 3c fix round 2 (FIX-BRIEF-3C-2 G2-G4, G9, G11; REVIEW-FIX1 S2-S4,
/// N1, N9): every state transition of the pinned Claude CLI verification, with
/// the file system and every process run injected, so each rule is
/// fixture-tested. `ClaudeCLIHost` (the OS1 target) only wires real I/O here.
///
/// The rules: a measurement is published under a stamp (the pins file's bytes
/// and each pinned file's lstat stamp) and reused while the stamp is unchanged
/// and no pin's retry backoff has passed (F3, G11). While one caller measures,
/// another never waits: it reuses the published measurement of the same files
/// only, else the base lookup (F3, G4). Each pin is measured in fix F4's order
/// (resolved path inside the pins folder, sha256, anchored signature, and only
/// then `--version`), a pin whose stamp matches its verified entry is not
/// measured again, a pin in its own backoff is skipped, and every pin keeps its
/// own outcome (G3): a pin that verified is never recorded failed because
/// another pin failed or was skipped. B8 is unchanged: without a verified
/// primary no secondary runs.
public enum ClaudePinVerifier {
    // MARK: persisted state (`cli/claude/verify-state.json`, schema 1, unchanged from fix round 1)

    /// A fully verified pin, reused while its file's stamp is unchanged.
    public struct Verified: Codable, Equatable, Sendable {
        public let stamp: String
        public let sha256: String
        public let version: String
        public init(stamp: String, sha256: String, version: String) { self.stamp = stamp; self.sha256 = sha256; self.version = version }
    }
    /// A pin's own failed verification and its retry backoff (fix F3).
    public struct Failure: Codable, Equatable, Sendable {
        public let stamp: String
        public let failures: Int
        public let retryAt: Date
        public let reason: String
        public init(stamp: String, failures: Int, retryAt: Date, reason: String) {
            self.stamp = stamp; self.failures = failures; self.retryAt = retryAt; self.reason = reason
        }
    }
    /// Release 8a G: a pin's streak of interrupted measurements of the same
    /// file (`stamp`): how many in a row, and the latest cause. Review gap1-1:
    /// `at` is when the latest counted one was seen (nil in a streak written
    /// without it); one less than `interruptionSpacing` later is not counted.
    public struct Interruption: Codable, Equatable, Sendable {
        public let stamp: String
        public let count: Int
        public let cause: String
        public let at: Date?
        public init(stamp: String, count: Int, cause: String, at: Date? = nil) {
            self.stamp = stamp; self.count = count; self.cause = cause; self.at = at
        }
    }
    public struct State: Codable, Equatable, Sendable {
        public var schema = 1
        public var verified: [String: Verified] = [:]
        public var failed: [String: Failure] = [:]
        /// Release 8a G: the streaks by pinned path. Optional and nil when
        /// there is none, so a state without streaks is encoded exactly as
        /// before, a file an earlier build wrote (no key) decodes, and an
        /// earlier build ignores the key (and drops it at its next write).
        public var interrupted: [String: Interruption]?
        public init() {}
    }

    /// Retry backoff after the n-th consecutive failure of the same file: 60 s doubling, at most 1 h.
    public static func retryDelay(failures: Int) -> TimeInterval { min(3_600, 60 * pow(2, Double(max(0, min(failures, 16) - 1)))) }
    /// Release 8a G, review gap1-1 (lead decision 2026-11-26): an interrupted
    /// measurement counts toward `abortBound` only when the last counted one
    /// of the same file is at least this old (the first retry delay, 60 s); a
    /// sooner one keeps the pin pending without counting. Every caller that
    /// resolves the pins measures an interrupted pin again, so one catalog
    /// build, one health poll or one adapter would otherwise count up to three.
    public static let interruptionSpacing = retryDelay(failures: 1)
    /// Release 8a G, review gap1-1 (round 2, lead decision 2026-11-26 22:00):
    /// the interruptions an os1 process has counted, by pinned path and stamp.
    /// A process counts each file at most once (`IO.counted`), on top of the
    /// spacing between processes: a measurement stopped at its bound lasts
    /// longer than the spacing, so the callers of one build (its catalog, its
    /// probes, its adapter) could otherwise still count it two or three times.
    public final class CountedInterruptions: @unchecked Sendable {
        private let lock = NSLock()
        private var counted = Set<String>() // guarded by lock
        public init() {}
        /// Records the file's interruption as counted: true only the first time in this set.
        public func first(_ path: String, stamp: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return counted.insert(path + "\u{0}" + stamp).inserted
        }
    }
    /// The process's own set: every `IO` uses it unless a fixture gives a
    /// measurement that stands for another process its own set.
    public static let processCounted = CountedInterruptions()

    /// Lead decision S6-L23 (release 6b fix round 2): what one `codesign` or
    /// `--version` run answered, or that it was aborted: cancelled, killed
    /// or timed out. An aborted run is not a verification result.
    /// Lead decision S6-L58 (fix round 3b): `failed` is a negative result
    /// that names its own cause (a run that could not start for a stable
    /// local reason): recorded for that pin with the usual backoff.
    /// Release 8a G: `interrupted` is an abort that counts toward the bound
    /// (`abortBound`), with its cause: not a result now, but one that can
    /// repeat for the same file for ever (OS-1's own time bound, a SIGKILL,
    /// a run that could not be started for a reason other than the pinned
    /// file). `aborted` is a deliberate stop (a cancellation, SIGTERM, SIGINT,
    /// SIGHUP, SIGQUIT): never counted.
    public enum Run<Value: Equatable>: Equatable {
        case done(Value)
        case aborted
        case failed(String)
        case interrupted(String)
    }
    /// Lead decision S6-L51 (release 6b fix round 3; PV-F4, PV-F5): how one
    /// `codesign` or `--version` run ended, as the host observed it.
    public enum RunEnd: Equatable, Sendable {
        /// The child ran and exited on its own, whatever its status: a result.
        case exited
        /// OS-1 stopped the run at its own time bound (release 8a G: a
        /// cancellation is `cancelled`).
        case stopped
        /// Release 8a G: OS-1 cancelled the run (`ExecutionCancellation`): a deliberate stop.
        case cancelled
        /// The child died by this signal.
        case signaled(Int32)
        /// The run never started (or its result could not be read).
        /// `pinnedFile`: because the pinned file itself is missing or not
        /// executable; false for every other reason (no capture directory or
        /// handles, a spawn failure).
        case notStarted(pinnedFile: Bool)
        /// Lead decision S6-L58 (fix round 3b): the launch itself failed with
        /// this errno (0: not known).
        case launchFailed(Int32)
    }
    /// S6-L51: the signals that end a run from outside (a kill, a logout, an
    /// interrupt). Any other signal is the child's own crash (SIGSEGV, SIGBUS,
    /// SIGILL, SIGABRT, SIGTRAP, SIGFPE, SIGSYS, ...): a negative result.
    public static let abortSignals: Set<Int32> = [SIGKILL, SIGTERM, SIGINT, SIGHUP, SIGQUIT]
    /// S6-L51: only a real abort counts as one. Aborted (not a verification
    /// result, nothing recorded): OS-1 stopped the run; the run died by an
    /// outside signal; the run never started for a reason other than the
    /// pinned file. A negative result, recorded with the usual backoff: any
    /// exit, a crash signal, a pinned file that is missing or not executable.
    public static func aborted(_ end: RunEnd) -> Bool {
        switch end {
        case .exited: return false
        case .stopped, .cancelled: return true
        case .signaled(let signal): return abortSignals.contains(signal)
        case .notStarted(let pinnedFile): return !pinnedFile
        // The executable of this run is not the pinned file (codesign): its
        // launch failure says nothing about the pin. A run of the pinned file
        // itself is judged by `versionVerdict` (S6-L58).
        case .launchFailed: return true
        }
    }
    /// Lead decision S6-L58 (release 6b fix round 3b; V3-2; refines S6-L51):
    /// a `--version` run that cannot start for a stable local cause is a
    /// negative result of that pin, with its own diagnostic and the usual
    /// backoff, never "verification still running" for ever.
    /// The launch errors that say the pinned file itself cannot be executed:
    /// missing (also a missing interpreter), no permission, not permitted, not
    /// an executable format, another CPU type.
    public static let unrunnableFileErrors: Set<Int32> = [ENOENT, EACCES, EPERM, ENOEXEC, EBADARCH]
    public static func errorName(_ code: Int32) -> String {
        switch code {
        case ENOENT: return "ENOENT"
        case EACCES: return "EACCES"
        case EPERM: return "EPERM"
        case ENOEXEC: return "ENOEXEC"
        case EBADARCH: return "EBADARCH"
        case EAGAIN: return "EAGAIN"
        case ENOMEM: return "ENOMEM"
        case EMFILE: return "EMFILE"
        case ENFILE: return "ENFILE"
        default: return "errno \(code)"
        }
    }
    /// S6-L58: the diagnostic of a pin whose file cannot be executed.
    public static func unrunnableFileReason(_ code: Int32?) -> String {
        "pinned file cannot be executed (" + (code.map(errorName) ?? "missing or not executable") + "); --version not run"
    }
    /// S6-L58: the diagnostic of a pin whose `--version` cannot run because
    /// OS-1's own version-home (`cli/claude/version-home`) is not a real
    /// directory of this user (a file, a symlink, another owner).
    public static let versionHomeUnusableReason =
        "version-home cannot be used (cli/claude/version-home must be a real directory owned by this user); --version not run"
    /// S6-L58: what one `--version` run of the pinned file answered, from how
    /// it ended (`end`; the host's initial value stands when nothing told it:
    /// the capture directory or its handles failed before the launch).
    /// - No usable version-home: this pin's own negative result (`failed`).
    /// - The launch failed because of the file (`unrunnableFileErrors`), or
    ///   the file was missing or not executable before the launch: `failed`.
    /// - Release 8a G: a resource failure (EAGAIN, ENOMEM, EMFILE, ENFILE,
    ///   any other or an unknown errno; the capture directory or its
    ///   handles), OS-1's own time bound (`timeout` seconds) or a SIGKILL:
    ///   `interrupted` with its cause (not a result now; counted toward
    ///   `abortBound`).
    /// - A cancellation or another outside signal: `aborted` (a deliberate
    ///   stop: not a result, nothing recorded, never counted).
    /// - Any exit or a crash signal: the answer itself (`done`).
    public static func versionVerdict(versionHomeUsable: Bool, end: RunEnd, version: String?, timeout: Int = 20) -> Run<String?> {
        guard versionHomeUsable else { return .failed(versionHomeUnusableReason) }
        switch end {
        case .launchFailed(let code) where unrunnableFileErrors.contains(code): return .failed(unrunnableFileReason(code))
        case .notStarted(pinnedFile: true): return .failed(unrunnableFileReason(nil))
        default:
            if let cause = interruption(end, run: "--version", timeout: timeout) { return .interrupted(cause) }
            return aborted(end) ? .aborted : .done(version)
        }
    }

    // MARK: release 8a G — bounded interruptions

    /// Release 8a G (LEAD-DECISIONS-6 lines 516 and 534; amends S6-L23,
    /// S6-L51 and S6-L58): after this many consecutive interrupted
    /// measurements of the same pinned file the pin is recorded as failed,
    /// with the usual backoff and a reason that names the cause. Before 8a a
    /// pinned copy whose `codesign` or `--version` always timed out stayed
    /// "verification still running" for ever: measured again by every catalog
    /// build, never recorded, never given a repair.
    public static let abortBound = 3
    /// The cause of an interrupted run, or nil when `end` is a result or a
    /// deliberate stop. Counted: OS-1 stopped the run at its own time bound;
    /// the run died by SIGKILL (OS-1 sends it only inside its time bound,
    /// which reports `stopped`; jetsam, `kill -9` and the kernel send it); the
    /// run could not be started for a reason other than the pinned file (the
    /// capture files or handles; a launch failure, which for `--version`
    /// reaches here only when it is not one of `unrunnableFileErrors`). Not
    /// counted: a cancellation, SIGTERM (OS-1's own deferral of a zero-model
    /// build stops its probes with it), SIGINT, SIGHUP, SIGQUIT.
    public static func interruption(_ end: RunEnd, run: String, timeout: Int) -> String? {
        switch end {
        case .stopped: return "\(run) did not finish within \(timeout) s (stopped by OS-1)"
        case .signaled(SIGKILL): return "\(run) was killed (SIGKILL)"
        case .notStarted(pinnedFile: false): return "\(run) could not be started (no capture files or handles)"
        case .launchFailed(let code): return "\(run) could not be started (\(errorName(code)))"
        case .exited, .cancelled, .signaled, .notStarted: return nil
        }
    }
    /// What one `codesign` run answered, from how it ended: interrupted with
    /// its cause, a deliberate stop (`aborted`), or the answer itself.
    public static func signatureVerdict(end: RunEnd, verified: Bool, timeout: Int) -> Run<Bool> {
        if let cause = interruption(end, run: "codesign", timeout: timeout) { return .interrupted(cause) }
        return aborted(end) ? .aborted : .done(verified)
    }
    /// The failure reason of a pin recorded at the bound.
    public static func interruptedReason(_ cause: String, count: Int) -> String {
        "\(cause) in \(count) consecutive measurements; counted as a failure"
    }

    /// What measuring reads and runs (fix F4 order, all injected).
    public struct IO {
        /// The file's own (device, inode, size, mtime, ctime) stamp; nil unless a regular file.
        public var stamp: (String) -> String?
        /// The resolved path lies inside the pins folder (`pathInside`).
        public var pathAllowed: (String) -> Bool
        public var sha256: (String) -> String?
        /// The anchored code requirement (`codesign --verify -R`); never runs the file.
        /// S6-L23: `.aborted` when the check was cancelled, killed or timed out.
        public var signature: (String) -> Run<Bool>
        /// Runs the file's `--version`: asked only after its hash and signature verified.
        /// S6-L23: `.aborted` when the run was cancelled, killed or timed out.
        public var versionReport: (String) -> Run<String?>
        /// Fix H2: why a refused path is refused (`pathProblem`); nil = outside the folder.
        public var pathProblem: (String) -> String?
        /// Release 8a G: the host's clock (nil: the measurement's start time, a
        /// fixed clock). Review F-G-H-2: read once a pin's runs have ended (a
        /// counted interruption is stamped with it) and, in round 2, when the
        /// measurement ends: a failure recorded at the bound waits from then.
        public var now: (() -> Date)? = nil
        /// Release 8a G, review gap1-1 (round 2): the os1 process's counted
        /// interruptions (`CountedInterruptions`, by default `processCounted`).
        public var counted = ClaudePinVerifier.processCounted
        /// Runs that always finish (fixtures; a run's own negative answer is a result).
        public init(stamp: @escaping (String) -> String?, pathAllowed: @escaping (String) -> Bool,
                    sha256: @escaping (String) -> String?, signatureVerified: @escaping (String) -> Bool,
                    version: @escaping (String) -> String?, pathProblem: @escaping (String) -> String? = { _ in nil }) {
            self.init(stamp: stamp, pathAllowed: pathAllowed, sha256: sha256, signature: { .done(signatureVerified($0)) },
                      versionReport: { .done(version($0)) }, pathProblem: pathProblem)
        }
        /// S6-L23: runs that report an abort separately from a negative answer.
        public init(stamp: @escaping (String) -> String?, pathAllowed: @escaping (String) -> Bool,
                    sha256: @escaping (String) -> String?, signature: @escaping (String) -> Run<Bool>,
                    versionReport: @escaping (String) -> Run<String?>, pathProblem: @escaping (String) -> String? = { _ in nil }) {
            self.stamp = stamp; self.pathAllowed = pathAllowed; self.sha256 = sha256
            self.signature = signature; self.versionReport = versionReport; self.pathProblem = pathProblem
        }
    }

    /// The key a measurement is published under: the pins file's bytes and each
    /// pinned file's stamp. A replaced, touched or removed file, or an edited
    /// pins file, is a new key.
    public static func stamp(pinsData: Data, pinsDirectory: String, fileStamp: (String) -> String?) -> String {
        let pins = (try? ClaudeCLI.parsePins(pinsData, pinsDirectory: pinsDirectory)) ?? []
        return RCCRuntimeContract.digest(pinsData) + "|" + pins.map { fileStamp($0.path) ?? "missing" }.joined(separator: "|")
    }

    // MARK: F3 / G4 / G11 / S6-L14 — reuse, measure, or wait

    /// What one caller does with the published measurement.
    public enum Step: Equatable, Sendable { case reuse, measure, wait }
    /// Reuse the published measurement while its stamp is the current one and
    /// no pin's backoff has passed (G11: a long-lived process re-measures after
    /// the retry time); else measure, unless another caller is measuring: then
    /// reuse a measurement of the same files (F3: never wait for those), else
    /// wait for that measurement and decide again. Lead decision S6-L14: a
    /// caller with no measurement of the current files never takes the base
    /// lookup (before 6b it did, and a fresh catalog's parallel probes ran the
    /// owner's own CLI); G4 holds: a replaced file is never run before its
    /// hash is compared.
    public static func step(publishedStamp: String?, validUntil: Date?, stamp: String, measuring: Bool, now: Date) -> Step {
        let same = publishedStamp == stamp
        if same, validUntil.map({ now < $0 }) ?? true { return .reuse }
        guard measuring else { return .measure }
        return same ? .reuse : .wait
    }
    /// The resolution written to `status.json` while a measurement does real
    /// work (G11), and (lead decision S6-L23) the one the measuring caller
    /// gets when its measurement was aborted: pins configured, no primary, so
    /// Claude is not run by that caller (S6-L14: never the base lookup).
    /// (Defined in `ClaudeCLI` since S6-L17, which reads it without this type.)
    public static let inProgress = ClaudeCLI.verificationInProgress

    /// Lead decision S6-L14: one process's published measurement (the host
    /// holds one instance; a new instance is a fresh process). A caller reuses
    /// the published measurement of the current files; else it measures,
    /// outside the lock (F3: a caller that can reuse never waits behind it),
    /// and publishes; while another caller measures other files it waits for
    /// that measurement and decides again with a fresh stamp. The catalog
    /// also resolves once before its parallel probes start, so they reuse.
    public final class Gate: @unchecked Sendable {
        public typealias Measured = (resolution: ClaudeCLI.Resolution, validUntil: Date?)
        /// Lead decision S6-L51: a measurement with whether it may be
        /// published. One in which a secondary's own run was aborted is not
        /// reused by a resolving caller: the next one measures that secondary
        /// again. (S6-L57: the published readers still read it.)
        public typealias Outcome = (resolution: ClaudeCLI.Resolution, validUntil: Date?, publish: Bool)
        private let condition = NSCondition()
        private var published: (stamp: String, resolution: ClaudeCLI.Resolution, validUntil: Date?)? // guarded by condition
        /// Lead decision S6-L57 (release 6b fix round 3b; V3-1): the latest
        /// measurement in which a pin other than the primary was aborted
        /// (`Outcome.publish` false, not `inProgress`). It still serves its
        /// verified pins: the published readers (`published`,
        /// `publishedOrStart`: the Fleet heartbeat, the usage probes) read it
        /// when nothing is published for the current files. A resolving
        /// caller (`resolution`) never reuses it: it measures the aborted pin
        /// again on its next call.
        private var partial: (stamp: String, resolution: ClaudeCLI.Resolution, validUntil: Date?)? // guarded by condition
        private var measuring = false // guarded by condition
        /// How long a caller waits for another caller's measurement: longer
        /// than one measurement can take (two pins, each a hash, a 60 s
        /// signature check and a 20 s `--version`).
        public let waitLimit: TimeInterval
        public init(waitLimit: TimeInterval = 180) { self.waitLimit = waitLimit }

        /// `read` re-reads the pins file and re-stats every pinned file at
        /// each decision (also after a wait); `measure` verifies what it read.
        /// Lead decision S6-L23: a measurement that was aborted (it returns
        /// `inProgress`) is not published: only its caller gets "verification
        /// in progress", and the next caller measures again. A wait that
        /// outlasts `waitLimit` gets `ClaudeCLI.verificationStillRunning`.
        public func resolution<Context>(read: () -> (stamp: String, context: Context), now: () -> Date,
                                        measure: (Context) -> Measured) -> ClaudeCLI.Resolution {
            resolution(read: read, now: now, outcome: { context in
                let measured = measure(context)
                return (measured.resolution, measured.validUntil, true)
            })
        }
        /// Lead decision S6-L51: as above, with the measurement saying whether
        /// it may be published (`Outcome.publish`). An aborted measurement
        /// (`inProgress`) is never published (S6-L23).
        public func resolution<Context>(read: () -> (stamp: String, context: Context), now: () -> Date,
                                        outcome measure: (Context) -> Outcome) -> ClaudeCLI.Resolution {
            let deadline = Date().addingTimeInterval(waitLimit)
            while true {
                let current = read()
                condition.lock()
                switch ClaudePinVerifier.step(publishedStamp: published?.stamp, validUntil: published?.validUntil,
                                              stamp: current.stamp, measuring: measuring, now: now()) {
                case .reuse:
                    let value = published?.resolution ?? ClaudePinVerifier.inProgress
                    condition.unlock(); return value
                case .measure:
                    measuring = true; condition.unlock()
                    let result = measure(current.context)
                    condition.lock()
                    if result.resolution != ClaudePinVerifier.inProgress {
                        if result.publish {
                            published = (current.stamp, result.resolution, result.validUntil); partial = nil
                        } else {
                            // S6-L57: readable by the published readers only; never reused by a resolving caller.
                            partial = (current.stamp, result.resolution, result.validUntil)
                        }
                    }
                    measuring = false
                    condition.broadcast(); condition.unlock()
                    return result.resolution
                case .wait:
                    while measuring, condition.wait(until: deadline) {}
                    let outlasted = measuring
                    condition.unlock()
                    if outlasted { return ClaudeCLI.verificationStillRunning }
                }
            }
        }
        /// Lead decision S6-L23: every decision, also the one after a wait,
        /// uses `clock`'s current time, and `measure` gets the time at which
        /// the measurement starts (never the time the caller entered).
        public func resolution<Context>(read: () -> (stamp: String, context: Context), clock: () -> Date,
                                        measure: (Context, Date) -> Measured) -> ClaudeCLI.Resolution {
            resolution(read: read, now: clock, measure: { measure($0, clock()) })
        }
        /// S6-L23 and S6-L51 together: the clock as above, the measurement with its `publish` flag.
        public func resolution<Context>(read: () -> (stamp: String, context: Context), clock: () -> Date,
                                        outcome measure: (Context, Date) -> Outcome) -> ClaudeCLI.Resolution {
            resolution(read: read, now: clock, outcome: { measure($0, clock()) })
        }
        /// Lead decision S6-L29: the published measurement of the current
        /// files, read without waiting and without measuring. Nil while a
        /// measurement is in progress, when none is published, when the
        /// published one is of other files, or when a pin's retry time has
        /// passed (a caller that may wait would then measure again).
        /// Lead decision S6-L57: else the latest partial measurement of the
        /// current files (a pin other than the primary was aborted), by the
        /// same rules.
        public func published<Context>(read: () -> (stamp: String, context: Context), now: Date) -> ClaudeCLI.Resolution? {
            let current = read()
            condition.lock(); defer { condition.unlock() }
            return readable(stamp: current.stamp, now: now)
        }
        /// What a published reader may read now (the condition lock is held):
        /// the published measurement of the current files, else (S6-L57) the
        /// partial one, each only before its own retry time; nothing while a
        /// measurement runs.
        private func readable(stamp: String, now: Date) -> ClaudeCLI.Resolution? {
            guard !measuring else { return nil }
            for slot in [published, partial] {
                if let slot, slot.stamp == stamp, slot.validUntil.map({ now < $0 }) ?? true { return slot.resolution }
            }
            return nil
        }
        private var detached = false // guarded by condition
        /// Lead decision S6-L50 (release 6b fix round 3; PV-F1): `published`
        /// for a reader that must always be able to get a resolution later
        /// (the Fleet heartbeat, the usage probe). When nothing is published
        /// for the current files and no measurement is running, `start` is
        /// called once: it starts one detached resolution (single flight: not
        /// again until `detachedFinished`). The reader still gets nil for this
        /// round: it never waits and never uses the base lookup.
        public func publishedOrStart<Context>(read: () -> (stamp: String, context: Context), now: Date,
                                              start: () -> Void) -> ClaudeCLI.Resolution? {
            let current = read()
            condition.lock()
            if let value = readable(stamp: current.stamp, now: now) {
                condition.unlock(); return value
            }
            let begin = !measuring && !detached
            if begin { detached = true }
            condition.unlock()
            if begin { start() }
            return nil
        }
        /// S6-L50: the detached resolution `publishedOrStart` started has returned.
        public func detachedFinished() { condition.lock(); detached = false; condition.unlock() }
    }

    // MARK: F3 / F4 / G3 — one measurement

    public struct Measurement: Equatable {
        /// Lead decision S6-L23: `inProgress` when a run was aborted (the
        /// measurement is then not a result and is not published).
        public let resolution: ClaudeCLI.Resolution
        public let state: State
        /// Fix G11: the earliest retry time of a pin in its backoff (failed now
        /// or skipped); the measurement is not reused after it. Nil: reused
        /// until the stamp changes.
        public let validUntil: Date?
        /// Lead decision S6-L51: some pin's own run was aborted (that pin is
        /// skipped for this caller and nothing is recorded for it). Such a
        /// measurement is not published: the next resolving caller measures
        /// that pin again (S6-L57: the published readers still read its
        /// verified pins). With an aborted primary the resolution is `inProgress`.
        public let partial: Bool
        public init(resolution: ClaudeCLI.Resolution, state: State, validUntil: Date?, partial: Bool = false) {
            self.resolution = resolution; self.state = state; self.validUntil = validUntil; self.partial = partial
        }
        /// S6-L23, refined by S6-L51: the primary's own `codesign` or
        /// `--version` run was aborted, so this caller has no result.
        public var aborted: Bool { resolution == ClaudePinVerifier.inProgress }
    }

    /// Whether `pin` is still in its own retry backoff (same file, retry time ahead).
    static func backoff(_ pin: ClaudeCLI.Pin, state: State, stamp: String?, now: Date) -> Failure? {
        guard let failure = state.failed[pin.path], failure.stamp == stamp, failure.retryAt > now else { return nil }
        return failure
    }
    static func reusable(_ pin: ClaudeCLI.Pin, state: State, stamp: String?) -> Verified? {
        guard let entry = state.verified[pin.path], entry.stamp == stamp, entry.sha256 == pin.sha256, entry.version == pin.version else { return nil }
        return entry
    }

    /// The versions a measurement must really verify now (hash, signature,
    /// run): not reusable from a verified entry, not in a backoff. Empty: the
    /// measurement only reads state (the host then writes no in-progress status).
    public static func pending(pinsData: Data, pinsDirectory: String, state: State, now: Date, stamp: (String) -> String?) -> [String] {
        let pins = (try? ClaudeCLI.parsePins(pinsData, pinsDirectory: pinsDirectory)) ?? []
        return pins.filter { pin in
            // A missing file costs nothing to measure; only a file on disk is hashed, checked and run.
            guard let current = stamp(pin.path) else { return false }
            return backoff(pin, state: state, stamp: current, now: now) == nil && reusable(pin, state: state, stamp: current) == nil
        }.map(\.version)
    }

    public static func measure(pinsData: Data, pinsDirectory: String, state previous: State, now: Date, io: IO) -> Measurement {
        var state = previous
        guard let pins = try? ClaudeCLI.parsePins(pinsData, pinsDirectory: pinsDirectory) else {
            // A malformed file pins nothing: no entry is kept, nothing is measured.
            return Measurement(resolution: ClaudeCLI.resolve(pinsData: pinsData, pinsDirectory: pinsDirectory, measure: refusing),
                               state: State(), validUntil: nil)
        }
        var outcomes: [ClaudeCLI.PinOutcome] = []
        // Lead decision S6-L51: an abort is per pin.
        var abortedPrimary = false, abortedAny = false
        var abortedPaths = Set<String>()
        // Review F-G-H-2 (round 2): the pins recorded failed at the bound; their retry time is taken when the measurement ends.
        var atBound: [String] = []
        for pin in pins {
            let current = io.stamp(pin.path)
            if let failure = backoff(pin, state: state, stamp: current, now: now) {
                outcomes.append(.skipped("\(failure.reason); retried after \(ISO8601DateFormatter().string(from: failure.retryAt))"))
                continue
            }
            // A verified entry of the same file stands for its hash, signature and version (no re-measure).
            let entry = reusable(pin, state: state, stamp: current)
            // Lead decision S6-L23: a run that was cancelled, killed or timed out is not a result.
            var pinAborted = false
            // Lead decision S6-L58: a run that could not start for a stable local cause names its own reason.
            var ownFailure: String?
            // Release 8a G: a run that was interrupted (a counted abort), with its cause.
            var pinInterrupted: String?
            var measurer = ClaudeCLI.Measurer(pathAllowed: io.pathAllowed,
                sha256: { entry?.sha256 ?? io.sha256($0) },
                signatureVerified: { path in
                    if entry != nil { return true }
                    switch io.signature(path) {
                    case .done(let verified): return verified
                    case .aborted: pinAborted = true; return false
                    case .interrupted(let cause): pinInterrupted = cause; return false
                    case .failed(let why): ownFailure = why; return false
                    }
                },
                version: { path in
                    if let version = entry?.version { return version }
                    switch io.versionReport(path) {
                    case .done(let version): return version
                    case .aborted: pinAborted = true; return nil
                    case .interrupted(let cause): pinInterrupted = cause; return nil
                    case .failed(let why): ownFailure = why; return nil
                    }
                })
            measurer.pathProblem = io.pathProblem
            var outcome = ClaudeCLI.check(pin, measure: measurer)
            if let ownFailure, case .failed = outcome { outcome = .failed(ownFailure) }
            let key = current ?? "missing"
            // Release 8a G: an interrupted run adds to this file's streak. Below the bound it is an abort as
            // before (S6-L23: nothing failed, the pin pending for this caller); at the bound it is this pin's own
            // failure, with the usual backoff and a reason that names the cause. The streak is then kept, so
            // every further interruption after a backoff is recorded at once (the backoff doubling) until a
            // run answers.
            var keepStreak = false
            // Review gap1-1: at most one counted interruption per file and spacing. Every caller that resolves the
            // pins measures an interrupted pin again (a catalog build, a health poll and an adapter each have up to
            // three), so an interruption sooner than `interruptionSpacing` after the last counted one keeps the pin
            // pending without counting (S6-L23, as below the bound).
            let last = state.interrupted?[pin.path].flatMap { $0.stamp == key ? $0 : nil }
            if pinInterrupted != nil, let at = last?.at, now < at.addingTimeInterval(interruptionSpacing) {
                pinAborted = true
            } else if pinInterrupted != nil, !io.counted.first(pin.path, stamp: key) {
                // Review gap1-1 (round 2): and at most once per file in one os1 process (`IO.counted`): a measurement
                // stopped at its bound lasts longer than the spacing, so the next caller of the same build would count
                // it again. Pending without counting, as inside the spacing.
                pinAborted = true
            } else if let cause = pinInterrupted {
                let streak = (last?.count ?? 0) + 1
                var streaks = state.interrupted ?? [:]
                streaks[pin.path] = Interruption(stamp: key, count: streak, cause: cause, at: io.now?() ?? now)
                state.interrupted = streaks
                if streak < abortBound { pinAborted = true } else { outcome = .failed(interruptedReason(cause, count: streak)); keepStreak = true }
            }
            // S6-L23: record nothing for an aborted pin: no failure, no backoff, its verified entry kept.
            // S6-L51: the pin is skipped for this caller only, with the pending note (never a failed-pin reason).
            // Release 8a G: a deliberate stop neither adds to the streak nor ends it.
            if pinAborted {
                abortedAny = true; abortedPrimary = abortedPrimary || pin.primary
                abortedPaths.insert(pin.path)
                outcomes.append(.skipped(ClaudeCLI.pinPendingNote)); continue
            }
            outcomes.append(outcome)
            switch outcome {
            case .verified:
                state.verified[pin.path] = Verified(stamp: key, sha256: pin.sha256, version: pin.version)
                state.failed[pin.path] = nil
                state.interrupted?[pin.path] = nil
            case .failed(let reason):
                // G3: only this pin's own failure; another pin keeps its entry.
                let failures = (state.failed[pin.path].map { $0.stamp == key ? $0.failures : 0 } ?? 0) + 1
                state.failed[pin.path] = Failure(stamp: key, failures: failures,
                    retryAt: now.addingTimeInterval(retryDelay(failures: failures)), reason: reason)
                // Review F-G-H-2 (round 2): a failure recorded at the bound waits from the end of the measurement (below).
                if keepStreak { atBound.append(pin.path) }
                state.verified[pin.path] = nil
                // Release 8a G: a result of the run itself ends the streak.
                if !keepStreak { state.interrupted?[pin.path] = nil }
            case .skipped: break
            }
        }
        // Review F-G-H-2 (round 2): a failure recorded at the bound waits from when this measurement ends, as the host
        // publishes it then: its own counted run and every later pin's runs can each take their whole time bound, so a
        // retry time taken when its own runs ended could already have passed.
        if !atBound.isEmpty {
            let end = io.now?() ?? now
            for path in atBound {
                guard let failure = state.failed[path] else { continue }
                state.failed[path] = Failure(stamp: failure.stamp, failures: failure.failures,
                                             retryAt: end.addingTimeInterval(retryDelay(failures: failure.failures)), reason: failure.reason)
            }
        }
        for path in Set(state.verified.keys).union(state.failed.keys).union((state.interrupted ?? [:]).keys)
            where !pins.contains(where: { $0.path == path }) {
            state.verified[path] = nil; state.failed[path] = nil; state.interrupted?[path] = nil
        }
        if state.interrupted?.isEmpty == true { state.interrupted = nil }
        // S6-L23, refined by S6-L51: only an aborted PRIMARY leaves this caller without a result ("verification
        // in progress"; nothing publishes it); the other pins' own results (verified or failed) are kept.
        if abortedPrimary { return Measurement(resolution: inProgress, state: state, validUntil: nil, partial: true) }
        // Lead decision S6-L57: an aborted pin has no result now, so an older failure entry left as it was (its
        // retry time has passed, or it is of another file) sets no retry time for this measurement.
        let waiting = zip(pins, outcomes).compactMap { pin, outcome -> Date? in
            if case .verified = outcome { return nil }
            if abortedPaths.contains(pin.path) { return nil }
            return state.failed[pin.path]?.retryAt
        }
        // S6-L51: with only a secondary aborted the other pins' results form the resolution (a verified primary
        // stays); the measurement is partial, so it is not published and the next caller measures that secondary again.
        return Measurement(resolution: ClaudeCLI.assemble(pins: pins, outcomes: outcomes), state: state, validUntil: waiting.min(),
                           partial: abortedAny)
    }
    /// The measurer for "no pins": nothing is allowed, read or run.
    public static var refusing: ClaudeCLI.Measurer {
        ClaudeCLI.Measurer(pathAllowed: { _ in false }, sha256: { _ in nil }, signatureVerified: { _ in false }, version: { _ in nil })
    }

    // MARK: F4 — the resolved path

    /// Fix F4: the path lies inside the pins folder lexically, names a regular
    /// file (not a symlink), and its resolved path lies inside the folder's
    /// resolved path (no symlink in or below the folder escapes it).
    public static func pathInside(_ path: String, directory: String,
                                  isRegularFile: (String) -> Bool = ClaudePinVerifier.isRegularFile,
                                  realPath: (String) -> String? = ClaudePinVerifier.realPath) -> Bool {
        guard ClaudeCLI.pinPathInside(path, directory: directory), isRegularFile(path),
              let real = realPath(path), let folder = realPath(directory) else { return false }
        return real.hasPrefix(folder + "/")
    }
    /// Fix H2 (REVIEW-FIX2 N1): why a pinned path inside the folder is refused
    /// when it is not an escape from it: it is missing, or it is not a regular
    /// file (a symlink, a directory). Nil otherwise: "path outside" stands.
    public static func pathProblem(_ path: String, directory: String) -> String? {
        guard ClaudeCLI.pinPathInside(path, directory: directory) else { return nil }
        var value = stat()
        guard lstat(path, &value) == 0 else { return "file missing" }
        return (value.st_mode & S_IFMT) == S_IFREG ? nil : "not a regular file"
    }

    // MARK: F4 / H1 — the code signature

    /// The anchored code requirement every pinned binary must satisfy: an
    /// Apple-anchored chain whose leaf certificate's OU is Team ID Q6L2SF6YDW.
    public static let signingRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(ClaudeCLI.expectedTeamID)\""
    /// Fix H1 (REVIEW-FIX2 S1): the `codesign` arguments that check it:
    /// `--verify --strict`, `--deep` for an app bundle (checked at its `.app`
    /// root), `-R=<requirement>`, the path. Reads the signature; never runs the file.
    public static func signatureArguments(path: String) -> [String] {
        let bundle = path.range(of: ".app/Contents/MacOS/").map { String(path[..<$0.lowerBound]) + ".app" }
        return ["--verify", "--strict"] + (bundle == nil ? [] : ["--deep"]) + ["-R=" + signingRequirement, bundle ?? path]
    }

    // MARK: F6 / G9 — environments

    /// Fix F6: a launch of a binary inside OS-1's `cli/claude` folder carries
    /// `DISABLE_AUTOUPDATER=1` (a pinned copy never updates itself); the owner's
    /// own lookup is launched exactly as the base build launched it.
    public static func launchEnvironment(executable: String, base: [String: String], pinsDirectory: String) -> [String: String] {
        ClaudeCLI.pinPathInside(executable, directory: pinsDirectory)
            ? base.merging(["DISABLE_AUTOUPDATER": "1"]) { _, pinned in pinned } : base
    }
    /// Fix G9 (decision 31): every `--version` run of a Claude CLI copy (a pin
    /// being verified, the base lookup's version) runs with the auto-updater off
    /// and OS-1's own empty config directory, never the owner's `~/.claude`.
    public static func versionEnvironment(versionHome: String) -> [String: String] {
        ["DISABLE_AUTOUPDATER": "1", "CLAUDE_CONFIG_DIR": versionHome]
    }
    /// `cli/claude/version-home`, created 0700 when missing and brought to 0700
    /// when it exists (fix H3). Nil when it cannot be made, is not a real
    /// directory (a symlink, a file) or is not `owner`'s: then no version run happens.
    public static func versionHome(pinsDirectory: String, owner: uid_t = getuid()) -> String? {
        let path = (pinsDirectory.hasSuffix("/") ? String(pinsDirectory.dropLast()) : pinsDirectory) + "/version-home"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var value = stat()
        guard lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFDIR, value.st_uid == owner else { return nil }
        if value.st_mode & 0o7777 != 0o700 {
            guard chmod(path, 0o700) == 0, lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFDIR,
                  value.st_mode & 0o7777 == 0o700 else { return nil }
        }
        return path
    }
    /// The CLI version a file reports (`<version> (Claude Code)`): its first
    /// word. `run(path, arguments, environment)` is the process runner.
    public static func reportedVersion(_ path: String, versionHome: String?,
                                       run: (String, [String], [String: String]) -> (Int32, Data)?) -> String? {
        guard let versionHome, let output = run(path, ["--version"], versionEnvironment(versionHome: versionHome)),
              output.0 == 0 else { return nil }
        return String(decoding: output.1, as: UTF8.self).split(whereSeparator: { $0 == " " || $0.isNewline }).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    // MARK: F7 — the base lookup's version (no pins)

    public static func isVersion(_ text: String) -> Bool {
        text.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil && !text.contains(where: \.isNewline)
    }
    /// The installer's version-named file (`~/.local/share/claude/versions/2.1.290`): its name.
    public static func versionFromName(_ path: String) -> String? {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return isVersion(name) ? name : nil
    }
    /// `cli/claude/lookup-version.json`.
    public struct LookupVersion: Codable, Equatable, Sendable {
        public let path: String
        public let size: Int64
        public let mtime: Double
        public let version: String
        public init(path: String, size: Int64, mtime: Double, version: String) {
            self.path = path; self.size = size; self.mtime = mtime; self.version = version
        }
    }
    /// Fix F7: the base lookup's CLI version, cached by resolved path, size and
    /// mtime: a matching record is reused (nothing runs); else the version-named
    /// file names it; else `run` (its `--version`). Not dotted numbers: nil.
    /// `store` is the record to write (nil when the cached one was reused).
    public static func lookupVersion(path: String, size: Int64, mtime: Double, cached: LookupVersion?,
                                     run: () -> String?) -> (version: String, store: LookupVersion?)? {
        if let cached, cached.path == path, cached.size == size, cached.mtime == mtime, isVersion(cached.version) {
            return (cached.version, nil)
        }
        guard let version = versionFromName(path) ?? run(), isVersion(version) else { return nil }
        return (version, LookupVersion(path: path, size: size, mtime: mtime, version: version))
    }

    // MARK: real file access (default I/O)

    /// (device, inode, size, mtime, ctime) of the file itself (lstat): a copy
    /// with a forged mtime still changes inode or ctime. Nil unless a regular file.
    public static func fileStamp(_ path: String) -> String? {
        var value = stat()
        guard lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFREG else { return nil }
        return "\(value.st_dev):\(value.st_ino):\(value.st_size):\(value.st_mtimespec.tv_sec).\(value.st_mtimespec.tv_nsec):" +
            "\(value.st_ctimespec.tv_sec).\(value.st_ctimespec.tv_nsec)"
    }
    public static func isRegularFile(_ path: String) -> Bool {
        var value = stat()
        return lstat(path, &value) == 0 && (value.st_mode & S_IFMT) == S_IFREG
    }
    public static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    public static func hashFile(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: Owner-facing pin texts (release 6b fix round 2)

/// Localized (`os1Tr`), so kept out of `ClaudeCLI.swift`, which
/// scripts/test-native-model-coverage.py compiles on its own.
public extension ClaudeCLI {
    /// Lead decision S6-L22 (release 6b fix round 2): what health, the
    /// accounts panel and the legacy route reason show while a pins file
    /// exists and the primary does not verify: the pin failure and its repair
    /// (never "executable missing" or "Installation needed"); the pending
    /// wording while the verification has no result yet. Nil when the
    /// primary verified or no pins file exists.
    static func unavailableDetail(_ resolution: Resolution) -> String? {
        guard resolution.pinsConfigured, resolution.primary == nil else { return nil }
        if resolution.verificationPending {
            return os1Tr("Claude CLI 고정본(pin) 검증이 아직 진행 중이라 이번 요청은 Claude를 실행하지 않음 · 다음 빌드에서 다시 확인",
                         "Claude CLI pin verification is still running, so this request does not run Claude · retried next build")
        }
        // Health keeps at most 600 characters of a detail: the reasons are
        // bounded and the repair is the short form (doctor prints the full one).
        var reasons = resolution.diagnostics.prefix(3).joined(separator: "; ")
        if reasons.count > 240 { reasons = String(reasons.prefix(239)) + "…" }
        return os1Tr("Claude CLI 고정본(pins)이 검증되지 않아 어느 계정으로도 Claude를 실행하지 않음 (\(reasons)) · 복구: " + pinRepairShortKorean,
                     "Claude CLI pins not verified, so no account runs Claude (\(reasons)) · repair: " + pinRepairShort)
    }
    /// Lead decision S6-L33 (release 6b fix round 2): what the App and the CLI
    /// show for a `no_routable_candidate` hold that includes
    /// `claude_pins_unverified`: the pin failure and its repair, with every
    /// other exclusion (Codex's own, such as quota_zero) stated as it is.
    /// Never "usage used up", never a sign-in. Nil for any other hold.
    /// Lead decision S6-L52 (fix round 3): a hold that includes
    /// `claude_pins_verifying` (the verification has no result yet) says that
    /// the pinned CLI is still being verified and is checked again on the
    /// next build. It names no repair (nothing failed), and still states
    /// every other exclusion as it is.
    /// Release 8a A (S6-L44 item 6; owner rule 2026-11-10): in `language`, the
    /// request's (`OS1ReplyLanguage.forRequest`); nil is the interface language.
    static func pinsHoldText(_ error: String?, language: String? = nil) -> String? {
        guard let error, error.hasPrefix("no_routable_candidate:") else { return nil }
        let reasons = error.dropFirst("no_routable_candidate:".count).split(separator: ",").map(String.init)
        let pinReasons: Set<String> = ["claude_pins_unverified", "claude_pins_verifying"]
        guard reasons.contains(where: pinReasons.contains) else { return nil }
        let others = reasons.filter { !pinReasons.contains($0) }
        if !reasons.contains("claude_pins_unverified") {
            return OS1ReplyLanguage.pick(
                "지금 보낼 수 있는 모델이 없어요 · Claude CLI 고정본(pin)을 아직 검증하는 중이라 Claude를 실행하지 않음 · 다음 빌드에서 다시 확인" +
                    (others.isEmpty ? "" : " · 다른 제외 사유: " + others.joined(separator: ", ")),
                "No model can take this now · the pinned Claude CLI is still being verified, so Claude is not run · checked again on the next build" +
                    (others.isEmpty ? "" : " · other exclusions: " + others.joined(separator: ", ")),
                language: language)
        }
        return OS1ReplyLanguage.pick(
            "지금 보낼 수 있는 모델이 없어요 · Claude CLI 고정본(pin)이 검증될 때까지 Claude를 실행하지 않음 · 복구: " +
                pinRepairShortKorean + (others.isEmpty ? "" : " · 다른 제외 사유: " + others.joined(separator: ", ")),
            "No model can take this now · Claude is not run until its pinned CLI verifies · repair: " +
                pinRepairShort + (others.isEmpty ? "" : " · other exclusions: " + others.joined(separator: ", ")),
            language: language)
    }
    /// Release 8a item I (S6-L37, stage 8): what the App and the CLI show for a
    /// task held with `native_claude_pin_refused`: the pin check refused the
    /// Claude row at dispatch and no other candidate could run it. Nil for any
    /// other error. It says "the refused dispatches ran no model", never "no
    /// model was run": earlier nodes of the task may have run.
    static func pinRefusalHoldText(_ error: String?, language: String? = nil) -> String? {
        guard error == RCCRuntimeContract.nativeClaudePinRefused else { return nil }
        return OS1ReplyLanguage.pick(
            "지금 보낼 수 있는 모델이 없어요 · Claude CLI 고정본(pin) 확인에서 이 요청의 Claude 실행이 거부됐고, 대신 실행할 수 있는 " +
                "다른 후보가 없었어요 · 거부된 실행은 모델을 실행하지 않음 · 같은 요청을 다시 보내면 다시 확인 · 고정본 상태와 복구 방법: os1 doctor",
            "No model can take this now · the pinned Claude CLI check refused this request's Claude row at dispatch, and no other " +
                "candidate could run it · the refused dispatches ran no model · send the request again to check again · " +
                "pins and repair: os1 doctor",
            language: language)
    }
}
