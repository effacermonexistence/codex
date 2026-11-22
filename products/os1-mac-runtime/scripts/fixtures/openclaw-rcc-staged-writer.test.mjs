// Real durable Core, synthetic host receipts/executor. Zero provider calls.
import './local-model-fixture.mjs';
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {mkdir,mkdtemp,rm,writeFile,symlink,rename} from 'node:fs/promises';
import {tmpdir} from 'node:os';import {join} from 'node:path';import test from 'node:test';
import {admittedRoute,createRCCRuntime,hostContextFingerprint,hostPlan} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';
const sha=x=>createHash('sha256').update(x).digest('hex');
async function setup(t,patch={}){
 const d=await mkdtemp(join(tmpdir(),'os1-stage-core-'));t.after(()=>rm(d,{recursive:true,force:true}));
 const policy='Synthetic full bounded writer policy';
 const h={workspace:d,context:null,provider_preference:'auto',codex_session_id:null,claude_session_id:null,require_read_only:false,owner_policy:null};
 const request='Implement the finite graph API.';
 const q={schema:1,task_id:'task-'+randomUUID(),request,objective:request,request_sha256:sha(request),policy_sha256:sha(policy),source_fingerprint:hostContextFingerprint(h),mode:'auto',material_refs:[],host_context:h,
  budget:{max_attempts:2,max_parallel:4,max_cost_units:null,max_duration_ms:60000},policy:{source_sha256:sha('source'),projection_sha256:sha(policy),text:policy}};
 const row=(id,model,effort)=>({id,model,effort,surface:'codex',transport:'codex_app_server',account_id:'fixture-account',tools:['read','write','execute'],scope:'workspace_write',permission_profile:'workspace_write',quota_pool:'openai_codex',allowed_paths:['**'],configuration_sha256:sha(id),availability:'available',availability_observed_at_ms:Date.now()-10,availability_valid_until_ms:Date.now()+60000,quota_remaining_fraction:.7,quota_observed_at_ms:Date.now()-10,quota_valid_until_ms:Date.now()+60000,quality_state:'policy_admitted',estimated_cost_units:1});
 const c={schema:1,task_id:q.task_id,request_sha256:q.request_sha256,candidates:[row('astra','gpt-6-astra','ultra'),row('luna','gpt-6-luna','low')],model_tiers:{'gpt-6-astra':'frontier','gpt-6-luna':'fast'},native_reference_efforts:{codex:{'gpt-6-astra':'ultra','gpt-6-luna':'low'}},owner_scope:'workspace_write',chat_lane_eligible:false,request_class:'writer',task_contract:{coverage:'full',scope:'workspace_write',objective_sha256:q.request_sha256,contract_sha256:sha('contract'),context_sha256:sha(''),start_tree_sha256:sha('tree'),reference_policy_sha256:q.policy_sha256,valid_until_ms:Date.now()+600000,bindings_checked:true,execution_isolation:'codex_fresh_local_effects_v1',execution_isolation_sha256:sha('envelope'),staged_writer_envelope_sha256:sha('envelope'),staged_writer_base_sha256:sha('base'),...patch}};
 return{d,q,c,dir:join(d,'core')};
}
async function result(x,ticket,state,receiptPatch={},recordPatch={}){
 const path=join(x.dir,'staged-writer-receipts',ticket.attempt_id+'.json');await mkdir(join(x.dir,'staged-writer-receipts'),{recursive:true,mode:0o700});
 const raw=JSON.stringify({schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,configuration_sha256:ticket.configuration_sha256,state,envelope_sha256:ticket.staged_writer_envelope_sha256,base_sha256:ticket.staged_writer_base_sha256,original_unchanged:state!=='applied',native_turn_terminated:true,local_only_verified:true,native_profile_sha256:sha('profile'),checks_passed:state==='applied',original_contract_sha256:sha('contract'),mapped_final_artifact_sha256:sha('artifact'),...receiptPatch});await writeFile(path,raw,{mode:0o600});
 const pass=state==='applied';
 return{schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,candidate_id:ticket.candidate_id,configuration_sha256:ticket.configuration_sha256,selected_config:ticket.selected_config,acknowledged_config:ticket.selected_config,observed_config:null,status:'succeeded',dispatch_stage:'dispatched',side_effects:pass?'confirmed':'none',output:'raw candidate',execution_verified:true,native_turn_terminated:true,task_verified:pass,task_quality:pass?'task_verified':'failed',parity_state:'unverified',native_receipt:join(x.dir,'native-'+ticket.attempt_id),usage:{input_tokens:4,output_tokens:2},error:pass?null:'native_staged_writer_discarded',staged_writer:{state,receipt_path:path,receipt_sha256:sha(raw)},operational_quality:{schema:1,coverage:'full',assessment_state:pass?'task_contract_verified':'mismatch',contract_sha256:sha('contract'),witness_path:join(x.dir,'quality-witnesses',ticket.attempt_id+'.json'),witness_sha256:sha('witness'),artifact_sha256:sha('artifact'),workspace_after_sha256:sha('after'),failed_check_ids:pass?[]:['full.check'],corrective_attempts:0,local_only_verified:true},...recordPatch};
}
async function run(t,x,execute){const rt=await createRCCRuntime({stateDir:x.dir,hostAutoPlan:true,catalog:async()=>x.c,execute,verifyTask:async({task,children})=>({schema:1,task_id:task.task_id,task_verified:children.every(c=>c.task_quality==='task_verified'),parity_state:'unverified',output:children.map(c=>c.output).filter(Boolean).join('\n'),reason:'synthetic_full_child'})});t.after(()=>rt.close());await rt.submit(x.q);return{rt,out:await rt.wait({schema:1,task_id:x.q.task_id},{timeoutMs:10000})};}
test('413 full staged authority admits writer, but absent/partial/mismatched authority never descends',async t=>{
 const x=await setup(t),n=hostPlan(x.q,x.c).nodes[0];assert.equal(admittedRoute(n,x.q,x.c).class,'certified');
 for(const patch of [{coverage:'partial'},{scope:'read_only'},{staged_writer_base_sha256:null},{staged_writer_envelope_sha256:sha('other')},{execution_isolation:null},{valid_until_ms:1}])assert.equal(admittedRoute(n,x.q,{...x.c,task_contract:{...x.c.task_contract,...patch}}).class,'reference',JSON.stringify(patch));
});
test('413 cheap writer full-check atomic apply is adopted without claiming flagship parity',async t=>{const x=await setup(t),calls=[];const {out}=await run(t,x,async ticket=>{calls.push(ticket);assert.equal(ticket.selected_config.model,'gpt-6-luna');assert.equal(ticket.staged_writer_base_sha256,sha('base'));return result(x,ticket,'applied');});assert.equal(out.state,'completed',out.error);assert.equal(calls.length,1);assert.equal(out.result.parity_state,'unverified');});
test('413 discarded writer escalates once with fresh session and unchanged staging authority',async t=>{const x=await setup(t),calls=[];const {out}=await run(t,x,async ticket=>{calls.push(ticket);assert.equal(ticket.native_resume_session_id,null);assert.equal(ticket.staged_writer_base_sha256,sha('base'));return result(x,ticket,calls.length===1?'discarded':'applied');});assert.equal(out.state,'completed',out.error);assert.deepEqual(calls.map(t=>[t.selected_config.model,t.selected_config.effort]),[['gpt-6-luna','low'],['gpt-6-astra','ultra']]);});
test('413 unsafe/unproven staged outcomes are held and never replayed',async t=>{for(const label of ['changed','binding','hash','missing','held','running','effects','unverified_apply','body_running','body_failed','parent_symlink']){const x=await setup(t);let calls=0;const {out}=await run(t,x,async ticket=>{calls++;const r=await result(x,ticket,label==='held'?'held':label==='unverified_apply'?'applied':'discarded',label==='changed'?{original_unchanged:false}:label==='binding'?{base_sha256:sha('wrong')}:{});if(label==='parent_symlink'){const old=join(x.dir,'staged-writer-receipts');await rename(old,old+'-foreign');await symlink(old+'-foreign',old);}
if(label==='body_running'||label==='body_failed'){const bodyPatch=label==='body_running'?{native_turn_terminated:false}:{checks_passed:false};const replacement=await result(x,ticket,'applied',bodyPatch);return replacement;}
if(label==='hash')r.staged_writer.receipt_sha256=sha('wrong');if(label==='missing')delete r.staged_writer;if(label==='running')r.native_turn_terminated=false;if(label==='effects')r.side_effects='possible';if(label==='unverified_apply'){r.task_verified=false;r.task_quality='unverified';delete r.operational_quality;}return r;});assert.notEqual(out.state,'completed',label);assert.equal(calls,1,label);}});
// Part W (stage 5 fix round 1): a provider refusal before any work whose stage was discarded unapplied is a verified
// not-dispatched attempt (the receipt proves the original unchanged), never a staged hold; the node re-resolves away
// from the refused Codex instance, and with no other instance a staged writer holds with nothing replayed. The same
// reason claimed over a stage that was not discarded stays refused.
test('W staged: a pre-execution refusal over a discarded stage re-resolves; over a held stage it stays refused',async t=>{
 const refusal={status:'failed',dispatch_stage:'not_dispatched',output:null,execution_verified:false,task_verified:false,task_quality:'unverified',acknowledged_config:null,error:'provider_quota_rejected_before_execution',write_refusal:{schema:1,basis:'staged_copy_discarded',workspace_before_sha256:sha('stage'),workspace_after_sha256:sha('stage')},operational_quality:null};
 {const x=await setup(t);const tickets=[];const {rt,out}=await run(t,x,async ticket=>{tickets.push(ticket);if(tickets.length===1){const r=await result(x,ticket,'discarded',{},refusal);delete r.operational_quality;return r;}return result(x,ticket,'applied');});
  // Fix round 2 (S5-D6): the refusal avoids its row, nothing more (the
  // refreshed catalog drops what the host's receipt cools), so the other Codex
  // row runs next, in a fresh stage with the same staging authority.
  assert.equal(out.state,'completed',JSON.stringify(out));assert.equal(tickets.length,2);
  assert.notEqual(tickets[1].selected_config.model,tickets[0].selected_config.model);
  assert.equal(tickets[1].staged_writer_envelope_sha256,tickets[0].staged_writer_envelope_sha256);
  const child=rt._load(x.q.task_id).children[0];assert.equal(child.attempt_history[0].state,'verified_not_dispatched');
  assert.deepEqual(child.avoided_candidate_ids,[tickets[0].candidate_id]);}
 {const x=await setup(t);let calls=0;const {out}=await run(t,x,async ticket=>{calls++;const r=await result(x,ticket,'held',{},refusal);delete r.operational_quality;return r;});
  assert.equal(calls,1);assert.equal(out.state,'effects_uncertain');assert.equal(out.error,'execution_receipt_invalid');}
 // Fix round 2 (G5): a staged ticket attests only its discarded stage: an
 // unchanged-workspace basis with no staged writer is refused, never re-resolved.
 {const x=await setup(t);let calls=0;const {out}=await run(t,x,async ticket=>{calls++;
   return{schema:1,task_id:ticket.task_id,node_id:ticket.node_id,attempt_id:ticket.attempt_id,candidate_id:ticket.candidate_id,configuration_sha256:ticket.configuration_sha256,selected_config:ticket.selected_config,acknowledged_config:null,observed_config:null,native_receipt:join(x.dir,'native-'+ticket.attempt_id),usage:{input_tokens:0,output_tokens:0},native_summary:null,
     status:'failed',dispatch_stage:'not_dispatched',side_effects:'none',output:null,execution_verified:false,task_verified:false,task_quality:'unverified',parity_state:'unverified',error:'provider_quota_rejected_before_execution',
     write_refusal:{schema:1,basis:'workspace_unchanged',workspace_before_sha256:sha('tree'),workspace_after_sha256:sha('tree')}};});
  assert.equal(calls,1);assert.equal(out.state,'effects_uncertain');assert.equal(out.error,'execution_receipt_invalid');}
});
// Fix round 2 (G1): a write is re-dispatched after a refusal only while no
// earlier attempt of the node may have changed the workspace. A descent that
// ran in a stage discarded unapplied did not (its receipt proves the original
// unchanged), so its escalation's refusal before execution re-resolves.
test('G1 staged: after a discarded stage, a refused escalation re-resolves (the stage never touched the workspace)',async t=>{
 const refusal={status:'failed',dispatch_stage:'not_dispatched',output:null,execution_verified:false,task_verified:false,task_quality:'unverified',acknowledged_config:null,error:'provider_quota_rejected_before_execution',write_refusal:{schema:1,basis:'staged_copy_discarded',workspace_before_sha256:sha('stage'),workspace_after_sha256:sha('stage')},operational_quality:null};
 const x=await setup(t);const astra=x.c.candidates.find(r=>r.id==='astra');
 x.c.candidates.push({...astra,id:'astra-b',configuration_sha256:sha('astra-b')});
 const tickets=[];const {rt,out}=await run(t,x,async ticket=>{tickets.push(ticket);
  if(tickets.length===1)return result(x,ticket,'discarded');
  if(tickets.length===2){const r=await result(x,ticket,'discarded',{},refusal);delete r.operational_quality;return r;}
  return result(x,ticket,'applied');});
 assert.equal(out.state,'completed',JSON.stringify(out));
 assert.deepEqual(tickets.map(t=>[t.selected_config.model,t.selected_config.effort]),[['gpt-6-luna','low'],['gpt-6-astra','ultra'],['gpt-6-astra','ultra']]);
 assert.notEqual(tickets[2].candidate_id,tickets[1].candidate_id);
 const child=rt._load(x.q.task_id).children[0];
 assert.deepEqual(child.attempt_history.slice(0,2).map(e=>e.state),['ladder_verifier_failed','verified_not_dispatched']);
 assert.equal(child.attempt_history[0].staged_writer.state,'discarded');
});
