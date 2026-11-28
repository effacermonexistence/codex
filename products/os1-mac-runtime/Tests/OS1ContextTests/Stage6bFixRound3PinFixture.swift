import Foundation
import Darwin
import OS1Context

/// Release 6b fix round 3 (LEAD-DECISIONS-6 S6-L47..S6-L53, S6-L56..S6-L59): the
/// pinned Claude CLI verification, its refusal and its readers. What each fix
/// changed (the saved mutation runs, impl-6b/fix3/mutations/, list which
/// checks each fix's removal breaks; the others are regression guards):
/// - S6-L47/S6-L56: the builder exempted a self_test or check_in reading from
///   the pins refusal on any turn (a follow-up then held as a bare
///   no_dispatchable_candidate) and refused a tiled "hello" or "1+1" that Core
///   answers without a model. Now the builder exempts nothing; the refusal
///   carries the law facts and Core's own zero-model decision answers or
///   refuses (one predicate). Checked on the bytes the host prints, through
///   the real Core (run by node).
/// - S6-L48: the unverified-primary guard and the cross-binary resume guard
///   refused a dispatch with no reason line.
/// - S6-L49: the sign-in, setup and legacy-route probes and doctor read the
///   pins more than once (an aborted first read could end as "missing").
/// - S6-L50: a process that only reads the published resolution never got one.
/// - S6-L51: one aborted pin made the whole measurement "in progress"; a crash
///   signal or a spawn failure counted as an abort / a failure the wrong way.
/// - S6-L52: a pending verification was excluded as claude_pins_unverified.
/// - S6-L53: the usage probe read its executable before the fetch lock.
/// Fix round 3b (the review of round 3):
/// - S6-L57: a measurement with an aborted secondary was readable by no
///   published reader, and the one-shot commands read the empty slot.
/// - S6-L58: a run that could not start for a stable local cause (an unusable
///   version-home, a file that cannot be executed) was an abort for ever.
/// - S6-L59: the health record decided on two pin resolutions; the inventory
///   guard of a dispatch refused without a reason line.
/// No provider, model or network call; no real pinned file is read or run.
func runStage6bFixRound3PinFixtures() throws {
    var checks = 0, failed = 0, group = ""
    // With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing check, per group, instead of stopping
    // at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3PinFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L47 one zero-model predicate", runFix3ZeroModel),
        ("S6-L48 refusal reasons", runFix3RefusalReasons),
        ("S6-L50 published or start", runFix3PublishedOrStart),
        ("S6-L51 per-pin abort", runFix3PerPinAbort),
        ("S6-L52 pending reason", runFix3PendingReason),
        ("S6-L53 usage probe order", runFix3UsageProbe),
        ("S6-L57 partial measurements", runFix3bPartialMeasurements),
        ("S6-L58 runs that cannot start", runFix3bCannotStart),
        ("S6-L59 reasons and one resolution", runFix3bHealthAndInventory),
        ("host sources", runFix3PinHostSources),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3PinFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3 pins (S6-L47..S6-L53, S6-L56..S6-L59): \(checks) checks OK; model calls 0")
}

private typealias PB = RCCNativeCatalogBuilder
private typealias PC = RCCRuntimeContract
private let pinRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A value several threads share under a lock.
private final class PinLocked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    var current: Value { with { $0 } }
}

private let pinDirectory = "/pins"
private let pinPrimary = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
private let pinSecondary = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                            sha256: String(repeating: "b", count: 64), primary: false)
private let pinT0 = ISO8601DateFormatter().date(from: "2026-11-23T04:00:00Z")!
/// Synthetic dispatch-account ids (never a real account id in a fixture).
private let pinAccountA = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let pinAccountB = "0b2c3d4e-2222-4e0e-9ff5-00000000000b"

private func pinData(_ binaries: [ClaudeCLI.Binary]) -> Data {
    try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: binaries.map {
        ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID, primary: $0.primary)
    }))
}
/// The fake disk: each pinned file's stamp, hash and version.
private let pinDisk: [String: (stamp: String, sha: String, version: String)] = [
    pinPrimary.path: ("s290", pinPrimary.sha256, "2.1.290"), pinSecondary.path: ("s325", pinSecondary.sha256, "2.1.325")]
private func pinIO(signature: @escaping (String) -> ClaudePinVerifier.Run<Bool> = { _ in .done(true) },
                   version: @escaping (String) -> ClaudePinVerifier.Run<String?> = { .done(pinDisk[$0]?.version) }) -> ClaudePinVerifier.IO {
    // Release 8a G, review gap1-1 (round 2): each measurement made here is its own os1 process (its own counted stamps).
    var io = ClaudePinVerifier.IO(stamp: { pinDisk[$0]?.stamp }, pathAllowed: { ClaudeCLI.pinPathInside($0, directory: pinDirectory) },
                                  sha256: { pinDisk[$0]?.sha }, signature: signature, versionReport: version)
    io.counted = ClaudePinVerifier.CountedInterruptions()
    return io
}
private let pinPinned = ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [pinSecondary], diagnostics: [], pinsConfigured: true)
private let pinFailedReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"

/// The builder's input as the host builds it while the pins do not verify (`pending`: their verification has no
/// result yet): Claude's sign-in unobserved, no Claude rows. `intent` is the local reading's intent call; `forbid`
/// is `--forbid-model-generation` (the host then reads nothing with a model: the law's reader "none").
private func pinInput(_ request: String, preference: String = "claude", pending: Bool = false, v2: Bool = false,
                      intent: String? = nil, forbid: Bool = false, showCodex: Bool = true) -> PB.Input {
    let profiles: [PB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    let now = Date()
    var value = PB.Input(taskID: "task-fix3-pins", requestSHA256: PC.digest(Data(request.utf8)), request: request,
        providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: showCodex, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.claudeModels = []
    value.auth = ["codex": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": pinAccountA]
    value.claudePinsUnverified = pending ? ClaudeCLI.verificationPendingReason : pinFailedReason
    value.ownerScope = .workspaceWrite
    if v2 { value.routingIntentPolicyVersion = PC.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
    value.routingLaw = forbid ? PC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "none", reading: nil)
        : PC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
                        reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: intent))
    value.localModel = .init(ready: true, at: now)
    return value
}

// MARK: The real Core on the bytes the host prints

/// What `os1 rcc-catalog` prints for `input` (main.swift `rccNativeCatalog`): the catalog, or an explained refusal;
/// a pins refusal carries the law facts (`RCCCatalogRefusal.pinsZeroModel`, S6-L47).
private func pinHostBytes(_ input: PB.Input) throws -> (data: Data, refusal: String?, facts: [String: Any]?) {
    do {
        let output = try PB.build(input)
        return (try PB.catalogData(output, taskID: input.taskID, requestSHA256: input.requestSHA256), nil, nil)
    } catch let failure as PB.Failure {
        let kind: String
        switch failure {
        case .claudePinsUnverified: kind = "claude_pins_unverified"
        case .claudePinsVerifying: kind = "claude_pins_verifying"
        default: throw failure
        }
        let facts = try PB.pinsRefusalZeroModel(input)
        return (try PB.catalogRefusalData(kind: kind, message: PB.claudePinsUnverifiedMessage(input, outputLanguage: "auto"), zeroModel: facts),
                kind, facts)
    }
}
private let pinScript = """
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const core=await import(pathToFileURL(process.argv[1]).href);
// stdin: one header line (the task's own fields), then the bytes the host printed for its catalog request.
const input=readFileSync(0,'utf8'), split=input.indexOf(String.fromCharCode(10));
const head=JSON.parse(input.slice(0,split));
core.configureLocalModel(head.local_model);
const answer=JSON.parse(input.slice(split+1));
const sha=text=>createHash('sha256').update(text).digest('hex');
const dir=await mkdtemp(join(tmpdir(),'os1-rcc-fix3-pins-swift-')); await chmod(dir,0o700);
const policyText='RCC fix round 3 pins fixture policy: candidates do not grant authority.';
const host={workspace:dir,context:head.context,provider_preference:head.preference,codex_session_id:null,claude_session_id:head.session,
  require_read_only:false,owner_policy:null};
const task={schema:1,task_id:head.task_id,request:head.request,request_sha256:sha(head.request),objective:head.request,
  policy_sha256:sha(policyText),source_fingerprint:core.hostContextFingerprint(host),mode:'auto',material_refs:[],
  budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000,max_native_dispatches:16,
    ...(head.forbid?{forbid_model_generation:true}:{})},
  host_context:host,policy:{source_sha256:sha('fixture source'),projection_sha256:sha(policyText),text:policyText},
  ...(head.v2?{routing_intent_policy_version:'r10_joint_selection_v2'}:{})};
const calls={catalog:0,execute:0}; let result;
try {
  const runtime=await core.createRCCRuntime({stateDir:join(dir,'state'),hostAutoPlan:true,
    catalog:async()=>{calls.catalog++;return answer;},
    execute:async()=>{calls.execute++;throw new Error('MUST_NOT_DISPATCH');}});
  await runtime.submit(task);
  const done=await runtime.wait({schema:1,task_id:task.task_id},{timeoutMs:8000});
  result={state:done.state,error:done.error??null,output:done.result?.output??null,refusal_kind:done.refusal?.kind??null,
    refusal_message:done.refusal?.message??null,refusal_keys:done.refusal?Object.keys(done.refusal).sort().join(','):null,
    kinds:runtime.events({schema:1,task_id:task.task_id}).map(x=>x.kind),executes:calls.execute};
  await runtime.close();
} catch (error) { result={state:'error',error:String(error.code??error.message),output:null,refusal_kind:null,refusal_message:null,
  refusal_keys:null,kinds:[],executes:calls.execute}; }
await rm(dir,{recursive:true,force:true});
process.stdout.write(JSON.stringify(result));
"""
private struct PinRun {
    var state = "", error: String? = nil, output: String? = nil, refusalKind: String? = nil, refusalMessage: String? = nil
    var refusalKeys: String? = nil, kinds: [String] = [], executes = 0
    var summary: String { "\(state) error=\(error ?? "nil") output=\(output ?? "nil") refusal=\(refusalKind ?? "nil")" }
}
/// The real durable runtime (temp SQLite, an executor that must not run) on a task of `input`'s request whose
/// catalog request the host answered with exactly `bytes`. `session` (a native session the host would resume) and
/// `context` (an earlier conversation) make it a follow-up turn. The request travels on stdin, never in argv
/// (Process hands arguments over in file-system representation, which decomposes Hangul and changes the digest).
private func pinRun(_ input: PB.Input, _ bytes: Data, session: String? = nil, context: String? = nil, forbid: Bool = false) throws -> PinRun {
    let head = try JSONSerialization.data(withJSONObject: [
        "task_id": input.taskID, "request": input.request, "preference": input.providerPreference,
        "session": session.map { $0 as Any } ?? NSNull(), "context": context.map { $0 as Any } ?? NSNull(), "forbid": forbid,
        "v2": input.routingIntentPolicyVersion != nil, "local_model": PB.localWorkerModel] as [String: Any])
    let module = pinRoot.appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), stdin = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) + ["--input-type=module", "-e", pinScript, module.path]
    process.standardInput = stdin; process.standardOutput = output; process.standardError = errors
    let errorText = PinLocked(""), errorsRead = DispatchSemaphore(value: 0)
    // A node that stops before it reads its input must surface as its own error, not end this process (SIGPIPE).
    signal(SIGPIPE, SIG_IGN)
    try process.run()
    Thread {
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        errorText.with { $0 = String(decoding: data.prefix(600), as: UTF8.self) }
        errorsRead.signal()
    }.start()
    try? stdin.fileHandleForWriting.write(contentsOf: head + Data([10]) + bytes); try? stdin.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit(); errorsRead.wait()
    guard process.terminationStatus == 0, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
        return .init(state: "error", error: "node_exit_\(process.terminationStatus):\(errorText.current)")
    }
    return .init(state: object["state"] as? String ?? "", error: object["error"] as? String, output: object["output"] as? String,
                 refusalKind: object["refusal_kind"] as? String, refusalMessage: object["refusal_message"] as? String,
                 refusalKeys: object["refusal_keys"] as? String, kinds: object["kinds"] as? [String] ?? [],
                 executes: object["executes"] as? Int ?? -1)
}

