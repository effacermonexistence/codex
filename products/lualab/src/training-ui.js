(()=>{
'use strict';
const $=id=>document.getElementById(id),T=globalThis.LuaTrainingNutrition;
const form=$('tnForm');let linked=null,last=null;
const esc=value=>String(value).replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const field=name=>form.elements.namedItem(name);
function input(){
 const maintenance=field('maintenanceKcal').value.trim();
 return {goal:field('goal').value,level:field('level').value,weightKg:Number(field('weightKg').value),
  sessionsPerWeek:Number(field('sessionsPerWeek').value),weeks:Number(field('weeks').value),
  maintenanceKcal:maintenance===''?null:Number(maintenance)};
}
function stageNames(week){
 if(!linked)return '—';
 const names=new Map(linked.compounds.map(item=>[item.id,item.name]));
 const active=linked.phases.filter(item=>item.startWeek<=week&&week<=item.endWeek)
  .map(item=>names.get(item.compoundId)||item.compoundId);
 return active.length?active.join(' · '):'입력 단계 없음';
}
function weekDate(week){
 if(!linked?.startDate)return '';
 const date=new Date(Date.parse(linked.startDate+'T00:00:00Z')+(week-1)*7*86400000);
 return date.toISOString().slice(0,10);
}
function render(result){
 last=result;$('tnOutput').hidden=false;$('tnError').hidden=true;
 $('tnTrainingSummary').textContent=`매주 ${result.input.sessionsPerWeek}일 · 운동별 ${result.sets}세트부터 시작 · 같은 동작의 무게와 반복 수를 기록해 점진적으로 조정해.`;
 const first=result.weeks[0].sessions;
 $('tnWorkouts').innerHTML=first.map(item=>`<div class="tnWorkout"><b>${esc(item.day)} · ${esc(item.name)}</b><p>${result.templates[item.key].map(esc).join(' · ')}</p></div>`).join('');
 const kcal=result.targetKcal===null?'유지 섭취량 미입력 · 열량 목표 보류':`${result.targetKcal.toLocaleString('ko-KR')} kcal/일 (입력한 유지량 ${result.input.maintenanceKcal.toLocaleString('ko-KR')} ${result.offsetKcal>=0?'+':''}${result.offsetKcal})`;
 $('tnNutrition').innerHTML=`<strong>${esc(result.goalName)}</strong><p>단백질 시작 범위 ${result.proteinMin}–${result.proteinMax} g/일 (체중 × 1.4–2.0 g)</p><p>${esc(kcal)}</p><p>운동일과 쉬는 날 모두 같은 기준에서 시작하고, 2주 이상의 체중·훈련 기록으로 실제 반응을 확인해.</p>`;
 $('tnWeekRows').innerHTML=result.weeks.map(item=>{
  const workouts=item.sessions.map(session=>session.day+' '+session.name).join(' · ');
  const date=weekDate(item.week),dateText=date?'<br><small>'+esc(date)+' 시작</small>':'';
  return `<tr><th scope="row">${item.week}${dateText}</th><td>${esc(workouts)}</td><td>${esc(kcal)}<br>단백질 ${result.proteinMin}–${result.proteinMax} g/일</td><td>${esc(stageNames(item.week))}</td></tr>`;
 }).join('');
}
form.addEventListener('submit',event=>{
 event.preventDefault();if(!form.reportValidity())return;
 try{render(T.build(input()))}catch(error){$('tnError').textContent=error.message;$('tnError').hidden=false;$('tnOutput').hidden=true}
});
form.addEventListener('input',()=>{$('tnOutput').hidden=true;last=null});
document.addEventListener('lualab:phase-built',event=>{
 linked=event.detail?.plan||null;
 if(linked?.phases.length){
  field('weeks').value=String(Math.max(4,...linked.phases.map(item=>item.endWeek)));
  $('tnLinkStatus').textContent=`입력 약물 단계 ${linked.phases.length}개 연결됨 · ${field('weeks').value}주. 운동·식단 계산에는 약물량을 사용하지 않아.`;
 }else $('tnLinkStatus').textContent='입력된 약물 단계가 없어. 운동·식단 계획은 따로 만들 수 있어.';
 if(last){$('tnOutput').hidden=true;last=null}
});
document.addEventListener('lualab:phase-invalidated',()=>{
 linked=null;$('tnLinkStatus').textContent='약물 단계 입력이 바뀌어 연결을 해제했어. 다시 단계 그래프를 만들면 주차가 연결돼.';
 if(last)render(last);
});
})();
