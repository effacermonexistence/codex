import Foundation
import OS1Context

/// Release 6b fix round 3 (LEAD-DECISIONS-6 S6-L42, S6-L43, S6-L45, S6-L46).
/// S6-L42: a route of an explicit route test that names an exact model id
/// binds that id exactly, never its family's current model. The builder's
/// side is checked end to end on the catalog bytes it emits, through the real
/// Core (`Resources/openclaw-os1-bridge/rcc-runtime.mjs`, run by node): the
/// pure route binding (`resolveRoutePlan`) and the real durable runtime with a
/// fake executor (admission, hold, best-effort skip). The Claude inventory is
/// the committed F6-C0 probe (Tests/Fixtures/claude-cli-lineup, account lua).
/// S6-L43: the status.json lock wait is bounded (`ClaudeStatusFile`).
/// S6-L45: the legacy reading of a continuation is decided field by field,
/// by the owner's latest words (a correction segment that speaks about the
/// model is read by S6-L61..S6-L63, fix round 3b: `Stage6bFixRound3bFixture`;
/// the checks here that a correction's id was refused compare that sentence).
/// S6-L46: "claude-code" and "gpt-chat" are provider surface words, never
/// unregistered model ids.
/// No provider, model or network call.
func runStage6bFixRound3Fixtures() throws {
    var checks = 0, failed = 0, group = ""
    // With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing check, per group, instead of stopping
    // at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L45 continuations", runFix3Continuations),
        ("S6-L46 provider words", runFix3ProviderWords),
        ("S6-L42 exact routes bind", runFix3ExactRoutes),
        ("S6-L42 unavailable routes", runFix3UnavailableRoutes),
        ("S6-L42 unchanged routes", runFix3UnchangedRoutes),
        ("S6-L42 contract and host", runFix3ContractAndHost),
        ("S6-L43 status lock", runFix3StatusLock),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3 (S6-L42 route exact ids, S6-L43 status lock, S6-L45 continuations, S6-L46 provider words): " +
          "\(checks) checks OK; model calls 0")
}

private typealias B = RCCNativeCatalogBuilder
private typealias C = RCCRuntimeContract
// A synthetic dispatch-account id (never a real account record id).
private let fix3Lua = "a1b2c3d4-0003-4a4d-8b24-000000000003"
private let fix3Root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A value several threads share under a lock.
private final class Fix3Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    var current: Value { with { $0 } }
}

