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
    let safe: (String) -> Bool = { $0.count <= 128 && $0.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:\[\]-]*$"#, options: .regularExpression) != nil }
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
        "claude-fable-5-1[1m]|claude-fable-5-1[1m]|\(all)|claude-fable-5-1", "claude-fable-5-1|claude-fable-5-1[1m]|\(all)|claude-fable-5-1",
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
    try check(Set(union.dropFirst(primaryRows.count).map(\.model)) == ["claude-fable-5-2[1m]", "claude-fable-5-2", "claude-haiku-5-5"] &&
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

    // B2/B8: pins file and verification.
    func pins(_ list: [ClaudeCLI.Pin]) -> Data { try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: list)) }
    let pin290 = ClaudeCLI.Pin(version: "2.1.290", path: p290.path, sha256: p290.sha256, teamID: "Q6L2SF6YDW", primary: true)
    let pin325 = ClaudeCLI.Pin(version: "2.1.325", path: s325.path, sha256: s325.sha256, teamID: "Q6L2SF6YDW", primary: false)
    var disk = [p290.path: (p290.sha256, "2.1.290", "Q6L2SF6YDW"), s325.path: (s325.sha256, "2.1.325", "Q6L2SF6YDW")]
    func measurer() -> ClaudeCLI.Measurer {
        let snapshot = disk
        return .init(sha256: { snapshot[$0]?.0 }, version: { snapshot[$0]?.1 }, teamID: { snapshot[$0]?.2 })
    }
    let ok = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), measure: measurer())
    try check(ok.primary == p290 && ok.secondaries == [s325] && ok.diagnostics.isEmpty, "both pins verify")
    try check(ClaudeCLI.resolve(pinsData: nil, measure: measurer()).fallback, "no pins file: base lookup")
    disk[s325.path] = (String(repeating: "c", count: 64), "2.1.325", "Q6L2SF6YDW")
    let badSecondary = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), measure: measurer())
    try check(badSecondary.primary == p290 && badSecondary.secondaries.isEmpty &&
              badSecondary.diagnostics.contains("claude pin 2.1.325: sha256 mismatch"), "secondary hash mismatch drops only it")
    disk[p290.path] = nil
    let badPrimary = ClaudeCLI.resolve(pinsData: pins([pin290, pin325]), measure: measurer())
    try check(badPrimary.fallback && badPrimary.diagnostics.contains("claude pin 2.1.290: file missing"), "missing primary: base lookup")
    disk[p290.path] = (p290.sha256, "2.1.290", "ABCDEFGHIJ")
    try check(ClaudeCLI.resolve(pinsData: pins([pin290]), measure: measurer()).fallback, "wrong Team ID: base lookup")
    try check(ClaudeCLI.resolve(pinsData: Data("{".utf8), measure: measurer()).fallback &&
              ClaudeCLI.resolve(pinsData: pins([pin325]), measure: measurer()).fallback, "malformed / no primary: base lookup")

    // B4: resume across binaries.
    let moved = ClaudeCLI.Binary(path: "/elsewhere/claude", version: "2.1.290", sha256: p290.sha256, primary: true)
    try check(!ClaudeCLI.mayResume(sessionBinary: p290, rowBinary: s325) && !ClaudeCLI.mayResume(sessionBinary: s325, rowBinary: p290),
              "a session never resumes on another binary")
    try check(ClaudeCLI.mayResume(sessionBinary: p290, rowBinary: moved), "same version and hash at another path resumes")
    try check(ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: p290) && !ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: s325) &&
              ClaudeCLI.mayResume(sessionBinary: nil, rowBinary: nil), "pre-3c sessions resume only on the primary or the base lookup")

    // B5: reported ids, substitution, record-only identity.
    try check(ClaudeCLI.reportedModels(["modelUsage": [String: Any]()]) == nil && ClaudeCLI.reportedModels([:]) == nil, "empty usage is unknown")
    let reported = ClaudeCLI.reportedModels(["modelUsage": ["claude-fable-5-2[1m]": [:], "claude-haiku-4-5-20251001": [:]]])
    try check(reported == ["claude-fable-5-2", "claude-haiku-4-5-20251001"], "reported ids, suffix stripped")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-fable-5-1", reported: reported) == true, "fable 5.1 asked, 5.2 reported: substituted")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-fable-5-2[1m]", reported: reported) == false, "auxiliary Haiku is not a substitution")
    try check(ClaudeCLI.modelSubstituted(requested: "claude-opus-5-5", reported: ["claude-haiku-4-5-20251001"]) == false &&
              ClaudeCLI.modelSubstituted(requested: "claude-opus-5-5", reported: nil) == nil, "other family only / unknown")
    let identity = RCCRuntimeContract.CLIIdentity(cliVersion: "2.1.290", cliSHA256: p290.sha256, requestedModel: "claude-fable-5-1", reportedModels: nil)
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(identity)) as! [String: Any]
    try check(encoded["reported"] as? String == "unknown" && encoded["model_substituted"] == nil &&
              encoded["requested_model"] as? String == "claude-fable-5-1", "cli_identity wire shape")

    // B6: the saved weekly-limit refusal (probe-a: exit 1, is_error true, subtype success).
    let probeA: [String: Any] = ["type": "result", "subtype": "success", "is_error": true, "api_error_status": 429,
        "permission_denials": [Any](), "modelUsage": [String: Any](),
        "result": "You've hit your weekly limit · resets Nov 22 at 4pm (America/Los_Angeles)"]
    try check(BackendRecovery.claudeQuotaFailure(status: 1, object: probeA), "probe-a is a quota failure (is_error, not subtype)")
    try check(BackendRecovery.claudeQuotaScope(status: 1, object: probeA, dispatchedModel: "claude-fable-5-1") == .account,
              "probe-a is account-wide (the whole Claude pool)")
    let now = ISO8601DateFormatter().date(from: "2026-11-18T02:30:00Z")!
    let reset = ClaudeQuotaBackoff.statedReset(in: probeA["result"] as! String, now: now)
    try check(reset == ISO8601DateFormatter().date(from: "2026-11-23T00:00:00Z"), "reset Nov 22 4pm PT = Nov 23 00:00Z: \(String(describing: reset))")
    try check(ClaudeQuotaBackoff.statedReset(in: "You've hit your session limit · resets 7pm (America/Los_Angeles)", now: now) ==
              ISO8601DateFormatter().date(from: "2026-11-18T03:00:00Z"), "time-only reset")
    try check(ClaudeQuotaBackoff.statedReset(in: "You've hit your limit", now: now) == nil, "no stated reset")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("os1-3c-backoff-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: now, resetsAt: reset)
    let url = dir.appendingPathComponent(ClaudeQuotaBackoff.defaultURL.lastPathComponent)
    try check(ClaudeQuotaBackoff.active(at: url, now: now.addingTimeInterval(3_600)) != nil &&
              ClaudeQuotaBackoff.active(at: url, now: reset!.addingTimeInterval(1)) == nil &&
              ClaudeQuotaBackoff.lastAccountRejection(at: url, now: now.addingTimeInterval(3_600)) == now, "backoff lasts until the stated reset")
    try RCCNativeAttemptOutcome.recordClaudeBackoff(.account, directory: dir, now: now, resetsAt: nil)
    try check(ClaudeQuotaBackoff.active(at: url, now: now.addingTimeInterval(301)) == nil, "no stated reset: the 300 s cooldown as before")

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
