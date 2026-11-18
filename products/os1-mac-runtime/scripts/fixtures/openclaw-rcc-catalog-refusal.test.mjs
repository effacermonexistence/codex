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
import { chmod, mkdtemp, rm } from 'node:fs/promises';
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
