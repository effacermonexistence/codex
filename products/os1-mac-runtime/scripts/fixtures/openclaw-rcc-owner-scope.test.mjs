// Release 9a (DESIGN-9A, lead decisions 2026-12-01): the owner's routing words fix what they state and the routing
// law chooses the rest. Under routing policy law_9a the host states `routing_law.owner_scope: 'law'` on the catalog
// of a v2 request (Auto) whose words constrain; Core then runs the law inside those words (lawOwnerScope).
//
// The catalogs are the 30 recorded owner catalogs (routing-law-owner-questions.json) filtered for each intent
// shape as RCCNativeCatalogBuilder.staticAdmission filters them (surfaces, exact model, family, effort), with the
// S6-L20 reference names. They are routed through Core's own hostPlan and resolveRoutePlan, in three pool regimes
// (as recorded, Codex priced exhausted, Claude priced exhausted, both). The routes Core a54e3b22 (release 8c) bound for
// the same catalogs (without owner_scope, as 8c's host sends them) are in owner-scope-a54e3b22-routes.json: the
// route and the SHA-256 of the full reason per case. That file was written by this test in its writing mode
// (OS1_OWNER_SCOPE_BASE_CORE=<a54e3b22's rcc-runtime.mjs> OS1_OWNER_SCOPE_WRITE=<file>), with 8c's Core.
// Pure: no model, no network, no real HOME.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {chmod, mkdtemp, readFile, readdir, rm} from 'node:fs/promises';
import {readFileSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {lawCatalog} from '../routing-law-replay.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const GOLDEN = join(ROOT, 'scripts/fixtures/owner-scope-a54e3b22-routes.json');
// Review round 1 (F1): the 9a routes of the scoped shapes, pinned (written by this test's 9a writing mode,
// OS1_OWNER_SCOPE_WRITE_9A=<file>, with this tree's Core), so any change of a scoped route is seen.
const GOLDEN_9A = join(ROOT, 'scripts/fixtures/owner-scope-9a-routes.json');
const BASE = process.env.OS1_OWNER_SCOPE_BASE_CORE ?? null;
const WRITE_9A = process.env.OS1_OWNER_SCOPE_WRITE_9A ?? null;
const core = await import(BASE ? pathToFileURL(BASE).href : pathToFileURL(join(ROOT, 'Resources/openclaw-os1-bridge/rcc-runtime.mjs')).href);
core.configureLocalModel('qwen3.5:9b');
const {hostPlan, resolveRoutePlan, hostContextFingerprint, lawAskBack, lawCheckIn, createRCCRuntime, routingLawTable} = core;
const sha = text => createHash('sha256').update(text).digest('hex');
const OWNER = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-owner-questions.json'), 'utf8'));
const NS = OWNER.questions.map(q => q.n);
const FAM = (model, fam) => model.toLowerCase().split(/[^\p{L}\p{N}]+/u).includes(fam);
const TILES = {auto: ['codex', 'claude', 'claude-chat'], codex: ['codex'], claude: ['claude', 'claude-chat'], 'claude-chat': ['claude-chat']};
const V2 = (patch = {}) => ({version: 'r10_joint_selection_v2', allowed_surfaces: [], exact_model: null, model_family: null,
  effort: null, require_native_ceiling: false, quality_target: null, state: 'resolved', ...patch});
const constrains = v2 => v2.allowed_surfaces.length > 0 || v2.exact_model != null || v2.model_family != null ||
  v2.effort != null || v2.quality_target != null || v2.require_native_ceiling === true;

// The shapes the law now chooses inside (DESIGN-9A section 2), and the shapes that keep a54e3b22's route.
const SCOPED = [['surface codex', V2({allowed_surfaces: ['codex']})], ['surface claude', V2({allowed_surfaces: ['claude', 'claude-chat']})],
  ['family astra', V2({model_family: 'astra'})], ['family sol', V2({model_family: 'sol'})], ['family luna', V2({model_family: 'luna'})],
  ['family opus', V2({model_family: 'opus'})], ['family sonnet', V2({model_family: 'sonnet'})], ['family fable', V2({model_family: 'fable'})],
  ['exact 6.1-sol', V2({exact_model: 'gpt-6.1-sol'})], ['exact opus-5-5', V2({exact_model: 'claude-opus-5-5'})],
  ['effort low', V2({effort: 'low'})], ['effort medium', V2({effort: 'medium'})], ['effort high', V2({effort: 'high'})],
  ['effort xhigh', V2({effort: 'xhigh'})], ['effort max', V2({effort: 'max'})], ['effort ultra', V2({effort: 'ultra'})],
  ['codex+low', V2({allowed_surfaces: ['codex'], effort: 'low'})], ['claude+high', V2({allowed_surfaces: ['claude', 'claude-chat'], effort: 'high'})],
  ['codex+max', V2({allowed_surfaces: ['codex'], effort: 'max'})], ['codex+sol', V2({allowed_surfaces: ['codex'], model_family: 'sol'})]];
const UNCHANGED = [['none', V2()], ['quality', V2({quality_target: 'current_host_reference'})], ['ceiling', V2({require_native_ceiling: true})],
  ['codex+ceiling', V2({allowed_surfaces: ['codex'], require_native_ceiling: true})], ['claude+quality', V2({allowed_surfaces: ['claude', 'claude-chat'], quality_target: 'current_host_reference'})],
  ['sol+high', V2({model_family: 'sol', effort: 'high'})], ['6.1-sol+low', V2({exact_model: 'gpt-6.1-sol', effort: 'low'})],
  ['opus+max', V2({model_family: 'opus', effort: 'max'})]];
// Legacy (v1) readings: a tile, a direct correction or a run without the v2 marker (no owner scope, 8c's routing).
const V1 = [['none', null], ['family sol', {model_family: 'sol'}], ['effort high', {effort: 'high'}], ['exact 6.1-sol', {exact_model: 'gpt-6.1-sol'}],
  ['family opus', {model_family: 'opus'}]];
const exhaust = (...pools) => c => {
  const at = Math.max(...c.candidates.map(x => x.availability_observed_at_ms ?? 0));
  c.routing_law.pools = Object.fromEntries(pools.map(pool => [pool, {observed_at_ms: at, valid_until_ms: at + 600000,
    windows: [{used_percent: 100, resets_at_ms: at + 3600000, window_minutes: 10080}]}]));
  return c;
};
// Both pools exhausted: the law has no admissible priced row anywhere (its fallback; 8c withholds unpriced rows).
const REGIMES = [['recorded', c => c], ['codex exhausted', exhaust('openai_codex')], ['claude exhausted', exhaust('anthropic_shared')],
  ['both exhausted', exhaust('openai_codex', 'anthropic_shared')]];

/** Owner question n's catalog for a reading and tile, filtered as the Swift builder filters it. `ownerScope`:
 * 'host' states owner_scope as law_9a's host does (a resolved v2 intent that constrains), 'force' on every
 * catalog (what Core must ignore), 'none' never (law_447's host and a54e3b22's). */
function catalogFor(n, {v2 = null, v1 = null, tile = 'auto', ownerScope = 'none', mutate = c => c} = {}) {
  const q = OWNER.questions.find(x => x.n === n);
  const c = lawCatalog(q, q.intent);
  const f = v2 ?? V2(v1 ?? {});
  if (v2) c.routing_intent_v2 = v2; else delete c.routing_intent_v2;
  if (v1) c.routing_intent = {effort: v1.effort ?? null, model_family: v1.model_family ?? null, ...(v1.exact_model ? {exact_model: v1.exact_model} : {})};
  c.candidates = c.candidates.filter(r => r.surface === 'local' || (TILES[tile].includes(r.surface) &&
    (!f.allowed_surfaces.length || f.allowed_surfaces.includes(r.surface)) &&
    (f.exact_model == null || r.model === f.exact_model) && (f.model_family == null || FAM(r.model, f.model_family)) &&
    (f.effort == null || r.effort === f.effort)));
  const names = {openai_codex: ['gpt-6-astra'], anthropic_shared: ['claude-fable-5-1', 'fable']};
  c.reference_models = {};
  for (const pool of new Set(c.candidates.filter(r => r.quota_pool !== 'none').map(r => r.quota_pool)))
    c.reference_models[pool] = names[pool].filter(m => c.candidates.some(r => r.quota_pool === pool && r.model === m));
  if (ownerScope === 'force' || (ownerScope === 'host' && v2 && v2.state === 'resolved' && constrains(v2))) c.routing_law.owner_scope = 'law';
  return {q, catalog: mutate(c)};
}
function taskFor(q, catalog, {tile = 'auto', v2 = true, explicit = false} = {}) {
  const policyText = 'fixture policy';
  const host = {workspace: '/tmp/rcc-cls-run', context: null, provider_preference: tile,
    codex_session_id: null, claude_session_id: null, require_read_only: false, owner_policy: null,
    ...(explicit ? {explicit_routes: [{surface: catalog.candidates.find(r => r.surface !== 'local')?.surface ?? 'codex', instruction: q.request}]} : {})};
  return {schema: 1, task_id: catalog.task_id, request: q.request, request_sha256: catalog.request_sha256, objective: q.request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: explicit ? 'explicit_routing_test' : 'auto',
    material_refs: [], budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(v2 && catalog.routing_intent_v2 ? {routing_intent_policy_version: catalog.routing_intent_v2.version} : {})};
}
/** The route Core binds for one case: candidate and full reason, or the hold. */
function routeOf(n, opts = {}) {
  const {q, catalog} = catalogFor(n, opts);
  if (!catalog.candidates.some(r => r.quota_pool !== 'none')) return {route: 'HELD(explicit_constraint_unavailable)', catalog};
  const task = taskFor(q, catalog, {tile: opts.tile ?? 'auto', v2: opts.v2 != null, explicit: opts.explicit === true});
  const at = Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0)) + 1;
  try {
    if (lawAskBack(task, catalog)) return {route: 'local:ask_back', catalog};
    if (lawCheckIn(task, catalog)) return {route: 'local:check_in', catalog};
    const plan = hostPlan(task, catalog);
    const {decisions, routes} = resolveRoutePlan(plan, task, catalog, at);
    const id = plan.final_node_id ?? plan.nodes[0].id;
    const d = decisions[id], r = routes[id];
    const candidate = catalog.candidates.find(c => c.id === d.resolved_candidate_id);
    return {route: `${candidate.surface}:${candidate.model}@${candidate.effort}`, reason: d.reason, candidate,
      tokens: d.reason.split(';'), ladder: r.ladder ?? null, law: r.law ?? null, kind: r.kind, catalog};
  } catch (e) { return {route: 'HELD(' + String(e.message).slice(0, 120) + ')', catalog}; }
}
const held = r => r.route.startsWith('HELD');
// Release 8p: the pinned hash does not carry the law table's identity. Every law reason names the table
// (`law_table_<12 hex of its sha256>`), so a recompile alone would move every hash; that one token is
// replaced by `law_table_*` before hashing, in the writing and the comparing path alike. Nothing else is touched.
const reasonForHash = reason => reason.replace(/(^|;)law_table_[0-9a-f]{12}(?=;|$)/g, '$1law_table_*');
const print = r => [r.route, r.reason === undefined ? null : sha(reasonForHash(r.reason)).slice(0, 16)];
const key = (...parts) => parts.join('|');
// Release 8f (B4): the a54e3b22 cases whose local ask-back or check-in is now the explicit route, per test (see sameOrB4):
// the 7 shapes the law never runs inside (UNCHANGED without 'none') x 4 pool regimes x the 2 questions read F10 or F15
// on a law_9a host and, unavoidably, under law_447 (the host states no difference there).
const B4_MOVED = {unchanged: 56, law_447: 56};

