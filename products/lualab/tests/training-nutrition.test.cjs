'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
require('../src/training-nutrition.js');
const T=globalThis.LuaTrainingNutrition;

test('goal, observed maintenance, and training availability produce a bounded weekly plan',()=>{
 const result=T.build({goal:'gain',level:'returning',weightKg:63,sessionsPerWeek:3,weeks:8,maintenanceKcal:2400});
 assert.equal(result.targetKcal,2700);
 assert.equal(result.offsetKcal,300);
 assert.deepEqual([result.proteinMin,result.proteinMax],[88,126]);
 assert.equal(result.sets,2);
 assert.equal(result.weeks.length,8);
 assert.deepEqual(result.weeks[0].sessions.map(item=>item.key),['A','B','A']);
 assert.deepEqual(result.weeks[1].sessions.map(item=>item.key),['B','A','B']);
 assert.ok(result.weeks.every(item=>item.sessions.length===3));
});

test('missing maintenance does not silently become a calorie target',()=>{
 const result=T.build({goal:'cut',level:'regular',weightKg:75,sessionsPerWeek:4,weeks:12,maintenanceKcal:null});
 assert.equal(result.targetKcal,null);
 assert.equal(result.sets,3);
 assert.deepEqual(result.weeks[0].sessions.map(item=>item.key),['상체 A','하체 A','상체 B','하체 B']);
 assert.equal(result.weeks[11].week,12);
});

test('input limits reject impossible duration, frequency, and calorie results',()=>{
 const valid={goal:'maintain',level:'returning',weightKg:70,sessionsPerWeek:2,weeks:6,maintenanceKcal:2000};
 assert.throws(()=>T.build({...valid,weightKg:NaN}),RangeError);
 assert.throws(()=>T.build({...valid,sessionsPerWeek:5}),RangeError);
 assert.throws(()=>T.build({...valid,weeks:25}),RangeError);
 assert.throws(()=>T.build({...valid,goal:'unknown'}),TypeError);
 assert.throws(()=>T.build({...valid,goal:'cut',maintenanceKcal:1200}),RangeError);
});

test('standalone build includes weekly view and explicitly separates drug-stage labels from calculations',()=>{
 const html=fs.readFileSync(__dirname+'/../dist/LuaLab.html','utf8');
 for(const id of ['tnPlanner','tnForm','tnLinkStatus','tnOutput','tnWorkouts','tnNutrition','tnWeekRows'])assert.ok(html.includes(`id="${id}"`),id);
 assert.ok(html.includes('약물량을 사용하지 않아'));
 assert.ok(html.includes('TRAINING_CONTENT')===false);
});
