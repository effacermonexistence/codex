// Release 6b fix round 2 (LEAD-DECISIONS-6 S6-L20, S6-L26, S6-L27; REVIEW-6B F1, X1, F2, L15-B-1).
// S6-L20: the pool reference is the routing-law reference (or R9's stand-in) on every path. The host builder states
// each offering pool's reference model names (catalog `reference_models`); Core's reference path (REFERENCE_EFFORT,
// owner words, uncertified references, explicit route tests, stage-5 re-resolution) takes rows only from those names.
// With Fable 5.1's row absent and the tiered legacy Fable 5 offered, nothing binds claude-fable-5 as a reference: not
// under a v1 or a v2 effort word, not in an explicit route test, not on the stage-5 account that lists only Fable 5
// and 5.2, and not after a Fable 5.1 refusal re-resolves the node.
// S6-L26: a route's own family word never binds a legacy model or one held from family words
// (catalog `family_word_excluded_models`), in either pool.
// S6-L27: the legacy reading's exact model (`routing_intent.exact_model`) binds exactly. Since lead decision S6-L42
// (fix round 3, openclaw-rcc-fix-round-3.test.mjs) a route's own words carry an exact model too.
// Pure resolver checks and a real durable runtime with a fake executor: no provider, model, network or HOME state.
import './local-model-fixture.mjs';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { chmod, mkdtemp, rm } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createRCCRuntime, hostContextFingerprint, resolveRoutePlan, validateCatalog } from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const V2 = 'r10_joint_selection_v2';
// Synthetic dispatch-account ids (stage 5 instances); never a real account record id.
const LUA = 'a1b2c3d4-0001-4a4d-8b24-000000000001', TWO = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const FIVE = ['low', 'medium', 'high', 'xhigh', 'max'];
const TIERS = {'gpt-6-astra': 'frontier', 'gpt-6.1-sol': 'workhorse', 'gpt-6-luna': 'fast', 'claude-fable-5-1': 'frontier',
  fable: 'frontier', 'claude-fable-5': 'frontier', 'claude-opus-5-5': 'workhorse', opus: 'workhorse',
  'claude-sonnet-5-5': 'efficient', sonnet: 'efficient', haiku: 'fast', 'claude-haiku-4-5-20251001': 'fast',
  'gpt-6-sol': 'workhorse', 'gpt-5.6-sol': 'workhorse'};
const ASTRA = [['gpt-6-astra', FIVE], ['gpt-6.1-sol', FIVE], ['gpt-6-luna', FIVE]];

