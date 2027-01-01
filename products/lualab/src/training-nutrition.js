(()=>{
'use strict';
const goalNames={gain:'체중 증가',maintain:'유지',cut:'체지방 감량'};
const templates={
 A:['스쿼트 또는 레그프레스','수평 밀기: 벤치프레스 또는 푸시업','수평 당기기: 로우','힙 힌지: 루마니안 데드리프트','코어: 플랭크'],
 B:['런지 또는 스텝업','수직 밀기: 숄더프레스','수직 당기기: 풀다운 또는 턱걸이','힙 익스텐션: 힙브리지','코어: 데드버그'],
 '상체 A':['벤치프레스 또는 푸시업','로우','숄더프레스','풀다운'],
 '하체 A':['스쿼트 또는 레그프레스','루마니안 데드리프트','카프레이즈','플랭크'],
 '상체 B':['인클라인 프레스','턱걸이 또는 풀다운','덤벨 숄더프레스','시티드 로우'],
 '하체 B':['런지 또는 스텝업','힙브리지','레그컬','데드버그']
};
function number(value,label,min,max,integer=false){
 if(typeof value!=='number'||!Number.isFinite(value)||value<min||value>max||(integer&&!Number.isInteger(value)))
  throw new RangeError(`${label}: ${min}–${max} 범위의 ${integer?'정수':'수'}를 입력해 줘.`);
 return value;
}
function clean(raw){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))throw new TypeError('운동·식단 입력을 확인해 줘.');
 if(!Object.hasOwn(goalNames,raw.goal))throw new TypeError('목표를 선택해 줘.');
 if(!['returning','regular'].includes(raw.level))throw new TypeError('운동 경험을 선택해 줘.');
 const weightKg=number(raw.weightKg,'체중',20,400);
 const sessionsPerWeek=number(raw.sessionsPerWeek,'주당 운동일',2,4,true);
 const weeks=number(raw.weeks,'기간',4,24,true);
 const maintenanceKcal=raw.maintenanceKcal===null?null:number(raw.maintenanceKcal,'관측한 유지 섭취량',1200,6000,true);
 return {goal:raw.goal,level:raw.level,weightKg,sessionsPerWeek,weeks,maintenanceKcal};
}
function schedule(days,week){
 if(days===2)return [{day:'월',name:'전신 A',key:'A'},{day:'목',name:'전신 B',key:'B'}];
 if(days===3){
  const keys=week%2?['A','B','A']:['B','A','B'];
  return keys.map((key,index)=>({day:['월','수','금'][index],name:'전신 '+key,key}));
 }
 return [{day:'월',name:'상체 A',key:'상체 A'},{day:'화',name:'하체 A',key:'하체 A'},
  {day:'목',name:'상체 B',key:'상체 B'},{day:'금',name:'하체 B',key:'하체 B'}];
}
function build(raw){
 const input=clean(raw);
 const proteinMin=Math.round(input.weightKg*1.4),proteinMax=Math.round(input.weightKg*2);
 // The offset is a transparent starting heuristic, not a physiological forecast.
 const offsetKcal={gain:300,maintain:0,cut:-300}[input.goal];
 const targetKcal=input.maintenanceKcal===null?null:input.maintenanceKcal+offsetKcal;
 if(targetKcal!==null&&targetKcal<1200)throw new RangeError('계산된 섭취량이 1200 kcal 미만이야. 입력을 다시 확인해 줘.');
 const sets=input.level==='returning'?2:3;
 const weeks=Array.from({length:input.weeks},(_,index)=>({week:index+1,sessions:schedule(input.sessionsPerWeek,index+1)}));
 return {input,goalName:goalNames[input.goal],proteinMin,proteinMax,offsetKcal,targetKcal,sets,
  weeks,templates};
}
globalThis.LuaTrainingNutrition=Object.freeze({build,clean,templates});
})();
