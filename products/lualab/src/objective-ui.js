(()=>{
'use strict';
const $=id=>document.getElementById(id);
const metrics=globalThis.LuaObjectiveMetrics,plans=globalThis.LuaPlanTimeline,search=globalThis.LuaObjectiveSearch,tail=globalThis.LuaModelTail;
let current=null,pinned=null,buildNumber=0,pinnedBuildNumber=0;
const status=$('objectiveStatus'),result=$('objectiveResult'),eligibility=$('objectiveEligibility');
const pin=$('objectivePinA'),compare=$('objectiveCompare'),clear=$('objectiveClear');
const auto=$('objectiveAutoRun'),autoStatus=$('objectiveAutoStatus'),autoResult=$('objectiveAutoResult');
const tailButton=$('objectiveTailRun'),tailStatus=$('objectiveTailStatus'),tailResult=$('objectiveTailResult');

function controls(message){
 pin.disabled=!current;
 compare.disabled=!(pinned&&current&&buildNumber>pinnedBuildNumber);
 clear.disabled=!pinned;
 auto.disabled=!current;
 tailButton.disabled=!current;
 status.textContent=message;
}
function hideResult(){result.hidden=true;$('objectiveMetrics').hidden=true;$('objectiveReasons').replaceChildren();$('objectiveReasons').hidden=true;$('objectiveError').hidden=true}
function hideAuto(){autoResult.hidden=true;$('objectiveAutoRows').replaceChildren()}
function hideTail(){tailResult.hidden=true;$('objectiveTailRows').replaceChildren()}
function showError(error){$('objectiveError').textContent=error?.message||String(error);$('objectiveError').hidden=false}
function nameOf(report,id){
 return report.A.compounds.find(item=>item.id===id)?.name||report.B.compounds.find(item=>item.id===id)?.name||id;
}
function reasonLabel(code,report){
 if(code==='no_modeled_duration')return 'A 또는 B에 계산할 단계가 없어.';
 if(code==='modeled_duration_differs')return '입력 기간이 달라.';
 if(code==='compound_id_set_differs')return '성분 구성이 달라.';
 let match=code.match(/^compound_definition_differs:(.+)$/);
 if(match)return `${nameOf(report,match[1])}: 이름 또는 모델 반감기·최고점 가정이 달라.`;
 match=code.match(/^cumulative_input_differs:(.+)$/);
 if(match)return `${nameOf(report,match[1])}: 전체 입력량이 달라.`;
 match=code.match(/^weekly_input_differs:(.+):week([1-9][0-9]*)$/);
 if(match)return `${nameOf(report,match[1])}: ${match[2]}주차 입력량이 달라.`;
 return `비교 조건 불일치: ${code}`;
}
const percent=value=>Number.isFinite(value)?(100*value).toLocaleString('ko-KR',{maximumFractionDigits:2})+'%':'계산 안 됨';
const dominance={A:'A의 두 기술 지표가 같거나 낮음',B:'B의 두 기술 지표가 같거나 낮음',tie:'두 지표가 같음',tradeoff:'변동과 사건 수가 엇갈림',not_applicable:'변동 지표 계산 안 됨'};
function cell(row,value){const node=document.createElement('td');node.textContent=String(value);row.append(node)}
function renderAuto(report){
 hideAuto();
 if(report.status!=='computed'){
  autoStatus.textContent=report.reason==='phase_limit'?'단계가 4개를 넘어서 탐색을 계산하지 않았어.':report.reason==='event_limit'?'기존 가상 사건이 600건을 넘어 계산하지 않았어.':'먼저 단계를 추가하고 그려줘.';
  return;
 }
 const phases=new Map(current.phases.map(phase=>[phase.id,phase]));
 const names=new Map(current.compounds.map(compound=>[compound.id,compound.name]));
 for(const candidate of report.candidates){
  const row=document.createElement('tr'),change=candidate.change;
  const phase=change?phases.get(change.phaseId):null;
  cell(row,change?`${names.get(change.compoundId)} ${phase.startWeek}–${phase.endWeek}주: 주 ${change.fromEventsPerWeek}→${change.toEventsPerWeek}회`:'현재 입력');
  cell(row,candidate.scores.eventCount);
  cell(row,Object.entries(candidate.scores.swingByCompound).map(([id,value])=>`${names.get(id)||id} ${percent(value)}`).join(' · '));
  cell(row,candidate.onTechnicalFrontier?'경계에 있음':'다른 후보가 두 기술 지표에서 우위');
  $('objectiveAutoRows').append(row);
 }
 $('objectiveAutoNotice').textContent=`${report.examined}개 후보 계산${report.skippedCandidates?` · 계산 상한으로 ${report.skippedCandidates}개 생략`:''}. 한 번에 단계 하나의 횟수만 바꿨고 성분·주당 입력량·기간은 고정했어. 임상 결과 모델과 PCT 추천은 제공되지 않아.`;
 autoResult.hidden=false;
 autoStatus.textContent='수학적 후보 탐색 결과를 표시했어.';
}
function renderTail(report){
 hideTail();
 if(report.status!=='computed'){tailStatus.textContent='계산할 사건이 없어.';return}
 for(const marker of report.markers){
  const row=document.createElement('tr');
  cell(row,marker.name);cell(row,`D${marker.lastEventDay}`);
  cell(row,`${marker.enteredHalfLifeDays}일`);cell(row,`D${marker.modelMarkerDay}`);
  $('objectiveTailRows').append(row);
 }
 tailResult.hidden=false;
 tailStatus.textContent='입력 가정으로 만든 잔류 표식이야. PCT 시작일이나 실제 회복일은 계산되지 않았어.';
}
function renderComparison(report){
 hideResult();result.hidden=false;
 if(!report.comparable){
  eligibility.textContent='비교 자격 없음. 아래 조건을 먼저 맞춰야 기술 지표를 비교할 수 있어.';
  const list=$('objectiveReasons');
  for(const code of report.reasons){const item=document.createElement('li');item.textContent=reasonLabel(code,report);list.append(item)}
  list.hidden=false;
  controls('A와 B의 비교 조건이 달라서 순위를 만들지 않았어.');
  return;
 }
 eligibility.textContent='같은 성분·기간·모델 가정·성분별 주당 입력량을 확인했어. 달력 날짜는 비교하지 않고 두 계획의 D0을 맞췄어.';
 const body=$('objectiveRows');body.replaceChildren();
 for(const item of report.comparison){
  const row=document.createElement('tr');
  cell(row,item.name);cell(row,percent(item.lastWeekRangeFractionA));cell(row,percent(item.lastWeekRangeFractionB));
  cell(row,item.eventCountA);cell(row,item.eventCountB);cell(row,dominance[item.proxyDominance]||'판정 없음');
  body.append(row);
 }
 $('objectiveMetrics').hidden=false;
 $('objectiveDominance').textContent='위 관계는 성분별 기술 지표에만 적용돼. 성분들을 합쳐 전체 스택의 승자를 계산하지 않아.';
 controls('A와 B의 기술 지표를 표시했어. 임상적 우열이나 추천 일정은 계산하지 않았어.');
}

document.addEventListener('lualab:phase-built',event=>{
 try{
  current=plans.clean(event.detail?.plan);buildNumber++;
  hideResult();hideAuto();hideTail();autoStatus.textContent='현재 입력으로 후보 탐색을 실행할 수 있어.';tailStatus.textContent='현재 입력으로 모델 잔류 표식을 계산할 수 있어.';
  controls(pinned?'새로 그린 계획을 B로 사용할 수 있어. 비교 버튼을 눌러줘.':'현재 그린 계획을 A로 고정할 수 있어.');
 }catch(error){current=null;hideResult();hideAuto();hideTail();autoStatus.textContent='계획을 읽지 못했어.';tailStatus.textContent='계획을 읽지 못했어.';showError(error);controls('계획 결과를 읽지 못해 비교를 보류했어.')}
});
document.addEventListener('lualab:phase-invalidated',()=>{
 current=null;hideResult();hideAuto();hideTail();autoStatus.textContent='변경한 계획을 다시 그려줘.';tailStatus.textContent='변경한 계획을 다시 그려줘.';
 controls(pinned?'A는 고정돼 있어. 변경한 계획을 다시 그리면 B로 비교할 수 있어.':'변경한 계획을 다시 그려야 A로 고정할 수 있어.');
});
for(const id of ['phaseCompoundForm','phaseWindowForm'])$(id).addEventListener('input',()=>{
 if(!current)return;
 current=null;hideResult();hideAuto();hideTail();autoStatus.textContent='입력 중인 행을 추가한 뒤 다시 그려줘.';tailStatus.textContent='입력 중인 행을 추가한 뒤 다시 그려줘.';controls(pinned?'입력 중인 행을 추가한 뒤 다시 그려야 B로 비교할 수 있어.':'입력 중인 행을 추가한 뒤 다시 그려야 A로 고정할 수 있어.');
});
auto.addEventListener('click',()=>{
 if(!current)return;
 const requested=current;
 auto.disabled=true;autoStatus.textContent='후보를 계산 중이야.';
 // Yield once so the status renders before the bounded synchronous search.
 setTimeout(()=>{
  if(current!==requested)return;
  try{renderAuto(search.search(requested))}catch(error){hideAuto();autoStatus.textContent=`계산 중단: ${error?.message||String(error)}`}
  auto.disabled=!current;
 },0);
});
tailButton.addEventListener('click',()=>{
 if(!current)return;
 try{renderTail(tail.estimate(current))}catch(error){hideTail();tailStatus.textContent=`계산 중단: ${error?.message||String(error)}`}
});
pin.addEventListener('click',()=>{
 if(!current)return;
 pinned=structuredClone(current);pinnedBuildNumber=buildNumber;
 hideResult();controls('A를 고정했어. 위 계획 입력을 바꾸고 새로 그려서 B를 만들어줘.');
});
compare.addEventListener('click',()=>{
 if(!pinned||!current||buildNumber<=pinnedBuildNumber)return;
 try{renderComparison(metrics.compare(pinned,current))}catch(error){hideResult();showError(error);controls('기술 지표 계산을 중단했어. 입력을 확인해 줘.')}
});
clear.addEventListener('click',()=>{
 pinned=null;pinnedBuildNumber=0;hideResult();
 controls(current?'A 고정을 해제했어. 현재 결과를 새 A로 고정할 수 있어.':'A 고정을 해제했어. 위 계획을 다시 그려줘.');
});
controls('위에서 성분과 단계를 입력해 그래프를 먼저 그려줘.');
})();
