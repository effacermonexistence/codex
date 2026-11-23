// Release 3c (IMPLEMENT-BRIEF-3C part D): an explained catalog refusal reaches
// the owner. The host's `rcc-catalog` answers an unresolved model reading (and
// the two explained builder failures) with {catalog_refusal: {schema, kind,
// message}} instead of exiting non-zero; Core ends an unresolved reading as a
// terminal `failed` (`intent_unresolved`) carrying the sentence as the public
// `refusal`, with no child, no executor call, no quota lease and no plan. The
// two builder failures keep their end state (held, catalog_failed) and carry
// their sentence. A real held catalog failure without a refusal is unchanged.
// Real durable runtime with fake host callbacks: no provider, model or HOME.
import './local-model-fixture.mjs';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { chmod, mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createRCCRuntime, hostCatalogRefusal, hostContextFingerprint } from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';
import { nativeOperation } from '../../Resources/openclaw-os1-bridge/rcc-plugin.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const policyText = 'RCC catalog refusal fixture policy.';
const SENTENCE = 'claude-sonnet-5는 OS-1에 등록된 모델이 아니야. 등록된 sonnet 모델: claude-sonnet-5-5. 버전까지 정확히 말해 줘.';
async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-refusal-fixture-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  return dir;
}
function task(dir, request, mode = 'auto') {
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: null, require_read_only: true, owner_policy: null};
  return {schema: 1, task_id: 'task-' + randomUUID(), request, request_sha256: sha(request), objective: request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode, material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
}
async function run(t, dir, request, catalogValue) {
  const calls = {catalog: 0, plan: 0, execute: 0};
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state-' + randomUUID()),
    catalog: async () => { calls.catalog++; if (catalogValue instanceof Error) throw catalogValue; return catalogValue; },
    plan: async () => { calls.plan++; throw Error('no plan expected'); },
    execute: async () => { calls.execute++; throw Error('no dispatch expected'); }});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  const done = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 10_000});
  return {done, calls, runtime};
}
const refusal = (kind, message) => ({catalog_refusal: {schema: 1, kind, message}});

test('part D: an unresolved model reading ends failed/intent_unresolved with the sentence, nothing dispatched', async t => {
  const dir = await fixture(t);
  const request = task(dir, '소네트 5로 돌려. 오늘 일정 정리해 줘');
  const {done, calls} = await run(t, dir, request, refusal('intent_unresolved', SENTENCE));
  assert.equal(done.state, 'failed');
  assert.equal(done.error, 'intent_unresolved');
  assert.deepEqual(done.refusal, {kind: 'intent_unresolved', message: SENTENCE});
  assert.deepEqual(done.children, []);
  assert.equal(done.result, null);
  assert.deepEqual(calls, {catalog: 1, plan: 0, execute: 0});
});

test('part D: the two explained builder failures keep held/catalog_failed and carry their sentence', async t => {
  const dir = await fixture(t);
  for (const [kind, message] of [['exceeds_bound', 'RCC native catalog exceeds bounded capacity; no profiles discarded'],
    ['unexplained_empty_catalog', 'RCC native catalog has no configured profile for the admitted providers']]) {
    const {done, calls} = await run(t, dir, task(dir, 'What does the interval rule mean?'), refusal(kind, message));
    assert.equal(done.state, 'held', kind);
    assert.equal(done.error, 'catalog_failed', kind);
    assert.deepEqual(done.refusal, {kind, message}, kind);
    assert.deepEqual([calls.plan, calls.execute], [0, 0], kind);
  }
});

test('stage 6b S6-L17: a request only Claude could serve while the pins do not verify is held/catalog_failed with the pin sentence', async t => {
  const dir = await fixture(t);
  const message = 'The pinned Claude CLI did not verify, so OS-1 did not run Claude. No model was run. OS-1 checks the pins again ' +
    'shortly; if they keep failing they must be re-pinned (os1 doctor names the repair). Reason: Claude CLI pins not verified; ' +
    'Claude is not run (claude pin 2.1.290: sha256 mismatch)';
  const {done, calls} = await run(t, dir, task(dir, 'claude-opus-5-5로 이 문단 다듬어 줘'), refusal('claude_pins_unverified', message));
  assert.equal(done.state, 'held');
  assert.equal(done.error, 'catalog_failed');
  assert.deepEqual(done.refusal, {kind: 'claude_pins_unverified', message});
  assert.deepEqual(done.children, []);
  assert.deepEqual([calls.catalog, calls.plan, calls.execute], [1, 0, 0]);
  assert.deepEqual(hostCatalogRefusal(refusal('claude_pins_unverified', 'x')), {kind: 'claude_pins_unverified', message: 'x'});
});

