#!/usr/bin/env node
/** OS-1 build 449, ship review 3: the fixture gateway of the owner's
 * correction end to end, offline (scripts/fixtures/RCCRuntimeGatewayClientFixture.swift
 * --owner-correction-only). The Swift client runs the CLI's own argument
 * parser (RCCRuntimeGatewayClient.correctArguments) and its fixture path
 * (correctForOfflineFixture): it launches THIS file as the gateway
 * (`gateway run ... --port N`) and as each RPC (`fixture-rpc`, the method and
 * its parameters in OS1_RCC_RPC_METHOD / OS1_RCC_RPC_PARAMS). The method
 * 'os1.rcc.correct' runs the REAL bridge plugin (rcc-plugin.mjs
 * registerRCCRuntime) over the REAL Core state prepared here
 * (`prepare <core root>`: owner question 11 law-routed to a Codex row through
 * a fake native adapter and delivered), so the hop CLI arguments -> Gateway
 * -> os1.rcc.correct -> Core ownerCorrection -> receipt -> the Swift receipt
 * check and the private owner-corrections.jsonl runs in one test. Zero model
 * and provider calls; no HOME, no network but loopback.
 *
 *   node owner-correction-gateway.mjs prepare <core root>     -> {task_id, request_sha256, attempt_id}
 *   node owner-correction-gateway.mjs gateway run ... --port N (the Swift client launches it)
 *   node owner-correction-gateway.mjs fixture-rpc              (the Swift client launches it) */
import {createHash, randomUUID} from 'node:crypto';
import {chmodSync, existsSync, readFileSync, writeFileSync} from 'node:fs';
import {createServer} from 'node:net';
import {dirname, join} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const sha = value => createHash('sha256').update(value).digest('hex');
const POLICY = 'Synthetic bounded source policy; no quality parity assertion.';

/** The REAL bridge plugin over a Core state root: its gateway methods. The
 * host's one local model, as the plugin's config names it in production
 * (local-model-fixture.mjs: the fixtures' local model). */
async function plugin(coreRoot) {
  await import(pathToFileURL(join(ROOT, 'scripts/fixtures/local-model-fixture.mjs')).href);
  const native = join(coreRoot, 'native.mjs');
  Object.assign(process.env, {OS1_RCC_STATE_ROOT: coreRoot, OS1_RCC_NATIVE_PATH: native,
    OS1_RCC_NATIVE_SHA256: sha(readFileSync(native)), OS1_RCC_NATIVE_HOME: coreRoot, OS1_RCC_PUBLIC_POLICY: POLICY});
  const {registerRCCRuntime} = await import(pathToFileURL(join(ROOT, 'Resources/openclaw-os1-bridge/rcc-plugin.mjs')).href);
  const methods = new Map(); let service = null;
  registerRCCRuntime({on() {}, registerService(value) { service = value; },
    registerGatewayMethod(name, handler) { methods.set(name, handler); },
    runtime: {llm: {async complete() { throw Error('no model call in the owner-correction fixture'); }}}});
  await service.start({stateDir: coreRoot});
  const call = (name, params) => new Promise((resolve, reject) => {
    Promise.resolve(methods.get(name)({params, respond(ok, result, error) { ok ? resolve(result) : reject(error); }})).catch(reject);
  });
  return {call, stop: () => service.stop()};
}

