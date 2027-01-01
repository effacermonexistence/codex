(()=>{
'use strict';
const $=id=>document.getElementById(id),P=globalThis.LuaPlanTimeline;
const compoundForm=$('phaseCompoundForm'),windowForm=$('phaseWindowForm');
const blank=()=>({version:1,startDate:null,compounds:[],phases:[]});
const esc=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const nice=value=>Number(value.toPrecision(6)).toLocaleString('ko-KR',{maximumFractionDigits:6});
let doc=blank(),last=null,eventPage=0;
const PAGE_SIZE=100;

function errorText(error){
 const message=error?.message||String(error);
 if(/cannot overlap/.test(message))return '같은 성분의 단계는 시작·종료 주를 포함해 겹칠 수 없어.';
 if(/four-half-life/.test(message))return '모델 최고점 시간이 표시되는 감소 구간을 벗어나. 반감기와 최고점 가정을 확인해 줘.';
 if(/At most/.test(message))return '성분은 최대 8개, 단계는 최대 100개까지 입력할 수 있어.';
 return message;
}
function fail(error){$('phaseError').textContent=errorText(error);$('phaseError').hidden=false;$('phaseMessage').textContent=''}
function clearError(){$('phaseError').hidden=true;$('phaseError').textContent=''}
function message(value){clearError();$('phaseMessage').textContent=value}
function invalidate(){
 last=null;eventPage=0;$('phaseOutput').hidden=true;
 document.dispatchEvent(new CustomEvent('lualab:phase-invalidated'));
}
const inputDoc=()=>({...doc,startDate:$('phaseStartDate').value||null});
function uniqueId(prefix){
 const used=new Set([...doc.compounds,...doc.phases].map(item=>item.id.toLowerCase()));
 let id;
 do{id=prefix+Date.now().toString(36)+'_'+Math.random().toString(36).slice(2,10)}while(used.has(id.toLowerCase()));
 return id;
}
function renderDefinitions(){
 const selected=$('phaseCompoundId').value;
 $('phaseCompounds').innerHTML=doc.compounds.length?doc.compounds.map(item=>{
  const count=doc.phases.filter(phase=>phase.compoundId===item.id).length;
  return `<div class="phaseItem"><div><b>${esc(item.name)}</b><small>모델 반감기 ${nice(item.halfLifeDays)}일 · 최고점 ${nice(item.tmaxDays)}일 · 단계 ${count}개</small></div><button type="button" class="quiet" data-phase-remove-compound="${esc(item.id)}" aria-label="${esc(item.name)} 성분 삭제">삭제</button></div>`;
 }).join(''):'<p class="phaseEmpty">추가된 성분이 없어.</p>';
 $('phaseWindows').innerHTML=doc.phases.length?doc.phases.map(phase=>{
  const name=doc.compounds.find(item=>item.id===phase.compoundId)?.name||phase.compoundId;
  return `<div class="phaseItem"><div><b>${esc(name)} · ${phase.startWeek}–${phase.endWeek}주</b><small>입력한 주당 양 ${nice(phase.weeklyMg)} mg · 주당 ${phase.eventsPerWeek}회 가상 균등 배치</small></div><button type="button" class="quiet" data-phase-remove-window="${esc(phase.id)}" aria-label="${esc(name)} ${phase.startWeek}–${phase.endWeek}주 단계 삭제">삭제</button></div>`;
 }).join(''):'<p class="phaseEmpty">추가된 단계가 없어.</p>';
 const select=$('phaseCompoundId');
 select.innerHTML=doc.compounds.length?doc.compounds.map(item=>`<option value="${esc(item.id)}">${esc(item.name)}</option>`).join(''):'<option value="">먼저 성분을 추가해 줘</option>';
 if(doc.compounds.some(item=>item.id===selected))select.value=selected;
 select.disabled=!doc.compounds.length;
 $('phaseAddWindow').disabled=!doc.compounds.length||doc.phases.length>=100;
 compoundForm.querySelector('button[type="submit"]').disabled=doc.compounds.length>=8;
}
function commit(next,success){
 doc=P.clean(next);
 invalidate();renderDefinitions();message(success);
}
function chart(series,result){
 const width=800,height=210,left=46,right=785,top=18,bottom=170;
 const highest=Math.max(1e-9,...series.points.map(point=>point.level));
 const scale=highest*1.08;
 const x=day=>left+day/result.maxDay*(right-left);
 const y=level=>bottom-level/scale*(bottom-top);
 const stride=Math.max(1,Math.ceil(series.points.length/700));
 const shown=series.points.filter((_,index)=>index%stride===0);
 if(shown.at(-1)!==series.points.at(-1))shown.push(series.points.at(-1));
 const line=shown.map((point,index)=>(index?'L':'M')+x(point.day).toFixed(2)+' '+y(point.level).toFixed(2)).join(' ');
 const windows=result.phaseWindows.filter(item=>item.compoundId===series.id).map(window=>{
  const leftX=x(window.startDay),rightX=x(window.endDayExclusive);
  return `<rect x="${leftX.toFixed(2)}" y="${top}" width="${(rightX-leftX).toFixed(2)}" height="${bottom-top}" fill="#e9f4ee"/><line x1="${rightX.toFixed(2)}" x2="${rightX.toFixed(2)}" y1="${top}" y2="${bottom}" stroke="#9db9ab" stroke-dasharray="4 5"/>`;
 }).join('');
 const end=7*result.weeks;
 return `<div class="phaseChart"><h4>${esc(series.name)}</h4><p>이 성분만의 상대 지수 · 별도 세로축 · 모델 사건 ${series.events.length}건 · 최고 표본 ${nice(highest)}</p><div class="phaseChartScroll"><svg viewBox="0 0 ${width} ${height}" role="img" aria-label="${esc(series.name)}의 가상 상대 지수 곡선"><rect width="${width}" height="${height}" fill="white"/>${windows}<path d="M${left} ${bottom}H${right}" stroke="#a8bbb4"/><path d="${line}" fill="none" stroke="#007963" stroke-width="2.6" stroke-linejoin="round"/><g fill="#516d62" font-size="12"><text x="${left}" y="${height-9}">D0</text><text x="${x(end).toFixed(2)}" y="${height-9}" text-anchor="middle">입력 종료 D${nice(end)}</text><text x="${right}" y="${height-9}" text-anchor="end">D${nice(result.maxDay)}</text></g></svg></div></div>`;
}
function renderEvents(){
 if(!last)return;
 const pages=Math.ceil(last.events.length/PAGE_SIZE);
 eventPage=Math.min(Math.max(eventPage,0),pages-1);
 const names=new Map(last.input.compounds.map(item=>[item.id,item.name]));
 const shown=last.events.slice(eventPage*PAGE_SIZE,(eventPage+1)*PAGE_SIZE);
 $('phaseEventRows').innerHTML=shown.map(event=>{
  return `<tr><td>D${nice(event.day)}</td><td>${event.date?esc(event.date):'—'}</td><td>${event.week}주</td><td>${esc(names.get(event.compoundId)||event.compoundId)}</td><td>${esc(event.phaseId)}</td><td>${nice(event.amountMg)} mg</td></tr>`;
 }).join('');
 $('phasePageStatus').textContent=last.events.length?`${eventPage+1}/${pages}쪽 · 전체 ${last.events.length}건`:'모델 사건 없음';
 $('phasePrev').disabled=eventPage<=0;
 $('phaseNext').disabled=eventPage>=pages-1;
}
function renderResult(result){
 last=result;eventPage=0;
 $('phaseOutput').hidden=false;
 $('phaseSummary').textContent=`입력 기간 ${result.weeks}주 · 성분 ${result.series.length}개 · 단계 ${result.input.phases.length}개 · 가상 균등 배치 사건 ${result.events.length}건. 각 곡선은 별도 상대 지수이며 임상적 판정이 아니야.`;
 $('phaseCharts').innerHTML=result.series.map(series=>chart(series,result)).join('');
 const names=new Map(result.input.compounds.map(item=>[item.id,item.name]));
 const windows=new Map(result.phaseWindows.map(item=>[item.id,item]));
 $('phaseWindowRows').innerHTML=result.input.phases.map(phase=>{
  const window=windows.get(phase.id);
  const dates=window.startDate?`${esc(window.startDate)} – ${esc(window.endDate)}`:'—';
  return `<tr><td>${esc(names.get(phase.compoundId)||phase.compoundId)}</td><td>${phase.startWeek}–${phase.endWeek}주</td><td>${nice(phase.weeklyMg)} mg</td><td>${phase.eventsPerWeek}회</td><td>D${nice(window.startDay)}–D${nice(window.endDayExclusive)} 직전</td><td>${dates}</td></tr>`;
 }).join('');
 renderEvents();
 document.dispatchEvent(new CustomEvent('lualab:phase-built',{detail:{plan:structuredClone(result.input)}}));
}
function build(){
 try{
  const next=P.clean(inputDoc());
  if(!next.phases.length)throw new Error('성분과 단계부터 추가해 줘.');
  doc=next;
  renderResult(P.build(doc));
  message('입력한 단계와 가정으로 만든 상대 지수를 표시했어.');
 }catch(error){invalidate();fail(error)}
}

compoundForm.addEventListener('submit',event=>{
 event.preventDefault();if(!compoundForm.reportValidity())return;
 const data=Object.fromEntries(new FormData(compoundForm));
 try{
  const item={id:uniqueId('c'),name:data.name.trim(),halfLifeDays:Number(data.halfLifeDays),tmaxDays:Number(data.tmaxDays)};
  commit({...inputDoc(),compounds:[...doc.compounds,item]},'성분을 추가했어. 단계에 성분을 지정해 줘.');
  compoundForm.reset();
 }catch(error){fail(error)}
});
windowForm.addEventListener('submit',event=>{
 event.preventDefault();if(!windowForm.reportValidity())return;
 const data=Object.fromEntries(new FormData(windowForm));
 try{
  const item={id:uniqueId('p'),compoundId:data.compoundId,startWeek:Number(data.startWeek),
   endWeek:Number(data.endWeek),weeklyMg:Number(data.weeklyMg),eventsPerWeek:Number(data.eventsPerWeek)};
  commit({...inputDoc(),phases:[...doc.phases,item]},'단계를 추가했어. 그리기를 누르면 가상 사건과 곡선을 볼 수 있어.');
  windowForm.reset();$('phaseCompoundId').value=data.compoundId;
 }catch(error){fail(error)}
});
$('phaseCompounds').addEventListener('click',event=>{
 const button=event.target.closest('[data-phase-remove-compound]');if(!button)return;
 const id=button.dataset.phaseRemoveCompound;
 if(doc.phases.some(item=>item.compoundId===id)){fail(new Error('이 성분을 사용하는 단계를 먼저 지워 줘.'));return}
 try{commit({...inputDoc(),compounds:doc.compounds.filter(item=>item.id!==id)},'성분을 지웠어.')}catch(error){fail(error)}
});
$('phaseWindows').addEventListener('click',event=>{
 const button=event.target.closest('[data-phase-remove-window]');if(!button)return;
 try{commit({...inputDoc(),phases:doc.phases.filter(item=>item.id!==button.dataset.phaseRemoveWindow)},'단계를 지웠어.')}catch(error){fail(error)}
});
$('phaseStartDate').addEventListener('input',()=>{invalidate();clearError();$('phaseMessage').textContent='시작일을 바꿨어. 다시 그리면 달력 표시를 갱신해.'});
$('phaseBuild').addEventListener('click',build);
$('phasePrev').addEventListener('click',()=>{eventPage--;renderEvents()});
$('phaseNext').addEventListener('click',()=>{eventPage++;renderEvents()});
$('phaseExport').addEventListener('click',()=>{
 try{
  const json=P.json(inputDoc()),url=URL.createObjectURL(new Blob([json],{type:'application/json'}));
  const link=document.createElement('a');link.href=url;link.download='LuaLab-plan-input.json';
  document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
  message('입력한 성분·단계·가정만 JSON으로 저장했어. 모델이 만든 사건은 포함하지 않았어.');
 }catch(error){fail(error)}
});
$('phaseImport').addEventListener('change',async event=>{
 const input=event.target,file=input.files?.[0];if(!file)return;
 try{
  if(file.size>1024*1024)throw new Error('1 MiB 이하의 계획 JSON을 선택해 줘.');
  const source=await file.text();
  if(input!==$('phaseImport')||file!==input.files?.[0])return;
  const parsed=P.parse(source);
  doc=parsed;$('phaseStartDate').value=parsed.startDate||'';
  compoundForm.reset();windowForm.reset();invalidate();renderDefinitions();
  message('입력과 가정을 그대로 가져왔어. 내용을 확인하고 그리기를 눌러 줘.');
 }catch(error){fail(error)}finally{if(input===$('phaseImport')&&file===input.files?.[0])input.value=''}
});
$('phaseClear').addEventListener('click',()=>{
 if((doc.compounds.length||doc.phases.length||$('phaseStartDate').value)&&!confirm('이 화면의 입력과 가정을 모두 지울까? 저장한 JSON이 있으면 다시 가져올 수 있어.'))return;
 doc=blank();$('phaseStartDate').value='';compoundForm.reset();windowForm.reset();invalidate();renderDefinitions();message('이 화면의 입력을 지웠어.');
});
renderDefinitions();
$('phaseMessage').textContent='성분과 단계를 직접 추가해 줘. 입력 중인 행은 추가 버튼을 누르기 전까지 계산에 들어가지 않아.';
})();
