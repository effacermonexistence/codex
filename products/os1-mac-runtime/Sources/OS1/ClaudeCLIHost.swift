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

    static func resolution(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) -> ClaudeCLI.Resolution {
        let directory = ClaudeCLI.pinsDirectory(home: home).path
        // S6-L14: a pins file that exists is configured, readable or not;
        // only without one does the base lookup run (B8, narrowed).
        guard ClaudeCLI.pinsConfigured(home: home) else {
            return ClaudeCLI.resolve(pinsData: nil, pinsDirectory: directory, measure: ClaudePinVerifier.refusing)
        }
        let url = ClaudeCLI.pinsURL(home: home)
        return gate.resolution(read: { () -> (stamp: String, context: Data?) in
            // Re-read and re-stat at every call (every inventory refresh) and
            // after a wait: a pinned file that was replaced or touched has a
            // new stamp and is verified again.
            guard let data = boundedRead(url, limit: 16_384) else {
                return ("unreadable|" + (ClaudePinVerifier.fileStamp(url.path) ?? "missing"), nil)
            }
            return (ClaudePinVerifier.stamp(pinsData: data, pinsDirectory: directory, fileStamp: ClaudePinVerifier.fileStamp), data)
        }, now: { now }, measure: { data in measure(data, directory: directory, home: home, now: now) })
    }
    /// One measurement (run by the gate for one caller, outside its lock).
    private static func measure(_ data: Data?, directory: String, home: URL, now: Date) -> ClaudePinVerifier.Gate.Measured {
        guard let data else {
            recordStatus(ClaudeCLI.unreadablePins, home: home)
            return (ClaudeCLI.unreadablePins, nil)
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
        ClaudeCLI.probeExecutable(resolution(home: home), baseLookup: { try? baseLookupExecutable(home: home) })
    }
    /// `primaryExecutable`, or why there is none: the pins' own reason
    /// (S6-L14), else the base build's "missing" error.
    static func requiredExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String {
        let resolution = resolution(home: home)
        if let primary = resolution.primary { return primary.path }
        guard !resolution.pinsConfigured else { throw OS1Error.message(unavailableReason(resolution)) }
        return try baseLookupExecutable(home: home)
    }
    /// Why Claude is not run: pins configured and not verified (S6-L14),
    /// else no Claude CLI at all (the base build's words).
    static func unavailableReason(_ resolution: ClaudeCLI.Resolution? = nil) -> String {
        let resolution = resolution ?? self.resolution()
        guard resolution.pinsConfigured else { return "claude executable missing" }
        return "Claude CLI pins not verified; Claude is not run (" + resolution.diagnostics.prefix(4).joined(separator: "; ") + ")"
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
                             signatureVerified: signatureSatisfiesRequirement,
                             version: { versionRun($0, pinsDirectory: directory) },
                             pathProblem: { ClaudePinVerifier.pathProblem($0, directory: directory) })
    }
    /// F4/H1: runs `codesign` with `ClaudePinVerifier.signatureArguments` (the
    /// anchored requirement). Reads the signature only; never executes the file.
    private static func signatureSatisfiesRequirement(_ path: String) -> Bool {
        (try? commandOutput("/usr/bin/codesign", ClaudePinVerifier.signatureArguments(path: path), timeout: 60))?.0 == 0
    }
    /// G9: every `--version` run (a pin, the base lookup) uses OS-1's own empty
    /// config directory and the auto-updater off (`ClaudePinVerifier.versionEnvironment`).
    private static func versionRun(_ path: String, pinsDirectory: String) -> String? {
        ClaudePinVerifier.reportedVersion(path, versionHome: ClaudePinVerifier.versionHome(pinsDirectory: pinsDirectory)) {
            executable, arguments, environment in
            (try? commandOutput(executable, arguments, timeout: 20, environmentOverrides: environment)).map { ($0.0, $0.1) }
        }
    }

    // MARK: F3 diagnostics the owner can see

    /// `cli/claude/status.json`, written at every (re)verification: which
    /// binaries OS-1 runs (`mode`: pinned, or unavailable while the pins do not
    /// verify) and why a pin is not used (`ClaudeCLI.measuredStatus`). `os1
    /// doctor` prints it. No path is secret; nothing else is recorded.
    static func recordStatus(_ resolution: ClaudeCLI.Resolution, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let pinned = ClaudeCLI.pinsConfigured(home: home)
        for line in pinned ? resolution.diagnostics.map({ "claude-cli: " + $0 }) : [] {
            FileHandle.standardError.write(Data(("os1 " + line + "\n").utf8))
        }
        // The status file exists only with a pins file (no pins: the base build).
        guard pinned else { return }
        let status = ClaudeCLI.measuredStatus(resolution, stored: storedStatus(home: home), at: ISO8601DateFormatter().string(from: Date()))
        writePrivate(try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), to: statusURL(home: home), home: home)
    }
    /// Lead decision S6-L14: what one inventory actually ran (`ClaudeCLI.inventoryRan`),
    /// beside the measured pins, keyed by dispatch account (`active` for the
    /// active account's probe), and its diagnostics. Every diagnostic and,
    /// with a pins file, one line naming the binaries go to stderr (the
    /// catalog's stderr receipt); the file is rewritten only when the entry
    /// or the diagnostics changed (`ClaudeCLI.inventoryStatus`).
    static func recordInventory(ran: [String], diagnostics: [String], account: String?,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        for line in diagnostics { FileHandle.standardError.write(Data(("os1 " + line + "\n").utf8)) }
        guard ClaudeCLI.pinsConfigured(home: home) else { return }
        let who: String = account.map { String($0.prefix(8)) } ?? "active"
        let what: String = ran.isEmpty ? "nothing (pins not verified; never the base lookup)" : ran.joined(separator: " + ")
        FileHandle.standardError.write(Data("os1 claude-cli: inventory \(who) ran \(what)\n".utf8))
        guard let status = ClaudeCLI.inventoryStatus(stored: storedStatus(home: home), account: account, ran: ran,
                                                     diagnostics: diagnostics, at: ISO8601DateFormatter().string(from: Date())) else { return }
        writePrivate(try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), to: statusURL(home: home), home: home)
    }
    private static func storedStatus(home: URL) -> [String: Any] {
        (boundedRead(statusURL(home: home), limit: 65_536).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
    }
    /// Stage 6b (STAGE6-PLAN S6-5): each binary's lineup report under
    /// `lineup` in cli/claude/status.json, keyed by the dispatch account
    /// (`active` for the active account's probe) and the binary version:
    /// the lineup ids listed (as lineup rows, or covered by a built-in row),
    /// those missing, and any `disabled` or `unavailable` key verbatim
    /// (`ClaudeCLI.LineupReport`). Rewritten only when an entry changed; at
    /// most 8 accounts are kept. Never written without a pins file.
    static func recordLineup(_ reports: [(String, ClaudeCLI.LineupReport)], account: String?,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard ClaudeCLI.pinsConfigured(home: home), !reports.isEmpty else { return }
        var status = storedStatus(home: home)
        var lineup = status["lineup"] as? [String: Any] ?? [:]
        let key = account ?? "active"
        var entry: [String: Any] = [:]
        for (version, report) in reports { entry[version] = report.json }
        guard let old = lineup[key], let a = try? JSONSerialization.data(withJSONObject: old, options: [.sortedKeys]),
              let b = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]), a == b else {
            lineup[key] = entry
            if lineup.count > 8 { for extra in lineup.keys.sorted().filter({ $0 != key }).prefix(lineup.count - 8) { lineup[extra] = nil } }
            status["lineup"] = lineup
            status["lineup_checked_at"] = ISO8601DateFormatter().string(from: Date())
            writePrivate(try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), to: statusURL(home: home), home: home)
            return
        }
    }
    /// The owner-facing summary line for `os1 doctor` (`ClaudeCLI.doctorLine`):
    /// the measured pins, what the last inventories actually ran (S6-L14),
    /// every note, and the repair while Claude is not run (S6-L17).
    static func doctorLine(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        ClaudeCLI.doctorLine(resolution(home: home), status: ClaudeCLI.pinsConfigured(home: home) ? storedStatus(home: home) : nil)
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
