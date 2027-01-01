'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/stack.js');
const {simulate}=globalThis.LuaStack;

// Deliberately synthetic inputs; these are arithmetic fixtures, not example regimens.
const first={id:'a',name:'Synthetic A',concentrationMgMl:2,volumeMlWeek:3,
 dosesPerWeek:2,halfLifeDays:8,tmaxDays:1};
const second={id:'b',name:'Synthetic B',concentrationMgMl:3,volumeMlWeek:2,
 dosesPerWeek:1,halfLifeDays:12,tmaxDays:2};
const run=(a=first,b=second,weeks=4)=>simulate({weeks,compounds:[a,b]});
const at=(points,day)=>points.find(point=>point.day===day);
const near=(actual,expected,tolerance=1e-10)=>assert.ok(Math.abs(actual-expected)<=tolerance,
 `expected ${actual} to be within ${tolerance} of ${expected}`);

test('two independent event schedules, exact event and peak times, and bounded tail',()=>{
 const result=run({...first,dosesPerWeek:3,tmaxDays:1.25},second,5);
 const [a,b]=result.series;
 assert.equal(a.events.length,15);
 assert.equal(b.events.length,5);
 near(a.events[1].day,7/3,1e-12);
 near(a.events[0].mg,2);
 assert.ok(at(a.points,a.events[1].day));
 assert.ok(at(a.points,1.25));
 assert.ok(at(a.points,35));
 near(result.maxDay,Math.max(35,a.events.at(-1).day+1.25+32,b.events.at(-1).day+2+48),1e-12);
 assert.ok(at(a.points,result.maxDay));
 assert.ok(at(b.points,result.maxDay));
 assert.ok(result.maxLevel>0);
});

test('a single event has zero pre-event level and a unit peak per reference mass',()=>{
 const normalized={...first,concentrationMgMl:100,volumeMlWeek:1,dosesPerWeek:1};
 const result=run(normalized,second);
 const points=result.series[0].points;
 assert.equal(at(points,0).level,0);
 near(at(points,1).level,1,1e-12);
 assert.ok(at(points,0.75).level<at(points,1).level);
 assert.ok(at(points,1.25).level<at(points,1).level);
});

test('late absorption peak is normalized without an early-elimination shortcut',()=>{
 const delayed={...first,concentrationMgMl:100,volumeMlWeek:1,
  dosesPerWeek:1,halfLifeDays:1,tmaxDays:3};
 const points=run(delayed,second).series[0].points;
 near(at(points,3).level,1,1e-12);
 assert.ok(at(points,2.75).level<1);
 assert.ok(at(points,3.25).level<1);
});

test('short half-lives still include the full viewing horizon',()=>{
 const fast={...first,halfLifeDays:0.2,tmaxDays:0.2,dosesPerWeek:1};
 const result=run(fast,{...fast,id:'b'},4);
 assert.ok(result.maxDay>=28);
 assert.ok(at(result.series[0].points,28));
 assert.ok(at(result.series[0].points,0.05));
});

test('dose changes scale the profile linearly while timing stays fixed',()=>{
 const base=run();
 const scaled=run({...first,volumeMlWeek:first.volumeMlWeek*3});
 assert.deepEqual(scaled.series[0].events.map(e=>e.day),base.series[0].events.map(e=>e.day));
 assert.deepEqual(scaled.series[0].points.map(p=>p.day),base.series[0].points.map(p=>p.day));
 for(let i=0;i<base.series[0].points.length;i++){
  near(scaled.series[0].points[i].level,base.series[0].points[i].level*3,1e-12);
 }
 assert.deepEqual(scaled.series[1],base.series[1]);
 near(scaled.series[0].summary.weeklyMg,base.series[0].summary.weeklyMg*3);
});

test('repeated events accumulate and do not contribute before their own time',()=>{
 const slow={...first,halfLifeDays:20,tmaxDays:2,dosesPerWeek:1};
 const repeated=run(slow,second,8).series[0];
 const firstWeek=repeated.points.filter(p=>p.day>=0&&p.day<=7);
 const initialPeak=Math.max(...firstWeek.map(p=>p.level));
 assert.ok(repeated.summary.peak.level>initialPeak);
 assert.ok(repeated.summary.trough.level>0);
 assert.ok(repeated.summary.peak.day>=49&&repeated.summary.peak.day<=56);
 assert.ok(repeated.summary.trough.day>=49&&repeated.summary.trough.day<=56);

 const one=run({...first,volumeMlWeek:1,dosesPerWeek:1}).series[0];
 const two=run({...first,volumeMlWeek:2,dosesPerWeek:2}).series[0];
 near(at(two.points,3.25).level,at(one.points,3.25).level);
 near(at(two.points,3.5).level,at(one.points,3.5).level);
 assert.ok(at(two.points,3.75).level>at(one.points,3.75).level);
});

test('output is plain serializable plot data without advice or clinical bands',()=>{
 const output=run();
 assert.deepEqual(JSON.parse(JSON.stringify(output)),output);
 assert.deepEqual(Object.keys(output).sort(),['maxDay','maxLevel','series','weeks']);
 for(const series of output.series){
  assert.deepEqual(Object.keys(series).sort(),['events','id','name','points','summary']);
  assert.deepEqual(Object.keys(series.summary).sort(),['peak','trough','weeklyMg']);
  assert.deepEqual(Object.keys(series.points[0]).sort(),['day','level']);
 }
});

test('rejects nonfinite inputs, duplicate ids, oversized grids, and a peak beyond the tail',()=>{
 assert.throws(()=>run({...first,volumeMlWeek:Infinity}),RangeError);
 assert.throws(()=>run({...first,halfLifeDays:NaN}),RangeError);
 assert.throws(()=>run({...first,dosesPerWeek:1.5}),RangeError);
 assert.throws(()=>run(first,{...second,id:first.id}),RangeError);
 assert.throws(()=>run(first,second,25),RangeError);
 assert.throws(()=>run({...first,halfLifeDays:0.1,tmaxDays:1}),RangeError);
 assert.throws(()=>simulate({weeks:4,compounds:[first]}),RangeError);
});
