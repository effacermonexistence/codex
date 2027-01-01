(()=>{
'use strict';

// Admission layer for separately reviewed outcome models. The shipped app has
// no model that predicts personal results from a non-prescribed drug stack.
// A registry entry's URLs and validation claims are metadata, not proof that
// this JavaScript module has independently verified the underlying study.
const P=globalThis.LuaPlanTimeline;
const VERSION='lualab-outcome-admission-v1';
const GOALS=new Set(['body_mass','lean_mass','strength']);
const PACES=new Set(['unspecified','fast','balanced','conservative']);
const SEXES=new Set(['unknown','male','female','other']);
const TRAINING=new Set(['unknown','untrained','trained']);
const ADJUNCTS=new Set(['hcg','aromatase_inhibitor','serm','other']);
const OUTCOMES={
 body_mass_change_kg:{field:'bodyMassChangeKg',unit:'kg'},
 lean_mass_change_kg:{field:'leanMassChangeKg',unit:'kg'},
 strength_change:{field:'strengthChange',unit:'study_defined'},
 harm_probability:{field:'harmProbability',unit:'probability'}
};
const clone=value=>JSON.parse(JSON.stringify(value));
function record(value,label,allowed){
 if(!value||typeof value!=='object'||Array.isArray(value)||
    (Object.getPrototypeOf(value)!==Object.prototype&&Object.getPrototypeOf(value)!==null))
  throw new TypeError(`${label} must be a plain object.`);
 const descriptors=Object.getOwnPropertyDescriptors(value);
 for(const [key,descriptor] of Object.entries(descriptors)){
  if(!allowed.includes(key))throw new TypeError(`${label} has unsupported field ${key}.`);
  if(!Object.hasOwn(descriptor,'value'))throw new TypeError(`${label} cannot contain accessors.`);
 }
 return value;
}
function finite(value,label,min,max){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max)
  throw new RangeError(`${label} must be a finite number from ${min} to ${max}.`);
 return value;
}
function integer(value,label,min,max){
 finite(value,label,min,max);
 if(!Number.isInteger(value))throw new TypeError(`${label} must be an integer.`);
 return value;
}
function member(value,label,options){
 if(!options.has(value))throw new TypeError(`${label} is not supported.`);
 return value;
}
function optional(value,label,min,max){return value===undefined||value===null?null:finite(value,label,min,max)}
function cleanGoal(raw){
 const value=record(raw,'goal',['primary','pace','targetBodyMassKg','horizonWeeks']);
 const primary=member(value.primary,'goal.primary',GOALS);
 const pace=member(value.pace??'unspecified','goal.pace',PACES);
 const targetBodyMassKg=optional(value.targetBodyMassKg,'goal.targetBodyMassKg',1,1000);
 if(primary!=='body_mass'&&targetBodyMassKg!==null)
  throw new TypeError('targetBodyMassKg only belongs to a body_mass goal.');
 const horizonWeeks=value.horizonWeeks==null?null:integer(value.horizonWeeks,'goal.horizonWeeks',1,24);
 return {primary,pace,targetBodyMassKg,horizonWeeks};
}
function cleanAdjuncts(raw){
 if(raw===undefined||raw===null)return {status:'unknown',codes:[]};
 const value=record(raw,'status.adjuncts',['status','codes']);
 if(value.status!=='known'&&value.status!=='unknown')throw new TypeError('status.adjuncts.status must be known or unknown.');
 if(!Array.isArray(value.codes)||value.codes.length>8)throw new TypeError('status.adjuncts.codes must be an array of at most 8 codes.');
 const codes=value.codes.map(code=>member(code,'status.adjuncts code',ADJUNCTS)).sort();
 if(new Set(codes).size!==codes.length)throw new TypeError('status.adjuncts codes must be unique.');
 if(value.status==='unknown'&&codes.length)throw new TypeError('Unknown adjunct status cannot declare known codes.');
 return {status:value.status,codes};
}
function cleanStatus(raw){
 const value=record(raw,'status',['ageYears','sex','heightCm','bodyMassKg','trainingStatus','identityScope','adjuncts']);
 const ageYears=value.ageYears==null?null:integer(value.ageYears,'status.ageYears',0,130);
 const sex=member(value.sex??'unknown','status.sex',SEXES);
 const heightCm=optional(value.heightCm,'status.heightCm',1,300);
 const bodyMassKg=optional(value.bodyMassKg,'status.bodyMassKg',1,1000);
 const trainingStatus=member(value.trainingStatus??'unknown','status.trainingStatus',TRAINING);
 const identityScope=value.identityScope??'unverified';
 if(identityScope!=='unverified'&&identityScope!=='self_reported_same_person')
  throw new TypeError('status.identityScope is invalid.');
 return {ageYears,sex,heightCm,bodyMassKg,trainingStatus,identityScope,
  adjuncts:cleanAdjuncts(value.adjuncts)};
}
function planSignature(plan){
 if(!P?.clean)throw new Error('LuaPlanTimeline must load before LuaOutcomeEvidence.');
 const input=P.clean(plan),weeks=input.phases.reduce((max,phase)=>Math.max(max,phase.endWeek),0);
 const activeIds=new Set(input.phases.map(phase=>phase.compoundId));
 const compounds=input.compounds.filter(compound=>activeIds.has(compound.id)).map(compound=>{
  const weekly=Array.from({length:weeks},()=>({mg:0,events:0}));
  for(const phase of input.phases){
   if(phase.compoundId!==compound.id)continue;
   for(let week=phase.startWeek;week<=phase.endWeek;week++)
    weekly[week-1]={mg:phase.weeklyMg,events:phase.eventsPerWeek};
  }
  // The PlanV1 id is still a user-entered label, not a verified drug identity.
  // Keeping it in the signature prevents two distinct plan records with the
  // same display name and curve parameters from silently sharing a model.
  return {id:compound.id,name:compound.name,halfLifeDays:compound.halfLifeDays,tmaxDays:compound.tmaxDays,weekly};
 }).sort((a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b)));
 return JSON.stringify({weeks,compounds});
}
function url(value,label){
 if(typeof value!=='string'||!/^https:\/\/[A-Za-z0-9.-]+(?:[\/:?#][^\s]*)?$/.test(value))
  throw new TypeError(`${label} must be an HTTPS URL.`);
 return value;
}
function range(value,label,min,max){
 if(!Array.isArray(value)||value.length!==2)throw new TypeError(`${label} must have two bounds.`);
 const low=finite(value[0],label,min,max),high=finite(value[1],label,min,max);
 if(low>high)throw new RangeError(`${label} bounds are reversed.`);
 return [low,high];
}
function descriptor(raw){
 const model=record(raw,'registry model',['id','sourceUrl','validationUrl','validationKind','scope','outcomeKey','estimate']);
 if(typeof model.id!=='string'||!/^[A-Za-z0-9_-]{1,64}$/.test(model.id))throw new TypeError('registry model id is invalid.');
 const sourceUrl=url(model.sourceUrl,'sourceUrl'),validationUrl=url(model.validationUrl,'validationUrl');
 if(model.validationKind!=='external_holdout')throw new TypeError('registry model needs declared external holdout validation.');
 const scope=record(model.scope,'registry scope',['goalPrimary','weeks','interventionSignature','adjunctCodes','sex','trainingStatus','ageYearsRange','heightCmRange','bodyMassKgRange']);
 const goalPrimary=member(scope.goalPrimary,'registry goalPrimary',GOALS);
 const weeks=integer(scope.weeks,'registry weeks',1,24);
 if(typeof scope.interventionSignature!=='string'||!scope.interventionSignature)
  throw new TypeError('registry interventionSignature is required.');
 if(!Array.isArray(scope.adjunctCodes)||scope.adjunctCodes.length>8)
  throw new TypeError('registry adjunctCodes must be an array.');
 const adjunctCodes=scope.adjunctCodes.map(code=>member(code,'registry adjunct code',ADJUNCTS)).sort();
 if(new Set(adjunctCodes).size!==adjunctCodes.length||adjunctCodes.includes('other'))
  throw new TypeError('registry adjunct codes must be specific and unique.');
 const sex=member(scope.sex,'registry sex',SEXES),trainingStatus=member(scope.trainingStatus,'registry trainingStatus',TRAINING);
 if(sex==='unknown'||trainingStatus==='unknown')throw new TypeError('registry cohort characteristics must be specified.');
 const ageYearsRange=range(scope.ageYearsRange,'ageYearsRange',0,130);
 const heightCmRange=range(scope.heightCmRange,'heightCmRange',1,300);
 const bodyMassKgRange=range(scope.bodyMassKgRange,'bodyMassKgRange',1,1000);
 if(!Object.hasOwn(OUTCOMES,model.outcomeKey))throw new TypeError('registry outcomeKey is unsupported.');
 if(typeof model.estimate!=='function')throw new TypeError('registry estimate must be a function.');
 return {id:model.id,sourceUrl,validationUrl,validationKind:model.validationKind,
  scope:{goalPrimary,weeks,interventionSignature:scope.interventionSignature,
   adjunctCodes,sex,trainingStatus,ageYearsRange,heightCmRange,bodyMassKgRange},
  outcomeKey:model.outcomeKey,estimate:model.estimate};
}
function gate(model,goal,status,signature,weeks){
 const scope=model.scope,reasons=[];
 if(scope.goalPrimary!==goal.primary)reasons.push('goal_out_of_scope');
 if(scope.weeks!==weeks)reasons.push('duration_out_of_scope');
 if(scope.interventionSignature!==signature)reasons.push('intervention_out_of_scope');
 if(status.adjuncts.status!=='known')reasons.push('adjunct_status_unknown');
 else if(JSON.stringify(scope.adjunctCodes)!==JSON.stringify(status.adjuncts.codes))reasons.push('adjuncts_out_of_scope');
 if(status.sex==='unknown')reasons.push('sex_missing');
 else if(scope.sex!==status.sex)reasons.push('sex_out_of_scope');
 if(status.trainingStatus==='unknown')reasons.push('training_status_missing');
 else if(scope.trainingStatus!==status.trainingStatus)reasons.push('training_status_out_of_scope');
 for(const [field,bounds] of [['ageYears',scope.ageYearsRange],['heightCm',scope.heightCmRange],['bodyMassKg',scope.bodyMassKgRange]]){
  if(status[field]===null)reasons.push(`${field}_missing`);
  else if(status[field]<bounds[0]||status[field]>bounds[1])reasons.push(`${field}_out_of_scope`);
 }
 return reasons;
}
function unknownPredictions(){
 return {
  bodyMassChangeKg:{status:'unknown',estimate:null,interval:null,unit:'kg',modelId:null},
  leanMassChangeKg:{status:'unknown',estimate:null,interval:null,unit:'kg',modelId:null},
  strengthChange:{status:'unknown',estimate:null,interval:null,unit:'study_defined',modelId:null},
  harmProbability:{status:'unknown',estimate:null,interval:null,unit:'probability',modelId:null},
  recovery:{status:'unknown',estimate:null,interval:null,unit:'unknown',modelId:null}
 };
}
function assess(input){
 const value=record(input,'assessment',['goal','status','plan','registry']);
 const goal=cleanGoal(value.goal),status=cleanStatus(value.status),plan=P.clean(value.plan);
 const weeks=plan.phases.reduce((max,phase)=>Math.max(max,phase.endWeek),0);
 const activeCompoundCount=new Set(plan.phases.map(phase=>phase.compoundId)).size;
 const signature=planSignature(plan),registry=value.registry??[];
 if(!Array.isArray(registry)||registry.length>64)throw new TypeError('registry must be an array of at most 64 models.');
 const result={version:VERSION,goal,status,planSummary:{weeks,compoundCount:activeCompoundCount,
  targetDifferenceKg:goal.primary==='body_mass'&&goal.targetBodyMassKg!==null&&status.bodyMassKg!==null?
   goal.targetBodyMassKg-status.bodyMassKg:null},
  predictions:unknownPredictions(),reasons:[],modelChecks:[],matchedModelIds:[],
  recommendedPlan:null,clinicalOptimum:'unknown',pctStartDate:null,
  provenanceState:'registry_metadata_not_independently_verified'};
 if(status.identityScope!=='self_reported_same_person')result.reasons.push('identity_unverified');
 if(status.adjuncts.status!=='known')result.reasons.push('adjunct_status_unknown');
 if(status.adjuncts.codes.includes('other'))result.reasons.push('adjunct_type_unresolved');
 if(!weeks)result.reasons.push('plan_has_no_intervention');
 if(goal.horizonWeeks!==null&&goal.horizonWeeks!==weeks)result.reasons.push('goal_horizon_mismatch');
 const contextReasons=[];
 if(activeCompoundCount>1)contextReasons.push('multi_compound_requires_matching_model');
 if(status.adjuncts.codes.length)contextReasons.push('adjuncts_require_matching_model');
 if(!registry.length){result.reasons.push(...contextReasons,'no_admitted_model');return result}
 if(result.reasons.some(reason=>['identity_unverified','adjunct_status_unknown','adjunct_type_unresolved','plan_has_no_intervention','goal_horizon_mismatch'].includes(reason))){
  result.reasons.push(...contextReasons);
  return result;
 }
 let models;
 try{
  models=registry.map(descriptor);
  if(new Set(models.map(model=>model.id)).size!==models.length)throw new TypeError('registry model ids must be unique.');
 }catch{
  result.reasons.push('invalid_registry_entry');
  return result;
 }
 const eligible=[];
 for(const model of models){
  const reasons=gate(model,goal,status,signature,weeks);
  result.modelChecks.push({id:model.id,eligible:reasons.length===0,reasons});
  if(!reasons.length)eligible.push(model);
 }
 if(!eligible.length){
  result.reasons.push(...contextReasons,'no_applicable_model');
  return result;
 }
 for(const [key,info] of Object.entries(OUTCOMES)){
  const candidates=eligible.filter(model=>model.outcomeKey===key);
  if(candidates.length>1){result.reasons.push(`multiple_models_for_outcome:${key}`);continue;}
  if(!candidates.length)continue;
  const model=candidates[0];
  try{
   const raw=model.estimate({goal:clone(goal),status:clone(status),plan:clone(plan)});
   const estimate=record(raw,'model estimate',['point','lower','upper']);
   const point=finite(estimate.point,'model point',-1e9,1e9);
   const lower=finite(estimate.lower,'model lower',-1e9,1e9);
   const upper=finite(estimate.upper,'model upper',-1e9,1e9);
   if(lower>point||point>upper)throw new RangeError('model interval does not contain point.');
   if(key==='harm_probability'&&(lower<0||upper>1))throw new RangeError('harm probability is out of range.');
   result.predictions[info.field]={status:'declared_registry_model_estimate',estimate:point,
    interval:[lower,upper],unit:info.unit,modelId:model.id,
    sourceUrl:model.sourceUrl,validationUrl:model.validationUrl,
    provenanceState:'developer_registry_claim_requires_independent_verification'};
   result.matchedModelIds.push(model.id);
  }catch{result.reasons.push(`model_execution_failed:${model.id}`)}
 }
 return result;
}

globalThis.LuaOutcomeEvidence=Object.freeze({assess,planSignature,version:VERSION});
})();
