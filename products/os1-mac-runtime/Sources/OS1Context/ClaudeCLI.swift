import Foundation

/// Release 3c (LEAD-DECISION-3B decisions 13-16, IMPLEMENT-BRIEF-3C part B):
/// the Claude CLI rows OS-1 may dispatch, the family-alias pins, the pinned
/// executables in OS-1's own folder and the union of two binaries' lists.
/// Pure functions only: process execution (hashing a file, `--version`,
/// `codesign`) is injected by the host, so every rule is fixture-testable.

/// One native Claude inventory row (`NativeClaudeModel` in the host).
public struct ClaudeNativeRow: Equatable, Sendable {
    public let model: String
    public let invocation: String
    public let efforts: [String]
    // Metadata only: invocation may be an alias, coverage names the resolved ID.
    public var resolvedModel: String?
    /// Release 3c: the pinned binary that listed this row; nil = the base
    /// build's `~/.local/bin/claude` lookup (no pins, or a failed primary pin).
    public var binary: ClaudeCLI.Binary?
    public init(model: String, invocation: String, efforts: [String], resolvedModel: String? = nil,
                binary: ClaudeCLI.Binary? = nil) {
        self.model = model; self.invocation = invocation; self.efforts = efforts
        self.resolvedModel = resolvedModel; self.binary = binary
    }
}

public enum ClaudeCLI {
    /// A verified pinned executable. Identity is (version, sha256): the same
    /// version and hash at another path is the same binary (decision B4).
    public struct Binary: Codable, Equatable, Hashable, Sendable {
        public let path: String
        public let version: String
        public let sha256: String
        public let primary: Bool
        public init(path: String, version: String, sha256: String, primary: Bool) {
            self.path = path; self.version = version; self.sha256 = sha256; self.primary = primary
        }
        public func sameBinary(_ other: Binary) -> Bool { version == other.version && sha256 == other.sha256 }
    }