function task(request, extras = {}) {
  const policyText = 'RCC fix round 2 fixture policy: candidates do not grant authority.';
  const host = {workspace: extras.workspace ?? '/tmp/rcc-fix2', context: null, provider_preference: 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: true, owner_policy: null,
    ...(extras.routes ? {explicit_routes: extras.routes} : {})};
  return {schema: 1, task_id: 'task-' + randomUUID(), request, request_sha256: sha(request), objective: request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host),
    mode: extras.routes ? 'explicit_routing_test' : 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(extras.v2 ? {routing_intent_policy_version: V2} : {})};
}
function row(pool, model, effort, account = 'account-1') {
  const now = Date.now(), codex = pool.startsWith('openai_codex');
  const id = 'cfg-' + sha([pool, account, model, effort].join('\n')).slice(0, 32);
  return {id, surface: codex ? 'codex' : 'claude', transport: codex ? 'codex_app_server' : 'claude_cli', account_id: account,
    model, effort, tools: ['read', 'execute'], scope: 'read_only', permission_profile: 'read_only', quota_pool: pool,
    ...(pool.includes('@') ? {pool_family: pool.split('@')[0]} : {}),
    allowed_paths: [], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: 0.7,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const rowsOf = (pool, models, account) => models.flatMap(([model, efforts]) => efforts.map(effort => row(pool, model, effort, account)));
/** A catalog as the 6b builder emits it: pools in the given order, `model_tiers`, `native_reference_efforts`, and the
 * stated reference names (`reference_models`) with the builder's reference_unavailable hold for pools stating none. */
function catalogOf(request, pools, {intent, intentV2, tiers = TIERS, scores = {}, routeIntents, excluded} = {}) {
  const candidates = pools.flatMap(p => rowsOf(p.pool, p.models, p.account));
  const models = new Set(candidates.map(c => c.model));
  const native = {};
  for (const c of candidates) {
    const provider = c.quota_pool.startsWith('openai_codex') ? 'codex' : 'claude';
    const efforts = candidates.filter(x => x.model === c.model).map(x => x.effort);
    native[provider] = {...(native[provider] ?? {}), [c.model]: ['none', ...FIVE, 'ultra'].filter(e => efforts.includes(e)).at(-1)};
  }
  const held = pools.filter(p => p.reference.length === 0);
  const providerOf = pool => pool.startsWith('openai_codex') ? 'codex' : 'claude';
  const exclusions = ['codex', 'claude'].flatMap(provider => {
    const mine = pools.filter(p => providerOf(p.pool) === provider), heldMine = held.filter(p => providerOf(p.pool) === provider);
    if (!heldMine.length) return [];
    return [{provider, reason: 'reference_unavailable', count: heldMine.length,
      ...(heldMine.length < mine.length ? {pools: heldMine.map(p => p.pool)} : {})}];
  });
  return {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, candidates,
    model_tiers: Object.fromEntries(Object.entries(tiers).filter(([model]) => models.has(model))),
    native_reference_efforts: native, reference_models: Object.fromEntries(pools.map(p => [p.pool, p.reference])),
    ...(exclusions.length ? {exclusions} : {}),
    ...(Object.keys(scores).length ? {quota_scores: Object.fromEntries(Object.entries(scores).filter(([model]) => models.has(model)))} : {}),
    ...(intent ? {routing_intent: intent} : {}), ...(intentV2 ? {routing_intent_v2: intentV2} : {}),
    ...(routeIntents ? {explicit_route_intents: routeIntents} : {}),
    ...(excluded ? {family_word_excluded_models: excluded} : {})};
}
const v2Intent = fields => ({version: V2, allowed_surfaces: [], exact_model: null, model_family: null, effort: null,
  require_native_ceiling: false, quality_target: null, state: 'resolved', ...fields});
const node = (id = 'n', instruction = 'Review this design') =>
  ({id, instruction, dependencies: [], kind: 'agent', scope: 'read_only', owned_paths: [], context_refs: []});
function resolve(request, catalog, id = 'n') {
  const instruction = request.host_context.explicit_routes?.[Number(id.split('-')[1]) - 1]?.instruction ?? request.request;
  const plan = {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, nodes: [node(id, instruction)]};
  const d = resolveRoutePlan(plan, request, catalog, Date.now()).decisions[id];
  return `${d.quota_pool}/${d.model}/${d.effort}`;
}

// The Claude pool as the 6b builder offers it when Fable 5.1 has no row (absent, or an S6-10 receipt): the tiered
// legacy Fable 5 is the pool's first frontier row; it states no reference name.
const NO_FABLE_51 = [['claude-fable-5', FIVE], ['claude-opus-5-5', FIVE], ['opus', ['xhigh', 'max']],
  ['claude-sonnet-5-5', FIVE], ['sonnet', ['medium']]];
const WITH_FABLE_51 = [['claude-fable-5-1', FIVE], ['fable', ['low', 'xhigh', 'max']], ...NO_FABLE_51];
// Fable 5 scores highest, so before S6-L20 its offer would win the R11 quota rank.
const SCORES = {'claude-fable-5': 900_000_000, 'claude-fable-5-1': 500_000_000, 'gpt-6-astra': 200_000_000};

test('S6-L20: a v1 and a v2 effort word never bind the tiered legacy Fable 5 as the Claude reference', () => {
  for (const v2 of [false, true]) {
    const label = v2 ? 'v2' : 'v1';
    const request = task('리즈닝 max로 이 설계 검토해줘', {v2});
    const intent = v2 ? undefined : {effort: 'max', model_family: null};
    const intentV2 = v2 ? v2Intent({effort: 'max'}) : undefined;
    const claudeOnly = catalogOf(request, [{pool: 'anthropic_shared', models: NO_FABLE_51, reference: []}], {intent, intentV2, scores: SCORES});
    assert.equal(claudeOnly.candidates[0].model, 'claude-fable-5', `${label}: Fable 5 is the first Claude row`);
    validateCatalog(claudeOnly, request);
    assert.throws(() => resolve(request, claudeOnly), /no_dispatchable_candidate/,
      `${label}: the Claude pool has no reference; the effort word is never applied to Fable 5`);
    const both = catalogOf(request, [{pool: 'anthropic_shared', models: NO_FABLE_51, reference: []},
      {pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}], {intent, intentV2, scores: SCORES});
    validateCatalog(both, request);
    assert.equal(resolve(request, both), 'openai_codex/gpt-6-astra/max', `${label}: the Codex reference serves at the owner's max`);
    // With Fable 5.1 listed, the effort word binds it exactly (unchanged).
    const listed = catalogOf(request, [{pool: 'anthropic_shared', models: WITH_FABLE_51, reference: ['claude-fable-5-1', 'fable']},
      {pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}], {intent, intentV2, scores: SCORES});
    assert.equal(resolve(request, listed), 'anthropic_shared/claude-fable-5-1/max', `${label}: Fable 5.1 is the reference`);
    const low = catalogOf(request, [{pool: 'anthropic_shared', models: WITH_FABLE_51, reference: ['claude-fable-5-1', 'fable']}],
      {intent: v2 ? undefined : {effort: 'low', model_family: null}, intentV2: v2 ? v2Intent({effort: 'low'}) : undefined});
    assert.equal(resolve(request, low), 'anthropic_shared/claude-fable-5-1/low', `${label}: the effort word stays exact on the reference`);
  }
});

test('S6-L20: Auto and owner words without an effort keep the stated reference only', () => {
  const request = task('Review this design');
  const catalog = catalogOf(request, [{pool: 'anthropic_shared', models: NO_FABLE_51, reference: []},
    {pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}], {scores: SCORES});
  assert.equal(resolve(request, catalog), 'openai_codex/gpt-6-astra/max');
  const strongest = task('최고 모델로 이 설계 검토해줘', {v2: true});
  const ceiling = catalogOf(strongest, [{pool: 'anthropic_shared', models: NO_FABLE_51, reference: []}],
    {intentV2: v2Intent({require_native_ceiling: true}), scores: SCORES});
  assert.throws(() => resolve(strongest, ceiling), /no_dispatchable_candidate/, 'the native-ceiling words name the reference, never Fable 5');
});

test('S6-L20: an explicit route test never binds Fable 5 as a route\'s reference', () => {
  const routes = [{surface: 'claude', instruction: 'Review this design'}, {surface: 'claude', instruction: '리즈닝 max로 검토해줘'}];
  const request = task('route test', {routes});
  const catalog = catalogOf(request, [{pool: 'anthropic_shared', models: NO_FABLE_51, reference: []}],
    {scores: SCORES, routeIntents: [null, {effort: 'max', model_family: null}]});
  validateCatalog(catalog, request);
  for (const id of ['requested-1', 'requested-2'])
    assert.throws(() => resolve(request, catalog, id), /no_dispatchable_candidate/, `${id}: no Fable 5 reference`);
  const listed = catalogOf(request, [{pool: 'anthropic_shared', models: WITH_FABLE_51, reference: ['claude-fable-5-1', 'fable']}],
    {scores: SCORES, routeIntents: [null, {effort: 'max', model_family: null}]});
  assert.equal(resolve(request, listed, 'requested-1'), 'anthropic_shared/claude-fable-5-1/max');
  assert.equal(resolve(request, listed, 'requested-2'), 'anthropic_shared/claude-fable-5-1/max');
});

// Stage 5, transcribed from the committed F6-C0 probes (Tests/Fixtures/claude-cli-lineup): lua's pinned CLIs list
// claude-fable-5-1[1m] -> claude-fable-5-1 and the lineup's claude-fable-5; claude-2's list claude-fable-5-2 and
// claude-fable-5, never Fable 5.1 (X1). R9 is judged on the union (lua lists 5.1), so it stays dormant: claude-2's
// instance states no reference name (Stage6bFixRound2Fixture builds the same statement from the probe bytes).
test('S6-L20 (X1): the stage-5 account listing only Fable 5 and 5.2 never serves Fable 5 as its reference', () => {
  const probe = account => {
    const file = new URL(`../../Tests/Fixtures/claude-cli-lineup/${account}-2.1.325-lineup.stdout.jsonl`, import.meta.url);
    for (const line of readFileSync(file, 'utf8').split('\n')) {
      let message; try { message = JSON.parse(line); } catch { continue; }
      if (message.type === 'control_response' && Array.isArray(message.response?.response?.models))
        return message.response.response.models.flatMap(r => [r.value, r.resolvedModel]);
    }
    throw Error('no inventory: ' + account);
  };
  assert.ok(probe('lua').includes('claude-fable-5-1') && probe('lua').includes('claude-fable-5'), 'lua lists Fable 5.1 and Fable 5');
  assert.ok(!probe('claude-2').includes('claude-fable-5-1') && probe('claude-2').includes('claude-fable-5') &&
    probe('claude-2').includes('claude-fable-5-2'), 'claude-2 lists Fable 5.2 and Fable 5, never Fable 5.1');
  const luaModels = [['claude-fable-5-1', FIVE], ['claude-fable-5', FIVE], ['claude-opus-5-5', FIVE], ['opus', ['xhigh', 'max']]];
  const twoModels = [['claude-fable-5', FIVE], ['claude-opus-5-5', FIVE], ['opus', ['xhigh', 'max']], ['claude-fable-5-2', FIVE]];
  for (const v2 of [false, true]) for (const words of ['리즈닝 max로 이 설계 검토해줘', 'Review this design']) {
    const effort = words.startsWith('리즈닝');
    const request = task(words, {v2});
    const catalog = catalogOf(request, [{pool: `anthropic_shared@${TWO}`, account: TWO, models: twoModels, reference: []},
      {pool: `anthropic_shared@${LUA}`, account: LUA, models: luaModels, reference: ['claude-fable-5-1']}],
    {intent: !v2 && effort ? {effort: 'max', model_family: null} : undefined,
      intentV2: v2 ? v2Intent(effort ? {effort: 'max'} : {}) : undefined, scores: SCORES});
    validateCatalog(catalog, request);
    assert.equal(resolve(request, catalog), `anthropic_shared@${LUA}/claude-fable-5-1/max`,
      `${v2 ? 'v2' : 'v1'} "${words}": lua's Fable 5.1 serves; claude-2 offers no reference`);
  }
});

async function refusedThenRefreshed(t, withCodex) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-fix2-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  const tickets = [];
  let calls = 0;
  const request = task('리즈닝 max로 이 설계 검토해줘', {workspace: dir});
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 2, hostAutoPlan: true,
    // The host's refresh after the refusal: the receipt removes Fable 5.1's row; the builder states no Claude reference.
    catalog: async value => {
      calls++;
      const claude = calls === 1 ? {pool: 'anthropic_shared', models: WITH_FABLE_51, reference: ['claude-fable-5-1', 'fable']} :
        {pool: 'anthropic_shared', models: NO_FABLE_51, reference: []};
      return {...catalogOf(value, [claude, ...(withCodex ? [{pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}] : [])],
        {intent: {effort: 'max', model_family: null}, scores: SCORES}),
      owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'readonly_lookup'};
    },
    execute: async ticket => {
      tickets.push(ticket);
      const base = {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
        candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
        observed_config: null, native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 0, output_tokens: 0}};
      if (tickets.length === 1) return {...base, acknowledged_config: null, status: 'failed', dispatch_stage: 'not_dispatched',
        side_effects: 'none', output: null, execution_verified: false, task_verified: false, task_quality: 'unverified',
        parity_state: 'unverified', error: 'native_model_unavailable', native_summary: null};
      return {...base, acknowledged_config: ticket.selected_config, status: 'succeeded', dispatch_stage: 'dispatched',
        side_effects: 'none', output: 'done', execution_verified: true, task_verified: false, task_quality: 'execution_only',
        parity_state: 'unverified', native_summary: JSON.stringify({node: ticket.node_id})};
    },
    verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit(request);
  const done = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 20_000});
  return {done, tuples: tickets.map(x => `${x.selected_config.model}@${x.selected_config.effort}`),
    child: runtime._load(request.task_id).children[0]};
}
test('S6-L20: re-resolution after a Fable 5.1 refusal never binds Fable 5 as the reference', async t => {
  // Claude only: before S6-L20 the refreshed pool's first frontier row (Fable 5) took the effort word.
  const alone = await refusedThenRefreshed(t, false);
  assert.deepEqual(alone.tuples, ['claude-fable-5-1@max'], 'nothing else dispatched: no Claude reference remains');
  assert.equal(alone.done.state, 'held');
  assert.match(alone.done.error, /^no_dispatchable_candidate/);
  // With Codex: the refused Fable 5.1 re-resolves to the Codex reference.
  const withCodex = await refusedThenRefreshed(t, true);
  assert.equal(withCodex.done.state, 'returned_unverified', withCodex.done.error);
  assert.deepEqual(withCodex.tuples, ['claude-fable-5-1@max', 'gpt-6-astra@max']);
  assert.match(withCodex.child.routing_decision.reason, /^re_resolved_after:native_model_unavailable;/);
});

