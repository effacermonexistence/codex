'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-timeline.js');
require('../src/objective-metrics.js');
require('../src/objective-search.js');
const S=globalThis.LuaObjectiveSearch,M=globalThis.LuaObjectiveMetrics;
const compound=(id)=>({id,name:`Synthetic ${id}`,halfLifeDays:2,tmaxDays:1});
const phase=(id,compoundId,eventsPerWeek=2)=>({id,compoundId,startWeek:1,endWeek:4,weeklyMg:10,eventsPerWeek});
const plan=()=>({version:1,startDate:null,compounds:[compound('a'),compound('b')],
 phases:[phase('pa','a'),phase('pb','b')]});

test('search enumerates bounded frequency variants and preserves every fixed input',()=>{
 const source=plan(),unchanged=structuredClone(source),result=S.search(source);
 assert.deepEqual(source,unchanged);
 assert.equal(result.status,'computed');
 assert.equal(result.scope,'single_phase_frequency_changes_only');
 assert.equal(result.examined,9);
 assert.equal(result.completeWithinScope,true);
 assert.equal(result.candidates[0].id,'baseline');
 assert.equal(result.candidates[0].onTechnicalFrontier,true);
 for(const candidate of result.candidates){
  const check=M.compare(source,candidate.plan);
  assert.equal(check.comparable,true);
  assert.equal(candidate.scores.eventCount,candidate.plan.phases.reduce((n,p)=>n+4*p.eventsPerWeek,0));
  assert.equal(candidate.plan.phases.filter((p,i)=>p.eventsPerWeek!==source.phases[i].eventsPerWeek).length,candidate.change===null?0:1);
 }
 assert.deepEqual(result.clinicalOptimization,{status:'unavailable',recommendedPlan:null,pctPlan:null,
  reason:'no_validated_personal_benefit_harm_or_recovery_model'});
});

test('Pareto preserves the frequency-versus-swing and cross-compound tradeoffs',()=>{
 const result=S.search(plan());
 assert.ok(result.candidates.every(item=>item.onTechnicalFrontier));
 const a=result.candidates.find(item=>item.id==='pa:1');
 const b=result.candidates.find(item=>item.id==='pb:1');
 assert.ok(a&&b);
 assert.equal(a.scores.eventCount,b.scores.eventCount);
 assert.notDeepEqual(a.scores.swingByCompound,b.scores.swingByCompound);
});

test('empty and oversized inputs abstain rather than silently searching part of a plan',()=>{
 const empty={version:1,startDate:null,compounds:[],phases:[]};
 assert.equal(S.search(empty).reason,'no_phases');
 const many={...plan(),phases:Array.from({length:5},(_,i)=>({
  ...phase(`p${i}`,'a'),startWeek:i+1,endWeek:i+1}))};
 assert.equal(S.search(many).reason,'phase_limit');
 const dense={...plan(),phases:[{...phase('pa','a'),endWeek:24,eventsPerWeek:28}]};
 assert.equal(S.search(dense).reason,'event_limit');
});

test('candidate cap is disclosed rather than reported as complete coverage',()=>{
 const source={version:1,startDate:null,
  compounds:['a','b','c','d'].map(compound),
  phases:['a','b','c','d'].map((id,i)=>({...phase(`p${id}`,id,i?6:7),endWeek:24}))};
 const result=S.search(source);
 assert.equal(result.status,'computed');
 assert.ok(result.skippedCandidates>0);
 assert.equal(result.completeWithinScope,false);
 assert.ok(result.candidates.every(item=>item.scores.eventCount<=600));
});
