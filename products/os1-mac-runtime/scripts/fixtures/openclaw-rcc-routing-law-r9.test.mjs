// R9 reference succession (LEAD-DECISION-3B decisions 17, 17a-17c, 18, 19;
// merge-3b/r9/R9-SPEC.md v2, release 3c Part C). Core keys on the catalog's
// explicit `reference_succession` field (the host builder states it; the
// Swift fixture drives the real builder into Core). Stored owner catalogs
// only here: no model call, no request text in any message.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {lawCatalog, routeOf, atHeadroom, regimeHeadroom, constraintOf} from '../routing-law-replay.mjs';
import {routingLawTable, lawQuota, validateCatalog, catalogSuccessionOf, lawSuccessorOf, lawSuccessionOf, lawStandIn,
  lawStandInToken} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';
import {compileSuccession} from '../routing-law-table.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const OWNER = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-owner-questions.json'), 'utf8'));
const POLICY = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8'));
const PRICES = JSON.parse(readFileSync(join(ROOT, 'Resources/model-price-table.json'), 'utf8'));
const TABLE = routingLawTable();
const REGIMES = [null, ...JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-gate-regimes-20261117.json'), 'utf8')).regimes
  .filter(regime => !Object.values(regime).some(value => value?.from))];
const P = {
  claude: {ref: 'claude-fable-5-1', alias: 'fable', succ: 'claude-fable-5-2', provider: 'claude', pool: 'anthropic_shared', ceiling: 'max'},
  codex: {ref: 'gpt-6-astra', alias: null, succ: 'gpt-6.2-astra', provider: 'codex', pool: 'openai_codex', ceiling: 'ultra'},
};
const STAND_IN = {claude: 'reference_served_by_claude_fable_5_2_bar_claude_fable_5_1',
  codex: 'reference_served_by_gpt_6_2_astra_bar_gpt_6_astra'};

/** The R9 preview's stored-catalog scenarios (merge-3b/r9/preview/flip.mjs):
 * `flip` = what the R9 builder emits when the reference id is delisted (the
 * successor's rows in the reference's place, first in its pool, the explicit
 * `reference_succession` field unless the provider is quota-held, 17a);
 * `rowsOnly` = the same rows WITHOUT the field; `dormant` = the reference kept,
 * the successor's rows added untiered, last. */
function scenario(catalog, pool, mode) {
  const p = P[pool], c = structuredClone(catalog);
  const isRef = r => r.model === p.ref || (p.alias && r.model === p.alias);
  const clone = r => { const h = createHash('sha256').update('merge-3b-r9|' + r.configuration_sha256 + '|' + p.succ).digest('hex');
    return {...r, model: p.succ, configuration_sha256: h, id: 'cfg-' + h.slice(0, 32)}; };
  const succRows = c.candidates.filter(r => r.model === p.ref).map(clone);
  if (!succRows.length) return {catalog: c, changed: false};
  if (mode === 'dormant') c.candidates = [...c.candidates, ...succRows];
  else {
    const first = c.candidates.findIndex(isRef);
    const rest = c.candidates.filter(r => !isRef(r));
    const at = c.candidates.slice(0, first).filter(r => !isRef(r)).length;
    c.candidates = [...rest.slice(0, at), ...succRows, ...rest.slice(at)];
    for (const f of ['model_tiers', 'quota_scores']) if (c[f]) { delete c[f][p.ref]; if (p.alias) delete c[f][p.alias]; }
    if (c.native_reference_efforts?.[p.provider]) {
      delete c.native_reference_efforts[p.provider][p.ref];
      if (p.alias) delete c.native_reference_efforts[p.provider][p.alias];
    }
    if (mode === 'flip' && !(c.exclusions ?? []).some(e => e.provider === p.provider && ['quota_zero', 'quota_backoff'].includes(e.reason)))
      c.reference_succession = [{pool: p.pool, outgoing: p.ref, successor: p.succ, reason: 'delisted'}];
  }
  if (c.quota_scores && catalog.quota_scores?.[p.ref] !== undefined) c.quota_scores[p.succ] = catalog.quota_scores[p.ref];
  if (c.native_reference_efforts?.[p.provider]) c.native_reference_efforts[p.provider][p.succ] = p.ceiling;
  return {catalog: c, changed: true};
}
const live = OWNER.questions.filter(q => !q.pending && q.catalog);
/** Every owner question in the recorded regime and the 8 gate regimes. */
function sweep(pool, mode) {
  const out = [];
  for (const q of live) {
    const base = lawCatalog(q, q.intent);
    const changed = mode === null ? base : scenario(base, pool, mode).catalog;
    for (const regime of REGIMES) {
      const headroom = regime && regimeHeadroom(regime);
      out.push({n: q.n, regime: regime?.name ?? 'recorded', before: routeOf(q.request, atHeadroom(base, headroom)),
        after: routeOf(q.request, atHeadroom(changed, headroom))});
    }
  }
  return out;
}
const reasonOf = routed => String(routed.why ?? routed.law?.why ?? routed.reason ?? '');

