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
        fresh_until_ms: obs + 120000, retention_until_ms: obs + 600000, reset_at_ms: observed + 86400000};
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
