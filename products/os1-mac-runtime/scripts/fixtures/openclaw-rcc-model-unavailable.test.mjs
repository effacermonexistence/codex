// Stage 6b (STAGE6-PLAN S6-10, LEAD-DECISIONS-6 S6-L2): a Claude dispatch the
// provider refused for the MODEL before any work (one of the Claude Code error
// reference's "Request errors"; the adapter's stream proof) reports
// native_model_unavailable: not dispatched, no side effects, a receipt. Core
// treats it like a quota refusal before execution: uncharged, and the node
// re-resolves through stage 5's ranked fallback against the refreshed catalog
// (which drops that account's row of that model: its ClaudeModelUnavailable
// receipt), a write only with the host's workspace attestation. Real durable
// Core, a fake executor: no provider, model, network or HOME state.
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const CODEX = 'c0dexacc-0003-4c4c-8c8c-000000000003';
const REFUSED = 'native_model_unavailable';
const sha = text => createHash('sha256').update(text).digest('hex');
const HASH = sha('the execution workspace, unchanged');
function row(account, {scope = 'read_only', codex = false, model = codex ? 'gpt-6-astra' : 'claude-fable-5-1',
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
/** What the adapter reports for a model refusal its own stream places before any work. */
const refused = (ticket, extra = {}) => ({...base(ticket), status: 'failed', dispatch_stage: 'not_dispatched',
  side_effects: 'none', output: null, execution_verified: false, task_verified: false, task_quality: 'unverified',
  parity_state: 'unverified', error: REFUSED, native_summary: null,
  ...(ticket.selected_config.scope === 'workspace_write' ? {write_refusal: attested()} : {}), ...extra});
const written = ticket => ({...base(ticket), acknowledged_config: ticket.selected_config, status: 'succeeded',
  dispatch_stage: 'dispatched', side_effects: ticket.selected_config.scope === 'workspace_write' ? 'confirmed' : 'none',
  output: 'done', execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
  native_summary: JSON.stringify({node: ticket.node_id})});

async function harness(t) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-model-unavailable-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const tickets = [];
  const handlers = new Map(); const catalogs = new Map();
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 4, maximumReadWorkersPerPool: 2,
    hostAutoPlan: true,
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
  async function submit({write = false, rows, execute, attempts = 2, tiers = TIERS}) {
    const policyText = 'Model refusal fixture policy: candidates do not grant authority.';
    const text = write ? 'Fix the typo in README.md' : 'What does the interval rule in this workspace mean?';
    const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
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
  return {submit, wait, mine, events: value => runtime.events({schema: 1, task_id: value.task_id}),
    snapshot: value => runtime._load(value.task_id)};
}
const who = ticket => ticket.selected_config.account_id.slice(0, 8);

test('S6-10: a read-only dispatch refused for the model before any work re-resolves; the other account keeps its row', async t => {
  const h = await harness(t);
  // The host's refresh after the refusal drops only the refused account's row
  // (its receipt is keyed by account, binary version and model).
  const refusedIDs = [];
  const rows = () => [row(A), row(B), row(CODEX, {codex: true})].filter(r => !refusedIDs.includes(r.id));
  const value = await h.submit({rows, execute: (ticket, n) => {
    if (n === 1) { refusedIDs.push(ticket.candidate_id); return refused(ticket); }
    return written(ticket);
  }});
  const done = await h.wait(value);
  assert.equal(done.state, 'returned_unverified', done.error);
  assert.deepEqual(h.mine(value).map(who), ['a1b2c3d4', 'b5c6d7e8'], 'the same model on the other account');
  const child = h.snapshot(value).children[0];
  assert.equal(child.attempt_history[0].state, 'verified_not_dispatched');
  assert.equal(child.attempt_history[0].error, REFUSED);
  assert.match(child.routing_decision.reason, /^re_resolved_after:native_model_unavailable;/);
  assert.deepEqual(child.avoided_candidate_ids, [row(A).id]);
});

test('S6-10: the refusal is uncharged: a one-attempt budget still moves to the next candidate', async t => {
  const h = await harness(t);
  const value = await h.submit({attempts: 1, rows: () => [row(A), row(B)],
    execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
  const done = await h.wait(value);
  assert.equal(done.state, 'returned_unverified', done.error);
  assert.equal(h.mine(value).length, 2);
});

test('S6-10: a write refused for the model moves only with the host attestation', async t => {
  const h = await harness(t);
  const value = await h.submit({write: true, rows: () => [row(A, {scope: 'workspace_write'}), row(B, {scope: 'workspace_write'})],
    execute: (ticket, n) => n === 1 ? refused(ticket) : written(ticket)});
  const done = await h.wait(value);
  assert.equal(done.state, 'returned_unverified', done.error);
  assert.deepEqual(h.mine(value).map(who), ['a1b2c3d4', 'b5c6d7e8']);
  assert.equal(h.mine(value)[1].selected_config.scope, 'workspace_write');
  for (const [label, write, record] of [
    // The provider's word alone never re-dispatches a write.
    ['a write without an attestation', true, ticket => { const value = refused(ticket); delete value.write_refusal; return value; }],
    // The reason claims no dispatch: a dispatched record carrying it is invalid.
    ['a dispatched record', false, ticket => refused(ticket, {dispatch_stage: 'dispatched'})],
    // A read-only refusal carries no attestation.
    ['an attestation on a read-only refusal', false, ticket => refused(ticket, {write_refusal: attested()})]]) {
    const each = await harness(t);
    const scope = write ? 'workspace_write' : 'read_only';
    const one = await each.submit({write, rows: () => [row(A, {scope}), row(B, {scope})], execute: record});
    const result = await each.wait(one);
    assert.notEqual(result.state, 'returned_unverified', label);
    assert.equal(result.error, 'execution_receipt_invalid', label);
    assert.equal(each.mine(one).length, 1, label);
    assert.equal(each.events(one).some(event => event.kind === 'candidate_re_resolved'), false, label);
  }
});

test('S6-10: refusals on every candidate end the task as verified-not-dispatched, never a hidden success', async t => {
  const h = await harness(t);
  const value = await h.submit({rows: () => [row(A), row(B)], execute: ticket => refused(ticket)});
  const done = await h.wait(value);
  assert.notEqual(done.state, 'returned_unverified');
  assert.ok(h.mine(value).length >= 2 && h.mine(value).length <= 5);
  assert.ok(h.snapshot(value).children[0].attempt_history.every(entry => entry.error === REFUSED));
});