test('R9 table: successors of both pools, stand-in price ratios min(1, 40/50) = 0.8, a missing list price refuses', () => {
  assert.deepEqual(TABLE.reference_successors, {anthropic_shared: ['claude-fable-5-2'], openai_codex: ['gpt-6.2-astra']});
  assert.deepEqual(TABLE.references, {anthropic_shared: 'claude-fable-5-1', openai_codex: 'gpt-6-astra'});
  for (const [pool, outgoing, successor] of [['anthropic_shared', 'claude-fable-5-1', 'claude-fable-5-2'],
    ['openai_codex', 'gpt-6-astra', 'gpt-6.2-astra']]) {
    assert.equal(TABLE.reference_succession[pool].outgoing, outgoing);
    assert.deepEqual(TABLE.reference_succession[pool].successors.map(s => [s.model, s.price_ratio]), [[successor, 0.8]]);
  }
  assert.deepEqual(compileSuccession(POLICY, PRICES), TABLE.reference_succession);
  const missing = structuredClone(PRICES); delete missing.models['claude-fable-5-2'];
  assert.throws(() => compileSuccession(POLICY, missing), /reference successor without list prices: claude-fable-5-2/);
  assert.throws(() => compileSuccession({...POLICY, reference_successors: {anthropic_shared: ['claude-fable-5-1']}}, PRICES),
    /bad reference_successors/);
  assert.deepEqual(compileSuccession({references: POLICY.references}, PRICES), {});
  // The Swift host reads the same pairs (RoutingLaw.references / referenceSuccessors).
  const swift = readFileSync(join(ROOT, 'Sources/OS1Context/RoutingLaw.swift'), 'utf8');
  assert.ok(swift.includes('references: [String: String] = ["codex": "gpt-6-astra", "claude": "claude-fable-5-1"]'));
  assert.ok(swift.includes('referenceSuccessors: [String: [String]] = ["codex": ["gpt-6.2-astra"], "claude": ["claude-fable-5-2"]]'));
});

