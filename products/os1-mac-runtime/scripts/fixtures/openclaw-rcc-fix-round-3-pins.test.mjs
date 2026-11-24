// Release 6b fix round 3 (LEAD-DECISIONS-6 S6-L47, S6-L52).
// S6-L47 (PR2-1, PR2-3): the pins refusal and Core's zero-model answer use one predicate, Core's. The host states a
// pins refusal (claude_pins_unverified, claude_pins_verifying) with the law facts its catalog would have carried
// (`zero_model`: routing_law, request_profile), only when the request names no model. Core takes its own zero-model
// decision on them (RCCRuntime._answerZeroModel, the same method that decides a bound catalog): on the first-turn
// shape, the tiled exact greeting and exact sum (also under forbid_model_generation), the law ask-back and check-in.
// What it answers without a model keeps its local answer; everything else gets the refusal with the pin sentence.
// Before the fix the builder exempted a self_test or check_in reading on any turn (a follow-up then held as a bare
// no_dispatchable_candidate) and refused a tiled "hello" or "1+1" that Core answers locally while the pins verify.
// S6-L52: `claude_pins_verifying` is an exclusion reason of its own (a pending verification is no failed pin).
// A real durable Core with temp SQLite and no executor call: no provider, model, network or HOME state. The local
// model is the recorded owner catalogs' (routing-law-replay configures it).
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {lawCatalog} from '../routing-law-replay.mjs';
import {createRCCRuntime, hostCatalogRefusal, hostContextFingerprint, hostRefusalZeroModel, routingLawTable, validateCatalog}
  from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const TABLE = routingLawTable();
const OWNER = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'routing-law-owner-questions.json'), 'utf8'));
const question = n => OWNER.questions.find(q => q.n === n);
const PIN_SENTENCE = 'Claude CLI 고정본(pins)이 검증되지 않아 Claude를 실행하지 않았어. 아무 모델도 실행하지 않았어.';
/** The catalog the host would have built for `request` (owner question `n`'s host facts), read as `reading` says. */
function lawFor(n, request, reading = {}) {
  const q = {...question(n), request};
  const c = lawCatalog(q, q.intent);
  return {q, catalog: {...c, request_sha256: sha(request), routing_law: {...c.routing_law,
    ...(reading === null ? {reader: 'none', reading: null} : {reading: {...c.routing_law.reading, ...reading}})}}};
}
/** A pins refusal as the host prints it: with the law facts of `catalog` (S6-L47), or without them. */
const refusalOf = (catalog, {kind = 'claude_pins_unverified', facts = true, patch = x => x} = {}) => ({catalog_refusal: {schema: 1, kind,
  message: PIN_SENTENCE, ...(facts ? {zero_model: patch({routing_law: catalog.routing_law,
    ...(catalog.request_profile ? {request_profile: catalog.request_profile} : {})})} : {})}});
function taskOf(q, catalog, {pref = 'claude', session = null, context = null, forbid = false, objective = q.request} = {}) {
  const policyText = 'fixture policy';
  const host = {workspace: '/tmp/rcc-fix3-pins', context, provider_preference: pref, codex_session_id: null,
    claude_session_id: session, require_read_only: false, owner_policy: null};
  return {schema: 1, task_id: catalog.task_id, request: q.request, request_sha256: catalog.request_sha256, objective,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16,
      ...(forbid ? {forbid_model_generation: true} : {})},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    routing_intent_policy_version: catalog.routing_intent_v2.version};
}
/** The real runtime on a host that answers every catalog request with `answer` (a refusal, or a catalog). */
async function run(t, task, answer) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-fix3-pins-')); await chmod(dir, 0o700);
  const calls = {catalog: 0, execute: 0};
  const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true,
    catalog: async () => { calls.catalog++; return answer; },
    execute: async () => { calls.execute++; throw new Error('MUST_NOT_DISPATCH'); }});
  t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true}); });
  await runtime.submit(task);
  const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 8000});
  return {done, calls, kinds: runtime.events({schema: 1, task_id: task.task_id}).map(x => x.kind)};
}
const refused = (ran, kind = 'claude_pins_unverified') => {
  assert.equal(ran.done.state, 'held', JSON.stringify(ran.done.result ?? null));
  assert.equal(ran.done.error, 'catalog_failed');
  assert.deepEqual(ran.done.refusal, {kind, message: PIN_SENTENCE});
  assert.equal(ran.calls.execute, 0);
};

// ---- What Core answers without a model keeps its local answer ---------------------------------------------------------

