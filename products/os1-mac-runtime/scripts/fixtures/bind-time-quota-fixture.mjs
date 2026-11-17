import {readFileSync} from 'node:fs';
import {lawCatalog} from '../routing-law-replay.mjs';
const fixture = JSON.parse(readFileSync(new URL('./routing-law-owner-questions.json', import.meta.url))).questions.find(q => q.n === 1);
const observed = 1794259847000;
// Same host observation, evaluated at build age. Availability is independently
// fresh at bind: this differential isolates quota, not provider readiness.
export function quotaCatalog(buildAge, bindAge, pool = 'anthropic_shared', scoped = false) {
  const c = lawCatalog(fixture, fixture.intent);
  buildAge = Math.round(buildAge * 1000) / 1000; bindAge = Math.round(bindAge * 1000) / 1000;
  const at = observed + Math.round(bindAge * 1000);
  c.routing_law.pools = {};
  for (const p of ['openai_codex', 'anthropic_shared']) {
    const age = p === pool ? buildAge : 0;
    const obs = p === pool ? observed : at;
    c.routing_law.pools[p] = {observed_at_ms: obs, valid_until_ms: obs + 600000,
      windows: [{used_percent: p === pool ? 0 : 90, resets_at_ms: observed + 86400000, window_minutes: 10080}]};
    if (scoped) c.routing_law.pools[p].plan = p === 'openai_codex' ? 'codex:plus' : 'claude:max:default_claude_max_20x';
    for (const row of c.candidates.filter(r => r.quota_pool === p)) {
      const raw = p === pool ? 1 : .1;
      row.availability_observed_at_ms = at - 1; row.availability_valid_until_ms = at + 120000;
      row.quota_evidence = {observed_at_ms: obs, observed_remaining_fraction: raw,
        fresh_until_ms: obs + 120000, retention_until_ms: obs + 600000, reset_at_ms: observed + (scoped ? 3600000 : 86400000),
        capacity_fraction: p === 'openai_codex' ? .4 : .6, limiting_reset_at_ms: observed + (scoped ? 3600000 : 86400000)};
      row.quota_observed_at_ms = age > 600 ? null : obs;
      row.quota_remaining_fraction = age > 600 ? null : age <= 120 ? raw : raw - .02 * age / 60;
      row.quota_valid_until_ms = age > 600 ? null : obs + (age <= 120 ? 120000 : 600000);
      if (scoped && !c.routing_law.pools[p].windows.some(w => w.applies_to)) c.routing_law.pools[p].windows.push({used_percent: 10, resets_at_ms: observed + 3600000,
        window_minutes: 300, applies_to: [row.model], share_of_weekly: .2, bucket: 'model-' + row.model});
    }
  }
  c.candidates.filter(r => r.quota_pool === 'none').forEach(r => {
    r.availability_observed_at_ms = at - 1; r.availability_valid_until_ms = at + 120000;
  });
  return c;
}
export const request = 'Explain the routing rule.';

// Independent specification oracle. Takes observations, not Core results or
// host-estimated fields. Zero is known exhaustion (the host's explicit zero
// exception), never dispatchable; positive retained estimates need >5%.
export function quotaOracle(observation, decisionTime) {
  const ageMS = decisionTime - observation.observed_at_ms;
  const unknown = basis => ({remaining:null, observed:null, until:null, basis});
  if(ageMS < 0) return unknown('unknown');
  if(ageMS > 600000 || (observation.reset_at_ms != null && decisionTime >= observation.reset_at_ms))
    return unknown('quota_evidence_expired');
  const rawPercent = observation.observed_remaining_fraction * 100;
  if(ageMS <= 120000) return {remaining:rawPercent/100, observed:observation.observed_at_ms,
    until:observation.observed_at_ms+120000, basis:'fresh'};
  const percent = rawPercent === 0 ? 0 : rawPercent - ageMS / 30000;
  if(rawPercent !== 0 && percent <= 5 + 1e-12) return unknown('unknown');
  return {remaining:percent/100, observed:observation.observed_at_ms,
    until:Math.min(observation.observed_at_ms+600000,observation.reset_at_ms ?? Infinity), basis:'retained_estimate'};
}

// Rebuild independently at bind: remove quota_evidence so Core cannot
// recompute using the same implementation on both sides of the comparison.
export function oracleCatalog(catalog, decisionTime) {
  const expected = structuredClone(catalog), scores={}, poolScores=new Map();
  for(const row of expected.candidates) {
    const evidence=row.quota_evidence;
    if(!evidence) continue;
    const q=quotaOracle(evidence,decisionTime);
    row.quota_remaining_fraction=q.remaining; row.quota_observed_at_ms=q.observed;
    // Legacy wire expiry is exclusive, while host quota boundaries are
    // inclusive. One millisecond adapts that encoding, not the estimate.
    row.quota_valid_until_ms=q.until == null ? null : q.until+1;
    delete row.quota_evidence;
    const hours=evidence.limiting_reset_at_ms == null ? 168 : Math.max(1,(evidence.limiting_reset_at_ms-decisionTime)/3600000);
    const score=q.remaining == null ? null : evidence.capacity_fraction*q.remaining/hours;
    if(score != null) scores[row.model]=Math.round(Math.min(score,1)*1e9);
    if(!poolScores.has(row.quota_pool)) poolScores.set(row.quota_pool,score);
  }
  const pools=[...poolScores.keys()].sort((a,b)=>{
    const x=poolScores.get(a),y=poolScores.get(b);
    if(x == null && y != null) return 1;
    if(y == null && x != null) return -1;
    if(x != null && y != null && x !== y) return y-x;
    return a==='openai_codex'?-1:b==='openai_codex'?1:0;
  });
  const rank=row=>pools.includes(row.quota_pool)?pools.indexOf(row.quota_pool):pools.length;
  expected.candidates.sort((a,b)=>rank(a)-rank(b)); expected.quota_scores=scores;
  return expected;
}
