// Release 8a (BRIEF-8A, DESIGN-8A): Core's part of the fixes left over from the stage 6 reviews.
// Item B (P3-3): a bound catalog that offers no provider row at all (only the local worker row, which the law did
// not let answer alone) is held as an empty catalog is, `no_routable_candidate:<the host's exclusion reasons>`, so
// the App and the CLI name the pin failure or the used-up usage; every other hold keeps its reason.
// Item D (PR2-9): a pins refusal met at a catalog refresh after an attempt of the task reached a model holds with the
// host's refresh-time sentence (`message_after_dispatch`), never with "no model was run"; before any attempt reached
// a model (and after only verified pre-dispatch failures) the bind-time sentence stays. The continuation refresh
// holds with the sentence too (before: a bare code).
// Item I (S6-L37, stage 8): a pin-guard refusal (`native_claude_pin_refused`: OS-1's own pin check refused the
// dispatched Claude CLI row before any launch) is uncharged and re-resolves the node once against a refreshed
// catalog, never to the refused row; a second such refusal, or a node that cannot be re-resolved, is held with the
// reason. Every other opaque pre-dispatch failure stays held as before.
// A real durable Core with temp SQLite: no provider, model, network or HOME state.
import {FIXTURE_LOCAL_MODEL} from './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdir, mkdtemp, rm, writeFile} from 'node:fs/promises';
import fs, {realpathSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostCatalogRefusal, hostContextFingerprint, hostRefusalAfterDispatch}
  from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const FIXTURE_DIRS = new Set();
process.once('exit', () => { for (const dir of FIXTURE_DIRS) fs.rmSync(dir, {recursive: true, force: true}); });
async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-stage8a-fixture-'));
  FIXTURE_DIRS.add(dir);
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  return dir;
}
// The helpers below have the shapes of scripts/fixtures/openclaw-rcc-runtime.test.mjs.
function task(dir, request, mode = 'auto', extras = {}) {
  const policyText = 'RCC fixture policy: candidates do not grant authority.';
  const host = {workspace: dir, context: extras.context ?? null, provider_preference: extras.provider ?? 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: extras.write !== true, owner_policy: null};
  return {schema: 1, task_id: 'task-' + randomUUID(), request, request_sha256: sha(request),
    objective: request, policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode,
    material_refs: [], budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000},
    host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
}
function candidate(id, surface = 'codex', pool = 'openai_codex', options = {}) {
  const now = Date.now();
  const transport = options.transport ?? ({chatgpt: 'chatgpt_service', 'gpt-chat': 'codex_app_server',
    codex: 'codex_app_server', 'claude-chat': 'claude_cli', claude: 'claude_cli', local: 'local'}[surface]);
  const scope = options.scope ?? 'read_only';
  return {id, surface, transport, account_id: options.account ?? 'account-1',
    model: options.model ?? 'fixture-model', effort: options.effort ?? 'medium',
    tools: options.tools ?? [], scope, permission_profile: scope, quota_pool: pool,
    allowed_paths: options.allowedPaths ?? [], configuration_sha256: sha('config:' + id),
    availability: options.availability ?? 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000,
    quota_remaining_fraction: pool === 'none' ? null : (options.quota === undefined ? 0.7 : options.quota),
    quota_observed_at_ms: pool === 'none' ? null : now - 100,
    quota_valid_until_ms: pool === 'none' ? null : now + 30_000,
    quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const catalog = (task, candidates, extras = {}) => ({schema: 1, task_id: task.task_id,
  request_sha256: task.request_sha256, candidates, ...extras});
const node = (id, candidateID, options = {}) => ({id, instruction: options.instruction ?? 'Do one bounded task',
  dependencies: options.dependencies ?? [], kind: options.kind ?? 'agent', candidate_id: candidateID,
  scope: options.scope ?? 'read_only', owned_paths: options.ownedPaths ?? [], context_refs: []});
const plan = (task, nodes, finalNodeID) => ({schema: 1, task_id: task.task_id,
  request_sha256: task.request_sha256, nodes, ...(finalNodeID === undefined ? {} : {final_node_id: finalNodeID})});
const wait = (runtime, task) => runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 10_000});
/** The one local model execution row (Core localWorkerRow): no pool, no tools, read-only. */
const localWorker = (options = {}) => candidate('local-worker', 'local', 'none',
  {model: FIXTURE_LOCAL_MODEL, effort: 'none', ...options});
/** The runtime on a host that answers every catalog request with `rows` and `exclusions`; nothing may be planned or run. */
async function heldOn(t, dir, name, request, rows, exclusions) {
  let calls = 0;
  const runtime = await createRCCRuntime({stateDir: join(dir, name),
    catalog: async value => catalog(value, rows, exclusions === undefined ? {} : {exclusions}),
    plan: async () => { calls++; return plan(request, [node('one', rows[0]?.id ?? 'none')]); },
    execute: async () => { calls++; throw Error('nothing may be dispatched'); }});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  return {held: await wait(runtime, request), calls};
}

// ---- Item B (P3-3) ------------------------------------------------------------------------------------------------

