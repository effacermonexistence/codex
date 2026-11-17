import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,chmodSync,statSync,readFileSync,writeFileSync,rmSync,mkdirSync,symlinkSync,linkSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {latencyCatalog,measureLatency} from '../routing-law-latency.mjs';
import {routeOf} from '../routing-law-replay.mjs';
import {compactLawReceipt,readLawReceipt,validateCatalog,createRCCRuntime} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';
import {readLawLedger} from '../routing-law-audit.mjs';
const canonical=v=>JSON.stringify(v&&typeof v==='object'?Array.isArray(v)?v.map(x=>JSON.parse(canonical(x))):Object.fromEntries(Object.keys(v).sort().map(k=>[k,JSON.parse(canonical(v[k]))])):v);
const sha=v=>createHash('sha256').update(v).digest('hex');
const directory=t=>{const p=mkdtempSync(join(tmpdir(),'os1-law-side-'));chmodSync(p,0o700);t.after(()=>rmSync(p,{recursive:true,force:true}));return p;};
test('all 1024 eligible rows evaluated; candidate 1024 not truncated; 1025 fails closed',()=>{
  const c=latencyCatalog(1024), r=routeOf('Explain the routing rule.',c);
  assert.equal(r.law.candidates.length,1024);
  assert.deepEqual(r.law.candidates.map(r=>r[0]).sort(), c.candidates.map(r=>`${r.surface}:${r.model}@${r.effort}`).sort());
  const task={task_id:c.task_id,request_sha256:c.request_sha256,mode:'auto',routing_intent_policy_version:c.routing_intent_v2?.version};
  assert.doesNotThrow(()=>validateCatalog(c,task));
  c.candidates.push({...c.candidates[0],id:'overflow'});
  assert.throws(()=>validateCatalog(c,task),/catalog_binding_invalid/);
});
test('digest + private side file roundtrip, counts, hash, best five, ledger reader; corrupt/missing evidence explicit',t=>{
  const dir=directory(t),law=routeOf('Explain the routing rule.',latencyCatalog(1024)).law;
  const compact=compactLawReceipt(law,dir),d=compact.candidates_digest;
  assert.equal(d.count,1024);assert.equal(d.sha256,sha(canonical(law.candidates)));assert.equal(d.side_file.status,'stored');
  assert.equal(statSync(join(dir,'law-candidates')).mode&0o777,0o700);
  const path=join(dir,d.side_file.file);assert.equal(statSync(path).mode&0o777,0o600);
  assert.equal(d.nearest_competitors.length,5);assert.ok(d.nearest_competitors.every(c=>typeof c.model==='string' && c.binding_window!==undefined));
  assert.deepEqual(d.nearest_competitors.map(x=>x.eq),law.candidates.filter((r,i)=>i!==law.candidates.findIndex(x=>x[0]===law.argmin&&x[3]===law.eq&&x[4]===null)&&r[4]===null&&Number.isFinite(r[3])).sort((a,b)=>a[3]-b[3]).slice(0,5).map(r=>r[3]));
  assert.deepEqual(readLawReceipt(compact,dir).candidates,law.candidates);
  mkdirSync(join(dir,'routing-ledger'),{mode:0o700});const ledger=join(dir,'routing-ledger','routing-ledger.jsonl');
  writeFileSync(ledger,JSON.stringify({law:compact})+'\n',{mode:0o600});
  assert.deepEqual(JSON.parse(readLawLedger(ledger)).law.candidates,law.candidates);
  writeFileSync(path,'{}');assert.equal(readLawReceipt(compact,dir).candidates_evidence,'side_file_unavailable_or_invalid');
  rmSync(path);assert.equal(readLawReceipt(compact,dir).candidates_evidence,'side_file_unavailable_or_invalid');
});
test('private side file refuses symlink directory, hardlinked file, non-private mode',t=>{
  const dir=directory(t),other=directory(t),law=routeOf('Explain the routing rule.',latencyCatalog(136)).law;
  symlinkSync(other,join(dir,'law-candidates'));assert.equal(compactLawReceipt(law,dir).candidates_digest.side_file.status,'unavailable');
  rmSync(join(dir,'law-candidates'));const d=compactLawReceipt(law,dir).candidates_digest,path=join(dir,d.side_file.file);
  linkSync(path,join(other,'alias'));assert.equal(readLawReceipt({argmin:law.argmin,candidates_digest:d},dir).candidates_evidence,'side_file_unavailable_or_invalid');
  rmSync(join(other,'alias'));chmodSync(path,0o644);assert.equal(readLawReceipt({argmin:law.argmin,candidates_digest:d},dir).candidates_evidence,'side_file_unavailable_or_invalid');
});
test('side retention is bounded to 128 own hash files; full canonical list remains available for newest',t=>{
  const dir=directory(t),law=routeOf('Explain the routing rule.',latencyCatalog(64)).law;let c;
  for(let i=0;i<130;i++) c=compactLawReceipt({...law,test_sequence:i},dir);
  assert.equal(readdirSync(join(dir,'law-candidates')).length,128);assert.equal(readLawReceipt(c,dir).test_sequence,129);
});
test('400-candidate median <= 12 times 64-candidate median in the same process',()=>{
  const small=measureLatency(64),large=measureLatency(400);
  assert.equal(small.evaluated,64); assert.equal(large.evaluated,400);
  console.log('latency-fixture '+JSON.stringify({small,large,ratio:large.median_ms/small.median_ms}));
  assert.ok(large.median_ms <= 12 * small.median_ms,JSON.stringify({small,large}));
});

