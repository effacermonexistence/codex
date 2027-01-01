(()=>{
'use strict';
const $=s=>document.getElementById(s), io=LabIO, C=LuaCore, storeKey='lualab.v1.rows';
const esc=x=>String(x??'').replace(/[&<>"']/g,s=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[s]));
const num=n=>Number.isFinite(n)?String(Number(n.toPrecision(9))):'—';
const diff=n=>(n>0?'+':'')+num(n);
const icons={folder:'M3 7V5a1 1 0 0 1 1-1h6l2 3h8a1 1 0 0 1 1 1v11a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1ZM3 10h18',plus:'M12 4v16M4 12h16',search:'M20 20l-5-5M17 10A7 7 0 1 1 3 10a7 7 0 0 1 14 0',close:'M5 5l14 14M19 5L5 19',print:'M6 7V3h12v4M6 17H3V8h18v9h-3M6 14h12v7H6zM17 11h1'};
const icon=k=>`<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${icons[k]}"/></svg>`;
document.querySelectorAll('[data-ico]').forEach(i=>i.innerHTML=icon(i.dataset.ico));
const sampleData=()=>{
 const today=new Date(),offsets=[195,175,156,140,117,100,82,68,45,26,12,2];
 return [
 ['헤마토크릿','%',40,50,[44.1,45.5,45.1,46.6,47,46.3,47.8,49.1,48.3,47.9,46.4,46.8]],
 ['공복혈당','mg/dL',70,99,[88,93,90,95,97,90,94,102,99,96,95,92]],
 ['HDL 콜레스테롤','mg/dL',40,null,[62,60,58,61,55,52,49,53,55,54,59,58]],
 ['LDL 콜레스테롤','mg/dL',null,110,[93,101,110,104,107,112,115,117,110,116,123,117]],
 ['ALT','U/L',8,40,[20,28,25,32,29,20,27,25,27,22,23,26]],
 ['크레아티닌','mg/dL',0.7,1.3,[.92,.93,.9,.98,1,1.02,.95,.91,.97,1.05,1.02,.98]]
 ].flatMap(([name,unit,low,high,series])=>series.map((value,i)=>({date:C.day(new Date(today.getFullYear(),today.getMonth(),today.getDate()-offsets[i])),time:'08:30',name,unit,value,low,high,note:''})));
};
const sample=sampleData();
let saved=[],raw=null,blocked=false;
try{raw=localStorage.getItem(storeKey);if(raw!==null)saved=io.merge([],io.parse(raw))}
catch{blocked=true;$('warn').hidden=false;$('warn').textContent='저장소에 접근할 수 없거나 기록 형식이 달라. 기존 자료를 보호하려고 저장을 잠갔어. 원래 사용하던 브라우저와 파일에서 다시 열어 줘.'}
let demo=saved.length===0,lab=location.hash==='#repeat'||location.hash==='#lab',selected='',period=0,base=true,all=false,page=12,grouped=new Map(),rows=[],fitted=false,timer;
const pressed=(el,bool)=>el.setAttribute('aria-pressed',String(bool));
const toast=t=>{clearTimeout(timer);$('toast').textContent=t;$('toast').hidden=false;timer=setTimeout(()=>$('toast').hidden=true,3200)};
const error=e=>$('err').textContent=e.message||String(e);
const displayRange=r=>r.low==null?(r.high==null?'—':'≤ '+r.high):r.high==null?'≥ '+r.low:r.low+' – '+r.high;
const badge=r=>{const [k,label]=C.range(r);return `<span class="chip ${k}">${label}</span>`};
const stats=items=>`<div class="stats">${items.map(([label,v])=>`<div><span>${esc(label)}</span><b>${esc(v)}</b></div>`).join('')}</div>`;
const current=()=>grouped.get(selected)||[];
function commit(next,sel,msg){
 const staged=io.merge([],next),json=io.json(staged);
 if(blocked)throw Error('저장소가 잠겨 있어.');
 try{
   if(localStorage.getItem(storeKey)!==raw)throw Error('stale');
   localStorage.setItem(storeKey,json);
 }catch(e){throw Error(e.message==='stale'?'다른 창에서 기록이 바뀌었어. 새로고침한 뒤 다시 시도해 줘.':'브라우저에 저장하지 못했어. 저장 공간과 브라우저 설정을 확인해 줘.')}
 raw=json;saved=staged;$('panel').close();showData(false,sel);toast(msg);
 window.dispatchEvent(new Event('lualab:records-changed'));
}
function showData(isDemo,sel=''){
 lab=false;demo=isDemo;all=false;selected=sel;page=12;period=0;$('search').value='';$('search').hidden=true;render();
}
function render(){
 $('stack').hidden=true;pressed($('tabStack'),false);
 $('molecules').hidden=true;pressed($('tabMolecules'),false);
 $('history').hidden=true;pressed($('tabHistory'),false);
 $('recovery').hidden=true;pressed($('tabRecovery'),false);
 $('data').hidden=lab;$('lab').hidden=!lab;pressed($('tabData'),!lab);pressed($('tabLab'),lab);
 $('status').textContent=lab?'가상 실험 · 저장하지 않음':demo?'가상 검사값과 참고 범위 · 내 기록과 분리된 예시':'이 브라우저에만 저장 · 파일 관리에서 백업 가능';
 $('mine').textContent='내 기록 '+saved.length;pressed($('mine'),!demo);pressed($('sample'),demo);
 if(lab){drawLab();return}
 rows=demo?sample:saved;grouped=C.groups(rows);if(!grouped.has(selected))selected=grouped.keys().next().value||'';
 $('tag').textContent=demo?'예시 데이터  /  가상 기록 '+rows.length+'건':'내 기록  /  '+new Set(rows.map(r=>r.date)).size+'일 · '+rows.length+'건';
 $('count').textContent=grouped.size;drawSidebar();drawMain();drawTable();
}
function drawSidebar(){
 const query=$('search').value.toLowerCase().trim();
 $('series').innerHTML=[...grouped].map(([key,list],idx)=>{
  let r=list.at(-1);if(!r.name.toLowerCase().includes(query))return '';
  const tail=list.slice(-12).map(t=>t.value),lo=Math.min(...tail),hi=Math.max(...tail);
  const points=tail.map((v,i)=>[2+i*58/(tail.length-1||1),hi===lo?14:24-(v-lo)/(hi-lo)*20].join(',')).join(' ');
  return `<button class="item" data-index="${idx}" aria-pressed="${selected===key}" title="${esc(r.name)} · ${esc(r.unit)}"><span>${esc(r.name)}<small>${esc(r.unit)}</small></span><svg class="mini" width="62" height="30" viewBox="0 0 62 30"><polyline points="${points}" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round"/></svg><strong>${num(r.value)}</strong></button>`;
 }).join('')||`<p class="empty">${query?'일치하는 항목이 없어.':'아직 기록이 없어.'}</p>`;
}
$('series').onclick=e=>{const b=e.target.closest('[data-index]');if(!b)return;selected=[...grouped.keys()][+b.dataset.index];all=false;page=12;drawSidebar();drawMain();drawTable()};
$('searchBtn').onclick=()=>{const el=$('search');el.hidden=!el.hidden;el.value='';if(!el.hidden)el.focus();drawSidebar()};
$('search').oninput=drawSidebar;
function drawMain(){
 const container=$('graph'),list=current();
 if(!list.length){container.innerHTML=`<div class="empty"><h2>첫 검사 결과를 기록해 봐</h2><p>날짜, 검사명, 수치와 단위를 입력하면<br>여기에 변화가 표시돼.</p><button id="first" class="solid">기록 추가</button> <button id="firstFile" class="outline">파일 가져오기</button></div>`;$('first').onclick=()=>edit();$('firstFile').onclick=files;return}
 const data=C.history(list,period),last=list.at(-1),prior=list.at(-2),canBase=data.some(p=>p.baseline!=null);
 const band=(last.low!=null&&last.high!=null&&data.every(p=>p.r.low===last.low&&p.r.high===last.high))?[last.low,last.high]:null;
 container.innerHTML=`<div class="heading"><div class="name"><h2>${esc(last.name)}</h2>${badge(last)}</div><div class="segment">${[[30,'30일'],[90,'90일'],[180,'180일'],[0,'전체']].map(([d,t])=>`<button data-days="${d}" aria-pressed="${period===d}">${t}</button>`).join('')}</div></div>
 <div class="big"><b>${num(last.value)}</b>${esc(last.unit)}<em>${prior?'직전 대비 '+diff(last.value-prior.value):'첫 기록'}</em></div>
 <small>${last.date.replaceAll('-','. ')} &nbsp; ${last.time} · 최근 검사</small>
 <div class="legend"><span class="key">기록값</span>${band?'<span class="key bg">참고 범위</span>':''}${canBase?`<label class="key dash"><input type="checkbox" id="base" ${base?'checked':''}>직전 3회 중앙값</label>`:''}</div>
 <div id="chart" class="canvas" tabindex="0" role="group" aria-label="검사 추이. 좌우 방향키로 기록 탐색"></div>
 ${stats([['표시 기록',data.length+'건'],['최솟값',num(Math.min(...data.map(p=>p.y)))],['최댓값',num(Math.max(...data.map(p=>p.y)))],['최근 참고 범위',displayRange(last)]])}`;
 container.querySelectorAll('[data-days]').forEach(b=>b.onclick=()=>{period=+b.dataset.days;drawMain()});
 if($('base'))$('base').onchange=()=>{base=$('base').checked;drawMain()};
 plot($('chart'),data,base?data.filter(p=>p.baseline!=null).map(p=>({x:p.x,y:p.baseline})):[],band);
}
function plot(el,points,second,band,sim=null){
 const w=Math.max(210,el.clientWidth),h=el.clientHeight||230;
 const dots=sim?sim.observations:points;
 const ys=points.concat(second,dots).map(p=>p.y).concat(band||[]);
 let min=Math.min(...ys),max=Math.max(...ys),span=max-min||max*.12||1;
 const yMin=sim?0:Math.max(0,min-span*.16),yMax=sim?105:max+span*.16;
 const xMin=points[0].x,xMax=points.at(-1).x;
 const left=46,right=w-15,top=13,bottom=h-29;
 const px=x=>xMin===xMax?(left+right)/2:left+(x-xMin)/(xMax-xMin)*(right-left);
 const py=y=>bottom-(y-yMin)/(yMax-yMin)*(bottom-top);
 const d=pts=>pts.map((p,i)=>(i?'L':'M')+px(p.x).toFixed(2)+' '+py(p.y).toFixed(2)).join(' ');
 let buf=`<svg viewBox="0 0 ${w} ${h}" aria-hidden="true"><defs><linearGradient id="${el.id}fill" x1="0" x2="0" y1="0" y2="1"><stop stop-color="#24ab88" stop-opacity=".17"/><stop offset="1" stop-color="#24ab88" stop-opacity="0"/></linearGradient></defs>`;
 if(band)buf+=`<rect x="${left}" width="${right-left}" y="${py(band[1])}" height="${py(band[0])-py(band[1])}" fill="#ebf7ef"/>`;
 for(let i=0;i<=4;i++){
  const val=sim?25*i:yMin+(yMax-yMin)*i/4,y=py(val);
  buf+=`<path stroke="#dce6e1" stroke-dasharray="3 4" d="M${left} ${y}H${right}"/><text x="${left-10}" y="${y+4}" text-anchor="end">${Number(val.toPrecision(3))}</text>`;
 }
 const ticks=sim?5:xMax===xMin?1:Math.min(points.length,w<460?3:6);
 let prev=-Infinity;
 for(let i=0;i<ticks;i++){
  const p=points[Math.round((points.length-1)*i/(ticks-1||1))],x=px(p.x);
  if(i&&i<ticks-1&&(x<prev+55||x>right-55))continue;
  let label=sim?p.x:p.r.date.slice(5).replace('-','/');
  if(!sim&&xMax-xMin<86400000&&p.r.time)label=p.r.time;
  else if(!sim&&xMax-xMin>31536000000)label=p.r.date.slice(2,7).replace('-','/');
  prev=x;buf+=`<text x="${x}" y="${h-6}" text-anchor="${ticks>1&&i===ticks-1?'end':'middle'}">${label}</text>`;
 }
 if(!sim)buf+=`<path d="${d(points)} L${px(xMax)} ${bottom}H${px(xMin)}Z" fill="url(#${el.id}fill)"/>`;
 const path=(pts,c,dash='')=>`<path d="${d(pts)}" fill="none" stroke="${c}" stroke-width="${dash?2:2.8}" stroke-linejoin="round" stroke-linecap="round" stroke-dasharray="${dash}"/>`;
 if(second.length)buf+=path(second,'#806ac9','5 5')+(second.length===1?`<circle cx="${px(second[0].x)}" cy="${py(second[0].y)}" r="3" fill="#806ac9"/>`:'');
 if(!sim||fitted)buf+=path(points,'#007963');
 dots.forEach((p,i)=>{
  if(!sim&&dots.length>100&&i!==dots.length-1)return;
  const x=px(p.x),y=py(p.y),last=!sim&&i===dots.length-1;
  if(last)buf+=`<circle cx="${x}" cy="${y}" r="10" fill="#007963" opacity=".14"/>`;
  buf+=`<circle cx="${x}" cy="${y}" r="${last?5.5:4}" fill="${sim?'#ce703c':last?'#007963':'white'}" stroke="${sim||last?'#fff':'#007963'}" stroke-width="2"/>`;
 });
 el.innerHTML=buf+`<line class="cursor" x1="0" x2="0" y1="${top}" y2="${bottom}" stroke="#477e74" stroke-dasharray="3 4" opacity="0"/></svg><div class="tip" aria-live="polite" hidden></div>`;
 const tip=el.querySelector('.tip'),cursor=el.querySelector('.cursor');let active=dots.length-1;
 function inspect(i){
  active=Math.max(0,Math.min(i,dots.length-1));const p=dots[active],x=px(p.x);
  cursor.setAttribute('opacity',1);cursor.setAttribute('x1',x);cursor.setAttribute('x2',x);
  tip.innerHTML=sim?`단계 ${p.x} · 관측값 ${p.y.toFixed(2)}`:`${p.r.date} ${p.r.time}<br><b>${esc(p.y)} ${esc(p.r.unit)}</b>${base&&p.baseline!=null?'<br>직전 3회 중앙값 '+num(p.baseline):''}`;
  tip.hidden=false;tip.style.left=Math.max(0,Math.min(w-tip.offsetWidth,x>w*.6?x-tip.offsetWidth-10:x+10))+'px';
 }
 el.onpointermove=el.onpointerdown=e=>{const x=e.clientX-el.getBoundingClientRect().left;let best=0;for(let i=1;i<dots.length;i++)if(Math.abs(px(dots[i].x)-x)<Math.abs(px(dots[best].x)-x))best=i;inspect(best)};
 el.onkeydown=e=>{if(['ArrowLeft','ArrowRight'].includes(e.key)){e.preventDefault();inspect(active+(e.key==='ArrowRight'?1:-1))}else if(e.key==='Escape')el.onblur()};
 el.onfocus=()=>inspect(active);el.onpointerleave=el.onblur=()=>{tip.hidden=true;cursor.setAttribute('opacity',0)};
}

let mode='repeat',layer='both';
function drawRepeat(){
 const el=$('concept');
 el.dataset.layer=layer;
 $('pick').querySelectorAll('button').forEach(b=>pressed(b,b.dataset.layer===layer));
 const captions={
  both:['고점과 저점을 따로 보면 누적이 보여','초록색 원은 각 구간의 고점이고, 보라색 원은 다음 신호 직전의 저점이야. 두 신호는 같은 시점에 반복되지만 사라지는 속도가 달라.'],
  fast:['고점이 점차 비슷해져','초록 선은 빠르게 올라갔다가 다음 반복 전까지 크게 떨어져. 남아 있는 신호가 적어 고점의 변화는 점점 작아져.'],
  slow:['다음 신호 직전에도 많이 남아 있어','보라색 점선을 따라가 봐. 이전 신호가 충분히 줄어들기 전에 다음 신호가 더해져 저점부터 올라가. 반복이 끝나고도 천천히 줄어들어.']
 };
 const [title,tip]=captions[layer];
 $('takeaway').innerHTML='<h2>'+title+'</h2><p>'+tip+'</p>';
}
$('pick').onclick=e=>{const button=e.target.closest('[data-layer]');if(button){layer=button.dataset.layer;drawRepeat()}};
$('modeRepeat').onclick=()=>{mode='repeat';drawLab()};
$('modeFit').onclick=()=>{mode='fit';drawLab()};
function drawLab(){
 const rep=mode==='repeat';
 $('labTitle').textContent=rep?'반복과 누적':'반감기와 곡선 보정';
 $('repeatView').hidden=!rep;$('fitView').hidden=rep;
 pressed($('modeRepeat'),rep);pressed($('modeFit'),!rep);
 if(rep){drawRepeat();return}
 const a=+$('half').value,b=+$('noise').value;
 $('halfText').textContent=a.toFixed(1)+' 단계';$('noiseText').textContent=b;
 const sim=C.experiment(a,b);
 $('labGraph').innerHTML=`<div class="heading"><h2>시간에 따른 신호 세기</h2><span class="chip">가상 관측 9개</span></div>
 <div class="big"><b>${fitted?sim.best.toFixed(2):a.toFixed(1)}</b>단계 <em>${fitted?'보정한 반감기':'초기 반감기'}</em></div>
 <div class="legend"><span class="key dots">가상 관측점</span><span class="key dash">초기 곡선</span>${fitted?'<span class="key">보정 곡선</span>':''}</div>
 <div id="curve" class="canvas" tabindex="0" role="group" aria-label="가상 곡선. 좌우 방향키로 관측점 탐색"></div>
 ${stats([['초기 오차',sim.before.toFixed(2)],['보정 오차',fitted?sim.after.toFixed(2):'—'],['시간 단위','가상 단계']])}`;
 plot($('curve'),sim.fitted,sim.prior,null,sim);
 $('fitSummary').innerHTML=`<h2>${fitted?'같은 관측점에서 계산한 결과':'반감기가 짧을수록 신호가 빨리 줄어들어'}</h2><p>${fitted?'반감기를 0.5부터 5단계까지 바꿔 보면서 관측점과의 평균제곱근오차(RMSE)가 가장 작은 곡선을 골랐어. 같은 점으로 맞추고 평가했기 때문에 새로운 관측값에 대한 정확도는 알 수 없어.':'관측점은 두 단계마다 세기가 절반으로 줄어드는 가상 신호에 흔들림을 더해 만들었어. 보정 버튼을 눌러 처음 고른 곡선과 비교해 봐.'}</p>`;
}
function drawTable(printing=false){
 const list=(all?[...rows].sort((a,b)=>C.stamp(a)-C.stamp(b)):current().slice()).reverse();
 $('recTitle').innerHTML=(all?'전체 기록':'항목별 기록')+' <small>'+list.length+'건</small>';
 $('all').textContent=all?'선택 항목만':'전체 보기';
 $('compare').disabled=new Set(rows.map(r=>r.date)).size<2;
 $('print').disabled=$('all').disabled=!list.length;
 $('more').hidden=printing||list.length<=page;
 $('list').innerHTML=!list.length?'<div class="empty"><p>검사를 추가하면 날짜순으로 정리돼.</p></div>':`<div class="scroll"><table><thead><tr><th>검사일</th><th>항목</th><th>검사값</th><th>참고 범위</th><th>범위 비교</th><th class="editing"></th></tr></thead><tbody>${list.slice(0,printing?list.length:page).map(r=>`<tr><td>${r.date} <small>${r.time}</small></td><td>${esc(r.name)}${r.note?'<span class="note">'+esc(r.note)+'</span>':''}</td><td><b>${r.value}</b> <small>${esc(r.unit)}</small></td><td>${displayRange(r)}</td><td>${badge(r)}</td><td class="editing">${demo?'':`<button class="quiet" data-edit="${rows.indexOf(r)}">수정</button>`}</td></tr>`).join('')}</tbody></table></div>`;
}
function modal(title,body){
 $('box').innerHTML=`<div class="row"><h2 id="dialogTitle">${title}</h2><button class="icon" id="close" aria-label="닫기">${icon('close')}</button></div>${body}<div role="alert" id="err"></div>`;
 $('panel').setAttribute('aria-labelledby','dialogTitle');
 $('close').onclick=()=>$('panel').close();if(!$('panel').open)$('panel').showModal();
}
$('panel').onclose=()=>$('box').replaceChildren();
function edit(old){
 const options=new Map([...Object.values(io.markers),['총 테스토스테론','ng/dL'],['LH','mIU/mL'],['FSH','mIU/mL'],['유리 테스토스테론','pg/mL'],['혈색소','g/dL']]);
 saved.forEach(r=>options.set(r.name,r.unit));
 const row=old||{date:C.day(new Date()),name:'',unit:''};
 const field=(id,label,extra='')=>`<label>${label}<input name="${id}" id="f-${id}" ${extra} value="${esc(row[id])}"></label>`;
 const number='type="number" min="0" step="any" inputmode="decimal"';
 modal(old?'기록 수정':'내 기록 추가',`<p>검사표에 적힌 값과 단위를 그대로 입력해 줘. 참고 범위와 시간은 선택이야.</p>
 <form autocomplete="off" id="entry"><div class="fields">
 ${field('date','검사일','type="date" required max="'+C.day(new Date())+'"')}${field('time','채혈 시간','type="time"')}
 <label class="wide">검사명<input required name="name" id="f-name" value="${esc(row.name)}" placeholder="목록에서 선택하거나 직접 입력" list="names" maxlength="80"><datalist id="names">${[...options.keys()].map(n=>`<option value="${esc(n)}"></option>`).join('')}</datalist></label>
 ${field('value','검사값',number+' required')}${field('unit','단위','required maxlength="40" placeholder="검사표 단위 확인"')}
 ${field('low','참고 하한',number)}${field('high','참고 상한',number)}
 <label class="wide">메모<textarea rows="2" name="note" maxlength="500" placeholder="선택 사항">${esc(row.note)}</textarea></label></div>
 <div class="actions">${old?'<button type="button" class="quiet danger" id="del">삭제</button>':''}<button type="button" class="outline" id="cancel">취소</button><button class="solid" type="submit">저장</button></div></form>`);
 $('f-name').oninput=()=>{if(!old)$('f-unit').value=options.get($('f-name').value)||''};
 $('cancel').onclick=$('close').onclick;
 $('entry').onsubmit=e=>{
  e.preventDefault();
  try{
   const r=io.clean(Object.fromEntries(new FormData(e.target)));
   const others=saved.filter(item=>item!==old),next=io.merge(others,[r]);
   if(next.length===others.length)throw Error('이미 같은 기록이 있어.');
   commit(next,C.key(r),'내 기록에 저장했어.');
  }catch(err){error(err)}
 };
 if(old)$('del').onclick=()=>{
  modal('기록을 삭제할까?',`<p>${old.date} ${old.time} · ${esc(old.name)} · ${old.value} ${esc(old.unit)}</p><p>이 기록 한 건이 브라우저에서 삭제돼.</p><div class="actions"><button class="outline" id="back">취소</button><button class="solid" id="sure">이 기록 삭제</button></div>`);
  $('back').onclick=()=>edit(old);$('sure').onclick=()=>{try{commit(saved.filter(r=>r!==old),selected,'기록을 삭제했어.')}catch(err){error(err)}};
 };
}
function saveFile(name,data,type){
 const a=document.createElement('a'),url=URL.createObjectURL(new Blob([data],{type}));
 a.href=url;a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
}
function files(){
 modal('파일 관리',`<h3>내 기록 ${saved.length}건</h3><p>기록은 이 파일을 여는 브라우저에 저장돼. 브라우저 데이터를 지우거나 파일을 옮기기 전에 JSON으로 백업해 줘. 백업 파일은 암호화되지 않아.</p>
 <div class="actions"><button class="outline" id="csv">CSV 내보내기</button><button class="solid" id="backup">JSON 백업</button></div>
 <h3>파일 가져오기</h3><p>LuaLab CSV · JSON 또는 Bench v9 JSON을 지원해. 파일 내용은 이 기기에서만 읽어. 예시 데이터는 저장하거나 내보내지 않아.</p>
 <input type="file" id="file" aria-label="가져올 검사 파일" accept=".csv,.json"><button class="quiet" id="template">빈 CSV 양식 받기</button>
 <div id="preview"></div>`);
 $('csv').disabled=$('backup').disabled=!saved.length;
 $('csv').onclick=()=>saveFile('LuaLab-'+C.day(new Date())+'.csv',io.csv(saved),'text/csv;charset=utf-8');
 $('backup').onclick=()=>saveFile('LuaLab-'+C.day(new Date())+'.json',io.json(saved),'application/json');
 $('template').onclick=()=>saveFile('LuaLab-template.csv',io.csv([]),'text/csv;charset=utf-8');
 $('file').onchange=async e=>{
  const input=e.target,file=input.files[0];$('err').textContent='';$('preview').innerHTML='';if(!file)return;
  try{
   if(file.size>16*1024*1024)throw Error('16MB 이하 파일을 골라 줘.');
   const src=await file.text();if(input!==$('file')||file!==input.files[0])return;
   const incoming=io.parse(src),merged=io.merge(saved,incoming),delta=merged.length-saved.length;
   if(!incoming.length)throw Error('파일에 검사 기록이 없어.');
   const bench=/^\s*\{/.test(src)&&Array.isArray(JSON.parse(src).labs);
   $('preview').innerHTML=`<div class="notice">${bench?'Bench v9 활성 프로필의 혈액검사 13종만 지원해. 다른 프로필, 활력징후와 메모는 제외했어. 현지 시간으로 표시한 날짜와 항목별 기본 단위를 원본 검사표와 대조해 줘.':'검사명, 날짜, 단위를 확인해 줘.'}</div><h3>추가 ${delta}건 · 중복 ${incoming.length-delta}건</h3>
   <div class="preview"><table><thead><tr><th>검사일</th><th>항목</th><th>검사값</th><th>참고 범위</th></tr></thead><tbody>${incoming.map(r=>`<tr><td>${r.date} ${r.time}</td><td>${esc(r.name)}</td><td>${r.value} ${esc(r.unit)}</td><td>${displayRange(r)}</td></tr>`).join('')}</tbody></table></div>
   <div class="actions"><button class="solid" id="apply" ${delta?'':'disabled'}>내 기록에 ${delta}건 추가</button></div>`;
   $('apply').onclick=()=>{try{commit(merged,C.key(incoming[0]),delta+'건을 추가했어.')}catch(err){error(err)}};
  }catch(err){if(input===$('file')&&file===input.files[0])error(err)}
 };
}
$('compare').onclick=()=>{
 const days=[...new Set(rows.map(r=>r.date))].sort().reverse();
 const options=days.map(d=>`<option>${d}</option>`).join('');
 modal((demo?'예시 · ':'내 기록 · ')+'검사일 비교',`<p>두 날짜에 같은 단위로 한 번씩 기록한 항목의 차이를 계산해. 여러 번 측정했거나 한쪽에만 있으면 변화량은 비워 둬.</p>
 <div class="fields"><label>기준일<select id="from">${options}</select></label><label>비교일<select id="to">${options}</select></label></div><div class="scroll" id="comp"></div>`);
 $('from').value=days[1];
 const values=rs=>rs.map(r=>esc(r.value)+(rs.length>1?' ('+(r.time||'시간 미상')+')':'')).join('<br>')||'—';
 function refresh(){
  $('err').textContent='';$('comp').textContent='';
  try{
   const pairs=C.compare(rows,$('from').value,$('to').value);
   $('comp').innerHTML=`<table><thead><tr><th>항목</th><th>기준일</th><th>비교일</th><th>변화량</th></tr></thead><tbody>${pairs.map(r=>`<tr><td>${esc(r.name)} <small>${esc(r.unit)}</small></td><td>${values(r.a)}</td><td>${values(r.b)}</td><td><b>${r.delta===null?'—':diff(r.delta)}</b></td></tr>`).join('')}</tbody></table>`
  }catch(err){error(err)}
 }
 $('from').onchange=$('to').onchange=refresh;refresh();
};

$('list').onclick=e=>{const b=e.target.closest('[data-edit]');if(b&&!demo)edit(saved[+b.dataset.edit])};
$('tabData').onclick=()=>{history.replaceState(null,'','#data');lab=false;render()};$('tabLab').onclick=()=>{history.replaceState(null,'','#lab');lab=true;render()};
$('mine').onclick=()=>showData(false);$('sample').onclick=()=>showData(true);
$('add').onclick=()=>edit();$('io').onclick=files;
$('more').onclick=()=>{page+=30;drawTable()};$('all').onclick=()=>{all=!all;page=12;drawTable()};
$('print').onclick=()=>window.print();window.onbeforeprint=()=>drawTable(true);window.onafterprint=()=>drawTable();
$('half').oninput=$('noise').oninput=()=>{fitted=false;drawLab()};$('fit').onclick=()=>{fitted=true;drawLab()};
$('reset').onclick=()=>{$('half').value='3.5';$('noise').value='4';fitted=false;drawLab()};
window.addEventListener('storage',e=>{if(e.key===storeKey||e.key===null){$('warn').hidden=false;$('warn').textContent='다른 창에서 저장소가 바뀌었어. 새로고침해서 최신 기록을 확인해 줘.'}});
let anim;
window.onresize=()=>{if(!$('recovery').hidden||!$('stack').hidden||!$('history').hidden)return;cancelAnimationFrame(anim);anim=requestAnimationFrame(()=>lab?drawLab():drawMain())};
render();
})();