test('8a B-1: a catalog with only the local worker row holds with the host exclusion reasons, as an empty catalog does', async t => {
  const dir = await fixture(t);
  for (const [name, exclusions, expected] of [
    ['pins-failed', [{provider: 'claude', reason: 'claude_pins_unverified', count: 4}, {provider: 'codex', reason: 'quota_zero', count: 2}],
      'no_routable_candidate:claude_pins_unverified,quota_zero'],
    ['pins-verifying', [{provider: 'claude', reason: 'claude_pins_verifying', count: 4}, {provider: 'codex', reason: 'quota_zero', count: 2}],
      'no_routable_candidate:claude_pins_verifying,quota_zero'],
    ['usage', [{provider: 'claude', reason: 'quota_zero', count: 1}, {provider: 'claude', reason: 'model_unavailable', count: 3},
      {provider: 'codex', reason: 'quota_zero', count: 2}], 'no_routable_candidate:model_unavailable,quota_zero'],
    // An inventory-only notice is never a reason to hold with: beside a real one it is left out, as validateCatalog
    // leaves it out of an empty catalog's hold. (The other informational reason, unclassified_model, needs a
    // provider row, so a local-only catalog cannot carry it.)
    ['informational-beside', [{provider: 'codex', reason: 'quota_zero', count: 2},
      {provider: 'codex', reason: 'unprofiled_native_model', count: 1, models: ['gpt-new']}], 'no_routable_candidate:quota_zero']]) {
    for (const ready of [true, false]) {
      const request = task(dir, `Refactor one function (${name}, local ${ready ? 'ready' : 'not ready'})`);
      const {held, calls} = await heldOn(t, dir, `${name}-${ready}`, request,
        [localWorker(ready ? {} : {availability: 'unavailable'})], exclusions);
      assert.equal(held.state, 'held', `${name} ${ready}`);
      assert.equal(held.error, expected, `${name} ${ready}`);
      assert.equal(held.refusal, undefined, `${name} ${ready}: a hold, not a refusal`);
      assert.equal(calls, 0, `${name} ${ready}: nothing planned or dispatched`);
      // The same reasons an empty catalog holds with.
      const empty = task(dir, `Refactor one function (${name}, empty)`);
      const none = await heldOn(t, dir, `${name}-${ready}-empty`, empty, [], exclusions);
      assert.equal(none.held.error, expected, `${name}: the empty catalog's own hold`);
    }
  }
});

test('8a B-5: a catalog with a provider row in another scope, or without a real exclusion, keeps its own reason', async t => {
  const dir = await fixture(t);
  const quotaZero = [{provider: 'codex', reason: 'quota_zero', count: 1}];
  const informational = [{provider: 'codex', reason: 'unprofiled_native_model', count: 1, models: ['gpt-new']}];
  for (const [name, rows, exclusions] of [
    // B-5: a read-only task whose catalog holds one workspace-write Codex row: a provider row exists.
    ['write-row-other-scope', [candidate('codex-write', 'codex', 'openai_codex', {scope: 'workspace_write', allowedPaths: ['**']})], quotaZero],
    ['write-row-and-local', [localWorker(), candidate('codex-write', 'codex', 'openai_codex', {scope: 'workspace_write', allowedPaths: ['**']})], quotaZero],
    // Guards: no exclusion at all (the GPT-only catalogs of openclaw-rcc-runtime.test.mjs), or only an informational one.
    ['gpt-only', [candidate('gpt-chat', 'gpt-chat', 'openai_codex')], undefined],
    ['local-only-no-exclusion', [localWorker()], undefined],
    ['local-only-informational', [localWorker()], informational]]) {
    const request = task(dir, `Refactor one function (${name})`);
    const {held, calls} = await heldOn(t, dir, name, request, rows, exclusions);
    assert.equal(held.state, 'held', name);
    assert.equal(held.error, 'no_dispatchable_candidate:no_candidate_in_scope', name);
    assert.equal(calls, 0, name);
  }
});

// ---- Item D (PR2-9) ------------------------------------------------------------------------------------------------

const graded = (id, routeClass, options = {}) => ({id, instruction: options.instruction ?? 'Do one bounded task',
  dependencies: options.dependencies ?? [], kind: options.kind ?? 'agent', route_class: routeClass,
  scope: options.scope ?? 'read_only', owned_paths: options.ownedPaths ?? [], context_refs: []});
const row = (id, pool, model, effort, options = {}) => candidate(id,
  options.surface ?? (pool === 'openai_codex' ? 'codex' : 'claude'), pool, {model, effort, ...options});
const routingRows = () => [row('claude-opus-medium', 'anthropic_shared', 'claude-opus-5-5', 'medium'),
  row('claude-opus-xhigh', 'anthropic_shared', 'claude-opus-5-5', 'xhigh'),
  row('codex-sol-medium', 'openai_codex', 'gpt-5.7-sol', 'medium'),
  row('codex-sol-xhigh', 'openai_codex', 'gpt-5.7-sol', 'xhigh')];
function execution(ticket, overrides = {}) {
  return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id,
    attempt_id: ticket.attempt_id, candidate_id: ticket.candidate_id,
    configuration_sha256: ticket.configuration_sha256,
    selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config,
    observed_config: null, status: 'succeeded', dispatch_stage: 'dispatched',
    side_effects: 'none', output: `${ticket.node_id} returned`,
    execution_verified: true, task_verified: true, task_quality: 'task_verified',
    parity_state: 'unverified', native_receipt: '/private/fixture/receipt-' + ticket.attempt_id,
    usage: {input_tokens: 4, output_tokens: 2},
    native_summary: JSON.stringify({node: ticket.node_id, provider: ticket.selected_config.surface}),
    ...overrides};
}
const taskVerdict = ({task, children}) => ({schema: 1, task_id: task.task_id,
  task_verified: children.every(c => c.state === 'completed'),
  output: children.map(c => c.output).join('\n'), parity_state: 'unverified',
  reason: 'fixture_deterministic_coverage'});
/** A verified failure before dispatch (the provider rejected the request for quota): uncharged, re-resolved. */
const quotaRejected = ticket => execution(ticket, {status: 'failed', dispatch_stage: 'not_dispatched',
  side_effects: 'none', output: "You've hit your weekly limit", execution_verified: false, task_verified: false,
  task_quality: 'failed', error: 'provider_quota_rejected_before_execution',
  native_receipt: '/private/fixture/quota-' + ticket.attempt_id,
  acknowledged_config: ticket.selected_config, observed_config: null});
