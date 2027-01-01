(()=>{
'use strict';

const DAY_MS=86400000;
const sourceUrl='https://pmc.ncbi.nlm.nih.gov/articles/PMC13641141/';
const aliases=Object.freeze({
  TT:new Set(['총 테스토스테론','총테스토스테론','테스토스테론(총)','total testosterone','testosterone, total','tt']),
  LH:new Set(['lh','황체형성호르몬','황체 형성 호르몬','luteinizing hormone','luteinising hormone']),
  FSH:new Set(['fsh','난포자극호르몬','난포 자극 호르몬','follicle-stimulating hormone','follicle stimulating hormone'])
});
const units=Object.freeze({
  TT:new Set(['ng/dL','nmol/L']),
  LH:new Set(['mIU/mL','IU/L']),
  FSH:new Set(['mIU/mL','IU/L'])
});

const localToday=()=>{
  const now=new Date(),pad=n=>String(n).padStart(2,'0');
  return `${now.getFullYear()}-${pad(now.getMonth()+1)}-${pad(now.getDate())}`;
};
function dateDay(value,label){
  if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value)||value.startsWith('0000'))throw new TypeError(`${label}는 YYYY-MM-DD 형식이어야 해.`);
  const parsed=new Date(value+'T00:00:00Z');
  if(!Number.isFinite(parsed.getTime())||parsed.toISOString().slice(0,10)!==value)throw new TypeError(`${label}가 실제 날짜가 아니야.`);
  return parsed.getTime()/DAY_MS;
}
function marker(name){
  const key=name.trim().normalize('NFC').replace(/\s+/g,' ').toLowerCase();
  return Object.keys(aliases).find(type=>aliases[type].has(key))||null;
}
function referencePosition(value,low,high){
  if(low!==null&&value<low)return 'below';
  if(high!==null&&value>high)return 'above';
  return low!==null&&high!==null?'within':'unknown';
}

function analyze(rows,{lastUseDate=null,asOfDate=localToday()}={}){
  if(!Array.isArray(rows)||rows.length>5000||!globalThis.LabIO?.clean)throw new TypeError('검사 기록 형식을 확인해 줘.');
  const asOfDay=dateDay(asOfDate,'기준일');
  if(lastUseDate==='')lastUseDate=null;
  const lastUseDay=lastUseDate===null?null:dateDay(lastUseDate,'마지막 사용일');
  if(lastUseDay!==null&&lastUseDay>asOfDay)throw new RangeError('마지막 사용일이 기준일보다 늦어.');

  const groups=new Map();
  let unsupportedUnitRows=0;
  for(const original of rows){
    const row=globalThis.LabIO.clean(original);
    const recordedDay=dateDay(row.date,'검사일');
    if(recordedDay>asOfDay)throw new RangeError('기준일 뒤의 검사 결과를 이전 시점 분석에 쓸 수 없어.');
    const type=marker(row.name);
    if(!type)continue;
    if(!units[type].has(row.unit)){unsupportedUnitRows++;continue;}
    const key=type+'|'+row.unit;
    if(!groups.has(key))groups.set(key,{marker:type,unit:row.unit,samples:[]});
    groups.get(key).samples.push({
      date:row.date,time:row.time,value:row.value,low:row.low,high:row.high,
      daysSinceLastUse:lastUseDay===null?null:recordedDay-lastUseDay,
      referencePosition:referencePosition(row.value,row.low,row.high)
    });
  }

  const series=[...groups.values()].sort((a,b)=>a.marker.localeCompare(b.marker)||a.unit.localeCompare(b.unit));
  for(const group of series){
    group.samples.sort((a,b)=>a.date.localeCompare(b.date)||a.time.localeCompare(b.time));
    const relevant=lastUseDay===null?group.samples:group.samples.filter(sample=>sample.daysSinceLastUse>=0);
    const latest=relevant.at(-1);
    const prior=latest?relevant.findLast(sample=>sample.date<latest.date):null;
    const latestCount=latest?relevant.filter(sample=>sample.date===latest.date).length:0;
    const priorCount=prior?relevant.filter(sample=>sample.date===prior.date).length:0;
    const comparable=latest&&prior&&latestCount===1&&priorCount===1;
    const delta=comparable?latest.value-prior.value:null;
    group.observedChange=comparable?{
      fromDate:prior.date,toDate:latest.date,delta,
      direction:delta>0?'higher':delta<0?'lower':'same'
    }:null;
  }
  return {
    lastUseDate,asOfDate,elapsedDays:lastUseDay===null?null:asOfDay-lastUseDay,
    populationContext:{kind:'group_context',horizonMonths:12,sourceUrl},
    series,missingMarkers:['TT','LH','FSH'].filter(type=>!series.some(group=>group.marker===type)),
    unsupportedUnitRows,personalRecoveryDate:null,pctStartDate:null
  };
}

globalThis.LuaRecovery=Object.freeze({analyze});
})();
