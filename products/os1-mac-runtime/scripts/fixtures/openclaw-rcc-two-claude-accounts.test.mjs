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
  hostPlan, resolveRoutePlan, createRCCRuntime, compactLawReceipt, lawReceiptKey} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const sha = text => createHash('sha256').update(text).digest('hex');
const questions = JSON.parse(readFileSync(new URL('./routing-law-owner-questions.json', import.meta.url))).questions;
const question = n => questions.find(q => q.n === n);
const DAY = 86400000;
// Stage 5 fix round 1 (S5-D2): the builder's row id (RCCNativeCatalogBuilder):
// 'cfg-' + the first 32 hex of sha256 over surface, provider, account, model,
// effort, scope and the executor contract joined by '\n', and for a pool
// instance row also its pool, so a row renamed between one and several
// dispatch accounts vanishes. Stage5TwoClaudeAccountsFixture checks the same vector.
const CONTRACT = sha('stage 5 fixture executor contract');
function builderID(row, account, instance) {
  const provider = row.surface.startsWith('codex') ? 'codex' : 'claude';
  return 'cfg-' + sha([row.surface, provider, account, row.model, row.effort, row.scope, CONTRACT,
    ...(instance ? [(provider === 'codex' ? 'openai_codex' : 'anthropic_shared') + '@' + account] : [])].join('\n')).slice(0, 32);
}

/** The owner question's catalog with its Claude rows split into two pool
 * instances (one per account, ids by the builder's scheme), Codex rows
 * dropped unless `codex`. */
