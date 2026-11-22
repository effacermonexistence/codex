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
import {chmod, mkdir, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const CODEX = 'c0dexacc-0003-4c4c-8c8c-000000000003';
const sha = text => createHash('sha256').update(text).digest('hex');
const HASH = sha('the execution workspace, unchanged');
function row(account, {scope = 'workspace_write', codex = false, model = codex ? 'gpt-6-astra' : 'claude-fable-5-1',
                       effort = 'max', remaining = .7} = {}) {
  const now = Date.now(), family = codex ? 'openai_codex' : 'anthropic_shared', instance = !codex;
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

async function harness(t) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-write-fallback-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const tickets = [];
  const handlers = new Map(); const catalogs = new Map();
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 4, maximumReadWorkersPerPool: 2,
    hostAutoPlan: true,
    catalog: async value => { const entry = catalogs.get(value.task_id); entry.calls++;
      const candidates = entry.rows(entry.calls);
      return {schema: 1, task_id: value.task_id, request_sha256: value.request_sha256, candidates,
        model_tiers: Object.fromEntries(Object.entries(TIERS).filter(([model]) => candidates.some(r => r.model === model))),
        owner_scope: entry.write ? 'workspace_write' : 'read_only', chat_lane_eligible: false,
        request_class: entry.write ? 'writer' : 'readonly_lookup'}; },
    execute: async ticket => { tickets.push(ticket); const handler = handlers.get(ticket.task_id);
      return handler(ticket, tickets.filter(x => x.task_id === ticket.task_id).length); },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  async function submit({write = true, workspace = dir, rows, execute}) {
    const policyText = 'Write fallback fixture policy: candidates do not grant authority.';
    const text = write ? 'Fix the typo in README.md' : 'What does the interval rule in this workspace mean?';
    const host = {workspace, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
      require_read_only: !write, owner_policy: null};
    const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
      policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
    catalogs.set(value.task_id, {rows, write, calls: 0});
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
  // W3: the refused instance is avoided, the scope kept.
  assert.ok(order().filter(r => r.account_id === A).every(r => child.avoided_candidate_ids.includes(r.id)));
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
