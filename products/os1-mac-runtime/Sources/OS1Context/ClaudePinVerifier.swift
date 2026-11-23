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
    public struct State: Codable, Equatable, Sendable {
        public var schema = 1
        public var verified: [String: Verified] = [:]
        public var failed: [String: Failure] = [:]
        public init() {}
    }

    /// Retry backoff after the n-th consecutive failure of the same file: 60 s doubling, at most 1 h.
    public static func retryDelay(failures: Int) -> TimeInterval { min(3_600, 60 * pow(2, Double(max(0, min(failures, 16) - 1)))) }

    /// Lead decision S6-L23 (release 6b fix round 2): what one `codesign` or
    /// `--version` run answered, or that it was aborted: cancelled, killed
    /// or timed out. An aborted run is not a verification result.
    public enum Run<Value: Equatable>: Equatable {
        case done(Value)
        case aborted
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
        private let condition = NSCondition()
        private var published: (stamp: String, resolution: ClaudeCLI.Resolution, validUntil: Date?)? // guarded by condition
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
                        published = (current.stamp, result.resolution, result.validUntil)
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
        /// Lead decision S6-L29: the published measurement of the current
        /// files, read without waiting and without measuring. Nil while a
        /// measurement is in progress, when none is published, when the
        /// published one is of other files, or when a pin's retry time has
        /// passed (a caller that may wait would then measure again).
        public func published<Context>(read: () -> (stamp: String, context: Context), now: Date) -> ClaudeCLI.Resolution? {
            let current = read()
            condition.lock(); defer { condition.unlock() }
            guard !measuring, let published, published.stamp == current.stamp,
                  published.validUntil.map({ now < $0 }) ?? true else { return nil }
            return published.resolution
        }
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
        /// S6-L23: a `codesign` or `--version` run was cancelled, killed or timed out.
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
        var aborted = false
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
            var measurer = ClaudeCLI.Measurer(pathAllowed: io.pathAllowed,
                sha256: { entry?.sha256 ?? io.sha256($0) },
                signatureVerified: { path in
                    if entry != nil { return true }
                    switch io.signature(path) {
                    case .done(let verified): return verified
                    case .aborted: pinAborted = true; return false
                    }
                },
                version: { path in
                    if let version = entry?.version { return version }
                    switch io.versionReport(path) {
                    case .done(let version): return version
                    case .aborted: pinAborted = true; return nil
                    }
                })
            measurer.pathProblem = io.pathProblem
            let outcome = ClaudeCLI.check(pin, measure: measurer)
            // S6-L23: record nothing for an aborted pin: no failure, no backoff, its verified entry kept.
            if pinAborted { aborted = true; outcomes.append(.skipped("verification aborted")); continue }
            outcomes.append(outcome)
            let key = current ?? "missing"
            switch outcome {
            case .verified:
                state.verified[pin.path] = Verified(stamp: key, sha256: pin.sha256, version: pin.version)
                state.failed[pin.path] = nil
            case .failed(let reason):
                // G3: only this pin's own failure; another pin keeps its entry.
                let failures = (state.failed[pin.path].map { $0.stamp == key ? $0.failures : 0 } ?? 0) + 1
                state.failed[pin.path] = Failure(stamp: key, failures: failures,
                    retryAt: now.addingTimeInterval(retryDelay(failures: failures)), reason: reason)
                state.verified[pin.path] = nil
            case .skipped: break
            }
        }
        for path in Set(state.verified.keys).union(state.failed.keys) where !pins.contains(where: { $0.path == path }) {
            state.verified[path] = nil; state.failed[path] = nil
        }
        // S6-L23: an aborted measurement is not a verification result: its caller gets "verification in
        // progress" and nothing publishes it; the other pins' own results (verified or failed) are kept.
        if aborted { return Measurement(resolution: inProgress, state: state, validUntil: nil) }
        let waiting = zip(pins, outcomes).compactMap { pin, outcome -> Date? in
            if case .verified = outcome { return nil }
            return state.failed[pin.path]?.retryAt
        }
        return Measurement(resolution: ClaudeCLI.assemble(pins: pins, outcomes: outcomes), state: state, validUntil: waiting.min())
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
    static func pinsHoldText(_ error: String?) -> String? {
        guard let error, error.hasPrefix("no_routable_candidate:") else { return nil }
        let reasons = error.dropFirst("no_routable_candidate:".count).split(separator: ",").map(String.init)
        guard reasons.contains("claude_pins_unverified") else { return nil }
        let others = reasons.filter { $0 != "claude_pins_unverified" }
        return os1Tr("지금 보낼 수 있는 모델이 없어요 · Claude CLI 고정본(pin)이 검증될 때까지 Claude를 실행하지 않음 · 복구: " +
                        pinRepairShortKorean + (others.isEmpty ? "" : " · 다른 제외 사유: " + others.joined(separator: ", ")),
                     "No model can take this now · Claude is not run until its pinned CLI verifies · repair: " +
                        pinRepairShort + (others.isEmpty ? "" : " · other exclusions: " + others.joined(separator: ", ")))
    }
}
