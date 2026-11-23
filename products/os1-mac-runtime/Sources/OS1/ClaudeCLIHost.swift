import Foundation
import OS1Context

/// Release 3c (IMPLEMENT-BRIEF-3C B2/B4/B8, FIX-BRIEF-3C-1 F3-F7, FIX-BRIEF-3C-2
/// G2-G4, G9, G11): the host wiring of the pinned Claude CLI copies. Every rule
/// is `ClaudePinVerifier`'s (OS1Context, fixture-tested): when a measurement is
/// reused, measured again or waited for, how each pin is verified (resolved
/// path inside OS-1's `cli/claude` folder, sha256, anchored signature, and
/// only then `--version`, with the auto-updater off and OS-1's own empty
/// config directory), and the per-pin bookkeeping and backoff. This file only
/// reads and writes that folder, runs `codesign` and `--version`, and holds
/// the process's published measurement (`ClaudePinVerifier.Gate`). No dialog,
/// keychain or network. No pins file: the base build's lookup of `claude`
/// (B8). Lead decision S6-L14 (release 6b): while a pins file exists
/// the base lookup is never run; a primary that fails verification means
/// Claude is not run at all, with the reason on stderr and in
/// `cli/claude/status.json`, which `os1 doctor` prints.
enum ClaudeCLIHost {
    private static let lock = NSLock()
    /// S6-L14: the process's published measurement; a caller with no
    /// measurement of the current files waits for one, never the base lookup.
    private static let gate = ClaudePinVerifier.Gate()

