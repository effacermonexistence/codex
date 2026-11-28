// Release 8a (BRIEF-8A, DESIGN-8A): Core's part of the fixes left over from the stage 6 reviews.
// Item B (P3-3): a bound catalog that offers no provider row at all (only the local worker row, which the law did
// not let answer alone) is held as an empty catalog is, `no_routable_candidate:<the host's exclusion reasons>`, so
// the App and the CLI name the pin failure or the used-up usage; every other hold keeps its reason.
// A real durable Core with temp SQLite: no provider, model, network or HOME state.
import {FIXTURE_LOCAL_MODEL} from './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import fs from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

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