function twoAccounts(n, {codex = false} = {}) {
  const q = question(n), c = lawCatalog(q, q.intent);
  const claude = c.candidates.filter(r => r.quota_pool === 'anthropic_shared');
  const keep = c.candidates.filter(r => r.quota_pool === 'none' || (codex && r.quota_pool === 'openai_codex'));
  const instance = (row, account) => ({...row, id: builderID(row, account, true), account_id: account,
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

// ---------------------------------------------------------------------------
// Stage 5 fix round 1.

const SESSION = '0b9d5c3e-7a51-4a4e-9a51-2f3b8d6c1a77';
/** Two accounts priced by their own weeks, three days left (Reviewer A's
 * simulation; Codex kept at its recorded state), the session on `owner`. */
const week3 = (now, used) => ({observed_at_ms: now - 1000, valid_until_ms: now + 600000, plan: 'claude:max:default_claude_max_20x',
  windows: [{used_percent: used, resets_at_ms: now + 3 * DAY, window_minutes: 10080}]});
function sessionCatalog(n, usedA, usedB, owner) {
  const {q, c, now} = twoAccounts(n, {codex: true});
  c.routing_law.pools = {...(c.routing_law.pools?.openai_codex ? {openai_codex: c.routing_law.pools.openai_codex} : {}),
    [`anthropic_shared@${A}`]: week3(now, usedA), [`anthropic_shared@${B}`]: week3(now, usedB)};
  if (owner) c.claude_session_account_id = owner;
  return {q, c, now};
}
function lawBind(c, request, session) {
  const task = taskOf(c, request, session);
  const plan = hostPlan(task, c);
  const {decisions, routes} = resolveRoutePlan(plan, task, c, clockOf(c));
  const id = plan.final_node_id ?? plan.nodes[0].id;
  return {row: c.candidates.find(r => r.id === decisions[id].resolved_candidate_id), decision: decisions[id], route: routes[id]};
}
const keyOf = row => `${row.surface}:${row.model}@${row.effort}`;
const eqOf = (law, row) => law.candidates.find(([key]) => key === lawReceiptKey(row))?.[3];

test('S5-D1 (amended): a resumable bind on the dearer session instance keeps its account while it is the cheapest lawKey', () => {
  // A reference (#6 writes, #9 reads) and a writer's law row (#22) bind as the
  // only node without a ladder: the attempt that can resume.
  for (const n of [6, 9, 22]) {
    const {q, c} = sessionCatalog(n, 50.0, 50.2, B);
    const kept = lawBind(c, q.request, SESSION);
    const free = lawBind({...c, claude_session_account_id: undefined}, q.request, null);
    assert.equal(free.row.account_id, A, `#${n}: without a session the cheaper instance is the argmin`);
    assert.equal(kept.row.account_id, B, `#${n}: ${kept.decision.reason}`);
    assert.equal(kept.route.ladder, null, `#${n}: no ladder`);
    assert.equal(keyOf(kept.row), keyOf(free.row), 'the law still chose surface, model and effort');
    assert.match(kept.decision.reason, /(^|;)claude_account_kept_for_session;/);
    // Priced and receipted as itself: the receipt's argmin names B's instance and its own E[Q].
    assert.equal(kept.route.law.argmin, lawReceiptKey(kept.row));
    assert.equal(kept.route.law.eq, eqOf(kept.route.law, kept.row));
    assert.ok(eqOf(kept.route.law, kept.row) > eqOf(kept.route.law, free.row), 'B is the dearer instance');
    const outside = kept.route.law.candidates.filter(([key, , , eq, excluded]) => excluded === null &&
      !key.startsWith(keyOf(kept.row))).map(([, , , eq]) => eq);
    assert.ok(outside.every(eq => eq >= kept.route.law.eq - 1e-12), 'no other lawKey is cheaper than the kept row');
  }
  // A laddered law row (#2, #10) never resumes on its first attempt: the argmin binds.
  for (const n of [2, 10]) {
    const {q, c} = sessionCatalog(n, 50.0, 50.2, B);
    const bound = lawBind(c, q.request, SESSION);
    assert.ok(bound.route.ladder, `#${n}: a laddered row`);
    assert.equal(bound.row.account_id, A, `#${n}: ${bound.decision.reason}`);
    assert.ok(!bound.decision.reason.includes('claude_account_kept_for_session'), bound.decision.reason);
  }
});

test('S5-D1: a session on an instance dearer than another lawKey (here Codex) binds the argmin and starts fresh', () => {
  // B's week nearly spent: its Fable row is dearer than Codex's best row, A's cheaper than both.
  const {q, c} = sessionCatalog(6, 40, 99, B);
  const bound = lawBind(c, q.request, SESSION);
  const law = bound.route.law;
  const bRow = c.candidates.find(r => r.account_id === B && keyOf(r) === keyOf(bound.row) && r.scope === bound.row.scope);
  const codexBest = Math.min(...law.candidates.filter(([key, , , , excluded]) => excluded === null && key.startsWith('codex:'))
    .map(([, , , eq]) => eq));
  assert.ok(Number.isFinite(codexBest) && eqOf(law, bRow) > codexBest && law.eq < codexBest, 'the scenario holds');
  assert.equal(bound.row.account_id, A);
  assert.equal(claudeSessionHome(c, bound.row), false, 'a fresh session with the memory handoff');
  assert.ok(!bound.decision.reason.includes('claude_account_kept_for_session'), bound.decision.reason);
});

test('S5-D1: a session on the cheaper instance is unchanged; one account never takes the rule', () => {
  const {q, c} = sessionCatalog(2, 50.0, 50.2, A);
  const bound = lawBind(c, q.request, SESSION);
  assert.equal(bound.row.account_id, A);
  assert.ok(!bound.decision.reason.includes('claude_account_kept_for_session'));
  const single = lawCatalog(question(2), question(2).intent);
  const one = lawBind({...single, claude_session_account_id: A}, question(2).request, SESSION);
  assert.equal(poolAccount(one.row.quota_pool), null);
  assert.ok(!one.decision.reason.includes('claude_account_kept_for_session'));
});

test("S5-D1 (amended): a laddered row's escalation prefers the session account's reference; otherwise the cheapest", () => {
  const targetOf = (c, bound) => c.candidates.find(r => r.id === bound.route.ladder?.reference_candidate_id);
  // #10: a laddered Sonnet row on A (the argmin); its Fable reference moves to B, the session's account.
  {
    const {q, c} = sessionCatalog(10, 50.0, 50.2, B);
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(bound.row.account_id, A, bound.decision.reason);
    const target = targetOf(c, bound);
    assert.equal(target.account_id, B); assert.equal(target.surface, 'claude'); assert.equal(target.model, 'claude-fable-5-1');
    assert.match(bound.decision.reason, /(^|;)claude_escalation_on_session_account;/);
    // The law priced the escalation at the cheapest instance: the same E[Q] as with no session.
    const free = lawBind({...c, claude_session_account_id: undefined}, q.request, null);
    assert.equal(targetOf(c, free).account_id, A);
    assert.equal(bound.route.law.eq, free.route.law.eq);
    assert.equal(bound.row.id, free.row.id);
  }
  // A session account without that reference row (B's Fable rows gone): the cheapest instance.
  {
    const {q, c} = sessionCatalog(10, 50.0, 50.2, B);
    c.candidates = c.candidates.filter(r => !(r.account_id === B && r.model === 'claude-fable-5-1'));
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(targetOf(c, bound).account_id, A);
    assert.ok(!bound.decision.reason.includes('claude_escalation_on_session_account'));
  }
  // The session account's reference row cannot run now (B's Fable rows unavailable): the cheapest instance.
  {
    const {q, c} = sessionCatalog(10, 50.0, 50.2, B);
    for (const r of c.candidates) if (r.account_id === B && r.model === 'claude-fable-5-1') r.availability = 'unavailable';
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(bound.row.account_id, A);
    assert.equal(targetOf(c, bound).account_id, A);
    assert.ok(!bound.decision.reason.includes('claude_escalation_on_session_account'));
  }
  // The session account's week is used up (its reference is not finitely priced): the cheapest instance.
  {
    const {q, c} = sessionCatalog(10, 50.0, 100, B);
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(bound.row.account_id, A);
    assert.equal(targetOf(c, bound).account_id, A);
    assert.ok(!bound.decision.reason.includes('claude_escalation_on_session_account'));
  }
  // A chat-lane escalation (#2: claude-chat Fable) never resumes: not moved.
  {
    const {q, c} = sessionCatalog(2, 50.0, 50.2, B);
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(targetOf(c, bound).surface, 'claude-chat');
    assert.equal(targetOf(c, bound).account_id, A);
    assert.ok(!bound.decision.reason.includes('claude_escalation_on_session_account'));
  }
  // Two nodes: no node can resume, nothing is kept or moved.
  {
    const {q, c} = sessionCatalog(10, 50.0, 50.2, B);
    const task = taskOf(c, q.request, SESSION);
    const one = hostPlan(task, c);
    const two = {...one, nodes: [one.nodes[0], {...one.nodes[0], id: one.nodes[0].id + '_b'}]};
    const {decisions, routes} = resolveRoutePlan(two, task, c, clockOf(c));
    for (const node of two.nodes) {
      assert.equal(c.candidates.find(r => r.id === decisions[node.id].resolved_candidate_id).account_id, A);
      const target = routes[node.id].ladder?.reference_candidate_id;
      if (target) assert.equal(c.candidates.find(r => r.id === target).account_id, A);
      assert.ok(!/claude_account_kept_for_session|claude_escalation_on_session_account/.test(decisions[node.id].reason));
    }
    const {q: q9, c: c9} = sessionCatalog(9, 50.0, 50.2, B);
    const task9 = taskOf(c9, q9.request, SESSION), one9 = hostPlan(task9, c9);
    const two9 = {...one9, nodes: [one9.nodes[0], {...one9.nodes[0], id: one9.nodes[0].id + '_b'}]};
    const bound9 = resolveRoutePlan(two9, task9, c9, clockOf(c9)).decisions;
    for (const node of two9.nodes) {
      assert.equal(c9.candidates.find(r => r.id === bound9[node.id].resolved_candidate_id).account_id, A, 'a reference node of two');
      assert.ok(!bound9[node.id].reason.includes('claude_account_kept_for_session'));
    }
  }
});

// Fix round 3 (H4, Reviewer A's N3): synthetic catalogs for the S5-D1 guards
// no owner question reaches (mutants Y27, Y29; Y26 is unreachable, below).
test("S5-D1 (H4, Y27): an escalation never moves to the session account's reference of another model (two plans)", () => {
  // B's plan offers no Fable, so its own top model is its reference (Opus, read
  // as frontier here). With B's week nearly spent the law's escalation is A's
  // Fable, the cheapest reference of the family: it stays there. B's Opus has
  // the same effort and scope, and is priced: only the model differs.
  const {q, c} = sessionCatalog(10, 50, 90, B);
  c.model_tiers = {...c.model_tiers, 'claude-opus-5-5': 'frontier'};
  c.candidates = c.candidates.filter(r => !(r.account_id === B && ['claude-fable-5-1', 'fable'].includes(r.model)));
  const bound = lawBind(c, q.request, SESSION);
  const target = c.candidates.find(r => r.id === bound.route.ladder?.reference_candidate_id);
  assert.equal(bound.row.account_id, A, bound.decision.reason);
  assert.equal(target.account_id, A);
  assert.equal(keyOf(target), 'claude:claude-fable-5-1@max');
  assert.ok(!bound.decision.reason.includes('claude_escalation_on_session_account'), bound.decision.reason);
  assert.ok(c.candidates.some(r => r.account_id === B && keyOf(r) === 'claude:claude-opus-5-5@max' && r.scope === target.scope &&
    r.availability === 'available'), 'the session account offers a reference of another model at that effort');
});

test("S5-D1 (H4, Y29): a chat-lane reference argmin is never kept on the session account (a chat row never resumes)", () => {
  // Chat-lane requests whose only runnable rows are the claude-chat Fable
  // references: the law's argmin is A's (the cheaper instance), and B, which
  // holds the session, offers the same row. Keeping it would cost more and
  // resume nothing.
  for (const n of [2, 4]) {
    const {q, c} = sessionCatalog(n, 50.0, 50.2, B);
    for (const r of c.candidates) if (keyOf(r) !== 'claude-chat:claude-fable-5-1@max') r.availability = 'unavailable';
    const bound = lawBind(c, q.request, SESSION);
    assert.equal(keyOf(bound.row), 'claude-chat:claude-fable-5-1@max', `#${n}: ${bound.decision.reason}`);
    assert.equal(bound.route.ladder, null, `#${n}: the reference binds`);
    assert.equal(bound.row.account_id, A, `#${n}: ${bound.decision.reason}`);
    assert.ok(!bound.decision.reason.includes('claude_account_kept_for_session'), bound.decision.reason);
    assert.equal(claudeSessionHome(c, bound.row), false);
    assert.ok(c.candidates.some(r => r.account_id === B && keyOf(r) === keyOf(bound.row) && r.availability === 'available'));
  }
});

test('S5-D1 (H4, Y26): a REVAS verified start never meets a session account, so no judge is ever moved', () => {
  // The only judge is the REVAS check of the local row's verified start, and
  // the local row is a first-turn path (withoutConversation: no Claude
  // session), while the session-account rule needs one. #11 read as science:
  // with no session the verified start binds, its repair at its judge's row;
  // with the session on B the local row is not offered at all.
  const {q, c} = sessionCatalog(11, 50.0, 50.2, B);
  c.routing_law = {...c.routing_law, reading: {...c.routing_law.reading, skills: ['science']}};
  const first = lawBind(c, q.request, null);
  assert.equal(first.row.surface, 'local', first.decision.reason);
  assert.equal(first.route.ladder.verifier.kind, 'revas_check');
  assert.equal(first.route.ladder.reference_candidate_id, first.route.ladder.verifier.candidate_id, 'the repair runs at the judge');
  assert.ok(!first.decision.reason.includes('claude_escalation_on_session_account'));
  const later = lawBind(c, q.request, SESSION);
  assert.equal(later.route.law.candidates.some(([key]) => key.startsWith('local:')), false, 'no local row with a session');
  assert.equal(later.route.ladder?.verifier ?? null, null, later.decision.reason);
});

/** Fix round 2 (S5-D1 amended): an owner question's law catalog through a
 * real durable Core at the current time, with a fake executor, read on the
 * tickets (`native_resume_session_id`), never on claudeSessionHome alone.
 * `failFirst`: the first attempt runs and fails with no effects (a laddered
 * descent then escalates to its reference). */
function shifted(value, delta) {
  if (Array.isArray(value)) return value.map(v => shifted(v, delta));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key, v]) =>
    [key, key.endsWith('_ms') && typeof v === 'number' && v > 1e12 ? v + delta : shifted(v, delta)]));
  return value;
}
async function lawConversation(t, n, turns) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-two-accounts-law-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const q = question(n), state = {};
  const catalogNow = () => {
    const {c} = sessionCatalog(n, state.usedA, state.usedB, state.owner);
    return shifted(c, Date.now() - clockOf(c));
  };
  const tickets = [];
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 2, maximumReadWorkersPerPool: 2,
    hostAutoPlan: true,
    catalog: async value => ({...catalogNow(), task_id: value.task_id, request_sha256: value.request_sha256}),
    execute: async ticket => { tickets.push(ticket);
      return state.failFirst && state.attempts++ === 0 ? {...recordOf(ticket), acknowledged_config: ticket.selected_config,
        status: 'failed', dispatch_stage: 'dispatched', side_effects: 'none', output: null, execution_verified: false,
        task_verified: false, task_quality: 'unverified', parity_state: 'unverified', error: 'native_outcome_uncertain',
        native_summary: null, native_turn_terminated: true} : answered(ticket); },
    verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  const results = [];
  for (const turn of turns) {
    Object.assign(state, {failFirst: false, attempts: 0}, turn);
    const policyText = 'fixture policy';
    const scope = catalogNow().owner_scope;
    const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
      claude_session_id: state.owner ? SESSION : null, require_read_only: scope !== 'workspace_write', owner_policy: null};
    const c = catalogNow();
    const value = {schema: 1, task_id: 'task-' + randomUUID(), request: q.request, request_sha256: sha(q.request), objective: q.request,
      policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
      ...(c.routing_intent_v2 === undefined ? {} : {routing_intent_policy_version: c.routing_intent_v2.version})};
    const first = tickets.length;
    await runtime.submit(value);
    const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
    results.push({done, tickets: tickets.slice(first).map(ticket => ({account: ticket.selected_config.account_id,
      surface: ticket.selected_config.surface, resume: ticket.native_resume_session_id ?? null})),
      reason: done.children[0]?.routing_decision?.reason ?? ''});
  }
  return results;
}