async function handbackExecution(stateDir, ticket, {adoption = 'returned', output = 'Initial bounded work finished; one step remains'} = {}) {
  const directory = join(stateDir, 'native-receipts');
  await mkdir(directory, {recursive: true, mode: 0o700});
  await chmod(directory, 0o700);
  const path = join(directory, randomUUID() + '.json');
  const record = execution(ticket, {task_verified: false, task_quality: 'execution_only',
    output, native_receipt: path, native_summary: JSON.stringify({native: 'verified', output}),
    side_effects: 'none', handback: {kind: 'full_access_required', native_session_id: randomUUID(),
      protected_root: realpathSync(stateDir), source_head: 'a'.repeat(40),
      protected_source_sha256: 'b'.repeat(64), source_fingerprint: ticket.source_fingerprint,
      request_sha256: ticket.request_sha256, parent_attempt_id: ticket.attempt_id,
      exit_code: 0, cancelled: false, adoption}});
  await writeFile(path, JSON.stringify(record), {flag: 'wx', mode: 0o600});
  return record;
}
const pinsRefusal = (kind, {after = true} = {}) => ({catalog_refusal: {schema: 1, kind, message: 'BIND',
  ...(after ? {message_after_dispatch: 'AFTER'} : {})}});
/** Plan `a`, then `b` depending on `a`; the catalog is refused with `refusal` once `refuseAfter` nodes have executed. */
async function twoNodes(t, dir, name, refusal, refuseAfter) {
  const request = task(dir, `Explain two functions (${name})`);
  const executed = []; let calls = 0;
  const runtime = await createRCCRuntime({stateDir: join(dir, name),
    catalog: async value => { calls++; return executed.length >= refuseAfter ? refusal : catalog(value, routingRows()); },
    plan: async () => plan(request, [graded('a', 'standard'), graded('b', 'standard', {dependencies: ['a']})], 'b'),
    execute: async ticket => { executed.push(ticket.node_id); return execution(ticket); },
    verifyTask: taskVerdict});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  return {held: await wait(runtime, request), executed, calls};
}

test('8a D-K1: a pins refusal met after a node ran holds with the refresh-time sentence', async t => {
  const dir = await fixture(t);
  for (const kind of ['claude_pins_unverified', 'claude_pins_verifying']) {
    const {held, executed} = await twoNodes(t, dir, 'after-' + kind, pinsRefusal(kind), 1);
    assert.equal(held.state, 'held', kind); assert.equal(held.error, 'catalog_failed', kind);
    assert.deepEqual(held.refusal, {kind, message: 'AFTER'}, kind);
    assert.deepEqual(executed, ['a'], kind);
  }
});

test('8a D-K2: a pins refusal met before anything ran keeps the bind-time sentence (and S6-L34 its retries)', async t => {
  const dir = await fixture(t);
  for (const [kind, expectedCalls] of [['claude_pins_unverified', 2], ['claude_pins_verifying', 4]]) {
    const request = task(dir, `Explain one function (${kind})`);
    let calls = 0, executed = 0;
    const runtime = await createRCCRuntime({stateDir: join(dir, 'before-' + kind),
      catalog: async value => { calls++; return calls > 1 ? pinsRefusal(kind) : catalog(value, routingRows()); },
      plan: async () => plan(request, [graded('n', 'standard')]),
      execute: async () => { executed++; throw Error('must not dispatch'); }});
    t.after(async () => { await runtime.close(); });
    await runtime.submit(request);
    const held = await wait(runtime, request);
    assert.equal(held.state, 'held', kind); assert.equal(held.error, 'catalog_failed', kind);
    assert.deepEqual(held.refusal, {kind, message: 'BIND'}, kind);
    assert.equal(executed, 0, kind); assert.equal(calls, expectedCalls, kind);
  }
});

test('8a D-K3: a refusal without a refresh-time sentence holds with its only sentence, as before', async t => {
  const dir = await fixture(t);
  const {held, executed} = await twoNodes(t, dir, 'older-host', pinsRefusal('claude_pins_unverified', {after: false}), 1);
  assert.equal(held.state, 'held'); assert.equal(held.error, 'catalog_failed');
  assert.deepEqual(held.refusal, {kind: 'claude_pins_unverified', message: 'BIND'});
  assert.deepEqual(executed, ['a']);
});

test('8a D-K4: a pins refusal at the continuation refresh holds with its sentence, never with a bare code', async t => {
  const dir = await fixture(t);
  for (const kind of ['claude_pins_unverified', 'claude_pins_verifying']) {
    // As in the handback test of openclaw-rcc-runtime.test.mjs: the workspace is the runtime's own directory.
    const stateDir = join(dir, 'continuation-' + kind);
    await mkdir(stateDir, {recursive: true, mode: 0o700});
    const request = task(stateDir, `Continue one blocked workspace operation (${kind})`, 'auto', {write: true});
    const writer = candidate('claude-write', 'claude', 'anthropic_shared', {scope: 'workspace_write', allowedPaths: ['**']});
    let handedBack = false, continuations = 0;
    const runtime = await createRCCRuntime({stateDir,
      catalog: async value => handedBack ? pinsRefusal(kind) : catalog(value, [writer]),
      plan: async () => plan(request, [node('one', writer.id, {scope: 'workspace_write', ownedPaths: ['**']})]),
      execute: async ticket => { const record = await handbackExecution(stateDir, ticket, {adoption: 'rejected',
        output: 'Rejected but executed original'}); handedBack = true; return record; },
      executeContinuation: async () => { continuations++; throw Error('the continuation must not run'); }});
    t.after(async () => { await runtime.close(); });
    await runtime.submit(request);
    const held = await wait(runtime, request);
    assert.equal(held.state, 'held', kind); assert.equal(held.error, 'catalog_failed', kind);
    assert.deepEqual(held.refusal, {kind, message: 'AFTER'}, kind);
    assert.equal(held.children[0].state, 'held', kind);
    assert.equal(continuations, 0, kind);
  }
});

