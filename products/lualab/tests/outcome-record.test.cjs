'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/outcome-record.js');
const R=globalThis.LuaOutcomeRecord;
const asOfDate='2025-12-31';
const observation=(overrides={})=>({id:'o1',date:'2025-10-10',weightKg:null,bodyFatPct:null,
 bloodPressure:null,strength:[],symptoms:[],labs:[],...overrides});
const document=(overrides={})=>({version:1,subject:{localId:'subject_1',attestedSamePerson:false},
 observations:[observation()],...overrides});
const options={asOfDate};

test('identity is explicit and no other local store is read',()=>{
 const previousStore=Object.getOwnPropertyDescriptor(globalThis,'localStorage');
 const previousLab=Object.getOwnPropertyDescriptor(globalThis,'LabIO');
 Object.defineProperty(globalThis,'localStorage',{configurable:true,get(){throw Error('storage read')}});
 Object.defineProperty(globalThis,'LabIO',{configurable:true,get(){throw Error('lab store read')}});
 try{
  const result=R.clean(document(),options);
  assert.deepEqual(result.subject,{localId:'subject_1',attestedSamePerson:false});
  assert.equal(result.observations.length,1);
  assert.throws(()=>R.clean({...document(),subject:{localId:'subject_1'}},options),/missing attestedSamePerson/);
 }finally{
  if(previousStore)Object.defineProperty(globalThis,'localStorage',previousStore);
  else delete globalThis.localStorage;
  if(previousLab)Object.defineProperty(globalThis,'LabIO',previousLab);
  else delete globalThis.LabIO;
 }
});

test('missing and entered zero stay distinct across exact user observations',()=>{
 const source=document({subject:{localId:'subject_1',attestedSamePerson:true},observations:[observation({
  bodyFatPct:0,bloodPressure:{systolicMmHg:0,diastolicMmHg:0},
  strength:[{exercise:'Lift A',loadKg:0,reps:0}],
  symptoms:[{name:'fatigue',severity:0}],
  labs:[{name:'ALT',unit:'U/L',value:0,low:0,high:40}]
 })]});
 const result=R.clean(source,options);
 assert.equal(result.observations[0].weightKg,null);
 assert.equal(result.observations[0].bodyFatPct,0);
 assert.equal(result.observations[0].bloodPressure.systolicMmHg,0);
 assert.equal(result.observations[0].strength[0].reps,0);
 assert.equal(result.observations[0].symptoms[0].severity,0);
 assert.deepEqual(result.observations[0].labs[0],{name:'ALT',unit:'U/L',value:0,low:0,high:40});
 assert.deepEqual(R.parse(R.json(source,options),options),result);
 assert.deepEqual(source.observations[0].labs[0],{name:'ALT',unit:'U/L',value:0,low:0,high:40});
 assert.equal(Object.hasOwn(result,'predictedGain'),false);
 assert.equal(Object.hasOwn(result,'causalEffect'),false);
});

test('same-day entries stay separate and no measurement is invented',()=>{
 const source=document({observations:[observation(),observation({id:'o2',weightKg:63})]});
 const result=R.clean(source,options);
 assert.deepEqual(result.observations.map(row=>[row.id,row.date,row.weightKg]),
  [['o1','2025-10-10',null],['o2','2025-10-10',63]]);
 assert.deepEqual(result.observations[0].labs,[]);
});

test('future or impossible dates, duplicate IDs and unrecognized fields reject atomically',()=>{
 const source=document();
 assert.throws(()=>R.clean({...source,observations:[observation({date:'2025-02-30'})]},options),/real YYYY-MM-DD/);
 assert.throws(()=>R.clean({...source,observations:[observation({date:'2026-01-01'})]},options),/after the analysis date/);
 assert.throws(()=>R.clean({...source,observations:[observation(),observation({id:'O1'})]},options),/unique/);
 assert.throws(()=>R.clean({...source,observations:[observation({newField:'x'})]},options),/unsupported field/);
 assert.throws(()=>R.clean({...source,subject:{localId:'subject_1',attestedSamePerson:true,verifiedByLab:true}},options),/unsupported field/);
 assert.throws(()=>R.clean(source,{asOfDate:'bad'}),/real YYYY-MM-DD/);
});

test('finite values and row-specific reference bounds are required',()=>{
 const source=document();
 assert.throws(()=>R.clean({...source,observations:[observation({weightKg:Infinity})]},options),/weightKg/);
 assert.throws(()=>R.clean({...source,observations:[observation({bloodPressure:{systolicMmHg:120}})]},options),/missing diastolicMmHg/);
 assert.throws(()=>R.clean({...source,observations:[observation({labs:[{name:'HCT',unit:'%',value:40,low:50,high:30}]})]},options),/low cannot exceed high/);
 assert.throws(()=>R.clean({...source,observations:[observation({symptoms:[{name:'fatigue',severity:11}]})]},options),/severity/);
 assert.throws(()=>R.clean({...source,observations:[observation({strength:[{exercise:'Lift A',loadKg:10,reps:1.5}]})]},options),/reps/);
});

test('JSON and collection size limits are explicit',()=>{
 const source=document();
 assert.throws(()=>R.parse('{broken',options),/invalid/);
 assert.throws(()=>R.parse('x'.repeat(1024*1024+1),options),/1 MiB/);
 assert.throws(()=>R.clean({...source,observations:Array.from({length:513},(_,i)=>observation({id:'o'+i}))},options),/at most 512/);
 assert.throws(()=>R.clean({...source,observations:[observation({labs:Array.from({length:65},()=>({name:'ALT',unit:'U/L',value:1,low:null,high:null}))})]},options),/at most 64/);
});

test('large valid export remains under the import byte limit and roundtrips',()=>{
 const labs=Array.from({length:32},(_,i)=>({name:'Marker'+i,unit:'U/L',value:i,low:null,high:null}));
 const source=document({observations:Array.from({length:250},(_,i)=>observation({id:'o'+i,labs}))});
 const cleaned=R.clean(source,options);
 const pretty=JSON.stringify(cleaned,null,2);
 assert.ok(Buffer.byteLength(pretty,'utf8')>1024*1024,'fixture must reproduce the pretty-print overflow');
 const exported=R.json(source,options);
 assert.ok(Buffer.byteLength(exported,'utf8')<=1024*1024);
 assert.deepEqual(R.parse(exported,options),cleaned);
});

test('export refuses a validated document when even compact UTF-8 exceeds the import cap',()=>{
 const labs=Array.from({length:64},(_,i)=>({name:'Marker'+i+'x'.repeat(60),unit:'U/L',value:i,low:null,high:null}));
 const source=document({observations:Array.from({length:512},(_,i)=>observation({id:'o'+i,labs}))});
 assert.equal(R.clean(source,options).observations.length,512);
 assert.throws(()=>R.json(source,options),/exceeds 1 MiB/);
});
