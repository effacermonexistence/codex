import Foundation
import OS1Context

/// Release 3c Part C: R9 reference succession (LEAD-DECISION-3B decisions 17,
/// 17a-17c, 18, 19) through the REAL host builder, with the saved Claude
/// inventories (claude-cli-3c/os1-account/ and native-inventory-2.1.290-
/// defaulthome.json, model rows transcribed as in Release3cClaudeCLIFixture)
/// and Config/production.json's signed profiles. The end-to-end checks pipe
/// the builder's exact catalog bytes into the sealed Core module (no runtime,
/// adapter or provider is started; no model call).
func runR9ReferenceSuccessionFixtures() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "R9ReferenceSuccessionFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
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
    // Fix F6: exactly the production model-name rule.
    let safe: (String) -> Bool = ModelIdentifier.isSafe
    let p290 = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let s325 = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                sha256: String(repeating: "b", count: 64), primary: false)
    let unionRows = ClaudeCLI.served(primary: ClaudeCLI.rows(os1v290, binary: p290, isSafe: safe),
                                     secondaries: [ClaudeCLI.rows(os1v325, binary: s325, isSafe: safe)]).rows
    // Fix F11: a server flip makes 2.1.290 list Fable 5.2, which needs Claude Code 2.1.321 or later, so the
    // flip OS-1 can dispatch is the default-home 2.1.290 list as the primary with Fable 5.2 served by 2.1.325.
    let flipServed = ClaudeCLI.served(primary: ClaudeCLI.rows(defaultHome290, binary: p290, isSafe: safe),
                                      secondaries: [ClaudeCLI.rows(os1v325, binary: s325, isSafe: safe)])
    let flipRows = flipServed.rows
    let dormantRows = ClaudeCLI.rows(os1v290, binary: nil, isSafe: safe)
    // The same flip without the secondary pin, and with no pins at all (the found binary is 2.1.290).
    let flipNoSecondary = ClaudeCLI.served(primary: ClaudeCLI.rows(defaultHome290, binary: p290, isSafe: safe), secondaries: []).rows
    let flipNoPins = ClaudeCLI.served(lookup: ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe), version: "2.1.290").rows

    // Signed profiles: Config/production.json, as the host loads them.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let profiles = (config["execution_profiles"] as! [String: [String: Any]]).sorted { $0.key < $1.key }.compactMap { key, value -> B.Profile? in
        guard let provider = value["provider"] as? String, ["codex", "claude"].contains(provider) else { return nil }
        return .init(action: key, provider: provider, model: value["model"] as! String, effort: value["effort"] as! String)
    }
    // The host's Claude builder input: a profiled native name, at its profiled
    // efforts, ranked by its native row (ModelAvailability.claudeCatalogs).
    func claudeModels(_ native: [ClaudeNativeRow]) -> [B.ClaudeModel] {
        var ranks: [String: Int] = [:]
        for row in native where ranks[(row.binary?.version ?? "") + "\0" + row.invocation] == nil {
            ranks[(row.binary?.version ?? "") + "\0" + row.invocation] = ranks.count
        }
        return native.compactMap { row in
            let mapped = Set(profiles.filter { $0.provider == "claude" && $0.model == row.model }.map(\.effort))
            let efforts = row.efforts.filter { mapped.contains($0) || ($0 == "none" && mapped.contains("none")) }
            guard !efforts.isEmpty else { return nil }
            return .init(model: row.model, supportedEfforts: efforts, nativeRank: ranks[(row.binary?.version ?? "") + "\0" + row.invocation],
                         resolvedModel: row.resolvedModel)
        }
    }
    let codexEfforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
    let codexListed: [B.CodexModel] = [.init(slug: "gpt-6.1-sol", supportedEfforts: codexEfforts, priority: 0),
        .init(slug: "gpt-6-astra", supportedEfforts: codexEfforts, priority: 1),
        .init(slug: "gpt-6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 2)]
    let codexDelisted: [B.CodexModel] = [.init(slug: "gpt-6.1-sol", supportedEfforts: codexEfforts, priority: 0),
        .init(slug: "gpt-6.2-astra", supportedEfforts: codexEfforts, priority: 1),
        .init(slug: "gpt-6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 2)]
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func quota(_ account: String, used: Double) -> BackendHealth.QuotaSnapshot {
        .init(accountID: account, observedAt: now.addingTimeInterval(-5), source: .codexNative,
              windows: [.init(bucket: "primary", usedPercent: used, resetsAt: now.addingTimeInterval(48 * 3600))])
    }
    // Fix F13 (decision 23): `primary` is the verified primary pin's raw inventory (nil: no verified
    // primary pin, the base lookup without a pins file); R9 judges delisting on its listed ids and on every Codex id listed.
    func input(_ request: String, claude: [ClaudeNativeRow], primary: [[String: Any]]?, codex: [B.CodexModel] = codexListed) -> B.Input {
        var value = B.Input(taskID: "task-r9", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: "auto", requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
            profiles: profiles)
        value.claudeModels = claudeModels(claude); value.codexModels = codex
        value.claudeNativeIDs = primary.flatMap(ClaudeCLI.listedIDs); value.codexNativeIDs = codex.map(\.slug)
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
        value.codexQuota = quota("acct-codex", used: 40); value.claudeQuota = quota("acct-claude", used: 20)
        value.ownerScope = .readOnly
        return value
    }
    func reasons(_ output: B.Output) -> [String] {
        output.exclusions.filter { !C.Exclusion.informational.contains($0.reason) }.map { "\($0.provider):\($0.reason)" }
    }
    func models(_ output: B.Output) -> [String] { output.candidates.compactMap { $0["model"] as? String } }
    func data(_ output: B.Output, _ request: String) throws -> Data {
        try B.catalogData(output, taskID: "task-r9", requestSHA256: C.digest(Data(request.utf8)))
    }
    func wire(_ output: B.Output, _ request: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data(output, request)) as! [String: Any]
    }
    let explain = "Explain the login function"

    // ---- Dormancy: the saved OS-1 inventories list the reference ---------------
    for (label, native) in [("OS-1 2.1.290 alone", dormantRows), ("OS-1 2.1.290 + 2.1.325 union", unionRows)] {
        let out = try B.build(input(explain, claude: native, primary: os1v290))
        try check(out.referenceSuccession.isEmpty && (try wire(out, explain))["reference_succession"] == nil &&
                  !reasons(out).contains("claude:reference_unavailable") && !reasons(out).contains("codex:reference_unavailable"),
                  "\(label): R9 dormant, no succession field, no reference_unavailable")
        let firstClaude = out.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String
        try check(firstClaude == "claude-fable-5-1" || firstClaude == "claude-fable-5-1[1m]" || firstClaude == "fable",
                  "\(label): the Fable 5.1 reference still leads its pool (\(firstClaude ?? "none"))")
        try check(B.successions(input(explain, claude: native, primary: os1v290), ceiling: { _, _ in "max" }).isEmpty, "\(label): no succession")
    }
    // The dormant union: "fable" still binds Fable 5.1 only, the exact Fable 5.2 id binds Fable 5.2 only.
    let fableWord = "fable로 돌려. " + explain
    let dormantFable = try B.build(input(fableWord, claude: unionRows, primary: os1v290))
    try check(dormantFable.intent.modelFamily == "fable" && !models(dormantFable).isEmpty &&
              models(dormantFable).allSatisfy { ["fable", "claude-fable-5-1", "claude-fable-5-1[1m]"].contains($0) },
              "dormant: the family word binds the pinned Fable 5.1 (decision 14): \(Set(models(dormantFable)))")
    var exact52 = input("use claude-fable-5-2 reasoning:max", claude: unionRows, primary: os1v290)
    exact52.routingIntentPolicyVersion = C.RoutingIntentV2.version; exact52.enableRoutingIntentV2 = true
    let exact52Out = try B.build(exact52)
    try check(exact52Out.intentV2?.exactModel == "claude-fable-5-2" && !models(exact52Out).isEmpty &&
              models(exact52Out).allSatisfy { $0 == "claude-fable-5-2" }, "dormant: the exact id binds exactly")

    // ---- Claude flip: the default-home 2.1.290 list (Fable row resolves to 5.2) ---------------
    let flip = try B.build(input(explain, claude: flipRows, primary: defaultHome290))
    try check(!reasons(flip).contains("claude:reference_unavailable"), "flip: no reference_unavailable for Claude: \(reasons(flip))")
    try check(flip.referenceSuccession == [RoutingLaw.Succession(provider: "claude", outgoing: "claude-fable-5-1",
                                                                 successor: "claude-fable-5-2", ceiling: "max")],
              "flip: the builder states the succession at the reference effort max")
    let flipWire = try wire(flip, explain)
    try check((flipWire["reference_succession"] as? [[String: String]]) == [["pool": "anthropic_shared", "outgoing": "claude-fable-5-1",
        "successor": "claude-fable-5-2", "reason": "delisted"]], "flip: explicit reference_succession on the wire")
    try check(flip.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String == "claude-fable-5-2" &&
              flip.modelTiers["claude-fable-5-2"] == nil && flip.candidates.contains { $0["model"] as? String == "claude-fable-5-2" &&
                $0["effort"] as? String == "max" }, "flip: the stand-in sorts first in its pool, untiered, with a max row")
    let decoded = try C.decodeCatalog(data(flip, explain))
    try check(decoded.referenceSuccession == [.init(pool: "anthropic_shared", outgoing: "claude-fable-5-1", successor: "claude-fable-5-2")],
              "flip: the Swift wire contract accepts the field")
    // Fix F14 (decision 25): an invalid field never rejects the catalog; it is dropped (R9 dormant) and the rest decodes.
    let entry: [String: Any] = ["pool": "anthropic_shared", "outgoing": "claude-fable-5-1", "successor": "claude-fable-5-2", "reason": "delisted"]
    let forgedFields: [(String, Any)] = [("an undeclared successor", [entry.merging(["successor": "claude-opus-5-5"]) { $1 }]),
                           ("another reason", [entry.merging(["reason": "quota_zero"]) { $1 }]),
                           ("another pool's reference", [entry.merging(["pool": "openai_codex"]) { $1 }]),
                           ("two entries for one pool", [entry, entry]), ("no entry", [[String: Any]]()),
                           ("an extra key", [entry.merging(["extra": "1"]) { $1 }]), ("a number", [entry.merging(["reason": 1]) { $1 }]),
                           ("not an array", "delisted"), ("null", NSNull())]
    for (label, field) in forgedFields {
        var forged = flipWire; forged["reference_succession"] = field
        let out = try? C.decodeCatalog(JSONSerialization.data(withJSONObject: forged))
        try check(out != nil && out?.referenceSuccession == nil && out?.candidates == decoded.candidates,
                  "F14: \(label) is dropped, never a rejection")
    }
    // The outgoing id still offering a row: a consistent dormant catalog (5.1's rows with their tier and ceiling)
    // plus the field keeps only the reference (the outgoing-row rule alone drops the field).
    var withRow = try wire(B.build(input(explain, claude: unionRows, primary: os1v290)), explain)
    try check(withRow["reference_succession"] == nil, "the dormant union catalog has no field")
    withRow["reference_succession"] = [entry]
    let keptRow = try? C.decodeCatalog(JSONSerialization.data(withJSONObject: withRow))
    try check(keptRow != nil && keptRow?.referenceSuccession == nil &&
              keptRow?.candidates.contains { $0.model == "claude-fable-5-1" && $0.quotaPool.rawValue == "anthropic_shared" } == true,
              "F14: a field beside a row of the outgoing id is dropped; the reference row stays")
    // Fix G7 (REVIEW-FIX1 N5): the duplicate-key gate runs on the bytes as received, before a malformed field is dropped
    // (dropping it re-serializes, which would collapse a duplicate key elsewhere into one value).
    var malformed = flipWire; malformed["reference_succession"] = "delisted"
    let malformedText = String(decoding: try JSONSerialization.data(withJSONObject: malformed, options: [.sortedKeys]), as: UTF8.self)
    try check((try? C.decodeCatalog(Data(malformedText.utf8))) != nil, "G7: the malformed field alone is still dropped, not a rejection")
    func duplicating(_ text: String, _ needle: String) -> Data? {
        guard let range = text.range(of: needle) else { return nil }
        return Data(text.replacingCharacters(in: range, with: needle + "," + needle).utf8)
    }
    for (label, needle) in [("a candidate's model key", "\"model\":\"claude-fable-5-2\""),
                            ("the field's own key", "\"reference_succession\":\"delisted\"")] {
        let bytes = duplicating(malformedText, needle)
        try check(bytes != nil, "G7: the fixture catalog carries \(label)")
        var rejection: Error?
        do { _ = try C.decodeCatalog(bytes ?? Data()) } catch { rejection = error }
        try check((rejection as? C.Rejection) == .unsupportedField,
                  "G7: a duplicate key (\(label)) beside a malformed field is rejected: \(rejection.map { "\($0)" } ?? "accepted")")
    }
    // The family word alone binds the successor while succession is active; the exact ids bind exactly.
    let flipFable = try B.build(input(fableWord, claude: flipRows, primary: defaultHome290))
    try check(flipFable.intent.modelFamily == "fable" && !models(flipFable).isEmpty && models(flipFable).allSatisfy { $0 == "claude-fable-5-2" },
              "flip: \"fable로 돌려\" binds claude-fable-5-2: \(Set(models(flipFable)))")
    var exact51 = input("use claude-fable-5-1 reasoning:max", claude: flipRows, primary: defaultHome290)
    exact51.routingIntentPolicyVersion = C.RoutingIntentV2.version; exact51.enableRoutingIntentV2 = true
    let exact51Out = try? B.build(exact51)
    try check(exact51Out.map { !models($0).contains { $0.hasPrefix("claude-fable-5-1") || $0 == "fable" } && !models($0).contains("claude-fable-5-2") } ?? true,
              "flip: the exact delisted id never binds the stand-in")
    var flipExact52 = input("use claude-fable-5-2 reasoning:max", claude: flipRows, primary: defaultHome290)
    flipExact52.routingIntentPolicyVersion = C.RoutingIntentV2.version; flipExact52.enableRoutingIntentV2 = true
    try check(models(try B.build(flipExact52)).allSatisfy { $0 == "claude-fable-5-2" }, "flip: the exact successor id binds exactly")

    // ---- Fix F11: Fable 5.2 is never dispatched through a CLI below its minimum ----------------
    try check(flipRows.filter { $0.model == "claude-fable-5-2" }.map { $0.binary?.path } == [s325.path] &&
              flipServed.diagnostics.contains { $0.contains("claude-fable-5-2 needs Claude Code 2.1.321") && $0.hasSuffix("served by 2.1.325") },
              "F11: in the flip the Fable 5.2 row is 2.1.325's, so its dispatch uses the 2.1.325 path")
    for (label, rows, primary) in [("no secondary pin", flipNoSecondary, Optional(defaultHome290)), ("no pins (found 2.1.290)", flipNoPins, nil)] {
        let out = try B.build(input(explain, claude: rows, primary: primary))
        try check(!rows.contains { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) == "claude-fable-5-2" } && out.referenceSuccession.isEmpty &&
                  (try wire(out, explain))["reference_succession"] == nil && reasons(out).contains("claude:reference_unavailable"),
                  "F11 \(label): no Fable 5.2 row, R9 dormant, the Claude pool reports reference_unavailable as without R9: \(reasons(out))")
    }
    // ---- Fix F2: the stated-reset backoff is the refused group only; the pool follows the live reading --
    var fableWeek = input(explain, claude: unionRows, primary: os1v290); fableWeek.claudeQuotaBackoffFamilies = ["fable"]
    let fableWeekOut = try B.build(fableWeek)
    let claudeOffered = Set(fableWeekOut.candidates.filter { $0["quota_pool"] as? String == "anthropic_shared" }.compactMap { $0["model"] as? String })
    try check(!claudeOffered.isEmpty && !claudeOffered.contains { BackendRecovery.claudeModelFamily($0) == "fable" } &&
              claudeOffered.contains { BackendRecovery.claudeModelFamily($0) == "opus" } && !reasons(fableWeekOut).contains("claude:quota_zero"),
              "F2: a Fable-only weekly backoff keeps Opus/Sonnet/Haiku while the live reading is open: \(claudeOffered.sorted())")
    var allWeek = fableWeek; allWeek.claudeQuota = quota("acct-claude", used: 100)
    let allWeekOut = try B.build(allWeek)
    try check(!allWeekOut.candidates.contains { $0["quota_pool"] as? String == "anthropic_shared" } && reasons(allWeekOut).contains("claude:quota_zero"),
              "F2: an all-models weekly limit closes the pool through the live reading (quota_zero)")

    // ---- Fix F13 (decisions 23-24): delisting is judged on the RAW lists only ----------------
    try check(ClaudeCLI.listedIDs(os1v290) == ["claude-opus-5-5", "claude-fable-5-1[1m]", "claude-fable-5-1", "claude-sonnet-5-5",
                                               "claude-haiku-4-5-20251001"] &&
              RoutingLaw.delisted(provider: "claude", raw: ClaudeCLI.listedIDs(os1v290)) == false &&
              RoutingLaw.delisted(provider: "claude", raw: ClaudeCLI.listedIDs(defaultHome290)) == true &&
              RoutingLaw.delisted(provider: "claude", raw: nil) == nil &&
              RoutingLaw.delisted(provider: "codex", raw: codexListed.map(\.slug)) == false &&
              RoutingLaw.delisted(provider: "codex", raw: codexDelisted.map(\.slug)) == true &&
              RoutingLaw.delisted(provider: "codex", raw: ["gpt-6-astra[1m]"]) == false && RoutingLaw.delisted(provider: "x", raw: []) == nil,
              "F13: listed ids of the saved inventories; a [...] suffix names the same id; no list is unknown, never delisted")
    // An alias row without a resolved id could be the reference under another name: unknown.
    var aliasFable = defaultHome290; aliasFable[2] = ["value": "fable", "supportsEffort": true, "supportedEffortLevels": all]
    try check(ClaudeCLI.listedIDs(aliasFable) == nil && ClaudeCLI.listedIDs([["value": "default", "resolvedModel": "opusplan"]]) == nil &&
              ClaudeCLI.listedIDs([["value": "claude-fable-5-2[1m]"]]) == ["claude-fable-5-2[1m]"],
              "F13: an alias without a claude- resolved id makes the list unknown; a full id without one is still listed")
    let aliasRows = ClaudeCLI.served(primary: ClaudeCLI.rows(aliasFable, binary: p290, isSafe: safe),
                                     secondaries: [ClaudeCLI.rows(os1v325, binary: s325, isSafe: safe)]).rows
    // No pins file (the base lookup) with a newer found binary that lists 5.2 and not 5.1. Since lead decision
    // S6-L14 (release 6b) unverified pins never fall back to the base lookup: they list nothing.
    let newerLookup = ClaudeCLI.served(lookup: ClaudeCLI.rows(os1v325, binary: nil, isSafe: safe), version: "2.1.325").rows
    // The reference listed but absent from this run only (a profile, context or stage filter): the union minus 5.1.
    let droppedThisRun = unionRows.filter { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) != "claude-fable-5-1" && $0.model != "fable" }
    for (label, rows, primary) in [("alias row without a resolved id", aliasRows, Optional(aliasFable)),
                                   ("no pins file, newer base-lookup binary", newerLookup, nil),
                                   ("reference dropped for this run only", droppedThisRun, Optional(os1v290))] {
        let out = try B.build(input(explain, claude: rows, primary: primary))
        try check(rows.contains { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) == "claude-fable-5-2" } &&
                  out.referenceSuccession.isEmpty && (try wire(out, explain))["reference_succession"] == nil,
                  "F13 \(label): a 5.2 row is offered but R9 stays dormant (\(reasons(out)))")
    }
    // Codex: the reference listed but filtered out of this run (a context budget or a rate bucket).
    var budgeted = input(explain, claude: dormantRows, primary: os1v290, codex: codexDelisted)
    budgeted.codexNativeIDs = codexListed.map(\.slug) + ["gpt-6.2-astra"]
    let budgetedOut = try B.build(budgeted)
    try check(budgetedOut.referenceSuccession.isEmpty && reasons(budgetedOut).contains("codex:reference_unavailable"),
              "F13 context-budget filter: gpt-6-astra still listed raw, so no succession (reference_unavailable as before R9)")
    // No quota or cooldown state holds a genuine succession (the provider-wide 17a hold is removed).
    var cooled = input(explain, claude: flipRows, primary: defaultHome290); cooled.claudeAccountQuotaBackoff = true
    var familyCooled = input(explain, claude: flipRows, primary: defaultHome290); familyCooled.claudeQuotaBackoffFamilies = ["fable"]
    var sonnetCooled = input(explain, claude: flipRows, primary: defaultHome290); sonnetCooled.claudeQuotaBackoffFamilies = ["sonnet"]
    var zero = input(explain, claude: flipRows, primary: defaultHome290); zero.claudeQuota = quota("acct-claude", used: 100)
    let claudeSuccession = [RoutingLaw.Succession(provider: "claude", outgoing: "claude-fable-5-1", successor: "claude-fable-5-2", ceiling: "max")]
    for (label, value) in [("account cooldown", cooled), ("Fable family cooldown", familyCooled),
                           ("unrelated Sonnet cooldown", sonnetCooled), ("quota zero", zero)] {
        let out = try B.build(value)
        try check(out.referenceSuccession == claudeSuccession && (try wire(out, explain))["reference_succession"] != nil,
                  "F13 \(label): the genuine Claude succession stays stated (no flapping)")
    }
    let sonnetOut = try B.build(sonnetCooled)
    try check(sonnetOut.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String == "claude-fable-5-2" &&
              !reasons(sonnetOut).contains("claude:reference_unavailable"),
              "F13: beside an unrelated Sonnet cooldown the stand-in still leads its pool (\(reasons(sonnetOut)))")
    // Neither the reference nor a successor: today's reference_unavailable.
    let neither = try B.build(input(explain, claude: flipRows.filter { !$0.model.hasPrefix("claude-fable-5-2") }, primary: defaultHome290))
    try check(neither.referenceSuccession.isEmpty && reasons(neither).contains("claude:reference_unavailable"),
              "no successor row: reference_unavailable as before")
    // The successor without a signed row at its ceiling never stands in.
    var unsigned = input(explain, claude: flipRows, primary: defaultHome290)
    unsigned.profiles.removeAll { $0.model == "claude-fable-5-2" && $0.effort == "max" }
    let unsignedOut = try B.build(unsigned)
    try check(unsignedOut.referenceSuccession.isEmpty && reasons(unsignedOut).contains("claude:reference_unavailable"),
              "no signed successor row at its ceiling: no succession")

    // ---- Codex hypothetical: gpt-6-astra delisted, gpt-6.2-astra listed -----------
    let codexFlip = try B.build(input(explain, claude: dormantRows, primary: os1v290, codex: codexDelisted))
    let codexSuccession = [RoutingLaw.Succession(provider: "codex", outgoing: "gpt-6-astra", successor: "gpt-6.2-astra", ceiling: "ultra")]
    try check(codexFlip.referenceSuccession == codexSuccession && !reasons(codexFlip).contains("codex:reference_unavailable") &&
              codexFlip.candidates.first { $0["quota_pool"] as? String == "openai_codex" }?["model"] as? String == "gpt-6.2-astra",
              "Codex hypothetical: succession at ultra, the stand-in first in its pool")
    var exhausted = input(explain, claude: dormantRows, primary: os1v290, codex: codexDelisted); exhausted.codexQuotaExhaustedModels = ["gpt-6.1-sol"]
    var lunaCooled = input(explain, claude: dormantRows, primary: os1v290, codex: codexDelisted); lunaCooled.codexQuotaBackoffModels = ["gpt-6-luna"]
    try check(try B.build(exhausted).referenceSuccession == codexSuccession && B.build(lunaCooled).referenceSuccession == codexSuccession,
              "F13: an exhausted Sol bucket or a Luna backoff never holds the genuine Codex succession")
    var codexUnknown = input(explain, claude: dormantRows, primary: os1v290, codex: codexDelisted); codexUnknown.codexNativeIDs = nil
    try check(try B.build(codexUnknown).referenceSuccession.isEmpty, "F13: no raw model/list (a cached or failed probe): Codex R9 dormant")
    let astraWord = "astra로 돌려. " + explain
    try check(models(try B.build(input(astraWord, claude: dormantRows, primary: os1v290, codex: codexDelisted))).allSatisfy { $0 == "gpt-6.2-astra" } &&
              !models(try B.build(input(astraWord, claude: dormantRows, primary: os1v290, codex: codexListed))).contains("gpt-6.2-astra"),
              "\"astra\" binds gpt-6.2-astra only while succession is active")

    // ---- End to end: the builder's catalog bytes into the sealed Core --------------
    // Claude-only pools (no Codex inventory) so the deep reference binds the Claude pool.
    func core(_ output: B.Output, _ request: String) throws -> String {
        let script = """
        import {pathToFileURL} from 'node:url';
        import {readFileSync} from 'node:fs';
        const m=await import(pathToFileURL(process.argv[1]).href);
        m.configureLocalModel('qwen3.5:4b');
        const catalog=JSON.parse(readFileSync(0,'utf8'));
        const [now,request]=[Number(process.argv[2]),process.argv[3]];
        const task={mode:'auto',task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,material_refs:[],
          budget:{max_cost_units:null},host_context:{require_read_only:true}};
        try {
          m.validateCatalog(structuredClone(catalog),task);
          const plan=m.hostPlan(task,catalog);
          const resolved=m.resolveRoutePlan(plan,task,catalog,now);
          process.stdout.write(plan.nodes.map(node=>{const d=resolved.decisions[node.id];
            const t=d.reason.split(';').filter(x=>x.startsWith('reference_served_by_')||x.startsWith('route_')||x.startsWith('admitted_'));
            return `${d.model}@${d.effort}|${t.join(',')}`;}).join(' '));
        } catch (error) { process.stdout.write('error:'+(error.code??error.message)); }
        """
        return try r9JavascriptModule(script, arguments: [String(Int64(now.timeIntervalSince1970 * 1000)), request],
                                      input: data(output, request))
    }
    let claudeOnlyFlip = try B.build(input(explain, claude: flipRows, primary: defaultHome290, codex: []))
    let flipRoute = try core(claudeOnlyFlip, explain)
    try check(flipRoute.hasPrefix("claude-fable-5-2@max|reference_served_by_claude_fable_5_2_bar_claude_fable_5_1,") &&
              !flipRoute.contains("error"), "end to end, Claude flip: Core serves the stand-in at max with its token: \(flipRoute)")
    let claudeOnlyDormant = try B.build(input(explain, claude: unionRows, primary: os1v290, codex: []))
    let dormantRoute = try core(claudeOnlyDormant, explain)
    try check(dormantRoute.hasPrefix("claude-fable-5-1") && dormantRoute.contains("@max|") && !dormantRoute.contains("reference_served_by_"),
              "end to end, dormant union: Core keeps the Fable 5.1 reference: \(dormantRoute)")
    // Without the builder's field the same rows never stand in (Core keys on the field).
    var stripped = try JSONSerialization.jsonObject(with: data(claudeOnlyFlip, explain)) as! [String: Any]
    stripped.removeValue(forKey: "reference_succession")
    let strippedRoute = try r9JavascriptModule("""
        import {pathToFileURL} from 'node:url';
        import {readFileSync} from 'node:fs';
        const m=await import(pathToFileURL(process.argv[1]).href);
        const catalog=JSON.parse(readFileSync(0,'utf8'));
        const task={mode:'auto',task_id:catalog.task_id,request:process.argv[3],request_sha256:catalog.request_sha256,material_refs:[],
          budget:{max_cost_units:null},host_context:{require_read_only:true}};
        try { const plan=m.hostPlan(task,catalog); const r=m.resolveRoutePlan(plan,task,catalog,Number(process.argv[2]));
          process.stdout.write(Object.values(r.decisions).map(d=>d.model+'|'+d.reason).join(' ')); }
        catch (error) { process.stdout.write('error:'+(error.code??error.message)); }
        """, arguments: [String(Int64(now.timeIntervalSince1970 * 1000)), explain],
        input: JSONSerialization.data(withJSONObject: stripped, options: [.sortedKeys]))
    try check(!strippedRoute.contains("reference_served_by_"), "end to end: no field, no stand-in: \(strippedRoute.prefix(120))")
    let codexOnlyFlip = try B.build(input(explain, claude: [], primary: nil, codex: codexDelisted))
    let codexRoute = try core(codexOnlyFlip, explain)
    try check(codexRoute.hasPrefix("gpt-6.2-astra@ultra|reference_served_by_gpt_6_2_astra_bar_gpt_6_astra,"),
              "end to end, Codex hypothetical: the stand-in at ultra with its token: \(codexRoute)")

    // ---- Escalation fallback, receipts and the route notice --------------------------
    let full = ["low", "medium", "high", "xhigh", "max", "ultra"]
    // Fix F13 / F16 (decision 24): the escalation fallback judges delisting on the RAW lists main.swift passes
    // (the run's model/list ids, the verified primary pin's Claude list), never on this run's filtered inventory.
    let rawListed: [String: [String]?] = ["codex": codexListed.map(\.slug) + ["gpt-6.2-astra"], "claude": ClaudeCLI.listedIDs(os1v290)]
    let rawDelisted: [String: [String]?] = ["codex": codexDelisted.map(\.slug), "claude": ClaudeCLI.listedIDs(defaultHome290)]
    typealias E = (String, String, String)
    func same(_ a: E?, _ b: E?) -> Bool { a?.0 == b?.0 && a?.1 == b?.1 && a?.2 == b?.2 }
    let escalations: [(String, E?, E?)] = [
        ("the reference at its effort", RoutingLaw.escalationReference(codex: [("gpt-6-astra", full)], claude: [], raw: rawListed),
         ("codex", "gpt-6-astra", "ultra")),
        ("a delisted reference: its successor at the same effort",
         RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: [], raw: rawDelisted), ("codex", "gpt-6.2-astra", "ultra")),
        ("listed raw but filtered out of this run (a context overflow): the next pool's reference, never the stand-in",
         RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: [("claude-fable-5-1", all)], raw: rawListed),
         ("claude", "claude-fable-5-1", "max")),
        ("listed raw but filtered out of this run, no other pool", RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)],
                                                                                          claude: [], raw: rawListed), nil),
        ("no raw list (unknown): dormant", RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: []), nil),
        ("a raw list recorded as unknown: dormant", RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: [],
                                                                                   raw: ["codex": nil]), nil),
        ("the reference listed below its effort", RoutingLaw.escalationReference(codex: [("gpt-6-astra", ["max"]), ("gpt-6.2-astra", full)],
                                                                                 claude: [], raw: rawListed), nil),
        ("Claude delisted on the primary pin's list", RoutingLaw.escalationReference(codex: [], claude: [("claude-fable-5-2", all)],
                                                                                    raw: rawDelisted), ("claude", "claude-fable-5-2", "max")),
        ("Claude listed with a suffix below max", RoutingLaw.escalationReference(codex: [],
            claude: [("claude-fable-5-1[1m]", ["high"]), ("claude-fable-5-2", all)], raw: rawListed), nil),
        ("Claude: an alias row without a resolved id", RoutingLaw.escalationReference(codex: [], claude: [("claude-fable-5-2", all)],
                                                                                      raw: ["claude": ClaudeCLI.listedIDs(aliasFable)]), nil),
        ("a quota state is no hold: the genuine successor still serves",
         RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full), ("gpt-6-luna", ["low"])], claude: [], raw: rawDelisted),
         ("codex", "gpt-6.2-astra", "ultra")),
    ]
    for (label, got, want) in escalations {
        try check(same(got, want), "escalation: \(label): \(got.map { "\($0)" } ?? "nil")")
    }
    try check(C.referenceSuccession(reason: "resolver;reference_served_by_claude_fable_5_2_bar_claude_fable_5_1;route_reference")! ==
                ("claude-fable-5-2", "claude-fable-5-1") &&
              C.referenceSuccession(reason: "reference_served_by_gpt_6_2_astra_bar_gpt_6_astra")! == ("gpt-6.2-astra", "gpt-6-astra") &&
              C.referenceSuccession(reason: "route_reference;reference_served_by_x_bar_y") == nil, "receipt token parse")
    // ---- Fix F12 / F16: the route-line notice on real Core snapshots (no model call) ----------------
    // The reviewer's probe (REVIEW-C M1): a durable Core with a fake executor runs (a) the dormant reference,
    // (b) the Codex stand-in bound directly, (c) a certified gpt-6-luna/low whose empty answer escalates to it and
    // (d) the stand-in bound directly whose attempt fails (nothing delivered).
    let probeText = try r9JavascriptModule(r9NoticeProbeScript, input: Data())
    guard let probe = (try? JSONSerialization.jsonObject(with: Data(probeText.utf8))) as? [String: [String: Any]],
          ["dormant", "direct", "escalated", "failed"].allSatisfy({ probe[$0]?["snapshot"] is [String: Any] }) else {
        throw NSError(domain: "R9ReferenceSuccessionFixture", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "notice probe failed: \(probeText.prefix(200))"])
    }
    func snapshot(_ name: String, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> C.Snapshot {
        var value = probe[name]!["snapshot"] as! [String: Any]; change(&value)
        do { return try C.decodeSnapshot(JSONSerialization.data(withJSONObject: value)) } catch {
            throw NSError(domain: "R9ReferenceSuccessionFixture", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "notice probe \(name) does not decode: \(error)"])
        }
    }
    func firstChild(_ value: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
        var children = value["children"] as! [[String: Any]]; edit(&children[0]); value["children"] = children
    }
    func reason(_ name: String) -> String {
        (((probe[name]!["snapshot"] as! [String: Any])["children"] as! [[String: Any]])[0]["routing_decision"] as! [String: Any])["reason"] as! String
    }
    func notices(_ value: C.Snapshot) -> [String?] {
        defer { OS1Localization.setReplyLanguage(nil) }
        return ["en", "ko"].map { language in OS1Localization.setReplyLanguage(language); return C.referenceSuccessionNotice(value) }
    }
    let line: [String?] = ["gpt-6.2-astra · max (stand-in for gpt-6-astra · bar gpt-6-astra)",
                           "gpt-6.2-astra · max (gpt-6-astra 대신 실행 · 기준 gpt-6-astra)"]
    try check(probe["dormant"]?["tickets"] as? [String] == ["gpt-6-astra/max"] && probe["direct"]?["tickets"] as? [String] == ["gpt-6.2-astra/max"] &&
              probe["escalated"]?["tickets"] as? [String] == ["gpt-6-luna/low", "gpt-6.2-astra/max"],
              "notice probe: the dormant reference, the stand-in bound directly, the luna/low escalation to the stand-in")
    try check(reason("escalated").hasPrefix("reference_served_by_gpt_6_2_astra_bar_gpt_6_astra;tier_escalated_after_failure_signal;") &&
              !reason("dormant").contains("reference_served_by_"),
              "F12: the escalated decision names the stand-in first in its reason: \(reason("escalated").prefix(90))")
    try check(notices(try snapshot("dormant")) == [nil, nil], "F16 notice: no line for the dormant reference")
    try check(notices(try snapshot("direct")) == line, "F16 notice: the stand-in bound directly, in both languages")
    try check(notices(try snapshot("escalated")) == line, "F12 notice: the stand-in reached by escalation, in both languages")
    // A task escalated before its reason carried the token (an older Core) still gets the line, from its ladder.
    let untokened = try snapshot("escalated") { value in firstChild(&value) { child in
        var decision = child["routing_decision"] as! [String: Any]
        decision["reason"] = (decision["reason"] as! String).split(separator: ";").filter { !$0.hasPrefix("reference_served_by_") }.joined(separator: ";")
        child["routing_decision"] = decision } }
    try check(notices(untokened) == line, "F12 notice: an escalated ladder whose target is the stand-in, without the token")
    // Only a delivered answer that the stand-in ran gets the line: a token naming a model that did not run (the
    // dormant reference ran) gives none, nor does a stand-in attempt that failed.
    let otherModel = try snapshot("dormant") { value in firstChild(&value) { child in
        var decision = child["routing_decision"] as! [String: Any]
        decision["reason"] = "reference_served_by_gpt_6_2_astra_bar_gpt_6_astra;" + (decision["reason"] as! String)
        child["routing_decision"] = decision } }
    try check(notices(otherModel) == [nil, nil], "F16 notice: no line when the token names a model that did not run")
    let failedRun = try snapshot("failed")
    try check(probe["failed"]?["tickets"] as? [String] == ["gpt-6.2-astra/max"] && failedRun.state != .completed &&
              notices(failedRun) == [nil, nil], "F16 notice: no line when the stand-in's attempt delivered nothing (\(failedRun.state))")

    // ---- Stage 6 (S6-8 D-2, S6-4): the legacy rows change no reference ------------------------------
    // STAGE6-PLAN S6-1's Codex legacy models (production profiles) listed natively after, and also before,
    // the current models: every current row (its bytes and its order), the admission facts (K11 included),
    // reference_unavailable, the succession and its wire field are identical to the catalog without them, in
    // the dormant, Claude-flip and Codex-delisted states; the stand-in still leads its pool.
    let legacyIDs: Set<String> = ["gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-daybreak-blue-latest"]
    let legacyNative: [B.CodexModel] = [.init(slug: "gpt-6-sol", supportedEfforts: codexEfforts, priority: 7),
        .init(slug: "gpt-5.6-sol", supportedEfforts: codexEfforts, priority: 9), .init(slug: "gpt-5.6-terra", supportedEfforts: codexEfforts, priority: 10),
        .init(slug: "gpt-5.6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 11),
        .init(slug: "gpt-daybreak-blue-latest", supportedEfforts: codexEfforts, priority: 12)]
    func rowText(_ row: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), as: UTF8.self)
    }
    func successionWire(_ output: B.Output) throws -> String {
        try rowText(["field": (try wire(output, explain))["reference_succession"] ?? NSNull()])
    }
    for (label, claude, primary, codex) in [("dormant", unionRows, Optional(os1v290), codexListed),
                                            ("Claude flip", flipRows, Optional(defaultHome290), codexListed),
                                            ("Codex delisted", dormantRows, Optional(os1v290), codexDelisted)] {
        let base = try B.build(input(explain, claude: claude, primary: primary, codex: codex))
        let leaders = Set(["openai_codex", "anthropic_shared"].compactMap { pool in
            base.candidates.first { $0["quota_pool"] as? String == pool }?["model"] as? String })
        for (place, native) in [("after", codex + legacyNative),
                                ("before", legacyNative.map { model -> B.CodexModel in var value = model; value.priority -= 100; return value } + codex)] {
            let out = try B.build(input(explain, claude: claude, primary: primary, codex: native))
            let kept = out.candidates.filter { !legacyIDs.contains($0["model"] as? String ?? "") }
            let offered = Set(models(out)).intersection(legacyIDs)
            let outLeaders = Set(["openai_codex", "anthropic_shared"].compactMap { pool in
                out.candidates.first { $0["quota_pool"] as? String == pool }?["model"] as? String })
            try check(try kept.map(rowText) == base.candidates.map(rowText) && out.admission == base.admission &&
                      reasons(out) == reasons(base) && out.referenceSuccession == base.referenceSuccession &&
                      (try successionWire(out)) == (try successionWire(base)) && offered == legacyIDs && outLeaders == leaders &&
                      legacyIDs.allSatisfy { model in out.modelTiers[model] == ModelTiers.tier(of: model)?.rawValue },
                      "D-2 \(label), legacy rows listed \(place): current rows, K11, reference_unavailable and the succession unchanged " +
                      "(\(reasons(out)) leaders \(outLeaders.sorted()))")
            // Stage 6b (S6-L13, REVIEW-6A S2): even listed first, a legacy model never leads its tier in the Codex pool.
            let codexRows = out.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.compactMap { $0["model"] as? String }
            for (tier, current) in [(ModelTier.workhorse, "gpt-6.1-sol"), (.fast, "gpt-6-luna")] where codexRows.contains(current) {
                try check(codexRows.first { ModelTiers.tier(of: $0) == tier } == current,
                          "D-2 \(label), legacy rows listed \(place): \(current) leads the Codex \(tier.rawValue) rows")
            }
        }
    }
    // ---- Stage 6b (S6-8 D-2, S6-5 Path 1): the Claude lineup rows change no reference ------------------------
    // Each probe also lists the legacy lineup (`--settings`): as the F6-C0 runs show, 2.1.290 lists 7 lineup rows
    // (its built-in haiku covers Haiku 4.5) and 2.1.325 all 8, after every built-in row. In the dormant, Claude-flip
    // and Codex-delisted states: every current row (bytes and order), K11, reference_unavailable, the succession
    // and its wire field (the stand-in's rows and prices) are the catalog's without the lineup; the seven legacy
    // models are offered untiered and never lead the Claude pool.
    let claudeLegacyIDs: Set<String> = ["claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
                                        "claude-sonnet-5", "claude-sonnet-4-6"]
    let noXhigh = ["low", "medium", "high", "max"]
    let lineup290 = ["claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-5",
                     "claude-sonnet-4-6"].map { id in row(id, id, efforts: id.hasSuffix("-4-6") ? noXhigh : all) }
    let lineup325 = lineup290 + [row("claude-haiku-4-5-20251001", "claude-haiku-4-5-20251001", efforts: nil)]
    let withLineup = (union: ClaudeCLI.served(primary: ClaudeCLI.rows(os1v290 + lineup290, binary: p290, isSafe: safe),
                                              secondaries: [ClaudeCLI.rows(os1v325 + lineup325, binary: s325, isSafe: safe)]).rows,
                      flip: ClaudeCLI.served(primary: ClaudeCLI.rows(defaultHome290 + lineup290, binary: p290, isSafe: safe),
                                             secondaries: [ClaudeCLI.rows(os1v325 + lineup325, binary: s325, isSafe: safe)]).rows,
                      dormant: ClaudeCLI.rows(os1v290 + lineup290, binary: nil, isSafe: safe))
    try check(Array(withLineup.union.prefix(unionRows.count)) == unionRows && Array(withLineup.flip.prefix(flipRows.count)) == flipRows &&
              Array(withLineup.dormant.prefix(dormantRows.count)) == dormantRows &&
              [withLineup.union, withLineup.flip, withLineup.dormant].allSatisfy { rows in
                  Set(rows.filter { $0.listedBy == ClaudeCLI.listedByLineup }.map(\.model)) == claudeLegacyIDs },
              "D-2 6b: every Claude row list keeps its rows and order; the seven lineup rows follow")
    // The catalog without the lineup (the 6a listing) counts the 33 legacy profiles `model_unavailable`
    // (claude); listed, they leave that count, and every other exclusion is identical.
    func lineupDelta(_ out: B.Output, _ base: B.Output) -> Bool {
        let expected = base.exclusions.compactMap { item -> C.Exclusion? in
            guard item.provider == "claude", item.reason == "model_unavailable" else { return item }
            var value = item; value.count -= 33
            return value.count > 0 ? value : nil
        }
        return base.exclusions.contains { $0.provider == "claude" && $0.reason == "model_unavailable" && $0.count >= 33 } &&
            out.exclusions == expected
    }
    for (label, claude, primary, codex) in [("dormant", withLineup.union, Optional(os1v290 + lineup290), codexListed),
                                            ("Claude flip", withLineup.flip, Optional(defaultHome290 + lineup290), codexListed),
                                            ("Codex delisted", withLineup.dormant, Optional(os1v290 + lineup290), codexDelisted)] {
        let baseClaude = claude.filter { $0.listedBy == nil }
        let basePrimary = primary.map { $0.filter { !lineup325.map { $0["value"] as! String }.contains($0["value"] as? String ?? "") } }
        let base = try B.build(input(explain, claude: baseClaude, primary: basePrimary, codex: codex))
        let out = try B.build(input(explain, claude: claude, primary: primary, codex: codex))
        let kept = out.candidates.filter { !claudeLegacyIDs.contains($0["model"] as? String ?? "") }
        let firstClaude = out.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String
        try check(try kept.map(rowText) == base.candidates.map(rowText) && out.admission == base.admission &&
                  lineupDelta(out, base) && out.referenceSuccession == base.referenceSuccession &&
                  (try successionWire(out)) == (try successionWire(base)) &&
                  Set(models(out)).intersection(claudeLegacyIDs) == claudeLegacyIDs &&
                  claudeLegacyIDs.allSatisfy { out.modelTiers[$0] == ModelTiers.tier(of: $0)?.rawValue } &&
                  firstClaude == base.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String,
                  "D-2 6b \(label): with the lineup rows, current rows, K11, reference_unavailable and the succession unchanged " +
                  "(\(reasons(out)) first \(firstClaude ?? "none") tiers \(claudeLegacyIDs.sorted().map { "\($0)=\(out.modelTiers[$0] ?? "-")" }))")
    }
    // Fable 5.1 absent and Fable 5 offered: the reference is unavailable, or R9's stand-in, never Fable 5. Since
    // G6-T (release 6b C6, 2026-11-23) Fable 5 is tiered frontier, so with Fable 5.1 absent it is the first Claude
    // row; the builder's reference_unavailable (or R9's stand-in) still withholds the pool's reference from it: Core
    // binds no reference, deep or escalation route under reference_unavailable (openclaw-rcc-tier-routing.test.mjs,
    // "stage 6b: the tiered legacy Fable 5 is never the Claude pool reference").
    let noFable51 = os1v290.filter { $0["resolvedModel"] as? String != "claude-fable-5-1" }
    for (label, primaryRows, secondary) in [("with the 2.1.325 secondary", noFable51 + lineup290, Optional(os1v325 + lineup325)),
                                            ("primary alone", noFable51 + lineup290, nil)] {
        let claude = ClaudeCLI.served(primary: ClaudeCLI.rows(primaryRows, binary: p290, isSafe: safe),
                                      secondaries: secondary.map { [ClaudeCLI.rows($0, binary: s325, isSafe: safe)] } ?? []).rows
        let baseClaude = claude.filter { $0.listedBy == nil }
        let base = try B.build(input(explain, claude: baseClaude, primary: noFable51))
        let out = try B.build(input(explain, claude: claude, primary: primaryRows))
        let successors = out.referenceSuccession.map(\.successor)
        let firstClaude = out.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String
        try check(models(out).contains("claude-fable-5") && !models(out).contains("claude-fable-5-1") &&
                  !successors.contains("claude-fable-5") && out.referenceSuccession == base.referenceSuccession &&
                  out.admission == base.admission && lineupDelta(out, base) &&
                  out.modelTiers["claude-fable-5"] == ModelTiers.tier(of: "claude-fable-5")?.rawValue &&
                  (firstClaude != "claude-fable-5" || reasons(out).contains("claude:reference_unavailable") ||
                   (!successors.isEmpty && !successors.contains("claude-fable-5"))) &&
                  (reasons(out).contains("claude:reference_unavailable") || successors.contains { $0 != "claude-fable-5" }),
                  "D-2 6b, Fable 5.1 absent (\(label)): reference_unavailable or the stand-in \(successors), never Fable 5 (\(reasons(out)) first \(firstClaude ?? "none"))")
    }
    print("R9 reference succession fixtures: \(checks) checks OK; model calls 0")
}

