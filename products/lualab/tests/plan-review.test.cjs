'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-review.js');
require('../src/stack.js');
const {summarize}=globalThis.LuaPlanReview;
const config={weeks:8,compounds:[
 {id:'a',name:'Synthetic A',concentrationMgMl:2,volumeMlWeek:3,dosesPerWeek:2,halfLifeDays:8,tmaxDays:1},
 {id:'b',name:'Synthetic B',concentrationMgMl:3,volumeMlWeek:2,dosesPerWeek:1,halfLifeDays:12,tmaxDays:2}
]};

test('weight and target produce arithmetic only, without a regimen verdict',()=>{
 const result=summarize(config,{currentKg:80,targetKg:84});
 assert.equal(result.targetDifferenceKg,4);
 assert.equal(result.targetDifferencePerWeekKg,0.5);
 assert.deepEqual(result.components.map(c=>c.weeklyMg),[6,6]);
 assert.deepEqual(result.components.map(c=>c.mgPerKgWeek),[0.075,0.075]);
 assert.equal(result.determination,'unknown');
 assert.equal(Object.hasOwn(result,'recommendedDose'),false);
});

test('weight remains optional and target needs current weight',()=>{
 const absent=summarize(config);
 assert.equal(absent.currentKg,null);
 assert.equal(absent.components[0].mgPerKgWeek,null);
 assert.throws(()=>summarize(config,{targetKg:84}),TypeError);
 assert.throws(()=>summarize(config,{currentKg:0}),RangeError);
 assert.throws(()=>summarize(config,{currentKg:Infinity}),RangeError);
});

test('plan review distinguishes last input, modeled tail, and unknown PCT timing',()=>{
 const scenario={...config,weeks:4};
 const result=globalThis.LuaStack.simulate(scenario);
 const review=globalThis.LuaPlanReview.inspectCurve(scenario,result);
 assert.equal(review.inputWindowEndDay,28);
 assert.deepEqual(review.components.map(c=>c.lastInputDay),[24.5,21]);
 assert.ok(review.components.every(c=>Number.isFinite(c.indexAtWindowEnd)&&c.indexAtWindowEnd>=0));
 assert.ok(review.components.every(c=>c.accumulationVsFirstWeek>=1));
 assert.ok(review.components.every(c=>c.lastWeekSwingPercent>=0&&c.lastWeekSwingPercent<=100));
 assert.equal(review.clinicalRisk,'unknown');
 assert.equal(review.pctStartDay,'unknown');
 assert.throws(()=>globalThis.LuaPlanReview.inspectCurve(config,result),TypeError);
});