// MARK: S6-L47 / S6-L56 — the pins refusal and Core's zero-model answer use one predicate

private func runFix3ZeroModel(check: (Bool, String) throws -> Void) throws {
    let greeting = "Yes. This local OS-1 request-and-response path is working."
    let checkIn = "응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어."
    func pinSentence(_ input: PB.Input) -> String { PB.claudePinsUnverifiedMessage(input, outputLanguage: "auto") }
    /// The builder level: it exempts nothing (the pins refusal), and states the law facts with it or not.
    func refusal(_ input: PB.Input) throws -> (data: Data, kind: String?, facts: Bool) {
        let host = try pinHostBytes(input)
        return (host.data, host.refusal, host.facts != nil)
    }
    func refused(_ run: PinRun, _ input: PB.Input, kind: String = "claude_pins_unverified") -> Bool {
        run.state == "held" && run.error == "catalog_failed" && run.refusalKind == kind && run.refusalMessage == pinSentence(input) &&
            run.refusalKeys == "kind,message" && run.executes == 0
    }

    // The Claude tile with "hello" and "1+1": the builder states the refusal with the law facts; Core answers locally.
    // (The Claude chat tile is the same decision in Core: scripts/fixtures/openclaw-rcc-fix-round-3-pins.test.mjs.)
    for (request, kind, answer) in [("hello", "local_checkin", greeting), ("1+1", "deterministic_arithmetic", "2")] {
        let input = pinInput(request)
        let host = try refusal(input)
        try check(host.kind == "claude_pins_unverified" && host.facts,
                  "builder: \"\(request)\" on the Claude tile with unverified pins is the pins refusal, with the law facts " +
                  "(\(host.kind ?? "no refusal"), facts \(host.facts))")
        let run = try pinRun(input, host.data)
        try check(run.state == "completed" && run.output == answer && run.kinds.contains(kind) && run.refusalKind == nil && run.executes == 0,
                  "Core: \"\(request)\" on the Claude tile keeps its local answer with unverified pins (\(run.summary))")
    }
    // `--provider claude --forbid-model-generation hello`: the host reads nothing with a model; the tile is read from the facts.
    let forbidden = pinInput("hello", forbid: true)
    let forbiddenHost = try refusal(forbidden)
    let forbiddenRun = try pinRun(forbidden, forbiddenHost.data, forbid: true)
    try check(forbiddenHost.kind == "claude_pins_unverified" && forbiddenHost.facts &&
              forbiddenRun.state == "completed" && forbiddenRun.output == greeting && forbiddenRun.executes == 0,
              "--provider claude --forbid-model-generation hello keeps its local answer with unverified pins (\(forbiddenRun.summary))")

    // "잘 돼?" on a first turn keeps its local answer (the local reading named a check-in); under the tile and
    // with Codex hidden (Auto: only Claude is admitted).
    for (label, input) in [("the Claude tile", pinInput("잘 돼?", intent: "check_in")),
                           ("Auto with Codex hidden", pinInput("잘 돼?", preference: "auto", intent: "check_in", showCodex: false))] {
        let host = try refusal(input)
        try check(host.kind == "claude_pins_unverified" && host.facts,
                  "builder: a first-turn check-in (\(label)) is the pins refusal with the law facts: the builder exempts nothing " +
                  "(\(host.kind ?? "no refusal"), facts \(host.facts))")
        let first = try pinRun(input, host.data)
        try check(first.state == "returned_unverified" && first.output == checkIn && first.kinds.contains("local_check_in") &&
                  first.refusalKind == nil && first.executes == 0,
                  "Core: \"잘 돼?\" on a first turn (\(label)) keeps its local answer with unverified pins (\(first.summary))")
        // The same words on a follow-up turn (a native session the host would resume, or an earlier conversation):
        // the pin sentence, never a bare no_dispatchable_candidate hold.
        let resumed = try pinRun(input, host.data, session: pinAccountA)
        try check(refused(resumed, input), "Core: \"잘 돼?\" on a follow-up turn (\(label), a native session) is refused with the pin sentence (\(resumed.summary))")
        let later = try pinRun(input, host.data, context: "user: 이전 질문\nassistant: 이전 답")
        try check(refused(later, input), "Core: \"잘 돼?\" on a follow-up turn (\(label), an earlier conversation) is refused with the pin sentence (\(later.summary))")
    }
    // A first-turn self-test keeps its ask-back.
    let selfTest = pinInput("테스트", intent: "self_test")
    let selfTestRun = try pinRun(selfTest, try refusal(selfTest).data)
    try check(selfTestRun.state == "returned_unverified" && selfTestRun.kinds.contains("local_ask_back") && selfTestRun.refusalKind == nil,
              "Core: a first-turn self-test keeps its ask-back with unverified pins (\(selfTestRun.summary))")

    // A greeting that also names a model is refused: the host states no facts for a request naming a model.
    for (request, intent) in [("claude-opus-4-8로 돌려. hello", nil as String?), ("claude-opus-4-8로 돌려. 잘 돼?", "check_in"),
                              ("claude-fable-5-1로 hello라고 답해줘", "check_in")] {
        let input = pinInput(request, intent: intent)
        let host = try refusal(input)
        try check(host.kind == "claude_pins_unverified" && !host.facts,
                  "builder: \"\(request)\" names a model: the pins refusal carries no law facts (\(host.kind ?? "no refusal"), facts \(host.facts))")
        let run = try pinRun(input, host.data)
        try check(refused(run, input), "Core: \"\(request)\" (a greeting or check-in that names a model) is refused with the pin sentence (\(run.summary))")
    }

    // S6-L56: "안녕" is not one of Core's zero-model answers (its exact greeting is "hello" only). A tiled "안녕" with
    // unverified pins is refused with the pin sentence, unless Core's check-in answers it (the reading named one).
    let annyeong = pinInput("안녕")
    let annyeongHost = try refusal(annyeong)
    let annyeongRun = try pinRun(annyeong, annyeongHost.data)
    try check(annyeongHost.facts && refused(annyeongRun, annyeong),
              "S6-L56: a tiled \"안녕\" with unverified pins is refused with the pin sentence (\(annyeongRun.summary))")
    let annyeongCheckIn = pinInput("안녕", intent: "check_in")
    let annyeongCheckInRun = try pinRun(annyeongCheckIn, try refusal(annyeongCheckIn).data)
    try check(annyeongCheckInRun.state == "returned_unverified" && annyeongCheckInRun.kinds.contains("local_check_in") &&
              annyeongCheckInRun.refusalKind == nil,
              "S6-L56: ... unless Core's check-in answers it (the local reading named a check-in) (\(annyeongCheckInRun.summary))")

    // Ordinary work is refused with the pin sentence, facts or not; a pending verification keeps its own kind and sentence.
    let work = pinInput("이 함수를 리팩터링해 줘")
    let workRun = try pinRun(work, try refusal(work).data)
    try check(refused(workRun, work), "Core: ordinary work on the Claude tile is refused with the pin sentence (\(workRun.summary))")
    let pending = pinInput("이 함수를 리팩터링해 줘", pending: true)
    let pendingHost = try refusal(pending)
    let pendingRun = try pinRun(pending, pendingHost.data)
    try check(pendingHost.kind == "claude_pins_verifying" && refused(pendingRun, pending, kind: "claude_pins_verifying") &&
              pinSentence(pending).contains("아직 진행 중") && !pinSentence(pending).contains("검증되지 않아"),
              "Core: while the verification is still running the refusal is claude_pins_verifying with its own sentence (\(pendingRun.summary))")
    let pendingHello = pinInput("hello", pending: true)
    let pendingHelloRun = try pinRun(pendingHello, try refusal(pendingHello).data)
    try check(pendingHelloRun.state == "completed" && pendingHelloRun.output == greeting,
              "Core: a tiled \"hello\" keeps its local answer while the verification is still running (\(pendingHelloRun.summary))")

    // The facts are the catalog's own (what Core reads on a bound catalog while the pins verify), and only they.
    let facts = try PB.pinsRefusalZeroModel(pinInput("hello")) ?? [:]
    let law = facts["routing_law"] as? [String: Any]
    try check(Set(facts.keys).isSubset(of: ["routing_law", "request_profile"]) && law?["table_sha256"] as? String == RoutingLaw.tableSHA256 &&
              (law?["reading"] as? [String: Any])?["difficulty"] as? String == "light",
              "the refusal's facts are the routing law (and the request profile when the host has one): \(facts.keys.sorted())")
    var noLaw = pinInput("hello"); noLaw.routingLaw = nil
    try check(try PB.pinsRefusalZeroModel(noLaw) == nil, "without a routing law the host states no facts (Core then has no zero-model answer under a tile)")
    let object = try JSONSerialization.jsonObject(with: PB.catalogRefusalData(kind: "claude_pins_unverified", message: "m", zeroModel: facts)) as? [String: Any]
    let wire = object?["catalog_refusal"] as? [String: Any]
    try check(object?.count == 1 && wire.map { Set($0.keys) } == ["schema", "kind", "message", "zero_model"] &&
              (try JSONSerialization.jsonObject(with: PB.catalogRefusalData(kind: "intent_unresolved", message: "m")) as? [String: [String: Any]])?["catalog_refusal"]?.keys.sorted() == ["kind", "message", "schema"],
              "the wire carries zero_model beside schema, kind and message, and only when stated")
}

