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
    let safe: (String) -> Bool = { $0.count <= 128 && $0.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:\[\]-]*$"#, options: .regularExpression) != nil }
    let p290 = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let s325 = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                sha256: String(repeating: "b", count: 64), primary: false)
    let unionRows = ClaudeCLI.union(primary: ClaudeCLI.rows(os1v290, binary: p290, isSafe: safe),
                                    secondaries: [ClaudeCLI.rows(os1v325, binary: s325, isSafe: safe)])
    let flipRows = ClaudeCLI.rows(defaultHome290, binary: nil, isSafe: safe)
    let dormantRows = ClaudeCLI.rows(os1v290, binary: nil, isSafe: safe)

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
    func input(_ request: String, claude: [ClaudeNativeRow], codex: [B.CodexModel] = codexListed) -> B.Input {
        var value = B.Input(taskID: "task-r9", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: "auto", requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
            profiles: profiles)
        value.claudeModels = claudeModels(claude); value.codexModels = codex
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
        let out = try B.build(input(explain, claude: native))
        try check(out.referenceSuccession.isEmpty && (try wire(out, explain))["reference_succession"] == nil &&
                  !reasons(out).contains("claude:reference_unavailable") && !reasons(out).contains("codex:reference_unavailable"),
                  "\(label): R9 dormant, no succession field, no reference_unavailable")
        let firstClaude = out.candidates.first { $0["quota_pool"] as? String == "anthropic_shared" }?["model"] as? String
        try check(firstClaude == "claude-fable-5-1" || firstClaude == "claude-fable-5-1[1m]" || firstClaude == "fable",
                  "\(label): the Fable 5.1 reference still leads its pool (\(firstClaude ?? "none"))")
        try check(B.successions(input(explain, claude: native), ceiling: { _, _ in "max" }).isEmpty, "\(label): no succession")
    }
    // The dormant union: "fable" still binds Fable 5.1 only, the exact Fable 5.2 id binds Fable 5.2 only.
    let fableWord = "fable로 돌려. " + explain
    let dormantFable = try B.build(input(fableWord, claude: unionRows))
    try check(dormantFable.intent.modelFamily == "fable" && !models(dormantFable).isEmpty &&
              models(dormantFable).allSatisfy { ["fable", "claude-fable-5-1", "claude-fable-5-1[1m]"].contains($0) },
              "dormant: the family word binds the pinned Fable 5.1 (decision 14): \(Set(models(dormantFable)))")
    var exact52 = input("use claude-fable-5-2 reasoning:max", claude: unionRows)
    exact52.routingIntentPolicyVersion = C.RoutingIntentV2.version; exact52.enableRoutingIntentV2 = true
    let exact52Out = try B.build(exact52)
    try check(exact52Out.intentV2?.exactModel == "claude-fable-5-2" && !models(exact52Out).isEmpty &&
              models(exact52Out).allSatisfy { $0 == "claude-fable-5-2" }, "dormant: the exact id binds exactly")

    // ---- Claude flip: the default-home 2.1.290 list (Fable row resolves to 5.2) ---------------
    let flip = try B.build(input(explain, claude: flipRows))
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
    var forged = flipWire
    forged["reference_succession"] = [["pool": "anthropic_shared", "outgoing": "claude-fable-5-1", "successor": "claude-opus-5-5",
                                       "reason": "delisted"]]
    try check((try? C.decodeCatalog(JSONSerialization.data(withJSONObject: forged))) == nil, "the contract refuses an undeclared successor")
    forged["reference_succession"] = [["pool": "anthropic_shared", "outgoing": "claude-fable-5-1", "successor": "claude-fable-5-2",
                                       "reason": "quota_zero"]]
    try check((try? C.decodeCatalog(JSONSerialization.data(withJSONObject: forged))) == nil, "the contract refuses another reason")
    // The family word alone binds the successor while succession is active; the exact ids bind exactly.
    let flipFable = try B.build(input(fableWord, claude: flipRows))
    try check(flipFable.intent.modelFamily == "fable" && !models(flipFable).isEmpty && models(flipFable).allSatisfy { $0 == "claude-fable-5-2" },
              "flip: \"fable로 돌려\" binds claude-fable-5-2: \(Set(models(flipFable)))")
    var exact51 = input("use claude-fable-5-1 reasoning:max", claude: flipRows)
    exact51.routingIntentPolicyVersion = C.RoutingIntentV2.version; exact51.enableRoutingIntentV2 = true
    let exact51Out = try? B.build(exact51)
    try check(exact51Out.map { !models($0).contains { $0.hasPrefix("claude-fable-5-1") || $0 == "fable" } && !models($0).contains("claude-fable-5-2") } ?? true,
              "flip: the exact delisted id never binds the stand-in")
    var flipExact52 = input("use claude-fable-5-2 reasoning:max", claude: flipRows)
    flipExact52.routingIntentPolicyVersion = C.RoutingIntentV2.version; flipExact52.enableRoutingIntentV2 = true
    try check(models(try B.build(flipExact52)).allSatisfy { $0 == "claude-fable-5-2" }, "flip: the exact successor id binds exactly")

    // ---- 17a: quota exhaustion and cooldown never fire R9 -------------------------
    var cooled = input(explain, claude: flipRows); cooled.claudeAccountQuotaBackoff = true
    var familyCooled = input(explain, claude: flipRows); familyCooled.claudeQuotaBackoffFamilies = ["fable"]
    var zero = input(explain, claude: flipRows); zero.claudeQuota = quota("acct-claude", used: 100)
    for (label, value) in [("account cooldown", cooled), ("family cooldown", familyCooled), ("quota zero", zero)] {
        let out = try B.build(value)
        try check(out.referenceSuccession.isEmpty && (try wire(out, explain))["reference_succession"] == nil, "17a \(label): no succession")
    }
    // Neither the reference nor a successor: today's reference_unavailable.
    let neither = try B.build(input(explain, claude: flipRows.filter { !$0.model.hasPrefix("claude-fable-5-2") }))
    try check(neither.referenceSuccession.isEmpty && reasons(neither).contains("claude:reference_unavailable"),
              "no successor row: reference_unavailable as before")
    // The successor without a signed row at its ceiling never stands in.
    var unsigned = input(explain, claude: flipRows)
    unsigned.profiles.removeAll { $0.model == "claude-fable-5-2" && $0.effort == "max" }
    let unsignedOut = try B.build(unsigned)
    try check(unsignedOut.referenceSuccession.isEmpty && reasons(unsignedOut).contains("claude:reference_unavailable"),
              "no signed successor row at its ceiling: no succession")

    // ---- Codex hypothetical: gpt-6-astra delisted, gpt-6.2-astra listed -----------
    let codexFlip = try B.build(input(explain, claude: dormantRows, codex: codexDelisted))
    try check(codexFlip.referenceSuccession == [RoutingLaw.Succession(provider: "codex", outgoing: "gpt-6-astra",
                                                                      successor: "gpt-6.2-astra", ceiling: "ultra")] &&
              !reasons(codexFlip).contains("codex:reference_unavailable") &&
              codexFlip.candidates.first { $0["quota_pool"] as? String == "openai_codex" }?["model"] as? String == "gpt-6.2-astra",
              "Codex hypothetical: succession at ultra, the stand-in first in its pool")
    var exhausted = input(explain, claude: dormantRows, codex: codexDelisted); exhausted.codexQuotaExhaustedModels = ["gpt-6.1-sol"]
    try check(try B.build(exhausted).referenceSuccession.isEmpty, "17a: a Codex quota-exhausted model holds R9")
    let astraWord = "astra로 돌려. " + explain
    try check(models(try B.build(input(astraWord, claude: dormantRows, codex: codexDelisted))).allSatisfy { $0 == "gpt-6.2-astra" } &&
              !models(try B.build(input(astraWord, claude: dormantRows, codex: codexListed))).contains("gpt-6.2-astra"),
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
    let claudeOnlyFlip = try B.build(input(explain, claude: flipRows, codex: []))
    let flipRoute = try core(claudeOnlyFlip, explain)
    try check(flipRoute.hasPrefix("claude-fable-5-2@max|reference_served_by_claude_fable_5_2_bar_claude_fable_5_1,") &&
              !flipRoute.contains("error"), "end to end, Claude flip: Core serves the stand-in at max with its token: \(flipRoute)")
    let claudeOnlyDormant = try B.build(input(explain, claude: unionRows, codex: []))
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
    let codexOnlyFlip = try B.build(input(explain, claude: [], codex: codexDelisted))
    let codexRoute = try core(codexOnlyFlip, explain)
    try check(codexRoute.hasPrefix("gpt-6.2-astra@ultra|reference_served_by_gpt_6_2_astra_bar_gpt_6_astra,"),
              "end to end, Codex hypothetical: the stand-in at ultra with its token: \(codexRoute)")

    // ---- Escalation fallback, receipts and the route notice --------------------------
    let full = ["low", "medium", "high", "xhigh", "max", "ultra"]
    try check(RoutingLaw.escalationReference(codex: [("gpt-6-astra", full)], claude: [])! == ("codex", "gpt-6-astra", "ultra") &&
              RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: [])! == ("codex", "gpt-6.2-astra", "ultra") &&
              RoutingLaw.escalationReference(codex: [("gpt-6.2-astra", full)], claude: [], held: ["codex"]) == nil &&
              RoutingLaw.escalationReference(codex: [("gpt-6-astra", ["max"]), ("gpt-6.2-astra", full)], claude: []) == nil &&
              RoutingLaw.escalationReference(codex: [], claude: [("claude-fable-5-2", all)])! == ("claude", "claude-fable-5-2", "max") &&
              RoutingLaw.escalationReference(codex: [], claude: [("claude-fable-5-1[1m]", ["high"]), ("claude-fable-5-2", all)]) == nil,
              "escalation: the reference, else the successor only while the reference id is unlisted and not quota-held")
    try check(C.referenceSuccession(reason: "resolver;reference_served_by_claude_fable_5_2_bar_claude_fable_5_1;route_reference")! ==
                ("claude-fable-5-2", "claude-fable-5-1") &&
              C.referenceSuccession(reason: "reference_served_by_gpt_6_2_astra_bar_gpt_6_astra")! == ("gpt-6.2-astra", "gpt-6-astra") &&
              C.referenceSuccession(reason: "route_reference;reference_served_by_x_bar_y") == nil, "receipt token parse")
    print("R9 reference succession fixtures: \(checks) checks OK; model calls 0")
}

/// One inline ES module against the sealed runtime module path (a real Node
/// import), the same runner as RCCNativeCatalogBuilderFixture's.
private func r9JavascriptModule(_ script: String, arguments: [String] = [], input bytes: Data) throws -> String {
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
