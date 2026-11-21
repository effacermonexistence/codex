#!/usr/bin/env node
/** OS-1 build 447 (DESIGN-8): replay a recorded corpus under the routing law
 * and compare it with build 446 and with all-reference, in real quota (pool
 * units: claude_week = % of the Claude weekly pool, codex_week = % of one Codex Pro weekly
 * pool). Zero quota: no provider, model or network; Core's own route
 * computation only.
 *
 *   node scripts/routing-law-replay.mjs --catalogs <sw446c.json> --routes446 <r446c.json> [--intents <intents.json>]
 *     [--rows <out.json>] [--remaining anthropic_shared=0.11,openai_codex=0.6 | --pools <pools.json>]
 *     [--owner-table <out.json> --extras <extras.json>]
 *   node scripts/routing-law-replay.mjs --catalogs <sw446c.json> --routes446 <r446c.json> --intents <intents.json> --extras <extras.json> --owner-fixture <out.json>
 *
 * `catalogs`: the build 446 harness rows (Swift-built catalogs, each with the
 * local model's recorded reading). Under the law each catalog carries what
 * the build 447 host sends instead: no capability routes, `routing_law` with
 * the recorded raw reading (plus the intent reading from `intents`, an
 * {index: "self_test"|"other"} map of live local intent calls) and the
 * owner's reference words (`reference_request`: Swift
 * RequestProfile.ownerAsksForReference, mirrored here from the Swift source's
 * own term and pattern lists), and the local row whenever the law may answer
 * locally (the same rule as Swift RCCNativeCatalogBuilder.lawMayAnswerLocally:
 * the reading alone; Core decides by the node's scope). Permissions (owner
 * scope, chat lane, profile) are unchanged: they are build 446's.
 *
 * Three arms per request, on the same catalog and headroom:
 *  - law447: the law;
 *  - build446: the recorded build 446 catalog (no routing_law);
 *  - all_reference: the law restricted to the pool references (the owner's
 *    reference words on every request: family P, the cheapest admissible pool
 *    reference at the same exchange). The calculator and the ask-back stay
 *    free in this arm too (the conservative baseline: it only makes
 *    all-reference cheaper).
 *
 * Headroom (`--remaining` or `--pools`, else the catalogs' recorded 0.6 for both
 * pools with no reset data): `--pools` is scripts/routing-law-pools.mjs output
 * (the pools' real rate-limit state from local files); its windows are carried
 * as routing_law.pools, shifted to each catalog's clock (the same share of
 * every window still to run), every row of a pool gets the pool's remaining
 * share, and an exhausted pool's rows are dropped, as the host's catalog
 * builder excludes them (quota_zero), in every arm.
 *
 * Each route is priced in REAL pool units, never summed 1:1, on three bases:
 *  - start: Q of the bound row for the request's cost shape (the law
 *    receipt's: the family's, agentic for a writer that does work);
 *  - draw: start + p_fail x Q(escalation target) for a laddered route, charged
 *    to the target's pool (the build's mechanics: a reference or a writer
 *    never escalates); p_fail per the corrected law (lawPFail: a row with a
 *    ladder inherits its reference's p_fail for the family; the local row and
 *    446's graded rows below their reference are priced the same way);
 *  - law_model: the law's own E[Q] accounting (round 2 of the 448 review, C,
 *    one pricing): the draw plus, for a writer below the reference (it binds
 *    no ladder), p_fail x Q(its own pool's reference), the next step the law
 *    prices and the runtime does not run; a reference adds nothing (the top
 *    of the frontier; 448 charged it a self-repair that never runs). Every law
 *    route's receipt E[Q] is checked against its priced law_model at the
 *    prior, and the writer gap (law_model above draw) is reported per family
 *    (summary eq_vs_draw).
 * A route admitted by a deterministic verifier (build 448, form a) draws no
 * check; with the local model's recorded draft of the request (`--drafts`,
 * the owner fixture's local_draft; zero quota, deterministic at temperature
 * 0) it is priced by Core's actual verdict on that draft (review of 448:
 * never by its prior p_fail where the outcome is known); otherwise by its
 * p_fail. Every summary also reports the gate at the prior (gate_modeled),
 * the law's per-family draw against all-reference, where F1 small talk goes
 * (local, a reference, a non-reference cloud row) and the realized verdicts.
 * Each basis is also priced at the exchange of the headroom (Core
 * lawPoolPrice): a relative index (pool units x that headroom's instantaneous
 * rate), not quota spent.
 *
 * The release gate (DESIGN-8 447, reviews of 447 and 448, gateOf): in both
 * pools' real units the law costs less than 446 and less than all-reference
 * (the objective only: Astra starts and, round 5 of 449, the hand-labeled
 * constraint report are reported, never gating; the law holds the
 * constraint itself in expectation at every route), judged
 *  - priced at a DERIVED exchange only (every pool's rate from a fresh
 *    observed window): the recorded catalogs' 0.6 / 0.6 with no reset data
 *    price both pools 1 / 0.6, the 1:1 sum, and are NO_DERIVED_EXCHANGE;
 *  - on both bases, draw (what 447 draws) and law_model (the E[Q] the argmin
 *    minimizes);
 *  - across headroom regimes (`--regimes`, scripts/routing-law-gate-regimes.json:
 *    fixed states plus, with `--pools`, the real state and the real Claude
 *    state with the owner's open Codex account-week), PASS only when every
 *    regime passes; per pool (no exchange at all), the break-even exchange
 *    and Astra starts per family are reported beside every verdict.
 *   node scripts/routing-law-replay.mjs ... --regimes <regimes.json> [--pools <pools.json>] [--out <sweep.json>] [--fail-on-gate yes]
 *   node scripts/routing-law-replay.mjs --owner-gate <owner fixture> --regimes <regimes.json>   (the build's gate) */
import {readFileSync, writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {dirname, join} from 'node:path';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const core = await import(pathToFileURL(join(ROOT, 'Resources/openclaw-os1-bridge/rcc-runtime.mjs')).href);
const {hostPlan, resolveRoutePlan, deliveryBasisOf, hostContextFingerprint, zeroModelArithmetic, configureLocalModel,
  routingLawTable, lawFamily, lawQuota, lawPFail, lawScreenPFail, lawAskBack, lawCheckIn, lawPoolPrice, lawRowRate, lawKappa, dispatchable,
  lawDeterministicCheck, lawDeterministicVerifier, lawSkills, lawEvidence, lawReferenceSuccess, ROUTING_LAW_TABLE_SHA256} = core;
configureLocalModel(process.env.LOCAL_MODEL ?? 'qwen3.5:9b');
const sha = text => createHash('sha256').update(text).digest('hex');
// Release 3b: an Astra start is a route on any model of the Codex pool's 'astra' group (policy model_groups:
// gpt-6-astra, gpt-6.2-astra), never the literal 'gpt-6-astra' (a new Astra is counted the same way).
const ASTRA_MODELS = (() => {
  const groups = JSON.parse(readFileSync(join(ROOT, 'scripts/routing-law-policy.json'), 'utf8')).model_groups?.openai_codex?.astra ?? ['gpt-6-astra'];
  return new Set(groups);
})();
const isAstra = route => typeof route === 'string' && /^[^:]+:([^@]+)@/.test(route) && ASTRA_MODELS.has(/^[^:]+:([^@]+)@/.exec(route)[1]);
// The local reader's prompt version (Swift LocalRequestClassifier.promptVersion).
const LOCAL_PROMPT_VERSION = /public static let promptVersion = "([^"]+)"/.exec(readFileSync(join(ROOT,
  'Sources/OS1Context/LocalRequestClassifier.swift'), 'utf8'))?.[1] ?? 'unknown';

function options(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 2) out[argv[i].replace(/^--/, '')] = argv[i + 1];
  return out;
}
export const POOL_UNIT = Object.freeze({anthropic_shared: 'claude_week', openai_codex: 'codex_week', none: 'local'});
const POOLS = ['anthropic_shared', 'openai_codex'];
const EFFORT_ORDER = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'];

// The host's reference words (Swift RequestProfile.asksForReference): its
// fixed terms and its patterns, read from the Swift source itself so the
// replay never keeps its own copy. A replay approximation only (JS regular
// expressions on the same NFC-lowercased text); the host is the authority.
const PROFILE_SWIFT = readFileSync(join(ROOT, 'Sources/OS1Context/RequestProfile.swift'), 'utf8');
const QUALITY_TERMS = JSON.parse(/static let qualityRequestTerms = (\[[^\]]*\])/.exec(PROFILE_SWIFT)[1]);
const REFERENCE_PATTERNS = [.../static let referenceRequestPatterns = \[([\s\S]*?)\n {4}\]/.exec(PROFILE_SWIFT)[1]
  .matchAll(/#"([\s\S]*?)"#/g)].map(match => new RegExp(match[1], 'u'));
export function asksForReference(request) {
  const lower = request.normalize('NFC').toLowerCase();
  const escape = term => term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return QUALITY_TERMS.some(term => /^[\x00-\x7f]*$/.test(term) ?
    new RegExp('(?<![A-Za-z0-9])' + escape(term) + '(?![A-Za-z0-9])').test(lower) : lower.includes(term)) ||
    REFERENCE_PATTERNS.some(pattern => pattern.test(lower));
}
/** Swift RequestProfile.ownerAsksForReference: the reference words, unless the
 * local reading cleared them as the owner's own thinking (a floor is never
 * clearable, so a cleared rule is never a floor). */
export function ownerAsksForReference(request, profile) {
  return asksForReference(request) && !(profile?.signals ?? []).includes('soft_cleared_quality');
}

export function lawCatalog(row, intent = null) {
  const catalog = structuredClone(row.catalog);
  delete catalog.capability_routes;
  const answer = row.receipt?.outcome === 'adopted' ? row.receipt.answer : null;
  // Build 449: a live reading under the law carries its own intent call's
  // answer; an older recorded one takes it from the intents map. Review of
  // 449: and the skills call's skills (RoutingLaw.catalogLaw's mirror), when
  // the reading has them.
  intent ??= answer?.intent ?? null;
  const reading = answer ? {task_type: answer.task_type, difficulty: answer.difficulty, needs_tools: answer.needs_tools,
    domain: answer.domain ?? 'general', ...(intent ? {intent} : {}),
    ...(Array.isArray(answer.skills) && answer.skills.length ? {skills: answer.skills} : {})} : null;
  catalog.routing_law = {schema: 1, policy: 'law_447', table_sha256: ROUTING_LAW_TABLE_SHA256,
    reader: reading ? 'local_llm:' + (row.receipt.model ?? 'qwen3.5:9b') : 'none', reading,
    reference_request: ownerAsksForReference(row.request, catalog.request_profile)};
  const local = reading && reading.needs_tools === 'none' && reading.difficulty === 'light';
  if (local && !catalog.candidates.some(c => c.surface === 'local')) {
    const at = Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0));
    catalog.candidates.push({account_id: 'os1-local', allowed_paths: [], availability: 'available',
      availability_observed_at_ms: at, availability_valid_until_ms: at + 120000,
      configuration_sha256: sha('os1-fixture-local-row'), effort: 'none', estimated_cost_units: 0,
      id: 'cfg-' + sha('os1-fixture-local-row').slice(0, 32), model: 'qwen3.5:9b', permission_profile: 'read_only',
      quality_state: 'policy_admitted', quota_observed_at_ms: null, quota_pool: 'none', quota_remaining_fraction: null,
      quota_valid_until_ms: null, scope: 'read_only', surface: 'local', tools: [], transport: 'local'});
  }
  return catalog;
}

