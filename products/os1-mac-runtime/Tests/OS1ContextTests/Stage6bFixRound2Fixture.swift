import Foundation
import OS1Context

/// Release 6b fix round 2 (LEAD-DECISIONS-6 S6-L20, S6-L26, S6-L27): the
/// builder's side, checked end to end through the real Core
/// (`Resources/openclaw-os1-bridge/rcc-runtime.mjs`, run by node) where a
/// route decides. S6-L20: every catalog states each offering pool's
/// reference model names (`reference_models`), an explicit route test records
/// the reference hold too, and nothing binds the tiered legacy Fable 5 as a
/// reference: the stage-5 two-account catalog is built from the committed
/// F6-C0 probe bytes (Tests/Fixtures/claude-cli-lineup: lua lists Fable 5.1,
/// claude-2 only Fable 5 and 5.2). S6-L26: a route's family word never binds
/// a legacy or held model. S6-L27: the legacy reading binds a named exact id.
func runStage6bFixRound2Fixtures() throws {
    var checks = 0, failed = 0, group = ""
    // Release 6b fix round 2 (S6-L40, FX1-R1): with OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every
    // failing check, per group, instead of stopping at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound2Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L20 reference names", runFix2ReferenceNames),
        ("S6-L26 route family words", runFix2FamilyWords),
        ("S6-L27 exact ids", runFix2ExactIDs),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound2Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 2 (S6-L20 reference names, S6-L26 route family words, S6-L27 exact ids): \(checks) checks OK; model calls 0")
}

