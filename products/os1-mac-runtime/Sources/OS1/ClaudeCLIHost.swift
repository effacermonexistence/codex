import Foundation
import OS1Context

/// Release 3c (IMPLEMENT-BRIEF-3C B2/B4/B8, FIX-BRIEF-3C-1 F3-F7, FIX-BRIEF-3C-2
/// G2-G4, G9, G11): the host wiring of the pinned Claude CLI copies. Every rule
/// is `ClaudePinVerifier`'s (OS1Context, fixture-tested): when a measurement is
/// reused, measured again or replaced by the base lookup, how each pin is
/// verified (resolved path inside OS-1's `cli/claude` folder, sha256, anchored
/// signature, and only then `--version`, with the auto-updater off and OS-1's
/// own empty config directory), and the per-pin bookkeeping and backoff. This
/// file only reads and writes that folder, runs `codesign` and `--version`, and
/// holds the process's published measurement. No dialog, keychain or network.
/// No pins file, or a primary that fails verification: the base build's
/// `findExecutable("claude")` lookup (B8), with the reason on stderr and in
/// `cli/claude/status.json`, which `os1 doctor` prints.
enum ClaudeCLIHost {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var published: (stamp: String, resolution: ClaudeCLI.Resolution, validUntil: Date?)? // guarded by lock
    nonisolated(unsafe) private static var measuring = false // guarded by lock

    static func resolution(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) -> ClaudeCLI.Resolution {
        let directory = ClaudeCLI.pinsDirectory(home: home).path
        guard let data = boundedRead(ClaudeCLI.pinsURL(home: home), limit: 16_384) else {
            return ClaudeCLI.resolve(pinsData: nil, pinsDirectory: directory, measure: ClaudePinVerifier.refusing)
        }
        // Re-stat at every call (every inventory refresh): a pinned file that
        // was replaced or touched has a new stamp and is verified again.
        let stamp = ClaudePinVerifier.stamp(pinsData: data, pinsDirectory: directory, fileStamp: ClaudePinVerifier.fileStamp)
        lock.lock()
        switch ClaudePinVerifier.step(publishedStamp: published?.stamp, validUntil: published?.validUntil, stamp: stamp,
                                      measuring: measuring, now: now) {
        case .reuse:
            let value = published?.resolution ?? ClaudePinVerifier.inProgress
            lock.unlock(); return value
        case .baseLookup:
            lock.unlock(); return ClaudePinVerifier.inProgress
        case .measure:
            measuring = true; lock.unlock()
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
        lock.lock(); published = (stamp, result.resolution, result.validUntil); measuring = false; lock.unlock()
        recordStatus(result.resolution, home: home)
        return result.resolution
    }

    /// The binary usage and login probes run: the verified primary, else the base lookup.
    static func primaryExecutable() -> String? {
        resolution().primary?.path ?? (try? findExecutable("claude"))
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
                             version: { versionRun($0, pinsDirectory: directory) })
    }
    /// F4: `codesign --verify --strict` (bundles `--deep`) against the anchored
    /// requirement: an Apple-anchored chain with leaf OU = Team ID Q6L2SF6YDW.
    /// Reads the signature only; never executes the file.
    private static func signatureSatisfiesRequirement(_ path: String) -> Bool {
        let bundle = path.range(of: ".app/Contents/MacOS/").map { String(path[..<$0.lowerBound]) + ".app" }
        let arguments = ["--verify", "--strict"] + (bundle == nil ? [] : ["--deep"]) +
            ["-R=" + ClaudeCLI.signingRequirement, bundle ?? path]
        return (try? commandOutput("/usr/bin/codesign", arguments, timeout: 60))?.0 == 0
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

    /// `cli/claude/status.json`, written at every (re)verification and every
    /// inventory diagnostic: which binaries OS-1 runs and why a pin is not used.
    /// `os1 doctor` prints it. No path is secret; nothing else is recorded.
    static func recordStatus(_ resolution: ClaudeCLI.Resolution, inventory: [String]? = nil,
                             home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let pinned = FileManager.default.fileExists(atPath: ClaudeCLI.pinsURL(home: home).path)
        for line in inventory ?? (pinned ? resolution.diagnostics.map { "claude-cli: " + $0 } : []) {
            FileHandle.standardError.write(Data(("os1 " + line + "\n").utf8))
        }
        // The status file exists only with a pins file (no pins: the base build).
        guard pinned else { return }
        let stored: [String: Any] = (boundedRead(statusURL(home: home), limit: 65_536)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        var status = stored
        if let inventory {
            // An inventory only rewrites the file when its diagnostics changed.
            guard (stored["inventory_diagnostics"] as? [String]) != Array(inventory.prefix(16)) else { return }
            status["inventory_checked_at"] = ISO8601DateFormatter().string(from: Date())
            status["inventory_diagnostics"] = Array(inventory.prefix(16))
        } else {
            status = ["schema": 1, "checked_at": ISO8601DateFormatter().string(from: Date()),
                      "mode": resolution.fallback ? "base_lookup" : "pinned",
                      "primary": resolution.primary?.version ?? NSNull(),
                      "secondaries": resolution.secondaries.map(\.version),
                      "diagnostics": Array(resolution.diagnostics.prefix(16))]
            if let kept = stored["inventory_diagnostics"] { status["inventory_diagnostics"] = kept }
        }
        writePrivate(try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), to: statusURL(home: home), home: home)
    }
    /// The owner-facing summary line for `os1 doctor`.
    static func doctorLine(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let resolution = resolution(home: home)
        guard FileManager.default.fileExists(atPath: ClaudeCLI.pinsURL(home: home).path) else {
            return "Claude CLI: base lookup (no pins file)"
        }
        let inventory = (boundedRead(statusURL(home: home), limit: 65_536)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["inventory_diagnostics"] as? [String] ?? []
        let notes = (resolution.diagnostics + inventory).joined(separator: "; ")
        guard let primary = resolution.primary else { return "Claude CLI: base lookup — pins NOT verified: \(notes)" }
        return "Claude CLI: pinned \(primary.version) (primary)" +
            resolution.secondaries.map { " + \($0.version)" }.joined() + (notes.isEmpty ? "" : " — \(notes)")
    }

    // MARK: F7/F11 the base lookup's version (no pins)

    /// The base lookup's binary: its resolved path and CLI version, cached by
    /// path, size and mtime (`cli/claude/lookup-version.json`;
    /// `ClaudePinVerifier.lookupVersion` decides). nil when there is no lookup
    /// binary or its version cannot be read.
    static func lookupBinary(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Binary? {
        guard let found = try? findExecutable("claude"), let real = ClaudePinVerifier.realPath(found),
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
