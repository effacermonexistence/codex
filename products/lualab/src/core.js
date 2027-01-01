(()=>{
'use strict';
const day=d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
const key=r=>JSON.stringify([r.name,r.unit]);
const stamp=r=>Date.parse(r.date+'T'+(r.time||'00:00')+':00Z');
function groups(rows){
 const out=new Map();
 for(const row of [...rows].sort((a,b)=>stamp(a)-stamp(b))){
   const id=key(row);
   if(!out.has(id))out.set(id,[]);
   out.get(id).push(row);
 }
 return out;
}
function range(r){
 if(r.low!=null&&r.value<r.low)return ['warn','하한 미만'];
 if(r.high!=null&&r.value>r.high)return ['warn','상한 초과'];
 if(r.low==null&&r.high==null)return ['none','범위 미입력'];
 if(r.low==null)return ['','상한 이하'];
 if(r.high==null)return ['','하한 이상'];
 return ['','참고 범위 내'];
}
function history(rows,days){
 if(!rows.length)return [];
 const start=stamp(rows.at(-1))-days*86400000;
 return rows.map((r,i)=>{
   const vals=rows.slice(i-3,i).map(row=>row.value).sort((a,b)=>a-b);
   return {r,x:stamp(r),y:r.value,baseline:vals.length===3?vals[1]:null};
 }).filter(p=>!days||p.x>=start);
}
// Fixed synthetic samples, no clinical inputs, drug parameters, or time units.
function experiment(half,noise){
 if(!Number.isFinite(half)||!Number.isFinite(noise)||half<0.5||half>5||noise<0||noise>8)throw Error('가상 실험 범위를 확인해 주세요.');
 const signal=(x,h)=>100*2**(-x/h);
 const observations=[0,-.47,.9,-.58,.78,-.82,-.59,.29,-.49].map((n,x)=>({x,y:signal(x,2)+noise*n}));
 const error=h=>Math.sqrt(observations.reduce((s,p)=>s+(signal(p.x,h)-p.y)**2,0)/observations.length);
 let best=half;
 for(let i=50;i<=500;i++){if(error(i/100)<error(best))best=i/100}
 const curve=h=>Array.from({length:161},(_,i)=>({x:i/20,y:signal(i/20,h)}));
 return {observations,best,prior:curve(half),fitted:curve(best),before:error(half),after:error(best)};
}
function compare(rows,from,to){
 if(!from||!to||from>=to)throw Error('기준일보다 나중인 비교일을 선택해 줘.');
 const result=[];
 for(const list of groups(rows).values()){
   const a=list.filter(r=>r.date===from), b=list.filter(r=>r.date===to);
   if(a.length||b.length)result.push({name:list[0].name,unit:list[0].unit,a,b,delta:a.length===1&&b.length===1?b[0].value-a[0].value:null});
 }
 return result;
}
globalThis.LuaCore={day,key,stamp,groups,range,history,experiment,compare};
})();