test('R9 helpers: succession, successor, stand-in and its token are keyed on the catalog field only', () => {
  const q = live.find(item => item.catalog.candidates.some(r => r.model === 'claude-fable-5-1'));
  const base = lawCatalog(q, q.intent);
  const flip = scenario(base, 'claude', 'flip').catalog, rowsOnly = scenario(base, 'claude', 'rowsOnly').catalog;
  const succ = flip.candidates.find(r => r.model === 'claude-fable-5-2');
  assert.deepEqual(catalogSuccessionOf(flip, 'anthropic_shared'),
    {pool: 'anthropic_shared', outgoing: 'claude-fable-5-1', successor: 'claude-fable-5-2', reason: 'delisted'});
  assert.equal(catalogSuccessionOf(flip, 'openai_codex'), null);
  assert.equal(catalogSuccessionOf(rowsOnly, 'anthropic_shared'), null);
  assert.equal(lawSuccessorOf(TABLE, 'anthropic_shared', 'claude-fable-5-2'), true);
  assert.equal(lawSuccessorOf(TABLE, 'anthropic_shared', 'claude-opus-5-5'), false);
  assert.equal(lawSuccessorOf(TABLE, 'openai_codex', 'claude-fable-5-2'), false);
  assert.deepEqual(lawSuccessionOf(TABLE, 'openai_codex', 'gpt-6.2-astra'), {outgoing: 'gpt-6-astra', model: 'gpt-6.2-astra', price_ratio: 0.8});
  assert.equal(lawSuccessionOf(TABLE, 'openai_codex', 'gpt-6.2-sol'), null);
  assert.deepEqual(lawStandIn(flip, succ), {outgoing: 'claude-fable-5-1', model: 'claude-fable-5-2', price_ratio: 0.8});
  assert.equal(lawStandInToken(flip, succ), STAND_IN.claude);
  assert.equal(lawStandInToken(rowsOnly, succ), null, 'rows without the field are not a succession');
  assert.equal(lawStandInToken(flip, flip.candidates.find(r => r.model === 'claude-opus-5-5')), null);
  // The catalog validator: the field's exact shape, the table pair, and no row of the delisted id.
  // The replay's own task shape (routing-law-replay.mjs taskOf).
  const host = {workspace: '/tmp/rcc-cls-run', context: null, provider_preference: 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: false, owner_policy: null};
  const task = {schema: 1, task_id: flip.task_id, request: q.request, request_sha256: flip.request_sha256, objective: q.request,
    mode: 'auto', material_refs: [], host_context: host,
    ...(flip.routing_intent_v2 === undefined ? {} : {routing_intent_policy_version: flip.routing_intent_v2.version})};
  assert.doesNotThrow(() => validateCatalog(structuredClone(base), task), 'the stored catalog itself validates');
  assert.doesNotThrow(() => validateCatalog(structuredClone(flip), task));
  for (const bad of [
    c => { c.reference_succession[0].successor = 'claude-opus-5-5'; },
    c => { c.reference_succession[0].outgoing = 'claude-fable-5-2'; },
    c => { c.reference_succession[0].reason = 'quota_zero'; },
    c => { c.reference_succession[0].extra = 1; },
    c => { c.reference_succession.push({...c.reference_succession[0]}); },
    c => { c.reference_succession = []; },
    c => { c.candidates.push({...c.candidates.find(r => r.model === 'claude-fable-5-2'), model: 'claude-fable-5-1', id: 'cfg-' + 'a'.repeat(32)}); },
  ]) {
    const c = structuredClone(flip); bad(c);
    assert.throws(() => validateCatalog(c, task), /catalog_binding_invalid|candidate_|duplicate/);
  }
});

test('R9 17b: the stand-in is priced at the outgoing cell x 0.8 (r9_stand_in), its own measured cell takes over, no catalog = own cell', () => {
  const q = live.find(item => item.catalog.candidates.some(r => r.model === 'claude-fable-5-1' && r.effort === 'max'));
  const flip = scenario(lawCatalog(q, q.intent), 'claude', 'flip').catalog;
  const succ = flip.candidates.find(r => r.model === 'claude-fable-5-2' && r.effort === 'max');
  let priced = 0;
  for (const shape of Object.keys(TABLE.quota[`${succ.surface}:claude-fable-5-1@max`] ?? {})) {
    const outgoing = TABLE.quota[`${succ.surface}:claude-fable-5-1@max`][shape];
    if (!Number.isFinite(outgoing?.usd)) continue;
    const got = lawQuota(TABLE, succ, shape, flip);
    assert.equal(got.usd, outgoing.usd * 0.8, shape);
    assert.equal(got.basis, `r9_stand_in:${succ.surface}:claude-fable-5-1@maxx0.8:${outgoing.basis}`);
    // Without the catalog (or with a dormant one) the row keeps its own cell.
    assert.deepEqual(lawQuota(TABLE, succ, shape), lawQuota(TABLE, succ, shape, scenario(lawCatalog(q, q.intent), 'claude', 'rowsOnly').catalog));
    // A measured own cell (n >= 10, decision 4) is used instead.
    const measured = structuredClone(TABLE);
    measured.quota[`${succ.surface}:claude-fable-5-2@max`] = {...measured.quota[`${succ.surface}:claude-fable-5-2@max`],
      [shape]: {usd: 0.123, basis: 'measured n=12'}};
    assert.deepEqual(lawQuota(measured, succ, shape, flip), {usd: 0.123, basis: 'measured n=12'});
    priced += 1;
  }
  assert.ok(priced >= 1, 'priced shapes');
});

test('R9 dormant: successor rows beside a listed reference, and the R9 Core on unchanged catalogs, change no owner route (both pools)', () => {
  for (const pool of ['claude', 'codex']) {
    const rows = sweep(pool, 'dormant');
    assert.equal(rows.length, 270);
    const changed = rows.filter(r => r.before.route !== r.after.route || r.before.kind !== r.after.kind);
    assert.equal(changed.length, 0, pool + ': ' + changed.map(r => `#${r.n} ${r.regime}`).join(','));
    assert.ok(rows.every(r => !reasonOf(r.after).includes('reference_served_by_')));
  }
});