// MARK: S6-L48 — every pin-guard refusal of a Claude dispatch writes one reason line

private func runFix3RefusalReasons(check: (Bool, String) throws -> Void) throws {
    let unverified = ClaudeCLI.resolve(pinsData: pinData([pinPrimary]), pinsDirectory: pinDirectory, measure: ClaudePinVerifier.refusing)
    // The unverified-primary guard: no row is read yet; the current verification and the pins' reason.
    let entry = ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: unverified, rowRead: false)
    try check(entry == "dispatch refused: no Claude CLI may run (the row's binary not read yet; verified primary none, secondaries none); " +
              ClaudeCLI.unavailableReason(unverified) && entry.contains("Claude CLI pins not verified"),
              "S6-L48: the unverified-primary refusal names the current verification and the pins' reason: \(entry)")
    let pending = ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: ClaudeCLI.verificationInProgress, rowRead: false)
    try check(pending.hasSuffix("; " + ClaudeCLI.verificationPendingReason) && !pending.contains("not verified"),
              "S6-L48: while the verification is still running the line says so, never 'not verified': \(pending)")
    let noCLI = ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: ClaudeCLI.resolve(pinsData: nil, pinsDirectory: pinDirectory,
                                                                                           measure: ClaudePinVerifier.refusing), rowRead: false)
    try check(noCLI.hasSuffix("; claude executable missing (no pins file: the base lookup found none)"),
              "S6-L48: without a pins file the line says that no Claude CLI exists: \(noCLI)")
    // The cross-binary resume guard: the session's binary, the row's binary, the current verified pins.
    let resume = ClaudeCLI.resumeRefusalReason(sessionBinary: pinPrimary, rowBinary: pinSecondary, current: pinPinned)
    try check(resume == "dispatch refused: the session was made by binary 2.1.290 (primary) and the dispatched row is binary 2.1.325 (secondary); " +
              "a session is never resumed across binaries (verified primary 2.1.290, secondaries 2.1.325)",
              "S6-L48: the cross-binary resume refusal names the session's binary, the row's binary and the verified pins: \(resume)")
    let lookup = ClaudeCLI.Binary(path: "/owner/claude", version: "2.1.300", sha256: "", primary: false, lookup: true)
    let lookupResume = ClaudeCLI.resumeRefusalReason(sessionBinary: lookup, rowBinary: nil, current: pinPinned)
    try check(lookupResume.contains("made by binary 2.1.300 (base lookup) and the dispatched row is binary none;"),
              "S6-L48: a base-lookup session and a row without a binary are named as such: \(lookupResume)")
    // S6-L37's own line is unchanged (a row was read).
    try check(ClaudeCLI.dispatchRefusalReason(rowBinary: pinSecondary, current: ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [],
                diagnostics: [], pinsConfigured: true)) ==
              "dispatch refused: the row's binary 2.1.325 (secondary) is not in the current verification (verified primary 2.1.290, secondaries none)",
              "S6-L37: the row-binary refusal keeps its line")

    // A check fails when either refusal writes nothing: every pin guard of the Claude dispatch branch refuses through
    // `claudeDispatchRefusal`, which writes the line before it returns the refusal (the host self-test runs it).
    let main = try String(contentsOf: pinRoot.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    let branch = main.components(separatedBy: "let entryPins = ClaudeCLIHost.resolution()").dropFirst().first?
        .components(separatedBy: "ClaudeCLIHost.recordSession(activeSessionID").first ?? ""
    let guards = [
        "guard ClaudeCLIHost.executable(for: entryPins) != nil else {\n            throw claudeDispatchRefusal(ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: entryPins, rowRead: false))",
        "throw claudeDispatchRefusal(ClaudeCLI.resumeRefusalReason(sessionBinary: ClaudeCLIHost.sessionBinary(previousSessionID),\n" +
            "                                                                      rowBinary: nativeModel.binary, current: currentPins))",
        "throw claudeDispatchRefusal(ClaudeCLI.dispatchRefusalReason(rowBinary: nativeModel.binary, current: currentPins))",
        // Fix round 3b (S6-L59): the inventory guard (the dispatched model has no row) writes its line too.
        "throw claudeDispatchRefusal(ClaudeCLI.inventoryRefusalReason(model: model ?? \"(no model)\", effort: effort,\n" +
            "                current: ClaudeCLIHost.readableResolution() ?? ClaudeCLIHost.resolution()))"]
    for text in guards {
        try check(branch.components(separatedBy: text).count == 2, "S6-L48: the Claude dispatch branch refuses with a reason line: \(text.prefix(90))…")
    }
    // S6-L59: no refusal of the branch is left without a reason line (before it the inventory's own had none).
    try check(branch.components(separatedBy: "throw claudeDispatchRefusal(").count == 5 &&
              branch.components(separatedBy: "throw OS1Error.backendBlocked(.capabilityUnavailable)").count == 1 &&
              branch.range(of: "let currentPins = ClaudeCLIHost.resolution()").map { at in
                  branch.range(of: "ClaudeCLI.resumeRefusalReason(").map { at.lowerBound < $0.lowerBound } ?? false } == true,
              "S6-L48: no pin guard of the branch refuses without the line, and the resume guard reads the pins it names")
    let helper = main.components(separatedBy: "func claudeDispatchRefusal(_ reason: String,").dropFirst().first?
        .components(separatedBy: "\n}\n").first ?? ""
    try check(helper.range(of: #"write("os1 claude-cli: " + reason + "\n")"#).map { written in
                  helper.range(of: "return OS1Error.backendBlocked(.capabilityUnavailable)").map { written.lowerBound < $0.lowerBound } ?? false } == true &&
              helper.contains("write: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }"),
              "S6-L48: the refusal helper writes its one line to stderr before it returns the refusal")
}

// MARK: S6-L50 — a reader of the published resolution can always get one

private func runFix3PublishedOrStart(check: (Bool, String) throws -> Void) throws {
    let pins = pinData([pinPrimary, pinSecondary])
    // A fresh process: nothing published, no measurement running. The reader gets nothing for this round and starts
    // one detached resolution; it never measures by itself.
    let gate = ClaudePinVerifier.Gate()
    var starts = 0, measures = 0
    func resolve(_ io: ClaudePinVerifier.IO = pinIO()) -> ClaudeCLI.Resolution {
        gate.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { data, start in
            measures += 1
            let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: pinDirectory, state: .init(), now: start, io: io)
            return (result.resolution, result.validUntil, !result.partial)
        })
    }
    func read() -> ClaudeCLI.Resolution? { gate.publishedOrStart(read: { ("stamp", pins) }, now: pinT0, start: { starts += 1 }) }
    let first = read()
    try check(first == nil && starts == 1 && measures == 0,
              "S6-L50: with nothing published the reader skips the round and starts one resolution, measuring nothing itself " +
              "(\(starts) starts, \(measures) measurements)")
    // Single flight: while that resolution has not returned, another round starts no second one.
    let again = read()
    try check(again == nil && starts == 1, "S6-L50: a second round while the resolution runs starts no second one (\(starts) starts)")
    // The detached resolution measures and publishes; the next round reads it: verified pins within two rounds.
    let resolved = resolve()
    gate.detachedFinished()
    let second = read()
    try check(resolved == pinPinned && second == pinPinned && starts == 1 && measures == 1,
              "S6-L50: the next round reads the published resolution: a fresh process with verified pins has Claude within two rounds")
    // The plain published read (fix round 2) still starts nothing.
    let quiet = ClaudePinVerifier.Gate()
    try check(quiet.published(read: { ("stamp", pins) }, now: pinT0) == nil, "S6-L29: the plain published read returns nil and starts nothing")

    // A detached resolution whose measurement was aborted publishes nothing (S6-L23); once it has returned, the next
    // round starts another one.
    let retry = ClaudePinVerifier.Gate()
    var retryStarts = 0
    func retryRead() -> ClaudeCLI.Resolution? { retry.publishedOrStart(read: { ("stamp", pins) }, now: pinT0, start: { retryStarts += 1 }) }
    _ = retryRead()
    let aborted = retry.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { data, start in
        let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: pinDirectory, state: .init(), now: start,
                                               io: pinIO(version: { _ in .aborted }))
        return (result.resolution, result.validUntil, !result.partial)
    })
    let beforeFinish = retryRead()
    retry.detachedFinished()
    let afterFinish = retryRead()
    try check(aborted == ClaudePinVerifier.inProgress && beforeFinish == nil && afterFinish == nil && retryStarts == 2,
              "S6-L50: after an aborted detached resolution has returned, the next round starts another (\(retryStarts) starts)")

    // While another caller measures, the reader returns at once (never waits) and starts nothing.
    let busy = ClaudePinVerifier.Gate()
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread {
        _ = busy.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { _, _ in
            started.signal(); release.wait(); return (pinPinned, nil, true) })
        done.signal()
    }.start()
    started.wait()
    var busyStarts = 0
    let before = Date()
    let during = busy.publishedOrStart(read: { ("stamp", pins) }, now: pinT0, start: { busyStarts += 1 })
    let waited = Date().timeIntervalSince(before)
    release.signal(); done.wait()
    try check(during == nil && busyStarts == 0 && waited < 0.5,
              "S6-L50: during another caller's measurement the reader returns nil at once and starts nothing (\(waited) s, \(busyStarts) starts)")
    try check(busy.publishedOrStart(read: { ("stamp", pins) }, now: pinT0, start: { busyStarts += 1 }) == pinPinned && busyStarts == 0,
              "S6-L50: and reads that caller's published resolution on the next round")
    // A published resolution of other files, or one past a pin's retry time, is not read: a new resolution starts.
    var staleStarts = 0
    try check(busy.publishedOrStart(read: { ("other-stamp", pins) }, now: pinT0, start: { staleStarts += 1 }) == nil && staleStarts == 1,
              "S6-L50: a resolution of other files is not read; one resolution of the current files starts")
}

// MARK: S6-L51 — an abort is per pin, and only a real abort counts as one

