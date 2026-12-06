import Darwin
import Foundation
import OS1Context

/// Release 8a: the real Core (Resources/openclaw-os1-bridge/rcc-runtime.mjs,
/// through node) on the bytes the host prints, for the checks whose behaviour
/// is Core's. It follows Stage6bFixRound3PinFixture's harness: the request
/// and the host bytes travel on stdin (never in argv: Process hands arguments
/// over in file-system representation, which decomposes Hangul and changes
/// the digest); node is OS1_RCC_CONTRACT_NODE, else
/// ~/.local/share/node-v24.20.0/bin/node, else `env node`. Temp SQLite, an
/// executor the test controls; no provider, model or network call.
let stage8aRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private final class Stage8aLocked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    var current: Value { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ new: Value) { lock.lock(); value = new; lock.unlock() }
}

/// Runs `script` (an ES module; `process.argv[1]` is the Core module's path) with `stdin`. Its stdout must be one
/// JSON object; anything else is `["state": "error", "error": "node_exit_<status>:<stderr>"]`.
func stage8aNode(_ script: String, stdin input: Data) -> [String: Any] {
    let module = stage8aRoot.appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), stdin = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) + ["--input-type=module", "-e", script, module.path]
    process.standardInput = stdin; process.standardOutput = output; process.standardError = errors
    let errorText = Stage8aLocked(""), errorsRead = DispatchSemaphore(value: 0)
    // A node that stops before it reads its input must surface as its own error, not end this process (SIGPIPE).
    signal(SIGPIPE, SIG_IGN)
    do { try process.run() } catch { return ["state": "error", "error": "node_not_started:\(error)"] }
    Thread {
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        errorText.set(String(decoding: data.prefix(900), as: UTF8.self))
        errorsRead.signal()
    }.start()
    try? stdin.fileHandleForWriting.write(contentsOf: input); try? stdin.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit(); errorsRead.wait()
    guard process.terminationStatus == 0, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
        return ["state": "error", "error": "node_exit_\(process.terminationStatus):\(errorText.current)"]
    }
    return object
}

/// What `os1 rcc-catalog` prints for `input` (main.swift `rccNativeCatalog`): the catalog, or an explained refusal
/// with the kind and the sentence the host gives each builder failure (a pins refusal with its law facts, S6-L47).
func stage8aHostBytes(_ input: RCCNativeCatalogBuilder.Input) throws -> (data: Data, refusal: String?) {
    typealias B = RCCNativeCatalogBuilder
    do {
        let output = try B.build(input)
        let data = try B.catalogData(output, taskID: input.taskID, requestSHA256: input.requestSHA256)
        // Release 8f D1 (F-3): every catalog an 8a/8b fixture builds also passes the host's own check (main.swift
        // `rccNativeCatalog` ends with `decodeCatalog`), so a wire key missing from the shape lists is caught by every
        // group, not only by 9a's and 9b's. Auto requests only (`stage8aHostCheck` states an Auto task).
        if input.explicitRouteSurfaces == nil { _ = try stage8aHostCheck(input, data) }
        return (data, nil)
    } catch let failure as B.Failure {
        let kind: String, message: String
        var facts: [String: Any]? = nil
        switch failure {
        case .claudePinsUnverified, .claudePinsVerifying:
            kind = failure == .claudePinsVerifying ? "claude_pins_verifying" : "claude_pins_unverified"
            message = B.claudePinsUnverifiedMessage(input, outputLanguage: "auto")
            facts = try B.pinsRefusalZeroModel(input)
        case .claudeSecondaryPinUnverified(let model):
            kind = input.claudeSecondaryPinsPending ? "claude_pins_verifying" : "claude_pins_unverified"
            message = B.claudeSecondaryPinMessage(input, model: model, outputLanguage: "auto")
        default: throw failure
        }
        return (try B.catalogRefusalData(kind: kind, message: message, zeroModel: facts), kind)
    }
}