test('S5-D1 (amended, runtime): the kept reference resumes; a laddered descent runs fresh on the argmin and its escalation resumes', async t => {
  // #9 (reference, read) and #22 (writer): bound on the session account B, the ticket resumes.
  for (const n of [9, 22]) {
    const [run] = await lawConversation(t, n, [{usedA: 50.0, usedB: 50.2, owner: B}]);
    assert.equal(run.done.state, 'returned_unverified', run.done.error);
    assert.deepEqual(run.tickets.map(x => [x.account, x.resume]), [[B, SESSION]], `#${n}`);
  }
  // #10 (laddered): the descent on A (the argmin) runs fresh; it fails with no
  // effects, so the node escalates to B's reference, which resumes.
  {
    const [run] = await lawConversation(t, 10, [{usedA: 50.0, usedB: 50.2, owner: B, failFirst: true}]);
    assert.equal(run.done.state, 'returned_unverified', run.done.error);
    assert.deepEqual(run.tickets.map(x => [x.account, x.surface, x.resume]), [[A, 'claude', null], [B, 'claude', SESSION]]);
  }
  // The session on A, the cheaper account: descent and escalation on A, the escalation resumes.
  {
    const [run] = await lawConversation(t, 10, [{usedA: 50.0, usedB: 50.2, owner: A, failFirst: true}]);
    assert.deepEqual(run.tickets.map(x => [x.account, x.resume]), [[A, null], [A, SESSION]]);
  }
  // A laddered row that succeeds: one fresh attempt on A, nothing kept.
  {
    const [run] = await lawConversation(t, 10, [{usedA: 50.0, usedB: 50.2, owner: B}]);
    assert.deepEqual(run.tickets.map(x => [x.account, x.resume]), [[A, null]]);
    assert.ok(!run.reason.includes('claude_account_kept_for_session'), run.reason);
  }
});

