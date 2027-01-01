'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-timeline.js');
const P=globalThis.LuaPlanTimeline;

// Deliberately synthetic arithmetic fixtures, not example regimens.
const a={id:'A',name:'  Synthetic A  ',halfLifeDays:2,tmaxDays:1};
const b={id:'B',name:'Synthetic B',halfLifeDays:3,tmaxDays:1.5};
const phase=(id,compoundId,startWeek,endWeek,weeklyMg=10,eventsPerWeek=2)=>
 ({id,compoundId,startWeek,endWeek,weeklyMg,eventsPerWeek});
const input=(overrides={})=>({version:1,startDate:'2028-02-26',compounds:[a,b],
 phases:[phase('first','A',2,3)],...overrides});
const near=(actual,expected,tolerance=1e-10)=>assert.ok(Math.abs(actual-expected)<=tolerance,
 `expected ${actual} to be within ${tolerance} of ${expected}`);

test('inclusive phase weeks generate exact relative events and exclusive end boundary',()=>{
 const result=P.build(input({startDate:null,compounds:[a],phases:[
  phase('first','A',2,3,10,2),phase('second','A',4,4,12,1)
 ]}));
 assert.equal(result.weeks,4);
 assert.deepEqual(result.phaseWindows.map(x=>[x.startDay,x.endDayExclusive]),[[7,21],[21,28]]);
 assert.deepEqual(result.events.map(x=>x.day),[7,10.5,14,17.5,21]);
 assert.deepEqual(result.events.map(x=>x.week),[2,2,3,3,4]);
 assert.ok(!result.events.some(x=>x.phaseId==='first'&&x.day>=21));
 assert.ok(result.series[0].points.some(x=>x.day===21));
 assert.ok(result.series[0].points.some(x=>x.day===28));
 assert.ok(result.events.every(x=>x.date===null));
 assert.ok(result.phaseWindows.every(x=>x.startDate===null&&x.endDate===null));
});

test('calendar labels follow leap day and never fabricate a local clock',()=>{
 const result=P.build(input({compounds:[a],phases:[phase('calendar','A',1,2,10,2)]}));
 assert.deepEqual(result.events.map(x=>[x.day,x.date]),[
  [0,'2028-02-26'],[3.5,'2028-02-29'],[7,'2028-03-04'],[10.5,'2028-03-07']
 ]);
 assert.deepEqual(result.phaseWindows[0],{id:'calendar',compoundId:'A',startDay:0,
  endDayExclusive:14,startDate:'2028-02-26',endDate:'2028-03-10'});
 assert.equal(Object.hasOwn(result.events[0],'time'),false);
});

test('same-compound phase overlap is rejected even at an inclusive boundary',()=>{
 assert.throws(()=>P.build(input({compounds:[a],phases:[
  phase('one','A',1,2),phase('two','A',2,3)
 ]})),/cannot overlap/);
 const separate=P.build(input({phases:[phase('one','A',1,2),phase('two','B',2,3)]}));
 assert.equal(separate.series.length,2);
 assert.equal(separate.events.length,8);
});

test('every accepted input field survives JSON roundtrip without mutation',()=>{
 const source=input({phases:[phase('custom','A',1,1,11.25,3)]});
 const before=structuredClone(source);
 const cleaned=P.clean(source);
 assert.deepEqual(cleaned,source);
 assert.deepEqual(P.parse(P.json(source)),source);
 assert.deepEqual(P.build(source).input,source);
 assert.deepEqual(source,before);
 assert.throws(()=>P.json({...source,secretExtra:true}),/unsupported field/);
 assert.throws(()=>P.json({...source,phases:[{...source.phases[0],extra:1}]}),/unsupported field/);
});

test('curves remain separate relative indices with explicit unknown clinical inferences',()=>{
 const source=input({startDate:null,compounds:[a,b],phases:[
  phase('a','A',1,1,100,1),phase('b','B',1,1,200,1)
 ]});
 const result=P.build(source);
 const point=(id,day)=>result.series.find(x=>x.id===id).points.find(x=>x.day===day);
 assert.equal(result.referenceMg,100);
 assert.equal(result.events.length,2);
 assert.deepEqual(result.series.map(x=>x.unit),['relative_index','relative_index']);
 assert.equal(point('A',0).level,0);
 assert.equal(point('B',0).level,0);
 near(point('A',1).level,1);
 near(point('B',1.5).level,2);
 assert.equal(Object.hasOwn(result,'totalLevel'),false);
 assert.equal(Object.hasOwn(result,'combinedCurve'),false);
 assert.equal(result.notBloodConcentration,true);
 assert.equal(result.notComparableAcrossCompounds,true);
 assert.deepEqual([result.clinicalRisk,result.optimality,result.pct],['unknown','unknown','unknown']);
});

test('invalid dates, references and unsafe arithmetic bounds fail before projection',()=>{
 const source=input();
 assert.throws(()=>P.build({...source,startDate:'2028-02-30'}),/real YYYY-MM-DD/);
 assert.throws(()=>P.build({...source,compounds:[a,{...a,id:'a'}]}),/unique/);
 assert.throws(()=>P.build({...source,phases:[phase('missing','other',1,2)]}),/must match/);
 assert.throws(()=>P.build({...source,phases:[phase('far','A',1,25)]}),/endWeek/);
 assert.throws(()=>P.build({...source,phases:[phase('noninteger','A',1,2,10,1.5)]}),/eventsPerWeek/);
 assert.throws(()=>P.build({...source,phases:[phase('nonfinite','A',1,2,Infinity)]}),/weeklyMg/);
 assert.throws(()=>P.build({...source,compounds:[{...a,tmaxDays:20}]}),/four-half-life/);
 assert.throws(()=>P.build({...source,compounds:Array.from({length:9},(_,i)=>({...a,id:'c'+i})),phases:[]}),/At most/);
 assert.throws(()=>P.parse('{broken'),/JSON/);
});

test('empty user-authored plan produces no events, curves, or inferred plan',()=>{
 const result=P.build({version:1,startDate:null,compounds:[],phases:[]});
 assert.deepEqual(result.events,[]);
 assert.deepEqual(result.series,[]);
 assert.deepEqual(result.phaseWindows,[]);
 assert.equal(result.weeks,0);
 assert.equal(result.maxDay,0);
 assert.equal(result.clinicalRisk,'unknown');
});
