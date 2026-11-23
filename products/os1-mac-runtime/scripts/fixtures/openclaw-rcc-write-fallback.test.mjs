// Part W of stage 5 fix round 1 (the owner's ranked fallback for writes,
// 2026-11-21: "후보를 쌓아놓고 1등 2등 3등 4등 하고 쿼터가 없네? 그럼 두 번째 거
// 하고 두 번째 것도 안 되면 세 번째 거"): a workspace_write attempt the provider
// refused before any work, with the host's workspace attestation, re-resolves
// to the next candidate like a read-only one; anything less stays
// effects_uncertain and is never re-dispatched. Real durable Core, a fake
// executor: no provider, model, network or HOME state.
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdir, mkdtemp, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const CODEX = 'c0dexacc-0003-4c4c-8c8c-000000000003';
const sha = text => createHash('sha256').update(text).digest('hex');
const HASH = sha('the execution workspace, unchanged');
function row(account, {scope = 'workspace_write', codex = false, model = codex ? 'gpt-6-astra' : 'claude-fable-5-1',
                       effort = 'max', remaining = .7, instance = !codex} = {}) {
  const now = Date.now(), family = codex ? 'openai_codex' : 'anthropic_shared';
  const id = 'cfg-' + sha([codex ? 'codex' : 'claude', account, model, effort, scope, instance ? family + '@' + account : ''].join('\n')).slice(0, 32);
  return {id, surface: codex ? 'codex' : 'claude', transport: codex ? 'codex_app_server' : 'claude_cli', account_id: account,
    model, effort, tools: scope === 'read_only' ? ['read', 'execute'] : ['read', 'write', 'execute'], scope,
    permission_profile: scope, quota_pool: instance ? family + '@' + account : family, ...(instance ? {pool_family: family} : {}),
    allowed_paths: scope === 'workspace_write' ? ['**'] : [], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: remaining,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const TIERS = {'claude-fable-5-1': 'frontier', 'claude-opus-5-5': 'workhorse', 'gpt-6-astra': 'frontier'};
const base = ticket => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
  candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
  acknowledged_config: null, observed_config: null, native_receipt: '/private/fixture/receipt-' + ticket.attempt_id,
  usage: {input_tokens: 0, output_tokens: 0}});
const attested = (before = HASH, after = before) => ({schema: 1, basis: 'workspace_unchanged',
  workspace_before_sha256: before, workspace_after_sha256: after});
/** What the adapter reports for a provider refusal its own stream places before any work. */
const refused = (ticket, extra = {}) => ({...base(ticket), status: 'failed', dispatch_stage: 'not_dispatched',
  side_effects: 'none', output: null, execution_verified: false, task_verified: false, task_quality: 'unverified',
  parity_state: 'unverified', error: 'provider_quota_rejected_before_execution', native_summary: null,
  ...(ticket.selected_config.scope === 'workspace_write' ? {write_refusal: attested()} : {}), ...extra});
const written = ticket => ({...base(ticket), acknowledged_config: ticket.selected_config, status: 'succeeded',
  dispatch_stage: 'dispatched', side_effects: ticket.selected_config.scope === 'workspace_write' ? 'confirmed' : 'none',
  output: 'done', execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
  native_summary: JSON.stringify({node: ticket.node_id})});
const uncertain = ticket => ({...base(ticket), acknowledged_config: ticket.selected_config, status: 'effects_uncertain',
  dispatch_stage: 'dispatched', side_effects: 'possible', output: "You've hit your weekly limit", execution_verified: false,
  task_verified: false, task_quality: 'failed', parity_state: 'unverified', error: 'native_outcome_uncertain_preserved',
  native_summary: null});

/** `planner`: the planner-chosen path (a plan callback naming the first row
 * and, on a repair, `planner(repair)`); otherwise the host's own (hostAutoPlan). */
