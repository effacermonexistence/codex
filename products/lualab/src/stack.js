(()=>{
'use strict';

// This is a shape-only, one-compartment first-order absorption model. It does
// not estimate blood concentrations: bioavailability, clearance, individual
// variation, metabolites, and clinical effects are absent. A single 100 mg
// event is defined to peak at index 1 for every input compound. That arbitrary
// normalization makes profiles drawable; it does not make compounds equivalent.
const REFERENCE_MG=100;
const LN2=Math.LN2;
const day=x=>Number(x.toFixed(12));

function bounded(value,label,min,max){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max){
  throw new RangeError(`${label} must be a finite number from ${min} to ${max}.`);
 }
 return value;
}

function inputCompound(raw){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))throw new TypeError('Each compound must be an object.');
 if(typeof raw.id!=='string'||!/^[A-Za-z0-9_-]{1,40}$/.test(raw.id))throw new TypeError('Compound id must be a short identifier.');
 if(typeof raw.name!=='string'||!raw.name.trim()||raw.name.length>80)throw new TypeError('Compound name is required.');
 // These broad bounds protect arithmetic and chart size, not health or dose safety.
 const concentrationMgMl=bounded(raw.concentrationMgMl,'concentrationMgMl',1e-6,1e6);
 const volumeMlWeek=bounded(raw.volumeMlWeek,'volumeMlWeek',1e-6,1e6);
 const dosesPerWeek=bounded(raw.dosesPerWeek,'dosesPerWeek',1,28);
 if(!Number.isInteger(dosesPerWeek))throw new RangeError('dosesPerWeek must be an integer.');
 const halfLifeDays=bounded(raw.halfLifeDays,'halfLifeDays',0.2,120);
 const tmaxDays=bounded(raw.tmaxDays,'tmaxDays',0.2,30);
 // Keep the peak within a bounded plotting window.
 if(tmaxDays>4*halfLifeDays)throw new RangeError('tmaxDays must fit within the displayed four-half-life tail.');
 return {id:raw.id,name:raw.name.trim(),concentrationMgMl,volumeMlWeek,dosesPerWeek,halfLifeDays,tmaxDays};
}

// For elimination rate ke and absorption rate ka, the Bateman peak occurs at
// ln(ka/ke)/(ka-ke). Solve this monotone equation in log(ka/ke) to avoid a
// guessed absorption half-life or a discontinuity near ka = ke.
function absorptionRate(ke,tmax){
 let low=-600,high=600;
 for(let i=0;i<90;i++){
  const logRatio=(low+high)/2;
  const peakDay=logRatio===0?1/ke:logRatio/(ke*Math.expm1(logRatio));
  if(peakDay>tmax)low=logRatio;
  else high=logRatio;
 }
 return ke*Math.exp((low+high)/2);
}

function peakNormalizedShape(age,ke,ka,tmax){
 if(age<=0)return 0;
 const slow=Math.min(ke,ka),difference=Math.abs(ke-ka);
 if(difference===0)return (age/tmax)*Math.exp(-ke*(age-tmax));
 // Factoring out the slower exponential avoids subtraction of near-equal
 // exponentials and stays finite for long simulated tails.
 return Math.exp(-slow*(age-tmax))*(-Math.expm1(-difference*age))/(-Math.expm1(-difference*tmax));
}

function extrema(points,start,end){
 let peak=null,trough=null;
 for(const point of points){
  if(point.day<start||point.day>end)continue;
  if(!peak||point.level>peak.level)peak={day:point.day,level:point.level};
  if(!trough||point.level<trough.level)trough={day:point.day,level:point.level};
 }
 return {peak,trough};
}

function simulate(input){
 if(!input||typeof input!=='object'||Array.isArray(input))throw new TypeError('Simulation input must be an object.');
 const weeks=bounded(input.weeks,'weeks',4,24);
 if(!Number.isInteger(weeks))throw new RangeError('weeks must be an integer.');
 if(!Array.isArray(input.compounds)||input.compounds.length!==2)throw new RangeError('Exactly two compounds are required.');
 const compounds=input.compounds.map(inputCompound);
 if(compounds[0].id===compounds[1].id)throw new RangeError('Compound ids must be distinct.');

 let maxDay=7*weeks;
 const prepared=compounds.map(compound=>{
  const weeklyMg=compound.concentrationMgMl*compound.volumeMlWeek;
  const mg=weeklyMg/compound.dosesPerWeek;
  const interval=7/compound.dosesPerWeek;
  const count=weeks*compound.dosesPerWeek;
  const events=Array.from({length:count},(_,i)=>({day:day(i*interval),mg}));
  // Show four modeled half-lives after the final isolated-event peak.
  maxDay=Math.max(maxDay,events.at(-1).day+compound.tmaxDays+4*compound.halfLifeDays);
  const ke=LN2/compound.halfLifeDays;
  return {...compound,weeklyMg,events,ke,ka:absorptionRate(ke,compound.tmaxDays)};
 });
 maxDay=day(maxDay);

 // Include a regular grid, every exact event, every visible isolated-event
 // peak, both final-week boundaries, and the exact tail endpoint. The combined
 // profile's extrema are sampled estimates because summed peaks can shift.
 const sampleDays=Math.min(0.25,...prepared.map(c=>Math.min(c.halfLifeDays,c.tmaxDays)/4));
 const times=new Set([0,day(7*(weeks-1)),7*weeks,maxDay]);
 for(let i=0;i<=Math.floor(maxDay/sampleDays);i++)times.add(day(i*sampleDays));
 for(const compound of prepared)for(const event of compound.events){
  times.add(event.day);
  const peakDay=day(event.day+compound.tmaxDays);
  if(peakDay<=maxDay)times.add(peakDay);
 }
 const days=[...times].sort((a,b)=>a-b);
 let maxLevel=0;
 const series=prepared.map(compound=>{
  const points=days.map(at=>{
   let level=0;
   for(const event of compound.events){
    if(event.day>=at)break;
    level+=(event.mg/REFERENCE_MG)*peakNormalizedShape(at-event.day,compound.ke,compound.ka,compound.tmaxDays);
   }
   if(level>maxLevel)maxLevel=level;
   return {day:at,level};
  });
  const {peak,trough}=extrema(points,day(7*(weeks-1)),7*weeks);
  return {id:compound.id,name:compound.name,points,events:compound.events,
   summary:{peak,trough,weeklyMg:compound.weeklyMg}};
 });
 return {series,weeks,maxDay,maxLevel};
}

globalThis.LuaStack=Object.freeze({simulate,version:'relative-bateman-v1'});
})();
