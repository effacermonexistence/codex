(()=>{
'use strict';

// A local, user-supplied observation envelope. This module does not read any
// other LuaLab store or infer a drug effect, safety status, or treatment plan.
const VERSION='lualab-outcome-record-v1';
const MAX_BYTES=1024*1024,MAX_OBSERVATIONS=512;
const FIELDS={
 document:['version','subject','observations'],
 subject:['localId','attestedSamePerson'],
 observation:['id','date','weightKg','bodyFatPct','bloodPressure','strength','symptoms','labs'],
 bloodPressure:['systolicMmHg','diastolicMmHg'],
 strength:['exercise','loadKg','reps'],
 symptom:['name','severity'],
 lab:['name','unit','value','low','high']
};
const localToday=()=>{
 const date=new Date(),pad=value=>String(value).padStart(2,'0');
 return `${date.getFullYear()}-${pad(date.getMonth()+1)}-${pad(date.getDate())}`;
};
function record(value,label,keys){
 if(!value||typeof value!=='object'||Array.isArray(value))throw new TypeError(`${label} must be an object.`);
 for(const key of Object.keys(value))if(!keys.includes(key))throw new TypeError(`${label} has an unsupported field: ${key}.`);
 for(const key of keys)if(!Object.hasOwn(value,key))throw new TypeError(`${label} is missing ${key}.`);
 return value;
}
function identifier(value,label){
 if(typeof value!=='string'||!/^[A-Za-z0-9_-]{1,64}$/.test(value))throw new TypeError(`${label} must be a local identifier of 1–64 letters, digits, underscores, or hyphens.`);
 return value;
}
function label(value,field,max=80){
 if(typeof value!=='string'||!value.trim()||value!==value.trim()||value.length>max||/[\u0000-\u001f\u007f-\u009f\ufffd\ud800-\udfff]/u.test(value))
  throw new TypeError(`${field} must be 1–${max} visible characters without surrounding spaces.`);
 return value;
}
function number(value,field,min,max,integer=false){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max||(integer&&!Number.isInteger(value)))
  throw new RangeError(`${field} must be a finite ${integer?'integer':'number'} from ${min} to ${max}.`);
 return value;
}
function optionalNumber(value,field,min,max){return value===null?null:number(value,field,min,max)}
function day(value,field){
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value)||value.startsWith('0000'))throw new TypeError(`${field} must be a real YYYY-MM-DD date.`);
 const time=Date.parse(value+'T00:00:00Z');
 if(!Number.isFinite(time)||new Date(time).toISOString().slice(0,10)!==value)throw new TypeError(`${field} must be a real YYYY-MM-DD date.`);
 return value;
}
function array(value,field,max){
 if(!Array.isArray(value)||value.length>max)throw new RangeError(`${field} must be an array with at most ${max} entries.`);
 return value;
}
function clean(input,options={}){
 const source=record(input,'Outcome document',FIELDS.document);
 if(source.version!==1)throw new TypeError('Outcome document version must be 1.');
 if(!options||typeof options!=='object'||Array.isArray(options)||Object.keys(options).some(key=>key!=='asOfDate'))
  throw new TypeError('Options may contain only asOfDate.');
 const opts=options;
 const asOfDate=day(Object.hasOwn(opts,'asOfDate')?opts.asOfDate:localToday(),'asOfDate');
 const rawSubject=record(source.subject,'Subject',FIELDS.subject);
 const subject={localId:identifier(rawSubject.localId,'subject.localId'),attestedSamePerson:rawSubject.attestedSamePerson};
 if(typeof subject.attestedSamePerson!=='boolean')throw new TypeError('subject.attestedSamePerson must be a boolean.');
 const seen=new Set();
 const observations=array(source.observations,'observations',MAX_OBSERVATIONS).map(raw=>{
  const item=record(raw,'Observation',FIELDS.observation);
  const id=identifier(item.id,'observation.id'),key=id.toLowerCase();
  if(seen.has(key))throw new TypeError('Observation IDs must be unique.');
  seen.add(key);
  const date=day(item.date,'observation.date');
  if(date>asOfDate)throw new RangeError('An observation cannot be dated after the analysis date.');
  const weightKg=optionalNumber(item.weightKg,'weightKg',0,1000);
  const bodyFatPct=optionalNumber(item.bodyFatPct,'bodyFatPct',0,100);
  let bloodPressure=null;
  if(item.bloodPressure!==null){
   const bp=record(item.bloodPressure,'Blood pressure',FIELDS.bloodPressure);
   bloodPressure={systolicMmHg:number(bp.systolicMmHg,'systolicMmHg',0,400),
    diastolicMmHg:number(bp.diastolicMmHg,'diastolicMmHg',0,300)};
  }
  const strength=array(item.strength,'strength',32).map(rawStrength=>{
   const row=record(rawStrength,'Strength entry',FIELDS.strength);
   return {exercise:label(row.exercise,'exercise'),loadKg:number(row.loadKg,'loadKg',0,2000),
    reps:number(row.reps,'reps',0,1000,true)};
  });
  const symptoms=array(item.symptoms,'symptoms',32).map(rawSymptom=>{
   const row=record(rawSymptom,'Symptom entry',FIELDS.symptom);
   return {name:label(row.name,'symptom.name'),severity:number(row.severity,'symptom.severity',0,10,true)};
  });
  const labs=array(item.labs,'labs',64).map(rawLab=>{
   const row=record(rawLab,'Lab entry',FIELDS.lab);
   const low=optionalNumber(row.low,'lab.low',-1e12,1e12),high=optionalNumber(row.high,'lab.high',-1e12,1e12);
   if(low!==null&&high!==null&&low>high)throw new RangeError('Lab low cannot exceed high.');
   return {name:label(row.name,'lab.name'),unit:label(row.unit,'lab.unit',40),
    value:number(row.value,'lab.value',-1e12,1e12),low,high};
  });
  return {id,date,weightKg,bodyFatPct,bloodPressure,strength,symptoms,labs};
 });
 return {version:1,subject,observations};
}
function parse(text,options={}){
 if(typeof text!=='string'||new TextEncoder().encode(text).length>MAX_BYTES)
  throw new TypeError('Outcome JSON must be a string no larger than 1 MiB.');
 let input;
 try{input=JSON.parse(text)}catch{throw new TypeError('Outcome JSON is invalid.')}
 return clean(input,options);
}
function json(input,options={}){
 // The import limit applies to UTF-8 bytes, not characters. Emit compact JSON
 // to avoid indentation alone making an otherwise small record unusable, then
 // enforce the same limit before returning any export artifact.
 const serialized=JSON.stringify(clean(input,options));
 if(new TextEncoder().encode(serialized).length>MAX_BYTES)
  throw new RangeError('Outcome JSON exceeds 1 MiB; reduce observations before export.');
 return serialized;
}

globalThis.LuaOutcomeRecord=Object.freeze({clean,parse,json,version:VERSION});
})();
