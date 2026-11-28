// Release 6b fix round 3 (LEAD-DECISIONS-6 S6-L42; fix round 2 open issue 2).
// S6-L42: a route of an explicit route test that names an exact model id gets the exact reading S6-L27 gives the v1
// surfaces. The host builder states it per route (catalog `explicit_route_intents[i].exact_model`, with v2's effort
// for a named exact model: its effort word, else that model's native ceiling); Core's explicit-route binding takes it
// exactly, never the family's current model. A route whose exact model no row of its surface serves (an id outside
// the route's provider, or one with no row), or whose text v2 would refuse (`unavailable`: the host's sentence), is
// unavailable through the route test's own path: a named test holds the set with a reason naming the model, a
// best-effort one skips that route and runs the others. A route's family word keeps S6-L26.
// Before the fix the v1 route parse read "claude-opus-4-8로 설명해줘" as the family word `opus`: S6-L26 then excluded
// the legacy model and the route bound Opus 5.5 (or held); Core refused `exact_model` in a route's words.
// Pure resolver checks and a real durable runtime with a fake executor: no provider, model, network or HOME state.
import './local-model-fixture.mjs';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { chmod, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createRCCRuntime, hostContextFingerprint, LOCAL_WORKER_MODEL, resolveRoutePlan, validateCatalog } from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const FIVE = ['low', 'medium', 'high', 'xhigh', 'max'];
// The six Claude legacy models are known untiered (6b); gpt-5.6-sol is a tiered workhorse (6a).
const TIERS = {'gpt-6-astra': 'frontier', 'gpt-6.1-sol': 'workhorse', 'gpt-5.6-sol': 'workhorse', 'gpt-6-luna': 'fast',
  'claude-fable-5-1': 'frontier', 'claude-opus-5-5': 'workhorse', 'claude-sonnet-5-5': 'efficient'};
const CLAUDE = [['claude-fable-5-1', FIVE], ['claude-opus-5-5', FIVE], ['claude-sonnet-5-5', FIVE], ['claude-opus-4-8', FIVE]];
const CLAUDE_NO_48 = CLAUDE.filter(([model]) => model !== 'claude-opus-4-8');
const CODEX = [['gpt-6-astra', [...FIVE, 'ultra']], ['gpt-6.1-sol', FIVE], ['gpt-5.6-sol', FIVE], ['gpt-6-luna', FIVE]];
// The host's sentences (Swift RCCNativeCatalogBuilder.routeModelUnavailableMessage / RoutingIntent.unresolvedMessage).
const NO_48 = 'claude-opus-4-8은(는) 지금 Claude Code 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아. 사유: model_unavailable';
const NOT_CLAUDE = 'gpt-5.6-sol은(는) Claude Code 경로에서 실행할 수 없는 모델이라 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아.';
const UNREGISTERED = 'claude-opus-4-1은 OS-1에 등록된 모델이 아니야. 등록된 opus 모델: claude-opus-4-8, claude-opus-5-5. 버전까지 정확히 말해 줘.';