// The cases whose a54e3b22 route is recorded, each with its options (without owner_scope: 8c's host).
function* baseCases() {
  for (const [regime, mutate] of REGIMES) for (const n of NS) for (const [name, v2] of [...SCOPED, ...UNCHANGED])
    yield [key('v2', regime, n, name), n, {v2, mutate}];
  for (const tile of ['auto', 'codex', 'claude', 'claude-chat']) for (const n of NS) for (const [name, v1] of V1)
    yield [key('v1', tile, n, name), n, {v1, tile}];
  for (const n of NS) for (const [name, v2] of [['none', null], ['surface codex', SCOPED[0][1]], ['family sol', SCOPED[3][1]]])
    yield [key('explicit', n, name), n, {v2, explicit: true}];
  // Review round 1 (F3): a v2-stamped request under a tile.
  for (const tile of ['codex', 'claude']) for (const n of NS) for (const [name, v2] of SCOPED)
    yield [key('v2tile', tile, n, name), n, {v2, tile}];
}
/** The scoped cases whose 9a route is pinned (law_9a host). */
function* scopedCases() {
  for (const [regime, mutate] of REGIMES) for (const n of NS) for (const [name, v2] of SCOPED)
    yield [key('v2', regime, n, name), n, {v2, mutate, ownerScope: 'host'}];
}
function writeRoutes(file, note, cases) {
  const lines = [...cases].map(([k, n, opts]) => '  ' + JSON.stringify(k) + ': ' + JSON.stringify(print(routeOf(n, opts))));
  writeFileSync(file, '{"schema": 1, "note": ' + JSON.stringify(note) + ', "routes": {\n' + lines.join(',\n') + '\n}}\n');
}

