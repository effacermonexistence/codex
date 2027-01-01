'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-timeline.js');
require('../src/objective-metrics.js');
const M=globalThis.LuaObjectiveMetrics;

// Synthetic arithmetic fixtures only; no drug choice or clinical dose example.
const A={id:'A',name:'Synthetic A',halfLifeDays:2,tmaxDays:1};
const B={id:'B',name:'Synthetic B',halfLifeDays:3,tmaxDays:1.5};
const phase=(id,compoundId,startWeek,endWeek,weeklyMg,eventsPerWeek)=>
 ({id,compoundId,startWeek,endWeek,weeklyMg,eventsPerWeek});
const plan=(eventsPerWeek=1)=>({version:1,startDate:null,compounds:[A],
 phases:[phase('p','A',1,4,10,eventsPerWeek)]});

test('summarizes input arithmetic and a fixed quarter-day active model window only',()=>{
 const input=plan(2),before=structuredClone(input),result=M.summarize(input);
 assert.deepEqual(input,before);
 assert.equal(result.weeks,4);
 assert.equal(result.horizonDay,28);
 assert.equal(result.sampleStepDays,0.25);
 assert.equal(result.compounds[0].totalEnteredMg,40);
 assert.deepEqual(result.compounds[0].weeklyMg,[10,10,10,10]);
 assert.equal(result.compounds[0].eventCount,8);
 assert.ok(result.compounds[0].activeWindow.sampledAuc>0);
 assert.ok(result.compounds[0].activeWindow.sampledPeak>0);
 assert.ok(result.compounds[0].activeWindow.lastWeekRangeFraction>0);
 assert.deepEqual([result.clinicalResponse,result.clinicalRisk,result.pct],
  ['unknown','unknown','unknown']);
});

test('same per-week input isolates a frequency comparison without a clinical winner',()=>{
 const result=M.compare(plan(1),plan(2));
 assert.equal(result.comparable,true);
 assert.deepEqual(result.reasons,[]);
 assert.equal(result.comparison.length,1);
 const item=result.comparison[0];
 assert.equal(item.eventCountA,4);
 assert.equal(item.eventCountB,8);
 assert.equal(item.eventCountDeltaBminusA,4);
 assert.ok(item.lastWeekRangeFractionB<item.lastWeekRangeFractionA);
 assert.equal(item.proxyDominance,'tradeoff');
 assert.equal(result.calendarStartAlignment,'relative_D0_only');
 assert.deepEqual([result.clinicalWinner,result.clinicalResponse,result.clinicalRisk,result.pct],
  ['unknown','unknown','unknown','unknown']);
});

test('same cumulative amount with different weekly allocation is not a shape-only comparison',()=>{
 const first={...plan(),phases:[phase('p1','A',1,2,10,1),phase('p2','A',3,4,20,1)]};
 const second={...plan(),phases:[phase('p1','A',1,2,20,1),phase('p2','A',3,4,10,1)]};
 assert.equal(M.summarize(first).compounds[0].totalEnteredMg,60);
 assert.equal(M.summarize(second).compounds[0].totalEnteredMg,60);
 const result=M.compare(first,second);
 assert.equal(result.comparable,false);
 assert.ok(result.reasons.includes('weekly_input_differs:A:week1'));
 assert.equal(result.comparison,null);
});

test('different total input, model assumption, compound identity or horizon blocks comparison',()=>{
 const base=plan();
 const total={...base,phases:[{...base.phases[0],weeklyMg:11}]};
 const model={...base,compounds:[{...A,tmaxDays:1.2}]};
 const ids={...base,compounds:[{...A,id:'B'}],phases:[{...base.phases[0],compoundId:'B'}]};
 const horizon={...base,phases:[{...base.phases[0],endWeek:3}]};
 assert.ok(M.compare(base,total).reasons.includes('cumulative_input_differs:A'));
 assert.ok(M.compare(base,model).reasons.includes('compound_definition_differs:A'));
 assert.ok(M.compare(base,ids).reasons.includes('compound_id_set_differs'));
 assert.ok(M.compare(base,horizon).reasons.includes('modeled_duration_differs'));
});

test('compound order and plan calendar labels do not change relative D0 comparison',()=>{
 const first={version:1,startDate:'2028-01-01',compounds:[A,B],phases:[
  phase('pa','A',1,2,10,1),phase('pb','B',1,2,15,2)]};
 const second={version:1,startDate:'2029-01-01',compounds:[B,A],phases:[
  phase('pb','B',1,2,15,2),phase('pa','A',1,2,10,1)]};
 const result=M.compare(first,second);
 assert.equal(result.comparable,true);
 assert.deepEqual(result.comparison.map(item=>item.proxyDominance),['tie','tie']);
 assert.equal(result.calendarStartAlignment,'relative_D0_only');
});

test('unused compound and empty plan remain explicit, not fabricated responses',()=>{
 const source={...plan(),compounds:[A,B]};
 const unused=M.summarize(source).compounds[1];
 assert.equal(unused.eventCount,0);
 assert.equal(unused.totalEnteredMg,0);
 assert.equal(unused.activeWindow.lastWeekRangeFraction,null);
 assert.equal(M.compare(source,source).comparison[1].proxyDominance,'not_applicable');
 const empty={version:1,startDate:null,compounds:[],phases:[]};
 assert.equal(M.compare(empty,empty).comparable,false);
 assert.ok(M.compare(empty,empty).reasons.includes('no_modeled_duration'));
});