async function prepare(coreRoot) {
  const {lawCatalog} = await import(pathToFileURL(join(ROOT, 'scripts/routing-law-replay.mjs')).href);
  const {hostContextFingerprint} = await import(pathToFileURL(join(ROOT, 'Resources/openclaw-os1-bridge/rcc-runtime.mjs')).href);
  const owner = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-owner-questions.json'), 'utf8'));
  const q = owner.questions.find(item => item.n === 11);
  const law = lawCatalog(q, q.intent);
  // Codex rows only run (every catalog fact still names real rows).
  writeFileSync(join(coreRoot, 'law-catalog.json'), JSON.stringify({...law, candidates: law.candidates.map(row =>
    row.surface === 'codex' ? row : {...row, availability: 'unavailable'})}), {mode: 0o600});
  const body = `#!${process.execPath}\nimport{readFileSync}from'node:fs';import{join}from'node:path';
const p=JSON.parse(readFileSync(process.argv[4],'utf8'));
if(process.argv[2]==='rcc-intent'){const t=p.task;console.log(JSON.stringify({schema:1,task_id:t.task_id,request_sha256:t.request_sha256,policy_sha256:t.policy_sha256,source_fingerprint:t.source_fingerprint,kind:'ordinary',routes:[],best_effort:false,notices:[],reason:null}));process.exit(0);}
if(process.argv[2]==='rcc-catalog'){const c=JSON.parse(readFileSync(join(process.env.HOME,'law-catalog.json'),'utf8'));const n=Date.now();
c.task_id=p.task_id;c.request_sha256=p.request_sha256;
c.candidates=c.candidates.map(r=>({...r,...(r.availability_observed_at_ms==null?{}:{availability_observed_at_ms:n,availability_valid_until_ms:n+600000}),...(r.quota_observed_at_ms==null?{}:{quota_observed_at_ms:n,quota_valid_until_ms:n+600000})}));
console.log(JSON.stringify(c));process.exit(0);}
if(process.argv[2]==='rcc-adapter'){console.log(JSON.stringify({schema:1,task_id:p.task_id,node_id:p.node_id,attempt_id:p.attempt_id,candidate_id:p.candidate_id,configuration_sha256:p.configuration_sha256,selected_config:p.selected_config,acknowledged_config:p.selected_config,observed_config:null,status:'succeeded',dispatch_stage:'dispatched',side_effects:'none',output:'list는 변경 가능하고 tuple은 변경할 수 없습니다.',execution_verified:true,task_verified:false,task_quality:'execution_only',parity_state:'unverified',native_receipt:'private-fixture-receipt',usage:{provider_calls:0},error:null,native_summary:null}));process.exit(0);}
process.exit(91);`;
  writeFileSync(join(coreRoot, 'native.mjs'), body, {mode: 0o700});
  const {call, stop} = await plugin(coreRoot);
  try {
    const host = {workspace: coreRoot, context: null, provider_preference: 'auto',
      codex_session_id: null, claude_session_id: null, require_read_only: true, owner_policy: null};
    const task = {schema: 1, task_id: randomUUID(), request: q.request, request_sha256: sha(q.request), objective: q.request,
      policy_sha256: sha(POLICY), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 20000},
      host_context: host, policy: {source_sha256: sha(POLICY), projection_sha256: sha(POLICY), text: POLICY},
      ...(law.routing_intent_v2 === undefined ? {} : {routing_intent_policy_version: law.routing_intent_v2.version})};
    await call('os1.rcc.submit', task);
    let snapshot; const until = Date.now() + 8000;
    do { await new Promise(resolve => setTimeout(resolve, 15)); snapshot = await call('os1.rcc.status', {schema: 1, task_id: task.task_id}); }
    while (!['returned_unverified', 'completed', 'held', 'failed'].includes(snapshot.state) && Date.now() < until);
    if (snapshot.state !== 'returned_unverified') throw Error('the law task was not delivered: ' + snapshot.state + ' ' + snapshot.error);
    const record = readFileSync(join(coreRoot, 'routing-ledger', 'routing-ledger.jsonl'), 'utf8').trim().split('\n')
      .map(line => JSON.parse(line)).find(line => line.task_id === task.task_id);
    if (!record?.law) throw Error('the delivered task carries no law record');
    process.stdout.write(JSON.stringify({task_id: task.task_id, request_sha256: task.request_sha256, attempt_id: record.attempt_id,
      family: record.law.family}));
  } finally { await stop(); }
}

const command = process.argv[2];
if (command === 'prepare') await prepare(process.argv[3]);
else if (command === 'gateway') {
  // The fixture gateway: ready at once, listening on the client's port.
  const state = process.env.OS1_RCC_STATE_ROOT;
  writeFileSync(join(state, 'owner-correction-ready'), 'ready');
  createServer(socket => socket.end()).listen(Number(process.argv[process.argv.length - 1]), '127.0.0.1');
} else if (command === 'fixture-rpc') {
  const method = process.env.OS1_RCC_RPC_METHOD;
  const params = JSON.parse(readFileSync(process.env.OS1_RCC_RPC_PARAMS, 'utf8'));
  if (method === 'health') {
    process.stdout.write(JSON.stringify(existsSync(join(process.env.OS1_RCC_STATE_ROOT, 'owner-correction-ready')) ?
      {ok: true} : {ok: false, status: 'starting'}));
    process.exit(0);
  }
  if (method !== 'os1.rcc.correct') { process.stdout.write(JSON.stringify({ok: false, error: {code: 'INVALID_REQUEST'}})); process.exit(1); }
  const coreRoot = process.env.OS1_RCC_FIXTURE_CORE_ROOT;
  const {call, stop} = await plugin(coreRoot);
  try {
    const receipt = await call('os1.rcc.correct', params);
    process.stdout.write(JSON.stringify(receipt));
  } catch (error) {
    process.stdout.write(JSON.stringify({ok: false, error: {type: 'gateway_request_error', code: error?.code ?? 'INVALID_REQUEST',
      message: error?.message ?? 'rcc_request_rejected', retryable: false}}));
    process.exitCode = 1;
  } finally { await stop(); }
} else { process.stderr.write('usage: owner-correction-gateway.mjs prepare <core root> | gateway ... | fixture-rpc\n'); process.exit(2); }
