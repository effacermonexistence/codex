#!/usr/bin/env node
// Offline Core law latency only. Real frozen table + synthetic candidate IDs,
// no provider calls, live state, owner messages or installed runtime reads.
import {performance} from 'node:perf_hooks';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {lawCatalog, routeOf, clockOf} from './routing-law-replay.mjs';
const fixture = JSON.parse(readFileSync(new URL('./fixtures/routing-law-owner-questions.json', import.meta.url))).questions.find(q => q.n === 1);
export function latencyCatalog(size) {
  const c = lawCatalog(fixture, fixture.intent), at = clockOf(c);
  // Distinct account/config identities, actual table model/effort rows. Read
  // scope only so all N are evaluated rather than silently measuring N/2.
  const rows = c.candidates.filter(r => r.scope === 'read_only' && r.surface !== 'local' && c.model_tiers?.[r.model] && r.availability === 'available' && r.quota_remaining_fraction > 0);
  c.candidates = Array.from({length: size}, (_,i) => ({...structuredClone(rows[i % rows.length]),
    id: 'latency-' + i, account_id: 'fixture-' + Math.floor(i / rows.length)}));
  c.owner_scope = 'read_only';
  const models = new Set(c.candidates.map(r=>r.model));
  for(const key of ['model_tiers','quota_scores']) if(c[key]) c[key]=Object.fromEntries(Object.entries(c[key]).filter(([m])=>models.has(m)));
  if(c.native_reference_efforts) c.native_reference_efforts=Object.fromEntries(Object.entries(c.native_reference_efforts).map(([p,entries])=>
    [p,Object.fromEntries(Object.entries(entries).filter(([m])=>models.has(m)))]));
  c.candidates.forEach(r => { r.availability_observed_at_ms = at - 1; });
  return c;
}
export function measureLatency(size, runs = 200) {
  if (runs < 200) throw new Error('at least 200 measured runs required');
  const c = latencyCatalog(size), request = 'Explain the routing rule.';
  for (let i=0; i<10; i++) routeOf(request,c);
  const times=[]; let result;
  for(let i=0;i<runs;i++) { const start=performance.now(); result=routeOf(request,c); times.push(performance.now()-start); }
  times.sort((a,b)=>a-b);
  return {candidates:size, evaluated:result.law.candidates.length, runs, median_ms:times[Math.floor(runs*.5)],
    p95_ms:times[Math.ceil(runs*.95)-1]};
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const rows = [64,136,400,1024].map(n=>measureLatency(n));
  console.log(JSON.stringify({node:process.version,platform:process.platform,arch:process.arch,rows},null,2));
}