function taskOf(request, catalog) {
  const policyText = 'fixture policy';
  const host = {workspace: '/tmp/rcc-cls-run', context: null, provider_preference: 'auto',
    codex_session_id: null, claude_session_id: null, require_read_only: false, owner_policy: null};
  return {schema: 1, task_id: catalog.task_id, request, request_sha256: catalog.request_sha256, objective: request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(catalog.routing_intent_v2 === undefined ? {} : {routing_intent_policy_version: catalog.routing_intent_v2.version})};
}
/** The replay's clock for a catalog: just after its newest observation. */
export function clockOf(catalog) {
  return Math.max(...catalog.candidates.map(c => c.availability_observed_at_ms ?? 0)) + 1;
}

/** One request's route: calculator, ask-back, local check-in (owner order
 * 2026-11-04), or Core's bound row. */
export function routeOf(request, catalog) {
  const exact = zeroModelArithmetic(request);
  if (exact !== null) return {route: 'calculator:' + exact, kind: 'calculator', candidate: null};
  const task = taskOf(request, catalog);
  const ask = catalog.routing_law ? lawAskBack(task, catalog) : null;
  if (ask) return {route: 'local:ask_back', kind: 'ask_back', candidate: null, law: ask.receipt};
  const checkIn = catalog.routing_law ? lawCheckIn(task, catalog) : null;
  if (checkIn) return {route: 'local:check_in', kind: 'check_in', candidate: null, law: checkIn.receipt};
  const plan = hostPlan(task, catalog);
  const at = clockOf(catalog);
  const {decisions, routes} = resolveRoutePlan(plan, task, catalog, at);
  const id = plan.final_node_id ?? plan.nodes[0].id;
  const decision = decisions[id], route = routes[id];
  const candidate = catalog.candidates.find(c => c.id === decision.resolved_candidate_id);
  return {route: `${candidate.surface}:${candidate.model}@${candidate.effort}`, kind: route.kind, candidate,
    ladder: route.ladder ?? null, scope: plan.nodes[0].scope, law: route.law ?? null,
    basis: deliveryBasisOf({routeClass: decision.route_class, routeKind: route.kind, ladder: route.ladder ?? null,
      reason: decision.reason}), reason: decision.reason};
}

/** A catalog at a headroom setting: null or {kind: 'recorded'} (as recorded),
 * {kind: 'remaining', remaining: {pool: share}} or {kind: 'pools', pools,
 * generated_at_ms} (routing-law-pools.mjs output, shifted to this catalog's
 * clock; the law arm carries it as routing_law.pools). An exhausted pool's
 * rows are dropped (the host's quota_zero exclusion). */
export function atHeadroom(catalog, headroom = null) {
  if (!headroom || headroom.kind === 'recorded') return catalog;
  let remaining = headroom.remaining ?? {}, pools = null;
  if (headroom.kind === 'pools') {
    const shift = clockOf(catalog) - headroom.generated_at_ms;
    pools = Object.fromEntries(POOLS.map(pool => {
      const state = headroom.pools[pool] ?? null;
      return [pool, state === null ? null : {...state, observed_at_ms: state.observed_at_ms + shift, valid_until_ms: state.valid_until_ms + shift,
        windows: state.windows.map(w => ({...w, resets_at_ms: w.resets_at_ms + shift}))}];
    }));
    remaining = Object.fromEntries(Object.entries(pools).filter(([, state]) => state !== null)
      .map(([pool, state]) => [pool, Math.min(...state.windows.filter(w => !w.applies_to).map(w => Math.max(0, 1 - w.used_percent / 100)))]));
  }
  const out = {...catalog, candidates: catalog.candidates
    .filter(row => !(Object.hasOwn(remaining, row.quota_pool) && remaining[row.quota_pool] <= 0))
    .map(row => Object.hasOwn(remaining, row.quota_pool) ? {...row, quota_remaining_fraction: remaining[row.quota_pool]} : row)};
  if (pools && catalog.routing_law) out.routing_law = {...catalog.routing_law, pools};
  return out;
}
/** Back-compatible: every row of a pool at the given remaining share. */
export function atRemaining(catalog, remaining = null) {
  return remaining ? atHeadroom(catalog, {kind: 'remaining', remaining}) : catalog;
}

/** Each pool's derived exchange on a (law) catalog at its clock, as Core
 * prices it (lawPoolPrice over the pool's dispatchable rows). */
/** A row's weekly-share accounting and price path. Rates remain per-row even
 * inside one pool (Fable and Plus can bind different windows). */
export function planWeekRate(catalog, table, candidate, at, remaining = null) {
  const row = lawRowRate(catalog, table, candidate, at, remaining);
  const k = lawKappa(table, row.plan, row.group, 'all/10080')?.k ?? null;
  const state = catalog?.routing_law?.pools?.[candidate.quota_pool];
  const paceCatalog = {routing_law: {pools: state ? {[candidate.quota_pool]: {...state, observed_at_ms: at, valid_until_ms: at + 1,
    windows: state.windows.map(w => ({...w, used_percent: 50, resets_at_ms: at + w.window_minutes * 30000}))}} : {}}};
  const pace = lawRowRate(paceCatalog, table, candidate, at, null);
  return {...row, week_kappa: k, week_rate: k && Number.isFinite(row.rate) ? row.rate / k : null,
    pace_week_rate: k && Number.isFinite(pace.rate) ? pace.rate / k : null};
}
export function ratesOf(catalog, table = routingLawTable()) {
  const at = clockOf(catalog), remaining = {};
  const out = Object.fromEntries(POOLS.map(pool => {
    const shares = catalog.candidates.filter(c => c.quota_pool === pool && dispatchable(c, null, at) &&
      typeof c.quota_remaining_fraction === 'number').map(c => c.quota_remaining_fraction);
    remaining[pool] = shares.length ? Math.min(...shares) : null;
    return [pool, lawPoolPrice(catalog, pool, at, remaining[pool])];
  }));
  out.rows = Object.fromEntries(catalog.candidates.map(c => [c.id, planWeekRate(catalog, table, c, at, remaining[c.quota_pool])]));
  return out;
}

/** The repair step a route's failures would take (correction 1's law model):
 * its ladder's reference; a reference itself; any other bound row (a writer,
 * a capability writer) its own pool's reference row, highest dispatch effort. */
function repairOf(result, catalog, table) {
  const c = result.candidate;
  if (result.ladder?.reference_candidate_id) return catalog.candidates.find(row => row.id === result.ladder.reference_candidate_id) ?? null;
  if (result.kind === 'reference' || c.model === table.references[c.quota_pool]) return c;
  return catalog.candidates.filter(row => row.quota_pool === c.quota_pool && row.model === table.references[c.quota_pool] &&
    row.scope === c.scope).sort((a, b) => EFFORT_ORDER.indexOf(b.effort) - EFFORT_ORDER.indexOf(a.effort))[0] ?? null;
}
/** The structural-screen p_fail Core charges a laddered read-only row
 * (round 3 of the 448 review, lead decision 2: the runtime escalates such a
 * row only on its structural screen): a pool reference and the local row
 * their own estimate; any other row starts from its OWN pool's listed
 * reference's screen rate (Core lawScreenPFail; no tier gap is priced); a law
 * row admitted by evidence on the request, its evidenced p_screen (review 1
 * of round 5, D5: Core's receipt). Build 446's graded and capability ladders
 * (the rollback arm, no law evidence) keep the reference's screen rate. */
export function pFailOf(result, catalog, table) {
  const c = result.candidate;
  // Review 1 of round 5 (lead decision D5): a law row admitted by evidence on
  // this request (benchmark evidence, a parity audit, the owner's judging)
  // escalates at its EVIDENCED p_screen (Core's receipt `screen`: the prior's
  // mean its evidenced expected failure, its screened attempts moving it), as
  // Core priced its E[Q].
  if (result.law?.screen?.basis === 'evidenced_expected_failure' && Number.isFinite(result.law.screen.p) &&
      result.law.argmin === c.surface + ':' + c.model + '@' + c.effort)
    return Math.min(1, result.law.screen.p);
  // Round 5 of the 448 review: a local row admitted with evidence below a
  // runnable reference (form c) starts from its target's screen rate, as Core
  // prices it (lawScreenPFail with the target: its ladder's reference).
  if (c.surface === 'local' && result.ladder?.reference_candidate_id && !result.ladder.verifier) {
    const target = catalog.candidates.find(row => row.id === result.ladder.reference_candidate_id) ?? null;
    return Math.min(1, lawScreenPFail(table, c, target));
  }
  if (c.surface === 'local' || result.kind === 'reference' || c.model === table.references[c.quota_pool]) return lawScreenPFail(table, c);
  const own = catalog.candidates.filter(row => row.quota_pool === c.quota_pool && row.model === table.references[c.quota_pool] &&
    row.scope === c.scope).sort((a, b) => EFFORT_ORDER.indexOf(b.effort) - EFFORT_ORDER.indexOf(a.effort))[0] ??
    repairOf(result, catalog, table);
  return Math.min(1, lawScreenPFail(table, c, own ?? null));
}
/** A bound route's real draws per pool on the three bases (see the header).
 * `realized` (review of 448): {request, draft, output_tokens} of the local
 * model's recorded draft of this request (zero quota, deterministic at
 * temperature 0): a route admitted by a deterministic verifier is then priced
 * by Core's actual verdict on that draft (pass: no escalation; fail: the step
 * its failure class takes), never by its prior p_fail. */