if (BASE) {
  test('writing mode: record the base Core\'s routes', () => writeRoutes(process.env.OS1_OWNER_SCOPE_WRITE,
    'Routes of Core a54e3b22 (release 8c) on the recorded owner catalogs, per case: [candidate surface:model@effort or ' +
    'HELD(...), first 16 hex of SHA-256 of the full reason with its law_table_<12 hex> token read as law_table_*]. ' +
    'Written by openclaw-rcc-owner-scope.test.mjs in its writing mode.',
    baseCases()));
} else if (WRITE_9A) {
  test('9a writing mode: record this Core\'s routes of the scoped shapes', () => writeRoutes(WRITE_9A,
    'Release 9a routes of the scoped shapes (law_9a host) on the recorded owner catalogs, per case: [candidate ' +
    'surface:model@effort or HELD(...), first 16 hex of SHA-256 of the full reason with its law_table_<12 hex> token read as ' +
    'law_table_*]. Written by ' +
    'openclaw-rcc-owner-scope.test.mjs in its 9a writing mode.', scopedCases()));
} else {
  const golden = JSON.parse(readFileSync(GOLDEN, 'utf8')).routes;
  const today = (...parts) => { const g = golden[key(...parts)]; assert.ok(g, 'no a54e3b22 route for ' + key(...parts)); return g; };

  // Release 8f (B4, lead decision S8F-L4): a54e3b22's local ask-back or check-in on a catalog whose routing words the law
  // does not run inside (no owner scope: the ceiling, a quality target, a model with an effort, a v1 reading, words under a
  // tile, law_447) is now the explicit route, as worded. Every other case keeps a54e3b22's route byte for byte. The cases
  // that move are counted per test and pinned below (B4_MOVED), so no other route can move unnoticed.
  const b4Moved = {};
  // Review B S-5: each moved case runs the WORDED route: the explicit owner-words route, at the effort the words state
  // (a model or family with an effort) inside the model or family they name, or a reference effort for the ceiling and a
  // quality target.
  const sameOrB4 = (label, r, base, message, intent = null) => {
    if (['local:ask_back', 'local:check_in'].includes(base[0]) && !held(r) && r.route !== base[0] && r.kind === 'explicit' &&
        !r.tokens.some(t => t.startsWith('law_owner_scope_'))) {
      assert.ok(r.tokens.includes('route_explicit'), `${message}: the worded (explicit) route ${r.reason}`);
      if (intent?.effort != null) assert.equal(r.candidate.effort, intent.effort, `${message}: the stated effort`);
      if (intent?.model_family != null) assert.ok(FAM(r.candidate.model, intent.model_family), `${message}: the named family`);
      if (intent?.exact_model != null) assert.equal(r.candidate.model, intent.exact_model, `${message}: the named model`);
      if (intent?.require_native_ceiling === true || intent?.quality_target != null)
        assert.ok(['ultra', 'max', 'xhigh'].includes(r.candidate.effort), `${message}: a reference effort (${r.route})`);
      b4Moved[label] = (b4Moved[label] ?? 0) + 1; return;
    }
    assert.deepEqual(print(r), base, message);
  };

  test('9a: every recorded case has its a54e3b22 route', () => {
    const keys = [...baseCases()].map(([k]) => k);
    assert.deepEqual(Object.keys(golden).sort(), [...keys].sort());
    assert.equal(keys.length, REGIMES.length * 30 * (SCOPED.length + UNCHANGED.length) + 4 * 30 * V1.length + 30 * 3 +
      2 * 30 * SCOPED.length);
  });

  test('9a (review round 1, F1): every scoped route equals its pinned 9a route', () => {
    const pinned = JSON.parse(readFileSync(GOLDEN_9A, 'utf8')).routes;
    const cases = [...scopedCases()];
    assert.deepEqual(Object.keys(pinned).sort(), cases.map(([k]) => k).sort());
    assert.equal(cases.length, REGIMES.length * 30 * SCOPED.length);
    for (const [k, n, opts] of cases) assert.deepEqual(print(routeOf(n, opts)), pinned[k], k);
  });

  test('9a byte-identity: no words, a quality target, the native ceiling and a model with an effort route as a54e3b22 (law_9a host)', () => {
    let n = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const [name, v2] of UNCHANGED) {
      const r = routeOf(q, {v2, mutate, ownerScope: 'host'});
      sameOrB4('unchanged', r, today('v2', regime, q, name), `${regime} Q${q} ${name}`, v2); n++;
    }
    assert.equal(n, REGIMES.length * 30 * UNCHANGED.length);
  });

  test('9a switch off (law_447: no owner_scope): every shape routes as a54e3b22', () => {
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const [name, v2] of [...SCOPED, ...UNCHANGED])
      sameOrB4('law_447', routeOf(q, {v2, mutate, ownerScope: 'none'}), today('v2', regime, q, name), `${regime} Q${q} ${name}`, v2);
  });

  test('9a byte-identity: a tile, a direct correction (v1 reading, no marker) and an explicit route test ignore owner_scope', () => {
    for (const tile of ['auto', 'codex', 'claude', 'claude-chat']) for (const q of NS) for (const [name, v1] of V1)
      sameOrB4('v1', routeOf(q, {v1, tile, ownerScope: 'force'}), today('v1', tile, q, name), `${tile} Q${q} ${name}`);
    for (const q of NS) for (const [name, v2] of [['none', null], ['surface codex', SCOPED[0][1]], ['family sol', SCOPED[3][1]]])
      sameOrB4('explicit', routeOf(q, {v2, explicit: true, ownerScope: 'force'}), today('explicit', q, name), `explicit Q${q} ${name}`);
    // Review round 1 (F3): the v2 marker under a tile with owner_scope: 8c's route (no scope under a tile in 9a).
    for (const tile of ['codex', 'claude']) for (const q of NS) for (const [name, v2] of SCOPED)
      sameOrB4('v2tile', routeOf(q, {v2, tile, ownerScope: 'force'}), today('v2tile', tile, q, name), `v2 ${tile} tile Q${q} ${name}`);
  });

  test('8f B4: the a54e3b22 routes that moved are exactly the counted ask-back and check-in cases', () => {
    console.log('8f B4 moved: ' + JSON.stringify(b4Moved));
    assert.deepEqual(b4Moved, B4_MOVED);
  });

  test('9a: an unresolved v2 intent with owner_scope keeps a54e3b22\'s route', () => {
    for (const q of NS) for (const [name, v2] of SCOPED.slice(0, 4)) {
      const unresolved = {...v2, state: 'unresolved'};
      const a = routeOf(q, {v2: unresolved, ownerScope: 'none'}), b = routeOf(q, {v2: unresolved, ownerScope: 'force'});
      assert.deepEqual(print(b), print(a), `Q${q} ${name}`);
    }
  });

  const rows = [];
  test('9a properties: inside the owner\'s words on every shape, question and pool regime', () => {
    const references = Object.values(routingLawTable().references);
    let scopedLaw = 0, fallback = 0, belowMax = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const [name, v2] of SCOPED) {
      const was = today('v2', regime, q, name), b = routeOf(q, {v2, mutate, ownerScope: 'host'});
      if (regime === 'recorded') rows.push([q, name, was[0], b.route, b.tokens?.find(t => t.startsWith('route_')) ?? '',
        b.tokens?.find(t => t.startsWith('admitted_')) ?? '']);
      const where = `${regime} Q${q} ${name}`;
      // Held iff held today: a request that is held stays held, one that runs still runs.
      assert.equal(held(b), was[0].startsWith('HELD'), `${where}: held iff held today (${was[0]} / ${b.route})`);
      if (held(b)) continue;
      if (!b.candidate) { assert.equal(b.route, was[0], `${where}: zero-model path unchanged`); continue; }
      const inScope = (model, effort, surface) => (!v2.allowed_surfaces.length || v2.allowed_surfaces.includes(surface)) &&
        (!v2.model_family || FAM(model, v2.model_family)) && (!v2.exact_model || model === v2.exact_model) && (!v2.effort || effort === v2.effort);
      const c = b.candidate;
      assert.ok(inScope(c.model, c.effort, c.surface), `${where}: bound ${b.route} inside the owner's words`);
      assert.notEqual(c.surface, 'local', `${where}: no local row under owner words`);
      if (v2.effort) assert.equal(c.effort, v2.effort, `${where}: the effort word runs exactly`);
      if (b.ladder?.reference_candidate_id) {
        const target = b.catalog.candidates.find(x => x.id === b.ladder.reference_candidate_id);
        assert.ok(target && inScope(target.model, target.effort, target.surface),
          `${where}: escalation ${b.ladder.reference_model}@${b.ladder.reference_effort} inside the owner's words`);
      }
      const routeTok = b.tokens.find(t => t.startsWith('route_'));
      const scopeTok = b.tokens.filter(t => t.startsWith('law_owner_scope_'));
      assert.equal(scopeTok.length, 1, `${where}: one owner-scope token (${b.reason})`);
      assert.ok(b.law && Array.isArray(b.law.candidates) && b.law.candidates.length > 0, `${where}: the law receipt travels with the route`);
      if (routeTok === 'route_explicit') { fallback++; assert.ok(b.tokens.some(t => t.endsWith('_no_admissible_priced_row')), `${where}: fallback note`); continue; }
      // Review round 1 (F4): a scoped law route never holds on a failure where a54e3b22 ran (it held only if 8c held).
      assert.ok(!b.tokens.includes('escalation_none_hold_on_fail') || was[0].startsWith('HELD'), `${where}: hold on fail (${b.reason})`);
      scopedLaw++;
      assert.ok(b.tokens.some(t => t.startsWith('admitted_law_')), `${where}: a law admission`);
      // Review round 1 (F1): an effort word below max, with no reference words and no quality signal, is never family P.
      if (['low', 'medium', 'high', 'xhigh'].includes(v2.effort) && b.catalog.routing_law.reference_request !== true &&
          !b.catalog.request_profile?.signals?.includes('quality_request')) {
        belowMax++;
        assert.ok(!b.tokens.includes('admitted_law_P'), `${where}: an effort below max is not family P (${b.reason})`);
      }
      // max or ultra alone keep the references (family P, lead decision 2).
      if (['max', 'ultra'].includes(v2.effort)) {
        assert.ok(b.tokens.includes('admitted_law_P'), `${where}: family P (${b.reason})`);
        assert.ok(references.includes(c.model), `${where}: a reference model (${b.route})`);
      }
      // Never dearer than today's row: today's row is admissible inside the filter.
      const was1 = b.law.candidates.find(x => x[0] === was[0]);
      if (was1 && was1[3] !== null) assert.ok(b.law.eq <= was1[3] + 1e-9, `${where}: law eq ${b.law.eq} <= today's ${was[0]} ${was1[3]}`);
    }
    assert.ok(scopedLaw > 1000, `scoped law routes ${scopedLaw}`);
    assert.ok(fallback > 0, `fallback routes ${fallback}`);
    assert.ok(belowMax > 300, `below-max effort routes checked ${belowMax}`);
  });

  test('9a (review round 1, F4): a small-talk reading with an effort-low scope keeps an escalation or the 8c route', () => {
    const smallTalk = c => { c.routing_law.reading = {task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general'}; return c; };
    let laws = 0;
    for (const q of NS) for (const [regime, mutate] of REGIMES) {
      const b = routeOf(q, {v2: V2({effort: 'low'}), ownerScope: 'host', mutate: c => mutate(smallTalk(c))});
      const a = routeOf(q, {v2: V2({effort: 'low'}), ownerScope: 'none', mutate: c => mutate(smallTalk(c))});
      assert.equal(held(b), held(a), `Q${q} ${regime}: held iff held`);
      if (held(b) || !b.candidate) continue;
      assert.equal(b.candidate.effort, 'low', `Q${q} ${regime}: effort low`);
      assert.notEqual(b.candidate.surface, 'local', `Q${q} ${regime}: no local row`);
      if (b.tokens.includes('route_explicit')) continue;
      laws++;
      assert.ok(!b.tokens.includes('escalation_none_hold_on_fail') || held(a), `Q${q} ${regime}: ${b.reason}`);
    }
    assert.ok(laws > 0, 'small-talk scoped law routes ' + laws);
  });

  test('9a: the owner-scope token names the words', () => {
    const tok = (q, v2) => routeOf(q, {v2, ownerScope: 'host'}).tokens.find(t => t.startsWith('law_owner_scope_'));
    assert.equal(tok(11, V2({allowed_surfaces: ['codex']})), 'law_owner_scope_surface_codex');
    assert.equal(tok(11, V2({allowed_surfaces: ['claude', 'claude-chat']})), 'law_owner_scope_surface_claude+claude-chat');
    assert.equal(tok(7, V2({model_family: 'sol'})), 'law_owner_scope_family_sol');
    assert.equal(tok(7, V2({exact_model: 'gpt-6.1-sol'})), 'law_owner_scope_model_gpt-6.1-sol');
    assert.equal(tok(25, V2({effort: 'low'})), 'law_owner_scope_effort_low');
    assert.equal(tok(25, V2({allowed_surfaces: ['codex'], effort: 'low'})), 'law_owner_scope_surface_codex_effort_low');
  });

  test('9a: routing_law.owner_scope other than "law" makes the routing law invalid (8c\'s fallback without the law)', () => {
    const lawRoute = routeOf(1, {v2: V2(), ownerScope: 'none'});
    assert.ok(lawRoute.tokens.includes('route_law'), lawRoute.reason);
    const bad = routeOf(1, {v2: V2(), mutate: c => { c.routing_law.owner_scope = 'yes'; return c; }});
    assert.ok(!bad.tokens?.some(t => t.startsWith('admitted_law_')), bad.reason);
    const empty = routeOf(1, {v2: V2(), mutate: c => { c.routing_law.owner_scope = null; return c; }});
    assert.ok(!empty.tokens?.some(t => t.startsWith('admitted_law_')), empty.reason);
    const good = routeOf(1, {v2: V2(), mutate: c => { c.routing_law.owner_scope = 'law'; return c; }});
    assert.deepEqual(print(good), print(lawRoute));
  });

  test('9a: a scoped law route runs, and its ledger record carries the law receipt and basis like any law route', async t => {
    const q = OWNER.questions.find(x => x.n === 11);
    const {catalog} = catalogFor(11, {v2: SCOPED[0][1], ownerScope: 'host'});
    const expected = routeOf(11, {v2: SCOPED[0][1], ownerScope: 'host'});
    assert.ok(expected.tokens.includes('route_law'), expected.reason);
    const dir = await mkdtemp(join(tmpdir(), 'os1-9a-')); await chmod(dir, 0o700);
    const workspace = await mkdtemp(join(tmpdir(), 'os1-9a-workspace-')); await chmod(workspace, 0o700);
    // The durable Core validates the catalog: the model maps name offered models only, as the builder states them.
    const offered = new Set(catalog.candidates.map(r => r.model));
    const only = map => Object.fromEntries(Object.entries(map).filter(([model]) => offered.has(model)));
    catalog.model_tiers = only(catalog.model_tiers);
    catalog.quota_scores = only(catalog.quota_scores);
    catalog.native_reference_efforts = Object.fromEntries(Object.entries(catalog.native_reference_efforts)
      .map(([provider, models]) => [provider, only(models)]).filter(([, models]) => Object.keys(models).length > 0));
    const now = Date.now();
    const fresh = {...catalog, candidates: catalog.candidates.map(row => ({...row,
      ...(row.availability_observed_at_ms === null ? {} : {availability_observed_at_ms: now, availability_valid_until_ms: now + 600000}),
      ...(row.quota_observed_at_ms === null ? {} : {quota_observed_at_ms: now, quota_valid_until_ms: now + 600000})}))};
    const task = taskFor(q, fresh);
    task.host_context = {...task.host_context, workspace};
    task.source_fingerprint = hostContextFingerprint(task.host_context);
    const tickets = [];
    const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => fresh,
      execute: async ticket => { tickets.push(ticket); return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id,
        attempt_id: ticket.attempt_id, candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
        selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config, observed_config: null,
        status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none', execution_verified: true, task_verified: false,
        task_quality: 'execution_only', parity_state: 'unverified', output: 'fixture answer',
        native_receipt: '/private/fixture/' + ticket.attempt_id, native_summary: null, native_turn_terminated: true}; }});
    t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true}); await rm(workspace, {recursive: true, force: true}); });
    await runtime.submit(task);
    const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
    assert.ok(tickets.length >= 1, JSON.stringify(done.error ?? null));
    const first = tickets[0].selected_config;
    assert.equal(first.surface, 'codex');
    assert.equal(`${first.surface}:${first.model}@${first.effort}`, expected.route);
    const text = await readFile(join(dir, 'routing-ledger', 'routing-ledger.jsonl'), 'utf8');
    const [record] = text.trim().split('\n').filter(Boolean).map(line => JSON.parse(line));
    assert.equal(record.delivery_basis, 'law:' + expected.law.family);
    assert.equal(record.law.argmin, expected.route);
    assert.equal(record.law.family, expected.law.family);
    assert.equal(record.route_kind, 'law');
    // The scope token is in the bound decision's reason (the ledger keeps the route kind and the law receipt).
    assert.ok(done.children.some(child => child.routing_decision?.reason?.split(';').includes('law_owner_scope_surface_codex')),
      'the scope token in the routing decision');
    assert.ok(Array.isArray(record.law.candidates) || record.law.candidates_digest?.side_file?.status === 'stored');
    if (!Array.isArray(record.law.candidates)) assert.ok((await readdir(join(dir, 'law-candidates'))).length >= 1);
  });

  // Release 9b (K8): the host states routing_law.reading_text 'task' when the local reading is of the task text (the request
  // without the owner's routing directive). Core accepts it beside a reading, with any subset of pools and owner_scope,
  // refuses any other value and a missing reading, routes exactly as without it (no decision reads it), and the law
  // receipt states it.
  test('9b (K8): reading_text task changes no route (no decision reads the key except the R7-E set-aside); the law receipt states it', () => {
    let n = 0, receipts = 0, r7e = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const [name, v2] of SCOPED) {
      const plainRoute = routeOf(q, {v2, mutate, ownerScope: 'host'});
      const taskRoute = routeOf(q, {v2, mutate: c => { const d = mutate(c); d.routing_law.reading_text = 'task'; return d; }, ownerScope: 'host'});
      // A recorded reading in F10 or F15 (answered locally without the key) is the R7-E case, pinned by its own tests.
      if (plainRoute.route.startsWith('local:')) {
        assert.ok(!taskRoute.route.startsWith('local:'), `${regime} Q${q} ${name}: R7-E, no local answer`);
        // The route of the plain reading without its intent and without reading_text (R7-E's rule).
        const plainNoIntent = routeOf(q, {v2, ownerScope: 'host', mutate: c => { const d = mutate(c);
          d.routing_law.reading = Object.fromEntries(Object.entries(d.routing_law.reading).filter(([key]) => key !== 'intent')); return d; }});
        assert.equal(taskRoute.route, plainNoIntent.route, `${regime} Q${q} ${name}: R7-E, the plain reading's route`);
        r7e++; continue;
      }
      assert.deepEqual(print(taskRoute), print(plainRoute), `${regime} Q${q} ${name}`);
      if (plainRoute.law) {
        const {reading_text: stated, ...rest} = taskRoute.law;
        assert.equal(stated, 'task', `${regime} Q${q} ${name}: the receipt states reading_text`);
        assert.deepEqual(rest, plainRoute.law, `${regime} Q${q} ${name}: the receipt is otherwise the same`);
        assert.equal(Object.hasOwn(plainRoute.law, 'reading_text'), false);
        receipts++;
      }
      n++;
    }
    assert.equal(n + r7e, REGIMES.length * 30 * SCOPED.length);
    assert.ok(receipts > 0 && n > r7e, 'law receipts compared (' + n + ' cases, ' + r7e + ' R7-E cases)');
    console.log(`9b K8 cases: ${n} compared, ${r7e} R7-E cases (recorded F10/F15 reading), ${receipts} receipts`);
  });

  test('9b (K8): reading_text is accepted only as task beside a reading, in every key subset', () => {
    // Core's validRoutingLaw is read through its effect: a valid routing_law gives the law's admission (a law receipt), an
    // invalid one none (the catalog falls back to the pre-law routes). A v2 reading that constrains nothing (the law admits
    // it with or without owner_scope) on question 1.
    const q = NS[0], v2 = V2(), at = 1_800_000_000_000;
    const lawOf = patch => routeOf(q, {v2, ownerScope: 'host', mutate: c => { patch(c.routing_law); return c; }}).law;
    assert.notEqual(lawOf(() => {}), null, 'the law admits the catalog as built');
    for (const keep of [[], ['pools'], ['owner_scope'], ['pools', 'owner_scope']]) {
      const law = lawOf(value => {
        if (!keep.includes('owner_scope')) delete value.owner_scope; else value.owner_scope = 'law';
        if (keep.includes('pools')) value.pools = {openai_codex: {observed_at_ms: at, valid_until_ms: at + 600000,
          windows: [{used_percent: 10, resets_at_ms: at + 3600000, window_minutes: 10080}]}}; else delete value.pools;
        value.reading_text = 'task';
      });
      assert.notEqual(law, null, 'accepted with ' + JSON.stringify(keep));
      assert.equal(law.reading_text, 'task', 'the receipt states it with ' + JSON.stringify(keep));
    }
    for (const [label, patch] of [['request', value => { value.reading_text = 'request'; }], ['empty', value => { value.reading_text = ''; }],
      ['null', value => { value.reading_text = null; }], ['no reading', value => { value.reading_text = 'task'; value.reading = null; value.reader = 'none'; }]])
      assert.equal(lawOf(patch), null, 'refused: ' + label);
    assert.notEqual(lawOf(value => { value.reading = null; value.reader = 'none'; }), null, 'no reading and no reading_text: accepted as before');
  });

  // Release 9b, ruling R7-E: inside an owner scope, on the first-turn zero-model shape, a task-text reading read as F10
  // (self_test) or F15 (check_in) gets no local ask-back or check-in, and the law admits the reading without its intent
  // (F10 and F15 only select the step-1 answers). Without reading_text, and on a later turn, nothing changes.
  const R7_READINGS = [['self_test', {task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general', intent: 'self_test'}],
    ['check_in', {task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general', intent: 'check_in'}],
    ['self_test action', {task_type: 'action', difficulty: 'standard', needs_tools: 'workspace', domain: 'general', intent: 'self_test'}]];
  const withReading = (reading, readingText) => c => {
    c.routing_law.reading = reading; c.routing_law.reader = 'local_llm:qwen3.5:9b';
    if (readingText) c.routing_law.reading_text = 'task'; else delete c.routing_law.reading_text;
    return c;
  };
  const withoutIntent = reading => Object.fromEntries(Object.entries(reading).filter(([key]) => key !== 'intent'));
  const unmarked = reason => reason?.split(';').filter(token => token !== 'law_intent_set_aside').join(';');
  /** The route Core's planning path binds (what runs when no zero-model answer is given), with an optional later turn. */
  function planRoute(n, opts, laterTurn = false) {
    const {q, catalog} = catalogFor(n, opts);
    const task = taskFor(q, catalog, {v2: true});
    if (laterTurn) { task.host_context.context = 'An earlier conversation turn.'; task.source_fingerprint = hostContextFingerprint(task.host_context); }
    const at = Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0)) + 1;
    const plan = hostPlan(task, catalog);
    const {decisions, routes} = resolveRoutePlan(plan, task, catalog, at);
    const id = plan.final_node_id ?? plan.nodes[0].id;
    const d = decisions[id], c = catalog.candidates.find(x => x.id === d.resolved_candidate_id);
    return {route: `${c.surface}:${c.model}@${c.effort}`, reason: d.reason, law: routes[id].law ?? null};
  }
  const R7_SCOPED = SCOPED.filter(([name]) => !['effort max', 'effort ultra', 'codex+max'].includes(name));

  test('9b (R7-E): a task-text check-in or self-test inside an owner scope is not answered locally and binds the row of the reading without its intent', () => {
    let n = 0;
    for (const q of NS) for (const [name, v2] of R7_SCOPED) for (const [label, reading] of R7_READINGS) {
      const task = routeOf(q, {v2, ownerScope: 'host', mutate: withReading(reading, true)});
      assert.ok(!task.route.startsWith('local:'), `Q${q} ${name} ${label}: no local answer (${task.route})`);
      if (held(task)) continue;
      // The core assertion (lead, R7-E): the route of a plain reading of that family (no intent, no reading_text).
      const plainRoute = routeOf(q, {v2, ownerScope: 'host', mutate: withReading(withoutIntent(reading), false)});
      assert.equal(task.route, plainRoute.route, `Q${q} ${name} ${label}: the row of the plain reading without its intent`);
      assert.equal(unmarked(task.reason), plainRoute.reason, `Q${q} ${name} ${label}: the same reason but the set-aside token`);
      assert.ok(task.tokens.includes('law_intent_set_aside') && task.law?.intent_set_aside === 'owner_scope',
        `Q${q} ${name} ${label}: the reason and the receipt state the set-aside`);
      assert.ok(!plainRoute.tokens.includes('law_intent_set_aside') && plainRoute.law?.intent_set_aside === undefined);
      n++;
    }
    assert.ok(n >= 30 * R7_SCOPED.length, `cases ${n}`);
  });

  test('9b (R7-E): without reading_text the local ask-back and check-in answer as today', () => {
    for (const q of NS) for (const [name, v2] of R7_SCOPED) for (const [label, reading] of R7_READINGS)
      if (label !== 'self_test action') assert.equal(routeOf(q, {v2, ownerScope: 'host', mutate: withReading(reading, false)}).route,
        label === 'self_test' ? 'local:ask_back' : 'local:check_in', `Q${q} ${name} ${label}`);
  });

  test('9b (R7-E): on a later turn a task-text reading keeps its own family (no set-aside)', () => {
    for (const q of NS) for (const [name, v2] of R7_SCOPED) for (const [label, reading] of R7_READINGS.slice(0, 2)) {
      const later = planRoute(q, {v2, ownerScope: 'host', mutate: withReading(reading, true)}, true);
      const today = planRoute(q, {v2, ownerScope: 'host', mutate: withReading(reading, false)}, true);
      assert.equal(later.route, today.route, `Q${q} ${name} ${label}: the later turn's route`);
      assert.equal(later.reason, today.reason, `Q${q} ${name} ${label}: no set-aside token on a later turn`);
      assert.equal(later.law?.family, today.law?.family, `Q${q} ${name} ${label}: the reading's own family`);
    }
  });

  test('9b (R7-E, lead finding 1): reading_text task without an owner scope answers locally as without the key, and sets nothing aside', () => {
    let n = 0;
    for (const q of NS) for (const [name, v2] of R7_SCOPED) for (const [label, reading] of R7_READINGS.slice(0, 2)) {
      const answer = readingText => {
        const {q: question, catalog} = catalogFor(q, {v2, ownerScope: 'none', mutate: withReading(reading, readingText)});
        assert.equal(catalog.routing_law.owner_scope, undefined);
        const task = taskFor(question, catalog, {v2: true});
        return {askBack: lawAskBack(task, catalog), checkIn: lawCheckIn(task, catalog)};
      };
      const withKey = answer(true), without = answer(false);
      assert.deepEqual(withKey, without, `Q${q} ${name} ${label}: the same local answer and receipt`);
      assert.ok(label === 'self_test' ? withKey.askBack !== null : withKey.checkIn !== null, `Q${q} ${name} ${label}: answered locally`);
      const planned = planRoute(q, {v2, ownerScope: 'none', mutate: withReading(reading, true)});
      assert.ok(!planned.reason.split(';').includes('law_intent_set_aside') && planned.law?.intent_set_aside === undefined,
        `Q${q} ${name} ${label}: nothing set aside without the scope`);
      n++;
    }
    assert.equal(n, 30 * R7_SCOPED.length * 2);
  });

  test('9b (R7-E, lead finding 2 and addendum): inside a reference scope (effort max, ultra, codex+max) a task-text check-in or self-test gets no local answer, is admitted as family P on the reading without its intent, and binds the plain reading\'s route', () => {
    let n = 0;
    for (const q of NS) for (const [name, v2] of SCOPED.filter(([scope]) => ['effort max', 'effort ultra', 'codex+max'].includes(scope)))
      for (const [label, reading] of R7_READINGS) {
        const task = routeOf(q, {v2, ownerScope: 'host', mutate: withReading(reading, true)});
        assert.ok(!task.route.startsWith('local:') && !held(task), `Q${q} ${name} ${label}: no local answer, bound (${task.route})`);
        const plainRoute = routeOf(q, {v2, ownerScope: 'host', mutate: withReading(withoutIntent(reading), false)});
        assert.equal(task.route, plainRoute.route, `Q${q} ${name} ${label}: the plain reading's route`);
        assert.equal(unmarked(task.reason), plainRoute.reason, `Q${q} ${name} ${label}: the plain reading's reason (shape, usd, q)`);
        assert.ok(task.tokens.includes('law_intent_set_aside') && task.law?.intent_set_aside === 'owner_scope' && task.law?.family === 'P',
          `Q${q} ${name} ${label}: family P, the set-aside stated`);
        assert.ok(!plainRoute.tokens.includes('law_intent_set_aside') && plainRoute.law?.intent_set_aside === undefined,
          `Q${q} ${name} ${label}: the plain route states none`);
        n++;
      }
    assert.equal(n, 30 * 3 * R7_READINGS.length);
  });

  // Release 8f (A-1, lead decisions S8F-L1, S8F-L2): an amendment (v1 reading, no v2 marker) whose host stated
  // routing_law.owner_scope 'law_v1' routes inside its model or family exactly as the same words in a new request do under
  // 9a (the v2 reading with owner_scope 'law'): same candidate, on every question and pool regime. Before 8f the value was
  // invalid (the law fell away). An effort in the v1 reading, a tile the host did not vouch for in the scope, and law_447
  // keep a54e3b22's route.
  const V1_SCOPED = [['family sol', {model_family: 'sol'}, V2({model_family: 'sol'})], ['family opus', {model_family: 'opus'}, V2({model_family: 'opus'})],
    ['exact 6.1-sol', {exact_model: 'gpt-6.1-sol'}, V2({exact_model: 'gpt-6.1-sol'})], ['family astra', {model_family: 'astra'}, V2({model_family: 'astra'})]];
  const withV1Scope = mutate => c => { c.routing_law.owner_scope = 'law_v1'; return mutate(c); };
  test('8f A-1: an amendment inside its v1 reading routes as the same words in a new request under 9a', () => {
    let n = 0, lighter = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const [name, v1, v2] of V1_SCOPED) {
      const amended = routeOf(q, {v1, mutate: withV1Scope(mutate)});
      const fresh = routeOf(q, {v2, mutate, ownerScope: 'host'});
      assert.equal(amended.route, fresh.route, `Q${q} ${regime} ${name}: the amendment's route is the new request's`);
      if (!held(amended) && amended.tokens) {  // a local ask-back or check-in has no route tokens
        // The same path as the new request (a regime with no drawable pool falls back the same way); on the law's path
        // the receipt names the v1 scope.
        assert.equal(amended.tokens.includes('route_explicit'), fresh.tokens?.includes('route_explicit') === true,
          `Q${q} ${regime} ${name}: the explicit path exactly when the new request takes it`);
        if (!amended.tokens.includes('route_explicit'))
          assert.ok(amended.tokens.some(t => t.startsWith('law_owner_scope_v1_')), `Q${q} ${regime} ${name}: the v1 scope token ${amended.reason}`);
        if (amended.candidate.effort !== routeOf(q, {v1}).candidate?.effort) lighter++;
      }
      n++;
    }
    assert.equal(n, REGIMES.length * NS.length * V1_SCOPED.length);
    assert.ok(lighter > 0, 'some amendment no longer runs at the explicit path\'s effort');
  });
  // Release 8f (S8F-L19): a carried provider or a tile with nothing named (the App's every correction of a Codex or Claude
  // thread on Auto; before 8f: the provider's reference ceiling via owner_words). The law routes the envelope as on plain
  // Auto inside the provider: the plain-Auto route whenever that is a row of the provider, else the law's route inside
  // the provider (= 9a's surface scope of a new request); never a row outside it, never owner_words. A local answer,
  // ask-back or check-in comes exactly when it does on plain Auto (lawAskBack, lawCheckIn first, as routeOf).
  const routeOn = (q, catalog, task) => {
    const at = Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0)) + 1;
    try {
      if (lawAskBack(task, catalog)) return {route: 'local:ask_back'};
      if (lawCheckIn(task, catalog)) return {route: 'local:check_in'};
      const plan = hostPlan(task, catalog);
      const {decisions, routes} = resolveRoutePlan(plan, task, catalog, at);
      const id = plan.final_node_id ?? plan.nodes[0].id;
      const d = decisions[id], c = catalog.candidates.find(x => x.id === d.resolved_candidate_id);
      return {route: `${c.surface}:${c.model}@${c.effort}`, candidate: c, tokens: d.reason.split(';'), reason: d.reason, kind: routes[id].kind};
    } catch (e) { return {route: 'HELD(' + String(e.message).slice(0, 120) + ')'}; }
  };
  test('8f S8F-L19: an un-named amendment under a carried provider or a tile routes as plain Auto inside the provider (a plain-Auto local-model answer is compared with the 9a scoped route)', () => {
    let n = 0, inside = 0, moved = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const tile of ['codex', 'claude']) {
      // The host's catalog under a provider preference admits only that provider's rows (RCCNativeCatalogBuilder.admits).
      const {q: question, catalog} = catalogFor(q, {tile, mutate: withV1Scope(mutate)});
      delete catalog.routing_intent;
      const task = taskFor(question, catalog, {tile, v2: false});
      const amended = routeOn(q, catalog, task);
      const plain = routeOf(q, {mutate});
      const scoped = routeOf(q, {v2: V2({allowed_surfaces: TILES[tile]}), mutate, ownerScope: 'host'});
      const label = `Q${q} ${regime} ${tile}`;
      if (amended.candidate) {
        assert.ok(TILES[tile].includes(amended.candidate.surface), `${label}: inside the provider (${amended.route})`);
        assert.ok(!amended.tokens.includes('admitted_reference_owner_words'), `${label}: never owner_words ${amended.reason}`);
        if (amended.tokens.includes('route_law'))
          assert.ok(amended.tokens.some(t => t.startsWith('law_owner_scope_v1_surface_')), `${label}: the v1 surface token ${amended.reason}`);
      }
      // A held plain-Auto route (every pool exhausted) compares with the provider-scoped route, as an outside one does.
      if (plain.candidate != null && TILES[tile].includes(plain.candidate.surface)) {
        assert.equal(amended.route, plain.route, `${label}: the plain-Auto route (inside the provider)`); inside++;
      } else {
        assert.equal(amended.route, scoped.route, `${label}: the law's route inside the provider (9a surface scope)`); moved++;
      }
      n++;
    }
    assert.equal(n, REGIMES.length * NS.length * 2);
    console.log(`8f S8F-L19 differential: ${n} cases, ${inside} as plain Auto, ${moved} the law's route inside the provider`);
  });
  test('8f S8F-L19: without law_v1 a carried or tiled amendment keeps a54e3b22\'s route (the provider reference)', () => {
    for (const q of NS.slice(0, 6)) for (const tile of ['codex', 'claude']) {
      const {q: question, catalog} = catalogFor(q, {tile});
      delete catalog.routing_intent;
      const before = routeOn(q, catalog, taskFor(question, catalog, {tile, v2: false}));
      assert.ok(before.route.startsWith('local:') || before.tokens.includes('admitted_reference_owner_words') || held(before),
        `Q${q} ${tile}: today's owner_words reference ${before.reason}`);
    }
  });
  // Release 8f (R2-5.5, review A S-A5): lawAnswersLocally is false under any owner scope, law_v1 included: a tiled or
  // carried amendment never gets the local-model row, also on a question plain Auto answers on the local model (as under
  // any tile; the amendment carries its earlier messages, so the first-turn local path would not apply either).
  test('8f R2-5.5: a tiled or carried amendment under law_v1 never answers on the local model', () => {
    let local = 0, n = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS) for (const tile of ['codex', 'claude']) {
      const {q: question, catalog} = catalogFor(q, {tile, mutate: withV1Scope(mutate)});
      delete catalog.routing_intent;
      const amended = routeOn(q, catalog, taskFor(question, catalog, {tile, v2: false}));
      if (routeOf(q, {mutate}).candidate?.surface === 'local') local++;
      assert.ok(amended.candidate?.surface !== 'local', `Q${q} ${regime} ${tile}: no local-model row (${amended.route})`);
      n++;
    }
    assert.ok(local > 0, 'some question is answered on the local model on plain Auto');
    console.log(`8f R2-5.5: ${n} cases, ${local} answered locally on plain Auto, none under law_v1`);
  });
  // Release 8f (R2-5.1, review A S-A4): a tile (or a carried provider) beside a v1 model or family: the law routes inside
  // both (route_law with the v1 surface+model or surface+family token), never at the explicit reference.
  test('8f R2-5.1: a tile beside a v1 model or family routes inside both under law_v1', () => {
    let law = 0;
    for (const [regime, mutate] of REGIMES) for (const q of NS)
      for (const [name, v1, token, fits] of [
        ['model gpt-6-astra', {exact_model: 'gpt-6-astra'}, 'law_owner_scope_v1_surface_codex_model_gpt-6-astra', c => c.model === 'gpt-6-astra'],
        ['family astra', {model_family: 'astra'}, 'law_owner_scope_v1_surface_codex_family_astra', c => FAM(c.model, 'astra')]]) {
        const r = routeOf(q, {v1, tile: 'codex', mutate: withV1Scope(mutate)});
        if (!r.candidate) continue;
        assert.ok(r.candidate.surface === 'codex' && fits(r.candidate), `Q${q} ${regime} ${name}: inside the tile and the model (${r.route})`);
        if (r.tokens.includes('route_law')) {
          assert.ok(r.tokens.includes(token), `Q${q} ${regime} ${name}: the v1 surface token ${r.reason}`);
          law++;
        }
      }
    assert.ok(law > 0, 'the law routes a tiled v1 model or family');
  });
  // Release 8f (R2-5, mutant M19-9): a v2 reading in the catalog beside law_v1 and a v1 intent: no v1 scope.
  test('8f R2-5: a v2 reading beside law_v1 takes no v1 scope', () => {
    let routed = 0;
    for (const q of NS) {
      const r = routeOf(q, {v1: {exact_model: 'gpt-6.1-sol'}, mutate: withV1Scope(c => { c.routing_intent_v2 = V2({exact_model: 'gpt-6.1-sol'}); return c; })});
      if (!held(r) && r.tokens) routed++;
      assert.ok(held(r) || !r.tokens?.some(t => t.startsWith('law_owner_scope_v1_')), `Q${q}: no v1 scope beside a v2 reading ${r.reason}`);
    }
    assert.ok(routed > 0, 'some case binds a route');
    // The same with the task stamped (routing_intent_policy_version) and a legacy v1 intent beside the v2 reading.
    let stampedRouted = 0;
    for (const q of NS) {
      const r = routeOf(q, {v1: {exact_model: 'gpt-6.1-sol'}, v2: V2({exact_model: 'gpt-6.1-sol'}), mutate: withV1Scope(c => c)});
      if (!held(r) && r.tokens) stampedRouted++;
      assert.ok(held(r) || !r.tokens?.some(t => t.startsWith('law_owner_scope_v1_')), `Q${q}: a stamped task takes no v1 scope ${r.reason}`);
    }
    assert.ok(stampedRouted > 0, 'some stamped case binds a route');
  });
  test('8f A-1 pins: an effort in the v1 reading, a v2 marker, an invalid scope value and law_447 keep a54e3b22\'s route', () => {
    for (const q of NS) {
      for (const [name, v1] of [['effort high', {effort: 'high'}], ['sol+high', {model_family: 'sol', effort: 'high'}]])
        assert.deepEqual(print(routeOf(q, {v1, mutate: withV1Scope(c => c)})), print(routeOf(q, {v1})), `Q${q} ${name}: law_v1 ignored`);
      // law_447: the host states no owner_scope: the amendment routes as today (the explicit path).
      const exact = {exact_model: 'gpt-6.1-sol'};
      assert.deepEqual(print(routeOf(q, {v1: exact})), today('v1', 'auto', q, 'exact 6.1-sol'), `Q${q}: law_447 / no scope is a54e3b22's`);
      // A v2 intent beside law_v1 (a stamped request): no v1 scope.
      const stamped = routeOf(q, {v2: V2({exact_model: 'gpt-6.1-sol'}), mutate: withV1Scope(c => c)});
      assert.ok(held(stamped) || !stamped.tokens?.some(t => t.startsWith('law_owner_scope_v1_')), `Q${q}: a stamped request takes no v1 scope`);
    }
  });

  test.after(() => {
    if (process.env.OS1_OWNER_SCOPE_ROWS) writeFileSync(process.env.OS1_OWNER_SCOPE_ROWS, rows.map(r => r.join('\t')).join('\n') + '\n');
  });
}
