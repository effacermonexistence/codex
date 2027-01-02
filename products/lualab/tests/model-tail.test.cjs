'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-timeline.js');
require('../src/model-tail.js');
const T=globalThis.LuaModelTail;
const plan=()=>({version:1,startDate:null,
 compounds:[{id:'a',name:'Synthetic A',halfLifeDays:2,tmaxDays:1}],
 phases:[{id:'p',compoundId:'a',startWeek:1,endWeek:4,weeklyMg:10,eventsPerWeek:2}]});

test('uses the final modeled event and entered assumptions for a 3% arithmetic marker',()=>{
 const source=plan(),before=structuredClone(source),result=T.estimate(source);
 assert.deepEqual(source,before);
 assert.equal(result.status,'computed');
 assert.equal(result.fraction,0.03);
 assert.equal(result.assumptionSource,'user_entered_unverified');
 assert.equal(result.markers[0].lastEventDay,24.5);
 assert.equal(result.markers[0].modelMarkerDay,Number((24.5+1+2*Math.log2(1/0.03)).toFixed(2)));
 assert.deepEqual([result.combinedClinicalClearance,result.pctStartDate,result.recoveryPrediction],[null,null,null]);
});

test('dose changes do not turn a half-life marker into a clinical result',()=>{
 const a=plan(),b=plan();b.phases[0].weeklyMg=20;
 assert.equal(T.estimate(a).markers[0].modelMarkerDay,T.estimate(b).markers[0].modelMarkerDay);
 assert.equal(T.estimate(b).pctStartDate,null);
});

test('no entered events produce no fictitious tail marker',()=>{
 const empty={version:1,startDate:null,compounds:[],phases:[]};
 const result=T.estimate(empty);
 assert.equal(result.status,'not_computed');
 assert.deepEqual(result.markers,[]);
});
