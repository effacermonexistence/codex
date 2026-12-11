// Release 7a phase 2, slice C2 (PLAN-7A-P2 step 5 item 7; DESIGN-7A §2.3 rows 6-7, §4.3, §8.1 T-K1..T-K4).
// Core accepts a uniform service-tier catalog and nothing else (T-K1); prices a tier row at its twin's rate times the
// published multiplier, provisional, basis suffixed, unpriced without a multiplier (T-K3); the S7-L4 Ultrafast
// allowance guard (T-K4); a Standard row and an un-named catalog are untouched. Pure functions on the recorded owner
// catalogs (routing-law-replay); no provider, model, network or HOME state. T-K2 (the ticket copy) is covered by the
// host's ExecutionTicket decode in the Swift slice-C fixture, the live check, and the runtime test below (S7-L35).
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {lawCatalog} from '../routing-law-replay.mjs';
import {createRCCRuntime, hostContextFingerprint, lawRowRate, lawServiceTierRate, routingLawTable, validateCatalog}
  from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const TABLE = routingLawTable();
const OWNER = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'routing-law-owner-questions.json'), 'utf8'));
const q1 = OWNER.questions[0];
const base = lawCatalog(q1, q1.intent);
function taskOf(catalog) {
  const policyText = 'fixture policy';
  const host = {workspace: '/tmp/rcc-7a', context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: null, require_read_only: false, owner_policy: null};
  return {schema: 1, task_id: catalog.task_id, request: q1.request, request_sha256: catalog.request_sha256, objective: q1.request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(catalog.routing_intent_v2 ? {routing_intent_policy_version: catalog.routing_intent_v2.version} : {})};
}
const codexRows = base.candidates.filter(c => c.transport === 'codex_app_server');
// Every row kept (the catalog's model facts name them all); Codex rows carry the tier, the others none.
const tiered = tier => ({...base, service_tier: tier,
  candidates: base.candidates.map(c => c.transport === 'codex_app_server' ? {...c, service_tier: tier} : c)});

test('T-K0: the recorded catalog has Codex rows and validates un-named', () => {
  assert.ok(codexRows.length > 0);
  assert.doesNotThrow(() => validateCatalog(base, taskOf(base)));
});

test('T-K1: a uniform tier catalog passes; a mixed catalog, a tier row without the catalog key, a tier on a non-Codex row and an unknown id are rejected', () => {
  for (const tier of ['priority', 'ultrafast', 'default']) assert.doesNotThrow(() => validateCatalog(tiered(tier), taskOf(base)), tier);
  const mixed = {...tiered('priority'), candidates: tiered('priority').candidates.map(c => c.id === codexRows[0].id ? codexRows[0] : c)};
  assert.throws(() => validateCatalog(mixed, taskOf(base)), 'a Standard row in a Fast catalog');
  const unmarked = {...base, candidates: [{...codexRows[0], service_tier: 'priority'}, ...base.candidates.slice(1)]};
  assert.throws(() => validateCatalog(unmarked, taskOf(base)), 'a tier row in an un-named catalog');
  const other = base.candidates.find(c => c.transport !== 'codex_app_server');
  if (other) assert.throws(() => validateCatalog({...tiered('priority'),
    candidates: tiered('priority').candidates.map(c => c.id === other.id ? {...c, service_tier: 'priority'} : c)}, taskOf(base)), 'a tier on a non-Codex row');
  assert.throws(() => validateCatalog(tiered('flex'), taskOf(base)), 'an unknown tier id');
});

test('T-K3: a tier row is its twin x m, provisional, basis suffixed; unpriced without a multiplier; Standard untouched', () => {
  const now = q1.now_ms ?? Date.now();
  const row = codexRows.find(c => TABLE.service_tiers.tiers.priority.multiplier[c.model] !== undefined) ?? codexRows[0];
  const twin = lawRowRate(base, TABLE, row, now);
  assert.deepEqual(lawServiceTierRate(TABLE, row, twin), twin, 'a Standard row is unchanged');
  assert.deepEqual(lawServiceTierRate(TABLE, {...row, service_tier: 'default'}, twin), twin, 'a default row is unchanged');
  const m = TABLE.service_tiers.tiers.priority.multiplier[row.model];
  const fast = lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, twin);
  if (m !== undefined && twin.rate !== null && Number.isFinite(twin.rate)) {
    assert.equal(fast.rate, twin.rate * m);
    assert.equal(fast.provisional, true);
    assert.equal(fast.basis, twin.basis + '_service_tier_priority');
  }
  const unpriced = lawServiceTierRate(TABLE, {...row, model: 'gpt-5.6-sol', service_tier: 'priority'}, {...twin, rate: 1});
  assert.equal(unpriced.rate, null); assert.equal(unpriced.basis, 'service_tier_unpriced');
});

