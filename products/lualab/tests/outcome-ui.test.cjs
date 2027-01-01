'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs');
const html=fs.readFileSync(__dirname+'/../src/outcome.html','utf8');
const css=fs.readFileSync(__dirname+'/../src/outcome.css','utf8');
const js=fs.readFileSync(__dirname+'/../src/outcome-ui.js','utf8');

test('personal linkage and adjuncts default to unverified, with an explicit hidden chooser',()=>{
 assert.match(html,/<select id="outcomeAdjunctStatus"><option value="unknown">/);
 assert.match(html,/<fieldset id="outcomeAdjunctCodes"[^>]* hidden>/);
 assert.match(css,/\.outcomeAdjuncts\[hidden\]\{display:none\}/);
 assert.match(html,/<input id="outcomeSamePerson" type="checkbox">/);
 assert.match(html,/<input id="outcomeRecordSamePerson" type="checkbox">/);
 assert.doesNotMatch(html,/<input id="outcome(?:Record)?SamePerson"[^>]*\bchecked\b/);
 assert.match(js,/identityScope:\$\('outcomeSamePerson'\)\.checked\?'self_reported_same_person':'unverified'/);
 assert.match(js,/plan:currentPlan,registry:\[\]/);
});

test('outcome UI has its own inputs and no automatic link to the lab store',()=>{
 const ids=Array.from(html.matchAll(/\bid="([^"]+)"/g),match=>match[1]);
 assert.equal(ids.length,new Set(ids).size);
 for(const id of ['outcomeAssessForm','outcomeRows','outcomeReasons','outcomeRecordForm','outcomeRecordImport','outcomeRecordExport'])assert.ok(ids.includes(id));
 assert.doesNotMatch(js,/\b(?:localStorage|sessionStorage|LabIO|LuaLabContext)\b/);
 assert.match(js,/document\.addEventListener\('lualab:phase-built'/);
 assert.match(js,/document\.addEventListener\('lualab:phase-invalidated'/);
});