test('8a D-K5: the refresh-time sentence is accepted on the pins kinds only, bounded like the sentence itself', () => {
  for (const kind of ['claude_pins_unverified', 'claude_pins_verifying']) {
    const value = pinsRefusal(kind);
    assert.deepEqual(hostCatalogRefusal(value), {kind, message: 'BIND'}, 'the return value keeps its shape');
    assert.equal(hostRefusalAfterDispatch(value), 'AFTER');
    assert.equal(hostRefusalAfterDispatch(pinsRefusal(kind, {after: false})), null);
    for (const bad of ['', 7, null, ['AFTER'], 'x'.repeat(2_049), 'a\0b'])
      assert.throws(() => hostCatalogRefusal({catalog_refusal: {schema: 1, kind, message: 'BIND', message_after_dispatch: bad}}),
        error => error.code === 'catalog_refusal_invalid', `${kind}: ${JSON.stringify(bad).slice(0, 20)}`);
    assert.deepEqual(hostCatalogRefusal({catalog_refusal: {schema: 1, kind, message: 'BIND', message_after_dispatch: 'x'.repeat(2_048)}}),
      {kind, message: 'BIND'}, 'exactly at the bound');
  }
  for (const kind of ['exceeds_bound', 'intent_unresolved', 'unexplained_empty_catalog', 'explicit_constraint_unavailable'])
    assert.throws(() => hostCatalogRefusal({catalog_refusal: {schema: 1, kind, message: 'BIND', message_after_dispatch: 'AFTER'}}),
      error => error.code === 'catalog_refusal_invalid', kind);
  assert.equal(hostRefusalAfterDispatch({schema: 1, candidates: []}), null);
  assert.equal(hostRefusalAfterDispatch(null), null);
});

test('8a D-K6: after only a verified pre-dispatch failure the bind-time sentence stays (nothing reached a model)', async t => {
  const dir = await fixture(t);
  const request = task(dir, 'Explain one function after a quota rejection');
  let rejected = false; const dispatched = [];
  const runtime = await createRCCRuntime({stateDir: join(dir, 'pre-dispatch'),
    catalog: async value => rejected ? pinsRefusal('claude_pins_unverified') : catalog(value, routingRows()),
    plan: async () => plan(request, [graded('n', 'standard')]),
    execute: async ticket => { dispatched.push(ticket.candidate_id); rejected = true; return quotaRejected(ticket); },
    verifyTask: taskVerdict});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  const held = await wait(runtime, request);
  assert.equal(held.state, 'held'); assert.equal(held.error, 'catalog_failed');
  assert.deepEqual(held.refusal, {kind: 'claude_pins_unverified', message: 'BIND'});
  assert.equal(dispatched.length, 1);
});

// ---- Item I (S6-L37) -----------------------------------------------------------------------------------------------

const PIN = 'native_claude_pin_refused';
const ACCOUNT_A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', ACCOUNT_B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const ACCOUNT_CODEX = 'c0dexacc-0003-4c4c-8c8c-000000000003';
// The shapes of scripts/fixtures/openclaw-rcc-model-unavailable.test.mjs: rows per catalog call, execute per ticket.
function pinRow(account, {scope = 'read_only', codex = false, model = codex ? 'gpt-6-astra' : 'claude-fable-5-1',
                          effort = 'max', instance = !codex} = {}) {
  const now = Date.now(), family = codex ? 'openai_codex' : 'anthropic_shared';
  const id = 'cfg-' + sha([codex ? 'codex' : 'claude', account, model, effort, scope, instance ? family + '@' + account : ''].join('\n')).slice(0, 32);
  return {id, surface: codex ? 'codex' : 'claude', transport: codex ? 'codex_app_server' : 'claude_cli', account_id: account,
    model, effort, tools: scope === 'read_only' ? ['read', 'execute'] : ['read', 'write', 'execute'], scope,
    permission_profile: scope, quota_pool: instance ? family + '@' + account : family, ...(instance ? {pool_family: family} : {}),
    allowed_paths: scope === 'workspace_write' ? ['**'] : [], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: .7,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const PIN_TIERS = {'claude-fable-5-1': 'frontier', 'claude-opus-5-5': 'workhorse', 'gpt-6-astra': 'frontier'};
const pinBase = ticket => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
  candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
  acknowledged_config: null, observed_config: null, native_receipt: '/private/fixture/receipt-' + ticket.attempt_id,
  usage: {input_tokens: 0, output_tokens: 0}});
/** What the adapter reports for a pin-guard refusal (its own check at its start, or a guard of execute()): failed,
 * not dispatched, no effects, a receipt, nothing staged, in either scope and with no write attestation. */
const pinRefused = (ticket, extra = {}) => ({...pinBase(ticket), status: 'failed', dispatch_stage: 'not_dispatched',
  side_effects: 'none', output: null, execution_verified: false, task_verified: false, task_quality: 'unverified',
  parity_state: 'unverified', error: PIN, native_summary: null, ...extra});
const pinAnswered = ticket => ({...pinBase(ticket), acknowledged_config: ticket.selected_config, status: 'succeeded',
  dispatch_stage: 'dispatched', side_effects: ticket.selected_config.scope === 'workspace_write' ? 'confirmed' : 'none',
  output: 'done', execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
  native_summary: JSON.stringify({node: ticket.node_id})});
