(()=>{
'use strict';

// Compare only the same compound's two relative-index curves. Both scenarios
// start at model day zero; no real calendar date or blood concentration is
// inferred. A model-parameter change makes numerical overlays incomparable.
function compare(configA,configB){
 if(!globalThis.LuaStack?.simulate)throw new TypeError('상대 지수 모델을 먼저 불러와 줘.');
 const a=globalThis.LuaStack.simulate(configA);
 const b=globalThis.LuaStack.simulate(configB);
 const definitionsA=new Map(configA.compounds.map(compound=>[compound.id,compound]));
 const definitionsB=new Map(configB.compounds.map(compound=>[compound.id,compound]));
 if(definitionsA.size!==2||definitionsB.size!==2||
    [...definitionsA.keys()].some(id=>!definitionsB.has(id))) {
  throw new TypeError('같은 두 성분의 입력만 A/B로 비교할 수 있어.');
 }
 for(const [id,first] of definitionsA){
  const second=definitionsB.get(id);
  if(first.name.trim()!==second.name.trim()||first.halfLifeDays!==second.halfLifeDays||first.tmaxDays!==second.tmaxDays){
   throw new TypeError('성분명, 감소 반감기와 최고점 가정이 같아야 A/B 곡선을 비교할 수 있어.');
  }
 }
 const byIdB=new Map(b.series.map(series=>[series.id,series]));
 const upperBound=Math.min(a.maxDay,b.maxDay);
 const series=a.series.map(first=>{
  const second=byIdB.get(first.id);
  const secondValues=new Map(second.points.map(point=>[point.day,point.level]));
  const points=first.points.filter(point=>point.day<=upperBound&&secondValues.has(point.day)).map(point=>{
   const valueB=secondValues.get(point.day);
   return {day:point.day,a:point.level,b:valueB,difference:valueB-point.level};
  });
  if(points.length<2)throw new TypeError('공통 계산 시점이 부족해 A/B 곡선을 비교할 수 없어.');
  return {id:first.id,name:first.name,unit:'relative_index',points};
 });
 const commonEndDay=Math.min(...series.map(item=>item.points.at(-1).day));
 return {
  modelVersion:'relative-plan-compare-v1',sourceModelVersion:globalThis.LuaStack.version,
  commonEndDay,aInputEndDay:7*configA.weeks,bInputEndDay:7*configB.weeks,
  series,clinicalRanking:null,bloodConcentration:null,pctStartDay:null
 };
}

globalThis.LuaPlanCompare=Object.freeze({compare});
})();
