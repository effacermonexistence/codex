(()=>{
'use strict';
const $=id=>document.getElementById(id);
const form=$('stackForm');
let last=null,lastConfig=null,pinnedA=null;
const nice=n=>n!==0&&(Math.abs(n)<0.0001||Math.abs(n)>=10000)?n.toExponential(2):Number(n.toPrecision(4)).toLocaleString('ko-KR',{maximumFractionDigits:4});
const esc=value=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const read=name=>{
  const value=form.elements.namedItem(name).value.trim();
  if(!value)throw new Error('두 성분의 제품 농도, 주당 부피와 횟수를 입력해 줘.');
  return Number(value);
};
const optional=name=>{
  const value=form.elements.namedItem(name).value.trim();
  return value?Number(value):null;
};
const compound=(id,name)=>({
  id,name,
  concentrationMgMl:read(id+'Concentration'),
  volumeMlWeek:read(id+'Volume'),
  dosesPerWeek:read(id+'Frequency'),
  halfLifeDays:read(id+'HalfLife'),
  tmaxDays:read(id+'Tmax')
});
const pressed=(id,value)=>$(id).setAttribute('aria-pressed',String(value));
function show(){
  history.replaceState(null,'','#stack');
  $('data').hidden=true;$('lab').hidden=true;$('stack').hidden=false;$('recovery').hidden=true;$('history').hidden=true;$('molecules').hidden=true;
  pressed('tabData',false);pressed('tabLab',false);pressed('tabStack',true);pressed('tabRecovery',false);pressed('tabHistory',false);pressed('tabMolecules',false);
  $('status').textContent='입력값은 이 화면에서만 계산 · 별도 저장 없음';
  renderEvidence();
}
function renderEvidence(){
  const model=$('stackEvidenceModel'),link=$('stackLinkLabs'),status=$('stackEvidenceLinkStatus'),labs=$('stackEvidenceLabs');
  link.disabled=!lastConfig;
  if(!lastConfig){
    link.checked=false;
    model.textContent='계획을 그리면 입력 산술과 가정한 모델의 범위를 확인할 수 있어.';
    status.textContent='검사 기록 연결되지 않음. 다른 사람의 검사값을 이 계획에 섞지 않아.';
    labs.replaceChildren();
    return;
  }
  const a=lastConfig.compounds[0],b=lastConfig.compounds[1];
  model.innerHTML=`<div class="stackEvidenceList"><div class="stackEvidenceCard"><b>입력 산술</b>${lastConfig.weeks}주 · 에난테이트 ${nice(a.concentrationMgMl*a.volumeMlWeek)} mg/주 · 데카노에이트 ${nice(b.concentrationMgMl*b.volumeMlWeek)} mg/주<small>제품 표시 농도와 주당 부피에서 계산한 값. 제품의 실제 성분·함량은 확인하지 못해.</small></div><div class="stackEvidenceCard"><b>곡선 검증 범위</b>에난테이트 ${nice(a.dosesPerWeek)}회/주 · 데카노에이트 ${nice(b.dosesPerWeek)}회/주<small>반복 입력을 균등 배치한 상대 지수. 실제 투여일, 혈중농도, 약효는 확인하지 못해.</small></div><div class="stackEvidenceCard"><b>반감기·최고점 입력 가정</b>${nice(a.halfLifeDays)}일·${nice(a.tmaxDays)}일 / ${nice(b.halfLifeDays)}일·${nice(b.tmaxDays)}일<small>편집 가능한 시각화 가정이야. 제품 자료의 방출 추정치와 동일한 값으로 검증되지 않았어.</small></div><div class="stackEvidenceCard"><b>판정 상태</b>안전성 미판정 · 최적성 미판정 · PCT 시점 미판정<small>계산이 정상으로 끝나도 임상적 승인으로 바뀌지 않아.</small></div></div>`;
  if(!link.checked){
    LuaPlanEvidence.assess({linked:false});
    status.textContent='검사 기록 연결되지 않음. 계획 당사자와 같은 사람인지 확인 전에는 로컬 검사값을 읽지 않아.';
    labs.replaceChildren();
    return;
  }
  try{
    const saved=localStorage.getItem('lualab.v1.rows');
    const rows=saved===null?[]:LabIO.parse(saved);
    const report=LuaPlanEvidence.assess({linked:true,rows});
    status.textContent=report.recordStatus==='empty'?'전체 기록 동일인 확인 표시됨 · 이 브라우저에 저장된 검사 기록 없음':'전체 기록 동일인 확인 표시됨 · 로컬 입력 '+report.rowsConsidered+'건 중 지원 항목을 표시. 원본 검사표와 각 기록의 신원은 앱에서 검증하지 못해.';
    const positions={below:'입력된 하한 미만',within:'입력된 참고범위 내',above:'입력된 상한 초과',unknown:'참고범위 입력 부족'};
    labs.innerHTML='<div class="stackEvidenceList">'+report.categories.map(category=>{
      if(category.status!=='observed')return `<div class="stackEvidenceCard"><b>${esc(category.label)}</b>이 브라우저에 연결된 기록 없음<small>실제 검사를 안 했다는 뜻은 아니야.</small></div>`;
      const shown=category.series.slice(0,8);
      const details=shown.map(series=>{
        const examples=series.latestSamples.slice(0,3).map(sample=>{
          const flag=positions[sample.referencePosition];
          return `${nice(sample.value)} ${esc(series.unit)} · <span class="${sample.referencePosition==='above'||sample.referencePosition==='below'?'stackEvidenceFlag':''}">${flag}</span>`;
        }).join(' / ');
        const extra=series.latestSamples.length>3?` · 같은 날 ${series.latestSamples.length}건 중 3건 표시`:'';
        return `<p><b>${esc(series.name)} (${esc(series.unit)})</b>${esc(series.latestDate)} · ${examples}${extra}<small>${series.trendStatus==='ambiguous_same_day'?'같은 날 여러 측정값 · 변화량 계산 생략':series.observedChange?`직전 비교일 ${esc(series.observedChange.fromDate)} 대비 산술 차이 ${series.observedChange.delta>0?'+':''}${nice(series.observedChange.delta)} ${esc(series.unit)}`:'서로 다른 검사일의 단일 값이 부족해 변화량 계산 생략'}</small></p>`;
      }).join('');
      return `<div class="stackEvidenceCard"><b>${esc(category.label)}</b>${details}${category.series.length>shown.length?`<small>항목 ${category.series.length}개 중 ${shown.length}개 표시</small>`:''}</div>`;
    }).join('')+'</div><p>혈압·증상·생식 목표·실제 사용일과 검사 시점의 관계는 이 표에서 확인되지 않아. 참고범위 안팎만으로 안전성이나 원인을 판정하지 않아.</p>';
  }catch(error){
    status.textContent='저장된 검사 기록을 읽지 못해 연결을 보류했어. 검사 기록 파일과 브라우저 저장소를 확인해 줘.';
    labs.replaceChildren();
  }
}
function svg(result){
  const width=900,height=390,left=54,right=868,top=24,bottom=338;
  const yMax=result.maxLevel>0?result.maxLevel*1.08:1;
  const x=day=>left+(day/result.maxDay)*(right-left);
  const y=level=>bottom-(level/yMax)*(bottom-top);
  const path=points=>points.map((p,i)=>(i?'L':'M')+x(p.day).toFixed(2)+' '+y(p.level).toFixed(2)).join(' ');
  const tick=n=>nice(n);
  const tickDays=[0,Math.round(result.maxDay/4),Math.round(result.maxDay/2),Math.round(result.maxDay*3/4),Math.round(result.maxDay)];
  const grid=[0,1,2,3,4].map(i=>{
    const yy=bottom-(bottom-top)*i/4;
    return `<line x1="${left}" x2="${right}" y1="${yy}" y2="${yy}" stroke="#dfe9e5" stroke-dasharray="3 5"/><text x="${left-9}" y="${yy+4}" text-anchor="end" fill="#5a716c" font-size="12">${tick(yMax*i/4)}</text>`;
  }).join('');
  const labels=tickDays.map(day=>`<text x="${x(day)}" y="${height-13}" text-anchor="middle" fill="#5a716c" font-size="12">${day}일</text>`).join('');
  const end=x(result.weeks*7);
  const tail=`<rect x="${end}" y="${top}" width="${Math.max(0,right-end)}" height="${bottom-top}" fill="#f4f6f5"/><line x1="${end}" x2="${end}" y1="${top}" y2="${bottom}" stroke="#9caeaa" stroke-dasharray="5 5"/><text x="${Math.min(end+8,right-70)}" y="${top+16}" font-size="11" fill="#5a716c">입력 종료</text>`;
  const colors=['#007963','#7653b7'];
  const curves=result.series.map((series,i)=>`<path d="${path(series.points)}" fill="none" stroke="${colors[i]}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" ${i?'stroke-dasharray="7 5"':''}/>`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" role="img" aria-label="입력한 두 성분의 상대 노출 지수"><rect width="${width}" height="${height}" fill="white"/>${tail}${grid}${curves}${labels}<text x="${left}" y="${height-34}" fill="#516d62" font-size="12">상대 지수</text><path d="M${left} ${bottom}H${right}" stroke="#a1b8ae"/><g font-size="13" font-weight="600"><line x1="560" x2="584" y1="13" y2="13" stroke="${colors[0]}" stroke-width="3"/><text x="591" y="17" fill="#23433a">에난테이트</text><line x1="740" x2="764" y1="13" y2="13" stroke="${colors[1]}" stroke-width="3" stroke-dasharray="7 5"/><text x="771" y="17" fill="#23433a">데카노에이트</text></g></svg>`;
}
function compareSvg(series,commonEndDay){
  const width=760,height=180,left=44,right=746,top=12,bottom=146;
  const highest=Math.max(1e-9,...series.points.map(point=>Math.max(point.a,point.b)))*1.08;
  const x=day=>left+(day/commonEndDay)*(right-left);
  const y=value=>bottom-(value/highest)*(bottom-top);
  const line=field=>series.points.map((point,index)=>(index?'L':'M')+x(point.day).toFixed(2)+' '+y(point[field]).toFixed(2)).join(' ');
  return `<svg viewBox="0 0 ${width} ${height}" role="img" aria-label="${series.name}의 A와 B 상대 지수 비교"><path d="M${left} ${bottom}H${right}" stroke="#a8bbb4"/><path d="${line('a')}" fill="none" stroke="#007963" stroke-width="2.6"/><path d="${line('b')}" fill="none" stroke="#7653b7" stroke-width="2.6" stroke-dasharray="7 5"/><g fill="#516d62" font-size="12"><text x="${left}" y="${height-9}">D0</text><text x="${right}" y="${height-9}" text-anchor="end">D${nice(commonEndDay)}</text></g></svg>`;
}
function renderCompare(){
  const target=$('stackCompare');
  $('stackPinA').textContent=pinnedA?'현재 결과로 A 다시 고정':'현재 결과를 A로 고정';
  if(!pinnedA){target.innerHTML='<p>A를 고정하면 다음 계산 결과를 B로 비교할 수 있어.</p>';return}
  if(!lastConfig){target.innerHTML='<p>A가 고정됐어. 입력을 바꾸고 다시 그려줘.</p>';return}
  try{
    const comparison=LuaPlanCompare.compare(pinnedA,lastConfig);
    target.innerHTML='<p><span class="stackKey enan"></span>A 실선 · <span class="stackKey deca"></span>B 점선. 첫 입력 D0을 맞춘 같은 성분의 가상 상대 지수야. 공통 D'+nice(comparison.commonEndDay)+'까지 표시해.</p>'+comparison.series.map(series=>{
      const end=series.points.at(-1);
      return `<div class="stackCompareChart"><h4>${series.name}</h4>${compareSvg(series,comparison.commonEndDay)}<p>공통 마지막 시점 D${nice(end.day)}: A ${nice(end.a)} · B ${nice(end.b)} · 차이 ${nice(end.difference)}. 임상적 우열은 뜻하지 않아.</p></div>`;
    }).join('');
  }catch(error){target.textContent='A/B 비교 불가: '+error.message}
}
function render(result,review,curveReview){
  $('stackOutput').hidden=false;
  $('stackChart').innerHTML=svg(result);
  $('stackSummary').innerHTML=result.series.map((series,i)=>{
    const s=series.summary;
    return `<div class="stackMetric"><b><span class="stackKey ${i?'deca':'enan'}"></span>${i?'데카노에이트':'에난테이트'}</b><p>입력한 주당 양 ${nice(s.weeklyMg)} mg · 마지막 주 고점 ${nice(s.peak.level)} · 저점 ${nice(s.trough.level)}</p><p>이 수치의 단위는 상대 지수야. 실제 혈중농도는 아니야.</p></div>`;
  }).join('');
  const extremes=(points,start,end)=>{
    let low=Infinity,high=-Infinity;
    for(const point of points){
      if(point.day<start||point.day>end)continue;
      low=Math.min(low,point.level);high=Math.max(high,point.level);
    }
    return [nice(low),nice(high)];
  };
  const rows=[];
  for(let week=1;week<=result.weeks;week++){
    const start=(week-1)*7,end=week*7;
    const [aLow,aHigh]=extremes(result.series[0].points,start,end);
    const [bLow,bHigh]=extremes(result.series[1].points,start,end);
    rows.push(`<tr><th scope="row">${week}</th><td>${aLow}</td><td>${aHigh}</td><td>${bLow}</td><td>${bHigh}</td></tr>`);
  }
  $('stackTable').innerHTML='<p>입력 시작 후 주별 표본 최저·최고 상대 지수</p><table><thead><tr><th scope="col">주</th><th scope="col">에난 저점</th><th scope="col">에난 고점</th><th scope="col">데카 저점</th><th scope="col">데카 고점</th></tr></thead><tbody>'+rows.join('')+'</tbody></table>';
  const context=[];
  if(review.currentKg!==null){
    context.push(`<p>현재 체중 ${nice(review.currentKg)} kg. 입력한 주당 양을 체중으로 나누면 에난테이트 ${nice(review.components[0].mgPerKgWeek)}, 데카노에이트 ${nice(review.components[1].mgPerKgWeek)} mg/kg/주야. 두 값은 단순 산술이고 안전 구간이나 약효 비교 기준이 아니야.</p>`);
  }
  if(review.targetKg!==null){
    const sign=review.targetDifferenceKg>0?'+':'';
    const weeklySign=review.targetDifferencePerWeekKg>0?'+':'';
    context.push(`<p>목표 체중과의 차이는 ${sign}${nice(review.targetDifferenceKg)} kg. 입력한 ${result.weeks}주로 나누면 주당 ${weeklySign}${nice(review.targetDifferencePerWeekKg)} kg의 변화야. 이 계산은 실제 체중 변화나 약물 효과의 예측이 아니야.</p>`);
  }
  if(!context.length)context.push('<p>현재 체중과 목표 체중을 넣으면, 입력한 계획의 체중 대비 양과 목표 차이를 산술적으로 볼 수 있어.</p>');
  const names=['에난테이트','데카노에이트'];
  const metrics=curveReview.components.map((component,i)=>`<li><b>${names[i]}</b>: 마지막 입력은 D${nice(component.lastInputDay)}. 반복 기간이 끝나는 D${nice(curveReview.inputWindowEndDay)}의 상대 지수는 ${nice(component.indexAtWindowEnd)}. 마지막 주의 표본 고점은 첫 주의 ${nice(component.accumulationVsFirstWeek)}배, 마지막 주 표본 고점과 저점의 차이는 고점의 ${nice(component.lastWeekSwingPercent)}%야.</li>`);
  context.push('<h4>이 계획의 모델 결과</h4><ul>'+metrics.join('')+'</ul>');
  context.push('<p>입력한 모델 반감기·최고점 도달 시간은 제품과 개인에 맞게 확인되지 않았어. 위 숫자에서 약물별 안전성, 체중 증가, 혈중농도 또는 PCT 시점을 판정할 수 없어.</p>');
  $('stackReview').innerHTML=context.join('');
}
form.addEventListener('submit',event=>{
  event.preventDefault();
  if(!form.reportValidity())return;
  try{
    const config={
      weeks:read('weeks'),
      compounds:[compound('enan','테스토스테론 에난테이트'),compound('deca','난드롤론 데카노에이트')]
    };
    const result=LuaStack.simulate(config);
    const review=LuaPlanReview.summarize(config,{currentKg:optional('currentKg'),targetKg:optional('targetKg')});
    const curveReview=LuaPlanReview.inspectCurve(config,result);
    last=result;
    lastConfig=config;
    $('stackError').hidden=true;
    render(result,review,curveReview);
    renderCompare();
    renderEvidence();
  }catch(error){
    last=null;lastConfig=null;
    $('stackOutput').hidden=true;
    $('stackError').textContent=error.message;
    $('stackError').hidden=false;
    renderEvidence();
  }
});
form.addEventListener('input',()=>{
  last=null;lastConfig=null;
  $('stackLinkLabs').checked=false;
  $('stackOutput').hidden=true;
  $('stackError').hidden=true;
  renderEvidence();
});
$('stackClear').addEventListener('click',()=>{
  form.reset();
  for(const name of ['enanConcentration','enanVolume','enanFrequency','decaConcentration','decaVolume','decaFrequency']){
    form.elements.namedItem(name).value='';
  }
  last=null;lastConfig=null;pinnedA=null;
  $('stackLinkLabs').checked=false;
  $('stackOutput').hidden=true;
  $('stackError').hidden=true;
  renderEvidence();
});
$('stackLinkLabs').addEventListener('change',renderEvidence);
window.addEventListener('lualab:records-changed',()=>{$('stackLinkLabs').checked=false;renderEvidence()});
window.addEventListener('storage',event=>{if(event.key==='lualab.v1.rows'){$('stackLinkLabs').checked=false;renderEvidence()}});
$('stackPinA').addEventListener('click',()=>{
  if(!lastConfig)return;
  pinnedA=JSON.parse(JSON.stringify(lastConfig));
  $('stackCompare').innerHTML='<p>A를 고정했어. 입력값을 바꾼 뒤 다시 그리면 B와 비교해.</p>';
  $('stackPinA').textContent='현재 결과로 A 다시 고정';
});
$('stackExport').addEventListener('click',()=>{
  if(!last||!lastConfig)return;
  const [enan,deca]=last.series;
  const columns=['day','enan_relative_index','deca_relative_index','model_version','weeks',
    'enan_concentration_mg_per_ml','enan_volume_ml_per_week','enan_doses_per_week','enan_half_life_days','enan_tmax_days',
    'deca_concentration_mg_per_ml','deca_volume_ml_per_week','deca_doses_per_week','deca_half_life_days','deca_tmax_days'];
  const [a,b]=lastConfig.compounds;
  const metadata=[LuaStack.version,lastConfig.weeks,a.concentrationMgMl,a.volumeMlWeek,a.dosesPerWeek,a.halfLifeDays,a.tmaxDays,b.concentrationMgMl,b.volumeMlWeek,b.dosesPerWeek,b.halfLifeDays,b.tmaxDays];
  const lines=[columns.join(',')];
  for(let i=0;i<enan.points.length;i++){
    lines.push([enan.points[i].day,enan.points[i].level,deca.points[i].level,...metadata].join(','));
  }
  const blob=new Blob([lines.join('\n')+'\n'],{type:'text/csv;charset=utf-8'});
  const url=URL.createObjectURL(blob);
  const link=document.createElement('a');
  link.href=url;
  link.download='LuaLab-relative-exposure.csv';
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(()=>URL.revokeObjectURL(url),30000);
});
$('tabStack').addEventListener('click',show);
if(location.hash==='#stack')show();
})();
