(()=>{
'use strict';
// All choices describe a document. No choice is a prescription or inferred exposure.
const fields=[
 ['base','계획에 적힌 주성분',{unknown:'미기재',none:'없음',te:'테스토스테론 E',pair:'테스토스테론 E + 난드롤론 데카노에이트',other:'그 외 조합'}],
 ['weeks','주성분 사용 기간',null],
 ['hcg','hCG',{unknown:'미기재',none:'없음',pause:'휴지기 포함',continuous:'연속 사용',listed:'포함'}],
 ['ai','아로마타제 억제제',{unknown:'미기재',none:'없음',routine:'예방적 사용',conditional:'증상·검사에 따라 사용'}],
 ['pct','중단 후 약물 요법(PCT)',{unknown:'미기재',none:'없음',short:'단기 계획',fixed:'정해진 기간',listed:'포함'}],
 ['cab','카버골린',{unknown:'미기재',none:'없음',backup:'대안에 포함',listed:'포함'}]
];
const sources={
 cycling:['사이클과 병용의 위험 · NHS','https://www.nhs.uk/conditions/anabolic-steroid-misuse/'],
 body:['체성분과 측정 한계 · OMA','https://pmc.ncbi.nlm.nih.gov/articles/PMC10661987/'],
 mass:['남성 79명 체성분 추적 · 2026','https://pubmed.ncbi.nlm.nih.gov/41915785/'],
 recovery:['호르몬과 정자 생성 · HAARLEM','https://academic.oup.com/humrep/article/36/4/880/6129954'],
 pct:['중단 후 회복과 약물 근거 · Society for Endocrinology','https://pubmed.ncbi.nlm.nih.gov/42696286/'],
 breast:['남성 유방 증상 평가 · EAA','https://pubmed.ncbi.nlm.nih.gov/31099174/'],
 cab:['카버골린 허가사항 · FDA','https://www.accessdata.fda.gov/drugsatfda_docs/label/2025/020664s016lbl.pdf'],
 check:['건강 점검 · NSW Health','https://www.health.nsw.gov.au/aod/Pages/pied-harm-min-quick-guide.aspx'],
 hormone:['남성 호르몬 검사 해석 · Endocrine Society','https://www.endocrine.org/patient-engagement/endocrine-library/hypogonadism'],
 gi:['장염과 탈수 증상 · NIDDK','https://www.niddk.nih.gov/health-information/digestive-diseases/viral-gastroenteritis/symptoms-causes'],
 urgent:['응급 증상 · 미국심장협회','https://www.heart.org/en/health-topics/heart-attack/warning-signs-of-a-heart-attack']
};
const sample=()=>({
 goal:'body_mass',pace:'unspecified',weight:63,target:72,height:170,age:25,sex:'male',training:'untrained',
 fat:15,fatHigh:20,fatKind:'assumed',targetFat:11,reps:6,prior:20,exercise:'pullup',illness:'recent',use:'unknown',
 a:{base:'pair',weeks:16,hcg:'pause',ai:'routine',pct:'short',cab:'unknown'},
 b:{base:'te',weeks:12,hcg:'continuous',ai:'conditional',pct:'fixed',cab:'backup'}
});
const goalNames={body_mass:'체중 변화',lean_mass:'제지방량 변화',strength:'운동 수행 변화'};
const paces={fast:'적극 · 더 자주 측정',balanced:'균형 · 주간 비교',conservative:'마일드 · 여러 주 추세',unspecified:'미지정'};
const sexLabels={male:'남성',female:'여성',other:'기타',unknown:'성별 미기재'};
const trainingLabels={trained:'근력 운동 중',untrained:'최근 근력 운동 중단',unknown:'훈련 상태 미기재'};
const useLabels={unknown:'실제 사용 여부 미확인',no:'사용 전',current:'사용 중이라고 기록',past:'과거 사용이라고 기록'};
const moves={pullup:'맨몸 턱걸이',dip:'맨몸 딥스',pushup:'팔굽혀펴기',other:'동일 조건 운동'};
function pick(options,k,def){
 const key=k??def;
 if(!Object.hasOwn(options,key))throw new Error('선택값을 확인해 줘.');
 return options[key];
}
function num(v,lo,hi,label,int=false){
 if(v==null)return null;
 if(!Number.isFinite(v)||v<lo||v>hi||(int&&!Number.isInteger(v)))throw new Error(label+' 입력 범위를 확인해 줘.');
 return v;
}
function plan(raw){
 const out={};
 for(const [key,label,options] of fields){
  if(key==='weeks'&&raw?.base==='none'&&raw?.weeks!=null)throw new Error('주성분이 없는 안에는 주성분 사용 기간을 입력할 수 없어.');
  out[key]=options?pick(options,raw?.[key],'unknown'):num(raw?.[key],1,520,label,true);
 }
 return out;
}
function clean(input){
 const d={};
 for(const [key,lo,hi,label,int] of [
 ['weight',1,1000,'현재 체중'],['target',1,1000,'목표 체중'],['height',1,300,'키'],['age',0,130,'나이',true],
 ['fat',0,99.99,'현재 체지방률'],['fatHigh',0,99.99,'현재 체지방률 상한'],['targetFat',0,99.99,'목표 체지방률'],
 ['reps',0,1000,'현재 횟수',true],['prior',1,1000,'과거 횟수',true]]){
  d[key]=num(input[key],lo,hi,label,int);
 }
 if(d.fatHigh!==null&&(d.fat===null||d.fat>d.fatHigh))throw new Error('현재 체지방률의 하한과 상한을 작은 값부터 적어 줘.');
 if(d.fat!==null&&input.fatKind==='measured'&&d.fatHigh!==null)throw new Error('측정값은 한 칸만 입력해 줘. 범위는 가정으로 표시할 수 있어.');
 if((d.reps===null)!==(d.prior===null))throw new Error('같은 운동의 현재 횟수와 비교할 과거 횟수를 함께 적어 줘.');
 const options={goal:goalNames,pace:paces,sex:sexLabels,training:trainingLabels,use:useLabels,exercise:moves,
  fatKind:{assumed:'가정',measured:'직접 입력한 측정값'},illness:{unknown:'미확인',recent:'최근 장염·체중 감소',active:'장염 증상 지속',none:'해당 없음'}};
 for(const [k,table] of Object.entries(options))d[k]=pick(table,input[k],({pace:'unspecified',exercise:'other',fatKind:'assumed'})[k]??'unknown');
 if(d.weight===null&&input.goal!=='strength')throw new Error('현재 체중을 입력해 줘.');
 if(input.goal==='strength'&&d.reps===null)throw new Error('운동 수행을 비교하려면 같은 운동의 현재와 과거 횟수를 적어 줘.');
 return d;
}
const fmt=x=>Number(x.toFixed(2)).toString();
const signed=x=>(Number(x.toFixed(2))>0?'+':'')+fmt(x);
const range=(pair,sign=false)=>pair.map(sign?signed:fmt).filter((x,i,a)=>a.indexOf(x)===i).join(' ~ ');
function stats(d){
 const kgDiff=d.target!==null&&d.weight!==null?d.target-d.weight:null;
 const current=d.weight!==null&&d.fat!==null?[d.weight*(1-(d.fatHigh??d.fat)/100),d.weight*(1-d.fat/100)]:null;
 const target=d.target!==null&&d.targetFat!==null?d.target*(1-d.targetFat/100):null;
 const delta=current&&target!==null?[target-current[1],target-current[0]]:null;
 const fatDelta=delta?[kgDiff-delta[1],kgDiff-delta[0]]:null;
 const ffmi=target!==null&&d.height!==null?target/(d.height/100)**2:null;
 const reps=d.reps===null?null:{change:d.reps-d.prior,percent:d.reps*100/d.prior};
 return {kgDiff,current,target,delta,fatDelta,ffmi,reps};
}
function review(input){
 const a=plan(input.a),b=plan(input.b),rows=[];
 for(const [key,label,options] of fields){
  const values=[input.a?.[key],input.b?.[key]];
  if(values.every(v=>v==null||v==='unknown'))continue;
  if(key!=='weeks'&&values.every(v=>v==='none'||v==null||v==='unknown'))continue;
  const notes={
   base:'성분 수로 유지될 근육량이나 부작용 확률을 매길 수 없어. 외부 안드로겐은 단독으로도 자체 호르몬 분비와 정자 생성을 억제할 수 있어.',
   weeks:'기간만으로 개인의 호르몬 회복일이나 안전한 재개 시점을 정할 수 없어.',
   hcg:'고환을 약물로 자극하는 동안의 검사값만으로 자체 분비가 회복됐다고 판단할 수 없어. 지속 사용의 장기 회복 이점도 확립되지 않았어.',
   ai:'유두 통증이나 멍울은 원인 확인이 우선이야. 증상이나 에스트라디올 수치 하나로 억제제나 타목시펜을 스스로 추가할 근거는 부족해.',
   pct:'달력에 맞춘 PCT가 장기 회복을 보장한다는 근거가 부족해. 반감기 계산으로 호르몬 분비와 생식 기능의 회복일을 정할 수도 없어.',
   cab:'카버골린 보유 여부로 다른 약의 안전성을 판단할 수 없어. 고프로락틴혈증에 쓰는 처방약이며 심장 판막 이상과 기립성 저혈압을 확인해야 해.'
  };
  const refs={base:'recovery',weeks:'recovery',hcg:'pct',ai:'breast',pct:'pct',cab:'cab'};
  const show=v=>options?v:v===null?'미기재':v+'주';
  let diff='';
  if(key==='weeks'&&a.weeks!==null&&b.weeks!==null){
   const gap=b.weeks-a.weeks;
   diff=gap===0?'두 기간은 같아. ':'수정안이 '+Math.abs(gap)+'주 '+(gap<0?'짧아. ':'길어. ');
  }
  if(key==='base'&&values.includes('pair')&&values.includes('te'))diff='두 문서의 차이는 난드롤론 포함 여부야. ';
  if(key==='hcg'&&values.includes('continuous')&&values.includes('pause'))diff='휴지기를 없애면 장기 회복이 더 좋다는 결론은 내릴 수 없어. ';
  if(key==='hcg'&&diff)notes.hcg='약물로 자극하는 동안의 수치만으로 자체 분비 회복을 확인할 수 없어.';
  rows.push([label,show(a[key]),show(b[key]),diff+notes[key],refs[key]]);
 }
 return rows;
}
function build(input){
 const d=clean(input),s=stats(d),rows=review(input);
 const gi=['recent','active'].includes(input.illness),active=input.illness==='active',off=input.training==='untrained';
 const risk=rows.length>0||['current','past'].includes(input.use);
 const tiles=[],numbers=[],actions=[],notes=[],scenarios=[];
 if(s.delta&&d.fatHigh!==null&&d.fatHigh!==d.fat){
  for(const [i,pct] of [d.fat,d.fatHigh].entries()){
   const change=s.delta[i];
   scenarios.push([fmt(pct)+'%',fmt(s.current[1-i])+' kg',signed(change)+' kg',signed(s.kgDiff-change)+' kg']);
  }
 }
 const summary=[d.age!==null?d.age+'세':null,d.sex,d.height!==null?fmt(d.height)+' cm':null,d.training,d.use].filter(Boolean).join(' · ');
 const headline=active?'증상이 이어지면 진료와 수분 회복을 우선해':gi?'장염 뒤 체중을 다시 확인하는 게 첫 단계야':off?'운동을 쉬기 전과 지금의 기록을 구분해':input.goal==='strength'?'같은 동작과 조건에서 반복 횟수를 비교해':s.delta?'체중과 제지방 목표를 따로 추적해':'같은 조건에서 잰 체중으로 출발점을 잡아';
 if(input.goal==='lean_mass'&&!s.current)notes.push('지금은 체중만으로 제지방량을 추정하기 어려워. 같은 방식으로 잰 체지방률을 추가해.');
 if(gi)notes.push('최근 장염과 체중 감소가 기록됐어. 수분과 식사량이 달라진 동안의 체중 한 번으로 근육 손실량을 구분하기 어려워. 회복 후의 평균을 기준으로 목표 차이를 다시 계산해.');
 if(off&&s.reps)notes.push('휴식 후 운동 기록이 회복되면 재훈련의 영향도 섞여. 이후 변화 전부를 약물 효과로 돌릴 수 없어.');
 if(rows.length)notes.push('판단 기준은 중단 후 유지되는 체성분과 건강 회복이야. 이 자료로는 어느 안이 더 유리한지 알 수 없어. 이 계획으로 시작하거나 보조약을 임의로 추가하는 건 권하지 않아.');
 if(gi&&s.kgDiff!==null&&s.kgDiff>0)notes.push('회복 뒤 기준 체중이 1kg 올라갈 때마다 같은 목표까지의 체중 차이는 1kg씩 줄어. 회복 전 체중으로 증량 계획을 고정할 이유가 없어.');
 if(s.kgDiff!==null){
  tiles.push(['목표까지 체중 차이',signed(s.kgDiff)+' kg',fmt(d.weight)+' → '+fmt(d.target)+' kg']);
 }else if(d.weight!==null)tiles.push(['기준 체중',fmt(d.weight)+' kg','입력한 시점의 값']);
 if(s.delta)tiles.push(['제지방량 차이',range(s.delta,true)+' kg','목표에서 현재 값을 뺀 결과']);
 if(s.fatDelta)tiles.push(['체지방량 차이',range(s.fatDelta,true)+' kg','체중 차이에서 제지방량 차이를 뺀 값']);
 if(s.reps)tiles.push([d.exercise+' 횟수',d.reps+' / '+d.prior+'회','과거 대비 '+fmt(s.reps.percent)+'% · '+signed(s.reps.change)+'회']);
 if(s.current)numbers.push(['현재 제지방량',range(s.current)+' kg',fmt(d.weight)+' kg에서 체지방률 '+range([d.fat,d.fatHigh??d.fat])+'% 적용 · '+d.fatKind]);
 if(s.target!==null)numbers.push(['목표 제지방량',fmt(s.target)+' kg',fmt(d.target)+' kg에 목표 체지방률 '+fmt(d.targetFat)+'%를 가정']);
 if(s.ffmi!==null)numbers.push(['목표 FFMI',fmt(s.ffmi), '목표 제지방량을 키(m)의 제곱으로 나눈 값 · 키 보정 전']);
 if(s.delta&&s.fatDelta[1]<0&&s.delta[0]>0)notes.push('이 가정에서는 제지방을 늘리면서 지방도 줄여야 해. 체중이 목표에 도달해도 체성분 목표가 충족됐는지는 따로 확인해야 해.');
 if(s.current||s.target!==null)notes.push('제지방량은 체중에서 지방을 뺀 값으로 수분과 뼈도 포함해. 계산한 차이를 모두 새 근육으로 볼 수 없어. 목표 체지방률만으로 복근이 보일지도 단정할 수 없어.');
 if(s.reps)notes.push('반복 횟수 비율은 근력 회복률과 달라. 가동 범위, 동작, 휴식, 추가 중량을 맞춰 비교해.');
 if(input.goal!=='strength'&&s.kgDiff===null)notes.push('목표 체중을 추가하면 지금과의 차이를 계산할 수 있어.');
 if(input.goal!=='strength'&&!s.delta&&!(input.goal==='lean_mass'&&!s.current))notes.push('현재 체지방률과 목표 체중·체지방률이 모두 있어야 제지방량 차이를 계산할 수 있어. 모르는 값은 비워 둬도 돼.');
 if(gi)actions.push(['지금','식사량과 수분 섭취가 평소로 돌아왔는지 확인해. 물을 충분히 못 마시거나 소변이 크게 줄거나 혈변·심한 복통이 있으면 즉시 진료받아.','gi']);
 if(input.use==='current'||input.use==='past')actions.push(['진료 준비','제품 사진, 실제 사용 기록과 마지막 사용일, 보조약, 불편한 증상을 정리해. 변경이나 중단 방법은 의료진과 상의해.','check']);
 actions.push(['기준 다시 잡기',(gi?'증상이 가라앉고 식사가 정상화되면 ':'')+'기상 후 같은 조건에서 체중을 기록해. 허리둘레는 매주 같은 위치에서 재고, 하루 수치보다 주간 평균 체중과 허리둘레를 함께 봐.']);
 const prompt=input.pace==='fast'?'변화를 일찍 확인하려면 측정일을 늘리고 매주 평균을 비교해.':input.pace==='conservative'?'하루의 변화에 맞춰 목표를 바꾸지 말고 여러 주의 추세부터 확인해.':'체중과 운동 기록을 같은 주 단위로 비교해.';
 actions.push(['훈련 점검',prompt+' '+(s.reps?d.exercise+' '+d.reps+'회를 현재 기록으로 두고 같은 조건에서 다음 기록을 남겨.':'반복해서 비교할 동작을 골라 중량, 반복 수, 통증 여부를 적어.')]);
 if(risk){
  actions.push(['건강 확인','의료진과 혈압, 혈색소·헤마토크릿, 지질, 간·신장 기능과 증상을 검토해. 특정 수치 아래여도 안전을 보장할 수 없어. 흉통이나 갑작스러운 호흡곤란이 있으면 즉시 지역 응급번호로 연락해.','check','urgent']);
  if(input.sex==='male')actions.push(['회복 확인','심한 질환이나 영양 부족이 남성 호르몬 수치를 일시적으로 낮출 수 있어. 증상과 반복한 아침 검사, LH·FSH를 함께 검토해. 한 번의 낮은 수치로 테스토스테론 보충을 결정하지 마. 임신 계획이 있다면 정액검사도 별도로 상담해.','hormone','recovery']);
 }
 return {d,s,summary,headline,notes,tiles,numbers,scenarios,rows,actions,risk};
}
const esc=v=>String(v).replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
function render(r,example=false){
 const used=new Set();
 function cite(key){
  used.add(key);
  const [name,url]=sources[key];
  return ' <a class="gr-ref" target="_blank" rel="noreferrer noopener" href="'+esc(url)+'" aria-label="'+esc(name)+'">['+([...used].indexOf(key)+1)+']</a>';
 }
 const title=(num,t)=>'<h3><span>'+num+'</span> '+t+'</h3>';
 let html='<article class="gr"><div class="gr-top"><div class="gr-kicker">LUALAB &nbsp; / &nbsp; '+(example?'사례 분석 · 가정값 포함':'목표 평가서')+'</div><h2>'+esc(r.headline)+'</h2><p>'+esc(r.summary)+'</p><p>'+esc(r.d.goal)+' · 목표 추적 방식 '+esc(r.d.pace)+'</p><p>선택한 방식은 기록 점검 문구에만 반영돼. 약물 종류·투여량·기간·PCT를 산출하지 않아.</p></div>';
 if(example)html+='<p class="gr-alert"><b>두 안 모두 지금 시작하는 건 권하지 않아.</b> 수정안은 주성분을 하나 줄이고 기간을 4주 단축했어. 그래도 장기 회복과 근육 유지에 유리하다는 근거는 부족해.</p><p>사례의 목표는 복근이 보이는 70kg 초중반이야. 계산용으로 72kg과 체지방률 11%를 선택했어. 현재 체지방률 15~20%도 가정이며 장염 이후의 체중은 다시 확인해야 해.</p>';
 html+='<div class="gr-cards">'+r.tiles.map(([name,value,sub])=>'<div><small>'+esc(name)+'</small><strong>'+esc(value)+'</strong><span>'+esc(sub)+'</span></div>').join('')+'</div>';
 html+=title('01','목표를 숫자로 풀어보면');
 for(const [name,value,note] of r.numbers)html+='<div class="gr-number"><b>'+esc(name)+'</b><strong>'+esc(value)+'</strong><span>'+esc(note)+'</span></div>';
 if(r.scenarios.length){
  html+='<div class="gr-scenarios"><b>현재 체지방률 가정에 따라 얼마나 달라질까?</b>'+
   r.scenarios.map(([fat,lean,dl,df])=>'<div><strong>'+esc(fat)+' 가정</strong><span>현재 제지방 '+esc(lean)+'</span><span>제지방 '+esc(dl)+'</span><span>지방 '+esc(df)+'</span></div>').join('')+
   '<p>각 행에서 제지방과 지방의 변화를 합하면 목표 체중 차이와 같아. 표시는 소수 둘째 자리까지 반올림했어.</p></div>';
 }
 html+='<ul>'+r.notes.map(n=>'<li>'+esc(n)+(n.startsWith('제지방량은')?cite('body'):n.startsWith('최근 장염')?cite('gi'):'')+'</li>').join('')+'</ul>';
 let idx=2;
 if(r.rows.length){
  html+=title('0'+idx++,'원안과 수정안 검토')+'<p>입력한 문서의 차이를 비교했어. 미기재 항목은 실제 사용 여부를 알 수 없어.</p><div class="gr-compare">';
  for(const [key,a,b,reason,ref] of r.rows)html+='<div><b>'+esc(key)+'</b><div class="gr-pair"><span><small>원안</small>'+esc(a)+'</span><span><small>수정안</small>'+esc(b)+'</span></div><p>'+esc(reason)+cite(ref)+'</p></div>';
  html+='</div>';
 }
 if(r.risk){
  if(r.rows.some(row=>row[4]==='pct'||row[4]==='recovery'))html+='<p class="gr-alert">주성분 사용 기간에 PCT 기간을 더한 만큼 쉬면 안전하다는 규칙은 검증되지 않았어. 휴지기를 두거나 약물을 조합하면 위해가 줄어든다는 근거도 부족해.'+cite('cycling')+'</p>';
  html+=title('0'+idx++,'중단 뒤 무엇이 남았나')+
  '<div class="gr-study"><div><p><b>제지방량의 평균 변화</b> · 사용 전 대비</p><div class="gr-bar"><span>사용 중</span><i></i><b>+4.4 kg</b></div><div class="gr-bar gr-later"><span>중단 3개월 후</span><i></i><b>+1.2 kg</b></div></div>'+
  '<p>남성 79명이 스스로 선택한 여러 계획을 추적했어. 중단 3개월 뒤의 평균 차이는 +1.2kg이었고 95% 신뢰구간은 +0.4~2.0kg이었어. 생체전기저항으로 측정한 집단 평균이라 이 두 안의 우열이나 개인이 유지할 근육량은 알 수 없어.'+cite('mass')+'</p></div>'+
  '<p>HAARLEM 연구에서 대부분의 남성은 중단 뒤 3개월 안에 테스토스테론이 정상 범위로 돌아왔지만 정자 생성에는 약 1년이 걸렸어. 일부는 추적 종료까지 회복되지 않았어. 두 결과를 따로 확인해야 해.'+cite('recovery')+'</p>'+
  '<p>내분비학회는 hCG, SERM, 아로마타제 억제제 등의 장기 회복 효과를 뒷받침하는 근거가 제한적이라고 평가했어. 총 테스토스테론 검사 한 번으로 제품 함량이나 회복 여부를 확정할 수도 없어.'+cite('pct')+'</p>';
 }
 html+=title('0'+idx,'다음에 할 일')+'<div class="gr-steps">'+r.actions.map(([k,t,...refs])=>'<div><b>'+esc(k)+'</b><p>'+esc(t)+refs.map(cite).join('')+'</p></div>').join('')+'</div>';
 html+='<p class="gr-foot">입력값으로 계산한 차이와 연구 결과를 구분해 표시했어. 이 평가서는 달성일, 회복일, 개인의 약물 효과를 예측하거나 투여량과 PCT 일정을 정하지 않아.</p>';
 if(used.size)html+='<div class="gr-links">'+[...used].map((key,i)=>'<a target="_blank" rel="noopener noreferrer" href="'+esc(sources[key][1])+'">['+(i+1)+'] '+esc(sources[key][0])+'</a>').join('')+'</div>';
 return html+'</article>';
}
function standalone(markup,style){
 return '<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; base-uri &#39;none&#39;; form-action &#39;none&#39;"><title>LuaLab · 목표 평가서</title><style>'+style+'</style></head><body class="gr-page"><main>'+markup+'</main></body></html>';
}
// Compare like calendar windows. A day with multiple readings has the same weight as one with one reading.
function weeks(doc){
 if(!doc?.subject?.attestedSamePerson)return null;
 const days=new Map();
 for(const x of doc.observations){
  if(x.weightKg===null)continue;
  const day=Date.parse(x.date+'T00:00:00Z')/86400000;
  if(!Number.isInteger(day))throw new Error('측정 날짜를 확인해 줘.');
  const values=days.get(day)??[];values.push(x.weightKg);days.set(day,values);
 }
 if(days.size===0)return null;
 const end=Math.max(...days.keys());
 const avg=a=>a.reduce((sum,x)=>sum+x,0)/a.length;
 const iso=t=>new Date(t*86400000).toISOString().slice(0,10);
 function block(last){
  const values=[];
  for(let i=last-6;i<=last;i++)if(days.has(i))values.push(avg(days.get(i)));
  return {from:iso(last-6),to:iso(last),days:values.length,mean:values.length>=3?avg(values):null};
 }
 const prev=block(end-7),recent=block(end);
 return {prev,recent,diff:prev.mean!==null&&recent.mean!==null?recent.mean-prev.mean:null};
}
globalThis.LuaGoalReport=Object.freeze({fields,sample,build,render,standalone,weeks});
})();