export function priceRoute(result, catalog, shape, table = routingLawTable(), family = null, reading = null, realized = null) {
  const zero = () => ({claude_week: 0, codex_week: 0, priced: 0, components: [], priced_by_pool: {anthropic_shared: 0, openai_codex: 0}});
  const out = {pool: 'none', q: 0, start: zero(), draw: zero(), law_model: zero(), unpriced: false, p_fail: 0};
  if (!result.candidate) return out;
  const c = result.candidate, rates = ratesOf(catalog, table);
  const usdOf = (row, sh) => lawQuota(table, row, sh, catalog)?.usd ?? null;
  const rateOf = row => rates.rows[row.id];
  const weekOf = row => {
    const rate = rateOf(row);
    return lawKappa(table, rate.plan, rate.group, 'all/10080')?.k ?? null;
  };
  const add = (bases, row, usd) => {
    if (row.quota_pool === 'none' || usd === 0) return;
    const rate = rateOf(row), week = weekOf(row);
    if (usd === null || !Number.isFinite(rate?.rate)) { out.unpriced = true; return; }
    for (const basis of bases) {
      // A plan with no weekly conversion cannot report an invented week share.
      const unit = POOL_UNIT[row.quota_pool];
      if (week === null) out[basis][unit] = null;
      else if (out[basis][unit] !== null) out[basis][unit] += usd * week;
      out[basis].components.push({q: week === null ? null : usd * week,
        rate: {rate: rate.week_rate, pace_rate: rate.pace_week_rate, basis: rate.basis, ttr: rate.binding?.ttr, window_minutes: rate.binding?.minutes}});
      out[basis].priced += usd * rate.rate;
      out[basis].priced_by_pool[row.quota_pool] += usd * rate.rate;
    }
  };
  const usd = usdOf(c, shape);
  out.pool = c.quota_pool; out.usd = usd;
  if (usd === null) return {...out, q: null, unpriced: true};
  out.q = c.quota_pool === 'none' ? 0 : weekOf(c) === null ? null : usd * weekOf(c);
  add(['start', 'draw', 'law_model'], c, usd);
  const check = result.ladder?.verifier;
  if (check?.kind === 'deterministic') {
    const recordedStep = check.escalation ?? null;
    const stepRow = recordedStep ? catalog.candidates.find(r => r.id === recordedStep.candidate_id || `${r.surface}:${r.model}@${r.effort}` === recordedStep.key) : null;
    const step = recordedStep && stepRow ? {...recordedStep, q_answer: usdOf(stepRow, shape), q_repair: usdOf(stepRow, 'det_repair')} : recordedStep;
    let draws = 0, verdict = null;
    if (realized && c.surface === 'local' && typeof realized.draft === 'string') {
      verdict = lawDeterministicCheck(check.id, realized.request, realized.draft,
        Number.isSafeInteger(realized.output_tokens) ? {output_tokens: realized.output_tokens} : null, check.draft_max_tokens ?? 512);
      draws = verdict.passed || !step ? 0 : verdict.failures.includes('empty') || step.mode === 'answer' ? step.q_answer : step.q_repair;
      out.p_fail = verdict.passed ? 0 : 1;
    } else {
      out.p_fail = check.p_fail;
      draws = step ? (check.classes?.repair ?? 0) * (step.mode === 'answer' ? step.q_answer : step.q_repair) + (check.classes?.full ?? 0) * step.q_answer : 0;
    }
    out.det = {verifier: check.id, via: step ? (verdict && !verdict.passed && verdict.failures.includes('empty') ? 'full_answer' :
      step.mode === 'answer' ? 'answer_within_family' : 'repair_within_family') : 'hold_draft_withheld', key: step?.key ?? null,
      q: draws, basis: verdict ? 'realized' : 'modeled', ...(verdict ? {passed: verdict.passed, failures: verdict.failures} : {})};
    if (step) {
      const row = catalog.candidates.find(r => r.id === step.candidate_id || `${r.surface}:${r.model}@${r.effort}` === step.key);
      if (row) add(['draw', 'law_model'], row, draws); else out.unpriced = true;
    }
    return out;
  }
  if (check?.kind === 'revas_check') {
    const judge = catalog.candidates.find(row => row.id === check.candidate_id);
    if (!judge) return {...out, unpriced: true};
    const qv = usdOf(judge, 'verify'), qr = usdOf(judge, 'repair'), qa = usdOf(judge, shape);
    if ([qv, qr, qa].includes(null)) return {...out, unpriced: true};
    const p = lawPFail(table, c, family), ps = Math.min(1, lawScreenPFail(table, c, null));
    out.p_fail = p; out.check = {judge: judge.id, q_verify: qv, q_repair: qr, q_answer: qa, p_screen: ps};
    add(['start'], judge, qv);
    add(['draw', 'law_model'], judge, (1 - ps) * (qv + p * qr) + ps * qa);
    return out;
  }
  out.p_fail = pFailOf(result, catalog, table);
  const reference = result.kind === 'reference' || c.model === table.references[c.quota_pool];
  const laddered = Boolean(result.ladder?.reference_candidate_id);
  const repair = laddered ? catalog.candidates.find(row => row.id === result.ladder.reference_candidate_id) : reference ? null : repairOf(result, catalog, table);
  if (repair) add(laddered ? ['draw', 'law_model'] : ['law_model'], repair, out.p_fail * (usdOf(repair, shape) ?? 0));
  return out;
}

function addTo(total, priced) {
  for (const basis of ['start', 'draw', 'law_model']) {
    for (const unit of ['claude_week', 'codex_week']) total[basis][unit] = total[basis][unit] === null || priced[basis][unit] === null ? null : total[basis][unit] + priced[basis][unit];
    total[basis].priced += priced[basis].priced;
    for (const pool of POOLS) total[basis].priced_by_pool[pool] += priced[basis].priced_by_pool[pool];
  }
}
const emptyTotals = () => Object.fromEntries(['start', 'draw', 'law_model'].map(b => [b, {claude_week: 0, codex_week: 0, priced: 0,
  priced_by_pool: {anthropic_shared: 0, openai_codex: 0}}]));
const r4 = value => Number.isFinite(value) ? Math.round(value * 1e4) / 1e4 : value === Infinity ? 'infinite' : value;

/** One request on the three arms at a headroom setting. */
export function armsOf(row, intent, headroom = null, table = routingLawTable()) {
  // Round 3 of the 448 review (lead decision 7): the law arms may read the
  // corpus catalogs the CURRENT host builds (`law_catalog`: the recorded
  // readings recombined under this build's Swift, --law-catalogs); build
  // 446's arm keeps its recorded catalog.
  // Build 449: a law catalog row carries its own live reading (prompt
  // v4_dom2_sub2_int1, `law_receipt`): the law arms read it, with its own
  // intent call's answer (never an older recorded intent).
  const lawRow = row.law_catalog ? {...row, catalog: row.law_catalog, ...(row.law_receipt ? {receipt: row.law_receipt} : {})} : row;
  const law = atHeadroom(lawCatalog(lawRow, row.law_receipt ? row.law_receipt.answer?.intent ?? null : intent), headroom);
  const b446 = atHeadroom(row.catalog, headroom);
  const attempt = (request, catalog) => {
    try { return routeOf(request, catalog); } catch (error) { return {route: 'core_error:' + error.message, candidate: null, error: true}; }
  };
  const mine = attempt(row.request, law);
  const theirs = attempt(row.request, b446);
  const allRef = ['calculator', 'ask_back', 'check_in'].includes(mine.kind) ? mine :
    attempt(row.request, {...law, routing_law: {...law.routing_law, reference_request: true}});
  // The law's family (P for the owner's reference words) and the cost shape
  // the law priced the request with (the same work for every arm).
  // A route that cannot bind (every pool exhausted) carries no receipt: its
  // family is still the law's admission family (P for the owner's reference
  // words, Core lawAdmission), never the bare reading's.
  const family = mine.law?.family ?? (law.routing_law.reference_request === true ||
    law.request_profile?.signals?.includes('quality_request') === true ? 'P' : lawFamily(law.routing_law.reading, table));
  const shape = mine.law?.shape ?? table.families[family]?.shape ?? 'answer';
  const rates = ratesOf(law, table);
  const price = (result, catalog, realized = null) => result.error ? {pool: 'none', q: null, unpriced: true, start: {claude_week: 0, codex_week: 0, priced: 0, priced_by_pool: {anthropic_shared: 0, openai_codex: 0}},
    draw: {claude_week: 0, codex_week: 0, priced: 0, priced_by_pool: {anthropic_shared: 0, openai_codex: 0}}, law_model: {claude_week: 0, codex_week: 0, priced: 0, priced_by_pool: {anthropic_shared: 0, openai_codex: 0}}, p_fail: 0} : priceRoute(result, {...catalog, routing_law: law.routing_law}, shape, table, family,
      law.routing_law.reading, realized);
  // Review of 448: a recorded local draft prices the law's det route by its
  // actual verdict (law447); the prior-expected price is kept beside it.
  const realized = row.local_draft ? {request: row.request, ...row.local_draft} : null;
  // Review of round 3: whether the law arms read a different catalog from
  // build 446's (the current host's intents and profile signals), reported
  // with the draws on those rows so the population difference is visible.
  const routingFacts = c => JSON.stringify(['routing_intent_v2', 'request_profile', 'request_class', 'owner_scope']
    .map(key => c?.[key] ?? null));
  const catalogDiffers = Boolean(row.law_catalog) && routingFacts(row.law_catalog) !== routingFacts(row.catalog);
  return {family, shape, rates, law, reading: law.routing_law.reading, catalog_differs: catalogDiffers,
    arms: {law447: {result: mine, priced: price(mine, law, realized)}, build446: {result: theirs, priced: price(theirs, b446)},
      all_reference: {result: allRef, priced: price(allRef, law)}, law447_modeled: {result: mine, priced: price(mine, law)}}};
}

