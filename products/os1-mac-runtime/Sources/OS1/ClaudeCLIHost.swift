import Foundation
import CryptoKit
import Darwin
import OS1Context

/// Release 3c (IMPLEMENT-BRIEF-3C B2/B4/B8, FIX-BRIEF-3C-1 F3-F7): the host
/// side of the pinned Claude CLI copies. Reads the operator-written pins file
/// (`ClaudeCLI.pinsURL`, no secrets) and verifies each pin against the file on
/// disk in the order `ClaudeCLI.resolve` asks: the resolved path lies inside
/// OS-1's `cli/claude` folder, the sha256 equals the pin, the signature
/// satisfies the anchored requirement (`codesign --verify -R`), and only then
/// `--version` runs the file, with the auto-updater off. No dialog, keychain or
/// network. Only a fully verified measurement is remembered (by device, inode,
/// size, mtime and ctime); a failure is retried at a later load after a
/// backoff (60 s doubling to 1 h), never reused as a result. Measuring runs
/// outside the lock: a probe that arrives meanwhile gets the last verified
/// resolution, or the base lookup, and never waits. No pins file, or a primary
/// that fails verification: the base build's `findExecutable("claude")`
/// lookup (B8), with the reason on stderr and in `cli/claude/status.json`,
/// which `os1 doctor` prints.
enum ClaudeCLIHost {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var published: (stamp: String, resolution: ClaudeCLI.Resolution)? // guarded by lock
    nonisolated(unsafe) private static var measuring = false // guarded by lock

    static func resolution(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Resolution {
        let directory = ClaudeCLI.pinsDirectory(home: home)
        guard let data = boundedRead(ClaudeCLI.pinsURL(home: home), limit: 16_384) else {
            return ClaudeCLI.resolve(pinsData: nil, pinsDirectory: directory.path, measure: refusing)
        }
        // Re-stat at every call (every inventory refresh): a pinned file that
        // was replaced or touched has a new stamp and is verified again.
        let pins = (try? ClaudeCLI.parsePins(data, pinsDirectory: directory.path)) ?? []
        let stamp = sha256Hex(data) + "|" + pins.map { fileStamp($0.path) ?? "missing" }.joined(separator: "|")
        lock.lock()
        if let published, published.stamp == stamp { lock.unlock(); return published.resolution }
        if measuring {
            // F3: another probe is measuring; this one never waits behind it.
            let current = published?.resolution ?? ClaudeCLI.Resolution(primary: nil, secondaries: [],
                diagnostics: ["claude pins: verification in progress (base lookup)"])
            lock.unlock()
            return current
        }
        measuring = true
        lock.unlock()
        let resolution = measure(data, home: home)
        lock.lock(); published = (stamp, resolution); measuring = false; lock.unlock()
        recordStatus(resolution, home: home)
        return resolution
    }

    /// The binary usage and login probes run: the verified primary, else the base lookup.
    static func primaryExecutable() -> String? {
        resolution().primary?.path ?? (try? findExecutable("claude"))
    }

    /// F6: a pinned copy never updates itself. Every launch of a binary inside
    /// OS-1's `cli/claude` folder carries `DISABLE_AUTOUPDATER=1`; the owner's
    /// own lookup is launched exactly as the base build launched it.
    static func isPinnedPath(_ executable: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        ClaudeCLI.pinPathInside(executable, directory: ClaudeCLI.pinsDirectory(home: home).path)
    }
    static func launchEnvironment(_ executable: String, _ base: [String: String] = [:]) -> [String: String] {
        isPinnedPath(executable) ? base.merging(["DISABLE_AUTOUPDATER": "1"]) { _, pinned in pinned } : base
    }

    // MARK: measurement

    private struct Verified: Codable { let stamp: String; let sha256: String; let version: String }
    private struct Failure: Codable { let stamp: String; let failures: Int; let retryAt: Date; let reason: String }
    private struct State: Codable { var schema = 1; var verified: [String: Verified] = [:]; var failed: [String: Failure] = [:] }
    private static func stateURL(home: URL) -> URL { ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("verify-state.json") }
    static func statusURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("status.json")
    }
    /// Retry backoff after the n-th consecutive failure of the same file: 60 s doubling, at most 1 h.
    static func retryDelay(failures: Int) -> TimeInterval { min(3_600, 60 * pow(2, Double(max(0, min(failures, 16) - 1)))) }
    private static var refusing: ClaudeCLI.Measurer {
        ClaudeCLI.Measurer(pathAllowed: { _ in false }, sha256: { _ in nil }, signatureVerified: { _ in false }, version: { _ in nil })
    }

