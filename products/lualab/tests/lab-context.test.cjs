'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/io.js');
require('../src/lab-context.js');
const {analyze}=globalThis.LuaLabContext;
const row=(change={})=>({date:'2024-01-01',time:'08:00',name:'총 테스토스테론',unit:'ng/dL',value:300,low:200,high:700,note:'',...change});

test('uses each observation own lab interval and separates marker units',()=>{
  const rows=[
    row({value:150,low:200,high:700}),
    row({date:'2024-03-01',value:400,low:500,high:900}),
    row({date:'2024-03-01',name:'총 테스토스테론',unit:'nmol/L',value:12,low:null,high:null})
  ];
  const report=analyze(rows,{asOfDate:'2024-04-01'});
  const ng=report.series.find(group=>group.unit==='ng/dL');
  assert.equal(report.series.length,2);
  assert.deepEqual(ng.samples.map(sample=>sample.referencePosition),['below','below']);
  assert.equal(report.series.find(group=>group.unit==='nmol/L').samples[0].referencePosition,'unknown');
  assert.equal(ng.latestVsBaseline.absolute,250);
  assert.ok(Math.abs(ng.latestVsBaseline.percent-166.6666666667)<1e-9);
  assert.equal(ng.latestVsBaseline.fromDate,'2024-01-01');
  assert.equal(ng.latestVsBaseline.toDate,'2024-03-01');
  assert.deepEqual(rows[0],row({value:150,low:200,high:700}));
});

test('user-selected baseline date is exact, and zero baseline has no percentage',()=>{
  const rows=[row({value:4}),row({date:'2024-02-01',value:0}),row({date:'2024-03-01',value:8})];
  const picked=analyze(rows,{baselineDate:'2024-02-01',asOfDate:'2024-03-01'}).series[0];
  assert.equal(picked.baseline.kind,'selected_date');
  assert.equal(picked.latestVsBaseline.absolute,8);
  assert.equal(picked.latestVsBaseline.percent,null);
  const missing=analyze(rows,{baselineDate:'2024-02-15',asOfDate:'2024-03-01'}).series[0];
  assert.equal(missing.baselineStatus,'missing');
  assert.equal(missing.latestVsBaseline,null);
});

test('ambiguous repeated dates are preserved but never selected as a comparison',()=>{
  const rows=[row(),row({time:'10:00',value:340}),row({date:'2024-02-01',value:400})];
  const report=analyze(rows,{asOfDate:'2024-02-01'}).series[0];
  assert.equal(report.samples.length,3);
  assert.equal(report.baselineStatus,'ambiguous');
  assert.equal(report.baseline,null);
  assert.equal(report.latestVsBaseline,null);
  assert.equal(report.observedChange,null);
  const later=analyze([row({value:300}),row({date:'2024-02-01',value:400}),row({date:'2024-02-01',time:'10:00',value:410})],{asOfDate:'2024-02-01'}).series[0];
  assert.equal(later.latestStatus,'ambiguous');
  assert.equal(later.latest,null);
  assert.equal(later.observedChange,null);
});

test('selection never mixes names, as-of snapshot excludes later rows, invalid dates fail',()=>{
  const rows=[row(),row({date:'2024-03-01',value:400}),row({name:'유리 테스토스테론',unit:'pg/mL',value:8})];
  const report=analyze(rows,{selected:[{name:'총 테스토스테론',unit:'ng/dL'},{name:'LH',unit:'mIU/mL'}],asOfDate:'2024-02-01'});
  assert.equal(report.excludedAfterAsOf,1);
  assert.deepEqual(report.series.map(group=>[group.name,group.samples.length]),[['LH',0],['총 테스토스테론',1]]);
  assert.throws(()=>analyze(rows,{baselineDate:'2024-02-30'}),/실제 날짜/);
  assert.throws(()=>analyze(rows,{selected:[{name:'',unit:'ng/dL'}]}),/확인/);
  assert.throws(()=>analyze([row({value:Infinity})]),/숫자/);
});