test('S6-L20: the stated names are strictly checked; an older catalog without them keeps its former routing', () => {
  const request = task('Review this design');
  const good = catalogOf(request, [{pool: 'anthropic_shared', models: WITH_FABLE_51, reference: ['claude-fable-5-1']},
    {pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}]);
  validateCatalog(good, request);
  for (const [label, change] of [
    ['a name the pool does not offer', c => { c.reference_models.anthropic_shared = ['gpt-6-astra']; }],
    ['a missing offering pool', c => { delete c.reference_models.openai_codex; }],
    ['an unknown pool', c => { c.reference_models['anthropic_shared@' + TWO] = []; }],
    ['a duplicate name', c => { c.reference_models.anthropic_shared = ['claude-fable-5-1', 'claude-fable-5-1']; }],
    ['not a map', c => { c.reference_models = ['claude-fable-5-1']; }]]) {
    const bad = structuredClone(good); change(bad);
    assert.throws(() => validateCatalog(bad, request), /catalog_binding_invalid/, label);
  }
  const older = structuredClone(good); delete older.reference_models;
  assert.equal(resolve(request, older), resolve(request, good), 'with Fable 5.1 listed both bind the same reference');
});

test('S6-L26: a route\'s family word never binds a legacy model or a held one, in either pool', () => {
  const routes = [{surface: 'claude', instruction: 'opus로 설명해줘'}, {surface: 'codex', instruction: 'terra로 설명해줘'}];
  const request = task('route test', {routes});
  const legacyOpus = [['claude-fable-5-1', FIVE], ['claude-sonnet-5-5', FIVE], ['claude-opus-5', FIVE], ['claude-opus-4-8', FIVE]];
  const codex = [['gpt-6-astra', FIVE], ['gpt-6.1-sol', FIVE], ['gpt-5.6-terra', ['low', 'max']]];
  const catalog = catalogOf(request, [{pool: 'anthropic_shared', models: legacyOpus, reference: ['claude-fable-5-1']},
    {pool: 'openai_codex', models: codex, reference: ['gpt-6-astra']}],
  {routeIntents: [{effort: null, model_family: 'opus'}, {effort: null, model_family: 'terra'}],
    excluded: ['claude-opus-4-8', 'claude-opus-5', 'gpt-5.6-terra']});
  validateCatalog(catalog, request);
  assert.throws(() => resolve(request, catalog, 'requested-1'), /no_dispatchable_candidate/, '"claude: opus로" binds no legacy Opus');
  assert.throws(() => resolve(request, catalog, 'requested-2'), /no_dispatchable_candidate/, '"codex: terra로" binds no gpt-5.6-terra');
  // The line's current model binds when offered.
  const current = catalogOf(request, [{pool: 'anthropic_shared', models: [['claude-opus-5-5', FIVE], ...legacyOpus], reference: ['claude-fable-5-1']},
    {pool: 'openai_codex', models: [['gpt-6.1-terra', ['low', 'max']], ...codex], reference: ['gpt-6-astra']}],
  {routeIntents: [{effort: null, model_family: 'opus'}, {effort: null, model_family: 'terra'}],
    excluded: ['claude-opus-4-8', 'claude-opus-5', 'gpt-5.6-terra'], tiers: {...TIERS}});
  assert.equal(resolve(request, current, 'requested-1'), 'anthropic_shared/claude-opus-5-5/max');
  assert.equal(resolve(request, current, 'requested-2'), 'openai_codex/gpt-6.1-terra/max');
  // A held model (claude-fable-5-2) never binds by "fable" either; R9's stand-in is not listed, so it binds.
  const fableRoute = task('route test', {routes: [{surface: 'claude', instruction: 'fable로 설명해줘'}]});
  const heldCatalog = catalogOf(fableRoute, [{pool: 'anthropic_shared', models: [['claude-fable-5', FIVE], ['claude-fable-5-2', FIVE]], reference: []}],
    {routeIntents: [{effort: null, model_family: 'fable'}], excluded: ['claude-fable-5', 'claude-fable-5-2']});
  assert.throws(() => resolve(fableRoute, heldCatalog, 'requested-1'), /no_dispatchable_candidate/, '"claude: fable로" binds neither Fable 5 nor 5.2');
  // The field is an explicit route test's only, offered models only.
  const auto = task('Review this design');
  const notExplicit = {...catalogOf(auto, [{pool: 'anthropic_shared', models: legacyOpus, reference: ['claude-fable-5-1']}]),
    family_word_excluded_models: ['claude-opus-5']};
  assert.throws(() => validateCatalog(notExplicit, auto), /catalog_binding_invalid/);
  const unknown = {...structuredClone(catalog), family_word_excluded_models: ['claude-opus-4-1']};
  assert.throws(() => validateCatalog(unknown, request), /catalog_binding_invalid/);
});

