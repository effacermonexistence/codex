(()=>{
'use strict';
const $=id=>document.getElementById(id);
const metrics=globalThis.LuaObjectiveMetrics,plans=globalThis.LuaPlanTimeline;
let current=null,pinned=null,buildNumber=0,pinnedBuildNumber=0;
const status=$('objectiveStatus'),result=$('objectiveResult'),eligibility=$('objectiveEligibility');
const pin=$('objectivePinA'),compare=$('objectiveCompare'),clear=$('objectiveClear');

function controls(message){
 pin.disabled=!current;
 compare.disabled=!(pinned&&current&&buildNumber>pinnedBuildNumber);
 clear.disabled=!pinned;
 status.textContent=message;
}
function hideResult(){result.hidden=true;$('objectiveMetrics').hidden=true;$('objectiveReasons').replaceChildren();$('objectiveReasons').hidden=true;$('objectiveError').hidden=true}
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
  hideResult();
  controls(pinned?'새로 그린 계획을 B로 사용할 수 있어. 비교 버튼을 눌러줘.':'현재 그린 계획을 A로 고정할 수 있어.');
 }catch(error){current=null;hideResult();showError(error);controls('계획 결과를 읽지 못해 비교를 보류했어.')}
});
document.addEventListener('lualab:phase-invalidated',()=>{
 current=null;hideResult();
 controls(pinned?'A는 고정돼 있어. 변경한 계획을 다시 그리면 B로 비교할 수 있어.':'변경한 계획을 다시 그려야 A로 고정할 수 있어.');
});
for(const id of ['phaseCompoundForm','phaseWindowForm'])$(id).addEventListener('input',()=>{
 if(!current)return;
 current=null;hideResult();controls(pinned?'입력 중인 행을 추가한 뒤 다시 그려야 B로 비교할 수 있어.':'입력 중인 행을 추가한 뒤 다시 그려야 A로 고정할 수 있어.');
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