// Release 6b fix round 2 (LEAD-DECISIONS-6 S6-L27): an exact model the owner named that the task's provider scope
// cannot run (a Codex id on the Claude tile) is an explained hold naming it, never a silent substitute.
test('stage 6b S6-L27: an exact model outside the task\'s provider scope is held/catalog_failed with a sentence naming it', async t => {
  const dir = await fixture(t);
  const message = 'gpt-5.6-sol은(는) 이 작업의 제공자(Claude)에서 실행할 수 없는 모델이라 아무 모델도 실행하지 않았어. ' +
    '그 모델로 실행하려면 그 제공자를 고르거나 Auto로 다시 보내 줘.';
  const {done, calls} = await run(t, dir, task(dir, 'gpt-5.6-sol로 돌려줘'), refusal('explicit_constraint_unavailable', message));
  assert.equal(done.state, 'held');
  assert.equal(done.error, 'catalog_failed');
  assert.deepEqual(done.refusal, {kind: 'explicit_constraint_unavailable', message});
  assert.deepEqual(done.children, []);
  assert.deepEqual([calls.catalog, calls.plan, calls.execute], [1, 0, 0]);
});

test('part D: a catalog failure with no refusal stays the plain catalog_failed hold (no refusal field)', async t => {
  const dir = await fixture(t);
  const {done} = await run(t, dir, task(dir, 'What does the interval rule mean?'), Error('native_operation_failed'));
  assert.equal(done.state, 'held');
  assert.equal(done.error, 'catalog_failed');
  assert.equal(Object.hasOwn(done, 'refusal'), false);
});

test('part D: hostCatalogRefusal reads only the exact refusal shape', () => {
  assert.equal(hostCatalogRefusal({schema: 1, candidates: []}), null);
  assert.deepEqual(hostCatalogRefusal(refusal('intent_unresolved', 'x')), {kind: 'intent_unresolved', message: 'x'});
  for (const bad of [refusal('quota_zero', 'x'), refusal('intent_unresolved', ''), {...refusal('intent_unresolved', 'x'), candidates: []},
    {catalog_refusal: {schema: 2, kind: 'intent_unresolved', message: 'x'}},
    {catalog_refusal: {schema: 1, kind: 'intent_unresolved', message: 'x', extra: 1}},
    refusal('intent_unresolved', 'y'.repeat(2049))])
    assert.throws(() => hostCatalogRefusal(bad), /catalog_refusal_invalid/);
});

test('part D: the plugin transport delivers the refusal JSON a zero-exit native catalog prints', async t => {
  // The same nativeOperation the gateway uses, against a stand-in native
  // executable that prints the host's refusal (exit 0): the JSON arrives intact.
  const dir = await fixture(t);
  const {writeFile, chmod: chmodFile} = await import('node:fs/promises');
  const native = join(dir, 'os1');
  await writeFile(native, `#!/bin/sh\nprintf '%s' '${JSON.stringify(refusal('intent_unresolved', 'unregistered model'))}'\n`, {mode: 0o700});
  await chmodFile(native, 0o700);
  const saved = {...process.env};
  t.after(() => { for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key]; Object.assign(process.env, saved); });
  process.env.OS1_RCC_STATE_ROOT = join(dir, 'state'); process.env.OS1_RCC_NATIVE_HOME = dir;
  process.env.OS1_RCC_NATIVE_PATH = native; process.env.OS1_RCC_NATIVE_SHA256 = sha(await (await import('node:fs/promises')).readFile(native));
  let value;
  try { value = await nativeOperation('rcc-catalog', {schema: 1}); }
  catch (error) { if (/native_identity|native_executable/.test(error.message)) return t.skip('native identity env differs: ' + error.message); throw error; }
  assert.deepEqual(hostCatalogRefusal(value), {kind: 'intent_unresolved', message: 'unregistered model'});
});

test('release 3c B5: the ledger keeps a valid record-only Claude CLI identity and drops a malformed one', async () => {
  const {ledgerCliIdentity} = await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  const known = {claude_cli_version: '2.1.290', claude_cli_sha256: 'a'.repeat(64), requested_model: 'claude-fable-5-1',
    reported: 'known', reported_models: ['claude-fable-5-2', 'claude-haiku-4-5-20251001'], model_substituted: true};
  assert.deepEqual(ledgerCliIdentity(known), known);
  const unknown = {claude_cli_version: 'unpinned', requested_model: 'claude-opus-5-5', reported: 'unknown'};
  assert.deepEqual(ledgerCliIdentity(unknown), {...unknown, claude_cli_sha256: null, reported_models: null});
  for (const bad of [{...known, reported: 'unknown'}, {...known, extra: 1}, {...known, claude_cli_version: 'x'},
    {...known, requested_model: 'a b'}, {...known, model_substituted: 'yes'}, null])
    assert.equal(ledgerCliIdentity(bad), null);
});

