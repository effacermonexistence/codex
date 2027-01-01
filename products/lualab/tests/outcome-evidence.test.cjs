'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
require('../src/plan-timeline.js');
require('../src/outcome-evidence.js');
const E=globalThis.LuaOutcomeEvidence;

const compound=(id,name)=>({id,name,halfLifeDays:2,tmaxDays:1});
const phase=(id,compoundId,weeklyMg=10,weeks=2)=>({id,compoundId,startWeek:1,endWeek:weeks,weeklyMg,eventsPerWeek:2});
const single=()=>({version:1,startDate:null,compounds:[compound('a','Synthetic A')],phases:[phase('p','a')]});
const combo=()=>({version:1,startDate:null,compounds:[
 {id:'testosterone',name:'Testosterone enanthate',halfLifeDays:4.5,tmaxDays:2},
 {id:'nandrolone',name:'Nandrolone decanoate',halfLifeDays:6,tmaxDays:3}
],phases:[
 {id:'t',compoundId:'testosterone',startWeek:1,endWeek:16,weeklyMg:250,eventsPerWeek:2},
 {id:'n',compoundId:'nandrolone',startWeek:1,endWeek:16,weeklyMg:250,eventsPerWeek:2}
]});
const goal=(overrides={})=>({primary:'body_mass',pace:'fast',targetBodyMassKg:70,horizonWeeks:2,...overrides});
const status=(overrides={})=>({ageYears:25,sex:'male',heightCm:170,bodyMassKg:63,
 trainingStatus:'trained',identityScope:'self_reported_same_person',
 adjuncts:{status:'known',codes:[]},...overrides});
const registryModel=(plan,estimate=()=>({point:1,lower:0,upper:2}))=>({
 id:'synthetic_mock_only',sourceUrl:'https://example.org/synthetic-source',
 validationUrl:'https://example.org/synthetic-external-holdout',validationKind:'external_holdout',
 scope:{goalPrimary:'body_mass',weeks:2,interventionSignature:E.planSignature(plan),adjunctCodes:[],
  sex:'male',trainingStatus:'trained',ageYearsRange:[20,30],heightCmRange:[160,180],bodyMassKgRange:[50,80]},
 outcomeKey:'body_mass_change_kg',estimate
});

test('screenshot-like combination and adjuncts abstain without a matching model',()=>{
 const plan=combo(),g=goal({horizonWeeks:16}),s=status({identityScope:'unverified',
  adjuncts:{status:'known',codes:['hcg','aromatase_inhibitor','serm']}});
 const before=structuredClone({plan,g,s});
 const report=E.assess({goal:g,status:s,plan});
 assert.equal(report.planSummary.compoundCount,2);
 assert.equal(report.planSummary.targetDifferenceKg,7);
 assert.ok(report.reasons.includes('identity_unverified'));
 assert.ok(report.reasons.includes('multi_compound_requires_matching_model'));
 assert.ok(report.reasons.includes('adjuncts_require_matching_model'));
 assert.ok(report.reasons.includes('no_admitted_model'));
 for(const prediction of Object.values(report.predictions)){
  assert.equal(prediction.status,'unknown');assert.equal(prediction.estimate,null);
 }
 assert.equal(report.pctStartDate,null);
 assert.equal(report.recommendedPlan,null);
 assert.equal(report.clinicalOptimum,'unknown');
 assert.deepEqual({plan,g,s},before);
});

test('unknown adjunct status cannot silently become none or execute a model',()=>{
 const plan=single();let calls=0;
 const model=registryModel(plan,()=>{calls++;return {point:1,lower:0,upper:2}});
 const inputStatus=status();delete inputStatus.adjuncts;
 const report=E.assess({goal:goal(),status:inputStatus,plan,registry:[model]});
 assert.equal(report.status.adjuncts.status,'unknown');
 assert.ok(report.reasons.includes('adjunct_status_unknown'));
 assert.equal(calls,0);
 assert.equal(report.predictions.bodyMassChangeKg.estimate,null);
});

test('a synthetic exact-scope descriptor proves gated callback execution without a clinical winner',()=>{
 const plan=single(),g=goal(),s=status();let calls=0;
 const model=registryModel(plan,()=>{calls++;return {point:1,lower:0,upper:2}});
 const report=E.assess({goal:g,status:s,plan,registry:[model]});
 assert.equal(calls,1);
 assert.equal(report.predictions.bodyMassChangeKg.status,'declared_registry_model_estimate');
 assert.deepEqual(report.predictions.bodyMassChangeKg.interval,[0,2]);
 assert.equal(report.predictions.bodyMassChangeKg.estimate,1);
 assert.equal(report.predictions.leanMassChangeKg.estimate,null);
 assert.equal(report.predictions.harmProbability.estimate,null);
 assert.equal(report.clinicalOptimum,'unknown');
 assert.equal(report.recommendedPlan,null);
 assert.equal(report.pctStartDate,null);
 assert.equal(report.provenanceState,'registry_metadata_not_independently_verified');
});