test('S6-L27: the legacy reading\'s exact model binds exactly (S6-L42: so does a route\'s own)', () => {
  const request = task('claude-opus-4-8로 이 함수 리뷰해줘');
  const models = [['claude-fable-5-1', FIVE], ['claude-opus-5-5', FIVE], ['claude-opus-4-8', FIVE]];
  // The builder keeps only the named model's rows; `exact_model` names it (family null).
  const catalog = catalogOf(request, [{pool: 'anthropic_shared', models: [['claude-opus-4-8', FIVE]], reference: []}],
    {intent: {effort: null, model_family: null, exact_model: 'claude-opus-4-8'}});
  validateCatalog(catalog, request);
  assert.equal(resolve(request, catalog), 'anthropic_shared/claude-opus-4-8/max', 'the named legacy model at its own ceiling');
  const low = {...catalog, routing_intent: {effort: 'low', model_family: null, exact_model: 'claude-opus-4-8'}};
  assert.equal(resolve(request, low), 'anthropic_shared/claude-opus-4-8/low', 'with the owner\'s effort word');
  const all = catalogOf(request, [{pool: 'anthropic_shared', models, reference: ['claude-fable-5-1']}],
    {intent: {effort: null, model_family: null, exact_model: 'claude-opus-4-8'}});
  assert.equal(resolve(request, all), 'anthropic_shared/claude-opus-4-8/max', 'never the family\'s current model');
  for (const [label, intent] of [['an exact model with a family', {effort: null, model_family: 'opus', exact_model: 'claude-opus-4-8'}],
    ['an empty exact model', {effort: null, model_family: null, exact_model: ''}],
    ['an unknown key', {effort: 'low', model_family: null, exact: 'claude-opus-4-8'}]]) {
    assert.throws(() => validateCatalog({...catalog, routing_intent: intent}, request), /catalog_binding_invalid/, label);
  }
  const routes = [{surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘'}];
  const routeTask = task('route test', {routes});
  const routeCatalog = catalogOf(routeTask, [{pool: 'anthropic_shared', models, reference: ['claude-fable-5-1']}],
    {routeIntents: [{effort: null, model_family: null, exact_model: 'claude-opus-4-8'}]});
  // Lead decision S6-L42 (fix round 3) changed this expectation: a route's own words now carry its exact model
  // (fix round 2 refused it) and the route binds it exactly.
  assert.doesNotThrow(() => validateCatalog(routeCatalog, routeTask), 'S6-L42: a route\'s own words carry its exact model');
  assert.equal(resolve(routeTask, routeCatalog, 'requested-1'), 'anthropic_shared/claude-opus-4-8/max');
});

// S6-L33: while the Claude CLI pins do not verify the host excludes every Claude profile with its own reason. Core
// accepts it, and a catalog whose only exclusion is that reason holds no_routable_candidate naming it (the App and
// the CLI then name the pin failure and its repair, never "usage used up" or a sign-in).
test('S6-L33: Core accepts the claude_pins_unverified exclusion and names it in the empty-catalog hold', () => {
  const request = task('claude-opus-5-5로 이 문단 다듬어 줘');
  const empty = {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, candidates: [],
    exclusions: [{provider: 'claude', reason: 'claude_pins_unverified', count: 4}, {provider: 'codex', reason: 'quota_zero', count: 2}]};
  assert.throws(() => validateCatalog(empty, request), error => error.code === 'no_routable_candidate:claude_pins_unverified,quota_zero' ||
    /^no_routable_candidate:.*claude_pins_unverified/.test(error.code ?? error.message));
  const offered = catalogOf(request, [{pool: 'openai_codex', models: ASTRA, reference: ['gpt-6-astra']}]);
  offered.exclusions = [...(offered.exclusions ?? []), {provider: 'claude', reason: 'claude_pins_unverified', count: 4}];
  assert.doesNotThrow(() => validateCatalog(offered, request));
  offered.exclusions = [{provider: 'claude', reason: 'claude_pins_unverifed_typo', count: 4}];
  assert.throws(() => validateCatalog(offered, request));
});
