// Release 8a (BRIEF-8A, DESIGN-8A): Core's part of the fixes left over from the stage 6 reviews.
// Item B (P3-3): a bound catalog that offers no provider row at all (only the local worker row, which the law did
// not let answer alone) is held as an empty catalog is, `no_routable_candidate:<the host's exclusion reasons>`, so
// the App and the CLI name the pin failure or the used-up usage; every other hold keeps its reason.
// Item D (PR2-9): a pins refusal met at a catalog refresh after an attempt of the task reached a model holds with the
// host's refresh-time sentence (`message_after_dispatch`), never with "no model was run"; before any attempt reached
// a model (and after only verified pre-dispatch failures) the bind-time sentence stays. The continuation refresh
// holds with the sentence too (before: a bare code).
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