test("S5-D1 (amended, runtime): Reviewer A's ten-turn conversation, read on the tickets", async t => {
  // #6 (a reference writer) and #10 (a laddered read), from a first turn with no session.
  for (const [n, step] of [[6, .5], [6, .05], [10, .5], [10, .05]]) {
    let usedA = 50.0, usedB = 50.2, owner = null;
    const turns = [];
    for (let turn = 0; turn < 10; turn++) {
      const [run] = await lawConversation(t, n, [{usedA, usedB, owner}]);
      assert.equal(run.done.state, 'returned_unverified', run.done.error);
      assert.equal(run.tickets.length, 1);
      turns.push(run.tickets[0]);
      owner = run.tickets[0].account;
      if (owner === A) usedA += step; else usedB += step;
    }
    const followUps = turns.slice(1);
    if (n === 6) assert.ok(followUps.every(x => x.resume === SESSION), `#6 at ${step}: every follow-up resumes`);
    // A laddered row's first attempt never resumes, on any account: it binds the
    // argmin (the cheaper account each turn), never the dearer one for nothing.
    else assert.ok(followUps.every(x => x.resume === null), `#10 at ${step}`);
  }
});

test('F10: law receipts keep the instance; the competitor digest names it; one account is byte-identical', async t => {
  const {q, c} = sessionCatalog(2, 50.0, 50.2, null);
  const {route} = lawBind(c, q.request, null);
  const keys = route.law.candidates.map(([key]) => key);
  assert.equal(new Set(keys).size, keys.length, 'no two instances share an entry');
  for (const account of [A, B])
    assert.ok(keys.some(key => key.endsWith(`|anthropic_shared@${account}`)), account.slice(0, 8));
  assert.ok(keys.filter(key => key.startsWith('codex:')).every(key => !key.includes('|')), 'Codex keys unchanged');
  assert.match(route.law.argmin, /\|anthropic_shared@/);
  // An unpriced row is listed under its own instance: on a Pro plan B's Fable
  // rows are plan-gated (unpriced), A's Fable rows stay priced.
  const unpriced = structuredClone(c);
  unpriced.routing_law.pools[`anthropic_shared@${B}`] = {...unpriced.routing_law.pools[`anthropic_shared@${B}`], plan: 'claude:pro:default'};
  const exclusions = lawBind(unpriced, q.request, null).route.law.quota_exclusions;
  const fable = Object.keys(exclusions).filter(key => key.includes(':claude-fable-5-1@'));
  assert.ok(fable.length > 0 && fable.every(key => key.endsWith(`|anthropic_shared@${B}`)), JSON.stringify(fable));
  assert.ok(fable.every(key => exclusions[key] === 'plan_gated_model'));
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-two-accounts-receipt-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const compact = compactLawReceipt(route.law, dir);
  const pools = compact.candidates_digest.counts.pool.counts;
  assert.ok(pools[`anthropic_shared@${A}`] > 0 && pools[`anthropic_shared@${B}`] > 0, JSON.stringify(pools));
  assert.ok(compact.candidates_digest.nearest_competitors.every(row => row.pool !== 'anthropic_shared'),
    'each competitor names its instance');
  assert.ok(compact.candidates_digest.nearest_competitors.some(row => row.pool.startsWith('anthropic_shared@')));
  // One account: the receipt key is the lawKey.
  for (const n of [2, 6, 10]) {
    const single = routeOf(question(n).request, lawCatalog(question(n), question(n).intent));
    assert.ok(single.law.candidates.every(([key]) => !key.includes('|')));
    assert.equal(single.law.argmin, single.route);
    assert.equal(lawReceiptKey(single.candidate), single.route);
  }
});