/** Review of 449 (DESIGN-9 section 2, the constraint half of the objective:
 * P(success | chosen) >= P(success | reference) - tau on THIS request's
 * skills and band): whether the row the law DREW gives the reference's
 * result on the request's HAND-LABELED DESIGN-9 reading (the fixture's
 * labels, written independently of the local reader: a misread that
 * downgrades the route lowers its cost and so can only help the cost half;
 * this half catches it). {ok, why}: ok true, false, or null (unjudged: a
 * subjective request answered by a non-reference cloud row, which the
 * owner's prior does not cover; reported, never gating). A pool reference
 * always gives its own result; the calculator and the ask-back are exact
 * zero-model paths; a REVAS verified start delivers what its judge accepts,
 * so its judge is checked; every other row by Core lawEvidence on the
 * labeled tiers at the labeled band. Round 5 of 449: also the labeled
 * deficit in tau units (`deficit`: clamped at 0; review 1, D4: a residual gap the
 * reference's success there; null when unjudged), the gate's report. Pure. */
export function constraintOf(result, labeled, table = routingLawTable()) {
  if (!labeled) return null;
  const route = result?.route ?? '';
  if (labeled.kind === 'ask_back') return {ok: result.kind === 'ask_back', why: result.kind === 'ask_back' ? 'ask_back' : 'not_ask_back:' + route};
  // Owner order 2026-11-04: a liveness check is answered by the local check-in.
  if (labeled.kind === 'check_in') return {ok: result.kind === 'check_in', why: result.kind === 'check_in' ? 'check_in' : 'not_check_in:' + route};
  if (labeled.kind === 'calculator' && result.kind === 'calculator') return {ok: true, why: 'calculator'};
  // R9 (17c): a declared successor standing in for its pool reference (its
  // route receipt says reference_served_by_...) is the bar, as Core treats it.
  const standIn = model => /(^|;)reference_served_by_/.test(result?.reason ?? '') &&
    Object.values(table.reference_succession ?? {}).some(e => (e.successors ?? []).some(x => x.model === model));
  const reference = (model, effort) => Object.entries(table.references).some(([pool, ref]) =>
    (ref === model || standIn(model)) && (table.reference_efforts?.[pool] ?? []).includes(effort));
  const split = key => {
    const at = key.lastIndexOf('@'), colon = key.indexOf(':');
    return colon < 0 || at < colon ? null : {surface: key.slice(0, colon), model: key.slice(colon + 1, at), effort: key.slice(at + 1)};
  };
  const row = split(route);
  if (labeled.kind === 'subjective') {
    if (row?.surface === 'local' && result.law?.owner) return {ok: true, why: 'owner_judged_local', deficit: 0};
    if (row && reference(row.model, row.effort)) return {ok: true, why: 'reference', deficit: 0};
    return {ok: null, why: 'unjudged:' + route, deficit: null};
  }
  const label = labeled.kind === 'calculator' ? {band: 'light', skills: ['math'], task_type: 'explain', needs_tools: 'none'} : labeled;
  const reading = {task_type: label.task_type, difficulty: label.band, needs_tools: label.needs_tools, domain: 'general',
    skills: label.skills};
  const tiers = [];
  for (const {skill, variant} of lawSkills(table.skills, reading, {agentic: result.law?.shape === 'agentic'}))
    for (const tier of table.skills.skills[skill].variants[variant][label.band] ?? []) if (!tiers.includes(tier)) tiers.push(tier);
  // Round 5 of 449: the labeled deficit in tau units (clamped at 0; a gap of
  // evidence, or no row bound, the reference's success there: a total
  // failure, Core lawReferenceSuccess).
  const tau = table.tau?.pct?.tau;
  const total = pool => Math.min(100 / tau, 100 * lawReferenceSuccess(table, label.band, tiers, null, pool) / tau);
  if (!tiers.length) return {ok: false, why: 'no_labeled_tier', deficit: 100 / tau};
  let judged = row;
  if (row?.surface === 'local') {
    const judge = result.law?.revas?.judge ?? null;
    if (judge === null) return {ok: false, why: 'local_without_judge:' + tiers.join('+'), deficit: total(null)};
    judged = split(judge);
  }
  if (judged === null) return {ok: false, why: 'unbound:' + route, deficit: total(null)};
  if (reference(judged.model, judged.effort)) return {ok: true, why: (row.surface === 'local' ? 'judge_' : '') + 'reference', deficit: 0};
  const pool = judged.surface === 'codex' ? 'openai_codex' : 'anthropic_shared';
  const evidence = lawEvidence(table, tiers, pool, judged.model, judged.effort, null, {band: label.band});
  // Review 1 of round 5 (D4): the label's scored deficit after section 4.3's
  // fill; only a residual gap is the total. Lead decision D-A (2026-11-17):
  // a pass/fail report, so the admission size (a deficit within its
  // benchmark's published noise floor as its share of the floor, one beyond
  // it in unit tau), as Core admits.
  const worst = Number.isFinite(evidence.admission_worst) ? evidence.admission_worst : evidence.worst;
  const deficit = evidence.form === 'b' ? Math.max(0, worst) : evidence.residual === true || !Number.isFinite(worst) ?
    total(pool) : Math.min(total(pool), Math.max(0, worst));
  return {ok: evidence.form === 'b', why: (row.surface === 'local' ? 'judge ' : '') + label.band + ' ' + tiers.join('+') + ' ' +
    evidence.tiers.map(([tier, state, detail]) => tier + '=' + state + (detail ? '[' + detail + ']' : '')).join(','),
    deficit: Math.round(deficit * 1e4) / 1e4};
}

const ARMS = ['law447', 'build446', 'all_reference'];
// Review of 448: the law at its prior-expected det price (no recorded draft
// read), reported next to the gated (realized) law447.
const ALL_ARMS = [...ARMS, 'law447_modeled'];
const BASES = ['draw', 'law_model'];
/** Per pool (no exchange): a <= b in claude_week and in codex_week, strictly lower in one. */
function paretoBelow(a, b) {
  return a.claude_week <= b.claude_week + 1e-12 && a.codex_week <= b.codex_week + 1e-12 && (a.claude_week < b.claude_week - 1e-12 || a.codex_week < b.codex_week - 1e-12);
}
/** Whether a headroom carries a DERIVED exchange (review of 447): every pool's
 * price from a fresh observed window (an exhausted pool included: it cannot be
 * drawn). The recorded catalogs' 0.6/0.6 with no reset data price both pools
 * 1/0.6 by the conservative fallback: that is the 1:1 sum, not an exchange. */
export function derivedExchange(rates) {
  // Round 4 of the 448 review: a stale observation of a window that was
  // EXHAUSTED and has not reset yet is as derived as a fresh one (plan usage
  // only rises inside a window: Core prices it Infinity until its reset, with
  // no 1:1 fallback); any other stale or missing observation is not.
  return rates !== null && POOLS.every(pool => rates[pool]?.basis === 'observed_window' ||
    (rates[pool]?.basis === 'stale_window_whole_window_ahead' && rates[pool]?.price === Infinity));
}
/** The exchange x = price(claude_week) / price(codex_week) at which law447 and the other arm
 * cost the same with the routes held fixed: law447 is cheaper for x below it
 * ('below') or above it ('above'), at any x ('always') or none ('never'). */
export function breakEven(me, other) {
  const dC = me.claude_week - other.claude_week, dP = other.codex_week - me.codex_week;
  if (Math.abs(dC) < 1e-12) return {x: null, cheaper_when: dP > 1e-12 ? 'always' : 'never'};
  const x = dP / dC + 0; // + 0: no negative zero
  if (dC > 0) return {x: r4(x), cheaper_when: x > 0 ? 'below' : 'never'};
  return {x: r4(x), cheaper_when: x <= 0 ? 'always' : 'above'};
}
/** The release gate at one headroom (DESIGN-8 447, review of 447): against
 * 446 and against all-reference, on BOTH bases (draw: what 447 actually draws;
 * law_model: the E[Q] the argmin minimizes, references charged their own
 * repair), law447 must cost less priced at the DERIVED exchange of that
 * headroom (never at the 1:1 fallback: no derived exchange is
 * NO_DERIVED_EXCHANGE, never a PASS). Astra starts are reported, not gated
 * (owner, 2026-10-30: one law decides). Per pool (no exchange at all) and the break-even exchange are reported
 * next to every priced verdict. Priced totals are relative indices (pool units
 * x that headroom's instantaneous rate), not quota spent. */
export function gateOf(totals, astra, rates = null) {
  const derived = derivedExchange(rates);
  const x = derived ? (rates.anthropic_shared.price === Infinity ? 'infinite' : rates.openai_codex.price === Infinity ? 0 :
    r4(rates.anthropic_shared.price / rates.openai_codex.price)) : null;
  // Review of round 3: with every pool exhausted no arm can draw anything
  // (every arm costs 0: the law answers what needs no pool, the others hold),
  // so 'less quota' has nothing to compare: NOT_APPLICABLE, never a FAIL or
  // a PASS.
  const drawable = rates === null || POOLS.some(pool => rates[pool] == null || Number.isFinite(rates[pool].price));
  const verdict = {derived_exchange: derived, scarcity_ratio_claude_to_codex: x, drawable_pool: drawable};
  for (const basis of ['start', ...BASES]) {
    const me = totals.law447[basis];
    verdict[basis] = Object.fromEntries(['build446', 'all_reference'].map(arm => {
      const other = totals[arm][basis];
      return [arm, {per_pool: paretoBelow(me, other) ? 'PASS' : 'FAIL',
        priced: !derived ? 'NO_DERIVED_EXCHANGE' : me.priced < other.priced - 1e-12 ? 'PASS' : 'FAIL',
        break_even_row_rate_scale: breakEven(
          {claude_week: me.priced_by_pool?.anthropic_shared ?? me.claude_week, codex_week: me.priced_by_pool?.openai_codex ?? me.codex_week},
          {claude_week: other.priced_by_pool?.anthropic_shared ?? other.claude_week, codex_week: other.priced_by_pool?.openai_codex ?? other.codex_week}),
        ratio_claude_week: other.claude_week ? r4(me.claude_week / other.claude_week) : null, ratio_codex_week: other.codex_week ? r4(me.codex_week / other.codex_week) : null,
        ratio_priced: other.priced ? r4(me.priced / other.priced) : null}];
    }));
  }
  verdict.astra = {law447: astra.law447, build446: astra.build446, verdict: astra.law447 <= astra.build446 ? 'PASS' : 'FAIL'};
  // Round 3 of the 448 review (lead decision 2): the gate is judged on the
  // draw (what the runtime runs, which E[Q] now prices for every row);
  // law_model (a writer's unrun next step added) is a report only.
  const priced = ['build446', 'all_reference'].every(arm => verdict.draw[arm].priced === 'PASS');
  const modelReport = ['build446', 'all_reference'].every(arm => verdict.law_model[arm].priced === 'PASS');
  // Owner, 2026-10-30: the law decides, not hand-added proxies. The release
  // verdict is the objective only (priced at the derived exchange on the
  // draw); Astra starts, law_model and per-pool totals stay reported, never gating.
  verdict.release = !drawable ? 'NOT_APPLICABLE_NO_DRAWABLE_POOL' : !derived ? 'NO_DERIVED_EXCHANGE' : priced ? 'PASS' : 'FAIL';
  verdict.release_parts = {priced_draw: derived ? (priced ? 'PASS' : 'FAIL') : 'NO_DERIVED_EXCHANGE',
    law_model_report: derived ? (modelReport ? 'PASS' : 'FAIL') : 'NO_DERIVED_EXCHANGE',
    astra: verdict.astra.verdict,
    per_pool_draw: verdict.draw.build446.per_pool === 'PASS' && verdict.draw.all_reference.per_pool === 'PASS' ? 'PASS' : 'FAIL'};
  return verdict;
}
/** Astra starts per family on every arm (review of 447: an aggregate can hide
 * a family that got worse). */