test('changed intervention, missing identity, and changed cohort stop execution',()=>{
 const plan=single();let calls=0;
 const model=registryModel(plan,()=>{calls++;return {point:1,lower:0,upper:2}});
 const different=single();different.phases[0].weeklyMg=11;
 const changed=E.assess({goal:goal(),status:status(),plan:different,registry:[model]});
 assert.equal(changed.modelChecks[0].eligible,false);
 assert.ok(changed.modelChecks[0].reasons.includes('intervention_out_of_scope'));
 assert.equal(changed.predictions.bodyMassChangeKg.estimate,null);
 const unverified=E.assess({goal:goal(),status:status({identityScope:'unverified'}),plan,registry:[model]});
 assert.ok(unverified.reasons.includes('identity_unverified'));
 const cohort=E.assess({goal:goal(),status:status({ageYears:40}),plan,registry:[model]});
 assert.ok(cohort.modelChecks[0].reasons.includes('ageYears_out_of_scope'));
 assert.equal(calls,0);
});

test('invalid descriptor or invalid model output is quarantined',()=>{
 const plan=single();let calls=0;
 const model=registryModel(plan,()=>{calls++;return {point:2,lower:3,upper:4}});
 const invalid=E.assess({goal:goal(),status:status(),plan,registry:[{...model,validationKind:'unreviewed'}]});
 assert.ok(invalid.reasons.includes('invalid_registry_entry'));
 assert.equal(calls,0);
 const failed=E.assess({goal:goal(),status:status(),plan,registry:[model]});
 assert.ok(failed.reasons.includes('model_execution_failed:synthetic_mock_only'));
 assert.equal(failed.predictions.bodyMassChangeKg.estimate,null);
 assert.equal(calls,1);
});

test('invalid goals, unrelated local labs, and malformed adjunct disclosure fail closed',()=>{
 const plan=single();
 assert.throws(()=>E.assess({goal:goal({primary:'unknown'}),status:status(),plan}),/goal.primary/);
 assert.throws(()=>E.assess({goal:goal({primary:'lean_mass'}),status:status(),plan}),/targetBodyMassKg/);
 const withLabs=status();Object.defineProperty(withLabs,'labRows',{enumerable:true,get(){throw Error('must not read')}});
 assert.throws(()=>E.assess({goal:goal(),status:withLabs,plan}),/unsupported field labRows/);
 assert.throws(()=>E.assess({goal:goal(),status:status({adjuncts:{status:'unknown',codes:['hcg']}}),plan}),/Unknown adjunct status/);
 assert.throws(()=>E.assess({goal:goal(),status:status({bodyMassKg:Infinity}),plan}),/bodyMassKg/);
});

test('intervention signature ignores cosmetic phase ids, start-date labels, and compound order',()=>{
 const a=combo(),b=combo();
 b.startDate='2028-01-01';
 b.compounds.reverse();b.phases.reverse();b.phases[0].id='renamed-one';b.phases[1].id='renamed-two';
 assert.equal(E.planSignature(a),E.planSignature(b));
 b.phases[0].eventsPerWeek=3;
 assert.notEqual(E.planSignature(a),E.planSignature(b));
});

test('compound record ids distinguish otherwise identical free-text compound entries',()=>{
 const a=single(),b=single();
 b.compounds[0].id='b';b.phases[0].compoundId='b';
 assert.notEqual(E.planSignature(a),E.planSignature(b));
});

test('unused compound definitions do not make one active intervention a combination or change its model match',()=>{
 const one=single(),withUnused=single();
 withUnused.compounds.push(compound('unused','Unused definition'));
 assert.equal(E.planSignature(one),E.planSignature(withUnused));
 const noModel=E.assess({goal:goal(),status:status(),plan:withUnused});
 assert.equal(noModel.planSummary.compoundCount,1);
 assert.ok(!noModel.reasons.includes('multi_compound_requires_matching_model'));
 let calls=0;
 const model=registryModel(one,()=>{calls++;return {point:1,lower:0,upper:2}});
 const matched=E.assess({goal:goal(),status:status(),plan:withUnused,registry:[model]});
 assert.equal(matched.planSummary.compoundCount,1);
 assert.deepEqual(matched.matchedModelIds,['synthetic_mock_only']);
 assert.equal(calls,1);
});