test("F11: an instance without its own reference row takes its family's listed reference for the ledger correction", () => {
  // Question 11 read as science (a row below the reference stays admissible);
  // B's Fable rows are gone (its Fable week spent), A keeps its reference.
  const q = question(11);
  const {c} = twoAccounts(11, {codex: true});
  c.routing_law = {...c.routing_law, reading: {...c.routing_law.reading, skills: ['science']}};
  c.candidates = c.candidates.filter(r => !(r.account_id === B && ['claude-fable-5-1', 'fable'].includes(r.model)));
  assert.ok(!c.candidates.some(r => r.account_id === B && c.model_tiers[r.model] === 'frontier'), 'B lists no reference row');
  const route = learned => {
    const task = taskOf(c, q.request);
    const plan = hostPlan(task, c, {lawLearned: learned});
    const {routes} = resolveRoutePlan(plan, task, c, clockOf(c), {lawLearned: learned});
    return routes[plan.nodes[0].id].law;
  };
  const entry = (law, account) => law.candidates.find(([key]) => key === `claude-chat:claude-opus-5-5@xhigh|anthropic_shared@${account}`);
  const before = route(null);
  for (const account of [A, B]) assert.match(entry(before, account)[1], /^b:.*\*/, 'admitted on inferred values');
  const failed = route(new Map([['claude-opus-5-5@xhigh|' + before.family, {runs: 1, failures: 1}]]));
  for (const account of [A, B]) {
    assert.match(entry(failed, account)[1], /^x:.*ledger=fail\[\+\d/, account.slice(0, 8));
    assert.equal(entry(failed, account)[4], 'no_evidence');
  }
});

// Runtime fixtures (a real durable Core, a fake executor; no provider call).
// Rows carry the builder's ids, so an account-set change renames rows the way
// the host's catalog does.
function liveRow(account, {instance = true, remaining = .7, model = 'claude-fable-5-1', effort = 'max', scope = 'read_only',
                           surface = 'claude', evidence = null} = {}) {
  const now = Date.now(), codex = surface === 'codex', family = codex ? 'openai_codex' : 'anthropic_shared';
  const id = builderID({surface, model, effort, scope}, account, instance);
  return {id, surface, transport: codex ? 'codex_app_server' : 'claude_cli', account_id: account, model, effort,
    tools: scope === 'read_only' ? ['read', 'execute'] : ['read', 'write', 'execute'], scope, permission_profile: scope,
    quota_pool: instance ? family + '@' + account : family, ...(instance ? {pool_family: family} : {}),
    allowed_paths: scope === 'workspace_write' ? ['**'] : [], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: remaining,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1,
    ...(evidence === null ? {} : {quota_evidence: {observed_at_ms: now - 100, observed_remaining_fraction: remaining,
      fresh_until_ms: now - 100 + 120_000, retention_until_ms: now - 100 + 600_000, reset_at_ms: null, capacity_fraction: 1,
      limiting_reset_at_ms: null}})};
}
const CODEX_ACCOUNT = 'c0dexacc-0003-4c4c-8c8c-000000000003';
const MODEL_TIERS = {'claude-fable-5-1': 'frontier', 'claude-opus-5-5': 'workhorse', 'gpt-6-astra': 'frontier',
  'claude-haiku-4-5-20251001': 'fast'};
// A catalog states tiers only for the models it offers (as the host builds it).
const tiersOf = rows => Object.fromEntries(Object.entries(MODEL_TIERS).filter(([model]) => rows.some(r => r.model === model)));
const recordOf = ticket => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
  candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
  acknowledged_config: ticket.selected_config, observed_config: null, native_receipt: '/private/fixture/receipt-' + ticket.attempt_id,
  usage: {input_tokens: 0, output_tokens: 0}});