private func runFix3PerPinAbort(check: (Bool, String) throws -> Void) throws {
    let pins = pinData([pinPrimary, pinSecondary])
    let pendingLine = "claude pin 2.1.325: " + ClaudeCLI.pinPendingNote
    // Only the secondary's own run aborts: the primary's rows stay, nothing is recorded for the secondary.
    for (label, io) in [("codesign", pinIO(signature: { $0 == pinSecondary.path ? .aborted : .done(true) })),
                        ("--version", pinIO(version: { $0 == pinSecondary.path ? .aborted : .done(pinDisk[$0]?.version) }))] {
        let measured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0, io: io)
        try check(measured.resolution.primary == pinPrimary && measured.resolution.secondaries.isEmpty && !measured.aborted &&
                  !measured.resolution.unavailable && ClaudeCLI.inventoryPlan(measured.resolution) == .pinned(primary: pinPrimary, secondaries: []),
                  "S6-L51: an aborted secondary \(label) run leaves the verified primary: the caller's resolution is not 'in progress' " +
                  "(\(measured.resolution.diagnostics))")
        try check(measured.state.verified[pinPrimary.path] != nil && measured.state.verified[pinSecondary.path] == nil &&
                  measured.state.failed.isEmpty && measured.validUntil == nil,
                  "S6-L51: an aborted secondary \(label) run records nothing for the secondary: no failure, no backoff " +
                  "(\(measured.state.failed.keys.sorted()))")
        let doctor = ClaudeCLI.doctorLine(measured.resolution, status: nil)
        try check(measured.partial && measured.resolution.diagnostics == [pendingLine] && ClaudeCLI.pendingPinDiagnostic(pendingLine) &&
                  ClaudeCLI.repair(measured.resolution) == nil && !doctor.contains("repair") && !doctor.contains("not verified") &&
                  doctor.hasPrefix("Claude CLI: pinned 2.1.290 (primary) — " + pendingLine),
                  "S6-L51: the secondary carries the pending note, never a failed-pin reason or a repair: \(doctor)")
    }
    // A secondary with a verified entry keeps it through an abort of its re-measurement (its file was touched).
    var touched = ClaudePinVerifier.State()
    touched.verified[pinSecondary.path] = .init(stamp: "s325-old", sha256: pinSecondary.sha256, version: "2.1.325")
    let kept = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: touched, now: pinT0,
                                         io: pinIO(version: { $0 == pinSecondary.path ? .aborted : .done(pinDisk[$0]?.version) }))
    try check(kept.state.verified[pinSecondary.path] == touched.verified[pinSecondary.path] && kept.state.failed.isEmpty && kept.partial,
              "S6-L51: an aborted re-measurement keeps the secondary's verified entry and records nothing")
    // Such a measurement is this caller's only: it is not published, and the next caller measures the secondary again.
    let gate = ClaudePinVerifier.Gate()
    var aborting = true, measures = 0, state = ClaudePinVerifier.State()
    func resolve() -> ClaudeCLI.Resolution {
        gate.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { data, start in
            measures += 1
            let abort = aborting
            let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: pinDirectory, state: state, now: start,
                io: pinIO(version: { abort && $0 == pinSecondary.path ? .aborted : .done(pinDisk[$0]?.version) }))
            state = result.state
            return (result.resolution, result.validUntil, !result.partial)
        })
    }
    let first = resolve()
    // Fix round 3b (S6-L57): a published reader reads that partial measurement (its verified primary counts);
    // a resolving caller never reuses it (the two checks below).
    let partialRead = gate.published(read: { ("stamp", pins) }, now: pinT0)
    aborting = false
    let second = resolve(), third = resolve()
    try check(first.primary == pinPrimary && first.secondaries.isEmpty && first.diagnostics == [pendingLine] && partialRead == first,
              "S6-L51: the caller of a measurement with an aborted secondary gets the primary and the pending note " +
              "(S6-L57: a published reader reads the same)")
    try check(second == pinPinned && third == pinPinned && measures == 2,
              "S6-L51: the next caller measures the secondary again and gets both pins; that result is published (\(measures) measurements)")

    // The resolution is "in progress" only when the primary's own run aborted; the secondary's result is kept.
    let primaryAborted = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
        io: pinIO(version: { $0 == pinPrimary.path ? .aborted : .done(pinDisk[$0]?.version) }))
    try check(primaryAborted.resolution == ClaudePinVerifier.inProgress && primaryAborted.aborted && primaryAborted.partial &&
              primaryAborted.state.verified[pinSecondary.path] != nil && primaryAborted.state.verified[pinPrimary.path] == nil &&
              primaryAborted.state.failed.isEmpty,
              "S6-L51: an aborted primary run is 'verification in progress' (S6-L23); the secondary's own result is recorded")

    // Only a real abort counts as one. Release 8a G (review J-K-cross-3, edited): the host's codesign verdict
    // (ClaudeCLIHost.signatureCheck), not the 6ff1ab71 rule.
    func run(_ end: ClaudePinVerifier.RunEnd) -> ClaudePinVerifier.Run<Bool> { ClaudePinVerifier.signatureVerdict(end: end, verified: false, timeout: 60) }
    let crashes: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP, SIGFPE, SIGSYS], outside: [Int32] = [SIGKILL, SIGTERM, SIGINT, SIGHUP, SIGQUIT]
    try check(crashes.allSatisfy { !ClaudePinVerifier.aborted(.signaled($0)) } && outside.allSatisfy { ClaudePinVerifier.aborted(.signaled($0)) } &&
              ClaudePinVerifier.abortSignals == Set(outside) && !ClaudePinVerifier.aborted(.signaled(SIGUSR1)),
              "S6-L51: a crash signal is a negative result; SIGKILL, SIGTERM, SIGINT, SIGHUP and SIGQUIT are aborts")
    try check(ClaudePinVerifier.aborted(.stopped) && !ClaudePinVerifier.aborted(.exited) &&
              ClaudePinVerifier.aborted(.notStarted(pinnedFile: false)) && !ClaudePinVerifier.aborted(.notStarted(pinnedFile: true)),
              "S6-L51: OS-1's own stop and a run that never started for another reason are aborts; an exit and a missing or " +
              "non-executable pinned file are results")
    // A crash signal is recorded as a failure, with the usual backoff.
    for crash in crashes {
        let measured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
            io: pinIO(signature: { $0 == pinSecondary.path ? run(.signaled(crash)) : .done(true) }))
        let failure = measured.state.failed[pinSecondary.path]
        try check(failure?.reason == "signature or Team ID not verified" && failure?.failures == 1 &&
                  failure?.retryAt == pinT0.addingTimeInterval(60) && !measured.partial && measured.validUntil == pinT0.addingTimeInterval(60) &&
                  measured.resolution.primary == pinPrimary &&
                  measured.resolution.diagnostics == ["claude pin 2.1.325: signature or Team ID not verified"] &&
                  ClaudeCLI.repair(measured.resolution) == ClaudeCLI.pinRepair,
                  "S6-L51: a run that died by signal \(crash) is recorded as the pin's failure with its backoff, and names the repair " +
                  "(\(String(describing: failure)))")
    }
    // A spawn failure (the run never started, not because of the pinned file), SIGKILL and OS-1's own timeout are
    // interruptions (release 8a G, review J-K-cross-3): below the bound the pin is pending, nothing failed, streak 1.
    // A deliberate stop (SIGTERM, a cancellation) records nothing and starts no streak.
    for (label, end) in [("a spawn failure", ClaudePinVerifier.RunEnd.notStarted(pinnedFile: false)), ("SIGKILL", .signaled(SIGKILL)),
                         ("OS-1's own timeout", .stopped)] {
        let measured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
            io: pinIO(signature: { $0 == pinSecondary.path ? run(end) : .done(true) }))
        try check(measured.state.failed.isEmpty && measured.state.verified[pinSecondary.path] == nil && measured.partial &&
                  measured.resolution.diagnostics == [pendingLine] && measured.state.interrupted?[pinSecondary.path]?.count == 1,
                  "S6-L51/8a G: \(label) is an interruption: below the bound the pin is pending, nothing failed, streak 1 " +
                  "(\(measured.state.failed.keys.sorted()), \(String(describing: measured.state.interrupted)))")
    }
    for (label, end) in [("SIGTERM", ClaudePinVerifier.RunEnd.signaled(SIGTERM)), ("a cancellation", .cancelled)] {
        let measured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
            io: pinIO(signature: { $0 == pinSecondary.path ? run(end) : .done(true) }))
        try check(run(end) == .aborted && measured.state.failed.isEmpty && measured.partial && measured.state.interrupted == nil &&
                  measured.resolution.diagnostics == [pendingLine],
                  "S6-L51/8a G: \(label) is a deliberate stop: it records nothing and starts no streak")
    }
    // A pinned file that is missing or not executable is its own negative result (the `--version` run).
    // Fix round 3b (S6-L58): with its own diagnostic (the host's verdict, `versionVerdict`).
    let notExecutable = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
        io: pinIO(version: { $0 == pinSecondary.path
            ? ClaudePinVerifier.versionVerdict(versionHomeUsable: true, end: .notStarted(pinnedFile: true), version: nil)
            : .done(pinDisk[$0]?.version) }))
    try check(notExecutable.state.failed[pinSecondary.path]?.reason == ClaudePinVerifier.unrunnableFileReason(nil) && !notExecutable.partial,
              "S6-L51: a pinned file that cannot be run is recorded as that pin's failure, never as an abort")

    // For this caller the secondary's models are absent with the pending note, never the failed-pin sentence (M-1).
    var named = pinInput("claude-haiku-5-5로 돌려. 안녕이라고만 답해줘.", preference: "auto")
    named.claudePinsUnverified = nil
    named.auth = ["codex": .subscription, "claude": .subscription]
    named.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["high"])]
    named.claudeSecondaryPinsUnverified = pendingLine
    named.claudeSecondaryPinsPending = true
    var secondary: String?
    do { _ = try PB.build(named) } catch PB.Failure.claudeSecondaryPinUnverified(let model) { secondary = model } catch {}
    let pendingSentence = PB.claudeSecondaryPinMessage(named, model: "claude-haiku-5-5", outputLanguage: "auto")
    try check(secondary == "claude-haiku-5-5" && pendingSentence.contains(pendingLine) && pendingSentence.contains("claude-haiku-5-5") &&
              pendingSentence.contains("아직 검증하는 중") && !pendingSentence.contains("검증되지 않았어") && !pendingSentence.contains("복구") &&
              !pendingSentence.contains("os1 doctor"),
              "S6-L51: a named model only a pending secondary serves is refused as still being verified, never as a failed pin: \(pendingSentence)")
    named.claudeSecondaryPinsPending = false
    named.claudeSecondaryPinsUnverified = "claude pin 2.1.325: version not verified"
    let failedSentence = PB.claudeSecondaryPinMessage(named, model: "claude-haiku-5-5", outputLanguage: "auto")
    try check(failedSentence.contains("검증되지 않았어") && failedSentence.contains("os1 doctor") && !failedSentence.contains("아직 검증하는 중"),
              "S6-L33 (M-1): a failed secondary keeps its sentence and the repair pointer: \(failedSentence)")
}

