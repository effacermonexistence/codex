(()=>{
'use strict';
const DAY_MS=86400000;
const today=()=>{
  const date=new Date(),pad=value=>String(value).padStart(2,'0');
  return `${date.getFullYear()}-${pad(date.getMonth()+1)}-${pad(date.getDate())}`;
};
function day(value,label){
  if(typeof value!=='string'||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(value)||value.startsWith('0000'))throw new TypeError(`${label}는 YYYY-MM-DD 형식이어야 해.`);
  const parsed=new Date(value+'T00:00:00Z');
  if(!Number.isFinite(parsed.getTime())||parsed.toISOString().slice(0,10)!==value)throw new TypeError(`${label}가 실제 날짜가 아니야.`);
  return parsed.getTime()/DAY_MS;
}
const key=(name,unit)=>JSON.stringify([name,unit]);
function selectedPair(item){
  if(!item||typeof item.name!=='string'||typeof item.unit!=='string')throw new TypeError('선택 항목은 검사명과 단위가 필요해.');
  const name=item.name.trim().normalize('NFC'),unit=item.unit.trim().normalize('NFC');
  if(!name||!unit||name.length>80||unit.length>40)throw new TypeError('선택한 검사명과 단위를 확인해 줘.');
  return {name,unit};
}
function referencePosition(sample){
  if(sample.low!==null&&sample.value<sample.low)return 'below';
  if(sample.high!==null&&sample.value>sample.high)return 'above';
  return sample.low!==null&&sample.high!==null?'within':'unknown';
}
function oneOnDate(samples,date){
  const matches=samples.filter(sample=>sample.date===date);
  return {status:matches.length===0?'missing':matches.length===1?'one':'ambiguous',sample:matches.length===1?matches[0]:null};
}
function analyze(rows,{selected=null,baselineDate=null,asOfDate=today()}={}){
  if(!Array.isArray(rows)||rows.length>5000||!globalThis.LabIO?.clean)throw new TypeError('검사 기록 형식을 확인해 줘.');
  const asOfDay=day(asOfDate,'분석 기준일');
  if(asOfDay>day(today(),'오늘'))throw new RangeError('분석 기준일이 미래야.');
  if(baselineDate==='')baselineDate=null;
  if(baselineDate!==null)day(baselineDate,'비교 기준일');

  const groups=new Map();
  if(selected!==null){
    if(!Array.isArray(selected)||selected.length>5000)throw new TypeError('선택 항목 배열을 확인해 줘.');
    for(const item of selected){
      const pair=selectedPair(item),id=key(pair.name,pair.unit);
      if(!groups.has(id))groups.set(id,{...pair,samples:[]});
    }
  }
  let excludedAfterAsOf=0;
  for(const original of rows){
    const row=globalThis.LabIO.clean(original);
    if(day(row.date,'검사일')>asOfDay){excludedAfterAsOf++;continue;}
    const id=key(row.name,row.unit);
    if(selected!==null&&!groups.has(id))continue;
    if(!groups.has(id))groups.set(id,{name:row.name,unit:row.unit,samples:[]});
    const sample={date:row.date,time:row.time,value:row.value,low:row.low,high:row.high};
    groups.get(id).samples.push({...sample,referencePosition:referencePosition(sample)});
  }

  const series=[...groups.values()].sort((a,b)=>a.name.localeCompare(b.name)||a.unit.localeCompare(b.unit));
  for(const group of series){
    const samples=group.samples;
    samples.sort((a,b)=>a.date.localeCompare(b.date)||a.time.localeCompare(b.time));
    const firstDate=samples[0]?.date??null,lastDate=samples.at(-1)?.date??null;
    const baselineChoice=oneOnDate(samples,baselineDate??firstDate);
    const latestChoice=oneOnDate(samples,lastDate);
    const baseline=baselineChoice.sample?{...baselineChoice.sample,kind:baselineDate===null?'first_observed':'selected_date'}:null;
    const latest=latestChoice.sample;
    const canCompare=baseline&&latest&&latest.date>baseline.date;
    const absolute=canCompare?latest.value-baseline.value:null;
    group.baselineStatus=baselineChoice.status;
    group.latestStatus=latestChoice.status;
    group.baseline=baseline;
    group.latest=latest;
    group.latestVsBaseline=canCompare?{
      absolute,percent:baseline.value===0?null:100*absolute/baseline.value,
      fromDate:baseline.date,toDate:latest.date
    }:null;
    const previousDate=latest?([...new Set(samples.map(sample=>sample.date))].filter(date=>date<latest.date).at(-1)??null):null;
    const previous=previousDate?oneOnDate(samples,previousDate).sample:null;
    group.observedChange=latest&&previous?{fromDate:previous.date,toDate:latest.date,delta:latest.value-previous.value}:null;
  }
  return {asOfDate,baselineDate,excludedAfterAsOf,series};
}
globalThis.LuaLabContext=Object.freeze({analyze});
})();