function astraByFamily(rows) {
  const out = {};
  for (const row of rows) for (const arm of ARMS) if (isAstra(row[arm].route)) {
    out[row.family] ??= Object.fromEntries(ARMS.map(a => [a, 0]));
    out[row.family][arm]++;
  }
  return Object.fromEntries(Object.entries(out).sort().map(([family, counts]) =>
    [family, {...counts, worse_than_446: counts.law447 > counts.build446}]));
}
const ratesView = rates => rates && Object.fromEntries(POOLS.map(pool => [POOL_UNIT[pool], {rate: r4(rates[pool].price),
  basis: rates[pool].basis, remaining: r4(rates[pool].remaining), ttr: r4(rates[pool].ttr)}]));

/** Review of 448: what the aggregate can hide, reported beside every gate:
 *  - the gate at the law's prior-expected det price (law447_modeled), next
 *    to the gated realized one (a recorded draft's actual verdict);
 *  - per family, the law's priced draw against all-reference;
 *  - where the law sends small talk (F1): the local row, a pool reference,
 *    or a non-reference cloud row (admitted by the deterministic verifier);
 *  - the recorded drafts' realized det verdicts. */
function extrasOf(perRow, totals, astra, rates) {
  const modeled = gateOf({law447: totals.law447_modeled, build446: totals.build446, all_reference: totals.all_reference}, astra, rates);
  const families = {};
  for (const {family, arms, rates: rowRates} of perRow) {
    const value = arm => arms[arm].priced.draw.priced;
    families[family] ??= {n: 0, law447: 0, all_reference: 0};
    families[family].n++; families[family].law447 += value('law447'); families[family].all_reference += value('all_reference');
  }
  const perFamily = Object.fromEntries(Object.entries(families).sort().map(([family, f]) => [family, {n: f.n,
    law447: r4(f.law447), all_reference: r4(f.all_reference), ratio: f.all_reference ? r4(f.law447 / f.all_reference) : null,
    above_all_reference: f.law447 > f.all_reference + 1e-12}]));
  const f1 = {};
  for (const {family, arms} of perRow) {
    if (family !== 'F1') continue;
    const res = arms.law447.result;
    const cls = ['calculator', 'ask_back', 'check_in'].includes(res.kind) ? res.kind : res.error ? 'no_route' :
      res.candidate?.surface === 'local' ? 'local' :
      res.kind === 'reference' ? 'reference' : res.ladder?.verifier?.kind === 'deterministic' ? 'cloud_non_reference_det' : 'cloud_non_reference';
    f1[cls] = (f1[cls] ?? 0) + 1;
  }
  const realized = {};
  for (const {arms} of perRow) {
    const det = arms.law447.priced.det;
    if (det?.basis !== 'realized') continue;
    const key = det.passed ? 'det_pass' : 'det_fail_' + det.via;
    realized[key] = (realized[key] ?? 0) + 1;
  }
  return {gate_modeled: modeled, per_family_draw_vs_all_reference: perFamily, f1_routes: f1, realized_det: realized};
}
/** Round 3 of the 448 review (lead decision 2, one pricing): per arm that
 * routes by the law (law447 at its prior, all_reference), the largest gap
 * between a route's receipt E[Q] (what the argmin minimized, priced) and the
 * replay's priced DRAW of that route at the prior (what the runtime runs): 0
 * up to the receipt's 1e-6 rounding when the router and the gate price the
 * same events. Beside it, per family, the law_model report's unrun step
 * (law_model minus draw: a writer's next step only). */
function eqVsDraw(perRow) {
  const out = {};
  const priced = (r, arm, basis) => r.arms[arm].priced[basis].priced;
  for (const [arm, modeled] of [['law447', 'law447_modeled'], ['all_reference', 'all_reference']]) {
    let max = 0, n = 0, worst = null;
    const unrun = {};
    for (const r of perRow) {
      const eq = r.arms[arm].result.law?.eq;
      if (!Number.isFinite(eq) || !r.arms[arm].result.law?.argmin) continue;
      const model = priced(r, modeled, 'law_model'), draw = priced(r, modeled, 'draw');
      n++;
      const gap = Math.abs(draw - eq);
      if (gap > max) { max = gap; worst = {route: r.arms[arm].result.route, family: r.family, eq, draw: Math.round(draw * 1e6) / 1e6}; }
      if (model - draw > 1e-12) {
        unrun[r.family] ??= {routes: 0, priced: 0};
        unrun[r.family].routes++; unrun[r.family].priced += model - draw;
      }
    }
    out[arm] = {rows: n, max_abs_gap: Math.round(max * 1e7) / 1e7, consistent: max <= 2e-6, worst,
      law_model_minus_draw_by_family: Object.fromEntries(Object.entries(unrun).sort().map(([f, v]) =>
        [f, {routes: v.routes, priced: Math.round(v.priced * 1e4) / 1e4}]))};
  }
  return out;
}
export function replay(catalogRows, routes446, intents = {}, headroom = null, drafts = null, lawCatalogs = null) {
  const table = routingLawTable();
  const by446 = new Map(routes446.map(row => [row.index, row]));
  const rows = [], totals = Object.fromEntries(ALL_ARMS.map(arm => [arm, emptyTotals()])), perRow = [];
  const constraint = {checked: 0, passed: 0, unjudged: [], failed: [], deficit_sum: 0, judged: 0};
  let rates = null;
  for (const row of catalogRows) {
    if (!row.catalog) continue;
    const draft = drafts?.get?.(String(row.index)) ?? null;
    const lawCatalogOf = lawCatalogs?.get?.(String(row.index)) ?? null;
    const r = armsOf({...row, ...(draft ? {local_draft: draft} : {}),
      ...(lawCatalogOf ? {law_catalog: lawCatalogOf.catalog, ...(lawCatalogOf.receipt ? {law_receipt: lawCatalogOf.receipt} : {})} : {})},
      intents[row.index] ?? null, headroom, table);
    rates ??= r.rates;
    for (const arm of ALL_ARMS) addTo(totals[arm], r.arms[arm].priced, r.rates);
    perRow.push(r);
    // Review of 449: the constraint on the row's hand-labeled reading (the
    // owner fixture's labels; the corpus carries none).
    const held = constraintOf(r.arms.law447.result, row.labeled ?? null, table);
    if (held) {
      constraint.checked++;
      if (held.ok === true) constraint.passed++;
      else (held.ok === null ? constraint.unjudged : constraint.failed).push({index: row.index, request: row.request,
        route: r.arms.law447.result.route, why: held.why, deficit_tau: held.deficit});
      if (Number.isFinite(held.deficit)) { constraint.deficit_sum += held.deficit; constraint.judged++; }
    }
    const recorded = by446.get(row.index)?.route ?? null;
    const view = arm => ({route: r.arms[arm].result.route, kind: r.arms[arm].result.kind ?? null, pool: POOL_UNIT[r.arms[arm].priced.pool],
      q: r.arms[arm].priced.q, draw: r.arms[arm].priced.draw, law_model: r.arms[arm].priced.law_model, p_fail: r.arms[arm].priced.p_fail});
    rows.push({index: row.index, group: row.group, request: row.request, family: r.family, shape: r.shape, reading: r.reading,
      route446_recorded: recorded, law447: {...view('law447'), det: r.arms.law447.priced.det ?? null, basis: r.arms.law447.result.basis ?? null,
        argmin: r.arms.law447.result.law?.argmin ?? null, eq: r.arms.law447.result.law?.eq ?? null,
        candidates: r.arms.law447.result.law?.candidates?.length ?? null, rates: r.arms.law447.result.law?.rates ?? null,
        reason: r.arms.law447.result.reason ?? null},
      build446: view('build446'), all_reference: view('all_reference')});
  }
  const astra = Object.fromEntries(ARMS.map(arm => [arm, rows.filter(r => isAstra(r[arm].route)).length]));
  const rounded = Object.fromEntries(ARMS.map(arm => [arm, Object.fromEntries(Object.entries(totals[arm]).map(([basis, v]) =>
    [basis, {claude_week: r4(v.claude_week), codex_week: r4(v.codex_week), priced: r4(v.priced)}]))]));
  return {table_sha256: ROUTING_LAW_TABLE_SHA256, rows,
    summary: {requests: rows.length, headroom: headroomLabel(headroom),
      rates: ratesView(rates),
      priced_note: 'priced = sum of row list-USD x its own plan/group binding-window rate; real units are percent of each dispatch plan week',
      routes_changed_vs_446: rows.filter(r => r.law447.route !== r.build446.route).length,
      reproduces_recorded_446: headroom ? null :
        rows.filter(r => r.build446.route === (r.route446_recorded ?? '').replace(/\/(?=[^/]*$)/, '@')).length,
      core_errors: Object.fromEntries(ARMS.map(arm => [arm, rows.filter(r => r[arm].route.startsWith('core_error')).length])),
      // Round 3 (lead decision 4): the all-reference arm binds pool references
      // only (an owner-constrained explicit route to a reference model included).
      all_reference_non_reference: rows.filter(r => !['calculator', 'ask_back', 'check_in'].includes(r.all_reference.kind) &&
        !r.all_reference.route.startsWith('core_error') &&
        !Object.values(table.references).includes(r.all_reference.route.split(':')[1]?.split('@')[0]))
        .map(r => ({index: r.index, route: r.all_reference.route, kind: r.all_reference.kind})),
      free: Object.fromEntries(ARMS.map(arm => [arm, rows.filter(r => r[arm].q === 0).length])),
      astra_starts: astra, astra_by_family: astraByFamily(rows), totals: rounded,
      gate: withConstraint(gateOf(totals, astra, rates), constraint), constraint,
      catalog_population: catalogPopulation(perRow, rows),
      ...extrasOf(perRow, totals, astra, rates), eq_vs_draw: eqVsDraw(perRow)}};
}
/** Round 5 of 449 (the lead's objective-only release gate; owner,
 * 2026-10-30: the release verdict is the law's objective only): the
 * constraint half is the LAW's, enforced at every route in expectation over
 * the reader's measured readings (lead decision D1, Core lawReadEvidence),
 * so the hand-labeled check is REPORTED beside the verdict, never gating it:
 * per label (every drawn route within tau on its own label: the per-request
 * worst case D1 withdrew) and as the labeled population's mean deficit in tau
 * units (the expectation's empirical analogue on the labeled rows); with no
 * labeled row it is reported as unchecked. (The review of 449 had made the
 * per-label check gate the release.) */