test('T-K4: the Ultrafast allowance guard (S7-L4) over every open general window; its boundary; Fast has none', () => {
  const row6 = {model: 'gpt-6.2-astra', service_tier: 'ultrafast'};   // m = 6
  const two = {rate: 2, basis: 'observed_window', provisional: false, binding: {kappa: 1, remaining: 0.5},
    service_tier_windows: [{kappa: 1, remaining: 0.5}, {kappa: 2, remaining: 0.12}]};
  // kappa is in percent of the window per API-list dollar, so a row's share of a window is usd x kappa x m / 100
  // (audit of 2026-12-08: both sides of the guard are shares). The second (non-binding) window decides:
  // 2 x (0.5 x 2 x 6 / 100) = 0.12 is admitted (equality), 0.51 dollars is refused.
  assert.equal(lawServiceTierRate(TABLE, row6, two, 0.5).basis, 'observed_window_service_tier_ultrafast');
  assert.equal(lawServiceTierRate(TABLE, row6, two, 0.51).rate, Infinity);
  // A window with an unknown kappa is never skipped and never estimated from another window: the guard cannot vouch
  // for the row, however small its cost and however much of the window is left (the largest known kappa would have
  // admitted 0.05 dollars here: 2 x (0.05 x 1 x 6 / 100) = 0.006).
  const refused = r => r.rate === Infinity && r.basis === 'service_tier_allowance_guard';
  for (const remaining of [0.01, 0.9, 1]) {
    const unknown = {...two, service_tier_windows: [{kappa: 1, remaining: 0.5}, {kappa: null, remaining}]};
    for (const usd of [0.1, 0.05, 0.000001]) assert.ok(refused(lawServiceTierRate(TABLE, row6, unknown, usd)), `unknown kappa at ${remaining}, ${usd}`);
  }
  // A kappa that is no positive number is no known kappa either.
  for (const kappa of [0, -1, Number.NaN, Infinity, undefined])
    assert.ok(refused(lawServiceTierRate(TABLE, row6, {...two, service_tier_windows: [{kappa: 1, remaining: 0.5}, {kappa, remaining: 0.9}]}, 0.001)),
      'kappa ' + kappa);
  const rate = {rate: 2, basis: 'observed_window', provisional: false, binding: {kappa: 1, remaining: 0.1}};
  const row = {model: 'gpt-6.2-astra', service_tier: 'ultrafast'};
  assert.equal(lawServiceTierRate(TABLE, row, rate, 1).rate, Infinity, '2 x (1 x 1 x 6 / 100) > 0.1');
  assert.equal(lawServiceTierRate(TABLE, row, rate, 0.1).rate, 2 * 6, '2 x (0.1 x 1 x 6 / 100) < 0.1');
  assert.equal(lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, rate, 1).rate, 2 * 2, 'Fast has no guard');
  // Release 7b (S7-L44): the guard cannot vouch for an Ultrafast row without a cost estimate or a known rate: T11.
  const guard = r => r.rate === Infinity && r.basis === 'service_tier_allowance_guard';
  assert.ok(guard(lawServiceTierRate(TABLE, row, rate, null)), 'no cost estimate');
  assert.ok(guard(lawServiceTierRate(TABLE, row, rate, Number.NaN)), 'a cost that is no number');
  assert.ok(guard(lawServiceTierRate(TABLE, row, {...rate, rate: null}, 0.001)), 'no rate for the twin');
  assert.ok(guard(lawServiceTierRate(TABLE, row, {rate: 2, basis: 'observed_window', provisional: false}, 0.001)), 'no open window');
  assert.ok(guard(lawServiceTierRate(TABLE, row, {...two, service_tier_windows: [{kappa: null, remaining: 0.5}]}, 0.001)), 'no known kappa');
  assert.ok(guard(lawServiceTierRate(TABLE, row, {...two, service_tier_windows: [{kappa: 1, remaining: null}]}, 0.001)), 'no known remaining share');
  // Fast keeps its 7a pricing in the same cases (S7-L4 guards Ultrafast only).
  assert.equal(lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, rate, null).rate, 2 * 2, 'Fast without a cost estimate');
  assert.equal(lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, {...rate, rate: null}, null).rate, null, 'Fast with no twin rate');
});

