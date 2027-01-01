'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
require('../src/molecule-data.js');
require('../src/molecule-core.js');
const M=globalThis.LuaMoleculeCore;

test('31 sourced structures agree with molecular formulas and valid bond graphs',()=>{
 assert.equal(M.entries.length,31);
 assert.equal(new Set(M.entries.map(entry=>entry.cid)).size,M.entries.length);
 for(const entry of M.entries){
  const result=M.summary(entry);
  assert.equal(result.formula,entry.formula,entry.id);
  assert.ok(result.rings>=2&&result.rings<=5,entry.id);
  assert.ok(M.lessons[entry.id],entry.id);
  assert.ok(M.families[entry.parent],entry.id);
  assert.ok(entry.atoms.every(([element,x,y,z])=>M.atomic[element]&&[x,y,z].every(Number.isFinite)),entry.id);
  assert.ok(entry.bonds.every(([a,b,order])=>a>=0&&b>=0&&a<entry.atoms.length&&b<entry.atoms.length&&a!==b&&[1,2,3].includes(order)),entry.id);
 }
 assert.equal(M.get('testosterone-cypionate').cid,441404);
 assert.equal(M.summary(M.get('testosterone-cypionate')).rings,5);
 assert.equal(M.get('boldenone-undecylenate').cid,11954310);
 assert.ok(M.get('boldenone-undecylenate').aliases.includes('Equipoise'));
 assert.equal(M.get('drostanolone-propionate').cid,224004);
 assert.ok(M.get('drostanolone-propionate').aliases.includes('Masteron'));
 assert.equal(M.get('trenbolone').cid,25015);
 assert.equal(M.get('anastrozole').cid,2187);
 assert.ok(M.get('anastrozole').aliases.includes('Arimidex'));
 assert.equal(M.get('letrozole').cid,3902);
 assert.equal(M.get('exemestane').cid,60198);
 assert.deepEqual(M.shells.N,[2,5]);
 assert.deepEqual(M.shells.Cl,[2,8,7]);
});

test('structural comparison distinguishes nandrolone and boldenone from testosterone',()=>{
 const nandrolone=M.compare('testosterone','nandrolone');
 assert.deepEqual(nandrolone.delta,{C:-1,H:-2,O:0});
 assert.match(nandrolone.explanation,/19-노르/);
 const boldenone=M.compare('testosterone','boldenone');
 assert.deepEqual(boldenone.delta,{C:0,H:-2,O:0});
 assert.equal(boldenone.doubleDelta,1);
 const ester=M.compare('nandrolone','nandrolone-decanoate');
 assert.match(ester.explanation,/에스터/);
 const ai=M.compare('anastrozole','exemestane');
 assert.match(ai.explanation,/비스테로이드성/);
 const cross=M.compare('anastrozole','tamoxifen');
 assert.match(cross.explanation,/서로 다른 약물군/);
 assert.equal(cross.delta.O,1);
 assert.throws(()=>M.get('unknown'));
});

test('relative half-life curve remains a dimensionless decay calculation',()=>{
 assert.equal(M.remaining(5,0),1);
 assert.equal(M.remaining(5,5),.5);
 assert.equal(M.remaining(5,10),.25);
 assert.throws(()=>M.remaining(0,2));
 assert.throws(()=>M.remaining(5,-1));
 assert.throws(()=>M.remaining(NaN,1));
 assert.deepEqual(M.shells.C,[2,4]);
 assert.deepEqual(M.shells.O,[2,6]);
});

test('built atlas is offline, navigable, and states the calculation boundary',()=>{
 const html=fs.readFileSync(__dirname+'/../dist/LuaLab.html','utf8');
 assert.match(html,/id="tabMolecules"/);
 assert.match(html,/id="molecules"/);
 assert.match(html,/id="molCanvas"/);
 assert.match(html,/id="molDecayGraph"/);
 assert.match(html,/id="molFamilyFilters"/);
 assert.match(html,/Arimidex/);
 assert.match(html,/Masteron/);
 assert.match(html,/개인별 약물 용량 산출 없음/);
 assert.match(html,/체중이나 제지방량만 넣어/);
 assert.match(html,/connect-src 'none'/);
 assert.ok(!html.includes('__MOLECULE_CONTENT__'));
});
