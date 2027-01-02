'use strict';
const test=require('node:test'), a=require('node:assert/strict'), fs=require('node:fs'),crypto=require('node:crypto');
require('../src/io.js');require('../src/core.js');
const C=globalThis.LuaCore;
const rr=(value,d=1,unit='u')=>LabIO.clean({name:'F',date:'2024-01-0'+d,unit,value});
test('grouping sorts without mixing units or mutating source',()=>{
 const records=[rr(3,3),rr(4,2,'m'),rr(2,2),rr(1,1)];
 const gs=C.groups(records);
 a.equal(gs.size,2);a.deepEqual(gs.get(C.key(rr(1))).map(r=>r.value),[1,2,3]);
 a.equal(records[0].value,3);
});
test('rolling baseline excludes the current result and retains earlier context outside view',()=>{
 const rows=[rr(2,1),rr(10,2),rr(1,3),rr(51,4),rr(22,5)];
 a.deepEqual(C.history(rows,0).map(p=>p.baseline),[null,null,null,2,10]);
 a.deepEqual(C.history(rows,1).map(p=>p.baseline),[2,10]);
});
test('printed limits are inclusive and missing is distinct from zero',()=>{
 const row=rr(0);a.equal(C.range(row)[0],'none');
 a.equal(C.range({...row,low:0,high:0})[1],'참고 범위 내');
 a.equal(C.range({...row,low:1})[1],'하한 미만');
 a.equal(C.range({...row,high:0,value:.3})[1],'상한 초과');
});
test('compare shows signed difference only for single values with matching units',()=>{
 const d1='2024-01-01',d2='2024-01-02';
 const rows=[rr(21),rr(20,2),rr(41,2,'other')];
 a.deepEqual(C.compare(rows,d1,d2).map(x=>x.delta),[-1,null]);
 rows.push({...rr(22,2),time:'11:00'});a.equal(C.compare(rows,d1,d2)[0].delta,null);
 a.throws(()=>C.compare(rows,d2,d1));
});
test('fixed virtual curve decays, noise-free reference recovered, fit cannot worsen error on its own points',()=>{
 for(const h of [.5,1.5,2,3.5,5])for(const n of [0,1,4,8]){
 const model=C.experiment(h,n);a.ok(model.after<=model.before);
 a.equal(model.prior[0].y,100);a.equal(model.prior[20*h].y,50);
 if(!n){a.equal(model.best,2);a.equal(model.after,0)}
 }
 a.throws(()=>C.experiment(-1,0));a.throws(()=>C.experiment(1,NaN));
});
test('Bench data fixture excludes other profiles and idempotent import',()=>{
 const sample=LabIO.parse(fs.readFileSync(__dirname+'/fixture.json','utf8'));
 a.deepEqual(sample.map(v=>v.value),[19,25]);a.deepEqual(LabIO.merge(sample,sample),sample);
});
test('standalone build uses only the hashed local script and denies connections',()=>{
 const html=fs.readFileSync(__dirname+'/../dist/LuaLab.html','utf8');
 const block=html.match(/<script>([\s\S]+)<\/script>/)[1];
 const hash=crypto.createHash('sha256').update(block).digest('base64');
 a.ok(html.includes("script-src 'sha256-"+hash+"'"));a.ok(html.includes("connect-src 'none'"));
 a.ok(!html.includes('__HASH__'));a.ok(!html.includes('<script src='));
 a.equal(block,['io.js','core.js','stack.js','plan-review.js','plan-compare.js','plan-evidence.js','plan-timeline.js','training-nutrition.js','objective-metrics.js','objective-search.js','model-tail.js','outcome-evidence.js','outcome-record.js','goal-report.js','recovery.js','lab-context.js','history.js','molecule-data.js','molecule-core.js','app.js','stack-ui.js','phase-ui.js','training-ui.js','objective-ui.js','outcome-ui.js','recovery-ui.js','history-ui.js','molecule-ui.js'].map(p=>fs.readFileSync(__dirname+'/../src/'+p,'utf8')).join('\n'));
});
test('repeat view embeds the self-contained illustration and keeps the original fit panel separate',()=>{
 const html=fs.readFileSync(__dirname+'/../dist/LuaLab.html','utf8');
 const diagram=fs.readFileSync(__dirname+'/../src/repeat.svg','utf8');
 a.ok(html.includes(diagram));a.ok(!html.includes('__CONCEPT__'));
 const region=html.split('id="repeatView"')[1].split('id="fitView"')[0];
 a.equal(region.split('data-layer=').length-1,3);
 a.doesNotMatch(region,/<(?:input|form|script|iframe|image)\b/);
 a.ok(region.includes('개념도')); a.ok(html.includes('id="fitSummary"'));
});
