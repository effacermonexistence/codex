// Stage 5 (two Claude accounts as separate pools): Core prices, admits,
// routes and resumes each signed-in Claude account as its own pool instance
// `anthropic_shared@<account>`; the law table stays keyed by the family.
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {lawCatalog, routeOf, clockOf} from '../routing-law-replay.mjs';
import {randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {lawRowRate, routingLawTable, poolFamily, poolAccount, validateCatalog, claudeSessionHome, hostContextFingerprint,
  hostPlan, resolveRoutePlan, createRCCRuntime} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const sha = text => createHash('sha256').update(text).digest('hex');
const questions = JSON.parse(readFileSync(new URL('./routing-law-owner-questions.json', import.meta.url))).questions;
const question = n => questions.find(q => q.n === n);
const DAY = 86400000;

/** The owner question's catalog with its Claude rows split into two pool
 * instances (one per account), Codex rows dropped unless `codex`. */
function twoAccounts(n, {codex = false} = {}) {
  const q = question(n), c = lawCatalog(q, q.intent);
  const claude = c.candidates.filter(r => r.quota_pool === 'anthropic_shared');
  const keep = c.candidates.filter(r => r.quota_pool === 'none' || (codex && r.quota_pool === 'openai_codex'));
  const instance = (row, account) => ({...row, id: 'cfg-' + sha(row.id + account).slice(0, 32), account_id: account,
    quota_pool: 'anthropic_shared@' + account, pool_family: 'anthropic_shared'});
  c.candidates = [...claude.map(r => instance(r, A)), ...claude.map(r => instance(r, B)), ...keep];
  // The maps a catalog states only for offered models (as the host builds them).
  const offered = new Set(c.candidates.map(r => r.model));
  for (const key of ['quota_scores', 'model_tiers'])
    if (c[key]) c[key] = Object.fromEntries(Object.entries(c[key]).filter(([model]) => offered.has(model)));
  if (!codex && c.native_reference_efforts) delete c.native_reference_efforts.codex;
  return {q, c, now: clockOf(c)};
}
function weekly(now, used, scoped = []) {
  return {observed_at_ms: now - 1000, valid_until_ms: now + 600000, plan: 'claude:max:default_claude_max_20x',
    windows: [{used_percent: used, resets_at_ms: now + 6 * DAY, window_minutes: 10080},
      ...scoped.map(([model, percent]) => ({used_percent: percent, resets_at_ms: now + 6 * DAY, window_minutes: 10080,
        applies_to: [model], bucket: 'weekly-' + model, scope_label: model}))]};
}
const rowOf = (c, account, model, effort) => c.candidates.find(r => r.account_id === account && r.model === model &&
  r.effort === effort && r.surface === 'claude' && r.scope === 'read_only');
/** The replay's Auto task (routing-law-replay.mjs taskOf), with a Claude session. */
function taskOf(catalog, request, claudeSession = null) {
  const host = {workspace: '/tmp/rcc-cls-run', context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: claudeSession, require_read_only: false, owner_policy: null};
  const policyText = 'fixture policy';
  return {schema: 1, task_id: catalog.task_id, request, request_sha256: catalog.request_sha256, objective: request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(catalog.routing_intent_v2 === undefined ? {} : {routing_intent_policy_version: catalog.routing_intent_v2.version})};
}
function boundRow(catalog, task) {
  const plan = hostPlan(task, catalog);
  const {decisions} = resolveRoutePlan(plan, task, catalog, clockOf(catalog));
  const decision = decisions[plan.final_node_id ?? plan.nodes[0].id];
  return {row: catalog.candidates.find(r => r.id === decision.resolved_candidate_id), reason: decision.reason};
}

test('each instance is priced in its own percentage (plan, windows, scarcity); the table by family', () => {
  const {c, now} = twoAccounts(2);
  c.routing_law.pools = {[`anthropic_shared@${A}`]: weekly(now, 90), [`anthropic_shared@${B}`]: weekly(now, 20)};
  const table = routingLawTable();
  const a = lawRowRate(c, table, rowOf(c, A, 'claude-opus-5-5', 'xhigh'), now);
  const b = lawRowRate(c, table, rowOf(c, B, 'claude-opus-5-5', 'xhigh'), now);
  assert.equal(a.basis, 'observed_window'); assert.equal(b.basis, 'observed_window');
  assert.equal(a.plan, b.plan); assert.equal(a.group, b.group); assert.notEqual(a.group, null);
  assert.ok(a.rate > b.rate * 7, `scarcer instance priced higher: ${a.rate} vs ${b.rate}`);
  const routed = routeOf(question(2).request, c);
  assert.ok(routed.reason.includes(`law_rate_claude.ultra@${A.slice(0, 8)}_`), routed.reason);
  assert.ok(routed.reason.includes(`law_rate_claude.ultra@${B.slice(0, 8)}_`), routed.reason);
  assert.deepEqual(Object.keys(routed.law.rates).sort(), [`anthropic_shared@${A}`, `anthropic_shared@${B}`]);
  assert.equal(poolFamily(`anthropic_shared@${A}`), 'anthropic_shared');
  assert.equal(poolAccount(`anthropic_shared@${A}`), A);
  assert.equal(poolAccount('anthropic_shared'), null);
});

test('with identical models the instance with lower scarcity wins, the same model and effort either way', () => {
  const single = routeOf(question(2).request, lawCatalog(question(2), question(2).intent));
  for (const [scarce, plenty] of [[A, B], [B, A]]) {
    const {c, now} = twoAccounts(2);
    c.routing_law.pools = {[`anthropic_shared@${scarce}`]: weekly(now, 85), [`anthropic_shared@${plenty}`]: weekly(now, 15)};
    const routed = routeOf(question(2).request, c);
    assert.equal(routed.candidate.account_id, plenty);
    assert.equal(routed.candidate.quota_pool, `anthropic_shared@${plenty}`);
    assert.equal(`${routed.candidate.model}@${routed.candidate.effort}`, `${single.candidate.model}@${single.candidate.effort}`);
  }
});

test("a model-scoped window prices only its own account's rows (Fable 100% on claude-2)", () => {
  const {c, now} = twoAccounts(6);
  c.routing_law.pools = {[`anthropic_shared@${A}`]: weekly(now, 40), [`anthropic_shared@${B}`]: weekly(now, 30, [['claude-fable-5-1', 100]])};
  const table = routingLawTable();
  assert.equal(lawRowRate(c, table, rowOf(c, B, 'claude-fable-5-1', 'max'), now).basis, 'pool_exhausted');
  assert.ok(Number.isFinite(lawRowRate(c, table, rowOf(c, B, 'claude-opus-5-5', 'max'), now).rate));
  assert.ok(Number.isFinite(lawRowRate(c, table, rowOf(c, A, 'claude-fable-5-1', 'max'), now).rate));
  const routed = routeOf(question(6).request, c);
  assert.equal(routed.route, 'claude:claude-fable-5-1@max');
  assert.equal(routed.candidate.account_id, A);
});

test('an escalation binds the cheapest instance of the reference', () => {
  const {c, now} = twoAccounts(2);
  // A: the cheaper week for the cheap row, but its Fable week is scarce; B: Fable cheaper.
  c.routing_law.pools = {[`anthropic_shared@${A}`]: weekly(now, 20, [['claude-fable-5-1', 95]]),
    [`anthropic_shared@${B}`]: weekly(now, 40)};
  const routed = routeOf(question(2).request, c);
  assert.equal(routed.candidate.account_id, A, routed.reason);
  assert.ok(routed.ladder?.reference_candidate_id, 'a laddered law row');
  const target = c.candidates.find(r => r.id === routed.ladder.reference_candidate_id);
  assert.equal(target.model, 'claude-fable-5-1'); assert.equal(target.account_id, B);
});

test('a session resumes only on the account that holds it; the affine instance ranks first', () => {
  const {c} = twoAccounts(2);
  const a = rowOf(c, A, 'claude-opus-5-5', 'xhigh'), b = rowOf(c, B, 'claude-opus-5-5', 'xhigh');
  assert.equal(claudeSessionHome({...c, claude_session_account_id: A}, a), true);
  assert.equal(claudeSessionHome({...c, claude_session_account_id: A}, b), false);
  assert.equal(claudeSessionHome(c, a), false);
  assert.equal(claudeSessionHome(c, {...a, quota_pool: 'anthropic_shared'}), true);
  // Build 446 (no law): R11 ranks the instance holding the session first.
  for (const owner of [A, B]) {
    const base = structuredClone(c); delete base.routing_law;
    base.claude_session_account_id = owner;
    const bound = boundRow(base, taskOf(base, question(2).request, '0b9d5c3e-7a51-4a4e-9a51-2f3b8d6c1a77'));
    assert.equal(bound.row.account_id, owner);
    assert.ok(bound.reason.includes('pool_conversation_affinity'), bound.reason);
  }
});

test('bind-time validity is per instance: an expired reading is recorded for its instance, never dropped', () => {
  const {c, now} = twoAccounts(2);
  for (const row of c.candidates.filter(r => r.quota_pool.startsWith('anthropic_shared@'))) {
    const at = row.account_id === B ? now - 601000 : now - 1000;
    row.quota_evidence = {observed_at_ms: at, observed_remaining_fraction: .6, fresh_until_ms: at + 120000,
      retention_until_ms: at + 600000, reset_at_ms: now + DAY, capacity_fraction: 1, limiting_reset_at_ms: now + DAY};
    row.quota_observed_at_ms = at; row.quota_valid_until_ms = at + 120000;
  }
  const routed = routeOf(question(2).request, c);
  assert.equal(routed.candidate.account_id, A);
  const count = c.candidates.filter(r => r.account_id === B).length;
  assert.deepEqual(routed.law.bind_exclusions.find(e => e.pool === `anthropic_shared@${B}` && e.reason === 'quota_evidence_expired'),
    {pool: `anthropic_shared@${B}`, reason: 'quota_evidence_expired', count});
  assert.deepEqual(routed.law.quota_evidence[`anthropic_shared@${B}`], ['quota_evidence_expired']);
  assert.ok(!routed.law.bind_exclusions.some(e => e.pool === `anthropic_shared@${A}` && e.reason === 'quota_evidence_expired'));
});

test("a reference hold may name only some instances; nothing lower stands in for that instance's reference", () => {
  // B lacks the frontier reference (its Fable rows were removed) but offers
  // another frontier-tier model; build 446's reference serve ranks B first.
  const {c} = twoAccounts(6);
  delete c.routing_law;
  c.model_tiers = {...c.model_tiers, 'claude-opus-5-5': 'frontier', opus: 'frontier'};
  c.candidates = [...c.candidates.filter(r => r.account_id === B && !r.model.includes('fable')),
    ...c.candidates.filter(r => r.account_id !== B)];
  const unheld = boundRow(c, taskOf(c, question(6).request));
  assert.equal(unheld.row.account_id, B); assert.equal(unheld.row.model, 'claude-opus-5-5');
  const held = structuredClone(c);
  held.exclusions = [{provider: 'claude', reason: 'reference_unavailable', count: 1, pools: [`anthropic_shared@${B}`]}];
  const bound = boundRow(held, taskOf(held, question(6).request));
  assert.equal(bound.row.account_id, A); assert.equal(bound.row.model, 'claude-fable-5-1');
  // Without `pools` the hold covers every instance of the provider.
  const all = structuredClone(c);
  all.exclusions = [{provider: 'claude', reason: 'reference_unavailable', count: 2}];
  assert.throws(() => boundRow(all, taskOf(all, question(6).request)), /no_dispatchable_candidate/);
});

test('the contract: instances name their own account and family; exclusions and the session owner are checked', () => {
  const {q, c, now} = twoAccounts(2);
  const task = taskOf(c, q.request);
  const ok = structuredClone(c); validateCatalog(ok, task);
  // The law's pool states are keyed by instance; a family key stays valid.
  c.routing_law.pools = {[`anthropic_shared@${A}`]: weekly(now, 30), [`anthropic_shared@${B}`]: weekly(now, 60, [['claude-fable-5-1', 100]])};
  assert.equal(validateCatalog(structuredClone(c), task).routing_law.pools[`anthropic_shared@${B}`].windows.length, 2);
  assert.throws(() => validateCatalog({...structuredClone(c), routing_law: {...c.routing_law,
    pools: {'anthropic_shared@bad id': weekly(now, 30)}}}, task), /catalog_binding_invalid/);
  const bad = mutate => { const x = structuredClone(c); mutate(x); return () => validateCatalog(x, task); };
  assert.throws(bad(x => { delete x.candidates[0].pool_family; }), /candidate_pool_instance_invalid/);
  assert.throws(bad(x => { x.candidates[0].pool_family = 'openai_codex'; }), /candidate_pool_instance_invalid/);
  assert.throws(bad(x => { x.candidates[0].account_id = B; }), /candidate_pool_instance_invalid/);
  assert.throws(bad(x => { x.candidates[0].quota_pool = 'anthropic_shared@bad id'; }), /candidate_(pool_instance_)?invalid/);
  assert.throws(bad(x => { x.candidates[0].quota_pool = 'openai_codex@' + A; }), /candidate_pool_instance_invalid|candidate_surface_transport_pool_mismatch|catalog_binding_invalid/);
  assert.throws(bad(x => { x.claude_session_account_id = 'not an id'; }), /catalog_binding_invalid/);
  assert.throws(bad(x => { x.exclusions = [{provider: 'claude', reason: 'quota_zero', count: 1, pools: [`anthropic_shared@${A}`]}]; }),
    /catalog_binding_invalid/);
  assert.throws(bad(x => { x.exclusions = [{provider: 'codex', reason: 'reference_unavailable', count: 1, pools: [`anthropic_shared@${A}`]}]; }),
    /catalog_binding_invalid/);
  validateCatalog({...structuredClone(c), claude_session_account_id: A,
    exclusions: [{provider: 'claude', reason: 'reference_unavailable', count: 1, pools: [`anthropic_shared@${B}`]}]}, task);
  // One account: a family row never carries pool_family.
  const single = lawCatalog(q, q.intent);
  validateCatalog(single, task);
  const marked = structuredClone(single); marked.candidates.find(r => r.quota_pool === 'anthropic_shared').pool_family = 'anthropic_shared';
  assert.throws(() => validateCatalog(marked, task), /candidate_pool_instance_invalid/);
});

test('one account: family pools, receipts and tokens are those of the base build', () => {
  for (const n of [2, 6, 7, 10, 22, 27]) {
    const q = question(n), routed = routeOf(q.request, lawCatalog(q, q.intent));
    assert.ok(!/law_rate_[a-z.]+@/.test(routed.reason), routed.reason);
    assert.ok(Object.keys(routed.law?.rates ?? {}).every(pool => !pool.includes('@')));
    assert.equal(poolAccount(routed.candidate.quota_pool), null);
    assert.equal(routed.candidate.pool_family, undefined);
  }
});

test('end to end: the ticket names the instance and its account; a session resumes only on its own account', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-two-accounts-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const policyText = 'Stage 5 fixture policy: candidates do not grant authority.';
  const session = '0b9d5c3e-7a51-4a4e-9a51-2f3b8d6c1a77';
  const request = (claudeSession) => {
    const text = 'What does the interval rule in this workspace mean?';
    const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
      claude_session_id: claudeSession, require_read_only: true, owner_policy: null};
    return {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
      policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  };
  const row = (account, remaining) => {
    const now = Date.now(), id = 'fable-' + account.slice(0, 8);
    return {id, surface: 'claude', transport: 'claude_cli', account_id: account, model: 'claude-fable-5-1', effort: 'max',
      tools: ['read', 'execute'], scope: 'read_only', permission_profile: 'read_only', quota_pool: 'anthropic_shared@' + account,
      pool_family: 'anthropic_shared', allowed_paths: [], configuration_sha256: sha('config:' + id), availability: 'available',
      availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: remaining,
      quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
  };
  for (const [owner, remainingB, expected, resumed] of [[A, .7, A, session], [B, .7, B, session], [B, 0, A, null]]) {
    const tickets = [];
    const runtime = await createRCCRuntime({stateDir: join(dir, 'state-' + randomUUID()), maximumWorkers: 2,
      maximumReadWorkersPerPool: 2, hostAutoPlan: true,
      catalog: async value => ({schema: 1, task_id: value.task_id, request_sha256: value.request_sha256,
        candidates: [row(A, .7), row(B, remainingB)], model_tiers: {'claude-fable-5-1': 'frontier'}, owner_scope: 'read_only',
        chat_lane_eligible: false, request_class: 'readonly_lookup', claude_session_account_id: owner}),
      execute: async ticket => { tickets.push(ticket); return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id,
        attempt_id: ticket.attempt_id, candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
        selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config, observed_config: null,
        status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none', output: 'answer', execution_verified: true,
        task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
        native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 4, output_tokens: 2},
        native_summary: JSON.stringify({node: ticket.node_id})}; },
      verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null,
        parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
    try {
      const value = request(session);
      await runtime.submit(value);
      const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
      assert.equal(done.state, 'returned_unverified', done.error);
      assert.equal(tickets.length, 1);
      const config = tickets[0].selected_config;
      assert.equal(config.account_id, expected); assert.equal(config.quota_pool, 'anthropic_shared@' + expected);
      assert.equal(tickets[0].native_resume_session_id, resumed, `owner ${owner.slice(0, 8)}, bound ${expected.slice(0, 8)}`);
      assert.equal(done.children[0].routing_decision.quota_pool, 'anthropic_shared@' + expected);
    } finally { await runtime.close(); }
  }
});
