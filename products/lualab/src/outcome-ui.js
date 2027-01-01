(()=>{
'use strict';
const $=id=>document.getElementById(id);
const E=globalThis.LuaOutcomeEvidence,P=globalThis.LuaPlanTimeline,R=globalThis.LuaOutcomeRecord;
let currentPlan=null,recordDoc=null;
const assessment=$('outcomeAssessForm'),recordForm=$('outcomeRecordForm');
const reasonLabels={
 identity_unverified:'계획과 상태값이 같은 당사자의 것인지 확인되지 않았어.',
 adjunct_status_unknown:'함께 쓰는 약물 종류가 확인되지 않았어.',
 adjunct_type_unresolved:'다른 보조약의 종류가 특정되지 않았어.',
 plan_has_no_intervention:'그린 계획에 입력된 단계가 없어.',
 goal_horizon_mismatch:'목표 기간과 그린 계획의 기간이 달라.',
 multi_compound_requires_matching_model:'두 성분 이상을 함께 쓰는 입력에는 그 조합 자체를 검증한 결과 모델이 필요해.',
 adjuncts_require_matching_model:'보조약까지 포함한 조합을 검증한 결과 모델이 필요해.',
 no_admitted_model:'현재 앱에 이 계획에 적용할 수 있도록 검증·등록된 개인 결과 모델이 없어.',
 no_applicable_model:'등록된 모델의 연구 대상·조합·기간이 이 입력과 맞지 않아.',
 invalid_registry_entry:'등록 모델의 적용 조건 또는 출처가 유효하지 않아.'
};
const evidenceNeeds={bodyMassChangeKg:'표준화한 반복 체중',leanMassChangeKg:'같은 방법으로 반복 측정한 체성분',strengthChange:'동일 동작과 중량의 반복 기록',harmProbability:'혈압·검사 결과와 임상 평가',recovery:'증상과 호르몬 검사, 필요 시 생식 기능 평가'};
const predictionLabels={bodyMassChangeKg:'체중 변화',leanMassChangeKg:'제지방량 변화',strengthChange:'근력 변화',harmProbability:'위해 확률',recovery:'회복 시점'};
const trimmed=id=>$(id).value.trim();
const optionalNumber=id=>trimmed(id)===''?null:Number(trimmed(id));
function clearError(id){$(id).textContent='';$(id).hidden=true}
function showError(id,error){$(id).textContent=error?.message||String(error);$(id).hidden=false}
function setStatus(value){$('outcomeStatus').textContent=value}
function invalidatePlan(message){
 currentPlan=null;$('outcomeSamePerson').checked=false;$('goalEvidenceCheck').disabled=true;$('outcomeResult').hidden=true;
 setStatus(message);
}
function adjuncts(){
 const mode=$('outcomeAdjunctStatus').value;
 if(mode==='unknown')return {status:'unknown',codes:[]};
 if(mode==='none')return {status:'known',codes:[]};
 const codes=Array.from($('outcomeAdjunctCodes').querySelectorAll('input:checked'),node=>node.value);
 if(!codes.length)throw new TypeError('직접 확인한 보조약 종류를 하나 이상 선택해 줘.');
 return {status:'known',codes};
}
function input(){
 const primary=$('outcomeGoal').value;
 const goal={primary,pace:$('outcomePace').value||'unspecified'};
 if(primary==='body_mass')goal.targetBodyMassKg=optionalNumber('outcomeTarget');
 return {goal,status:{ageYears:optionalNumber('outcomeAge'),sex:$('outcomeSex').value,
  heightCm:optionalNumber('outcomeHeight'),bodyMassKg:optionalNumber('outcomeWeight'),
  trainingStatus:$('outcomeTraining').value,
  identityScope:$('outcomeSamePerson').checked?'self_reported_same_person':'unverified',
  adjuncts:adjuncts()},plan:currentPlan,registry:[]};
}
function render(report){
 const rows=$('outcomeRows');rows.replaceChildren();
 for(const [key,label] of Object.entries(predictionLabels)){
  const row=document.createElement('tr'),name=document.createElement('th'),value=document.createElement('td');
  name.scope='row';name.textContent=label;
  value.textContent=report.predictions[key]?.status==='unknown'?'직접 확인할 자료 · '+evidenceNeeds[key]:'별도 검증 모델 결과 확인 필요';
  row.append(name,value);rows.append(row);
 }
 const reasons=$('outcomeReasons');reasons.replaceChildren();
 for(const code of [...new Set(report.reasons)]){
  const item=document.createElement('li');item.dataset.reason=code;item.textContent=reasonLabels[code]||`적용 조건: ${code}`;reasons.append(item);
 }
 $('outcomeVerdict').textContent='이 입력의 개인 결과 예측: 근거 부족';
 $('outcomeScope').textContent=`현재 그린 ${report.planSummary.weeks}주 · ${report.planSummary.compoundCount}성분 계획에서 체중·제지방량·근력·위해·회복의 개인별 수치는 산출하지 않았어.`;
 const gap=$('outcomeTargetGap');
 if(report.status.identityScope==='self_reported_same_person'&&report.planSummary.targetDifferenceKg!==null){
  gap.hidden=false;gap.textContent=`목표와 현재 체중의 산술 차이: ${Number(report.planSummary.targetDifferenceKg.toFixed(3)).toLocaleString('ko-KR')} kg. 예상 증가량이 아니야.`;
 }else gap.hidden=true;
 $('outcomeResult').hidden=false;
 setStatus('입력한 계획의 결과 모델 적용 조건을 확인했어. 개인별 수치 예측은 하지 않았어.');
}
document.addEventListener('lualab:phase-built',event=>{
 try{$('outcomeSamePerson').checked=false;currentPlan=P.clean(event.detail?.plan);$('goalEvidenceCheck').disabled=false;$('outcomeResult').hidden=true;clearError('outcomeError');
  setStatus('새로 그린 단계 계획을 읽었어. 목표·당사자 정보를 입력하면 적용 조건을 확인할 수 있어.');
 }catch(error){invalidatePlan('단계 계획을 읽지 못했어. 다시 그려줘.');showError('outcomeError',error)}
});
document.addEventListener('lualab:phase-invalidated',()=>invalidatePlan('단계 계획이 바뀌었어. 다시 그린 뒤 확인해 줘.'));
for(const id of ['phaseCompoundForm','phaseWindowForm'])$(id).addEventListener('input',()=>{
 if(currentPlan)invalidatePlan('단계 입력을 수정 중이야. 다시 그린 뒤 확인해 줘.');
});
const G=globalThis.LuaGoalReport;
const links={goal:'outcomeGoal',pace:'outcomePace',use:'goalUse',age:'outcomeAge',sex:'outcomeSex',training:'outcomeTraining',illness:'goalIllness',
 weight:'outcomeWeight',target:'outcomeTarget',height:'outcomeHeight',fat:'goalFat',fatHigh:'goalFatHigh',targetFat:'goalTargetFat',
 fatKind:'goalFatKind',exercise:'goalExercise',reps:'goalReps',prior:'goalPrior'};
const sides=['a','b'];
const fieldId=(side,k)=>'goalPlan_'+side+'_'+k;
for(const side of sides){
 const group=document.createElement('fieldset'),legend=document.createElement('legend');
 legend.textContent=side==='a'?'원안':'수정안';group.append(legend);
 for(const [k,label,choices] of G.fields){
  const item=document.createElement('label'),field=document.createElement(choices?'select':'input');
  field.id=fieldId(side,k);item.htmlFor=field.id;item.textContent=label;
  if(choices)for(const [code,name] of Object.entries(choices))field.add(new Option(name,code));
  else Object.assign(field,{type:'number',min:'1',max:'520',step:'1',placeholder:'주 단위 · 미기재 시 비워 둬'});
  item.append(field);group.append(item);
 }
 $('goalColumns').append(group);
}
let currentMarkup=null,exampleMode=false;
function hideGoal(){
 currentMarkup=null;exampleMode=false;$('goalBody').replaceChildren();$('goalStatus').textContent='';$('goalOutput').hidden=true;
}
function syncInput(){
 const measured=$('goalFatKind').value==='measured';
 $('goalFatHigh').disabled=measured;
 if(measured)$('goalFatHigh').value='';
 if($('outcomeGoal').value!=='body_mass')$('goalMore').open=true;
}
const paceRules={
 unspecified:'선택 안 함 · 체중과 운동 기록을 같은 주 단위로 비교해.',
 conservative:'마일드 · 하루 수치에 맞춰 목표를 바꾸지 않고 여러 주의 추세를 확인해.',
 balanced:'균형 · 체중과 운동 기록을 같은 주 단위로 비교해.',
 fast:'적극 · 측정일을 늘려 변화를 일찍 확인하고 주간 평균으로 비교해.'
};
function showPaceRule(){
 $('outcomePaceRule').textContent=paceRules[$('outcomePace').value]+' 이 선택은 평가서의 추적 방식만 바꿔. 약물 종류·투여량·기간·PCT는 생성하거나 조정하지 않아.';
}
function formGoal(){
 const value=id=>$(id).type==='number'?optionalNumber(id):$(id).value;
 const data=Object.fromEntries(Object.entries(links).map(([k,id])=>[k,value(id)]));
 for(const s of sides)data[s]=Object.fromEntries(G.fields.map(([k])=>[k,value(fieldId(s,k))]));
 return data;
}
function move(id){$(id).scrollIntoView({block:'start'});}
function present(data,example){
 hideGoal();clearError('outcomeError');
 try{
  const report=G.build(data);
  currentMarkup=G.render(report,example);exampleMode=example;
  $('goalBody').innerHTML=currentMarkup;
  $('goalStatus').textContent=(example?'예시만 표시 중이야. 현재 입력은 그대로야. ':'입력된 목표와 선택한 비교 항목을 반영했어. ')+'저장 파일에는 평가 내용이 평문으로 들어가.';
  $('goalEdit').textContent=example?'이 사례를 입력칸으로 복사':'입력 수정';
  $('goalOutput').hidden=false;$('goalOutput').focus({preventScroll:true});move('goalOutput');
 }catch(error){showError('outcomeError',error);move('outcomeError')}
}
$('goalExample').addEventListener('click',()=>present(G.sample(),true));
$('goalCurves').addEventListener('click',()=>move('stackCurves'));
$('goalPhaseJump').addEventListener('click',()=>move('phasePlanner'));
$('goalLog').addEventListener('click',()=>{$('outcomeRecord').open=true;move('outcomeRecord')});
$('goalEdit').addEventListener('click',()=>{
 if(exampleMode){
  if(Array.from(assessment.elements).some(n=>n.type==='number'&&n.value!==''||n.tagName==='SELECT'&&n.selectedIndex>0||n.checked)
   &&!confirm('기존 평가서 입력을 사례의 값으로 바꿀까? 별도 관측 기록과 그래프는 유지돼.'))return;
  assessment.reset();
  const data=G.sample();
  for(const [k,id] of Object.entries(links))$(id).value=data[k]??'';
  for(const s of sides)for(const [k] of G.fields)$(fieldId(s,k)).value=data[s][k]??'unknown';
  $('goalMore').open=true;$('goalPlans').open=true;$('goalEvidence').open=false;
  $('outcomeAdjunctCodes').hidden=true;$('outcomeResult').hidden=true;
  syncInput();hideGoal();
 }
 move('outcomePlanner');
});
$('goalClear').addEventListener('click',()=>{
 assessment.reset();syncInput();hideGoal();clearError('outcomeError');
 $('outcomeResult').hidden=true;$('outcomeAdjunctCodes').hidden=true;
 for(const id of ['goalMore','goalPlans','goalEvidence'])$(id).open=false;
 move('outcomePlanner');
});
$('goalSave').addEventListener('click',()=>{
 if(!currentMarkup)return;
 const html=G.standalone(currentMarkup,$('goalReportStyle').textContent);
 const url=URL.createObjectURL(new Blob([html],{type:'text/html;charset=UTF-8'}));
 const a=document.createElement('a');a.href=url;a.download=exampleMode?'LuaLab-example.html':'LuaLab-report.html';
 document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
 $('goalStatus').textContent='HTML 저장을 요청했어. 개인 정보가 담길 수 있으니 저장 위치를 확인해 줘.';
});
$('goalFatKind').addEventListener('change',syncInput);
$('outcomeGoal').addEventListener('change',syncInput);
$('outcomePace').addEventListener('change',showPaceRule);
$('outcomeAdjunctStatus').addEventListener('change',()=>{
 $('outcomeAdjunctCodes').hidden=$('outcomeAdjunctStatus').value!=='listed';
 if($('outcomeAdjunctCodes').hidden)for(const input of $('outcomeAdjunctCodes').querySelectorAll('input'))input.checked=false;
 $('outcomeResult').hidden=true;
});
function invalidateReport(event){
 $('outcomeResult').hidden=true;clearError('outcomeError');
 if(!$('goalEvidence').contains(event.target))hideGoal();
}
assessment.addEventListener('input',invalidateReport);
assessment.addEventListener('change',invalidateReport);
assessment.addEventListener('submit',event=>{
 event.preventDefault();if(assessment.reportValidity())present(formGoal(),false);
});
$('goalEvidenceCheck').addEventListener('click',()=>{
 if(!currentPlan)return;
 clearError('outcomeError');
 try{render(E.assess(input()))}catch(error){$('outcomeResult').hidden=true;showError('outcomeError',error);setStatus('입력과 보조약 정보를 확인해 줘.')}
});
syncInput();
showPaceRule();
function trend(){
 const node=$('goalTrend'),result=G.weeks(recordDoc);
 node.hidden=!result;node.textContent='';
 if(!result)return;
 const line=w=>w.from+' ~ '+w.to+' ('+w.days+'일 측정) '+(w.mean===null?'기록 부족':w.mean.toFixed(2)+' kg');
 const change=result.diff===null?'각 구간에 3일 이상 기록하면 차이를 표시해.':'두 평균 차이 '+(result.diff>0?'+':'')+result.diff.toFixed(2)+' kg.';
 node.textContent='마지막 체중 기록 기준 · '+line(result.prev)+' → '+line(result.recent)+' · '+change+' 같은 날 여러 값은 먼저 평균을 냈어. 3일은 앱의 표시 기준이야.';
}

function recordStatus(message){$('outcomeRecordStatus').textContent=message;
 $('outcomeRecordExport').disabled=!recordDoc;$('outcomeRecordClear').disabled=!recordDoc;
}
function recordList(){
 trend();
 const list=$('outcomeRecordList');list.replaceChildren();
 if(!recordDoc)return;
 for(const observation of recordDoc.observations){
  const item=document.createElement('li');
  const parts=[observation.date];
  if(observation.weightKg!==null)parts.push(`체중 ${observation.weightKg} kg`);
  if(observation.bodyFatPct!==null)parts.push(`체지방률 ${observation.bodyFatPct}%`);
  if(observation.bloodPressure)parts.push(`혈압 ${observation.bloodPressure.systolicMmHg}/${observation.bloodPressure.diastolicMmHg} mmHg`);
  for(const x of observation.strength)parts.push(x.exercise+' '+x.loadKg+' kg × '+x.reps+'회');
  for(const x of observation.symptoms)parts.push(x.name+' '+x.severity+'/10');
  for(const x of observation.labs)parts.push(x.name+' '+x.value+' '+x.unit);
  item.textContent=parts.join(' · ');list.append(item);
 }
}
function pair(ids,label){
 const values=ids.map(trimmed);
 if(values.every(value=>value===''))return null;
 if(values.some(value=>value===''))throw new TypeError(`${label}은 관련 칸을 모두 입력하거나 모두 비워 줘.`);
 return values;
}
function observation(){
 const bp=pair(['outcomeRecordSys','outcomeRecordDia'],'혈압');
 const strength=pair(['outcomeRecordExercise','outcomeRecordLoad','outcomeRecordReps'],'근력');
 const symptom=pair(['outcomeRecordSymptom','outcomeRecordSeverity'],'증상');
 const lab=pair(['outcomeRecordLab','outcomeRecordUnit','outcomeRecordValue'],'검사');
 return {id:'r'+Date.now().toString(36)+'_'+Math.random().toString(36).slice(2,10),
  date:$('outcomeRecordDate').value,weightKg:optionalNumber('outcomeRecordWeight'),
  bodyFatPct:optionalNumber('outcomeRecordFat'),
  bloodPressure:bp?{systolicMmHg:Number(bp[0]),diastolicMmHg:Number(bp[1])}:null,
  strength:strength?[{exercise:strength[0],loadKg:Number(strength[1]),reps:Number(strength[2])}]:[],
  symptoms:symptom?[{name:symptom[0],severity:Number(symptom[1])}]:[],
  labs:lab?[{name:lab[0],unit:lab[1],value:Number(lab[2]),low:null,high:null}]:[]};
}
recordForm.addEventListener('submit',event=>{
 event.preventDefault();if(!recordForm.reportValidity())return;
 try{
  const localId=trimmed('outcomeRecordId'),attestedSamePerson=$('outcomeRecordSamePerson').checked;
  if(recordDoc&&recordDoc.subject.localId!==localId)throw new TypeError('다른 로컬 ID의 관측값은 같은 파일에 추가할 수 없어. 현재 파일을 저장한 뒤 이 화면 기록을 지워 줘.');
  const next={version:1,subject:{localId,attestedSamePerson},
   observations:[...(recordDoc?.observations||[]),observation()]};
  recordDoc=R.clean(next);recordList();clearError('outcomeRecordError');
  recordStatus(`${recordDoc.observations.length}건을 이 화면 메모리에 기록했어. 기존 검사 기록이나 계획에는 연결하지 않았어.`);
  for(const id of ['outcomeRecordDate','outcomeRecordWeight','outcomeRecordFat','outcomeRecordSys','outcomeRecordDia','outcomeRecordExercise','outcomeRecordLoad','outcomeRecordReps','outcomeRecordSymptom','outcomeRecordSeverity','outcomeRecordLab','outcomeRecordUnit','outcomeRecordValue'])$(id).value='';
 }catch(error){showError('outcomeRecordError',error)}
});
$('outcomeRecordExport').addEventListener('click',()=>{
 if(!recordDoc)return;
 try{
  const url=URL.createObjectURL(new Blob([R.json(recordDoc)],{type:'application/json'}));
  const link=document.createElement('a');link.href=url;link.download='LuaLab-outcome-observations.json';
  document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
  clearError('outcomeRecordError');recordStatus(`${recordDoc.observations.length}건의 JSON 다운로드를 요청했어. 저장 위치에서 파일을 확인해 줘. 이 파일은 계획이나 기존 검사 저장소와 연결되지 않아.`);
 }catch(error){showError('outcomeRecordError',error)}
});
$('outcomeRecordImport').addEventListener('change',async event=>{
 const input=event.target,file=input.files?.[0];if(!file)return;
 try{
  if(file.size>1024*1024)throw new TypeError('1 MiB 이하의 JSON 파일을 선택해 줘.');
  const source=await file.text();
  if(input!==$('outcomeRecordImport')||file!==input.files?.[0])return;
  const parsed=R.parse(source);
  if(recordDoc&&recordDoc.observations.length&&!confirm('이 화면의 현재 관측값을 가져온 파일로 교체할까? 먼저 JSON으로 저장하지 않았다면 되돌릴 수 없어.'))return;
  recordDoc=parsed;$('outcomeRecordId').value=parsed.subject.localId;
  $('outcomeRecordSamePerson').checked=parsed.subject.attestedSamePerson;
  recordList();clearError('outcomeRecordError');
  recordStatus(`${parsed.observations.length}건을 가져왔어. 같은 사람 확인: ${parsed.subject.attestedSamePerson?'사용자가 명시함':'확인되지 않음'}. 계획·기존 검사 기록에는 연결하지 않았어.`);
 }catch(error){showError('outcomeRecordError',error)}finally{if(input===$('outcomeRecordImport')&&file===input.files?.[0])input.value=''}
});
$('outcomeRecordClear').addEventListener('click',()=>{
 if(!recordDoc||!confirm('이 화면 메모리의 관측값을 지울까? JSON으로 저장하지 않았다면 되돌릴 수 없어.'))return;
 recordDoc=null;recordForm.reset();recordList();clearError('outcomeRecordError');recordStatus('관측값 없음.');
});
recordStatus('관측값 없음.');
})();