for (const [label, n, request, kind, output] of [
  ['the exact greeting', 13, 'hello', 'local_checkin', 'Yes. This local OS-1 request-and-response path is working.'],
  ['an exact sum', 13, '1+1', 'deterministic_arithmetic', '2']])
  for (const pref of ['claude', 'claude-chat'])
    test(`S6-L47: with unverified pins, ${label} ("${request}") on the ${pref} tile keeps its local answer`, async t => {
      const {q, catalog} = lawFor(n, request);
      const ran = await run(t, taskOf(q, catalog, {pref}), refusalOf(catalog));
      assert.equal(ran.done.state, 'completed', JSON.stringify(ran.done.error ?? null));
      assert.equal(ran.done.result.output, output);
      assert.ok(ran.kinds.includes(kind), kind);
      assert.equal(ran.done.refusal, undefined, 'no refusal is recorded for an answered task');
      assert.deepEqual(ran.calls, {catalog: 1, execute: 0});
      // The same decision as on a bound catalog while the pins verify (one predicate).
      const bound = await run(t, {...taskOf(q, catalog, {pref}), task_id: catalog.task_id + '-bound'}, {...catalog, task_id: catalog.task_id + '-bound'});
      assert.equal(bound.done.state, 'completed');
      assert.equal(bound.done.result.output, output);
    });

test('S6-L47: `--provider claude --forbid-model-generation hello` keeps its local answer with unverified pins', async t => {
  // Under the flag the host reads nothing with a model (the law's reader 'none'); the tile is read from the facts.
  const {q, catalog} = lawFor(13, 'hello', null);
  const ran = await run(t, taskOf(q, catalog, {forbid: true}), refusalOf(catalog));
  assert.equal(ran.done.state, 'completed', JSON.stringify(ran.done.error ?? null));
  assert.equal(ran.done.result.output, 'Yes. This local OS-1 request-and-response path is working.');
  assert.deepEqual(ran.calls, {catalog: 1, execute: 0});
  // A request Core answers with nothing under the flag is refused (held before any model call either way).
  const other = lawFor(12, '이 함수 리뷰해줘', null);
  const held = await run(t, taskOf(other.q, other.catalog, {forbid: true}), refusalOf(other.catalog));
  assert.equal(held.done.state, 'held');
  assert.equal(held.calls.execute, 0);
});

test('S6-L47: a first-turn check-in ("잘 돼?") keeps its local answer; the same words on a follow-up turn get the pin sentence', async t => {
  const {q, catalog} = lawFor(12, '잘 돼?', {intent: 'check_in', skills: ['knowledge']});
  for (const pref of ['claude', 'auto']) {
    const first = await run(t, {...taskOf(q, catalog, {pref}), task_id: catalog.task_id + '-' + pref}, refusalOf(catalog));
    assert.equal(first.done.state, 'returned_unverified', `${pref}: ${JSON.stringify(first.done.error ?? null)}`);
    assert.equal(first.done.result.output, '응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어.');
    assert.ok(first.kinds.includes('local_check_in'));
    assert.equal(first.done.refusal, undefined);
  }
  // A follow-up turn: a native session the host would resume, or an earlier conversation. Core answers nothing
  // locally there, so the refusal stands: the pin sentence, never a bare no_dispatchable_candidate hold.
  refused(await run(t, taskOf(q, catalog, {session: '0a1b2c3d-1111-4a4d-8b24-00000000000a'}), refusalOf(catalog)));
  const later = lawFor(12, '잘 돼?', {intent: 'check_in', skills: ['knowledge']});
  refused(await run(t, {...taskOf(later.q, later.catalog, {context: 'user: 이전 질문\nassistant: 이전 답'}), task_id: later.catalog.task_id + '-ctx'},
    refusalOf(later.catalog)));
});

test('S6-L47: a first-turn self-test keeps its ask-back; a reference or quality request is refused', async t => {
  const {q, catalog} = lawFor(8, question(8).request);
  const asked = await run(t, taskOf(q, catalog), refusalOf(catalog));
  assert.equal(asked.done.state, 'returned_unverified', JSON.stringify(asked.done.error ?? null));
  assert.equal(asked.done.result.output, TABLE.ask_back.ko);
  assert.ok(asked.kinds.includes('local_ask_back'));
  // The owner asks for the reference: Core's ask-back does not apply, so the refusal does.
  const reference = {...catalog, task_id: catalog.task_id + '-ref', routing_law: {...catalog.routing_law, reference_request: true}};
  refused(await run(t, taskOf(q, reference), refusalOf(reference)));
});

// ---- Everything else is refused with the pin sentence ----------------------------------------------------------------

test('S6-L47: a request that names a model carries no facts and is refused, greeting or not', async t => {
  // The host states no facts for a request naming a model (Swift pinsRefusalZeroModel): the refusal stands.
  const {q, catalog} = lawFor(13, 'hello');
  refused(await run(t, taskOf(q, catalog), refusalOf(catalog, {facts: false})));
  const checkIn = lawFor(12, '잘 돼?', {intent: 'check_in', skills: ['knowledge']});
  refused(await run(t, {...taskOf(checkIn.q, checkIn.catalog), task_id: checkIn.catalog.task_id + '-named'}, refusalOf(checkIn.catalog, {facts: false})));
});

