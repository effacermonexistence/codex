(()=>{
'use strict';

const optionalWeight=(value,label)=>{
  if(value===null||value===undefined||value==='')return null;
  if(typeof value!=='number'||!Number.isFinite(value)||value<20||value>400){
    throw new RangeError(`${label}은 20~400 kg 범위의 숫자여야 해.`);
  }
  return value;
};

function summarize(config,context={}){
  if(!config||!Number.isInteger(config.weeks)||config.weeks<4||config.weeks>24||!Array.isArray(config.compounds)||config.compounds.length!==2){
    throw new TypeError('계획 입력을 확인해 줘.');
  }
  const currentKg=optionalWeight(context.currentKg,'현재 체중');
  const targetKg=optionalWeight(context.targetKg,'목표 체중');
  if(targetKg!==null&&currentKg===null)throw new TypeError('목표 체중을 쓰려면 현재 체중도 입력해 줘.');
  const components=config.compounds.map(compound=>{
    const weeklyMg=compound.concentrationMgMl*compound.volumeMlWeek;
    if(!Number.isFinite(weeklyMg)||weeklyMg<=0)throw new TypeError('제품 농도와 주당 부피를 확인해 줘.');
    return {id:compound.id,weeklyMg,mgPerKgWeek:currentKg===null?null:weeklyMg/currentKg};
  });
  return {
    currentKg,targetKg,
    targetDifferenceKg:targetKg===null?null:targetKg-currentKg,
    targetDifferencePerWeekKg:targetKg===null?null:(targetKg-currentKg)/config.weeks,
    components,
    determination:'unknown'
  };
}

function inspectCurve(config,result){
  if(!config||!result||result.weeks!==config.weeks||!Array.isArray(result.series)||result.series.length!==2){
    throw new TypeError('곡선 결과와 계획이 일치하지 않아.');
  }
  const inputWindowEndDay=7*config.weeks;
  const components=result.series.map((series,i)=>{
    if(series.id!==config.compounds[i].id||!series.events.length)throw new TypeError('성분 곡선이 계획과 일치하지 않아.');
    const firstWeekPeak=Math.max(...series.points.filter(point=>point.day<=7).map(point=>point.level));
    const endPoint=series.points.find(point=>point.day===inputWindowEndDay);
    if(!Number.isFinite(firstWeekPeak)||firstWeekPeak<=0||!endPoint)throw new TypeError('곡선 검토값이 빠져 있어.');
    const {peak,trough}=series.summary;
    return {
      id:series.id,
      lastInputDay:series.events.at(-1).day,
      indexAtWindowEnd:endPoint.level,
      accumulationVsFirstWeek:peak.level/firstWeekPeak,
      lastWeekSwingPercent:100*(peak.level-trough.level)/peak.level
    };
  });
  return {inputWindowEndDay,components,clinicalRisk:'unknown',pctStartDay:'unknown'};
}

globalThis.LuaPlanReview=Object.freeze({summarize,inspectCurve});
})();