// MARK: S6-L52 — a pending verification is never shown as a failed pin

private func runFix3PendingReason(check: (Bool, String) throws -> Void) throws {
    // While the pins are only pending, Claude profiles are excluded as claude_pins_verifying; failed pins keep theirs.
    for (pending, reason) in [(true, "claude_pins_verifying"), (false, "claude_pins_unverified")] {
        let output = try PB.build(pinInput("이 함수를 리팩터링해 줘", preference: "auto", pending: pending))
        let claude = output.exclusions.filter { $0.provider == "claude" }
        try check(!output.candidates.isEmpty && !claude.isEmpty && claude.allSatisfy { $0.reason == reason },
                  "S6-L52: \(pending ? "a pending verification" : "failed pins"): every Claude exclusion is \(reason): \(Set(claude.map(\.reason)))")
        let data = try PB.catalogData(output, taskID: "task-fix3-pins", requestSHA256: PC.digest(Data("이 함수를 리팩터링해 줘".utf8)))
        try check((try? PC.decodeCatalog(data)) != nil, "S6-L52: the contract admits a catalog excluding Claude as \(reason)")
    }
    try check(PC.Exclusion.reasons.contains("claude_pins_verifying") && PC.Exclusion.reasons.contains("claude_pins_unverified") &&
              !PC.Exclusion.informational.contains("claude_pins_verifying"),
              "S6-L52: both reasons are exclusion reasons of the contract (neither is informational)")

    // The hold text (the App's headline and the CLI summary show it): still being verified, checked again on the next
    // build, no repair; Codex's own reason is still stated.
    let verifying = ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero,claude_pins_verifying") ?? ""
    try check((verifying.contains("still being verified") || verifying.contains("아직 검증하는 중")) &&
              (verifying.contains("checked again on the next build") || verifying.contains("다음 빌드에서 다시 확인")),
              "S6-L52: a hold that includes claude_pins_verifying says the pinned CLI is still being verified and is retried: \(verifying)")
    try check(!verifying.contains(ClaudeCLI.pinRepairShort) && !verifying.contains(ClaudeCLI.pinRepairShortKorean) &&
              !verifying.contains("repair") && !verifying.contains("복구") && !verifying.contains("not verified") && !verifying.contains("검증될 때까지"),
              "S6-L52: it names no repair and never says the pins did not verify: \(verifying)")
    try check(verifying.contains("quota_zero") && !verifying.contains("used up") && !verifying.contains("소진") &&
              !verifying.lowercased().contains("sign in") && !verifying.contains("로그인"),
              "S6-L52: Codex's own reason is still stated; never 'usage used up' or a sign-in: \(verifying)")
    let failed = ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero,claude_pins_unverified") ?? ""
    let both = ClaudeCLI.pinsHoldText("no_routable_candidate:claude_pins_unverified,claude_pins_verifying,quota_zero") ?? ""
    try check((failed.contains(ClaudeCLI.pinRepairShort) || failed.contains(ClaudeCLI.pinRepairShortKorean)) && failed != verifying &&
              (both.contains(ClaudeCLI.pinRepairShort) || both.contains(ClaudeCLI.pinRepairShortKorean)) &&
              !both.contains("claude_pins_verifying") && both.contains("quota_zero"),
              "S6-L52: failed pins keep their hold text with the repair (also beside a pending account's reason)")
    try check(ClaudeCLI.pinsHoldText("no_routable_candidate:claude_pins_verifying")?.contains("quota_zero") == false &&
              ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero") == nil && ClaudeCLI.pinsHoldText("catalog_failed") == nil,
              "S6-L52: no other exclusion is invented, and other holds keep their own text")
    // The CLI summary (`os1 run`, RCCRuntimeContract.runSummaryLines).
    let object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64), "state": "held",
        "revision": 3, "children": [Any](), "result": NSNull(), "error": "no_routable_candidate:quota_zero,claude_pins_verifying"]
    let lines = PC.runSummaryLines(try PC.decodeSnapshot(JSONSerialization.data(withJSONObject: object)))
    try check(lines.contains(verifying) && lines.last == "Preserved state: no_routable_candidate:quota_zero,claude_pins_verifying" &&
              lines.firstIndex(of: verifying).map { $0 < lines.count - 1 } == true,
              "S6-L52: os1 run prints the still-being-verified text of such a hold before 'Preserved state:': \(lines)")

    // Through the real Core: the empty catalog of a pending verification beside an exhausted Codex holds with both reasons.
    var exhausted = pinInput("이 함수를 리팩터링해 줘", preference: "auto", pending: true)
    exhausted.codexQuota = .init(accountID: "acct-codex", observedAt: exhausted.now.addingTimeInterval(-5), source: .codexNative,
                                 windows: [.init(bucket: "primary", usedPercent: 100, resetsAt: exhausted.now.addingTimeInterval(3600))])
    exhausted.routingLaw = nil
    let host = try pinHostBytes(exhausted)
    let run = try pinRun(exhausted, host.data)
    try check(host.refusal == nil && run.state == "held" && run.error == "no_routable_candidate:claude_pins_verifying,quota_zero" &&
              ClaudeCLI.pinsHoldText(run.error) == ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero,claude_pins_verifying"),
              "S6-L52: Core holds the empty catalog naming claude_pins_verifying beside Codex's own reason (\(run.summary))")
}

// MARK: S6-L53 — the usage probe reads what it runs inside its fetch lock

private func runFix3UsageProbe(check: (Bool, String) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix3-usage-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let store = directory.appendingPathComponent("claude-quota.json"), lock = directory.appendingPathComponent("claude-quota.lock")
    // (Whole seconds: the stored observation is compared after a round trip through its file.)
    let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    let snapshot = BackendHealth.QuotaSnapshot(accountID: pinAccountA, observedAt: now, source: .claudeNative, windows: [
        .init(bucket: "session", usedPercent: 9, resetsAt: now.addingTimeInterval(3 * 3600))])
    // The probe runs inside the fetch lock: there it reads what it may run. Nothing to read then (the published
    // resolution was replaced while the caller waited for the lock): no probe, and no recorded attempt.
    var order: [String] = []
    let skipped = ClaudeQuotaStore.observe(accountID: pinAccountA, storeURL: store, lockURL: lock, now: { now }) {
        // The fetch lock is held here: a second holder cannot take it.
        order.append(ClaudeQuotaStore.withExclusiveLock(lock, wait: 0) { true } == nil ? "probe inside the lock" : "probe outside the lock")
        return nil
    }
    try check(order == ["probe inside the lock"], "S6-L53: the usage probe decides what it runs inside the quota fetch lock (\(order))")
    try check(!skipped.probed && skipped.probe == nil && skipped.snapshot == nil && ClaudeQuotaStore.load(from: store) == nil,
              "S6-L53: a probe with nothing to run records no attempt (no store is written)")
    // So the next round still probes at once (a recorded attempt would have spaced it out by 125 s).
    var probes = 0
    let fetched = ClaudeQuotaStore.observe(accountID: pinAccountA, storeURL: store, lockURL: lock, now: { now.addingTimeInterval(1) }) {
        probes += 1; return (.ok, snapshot)
    }
    try check(probes == 1 && fetched.probed && fetched.snapshot == snapshot,
              "S6-L53: the next round probes at once (\(probes) probes)")
    // And a recorded attempt does space the next one out (the rule the skipped round must not trigger).
    let spaced = ClaudeQuotaStore.observe(accountID: pinAccountA, storeURL: store, lockURL: lock, now: { now.addingTimeInterval(2) }) {
        probes += 1; return (.ok, snapshot)
    }
    try check(probes == 1 && !spaced.probed && spaced.snapshot == snapshot, "S6-L53: a recorded attempt keeps its spacing (\(probes) probes)")
}

// MARK: S6-L57 — a partial measurement still serves its verified pins