test('ledger entry retains quota-expiry count, digest and full side evidence within 8KiB',async t=>{
  const dir=directory(t),{quotaCatalog,request}=await import('./bind-time-quota-fixture.mjs');
  const law=routeOf(request,quotaCatalog(119,601)).law;
  const runtime=await createRCCRuntime({stateDir:join(dir,'state'),catalog:async()=>null,execute:async()=>null,verifyTask:async()=>null});
  t.after(()=>runtime.close());
  const route={route_class:'standard',scope:'read_only',surface:'codex',quota_pool:'openai_codex',model:'gpt-6-astra',effort:'max',
    route_kind:'law',reference_effort:'max',ladder:null,law,dispatched_at_ms:Date.now(),quota_remaining_fraction:.5};
  const record=runtime._ledgerRecord({taskID:'t',nodeID:'n',attemptID:'a',route},{execution_verified:true,task_quality:'execution_only'},'not_run','completed');
  assert.ok(Buffer.byteLength(JSON.stringify(record))<8192);
  assert.ok(record.law.bind_exclusions.some(e=>e.reason==='quota_evidence_expired'&&e.count>0));
  if(record.law.candidates_digest)assert.equal(record.law.candidates_digest.side_file.status,'stored');
});
test('maximal distinct labels keep indexed inline counts without omissions, complete sidecar',t=>{
  const dir=directory(t),law={schema:2,argmin:'codex:model0@max',eq:1,family:'F2',candidates:Array.from({length:1024},(_,i)=>[
    'codex:'+('m'+i).padEnd(256,'x')+'@max','reference',1,i+1,null,'w'.repeat(64)])};
  const c=compactLawReceipt(law,dir);assert.ok(Buffer.byteLength(JSON.stringify(c))<8192);
  assert.equal(c.candidates_digest.counts.model.encoding,'canonical_first_occurrence');
  assert.equal(c.candidates_digest.counts.model.counts.reduce((n,c)=>n+c,0),1024);
  assert.equal(readLawReceipt(c,dir).candidates.length,1024);
});

