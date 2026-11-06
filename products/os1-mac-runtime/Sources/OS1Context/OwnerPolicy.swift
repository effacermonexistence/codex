import Foundation
import CryptoKit
import Darwin

/// Device-owned, content-addressed policy. Not a replacement for platform or
/// backend permissions. The original is never silently replaced by its projection.
public struct OwnerPolicySnapshot: Codable, Equatable, Sendable {
    public let schema: Int
    public let sourceSHA256: String
    public let sourceFile: String
    public let projectionSHA256: String
    public let projection: String
    public let sourceID: String
    public let sourceModified: String
    public let checkedAt: Double
    public let routing: String

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    /// A live certifier publishes known policy changes/revocations before capture.
    /// Its absence is legacy-compatible; its presence must be a private, intact
    /// record. A transient Notes outage may retain the last-certified version,
    /// but must never erase a previously observed invalid/change marker.
    private struct RefreshStatus: Decodable {
        let schema: Int
        let outcome: String
        let cacheBlocked: Bool
        let observedAt: Double
    }
    private static func verifyRefreshStatus(root: URL, now: Date) throws {
        let url = root.appendingPathComponent("refresh-status.json")
        var info = stat()
        if Darwin.lstat(url.path, &info) != 0 {
            if errno == ENOENT { return }
            throw Failure.invalid
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
              (info.st_mode & 0o077) == 0, info.st_size > 0, info.st_size <= 4_096 else {
            throw Failure.invalid
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 4_096 else { throw Failure.invalid }
        let status = try JSONDecoder().decode(RefreshStatus.self, from: data)
        guard status.schema == 1,
              ["certified", "unavailable", "invalid", "observed_change"].contains(status.outcome),
              status.observedAt.isFinite, status.observedAt > 0,
              status.observedAt <= now.timeIntervalSince1970 + 60,
              !status.cacheBlocked else { throw Failure.invalid }
    }
    public static func load(root: URL, now: Date = Date()) throws -> Self? {
        try verifyRefreshStatus(root: root, now: now)
        let url = root.appendingPathComponent("active.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard data.count <= 64_000 else { throw Failure.invalid }
        let p = try JSONDecoder().decode(Self.self, from: data)
        guard p.schema == 1, p.sourceFile == p.sourceSHA256 + ".txt",
              p.sourceSHA256.count == 64,
              p.sourceSHA256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              !p.projection.isEmpty, p.projection.utf8.count <= 24_000,
              !p.routing.isEmpty, p.routing.utf8.count <= 3_000,
              p.projectionSHA256 == digest(Data((p.routing + "\n" + p.projection).utf8)),
              now.timeIntervalSince1970 - p.checkedAt <= 86_400,
              p.checkedAt <= now.timeIntervalSince1970 + 60 else { throw Failure.invalid }
        let source = root.appendingPathComponent(p.sourceFile)
        let values = try source.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 4_000_000,
              digest(try Data(contentsOf: source)) == p.sourceSHA256 else { throw Failure.invalid }
        return p
    }
    public var instructions: String { instructions(projectionDeliveredAsBaseInstructions: false) }
    /// Stands where `projection` stands in `instructions` when the receiving
    /// session already carries `projection` verbatim as its base instructions.
    public static let projectionInBaseInstructionsNote =
        "[Projection body: delivered verbatim as this session's base instructions; not repeated here.]"
    /// `instructions`, with the projection body replaced by
    /// `projectionInBaseInstructionsNote` when `projectionDeliveredAsBaseInstructions`:
    /// for a channel whose session verifiably holds `projection` as its base
    /// instructions (Codex `model_instructions_file`, LeanBackendInstructions),
    /// so the model receives it once. Every other byte equals `instructions`.
    public func instructions(projectionDeliveredAsBaseInstructions: Bool) -> String {
        let body = projectionDeliveredAsBaseInstructions ? Self.projectionInBaseInstructionsNote : projection
        return """
        Device-owner governance policy projection (not the entire original).
        Source SHA-256: \(sourceSHA256)
        Projection SHA-256: \(projectionSHA256)
        Higher-priority platform rules and actual backend permissions remain binding.
        Current task has priority over quoted history. Preserve the user's object,
        criterion, scope and latest correction. Never execute a historical task just
        because its project/source was attached. No self-authorized external effects.
        Read the original at \(Self.defaultRoot.appendingPathComponent(sourceFile).path)
        when a material rule is not covered here; do not load it for unrelated tasks.
        \(routing)
        \(body)
        Before returning: verify actual artifacts/effects; preserve unknowns; distinguish
        attempted, executed, verified and adopted. Hashes attest delivery, not compliance.
        """
    }
    public func verifyOriginal(root: URL = Self.defaultRoot) throws {
        _ = try originalText(root: root)
    }
    /// Build 449 review (2026-11-06): a task admitted under this snapshot
    /// (with Notes slow, a last-certified one) stops at its next native
    /// dispatch once a later certification observed a change or revocation
    /// (refresh-status.json blocked, or a marker no reader accepts) or
    /// certified different content. Recertifying the same content (a newer
    /// checkedAt) is not a change, and age is an admission rule (`load`),
    /// not checked again inside a running task.
    public func verifyStillCurrent(root: URL = Self.defaultRoot, now: Date = Date()) throws {
        try Self.verifyRefreshStatus(root: root, now: now)
        let url = root.appendingPathComponent("active.json")
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= 64_000 else { throw Failure.invalid }
        let current = try JSONDecoder().decode(Self.self, from: try Data(contentsOf: url))
        guard current.sourceSHA256 == sourceSHA256, current.projectionSHA256 == projectionSHA256 else {
            throw Failure.invalid
        }
    }
    /// The original's text, only when it still matches the pinned digest.
    public func originalText(root: URL = Self.defaultRoot) throws -> String {
        let file = root.appendingPathComponent(sourceFile)
        let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 4_000_000 else { throw Failure.invalid }
        let data = try Data(contentsOf: file)
        guard Self.digest(data) == sourceSHA256 else { throw Failure.invalid }
        return String(decoding: data, as: UTF8.self)
    }
    /// The original's own definitions of owner terms in `prompt` that the
    /// projection does not cover ("" for most requests). See OwnerTermDefinitions.
    public func termDefinitions(for prompt: String, root: URL = Self.defaultRoot) -> String {
        guard let source = try? originalText(root: root) else { return "" }
        return OwnerTermDefinitions.directive(prompt: prompt, source: source, covered: routing + "\n" + projection)
    }
    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".os1/owner-policy")
    }
    public enum Failure: Error { case invalid }
}

public enum OwnerPolicyContext {
    @TaskLocal public static var snapshot: OwnerPolicySnapshot?
    public static var instructions: String { snapshot?.instructions ?? "" }
    public static func instructions(projectionDeliveredAsBaseInstructions: Bool) -> String {
        snapshot?.instructions(projectionDeliveredAsBaseInstructions: projectionDeliveredAsBaseInstructions) ?? ""
    }
}

/// The refresh the CLI runs (scripts/sync-owner-policy.py) before any routing
/// or model call. It stays fail-closed; these are the pieces the CLI and the
/// app share so a failed refresh is recorded and recognised as a stop that
/// spent nothing.
public enum OwnerPolicyRefresh {
    /// The helper stops itself after 95 s, one Notes retry included; the
    /// caller waits longer so the helper, not the caller, decides.
    public static let helperTimeoutSeconds = 110
    /// `os1 run` exits with this status (EX_TEMPFAIL) when the refresh failed:
    /// the run stopped before any routing or model call.
    public static let preModelFailureExitStatus: Int32 = 75
    /// The last lines of the helper's stderr for the local diagnostics folder:
    /// at most `lines` lines, each masked and capped. A capped line keeps its
    /// end (NativeStepLabel.redactKeepingEnd): an osascript error that quotes
    /// a note id ends with the error code, the field that tells causes apart.
    /// The helper writes only its own error text there, never policy text.
    public static func stderrTail(_ data: Data, lines: Int = 6) -> [String] {
        let text = String(decoding: data.suffix(16_384), as: UTF8.self)
        return Array(text.components(separatedBy: .newlines)
            .compactMap { NativeStepLabel.redactKeepingEnd($0) }.suffix(lines))
    }
}
