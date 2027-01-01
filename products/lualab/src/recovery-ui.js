(()=>{
'use strict';
const $=id=>document.getElementById(id);
const storeKey='lualab.v1.rows',historyKey='lualab.v1.history';
const labels={TT:'총 테스토스테론 (TT)',LH:'LH',FSH:'FSH'};
const addNames={tt:'총 테스토스테론',lh:'LH',fsh:'FSH'};
const esc=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const number=value=>Number(value.toPrecision(9)).toLocaleString('ko-KR',{maximumFractionDigits:9});
const localDay=()=>{const now=new Date();return new Date(now.getTime()-now.getTimezoneOffset()*60000).toISOString().slice(0,10)};
const range=row=>row.low==null?(row.high==null?'—':'≤ '+number(row.high)):row.high==null?'≥ '+number(row.low):number(row.low)+' – '+number(row.high);
const relative=days=>days==null?'—':days>=0?'중단 후 +'+days+'일':'중단 전 '+Math.abs(days)+'일';

function spark(samples){
 if(!samples.length)return '';
 const width=400,height=72,pad=10;
 const xs=samples.map(row=>Date.parse(row.date+'T00:00:00Z'));
 const vals=samples.map(row=>row.value),min=Math.min(...vals),max=Math.max(...vals);
 const x0=Math.min(...xs),x1=Math.max(...xs),span=max-min||Math.max(1,max*.1);
 const x=value=>x0===x1?width/2:pad+(value-x0)/(x1-x0)*(width-2*pad);
 const y=value=>height-pad-((value-(min-span*.1))/(span*1.2))*(height-2*pad);
 const points=samples.map((row,i)=>[x(xs[i]),y(row.value)]);
 const distinctDates=xs.every((day,index)=>index===0||day>xs[index-1]);
 const line=x0!==x1&&distinctDates?`<polyline points="${points.map(([a,b])=>a.toFixed(2)+','+b.toFixed(2)).join(' ')}" fill="none" stroke="#007963" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>`:'';
 const dots=points.map(([a,b])=>`<circle cx="${a.toFixed(2)}" cy="${b.toFixed(2)}" r="3.5" fill="#007963"/>`).join('');
 return `<div class="recoverySpark"><svg viewBox="0 0 ${width} ${height}" aria-hidden="true"><path d="M${pad} ${height-pad}H${width-pad}" stroke="#d6e3dd"/>${line}${dots}</svg></div>`;
}

function unitBlock(series,lastUseDate){
 const all=series.samples,post=lastUseDate?all.filter(row=>row.daysSinceLastUse>=0):all;
 const latest=post.at(-1)||null;
 const trend=series.observedChange;
 const summary=!latest?(lastUseDate?'중단 후 검사 기록이 없어.':'검사 기록이 없어.'):!trend?'비교할 수 있는 서로 다른 검사일이 아직 없어.':`관측 변화: ${esc(trend.fromDate)} → ${esc(trend.toDate)} · <strong>${trend.delta>0?'+':''}${number(trend.delta)} ${esc(series.unit)}</strong>`;
 const shown=all.slice(-50);
 return `<div class="recoveryUnit"><div class="row"><b>${esc(series.unit)}</b><span>실제 기록 ${all.length}건${shown.length<all.length?' · 최근 '+shown.length+'건 표시':''}</span></div>
 <p class="recoveryBasis">${lastUseDate?'마지막 사용일 이후의 검사 추세':'마지막 사용일 미입력 · 중단 전후를 구분하지 않은 검사 추세'}</p>
 ${spark(post.slice(-30))}<p class="recoverySummary">${summary}</p>
 <div class="scroll"><table><thead><tr><th>검사일</th><th>검사값</th><th>검사표 참고범위</th><th>마지막 사용일 기준</th></tr></thead><tbody>${shown.map(row=>`<tr><td>${esc(row.date)} ${esc(row.time||'')}</td><td><b>${number(row.value)}</b> ${esc(series.unit)}</td><td>${range(row)}</td><td>${relative(row.daysSinceLastUse)}</td></tr>`).join('')}</tbody></table></div></div>`;
}

function labContext(rows){
 const baselineDate=$('recoveryBaselineDate').value||null;
 const report=LuaLabContext.analyze(rows,{baselineDate,asOfDate:localDay()});
 const groups=report.series.filter(series=>series.samples.length),shown=groups.slice(0,60);
 if(!shown.length)return '<p class="recoveryEmpty">저장된 실제 검사 기록이 없어. 검사 추이에서 먼저 결과를 입력해 줘.</p>';
 const position={below:'검사표 하한 미만',within:'검사표 범위 내',above:'검사표 상한 초과',unknown:'참고범위로 분류 불가'};
 const describe=(status,sample)=>sample?`${esc(sample.date)} · ${number(sample.value)}`:status==='ambiguous'?'같은 날 여러 값 · 비교 생략':'해당일 기록 없음';
 return `<p>검사 항목 ${groups.length}개${groups.length>shown.length?' 중 '+shown.length+'개 표시':''}. 각 행의 변화량은 같은 항목·단위의 관측값 간 산술 차이야.</p><div class="scroll"><table><thead><tr><th>항목</th><th>${baselineDate?'선택한 기준일':'첫 관측'}</th><th>최근 검사</th><th>기준 대비</th><th>최근 검사표 범위</th></tr></thead><tbody>${shown.map(series=>{
  const change=series.latestVsBaseline;
  const delta=change?`${change.absolute>0?'+':''}${number(change.absolute)} ${esc(series.unit)}${change.percent===null?'':` (${change.percent>0?'+':''}${number(change.percent)}%)`}`:'—';
  return `<tr><td><b>${esc(series.name)}</b><br><small>${esc(series.unit)} · ${series.samples.length}건</small></td><td>${describe(series.baselineStatus,series.baseline)}</td><td>${describe(series.latestStatus,series.latest)}</td><td>${delta}</td><td>${series.latest?`${position[series.latest.referencePosition]} · ${range(series.latest)}`:'—'}</td></tr>`;
 }).join('')}</tbody></table></div>`;
}

function render(){
 const error=$('recoveryError'),results=$('recoveryResults');error.hidden=true;error.textContent='';
 try{
  const raw=localStorage.getItem(storeKey);
  const rows=raw===null?[]:LabIO.parse(raw);
  const enteredDate=$('lastUseDate').value||null;
  const warning=$('recoveryHistoryWarning');warning.hidden=true;warning.textContent='';
  let effectiveDate=enteredDate;
  if(enteredDate){
   try{
    const storedHistory=localStorage.getItem(historyKey);
    if(storedHistory!==null){
     const record=LuaHistory.parse(storedHistory);
     const later=record.events.filter(item=>item.date>enteredDate).at(-1);
     if(later){effectiveDate=null;warning.textContent=`입력한 마지막 사용일 ${enteredDate}보다 늦은 사용 기록 ${later.date}이(가) 있어. 중단 후 기간과 추세 구분을 보류했어. 날짜를 확인해 줘.`;warning.hidden=false}
    }
   }catch{
    effectiveDate=null;warning.textContent='저장된 사용 이력을 읽지 못해 중단 후 기간과 추세 구분을 보류했어. 사용 이력 탭과 JSON 백업을 확인해 줘.';warning.hidden=false;
   }
  }
  const report=LuaRecovery.analyze(rows,{lastUseDate:effectiveDate,asOfDate:localDay()});
  $('recoveryElapsed').textContent=warning.hidden?(report.elapsedDays===null?'마지막 사용일을 입력하면 경과일을 표시해.':`마지막 사용일 ${report.lastUseDate} · ${report.elapsedDays}일 경과`):'마지막 사용일 기준 계산 보류';
  const cards=['TT','LH','FSH'].map(marker=>{
   const groups=report.series.filter(series=>series.marker===marker);
   return `<section class="recoveryMarker"><h3>${labels[marker]}</h3><p>같은 단위의 관측값만 연결해. 점 사이 값은 측정되지 않았어.</p>${groups.length?groups.map(series=>unitBlock(series,report.lastUseDate)).join(''):'<p class="recoveryEmpty">저장된 검사 기록이 없어.</p>'}</section>`;
  });
  results.innerHTML=cards.join('')+(report.unsupportedUnitRows?`<p class="notice">TT·LH·FSH로 보이는 기록 ${report.unsupportedUnitRows}건은 지원 단위가 달라 추세에서 제외했어. 검사표 단위를 확인해 줘.</p>`:'');
  $('recoveryLabContext').innerHTML=labContext(rows);
 }catch(err){results.replaceChildren();$('recoveryLabContext').replaceChildren();$('recoveryElapsed').textContent='경과일을 표시할 수 없어.';error.textContent=err.message||'기록을 읽을 수 없어.';error.hidden=false}
}

function show(){
 history.replaceState(null,'','#recovery');
 $('data').hidden=true;$('lab').hidden=true;$('stack').hidden=true;$('history').hidden=true;$('recovery').hidden=false;$('molecules').hidden=true;
 for(const id of ['tabData','tabLab','tabStack','tabHistory','tabRecovery','tabMolecules'])$(id).setAttribute('aria-pressed',String(id==='tabRecovery'));
 $('status').textContent='내 검사 기록만 사용 · 회복 예정일을 계산하지 않음';
 $('lastUseDate').max=localDay();$('recoveryBaselineDate').max=localDay();render();
}

$('tabRecovery').addEventListener('click',show);
$('lastUseDate').addEventListener('input',render);
$('recoveryBaselineDate').addEventListener('input',render);
$('recovery').addEventListener('click',event=>{
 const button=event.target.closest('[data-recovery-add]');if(!button)return;
 $('add').click();
 $('f-name').value=addNames[button.dataset.recoveryAdd];
 $('f-name').dispatchEvent(new Event('input',{bubbles:true}));
 $('f-name').focus();
});
window.addEventListener('lualab:records-changed',()=>{if(location.hash==='#recovery')show()});
if(location.hash==='#recovery')show();
})();