    static func resolution(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Resolution {
        let directory = ClaudeCLI.pinsDirectory(home: home).path
        // S6-L14: a pins file that exists is configured, readable or not;
        // only without one does the base lookup run (B8, narrowed).
        guard ClaudeCLI.pinsConfigured(home: home) else {
            return ClaudeCLI.resolve(pinsData: nil, pinsDirectory: directory, measure: ClaudePinVerifier.refusing)
        }
        // Lead decision S6-L23: every decision (also after a wait) uses the
        // current time, and a measurement uses the time at which it starts.
        return gate.resolution(read: { pinsRead(home: home) }, clock: { Date() },
                               measure: { data, start in measure(data, directory: directory, home: home, now: start) })
    }
    /// The pins file and each pinned file's stamp, read at every decision.
    private static func pinsRead(home: URL) -> (stamp: String, context: Data?) {
        let directory = ClaudeCLI.pinsDirectory(home: home).path
        let url = ClaudeCLI.pinsURL(home: home)
        // Re-read and re-stat at every call (every inventory refresh) and
        // after a wait: a pinned file that was replaced or touched has a
        // new stamp and is verified again.
        guard let data = boundedRead(url, limit: 16_384) else {
            return ("unreadable|" + (ClaudePinVerifier.fileStamp(url.path) ?? "missing"), nil)
        }
        return (ClaudePinVerifier.stamp(pinsData: data, pinsDirectory: directory, fileStamp: ClaudePinVerifier.fileStamp), data)
    }
    /// Lead decision S6-L29: the resolution of the current files as this
    /// process last published it, never waiting in the gate and never
    /// measuring. No pins file: the base lookup's resolution (B8). Nil while
    /// pins are configured and nothing of the current files is published or
    /// a measurement is in progress: the caller (the Fleet heartbeat, the
    /// usage probe) skips that round, and never the base lookup.
    static func publishedResolution(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Resolution? {
        guard ClaudeCLI.pinsConfigured(home: home) else {
            return ClaudeCLI.resolve(pinsData: nil, pinsDirectory: ClaudeCLI.pinsDirectory(home: home).path, measure: ClaudePinVerifier.refusing)
        }
        return gate.published(read: { pinsRead(home: home) }, now: Date())
    }
    /// S6-L29: `primaryExecutable` from the published resolution only:
    /// `.skip` when there is none to read (see `publishedResolution`).
    enum PublishedExecutable: Equatable { case executable(String), none, skip }
    static func publishedExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> PublishedExecutable {
        guard let resolution = publishedResolution(home: home) else { return .skip }
        return executable(for: resolution, home: home).map { .executable($0) } ?? .none
    }
    /// One measurement (run by the gate for one caller, outside its lock).
    private static func measure(_ data: Data?, directory: String, home: URL, now: Date) -> ClaudePinVerifier.Gate.Measured {
        guard let data else {
            // S6-L24: an lstat error other than "no such file" is named.
            let unreadable = ClaudeCLI.unreadablePins(problem: ClaudeCLI.pinsCheckProblem(home: home))
            recordStatus(unreadable, home: home)
            return (unreadable, nil)
        }
        let previous = (boundedRead(stateURL(home: home), limit: 262_144)
            .flatMap { try? JSONDecoder().decode(ClaudePinVerifier.State.self, from: $0) }) ?? ClaudePinVerifier.State()
        // G11: a measurement that really hashes, checks or runs a pin is visible in status.json while it runs.
        if !ClaudePinVerifier.pending(pinsData: data, pinsDirectory: directory, state: previous, now: now,
                                      stamp: ClaudePinVerifier.fileStamp).isEmpty {
            recordStatus(ClaudePinVerifier.inProgress, home: home)
        }
        let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: directory, state: previous, now: now, io: io(directory: directory))
        writePrivate(try? JSONEncoder().encode(result.state), to: stateURL(home: home), home: home)
        recordStatus(result.resolution, home: home)
        return (result.resolution, result.validUntil)
    }

    /// Lead decision S6-L14: the base lookup of `claude` (the owner's own
    /// `~/.local/bin/claude`), only while no pins file exists
    /// (B8, narrowed); with one it throws, and nothing looks the CLI up. The
    /// one place OS-1 looks it up.
    static func baseLookupExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String {
        guard !ClaudeCLI.pinsConfigured(home: home) else {
            throw OS1Error.message("Claude CLI pins are configured; the base lookup is never run (os1 doctor)")
        }
        return try findExecutable("claude")
    }
    /// The binary usage, login and existence probes run (B4, F5;
    /// `ClaudeCLI.probeExecutable`): the verified primary; the base lookup
    /// only without a pins file; nil while pins are configured and the
    /// primary is not verified (S6-L14: Claude is then not run).
    static func primaryExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        executable(for: resolution(home: home), home: home)
    }
    /// `primaryExecutable` for a resolution the caller already holds: doctor
    /// reports on the one resolution it read (S6-L21), the usage probes on the
    /// published one (S6-L29). The one place the base lookup is offered.
    static func executable(for resolution: ClaudeCLI.Resolution,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        ClaudeCLI.probeExecutable(resolution, baseLookup: { try? baseLookupExecutable(home: home) })
    }
    /// `primaryExecutable`, or why there is none: the pins' own reason
    /// (S6-L14), else the base build's "missing" error.
    static func requiredExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String {
        let resolution = resolution(home: home)
        if let primary = resolution.primary { return primary.path }
        guard !resolution.pinsConfigured else { throw OS1Error.message(unavailableReason(resolution)) }
        return try baseLookupExecutable(home: home)
    }
    /// Why Claude is not run: pins configured and not verified (S6-L14), or
    /// their verification still running (S6-L23, `ClaudeCLI.unavailableReason`),
    /// else no Claude CLI at all (the base build's words).
    static func unavailableReason(_ resolution: ClaudeCLI.Resolution? = nil) -> String {
        let resolution = resolution ?? self.resolution()
        guard resolution.pinsConfigured else { return "claude executable missing" }
        return ClaudeCLI.unavailableReason(resolution)
    }
    /// Lead decision S6-L22: the pin failure and its repair while a pins file
    /// exists and the primary does not verify (`ClaudeCLI.unavailableDetail`);
    /// nil when Claude may run or no pins file exists. Health, the accounts
    /// panel and the legacy route reason show it; the pins are global, so no
    /// account runs Claude then.
    static func pinsProblem(_ resolution: ClaudeCLI.Resolution? = nil,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard ClaudeCLI.pinsConfigured(home: home) else { return nil }
        return ClaudeCLI.unavailableDetail(resolution ?? self.resolution(home: home))
    }

    /// F6: a pinned copy never updates itself (`ClaudePinVerifier.launchEnvironment`).
    static func isPinnedPath(_ executable: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        ClaudeCLI.pinPathInside(executable, directory: ClaudeCLI.pinsDirectory(home: home).path)
    }
    static func launchEnvironment(_ executable: String, _ base: [String: String] = [:],
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String: String] {
        ClaudePinVerifier.launchEnvironment(executable: executable, base: base, pinsDirectory: ClaudeCLI.pinsDirectory(home: home).path)
    }

    // MARK: measurement wiring

