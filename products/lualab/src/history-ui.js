(()=>{
'use strict';
const $=id=>document.getElementById(id);
const key='lualab.v1.history',labKey='lualab.v1.rows';
const blank=()=>({version:1,compounds:[],events:[]});
const esc=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const nice=value=>Number(value.toPrecision(7)).toLocaleString('ko-KR',{maximumFractionDigits:7});
const localDay=()=>{const now=new Date();return new Date(now.getTime()-now.getTimezoneOffset()*60000).toISOString().slice(0,10)};
const uid=prefix=>prefix+Date.now().toString(36)+'_'+Math.random().toString(36).slice(2,10);
let raw=null,doc=blank(),locked=false;
try{raw=localStorage.getItem(key);if(raw!==null)doc=LuaHistory.parse(raw)}
catch{locked=true}
function fail(error){$('historyError').textContent=error.message||String(error);$('historyError').hidden=false}
function clearError(){$('historyError').textContent='';$('historyError').hidden=true}
function save(next){
 if(locked)throw new Error('기존 사용 이력 저장소를 읽지 못했어. 원래 브라우저에서 백업을 확인해 줘.');
 const staged=LuaHistory.clean(next),json=LuaHistory.json(staged);
 try{
  if(localStorage.getItem(key)!==raw)throw new Error('stale');
  localStorage.setItem(key,json);
 }catch(error){throw new Error(error.message==='stale'?'다른 창에서 사용 이력이 바뀌었어. 새로고침한 뒤 다시 확인해 줘.':'사용 이력을 저장하지 못했어. 브라우저 저장 공간을 확인해 줘.')}
 raw=json;doc=staged;clearError();render();
}
function merge(incoming){
 const next={version:1,compounds:[...doc.compounds],events:[...doc.events]};
 for(const [field,id] of [['compounds','id'],['events','id']]){
  const existing=new Map(next[field].map(item=>[item[id],item]));
  for(const item of incoming[field]){
   const old=existing.get(item[id]);
   if(old&&JSON.stringify(old)!==JSON.stringify(item))throw new Error(`${field==='events'?'사용 기록':'성분'} ID가 기존 자료와 다르게 겹쳐. 이 파일은 저장하지 않았어.`);
   if(!old){next[field].push(item);existing.set(item[id],item)}
  }
 }
 return next;
}
function graph(series,maxDay){
 const width=760,height=180,left=42,right=747,top=16,bottom=146;
 const values=series.points,max=Math.max(0,...values.map(point=>point.level)),scale=max||1;
 const x=day=>left+(day/maxDay)*(right-left),y=value=>bottom-(value/scale)*(bottom-top);
 const stride=Math.max(1,Math.ceil(values.length/700));
 const sampled=values.filter((_,index)=>index%stride===0);
 if(sampled.at(-1)!==values.at(-1))sampled.push(values.at(-1));
 const d=sampled.map((point,index)=>(index?'L':'M')+x(point.day).toFixed(2)+' '+y(point.level).toFixed(2)).join(' ');
 const marks=series.events.slice(-80).map(event=>`<circle cx="${x(event.day).toFixed(2)}" cy="${bottom}" r="2.3" fill="#735ab8"/>`).join('');
 return `<div class="historyChart"><h3>${esc(series.name)}</h3><p>이 성분 안에서만 정규화 · 기록된 사건 ${series.events.length}건 · 모델 최대 ${nice(max)}</p><svg viewBox="0 0 ${width} ${height}" role="img" aria-label="${esc(series.name)}의 입력 이력 상대 지수"><path d="M${left} ${bottom}H${right}" stroke="#a8bbb4"/><path d="${d}" fill="none" stroke="#007963" stroke-width="2.4"/><g>${marks}</g><text x="${left}" y="${height-9}" fill="#516d62" font-size="12">D0</text><text x="${right}" y="${height-9}" fill="#516d62" font-size="12" text-anchor="end">D${nice(maxDay)}</text></svg></div>`;
}
function labRelation(events,row){
 let priorDate=null,uncertainToday=false;
 for(const event of events){
  if(event.date<row.date){
   if(priorDate===null||event.date>priorDate)priorDate=event.date;
  }else if(event.date===row.date){
   if(!event.time||!row.time||event.time===row.time)uncertainToday=true;
   else if(event.time<row.time)priorDate=row.date;
  }
 }
 if(uncertainToday)return '당일 순서 미확인';
 if(priorDate===null)return '이전 사용 기록 없음';
 const elapsed=Math.round((Date.parse(row.date+'T00:00:00Z')-Date.parse(priorDate+'T00:00:00Z'))/86400000);
 return `이전 사용 기록일로부터 ${elapsed}일`;
}
function labRows(){
 try{
  const source=localStorage.getItem(labKey);
  const records=source===null?[]:LabIO.parse(source);
  if(!records.length)return '<p class="historyEmpty">내 검사 기록이 없어. 검사 추이에서 결과를 입력하면 여기에 날짜가 표시돼.</p>';
  const shown=[...records].sort((a,b)=>b.date.localeCompare(a.date)||b.time.localeCompare(a.time)).slice(0,30);
  return `<p>전체 실제 검사 ${records.length}건 중 최근 ${shown.length}건. 날짜가 가까운 것은 시간 맥락일 뿐 원인 판정이 아니야.</p><div class="scroll"><table><thead><tr><th>검사일</th><th>항목</th><th>검사값</th><th>기록된 사용 이력과의 시간 관계</th></tr></thead><tbody>${shown.map(row=>{
   return `<tr><td>${esc(row.date)} ${esc(row.time||'')}</td><td>${esc(row.name)}</td><td>${nice(row.value)} ${esc(row.unit)}</td><td>${labRelation(doc.events,row)}</td></tr>`;
  }).join('')}</tbody></table></div>`;
 }catch{return '<p class="historyError">검사 기록 저장소를 읽을 수 없어. 검사 기록의 백업과 브라우저를 확인해 줘.</p>'}
}
function render(){
 const select=$('historyCompoundSelect');
 const previous=select.value;
 select.innerHTML=doc.compounds.length?doc.compounds.map(item=>`<option value="${esc(item.id)}">${esc(item.name)}</option>`).join(''):'<option value="">먼저 성분을 등록해 줘</option>';
 if(doc.compounds.some(item=>item.id===previous))select.value=previous;
 $('historyEventForm').querySelector('button[type=submit]').disabled=!doc.compounds.length||locked;
 $('historyCompoundForm').querySelector('button[type=submit]').disabled=locked||doc.compounds.length>=8;
 $('historyExport').disabled=!doc.compounds.length&&!doc.events.length;
 $('historyCompounds').innerHTML=doc.compounds.length?doc.compounds.map(item=>{
  const used=doc.events.filter(event=>event.compoundId===item.id).length;
  return `<div class="historyCompound"><div><b>${esc(item.name)}</b><small>반감기 ${nice(item.halfLifeDays)}일 · 최고점 ${nice(item.tmaxDays)}일 · 기록 ${used}건</small></div><button type="button" class="quiet danger" data-remove-compound="${esc(item.id)}" ${used?'disabled title="먼저 이 성분의 기록을 지워야 해"':''}>삭제</button></div>`;
 }).join(''):'<p class="historyEmpty">등록된 성분이 없어.</p>';
 const shown=doc.events.slice(-100).reverse();
 $('historyEvents').innerHTML=shown.length?`<p>전체 ${doc.events.length}건${shown.length<doc.events.length?' · 최근 '+shown.length+'건 표시':''}</p><div class="scroll"><table><thead><tr><th>날짜</th><th>성분</th><th>입력한 양</th><th>메모</th><th></th></tr></thead><tbody>${shown.map(event=>{
  const name=doc.compounds.find(item=>item.id===event.compoundId)?.name||'—';
  return `<tr><td>${esc(event.date)} ${esc(event.time)}</td><td>${esc(name)}</td><td>${nice(event.amountMg)} mg</td><td>${esc(event.note)}</td><td><button type="button" class="quiet danger" data-remove-event="${esc(event.id)}">삭제</button></td></tr>`;
 }).join('')}</tbody></table></div>`:'<p class="historyEmpty">입력한 사용 기록이 없어.</p>';
 try{
  const simulation=LuaHistory.simulate(doc);
  $('historyCurves').innerHTML=simulation.series.length?`<p>시작 ${simulation.firstDate} ${simulation.firstTime||'시간 미입력'} · 종료 이후 네 모델 반감기까지 표시. 선은 각 성분의 별도 축이야.</p>${simulation.series.map(series=>graph(series,simulation.maxDay)).join('')}`:'<p class="historyEmpty">기록을 입력하면 성분별 모델 곡선이 나타나.</p>';
 }catch(error){$('historyCurves').textContent=error.message}
 $('historyLabs').innerHTML=labRows();
}
function show(){
 history.replaceState(null,'','#history');
 for(const id of ['data','lab','stack','recovery','molecules'])$(id).hidden=true;
 $('history').hidden=false;
 for(const id of ['tabData','tabLab','tabStack','tabRecovery','tabHistory','tabMolecules'])$(id).setAttribute('aria-pressed',String(id==='tabHistory'));
 $('status').textContent='실제 입력 이력은 로컬에 저장 · 곡선은 가정 기반 상대 지수';
 const date=$('historyEventForm').elements.namedItem('date');date.max=localDay();if(!date.value)date.value=localDay();
 if(locked)fail(new Error('기존 사용 이력 저장소를 읽지 못했어. 데이터를 덮어쓰지 않도록 저장을 막았어.'));
 render();
}
$('tabHistory').addEventListener('click',show);
$('historyCompoundForm').addEventListener('submit',event=>{
 event.preventDefault();if(!event.target.reportValidity())return;
 const form=event.target,values=Object.fromEntries(new FormData(form));
 try{save({...doc,compounds:[...doc.compounds,{id:uid('c'),name:values.name,halfLifeDays:Number(values.halfLifeDays),tmaxDays:Number(values.tmaxDays)}]});form.reset()}
 catch(error){fail(error)}
});
$('historyEventForm').addEventListener('submit',event=>{
 event.preventDefault();if(!event.target.reportValidity())return;
 const form=event.target,values=Object.fromEntries(new FormData(form));
 try{save({...doc,events:[...doc.events,{id:uid('e'),date:values.date,time:values.time,compoundId:values.compoundId,amountMg:Number(values.amountMg),note:values.note}]});form.reset();form.elements.namedItem('date').value=localDay()}
 catch(error){fail(error)}
});
$('historyCompounds').addEventListener('click',event=>{
 const button=event.target.closest('[data-remove-compound]');if(!button)return;
 const item=doc.compounds.find(entry=>entry.id===button.dataset.removeCompound);
 if(!item||doc.events.some(entry=>entry.compoundId===item.id))return;
 if(!confirm(`성분 ${item.name}을(를) 삭제할까? 기록 JSON 백업에서 복원할 수 있어.`))return;
 try{save({...doc,compounds:doc.compounds.filter(entry=>entry.id!==item.id)})}catch(error){fail(error)}
});
$('historyEvents').addEventListener('click',event=>{
 const button=event.target.closest('[data-remove-event]');if(!button)return;
 const item=doc.events.find(entry=>entry.id===button.dataset.removeEvent);if(!item)return;
 if(!confirm(`${item.date} 사용 기록을 삭제할까? 기록 JSON 백업에서 복원할 수 있어.`))return;
 try{save({...doc,events:doc.events.filter(entry=>entry.id!==item.id)})}catch(error){fail(error)}
});
$('historyExport').addEventListener('click',()=>{
 try{
  const blob=new Blob([LuaHistory.json(doc)],{type:'application/json'}),url=URL.createObjectURL(blob),link=document.createElement('a');
  link.href=url;link.download='LuaLab-use-history-'+localDay()+'.json';document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
 }catch(error){fail(error)}
});
$('historyImport').addEventListener('change',async event=>{
 const input=event.target,file=input.files[0];if(!file)return;
 try{
  if(file.size>1024*1024)throw new Error('1 MiB 이하의 이력 JSON을 선택해 줘.');
  const incoming=LuaHistory.parse(await file.text());
  if(input!==$('historyImport')||file!==input.files[0])return;
  save(merge(incoming));input.value='';
 }catch(error){fail(error)}
});
window.addEventListener('lualab:records-changed',()=>{if(location.hash==='#history')show()});
window.addEventListener('storage',event=>{if(event.key===key&&location.hash==='#history')fail(new Error('다른 창에서 사용 이력이 바뀌었어. 새로고침해서 최신 기록을 확인해 줘.'))});
if(location.hash==='#history')show();
})();
