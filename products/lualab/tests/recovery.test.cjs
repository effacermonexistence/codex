'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/io.js');
require('../src/recovery.js');
const {analyze}=globalThis.LuaRecovery;
const row=(change={})=>({date:'2024-01-01',time:'08:00',name:'총 테스토스테론',unit:'ng/dL',value:350,low:200,high:800,note:'',...change});

test('tracks only recognized measured markers and keeps population context separate',()=>{
  const result=analyze([
    row(),row({date:'2024-03-01',value:400}),
    row({name:'LH',unit:'mIU/mL',value:2}),
    row({name:'FSH',unit:'IU/L',value:3}),
    row({name:'유리 테스토스테론',unit:'pg/mL',value:8}),
    row({name:'총 테스토스테론',unit:'pg/mL',value:100})
  ],{lastUseDate:'2024-01-01',asOfDate:'2024-03-01'});
  assert.equal(result.elapsedDays,60);
  assert.deepEqual(result.missingMarkers,[]);
  assert.equal(result.unsupportedUnitRows,1);
  assert.deepEqual(result.series.map(group=>[group.marker,group.unit,group.samples.length]),[
    ['FSH','IU/L',1],['LH','mIU/mL',1],['TT','ng/dL',2]
  ]);
  const tt=result.series.find(group=>group.marker==='TT');
  assert.deepEqual(tt.samples.map(sample=>sample.daysSinceLastUse),[0,60]);
  assert.deepEqual(tt.observedChange,{fromDate:'2024-01-01',toDate:'2024-03-01',delta:50,direction:'higher'});
  assert.equal(result.populationContext.kind,'group_context');
  assert.equal(result.populationContext.horizonMonths,12);
  assert.equal(result.personalRecoveryDate,null);
  assert.equal(result.pctStartDate,null);
});

test('does not combine distinct units or infer trend from same-day samples',()=>{
  const result=analyze([
    row({name:'Total testosterone',unit:'ng/dL',value:350}),
    row({name:'Testosterone, total',unit:'ng/dL',time:'10:00',value:370}),
    row({name:'TT',unit:'nmol/L',time:'11:00',value:12}),
    row({name:'FSH',unit:'mIU/mL',value:0,low:1,high:null})
  ],{asOfDate:'2024-01-01'});
  const tt=result.series.filter(group=>group.marker==='TT');
  assert.equal(tt.length,2);
  assert.deepEqual(tt.map(group=>group.unit),['ng/dL','nmol/L']);
  assert.equal(tt[0].observedChange,null);
  assert.equal(tt[1].observedChange,null);
  assert.equal(result.series.find(group=>group.marker==='FSH').samples[0].referencePosition,'below');
  assert.equal(result.elapsedDays,null);
  assert.deepEqual(result.missingMarkers,['LH']);
});

test('trend compares only distinct post-use dates and never selects ambiguous duplicate dates',()=>{
  const beforeAndAfter=analyze([
    row({date:'2024-01-01',value:300}),
    row({date:'2024-02-01',value:400})
  ],{lastUseDate:'2024-01-15',asOfDate:'2024-03-01'});
  assert.equal(beforeAndAfter.series[0].observedChange,null);
  assert.deepEqual(beforeAndAfter.series[0].samples.map(sample=>sample.daysSinceLastUse),[-14,17]);

  const twoPostUse=analyze([
    row({date:'2024-01-01',value:300}),
    row({date:'2024-02-01',value:400}),
    row({date:'2024-03-01',value:450})
  ],{lastUseDate:'2024-01-15',asOfDate:'2024-03-01'});
  assert.deepEqual(twoPostUse.series[0].observedChange,{
    fromDate:'2024-02-01',toDate:'2024-03-01',delta:50,direction:'higher'
  });

  const duplicateLatest=analyze([
    row({date:'2024-02-01',value:400}),
    row({date:'2024-03-01',value:450}),
    row({date:'2024-03-01',time:'12:00',value:470})
  ],{lastUseDate:'2024-01-15',asOfDate:'2024-03-01'});
  assert.equal(duplicateLatest.series[0].observedChange,null);
});

test('rejects invalid dates and future evidence relative to the as-of date',()=>{
  assert.throws(()=>analyze([row()],{lastUseDate:'2024-02-30',asOfDate:'2024-03-01'}),/실제 날짜/);
  assert.throws(()=>analyze([row()],{lastUseDate:'2024-03-02',asOfDate:'2024-03-01'}),/늦어/);
  assert.throws(()=>analyze([row({date:'2024-03-02'})],{asOfDate:'2024-03-01'}),/기준일 뒤/);
  assert.throws(()=>analyze([row({value:Infinity})],{asOfDate:'2024-03-01'}),/숫자/);
});