// Audit of 2026-12-08: the guard's two sides are shares of one window. On the compiled table's own kappa, multiplier
// and cost cells an Ultrafast row is admitted while the window has room for twice its expected share and refused when
// it has not. (With the percent compared against the fraction, the agentic row was refused at every remaining share.)
test('T-K4 (units): the guard compares a share with a share on the compiled table\'s numbers', () => {
  assert.ok(TABLE.quota_kappa.unit.startsWith('%'), 'kappa is a percent of the window per API-list dollar');
  const kappa = TABLE.quota_kappa.plans['codex:promax'].windows['all/10080'].astra.k;
  const m = TABLE.service_tiers.tiers.ultrafast.multiplier['gpt-6-astra'];
  const cell = TABLE.quota['codex:gpt-6-astra@max'];
  const row = {model: 'gpt-6-astra', service_tier: 'ultrafast'};
  const at = remaining => ({rate: kappa, basis: 'observed_window', provisional: true, binding: {kappa, remaining},
    service_tier_windows: [{kappa, remaining}]});
  const admitted = r => r.basis === 'observed_window_service_tier_ultrafast' && r.rate === kappa * m;
  const guarded = r => r.rate === Infinity && r.basis === 'service_tier_allowance_guard';
  for (const shape of ['agentic', 'answer']) {
    const usd = cell[shape].usd, share = usd * kappa * m / 100;   // the fraction of the week one run is expected to take
    assert.ok(usd > 0 && share > 0 && share < 0.5, shape + ': the expected share is a fraction below one half');
    assert.ok(admitted(lawServiceTierRate(TABLE, row, at(1), usd)), shape + ': an untouched window admits the row');
    assert.ok(admitted(lawServiceTierRate(TABLE, row, at(2 * share * 1.01), usd)), shape + ': room for twice the share');
    assert.ok(guarded(lawServiceTierRate(TABLE, row, at(2 * share * 0.99), usd)), shape + ': less room than twice the share');
  }
  // The production path: lawRowRate hands the guard every open general window of the pool's observation. On Pro 500
  // the table prices the week: with the week alone the rule is share against share on the real cells ...
  const now = 1_800_000_000_000;
  const week = used => ({used_percent: used, resets_at_ms: now + 6 * 86_400_000, window_minutes: 10080});
  const catalogOf = windows => ({routing_law: {pools: {openai_codex: {observed_at_ms: now - 1000, valid_until_ms: now + 600_000,
    plan: 'codex:promax', windows}}}});
  const candidate = {quota_pool: 'openai_codex', model: 'gpt-6-astra', service_tier: 'ultrafast'};
  const through = (windows, usd) => lawServiceTierRate(TABLE, candidate, lawRowRate(catalogOf(windows), TABLE, candidate, now), usd);
  assert.deepEqual(lawRowRate(catalogOf([week(10)]), TABLE, candidate, now).service_tier_windows, [{kappa, remaining: 0.9}]);
  const agentic = cell.agentic.usd * kappa * m / 100, answer = cell.answer.usd * kappa * m / 100;
  assert.ok(2 * agentic > 0.1 && 2 * agentic < 0.2 && 2 * answer < 0.01, 'the two shares on the compiled cells');
  assert.equal(through([week(10)], cell.agentic.usd).basis, 'observed_window_service_tier_ultrafast', 'agentic: 0.9 of the week left');
  assert.ok(guarded(through([week(90)], cell.agentic.usd)), 'agentic: 0.1 of the week left is less than twice its share');
  assert.equal(through([week(90)], cell.answer.usd).basis, 'observed_window_service_tier_ultrafast', 'answer: 0.1 of the week left');
  // ... and a general window the table does not price (a 5-hour window on this plan) arrives with no kappa: the guard
  // cannot vouch for either row, even when that window is untouched.
  const short = used => ({used_percent: used, resets_at_ms: now + 3_600_000, window_minutes: 300});
  assert.deepEqual(lawRowRate(catalogOf([week(10), short(0)]), TABLE, candidate, now).service_tier_windows,
    [{kappa, remaining: 0.9}, {kappa: null, remaining: 1}]);
  for (const shape of ['agentic', 'answer']) assert.ok(guarded(through([week(10), short(0)], cell[shape].usd)), shape + ': an unpriced open window');
});

