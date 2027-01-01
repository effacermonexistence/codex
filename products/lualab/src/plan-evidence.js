(()=>{
'use strict';

// Describes locally saved observations only. The caller must establish that
// these records belong to the person whose plan is being reviewed.
const CATEGORY_DEFS=[
  {id:'blood_count',label:'혈구·헤마토크릿',markers:[
    ['HCT',['헤마토크릿','hematocrit','haematocrit','hct']],
    ['HGB',['혈색소','헤모글로빈','hemoglobin','haemoglobin','hgb','hb']],
    ['RBC',['적혈구','적혈구 수','red blood cell count','rbc']],
    ['WBC',['백혈구','백혈구 수','white blood cell count','wbc']],
    ['PLT',['혈소판','혈소판 수','platelet count','platelets','plt']]
  ]},
  {id:'lipids',label:'지질',markers:[
    ['TOTAL_CHOLESTEROL',['총 콜레스테롤','총콜레스테롤','total cholesterol']],
    ['HDL',['hdl','hdl 콜레스테롤','hdl cholesterol']],
    ['LDL',['ldl','ldl 콜레스테롤','ldl cholesterol']],
    ['TRIGLYCERIDES',['중성지방','triglycerides','triglyceride','tg']]
  ]},
  {id:'liver',label:'간 관련 검사',markers:[
    ['ALT',['alt','alanine aminotransferase','알라닌 아미노전이효소']],
    ['AST',['ast','aspartate aminotransferase','아스파르테이트 아미노전이효소']],
    ['BILIRUBIN',['총 빌리루빈','총빌리루빈','total bilirubin']]
  ]},
  {id:'kidney',label:'신장 관련 검사',markers:[
    ['CREATININE',['크레아티닌','creatinine']],
    ['EGFR',['egfr','estimated glomerular filtration rate','추정 사구체여과율']],
    ['BUN',['bun','blood urea nitrogen','혈중요소질소']]
  ]},
  {id:'sex_hormones',label:'성호르몬 관련 검사',markers:[
    ['TT',['총 테스토스테론','총테스토스테론','테스토스테론(총)','total testosterone','testosterone, total','tt']],
    ['LH',['lh','황체형성호르몬','황체 형성 호르몬','luteinizing hormone','luteinising hormone']],
    ['FSH',['fsh','난포자극호르몬','난포 자극 호르몬','follicle-stimulating hormone','follicle stimulating hormone']],
    ['E2',['e2','에스트라디올','estradiol','oestradiol']],
    ['SHBG',['shbg','성호르몬결합글로불린','성호르몬 결합 글로불린','sex hormone-binding globulin','sex hormone binding globulin']]
  ]}
];
const normalName=name=>name.trim().normalize('NFC').replace(/\s+/g,' ').toLowerCase();
const aliasMap=new Map();
for(const category of CATEGORY_DEFS){
  for(const [marker,names] of category.markers){
    for(const name of names)aliasMap.set(normalName(name),{categoryId:category.id,marker});
  }
}
const localToday=()=>{
  const now=new Date(),pad=value=>String(value).padStart(2,'0');
  return `${now.getFullYear()}-${pad(now.getMonth()+1)}-${pad(now.getDate())}`;
};
function checkedDay(value){
  if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value)||value.startsWith('0000'))throw new TypeError('분석 기준일은 YYYY-MM-DD 형식이어야 해.');
  const parsed=new Date(value+'T00:00:00Z');
  if(!Number.isFinite(parsed.getTime())||parsed.toISOString().slice(0,10)!==value)throw new TypeError('분석 기준일이 실제 날짜가 아니야.');
  if(value>localToday())throw new RangeError('분석 기준일이 미래야.');
  return value;
}
function position(sample){
  if(sample.low!==null&&sample.value<sample.low)return 'below';
  if(sample.high!==null&&sample.value>sample.high)return 'above';
  return sample.low!==null&&sample.high!==null?'within':'unknown';
}
const publicSample=row=>({
  date:row.date,time:row.time,value:row.value,low:row.low,high:row.high,
  referencePosition:position(row),source:'local_saved_row'
});
function seriesReport(group){
  group.samples.sort((a,b)=>a.date.localeCompare(b.date)||a.time.localeCompare(b.time));
  const latestDate=group.samples.at(-1).date;
  const latestSamples=group.samples.filter(row=>row.date===latestDate).map(publicSample);
  const previousDate=group.samples.findLast(row=>row.date<latestDate)?.date??null;
  const previousSamples=previousDate===null?[]:group.samples.filter(row=>row.date===previousDate);
  const trendStatus=latestSamples.length!==1||previousSamples.length>1?'ambiguous_same_day':
    previousSamples.length===0?'insufficient_dates':'comparable';
  const observedChange=trendStatus==='comparable'?{
    fromDate:previousDate,toDate:latestDate,
    delta:latestSamples[0].value-previousSamples[0].value
  }:null;
  return {
    name:group.name,unit:group.unit,marker:group.marker,sampleCount:group.samples.length,
    latestDate,latestStatus:latestSamples.length===1?'one':'ambiguous',
    latest:latestSamples.length===1?latestSamples[0]:null,latestSamples,
    trendStatus,observedChange
  };
}
function assess(input={}){
  if(!input||typeof input!=='object')throw new TypeError('검사 기록 연결 입력을 확인해 줘.');
  const {linked,asOfDate=localToday()}=input;
  if(typeof linked!=='boolean')throw new TypeError('검사 기록 연결 여부를 확인해 줘.');
  const date=checkedDay(asOfDate);
  const categories=CATEGORY_DEFS.map(({id,label})=>({id,label,status:'not_linked',series:[]}));
  const common={version:'plan-evidence-v1',asOfDate:date,
    clinicalDetermination:'unknown',optimality:'unknown',pctStartDate:null,causalAttribution:'unknown'};
  if(!linked)return {...common,linkStatus:'not_linked',recordStatus:'not_linked',
    rowsConsidered:0,excludedAfterAsOf:0,unmatchedRows:0,categories};
  const rows=input.rows;
  if(!Array.isArray(rows)||rows.length>5000||!globalThis.LabIO?.clean)throw new TypeError('저장된 검사 기록 형식을 확인해 줘.');

  const groups=new Map();
  let rowsConsidered=0,excludedAfterAsOf=0,unmatchedRows=0;
  for(const original of rows){
    const row=globalThis.LabIO.clean(original);
    if(row.date>date){excludedAfterAsOf++;continue;}
    rowsConsidered++;
    const match=aliasMap.get(normalName(row.name));
    if(!match){unmatchedRows++;continue;}
    // Keep every entered name and unit separate. Never convert or silently
    // combine values that happen to map to the same marker.
    const key=JSON.stringify([row.name,row.unit]);
    if(!groups.has(key))groups.set(key,{...match,name:row.name,unit:row.unit,samples:[]});
    groups.get(key).samples.push(row);
  }
  for(const category of categories){
    category.series=[...groups.values()].filter(group=>group.categoryId===category.id)
      .map(seriesReport).sort((a,b)=>a.name.localeCompare(b.name)||a.unit.localeCompare(b.unit));
    category.status=category.series.length?'observed':'no_local_record';
  }
  return {...common,linkStatus:'linked_user_confirmed',recordStatus:rows.length?'available':'empty',
    rowsConsidered,excludedAfterAsOf,unmatchedRows,categories};
}

globalThis.LuaPlanEvidence=Object.freeze({assess,version:'plan-evidence-v1'});
})();