function withConstraint(gate, constraint) {
  const part = constraint.checked === 0 ? 'UNCHECKED_NO_LABELS' : constraint.failed.length ? 'FAIL' : 'PASS';
  const mean = constraint.judged ? constraint.deficit_sum / constraint.judged : null;
  return {...gate, release_parts: {...gate.release_parts, constraint_report: part,
    constraint_mean_deficit_tau: mean === null ? null : Math.round(mean * 1e4) / 1e4,
    constraint_mean_report: mean === null ? 'UNCHECKED_NO_LABELS' : mean <= 1 + 1e-9 ? 'PASS' : 'FAIL'}};
}
/** Review of round 3: the rows whose law catalog differs from build 446's
 * recorded one, and every arm's priced draw on them. */
function catalogPopulation(perRow, rows) {
  const differing = perRow.map((r, i) => [r, rows[i]]).filter(([r]) => r.catalog_differs);
  const priced = arm => r4(differing.reduce((sum, [r]) => sum + r.arms[arm].priced.draw.priced, 0));
  return {rows: differing.length, indices: differing.map(([, row]) => row.index),
    draw_priced: Object.fromEntries(ARMS.map(arm => [arm, priced(arm)])),
    note: 'rows whose routing facts (intent, request profile, request class, owner scope) differ between the current ' +
      'host\'s catalogs (law arms) and build 446\'s recorded ones (its arm)'};
}
function headroomLabel(headroom) {
  return headroom?.kind === 'pools' ? {kind: 'pools', ...(headroom.name ? {name: headroom.name} : {}),
    generated_at: new Date(headroom.generated_at_ms).toISOString()} : headroom ?? 'recorded (0.6 both pools, no reset data)';
}

// DESIGN-7 §5: the 16 owner fixed questions, their corpus rows (or 'extra'
// for the two that are not in the corpus) and DESIGN-7's own route, for
// comparison only: the fixture's expected route is the law's output.
export const OWNER_QUESTIONS = Object.freeze([
  [1, 0, 'local:calculator'], [2, 1, 'claude-chat:claude-opus-5-5@max'], [3, 2, 'claude-chat:claude-opus-5-5@max'],
  [4, 3, 'claude-chat:claude-opus-5-5@max'], [5, 4, 'claude-chat:claude-opus-5-5@medium'],
  [6, 5, 'claude:claude-opus-5-5@medium'], [7, 6, 'codex:gpt-6.1-sol@medium'], [8, 7, 'local:ask_back'],
  [9, 'extra9', 'local:ask_back'], [10, 8, 'local:qwen3.5:9b'], [11, 9, 'local:qwen3.5:9b'],
  [12, 366, 'local:qwen3.5:9b'], [13, 367, 'local:calculator'], [14, 368, 'local:calculator'],
  [15, 369, 'local:calculator'], [16, 'extra16', 'claude-chat:claude-opus-5-5@max']]);
function ownerRows(catalogRows, intents, extras, drafts = null) {
  return OWNER_QUESTIONS.map(([n, source, design7]) => {
    const draft = drafts?.get?.(String(source)) ?? null;
    if (typeof source === 'number')
      return {n, design7, source, origin: 'r446c#' + source, row: {...catalogRows[source], intent: intents[String(source)] ?? null,
        ...(draft ? {local_draft: draft} : {})}};
    const extra = extras[source];
    if (!extra) return {n, design7, source, pending: 'no live local reading recorded'};
    return {n, design7, source, origin: `live local reading ${extra.read_at}; host facts of r446c#${extra.facts_from}`,
      row: {request: extra.request, catalog: structuredClone(catalogRows[extra.facts_from].catalog), receipt: extra.receipt,
        intent: extra.intent ?? null}};
  });
}
/** The owner-question fixture: each question's Swift-built build-446
 * catalog (the corpus row's, or for an extra question the catalog of the
 * corpus row whose host facts it shares, named), its recorded local reading
 * (an extra: a live reading, recorded), and as expected route the law's own
 * output; the build 446 route of the same catalog is kept for the rollback. */
export function ownerFixture(catalogRows, routes446, intents = {}, extras = {}, drafts = null) {
  const recorded446 = new Map(routes446.map(row => [row.index, row.route]));
  return {schema: 1, table_sha256: ROUTING_LAW_TABLE_SHA256,
    note: 'DESIGN-7 §5 owner fixed questions; expected_route (and, for a REVAS verified start of the local row, ' +
      'expected_check: its judge; for a row admitted by a deterministic family verifier, expected_det: its id) ' +
      'is the routing law output (golden) at the recorded headroom ' +
      '(no derived exchange: both pools 1 / 0.6), never hand-set; flags mark an Astra start and a route that differs from ' +
      'build 446\'s (review of 447); design7_route is DESIGN-7 for comparison only; the per-regime routes are the sweep\'s',
    questions: ownerRows(catalogRows, intents, extras, drafts).map(({n, design7, source, origin, row, pending}) => {
      if (pending) return {n, pending};
      const law = lawCatalog(row, row.intent);
      const routed = routeOf(row.request, law);
      const route446 = routeOf(row.request, row.catalog).route;
      // Review of 447: a golden route is never pinned silently where it starts
      // Astra (the owner's complaint) or leaves build 446's route: flagged.
      const flags = [...(isAstra(routed.route) ? ['astra_start'] : []),
        ...(isAstra(routed.route) && !isAstra(route446) ? ['astra_where_446_was_not'] : []),
        ...(routed.route !== route446 ? ['differs_from_446'] : [])];
      // Review of 448: a question of a family with a deterministic verifier
      // carries the local model's recorded draft of it (zero quota,
      // deterministic at temperature 0): in any regime where the law binds
      // the local row, the gate prices Core's actual verdict on that draft.
      const det = lawDeterministicVerifier(routingLawTable(), routed.law?.family ?? null) !== null;
      return {n, request: row.request, origin, receipt: row.receipt, intent: row.intent, catalog: row.catalog,
        ...(det && row.local_draft ? {local_draft: row.local_draft} : {}),
        expected_route: routed.route, expected_kind: routed.kind ?? null,
        // Build 448: a REVAS verified start of the local row names its check;
        // a row admitted by its family's deterministic verifier names it.
        expected_check: routed.ladder?.verifier?.kind === 'revas_check' ? routed.ladder.verifier.key : null,
        expected_det: routed.ladder?.verifier?.kind === 'deterministic' ? routed.ladder.verifier.id : null, flags,
        expected_family: routed.kind === 'calculator' ? 'F0' : routed.law?.family ?? lawFamily(law.routing_law.reading, routingLawTable()),
        route_446: route446,
        recorded_446: typeof source === 'number' ? recorded446.get(source) ?? null : null, design7_route: design7};
    })};
}
/** Build 449 (DESIGN-9): the owner fixture from the corpus harness's rows of
 * the 16 owner questions and the 14 DESIGN-9 section 5 examples (each a live
 * local reading under the law, prompt v4_dom2_sub2_int1, and the catalog the
 * current host builds for it, its rows the real host's breadth): as expected
 * route the law's own output (never hand-set), with the band, skills and
 * tiers that chose it; the DESIGN-9 example's own band, shape and tiers are
 * kept beside it (a reference, never the expected route). */