private func runFix3bPartialMeasurements(check: (Bool, String) throws -> Void) throws {
    let pins = pinData([pinPrimary, pinSecondary])
    let pendingLine = "claude pin 2.1.325: " + ClaudeCLI.pinPendingNote
    let partial = ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [], diagnostics: [pendingLine], pinsConfigured: true)
    /// A gate whose secondary `--version` run aborts while `aborting` is true (the real verifier on the fake disk).
    final class Fixture {
        let gate = ClaudePinVerifier.Gate()
        var aborting = true, primaryAborts = false, secondaryFails = false
        var measures = 0, secondaryRuns = 0, primaryRuns = 0, starts = 0
        var state = ClaudePinVerifier.State()
        let pins: Data
        init(_ pins: Data) { self.pins = pins }
        func resolve(stamp: String = "stamp", at now: Date = pinT0) -> ClaudeCLI.Resolution {
            gate.resolution(read: { (stamp, pins) }, clock: { now }, outcome: { [self] data, start in
                measures += 1
                let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: pinDirectory, state: state, now: start,
                    io: pinIO(version: { [self] path in
                        if path == pinSecondary.path {
                            secondaryRuns += 1
                            return aborting ? .aborted : .done(secondaryFails ? nil : pinDisk[path]?.version)
                        }
                        primaryRuns += 1
                        return primaryAborts ? .aborted : .done(pinDisk[path]?.version)
                    }))
                state = result.state
                return (result.resolution, result.validUntil, !result.partial)
            })
        }
        func read(stamp: String = "stamp", at now: Date = pinT0) -> ClaudeCLI.Resolution? {
            gate.publishedOrStart(read: { (stamp, pins) }, now: now, start: { [self] in starts += 1 })
        }
        func plain(stamp: String = "stamp", at now: Date = pinT0) -> ClaudeCLI.Resolution? {
            gate.published(read: { (stamp, pins) }, now: now)
        }
    }

    // The heartbeat's reader: nothing to read in the first round (it starts the one detached resolution); that
    // resolution's secondary run aborts; the next round reads the verified primary. Claude within two rounds.
    let agent = Fixture(pins)
    let firstRound = agent.read()
    let detached = agent.resolve()
    agent.gate.detachedFinished()
    let secondRound = agent.read(), thirdRound = agent.read()
    try check(firstRound == nil && detached == partial && secondRound == partial && thirdRound == partial && agent.starts == 1 &&
              agent.measures == 1,
              "S6-L57: with only the secondary aborted a published reader reads the verified primary from the next round on, " +
              "and starts no further resolution (\(agent.starts) starts, \(agent.measures) measurements)")
    try check(agent.plain() == partial && ClaudeCLI.probeExecutable(partial, baseLookup: { "/never/base-lookup" }) == pinPrimary.path,
              "S6-L57: the plain published read (the usage probe) reads the partial measurement too: its verified primary counts")

    // A resolving caller never reuses the partial measurement: it measures the aborted secondary again, and only
    // that pin (the primary's verified entry is reused: no second hash, signature or --version of it).
    let resolvedAgain = agent.resolve()
    try check(resolvedAgain == partial && agent.measures == 2 && agent.secondaryRuns == 2 && agent.primaryRuns == 1,
              "S6-L57: a later resolving call measures the aborted secondary again, and never the verified primary " +
              "(\(agent.measures) measurements, \(agent.secondaryRuns) secondary runs, \(agent.primaryRuns) primary runs)")
    // Once the secondary's run answers, the whole measurement is published and replaces the partial one for everyone.
    agent.aborting = false
    let whole = agent.resolve(), reused = agent.resolve()
    try check(whole == pinPinned && reused == pinPinned && agent.measures == 3 && agent.read() == pinPinned && agent.plain() == pinPinned,
              "S6-L57: the next whole measurement is published and read in the partial one's place (\(agent.measures) measurements)")
    // A whole measurement replaces the partial one for good. Here the secondary's next run answers, negatively: the
    // whole measurement is published with that pin's retry time. Past it nothing is read (the older partial
    // measurement, which had no retry time, must not come back) and the reader starts one resolution.
    let replaced = Fixture(pins)
    let before = replaced.resolve()
    replaced.aborting = false; replaced.secondaryFails = true
    let failed = replaced.resolve()
    try check(before == partial && failed.primary == pinPrimary && failed.secondaries.isEmpty && failed != partial &&
              !failed.diagnostics.contains(pendingLine) && replaced.plain(at: pinT0.addingTimeInterval(59)) == failed &&
              replaced.plain(at: pinT0.addingTimeInterval(60)) == nil && replaced.read(at: pinT0.addingTimeInterval(60)) == nil &&
              replaced.starts == 1 && replaced.measures == 2,
              "S6-L57: a whole measurement replaces the partial one: past its pin's retry time the older partial measurement " +
              "is not read again, and one resolution starts (\(failed.diagnostics), \(replaced.starts) starts)")

    // The partial measurement is read by the same rules as a published one: only for the current files...
    let rules = Fixture(pins)
    _ = rules.resolve()
    try check(rules.plain(stamp: "other-stamp") == nil && rules.read(stamp: "other-stamp") == nil && rules.starts == 1,
              "S6-L57: a partial measurement of other files is not read; one resolution of the current files starts")
    // ...and never while a measurement runs (the reader skips that round, as before).
    let busy = Fixture(pins)
    _ = busy.resolve()
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread {
        _ = busy.gate.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { _, _ in
            started.signal(); release.wait(); return (partial, nil, false) })
        done.signal()
    }.start()
    started.wait()
    let during = busy.plain(), duringStart = busy.read()
    release.signal(); done.wait()
    try check(during == nil && duringStart == nil && busy.starts == 0 && busy.plain() == partial,
              "S6-L57: while a measurement runs a published reader reads nothing and starts nothing; afterwards it reads the partial one")

    // A partial measurement whose other pin is in its own backoff is read only until that pin's retry time.
    let backoff = Fixture(pins)
    var failedPrimaryDisk = ClaudePinVerifier.State()
    failedPrimaryDisk.failed[pinPrimary.path] = .init(stamp: "s290", failures: 1, retryAt: pinT0.addingTimeInterval(60), reason: "sha256 mismatch")
    backoff.state = failedPrimaryDisk
    let waiting = backoff.resolve()
    try check(waiting.unavailable && !waiting.verificationPending && backoff.plain(at: pinT0.addingTimeInterval(59)) == waiting &&
              backoff.plain(at: pinT0.addingTimeInterval(60)) == nil,
              "S6-L57: a partial measurement is not read past another pin's retry time (\(waiting.diagnostics))")
    // An older failure entry of the aborted pin itself (its retry time passed long ago) sets no retry time: the
    // measurement stays readable. (Before the fix its stale date made such a measurement unreadable at once.)
    let stale = Fixture(pins)
    var staleState = ClaudePinVerifier.State()
    staleState.failed[pinSecondary.path] = .init(stamp: "s325", failures: 2, retryAt: pinT0.addingTimeInterval(-3_600), reason: "version not verified")
    stale.state = staleState
    let staleMeasured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: pinDirectory, state: staleState, now: pinT0,
        io: pinIO(version: { $0 == pinSecondary.path ? .aborted : .done(pinDisk[$0]?.version) }))
    let staleResolved = stale.resolve()
    try check(staleMeasured.partial && staleMeasured.validUntil == nil && staleMeasured.state.failed[pinSecondary.path] == staleState.failed[pinSecondary.path] &&
              staleResolved == partial && stale.plain() == partial,
              "S6-L57: an aborted pin's older failure entry sets no retry time for the partial measurement " +
              "(\(String(describing: staleMeasured.validUntil)))")

    // An aborted PRIMARY is still nobody's result (S6-L23): nothing is readable, and the next round starts again.
    let primary = Fixture(pins)
    primary.primaryAborts = true
    let inProgress = primary.resolve()
    try check(inProgress == ClaudePinVerifier.inProgress && primary.plain() == nil && primary.read() == nil && primary.starts == 1,
              "S6-L57: a measurement whose primary run was aborted is still read by no one")

    // The one-shot commands answer from the resolution they awaited: its verified primary is what a probe runs.
    try check(ClaudeCLI.probeExecutable(detached, baseLookup: { nil }) == pinPrimary.path &&
              ClaudeCLI.inventoryPlan(detached) == .pinned(primary: pinPrimary, secondaries: []) &&
              ClaudeCLI.probeExecutable(inProgress, baseLookup: { "/never/base-lookup" }) == nil,
              "S6-L57: an awaited partial resolution names its verified primary; an aborted primary names none (never the base lookup)")
}

// MARK: S6-L58 — a run that cannot start for a stable local cause is a negative result