const notDispatched = (ticket, error, extra = {}) => ({...recordOf(ticket), status: 'failed', dispatch_stage: 'not_dispatched',
  side_effects: 'none', output: null, execution_verified: false, task_verified: false, task_quality: 'unverified',
  parity_state: 'unverified', error, native_summary: null, acknowledged_config: null, ...extra});
const answered = ticket => ({...recordOf(ticket), status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none',
  output: 'answer', execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
  native_summary: JSON.stringify({node: ticket.node_id})});
/** One task through a real runtime: `rows(call)` builds each catalog (call 1 is the bind). */
async function runTask(t, {rows, execute, write = false, attempts = 3, session = null, owner = undefined, request = null}) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-two-accounts-run-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const policyText = 'Stage 5 fixture policy: candidates do not grant authority.';
  const text = request ?? (write ? 'Fix the typo in README.md' : 'What does the interval rule in this workspace mean?');
  const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: session, require_read_only: !write, owner_policy: null};
  const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: attempts, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  let calls = 0; const tickets = []; let runtime = null;
  runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 2, maximumReadWorkersPerPool: 2, hostAutoPlan: true,
    catalog: async task => { calls++; const candidates = rows(calls); return {schema: 1, task_id: task.task_id,
      request_sha256: task.request_sha256, candidates, model_tiers: tiersOf(candidates), owner_scope: write ? 'workspace_write' : 'read_only',
      chat_lane_eligible: false, request_class: write ? 'writer' : 'readonly_lookup',
      ...(owner === undefined ? {} : {claude_session_account_id: owner})}; },
    execute: async ticket => { tickets.push(ticket); return execute(ticket, tickets.length, runtime); },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  try {
    await runtime.submit(value);
    const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
    return {done, tickets, calls, events: runtime.events({schema: 1, task_id: value.task_id}),
      snapshot: runtime._load(value.task_id)};
  } finally { await runtime.close(); }
}
const accountOf = ticket => ticket.selected_config.account_id.slice(0, 8);