// Release 3c fix F1 (REVIEW-BD M1): `cli_identity` is strictly record-only. A finished Claude attempt whose identity is
// malformed is delivered exactly as the same receipt without the field: the receipt stands, the task returns its answer,
// `execution_verified` stays true, and the routing ledger records `cli_identity_dropped` instead of an identity.
test('release 3c fix F1: a malformed cli_identity never refuses a finished attempt; delivery and the ledger as without it', async t => {
  const dir = await fixture(t);
  const sha256 = text => createHash('sha256').update(text).digest('hex');
  const now = Date.now();
  const claudeRow = {id: 'fable-max', surface: 'claude', transport: 'claude_cli', account_id: 'account-1', model: 'claude-fable-5-1',
    effort: 'max', tools: ['read', 'execute'], scope: 'read_only', permission_profile: 'read_only', quota_pool: 'anthropic_shared',
    allowed_paths: [], configuration_sha256: sha256('config:fable-max'), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 60_000, quota_remaining_fraction: 0.7,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 60_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
  const catalogOf = request => ({schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, candidates: [claudeRow],
    model_tiers: {'claude-fable-5-1': 'frontier'}, owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'readonly_lookup'});
  const valid = {claude_cli_version: '2.1.290', claude_cli_sha256: 'a'.repeat(64), requested_model: 'claude-fable-5-1',
    reported: 'known', reported_models: ['claude-fable-5-1'], model_substituted: false};
  const ids = n => Array.from({length: n}, (_, i) => 'claude-model-' + i);
  const cases = [['absent', undefined], ['null', null], ['valid', valid],
    ['empty object', {}], ['reported id with @', {...valid, reported_models: ['claude-fable-5-1@max']}],
    ['reported id with /', {...valid, reported_models: ['anthropic/claude-fable-5-1']}],
    ['requested id with a space', {...valid, requested_model: 'claude fable'}], ['9 reported ids', {...valid, reported_models: ids(9)}],
    ['unknown key', {...valid, binary_path: '/x'}], ['a string', 'claude'], ['an array', [valid]]];
  const seen = {};
  for (const [label, identity] of cases) {
    const stateDir = join(dir, 'state-' + randomUUID());
    const runtime = await createRCCRuntime({stateDir, maximumWorkers: 2, maximumReadWorkersPerPool: 2, hostAutoPlan: true,
      catalog: async value => catalogOf(value),
      execute: async ticket => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
        candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
        acknowledged_config: ticket.selected_config, observed_config: null, status: 'succeeded', dispatch_stage: 'dispatched',
        side_effects: 'none', output: 'the answer', execution_verified: true, task_verified: false, task_quality: 'execution_only',
        parity_state: 'unverified', native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 4, output_tokens: 2},
        native_summary: JSON.stringify({node: ticket.node_id}), ...(identity === undefined ? {} : {cli_identity: identity})}),
      verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null, parity_state: 'unverified',
        reason: 'fixture_no_parent_checker'})});
    const request = task(dir, 'What does the interval rule in this workspace mean?');
    await runtime.submit(request);
    const done = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 20_000});
    await runtime.close();
    assert.equal(done.state, 'returned_unverified', `${label}: ${done.error}`);
    assert.equal(done.result?.output, 'the answer', label);
    assert.equal(done.result?.execution_verified, true, label);
    assert.equal(done.children.length, 1, label);
    // The public delivery is identical to the one without the field (ids and times aside).
    const shape = value => JSON.stringify(value, (key, v) => /(^|_)(id|ids|at_ms|sha256|revision|receipt)$/.test(key) ? undefined : v);
    seen[label] = shape({state: done.state, error: done.error, result: done.result, children: done.children.map(c => ({...c, attempt_history: undefined}))});
    const ledger = (await readFile(join(stateDir, 'routing-ledger', 'routing-ledger.jsonl'), 'utf8')).trim().split('\n').map(line => JSON.parse(line));
    assert.equal(ledger.length, 1, label);
    assert.equal(ledger[0].execution_verified, true, label);
    if (label === 'valid') assert.deepEqual(ledger[0].cli_identity, valid);
    else if (['absent', 'null'].includes(label)) assert.ok(!('cli_identity' in ledger[0]) && !('cli_identity_dropped' in ledger[0]), label);
    else assert.ok(!('cli_identity' in ledger[0]) && ledger[0].cli_identity_dropped === 'invalid', label);
  }
  for (const [label] of cases) assert.equal(seen[label], seen.absent, `${label}: delivered exactly as without cli_identity`);
});
