(()=>{
'use strict';

// This module compares arithmetic properties of user-authored model inputs.
// It does not construct a regimen or estimate clinical benefit, harm, or PCT.
const TIMELINE=globalThis.LuaPlanTimeline;
const VERSION='lualab-objective-proxies-v1';
const STEP=0.25;
const close=(a,b)=>Math.abs(a-b)<=Math.max(1e-10,Math.max(Math.abs(a),Math.abs(b))*1e-12);

function weeklyInputs(input,weeks,id){
 const weekly=Array(weeks).fill(0);
 for(const phase of input.phases){
  if(phase.compoundId!==id)continue;
  for(let week=phase.startWeek;week<=phase.endWeek;week++)weekly[week-1]=phase.weeklyMg;
 }
 return weekly;
}
function activeSamples(series,horizonDay){
 if(!series)return Array(horizonDay/STEP+1).fill(0);
 const map=new Map(series.points.map(point=>[point.day,point.level]));
 const samples=[];
 for(let i=0;i<=horizonDay/STEP;i++){
  const value=map.get(i*STEP);
  if(!Number.isFinite(value))throw new RangeError('The model has no complete common active-window sample grid.');
  samples.push(value);
 }
 return samples;
}
function arithmeticMetrics(samples,horizonDay){
 if(!horizonDay)return {sampledPeak:null,sampledAuc:null,meanLevel:null,
  rmsVariation:null,lastWeekRange:null,lastWeekRangeFraction:null};
 const sampledPeak=Math.max(...samples);
 let sampledAuc=0;
 for(let i=1;i<samples.length;i++)sampledAuc+=STEP*(samples[i-1]+samples[i])/2;
 const meanLevel=sampledAuc/horizonDay;
 const rmsVariation=Math.sqrt(samples.reduce((sum,value)=>sum+(value-meanLevel)**2,0)/samples.length);
 const lastWeek=samples.slice(-Math.min(samples.length,7/STEP+1));
 const lastWeekPeak=Math.max(...lastWeek),lastWeekTrough=Math.min(...lastWeek);
 const lastWeekRange=lastWeekPeak-lastWeekTrough;
 return {sampledPeak,sampledAuc,meanLevel,rmsVariation,lastWeekRange,
  lastWeekRangeFraction:lastWeekPeak>0?lastWeekRange/lastWeekPeak:null};
}
function summarize(plan){
 if(!TIMELINE?.clean||!TIMELINE?.build)throw new Error('LuaPlanTimeline is required before LuaObjectiveMetrics.');
 const input=TIMELINE.clean(plan),model=TIMELINE.build(input);
 const horizonDay=model.weeks*7;
 const seriesById=new Map(model.series.map(series=>[series.id,series]));
 const compounds=input.compounds.map(compound=>{
  const weeklyMg=weeklyInputs(input,model.weeks,compound.id);
  const totalEnteredMg=weeklyMg.reduce((sum,amount)=>sum+amount,0);
  const ownSeries=seriesById.get(compound.id);
  const eventCount=ownSeries?.events.length??0;
  const metrics=arithmeticMetrics(activeSamples(ownSeries,horizonDay),horizonDay);
  return {id:compound.id,name:compound.name,halfLifeDays:compound.halfLifeDays,
   tmaxDays:compound.tmaxDays,weeklyMg,totalEnteredMg,eventCount,
   activeWindow:metrics};
 });
 return {version:VERSION,modelVersion:model.modelVersion,input,weeks:model.weeks,horizonDay,
  sampleStepDays:STEP,referenceMg:model.referenceMg,compounds,
  comparisonScope:'same-compound, same-model, same-weekly-input, active-window proxies only',
  clinicalResponse:'unknown',clinicalRisk:'unknown',pct:'unknown'};
}
function proxyDominance(a,b){
 const ar=a.activeWindow.lastWeekRangeFraction,br=b.activeWindow.lastWeekRangeFraction;
 if(ar===null||br===null)return 'not_applicable';
 const aSwing=close(ar,br)||ar<br;
 const bSwing=close(ar,br)||br<ar;
 const aEvents=a.eventCount<=b.eventCount,bEvents=b.eventCount<=a.eventCount;
 if(aSwing&&aEvents&&(ar<br&&!close(ar,br)||a.eventCount<b.eventCount))return 'A';
 if(bSwing&&bEvents&&(br<ar&&!close(ar,br)||b.eventCount<a.eventCount))return 'B';
 return close(ar,br)&&a.eventCount===b.eventCount?'tie':'tradeoff';
}
function compare(planA,planB){
 const A=summarize(planA),B=summarize(planB),reasons=[];
 if(!A.weeks||!B.weeks)reasons.push('no_modeled_duration');
 if(A.weeks!==B.weeks)reasons.push('modeled_duration_differs');
 const idsA=A.compounds.map(item=>item.id).sort();
 const idsB=B.compounds.map(item=>item.id).sort();
 if(JSON.stringify(idsA)!==JSON.stringify(idsB))reasons.push('compound_id_set_differs');
 const byB=new Map(B.compounds.map(item=>[item.id,item]));
 for(const item of A.compounds){
  const other=byB.get(item.id);
  if(!other)continue;
  if(item.name!==other.name||item.halfLifeDays!==other.halfLifeDays||item.tmaxDays!==other.tmaxDays)
   reasons.push(`compound_definition_differs:${item.id}`);
  if(!close(item.totalEnteredMg,other.totalEnteredMg))reasons.push(`cumulative_input_differs:${item.id}`);
  if(item.weeklyMg.length!==other.weeklyMg.length)continue;
  const firstDifference=item.weeklyMg.findIndex((amount,index)=>!close(amount,other.weeklyMg[index]));
  if(firstDifference!==-1)reasons.push(`weekly_input_differs:${item.id}:week${firstDifference+1}`);
 }
 if(reasons.length)return {version:VERSION,comparable:false,reasons,comparison:null,
  A,B,clinicalWinner:'unknown',clinicalResponse:'unknown',clinicalRisk:'unknown',pct:'unknown'};
 const comparison=A.compounds.map(item=>{
  const other=byB.get(item.id),a=item.activeWindow,b=other.activeWindow;
  return {id:item.id,name:item.name,eventCountA:item.eventCount,eventCountB:other.eventCount,
   eventCountDeltaBminusA:other.eventCount-item.eventCount,
   lastWeekRangeFractionA:a.lastWeekRangeFraction,lastWeekRangeFractionB:b.lastWeekRangeFraction,
   lastWeekRangeFractionDeltaBminusA:a.lastWeekRangeFraction===null?null:b.lastWeekRangeFraction-a.lastWeekRangeFraction,
   sampledAucA:a.sampledAuc,sampledAucB:b.sampledAuc,
   proxyDominance:proxyDominance(item,other)};
 });
 return {version:VERSION,comparable:true,reasons:[],comparison,
  A,B,calendarStartAlignment:'relative_D0_only',
  clinicalWinner:'unknown',clinicalResponse:'unknown',clinicalRisk:'unknown',pct:'unknown'};
}

globalThis.LuaObjectiveMetrics=Object.freeze({summarize,compare,version:VERSION});
})();