export function ownerFixtureFromRows(rows, examples = [], {readAt = null, labels = null} = {}) {
  const table = routingLawTable();
  const owner = rows.filter(row => /^owner\d+$/.test(row.group ?? ''))
    .map(row => ({n: Number(row.group.slice(5)), row})).sort((a, b) => a.n - b.n);
  const design9 = rows.filter(row => /^design9_[A-Z]$/.test(row.group ?? '')).map(row => {
    const id = row.group.slice(8), example = examples.find(e => e.id === id) ?? null;
    return {id, row, example};
  }).sort((a, b) => a.id < b.id ? -1 : 1);
  const entries = [...owner.map(({n, row}) => ({n, row, design7: OWNER_QUESTIONS.find(([m]) => m === n)?.[2] ?? null})),
    ...design9.map(({id, row, example}, i) => ({n: 17 + i, row, example: id, design9: example ?
      {id, input: example.input, band: example.level, shape: example.shape, tiers: example.tiers} : {id}}))];
  return {schema: 2, table_sha256: ROUTING_LAW_TABLE_SHA256,
    note: 'DESIGN-9 (build 449): the 16 owner questions (DESIGN-7 §5) and the 14 DESIGN-9 section 5 examples, each with the ' +
      'local model\'s live reading under the law (prompt ' + LOCAL_PROMPT_VERSION + ') and the catalog the current host builds for it ' +
      '(the real host\'s breadth of rows). expected_route (and expected_check for a REVAS verified start, expected_det for a ' +
      'deterministic verifier) is the routing law output (golden) at the recorded headroom (no derived exchange: both pools ' +
      '1 / 0.6), never hand-set, with the band, skills and tiers that chose it; route_446 is build 446\'s route of the same ' +
      'catalog (the rollback); design7_route and design9 are their documents\' own reference values, never expected; ' +
      'labeled (review of 449) is the hand-labeled DESIGN-9 reading the gate\'s constraint report checks the drawn route on (round 5: reported per label and as the labeled mean deficit, never gating: the law holds the constraint in expectation). ' +
      'Question 12 (small talk): DESIGN-9 section 4.8\'s prior \'local accepted\' stands for a request that IS small talk; whether ' +
      'this reading is small talk is the reader\'s measured misread expectation (lead decision D2, Core lawSmallTalkReading), which ' +
      'the shipped confusion measures on its own frozen small-talk set (ship 6: the owner\'s in-scope first turns that reach the law, ' +
      'small talk by two labelers and read as knowledge: question 12 only, the exact first-turn \'hello\' being answered by Core\'s ' +
      'zero-model check-in before any reading (review 1 of ship 6); P(not small talk) 1/3 x 99 points = 33 points > tau, basis ' +
      'in_scope_measured), so it is not yet small talk and is judged on its read skills like any reading. Review 2 of ship 6: ' +
      'question 12 is a question the owner wrote (owner_specified), never found as a recorded app-session turn, so the one counted ' +
      'in-scope reading is its own (without it, the n = 0 prior: 49.5 points, above tau either way); a reading naming medicine is ' +
      'never small talk (policy subjective.fact_domain_skills, lead decision D7)',
    questions: entries.map(({n, row, design7, design9: d9, example}) => {
      const law = lawCatalog(row);
      const routed = routeOf(row.request, law);
      const route446 = routeOf(row.request, row.catalog).route;
      const flags = [...(isAstra(routed.route) ? ['astra_start'] : []),
        ...(routed.route !== route446 ? ['differs_from_446'] : [])];
      return {n, request: row.request, origin: (example ? 'DESIGN-9 example ' + example : 'owner question ' + n) +
          '; live local reading ' + (readAt ?? 'qwen3.5:9b') + ' (harness449); host facts of the current host',
        receipt: row.receipt, intent: row.receipt?.answer?.intent ?? null, catalog: row.catalog,
        expected_route: routed.route, expected_kind: routed.kind ?? null,
        expected_check: routed.ladder?.verifier?.kind === 'revas_check' ? routed.ladder.verifier.key : null,
        expected_det: routed.ladder?.verifier?.kind === 'deterministic' ? routed.ladder.verifier.id : null, flags,
        expected_family: routed.kind === 'calculator' ? 'F0' : routed.law?.family ?? lawFamily(law.routing_law.reading, table),
        expected_band: routed.law?.band ?? null, expected_skills: routed.law?.skills ?? [], expected_tiers: routed.law?.tiers ?? [],
        route_446: route446, ...(design7 !== undefined && !example ? {design7_route: design7} : {}),
        ...(d9 ? {design9: d9} : {}), ...(labels?.[row.group] ? {labeled: labels[row.group]} : {})};
    })};
}
/** The 16 owner questions on the three arms at a headroom, in real pool units. */
export function ownerTable(catalogRows, intents = {}, extras = {}, headroom = null, drafts = null) {
  const table = routingLawTable();
  const totals = Object.fromEntries(ALL_ARMS.map(arm => [arm, emptyTotals()]));
  const questions = [], perRow = [];
  let rates = null;
  for (const {n, design7, origin, row, pending} of ownerRows(catalogRows, intents, extras, drafts)) {
    if (pending) { questions.push({n, pending}); continue; }
    const r = armsOf(row, row.intent, headroom, table);
    rates ??= r.rates;
    for (const arm of ALL_ARMS) addTo(totals[arm], r.arms[arm].priced, r.rates);
    perRow.push(r);
    const view = arm => ({route: r.arms[arm].result.route, pool: POOL_UNIT[r.arms[arm].priced.pool], q: r.arms[arm].priced.q,
      draw: Object.fromEntries(Object.entries(r.arms[arm].priced.draw).map(([k, v]) => [k, r4(v)])),
      law_model: Object.fromEntries(Object.entries(r.arms[arm].priced.law_model).map(([k, v]) => [k, r4(v)]))});
    questions.push({n, request: row.request, origin, family: r.family, shape: r.shape, design7_route: design7,
      law447: {...view('law447'), eq: r.arms.law447.result.law?.eq ?? null, det: r.arms.law447.priced.det ?? null,
        modeled: {draw: Object.fromEntries(Object.entries(r.arms.law447_modeled.priced.draw).map(([k, v]) => [k, r4(v)]))}},
      build446: view('build446'), all_reference: view('all_reference')});
  }
  const astra = Object.fromEntries(ARMS.map(arm => [arm, questions.filter(q => isAstra(q[arm]?.route)).length]));
  const rounded = Object.fromEntries(ARMS.map(arm => [arm, Object.fromEntries(Object.entries(totals[arm]).map(([basis, v]) =>
    [basis, {claude_week: r4(v.claude_week), codex_week: r4(v.codex_week), priced: r4(v.priced)}]))]));
  return {table_sha256: ROUTING_LAW_TABLE_SHA256, headroom: headroomLabel(headroom), rates: ratesView(rates),
    priced_note: 'priced = sum of row list-USD x its own plan/group binding-window rate; real units are percent of each dispatch plan week',
    questions, astra_starts: astra, totals: rounded, gate: gateOf(totals, astra, rates), ...extrasOf(perRow, totals, astra, rates),
    eq_vs_draw: eqVsDraw(perRow)};
}

/** A gate regime as a pools headroom (review of 447: the gate is judged
 * across headroom states, never on one snapshot): each pool one weekly window
 * at `used_percent` with `ttr` of the week still to run, observed at `at`; a
 * pool given as `{from: 'pools'}` keeps the real pools file's observation, and
 * `{from: 'open_codex_account'}` the real file's open Codex account-week with
 * the most allowance left (the owner's other account OS-1 could dispatch
 * through). The rates follow from Core lawPoolPrice; nothing here is a price. */
export function regimeHeadroom(regime, real = null, at = null) {
  const now = at ?? (real ? Date.parse(real.generated_at) : Date.UTC(2026, 9, 30));
  const week = 10080 * 60000;
  const pools = {}, planMismatches = {};
  const observedPlan = (pool, state, declared) => {
    const observed = state.plan;
    if (observed && declared && observed !== declared)
      planMismatches[pool] = {observed, declared};
    return observed ? {...state} : {...state, ...(declared ? {plan: declared, plan_source: 'regime_declared'} : {})};
  };
  for (const pool of POOLS) {
    const spec = regime[pool];
    if (spec?.from === 'pools') {
      if (!real?.pools?.[pool]) throw new Error('regime ' + regime.name + ' needs the real pools file for ' + pool);
      pools[pool] = observedPlan(pool, real.pools[pool], spec.plan);
    } else if (spec?.from === 'open_codex_account') {
      const open = (real?.sources?.codex?.account_weeks ?? []).filter(w => w.open_at_now && w.window_minutes === 10080)
        .sort((a, b) => a.last_used_percent - b.last_used_percent)[0];
      if (!open) throw new Error('regime ' + regime.name + ': no open Codex account-week in the pools file');
      pools[pool] = observedPlan(pool, {observed_at_ms: now, valid_until_ms: now + 600000,
        ...(open.plan ? {plan: open.plan.startsWith('codex:') ? open.plan : 'codex:' + open.plan,
          plan_source: 'rate_limit_snapshot'} : {}),
        windows: [{used_percent: open.last_used_percent, resets_at_ms: Date.parse(open.resets_at), window_minutes: 10080}]}, spec.plan);
    } else if (spec && Number.isFinite(spec.used_percent) && Number.isFinite(spec.ttr)) {
      pools[pool] = {observed_at_ms: now, valid_until_ms: now + 600000, ...(spec.plan ? {plan: spec.plan} : {}),
        windows: (spec.windows ?? [{used_percent: spec.used_percent, ttr: spec.ttr, window_minutes: 10080}])
          .map(({ttr, ...w}) => ({...w, resets_at_ms: now + Math.round(ttr * w.window_minutes * 60000)}))};
    } else throw new Error('bad regime ' + regime.name + ' ' + pool);
  }
  return {kind: 'pools', name: regime.name, pools, generated_at_ms: now, plan_mismatches: planMismatches};
}
/** The release gate across every regime: PASS only when each regime with a
 * derived exchange passes on both bases (the objective only; Astra starts,
 * the modeled det price, per-family draws and F1's routes are reported). */
export function sweep(catalogRows, routes446, intents, regimes, real = null, extras = null, drafts = null, lawCatalogs = null) {
  const out = {};
  for (const regime of regimes) {
    const headroom = regimeHeadroom(regime, real);
    const replayed = replay(catalogRows, routes446, intents, headroom, drafts, lawCatalogs), corpus = replayed.summary;
    // Round 5 of 449: the rows each arm BINDS (its route, surface:model@effort
    // or a zero-model path), counted per regime: the share of the corpus each
    // execution answers.
    const bound = Object.fromEntries(['law447', 'all_reference'].map(arm => [arm, replayed.rows.reduce((counts, row) => {
      const route = row[arm]?.route ?? 'none';
      counts[route] = (counts[route] ?? 0) + 1;
      return counts;
    }, {})]));
    const owner = extras ? ownerTable(catalogRows, intents, extras, headroom, drafts) : null;
    out[regime.name] = {spec: regime, plan_mismatches: headroom.plan_mismatches, rates: corpus.rates, astra_starts: corpus.astra_starts,
      all_reference_non_reference: corpus.all_reference_non_reference,
      astra_by_family: corpus.astra_by_family, totals: corpus.totals, gate: corpus.gate, gate_modeled: corpus.gate_modeled,
      per_family_draw_vs_all_reference: corpus.per_family_draw_vs_all_reference, f1_routes: corpus.f1_routes,
      realized_det: corpus.realized_det, eq_vs_draw: corpus.eq_vs_draw, catalog_population: corpus.catalog_population,
      constraint: corpus.constraint, bound,
      ...(owner ? {owner_table: {astra_starts: owner.astra_starts, totals: owner.totals, gate: owner.gate,
        gate_modeled: owner.gate_modeled, per_family_draw_vs_all_reference: owner.per_family_draw_vs_all_reference,
        f1_routes: owner.f1_routes, realized_det: owner.realized_det, eq_vs_draw: owner.eq_vs_draw,
        routes: owner.questions.map(q => ({n: q.n, family: q.family, law447: q.law447?.route ?? null, det: q.law447?.det ?? null,
          build446: q.build446?.route ?? null, all_reference: q.all_reference?.route ?? null}))}} : {})};
  }
  const verdicts = Object.fromEntries(Object.entries(out).map(([name, r]) => [name, r.gate.release]));
  // Review of round 3: a regime with no drawable pool compares nothing (every
  // arm draws 0); it neither passes nor fails. Every other regime must pass,
  // and at least one must exist.
  const applicable = Object.values(verdicts).filter(v => v !== 'NOT_APPLICABLE_NO_DRAWABLE_POOL');
  return {table_sha256: ROUTING_LAW_TABLE_SHA256, regimes: out, release: {per_regime: verdicts,
    verdict: applicable.length > 0 && applicable.every(v => v === 'PASS') ? 'PASS' : 'FAIL'}};
}