async function harness(t, {planner = null} = {}) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-write-fallback-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const tickets = [];
  const handlers = new Map(); const catalogs = new Map();
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 4, maximumReadWorkersPerPool: 2,
    hostAutoPlan: planner === null,
    ...(planner === null ? {} : {plan: async ({task, catalog, repair}) => ({schema: 1, task_id: task.task_id,
      request_sha256: task.request_sha256, nodes: [{id: 'work', instruction: task.request, dependencies: [], kind: 'agent',
        candidate_id: planner(repair ?? null, catalog), scope: catalogs.get(task.task_id).write ? 'workspace_write' : 'read_only',
        owned_paths: catalogs.get(task.task_id).write ? ['**'] : [], context_refs: []}]})}),
    catalog: async value => { const entry = catalogs.get(value.task_id); entry.calls++;
      const candidates = entry.rows(entry.calls);
      return {schema: 1, task_id: value.task_id, request_sha256: value.request_sha256, candidates,
        model_tiers: Object.fromEntries(Object.entries(entry.tiers).filter(([model]) => candidates.some(r => r.model === model))),
        owner_scope: entry.write ? 'workspace_write' : 'read_only', chat_lane_eligible: false,
        request_class: entry.write ? 'writer' : 'readonly_lookup'}; },
    execute: async ticket => { tickets.push(ticket); const handler = handlers.get(ticket.task_id);
      return handler(ticket, tickets.filter(x => x.task_id === ticket.task_id).length); },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  async function submit({write = true, workspace = dir, rows, execute, attempts = 2, tiers = TIERS}) {
    const policyText = 'Write fallback fixture policy: candidates do not grant authority.';
    const text = write ? 'Fix the typo in README.md' : 'What does the interval rule in this workspace mean?';
    const host = {workspace, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
      require_read_only: !write, owner_policy: null};
    const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
      policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: attempts, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
    catalogs.set(value.task_id, {rows, write, tiers, calls: 0});
    handlers.set(value.task_id, execute);
    await runtime.submit(value);
    return value;
  }
  const wait = value => runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
  const mine = value => tickets.filter(x => x.task_id === value.task_id);
  return {dir, runtime, submit, wait, mine,
    events: value => runtime.events({schema: 1, task_id: value.task_id}), snapshot: value => runtime._load(value.task_id)};
}
const order = () => [row(A), row(B), row(CODEX, {codex: true})];
const who = ticket => ticket.selected_config.account_id.slice(0, 8);