/** One task on a host-planned runtime. `rows(call)`: the catalog's rows at its n-th call, or a refusal object.
 * `execute(ticket, n)`: the n-th ticket's record. */
async function pinTask(t, {write = false, attempts = 2, rows, execute, nodes = null, final = null, catalogDelayMs = 0}) {
  const dir = await fixture(t);
  const policyText = 'Pin refusal fixture policy: candidates do not grant authority.';
  const text = write ? 'Fix the typo in README.md' : 'What does the interval rule in this workspace mean?';
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: !write, owner_policy: null};
  const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: attempts, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  const tickets = [], catalogs = [];
  // `nodes` ([id, dependencies] pairs, with `final`): an injected plan of host-resolved nodes (Core binds each by
  // the one admission law, as it binds the node of its own plan); without it the host's own one-node plan.
  const planned = nodes === null ? {hostAutoPlan: true} : {plan: async () => ({schema: 1, task_id: value.task_id,
    request_sha256: value.request_sha256, final_node_id: final, nodes: nodes.map(([id, dependencies, candidateID]) => ({id,
      ...(candidateID ? {candidate_id: candidateID} : {}),
      instruction: text, dependencies, kind: 'agent', scope: write ? 'workspace_write' : 'read_only',
      owned_paths: write ? ['**'] : [], context_refs: []}))})};
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 4, maximumReadWorkersPerPool: 2,
    ...planned,
    catalog: async () => {
      if (catalogDelayMs) await new Promise(resolve => setTimeout(resolve, catalogDelayMs));
      const answer = rows(catalogs.length + 1);
      if (!Array.isArray(answer)) { catalogs.push(null); return answer; }
      catalogs.push(answer.map(r => r.id));
      return {schema: 1, task_id: value.task_id, request_sha256: value.request_sha256, candidates: answer,
        model_tiers: Object.fromEntries(Object.entries(PIN_TIERS).filter(([model]) => answer.some(r => r.model === model))),
        owner_scope: write ? 'workspace_write' : 'read_only', chat_lane_eligible: false,
        request_class: write ? 'writer' : 'readonly_lookup'}; },
    execute: async ticket => { tickets.push({...ticket, catalogs_before: catalogs.length}); return execute(ticket, tickets.length); },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(value);
  const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
  return {done, tickets, catalogs, child: runtime._load(value.task_id).children[0]};
}
const three = scope => [pinRow(ACCOUNT_A, {scope}), pinRow(ACCOUNT_B, {scope}), pinRow(ACCOUNT_CODEX, {codex: true, scope})];

test('8a I N-1, N-2, N-7: a pin-guard refusal is uncharged and re-resolves to another row of a refreshed catalog, in either scope', async t => {
  for (const write of [false, true]) {
    const scope = write ? 'workspace_write' : 'read_only';
    const run = await pinTask(t, {write, attempts: 1, rows: () => three(scope),
      execute: (ticket, n) => n === 1 ? pinRefused(ticket) : pinAnswered(ticket)});
    assert.equal(run.done.state, 'returned_unverified', `${scope}: ${run.done.error}`);
    assert.equal(run.tickets.length, 2, scope);
    assert.equal(run.child.attempt_history[0].state, 'verified_not_dispatched', scope);
    assert.equal(run.child.attempt_history[0].error, PIN, scope);
    assert.match(run.child.routing_decision.reason, /^re_resolved_after:native_claude_pin_refused;/, scope);
    assert.ok(run.child.avoided_candidate_ids.includes(run.tickets[0].candidate_id), `${scope}: the refused row is avoided`);
    assert.equal(run.child.re_resolutions, 1, scope);
    // N-7: the second ticket comes from the catalog refreshed after the refusal, never the bound one, never the refused row.
    assert.ok(run.tickets[1].catalogs_before > run.tickets[0].catalogs_before, `${scope}: the catalog was refreshed before the second ticket`);
    assert.ok(run.catalogs[run.tickets[1].catalogs_before - 1].includes(run.tickets[1].candidate_id), `${scope}: a row of the fresh catalog`);
    assert.notEqual(run.tickets[1].candidate_id, run.tickets[0].candidate_id, scope);
    assert.equal(run.tickets[1].selected_config.scope, scope);
  }
});

test('8a I N-3: one pin re-resolution per node: a second refusal holds the node and the task with the reason', async t => {
  const run = await pinTask(t, {attempts: 3, rows: () => three('read_only'), execute: ticket => pinRefused(ticket)});
  assert.equal(run.tickets.length, 2, 'never bounced to a third row');
  assert.equal(run.done.state, 'held'); assert.equal(run.done.error, PIN);
  assert.equal(run.child.state, 'held'); assert.equal(run.child.hold_reason, PIN);
  assert.equal(run.child.re_resolutions, 1);
  assert.deepEqual(run.child.attempt_history.map(entry => [entry.state, entry.error]),
    [['verified_not_dispatched', PIN], ['verified_not_dispatched', PIN]]);
});

test('8a I N-4: the refreshed catalog decides: another pool runs, a refused catalog holds with its sentence', async t => {
  // After the refusal the host lists no Claude row (its pins do not verify): the node runs on Codex.
  const moved = await pinTask(t, {attempts: 1,
    rows: call => call === 1 ? three('read_only') : [pinRow(ACCOUNT_CODEX, {codex: true})],
    execute: (ticket, n) => n === 1 ? pinRefused(ticket) : pinAnswered(ticket)});
  assert.equal(moved.done.state, 'returned_unverified', moved.done.error);
  assert.deepEqual(moved.tickets.map(x => x.selected_config.surface), ['claude', 'codex']);
  // The request admits only Claude and the pins fail: the host refuses the refreshed catalog. Nothing reached a
  // model, so the bind-time sentence is the one shown (item D).
  const refusal = {catalog_refusal: {schema: 1, kind: 'claude_pins_unverified', message: 'BIND', message_after_dispatch: 'AFTER'}};
  const held = await pinTask(t, {attempts: 1, rows: call => call === 1 ? three('read_only') : refusal,
    execute: ticket => pinRefused(ticket)});
  assert.equal(held.done.state, 'held'); assert.equal(held.done.error, 'catalog_failed');
  assert.deepEqual(held.done.refusal, {kind: 'claude_pins_unverified', message: 'BIND'});
  assert.equal(held.tickets.length, 1);
});