// Release 7b (S7-L44): no fallback path dispatches a row the guard excluded, in the owner's words too (9a's explicit
// path): a source-level pin of the two rules in tierRouteCandidate (a behaviour test needs a catalog in which exactly
// the owner's rows are guarded; Core prices rows from its compiled table, which a fixture cannot steer).
test('S7-L44: guarded rows are withheld in every scope, and T11 looks at the rows the owner\'s words admit', () => {
  const runtime = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs'), 'utf8');
  assert.ok(runtime.includes("for (const c of catalog.candidates) if (rateOf(c).basis === 'service_tier_allowance_guard') lawUnavailableIDs.add(c.id);"),
    'every guarded row is unavailable to the fallback');
  assert.ok(runtime.includes('catalog.candidates.filter(c => intentAdmits(c, catalog.routing_intent_v2))') &&
    runtime.includes("scoped.every(c => rateOf(c).basis === 'service_tier_allowance_guard')"), 'T11 within the owner scope');
});

test('T11 (lead on Q-C1): Core holds a guard-emptied Ultrafast catalog with the code the host turns into sentence T11', () => {
  const runtime = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs'), 'utf8');
  const contract = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../Sources/OS1Context/RCCRuntimeContract.swift'), 'utf8');
  const code = 'no_dispatchable_candidate:service_tier_allowance';
  assert.ok(runtime.includes(`throw new RCCRuntimeError('${code}')`), 'Core throws the hold code');
  assert.ok(contract.includes(`public static let serviceTierAllowanceHold = "${code}"`), 'the host knows the same code');
  assert.ok(contract.includes('core.error == serviceTierAllowanceHold'), 'the host says sentence T11 for it');
});

// S7-L35 (lead, 2026-12-05): T-K2 on the real runtime. A Codex-only tier task reaches `execute` with the row's tier on
// the ticket; the same catalog un-named sends a ticket without the key (S7-L1).
test('T-K2 (runtime): the ticket carries the tier of a Codex-only tier catalog, and no key when un-named', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-7a-tk2-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const policyText = 'Release 7a fixture policy: candidates do not grant authority.';
  const request = () => {
    const text = 'What does the interval rule in this workspace mean?';
    const host = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null,
      claude_session_id: null, require_read_only: true, owner_policy: null};
    return {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
      policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  };
  const row = tier => {
    const now = Date.now(), id = 'astra-tk2-' + (tier ?? 'none');
    return {id, surface: 'codex', transport: 'codex_app_server', account_id: 'fixture-account', model: 'gpt-6.2-astra',
      effort: 'medium', tools: ['read'], scope: 'read_only', permission_profile: 'read_only', quota_pool: 'openai_codex',
      allowed_paths: [], configuration_sha256: sha('config:' + id), availability: 'available',
      availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: .8,
      quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted',
      estimated_cost_units: 1, ...(tier ? {service_tier: tier} : {})};
  };
  for (const tier of ['priority', 'ultrafast', 'default', null]) {
    const tickets = [];
    const runtime = await createRCCRuntime({stateDir: join(dir, 'state-' + randomUUID()), maximumWorkers: 2,
      maximumReadWorkersPerPool: 2, hostAutoPlan: true,
      catalog: async value => ({schema: 1, task_id: value.task_id, request_sha256: value.request_sha256,
        candidates: [row(tier)], model_tiers: {'gpt-6.2-astra': 'frontier'}, owner_scope: 'read_only',
        chat_lane_eligible: false, request_class: 'readonly_lookup', ...(tier ? {service_tier: tier} : {})}),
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
      const value = request();
      await runtime.submit(value);
      const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
      assert.equal(done.state, 'returned_unverified', `T-K2 ${tier}: ${done.error}`);
      assert.equal(tickets.length, 1, `T-K2 ${tier}: one ticket`);
      if (tier) assert.equal(tickets[0].service_tier, tier, `T-K2: the ticket carries ${tier}`);
      else assert.equal(Object.hasOwn(tickets[0], 'service_tier'), false, 'T-K2: an un-named ticket has no service_tier key');
    } finally { await runtime.close(); }
  }
});