test('W4: a write refused before execution with an unchanged workspace re-resolves to the next candidate and completes', async t => {
  const h = await harness(t);
  const value = await h.submit({rows: order, execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
  const done = await h.wait(value);
  assert.equal(done.state, 'returned_unverified', done.error);
  assert.deepEqual(h.mine(value).map(who), ['a1b2c3d4', 'b5c6d7e8'], 'the same model on the other account');
  const child = h.snapshot(value).children[0];
  assert.equal(child.attempt_history[0].state, 'verified_not_dispatched');
  assert.match(child.routing_decision.reason, /^re_resolved_after:provider_quota_rejected_before_execution;/);
  // Fix round 2 (S5-D6): the refused row is avoided, nothing more; the scope is kept.
  assert.deepEqual(child.avoided_candidate_ids, [order()[0].id]);
  assert.equal(h.mine(value)[1].selected_config.scope, 'workspace_write');
});

test('W4: multi-step, for read and write: the first and second candidates are refused before execution and the third runs', async t => {
  for (const write of [false, true]) {
    const h = await harness(t);
    const scope = write ? 'workspace_write' : 'read_only';
    // The refresh after each refusal drops the refused row (its receipt), as the host's catalog does.
    let refusedIDs = [];
    const rows = () => [row(A, {scope}), row(B, {scope}), row(CODEX, {codex: true, scope})].filter(r => !refusedIDs.includes(r.id));
    const value = await h.submit({write, rows, execute: (ticket, n) => {
      if (n <= 2) { refusedIDs.push(ticket.candidate_id); return refused(ticket); }
      return written(ticket);
    }});
    const done = await h.wait(value);
    assert.equal(done.state, 'returned_unverified', `${scope}: ${done.error}`);
    assert.deepEqual(h.mine(value).map(ticket => ticket.selected_config.quota_pool),
      [`anthropic_shared@${A}`, `anthropic_shared@${B}`, 'openai_codex'], scope);
    assert.equal(h.snapshot(value).children[0].re_resolutions, 2);
  }
});

test('W4: refused after a tool call, a changed workspace, a forged reason: effects_uncertain, never re-dispatched', async t => {
  // Each case in its own runtime: an effects_uncertain write keeps its pool and workspace fenced.
  for (const [label, record, error] of [
    // The stream shows work before the refusal: the adapter keeps today's report.
    ['after a tool call', ticket => uncertain(ticket), 'dispatched_failure_no_replay'],
    // A workspace hash that moved cannot attest a write refusal.
    ['workspace changed', ticket => refused(ticket, {write_refusal: attested(HASH, sha('changed'))}), 'execution_receipt_invalid'],
    // The provider's word alone never re-dispatches a write.
    ['no attestation', ticket => { const value = refused(ticket); delete value.write_refusal; return value; }, 'execution_receipt_invalid'],
    ['a staged basis with no staged writer', ticket => refused(ticket, {write_refusal: {...attested(), basis: 'staged_copy_discarded'}}),
      'execution_receipt_invalid'],
    // No other record carries an attestation.
    ['an attestation on an uncertain record', ticket => ({...uncertain(ticket), write_refusal: attested()}), 'execution_receipt_invalid'],
    ['an attestation on a read-only refusal', null, 'execution_receipt_invalid']]) {
    const h = await harness(t);
    const write = record !== null;
    const value = await h.submit({write, rows: () => write ? order() : order().map(r => ({...r, scope: 'read_only',
      permission_profile: 'read_only', tools: ['read', 'execute'], allowed_paths: []})),
      execute: ticket => record ? record(ticket) : refused(ticket, {write_refusal: attested()})});
    const done = await h.wait(value);
    assert.equal(done.state, 'effects_uncertain', label);
    assert.equal(done.error, error, label);
    assert.equal(h.mine(value).length, 1, label);
    assert.equal(h.events(value).some(event => event.kind === 'candidate_re_resolved'), false, label);
  }
});

test('W4: a write whose workspace another writer could have changed (an overlapping claim) stays effects_uncertain', async t => {
  const h = await harness(t);
  const inner = join(h.dir, 'inner');
  await mkdir(inner, {mode: 0o700});
  let release; const started = new Promise(resolve => { release = resolve; });
  let innerStarted;
  const innerRunning = new Promise(resolve => { innerStarted = resolve; });
  // The outer writer (Claude A) is refused while a writer on an overlapping
  // root (Codex, inner) runs beside it.
  const outer = await h.submit({rows: () => [row(A), row(B)], execute: async ticket => { await innerRunning; release(); return refused(ticket); }});
  await new Promise(resolve => setTimeout(resolve, 50));
  const nested = await h.submit({workspace: inner, rows: () => [row(CODEX, {codex: true})],
    execute: async ticket => { innerStarted(); await started; return written(ticket); }});
  const done = await h.wait(outer);
  assert.equal(done.state, 'effects_uncertain');
  assert.equal(done.error, 'write_refusal_concurrent_writer_possible');
  assert.equal(h.mine(outer).length, 1, 'never re-dispatched');
  assert.equal((await h.wait(nested)).state, 'returned_unverified');
  // Alone (a fresh runtime: the uncertain write above keeps pool A fenced), the same refusal moves on.
  const fresh = await harness(t);
  const alone = await fresh.submit({rows: () => [row(A), row(B)], execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
  assert.equal((await fresh.wait(alone)).state, 'returned_unverified');
  assert.deepEqual(fresh.mine(alone).map(who), ['a1b2c3d4', 'b5c6d7e8']);
});

test('W4: read-only behaviour is unchanged: the refused row is avoided, not its whole instance', async t => {
  const h = await harness(t);
  const rows = () => [row(A, {scope: 'read_only'}), row(A, {scope: 'read_only', model: 'claude-opus-5-5'}),
    row(B, {scope: 'read_only'})];
  const value = await h.submit({write: false, rows, execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
  const done = await h.wait(value);
  assert.equal(done.state, 'returned_unverified', done.error);
  assert.deepEqual(h.snapshot(value).children[0].avoided_candidate_ids, [rows()[0].id]);
});

// ---------------------------------------------------------------------------
// Stage 5 fix round 2.

const FOUR_TIERS = {...TIERS, 'claude-opus-5-5': 'frontier'};

test('G3: an attestation hash that is malformed or the empty input\'s digest is refused', async t => {
  const empty = sha('');
  for (const [label, refusal] of [['a malformed hash', attested('not-a-hash')], ['an upper-case hash', attested(HASH.toUpperCase())],
    ['the empty digest', attested(empty)]]) {
    const h = await harness(t);
    const value = await h.submit({rows: order, execute: ticket => refused(ticket, {write_refusal: refusal})});
    const done = await h.wait(value);
    assert.equal(done.state, 'effects_uncertain', label);
    assert.equal(done.error, 'execution_receipt_invalid', label);
    assert.equal(h.mine(value).length, 1, label);
  }
});

test("G4: another task's effects-uncertain writer that still holds its lease on an overlapping root: the refusal is not attested", async t => {
  const h = await harness(t);
  const inner = join(h.dir, 'inner');
  await mkdir(inner, {mode: 0o700});
  // An earlier task's Codex writer on the inner root returns effects_uncertain: its write lease stays.
  const earlier = await h.submit({workspace: inner, rows: () => [row(CODEX, {codex: true})], execute: ticket => uncertain(ticket)});
  assert.equal((await h.wait(earlier)).state, 'effects_uncertain');
  // A Claude writer on the outer root (another pool) starts beside that lease and is refused before execution.
  const outer = await h.submit({rows: () => [row(A), row(B)], execute: ticket => refused(ticket)});
  const done = await h.wait(outer);
  assert.equal(done.state, 'effects_uncertain');
  assert.equal(done.error, 'write_refusal_concurrent_writer_possible');
  assert.equal(h.mine(outer).length, 1, 'never re-dispatched');
});

test('S5-D6: a write refusal avoids what a read-only refusal avoids: Fable refused on an account, Opus on that account runs', async t => {
  for (const instance of [false, true]) for (const write of [true, false]) {
    const h = await harness(t);
    const scope = write ? 'workspace_write' : 'read_only';
    const fable = row(A, {scope, instance}), opus = row(A, {scope, instance, model: 'claude-opus-5-5'});
    // The host's refresh after a Fable-only refusal drops that group on the account (its receipt) and keeps Opus.
    const value = await h.submit({write, tiers: FOUR_TIERS, rows: call => call === 1 ? [fable, opus] : [opus],
      execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
    const done = await h.wait(value);
    assert.equal(done.state, 'returned_unverified', `${scope}, instance ${instance}: ${done.error}`);
    assert.deepEqual(h.mine(value).map(ticket => ticket.selected_config.model), ['claude-fable-5-1', 'claude-opus-5-5']);
    assert.deepEqual(h.snapshot(value).children[0].avoided_candidate_ids, [fable.id]);
  }
});

test('S5-D6: the planner-chosen path avoids what the host re-resolution avoids', async t => {
  const fableA = row(A), fableB = row(B), opusA = row(A, {model: 'claude-opus-5-5'});
  const rows = () => [fableA, fableB, opusA];
  // The planner names Fable on A, then (repair 1) Fable on B, then (repair 2) Fable on A again: an avoided row.
  const picks = [fableA.id, fableB.id, fableA.id];
  let plans = 0;
  const h = await harness(t, {planner: () => picks[Math.min(plans++, picks.length - 1)]});
  const value = await h.submit({rows, attempts: 3, execute: ticket => refused(ticket)});
  const done = await h.wait(value);
  assert.equal(done.state, 'held');
  assert.equal(done.error, 'repair_candidate_avoided');
  assert.deepEqual(h.mine(value).map(ticket => ticket.candidate_id), [fableA.id, fableB.id]);
  assert.deepEqual(h.snapshot(value).children[0].avoided_candidate_ids, [fableA.id]);
});

test('S5-D7: four ranked candidates: the first three refused before execution, the fourth runs; a fourth refusal ends it', async t => {
  for (const write of [false, true]) {
    const scope = write ? 'workspace_write' : 'read_only';
    const four = () => [row(A, {scope}), row(B, {scope}), row(CODEX, {codex: true, scope}), row(A, {scope, model: 'claude-opus-5-5'})];
    {
      const h = await harness(t);
      let refusedIDs = [];
      const value = await h.submit({write, tiers: FOUR_TIERS, rows: () => four().filter(r => !refusedIDs.includes(r.id)), execute: (ticket, n) => {
        if (n <= 3) { refusedIDs.push(ticket.candidate_id); return refused(ticket); }
        return written(ticket);
      }});
      const done = await h.wait(value);
      assert.equal(done.state, 'returned_unverified', `${scope}: ${done.error}`);
      assert.equal(h.mine(value).length, 4, scope);
      assert.equal(h.snapshot(value).children[0].re_resolutions, 3);
    }
    {
      const h = await harness(t);
      let refusedIDs = [];
      const value = await h.submit({write, tiers: FOUR_TIERS, rows: () => four().filter(r => !refusedIDs.includes(r.id)), execute: ticket => {
        refusedIDs.push(ticket.candidate_id); return refused(ticket); }});
      const done = await h.wait(value);
      assert.equal(done.state, 'failed', scope);
      assert.equal(done.error, 'verified_not_dispatched_re_resolution_exhausted', scope);
      assert.equal(h.mine(value).length, 4, `${scope}: never a fifth`);
    }
  }
});

// Stage 6b fix round 2 (LEAD-DECISIONS-6 S6-L30, REVIEW-6B N1): a model refusal (S6-10, native_model_unavailable)
// follows the quota refusal on the paths only the quota fixtures covered.
const modelRefused = (ticket, extra = {}) => refused(ticket, {error: 'native_model_unavailable', ...extra});
test('S6-L30: quota and model refusals alternating on one node stop at four candidates (and the fourth may run)', async t => {
  for (const write of [false, true]) {
    const scope = write ? 'workspace_write' : 'read_only';
    const four = () => [row(A, {scope}), row(B, {scope}), row(CODEX, {codex: true, scope}), row(A, {scope, model: 'claude-opus-5-5'})];
    const alternate = (ticket, n) => n % 2 === 1 ? refused(ticket) : modelRefused(ticket);
    {
      const h = await harness(t);
      let refusedIDs = [];
      const value = await h.submit({write, tiers: FOUR_TIERS, rows: () => four().filter(r => !refusedIDs.includes(r.id)), execute: (ticket, n) => {
        if (n <= 3) { refusedIDs.push(ticket.candidate_id); return alternate(ticket, n); }
        return written(ticket);
      }});
      const done = await h.wait(value);
      assert.equal(done.state, 'returned_unverified', `${scope}: ${done.error}`);
      assert.equal(h.mine(value).length, 4, scope);
      assert.equal(h.snapshot(value).children[0].re_resolutions, 3);
    }
    {
      const h = await harness(t);
      let refusedIDs = [];
      const value = await h.submit({write, tiers: FOUR_TIERS, rows: () => four().filter(r => !refusedIDs.includes(r.id)),
        execute: (ticket, n) => { refusedIDs.push(ticket.candidate_id); return alternate(ticket, n); }});
      const done = await h.wait(value);
      assert.equal(done.state, 'failed', scope);
      assert.equal(done.error, 'verified_not_dispatched_re_resolution_exhausted', scope);
      assert.equal(h.mine(value).length, 4, `${scope}: never a fifth`);
      const history = h.snapshot(value).children[0].attempt_history.map(entry => entry.error);
      assert.ok(history.includes('native_model_unavailable') && history.some(error => error !== 'native_model_unavailable'), scope);
    }
  }
});

test('X19: with one attempt, a host-resolved node still reaches its fourth candidate; a planner-chosen node gets one free attempt', async t => {
  const four = () => [row(A), row(B), row(CODEX, {codex: true}), row(A, {model: 'claude-opus-5-5'})];
  {
    const h = await harness(t);
    let refusedIDs = [];
    const value = await h.submit({attempts: 1, tiers: FOUR_TIERS, rows: () => four().filter(r => !refusedIDs.includes(r.id)), execute: (ticket, n) => {
      if (n <= 3) { refusedIDs.push(ticket.candidate_id); return refused(ticket); }
      return written(ticket);
    }});
    const done = await h.wait(value);
    assert.equal(done.state, 'returned_unverified', done.error);
    assert.equal(h.mine(value).length, 4);
  }
  {
    const rows = four();
    let plans = 0;
    const h = await harness(t, {planner: () => rows[plans++ % rows.length].id});
    const value = await h.submit({attempts: 1, tiers: FOUR_TIERS, rows: () => rows, execute: ticket => refused(ticket)});
    const done = await h.wait(value);
    assert.equal(done.state, 'failed');
    assert.equal(done.error, 'verified_not_dispatched_retry_exhausted');
    assert.equal(h.mine(value).length, 2, 'the free attempt, then the one charged attempt');
  }
});

// G1 (the reviews' blocking case): a write is never re-dispatched after an
// earlier attempt of the same node may have changed anything. The node's
// first attempt writes and fails its owner-declared local checks; Core runs
// its one same-row correction; that correction does not dispatch. It is held:
// exactly one corrective dispatch, never a third ticket.
const QUALITY_TIERS = {'fixture-efficient': 'frontier', 'claude-opus-5-5': 'frontier'};
function qualityRows() {
  const now = Date.now();
  const base = {tools: ['read', 'write', 'execute'], scope: 'workspace_write', permission_profile: 'workspace_write',
    allowed_paths: ['**'], availability: 'available', availability_observed_at_ms: now - 1, availability_valid_until_ms: now + 60_000,
    quota_remaining_fraction: .8, quota_observed_at_ms: now - 1, quota_valid_until_ms: now + 60_000,
    quality_state: 'policy_admitted', estimated_cost_units: 1};
  return [{...base, id: 'native', surface: 'codex', transport: 'codex_app_server', account_id: 'fixture', model: 'fixture-efficient',
    effort: 'low', quota_pool: 'openai_codex', configuration_sha256: sha('native')},
  {...base, id: 'other', surface: 'claude', transport: 'claude_cli', account_id: A, model: 'claude-opus-5-5', effort: 'medium',
    quota_pool: 'anthropic_shared', configuration_sha256: sha('other')}];
}
async function qualityRun(t, {hostAuto, correctionRecord, first = null, decision = 'correct', onCorrection = null}) {
  const root = await mkdtemp(join(tmpdir(), 'os1-rcc-g1-'));
  await chmod(root, 0o700);
  await mkdir(join(root, 'native-receipts'), {mode: 0o700});
  await mkdir(join(root, 'quality-witnesses'), {mode: 0o700});
  t.after(async () => { await rm(root, {recursive: true, force: true}); });
  const rows = qualityRows();
  const text = 'Repair the declared local Python fixture and run its tests.';
  const host = {workspace: root, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: false, owner_policy: null};
  const value = {schema: 1, task_id: randomUUID(), request: text, objective: text, request_sha256: sha(text),
    source_fingerprint: hostContextFingerprint(host), policy_sha256: sha('fixture policy'), mode: 'auto', material_refs: [],
    host_context: host, policy: {source_sha256: sha('fixture'), projection_sha256: sha('fixture policy'), text: 'fixture policy'},
    budget: {max_parallel: 2, max_attempts: 2, max_native_dispatches: 4, max_cost_units: null, max_duration_ms: 20_000}};
  const tickets = [];
  const mismatched = async ticket => {
    const record = {...base(ticket), acknowledged_config: ticket.selected_config, status: 'succeeded', dispatch_stage: 'dispatched',
      side_effects: 'confirmed', output: 'first raw failed candidate', execution_verified: true, task_verified: false,
      task_quality: 'failed', parity_state: 'unverified', native_receipt: join(root, 'native-receipts', ticket.attempt_id + '.json'),
      native_turn_terminated: true, native_summary: null,
      operational_quality: {schema: 1, coverage: 'partial', assessment_state: 'mismatch', contract_sha256: sha('contract'),
        witness_path: join(root, 'quality-witnesses', ticket.attempt_id + '.json'), witness_sha256: sha('witness'),
        artifact_sha256: sha(ticket.attempt_id), workspace_after_sha256: sha('tree'), failed_check_ids: ['public-test'],
        corrective_attempts: 0, local_only_verified: true}};
    await writeFile(record.native_receipt, JSON.stringify(record), {mode: 0o600, flag: 'wx'});
    return record;
  };
  // The witness and native receipts live under the runtime's state root (Core checks the witness path).
  const runtime = await createRCCRuntime({stateDir: root, maximumWorkers: 2, hostAutoPlan: hostAuto,
    catalog: async x => ({schema: 1, task_id: x.task_id, request_sha256: x.request_sha256, candidates: rows,
      model_tiers: QUALITY_TIERS, owner_scope: 'workspace_write', chat_lane_eligible: false, request_class: 'writer'}),
    ...(hostAuto ? {} : {plan: async ({task: x, repair}) => ({schema: 1, task_id: x.task_id, request_sha256: x.request_sha256,
      nodes: [{id: 'work', instruction: x.request, dependencies: [], kind: 'agent', candidate_id: repair ? 'other' : 'native',
        scope: 'workspace_write', owned_paths: ['**'], context_refs: []}]})}),
    decideOperationalQuality: async x => decision !== 'correct' ? {schema: 1, task_id: x.parent_ticket.task_id,
      node_id: x.parent_ticket.node_id, parent_attempt_id: x.parent_ticket.attempt_id, action: decision,
      reason: 'fixture_decider_' + decision, quality_continuation: null} : ({schema: 1, task_id: x.parent_ticket.task_id, node_id: x.parent_ticket.node_id,
      parent_attempt_id: x.parent_ticket.attempt_id, action: 'correct', reason: 'trusted_local_checker_mismatch',
      quality_continuation: {schema: 1, parent_attempt_id: x.parent_ticket.attempt_id, parent_native_receipt: x.parent_native_receipt,
        parent_native_receipt_sha256: x.parent_native_receipt_sha256,
        witness_path: join(root, 'quality-witnesses', x.parent_ticket.attempt_id + '.json'), witness_sha256: sha('witness'),
        expected_workspace_after_sha256: sha('tree'), original_instruction_sha256: sha(x.parent_ticket.instruction),
        corrective_attempts: 1}}),
    execute: async ticket => { tickets.push(ticket);
      if (tickets.length === 1 && first) return first(ticket);
      if (ticket.quality_continuation && onCorrection) onCorrection(runtime, ticket);
      return ticket.quality_continuation ? correctionRecord(ticket) : mismatched(ticket); },
    verifyTask: async ({task: x}) => ({schema: 1, task_id: x.task_id, task_verified: false, parity_state: 'unverified',
      output: null, reason: 'no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(value);
  const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
  return {done, tickets, snapshot: runtime._load(value.task_id), events: runtime.events({schema: 1, task_id: value.task_id})};
}

test('G1: a quality correction refused before execution, or not dispatchable, is held: one corrective dispatch, never a third', async t => {
  // Fix round 3 (H2): a correction that comes back not dispatchable did not
  // run; like every other such correction (the decider holding it, below) the
  // attempt it corrects is delivered WITH its quality disclosure, never bare.
  const cases = [
    ['refused before execution, attested', ticket => refused(ticket), 'effects_uncertain', 'write_refusal_after_earlier_attempt'],
    ['native_account_unavailable', ticket => refused(ticket, {error: 'native_account_unavailable', write_refusal: undefined}),
      'completed', 'quality_correction_not_dispatched'],
    ['native_configuration_unavailable', ticket => refused(ticket, {error: 'native_configuration_unavailable', write_refusal: undefined}),
      'completed', 'quality_correction_not_dispatched']];
  for (const hostAuto of [false, true]) {
    // Every other "the correction did not run" path: the decider holds it (one dispatch, delivered with the disclosure).
    const decided = await qualityRun(t, {hostAuto, decision: 'hold', correctionRecord: ticket => written(ticket)});
    assert.equal(decided.tickets.length, 1);
    const shown = decided.snapshot.children[0];
    assert.equal(shown.state, 'completed'); assert.equal(shown.quality_correction_outcome, 'fixture_decider_hold');
    assert.deepEqual(shown.quality_disclosure, {coverage: 'partial', failed_check_ids: ['public-test'], witness_sha256: sha('witness')});
    for (const [label, record, childState, reason] of cases) {
      const clean = ticket => { const value = record(ticket); if (value.write_refusal === undefined) delete value.write_refusal; return value; };
      const run = await qualityRun(t, {hostAuto, correctionRecord: clean});
      const where = `${label} (${hostAuto ? 'hostAutoPlan' : 'planner'})`;
      assert.equal(run.tickets.length, 2, where);
      assert.ok(run.tickets[1].quality_continuation, `${where}: the second ticket is the correction`);
      assert.deepEqual(run.tickets[1].selected_config, run.tickets[0].selected_config, `${where}: the same row`);
      assert.notEqual(run.done.state, 'completed', where);
      const child = run.snapshot.children[0];
      assert.equal(child.state, childState, where);
      assert.equal(run.events.some(event => ['candidate_re_resolved', 'safe_subset_replanned'].includes(event.kind)), false, where);
      if (childState === 'effects_uncertain') { assert.equal(run.done.error, reason, where); continue; }
      // H2: the first attempt, delivered as the decider-held one is: the same disclosure, its own attempt and receipt.
      assert.equal(child.quality_correction_outcome, reason, where);
      assert.deepEqual(child.quality_disclosure, shown.quality_disclosure, `${where}: the same disclosure as a held decision`);
      assert.equal(child.attempt_id, run.tickets[0].attempt_id, `${where}: the corrected attempt's result`);
      assert.equal(child.output, 'first raw failed candidate', where);
      assert.equal(child.quality_continuation.state, 'held', where);
      assert.equal(run.done.state, 'returned_unverified', where);
      assert.equal(run.done.result?.output, 'first raw failed candidate', where);
      assert.deepEqual(run.done.children[0].quality_disclosure, shown.quality_disclosure, `${where}: on the public snapshot`);
      assert.deepEqual(run.done.children[0].quality_disclosure, decided.done.children[0].quality_disclosure, where);
    }
    // When the corrected attempt cannot be delivered (here its record predates
    // what disclosable() reads), it is held with no output: never delivered bare.
    const older = await qualityRun(t, {hostAuto, correctionRecord: ticket => {
      const value = refused(ticket, {error: 'native_account_unavailable'}); delete value.write_refusal; return value; },
      onCorrection: (runtime, ticket) => runtime._update(ticket.task_id, 'fixture_older_quality_history', state => {
        const child = state.children.find(c => c.id === ticket.node_id);
        child.quality_history = child.quality_history.map(({attempt_id, output, native_receipt, operational_quality}) =>
          ({attempt_id, output, native_receipt, operational_quality}));
      })});
    const kept = older.snapshot.children[0];
    assert.equal(kept.state, 'held'); assert.equal(kept.hold_reason, 'quality_correction_not_dispatched');
    assert.equal(kept.output, null); assert.equal(kept.quality_disclosure ?? null, null);
    assert.equal(older.done.state, 'held'); assert.equal(older.done.error, 'quality_correction_not_dispatched');
    assert.equal(older.done.result ?? null, null, 'nothing bare is delivered');
  }
});

test('S6-L30: a model-refused correction is held after exactly one corrective dispatch; its write refusal after the earlier attempt is not attested', async t => {
  for (const hostAuto of [false, true]) {
    const run = await qualityRun(t, {hostAuto, correctionRecord: ticket => modelRefused(ticket)});
    const where = hostAuto ? 'hostAutoPlan' : 'planner';
    assert.equal(run.tickets.length, 2, where);
    assert.ok(run.tickets[1].quality_continuation, `${where}: the second ticket is the correction`);
    assert.deepEqual(run.tickets[1].selected_config, run.tickets[0].selected_config, `${where}: the same row`);
    assert.equal(run.snapshot.children[0].state, 'effects_uncertain', where);
    assert.equal(run.done.error, 'write_refusal_after_earlier_attempt', `${where}: never attested after an earlier dispatched attempt`);
    assert.equal(run.events.some(event => ['candidate_re_resolved', 'safe_subset_replanned'].includes(event.kind)), false, where);
  }
});

test('G1: a first attempt refused before execution still re-resolves (planner and hostAutoPlan)', async t => {
  for (const hostAuto of [false, true]) {
    const run = await qualityRun(t, {hostAuto, first: ticket => refused(ticket),
      correctionRecord: ticket => written(ticket)});
    assert.ok(run.tickets.length >= 2, `${hostAuto}: ${run.done.state} ${run.done.error}`);
    assert.notEqual(run.tickets[1].candidate_id, run.tickets[0].candidate_id);
    assert.equal(run.tickets[1].quality_continuation ?? null, null, 'an ordinary attempt on the next row');
  }
});

// Fix round 2 (G1), each guard on its own: no path today re-dispatches a write
// node whose earlier attempt ran (a quality correction or a handback is a
// continuation, a dispatched failure is never replayed), so the general rule
// is checked here layer by layer on a node made to look like one.
test('G1 layers: the settlement, _reResolve and _replanSubset each refuse a write node an earlier attempt may have written', async t => {
  const h = await harness(t);
  // The settlement: a refusal with an attestation after an attempt that ran is effects_uncertain, never re-resolved.
  const settled = await h.submit({rows: order, execute: (ticket, n) => {
    if (n === 1) h.runtime._update(ticket.task_id, 'fixture_earlier_attempt', state => {
      const child = state.children.find(c => c.id === ticket.node_id);
      child.attempt_history.unshift({...child.attempt_history.at(-1), attempt_id: 'earlier-' + ticket.attempt_id, state: 'completed'});
    });
    return n === 1 ? refused(ticket) : written(ticket);
  }});
  const done = await h.wait(settled);
  assert.equal(done.state, 'effects_uncertain', JSON.stringify(done));
  assert.equal(done.error, 'write_refusal_after_earlier_attempt');
  assert.equal(h.mine(settled).length, 1);
  // _reResolve and _replanSubset: a finished write node put back in the queue
  // (another workspace: the uncertain writer above keeps its lease).
  const g = await harness(t);
  const ran = await g.submit({rows: order, execute: ticket => written(ticket)});
  assert.equal((await g.wait(ran)).state, 'returned_unverified');
  const nodeID = g.snapshot(ran).children[0].id;
  assert.equal(g.snapshot(ran).plan.nodes[0].scope, 'workspace_write');
  const requeue = (edit = () => {}) => g.runtime._update(ran.task_id, 'fixture_requeued', state => {
    state.state = 'running';
    const child = state.children[0];
    Object.assign(child, {state: 'queued', repair_needed: true, attempt_id: null, selected_config: null});
    edit(child);
  });
  const refusedAgain = () => g.runtime._reResolve(ran.task_id, nodeID, g.snapshot(ran).catalog, 'provider_quota_rejected_before_execution');
  requeue();
  assert.throws(refusedAgain, error => error.code === 're_resolution_unavailable', 'an earlier attempt that ran');
  // A correction with no attempt that ran (made up: corrections always follow one) is still never re-resolved.
  requeue(child => { child.attempt_history = child.attempt_history.map(entry => ({...entry, state: 'verified_not_dispatched'}));
    child.quality_continuation = {state: 'pending'}; });
  assert.throws(refusedAgain, error => error.code === 're_resolution_unavailable', 'a quality correction');
  requeue(child => { child.quality_continuation = null;
    child.attempt_history = child.attempt_history.map(entry => ({...entry, state: 'completed'})); });
  await g.runtime._replanSubset(ran.task_id, nodeID);
  const child = g.snapshot(ran).children[0];
  assert.equal(child.state, 'held'); assert.equal(child.hold_reason, 'write_not_repaired_after_earlier_attempt');
  // A correction is held whatever its history says.
  requeue(child => { child.attempt_history = child.attempt_history.map(entry => ({...entry, state: 'verified_not_dispatched'}));
    child.quality_continuation = {state: 'pending'}; });
  await g.runtime._replanSubset(ran.task_id, nodeID);
  assert.equal(g.snapshot(ran).children[0].hold_reason, 'quality_correction_not_dispatched');
  assert.equal(g.mine(ran).length, 1);
});