test('8a I N-5: a node no other row can take after a pin-guard refusal is held with the reason', async t => {
  // The fresh catalog lists only the refused row (the pins verify again): it is avoided, as in every re-resolution.
  const run = await pinTask(t, {rows: () => [pinRow(ACCOUNT_A)], execute: ticket => pinRefused(ticket)});
  assert.equal(run.done.state, 'held'); assert.equal(run.done.error, PIN);
  assert.equal(run.tickets.length, 1);
});

test('8a I N-6: the reason is accepted only on a not-dispatched, no-effect, unstaged record of a Claude CLI row', async t => {
  for (const [label, rows, record] of [
    ['a dispatched record', () => three('read_only'), ticket => pinRefused(ticket, {dispatch_stage: 'dispatched'})],
    ['a succeeded record', () => three('read_only'), ticket => ({...pinAnswered(ticket), error: PIN})],
    ['possible side effects', () => three('read_only'), ticket => pinRefused(ticket, {side_effects: 'possible'})],
    ['a Codex row', () => [pinRow(ACCOUNT_CODEX, {codex: true}), pinRow(ACCOUNT_A)], ticket => pinRefused(ticket)]]) {
    const run = await pinTask(t, {rows, execute: (ticket, n) => n === 1 ? record(ticket) : pinAnswered(ticket)});
    assert.equal(run.done.state, 'effects_uncertain', `${label}: ${run.done.error}`);
    assert.equal(run.done.error, 'execution_receipt_invalid', label);
    assert.equal(run.tickets.length, 1, label);
  }
});

test('8a I N-8: every other opaque pre-dispatch failure is still held: no refresh, no other row', async t => {
  for (const error of ['native_pre_dispatch_failed', 'native_authorization_refused']) {
    const run = await pinTask(t, {attempts: 3, rows: () => three('read_only'),
      execute: ticket => pinRefused(ticket, {error})});
    assert.equal(run.done.state, 'held', error); assert.equal(run.done.error, error, error);
    assert.equal(run.tickets.length, 1, error);
    assert.equal(run.catalogs.length, run.tickets[0].catalogs_before, `${error}: no catalog call after the refusal`);
    assert.equal(run.child.hold_reason, error);
  }
});

test('8a I N-9: after a pin-guard refusal of a later node, a refused refresh still delivers the earlier answer (review gap2-2)', async t => {
  const dir = await fixture(t);
  const request = task(dir, 'Explain two functions (pin refusal at the second)');
  const executed = []; let refused = false;
  const runtime = await createRCCRuntime({stateDir: join(dir, 'two'),
    catalog: async value => refused ? pinsRefusal('claude_pins_unverified') : catalog(value, routingRows()),
    plan: async () => plan(request, [graded('a', 'standard'), graded('b', 'standard', {dependencies: ['a']})], 'b'),
    execute: async ticket => { executed.push(ticket.node_id);
      if (ticket.node_id !== 'b') return execution(ticket);
      refused = true;
      return execution(ticket, {status: 'failed', dispatch_stage: 'not_dispatched', side_effects: 'none', output: null,
        execution_verified: false, task_verified: false, task_quality: 'unverified', error: PIN,
        acknowledged_config: null, observed_config: null, native_summary: null}); },
    verifyTask: taskVerdict});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  const done = await wait(runtime, request);
  const seen = JSON.stringify({state: done.state, error: done.error, refusal: done.refusal ?? null, output: done.result?.output ?? null});
  assert.equal(done.state, 'returned_unverified', seen); assert.equal(done.error, PIN, seen);
  assert.equal(done.refusal ?? null, null, `a delivered answer carries no refusal: ${seen}`);
  assert.equal(done.result?.output, 'a: a returned', seen);
  assert.deepEqual(executed, ['a', 'b']);
  // Nothing completed (one node): the whole task holds with the refusal's own sentence, the bind-time one (no
  // attempt reached a model), as before.
  const single = task(dir, 'Explain one function (pin refusal, then a refused refresh)');
  let refusedOnce = false;
  const alone = await createRCCRuntime({stateDir: join(dir, 'one'),
    catalog: async value => refusedOnce ? pinsRefusal('claude_pins_unverified') : catalog(value, routingRows()),
    plan: async () => plan(single, [graded('n', 'standard')]),
    execute: async ticket => { refusedOnce = true;
      return execution(ticket, {status: 'failed', dispatch_stage: 'not_dispatched', side_effects: 'none', output: null,
        execution_verified: false, task_verified: false, task_quality: 'unverified', error: PIN,
        acknowledged_config: null, observed_config: null, native_summary: null}); },
    verifyTask: taskVerdict});
  t.after(async () => { await alone.close(); });
  await alone.submit(single);
  const held = await wait(alone, single);
  assert.equal(held.state, 'held', held.error); assert.equal(held.error, 'catalog_failed');
  assert.deepEqual(held.refusal, {kind: 'claude_pins_unverified', message: 'BIND'});
});

