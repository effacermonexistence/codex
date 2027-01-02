(()=>{
'use strict';

// Independent implementation of a mathematical convention seen in Bench's
// MIT-licensed pct.ts: five-ish half-lives leave about 3% of a single peak.
// Here it is only a marker based on user-entered assumptions, never a PCT date.
const P=globalThis.LuaPlanTimeline;
const FRACTION=0.03,VERSION='lualab-model-tail-v1';
const round=value=>Number(value.toFixed(2));
function estimate(source){
 if(!P?.build)throw new Error('LuaPlanTimeline must load first.');
 const model=P.build(source);
 const byId=new Map(model.input.compounds.map(item=>[item.id,item]));
 const markers=model.series.map(series=>{
  const definition=byId.get(series.id),last=series.events.at(-1);
  const lastEventDay=last.day;
  const modelMarkerDay=round(lastEventDay+definition.tmaxDays+definition.halfLifeDays*Math.log2(1/FRACTION));
  return {id:series.id,name:series.name,lastEventDay,enteredHalfLifeDays:definition.halfLifeDays,
   enteredTmaxDays:definition.tmaxDays,modelMarkerDay,
   interpretation:'single_peak_exponential_tail_convention_only'};
 });
 return {version:VERSION,status:markers.length?'computed':'not_computed',fraction:FRACTION,
  assumptionSource:'user_entered_unverified',markers,
  combinedClinicalClearance:null,pctStartDate:null,recoveryPrediction:null};
}
globalThis.LuaModelTail=Object.freeze({estimate,version:VERSION});
})();
