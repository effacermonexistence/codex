'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/io.js');
require('../src/plan-evidence.js');
const {assess}=globalThis.LuaPlanEvidence;
const row=(change={})=>({
  date:'2024-01-01',time:'08:00',name:'헤마토크릿',unit:'%',
  value:45,low:40,high:50,note:'',...change
});
const category=(report,id)=>report.categories.find(item=>item.id===id);

test('unlinked person never reads supplied rows or exposes their values',()=>{
  const input={linked:false,asOfDate:'2024-02-01'};
  Object.defineProperty(input,'rows',{get(){throw new Error('records were read')}});
  const result=assess(input);
  assert.equal(result.linkStatus,'not_linked');
  assert.equal(result.recordStatus,'not_linked');
  assert.equal(result.rowsConsidered,0);
  assert.ok(result.categories.every(item=>item.status==='not_linked'&&item.series.length===0));
  assert.equal(JSON.stringify(result).includes('45'),false);
  assert.equal(result.clinicalDetermination,'unknown');
  assert.equal(result.optimality,'unknown');
  assert.equal(result.pctStartDate,null);
});

test('confirmed person with no local rows remains empty rather than safe',()=>{
  const result=assess({linked:true,rows:[],asOfDate:'2024-02-01'});
  assert.equal(result.linkStatus,'linked_user_confirmed');
  assert.equal(result.recordStatus,'empty');
  assert.ok(result.categories.every(item=>item.status==='no_local_record'));
  assert.equal(result.clinicalDetermination,'unknown');
  assert.equal(result.causalAttribution,'unknown');
  assert.throws(()=>assess({linked:true,rows:[{bad:true}],asOfDate:'2024-02-01'}),/검사일/);
});

test('latest same-day values remain visible but do not form a trend',()=>{
  const result=assess({linked:true,asOfDate:'2024-03-01',rows:[
    row(),row({date:'2024-03-01',value:49}),row({date:'2024-03-01',time:'10:00',value:51})
  ]});
  const series=category(result,'blood_count').series[0];
  assert.equal(series.latestStatus,'ambiguous');
  assert.equal(series.latest,null);
  assert.deepEqual(series.latestSamples.map(sample=>sample.value),[49,51]);
  assert.deepEqual(series.latestSamples.map(sample=>sample.referencePosition),['within','above']);
  assert.equal(series.trendStatus,'ambiguous_same_day');
  assert.equal(series.observedChange,null);
});

test('exact names and units stay separate; own lab range is used per observation',()=>{
  const result=assess({linked:true,asOfDate:'2024-04-01',rows:[
    row({value:45,low:40,high:50}),
    row({date:'2024-03-01',value:49,low:50,high:60}),
    row({date:'2024-03-01',name:'HCT',unit:'%',value:48}),
    row({date:'2024-03-01',unit:'fraction',value:0.48,low:null,high:null}),
    row({date:'2024-03-01',name:'ALT',unit:'U/L',value:20,low:null,high:40}),
    row({date:'2024-03-01',name:'총 테스토스테론',unit:'ng/dL',value:300}),
    row({date:'2024-03-01',name:'estradiol',unit:'pg/mL',value:30}),
    row({date:'2024-03-01',name:'SHBG',unit:'nmol/L',value:25})
  ]});
  const blood=category(result,'blood_count');
  assert.equal(blood.series.length,3);
  const hematocrit=blood.series.find(item=>item.name==='헤마토크릿'&&item.unit==='%');
  assert.equal(hematocrit.latest.referencePosition,'below');
  assert.deepEqual([hematocrit.latest.low,hematocrit.latest.high],[50,60]);
  assert.equal(hematocrit.trendStatus,'comparable');
  assert.equal(hematocrit.observedChange.delta,4);
  assert.equal(blood.series.find(item=>item.unit==='fraction').latest.referencePosition,'unknown');
  assert.equal(category(result,'liver').series[0].marker,'ALT');
  assert.deepEqual(category(result,'sex_hormones').series.map(item=>item.marker),['E2','SHBG','TT']);
  assert.equal(result.clinicalDetermination,'unknown');
});

test('as-of date excludes later saved rows without treating them as absent',()=>{
  const result=assess({linked:true,asOfDate:'2024-02-01',rows:[
    row(),row({date:'2024-03-01',name:'LDL 콜레스테롤',unit:'mg/dL',value:130})
  ]});
  assert.equal(result.rowsConsidered,1);
  assert.equal(result.excludedAfterAsOf,1);
  assert.equal(category(result,'lipids').status,'no_local_record');
  assert.throws(()=>assess({linked:true,rows:[],asOfDate:'2024-02-30'}),/실제 날짜/);
});
