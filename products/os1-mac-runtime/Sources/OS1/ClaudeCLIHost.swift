import Foundation
import CryptoKit
import OS1Context

/// Release 3c (IMPLEMENT-BRIEF-3C B2/B4/B8): the host side of the pinned
/// Claude CLI copies. Reads the operator-written pins file
/// (`ClaudeCLI.pinsURL`, no secrets), verifies each pin against the file on
/// disk (sha256, `--version`, signing Team ID) and remembers each measurement
/// by (path, size, mtime) so a 230 MB binary is hashed once, not per catalog.
/// No pins file, or a primary that fails verification: the base build's
/// `findExecutable("claude")` lookup, with the reason on stderr.
enum ClaudeCLIHost {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (stamp: String, resolution: ClaudeCLI.Resolution)? // guarded by lock

    static func resolution(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Resolution {
        let url = ClaudeCLI.pinsURL(home: home)
        let data = try? Data(contentsOf: url)
        let stamp = data.map { sha256Hex($0) } ?? "none"
        lock.lock(); defer { lock.unlock() }
        if let cached, cached.stamp == stamp { return cached.resolution }
        let resolution = ClaudeCLI.resolve(pinsData: data, measure: measurer(home: home))
        for line in resolution.diagnostics where data != nil {
            FileHandle.standardError.write(Data(("os1 claude-cli: " + line + "\n").utf8))
        }
        cached = (stamp, resolution)
        return resolution
    }

    /// The binary usage and login probes run: the verified primary, else the base lookup.
    static func primaryExecutable() -> String? {
        resolution().primary?.path ?? (try? findExecutable("claude"))
    }

    // MARK: measurement (hash cache by path, size and mtime)

    private struct Measured: Codable { let size: Int64; let mtime: Double; let sha256: String; let version: String?; let teamID: String? }
    private static func cacheURL(home: URL) -> URL { ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("verified-cache.json") }

    static func measurer(home: URL) -> ClaudeCLI.Measurer {
        var memo: [String: Measured] = (try? JSONDecoder().decode([String: Measured].self,
            from: Data(contentsOf: cacheURL(home: home)))) ?? [:]
        func measure(_ path: String) -> Measured? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  (attributes[.type] as? FileAttributeType) == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.int64Value,
                  let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
            if let known = memo[path], known.size == size, known.mtime == mtime { return known }
            guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            let version = (try? commandOutput(path, ["--version"], timeout: 20)).flatMap { output -> String? in
                guard output.0 == 0 else { return nil }
                return String(decoding: output.1, as: UTF8.self).split(separator: " ").first.map(String.init)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let signed = path.range(of: ".app/Contents/MacOS/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path
            let verifies = (try? commandOutput("/usr/bin/codesign", ["--verify", "--deep", "--strict", signed], timeout: 60))?.0 == 0
            let team = verifies ? (try? commandOutput("/usr/bin/codesign", ["-dv", "--verbose=2", path], timeout: 20)).flatMap { output in
                (String(decoding: output.1 + output.2, as: UTF8.self).components(separatedBy: "\n")
                    .first { $0.hasPrefix("TeamIdentifier=") }).map { String($0.dropFirst("TeamIdentifier=".count)) }
            } : nil
            let measured = Measured(size: size, mtime: mtime, sha256: sha, version: version, teamID: team)
            memo[path] = measured
            if let data = try? JSONEncoder().encode(memo) {
                try? FileManager.default.createDirectory(at: ClaudeCLI.pinsDirectory(home: home), withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])
                try? data.write(to: cacheURL(home: home), options: .atomic)
            }
            return measured
        }
        return ClaudeCLI.Measurer(sha256: { measure($0)?.sha256 }, version: { measure($0)?.version },
                                  teamID: { measure($0)?.teamID })
    }

    // MARK: B4 session ↔ binary record

    private static func sessionURL(_ sessionID: String, home: URL) -> URL? {
        guard UUID(uuidString: sessionID) != nil else { return nil }
        return ClaudeCLI.pinsDirectory(home: home).appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent(sessionID.lowercased() + ".json")
    }
    /// The pinned binary that created a native session, or nil (no record:
    /// a session from before release 3c, or one run on the base lookup).
    static func sessionBinary(_ sessionID: String?, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI.Binary? {
        guard let sessionID, let url = sessionURL(sessionID, home: home), let data = try? Data(contentsOf: url),
              data.count < 4_096 else { return nil }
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
        let identity = RCCRuntimeContract.CLIIdentity(cliVersion: binary?.version ?? "unpinned", cliSHA256: binary?.sha256,
            requestedModel: requested, reportedModels: result.flatMap(ClaudeCLI.reportedModels))
        lock.lock(); attemptIdentity = identity; lock.unlock()
    }
    static func takeAttemptIdentity() -> RCCRuntimeContract.CLIIdentity? {
        lock.lock(); defer { attemptIdentity = nil; lock.unlock() }
        return attemptIdentity
    }

    private static func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