test('S6-L47: a request Core answers with a model is refused: "안녕" (no exact greeting), ordinary work, a wrapped objective', async t => {
  // Core's exact greeting is "hello" only (exactLocalGreeting); "안녕" read as small talk is a model's to answer.
  const hi = lawFor(13, '안녕', {intent: 'other'});
  refused(await run(t, taskOf(hi.q, hi.catalog), refusalOf(hi.catalog)));
  const work = lawFor(12, '이 함수 리뷰해줘', {intent: 'other'});
  refused(await run(t, taskOf(work.q, work.catalog), refusalOf(work.catalog)));
  // The request is not its own objective (a derived task): never the zero-model shape.
  const wrapped = lawFor(13, 'hello');
  refused(await run(t, {...taskOf(wrapped.q, wrapped.catalog, {objective: 'Answer the greeting: hello'}), task_id: wrapped.catalog.task_id + '-obj'},
    refusalOf(wrapped.catalog)));
});

test('S6-L47: the pending refusal (claude_pins_verifying) is decided the same way', async t => {
  const {q, catalog} = lawFor(13, 'hello');
  const ran = await run(t, taskOf(q, catalog), refusalOf(catalog, {kind: 'claude_pins_verifying'}));
  assert.equal(ran.done.state, 'completed');
  const work = lawFor(12, '이 함수 리뷰해줘', {intent: 'other'});
  refused(await run(t, taskOf(work.q, work.catalog), refusalOf(work.catalog, {kind: 'claude_pins_verifying'})), 'claude_pins_verifying');
});

test('S6-L47: under the rollback (the tile is 446\'s pin: a law of another table) a tiled greeting is refused', async t => {
  const {q, catalog} = lawFor(13, 'hello');
  const stale = {...catalog, routing_law: {...catalog.routing_law, table_sha256: sha('another table')}};
  refused(await run(t, taskOf(q, stale), refusalOf(stale)));
});

test('S6-L47: the refusal\'s facts are strictly shaped and only a pins refusal carries them', () => {
  const {catalog} = lawFor(13, 'hello');
  const good = refusalOf(catalog);
  assert.deepEqual(hostCatalogRefusal(good), {kind: 'claude_pins_unverified', message: PIN_SENTENCE});
  assert.deepEqual(hostRefusalZeroModel(good), good.catalog_refusal.zero_model);
  assert.equal(hostRefusalZeroModel(refusalOf(catalog, {facts: false})), null);
  for (const [label, bad] of [
    ['facts on another refusal kind', refusalOf(catalog, {kind: 'intent_unresolved'})],
    ['facts without a routing law', refusalOf(catalog, {patch: () => ({})})],
    ['an invalid routing law', refusalOf(catalog, {patch: x => ({...x, routing_law: {...x.routing_law, schema: 2}})})],
    ['an unknown key', refusalOf(catalog, {patch: x => ({...x, candidates: []})})],
    ['an invalid request profile', refusalOf(catalog, {patch: x => ({...x, request_profile: {signals: 'none'}})})],
    ['facts that are no object', refusalOf(catalog, {patch: () => 'law'})]])
    assert.throws(() => hostCatalogRefusal(bad), /catalog_refusal_invalid/, label);
});

// ---- S6-L52 --------------------------------------------------------------------------------------------------------------

test('S6-L52: Core accepts the claude_pins_verifying exclusion and names it in the empty-catalog hold', () => {
  const {q, catalog} = lawFor(12, '이 함수 리뷰해줘', {intent: 'other'});
  const request = {...taskOf(q, catalog, {pref: 'auto'})};
  delete request.routing_intent_policy_version;
  const empty = {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, candidates: [],
    exclusions: [{provider: 'claude', reason: 'claude_pins_verifying', count: 3}, {provider: 'codex', reason: 'quota_zero', count: 2}]};
  assert.throws(() => validateCatalog(empty, request),
    error => error.code === 'no_routable_candidate:claude_pins_verifying,quota_zero', 'the hold names the pending reason and Codex\'s own');
  assert.throws(() => validateCatalog({...empty, exclusions: [{provider: 'claude', reason: 'claude_pins_pending', count: 1}]}, request),
    error => error.code === 'catalog_binding_invalid', 'an unknown reason is still refused');
  // Beside offered rows the reason is accepted too.
  const offered = {...catalog, exclusions: [...(catalog.exclusions ?? []), {provider: 'claude', reason: 'claude_pins_verifying', count: 3}]
    .filter((item, index, all) => all.findIndex(x => x.provider === item.provider && x.reason === item.reason) === index)};
  assert.doesNotThrow(() => validateCatalog(offered, taskOf(q, catalog, {pref: 'auto'})));
});
