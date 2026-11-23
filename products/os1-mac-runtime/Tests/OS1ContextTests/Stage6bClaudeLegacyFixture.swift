import Foundation
import OS1Context

/// Release 6b (STAGE6-PLAN S6-5 Path 1, S6-10; IMPLEMENT-BRIEF-6B C1, C2).
/// C1: OS-1's inventory probe passes the S6-5 `modelPicker` lineup; the CLI
/// lists the legacy models as lineup rows after its built-in rows. Checked on
/// the F6-C0 signed-in probes (Tests/Fixtures/claude-cli-lineup, both accounts
/// and both pinned binaries, without and with the lineup): 2.1.290 lists 7
/// lineup rows (Haiku 4.5 is its built-in `haiku`), 2.1.325 lists 8; the
/// built-in rows are byte-identical with and without the lineup; R9's raw list
/// (`listedIDs`) is unchanged; a lineup id the CLI drops is "not listed", never
/// an error. C2: a Claude model refusal before any work (the seven Claude Code
/// request-error families) writes an account-keyed receipt with a time to live,
/// excludes only that account's row, and reports `native_model_unavailable`.
func runStage6bClaudeLegacyFixtures() throws {
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "Stage6bClaudeLegacyFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    try runStage6bLineupFixtures(check: check)
    try runStage6bRefusalFixtures(check: check)
    try runStage6bOrderFixtures(check: check)
    print("Stage 6b Claude legacy (lineup, refusal path, legacy order): \(checks) checks OK")
}

// MARK: C1, the lineup on the F6-C0 signed-in probes

