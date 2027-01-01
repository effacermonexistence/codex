(()=>{
'use strict';
const entries=globalThis.LuaMoleculeData;
const byId=new Map(entries.map(row=>[row.id,row]));
const shells={H:[1],C:[2,4],O:[2,6]};
const atomic={H:1,C:6,O:8};
const lessons={
 testosterone:'네 개의 연결된 고리를 가진 기본 분자야. 오른쪽 끝의 OH와 반대쪽의 산소를 찾아봐.',
 'testosterone-enanthate':'테스토스테론의 OH 자리에 에난테이트 사슬이 에스터 결합으로 붙어 있어. 사슬이 추가된 위치를 기본 분자와 비교해 봐.',
 nandrolone:'테스토스테론과 네 고리 구조가 닮았지만 탄소 하나가 적은 19-노르 기본 분자야.',
 'nandrolone-phenylpropionate':'난드롤론에 페닐프로피오네이트가 붙은 에스터야. 고리 다섯 개 중 하나는 옆 사슬의 벤젠 고리야.',
 'nandrolone-decanoate':'난드롤론에 데카노에이트 탄소 사슬이 붙은 에스터야. 페닐프로피오네이트와 사슬의 모양을 비교해 봐.',
 boldenone:'테스토스테론과 원자 종류는 같지만 수소 둘이 적고 탄소 사이 이중결합이 하나 더 있어.',
 'boldenone-undecylenate':'볼데논에 운데실레네이트 사슬이 붙은 에스터야. 옆 사슬에도 탄소 사이 이중결합이 있어.'
};
function get(id){
 const row=byId.get(id);
 if(!row)throw new TypeError('분자 항목을 찾지 못했어.');
 return row;
}
function summary(row){
 const counts={C:0,H:0,O:0};
 for(const atom of row.atoms)counts[atom[0]]++;
 const formula=Object.entries(counts).map(([name,value])=>name+value).join('');
 if(formula!==row.formula)throw new Error('PubChem 원자 목록과 분자식이 일치하지 않아.');
 const doubleCC=row.bonds.filter(([a,b,order])=>order===2&&row.atoms[a][0]==='C'&&row.atoms[b][0]==='C').length;
 const heavy=row.atoms.filter(a=>a[0]!=='H').length;
 const heavyBonds=row.bonds.filter(([a,b])=>row.atoms[a][0]!=='H'&&row.atoms[b][0]!=='H').length;
 return {counts,formula,doubleCC,rings:heavyBonds-heavy+1,atoms:row.atoms.length,bonds:row.bonds.length};
}
function compare(first,second){
 const a=get(first),b=get(second),sa=summary(a),sb=summary(b);
 const delta=Object.fromEntries(['C','H','O'].map(key=>[key,sb.counts[key]-sa.counts[key]]));
 let explanation='두 분자 모두 스테로이드의 네 고리 뼈대를 공유해. 화학식과 이중결합 수를 비교해 봐.';
 if(a.parent===b.parent&&a.kind!==b.kind)explanation='같은 기본 분자 계열이야. 에스터에는 산소가 포함된 연결 부위와 탄소 사슬이 더 붙어 있어. 분자 모양만으로 체내 방출 속도를 계산할 수는 없어.';
 else if(a.kind==='기본 분자'&&b.kind==='기본 분자'){
  if([a.id,b.id].includes('nandrolone')&&[a.id,b.id].includes('testosterone'))explanation='난드롤론은 테스토스테론보다 탄소가 하나 적은 19-노르 구조야. 특정 메틸기 하나가 없는 차이를 살펴봐.';
  else if([a.id,b.id].includes('boldenone')&&[a.id,b.id].includes('testosterone'))explanation='볼데논은 테스토스테론과 탄소·산소 수가 같고 수소가 두 개 적어. 탄소 사이 이중결합이 하나 더 있어.';
 }
 return {a,b,sa,sb,delta,doubleDelta:sb.doubleCC-sa.doubleCC,explanation};
}
function remaining(halfLifeDays,elapsedDays){
 if(!Number.isFinite(halfLifeDays)||halfLifeDays<=0||halfLifeDays>365||!Number.isFinite(elapsedDays)||elapsedDays<0||elapsedDays>3650)
  throw new RangeError('반감기와 경과일을 확인해 줘.');
 return Math.pow(0.5,elapsedDays/halfLifeDays);
}
for(const entry of entries)summary(entry);
globalThis.LuaMoleculeCore=Object.freeze({entries,get,summary,compare,remaining,shells,atomic,lessons});
})();