    private static func stateURL(home: URL) -> URL { ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("verify-state.json") }
    static func statusURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("status.json")
    }
    private static func io(directory: String) -> ClaudePinVerifier.IO {
        ClaudePinVerifier.IO(stamp: ClaudePinVerifier.fileStamp,
                             pathAllowed: { ClaudePinVerifier.pathInside($0, directory: directory) },
                             sha256: ClaudePinVerifier.hashFile,
                             signature: signatureCheck,
                             versionReport: { versionCheck($0, pinsDirectory: directory) },
                             pathProblem: { ClaudePinVerifier.pathProblem($0, directory: directory) })
    }
    /// F4/H1: runs `codesign` with `ClaudePinVerifier.signatureArguments` (the
    /// anchored requirement). Reads the signature only; never executes the file.
    /// Lead decision S6-L23: a check stopped by its timeout or a cancel, or
    /// killed by a signal, is `.aborted` (not a verification result).
    private static func signatureCheck(_ path: String) -> ClaudePinVerifier.Run<Bool> {
        var aborted = false
        let output = try? commandOutput("/usr/bin/codesign", ClaudePinVerifier.signatureArguments(path: path), timeout: 60,
                                        aborted: { aborted = $0 })
        return aborted ? .aborted : .done(output?.0 == 0)
    }
    /// G9: every `--version` run (a pin, the base lookup) uses OS-1's own empty
    /// config directory and the auto-updater off (`ClaudePinVerifier.versionEnvironment`).
    private static func versionRun(_ path: String, pinsDirectory: String) -> String? {
        guard case .done(let version) = versionCheck(path, pinsDirectory: pinsDirectory) else { return nil }
        return version
    }
    /// S6-L23: the `--version` run, `.aborted` when stopped by its timeout or
    /// a cancel, or killed by a signal.
    private static func versionCheck(_ path: String, pinsDirectory: String) -> ClaudePinVerifier.Run<String?> {
        var aborted = false
        let version = ClaudePinVerifier.reportedVersion(path, versionHome: ClaudePinVerifier.versionHome(pinsDirectory: pinsDirectory)) {
            executable, arguments, environment in
            (try? commandOutput(executable, arguments, timeout: 20, environmentOverrides: environment,
                                aborted: { aborted = $0 })).map { ($0.0, $0.1) }
        }
        return aborted ? .aborted : .done(version)
    }

    // MARK: F3 diagnostics the owner can see

    /// `cli/claude/status.json`, written at every (re)verification: which
    /// binaries OS-1 runs (`mode`: pinned, or unavailable while the pins do not
    /// verify) and why a pin is not used (`ClaudeCLI.measuredStatus`). `os1
    /// doctor` prints it. No path is secret; nothing else is recorded.
    /// Lead decision S6-L25: every read-modify-write of the file is
    /// serialized (`ClaudeStatusFile`: the process lock plus flock).
    static func recordStatus(_ resolution: ClaudeCLI.Resolution, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let pinned = ClaudeCLI.pinsConfigured(home: home)
        for line in pinned ? resolution.diagnostics.map({ "claude-cli: " + $0 }) : [] {
            FileHandle.standardError.write(Data(("os1 " + line + "\n").utf8))
        }
        // The status file exists only with a pins file (no pins: the base build).
        guard pinned else { return }
        let at = ISO8601DateFormatter().string(from: Date())
        ClaudeStatusFile.shared.update(statusURL(home: home)) { ClaudeCLI.measuredStatus(resolution, stored: $0, at: at) }
    }
    /// Lead decision S6-L14: what one inventory actually ran (`ClaudeCLI.inventoryRan`)
    /// and its diagnostics, beside the measured pins. Lead decision S6-L25:
    /// under the dispatch account's own id (the active account's id
    /// resolved by the caller, never "active"), with its own check time
    /// (`ClaudeCLI.inventoryStatus`). Every diagnostic and, with a pins
    /// file, one line naming the binaries go to stderr (the catalog's
    /// stderr receipt).
    static func recordInventory(ran: [String], diagnostics: [String], account: String,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        for line in diagnostics { FileHandle.standardError.write(Data(("os1 " + line + "\n").utf8)) }
        guard ClaudeCLI.pinsConfigured(home: home) else { return }
        let what: String = ran.isEmpty ? "nothing (pins not verified; never the base lookup)" : ran.joined(separator: " + ")
        FileHandle.standardError.write(Data("os1 claude-cli: inventory \(account.prefix(8)) ran \(what)\n".utf8))
        let at = ISO8601DateFormatter().string(from: Date())
        ClaudeStatusFile.shared.update(statusURL(home: home)) {
            ClaudeCLI.inventoryStatus(stored: $0, account: account, ran: ran, diagnostics: diagnostics, at: at)
        }
    }
    /// Lead decision S6-L23: an inventory whose pin verification has no
    /// result yet (aborted, or still running past the gate's wait) ran
    /// nothing and failed nothing: its reason goes to stderr, and status.json
    /// keeps that account's previous record (no "ran nothing" entry).
    static func noteInventoryPending(_ reasons: [String], account: String) {
        for line in reasons {
            FileHandle.standardError.write(Data("os1 claude-cli: inventory \(account.prefix(8)) waited: \(line)\n".utf8))
        }
    }
    /// Stage 6b (STAGE6-PLAN S6-5): each binary's lineup report, keyed by the
    /// binary version: the lineup ids listed (as lineup rows, or covered by a
    /// built-in row), those missing, and any `disabled` or `unavailable` key
    /// verbatim (`ClaudeCLI.LineupReport`). Lead decision S6-L25: under the
    /// dispatch account's own id, with its own check time
    /// (`ClaudeCLI.lineupStatus`). Never written without a pins file.
    static func recordLineup(_ reports: [(String, ClaudeCLI.LineupReport)], account: String,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard ClaudeCLI.pinsConfigured(home: home), !reports.isEmpty else { return }
        let at = ISO8601DateFormatter().string(from: Date())
        ClaudeStatusFile.shared.update(statusURL(home: home)) {
            ClaudeCLI.lineupStatus(stored: $0, account: account, reports: reports, at: at)
        }
    }
    /// The owner-facing report for `os1 doctor` (`ClaudeCLI.doctorLine`):
    /// the measured pins, the repair while Claude is not run (S6-L17), and
    /// (S6-L25) every account's last inventory with its label.
    static func doctorLine(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           labels: [String: String] = [:]) -> String {
        ClaudeCLI.doctorLine(resolution(home: home),
                             status: ClaudeCLI.pinsConfigured(home: home) ? ClaudeStatusFile.shared.read(statusURL(home: home)) : nil,
                             labels: labels)
    }

    // MARK: F7/F11 the base lookup's version (no pins)

    /// The base lookup's binary: its resolved path and CLI version, cached by
    /// path, size and mtime (`cli/claude/lookup-version.json`;
    /// `ClaudePinVerifier.lookupVersion` decides). nil when there is no lookup
    /// binary or its version cannot be read.
    static func lookupBinary(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Binary? {
        guard let found = try? baseLookupExecutable(home: home), let real = ClaudePinVerifier.realPath(found),
              let attributes = try? FileManager.default.attributesOfItem(atPath: real),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        let directory = ClaudeCLI.pinsDirectory(home: home)
        let url = directory.appendingPathComponent("lookup-version.json")
        let cached = boundedRead(url, limit: 4_096).flatMap { try? JSONDecoder().decode(ClaudePinVerifier.LookupVersion.self, from: $0) }
        guard let version = ClaudePinVerifier.lookupVersion(path: real, size: size, mtime: mtime, cached: cached,
                                                             run: { versionRun(real, pinsDirectory: directory.path) }) else { return nil }
        if let store = version.store { writePrivate(try? JSONEncoder().encode(store), to: url, home: home) }
        return ClaudeCLI.Binary(path: real, version: version.version, sha256: "", primary: false, lookup: true)
    }

    // MARK: B4 session ↔ binary record

    private static func sessionURL(_ sessionID: String, home: URL) -> URL? {
        guard UUID(uuidString: sessionID) != nil else { return nil }
        return ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(sessionID.lowercased() + ".json")
    }
    /// The binary that created a native session, or nil (no record: a session
    /// from before release 3c). Since fix F7 a base-lookup session records
    /// the lookup's version (`lookup` true).
    static func sessionBinary(_ sessionID: String?, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Binary? {
        guard let sessionID, let url = sessionURL(sessionID, home: home), let data = boundedRead(url, limit: 4_096) else { return nil }
        return try? JSONDecoder().decode(ClaudeCLI.Binary.self, from: data)
    }
    static func recordSession(_ sessionID: String, binary: ClaudeCLI.Binary?, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard let binary, let url = sessionURL(sessionID, home: home), let data = try? JSONEncoder().encode(binary) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
    }

    // MARK: B5 the last Claude attempt's identity in this process (one rcc-adapter process runs one attempt)

    nonisolated(unsafe) private static var attemptIdentity: RCCRuntimeContract.CLIIdentity? // guarded by lock
    static func noteAttempt(binary: ClaudeCLI.Binary?, requested: String, result: [String: Any]?) {
        // Fix F1: an identity Core could not record is not written at all.
        let identity = RCCRuntimeContract.CLIIdentity(cliVersion: binary?.version ?? "unpinned", cliSHA256: binary?.sha256,
            requestedModel: requested, reportedModels: result.flatMap(ClaudeCLI.reportedModels))
        lock.lock(); attemptIdentity = identity; lock.unlock()
    }
    static func takeAttemptIdentity() -> RCCRuntimeContract.CLIIdentity? {
        lock.lock(); defer { attemptIdentity = nil; lock.unlock() }
        return attemptIdentity
    }

    // MARK: files

    private static func boundedRead(_ url: URL, limit: Int) -> Data? {
        guard let data = try? Data(contentsOf: url), data.count <= limit else { return nil }
        return data
    }
    private static func writePrivate(_ data: Data?, to url: URL, home: URL) {
        guard let data else { return }
        try? FileManager.default.createDirectory(at: ClaudeCLI.pinsDirectory(home: home), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
