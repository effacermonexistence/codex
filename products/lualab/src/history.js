(()=>{
'use strict';

// A dated-event replay of LuaLab's shape-only relative Bateman model.
// Levels are normalized within each compound to a 100 mg single-event peak.
// They are not blood concentrations, drug effects, or cross-compound equivalents.
const DAY_MS=86400000,REFERENCE_MG=100,MODEL_VERSION='relative-bateman-history-v1';
const MAX_COMPOUNDS=8,MAX_EVENTS=500,MAX_BYTES=1024*1024,MAX_SPAN_DAYS=730;
const fixedDay=value=>Number(value.toFixed(12));
const localToday=()=>{
 const now=new Date(),pad=value=>String(value).padStart(2,'0');
 return `${now.getFullYear()}-${pad(now.getMonth()+1)}-${pad(now.getDate())}`;
};
function dayNumber(value,label){
 if(typeof value!=='string'||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(value)||value.startsWith('0000'))throw new TypeError(`${label}는 YYYY-MM-DD 형식이어야 해.`);
 const time=Date.parse(value+'T00:00:00Z');
 if(!Number.isFinite(time)||new Date(time).toISOString().slice(0,10)!==value)throw new TypeError(`${label}가 실제 날짜가 아니야.`);
 return time/DAY_MS;
}
function bounded(value,label,min,max){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max)throw new RangeError(`${label}은 ${min}~${max} 범위의 유한한 숫자여야 해.`);
 return value;
}
function identifier(value,label){
 if(typeof value!=='string'||!/^[A-Za-z0-9_-]{1,64}$/.test(value))throw new TypeError(`${label}은 영문·숫자·밑줄·하이픈 1~64자로 입력해 줘.`);
 return value.toLowerCase();
}
function compoundName(value){
 if(typeof value!=='string')throw new TypeError('성분명을 입력해 줘.');
 const name=value.trim().normalize('NFC');
 if(!name||name.length>80||/[\u0000-\u001f\u007f-\u009f\ufffd\ud800-\udfff]/u.test(name))throw new TypeError('성분명은 제어 문자가 없는 1~80자여야 해.');
 return name;
}
function eventTime(value){
 if(value===undefined||value===null||value==='')return '';
 if(typeof value!=='string'||!/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(value))throw new TypeError('기록 시간은 HH:MM 형식이어야 해.');
 return value;
}
function eventNote(value){
 if(value===undefined||value===null)return '';
 if(typeof value!=='string')throw new TypeError('투여 사건 메모를 확인해 줘.');
 const note=value.trim().normalize('NFC');
 if(note.length>500||/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\ufffd\ud800-\udfff]/u.test(note))throw new TypeError('투여 사건 메모는 500자 이하여야 해.');
 return note;
}
function clean(doc,{today=localToday()}={}){
 if(!doc||typeof doc!=='object'||Array.isArray(doc)||doc.version!==1||!Array.isArray(doc.compounds)||!Array.isArray(doc.events))throw new TypeError('기록 파일의 버전과 배열 형식을 확인해 줘.');
 if(doc.compounds.length>MAX_COMPOUNDS||doc.events.length>MAX_EVENTS)throw new RangeError(`성분은 최대 ${MAX_COMPOUNDS}개, 투여 기록은 최대 ${MAX_EVENTS}건까지 허용해.`);
 const currentDay=dayNumber(today,'기준일');
 const compoundIds=new Set(),eventIds=new Set();
 const compounds=doc.compounds.map(item=>{
  if(!item||typeof item!=='object'||Array.isArray(item))throw new TypeError('성분 형식을 확인해 줘.');
  const id=identifier(item.id,'성분 ID');
  if(compoundIds.has(id))throw new TypeError('성분 ID가 중복돼.');
  compoundIds.add(id);
  const name=compoundName(item.name);
  const halfLifeDays=bounded(item.halfLifeDays,'모델 반감기',0.2,120);
  const tmaxDays=bounded(item.tmaxDays,'모델 최고점 시간',0.2,30);
  if(tmaxDays>4*halfLifeDays)throw new RangeError('모델 최고점 시간이 표시되는 감소 구간을 벗어나.');
  return {id,name,halfLifeDays,tmaxDays};
 });
 const events=doc.events.map(item=>{
  if(!item||typeof item!=='object'||Array.isArray(item))throw new TypeError('투여 사건 형식을 확인해 줘.');
  const id=identifier(item.id,'투여 사건 ID');
  if(eventIds.has(id))throw new TypeError('투여 사건 ID가 중복돼.');
  eventIds.add(id);
  const compoundId=identifier(item.compoundId,'투여 사건 성분 ID');
  if(!compoundIds.has(compoundId))throw new TypeError('투여 사건의 성분 ID가 성분 목록에 없어.');
  const date=item.date,time=eventTime(item.time),dateDay=dayNumber(date,'투여 사건 날짜');
  if(dateDay>currentDay)throw new RangeError('미래 투여 사건은 사용 이력에 기록할 수 없어.');
  const amountMg=bounded(item.amountMg,'투여 사건 양(mg)',0.000001,100000);
  const note=eventNote(item.note);
  return {id,date,time,compoundId,amountMg,note};
 });
 events.sort((a,b)=>a.date.localeCompare(b.date)||a.time.localeCompare(b.time)||a.id.localeCompare(b.id));
 if(events.length&&dayNumber(events.at(-1).date,'마지막 투여일')-dayNumber(events[0].date,'첫 투여일')>MAX_SPAN_DAYS)throw new RangeError(`한 번에 재생할 사용 이력은 최대 ${MAX_SPAN_DAYS}일까지야.`);
 return {version:1,compounds,events};
}
function parse(source,options){
 if(typeof source!=='string'||new TextEncoder().encode(source).length>MAX_BYTES)throw new TypeError('1 MiB 이하의 기록 JSON을 선택해 줘.');
 let doc;
 try{doc=JSON.parse(source)}catch{throw new TypeError('기록 JSON 형식을 확인해 줘.')}
 return clean(doc,options);
}
function json(doc,options){return JSON.stringify(clean(doc,options),null,2)}