export function headroomOf(o) {
  if (o.pools) {
    const file = JSON.parse(readFileSync(o.pools, 'utf8'));
    return {kind: 'pools', pools: file.pools, generated_at_ms: Date.parse(file.generated_at)};
  }
  if (o.remaining) return {kind: 'remaining', remaining: Object.fromEntries(o.remaining.split(',').map(pair => {
    const [pool, value] = pair.split('=');
    if (!POOLS.includes(pool) || !(Number(value) >= 0 && Number(value) <= 1)) throw new Error('bad --remaining ' + pair);
    return [pool, Number(value)];
  }))};
  return null;
}

/** The build's zero-quota release gate (review of 447): the committed owner
 * fixture's recorded catalogs and readings at every fixed regime of the gate
 * file (no real pools file: the build reads nothing outside the repository).
 * The 370-request corpus sweep lives with the artifacts and is the lead's. */
export function ownerGate(fixture, regimes) {
  const live = fixture.questions.filter(q => !q.pending && q.catalog);
  const rows = live.map(q => ({index: q.n, request: q.request, catalog: q.catalog, receipt: q.receipt,
    ...(q.labeled ? {labeled: q.labeled} : {}), ...(q.local_draft ? {local_draft: q.local_draft} : {})}));
  const intents = Object.fromEntries(live.filter(q => q.intent).map(q => [q.n, q.intent]));
  // Build 449: the fixture's 30 questions (owner and DESIGN-9 examples).
  return sweep(rows, [], intents, regimes.filter(r => !Object.values(r).some(v => v?.from)));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const o = options(process.argv.slice(2));
  if (o['fixture-rows']) {
    // Build 449: the owner fixture from the corpus harness's rows.
    const rows = JSON.parse(readFileSync(o['fixture-rows'], 'utf8'));
    const examples = o.examples ? JSON.parse(readFileSync(o.examples, 'utf8')) : [];
    const labels = o.labels ? JSON.parse(readFileSync(o.labels, 'utf8')).labels : null;
    writeFileSync(o['owner-fixture'], JSON.stringify(ownerFixtureFromRows(rows, examples, {readAt: o['read-at'] ?? null, labels})) + '\n');
    process.exit(0);
  }
  if (o['owner-gate']) {
    const result = ownerGate(JSON.parse(readFileSync(o['owner-gate'], 'utf8')), JSON.parse(readFileSync(o.regimes, 'utf8')).regimes);
    for (const [name, r] of Object.entries(result.regimes))
      process.stdout.write(`routing law gate ${name}: ${r.gate.release} (astra ${r.astra_starts.law447} vs 446 ` +
        `${r.astra_starts.build446}; priced vs 446 draw ${r.gate.draw.build446.ratio_priced} law_model ` +
        `${r.gate.law_model.build446.ratio_priced}; vs all-reference draw ${r.gate.draw.all_reference.ratio_priced} law_model ` +
        `${r.gate.law_model.all_reference.ratio_priced}; recorded drafts priced by their verdict ` +
        `${JSON.stringify(r.realized_det)}, at the prior: ${r.gate_modeled.release} vs all-reference draw ` +
        `${r.gate_modeled.draw.all_reference.ratio_priced}; receipt E[Q] = the gate's price: ` +
        `${r.eq_vs_draw.law447.consistent && r.eq_vs_draw.all_reference.consistent ? 'yes' : 'NO'} ` +
        `(max gap ${Math.max(r.eq_vs_draw.law447.max_abs_gap, r.eq_vs_draw.all_reference.max_abs_gap)}); constraint report ` +
        `(not gating: the law holds it in expectation) per label ${r.gate.release_parts.constraint_report}, labeled mean deficit ` +
        `${r.gate.release_parts.constraint_mean_deficit_tau} tau ${r.gate.release_parts.constraint_mean_report} ` +
        `(${r.constraint.passed}/${r.constraint.checked} on the labeled tiers` +
        `${r.constraint.unjudged.length ? ', ' + r.constraint.unjudged.length + ' unjudged' : ''}` +
        `${r.constraint.failed.length ? '; failed: ' + r.constraint.failed.map(f => '#' + f.index + ' ' + f.route + ' ' + f.why + ' (' + f.deficit_tau + ' tau)').join(' | ') : ''}))\n`);
    process.stdout.write(`routing law gate (owner fixture, ${Object.keys(result.regimes).length} regimes): ${result.release.verdict}\n`);
    process.exit(result.release.verdict === 'PASS' ? 0 : 1);
  }
  const catalogs = JSON.parse(readFileSync(o.catalogs, 'utf8'));
  const routes446 = JSON.parse(readFileSync(o.routes446, 'utf8'));
  const intents = o.intents ? JSON.parse(readFileSync(o.intents, 'utf8')) : {};
  const extras = o.extras ? JSON.parse(readFileSync(o.extras, 'utf8')) : {};
  const headroom = headroomOf(o);
  // Review of 448: the local model's recorded drafts ({drafts: [{index,
  // draft, output_tokens}]}, zero quota): a det route is priced by its verdict.
  const drafts = o.drafts ? new Map(JSON.parse(readFileSync(o.drafts, 'utf8')).drafts.map(d =>
    [String(d.index), {draft: d.draft, output_tokens: d.output_tokens ?? null}])) : null;
  // Round 3 (lead decision 7): the current host's catalogs for the law arms
  // (the recorded readings recombined under this build's Swift).
  // Build 449: and each row's own live reading (its receipt), when it has one.
  const lawCatalogs = o['law-catalogs'] ? new Map(JSON.parse(readFileSync(o['law-catalogs'], 'utf8'))
    .filter(row => row.catalog).map(row => [String(row.index), {catalog: row.catalog,
      ...(row.receipt?.outcome === 'adopted' ? {receipt: row.receipt} : {})}])) : null;
  if (o['owner-fixture']) {
    writeFileSync(o['owner-fixture'], JSON.stringify(ownerFixture(catalogs, routes446, intents, extras, drafts)) + '\n');
    process.exit(0);
  }
  if (o.regimes) {
    const spec = JSON.parse(readFileSync(o.regimes, 'utf8'));
    const real = o.pools ? JSON.parse(readFileSync(o.pools, 'utf8')) : null;
    const regimes = spec.regimes.filter(r => real || !Object.values(r).some(v => v?.from));
    const result = sweep(catalogs, routes446, intents, regimes, real, o.extras ? extras : null, drafts, lawCatalogs);
    if (o.out) writeFileSync(o.out, JSON.stringify(result, null, 1) + '\n');
    process.stdout.write(JSON.stringify(Object.fromEntries(Object.entries(result.regimes).map(([name, r]) => [name,
      {rates: Object.fromEntries(Object.entries(r.rates).map(([unit, v]) => [unit, v.rate])), astra: r.astra_starts,
        release: r.gate.release, parts: r.gate.release_parts,
        draw: {b446: r.gate.draw.build446.ratio_priced, allref: r.gate.draw.all_reference.ratio_priced},
        law_model: {b446: r.gate.law_model.build446.ratio_priced, allref: r.gate.law_model.all_reference.ratio_priced},
        modeled: {release: r.gate_modeled.release, draw_allref: r.gate_modeled.draw.all_reference.ratio_priced},
        f1_routes: r.f1_routes, realized_det: r.realized_det,
        eq_vs_gate_price: {consistent: r.eq_vs_draw.law447.consistent && r.eq_vs_draw.all_reference.consistent,
          max_gap: Math.max(r.eq_vs_draw.law447.max_abs_gap, r.eq_vs_draw.all_reference.max_abs_gap),
          law_model_minus_draw_by_family: r.eq_vs_draw.law447.law_model_minus_draw_by_family},
        per_family_draw_vs_all_reference: Object.fromEntries(Object.entries(r.per_family_draw_vs_all_reference)
          .map(([family, v]) => [family, v.ratio])),
        ...(r.owner_table ? {owner: {release: r.owner_table.gate.release, draw_allref: r.owner_table.gate.draw.all_reference.ratio_priced,
          modeled_release: r.owner_table.gate_modeled.release, modeled_draw_allref: r.owner_table.gate_modeled.draw.all_reference.ratio_priced}} : {})}])
      .concat([['release', result.release.verdict]])), null, 1) + '\n');
    process.exit(o['fail-on-gate'] === 'yes' && result.release.verdict !== 'PASS' ? 1 : 0);
  }
  if (o['owner-table']) {
    const result = ownerTable(catalogs, intents, extras, headroom, drafts);
    writeFileSync(o['owner-table'], JSON.stringify(result, null, 1) + '\n');
    process.stdout.write(JSON.stringify({rates: result.rates, astra_starts: result.astra_starts, totals: result.totals,
      gate: result.gate}, null, 1) + '\n');
    process.exit(0);
  }
  const result = replay(catalogs, routes446, intents, headroom, drafts, lawCatalogs);
  if (o.rows) writeFileSync(o.rows, JSON.stringify(result, null, 1));
  process.stdout.write(JSON.stringify(result.summary, null, 1) + '\n');
}
