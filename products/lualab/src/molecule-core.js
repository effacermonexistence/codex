(()=>{
'use strict';
const entries=globalThis.LuaMoleculeData;
const byId=new Map(entries.map(row=>[row.id,row]));
const families={
 testosterone:'테스토스테론',nandrolone:'난드롤론',boldenone:'볼데논 · EQ',
 drostanolone:'드로스타놀론 · 마스테론',trenbolone:'트렌볼론',methenolone:'메테놀론',
 'other-aas':'그 밖의 AAS','aromatase-inhibitor':'아로마타제 억제제 (AI)',serm:'SERM'
};
const elementNames={H:'수소',C:'탄소',N:'질소',O:'산소',F:'플루오린',S:'황',Cl:'염소'};
const shells={H:[1],C:[2,4],N:[2,5],O:[2,6],F:[2,7],S:[2,8,6],Cl:[2,8,7]};
const atomic={H:1,C:6,N:7,O:8,F:9,S:16,Cl:17};
const lessons={
 testosterone:'네 개의 연결된 고리를 가진 테스토스테론 기본 분자야. 산소가 있는 두 위치를 찾아봐.',
 'testosterone-enanthate':'테스토스테론의 OH 자리에 에난테이트 사슬이 에스터 결합으로 붙어 있어.',
 'testosterone-propionate':'테스토스테론의 OH 자리에 짧은 프로피오네이트 사슬이 붙어 있어.',
 'testosterone-cypionate':'테스토스테론에 시피오네이트 에스터가 붙어 있어. 사슬 안의 추가 고리를 찾아봐.',
 'testosterone-undecanoate':'테스토스테론에 운데카노에이트 에스터가 붙어 있어. 긴 탄소 사슬을 살펴봐.',
 nandrolone:'테스토스테론과 네 고리 구조가 닮았지만 탄소 하나가 적은 19-노르 기본 분자야.',
 'nandrolone-phenylpropionate':'난드롤론에 페닐프로피오네이트가 붙은 에스터야. 옆 사슬의 벤젠 고리를 찾아봐.',
 'nandrolone-decanoate':'난드롤론에 데카노에이트 탄소 사슬이 붙은 에스터야.',
 boldenone:'테스토스테론과 탄소·산소 수는 같지만 수소가 둘 적고 탄소 사이 이중결합이 하나 더 있어.',
 'boldenone-undecylenate':'이퀴포이즈(EQ)로도 알려진 볼데논 운데실레네이트야. EQ는 별개의 분자가 아닌 이름이야.',
 drostanolone:'드로스타놀론의 기본 분자야. 에스터가 붙은 마스테론 형태와 비교해 봐.',
 'drostanolone-propionate':'마스테론이라고 부르는 드로스타놀론 프로피오네이트야. 기본 분자에 에스터가 붙어 있어.',
 'drostanolone-enanthate':'드로스타놀론에 에난테이트 에스터가 붙은 분자야. 프로피오네이트와 사슬을 비교해 봐.',
 trenbolone:'트렌볼론의 기본 분자야. 여러 탄소 사이 이중결합을 찾아봐.',
 'trenbolone-acetate':'트렌볼론에 아세테이트 에스터가 붙어 있어.',
 'trenbolone-enanthate':'트렌볼론에 에난테이트 에스터가 붙어 있어.',
 methenolone:'메테놀론의 기본 분자야. 에스터를 붙인 형태와 원자 구성을 비교해 봐.',
 'methenolone-enanthate':'메테놀론에 에난테이트 에스터가 붙어 있어.',
 oxandrolone:'옥산드롤론은 고리 안에 산소가 들어간 AAS 분자야. 산소의 위치를 찾아봐.',
 stanozolol:'스타노졸롤은 질소가 포함된 추가 고리가 있는 AAS 분자야.',
 methandienone:'메탄디에논의 네 고리 골격과 이중결합을 살펴봐.',
 oxymetholone:'옥시메톨론의 네 고리 골격과 산소 위치를 살펴봐.',
 fluoxymesterone:'플루옥시메스테론에는 플루오린 원자가 하나 있어.',
 mesterolone:'메스테롤론의 네 고리 골격과 산소 위치를 살펴봐.',
 chlorodehydromethyltestosterone:'이 분자에는 염소 원자 하나가 붙어 있어. 다른 AAS와 비교해 봐.',
 anastrozole:'아리미덱스의 성분 아나스트로졸이야. 질소가 있는 고리와 탄소·질소 삼중결합을 찾아봐.',
 letrozole:'레트로졸은 아나스트로졸과 함께 비스테로이드성 아로마타제 억제제로 분류돼. 질소를 찾아봐.',
 exemestane:'엑세메스탄은 스테로이드성 아로마타제 억제제야. 같은 AI 계열의 두 비스테로이드성 분자와 구조를 비교해 봐.',
 tamoxifen:'타목시펜은 선택적 에스트로겐 수용체 조절제(SERM)야. AI와는 약물군이 달라.',
 clomiphene:'클로미펜은 SERM 계열이야. 이 PubChem 구조의 염소 원자를 찾아봐.',
 raloxifene:'랄록시펜은 SERM 계열이야. 황이 포함된 고리를 찾아봐.'
};
function get(id){
 const row=byId.get(id);
 if(!row)throw new TypeError('분자 항목을 찾지 못했어.');
 return row;
}
function summary(row){
 const counts={};
 for(const [element] of row.atoms){
  if(!atomic[element])throw new Error('지원하지 않는 원소가 있어.');
  counts[element]=(counts[element]||0)+1;
 }
 const order=Object.keys(counts).sort((a,b)=>{
  const rank=key=>key==='C'?0:key==='H'?1:2;
  return rank(a)-rank(b)||a.localeCompare(b,'en');
 });
 const formula=order.map(name=>name+(counts[name]===1?'':counts[name])).join('');
 if(formula!==row.formula)throw new Error('PubChem 원자 목록과 분자식이 일치하지 않아: '+row.id);
 const doubleCC=row.bonds.filter(([a,b,order])=>order===2&&row.atoms[a][0]==='C'&&row.atoms[b][0]==='C').length;
 const heavy=row.atoms.filter(a=>a[0]!=='H').length;
 const heavyBonds=row.bonds.filter(([a,b])=>row.atoms[a][0]!=='H'&&row.atoms[b][0]!=='H').length;
 return {counts,formula,doubleCC,rings:heavyBonds-heavy+1,atoms:row.atoms.length,bonds:row.bonds.length};
}
function compare(first,second){
 const a=get(first),b=get(second),sa=summary(a),sb=summary(b);
 const elements=[...new Set([...Object.keys(sa.counts),...Object.keys(sb.counts)])].sort();
 const delta=Object.fromEntries(elements.map(key=>[key,(sb.counts[key]||0)-(sa.counts[key]||0)]));
 let explanation='두 분자의 원자·결합 차이를 살펴봐. 구조가 비슷하다는 사실만으로 효과나 적정량을 비교할 수는 없어.';
 if(a.parent===b.parent&&a.kind!==b.kind&&[a,b].some(row=>row.kind==='에스터'))
  explanation='같은 기본 분자 계열이야. 에스터에는 산소가 포함된 연결 부위와 탄소 사슬이 더 붙어 있어. 분자 모양만으로 체내 방출 속도를 계산할 수는 없어.';
 else if([a.id,b.id].includes('nandrolone')&&[a.id,b.id].includes('testosterone'))
  explanation='난드롤론은 테스토스테론보다 탄소가 하나 적은 19-노르 구조야.';
 else if([a.id,b.id].includes('boldenone')&&[a.id,b.id].includes('testosterone'))
  explanation='볼데논은 테스토스테론과 탄소·산소 수가 같고 수소가 두 개 적어. 탄소 사이 이중결합이 하나 더 있어.';
 else if(a.parent===b.parent&&a.parent==='aromatase-inhibitor')
  explanation='둘 다 아로마타제 억제제로 분류되지만 분자 골격은 다를 수 있어. 엑세메스탄은 스테로이드성이고 다른 두 성분은 비스테로이드성이야.';
 else if(a.parent!==b.parent&&['aromatase-inhibitor','serm'].includes(a.parent)&&['aromatase-inhibitor','serm'].includes(b.parent))
  explanation='AI와 SERM은 서로 다른 약물군이야. 분자식 비교가 두 약물의 작용이나 대체 가능성을 보여 주지는 않아.';
 return {a,b,sa,sb,delta,doubleDelta:sb.doubleCC-sa.doubleCC,explanation};
}
function remaining(halfLifeDays,elapsedDays){
 if(!Number.isFinite(halfLifeDays)||halfLifeDays<=0||halfLifeDays>365||!Number.isFinite(elapsedDays)||elapsedDays<0||elapsedDays>3650)
  throw new RangeError('반감기와 경과일을 확인해 줘.');
 return Math.pow(0.5,elapsedDays/halfLifeDays);
}
for(const entry of entries){
 if(!families[entry.parent]||!lessons[entry.id]||!Array.isArray(entry.aliases))throw new Error('분자 분류나 설명이 비어 있어: '+entry.id);
 summary(entry);
}
globalThis.LuaMoleculeCore=Object.freeze({entries,get,summary,compare,remaining,shells,atomic,elementNames,families,lessons});
})();