test('S5-D2: an account set changing between bind and a retry (2 to 1, 1 to 2) re-resolves; steady two is unchanged', async t => {
  const refused = (ticket, n) => n === 1 ? notDispatched(ticket, 'provider_quota_rejected_before_execution') : answered(ticket);
  const cases = [
    ['steady two', () => [liveRow(A), liveRow(B)], () => [liveRow(A, {remaining: 0}), liveRow(B)], ['a1b2c3d4', 'b5c6d7e8']],
    ['2 to 1', () => [liveRow(A), liveRow(B)], () => [liveRow(B, {instance: false})], ['a1b2c3d4', 'b5c6d7e8']],
    ['1 to 2', () => [liveRow(A, {instance: false})], () => [liveRow(A, {remaining: 0}), liveRow(B)], ['a1b2c3d4', 'b5c6d7e8']]];
  for (const [label, bind, refresh, accounts] of cases) {
    const run = await runTask(t, {rows: call => call === 1 ? bind() : refresh(), execute: refused});
    assert.equal(run.done.state, 'returned_unverified', `${label}: ${run.done.error}`);
    assert.deepEqual(run.tickets.map(accountOf), accounts, label);
    assert.ok(run.events.some(event => event.kind === 'candidate_re_resolved'), label);
  }
  // The a782aa83 id (no pool in the id) renames a row in place: Core's
  // refresh refuses the changed configuration and holds the task, which the
  // builder's new id avoids (the comparison itself is not relaxed).
  const sameID = (account, instance) => ({...liveRow(account, {instance}), id: builderID({surface: 'claude',
    model: 'claude-fable-5-1', effort: 'max', scope: 'read_only'}, account, false)});
  const old = await runTask(t, {rows: call => call === 1 ? [sameID(A, true), sameID(B, true)] : [sameID(B, false)], execute: refused});
  assert.equal(old.done.state, 'held'); assert.equal(old.done.error, 'candidate_configuration_changed');
});

test('S5-D2: a Codex-bound task whose catalog listed Claude rows still continues when the Claude set changes', async t => {
  const codex = () => liveRow(CODEX_ACCOUNT, {instance: false, surface: 'codex', model: 'gpt-6-astra', effort: 'max'});
  const run = await runTask(t, {rows: call => call === 1 ? [codex(), liveRow(A), liveRow(B)] : [codex(), liveRow(B, {instance: false})],
    execute: (ticket, n) => n === 1 ? notDispatched(ticket, 'provider_quota_rejected_before_execution') : answered(ticket)});
  assert.equal(run.done.state, 'returned_unverified', run.done.error);
  assert.equal(run.tickets[0].selected_config.quota_pool, 'openai_codex');
  assert.equal(run.tickets.length, 2);
});

test('F4: a row whose account is no longer dispatchable is a typed record before launch: uncharged, the instance avoided, the family preferred', async t => {
  for (const write of [false, true]) {
    const scope = write ? 'workspace_write' : 'read_only';
    // Catalog order: A, Codex, B. Without the family preference Codex (rank 1) would bind next.
    const rows = () => [liveRow(A, {scope}), liveRow(A, {scope, model: 'claude-opus-5-5'}),
      liveRow(CODEX_ACCOUNT, {instance: false, surface: 'codex', model: 'gpt-6-astra', effort: 'max', scope}), liveRow(B, {scope})];
    const run = await runTask(t, {write, attempts: 1, rows,
      execute: (ticket, n) => n === 1 ? notDispatched(ticket, 'native_account_unavailable') : answered(ticket)});
    assert.equal(run.done.state, 'returned_unverified', `${scope}: ${run.done.error}`);
    assert.deepEqual(run.tickets.map(accountOf), ['a1b2c3d4', 'b5c6d7e8'], scope);
    assert.match(run.snapshot.children[0].routing_decision.reason, /^re_resolved_after:native_account_unavailable;/);
    const avoided = run.snapshot.children[0].avoided_candidate_ids;
    assert.ok(rows().filter(r => r.account_id === A).every(r => avoided.includes(r.id)), 'every row of the instance is avoided');
    assert.equal(run.snapshot.children[0].attempt_history[0].state, 'verified_not_dispatched');
  }
  // Core accepts the reason only on a not-dispatched, no-effect record.
  const forged = await runTask(t, {rows: () => [liveRow(A), liveRow(B)],
    execute: ticket => ({...answered(ticket), status: 'failed', execution_verified: false, task_quality: 'failed',
      error: 'native_account_unavailable'})});
  assert.equal(forged.done.state, 'effects_uncertain'); assert.equal(forged.done.error, 'execution_receipt_invalid');
});