private func runFix3bCannotStart(check: (Bool, String) throws -> Void) throws {
    let pins = pinData([pinPrimary, pinSecondary])
    let pendingLine = "claude pin 2.1.325: " + ClaudeCLI.pinPendingNote
    typealias V = ClaudePinVerifier
    func verdict(_ end: V.RunEnd, home: Bool = true, version: String? = nil) -> V.Run<String?> {
        V.versionVerdict(versionHomeUsable: home, end: end, version: version)
    }
    // The pinned file cannot be executed: each of the five errors is that pin's own negative result, with its name.
    let unrunnable: [(Int32, String)] = [(ENOENT, "ENOENT"), (EACCES, "EACCES"), (EPERM, "EPERM"), (ENOEXEC, "ENOEXEC"), (EBADARCH, "EBADARCH")]
    try check(V.unrunnableFileErrors == Set(unrunnable.map(\.0)) && unrunnable.allSatisfy { code, name in
                  verdict(.launchFailed(code)) == .failed("pinned file cannot be executed (\(name)); --version not run") },
              "S6-L58: a launch that failed with ENOENT, EACCES, EPERM, ENOEXEC or EBADARCH is the pin's own negative result")
    // A resource failure is still no result (nothing failed), and so is an errno that names neither class.
    // Release 8a G (edited): it is an interrupted run with its cause (counted toward the bound), no longer a bare abort.
    try check([(EAGAIN, "EAGAIN"), (ENOMEM, "ENOMEM"), (EMFILE, "EMFILE"), (ENFILE, "ENFILE"), (0, "errno 0"), (EIO, "errno \(EIO)")]
                  .allSatisfy { code, name in verdict(.launchFailed(code)) == .interrupted("--version could not be started (\(name))") } &&
              verdict(.notStarted(pinnedFile: false)) == .interrupted("--version could not be started (no capture files or handles)"),
              "S6-L58: a launch that failed for a resource (EAGAIN, ENOMEM, EMFILE, ENFILE), an unknown errno, or a run nothing " +
              "was told about (the capture directory or its handles) is no result (8a G: interrupted, with its cause)")
    // The version-home cannot be used: negative whatever else, and before any run.
    try check(verdict(.notStarted(pinnedFile: false), home: false) == .failed(V.versionHomeUnusableReason) &&
              verdict(.exited, home: false, version: "2.1.325") == .failed(V.versionHomeUnusableReason) &&
              V.versionHomeUnusableReason.hasPrefix("version-home cannot be used"),
              "S6-L58: an unusable version-home is the pin's own negative result")
    // Every other end keeps S6-L51: an exit or a crash signal is the answer itself; OS-1's stop or an outside signal is none.
    // Release 8a G (edited): OS-1's own time bound and SIGKILL are interrupted runs (counted); a cancellation and
    // the other outside signals are deliberate stops (aborted).
    try check(verdict(.exited, version: "2.1.325") == .done("2.1.325") && verdict(.exited) == .done(nil) &&
              verdict(.signaled(SIGSEGV)) == .done(nil) &&
              verdict(.stopped) == .interrupted("--version did not finish within 20 s (stopped by OS-1)") &&
              verdict(.signaled(SIGKILL)) == .interrupted("--version was killed (SIGKILL)") &&
              verdict(.cancelled) == .aborted && [SIGTERM, SIGINT, SIGHUP, SIGQUIT].allSatisfy { verdict(.signaled($0)) == .aborted },
              "S6-L58: an exit or a crash signal is still the answer; OS-1's own stop and an outside signal are still no result " +
              "(8a G: interrupted or a deliberate stop)")
    // For codesign (not the pinned file) a failed launch says nothing about the pinned file. Release 8a G (review
    // J-K-cross-3, edited): it is an interruption with its cause, counted toward the bound, whatever the errno.
    try check(unrunnable.allSatisfy { V.signatureVerdict(end: .launchFailed($0.0), verified: false, timeout: 60) ==
                                      .interrupted("codesign could not be started (\($0.1))") } &&
              V.signatureVerdict(end: .launchFailed(EAGAIN), verified: false, timeout: 60) == .interrupted("codesign could not be started (EAGAIN)"),
              "S6-L58/8a G: a failed launch of codesign itself is an interruption with its cause (counted toward the bound), whatever the errno")

    // The measurement records such a run as that pin's own failure: its own reason, the usual backoff, a repair.
    for (label, reason, run) in [
        ("a file that cannot be executed", V.unrunnableFileReason(ENOEXEC), verdict(.launchFailed(ENOEXEC))),
        ("an unusable version-home", V.versionHomeUnusableReason, verdict(.notStarted(pinnedFile: false), home: false))] {
        let measured = V.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
                                 io: pinIO(version: { $0 == pinSecondary.path ? run : .done(pinDisk[$0]?.version) }))
        let failure = measured.state.failed[pinSecondary.path]
        try check(failure?.reason == reason && failure?.failures == 1 && failure?.retryAt == pinT0.addingTimeInterval(60) &&
                  !measured.partial && measured.validUntil == pinT0.addingTimeInterval(60) && measured.resolution.primary == pinPrimary &&
                  measured.resolution.diagnostics == ["claude pin 2.1.325: " + reason] &&
                  ClaudeCLI.repair(measured.resolution) == ClaudeCLI.pinRepair && !measured.resolution.diagnostics.contains(pendingLine),
                  "S6-L58: \(label) is recorded as the pin's own failure with its diagnostic and backoff, never as pending " +
                  "(\(String(describing: failure)))")
        // The same file is skipped until its retry time and measured again after it (the usual backoff).
        var runs = 0
        func again(_ now: Date) -> V.Measurement {
            V.measure(pinsData: pins, pinsDirectory: pinDirectory, state: measured.state, now: now,
                      io: pinIO(version: { path in
                          if path == pinSecondary.path { runs += 1; return run }
                          return .done(pinDisk[path]?.version)
                      }))
        }
        let skipped = again(pinT0.addingTimeInterval(59)), retried = again(pinT0.addingTimeInterval(60))
        try check(runs == 1 && skipped.state == measured.state && retried.state.failed[pinSecondary.path]?.failures == 2 &&
                  retried.state.failed[pinSecondary.path]?.retryAt == pinT0.addingTimeInterval(60 + 120),
                  "S6-L58: \(label) is not measured again before its retry time, and doubles its backoff after it (\(runs) runs)")
    }
    // On the primary it is the pins' failure (Claude is not run), not "verification in progress".
    let primaryFailed = V.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
        io: pinIO(version: { $0 == pinPrimary.path ? verdict(.launchFailed(EBADARCH)) : .done(pinDisk[$0]?.version) }))
    try check(primaryFailed.resolution.unavailable && !primaryFailed.resolution.verificationPending && !primaryFailed.aborted &&
              primaryFailed.resolution.diagnostics.first == "claude pin 2.1.290: " + V.unrunnableFileReason(EBADARCH) &&
              ClaudeCLI.repair(primaryFailed.resolution) == ClaudeCLI.pinRepair,
              "S6-L58: a primary that cannot be executed is a failed pin with its repair, never a pending verification " +
              "(\(primaryFailed.resolution.diagnostics))")
    // A resource failure records nothing (as S6-L51): the pin is pending for this caller.
    let resource = V.measure(pinsData: pins, pinsDirectory: pinDirectory, state: .init(), now: pinT0,
        io: pinIO(version: { $0 == pinSecondary.path ? verdict(.launchFailed(EMFILE)) : .done(pinDisk[$0]?.version) }))
    try check(resource.partial && resource.state.failed.isEmpty && resource.resolution.diagnostics == [pendingLine],
              "S6-L58: a resource failure records nothing for the pin")

    // OS-1's version-home: a directory of this user is used; a file, a symlink or another owner's directory is not.
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix3b-version-home-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    func folder(_ name: String, _ make: (URL) throws -> Void) throws -> String {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try make(url.appendingPathComponent("version-home"))
        return url.path
    }
    let fresh = try folder("fresh") { _ in }
    let asFile = try folder("file") { try Data().write(to: $0) }
    let asLink = try folder("link") { try FileManager.default.createSymbolicLink(at: $0, withDestinationURL: base) }
    try check(V.versionHome(pinsDirectory: fresh) == fresh + "/version-home" && V.versionHome(pinsDirectory: asFile) == nil &&
              V.versionHome(pinsDirectory: asLink) == nil && V.versionHome(pinsDirectory: fresh, owner: getuid() &+ 1) == nil,
              "S6-L58: the version-home is used only as a real directory of this user (not a file, a symlink or another owner's)")
    var ran = 0
    let reported = V.reportedVersion("/pins/any", versionHome: V.versionHome(pinsDirectory: asFile)) { _, _, _ in ran += 1; return (0, Data("9.9.9".utf8)) }
    try check(reported == nil && ran == 0, "S6-L58: without a usable version-home no --version run happens (\(ran) runs)")

    // S6-L58 (V3-3): a published resolution is not read past a pin's retry time: nil, and one resolution starts.
    let gate = V.Gate()
    let failedSecondary = ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [],
        diagnostics: ["claude pin 2.1.325: " + V.unrunnableFileReason(ENOEXEC)], pinsConfigured: true)
    let retryAt = pinT0.addingTimeInterval(60)
    _ = gate.resolution(read: { ("stamp", pins) }, clock: { pinT0 }, outcome: { _, _ in (failedSecondary, retryAt, true) })
    var starts = 0
    func read(_ now: Date) -> ClaudeCLI.Resolution? { gate.publishedOrStart(read: { ("stamp", pins) }, now: now, start: { starts += 1 }) }
    let before = read(retryAt.addingTimeInterval(-1)), startsBefore = starts
    let after = read(retryAt), again = read(retryAt.addingTimeInterval(30))
    try check(before == failedSecondary && startsBefore == 0 && after == nil && again == nil && starts == 1 &&
              gate.published(read: { ("stamp", pins) }, now: retryAt) == nil,
              "S6-L58: publishedOrStart does not read a published resolution past a pin's retry time: nil, and one start " +
              "(\(starts) starts)")
}

// MARK: S6-L59 — the inventory guard's reason line

private func runFix3bHealthAndInventory(check: (Bool, String) throws -> Void) throws {
    let pendingLine = "claude pin 2.1.325: " + ClaudeCLI.pinPendingNote
    // The row's secondary binary dropped out of this run's verification: its run was aborted.
    let partial = ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [], diagnostics: [pendingLine], pinsConfigured: true)
    let line = ClaudeCLI.inventoryRefusalReason(model: "claude-opus-4-1", effort: "high", current: partial)
    try check(line == "dispatch refused: the dispatched model claude-opus-4-1@high has no row in the current inventory " +
              "(verified primary 2.1.290, secondaries none); pins: " + pendingLine,
              "S6-L59: the inventory guard's line names the dispatched model, the missing row, the verified pins and the pins' diagnostics: \(line)")
    // Every pin verified and the model still has no row: the verified binaries are named, and no pins text is added.
    let whole = ClaudeCLI.inventoryRefusalReason(model: "claude-haiku-5-5", effort: "low", current: pinPinned)
    try check(whole == "dispatch refused: the dispatched model claude-haiku-5-5@low has no row in the current inventory " +
              "(verified primary 2.1.290, secondaries 2.1.325)",
              "S6-L59: with every pin verified the line names both binaries and no diagnostic: \(whole)")
    // A failed secondary's own reason is named (at most four diagnostics); without a pins file there are none to name.
    let failed = ClaudeCLI.Resolution(primary: pinPrimary, secondaries: [],
        diagnostics: (1...6).map { "claude pin 2.1.32\($0): sha256 mismatch" }, pinsConfigured: true)
    let failedLine = ClaudeCLI.inventoryRefusalReason(model: "claude-opus-4-1", effort: "max", current: failed)
    let noPins = ClaudeCLI.inventoryRefusalReason(model: "claude-opus-4-1", effort: "max",
                                                  current: ClaudeCLI.Resolution(primary: nil, secondaries: [], diagnostics: []))
    try check(failedLine.hasSuffix("; pins: claude pin 2.1.321: sha256 mismatch; claude pin 2.1.322: sha256 mismatch; " +
                                   "claude pin 2.1.323: sha256 mismatch; claude pin 2.1.324: sha256 mismatch") &&
              noPins == "dispatch refused: the dispatched model claude-opus-4-1@max has no row in the current inventory " +
              "(verified primary none, secondaries none)",
              "S6-L59: the line carries at most four pin diagnostics, and none without pins: \(failedLine) / \(noPins)")
    // The line is one line, as every dispatch refusal's.
    try check(![line, whole, failedLine, noPins].contains(where: { $0.contains("\n") }) &&
              [line, whole, failedLine, noPins].allSatisfy { $0.hasPrefix("dispatch refused: ") },
              "S6-L59: the reason is one line that starts as every dispatch refusal")
}

// MARK: S6-L49 / S6-L50 / S6-L51 / S6-L53 / S6-L54 — the host wiring (each site starts processes: a source check)

