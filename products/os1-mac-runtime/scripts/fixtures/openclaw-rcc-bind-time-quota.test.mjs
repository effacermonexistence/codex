import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {clockOf, routeOf} from '../routing-law-replay.mjs';
import {quotaCatalog,request,quotaOracle,oracleCatalog} from './bind-time-quota-fixture.mjs';
test('Nov 9 bind at age 121.8s equals a host rebuild at 121.8s (built at 119s)', () => {
  const reused = routeOf(request, quotaCatalog(119, 121.8));
  const rebuilt = routeOf(request, quotaCatalog(121.8, 121.8));
  assert.equal(reused.route, rebuilt.route);
  assert.ok(Math.abs(reused.law.eq - rebuilt.law.eq) < 1e-9);
  assert.deepEqual(reused.law.rates, rebuilt.law.rates);
});

test('both pools and scoped per-plan windows retain identical argmin, EQ and flags across reuse', () => {
  for(const pool of ['openai_codex','anthropic_shared']) for(const scoped of [false,true]) {
    for(const [build,bind] of [[119,121.8],[120,120],[120,120.001],[121,400],[599,600],[599,601]]) {
      const a=routeOf(request,quotaCatalog(build,bind,pool,scoped));
      const b=routeOf(request,quotaCatalog(bind,bind,pool,scoped));
      assert.equal(a.route,b.route,`${pool} ${build}->${bind}`);
      assert.ok(Math.abs(a.law.eq-b.law.eq)<1e-9);
      assert.deepEqual(a.law.rates,b.law.rates);
      assert.deepEqual(a.law.quota_evidence,b.law.quota_evidence);
    }
  }
});
test('expired reading: receipt names pool, reason, exact row count; no silent disappearance', () => {
  const c=quotaCatalog(119,601), result=routeOf(request,c);
  assert.deepEqual(result.law.bind_exclusions.find(e=>e.pool==='anthropic_shared' && e.reason==='quota_evidence_expired'),
    {pool:'anthropic_shared',reason:'quota_evidence_expired',count:c.candidates.filter(r=>r.quota_pool==='anthropic_shared').length});
});
test('seeded property: random build/bind ages 0–700 seconds', () => {
  let seed=87123; const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/2**32);
  for(let i=0;i<200;i++) {
    const build=random()*700,bind=build+random()*(700-build),pool=i%2?'openai_codex':'anthropic_shared';
    const a=routeOf(request,quotaCatalog(build,bind,pool));
    const b=routeOf(request,quotaCatalog(bind,bind,pool));
    assert.equal(a.route,b.route); assert.ok(Math.abs(a.law.eq-b.law.eq)<1e-9); assert.deepEqual(a.law.quota_evidence,b.law.quota_evidence);
  }
});

test('legacy expiry unchanged; retention never extends provider availability, reset or dispatch floor',async()=>{
  const {dispatchable,quotaAt}=await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  const at=1794259847000,c=quotaCatalog(119,121.8).candidates.find(c=>c.quota_pool==='anthropic_shared');
  const legacy={...c};delete legacy.quota_evidence;
  assert.equal(dispatchable(legacy,null,at+121800),false);
  assert.equal(dispatchable(c,null,at+121800),true);
  assert.equal(dispatchable({...c,availability_valid_until_ms:at+120000},null,at+121800),false);
  assert.equal(quotaAt({...c,quota_evidence:{...c.quota_evidence,reset_at_ms:at+121000}},at+121800).basis,'quota_evidence_expired');
  assert.equal(quotaAt({...c,quota_evidence:{...c.quota_evidence,observed_remaining_fraction:.08}},at+121800).remaining,null);
});

// These compare Core against a separately calculated oracle, never two
// catalogs whose common quota_evidence makes both sides call quotaAt.
test('independent oracle: exact boundaries, reset, future, floor and seeded grid',async()=>{
  const {quotaAt,quotaCatalogAt}=await import('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs');
  const ages=[-1,0,119999,120000,120001,121000,121800,599999,600000,600001,700000];
  let seed=0x7186; const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/2**32);
  for(let n=0;n<200;n++) ages.push(Math.floor(random()*701002)-1000);
  const sameQuota=(actual,expected)=>{
    for(const key of ['observed','until','basis']) assert.equal(actual[key],expected[key],key);
    if(expected.remaining == null) assert.equal(actual.remaining,null);
    else assert.ok(Math.abs(actual.remaining-expected.remaining)<1e-12);
  };
  let cases=0;
  for(const age of ages) for(const raw of [0,.05,.09,.09033333333333333,.1,.25,1]) {
    const at=1794259847000;
    for(const reset of [null,at+120000,at+600000,at+3600000]) {
      const evidence={observed_at_ms:at,observed_remaining_fraction:raw,
        fresh_until_ms:at+120000,retention_until_ms:at+600000,reset_at_ms:reset};
      sameQuota(quotaAt({quota_evidence:evidence},at+age),quotaOracle(evidence,at+age)); cases++;
    }
  }
  // Mutation controls: a constant/fresh-only or a zero-quota implementation
  // must fail this oracle; this is not a self-consistency-only differential.
  const evidence={observed_at_ms:1000,observed_remaining_fraction:1,reset_at_ms:null};
  assert.notDeepEqual(quotaOracle(evidence,122800),{remaining:1,observed:1000,until:121000,basis:'fresh'});
  assert.notEqual(quotaOracle(evidence,122800).remaining,0);
  for(const pool of ['openai_codex','anthropic_shared']) for(const scoped of [false,true]) {
    for(const age of [0,120,120.001,121,121.8,400,599,600,600.001,601]) {
      const c=quotaCatalog(119,age,pool,scoped),now=clockOf(c);
      const actual=quotaCatalogAt(c,now),expected=oracleCatalog(c,now);
      assert.deepEqual(actual.candidates.map(r=>r.id),expected.candidates.map(r=>r.id),'pool order');
      assert.deepEqual(actual.quota_scores,expected.quota_scores,'quota scores');
      const a=routeOf(request,c),b=routeOf(request,expected);
      assert.equal(a.route,b.route); assert.ok(Math.abs(a.law.eq-b.law.eq)<1e-9);
      assert.deepEqual(a.law.rates,b.law.rates);
    }
  }
  console.log(`independent quota oracle: ${cases} scalar vectors + 40 routing vectors`);
});