test("F9 (M1): an instance's lease is its account's family key, the key the one-account build wrote", async t => {
  const seen = [];
  const run = await runTask(t, {rows: () => [liveRow(B)], execute: (ticket, n, runtime) => {
    seen.push(...runtime.db.prepare('SELECT pool_key FROM quota_leases').all().map(row => row.pool_key));
    seen.push(...runtime.db.prepare('SELECT pool_key FROM pool_claims').all().map(row => row.pool_key));
    return answered(ticket); }});
  assert.equal(run.done.state, 'returned_unverified', run.done.error);
  assert.deepEqual([...new Set(seen)], ['anthropic_shared:' + B]);
});

test('F9 (M6): a model two instances offer is scored by its best instance (quota_scores max)', () => {
  // No law: R11 ranks the pools' reference offers by their model's quota score.
  const now = Date.now();
  const rows = [liveRow(A, {remaining: .9, evidence: true}), liveRow(B, {remaining: .1, evidence: true}),
    liveRow(CODEX_ACCOUNT, {instance: false, surface: 'codex', model: 'gpt-6-astra', effort: 'max', remaining: .5, evidence: true})];
  const catalog = {schema: 1, task_id: 'task-m6', request_sha256: sha('m6'), candidates: rows, model_tiers: tiersOf(rows),
    owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'readonly_lookup'};
  const task = {...taskOf(catalog, 'm6'), request_sha256: sha('m6')};
  const plan = hostPlan(task, catalog);
  const {decisions} = resolveRoutePlan(plan, task, catalog, now);
  const bound = rows.find(r => r.id === decisions[plan.nodes[0].id].resolved_candidate_id);
  assert.equal(bound.account_id, A, decisions[plan.nodes[0].id].reason);
});

test('F9 (M10): a certified descent escalates to its family\'s other instance before another family', async () => {
  const {registerNodeVerifiers} = await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  const registry = await registerNodeVerifiers(new Map([['fixture-sound', {id: 'fixture-sound', scope: 'read_only',
    surfaces: ['agent', 'chat'], soundness: 'sound_full', applies: () => true,
    verify: async input => ({passed: typeof input.output === 'string' && input.output.startsWith('answer from '), reason: 'fixture'}),
    refutations: [{instruction: 'Do one bounded task', output: 'fixture wrong answer'}]}]]));
  // A (first) offers the cheap certified tier but no reference; Codex (rank 1)
  // and B (rank 2) offer theirs. The escalation target is B's Fable.
  const rows = [liveRow(A, {model: 'claude-haiku-4-5-20251001', effort: 'none'}),
    liveRow(CODEX_ACCOUNT, {instance: false, surface: 'codex', model: 'gpt-6-astra', effort: 'max'}), liveRow(B)];
  const catalog = {schema: 1, task_id: 'task-m10', request_sha256: sha('m10'), candidates: rows, model_tiers: tiersOf(rows)};
  const task = {...taskOf(catalog, 'm10'), request_sha256: sha('m10')};
  const plan = {schema: 1, task_id: task.task_id, request_sha256: task.request_sha256, nodes: [{id: 'n',
    instruction: 'Do one bounded task', dependencies: [], kind: 'agent', scope: 'read_only', owned_paths: [], context_refs: []}]};
  const {decisions, routes} = resolveRoutePlan(plan, task, catalog, Date.now(), {verifierRegistry: registry});
  assert.equal(decisions.n.quota_pool, 'anthropic_shared@' + A, decisions.n.reason);
  assert.equal(routes.n.ladder?.reference_candidate_id, rows[2].id, JSON.stringify(routes.n.ladder));
});

test('F9 (M15): a stated succession is dropped while an instance still offers the outgoing reference', () => {
  const {q, c} = twoAccounts(6);
  const task = taskOf(c, q.request);
  c.reference_succession = [{pool: 'anthropic_shared', outgoing: 'claude-fable-5-1', successor: 'claude-fable-5-2', reason: 'delisted'}];
  assert.ok(c.candidates.some(r => r.model === 'claude-fable-5-1' && poolAccount(r.quota_pool) !== null));
  const write = process.stderr.write;
  process.stderr.write = () => true;
  try { assert.equal(validateCatalog(structuredClone(c), task).reference_succession, undefined); }
  finally { process.stderr.write = write; }
});