// Solve the absorption rate implied by the user-entered tmax and half-life.
// This numerical shape has no bioavailability, clearance, or person-specific fit.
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
function simulate(doc,options){
 const record=clean(doc,options),{compounds,events}=record;
 if(!events.length)return {modelVersion:MODEL_VERSION,firstDate:null,firstTime:null,maxDay:0,referenceMg:REFERENCE_MG,series:[],notBloodConcentration:true,notComparableAcrossCompounds:true};
 const first=events[0],firstMoment=dayNumber(first.date,'첫 투여일')+Number((first.time||'00:00').slice(0,2))/24+Number((first.time||'00:00').slice(3,5))/1440;
 const definitions=new Map(compounds.map(item=>[item.id,item]));
 const prepared=events.map(item=>{
  const clock=item.time||'00:00';
  const at=dayNumber(item.date,'투여 사건 날짜')+Number(clock.slice(0,2))/24+Number(clock.slice(3,5))/1440;
  return {...item,day:fixedDay(at-firstMoment)};
 });
 let maxDay=0;
 const times=new Set([0]);
 for(const item of prepared){
  const def=definitions.get(item.compoundId);
  times.add(item.day);
  times.add(fixedDay(item.day+def.tmaxDays));
  maxDay=Math.max(maxDay,item.day+def.tmaxDays+4*def.halfLifeDays);
 }
 maxDay=fixedDay(maxDay);
 for(let step=0;step<=Math.floor(maxDay*4);step++)times.add(step/4);
 times.add(maxDay);
 const days=[...times].sort((a,b)=>a-b);
 const series=compounds.filter(def=>prepared.some(item=>item.compoundId===def.id)).map(def=>{
  const own=prepared.filter(item=>item.compoundId===def.id);
  const ke=Math.LN2/def.halfLifeDays,ka=absorptionRate(ke,def.tmaxDays);
  const points=days.map(day=>{
   let level=0;
   for(const event of own){
    if(event.day>=day)break;
    level+=event.amountMg/REFERENCE_MG*shape(day-event.day,ke,ka,def.tmaxDays);
   }
   return {day,level};
  });
  return {id:def.id,name:def.name,unit:'relative_index',events:own,points};
 });
 return {modelVersion:MODEL_VERSION,firstDate:first.date,firstTime:first.time,maxDay,referenceMg:REFERENCE_MG,series,notBloodConcentration:true,notComparableAcrossCompounds:true};
}

globalThis.LuaHistory=Object.freeze({clean,parse,json,simulate,version:MODEL_VERSION});
})();