test('8a I N-10: a node held for the pin stops new admissions, like every held pre-dispatch failure', async t => {
  // Review gap2-3 and I-1: timers fix the schedule, so the post-refresh admission check itself decides node b (no
  // microtask race). Every catalog call takes 100 ms and c's answer 300 ms. Wave 1: c runs on the bind row; a
  // spreads to the other account's row and is refused there, then (after c's answer) is re-resolved to the bind row.
  // Wave 2: a's second ticket answers its refusal after 50 ms; b, ready (c answered), cannot lease the bind row, moves
  // to the row a left and is in its own 100 ms refresh when a is held, so b meets the held node at its post-refresh
  // admission check and is never admitted. c's answer is delivered (returned_unverified with the reason as error).
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  for (const error of [PIN, 'native_pre_dispatch_failed']) {
    let refusals = 0;
    const run = await pinTask(t, {attempts: 3, rows: () => [pinRow(ACCOUNT_A), pinRow(ACCOUNT_B)], catalogDelayMs: 100,
      nodes: [['c', []], ['a', []], ['b', ['c']], ['z', ['a', 'b']]], final: 'z',
      execute: async ticket => {
        if (ticket.node_id === 'c') { await sleep(300); return pinAnswered(ticket); }
        if (ticket.node_id === 'a') { if (refusals++ > 0) await sleep(50); return pinRefused(ticket, {error}); }
        return pinAnswered(ticket);
      }});
    const seen = `${error}: ${JSON.stringify({state: run.done.state, error: run.done.error,
      tickets: run.tickets.map(x => x.node_id), output: run.done.result?.output ?? null})}`;
    assert.deepEqual(run.tickets.map(x => x.node_id).sort(), error === PIN ? ['a', 'a', 'c'] : ['a', 'c'],
      `node b is never admitted; ${seen}`);
    // As openclaw-rcc-partial-contract.test.mjs:198-207: a held node beside a completed one delivers that answer.
    assert.equal(run.done.state, 'returned_unverified', seen); assert.equal(run.done.error, error, seen);
    assert.equal(run.done.result?.output, 'c: done', seen);
  }
});

test('8a I N-11 (review I-2): a planner-bound node whose repair fails after a pin-guard refusal is held with the reason', async t => {
  // The injected planner answers its repair with the same plan (the refused row kept), so the repair fails.
  const [rowA, rowB] = [pinRow(ACCOUNT_A).id, pinRow(ACCOUNT_B).id];
  const alone = await pinTask(t, {attempts: 3, rows: () => [pinRow(ACCOUNT_A), pinRow(ACCOUNT_B)],
    nodes: [['n', [], rowA]], final: 'n', execute: ticket => pinRefused(ticket)});
  assert.equal(alone.done.state, 'held', alone.done.error); assert.equal(alone.done.error, PIN, alone.done.error);
  assert.equal(alone.tickets.length, 1, 'the refused row is not dispatched again');
  // Review gap2-2: beside an earlier answer only the node is held, and the answer is delivered.
  const beside = await pinTask(t, {attempts: 3, rows: () => [pinRow(ACCOUNT_A), pinRow(ACCOUNT_B)],
    nodes: [['a', [], rowB], ['b', ['a'], rowA]], final: 'b',
    execute: ticket => ticket.node_id === 'a' ? pinAnswered(ticket) : pinRefused(ticket)});
  assert.equal(beside.done.state, 'returned_unverified', beside.done.error); assert.equal(beside.done.error, PIN, beside.done.error);
  assert.equal(beside.done.result?.output, 'a: done');
  assert.deepEqual(beside.tickets.map(x => x.node_id), ['a', 'b']);
});

test('8a I N-12 (review gap2-2): a later node no other row can take after a pin-guard refusal leaves the earlier answer delivered', async t => {
  const run = await pinTask(t, {attempts: 3, rows: () => [pinRow(ACCOUNT_A)], nodes: [['a', []], ['b', ['a']]], final: 'b',
    execute: ticket => ticket.node_id === 'a' ? pinAnswered(ticket) : pinRefused(ticket)});
  assert.equal(run.done.state, 'returned_unverified', run.done.error); assert.equal(run.done.error, PIN, run.done.error);
  assert.equal(run.done.result?.output, 'a: done');
  assert.deepEqual(run.tickets.map(x => x.node_id), ['a', 'b']);
});

test('8a I N-13 (review gap2-1, gap2-2): a best-effort route test with a route held for the pin settles with its partial', async t => {
  // What it tests: a best-effort route test whose first Claude route is refused once by the pin check and cannot be
  // re-resolved (the catalog has one Claude row). Its node is held for the pin beside the Codex route's answer
  // (gap2-2: the node, never the whole task), and `continuing` stops for that held node (gap2-1), so the run settles
  // with the Codex answer as its partial while the second Claude route is still queued behind the account's exclusive
  // lease. Without the stop (mutant i-c8) the scheduler never settles and runtime.wait times out. N-14 is the
  // decision's own scenario (re-resolved to a second Claude row and refused again), N-15 a held pre-dispatch failure.
  const dir = await fixture(t);
  const routes = [{surface: 'codex', instruction: 'Explain the split rule.'}, {surface: 'claude', instruction: 'Explain the interval rule.'},
    {surface: 'claude', instruction: 'Explain the merge rule.'}];
  const policyText = 'Route-all fixture policy: candidates do not grant authority.';
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: true, owner_policy: null, explicit_routes: routes, explicit_routes_best_effort: true};
  const text = 'Route these three';
  const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'explicit_routing_test',
    material_refs: [], budget: {max_attempts: 3, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  const tickets = [];
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), hostAutoPlan: true, maximumWorkers: 4,
    maximumReadWorkersPerPool: 4,
    catalog: async () => catalog(value, [
      candidate('route-claude', 'claude', 'anthropic_shared', {model: 'claude-fable-5-1', effort: 'max', tools: ['read', 'execute']}),
      candidate('route-codex', 'codex', 'openai_codex', {model: 'gpt-6-astra', effort: 'ultra', tools: ['read', 'execute']})], {
      model_tiers: {'claude-fable-5-1': 'frontier', 'gpt-6-astra': 'frontier'},
      native_reference_efforts: {claude: {'claude-fable-5-1': 'max'}, codex: {'gpt-6-astra': 'ultra'}},
      reference_models: {anthropic_shared: ['claude-fable-5-1'], openai_codex: ['gpt-6-astra']},
      owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'explicit_route'}),
    execute: async ticket => { tickets.push(ticket.node_id);
      return ticket.node_id === 'requested-2' ? pinRefused(ticket) : pinAnswered(ticket); },
    verifyTask: ({task: current}) => ({schema: 1, task_id: current.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(value);
  const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 8_000});
  const seen = JSON.stringify({state: done.state, error: done.error, tickets, output: done.result?.output ?? null});
  assert.equal(done.state, 'returned_unverified', seen); assert.equal(done.error, PIN, seen);
  assert.ok(String(done.result?.output ?? '').includes('done'), `the Codex route's answer is delivered: ${seen}`);
  assert.ok(tickets.includes('requested-1') && tickets.includes('requested-2') && !tickets.includes('requested-3'),
    `the queued Claude route is never admitted: ${seen}`);
});