    /// A row of the pins file (no secrets): what the operator pinned.
    public struct Pin: Codable, Equatable, Sendable {
        public let version: String
        public let path: String
        public let sha256: String
        public let teamID: String
        public let primary: Bool
        public init(version: String, path: String, sha256: String, teamID: String, primary: Bool) {
            self.version = version; self.path = path; self.sha256 = sha256; self.teamID = teamID; self.primary = primary
        }
    }
    public struct PinsFile: Codable, Equatable, Sendable {
        public let schema: Int
        public let pins: [Pin]
        public init(schema: Int = 1, pins: [Pin]) { self.schema = schema; self.pins = pins }
    }
    public static let expectedTeamID = "Q6L2SF6YDW"
    public static func pinsDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/OS-1/cli/claude", isDirectory: true)
    }
    public static func pinsURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        pinsDirectory(home: home).appendingPathComponent("pins.json")
    }

    /// Parses and shape-checks a pins file: schema 1, one or two pins, exactly
    /// one primary, distinct versions, absolute paths, lowercase sha256, the
    /// expected Team ID. A malformed file is a diagnostic, never a partial pin.
    public static func parsePins(_ data: Data) throws -> [Pin] {
        guard data.count <= 16_384 else { throw PinError.malformed("pins file too large") }
        let file: PinsFile
        do { file = try JSONDecoder().decode(PinsFile.self, from: data) } catch { throw PinError.malformed("pins file is not valid JSON") }
        guard file.schema == 1, (1...2).contains(file.pins.count) else { throw PinError.malformed("pins file schema or count") }
        guard file.pins.filter(\.primary).count == 1 else { throw PinError.malformed("pins file needs exactly one primary") }
        guard Set(file.pins.map(\.version)).count == file.pins.count else { throw PinError.malformed("duplicate pinned version") }
        for pin in file.pins {
            guard pin.path.hasPrefix("/"), !pin.path.contains("/../"), pin.path.utf8.count <= 1_024,
                  pin.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  pin.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
                  pin.teamID == expectedTeamID else { throw PinError.malformed("pin \(pin.version) is malformed") }
        }
        return file.pins
    }
    public enum PinError: Error, Equatable { case malformed(String) }

    /// What the host measures of a file on disk. Injected so fixtures never
    /// run a process; nil = could not be measured.
    public struct Measurer {
        public var sha256: (String) -> String?
        public var version: (String) -> String?
        public var teamID: (String) -> String?
        public init(sha256: @escaping (String) -> String?, version: @escaping (String) -> String?,
                    teamID: @escaping (String) -> String?) {
            self.sha256 = sha256; self.version = version; self.teamID = teamID
        }
    }

    /// The executables OS-1 may run, and why any pin was not used.
    public struct Resolution: Equatable, Sendable {
        /// The verified primary, or nil: then the base build's lookup is used
        /// for everything (decision B8) and no secondary runs.
        public var primary: Binary?
        public var secondaries: [Binary]
        public var diagnostics: [String]
        public init(primary: Binary?, secondaries: [Binary], diagnostics: [String]) {
            self.primary = primary; self.secondaries = secondaries; self.diagnostics = diagnostics
        }
        public var fallback: Bool { primary == nil }
    }

    /// B2/B8: verify each pin (file present, sha256, `--version`, signing Team
    /// ID). A failed primary means the base build's behaviour (no pinned
    /// binary at all); a failed secondary drops only that binary.
    public static func resolve(pinsData: Data?, measure: Measurer) -> Resolution {
        guard let pinsData else { return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: none (base lookup)"]) }
        let pins: [Pin]
        do { pins = try parsePins(pinsData) } catch PinError.malformed(let why) {
            return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: \(why) (base lookup)"])
        } catch { return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: unreadable (base lookup)"]) }
        var verified: [Binary] = [], diagnostics: [String] = []
        for pin in pins {
            guard let hash = measure.sha256(pin.path) else { diagnostics.append("claude pin \(pin.version): file missing"); continue }
            guard hash == pin.sha256 else { diagnostics.append("claude pin \(pin.version): sha256 mismatch"); continue }
            guard measure.version(pin.path) == pin.version else { diagnostics.append("claude pin \(pin.version): version mismatch"); continue }
            guard measure.teamID(pin.path) == pin.teamID else { diagnostics.append("claude pin \(pin.version): signature or Team ID mismatch"); continue }
            verified.append(Binary(path: pin.path, version: pin.version, sha256: pin.sha256, primary: pin.primary))
        }
        guard let primary = verified.first(where: \.primary) else {
            diagnostics.append("claude pins: primary not verified (base lookup)")
            return Resolution(primary: nil, secondaries: [], diagnostics: diagnostics)
        }
        return Resolution(primary: primary, secondaries: verified.filter { !$0.primary }, diagnostics: diagnostics)
    }

    /// `[...]` (a context suffix such as `[1m]`) removed: the id compared with pins.
    public static func baseID(_ id: String) -> String {
        guard id.hasSuffix("]"), let open = id.lastIndex(of: "["), open > id.startIndex else { return id }
        return String(id[..<open])
    }
    static let families = ["fable", "sonnet", "opus", "haiku"]

    /// The native inventory rows, alias guard applied (decision 14, B1): a
    /// family word names a row only when the row's base resolved id is that
    /// family's pin. A native row whose resolved id differs from the pin is
    /// known only by its own ids (its value when that is not a family word,
    /// its resolved id and that id's base). Otherwise identical to the base
    /// build's `claudeRows` (same order, same efforts rules).
    public static func rows(_ rows: [[String: Any]], binary: Binary?, isSafe: (String) -> Bool) -> [ClaudeNativeRow] {
        var result: [ClaudeNativeRow] = []
        for row in rows {
            guard let value = row["value"] as? String, value != "default", value.count <= 128,
                  value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:\[\]-]*$"#, options: .regularExpression) != nil else { continue }
            let efforts: [String]
            if row["supportsEffort"] as? Bool == true {
                guard let rawEfforts = row["supportedEffortLevels"] as? [String] else { continue }
                efforts = rawEfforts.filter { ["low", "medium", "high", "xhigh", "max"].contains($0) }
                guard !efforts.isEmpty, Set(efforts).count == efforts.count else { continue }
            } else if hasNoEffortControl(row) {
                efforts = ["none"]
            } else { continue }
            let resolved = row["resolvedModel"] as? String ?? value
            let base = baseID(resolved)
            let alias = families.first { family in
                value == family || value.hasPrefix(family + "[") || resolved.hasPrefix("claude-" + family + "-")
            }
            let pinned = alias.map { ModelTiers.claudeAliasPins[$0] == base } ?? false
            // The CLI value is a name unless it is a family word whose pin
            // this row does not resolve to.
            let valueIsFamilyWord = families.contains { value == $0 || value.hasPrefix($0 + "[") }
            var names: [String] = []
            for name in (valueIsFamilyWord && !pinned ? [] : [value]) + [resolved, base] + (pinned ? [alias!] : [])
                where !names.contains(name) { names.append(name) }
            for model in names where isSafe(model) {
                if !result.contains(where: { $0.model == model }) {
                    result.append(ClaudeNativeRow(model: model, invocation: value, efforts: efforts, resolvedModel: resolved, binary: binary))
                }
            }
        }
        return result
    }

    /// Same rule as the base build's `hasNoEffortControl`.
    public static func hasNoEffortControl(_ row: [String: Any]) -> Bool {
        let flag = row["supportsEffort"]
        let noFlag = flag == nil || flag is NSNull ||
            (flag as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && !$0.boolValue } == true
        let levels = row["supportedEffortLevels"]
        let noLevels = levels == nil || levels is NSNull || (levels as? [Any])?.isEmpty == true
        return noFlag && noLevels && row["resolvedModel"] is String
    }

    /// Decision 13 / B3: the primary keeps every row it lists; a secondary
    /// adds only rows whose base resolved id the primary does not list, after
    /// the primary's rows. `primary` nil = its probe failed (only its rows
    /// are dropped; the secondary's then stand alone).
    public static func union(primary: [ClaudeNativeRow]?, secondaries: [[ClaudeNativeRow]?]) -> [ClaudeNativeRow] {
        var result = primary ?? []
        let primaryBase = Set((primary ?? []).map { baseID($0.resolvedModel ?? $0.model) })
        for rows in secondaries {
            for row in rows ?? [] where !primaryBase.contains(baseID(row.resolvedModel ?? row.model)) &&
                !result.contains(where: { $0.model == row.model }) {
                result.append(row)
            }
        }
        return result
    }

    /// B4: whether a native session may be resumed by the row's binary. A
    /// session with no record predates pinned binaries and ran on the base
    /// lookup, which today is the same CLI as the primary (2.1.290).
    public static func mayResume(sessionBinary: Binary?, rowBinary: Binary?) -> Bool {
        guard let rowBinary else { return true }
        guard let sessionBinary else { return rowBinary.primary }
        return sessionBinary.sameBinary(rowBinary)
    }

    /// B5 (record-only): the model ids the result reports (`modelUsage`
    /// keys, `[...]` suffix removed), or nil when absent or empty (unknown).
    public static func reportedModels(_ object: [String: Any]) -> [String]? {
        guard let usage = object["modelUsage"] as? [String: Any], !usage.isEmpty else { return nil }
        return Array(Set(usage.keys.map(baseID))).sorted()
    }
    /// B5: true when the requested base id is absent while another id of the
    /// same family is reported; nil when the reported ids are unknown. An
    /// auxiliary model of another family next to the requested one (or alone)
    /// is not a substitution.
    public static func modelSubstituted(requested: String, reported: [String]?) -> Bool? {
        guard let reported else { return nil }
        let want = baseID(requested)
        if reported.contains(want) { return false }
        let family = BackendRecovery.claudeModelFamily(want)
        return reported.contains { BackendRecovery.claudeModelFamily($0) == family }
    }
    /// The record-only identity of one Claude attempt (ledger and receipt).
    public static func identityRecord(binary: Binary?, requested: String, reported: [String]?) -> [String: Any] {
        var record: [String: Any] = ["claude_cli_version": binary?.version ?? "unpinned",
                                     "claude_cli_sha256": binary?.sha256 ?? NSNull(),
                                     "requested_model": baseID(requested),
                                     "reported_models": reported.map { $0 as Any } ?? "unknown"]
        if let substituted = modelSubstituted(requested: requested, reported: reported) { record["model_substituted"] = substituted }
        return record
    }
}