/// Release 9a fix 1: the host's own check of the bytes it prints. main.swift `rccNativeCatalog` ends with
/// `RCCRuntimeContract.decodeCatalog(bytes, request:)`: the wire shape (every key listed), then the catalog against its
/// task. `stage8aHostBytes` stops before it, so a catalog field the wire shape did not list passed every fixture and
/// failed in the installed `os1 rcc-catalog` (unsupportedField, release 9a's `routing_law.owner_scope`). For an Auto
/// request (no explicit route test): the request is the task of `input` as the host submits it.
func stage8aHostCheck(_ input: RCCNativeCatalogBuilder.Input, _ data: Data) throws -> RCCRuntimeContract.Catalog {
    typealias C = RCCRuntimeContract
    let request = C.Request(taskID: input.taskID, request: input.request, requestSHA256: input.requestSHA256,
        objective: input.request, policySHA256: C.digest(Data("p".utf8)), sourceFingerprint: C.digest(Data("s".utf8)),
        mode: .auto, materialRefs: input.hasMaterialRefs ? ["material-1"] : [],
        budget: .init(maxAttempts: 2, maxParallel: 4, maxCostUnits: nil, maxDurationMS: 60_000),
        providerPreference: input.providerPreference, routingIntentPolicyVersion: input.routingIntentPolicyVersion)
    return try C.decodeCatalog(data, request: request)
}