/// Fix F12 / F16: three durable-Core runs with a fake executor (no provider, no model call), the
/// shape of the reviewer's probe and of openclaw-rcc-tier-routing.test.mjs; prints their public snapshots.
let r9NoticeProbeScript = """
import {pathToFileURL} from 'node:url';
import {createHash, randomUUID} from 'node:crypto';
import {mkdtempSync, rmSync, chmodSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const m = await import(pathToFileURL(process.argv[1]).href);
m.configureLocalModel('qwen3.5:4b');
const sha = text => createHash('sha256').update(text).digest('hex');
function task(dir, text) {
  const policyText = 'R9 notice fixture policy.';
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: true, owner_policy: null};
  return {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: m.hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 1, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
}
function row(model, effort) {
  const now = Date.now(), id = ('codex-' + model + '-' + effort).replace(/[^A-Za-z0-9_-]/g, '_');
  return {id, surface: 'codex', transport: 'codex_app_server', account_id: 'account-1', model, effort, tools: ['read', 'execute'],
    scope: 'read_only', permission_profile: 'read_only', quota_pool: 'openai_codex', allowed_paths: [],
    configuration_sha256: sha('config:' + id), availability: 'available', availability_observed_at_ms: now - 100,
    availability_valid_until_ms: now + 30000, quota_remaining_fraction: 0.7, quota_observed_at_ms: now - 100,
    quota_valid_until_ms: now + 30000, quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const efforts = ['low', 'medium', 'high', 'xhigh', 'max'];
function catalog(request, standIn) {
  const ref = standIn ? 'gpt-6.2-astra' : 'gpt-6-astra';
  return {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256,
    candidates: [ref, 'gpt-6.1-sol', 'gpt-6-luna'].flatMap(model => efforts.map(effort => row(model, effort))),
    model_tiers: {'gpt-6.1-sol': 'workhorse', 'gpt-6-luna': 'fast', ...(standIn ? {} : {'gpt-6-astra': 'frontier'})},
    ...(standIn ? {reference_succession: [{pool: 'openai_codex', outgoing: 'gpt-6-astra', successor: 'gpt-6.2-astra', reason: 'delisted'}]} : {})};
}
const passes = async input => ({passed: typeof input.output === 'string' && input.output.startsWith('answer from '), reason: 'fixture'});
const certify = await m.registerNodeVerifiers(new Map([['fixture-sound', {id: 'fixture-sound', scope: 'read_only',
  surfaces: ['agent', 'chat'], soundness: 'sound_full', applies: () => true, verify: passes,
  refutations: [{instruction: 'Do one bounded task', output: 'fixture wrong answer'}]}]]));
const exec = (ticket, extra = {}) => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
  candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
  acknowledged_config: ticket.selected_config, observed_config: null, status: 'succeeded', dispatch_stage: 'dispatched',
  side_effects: 'none', output: 'answer from ' + ticket.selected_config.model + '/' + ticket.selected_config.effort,
  execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
  native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 4, output_tokens: 2},
  native_summary: JSON.stringify({node: ticket.node_id}), native_turn_terminated: true, ...extra});
const out = {};
for (const [name, standIn, certified, fails] of [['dormant', false, false, false], ['direct', true, false, false],
  ['escalated', true, true, false], ['failed', true, false, true]]) {
  const dir = mkdtempSync(join(tmpdir(), 'os1-r9-notice-')); chmodSync(dir, 0o700);
  try {
    const request = task(dir, 'Answer one question: notice fixture');
    const tickets = [];
    const runtime = await m.createRCCRuntime({stateDir: join(dir, 'state'), ...(certified ? {verifierRegistry: certify} : {}),
      catalog: async () => catalog(request, standIn),
      plan: async () => ({schema: 1, task_id: request.task_id, request_sha256: request.request_sha256,
        nodes: [{id: 'n', instruction: 'Do one bounded task', dependencies: [], kind: 'agent', scope: 'read_only', owned_paths: [], context_refs: []}]}),
      execute: async ticket => { tickets.push(ticket);
        if (fails) return exec(ticket, {status: 'failed', execution_verified: false, task_quality: 'failed', output: null});
        return certified && tickets.length === 1 ? exec(ticket, {output: ''}) : exec(ticket); },
      verifyTask: ({task: value, children}) => ({schema: 1, task_id: value.task_id, task_verified: children.every(c => c.state === 'completed'),
        output: children.map(c => c.output).join('\\n'), parity_state: 'unverified', reason: 'fixture'})});
    try {
      await runtime.submit(request);
      const snapshot = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 10000});
      out[name] = {snapshot, tickets: tickets.map(t => t.selected_config.model + '/' + t.selected_config.effort)};
    } finally { await runtime.close(); }
  } finally { rmSync(dir, {recursive: true, force: true}); }
}
process.stdout.write(JSON.stringify(out));
"""

/// One inline ES module against the sealed runtime module path (a real Node
/// import), the same runner as RCCNativeCatalogBuilderFixture's.
func r9JavascriptModule(_ script: String, arguments: [String] = [], input bytes: Data) throws -> String {
    let runtimeModule = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) +
        ["--input-type=module", "-e", script, runtimeModule.path] + arguments
    process.standardInput = input; process.standardOutput = output; process.standardError = errors
    try process.run(); try input.fileHandleForWriting.write(contentsOf: bytes); try input.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    _ = errors.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    return process.terminationStatus == 0 ? text : "error:exit"
}
