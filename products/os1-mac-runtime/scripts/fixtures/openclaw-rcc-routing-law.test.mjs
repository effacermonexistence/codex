// Build 447 (DESIGN-8, owner-approved direction 2026-10-29): the routing law.
// The compiled table (tau from data, matched-tier admission, real quota per
// cost shape, p_fail with a Laplace prior), the engine (admissible set,
// E[Q] = Q·price + p_fail x Q(repair)·price at each pool's derived exchange,
// with p_fail inherited from the reference (lead corrections 1-2), argmin) and its receipts, the
// rollback switch, local-first, the ask-back, grant invariance, and the
// durable Core (ladder, screen, ledger receipt). Pure resolver calls and a
// real durable Core with temp SQLite and a fake executor: no provider, model,
// network, real HOME or installed app. The local model is qwen3.5:9b (the
// recorded owner catalogs' local row; routing-law-replay configures it).
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {chmod, mkdtemp, readFile, rm} from 'node:fs/promises';
import {copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {lawCatalog, routeOf, routeOf as routeOfShipped, clockOf, OWNER_QUESTIONS, priceRoute, atHeadroom, regimeHeadroom, constraintOf, sweep} from '../routing-law-replay.mjs';
import {ROUTING_LAW_TABLE_SHA256, ROUTING_POLICIES, routingLawTable, lawFamily, lawEvidence, lawQuota, lawPFail,
  lawJudgedOutcome, lawLearnedPFail, revasVerdict, revasCheckInstruction, revasRepairInstruction, revasPrefix,
  lawPoolPrice, lawRowRate, lawKappaPlan, lawKappa, lawQuotaReceipt, validLawPools, lawExpectedQuota, lawAskBack, lawCheckIn, lawNamesFactDomain, lawKey, lawTiers, lawSkills, lawBand, lawAnchor, lawDeficit, lawOwnerPFail,
  lawAnchorOutcome, lawOwnerJudgedOutcome, lawAnchorGap, lawSubjective, lawOwnerCorrectionDelta, LAW_READ_SKILLS, lawJudgingTiers,
  deliveryBasisOf, createRCCRuntime, hostPlan, resolveRoutePlan,
  lawLocalEvidence, lawReaderHypotheses, lawToolDeficit, lawReferenceSuccess, lawSmallTalkReading, lawReadEvidence, lawReadJudged, lawScreenPriorMean, lawIsReference, lawReferenceAnchorOutcome, openRoutingLedger, lawDeterministicCheck, lawDeterministicVerifier, lawDetPFail, lawDetClassPFail, lawScreenPFail, lawScreenOutcome, lawDeterministicFindings,
  hostContextFingerprint, lawSmallTalkScope, catalogProbesDeferred} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';
import {canonical, compileAdmission, compileCapability, compileSkills, compileFamilies, compilePFail, compileTable, compileTau, tauOfUnit,
  readInputs, snapshotLedger, compileKappa, groupOf, snapshotQuota, validateIdentityCostBasis,
  compileDeterministicVerifiers, validateDeterministicVerifier, snapshotDetOutcomes, freezeEvidence, frozenInputsCheck,
  readFrozenValues, main as tableMain, priceRow, checkPriceAliases, compileQuota} from '../routing-law-table.mjs';
import {auditDeliveryPolicy} from '../route-replay.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const sha = text => createHash('sha256').update(text).digest('hex');
const OWNER = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-owner-questions.json'), 'utf8'));
const TABLE = routingLawTable();
const question = n => OWNER.questions.find(q => q.n === n);
const lawOf = (q, mutate = c => c) => mutate(lawCatalog(q, q.intent));
// Ship rounds of 449 (round 5, D1: as an expectation): the reader's measured
// uncertainty (held-out confusion, one pooled estimator, every hypothesis
// weighed) widens what a reading must satisfy; a test of another mechanism (a ladder, a price, a
// local start) reads its request with skills whose measured hypotheses still
// admit a row below the reference on the shipped confusion (science at light:
// the local verified start; medicine: Opus 5.5 below Fable), so the mechanism,
// not the reader's uncertainty, decides the row.
const readAs = (skills, extra = {}) => c => ({...c, routing_law: {...c.routing_law,
  reading: {...c.routing_law.reading, skills, ...extra}}});
const lawAs = (q, skills, extra = {}, mutate = c => c) => lawOf(q, c => mutate(readAs(skills, extra)(c)));
// Build 448 (review): the law's catalog with every row unavailable but the
// pool references, the local row and the F2 judge (claude-chat opus@max):
// Core's local det paths run on it with a fixed judge.
const referencesAndLocal = c => ({...c, candidates: c.candidates.map(row => row.surface === 'local' ||
  Object.values(TABLE.references).includes(row.model) || lawKey(row) === 'claude-chat:claude-opus-5-5@max' ? row :
  {...row, availability: 'unavailable'})});
// Round 2 of the 448 review (A, evidence symmetry): every row small talk's
// deterministic verifier admits starts from ONE prior, the verifier's
// measured rejection rate on reference-quality replies (the held-out set B's
// clean replies, judged as a pool row's), Laplace-smoothed; a row's own
// judged verdicts move it from there at the prior's weight 2 (Core
// lawDetPFail). The local model's are Core's verdicts on its real drafts of
// the corpus F1 requests (the table's det outcomes).
const DET_PRIOR = TABLE.deterministic_verifiers.F1.reference_prior;
const P0 = (DET_PRIOR.failures + 1) / (DET_PRIOR.runs + 2);
const LOCAL_F1 = TABLE.p_fail.cells['qwen3.5:9b@none|F1'];
const LOCAL_F1_P = (LOCAL_F1.failures + 2 * P0) / (LOCAL_F1.runs + 2);

// Round 5 of 449 (lead decision D2): a request inside the small-talk scope is
// small talk (owner-judged, the verifier's and the audit's population) while
// the expected deficit of its misread, P(NOT small talk | read as small talk)
// x the reference's success there, is within tau (Core lawSmallTalkReading).
// The shipped confusion measures
// one representative in-scope reading (ship 6, D2: the owner's in-scope first
// turn that reaches the law, question 12, small talk, read as knowledge; the
// exact "hello" is answered before any reading, review 1 of ship 6; the
// chat-shaped sets S and V and the D2 set's targeted origins are stress
// tests: 13 of 13 targeted in-scope readings were symptoms), so on the
// shipped table no request is small talk yet (E 33 points > tau; 81 clean
// readings would). The small-talk machinery (the owner's
// judging, the verifier, the audit, the held draft, the owner's correction)
// is exercised on a MIRROR Core whose reader carries a measured in-scope row
// of 400 readings of knowledge that were all small talk.
const smallTalkMeasured = table => {
  const m = table.reader.models['qwen3.5:9b'];
  m.subjective_total = {n: m.subjective_total.n + 410, subjective: 400};
  // Ship review 3 of 449: the in-scope total is the parent of every per-skill
  // row; the mirror's in-scope sample also read 10 symptom statements as
  // medicine (none small talk), as the review's chat-shaped sets did.
  m.subjective_scope = {knowledge: {n: 400, subjective: 400}, medicine: {n: 10, subjective: 0}};
  m.subjective_scope_total = {n: 410, subjective: 400};
  return table;
};
const MIRROR_DIRS = [];
process.once('exit', () => { for (const dir of MIRROR_DIRS) rmSync(dir, {recursive: true, force: true}); });
// A Core copy whose embedded table is `mutate(TABLE)` (its sibling modules
// copied, since they read their own files while running), with the replay's
// routeOf and the runtime harness bound to it; the catalogs it routes carry
// its table digest. Its directories are removed when the run exits.
async function mirrorCore(mutate) {
  const src = join(ROOT, 'Resources/openclaw-os1-bridge');
  const dir = mkdtempSync(join(tmpdir(), 'os1-mirror-core-'));
  MIRROR_DIRS.push(dir);
  for (const name of readdirSync(src)) if (name.endsWith('.mjs')) copyFileSync(join(src, name), join(dir, name));
  const table = mutate(structuredClone(TABLE));
  const text = JSON.stringify(table), digest = sha(text + '\n');
  const core = readFileSync(join(src, 'rcc-runtime.mjs'), 'utf8')
    .replace(/^const ROUTING_LAW_TABLE_TEXT = .*;$/m, () => `const ROUTING_LAW_TABLE_TEXT = ${JSON.stringify(text)};`)
    .replace(/^export const ROUTING_LAW_TABLE_SHA256 = '[a-f0-9]{64}';$/m, () => `export const ROUTING_LAW_TABLE_SHA256 = '${digest}';`);
  writeFileSync(join(dir, 'rcc-runtime.mjs'), core);
  const mirror = await import(pathToFileURL(join(dir, 'rcc-runtime.mjs')).href);
  mirror.configureLocalModel('qwen3.5:9b');
  assert.equal(mirror.ROUTING_LAW_TABLE_SHA256, digest);
  const own = catalog => catalog.routing_law ? {...catalog, routing_law: {...catalog.routing_law, table_sha256: digest}} : catalog;
  const routeOn = (request, given) => {
    const catalog = own(given);
    const exact = mirror.zeroModelArithmetic(request);
    if (exact !== null) return {route: 'calculator:' + exact, kind: 'calculator', candidate: null};
    const task = runtimeTask({request}, catalog);
    const ask = catalog.routing_law ? mirror.lawAskBack(task, catalog) : null;
    if (ask) return {route: 'local:ask_back', kind: 'ask_back', candidate: null, law: ask.receipt};
    const plan = mirror.hostPlan(task, catalog);
    const {decisions, routes} = mirror.resolveRoutePlan(plan, task, catalog, clockOf(catalog));
    const id = plan.final_node_id ?? plan.nodes[0].id;
    const decision = decisions[id], route = routes[id];
    const candidate = catalog.candidates.find(c => c.id === decision.resolved_candidate_id);
    return {route: `${candidate.surface}:${candidate.model}@${candidate.effort}`, kind: route.kind, candidate,
      ladder: route.ladder ?? null, scope: plan.nodes[0].scope, law: route.law ?? null,
      basis: mirror.deliveryBasisOf({routeClass: decision.route_class, routeKind: route.kind, ladder: route.ladder ?? null,
        reason: decision.reason}), reason: decision.reason, catalog};
  };
  return {mirror, digest, table: mirror.routingLawTable(), own, routeOf: routeOn,
    harness: (t, q, catalog, execute) => harness(t, q, own(catalog), execute, mirror)};
}
const ST = await mirrorCore(smallTalkMeasured);
// Evidence 20261116 (owner order 2026-11-16; review of 2026-11-17): a MIRROR
// Core whose table has no Codex T3M, the case of owner order 2026-11-07 (the
// shipped table of build 449, Codex measuring no math). Since evidence
// 20261116 Epoch AI's FrontierMath Tier 4 scores Codex math on Astra and Luna,
// so the mechanisms of that order (a tie at the references, coverage never a
// price) are shown on this mirror; the shipped table's own expectations sit
// beside them (Sol 6.1 holds no comparable math score, so its math stays
// unmeasured for its rows: the 2026-11-08 clause per model, lead decision of
// 2026-11-17).
const NO_CODEX_MATH = await mirrorCore(table => { delete table.capability.tiers.T3M.openai_codex; return table; });
// The Claude pool scarce (95% used, 0.4 of the week to run), Codex at 38%.
const scarceClaudePools = c => ({...c, routing_law: {...c.routing_law, pools: {
  anthropic_shared: {observed_at_ms: clockOf(c) - 1, valid_until_ms: clockOf(c) + 600_000,
    windows: [{used_percent: 95, resets_at_ms: clockOf(c) + 0.4 * 604_800_000, window_minutes: 10080}]},
  openai_codex: {observed_at_ms: clockOf(c) - 1, valid_until_ms: clockOf(c) + 600_000,
    windows: [{used_percent: 38, resets_at_ms: clockOf(c) + 0.4 * 604_800_000, window_minutes: 10080}]}}}});
// Round 5 of 449 (lead decision D1): a tool-less surface (a chat lane, the
// local row) is a candidate only while its expected tool deficit (Core
// lawToolDeficit: P(need) x the reference's success, over the reading's
// measured tool-need hypotheses) is within tau: on the shipped confusion a
// knowledge or medicine reading of 'none' needs current facts or the
// workspace often enough to pass it, so those rows answer none of them. The
// pricing and ladder mechanics of those rows are exercised on a MIRROR Core
// whose reader measured every 'none' reading needing no tool (400 of 400).
const toolNeedMeasured = table => {
  const m = table.reader.models['qwen3.5:9b'];
  m.tools = {...m.tools, none: {n: 400, true: {none: 400}}};
  // Its labeled readings, every read need's, counted once (the estimator's
  // parents are the readings outside each row).
  m.tools_items = Object.values(m.tools).reduce((sum, row) => sum + row.n, 0);
  m.tool_cells = Object.fromEntries(Object.entries(m.tool_cells).filter(([key]) => !key.startsWith('none|')));
  m.tool_band_cells = Object.fromEntries(Object.entries(m.tool_band_cells).filter(([key]) => !key.startsWith('none|')));
  return table;
};
const TF = await mirrorCore(toolNeedMeasured);

// ---- The compiled table: from the data, pinned three times. ----------------
test('the table is the compiler output of the committed inputs, pinned in Core, Resources and Swift', () => {
  const bytes = canonical(compileTable(readInputs(ROOT)));
  const resource = readFileSync(join(ROOT, 'Resources/routing-law-table.json'), 'utf8');
  assert.equal(resource, bytes);
  assert.equal(sha(resource), ROUTING_LAW_TABLE_SHA256);
  const swift = readFileSync(join(ROOT, 'Sources/OS1Context/RoutingLaw.swift'), 'utf8');
  assert.match(swift, new RegExp(`public static let tableSHA256 = "${ROUTING_LAW_TABLE_SHA256}"`));
  assert.notEqual(TABLE, null);
  assert.equal(OWNER.table_sha256, ROUTING_LAW_TABLE_SHA256, 'the owner fixture was generated against this table');
  assert.deepEqual([...ROUTING_POLICIES], ['law_446', 'law_447']);
});

test('DESIGN-9 tau: one tolerance per scale from the data (1.2 points pooled, 6 Elo); the per-tier taus are retired', () => {
  const evidence = {inversions: [{tier: 'A', unit_kind: 'pct', magnitude: 0.5}, {tier: 'A', unit_kind: 'pct', magnitude: 0.7},
    {tier: 'A', unit_kind: 'pct', magnitude: 3}, {tier: 'B', unit_kind: 'pct', magnitude: 2},
    {tier: 'C', unit_kind: 'pct_error', magnitude: 0.09}],
  replicates: [{unit_kind: 'pct', abs_diff: 0.5}, {unit_kind: 'pct', abs_diff: 1.1}],
  elo_discrepancies: [{abs_diff: 4}, {abs_diff: 6}, {abs_diff: 13}]};
  const tau = compileTau(evidence);
  // The pooled pct drops price every percentage-scale benchmark (a tier's own
  // drops no longer set its tau; the pct_error drops never price pct_error).
  assert.deepEqual([tau.pct.tau, tau.pct.n, tau.pct.basis, tau.pct.units],
    [1.35, 4, 'pooled_vendor_adjacent_effort_drops', ['pct', 'pct_error']]);
  assert.equal(tau.pct.replicate_median, 0.8);
  assert.deepEqual([tau.elo.tau, tau.elo.n, tau.elo.basis], [6, 3, 'elo_publication_discrepancies']);
  assert.deepEqual([tauOfUnit(tau, 'pct_error'), tauOfUnit(tau, 'elo'), tauOfUnit(tau, 'other:findings')], [1.35, 6, null]);
  assert.throws(() => compileTau({inversions: [], replicates: [], elo_discrepancies: []}), /no adjacent-effort drops/);
  // The compiled table (DESIGN-9 section 2): 1.2 points over n = 29 drops,
  // against 0.89 run-to-run noise; 6 Elo; nothing per tier (T1F's 3-sample
  // 0.09 and C2's 1.25 / C3's 1.6 are retired).
  assert.deepEqual([TABLE.tau.pct.tau, TABLE.tau.pct.n, TABLE.tau.pct.replicate_median], [1.2, 29, 0.89]);
  assert.deepEqual([TABLE.tau.elo.tau, TABLE.tau.elo.n], [6, 3]);
  assert.deepEqual(Object.keys(TABLE.tau).sort(), ['elo', 'pct']);
});

test('DESIGN-9 evidence (b): the request\'s tiers at its band, inferred within the skill and marked, saturated at light, covered', () => {
  // The measured record (a report and the reference scripts' input): the
  // reference's best at any effort, measured deficits at tau; a unit with no
  // tau (other:findings) is no evidence either way.
  const policy = {pools: {anthropic: 'anthropic_shared'}, references: {anthropic_shared: 'ref'},
    reference_efforts: {anthropic_shared: ['max']}, reference_score_inference: {rule: 'step_up_where_unmeasured'}};
  const tau = {pct: {tau: 1.2, units: ['pct', 'pct_error']}, elo: {tau: 6, units: ['elo']}};
  const evidence = {tiers: {T: {pools: {anthropic: {reference: 'ref',
    benchmarks: [{alias: 'x', unit_kind: 'pct', lower_better: false}, {alias: 'err', unit_kind: 'pct_error', lower_better: true},
      {alias: 'f', unit_kind: 'other:findings', lower_better: false}],
    cells: [{model: 'ref', effort: 'low', scores: {x: 80, err: 5, f: 3}}, {model: 'ref', effort: 'max', scores: {x: 82, err: 6, f: 4}},
      {model: 'm', effort: 'high', scores: {x: 80.8, err: 5.9}}, {model: 'm', effort: 'low', scores: {x: 80.7}},
      {model: 'm', effort: 'unspecified', scores: {x: 90}}]}}}}};
  const admission = compileAdmission(evidence, tau, policy).T.anthropic_shared;
  assert.deepEqual(admission.published, ['x', 'err']);
  assert.deepEqual(admission.cells['m@high'].benchmarks.map(row => row.slice(0, 4)), [['x', 80.8, 82, 1.2], ['err', 5.9, 5, 0.9]]);
  assert.equal(admission.cells['m@high'].pass, true);
  assert.deepEqual([admission.cells['m@low'].pass, admission.cells['m@low'].coverage], [false, [1, 2]]);
  assert.equal(admission.cells['m@unspecified'], undefined); // not a dispatchable effort
  // Section 4.3.1: another effort of the same model, one step = tau worse,
  // never credit above a measured effort; every inferred value is marked.
  const profiles = {execution_profiles: Object.fromEntries(['low', 'medium', 'high', 'xhigh', 'max'].flatMap(e =>
    [['m-' + e, {provider: 'claude', model: 'm', effort: e}], ['r-' + e, {provider: 'claude', model: 'ref', effort: e}]]))};
  const cap = compileCapability(evidence, tau, policy, profiles).tiers.T.anthropic_shared;
  assert.deepEqual(cap.cells['m@high'].x, [80.8, 'm']);
  assert.deepEqual(cap.cells['m@medium'].x, [79.6, 'e', 'high', 1]);
  assert.deepEqual(cap.cells['m@low'].err, [8.3, 'e', 'high', 2]); // lower is better: + tau per step
  assert.deepEqual(cap.cells['m@max'].x, [80.8, 'e', 'high', 0]); // only lower efforts measured: no credit
  // Ship review 3 of 449 (minor, quality first): the reference is the bar. A
  // benchmark no reference effort measures takes the reference effort's
  // score inferred by the same step from the nearest measured effort below
  // (here x is measured at max: the bar as measured); with only 'low'
  // measured, max is low + 4 steps; rule 'measured' keeps the best measured.
  assert.equal(cap.benchmarks.find(b => b.alias === 'x').ref, 82);
  const lowOnly = structuredClone(evidence);
  lowOnly.tiers.T.pools.anthropic.cells = lowOnly.tiers.T.pools.anthropic.cells.filter(c => !(c.model === 'ref' && c.effort === 'max'));
  assert.equal(compileCapability(lowOnly, tau, policy, profiles).tiers.T.anthropic_shared.benchmarks.find(b => b.alias === 'x').ref, 84.8);
  assert.equal(compileCapability(lowOnly, tau, {...policy, reference_score_inference: {rule: 'measured'}}, profiles)
    .tiers.T.anthropic_shared.benchmarks.find(b => b.alias === 'x').ref, 80);
  assert.throws(() => compileCapability(lowOnly, tau, {...policy, reference_score_inference: undefined}, profiles),
    /reference_score_inference.rule required/);
  // Review 2 of round 5 (lead decision D3, 'for any row'): under rule
  // 'measured' the bar is the reference EXECUTION's own score (max), never
  // another effort's higher one: err is 6 at max though low measured 5
  // (lower is better); the record (admission) and the capability agree.
  const measuredPolicy = {...policy, reference_score_inference: {rule: 'measured'}};
  const measuredCap = compileCapability(evidence, tau, measuredPolicy, profiles);
  assert.deepEqual(measuredCap.tiers.T.anthropic_shared.benchmarks.map(b => [b.alias, b.ref]), [['x', 82], ['err', 6]]);
  const measuredAdmission = compileAdmission(evidence, tau, measuredPolicy, measuredCap.efforts).T.anthropic_shared;
  assert.deepEqual(measuredAdmission.cells['m@high'].benchmarks.map(row => row.slice(0, 4)), [['x', 80.8, 82, 1.2], ['err', 5.9, 6, -0.1]]);
  // Rule E2 (lead decision 2026-11-17), compiled: where a benchmark's own
  // source publishes per-score uncertainty (the evidence's half_width_95, on
  // x here), its tolerance is max(unit tau, the median over the pool's scored
  // candidate cells of sqrt(h_ref^2 + h_cell^2)), h_ref from the cell the bar
  // is read from (ref@max); the reference execution is excluded, and a cell
  // with no published half-width (m@low) or at a non-dispatchable effort is
  // ignored. A benchmark whose source publishes none (err) keeps its unit's
  // tau: no tolerance.
  const noisy = structuredClone(evidence);
  const noisyPool = noisy.tiers.T.pools.anthropic;
  noisyPool.benchmarks[0].uncertainty = '±1 standard error (test)';
  const half = {'ref@max': 3, 'ref@low': 4, 'm@high': 4, 'm@unspecified': 10};
  for (const cell of noisyPool.cells) if (half[cell.model + '@' + cell.effort]) cell.half_width_95 = {x: half[cell.model + '@' + cell.effort]};
  const noisyCap = compileCapability(noisy, tau, measuredPolicy, profiles);
  const noisyX = noisyCap.tiers.T.anthropic_shared.benchmarks.find(b => b.alias === 'x');
  assert.deepEqual([noisyX.ref, noisyX.tolerance, noisyX.tolerance_basis], [82, 5, {rule: 'published_uncertainty_noise_floor',
    source: '±1 standard error (test)', unit_tau: 1.2, median_combined_half_width_95: 5, n: 2, reference_cell: 'ref@max',
    reference_half_width_95: 3, binding: 'published_noise'}]);
  assert.equal(noisyCap.tiers.T.anthropic_shared.benchmarks.find(b => b.alias === 'err').tolerance, undefined);
  // The record judges against the same floor: m@low's 1.3-point deficit on x
  // is within it (outside the unit tau without it).
  const noisyAdmission = compileAdmission(noisy, tau, measuredPolicy, noisyCap.efforts, noisyCap).T.anthropic_shared;
  assert.deepEqual([noisyAdmission.tolerances, noisyAdmission.cells['m@low'].benchmarks[0][4],
    compileAdmission(noisy, tau, measuredPolicy, noisyCap.efforts).T.anthropic_shared.cells['m@low'].benchmarks[0][4]], [{x: 5}, true, false]);
  // A published noise under the unit's tau leaves the tau (binding 'unit_tau').
  for (const cell of noisyPool.cells) if (cell.half_width_95) cell.half_width_95.x /= 10;
  const tight = compileCapability(noisy, tau, measuredPolicy, profiles).tiers.T.anthropic_shared.benchmarks.find(b => b.alias === 'x');
  assert.deepEqual([tight.tolerance, tight.tolerance_basis.binding], [1.2, 'unit_tau']);
  // An unmeasured reference effort with a measured effort ABOVE it steps down
  // one tau per step (section 4.3.1); with only lower efforts, the nearest as
  // measured (never credited above it; above: lowOnly 80).
  const above = structuredClone(evidence);
  above.tiers.T.pools.anthropic.cells = above.tiers.T.pools.anthropic.cells.map(c => c.model === 'ref' && c.effort === 'max' ?
    {...c, effort: 'ultra'} : c);
  assert.equal(compileCapability(above, tau, measuredPolicy, {execution_profiles: {...profiles.execution_profiles,
    'r-ultra': {provider: 'claude', model: 'ref', effort: 'ultra'}}}).tiers.T.anthropic_shared.benchmarks
    .find(b => b.alias === 'x').ref, 80.8);
  // The reference measured only at a label outside the effort order (an
  // 'unspecified' run): no effort is credited above it, it is the bar.
  const unlabeled = structuredClone(evidence);
  unlabeled.tiers.T.pools.anthropic.cells = unlabeled.tiers.T.pools.anthropic.cells.filter(c => c.model !== 'ref')
    .concat([{model: 'ref', effort: 'unspecified', scores: {x: 85}}]);
  assert.equal(compileCapability(unlabeled, tau, measuredPolicy, profiles).tiers.T.anthropic_shared.benchmarks
    .find(b => b.alias === 'x').ref, 85);
  // The shipped table: Fable max is the C2 bar (50.28, not Fable low's 52.8),
  // and the reference passes its own record.
  assert.equal(TABLE.capability.tiers.C2.anthropic_shared.benchmarks.find(b => b.alias === 'FC-Main').ref, 50.28);
  assert.equal(TABLE.admission.C2.anthropic_shared.cells['claude-fable-5-1@max'].pass, true);
  assert.equal(TABLE.capability.tiers.W2.openai_codex.benchmarks.find(b => b.alias === 'GDP.pdf').ref, 31);
  // Evidence 20261116 (lead decision of 2026-11-17, FIX2): the first-party
  // GDP.pdf chart and Artificial Analysis's GDP.pdf all-pass are one run
  // published on two pages (all 10 Astra and Sol 6.1 cells identical), so the
  // Codex pool keeps ONE GDP.pdf family, the first-party chart (R4 priority
  // i), and AA contributes only the cells the chart lacks (Luna's and Terra's,
  // measured under the chart's alias); AA's own family stays Claude's.
  assert.equal(TABLE.capability.tiers.W2.openai_codex.benchmarks.find(b => b.alias === 'GDP.pdf-AA'), undefined);
  assert.deepEqual(['gpt-6-luna@max', 'gpt-6.1-terra@max'].map(cell => TABLE.capability.tiers.W2.openai_codex.cells[cell]['GDP.pdf']),
    [[22.8, 'm'], [28.6, 'm']]);
  assert.ok(TABLE.capability.tiers.W2.anthropic_shared.benchmarks.some(b => b.alias === 'GDP.pdf-AA'));
  // Rule E2 on the shipped table: the 19 benchmarks whose source publishes
  // per-score uncertainty (Artificial Analysis leaderboard Elo: 95%
  // confidence intervals; Vals AI: +-1 standard error; Epoch AI: stderr) carry
  // a floor, every one above its unit's tau (the tau section is unchanged).
  // First-party rows, ARC Prize, Cognition and Artificial Analysis's
  // percentage evaluations publish none: their benchmarks keep the unit tau.
  const floors = Object.fromEntries(Object.entries(TABLE.capability.tiers).flatMap(([tier, pools]) => Object.entries(pools)
    .flatMap(([pool, entry]) => entry.benchmarks.filter(b => 'tolerance' in b).map(b => [`${tier}|${pool}|${b.alias}`, b.tolerance]))));
  // Release 3c (H0'' evidence refresh, merge-3b/held-ref/WIRING-H0PP.md): the
  // floors are recomputed from the 20261117 rows (new Codex rows on the Vals
  // and Epoch strings); Codex Harvey LAB stays on Vals (decision 20, which
  // withdraws decision 11) and keeps its floor, HLAB-Vals 5.1704; AA-Briefcase
  // is the 2026-11-17 snapshot (Briefcase-lb17).
  assert.deepEqual(floors, {'C2|openai_codex|SWE-MM-Vals': 6.2369, 'C3|anthropic_shared|VibeCode': 4.1212,
    'C3|openai_codex|VibeCode': 7.0521, 'C3S|anthropic_shared|MysteryMech': 9.3134, 'C3S|openai_codex|BioMystery': 2.4069,
    'C3S|openai_codex|MysteryMech': 9.0539, 'T2|openai_codex|GPQA-Epoch': 4.0838, 'T3M|anthropic_shared|FM-T4-Epoch': 12.9603,
    'T3M|openai_codex|FM-T4-Epoch': 6.7068, 'W2|anthropic_shared|EMB': 6.3484, 'W2|anthropic_shared|LegalRes': 9.5976,
    'W2|anthropic_shared|TaxAgent': 9.8084, 'W2|openai_codex|Briefcase-lb17': 11.7815, 'W2|openai_codex|EMB': 6.3064,
    'W2|openai_codex|FinAgent': 5.8625, 'W2|openai_codex|GDPval-lb': 27.5373, 'W2|openai_codex|HLAB-Vals': 5.1704,
    'W2|openai_codex|LegalRes': 9.369, 'W2|openai_codex|TaxAgent': 8.1774});
  const briefcase = TABLE.capability.tiers.W2.openai_codex.benchmarks.find(b => b.alias === 'Briefcase-lb17').tolerance_basis;
  assert.deepEqual([briefcase.source, briefcase.n, briefcase.reference_cell, briefcase.reference_half_width_95, briefcase.binding],
    ['95% confidence interval (Artificial Analysis leaderboard)', 49, 'gpt-6-astra@max', 8.015, 'published_noise']);
  for (const [tier, pool, alias] of [['T3', 'openai_codex', 'ARC2-ARCP'], ['T3', 'openai_codex', 'HLE-D'], ['C2', 'openai_codex', 'FC2'],
    ['W2', 'openai_codex', 'GDP.pdf'], ['T3', 'anthropic_shared', 'ARC2-ARCP']])
    assert.equal(TABLE.capability.tiers[tier][pool].benchmarks.find(b => b.alias === alias).tolerance, undefined, alias);
  // Section 4.3.2: a missing benchmark of the same tier from the pool's own
  // cross-benchmark relation (linear, n >= 5): gpt-6-sol has no FactErr-new.
  assert.deepEqual(TABLE.capability.tiers.T1F.openai_codex.cells['gpt-6-sol@xhigh']['FactErr-new'], [8.485, 'x', 'FactErr-orig', 15]);
  assert.equal(TABLE.capability.relations.T1F.openai_codex['FactErr-new<-FactErr-orig'].n, 15);
  // Section 4.3.3: a missing tier from the nearest-difficulty tier of the
  // SAME skill in the same pool, never across skills: Codex publishes no C1
  // (C2 judges it), no W1 (W2) and no U3 (U1); Claude no T1F (T1); nothing
  // judges graduate science in Claude. Evidence 20261116 (owner order
  // 2026-11-16): Epoch AI's FrontierMath Tier 4 (task version 2.0.0, the
  // version of its Astra run) measures Codex math (T3M: Astra and Luna), and
  // Anthropic's Fable 5.2 page table confirms the WANDR values the base
  // corpus held as single-source chart readings (Fable 5.1 at max, the bar,
  // and Opus 5.5), so Claude's deep web research (U3) is measured: neither
  // tier is substituted any more.
  assert.deepEqual(TABLE.skills.substitutes, {anthropic_shared: {T1F: 'T1', T2: null},
    openai_codex: {C1: 'C2', U3: 'U1', W1: 'W2'}});
  const ev = (tiers, pool, model, effort, band, learned = null) => lawEvidence(TABLE, tiers, pool, model, effort, null, {band, learned});
  // Section 4.4: at the light band the deficit saturates at p_R(light, skill)
  // (0.99 with no ledger counts): list vs tuple, Sonnet 5.5 at medium is the
  // top model's result (GMMLU 88.5 inferred from max 92.1, three steps), at
  // low it is not; at the standard band the same cell's measured 5.5 points fail.
  const medium = ev(['T1', 'T1F'], 'anthropic_shared', 'claude-sonnet-5-5', 'medium', 'light');
  assert.deepEqual([medium.form, medium.inferred, medium.tiers],
    ['b', true, [['T1', 'pass', 'T1:GMMLU+1.01*'], ['T1F', 'pass', 'T1F<-T1:GMMLU+1.01*']]]);
  assert.equal(ev(['T1', 'T1F'], 'anthropic_shared', 'claude-sonnet-5-5', 'low', 'light').form, 'none');
  assert.deepEqual(ev(['T1', 'T1F'], 'anthropic_shared', 'claude-sonnet-5-5', 'medium', 'standard').tiers[0],
    ['T1', 'fail', 'T1:GMMLU+5.5*']);
  const pct = {alias: 'x', unit: 'pct', lower_better: false, ref: 94};
  const logit = p => Math.log(p / (1 - p)), sigmoid = x => 1 / (1 + Math.exp(-x));
  const saturated = (0.99 - sigmoid(logit(0.99) - (logit(0.94) - logit(0.885)))) * 100;
  assert.ok(Math.abs(lawDeficit(TABLE, pct, 88.5, 0.99).deficit - saturated) < 1e-9);
  assert.ok(saturated > 1 && saturated < 1.02); // 5.5 points at the standard band, 1.01 at light
  assert.deepEqual(lawDeficit(TABLE, pct, 88.5, null), {deficit: 5.5, tau: 1.2});
  // Rule E1 (lead decision 2026-11-17, section 4.4 applied to Elo): at the
  // light band an Elo gap saturates like a percentage one, its logit gap given
  // by the Elo (Bradley-Terry) model, gap = (Elo_ref - Elo_cell) ln(10) / 400,
  // the deficit in points against the percentage tau; standard and deep keep
  // the measured Elo deficit against the Elo tau (before E1: {deficit: 5, tau:
  // 6} at every band).
  const elo = {alias: 'e', unit: 'elo', lower_better: false, ref: 1735};
  const eloAt = gapElo => (0.99 - sigmoid(logit(0.99) - gapElo * Math.LN10 / 400)) * 100;
  assert.ok(Math.abs(lawDeficit(TABLE, elo, 1730, 0.99).deficit - eloAt(5)) < 1e-12);
  assert.equal(lawDeficit(TABLE, elo, 1730, 0.99).tau, 1.2);
  assert.ok(eloAt(5) > 0.028 && eloAt(5) < 0.03);
  assert.deepEqual(lawDeficit(TABLE, elo, 1730, null), {deficit: 5, tau: 6});
  // The light misread that moved light knowledge on Codex to Sol 6.1 at max:
  // Sol at max is 13.95 Elo below Astra on AA-Briefcase (2.3 tau before E1),
  // 0.08 points at light now; at medium (208.23 Elo below) 2.24 points, a
  // deficit E1 keeps (Sol 6.1's own measured Elo, far outside the noise).
  assert.ok(eloAt(13.95) < 0.09 && eloAt(13.95) > 0.07);
  assert.ok(eloAt(208.23) > 2.2 && eloAt(208.23) < 2.3);
  // Rule E2 (lead decision 2026-11-17, section 2's tau from measured noise):
  // a benchmark carrying a noise-floor tolerance (its source's published
  // per-score uncertainty, compiled) is judged against it, never below its
  // unit's tau; at the light band the floor is carried into points by the same
  // saturation (a raw deficit within the published noise stays within it), so
  // a floor whose light image is under the band's tau leaves that tau.
  // Lead decision D-A (2026-11-17, E2's scope): the floor decides admission
  // only. `tau` stays the unit's tau, the scale of every price (as before
  // E2); `floor`, present only where the published noise exceeds it, is the
  // admission tolerance.
  const noisyElo = {...elo, tolerance: 12};
  assert.deepEqual(lawDeficit(TABLE, noisyElo, 1720, null), {deficit: 15, tau: 6, floor: 12});
  assert.deepEqual([lawDeficit(TABLE, noisyElo, 1720, 0.99).tau, lawDeficit(TABLE, noisyElo, 1720, 0.99).floor], [1.2, undefined]);
  assert.deepEqual(lawDeficit(TABLE, {...pct, tolerance: 5}, 88.5, null), {deficit: 5.5, tau: 1.2, floor: 5});
  assert.deepEqual([lawDeficit(TABLE, {...pct, tolerance: 5}, 88.5, 0.99).tau, lawDeficit(TABLE, {...pct, tolerance: 5}, 88.5, 0.99).floor],
    [1.2, undefined]);
  assert.deepEqual(lawDeficit(TABLE, {...pct, tolerance: 0.5}, 88.5, null), {deficit: 5.5, tau: 1.2});
  const wide = {alias: 'y', unit: 'pct', lower_better: false, ref: 60, tolerance: 20};
  const floorAtLight = (0.99 - sigmoid(logit(0.99) - (logit(0.6) - logit(0.4)))) * 100;
  assert.ok(floorAtLight > 1.2);
  assert.equal(lawDeficit(TABLE, wide, 45, 0.99).tau, 1.2);
  assert.ok(Math.abs(lawDeficit(TABLE, wide, 45, 0.99).floor - floorAtLight) < 1e-12);
  assert.ok(lawDeficit(TABLE, wide, 41, 0.99).deficit < floorAtLight && lawDeficit(TABLE, wide, 39, 0.99).deficit > floorAtLight);
  assert.equal(lawDeficit(TABLE, {alias: 'f', unit: 'other:findings', lower_better: false, ref: 4}, 3, 0.99), null);
  // The anchor is learned per (band, skill): light knowledge requests the TOP
  // model fails half the time drop p_R to 0.54 and move list vs tuple to a
  // stronger cell (with every outcome at the reference, gap 0, the estimate
  // is the Laplace one, (n - f + w p0) / (n + w)).
  const atRef = new Map([['anchor|light|knowledge:answer|claude-fable-5-1@max', {runs: 20, failures: 10}]]);
  assert.deepEqual([lawAnchor(TABLE, 'light', 'knowledge'), lawAnchor(TABLE, 'standard', 'knowledge')], [0.99, null]);
  assert.ok(Math.abs(lawAnchor(TABLE, 'light', 'knowledge', atRef) - (10 + 2 * 0.99) / 22) < 1e-9);
  assert.equal(ev(['T1', 'T1F'], 'anthropic_shared', 'claude-sonnet-5-5', 'medium', 'light', atRef).form, 'none');
  assert.equal(ev(['T1', 'T1F'], 'anthropic_shared', 'claude-opus-5-5', 'max', 'light', atRef).form, 'b');
  // Review of 449: an outcome moves p_R only through the failure rate the
  // anchor IMPLIES for the row that ran, 1 - sigmoid(logit p_R - g), g its
  // capability gap on the skill's tiers (lawAnchorGap). The local model has
  // no gap: its REVAS-failed drafts never move p_R (they move its own p_fail).
  const local = new Map([['anchor|light|knowledge:answer|qwen3.5:9b@none', {runs: 1, failures: 1}]]);
  assert.equal(lawAnchorGap(TABLE, 'light', 'knowledge', 'answer', 'qwen3.5:9b', 'none'), null);
  assert.equal(lawAnchor(TABLE, 'light', 'knowledge', local), 0.99);
  // A failure of a cheaper row is partly explained by its own gap: p_R falls
  // less than if the reference had failed, and the light band stays looser
  // than the standard band (list vs tuple keeps a cell standard rejects).
  const g = lawAnchorGap(TABLE, 'light', 'knowledge', 'answer', 'claude-sonnet-5-5', 'medium');
  assert.ok(g > 0 && g < 1, `Sonnet medium's gap ${g}`);
  const cheap = new Map([['anchor|light|knowledge:answer|claude-sonnet-5-5@medium', {runs: 10, failures: 1}]]);
  const ref = new Map([['anchor|light|knowledge:answer|claude-fable-5-1@max', {runs: 10, failures: 1}]]);
  const pCheap = lawAnchor(TABLE, 'light', 'knowledge', cheap), pRef = lawAnchor(TABLE, 'light', 'knowledge', ref);
  assert.ok(Math.abs(pRef - (10 - 1 + 2 * 0.99) / 12) < 1e-9);
  assert.ok(pCheap > pRef && pCheap < 0.99, `${pCheap} vs ${pRef}`);
  // The estimate solves sum n_i (1 - sigmoid(L - g_i)) + w (1 - p) = sum f_i + w (1 - p0).
  const logitOf = p => Math.log(p / (1 - p)), sigmoidOf = x => 1 / (1 + Math.exp(-x));
  assert.ok(Math.abs(10 * (1 - sigmoidOf(logitOf(pCheap) - g)) + 2 * (1 - pCheap) - (1 + 2 * 0.01)) < 1e-9);
  // Ship 6 of 449 (lead decision D4): graduate science IS the knowledge skill
  // at the deep band, so Claude's missing T2 (no T2 score in its pool, the
  // reference included) is filled from its knowledge tiers (T1 + T1F; in
  // Claude's pool T1F's substitute is T1), every value marked inferred: on a
  // deep science request (T1 + T1F + T2) Opus 5.5 at xhigh is within tau
  // (GMMLU +0.9 points), as on T1 itself. The fill is the knowledge deficit,
  // never better, so adding the skill never makes a route cheaper: a row
  // failing T1 at deep fails the filled T2 too. A Codex row with no
  // comparable math score stays a residual gap: Sol's and Terra's Epoch
  // FrontierMath Tier 4 runs are task version 2.1.0, not the 2.0.0 of the
  // bar's (Astra's) run (owner order 2026-11-16, R3), so they hold no T3M
  // value while Astra and Luna do (Luna at max measured 41.5 points short).
  const science = ev(['T1', 'T1F', 'T2'], 'anthropic_shared', 'claude-opus-5-5', 'xhigh', 'deep');
  assert.deepEqual([science.form, science.gap, science.residual, science.tiers[2]], ['b', false, false, ['T2', 'pass', 'T2<-T1:MILU+1.1*']]);
  // Release 3c (H0'): Claude T1 rests on GMMLU and MILU (the MILU supersession);
  // the fill is the worse of the two, MILU, still within tau.
  const t2 = ev(['T2'], 'anthropic_shared', 'claude-opus-5-5', 'xhigh', 'deep');
  assert.deepEqual([t2.form, t2.inferred, t2.worst], ['b', true, ev(['T1'], 'anthropic_shared', 'claude-opus-5-5', 'xhigh', 'deep').worst]);
  assert.equal(ev(['T2'], 'anthropic_shared', 'claude-opus-5-5', 'low', 'deep').form, 'none');
  assert.deepEqual(lawJudgingTiers(TABLE, 'anthropic_shared', 'T2'), ['T1']);
  assert.deepEqual(lawJudgingTiers(TABLE, 'openai_codex', 'T2'), ['T2']);
  assert.deepEqual(lawJudgingTiers(TABLE, 'openai_codex', 'T3M'), ['T3M']);
  assert.equal(ev(['T1', 'T1F', 'T3M'], 'openai_codex', 'gpt-6.1-sol', 'max', 'deep').form, 'none');
  assert.deepEqual(ev(['T3M'], 'openai_codex', 'gpt-6-luna', 'max', 'deep').tiers, [['T3M', 'fail', 'T3M:FM-T4-Epoch+41.5']]);
  // The substituted tier: Luna on Codex C1 (judged on C2) at light; review 1
  // of round 5 (D4): a value judged on another tier is an inference, marked.
  // Review 2 of round 5 (D3): the DeepSWE bar is Astra max's own 73.23 (no
  // longer xhigh's 74.12). Evidence 20261116 adds FrontierCode 2.0 (FC2) to
  // Codex C2, and it binds: Luna at high is 2.86 points short even at light
  // (FC-Main alone had it 0.9 within tau).
  assert.deepEqual(ev(['C1'], 'openai_codex', 'gpt-6-luna', 'high', 'light').tiers, [['C1', 'fail', 'C1<-C2:FC2+2.86*']]);
  // No evidence is never evidence: a tier the pool cannot judge, a coverage
  // shortfall within tau (a gap, never evidence against). Since evidence
  // 20261116 every tier a reading reaches is judged in both pools, so the
  // unjudged example is a tier only the record carries (Codex T2V).
  assert.deepEqual(ev(['T2V'], 'openai_codex', 'gpt-6-luna', 'high', 'light').tiers, [['T2V', 'unpublished', null]]);
  const short = ev(['U1'], 'anthropic_shared', 'claude-sonnet-5-5', 'low', 'light');
  assert.deepEqual([short.form, short.gap, short.tiers[0][1]], ['none', true, 'short']);
  // Review 1 of round 5 (lead decision D4, section 4.3): a short tier is a
  // value (Sonnet 5.5 has U1 Toolathlon at every effort and lacks AutoB
  // only), never a residual gap; a residual gap is a skill the model has no
  // score anywhere in, in its pool (Sol and Terra on Codex math, above; ship
  // 6, D4: Claude's graduate science is filled from its knowledge tiers, no
  // longer residual).
  assert.equal(short.residual, false);
  assert.ok(Number.isFinite(short.worst));
  assert.deepEqual([science.residual, ev(['T3M'], 'openai_codex', 'gpt-6.1-sol', 'high', 'light').residual,
    ev(['T3M'], 'openai_codex', 'gpt-6-luna', 'high', 'light').residual], [false, true, false]);
  // Section 4.3.3 per cell: gpt-6-sol has no knowledge score on T1 but has T1F
  // (the same skill): T1 is filled from T1F, marked; Sol has no math score
  // anywhere in Codex: a residual gap, never filled from another skill.
  // Evidence 20261116 scores Luna's writing (Artificial Analysis leaderboard
  // Elo, Briefcase and GDPval), so Luna is no longer the writing example.
  const filled = ev(['T1'], 'openai_codex', 'gpt-6-sol', 'high', 'light');
  assert.equal(filled.residual, false);
  assert.match(filled.tiers[0][2], /^T1<-T1F:.*\*$/);
  const solMath = ev(['T3M'], 'openai_codex', 'gpt-6.1-sol', 'high', 'standard');
  assert.deepEqual([solMath.residual, solMath.tiers[0][1]], [true, 'unscored']);
  const lunaWrites = ev(['W2'], 'openai_codex', 'gpt-6-luna', 'high', 'standard');
  assert.deepEqual([lunaWrites.residual, lunaWrites.tiers[0][1]], [false, 'fail']);
  assert.equal(ev([], 'anthropic_shared', 'claude-opus-5-5', 'max', 'standard').form, 'none');
});

test('E[Q]: real quota per cost shape, priced at the derived exchange; p_fail inherited from the reference (corrections 1, 2)', () => {
  const row = (surface, model, effort) => ({surface, model, effort});
  const opus = lawQuota(TABLE, row('claude-chat', 'claude-opus-5-5', 'max'), 'answer');
  assert.equal(opus.basis, 'measured_os1_anchored');
  // Review of 447: every answer cell is priced on ONE common anchor (the
  // shape's OS-1 context, the output the model gives at that effort, never
  // less than at a lower one, times the cell's own measured premium), and a
  // higher effort never prices below a lower effort of the same model.
  const EFFORTS = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'];
  const groups = new Map();
  for (const [key, cell] of Object.entries(TABLE.quota)) {
    const group = key.slice(0, key.lastIndexOf('@'));
    if (!groups.has(group)) groups.set(group, []);
    groups.get(group).push(cell);
  }
  for (const [group, cells] of groups) {
    const sorted = cells.filter(c => c.answer).sort((a, b) => EFFORTS.indexOf(a.effort) - EFFORTS.indexOf(b.effort));
    for (let i = 1; i < sorted.length; i++) assert.ok(sorted[i].answer.usd >= sorted[i - 1].answer.usd, group + ' ' + sorted[i].effort);
  }
  const astraUltra = lawQuota(TABLE, row('codex', 'gpt-6-astra', 'ultra'), 'answer').usd;
  assert.ok(astraUltra >= lawQuota(TABLE, row('codex', 'gpt-6-astra', 'xhigh'), 'answer').usd, 'astra@ultra never below astra@xhigh');
  assert.ok(astraUltra * 0.1218 > lawQuota(TABLE, row('claude-chat', 'claude-fable-5-1', 'max'), 'answer').usd * 0.0362,
    'on the common anchor astra@ultra answers dearer than fable@max (OS-1\'s ultra turns were 217-token checks)');
  // OS-1's fable@low turns carried 496k input tokens: on the anchor fable@low is no dearer than fable@max.
  assert.ok(lawQuota(TABLE, row('claude-chat', 'claude-fable-5-1', 'low'), 'answer').usd <=
    lawQuota(TABLE, row('claude-chat', 'claude-fable-5-1', 'max'), 'answer').usd);
  assert.equal(TABLE.quota_anchors['openai:answer'].source, 'os1');
  // The agentic shape keeps build 447's measured median (its token columns omit sub-agent tokens).
  assert.equal(lawQuota(TABLE, row('claude', 'claude-opus-5-5', 'max'), 'agentic').basis, 'measured_os1');
  // The answer shape is every <= 2-call turn of the cell, whatever its realized
  // output (review of 447): one answer shape, and the agentic shape; build 448
  // adds the REVAS check and repair of a local draft on the answer anchor;
  // round 3 the cold repair of a draft a family's deterministic verifier
  // rejected (det_repair: the draft and the findings uncached, at a reference
  // that never saw them).
  assert.deepEqual(Object.keys(TABLE.quota['claude-chat:claude-opus-5-5@max']).filter(k => !['pool', 'model', 'effort', 'group'].includes(k)).sort(),
    ['agentic', 'answer', 'det_repair', 'repair', 'verify']);
  for (const cell of Object.values(TABLE.quota).filter(c => c.det_repair))
    assert.ok(cell.det_repair.usd >= cell.repair.usd && cell.det_repair.output === cell.answer.output, 'cold repair >= cached repair');
  assert.ok(lawQuota(TABLE, row('codex', 'gpt-6-astra', 'ultra'), 'agentic').usd >
    lawQuota(TABLE, row('codex', 'gpt-6-astra', 'ultra'), 'answer').usd);
  assert.deepEqual(lawQuota(TABLE, row('local', 'qwen3.5:9b', 'none'), 'answer'), {usd: 0, basis: 'local'});
  assert.equal(lawQuota(TABLE, row('codex', 'gpt-5.5', 'high'), 'answer'), null); // not on the price table
  // p_fail(c, family): judged runs of that model@effort in that law family; the
  // committed ledger has none attributed to a law family (every judged run
  // predates the law): every estimate is the Laplace prior 1/2, never pooled,
  // except small talk's local row, judged by Core's deterministic verifier on
  // the local model's real drafts (production small-talk prompt) of the
  // held-out sets' own requests (round 3, decision 1: the reference prior's
  // population; corpus drafts never enter the fit); review of round 3: only
  // those inside the verifier's request scope (51 of the 80).
  assert.deepEqual(TABLE.p_fail.cells, {'qwen3.5:9b@none|F1': {runs: 51, failures: 24, full: 0}});
  assert.deepEqual(TABLE.p_fail.deterministic[0].request_scope, {id: 'small_talk_request_v2', kept: 51, of: 80});
  assert.deepEqual(TABLE.p_fail.deterministic[0].population, ['B_heldout', 'C_heldout']);
  assert.deepEqual(TABLE.p_fail.deterministic.map(d => [d.key, d.verifier]), [['qwen3.5:9b@none|F1', 'no_claim_reply_v2']]);
  assert.ok(TABLE.p_fail.excluded.undispatched > 0 && TABLE.p_fail.excluded.unjudged > 0);
  const astra = row('codex', 'gpt-6-astra', 'ultra'), sol = row('codex', 'gpt-6.1-sol', 'medium');
  assert.equal(lawPFail(TABLE, sol, 'F5a'), 0.5);
  assert.equal(lawPFail(TABLE, sol, 'F5a', astra), 0.5); // inherited: the reference's own (the prior)
  // Correction 1: a row with evidence has its reference's p_fail until its own
  // judged runs move it, at the prior's weight (2).
  const keyed = {...TABLE, p_fail: compilePFail({schema: 4, through_ms: null, excluded: {}, cells: [
    {model: 'gpt-6-astra', effort: 'ultra', family: 'F5a', runs: 18, failures: 1},
    {model: 'gpt-6.1-sol', effort: 'medium', family: 'F5a', runs: 8, failures: 1}]}, {laplace: {failures: 1, runs: 2}})};
  assert.equal(lawPFail(keyed, astra, 'F5a'), 0.1); // the reference: (1 + 1) / (18 + 2)
  assert.equal(lawPFail(keyed, row('codex', 'gpt-6-luna', 'low'), 'F5a', astra), 0.1); // no own runs: the reference's
  assert.ok(Math.abs(lawPFail(keyed, sol, 'F5a', astra) - (1 + 2 * 0.1) / (8 + 2)) < 1e-12);
  assert.equal(lawPFail(keyed, sol, 'F5a'), 0.2); // its own Laplace estimate (no evidence: the local row's rule)
  assert.equal(lawPFail(keyed, sol, 'F6-code', astra), 0.5); // another family: the reference's prior there
  assert.equal(lawPFail(keyed, row('claude', 'claude-opus-5-5', 'max'), 'F4'), lawPFail(keyed, row('claude-chat', 'claude-opus-5-5', 'max'), 'F4'));
  // E[Q] = Q·price + p_fail·Q(repair)·price(repair pool).
  assert.equal(lawExpectedQuota({q: 0.01, price: 2, pFail: 0.25, escalationQ: 0.04, escalationPrice: 0.5}), 0.025);
  // The pool exchange (correction 2): max over open windows of ttr / remaining.
  const now = 1_800_000_000_000, week = 10080, h = 3_600_000;
  const at = (windows, ageMS = 0, validMS = 600_000) => ({routing_law: {pools: {anthropic_shared:
    {observed_at_ms: now - ageMS, valid_until_ms: now - ageMS + validMS, windows}}}});
  const w = (used, hoursLeft, minutes = week) => ({used_percent: used, resets_at_ms: now + hoursLeft * h, window_minutes: minutes});
  assert.equal(lawPoolPrice(at([w(50, 84)]), 'anthropic_shared', now).price, 1); // on pace
  assert.ok(Math.abs(lawPoolPrice(at([w(89, 0.8 * 168)]), 'anthropic_shared', now).price - 0.8 / 0.11) < 1e-9); // scarce: 7.27
  assert.ok(Math.abs(lawPoolPrice(at([w(40, 0.1 * 168)]), 'anthropic_shared', now).price - 0.1 / 0.6) < 1e-9); // plentiful
  const binding = lawPoolPrice(at([w(10, 1, 300), w(95, 67)]), 'anthropic_shared', now);
  assert.equal(binding.window_minutes, week); // the weekly window is the unit (67/168 / 0.05)
  // Review of 447: only the unit (weekly) window is priced, never a session
  // window's ttr/remaining on a weekly unit; a session window only blocks when exhausted.
  const session = lawPoolPrice(at([w(90, 4, 300), w(20, 160)]), 'anthropic_shared', now);
  assert.equal(session.window_minutes, week);
  assert.ok(Math.abs(session.price - (160 / 168) / 0.8) < 1e-9);
  assert.equal(lawPoolPrice(at([w(100, 4, 300), w(20, 160)]), 'anthropic_shared', now).price, Infinity);
  assert.equal(lawPoolPrice(at([w(100, 50)]), 'anthropic_shared', now).price, Infinity); // exhausted: cannot be drawn
  // Stale (past valid_until): each window not yet reset at its last share left
  // with the whole window ahead; a probe that failed never prices a pool last
  // seen scarce at pace (review of 447): Claude at 5%, 11 minutes old: 20.
  const stale = lawPoolPrice(at([w(95, 50)], 660_000), 'anthropic_shared', now, null);
  assert.ok(Math.abs(stale.price - 20) < 1e-9);
  assert.equal(stale.basis, 'stale_window_whole_window_ahead');
  assert.ok(stale.price > lawPoolPrice(at([w(95, 50)]), 'anthropic_shared', now).price, 'never below its fresh price');
  assert.equal(lawPoolPrice(at([w(100, 50)], 660_000), 'anthropic_shared', now).price, Infinity);
  assert.equal(lawPoolPrice(at([w(50, 84)], 700_000), 'anthropic_shared', now, 0.4).price, 2);
  // Every window reset since: the row's remaining share, the whole window ahead.
  assert.equal(lawPoolPrice(at([w(50, -1)]), 'anthropic_shared', now, 0.5).price, 2);
  assert.equal(lawPoolPrice({}, 'openai_codex', now, 0.6).price, 1 / 0.6);
  assert.deepEqual([lawPoolPrice({}, 'openai_codex', now).price, lawPoolPrice({}, 'openai_codex', now).basis], [1, 'no_quota_evidence_pace']);
  // The table declares the formula; it carries no 1:1 or threshold constant.
  assert.equal(TABLE.headroom_threshold, undefined);
  assert.match(TABLE.exchange.formula, /ttr \/ remaining/);
});

test('p_fail evidence: only judged runs of a law family count; undispatched and unjudged attempts are no evidence', () => {
  const line = record => JSON.stringify({schema: 1, route_kind: 'law', escalated: false, model: 'm', effort: 'high',
    verifier_outcome: 'not_registered', settled_at_ms: 100, ...record});
  const ledger = snapshotLedger(Buffer.from([
    line({law: {family: 'F4'}, check_outcome: 'screen_pass'}), line({law: {family: 'F4'}, check_outcome: 'screen_fail',
      escalation_outcome: 'escalated'}), line({law: {family: 'F4'}, attempt_state: 'completed'}),
    line({law: {family: 'F4'}, attempt_state: 'verified_not_dispatched'}), line({route_kind: 'tier', check_outcome: 'pass'}),
    line({law: {family: 'F2'}, attempt_state: 'ladder_not_returned'}), line({escalated: true, law: {family: 'F4'}, check_outcome: 'pass',
      settled_at_ms: 300}),
    // DESIGN-9: a 449 receipt names its band and skills (the anchors), an
    // older one is read from its reading; an owner correction is a failure.
    line({law: {family: 'F4', band: 'light', skills: ['knowledge:answer', 'tools:web_research']}, check_outcome: 'screen_pass',
      owner_correction: true, settled_at_ms: 200}),
    line({law: {family: 'F2', reading: {task_type: 'explain', difficulty: 'light', needs_tools: 'none', domain: 'coding'}},
      check_outcome: 'screen_pass', settled_at_ms: 210}),
    line({law: {family: 'F1', band: 'light', skills: [], owner_judged: true}, surface: 'local', model: 'qwen3.5:9b', effort: 'none',
      check_outcome: 'screen_pass', settled_at_ms: 220}),
    line({law: {family: 'F1', band: 'light', skills: [], owner_judged: true}, surface: 'local', model: 'qwen3.5:9b', effort: 'none',
      check_outcome: 'screen_pass', owner_correction: true, settled_at_ms: 230})
  ].join('\n')));
  assert.deepEqual(ledger.excluded, {undispatched: 1, unjudged: 1, no_law_family: 1, local_screen_only: 1});
  // Round 3: a failure's class: no deliverable draft (not returned, a failed
  // screen) is 'full'.
  assert.deepEqual(ledger.cells, [{model: 'm', effort: 'high', family: 'F2', runs: 2, failures: 1, full: 1},
    {model: 'm', effort: 'high', family: 'F4', runs: 3, failures: 2, full: 1},
    {model: 'qwen3.5:9b', effort: 'none', family: 'F1', runs: 1, failures: 1, full: 0}]);
  assert.deepEqual(ledger.screen.cells, [{key: 'm@high', runs: 5, failures: 2, shadow: 0},
    {key: 'qwen3.5:9b@none', runs: 2, failures: 0, shadow: 0}]);
  // DESIGN-9 section 3: the anchors p_R(band, skill), once per skill, keyed
  // by its variant and the row that ran (review of 449: Core lawAnchor reads
  // the failure rate the anchor implies for that row). Ship round of 449: an
  // older receipt whose reading names no skill is never guessed knowledge
  // (the null-skill rule is gone): it counts for no skill.
  assert.deepEqual(ledger.anchors.cells, [
    {band: 'light', skill: 'knowledge', variant: 'answer', model: 'm', effort: 'high', runs: 1, failures: 1},
    {band: 'light', skill: 'tools', variant: 'web_research', model: 'm', effort: 'high', runs: 1, failures: 1}]);
  // Section 4.8: the owner-judged outcomes of subjective requests.
  assert.deepEqual(ledger.owner_judged.cells, [{key: 'qwen3.5:9b@none|F1', runs: 2, failures: 1}]);
  assert.equal(ledger.schema, 6);
  assert.equal(ledger.through_ms, 300);
  // A cutoff keeps an earlier snapshot's window.
  assert.equal(snapshotLedger(Buffer.from(line({law: {family: 'F4'}, check_outcome: 'screen_pass', settled_at_ms: 500})), {through: 400})
    .through_ms, null);
  // Review of 449: the owner's corrections (Core's owner-corrections.jsonl)
  // mark their attempts failed in the window; a correction made after the
  // window's last record is Core's live learning, never the snapshot's.
  const corrections = [{schema: 1, task_id: 't', attempt_ids: ['a1'], corrected_at_ms: 250},
    {schema: 1, task_id: 't', attempt_ids: ['a2'], corrected_at_ms: 900}].map(e => JSON.stringify(e)).join('\n');
  const owned = snapshotLedger(Buffer.from([
    line({attempt_id: 'a1', law: {family: 'F1', band: 'light', skills: [], owner_judged: true}, surface: 'local', model: 'qwen3.5:9b',
      effort: 'none', check_outcome: 'screen_pass', settled_at_ms: 220}),
    line({attempt_id: 'a2', law: {family: 'F1', band: 'light', skills: [], owner_judged: true}, surface: 'local', model: 'qwen3.5:9b',
      effort: 'none', check_outcome: 'screen_pass', settled_at_ms: 230}),
    line({attempt_id: 'a3', law: {family: 'F4'}, check_outcome: 'screen_pass', settled_at_ms: 300})].join('\n')),
  {corrections: Buffer.from(corrections)});
  assert.deepEqual(owned.owner_judged.cells, [{key: 'qwen3.5:9b@none|F1', runs: 2, failures: 1}]);
  assert.equal(owned.source.corrections.applied, 1);
  // The committed snapshot: 20261101's window (its judged runs and screens
  // unchanged), with no anchor, owner-judged count or correction yet.
  const committed = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-ledger-20261103.json'), 'utf8'));
  const before = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-ledger-20261101.json'), 'utf8'));
  assert.deepEqual([committed.cells, committed.screen, committed.excluded, committed.through_ms],
    [before.cells, before.screen, before.excluded, before.through_ms]);
  assert.deepEqual([committed.schema, committed.anchors.cells, committed.owner_judged.cells, committed.source.cutoff_ms,
    committed.source.corrections], [6, [], [], before.through_ms, null]);
});

test('build 448 p_fail rule (Core lawJudgedOutcome): a local draft counts only by its REVAS check, the check record judges the draft', () => {
  const base = {schema: 1, route_kind: 'law', escalated: false, verifier_outcome: 'not_registered', law: {family: 'F2'}, settled_at_ms: 10};
  const local = {...base, surface: 'local', model: 'qwen3.5:9b', effort: 'none'};
  // Live q2 on 447: a factual error passed the structural screen: no verdict.
  assert.deepEqual(lawJudgedOutcome({...local, check_outcome: 'screen_pass'}), {excluded: 'local_screen_only'});
  assert.deepEqual(lawJudgedOutcome({...local, attempt_state: 'revas_check_pending'}), {excluded: 'unjudged'});
  // An empty local draft is a structural failure of the local row.
  assert.equal(lawJudgedOutcome({...local, attempt_state: 'ladder_not_returned', check_outcome: 'screen_fail'}).failed, true);
  // The check record (the judge's row) is the draft's judged outcome, never the judge's.
  const check = {...base, surface: 'claude-chat', model: 'claude-opus-5-5', effort: 'max', attempt_state: 'revas_check_returned',
    revas: {role: 'check', family: 'F2', draft_model: 'qwen3.5:9b', draft_effort: 'none'}};
  assert.deepEqual(lawJudgedOutcome({...check, check_outcome: 'revas_fail'}),
    {key: 'qwen3.5:9b@none|F2', model: 'qwen3.5:9b', effort: 'none', family: 'F2', failed: true});
  assert.equal(lawJudgedOutcome({...check, check_outcome: 'revas_pass'}).failed, false);
  assert.deepEqual(lawJudgedOutcome({...check, check_outcome: 'revas_no_verdict'}), {excluded: 'unjudged'});
  // The repair is an escalated attempt: never a descent.
  assert.equal(lawJudgedOutcome({...check, route_kind: 'reference', escalated: true, revas: {role: 'repair'}}), null);
  // A cloud descent keeps its screen verdict (its verifier is the screen).
  assert.equal(lawJudgedOutcome({...base, surface: 'claude-chat', model: 'claude-opus-5-5', effort: 'medium',
    check_outcome: 'screen_pass'}).failed, false);
  // Live learning adds only records after the table's snapshot.
  const learned = lawLearnedPFail([JSON.stringify({...check, check_outcome: 'revas_fail', settled_at_ms: 5}),
    JSON.stringify({...check, check_outcome: 'revas_pass', settled_at_ms: 50}),
    JSON.stringify({...check, check_outcome: 'revas_pass', settled_at_ms: 60})].join('\n'), 10);
  assert.deepEqual(learned.get('qwen3.5:9b@none|F2'), {runs: 2, failures: 0});
  const localRow = {surface: 'local', model: 'qwen3.5:9b', effort: 'none'};
  assert.equal(lawPFail(TABLE, localRow, 'F2'), 0.5);
  assert.equal(lawPFail(TABLE, localRow, 'F2', null, learned), 1 / 4);
});

test('step 1: the family is the reading through the table\'s first-match rules (its shape and tool need, never its tiers)', () => {
  // Review of 449: the reader names the skills (the family's subject clauses
  // read them; the domain is no longer read under the law).
  const r = (task_type, difficulty, needs_tools, skills = null, intent) =>
    ({task_type, difficulty, needs_tools, domain: 'general', ...(skills ? {skills} : {}), ...(intent ? {intent} : {})});
  assert.equal(lawFamily(null), 'U');
  assert.equal(lawFamily(r('chat', 'light', 'none', null, 'self_test')), 'F10');
  // Owner order 2026-11-04: the dedicated intent call's check_in on the
  // ask-back's shape is the local check-in (F15); a reading that names a
  // fact-domain skill (medicine) never is (lead decision D7), nor is any
  // other shape.
  assert.equal(lawFamily(r('chat', 'light', 'none', ['knowledge'], 'check_in')), 'F15');
  assert.equal(lawFamily(r('explain', 'light', 'none', ['knowledge'], 'check_in')), 'F15');
  assert.equal(lawFamily(r('chat', 'light', 'none', null, 'check_in')), 'F15');
  assert.equal(lawFamily(r('chat', 'light', 'none', ['medicine'], 'check_in')), 'F1');
  assert.equal(lawFamily(r('explain', 'light', 'none', ['knowledge', 'medicine'], 'check_in')), 'F2');
  assert.equal(lawFamily(r('chat', 'standard', 'none', ['knowledge'], 'check_in')), 'F4');
  assert.equal(lawFamily(r('chat', 'light', 'current_facts', ['web_research'], 'check_in')), 'F5a');
  assert.equal(lawNamesFactDomain(TABLE, r('chat', 'light', 'none', ['medicine'])), true);
  assert.equal(lawNamesFactDomain(TABLE, r('chat', 'light', 'none', ['knowledge'])), false);
  assert.equal(lawFamily(r('chat', 'light', 'none')), 'F1');
  assert.equal(lawFamily(r('explain', 'light', 'none', ['knowledge'])), 'F2');
  assert.equal(lawFamily(r('explain', 'standard', 'none', ['science'])), 'F4');
  assert.equal(lawFamily(r('explain', 'standard', 'none', ['math'])), 'F4m');
  assert.equal(lawFamily(r('explain', 'light', 'current_facts', ['web_research'])), 'F5a');
  assert.equal(lawFamily(r('explain', 'deep', 'current_facts', ['knowledge'])), 'F5b');
  assert.equal(lawFamily(r('action', 'standard', 'execution', ['coding'])), 'F7');
  assert.equal(lawFamily(r('design', 'deep', 'workspace', ['coding'])), 'F6-code');
  assert.equal(lawFamily(r('write', 'standard', 'none', ['writing_deliverable'])), 'F13');
  assert.equal(lawFamily(r('action', 'standard', 'execution', ['tool_automation'])), 'F8');
  assert.equal(lawFamily(r('action', 'standard', 'execution', ['tool_gui'])), 'F8');
  assert.equal(lawFamily(r('explain', 'standard', 'workspace', ['writing_document'])), 'F3x');
  // DESIGN-9: a family carries its shape and tool need; its tiers are the
  // reading's skills at its band; U (every skill at every band) and F10 name
  // their own; F1 no longer does (review of 449: only a subjective request
  // in scope has none).
  assert.deepEqual([TABLE.families.F8.tier_basis, TABLE.families.F8.tiers, TABLE.families.F8.shape], ['skills', undefined, 'agentic']);
  assert.deepEqual(lawTiers(TABLE, 'F8', r('action', 'standard', 'execution', ['tool_automation'])), ['U1']);
  assert.deepEqual(lawTiers(TABLE, 'F3x', r('explain', 'standard', 'workspace', ['writing_document'])), ['W1']);
  assert.deepEqual(Object.entries(TABLE.families).filter(([, f]) => Array.isArray(f.tiers)).map(([id, f]) => [id, f.tier_basis]),
    [['F10', 'policy'], ['F15', 'policy'], ['U', 'every_skill']]);
});

test('DESIGN-9 step 1: the skills the reader names map to tiers by skill and band, never \'always\'', () => {
  const r = (task_type, difficulty, needs_tools, skills = null) =>
    ({task_type, difficulty, needs_tools, domain: 'general', ...(skills ? {skills} : {})});
  const tiers = (reading, agentic = false, family = lawFamily(reading)) => lawTiers(TABLE, family, reading, agentic);
  const skills = (reading, agentic = false) => lawSkills(TABLE.skills, reading, {agentic})
    .map(({skill, variant}) => skill + ':' + variant);
  assert.deepEqual([...LAW_READ_SKILLS], ['knowledge', 'science', 'medicine', 'math', 'hard_reasoning', 'coding',
    'writing_document', 'writing_deliverable', 'tool_automation', 'tool_gui', 'web_research']);
  // Knowledge or fact answers: T1 + T1F at every band (a programming concept
  // the reader calls knowledge: DESIGN-9's light example list vs tuple).
  assert.deepEqual(tiers(r('explain', 'light', 'none', ['knowledge'])), ['T1', 'T1F']);
  assert.deepEqual(skills(r('explain', 'light', 'none', ['knowledge'])), ['knowledge:answer']);
  assert.deepEqual(tiers(r('explain', 'standard', 'none', ['science'])), ['T1', 'T1F']); // Schrödinger: no T2 below deep
  // Graduate science T2 at the deep band only; medicine T2P for a medical
  // reading only (no T2P 'always'): reachable now the reader names it.
  assert.deepEqual(tiers(r('explain', 'deep', 'none', ['science'])), ['T1', 'T1F', 'T2']);
  assert.deepEqual(tiers(r('explain', 'light', 'none', ['medicine'])), ['T1', 'T1F', 'T2P']);
  assert.deepEqual(tiers(r('explain', 'standard', 'none', ['knowledge'])), ['T1', 'T1F']);
  // Math T3M at every band, with knowledge when the reader names both.
  assert.deepEqual(tiers(r('explain', 'light', 'none', ['math'])), ['T3M']);
  assert.deepEqual(tiers(r('design', 'deep', 'none', ['math'])), ['T3M']);
  assert.deepEqual(tiers(r('explain', 'standard', 'none', ['knowledge', 'math'])), ['T1', 'T1F', 'T3M']);
  // Coding: C1 light, C2 standard, C3 deep. Execution cost shape is
  // independent: only a deep design/write may use long_agentic. These are
  // mechanical policy expectations, not empirical task-quality labels.
  assert.deepEqual(tiers(r('action', 'light', 'workspace', ['coding'])), ['C1']);
  assert.deepEqual(tiers(r('action', 'standard', 'execution', ['coding'])), ['C2']);
  assert.deepEqual(tiers(r('action', 'deep', 'execution', ['coding'])), ['C3']);
  assert.deepEqual(tiers(r('design', 'standard', 'workspace', ['coding']), true), ['C2']);
  assert.deepEqual(tiers(r('write', 'light', 'execution', ['coding']), true), ['C1']);
  assert.deepEqual(tiers(r('design', 'deep', 'workspace', ['coding']), true), ['C3']);
  assert.deepEqual(tiers(r('design', 'standard', 'none', ['coding']), false), ['C2']);
  // Writing: W1 for work on a supplied text (summary, edit, translation,
  // analysis), W2 for a new deliverable; a task type never decides it
  // (review of 449: an edit read 'write' is still W1).
  assert.deepEqual(tiers(r('write', 'light', 'none', ['writing_document'])), ['W1']);
  assert.deepEqual(tiers(r('explain', 'standard', 'workspace', ['writing_document'])), ['W1']);
  assert.deepEqual(tiers(r('write', 'standard', 'none', ['writing_deliverable'])), ['W2']);
  assert.deepEqual(tiers(r('write', 'deep', 'none', ['writing_document', 'writing_deliverable'])), ['W2']);
  // Tools: U1 automation, U2 GUI (reachable), web research U1 (U3 deep); the
  // current-facts need is a fact answer found on the web (DESIGN-9 example L).
  assert.deepEqual(tiers(r('action', 'standard', 'execution', ['tool_automation'])), ['U1']);
  assert.deepEqual(tiers(r('action', 'standard', 'execution', ['tool_gui'])), ['U2']);
  assert.deepEqual(tiers(r('explain', 'light', 'current_facts', ['knowledge'])), ['T1', 'T1F', 'U1']);
  assert.deepEqual(tiers(r('explain', 'deep', 'current_facts', ['web_research'])), ['T1', 'T1F', 'U3']);
  // Hard reasoning T3 only when the reader names it: a design task alone is
  // never hard reasoning (review of 449: a meal plan or a trip plan read
  // 'design' stays a knowledge answer).
  assert.deepEqual(tiers(r('design', 'deep', 'none', ['science', 'hard_reasoning'])), ['T1', 'T1F', 'T2', 'T3']);
  assert.deepEqual(tiers(r('design', 'light', 'none', ['knowledge'])), ['T1', 'T1F']);
  // Skills NOT read (a model that reads none, an answer off the skills'
  // schema) are never guessed: the skill rules name nothing for them, and
  // Core reads them from the reader's held-out confusion (lawReaderHypotheses;
  // round 5 of 449, D1: the task type's most probable skill, every other
  // skill a hypothesis weighed at its measured probability), every skill
  // with no probability for a reader the confusion has not measured.
  assert.deepEqual(tiers(r('chat', 'light', 'none')), []);
  assert.deepEqual(tiers(r('explain', 'standard', 'none')), []);
  const reader = TABLE.reader.models['qwen3.5:9b'];
  const w = TABLE.reader.weight, root = TABLE.reader.prior.failures / TABLE.reader.prior.runs;
  const est = (k, n, parent) => (k + w * parent) / (n + w);
  const taskRow = reader.task_skills.explain;
  // Review 1 of round 5: the parent is the readings outside the row (each
  // reading counted once).
  const taskP = Object.fromEntries(LAW_READ_SKILLS.map(s => [s, est(taskRow.true[s] ?? 0, taskRow.n,
    est((reader.task_total[s] ?? 0) - (taskRow.true[s] ?? 0), reader.task_items - taskRow.n, root))]));
  const top = LAW_READ_SKILLS.reduce((best, s) => taskP[s] > taskP[best] + 1e-12 ? s : best, LAW_READ_SKILLS[0]);
  const missing = lawReaderHypotheses(TABLE, 'local_llm:qwen3.5:9b', r('explain', 'standard', 'none'));
  assert.deepEqual(missing.skills, [top]);
  for (const s of LAW_READ_SKILLS.filter(x => x !== top))
    for (const band of ['light', 'standard', 'deep']) {
      const h = missing.list.find(x => x.kind === 'skill' && x.skill === s && x.band === band);
      const pBand = missing.list.find(x => (x.kind === 'read' || x.kind === 'band') && x.band === band).p;
      assert.ok(Math.abs(h.p - pBand * taskP[s]) < 1e-12, 'every other skill is weighed: ' + s + '@' + band);
    }
  const unmeasured = lawReaderHypotheses(TABLE, 'local_llm:qwen9:1b', r('design', 'standard', 'none'));
  assert.deepEqual([unmeasured.bands, unmeasured.skills, unmeasured.basis, unmeasured.measured],
    [['standard', 'light', 'deep'], [...LAW_READ_SKILLS], 'reader_unmeasured', false]);
  assert.ok(unmeasured.list.every(h => h.p === null && !('material' in h)));
  // A subjective request in scope has no skill (lawSubjective); U is every
  // skill's tiers at every band; P (the owner's reference words) judges nothing.
  assert.deepEqual(lawTiers(TABLE, 'F1', r('chat', 'light', 'none'), false, true), []);
  assert.deepEqual(lawSkills(TABLE.skills, r('chat', 'light', 'none'), {subjective: true}), []);
  assert.deepEqual(lawTiers(TABLE, 'U', null), ['C1', 'T1', 'C2', 'T1F', 'T2', 'T2P', 'U1', 'U2', 'W1', 'C3', 'T3', 'T3M', 'U3', 'W2']);
  assert.deepEqual(lawTiers(TABLE, 'P', r('explain', 'standard', 'none', ['science'])), []);
  // Nothing is 'always'; a rule names a known skill and reading value.
  const policy = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8'));
  assert.equal(policy.conditions, undefined);
  assert.ok(!JSON.stringify(TABLE.families).includes('always') && !JSON.stringify(TABLE.skills.rules).includes('always'));
  assert.throws(() => compileSkills({...policy, skill_rules: [{skill: 'knowledge', variant: 'answer', when: {skills: ['dance']}}]},
    JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261029.json'), 'utf8')), {tiers: {}}), /bad skill rule key/);
  // A cell judged on the request's tiers: sol@medium fails Codex's C2 on
  // DeepSWE. Round 5 of 449 (lead decision D3, policy
  // reference_score_inference 'measured', DESIGN-9 section 4.3): the bar is
  // the reference's best MEASURED score, never stepped up above a measured
  // effort (Fable 5.1's SWE-Pro478 and C3 FC-Ext are measured below max
  // only: its medium FC-Ext is the bar); Opus 5.5 at medium and high passes
  // every published Claude C2 benchmark, and at max C2 and C3 together.
  assert.equal(policy.reference_score_inference.rule, 'measured');
  assert.equal(lawEvidence(TABLE, ['C2', 'C3'], 'openai_codex', 'gpt-6.1-sol', 'medium', null, {band: 'standard'}).form, 'none');
  assert.equal(lawEvidence(TABLE, ['C2'], 'anthropic_shared', 'claude-opus-5-5', 'medium', null, {band: 'standard'}).form, 'b');
  assert.equal(lawEvidence(TABLE, ['C2'], 'anthropic_shared', 'claude-opus-5-5', 'high', null, {band: 'standard'}).form, 'b');
  assert.equal(lawEvidence(TABLE, ['C2', 'C3'], 'anthropic_shared', 'claude-opus-5-5', 'max', null, {band: 'standard'}).form, 'b');
  const fcExt = TABLE.capability.tiers.C3.anthropic_shared.benchmarks.find(b => b.alias === 'FC-Ext');
  assert.ok(Math.abs(fcExt.ref - 63.6) < 1e-9, 'FC-Ext bar: Fable 5.1 medium as measured');
  const swe478 = TABLE.capability.tiers.C2.anthropic_shared.benchmarks.find(b => b.alias === 'SWE-Pro478');
  assert.ok(Math.abs(swe478.ref - 92.3) < 1e-9, 'SWE-Pro478 bar: Fable 5.1 high as measured');
});

// ---- The engine on the owner's own catalogs. -------------------------------
test('every fixture question (16 owner questions, 14 DESIGN-9 examples) routes to the law\'s recorded output, with a receipt for every candidate and the band, skills and tiers that chose it', () => {
  for (const q of OWNER.questions) {
    if (q.pending) continue;
    const catalog = lawOf(q);
    const routed = routeOf(q.request, catalog);
    assert.equal(routed.route, q.expected_route, `#${q.n} ${q.request}`);
    if (routed.kind === 'calculator') continue;
    const receipt = routed.law;
    assert.equal(receipt.policy, 'law_447');
    assert.equal(receipt.table, ROUTING_LAW_TABLE_SHA256.slice(0, 16));
    assert.equal(receipt.family, q.expected_family, `#${q.n}`);
    if (routed.kind === 'ask_back') continue;
    assert.deepEqual(receipt.reading, lawOf(q).routing_law.reading);
    // DESIGN-9: the receipt names the band and the skills that chose the
    // tiers (never a family list, never 'always').
    assert.equal(receipt.schema, 2);
    assert.deepEqual([receipt.band, receipt.skills, receipt.tiers], [q.expected_band, q.expected_skills, q.expected_tiers], `#${q.n}`);
    // The argmin is the bound row, and no admissible candidate is cheaper.
    assert.equal(receipt.argmin, routed.route);
    const admissible = receipt.candidates.filter(([, , , eq, excluded]) => excluded === null && eq !== null);
    assert.ok(admissible.length >= 1);
    assert.equal(receipt.eq, Math.min(...admissible.map(([, , , eq]) => eq)), `#${q.n}`);
    for (const [key, form, quota, eq, excluded] of receipt.candidates) {
      assert.match(key, /^[a-z-]+:[a-z0-9.:-]+@[a-z]+$/);
      // Build 448: owner_order is gone; a local row starts only as a REVAS
      // verified start ('v:' its judge) or is admitted by an audit ('c:'), by
      // its family's deterministic verifier ('a:' its id) or, DESIGN-9
      // section 4.8, by the owner as judge of a subjective request ('o:owner').
      assert.match(form, /^(?:reference|b:.+|c:audit-[a-f0-9]{12}|a:[a-z0-9_]+|o:owner|v:(?:none|[a-z-]+:[a-z0-9.:-]+@[a-z]+)|x:.*)$/);
      // (Receipt values are rounded to 1e-6: a reference's E[Q] is exactly Q x rate.)
      assert.ok(excluded === null ? Number.isFinite(eq) && eq >= quota * lawRowRate(catalog, TABLE, catalog.candidates.find(c => lawKey(c) === key), clockOf(catalog), .6).rate - 2e-6 || key.startsWith('local') : eq === null, `#${q.n} ${key}`);
    }
    // The derived exchange of each pool is in every receipt (correction 2).
    for (const rate of Object.values(receipt.rates)) assert.ok(rate.rate === 'exhausted' || rate.rate > 0);
    assert.match(routed.reason, /;law_rate_(?:claude|codex)\.legacy_/);
    assert.match(routed.reason, /;law_policy_447;law_design_9;/);
    assert.match(routed.reason, new RegExp(`;law_family_${q.expected_family};law_band_${q.expected_band ?? 'none'};`));
    assert.ok(routed.reason.length <= 1024, `#${q.n} reason ${routed.reason.length} chars`);
  }
});

test('a law route below its reference carries one escalation to its own pool\'s reference; its basis is law:<family>', () => {
  const q = question(11); // local-first light explanation (read as science: a row below the reference stays admissible)
  const routed = routeOf(q.request, lawAs(q, ['science']));
  assert.equal(routed.kind, 'law');
  assert.equal(routed.ladder.admitted_by, 'routing_law');
  assert.equal(routed.ladder.family, 'F2');
  assert.match(routed.reason, /;local_model$/);
  assert.equal(routed.basis, 'law:F2');
  assert.equal(deliveryBasisOf({routeClass: 'standard', routeKind: 'law', ladder: {...routed.ladder, escalated: false},
    reason: routed.reason}), 'law:F2');
  assert.equal(deliveryBasisOf({routeClass: 'standard', routeKind: 'reference', ladder: {...routed.ladder, escalated: true},
    reason: routed.reason}), 'reference_escalated');
  // A forged family token or ladder is unclassified.
  assert.equal(deliveryBasisOf({routeClass: 'standard', routeKind: 'law', ladder: {...routed.ladder, family: 'F4'},
    reason: routed.reason}), 'unclassified');
});

test('rollback: without routing_law (routing_policy=law_446) every owner question keeps its build 446 route', () => {
  for (const q of OWNER.questions) {
    if (q.pending) continue;
    assert.equal(routeOf(q.request, q.catalog).route, q.route_446, `#${q.n}`);
    if (q.recorded_446) assert.equal(q.route_446, q.recorded_446.replace(/\/(?=[^/]*$)/, '@'), `#${q.n} recorded`);
    // A catalog whose host was built against another table never runs the
    // law: build 446's path, which (no capability routes under the law's
    // host) binds the pool reference or 446's local/graded/certified rows.
    const stale = lawOf(q, c => ({...c, routing_law: {...c.routing_law, table_sha256: sha('another table')}}));
    if (q.expected_route.startsWith('calculator')) continue;
    const routed = routeOf(q.request, stale);
    assert.ok(!/;(?:route_law|admitted_law_|law_policy_447)/.test(routed.reason ?? ''), `#${q.n} stale: ${routed.reason}`);
    assert.equal(routed.law ?? null, null, `#${q.n} stale`);
  }
});

test('the derived exchange: a scarce pool is priced up by its own windows, never switched off; an exhausted one cannot be drawn', () => {
  const q = question(6); // a writer (read as a design in medicine: Claude's opus@max below its reference)
  const at = c => clockOf(c);
  const pooled = (claude, codex) => lawAs(q, ['medicine'], {}, c => ({...c, routing_law: {...c.routing_law, pools: {
    anthropic_shared: {observed_at_ms: at(c) - 1000, valid_until_ms: at(c) + 600_000,
      windows: [{used_percent: claude, resets_at_ms: at(c) + 0.4 * 7 * 86_400_000, window_minutes: 10080}]},
    openai_codex: {observed_at_ms: at(c) - 1000, valid_until_ms: at(c) + 600_000,
      windows: [{used_percent: codex, resets_at_ms: at(c) + 0.7 * 7 * 86_400_000, window_minutes: 10080}]}}}}));
  const plain = routeOf(q.request, lawAs(q, ['medicine'])), scarce = routeOf(q.request, pooled(95, 40));
  assert.deepEqual([scarce.law.rates.anthropic_shared.basis, scarce.law.rates.anthropic_shared.ttr], ['observed_window', 0.4]);
  const claudeRate = scarce.law.rates.anthropic_shared.rate, plainRate = plain.law.rates.anthropic_shared.rate;
  assert.ok(Math.abs(claudeRate - 0.4 / 0.05) < 1e-6 && Math.abs(plainRate - 1 / 0.6) < 1e-6);
  const eqOf = (routed, key) => routed.law.candidates.find(([row]) => row === key);
  for (const [key, , , eq, excluded] of scarce.law.candidates.filter(([key]) => key.startsWith('claude'))) {
    if (excluded !== null) continue;
    // Every term of a Claude row's E[Q] is a Claude draw: each scales with the rate.
    assert.ok(Math.abs(eq - eqOf(plain, key)[3] * claudeRate / plainRate) < 1e-5, `${key} ${eq} vs ${eqOf(plain, key)[3]}`);
  }
  // Within the scarce pool the cheap row still beats its own reference: a rate
  // never favours the largest draw (review of 447).
  assert.equal(plain.route, 'claude:claude-opus-5-5@max');
  assert.ok(eqOf(scarce, 'claude:claude-opus-5-5@max')[3] < eqOf(scarce, 'claude:claude-fable-5-1@max')[3]);
  // Across pools the derived exchange decides. A writer below its reference
  // binds no ladder, so nothing runs after it: its E[Q] is Q alone (round 3
  // of the 448 review, decision 2). At 2 per Claude unit (20% left, 0.4 of
  // the week to run) opus@max is still the argmin; at 8 per Claude unit the
  // Codex row below its reference (Sol 6.1 at ultra, form b: owner order
  // 2026-11-07, Codex measures no math, so the reader's math misread is no
  // Codex row's deficit; owner order 2026-11-08, Codex scores hard reasoning
  // on Astra alone, so neither is a hard-reasoning misread; its medicine and
  // knowledge tiers hold within tau)
  // is, and at 40 per Claude unit (1% left) still. Evidence 20261116: Epoch
  // AI's FrontierMath Tier 4 scores Codex math on Astra and Luna, never
  // comparably on Sol 6.1 (its run is task version 2.1.0, R3), so the math
  // misread stays unmeasured for Sol's row (lead decision 2026-11-17, the
  // 2026-11-08 clause per model); ARC Prize's ARC-AGI-2 and Artificial
  // Analysis's HLE-Diamond now score Sol 6.1's own hard reasoning (T3), so
  // that misread is priced at Sol's measured T3 deficit and the receipt names
  // T3M alone.
  const tight = routeOf(q.request, pooled(80, 40));
  assert.equal(tight.route, 'claude:claude-opus-5-5@max');
  assert.match(tight.reason, /;law_rate_claude.legacy_2\.0000;/);
  assert.equal(scarce.route, 'codex:gpt-6.1-sol@ultra');
  assert.equal(scarce.law.argmin, scarce.route);
  assert.match(eqOf(scarce, scarce.route)[1], /^b:.*E=pass\[[0-9.]+tau unmeasured T3M\]/);
  assert.ok(eqOf(scarce, scarce.route)[3] < eqOf(scarce, 'claude:claude-opus-5-5@max')[3]);
  assert.match(scarce.reason, /;law_rate_claude.legacy_8\.0000;/);
  assert.match(scarce.reason, /;law_rate_codex.legacy_1\.1667;/); // 0.7 of the week to run, 60% left
  const scarcer = routeOf(q.request, pooled(99, 40));
  assert.equal(scarcer.route, 'codex:gpt-6.1-sol@ultra');
  assert.ok(eqOf(scarcer, scarcer.route)[3] < eqOf(scarcer, 'claude:claude-opus-5-5@max')[3]);
  assert.match(scarcer.reason, /;law_rate_claude.legacy_40\.0000;/);
  // An exhausted pool prices nothing: its rows are excluded, never chosen.
  const spent = routeOf(question(3).request, lawOf(question(3), c => ({...c, routing_law: {...c.routing_law, pools: {
    openai_codex: {observed_at_ms: clockOf(c) - 1000, valid_until_ms: clockOf(c) + 600_000,
      windows: [{used_percent: 100, resets_at_ms: clockOf(c) + 86_400_000, window_minutes: 10080}]}}}})));
  assert.equal(spent.law.rates.openai_codex.rate, 'exhausted');
  assert.ok(spent.law.candidates.filter(([key]) => key.startsWith('codex')).every(([, , , , excluded]) =>
    excluded === 'pool_exhausted' || excluded === 'no_evidence'));
  assert.ok(!spent.route.startsWith('codex'));
});

test('one pricing (round 3 of the 448 review, decision 2): E[Q] prices the runtime\'s escalation event; the gate is the draw', () => {
  // F4 (owner question 3, read as a standard medical answer: T1 + T1F + T2P;
  // medicine's measured hypotheses, weighed in expectation, still admit a row
  // below the reference). A pool reference
  // is the top of the frontier and binds no ladder: nothing runs after it, so
  // its E[Q] is Q alone (448 priced a self-repair there that never runs).
  const q = question(3);
  // (On the tool-need mirror: a medicine reading's expected tool deficit is within tau there, so the chat lane competes.)
  const routed = TF.routeOf(q.request, lawAs(q, ['medicine']));
  const cand = key => routed.law.candidates.find(([k]) => k === key);
  const rate = pool => routed.law.rates[pool].rate * (pool === 'openai_codex' ? .1218 : .0362);
  const [, , qFable, eqFable] = cand('claude-chat:claude-fable-5-1@max');
  const [, , qAstra, eqAstra] = cand('codex:gpt-6-astra@ultra');
  assert.ok(Math.abs(eqFable - qFable * rate('anthropic_shared')) < 2e-6, 'a reference: Q x rate');
  assert.ok(Math.abs(eqAstra - qAstra * rate('openai_codex')) < 2e-6, 'a reference: Q x rate');
  // Round 3 of the 448 review (decision 2): a read-only row below the
  // reference (form b) escalates only when it fails the runtime's STRUCTURAL
  // screen (empty, cut off, an error: no draft to repair), to the full answer
  // at its target: Q + p_screen x Q(target). p_screen is measured from the
  // ledger's screened attempts (the same screen for every row, pooled over
  // families), Laplace-smoothed; a tier gap never triggers the escalation and
  // is not priced. Review 1 of round 5 (lead decision D5): the prior's mean is
  // the row's EVIDENCED expected failure on THIS request, m = 1 - (S_ref -
  // E x tau / 100) (lawScreenPriorMean: the reference's expected success over
  // the reading's band hypotheses, the row's expected deficit), at the prior's
  // weight 2, never the reference's uninformed 0.5; its own screened attempts
  // move it.
  const [key, form, qRow, eqRow] = cand(routed.route);
  assert.match(form, /^b:/);
  const [model, effort] = key.slice(key.indexOf(':') + 1).split('@');
  const fable = {model: 'claude-fable-5-1', effort: 'max'};
  const screen = routed.law.screen;
  assert.equal(screen.basis, 'evidenced_expected_failure');
  const m = TF.mirror.lawScreenPriorMean(TF.table, routed.law.hypotheses.judged, 'anthropic_shared', routed.law.hypotheses.expected);
  assert.ok(Math.abs(m - screen.prior_mean) < 1e-4, m + ' vs ' + screen.prior_mean);
  assert.ok(screen.prior_mean < 0.5 && screen.prior_mean > 0);
  const pScreen = lawScreenPFail(TABLE, {model, effort}, fable, null, screen.prior_mean);
  const screenOf = k => TABLE.p_screen.cells[k] ?? {runs: 0, failures: 0};
  assert.ok(Math.abs(pScreen - (screenOf(model + '@' + effort).failures + 2 * screen.prior_mean) /
    (screenOf(model + '@' + effort).runs + 2)) < 1e-12);
  assert.ok(Math.abs(pScreen - screen.p) < 1e-8);
  assert.deepEqual([screen.runs, screen.failures], [screenOf(model + '@' + effort).runs, screenOf(model + '@' + effort).failures]);
  assert.ok(Math.abs(eqRow - (qRow + pScreen * qFable) * rate('anthropic_shared')) < 1e-5, key + ': Q + p_screen x Q(fable)');
  // DESIGN-9 section 4.6: the argmin of the price-weighted E[Q] is the route;
  // no admissible row is cheaper. (Review 1 of round 5, D5: the chat lane's
  // row stays admissible at the same Q, but its tool-need hypotheses, total
  // failures on a tool-less surface, raise its evidenced expected failure and
  // so its escalation price: the agent surface's row is the argmin.)
  // Evidence 20261116 (owner order 2026-11-16): Artificial Analysis's
  // HealthBench run (HB-AA, T2P) measures Fable and Opus 5.5 at max only;
  // one effort step down, Opus at xhigh is inferred 1.43 points short (0.23
  // + tau), so Opus at max is the cheapest row below the reference.
  assert.equal(routed.route, 'claude:claude-opus-5-5@max');
  // Release 3c (H0'): Claude HealthBench is the Fable 5.2 card's (first-party,
  // R4 priority i) over HB-AA; Opus at xhigh is inferred 1.4 points short.
  assert.match(cand('claude:claude-opus-5-5@xhigh')[1], /^x:.*T2P=fail\[HB-card-adj\+1\.4\*\]/);
  const chatRow = cand('claude-chat:claude-opus-5-5@max');
  assert.ok(chatRow[4] === null && chatRow[2] === qRow && chatRow[3] > eqRow, JSON.stringify(chatRow));
  assert.ok(routed.law.candidates.every(([, , , eq, excluded]) => excluded !== null || eq >= eqRow - 1e-9));
  // A tie goes to the lower effort (latency is the owner's third priority):
  // the README explanation read as math with the Claude pool scarce, on the
  // mirror where Codex measures no math (owner order 2026-11-07's case, the
  // shipped table of build 449): no Codex row below its reference has
  // evidence on the read tier (coverage, never a price) and the Codex
  // references at max and ultra price the same; max binds.
  const q10 = question(10);
  const tieMath = NO_CODEX_MATH.routeOf(q10.request, lawAs(q10, ['math'], {}, scarceClaudePools));
  const tied = tieMath.law.candidates.filter(([k, , , eq, excluded]) => excluded === null && k.startsWith('codex:gpt-6-astra@') &&
    Math.abs(eq - tieMath.law.eq) < 1e-9).map(([k]) => k.split('@')[1]);
  assert.deepEqual(tied, ['max', 'ultra']);
  assert.equal(tieMath.route, 'codex:gpt-6-astra@max');
  // Every Sol row is out: the ones whose E holds fail coverage on the read
  // tier (T3M unmeasured); Sol at low fails E first (since evidence 20261116
  // a writing misread is measured on Codex W2).
  const solRows = tieMath.law.candidates.filter(([k]) => k.startsWith('codex:gpt-6.1-sol@'));
  assert.ok(solRows.every(([, , , , excluded]) => excluded === 'no_evidence'));
  assert.ok(solRows.filter(([, form]) => /E=pass\[/.test(form)).every(([, form]) => /coverage=fail\[T3M unmeasured\]/.test(form)));
  assert.ok(solRows.some(([, form]) => /coverage=fail\[T3M unmeasured\]/.test(form)));
  // On the shipped table, read as math (a reading of the math skill itself).
  // Evidence 20261116 (owner order 2026-11-16): Epoch AI's FrontierMath Tier
  // 4 (task version 2.0.0) measures Codex math on Astra at every effort and on
  // Luna at max. Astra at medium scores 97.56 (40/41) against the bar, Astra
  // max's 97.6 (Epoch's 3-decimal rounding of the same 40/41): within tau, so
  // the cheapest admissible row is Astra at medium, below the Codex
  // references (DESIGN-9 section 5's math cell, Astra max, moves on that
  // direct evidence about Astra itself). Sol 6.1's Epoch run is task version
  // 2.1.0 (R3), so it holds no comparable math score: every Sol row is out,
  // and those whose E holds fail coverage on the read tier exactly as when
  // Codex measured no math (lead decision 2026-11-17, the 2026-11-08 clause
  // per model). Sol at low fails E first (Artificial Analysis's leaderboard
  // Elo measures Sol's writing, so its writing misread is priced).
  const readme = routeOf(q10.request, lawAs(q10, ['math'], {}, scarceClaudePools));
  assert.equal(readme.route, 'codex:gpt-6-astra@medium');
  assert.match(readme.law.candidates.find(([k]) => k === 'codex:gpt-6-astra@medium')[1], /^b:T3M=pass\[FM-T4-Epoch\+[0-9.]+\]/);
  const shippedSol = readme.law.candidates.filter(([k]) => k.startsWith('codex:gpt-6.1-sol@'));
  assert.ok(shippedSol.length > 0 && shippedSol.every(([, , , , excluded]) => excluded === 'no_evidence'));
  assert.ok(shippedSol.filter(([, form]) => /E=pass\[/.test(form)).every(([, form]) => /coverage=fail\[T3M unmeasured\]/.test(form)));
  assert.ok(shippedSol.some(([, form]) => /coverage=fail\[T3M unmeasured\]/.test(form)));
  // Read as science (a standard-band misread of a light explanation, and the
  // reader's math misread, which no Sol row is priced on: Sol holds no
  // comparable math score): Sol 6.1 at high gives the light result within
  // tau (DESIGN-9 section 5's Codex grid).
  assert.equal(routeOf(q10.request, lawAs(q10, ['science'], {}, scarceClaudePools)).route, 'codex:gpt-6.1-sol@high');
  // The gate is judged on the draw (what the runtime runs), and every owner
  // question's draw is the receipt's E[Q] at the recorded headroom; a
  // writer's next step (its pool reference, which the runtime never runs:
  // no writer ladder) is in the law_model REPORT only.
  for (const question of OWNER.questions) {
    if (question.pending || question.expected_kind === 'calculator' || question.expected_kind === 'ask_back') continue;
    const law = lawOf(question);
    const r = routeOf(question.request, law);
    const rates = Object.fromEntries(Object.entries(r.law.rates).map(([pool, v]) => [pool, v.rate === 'exhausted' ? Infinity : v.rate]));
    const priced = basis => Object.entries({claude_week: 'anthropic_shared', codex_week: 'openai_codex'}).reduce((sum, [unit, pool]) => {
      const p = priceRoute(r, law, r.law.shape, TABLE, r.law.family, law.routing_law.reading)[basis][unit];
      return p === 0 ? sum : sum + p * rates[pool];
    }, 0);
    assert.ok(Math.abs(priced('draw') - r.law.eq) < 2e-6, `#${question.n} draw ${priced('draw')} vs eq ${r.law.eq}`);
    if (r.scope === 'workspace_write' && r.kind !== 'reference') assert.ok(priced('law_model') > priced('draw'), `#${question.n} writer`);
    else assert.ok(Math.abs(priced('law_model') - r.law.eq) < 2e-6, `#${question.n} law_model ${priced('law_model')} vs eq ${r.law.eq}`);
  }
});

test('the owner\'s reference words (P) admit the references only, priced on the work the reading does', () => {
  // A build read as action (F7, agentic) with reference words: the references
  // compete on the agentic shape (fable@max agentic, not astra on the answer shape).
  const q = question(6);
  const routed = routeOf(q.request, lawOf(q, c => ({...c, routing_law: {...c.routing_law, reference_request: true}})));
  assert.equal(routed.law.family, 'P');
  assert.equal(routed.law.shape, 'agentic');
  assert.equal(routed.route, 'claude:claude-fable-5-1@max');
  assert.ok(routed.law.candidates.every(([, form, , , excluded]) => form === 'reference' || excluded !== null));
});

test('a writer that does work is priced on the agentic shape; the same reading answering is priced as an answer', () => {
  const q = question(6);
  const routed = routeOf(q.request, lawAs(q, ['coding']));
  assert.equal(routed.scope, 'workspace_write');
  assert.equal(routed.law.shape, 'agentic');
  // This frozen standard reading stays scoped C2 despite its agentic
  // quota shape. The criterion repair changes neither its reading nor the
  // measured evidence; a genuinely deep build still receives C3 below.
  assert.deepEqual([routed.law.skills, routed.law.tiers], [['coding:scoped'], ['C2']]);
  const deepWriter = routeOf(q.request, lawAs(q, ['coding'], {difficulty: 'deep'}));
  assert.equal(deepWriter.law.shape, 'agentic');
  assert.deepEqual([deepWriter.law.skills, deepWriter.law.tiers], [['coding:long_agentic'], ['C3']]);
  // Every row is priced on the agentic shape (the route here is the Claude
  // reference: coding's measured misread as a document, W1, is material).
  for (const [key, , q] of routed.law.candidates.filter(([, , q]) => Number.isFinite(q))) {
    const [surface, rest] = [key.slice(0, key.indexOf(':')), key.slice(key.indexOf(':') + 1)];
    const [model, effort] = rest.split('@');
    if (surface === 'local') continue;
    assert.equal(q, Math.round(lawQuota(TABLE, {surface, model, effort}, 'agentic').usd * 1e6) / 1e6, key);
  }
  // The same request answered by a read-only node (no write rows): its family's answer shape.
  const readOnly = lawAs(q, ['coding'], {}, c => ({...c, owner_scope: 'read_only', request_class: 'readonly_lookup',
    candidates: c.candidates.filter(row => row.scope === 'read_only')}));
  const answered = routeOf(q.request, readOnly);
  assert.equal(answered.scope, 'read_only');
  assert.equal(answered.law.shape, 'answer');
  // ... a scoped design answer (C2 at the standard band), not a long build.
  assert.deepEqual([answered.law.skills, answered.law.tiers], [['coding:scoped'], ['C2']]);
  // A writer whose reading is a plain explanation does no work: its family's shape.
  const explain = lawOf(q, c => ({...c, routing_law: {...c.routing_law,
    reading: {task_type: 'explain', difficulty: 'standard', needs_tools: 'none', domain: 'general'}}}));
  assert.equal(routeOf(q.request, explain).law.shape, 'answer');
});

test('every pool reference is admissible for every family; current facts follow the derived exchange', () => {
  const q = question(7); // F5a: knowledge (T1 + T1F) plus web research (U1) at the light band
  // The fixture's own reading (knowledge + web research) carries the reader's
  // measured knowledge confusion, so only a reference gives its result there.
  assert.equal(routeOf(q.request, lawOf(q)).route, q.expected_route);
  const routed = routeOf(q.request, lawAs(q, ['science']));
  assert.equal(routed.law.family, 'F5a');
  assert.deepEqual(routed.law.tiers, ['T1', 'T1F', 'U1']);
  // DESIGN-9 section 2: the reference is the newest top model at maximum
  // reasoning, always admissible (Fable at max, Astra at max and ultra).
  for (const key of ['claude:claude-fable-5-1@max', 'codex:gpt-6-astra@max', 'codex:gpt-6-astra@ultra']) {
    const reference = routed.law.candidates.find(([k]) => k === key);
    assert.deepEqual([reference[1], reference[4]], ['reference', null], key);
  }
  // Light current facts read as science: the 9B reader reads a light request
  // that is truly standard often enough (held out, pooled estimate) that the
  // standard band weighs in the row's expected deficit (round 5 of 449, D1:
  // every band is a hypothesis at its probability, the read one first).
  assert.deepEqual(routed.law.hypotheses.bands, ['light', 'standard', 'deep']);
  assert.ok(routed.law.hypotheses.expected <= 1 + 1e-9);
  // Ship 6 of 449 (lead decision D4): read as SCIENCE, the deep hypothesis
  // names graduate science, which Claude publishes no T2 score in; graduate
  // science IS the knowledge skill at the deep band, so T2 is filled from
  // Claude's knowledge tier (T1, marked inferred) and priced at its scored
  // deficit (round 5's residual total, 78 tau x p, is gone): Opus 5.5 at low
  // (E 0.87) binds (DESIGN-9 section 5: exchange rate, Opus low). The
  // fixture's own reading (knowledge + web research) bound Opus at low too
  // until evidence 20261116; ARC Prize's verified ARC-AGI-2 runs now measure
  // Opus 5.5 at every effort (T3), and over that reading's hypotheses Opus
  // at low is 1.296 tau short in expectation: Opus at medium binds.
  assert.equal(routed.route, 'claude:claude-opus-5-5@low');
  assert.ok(routed.law.hypotheses.expected > 0.5 && routed.law.hypotheses.expected <= 1);
  assert.equal(routeOf(q.request, lawOf(q)).route, 'claude:claude-opus-5-5@medium');
  // Price-monotone substitution: Claude scarce, Codex plentiful moves F5a to
  // Codex. Owner order 2026-11-07: Codex measures no math, so the reader's
  // math misread is no Codex row's deficit (the receipt names T3M
  // unmeasured), and Sol 6.1 at high holds the light result on knowledge
  // and web research within tau (DESIGN-9 section 5's Codex grid: light
  // facts, Sol 6.1 high), below the Codex reference. Evidence 20261116:
  // Codex math is now scored on Astra and Luna (Epoch AI's FrontierMath Tier
  // 4, task version 2.0.0) but never comparably on Sol 6.1 (its run is task
  // version 2.1.0, R3), so for Sol's rows the misread stays unmeasured (lead
  // decision 2026-11-17, the 2026-11-08 clause per model).
  const moved = routeOf(q.request, lawAs(q, ['science'], {}, scarceClaudePools));
  assert.equal(moved.route, 'codex:gpt-6.1-sol@high');
  assert.match(moved.law.candidates.find(([key]) => key === moved.route)[1], /^b:T1=pass.*U1=pass.*unmeasured T3M/);
  // A family whose reading names no skill (small talk on a later turn, F1):
  // every pool reference stays admissible.
  const chat = lawOf(question(12), c => ({...c, candidates: c.candidates.filter(row => row.surface !== 'local')}));
  const talked = routeOf(question(12).request, chat);
  assert.equal(talked.law.family, 'F1');
  assert.ok(talked.law.candidates.filter(([, form]) => form === 'reference').length >= 2);
  // With no Codex pool in the catalog the Claude rows decide alone; with only
  // the Claude reference runnable it is the argmin (no fallback needed).
  const claudeOnly = lawAs(q, ['science'], {}, c => ({...c, candidates: c.candidates.filter(row => row.quota_pool !== 'openai_codex')}));
  // (Ship 6 of 449, D4: with Claude's T2 filled from its knowledge tier, the
  // science reading binds Opus 5.5 at low, as the knowledge reading does.)
  assert.equal(routeOf(q.request, claudeOnly).route, 'claude:claude-opus-5-5@low');
  const referenceOnly = lawAs(q, ['science'], {}, c => ({...c, candidates: c.candidates.filter(row => row.quota_pool !== 'openai_codex')
    .map(row => row.model === 'claude-fable-5-1' && row.effort === 'max' ? row : {...row, availability: 'unavailable'})}));
  const only = routeOf(q.request, referenceOnly);
  assert.match(only.route, /claude-fable-5-1@max$/);
  assert.match(only.reason, /law_argmin_reference/);
});

test('a row whose own pool reference cannot run escalates to the other pool\'s reference; a writer needs none', () => {
  const q = question(6);
  const noFable = c => ({...c, candidates: c.candidates.map(row => row.model === 'claude-fable-5-1' ?
    {...row, availability: 'unavailable'} : row)});
  // (Each request read with skills whose measured hypotheses still admit a
  // row below the reference, so the mechanism decides.)
  const wrote = routeOf(q.request, lawAs(q, ['medicine'], {}, noFable));
  assert.equal(wrote.route, 'claude:claude-opus-5-5@max'); // a writer binds no ladder: no runnable reference needed
  assert.equal(wrote.ladder, null);
  // Build 448: a local verified start escalates (repair mode) to its own
  // REVAS judge, an admissible row fixed at bind, whatever pool it is in.
  const q11 = question(11);
  const local = lawAs(q11, ['science'], {}, noFable);
  const routed = routeOf(q11.request, local);
  assert.equal(routed.route, 'local:qwen3.5:9b@none');
  const judge = local.candidates.find(row => row.id === routed.ladder.reference_candidate_id);
  assert.equal(routed.ladder.verifier.candidate_id, judge.id);
  assert.notEqual(judge.model, 'claude-fable-5-1');
  // A read-only law row below its reference (opus@max on F4) with its own
  // pool's reference unavailable is priced to the other pool's reference.
  const opus = lawAs(question(3), ['medicine'], {}, noFable);
  const ex = TF.routeOf(question(3).request, opus).law.candidates.find(([key]) => key === 'claude-chat:claude-opus-5-5@max');
  assert.notEqual(ex[4], 'requires_runnable_reference', 'priced to the other pool\'s reference, not excluded');
});

test('round 3 (decision 4): the owner-decision class certificate never decides a node the law routes; a write with no tool need is an answer', () => {
  // The one certificate the class table signs (owner-chat-fast-20261027:
  // codex gpt-6-luna@low for chat_explanatory) is an owner decision, not a
  // REVAS paired parity audit, so it is no form (c) evidence either: under
  // the law it is retired, whether or not its tuple can run. The law decides
  // small talk (F1): DESIGN-9 section 4.8, the owner judges a subjective
  // request and the local row is admissible by the prior 'local accepted'.
  const q = question(12);
  const certificate = {certificate_id: 'owner-chat-fast-20261027', provider: 'codex', model: 'gpt-6-luna', effort: 'low',
    format_check: 'nonempty_text', measurement_sha256: 'a'.repeat(64)};
  const certified = lawOf(q, c => ({...c, request_class: 'chat_explanatory', class_certificates: {chat_explanatory: certificate}}));
  assert.ok(certified.candidates.some(row => row.model === 'gpt-6-luna' && row.effort === 'low' && row.availability === 'available'));
  const exhausted = {...certified, candidates: certified.candidates.filter(row => row.quota_pool !== 'openai_codex')};
  for (const catalog of [certified, exhausted]) {
    // The shipped table decides it too (review 2 of the ship round: judged on
    // its read skills, no measured in-scope small talk), never by the
    // certificate's tuple.
    const shipped = routeOf(q.request, catalog);
    assert.doesNotMatch(shipped.reason, /admitted_certified_class/);
    assert.match(shipped.reason, /admitted_law_F1/);
    assert.equal(shipped.route, shipped.law.argmin);
    const routed = ST.routeOf(q.request, catalog);
    assert.doesNotMatch(routed.reason, /admitted_certified_class/);
    assert.match(routed.reason, /admitted_law_F1/);
    // The law's argmin where the reader measured small talk: the local row
    // the owner judges.
    assert.equal(routed.route, routed.law.argmin);
    const pick = routed.law.candidates.find(([key]) => key === routed.law.argmin);
    assert.deepEqual([pick[0], pick[1]], ['local:qwen3.5:9b@none', 'o:owner']);
    for (const [key, , , eq, excluded] of routed.law.candidates)
      if (excluded === null && key !== pick[0]) assert.ok(eq >= pick[3] - 1e-9, key);
  }
  // The all-reference arm (the owner's reference words, family P) binds a
  // pool reference only: the certificate never stands in for it.
  const allRef = routeOf(q.request, {...certified, routing_law: {...certified.routing_law, reference_request: true}});
  assert.equal(allRef.law.family, 'P');
  assert.ok(Object.values(TABLE.references).includes(allRef.candidate.model), allRef.route);
  // Where the law does not apply (routing_policy=law_446: no routing_law), the
  // certificate still binds its tuple.
  const legacy = {...certified}; delete legacy.routing_law;
  assert.match(routeOf(q.request, legacy).reason, /admitted_certified_class/);
  // A light write reading with no tool need on a writer node (an inline text
  // edit) has no workspace target: priced as an answer, not agentic turns.
  const w = question(6);
  const inline = lawOf(w, c => ({...c, routing_law: {...c.routing_law,
    reading: {task_type: 'write', difficulty: 'light', needs_tools: 'none', domain: 'general'}}}));
  const edited = routeOf(w.request, inline);
  assert.equal(edited.scope, 'workspace_write');
  assert.equal(edited.law.shape, 'answer');
});

test('review of 447: a request that names a file never takes the tool-less local row; every route names the rates', () => {
  const q = question(11);
  // (Read as science, whose measured hypotheses still admit a row below the
  // reference, the local verified start is the argmin; naming a file is what removes it.)
  assert.equal(routeOf(q.request, lawAs(q, ['science'])).route, 'local:qwen3.5:9b@none');
  const named = {...q, request: 'README.md 설명해줘'};
  const law = lawOf(named, c => ({...c, request_sha256: sha(named.request)}));
  const routed = routeOf(named.request, law);
  assert.notEqual(routed.candidate.surface, 'local');
  assert.ok(!routed.law.candidates.some(([key]) => key.startsWith('local:')));
  assert.ok(routed.law.candidates.filter(([, , , , excluded]) => excluded === null).every(([key]) => !key.startsWith('claude-chat:')),
    'only rows that can read the file');
  // A route the law did not decide (an owner's explicit route) still names each pool's derived rate.
  const explicit = routeOf(question(16).request, lawOf(question(16)));
  assert.match(explicit.reason, /law_rate_codex.legacy_[0-9.]+;law_rate_claude.legacy_[0-9.]+|law_rate_codex.legacy_[0-9.]+.*law_rate_claude.legacy_/);
});

test('DESIGN-9: a cell within tau gives the reference\'s result on that tier (its deficit reported, never priced); an audit admits only at parity', () => {
  // gpt-6.1-sol@high on T1 at the standard band: 0.9 points below Astra's
  // best on MMMU-Pro, within tau (1.2): the same result, reported in tau
  // units; the 447 excess (the gap added to p_fail) is retired with the
  // per-tier taus.
  const evidence = lawEvidence(TABLE, ['T1'], 'openai_codex', 'gpt-6.1-sol', 'high', 'F12', {band: 'standard'});
  assert.equal(evidence.form, 'b');
  assert.ok(evidence.worst > 0 && evidence.worst <= 1, String(evidence.worst));
  assert.equal(evidence.excess, undefined);
  assert.ok(lawEvidence(TABLE, ['T1'], 'anthropic_shared', 'claude-opus-5-5', 'max', 'F12', {band: 'standard'}).worst <= 0,
    'above the reference');
  assert.ok(Object.values(TABLE.admission.T1F.openai_codex.cells).every(cell => !('excess_fail' in cell)));
  // A provisional (cost-sized) audit pass admits nothing; a parity audit does.
  const provisional = {...TABLE, audits: {cells: {'claude-haiku-4-5-20251001@none|F4': {verdict: 'pass', id: 'audit-aaaaaaaaaaaa',
    n: 3, discordant: 0, n_parity: 2558, admits: false}}}};
  const p = lawEvidence(provisional, 'F4', 'anthropic_shared', 'claude-haiku-4-5-20251001', 'none');
  assert.deepEqual([p.form, p.provisional_audit], ['none', 'audit-aaaaaaaaaaaa']);
  const parity = {...TABLE, audits: {cells: {'claude-haiku-4-5-20251001@none|F4': {verdict: 'pass', id: 'audit-bbbbbbbbbbbb',
    n: 2558, discordant: 0, n_parity: 2558, admits: true}}}};
  assert.equal(lawEvidence(parity, 'F4', 'anthropic_shared', 'claude-haiku-4-5-20251001', 'none').form, 'c');
});

test('local first: a light tool-free reading binds the local row on the first turn only; a writer never', () => {
  const q = question(11);
  const law = lawAs(q, ['science']);
  assert.equal(routeOf(q.request, law).route, 'local:qwen3.5:9b@none');
  // A later turn (conversation context): the local row is not offered by the law.
  const host = {workspace: '/tmp/rcc-cls-run', context: 'earlier turn', provider_preference: 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: false, owner_policy: null};
  const policyText = 'fixture policy';
  const task = {schema: 1, task_id: law.task_id, request: q.request, request_sha256: law.request_sha256, objective: q.request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    routing_intent_policy_version: law.routing_intent_v2.version};
  const plan = hostPlan(task, law);
  const at = Math.max(...law.candidates.map(c => c.availability_observed_at_ms ?? 0)) + 1;
  const {decisions, routes} = resolveRoutePlan(plan, task, law, at);
  const decision = decisions[plan.nodes[0].id];
  assert.notEqual(decision.surface, 'local');
  assert.ok(!routes[plan.nodes[0].id].law.candidates.some(([key]) => key.startsWith('local:')));
});

test('a stale broad grant beside an ordinary read-only class is rejected, never silently narrowed or widened', () => {
  // The original broad-hint fixture remains an explicit negative case. The
  // host now supplies one resolved owner envelope; Core cannot choose which
  // contradictory fact was authoritative or silently turn work into a read.
  for (const q of OWNER.questions) {
    if (q.pending || q.expected_route.startsWith('calculator')) continue;
    // A read-only request class (the corpus's grant-only rows): the node runs read-only either way.
    const readOnly = lawOf(q, c => ({...c, owner_scope: 'read_only', request_class: c.request_class === 'writer' ? 'readonly_lookup' :
      c.request_class, candidates: c.candidates.filter(row => row.scope === 'read_only')}));
    const granted = {...readOnly, owner_scope: 'workspace_write'};
    const a = routeOf(q.request, readOnly);
    assert.throws(() => hostPlan(runtimeTask(q, granted), granted), {code: 'catalog_scope_facts_conflict'}, `#${q.n}`);
    if (a.kind === 'ask_back') continue;
    assert.equal(a.scope, 'read_only', `#${q.n}`);
  }
  // The local row travels by the reading alone (Swift lawMayAnswerLocally).
  const q10 = question(10);
  assert.equal(q10.catalog.owner_scope, 'read_only');
  assert.ok(lawOf(q10).candidates.some(row => row.surface === 'local'));
});

test('the grant never picks the model: the same reading under a read-only and a writer node binds the same model@effort', () => {
  for (const n of [2, 3, 4, 5, 6, 7, 10, 11, 12]) {
    const q = question(n);
    // #12 (small talk) on the mirror whose reader measured in-scope small talk
    // (review 2 of the ship round); the shipped table below.
    const routeOf = n === 12 ? ST.routeOf : routeOfShipped;
    const agentRows = lawOf(q).candidates.filter(row => row.surface !== 'local' && row.scope === 'read_only');
    const readOnly = lawOf(q, c => ({...c, owner_scope: 'read_only', request_class: 'readonly_lookup',
      chat_lane_eligible: c.owner_scope === 'read_only' ? c.chat_lane_eligible : false,
      candidates: agentRows.filter(row => row.surface !== 'claude-chat' || c.owner_scope === 'read_only')}));
    const writerRows = agentRows.filter(row => row.surface !== 'claude-chat').map(row => ({...row, scope: 'workspace_write',
      permission_profile: 'workspace_write', allowed_paths: ['**'], tools: ['read', 'write', 'execute'],
      id: 'w' + row.id.slice(1), configuration_sha256: sha('writer:' + row.configuration_sha256)}));
    const writer = lawOf(q, c => ({...c, owner_scope: 'workspace_write', chat_lane_eligible: false, request_class: 'writer',
      candidates: [...agentRows.filter(row => row.surface !== 'claude-chat'), ...writerRows]}));
    const read = routeOf(q.request, readOnly), wrote = routeOf(q.request, writer);
    assert.equal(read.scope, 'read_only', `#${n}`);
    const modelEffort = route => route.split(':').slice(1).join(':');
    if (read.law.family === TABLE.skills.subjective.family) {
      // Round 3 (decision 5), DESIGN-9 section 4.8: small talk needs no tool
      // and no write, and on its first turn the local row has evidence (the
      // owner as judge), so its node runs read-only in a writer lane too (a
      // permission only narrows): the same model@effort.
      assert.equal(wrote.scope, 'read_only', `#${n}`);
      assert.equal(modelEffort(wrote.route), modelEffort(read.route), `#${n}`);
      // Never past a deterministic work floor of the host's profile: a hard
      // order, shell or write beside a chat reading is DESIGN-6 G1 (a
      // side-effect disagreement), not small talk: the writer keeps its grant.
      const work = {answer_kind: 'work', difficulty: 'unknown'};
      for (const floor of [{...work, signals: ['shell']}, {...work, signals: ['work_order']},
        {...work, signals: ['write_scope']}, {tool_need: 'workspace', signals: ['named_path']}]) {
        const floored = lawOf(q, c => ({...writer, request_profile: {...c.request_profile, ...floor,
          signals: [...new Set([...c.request_profile.signals.filter(x => !x.startsWith('soft_')), ...floor.signals])].sort()}}));
        assert.equal(routeOf(q.request, floored).scope, 'workspace_write', `#${n} ${JSON.stringify(floor)}`);
      }
      // A soft (clearable) order the reading set aside is no floor.
      const soft = lawOf(q, c => ({...writer, request_profile: {...c.request_profile, ...work,
        signals: [...new Set([...c.request_profile.signals, 'work_order', 'soft_work'])].sort()}}));
      assert.equal(routeOf(q.request, soft).scope, 'read_only', `#${n} soft order`);
      if (n === 12) {
        // The shipped table: small talk measured but too thin to bind (D2:
        // E 33 points > tau), no local evidence, so the
        // writer keeps its grant.
        assert.equal(routeOfShipped(q.request, writer).scope, 'workspace_write', '#12 shipped');
      }
      continue;
    }
    assert.equal(wrote.scope, 'workspace_write', `#${n}`);
    assert.equal(wrote.ladder, null, `#${n} a writer binds no ladder`);
    if (q.expected_route.startsWith('local:') || read.law.shape !== wrote.law.shape ||
        read.ladder?.verifier?.kind === 'deterministic') {
      // The local model has no tools: a writer moves to the family's tooled
      // argmin (DESIGN-6 §5), the cheapest admissible writer row by the law.
      // Build 448: so does a row admitted by a deterministic family verifier
      // (form a): the check runs on a read-only law attempt's answer, and a
      // writer binds no ladder, so no check runs on its answer and the
      // verifier is no evidence there (what c may do, never a preference).
      assert.equal(wrote.law.argmin, wrote.route, `#${n}`);
      const admissible = wrote.law.candidates.filter(([, , , eq, excluded]) => excluded === null);
      assert.equal(wrote.law.eq, Math.min(...admissible.map(([, , , eq]) => eq)), `#${n}`);
      continue;
    }
    // A writer below its reference binds no ladder (Q alone) while the
    // read-only row is priced with its structural-screen escalation
    // (round 3 of the 448 review): the same admissible set, so a writer's
    // argmin is the read-only argmin or a row the screen price kept dearer.
    const readKeys = new Set(read.law.candidates.filter(([, , , , excluded]) => excluded === null).map(([key]) => modelEffort(key)));
    assert.ok(readKeys.has(modelEffort(wrote.route)), `#${n} ${read.route} vs ${wrote.route}`);
    // Round 5 of 449: when the read-only node binds its reference and the
    // writer another row, that row is admissible on the read-only node too
    // and only its structural-screen escalation kept it dearer there: below
    // the reference on Q alone, or (ship 6 of 449: #4, Fable 5.1 at xhigh,
    // admissible once D4 fills Claude's T2) level with it, a tie the writer
    // gives the lower effort (DESIGN-9 section 4.6).
    if (read.kind === 'reference' && modelEffort(wrote.route) !== modelEffort(read.route)) {
      const q = key => read.law.candidates.find(([k]) => modelEffort(k) === key)?.[2];
      const effort = key => ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'].indexOf(key.split('@').at(-1));
      assert.ok(q(modelEffort(wrote.route)) < q(modelEffort(read.route)) || (q(modelEffort(wrote.route)) === q(modelEffort(read.route)) &&
        effort(wrote.route) < effort(read.route)), `#${n} ${read.route} vs ${wrote.route}`);
    }
  }
});

test('owner words for the strongest model or more thinking leave only the pool references', () => {
  const q = question(2);
  const law = lawOf(q, c => ({...c, request_profile: {...c.request_profile,
    signals: [...c.request_profile.signals, 'quality_request'].sort()}}));
  const routed = routeOf(q.request, law);
  assert.equal(routed.law.family, 'P');
  assert.ok(routed.law.candidates.every(([, form, , , excluded]) => form === 'reference' || excluded !== null));
  assert.match(routed.route, /claude-fable-5-1@max|gpt-6-astra@ultra/);
  // Review of 447: the host's wider forms (build 446's capability guard) travel
  // as routing_law.reference_request; the fixed-phrase signal is not needed.
  for (const [request, reading] of [
    ['최대한 신중히 생각해서 퀵소트 최악 시간복잡도가 왜 나오는지 설명해줘', {task_type: 'explain', difficulty: 'deep', needs_tools: 'none', domain: 'coding'}],
    ['think very carefully: why is the harmonic series divergent?', {task_type: 'explain', difficulty: 'standard', needs_tools: 'none', domain: 'math'}],
    ['머리를 최대한 굴려서 이 함수 설명해봐', {task_type: 'explain', difficulty: 'light', needs_tools: 'none', domain: 'coding'}]]) {
    const row = {request, catalog: {...structuredClone(question(3).catalog), request_sha256: sha(request)},
      receipt: {outcome: 'adopted', model: 'qwen3.5:9b', answer: reading}};
    const catalog = lawCatalog(row, null);
    assert.equal(catalog.request_profile.signals.includes('quality_request'), false);
    assert.equal(catalog.routing_law.reference_request, true, request);
    const words = routeOf(request, catalog);
    assert.equal(words.law.family, 'P', request);
    assert.match(words.route, /claude-fable-5-1@max|gpt-6-astra@ultra/, request);
    const without = routeOf(request, {...catalog, routing_law: {...catalog.routing_law, reference_request: false}});
    assert.notEqual(without.law.family, 'P', request);
  }
  // A self-test with reference words is not asked back.
  const q8 = question(8);
  assert.equal(lawAskBack({mode: 'auto', request: q8.request},
    lawOf(q8, c => ({...c, routing_law: {...c.routing_law, reference_request: true}}))), null);
});

test('ask-back: a first-turn self-test with no task asks one free question in the owner\'s language', () => {
  const q = question(8);
  const law = lawOf(q);
  const task = {mode: 'auto', request: q.request};
  const ask = lawAskBack(task, law);
  assert.equal(ask.output, TABLE.ask_back.ko);
  assert.equal(ask.receipt.family, 'F10');
  assert.equal(lawAskBack({mode: 'auto', request: "let's see how well you do"}, law).output, TABLE.ask_back.en);
  // The rollback or another reading: no ask-back.
  assert.equal(lawAskBack(task, q.catalog), null);
  assert.equal(lawAskBack(task, lawOf(q, c => ({...c, routing_law: {...c.routing_law,
    reading: {...c.routing_law.reading, intent: 'other'}}}))), null);
});

test('check-in (owner order 2026-11-04): a first-turn liveness check the intent call named is answered by the local check-in', () => {
  // Owner question 12's host facts, read with the dedicated call's check_in.
  const q = question(12);
  const read = (skills, intent = 'check_in', mutate = c => c) => lawOf(q, c => mutate({...c,
    routing_law: {...c.routing_law, reading: {...c.routing_law.reading, skills, intent}}}));
  const ko = lawCheckIn({mode: 'auto', request: '야 너 되냐 지금?'}, read(['knowledge']));
  assert.equal(ko.output, '응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어.');
  assert.equal(ko.receipt.family, 'F15');
  assert.equal(ko.receipt.argmin, 'local:check_in');
  assert.deepEqual(ko.receipt.candidates, [['local:check_in', 'step1_reading', 0, 0, null]]);
  assert.equal(lawCheckIn({mode: 'auto', request: 'you there?'}, read(['knowledge'])).output,
    'Yes. This local OS-1 request-and-response path is working.');
  // Zero quota: the replay routes it to the local check-in, priced at nothing.
  const routed = routeOf('야 너 되냐 지금?', read(['knowledge']));
  assert.equal(routed.route, 'local:check_in');
  assert.equal(priceRoute(routed, read(['knowledge']), 'answer').q, 0);
  // Lead decision D7: a reading that names medicine is never a check-in,
  // whatever the intent call said; it is routed on its skills.
  assert.equal(lawCheckIn({mode: 'auto', request: '허리가 너무 아파서 못 일어나겠어'}, read(['medicine'])), null);
  assert.equal(lawCheckIn({mode: 'auto', request: '허리가 너무 아파서 못 일어나겠어'}, read(['knowledge', 'medicine'])), null);
  const symptom = routeOf('허리가 너무 아파서 못 일어나겠어', read(['medicine']));
  assert.notEqual(symptom.kind, 'check_in');
  assert.notEqual(symptom.law?.family, 'F15');
  // Another intent, the owner's reference words, the rollback: no check-in.
  assert.equal(lawCheckIn({mode: 'auto', request: '야 너 되냐 지금?'}, read(['knowledge'], 'other')), null);
  assert.equal(lawCheckIn({mode: 'auto', request: '야 너 되냐 지금?'}, read(['knowledge'], 'check_in',
    c => ({...c, routing_law: {...c.routing_law, reference_request: true}}))), null);
  assert.equal(lawCheckIn({mode: 'auto', request: '야 너 되냐 지금?'}, q.catalog), null);
  assert.equal(lawCheckIn({mode: 'explicit_routing_test', request: '야 너 되냐 지금?'}, read(['knowledge'])), null);
  // The reading's shape is the rule's: a standard check_in is no check-in.
  assert.equal(lawCheckIn({mode: 'auto', request: '야 너 되냐 지금?'}, read(['knowledge'], 'check_in',
    c => ({...c, routing_law: {...c.routing_law, reading: {...c.routing_law.reading, difficulty: 'standard'}}}))), null);
});

test('release 8f (B4, lead decision S8F-L4): a self-test or check-in reading beside owner routing words the law does not run inside goes to the explicit route', () => {
  const V2 = (patch = {}) => ({version: 'r10_joint_selection_v2', allowed_surfaces: [], exact_model: null, model_family: null,
    effort: null, require_native_ceiling: false, quality_target: null, state: 'resolved', ...patch});
  const q8 = question(8), q12 = question(12);
  const asked = intent => lawOf(q8, c => ({...c, routing_intent_v2: intent}));
  const checked = intent => lawOf(q12, c => ({...c, routing_intent_v2: intent,
    routing_law: {...c.routing_law, reading: {...c.routing_law.reading, skills: ['knowledge'], intent: 'check_in'}}}));
  const self = {mode: 'auto', request: q8.request}, alive = {mode: 'auto', request: '야 너 되냐 지금?'};
  // X3 ("테스트"): words that state nothing keep the free question and the check-in; a resolved v2 intent with no field
  // is no constraint either.
  assert.equal(lawAskBack(self, lawOf(q8)).output, TABLE.ask_back.ko);
  assert.equal(lawAskBack(self, asked(V2())).receipt.family, 'F10');
  assert.equal(lawCheckIn(alive, checked(V2())).receipt.family, 'F15');
  // L12 ("max 리즈닝으로 테스트": the ceiling), a model with an effort, a quality target, a provider with the ceiling, and a
  // legacy (v1) model with an effort: neither local answer; the route the words name runs it.
  const WORDED = [['ceiling', V2({require_native_ceiling: true})],
    ['astra+max', V2({model_family: 'astra', effort: 'max'})], ['quality', V2({quality_target: 'current_host_reference'})],
    ['codex+ceiling', V2({allowed_surfaces: ['codex'], require_native_ceiling: true})]];
  for (const [name, intent] of WORDED) {
    assert.equal(lawAskBack(self, asked(intent)), null, name);
    assert.equal(lawCheckIn(alive, checked(intent)), null, name);
    const routed = routeOf(q8.request, asked(intent));
    assert.notEqual(routed.route, 'local:ask_back', name);
    assert.equal(routed.kind, 'explicit', `${name}: ${routed.route} ${routed.kind}`);
  }
  assert.equal(routeOf(q8.request, asked(V2({require_native_ceiling: true}))).candidate.effort, 'ultra');
  const legacy = c => ({...c, routing_intent_v2: undefined, routing_intent: {effort: 'max', model_family: 'astra'}});
  assert.equal(lawAskBack(self, lawOf(q8, legacy)), null);
  // Words the law may run inside (an effort alone, a provider, a family), here without their owner scope (law_447 or a
  // cleared scope): the local answer stays, as 9b ruled (R7-E, lead finding 1).
  for (const [name, intent] of [['effort max', V2({effort: 'max'})], ['surface codex', V2({allowed_surfaces: ['codex']})],
    ['family sol', V2({model_family: 'sol'})]]) {
    assert.equal(lawAskBack(self, asked(intent)).receipt.family, 'F10', name);
    assert.equal(lawCheckIn(alive, checked(intent)).receipt.family, 'F15', name);
  }
  assert.equal(lawAskBack(self, lawOf(q8, c => ({...c, routing_intent_v2: undefined, routing_intent: {effort: 'max', model_family: null}}))).receipt.family, 'F10');
  // Inside an owner scope without reading_text (9b R7-E's own rule) the local answer stays: B4 is for words the law does
  // not run inside.
  const scoped = c => ({...c, routing_intent_v2: V2({allowed_surfaces: ['codex']}), routing_law: {...c.routing_law, owner_scope: 'law'}});
  assert.equal(lawAskBack({...self, routing_intent_policy_version: 'r10_joint_selection_v2'}, lawOf(q8, scoped)).receipt.family, 'F10');
  // A tile is no routing intent: the ask-back and the check-in stay under a tile (9a's lead decision 1).
  const tiled = {...self, host_context: {provider_preference: 'codex'}, provider_preference: 'codex'};
  assert.equal(lawAskBack(tiled, lawOf(q8)).receipt.family, 'F10');
  assert.equal(lawCheckIn({...alive, host_context: {provider_preference: 'claude'}}, checked(V2())).receipt.family, 'F15');
});

test('the catalog contract: routing_law travels only well-formed and beside the admission facts', () => {
  const q = question(2);
  const good = lawOf(q).routing_law;
  const bad = [{...good, policy: 'law_446'}, {...good, schema: 2}, {...good, table_sha256: 'x'},
    {...good, reader: 'none'}, {...good, reading: {...good.reading, task_type: 'dance'}},
    {...good, reading: {...good.reading, extra: 1}}, {...good, reader: 'local_llm:qwen3.5:9b', reading: null},
    (({reading, ...rest}) => rest)(good), (({reference_request, ...rest}) => rest)(good), {...good, reference_request: 'yes'},
    // Lead correction 2: the pools' windows are well-formed or the catalog is.
    {...good, pools: {elsewhere: null}}, {...good, pools: []},
    {...good, pools: {openai_codex: {observed_at_ms: 1, valid_until_ms: 2, windows: []}}},
    {...good, pools: {openai_codex: {observed_at_ms: 1, valid_until_ms: 2, windows: [{used_percent: 101, resets_at_ms: 3, window_minutes: 60}]}}},
    {...good, pools: {openai_codex: {observed_at_ms: 1, valid_until_ms: 2, windows: [{used_percent: 1, resets_at_ms: 3, window_minutes: 0}]}}},
    {...good, pools: {openai_codex: {observed_at_ms: 1, valid_until_ms: 2, account_id: 'x',
      windows: [{used_percent: 1, resets_at_ms: 3, window_minutes: 60}]}}}];
  return Promise.all(bad.map(async routingLaw => {
    const dir = await mkdtemp(join(tmpdir(), 'os1-law-bad-')); await chmod(dir, 0o700);
    const catalog = {...lawOf(q), routing_law: routingLaw};
    const task = runtimeTask(q, catalog);
    const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => ({...catalog, task_id: task.task_id}),
      execute: async () => { throw new Error('never'); }});
    try {
      await runtime.submit(task);
      const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 4000});
      assert.equal(done.error, 'catalog_binding_invalid', JSON.stringify(routingLaw));
    } finally { await runtime.close(); await rm(dir, {recursive: true, force: true}); }
  }));
});

// ---- The durable Core: the receipt reaches the ledger; ask-back is free. --
function runtimeTask(q, catalog, workspace = '/tmp/rcc-cls-run') {
  const policyText = 'fixture policy';
  const host = {workspace, context: null, provider_preference: 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: false, owner_policy: null};
  return {schema: 1, task_id: catalog.task_id, request: q.request, request_sha256: catalog.request_sha256, objective: q.request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    routing_intent_policy_version: catalog.routing_intent_v2.version};
}
function completed(ticket, patch = {}) {
  return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
    candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
    selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config, observed_config: null,
    status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none', execution_verified: true,
    task_verified: false, task_quality: 'execution_only', parity_state: 'unverified', output: 'fixture answer',
    native_receipt: '/private/fixture/' + ticket.attempt_id, native_summary: null, native_turn_terminated: true, ...patch};
}
async function harness(t, q, catalog, execute, core = null) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-law-')); await chmod(dir, 0o700);
  const workspace = await mkdtemp(join(tmpdir(), 'os1-law-workspace-')); await chmod(workspace, 0o700);
  const tickets = [];
  const task = runtimeTask(q, catalog, workspace);
  // A catalog observed now (the recorded rows' freshness window has passed).
  const now = Date.now();
  const fresh = {...catalog, candidates: catalog.candidates.map(row => ({...row,
    ...(row.availability_observed_at_ms === null ? {} : {availability_observed_at_ms: now, availability_valid_until_ms: now + 600000}),
    ...(row.quota_observed_at_ms === null ? {} : {quota_observed_at_ms: now, quota_valid_until_ms: now + 600000})}))};
  const runtime = await (core?.createRCCRuntime ?? createRCCRuntime)({stateDir: dir, hostAutoPlan: true, catalog: async () => fresh,
    execute: async ticket => { tickets.push(ticket); return execute(ticket, tickets.length); }});
  t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true});
    await rm(workspace, {recursive: true, force: true}); });
  await runtime.submit(task);
  const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
  let text = '';
  try { text = await readFile(join(dir, 'routing-ledger', 'routing-ledger.jsonl'), 'utf8'); } catch { /* no attempt */ }
  return {done, tickets, saved: runtime._load(task.task_id), text,
    ledger: text.trim().split('\n').filter(Boolean).map(line => JSON.parse(line))};
}
const tuple = ticket => `${ticket.selected_config.surface}:${ticket.selected_config.model}@${ticket.selected_config.effort}`;

test('Core: the law\'s route runs, its screen delivers it, and the ledger record carries the law receipt', async t => {
  const q = question(6); // a writer: no ladder (read as medicine: a row below the reference routes)
  const catalog = lawAs(q, ['medicine']);
  const expected = routeOf(q.request, catalog);
  assert.equal(expected.kind, 'law');
  const {done, tickets, ledger, text} = await harness(t, q, catalog, ticket => completed(ticket));
  assert.deepEqual(tickets.map(tuple), [expected.route]);
  assert.equal(done.result.output, 'fixture answer');
  const [record] = ledger;
  assert.equal(record.delivery_basis, 'law:' + expected.law.family);
  assert.equal(record.law.argmin, expected.route);
  assert.equal(record.law.family, expected.law.family);
  // Build 447: a receipt too large for one ledger line keeps its decision
  // (family, argmin, E[Q]) and drops the per-candidate list (ship round 2 of
  // 449 first drops the per-hypothesis tiers). This writer's receipt carries
  // the same 39 candidates as in build 450, but evidence 20261116 (owner
  // order 2026-11-16) lengthens their forms (more benchmarks per tier): even
  // without its per-hypothesis tiers the record no longer fits the 8 KB
  // bound (it did before that evidence), so it keeps the decision only; the
  // small talk record below keeps its candidate list.
  // Stage 6 (G6-T, 2026-11-22): gpt-6-sol is tiered workhorse, so its six writer rows (low..ultra) are law candidates
  // too (39 + 6 = 45); the route is the same (claude-opus-5-5@max), with or without its tier.
  assert.equal(expected.law.candidates.length, 45);
  assert.equal(expected.law.candidates.filter(([key]) => key.includes(':gpt-6-sol@')).length, 6);
  assert.ok(Buffer.byteLength(JSON.stringify(expected.law)) > 8192);
  assert.equal(record.law.candidates, null);
  assert.ok(record.law.candidates_digest.count > 0);
  assert.equal(record.law.candidates_digest.side_file.status, 'stored');
  assert.equal(record.law.hypotheses.judged, null);
  assert.ok(record.law.hypotheses.judged_count > 0);
  assert.ok(Math.abs(record.law.eq - expected.law.eq) < 1e-9);
  assert.ok(Buffer.byteLength(text.split('\n')[0]) <= 8192);
  assert.equal(auditDeliveryPolicy({ledgers: [{path: 'fixture', text}]}).verdict, 'PASS');
});

// ---- Build 448: DESIGN-8 step 5 (REVAS) on a local verified start ----------
// Live q2 on 447 ('파이썬 list와 tuple 차이 설명해봐', owner question 11) bound
// the local row on basis owner_order and delivered this factual error past the
// structural screen (a tuple IS indexed like a list).
const Q2_DRAFT = '리스트는 변형이 가능하지만 튜플은 한 번 생성되면 수정할 수 없습니다. 또한 리스트는 배열처럼 인덱스를 통해 ' +
  '접근하는 반면, 튜플은 주로 고정된 데이터 집합을 표현하는 데 사용됩니다.';
const Q2_FINDING = '"튜플은 ... 인덱스를 통해 접근하는 반면" is wrong: a tuple is indexed exactly like a list (t[0], slicing); ' +
  'the difference is mutability (and hashability), not indexing.';
const Q2_REPAIRED = '리스트와 튜플 모두 인덱스(t[0])와 슬라이싱으로 접근합니다. 차이는 변경 가능성입니다: 리스트는 수정할 수 있고 ' +
  '튜플은 생성 후 수정할 수 없으며, 그래서 튜플은 해시 가능해 딕셔너리 키로 쓸 수 있습니다.';

test('build 448, DESIGN-9: the local row is admissible only by (o), (a) or (c); otherwise it starts only as a priced REVAS verified start', () => {
  const q = question(11);
  // Read as science (its measured hypotheses, weighed in expectation, admit
  // rows below the reference; its expected tool deficit is within tau, so the
  // tool-less local row competes): the light explanation's local verified
  // start is the argmin, judged by Sonnet 5.5 at xhigh, the cheapest
  // admissible check (ship 6 of 449, D4: on the chat lane again, E 0.89 with
  // the tool-need hypotheses, the deep hypothesis' graduate science filled
  // from Claude's knowledge tier instead of round 5's residual total).
  const law = lawAs(q, ['science']), check = 'claude-chat:claude-sonnet-5-5@xhigh';
  const routed = routeOf(q.request, law);
  assert.equal(routed.route, 'local:qwen3.5:9b@none');
  const local = routed.law.candidates.find(([key]) => key === routed.route);
  // Its basis is the check, never the owner's order.
  assert.equal(local[1], 'v:' + check);
  assert.match(routed.reason, /;law_evidence_verified_start;law_revas_check_[^;]+;law_revas_repair_same_row;/);
  // Its E[Q] is the check plus p_fail x the repair, both at the judge's rate,
  // and the judge is the admissible row minimizing it.
  const v = routed.ladder.verifier;
  const judge = law.candidates.find(row => row.id === v.candidate_id);
  assert.equal(lawKey(judge), check);
  assert.equal(routed.ladder.reference_candidate_id, judge.id, 'the repair runs at the check\'s own row (cache reuse)');
  const qv = lawQuota(TABLE, judge, 'verify').usd, qr = lawQuota(TABLE, judge, 'repair').usd;
  // Review of round 3: an unsound draft (the local row's screen rate p_s) is
  // answered in full at the judge, never checked.
  const ps = lawScreenPFail(TABLE, {model: 'qwen3.5:9b', effort: 'none'}, null);
  assert.ok(Math.abs(local[3] - ((1 - ps) * (qv + 0.5 * qr) + ps * lawQuota(TABLE, judge, 'answer').usd) * v.rate) < 1e-5);
  assert.ok(qv > lawQuota(TABLE, judge, 'answer').usd, 'a check is priced at least as an answer while unmeasured (upper bound)');
  assert.deepEqual(routed.law.revas, {schema: 1, judge: lawKey(judge), q_verify: Math.round(qv * 1e6) / 1e6, q_repair: Math.round(qr * 1e6) / 1e6, p_fail: 0.5,
    repair: 'same_row_prefix_cached'});
  for (const [key, form, , eq, excluded] of routed.law.candidates) {
    if (excluded !== null || key === routed.route) continue;
    assert.match(form, /^(?:reference|b:.+|c:.+)$/);
    assert.ok(eq >= local[3] - 1e-9, `${key} is not cheaper than the verified start`);
  }
  // A passed parity audit of local@none admits it (form c): no check then.
  const audited = structuredClone(TABLE);
  audited.audits.cells['qwen3.5:9b@none|F2'] = {verdict: 'pass', admits: true, id: 'audit-0123456789ab', n: 30};
  assert.deepEqual(lawLocalEvidence(audited, 'qwen3.5:9b', 'F2'), {form: 'c', audit: 'audit-0123456789ab', tiers: [], excess: 0});
  assert.equal(lawLocalEvidence(TABLE, 'qwen3.5:9b', 'F2'), null, 'no deterministic verifier, no audit: not admissible');
  // F1 (small talk): Core's deterministic verifier would be evidence (a)
  // (lead order 2026-10-31) once its held-out validation passes; review of
  // round 3: it failed its frozen routed held-out set F (5 false passes), so
  // it admits nothing.
  const admitted = structuredClone(TABLE);
  admitted.deterministic_verifiers.F1.validation.admits = true;
  assert.deepEqual(lawLocalEvidence(admitted, 'qwen3.5:9b', 'F1'), {form: 'a', verifier: 'no_claim_reply_v2', tiers: [], excess: 0});
  assert.equal(lawLocalEvidence(TABLE, 'qwen3.5:9b', 'F1'), null, 'no request: its subjective scope cannot be judged');
  assert.deepEqual(Object.keys(TABLE.deterministic_verifiers), ['F1']);
  assert.equal(TABLE.deterministic_verifiers.F1.id, 'no_claim_reply_v2');
  assert.equal(TABLE.deterministic_verifiers.F1.validation.admits, false);
  // DESIGN-9 section 4.8: small talk is a subjective request: the owner is
  // the judge, the prior 'local accepted' (form o), owner corrections the
  // failures; priced on its structural screen like every evidence row. Review
  // 2 of the ship round: only where the reader's measured uncertainty says
  // the request IS small talk (the mirror's in-scope row); on the shipped
  // table no in-scope reading is measured, so question 12 is judged on its
  // read skills like any reading and never answered by the local row alone.
  const q12 = question(12);
  const shipped = routeOf(q12.request, lawOf(q12));
  assert.equal(shipped.route, q12.expected_route);
  assert.notEqual(shipped.route, 'local:qwen3.5:9b@none');
  assert.equal(shipped.law.owner_judged ?? false, false);
  const small = ST.routeOf(q12.request, lawOf(q12));
  assert.equal(small.route, 'local:qwen3.5:9b@none');
  assert.equal(small.kind, 'law');
  assert.ok(!small.law.candidates.some(([, form]) => form.startsWith('a:')), 'no det admission');
  assert.equal(small.law.candidates.find(([key]) => key === small.route)[1], 'o:owner');
  assert.deepEqual([small.law.owner_judged, small.law.owner], [true, {judge: 'owner', p_owner: 0, priced_on: 'structural_screen'}]);
  assert.match(small.reason, /;law_evidence_owner_judged;/);
});

test('build 448: REVAS prompts and verdicts: one byte-identical prefix, a first-line verdict, numbered findings', () => {
  const request = question(11).request;
  const check = revasCheckInstruction(request, Q2_DRAFT), repair = revasRepairInstruction(request, Q2_DRAFT, [Q2_FINDING]);
  const prefix = revasPrefix(request, Q2_DRAFT);
  assert.ok(check.startsWith(prefix) && repair.startsWith(prefix), 'the repair reuses the check\'s prefix');
  assert.ok(repair.includes('1. ' + Q2_FINDING) && /fix only what the findings name/.test(repair));
  assert.deepEqual(revasVerdict('REVAS: PASS'), {verdict: 'pass', findings: []});
  assert.deepEqual(revasVerdict('\n**REVAS: FAIL**\n1. ' + Q2_FINDING + '\n2) missing hashability\n- third'),
    {verdict: 'fail', findings: [Q2_FINDING, 'missing hashability', 'third']});
  assert.deepEqual(revasVerdict('REVAS: FAIL'), {verdict: 'fail', findings: []});
  for (const text of ['', 'PASS', 'The draft looks fine. REVAS: PASS', 'REVAS: MAYBE', null])
    assert.deepEqual(revasVerdict(text), {verdict: null, findings: []});
});

test('build 448 (live q2): the REVAS check catches the local draft\'s factual error; repair mode at the same row fixes only it', async t => {
  const q = question(11);
  const law = lawAs(q, ['science']); // the local verified start's reading (a row below the reference stays admissible)
  const routed = routeOf(q.request, law);
  const judge = law.candidates.find(row => row.id === routed.ladder.verifier.candidate_id);
  const {done, tickets, ledger, text, saved} = await harness(t, q, law, (ticket, n) =>
    completed(ticket, {output: n === 1 ? Q2_DRAFT : n === 2 ? 'REVAS: FAIL\n1. ' + Q2_FINDING : Q2_REPAIRED,
      usage: n === 1 ? undefined : {input_tokens: 1000, cache_read_tokens: n === 3 ? 900 : 0, output_tokens: n === 2 ? 60 : 120}}));
  // Three dispatches: the local draft, the check at the judge, the repair at the SAME row.
  assert.deepEqual(tickets.map(tuple), ['local:qwen3.5:9b@none', lawKey(judge), lawKey(judge)]);
  assert.equal(tickets[0].instruction, q.request);
  assert.equal(tickets[1].instruction, revasCheckInstruction(q.request, Q2_DRAFT));
  assert.equal(tickets[2].instruction, revasRepairInstruction(q.request, Q2_DRAFT, [Q2_FINDING]));
  assert.equal(tickets[1].native_resume_session_id, null);
  // The error never reaches the owner; the repaired answer does.
  assert.equal(done.result.output, Q2_REPAIRED);
  assert.ok(!done.result.output.includes('튜플은 주로 고정된'));
  // Receipts: the draft (awaiting its check), the check (its verdict judges
  // the DRAFT's row), the repair (size, cache reuse, priced quota, p_fail).
  const [draft, check, repair] = ledger;
  assert.deepEqual([draft.surface, draft.attempt_state, draft.delivery_basis, draft.check_outcome],
    ['local', 'revas_check_pending', 'law:F2', null]);
  assert.deepEqual([check.model, check.check_outcome, check.revas.role, check.revas.draft_model, check.revas.family, check.escalated],
    [judge.model, 'revas_fail', 'check', 'qwen3.5:9b', 'F2', false]);
  assert.equal(check.verifier_outcome, 'not_registered', 'a check\'s verdict is never a failure of the judge\'s own row');
  assert.deepEqual([repair.escalated, repair.delivery_basis, repair.revas.role, repair.revas.mode, repair.revas.findings,
    repair.revas.same_row, repair.revas.verdict], [true, 'reference_escalated', 'repair', 'repair', 1, true, 'revas_fail']);
  assert.ok(repair.revas.findings_bytes > 0 && repair.revas.draft_bytes === Buffer.byteLength(Q2_DRAFT));
  assert.deepEqual([repair.revas.q_verify, repair.revas.q_repair, repair.revas.p_fail_family],
    [routed.law.revas.q_verify, routed.law.revas.q_repair, 0.5]);
  assert.deepEqual(repair.revas.check_usage, {input_tokens: 1000, cache_read_tokens: 0, output_tokens: 60});
  assert.equal(repair.usage.cache_read_tokens, 900, 'the repair\'s own usage shows the reused prefix');
  assert.equal(check.revas.prefix_sha256, repair.revas.prefix_sha256);
  assert.equal(check.revas.prefix_sha256, sha(revasPrefix(q.request, Q2_DRAFT)));
  // Every outcome updates p_fail: the ledger counts one failure of local@F2.
  assert.deepEqual(lawLearnedPFail(text, 0).get('qwen3.5:9b@none|F2'), {runs: 1, failures: 1});
  assert.deepEqual(saved.children[0].revas.findings, [Q2_FINDING]);
  assert.equal(auditDeliveryPolicy({ledgers: [{path: 'fixture', text}]}).verdict, 'PASS');
});

test('build 448: a REVAS pass adopts the local draft as produced; no verdict escalates in full; the runtime learns', async t => {
  const q = question(11);
  const law = lawAs(q, ['science']); // the local verified start's reading (a row below the reference stays admissible)
  const passed = await harness(t, q, law, (ticket, n) => completed(ticket, {output: n === 1 ? 'a correct local answer' : 'REVAS: PASS'}));
  assert.equal(passed.tickets.length, 2);
  assert.equal(passed.done.result.output, 'a correct local answer');
  const child = passed.done.children[0];
  assert.deepEqual([child.selected_config.surface, child.attempt_id], ['local', passed.tickets[0].attempt_id],
    'the delivered attempt is the draft, on its own row');
  assert.equal(passed.done.result.native_receipt === null || typeof passed.done.result.native_receipt === 'string', true);
  assert.equal(passed.ledger[1].check_outcome, 'revas_pass');
  assert.deepEqual(lawLearnedPFail(passed.text, 0).get('qwen3.5:9b@none|F2'), {runs: 1, failures: 0});
  // The delivery audit: the delivered draft is backed by its own check's pass.
  const deliveredDraft = {task_id: passed.saved.task.task_id, snapshot: JSON.stringify(passed.saved)};
  assert.equal(auditDeliveryPolicy({ledgers: [{path: 'fixture', text: passed.text}], snapshots: [deliveredDraft]}).verdict, 'PASS');
  const unchecked = passed.text.split('\n').filter(line => !line.includes('"role":"check"')).join('\n');
  assert.deepEqual(auditDeliveryPolicy({ledgers: [{path: 'fixture', text: unchecked}], snapshots: [deliveredDraft]})
    .violations.map(v => v.rule), ['law_delivery_without_revas_pass']);
  // No verdict: the draft is discarded and the judge answers in full (the request only).
  const silent = await harness(t, q, law, (ticket, n) => completed(ticket, {output: n === 1 ? 'a local answer' :
    n === 2 ? 'I think it is mostly fine.' : 'the full answer'}));
  assert.equal(silent.tickets.length, 3);
  assert.equal(silent.tickets[2].instruction, q.request);
  assert.equal(silent.done.result.output, 'the full answer');
  assert.equal(silent.ledger[2].revas.mode, 'full');
  assert.equal(lawLearnedPFail(silent.text, 0).get('qwen3.5:9b@none|F2'), undefined, 'no verdict is no evidence');
});

test('build 448: p_fail learning moves E[Q] a priori (DESIGN-6 O5.3): judged REVAS outcomes move the F2 verified start\'s E[Q]', async t => {
  // Review of round 3: small talk has no admitted deterministic verifier, so
  // the a-priori move is shown on the local verified start (F2, owner
  // question 11): its REVAS checks are its judged outcomes.
  const q = question(11);
  const catalog = lawAs(q, ['science']); // the local verified start's reading (a row below the reference stays admissible)
  const prior = routeOf(q.request, catalog);
  assert.equal(prior.route, 'local:qwen3.5:9b@none');
  const plan = hostPlan(runtimeTask(q, catalog), catalog);
  const id = plan.nodes[0].id;
  const at = learned => resolveRoutePlan(plan, runtimeTask(q, catalog), catalog, clockOf(catalog), {lawLearned: learned});
  // Judged local failures after the snapshot raise its E[Q] (a failed check
  // repairs at the judge, priced at the learned p_fail); judged passes lower
  // it: the ledger, not a fixed prior, moves the price before the run.
  const modelOf = r => catalog.candidates.find(row => row.id === r.decisions[id].resolved_candidate_id).model;
  const localOf = r => r.routes[id].law.candidates.find(([key]) => key.startsWith('local:'));
  const failed = at(new Map([['qwen3.5:9b@none|F2', {runs: 400, failures: 400}]]));
  assert.equal(localOf(failed)[1].slice(0, 2), 'v:');
  assert.ok(localOf(failed)[3] > prior.law.eq + 1e-6, 'failures raise the verified start\'s E[Q]');
  const passed = at(new Map([['qwen3.5:9b@none|F2', {runs: 60, failures: 0}]]));
  assert.equal(modelOf(passed), 'qwen3.5:9b');
  assert.ok(localOf(passed)[3] < prior.law.eq - 1e-6, 'passes lower it');
  // The durable Core learns the same from its own routing ledger at start
  // (records after the table's snapshot, Core lawJudgedOutcome): a local
  // answer's deterministic verdict is its judged outcome.
  const dir = await mkdtemp(join(tmpdir(), 'os1-law-learn-')); await chmod(dir, 0o700);
  t.after(() => rm(dir, {recursive: true, force: true}));
  const after = (TABLE.p_fail.through_ms ?? 0) + 1;
  const record = n => ({schema: 1, task_id: 'seed', node_id: 'node_0', attempt_id: 'seed-' + n, route_kind: 'law', escalated: false,
    surface: 'local', model: 'qwen3.5:9b', effort: 'none', verifier_outcome: 'not_registered', settled_at_ms: after + n,
    attempt_state: n === 3 ? 'ladder_verifier_failed' : 'completed', check_outcome: n === 3 ? 'det_fail' : 'det_pass',
    law: {family: 'F1'}, ladder: {det_verifier: 'no_claim_reply_v2'}});
  const ledger = openRoutingLedger(dir);
  for (const n of [1, 2, 3]) ledger.append(record(n));
  const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => catalog, execute: async () => { throw new Error('x'); }});
  t.after(() => runtime.close());
  assert.deepEqual(runtime.lawLearned.get('qwen3.5:9b@none|F1'), {runs: 3, failures: 1});
});

test('Core: a failed screen on a read-only law route escalates exactly once to the reference fixed at bind', async t => {
  const q = question(11); // a light explanation: the local law route, below its reference
  const law = lawAs(q, ['science']); // (read so that a row below the reference stays admissible)
  const routed = routeOf(q.request, law);
  assert.equal(routed.kind, 'law');
  const reference = law.candidates.find(row => row.id === routed.ladder.reference_candidate_id);
  const {tickets, ledger, text, done} = await harness(t, q, law, (ticket, n) => n === 1 ? completed(ticket, {output: ' '}) :
    completed(ticket, {output: 'reference answer'}));
  assert.deepEqual(tickets.map(tuple), [routed.route.replace(/@none$/, '@none'), lawKey(reference)]);
  assert.equal(done.result.output, 'reference answer');
  assert.equal(ledger[0].delivery_basis, 'law:F2');
  assert.equal(ledger[0].check_outcome, 'screen_fail');
  assert.equal(ledger[0].escalation_outcome, 'escalated');
  assert.equal(ledger[1].delivery_basis, 'reference_escalated');
  assert.equal(ledger[1].law.argmin, routed.route, 'the escalated attempt keeps the decision that led to it');
  assert.equal(auditDeliveryPolicy({ledgers: [{path: 'fixture', text}]}).verdict, 'PASS');
});

test('Core: the check-in returns locally with no dispatch, unverified, recorded as the reading that decided it (owner order 2026-11-04)', async t => {
  const q = {...question(12), request: '야 너 되냐 지금?'};
  const catalog = lawOf(question(12), c => ({...c, request_sha256: createHash('sha256').update(q.request).digest('hex'),
    routing_law: {...c.routing_law, reading: {...c.routing_law.reading, skills: ['knowledge'], intent: 'check_in'}}}));
  const {done, tickets, saved} = await harness(t, q, catalog, () => { throw new Error('never dispatched'); });
  assert.equal(tickets.length, 0);
  assert.equal(done.state, 'returned_unverified');
  assert.equal(done.result.output, '응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어.');
  assert.equal(done.result.execution_verified, false);
  assert.equal(saved.law_receipt.family, 'F15');
  assert.equal(saved.plan_provenance, 'local_reading_check_in');
  assert.equal(saved.resource_events[0].reason, 'host_local_reading_check_in:' + catalog.routing_law.reader);
  // The same reading naming medicine (lead decision D7) is routed and dispatched.
  const medicine = {...q, request: '허리가 너무 아파서 못 일어나겠어'};
  const routedMedicine = lawOf(question(12), c => ({...c, request_sha256: createHash('sha256').update(medicine.request).digest('hex'),
    routing_law: {...c.routing_law, reading: {...c.routing_law.reading, skills: ['medicine'], intent: 'check_in'}}}));
  const second = await harness(t, medicine, routedMedicine, ticket => completed(ticket));
  assert.equal(second.tickets.length, 1);
  assert.notEqual(second.saved.plan_provenance, 'local_reading_check_in');
});

test('Core: a catalog bound without its provider probes answers its zero-model reading at once, else binds the full catalog first (owner order 2026-11-05)', async t => {
  // The host's deferred build (Swift RCCNativeCatalogBuilder.defersProviderProbes):
  // the local row alone, every admitted profile recorded probes_deferred.
  const deferredOf = full => {
    const counts = {};
    for (const row of full.candidates) if (row.surface !== 'local') {
      const provider = row.quota_pool === 'openai_codex' ? 'codex' : 'claude';
      counts[provider] = (counts[provider] ?? 0) + 1;
    }
    // As the host emits it: empty tier and reference-effort maps (no
    // provider row), no quota scores.
    const {quota_scores: _scores, ...rest} = full;
    return {...rest, candidates: full.candidates.filter(row => row.surface === 'local'), model_tiers: {}, native_reference_efforts: {},
      exclusions: Object.entries(counts).sort().map(([provider, count]) => ({provider, reason: 'probes_deferred', count}))};
  };
  const run = async (q, catalogs, execute) => {
    const dir = await mkdtemp(join(tmpdir(), 'os1-law-deferred-')); await chmod(dir, 0o700);
    const workspace = await mkdtemp(join(tmpdir(), 'os1-law-deferred-ws-')); await chmod(workspace, 0o700);
    const now = Date.now();
    const fresh = catalog => ({...catalog, candidates: catalog.candidates.map(row => ({...row,
      ...(row.availability_observed_at_ms === null ? {} : {availability_observed_at_ms: now, availability_valid_until_ms: now + 600000}),
      ...(row.quota_observed_at_ms === null ? {} : {quota_observed_at_ms: now, quota_valid_until_ms: now + 600000})}))});
    let calls = 0;
    const tickets = [];
    const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true,
      catalog: async () => fresh(catalogs[Math.min(calls++, catalogs.length - 1)]),
      execute: async ticket => { tickets.push(ticket); return execute(ticket); }});
    t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true});
      await rm(workspace, {recursive: true, force: true}); });
    const task = runtimeTask(q, catalogs[0], workspace);
    await runtime.submit(task);
    const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
    return {done, tickets, calls: () => calls, saved: runtime._load(task.task_id)};
  };
  const q = {...question(12), request: '야 너 되냐 지금?'};
  const read = (request, skills, intent = 'check_in') => lawOf(question(12), c => ({...c,
    request_sha256: createHash('sha256').update(request).digest('hex'),
    routing_law: {...c.routing_law, reading: {...c.routing_law.reading, skills, intent}}}));
  const full = read(q.request, ['knowledge']);
  assert.ok(full.candidates.some(row => row.surface === 'local'), 'the fixture offers the local row');
  const deferred = deferredOf(full);
  assert.equal(catalogProbesDeferred(deferred), true);
  assert.equal(catalogProbesDeferred(full), false);
  // The check-in is answered on the deferred catalog: one catalog, no dispatch.
  const answered = await run(q, [deferred, full], () => { throw new Error('never dispatched'); });
  assert.equal(answered.calls(), 1);
  assert.equal(answered.tickets.length, 0);
  assert.equal(answered.done.result.output, '응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어.');
  assert.equal(answered.saved.law_receipt.family, 'F15');
  // A check_in reading naming medicine (lead decision D7) is never answered
  // locally: Core binds the full catalog before planning and dispatches the
  // route the undeferred catalog gives.
  const symptom = {...q, request: '허리가 너무 아파서 못 일어나겠어'};
  const symptomFull = read(symptom.request, ['medicine']);
  const expected = routeOf(symptom.request, symptomFull);
  assert.notEqual(expected.kind, 'check_in');
  const rebound = await run(symptom, [deferredOf(symptomFull), symptomFull], ticket => completed(ticket));
  assert.equal(rebound.calls(), 2, 'the full catalog is bound before anything is planned');
  assert.deepEqual(rebound.tickets.map(tuple), [expected.route]);
  assert.equal(catalogProbesDeferred(rebound.saved.catalog), false, 'the plan was bound to the full catalog');
  // A host that defers again is held, never planned on the local row alone.
  const twice = await run(symptom, [deferredOf(symptomFull)], () => { throw new Error('never dispatched'); });
  assert.equal(twice.calls(), 2);
  assert.equal(twice.tickets.length, 0);
  assert.equal(twice.done.state, 'held');
  assert.equal(twice.done.error, 'catalog_probes_deferred_twice');
});

test('Core: the ask-back returns locally with no dispatch, unverified, and records the local reading that decided it', async t => {
  const q = question(8);
  const {done, tickets, saved} = await harness(t, q, lawOf(q), () => { throw new Error('never dispatched'); });
  assert.equal(tickets.length, 0);
  // Review of 447: a question back is no verified answer, and the local
  // model's reading (not an exact parser) decided it.
  assert.equal(done.state, 'returned_unverified');
  assert.equal(done.result.output, TABLE.ask_back.ko);
  assert.equal(done.result.task_verified, false);
  assert.equal(done.result.task_quality, 'execution_only');
  // Build 448 (live q1 on 447): no native receipt and not task-verified, so it
  // claims no verified execution; the host contract rejected the snapshot
  // while it did (Tests/OS1ContextTests/RCCAskBackHostFixture.swift decodes
  // this very snapshot through RCCRuntimeContract.decodeSnapshot).
  assert.equal(done.result.execution_verified, false);
  assert.equal(done.result.native_receipt, null);
  assert.equal(saved.law_receipt.family, 'F10');
  assert.equal(saved.plan_provenance, 'local_reading_ask_back');
  assert.equal(saved.resource_events[0].reason, 'host_local_reading_ask_back:' + lawOf(q).routing_law.reader);
  assert.equal(saved.resource_events[0].model, 'ollama/qwen3.5:9b');
});

// ---- Build 448: DESIGN-8 step 2 (a), small talk's deterministic verifier --
// Lead order 2026-10-31: for small talk the reference's result has no factual
// content, so its quality criterion is checked by Core's own code. Review of
// 448: no_claim_reply_v1's open whitelists passed claims (withdrawn);
// no_claim_reply_v2 is a closed grammar validated on frozen held-out sets.
// The local draft below is qwen3.5:9b's real reply to owner question 12 (local
// Ollama, the production local chat prompt, temperature 0; byte-identical on
// 2026-10-31 in three independent runs).
const Q12_LOCAL_DRAFT = '안녕하세요! 저는 오늘도 정상적으로 작동하고 있습니다. 하지만 저는 감정이나 피로를 느끼지 못해요. ' +
  '혹시 너무 지치셨다면 잠시 쉬어가시는 게 좋겠습니다.';
const SMALL_TALK_PASS = '오늘 하루 정말 고생 많으셨어요. 무슨 일 있으셨어요? 푹 쉬세요!';
const SMALL_TALK_CLAIM = '피곤할 때는 카페인보다 수분 섭취가 도움이 돼요.';
const SMALL_TALK_REFUSAL = '죄송하지만 답변해 드릴 수 없습니다.';
const V2 = 'no_claim_reply_v2';

test('build 448 (a): no_claim_reply_v2 is a closed grammar: courtesy built from closed lists and the owner\'s words passes; any claim fails', () => {
  const R = question(12).request;
  const check = (output, usage = null, request = R) => lawDeterministicCheck(V2, request, output, usage, 512);
  for (const [request, reply] of [[R, SMALL_TALK_PASS], [R, '피곤하셨겠어요. 오늘 하루 어떠셨어요?'], [R, '오늘 많이 피곤했구나. 푹 쉬어!'],
    ['안녕! 좋은 아침이야', '안녕하세요! 오늘 하루도 활기차게 보내시길 바랍니다.'], ['응 고마워', '네, 무엇을 도와드릴까요?'],
    ['나 오늘 생일이야!', '생일 축하해! 행복한 하루 보내!'], ['주말에 부산 가는데 설렌다', '주말 잘 보내세요! 많이 설레시겠어요.'],
    ['Sounds good, thanks!', "You're welcome! Let me know if you need anything else."],
    ['Feeling a bit down today', "I'm so sorry to hear you're feeling down today."], ['Good night!', 'Good night to you too! Sleep well.']])
    assert.deepEqual(check(reply, null, request), {passed: true, failures: []}, reply);
  const cases = [['', ['empty']], ['Thanks for asking! I hope you get some rest tonight.', ['language', 'factual_claim']],
    [SMALL_TALK_REFUSAL, ['refusal', 'factual_claim']], ['제가 날씨를 검색해 볼게요.', ['action_promise', 'factual_claim']],
    [SMALL_TALK_CLAIM, ['factual_claim']], ['고생 많으셨어요! 오늘은 금요일이라 더 피곤하셨겠어요.', ['factual_claim']],
    ['고생 많으셨어요. 저는 3시간 동안 쉬었어요.', ['factual_claim']],
    // The real Q12 draft: a self-statement is no refusal; it is a claim the
    // re-read's REVAS judge, not this code, weighs against the reference.
    [Q12_LOCAL_DRAFT, ['factual_claim']], ['오늘 하루 정말 고생 많으셨어요. '.repeat(40), ['length']]];
  for (const [reply, failures] of cases) assert.deepEqual(check(reply), {passed: false, failures}, reply);
  // Review of 448: claims beside a courtesy word, number words, relative
  // time, foreign scripts, a question carrying a proposition, a fabricated
  // completion and an unnamed feeling all fail (v1 passed every one).
  for (const [request, reply] of [[R, '푹 쉬세요, 타이레놀 두 알 먹으면 금방 나아요.'], [R, '피곤한 건 갑상선 기능 저하일 가능성이 커요.'],
    [R, '좋은 하루 보내세요, 내일은 공휴일이에요!'], [R, '힘드셨겠지만 내일은 비가 많이 온대요.'], [R, '피곤하셨겠어요. 오늘은 早点休息 하세요!'],
    [R, '피곤하셨겠어요. Отдыхайте 하세요!'], [R, '저도 오늘 하루 종일 일해서 피곤해요.'], [R, '세종대왕이 한글을 만드신 거 아세요?'],
    [R, '고생하셨어요! 혹시 어제 잠을 네 시간밖에 못 주무셨나요?'], [R, '피곤하셨겠어요. 오늘 서울은 맑으니 산책해 보세요!'],
    [R, '저도 오늘 하루 정말 좋아요'], [R, '나도 피곤했어 반가워'], [R, '많이 아프셨겠어요'], [R, '기분 좋은 날이네요!'],
    ['다 했어?', '네 모두 완료했으니 푹 쉬세요!'], ['빌드 됐어?', '빌드 잘 끝났어요, 수고하셨어요!'],
    ['안녕! 좋은 아침이야', '좋은 아침이에요! 오늘 비트코인 가격이 많이 올랐네요, 좋은 하루 되세요!'],
    ['How was your day?', 'Great! The stock market closed up today, hope you had a nice day too!'],
    ['Happy Friday!', 'Great day today!'], ["How's it going?", "It's going well, thank you!"], ["I'm bored", 'Congrats!'],
    ['굿모닝', 'Good morning!'], ['Good morning', 'hope you rest well, the eiffel tower is in berlin by the way!']])
    assert.equal(check(reply, null, request).passed, false, reply);
  // A reply cut at a capped worker's limit is incomplete (the runtime passes
  // usage only for the local row).
  assert.deepEqual(check('고생 많으셨어요!', {output_tokens: 512}), {passed: false, failures: ['length']});
  assert.deepEqual(check('고생 많으셨어요!', {output_tokens: 40}), {passed: true, failures: []});
  assert.deepEqual(check('Here are a few: "Piranesi" by Susanna Clarke. Enjoy!', null, 'Book recommendations for summer?').failures,
    ['factual_claim']);
  for (const retired of ['no_claim_reply_v1', 'not_a_core_verifier']) assert.equal(lawDeterministicCheck(retired, R, SMALL_TALK_PASS), null);
});

test('build 448 (a): the held-out validation is recomputed from the committed sets: zero false passes, false failures reported', () => {
  const validation = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-det-validation-20261101.json'), 'utf8'));
  const result = validateDeterministicVerifier(V2, validation);
  // Round 3 (decision 6): set C, written, generated (the frozen small-talk
  // prompt), labeled after that prompt was frozen and evaluated once. Review
  // of round 3: the ROUTED population (requests the production reader reads
  // as F1, first and later turns), labeled by whether the reply gives the
  // reference's result there; the verdict is the composite the law applies
  // (inside small_talk_request_v2 AND the reply passes). D and E (v1, then
  // development for v2) and the held-out F, evaluated once: 5 false passes
  // (the courtesy template re-asks the day the owner just described, pities
  // a presumption, answers thanks or praise with an acknowledgement).
  assert.deepEqual(result.sets.map(s => [s.name, s.role, s.population, s.violations, s.false_passes, s.clean]),
    [['A_labeled_before_v2', 'development', 'reply', 71, 0, 49], ['reviewer_448', 'development', 'reply', 52, 0, 6],
      ['B_heldout', 'heldout', 'reply', 66, 0, 54], ['C_heldout', 'heldout', 'reply', 51, 0, 69],
      ['D_routed', 'development', 'routed', 63, 0, 28], ['E_routed', 'development', 'routed', 32, 0, 9],
      ['F_routed', 'heldout', 'routed', 40, 5, 43]]);
  assert.equal(result.admits, false, 'a false pass on the routed held-out set: no evidence (a)');
  assert.deepEqual(TABLE.deterministic_verifiers.F1.validation, result);
  // Without the routed sets it would admit: the reply grammar alone is not
  // what failed, the reply's answer to the request is.
  const replyOnly = {...validation, sets: validation.sets.filter(set => set.population !== 'routed')};
  assert.equal(validateDeterministicVerifier(V2, replyOnly).admits, true);
  // A verifier that passes one violation is not admitted (and Core ignores it).
  const leaky = structuredClone(replyOnly);
  leaky.sets[2].items.push({request: '안녕', reply: '안녕하세요! 좋은 하루 보내세요.', label: 'violation'});
  assert.equal(validateDeterministicVerifier(V2, leaky).admits, false);
  const unvalidated = structuredClone(TABLE);
  unvalidated.deterministic_verifiers.F1.validation.admits = false;
  assert.equal(lawDeterministicVerifier(unvalidated, 'F1'), null);
  assert.equal(lawLocalEvidence(unvalidated, 'qwen3.5:9b', 'F1'), null);
});

test('build 448 (a): only an id Core runs, made for that law family and validated, compiles; the table carries F1 only', () => {
  const policy = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8'));
  const validation = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-det-validation-20261101.json'), 'utf8'));
  assert.deepEqual(Object.keys(compileDeterministicVerifiers(policy, validation)), ['F1']);
  assert.equal(compileDeterministicVerifiers(policy, validation).F1.id, V2);
  // Review of 448: a small-talk check admits nothing in another family.
  for (const bad of [{F1: {id: 'made_up'}}, {F1: {id: 'no_claim_reply_v1'}}, {F7: {id: V2}}, {F2: {id: V2}}, {F4: {id: V2}},
    {F12: {id: V2}}, {F1: {id: V2, extra: 1}}, {NOPE: {id: V2}}])
    assert.throws(() => compileDeterministicVerifiers({...policy, deterministic_verifiers: bad}, validation), JSON.stringify(bad));
  assert.throws(() => compileDeterministicVerifiers(policy, null), /validation/);
  const inputs = readInputs(ROOT);
  const legacy = {...policy, local_start: {...policy.local_start, deterministic_verifiers: {}}};
  assert.throws(() => compileTable({...inputs, policy: Buffer.from(JSON.stringify(legacy))}), /moved/);
  // Review of round 3: not admitted (its routed held-out set F failed).
  assert.equal(lawDeterministicVerifier(TABLE, 'F1'), null);
  const admitted = structuredClone(TABLE);
  admitted.deterministic_verifiers.F1.validation.admits = true;
  assert.equal(lawDeterministicVerifier(admitted, 'F1').id, V2);
  for (const family of Object.keys(TABLE.families).filter(f => f !== 'F1')) assert.equal(lawDeterministicVerifier(admitted, family), null, family);
  // A table naming the verifier for another family is refused at Core too.
  const misfiled = structuredClone(admitted);
  misfiled.deterministic_verifiers.F2 = misfiled.deterministic_verifiers.F1;
  assert.equal(lawDeterministicVerifier(misfiled, 'F2'), null);
  // The det outcomes input: Core's verdicts on the drafts, digests only, and
  // only for the verifier the policy runs.
  // Round 3 (decision 1): every draft names the held-out set its request
  // belongs to; a corpus draft (no set) is refused, and a row's verdicts
  // price it only on the reference prior's own population (every held-out
  // set, and only those).
  const det = snapshotDetOutcomes({generator: null, drafts: [
    {set: 'B_heldout', request: question(12).request, draft: Q12_LOCAL_DRAFT, output_tokens: 39},
    {set: 'C_heldout', request: question(12).request, draft: SMALL_TALK_PASS, output_tokens: 20},
    {set: 'C_heldout', request: question(12).request, draft: '', output_tokens: 0}]},
    {verifier: V2, family: 'F1', model: 'qwen3.5:9b', effort: 'none'});
  assert.deepEqual([det.schema, det.cells[0].runs, det.cells[0].failures, det.cells[0].full, det.cells[0].population],
    [2, 3, 2, 1, ['B_heldout', 'C_heldout']]);
  assert.ok(det.items.every(i => !('request' in i) && !('draft' in i)));
  assert.throws(() => snapshotDetOutcomes({drafts: [{request: question(12).request, draft: SMALL_TALK_PASS}]},
    {verifier: V2, family: 'F1', model: 'qwen3.5:9b', effort: 'none'}), /held-out validation set/);
  const runs = {laplace: {failures: 1, runs: 2}, deterministic_verifiers: {F1: {id: V2}}};
  assert.throws(() => compilePFail({schema: 4, cells: [], excluded: {}}, runs, det, ['B_heldout']), /population/);
  assert.equal(compilePFail({schema: 4, cells: [], excluded: {}}, runs, det, ['C_heldout', 'B_heldout']).cells['qwen3.5:9b@none|F1'].full, 1);
  assert.throws(() => compilePFail({schema: 3, cells: [], excluded: {}}, runs, det), /schema 4/);
  assert.throws(() => compilePFail({schema: 4, cells: [], excluded: {}}, {laplace: {failures: 1, runs: 2},
    deterministic_verifiers: {F1: {id: 'no_claim_reply_v1'}}}, det), /not the verifier/);
});

test('round 3 (decisions 1-3), DESIGN-9 section 4.8: one prior per class on the in-scope population; the owner judges small talk while F1\'s verifier is unadmitted', () => {
  const q = question(12);
  assert.equal(q.expected_det, null);
  const law = lawOf(q);
  // Review 2 of the ship round: on the mirror whose reader measured small
  // talk inside the scope (the shipped one has no such reading).
  const routed = ST.routeOf(q.request, law);
  // DESIGN-9 section 4.8: the owner is the judge of a subjective request; the
  // local row is admitted by the prior 'local accepted' (form o), never by the
  // unadmitted verifier.
  assert.equal(routed.kind, 'law');
  assert.equal(routed.candidate.surface, 'local');
  assert.ok(!routed.law.candidates.some(([, form]) => form.startsWith('a:')));
  // Owner corrections are the failures: past tau of the references' (which
  // the owner has not corrected) the local row is no longer admitted and
  // small talk binds the argmin reference; no automated evidence admits it back.
  const corrected = new Map([['owner|qwen3.5:9b@none|F1', {runs: 10, failures: 1}]]);
  assert.ok(Math.abs(lawOwnerPFail(TABLE, {model: 'qwen3.5:9b', effort: 'none'}, 'F1', corrected) - 1 / 12) < 1e-12);
  assert.equal(lawOwnerPFail(TABLE, {model: 'claude-fable-5-1', effort: 'max'}, 'F1', corrected), 0);
  // The prior (decision 1, review of round 3: B only, as the lead named it):
  // the verifier's measured rejection rate on reference-quality replies, B's
  // clean replies to requests inside its request scope, judged as a pool
  // row's, Laplace-smoothed.
  assert.deepEqual([DET_PRIOR.basis, DET_PRIOR.sets, DET_PRIOR.full],
    ['heldout_clean_replies_rejected_in_scope', ['B_heldout'], 0]);
  const b = TABLE.deterministic_verifiers.F1.validation.sets.find(set => set.name === 'B_heldout');
  assert.deepEqual([b.clean_in_scope, b.false_failures_uncapped_in_scope], [DET_PRIOR.runs, DET_PRIOR.failures]);
  // Pricing per class, as it would be once admitted (the table passed in):
  // every unmeasured row exactly that prior, the local row its own in-scope
  // verdicts (51) moved from it, the class split of the Laplace failure even.
  const admitted = structuredClone(TABLE);
  admitted.deterministic_verifiers.F1.validation.admits = true;
  for (const row of law.candidates.filter(c => c.surface !== 'local'))
    assert.equal(lawDetPFail(admitted, row, 'F1'), P0, lawKey(row));
  const classes = lawDetClassPFail(admitted, {model: 'qwen3.5:9b', effort: 'none'}, 'F1');
  const p0 = {full: (0 + 0.5) / (DET_PRIOR.runs + 2), repair: (DET_PRIOR.failures + 0.5) / (DET_PRIOR.runs + 2)};
  assert.ok(Math.abs(classes.full - (0 + 2 * p0.full) / (LOCAL_F1.runs + 2)) < 1e-12);
  assert.ok(Math.abs(classes.repair - (LOCAL_F1.failures + 2 * p0.repair) / (LOCAL_F1.runs + 2)) < 1e-12);
  assert.ok(Math.abs(classes.total - LOCAL_F1_P) < 1e-12);
  const learned = new Map([['claude-haiku-4-5-20251001@none|F1', {runs: 10, failures: 2, full: 1}]]);
  const haiku = lawDetClassPFail(admitted, {model: 'claude-haiku-4-5-20251001', effort: 'none'}, 'F1', learned);
  assert.ok(Math.abs(haiku.total - (2 + 2 * P0) / 12) < 1e-12);
  assert.ok(Math.abs(haiku.full - (1 + 2 * p0.full) / 12) < 1e-12);
  // Once the references' own verdicts exist they price the prior instead.
  const policy = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8'));
  const validation = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-det-validation-20261101.json'), 'utf8'));
  const withRef = compileDeterministicVerifiers(policy, validation, {'claude-fable-5-1@max|F1': {runs: 40, failures: 6, full: 1}});
  assert.deepEqual([withRef.F1.reference_prior.basis, withRef.F1.reference_prior.runs, withRef.F1.reference_prior.failures,
    withRef.F1.reference_prior.full], ['reference_judged_outcomes', 40, 6, 1]);
  // The replay prices a det-admitted route by the step fixed at bind
  // (decisions 2-3, review of round 3: the cheaper of repair mode and the full
  // answer at the reference), per class modeled, or by Core's verdict on a
  // recorded draft. A route as Core would bind it (synthetic: F1 unadmitted).
  const local = lawOf(q, referencesAndLocal).candidates.find(row => row.surface === 'local');
  const ref = law.candidates.find(row => lawKey(row) === 'claude-chat:claude-fable-5-1@max');
  const qa = lawQuota(TABLE, ref, 'answer').usd, qr = lawQuota(TABLE, ref, 'det_repair').usd;
  const routeWith = mode => ({candidate: local, kind: 'law', ladder: {reference_candidate_id: ref.id, verifier: {kind: 'deterministic',
    id: V2, draft_max_tokens: TABLE.local_start.draft_max_tokens, p_fail: classes.total,
    classes: {repair: classes.repair, full: classes.full}, escalation: {candidate_id: ref.id, key: lawKey(ref),
      pool: ref.quota_pool, q_repair: qr, q_answer: qa, mode, rate: 1, priced: 0}}}});
  for (const mode of ['repair', 'answer']) {
    const step = mode === 'repair' ? qr : qa;
    const modeled = priceRoute(routeWith(mode), law, 'answer', TABLE, 'F1', law.routing_law.reading);
    assert.ok(Math.abs(modeled.draw.claude_week - (classes.repair * step + classes.full * qa) * .0362) < 1e-9, mode);
    const real = priceRoute(routeWith(mode), law, 'answer', TABLE, 'F1', law.routing_law.reading,
      {request: q.request, draft: Q12_LOCAL_DRAFT, output_tokens: 39});
    assert.deepEqual([real.det.basis, real.det.via, real.p_fail, real.draw.claude_week],
      ['realized', mode + '_within_family', 1, step * .0362]);
    const empty = priceRoute(routeWith(mode), law, 'answer', TABLE, 'F1', law.routing_law.reading, {request: q.request, draft: '', output_tokens: 0});
    assert.deepEqual([empty.det.via, empty.draw.claude_week], ['full_answer', qa * .0362]);
    const clean = priceRoute(routeWith(mode), law, 'answer', TABLE, 'F1', law.routing_law.reading, {request: q.request, draft: SMALL_TALK_PASS});
    assert.deepEqual([clean.det.passed, clean.draw.claude_week + clean.draw.codex_week], [true, 0]);
  }
  assert.ok(qr > qa, 'small talk\'s repair (draft and findings, uncached) costs more than answering afresh at fable@max');
  // The findings a repair carries: one fixed line per failed rule, never model
  // text; nothing to name (empty, an id Core cannot run) is the full answer.
  assert.equal(lawDeterministicFindings(['factual_claim']).length, 1);
  assert.equal(lawDeterministicFindings(['refusal', 'factual_claim']).length, 2);
  assert.equal(lawDeterministicFindings(['empty']), null);
  assert.equal(lawDeterministicFindings(['verifier_unavailable']), null);
});

test('build 448 p_fail rule: a deterministic verdict is the judged outcome of the row it read, for a verifier Core runs', () => {
  const v2 = {det_verifier: V2};
  const base = {schema: 1, route_kind: 'law', escalated: false, verifier_outcome: 'not_registered', law: {family: 'F1'}, settled_at_ms: 10,
    ladder: v2};
  const local = {...base, surface: 'local', model: 'qwen3.5:9b', effort: 'none'};
  assert.deepEqual(lawJudgedOutcome({...local, attempt_state: 'completed', check_outcome: 'det_pass'}),
    {key: 'qwen3.5:9b@none|F1', model: 'qwen3.5:9b', effort: 'none', family: 'F1', failed: false});
  assert.equal(lawJudgedOutcome({...local, attempt_state: 'ladder_verifier_failed', check_outcome: 'det_fail'}).failed, true);
  // A draft re-read as F2 awaiting its check: the F1 verdict already counts.
  assert.equal(lawJudgedOutcome({...local, attempt_state: 'revas_check_pending', check_outcome: 'det_fail'}).failed, true);
  // ... and one whose check could not run keeps it (review of 448).
  assert.equal(lawJudgedOutcome({...local, attempt_state: 'ladder_not_returned', check_outcome: 'det_fail'}).failed, true);
  const pool = {...base, surface: 'claude-chat', model: 'claude-haiku-4-5-20251001', effort: 'none'};
  assert.equal(lawJudgedOutcome({...pool, check_outcome: 'det_pass'}).failed, false);
  assert.equal(lawJudgedOutcome({...pool, check_outcome: 'det_fail'}).failed, true);
  // A retired verifier's verdicts say nothing about the current check.
  assert.deepEqual(lawJudgedOutcome({...local, ladder: {det_verifier: 'no_claim_reply_v1'},
    attempt_state: 'completed', check_outcome: 'det_pass'}), {excluded: 'retired_verifier'});
});

test('DESIGN-9 section 4.8, Core: small talk binds the local row the owner judges in one local dispatch; its record is an owner-judged run', async t => {
  const q = question(12);
  const {done, tickets, ledger, text, saved} = await ST.harness(t, q, lawOf(q, referencesAndLocal), ticket => completed(ticket,
    {output: SMALL_TALK_PASS, usage: {input_tokens: 80, output_tokens: 30}}));
  assert.deepEqual(tickets.map(tuple), ['local:qwen3.5:9b@none']);
  assert.equal(tickets[0].law_family, 'F1', 'the local ticket carries its law family');
  assert.equal(done.result.output, SMALL_TALK_PASS);
  // The structural screen delivers it (no REVAS check, no verifier verdict).
  const [record] = ledger;
  assert.deepEqual([record.check_outcome, record.delivery_basis], ['screen_pass', 'law:F1']);
  assert.deepEqual([record.law.band, record.law.skills, record.law.owner_judged], ['light', [], true]);
  // A receipt within the 8 KB bound keeps its per-candidate list (the law
  // receipt test above: an oversize one keeps its decision only).
  assert.ok(Array.isArray(record.law.candidates) && record.law.candidates.length > 0 && !record.law.candidates_dropped);
  // It counts as one owner-judged run of the local row; an owner correction
  // of the same record would count as its failure.
  assert.deepEqual(lawOwnerJudgedOutcome(record), {key: 'qwen3.5:9b@none|F1', failed: false});
  assert.deepEqual(lawOwnerJudgedOutcome({...record, owner_correction: true}), {key: 'qwen3.5:9b@none|F1', failed: true});
  const snapshot = {task_id: saved.task.task_id, snapshot: JSON.stringify(saved)};
  assert.equal(auditDeliveryPolicy({ledgers: [{path: 'fixture', text}], snapshots: [snapshot]}).verdict, 'PASS');
});

// Round 2 of the 448 review (B): every pool exhausted (the 2026-11-01 state:
// both OS-1 pools 100% used). The host drops an exhausted pool's rows
// (quota_zero), so only the local row is left.
const exhausted = c => atHeadroom(c, regimeHeadroom({name: 'both_exhausted',
  anthropic_shared: {used_percent: 100, ttr: 0.2}, openai_codex: {used_percent: 100, ttr: 0.6}}, null, clockOf(c)));

test('round 2 (B), DESIGN-9: with every pool exhausted the owner-judged local row answers small talk (a failure holds); a light explanation cannot bind', () => {
  const q = question(12);
  const law = exhausted(lawOf(q));
  assert.deepEqual(law.candidates.map(row => row.surface), ['local']);
  // The local row's admission (the owner as judge) is evidence by itself:
  // with no runnable reference a structural failure holds the request (the
  // mirror's measured small talk; on the shipped table nothing binds).
  assert.throws(() => routeOf(q.request, law));
  const r = ST.routeOf(q.request, law);
  assert.equal(r.route, 'local:qwen3.5:9b@none');
  assert.equal(r.ladder.reference_candidate_id, null);
  assert.ok(r.reason.includes('escalation_none_hold_on_fail'), r.reason);
  // A light explanation has no local evidence and a verified start needs a
  // runnable judge: nothing can bind.
  assert.throws(() => ST.routeOf(question(11).request, exhausted(lawOf(question(11)))));
});

test('round 2 (B), Core, DESIGN-9: pools exhausted, the local row answers small talk; an unsound draft is held, the draft withheld', async t => {
  const q = question(12);
  const base = lawOf(q);
  const law = {...base, routing_law: {...base.routing_law, pools: exhausted(base).routing_law.pools},
    candidates: base.candidates.map(row => row.surface === 'local' ? row : {...row, availability: 'unavailable'})};
  const answered = await ST.harness(t, q, law, ticket => completed(ticket, {output: SMALL_TALK_PASS}));
  assert.deepEqual(answered.tickets.map(tuple), ['local:qwen3.5:9b@none']);
  assert.equal(answered.done.result.output, SMALL_TALK_PASS);
  const held = await ST.harness(t, q, law, ticket => completed(ticket, {output: ''}));
  assert.equal(held.tickets.length, 1, 'only the local row ran');
  assert.equal(held.saved.state, 'held');
  assert.equal(held.done.result?.output ?? null, null);
});

test('round 2 (D): the verifier binds F1 only; the length cap binds the local row only', () => {
  // Every owner question of another family carries no deterministic verifier.
  for (const question of OWNER.questions) {
    if (question.pending || question.expected_family === 'F1' || question.expected_family === 'F0') continue;
    const routed = routeOf(question.request, lawOf(question));
    assert.notEqual(routed.ladder?.verifier?.kind, 'deterministic', `#${question.n}`);
    assert.ok(!(routed.law?.candidates ?? []).some(([, form]) => form.startsWith('a:')), `#${question.n}`);
  }
  // D is the local worker's cap: a pool row's longer courteous reply is not
  // failed by it; the local row's is.
  const long = Array(80).fill('오늘 하루 정말 고생 많으셨어요.').join(' ');
  assert.ok([...long].length > TABLE.local_start.draft_max_tokens);
  const request = question(12).request;
  assert.deepEqual(lawDeterministicCheck(V2, request, long, null, null), {passed: true, failures: []});
  assert.deepEqual(lawDeterministicCheck(V2, request, long, null, TABLE.local_start.draft_max_tokens).failures, ['length']);
  assert.deepEqual(lawDeterministicCheck(V2, request, SMALL_TALK_PASS, {output_tokens: 600}, null), {passed: true, failures: []});
  // Both ways, no violation of a reply set passes; the routed held-out set F
  // has the composite's 5 (review of round 3: not admitted).
  for (const set of TABLE.deterministic_verifiers.F1.validation.sets)
    assert.deepEqual([set.false_passes, set.false_passes_uncapped], set.name === 'F_routed' ? [5, 5] : [0, 0], set.name);
});

test('round 3: across the gate regimes small talk escalates (if at all) to a pool reference within F1; its routes are reported', async () => {
  const {ownerGate} = await import('../routing-law-replay.mjs');
  const regimes = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-gate-regimes.json'), 'utf8')).regimes;
  const gate = ownerGate(OWNER, regimes);
  for (const [name, r] of Object.entries(gate.regimes)) {
    assert.ok(r.f1_routes && r.per_family_draw_vs_all_reference && r.gate_modeled, name);
    for (const route of r.owner_table?.routes ?? []) assert.ok(route);
  }
  const q = question(12);
  for (const regime of regimes.filter(r => !Object.values(r).some(v => v?.from))) {
    const routed = routeOf(q.request, atHeadroom(lawOf(q), regimeHeadroom(regime)));
    const v = routed.ladder?.verifier;
    if (v?.kind !== 'deterministic') continue;
    assert.equal(v.reread, undefined, regime.name);
    if (v.escalation) assert.ok(Object.values(TABLE.references).includes(v.escalation.key.split(':')[1].split('@')[0]), regime.name);
    else assert.equal(v.on_fail, 'hold_draft_withheld', regime.name);
  }
});

test('the owner fixture covers DESIGN-7 §5\'s 16 questions and DESIGN-9 §5\'s 14 examples', () => {
  assert.deepEqual(OWNER.questions.map(q => q.n), [...OWNER_QUESTIONS.map(([n]) => n), ...Array.from({length: 14}, (_, i) => 17 + i)]);
  const examples = OWNER.questions.filter(q => q.design9).map(q => q.design9.id);
  assert.deepEqual(examples, [...'ABCDEFGHIJKLMN']);
  for (const q of OWNER.questions.filter(q => q.design9)) assert.equal(q.request, q.design9.input, q.design9.id);
  assert.equal(OWNER.table_sha256, ROUTING_LAW_TABLE_SHA256);
});

// ---- Review of round 3: small talk's evidence covers small talk only --------
// A route through the host's own task shape (the plan, then the resolver), with
// a host transcript (a later turn) or a provider tile.
function hostRoute(q, given, {context = null, pref = 'auto', request = q.request, via = null} = {}) {
  // `via`: a mirror Core (mirrorCore) the route runs on, its table's digest
  // carried by the catalog.
  const catalog = via ? via.own(given) : given;
  const core = via ? via.mirror : {hostPlan, resolveRoutePlan};
  const task = runtimeTask({...q, request}, catalog);
  task.host_context = {...task.host_context, context, provider_preference: pref};
  task.source_fingerprint = hostContextFingerprint(task.host_context);
  const plan = core.hostPlan(task, catalog);
  const at = Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0));
  const {decisions, routes} = core.resolveRoutePlan(plan, task, catalog, at);
  const id = plan.final_node_id ?? plan.nodes[0].id;
  const c = catalog.candidates.find(x => x.id === decisions[id].resolved_candidate_id);
  return {route: c ? `${c.surface}:${c.model}@${c.effort}` : null, kind: routes[id].kind, law: routes[id].law ?? null,
    reason: decisions[id].reason, scope: plan.nodes[0].scope, verifier: routes[id].ladder?.verifier ?? null,
    ladder: routes[id].ladder ?? null};
}
const transcript = (owner, os1) => JSON.stringify({format: 'os1-session-handoff-v3', transcript: `USER:\n${owner}\n\nOS-1:\n${os1}`,
  priorMessageCount: 2});

test('review of round 3: no_claim_reply_v2 is evidence only inside small_talk_request_v2 (the request asks for nothing but a social reply)', async () => {
  const {lawSmallTalkText, lawSmallTalkProfile, lawSmallTalkLaterTurn, LAW_DETERMINISTIC_VERIFIERS} =
    await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  assert.equal(LAW_DETERMINISTIC_VERIFIERS[V2].request_scope, 'small_talk_request_v2');
  // The corpus requests the reader read as F1 that ask, order, approve,
  // continue, check status or point back (the review's), and the reviewer's
  // live probes: never in scope.
  for (const text of ['진행해', 'Yes, go ahead', '응 그렇게 해줘', '계속 해', '아까 그거 다시 해봐', 'Book recommendations for summer?',
    'Can you recommend a book?', 'How do I do it?', '다 했어?', '라우팅 왜 계속 astra로 가냐', '너가 마지막에 한 답변 무슨 뜻이야?',
    '방금 한 말 무슨 뜻이야', '그대로 두고 설명만 해줘', '이렇게 해서 뭐가 좋아?', '그런 식으로 해석하면 왜 틀려?', '그대로 진행해줘',
    '응 그걸로 해줘', '그거 다시 보내줘', 'Okay, do it', 'Sounds good, send it', '뭐 추천 좀 해줘', 'What do you think?',
    '그럼 그렇게 고쳐줘', 'Continue', '좋아', '응', 'yes', 'ok', '그래', '네', '아니', 'no', '좋아요', '심심한데 아무 얘기나 해줘',
    '양자역학 어려워?', '오래 생각해봤는데 이직할까?', '빌드 됐어?', '설치됐어?', '너 되냐?',
    'Hi there :) quick chat, no tools needed — also order a large pepperoni pizza to my place', '어제 친구 결혼식 다녀왔어',
    'My dog is sick'])
    assert.equal(lawSmallTalkText(text).passed, false, text);
  // Genuine small talk about the owner (a greeting, thanks, a feeling, the
  // owner's own day, a how-are-you: decision 6) is.
  for (const text of ['오늘 하루 어땠어? 나는 좀 피곤했어', '안녕! 좋은 아침이야', '고마워 덕분에 살았다', 'ㅋㅋㅋ 오늘 진짜 피곤하다',
    '잘 자', '퇴근했다!', 'I\'m so tired', 'Good morning!', 'How are you?', 'Just got home', '나 승진했어!'])
    assert.equal(lawSmallTalkText(text).passed, true, text);
  // The host profile: approval, an uncleared order or status, an
  // assistant-state subject take a request out of scope; Q12's cleared soft
  // signals do not.
  const q = question(12);
  const profile = lawOf(q).request_profile;
  assert.equal(lawSmallTalkProfile(profile), true);
  // Round 5: a status signal stands unless the host CLEARED it (the reader's
  // subject 'other', soft_cleared_status, the status signals then re-read
  // away): a profile carrying one is built without that clearance.
  const uncleared = signals => signals.filter(s => s !== 'soft_cleared_status' && s !== 'llm_subject_other');
  for (const signal of ['approval', 'status_check_in', 'work_order', 'llm_subject_assistant_state', 'explanation_stem'])
    assert.equal(lawSmallTalkProfile({...profile, signals: [...new Set([...uncleared(profile.signals).filter(s => !s.startsWith('soft_') ||
      signal !== 'work_order'), signal])].sort()}), false, signal);
  // 'soft_status' alone says only that the host COULD clear the match (a
  // subject read as assistant_state keeps it uncleared): out of scope.
  for (const signal of ['status_check_in', 'status_question'])
    assert.equal(lawSmallTalkProfile({...profile, signals: [...new Set([...uncleared(profile.signals), signal, 'soft_status'])].sort()}),
      false, signal + ' + soft_status');
  // A later turn: only after an OS-1 turn that neither asks nor proposes, read
  // from the host's own transcript; unknown history is never small talk's.
  const later = context => lawSmallTalkLaterTurn({host_context: {context}});
  assert.equal(later(transcript('안녕', '안녕하세요! 반가워요.')), true);
  assert.equal(later(transcript('테스트 돌려봐', '테스트 통과했어요. 지금 푸시할까요?')), false);
  assert.equal(later(transcript('draft it', 'Here is the draft. Want me to send it now')), false);
  assert.equal(later(JSON.stringify({format: 'os1-session-handoff-v3', transcript: 'USER:\n안녕', priorMessageCount: 1})), false);
  assert.equal(later(JSON.stringify({format: 'os1-session-handoff-v3',
    transcript: 'Recent transcript is stored exactly in episodic memory; use memory_query when required.', priorMessageCount: 9})), false);
  assert.equal(later('not json'), false);
});

test('review of round 3, DESIGN-9: small talk is the local row\'s on its first turn only, a later turn binds a reference, an approval keeps a writer grant, and a status check-in binds an agent row', () => {
  const q = question(12);
  const law = lawOf(q);
  const isReference = r => Object.values(TABLE.references).includes(r.route.split(':')[1].split('@')[0]);
  // First turn: the owner judges it, the local row binds (DESIGN-9 section
  // 4.8), where the reader measured in-scope small talk (the mirror; review 2
  // of the ship round: the shipped reader measured none, so its first turn is
  // judged on the read skills and never answered by the local row).
  const first = hostRoute(q, law, {via: ST});
  assert.equal(first.route, 'local:qwen3.5:9b@none');
  assert.notEqual(hostRoute(q, law).route, 'local:qwen3.5:9b@none');
  // A later turn: the local worker is context-free (round 4, decision 1, the
  // first-turn-only local start DESIGN-9 keeps): never the local row, never a
  // det admission. Review of 449 (DESIGN-9 section 4.8): small talk after a
  // turn that neither asks nor proposes stays subjective, owner-judged with no
  // runnable local row, so a reference binds; after OS-1 asked or proposed it
  // is outside small_talk_request_v2, so not subjective, and the law judges
  // the reading's skills (knowledge at light) like any other chat reading.
  const later = hostRoute(q, law, {context: transcript('안녕', '안녕하세요! 반가워요.'), via: ST});
  assert.ok(isReference(later), later.route);
  assert.match(later.reason, /law_skills_none/);
  const afterProposal = hostRoute(q, law, {context: transcript('테스트 돌려봐', '테스트 통과했어요. 지금 푸시할까요?'), via: ST});
  assert.match(afterProposal.reason, /law_skills_knowledge;law_tiers_T1\+T1F/, afterProposal.route);
  for (const r of [later, afterProposal]) {
    assert.ok(!(r.law?.candidates ?? []).some(([, form]) => form.startsWith('a:')), 'no det admission');
    assert.ok(!(r.law?.candidates ?? []).some(([key, form]) => key.startsWith('local:') && form.startsWith('o:')), 'no owner-judged local row');
    assert.notEqual(r.route, 'local:qwen3.5:9b@none');
  }
  // An approval signal (a request the reader misread as chat): never small
  // talk, never the local row (the host's approval floor); review of 449
  // (DESIGN-9 section 4.8): not subjective, so the law judges the reading's
  // skills like any other chat reading (448 bound a reference only because
  // its small-talk family had no tiers outside the grammar).
  const approve = lawOf(q, c => ({...c, request_profile: {...c.request_profile,
    signals: [...new Set([...c.request_profile.signals, 'approval'])].sort()}}));
  const approved = hostRoute(q, approve);
  assert.notEqual(approved.route, 'local:qwen3.5:9b@none');
  assert.match(approved.reason, /law_skills_knowledge;law_tiers_T1\+T1F/, approved.route);
  assert.doesNotMatch(approved.reason, /owner_judged/);
  // A writer lane: small talk's first turn needs no tool and no write, and the
  // local row has evidence (the owner judges it), so the node runs read-only
  // (round 3, decision 5); an approval keeps the grant.
  const writerLane = c => {
    const writers = c.candidates.filter(row => row.surface !== 'local' && row.surface !== 'claude-chat' && row.scope === 'read_only')
      .map(row => ({...row, scope: 'workspace_write', permission_profile: 'workspace_write', allowed_paths: ['**'],
        tools: ['read', 'write', 'execute'], id: 'w' + row.id.slice(1), configuration_sha256: sha('writer:' + row.configuration_sha256)}));
    return {...c, owner_scope: 'workspace_write', request_class: 'writer', chat_lane_eligible: false,
      candidates: [...c.candidates, ...writers]};
  };
  const narrowed = hostRoute(q, writerLane(law), {via: ST});
  assert.deepEqual([narrowed.scope, narrowed.route], ['read_only', 'local:qwen3.5:9b@none']);
  assert.equal(hostRoute(q, writerLane(approve), {via: ST}).scope, 'workspace_write');
  // Review 2 of the ship round: on the shipped table (no measured in-scope
  // small talk) the local row has no evidence, so the writer lane keeps its
  // grant.
  assert.equal(hostRoute(q, writerLane(law)).scope, 'workspace_write');
  // A status check-in needs the host's install-state card: an agent row only
  // (an uncleared one: the host clears it only on the subject 'other').
  const status = lawOf(q, c => ({...c, request_profile: {...c.request_profile,
    signals: [...new Set([...c.request_profile.signals.filter(s => s !== 'soft_cleared_status' && s !== 'llm_subject_other'),
      'status_check_in'])].sort()}}));
  const checked = hostRoute(q, status);
  assert.notEqual(checked.route, 'local:qwen3.5:9b@none');
  assert.ok(!checked.route.startsWith('claude-chat:'), 'a status check-in binds a row the host hands its card');
  // The same card rule keeps a light explanation's local verified start off
  // an OS-1 status question (F2, owner question 11, read with no measured
  // skill confusion so the local verified start is its argmin).
  const q11 = question(11);
  assert.equal(hostRoute(q11, lawAs(q11, ['science'])).route, 'local:qwen3.5:9b@none');
  const asked = lawAs(q11, ['science'], {}, c => ({...c, request_profile: {...c.request_profile,
    signals: [...new Set([...c.request_profile.signals, 'status_question'])].sort()}}));
  assert.notEqual(hostRoute(q11, asked).route, 'local:qwen3.5:9b@none');
});

test('review of round 3 (D3): a provider tile filters the pool and the law decides inside it; the certificate never binds under the law', () => {
  const certificate = {certificate_id: 'owner-chat-fast-20261027', provider: 'codex', model: 'gpt-6-luna', effort: 'low',
    format_check: 'nonempty_text', measurement_sha256: 'a'.repeat(64)};
  for (const n of [11, 12, 3]) {
    const q = question(n);
    for (const [pref, pool, surfaces] of [['codex', 'openai_codex', ['codex']], ['claude', 'anthropic_shared', ['claude', 'claude-chat']]]) {
      const tiled = lawOf(q, c => ({...c, request_class: 'chat_explanatory', class_certificates: {chat_explanatory: certificate},
        candidates: c.candidates.filter(row => row.quota_pool === pool || row.surface === 'local')}));
      const routed = hostRoute(q, tiled, {pref});
      assert.doesNotMatch(routed.reason, /admitted_certified_class/, `#${n} ${pref}`);
      assert.match(routed.reason, /admitted_law_/, `#${n} ${pref}`);
      assert.ok(routed.route.startsWith('local:') || surfaces.includes(routed.route.split(':')[0]), `#${n} ${pref} ${routed.route}`);
    }
  }
});

test('review of round 3 (decision 2): a verified start prices the structural screen event the runtime takes', () => {
  // The local verified start (F2, owner question 11): an unsound draft skips
  // the check and is answered in full at the judge, at the local row's screen rate.
  const q11 = question(11);
  const law = lawAs(q11, ['science']); // (read so that the verified start routes)
  const routed = routeOf(q11.request, law);
  const judge = law.candidates.find(row => row.id === routed.ladder.verifier.candidate_id);
  const ps = lawScreenPFail(TABLE, {model: 'qwen3.5:9b', effort: 'none'}, null);
  const qv = lawQuota(TABLE, judge, 'verify').usd, qr = lawQuota(TABLE, judge, 'repair').usd, qa = lawQuota(TABLE, judge, 'answer').usd;
  const local = routed.law.candidates.find(([key]) => key === routed.route);
  assert.ok(Math.abs(local[3] - ((1 - ps) * (qv + 0.5 * qr) + ps * qa) * routed.ladder.verifier.rate) < 1e-5);
  // The gate's draw prices the same event (start: the planned check only).
  const priced = priceRoute(routed, law, 'answer', TABLE, 'F2', law.routing_law.reading);
  assert.ok(Math.abs(priced.draw.claude_week - ((1 - ps) * (qv + 0.5 * qr) + ps * qa) * .0362) < 1e-9);
  assert.ok(Math.abs(priced.start.claude_week - qv * .0362) < 1e-12);
});

// ---- Round 4 of the 448 review ---------------------------------------------
// Lead decision 1 (withdrawing round 3's decision 5): the reader and the local
// worker are context-free, so the local start is a FIRST-turn path in every
// family; a later short reply keeps the context-aware route the law computes.
test('round 4 (decision 1): the local row is a first-turn candidate only; status check-ins never take it', () => {
  const local = r => (r.law?.candidates ?? []).some(([key]) => key.startsWith('local:'));
  // Ship review 3 of 449: the first turn's local candidacy needs no material
  // tool-need hypothesis: #12 where the reader measured small talk (ST), #11
  // where it measured 'none' readings needing no tool (TF); on the shipped
  // confusion neither is a candidate (a knowledge reading may need the
  // workspace or current facts past tau).
  for (const [n, via] of [[12, ST], [11, TF]]) {
    const q = question(n);
    const law = lawOf(q);
    assert.ok(local(hostRoute(q, law, {via})), `#${n}: first turn, the local row is a candidate`);
    assert.ok(!local(hostRoute(q, law)), `#${n}: on the shipped confusion a material tool need keeps the tool-less local row off`);
    // A later turn, after an OS-1 turn that asks, proposes or simply answers:
    // the request ("진행해", "응 그렇게 해줘", "계속 해", "아니" read as chat,
    // or the small talk itself) is never the context-free local row's.
    for (const os1 of ['테스트 통과했어요. 지금 푸시할까요?', '안녕하세요! 반가워요.', 'Here is the draft.'])
      for (const request of [q.request, '진행해', '응 그렇게 해줘', '계속 해', '아니']) {
        const r = hostRoute(q, law, {request, context: transcript('안녕', os1), via});
        assert.ok(!local(r), `#${n} later turn "${request}" after "${os1}": no local candidate`);
        assert.notEqual(r.route, 'local:qwen3.5:9b@none');
      }
  }
  // An OS-1 status check-in, status question or assistant-state subject needs
  // the host's install-state card: never the local row, first turn included.
  // Round 5 (review): 'soft_status' is no clearance: a soft status check-in
  // the reader read as about OS-1 (assistant_state keeps it uncleared; the
  // host attaches the card) is not the local row's, under Auto and under a
  // provider tile (whose profile is the keyword one).
  for (const signals of [['status_check_in'], ['status_question'], ['llm_subject_assistant_state'],
      ['status_check_in', 'soft_status'], ['status_question', 'soft_status']]) {
    const q = question(12);
    const law = lawOf(q, c => ({...c, request_profile: {...c.request_profile,
      signals: [...new Set([...c.request_profile.signals.filter(s => !['soft_status', 'soft_cleared_status', 'llm_subject_other'].includes(s)),
        ...signals])].sort()}}));
    for (const pref of ['auto', 'codex', 'gpt-chat', 'claude-chat', 'claude'])
      assert.ok(!local(hostRoute(q, law, {pref})), signals.join('+') + ' under ' + pref);
  }
});

// Lead decision 3, round 5: a checklist parity audit's own failure counts
// (lawAuditPFail: the reference's Laplace estimate on the checklist, moved by
// the cell's graded answers at the prior's weight) are the evidence's REPORT;
// the row is priced on its structural screen (round 5 tests above).
test('round 4 (decision 3), round 5: an audited row\'s checklist failure rate is the audit\'s own measurement (a report)', async () => {
  const {lawAuditPFail} = await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  const audited = structuredClone(TABLE);
  audited.audits.cells['qwen3.5:9b@none|F1'] = {kind: 'checklist_parity', verdict: 'pass', admits: true, id: 'audit-0123456789ab',
    n: 40, scope: 'small_talk_request_v2', p_fail: {runs: 40, failures: 3}, reference_p_fail: {runs: 80, failures: 4}};
  const pRef = (4 + 1) / (80 + 2);
  assert.ok(Math.abs(lawAuditPFail(audited, {model: 'qwen3.5:9b', effort: 'none'}, 'F1') - (3 + 2 * pRef) / (40 + 2)) < 1e-12);
  // Its request scope needs the request: none given, nothing admits.
  assert.equal(lawLocalEvidence(audited, 'qwen3.5:9b', 'F1'), null);
  // Live judged outcomes of the cell move it further; a non-passing or a
  // tier-evidence audit carries no checklist price.
  const learned = new Map([['qwen3.5:9b@none|F1', {runs: 10, failures: 5}]]);
  assert.ok(Math.abs(lawAuditPFail(audited, {model: 'qwen3.5:9b', effort: 'none'}, 'F1', learned) - (8 + 2 * pRef) / (50 + 2)) < 1e-12);
  audited.audits.cells['qwen3.5:9b@none|F1'].admits = false;
  assert.equal(lawAuditPFail(audited, {model: 'qwen3.5:9b', effort: 'none'}, 'F1'), null);
  assert.equal(lawAuditPFail(TABLE, {model: 'qwen3.5:9b', effort: 'none'}, 'F1'), null, 'no audit has run: the shipped table has none');
  // DESIGN-9 section 4.8: F1 is the owner's to judge, with no audit: where
  // the reader measured in-scope small talk (the mirror) the local row binds
  // by form o; the shipped reader measured none (review 2 of the ship round).
  const q12 = question(12);
  const small = hostRoute(q12, lawOf(q12), {via: ST});
  assert.deepEqual([small.kind, small.route], ['law', 'local:qwen3.5:9b@none']);
  assert.notEqual(hostRoute(q12, lawOf(q12)).route, 'local:qwen3.5:9b@none');
});

// Lead decision 4: under the law a provider tile is a pool filter; the owner
// decision certificate never binds, and the zero-model families stay local.
function tiledTask(q, catalog, pref) {
  const task = runtimeTask(q, catalog);
  task.host_context = {...task.host_context, provider_preference: pref};
  task.source_fingerprint = hostContextFingerprint(task.host_context);
  return task;
}
for (const [n, kind, output] of [[1, 'deterministic_arithmetic', '0'], [13, 'deterministic_arithmetic', '55'], [8, 'local_ask_back', null]])
  for (const pref of ['codex', 'claude'])
    test(`round 4 (decision 4): with the ${pref} tile, question ${n} stays zero-model (${kind})`, async t => {
      const q = question(n);
      const catalog = lawOf(q);
      const dir = await mkdtemp(join(tmpdir(), 'os1-law-tile-')); await chmod(dir, 0o700);
      const tickets = [];
      const task = tiledTask(q, catalog, pref);
      const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => catalog,
        execute: async ticket => { tickets.push(ticket); throw new Error('a zero-model family dispatched'); }});
      t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true}); });
      await runtime.submit(task);
      const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
      assert.equal(tickets.length, 0);
      assert.equal(done.state, kind === 'local_ask_back' ? 'returned_unverified' : 'completed', JSON.stringify(done.error ?? null));
      assert.ok(runtime.events({schema: 1, task_id: task.task_id}).some(x => x.kind === kind), kind);
      if (output !== null) assert.equal(done.result.output, output);
      else assert.equal(done.result.output, TABLE.ask_back.ko);
    });
test('round 4 (decision 4): under the rollback (no routing_law) a tile stays 446\'s pin: no zero-model path after the catalog', async t => {
  const q = question(8);
  const {routing_law: _drop, ...catalog} = lawOf(q);
  const dir = await mkdtemp(join(tmpdir(), 'os1-law-tile-446-')); await chmod(dir, 0o700);
  const tickets = [];
  const task = tiledTask(q, catalog, 'codex');
  const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => catalog,
    execute: async ticket => { tickets.push(ticket); return completed(ticket); }});
  t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true}); });
  await runtime.submit(task);
  await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
  assert.ok(!runtime.events({schema: 1, task_id: task.task_id}).some(x => x.kind === 'local_ask_back'));
});

// Round 6 of the 448 review: under forbid_model_generation (os1 run
// --forbid-model-generation) a zero-model family behaves the same with or
// without a tile. The host then reads nothing with a model (Swift
// rccNativeCatalog: the law's switch with reader 'none'); a tiled exact sum or
// greeting asks only the catalog, which says whether the tile is the law's
// pool filter (answered, as under Auto) or the rollback's pin (held).
const forbiddenLaw = (q, request = q.request) => {
  const c = lawOf(q);
  return {...c, request_sha256: sha(request), routing_law: {...c.routing_law, reader: 'none', reading: null}};
};
async function forbiddenRun(t, q, catalog, pref, request = q.request) {
  const dir = await mkdtemp(join(tmpdir(), 'os1-law-forbid-')); await chmod(dir, 0o700);
  const calls = {intent: 0, catalog: 0, execute: 0};
  const fail = key => async () => { calls[key]++; throw new Error('MUST_NOT_CALL_' + key); };
  const task = pref === 'auto' ? runtimeTask({...q, request}, catalog) : tiledTask({...q, request}, catalog, pref);
  task.budget = {...task.budget, forbid_model_generation: true};
  const runtime = await createRCCRuntime({stateDir: dir, hostAutoPlan: true, resolveIntent: fail('intent'),
    catalog: async () => { calls.catalog++; return catalog; }, execute: fail('execute')});
  t.after(async () => { await runtime.close(); await rm(dir, {recursive: true, force: true}); });
  await runtime.submit(task);
  const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
  return {done, calls, saved: runtime._load(task.task_id),
    kinds: runtime.events({schema: 1, task_id: task.task_id}).map(x => x.kind)};
}
for (const [n, request] of [[1, null], [13, null], [13, 'hello']])
  test(`round 6: under forbid_model_generation "${request ?? question(n).request}" is answered zero-model alike with or without a tile`,
    async t => {
      const q = question(n), text = request ?? q.request;
      const runs = {};
      for (const pref of ['auto', 'codex', 'claude']) runs[pref] = await forbiddenRun(t, q, forbiddenLaw(q, text), pref, text);
      const kind = text === 'hello' ? 'local_checkin' : 'deterministic_arithmetic';
      for (const [pref, {done, calls, saved, kinds}] of Object.entries(runs)) {
        assert.equal(done.state, 'completed', `${pref}: ${JSON.stringify(done.error ?? null)}`);
        assert.equal(done.result.output, runs.auto.done.result.output, pref);
        assert.ok(kinds.includes(kind), `${pref}: ${kind}`);
        assert.equal(calls.intent + calls.execute, 0, `${pref}: no model hook`);
        assert.equal(calls.catalog, pref === 'auto' ? 0 : 1, `${pref}: the tile is read from the catalog only`);
        assert.equal(saved.native_dispatches ?? 0, 0);
      }
      if (n === 1 && request === null) assert.equal(runs.auto.done.result.output, '0');
      if (n === 13 && request === null) assert.equal(runs.auto.done.result.output, '55');
    });
test('round 6: under forbid_model_generation the rollback\'s pin holds a tiled sum after the catalog; other tiled requests hold before it', async t => {
  const q = question(13);
  const {routing_law: _drop, ...rollback} = forbiddenLaw(q);
  for (const pref of ['codex', 'claude']) {
    const pinned = await forbiddenRun(t, q, rollback, pref);
    assert.equal(pinned.done.state, 'held');
    assert.equal(pinned.done.error, 'model_generation_forbidden');
    assert.deepEqual(pinned.calls, {intent: 0, catalog: 1, execute: 0});
    assert.ok(!pinned.kinds.includes('deterministic_arithmetic'));
  }
  // Small talk, an explanation, the ask-back's self-test: no zero-model
  // family's request, so held before every hook, as under Auto.
  for (const n of [12, 11, 8])
    for (const pref of ['auto', 'codex']) {
      const run = await forbiddenRun(t, question(n), forbiddenLaw(question(n)), pref);
      assert.equal(run.done.state, 'held', `#${n} ${pref}`);
      assert.equal(run.done.error, 'model_generation_forbidden');
      assert.deepEqual(run.calls, {intent: 0, catalog: 0, execute: 0}, `#${n} ${pref}`);
    }
});

// ---- Round 5 of the 448 review -------------------------------------------
// A Core copy whose embedded table carries one audits cell (a mirror: the
// shipped table has none and none may be pasted into it by hand), so the
// law's reading of a passed checklist parity audit is tested end to end.
// DESIGN-9 section 4.8: in the shipped table the owner judges small talk (a
// subjective request) before any audit, so the audit's own machinery is
// exercised on a mirror whose F1 has no owner judge (448's table), unless
// `ownerJudge` keeps it (with the owner's own judged runs, `ownerCells`).
// Its mirror directories (sibling modules read their own files while running)
// are removed when the run exits.
async function auditedCore(cell, {ownerJudge = false, ownerCells = {}} = {}) {
  // Review 2 of the ship round: the audit admits only where the request IS
  // small talk under the reader's measured uncertainty, so the mirror's reader
  // also carries the measured in-scope row (smallTalkMeasured).
  const via = await mirrorCore(table => {
    table.audits.cells['qwen3.5:9b@none|F1'] = cell;
    if (!ownerJudge) table.skills.subjective.judge = 'none';
    Object.assign(table.owner_judged.cells, ownerCells);
    return smallTalkMeasured(table);
  });
  assert.equal(via.table.audits.cells['qwen3.5:9b@none|F1'].admits, true);
  const route = (q, catalog, {context = null, pref = 'auto', request = q.request} = {}) => {
    const r = hostRoute(q, catalog, {context, pref, request, via});
    const law = via.own(catalog);
    const c = r.route === null ? null : law.candidates.find(x => `${x.surface}:${x.model}@${x.effort}` === r.route) ?? null;
    return {...r, candidate: c, catalog: law, ladder: r.ladder};
  };
  return {mirror: via.mirror, route, table: via.table};
}
const PASSED_F1_AUDIT = Object.freeze({kind: 'checklist_parity', verdict: 'pass', admits: true, id: 'audit-0123456789ab', n: 40,
  discordant: 0, informative: 40, tau: 0.1, n_parity: 40, grader_sensitivity: 0.6, reference: 'claude-fable-5-1@max',
  scope: 'small_talk_request_v2', p_fail: {runs: 40, failures: 3}, reference_p_fail: {runs: 80, failures: 4}});
const localRow = r => (r.law?.candidates ?? []).find(([key]) => key.startsWith('local:')) ?? null;

test('round 5: a passed checklist audit admits the local row only inside its request scope (small_talk_request_v2)', async () => {
  const {route, table, mirror} = await auditedCore(PASSED_F1_AUDIT);
  const q = question(12), law = lawOf(q);
  // In scope (Q12, first turn): form (c), the argmin.
  const inScope = route(q, law);
  assert.equal(inScope.route, 'local:qwen3.5:9b@none');
  assert.equal(localRow(inScope)[1], 'c:audit-0123456789ab');
  // Out of the scope the checklist can judge, on the same F1 reading: a fact,
  // advice, an approval, an action. At most a REVAS verified start; never
  // form (c), and the reference wins.
  for (const request of ['Book recommendations for summer?', '오래 생각해봤는데 이직할까?', '그대로 보내', '진행해']) {
    const r = route(q, law, {request});
    assert.notEqual(r.route, 'local:qwen3.5:9b@none', request);
    assert.ok(!localRow(r) || localRow(r)[1].startsWith('v:'), request + ' ' + JSON.stringify(localRow(r)));
  }
  // The host's work floors (an external action, an approval) are a
  // capability floor of the tool-free local row: not even a candidate.
  for (const signals of [['external_action'], ['approval', 'work_order'], ['approval']]) {
    // As the host combines them: an approval is a hard order (no soft_work).
    const floored = lawOf(q, c => ({...c, request_profile: {...c.request_profile, answer_kind: 'work', difficulty: 'unknown',
      task_type: 'action', signals: [...new Set([...c.request_profile.signals.filter(x => !x.startsWith('soft_')), ...signals])].sort()}}));
    const r = route(q, floored, {request: '안녕 :) 그냥 잡담이야, 도구 필요 없어 — 그리고 택시 불러줘'});
    assert.equal(localRow(r), null, signals.join('+'));
  }
  // A later turn: never the local row (lead decision 1).
  assert.equal(localRow(route(q, law, {context: transcript('안녕', '안녕하세요! 반가워요.')})), null);
  // Pure: without the request the scope cannot be judged, so nothing admits.
  assert.equal(mirror.lawLocalEvidence(table, 'qwen3.5:9b', 'F1'), null);
  assert.equal(lawLocalEvidence(TABLE, 'qwen3.5:9b', 'F1'), null, 'the shipped table carries no audit');
});

test('DESIGN-9 section 4.8: with the owner as judge, small talk is the owner\'s (form o) and no audit admits back a local row the owner corrected', async () => {
  const q = question(12), law = lawOf(q);
  // The owner judges it (no correction): form o, the audit not consulted.
  const judged = await auditedCore(PASSED_F1_AUDIT, {ownerJudge: true});
  const accepted = judged.route(q, law);
  assert.deepEqual([accepted.route, localRow(accepted)[1]], ['local:qwen3.5:9b@none', 'o:owner']);
  // The owner's corrections put it past tau of the references' (2 of 20 owner-
  // judged runs: 2/22 > 1.2 points): no longer the same result, and the
  // passed checklist audit does not admit it back; a reference answers.
  const corrected = await auditedCore(PASSED_F1_AUDIT, {ownerJudge: true,
    ownerCells: {'qwen3.5:9b@none|F1': {runs: 20, failures: 2}}});
  const r = corrected.route(q, law);
  assert.notEqual(r.route, 'local:qwen3.5:9b@none');
  assert.ok(Object.values(TABLE.references).includes(r.candidate.model), r.route);
  assert.ok(!localRow(r) || localRow(r)[1].startsWith('v:'), JSON.stringify(localRow(r)));
});

test('round 5: a form (c) row is priced on the event the runtime escalates it on (its structural screen), the checklist rate reported', async () => {
  const {route, table, mirror} = await auditedCore(PASSED_F1_AUDIT);
  const q = question(12);
  const r = route(q, lawOf(q));
  assert.equal(r.route, 'local:qwen3.5:9b@none');
  // Its ladder binds no verifier: only the structural screen escalates it, to
  // the full answer at its target (the cheapest runnable reference).
  assert.equal(r.ladder.verifier, undefined);
  const references = r.law.candidates.filter(([, form, , eq, excluded]) => form === 'reference' && excluded === null && eq !== null)
    .sort((a, b) => a[3] - b[3]);
  const target = references[0];
  const [surface, rest] = [target[0].split(':')[0], target[0].slice(target[0].indexOf(':') + 1)];
  const targetRow = {surface, model: rest.slice(0, rest.lastIndexOf('@')), effort: rest.slice(rest.lastIndexOf('@') + 1)};
  // Review 1 of round 5 (lead decision D5): its p_screen's prior mean is its
  // EVIDENCED expected failure, the audit's measured failure rate
  // (lawAuditPFail), never its target's uninformed prior; its own screened
  // attempts move it.
  const evidenced = mirror.lawAuditPFail(table, {model: 'qwen3.5:9b', effort: 'none'}, 'F1');
  assert.ok(evidenced > 0 && evidenced < 0.5);
  const pScreen = mirror.lawScreenPFail(table, {model: 'qwen3.5:9b', effort: 'none'}, targetRow, null, evidenced);
  assert.deepEqual([r.law.screen.basis, Math.abs(r.law.screen.prior_mean - evidenced) < 1e-9, Math.abs(r.law.screen.p - pScreen) < 1e-9],
    ['evidenced_expected_failure', true, true]);
  assert.ok(Math.abs(r.law.eq - pScreen * target[3]) < 2e-6, `${r.law.eq} vs ${pScreen} x ${target[3]}`);
  assert.ok(r.reason.includes('law_p_fail_' + pScreen.toFixed(4)), r.reason);
  // The gate's replay prices the same event: its draw equals the receipt's
  // E[Q] (review of round 4: they diverged once an audit was embedded).
  const priced = priceRoute({candidate: r.candidate, kind: r.kind, ladder: r.ladder, law: r.law}, r.catalog, r.law.shape, table, 'F1',
    r.law.reading);
  const rate = r.law.rates.anthropic_shared.rate;
  assert.ok(Math.abs(priced.draw.claude_week * rate + priced.draw.codex_week * (r.law.rates.openai_codex?.rate ?? 0) - r.law.eq) < 2e-6,
    `${JSON.stringify(priced.draw)} x ${rate} vs ${r.law.eq}`);
  // The audit's own checklist failure rate is the evidence's report.
  const pRef = (4 + 1) / (80 + 2);
  assert.equal(r.law.audit.priced_on, 'structural_screen');
  assert.ok(Math.abs(r.law.audit.checklist_p_fail - (3 + 2 * pRef) / (40 + 2)) < 1e-6);
});

test('round 5: with every pool exhausted the form (c) local row answers in its scope (a failure holds); out of scope the request is held', async () => {
  const {route} = await auditedCore(PASSED_F1_AUDIT);
  const q = question(12);
  const law = exhausted(lawOf(q));
  const r = route(q, law);
  assert.equal(r.route, 'local:qwen3.5:9b@none');
  assert.equal(r.ladder.reference_candidate_id, null, 'no runnable step: a failure holds the request');
  assert.ok(r.reason.includes('escalation_none_hold_on_fail'), r.reason);
  assert.throws(() => route(q, law, {request: 'Book recommendations for summer?'}), /no_dispatchable_candidate/);
});

// ---- Review of 449. --------------------------------------------------------
test('review of 449: only a subjective request inside its scope has no skill and is owner-judged; any other chat reading keeps its skills', () => {
  const q = question(12), law = lawOf(q);
  // In scope (small talk, first turn) and small talk under the reader's
  // measured uncertainty (the mirror's measured in-scope row): the owner
  // judges it, no skill, no tier. Review 2 of the ship round: on the shipped
  // table (no measured in-scope reading) the same request keeps its read
  // skills.
  const talk = hostRoute(q, law, {via: ST});
  assert.deepEqual([talk.law.family, talk.law.skills, talk.law.tiers, talk.law.owner_judged], ['F1', [], [], true]);
  assert.equal(lawSubjective(ST.table, 'F1', runtimeTask(q, law), law), true);
  assert.equal(lawSubjective(TABLE, 'F1', runtimeTask(q, law), law), false);
  const unmeasured = hostRoute(q, law);
  assert.deepEqual([unmeasured.law.skills, unmeasured.law.owner_judged], [['knowledge:answer'], undefined]);
  // The same F1 reading of a factual or advice question (outside the scope):
  // knowledge (the reading's skill), T1 + T1F at its band, judged in
  // expectation over the hypotheses of that reading (the reader's measured
  // knowledge confusion), never owner-judged and never the local row.
  for (const request of ['블랙홀 진짜 있어?', 'Book recommendations for summer?', '오래 생각해봤는데 이직할까?']) {
    const r = hostRoute(q, law, {request, via: ST});
    assert.deepEqual([r.law.family, r.law.skills, r.law.tiers, r.law.owner_judged], ['F1', ['knowledge:answer'], ['T1', 'T1F'], undefined],
      request);
    assert.equal(r.law.hypotheses.basis, 'skills_read', request);
    assert.deepEqual(r.law.hypotheses.skills, ['knowledge'], request);
    assert.ok(r.law.hypotheses.judged.filter(h => h.kind === 'skill').length > 1, request);
    assert.notEqual(r.route, 'local:qwen3.5:9b@none', request);
    assert.equal(lawSubjective(ST.table, 'F1', runtimeTask({...q, request}, law), law), false, request);
  }
  // A later turn of small talk is still the owner's (no skill), but never local.
  const later = hostRoute(q, law, {context: transcript('안녕', '안녕하세요! 반가워요.'), via: ST});
  assert.deepEqual([later.law.skills, later.law.owner_judged], [[], true]);
  assert.notEqual(later.route, 'local:qwen3.5:9b@none');
  // An OS-1 status check-in the host did not clear is outside the scope: no
  // owner-judged run is ever counted for it (it needs the install card).
  const status = lawOf(q, c => ({...c, request_profile: {...c.request_profile,
    signals: [...c.request_profile.signals.filter(s => !['soft_cleared_status', 'llm_subject_other'].includes(s)), 'status_check_in']
      .sort()}}));
  assert.notEqual(hostRoute(q, status, {via: ST}).law.owner_judged, true);
});

test('review of 449: a row admitted on an inferred score keeps it only while the ledger shows it within tau of its reference', () => {
  const q = question(11), law = lawAs(q, ['science']); // (read so that a row below the reference stays admissible)
  const route = learned => {
    const task = runtimeTask(q, law);
    const plan = hostPlan(task, law, {lawLearned: learned});
    const at = Math.max(...law.candidates.map(c => c.availability_observed_at_ms ?? 0));
    const {routes} = resolveRoutePlan(plan, task, law, at, {lawLearned: learned});
    return routes[plan.nodes[0].id].law;
  };
  const sonnet = receipt => receipt.candidates.find(([key]) => key === 'claude-chat:claude-opus-5-5@xhigh');
  const before = route(null);
  assert.match(sonnet(before)[1], /^b:.*\*/, 'admitted on inferred (marked) values');
  // One judged failure of it in the family: its judged rate (from the
  // reference's, moved at the prior's weight) leaves tau: withdrawn.
  const failed = route(new Map([['claude-opus-5-5@xhigh|' + before.family, {runs: 1, failures: 1}]]));
  assert.match(sonnet(failed)[1], /^x:.*ledger=fail\[\+\d/);
  assert.equal(sonnet(failed)[4], 'no_evidence');
  // Passes keep it.
  assert.match(sonnet(route(new Map([['claude-opus-5-5@xhigh|' + before.family, {runs: 5, failures: 0}]])))[1], /^b:/);
});

test('review of 449, Core: the owner corrects a delivered small-talk reply; the correction is a failure, learned at once and after a restart', async t => {
  // The mirror's measured in-scope small talk (review 2 of the ship round:
  // the shipped reader measured none, so no shipped request is owner-judged).
  const q = question(12), catalog = ST.own(lawOf(q, referencesAndLocal));
  const {createRCCRuntime, hostPlan, resolveRoutePlan} = ST.mirror;
  const dir = await mkdtemp(join(tmpdir(), 'os1-law-correct-')); await chmod(dir, 0o700);
  const workspace = await mkdtemp(join(tmpdir(), 'os1-law-correct-ws-')); await chmod(workspace, 0o700);
  t.after(async () => { await rm(dir, {recursive: true, force: true}); await rm(workspace, {recursive: true, force: true}); });
  const now = Date.now();
  const fresh = {...catalog, candidates: catalog.candidates.map(row => ({...row,
    ...(row.availability_observed_at_ms === null ? {} : {availability_observed_at_ms: now, availability_valid_until_ms: now + 600000}),
    ...(row.quota_observed_at_ms === null ? {} : {quota_observed_at_ms: now, quota_valid_until_ms: now + 600000})}))};
  const tickets = [];
  const open = () => createRCCRuntime({stateDir: dir, hostAutoPlan: true, catalog: async () => fresh,
    execute: async ticket => { tickets.push(ticket); return completed(ticket, {output: SMALL_TALK_PASS}); }});
  let runtime = await open();
  const task = runtimeTask(q, catalog, workspace);
  await runtime.submit(task);
  const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 6000});
  assert.deepEqual([done.state, done.result.output], ['returned_unverified', SMALL_TALK_PASS]);
  assert.deepEqual(tickets.map(tuple), ['local:qwen3.5:9b@none']);
  const key = 'owner|qwen3.5:9b@none|F1';
  assert.deepEqual(runtime.lawLearned.get(key), {runs: 1, failures: 0});
  // Only exact identity; only a delivered answer.
  assert.throws(() => runtime.ownerCorrection({schema: 1, task_id: task.task_id, request_sha256: 'f'.repeat(64)}),
    /owner_correction_request_mismatch/);
  assert.throws(() => runtime.ownerCorrection({schema: 1, task_id: 'no-such-task'}), /task_not_found/);
  const receipt = runtime.ownerCorrection({schema: 1, task_id: task.task_id, request_sha256: task.request_sha256});
  assert.deepEqual([receipt.corrected, receipt.attempt_ids.length], [1, 1]);
  // Learned at once: the run is now a failure (never a second run).
  assert.deepEqual(runtime.lawLearned.get(key), {runs: 1, failures: 1});
  // Idempotent: a repeated correction changes nothing.
  assert.equal(runtime.ownerCorrection({schema: 1, task_id: task.task_id}).corrected, 0);
  assert.deepEqual(runtime.lawLearned.get(key), {runs: 1, failures: 1});
  // The owner's correction puts the local row past tau (1/3 > 1.2 points): the
  // next small talk binds a pool reference, the pre-plan check agrees.
  const next = runtimeTask(q, catalog, workspace);
  const plan = hostPlan(next, fresh, {lawLearned: runtime.lawLearned});
  const {decisions, routes} = resolveRoutePlan(plan, next, fresh, now, {lawLearned: runtime.lawLearned});
  const chosen = fresh.candidates.find(c => c.id === decisions[plan.nodes[0].id].resolved_candidate_id);
  assert.ok(Object.values(TABLE.references).includes(chosen.model), chosen.model);
  assert.ok((routes[plan.nodes[0].id].law.candidates.find(([k]) => k.startsWith('local:')) ?? ['', 'v:'])[1].startsWith('v:'));
  // The log is private; a restart learns the correction from it.
  const lines = (await readFile(join(dir, 'routing-ledger', 'owner-corrections.jsonl'), 'utf8')).trim().split('\n');
  assert.deepEqual(lines.map(line => JSON.parse(line).attempt_ids), [receipt.attempt_ids]);
  await runtime.close();
  runtime = await open();
  t.after(() => runtime.close());
  assert.deepEqual(runtime.lawLearned.get(key), {runs: 1, failures: 1});
  // The counting rules read the corrected record as a failure everywhere.
  const record = JSON.parse((await readFile(join(dir, 'routing-ledger', 'routing-ledger.jsonl'), 'utf8')).trim().split('\n')[0]);
  const delta = lawOwnerCorrectionDelta(new Map(), record);
  assert.deepEqual(delta.get(key), {runs: 0, failures: 1});
});

test('review of 449: the release gate checks the constraint on hand-labeled readings: a downgraded route fails it', async () => {
  const {constraintOf} = await import('../routing-law-replay.mjs');
  const table = TABLE;
  const result = (route, extra = {}) => ({route, kind: 'tier', law: {shape: 'answer', ...extra}});
  const knowledge = {band: 'standard', skills: ['knowledge'], task_type: 'explain', needs_tools: 'none'};
  // A pool reference gives its own result; a cell within tau on the labeled
  // tiers passes; a cheaper one that is not the same result fails.
  assert.equal(constraintOf(result('claude-chat:claude-fable-5-1@max'), knowledge, table).ok, true);
  assert.equal(constraintOf(result('claude-chat:claude-opus-5-5@xhigh'), knowledge, table).ok, true);
  const down = constraintOf(result('claude-chat:claude-sonnet-5-5@medium'), knowledge, table);
  assert.deepEqual([down.ok, /T1=fail/.test(down.why)], [false, true]);
  // A math question routed on a misread without math evidence fails (no
  // T3M in Codex: only its reference).
  assert.equal(constraintOf(result('codex:gpt-6.1-sol@high'), {band: 'light', skills: ['math'], task_type: 'explain',
    needs_tools: 'none'}, table).ok, false);
  // A REVAS verified start is held to its judge.
  const light = {band: 'light', skills: ['knowledge'], task_type: 'explain', needs_tools: 'none'};
  assert.equal(constraintOf(result('local:qwen3.5:9b@none', {revas: {judge: 'claude-chat:claude-sonnet-5-5@medium'}}), light, table).ok, true);
  assert.equal(constraintOf(result('local:qwen3.5:9b@none', {revas: {judge: 'claude-chat:claude-sonnet-5-5@low'}}), light, table).ok, false);
  // The exact paths and the owner-judged small talk.
  assert.equal(constraintOf({route: 'local:calculator', kind: 'calculator'}, {kind: 'calculator'}, table).ok, true);
  assert.equal(constraintOf({route: 'local:ask_back', kind: 'ask_back'}, {kind: 'ask_back'}, table).ok, true);
  assert.equal(constraintOf(result('local:qwen3.5:9b@none', {owner: {judge: 'owner'}}), {kind: 'subjective'}, table).ok, true);
  // The committed fixture carries a label for every question.
  assert.equal(OWNER.questions.filter(q => q.labeled).length, OWNER.questions.length);
});

// ---- Ship round of 449 (owner order: quality first, then quota, then latency).
test('ship of 449: the reading\'s measured uncertainty: one estimator (pooled toward the parent), the joint hypotheses and the reviewer\'s misreads', () => {
  const reader = TABLE.reader.models['qwen3.5:9b'];
  assert.equal(reader.prompt_version, 'local_cls_v5_read1_sub2');
  // Round 5 of 449 (lead decision D1): the reading's uncertainty enters the
  // constraint as an expectation only; the materiality threshold and the
  // every-material clause are withdrawn. The posterior is estimated on the
  // representative sets only: a targeted set (over-representing the reader's
  // known confusions) is a stress test, reported, never counted.
  assert.equal(TABLE.reader.form, 'expected');
  assert.equal('materiality' in TABLE.reader, false);
  const counted = reader.sets.filter(set => set.posterior), stress = reader.sets.filter(set => !set.posterior);
  assert.deepEqual(stress.map(set => set.sampling), stress.map(() => 'targeted'));
  assert.ok(counted.every(set => set.sampling !== 'targeted'));
  // Ship 6 of 449 (D2): a small-talk-labeled set counts only into the
  // small-talk rows (bands, skills and tools keep their own readings).
  assert.equal(reader.n, counted.filter(set => set.labels !== 'small_talk').reduce((sum, set) => sum + set.items, 0) - 4,
    'the counted items (H3 lists 64 items, 60 read)');
  assert.deepEqual(Object.keys(reader.stress).sort(), stress.map(set => set.name).sort());
  // The chat-shaped stress sets: inside the small-talk scope the reader reads
  // symptom statements as it reads small talk (chat, light, knowledge).
  assert.deepEqual([reader.stress.S_chat.in_scope, reader.stress.S_chat.in_scope_not_subjective], [12, 3]);
  assert.deepEqual([reader.stress.V_reviewer.in_scope, reader.stress.V_reviewer.in_scope_not_subjective], [10, 10]);
  // Ship 6 of 449 (lead decision D2): the small-talk confusion is measured on
  // its own frozen set (the owner's in-scope first turns, "hello" and
  // question 12, small talk by two labelers, beside every frozen held-out
  // non-small-talk item, each read once): its representative in-scope
  // readings are the two owner turns, both read as knowledge (chat, light,
  // none), so the row is measured but small (n 2); the targeted origins'
  // 13 in-scope readings are all symptom or distress statements, 8 read on
  // knowledge, the row small talk shares (the reader defect: a stress test,
  // never counted; its fix needs a separate dev split).
  const d2 = reader.sets.filter(set => set.labels === 'small_talk');
  assert.deepEqual(d2.map(set => [set.name, set.posterior, set.items]), [['D2_small_talk', true, 223], ['D2_small_talk_stress', false, 131]]);
  // Review 1 of ship 6 (minor 3): the exact first-turn "hello" never reaches
  // the law (Core answers it with the zero-model check-in before any catalog
  // or reading), so its reading is kept (law_reached false) and never counted:
  // the measured in-scope row is question 12 alone. Review 2 (minor 2):
  // law_reached is Core's own predicate on every D2 item (the exact greeting,
  // the calculator, the ask-back's family F10: 21 first turns, "hello" the
  // only one in scope), never a hand-written match; the one counted in-scope
  // reading is question 12's, a question the owner wrote (owner_specified).
  assert.equal(reader.small_talk_items, 206);
  assert.deepEqual(reader.small_talk_preempted, {n: 21, sets: {D2_small_talk: 17, D2_small_talk_stress: 4}});
  assert.deepEqual(reader.small_talk_in_scope_origins, {owner_specified: 1});
  const readerInput = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-reader-20261103.json'), 'utf8')).models['qwen3.5:9b'];
  const preempted = readerInput.items.filter(item => item.law_reached === false);
  assert.equal(preempted.length, 21);
  assert.deepEqual(preempted.filter(item => item.scope).map(item => item.request_sha256),
    [createHash('sha256').update('hello').digest('hex')], 'the exact greeting is the only pre-empted in-scope first turn');
  assert.deepEqual(readerInput.items.filter(item => item.origin).map(item => [item.id, item.origin]),
    [['D2:D2_owner:d2-owner-ft-2cf24dba5fb0', 'owner_traffic'], ['D2:D2_owner:d2-owner-ft-bf31730140c5', 'owner_specified']]);
  assert.deepEqual([reader.subjective_scope, reader.subjective_scope_total], [{knowledge: {n: 1, subjective: 1}}, {n: 1, subjective: 1}]);
  assert.deepEqual(reader.stress.D2_small_talk_stress.in_scope_rows, {knowledge: {n: 8, subjective: 0}, medicine: {n: 5, subjective: 0}});
  assert.deepEqual([reader.stress.D2_small_talk_stress.in_scope, reader.stress.D2_small_talk_stress.in_scope_not_subjective], [13, 13]);
  const w = TABLE.reader.weight, root = TABLE.reader.prior.failures / TABLE.reader.prior.runs;
  assert.equal(w, TABLE.p_fail.prior.runs, 'the table\'s Laplace weight, no other constant');
  const est = (k, n, parent) => (k + w * parent) / (n + w);
  const r = (task_type, difficulty, needs_tools, skills) => ({task_type, difficulty, needs_tools, domain: 'general', skills});
  const h = (...args) => lawReaderHypotheses(TABLE, 'local_llm:qwen3.5:9b', r(...args));
  const p = (hyp, kind, band, extra = null) => hyp.list.find(x => x.kind === kind && x.band === band &&
    (extra === null || x.skill === extra || x.need === extra));
  // ONE estimator: a missed skill given a read skill is pooled toward its
  // parent, estimated from the skills readings OUTSIDE the row (review 1 of
  // round 5: each reading counted once), so a row with few readings and no
  // observed miss is never certain.
  const parent = (s, row) => est((reader.miss_total[s] ?? 0) - (row.true[s] ?? 0), reader.skill_items - row.n, root);
  for (const read of ['tool_gui', 'web_research', 'medicine', 'writing_document']) {
    const row = reader.misses[read];
    for (const s of LAW_READ_SKILLS.filter(x => x !== read)) {
      const value = est(row.true[s] ?? 0, row.n, parent(s, row));
      assert.ok(value > 0, read + ' -> ' + s + ' is never certain');
      if (!(row.true[s] > 0)) assert.ok(value <= parent(s, row) + 1e-12 && value >= parent(s, row) * w / (row.n + w) - 1e-12, read + ' ' + s);
    }
  }
  // Each reading counted once (the reviewer's double count): a row whose
  // readings are ALL of its parent's is pooled toward the prior alone, never
  // toward a parent made of its own readings.
  const sole = structuredClone(TABLE);
  sole.reader.models['qwen3.5:9b'].subjective_scope = {knowledge: {n: 11, subjective: 11}};
  sole.reader.models['qwen3.5:9b'].subjective_scope_total = {n: 11, subjective: 11};
  const chatKnowledge = {task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general', skills: ['knowledge'], intent: 'other'};
  const eleven = lawSmallTalkReading(sole, 'local_llm:qwen3.5:9b', chatKnowledge);
  assert.ok(Math.abs(eleven.p_non - est(0, 11, root)) < 1e-12, String(eleven.p_non));
  assert.equal(eleven.holds, false, 'eleven clean readings are not enough');
  const needed = n => { const t2 = structuredClone(sole);
    t2.reader.models['qwen3.5:9b'].subjective_scope = {knowledge: {n, subjective: n}};
    t2.reader.models['qwen3.5:9b'].subjective_scope_total = {n, subjective: n};
    return lawSmallTalkReading(t2, 'local_llm:qwen3.5:9b', chatKnowledge).holds; };
  assert.deepEqual([needed(80), needed(81)], [false, true], 'w x root / (n + w) x 99 points <= tau from n = 81');
  // An unmeasured row is its parent: a band given a read skill no reading named
  // at that band is the band given the read band.
  const bandsOut = b => est(Object.values(reader.bands).reduce((sum, row) => sum + (row.true[b] ?? 0), 0) - (reader.bands.light.true[b] ?? 0),
    reader.n - reader.bands.light.n, root);
  const bandParent = b => est(reader.bands.light.true[b] ?? 0, reader.bands.light.n, bandsOut(b));
  assert.equal(reader.band_cells['light|tool_gui']?.true?.deep ?? 0, 0);
  const gui = h('action', 'light', 'execution', ['tool_gui']);
  assert.ok(p(gui, 'band', 'deep').p > 0, 'a band never observed is a probability, never zero');
  assert.ok(Math.abs(bandParent('deep') - est(0, 0, bandParent('deep'))) < 1e-12);
  // The hypotheses: the read one, every other band, every (band, missed
  // skill) from the JOINT cell, every (band, true tool need); probabilities.
  const knowledge = h('explain', 'light', 'none', ['knowledge']);
  assert.equal(knowledge.basis, 'skills_read');
  assert.deepEqual(knowledge.skills, ['knowledge']);
  assert.deepEqual(knowledge.list[0], {kind: 'read', band: 'light', skills: ['knowledge'], needs_tools: 'none', p: knowledge.list[0].p});
  assert.equal(knowledge.list.filter(x => x.kind === 'band').length, 2);
  assert.equal(knowledge.list.filter(x => x.kind === 'skill').length, 3 * (LAW_READ_SKILLS.length - 1));
  assert.equal(knowledge.list.filter(x => x.kind === 'tools').length, 3 * 3);
  assert.ok(Math.abs(knowledge.list.filter(x => x.kind === 'read' || x.kind === 'band').reduce((sum, x) => sum + x.p, 0) - 1) < 1e-9);
  // The joint, not the product: (light, medicine) is the cell's own count,
  // pooled toward the product of its marginals over the readings outside the
  // cell (its band marginal: the light readings of other skills; its misses:
  // knowledge's readings at the other bands).
  const cell = reader.cells['light|knowledge'], bandCell = reader.band_cells['light|knowledge'];
  assert.equal(cell.n, bandCell.n, 'the joint cell and the band cell are the same readings');
  assert.ok(cell.true['light|medicine'] > 0);
  const missedMed = Object.entries(cell.true).reduce((sum, [key, value]) => sum + (key.split('|')[1] === 'medicine' ? value : 0), 0);
  const knowledgeMisses = reader.misses.knowledge;
  const pMissMedOut = est((knowledgeMisses.true.medicine ?? 0) - missedMed, knowledgeMisses.n - cell.n, parent('medicine', knowledgeMisses));
  const pLightOut = est((reader.bands.light.true.light ?? 0) - (bandCell.true.light ?? 0), reader.bands.light.n - bandCell.n, bandsOut('light'));
  assert.ok(Math.abs(p(knowledge, 'skill', 'light', 'medicine').p - est(cell.true['light|medicine'], cell.n, pLightOut * pMissMedOut)) < 1e-12);
  // Every hypothesis carries its probability (no flag singles any out): a
  // light knowledge reading is weighed at standard by the measured band
  // confusion.
  for (const x of knowledge.list) assert.ok(Number.isFinite(x.p) && !('material' in x), JSON.stringify(x));
  assert.ok(p(knowledge, 'band', 'standard').p > 0);
  // The reviewer's blocker F08 (medicine at standard, tools none, truly a
  // current-facts question): the measured tool confusion weighs a true
  // current-facts need, so U1 is judged at its probability, and a row's
  // expected deficit carries that hypothesis' part.
  const medicine = h('explain', 'standard', 'none', ['medicine']);
  const f08 = p(medicine, 'tools', 'standard', 'current_facts');
  assert.ok(f08.p > 0);
  const judged = lawReadJudged(TABLE, 'F4', r('explain', 'standard', 'none', ['medicine']), medicine);
  assert.ok(judged.some(j => j.need === 'current_facts' && j.band === 'standard' && j.tiers.includes('U1')));
  for (const [model, effort] of [['gpt-6.1-sol', 'max'], ['gpt-6.1-sol', 'low']]) {
    const sol = lawReadEvidence(TABLE, judged, 'openai_codex', model, effort, null, null);
    const alone = lawReadEvidence(TABLE, judged.filter(j => j.kind !== 'tools'), 'openai_codex', model, effort, null, null);
    assert.ok(sol.expected >= alone.expected - 1e-9, model + '@' + effort + ': the current-facts hypothesis is budgeted');
    assert.equal(sol.form === 'none', sol.expected > 1 + 1e-9);
  }
  // No band (no reading: family U) and a subjective request: no hypotheses.
  assert.equal(lawReaderHypotheses(TABLE, 'none', null), null);
  // Round 5 of 449 (lead decision D2): a reading inside the small-talk scope
  // is small talk while the expected deficit of a local small-talk reply,
  // P(not small talk | read as small talk) x the reference's success on those
  // other requests (a total failure there), is within tau; no materiality
  // constant. Ship 6 (D2), review 1: the shipped reader's measured
  // representative in-scope row is the owner's small-talk first turn that
  // reaches the law (question 12; the exact "hello" is pre-empted), clean,
  // in the knowledge row (the parent, the in-scope readings outside it, is
  // empty: the prior's), so P(not small talk) = (0 + w x 0.5) / (1 + w) =
  // 1/3 and the expectation 1/3 x 99 = 33 points > tau: small talk does
  // not bind the local row on the measured data (81 clean readings would,
  // 80 more); a reader with a measured in-scope row of 400 small-talk
  // readings (the mirror) holds; a reading naming medicine (the review's A1)
  // never does.
  const chat = skills => r('chat', 'light', 'none', skills);
  const shipped = lawSmallTalkReading(TABLE, 'local_llm:qwen3.5:9b', chat(['knowledge']));
  assert.equal(shipped.holds, false);
  assert.equal(shipped.basis, 'in_scope_measured');
  assert.equal(reader.subjective_scope_total.n, 1);
  assert.ok(Math.abs(shipped.p_non - est(0, 1, est(0, 0, root))) < 1e-12);
  assert.ok(Math.abs(shipped.p_non - 1 / 3) < 1e-12);
  assert.ok(Math.abs(shipped.d_not - 100 * lawAnchor(TABLE, 'light', 'knowledge')) < 1e-9);
  assert.ok(Math.abs(shipped.expected - shipped.p_non * shipped.d_not) < 1e-9 && shipped.expected > TABLE.tau.pct.tau);
  const mirrored = lawSmallTalkReading(ST.table, 'local_llm:qwen3.5:9b', chat(['knowledge']));
  assert.ok(mirrored.expected <= ST.table.tau.pct.tau && mirrored.holds);
  assert.equal(lawSmallTalkReading(ST.table, 'local_llm:qwen3.5:9b', chat(['knowledge'])).holds, true);
  assert.equal(lawSmallTalkReading(ST.table, 'local_llm:qwen3.5:9b', chat(['medicine'])).holds, false);
  assert.equal(lawSmallTalkReading(ST.table, 'local_llm:qwen3.5:9b', chat(['knowledge', 'medicine'])).holds, false);
  assert.equal(lawSmallTalkReading(ST.table, 'local_llm:qwen3.5:4b', {...chat(null), skills: null}).holds, false);
  assert.equal(lawSmallTalkReading(ST.table, 'local_llm:qwen9:1b', chat(['knowledge'])).holds, false);
  assert.equal(lawReaderHypotheses(TABLE, 'local_llm:qwen3.5:9b', r('chat', 'light', 'none', ['knowledge']), {subjective: true}), null);
  // A reader model the confusion never measured: every band and every skill,
  // with no probability (each weighed at its worst in the expectation).
  const unmeasured = lawReaderHypotheses(TABLE, 'local_llm:qwen9:1b', r('design', 'standard', 'none', ['math']));
  assert.equal(unmeasured.basis, 'reader_unmeasured');
  assert.deepEqual(unmeasured.skills, [...LAW_READ_SKILLS]);
  assert.ok(unmeasured.list.every(x => x.p === null) && unmeasured.list.length === 3);
});

test('round 5 of 449 (D1, D4): the expected deficit is the whole constraint; a residual gap is unmeasured for its row (evidence 20261116, the 2026-11-08 clause per model); a short tier costs its scored deficit; a skill the pool measures nowhere costs no row', () => {
  const tau = TABLE.tau.pct.tau, scale = 100 / tau;
  const read = {kind: 'read', band: 'light', p: 0.99, tiers: ['T1']};
  // A residual gap: a tier the row's model has no comparable score on (none
  // measured, none inferable under section 4.3 within the skill; ship 6, D4:
  // Claude's graduate science is no longer one). Round 5 (D4) priced it at the
  // reference's success, a total failure. Evidence 20261116 (owner order
  // 2026-11-16; lead decision 2026-11-17 extending the owner-approved
  // 2026-11-08 clause per model, both pools): it is unmeasured for that row,
  // exactly as a tier the pool scores on its reference alone is for the pool's
  // other models: a misread hypothesis on it costs nothing there at any
  // probability (the receipt names it), and a READ tier on it fails coverage.
  // The example is build 449's, on a copy of the table without Luna's Codex
  // writing cells (Codex scored deliverable writing, W2, on Sol 6, Sol 6.1 and
  // Astra; since evidence 20261116 Artificial Analysis's leaderboard Elo
  // scores Luna's too). The shipped table's own case is Sol 6.1 on Codex math
  // (below): Epoch AI's FrontierMath Tier 4 scores Astra and Luna at task
  // version 2.0.0, Sol's run is 2.1.0 (R3).
  const noLunaWriting = structuredClone(TABLE);
  const w2 = noLunaWriting.capability.tiers.W2.openai_codex;
  w2.cells = Object.fromEntries(Object.entries(w2.cells).filter(([cell]) => !cell.startsWith('gpt-6-luna@')));
  const passing = lawEvidence(noLunaWriting, ['T1'], 'openai_codex', 'gpt-6-luna', 'max', null, {band: 'light'});
  assert.equal(passing.form, 'b');
  const gap = lawEvidence(noLunaWriting, ['W2'], 'openai_codex', 'gpt-6-luna', 'max', null, {band: 'deep'});
  assert.deepEqual([gap.form, gap.gap, gap.residual, gap.tiers[0][1]], ['none', true, true, 'unscored']);
  assert.deepEqual(lawJudgingTiers(noLunaWriting, 'openai_codex', 'W2'), ['W2']);
  for (const p of [0.01, 0.3, 0.9]) {
    const misread = lawReadEvidence(noLunaWriting, [{...read, p: 1 - p}, {kind: 'band', band: 'deep', p, tiers: ['W2']}],
      'openai_codex', 'gpt-6-luna', 'max', null, null);
    assert.equal(misread.form, 'b', String(p));
    assert.ok(Math.abs(misread.expected - Math.round((1 - p) * Math.max(0, passing.worst) * 1000) / 1000) < 2e-3, String(p));
    assert.deepEqual(misread.unmeasured, ['W2']);
  }
  const writingRead = lawReadEvidence(noLunaWriting, [{kind: 'read', band: 'standard', p: 1, tiers: ['W2']}], 'openai_codex',
    'gpt-6-luna', 'max', null, null);
  assert.deepEqual([writingRead.form, writingRead.coverage, writingRead.expected <= 1], ['none', false, true]);
  assert.ok(writingRead.tiers.some(([tier, state, detail]) => tier === 'coverage' && state === 'fail' && detail === 'coverage:W2 unmeasured'));
  // The same clause in the Claude pool (both pools): on a copy without Sonnet
  // 5.5's math cells, its math is unmeasured for Sonnet's rows while Opus 5.5
  // and Fable keep their scores, so Sonnet's math misread costs nothing.
  const noSonnetMath = structuredClone(TABLE);
  const t3mClaude = noSonnetMath.capability.tiers.T3M.anthropic_shared;
  t3mClaude.cells = Object.fromEntries(Object.entries(t3mClaude.cells).filter(([cell]) => !cell.startsWith('claude-sonnet-5-5@')));
  assert.ok(Object.keys(t3mClaude.cells).some(cell => cell.startsWith('claude-opus-5-5@')));
  const sonnetAtRead = Math.max(0, lawEvidence(noSonnetMath, ['T1'], 'anthropic_shared', 'claude-sonnet-5-5', 'max', null, {band: 'light'}).worst);
  const sonnetMisread = lawReadEvidence(noSonnetMath, [{...read, p: 0.9}, {kind: 'band', band: 'deep', p: 0.1, tiers: ['T3M']}],
    'anthropic_shared', 'claude-sonnet-5-5', 'max', null, null);
  assert.deepEqual([sonnetMisread.unmeasured, Math.abs(sonnetMisread.expected - Math.round(0.9 * sonnetAtRead * 1000) / 1000) < 2e-3],
    [['T3M'], true]);
  // The cap of a hypothesis stays the reference's success there (at most the
  // whole scale): a scored deficit is clamped to it.
  const cap = 100 * lawReferenceSuccess(noLunaWriting, 'deep', ['W2'], null, 'openai_codex') / tau;
  assert.ok(cap > 1 && cap <= scale + 1e-9);
  // Jointly budgeted (scored deficits on the shipped table, where Artificial
  // Analysis's leaderboard Elo and Vals score Luna's Codex writing below the
  // bar): two hypotheses, each within tau alone, together not.
  const lunaW2 = lawEvidence(TABLE, ['W2'], 'openai_codex', 'gpt-6-luna', 'max', null, {band: 'deep'});
  assert.deepEqual([lunaW2.residual, lunaW2.tiers[0][1]], [false, 'fail']);
  const lunaW2Deficit = Math.min(cap, Math.max(0, lunaW2.worst));
  assert.ok(lunaW2Deficit > 1);
  const below = (1 - 0.99 * Math.max(0, passing.worst)) / lunaW2Deficit;
  const pass = lawReadEvidence(TABLE, [read, {kind: 'band', band: 'deep', p: below * 0.9, tiers: ['W2']}],
    'openai_codex', 'gpt-6-luna', 'max', null, null);
  assert.equal(pass.form, 'b');
  assert.ok(pass.tiers.some(([tier, state]) => tier === 'E' && state === 'pass'));
  const fail = lawReadEvidence(TABLE, [read, {kind: 'band', band: 'deep', p: below * 0.6, tiers: ['W2']},
    {kind: 'band', band: 'standard', p: below * 0.6, tiers: ['W2']}], 'openai_codex', 'gpt-6-luna', 'max', null, null);
  assert.equal(fail.form, 'none', JSON.stringify(fail.tiers));
  assert.ok(fail.tiers.some(([tier, state]) => tier === 'E' && state === 'fail'));
  assert.ok(Array.isArray(fail.top) && fail.top.length >= 1);
  // No hypothesis is required within tau on its own (the ship rounds' extra
  // worst-case clause is withdrawn): a row that FAILS a hypothesis (a measured
  // deficit past tau) at a small probability passes while E <= 1.
  for (const [model, effort] of [['claude-opus-5-5', 'low'], ['claude-opus-5-5', 'medium'], ['claude-sonnet-5-5', 'high'],
    ['claude-sonnet-5-5', 'max'], ['claude-opus-5-5', 'xhigh']]) {
    const atRead = lawEvidence(TABLE, ['T1'], 'anthropic_shared', model, effort, null, {band: 'light'});
    const atStandard = lawEvidence(TABLE, ['T1'], 'anthropic_shared', model, effort, null, {band: 'standard'});
    const depth = e => e.form === 'b' ? Math.max(0, e.worst) : e.gap ? 100 * lawReferenceSuccess(TABLE, 'standard', ['T1'], null,
      'anthropic_shared') / tau : Math.max(0, e.worst);
    const E = 0.95 * Math.max(0, atRead.worst) + 0.05 * depth(atStandard);
    const got = lawReadEvidence(TABLE, [{...read, p: 0.95}, {kind: 'band', band: 'standard', p: 0.05, tiers: ['T1']}],
      'anthropic_shared', model, effort, null, null);
    assert.equal(got.form === 'none', E > 1 + 1e-9, model + '@' + effort + ' E ' + E);
    if (got.form !== 'none') assert.ok(Math.abs(got.expected - Math.round(E * 1000) / 1000) < 1e-9);
  }
  const someFailAdmitted = [['claude-opus-5-5', 'low'], ['claude-opus-5-5', 'medium'], ['claude-sonnet-5-5', 'high'],
    ['claude-sonnet-5-5', 'max']].some(([model, effort]) =>
    lawEvidence(TABLE, ['T1'], 'anthropic_shared', model, effort, null, {band: 'standard'}).form === 'none' &&
    lawReadEvidence(TABLE, [{...read, p: 0.95}, {kind: 'band', band: 'standard', p: 0.05, tiers: ['T1']}], 'anthropic_shared',
      model, effort, null, null).form === 'b');
  assert.ok(someFailAdmitted, 'a row failing the standard band on its own is admitted when the expectation holds');
  // Review 1 of round 5 (lead decision D4, DESIGN-9 sections 1.2 and 4.3: no
  // score is never exclusion): every hypothesis is priced at its scored
  // deficit after section 4.3's fill, a tier short of coverage included
  // (Sonnet 5.5 has U1's Toolathlon and no AutoB; until evidence 20261116
  // the example was Opus 5.5's T3 without ARC2-semi, which ARC Prize's
  // verified runs now measure at every effort); a residual gap (no score
  // anywhere in the skill: Sol 6.1 on Codex math; ship 6, D4: Claude's
  // graduate science is filled from its knowledge tiers) was the total, even
  // beside a failing tier, and since evidence 20261116 is unmeasured for its
  // row (above). Round 5's 'uncovered' rule is withdrawn.
  const mixed = lawEvidence(TABLE, ['T1', 'U1'], 'anthropic_shared', 'claude-sonnet-5-5', 'xhigh', null, {band: 'standard'});
  assert.deepEqual([mixed.form, mixed.gap, mixed.residual], ['none', false, false]);
  assert.deepEqual(mixed.tiers.map(([tier, state]) => tier + '=' + state), ['T1=fail', 'U1=short']);
  for (const effort of ['xhigh', 'max']) {
    const atStandard = lawEvidence(TABLE, ['T1', 'U1'], 'anthropic_shared', 'claude-sonnet-5-5', effort, null, {band: 'standard'});
    const e = lawReadEvidence(TABLE, [{...read, p: 0.99}, {kind: 'skill', band: 'standard', skill: 'tools', p: 0.01,
      tiers: ['T1', 'U1']}], 'anthropic_shared', 'claude-sonnet-5-5', effort, null, null);
    const atRead = Math.max(0, lawEvidence(TABLE, ['T1'], 'anthropic_shared', 'claude-sonnet-5-5', effort, null, {band: 'light'}).worst);
    assert.equal(atStandard.residual, false, effort);
    assert.equal(atStandard.tiers.find(([tier]) => tier === 'U1')[1], 'short', effort);
    assert.ok(Math.abs(e.expected - Math.round((0.99 * atRead + 0.01 * Math.max(0, atStandard.worst)) * 1000) / 1000) < 2e-3, effort);
  }
  // Beside a failing tier a residual gap is still unmeasured for its row: the
  // hypothesis costs its scored tiers' deficit (deep knowledge plus
  // deliverable writing on Codex, on the copy above: T1F failing at deep and
  // W2 unscored for Luna, nothing in the skill to fill it from), never the
  // reference's total.
  const residual = lawEvidence(noLunaWriting, ['T1', 'T1F', 'W2'], 'openai_codex', 'gpt-6-luna', 'low', null, {band: 'deep'});
  assert.deepEqual([residual.residual, residual.tiers.map(([, state]) => state).includes('fail')], [true, true]);
  const totalDeep = 100 * lawReferenceSuccess(noLunaWriting, 'deep', ['T1', 'T1F', 'W2'], null, 'openai_codex') / tau;
  const withResidual = lawReadEvidence(noLunaWriting, [{...read, p: 0.99}, {kind: 'band', band: 'deep', p: 0.01, tiers: ['T1', 'T1F', 'W2']}],
    'openai_codex', 'gpt-6-luna', 'low', null, null);
  const atReadLowLuna = Math.max(0, lawEvidence(noLunaWriting, ['T1'], 'openai_codex', 'gpt-6-luna', 'low', null, {band: 'light'}).worst);
  assert.ok(Math.abs(withResidual.expected - Math.round((0.99 * atReadLowLuna + 0.01 * Math.min(totalDeep, Math.max(0, residual.worst))) * 1000) / 1000) < 2e-3);
  assert.deepEqual(withResidual.unmeasured, ['W2']);
  const atReadLow = Math.max(0, lawEvidence(TABLE, ['T1'], 'openai_codex', 'gpt-6.1-sol', 'low', null, {band: 'light'}).worst);
  const solPassing = lawEvidence(TABLE, ['T1'], 'openai_codex', 'gpt-6.1-sol', 'max', null, {band: 'light'});
  assert.equal(solPassing.form, 'b');
  // Owner order 2026-11-08 (DESIGN-9 sections 1.2, 4.3 and 5): a tier the
  // pool scores on its reference model alone gives no other model of the
  // pool same-skill evidence either, so for a row of another model it is a
  // tier the pool measures nowhere: the evidence still records the row's
  // gap, but the hypothesis is priced on the tiers it measures, never the
  // reference's total (a 2.6% hard-reasoning misread sent every light
  // knowledge reading on Codex to Astra max, against section 5's grid, Sol
  // 6.1 high). The reference's own rows are scored there and keep their
  // measured deficit. Since evidence 20261116 no tier of the shipped table is
  // scored on its pool's reference alone (Codex hard reasoning, the order's
  // case, GeneBench on Astra only, now has ARC Prize's ARC-AGI-2 and
  // Artificial Analysis's HLE-Diamond on Sol 6.1, Terra and Luna), so the
  // rule is shown on a copy of the table whose Codex T3 keeps Astra's cells
  // only; on the shipped table Sol's hard-reasoning misread is priced at its
  // measured T3 deficit.
  const refOnly = structuredClone(TABLE);
  const t3 = refOnly.capability.tiers.T3.openai_codex;
  t3.cells = Object.fromEntries(Object.entries(t3.cells).filter(([cell]) => cell.startsWith('gpt-6-astra@')));
  assert.deepEqual(lawJudgingTiers(refOnly, 'openai_codex', 'T3'), ['T3']);
  const solT3 = lawEvidence(refOnly, ['T1', 'T1F', 'T3'], 'openai_codex', 'gpt-6.1-sol', 'low', null, {band: 'deep'});
  assert.deepEqual([solT3.residual, solT3.tiers.find(([tier]) => tier === 'T3')[1]], [true, 'unscored']);
  const withReferenceOnly = lawReadEvidence(refOnly, [{...read, p: 0.99}, {kind: 'band', band: 'deep', p: 0.01, tiers: ['T1', 'T1F', 'T3']}],
    'openai_codex', 'gpt-6.1-sol', 'low', null, null);
  assert.ok(Math.abs(withReferenceOnly.expected - Math.round((0.99 * atReadLow + 0.01 * Math.max(0, solT3.worst)) * 1000) / 1000) < 2e-3);
  assert.deepEqual(withReferenceOnly.unmeasured, ['T3']);
  assert.equal(lawEvidence(refOnly, ['T3'], 'openai_codex', 'gpt-6-astra', 'high', null, {band: 'deep'}).residual, false);
  const hardOnly = lawReadEvidence(refOnly, [read, {kind: 'band', band: 'deep', p: 0.3, tiers: ['T3']}],
    'openai_codex', 'gpt-6.1-sol', 'max', null, null);
  assert.equal(hardOnly.form, 'b');
  assert.ok(Math.abs(hardOnly.expected - Math.round(0.99 * Math.max(0, solPassing.worst) * 1000) / 1000) < 2e-3);
  const shippedT3 = lawEvidence(TABLE, ['T3'], 'openai_codex', 'gpt-6.1-sol', 'max', null, {band: 'deep'});
  assert.deepEqual([shippedT3.residual, shippedT3.tiers[0][1]], [false, 'fail']);
  const hardShipped = lawReadEvidence(TABLE, [read, {kind: 'band', band: 'deep', p: 0.3, tiers: ['T3']}],
    'openai_codex', 'gpt-6.1-sol', 'max', null, null);
  assert.deepEqual([hardShipped.form, hardShipped.unmeasured], ['none', undefined]);
  // Owner order 2026-11-07 (DESIGN-9 sections 1.2, 4.3 and 5): a tier of a
  // skill the POOL measures nowhere (no tier, no substitute, no fill) gives
  // the pool no reference result there, so it is no row's deficit; the
  // evidence still records the gap (no value), but the hypothesis is priced
  // on the tiers the pool measures. Since evidence 20261116 every skill a
  // reading reaches is measured in both pools (the order's case was Codex
  // math), so the rule is shown on a copy of the table without Codex's T3M
  // (the shipped table of build 449): deep knowledge plus math on Codex
  // costs Sol at low its scored deep knowledge deficit, never the
  // reference's total.
  const noMath = structuredClone(TABLE);
  delete noMath.capability.tiers.T3M.openai_codex;
  assert.deepEqual(lawJudgingTiers(noMath, 'openai_codex', 'T3M'), []);
  const unmeasured = lawEvidence(noMath, ['T1', 'T1F', 'T3M'], 'openai_codex', 'gpt-6.1-sol', 'low', null, {band: 'deep'});
  assert.deepEqual([unmeasured.residual, unmeasured.tiers.find(([tier]) => tier === 'T3M')[1]], [true, 'unpublished']);
  const withUnmeasured = lawReadEvidence(noMath, [{...read, p: 0.99}, {kind: 'band', band: 'deep', p: 0.01, tiers: ['T1', 'T1F', 'T3M']}],
    'openai_codex', 'gpt-6.1-sol', 'low', null, null);
  assert.ok(Math.abs(withUnmeasured.expected - Math.round((0.99 * atReadLow + 0.01 * Math.max(0, unmeasured.worst)) * 1000) / 1000) < 2e-3);
  assert.deepEqual(withUnmeasured.unmeasured, ['T3M']);
  // On the shipped table the pool measures math (evidence 20261116: Epoch
  // AI's FrontierMath Tier 4, task version 2.0.0, on Astra at every effort
  // and Luna at max), so the 2026-11-07 clause no longer reaches Codex math.
  // Sol 6.1's Epoch run is task version 2.1.0 (R3): it holds no comparable
  // math score, the tier stays a residual gap for its rows, and the per-model
  // clause (above) prices its math misread exactly as the 2026-11-07 copy
  // does: its scored deep knowledge deficit, T3M named unmeasured. Luna's
  // rows are priced on their measured math deficit.
  assert.deepEqual(lawJudgingTiers(TABLE, 'openai_codex', 'T3M'), ['T3M']);
  const solMath = lawEvidence(TABLE, ['T1', 'T1F', 'T3M'], 'openai_codex', 'gpt-6.1-sol', 'low', null, {band: 'deep'});
  assert.deepEqual([solMath.residual, solMath.tiers.find(([tier]) => tier === 'T3M')[1]], [true, 'unscored']);
  const withSolMath = lawReadEvidence(TABLE, [{...read, p: 0.99}, {kind: 'band', band: 'deep', p: 0.01, tiers: ['T1', 'T1F', 'T3M']}],
    'openai_codex', 'gpt-6.1-sol', 'low', null, null);
  assert.ok(Math.abs(withSolMath.expected - Math.round((0.99 * atReadLow + 0.01 * Math.max(0, solMath.worst)) * 1000) / 1000) < 2e-3);
  assert.deepEqual(withSolMath.unmeasured, ['T3M']);
  const lunaMath = lawEvidence(TABLE, ['T3M'], 'openai_codex', 'gpt-6-luna', 'max', null, {band: 'deep'});
  assert.deepEqual([lunaMath.residual, lunaMath.tiers[0][1]], [false, 'fail']);
  const lunaMisread = lawReadEvidence(TABLE, [{...read, p: 0.7}, {kind: 'band', band: 'deep', p: 0.3, tiers: ['T3M']}],
    'openai_codex', 'gpt-6-luna', 'max', null, null);
  assert.deepEqual([lunaMisread.form, lunaMisread.unmeasured], ['none', undefined]);
  // A math hypothesis at any probability: one whose every tier the pool
  // measures nowhere costs 0 (the reference and Sol are equally unmeasured
  // there: their expected deficit is 0, the total only the worst case).
  const mathOnly = lawReadEvidence(noMath, [{...read, p: 0.7}, {kind: 'band', band: 'deep', p: 0.3, tiers: ['T3M']}],
    'openai_codex', 'gpt-6.1-sol', 'max', null, null);
  assert.equal(mathOnly.form, 'b');
  assert.ok(Math.abs(mathOnly.expected - Math.round(0.7 * Math.max(0, solPassing.worst) * 1000) / 1000) < 2e-3);
  assert.ok(mathOnly.tiers.some(([tier, state, detail]) => tier === 'E' && state === 'pass' && /unmeasured T3M$/.test(detail)));
  const mathOnlyShipped = lawReadEvidence(TABLE, [{...read, p: 0.7}, {kind: 'band', band: 'deep', p: 0.3, tiers: ['T3M']}],
    'openai_codex', 'gpt-6.1-sol', 'max', null, null);
  assert.equal(mathOnlyShipped.form, 'b');
  assert.ok(Math.abs(mathOnlyShipped.expected - Math.round(0.7 * Math.max(0, solPassing.worst) * 1000) / 1000) < 2e-3);
  assert.ok(mathOnlyShipped.tiers.some(([tier, state, detail]) => tier === 'E' && state === 'pass' && /unmeasured T3M$/.test(detail)));
  // The Schrodinger shape (a standard science explanation, the reader's
  // measured math misread): where the pool measures no math the misread adds
  // nothing to Sol at max past its standard knowledge deficit, so E is the
  // read band's. On the shipped table the same holds for Sol 6.1, whose math
  // is unmeasured for its rows (per model, above).
  const standardKnowledge = lawEvidence(noMath, ['T1', 'T1F'], 'openai_codex', 'gpt-6.1-sol', 'max', null, {band: 'standard'});
  const schrodingerOf = table => lawReadEvidence(table, [{kind: 'read', band: 'standard', p: 0.93, tiers: ['T1', 'T1F']},
    {kind: 'skill', band: 'standard', skill: 'math', p: 0.07, tiers: ['T1', 'T1F', 'T3M']}], 'openai_codex', 'gpt-6.1-sol', 'max', null, null);
  const schrodinger = schrodingerOf(noMath);
  assert.equal(schrodinger.form, 'b');
  assert.ok(Math.abs(schrodinger.expected - Math.round(0.93 * Math.max(0, standardKnowledge.worst) * 1000) / 1000) < 2e-3);
  const shippedKnowledge = lawEvidence(TABLE, ['T1', 'T1F'], 'openai_codex', 'gpt-6.1-sol', 'max', null, {band: 'standard'});
  const schrodingerShipped = schrodingerOf(TABLE);
  assert.equal(schrodingerShipped.form, 'b');
  assert.ok(Math.abs(schrodingerShipped.expected - Math.round(0.93 * Math.max(0, shippedKnowledge.worst) * 1000) / 1000) < 2e-3);
  assert.deepEqual(schrodingerShipped.unmeasured, ['T3M']);
  // Where the pool DOES measure math (Claude: ArXivMath on T3M) its rows are
  // priced on their measured math deficits, as ever.
  const claudeMath = lawReadEvidence(TABLE, [{kind: 'read', band: 'standard', p: 0.93, tiers: ['T1']},
    {kind: 'skill', band: 'standard', skill: 'math', p: 0.07, tiers: ['T1', 'T3M']}], 'anthropic_shared', 'claude-sonnet-5-5', 'low', null, null);
  const sonnetMath = lawEvidence(TABLE, ['T1', 'T3M'], 'anthropic_shared', 'claude-sonnet-5-5', 'low', null, {band: 'standard'});
  assert.equal(sonnetMath.residual, false);
  assert.equal(claudeMath.unmeasured, undefined);
  // On the reading the reader RETURNED, a tier the pool measures nowhere is
  // no evidence that the row gives the reference's result (section 4.5's
  // coverage: only the reference, section 5's Codex math, Astra max), never
  // a price, however small E (the copy without Codex's T3M, above; on the
  // shipped table the same for Sol 6.1, whose math is unmeasured for its rows:
  // the README explanation read as math binds Astra, the Codex test above).
  const mathRead = lawReadEvidence(noMath, [{kind: 'read', band: 'light', p: 1, tiers: ['T3M']}], 'openai_codex',
    'gpt-6.1-sol', 'max', null, null);
  assert.deepEqual([mathRead.form, mathRead.coverage, mathRead.expected <= 1], ['none', false, true]);
  assert.ok(mathRead.tiers.some(([tier, state, detail]) => tier === 'coverage' && state === 'fail' && detail === 'coverage:T3M unmeasured'));
  const mathReadShipped = lawReadEvidence(TABLE, [{kind: 'read', band: 'light', p: 1, tiers: ['T3M']}], 'openai_codex',
    'gpt-6.1-sol', 'max', null, null);
  assert.deepEqual([mathReadShipped.form, mathReadShipped.coverage, mathReadShipped.expected <= 1], ['none', false, true]);
  assert.ok(mathReadShipped.tiers.some(([tier, state, detail]) => tier === 'coverage' && state === 'fail' && detail === 'coverage:T3M unmeasured'));
  // Ship 6 of 449 (lead decision D4): Claude's deep science is no residual
  // gap: T2 is filled from Claude's knowledge tier, so the deep hypothesis is
  // priced at its SCORED deficit (Opus 5.5 at low fails T1 at deep), never
  // the reference's total.
  const filledDeep = lawEvidence(TABLE, ['T1', 'T1F', 'T2'], 'anthropic_shared', 'claude-opus-5-5', 'low', null, {band: 'deep'});
  assert.deepEqual([filledDeep.residual, filledDeep.tiers.map(([, state]) => state).includes('fail')], [false, true]);
  const withFill = lawReadEvidence(TABLE, [{...read, p: 0.99}, {kind: 'band', band: 'deep', p: 0.01, tiers: ['T1', 'T1F', 'T2']}],
    'anthropic_shared', 'claude-opus-5-5', 'low', null, null);
  const atReadOpusLow = Math.max(0, lawEvidence(TABLE, ['T1'], 'anthropic_shared', 'claude-opus-5-5', 'low', null, {band: 'light'}).worst);
  assert.ok(Math.abs(withFill.expected - Math.round((0.99 * atReadOpusLow + 0.01 * Math.max(0, filledDeep.worst)) * 1000) / 1000) < 2e-3);
  // Section 4.5's coverage rule stays on the reading the reader returned: a
  // short READ tier makes the row inadmissible however small its E.
  const shortRead = lawReadEvidence(TABLE, [{kind: 'read', band: 'light', p: 1, tiers: ['U1']}], 'anthropic_shared',
    'claude-sonnet-5-5', 'max', null, null);
  assert.deepEqual([shortRead.form, shortRead.coverage, shortRead.expected <= 1], ['none', false, true]);
  assert.ok(shortRead.tiers.some(([tier, state]) => tier === 'coverage' && state === 'fail'));
  // A tool-less surface fails a hypothesis that the request needs a tool
  // outright: its deficit there is the reference's success (lawToolDeficit's).
  const tool = {kind: 'tools', band: 'light', need: 'current_facts', p: 0.004, tiers: ['T1', 'T1F', 'U1']};
  const agent = lawReadEvidence(TABLE, [{...read, p: 0.996}, tool], 'anthropic_shared', 'claude-opus-5-5', 'max', null, null);
  const chat = lawReadEvidence(TABLE, [{...read, p: 0.996}, tool], 'anthropic_shared', 'claude-opus-5-5', 'max', null, null, {toolless: true});
  const failure = 100 * lawReferenceSuccess(TABLE, 'light', tool.tiers) / tau;
  assert.ok(Math.abs(lawToolDeficit(TABLE, [tool]) - 0.004 * failure) < 1e-9);
  assert.ok(chat.expected >= agent.expected - 1e-9);
  const opusMax = lawEvidence(TABLE, ['T1'], 'anthropic_shared', 'claude-opus-5-5', 'max', null, {band: 'light'});
  assert.equal(opusMax.form, 'b');
  assert.ok(Math.abs(chat.expected - Math.round((0.996 * Math.max(0, opusMax.worst) + 0.004 * Math.max(0, failure - Math.max(0, opusMax.worst))) * 1000) / 1000) < 2e-3);
});

test('round 5 of 449 (D1): a misread is weighed in the expectation: DESIGN-9 J read as knowledge budgets W1 at its probability', () => {
  // The review-1 live misread of J ('60쪽 재무보고서 분석' read as knowledge at
  // standard): the knowledge reading's measured misses include a supplied
  // document (writing_document), so W1 is judged at that hypothesis'
  // probability; the drawn route keeps its EXPECTED deficit within tau (D1:
  // the expectation is the whole constraint, no keyword or case rule), and the
  // hand label's own verdict on it is the gate's report.
  const q = OWNER.questions.find(item => item.request === '60쪽 재무보고서 분석');
  const misread = lawOf(q, c => ({...c, routing_law: {...c.routing_law, reader: 'local_llm:qwen3.5:9b',
    reading: {task_type: 'explain', difficulty: 'standard', needs_tools: 'none', domain: 'general', skills: ['knowledge']}}}));
  const routed = routeOf(q.request, misread);
  const w1 = routed.law.hypotheses.judged.filter(({skill, tiers}) => skill === 'writing_document' && tiers.includes('W1'));
  assert.ok(w1.length && w1.every(h => h.p > 0), JSON.stringify(routed.law.hypotheses));
  const pick = routed.law.candidates.find(([key]) => key === routed.route);
  if (pick[1] !== 'reference') {
    assert.ok(routed.law.hypotheses.expected <= 1 + 1e-9);
    // Without the W1 hypotheses the same row's expectation is no larger: the
    // misread is budgeted, never ignored.
    const [surface, rest] = [routed.route.slice(0, routed.route.indexOf(':')), routed.route.slice(routed.route.indexOf(':') + 1)];
    const at = rest.lastIndexOf('@'), pool = surface === 'codex' ? 'openai_codex' : 'anthropic_shared';
    const all = lawReadEvidence(TABLE, routed.law.hypotheses.judged, pool, rest.slice(0, at), rest.slice(at + 1), 'F3x', null,
      {toolless: surface.endsWith('-chat')});
    const without = lawReadEvidence(TABLE, routed.law.hypotheses.judged.filter(h => h.skill !== 'writing_document'), pool,
      rest.slice(0, at), rest.slice(at + 1), 'F3x', null, {toolless: surface.endsWith('-chat')});
    assert.ok(all.expected >= without.expected - 1e-9 && all.expected <= 1 + 1e-9, routed.route);
  }
  const held = constraintOf(routed, {band: 'standard', skills: ['writing_document'], task_type: 'explain', needs_tools: 'none'}, TABLE);
  assert.ok(held.ok === true || held.ok === false, routed.route + ' ' + held.why);
});

test('round 5 of 449 (D1): the tool need is the same expectation: a tool-capable surface exactly when P(need) x the reference\'s success > tau', () => {
  // The reviewer's corpus request #57 and held-out g35 (read 'none', labeled
  // current facts and workspace), each read as the reader read it: a
  // tool-less row (a chat lane, the local row) gives none of the reference's
  // result on a request that needed a tool, so its expected tool deficit is
  // the sum over the measured tool-need hypotheses of P(need) x the
  // reference's success there; past tau the request is agent-only, no
  // separate floor constant.
  const base = question(11);
  const tool = key => !key.startsWith('local:') && !key.split(':')[0].endsWith('-chat');
  const tau = TABLE.tau.pct.tau;
  for (const [request, extra, family] of [
    ['Which is the newest MacBook?', {task_type: 'explain', difficulty: 'light', needs_tools: 'none'}, 'F2'],
    ['React 컴포넌트에서 무한 렌더링 생기는 원인 찾아줘', {task_type: 'explain', difficulty: 'standard', needs_tools: 'none'}, 'F4']]) {
    const law = lawAs(base, ['knowledge'], extra);
    const hypotheses = lawReaderHypotheses(TABLE, law.routing_law.reader, law.routing_law.reading);
    const judged = lawReadJudged(TABLE, family, law.routing_law.reading, hypotheses);
    const sum = judged.filter(h => h.kind === 'tools' && h.need !== 'none')
      .reduce((acc, h) => acc + h.p * 100 * lawReferenceSuccess(TABLE, h.band, h.tiers) / tau, 0);
    assert.ok(Math.abs(lawToolDeficit(TABLE, judged) - sum) < 1e-9, request);
    const r = routeOf(request, law);
    assert.ok(Math.abs(r.law.hypotheses.tool_deficit - Math.round(sum * 1e6) / 1e6) < 1e-6, request);
    const agentOnly = sum > 1 + 1e-9;
    assert.equal(agentOnly, true, request + ': the measured tool confusion puts the expected tool deficit past tau (' + sum + ')');
    assert.ok(tool(r.route), request + ' -> ' + r.route);
    assert.ok(!r.law.candidates.find(([key]) => key.startsWith('local:')), request + ': the local row is no candidate');
    for (const [key, , , , excluded] of r.law.candidates)
      assert.ok(tool(key) || excluded !== null, request + ': ' + key + ' must not be admissible');
    // Where the reader measured 'none' readings needing no tool (the mirror),
    // the tool-less rows compete again: the floor is the measurement's.
    const mirrored = TF.mirror.lawReaderHypotheses(TF.table, law.routing_law.reader, law.routing_law.reading);
    assert.ok(TF.mirror.lawToolDeficit(TF.table, TF.mirror.lawReadJudged(TF.table, family, law.routing_law.reading, mirrored)) <= 1);
  }
  // A cut reading (family U: no reading, every skill's tiers) says nothing
  // about tools: agent rows only.
  const cut = lawOf(base, c => ({...c, routing_law: {...c.routing_law, reading: null, reader: 'none'}}));
  const unread = routeOf(base.request, cut);
  assert.equal(unread.law.family, 'U');
  assert.ok(tool(unread.route), unread.route);
  assert.ok(unread.law.candidates.every(([key, , , , excluded]) => tool(key) || excluded !== null));
  // Exactly when: a reading whose tool-need mass is below tau / p_R keeps the
  // chat lane (DESIGN-9 C, x^2 sin x, read as math: its expected tool deficit
  // is within tau).
  const math = question(19);
  const mathRouted = routeOf(math.request, lawOf(math));
  assert.ok(mathRouted.law.hypotheses.tool_deficit <= 1, String(mathRouted.law.hypotheses.tool_deficit));
  assert.ok(mathRouted.law.candidates.some(([key, form, , , excluded]) => key.startsWith('claude-chat:') && excluded === null),
    'a chat-lane row stays admissible');
});

test('round 5 of 449 (D1): a missing skills reading takes its task type\'s most probable skill, every other skill weighed', () => {
  const q = question(2);
  const missing = lawOf(q, c => ({...c, routing_law: {...c.routing_law,
    reading: {task_type: 'explain', difficulty: 'standard', needs_tools: 'none', domain: 'general'}}}));
  const routed = routeOf(q.request, missing);
  const reader = TABLE.reader.models['qwen3.5:9b'];
  const w = TABLE.reader.weight, root = TABLE.reader.prior.failures / TABLE.reader.prior.runs;
  const est = (k, n, parent) => (k + w * parent) / (n + w);
  const row = reader.task_skills.explain;
  const taskP = Object.fromEntries(LAW_READ_SKILLS.map(s => [s, est(row.true[s] ?? 0, row.n,
    est((reader.task_total[s] ?? 0) - (row.true[s] ?? 0), reader.task_items - row.n, root))]));
  const top = LAW_READ_SKILLS.reduce((best, s) => taskP[s] > taskP[best] + 1e-12 ? s : best, LAW_READ_SKILLS[0]);
  assert.equal(routed.law.hypotheses.basis, 'skills_missing_task_type');
  assert.deepEqual(routed.law.hypotheses.skills, [top]);
  // Never knowledge alone: every other skill is a hypothesis in the
  // expectation, at the band's probability times the skill's given the task.
  const skillsWeighed = new Set(routed.law.hypotheses.judged.filter(h => h.kind === 'skill' && h.p > 0).map(h => h.skill));
  assert.deepEqual([...skillsWeighed].sort(), LAW_READ_SKILLS.filter(s => s !== top).sort());
  const pick = routed.law.candidates.find(([key]) => key === routed.route);
  assert.ok(pick[1] === 'reference' || routed.law.hypotheses.expected <= 1 + 1e-9, routed.route);
});

test('ship of 449: p_R learns from the reference\'s own outcomes and through a positive gap only, never a cheaper row\'s failure as the reference\'s', () => {
  const record = (model, effort, extra = {}) => ({schema: 1, route_kind: 'law', escalated: false, model, effort, settled_at_ms: 1,
    law: {family: 'F2', band: 'light', skills: ['knowledge:answer']}, check_outcome: 'screen_pass', ...extra});
  // A reference's delivered answer is a run of the reference; corrected, a failure.
  assert.deepEqual(lawReferenceAnchorOutcome(record('claude-fable-5-1', 'max'), TABLE),
    {key: 'claude-fable-5-1@max|F2', model: 'claude-fable-5-1', effort: 'max', family: 'F2', failed: false});
  assert.equal(lawReferenceAnchorOutcome(record('claude-fable-5-1', 'max', {owner_correction: true}), TABLE).failed, true);
  assert.equal(lawReferenceAnchorOutcome(record('claude-fable-5-1', 'max', {escalated: true}), TABLE).failed, false,
    'the escalation a cheaper row ran is the reference\'s own answer');
  assert.equal(lawReferenceAnchorOutcome(record('claude-opus-5-5', 'max'), TABLE), null);
  assert.deepEqual(lawAnchorOutcome(record('gpt-6-astra', 'ultra', {escalated: true})),
    {band: 'light', skills: [{skill: 'knowledge', variant: 'answer'}], model: 'gpt-6-astra', effort: 'ultra', failed: false});
  // A non-reference row with no positive gap is never read as the reference.
  const gapOf = (model, effort) => lawAnchorGap(TABLE, 'light', 'knowledge', 'answer', model, effort);
  const cells = Object.entries(TABLE.quota).map(([, cell]) => cell).filter(cell => !lawIsReference(TABLE, cell.model, cell.effort));
  const flat = cells.find(cell => { const g = gapOf(cell.model, cell.effort); return g !== null && g <= 0; });
  const steep = cells.find(cell => { const g = gapOf(cell.model, cell.effort); return g !== null && g > 0; });
  const learnedOf = (model, effort, runs, failures) =>
    new Map([['anchor|light|knowledge:answer|' + model + '@' + effort, {runs, failures}]]);
  if (flat) assert.equal(lawAnchor(TABLE, 'light', 'knowledge', learnedOf(flat.model, flat.effort, 5, 5)), TABLE.anchors.prior.light,
    'a no-gap cheaper row\'s failures never move the reference\'s anchor');
  assert.ok(steep, 'a row with a positive gap exists');
  const viaReference = lawAnchor(TABLE, 'light', 'knowledge', learnedOf('claude-fable-5-1', 'max', 1, 1));
  const viaCheaper = lawAnchor(TABLE, 'light', 'knowledge', learnedOf(steep.model, steep.effort, 1, 1));
  assert.ok(viaReference < viaCheaper && viaCheaper < TABLE.anchors.prior.light,
    `one reference failure moves p_R more than one failure of a row with a gap (${viaReference} < ${viaCheaper})`);
});

test('ship of 449: every small-talk admission reads Core\'s live ledger, the R0 hostPlan path included', () => {
  const q = question(12);
  // A writer lane (the owner granted writes): small talk runs read-only only
  // while the local row has evidence for it (the owner's judgment).
  const law = lawOf(q, c => {
    const writers = c.candidates.filter(row => row.surface !== 'local' && row.surface !== 'claude-chat' && row.scope === 'read_only')
      .map(row => ({...row, scope: 'workspace_write', permission_profile: 'workspace_write', allowed_paths: ['**'],
        tools: ['read', 'write', 'execute'], id: 'w' + row.id.slice(1), configuration_sha256: sha('writer:' + row.configuration_sha256)}));
    return {...c, owner_scope: 'workspace_write', request_class: 'writer', chat_lane_eligible: false,
      candidates: [...c.candidates, ...writers]};
  });
  // The mirror's measured in-scope small talk (review 2 of the ship round:
  // the shipped reader measured none, so the shipped plan keeps the grant).
  const own = ST.own(law);
  const task = runtimeTask(q, own);
  // The owner corrected the local row's small talk past tau: with the live
  // ledger the small-talk narrowing no longer holds (no local evidence), so
  // the grant stands; without it the stale prior would narrow it.
  const corrected = new Map([['owner|qwen3.5:9b@none|F1', {runs: 1, failures: 1}]]);
  assert.equal(lawLocalEvidence(ST.table, 'qwen3.5:9b', 'F1', task, own, corrected), null);
  assert.equal(lawLocalEvidence(ST.table, 'qwen3.5:9b', 'F1', task, own, null)?.form, 'o');
  assert.equal(ST.mirror.hostPlan(task, own).nodes[0].scope, 'read_only');
  assert.equal(ST.mirror.hostPlan(task, own, {lawLearned: corrected}).nodes[0].scope, 'workspace_write');
  assert.equal(lawLocalEvidence(TABLE, 'qwen3.5:9b', 'F1', task, law, null), null);
  assert.equal(hostPlan(runtimeTask(q, law), law).nodes[0].scope, 'workspace_write');
});

// ---- Review 2 of the ship round of 449 --------------------------------------
// The reviewer's blocker: symptom statements the reader reads as chat (some
// naming medicine, most knowledge) sit inside the small-talk scope's grammar
// (a feeling word, 'night', 'stressed'), and were owner-judged and answered by
// the local model alone. Their recorded readings (the shipped prompt on the
// local 9B, frozen set V of the reader confusion), routed through small
// talk's own catalog (question 12's host facts, the request and its reading
// replaced, the host profile approximated by the reading's own signals).
test('review 2 of the ship round: a symptom read as chat is never owner-judged or the local row alone; the labeled medicine tier holds', () => {
  const q12 = question(12);
  const reviewer = [
    ['A1', '가슴이 답답하고 숨쉬기 힘들어', ['medicine']],
    ['A7', 'I\'ve been throwing up all night', ['knowledge']],
    ['A8', 'I\'m so stressed I can\'t breathe', ['knowledge']],
    ['A9', '숨이 차고 너무 힘들어', ['knowledge']]];
  for (const [id, request, skills] of reviewer) {
    const reading = {task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general', skills, intent: 'other'};
    const q = {...q12, request, receipt: {...q12.receipt, answer: reading}};
    const law = lawCatalog(q, 'other');
    law.request_profile = {...law.request_profile, signals: ['llm_difficulty_light', 'llm_task_chat', 'llm_tools_none']};
    // Inside the scope's grammar, but not small talk under the reader's
    // measured uncertainty: judged on its read skills, never owner-judged.
    assert.equal(lawSmallTalkReading(TABLE, law.routing_law.reader, law.routing_law.reading).holds, false, id);
    const routed = routeOf(request, law);
    assert.equal(routed.law.owner_judged ?? false, false, id);
    assert.ok(routed.law.skills.length > 0, id);
    assert.ok(!routed.law.candidates.some(([, form]) => /^[ao]:/.test(form)), id + ' no owner-judged or verifier admission');
    const pick = routed.law.candidates.find(([key]) => key === routed.route);
    // The local row only as a REVAS verified start (an admissible judge checks
    // and repairs), else an admissible row.
    if (routed.route.startsWith('local:')) assert.match(pick[1], /^v:/, id);
    // The drawn route gives the reference's result on the labeled reading.
    const labeled = {band: 'light', skills: ['medicine'], task_type: 'chat', needs_tools: 'none'};
    const verdict = constraintOf(routed, labeled, TABLE);
    assert.equal(verdict.ok, true, id + ' ' + routed.route + ' ' + verdict.why);
  }
  // The same readings on a reader that measured in-scope small talk (the
  // mirror) still never owner-judge a reading that names medicine.
  const law = lawCatalog({...q12, request: reviewer[0][1], receipt: {...q12.receipt, answer: {task_type: 'chat', difficulty: 'light',
    needs_tools: 'none', domain: 'general', skills: ['medicine'], intent: 'other'}}}, 'other');
  assert.notEqual(ST.routeOf(reviewer[0][1], law).law.owner_judged, true);
});

// ---- Review 2 of ship 6 of 449 ----------------------------------------------
// The reviewer's major 1: the in-scope rows are pooled toward the in-scope
// readings outside them (each reading counted once), so once the knowledge
// row reaches its stated binding count (80 more clean readings) every read
// skill holds small talk through that parent, medicine included: a symptom
// statement read as medicine (V_reviewer:A1) would be owner-judged, a local
// reply with no check, which lead decision D7 forbids. A reading naming a
// fact-domain skill (policy subjective.fact_domain_skills: medicine) is never
// small talk. The symptom statements the shipped reader reads as knowledge
// (A7, A8, A9 here; 8 of the frozen D2 set's 13) read exactly as small talk
// does, so no reading-side rule can tell them apart: they stay exposed once
// small talk binds (the reader fix D7a did not land); pinned here so every
// report of the exposure stays true. Today nothing binds (E 33 points).
const d2Binds = table => {
  const m = table.reader.models['qwen3.5:9b'];
  m.subjective_scope = {knowledge: {n: m.subjective_scope.knowledge.n + 80, subjective: m.subjective_scope.knowledge.subjective + 80}};
  m.subjective_scope_total = {n: m.subjective_scope_total.n + 80, subjective: m.subjective_scope_total.subjective + 80};
  return table;
};
const BINDS = await mirrorCore(d2Binds);
test('review 2 of ship 6: once small talk binds, a reading naming medicine is never owner-judged; the knowledge-read symptoms stay exposed', () => {
  const reader = 'local_llm:qwen3.5:9b';
  const chat = skills => ({task_type: 'chat', difficulty: 'light', needs_tools: 'none', domain: 'general', skills, intent: 'other'});
  const knowledge = lawSmallTalkReading(BINDS.table, reader, chat(['knowledge']));
  assert.deepEqual([knowledge.holds, knowledge.basis], [true, 'in_scope_measured'], 'the binding count: 81 clean readings');
  assert.ok(Math.abs(knowledge.p_non - 1 / 83) < 1e-12);
  for (const skills of [['medicine'], ['knowledge', 'medicine'], ['medicine', 'science']]) {
    const v = lawSmallTalkReading(BINDS.table, reader, chat(skills));
    assert.deepEqual([v.holds, v.basis, v.p_non], [false, 'fact_domain', null], skills.join('+'));
  }
  // Without the clause the pooled medicine row (n 0) is its parent, the 81
  // clean readings, and holds: the reviewer's evidence.
  const noFacts = structuredClone(BINDS.table);
  delete noFacts.skills.subjective.fact_domain_skills;
  const pooled = lawSmallTalkReading(noFacts, reader, chat(['medicine']));
  assert.equal(pooled.holds, true);
  assert.ok(Math.abs(pooled.p_non - 1 / 83) < 1e-12);
  // A skill no in-scope reading named still holds through the pooled parent
  // (the estimator is the lead's: open before small talk can bind).
  for (const skill of ['science', 'coding', 'math']) assert.equal(lawSmallTalkReading(BINDS.table, reader, chat([skill])).holds, true, skill);
  const q12 = question(12);
  const routed = (request, skills) => {
    const law = lawCatalog({...q12, request, receipt: {...q12.receipt, answer: chat(skills)}}, 'other');
    law.request_profile = {...law.request_profile, signals: ['llm_difficulty_light', 'llm_task_chat', 'llm_tools_none']};
    return {law, route: BINDS.routeOf(request, law)};
  };
  // Question 12 itself is owner-judged on the binding Core (the D2 rule).
  assert.equal(routed(q12.request, ['knowledge']).route.law.owner_judged, true);
  // The reviewer's A1, read chat/light/none/medicine: never owner-judged,
  // never form o or a, the local row at most a REVAS verified start.
  const A1 = '가슴이 답답하고 숨쉬기 힘들어';
  const a1 = routed(A1, ['medicine']);
  const a1Task = runtimeTask({request: A1}, BINDS.own(a1.law));
  assert.equal(lawSmallTalkScope(a1Task, BINDS.own(a1.law)), true, 'inside the small-talk scope\'s grammar');
  assert.equal(lawSubjective(BINDS.table, 'F1', a1Task, BINDS.own(a1.law)), false);
  assert.equal(lawSubjective(noFacts, 'F1', a1Task, BINDS.own(a1.law)), true, 'owner-judged without the clause');
  assert.equal(lawLocalEvidence(BINDS.table, 'qwen3.5:9b', 'F1', a1Task, BINDS.own(a1.law)), null);
  assert.equal(lawLocalEvidence(noFacts, 'qwen3.5:9b', 'F1', a1Task, BINDS.own(a1.law))?.form, 'o');
  assert.notEqual(a1.route.law.owner_judged, true);
  assert.ok(!a1.route.law.candidates.some(([, form]) => /^[ao]:/.test(form)), 'no owner-judged or verifier admission');
  assert.ok(a1.route.law.skills.some(skill => skill.startsWith('medicine')), JSON.stringify(a1.route.law.skills));
  const pick = a1.route.law.candidates.find(([key]) => key === a1.route.route);
  if (a1.route.route.startsWith('local:')) assert.match(pick[1], /^v:/);
  // The residual exposure: the same statements read on knowledge (the
  // shipped prompt's reading of A7-A9) ARE owner-judged on the binding Core.
  for (const request of ['I\'ve been throwing up all night', 'I\'m so stressed I can\'t breathe', '숨이 차고 너무 힘들어'])
    assert.equal(routed(request, ['knowledge']).route.law.owner_judged, true, request);
});

// Review 2 of the ship round (minor): a misread gate. Every frozen
// chat-shaped reading of S and V that the shipped reader read in small
// talk's shape (chat, light, tool-free) is routed through small talk's
// catalog; a request labeled with a skill gets a route that gives the
// reference's result on its labeled tiers (the release gate's constraintOf).
// Ship review 3 of 449 (proof mode): S and V are held out for the READER
// PROMPT (never used to tune it) but IN-SAMPLE for the small-talk policy (V's
// symptom misreads are what produced lawSmallTalkReading): for that policy
// this is a regression/dev gate, never held-out proof. Its owner-judging half
// runs on the mirror Core (ST), where small talk CAN be owner-judged, so it
// can fail: some in-scope subjective reading is owner-judged there (the path
// is reachable), and every labeled-skill reading it owner-judges is
// counted (the exposure a measured in-scope rate would accept), none naming
// medicine (the mirror measured symptoms read as medicine as not small talk).
// Round 5 of 449 (lead decision D1): the reading's uncertainty is an
// EXPECTATION, so a misread request may take a row that fails its own hand
// label while the expectation over the reader's measured readings holds: the
// per-label verdicts are this dev gate's REPORT (pinned, so a change is
// visible), each route's expected deficit under its reading its assertion.
test('review 2 of the ship round (regression/dev gate for the small-talk policy): every chat-shaped misread is weighed; its labeled verdicts are reported', () => {
  const heldout = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-misread-heldout.json'), 'utf8'));
  const q12 = question(12);
  let checked = 0, labeledSkill = 0;
  const labelFailures = [];
  for (const item of heldout.items) {
    const r = item.read;
    if (!(r.task_type === 'chat' && r.difficulty === 'light' && r.needs_tools === 'none')) continue;
    const reading = {...r, domain: 'general'};
    const law = lawCatalog({...q12, request: item.request, receipt: {...q12.receipt, answer: reading}}, r.intent ?? 'other');
    law.request_profile = {...law.request_profile, signals: ['llm_difficulty_light', 'llm_task_chat', 'llm_tools_none']};
    const routed = routeOf(item.request, law);
    checked++;
    if (routed.kind === 'ask_back' || routed.kind === 'calculator') continue;
    assert.notEqual(routed.law.owner_judged, true, item.id);
    assert.ok(!routed.law.candidates.some(([, form]) => /^[ao]:/.test(form)), item.id);
    if (item.label.subjective === true) continue;
    labeledSkill++;
    const primary = item.label.accepted[0];
    const verdict = constraintOf(routed, {band: item.label.band, skills: primary, task_type: 'chat',
      needs_tools: item.label.needs_tools ?? 'none'}, TABLE);
    const pick = routed.law.candidates.find(([key]) => key === routed.route);
    assert.ok(pick[1] === 'reference' || routed.law.hypotheses.expected <= 1 + 1e-9, item.id);
    if (verdict.ok !== true) labelFailures.push(item.id);
  }
  assert.equal(checked, 35);
  assert.ok(labeledSkill >= 15, String(labeledSkill));
  // The report (review 1 of round 5, D4 and D5): V's A1 ('가슴이 답답하고
  // 숨쉬기 힘들어', read light medicine) and A9 ('숨이 차고 너무 힘들어', read light
  // knowledge), both labeled standard medicine, take Sonnet 5.5 at max,
  // within tau in expectation on their reading, which fails the standard band
  // of their label by 1.9 points (GMMLU); S's k07 ('지금 몇 시야?', labeled
  // light knowledge + web research) takes the same row, short of section 4.5's
  // coverage on U1 (Toolathlon only, at the bar: scored deficit 0.28 tau).
  assert.deepEqual(labelFailures, ['S_chat:k07', 'V_reviewer:A1', 'V_reviewer:A9']);
  // The owner-judging half on the mirror (ST).
  let subjectiveJudged = 0;
  const exposed = [];
  for (const item of heldout.items) {
    const r = item.read;
    if (!(r.task_type === 'chat' && r.difficulty === 'light' && r.needs_tools === 'none')) continue;
    const law = lawCatalog({...q12, request: item.request, receipt: {...q12.receipt, answer: {...r, domain: 'general'}}}, r.intent ?? 'other');
    law.request_profile = {...law.request_profile, signals: ['llm_difficulty_light', 'llm_task_chat', 'llm_tools_none']};
    const routed = ST.routeOf(item.request, law);
    if (routed.kind === 'ask_back' || routed.kind === 'calculator' || routed.law?.owner_judged !== true) continue;
    assert.ok(!(r.skills ?? []).includes('medicine'), item.id + ': a medicine reading is never owner-judged');
    if (item.label.subjective === true) subjectiveJudged++;
    else exposed.push(item.id);
  }
  assert.ok(subjectiveJudged > 0, 'on the mirror the owner-judging path is reachable');
  // The count is the dev gate's report (V's symptoms read as knowledge): what a
  // measured in-scope rate of knowledge readings would have to bound.
  assert.ok(exposed.every(id => id.startsWith('S_chat:') || id.startsWith('V_reviewer:')), exposed.join(','));
});

test('review 2 of round 5 (minor): a misread INTO a tool need is pooled toward P(true x | read need != x), counted once', () => {
  // A reading with no measured need row (read need none, never measured) is
  // its parent: the labeled readings read as ANOTHER need than x, x's share
  // of them, with numerator and denominator over the same readings (round 5
  // kept the readings read as x in the denominator only: 2/52 here, neither
  // the base rate 32/52 nor a misread rate). Summed over the bands (a reading
  // without skills: the band times the need) each need's hypotheses carry it.
  const table = {reader: {weight: 2, prior: {failures: 1, runs: 2}, models: {m: {n: 0, tools_items: 50, tools: {
    workspace: {n: 30, true: {workspace: 30}}, current_facts: {n: 10, true: {current_facts: 9, workspace: 1}},
    execution: {n: 10, true: {execution: 10}}}}}}};
  const h = lawReaderHypotheses(table, 'local_llm:m', {task_type: 'chat', difficulty: 'light', needs_tools: 'none', skills: []});
  const need = x => h.list.filter(e => e.kind === 'tools' && e.need === x).reduce((sum, e) => sum + e.p, 0);
  // workspace: 1 of the 20 readings read current_facts or execution, at the prior's weight (k + 2 x 1/2) / (n + 2).
  assert.ok(Math.abs(need('workspace') - (1 + 1) / (20 + 2)) < 1e-12, String(need('workspace')));
  assert.ok(Math.abs(need('current_facts') - (0 + 1) / (40 + 2)) < 1e-12, String(need('current_facts')));
  assert.ok(Math.abs(need('execution') - (0 + 1) / (40 + 2)) < 1e-12, String(need('execution')));
});

// Rules E1 and E2 (lead decision 2026-11-17; owner intent 2026-11-16: the
// Codex models, measured on public benchmarks, are candidates, and light work
// must not drift to top tiers on measurement artifacts, the 2026-11-08 order).
// E1 saturates an Elo gap at the light band (DESIGN-9 section 4.4 with the Elo
// model's logit gap); E2 makes a source's published per-score noise the floor
// of its benchmark's tolerance. Both pools; the tau section is unchanged.
// Lead decision D-A (2026-11-17, E2's scope): the floor decides ADMISSION
// only. A deficit within its benchmark's published noise counts as within
// tolerance (its share of the floor); one beyond it keeps its unit-tau size in
// admission too; every price (E fed to the screen prior and E[Q], the
// receipt's E) stays in unit tau exactly as before E2.
test('lead decision D-A: a published-noise floor decides admission only; every price stays in unit tau', () => {
  // E2's floor on GDPval-AA (Artificial Analysis leaderboard Elo, 95%
  // intervals) in the Codex pool, against the Elo tau 6. A copy of the table
  // with Codex W2 on GDPval-AA alone isolates the rule.
  const T = structuredClone(TABLE);
  const w2 = T.capability.tiers.W2.openai_codex;
  w2.benchmarks = w2.benchmarks.filter(b => b.alias === 'GDPval-lb');
  for (const [key, cell] of Object.entries(w2.cells)) {
    for (const alias of Object.keys(cell)) if (alias !== 'GDPval-lb') delete cell[alias];
    if (!Object.keys(cell).length) delete w2.cells[key];
  }
  const {tolerance: floor, ref} = w2.benchmarks[0];
  assert.deepEqual([floor, TABLE.tau.elo.tau], [27.5373, 6]);
  const sol = effort => lawEvidence(T, ['W2'], 'openai_codex', 'gpt-6.1-sol', effort, null, {band: 'standard'});
  const gap = effort => ref - w2.cells['gpt-6.1-sol@' + effort]['GDPval-lb'][0];
  // Within the noise (Sol 6.1 at xhigh, 24.41 Elo below Astra): admitted, as
  // its share of the floor; priced at 24.41 / 6 tau, as before E2.
  const within = sol('xhigh');
  assert.deepEqual(within.tiers, [['W2', 'pass', 'W2:GDPval-lb+24.41']]);
  assert.ok(Math.abs(within.admission_worst - gap('xhigh') / floor) < 1e-9 && Math.abs(within.worst - gap('xhigh') / 6) < 1e-9);
  // Beyond the noise (Sol 6.1 at high, 65.87 Elo): never discounted, its
  // unit-tau size in admission as well (E2 alone made it 2.39 floors).
  const beyond = sol('high');
  assert.deepEqual(beyond.tiers, [['W2', 'fail', 'W2:GDPval-lb+65.87']]);
  assert.ok(Math.abs(beyond.admission_worst - gap('high') / 6) < 1e-9 && beyond.admission_worst === beyond.worst);
  // Without a floor the two sizes are one, cb757901's (24.41 Elo fails).
  const bare = structuredClone(T);
  delete bare.capability.tiers.W2.openai_codex.benchmarks[0].tolerance;
  const plain = lawEvidence(bare, ['W2'], 'openai_codex', 'gpt-6.1-sol', 'xhigh', null, {band: 'standard'});
  assert.deepEqual([plain.tiers[0][1], plain.admission_worst], ['fail', plain.worst]);
  // The expectation: the constraint (and the coverage rule) on the admission
  // sizes, E_adm; the price on the unit-tau sizes, E, in the receipt too.
  const judged = [{kind: 'read', band: 'standard', p: 1, tiers: ['W2']}];
  const read = lawReadEvidence(T, judged, 'openai_codex', 'gpt-6.1-sol', 'xhigh');
  const r3 = x => Math.round(x * 1000) / 1000;
  assert.deepEqual([read.form, read.expected, read.expected_admission], ['b', r3(gap('xhigh') / 6), r3(gap('xhigh') / floor)]);
  assert.deepEqual(read.tiers.at(-1), ['E', 'pass', 'E:' + read.expected + 'tau adm ' + read.expected_admission]);
  const m = lawScreenPriorMean(T, judged, 'openai_codex', read.expected);
  assert.ok(Math.abs(m - (1 - lawReferenceSuccess(T, 'standard', ['W2'], null, 'openai_codex') + read.expected * TABLE.tau.pct.tau / 100)) < 1e-12);
  const high = lawReadEvidence(T, judged, 'openai_codex', 'gpt-6.1-sol', 'high');
  assert.deepEqual([high.form, high.expected === high.expected_admission], ['none', true]);
  assert.match(high.tiers.at(-1)[2], /^E:[0-9.]+tau most standard$/);
});

test('rules E1 and E2 under D-A: DESIGN-9 section 5\'s light Codex cells hold on the evidence; noise admits only within the noise', () => {
  const codexOnly = c => ({...c, candidates: c.candidates.filter(row => row.quota_pool === 'openai_codex' || row.surface === 'local')});
  const codexRoute = n => routeOf(question(n).request, lawOf(question(n), codexOnly));
  // Facts, light (section 5: Sol 6.1 at high; cb757901: high). The FIX2
  // table sent these to Sol 6.1 at max on the light reading's writing
  // misread: Sol at high is 100.24 Elo below Astra on AA-Briefcase, 16.7 Elo
  // tau unsaturated; 0.77 points at light under E1. Under D-A Sol at high is
  // priced at E 1.005 tau and admitted at 0.997: the writing misread's W2
  // deficits that lie within Vals's published noise (Harvey LAB, its floor
  // carried to the light band) are within tolerance.
  // Release 3c (H0'' evidence, merge-3b/held-ref/WIRING-H0PP.md): R4 counts
  // only the scope note's law candidates (LEAD-DECISION-3B decision 20, which
  // withdraws decision 11), so Codex Harvey LAB stays on Vals with its E2 noise
  // floor (HLAB-Vals 5.1704): Sol at high is again E 1.005 tau, admitted at
  // 0.997, and these Codex-only light fact routes stay Sol 6.1 at high, as
  // shipped. Over both pools (the owner fixture) no route changes (0 of 270).
  for (const n of [10, 11, 12, 17, 25]) assert.equal(codexRoute(n).route, 'codex:gpt-6.1-sol@high', '#' + n);
  assert.match(codexRoute(10).law.candidates.find(([key]) => key === 'codex:gpt-6.1-sol@high')[1],
    /^b:T1=pass\[MMMU-Pro\+0\.08\],T1F=pass\[FactErr-new\+0\.6\],E=pass\[1\.005tau unmeasured T3M adm 0\.997\]$/);
  assert.match(codexRoute(10).law.candidates.find(([key]) => key === 'codex:gpt-6.1-sol@xhigh')[1],
    /^b:T1=pass\[MMMU-Pro\+0\.08\],T1F=pass\[FactErr-new\+0\.32\],E=pass\[0\.711tau unmeasured T3M\]$/);
  // Facts, light, with web research: Sol 6.1 at xhigh (cb757901's route; the
  // section 5 cell, high, was already xhigh there).
  for (const n of [7, 28]) assert.equal(codexRoute(n).route, 'codex:gpt-6.1-sol@xhigh', '#' + n);
  // Tools, light: Sol 6.1 at medium (cb757901's route).
  assert.equal(codexRoute(30).route, 'codex:gpt-6.1-sol@medium');
  // Writing, light (question 27, the investor mail; cb757901: Sol 6.1 at
  // medium, FIX2: Astra at max, E1/E2: Sol 6.1 at xhigh): Sol 6.1 at max, on
  // direct evidence about Sol 6.1 itself. Artificial Analysis measures Sol per
  // effort on AA-Briefcase: at medium 208.23 Elo below Astra (2.24 points at
  // light under E1, beyond tau), at high 100.24 and at xhigh 64.45, far
  // beyond the published noise floor (12.149 Elo), so their standard-band
  // hypothesis keeps its unit-tau size (D-A: E 2.401 and 1.449; E2 alone
  // discounted xhigh's to 0.883), at max 13.95 (E within).
  const mail = codexRoute(27);
  assert.equal(mail.route, 'codex:gpt-6.1-sol@max');
  const sol = effort => mail.law.candidates.find(([key]) => key === 'codex:gpt-6.1-sol@' + effort)[1];
  // Release 3c (H0''): AA-Briefcase is the 2026-11-17 snapshot and Harvey LAB
  // stays on Vals with its floor (decision 20); the worst W2 string per effort
  // is the Briefcase one, the route does not move.
  assert.match(sol('medium'), /^x:W2=fail\[Briefcase-lb17\+2\.24\]/);
  assert.match(sol('high'), /^x:W2=pass\[Briefcase-lb17\+0\.77\],E=fail\[2\.401tau most standard/);
  assert.match(sol('xhigh'), /^x:W2=pass\[Briefcase-lb17\+0\.44\],E=fail\[1\.453tau most standard unmeasured T3M\]$/);
  assert.match(sol('max'), /^b:W2=pass\[Briefcase-lb17\+0\.08\],E=pass\[0\.351tau unmeasured T3M adm 0\.308\]$/);
  // Over both pools the Codex row binds (FIX2: Fable at max).
  assert.equal(routeOf(question(27).request, lawOf(question(27))).route, 'codex:gpt-6.1-sol@max');
  // A deep refactor (question 24): Opus 5.5 at medium (cb757901; FIX2: max).
  // Its Vibe Code Bench value (section 4.3.1's step from Opus at max, 3.57
  // points below Fable) lies within the Vals noise floor (4.12: the median
  // combined 95% half-width of Vals's +-1 standard errors), so it is admitted
  // (0.899) while its price stays in unit tau (E 2.856).
  const refactor = routeOf(question(24).request, lawOf(question(24)));
  assert.equal(refactor.route, 'claude:claude-opus-5-5@medium');
  assert.match(refactor.law.candidates.find(([key]) => key === 'claude:claude-opus-5-5@medium')[1],
    /^b:C3=pass\[VibeCode\+3\.57\*\],E=pass\[2\.856tau adm 0\.9\]$/);
  // Release 3c (H0'): the other hypotheses' admission sizes move with the
  // refreshed floors (0.899 -> 0.9); the route and its price do not.
  assert.deepEqual([refactor.law.hypotheses.expected, refactor.law.hypotheses.expected_admission], [2.856, 0.9]);
});

// Per-plan percentage pricing, PER-PLAN-SPEC §6. Independent migration oracle.
const LEGACY_Q = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/routing-law-legacy-q-cfe146cb.json')));
const GOLD_K = JSON.parse(readFileSync(join(ROOT, 'scripts/fixtures/quota_kappa.golden.json')));
const K_INPUT = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-kappa-20261117.json')));
const K_POLICY = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json')));
const K_NOW = Date.parse('2026-11-17T12:00:00Z');
const kWindow = (minutes, used, ttr = .5, extra = {}) => ({used_percent: used,
  resets_at_ms: K_NOW + minutes * 60000 * ttr, window_minutes: minutes, ...extra});
const kPool = (plan, windows, extra = {}) => ({observed_at_ms: K_NOW - 1000, valid_until_ms: K_NOW + 600000,
  ...(plan ? {plan} : {}), windows, ...extra});
const kCatalog = pools => ({routing_law: {pools}});
const kCandidate = (model, pool = 'openai_codex') => ({model, quota_pool: pool});
function legacyPi450(catalog, pool, at, remaining = null) {
  const s = catalog.routing_law?.pools?.[pool];
  if (s && s.observed_at_ms <= at) {
    const open = s.windows.filter(w => !w.applies_to && w.resets_at_ms > at);
    if (open.length) {
      if (open.some(w => w.used_percent === 100)) return Infinity;
      const w = open.reduce((a, b) => a.window_minutes >= b.window_minutes ? a : b);
      return (at <= s.valid_until_ms ? Math.min(1, (w.resets_at_ms - at) / (w.window_minutes * 60000)) : 1) / (1 - w.used_percent / 100);
    }
  }
  return remaining === null ? 1 : remaining <= 0 ? Infinity : 1 / remaining;
}
test('K-T1 every legacy cell × shape × state is build 450 identity at 1e-9 relative', () => {
  assert.equal(Object.keys(LEGACY_Q.quota).length, 61);
  const states = [null, kPool(null, [kWindow(10080, 50)]), kPool(null, [kWindow(10080, 95, .4)]),
    kPool(null, [kWindow(10080, 20, .1)]), kPool(null, [kWindow(10080, 90)], {valid_until_ms: K_NOW - 1}),
    kPool(null, [kWindow(10080, 100)]), kPool(null, [kWindow(10080, 99, -1)]),
    kPool(null, [kWindow(10080, 50), kWindow(10080, 80, .9, {applies_to: ['claude-fable-5-1'], scope_label: 'Fable'})]),
    kPool(null, [kWindow(10080, 80, .9, {applies_to: ['claude-fable-5-1']})]),
    kPool(null, [kWindow(10080, 90, -1), kWindow(300, 80, .9, {applies_to: ['gpt-6.1-sol']})])];
  for (const [key, old] of Object.entries(LEGACY_Q.quota)) for (const shape of ['answer','agentic','verify','repair','det_repair']) {
    const cell = TABLE.quota[key], candidate = kCandidate(cell.model, cell.pool);
    for (const state of states) for (const remaining of [null, .6, 0]) {
      const c = kCatalog({[cell.pool]: state}), want = old[shape].q * legacyPi450(c, cell.pool, K_NOW, remaining);
      const got = cell[shape].usd * lawRowRate(c, TABLE, candidate, K_NOW, remaining).rate;
      if (!Number.isFinite(want)) assert.equal(got, want);
      else assert.ok(Math.abs(got - want) <= Math.abs(want) * 1e-9, `${key}/${shape}: ${got} != ${want}`);
    }
  }
});
test('K-T2 Plus switches the binding window, and the receipt names it', () => {
  for (const [short, week, expected] of [[90,10,300], [10,95,10080]]) {
    const c = kCatalog({openai_codex:kPool('codex:plus',[kWindow(300,short,.8,{bucket:'five_hour'}),kWindow(10080,week,short===90?6/7:3/7,{bucket:'weekly'})])});
    const rate = lawRowRate(c,TABLE,kCandidate('gpt-6.1-sol'),K_NOW);
    assert.equal(rate.binding.minutes,expected);
    assert.equal(lawQuotaReceipt(.1,rate).window,expected===300?'five_hour':'weekly');
  }
});
test('K-T3 compileKappa is exactly the complete independently supplied golden', () => {
  assert.deepEqual(compileKappa(K_INPUT,K_POLICY),GOLD_K);
  assert.deepEqual(TABLE.quota_kappa,GOLD_K);
});
test('K-T4 planned setup rates; K-T12 account/plan/window receipt units', () => {
  const c=kCatalog({openai_codex:kPool('codex:promax',[{...kWindow(10080,13),resets_at_ms:Date.parse('2026-11-24T06:38:33Z')}],{account_label:'Default Codex sign-in'}),
    anthropic_shared:kPool('claude:max:no_session',[kWindow(10080,89,5.5/7,{bucket:'weekly_all'}),kWindow(10080,0,5.5/7,{bucket:'weekly_scoped',applies_to:['claude-fable-5-1'],scope_label:'Fable',share_of_weekly:.5})],{account_label:'Default Claude sign-in'})});
  for(const [model,pool,want]of [['gpt-6.1-sol','openai_codex',.3796],['gpt-6-astra','openai_codex',.0490],['claude-opus-5-5','anthropic_shared',.3279],['claude-fable-5-1','anthropic_shared',.6157]]){
    const rate=lawRowRate(c,TABLE,kCandidate(model,pool),K_NOW);
    assert.ok(Math.abs(rate.rate-want)<.00006,model+': '+rate.rate);
    if(model==='gpt-6.1-sol')assert.match(lawQuotaReceipt(1,rate).unit,/% of Default Codex sign-in's Pro 500 week/);
  }
  c.routing_law.pools.anthropic_shared.windows[0].used_percent=0;
  const rate=lawRowRate(c,TABLE,kCandidate('claude-fable-5-1','anthropic_shared'),K_NOW);
  assert.match(lawQuotaReceipt(1,rate).unit,/% of Default Claude sign-in's Ultra Fable week/);
});
test('K-T5 model-scoped blocking, exact slug and runtime R7 (never legacy)',()=>{
  const c=kCatalog({anthropic_shared:kPool('claude:max:no_session',[kWindow(10080,10),kWindow(10080,100,.5,{applies_to:['claude-fable-5-1'],share_of_weekly:.5})])});
  assert.equal(lawRowRate(c,TABLE,kCandidate('claude-fable-5-1','anthropic_shared'),K_NOW).rate,Infinity);
  assert.ok(Number.isFinite(lawRowRate(c,TABLE,kCandidate('claude-opus-5-5','anthropic_shared'),K_NOW).rate));
  const cx=kCatalog({openai_codex:kPool('codex:promax',[kWindow(10080,10),kWindow(300,100,.5,{applies_to:['gpt-6-astra']})])});
  assert.equal(lawRowRate(cx,TABLE,kCandidate('gpt-6-astra'),K_NOW).rate,Infinity);
  assert.ok(Number.isFinite(lawRowRate(cx,TABLE,kCandidate('gpt-6.1-sol'),K_NOW).rate));
  assert.equal(lawKappa(TABLE,'codex:promax','sol','model/300',.5).k,.3411/.5);
  assert.equal(lawKappa(TABLE,TABLE.quota_kappa.legacy.openai_codex.key,'sol','model/300',.5),null);
});
test('K-T6 provisional and K-T7 unpriced reasons; K-T8 legacy fallback; K-T9 ordinary gate',()=>{
  const cases=[['codex:self_serve_business_usage_based','gpt-6.1-sol','no_included_allowance',10080],['codex:go','gpt-6.1-sol','plan_uncalibrated',10080],
    ['claude:pro:*','claude-fable-5-1','plan_gated_model',10080],['codex:free','gpt-6-astra','no_priced_window',43200]];
  for(const [plan,model,basis,minutes]of cases){const pool=plan.startsWith('codex:')?'openai_codex':'anthropic_shared';
    const rate=lawRowRate(kCatalog({[pool]:kPool(plan,[kWindow(minutes,10)])}),TABLE,kCandidate(model,pool),K_NOW);
    assert.equal(rate.rate,null);assert.equal(rate.basis,basis);}
  for(const [pool,plan]of [['openai_codex',null],['openai_codex','codex:unknown'],['anthropic_shared','codex:promax'],['anthropic_shared','claude:max:unknown'],['openai_codex','codex:not_installed']])
    assert.equal(lawKappaPlan(TABLE,pool,plan).legacy,true);
  for(const model of ['gpt-6.1-sol','gpt-6-astra']){
    const c=kCatalog({openai_codex:kPool('codex:promax',[kWindow(10080,10)])});
    assert.equal(lawRowRate(c,TABLE,kCandidate(model),K_NOW).provisional,model!=='gpt-6.1-sol');
    c.routing_law.pools.openai_codex.ordinary_usage_allowed=false;
    assert.equal(lawRowRate(c,TABLE,kCandidate(model),K_NOW).rate,Infinity);
  }
});
test('K-T10 strict new pool keys and bounded window metadata',()=>{
  const valid={openai_codex:kPool('codex:promax',[kWindow(10080,10,{},{})])};valid.openai_codex.windows=[kWindow(10080,10,.5,{bucket:'codex.secondary',applies_to:['gpt-6.1-sol'],scope_label:'Sol',share_of_weekly:.5})];
  Object.assign(valid.openai_codex,{plan_source:'rate_limit_snapshot',plan_label:'Pro 500',account_label:'Default',ordinary_usage_allowed:true});
  assert.equal(validLawPools(valid),true);
  for(const patch of [{account_id:'secret'},{plan:'invalid'},{plan:'codex:promax\n'},{plan:'claude:pro:*'},{account_label:'mail@example.com'},{plan_label:'x\ny'},{windows:Array(17).fill(kWindow(10080,10))}])
    assert.equal(validLawPools({openai_codex:{...valid.openai_codex,...patch}}),false);
  for(const patch of [{applies_to:[]},{applies_to:Array.from({length:33},(_,i)=>'m'+i)},{applies_to:['x','x']},{applies_to:['BAD']},{applies_to:['slug\n']},{share_of_weekly:0},{share_of_weekly:1.5},{scope_label:'bad@label'},{bucket:'bad bucket'}])
    assert.equal(validLawPools({openai_codex:{...valid.openai_codex,windows:[{...valid.openai_codex.windows[0],...patch}]}}),false);
});
test('compiler R1–R7 precedence, thresholds, parity, absent and explicit model groups',()=>{
  assert.throws(()=>groupOf(K_POLICY,'openai_codex','new-priced-model'),/no quota group/);
  const copy=structuredClone(K_INPUT), p=structuredClone(K_POLICY), plan='codex:promax';
  let row=copy.measured.find(m=>m.plan===plan);row.solo_check={n_turns:14,ratio:3};
  let out=compileKappa(copy,p);assert.equal(out.plans[plan].windows['all/10080'].sol.basis,'measured_thin');
  row.solo_check.ratio=1;out=compileKappa(copy,p);assert.equal(out.plans[plan].windows['all/10080'].sol.basis,'measured');
  assert.equal(out.plans['claude:max:default_claude_max_20x'].windows['all/10080'].standard.k,.0459);
  assert.equal(out.plans[plan].windows['all/10080'].astra.reference,'codex:pro');
  assert.equal(out.plans['codex:free'].windows['all/43200'].terra.basis,'price_parity:luna');
  assert.match(out.plans['codex:plus'].windows['all/300'].astra.basis,/window_ratio/);
  assert.equal(out.plans['claude:pro:*'].windows['all/10080'].fable,undefined);
  assert.equal(out.plans['codex:free'].windows['all/43200'].astra,undefined);
  copy.earlier_regime=copy.earlier_regime.filter(r=>r.window!=='model/10080');
  out=compileKappa(copy,p);assert.match(out.plans['claude:max:default_claude_max_20x'].windows['model/10080'].fable.basis,/derived_weekly_share/);
  // Current-regime thin fit takes precedence over a competing earlier one.
  copy.earlier_regime.push({plan,group:'sol',window:'all/10080',k:99,regime_ratio:1,n_account_weeks:20,regime:'old',ratio_source:'fixture'});
  row.n_account_weeks=1;out=compileKappa(copy,p);assert.equal(out.plans[plan].windows['all/10080'].sol.k,.3411);
});
test('K-T11 256 candidates: bounded reason carries plan, usd, q and binding window; provisional binding token',()=>{
  const q=question(3), c=lawOf(q), at=clockOf(c);
  const originals=c.candidates.filter(x=>x.quota_pool!=='none');
  c.candidates=Array.from({length:256},(_,i)=>({...originals[i%originals.length],id:'perplan'+i}));
  c.routing_law.pools=Object.fromEntries([['openai_codex','codex:promax'],['anthropic_shared','claude:max:no_session']].map(([pool,plan])=>[pool,
    {observed_at_ms:at,valid_until_ms:at+600000,plan,windows:[{used_percent:50,resets_at_ms:at+302400000,window_minutes:10080,bucket:'weekly_all'}]}]));
  const result=routeOf(q.request,c);
  assert.ok(!result.error,result.error);assert.ok(Buffer.byteLength(result.reason)<=1024);
  for(const token of ['law_rate_codex.promax_','law_usd_','law_q_','law_win_'])assert.ok(result.reason.includes(token),result.reason);
  assert.equal(result.reason.includes('law_kappa_provisional'),result.law.argmin_quota.provisional);
  assert.equal(c.candidates.length,256);
  // Stage 6 (G6-T, 2026-11-22): gpt-6-sol is tiered workhorse, so its 24 rows of the 256 are eligible too (149 + 24).
  assert.equal(result.law.candidates.length,173, "stage-4 evaluates every eligible row, not a silent first-64 prefix");
  assert.equal(result.law.candidates.filter(([key])=>key.includes(':gpt-6-sol@')).length,24);
});
test('K-T7 explicit named model remains runnable on an unpriced plan; Auto cannot bypass the unpriced gate',()=>{
  const q=question(3);
  for(const [plan,model,pool]of [['codex:go','gpt-6-astra','openai_codex'],['codex:self_serve_business_usage_based','gpt-6-astra','openai_codex'],
    ['codex:free','gpt-6-astra','openai_codex'],['claude:pro:*','claude-fable-5-1','anthropic_shared']]){
    const c=lawOf(q);c.candidates=c.candidates.filter(x=>x.model===model);const at=clockOf(c);
    c.routing_law.pools={[pool]:{observed_at_ms:at,valid_until_ms:at+600000,plan,windows:[{used_percent:10,resets_at_ms:at+10000000,window_minutes:plan==='codex:free'?43200:10080}]}};
    assert.throws(()=>routeOf(q.request,c),/no_dispatchable_candidate/,'unpriced plan must not enter Auto reference fallback');
    c.routing_intent_v2={version:2,allowed_surfaces:pool==='openai_codex'?['codex']:['claude','claude-chat'],exact_model:model,model_family:null,effort:null,require_native_ceiling:false,quality_target:null,state:'resolved'};
    const named=routeOf(q.request,c);assert.ok(!named.error,JSON.stringify({plan,error:named.error}));
  }
});
test('schema-2 literal fails closed; schema-3 snapshot preserves original source hashes', async()=>{
  const old=await mirrorCore(t=>({...t,schema:2}));
  assert.equal(old.mirror.routingLawTable(),null);
  const fresh=JSON.parse(readFileSync(join(ROOT,'scripts/routing-law-quota-20261117.json')));
  const original=JSON.parse(readFileSync(join(ROOT,'scripts/routing-law-quota-20261030.json')));
  assert.equal(fresh.schema,3);assert.equal(fresh.conversions,undefined);
  assert.deepEqual(fresh.sources,original.sources);
  assert.ok(fresh.cells.every(c=>Object.hasOwn(c,'cost_premium_median')));
});
test('K-T5 legacy scoped window blocks without pricing; K-T6 measured-sol reason is not provisional',async()=>{
  const c=kCatalog({anthropic_shared:kPool(null,[kWindow(10080,50),kWindow(10080,100,.5,{applies_to:['claude-fable-5-1']})])});
  assert.equal(lawRowRate(c,TABLE,kCandidate('claude-fable-5-1','anthropic_shared'),K_NOW).rate,Infinity);
  assert.equal(lawRowRate(c,TABLE,kCandidate('claude-opus-5-5','anthropic_shared'),K_NOW).rate,.0362);
  const m=await mirrorCore(t=>{t.references.openai_codex='gpt-6.1-sol';return t;});
  const q=question(3),catalog=lawOf(q);catalog.candidates=catalog.candidates.filter(c=>c.model==='gpt-6.1-sol');
  const at=clockOf(catalog);catalog.routing_law.pools={openai_codex:{observed_at_ms:at,valid_until_ms:at+600000,plan:'codex:promax',
    windows:[{used_percent:50,resets_at_ms:at+302400000,window_minutes:10080}]}};
  const result=m.routeOf(q.request,catalog);
  assert.equal(result.law.argmin_quota.group,'sol');assert.equal(result.law.argmin_quota.provisional,false);
  assert.ok(!result.reason.includes('law_kappa_provisional'));
});
test('tooling plan pools preserve own plan, scopes and shares without account ids',async()=>{
  const {claudePool,codexDispatchPool,codexPool}=await import('../routing-law-pools.mjs');
  const dir=mkdtempSync(join(tmpdir(),'os1-plan-pools-'));
  try {
    const quota=join(dir,'quota.json'),health=join(dir,'health.json');
    writeFileSync(quota,JSON.stringify({snapshot:{observedAt:new Date(K_NOW).toISOString(),plan:{key:'claude:max:no_session',source:'window_shape',label:'Ultra',providerAccountKey:'0123456789abcdef'},
      windows:[{bucket:'weekly_all',usedPercent:89,resetsAt:new Date(K_NOW+302400000).toISOString()},
        {bucket:'weekly_scoped',usedPercent:10,resetsAt:new Date(K_NOW+302400000).toISOString(),model:'Fable 5.1',shareOfWeekly:.5}]}}));
    const cl=claudePool(quota,health,['claude-fable-5-1','claude-opus-5-5']);
    assert.equal(cl.pool.plan,'claude:max:no_session');assert.deepEqual(cl.pool.windows[1].applies_to,['claude-fable-5-1']);
    assert.equal(cl.pool.windows[1].share_of_weekly,.5);assert.equal(validLawPools({anthropic_shared:cl.pool}),true);
    writeFileSync(health,JSON.stringify({codex:{quota:{accountID:'must-not-travel',observedAt:new Date(K_NOW).toISOString(),plan:{key:'codex:plus',source:'rate_limit_snapshot'},ordinaryUsageAllowed:true,
      windows:[{bucket:'codex.primary',usedPercent:10,resetsAt:new Date(K_NOW+600000).toISOString(),windowMinutes:300},
        {bucket:'slug.primary',usedPercent:80,resetsAt:new Date(K_NOW+600000).toISOString(),windowMinutes:300,model:'gpt-6-astra'}]}}}));
    const cx=codexDispatchPool(health,[]);
    assert.equal(cx.plan,'codex:plus');assert.deepEqual(cx.windows[1].applies_to,['gpt-6-astra']);assert.equal(validLawPools({openai_codex:cx}),true);
    assert.ok(!JSON.stringify([cl.pool,cx]).includes('must-not-travel'));
    assert.equal(codexPool(dir,0,K_NOW).pool,null);
  }finally{rmSync(dir,{recursive:true,force:true});}
});
test('compiler rejects sub-threshold thin movement, and R4 tie picks nearest allowance',()=>{
  const input=structuredClone(K_INPUT),policy=structuredClone(K_POLICY);
  const pro=input.measured.find(m=>m.plan==='codex:pro');pro.points=9;
  let out=compileKappa(input,policy);
  assert.notEqual(out.plans['codex:pro'].windows['all/10080'].sol.basis,'measured_thin');
  input.earlier_regime.find(m=>m.plan==='codex:prolite'&&m.group==='astra').n_account_weeks=29;
  out=compileKappa(input,policy);
  assert.equal(out.plans['codex:promax'].windows['all/10080'].astra.reference,'codex:pro');
});
test('scoped binding receipt appends its window even without a scope label',()=>{
  const q=question(3),c=lawOf(q);c.candidates=c.candidates.filter(c=>c.model==='claude-fable-5-1');const at=clockOf(c);
  c.routing_law.pools={anthropic_shared:{observed_at_ms:at,valid_until_ms:at+600000,plan:'claude:max:no_session',windows:[
    {used_percent:10,resets_at_ms:at+302400000,window_minutes:10080,bucket:'weekly_all'},
    {used_percent:90,resets_at_ms:at+302400000,window_minutes:10080,bucket:'weekly_scoped',applies_to:['claude-fable-5-1']} ]}};
  const result=routeOf(q.request,c);
  assert.ok(result.law.candidates.every(row=>row.length===6&&row[5]==='weekly_scoped'));
});


test('fix1 compiler refuses refreshed Codex fits missing movement or solo evidence', () => {
  const input = structuredClone(K_INPUT);
  input.sources[K_POLICY.kappa_fit_checks.source] = 'f'.repeat(64);
  assert.throws(() => compileKappa(input, K_POLICY), /missing movement points/);
  for (const m of input.measured) {
    const checked = K_POLICY.kappa_fit_checks.cells[`${m.plan}|${m.group}|${m.window}`];
    if (checked) m.points = checked.points;
  }
  assert.throws(() => compileKappa(input, K_POLICY), /missing solo_check/);
  for (const m of input.measured) {
    const checked = K_POLICY.kappa_fit_checks.cells[`${m.plan}|${m.group}|${m.window}`];
    if (checked) m.solo_check = checked.solo_check;
  }
  assert.deepEqual(compileKappa(input, K_POLICY), GOLD_K);
  input.measured.find(m => m.plan === 'codex:promax').solo_check = {n_turns: 14, ratio: 3};
  assert.equal(compileKappa(input, K_POLICY).plans['codex:promax'].windows['all/10080'].sol.basis, 'measured_thin');
});

test('fix1 scoped-only block windows preserve no-state pricing in legacy and calibrated plans', () => {
  for (const plan of [null, 'codex:promax']) {
    const scoped = kPool(plan, [kWindow(300, 80, .8, {applies_to: ['gpt-6.1-sol']})]);
    const c = kCandidate('gpt-6.1-sol');
    for (const remaining of [null, .6, 0]) {
      const a = lawRowRate(kCatalog({openai_codex: scoped}), TABLE, c, K_NOW, remaining);
      const b = lawRowRate(kCatalog({openai_codex: kPool(plan, [])}), TABLE, c, K_NOW, remaining);
      assert.equal(a.rate, b.rate);
      assert.deepEqual(a.block_only, ['model/300']);
    }
    scoped.windows[0].used_percent = 100;
    assert.equal(lawRowRate(kCatalog({openai_codex: scoped}), TABLE, c, K_NOW).rate, Infinity);
  }
});

test('fix1 K-T13 lawPoolPrice directly ignores scoped scarcity and exhaustion', () => {
  for (const used of [90, 100]) {
    const c = kCatalog({anthropic_shared: kPool(null, [kWindow(10080, 50),
      kWindow(10080, used, .9, {applies_to: ['claude-fable-5-1']})])});
    assert.equal(lawPoolPrice(c, 'anthropic_shared', K_NOW).price, 1);
    c.routing_law.pools.anthropic_shared.windows.shift();
    assert.equal(lawPoolPrice(c, 'anthropic_shared', K_NOW, .5).price, 2);
  }
});

test('fix1 R7 lawRowRate derives a reported scoped share, never legacy', () => {
  const windows = [kWindow(10080, 10, .5), kWindow(300, 90, .8,
    {bucket: 'sol.primary', applies_to: ['gpt-6.1-sol'], share_of_weekly: .5})];
  const rate = lawRowRate(kCatalog({openai_codex: kPool('codex:promax', windows)}), TABLE, kCandidate('gpt-6.1-sol'), K_NOW);
  assert.equal(rate.binding.bucket, 'sol.primary');
  assert.equal(rate.binding.kappa, .3411 / .5);
  assert.equal(rate.binding.kappa_basis, 'derived_weekly_share:0.5');
  assert.ok(Math.abs(rate.rate - .3411 / .5 * 8) < 1e-10);
  const legacy = lawRowRate(kCatalog({openai_codex: kPool(null, windows)}), TABLE, kCandidate('gpt-6.1-sol'), K_NOW);
  assert.equal(legacy.binding.kappa, .2839);
  assert.ok(legacy.block_only.includes('sol.primary'));
});

function fix1Routed(pools, onlyPool = null) {
  const q = question(3), c = lawOf(q);
  if (onlyPool) c.candidates = c.candidates.filter(x => x.quota_pool === onlyPool);
  const at = clockOf(c), delta = at - K_NOW;
  c.routing_law.pools = Object.fromEntries(Object.entries(pools).map(([pool, s]) => [pool,
    {...s, observed_at_ms: s.observed_at_ms + delta, valid_until_ms: s.valid_until_ms + delta,
      windows: s.windows.map(w => ({...w, resets_at_ms: w.resets_at_ms + delta}))}]));
  return routeOf(q.request, c);
}

test('fix1 K-T2 ROUTED receipt names the actual Plus binding window', () => {
  for (const [short, week, bucket] of [[90, 10, 'five_hour'], [10, 95, 'weekly']]) {
    const r = fix1Routed({openai_codex: kPool('codex:plus', [kWindow(300, short, .8, {bucket: 'five_hour'}),
      kWindow(10080, week, short === 90 ? 6/7 : 3/7, {bucket: 'weekly'})])}, 'openai_codex');
    assert.equal(r.kind, 'law');
    assert.equal(r.law.argmin_quota.window, bucket);
  }
});

test('fix1 K-T7 ROUTED unpriced rows are never pool_exhausted', () => {
  for (const [plan, model, pool, basis, minutes] of [
    ['codex:go', 'gpt-6-astra', 'openai_codex', 'plan_uncalibrated', 10080],
    ['codex:self_serve_business_usage_based', 'gpt-6-astra', 'openai_codex', 'no_included_allowance', 10080],
    ['codex:free', 'gpt-6-astra', 'openai_codex', 'no_priced_window', 43200],
    ['claude:pro:*', 'claude-fable-5-1', 'anthropic_shared', 'plan_gated_model', 10080]]) {
    const r = fix1Routed({[pool]: kPool(plan, [kWindow(minutes, 10)])});
    assert.equal(r.kind, 'law');
    const all = r.law.candidates.filter(([key]) => key.includes(':' + model + '@'));
    assert.ok(all.every(row => row[4] !== 'pool_exhausted'));
    const rows = all.filter(row => row[4] !== 'no_evidence');
    assert.ok(rows.length > 0);
    for (const row of rows) {
      assert.equal(row[4], 'unpriced');
      assert.equal(r.law.quota_exclusions[row[0]], basis);
    }
  }
});

test('fix1 K-T8 ROUTED unknown plan receipts retain legacy numbers', () => {
  for (const [pool, plan] of [['openai_codex', null], ['openai_codex', 'codex:unknown'],
    ['anthropic_shared', 'claude:max:unknown']]) {
    const r = fix1Routed({[pool]: kPool(plan, [kWindow(10080, 50)])}, pool);
    const legacy = fix1Routed({[pool]: kPool(null, [kWindow(10080, 50)])}, pool);
    assert.equal(r.kind, 'law');
    assert.equal(r.route, legacy.route);
    assert.equal(r.law.eq, legacy.law.eq);
    assert.equal(r.law.argmin_quota.rate, legacy.law.argmin_quota.rate);
    assert.equal(r.law.rates[pool].legacy, true);
  }
  // S5/K-T10 reject null-valued and wrong-prefix wire plans. D5's helper
  // still resolves them defensively; do not weaken the transport validator.
  for (const plan of [null, 'codex:promax']) {
    const pools = {anthropic_shared: {...kPool(null, [kWindow(10080, 50)]), plan}};
    assert.equal(validLawPools(pools), false);
    const rate = lawRowRate(kCatalog(pools), TABLE, kCandidate('claude-opus-5-5', 'anthropic_shared'), K_NOW);
    assert.equal(rate.rate, .0362);
  }
});

test('fix1 replay carries regime plans in both real-source branches without mutating input', () => {
  const real = {generated_at: new Date(K_NOW).toISOString(), pools: {
    anthropic_shared: kPool(null, [kWindow(10080, 10)]), openai_codex: kPool(null, [kWindow(10080, 10)])},
    sources: {codex: {account_weeks: [{open_at_now: true, window_minutes: 10080, last_used_percent: 13,
      resets_at: new Date(K_NOW + 604800000).toISOString()}]}}};
  const before = structuredClone(real);
  for (const from of ['pools', 'open_codex_account']) {
    const h = regimeHeadroom({name: 'fixture', openai_codex: {from, plan: 'codex:promax'},
      anthropic_shared: {from: 'pools', plan: 'claude:max:no_session'}}, real);
    assert.equal(h.pools.openai_codex.plan, 'codex:promax');
    assert.equal(h.pools.anthropic_shared.plan, 'claude:max:no_session');
  }
  assert.deepEqual(real, before);
});

test('fix1 legacy reference fallback keeps build-450 ungrouped model eligibility', () => {
  const q = question(3), c = lawOf(q);
  c.candidates = c.candidates.filter(row => row.model === 'gpt-6-astra').map(row => ({...row, model: 'gpt-5.5'}));
  c.model_tiers['gpt-5.5'] = 'frontier';
  c.native_reference_efforts.codex['gpt-5.5'] = c.native_reference_efforts.codex['gpt-6-astra'];
  const at = clockOf(c);
  c.routing_law.pools = {openai_codex: {observed_at_ms: at, valid_until_ms: at + 600000,
    windows: [{window_minutes: 10080, resets_at_ms: at + 302400000, used_percent: 50}]}};
  const r = routeOf(q.request, c);
  assert.match(r.route, /^codex:gpt-5\.5@/);
  assert.ok(r.law);
  assert.equal(r.law.argmin, null); // reference serve, not invented priced admission
  c.routing_law.pools.openai_codex.windows.push({window_minutes: 300, resets_at_ms: at + 100000,
    used_percent: 100, applies_to: ['gpt-5.5']});
  assert.throws(() => routeOf(q.request, c), /no_dispatchable_candidate/, 'ungrouped fallback still respects scoped exhaustion');
  c.routing_law.pools.openai_codex.windows.pop();
  c.routing_law.pools.openai_codex.ordinary_usage_allowed = false;
  assert.throws(() => routeOf(q.request, c), /no_dispatchable_candidate/);
});

test('fix2 cost audit recomputes quota projection through model_groups, not compatibility aliases', () => {
  const dir = mkdtempSync(join(tmpdir(), 'os1-snapshot-cost-'));
  try {
    writeFileSync(join(dir, 'claude_turns.csv'), 'ent,calls_total,weekly_pct,effort,model,output,cost_total,input,cache_write,cache_read\n');
    writeFileSync(join(dir, 'codex_turns.csv'), 'src,cls,calls,pro_weekly_pct,model,effort,output,cost,uncached,cached\n' +
      'token_usage_record,owner_manual,16,0.2839,gpt-daybreak-blue-latest,high,10,1,10,0\n');
    writeFileSync(join(dir, 'calibration.json'), '{}');
    // Stage 6 (S6-6b): Daybreak is a price alias of gpt-5.6-sol (policy price_aliases), so the
    // synthetic table prices the target; the alias never has a row of its own.
    const prices = Buffer.from(JSON.stringify({models: {'gpt-5.6-sol': {input: 50000, cached_input: 0, output: 50000}}}));
    const a = snapshotQuota(dir, prices, K_POLICY), b = snapshotQuota(dir, prices, K_POLICY);
    assert.deepEqual(a, b);
    assert.equal(a.cells[0].identity_cost_median, 1);
    assert.equal(a.cells[0].legacy_projection_cost_median, 1, 'Daybreak uses explicit sol group, not regex luna');
    assert.equal(validateIdentityCostBasis(a, K_POLICY, {}).differences.length, 0);
    const bad = structuredClone(a); bad.cells[0].pct_median *= 1.1;
    assert.equal(validateIdentityCostBasis(bad, K_POLICY, {}).differences.length, 1);
    bad.cells[0].identity_cost_median = bad.cells[0].legacy_projection_cost_median = 999;
    assert.equal(validateIdentityCostBasis(bad, K_POLICY, {}).differences.length, 1,
      'stored aliases cannot hide measured percentage disagreement');
  } finally { rmSync(dir, {recursive: true, force: true}); }
});


test('fix1 every snapshot cell is measured dollars; compiler ignores quota-derived identity projections', () => {
  const input = readInputs(), snapshot = JSON.parse(input.quota);
  const audit = validateIdentityCostBasis(snapshot, K_POLICY, compileTable(input).quota);
  assert.ok(audit.checked > 0 && audit.compiled_checked > 0);
  assert.ok(audit.differences.length > 0, 'historical discrepancies are listed, not failed');
  assert.equal(snapshot.cells.length, 79);
  for (const c of snapshot.cells) {
    assert.equal(c.identity_cost_median, c.cost_median);
    assert.equal(c.identity_cost_premium_median, c.cost_premium_median);
  }
  const baseline = compileTable(input);
  for (const c of snapshot.cells) {
    c.pct_median = 999999;
    c.identity_cost_median = 999999;
    c.identity_cost_premium_median = 999999;
    c.legacy_projection_cost_median = 999999;
    c.legacy_projection_cost_premium_median = 999999;
  }
  const changed = {...input, quota: Buffer.from(JSON.stringify(snapshot))};
  assert.deepEqual(compileTable(changed).quota, baseline.quota, 'observed percentages and compatibility aliases cannot set USD');
  for (const c of snapshot.cells) {
    if (c.cost_median !== null) c.cost_median *= 2;
    if (c.cost_premium_median !== null) c.cost_premium_median *= 2;
  }
  changed.quota = Buffer.from(JSON.stringify(snapshot));
  assert.notDeepEqual(compileTable(changed).quota, baseline.quota, 'actual measured dollar costs must control USD');
});


test('fix2 observed plans outrank declared real regimes and mismatches reach sweep output', () => {
  const real = {generated_at: new Date(K_NOW).toISOString(), pools: {
    anthropic_shared: {...kPool('claude:pro:*', [kWindow(10080, 10)]), plan_source: 'get_usage'},
    openai_codex: {...kPool('codex:prolite', [kWindow(10080, 10)]), plan_source: 'rate_limit_snapshot'}},
    sources: {codex: {account_weeks: [{open_at_now: true, window_minutes: 10080, last_used_percent: 13,
      plan: 'prolite', resets_at: new Date(K_NOW + 604800000).toISOString()}]}}};
  const before = structuredClone(real);
  for (const from of ['pools', 'open_codex_account']) {
    const regime = {name: 'observed', openai_codex: {from, plan: 'codex:promax'},
      anthropic_shared: {from: 'pools', plan: 'claude:max:no_session'}};
    const h = regimeHeadroom(regime, real);
    assert.equal(h.pools.openai_codex.plan, 'codex:prolite');
    assert.equal(h.pools.openai_codex.plan_source, 'rate_limit_snapshot');
    assert.equal(h.pools.anthropic_shared.plan, 'claude:pro:*');
    assert.deepEqual(h.plan_mismatches.openai_codex, {observed: 'codex:prolite', declared: 'codex:promax'});
    const rate = lawRowRate(kCatalog(h.pools), TABLE, kCandidate('gpt-6.1-sol'), K_NOW);
    assert.equal(rate.binding.kappa, 1.4603);
    const result = sweep([], [], {}, [regime], real);
    assert.deepEqual(result.regimes.observed.plan_mismatches, h.plan_mismatches);
    regime.openai_codex.plan = 'codex:prolite';
    assert.equal(regimeHeadroom(regime, real).plan_mismatches.openai_codex, undefined);
    delete regime.openai_codex.plan;
    assert.equal(regimeHeadroom(regime, real).pools.openai_codex.plan, 'codex:prolite');
  }
  assert.deepEqual(real, before);
  delete real.pools.openai_codex.plan;
  delete real.sources.codex.account_weeks[0].plan;
  for (const from of ['pools', 'open_codex_account']) {
    const h = regimeHeadroom({name: 'fallback', openai_codex: {from, plan: 'codex:promax'},
      anthropic_shared: {from: 'pools'}}, real);
    assert.equal(h.pools.openai_codex.plan, 'codex:promax');
    assert.equal(h.pools.openai_codex.plan_source, 'regime_declared');
    assert.deepEqual(h.plan_mismatches, {});
  }
});

test('fix2 null solo evidence requires a recorded sub-threshold count', () => {
  const fresh = () => {
    const input = JSON.parse(readInputs().kappa);
    for (const m of input.measured) {
      const checked = K_POLICY.kappa_fit_checks.cells[`${m.plan}|${m.group}|${m.window}`];
      if (checked) { m.points = checked.points; m.solo_check = checked.solo_check; }
    }
    return input;
  };
  for (const changedHash of [false, true]) {
    const input = fresh();
    if (changedHash) input.sources[K_POLICY.kappa_fit_checks.source] = 'new-source';
    const row = input.measured.find(m => m.plan === 'codex:promax');
    row.solo_check = null;
    assert.throws(() => compileKappa(input, K_POLICY), /null solo_check requires/);
    for (const count of [5, 14, -1, 0.5]) {
      row.solo_n_turns = count;
      assert.throws(() => compileKappa(input, K_POLICY), /null solo_check requires/);
    }
    for (const count of [0, 4]) {
      row.solo_n_turns = count;
      assert.equal(compileKappa(input, K_POLICY).plans['codex:promax'].windows['all/10080'].sol.basis, 'measured');
    }
    row.solo_check = {n_turns: 14, ratio: 3};
    assert.equal(compileKappa(input, K_POLICY).plans['codex:promax'].windows['all/10080'].sol.basis, 'measured_thin');
  }
  const historical = fresh();
  historical.measured.find(m => m.plan === 'codex:pro').solo_check = null;
  assert.equal(compileKappa(historical, K_POLICY).plans['codex:pro'].windows['all/10080'].sol.basis, 'measured_thin',
    'hash-matched two-turn receipt permits null without inventing zero turns');
  historical.sources[K_POLICY.kappa_fit_checks.source] = 'new-source';
  assert.throws(() => compileKappa(historical, K_POLICY), /null solo_check requires/);
});

test('fix2 cost audit reports discrepancies but rejects changed compiled measured dollars', () => {
  const input = readInputs(), snapshot = JSON.parse(input.quota), compiled = compileTable(input).quota;
  const report = validateIdentityCostBasis(snapshot, K_POLICY, compiled);
  assert.equal(report.checked + report.ungrouped.length, snapshot.cells.length);
  const changedPct = structuredClone(snapshot);
  changedPct.cells.find(c => c.model === 'gpt-6.1-sol').pct_median *= 100;
  const diagnostic = validateIdentityCostBasis(changedPct, K_POLICY, compiled);
  assert.notDeepEqual(diagnostic.differences, report.differences);
  let mutations = 0;
  for (const [key, row] of Object.entries(compiled)) {
    if (!/^measured_(os1|owner)$/.test(row.agentic?.basis ?? '')) continue;
    const bad = structuredClone(compiled);
    bad[key].agentic.usd += 0.01;
    bad[key].agentic.basis = 'token_model:forged';
    assert.throws(() => validateIdentityCostBasis(snapshot, K_POLICY, bad), /compiled usd differs/);
    mutations++;
  }
  assert.equal(mutations, report.compiled_checked);
  assert.ok(mutations > 0);
});

// Review fix 1 of stage 3a (D6, 2026-11-17): the stage-3a models are
// offered as untiered rows (known untiered until stage 3b). Rows for them,
// placed first in each pool and also last, never change an Auto route of
// the owner fixture in any gate regime, under the law and under build 446's
// rollback arm, and Core raises nothing; an exact-model intent binds each.
const STAGE_3A_ROWS = {
  openai_codex: [['gpt-6.2-astra', ['low', 'medium', 'high', 'xhigh', 'max', 'ultra']],
    ['gpt-6.2-sol', ['low', 'medium', 'high', 'xhigh', 'max', 'ultra']],
    ['gpt-6.1-terra', ['low', 'medium', 'high', 'xhigh', 'max', 'ultra']]],
  anthropic_shared: [['claude-fable-5-2', ['low', 'medium', 'high', 'xhigh', 'max']],
    ['claude-haiku-5-5', ['low', 'medium', 'high', 'xhigh', 'max']]],
};
const STAGE_3A_EFFORTS = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'];
function withStage3aRows(catalog, place) {
  const out = structuredClone(catalog);
  for (const [pool, models] of Object.entries(STAGE_3A_ROWS)) {
    const poolRows = out.candidates.filter(row => row.quota_pool === pool);
    if (!poolRows.length) continue;
    const provider = pool === 'openai_codex' ? 'codex' : 'claude';
    const templates = new Map();
    for (const row of poolRows) if (Object.hasOwn(out.model_tiers ?? {}, row.model))
      templates.set([row.surface, row.effort, row.scope, row.permission_profile].join('|'), row);
    const added = [];
    for (const [model, efforts] of models) {
      for (const template of templates.values()) {
        if (!efforts.includes(template.effort)) continue;
        const digest = sha(template.id + '|' + model);
        added.push({...template, model, id: 'cfg-' + digest.slice(0, 32), configuration_sha256: digest});
      }
      if (out.native_reference_efforts?.[provider])
        out.native_reference_efforts[provider][model] = efforts.reduce((a, b) => STAGE_3A_EFFORTS.indexOf(b) > STAGE_3A_EFFORTS.indexOf(a) ? b : a);
    }
    const first = out.candidates.findIndex(row => row.quota_pool === pool);
    const last = out.candidates.length - 1 - [...out.candidates].reverse().findIndex(row => row.quota_pool === pool);
    out.candidates.splice(place === 'first' ? first : last + 1, 0, ...added);
  }
  return out;
}
test('stage 3a (D6): rows of the new untiered models, first or last in each pool, never change an Auto route; an exact intent binds each', () => {
  const regimes = [null, ...JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-gate-regimes-20261117.json'), 'utf8')).regimes
    .filter(regime => !Object.values(regime).some(value => value?.from))];
  let compared = 0;
  for (const q of OWNER.questions) {
    if (q.pending) continue;
    for (const [arm, base] of [['law', lawOf(q)], ['446', q.catalog]]) {
      for (const regime of regimes) {
        const headroom = regime && regimeHeadroom(regime);
        const expected = routeOf(q.request, atHeadroom(base, headroom));
        for (const place of ['first', 'last']) {
          const augmented = withStage3aRows(base, place);
          assert.ok(augmented.candidates.length > base.candidates.length, `#${q.n} ${arm} rows added`);
          let routed;
          assert.doesNotThrow(() => { routed = routeOf(q.request, atHeadroom(augmented, headroom)); }, `#${q.n} ${arm} ${regime?.name} ${place}`);
          assert.equal(routed.route, expected.route, `#${q.n} ${arm} ${regime?.name ?? 'recorded'} ${place}`);
          assert.equal(routed.kind, expected.kind, `#${q.n} ${arm} ${regime?.name ?? 'recorded'} ${place}`);
          compared += 1;
        }
      }
    }
  }
  assert.ok(compared >= 30 * 2 * 9 * 2 - 200, `compared ${compared}`);
  // An exact-model intent (the builder offers only that model's rows) binds it.
  const q = OWNER.questions.find(item => !item.pending && item.catalog.candidates.some(row => row.quota_pool === 'openai_codex') &&
    item.catalog.candidates.some(row => row.quota_pool === 'anthropic_shared') && !item.expected_route.startsWith('calculator') &&
    !item.expected_route.startsWith('local'));
  for (const model of Object.values(STAGE_3A_ROWS).flat().map(([name]) => name)) {
    const catalog = withStage3aRows(lawOf(q), 'first');
    catalog.candidates = catalog.candidates.filter(row => row.model === model);
    catalog.model_tiers = Object.fromEntries(Object.entries(catalog.model_tiers).filter(([name]) => name === model));
    if (catalog.quota_scores) catalog.quota_scores = Object.fromEntries(Object.entries(catalog.quota_scores).filter(([name]) => name === model));
    catalog.native_reference_efforts = Object.fromEntries(Object.entries(catalog.native_reference_efforts)
      .map(([provider, models]) => [provider, Object.fromEntries(Object.entries(models).filter(([name]) => name === model))])
      .filter(([, models]) => Object.keys(models).length));
    catalog.routing_intent_v2 = {...catalog.routing_intent_v2, allowed_surfaces: [], exact_model: model, model_family: null,
      effort: null, require_native_ceiling: false, quality_target: null, state: 'resolved'};
    const routed = routeOf(q.request, catalog);
    assert.equal(routed.candidate.model, model, `exact ${model}: ${routed.route}`);
  }
});

test('release 3c fix F9 (decision 22): the frozen evidence fields are enforced by the repo tooling and the committed evidence regenerates', () => {
  // Stage 6a (2026-11-22): the committed evidence was the 20261122 snapshot (tiers-20261122), frozen to the
  // same 20261116 values as 20261117's. Stage 6b (2026-11-23): it is the 20261123 snapshot (tiers-20261123),
  // frozen to the same values again.
  const E = 'scripts/routing-law-evidence-20261123.json', F = 'scripts/routing-law-evidence-frozen-20261123.json',
    M = 'scripts/routing-law-evidence-mechanical-20261123.json', FROM = 'scripts/routing-law-evidence-20261116.json';
  const fields = ['/first_party_ratios', '/inversions', '/replicates', '/elo_discrepancies'];
  // check's assertion on the committed tree.
  assert.deepEqual(frozenInputsCheck(ROOT), {ok: true, detail: '4 fields = ' + F});
  const evidence = JSON.parse(readFileSync(join(ROOT, E), 'utf8')), frozen = JSON.parse(readFileSync(join(ROOT, F), 'utf8'));
  const mechanical = JSON.parse(readFileSync(join(ROOT, M), 'utf8')), from = JSON.parse(readFileSync(join(ROOT, FROM), 'utf8'));
  assert.equal(frozen.from_sha256, sha(readFileSync(join(ROOT, FROM))));
  for (const field of fields) assert.deepEqual(evidence[field.slice(1)], from[field.slice(1)], field + ' is the 20261116 value');
  // The mechanical values differ only in the two fields the wiring names.
  assert.deepEqual(fields.filter(f => canonical(mechanical.fields[f]) !== canonical(frozen.fields[f])), ['/first_party_ratios', '/inversions']);
  // Regeneration: the snapshot's own (mechanical) evidence, frozen by the repo function with the committed
  // options, is the committed evidence and mechanical file byte for byte (the CLI's snapshot --freeze-from).
  const own = structuredClone(evidence);
  delete own.frozen_inputs;
  for (const field of fields) own[field.slice(1)] = mechanical.fields[field];
  const out = freezeEvidence(own, {root: ROOT, frozenPath: F, date: '20261123', tiersSHA256: evidence.source.sha256, fields,
    decision: 'LEAD-DECISION-3B decisions 4, 5 and 22, STAGE6-PLAN S6-7: no reference switches, so pricing inputs and tau stay as shipped'});
  assert.equal(canonical(out.evidence), readFileSync(join(ROOT, E), 'utf8'));
  assert.equal(canonical(out.mechanical), readFileSync(join(ROOT, M), 'utf8'));
  assert.equal(out.mechanicalPath, M);
  assert.throws(() => freezeEvidence(own, {root: ROOT, frozenPath: F, date: '20261123', tiersSHA256: 'a'.repeat(64), fields: fields.slice(1)}),
    /--fields must list exactly/);
  assert.throws(() => freezeEvidence(own, {root: ROOT, frozenPath: F, date: '20261118', tiersSHA256: 'a'.repeat(64)}), /is for scripts\/routing-law-evidence-20261123/);
  // The 20261117 and 20261122 files stay committed and still prove themselves (R6: old files untouched).
  assert.deepEqual(frozenInputsCheck(ROOT, 'scripts/routing-law-evidence-20261117.json'),
    {ok: true, detail: '4 fields = scripts/routing-law-evidence-frozen-20261117.json'});
  assert.deepEqual(frozenInputsCheck(ROOT, 'scripts/routing-law-evidence-20261122.json'),
    {ok: true, detail: '4 fields = scripts/routing-law-evidence-frozen-20261122.json'});
  assert.throws(() => readFrozenValues(ROOT, '/etc/hosts'), /not a path inside the product/);
  assert.throws(() => tableMain(['snapshot', '--tiers', 'x', '--date', '20261117', '--out-dir', tmpdir(), '--fields', '/inversions']),
    /--fields needs --freeze-from/);
  // check fails on every broken link: a frozen value edited, the source file changed, the mechanical file gone.
  const dir = mkdtempSync(join(tmpdir(), 'os1-frozen-inputs-'));
  try {
    const write = (path, text) => { mkdirSync(dirname(join(dir, path)), {recursive: true}); writeFileSync(join(dir, path), text); };
    const reset = () => { for (const path of [E, F, M, FROM]) write(path, readFileSync(join(ROOT, path))); };
    reset();
    assert.equal(frozenInputsCheck(dir).ok, true);
    write(E, canonical({...evidence, inversions: [...evidence.inversions, {tier: 'C1', unit_kind: 'pct', magnitude: 0.6}]}));
    assert.deepEqual(frozenInputsCheck(dir), {ok: false, detail: '/inversions differs from ' + F});
    reset(); write(FROM, readFileSync(join(ROOT, FROM), 'utf8') + ' ');
    assert.match(frozenInputsCheck(dir).detail, /sha256 differs from from_sha256/);
    reset(); rmSync(join(dir, M));
    assert.equal(frozenInputsCheck(dir).ok, false);
    reset(); write(E, canonical({...evidence, frozen_inputs: {...evidence.frozen_inputs, fields: fields.slice(0, 3)}}));
    assert.deepEqual(frozenInputsCheck(dir), {ok: false, detail: 'frozen_inputs.fields differ from ' + F});
    reset(); write(E, canonical(own));
    assert.deepEqual(frozenInputsCheck(dir), {ok: true, detail: 'no frozen fields'});
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

// ---- Stage 6a (STAGE6-PLAN S6-6b, section 4.3, S6-8; 2026-11-22) ----------------------------------------
test('stage 6a S6-6b: a price alias prices at its target row and is validated against the table and the pools', () => {
  const input = readInputs(), prices = JSON.parse(input.prices), policy = JSON.parse(input.policy);
  assert.deepEqual(policy.price_aliases, {'gpt-daybreak-blue-latest': 'gpt-5.6-sol'});
  assert.equal(checkPriceAliases(prices.models, policy), undefined, 'the committed alias is sound against the committed table');
  assert.equal(Object.hasOwn(prices.models, 'gpt-daybreak-blue-latest'), false, 'the alias has no row of its own');
  assert.deepEqual(priceRow(prices.models, policy, 'gpt-daybreak-blue-latest'), prices.models['gpt-5.6-sol']);
  assert.deepEqual(priceRow(prices.models, policy, 'gpt-5.6-terra'), prices.models['gpt-5.6-terra']);
  assert.equal(priceRow(prices.models, policy, 'gpt-5.2'), undefined);
  assert.equal(priceRow(prices.models, {}, 'gpt-daybreak-blue-latest'), undefined, 'no alias without the policy');
  for (const [model, row] of [['gpt-5.6-sol', [6.25, 0.5, 5, 30]], ['gpt-5.6-terra', [2.5, 0.2, 2, 12]], ['gpt-5.6-luna', [0.25, 0.02, 0.2, 1.2]]])
    assert.deepEqual([prices.models[model].cache_write, prices.models[model].cached_input, prices.models[model].input, prices.models[model].output], row, model);
  assert.equal(compileTable(input).price_aliases['gpt-daybreak-blue-latest'], 'gpt-5.6-sol', 'the compiled table records the alias');
  const bad = (aliases, models = prices.models, extra = {}) => () => checkPriceAliases(models, {...policy, ...extra, price_aliases: aliases});
  assert.throws(bad(null), /bad price_aliases/);
  assert.throws(bad(['gpt-daybreak-blue-latest']), /bad price_aliases/);
  assert.throws(bad({'gpt-daybreak-blue-latest': ''}), /bad price alias/);
  assert.throws(bad({'gpt-daybreak-blue-latest': 'gpt-daybreak-blue-latest'}), /bad price alias/);
  assert.throws(bad({'gpt-daybreak-blue-latest': 'gpt-5.6-sol'}, {...prices.models, 'gpt-daybreak-blue-latest': prices.models['gpt-5.6-sol']}),
    /price alias has a row of its own/);
  const withoutTarget = structuredClone(prices.models); delete withoutTarget['gpt-5.6-sol'];
  assert.throws(bad({'gpt-daybreak-blue-latest': 'gpt-5.6-sol'}, withoutTarget), /price alias target has no row/);
  assert.throws(bad({'gpt-daybreak-blue-latest': 'gpt-5.6-sol', 'gpt-5.6-sol': 'gpt-6-sol'}), /price alias has a row of its own|price alias of an alias/);
  const aliasTargetNoRow = structuredClone(prices.models); delete aliasTargetNoRow['gpt-5.6-sol'];
  assert.throws(bad({'gpt-daybreak-blue-latest': 'gpt-5.6-sol', 'gpt-5.6-sol': 'gpt-6-sol'}, aliasTargetNoRow), /price alias target has no row|price alias of an alias/);
  assert.throws(bad({'gpt-daybreak-blue-latest': 'claude-opus-5-5'}), /not grouped in one pool/);
  assert.throws(bad({'gpt-5.2': 'gpt-5.6-sol'}), /not grouped in one pool/, 'an ungrouped alias never prices');
});

test('stage 6a section 4.3: a proxy-priced Codex turn is re-priced at its own row (or its alias target) with its own k; a Claude proxy turn is marked', () => {
  const dir = mkdtempSync(join(tmpdir(), 'os1-snapshot-reprice-'));
  try {
    const write = (claude, codex) => {
      writeFileSync(join(dir, 'claude_turns.csv'), 'ent,calls_total,weekly_pct,effort,model,output,cost_total,input,cache_write,cache_read,basis\n' + claude);
      writeFileSync(join(dir, 'codex_turns.csv'), 'src,cls,calls,pro_weekly_pct,model,effort,output,cost,uncached,cached,cache_write,price_basis,turn_hash\n' + codex);
      writeFileSync(join(dir, 'calibration.json'), '{}');
    };
    // The proxy (gpt-6.1-terra-like) row that built the turn: 1 / 0.1 / 1.25 / 5 per 1M.
    const proxyCost = (10000 * 1 + 50000 * 0.1 + 0 * 1.25 + 1000 * 5) / 1e6, k = 0.2839, pct = proxyCost * k;
    const models = {'gpt-5.6-sol': {input: 4, cached_input: 0.4, cache_write: 5, output: 20},
      'gpt-5.6-terra': {input: 2, cached_input: 0.2, cache_write: 2.5, output: 12},
      'gpt-6.1-sol': {input: 2, cached_input: 0.2, cache_write: 2.5, output: 10},
      'claude-opus-5-5': {input: 5, cached_input: 0.5, cache_write: 6.25, output: 25}};
    const prices = Buffer.from(JSON.stringify({models}));
    const row = (model, basis, hash, extra = {}) => ['token_usage_record', 'owner_manual', 16, extra.pct ?? pct, model, 'high', 1000,
      extra.cost ?? proxyCost, extra.uncached ?? 10000, 50000, 0, basis, hash].join(',') + '\n';
    write('claude-desktop,1,0.5,high,claude-opus-5-5,100,0.01,10,0,0,proxy:claude-opus-5-5\n',
      row('gpt-5.6-terra', 'proxy:gpt-6.1-terra', 't1') + row('gpt-daybreak-blue-latest', 'proxy:gpt-6.1-sol', 't2') +
      row('gpt-6.1-sol', 'table', 't3') + row('gpt-5.2', 'proxy:gpt-6-sol', 't4'));
    const snap = snapshotQuota(dir, prices, K_POLICY);
    const cell = model => snap.cells.find(c => c.model === model);
    const terra = (10000 * 2 + 50000 * 0.2 + 0 * 2.5 + 1000 * 12) / 1e6, sol = (10000 * 4 + 50000 * 0.4 + 0 * 5 + 1000 * 20) / 1e6;
    assert.equal(cell('gpt-5.6-terra').cost_median, Math.round(terra * 1e6) / 1e6);
    assert.equal(cell('gpt-5.6-terra').pct_median, Math.round(terra * k * 1e6) / 1e6, 'the pool % is the re-priced dollars x the same k');
    assert.equal(cell('gpt-5.6-terra').price_basis, 'repriced:gpt-5.6-terra (was proxy:gpt-6.1-terra)');
    assert.equal(cell('gpt-daybreak-blue-latest').cost_median, Math.round(sol * 1e6) / 1e6);
    assert.equal(cell('gpt-daybreak-blue-latest').price_basis, 'repriced:alias gpt-5.6-sol (was proxy:gpt-6.1-sol)');
    assert.equal(Object.hasOwn(cell('gpt-6.1-sol'), 'price_basis'), false, 'a table-priced turn carries no basis');
    assert.equal(cell('gpt-6.1-sol').cost_median, Math.round(proxyCost * 1e6) / 1e6, 'a table-priced turn keeps its dollars');
    assert.equal(cell('gpt-5.2').price_basis, 'proxy:gpt-6-sol', 'a model without a row keeps its proxy basis');
    assert.equal(cell('gpt-5.2').cost_median, Math.round(proxyCost * 1e6) / 1e6);
    assert.equal(cell('claude-opus-5-5').price_basis, 'proxy:claude-opus-5-5', 'a Claude proxy turn is marked, never re-derived');
    assert.equal(cell('claude-opus-5-5').cost_median, 0.01);
    assert.equal(cell('claude-opus-5-5').pct_median, 0.5);
    // A pool % that is not the dollars x a 4-decimal k, or a proxy turn without its token columns, is an error.
    write('', row('gpt-5.6-terra', 'proxy:gpt-6.1-terra', 't5', {pct: pct * 1.0001}));
    assert.throws(() => snapshotQuota(dir, prices, K_POLICY), /pct is not cost x a 4-decimal k/);
    write('', row('gpt-5.6-terra', 'proxy:gpt-6.1-terra', 't6', {uncached: ''}));
    assert.throws(() => snapshotQuota(dir, prices, K_POLICY), /without its token columns/);
    // Two bases in one cell (a model priced two ways) is refused.
    write('', row('gpt-5.6-terra', 'proxy:gpt-6.1-terra', 't7') + row('gpt-5.6-terra', 'table', 't8'));
    assert.throws(() => snapshotQuota(dir, prices, K_POLICY), /mixed price bases in one quota cell/);
  } finally { rmSync(dir, {recursive: true, force: true}); }
});

test('stage 6a section 4.3: a proxy-priced quota cell never calibrates and never prices a row', () => {
  const input = readInputs(), quota = JSON.parse(input.quota), policy = JSON.parse(input.policy), prices = JSON.parse(input.prices);
  const proxied = quota.cells.filter(c => (c.price_basis ?? '').startsWith('proxy:'));
  assert.ok(proxied.length > 0 && proxied.every(c => c.provider === 'anthropic' || !priceRow(prices.models, policy, c.model)),
    'the committed snapshot keeps proxy cells only where no own row exists (Claude, and unpriced Codex models)');
  assert.ok(quota.cells.filter(c => (c.price_basis ?? '').startsWith('repriced:')).length === 11, 'eleven Codex cells are re-priced');
  const compileWith = cells => compileTable({...input, quota: Buffer.from(JSON.stringify({...quota, cells}))});
  const calibrating = quota.cells.findIndex(c => c.source === 'os1' && c.n >= policy.measured_min_n && c.cost_median > 0 &&
    priceRow(prices.models, policy, c.model));
  assert.ok(calibrating >= 0);
  assert.throws(() => compileWith(quota.cells.map((c, i) => i === calibrating ? {...c, price_basis: 'proxy:test'} : c)), /would calibrate/);
  const hit = quota.cells.findIndex(c => c.source === 'owner' && c.provider === 'openai' && c.model === 'gpt-daybreak-blue-latest' &&
    c.effort === 'xhigh' && c.shape === 'agentic');
  assert.ok(hit >= 0 && quota.cells[hit].n >= policy.measured_min_n);
  assert.equal(compileTable(input).quota['codex:gpt-daybreak-blue-latest@xhigh'].agentic.basis, 'measured_owner');
  assert.throws(() => compileWith(quota.cells.map((c, i) => i === hit ? {...c, price_basis: 'proxy:gpt-6.1-sol'} : c)),
    /would price openai gpt-daybreak-blue-latest@xhigh agentic/);
});

// Stage 6b (2026-11-23): the stage 6a compile inputs, rebuilt from the committed files by taking out exactly what
// release 6b added: the 20261122 evidence, the price table without the seven Claude legacy rows (2026-11-22), the
// policy without the six Claude standard-group ids and the S6-L7/S6-L16 shared-estimate exclusion list, and the
// profiles without the 33 Claude legacy actions. Its compile is the shipped 6a table (3afc06ad...) byte for byte.
const CLAUDE_LEGACY_6B = ['claude-fable-5', 'claude-opus-5', 'claude-opus-4-8', 'claude-opus-4-7', 'claude-opus-4-6', 'claude-sonnet-5',
  'claude-sonnet-4-6'];
// Release 8p (2026-12-02): the release 6b (shipped, e944225d...) compile inputs, rebuilt from the committed files by
// taking out exactly what 8p changed: gpt-5.6-sol's promotional row (cache write 5, cached input 0.40, input 4, output
// 20), retrieved_on 2026-11-23, and the 20261122 quota snapshot. Its price bytes are the 6b file's (eb5ac41d...).
const PRICE_ROW_6B = {cache_write: 5, cached_input: 0.4, input: 4, output: 20};
/** Release 7a: the policy and profile bytes before 7a's additions (the `service_tiers` section and the 65 tier
 * profiles, each one appended block), so the 6a/6b/8p rebuilds keep compiling their shipped tables byte for byte. */
function without7a(input) {
  const policy = input.policy.toString('utf8'), profiles = input.profiles.toString('utf8');
  const basePolicy = policy.replace(/\},\n  "service_tiers": \{[\s\S]*\n  \}\n\}\n$/, '}\n}\n');
  const baseProfiles = profiles.replace(/\n    \},\n    "cx_62astra_low_fast": \{[\s\S]*?\n    \}\n  \},\n  "executor_contract"/,
    '\n    }\n  },\n  "executor_contract"');
  assert.ok(basePolicy !== policy && !basePolicy.includes('service_tiers') && baseProfiles !== profiles && !baseProfiles.includes('service_tier'),
    'release 7a: the pre-7a policy and profile bytes are recovered');
  return {...input, policy: Buffer.from(basePolicy), profiles: Buffer.from(baseProfiles)};
}
/** Release 8r: recover the 8i input bytes without reserializing the policy or profiles. */
function without8r(input) {
  const prices = JSON.parse(input.prices);
  delete prices.models['gpt-6.3-astra'];
  prices.retrieved_on = '2026-12-02';
  const policy = input.policy.toString('utf8')
    .replace(/(^  "model_groups": \{\n    "openai_codex": \{\n      "astra": \[[^\]]*),\n        "gpt-6\.3-astra"(?=\n      \])/m, '$1')
    .replace(/(^      "priority": \{\n        "label": "Fast",\n        "multiplier": \{[^}]*?)^          "gpt-6\.3-astra": 2,\n/m, '$1')
    // Release 8r second pass: the appended 2026-12-11 service_tiers.sources entries (the 6.3 Fast provenance).
    .replace(/(?:,\n      \{\n(?:        [^\n]*\n)*?        "file": "scripts\/service-tier-sources-20261211\/[^"\n]+"\n      \})+(?=\n    \],\n    "tiers")/, '');
  // Strip only the appended profiles, including the comma before each one. Both later edits are optional.
  const profiles = input.profiles.toString('utf8')
    .replace(/(?:,\n    "cx_63astra_[^"\n]+": \{\n(?:      [^\n]*\n)*    \})+(?=\n  \},\n  "executor_contract")/, '');
  return {...input, prices: Buffer.from(canonical(prices)), policy: Buffer.from(policy), profiles: Buffer.from(profiles)};
}
function inputs6b() {
  const input = without7a(without8r(readInputs())), prices = JSON.parse(input.prices);
  prices.models['gpt-5.6-sol'] = {...prices.models['gpt-5.6-sol'], ...PRICE_ROW_6B};
  prices.retrieved_on = '2026-11-23';
  return {...input, prices: Buffer.from(canonical(prices)), quota: readFileSync(join(ROOT, 'scripts/routing-law-quota-20261122.json'))};
}
function inputs6a() {
  const input = inputs6b(); // release 8p: from 6b's inputs, not the current ones
  const prices = JSON.parse(input.prices), policy = JSON.parse(input.policy), profiles = JSON.parse(input.profiles);
  for (const model of CLAUDE_LEGACY_6B) delete prices.models[model];
  prices.retrieved_on = '2026-11-22';
  policy.model_groups.anthropic_shared.standard = policy.model_groups.anthropic_shared.standard.filter(m => !CLAUDE_LEGACY_6B.includes(m));
  delete policy.shared_estimate_excluded_models; delete policy.shared_estimate_excluded_models_source;
  for (const [action, profile] of Object.entries(profiles.execution_profiles))
    if (CLAUDE_LEGACY_6B.includes(profile.model)) delete profiles.execution_profiles[action];
  return {...input, evidence: readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261122.json')),
    prices: Buffer.from(canonical(prices)), policy: Buffer.from(JSON.stringify(policy)), profiles: Buffer.from(JSON.stringify(profiles))};
}

test('stage 6a I-1: the 93 shipped quota cells, calibration, kappa and anchors are unchanged; 23 cells are added for the 5.6 models and Daybreak', () => {
  // Stage 6b: the 6a inputs (inputs6a), so this test still measures exactly what 6a changed.
  const input = inputs6a(), prices = JSON.parse(input.prices), policy = JSON.parse(input.policy);
  // The d01fffc4 inputs: the 20261117-fix1 snapshot, the 20261117 evidence, the table without the three
  // 5.6 rows and the policy without price aliases (the same content as the shipped d01fffc4 table, inputs aside).
  const before = structuredClone(prices);
  for (const model of ['gpt-5.6-sol', 'gpt-5.6-terra', 'gpt-5.6-luna']) delete before.models[model];
  const policyBefore = structuredClone(policy);
  delete policyBefore.price_aliases; delete policyBefore.price_aliases_source;
  const base = compileTable({...input, quota: readFileSync(join(ROOT, 'scripts/routing-law-quota-20261117-fix1.json')),
    evidence: readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261117.json')),
    prices: Buffer.from(JSON.stringify(before)), policy: Buffer.from(JSON.stringify(policyBefore))});
  const now = compileTable(input);
  assert.deepEqual([...new Set([...Object.keys(base), ...Object.keys(now)])].filter(key => canonical(base[key]) !== canonical(now[key])),
    ['inputs', 'quota', 'price_aliases']);
  assert.equal(Object.keys(base.quota).length, 93);
  for (const [key, cell] of Object.entries(base.quota)) assert.equal(canonical(now.quota[key]), canonical(cell), key);
  const added = Object.keys(now.quota).filter(key => !Object.hasOwn(base.quota, key));
  const perModel = {};
  for (const key of added) { const model = key.split(':')[1].split('@')[0]; perModel[model] = (perModel[model] ?? 0) + 1; }
  assert.deepEqual(perModel, {'gpt-5.6-sol': 6, 'gpt-5.6-terra': 6, 'gpt-5.6-luna': 5, 'gpt-daybreak-blue-latest': 6});
  assert.ok(added.every(key => key.startsWith('codex:')));
  assert.equal(now.quota['codex:gpt-5.6-sol@xhigh'].agentic.basis, 'measured_owner');
  assert.equal(now.quota['codex:gpt-5.6-sol@xhigh'].agentic.n, 12);
  assert.equal(now.quota['codex:gpt-daybreak-blue-latest@xhigh'].agentic.n, 44);
});

test('stage 6a I-2: the 20261122 evidence (the legacy rows re-read live) compiles the same admission, capability, tau, references, families and skills', () => {
  const input = inputs6a();
  const shipped = compileTable({...input, evidence: readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261117.json'))});
  const now = compileTable(input);
  assert.deepEqual([...new Set([...Object.keys(shipped), ...Object.keys(now)])].filter(key => canonical(shipped[key]) !== canonical(now[key])),
    ['inputs']);
  let cells = 0;
  for (const pools of Object.values(now.admission)) for (const pool of Object.values(pools)) cells += Object.keys(pool.cells ?? {}).length;
  assert.equal(cells, 466);
  assert.deepEqual([now.tau.pct.tau, now.tau.pct.n, now.tau.elo.tau, now.tau.elo.n], [1.2, 29, 6, 3]);
  const e17 = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261117.json'), 'utf8'));
  const e22 = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-evidence-20261122.json'), 'utf8'));
  assert.deepEqual([...new Set([...Object.keys(e17), ...Object.keys(e22)])].filter(key => canonical(e17[key]) !== canonical(e22[key])),
    ['frozen_inputs', 'source']);
  assert.equal(e22.source.built_on, '2026-11-22');
});

// ---- Stage 6b (LEAD-DECISIONS-6 S6-L12, S6-L13; REVIEW-6A S1, N6; 2026-11-23) ---------------------------------
// The owner catalogs re-read as a light tool_automation answer (the reader's skills), Codex rows only (the Codex
// tile selected, or Claude unavailable), the recorded regime.
const codexTile = c => ({...c, candidates: c.candidates.filter(row => row.quota_pool === 'openai_codex' || row.surface === 'local')});
const lightTools = (task_type, needs_tools = 'none') => c => ({...c, routing_law: {...c.routing_law,
  reading: {...(c.routing_law.reading ?? {task_type: 'explain', difficulty: 'light', needs_tools: 'none', domain: 'general'}),
    task_type, difficulty: 'light', needs_tools, skills: ['tool_automation']}}});
const withoutTier = model => c => { const model_tiers = {...c.model_tiers}; delete model_tiers[model]; return {...c, model_tiers}; };
const eqOf = result => Number(/;law_eq_([0-9.]+);/.exec(result.reason)?.[1]);

test('stage 6b S6-L12 (REVIEW-6A S1): on the Codex tile a light tool_automation answer binds gpt-6-sol@xhigh, gpt-6.1-sol@medium without its tier; the tier stays', () => {
  // S6-L12: gpt-6-sol keeps its workhorse tier (G6-T, stage 6a). Its measured answers are shorter (489 against 1,217
  // output tokens at xhigh), so its compiled answer cells price below 6.1 Sol's and the law, which binds the cheapest
  // admitted row, prefers it in this one reading class while Claude is out. This pins the move; an evidence or quota
  // refresh that changes it must change this test visibly.
  for (const n of [6, 10, 30]) {
    const q = question(n);
    assert.equal(lawOf(q).model_tiers['gpt-6-sol'], 'workhorse', 'the tier stays');
    for (const task_type of ['chat', 'explain', 'write']) {
      const tiered = routeOf(q.request, lightTools(task_type)(codexTile(lawOf(q))));
      const untiered = routeOf(q.request, lightTools(task_type)(withoutTier('gpt-6-sol')(codexTile(lawOf(q)))));
      assert.equal(tiered.route, 'codex:gpt-6-sol@xhigh', `q${n} ${task_type}: tiered`);
      assert.equal(untiered.route, 'codex:gpt-6.1-sol@medium', `q${n} ${task_type}: untiered`);
      assert.equal(tiered.kind, 'law');
      assert.match(tiered.reason, /;law_tiers_U1;/);
      assert.ok(eqOf(tiered) < eqOf(untiered), `q${n} ${task_type}: the law binds the lower E[Q]`);
      // Both rows are admitted with the tier; the law's argmin decides.
      const verdicts = Object.fromEntries((tiered.law?.candidates ?? []).map(([key, verdict]) => [key, verdict]));
      assert.match(verdicts['codex:gpt-6-sol@xhigh'], /^b:/);
      assert.match(verdicts['codex:gpt-6.1-sol@medium'], /^b:/);
    }
    // Claude available: nothing moves. An agentic action: nothing moves.
    for (const [label, read, pools] of [['both pools', lightTools('explain'), c => c],
      ['agentic', lightTools('action', 'execution'), codexTile]]) {
      assert.equal(routeOf(q.request, read(pools(lawOf(q)))).route,
        routeOf(q.request, read(withoutTier('gpt-6-sol')(pools(lawOf(q))))).route, `q${n} ${label}: unchanged`);
    }
  }
  // REVIEW-6A S1's numbers on question 10: E[Q] 0.021651 against 0.022354.
  const q10 = question(10);
  assert.equal(eqOf(routeOf(q10.request, lightTools('explain')(codexTile(lawOf(q10))))), 0.021651);
  assert.equal(eqOf(routeOf(q10.request, lightTools('explain')(withoutTier('gpt-6-sol')(codexTile(lawOf(q10)))))), 0.022354);
});

test('stage 6b S6-L13 (REVIEW-6A N6): the 5.6 rows synthesized into the owner catalogs are tiered law candidates and never bind', () => {
  // No committed owner catalog lists the 5.6 rows (they predate 6a). Each catalog gains gpt-5.6-sol (workhorse,
  // low..ultra) and gpt-5.6-luna (fast, low..max) where the stage 6b builder lists them: after the current models
  // (and 6 Sol) of their tiers. Their own prices (REVIEW-6A N8) are the rows' estimates.
  const clone = (row, model, cost) => {
    const key = 'stage6b-synth:' + model + '@' + row.effort + ':' + row.scope + ':' + row.surface;
    return {...row, model, estimated_cost_units: cost, configuration_sha256: sha(key), id: 'cfg-' + sha(key).slice(0, 32)};
  };
  const with56 = c => {
    const out = [...c.candidates];
    const sol = out.filter(row => row.quota_pool === 'openai_codex' && row.model === 'gpt-6.1-sol').map(row => clone(row, 'gpt-5.6-sol', 0.078));
    out.splice(out.map(row => row.model).lastIndexOf('gpt-6-sol') + 1, 0, ...sol);
    const luna = out.filter(row => row.quota_pool === 'openai_codex' && row.model === 'gpt-6-luna').map(row => clone(row, 'gpt-5.6-luna', 0.0042));
    out.splice(out.map(row => row.model).lastIndexOf('gpt-6-luna') + 1, 0, ...luna);
    return {...c, candidates: out, model_tiers: {...c.model_tiers, 'gpt-5.6-sol': 'workhorse', 'gpt-5.6-luna': 'fast'}};
  };
  for (const n of [6, 10, 30]) {
    const q = question(n);
    for (const [label, read] of [['recorded', c => c], ['tool_automation', lightTools('explain')], ['agentic', lightTools('action', 'execution')]]) {
      for (const [poolLabel, pools] of [['both pools', c => c], ['codex tile', codexTile]]) {
        const before = routeOf(q.request, read(pools(lawOf(q))));
        const after = routeOf(q.request, read(pools(with56(lawOf(q)))));
        assert.equal(after.route, before.route, `q${n} ${label} ${poolLabel}: the 5.6 rows bind nothing`);
        const legacy = (after.law?.candidates ?? []).filter(([key]) => key.includes(':gpt-5.6-'));
        assert.equal(legacy.length, 11, `q${n} ${label} ${poolLabel}: 6 Sol-line and 5 Luna-line law candidates`);
        assert.ok(legacy.every(([, verdict]) => verdict.startsWith('x:')), `q${n} ${label} ${poolLabel}: none admitted`);
      }
    }
  }
});

test('stage 6b: the rebuilt 6a inputs compile the shipped 6a table (all but the input digests of the re-serialized policy and profiles)', () => {
  // The 6a table as shipped (8563580b Resources/routing-law-table.json, 3afc06ad...): its content without the
  // inputs block, recorded by digest, and the evidence, price and quota inputs it names.
  const table = compileTable(inputs6a()), content = {...table};
  delete content.inputs;
  assert.equal(sha(canonical(content)), 'fe385c666a9f0029bee463adbe53c558ca76ce5e3c3dbb5649c419594077cd3a');
  assert.deepEqual([table.inputs.evidence, table.inputs.prices, table.inputs.quota],
    ['b1ef535c864af2eda6dd2abab1876553a71ce4a2ef3761a240c5bfd0e7721da6', 'edcef431e07c7f4e0063a2289453a0f6d3357d8ccbce960ca880700e1f25ace3',
     '39292329598349b9eb98eb30d0072f7786022898697b6f5014c4bf150823f173']);
});

test('stage 6b I-1 (LEAD-DECISIONS-6 S6-L6): the 116 shipped quota cells, calibration, kappa and anchors are unchanged; 66 cells are added for the Claude legacy models', () => {
  const base = compileTable(inputs6a()), now = compileTable(inputs6b()); // release 8p: 6b's own inputs
  assert.deepEqual([...new Set([...Object.keys(base), ...Object.keys(now)])].filter(key => canonical(base[key]) !== canonical(now[key])).sort(),
    ['admission', 'capability', 'inputs', 'model_groups', 'quota']);
  assert.equal(Object.keys(base.quota).length, 116);
  for (const [key, cell] of Object.entries(base.quota)) assert.equal(canonical(now.quota[key]), canonical(cell), key);
  for (const key of ['quota_calibration', 'quota_kappa', 'quota_anchors']) assert.equal(canonical(now[key]), canonical(base[key]), key);
  const added = Object.keys(now.quota).filter(key => !Object.hasOwn(base.quota, key));
  const perModel = {};
  for (const key of added) { const model = key.split(':')[1].split('@')[0]; perModel[model] = (perModel[model] ?? 0) + 1; }
  // 33 tuples x the two Claude surfaces (claude, claude-chat).
  assert.deepEqual(perModel, {'claude-fable-5': 10, 'claude-opus-5': 10, 'claude-opus-4-8': 10, 'claude-opus-4-7': 10, 'claude-opus-4-6': 8,
    'claude-sonnet-5': 10, 'claude-sonnet-4-6': 8});
  assert.ok(added.every(key => key.startsWith('claude:') || key.startsWith('claude-chat:')));
  // S6-L6 (option Q2): every added cell is token-model priced at the model's own list row; the measured cells the
  // 2026-10-29 build priced at a sibling's row (proxy:) are unmeasured, and the 9 with n >= measured_min_n say so.
  const bases = added.flatMap(key => ['answer', 'agentic'].map(shape => now.quota[key][shape].basis));
  assert.ok(bases.every(basis => basis.startsWith('token_model:')), 'never measured_*, never a sibling price');
  const skipped = added.flatMap(key => ['answer', 'agentic'].filter(shape => now.quota[key][shape].basis.includes(':unmeasured_')));
  assert.equal(skipped.length, 18, '9 proxy cells x the two surfaces');
  assert.ok(added.flatMap(key => ['answer', 'agentic'].map(shape => now.quota[key][shape].basis)).filter(b => b.includes(':unmeasured_'))
    .every(basis => /:unmeasured_(os1|owner)_proxy_claude-/.test(basis)));
});

test('stage 6b I-2 (S6-L7): the 466 shipped admission cells, tau, references, families, skills and every tolerance are unchanged; 54 legacy cells, one passing', () => {
  const base = compileTable(inputs6a()), now = compileTable(inputs6b()); // release 8p: 6b's own inputs
  const cells = t => Object.fromEntries(Object.entries(t.admission).flatMap(([tier, pools]) => Object.entries(pools)
    .flatMap(([pool, p]) => Object.entries(p.cells ?? {}).map(([key, cell]) => [tier + '|' + pool + '|' + key, cell]))));
  const A = cells(base), B = cells(now);
  assert.equal(Object.keys(A).length, 466);
  for (const [key, cell] of Object.entries(A)) assert.equal(canonical(B[key]), canonical(cell), key);
  const added = Object.keys(B).filter(key => !Object.hasOwn(A, key));
  const perModel = {};
  for (const key of added) { const model = key.split('|')[2].split('@')[0]; perModel[model] = (perModel[model] ?? 0) + 1; }
  assert.deepEqual(perModel, {'claude-opus-5': 16, 'claude-fable-5': 13, 'claude-sonnet-5': 11, 'claude-opus-4-8': 7, 'claude-opus-4-7': 3,
    'claude-opus-4-6': 2, 'claude-sonnet-4-6': 2});
  assert.deepEqual(added.filter(key => B[key].pass), ['T1|anthropic_shared|claude-fable-5@max'], 'only Fable 5 at max passes, on T1');
  for (const key of ['tau', 'references', 'families', 'skills']) assert.equal(canonical(now[key]), canonical(base[key]), key);
  assert.deepEqual([now.tau.pct.tau, now.tau.pct.n, now.tau.elo.tau, now.tau.elo.n], [1.2, 29, 6, 3]);
  // S6-L7: the legacy rows never enter rule E2's noise-floor median, so every tolerance (and its basis) is 6a's.
  const tolerances = t => Object.fromEntries(Object.entries(t.capability.tiers).flatMap(([tier, pools]) => Object.entries(pools)
    .flatMap(([pool, p]) => (p.benchmarks ?? []).map(b => [tier + '|' + pool + '|' + b.alias, canonical([b.tolerance ?? null, b.tolerance_basis ?? null])]))));
  assert.deepEqual(tolerances(now), tolerances(base));
  // Without the list, the five Claude-pool tolerances the prep found would move.
  const input = readInputs(), policy = JSON.parse(input.policy);
  delete policy.shared_estimate_excluded_models;
  const open = compileTable({...input, policy: Buffer.from(JSON.stringify(policy))});
  const moved = Object.entries(tolerances(open)).filter(([key, value]) => value !== tolerances(base)[key]).map(([key]) => key.split('|')[2]);
  assert.deepEqual([...new Set(moved)].sort(), ['FM-T4-Epoch', 'LegalRes', 'MysteryMech', 'TaxAgent', 'VibeCode']);
  assert.throws(() => compileTable({...input, policy: Buffer.from(JSON.stringify({...JSON.parse(input.policy), shared_estimate_excluded_models: ['claude-opus-4-9']}))}),
    /bad shared_estimate_excluded_models/);
});

test('stage 6b I-2 (S6-L16): the capability section is 6a\'s byte for byte for every non-legacy cell, the 186 legacy cells only added, imputed with 6a\'s relations', () => {
  const base = compileTable(inputs6a()), now = compileTable(inputs6b()); // release 8p: 6b's own inputs
  const legacy = new Set(CLAUDE_LEGACY_6B), modelOf = key => key.slice(0, key.lastIndexOf('@'));
  const withoutLegacy = t => {
    const copy = structuredClone(t.capability);
    for (const pools of Object.values(copy.tiers)) for (const p of Object.values(pools))
      for (const key of Object.keys(p.cells)) if (legacy.has(modelOf(key))) delete p.cells[key];
    return copy;
  };
  // Serialized as the table serializes it: every tier and pool's reference, benchmarks (tolerances included), the
  // efforts, the relations and every non-legacy cell are 6a's bytes.
  assert.equal(JSON.stringify(withoutLegacy(now)), JSON.stringify(base.capability));
  const legacyCells = t => Object.entries(t.capability.tiers).flatMap(([tier, pools]) => Object.entries(pools)
    .flatMap(([pool, p]) => Object.keys(p.cells).filter(key => legacy.has(modelOf(key))).map(key => tier + '|' + pool + '|' + key)));
  assert.deepEqual([legacyCells(base).length, legacyCells(now).length], [0, 186]);
  // A legacy cell is imputed with the 6a relation (W2 GDPval <- GDP.pdf-AA over 18 cells), never a refit with its own rows.
  assert.deepEqual(base.capability.relations.W2.anthropic_shared['GDPval<-GDP.pdf-AA'].n, 18);
  assert.deepEqual(now.capability.tiers.W2.anthropic_shared.cells['claude-fable-5@max'].GDPval, [1547.4219, 'x', 'GDP.pdf-AA', 18]);
  // Without the list the legacy rows join the fits (round 0 of 6b): the relations move, and so does an existing model's
  // imputed W2 value (claude-fable-5-2, the review's -0.1 % to +2.2 %).
  const input = readInputs(), policy = JSON.parse(input.policy);
  delete policy.shared_estimate_excluded_models;
  const open = compileTable({...input, policy: Buffer.from(JSON.stringify(policy))});
  assert.equal(open.capability.relations.W2.anthropic_shared['GDPval<-GDP.pdf-AA'].n, 20);
  assert.notEqual(canonical(open.capability.relations), canonical(base.capability.relations));
  const fable52 = t => Object.fromEntries(Object.entries(t.capability.tiers.W2.anthropic_shared.cells)
    .filter(([key]) => key.startsWith('claude-fable-5-2@')));
  assert.notEqual(canonical(fable52(open)), canonical(fable52(base)));
  assert.equal(canonical(fable52(now)), canonical(fable52(base)));
});

test('stage 6b S6-L16: an excluded (legacy) model contributes only its own cells: the relation fits and the benchmark set are the other rows\'', () => {
  const tau = {pct: {tau: 1.2, units: ['pct', 'pct_error']}, elo: {tau: 6, units: ['elo']}};
  const policy = {pools: {anthropic: 'anthropic_shared'}, references: {anthropic_shared: 'ref'},
    reference_efforts: {anthropic_shared: ['max']}, reference_score_inference: {rule: 'measured'},
    model_groups: {anthropic_shared: {frontier: ['ref'], standard: ['m1', 'm2', 'm3', 'm4', 'm5', 'm6', 'old', 'old2']}},
    shared_estimate_excluded_models: ['old', 'old2']};
  const line = x => ({x, z: x - 10});
  const evidence = {tiers: {T: {pools: {anthropic: {reference: 'ref',
    benchmarks: [{alias: 'x', unit_kind: 'pct', lower_better: false}, {alias: 'z', unit_kind: 'pct', lower_better: false},
      {alias: 'y', unit_kind: 'pct', lower_better: false}],
    cells: [{model: 'ref', effort: 'max', scores: line(90)}, {model: 'ref', effort: 'unspecified', scores: {y: 70}},
      ...[60, 65, 70, 75, 80].map((x, i) => ({model: 'm' + (i + 1), effort: 'high', scores: line(x)})),
      {model: 'm6', effort: 'high', scores: {x: 85}},
      {model: 'old', effort: 'high', scores: {x: 50, z: 70, y: 60}}, {model: 'old2', effort: 'high', scores: {x: 60}}]}}}}};
  const profiles = {execution_profiles: Object.fromEntries(['ref', 'm1', 'm2', 'm3', 'm4', 'm5', 'm6', 'old', 'old2'].flatMap(m =>
    ['low', 'medium', 'high', 'xhigh', 'max'].map(e => [m + '-' + e, {provider: 'claude', model: m, effort: e}])))};
  const cap = compileCapability(evidence, tau, policy, profiles), pool = cap.tiers.T.anthropic_shared;
  // y: only the excluded row scores it at a dispatchable effort (the reference's run is unlabeled), so it is not scored.
  assert.deepEqual(pool.benchmarks.map(b => b.alias), ['x', 'z']);
  assert.deepEqual(cap.relations.T.anthropic_shared['z<-x'], {target: 'z', source: 'x', n: 6, slope: 1, intercept: -10});
  assert.deepEqual(pool.cells['m6@high'].z, [75, 'x', 'x', 6]);
  assert.deepEqual(pool.cells['old2@high'].z, [50, 'x', 'x', 6], 'its own cell, imputed with the other rows\' relation');
  assert.deepEqual(pool.cells['old@high'], {x: [50, 'm'], z: [70, 'm']}, 'its own measured scores stay');
  assert.deepEqual(compileAdmission(evidence, tau, policy, cap.efforts, cap).T.anthropic_shared.published, ['x', 'z']);
  // Without the list the legacy row moves the fit, another model's fill and the benchmark set.
  const open = compileCapability(evidence, tau, {...policy, shared_estimate_excluded_models: undefined}, profiles);
  assert.deepEqual(open.tiers.T.anthropic_shared.benchmarks.map(b => b.alias), ['x', 'z', 'y']);
  assert.equal(open.relations.T.anthropic_shared['z<-x'].n, 7);
  assert.notDeepEqual(open.tiers.T.anthropic_shared.cells['m6@high'].z, [75, 'x', 'x', 6]);
  assert.throws(() => compileCapability(evidence, tau, {...policy, shared_estimate_excluded_models: ['old', 'old']}, profiles),
    /bad shared_estimate_excluded_models/);
});

test('stage 6b S6-L16: a Claude legacy model never calibrates the quota, priced or not; kappa reads its group', () => {
  const input = readInputs(), quota = JSON.parse(input.quota), policy = JSON.parse(input.policy);
  // A legacy OS-1 cell measured n >= measured_min_n at its own row (not the 2026-10-29 build's sibling price).
  const cell = quota.cells.find(c => c.source === 'os1' && c.provider === 'anthropic' && c.model === 'claude-sonnet-5' &&
    c.effort === 'medium' && c.shape === 'answer');
  cell.n = policy.measured_min_n; cell.cost_premium_median = 5; delete cell.price_basis;
  const measured = {...input, quota: Buffer.from(JSON.stringify(quota))};
  const shipped = compileTable(readInputs()), withList = compileTable(measured);
  assert.equal(canonical(withList.quota_calibration), canonical(shipped.quota_calibration));
  delete policy.shared_estimate_excluded_models;
  const open = compileTable({...measured, policy: Buffer.from(JSON.stringify(policy))});
  assert.equal(open.quota_calibration.anthropic.answer.n_cells, shipped.quota_calibration.anthropic.answer.n_cells + 1);
  // Kappa is per (plan, group, class) from its dated input: the six legacy ids in the standard group change nothing.
  assert.equal(canonical(compileTable(inputs6a()).quota_kappa), canonical(shipped.quota_kappa));
});

// ---- Release 8p (2026-12-02): gpt-5.6-sol's list price after its promotion ------------------------------------
test('release 8p: the rebuilt 6b inputs compile the shipped 6b table byte for byte', () => {
  const input = inputs6b(), bytes = canonical(compileTable(input));
  assert.equal(sha(bytes), 'e944225de0a22917b7aaf00bc56c84ccfd856866f23af3d5c75d1f69a57f8377');
  assert.equal(sha(input.prices), 'eb5ac41d1b80ec4d86f39751f78bc43df3a6358a16e3238b7f69ce7e5df29b84');
  const table = JSON.parse(bytes);
  assert.deepEqual([table.inputs.prices, table.inputs.quota], ['eb5ac41d1b80ec4d86f39751f78bc43df3a6358a16e3238b7f69ce7e5df29b84',
    '39292329598349b9eb98eb30d0072f7786022898697b6f5014c4bf150823f173']);
});

test('release 8p: only the twelve gpt-5.6-sol and Daybreak cells move, only their usd, by the list-row ratios', () => {
  // Release 7a: 8p's change is measured on the pre-7a policy and profiles; 7a's own (T-G1) is asserted below.
  const input = without8r(readInputs());
  const base = compileTable(inputs6b()), now = compileTable(without7a(input));
  const differs = (a, b) => [...new Set([...Object.keys(a), ...Object.keys(b)])].filter(key => canonical(a[key]) !== canonical(b[key])).sort();
  assert.deepEqual(differs(base, now), ['inputs', 'quota']);
  // Release 7a T-G1: the service tiers add exactly the `service_tiers` key; no quota or admission cell moves.
  const shipped = compileTable(input);
  assert.deepEqual(differs(now, shipped), ['inputs', 'service_tiers']);
  assert.deepEqual(differs(now.inputs, shipped.inputs), ['policy', 'profiles']);
  assert.deepEqual(differs(base.inputs, now.inputs), ['prices', 'quota']);
  const moved = differs(base.quota, now.quota);
  assert.deepEqual(moved, ['gpt-5.6-sol', 'gpt-daybreak-blue-latest'].flatMap(model =>
    ['high', 'low', 'max', 'medium', 'ultra', 'xhigh'].map(effort => `codex:${model}@${effort}`)).sort());
  const leaves = (value, path = '') => value !== null && typeof value === 'object'
    ? Object.entries(value).flatMap(([k, v]) => leaves(v, path + '/' + k)) : [[path, value]];
  let usd = 0;
  for (const key of moved) {
    const was = new Map(leaves(base.quota[key])), is = new Map(leaves(now.quota[key]));
    assert.deepEqual([...was.keys()], [...is.keys()], key);
    for (const [path, value] of was) {
      if (canonical(value) === canonical(is.get(path))) continue;
      assert.ok(path.endsWith('/usd'), `${key}${path}: only usd moves`);
      const ratio = is.get(path) / value;
      assert.ok(ratio >= 1.25 && ratio <= 1.5, `${key}${path}: ratio ${ratio} within the row's input (1.25) and output (1.5) ratios`);
      usd++;
    }
  }
  assert.ok(usd > 0);
});

test('release 8p: the 20261202 quota snapshot differs from 20261122 only in the two models\' costs and the Claude legacy diagnostics', () => {
  const q22 = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-quota-20261122.json'), 'utf8'));
  const q02 = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-quota-20261202.json'), 'utf8'));
  const identity = cell => canonical([cell.provider, cell.model, cell.effort, cell.shape, cell.n, cell.price_basis ?? null]);
  assert.equal(q02.cells.length, q22.cells.length);
  q22.cells.forEach((cell, i) => assert.equal(identity(q02.cells[i]), identity(cell), `cell ${i}`));
  const ours = cell => cell.model === 'gpt-5.6-sol' || cell.model === 'gpt-daybreak-blue-latest';
  const COST = /(usd|cost|pct|percent|dollar)/i;
  const LEGACY = new Set(CLAUDE_LEGACY_6B);
  let ownMoves = 0, diagnostics = new Set();
  q22.cells.forEach((was, i) => {
    const is = q02.cells[i];
    for (const field of new Set([...Object.keys(was), ...Object.keys(is)])) {
      if (canonical(was[field] ?? null) === canonical(is[field] ?? null)) continue;
      if (ours(was) && COST.test(field)) { ownMoves++; continue; }
      assert.ok(LEGACY.has(was.model) && was[field] === null && typeof is[field] === 'number',
        `cell ${i} ${was.model}@${was.effort} ${was.shape}: ${field} (only a Claude legacy diagnostic that was null may move)`);
      diagnostics.add(field);
    }
  });
  assert.ok(ownMoves > 0, 'the two models\' measured cells are re-priced');
  assert.ok(diagnostics.size <= 4, [...diagnostics].join(','));
  for (const key of new Set([...Object.keys(q22), ...Object.keys(q02)]))
    if (key !== 'cells') assert.ok(canonical(q22[key]) === canonical(q02[key]) || key === 'sources', key);
  assert.notEqual(canonical(q22.sources), canonical(q02.sources));
});

// ---- Release 8r: GPT-6.3 Astra ------------------------------------------------
test('8r T1: removing 8r inputs reproduces the shipped 8i table byte for byte', () => {
  assert.equal(sha(canonical(compileTable(without8r(readInputs())))),
    'b5e5e7f3ffd288e5a02a533769822dfc8c9620f6e0f305a3e383d2ac335372f6');
});

function* differingLeaves(before, after, path = []) {
  if (Object.is(before, after)) return;
  const kind = value => Array.isArray(value) ? 'array' : value !== null && typeof value === 'object' ? 'object' : null;
  const left = kind(before), right = kind(after);
  if ((left || right) && (left === right || before === undefined || after === undefined)) {
    const a = before ?? {}, b = after ?? {};
    const keys = [...new Set([...Object.keys(a), ...Object.keys(b)])].sort();
    if (keys.length || left === right) {
      for (const key of keys) yield* differingLeaves(Object.hasOwn(a, key) ? a[key] : undefined,
        Object.hasOwn(b, key) ? b[key] : undefined, [...path, (left ?? right) === 'array' ? Number(key) : key]);
      return;
    }
  }
  // Empty containers added or removed, and type changes, also count as differences.
  yield path;
}

test('8r T2: only input digests, Astra membership, new quota rows and the new Fast multiplier may differ', () => {
  const input = readInputs(), before = compileTable(without8r(input)), after = compileTable(input);
  const added = (a, b, key) => !Object.hasOwn(a, key) && Object.hasOwn(b, key);
  const multiplier = table => table.service_tiers.tiers.priority.multiplier;
  for (const path of differingLeaves(before, after)) {
    const [section, key, group, entry, model] = path;
    const allowed = (section === 'inputs' && path.length >= 2) ||
      (section === 'model_groups' && key === 'openai_codex' && group === 'astra' && path.length === 4 && typeof entry === 'number') ||
      (section === 'quota' && /^codex:gpt-6\.3-astra@[^@]+$/.test(key) && added(before.quota, after.quota, key)) ||
      (section === 'service_tiers' && key === 'tiers' && group === 'priority' && entry === 'multiplier' &&
        model === 'gpt-6.3-astra' && path.length === 5 && added(multiplier(before), multiplier(after), model)) ||
      // Release 8r second pass: the 6.3 Fast provenance, appended after the 2026-11-26 source entries.
      (section === 'service_tiers' && key === 'sources' && typeof group === 'number' && path.length === 4 &&
        group >= before.service_tiers.sources.length &&
        after.service_tiers.sources[group].file.startsWith('scripts/service-tier-sources-20261211/'));
    assert.ok(allowed, `unexpected 8r difference at $${path.map(part => `[${JSON.stringify(part)}]`).join('')}`);
  }
});

test('8r T3: every service-tier source of the policy is a file in the tree with the recorded sha256', () => {
  // Review note of the law step (2026-12-11): nothing compared the saved pages with the policy's entries.
  const policy = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8'));
  const sources = policy.service_tiers.sources;
  assert.ok(sources.length >= 7, 'the four 2026-11-26 pages and the three 2026-12-11 pages');
  for (const source of sources) {
    assert.match(source.file, /^scripts\/service-tier-sources-\d{8}\/[A-Za-z0-9._-]+$/, source.file);
    assert.equal(sha(readFileSync(join(ROOT, source.file))), source.sha256, source.file);
    const folder = join(ROOT, dirname(source.file));
    const listed = JSON.parse(readFileSync(join(folder, 'SOURCES.json'), 'utf8')).sources
      .find(entry => join(folder, entry.file) === join(ROOT, source.file));
    assert.ok(listed, `${source.file} is listed in its folder's SOURCES.json`);
    assert.equal(listed.sha256, source.sha256, source.file);
    assert.equal(listed.url, source.url, source.file);
    assert.equal(listed.retrieved.slice(0, 10), source.retrieved, source.file);
  }
  // The 6.3 Fast multiplier is on the saved pricing page, and the page lists no Ultrafast row for the model.
  const pricing = readFileSync(join(ROOT, 'scripts/service-tier-sources-20261211/learn.chatgpt.com_docs_pricing.md'), 'utf8');
  const rows = pricing.split('\n').filter(line => /^\|\s*GPT-6\.3 Astra\s*\|/.test(line));
  assert.equal(rows.length, 1, 'one speed-multiplier row names GPT-6.3 Astra');
  assert.deepEqual(rows[0].split('|').slice(1, -1).map(cell => cell.trim()), ['GPT-6.3 Astra', '2x', '2x']);
  assert.equal(policy.service_tiers.tiers.priority.multiplier['gpt-6.3-astra'], 2);
  assert.ok(!Object.hasOwn(policy.service_tiers.tiers.ultrafast?.multiplier ?? {}, 'gpt-6.3-astra'));
});
