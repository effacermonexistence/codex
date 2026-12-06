// Release 7b (brief task 2): a named Codex speed that cannot run here (T6-T10) ends the task `failed` with the error
// `explicit_constraint_unavailable` and its sentence, never `held · catalog_failed`. 7a's fixtures stopped at the
// builder's throw; the installed path (os1 rcc-catalog -> Core -> os1 run) held such tasks. This file runs the real
// Core (rcc-runtime.mjs) on the exact bytes the host prints (stage7b-service-tier-refusals.json, which the Swift slice-C
// fixture checks against the builder and the host's snapshot rules), and reads the host's one mapping in main.swift.
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createRCCRuntime, hostCatalogRefusal, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const sha = text => createHash('sha256').update(text).digest('hex');
const GOLDEN = JSON.parse(readFileSync(join(here, 'stage7b-service-tier-refusals.json'), 'utf8'));
const policyText = 'Release 7b fixture policy: candidates do not grant authority.';

async function run(t, catalogValue, text = 'opus fast로 돌려. 안녕이라고만 답해줘.') {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-7b-refusal-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: null, require_read_only: true, owner_policy: null};
  const request = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  let executed = 0;
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 2, maximumReadWorkersPerPool: 2,
    hostAutoPlan: true, catalog: async () => structuredClone(catalogValue),
    execute: async () => { executed += 1; throw new Error('no model may run on a refused catalog'); },
    verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture'})});
  try {
    await runtime.submit(request);
    const done = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 20_000});
    return {done, executed};
  } finally { await runtime.close(); }
}

test('7b: T6, T7 and T9 bytes end failed · explicit_constraint_unavailable with the sentence, no model run', async t => {
  assert.equal(GOLDEN.refusals.length >= 3, true);
  for (const row of GOLDEN.refusals) {
    const {done, executed} = await run(t, JSON.parse(row.bytes), row.request);
    assert.equal(executed, 0, `${row.label}: nothing executed`);
    assert.equal(done.state, GOLDEN.snapshot.state, `${row.label}: state`);
    assert.equal(done.error, GOLDEN.snapshot.error, `${row.label}: error`);
    assert.deepEqual(done.refusal, {kind: 'explicit_constraint_unavailable', message: row.message}, `${row.label}: refusal`);
    assert.deepEqual(done.children, GOLDEN.snapshot.children, `${row.label}: no child`);
    assert.equal(done.result ?? null, GOLDEN.snapshot.result, `${row.label}: no result`);
  }
});

test('7b: release 6b\'s refusal of the same kind (no flag) keeps its hold; the flag is only for that kind', async t => {
  const row = GOLDEN.refusals[0], plain = JSON.parse(row.bytes);
  delete plain.catalog_refusal.terminal;
  const held = await run(t, plain);
  assert.equal(held.done.state, 'held'); assert.equal(held.done.error, 'catalog_failed');
  assert.deepEqual(held.done.refusal, {kind: 'explicit_constraint_unavailable', message: row.message});
  for (const bad of [{kind: 'claude_pins_unverified', terminal: true}, {terminal: false}, {terminal: 'yes'}]) {
    const value = JSON.parse(row.bytes); Object.assign(value.catalog_refusal, bad);
    assert.throws(() => hostCatalogRefusal(value), /catalog_refusal_invalid/, JSON.stringify(bad));
  }
  const unresolved = await run(t, {catalog_refusal: {schema: 1, kind: 'intent_unresolved', message: 'x'}});
  assert.equal(unresolved.done.state, 'failed'); assert.equal(unresolved.done.error, 'intent_unresolved');
});

test('7b: the host maps the builder\'s speed refusal to these bytes (main.swift, one place)', () => {
  const main = readFileSync(join(here, '../../Sources/OS1/main.swift'), 'utf8');
  const catchBlock = main.slice(main.indexOf('catch RCCNativeCatalogBuilder.Failure.serviceTierUnavailable(let message)'));
  assert.ok(/^[^}]*throw RCCCatalogRefusal\(kind: "explicit_constraint_unavailable", message: message, serviceTier: true\)/.test(catchBlock),
    'the speed refusal is thrown with serviceTier: true');
  assert.ok(main.includes('if serviceTier { return try RCCNativeCatalogBuilder.serviceTierRefusalData(message: message) }'),
    'RCCCatalogRefusal.data() prints serviceTierRefusalData for it');
  assert.equal((main.match(/serviceTier: true\)/g) ?? []).length, 1, 'only the speed refusal is final');
});