private func runFix3PinHostSources(check: (Bool, String) throws -> Void) throws {
    let sources = pinRoot.appendingPathComponent("Sources/OS1")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let host = try source("ClaudeCLIHost.swift"), main = try source("main.swift"), availability = try source("ModelAvailability.swift")
    let accounts = try source("BackendAccountCommands.swift"), fleet = try source("Fleet.swift")
    func body(_ text: String, from start: String, to end: String) -> String {
        text.components(separatedBy: start).dropFirst().first?.components(separatedBy: end).first ?? ""
    }
    func count(_ text: String, _ needle: String) -> Int { text.components(separatedBy: needle).count - 1 }

    // S6-L49: one pin resolution per command or probe.
    let authProbe = body(availability, from: "static func claudeAuthProbe(workspace: String, resolution read: () -> ClaudeCLI.Resolution) -> ClaudeAuthProbe {",
                         to: "static func parsedClaudeAuth(")
    try check(count(authProbe, "read()") == 1 && authProbe.contains("ClaudeCLIHost.executable(for: resolution)") &&
              authProbe.contains("ClaudeCLI.unavailableDetail(resolution).map { .pinsUnverified($0) } ?? .missing") &&
              !authProbe.contains("ClaudeCLIHost.resolution()") && !authProbe.contains("primaryExecutable") && !authProbe.contains("pinsProblem"),
              "S6-L49: the sign-in probe reads the pins once and decides both the executable and the problem from that resolution")
    let setupProbe = body(accounts, from: "static func setupProbe(provider: String, home: URL, isDefault: Bool,", to: "static func probe(provider: String")
    try check(count(setupProbe, "claudeResolution()") == 1 && setupProbe.contains("resolution.map({ ClaudeCLIHost.executable(for: $0) })") &&
              setupProbe.contains("if let resolution, let problem = ClaudeCLI.unavailableDetail(resolution) {") &&
              // Release 8a F (PR2-11): the same resolution also says whether the verification is still running.
              setupProbe.contains("return BackendSetup.pinsUnverified(accountID: accountID, checkedAt: checkedAt, detail: problem,\n" +
                                  "                                                   pending: resolution.verificationPending)") &&
              !setupProbe.contains("primaryExecutable") && !setupProbe.contains("pinsProblem"),
              "S6-L49/S6-L54: the setup probe reads the pins once; its pinsUnverified branch answers from that resolution")
    let legacy = body(main, from: "func claudeUnavailableDescription(workspace: String,", to: "private func claudeActiveUnavailableDescription(")
    try check(count(legacy, "let resolution = read()") == 1 && count(legacy, "read()") == 1 &&
              legacy.contains("claudeOtherRunnableAccount(pinsProblem: ClaudeCLI.unavailableDetail(resolution))") &&
              legacy.contains("probe: { probe($0, resolution) }") &&
              legacy.contains("ModelAvailability.claudeAuthProbe(workspace: workspace, resolution: { resolution })"),
              "S6-L49: the legacy route reason reads the pins once and gives that resolution to the sign-in probe and the other-account check")
    let doctor = body(main, from: "func doctor(_ host: DoctorHost = .live, emit: (String) -> Void = { print($0) }) throws {", to: "\n}\n")
    try check(count(doctor, "host.claudeResolution()") == 1 && doctor.contains("host.backendStates(resolution)") &&
              doctor.contains("emit(host.claudeReport(resolution))") &&
              doctor.contains(#"(ClaudeCLI.repair(resolution) != nil ? " (os1 doctor: see the Claude CLI report above for the repair)" : "")"#),
              "S6-L49: doctor reads the pins once; its backend lines, its Claude report and its repair pointer use that resolution")
    let live = body(main, from: "static var live: DoctorHost { DoctorHost(", to: "\n}\n")
    try check(live.contains("return doctorBackendStates(resolution: resolution, accounts:") &&
              live.contains("isDefault: account.isDefault, claudeResolution: { resolution })") &&
              live.contains("return ClaudeCLIHost.doctorLine(resolution, labels: labels)") && count(live, "ClaudeCLIHost.resolution()") == 1,
              "S6-L49: the live doctor's backend lines and Claude report are given doctor's resolution")
    // Fix round 3b (S6-L59): the record is decided on the ONE resolution read after the observations: the
    // sign-in probe and the other-account check both get it (`backendHealthRecord`); the probe itself reads no pins.
    let health = body(main, from: "func probeBackendHealth(workspace: String, config: RuntimeConfig) -> BackendHealth {", to: "\n}\n")
    let record = body(main, from: "func backendHealthRecord(codex: ActiveCodexCatalog, workspace: String,", to: "\n}\n")
    try check(health.contains("let observed = claudeHealthObservations(.live(workspace: workspace, config: config))") &&
              health.contains("claudeQuota: observed.quota, pins: observed.pins))") &&
              !health.contains("ClaudeCLIHost.resolution()") && !health.contains("claudeOtherRunnableAccount(") &&
              !health.contains("observed.awaited") &&
              record.contains("receipts: receipts, authProbe: { authProbe($0, pins) },") &&
              record.contains("let other = otherAccount(ClaudeCLI.unavailableDetail(pins)) {") &&
              record.contains("ModelAvailability.claudeAuthProbe(workspace: workspace, resolution: { pins }) },") &&
              record.contains("otherAccount: (String?) -> String? = { claudeOtherRunnableAccount(pinsProblem: $0) }) -> BackendHealth {") &&
              !record.contains("ClaudeCLIHost.resolution()") && !record.contains("claudeOtherRunnableAccount()"),
              "S6-L49/S6-L59: the health record's sign-in probe and other-account check use the one resolution read after the observations")

    // S6-L50: the one-shot commands await the resolution before their Claude checks.
    // Fix round 3b: the usage probes are given that awaited resolution (S6-L57), and the pins are read once more
    // after the observations (S6-L59).
    let observations = body(main, from: "func claudeHealthObservations(_ probes: ClaudeHealthProbes)", to: "\n}\n")
    let order = ["let awaited = probes.resolvePins()", "let catalogs = probes.catalogs()", "let quota = probes.quota(awaited)",
                 "probes.refreshOther(awaited)", "return (awaited, catalogs, quota, probes.resolvePins())"]
        .compactMap { observations.range(of: $0)?.lowerBound }
    try check(order.count == 5 && order == order.sorted() && main.contains("resolvePins: { ClaudeCLIHost.resolution() },") &&
              main.contains("quota: { ModelAvailability.claudeQuotaObservation(workspace: workspace, awaited: $0) },") &&
              main.contains("refreshOther: { ModelAvailability.refreshStalestOtherClaudeAccount(workspace: workspace, awaited: $0) })") &&
              count(availability, "awaited.map { ClaudeCLIHost.publishedExecutable($0) } ?? ClaudeCLIHost.publishedExecutable()") == 2 &&
              availability.contains("return claudeQuotaObservation(workspace: workspace, account: active, awaited: awaited)") &&
              availability.contains("_ = claudeQuotaObservation(workspace: workspace, account: account, awaited: awaited)"),
              "S6-L50/S6-L57: a health probe resolves the pins before its Claude catalogs and gives that resolution to both usage readings")
    let heartbeat = body(fleet, from: "private func fleetHeartbeatClaudeExecutable(once: Bool, memory: FleetClaudeExecutableMemory,", to: "\n}\n")
    // Fix round 3b (S6-L57): the one-shot run answers from the resolution it awaited.
    try check(heartbeat.range(of: "if once { return memory.answer(ClaudeCLIHost.publishedExecutable(resolve())) }").map { once in
                  heartbeat.range(of: "return memory.answer(published())").map { once.lowerBound < $0.lowerBound } ?? false } == true &&
              heartbeat.contains("resolve: () -> ClaudeCLI.Resolution = { ClaudeCLIHost.resolution() },") &&
              fleet.contains("let node = try await sendFleetHeartbeat(client: client, key: key, role: role, once: once)") &&
              fleet.contains("let node = try await fleetHeartbeatNode(role: role, config: client.config, once: once)") &&
              fleet.contains("claudeExecutable: fleetHeartbeatClaudeExecutable(once: once, memory: fleetClaudeExecutableMemory))") &&
              count(fleet, "_ = try await sendFleetHeartbeat(client: client, key: SigningKey.loadOrCreate(), role: role)") == 1,
              "S6-L50: `fleet-agent --once` resolves the pins before its heartbeat's Claude check; the long-lived agent never waits")
    let published = body(host, from: "static func publishedResolution(home: URL", to: "enum PublishedExecutable")
    try check(published.contains("return published(gate: gate, read: { pinsRead(home: home) }, resolve: { _ = resolution(home: home) })") &&
              published.contains("gate.publishedOrStart(read: read, now: Date(), start: {") &&
              published.range(of: "resolve()\n                gate.detachedFinished()") != nil && !published.contains("gate.published(read:"),
              "S6-L50: the host's published read starts one detached resolution when there is none (and marks it finished)")

    // S6-L51: the host publishes only a whole measurement, and reports how each run ended.
    // Fix round 3b (S6-L58): the `--version` run's end is judged by `versionVerdict` (a launch that failed because
    // of the pinned file, or an unusable version-home, is that pin's own negative result), and a failed launch
    // tells its errno.
    try check(host.contains("return (result.resolution, result.validUntil, !result.partial)") &&
              count(host, "var end = ClaudePinVerifier.RunEnd.notStarted(pinnedFile: false)") == 2 &&
              !host.contains("isExecutableFile") &&
              // Release 8a G (edited): both runs' ends are judged by the verifier's verdicts, with their time bounds.
              count(host, "return ClaudePinVerifier.signatureVerdict(end: end, verified: output?.0 == 0, timeout: timeout)") == 1 &&
              !host.contains("ClaudePinVerifier.aborted(end)") &&
              host.contains("return ClaudePinVerifier.versionVerdict(versionHomeUsable: versionHome != nil, end: end, version: version, timeout: timeout)") &&
              host.contains("versionCheck(path, versionHome: ClaudePinVerifier.versionHome(pinsDirectory: pinsDirectory)) {") &&
              main.contains("runEnd?(.launchFailed(ClaudeCLIHost.launchErrno(error, executable: executable)))") &&
              count(main, "try launch()") == 3,
              "S6-L51/S6-L58: a measurement with an aborted pin is not published; codesign and --version report their run's end, " +
              "and a launch that failed tells its errno")
    try check(main.contains("input.claudeSecondaryPinsPending = pins.diagnostics.allSatisfy(ClaudeCLI.pendingPinDiagnostic)") &&
              main.contains(#"throw RCCCatalogRefusal(kind: input.claudeSecondaryPinsPending ? "claude_pins_verifying" : "claude_pins_unverified","#),
              "S6-L51: a named model only a pending secondary serves is refused as claude_pins_verifying")

    // S6-L53: the two orderings.
    let inventory = body(availability, from: "private static func probeClaudeModels(workspace: String, account: BackendAccount? = nil) throws", to: "switch ClaudeCLI.inventoryPlan(resolution) {")
    try check(inventory.range(of: "let resolution = ClaudeCLIHost.resolution()").map { resolved in
                  inventory.range(of: "let statusAccount = account?.id ?? BackendAccounts.active(").map { resolved.lowerBound < $0.lowerBound } ?? false } == true,
              "S6-L53: the inventory reads its status account after the pin resolution returns")
    let reread = "let current = ClaudeCLIHost.publishedExecutable()\n            guard current != .skip else { return nil }\n" +
        "            return probeClaudeQuota(workspace: workspace, accountID: "
    try check(count(availability, reread) == 2 && count(availability, "executable: current") == 2 && !availability.contains("executable: executable)") &&
              !availability.contains("executable: executable,"),
              "S6-L53: each usage probe reads the published executable again inside the fetch lock, right before the launch")

    // S6-L47: the host states the law facts with both pins refusals, and with no other.
    try check(count(main, "zeroModel: RCCCatalogRefusal.pinsZeroModel(input))") == 2 &&
              main.contains("guard let facts = try? RCCNativeCatalogBuilder.pinsRefusalZeroModel(input) else { return nil }") &&
              // Release 8a D (edited): the same call also passes the refresh-time sentence (its next line).
              main.contains("return try RCCNativeCatalogBuilder.catalogRefusalData(kind: kind, message: message, zeroModel: facts,"),
              "S6-L47: `os1 rcc-catalog` prints a pins refusal with the builder's law facts")
}