test('R9 Claude flip: no reference_unavailable; the stand-in serves at max with its token; 22 of 270 change, 10 on the stand-in (R9-RESULTS-v2)', () => {
  const rows = sweep('claude', 'flip');
  const changed = rows.filter(r => r.before.route !== r.after.route);
  const onStandIn = rows.filter(r => r.after.route?.includes('claude-fable-5-2'));
  assert.equal(changed.length, 22);
  assert.equal(onStandIn.length, 10);
  // Every stand-in decision is "same route, the successor executes" at the reference effort, token first.
  for (const r of onStandIn) {
    assert.equal(r.before.route.replace('claude-fable-5-1@', 'claude-fable-5-2@'), r.after.route);
    assert.ok(r.after.route.endsWith('@max'));
    assert.ok(reasonOf(r.after).split(';').includes(STAND_IN.claude), reasonOf(r.after).slice(0, 80));
  }
  // The 12 other moves (R9-RESULTS-v2): 6 Astra@max -> Sonnet@max, 4 Opus@xhigh -> @medium, 1 Opus@max -> Sonnet@high, 1 Opus@max -> Opus@low.
  const other = {};
  for (const r of changed.filter(r => !r.after.route?.includes('claude-fable-5-2')))
    other[r.before.route + ' -> ' + r.after.route] = (other[r.before.route + ' -> ' + r.after.route] ?? 0) + 1;
  assert.deepEqual(other, {'codex:gpt-6-astra@max -> claude:claude-sonnet-5-5@max': 6,
    'claude:claude-opus-5-5@xhigh -> claude:claude-opus-5-5@medium': 4,
    'claude:claude-opus-5-5@max -> claude:claude-sonnet-5-5@high': 1, 'claude:claude-opus-5-5@max -> claude:claude-opus-5-5@low': 1});
  assert.ok(rows.every(r => !String(r.after.route).includes('error') && !reasonOf(r.after).includes('reference_unavailable')));
  // The same rows WITHOUT the explicit field never stand in (Core keys on the field, never on row absence).
  assert.ok(sweep('claude', 'rowsOnly').every(r => !reasonOf(r.after).includes('reference_served_by_')));
});

test('R9 Codex hypothetical (gpt-6-astra delisted): 89 of 270 change, all on the stand-in, 84 same route + 5 moved to it (O-R9-1 recorded, not fixed)', () => {
  const rows = sweep('codex', 'flip');
  const changed = rows.filter(r => r.before.route !== r.after.route);
  assert.equal(changed.length, 89);
  assert.ok(changed.every(r => r.after.route.includes('gpt-6.2-astra')));
  assert.ok(changed.every(r => reasonOf(r.after).split(';').includes(STAND_IN.codex)));
  const same = changed.filter(r => r.before.route.replace('gpt-6-astra@', 'gpt-6.2-astra@') === r.after.route);
  assert.equal(same.length, 84);
  const moved = {};
  for (const r of changed.filter(r => !same.includes(r))) moved[r.before.route + ' -> ' + r.after.route] = (moved[r.before.route + ' -> ' + r.after.route] ?? 0) + 1;
  assert.deepEqual(moved, {'claude:claude-sonnet-5-5@max -> codex:gpt-6.2-astra@max': 3,
    'codex:gpt-6.1-sol@ultra -> codex:gpt-6.2-astra@ultra': 1, 'codex:gpt-6.1-sol@medium -> codex:gpt-6.2-astra@ultra': 1});
});

test('R9 17c: the replay hand-label report treats a stand-in decision as the bar; a plain successor row is not', () => {
  const labeled = {kind: 'subjective'};
  assert.equal(constraintOf({route: 'claude:claude-fable-5-2@max', reason: STAND_IN.claude + ';route_reference'}, labeled, TABLE).ok, true);
  assert.equal(constraintOf({route: 'claude:claude-fable-5-2@max', reason: 'route_reference'}, labeled, TABLE).ok, null);
  assert.equal(constraintOf({route: 'claude:claude-fable-5-1@max', reason: 'route_reference'}, labeled, TABLE).ok, true);
});
