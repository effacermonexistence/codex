'use strict';
const test=require('node:test'),a=require('node:assert/strict'),fs=require('node:fs');
require('../src/goal-report.js');
const G=globalThis.LuaGoalReport;
const near=(x,y)=>a.ok(Math.abs(x-y)<1e-8,x+' should match '+y);
const file=p=>fs.readFileSync(__dirname+'/../'+p,'utf8');
const minimal={goal:'body_mass',weight:63};
test('goal-only report needs no drug curve and does not invent body fat, estimates or use',()=>{
 const r=G.build(minimal),s=G.render(r);
 a.equal(r.s.kgDiff,null);a.equal(r.s.delta,null);a.equal(r.s.current,null);
 a.equal(r.risk,false);a.deepEqual(r.rows,[]);
 a.doesNotMatch(s,/장염|카버골린|72 kg|16주|79명|미기재 항목/);
 a.match(s,/실제 사용 여부 미확인/);
});
test('63 to 72 example keeps its range and weight identities correctly paired',()=>{
 const r=G.build(G.sample()),s=r.s;
 near(s.kgDiff,9);near(s.current[0],50.4);near(s.current[1],53.55);
 near(s.target,64.08);near(s.delta[0],10.53);near(s.delta[1],13.68);
 near(s.fatDelta[0],-4.68);near(s.fatDelta[1],-1.53);near(s.ffmi,64.08/2.89);
 a.deepEqual(s.reps,{change:-14,percent:30});
 a.deepEqual(r.scenarios,[['15%','53.55 kg','+10.53 kg','-1.53 kg'],['20%','50.4 kg','+13.68 kg','-4.68 kg']]);
 a.equal(r.rows.length,6);a.match(r.rows[1][3],/4주 짧아/);
 a.match(G.render(r,true),/가정값 포함/);a.match(G.render(r,true),/생체전기저항/);
});
test('range arithmetic also works for lower targets and negative or mixed changes',()=>{
 for(const target of [45,60,63,64,72,97])for(const fat of [8,15,22])for(const targetFat of [9,20,35]){
  const {s}=G.build({...minimal,target,fat,fatHigh:fat+5,targetFat});
  a.ok(s.delta[0]<=s.delta[1]);a.ok(s.fatDelta[0]<=s.fatDelta[1]);
  near(s.delta[0]+s.fatDelta[1],target-63);near(s.delta[1]+s.fatDelta[0],target-63);
 }
});
test('one measured body fat value stays measured and no sensitivity rows are invented',()=>{
 const r=G.build({...minimal,target:70,fat:20,fatKind:'measured',targetFat:11});
 a.deepEqual(r.scenarios,[]);near(r.s.delta[0],11.9);near(r.s.delta[1],11.9);a.equal(r.s.ffmi,null);
 a.match(G.render(r),/직접 입력한 측정값/);
});
test('changing preferences affects tracking only, plans and body math stay stable',()=>{
 const x=G.build({...G.sample(),pace:'fast'}),y=G.build({...G.sample(),pace:'conservative'});
 a.notDeepEqual(x.actions,y.actions);a.deepEqual(x.rows,y.rows);a.deepEqual(x.s,y.s);
 a.match(G.render(x),/목표 추적 방식 적극/);a.match(G.render(y),/목표 추적 방식 마일드/);
 a.match(G.render(x),/약물 종류·투여량·기간·PCT를 산출하지 않아/);
});
test('exercise comparison accepts zero current reps and requires a valid denominator',()=>{
 const m={goal:'strength',prior:15,reps:0,exercise:'dip'};
 a.equal(G.build(m).s.reps.percent,0);
 for(const prior of [0,5.5,null])a.throws(()=>G.build({...m,prior}));
 a.throws(()=>G.build({goal:'strength'}));
});
test('invalid inputs reject contradictory plans, invalid choices, impossible ranges',()=>{
 for(const patch of [{fat:21,fatHigh:17},{fatHigh:20},{fat:23,fatHigh:25,fatKind:'measured'},{fat:100},{target:Infinity},{weight:-1},{height:NaN},{goal:'missing'},{use:'<script>'},{a:{base:'none',weeks:2}},{b:{base:'x'}},{a:{weeks:1.5}},{reps:2}]){
  a.throws(()=>G.build({...minimal,...patch}));
 }
});
test('no drug claims when plans are absent, unknown differs from negative history',()=>{
 const input={...minimal,a:{base:'none'},b:{hcg:'none'}};
 a.equal(G.build(input).risk,false);
 const r=G.build({...minimal,b:{ai:'conditional'}});
 a.equal(r.rows.length,1);a.equal(r.rows[0][1],'미기재');a.equal(r.risk,true);
 const h=G.render(r);a.match(h,/31099174/);a.doesNotMatch(h,/카버골린|가정값 포함/);
 a.match(G.render(G.build({...minimal,use:'current'})),/진료 준비/);
});
test('HTML export matches delivered example and has no scripts, uploads or hidden records',()=>{
 const html=G.standalone(G.render(G.build(G.sample()),true),file('src/goal-report.css'));
 a.equal(html,file('dist/LuaLab-example.html'));a.doesNotMatch(html,/<script|<iframe|<input|<img|localStorage|localId|onclick|javascript:/i);
 for(const key of ['41915785','42696286','31099174','6129954','020664s016lbl'])a.ok(html.includes(key));
 a.doesNotMatch(html,/mg|cc씩|주사 일정|매일 복용/);
 a.match(html,/default-src &#39;none/);
});
test('manual reports escape text before display and snapshots do not keep input objects',()=>{
 const input=G.sample(),r=G.build(input);input.b.weeks=22;
 a.equal(r.rows[1][2],'12주');r.headline='<img src=x onerror="x">';a.doesNotMatch(G.render(r),/<img/);
});
test('weekly tracking respects identity, missing days, same-day duplicates and leap day',()=>{
 const doc={subject:{attestedSamePerson:true},observations:[
  ['2024-02-27',64],['2024-03-02',66],['2024-02-21',64],['2024-02-20',90],
  ['2024-03-05',68],['2024-02-29',67],['2024-02-21',60],['2024-02-22',63],['2025-01-01',null]
 ].map(([date,weightKg])=>({date,weightKg}))};
 const x=G.weeks(doc);
 a.deepEqual(x.prev,{from:'2024-02-21',to:'2024-02-27',days:3,mean:63});
 a.deepEqual(x.recent,{from:'2024-02-28',to:'2024-03-05',days:3,mean:67});
 near(x.diff,4);
 doc.observations.shift();a.equal(G.weeks(doc).diff,null);
 doc.subject.attestedSamePerson=false;a.equal(G.weeks(doc),null);a.equal(G.weeks(null),null);
});
test('demo does not bind to graphs or mutate a record, input edits clear stale reports',()=>{
 const ui=file('src/outcome-ui.js'),html=file('dist/LuaLab.html');
 a.match(ui,/present\(G.sample\(\),true\)/);a.match(ui,/assessment.addEventListener\('input',invalidateReport\)/);
 a.match(ui,/currentMarkup=null;exampleMode=false;\$\('goalBody'\).replaceChildren\(\)/);
 a.ok(html.indexOf('id="outcomePlanner"')<html.indexOf('id="stackForm"'));
 a.doesNotMatch(html,/__(?:REPORT_CSS|OUTCOME_CONTENT)__/);
 a.match(html,/id="goalReportStyle"/);a.doesNotMatch(file('src/goal-report.js'),/fetch\(|localStorage|sessionStorage|LuaLabContext|XMLHttpRequest/);
});