test('eligible appended local row is evaluated after 400 native rows',()=>{
  const c=latencyCatalog(400),at=Math.max(...c.candidates.map(r=>r.availability_observed_at_ms));
  c.routing_law.reading = {...c.routing_law.reading, skills:['science']};
  c.candidates.push({id:'local-tail',surface:'local',transport:'local',account_id:'os1-local',model:'qwen3.5:9b',effort:'none',tools:[],
    scope:'read_only',permission_profile:'read_only',quota_pool:'none',allowed_paths:[],configuration_sha256:'a'.repeat(64),
    availability:'available',availability_observed_at_ms:at,availability_valid_until_ms:at+120000,
    quota_remaining_fraction:null,quota_observed_at_ms:null,quota_valid_until_ms:null,quality_state:'policy_admitted',estimated_cost_units:0});
  const r=routeOf('Explain the routing rule.',c);
  assert.equal(r.law.candidates.length,401);
  assert.ok(r.law.candidates.some(r=>r[0]==='local:qwen3.5:9b@none'));
});

for(const stored of [true,false]) test(`oversize ledger truthfully reports metadata custody: stored=${stored}`,async t=>{
  const dir=directory(t), stateDir=join(dir,'state');
  const runtime=await createRCCRuntime({stateDir,catalog:async()=>null,execute:async()=>null,verifyTask:async()=>null});
  t.after(()=>runtime.close());
  if(!stored) symlinkSync(directory(t),join(stateDir,'law-candidates'));
  const law={...routeOf('Explain the routing rule.',latencyCatalog(400)).law,large_metadata:'x'.repeat(16000)};
  const route={route_class:'standard',scope:'read_only',surface:'codex',quota_pool:'openai_codex',model:'gpt-6-astra',effort:'max',
    route_kind:'law',reference_effort:'max',ladder:null,law,dispatched_at_ms:Date.now(),quota_remaining_fraction:.5};
  const record=runtime._ledgerRecord({taskID:'t',nodeID:'n',attemptID:'a',route},{execution_verified:true,task_quality:'execution_only'},'not_run','completed');
  assert.ok(Buffer.byteLength(JSON.stringify(record))<8192);
  assert.equal(record.law.candidates_digest.side_file.status,stored?'stored':'unavailable');
  assert.equal(record.law.metadata_in_side_file,stored?true:undefined);
  assert.equal(record.law.metadata_dropped,stored?undefined:true);
  if(stored) assert.equal(readLawReceipt(record.law,stateDir).large_metadata,law.large_metadata);
});

test('release latency gate is relative, not an absolute wall-clock budget',()=>{
  const source=readFileSync(new URL(import.meta.url),'utf8').split("test('release latency gate")[0];
  assert.ok(!source.includes('m.median_ms'+'<=150'));
  assert.ok(source.includes('large.median_ms <= 12 * small.median_ms'));
});

test('unprofiled inventory is retained in law and ledger diagnostics without changing the route',async t=>{
  const dir=directory(t),catalog=latencyCatalog(64),plain=routeOf('Explain the routing rule.',catalog);
  const exclusion={provider:'codex',reason:'unprofiled_native_model',count:1,models:['gpt-6.2-sol']};
  catalog.exclusions=[...(catalog.exclusions??[]),exclusion];
  const result=routeOf('Explain the routing rule.',catalog);
  assert.equal(result.route,plain.route);
  assert.deepEqual(result.law.inventory_exclusions,[exclusion]);
  const {inventory_exclusions,...rest}=result.law; assert.deepEqual(rest,plain.law);
  const runtime=await createRCCRuntime({stateDir:join(dir,'state'),catalog:async()=>null,execute:async()=>null,verifyTask:async()=>null});
  t.after(()=>runtime.close());
  const route={route_class:'standard',scope:'read_only',surface:'codex',quota_pool:'openai_codex',model:'gpt-6-astra',effort:'max',
    route_kind:'law',reference_effort:'max',ladder:null,law:result.law,dispatched_at_ms:Date.now(),quota_remaining_fraction:.5};
  const record=runtime._ledgerRecord({taskID:'t',nodeID:'n',attemptID:'a',route},{execution_verified:true,task_quality:'execution_only'},'not_run','completed');
  assert.deepEqual(record.law.inventory_exclusions,[exclusion]);
});