    private static func measure(_ data: Data, home: URL, now: Date = Date()) -> ClaudeCLI.Resolution {
        let directory = ClaudeCLI.pinsDirectory(home: home)
        var state = (boundedRead(stateURL(home: home), limit: 262_144).flatMap { try? JSONDecoder().decode(State.self, from: $0) }) ?? State()
        var hashes: [String: String] = [:], signatures: [String: Bool] = [:], versions: [String: String?] = [:]
        func cached(_ path: String) -> Verified? {
            guard let entry = state.verified[path], entry.stamp == fileStamp(path) else { return nil }
            return entry
        }
        var measurer = ClaudeCLI.Measurer(
            pathAllowed: { resolvedInside($0, directory: directory) },
            sha256: { path in
                if let entry = cached(path) { return entry.sha256 }
                if let known = hashes[path] { return known }
                let value = hashFile(path); hashes[path] = value; return value
            },
            signatureVerified: { path in
                if cached(path) != nil { return true }
                if let known = signatures[path] { return known }
                let value = signatureSatisfiesRequirement(path); signatures[path] = value; return value
            },
            version: { path in
                if let entry = cached(path) { return entry.version }
                if let known = versions[path] { return known }
                let value = reportedVersion(path); versions[path] = value; return value
            })
        measurer.skip = { path in
            guard let failure = state.failed[path], failure.stamp == fileStamp(path), failure.retryAt > now else { return nil }
            return "\(failure.reason); retried after \(ISO8601DateFormatter().string(from: failure.retryAt))"
        }
        let resolution = ClaudeCLI.resolve(pinsData: data, pinsDirectory: directory.path, measure: measurer)
        // Persist only what fully verified; a failure becomes a backoff entry.
        let pins = (try? ClaudeCLI.parsePins(data, pinsDirectory: directory.path)) ?? []
        let verified = ([resolution.primary].compactMap { $0 } + resolution.secondaries)
        for pin in pins {
            let stamp = fileStamp(pin.path) ?? "missing"
            if verified.contains(where: { $0.path == pin.path && $0.version == pin.version && $0.sha256 == pin.sha256 }) {
                state.verified[pin.path] = Verified(stamp: stamp, sha256: pin.sha256, version: pin.version)
                state.failed[pin.path] = nil
            } else if measurer.skip(pin.path) == nil {
                let reason = resolution.diagnostics.first { $0.hasPrefix("claude pin \(pin.version):") }
                    .map { String($0.dropFirst("claude pin \(pin.version): ".count)) } ?? "not verified"
                let failures = (state.failed[pin.path].map { $0.stamp == stamp ? $0.failures : 0 } ?? 0) + 1
                state.failed[pin.path] = Failure(stamp: stamp, failures: failures,
                    retryAt: now.addingTimeInterval(retryDelay(failures: failures)), reason: reason)
                state.verified[pin.path] = nil
            }
        }
        for path in Array(state.verified.keys) + Array(state.failed.keys) where !pins.contains(where: { $0.path == path }) {
            state.verified[path] = nil; state.failed[path] = nil
        }
        writePrivate(try? JSONEncoder().encode(state), to: stateURL(home: home), home: home)
        return resolution
    }

    /// F4: the resolved path lies inside OS-1's `cli/claude` folder (no symlink
    /// in or below it escapes the folder) and names a regular file, not a symlink.
    static func resolvedInside(_ path: String, directory: URL) -> Bool {
        guard ClaudeCLI.pinPathInside(path, directory: directory.path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              (attributes[.type] as? FileAttributeType) == .typeRegular,
              let real = realPath(path), let folder = realPath(directory.path) else { return false }
        return real.hasPrefix(folder + "/")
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
    /// The version the file reports (`<version> (Claude Code)`): run only after
    /// its hash and signature verified, with the auto-updater off (F6).
    private static func reportedVersion(_ path: String) -> String? {
        guard let output = try? commandOutput(path, ["--version"], timeout: 20,
                                              environmentOverrides: ["DISABLE_AUTOUPDATER": "1"]), output.0 == 0 else { return nil }
        return String(decoding: output.1, as: UTF8.self).split(separator: " ").first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func hashFile(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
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

    private struct LookupVersion: Codable { let path: String; let size: Int64; let mtime: Double; let version: String }
    /// The base lookup's binary: its resolved path and CLI version, cached by
    /// path, size and mtime (`cli/claude/lookup-version.json`). The version is
    /// the installer's version-named file when the lookup resolves to one
    /// (`~/.local/share/claude/versions/2.1.290`), else its `--version` (with
    /// the auto-updater off, so the owner's CLI is never updated by OS-1).
    /// nil when there is no lookup binary or its version cannot be read.
    static func lookupBinary(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Binary? {
        guard let found = try? findExecutable("claude"), let real = realPath(found),
              let attributes = try? FileManager.default.attributesOfItem(atPath: real),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        let url = ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("lookup-version.json")
        if let data = boundedRead(url, limit: 4_096), let known = try? JSONDecoder().decode(LookupVersion.self, from: data),
           known.path == real, known.size == size, known.mtime == mtime {
            return ClaudeCLI.Binary(path: real, version: known.version, sha256: "", primary: false, lookup: true)
        }
        let named = URL(fileURLWithPath: real).lastPathComponent
        let version = named.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil ? named :
            (try? commandOutput(real, ["--version"], timeout: 20, environmentOverrides: ["DISABLE_AUTOUPDATER": "1"]))
                .flatMap { $0.0 == 0 ? String(decoding: $0.1, as: UTF8.self).split(separator: " ").first.map(String.init) : nil }
        guard let version, version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else { return nil }
        writePrivate(try? JSONEncoder().encode(LookupVersion(path: real, size: size, mtime: mtime, version: version)), to: url, home: home)
        return ClaudeCLI.Binary(path: real, version: version, sha256: "", primary: false, lookup: true)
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

    /// (device, inode, size, mtime, ctime) of the file itself (lstat): a copy
    /// with a forged mtime still changes inode or ctime.
    static func fileStamp(_ path: String) -> String? {
        var value = stat()
        guard lstat(path, &value) == 0, (value.st_mode & S_IFMT) == S_IFREG else { return nil }
        return "\(value.st_dev):\(value.st_ino):\(value.st_size):\(value.st_mtimespec.tv_sec).\(value.st_mtimespec.tv_nsec):" +
            "\(value.st_ctimespec.tv_sec).\(value.st_ctimespec.tv_nsec)"
    }
    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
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
    private static func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