/// The signed profiles exactly as the host loads them (Config/production.json).
private func fix3Profiles() throws -> [B.Profile] {
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: fix3Root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    return (config["execution_profiles"] as! [String: [String: Any]]).sorted { $0.key < $1.key }.compactMap { key, value in
        guard let provider = value["provider"] as? String, ["codex", "claude"].contains(provider) else { return nil }
        return .init(action: key, provider: provider, model: value["model"] as! String, effort: value["effort"] as! String)
    }
}
/// One committed F6-C0 probe's `models` rows.
private func fix3Probe(_ run: String) throws -> [[String: Any]] {
    let data = try Data(contentsOf: fix3Root.appendingPathComponent("Tests/Fixtures/claude-cli-lineup/" + run + ".stdout.jsonl"))
    for line in data.split(separator: 10) {
        guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              message["type"] as? String == "control_response", let response = message["response"] as? [String: Any],
              let body = response["response"] as? [String: Any], let rows = body["models"] as? [[String: Any]] else { continue }
        return rows
    }
    throw NSError(domain: "Stage6bFixRound3Fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: run + ": no inventory"])
}
/// Account lua's served inventory (2.1.290 primary + 2.1.325 secondary, both with the lineup) as the host's builder
/// input (`ModelAvailability.claudeCatalogs`: a profiled name at its profiled efforts, ranked by its native row).
private func fix3Account(profiles: [B.Profile]) throws -> (models: [B.ClaudeModel], nativeIDs: [String]?) {
    let p290 = ClaudeCLI.Binary(path: "/fixture/cli/claude/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let s325 = ClaudeCLI.Binary(path: "/fixture/cli/claude/2.1.325/claude", version: "2.1.325", sha256: String(repeating: "b", count: 64), primary: false)
    let primaryRaw = try fix3Probe("lua-2.1.290-lineup")
    let served = ClaudeCLI.served(primary: ClaudeCLI.rows(primaryRaw, binary: p290, isSafe: ModelIdentifier.isSafe),
                                  secondaries: [ClaudeCLI.rows(try fix3Probe("lua-2.1.325-lineup"), binary: s325, isSafe: ModelIdentifier.isSafe)]).rows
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
private let fix3CodexModels: [B.CodexModel] = [
    .init(slug: "gpt-6-astra", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 0),
    .init(slug: "gpt-6.1-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 1),
    .init(slug: "gpt-6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 2),
    .init(slug: "gpt-5.6-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 3)]

/// One explicit route test as the host builds it: the routes' surfaces, their own v1 words and (S6-L42) their texts.
/// `now` is the wall clock: the real runtime below reads its own clock, and a row is valid for two minutes.
private struct Fix3Built {
    var input: B.Input
    var output: B.Output
    var data: Data
    var object: [String: Any]
    var routes: [[String: String]]
    /// The route's own words on the wire, one line ("absent" when the catalog carries none for it).
    func words(_ index: Int) -> String {
        guard let intents = object["explicit_route_intents"] as? [Any], intents.indices.contains(index) else { return "absent" }
        guard let intent = intents[index] as? [String: Any] else { return "null" }
        return intent.keys.sorted().map { key in "\(key)=" + (intent[key] is NSNull ? "null" : "\(intent[key]!)") }.joined(separator: " ")
    }
    var models: Set<String> { Set(output.candidates.compactMap { $0["model"] as? String }) }
}
private struct Fix3Setup {
    let profiles: [B.Profile]
    let lua: (models: [B.ClaudeModel], nativeIDs: [String]?)
    func input(_ request: String, _ routes: [(String, String)], language: String? = "ko", instructions: Bool = true) -> B.Input {
        let now = Date()
        var value = B.Input(taskID: "task-fix3", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: "auto", requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
            profiles: profiles)
        value.codexModels = fix3CodexModels; value.codexNativeIDs = fix3CodexModels.map(\.slug)
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": fix3Lua]
        value.codexQuota = .init(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
                                 windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600))])
        value.claudeModels = lua.models; value.claudeNativeIDs = lua.nativeIDs
        value.claudeQuota = .init(accountID: fix3Lua, observedAt: now.addingTimeInterval(-5), source: .claudeNative,
                                  windows: [.init(bucket: "weekly", usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 86_400))])
        value.ownerScope = .readOnly
        value.explicitRouteSurfaces = routes.map(\.0)
        // The host's own lines (main.swift `rccNativeCatalog`): each route's v1 words, and (S6-L42) its text.
        value.explicitRouteIntents = routes.map { RoutingIntent.parse($0.1) }
        if instructions { value.explicitRouteInstructions = routes.map(\.1) }
        value.replyLanguage = language
        return value
    }
    func build(_ value: B.Input) throws -> Fix3Built {
        Stage6bFix3Shared.record(value)
        let output = try B.build(value)
        let data = try B.catalogData(output, taskID: value.taskID, requestSHA256: value.requestSHA256)
        let routes = zip(value.explicitRouteSurfaces ?? [], value.explicitRouteInstructions ?? []).map { ["surface": $0, "instruction": $1] }
        return .init(input: value, output: output, data: data, object: try JSONSerialization.jsonObject(with: data) as! [String: Any], routes: routes)
    }
    func build(_ request: String, _ routes: [(String, String)], language: String? = "ko",
               adjust: (inout B.Input) -> Void = { _ in }) throws -> Fix3Built {
        var value = input(request, routes, language: language)
        adjust(&value)
        return try build(value)
    }
}

private func fix3Setup() throws -> Fix3Setup {
    let profiles = try fix3Profiles()
    return Fix3Setup(profiles: profiles, lua: try fix3Account(profiles: profiles))
}

// MARK: Shared with the fix round 3b fixture (Stage6bFixRound3bFixture.swift)

/// This fixture's setup (the signed profiles, account lua's served inventory, the Codex models) and the real Core,
/// for the fix round 3b property tests: the same inputs the S6-L42 and S6-L45 groups use.
enum Stage6bFix3Shared {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: Fix3Setup?
    private static func setup() throws -> Fix3Setup {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let made = try fix3Setup()
        cached = made
        return made
    }
    /// Every model id the host knows in this setup.
    static func knownModelIDs() throws -> Set<String> {
        let setup = try setup()
        return Set(setup.profiles.map(\.model) + fix3CodexModels.map(\.slug) + setup.lua.models.map(\.model))
    }
    /// A legacy (unmarked, v1) task as the App submits it: a correction follow-up or a tiled request.
    static func legacy(_ request: String, preference: String = "auto") throws -> RCCNativeCatalogBuilder.Input {
        var value = try setup().input(request, [])
        value.explicitRouteSurfaces = nil; value.explicitRouteIntents = nil; value.explicitRouteInstructions = nil
        value.providerPreference = preference
        record(value)
        return value
    }
    /// Fix round 3e (S6-L76's gate): with OS1_GATE_DUMP set to a file, every task text and route text the
    /// fixtures build is appended to it, one JSON object per line ({"request", "pref"} or {"route", "surface"}), so
    /// the gate reads the fixtures' own rows through each builder version. Off by default.
    static func record(_ value: RCCNativeCatalogBuilder.Input) {
        guard let path = ProcessInfo.processInfo.environment["OS1_GATE_DUMP"], !path.isEmpty else { return }
        var lines: [[String: String]] = []
        if let surfaces = value.explicitRouteSurfaces, let texts = value.explicitRouteInstructions, surfaces.count == texts.count {
            lines = zip(surfaces, texts).map { ["route": $1, "surface": $0] }
        } else {
            lines = [["request": value.request, "pref": value.providerPreference]]
        }
        var data = Data()
        for line in lines {
            guard let encoded = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { continue }
            data.append(encoded); data.append(10)
        }
        lock.lock(); defer { lock.unlock() }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let handle = FileHandle(forWritingAtPath: path) else { return }
        handle.seekToEndOfFile(); handle.write(data); handle.closeFile()
    }
    /// The catalog's models and what the real Core binds on its bytes for that task's one node.
    static func bound(_ input: RCCNativeCatalogBuilder.Input) throws -> (models: Set<String>, route: String) {
        let built = try setup().build(input)
        return (built.models, try fix3Auto(built))
    }
    /// One explicit route test's input, as the host builds it (each route's surface, v1 words and text).
    static func routeInput(_ request: String, _ routes: [(String, String)], language: String? = "ko") throws -> RCCNativeCatalogBuilder.Input {
        let value = try setup().input(request, routes, language: language)
        record(value)
        return value
    }
    /// That route test through the builder and the real durable runtime: each route's words on the wire, the task's
    /// end state, the skipped routes ([surface, instruction, reason]) and what was dispatched.
    static func routeRun(_ input: RCCNativeCatalogBuilder.Input, bestEffort: Bool = false) throws
        -> (words: [String], state: String, error: String?, skipped: [[String]], dispatched: [String]) {
        let built = try setup().build(input)
        let run = try fix3Run(built, bestEffort: bestEffort)
        return ((input.explicitRouteSurfaces ?? []).indices.map(built.words), run.state, run.error, run.skipped, run.dispatched)
    }
}

// MARK: The real Core

private let fix3Script = """
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const core=await import(pathToFileURL(process.argv[1]).href);
const [mode,option]=[process.argv[2],process.argv[3]];
// stdin: one header line (the request, the routes, the local model), then the catalog bytes.
const input=readFileSync(0,'utf8'), split=input.indexOf(String.fromCharCode(10));
const {request,routes,local_model}=JSON.parse(input.slice(0,split));
core.configureLocalModel(local_model);
const catalog=JSON.parse(input.slice(split+1));
const sha=text=>createHash('sha256').update(text).digest('hex');
if (mode==='auto') {
  const task={schema:1,mode:'auto',task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,material_refs:[],
    budget:{max_cost_units:null},host_context:{require_read_only:true,provider_preference:'auto'},
    ...(option==='1'?{routing_intent_policy_version:'r10_joint_selection_v2'}:{})};
  const plan={schema:1,task_id:catalog.task_id,request_sha256:catalog.request_sha256,nodes:[{id:'n',instruction:request,
    dependencies:[],kind:'agent',scope:'read_only',owned_paths:[],context_refs:[]}]};
  try {
    core.validateCatalog(catalog,task);
    const d=core.resolveRoutePlan(plan,task,catalog,Number(process.argv[4])).decisions.n;
    process.stdout.write(`${d.quota_pool}/${d.model}/${d.effort}`);
  } catch (error) { process.stdout.write('error:'+(error.code??error.message)); }
} else if (mode==='route') {
  const ordinal=Number(option), id='requested-'+(ordinal+1);
  const task={schema:1,mode:'explicit_routing_test',task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,
    material_refs:[],budget:{max_cost_units:null},host_context:{require_read_only:true,provider_preference:'auto',explicit_routes:routes}};
  const plan={schema:1,task_id:catalog.task_id,request_sha256:catalog.request_sha256,nodes:[{id,instruction:routes[ordinal].instruction,
    dependencies:[],kind:'agent',scope:'read_only',owned_paths:[],context_refs:[]}]};
  try {
    core.validateCatalog(catalog,task);
    const d=core.resolveRoutePlan(plan,task,catalog,Number(process.argv[4])).decisions[id];
    process.stdout.write(`${d.quota_pool}/${d.model}/${d.effort}`);
  } catch (error) { process.stdout.write('error:'+(error.code??error.message)); }
} else {
  const dir=await mkdtemp(join(tmpdir(),'os1-rcc-fix3-swift-')); await chmod(dir,0o700);
  const policyText='RCC fix round 3 fixture policy: candidates do not grant authority.';
  const host={workspace:dir,context:null,provider_preference:'auto',codex_session_id:null,claude_session_id:null,require_read_only:true,
    owner_policy:null,explicit_routes:routes,...(option==='1'?{explicit_routes_best_effort:true}:{})};
  const task={schema:1,task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,objective:request,policy_sha256:sha(policyText),
    source_fingerprint:core.hostContextFingerprint(host),mode:'explicit_routing_test',material_refs:[],
    budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000},host_context:host,
    policy:{source_sha256:sha('fixture source'),projection_sha256:sha(policyText),text:policyText}};
  const tickets=[]; let result;
  try {
    const runtime=await core.createRCCRuntime({stateDir:join(dir,'state'),hostAutoPlan:true,maximumWorkers:4,maximumReadWorkersPerPool:4,
      catalog:async()=>catalog,
      execute:async ticket=>{tickets.push(ticket);return {schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,
        candidate_id:ticket.candidate_id,configuration_sha256:ticket.configuration_sha256,selected_config:ticket.selected_config,
        acknowledged_config:ticket.selected_config,observed_config:null,status:'succeeded',dispatch_stage:'dispatched',side_effects:'none',
        output:'answer for '+ticket.node_id,execution_verified:true,task_verified:false,task_quality:'execution_only',parity_state:'unverified',
        native_receipt:'/private/fixture/receipt-'+ticket.attempt_id,usage:{input_tokens:4,output_tokens:2},
        native_summary:JSON.stringify({node:ticket.node_id})};},
      verifyTask:({task:value})=>({schema:1,task_id:value.task_id,task_verified:false,output:null,parity_state:'unverified',
        reason:'fixture_no_parent_checker'})});
    await runtime.submit(task);
    const done=await runtime.wait({schema:1,task_id:task.task_id},{timeoutMs:20000});
    result={state:done.state,error:done.error??null,
      skipped:(done.skipped_routes??[]).map(r=>[r.surface,r.instruction,r.reason]),
      dispatched:tickets.map(x=>`${x.node_id}:${x.selected_config.surface}:${x.selected_config.model}@${x.selected_config.effort}`).sort(),
      children:(done.children??[]).map(c=>`${c.id}:${c.state}`)};
    await runtime.close();
  } catch (error) { result={state:'error',error:String(error.code??error.message),skipped:[],dispatched:[],children:[]}; }
  await rm(dir,{recursive:true,force:true});
  process.stdout.write(JSON.stringify(result));
}
"""
/// Runs the script on exactly these catalog bytes. The request and the routes travel on stdin, never in argv
/// (Process hands arguments over in file-system representation, which decomposes Hangul and changes the digest).
private func fix3Node(_ built: Fix3Built, _ arguments: [String]) throws -> String {
    let head = try JSONSerialization.data(withJSONObject: ["request": built.input.request, "routes": built.routes,
                                                           "local_model": B.localWorkerModel] as [String: Any])
    let stdin = head + Data([10]) + built.data
    let module = fix3Root.appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) +
        ["--input-type=module", "-e", fix3Script, module.path] + arguments
    process.standardInput = input; process.standardOutput = output; process.standardError = errors
    let errorText = Fix3Locked(""), errorsRead = DispatchSemaphore(value: 0)
    // A node that stops before it reads its input must surface as its own error, not end this process (SIGPIPE).
    signal(SIGPIPE, SIG_IGN)
    try process.run()
    Thread {
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        errorText.with { $0 = String(decoding: data.prefix(600), as: UTF8.self) }
        errorsRead.signal()
    }.start()
    try? input.fileHandleForWriting.write(contentsOf: stdin); try? input.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit(); errorsRead.wait()
    return process.terminationStatus == 0 ? text : "error:node_exit_\(process.terminationStatus):\(errorText.current)"
}
/// What the real Core binds for route `route` on exactly these catalog bytes ("<pool>/<model>/<effort>" or "error:<code>").
private func fix3Route(_ built: Fix3Built, _ route: Int) throws -> String {
    try fix3Node(built, ["route", String(route), String(Int64(built.input.now.timeIntervalSince1970 * 1000) + 1)])
}
/// What the real Core binds for an Auto task's one node on exactly these catalog bytes (v1, or v2 with the marker).
private func fix3Auto(_ built: Fix3Built, v2: Bool = false) throws -> String {
    try fix3Node(built, ["auto", v2 ? "1" : "0", String(Int64(built.input.now.timeIntervalSince1970 * 1000) + 1)])
}
/// The real durable runtime on exactly these catalog bytes, with a fake executor: the task's end state, its hold
/// code, the skipped routes ([surface, instruction, reason]) and what was dispatched ("<node>:<surface>:<model>@<effort>").
private struct Fix3Run: Equatable {
    var state = "", error: String? = nil, skipped: [[String]] = [], dispatched: [String] = [], children: [String] = []
}
private func fix3Run(_ built: Fix3Built, bestEffort: Bool = false) throws -> Fix3Run {
    let text = try fix3Node(built, ["run", bestEffort ? "1" : "0"])
    guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return .init(state: "error", error: text) }
    return .init(state: object["state"] as? String ?? "", error: object["error"] as? String,
                 skipped: object["skipped"] as? [[String]] ?? [], dispatched: object["dispatched"] as? [String] ?? [],
                 children: object["children"] as? [String] ?? [])
}

// The host's sentences (the same text the Core fixture carries: scripts/fixtures/openclaw-rcc-fix-round-3.test.mjs).
// The model's own profiles were excluded as model_unavailable (the provider refused or does not list it).
private let fix3No48 = "claude-opus-4-8은(는) 지금 Claude Code 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아. 사유: model_unavailable"
private let fix3NotClaude = "gpt-5.6-sol은(는) Claude Code 경로에서 실행할 수 없는 모델이라 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아."

// MARK: S6-L42 — a route that names an exact id binds it

private func runFix3ExactRoutes(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()

    // "claude: claude-opus-4-8로 설명해줘" binds claude-opus-4-8.
    let text48 = "claude-opus-4-8로 설명해줘"
    let claude48 = try setup.build("claude: " + text48, [("claude", text48)])
    try check(RoutingIntent.parse(text48) == RoutingIntent(modelFamily: "opus"),
              "the v1 route parse reads \"\(text48)\" as the family word opus (\(RoutingIntent.parse(text48)))")
    try check(B.routeExactReading(claude48.input, route: 0) == .exact(model: "claude-opus-4-8", effort: nil),
              "the route's exact reading names claude-opus-4-8 (\(B.routeExactReading(claude48.input, route: 0)))")
    try check(claude48.output.explicitRouteIntents == [RoutingIntent(exactModel: "claude-opus-4-8")],
              "the builder states the exact model for the route, never the family word (\(String(describing: claude48.output.explicitRouteIntents)))")
    try check(claude48.output.explicitRouteUnavailable == [nil], "the route is not stated unavailable (claude-opus-4-8 has a row)")
    try check(claude48.words(0) == "effort=null exact_model=claude-opus-4-8 model_family=null",
              "explicit_route_intents carries the exact model: \(claude48.words(0))")
    try check(claude48.object["family_word_excluded_models"] == nil, "no route names a family word: no S6-L26 exclusion list")
    try check(claude48.models.contains("claude-opus-5-5") && claude48.models.contains("claude-opus-4-8"),
              "the catalog offers both Opus 5.5 and Opus 4.8 (the route's words decide)")
    let bound48 = try fix3Route(claude48, 0)
    try check(bound48 == "anthropic_shared/claude-opus-4-8/max",
              "through Core the route binds claude-opus-4-8 at its own ceiling, never Opus 5.5 (\(bound48))")
    let ran48 = try fix3Run(claude48)
    try check(ran48.state == "returned_unverified" && ran48.dispatched == ["requested-1:claude:claude-opus-4-8@max"],
              "the real runtime dispatches claude-opus-4-8 for the route (\(ran48))")

    // "codex: gpt-5.6-sol로 설명해줘" binds gpt-5.6-sol.
    let textSol = "gpt-5.6-sol로 설명해줘"
    let codexSol = try setup.build("codex: " + textSol, [("codex", textSol)])
    try check(RoutingIntent.parse(textSol).modelFamily == "sol", "the v1 route parse reads \"\(textSol)\" as the family word sol")
    try check(B.routeExactReading(codexSol.input, route: 0) == .exact(model: "gpt-5.6-sol", effort: nil),
              "the route's exact reading names gpt-5.6-sol (\(B.routeExactReading(codexSol.input, route: 0)))")
    try check(codexSol.words(0) == "effort=null exact_model=gpt-5.6-sol model_family=null", "the wire carries gpt-5.6-sol: \(codexSol.words(0))")
    let boundSol = try fix3Route(codexSol, 0)
    try check(boundSol == "openai_codex/gpt-5.6-sol/max", "through Core the route binds gpt-5.6-sol, never gpt-6.1-sol (\(boundSol))")
    let ranSol = try fix3Run(codexSol)
    try check(ranSol.state == "returned_unverified" && ranSol.dispatched == ["requested-1:codex:gpt-5.6-sol@max"],
              "the real runtime dispatches gpt-5.6-sol for the route (\(ranSol))")

    // A route naming an exact id and an effort: v2's effort for a named exact model.
    let textLow = "claude-opus-4-8로 돌려. 리즈닝 low.", textCeiling = "gpt-6-astra로 최대 리즈닝으로 설명해줘"
    let efforts = try setup.build("route test", [("claude", textLow), ("codex", textCeiling)])
    try check(B.routeExactReading(efforts.input, route: 0) == .exact(model: "claude-opus-4-8", effort: "low"),
              "an effort word beside the exact id is exact (\(B.routeExactReading(efforts.input, route: 0)))")
    try check(efforts.words(0) == "effort=low exact_model=claude-opus-4-8 model_family=null", "the wire carries the id and the effort: \(efforts.words(0))")
    let boundLow = try fix3Route(efforts, 0), boundCeiling = try fix3Route(efforts, 1)
    try check(boundLow == "anthropic_shared/claude-opus-4-8/low", "through Core: claude-opus-4-8 at low (\(boundLow))")
    try check(RoutingIntent.parse(textCeiling).effort == "max" &&
              B.routeExactReading(efforts.input, route: 1) == .exact(model: "gpt-6-astra", effort: nil),
              "\"최대 리즈닝\" beside an exact id is v2's native ceiling, not the v1 word max (\(B.routeExactReading(efforts.input, route: 1)))")
    try check(boundCeiling == "openai_codex/gpt-6-astra/ultra", "through Core: gpt-6-astra at its own native ceiling (\(boundCeiling))")
    let ranEfforts = try fix3Run(efforts)
    try check(ranEfforts.dispatched == ["requested-1:claude:claude-opus-4-8@low", "requested-2:codex:gpt-6-astra@ultra"],
              "the real runtime dispatches each route at its own model and effort (\(ranEfforts))")

    // A two-route test with one exact id and one family word: each route by its own words; the family word keeps S6-L26.
    let textFamily = "opus로 돌려줘"
    let mixed = try setup.build("route test", [("claude", text48), ("claude", textFamily)])
    try check(mixed.output.explicitRouteIntents == [RoutingIntent(exactModel: "claude-opus-4-8"), RoutingIntent(modelFamily: "opus")],
              "one exact route and one family-word route (\(String(describing: mixed.output.explicitRouteIntents)))")
    try check(mixed.words(1) == "effort=null model_family=opus", "the family-word route keeps its two-key words: \(mixed.words(1))")
    try check((mixed.object["family_word_excluded_models"] as? [String] ?? []).contains("claude-opus-4-8"),
              "S6-L26 still excludes the legacy Opus models from the family word")
    let mixedExact = try fix3Route(mixed, 0), mixedFamily = try fix3Route(mixed, 1)
    try check(mixedExact == "anthropic_shared/claude-opus-4-8/max",
              "the exact route binds claude-opus-4-8 although the family word excludes it (\(mixedExact))")
    try check(mixedFamily == "anthropic_shared/claude-opus-5-5/max", "the family-word route binds the family's current model (\(mixedFamily))")
    let ranMixed = try fix3Run(mixed)
    try check(ranMixed.dispatched == ["requested-1:claude:claude-opus-4-8@max", "requested-2:claude:claude-opus-5-5@max"],
              "the real runtime dispatches both routes by their own words (\(ranMixed))")
    // With no Opus 5.5 row the family word binds no legacy Opus (S6-L26); the exact route still binds its model.
    let noCurrent = try setup.build("route test", [("claude", text48), ("claude", textFamily)]) {
        $0.claudeUnavailableModels = ["claude-opus-5-5", "opus", "default"]
    }
    let noCurrentExact = try fix3Route(noCurrent, 0), noCurrentFamily = try fix3Route(noCurrent, 1)
    try check(noCurrentExact == "anthropic_shared/claude-opus-4-8/max", "with no Opus 5.5 row the exact route still binds 4.8 (\(noCurrentExact))")
    try check(noCurrentFamily.hasPrefix("error:no_dispatchable_candidate"),
              "with no Opus 5.5 row the family word binds no legacy Opus (\(noCurrentFamily))")

    // What the same routes bound before the fix (a caller that gives the routes' v1 words only).
    let before = try setup.build(setup.input("claude: " + text48, [("claude", text48)], instructions: false))
    var beforeRoutes = before; beforeRoutes.routes = [["surface": "claude", "instruction": text48]]
    try check(B.routeExactReading(before.input, route: 0) == .none && before.words(0) == "effort=null model_family=opus",
              "without the route's text the route keeps its v1 family word (\(before.words(0)))")
    let boundBefore = try fix3Route(beforeRoutes, 0)
    try check(boundBefore == "anthropic_shared/claude-opus-5-5/max", "the v1 family word bound the family's current model, Opus 5.5 (\(boundBefore))")
}

// MARK: S6-L42 — a route that cannot serve its exact id is unavailable, named

private func runFix3UnavailableRoutes(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()
    let text48 = "claude-opus-4-8로 설명해줘", textSol = "gpt-5.6-sol로 설명해줘"
    let no48: (inout B.Input) -> Void = { $0.claudeUnavailableModels = ["claude-opus-4-8"] }

    // With no 4.8 row the route is unavailable naming it; Opus 5.5 never runs.
    let missing = try setup.build("claude: " + text48, [("claude", text48)], adjust: no48)
    try check(!missing.models.contains("claude-opus-4-8") && missing.models.contains("claude-opus-5-5"),
              "the catalog has no claude-opus-4-8 row and still offers Opus 5.5")
    try check(missing.output.explicitRouteIntents == [RoutingIntent(exactModel: "claude-opus-4-8")],
              "the route still states the exact model (\(String(describing: missing.output.explicitRouteIntents)))")
    try check(missing.output.explicitRouteUnavailable == [fix3No48],
              "the builder states the route unavailable, naming the model: \(String(describing: missing.output.explicitRouteUnavailable))")
    try check(missing.words(0) == "effort=null exact_model=claude-opus-4-8 model_family=null unavailable=" + fix3No48,
              "the wire carries the sentence beside the exact model: \(missing.words(0))")
    let boundMissing = try fix3Route(missing, 0)
    try check(boundMissing == "error:no_dispatchable_candidate:read_only:explicit_route_unavailable",
              "Core binds nothing for the route, never Opus 5.5 (\(boundMissing))")
    let held = try fix3Run(missing)
    try check(held.state == "held" && held.error == "explicit_route_surface_unavailable:claude:" + fix3No48,
              "the real runtime holds the route test with the sentence naming claude-opus-4-8 (\(held))")
    try check(held.dispatched.isEmpty && held.children == ["requested-1:held"], "nothing is dispatched: never Opus 5.5 (\(held))")
    // The sentence follows the request's language.
    let english = try setup.build("claude: use claude-opus-4-8 to explain this", [("claude", "use claude-opus-4-8 to explain this")],
                                  language: "en", adjust: no48)
    try check(english.output.explicitRouteUnavailable == [
        "claude-opus-4-8 is not offered on the Claude Code route right now, so this route was not run. No other model was run in its place. " +
        "Reason: model_unavailable"],
              "an English request gets the English sentence: \(String(describing: english.output.explicitRouteUnavailable))")

    // "claude: gpt-5.6-sol로 설명해줘" is unavailable naming it.
    let other = try setup.build("claude: " + textSol, [("claude", textSol)])
    try check(B.routeExactReading(other.input, route: 0) == .exact(model: "gpt-5.6-sol", effort: nil) &&
              other.output.explicitRouteUnavailable == [fix3NotClaude],
              "a Codex id on the Claude route is stated unavailable, naming it: \(String(describing: other.output.explicitRouteUnavailable))")
    try check(other.models.contains("gpt-5.6-sol"), "gpt-5.6-sol is offered on Codex (the Claude route still never runs it)")
    let heldOther = try fix3Run(other)
    try check(heldOther.state == "held" && heldOther.error == "explicit_route_surface_unavailable:claude:" + fix3NotClaude &&
              heldOther.dispatched.isEmpty,
              "the real runtime holds naming gpt-5.6-sol; no Claude model and no Codex row runs for it (\(heldOther))")
    let reverse = try setup.build("codex: " + text48, [("codex", text48)])
    try check(reverse.output.explicitRouteUnavailable == [
        "claude-opus-4-8은(는) Codex 경로에서 실행할 수 없는 모델이라 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아."],
              "a Claude id on the Codex route is stated unavailable, naming it: \(String(describing: reverse.output.explicitRouteUnavailable))")

    // The model's rows are on another surface of its provider (no chat lane here): unavailable on this route, no reason.
    let chat = try setup.build("claude-chat: " + text48, [("claude-chat", text48)])
    try check(chat.output.explicitRouteUnavailable == [
        "claude-opus-4-8은(는) 지금 Claude 채팅 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아."],
              "a Claude id on the chat route with no chat row is stated unavailable: \(String(describing: chat.output.explicitRouteUnavailable))")

    // A best-effort run skips the unavailable routes with their sentences and runs the other route.
    let three = [("claude", text48), ("codex", textSol), ("claude", textSol)]
    let best = try setup.build("route all", three, adjust: no48)
    let ranBest = try fix3Run(best, bestEffort: true)
    try check(ranBest.state == "returned_unverified" && ranBest.dispatched == ["requested-2:codex:gpt-5.6-sol@max"],
              "best effort: only the route that can serve its model runs (\(ranBest))")
    try check(ranBest.skipped == [["claude", text48, fix3No48], ["claude", textSol, fix3NotClaude]],
              "best effort: each skipped route carries its sentence naming the model (\(ranBest.skipped))")
    let named = try fix3Run(try setup.build("route test", three, adjust: no48))
    try check(named.state == "held" && named.error == "explicit_route_surface_unavailable:claude:" + fix3No48 && named.dispatched.isEmpty,
              "the same routes as a named test hold the set on the first unavailable route (\(named))")

    // An exact id whose effort word the model does not offer: the builder states nothing (the model has rows); Core
    // takes the route out naming the model and the effort.
    let textEffort = "claude-opus-4-6로 돌려. 리즈닝 xhigh."
    let effort = try setup.build("claude: " + textEffort, [("claude", textEffort)])
    try check(B.routeExactReading(effort.input, route: 0) == .exact(model: "claude-opus-4-6", effort: "xhigh") &&
              effort.output.explicitRouteUnavailable == [nil],
              "claude-opus-4-6 at xhigh: the exact reading, not stated unavailable by the builder (\(B.routeExactReading(effort.input, route: 0)))")
    let heldEffort = try fix3Run(effort)
    try check(heldEffort.state == "held" && heldEffort.dispatched.isEmpty &&
              heldEffort.error == "explicit_route_surface_unavailable:claude:exact_model_unavailable:claude-opus-4-6@xhigh",
              "Core holds naming the model and the effort it cannot serve; no other effort or model runs (\(heldEffort))")

    // Route text v2 would refuse is refused for that route the same way.
    let textUnregistered = "claude-opus-4-1로 설명해줘"
    let unread = try setup.build("claude: " + textUnregistered, [("claude", textUnregistered), ("codex", "Explain the merge rule.")])
    let unreadSentence = RoutingIntent.unresolvedMessage(textUnregistered, knownModelIDs: Set(setup.profiles.map(\.model) +
        fix3CodexModels.map(\.slug) + setup.lua.models.map(\.model)), korean: true)
    try check(B.routeExactReading(unread.input, route: 0) == .unresolved && B.routeExactReading(unread.input, route: 1) == .none,
              "an unregistered exact id is unresolved for its route only (\(B.routeExactReading(unread.input, route: 0)))")
    try check(unread.output.explicitRouteIntents == [RoutingIntent(), RoutingIntent()] &&
              unread.output.explicitRouteUnavailable == [unreadSentence, nil] &&
              unreadSentence.contains("claude-opus-4-1") && unreadSentence.contains("claude-opus-4-8"),
              "the unread route carries v2's sentence (the id it read and the registered ones), no family word: \(unreadSentence)")
    try check(unread.words(0) == "effort=null model_family=null unavailable=" + unreadSentence && unread.words(1) == "null",
              "the wire carries the sentence alone for the unread route: \(unread.words(0)) / \(unread.words(1))")
    let heldUnread = try fix3Run(unread)
    try check(heldUnread.state == "held" && heldUnread.error == "explicit_route_surface_unavailable:claude:" + unreadSentence &&
              heldUnread.dispatched.isEmpty, "a named test holds with v2's sentence; nothing runs in the route's place (\(heldUnread))")
    let bestUnread = try fix3Run(try setup.build("claude: " + textUnregistered,
                                                 [("claude", textUnregistered), ("codex", "Explain the merge rule.")]), bestEffort: true)
    try check(bestUnread.state == "returned_unverified" && bestUnread.skipped == [["claude", textUnregistered, unreadSentence]] &&
              bestUnread.dispatched == ["requested-2:codex:gpt-6-astra@ultra"],
              "best effort skips the unread route with its sentence and runs the other (\(bestUnread))")
    let textTwo = "claude-opus-4-8로 돌려. claude-opus-4-7로 돌려."
    let two = try setup.build("claude: " + textTwo, [("claude", textTwo)])
    try check(B.routeExactReading(two.input, route: 0) == .unresolved &&
              (two.output.explicitRouteUnavailable?.first ?? nil)?.contains("하나만") == true,
              "two exact ids in one route are refused as v2 refuses them: \(String(describing: two.output.explicitRouteUnavailable))")

    // The local route runs the local model only: a provider id there is unavailable, named.
    let local = try setup.build("local: " + text48, [("local", text48)]) { $0.localModel = .init(ready: true, at: $0.now) }
    try check(local.output.explicitRouteUnavailable == [
        "claude-opus-4-8은(는) 로컬 모델 경로에서 실행할 수 없는 모델이라 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아."],
              "a provider id on the local route is stated unavailable: \(String(describing: local.output.explicitRouteUnavailable))")
    let heldLocal = try fix3Run(local)
    try check(heldLocal.state == "held" && heldLocal.dispatched.isEmpty && (heldLocal.error ?? "").contains("claude-opus-4-8"),
              "the local model never runs in the named model's place (\(heldLocal))")

    // The route's provider is excluded (signed out) while another provider has rows: the sentence names the model and
    // why its own profiles were excluded.
    let signedOut = try setup.build("claude: " + text48, [("claude", text48)]) { $0.auth["claude"] = .signedOut }
    let signedOutSentence = "claude-opus-4-8은(는) 지금 Claude Code 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아. 사유: signed_out"
    try check(!signedOut.models.contains { $0.hasPrefix("claude-") } && signedOut.output.explicitRouteUnavailable == [signedOutSentence],
              "a signed-out provider: the route's sentence names the model and why its profiles were excluded " +
              "(\(String(describing: signedOut.output.explicitRouteUnavailable)))")
    let heldSignedOut = try fix3Run(signedOut)
    try check(heldSignedOut.state == "held" && heldSignedOut.error == "explicit_route_surface_unavailable:claude:" + signedOutSentence &&
              heldSignedOut.dispatched.isEmpty, "the hold names the model; no Codex row runs in its place (\(heldSignedOut))")
    // No provider has any row (signed out, Codex hidden): the catalog is empty and carries no route words, as before;
    // Core holds it at bind with the recorded exclusion reasons and runs nothing.
    let empty = try setup.build("claude: " + text48, [("claude", text48)]) { $0.auth["claude"] = .signedOut; $0.showCodex = false }
    try check(empty.output.candidates.isEmpty && empty.words(0) == "absent", "an empty catalog carries no route words (\(empty.words(0)))")
    let heldEmpty = try fix3Run(empty)
    try check(heldEmpty.state == "held" && (heldEmpty.error ?? "").hasPrefix("no_routable_candidate:") && heldEmpty.dispatched.isEmpty,
              "an empty catalog keeps its explained hold and runs nothing (\(heldEmpty))")
}

// MARK: S6-L42 — routes that name no exact id are unchanged

private func runFix3UnchangedRoutes(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()
    // Family words, effort words, plain text, a superlative, a quoted id (data, S6-L41): no exact reading, and the
    // catalog bytes are exactly those of a caller that gives no route text.
    // Fix round 3c (S6-L67): a superlative is a routing word: "가장 강한 모델로 설명해줘" left this list (below).
    let texts = ["opus로 돌려줘", "claude opus로 설명해줘", "opus로 설명해줘", "리즈닝 max로 검토해줘", "Explain the merge rule.",
                 "\"claude-opus-4-8\" 문자열을 문서에서 지워줘", "sonnet으로 리즈닝 low로 요약해줘",
                 "terra로 돌려줘", "use opus for this review", "run this on sol with high reasoning"]
    try check(RoutingIntent.parse(texts[0]).modelFamily == "opus" && RoutingIntent.parse(texts[1]).modelFamily == "opus" &&
              RoutingIntent.parse(texts[8]).modelFamily == "opus", "the list holds routes whose v1 words name a family")
    // Fix round 3c (S6-L67): a superlative route is unavailable with the sentence asking which model (it ran before).
    for surface in ["claude", "codex"] {
        let superlative = setup.input("route test", [(surface, "가장 강한 모델로 설명해줘"), ("codex", "Explain the split rule.")])
        let built = try setup.build(superlative)
        try check(B.routeExactReading(superlative, route: 0) == .unresolved && built.output.explicitRouteUnavailable?.first??.contains("어떤 모델") == true,
                  "\(surface): \"가장 강한 모델로 설명해줘\" is unavailable, asking which model (\(built.words(0)))")
    }
    for text in texts {
        for surface in ["claude", "codex"] {
            // One input (one clock: the bytes carry observation times), with and without the routes' texts.
            let with = setup.input("route test", [(surface, text), ("codex", "Explain the split rule.")])
            var without = with; without.explicitRouteInstructions = nil
            try check(B.routeExactReading(with, route: 0) == .none, "\(surface): \"\(text)\" names no exact id (\(B.routeExactReading(with, route: 0)))")
            let a = try setup.build(with), b = try setup.build(without)
            try check(a.data == b.data && a.output.explicitRouteUnavailable == [nil, nil],
                      "\(surface): \"\(text)\": the catalog bytes are unchanged (\(a.words(0)) vs \(b.words(0)))")
        }
    }
    // A family word still never binds a legacy model (S6-L26), with or without the route's text.
    let family = try setup.build("claude: opus로 돌려줘", [("claude", "opus로 돌려줘")]) {
        $0.claudeUnavailableModels = ["claude-opus-5-5", "opus", "default"]
    }
    let boundFamily = try fix3Route(family, 0)
    try check(boundFamily.hasPrefix("error:no_dispatchable_candidate") && family.output.explicitRouteUnavailable == [nil],
              "\"claude: opus로\" with no Opus 5.5 row binds no legacy Opus and is not stated unavailable (\(boundFamily))")
    // Only a route that runs is read; a route list that does not match the surfaces is never read.
    var dropped = setup.input("route test", [("gpt-chat", "claude-opus-4-8로 설명해줘"), ("claude", "Explain the rule.")])
    try check(B.routeExactReading(dropped, route: 0) == .none, "a dropped GPT route is not read")
    dropped.explicitRouteInstructions = ["claude-opus-4-8로 설명해줘"]
    try check(B.routeExactReading(dropped, route: 0) == .none && B.routeExactReading(dropped, route: 1) == .none,
              "route texts that do not match the surfaces are not read")
    try check(B.routeExactReading(setup.input("route test", [("claude", "claude-opus-4-8로 설명해줘")]), route: 3) == .none,
              "an index outside the routes reads nothing")
    // Outside an explicit route test nothing changes: no route words, and S6-L27 keeps the whole-request reading.
    var auto = setup.input("claude-opus-4-8로 설명해줘", [])
    auto.explicitRouteSurfaces = nil; auto.explicitRouteIntents = nil; auto.explicitRouteInstructions = nil
    let autoOut = try B.build(auto)
    try check(autoOut.explicitRouteIntents == nil && autoOut.explicitRouteUnavailable == nil && autoOut.intent.exactModel == "claude-opus-4-8",
              "an Auto request keeps S6-L27's whole-request reading; no route words")
}

// MARK: S6-L42 — the contract and the host

private func runFix3ContractAndHost(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()
    let text48 = "claude-opus-4-8로 설명해줘"
    let missing = try setup.build("claude: " + text48, [("claude", text48), ("codex", "gpt-5.6-sol로 돌려. 리즈닝 low.")]) {
        $0.claudeUnavailableModels = ["claude-opus-4-8"]
    }
    // The Swift contract decodes the route's exact model and sentence, and writes them back unchanged.
    let decoded = try C.decodeCatalog(missing.data)
    try check(decoded.explicitRouteIntents?.count == 2 && decoded.explicitRouteIntents?[0]?.exactModel == "claude-opus-4-8" &&
              decoded.explicitRouteIntents?[0]?.unavailable == fix3No48 && decoded.explicitRouteIntents?[0]?.modelFamily == nil &&
              decoded.explicitRouteIntents?[1]?.exactModel == "gpt-5.6-sol" && decoded.explicitRouteIntents?[1]?.effort == "low" &&
              decoded.explicitRouteIntents?[1]?.unavailable == nil,
              "the contract decodes each route's exact model, effort and sentence (\(String(describing: decoded.explicitRouteIntents)))")
    let again = try JSONSerialization.jsonObject(with: C.encode(decoded)) as? [String: Any]
    try check((again?["explicit_route_intents"] as? [[String: Any]])?.map { $0.keys.sorted() } ==
              [["effort", "exact_model", "model_family", "unavailable"], ["effort", "exact_model", "model_family"]],
              "the contract writes exact_model and unavailable only when set")
    /// The catalog with route 1's words replaced: does the contract accept it?
    func accepts(_ words: [String: Any], key: String = "explicit_route_intents") -> Bool {
        var object = missing.object
        if key == "explicit_route_intents" { object[key] = [words, NSNull()] as [Any] } else { object[key] = words }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return false }
        return (try? C.decodeCatalog(data)) != nil
    }
    let null = NSNull()
    try check(accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8"]), "an exact model alone is accepted")
    try check(accepts(["effort": null, "model_family": null, "unavailable": fix3No48]), "a sentence alone is accepted")
    try check(!accepts(["effort": null, "model_family": "opus", "exact_model": "claude-opus-4-8"]), "an exact model beside a family word is refused")
    try check(!accepts(["effort": null, "model_family": "opus", "unavailable": fix3No48]), "a sentence beside a family word is refused")
    try check(!accepts(["effort": "max", "model_family": null, "unavailable": fix3No48]), "a sentence alone with an effort word is refused")
    try check(!accepts(["effort": "turbo", "model_family": null, "exact_model": "claude-opus-4-8"]), "an unknown effort beside an exact model is refused")
    try check(!accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8", "unavailable": "first\nsecond"]),
              "a sentence of two lines is refused")
    try check(!accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8", "unavailable": String(repeating: "x", count: 513)]),
              "a sentence over 512 bytes is refused")
    try check(!accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8", "unavailable": ""]), "an empty sentence is refused")
    try check(!accepts(["effort": null, "model_family": null, "exact": "claude-opus-4-8"]), "an unknown key is refused")
    try check(accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8"], key: "routing_intent") &&
              !accepts(["effort": null, "model_family": null, "exact_model": "claude-opus-4-8", "unavailable": fix3No48], key: "routing_intent"),
              "the whole-request routing_intent never carries a route's sentence")
    // The same for a catalog value built in Swift, which no decoder's shape check sees: `validate` refuses it.
    var whole = decoded
    whole.routingIntent = C.RoutingIntentConstraint(effort: nil, modelFamily: nil, exactModel: "claude-opus-4-8")
    let wholeExactValid = (try? C.validate(whole)) != nil
    whole.routingIntent?.unavailable = fix3No48
    try check(wholeExactValid && (try? C.validate(whole)) == nil,
              "a catalog value whose whole-request intent carries a route's sentence does not validate")
    // The sentence stays one bounded line whatever the id.
    let long = B.routeModelUnavailableMessage(missing.input, surface: "claude", model: "claude-" + String(repeating: "가", count: 250),
                                              reasons: ["quota_exhausted", "signed_out"])
    try check(long.utf8.count <= C.RoutingIntentConstraint.maximumUnavailableBytes && !long.contains("\n") && long.hasSuffix("…"),
              "an overlong sentence is cut to one line of at most 512 bytes (\(long.utf8.count))")
    try check(B.routeModelUnavailableMessage(missing.input, surface: "claude", model: "claude-opus-4-8", reasons: ["quota_zero", "signed_out"]) ==
              "claude-opus-4-8은(는) 지금 Claude Code 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아. 사유: quota_zero, signed_out",
              "the recorded reasons of the model's own profiles follow the sentence")
    try check(B.routeModelUnavailableMessage(missing.input, surface: "claude", model: "gpt-5.6-sol", reasons: ["quota_zero"]) == fix3NotClaude,
              "another provider's model carries no reason: it can never run there")

    // The host passes each route's text and the request's language to the builder (Sources/OS1/main.swift).
    let host = try String(contentsOf: fix3Root.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    try check(host.contains(#"input.explicitRouteInstructions = (host.explicitRoutes ?? []).map(\.instruction)"#),
              "the host gives the builder each route's own text")
    try check(host.contains("input.replyLanguage = OS1ReplyLanguage.forRequest(request.request)"),
              "the host gives the builder the request's language for a route sentence")
}

// MARK: S6-L43 — the status.json lock wait is bounded

private func runFix3StatusLock(check: (Bool, String) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix3-status-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("status.json")
    try check(ClaudeStatusFile.shared.waitLimit == 10 && ClaudeStatusFile().waitLimit == 10, "the lock wait limit is 10 s")
    try check(ClaudeStatusFile().update(url) { _ in ["schema": 1, "writes": ["seed"]] }, "a first write creates the file")

    /// One update on its own thread: its result and how long it took; nil when it did not return within `patience`
    /// (a blocking flock never returns while the holder keeps the lock).
    func timed(_ store: ClaudeStatusFile, note: String, patience: TimeInterval) -> (written: Bool, elapsed: TimeInterval)? {
        let result = Fix3Locked<(Bool, TimeInterval)?>(nil), done = DispatchSemaphore(value: 0)
        Thread {
            let started = Date()
            let written = store.update(url) { stored in
                var next = stored; next["writes"] = (stored["writes"] as? [String] ?? []) + [note]; return next
            }
            result.with { $0 = (written, Date().timeIntervalSince(started)) }
            done.signal()
        }.start()
        guard done.wait(timeout: .now() + patience) == .success, let value = result.current else { return nil }
        return (value.0, value.1)
    }
    func writes() -> [String] { ClaudeStatusFile.shared.read(url)["writes"] as? [String] ?? [] }

    // A second descriptor holds the flock (another os1 process stopped while it held the lock). Every write replaces
    // the file, so the holder is opened on the file the path names now.
    func hold() -> Int32 {
        let fd = open(url.path, O_RDWR)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { if fd >= 0 { close(fd) }; return -1 }
        return fd
    }
    var holder = hold()
    try check(holder >= 0, "a second descriptor takes the file lock")
    let notes = Fix3Locked<[String]>([])
    let limit: TimeInterval = 0.5
    let store = ClaudeStatusFile(waitLimit: limit, retryPause: 0.02, diagnostic: { line in notes.with { $0.append(line) } })
    let blocked = timed(store, note: "blocked", patience: 6)
    try check(blocked != nil, "S6-L43: update returns while another descriptor still holds the flock (never a blocking wait)")
    try check(blocked?.written == false, "S6-L43: the update that could not take the lock returns false")
    try check(blocked.map { $0.elapsed >= limit * 0.8 && $0.elapsed < limit + 2 } ?? false,
              "S6-L43: it waited about the limit (\(limit) s), retrying, not less and not much more (\(blocked?.elapsed ?? -1) s)")
    try check(notes.current == [ClaudeStatusFile.skippedDiagnostic("another writer held the file lock", waitLimit: limit)],
              "S6-L43: the skipped update leaves one diagnostic (\(notes.current))")
    try check(notes.current.first?.contains("status.json update skipped") == true && notes.current.first?.contains("0.5 s") == true,
              "S6-L43: the diagnostic says what was skipped and after how long (\(notes.current.first ?? ""))")
    try check(writes() == ["seed"], "S6-L43: the skipped update wrote nothing (\(writes()))")

    // Writers of one process queued behind it share the one limit (their waits do not add up).
    let queueNotes = Fix3Locked<[String]>([])
    let queued = ClaudeStatusFile(waitLimit: 1.0, retryPause: 0.02, diagnostic: { line in queueNotes.with { $0.append(line) } })
    let queueStarted = Date(), queueDone = DispatchGroup(), queueResults = Fix3Locked<[Bool]>([])
    for index in 0..<3 {
        queueDone.enter()
        Thread {
            let written = queued.update(url) { stored in var next = stored; next["writes"] = ["queued-\(index)"]; return next }
            queueResults.with { $0.append(written) }
            queueDone.leave()
        }.start()
    }
    let queueFinished = queueDone.wait(timeout: .now() + 8) == .success
    let queueElapsed = Date().timeIntervalSince(queueStarted)
    try check(queueFinished && queueResults.current == [false, false, false] && queueElapsed < 2.4,
              "S6-L43: three writers of one process all give up within about one limit (1 s), not three (\(queueElapsed) s, \(queueResults.current))")
    try check(queueNotes.current.count == 3 && queueNotes.current.allSatisfy { $0.contains("status.json update skipped") },
              "S6-L43: each skipped writer leaves its diagnostic (\(queueNotes.current))")
    try check(writes() == ["seed"], "S6-L43: none of them wrote (\(writes()))")
    flock(holder, LOCK_UN); close(holder)

    // A writer queued behind a slow writer of its own process gives up at its own limit (the wait for the process
    // lock is part of the bound), with its diagnostic; the slow writer's record is kept.
    let slowNotes = Fix3Locked<[String]>([])
    let slow = ClaudeStatusFile(waitLimit: 0.5, retryPause: 0.02, diagnostic: { line in slowNotes.with { $0.append(line) } })
    let slowEntered = DispatchSemaphore(value: 0), slowDone = DispatchSemaphore(value: 0)
    Thread {
        slow.update(url) { stored in
            slowEntered.signal(); Thread.sleep(forTimeInterval: 2.0)
            var next = stored; next["writes"] = (stored["writes"] as? [String] ?? []) + ["slow"]; return next
        }
        slowDone.signal()
    }.start()
    slowEntered.wait()
    let behind = timed(slow, note: "behind-slow", patience: 8)
    try check(behind?.written == false && (behind?.elapsed ?? 99) < 1.6,
              "S6-L43: a writer behind a slow writer of its own process gives up at its limit, not when that writer ends (\(String(describing: behind)))")
    try check(slowNotes.current == [ClaudeStatusFile.skippedDiagnostic("this process's other writers held the lock", waitLimit: 0.5)],
              "S6-L43: it says the process's own writers held the lock (\(slowNotes.current))")
    slowDone.wait()
    try check(writes() == ["seed", "slow"], "S6-L43: the slow writer's own record is written (\(writes()))")
    holder = hold()
    try check(holder >= 0, "a second descriptor takes the lock of the file the path names now")

    // The holder releases while a writer waits: the writer retries and writes, well before the limit.
    let patient = ClaudeStatusFile(waitLimit: 8, retryPause: 0.02, diagnostic: { line in notes.with { $0.append(line) } })
    let releasing = holder
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { flock(releasing, LOCK_UN) }
    let waited = timed(patient, note: "after-release", patience: 12)
    try check(waited?.written == true && (waited?.elapsed ?? 99) < 6,
              "S6-L43: a writer that met a held lock retries and writes once the holder releases (\(String(describing: waited)))")
    try check(writes() == ["seed", "slow", "after-release"] && notes.current.count == 1,
              "S6-L43: that write kept the stored record and left no diagnostic (\(writes()))")
    close(holder)

    // An update after the holder released succeeds at once, on the default store too.
    let free = timed(ClaudeStatusFile(), note: "free", patience: 12)
    try check(free?.written == true && (free?.elapsed ?? 99) < 2 && writes() == ["seed", "slow", "after-release", "free"],
              "S6-L43: an update with the lock free succeeds at once (\(String(describing: free)), \(writes()))")
    let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    try check(mode == 0o600 && !((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).contains(where: { $0.hasPrefix(".status-") }),
              "S6-L43: the file stays private and every write an atomic replace")
}

// MARK: S6-L45 — a continuation is read field by field, latest words first

private func runFix3Continuations(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()
    /// A legacy (unmarked, v1) task: a correction follow-up as the App submits it (configured Auto, or a tile).
    func legacy(_ request: String, preference: String = "auto") -> B.Input {
        var value = setup.input(request, [])
        value.explicitRouteSurfaces = nil; value.explicitRouteIntents = nil; value.explicitRouteInstructions = nil
        value.providerPreference = preference
        return value
    }
    func follow(_ original: String, _ corrections: String...) -> String {
        corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
    }
    /// The catalog's models and what the real Core binds on its bytes.
    func bound(_ value: B.Input) throws -> (output: B.Output, models: Set<String>, route: String) {
        let built = try setup.build(value)
        return (built.output, built.models, try fix3Auto(built))
    }
    let known = Set(setup.profiles.map(\.model) + fix3CodexModels.map(\.slug) + setup.lua.models.map(\.model))
    let exact48 = "claude-opus-4-8로 이 함수 리뷰해줘", exact48Max = "claude-opus-4-8 max로 리뷰해줘"
    let legacyOpus: Set<String> = ["claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6"]

    // The original alone binds its exact id (S6-L27).
    let alone = try bound(legacy(exact48))
    try check(alone.models == ["claude-opus-4-8"] && alone.route == "anthropic_shared/claude-opus-4-8/max",
              "the original request alone binds claude-opus-4-8 (\(alone.route))")

    // 1. A correction naming a family word: the family decides; no legacy Opus binds.
    let family = legacy(follow(exact48, "그게 아니라 그냥 opus로 해줘"))
    try check(B.v1Reading(family).exact == .none && B.v1Reading(family).intent == RoutingIntent(modelFamily: "opus"),
              "1: \"그게 아니라 그냥 opus로 해줘\" after an exact-id task reads the family opus (\(B.v1Reading(family)))")
    let familyOut = try bound(family)
    try check(familyOut.output.intent == RoutingIntent(modelFamily: "opus") && familyOut.models.isDisjoint(with: legacyOpus) &&
              familyOut.models.contains("claude-opus-5-5"),
              "1: the catalog keeps the family's current model and no legacy Opus (\(familyOut.models.sorted()))")
    try check(familyOut.route == "anthropic_shared/claude-opus-5-5/max",
              "1: through Core the correction's family binds Opus 5.5, never claude-opus-4-8 again (\(familyOut.route))")

    // 2. A correction naming another family.
    let sonnet = legacy(follow(exact48, "그게 아니라 소네트로 해줘"))
    let sonnetOut = try bound(sonnet)
    try check(B.v1Reading(sonnet).intent == RoutingIntent(modelFamily: "sonnet") && sonnetOut.route == "anthropic_shared/claude-sonnet-5-5/max",
              "2: \"그게 아니라 소네트로 해줘\" reads the family sonnet and binds it (\(B.v1Reading(sonnet).intent), \(sonnetOut.route))")

    // 3. A correction that excludes the original's id is refused; the id never binds.
    // Fix round 3b (S6-L61): the segment's own sentence names the excluded id. Fix round 3c (S6-L66): it names the
    // routing words and the cue (round 3b: the id, then v2's sentence for a negation).
    for (correction, cue) in [("그게 아니라 claude-opus-4-8 말고 opus로 해줘", "말고"), ("Actually, not claude-opus-4-8, use opus.", "not"),
                              ("그게 아니라 claude-opus-4-8 빼고 opus로 해줘", "빼"), ("Actually, without claude-opus-4-8, use opus.", "without")] {
        let value = legacy(follow(exact48, correction))
        let korean = correction.hasPrefix("그게")
        let sentence = korean
            ? "고쳐 말한 문장에 'claude-opus-4-8', 'opus'과(와) '\(cue)'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘."
            : "The correction contains 'claude-opus-4-8', 'opus' together with '\(cue)', which reads as excluding a model or setting a condition. That cannot be applied yet, so nothing was run. To choose the model, send only the one to use, for example 'use <model>'."
        try check(B.v1ExactReading(value) == .refused(sentence),
                  "3: \"\(correction)\" is refused by its own segment (\(B.v1ExactReading(value)))")
        var refused = false
        do { _ = try B.build(value) } catch B.Failure.intentUnresolved { refused = true } catch {}
        try check(refused, "3: \"\(correction)\" does not build: claude-opus-4-8 never binds")
        try check(B.unresolvedIntentMessage(value) == sentence,
                  "3: \"\(correction)\" names the excluded id and the cue (\(B.unresolvedIntentMessage(value)))")
    }
    try check(RoutingIntent.parseV2Explained("그게 아니라 claude-opus-4-8 말고 opus로 해줘", knownModelIDs: known).reason == .negatedOrConditional,
              "3: v2 refuses the excluding correction as negated")

    // 4. A provider-word correction: no model constraint, the task's provider rows, no sentence about the original id.
    let provider = legacy(follow("gpt-5.6-sol로 돌려. 이 문서 요약해", "그게 아니라 클로드로 해줘"), preference: "claude")
    try check(B.v1Reading(provider).exact == .none && B.v1Reading(provider).intent == RoutingIntent(),
              "4: \"그게 아니라 클로드로 해줘\" after a gpt-5.6-sol task names no model (\(B.v1Reading(provider)))")
    let providerOut = try bound(provider)
    try check(!providerOut.models.isEmpty && providerOut.models.allSatisfy { $0.hasPrefix("claude-") || ["fable", "opus", "sonnet"].contains($0) } &&
              providerOut.route.hasPrefix("anthropic_shared/"),
              "4: the Claude rows are offered and one binds; nothing is said about gpt-5.6-sol (\(providerOut.route))")

    // 5. A correction naming no model word leaves the original's id (unchanged).
    let shorter = legacy(follow(exact48, "그게 아니라 더 짧게 해줘"))
    let shorterOut = try bound(shorter)
    try check(B.v1ExactReading(shorter) == .exact("claude-opus-4-8") && shorterOut.models == ["claude-opus-4-8"] &&
              shorterOut.route == "anthropic_shared/claude-opus-4-8/max",
              "5: \"그게 아니라 더 짧게 해줘\" keeps claude-opus-4-8 (\(shorterOut.route))")

    // 6. An effort-only correction: the original's id at the correction's effort.
    let high = legacy(follow(exact48Max, "그게 아니라 리즈닝 high로 해줘"))
    let highOut = try bound(high)
    try check(B.v1Reading(high).intent == RoutingIntent(effort: "high", exactModel: "claude-opus-4-8") &&
              highOut.route == "anthropic_shared/claude-opus-4-8/high",
              "6: \"그게 아니라 리즈닝 high로 해줘\" after \"claude-opus-4-8 max로\" binds claude-opus-4-8 at high (\(B.v1Reading(high).intent), \(highOut.route))")

    // 7. A family correction carries no effort over from the older segment.
    let noCarry = legacy(follow(exact48Max, "그게 아니라 소네트로 해줘"))
    let noCarryOut = try bound(noCarry)
    try check(B.v1Reading(noCarry).intent == RoutingIntent(modelFamily: "sonnet") && noCarryOut.route == "anthropic_shared/claude-sonnet-5-5/max",
              "7: \"그게 아니라 소네트로 해줘\" after \"claude-opus-4-8 max로\": sonnet, the older max is not carried over (\(B.v1Reading(noCarry).intent))")

    // 8. Two corrections: an exact-id original, a family correction, then one naming no model word: the family decides.
    let twice = legacy(follow(exact48, "그게 아니라 opus로 해줘", "그리고 더 짧게 해줘"))
    let twiceOut = try bound(twice)
    try check(B.v1Reading(twice).intent == RoutingIntent(modelFamily: "opus") && twiceOut.route == "anthropic_shared/claude-opus-5-5/max",
              "8: exact id, then a family, then no model word: the family decides (\(B.v1Reading(twice).intent), \(twiceOut.route))")
    // An effort word newer than the model word applies; one older than it does not.
    let newerEffort = legacy(follow(exact48, "그게 아니라 opus로 해줘", "그리고 리즈닝 low로 해줘"))
    try check(B.v1Reading(newerEffort).intent == RoutingIntent(effort: "low", modelFamily: "opus"),
              "an effort word newer than the model word applies to it (\(B.v1Reading(newerEffort).intent))")
    let olderEffort = legacy(follow(exact48Max, "그게 아니라 claude-opus-4-7로 해줘"))
    try check(B.v1Reading(olderEffort).intent == RoutingIntent(exactModel: "claude-opus-4-7"),
              "an effort word older than the model word is not carried over (\(B.v1Reading(olderEffort).intent))")

    // 9. S6-L27's own correction cases. Fix round 3c (S6-L66): the template binds ("X로 다시 해줘", which bound before,
    // is no template: refused).
    let other = legacy(follow(exact48, "그게 아니라 claude-opus-4-7로 해줘"))
    let otherOut = try bound(other)
    try check(B.v1ExactReading(other) == .exact("claude-opus-4-7") && otherOut.models == ["claude-opus-4-7"] &&
              otherOut.route == "anthropic_shared/claude-opus-4-7/max", "9: a correction naming claude-opus-4-7 binds it (\(otherOut.route))")
    try check({ if case .refused = B.v1ExactReading(legacy(follow(exact48, "그게 아니라 claude-opus-4-7로 다시 해줘"))) { return true }; return false }(),
              "9: fix round 3c: \"그게 아니라 claude-opus-4-7로 다시 해줘\" is refused")
    let twoIDs = "그게 아니라 claude-opus-4-7로 돌려. claude-sonnet-4-6로 돌려."
    // Fix round 3b (S6-L61): with the segment's own sentence, which names both ids. Fix round 3c (S6-L66): the sentence
    // for several routing words.
    try check(B.v1ExactReading(legacy(follow(exact48, twoIDs))) ==
              .refused("고쳐 말한 문장에 'claude-opus-4-7', 'claude-sonnet-4-6'이(가) 있어서 어느 모델을 쓰라는 말인지 확실하지 않아. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 주고, 내용일 뿐이면 따옴표로 감싸 줘."),
              "9: two ids in one correction are refused by that segment (\(B.v1ExactReading(legacy(follow(exact48, twoIDs)))))")

    // The deciding segment never falls back to an older one.
    let unregistered = legacy(follow(exact48, "그게 아니라 claude-opus-4-1로 해줘"))
    // Fix round 3b (S6-L61): with v2's own sentence for an unregistered id (it names the id and the registered ones).
    // Fix round 3c (S6-L66): then how to mark it as text.
    try check(B.v1ExactReading(unregistered) ==
              .refused(RoutingIntent.unresolvedMessage("그게 아니라 claude-opus-4-1로 해줘", knownModelIDs: known) + " 모델 이름이 아니라 글자일 뿐이라면 따옴표로 감싸 줘.") &&
              B.unresolvedIntentMessage(unregistered).hasPrefix("claude-opus-4-1는 OS-1에 등록된 모델이 아니야."),
              "an unregistered id in the correction is refused; the original's id does not decide (\(B.v1ExactReading(unregistered)))")
    let outside = legacy(follow("이 함수 리뷰해줘", "그게 아니라 gpt-5.6-sol로 해줘"), preference: "claude")
    try check(B.v1ExactReading(outside) == .outOfScope("gpt-5.6-sol"), "an id outside the task's provider in the correction holds, named")
    var held = false
    do { _ = try B.build(outside) } catch B.Failure.explicitConstraintUnavailable(let model) { held = model == "gpt-5.6-sol" } catch {}
    try check(held, "the out-of-scope correction is an explained refusal naming gpt-5.6-sol")

    // Unchanged: no segment names a model word: the legacy reading of the whole text.
    let plain = legacy(follow("이 함수 리뷰해줘", "그게 아니라 리즈닝 max로 해줘"))
    try check(B.v1Reading(plain).exact == .none && B.v1Reading(plain).intent == RoutingIntent.parse(plain.request),
              "a continuation naming no model word keeps the legacy reading of the whole text (\(B.v1Reading(plain).intent))")
    // Unchanged: a text that is no continuation keeps S6-L27 (a mention alone does not engage the exact reading).
    for text in ["claude-opus-4-8 말고 opus로 해줘", "opus로 돌려줘", "claude-opus-4-8로 이 함수 리뷰해줘", "Review this design"] {
        let value = legacy(text)
        let reading = RoutingIntent.parseV2ExactIDs(text, knownModelIDs: known)
        let expected: B.V1ExactReading = reading.intent.state == "resolved" ? (reading.intent.exactModel.map { .exact($0) } ?? .none)
            : (reading.namedExactID ? .unresolved(text) : .none)
        try check(B.v1ExactReading(value) == expected, "no continuation: \"\(text)\" keeps S6-L27's reading (\(B.v1ExactReading(value)))")
        if case .exact(let model) = expected {
            try check(B.v1Reading(value).intent == RoutingIntent(effort: RoutingIntent.parse(text).effort, exactModel: model), "no continuation: the exact intent")
        } else {
            try check(B.v1Reading(value).intent == RoutingIntent.parse(text), "no continuation: \"\(text)\" keeps the legacy intent")
        }
    }
    // The model words of one segment (RoutingIntent.ModelWords).
    func words(_ text: String) -> RoutingIntent.ModelWords { RoutingIntent.parseV2ModelWords(text, knownModelIDs: known).words }
    try check(words("그게 아니라 claude-opus-4-8 말고 opus로 해줘").exactIDMention && !words("그게 아니라 claude-opus-4-8 말고 opus로 해줘").exactIDSetting,
              "an excluded id is an owner mention, not a setting")
    try check(words("claude-opus-4-7로 다시 해줘").exactIDSetting && words("그게 아니라 소네트로 해줘").family &&
              words("그게 아니라 클로드로 해줘").surface && words("use the strongest model").superlative,
              "an id setting, a family word, a provider word and a superlative are model words")
    try check(!words("그게 아니라 더 짧게 해줘").any && !words("그게 아니라 리즈닝 high로 해줘").any &&
              !words("fix the bug in claude-opus-4-8 handling to explain the gpt-5.6-sol output").exactIDSetting,
              "plain text and effort words name no model word")
}

// MARK: S6-L46 — "claude-code" is the Claude provider word

private func runFix3ProviderWords(check: (Bool, String) throws -> Void) throws {
    let setup = try fix3Setup()
    let known = Set(setup.profiles.map(\.model) + fix3CodexModels.map(\.slug) + setup.lua.models.map(\.model))
    func task(_ request: String, preference: String, v2: Bool = false) -> B.Input {
        var value = setup.input(request, [])
        value.explicitRouteSurfaces = nil; value.explicitRouteIntents = nil; value.explicitRouteInstructions = nil
        value.providerPreference = preference
        if v2 { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
        return value
    }
    for (text, preference) in [("claude-code로 이 버그 고쳐줘", "claude"), ("use claude-code to fix the failing test", "claude")] {
        // v2 reads the product word as the Claude surface, never as an unregistered model.
        let reading = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        try check(reading.intent.state == "resolved" && reading.intent.allowedSurfaces == ["claude", "claude-chat"] &&
                  reading.intent.exactModel == nil && reading.reason == nil,
                  "\"\(text)\": v2 resolves to the Claude surface (\(reading))")
        try check(!RoutingIntent.parseV2ExactIDs(text, knownModelIDs: known).namedExactID, "\"\(text)\" names no exact id")
        // The legacy reading (the Claude tile, a Fleet claude profile) runs it on Claude.
        let tile = task(text, preference: preference)
        try check(B.v1ExactReading(tile) == .none, "\"\(text)\" on the Claude tile is not refused (\(B.v1ExactReading(tile)))")
        let built = try setup.build(tile)
        let route = try fix3Auto(built)
        try check(route.hasPrefix("anthropic_shared/"), "\"\(text)\" on the Claude tile runs on Claude (\(route))")
        // v2 on Auto: only Claude surfaces remain.
        let auto = try setup.build(task(text, preference: "auto", v2: true))
        let surfaces = Set(auto.output.candidates.compactMap { $0["surface"] as? String })
        let autoRoute = try fix3Auto(auto, v2: true)
        try check(auto.output.intentV2?.allowedSurfaces == ["claude", "claude-chat"] && surfaces == ["claude"] && autoRoute.hasPrefix("anthropic_shared/"),
                  "\"\(text)\" on Auto (v2) resolves to the Claude surface (\(surfaces), \(autoRoute))")
    }
    // "gpt-chat" is the GPT chat surface word, never an unregistered model.
    try check(RoutingIntent.parseV2Explained("gpt-chat으로 요약해줘", knownModelIDs: known).reason == .unsupportedSurface &&
              !RoutingIntent.parseV2ExactIDs("gpt-chat으로 요약해줘", knownModelIDs: known).namedExactID,
              "\"gpt-chat\" is the dropped GPT surface word (\(RoutingIntent.parseV2Explained("gpt-chat으로 요약해줘", knownModelIDs: known)))")
    try check(B.v1ExactReading(task("gpt-chat으로 요약해줘", preference: "codex")) == .none, "\"gpt-chat\" on the Codex tile is not an unregistered id")
    // Ids stay ids; a longer id that starts with the product word is still an id.
    try check(RoutingIntent.parseV2("claude-opus-4-8로 설명해줘", knownModelIDs: known).exactModel == "claude-opus-4-8" &&
              RoutingIntent.parseV2ExactIDs("claude-code-9로 해줘", knownModelIDs: known).namedExactID &&
              RoutingIntent.parseV2("claude code로 이 버그 고쳐줘", knownModelIDs: known).allowedSurfaces == ["claude", "claude-chat"],
              "exact ids and the spaced provider word are read as before")
}