private func runStage6bLineupFixtures(check: (Bool, String) throws -> Void) throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let fixtures = root.appendingPathComponent("Fixtures/claude-cli-lineup")
    let sources = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("SOURCES.json"))) as! [String: Any]
    let files = sources["files"] as! [String: [String: Any]]
    func safe(_ id: String) -> Bool { ClaudeCLI.isRecordableModelID(id) || id.hasSuffix("]") }
    /// The probe's `models` rows and response body, read as `ModelAvailability` reads them.
    func probe(_ run: String) throws -> (rows: [[String: Any]], body: [String: Any]) {
        let name = run + ".stdout.jsonl"
        let data = try Data(contentsOf: fixtures.appendingPathComponent(name))
        try check(RCCRuntimeContract.digest(data) == files[name]?["sha256"] as? String, "\(name): the fixture bytes are the recorded F6-C0 probe")
        for line in data.split(separator: 10) {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  message["type"] as? String == "control_response", let response = message["response"] as? [String: Any],
                  response["subtype"] as? String == "success", let body = response["response"] as? [String: Any],
                  let rows = body["models"] as? [[String: Any]] else { continue }
            return (rows, body)
        }
        throw NSError(domain: "Stage6bClaudeLegacyFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(name): no inventory"])
    }
    func json(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data() }

    // The S6-5 string, byte for byte the F6-C0 probes' argv tail.
    for (name, file) in files where file["lineup"] as? Bool == true {
        try check(file["argv_tail"] as? [String] == ClaudeCLI.lineupArguments, "\(name): the probe passed exactly ClaudeCLI.lineupArguments")
    }
    let settings = try JSONSerialization.jsonObject(with: Data(ClaudeCLI.lineupSettings.utf8)) as! [String: Any]
    let options = ((settings["modelPicker"] as? [String: Any])?["options"] as? [[String: Any]])?.compactMap { $0["model"] as? String }
    try check(options == ClaudeCLI.lineupIDs && ClaudeCLI.lineupIDs.last == "claude-haiku-4-5-20251001" &&
              !ClaudeCLI.lineupIDs.contains("claude-fable-5-1") && !ClaudeCLI.lineupIDs.contains("claude-fable-5-2"),
              "the lineup: the 8 S6-5 ids, Haiku 4.5 last, never a reference or a successor")
    try check(Set(ClaudeCLI.lineupIDs.dropLast()) == ModelTiers.legacyFromFamilyWords.filter { $0.hasPrefix("claude-") },
              "the lineup's 7 legacy ids are S6-3's Claude legacy set")

    let documented: [String: [String]] = ["claude-fable-5": ["low", "medium", "high", "xhigh", "max"],
        "claude-opus-5": ["low", "medium", "high", "xhigh", "max"], "claude-opus-4-8": ["low", "medium", "high", "xhigh", "max"],
        "claude-opus-4-7": ["low", "medium", "high", "xhigh", "max"], "claude-opus-4-6": ["low", "medium", "high", "max"],
        "claude-sonnet-5": ["low", "medium", "high", "xhigh", "max"], "claude-sonnet-4-6": ["low", "medium", "high", "max"],
        "claude-haiku-4-5-20251001": ["none"]]
    var primaries: [String: (lineup: [ClaudeNativeRow], plain: [ClaudeNativeRow], raw: [[String: Any]])] = [:]
    for account in ["lua", "claude-2"] {
        var byBinary: [String: [ClaudeNativeRow]] = [:], plainByBinary: [String: [ClaudeNativeRow]] = [:]
        for version in ["2.1.290", "2.1.325"] {
            let binary = ClaudeCLI.Binary(path: "/fixture/cli/claude/\(version)/claude", version: version,
                                          sha256: String(repeating: version == "2.1.290" ? "a" : "b", count: 64), primary: version == "2.1.290")
            let with = try probe("\(account)-\(version)-lineup"), without = try probe("\(account)-\(version)-no-lineup")
            let label = "\(account) \(version)"
            let lineup = ClaudeCLI.lineupRowIndices(with.rows)
            let expected = version == "2.1.290" ? 7 : 8
            try check(lineup.count == expected && ClaudeCLI.lineupRowIndices(without.rows).isEmpty,
                      "\(label): \(expected) lineup rows with the lineup, none without (\(lineup.count))")
            // Built-in rows byte-identical with and without the lineup, and before every lineup row.
            let builtIn = with.rows.indices.filter { !lineup.contains($0) }.map { with.rows[$0] }
            try check(json(builtIn) == json(without.rows), "\(label): the built-in rows are byte-identical with and without the lineup")
            try check(lineup.min() == builtIn.count, "\(label): every lineup row follows every built-in row")
            let rows = ClaudeCLI.rows(with.rows, binary: binary, isSafe: safe)
            let plain = ClaudeCLI.rows(without.rows, binary: binary, isSafe: safe)
            try check(rows.filter { $0.listedBy == nil } == plain, "\(label): ClaudeCLI.rows' built-in rows are unchanged")
            let lineupRows = rows.filter { $0.listedBy == ClaudeCLI.listedByLineup }
            let wanted = version == "2.1.290" ? Array(ClaudeCLI.lineupIDs.dropLast()) : ClaudeCLI.lineupIDs
            try check(lineupRows.map(\.model) == wanted && lineupRows.map(\.invocation) == wanted &&
                      lineupRows.allSatisfy { $0.resolvedModel == $0.model && $0.binary == binary },
                      "\(label): each lineup row is known by its own id only (no family word) and keeps its binary")
            try check(lineupRows.allSatisfy { documented[$0.model] == $0.efforts },
                      "\(label): lineup efforts are the documented table (Opus/Sonnet 4.6 without xhigh; Haiku 4.5 none)")
            try check(ClaudeCLI.listedIDs(with.rows) == ClaudeCLI.listedIDs(without.rows) && ClaudeCLI.listedIDs(with.rows) != nil,
                      "\(label): R9's raw list (built-in rows only) is unchanged by the lineup")
            let report = ClaudeCLI.lineupReport(rows: with.rows, body: with.body)
            try check(report.lineupRows == wanted && report.missing.isEmpty && report.disabled.isEmpty && report.unavailable == nil &&
                      report.coveredByBuiltIn == (version == "2.1.290" ? ["claude-haiku-4-5-20251001"] : []) &&
                      report.listed == ClaudeCLI.lineupIDs && report.diagnostics(version: version).isEmpty,
                      "\(label): the lineup report lists every id (no disabled, no unavailable key)")
            byBinary[version] = rows; plainByBinary[version] = plain
            if version == "2.1.290" { primaries[account] = (rows, plain, with.rows) }
            // A lineup id the CLI drops (an entitlement deny, an absent or a disabled model): not listed, never an error.
            let dropped = with.rows.filter { $0["value"] as? String != "claude-opus-4-8" }
            let droppedRows = ClaudeCLI.rows(dropped, binary: binary, isSafe: safe)
            let droppedReport = ClaudeCLI.lineupReport(rows: dropped, body: with.body)
            try check(!droppedRows.contains { $0.model == "claude-opus-4-8" } && droppedRows.count == rows.count - 1 &&
                      droppedReport.missing == ["claude-opus-4-8"] && ClaudeCLI.listedIDs(dropped) == ClaudeCLI.listedIDs(with.rows) &&
                      droppedReport.diagnostics(version: version) == ["claude cli: \(version) lineup: not listed: claude-opus-4-8"],
                      "\(label): a dropped lineup id is not listed (a diagnostic), the rest and R9 unchanged")
        }
        // The two-binary union: the built-in part is exactly the base build's; lineup rows follow, from the primary.
        let served = ClaudeCLI.served(primary: byBinary["2.1.290"]!, secondaries: [byBinary["2.1.325"]!])
        let base = ClaudeCLI.served(primary: plainByBinary["2.1.290"]!, secondaries: [plainByBinary["2.1.325"]!])
        try check(Array(served.rows.prefix(base.rows.count)) == base.rows && served.diagnostics == base.diagnostics,
                  "\(account): the union's built-in rows and diagnostics are unchanged")
        let added = Array(served.rows.dropFirst(base.rows.count))
        try check(added.map(\.model) == Array(ClaudeCLI.lineupIDs.dropLast()) && added.allSatisfy { $0.binary?.version == "2.1.290" && $0.listedBy == ClaudeCLI.listedByLineup },
                  "\(account): 7 lineup rows follow, served by the primary; Haiku 4.5 stays the primary's built-in haiku")
        let ranks = ModelInventoryRanks.ranks(served.rows), baseRanks = ModelInventoryRanks.ranks(base.rows)
        let lastBase = baseRanks.values.max() ?? -1
        try check(baseRanks.allSatisfy { ranks[$0.key] == $0.value } && added.allSatisfy { (ranks[$0.model] ?? -1) > lastBase },
                  "\(account): every existing row keeps its rank; lineup rows rank after them")
        // The base lookup (no pins) puts lineup rows after the built-in rows too.
        // Its built-in part (and its F11 drops: claude-2's 2.1.290 lists Fable
        // 5.2, which needs 2.1.321) is exactly what it served without the lineup.
        let lookup = ClaudeCLI.served(lookup: Array(byBinary["2.1.290"]!.reversed()), version: "2.1.290")
        let plainLookup = ClaudeCLI.served(lookup: Array(plainByBinary["2.1.290"]!.reversed()), version: "2.1.290")
        try check(Array(lookup.rows.prefix(plainLookup.rows.count)) == plainLookup.rows &&
                  lookup.rows.prefix { $0.listedBy == nil }.count == plainLookup.rows.count &&
                  lookup.diagnostics == plainLookup.diagnostics && lookup.rows.count == plainLookup.rows.count + 7 &&
                  lookup.rows.suffix(7).allSatisfy { $0.listedBy == ClaudeCLI.listedByLineup },
                  "\(account): the base lookup serves built-in rows first, then the lineup")
        try check((account == "claude-2") == !plainLookup.diagnostics.isEmpty &&
                  plainLookup.diagnostics.allSatisfy { $0.hasPrefix("claude cli: claude-fable-5-2 needs Claude Code 2.1.321") },
                  "\(account): the base lookup's F11 drop (claude-2's Fable 5.2 under 2.1.290) is unchanged")
    }
    // A server-pushed haiku flip on the primary (the guard Haiku 4.5 joins the lineup for): its own lineup row appears.
    var flipped = primaries["lua"]!.raw
    let haikuIndex = flipped.firstIndex { $0["value"] as? String == "haiku" }!
    flipped[haikuIndex]["resolvedModel"] = "claude-haiku-5-5"
    flipped.append(["value": "claude-haiku-4-5-20251001", "resolvedModel": "claude-haiku-4-5-20251001", "description": "Custom model"])
    let flipRows = ClaudeCLI.rows(flipped, binary: nil, isSafe: safe)
    try check(flipRows.contains { $0.model == "claude-haiku-4-5-20251001" && $0.listedBy == ClaudeCLI.listedByLineup && $0.efforts == ["none"] } &&
              !flipRows.contains { $0.model == "haiku" && $0.listedBy != nil },
              "a flipped haiku: Haiku 4.5's own lineup row (effort none), never the family word")
    // disabled / unavailable keys are recorded verbatim (bounded), never an error; a disabled lineup row is not offered.
    var flagged = primaries["lua"]!.raw
    flagged[flagged.count - 1]["disabled"] = true
    let flaggedReport = ClaudeCLI.lineupReport(rows: flagged, body: ["unavailable": ["claude-opus-4-6": "account"]])
    try check(flaggedReport.disabled == [#"{"disabled":true,"value":"claude-sonnet-4-6"}"#] &&
              flaggedReport.unavailable == #"{"claude-opus-4-6":"account"}"# && flaggedReport.missing == ["claude-sonnet-4-6"] &&
              flaggedReport.diagnostics(version: "2.1.290") == ["claude cli: 2.1.290 lineup: not listed: claude-sonnet-4-6",
                                                                "claude cli: 2.1.290 lineup: disabled/unavailable keys recorded verbatim in status.json"] &&
              (flaggedReport.json["unavailable"] as? String) == flaggedReport.unavailable,
              "disabled and unavailable keys are recorded verbatim")
    try check(!ClaudeCLI.rows(flagged, binary: nil, isSafe: safe).contains { $0.model == "claude-sonnet-4-6" },
              "a disabled lineup row is not offered")
    // The host passes the lineup on the inventory probe only (never the usage probe).
    let host = try String(contentsOf: root.deletingLastPathComponent().appendingPathComponent("Sources/OS1/ModelAvailability.swift"), encoding: .utf8)
    let inventory = host.components(separatedBy: "Stage 6b (S6-5 Path 1): plus the legacy lineup, byte for byte.")
    try check(inventory.count == 2 && inventory[1].prefix(600).contains("+ ClaudeCLI.lineupArguments, input: input"),
              "ModelAvailability: the inventory probe appends ClaudeCLI.lineupArguments")
    // One argv carries it (the doc comment above the probe names it in backticks).
    try check(host.components(separatedBy: "+ ClaudeCLI.lineupArguments").count == 2 &&
              host.components(separatedBy: "ClaudeCLI.lineupArguments").count - 1 ==
                host.components(separatedBy: "`ClaudeCLI.lineupArguments`").count &&
              host.contains("ClaudeCLIHost.recordLineup(lineups, account: statusAccount)"),
              "ModelAvailability: the lineup is passed once (not to the get_usage probe) and each binary's report is recorded")
}