async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-fix3-'));
  await chmod(dir, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); });
  return dir;
}
function task(routes, {workspace = '/tmp/rcc-fix3', bestEffort = false, request = 'route test'} = {}) {
  const policyText = 'RCC fix round 3 fixture policy: candidates do not grant authority.';
  const host = {workspace, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: true, owner_policy: null, explicit_routes: routes, ...(bestEffort ? {explicit_routes_best_effort: true} : {})};
  return {schema: 1, task_id: 'task-' + randomUUID(), request, request_sha256: sha(request), objective: request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'explicit_routing_test',
    material_refs: [], budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
}
function row(surface, model, effort) {
  const now = Date.now(), codex = surface === 'codex', local = surface === 'local';
  const id = 'cfg-' + sha([surface, model, effort].join('\n')).slice(0, 32);
  return {id, surface, transport: local ? 'local' : codex ? 'codex_app_server' : 'claude_cli',
    account_id: local ? 'os1-local' : 'account-1', model, effort, tools: local ? [] : ['read', 'execute'], scope: 'read_only',
    permission_profile: 'read_only', quota_pool: local ? 'none' : codex ? 'openai_codex' : 'anthropic_shared',
    allowed_paths: [], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000,
    quota_remaining_fraction: local ? null : 0.7, quota_observed_at_ms: local ? null : now - 100,
    quota_valid_until_ms: local ? null : now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: local ? null : 1};
}
/** An explicit route test's catalog as the 6b builder emits it: every admitted row, `model_tiers`, the native ceilings,
 * the stated reference names, the admission facts, and the routes' own words (`intents`). */
function catalogOf(request, intents, {claude = CLAUDE, codex = CODEX, excluded, local = false} = {}) {
  const candidates = [...claude.flatMap(([model, efforts]) => efforts.map(effort => row('claude', model, effort))),
    ...codex.flatMap(([model, efforts]) => efforts.map(effort => row('codex', model, effort))),
    ...(local ? [row('local', LOCAL_WORKER_MODEL, 'none')] : [])];
  const native = {};
  for (const [provider, models] of [['claude', claude], ['codex', codex]])
    if (models.length) native[provider] = Object.fromEntries(models.map(([model, efforts]) => [model, efforts.at(-1)]));
  const models = new Set(candidates.map(c => c.model));
  return {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, candidates,
    model_tiers: Object.fromEntries(Object.entries(TIERS).filter(([model]) => models.has(model))),
    native_reference_efforts: native,
    reference_models: {...(claude.length ? {anthropic_shared: ['claude-fable-5-1'].filter(m => models.has(m))} : {}),
      ...(codex.length ? {openai_codex: ['gpt-6-astra'].filter(m => models.has(m))} : {})},
    owner_scope: 'read_only', chat_lane_eligible: false, request_class: 'explicit_route',
    ...(intents ? {explicit_route_intents: intents} : {}), ...(excluded ? {family_word_excluded_models: excluded} : {})};
}
const exact = (model, effort = null, unavailable) =>
  ({effort, model_family: null, exact_model: model, ...(unavailable ? {unavailable} : {})});
function resolve(request, catalog, index = 0) {
  const id = `requested-${index + 1}`;
  const plan = {schema: 1, task_id: request.task_id, request_sha256: request.request_sha256, nodes: [{id,
    instruction: request.host_context.explicit_routes[index].instruction, dependencies: [], kind: 'agent', scope: 'read_only',
    owned_paths: [], context_refs: []}]};
  const d = resolveRoutePlan(plan, request, catalog, Date.now()).decisions[id];
  return `${d.quota_pool}/${d.model}/${d.effort}`;
}
/** The real durable runtime with the host's own plan (production: hostAutoPlan) and a fake executor. */
async function run(t, request, catalogFor) {
  const dir = await fixture(t);
  const tickets = [];
  const runtime = await createRCCRuntime({stateDir: join(dir, 'state'), hostAutoPlan: true, maximumWorkers: 4,
    maximumReadWorkersPerPool: 4, catalog: async value => catalogFor(value),
    execute: async ticket => { tickets.push(ticket);
      return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
        candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
        selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config, observed_config: null,
        status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none', output: 'answer for ' + ticket.node_id,
        execution_verified: true, task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
        native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 4, output_tokens: 2},
        native_summary: JSON.stringify({node: ticket.node_id})}; },
    verifyTask: ({task: value}) => ({schema: 1, task_id: value.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  t.after(async () => { await runtime.close(); });
  await runtime.submit({...request, host_context: {...request.host_context, workspace: dir},
    source_fingerprint: hostContextFingerprint({...request.host_context, workspace: dir})});
  const done = await runtime.wait({schema: 1, task_id: request.task_id}, {timeoutMs: 20_000});
  return {done, tuples: tickets.map(x => `${x.node_id}:${x.selected_config.surface}:${x.selected_config.model}@${x.selected_config.effort}`).sort()};
}
const CLAUDE_48 = [{surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘'}];

// ---- The catalog shape -----------------------------------------------------------------------------------------

test('S6-L42: Core accepts a route\'s exact model and the host\'s unavailable sentence, strictly shaped', () => {
  const request = task(CLAUDE_48);
  for (const [label, intent] of [['an exact model', exact('claude-opus-4-8')],
    ['an exact model with an effort word', exact('claude-opus-4-8', 'low')],
    ['an exact model with any known effort (v2\'s reading)', exact('claude-opus-4-8', 'none')],
    ['an exact model the host states unavailable', exact('claude-opus-4-8', null, NO_48)],
    ['an unreadable route (the sentence alone)', {effort: null, model_family: null, unavailable: UNREGISTERED}]]) {
    assert.doesNotThrow(() => validateCatalog(catalogOf(request, [intent]), request), label);
  }
  for (const [label, intent] of [['an exact model with a family word', {effort: null, model_family: 'opus', exact_model: 'claude-opus-4-8'}],
    ['an empty exact model', exact('')], ['an exact model that is not text', {effort: null, model_family: null, exact_model: 7}],
    ['an unknown effort beside an exact model', exact('claude-opus-4-8', 'turbo')],
    ['a sentence beside a family word', {effort: null, model_family: 'opus', unavailable: NO_48}],
    ['a sentence alone with an effort word', {effort: 'max', model_family: null, unavailable: NO_48}],
    ['an empty sentence', {effort: null, model_family: null, exact_model: 'claude-opus-4-8', unavailable: ''}],
    ['a sentence that is not text', {effort: null, model_family: null, exact_model: 'claude-opus-4-8', unavailable: true}],
    ['a sentence of more than one line', exact('claude-opus-4-8', null, 'first line\nsecond line')],
    ['a sentence over 512 bytes', exact('claude-opus-4-8', null, 'x'.repeat(513))],
    ['an unknown key', {effort: null, model_family: null, exact: 'claude-opus-4-8'}],
    ['an effort outside the six effort words without an exact model', {effort: 'none', model_family: null}]]) {
    assert.throws(() => validateCatalog(catalogOf(request, [intent]), request), /catalog_binding_invalid/, label);
  }
  // The whole-request legacy reading (S6-L27) never carries a route's sentence.
  const auto = {...request, mode: 'auto', host_context: {...request.host_context}};
  delete auto.host_context.explicit_routes; auto.source_fingerprint = hostContextFingerprint(auto.host_context);
  const whole = {...catalogOf(auto, null), request_class: 'readonly_lookup',
    routing_intent: {effort: null, model_family: null, exact_model: 'claude-opus-4-8', unavailable: NO_48}};
  assert.throws(() => validateCatalog(whole, auto), /catalog_binding_invalid/, 'routing_intent carries no unavailable sentence');
});

// ---- The exact binding (pure resolver) ---------------------------------------------------------------------------

test('S6-L42: "claude: claude-opus-4-8로 설명해줘" binds claude-opus-4-8 exactly, never Opus 5.5', () => {
  const request = task(CLAUDE_48);
  const catalog = catalogOf(request, [exact('claude-opus-4-8')]);
  validateCatalog(catalog, request);
  assert.equal(resolve(request, catalog), 'anthropic_shared/claude-opus-4-8/max', 'the named legacy model at its own native ceiling');
  // What the v1 route parse stated before the fix (family `opus`, the legacy Opus rows excluded by S6-L26): Opus 5.5.
  const before = catalogOf(request, [{effort: null, model_family: 'opus'}], {excluded: ['claude-opus-4-8']});
  assert.equal(resolve(request, before), 'anthropic_shared/claude-opus-5-5/max', 'the family word binds the family\'s current model');
});

test('S6-L42: "codex: gpt-5.6-sol로 설명해줘" binds gpt-5.6-sol exactly, never gpt-6.1-sol', () => {
  const request = task([{surface: 'codex', instruction: 'gpt-5.6-sol로 설명해줘'}]);
  const catalog = catalogOf(request, [exact('gpt-5.6-sol')]);
  validateCatalog(catalog, request);
  assert.equal(resolve(request, catalog), 'openai_codex/gpt-5.6-sol/max');
});

test('S6-L42: a route naming an exact id and an effort binds that model at that effort', () => {
  const request = task([{surface: 'claude', instruction: 'claude-opus-4-8로 돌려. 리즈닝 low.'},
    {surface: 'codex', instruction: 'gpt-6-astra로 최대 리즈닝으로 설명해줘'}]);
  // Route 1: the effort word is exact. Route 2: v2 reads "최대 리즈닝" as the native ceiling (no effort): ultra here.
  const catalog = catalogOf(request, [exact('claude-opus-4-8', 'low'), exact('gpt-6-astra')]);
  validateCatalog(catalog, request);
  assert.equal(resolve(request, catalog, 0), 'anthropic_shared/claude-opus-4-8/low');
  assert.equal(resolve(request, catalog, 1), 'openai_codex/gpt-6-astra/ultra', 'the named model\'s own native ceiling');
});

test('S6-L42: a two-route test with one exact id and one family word binds each by its own words', () => {
  const request = task([{surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘'}, {surface: 'claude', instruction: 'opus로 설명해줘'}]);
  const catalog = catalogOf(request, [exact('claude-opus-4-8'), {effort: null, model_family: 'opus'}], {excluded: ['claude-opus-4-8']});
  validateCatalog(catalog, request);
  assert.equal(resolve(request, catalog, 0), 'anthropic_shared/claude-opus-4-8/max', 'the exact id binds the legacy model');
  assert.equal(resolve(request, catalog, 1), 'anthropic_shared/claude-opus-5-5/max', 'the family word keeps S6-L26: the current model');
  // S6-L26 unchanged: with no Opus 5.5 row the family word binds no legacy Opus (the exact route still binds).
  const noCurrent = catalogOf(request, [exact('claude-opus-4-8'), {effort: null, model_family: 'opus'}],
    {claude: CLAUDE.filter(([model]) => model !== 'claude-opus-5-5'), excluded: ['claude-opus-4-8']});
  assert.equal(resolve(request, noCurrent, 0), 'anthropic_shared/claude-opus-4-8/max');
  assert.throws(() => resolve(request, noCurrent, 1), /no_dispatchable_candidate/, '"claude: opus로" binds no legacy Opus');
});

test('S6-L42: a route the host states unavailable never binds, whatever rows exist', () => {
  const request = task(CLAUDE_48);
  for (const intent of [exact('claude-opus-4-8', null, NO_48), {effort: null, model_family: null, unavailable: UNREGISTERED}]) {
    const catalog = catalogOf(request, [intent]);
    validateCatalog(catalog, request);
    assert.throws(() => resolve(request, catalog), error => error.code === 'no_dispatchable_candidate:read_only:explicit_route_unavailable');
  }
  // A local route naming a provider model binds no local row either.
  const local = task([{surface: 'local', instruction: 'claude-opus-4-8로 설명해줘'}]);
  const localCatalog = catalogOf(local, [exact('claude-opus-4-8')], {local: true});
  assert.throws(() => resolve(local, localCatalog), error => error.code === 'no_dispatchable_candidate:read_only:explicit_route_unavailable');
});

// ---- The unavailable path (real runtime: admission, hold, skip) ---------------------------------------------------

test('S6-L42: the exact route runs on its named model end to end', async t => {
  const request = task([{surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘'}, {surface: 'codex', instruction: 'gpt-5.6-sol로 설명해줘'}]);
  const ran = await run(t, request, value => catalogOf(value, [exact('claude-opus-4-8'), exact('gpt-5.6-sol')]));
  assert.equal(ran.done.state, 'returned_unverified', ran.done.error);
  assert.deepEqual(ran.tuples, ['requested-1:claude:claude-opus-4-8@max', 'requested-2:codex:gpt-5.6-sol@max']);
});

test('S6-L42: with no 4.8 row the route is unavailable naming it; Opus 5.5 never runs', async t => {
  const request = task(CLAUDE_48);
  // The host states it (no row of the model on that surface) with its sentence.
  const stated = await run(t, request, value => catalogOf(value, [exact('claude-opus-4-8', null, NO_48)], {claude: CLAUDE_NO_48}));
  assert.equal(stated.done.state, 'held');
  assert.equal(stated.done.error, 'explicit_route_surface_unavailable:claude:' + NO_48);
  assert.match(stated.done.error, /claude-opus-4-8/);
  assert.deepEqual(stated.tuples, [], 'nothing dispatched: never Opus 5.5');
  assert.deepEqual(stated.done.children.map(child => `${child.id}:${child.state}:${child.requested_surface}`), ['requested-1:held:claude']);
});

test('S6-L42: Core itself takes an exact route with no dispatchable row out, naming the model', async t => {
  const request = task(CLAUDE_48);
  // No sentence from the host (a row lost after the build): Core's own reason names the model.
  const bare = await run(t, request, value => catalogOf(value, [exact('claude-opus-4-8')], {claude: CLAUDE_NO_48}));
  assert.equal(bare.done.state, 'held');
  assert.equal(bare.done.error, 'explicit_route_surface_unavailable:claude:exact_model_unavailable:claude-opus-4-8');
  assert.deepEqual(bare.tuples, []);
  // The model has rows, but not at the route's effort word: the route cannot serve its own words.
  const effort = await run(t, request, value => catalogOf(value, [exact('claude-opus-4-8', 'ultra')]));
  assert.equal(effort.done.state, 'held');
  assert.equal(effort.done.error, 'explicit_route_surface_unavailable:claude:exact_model_unavailable:claude-opus-4-8@ultra');
  assert.deepEqual(effort.tuples, []);
});

test('S6-L42: "claude: gpt-5.6-sol로 설명해줘" is unavailable naming it', async t => {
  const request = task([{surface: 'claude', instruction: 'gpt-5.6-sol로 설명해줘'}]);
  const stated = await run(t, request, value => catalogOf(value, [exact('gpt-5.6-sol', null, NOT_CLAUDE)]));
  assert.equal(stated.done.state, 'held');
  assert.equal(stated.done.error, 'explicit_route_surface_unavailable:claude:' + NOT_CLAUDE);
  assert.deepEqual(stated.tuples, [], 'no Claude model ran in its place, and gpt-5.6-sol did not run on Codex');
  // Core alone (no sentence): the Codex model has no row on the Claude surface.
  const bare = await run(t, request, value => catalogOf(value, [exact('gpt-5.6-sol')]));
  assert.equal(bare.done.error, 'explicit_route_surface_unavailable:claude:exact_model_unavailable:gpt-5.6-sol');
  assert.deepEqual(bare.tuples, []);
});

test('S6-L42: a best-effort run skips the unavailable exact route with its reason and runs the other routes', async t => {
  const routes = [{surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘'}, {surface: 'codex', instruction: 'Explain the interval rule.'},
    {surface: 'claude', instruction: 'gpt-5.6-sol로 설명해줘'}];
  const request = task(routes, {bestEffort: true});
  const ran = await run(t, request, value => catalogOf(value, [exact('claude-opus-4-8', null, NO_48), null, exact('gpt-5.6-sol')],
    {claude: CLAUDE_NO_48}));
  assert.equal(ran.done.state, 'returned_unverified', ran.done.error);
  assert.deepEqual(ran.tuples, ['requested-2:codex:gpt-6-astra@ultra'], 'only the Codex route ran; no Claude model stood in');
  assert.deepEqual(ran.done.skipped_routes, [
    {surface: 'claude', instruction: 'claude-opus-4-8로 설명해줘', reason: NO_48},
    {surface: 'claude', instruction: 'gpt-5.6-sol로 설명해줘', reason: 'exact_model_unavailable:gpt-5.6-sol'}]);
  assert.deepEqual(ran.done.children.map(child => child.id), ['requested-2']);
  // The same catalog in a named test (every route is needed) holds the set on the first unavailable route.
  const named = await run(t, task(routes), value => catalogOf(value, [exact('claude-opus-4-8', null, NO_48), null, exact('gpt-5.6-sol')],
    {claude: CLAUDE_NO_48}));
  assert.equal(named.done.state, 'held');
  assert.equal(named.done.error, 'explicit_route_surface_unavailable:claude:' + NO_48);
  assert.deepEqual(named.tuples, []);
  // Best effort with every route unavailable still holds.
  const none = await run(t, task([routes[0], routes[2]], {bestEffort: true}),
    value => catalogOf(value, [exact('claude-opus-4-8', null, NO_48), exact('gpt-5.6-sol')], {claude: CLAUDE_NO_48}));
  assert.equal(none.done.state, 'held');
  assert.equal(none.done.error, 'explicit_route_surface_unavailable:claude:' + NO_48);
});

test('S6-L42: route text v2 would refuse is refused for that route with its sentence', async t => {
  const routes = [{surface: 'claude', instruction: 'claude-opus-4-1로 설명해줘'}, {surface: 'codex', instruction: 'Explain the merge rule.'}];
  const unread = {effort: null, model_family: null, unavailable: UNREGISTERED};
  const named = await run(t, task(routes), value => catalogOf(value, [unread, null]));
  assert.equal(named.done.state, 'held');
  assert.equal(named.done.error, 'explicit_route_surface_unavailable:claude:' + UNREGISTERED);
  assert.deepEqual(named.tuples, [], 'the reference never ran in place of the unread route');
  const best = await run(t, task(routes, {bestEffort: true}), value => catalogOf(value, [unread, null]));
  assert.equal(best.done.state, 'returned_unverified', best.done.error);
  assert.deepEqual(best.tuples, ['requested-2:codex:gpt-6-astra@ultra']);
  assert.deepEqual(best.done.skipped_routes, [{surface: 'claude', instruction: 'claude-opus-4-1로 설명해줘', reason: UNREGISTERED}]);
});

test('S6-L42: routes that name no exact id keep their path (surface check, exclusion reasons, family words)', async t => {
  // No Claude row at all: the surface's recorded exclusion reasons, as before.
  const request = task([{surface: 'claude', instruction: 'opus로 설명해줘'}, {surface: 'codex', instruction: 'Explain the split rule.'}], {bestEffort: true});
  const ran = await run(t, request, value => ({...catalogOf(value, [{effort: null, model_family: 'opus'}, null], {claude: []}),
    exclusions: [{provider: 'claude', reason: 'signed_out', count: 4}]}));
  assert.equal(ran.done.state, 'returned_unverified', ran.done.error);
  assert.deepEqual(ran.done.skipped_routes, [{surface: 'claude', instruction: 'opus로 설명해줘', reason: 'signed_out'}]);
  // A family word whose current model has no row is held by the plan, as before (S6-L26), not skipped.
  const family = await run(t, task([{surface: 'claude', instruction: 'opus로 설명해줘'}]),
    value => catalogOf(value, [{effort: null, model_family: 'opus'}],
      {claude: CLAUDE.filter(([model]) => model !== 'claude-opus-5-5'), excluded: ['claude-opus-4-8']}));
  assert.equal(family.done.state, 'held');
  assert.match(family.done.error, /^no_dispatchable_candidate/);
  assert.deepEqual(family.tuples, [], 'no legacy Opus ran for the family word');
});