private typealias B = RCCNativeCatalogBuilder
private typealias C = RCCRuntimeContract
private let fix2Now = Date(timeIntervalSince1970: 1_790_000_000)
// Synthetic dispatch-account ids (never a real account record id).
private let fix2Lua = "a1b2c3d4-0001-4a4d-8b24-000000000001", fix2Two = "b5c6d7e8-0002-4e0e-9ff5-000000000002"
private let fix2Root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The signed profiles exactly as the host loads them (Config/production.json).
private func fix2Profiles() throws -> [B.Profile] {
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: fix2Root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    return (config["execution_profiles"] as! [String: [String: Any]]).sorted { $0.key < $1.key }.compactMap { key, value in
        guard let provider = value["provider"] as? String, ["codex", "claude"].contains(provider) else { return nil }
        return .init(action: key, provider: provider, model: value["model"] as! String, effort: value["effort"] as! String)
    }
}
/// One committed F6-C0 probe's `models` rows.
private func fix2Probe(_ run: String) throws -> [[String: Any]] {
    let data = try Data(contentsOf: fix2Root.appendingPathComponent("Tests/Fixtures/claude-cli-lineup/" + run + ".stdout.jsonl"))
    for line in data.split(separator: 10) {
        guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              message["type"] as? String == "control_response", let response = message["response"] as? [String: Any],
              let body = response["response"] as? [String: Any], let rows = body["models"] as? [[String: Any]] else { continue }
        return rows
    }
    throw NSError(domain: "Stage6bFixRound2Fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: run + ": no inventory"])
}
/// One account's served inventory (2.1.290 primary + 2.1.325 secondary, both with the lineup) as the host's builder
/// input (`ModelAvailability.claudeCatalogs`: a profiled name at its profiled efforts, ranked by its native row), and
/// R9's raw list (the primary's built-in rows).
private func fix2Account(_ account: String, profiles: [B.Profile]) throws -> (models: [B.ClaudeModel], nativeIDs: [String]?) {
    let p290 = ClaudeCLI.Binary(path: "/fixture/cli/claude/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let s325 = ClaudeCLI.Binary(path: "/fixture/cli/claude/2.1.325/claude", version: "2.1.325", sha256: String(repeating: "b", count: 64), primary: false)
    let primaryRaw = try fix2Probe(account + "-2.1.290-lineup")
    let served = ClaudeCLI.served(primary: ClaudeCLI.rows(primaryRaw, binary: p290, isSafe: ModelIdentifier.isSafe),
                                  secondaries: [ClaudeCLI.rows(try fix2Probe(account + "-2.1.325-lineup"), binary: s325, isSafe: ModelIdentifier.isSafe)]).rows
    var ranks: [String: Int] = [:]
    for row in served where ranks[(row.binary?.version ?? "") + "\0" + row.invocation] == nil {
        ranks[(row.binary?.version ?? "") + "\0" + row.invocation] = ranks.count
    }
    let models = served.compactMap { row -> B.ClaudeModel? in
        let mapped = Set(profiles.filter { $0.provider == "claude" && $0.model == row.model }.map(\.effort))
        let efforts = row.efforts.filter { mapped.contains($0) || ($0 == "none" && mapped.contains("none")) }
        guard !efforts.isEmpty else { return nil }
        return .init(model: row.model, supportedEfforts: efforts, nativeRank: ranks[(row.binary?.version ?? "") + "\0" + row.invocation],
                     resolvedModel: row.resolvedModel)
    }
    return (models, ClaudeCLI.listedIDs(primaryRaw))
}
private func fix2Quota(_ account: String, used: Double) -> BackendHealth.QuotaSnapshot {
    .init(accountID: account, observedAt: fix2Now.addingTimeInterval(-5), source: .claudeNative,
          windows: [.init(bucket: "weekly", usedPercent: used, resetsAt: fix2Now.addingTimeInterval(3 * 86_400))])
}
private let fix2CodexModels: [B.CodexModel] = [
    .init(slug: "gpt-6-astra", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 0),
    .init(slug: "gpt-6.1-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 1),
    .init(slug: "gpt-6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 2)]
private func fix2Input(_ request: String, profiles: [B.Profile], codex: Bool = true) -> B.Input {
    var value = B.Input(taskID: "task-fix2", requestSHA256: C.digest(Data(request.utf8)), request: request,
        providerPreference: "auto", requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: fix2Now, showCodex: codex, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = fix2CodexModels; value.codexNativeIDs = fix2CodexModels.map(\.slug)
    value.auth = ["codex": .subscription, "claude": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": fix2Lua]
    value.codexQuota = .init(accountID: "acct-codex", observedAt: fix2Now.addingTimeInterval(-5), source: .codexNative,
                             windows: [.init(bucket: "primary", usedPercent: 90, resetsAt: fix2Now.addingTimeInterval(48 * 3600))])
    value.ownerScope = .readOnly
    return value
}
private func fix2Wire(_ output: B.Output, _ request: String) throws -> (data: Data, object: [String: Any]) {
    let data = try B.catalogData(output, taskID: "task-fix2", requestSHA256: C.digest(Data(request.utf8)))
    return (data, try JSONSerialization.jsonObject(with: data) as! [String: Any])
}
private func fix2Holds(_ output: B.Output) -> [String] {
    output.exclusions.filter { $0.reason == "reference_unavailable" }
        .map { "\($0.provider):\($0.reason)" + ($0.pools.map { "@" + $0.map { String($0.suffix(36).prefix(8)) }.joined(separator: ",") } ?? "") }
}

/// What the real Core binds for one node on exactly these catalog bytes ("<pool>/<model>/<effort>" or "error:<code>"):
/// an Auto task (v1, or v2 with the marker) or an explicit route test's route `route`.
private func fix2CoreRoute(_ catalog: Data, request: String, v2: Bool = false, routes: [[String: String]]? = nil, route: Int = 0) throws -> String {
    let script = """
    import {pathToFileURL} from 'node:url';
    import {readFileSync} from 'node:fs';
    const core=await import(pathToFileURL(process.argv[1]).href);
    core.configureLocalModel('qwen3.5:4b');
    const catalog=JSON.parse(readFileSync(0,'utf8'));
    const [now,request,v2,routes,ordinal]=[Number(process.argv[2]),process.argv[3],process.argv[4]==='1',JSON.parse(process.argv[5]),Number(process.argv[6])];
    const id=routes?'requested-'+(ordinal+1):'n';
    const instruction=routes?routes[ordinal].instruction:request;
    const task={schema:1,mode:routes?'explicit_routing_test':'auto',task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,
      material_refs:[],budget:{max_cost_units:null},host_context:{require_read_only:true,provider_preference:'auto',
      ...(routes?{explicit_routes:routes}:{})},...(v2?{routing_intent_policy_version:'r10_joint_selection_v2'}:{})};
    const plan={schema:1,task_id:catalog.task_id,request_sha256:catalog.request_sha256,nodes:[{id,instruction,dependencies:[],
      kind:'agent',scope:'read_only',owned_paths:[],context_refs:[]}]};
    try {
      core.validateCatalog(catalog,task);
      const d=core.resolveRoutePlan(plan,task,catalog,now).decisions[id];
      process.stdout.write(`${d.quota_pool}/${d.model}/${d.effort}`);
    } catch (error) { process.stdout.write('error:'+(error.code??error.message)); }
    """
    let module = fix2Root.appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    let routeJSON = routes.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) } ?? "null"
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) +
        ["--input-type=module", "-e", script, module.path, String(Int64(fix2Now.timeIntervalSince1970 * 1000) + 1), request,
         v2 ? "1" : "0", routeJSON, String(route)]
    process.standardInput = input; process.standardOutput = output; process.standardError = errors
    try process.run(); try input.fileHandleForWriting.write(contentsOf: catalog); try input.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    _ = errors.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    return process.terminationStatus == 0 ? text : "error:node_exit_\(process.terminationStatus)"
}

// MARK: S6-L20

private func runFix2ReferenceNames(check: (Bool, String) throws -> Void) throws {
    let profiles = try fix2Profiles()
    let lua = try fix2Account("lua", profiles: profiles), two = try fix2Account("claude-2", profiles: profiles)
    let luaPool = "anthropic_shared@" + fix2Lua, twoPool = "anthropic_shared@" + fix2Two
    try check(lua.models.contains { $0.model == "claude-fable-5-1" } && lua.models.contains { $0.model == "claude-fable-5" } &&
              !two.models.contains { $0.model.hasPrefix("claude-fable-5-1") } && two.models.contains { $0.model == "claude-fable-5" } &&
              two.models.contains { $0.model == "claude-fable-5-2" },
              "the committed probes: lua serves Fable 5.1 and the lineup's Fable 5; claude-2 serves Fable 5 and 5.2, never 5.1 (X1)")
    func twoAccounts(_ request: String, v2: Bool = false, routes: [String]? = nil, luaUsed: Double = 95, twoUsed: Double = 5,
                     codex: Bool = false, luaRefused: Set<String> = []) throws -> B.Output {
        var value = fix2Input(request, profiles: profiles, codex: codex)
        value.claudeAccounts = [
            .init(id: fix2Lua, label: "lua", auth: .subscription, models: lua.models, nativeIDs: lua.nativeIDs, quota: fix2Quota(fix2Lua, used: luaUsed),
                  unavailableModels: luaRefused),
            .init(id: fix2Two, label: "claude-2", auth: .subscription, models: two.models, nativeIDs: two.nativeIDs, quota: fix2Quota(fix2Two, used: twoUsed))]
        if v2 { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
        if let routes { value.explicitRouteSurfaces = routes; value.explicitRouteIntents = routes.map { _ in RoutingIntent() } }
        return try B.build(value)
    }
    let luaNames = ["claude-fable-5-1", "claude-fable-5-1[1m]", "fable"]
    let review = "Review this design", effort = "리즈닝 max로 이 설계 검토해줘"

    // Auto: the statement per instance; claude-2 holds; R9 stays dormant (lua lists 5.1).
    let auto = try twoAccounts(review)
    let autoWire = try fix2Wire(auto, review)
    let stated = autoWire.object["reference_models"] as? [String: [String]]
    try check(stated?[twoPool] == [] && (stated?[luaPool].map { Set($0).isSubset(of: luaNames) && $0.contains("claude-fable-5-1") } ?? false) &&
              stated?.count == 2 && auto.referenceSuccession.isEmpty,
              "Auto: lua states Fable 5.1's names, claude-2 states none; R9 dormant (\(stated ?? [:]))")
    try check(fix2Holds(auto) == ["claude:reference_unavailable@" + String(fix2Two.prefix(8))],
              "Auto: only claude-2 holds its reference (\(fix2Holds(auto)))")
    try check(auto.candidates.first { $0["quota_pool"] as? String == twoPool }?["model"] as? String == "claude-fable-5",
              "claude-2's first row is the tiered legacy Fable 5 (X1's trigger)")
    try check((try C.decodeCatalog(autoWire.data)).referenceModels == stated, "the contract decodes the statement")
    try check((try fix2CoreRoute(autoWire.data, request: review)) == luaPool + "/claude-fable-5-1/max",
              "Auto through Core: lua's Fable 5.1, never claude-2's Fable 5 (claude-2 scores higher)")

    // A v1 and a v2 effort word: the same statement; Core never applies the word to Fable 5.
    for v2 in [false, true] {
        let out = try twoAccounts(effort, v2: v2)
        let wire = try fix2Wire(out, effort)
        try check(wire.object["reference_models"] as? [String: [String]] == stated,
                  "\(v2 ? "v2" : "v1") effort word: the same reference statement")
        try check((try fix2CoreRoute(wire.data, request: effort, v2: v2)) == luaPool + "/claude-fable-5-1/max",
                  "\(v2 ? "v2" : "v1") effort word through Core: lua's Fable 5.1 at max, never claude-2's Fable 5")
    }

    // An explicit route test: the builder now records claude-2's hold; no route binds Fable 5 as a reference.
    let routes = [["surface": "claude", "instruction": review], ["surface": "claude", "instruction": "리즈닝 max로 검토해줘"]]
    var explicitInput = fix2Input("Route two tasks", profiles: profiles, codex: false)
    explicitInput.claudeAccounts = [
        .init(id: fix2Lua, label: "lua", auth: .subscription, models: lua.models, nativeIDs: lua.nativeIDs, quota: fix2Quota(fix2Lua, used: 95)),
        .init(id: fix2Two, label: "claude-2", auth: .subscription, models: two.models, nativeIDs: two.nativeIDs, quota: fix2Quota(fix2Two, used: 5))]
    explicitInput.explicitRouteSurfaces = ["claude", "claude"]
    explicitInput.explicitRouteIntents = [RoutingIntent(), RoutingIntent(effort: "max")]
    let explicit = try B.build(explicitInput)
    let explicitWire = try fix2Wire(explicit, "Route two tasks")
    try check(fix2Holds(explicit) == ["claude:reference_unavailable@" + String(fix2Two.prefix(8))] &&
              explicitWire.object["reference_models"] as? [String: [String]] == stated,
              "an explicit route test records claude-2's reference hold and the same statement (\(fix2Holds(explicit)))")
    for index in 0..<2 {
        try check((try fix2CoreRoute(explicitWire.data, request: "Route two tasks", routes: routes, route: index)) == luaPool + "/claude-fable-5-1/max",
                  "explicit route \(index + 1) through Core: lua's Fable 5.1, never Fable 5")
    }

    // Fable 5.1 refused on lua (an S6-10 receipt): no instance states a reference; with Codex, Codex serves.
    let refused = try twoAccounts(effort, codex: true, luaRefused: ["claude-fable-5-1", "claude-fable-5-1[1m]", "fable"])
    let refusedWire = try fix2Wire(refused, effort)
    try check((refusedWire.object["reference_models"] as? [String: [String]])?[luaPool] == [] &&
              (refusedWire.object["reference_models"] as? [String: [String]])?[twoPool] == [] &&
              (refusedWire.object["reference_models"] as? [String: [String]])?["openai_codex"] == ["gpt-6-astra"],
              "after lua's Fable 5.1 refusal neither instance states a reference; Codex states gpt-6-astra")
    try check((try fix2CoreRoute(refusedWire.data, request: effort)) == "openai_codex/gpt-6-astra/max",
              "after the refusal through Core: the Codex reference, never Fable 5")
    let refusedAlone = try twoAccounts(effort, luaRefused: ["claude-fable-5-1", "claude-fable-5-1[1m]", "fable"])
    try check((try fix2CoreRoute(try fix2Wire(refusedAlone, effort).data, request: effort)).hasPrefix("error:no_dispatchable_candidate"),
              "after the refusal without Codex: a hold, never Fable 5")

    // claude-2 alone: R9 activates (its primary list lacks 5.1) and the stand-in Fable 5.2 is the stated reference.
    var aloneInput = fix2Input(review, profiles: profiles, codex: false)
    aloneInput.claudeModels = two.models; aloneInput.claudeNativeIDs = two.nativeIDs
    aloneInput.accountIDs["claude"] = fix2Two; aloneInput.claudeQuota = fix2Quota(fix2Two, used: 5)
    let alone = try B.build(aloneInput)
    try check((try fix2Wire(alone, review).object["reference_models"] as? [String: [String]]) == ["anthropic_shared": ["claude-fable-5-2"]] &&
              alone.referenceSuccession.map(\.successor) == ["claude-fable-5-2"],
              "claude-2 alone: R9's stand-in Fable 5.2 is the stated reference, never Fable 5")
    try check((try fix2CoreRoute(try fix2Wire(alone, review).data, request: review)) == "anthropic_shared/claude-fable-5-2/max",
              "claude-2 alone through Core: the stand-in Fable 5.2")

    // A single-account catalog with Fable 5.1: the statement's names and the reference unchanged.
    var single = fix2Input(review, profiles: profiles, codex: true)
    single.claudeModels = lua.models; single.claudeNativeIDs = lua.nativeIDs; single.claudeQuota = fix2Quota(fix2Lua, used: 10)
    let singleOut = try B.build(single)
    let singleStated = try fix2Wire(singleOut, review).object["reference_models"] as? [String: [String]]
    try check(singleStated?["openai_codex"] == ["gpt-6-astra"] &&
              (singleStated?["anthropic_shared"].map { Set($0).isSubset(of: luaNames) && $0.contains("claude-fable-5-1") } ?? false) &&
              fix2Holds(singleOut).isEmpty, "one account: each pool states its routing-law reference's names; no hold")
}

// MARK: S6-L26

private func runFix2FamilyWords(check: (Bool, String) throws -> Void) throws {
    let profiles = try fix2Profiles()
    let lua = try fix2Account("lua", profiles: profiles)
    // No Opus 5.5 row (an S6-10 receipt on it); Codex lists 5.6 Terra, not 6.1 Terra.
    var value = fix2Input("Route two tasks", profiles: profiles)
    value.claudeModels = lua.models; value.claudeNativeIDs = lua.nativeIDs; value.claudeQuota = fix2Quota(fix2Lua, used: 10)
    value.claudeUnavailableModels = ["claude-opus-5-5", "opus", "default"]
    value.codexModels = fix2CodexModels + [.init(slug: "gpt-5.6-terra", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 3)]
    value.codexNativeIDs = value.codexModels.map(\.slug)
    value.explicitRouteSurfaces = ["claude", "codex"]
    value.explicitRouteIntents = [RoutingIntent.parse("opus로 돌려줘"), RoutingIntent.parse("terra로 돌려줘")]
    try check(value.explicitRouteIntents?.map(\.modelFamily) == ["opus", "terra"], "the routes' own family words")
    let out = try B.build(value)
    let wire = try fix2Wire(out, "Route two tasks")
    let excluded = wire.object["family_word_excluded_models"] as? [String] ?? []
    try check(Set(["claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "gpt-5.6-terra"]).isSubset(of: excluded) &&
              !excluded.contains("claude-sonnet-5") && !excluded.contains("claude-fable-5"),
              "the routes' family words exclude their legacy models only (\(excluded))")
    try check(out.candidates.contains { $0["model"] as? String == "claude-opus-4-8" } &&
              out.candidates.contains { $0["model"] as? String == "gpt-5.6-terra" },
              "the explicit route test keeps its candidate set (legacy rows stay offered by name)")
    let routes = [["surface": "claude", "instruction": "opus로 돌려줘"], ["surface": "codex", "instruction": "terra로 돌려줘"]]
    try check((try fix2CoreRoute(wire.data, request: "Route two tasks", routes: routes, route: 0)).hasPrefix("error:no_dispatchable_candidate"),
              "\"claude: opus로\" with no Opus 5.5 row binds no legacy Opus")
    try check((try fix2CoreRoute(wire.data, request: "Route two tasks", routes: routes, route: 1)).hasPrefix("error:no_dispatchable_candidate"),
              "\"codex: terra로\" binds no gpt-5.6-terra")
    try check((try C.decodeCatalog(wire.data)).familyWordExcludedModels == excluded, "the contract decodes the exclusions")
    // With Opus 5.5 offered the word binds it; Auto catalogs never carry the field.
    value.claudeUnavailableModels = []
    let current = try fix2Wire(try B.build(value), "Route two tasks")
    try check((try fix2CoreRoute(current.data, request: "Route two tasks", routes: routes, route: 0)) == "anthropic_shared/claude-opus-5-5/max",
              "with Opus 5.5 offered, \"opus\" binds it")
    var auto = value; auto.explicitRouteSurfaces = nil; auto.explicitRouteIntents = nil; auto.request = "opus로 돌려줘"
    try check((try fix2Wire(try B.build(auto), "opus로 돌려줘")).object["family_word_excluded_models"] == nil,
              "a whole-request family word filters rows instead (no field)")
}

// MARK: S6-L27

private func runFix2ExactIDs(check: (Bool, String) throws -> Void) throws {
    let profiles = try fix2Profiles()
    let lua = try fix2Account("lua", profiles: profiles)
    /// A legacy (unmarked, v1) task: a provider tile or Fleet profile (`preference`), Auto, a readback.
    func legacy(_ request: String, preference: String = "auto", readOnly: Bool = true) -> B.Input {
        var value = fix2Input(request, profiles: profiles)
        value.providerPreference = preference; value.requireReadOnly = readOnly
        value.claudeModels = lua.models; value.claudeNativeIDs = lua.nativeIDs; value.claudeQuota = fix2Quota(fix2Lua, used: 10)
        value.codexModels = fix2CodexModels + [.init(slug: "gpt-5.6-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 3)]
        value.codexNativeIDs = value.codexModels.map(\.slug)
        return value
    }
    func models(_ output: B.Output) -> Set<String> { Set(output.candidates.compactMap { $0["model"] as? String }) }
    /// The exact model bound end to end: the builder's catalog through the real Core.
    func bound(_ value: B.Input) throws -> (output: B.Output, route: String) {
        let output = try B.build(value)
        return (output, try fix2CoreRoute(try fix2Wire(output, value.request).data, request: value.request))
    }

    // Claude tile + claude-opus-4-8; Codex tile + gpt-5.6-sol; a Fleet "claude" profile + an exact id.
    for (label, request, preference, model, pool) in [
        ("the Claude tile", "claude-opus-4-8로 이 함수 리뷰해줘", "claude", "claude-opus-4-8", "anthropic_shared"),
        ("the Codex tile", "gpt-5.6-sol로 돌려. 리즈닝 low.", "codex", "gpt-5.6-sol", "openai_codex"),
        ("a Fleet claude profile", "use claude-opus-4-7 for this review", "claude", "claude-opus-4-7", "anthropic_shared"),
        ("configured Auto (legacy reading)", "claude-sonnet-4-6로 이 문단 다듬어 줘", "auto", "claude-sonnet-4-6", "anthropic_shared")] {
        let value = legacy(request, preference: preference)
        try check(B.v1ExactReading(value) == .exact(model) && RoutingIntent.parse(request).modelFamily != nil,
                  "\(label): the legacy family word is replaced by v2's exact id \(model)")
        let (output, route) = try bound(value)
        try check(output.intent.exactModel == model && output.intent.modelFamily == nil && models(output) == [model],
                  "\(label): the catalog keeps only \(model)'s rows (\(models(output)))")
        try check(((try fix2Wire(output, request)).object["routing_intent"] as? [String: Any])?["exact_model"] as? String == model,
                  "\(label): routing_intent names the exact model")
        let effort = request.contains("리즈닝 low") ? "low" : "max"
        try check(route == "\(pool)/\(model)/\(effort)", "\(label) through Core: \(model) runs (\(route)), never the family's current model")
    }
    // Claude tile + a Codex id: an explained explicit_constraint_unavailable refusal that names it.
    let outside = legacy("gpt-5.6-sol로 돌려줘", preference: "claude")
    try check(B.v1ExactReading(outside) == .outOfScope("gpt-5.6-sol"), "the Claude tile + a Codex id is outside the task's scope")
    do { _ = try B.build(outside); try check(false, "a Codex id on the Claude tile must not build") }
    catch B.Failure.explicitConstraintUnavailable(let model) { try check(model == "gpt-5.6-sol", "the refusal names gpt-5.6-sol") }
    let sentence = B.explicitConstraintMessage(outside, model: "gpt-5.6-sol")
    try check(sentence.contains("gpt-5.6-sol") && sentence.contains("Claude") && sentence.contains("실행하지 않았어"),
              "the sentence names the model and the scope in the request's language: \(sentence)")
    try check(C.catalogRefusalKinds.contains("explicit_constraint_unavailable"), "the contract knows the refusal kind")

    // An App correction that cannot be steered: the latest correction decides, then the original request.
    // Fix round 3c (S6-L66): a correction changes the model only by a whole-sentence template ("X로 다시 해줘" is none:
    // it is refused, below; it bound claude-opus-4-7 before).
    let continued = ExecutionSteering.continuation(original: "claude-opus-4-8로 이 함수 리뷰해줘", correction: "그게 아니라 claude-opus-4-7로 해줘")
    try check(ExecutionSteering.continuationParts(continued).map { $0.original == "claude-opus-4-8로 이 함수 리뷰해줘" &&
              $0.correction == "그게 아니라 claude-opus-4-7로 해줘" } == true, "the continuation splits into its two parts")
    let again = legacy(ExecutionSteering.continuation(original: "claude-opus-4-8로 이 함수 리뷰해줘", correction: "그게 아니라 claude-opus-4-7로 다시 해줘"))
    try check({ if case .refused(let sentence) = B.v1ExactReading(again) { return sentence.contains("'claude-opus-4-7로 해줘'") }; return false }(),
              "fix round 3c: \"X로 다시 해줘\" is no template: refused, saying how to say it (\(B.v1ExactReading(again)))")
    let correctionOut = try bound(legacy(continued))
    try check(B.v1ExactReading(legacy(continued)) == .exact("claude-opus-4-7") && models(correctionOut.output) == ["claude-opus-4-7"] &&
              correctionOut.route == "anthropic_shared/claude-opus-4-7/max",
              "a non-steerable correction naming claude-opus-4-7 after a claude-opus-4-8 task binds claude-opus-4-7 (\(correctionOut.route))")
    let shorter = ExecutionSteering.continuation(original: "claude-opus-4-8로 이 함수 리뷰해줘", correction: "그게 아니라 더 짧게 해줘")
    try check(B.v1ExactReading(legacy(shorter)) == .exact("claude-opus-4-8"),
              "a correction naming no exact id leaves the original request to decide (claude-opus-4-8)")
    let nested = ExecutionSteering.continuation(original: continued, correction: "잠깐, 리즈닝 low로")
    try check(B.v1ExactReading(legacy(nested)) == .exact("claude-opus-4-7"), "a nested correction keeps its latest named id")
    // Two different ids in one correction: refused as v2 refuses it (conflicting), with its sentence.
    let two = ExecutionSteering.continuation(original: "claude-opus-4-8로 리뷰해줘", correction: "그게 아니라 claude-opus-4-7로 돌려. claude-sonnet-4-6로 돌려.")
    let twoInput = legacy(two)
    // Fix round 3b (S6-L61): the correction segment's own sentence names both ids and says how to name one.
    // Fix round 3c (S6-L66): the sentence for several routing words ("모델 이름으로 해줘").
    if case .refused(let sentence) = B.v1ExactReading(twoInput) {
        try check(sentence.contains("claude-opus-4-7") && sentence.contains("claude-sonnet-4-6") && sentence.contains("'모델 이름으로 해줘'"),
                  "the correction segment decided: \(sentence)")
    } else { try check(false, "two ids in one correction must be unresolved") }
    do { _ = try B.build(twoInput); try check(false, "two ids in one correction must not build") }
    catch B.Failure.intentUnresolved { try check(B.unresolvedIntentMessage(twoInput).contains("하나만"), "the conflicting sentence") }
    // A read-only readback whose quoted objective names an exact id binds it (never the family's current model).
    let readback = legacy(BackendRecovery.readbackPrompt(objective: "claude-opus-4-8로 이 함수 리뷰해줘"), readOnly: true)
    let readbackOut = try bound(readback)
    try check(B.v1ExactReading(readback) == .exact("claude-opus-4-8") && models(readbackOut.output) == ["claude-opus-4-8"] &&
              readbackOut.route == "anthropic_shared/claude-opus-4-8/max", "a read-only readback naming claude-opus-4-8 binds it")
    // An unregistered exact id is refused as v2 refuses it.
    let unregistered = legacy("claude-opus-4-1로 돌려줘", preference: "claude")
    do { _ = try B.build(unregistered); try check(false, "an unregistered id must not build") }
    catch B.Failure.intentUnresolved {
        try check(B.unresolvedIntentMessage(unregistered).contains("claude-opus-4-1") &&
                  B.unresolvedIntentMessage(unregistered).contains("claude-opus-4-8"), "the unregistered sentence lists the registered Opus ids")
    }

    // Unchanged: family words keep the legacy reading and S6-3; text naming no exact id is never refused.
    for (request, family) in [("opus로 돌려줘", "opus"), ("오퍼스로 돌려줘", "opus"), ("claude sonnet으로 돌려줘", "sonnet")] {
        let value = legacy(request)
        let output = try B.build(value)
        try check(B.v1ExactReading(value) == .none && output.intent == RoutingIntent.parse(request) && output.intent.modelFamily == family &&
                  !models(output).contains { ModelTiers.legacyFromFamilyWords.contains($0) },
                  "\(request): the family word keeps the legacy reading; S6-3 still drops its legacy models " +
                  "(\(B.v1ExactReading(value)), \(output.intent), \(models(output).sorted()))")
    }
    for request in ["use the strongest model to review this", "Review this design", "리즈닝 max로 이 설계 검토해줘"] {
        let value = legacy(request)
        try check(B.v1ExactReading(value) == .none && (try B.build(value)).intent == RoutingIntent.parse(request),
                  "\(request): no exact id, the legacy reading unchanged (never refused)")
    }
    // Never on the v2 path or in an explicit route test.
    var marked = legacy("claude-opus-4-8로 돌려줘")
    marked.routingIntentPolicyVersion = C.RoutingIntentV2.version; marked.enableRoutingIntentV2 = true
    try check(B.v1ExactReading(marked) == .none && (try B.build(marked)).intentV2?.exactModel == "claude-opus-4-8", "v2 keeps its own path")
    var explicit = legacy("Route two tasks")
    explicit.explicitRouteSurfaces = ["claude"]; explicit.explicitRouteIntents = [RoutingIntent.parse("claude-opus-4-8로 돌려")]
    try check(B.v1ExactReading(explicit) == .none, "an explicit route test keeps each route's own words")
}