/// The native-row ranks the host computes (`ModelAvailability.nativeRowRanks`), restated over `ClaudeNativeRow`.
private enum ModelInventoryRanks {
    static func ranks(_ native: [ClaudeNativeRow]) -> [String: Int] {
        var rows: [String] = [], ranks: [String: Int] = [:]
        for entry in native {
            let row = (entry.binary.map { $0.version + "|" } ?? "") + entry.invocation
            if !rows.contains(row) { rows.append(row) }
            if ranks[entry.model] == nil { ranks[entry.model] = rows.firstIndex(of: row) }
        }
        return ranks
    }
}

// MARK: C2, the refusal path

private func runStage6bRefusalFixtures(check: (Bool, String) throws -> Void) throws {
    typealias C = RCCRuntimeContract
    typealias O = RCCNativeAttemptOutcome
    // The seven families, in the error reference's own words (code.claude.com/docs/en/errors.md, 2026-11-22).
    let texts: [(ClaudeModelRefusal, String)] = [
        (.selectedModelIssue, "There's an issue with the selected model (claude-opus-4-8). It may not exist or you may not have access to it. Run --model to pick a different model."),
        (.notRecognizedModelID, "Model \"Sonnet5\" is not a recognized model id. Did you mean 'claude-sonnet-5'?"),
        (.modelNotFound, "Model 'claude-opus-9' not found"),
        (.couldNotConfirm, "Couldn't confirm model \"claude-sonnet-5\" with the API. Try again, or run /model to see available models."),
        (.unsupportedByCLI, "API Error: 400 Claude Code 2.1.219 does not support this model; version 2.1.255 or newer is required. Run 'claude update', or update the Claude desktop app, then try again."),
        (.organizationRestricted, "Model \"claude-opus-4-8\" is restricted by your organization's settings. Run /model to choose a different model."),
        (.notAvailable, "Model 'claude-opus-4-6' is not available. Your organization restricts model selection.")]
    for (family, text) in texts {
        try check(BackendRecovery.claudeModelRefusal(in: text) == family, "family \(family.rawValue) is read verbatim")
        try check(BackendRecovery.claudeModelRefusal(in: text.replacingOccurrences(of: "'", with: "’")) == family,
                  "family \(family.rawValue): curly apostrophes too")
    }
    try check(Set(texts.map(\.0)) == Set(ClaudeModelRefusal.allCases), "every family is covered")
    for other in ["You've hit your weekly limit · resets 4pm", "Claude Opus is not available with the Claude Pro plan.",
                  "The model said: there's an issue with the selected model", "API Error: 500 internal error", "",
                  "Done. Model 'x' not found in the dataset is handled now."] {
        try check(BackendRecovery.claudeModelRefusal(in: other) == nil, "not a family (a family only at the start of a line): \(other)")
    }
    // Protocol error data only: a successful answer quoting the words is no refusal.
    try check(BackendRecovery.claudeModelRefusal(status: 0, object: ["is_error": false, "result": texts[0].1]) == nil &&
              BackendRecovery.claudeModelRefusal(status: 0, object: ["is_error": true, "result": texts[0].1, "permission_denials": ["x"]]) == nil &&
              BackendRecovery.claudeModelRefusal(status: 1, object: ["errors": [texts[2].1]]) == .modelNotFound,
              "only a failed result without a permission denial states a refusal")

    // The stream proof: before any work, and only then.
    let session = "8d3f2c4e-1a2b-4c5d-9e8f-0a1b2c3d4e5f"
    let zero: [String: Any] = ["input_tokens": 0, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]
    func synthetic(_ text: String) -> [String: Any] {
        ["type": "assistant", "session_id": session, "is_api_error_message": true, "error": "invalid_request",
         "message": ["id": "refusal", "model": "<synthetic>", "usage": zero, "content": [["type": "text", "text": text]]]]
    }
    func result(_ text: String, turns: Int = 1, usage: [String: Any]? = nil) -> [String: Any] {
        ["type": "result", "session_id": session, "is_error": true, "num_turns": turns, "permission_denials": [],
         "usage": usage ?? zero, "result": text]
    }
    let setupHook: [String: Any] = ["type": "system", "subtype": "hook_response", "hook_event": "SessionStart", "session_id": session]
    let taskHook: [String: Any] = ["type": "system", "subtype": "hook_response", "hook_event": "PreToolUse", "session_id": session]
    let work: [String: Any] = ["type": "assistant", "session_id": session,
        "message": ["id": "m1", "model": "claude-sonnet-4-6", "usage": ["input_tokens": 9, "output_tokens": 4],
                    "content": [["type": "text", "text": "Working on it."]]]]
    let tool: [String: Any] = ["type": "assistant", "session_id": session,
        "message": ["id": "m2", "content": [["type": "tool_use", "id": "toolu_1", "name": "Read", "input": ["file_path": "/tmp/x"]]]]]
    func stream(_ events: [[String: Any]]) throws -> ExecutionStream {
        let s = ExecutionStream(claudeSessionID: session)
        for e in events { s.ingestClaude(try JSONSerialization.data(withJSONObject: e) + Data([10])) }
        s.finishClaude(); return s
    }
    for (family, text) in texts {
        let clean = try stream([setupHook, synthetic(text), result(text)])
        try check(clean.claudeModelRefusedBeforeExecution(sessionID: session) == family &&
                  clean.claudeModelRefusedBeforeAnyWork(sessionID: session) == family &&
                  !clean.claudeQuotaRejectedBeforeExecution(sessionID: session),
                  "\(family.rawValue): refused before any work (session setup hooks do not count), never a quota refusal")
        try check(try stream([result(text)]).claudeModelRefusedBeforeExecution(sessionID: session) == family,
                  "\(family.rawValue): the result alone proves it")
        // The same words after work started are never a refusal (the restriction notice also names a substitute the session runs on).
        for (label, events) in [("model output", [work, result(text)]), ("a tool call", [tool, result(text)]),
                                ("usage spent", [synthetic(text), result(text, usage: ["input_tokens": 3, "output_tokens": 0,
                                    "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0])]),
                                ("two turns", [synthetic(text), result(text, turns: 2)]),
                                ("two results", [synthetic(text), result(text), result(text)])] {
            try check(try stream(events).claudeModelRefusedBeforeExecution(sessionID: session) == nil,
                      "\(family.rawValue) after \(label): not a refusal")
        }
        try check(try stream([synthetic(text), result(text)]).claudeModelRefusedBeforeExecution(sessionID: "11111111-2222-4333-8444-555555555555") == nil,
                  "\(family.rawValue): another session's result proves nothing")
        let hooked = try stream([taskHook, synthetic(text), result(text)])
        try check(hooked.claudeModelRefusedBeforeExecution(sessionID: session) == family && hooked.claudeModelRefusedBeforeAnyWork(sessionID: session) == nil,
                  "\(family.rawValue): a task hook before the refusal leaves a write unattested")
    }
    var success = result(texts[0].1); success["is_error"] = false
    try check(try stream([success]).claudeModelRefusedBeforeExecution(sessionID: session) == nil, "a successful result quoting the words is no refusal")

    // The receipt: (account, binary version, model), a time to live, per account.
    let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("os1-6b-refusal-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let lua = "c1d2e3f4-0001-4a4d-8b24-000000000001", two = "f5e6d7c8-0002-4e0e-9ff5-000000000002"
    let at = Date(timeIntervalSince1970: 1_795_000_000)
    try ClaudeModelUnavailable.record(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8[1m]", family: .selectedModelIssue,
                                      directory: directory, now: at.addingTimeInterval(0.6))
    let receipt = ClaudeModelUnavailable.active(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8", directory: directory, now: at.addingTimeInterval(1))
    try check(receipt?.model == "claude-opus-4-8" && receipt?.family == .selectedModelIssue && receipt?.observedAt == at &&
              receipt?.retryAfter == at.addingTimeInterval(ClaudeModelUnavailable.ttl), "the receipt names the base id and its 6 h time to live")
    try check(ClaudeModelUnavailable.active(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8", directory: directory,
                                            now: at.addingTimeInterval(ClaudeModelUnavailable.ttl - 1)) != nil &&
              ClaudeModelUnavailable.active(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8", directory: directory,
                                            now: at.addingTimeInterval(ClaudeModelUnavailable.ttl)) == nil &&
              ClaudeModelUnavailable.active(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8", directory: directory,
                                            now: at.addingTimeInterval(-1)) == nil,
              "TTL: active until it expires, never before it was observed")
    try ClaudeModelUnavailable.record(account: two, binaryVersion: "2.1.290", model: "claude-sonnet-5", family: .couldNotConfirm,
                                      directory: directory, now: at)
    try check(ClaudeModelUnavailable.active(account: two, binaryVersion: "2.1.290", model: "claude-sonnet-5", directory: directory,
                                            now: at.addingTimeInterval(599)) != nil &&
              ClaudeModelUnavailable.active(account: two, binaryVersion: "2.1.290", model: "claude-sonnet-5", directory: directory,
                                            now: at.addingTimeInterval(600)) == nil, "the CLI's own check timeout lives 10 minutes")
    let rows: [(model: String, resolved: String, binaryVersion: String?)] = [("claude-opus-4-8", "claude-opus-4-8", "2.1.290"),
        ("claude-opus-5", "claude-opus-5", "2.1.290"), ("claude-sonnet-5", "claude-sonnet-5", "2.1.290")]
    let now = at.addingTimeInterval(10)
    try check(ClaudeModelUnavailable.unavailableModels(account: lua, rows: rows, directory: directory, now: now) == ["claude-opus-4-8"] &&
              ClaudeModelUnavailable.unavailableModels(account: two, rows: rows, directory: directory, now: now) == ["claude-sonnet-5"],
              "per-account isolation: each account reads only its own receipts")
    try check(ClaudeModelUnavailable.unavailableModels(account: lua, rows: [("claude-opus-4-8", "claude-opus-4-8", "2.1.325")],
                                                       directory: directory, now: now).isEmpty &&
              ClaudeModelUnavailable.unavailableModels(account: lua, rows: [("claude-opus-4-8", "claude-opus-4-8", nil)],
                                                       directory: directory, now: now).isEmpty,
              "another binary's row of the same model is untouched")
    try check(ClaudeModelUnavailable.url(account: "", binaryVersion: "2.1.290", model: "x", directory: directory) == nil &&
              ClaudeModelUnavailable.url(account: "a|b", binaryVersion: "2.1.290", model: "x", directory: directory) == nil &&
              ClaudeModelUnavailable.url(account: lua, binaryVersion: "../x", model: "x", directory: directory) == nil,
              "a key part that cannot name a receipt names none")
    let file = ClaudeModelUnavailable.url(account: lua, binaryVersion: "2.1.290", model: "claude-opus-4-8", directory: directory)!
    try check((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              "the receipt is private (0600)")

    // The builder: lua's refusal excludes lua's row only (model_unavailable); claude-2's row stays.
    typealias B = RCCNativeCatalogBuilder
    let request = "Explain this function"
    let profiles: [B.Profile] = [.init(action: "cl_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
                                 .init(action: "cl_opus48_max", provider: "claude", model: "claude-opus-4-8", effort: "max"),
                                 .init(action: "cl_opus55_max", provider: "claude", model: "claude-opus-5-5", effort: "max")]
    let models: [B.ClaudeModel] = [.init(model: "claude-opus-5-5", supportedEfforts: ["max"], nativeRank: 0, resolvedModel: "claude-opus-5-5"),
                                   .init(model: "claude-opus-4-8", supportedEfforts: ["high", "max"], nativeRank: 5, resolvedModel: "claude-opus-4-8")]
    func input(lua unavailable: Set<String>) -> B.Input {
        var value = B.Input(taskID: "task-6b", requestSHA256: C.digest(Data(request.utf8)), request: request, providerPreference: "claude",
            requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
            now: now, showCodex: true, chatLaneEligible: false, profiles: profiles)
        value.auth = ["claude": .subscription]
        value.accountIDs = ["claude": lua]
        value.claudeAccounts = [.init(id: lua, label: "lua", auth: .subscription, models: models, unavailableModels: unavailable),
                                .init(id: two, label: "claude-2", auth: .subscription, models: models)]
        return value
    }
    let open = try B.build(input(lua: []))
    let refusedBuild = try B.build(input(lua: ["claude-opus-4-8"]))
    func legacy(_ output: B.Output, _ account: String) -> Int {
        output.candidates.filter { $0["model"] as? String == "claude-opus-4-8" && $0["account_id"] as? String == account }.count
    }
    try check(legacy(open, lua) > 0 && legacy(open, two) == legacy(open, lua), "both accounts offer Opus 4.8 without a receipt")
    try check(legacy(refusedBuild, lua) == 0 && legacy(refusedBuild, two) == legacy(open, two) &&
              refusedBuild.candidates.contains { $0["model"] as? String == "claude-opus-5-5" && $0["account_id"] as? String == lua },
              "a lua refusal hides lua's Opus 4.8 rows only: claude-2's stay, lua's other models stay")
    try check(refusedBuild.exclusions.contains { $0.provider == "claude" && $0.reason == "model_unavailable" },
              "the refused rows are recorded model_unavailable")
    var single = input(lua: []); single.claudeAccounts = []; single.claudeModels = models; single.claudeUnavailableModels = ["claude-opus-4-8"]
    try check(try B.build(single).candidates.allSatisfy { $0["model"] as? String != "claude-opus-4-8" }, "one account: the same exclusion")

    // The adapter's report: like a quota refusal before execution, with its own reason.
    let read = O.failure(knownFinishedCandidate: false, dispatched: true, scope: .readOnly, quotaRejectedBeforeExecution: false,
                         workspaceUnchanged: true, modelRefusedBeforeExecution: true)
    try check(read == .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: O.nativeModelUnavailable),
              "a read-only model refusal is not dispatched, no effects, native_model_unavailable")
    try check(O.failure(knownFinishedCandidate: false, dispatched: true, scope: .readOnly, quotaRejectedBeforeExecution: false,
                        workspaceUnchanged: false, modelRefusedBeforeExecution: true).error == O.outcomeUncertain &&
              O.failure(knownFinishedCandidate: true, dispatched: true, scope: .readOnly, quotaRejectedBeforeExecution: false,
                        workspaceUnchanged: true, modelRefusedBeforeExecution: true).status == .succeeded,
              "without the workspace part of the proof, or with a finished candidate, the existing report stands")
    let before = C.digest(Data("the execution workspace".utf8))
    let attestation = O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false,
                                     staged: false, stagedDiscarded: false, before: before, after: before)
    try check(O.failure(knownFinishedCandidate: false, dispatched: true, scope: .workspaceWrite, quotaRejectedBeforeExecution: false,
                        workspaceUnchanged: false, writeRefusal: attestation, modelRefusedBeforeExecution: true).error == O.nativeModelUnavailable &&
              O.failure(knownFinishedCandidate: false, dispatched: true, scope: .workspaceWrite, quotaRejectedBeforeExecution: false,
                        workspaceUnchanged: false, modelRefusedBeforeExecution: true).status == .effectsUncertain,
              "a write moves only with the host's attestation; without it, effects uncertain")
    try check(RCCNativePreparation.preserveFailureBoundary(read, knownFinishedCandidate: false, dispatched: false,
                                                           catalogProvedUnavailable: false) == read,
              "the failure boundary keeps the reason")
    // The record contract (Swift's; Core's in openclaw-rcc-model-unavailable.test.mjs).
    let claudeRead = C.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: lua, model: "claude-opus-4-8", effort: .high,
        tools: ["read", "execute"], scope: .readOnly, permissionProfile: .readOnly, quotaPool: .anthropicShared,
        quotaPoolAccount: lua, allowedPaths: [], configurationSHA256: String(repeating: "a", count: 64))
    var claudeWrite = claudeRead; claudeWrite.scope = .workspaceWrite; claudeWrite.permissionProfile = .workspaceWrite
    claudeWrite.tools = ["read", "write", "execute"]; claudeWrite.allowedPaths = ["**"]
    func record(_ config: C.ExactConfig, stage: C.DispatchStage = .notDispatched, refusal: C.WriteRefusal? = nil) -> C.ExecutionRecord {
        var value = C.ExecutionRecord(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            configurationSHA256: config.configurationSHA256, selectedConfig: config, acknowledgedConfig: nil, observedConfig: nil,
            status: .failed, output: nil, executionVerified: false, taskVerified: false, taskQuality: .unverified,
            parityState: .unverified, nativeReceipt: "/private/fixture/receipt.json", sideEffects: .none, usage: nil,
            error: O.nativeModelUnavailable, dispatchStage: stage)
        value.writeRefusal = refusal
        return value
    }
    func valid(_ value: C.ExecutionRecord) -> Bool { (try? C.validate(value)) != nil && (try? C.decodeRecord(C.encode(value))) == value }
    try check(valid(record(claudeRead)) && !valid(record(claudeRead, stage: .dispatched)) && !valid(record(claudeRead, refusal: attestation)),
              "contract: a read-only refusal is valid only not dispatched and without an attestation")
    try check(valid(record(claudeWrite, refusal: attestation)) && !valid(record(claudeWrite)),
              "contract: a write refusal needs the host's attestation")
}

// MARK: S6-L13 (REVIEW-6A S2): within a tier, legacy models after current ones

private func runStage6bOrderFixtures(check: (Bool, String) throws -> Void) throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let request = "Explain this function"
    var profiles: [B.Profile] = []
    for (model, efforts) in [("gpt-6.1-sol", ["low", "medium"]), ("gpt-6-sol", ["low", "medium"]), ("gpt-5.6-sol", ["low", "medium"]),
                             ("gpt-6-luna", ["low"]), ("gpt-5.6-luna", ["low"]), ("gpt-6-astra", ["max"])] {
        for effort in efforts { profiles.append(.init(action: "cx_" + model + "_" + effort, provider: "codex", model: model, effort: effort)) }
    }
    func build(_ order: [String]) throws -> [String] {
        var value = B.Input(taskID: "task-order", requestSHA256: C.digest(Data(request.utf8)), request: request, providerPreference: "codex",
            requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
            now: now, showCodex: true, chatLaneEligible: false, profiles: profiles)
        value.auth = ["codex": .subscription]
        value.accountIDs = ["codex": "acct-codex"]
        value.codexModels = order.enumerated().map { .init(slug: $0.element, supportedEfforts: ["low", "medium", "max"], priority: $0.offset) }
        var seen = Set<String>()
        return try B.build(value).candidates.compactMap { $0["model"] as? String }.filter { seen.insert($0).inserted }
    }
    let today = try build(["gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-luna"])
    let reordered = try build(["gpt-5.6-luna", "gpt-5.6-sol", "gpt-6-sol", "gpt-6-astra", "gpt-6-luna", "gpt-6.1-sol"])
    try check(today == ["gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-6-luna", "gpt-5.6-luna"],
              "today's provider order: tier, then the current model first (\(today))")
    try check(reordered.firstIndex(of: "gpt-6.1-sol")! < reordered.firstIndex(of: "gpt-6-sol")! &&
              reordered.firstIndex(of: "gpt-6.1-sol")! < reordered.firstIndex(of: "gpt-5.6-sol")! &&
              reordered.firstIndex(of: "gpt-6-luna")! < reordered.firstIndex(of: "gpt-5.6-luna")!,
              "a provider reorder never puts a legacy model first in its tier (\(reordered))")
}
