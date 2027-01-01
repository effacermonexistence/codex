'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/stack.js');
require('../src/plan-compare.js');
const {compare}=globalThis.LuaPlanCompare;
const one={id:'a',name:'Synthetic A',concentrationMgMl:2,volumeMlWeek:3,
 dosesPerWeek:2,halfLifeDays:8,tmaxDays:1};
const two={id:'b',name:'Synthetic B',concentrationMgMl:3,volumeMlWeek:2,
 dosesPerWeek:1,halfLifeDays:12,tmaxDays:2};
const config=(a=one,b=two,weeks=4)=>({weeks,compounds:[a,b]});
const near=(actual,expected)=>assert.ok(Math.abs(actual-expected)<1e-10,`${actual} != ${expected}`);

test('same scenarios align exact shared model days with zero arithmetic difference',()=>{
 const result=compare(config(),config());
 assert.equal(result.commonEndDay,Math.min(globalThis.LuaStack.simulate(config()).maxDay,globalThis.LuaStack.simulate(config()).maxDay));
 assert.deepEqual(result.series.map(series=>series.id),['a','b']);
 assert.ok(result.series.every(series=>series.points.length>50));
 for(const series of result.series)for(const point of series.points)near(point.difference,0);
 assert.equal(result.clinicalRanking,null);
 assert.equal(result.bloodConcentration,null);
 assert.equal(result.pctStartDay,null);
});

test('changing only one entered amount changes only that compound relative index',()=>{
 const result=compare(config(),config({...one,volumeMlWeek:6}));
 const [changed,unchanged]=result.series;
 for(const point of changed.points){near(point.b,2*point.a);near(point.difference,point.a)}
 for(const point of unchanged.points)near(point.difference,0);
});

test('compound order does not change the identity of the compared line',()=>{
 const result=compare(config(one,two),config(two,one));
 assert.deepEqual(result.series.map(series=>series.id),['a','b']);
 for(const series of result.series)for(const point of series.points)near(point.difference,0);
});

test('different plan durations compare only the common computed days and identify each input window',()=>{
 const result=compare(config(one,two,4),config(one,two,6));
 assert.equal(result.aInputEndDay,28);assert.equal(result.bInputEndDay,42);
 assert.ok(result.commonEndDay>28);
 for(const series of result.series){
  assert.ok(series.points.every(point=>point.day<=result.commonEndDay));
  assert.ok(series.points.at(-1).day<=result.commonEndDay);
 }
});

test('different compounds or different model assumptions are rejected instead of overlaid',()=>{
 assert.throws(()=>compare(config(),config(one,{...two,id:'c'})),/같은 두 성분/);
 assert.throws(()=>compare(config(),config({...one,tmaxDays:1.5},two)),/가정이 같아야/);
 assert.throws(()=>compare(config(),config({...one,name:'Different'},two)),/가정이 같아야/);
 assert.throws(()=>compare(config(),config({...one,halfLifeDays:9},two)),/가정이 같아야/);
});
