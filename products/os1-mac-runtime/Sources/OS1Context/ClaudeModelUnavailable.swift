import Foundation

/// Stage 6b (STAGE6-PLAN S6-10, LEAD-DECISIONS-6 S6-L2): the receipt a Claude
/// dispatch leaves when the provider refused the dispatched MODEL before any
/// work (`ExecutionStream.claudeModelRefusedBeforeExecution`, one of the Claude
/// Code error reference's request-error families). It is keyed by (account,
/// binary version, model): the dispatch account's id, the pinned binary that
/// listed the row ("unpinned" for the base lookup), and the model's base
/// resolved id. While it is active the catalog of THAT account excludes the
/// rows of that model served by that binary as `model_unavailable`
/// (`RCCNativeCatalogBuilder`), so the next resolution (stage 5's ranked
/// fallback) never offers it again. Another account's rows are untouched. No
/// other binary serves the removed model instead (LEAD-DECISIONS-6 S6-L30,
/// S6-L17 condition 4): the lineup gives each model to one binary (the
/// primary keeps every row it lists, `ClaudeCLI.union`), so the secondary pin
/// never takes over a model a receipt removed. Listing proves nothing about
/// entitlement (F6-C0: a lineup row is listed regardless of the account's
/// state); this receipt is the refusal the provider actually gave.
///
/// The time to live: `couldNotConfirm` is the CLI's own 15-second timeout of
/// its model check ("Try again"), so 10 minutes; every other family states the
/// account or the CLI cannot run the model, so 6 hours, after which one more
/// dispatch (a zero-usage refusal if it still holds) asks again. A receipt is
/// a retry spacing, never a claim about the account's entitlement.
public struct ClaudeModelUnavailable: Codable, Equatable, Sendable {
    public let schema: Int
    public let account: String
    public let binaryVersion: String
    public let model: String
    public let family: ClaudeModelRefusal
    public let observedAt: Date
    public let retryAfter: Date
    enum CodingKeys: String, CodingKey {
        case schema, account, model, family
        case binaryVersion = "binary_version", observedAt = "observed_at", retryAfter = "retry_after"
    }
    public static let unpinned = "unpinned"
    public static let ttl: TimeInterval = 6 * 3_600
    public static let transientTTL: TimeInterval = 600
    public static func ttl(for family: ClaudeModelRefusal) -> TimeInterval {
        family == .couldNotConfirm ? transientTTL : ttl
    }
    public static var defaultDirectory: URL { ClaudeQuotaBackoff.defaultDirectory }
    private static let prefix = "claude-model-unavailable."

    /// A key part a receipt may carry: 1-256 printable ASCII characters, no
    /// separator (`|`), no slash.
    static func validPart(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 && value.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) && $0 != "|" && $0 != "/" }
    }
    /// The model id a receipt names: the base resolved id (`[...]` removed).
    public static func modelKey(_ model: String) -> String { ClaudeCLI.baseID(model) }
    public static func url(account: String, binaryVersion: String, model: String, directory: URL = defaultDirectory) -> URL? {
        let model = modelKey(model)
        guard validPart(account), validPart(binaryVersion), validPart(model) else { return nil }
        let key = RCCRuntimeContract.digest(Data((account + "|" + binaryVersion + "|" + model).utf8)).prefix(32)
        return directory.appendingPathComponent(prefix + key + ".json")
    }
    /// Writes the receipt (0600 file in a 0700 directory, atomic); nothing for
    /// a key part that cannot name a receipt.
    public static func record(account: String, binaryVersion: String, model: String, family: ClaudeModelRefusal,
                              directory: URL = defaultDirectory, now: Date = Date()) throws {
        guard let url = url(account: account, binaryVersion: binaryVersion, model: model, directory: directory) else { return }
        // Whole seconds, so the ISO 8601 file round-trips exactly.
        let at = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        let receipt = Self(schema: 1, account: account, binaryVersion: binaryVersion, model: modelKey(model), family: family,
                           observedAt: at, retryAfter: at.addingTimeInterval(ttl(for: family)))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(receipt).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    /// The active receipt of exactly (account, binary version, model): its own
    /// key, observed no later than `now`, not yet expired, with its family's
    /// time to live. Nil otherwise (absent, malformed, expired, or for another key).
    public static func active(account: String, binaryVersion: String, model: String, directory: URL = defaultDirectory,
                              now: Date = Date()) -> Self? {
        guard let url = url(account: account, binaryVersion: binaryVersion, model: model, directory: directory),
              let data = try? Data(contentsOf: url), data.count <= 4_096 else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let value = try? decoder.decode(Self.self, from: data), value.schema == 1, value.account == account,
              value.binaryVersion == binaryVersion, value.model == modelKey(model),
              value.observedAt <= now, value.retryAfter > now,
              value.retryAfter.timeIntervalSince(value.observedAt) == ttl(for: value.family) else { return nil }
        return value
    }
    /// The model names (every name of each refused native row) an account's
    /// catalog excludes now: `rows` are the account's native rows as (name,
    /// base resolved id, the listing binary's version, nil for the base lookup).
    public static func unavailableModels(account: String, rows: [(model: String, resolved: String, binaryVersion: String?)],
                                         directory: URL = defaultDirectory, now: Date = Date()) -> Set<String> {
        var refused: [String: Bool] = [:]
        var out = Set<String>()
        for row in rows {
            let key = (row.binaryVersion ?? unpinned) + "|" + modelKey(row.resolved)
            if refused[key] == nil {
                refused[key] = active(account: account, binaryVersion: row.binaryVersion ?? unpinned, model: row.resolved,
                                      directory: directory, now: now) != nil
            }
            if refused[key] == true { out.insert(row.model) }
        }
        return out
    }
}
