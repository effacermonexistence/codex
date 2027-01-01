(()=>{
'use strict';
const $=id=>document.getElementById(id);
const M=globalThis.LuaMoleculeCore,canvas=$('molCanvas'),ctx=canvas.getContext('2d');
let chosen='testosterone',familyFilter='all',atomIndex=0,showH=false,yaw=-.5,pitch=.25,zoom=1,hotspots=[],drag=null;
const colors={C:'#99bcc4',O:'#ff736f',H:'#f7f3e9',N:'#84a8ff',F:'#b0e69c',S:'#ffcf70',Cl:'#72cc8d'};
const darkColors={C:'#395a69',O:'#a13842',H:'#7f8580',N:'#344f9a',F:'#4a8555',S:'#ad762c',Cl:'#397851'};
const esc=value=>String(value).replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]));
const selected=()=>M.get(chosen);
function view(){
 history.replaceState(null,'','#molecules');
 for(const id of ['data','lab','stack','history','recovery'])$(id).hidden=true;
 $('molecules').hidden=false;
 for(const id of ['tabData','tabLab','tabStack','tabHistory','tabRecovery','tabMolecules'])$(id).setAttribute('aria-pressed',String(id==='tabMolecules'));
 $('status').textContent='PubChem 3D 분자 사전 · 오프라인 열람 · 개인별 약물 용량 산출 없음';
 render();
}
function list(){
 const query=$('molSearch').value.trim().toLowerCase();
 const list=$('molList');list.replaceChildren();
 for(const row of M.entries){
  if(familyFilter!=='all'&&row.parent!==familyFilter)continue;
  if(query&&!`${row.name} ${row.formula} ${row.id} ${row.kind} ${row.aliases.join(' ')}`.toLowerCase().includes(query))continue;
  const button=document.createElement('button');button.type='button';button.className='molItem';button.setAttribute('aria-pressed',String(row.id===chosen));
  const title=document.createElement('b');title.textContent=row.name;
  const sub=document.createElement('small');sub.textContent=row.formula+' · '+row.kind+(row.aliases.length?' · '+row.aliases.slice(0,2).join(', '):'');
  button.append(title,sub);button.addEventListener('click',()=>choose(row.id));list.append(button);
 }
 if(!list.children.length)list.textContent='일치하는 분자가 없어.';
}
function choose(id){
 chosen=id;atomIndex=0;zoom=1;yaw=-.5;pitch=.25;
 const row=selected(),partner=M.entries.find(item=>item.parent===row.parent&&item.id!==id&&item.kind==='기본 분자')||M.entries.find(item=>item.parent===row.parent&&item.id!==id);
 $('molCompareWith').value=partner?.id||M.entries.find(item=>item.id!==id).id;
 render();
}
function render(){
 const row=selected(),info=M.summary(row);
 if($('molCompareWith').value===chosen)$('molCompareWith').value=M.entries.find(item=>item.parent===row.parent&&item.id!==chosen)?.id||M.entries.find(item=>item.id!==chosen).id;
 $('molFamily').textContent=M.families[row.parent]+' · '+row.kind;
 $('molName').textContent=row.name;
 $('molFormula').textContent=row.formula+' · '+row.mass+' g/mol · PubChem CID '+row.cid;
 $('molLesson').textContent=M.lessons[row.id];
 $('molSource').href='https://pubchem.ncbi.nlm.nih.gov/compound/'+row.cid;
 $('molCanvas').setAttribute('aria-label',row.name+'의 3D 분자 모형. 드래그해서 회전하거나 원자 목록에서 선택할 수 있어.');
 $('molSummary').textContent=`${info.atoms}개 원자 · ${Object.entries(info.counts).map(([element,count])=>M.elementNames[element]+' '+count).join(', ')} · 고리 전체 ${info.rings}개 · 탄소 사이 이중결합 ${info.doubleCC}개`;
 const legend=$('molLegend');legend.replaceChildren();
 for(const element of Object.keys(info.counts)){
  const item=document.createElement('span'),swatch=document.createElement('i');
  swatch.style.backgroundColor=colors[element];
  item.append(swatch,document.createTextNode(' '+M.elementNames[element]+' '+element));legend.append(item);
 }
 const selector=$('molAtomList');selector.replaceChildren();
 row.atoms.forEach(([element],index)=>selector.add(new Option((index+1)+'번 '+M.elementNames[element],String(index))));
 selector.value=String(atomIndex);
 list();atom();comparison();draw();
}
function atom(){
 const row=selected(),element=row.atoms[atomIndex][0],shells=M.shells[element];
 const svg=['<svg viewBox="0 0 140 140" role="img" aria-label="중성 '+element+' 원자의 전자껍질 모형">'];
 shells.forEach((count,shell)=>{
  const radius=shells.length===3?[23,43,61][shell]:[32,55][shell];
  svg.push('<circle cx="70" cy="70" r="'+radius+'" fill="none" stroke="#96b5a8" stroke-width="1.4"/>');
  for(let i=0;i<count;i++){
   const angle=-Math.PI/2+i*2*Math.PI/count;
   svg.push('<circle cx="'+(70+radius*Math.cos(angle)).toFixed(2)+'" cy="'+(70+radius*Math.sin(angle)).toFixed(2)+'" r="4.2" fill="#006b57"/>');
  }
 });
 svg.push('<circle cx="70" cy="70" r="13" fill="#103f37"/><text x="70" y="75" text-anchor="middle" fill="white" font-size="13">'+element+'</text></svg>');
 const attached=row.bonds.filter(([a,b])=>a===atomIndex||b===atomIndex);
 const title=M.elementNames[element];
 $('molAtomInfo').innerHTML=svg.join('')+'<div><b>'+title+' '+element+'</b><small>중성 원자 전자 '+M.atomic[element]+'개 · 껍질 '+shells.join(' + ')+'</small><small>이 분자 그림에서 다른 원자와 연결 '+attached.length+'곳</small><small>전자는 분자 전체에 공유되거나 퍼질 수 있어. 이 원자 그림은 전자구름의 실제 위치가 아닌 입문용 모형이야.</small></div>';
 draw();
}
function comparison(){
 const info=M.compare(chosen,$('molCompareWith').value);
 const line=(name,a,b)=>'<div><small>'+name+'</small><strong>'+esc(a)+' → '+esc(b)+'</strong></div>';
 const atomDelta=Object.entries(info.delta).map(([symbol,count])=>symbol+' '+(count>=0?'+':'')+count).join(' · ');
 $('molComparison').innerHTML='<div class="molFacts">'+line('분자식',info.a.formula,info.b.formula)+line('원자 개수 차이',atomDelta,
  '비교 분자 − 현재 분자')+line('탄소 간 이중결합',info.sa.doubleCC+'개',info.sb.doubleCC+'개')+line('고리',info.sa.rings+'개',info.sb.rings+'개')+'</div><p class="molCompareText">'+esc(info.explanation)+'</p>';
}
function project(){
 const row=selected(),width=canvas.clientWidth,height=canvas.clientHeight;
 const center=[0,1,2].map(k=>row.atoms.reduce((sum,a)=>sum+a[k+1],0)/row.atoms.length);
 const rotated=row.atoms.map(([symbol,x,y,z])=>{
  x-=center[0];y-=center[1];z-=center[2];
  const xx=x*Math.cos(yaw)+z*Math.sin(yaw),zz=-x*Math.sin(yaw)+z*Math.cos(yaw);
  return {symbol,x:xx,y:y*Math.cos(pitch)-zz*Math.sin(pitch),z:y*Math.sin(pitch)+zz*Math.cos(pitch)};
 });
 const span=Math.max(...rotated.map(p=>Math.hypot(p.x,p.y)))*2||1;
 const scale=Math.min(width*.85,height*.85)/span*zoom*1.25;
 return rotated.map(p=>({...p,x:width/2+p.x*scale,y:height/2-p.y*scale}));
}
function draw(){
 if($('molecules').hidden)return;
 const width=canvas.clientWidth,height=canvas.clientHeight;
 if(width<1||height<1)return;
 const dpr=Math.min(window.devicePixelRatio||1,2);
 canvas.width=Math.round(width*dpr);canvas.height=Math.round(height*dpr);ctx.setTransform(dpr,0,0,dpr,0,0);ctx.clearRect(0,0,width,height);
 const row=selected(),points=project();hotspots=[];
 const objects=[];
 for(const [a,b,order] of row.bonds){
  if(!showH&&(row.atoms[a][0]==='H'||row.atoms[b][0]==='H'))continue;
  objects.push({z:(points[a].z+points[b].z)/2,kind:'bond',a,b,order});
 }
 for(let index=0;index<points.length;index++){
  if(!showH&&row.atoms[index][0]==='H')continue;
  objects.push({z:points[index].z,kind:'atom',index});
 }
 objects.sort((a,b)=>a.z-b.z);
 for(const object of objects){
  if(object.kind==='bond'){
   const a=points[object.a],b=points[object.b],dx=b.x-a.x,dy=b.y-a.y,len=Math.hypot(dx,dy)||1;
   ctx.strokeStyle='#a8c7c8';ctx.lineWidth=object.order===1?2.8:1.8;ctx.lineCap='round';
   const steps=object.order===1?[0]:object.order===3?[-4,0,4]:[-3.2,3.2];
   for(const offset of steps){ctx.beginPath();ctx.moveTo(a.x-dy/len*offset,a.y+dx/len*offset);ctx.lineTo(b.x-dy/len*offset,b.y+dx/len*offset);ctx.stroke()}
  }else{
   const p=points[object.index],radius=p.symbol==='H'?4.7:p.symbol==='O'?8.5:7.4;
   const gradient=ctx.createRadialGradient(p.x-2.2,p.y-3,1,p.x,p.y,radius);
   gradient.addColorStop(0,'#ffffff');gradient.addColorStop(.28,colors[p.symbol]);gradient.addColorStop(1,darkColors[p.symbol]);
   ctx.fillStyle=gradient;ctx.beginPath();ctx.arc(p.x,p.y,radius,0,2*Math.PI);ctx.fill();
   if(object.index===atomIndex){ctx.strokeStyle='#e5ff8c';ctx.lineWidth=2.3;ctx.beginPath();ctx.arc(p.x,p.y,radius+4,0,2*Math.PI);ctx.stroke()}
   hotspots.push({index:object.index,x:p.x,y:p.y,r:Math.max(radius+5,12),z:p.z});
  }
 }
}
function decay(){
 const h=Number($('molHalfLife').value),t=Number($('molElapsed').value),remain=M.remaining(h,t);
 $('molHalfLifeText').textContent=h+'일';$('molElapsedText').textContent=t+'일';
 $('molRemaining').innerHTML=(remain*100).toFixed(2)+'%<small>처음 신호 대비 · 가정 모델</small>';
 const W=640,H=170,left=34,right=625,top=12,bottom=139;
 const x=v=>left+(right-left)*v/90,y=v=>bottom-(bottom-top)*v;
 const path=Array.from({length:181},(_,i)=>[i/2,M.remaining(h,i/2)]).map(([day,v],i)=>(i?'L':'M')+x(day).toFixed(2)+' '+y(v).toFixed(2)).join(' ');
 const px=x(t),py=y(remain);
 $('molDecayGraph').innerHTML='<svg viewBox="0 0 '+W+' '+H+'" aria-hidden="true"><line x1="'+left+'" x2="'+right+'" y1="'+bottom+'" y2="'+bottom+'" stroke="#9ab8ae"/><line x1="'+left+'" x2="'+left+'" y1="'+top+'" y2="'+bottom+'" stroke="#9ab8ae"/><path d="'+path+'" fill="none" stroke="#007963" stroke-width="3"/><line x1="'+px+'" x2="'+px+'" y1="'+py+'" y2="'+bottom+'" stroke="#7562bd" stroke-dasharray="4 4"/><circle cx="'+px+'" cy="'+py+'" r="5" fill="#7562bd"/><text x="'+left+'" y="163" font-size="12">0일</text><text x="'+(right-32)+'" y="163" font-size="12">90일</text><text x="40" y="25" font-size="12">100%</text></svg>';
 $('molDecayGraph').setAttribute('aria-label','가정한 반감기 '+h+'일, 경과 '+t+'일의 신호가 처음의 '+(remain*100).toFixed(2)+'%인 지수 감소 곡선');
}
for(const [id,name] of Object.entries({all:'전체',...M.families})){
 const button=document.createElement('button');button.type='button';button.dataset.molFamily=id;button.textContent=name;
 button.setAttribute('aria-pressed',String(id==='all'));$('molFamilyFilters').append(button);
}
for(const row of M.entries){const option=new Option(row.name,row.id);$('molCompareWith').add(option)}
$('molCompareWith').value='nandrolone';
$('tabMolecules').addEventListener('click',view);
$('molSearch').addEventListener('input',list);
document.querySelectorAll('[data-mol-family]').forEach(button=>button.addEventListener('click',()=>{
 familyFilter=button.dataset.molFamily;$('molSearch').value='';
 document.querySelectorAll('[data-mol-family]').forEach(item=>item.setAttribute('aria-pressed',String(item===button)));
 if(familyFilter!=='all'&&selected().parent!==familyFilter)choose(M.entries.find(row=>row.parent===familyFilter).id);
 else render();
}));
$('molCompareWith').addEventListener('change',comparison);
$('molAtomList').addEventListener('change',event=>{atomIndex=Number(event.target.value);atom()});
$('molHydrogens').addEventListener('click',()=>{showH=!showH;$('molHydrogens').setAttribute('aria-pressed',String(showH));$('molHydrogens').textContent=showH?'수소 숨기기':'수소 보이기';draw()});
$('molReset').addEventListener('click',()=>{yaw=-.5;pitch=.25;zoom=1;draw()});
$('molZoomIn').addEventListener('click',()=>{zoom=Math.min(2.3,zoom*1.2);draw()});
$('molZoomOut').addEventListener('click',()=>{zoom=Math.max(.55,zoom/1.2);draw()});
canvas.addEventListener('pointerdown',event=>{canvas.setPointerCapture(event.pointerId);drag={x:event.clientX,y:event.clientY,moved:0}});
canvas.addEventListener('pointermove',event=>{
 if(!drag)return;
 const dx=event.clientX-drag.x,dy=event.clientY-drag.y;drag.moved+=Math.abs(dx)+Math.abs(dy);
 yaw+=dx*.008;pitch=Math.max(-1.3,Math.min(1.3,pitch+dy*.008));drag.x=event.clientX;drag.y=event.clientY;draw();
});
canvas.addEventListener('pointerup',event=>{
 if(!drag)return;
 const click=drag.moved<7;drag=null;if(!click)return;
 const rect=canvas.getBoundingClientRect(),x=event.clientX-rect.left,y=event.clientY-rect.top;
 const hit=hotspots.filter(p=>Math.hypot(x-p.x,y-p.y)<p.r).sort((a,b)=>b.z-a.z)[0];
 if(hit){atomIndex=hit.index;$('molAtomList').value=String(hit.index);atom()}
});
canvas.addEventListener('pointercancel',()=>{drag=null});
for(const id of ['molHalfLife','molElapsed'])$(id).addEventListener('input',decay);
$('molGoStack').addEventListener('click',()=>$('tabStack').click());
window.addEventListener('resize',()=>{if(!$('molecules').hidden)draw()});
decay();
if(location.hash==='#molecules')view();
})();
