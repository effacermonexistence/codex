import Foundation
import Darwin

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
    /// build's `~/.local/bin/claude` lookup, which since lead decision S6-L14
    /// runs only without a pins file.
    public var binary: ClaudeCLI.Binary?
    /// Stage 6b (STAGE6-PLAN S6-5, Path 1): `ClaudeCLI.listedByLineup` for a
    /// row the CLI listed only because OS-1's inventory probe passed its
    /// `modelPicker` lineup (`ClaudeCLI.lineupSettings`); nil for a row of the
    /// CLI's built-in lineup. R9 never reads lineup rows (`listedIDs`).
    public var listedBy: String?
    public init(model: String, invocation: String, efforts: [String], resolvedModel: String? = nil,
                binary: ClaudeCLI.Binary? = nil, listedBy: String? = nil) {
        self.model = model; self.invocation = invocation; self.efforts = efforts
        self.resolvedModel = resolvedModel; self.binary = binary; self.listedBy = listedBy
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
        /// Fix F7: true for the record of a session the base lookup created
        /// (no pins): its version, cached by path, size and mtime, not hashed
        /// (sha256 empty). Absent in pinned records and pre-F7 files.
        public var lookup: Bool? = nil
        public init(path: String, version: String, sha256: String, primary: Bool, lookup: Bool? = nil) {
            self.path = path; self.version = version; self.sha256 = sha256; self.primary = primary; self.lookup = lookup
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
    public static func parsePins(_ data: Data, pinsDirectory: String) throws -> [Pin] {
        guard data.count <= 16_384 else { throw PinError.malformed("pins file too large") }
        let file: PinsFile
        do { file = try JSONDecoder().decode(PinsFile.self, from: data) } catch { throw PinError.malformed("pins file is not valid JSON") }
        guard file.schema == 1, (1...2).contains(file.pins.count) else { throw PinError.malformed("pins file schema or count") }
        guard file.pins.filter(\.primary).count == 1 else { throw PinError.malformed("pins file needs exactly one primary") }
        guard Set(file.pins.map(\.version)).count == file.pins.count else { throw PinError.malformed("duplicate pinned version") }
        for pin in file.pins {
            guard pinPathInside(pin.path, directory: pinsDirectory), pin.path.utf8.count <= 1_024,
                  pin.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  pin.sha256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
                  pin.teamID == expectedTeamID else { throw PinError.malformed("pin \(pin.version) is malformed") }
        }
        return file.pins
    }
    public enum PinError: Error, Equatable { case malformed(String) }
    /// Fix F4 (lexical part): a pin path lies inside OS-1's `cli/claude`
    /// folder: absolute, below the folder, with no empty, `.` or `..`
    /// component. The host adds the resolved check (no symlink escapes it).
    public static func pinPathInside(_ path: String, directory: String) -> Bool {
        let folder = directory.hasSuffix("/") ? String(directory.dropLast()) : directory
        guard folder.hasPrefix("/"), path.hasPrefix(folder + "/") else { return false }
        let rest = path.dropFirst(folder.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        return !rest.isEmpty && rest.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// What the host measures of a file on disk. Injected so fixtures never
    /// run a process. Fix F4: `resolve` asks in this order and stops at the
    /// first failure: the resolved path lies inside the pins folder (no
    /// symlink escape), the sha256 equals the pin, the code signature
    /// satisfies the anchored requirement (Apple anchor and Team ID
    /// Q6L2SF6YDW: `codesign --verify -R`, nothing read from text), and only
    /// then `--version` runs the file: a file whose hash differs is never
    /// executed. nil/false = could not be measured or did not verify.
    public struct Measurer {
        public var pathAllowed: (String) -> Bool
        public var sha256: (String) -> String?
        public var signatureVerified: (String) -> Bool
        public var version: (String) -> String?
        /// Fix F3: a reason this pin is not measured now (its last verification
        /// failed and the retry backoff has not passed); nil = measure it.
        public var skip: (String) -> String? = { _ in nil }
        /// Fix H2: why a refused path is refused when it is not an escape from
        /// the pins folder ("file missing", "not a regular file"); nil = outside.
        public var pathProblem: (String) -> String? = { _ in nil }
        public init(pathAllowed: @escaping (String) -> Bool, sha256: @escaping (String) -> String?,
                    signatureVerified: @escaping (String) -> Bool, version: @escaping (String) -> String?) {
            self.pathAllowed = pathAllowed; self.sha256 = sha256; self.signatureVerified = signatureVerified; self.version = version
        }
    }
    /// The executables OS-1 may run, and why any pin was not used.
    public struct Resolution: Equatable, Sendable {
        /// The verified primary, or nil. Nil without a pins file: the base
        /// build's lookup is used for everything (decision B8) and no
        /// secondary runs. Nil while a pins file exists (lead decision
        /// S6-L14): Claude is not run at all, and the base lookup never is.
        public var primary: Binary?
        public var secondaries: [Binary]
        public var diagnostics: [String]
        /// Lead decision S6-L14: a pins file exists, well formed or not
        /// (`ClaudeCLI.pinsConfigured`). While it does, OS-1 never runs the
        /// base lookup (the owner's own `~/.local/bin/claude`).
        public var pinsConfigured: Bool
        /// `pinsConfigured` defaults to whether a primary verified: a
        /// resolution with a primary always comes from a pins file, and one
        /// without a primary, unless stated, is the no-pins base lookup.
        public init(primary: Binary?, secondaries: [Binary], diagnostics: [String], pinsConfigured: Bool? = nil) {
            self.primary = primary; self.secondaries = secondaries; self.diagnostics = diagnostics
            self.pinsConfigured = pinsConfigured ?? (primary != nil)
        }
        /// What OS-1 runs under this resolution (`cli/claude/status.json` "mode").
        public enum Mode: String, Sendable {
            /// The verified primary (and any verified secondary).
            case pinned
            /// No pins file: the base build's lookup (B8, narrowed by S6-L14).
            case baseLookup = "base_lookup"
            /// A pins file without a verified primary: nothing (S6-L14).
            case unavailable
        }
        public var mode: Mode { primary != nil ? .pinned : (pinsConfigured ? .unavailable : .baseLookup) }
        /// The base lookup runs: no pins file only (S6-L14 narrows B8).
        public var fallback: Bool { mode == .baseLookup }
        /// Pins are configured and no primary verified: Claude is not run.
        public var unavailable: Bool { mode == .unavailable }
        /// Lead decision S6-L23: no result yet (a measurement was aborted, or
        /// a wait outlasted the gate's limit): Claude is not run by this
        /// caller, and nothing failed; the next caller measures again.
        public var verificationPending: Bool {
            self == ClaudeCLI.verificationInProgress || self == ClaudeCLI.verificationStillRunning
        }
    }

    /// Lead decision S6-L14: pins are configured while a pins file exists.
    /// The path is checked without following a final link, so a dangling
    /// link counts, and an unreadable or oversized file counts too. While
    /// it holds, OS-1 never runs the base lookup.
    /// Lead decision S6-L24 (release 6b fix round 2): only "no such file"
    /// (ENOENT) and "a path component is not a folder" (ENOTDIR) mean no
    /// pins file. Any other lstat error (an unsearchable folder, a link
    /// loop) counts as configured: OS-1 fails closed, never runs the owner's
    /// CLI, and `pinsCheckProblem` names the error.
    public static func pinsConfigured(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        pinsLstatError(home: home).map { $0 != ENOENT && $0 != ENOTDIR } ?? true
    }
    /// The errno of lstat on the pins file, or nil when lstat succeeds.
    static func pinsLstatError(home: URL) -> Int32? {
        var value = stat()
        return lstat(pinsURL(home: home).path, &value) == 0 ? nil : errno
    }
    /// S6-L24: why a pins file that may exist could not be checked (nil when
    /// lstat succeeds or the file does not exist).
    public static func pinsCheckProblem(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard let code = pinsLstatError(home: home), code != ENOENT, code != ENOTDIR else { return nil }
        return "claude pins: cli/claude/pins.json could not be checked (\(String(cString: strerror(code)))); " +
            "counted as configured (Claude is not run; never the base lookup)"
    }
    /// S6-L14: a pins file exists but cannot be read within 16 KiB.
    public static let unreadablePins = Resolution(primary: nil, secondaries: [],
        diagnostics: ["claude pins: pins file unreadable or larger than 16 KiB (Claude is not run; never the base lookup)"],
        pinsConfigured: true)
    /// S6-L24: `unreadablePins` with the lstat problem, when there is one.
    public static func unreadablePins(problem: String?) -> Resolution {
        guard let problem else { return unreadablePins }
        return Resolution(primary: nil, secondaries: [], diagnostics: [problem] + unreadablePins.diagnostics, pinsConfigured: true)
    }

    /// B2/B8: verify each pin (path inside the pins folder, sha256, signature,
    /// `--version`, in that order: fix F4). A failed secondary drops only that
    /// binary. No pins file (`pinsData` nil): the base build's behaviour.
    /// Lead decision S6-L14: a pins file that is malformed, or whose primary
    /// fails, means Claude is not run at all; never the base lookup.
    public static func resolve(pinsData: Data?, pinsDirectory: String, measure: Measurer) -> Resolution {
        guard let pinsData else { return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: none (base lookup)"]) }
        let pins: [Pin]
        do { pins = try parsePins(pinsData, pinsDirectory: pinsDirectory) } catch PinError.malformed(let why) {
            return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: \(why) (Claude is not run; never the base lookup)"],
                              pinsConfigured: true)
        } catch {
            return Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: unreadable (Claude is not run; never the base lookup)"],
                              pinsConfigured: true)
        }
        return assemble(pins: pins, outcomes: pins.map { check($0, measure: measure) })
    }
    /// Fix G3: what happened to one pin in one measurement.
    public enum PinOutcome: Equatable, Sendable {
        case verified(Binary)
        /// Its own verification failed now (the reason).
        case failed(String)
        /// Not measured: still in its own retry backoff (the reason and retry time).
        case skipped(String)
    }
    /// One pin, in fix F4's order: stops at the first failure, so a file whose
    /// path, hash or signature does not verify is never run.
    public static func check(_ pin: Pin, measure: Measurer) -> PinOutcome {
        if let why = measure.skip(pin.path) { return .skipped(why) }
        guard measure.pathAllowed(pin.path) else { return .failed(measure.pathProblem(pin.path) ?? "path outside OS-1's cli/claude folder") }
        guard let hash = measure.sha256(pin.path) else { return .failed("file missing") }
        guard hash == pin.sha256 else { return .failed("sha256 mismatch") }
        guard measure.signatureVerified(pin.path) else { return .failed("signature or Team ID not verified") }
        guard measure.version(pin.path) == pin.version else { return .failed("version not verified") }
        return .verified(Binary(path: pin.path, version: pin.version, sha256: pin.sha256, primary: pin.primary))
    }
    /// B8 from per-pin outcomes: without a verified primary no secondary runs;
    /// a secondary that verified is then named as unused, never as failed (G3).
    /// Lead decision S6-L14: nor does the base lookup (the pins file exists):
    /// Claude is not run until the primary verifies.
    public static func assemble(pins: [Pin], outcomes: [PinOutcome]) -> Resolution {
        var verified: [Binary] = [], diagnostics: [String] = []
        for (pin, outcome) in zip(pins, outcomes) {
            switch outcome {
            case .verified(let binary): verified.append(binary)
            case .failed(let why), .skipped(let why): diagnostics.append("claude pin \(pin.version): \(why)")
            }
        }
        guard let primary = verified.first(where: \.primary) else {
            for binary in verified where !binary.primary {
                diagnostics.append("claude pin \(binary.version): verified; unused until the primary verifies")
            }
            diagnostics.append("claude pins: primary not verified (Claude is not run; never the base lookup)")
            return Resolution(primary: nil, secondaries: [], diagnostics: diagnostics, pinsConfigured: true)
        }
        return Resolution(primary: primary, secondaries: verified.filter { !$0.primary }, diagnostics: diagnostics,
                          pinsConfigured: true)
    }

    // MARK: Lead decision S6-L14: what runs, from one resolution

    /// The binaries one inventory runs (B3, B8 narrowed by S6-L14).
    public enum InventoryPlan: Equatable, Sendable {
        /// The verified primary and every verified secondary, probed in parallel (B3).
        case pinned(primary: Binary, secondaries: [Binary])
        /// No pins file: the base lookup, as the base build (B8).
        case baseLookup
        /// A pins file without a verified primary: nothing runs; the reasons.
        case unavailable([String])
        /// Lead decision S6-L23: the verification has no result yet (aborted,
        /// or still running past the gate's wait): nothing runs, and the
        /// inventory records no failure and no "ran nothing" entry.
        case pending([String])
    }
    public static func inventoryPlan(_ resolution: Resolution) -> InventoryPlan {
        if let primary = resolution.primary { return .pinned(primary: primary, secondaries: resolution.secondaries) }
        if resolution.verificationPending { return .pending(resolution.diagnostics) }
        return resolution.pinsConfigured ? .unavailable(resolution.diagnostics) : .baseLookup
    }
    /// What a usage, login, status or existence probe runs (B4, F5): the
    /// verified primary; the base lookup only without a pins file; nil while
    /// a pins file exists and no primary verified. `baseLookup` is asked
    /// only in base-lookup mode.
    public static func probeExecutable(_ resolution: Resolution, baseLookup: () -> String?) -> String? {
        if let primary = resolution.primary { return primary.path }
        return resolution.pinsConfigured ? nil : baseLookup()
    }
    /// What a dispatched row runs (B4): its own pinned binary. A row without
    /// one (a base-lookup row) runs the base lookup only without a pins file;
    /// while a pins file exists it is refused (nil), never run on the base
    /// lookup. `baseLookup` is asked only for such a row without pins.
    /// Lead decision S6-L17 (release 6b fix round 1): `current` is the
    /// resolution at dispatch. A pinned row runs only on a binary verified
    /// now and only while the primary verifies, so a row an earlier
    /// inventory listed (the process cache) never runs once the primary
    /// stopped verifying: Claude is then not run, and the secondary never
    /// runs alone in the primary's place (cross-binary continuity is
    /// unproven, B4/F7). A row whose pinned file changed since is refused too.
    public static func dispatchExecutable(rowBinary: Binary?, current: Resolution, baseLookup: () -> String?) -> String? {
        if let rowBinary {
            guard let primary = current.primary, rowBinary == primary || current.secondaries.contains(rowBinary) else { return nil }
            return rowBinary.path
        }
        return current.pinsConfigured ? nil : baseLookup()
    }
    /// Lead decision S6-L37 (release 6b fix round 2): why `dispatchExecutable`
    /// refused a row, for stderr: the row's binary (or none: a base-lookup
    /// row) and the current verified primary and secondaries (or none), and
    /// the pins' reason while Claude is not run.
    /// Lead decision S6-L48 (fix round 3): also the reason of the guard at
    /// the top of the Claude dispatch branch, which refuses before any row is
    /// read while no executable may run (`rowRead` false: "not read yet"):
    /// the pins' reason, or, without a pins file, that no Claude CLI exists.
    public static func dispatchRefusalReason(rowBinary: Binary?, current: Resolution, rowRead: Bool = true) -> String {
        let row = !rowRead ? "not read yet" :
            rowBinary.map { "\($0.version) (\($0.primary ? "primary" : "secondary"))" } ?? "none (a base-lookup row)"
        let primary = current.primary?.version ?? "none"
        let secondaries = current.secondaries.isEmpty ? "none" : current.secondaries.map(\.version).joined(separator: ", ")
        var text = rowRead
            ? "dispatch refused: the row's binary \(row) is not in the current verification (verified primary \(primary), " +
                "secondaries \(secondaries))"
            : "dispatch refused: no Claude CLI may run (the row's binary \(row); verified primary \(primary), secondaries \(secondaries))"
        if current.unavailable { text += "; " + unavailableReason(current) }
        else if !rowRead, current.primary == nil { text += "; claude executable missing (no pins file: the base lookup found none)" }
        return text
    }
    /// Lead decision S6-L59 (release 6b fix round 3b; P3-2): why the
    /// inventory guard of the Claude dispatch branch refused, for stderr: the
    /// dispatched model has no row in this run's current inventory (a model
    /// only a secondary binary lists, when that binary is not in this run's
    /// verification, has none). It names the dispatched model, the verified
    /// primary and secondaries, and the pins' own diagnostics.
    public static func inventoryRefusalReason(model: String, effort: String, current: Resolution) -> String {
        let primary = current.primary?.version ?? "none"
        let secondaries = current.secondaries.isEmpty ? "none" : current.secondaries.map(\.version).joined(separator: ", ")
        var text = "dispatch refused: the dispatched model \(model)@\(effort) has no row in the current inventory " +
            "(verified primary \(primary), secondaries \(secondaries))"
        if !current.diagnostics.isEmpty { text += "; pins: " + current.diagnostics.prefix(4).joined(separator: "; ") }
        return text
    }
    /// Lead decision S6-L48 (fix round 3; PR2-V1): why the cross-binary resume
    /// guard refused a dispatch, for stderr: the binary that made the session
    /// (or none on record), the dispatched row's binary, and the current
    /// verified pins. (The row was listed by a binary other than the one the
    /// resume decision saw; a session is never resumed across binaries, B4.)
    public static func resumeRefusalReason(sessionBinary: Binary?, rowBinary: Binary?, current: Resolution) -> String {
        func name(_ binary: Binary?) -> String {
            binary.map { $0.lookup == true ? "\($0.version) (base lookup)" : "\($0.version) (\($0.primary ? "primary" : "secondary"))" } ?? "none"
        }
        let secondaries = current.secondaries.isEmpty ? "none" : current.secondaries.map(\.version).joined(separator: ", ")
        return "dispatch refused: the session was made by binary \(name(sessionBinary)) and the dispatched row is binary " +
            "\(name(rowBinary)); a session is never resumed across binaries (verified primary \(current.primary?.version ?? "none"), " +
            "secondaries \(secondaries))"
    }
    /// What one inventory ran, for `status.json` and `os1 doctor` (S6-L14:
    /// the binary that actually ran, beside the measured pins): each binary's
    /// version and role, and "inventory failed" for a binary whose probe
    /// failed. Empty: nothing ran (a pins file without a verified primary).
    public static func inventoryRan(primary: Binary?, secondaries: [(Binary, failed: Bool)], primaryFailed: Bool = false) -> [String] {
        guard let primary else { return [] }
        return ["\(primary.version) pinned primary" + (primaryFailed ? " (inventory failed)" : "")] +
            secondaries.map { "\($0.0.version) pinned" + ($0.failed ? " (inventory failed)" : "") }
    }

    // MARK: S6-L14 `cli/claude/status.json` and `os1 doctor` (pure: the host reads and writes the file)

    /// Lead decision S6-L17: the repair that exists for a pins file whose
    /// primary does not verify (Claude is then not run). OS-1 measures a
    /// failed pin again on its own after its backoff (`ClaudePinVerifier`:
    /// 1 min, doubling to 1 h; a copy that passes then runs again with
    /// nothing to do). A copy that changed, went missing or no longer
    /// satisfies its signature, and an unreadable pins file, stay failed until
    /// an operator re-pins with `scripts/pin-claude-cli.mjs` (the OS-1
    /// repository's operator script, not shipped in the app; it never
    /// replaces a different copy, so that copy is moved aside first).
    /// Reinstalling OS-1 never touches the pins, and the app has no repair
    /// command.
    public static let pinRepair = "OS-1 measures a failed pin again by itself after its backoff (1 min, doubling to 1 h); " +
        "a copy that changed, is missing or fails its signature, or an unreadable pins.json, stays failed until an operator " +
        "re-pins with scripts/pin-claude-cli.mjs from the OS-1 repository (move a different copy in cli/claude/<version> " +
        "aside first: the script never replaces it). Reinstalling OS-1 does not touch the pins; the app has no repair command."
    /// S6-L14: the resolution status.json shows while a measurement does
    /// real work, and the one a caller gets if its wait outlasts the gate's
    /// limit (`ClaudePinVerifier.inProgress`): pins configured, no primary, so
    /// Claude is not run by that caller (never the base lookup); nothing has
    /// failed yet.
    public static let verificationInProgress = Resolution(primary: nil, secondaries: [],
        diagnostics: ["claude pins: verification in progress (Claude waits for it; never the base lookup)"], pinsConfigured: true)
    /// Lead decision S6-L23: the resolution of a caller whose wait for
    /// another caller's measurement outlasted the gate's limit. Nothing
    /// failed: this caller does not run Claude, and the next build measures
    /// or reuses again. Never worded as unverified pins.
    public static let verificationStillRunning = Resolution(primary: nil, secondaries: [],
        diagnostics: ["claude pins: verification still running; retried next build (Claude is not run by this request; never the base lookup)"],
        pinsConfigured: true)
    /// Lead decision S6-L51 (release 6b fix round 3): the note of a pin whose
    /// own `codesign` or `--version` run was aborted (stopped by OS-1, killed
    /// from outside, or never started): skipped for this caller, nothing
    /// recorded, measured again by the next caller. Never a failed-pin reason.
    public static let pinPendingNote = "verification still running; measured again by the next caller"
    /// S6-L51: a resolution diagnostic of such a pin ("claude pin <version>: <note>").
    public static func pendingPinDiagnostic(_ line: String) -> Bool {
        line.hasPrefix("claude pin ") && line.hasSuffix(": " + pinPendingNote)
    }
    /// The repair to show for a resolution: `pinRepair` while a pins file
    /// exists whose primary is not verified (not while a verification has
    /// no result yet: nothing failed); else nil.
    /// Lead decision S6-L33 (M-1): also while the primary verifies and a
    /// configured secondary did not (its "claude pin <version>: …" line):
    /// the same repair, and Claude still runs on the primary.
    public static func repair(_ resolution: Resolution) -> String? {
        if resolution.unavailable { return resolution.verificationPending ? nil : pinRepair }
        // S6-L51: a secondary whose run was only aborted has no repair (nothing failed).
        return resolution.primary != nil && resolution.diagnostics.contains(where: {
            $0.hasPrefix("claude pin ") && !pendingPinDiagnostic($0) }) ? pinRepair : nil
    }
    /// S6-L23: why Claude is not run, in one sentence (stderr, refusals,
    /// thrown errors): the pending wording while the verification has no
    /// result yet, else the unverified pins and their first reasons.
    public static let verificationPendingReason =
        "Claude CLI pin verification still running; Claude is not run by this request (retried next build)"
    public static func unavailableReason(_ resolution: Resolution) -> String {
        if resolution.verificationPending { return verificationPendingReason }
        return "Claude CLI pins not verified; Claude is not run (" + resolution.diagnostics.prefix(4).joined(separator: "; ") + ")"
    }
    /// S6-L22: `pinRepair` in short (health, the accounts panel and the
    /// legacy route reason; `os1 doctor` prints the full repair).
    public static let pinRepairShort = "OS-1 re-checks a failed pin after its backoff (1 min, doubling to 1 h); a changed, missing or " +
        "unsigned copy, or an unreadable pins.json, stays failed until an operator re-pins with scripts/pin-claude-cli.mjs " +
        "(os1 doctor has the details)."
    public static let pinRepairShortKorean = "실패한 고정본은 백오프(1분, 두 배씩 최대 1시간) 뒤 OS-1이 다시 검증합니다. 바뀌었거나 없거나 " +
        "서명이 맞지 않는 사본, 읽을 수 없는 pins.json은 운영자가 scripts/pin-claude-cli.mjs로 다시 고정할 때까지 실패로 남습니다(자세한 내용은 os1 doctor)."
    /// `pinRepair` in Korean (same content).
    public static let pinRepairKorean = "실패한 고정본은 백오프(1분, 두 배씩 최대 1시간) 뒤 OS-1이 스스로 다시 검증합니다. " +
        "바뀌었거나 없거나 서명이 맞지 않는 고정본, 읽을 수 없는 pins.json은 운영자가 OS-1 저장소의 scripts/pin-claude-cli.mjs로 " +
        "다시 고정할 때까지 실패로 남습니다(cli/claude/<버전>에 있는 다른 사본은 먼저 옮겨 두세요: 스크립트는 그것을 덮어쓰지 않습니다). " +
        "OS-1을 다시 설치해도 고정본은 바뀌지 않으며, 앱에는 복구 명령이 없습니다."

    /// The status after a measurement: the measured mode, primary,
    /// secondaries and diagnostics, and S6-L17's `repair` while Claude is not
    /// run. Each account's inventory record (`accounts`) and the two keys the
    /// 6a build reads or writes (`inventory_diagnostics`, `inventory_checked_at`)
    /// are kept from the stored file; the role-keyed records of the 6b
    /// development builds (`inventory_ran`, `lineup`, `lineup_checked_at`) are dropped.
    public static func measuredStatus(_ resolution: Resolution, stored: [String: Any], at: String) -> [String: Any] {
        var status: [String: Any] = ["schema": 1, "checked_at": at, "mode": resolution.mode.rawValue,
                                     "primary": resolution.primary?.version ?? NSNull(),
                                     "secondaries": resolution.secondaries.map(\.version),
                                     "diagnostics": resolution.diagnostics.prefix(16).map(boundedNote)]
        if let repair = repair(resolution) { status["repair"] = repair }
        for key in ["inventory_diagnostics", "inventory_checked_at", "accounts"] {
            if let kept = stored[key] { status[key] = kept }
        }
        return fitted(status, keeping: nil)
    }
    /// Lead decision S6-L25 (release 6b fix round 2): at most this many
    /// accounts keep an inventory record (the least recently checked go first).
    public static let maximumStatusAccounts = 8
    /// S6-L25: the status after one inventory of one dispatch account (its
    /// id, the active account's resolved: never a role such as "active"):
    /// that account's own record under `accounts` (what the inventory
    /// actually ran, `inventoryRan`; its diagnostics; its own check time),
    /// its lineup report kept. Every other account's record is untouched.
    /// The 6a build's keys keep their types: `inventory_diagnostics` (the
    /// 6a doctor prints it) is every account's latest notes, deduplicated,
    /// at most 16; `inventory_checked_at` is this inventory's time.
    public static func inventoryStatus(stored: [String: Any], account: String, ran: [String], diagnostics: [String],
                                       at: String) -> [String: Any] {
        var accounts = storedAccounts(stored)
        var entry = accounts[account] ?? [:]
        entry["ran"] = ran
        entry["diagnostics"] = diagnostics.prefix(16).map(boundedNote)
        entry["checked_at"] = at
        accounts[account] = entry
        return withAccounts(stored, accounts, keeping: account, inventoryAt: at)
    }
    /// S6-L25: the status after one inventory's lineup reports (S6-5), under
    /// that account's own record (`lineup`: each binary version's report;
    /// `lineup_checked_at`). Every other account's record is untouched.
    public static func lineupStatus(stored: [String: Any], account: String, reports: [(String, LineupReport)],
                                    at: String) -> [String: Any] {
        var accounts = storedAccounts(stored)
        var entry = accounts[account] ?? [:]
        var lineup: [String: Any] = [:]
        for (version, report) in reports { lineup[version] = report.json }
        entry["lineup"] = lineup
        entry["lineup_checked_at"] = at
        accounts[account] = entry
        return withAccounts(stored, accounts, keeping: account, inventoryAt: nil)
    }
    static func storedAccounts(_ stored: [String: Any]) -> [String: [String: Any]] {
        (stored["accounts"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }
    static func withAccounts(_ stored: [String: Any], _ accounts: [String: [String: Any]], keeping: String,
                             inventoryAt: String?) -> [String: Any] {
        var accounts = accounts
        // The least recently checked records go first; the account just written always stays.
        func time(_ entry: [String: Any]) -> String {
            max(entry["checked_at"] as? String ?? "", entry["lineup_checked_at"] as? String ?? "")
        }
        while accounts.count > maximumStatusAccounts,
              let oldest = accounts.filter({ $0.key != keeping }).min(by: { (time($0.value), $0.key) < (time($1.value), $1.key) })?.key {
            accounts[oldest] = nil
        }
        var status = stored
        for legacy in ["inventory_ran", "lineup", "lineup_checked_at"] { status[legacy] = nil }
        status["accounts"] = accounts
        var notes: [String] = []
        for key in accounts.keys.sorted() {
            for line in accounts[key]?["diagnostics"] as? [String] ?? [] where !notes.contains(line) { notes.append(line) }
        }
        status["inventory_diagnostics"] = Array(notes.prefix(16))
        if let inventoryAt { status["inventory_checked_at"] = inventoryAt }
        return fitted(status, keeping: keeping)
    }

    // MARK: Stage 8a H — status.json stays within the 6a reader's 64 KiB

    /// Stage 8a H: the largest status.json this build writes: 60 KiB, 4 KiB
    /// under the 64 KiB the 6a build (8563580b) reads; every later reader
    /// reads more (`ClaudeStatusFile.readLimit`).
    public static let maximumStatusBytes = 61_440
    /// Stage 8a H: one stored diagnostic line (an account's `diagnostics`,
    /// the measurement's `diagnostics`) adds at most this many bytes to
    /// status.json, measured as written (JSON escaping included); a longer
    /// line is cut and ends in "…". Real lines are about 260 bytes.
    public static let maximumNoteBytes = 512
    /// The bytes `value` takes inside status.json (sorted keys, as the writer writes it).
    static func writtenBytes(_ value: Any) -> Int {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]).count) ?? .max
    }
    /// `text` within `limit` bytes as written inside status.json (a JSON
    /// string: escaping included); unchanged when it already is, else cut
    /// and ended with "…".
    static func boundedText(_ text: String, limit: Int) -> String {
        func bytes(_ text: String) -> Int { writtenBytes(text) - 2 }   // without the two quotes
        guard bytes(text) > limit else { return text }
        // A character is at least one byte as written, so at most `limit` characters can stay; then
        // characters are dropped from the end (a sixth of the excess at a time: an escaped byte takes up
        // to six) until the text and its mark fit.
        var kept = text.prefix(limit)
        while !kept.isEmpty {
            let excess = bytes(String(kept) + "…") - limit
            guard excess > 0 else { break }
            kept = kept.dropLast(max(1, excess / 6))
        }
        return String(kept) + "…"
    }
    /// A diagnostic line within `maximumNoteBytes` as written; unchanged when it already is.
    public static func boundedNote(_ line: String) -> String { boundedText(line, limit: maximumNoteBytes) }
    /// A stored lineup report without its verbatim values (`disabled`,
    /// `unavailable`), their number added to `omitted`; nil when it has none.
    static func withoutVerbatim(_ report: [String: Any]) -> [String: Any]? {
        let left = (report["disabled"] as? [Any])?.count ?? (report["disabled"] == nil ? 0 : 1)
        let total = left + (report["unavailable"] == nil ? 0 : 1)
        guard total > 0 else { return nil }
        var report = report
        report["disabled"] = nil; report["unavailable"] = nil
        report["omitted"] = (report["omitted"] as? Int ?? 0) + total
        return report
    }
    /// Stage 8a H (the backstop): `status` within `limit` bytes as written,
    /// unchanged when it already fits. Otherwise content is left out in this
    /// order, measured again after each step, until it fits:
    ///  0. every stored diagnostic line is cut to `maximumNoteBytes` (a file
    ///     an earlier build wrote may hold longer ones);
    ///  1. the verbatim values of the other accounts' lineup reports, the
    ///     least recently checked account first (`omitted` counts them);
    ///  2. those of `keeping`'s reports (the account being written);
    ///  3. the other accounts' `lineup` and `lineup_checked_at`, in that order;
    ///  4. the other accounts' whole records, in that order
    ///     (`inventory_diagnostics` then holds the remaining records' notes);
    ///  5. `keeping`'s `lineup`.
    /// Never left out: the measurement (`schema`, `checked_at`, `mode`,
    /// `primary`, `secondaries`, `diagnostics`, `repair`), the 6a reader's
    /// keys (`inventory_diagnostics` as strings, `inventory_checked_at`) and
    /// `keeping`'s `ran`, `diagnostics` and `checked_at`. With bounded notes
    /// that remainder is far below the limit, so step 5 ends within it. A
    /// pure transform: no I/O, so the S6-L25/S6-L43 locked write is unchanged.
    public static func fitted(_ status: [String: Any], keeping: String?, limit: Int = maximumStatusBytes) -> [String: Any] {
        guard writtenBytes(status) > limit else { return status }
        var status = status
        var accounts = storedAccounts(status)
        func time(_ entry: [String: Any]) -> String {
            max(entry["checked_at"] as? String ?? "", entry["lineup_checked_at"] as? String ?? "")
        }
        func notes(_ value: Any?) -> [String]? { (value as? [String]).map { $0.map(boundedNote) } }
        func fits() -> Bool {
            if status["accounts"] != nil || !accounts.isEmpty { status["accounts"] = accounts }
            return writtenBytes(status) <= limit
        }
        // 0. Notes an earlier build stored at any length.
        for key in ["diagnostics", "inventory_diagnostics"] { if let cut = notes(status[key]) { status[key] = cut } }
        for id in accounts.keys { if let cut = notes(accounts[id]?["diagnostics"]) { accounts[id]?["diagnostics"] = cut } }
        if fits() { return status }
        let others = accounts.keys.filter { $0 != keeping }.sorted { (time(accounts[$0] ?? [:]), $0) < (time(accounts[$1] ?? [:]), $1) }
        func leaveOutVerbatim(_ id: String) -> Bool {
            guard var lineup = accounts[id]?["lineup"] as? [String: Any] else { return false }
            var changed = false
            for version in lineup.keys {
                if let report = lineup[version] as? [String: Any], let bare = withoutVerbatim(report) { lineup[version] = bare; changed = true }
            }
            if changed { accounts[id]?["lineup"] = lineup }
            return changed
        }
        // 1, 2. Verbatim values: the other accounts' first, then the written account's.
        for id in others + (keeping.map { [$0] } ?? []) where leaveOutVerbatim(id) { if fits() { return status } }
        // 3. The other accounts' lineup reports.
        for id in others where accounts[id]?["lineup"] != nil || accounts[id]?["lineup_checked_at"] != nil {
            accounts[id]?["lineup"] = nil; accounts[id]?["lineup_checked_at"] = nil
            if fits() { return status }
        }
        // 4. The other accounts' records; the 6a reader's notes follow the remaining records (withAccounts' rule).
        for id in others {
            accounts[id] = nil
            var remaining: [String] = []
            for key in accounts.keys.sorted() {
                for line in accounts[key]?["diagnostics"] as? [String] ?? [] where !remaining.contains(line) { remaining.append(line) }
            }
            status["inventory_diagnostics"] = Array(remaining.prefix(16))
            if fits() { return status }
        }
        // 5. The written account's lineup reports.
        if let keeping, accounts[keeping]?["lineup"] != nil { accounts[keeping]?["lineup"] = nil }
        _ = fits()
        return status
    }
    /// S6-L25: each account's last inventory, for `os1 doctor`: its label
    /// (when known) and id, its check time, what it ran ("ran nothing" for
    /// an inventory that ran no binary), and its own notes. Sorted by id.
    public static func inventoryAccountLines(_ status: [String: Any]?, labels: [String: String] = [:]) -> [String] {
        guard let status else { return [] }
        let accounts = storedAccounts(status)
        return accounts.keys.sorted().map { key in
            let entry = accounts[key] ?? [:]
            let name = labels[key].map { "\($0) (\(key.prefix(8)))" } ?? String(key.prefix(8))
            let when = (entry["checked_at"] as? String).map { " at \($0)" } ?? ""
            let ran: String
            if let lines = entry["ran"] as? [String] {
                ran = lines.isEmpty ? "ran nothing" : "ran " + lines.joined(separator: " + ")
            } else { ran = "no inventory recorded" }
            let notes = entry["diagnostics"] as? [String] ?? []
            return "account \(name)\(when): \(ran)" + (notes.isEmpty ? "" : " — notes: " + notes.joined(separator: "; "))
        }
    }
    /// The owner-facing report for `os1 doctor`: the measured pins (or that
    /// the base lookup runs, without a pins file), every note of the
    /// measurement, S6-L17's repair while Claude is not run, and (S6-L25)
    /// one line per account: what its last inventory actually ran, when,
    /// and its own notes. S6-L23: a verification with no result yet is
    /// reported as still running, never as unverified pins.
    public static func doctorLine(_ resolution: Resolution, status: [String: Any]?, labels: [String: String] = [:]) -> String {
        guard resolution.pinsConfigured else { return "Claude CLI: base lookup (no pins file)" }
        let notes = resolution.diagnostics.joined(separator: "; ")
        let head: String
        if let primary = resolution.primary {
            // S6-L33 (M-1): a failed secondary names its repair; Claude still runs.
            head = "Claude CLI: pinned \(primary.version) (primary)" + resolution.secondaries.map { " + \($0.version)" }.joined() +
                (notes.isEmpty ? "" : " — \(notes)") + (repair(resolution).map { " — repair: \($0)" } ?? "")
        } else if resolution.verificationPending {
            head = "Claude CLI: pin verification still running — Claude is not run by this check (retried next build)" +
                (notes.isEmpty ? "" : " — \(notes)")
        } else {
            head = "Claude CLI: pins NOT verified — Claude is not run (never the base lookup)" + (notes.isEmpty ? "" : " — \(notes)") +
                (repair(resolution).map { " — repair: \($0)" } ?? "")
        }
        return ([head] + inventoryAccountLines(status, labels: labels).map { "  " + $0 }).joined(separator: "\n")
    }

    /// `[...]` (a context suffix such as `[1m]`) removed: the id compared with pins.
    public static func baseID(_ id: String) -> String {
        guard id.hasSuffix("]"), let open = id.lastIndex(of: "["), open > id.startIndex else { return id }
        return String(id[..<open])
    }
    static let families = ["fable", "sonnet", "opus", "haiku"]

    // MARK: Stage 6b (STAGE6-PLAN S6-5, F6-C0 Path 1): the legacy lineup

    /// The S6-5 `modelPicker` lineup, in its order (Haiku 4.5 last). It never
    /// holds a pool reference or a declared successor (claude-fable-5-1,
    /// claude-fable-5-2), so R9 keeps the meaning decisions 17a and 23 gave it.
    public static let lineupIDs = ["claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7",
                                   "claude-opus-4-6", "claude-sonnet-5", "claude-sonnet-4-6", "claude-haiku-4-5-20251001"]
    /// Byte for byte the S6-5 `--settings` string (the F6-C0 probes'). The
    /// CLI reads `modelPicker` "from managed settings, `--settings`, and user
    /// settings" (settings-reference, v2.1.242+) and adds its options after
    /// the built-in lineup, each only when no existing row covers its id. A
    /// flag, not a file: no owner or account file is written.
    public static let lineupSettings = #"{"modelPicker":{"options":[{"model":"claude-fable-5"},{"model":"claude-opus-5"},{"model":"claude-opus-4-8"},{"model":"claude-opus-4-7"},{"model":"claude-opus-4-6"},{"model":"claude-sonnet-5"},{"model":"claude-sonnet-4-6"},{"model":"claude-haiku-4-5-20251001"}]}}"#
    /// What the inventory probe appends to its argv (`ModelAvailability`).
    public static let lineupArguments = ["--settings", lineupSettings]
    /// `ClaudeNativeRow.listedBy` of a lineup row.
    public static let listedByLineup = "lineup"

    /// The raw rows of one probe that are lineup rows: the row's `value` is a
    /// lineup id and no other row of the same probe (a built-in row) covers
    /// that id, by its value or its resolved id (`[...]` suffix removed). The
    /// CLI never lists a lineup row a built-in row covers (F6-C0
    /// static-gates.md step 4: on 2.1.290 the built-in `haiku` row resolves to
    /// claude-haiku-4-5-20251001, so that id gets no row of its own).
    public static func lineupRowIndices(_ rows: [[String: Any]]) -> Set<Int> {
        func names(_ row: [String: Any]) -> [String] {
            [row["value"] as? String, row["resolvedModel"] as? String].compactMap { $0 }.map(baseID)
        }
        var lineup = Set<Int>()
        for (index, row) in rows.enumerated() {
            guard let value = row["value"] as? String, lineupIDs.contains(value) else { continue }
            let covered = rows.indices.contains { other in other != index && names(rows[other]).contains(value) }
            if !covered { lineup.insert(index) }
        }
        return lineup
    }

    /// Stage 6b (S6-5): what one binary's inventory said about the lineup,
    /// for `cli/claude/status.json` (`ClaudeCLIHost.recordLineup`): each
    /// lineup id with a lineup row of its own, covered by a built-in row, or
    /// missing (not listed: an entitlement deny, an `absent` or a `disabled`
    /// model drops a row silently, never as an error), and any `disabled` or
    /// `unavailable` key recorded verbatim (bounded).
    public struct LineupReport: Equatable, Sendable {
        public var lineupRows: [String]
        public var coveredByBuiltIn: [String]
        public var missing: [String]
        /// One entry per row that carries a `disabled` key: its value and the key's JSON, verbatim.
        public var disabled: [String]
        /// The response's `unavailable` key as JSON, verbatim; nil when absent.
        public var unavailable: String?
        /// Stage 8a H: how many verbatim values (`disabled` entries, the
        /// `unavailable` key) were left out at the report's bound.
        public var omitted: Int
        public init(lineupRows: [String], coveredByBuiltIn: [String], missing: [String], disabled: [String], unavailable: String?,
                    omitted: Int = 0) {
            self.lineupRows = lineupRows; self.coveredByBuiltIn = coveredByBuiltIn; self.missing = missing
            self.disabled = disabled; self.unavailable = unavailable; self.omitted = omitted
        }
        /// Stage 8a H (the critic's finding under S6-L25): one binary's report
        /// adds at most 1 KiB to status.json, measured on its own JSON as
        /// written (sorted keys, escaping included). 8 accounts x 2 binaries
        /// x 36 KiB was possible, above the 64 KiB the 6a build reads.
        public static let maximumJSONBytes = 1_024
        /// The listed lineup ids, in lineup order.
        public var listed: [String] { lineupIDs.filter { lineupRows.contains($0) || coveredByBuiltIn.contains($0) } }
        private var unboundedJSON: [String: Any] {
            var value: [String: Any] = ["listed": listed, "lineup_rows": lineupRows, "covered_by_builtin": coveredByBuiltIn,
                                        "missing": missing]
            if !disabled.isEmpty { value["disabled"] = disabled }
            if let unavailable { value["unavailable"] = unavailable }
            if omitted > 0 { value["omitted"] = omitted }
            return value
        }
        /// Stage 8a H: this report within `maximumJSONBytes`. Verbatim values
        /// are left out from the end of `disabled` (built-in rows' entries are
        /// last, so they go first, then the lineup rows' entries, last first),
        /// then `unavailable`; `omitted` counts them. The four id lists (R9's
        /// and the owner's facts, at most the eight lineup ids) always stay.
        public func bounded() -> LineupReport {
            var report = self
            while ClaudeCLI.writtenBytes(report.unboundedJSON) > Self.maximumJSONBytes {
                if !report.disabled.isEmpty { report.disabled.removeLast() }
                else if report.unavailable != nil { report.unavailable = nil }
                else { break }
                report.omitted += 1
            }
            return report
        }
        /// What status.json stores: always within the bound.
        public var json: [String: Any] { bounded().unboundedJSON }
        /// The inventory diagnostic lines (stderr, `os1 doctor`), only when
        /// something is not listed or carries a flag; empty otherwise.
        public func diagnostics(version: String) -> [String] {
            var lines: [String] = []
            if !missing.isEmpty { lines.append("claude cli: \(version) lineup: not listed: \(missing.joined(separator: ", "))") }
            if !disabled.isEmpty || unavailable != nil || omitted > 0 {
                lines.append("claude cli: \(version) lineup: disabled/unavailable keys recorded verbatim in status.json" +
                             (omitted > 0 ? " (\(omitted) left out at its 1 KiB bound)" : ""))
            }
            return lines
        }
    }
    /// The verbatim JSON of one value, at most `limit` bytes as written
    /// inside status.json (stage 8a H: the JSON text is escaped again there,
    /// so the bound counts what the file holds); nil when it cannot be written.
    static func verbatim(_ value: Any, limit: Int) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return boundedText(text, limit: limit)
    }
    public static func lineupReport(rows: [[String: Any]], body: [String: Any]) -> LineupReport {
        let lineup = lineupRowIndices(rows)
        // A disabled lineup row is not listed (not offered); its key is recorded below.
        let lineupValues = lineup.sorted().filter { rows[$0]["disabled"] as? Bool != true }.compactMap { rows[$0]["value"] as? String }
        let builtIn = rows.indices.filter { !lineup.contains($0) }.map { rows[$0] }
        let builtInNames = Set(builtIn.flatMap { [$0["value"] as? String, $0["resolvedModel"] as? String].compactMap { $0 }.map(baseID) })
        let lineupRows = lineupIDs.filter(lineupValues.contains)
        let covered = lineupIDs.filter { !lineupRows.contains($0) && builtInNames.contains($0) }
        let missing = lineupIDs.filter { !lineupRows.contains($0) && !covered.contains($0) }
        // Stage 8a H: the lineup rows' entries first (they are kept longest at the report's bound), the
        // built-in rows' after; one value is at most 256 bytes as written (`unavailable` 512; they were
        // 2,048 and 4,096 before escaping), so no single value fills the 1 KiB a report may add to
        // status.json. Entries past the sixteenth count as left out.
        let disabled = (lineup.sorted() + rows.indices.filter { !lineup.contains($0) }).compactMap { index -> String? in
            guard let flag = rows[index]["disabled"] else { return nil }
            return verbatim(["value": rows[index]["value"] ?? NSNull(), "disabled": flag], limit: 256)
        }
        return LineupReport(lineupRows: lineupRows, coveredByBuiltIn: covered, missing: missing,
                            disabled: Array(disabled.prefix(16)), unavailable: body["unavailable"].flatMap { verbatim($0, limit: 512) },
                            omitted: max(0, disabled.count - 16)).bounded()
    }

    /// Fix F13 (LEAD-DECISION-3B decision 23): the ids one binary's native
    /// inventory lists, before every parse rule, alias guard, union or
    /// minimum-version filter: each row's `value` and `resolvedModel` that
    /// is a full `claude-` id. Nil (unknown, never "delisted") when a row
    /// could name any model: an alias (a family word, `default` or any other
    /// value that is not a `claude-` id) without a `claude-` resolved id.
    /// `RoutingLaw.delisted` judges R9 on the verified primary pin's list only.
    /// Stage 6b (S6-5): built-in rows only. A lineup row
    /// (`lineupRowIndices`) is never read: R9 judges the CLI's own lineup.
    public static func listedIDs(_ rows: [[String: Any]]) -> [String]? {
        var ids: [String] = []
        let lineup = lineupRowIndices(rows)
        for (index, row) in rows.enumerated() where !lineup.contains(index) {
            let named = [row["value"] as? String, row["resolvedModel"] as? String].compactMap { $0 }.filter { $0.hasPrefix("claude-") }
            guard !named.isEmpty else { return nil }
            for id in named where !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// The native inventory rows, alias guard applied (decision 14, B1): a
    /// family word names a row only when the row's base resolved id is that
    /// family's pin. A native row whose resolved id differs from the pin is
    /// known only by its own ids (its value when that is not a family word,
    /// its resolved id and that id's base). Otherwise identical to the base
    /// build's `claudeRows` (same order, same efforts rules).
    /// Stage 6b (S6-5 Path 1): a lineup row (`lineupRowIndices`) is kept with
    /// its own efforts (Opus 4.6 and Sonnet 4.6: low, medium, high, max),
    /// marked `listedBy` lineup, and known only by its own id: it never takes a
    /// family word (the alias pins name built-in rows only). Built-in rows are
    /// exactly as before.
    public static func rows(_ rows: [[String: Any]], binary: Binary?, isSafe: (String) -> Bool) -> [ClaudeNativeRow] {
        var result: [ClaudeNativeRow] = []
        let lineup = lineupRowIndices(rows)
        for (index, row) in rows.enumerated() {
            let lineupRow = lineup.contains(index)
            // A lineup row the CLI marks disabled is not offered (print mode
            // drops such rows today; `lineupReport` records the key verbatim).
            if lineupRow, row["disabled"] as? Bool == true { continue }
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
            let alias = lineupRow ? nil : families.first { family in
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
                    result.append(ClaudeNativeRow(model: model, invocation: value, efforts: efforts, resolvedModel: resolved, binary: binary,
                                                  listedBy: lineupRow ? listedByLineup : nil))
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
    /// the primary's rows; a secondary list that is nil (its probe failed)
    /// adds nothing. The host never passes a nil primary: a failed primary
    /// probe fails the whole inventory, as the base build's single probe did
    /// (nil is only read as "no primary rows"). The host uses `served`, which
    /// is this rule plus the minimum CLI version per model (fix F11).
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

    /// Fix F11 (code.claude.com/docs/en/model-config.md, fetched 2026-11-17:
    /// "Fable 5.2 requires Claude Code v2.1.321 or later, and Fable 5.1
    /// requires v2.1.257 or later"): the minimum CLI version per base resolved
    /// id; no entry = no minimum. A binary below a model's minimum never
    /// serves that model.
    public static let minimumCLIVersion: [String: String] = ["claude-fable-5-2": "2.1.321", "claude-fable-5-1": "2.1.257"]
    /// Numeric dotted comparison (`2.1.321` >= `2.1.290`); false for a malformed version.
    public static func versionAtLeast(_ version: String, _ minimum: String) -> Bool {
        let parse: (String) -> [Int]? = { text in
            let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return parts.isEmpty || parts.contains(nil) || parts.contains(where: { $0! < 0 }) ? nil : parts.map { $0! }
        }
        guard let have = parse(version), let need = parse(minimum) else { return false }
        for index in 0..<max(have.count, need.count) {
            let a = index < have.count ? have[index] : 0, b = index < need.count ? need[index] : 0
            if a != b { return a > b }
        }
        return true
    }
    /// Whether a binary of `version` may serve the row's model. An unknown
    /// version (nil: the base lookup's could not be read) keeps the base
    /// build's behaviour (served).
    public static func mayServe(_ row: ClaudeNativeRow, version: String?) -> Bool {
        guard let minimum = minimumCLIVersion[baseID(row.resolvedModel ?? row.model)], let version else { return true }
        return versionAtLeast(version, minimum)
    }
    /// B3 + fix F11: the rows OS-1 may dispatch from the pinned binaries. The
    /// primary keeps every row it lists and may serve; a model the primary
    /// lists but may not serve (below its minimum, e.g. a server-pushed Fable
    /// 5.2 under 2.1.290) takes its rows from the newest secondary that lists
    /// it and meets the minimum (that binary's own efforts and invocation),
    /// else it is dropped; a secondary otherwise adds only models the primary
    /// does not list (B3), each only where it meets its minimum. Every moved or
    /// dropped model is a diagnostic. On OS-1's own lists today nothing moves
    /// or drops: the result is exactly `union`.
    /// Stage 6b (S6-5 Path 1): the built-in rows are served exactly as before
    /// (`servedBuiltIn`), and every lineup row follows them, after every
    /// built-in row of every binary, so no existing row's rank or order moves.
    /// Lineup rows unite by the same rule: the primary's first, then a
    /// secondary's only for a base id nothing before it lists.
    public static func served(primary: [ClaudeNativeRow], secondaries: [[ClaudeNativeRow]?]) -> (rows: [ClaudeNativeRow], diagnostics: [String]) {
        func base(_ row: ClaudeNativeRow) -> String { baseID(row.resolvedModel ?? row.model) }
        // B3 (the primary keeps every row it lists): a secondary's built-in row
        // never serves a model the primary lists through its lineup.
        let primaryLineup = Set(primary.filter { $0.listedBy == listedByLineup }.map(base))
        let builtIn = servedBuiltIn(primary: primary.filter { $0.listedBy == nil },
            secondaries: secondaries.map { $0?.filter { $0.listedBy == nil && !primaryLineup.contains(base($0)) } })
        return (appendingLineup(builtIn.rows, from: [primary] + secondaries.compactMap { $0 }), builtIn.diagnostics)
    }
    /// The lineup rows of `sources` (in order) after `rows`: each only when no
    /// row so far lists its base id or its name, and only where its binary
    /// may serve it (F11; no lineup id has a minimum today).
    static func appendingLineup(_ rows: [ClaudeNativeRow], from sources: [[ClaudeNativeRow]]) -> [ClaudeNativeRow] {
        func base(_ row: ClaudeNativeRow) -> String { baseID(row.resolvedModel ?? row.model) }
        var result = rows
        for source in sources {
            let listed = Set(result.map(base))
            for row in source where row.listedBy == listedByLineup && !listed.contains(base(row)) &&
                mayServe(row, version: row.binary?.version) && !result.contains(where: { $0.model == row.model }) {
                result.append(row)
            }
        }
        return result
    }
    static func servedBuiltIn(primary: [ClaudeNativeRow], secondaries: [[ClaudeNativeRow]?]) -> (rows: [ClaudeNativeRow], diagnostics: [String]) {
        func base(_ row: ClaudeNativeRow) -> String { baseID(row.resolvedModel ?? row.model) }
        func may(_ row: ClaudeNativeRow) -> Bool { mayServe(row, version: row.binary?.version) }
        var result = primary.filter(may), diagnostics: [String] = [], unserved: [String] = []
        for row in primary where !may(row) && !unserved.contains(base(row)) { unserved.append(base(row)) }
        let primaryBase = Set(primary.map(base)), primaryVersion = primary.first?.binary?.version ?? "the primary"
        let newestFirst = secondaries.compactMap { $0 }.filter { !$0.isEmpty }.sorted {
            versionAtLeast($0[0].binary?.version ?? "0", $1[0].binary?.version ?? "0") && $0[0].binary?.version != $1[0].binary?.version }
        for model in unserved {
            let minimum = minimumCLIVersion[model] ?? "?"
            if let source = newestFirst.first(where: { $0.contains { base($0) == model && may($0) } }) {
                for row in source where base(row) == model && may(row) && !result.contains(where: { $0.model == row.model }) { result.append(row) }
                diagnostics.append("claude cli: \(model) needs Claude Code \(minimum) or later; \(primaryVersion) lists it, served by \(source[0].binary?.version ?? "?")")
            } else {
                diagnostics.append("claude cli: \(model) needs Claude Code \(minimum) or later; \(primaryVersion) lists it and no pinned binary qualifies: dropped")
            }
        }
        var droppedBelow: [String] = []
        for rows in secondaries {
            for row in rows ?? [] where !primaryBase.contains(base(row)) && !result.contains(where: { $0.model == row.model }) {
                if may(row) { result.append(row) }
                else if !droppedBelow.contains(base(row)) {
                    droppedBelow.append(base(row))
                    diagnostics.append("claude cli: \(base(row)) needs Claude Code \(minimumCLIVersion[base(row)] ?? "?") or later; \(row.binary?.version ?? "?") is older: dropped")
                }
            }
        }
        return (result, diagnostics)
    }
    /// Fix F11 in fallback mode (no pins): the base lookup's rows its found
    /// binary may serve, by that binary's version (cached as in F7); unknown
    /// version: every row, as the base build.
    public static func served(lookup unordered: [ClaudeNativeRow], version: String?) -> (rows: [ClaudeNativeRow], diagnostics: [String]) {
        // Stage 6b: lineup rows after every built-in row (the CLI already lists them last).
        let rows = unordered.filter { $0.listedBy == nil } + unordered.filter { $0.listedBy != nil }
        var dropped: [String] = []
        for row in rows where !mayServe(row, version: version) && !dropped.contains(baseID(row.resolvedModel ?? row.model)) {
            dropped.append(baseID(row.resolvedModel ?? row.model))
        }
        return (rows.filter { mayServe($0, version: version) }, dropped.map {
            "claude cli: \($0) needs Claude Code \(minimumCLIVersion[$0] ?? "?") or later; the found binary is \(version ?? "?"): dropped" })
    }

    /// B4: whether a native session may be resumed by the row's binary. A
    /// session with no record predates pinned binaries and ran on the base
    /// lookup, which today is the same CLI as the primary (2.1.290). Fix F7: a
    /// row of the base lookup (no pins) resumes a recorded session only when
    /// the session's CLI version is the lookup's current version
    /// (`lookupVersion`, nil = unknown: resumed, as before); a session the
    /// base lookup recorded resumes on a pinned binary of the same version.
    /// Fix G5 (REVIEW-FIX1 N3): the base lookup's binary one dispatch needs,
    /// read at most once: for the resume decision on the early row and for
    /// the dispatched (re-read) row whenever that row has no pinned binary.
    public struct DispatchLookup {
        private let read: () -> Binary?
        private var value: Binary??
        public init(read: @escaping () -> Binary?) { self.read = read }
        /// The lookup binary for a row of `binary` (nil: a base-lookup row); nil for a pinned row.
        public mutating func binary(forRow binary: Binary?) -> Binary? {
            guard binary == nil else { return nil }
            if value == nil { value = .some(read()) }
            return value ?? nil
        }
    }

    public static func mayResume(sessionBinary: Binary?, rowBinary: Binary?, lookupVersion: String? = nil) -> Bool {
        guard let rowBinary else {
            guard let sessionBinary, let lookupVersion else { return true }
            return sessionBinary.version == lookupVersion
        }
        guard let sessionBinary else { return rowBinary.primary }
        if sessionBinary.lookup == true { return sessionBinary.version == rowBinary.version }
        return sessionBinary.sameBinary(rowBinary)
    }

    /// Fix F1: an id a record may carry (Core `ledgerCliIdentity`): 1-128 of
    /// [A-Za-z0-9._:-], starting alphanumeric. Checked per scalar, by ASCII
    /// range: an alphabet literal is a 62-character high-entropy string that
    /// the release artifact scan rightly refuses in the binaries.
    public static func isRecordableModelID(_ id: String) -> Bool {
        func alphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) || (0x30...0x39).contains(scalar.value)
        }
        guard let first = id.unicodeScalars.first, alphanumeric(first), id.unicodeScalars.count <= 128 else { return false }
        return id.unicodeScalars.allSatisfy { alphanumeric($0) || $0 == "." || $0 == "_" || $0 == ":" || $0 == "-" }
    }
    /// At most this many reported ids are recorded (Core's bound).
    public static let maximumReportedModels = 8
    /// B5 (record-only): the model ids the result reports (`modelUsage`
    /// keys, `[...]` suffix removed), or nil when absent or empty (unknown).
    /// Fix F1: only recordable ids; none recordable = unknown.
    public static func reportedModels(_ object: [String: Any]) -> [String]? {
        guard let usage = object["modelUsage"] as? [String: Any], !usage.isEmpty else { return nil }
        let ids = Array(Set(usage.keys.map(baseID).filter(isRecordableModelID))).sorted()
        return ids.isEmpty ? nil : ids
    }
    /// Fix F1: the reported ids a record carries: at most 8, sorted, the
    /// requested base id kept when it was reported (so the record agrees with
    /// `model_substituted`, which is computed over every reported id).
    public static func boundedReported(_ reported: [String]?, requested: String) -> [String]? {
        guard let reported else { return nil }
        let ids = Array(Set(reported.filter(isRecordableModelID))).sorted()
        guard ids.count > maximumReportedModels else { return ids }
        let want = baseID(requested), others = ids.filter { $0 != want }
        return ((ids.contains(want) ? [want] : []) + others.prefix(ids.contains(want) ? maximumReportedModels - 1 : maximumReportedModels)).sorted()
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
    /// Fix F1: an id that is not recordable is left out (the receipt keeps its
    /// bound whatever the CLI lists), reported ids are bounded.
    public static func identityRecord(binary: Binary?, requested: String, reported: [String]?) -> [String: Any] {
        let want = baseID(requested)
        var record: [String: Any] = ["claude_cli_version": binary?.version ?? "unpinned",
                                     "claude_cli_sha256": binary?.sha256 ?? NSNull(),
                                     "reported_models": boundedReported(reported, requested: want).map { $0 as Any } ?? "unknown"]
        if isRecordableModelID(want) { record["requested_model"] = want }
        if let substituted = modelSubstituted(requested: want, reported: reported?.filter(isRecordableModelID)) {
            record["model_substituted"] = substituted
        }
        return record
    }
}

/// Process-local, short-lived: the native Claude inventory probed for this
/// run. Never persisted, never shared across runs; an entry is used only for
/// its own workspace. Release 3c fix G6 (REVIEW-FIX1 N4): one entry per
/// workspace (at most `maximumEntries`, the oldest dropped), so the dispatch's
/// probe in its execution workspace no longer evicts the run's own entry and
/// the escalation fallback finds the raw list under either key. Moved here
/// from the OS1 target so it is fixture-tested.
public final class ClaudeInventoryCache: @unchecked Sendable {
    public static let shared = ClaudeInventoryCache()
    /// Stage 5: two dispatch accounts x the run and execution workspaces fit.
    public static let maximumEntries = 8
    public init() {}
    private struct Entry { let at: Date; let models: [ClaudeNativeRow]; let primaryListed: [String]? }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:] // guarded by lock
    private var order: [String] = [] // guarded by lock; oldest first
    public func models(workspace: String, account: String? = nil, maxAge: TimeInterval, now: Date = Date()) -> [ClaudeNativeRow]? {
        fresh(workspace: Self.key(workspace, account), maxAge: maxAge, now: now)?.models
    }
    /// Stage 5: an entry of a non-active dispatch account is its own key, so
    /// one account's inventory never stands for another's; the active (or
    /// only) account keeps the plain workspace key.
    static func key(_ workspace: String, _ account: String?) -> String { account.map { workspace + "\u{0}" + $0 } ?? workspace }
    /// Fix F13 (decision 23): the same probe's verified primary pin's raw
    /// listed ids (`ClaudeCLI.listedIDs`), under the same freshness rule; nil
    /// without a verified primary or when its list is unknown.
    public func primaryListed(workspace: String, account: String? = nil, maxAge: TimeInterval, now: Date = Date()) -> [String]? {
        fresh(workspace: Self.key(workspace, account), maxAge: maxAge, now: now)?.primaryListed
    }
    /// Fix G6: the first of `workspaces` with a fresh entry gives the list (its nil included).
    public func primaryListed(workspaces: [String], account: String? = nil, maxAge: TimeInterval, now: Date = Date()) -> [String]? {
        for workspace in workspaces {
            if let entry = fresh(workspace: Self.key(workspace, account), maxAge: maxAge, now: now) { return entry.primaryListed }
        }
        return nil
    }
    private func fresh(workspace: String, maxAge: TimeInterval, now: Date) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[workspace], maxAge > 0,
              now.timeIntervalSince(entry.at) >= 0, now.timeIntervalSince(entry.at) <= maxAge else { return nil }
        return entry
    }
    public func store(_ models: [ClaudeNativeRow], workspace: String, account: String? = nil, at: Date = Date(),
                      primaryListed: [String]? = nil) {
        lock.lock(); defer { lock.unlock() }
        let workspace = Self.key(workspace, account)
        entries[workspace] = Entry(at: at, models: models, primaryListed: primaryListed)
        order.removeAll { $0 == workspace }; order.append(workspace)
        while order.count > Self.maximumEntries { entries[order.removeFirst()] = nil }
    }
    public func clear() { lock.lock(); entries = [:]; order = []; lock.unlock() }
}

/// Lead decision S6-L25 (release 6b fix round 2): the read-modify-write of
/// `cli/claude/status.json`, serialized. One lock per process (`shared`) plus
/// flock on status.json itself, so parallel probes and concurrent os1
/// processes never lose each other's records. Every write stays an atomic
/// replace (a reader never sees a partial file), so the lock is taken on the
/// file the path names and taken again if a writer replaced it meanwhile
/// (lock, then check that the locked file is still the one at the path).
/// A writer that keeps meeting a replaced file retries until `waitLimit`
/// (a fixed number of attempts starved under constant contention).
/// Lead decision S6-L43 (release 6b fix round 3): the whole lock wait is
/// bounded by `waitLimit`. The file lock is taken without blocking (flock
/// with LOCK_NB) and tried again after a short pause; a holder that keeps it
/// (a stopped or stuck process) never blocks a writer for longer. The wait
/// for this process's own lock counts against the same limit, so writers
/// queued in one process do not add their waits up. When the limit passes
/// (the lock still held, or the file still being replaced) that one update is
/// skipped with a diagnostic and `update` returns false; the next inventory
/// writes the file again.
public final class ClaudeStatusFile: @unchecked Sendable {
    public static let shared = ClaudeStatusFile()
    /// The largest file read back. The 6a build (8563580b) reads at most
    /// 64 KiB; since stage 8a H this build writes at most
    /// `ClaudeCLI.maximumStatusBytes` (60 KiB). The limit stays above that so
    /// that a larger file an earlier 6b build wrote is read and fitted by
    /// the next write instead of being discarded.
    public static let readLimit = 262_144
    private let lock = NSLock()
    public let waitLimit: TimeInterval
    /// S6-L43: the pause between two tries of a held file lock.
    public let retryPause: TimeInterval
    private let diagnostic: @Sendable (String) -> Void
    /// S6-L43: where a skipped update is reported (stderr, the catalog's
    /// private receipt, like every other `claude-cli:` diagnostic).
    public static let standardErrorDiagnostic: @Sendable (String) -> Void = { line in
        FileHandle.standardError.write(Data(("os1 claude-cli: " + line + "\n").utf8))
    }
    public init(waitLimit: TimeInterval = 10, retryPause: TimeInterval = 0.02,
                diagnostic: @escaping @Sendable (String) -> Void = ClaudeStatusFile.standardErrorDiagnostic) {
        self.waitLimit = waitLimit; self.retryPause = retryPause; self.diagnostic = diagnostic
    }
    /// S6-L43: the diagnostic of an update skipped at the wait limit.
    public static func skippedDiagnostic(_ why: String, waitLimit: TimeInterval) -> String {
        "status.json update skipped: " + why + " for " + String(format: "%g", waitLimit) +
            " s (nothing was written; the next inventory writes it again)"
    }

    /// Reads the stored object (empty when missing or unreadable), applies
    /// `transform` and writes its result (nil: nothing is written), all under
    /// the process lock and the file lock. False when the file could not be
    /// opened, locked or written, or (S6-L43) when the lock wait reached
    /// `waitLimit`: that update is skipped with a diagnostic.
    @discardableResult
    public func update(_ url: URL, _ transform: ([String: Any]) -> [String: Any]?) -> Bool {
        let deadline = Date().addingTimeInterval(waitLimit)
        // S6-L43: the wait for this process's own writers is part of the bound.
        guard lock.lock(before: deadline) else {
            diagnostic(Self.skippedDiagnostic("this process's other writers held the lock", waitLimit: waitLimit))
            return false
        }
        defer { lock.unlock() }
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var why = "another writer held the file lock"
        while Date() < deadline {
            let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return false }
            // S6-L43: never a blocking flock. A held lock is tried again after a
            // short pause, on a fresh descriptor (the file may have been replaced).
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                let held = errno == EWOULDBLOCK || errno == EINTR
                close(fd)
                guard held else { return false }
                why = "another writer held the file lock"
                Thread.sleep(forTimeInterval: max(0, min(retryPause, deadline.timeIntervalSinceNow)))
                continue
            }
            var locked = stat(), named = stat()
            guard fstat(fd, &locked) == 0, lstat(url.path, &named) == 0,
                  locked.st_dev == named.st_dev, locked.st_ino == named.st_ino else {
                // Another writer replaced the file while this one waited: lock the current file.
                flock(fd, LOCK_UN); close(fd)
                why = "the file kept being replaced"
                continue
            }
            defer { flock(fd, LOCK_UN); close(fd) }
            let stored = Self.read(fd).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            guard let next = transform(stored) else { return true }
            guard let data = try? JSONSerialization.data(withJSONObject: next, options: [.sortedKeys]) else { return false }
            let temporary = directory.appendingPathComponent(".status-\(UUID().uuidString).json")
            guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                return false
            }
            guard rename(temporary.path, url.path) == 0 else { try? FileManager.default.removeItem(at: temporary); return false }
            return true
        }
        // S6-L43: the wait limit passed. Skip this one update, visibly.
        diagnostic(Self.skippedDiagnostic(why, waitLimit: waitLimit))
        return false
    }
    /// The stored object, read without locking (doctor, the 6a reader's way).
    public func read(_ url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url), data.count <= Self.readLimit else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    private static func read(_ fd: Int32) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        guard lseek(fd, 0, SEEK_SET) == 0 else { return nil }
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { return data }
            data.append(buffer, count: count)
            if data.count > readLimit { return nil }
        }
    }
}