/// A Core task's end as the checks read it.
struct Stage8aRun {
    var state = "", error: String? = nil, output: String? = nil, refusalKind: String? = nil, refusalMessage: String? = nil
    var kinds: [String] = [], executes = 0, catalogs = 0
    /// The final snapshot as Core returned it (JSON), for `RCCRuntimeContract.decodeSnapshot`.
    var snapshot: Data? = nil
    var summary: String { "\(state) error=\(error ?? "nil") output=\(output ?? "nil") refusal=\(refusalKind ?? "nil") executes=\(executes)" }
    init(_ object: [String: Any]) {
        state = object["state"] as? String ?? ""; error = object["error"] as? String; output = object["output"] as? String
        refusalKind = object["refusal_kind"] as? String; refusalMessage = object["refusal_message"] as? String
        kinds = object["kinds"] as? [String] ?? []; executes = object["executes"] as? Int ?? -1; catalogs = object["catalogs"] as? Int ?? -1
        snapshot = (object["snapshot"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
    }
}

/// Bind time: the durable runtime (host-auto plan) on a task of the request whose catalog request the host answers
/// with exactly the given bytes, every time; the executor must not run.
private let stage8aBindScript = """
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
const dir=await mkdtemp(join(tmpdir(),'os1-rcc-stage8a-bind-')); await chmod(dir,0o700);
const policyText='RCC release 8a fixture policy: candidates do not grant authority.';
const host={workspace:dir,context:head.context,provider_preference:head.preference,codex_session_id:null,claude_session_id:head.session,
  require_read_only:false,owner_policy:null};
const task={schema:1,task_id:head.task_id,request:head.request,request_sha256:sha(head.request),objective:head.request,
  policy_sha256:sha(policyText),source_fingerprint:core.hostContextFingerprint(host),mode:'auto',material_refs:[],
  budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000,max_native_dispatches:16},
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
    refusal_message:done.refusal?.message??null,kinds:runtime.events({schema:1,task_id:task.task_id}).map(x=>x.kind),
    executes:calls.execute,catalogs:calls.catalog,snapshot:done};
  await runtime.close();
} catch (error) { result={state:'error',error:String(error.code??error.message),output:null,refusal_kind:null,refusal_message:null,
  kinds:[],executes:calls.execute,catalogs:calls.catalog}; }
await rm(dir,{recursive:true,force:true});
process.stdout.write(JSON.stringify(result));
"""
/// `session` (a native session the host would resume) and `context` (an earlier conversation) make it a follow-up turn.
func stage8aBindRun(_ input: RCCNativeCatalogBuilder.Input, _ bytes: Data, session: String? = nil, context: String? = nil) throws -> Stage8aRun {
    let head = try JSONSerialization.data(withJSONObject: [
        "task_id": input.taskID, "request": input.request, "preference": input.providerPreference,
        "session": session.map { $0 as Any } ?? NSNull(), "context": context.map { $0 as Any } ?? NSNull(),
        "v2": input.routingIntentPolicyVersion != nil, "local_model": RCCNativeCatalogBuilder.localWorkerModel] as [String: Any])
    return Stage8aRun(stage8aNode(stage8aBindScript, stdin: head + Data([10]) + bytes))
}

/// Refresh time (release 8a D): a plan of two nodes, `b` depending on `a`, on a host whose catalog request is
/// answered with two Claude rows until it is refused with exactly the given bytes: once `afterExecuted` nodes
/// ran (1: at node b's refresh), or, when nil, from the second catalog call on (nothing ran yet). The executor
/// succeeds. The shapes are those of scripts/fixtures/openclaw-rcc-runtime.test.mjs.
private let stage8aRefreshScript = """
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const core=await import(pathToFileURL(process.argv[1]).href);
// stdin: one header line {request, local_model, after_executed}, then the bytes the host printed for a refusal.
const input=readFileSync(0,'utf8'), split=input.indexOf(String.fromCharCode(10));
const head=JSON.parse(input.slice(0,split)), refusal=JSON.parse(input.slice(split+1));
core.configureLocalModel(head.local_model);
const sha=text=>createHash('sha256').update(text).digest('hex');
const dir=await mkdtemp(join(tmpdir(),'os1-rcc-stage8a-refresh-')); await chmod(dir,0o700);
const policyText='RCC release 8a refresh fixture policy: candidates do not grant authority.';
const host={workspace:dir,context:null,provider_preference:'auto',codex_session_id:null,claude_session_id:null,
  require_read_only:true,owner_policy:null};
const task={schema:1,task_id:'task-'+randomUUID(),request:head.request,request_sha256:sha(head.request),
  objective:head.request,policy_sha256:sha(policyText),source_fingerprint:core.hostContextFingerprint(host),mode:'auto',
  material_refs:[],budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000},
  host_context:host,policy:{source_sha256:sha('fixture source'),projection_sha256:sha(policyText),text:policyText}};
const row=(id,effort)=>{const now=Date.now();return {id,surface:'claude',transport:'claude_cli',
  account_id:'account-1',model:'claude-opus-5-5',effort,tools:[],scope:'read_only',permission_profile:'read_only',
  quota_pool:'anthropic_shared',allowed_paths:[],configuration_sha256:sha('config:'+id),availability:'available',
  availability_observed_at_ms:now-100,availability_valid_until_ms:now+30000,quota_remaining_fraction:0.7,
  quota_observed_at_ms:now-100,quota_valid_until_ms:now+30000,quality_state:'policy_admitted',estimated_cost_units:1};};
const rows=()=>({schema:1,task_id:task.task_id,request_sha256:task.request_sha256,
  candidates:[row('claude-opus-medium','medium'),row('claude-opus-xhigh','xhigh')]});
const node=(id,dependencies)=>({id,instruction:'Do one bounded task',dependencies,kind:'agent',
  route_class:'standard',scope:'read_only',owned_paths:[],context_refs:[]});
const executed=[]; let catalogs=0, result;
try {
  const runtime=await core.createRCCRuntime({stateDir:join(dir,'state'),
    catalog:async()=>{catalogs++;
      return (head.after_executed===null?catalogs>1:executed.length>=head.after_executed)?refusal:rows();},
    plan:async()=>({schema:1,task_id:task.task_id,request_sha256:task.request_sha256,
      nodes:[node('a',[]),node('b',['a'])],final_node_id:'b'}),
    execute:async ticket=>{executed.push(ticket.node_id);
      return {schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,
        candidate_id:ticket.candidate_id,configuration_sha256:ticket.configuration_sha256,
        selected_config:ticket.selected_config,acknowledged_config:ticket.selected_config,observed_config:null,
        status:'succeeded',dispatch_stage:'dispatched',side_effects:'none',output:ticket.node_id+' returned',
        execution_verified:true,task_verified:true,task_quality:'task_verified',parity_state:'unverified',
        native_receipt:'/private/fixture/receipt-'+ticket.attempt_id,usage:{input_tokens:4,output_tokens:2},
        native_summary:JSON.stringify({node:ticket.node_id})};},
    verifyTask:({task,children})=>({schema:1,task_id:task.task_id,
      task_verified:children.every(c=>c.state==='completed'),output:children.map(c=>c.output).join(String.fromCharCode(10)),
      parity_state:'unverified',reason:'fixture_deterministic_coverage'})});
  await runtime.submit(task);
  const done=await runtime.wait({schema:1,task_id:task.task_id},{timeoutMs:10000});
  result={state:done.state,error:done.error??null,output:done.result?.output??null,refusal_kind:done.refusal?.kind??null,
    refusal_message:done.refusal?.message??null,refusal_keys:done.refusal?Object.keys(done.refusal).sort().join(','):null,
    kinds:runtime.events({schema:1,task_id:task.task_id}).map(x=>x.kind),executes:executed.length,executed,catalogs,snapshot:done};
  await runtime.close();
} catch (error) { result={state:'error',error:String(error.code??error.message),output:null,refusal_kind:null,refusal_message:null,
  kinds:[],executes:executed.length,executed,catalogs}; }
await rm(dir,{recursive:true,force:true});
process.stdout.write(JSON.stringify(result));
"""
/// The run, the node ids that executed (in order) and the refusal's own keys as Core published them.
func stage8aRefreshRun(request: String, refusal: Data, afterExecuted: Int?) throws -> (run: Stage8aRun, executed: [String], refusalKeys: String?) {
    let head = try JSONSerialization.data(withJSONObject: [
        "request": request, "local_model": RCCNativeCatalogBuilder.localWorkerModel,
        "after_executed": afterExecuted.map { $0 as Any } ?? NSNull()] as [String: Any])
    let object = stage8aNode(stage8aRefreshScript, stdin: head + Data([10]) + refusal)
    return (Stage8aRun(object), object["executed"] as? [String] ?? [], object["refusal_keys"] as? String)
}

/// Dispatch time (release 8a I): one host-planned node on two Claude accounts and Codex. The executor answers
/// the tickets named in `refuse` (1-based; "all": every ticket) with the adapter's pin-guard refusal record
/// (`native_claude_pin_refused`: failed, not dispatched, no effects, a receipt) and runs the others. `fresh`:
/// what the host lists once a ticket was refused ("same": the three rows; "only_refused": the refused row alone).
/// The shapes are those of scripts/fixtures/openclaw-rcc-model-unavailable.test.mjs.
private let stage8aPinScript = """
import {pathToFileURL} from 'node:url';
import {readFileSync} from 'node:fs';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const core=await import(pathToFileURL(process.argv[1]).href);
const head=JSON.parse(readFileSync(0,'utf8'));
core.configureLocalModel(head.local_model);
const sha=text=>createHash('sha256').update(text).digest('hex');
const dir=await mkdtemp(join(tmpdir(),'os1-rcc-stage8a-pin-')); await chmod(dir,0o700);
const A='a1b2c3d4-0001-4a4d-8b24-000000000001', B='b5c6d7e8-0002-4e0e-9ff5-000000000002', CODEX='c0dexacc-0003-4c4c-8c8c-000000000003';
function row(account,codex){const now=Date.now(), family=codex?'openai_codex':'anthropic_shared', model=codex?'gpt-6-astra':'claude-fable-5-1';
  const id='cfg-'+sha([codex?'codex':'claude',account,model,'max','read_only',codex?'':family+'@'+account].join('|')).slice(0,32);
  return {id,surface:codex?'codex':'claude',transport:codex?'codex_app_server':'claude_cli',account_id:account,model,effort:'max',
    tools:['read','execute'],scope:'read_only',permission_profile:'read_only',quota_pool:codex?family:family+'@'+account,
    ...(codex?{}:{pool_family:family}),allowed_paths:[],configuration_sha256:sha('config:'+id),availability:'available',
    availability_observed_at_ms:now-100,availability_valid_until_ms:now+30000,quota_remaining_fraction:0.7,
    quota_observed_at_ms:now-100,quota_valid_until_ms:now+30000,quality_state:'policy_admitted',estimated_cost_units:1};}
const tiers={'claude-fable-5-1':'frontier','gpt-6-astra':'frontier'};
const policyText='RCC release 8a pin fixture policy: candidates do not grant authority.';
const host={workspace:dir,context:null,provider_preference:'auto',codex_session_id:null,claude_session_id:null,
  require_read_only:true,owner_policy:null};
const task={schema:1,task_id:'task-'+randomUUID(),request:head.request,request_sha256:sha(head.request),objective:head.request,
  policy_sha256:sha(policyText),source_fingerprint:core.hostContextFingerprint(host),mode:'auto',material_refs:[],
  budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000},host_context:host,
  policy:{source_sha256:sha('fixture source'),projection_sha256:sha(policyText),text:policyText}};
const tickets=[]; let catalogs=0, refusedID=null, result;
const base=ticket=>({schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,
  candidate_id:ticket.candidate_id,configuration_sha256:ticket.configuration_sha256,selected_config:ticket.selected_config,
  acknowledged_config:null,observed_config:null,native_receipt:'/private/fixture/receipt-'+ticket.attempt_id,
  usage:{input_tokens:0,output_tokens:0}});
try {
  const runtime=await core.createRCCRuntime({stateDir:join(dir,'state'),maximumWorkers:4,maximumReadWorkersPerPool:2,hostAutoPlan:true,
    catalog:async()=>{catalogs++;
      const all=[row(A,false),row(B,false),row(CODEX,true)];
      const candidates=refusedID!==null&&head.fresh==='only_refused'?all.filter(r=>r.id===refusedID):all;
      return {schema:1,task_id:task.task_id,request_sha256:task.request_sha256,candidates,
        model_tiers:Object.fromEntries(Object.entries(tiers).filter(([model])=>candidates.some(r=>r.model===model))),
        owner_scope:'read_only',chat_lane_eligible:false,request_class:'readonly_lookup'};},
    execute:async ticket=>{tickets.push(ticket.selected_config.model+' · '+ticket.selected_config.effort);
      if(head.refuse==='all'||head.refuse.includes(tickets.length)){refusedID=refusedID??ticket.candidate_id;
        return {...base(ticket),status:'failed',dispatch_stage:'not_dispatched',side_effects:'none',output:null,
          execution_verified:false,task_verified:false,task_quality:'unverified',parity_state:'unverified',
          error:'native_claude_pin_refused',native_summary:null};}
      return {...base(ticket),acknowledged_config:ticket.selected_config,status:'succeeded',dispatch_stage:'dispatched',
        side_effects:'none',output:'done',execution_verified:true,task_verified:false,task_quality:'execution_only',
        parity_state:'unverified',native_summary:JSON.stringify({node:ticket.node_id})};},
    verifyTask:({task})=>({schema:1,task_id:task.task_id,task_verified:false,output:null,parity_state:'unverified',
      reason:'fixture_no_parent_checker'})});
  await runtime.submit(task);
  const done=await runtime.wait({schema:1,task_id:task.task_id},{timeoutMs:20000});
  result={state:done.state,error:done.error??null,output:done.result?.output??null,refusal_kind:done.refusal?.kind??null,
    refusal_message:done.refusal?.message??null,kinds:runtime.events({schema:1,task_id:task.task_id}).map(x=>x.kind),
    executes:tickets.length,executed:tickets,catalogs,snapshot:done};
  await runtime.close();
} catch (error) { result={state:'error',error:String(error.code??error.message),output:null,refusal_kind:null,refusal_message:null,
  kinds:[],executes:tickets.length,executed:tickets,catalogs}; }
await rm(dir,{recursive:true,force:true});
process.stdout.write(JSON.stringify(result));
"""
/// The run and each ticket's "model · effort", in order.
func stage8aPinRun(request: String, refuse: Any, fresh: String = "same") throws -> (run: Stage8aRun, tickets: [String]) {
    let head = try JSONSerialization.data(withJSONObject: [
        "request": request, "local_model": RCCNativeCatalogBuilder.localWorkerModel, "refuse": refuse, "fresh": fresh] as [String: Any])
    let object = stage8aNode(stage8aPinScript, stdin: head)
    return (Stage8aRun(object), object["executed"] as? [String] ?? [])
}
