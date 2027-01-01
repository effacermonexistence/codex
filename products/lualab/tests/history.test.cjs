'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/history.js');
const H=globalThis.LuaHistory;
const today='2026-12-31';
const enan={id:'ENAN',name:'  Testosterone Enanthate  ',halfLifeDays:4.5,tmaxDays:2};
const deca={id:'DECA',name:'Nandrolone Decanoate',halfLifeDays:6,tmaxDays:3};
const event=(id,date,compoundId,amountMg,time='08:00')=>({id,date,time,compoundId,amountMg});

test('history backup validates, normalizes compound keys, sorts events and roundtrips',()=>{
 const source={version:1,compounds:[enan,deca],events:[
  event('B','2026-02-01','DECA',120),{...event('A','2026-01-01','enan',100),note:'  morning  '}
 ]};
 const cleaned=H.clean(source,{today});
 assert.deepEqual(cleaned.compounds.map(x=>x.id),['enan','deca']);
 assert.equal(cleaned.compounds[0].name,'Testosterone Enanthate');
 assert.deepEqual(cleaned.events.map(x=>x.id),['a','b']);
 assert.deepEqual(cleaned.events.map(x=>x.compoundId),['enan','deca']);
 assert.equal(cleaned.events[0].note,'morning');
 assert.equal(source.compounds[0].id,'ENAN');
 assert.deepEqual(H.parse(H.json(source,{today}),{today}),cleaned);
});

test('dated 100 mg single event has normalized peak and stays separate by compound',()=>{
 const source={version:1,compounds:[enan,deca],events:[
  event('e1','2026-01-01','enan',100),event('d1','2026-01-01','deca',200)
 ]};
 const result=H.simulate(source,{today});
 assert.equal(result.modelVersion,H.version);
 assert.equal(result.firstDate,'2026-01-01');
 assert.equal(result.firstTime,'08:00');
 assert.equal(result.series.length,2);
 assert.equal(result.notBloodConcentration,true);
 assert.equal(result.notComparableAcrossCompounds,true);
 assert.equal(result.series.find(x=>x.id==='enan').events.length,1);
 assert.equal(result.series.find(x=>x.id==='deca').events.length,1);
 const level=(id,day)=>result.series.find(x=>x.id===id).points.find(p=>p.day===day).level;
 assert.equal(level('enan',0),0);
 assert.equal(level('deca',0),0);
 assert.ok(Math.abs(level('enan',2)-1)<1e-10);
 assert.ok(Math.abs(level('deca',3)-2)<1e-10);
 assert.ok(level('enan',20)<level('enan',2));
 assert.equal(Object.hasOwn(result,'totalLevel'),false);
});

test('separate dated administrations accumulate within a compound, exact event time is preserved',()=>{
 const source={version:1,compounds:[enan],events:[
  event('first','2026-01-01','ENAN',100,'08:00'),
  event('second','2026-01-02','enan',100,'20:00')
 ]};
 const replay=H.simulate(source,{today});
 const track=replay.series[0];
 assert.deepEqual(track.events.map(e=>e.day),[0,1.5]);
 assert.ok(track.points.find(p=>p.day===3.5).level>1);
 assert.equal(track.points.find(p=>p.day===1.5).level>0,true);
 assert.equal(track.unit,'relative_index');
});

test('history rejects ambiguous, future, oversized or invalid input before replay',()=>{
 const base={version:1,compounds:[enan],events:[event('e1','2026-01-01','enan',100)]};
 assert.throws(()=>H.clean({...base,compounds:[enan,{...enan,id:'enan'}]},{today}),/중복/);
 assert.throws(()=>H.clean({...base,events:[base.events[0],{...base.events[0],id:'E1'}]},{today}),/중복/);
 assert.throws(()=>H.clean({...base,events:[{...base.events[0],compoundId:'unknown'}]},{today}),/성분 목록/);
 assert.throws(()=>H.clean({...base,events:[{...base.events[0],date:'2026-02-30'}]},{today}),/실제 날짜/);
 assert.throws(()=>H.clean({...base,events:[{...base.events[0],date:'2027-01-01'}]},{today}),/미래/);
 assert.throws(()=>H.clean({...base,events:[{...base.events[0],amountMg:0}]},{today}),/유한한 숫자/);
 assert.throws(()=>H.clean({...base,events:[{...base.events[0],amountMg:Infinity}]},{today}),/유한한 숫자/);
 assert.throws(()=>H.clean({...base,compounds:[{...enan,tmaxDays:30,halfLifeDays:1}]},{today}),/최고점/);
 assert.throws(()=>H.clean({...base,events:[...Array(501)].map((_,i)=>event('e'+i,'2026-01-01','enan',1))},{today}),/최대 500건/);
 assert.throws(()=>H.parse('not JSON',{today}),/JSON/);
});

test('empty history has no synthetic exposure or invented schedule',()=>{
 const result=H.simulate({version:1,compounds:[enan],events:[]},{today});
 assert.deepEqual(result.series,[]);
 assert.equal(result.firstDate,null);
 assert.equal(result.maxDay,0);
});
