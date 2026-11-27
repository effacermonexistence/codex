import Foundation
import OS1Context

/// Release 3c (IMPLEMENT-BRIEF-3C parts B and D). Pure fixtures: the three
/// saved unpaid `initialize` inventories (claude-cli-3c/os1-account and the
/// default-home one, model rows only), the saved weekly-limit refusal
/// (probe-a, envelope fields only) and Config/production.json's profiles.
/// No process, account, provider or network.
func runRelease3cClaudeCLIFixtures() throws {
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "Release3cClaudeCLIFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    func row(_ value: String, _ resolved: String, efforts: [String]?) -> [String: Any] {
        var row: [String: Any] = ["value": value, "resolvedModel": resolved]
        if let efforts { row["supportsEffort"] = true; row["supportedEffortLevels"] = efforts }
        else { row["supportsEffort"] = NSNull(); row["supportedEffortLevels"] = NSNull() }
        return row
    }
    let all = ["low", "medium", "high", "xhigh", "max"]
    let os1v290 = [row("default", "claude-opus-5-5", efforts: all), row("opus", "claude-opus-5-5", efforts: all),
                   row("claude-fable-5-1[1m]", "claude-fable-5-1", efforts: all), row("sonnet", "claude-sonnet-5-5", efforts: all),
                   row("haiku", "claude-haiku-4-5-20251001", efforts: nil)]
    let os1v325 = [row("default", "claude-opus-5-5", efforts: all), row("opus", "claude-opus-5-5", efforts: all),
                   row("claude-fable-5-2[1m]", "claude-fable-5-2", efforts: all), row("sonnet", "claude-sonnet-5-5", efforts: all),
                   row("haiku", "claude-haiku-5-5", efforts: all)]
    let defaultHome290 = [row("default", "claude-opus-5-5", efforts: all), row("opus", "claude-opus-5-5", efforts: all),
                          row("claude-fable-5-2[1m]", "claude-fable-5-2[1m]", efforts: all), row("sonnet", "claude-sonnet-5-5", efforts: all),
                          row("haiku", "claude-haiku-4-5-20251001", efforts: nil)]
    // Fix F6: exactly the production rule (ModelIdentifier.isSafe, the body of
    // main.swift's isSafeModelIdentifier): a `[1m]` value is not a name.
    let safe: (String) -> Bool = ModelIdentifier.isSafe
    let p290 = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let s325 = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                sha256: String(repeating: "b", count: 64), primary: false)

    // The base build's claudeRows at 6d5ca73f, verbatim except the type, as
    // the identity oracle for "no pins: row for row the base build".
    func baseRows(_ rows: [[String: Any]]) -> [(String, String, [String], String)] {
        var result: [(String, String, [String], String)] = []
        for row in rows {
            guard let value = row["value"] as? String, value != "default", value.count <= 128,
                  value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:\[\]-]*$"#, options: .regularExpression) != nil else { continue }
            let efforts: [String]
            if row["supportsEffort"] as? Bool == true {
                guard let raw = row["supportedEffortLevels"] as? [String] else { continue }
                efforts = raw.filter { ["low", "medium", "high", "xhigh", "max"].contains($0) }
                guard !efforts.isEmpty, Set(efforts).count == efforts.count else { continue }
            } else if ClaudeCLI.hasNoEffortControl(row) { efforts = ["none"] } else { continue }
            let resolved = row["resolvedModel"] as? String ?? value
            let alias = ["fable", "sonnet", "opus", "haiku"].first { family in
                value == family || value.hasPrefix(family + "[") || resolved.hasPrefix("claude-" + family + "-") }
            var names: [String] = []
            for name in [value, resolved] + (alias.map { [$0] } ?? []) where !names.contains(name) { names.append(name) }
            for model in names where safe(model) && !result.contains(where: { $0.0 == model }) {
                result.append((model, value, efforts, resolved))
            }
        }
        return result
    }
    func shape(_ rows: [ClaudeNativeRow]) -> [String] { rows.map { "\($0.model)|\($0.invocation)|\($0.efforts)|\($0.resolvedModel ?? "")" } }
    func shapeBase(_ rows: [(String, String, [String], String)]) -> [String] { rows.map { "\($0.0)|\($0.1)|\($0.2)|\($0.3)" } }

    // Production profiles: which (model, effort) the Claude pool can offer
    // (ModelAvailability.claudeCatalogs: a profile model with a native row at a mapped effort).
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let profiles = (config["execution_profiles"] as! [String: [String: Any]]).values.filter { $0["provider"] as? String == "claude" }
        .map { ($0["model"] as! String, $0["effort"] as! String) }
    func catalog(_ native: [ClaudeNativeRow]) -> [String] {
        Set(profiles.map(\.0)).sorted().compactMap { model -> String? in
            guard let row = native.first(where: { $0.model == model }) else { return nil }
            let mapped = Set(profiles.filter { $0.0 == model }.map(\.1))
            let efforts = row.efforts.filter { mapped.contains($0) }
            return efforts.isEmpty ? nil : "\(model)@\(efforts.joined(separator: ","))@\(row.binary?.version ?? "lookup")"
        }
    }

    // B1/B8 identity: no pins, the OS-1 2.1.290 inventory is row for row the base build's.
    let noPins = ClaudeCLI.rows(os1v290, binary: nil, isSafe: safe)
    try check(shape(noPins) == shapeBase(baseRows(os1v290)), "no pins: OS-1 2.1.290 rows differ from the base build")
    try check(shape(noPins) == ["opus|opus|\(all)|claude-opus-5-5", "claude-opus-5-5|opus|\(all)|claude-opus-5-5",
        "claude-fable-5-1|claude-fable-5-1[1m]|\(all)|claude-fable-5-1",
        "fable|claude-fable-5-1[1m]|\(all)|claude-fable-5-1", "sonnet|sonnet|\(all)|claude-sonnet-5-5",
        "claude-sonnet-5-5|sonnet|\(all)|claude-sonnet-5-5", "haiku|haiku|[\"none\"]|claude-haiku-4-5-20251001",
        "claude-haiku-4-5-20251001|haiku|[\"none\"]|claude-haiku-4-5-20251001"], "OS-1 2.1.290 rows")
    let baseCatalog = catalog(ClaudeCLI.rows(os1v290, binary: nil, isSafe: safe))
    try check(baseCatalog.count == 7 && !baseCatalog.contains { $0.hasPrefix("claude-fable-5-2") || $0.hasPrefix("claude-haiku-5-5") },
              "no pins: offered Claude models \(baseCatalog)")

    // B1: 2.1.325's `haiku` (Haiku 5.5) never takes the `haiku` alias; the default-home Fable 5.2 never takes `fable`.
    let v325 = ClaudeCLI.rows(os1v325, binary: s325, isSafe: safe)
    try check(!v325.contains { $0.model == "haiku" || $0.model == "fable" } && v325.contains { $0.model == "claude-haiku-5-5" && $0.invocation == "haiku" },
              "2.1.325 haiku/fable alias guard")
    let home = ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe)
    try check(!home.contains { $0.model == "fable" } && home.contains { $0.model == "claude-fable-5-2" && $0.invocation == "claude-fable-5-2[1m]" },
              "default home: no fable alias, claude-fable-5-2 by its id")
    let homeCatalog = catalog(home)
    try check(!homeCatalog.contains { $0.hasPrefix("fable@") || $0.hasPrefix("claude-fable-5-1@") } &&
              homeCatalog.contains { $0.hasPrefix("claude-fable-5-2@") } &&
              ModelTiers.table["claude-fable-5-2"] == nil, "default home: the reference has no row; Fable 5.2 untiered (named-only)")
    try check(ClaudeCLI.baseID("claude-fable-5-2[1m]") == "claude-fable-5-2" && ClaudeCLI.baseID("haiku") == "haiku", "baseID")

    // B3: union with the primary first; the secondary adds only Fable 5.2 and Haiku 5.5.
    let primaryRows = ClaudeCLI.rows(os1v290, binary: p290, isSafe: safe)
    let union = ClaudeCLI.union(primary: primaryRows, secondaries: [v325])
    try check(Array(union.prefix(primaryRows.count)) == primaryRows, "union keeps every primary row first")
    try check(Set(union.dropFirst(primaryRows.count).map(\.model)) == ["claude-fable-5-2", "claude-haiku-5-5"] &&
              union.dropFirst(primaryRows.count).allSatisfy { $0.binary == s325 }, "secondary adds only Fable 5.2 and Haiku 5.5")
    try check(union.first { $0.model == "claude-opus-5-5" }?.binary == p290 && union.first { $0.model == "sonnet" }?.binary == p290,
              "a model both list stays on the primary")
    let unionCatalog = catalog(union).filter { !$0.hasPrefix("claude-fable-5-2@") && !$0.hasPrefix("claude-haiku-5-5@") }
    try check(unionCatalog.map { $0.replacingOccurrences(of: "@2.1.290", with: "@lookup") } == baseCatalog,
              "union: the existing Claude offers are the base build's, on 2.1.290")
    try check(catalog(union).contains { $0.hasPrefix("claude-fable-5-2@") && $0.hasSuffix("@2.1.325") } &&
              catalog(union).contains { $0.hasPrefix("claude-haiku-5-5@") && $0.hasSuffix("@2.1.325") } &&
              ModelTiers.table["claude-haiku-5-5"] == nil, "new models only from 2.1.325, untiered")
    try check(ClaudeCLI.union(primary: primaryRows, secondaries: [nil]) == primaryRows, "a failed secondary probe drops only its rows")

    // B2/B8: pins file and verification (fix F4: path, hash, signature, then the version run).
    func pins(_ list: [ClaudeCLI.Pin]) -> Data { try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: list)) }
    let pin290 = ClaudeCLI.Pin(version: "2.1.290", path: p290.path, sha256: p290.sha256, teamID: "Q6L2SF6YDW", primary: true)
    let pin325 = ClaudeCLI.Pin(version: "2.1.325", path: s325.path, sha256: s325.sha256, teamID: "Q6L2SF6YDW", primary: false)
    var disk = [p290.path: (p290.sha256, "2.1.290", true), s325.path: (s325.sha256, "2.1.325", true)]
    var calls: [String] = [], backoff: [String: String] = [:]
    func measurer() -> ClaudeCLI.Measurer {
        let snapshot = disk
        var value = ClaudeCLI.Measurer(pathAllowed: { calls.append("path " + $0); return ClaudeCLI.pinPathInside($0, directory: "/pins") },
                                       sha256: { calls.append("sha " + $0); return snapshot[$0]?.0 },
                                       signatureVerified: { calls.append("sig " + $0); return snapshot[$0]?.2 ?? false },
                                       version: { calls.append("run " + $0); return snapshot[$0]?.1 })
        let skipped = backoff
        value.skip = { skipped[$0] }
        return value
    }
    let ok = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), pinsDirectory: "/pins", measure: measurer())
    try check(ok.primary == p290 && ok.secondaries == [s325] && ok.diagnostics.isEmpty, "both pins verify")
    try check(calls == ["path", "sha", "sig", "run"].map { $0 + " " + p290.path } + ["path", "sha", "sig", "run"].map { $0 + " " + s325.path },
              "F4: each pin is hashed and its signature checked before it is ever run: \(calls)")
    try check(ClaudeCLI.resolve(pinsData: nil, pinsDirectory: "/pins", measure: measurer()).fallback &&
              !ClaudeCLI.resolve(pinsData: nil, pinsDirectory: "/pins", measure: measurer()).pinsConfigured, "no pins file: base lookup")
    disk[s325.path] = (String(repeating: "c", count: 64), "2.1.325", true)
    calls = []
    let badSecondary = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), pinsDirectory: "/pins", measure: measurer())
    try check(badSecondary.primary == p290 && badSecondary.secondaries.isEmpty &&
              badSecondary.diagnostics.contains("claude pin 2.1.325: sha256 mismatch"), "secondary hash mismatch drops only it")
    try check(!calls.contains("run " + s325.path) && !calls.contains("sig " + s325.path), "F4: a file whose hash differs is never executed")
    disk[s325.path] = (s325.sha256, "2.1.325", false)
    calls = []
    let unsigned = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), pinsDirectory: "/pins", measure: measurer())
    try check(unsigned.secondaries.isEmpty && unsigned.diagnostics.contains("claude pin 2.1.325: signature or Team ID not verified") &&
              !calls.contains("run " + s325.path), "F4: a file that fails the anchored requirement is never executed")
    disk[s325.path] = (s325.sha256, "2.1.325", true)
    disk[p290.path] = nil
    let badPrimary = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), pinsDirectory: "/pins", measure: measurer())
    // Lead decision S6-L14 (release 6b) narrows B8: with a pins file, a failed primary means Claude is not run at all.
    try check(badPrimary.unavailable && !badPrimary.fallback && badPrimary.diagnostics.contains("claude pin 2.1.290: file missing"),
              "S6-L14: missing primary: Claude is not run (never the base lookup)")
    disk[p290.path] = (p290.sha256, "2.1.290", false)
    try check(ClaudeCLI.resolve(pinsData: pins([pin290]), pinsDirectory: "/pins", measure: measurer()).unavailable,
              "S6-L14: unsigned primary: Claude is not run (never the base lookup)")
    disk[p290.path] = (p290.sha256, "2.1.290", true)
    try check(ClaudeCLI.resolve(pinsData: Data("{".utf8), pinsDirectory: "/pins", measure: measurer()).unavailable &&
              ClaudeCLI.resolve(pinsData: pins([pin325]), pinsDirectory: "/pins", measure: measurer()).unavailable,
              "S6-L14: malformed / no primary: Claude is not run (never the base lookup)")
    // F4: a pin path must lie inside OS-1's cli/claude folder (lexically here; the host also resolves symlinks).
    try check(ClaudeCLI.pinPathInside("/pins/2.1.290/claude", directory: "/pins") &&
              ClaudeCLI.pinPathInside("/pins/2.1.325/claude.app/Contents/MacOS/claude", directory: "/pins/") &&
              !["/pins/../etc/claude", "/pins/2.1.290/..", "/pins/2.1.290/./claude", "/pins//claude", "/elsewhere/claude", "/pins",
                "/pinsx/claude", "pins/2.1.290/claude"].contains { ClaudeCLI.pinPathInside($0, directory: "/pins") },
              "F4: pin paths inside the pins folder only")
    let outside = ClaudeCLI.Pin(version: "2.1.290", path: "/Users/someone/.local/share/claude/versions/2.1.290", sha256: p290.sha256,
                                teamID: "Q6L2SF6YDW", primary: true)
    calls = []
    let escaped = ClaudeCLI.resolve(pinsData: pins([outside]), pinsDirectory: "/pins", measure: measurer())
    try check(escaped.unavailable && calls.isEmpty, "F4: a pins file naming a path outside the folder is malformed; nothing measured or run")
    // F3: a failure still in its retry backoff is not measured again (and never reused as a result).
    backoff[s325.path] = "sha256 mismatch; retried after 2026-11-18T03:31:00Z"
    calls = []
    let waiting = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), pinsDirectory: "/pins", measure: measurer())
    try check(waiting.primary == p290 && waiting.secondaries.isEmpty && !calls.contains { $0.hasSuffix(s325.path) } &&
              waiting.diagnostics.contains("claude pin 2.1.325: sha256 mismatch; retried after 2026-11-18T03:31:00Z"),
              "F3: a pin in its retry backoff is skipped with its reason")
    backoff = [:]

    // Fix G2-G4, G11 (REVIEW-FIX1 S2-S4, N1): ClaudePinVerifier, the state machine ClaudeCLIHost only wires.
    // In-memory files: stamp, sha256, signature, version; every hash, signature check and run is logged.
    let t0 = ISO8601DateFormatter().date(from: "2026-11-18T03:00:00Z")!
    var files: [String: (stamp: String, sha: String, signed: Bool, version: String)] = [
        p290.path: ("s290-1", p290.sha256, true, "2.1.290"), s325.path: ("s325-1", s325.sha256, true, "2.1.325")]
    var ioCalls: [String] = []
    func pinIO() -> ClaudePinVerifier.IO {
        ClaudePinVerifier.IO(stamp: { files[$0]?.stamp },
                             pathAllowed: { ClaudeCLI.pinPathInside($0, directory: "/pins") && files[$0] != nil },
                             sha256: { ioCalls.append("sha " + $0); return files[$0]?.sha },
                             signatureVerified: { ioCalls.append("sig " + $0); return files[$0]?.signed ?? false },
                             version: { ioCalls.append("run " + $0); return files[$0]?.version })
    }
    func measured(_ path: String) -> [String] { ["sha", "sig", "run"].map { $0 + " " + path } }
    let bothPins = pins([pin290, pin325])
    func verify(_ state: ClaudePinVerifier.State, at: Date, _ data: Data? = nil) -> ClaudePinVerifier.Measurement {
        ioCalls = []
        return ClaudePinVerifier.measure(pinsData: data ?? bothPins, pinsDirectory: "/pins", state: state, now: at, io: pinIO())
    }
    var pinState = ClaudePinVerifier.State()
    var measurement = verify(pinState, at: t0)
    try check(measurement.resolution.primary == p290 && measurement.resolution.secondaries == [s325] && measurement.validUntil == nil &&
              Set(measurement.state.verified.keys) == [p290.path, s325.path] && measurement.state.failed.isEmpty &&
              ioCalls == measured(p290.path) + measured(s325.path), "G2: both pins measured once each in F4 order, both recorded")
    pinState = measurement.state
    measurement = verify(pinState, at: t0.addingTimeInterval(10))
    try check(measurement.resolution.primary == p290 && measurement.resolution.secondaries == [s325] && ioCalls.isEmpty,
              "F3: an unchanged file is reused from its verified entry: nothing hashed, checked or run")
    // The primary is replaced by a different file: only it fails; the verified secondary is neither failed, backed off nor blamed.
    files[p290.path] = ("s290-2", String(repeating: "d", count: 64), true, "2.1.290")
    measurement = verify(pinState, at: t0.addingTimeInterval(20))
    try check(measurement.resolution.unavailable && measurement.resolution.secondaries.isEmpty,
              "B8: no verified primary, no secondary (S6-L14: and no base lookup)")
    try check(measurement.state.verified[s325.path] != nil && measurement.state.failed[s325.path] == nil &&
              measurement.state.verified[p290.path] == nil && measurement.state.failed[p290.path]?.failures == 1 &&
              measurement.state.failed[p290.path]?.retryAt == t0.addingTimeInterval(80),
              "G3: only the pin that failed is recorded failed, with its own 60 s backoff")
    try check(measurement.resolution.diagnostics == ["claude pin 2.1.290: sha256 mismatch",
                                                     "claude pin 2.1.325: verified; unused until the primary verifies",
                                                     "claude pins: primary not verified (Claude is not run; never the base lookup)"],
              "G3: status.json / os1 doctor never blame the secondary: \(measurement.resolution.diagnostics)")
    try check(ioCalls == ["sha " + p290.path], "F4: the replaced primary is hashed and never run; the secondary is not re-measured")
    try check(measurement.validUntil == t0.addingTimeInterval(80), "G11: the measurement is valid until the primary's retry time")
    pinState = measurement.state
    measurement = verify(pinState, at: t0.addingTimeInterval(30))
    try check(ioCalls.isEmpty && measurement.resolution.unavailable && measurement.state.failed[p290.path]?.failures == 1 &&
              measurement.state.verified[s325.path] != nil && measurement.validUntil == t0.addingTimeInterval(80) &&
              measurement.resolution.diagnostics.first?.hasPrefix("claude pin 2.1.290: sha256 mismatch; retried after ") == true &&
              !measurement.resolution.diagnostics.contains { $0.hasPrefix("claude pin 2.1.325:") && !$0.hasSuffix("unused until the primary verifies") },
              "F3: in its backoff the primary is skipped, not measured; the secondary stays verified and unblamed")
    measurement = verify(pinState, at: t0.addingTimeInterval(81))
    try check(ioCalls == ["sha " + p290.path] && measurement.state.failed[p290.path]?.failures == 2 &&
              measurement.state.failed[p290.path]?.retryAt == t0.addingTimeInterval(81 + 120), "F3: after its backoff the same bad file is measured again; 120 s")
    pinState = measurement.state
    // The primary is restored: it verifies, and the secondary is usable at once from its verified entry.
    files[p290.path] = ("s290-3", p290.sha256, true, "2.1.290")
    measurement = verify(pinState, at: t0.addingTimeInterval(90))
    try check(measurement.resolution.primary == p290 && measurement.resolution.secondaries == [s325] && measurement.resolution.diagnostics.isEmpty &&
              measurement.state.failed.isEmpty && measurement.validUntil == nil && ioCalls == measured(p290.path),
              "G3: a recovered primary makes the verified secondary usable at once (no re-measure)")
    pinState = measurement.state
    // A secondary replaced by a bad file fails alone; the primary keeps its entry.
    files[s325.path] = ("s325-2", s325.sha256, false, "2.1.325")
    measurement = verify(pinState, at: t0.addingTimeInterval(100))
    try check(measurement.resolution.primary == p290 && measurement.resolution.secondaries.isEmpty && measurement.state.verified[p290.path] != nil &&
              measurement.state.failed[s325.path]?.failures == 1 && !ioCalls.contains("run " + s325.path),
              "G3: a failed secondary never costs the primary its entry; an unsigned file is never run")
    files[s325.path] = ("s325-1", s325.sha256, true, "2.1.325")
    measurement = verify(measurement.state, at: t0.addingTimeInterval(110), pins([pin290]))
    try check(measurement.state.verified.keys.sorted() == [p290.path] && measurement.state.failed.isEmpty, "entries of paths no longer pinned are dropped")
    try check(ClaudePinVerifier.measure(pinsData: Data("{".utf8), pinsDirectory: "/pins", state: pinState, now: t0, io: pinIO()).state ==
              ClaudePinVerifier.State(), "a malformed pins file keeps no entry")
    try check([1, 2, 3, 6, 7, 40].map(ClaudePinVerifier.retryDelay) == [60, 120, 240, 1_920, 3_600, 3_600], "F3: 60 s doubling, at most 1 h")
    // F3 / G4 / G11 / S6-L14: reuse, measure, or wait (never the base lookup).
    try check(ClaudePinVerifier.step(publishedStamp: "a", validUntil: nil, stamp: "a", measuring: false, now: t0) == .reuse &&
              ClaudePinVerifier.step(publishedStamp: "a", validUntil: nil, stamp: "b", measuring: false, now: t0) == .measure &&
              ClaudePinVerifier.step(publishedStamp: nil, validUntil: nil, stamp: "a", measuring: false, now: t0) == .measure,
              "F3: a measurement is reused only for the same pins file and files")
    try check(ClaudePinVerifier.step(publishedStamp: "a", validUntil: nil, stamp: "b", measuring: true, now: t0) == .wait &&
              ClaudePinVerifier.step(publishedStamp: nil, validUntil: nil, stamp: "b", measuring: true, now: t0) == .wait &&
              ClaudePinVerifier.step(publishedStamp: "b", validUntil: t0.addingTimeInterval(-1), stamp: "b", measuring: true, now: t0) == .reuse &&
              ClaudePinVerifier.inProgress.primary == nil && ClaudePinVerifier.inProgress.secondaries.isEmpty &&
              ClaudePinVerifier.inProgress.unavailable,
              "G4 / S6-L14: while another caller measures, changed files wait for it (never run before their hash, never the base lookup), the same files the published one")
    try check(ClaudePinVerifier.step(publishedStamp: "a", validUntil: t0.addingTimeInterval(60), stamp: "a", measuring: false, now: t0.addingTimeInterval(59)) == .reuse &&
              ClaudePinVerifier.step(publishedStamp: "a", validUntil: t0.addingTimeInterval(60), stamp: "a", measuring: false, now: t0.addingTimeInterval(60)) == .measure,
              "G11: a long-lived process measures again once a pin's backoff has passed")
    let stampBefore = ClaudePinVerifier.stamp(pinsData: bothPins, pinsDirectory: "/pins", fileStamp: { files[$0]?.stamp })
    files[s325.path] = ("s325-touched", s325.sha256, true, "2.1.325")
    try check(stampBefore != ClaudePinVerifier.stamp(pinsData: bothPins, pinsDirectory: "/pins", fileStamp: { files[$0]?.stamp }) &&
              stampBefore != ClaudePinVerifier.stamp(pinsData: pins([pin290]), pinsDirectory: "/pins", fileStamp: { files[$0]?.stamp }),
              "F3: a touched file or an edited pins file is a new stamp")
    try check(ClaudePinVerifier.pending(pinsData: bothPins, pinsDirectory: "/pins", state: pinState, now: t0, stamp: { files[$0]?.stamp }) == ["2.1.325"] &&
              ClaudePinVerifier.pending(pinsData: bothPins, pinsDirectory: "/pins", state: ClaudePinVerifier.State(), now: t0,
                                        stamp: { $0 == p290.path ? nil : files[$0]?.stamp }) == ["2.1.325"],
              "G11: 'in progress' is written only when a file on disk must really be verified")
    files[s325.path] = ("s325-1", s325.sha256, true, "2.1.325")

    // F4 (G2): the resolved-path rule on a real folder: a regular file inside, no symlink, no symlinked folder escaping.
    let fsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("os1-3c-pins-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: fsRoot) }
    let pinsFolder = fsRoot.appendingPathComponent("cli/claude").path, outsideFolder = fsRoot.appendingPathComponent("outside").path
    try FileManager.default.createDirectory(atPath: pinsFolder + "/2.1.290", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: outsideFolder, withIntermediateDirectories: true)
    try Data("pinned".utf8).write(to: URL(fileURLWithPath: pinsFolder + "/2.1.290/claude"))
    try Data("other".utf8).write(to: URL(fileURLWithPath: outsideFolder + "/claude"))
    try FileManager.default.createSymbolicLink(atPath: pinsFolder + "/2.1.290/alias", withDestinationPath: pinsFolder + "/2.1.290/claude")
    try FileManager.default.createSymbolicLink(atPath: pinsFolder + "/2.1.290/link", withDestinationPath: outsideFolder + "/claude")
    try FileManager.default.createSymbolicLink(atPath: pinsFolder + "/escape", withDestinationPath: outsideFolder)
    try check(ClaudePinVerifier.pathInside(pinsFolder + "/2.1.290/claude", directory: pinsFolder), "F4: a regular file inside the folder")
    try check(!ClaudePinVerifier.pathInside(pinsFolder + "/2.1.290/alias", directory: pinsFolder) &&
              !ClaudePinVerifier.pathInside(pinsFolder + "/2.1.290/link", directory: pinsFolder),
              "F4: a symlink is never a pinned file, also when it points inside")
    try check(!ClaudePinVerifier.pathInside(pinsFolder + "/escape/claude", directory: pinsFolder), "F4: a symlinked folder cannot escape the pins folder")
    try check(!ClaudePinVerifier.pathInside(pinsFolder + "/2.1.290/missing", directory: pinsFolder) &&
              !ClaudePinVerifier.pathInside(outsideFolder + "/claude", directory: pinsFolder), "F4: a missing file, a file outside")
    try check(ClaudePinVerifier.fileStamp(pinsFolder + "/2.1.290/claude") != nil && ClaudePinVerifier.fileStamp(pinsFolder + "/2.1.290/alias") == nil &&
              ClaudePinVerifier.hashFile(pinsFolder + "/2.1.290/claude") == RCCRuntimeContract.digest(Data("pinned".utf8)),
              "the stamp is the file's own (lstat, regular files only); sha256 of the bytes")
    // Fix H2 (REVIEW-FIX2 N1): a missing or non-regular pinned file is named as such, not as a path outside the folder.
    try check(ClaudePinVerifier.pathProblem(pinsFolder + "/2.1.290/missing", directory: pinsFolder) == "file missing" &&
              ClaudePinVerifier.pathProblem(pinsFolder + "/2.1.290/alias", directory: pinsFolder) == "not a regular file" &&
              ClaudePinVerifier.pathProblem(pinsFolder + "/2.1.290", directory: pinsFolder) == "not a regular file" &&
              ClaudePinVerifier.pathProblem(pinsFolder + "/2.1.290/claude", directory: pinsFolder) == nil &&
              ClaudePinVerifier.pathProblem(pinsFolder + "/escape/claude", directory: pinsFolder) == nil,
              "H2: missing, a symlink, a directory; a regular file and an escape have no problem of their own")
    func folderDiagnostic(_ path: String) -> String? {
        let pin = ClaudeCLI.Pin(version: "2.1.290", path: path, sha256: p290.sha256, teamID: "Q6L2SF6YDW", primary: true)
        let io = ClaudePinVerifier.IO(stamp: ClaudePinVerifier.fileStamp,
                                      pathAllowed: { ClaudePinVerifier.pathInside($0, directory: pinsFolder) },
                                      sha256: { _ in nil }, signatureVerified: { _ in false }, version: { _ in nil },
                                      pathProblem: { ClaudePinVerifier.pathProblem($0, directory: pinsFolder) })
        return ClaudePinVerifier.measure(pinsData: pins([pin]), pinsDirectory: pinsFolder, state: .init(), now: t0, io: io)
            .resolution.diagnostics.first
    }
    try check(folderDiagnostic(pinsFolder + "/2.1.290/missing") == "claude pin 2.1.290: file missing" &&
              folderDiagnostic(pinsFolder + "/2.1.290/alias") == "claude pin 2.1.290: not a regular file" &&
              folderDiagnostic(pinsFolder + "/escape/claude") == "claude pin 2.1.290: path outside OS-1's cli/claude folder",
              "H2: status.json / os1 doctor tell a missing file, a symlink and an escape apart")
    // Fix H1 (REVIEW-FIX2 S1): the anchored requirement and the exact codesign arguments (a bare binary, an app bundle).
    let requirement = #"anchor apple generic and certificate leaf[subject.OU] = "Q6L2SF6YDW""#
    try check(ClaudePinVerifier.signingRequirement == requirement,
              "H1: the requirement is the Apple anchor with leaf OU = Q6L2SF6YDW: \(ClaudePinVerifier.signingRequirement)")
    try check(ClaudePinVerifier.signatureArguments(path: "/pins/2.1.290/claude") == ["--verify", "--strict", "-R=" + requirement, "/pins/2.1.290/claude"] &&
              ClaudePinVerifier.signatureArguments(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude") ==
                ["--verify", "--strict", "--deep", "-R=" + requirement, "/pins/2.1.325/claude.app"],
              "H1: codesign --verify --strict [--deep] -R=<requirement> <path>, a bundle at its .app root")

    // F6 (G2): the launch environment of a pinned path; G9: every --version run's environment.
    try check(ClaudePinVerifier.launchEnvironment(executable: "/pins/2.1.290/claude", base: ["CLAUDE_CONFIG_DIR": "/acct", "DISABLE_AUTOUPDATER": "0"],
                                                  pinsDirectory: "/pins") == ["CLAUDE_CONFIG_DIR": "/acct", "DISABLE_AUTOUPDATER": "1"] &&
              ClaudePinVerifier.launchEnvironment(executable: "/Users/someone/.local/bin/claude", base: ["CLAUDE_CONFIG_DIR": "/acct"],
                                                  pinsDirectory: "/pins") == ["CLAUDE_CONFIG_DIR": "/acct"],
              "F6: a pinned copy runs with its auto-updater off; the owner's lookup exactly as before")
    var versionRuns: [(String, [String], [String: String])] = []
    let reportedVersion = ClaudePinVerifier.reportedVersion("/pins/2.1.290/claude", versionHome: "/pins/version-home") { path, arguments, environment in
        versionRuns.append((path, arguments, environment)); return (0, Data("2.1.290 (Claude Code)\n".utf8)) }
    try check(reportedVersion == "2.1.290" && versionRuns.count == 1 && versionRuns[0].1 == ["--version"] &&
              versionRuns[0].2 == ["DISABLE_AUTOUPDATER": "1", "CLAUDE_CONFIG_DIR": "/pins/version-home"],
              "G9: a --version run carries OS-1's own config directory and the auto-updater off")
    try check(ClaudePinVerifier.reportedVersion("/pins/2.1.290/claude", versionHome: nil) { _, _, _ in
                  versionRuns.append(("", [], [:])); return (0, Data("2.1.290".utf8)) } == nil && versionRuns.count == 1,
              "G9: without OS-1's version home nothing runs")
    let versionHome = ClaudePinVerifier.versionHome(pinsDirectory: pinsFolder)
    let homeMode = versionHome.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.posixPermissions] as? Int }
    try check(versionHome == pinsFolder + "/version-home" && homeMode == 0o700 &&
              (try? FileManager.default.contentsOfDirectory(atPath: pinsFolder + "/version-home"))?.isEmpty == true,
              "G9: the version home is an empty 0700 directory inside OS-1's folder")
    try FileManager.default.createDirectory(atPath: fsRoot.path + "/other-pins", withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: fsRoot.path + "/other-pins/version-home", withDestinationPath: outsideFolder)
    try check(ClaudePinVerifier.versionHome(pinsDirectory: fsRoot.path + "/other-pins") == nil, "G9: a symlinked version home is refused")
    // Fix H3 (REVIEW-FIX2 N4): an existing version home is brought to 0700; a file there, or one not the user's own, is refused.
    try FileManager.default.createDirectory(atPath: fsRoot.path + "/loose-pins/version-home", withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o755])
    let looseHome = ClaudePinVerifier.versionHome(pinsDirectory: fsRoot.path + "/loose-pins")
    let looseMode = looseHome.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.posixPermissions] as? Int }
    try check(looseHome == fsRoot.path + "/loose-pins/version-home" && looseMode == 0o700,
              "H3: an existing 0755 version home is brought to 0700 before a run: \(String(describing: looseMode))")
    try FileManager.default.createDirectory(atPath: fsRoot.path + "/file-pins", withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: fsRoot.path + "/file-pins/version-home"))
    try check(ClaudePinVerifier.versionHome(pinsDirectory: fsRoot.path + "/file-pins") == nil &&
              ClaudePinVerifier.versionHome(pinsDirectory: pinsFolder, owner: getuid() &+ 1) == nil,
              "H3: a file at the version home, or a directory not the user's own, is refused (no run)")

    // F7 (G2): version from the installer's file name, and the lookup-version cache decision.
    try check(ClaudePinVerifier.versionFromName("/Users/someone/.local/share/claude/versions/2.1.290") == "2.1.290" &&
              ClaudePinVerifier.versionFromName("/opt/homebrew/bin/claude") == nil && ClaudePinVerifier.versionFromName("/x/2.1") == nil,
              "F7: the version-named file names its version")
    var lookupRuns = 0
    let lookupRecord = ClaudePinVerifier.LookupVersion(path: "/x/claude", size: 10, mtime: 5, version: "2.1.300")
    let lookupHit = ClaudePinVerifier.lookupVersion(path: "/x/claude", size: 10, mtime: 5, cached: lookupRecord) { lookupRuns += 1; return "2.1.999" }
    try check(lookupHit?.version == "2.1.300" && lookupHit?.store == nil && lookupRuns == 0, "F7: a matching record is reused; nothing runs")
    let lookupMoved = ClaudePinVerifier.lookupVersion(path: "/x/claude", size: 11, mtime: 5, cached: lookupRecord) { lookupRuns += 1; return "2.1.310" }
    try check(lookupMoved?.version == "2.1.310" && lookupMoved?.store == .init(path: "/x/claude", size: 11, mtime: 5, version: "2.1.310") &&
              lookupRuns == 1, "F7: another size (or mtime, or path) runs --version and stores the new record")
    let lookupNamed = ClaudePinVerifier.lookupVersion(path: "/v/versions/2.1.290", size: 1, mtime: 1, cached: nil) { lookupRuns += 1; return nil }
    try check(lookupNamed?.version == "2.1.290" && lookupRuns == 1 &&
              ClaudePinVerifier.lookupVersion(path: "/x/claude", size: 1, mtime: 1, cached: nil) { "unknown" } == nil,
              "F7: a version-named file is never run; a reported word that is not a version is unknown")

    // F5 / F6 (G2): every account, existence and launch site of a Claude binary, each named (a source check: these
    // sites start processes, so no fixture runs them). A site that loses its rule, or a new site, fails here.
    let hostSources = root.appendingPathComponent("Sources/OS1")
    func hostSource(_ name: String) throws -> String { try String(contentsOf: hostSources.appendingPathComponent(name), encoding: .utf8) }
    let launchSites: [(file: String, text: String, count: Int)] = [
        // F5: the verified primary, else (no pins file only, lead decision S6-L14) the base lookup, at every account,
        // login, status, usage and existence site; `requiredExecutable` throws the pins' reason instead of looking up.
        // Release 6b fix round 3 (S6-L49): the setup probe decides on the one resolution it read.
        ("BackendAccountCommands.swift", "guard let executable = resolution.map({ ClaudeCLIHost.executable(for: $0) }) ?? (try? findExecutable(provider)) else {", 1),
        ("BackendAccountCommands.swift", #"let executable = try provider == "claude" ? ClaudeCLIHost.requiredExecutable() : findExecutable(provider)"#, 1),
        // Release 6b fix round 2, lead decision S6-L29: Fleet's capability flag and the usage probes read the
        // published resolution (`publishedExecutable`), never waiting in the pin gate.
        // Fix round 3 (S6-L50): the heartbeat's reader (a one-shot run resolves first); (S6-L53) each usage probe
        // reads the published executable again inside its fetch lock, right before the launch.
        ("Fleet.swift", "claudeExecutable: fleetHeartbeatClaudeExecutable(once: once, memory: fleetClaudeExecutableMemory))", 1),
        ("Fleet.swift", "published: () -> ClaudeCLIHost.PublishedExecutable = { ClaudeCLIHost.publishedExecutable() }) -> Bool {", 1),
        // Fix round 3b (S6-L57): a caller that awaited a resolution (the health probe) gives it; else the published one.
        ("ModelAvailability.swift", "let executable = awaited.map { ClaudeCLIHost.publishedExecutable($0) } ?? ClaudeCLIHost.publishedExecutable()", 1),
        ("ModelAvailability.swift", "let executable = fetch ? (awaited.map { ClaudeCLIHost.publishedExecutable($0) } ?? ClaudeCLIHost.publishedExecutable()) : .skip", 1),
        ("ModelAvailability.swift", "let current = ClaudeCLIHost.publishedExecutable()\n            guard current != .skip else { return nil }", 2),
        ("ModelAvailability.swift", "guard case .executable(let executable) = published else { return (.executableMissing, nil) }", 1),
        // S6-L22: the login probe names the pins' problem when they do not verify.
        // Fix round 3 (S6-L49): on the one resolution the probe read (never a second look at the pins).
        ("ModelAvailability.swift", "guard let executable = ClaudeCLIHost.executable(for: resolution) else {\n            // The problem is that same resolution's own (never a second look at the pins).\n            return ClaudeCLI.unavailableDetail(resolution).map { .pinsUnverified($0) } ?? .missing", 1),
        ("main.swift", "guard let executable = ClaudeCLIHost.primaryExecutable(),", 1),
        ("main.swift", "let claude = try ClaudeCLIHost.requiredExecutable()", 2),
        // Fix round 3 (S6-L48): the entry guard refuses on one resolution and always writes its reason line.
        ("main.swift", "guard ClaudeCLIHost.executable(for: entryPins) != nil else {\n            throw claudeDispatchRefusal(ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: entryPins, rowRead: false))", 1),
        // S6-L21: doctor checks the one resolution it read (and reports instead of stopping while pins exist).
        ("main.swift", "claudeExecutable: { ClaudeCLIHost.executable(for: $0) },", 1),
        // The two base-lookup sites, both through the one lookup that refuses while a pins file exists (S6-L14): a
        // base-lookup row dispatches on the lookup (F3; refused with pins), the no-pins inventory probes it.
        // S6-L17: checked against the resolution at dispatch (a cached row never runs once the primary stopped verifying).
        ("main.swift", "guard let claude = ClaudeCLI.dispatchExecutable(rowBinary: nativeModel.binary, current: currentPins,", 1),
        ("main.swift", "baseLookup: { try? ClaudeCLIHost.baseLookupExecutable() }) else {", 1),
        // Stage 5: under the probed dispatch account's home.
        ("ModelAvailability.swift", "switch ClaudeCLI.inventoryPlan(resolution) {", 1),
        ("ModelAvailability.swift", "let probed = try probeClaudeModels(workspace: workspace, executable: try ClaudeCLIHost.baseLookupExecutable(), binary: nil,", 1),
        // F6: every launch of a Claude binary carries the pinned-path environment.
        ("BackendAccountCommands.swift", "environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, environment)", 2),
        ("ModelAvailability.swift", "environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, environment),", 1),
        ("ModelAvailability.swift", #"environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, backendAccountEnvironment("claude"))"#, 1),
        ("ModelAvailability.swift", "environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, accountEnvironment)", 2),
        ("main.swift", "environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, overrides)", 1),
        ("main.swift", "environmentOverrides: ClaudeCLIHost.launchEnvironment(claude, environment)", 1),
        ("main.swift", ".merging(ClaudeCLIHost.launchEnvironment(claude)) { _, pinned in pinned }", 1),
        ("main.swift", #"ClaudeCLIHost.isPinnedPath(claude) ? "pinned" : """#, 1),
        ("main.swift", #"[[ "${3:-}" == pinned ]] && export DISABLE_AUTOUPDATER=1"#, 1),
        // Fix H1/G9/H2 (REVIEW-FIX2 S1): the host's two processes (codesign with the built arguments, a version run
        // with the built environment), both version runs going through it, and the path-problem wiring.
        // S6-L23, refined by S6-L51 (fix round 3): both report how the run ended (`runEnd`); only a real abort is one.
        ("ClaudeCLIHost.swift", #"signatureCheck(path, executable: "/usr/bin/codesign")"#, 1),
        ("ClaudeCLIHost.swift", "let output = try? commandOutput(executable, arguments ?? ClaudePinVerifier.signatureArguments(path: path), timeout: timeout,\n                                        runEnd: { end = $0 })", 1),
        // Fix round 3b (S6-L58): the `--version` run goes through an injectable runner that is told the run's end.
        // Release 8a G (edited): the bound is named, so an interruption's cause can state it; its value is pinned here.
        ("ClaudeCLIHost.swift", "(try? commandOutput(executable, arguments, timeout: versionTimeout, environmentOverrides: environment, runEnd: runEnd)).map { ($0.0, $0.1) }", 1),
        ("ClaudeCLIHost.swift", "static let versionTimeout = 20", 1),
        ("ClaudeCLIHost.swift", "commandOutput(", 2),
        ("ClaudeCLIHost.swift", "versionReport: { versionCheck($0, pinsDirectory: directory) },", 1),
        ("ClaudeCLIHost.swift", "guard case .done(let version) = versionCheck(path, pinsDirectory: pinsDirectory) else { return nil }", 1),
        ("ClaudeCLIHost.swift", "run: { versionRun(real, pinsDirectory: directory.path) })", 1),
        ("ClaudeCLIHost.swift", "pathProblem: { ClaudePinVerifier.pathProblem($0, directory: directory) })", 1),
        // Fix G5 (REVIEW-FIX2 S1): the early row and the dispatched (re-read) row ask the lookup; the session records it.
        ("main.swift", "lookupVersion: lookup.binary(forRow: earlyRow?.binary)?.version)", 1),
        ("main.swift", "lookupVersion: lookup.binary(forRow: nativeModel.binary)?.version)) else {", 1),
        ("main.swift", "ClaudeCLIHost.recordSession(activeSessionID, binary: nativeModel.binary ?? lookup.binary(forRow: nil))", 1),
    ]
    // S6-L21/S6-L29: the published and held-resolution lookups are existence sites too; each one is named.
    let siteTokens = ["ClaudeCLIHost.primaryExecutable()", "ClaudeCLIHost.launchEnvironment(", "ClaudeCLIHost.publishedExecutable()",
                      "ClaudeCLIHost.executable(for:"]
    var siteTotals: [String: Int] = [:]
    for site in launchSites {
        let found = try hostSource(site.file).components(separatedBy: site.text).count - 1
        try check(found == site.count, "F5/F6: \(site.file) has \(found) of \(site.count) × \(site.text)")
        for token in siteTokens where site.text.contains(token) {
            siteTotals[token, default: 0] += site.count
        }
    }
    for token in siteTokens {
        let all = try ["BackendAccountCommands.swift", "Fleet.swift", "ModelAvailability.swift", "main.swift"]
            .map { try hostSource($0).components(separatedBy: token).count - 1 }.reduce(0, +)
        try check(all == siteTotals[token], "F5/F6: every \(token) site is named (\(all) found, \(siteTotals[token] ?? 0) named)")
    }
    // Lead decision S6-L14: no launch site looks the owner's CLI up itself; the one lookup lives in ClaudeCLIHost,
    // after the pins-file check, and every caller of it is named above or in the host.
    let unpinnedLookups = try ["BackendAccountCommands.swift", "Fleet.swift", "ModelAvailability.swift", "main.swift"]
        .map { try hostSource($0).components(separatedBy: #"findExecutable("claude")"#).count - 1 }
    try check(unpinnedLookups == [0, 0, 0, 0], "S6-L14: no launch site runs its own base lookup: \(unpinnedLookups)")
    let hostFile = try hostSource("ClaudeCLIHost.swift")
    let lookupBody = hostFile.components(separatedBy: "static func baseLookupExecutable(").dropFirst().first?
        .components(separatedBy: "\n    }").first ?? ""
    try check(hostFile.components(separatedBy: #"findExecutable("claude")"#).count == 2 &&
              lookupBody.contains("guard !ClaudeCLI.pinsConfigured(home: home) else {") &&
              lookupBody.contains(#"return try findExecutable("claude")"#) &&
              lookupBody.range(of: "guard !ClaudeCLI.pinsConfigured(home: home)")!.lowerBound <
                lookupBody.range(of: #"findExecutable("claude")"#)!.lowerBound,
              "S6-L14: the base lookup is looked up in one place, only after the pins-file check")
    let lookupCallers = try ["BackendAccountCommands.swift", "Fleet.swift", "ModelAvailability.swift", "main.swift"]
        .map { try hostSource($0).components(separatedBy: "ClaudeCLIHost.baseLookupExecutable(").count - 1 }
    try check(lookupCallers == [0, 0, 1, 1], "S6-L14: the base lookup's callers are the two named sites: \(lookupCallers)")

    // B4: resume across binaries.
    let moved = ClaudeCLI.Binary(path: "/elsewhere/claude", version: "2.1.290", sha256: p290.sha256, primary: true)
    try check(!ClaudeCLI.mayResume(sessionBinary: p290, rowBinary: s325) && !ClaudeCLI.mayResume(sessionBinary: s325, rowBinary: p290),
              "a session never resumes on another binary")
    try check(ClaudeCLI.mayResume(sessionBinary: p290, rowBinary: moved), "same version and hash at another path resumes")
    try check(ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: p290) && !ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: s325) &&
              ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: nil), "pre-3c sessions resume only on the primary or the base lookup")
    // F7: without pins a recorded session resumes only on the same CLI version of the base lookup.
    let lookup290 = ClaudeCLI.Binary(path: "/Users/someone/.local/share/claude/versions/2.1.290", version: "2.1.290", sha256: "",
                                     primary: false, lookup: true)
    try check(ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: nil, lookupVersion: "2.1.290") &&
              !ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: nil, lookupVersion: "2.1.330") &&
              ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: nil, lookupVersion: nil) &&
              !ClaudeCLI.mayResume(sessionBinary: s325, rowBinary: nil, lookupVersion: "2.1.290") &&
              ClaudeCLI.mayResume(sessionBinary: p290, rowBinary: nil, lookupVersion: "2.1.290"),
              "F7: a version change of the base lookup is detected; no resume across versions")
    try check(ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: p290) && !ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: s325),
              "F7: a base-lookup session resumes on a pinned binary of the same version only")
    let decodedLegacy = try JSONDecoder().decode(ClaudeCLI.Binary.self, from: Data(#"{"path":"/pins/2.1.290/claude","version":"2.1.290","sha256":"\#(p290.sha256)","primary":true}"#.utf8))
    try check(decodedLegacy == p290 && decodedLegacy.lookup == nil, "a pre-F7 session record decodes unchanged")
    // Fix G5 (REVIEW-FIX1 N3): the early row was pinned, the re-read row is the base lookup's (the inventory changed in
    // between): the lookup is read for the dispatched row, so the resume check sees its version and the new session
    // records it; read at most once.
    let lookup330 = ClaudeCLI.Binary(path: "/Users/someone/.local/share/claude/versions/2.1.330", version: "2.1.330", sha256: "",
                                     primary: false, lookup: true)
    var lookupReads = 0
    var dispatchLookup = ClaudeCLI.DispatchLookup(read: { lookupReads += 1; return lookup330 })
    try check(dispatchLookup.binary(forRow: p290) == nil && lookupReads == 0, "G5: a pinned early row reads no lookup")
    try check(dispatchLookup.binary(forRow: nil) == lookup330 &&
              !ClaudeCLI.mayResume(sessionBinary: lookup290, rowBinary: nil, lookupVersion: dispatchLookup.binary(forRow: nil)?.version) &&
              lookupReads == 1, "G5: the re-read base-lookup row gets the lookup's version (no resume across versions), read once")
    var earlyLookup = ClaudeCLI.DispatchLookup(read: { lookupReads += 1; return lookup330 })
    try check(earlyLookup.binary(forRow: nil) == lookup330 && earlyLookup.binary(forRow: p290) == nil &&
              earlyLookup.binary(forRow: nil) == lookup330 && lookupReads == 2, "G5: a base-lookup early row reads it once for both")
    // Fix G6 (REVIEW-FIX1 N4): the catalog probe (canonical workspace) and the dispatch probe (execution workspace)
    // differ; the escalation fallback still finds the raw primary list.
    let inventory = ClaudeInventoryCache(), probedAt = Date(timeIntervalSince1970: 1_790_000_000)
    inventory.store(primaryRows, workspace: "/project", at: probedAt, primaryListed: ["claude-opus-5-5", "claude-fable-5-2"])
    inventory.store(primaryRows, workspace: "/source-answer", at: probedAt.addingTimeInterval(5), primaryListed: ["claude-fable-5-2"])
    let later = probedAt.addingTimeInterval(30)
    try check(inventory.primaryListed(workspace: "/project", maxAge: 600, now: later) == ["claude-opus-5-5", "claude-fable-5-2"] &&
              inventory.primaryListed(workspace: "/source-answer", maxAge: 600, now: later) == ["claude-fable-5-2"],
              "G6: a dispatch probe in another workspace keeps the run's own entry")
    try check(inventory.primaryListed(workspaces: ["/source-answer", "/project"], maxAge: 600, now: later) == ["claude-fable-5-2"] &&
              inventory.primaryListed(workspaces: ["/elsewhere", "/project"], maxAge: 600, now: later) == ["claude-opus-5-5", "claude-fable-5-2"] &&
              inventory.primaryListed(workspaces: ["/elsewhere"], maxAge: 600, now: later) == nil &&
              inventory.models(workspace: "/elsewhere", maxAge: 600, now: later) == nil &&
              inventory.primaryListed(workspace: "/project", maxAge: 600, now: probedAt.addingTimeInterval(601)) == nil,
              "G6: first fresh workspace wins; never another workspace's entry; freshness unchanged")
    for index in 0..<ClaudeInventoryCache.maximumEntries { inventory.store([], workspace: "/w\(index)", at: later) }
    try check(inventory.models(workspace: "/project", maxAge: 600, now: later) == nil &&
              inventory.models(workspace: "/w0", maxAge: 600, now: later) == [], "G6: at most \(ClaudeInventoryCache.maximumEntries) entries, oldest dropped")

    // B5: reported ids, substitution, record-only identity.
    try check(ClaudeCLI.reportedModels(["modelUsage": [String: Any]()]) == nil && ClaudeCLI.reportedModels([:]) == nil, "empty usage is unknown")
    let reported = ClaudeCLI.reportedModels(["modelUsage": ["claude-fable-5-2[1m]": [:], "claude-haiku-4-5-20251001": [:]]])
    try check(reported == ["claude-fable-5-2", "claude-haiku-4-5-20251001"], "reported ids, suffix stripped")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-fable-5-1", reported: reported) == true, "fable 5.1 asked, 5.2 reported: substituted")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-fable-5-2[1m]", reported: reported) == false, "auxiliary Haiku is not a substitution")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-opus-5-5", reported: ["claude-haiku-4-5-20251001"]) == false &&
              ClaudeCLI.modelSubstituted(requested: "claude-opus-5-5", reported: nil) == nil, "other family only / unknown")
    let identity = RCCRuntimeContract.CLIIdentity(cliVersion: "2.1.290", cliSHA256: p290.sha256, requestedModel: "claude-fable-5-1", reportedModels: nil)!
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(identity)) as! [String: Any]
    try check(encoded["reported"] as? String == "unknown" && encoded["model_substituted"] == nil &&
              encoded["requested_model"] as? String == "claude-fable-5-1", "cli_identity wire shape")
    // Fix F1: Swift filters and bounds the ids before writing; an identity Core could not record is not written.
    try check(ClaudeCLI.reportedModels(["modelUsage": ["claude-fable-5-1[1m]": [:], "claude-fable-5-1@max": [:], "anthropic/claude": [:],
                                                       "claude fable": [:], "<synthetic>": [:], "x[1m][2m]": [:]]]) == ["claude-fable-5-1"] &&
              ClaudeCLI.reportedModels(["modelUsage": ["a b": [:], "@x": [:]]]) == nil, "F1: unrecordable reported ids are dropped")
    try check(RCCRuntimeContract.CLIIdentity(cliVersion: "2.1.290", cliSHA256: nil, requestedModel: "claude fable", reportedModels: nil) == nil &&
              RCCRuntimeContract.CLIIdentity(cliVersion: "two", cliSHA256: nil, requestedModel: "claude-opus-5-5", reportedModels: nil) == nil &&
              RCCRuntimeContract.CLIIdentity(cliVersion: "2.1.290", cliSHA256: "x", requestedModel: "claude-opus-5-5", reportedModels: nil) == nil,
              "F1: no identity for an unrecordable requested id, version or hash")
    let many = (0..<10).map { "claude-model-\($0)" } + ["claude-opus-5-5"]
    let bounded = RCCRuntimeContract.CLIIdentity(cliVersion: "unpinned", cliSHA256: nil, requestedModel: "claude-opus-5-5", reportedModels: many)!
    try check(bounded.reportedModels?.count == 8 && bounded.reportedModels?.contains("claude-opus-5-5") == true &&
              bounded.modelSubstituted == false && bounded.reported == "known", "F1: at most 8 reported ids, the requested one kept")
    let record = ClaudeCLI.identityRecord(binary: nil, requested: "claude opus" + String(repeating: "x", count: 10_000), reported: nil)
    try check(record["requested_model"] == nil && (try JSONSerialization.data(withJSONObject: record)).count < 256,
              "F1: an unrecordable requested id never grows the pre-dispatch receipt past its bound")
    // Every identity Swift writes is one Core records (Core ledgerCliIdentity, the sealed runtime module).
    let written = [identity, bounded, RCCRuntimeContract.CLIIdentity(cliVersion: "2.1.325", cliSHA256: s325.sha256,
        requestedModel: "claude-fable-5-2[1m]", reportedModels: ClaudeCLI.reportedModels(["modelUsage": ["claude-fable-5-2[1m]": [:],
        "claude-haiku-4-5-20251001": [:], "bad id": [:]]]))!]
    let accepted = try r9JavascriptModule("""
        import {pathToFileURL} from 'node:url';
        import {readFileSync} from 'node:fs';
        const m=await import(pathToFileURL(process.argv[1]).href);
        process.stdout.write(JSON.parse(readFileSync(0,'utf8')).map(v=>m.ledgerCliIdentity(v)?'ok':'refused').join(','));
        """, input: JSONEncoder().encode(written))
    try check(accepted == "ok,ok,ok", "F1: Core records every identity Swift writes: \(accepted)")

    // B6 / fix F2: the saved weekly-limit refusal (probe-a: exit 1, is_error true, subtype success).
    let probeA: [String: Any] = ["type": "result", "subtype": "success", "is_error": true, "api_error_status": 429,
        "permission_denials": [Any](), "modelUsage": [String: Any](),
        "result": "You've hit your weekly limit · resets Nov 22 at 4pm (America/Los_Angeles)"]
    try check(BackendRecovery.claudeQuotaFailure(status: 1, object: probeA), "probe-a is a quota failure (is_error, not subtype)")
    try check(BackendRecovery.claudeQuotaScope(status: 1, object: probeA, dispatchedModel: "claude-fable-5-1") == .account,
              "probe-a is classified account-wide by its sentence")
    let now = ISO8601DateFormatter().date(from: "2026-11-18T02:30:00Z")!
    let reset = ClaudeQuotaBackoff.statedReset(in: probeA["result"] as! String, now: now)
    try check(reset == ISO8601DateFormatter().date(from: "2026-11-23T00:00:00Z"), "reset Nov 22 4pm PT = Nov 23 00:00Z: \(String(describing: reset))")
    try check(ClaudeQuotaBackoff.statedReset(in: "You've hit your session limit · resets 7pm (America/Los_Angeles)", now: now) ==
              ISO8601DateFormatter().date(from: "2026-11-18T03:00:00Z"), "time-only reset")
    try check(ClaudeQuotaBackoff.statedReset(in: "You've hit your limit", now: now) == nil, "no stated reset")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("os1-3c-backoff-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent(ClaudeQuotaBackoff.defaultURL.lastPathComponent)
    let (mine, other) = ("claude.default", "f1b4b1c2-other-account")
    // A Fable-only weekly limit: probe-a on a Fable dispatch backs off Fable on this account, until the reset.
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: now, resetsAt: reset, account: mine, model: "claude-fable-5-1")
    let hour = now.addingTimeInterval(3_600)
    try check(ClaudeQuotaBackoff.limitedFamilies(account: mine, directory: dir, now: hour) == ["fable"] &&
              ClaudeQuotaBackoff.limitedFamilies(account: other, directory: dir, now: hour) == [] &&
              ClaudeQuotaBackoff.active(at: url, now: now.addingTimeInterval(1)) == nil &&
              ClaudeQuotaBackoff.lastAccountRejection(at: url, now: hour) == nil,
              "F2: only Fable on the refused account; another account, the standard group and the live reading are untouched")
    try check(ClaudeQuotaBackoff.activeGroups(account: mine, directory: dir, now: reset!.addingTimeInterval(-1)) == ["fable"] &&
              ClaudeQuotaBackoff.activeGroups(account: mine, directory: dir, now: reset!.addingTimeInterval(1)) == [],
              "F2: the backoff ends at the stated reset at the latest")
    // An all-models weekly limit: the next refusal, on Opus, backs off the standard group as well (the live
    // reading at 100 % is what closes the whole pool, RCCNativeCatalogBuilder's quota gate).
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: now, resetsAt: reset, account: mine, model: "claude-opus-5-5")
    try check(ClaudeQuotaBackoff.limitedFamilies(account: mine, directory: dir, now: hour) == ["fable", "haiku", "opus", "sonnet"],
              "F2: both groups after refusals in both")
    ClaudeQuotaBackoff.clear(model: "opus", account: other, directory: dir)
    try check(ClaudeQuotaBackoff.activeGroups(account: mine, directory: dir, now: hour) == ["fable", "standard"],
              "F2: a run on another account clears nothing here")
    ClaudeQuotaBackoff.clear(model: "claude-fable-5-1", account: mine, directory: dir)
    try check(ClaudeQuotaBackoff.activeGroups(account: mine, directory: dir, now: hour) == ["standard"],
              "F2: a verified successful Fable run on this account clears only Fable here")
    // No stated reset (or one beyond eight days): the pre-3c 300 s account-wide cooldown.
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: now, resetsAt: nil, account: mine, model: "claude-fable-5-1")
    try check(ClaudeQuotaBackoff.active(at: url, now: now.addingTimeInterval(299)) != nil &&
              ClaudeQuotaBackoff.active(at: url, now: now.addingTimeInterval(301)) == nil &&
              ClaudeQuotaBackoff.lastAccountRejection(at: url, now: hour) == now, "no stated reset: the 300 s cooldown as before")
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: hour, resetsAt: hour.addingTimeInterval(9 * 86_400),
                                                    account: mine, model: "claude-fable-5-1")
    try check(ClaudeQuotaBackoff.active(at: url, now: hour.addingTimeInterval(1)) != nil &&
              ClaudeQuotaBackoff.activeGroups(account: mine, directory: dir, now: hour) == ["standard"], "a reset beyond 8 days: 300 s, no group receipt")
    try check(ClaudeQuotaBackoff.quotaGroup(model: "fable") == "fable" && ClaudeQuotaBackoff.quotaGroup(model: "claude-fable-5-2[1m]") == "fable" &&
              ClaudeQuotaBackoff.quotaGroup(model: "claude-haiku-5-5") == "standard" && ClaudeQuotaBackoff.quotaGroup(model: "sonnet") == "standard",
              "F2: quota groups (routing-law-policy model_groups.anthropic_shared)")
    // Fix G10 (REVIEW-FIX1 N7): when model limits alone empty the catalog, a group receipt's stated reset is named
    // (both languages); a family limited only by a per-model receipt keeps the hourly recheck note.
    let pacific = TimeZone(identifier: "America/Los_Angeles")!
    let healthDir = FileManager.default.temporaryDirectory.appendingPathComponent("os1-3c-health-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: healthDir) }
    let standardReset = ClaudeQuotaBackoff.statedReset(in: "You've hit your weekly limit · resets Nov 23 at 9am (America/Los_Angeles)", now: now)!
    try ClaudeQuotaBackoff.record(group: "fable", account: mine, resetsAt: reset!, directory: healthDir, now: now)
    let fableOnly = ClaudeQuotaBackoff.limitedOnlyDetail(account: mine, directory: healthDir, now: hour, timeZone: pacific)
    try check(fableOnly?.english == "No runnable Claude model under model limits (fable) · recovery time stated by the CLI: fable Nov 22, 16:00 PST" &&
              fableOnly?.korean.hasPrefix("모델별 한도(fable)로 실행 가능한 Claude 모델 없음 · CLI가 알린 복구 시각: fable 11월 22일 16:00") == true &&
              fableOnly?.korean.contains("1시간") == false,
              "G10: a group receipt names its stated reset: \(fableOnly.map { "\($0)" } ?? "nil")")
    try ClaudeQuotaBackoff.record(group: "standard", account: mine, resetsAt: standardReset, directory: healthDir, now: now)
    let both = ClaudeQuotaBackoff.limitedOnlyDetail(account: mine, directory: healthDir, now: hour, timeZone: pacific)
    try check(both?.english == "No runnable Claude model under model limits (fable, haiku, opus, sonnet) · recovery time stated by the CLI: " +
                "fable Nov 22, 16:00 PST; haiku, opus, sonnet Nov 23, 09:00 PST" &&
              both?.korean.contains("haiku, opus, sonnet 11월 23일 09:00") == true,
              "G10: both groups, each with its own stated reset: \(both.map { "\($0)" } ?? "nil")")
    try check(ClaudeQuotaBackoff.limitedOnlyDetail(account: other, directory: healthDir, now: hour, timeZone: pacific) == nil,
              "G10: another account's receipts name nothing here")
    let modelOnlyDir = healthDir.appendingPathComponent("model-only")
    try ClaudeQuotaBackoff.record(model: "opus", directory: modelOnlyDir, now: now)
    let modelOnly = ClaudeQuotaBackoff.limitedOnlyDetail(account: mine, directory: modelOnlyDir, now: now.addingTimeInterval(60), timeZone: pacific)
    try check(modelOnly?.korean == "모델별 한도(opus)로 실행 가능한 Claude 모델 없음 · 1시간 재확인, 실제 복구 시각은 미확인" &&
              modelOnly?.english == "No runnable Claude model under model limits (opus) · rechecking in 1 hour; actual recovery time unconfirmed",
              "G10: a per-model receipt alone keeps the previous wording exactly")
    try ClaudeQuotaBackoff.record(group: "fable", account: mine, resetsAt: reset!, directory: modelOnlyDir, now: now)
    let mixed = ClaudeQuotaBackoff.limitedOnlyDetail(account: mine, directory: modelOnlyDir, now: now.addingTimeInterval(60), timeZone: pacific)
    try check(mixed?.english == "No runnable Claude model under model limits (fable, opus) · recovery time stated by the CLI: fable Nov 22, 16:00 PST" +
                " · opus: rechecking in 1 hour; actual recovery time unconfirmed" &&
              mixed?.korean.hasSuffix(" · opus: 1시간 재확인, 실제 복구 시각은 미확인") == true,
              "G10: a stated reset and a per-model receipt side by side: \(mixed.map { "\($0)" } ?? "nil")")

    // Fix F11: the minimum CLI version per model (code.claude.com model-config, 2026-11-17).
    try check(ClaudeCLI.versionAtLeast("2.1.325", "2.1.321") && !ClaudeCLI.versionAtLeast("2.1.290", "2.1.321") &&
              ClaudeCLI.versionAtLeast("2.1.290", "2.1.257") && ClaudeCLI.versionAtLeast("2.2", "2.1.321") &&
              !ClaudeCLI.versionAtLeast("2.1.x", "2.1.1") && ClaudeCLI.minimumCLIVersion == ["claude-fable-5-2": "2.1.321", "claude-fable-5-1": "2.1.257"],
              "F11: version comparison and the table")
    // OS-1's own lists (R9 dormant): served = the B3 union, row for row, nothing moved or dropped.
    let servedOwn = ClaudeCLI.served(primary: primaryRows, secondaries: [v325])
    try check(servedOwn.rows == union && servedOwn.diagnostics.isEmpty, "F11: OS-1's own lists are unchanged")
    // Default-home 2.1.290 (its Fable row resolves to 5.2) as the primary, 2.1.325 as the secondary.
    let homePrimary = ClaudeCLI.rows(defaultHome290, binary: p290, isSafe: safe)
    let flipServed = ClaudeCLI.served(primary: homePrimary, secondaries: [v325])
    let fable52 = flipServed.rows.filter { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) == "claude-fable-5-2" }
    try check(!fable52.isEmpty && fable52.allSatisfy { $0.binary == s325 && $0.invocation == "claude-fable-5-2[1m]" && $0.efforts == all } &&
              flipServed.rows.filter { $0.binary == p290 }.map(\.model) == homePrimary.filter { !$0.model.hasPrefix("claude-fable-5-2") }.map(\.model) &&
              flipServed.diagnostics == ["claude cli: claude-fable-5-2 needs Claude Code 2.1.321 or later; 2.1.290 lists it, served by 2.1.325"],
              "F11: the Fable 5.2 row comes from 2.1.325 (its own invocation and efforts); the primary keeps the rest")
    let noSecondary = ClaudeCLI.served(primary: homePrimary, secondaries: [])
    try check(!noSecondary.rows.contains { $0.model.hasPrefix("claude-fable-5-2") } &&
              noSecondary.diagnostics == ["claude cli: claude-fable-5-2 needs Claude Code 2.1.321 or later; 2.1.290 lists it and no pinned binary qualifies: dropped"],
              "F11: without the secondary pin no Fable 5.2 row, with a diagnostic")
    let fallback = ClaudeCLI.served(lookup: ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe), version: "2.1.290")
    try check(!fallback.rows.contains { $0.model.hasPrefix("claude-fable-5-2") } && fallback.diagnostics.count == 1 &&
              ClaudeCLI.served(lookup: noPins, version: "2.1.290").rows == noPins &&
              ClaudeCLI.served(lookup: ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe), version: nil).rows ==
                ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe),
              "F11 (no pins): the found binary's version drops Fable 5.2 under 2.1.290; OS-1's list unchanged; unknown version: as the base build")
    let old = ClaudeCLI.Binary(path: "/pins/2.1.250/claude", version: "2.1.250", sha256: String(repeating: "d", count: 64), primary: false)
    let oldServed = ClaudeCLI.served(primary: ClaudeCLI.rows(defaultHome290.filter { ($0["value"] as? String) != "claude-fable-5-2[1m]" },
                                                             binary: p290, isSafe: safe),
                                     secondaries: [ClaudeCLI.rows(os1v290, binary: old, isSafe: safe)])
    try check(!oldServed.rows.contains { $0.model == "claude-fable-5-1" } &&
              oldServed.diagnostics.contains("claude cli: claude-fable-5-1 needs Claude Code 2.1.257 or later; 2.1.250 is older: dropped"),
              "F11: a secondary below a model's minimum never serves it")

    // Part D: the snapshot contract carries the refusal; the owner reads its sentence.
    typealias C = RCCRuntimeContract
    let sentence = "claude-sonnet-5는 OS-1에 등록된 모델이 아니야. 등록된 sonnet 모델: claude-sonnet-5-5. 버전까지 정확히 말해 줘."
    func snapshot(_ state: C.State, _ error: String?, _ refusal: C.Refusal?) -> Data {
        var object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64),
            "state": state.rawValue, "revision": 3, "children": [Any](), "result": NSNull(), "error": error ?? NSNull()]
        if let refusal { object["refusal"] = ["kind": refusal.kind, "message": refusal.message] }
        return try! JSONSerialization.data(withJSONObject: object)
    }
    let refused = try C.decodeSnapshot(snapshot(.failed, "intent_unresolved", .init(kind: "intent_unresolved", message: sentence)))
    try check(C.ownerRefusalText(refused) == sentence && refused.state == .failed, "unresolved reading: the sentence, terminal failed")
    try check(C.refusalReceiptNote(refused).contains("not retried") || C.refusalReceiptNote(refused).contains("다시 시도하지 않음"), "receipt note")
    let heldRefusal = try C.decodeSnapshot(snapshot(.held, "catalog_failed", .init(kind: "exceeds_bound", message: "RCC native catalog exceeds bounded capacity; no profiles discarded")))
    try check(C.ownerRefusalText(heldRefusal)?.contains("exceeds bounded capacity") == true, "builder failure: its sentence, held")
    for bad in [snapshot(.held, "intent_unresolved", .init(kind: "intent_unresolved", message: sentence)),
                snapshot(.failed, "catalog_failed", .init(kind: "exceeds_bound", message: "x")),
                snapshot(.failed, "intent_unresolved", .init(kind: "quota_zero", message: "x"))] {
        try check((try? C.decodeSnapshot(bad)) == nil, "an inconsistent refusal is rejected")
    }
    let quotaHold = try C.decodeSnapshot(snapshot(.held, "no_routable_candidate:quota_zero", nil))
    let constraintHold = try C.decodeSnapshot(snapshot(.held, "explicit_constraint_unavailable", nil))
    try check(C.ownerRefusalText(quotaHold) == nil && C.ownerRefusalText(constraintHold) == nil, "real holds carry no refusal text")
    print("Release 3c Claude CLI and refusal fixtures: \(checks) checks passed")
}