/** Review gap2-1 (round 2): a best-effort route-all test on one Claude account, whose lease is exclusive: a Codex
 * route and two Claude routes. `claude`: the catalog's Claude rows ([id, model]); `refuse(ticket)`: what route
 * requested-2 (the first Claude route) records at each of its tickets; every other ticket answers. */
async function bestEffortRouteAll(t, claude, refuse) {
  const dir = await fixture(t);
  const routes = [{surface: 'codex', instruction: 'Explain the split rule.'}, {surface: 'claude', instruction: 'Explain the interval rule.'},
    {surface: 'claude', instruction: 'Explain the merge rule.'}];
  const policyText = 'Route-all fixture policy: candidates do not grant authority.';
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: true, owner_policy: null, explicit_routes: routes, explicit_routes_best_effort: true};
  const text = 'Route these three';
  const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'explicit_routing_test',
    material_refs: [], budget: {max_attempts: 3, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  const tickets = [], models = [...new Set(claude.map(([, model]) => model))];
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), hostAutoPlan: true, maximumWorkers: 4,
    maximumReadWorkersPerPool: 4,
    catalog: async () => catalog(value, [
      ...claude.map(([id, model]) => candidate(id, 'claude', 'anthropic_shared', {model, effort: 'max', tools: ['read', 'execute']})),
      candidate('route-codex', 'codex', 'openai_codex', {model: 'gpt-6-astra', effort: 'ultra', tools: ['read', 'execute']})], {
      model_tiers: {...Object.fromEntries(models.map(model => [model, 'frontier'])), 'gpt-6-astra': 'frontier'},
      native_reference_efforts: {claude: Object.fromEntries(models.map(model => [model, 'max'])), codex: {'gpt-6-astra': 'ultra'}},
      reference_models: {anthropic_shared: models, openai_codex: ['gpt-6-astra']},
      owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'explicit_route'}),
    execute: async ticket => { tickets.push([ticket.node_id, ticket.candidate_id]);
      return ticket.node_id === 'requested-2' ? refuse(ticket) : pinAnswered(ticket); },
    verifyTask: ({task: current}) => ({schema: 1, task_id: current.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(value);
  const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 8_000});
  return {done, tickets, seen: JSON.stringify({state: done.state, error: done.error, tickets, output: done.result?.output ?? null})};
}

test('8a I N-14 (review gap2-1, round 2): best-effort route-all, two Claude rows on one account: the first Claude route refused, re-resolved to the second row and refused again, a third route queued, settles with its partial', async t => {
  const run = await bestEffortRouteAll(t, [['route-claude', 'claude-fable-5-1'], ['route-claude-b', 'claude-fable-5-1']],
    ticket => pinRefused(ticket));
  const refused = run.tickets.filter(([node]) => node === 'requested-2').map(([, candidateID]) => candidateID);
  assert.equal(run.done.state, 'returned_unverified', run.seen); assert.equal(run.done.error, PIN, run.seen);
  assert.ok(String(run.done.result?.output ?? '').includes('done'), `the Codex route's answer is delivered: ${run.seen}`);
  assert.deepEqual([...refused].sort(), ['route-claude', 'route-claude-b'],
    `refused on one Claude row, re-resolved once to the other and refused there again: ${run.seen}`);
  assert.ok(!run.tickets.some(([node]) => node === 'requested-3'), `the queued Claude route is never admitted: ${run.seen}`);
});

test('8a I N-15 (review gap2-1, round 2): a best-effort route test with a route held for a pre-dispatch failure settles with its partial', async t => {
  const run = await bestEffortRouteAll(t, [['route-claude', 'claude-fable-5-1']],
    ticket => pinRefused(ticket, {error: 'native_pre_dispatch_failed'}));
  assert.equal(run.done.state, 'returned_unverified', run.seen); assert.equal(run.done.error, 'native_pre_dispatch_failed', run.seen);
  assert.ok(String(run.done.result?.output ?? '').includes('done'), `the Codex route's answer is delivered: ${run.seen}`);
  assert.equal(run.tickets.filter(([node]) => node === 'requested-2').length, 1, `held at once, never re-resolved: ${run.seen}`);
  assert.ok(!run.tickets.some(([node]) => node === 'requested-3'), `the queued Claude route is never admitted: ${run.seen}`);
});
