(()=>{
'use strict';

// Arithmetic projection of a user-entered hypothetical plan. The curves use
// LuaLab's existing 100 mg, peak-normalized shape convention, not concentration
// or a measure that can be compared between different compounds.
const DAY_MS=86400000,REFERENCE_MG=100,MODEL_VERSION='relative-bateman-plan-timeline-v1';
const MAX_COMPOUNDS=8,MAX_WEEKS=24,MAX_PHASES=100,MAX_BYTES=1024*1024;
const fixedDay=value=>Number(value.toFixed(12));

function record(value,label,keys){
 if(!value||typeof value!=='object'||Array.isArray(value))throw new TypeError(`${label} must be an object.`);
 for(const key of Object.keys(value))if(!keys.includes(key))throw new TypeError(`${label} has an unsupported field: ${key}.`);
 for(const key of keys)if(!Object.hasOwn(value,key))throw new TypeError(`${label} is missing ${key}.`);
 return value;
}
function identifier(value,label){
 if(typeof value!=='string'||!/^[A-Za-z0-9_-]{1,64}$/.test(value))throw new TypeError(`${label} must be an identifier of 1–64 letters, digits, underscores, or hyphens.`);
 return value;
}
function name(value){
 if(typeof value!=='string'||!value.trim()||value.length>80||/[\u0000-\u001f\u007f-\u009f\ufffd\ud800-\udfff]/u.test(value))throw new TypeError('Compound name must be 1–80 visible characters.');
 return value;
}
function bounded(value,label,min,max,integer=false){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max||(integer&&!Number.isInteger(value)))throw new RangeError(`${label} must be ${integer?'an integer':'a finite number'} from ${min} to ${max}.`);
 return value;
}
function dateNumber(value){
 if(value===null)return null;
 if(typeof value!=='string'||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(value)||value.startsWith('0000'))throw new TypeError('startDate must be a real YYYY-MM-DD date or null.');
 const time=Date.parse(value+'T00:00:00Z');
 if(!Number.isFinite(time)||new Date(time).toISOString().slice(0,10)!==value)throw new TypeError('startDate must be a real YYYY-MM-DD date or null.');
 return time/DAY_MS;
}
function calendarDate(startDay,offset){
 if(startDay===null)return null;
 const time=(startDay+Math.floor(offset))*DAY_MS;
 const value=new Date(time).toISOString().slice(0,10);
 if(!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(value))throw new RangeError('Plan dates exceed the four-digit calendar range.');
 return value;
}

function clean(input){
 const doc=record(input,'Plan',['version','startDate','compounds','phases']);
 if(doc.version!==1)throw new TypeError('Plan version must be 1.');
 dateNumber(doc.startDate);
 if(!Array.isArray(doc.compounds)||!Array.isArray(doc.phases))throw new TypeError('compounds and phases must be arrays.');
 if(doc.compounds.length>MAX_COMPOUNDS||doc.phases.length>MAX_PHASES)throw new RangeError(`At most ${MAX_COMPOUNDS} compounds and ${MAX_PHASES} phases are allowed.`);
 const compoundIds=new Set(),phaseIds=new Set();
 const compounds=doc.compounds.map(raw=>{
  const item=record(raw,'Compound',['id','name','halfLifeDays','tmaxDays']);
  const id=identifier(item.id,'Compound id'),key=id.toLowerCase();
  if(compoundIds.has(key))throw new TypeError('Compound ids must be unique.');
  compoundIds.add(key);
  const halfLifeDays=bounded(item.halfLifeDays,'halfLifeDays',0.2,120);
  const tmaxDays=bounded(item.tmaxDays,'tmaxDays',0.2,30);
  if(tmaxDays>4*halfLifeDays)throw new RangeError('tmaxDays exceeds the displayed four-half-life tail.');
  return {id,name:name(item.name),halfLifeDays,tmaxDays};
 });
 const exactIds=new Set(compounds.map(item=>item.id));
 const phases=doc.phases.map(raw=>{
  const item=record(raw,'Phase',['id','compoundId','startWeek','endWeek','weeklyMg','eventsPerWeek']);
  const id=identifier(item.id,'Phase id'),key=id.toLowerCase();
  if(phaseIds.has(key))throw new TypeError('Phase ids must be unique.');
  phaseIds.add(key);
  const compoundId=identifier(item.compoundId,'Phase compoundId');
  if(!exactIds.has(compoundId))throw new TypeError('Phase compoundId must match a compound id.');
  const startWeek=bounded(item.startWeek,'startWeek',1,MAX_WEEKS,true);
  const endWeek=bounded(item.endWeek,'endWeek',startWeek,MAX_WEEKS,true);
  return {id,compoundId,startWeek,endWeek,
   weeklyMg:bounded(item.weeklyMg,'weeklyMg',0.000001,100000),
   eventsPerWeek:bounded(item.eventsPerWeek,'eventsPerWeek',1,28,true)};
 });
 const byCompound=new Map();
 for(const phase of phases){
  const previous=byCompound.get(phase.compoundId)||[];
  if(previous.some(other=>phase.startWeek<=other.endWeek&&other.startWeek<=phase.endWeek))throw new RangeError('Phases for the same compound cannot overlap, including their boundary weeks.');
  previous.push(phase);
  byCompound.set(phase.compoundId,previous);
 }
 const weeks=phases.reduce((max,phase)=>Math.max(max,phase.endWeek),0);
 if(doc.startDate!==null&&weeks>0)calendarDate(dateNumber(doc.startDate),weeks*7-1);
 return {version:1,startDate:doc.startDate,compounds,phases};
}
function parse(source){
 if(typeof source!=='string'||new TextEncoder().encode(source).length>MAX_BYTES)throw new TypeError('Plan JSON must be a string no larger than 1 MiB.');
 let input;
 try{input=JSON.parse(source)}catch{throw new TypeError('Plan JSON is invalid.')}
 return clean(input);
}
function json(input){return JSON.stringify(clean(input),null,2)}

// Solve the peak time implied by the entered half-life and tmax. This is the
// same relative curve convention as LuaLab's history and two-compound view.
function absorptionRate(ke,tmax){
 let low=-600,high=600;
 for(let i=0;i<90;i++){
  const logRatio=(low+high)/2;
  const peakDay=logRatio===0?1/ke:logRatio/(ke*Math.expm1(logRatio));
  if(peakDay>tmax)low=logRatio;else high=logRatio;
 }
 return ke*Math.exp((low+high)/2);
}
function shape(age,ke,ka,tmax){
 if(age<=0)return 0;
 const slow=Math.min(ke,ka),difference=Math.abs(ke-ka);
 if(difference===0)return age/tmax*Math.exp(-ke*(age-tmax));
 return Math.exp(-slow*(age-tmax))*(-Math.expm1(-difference*age))/(-Math.expm1(-difference*tmax));
}
function build(input){
 const doc=clean(input),startDay=dateNumber(doc.startDate);
 const weeks=doc.phases.reduce((max,phase)=>Math.max(max,phase.endWeek),0);
 const phaseWindows=doc.phases.map(phase=>{
  const startDayOffset=7*(phase.startWeek-1),endDayExclusive=7*phase.endWeek;
  return {id:phase.id,compoundId:phase.compoundId,startDay:startDayOffset,endDayExclusive,
   startDate:calendarDate(startDay,startDayOffset),endDate:calendarDate(startDay,endDayExclusive-1)};
 });
 const events=[];
 for(const phase of doc.phases){
  const amountMg=phase.weeklyMg/phase.eventsPerWeek;
  for(let week=phase.startWeek;week<=phase.endWeek;week++){
   for(let eventInWeek=0;eventInWeek<phase.eventsPerWeek;eventInWeek++){
    const day=fixedDay(7*(week-1)+7*eventInWeek/phase.eventsPerWeek);
    events.push({phaseId:phase.id,compoundId:phase.compoundId,week,eventInWeek,day,amountMg,
     date:calendarDate(startDay,day)});
   }
  }
 }
 events.sort((a,b)=>a.day-b.day||a.compoundId.localeCompare(b.compoundId)||a.phaseId.localeCompare(b.phaseId)||a.eventInWeek-b.eventInWeek);
 let maxDay=7*weeks;
 const definitions=new Map(doc.compounds.map(item=>[item.id,item]));
 const times=new Set([0,maxDay]);
 for(const window of phaseWindows){times.add(window.startDay);times.add(window.endDayExclusive)}
 for(const event of events){
  const compound=definitions.get(event.compoundId);
  times.add(event.day);
  times.add(fixedDay(event.day+compound.tmaxDays));
  maxDay=Math.max(maxDay,event.day+compound.tmaxDays+4*compound.halfLifeDays);
 }
 maxDay=fixedDay(maxDay);
 for(let step=0;step<=Math.floor(maxDay*4);step++)times.add(step/4);
 times.add(maxDay);
 const days=[...times].sort((a,b)=>a-b);
 const series=doc.compounds.filter(compound=>events.some(event=>event.compoundId===compound.id)).map(compound=>{
  const own=events.filter(event=>event.compoundId===compound.id);
  const ke=Math.LN2/compound.halfLifeDays,ka=absorptionRate(ke,compound.tmaxDays);
  const points=days.map(day=>{
   let level=0;
   for(const event of own){
    if(event.day>=day)break;
    level+=event.amountMg/REFERENCE_MG*shape(day-event.day,ke,ka,compound.tmaxDays);
   }
   if(!Number.isFinite(level)||level<0)throw new RangeError('The modeled curve could not be calculated.');
   return {day,level};
  });
  return {id:compound.id,name:compound.name,unit:'relative_index',events:own,points};
 });
 return {modelVersion:MODEL_VERSION,input:doc,weeks,maxDay,referenceMg:REFERENCE_MG,
  phaseWindows,events,series,notBloodConcentration:true,notComparableAcrossCompounds:true,
  clinicalRisk:'unknown',optimality:'unknown',pct:'unknown'};
}

globalThis.LuaPlanTimeline=Object.freeze({clean,parse,json,build,version:MODEL_VERSION});
})();
