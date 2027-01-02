import {mkdirSync,readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {Script} from 'node:vm';
const read=f=>readFileSync('src/'+f,'utf8');
const js=['io.js','core.js','stack.js','plan-review.js','plan-compare.js','plan-evidence.js','plan-timeline.js','training-nutrition.js','objective-metrics.js','objective-search.js','model-tail.js','outcome-evidence.js','outcome-record.js','goal-report.js','recovery.js','lab-context.js','history.js','molecule-data.js','molecule-core.js','app.js','stack-ui.js','phase-ui.js','training-ui.js','objective-ui.js','outcome-ui.js','recovery-ui.js','history-ui.js','molecule-ui.js'].map(read).join('\n');
new Script(js);
if(/<\/script/i.test(js))throw Error('Embedded script terminator');
const hash=createHash('sha256').update(js).digest('base64');
const html=read('index.html').replace('__CONCEPT__',()=>read('repeat.svg')).replace('__STACK_CONTENT__',()=>read('stack.html')).replace('__PHASE_CONTENT__',()=>read('phase.html')).replace('__TRAINING_CONTENT__',()=>read('training.html')).replace('__OBJECTIVE_CONTENT__',()=>read('objective.html')).replace('__OUTCOME_CONTENT__',()=>read('outcome.html')).replace('__HISTORY_CONTENT__',()=>read('history.html')).replace('__RECOVERY_CONTENT__',()=>read('recovery.html')).replace('__MOLECULE_CONTENT__',()=>read('molecule.html')).replace('__REPORT_CSS__',()=>read('goal-report.css')).replace('__HASH__',hash).replace('__CSS__',()=>read('base.css')+'\n'+read('stack.css')+'\n'+read('phase.css')+'\n'+read('training.css')+'\n'+read('objective.css')+'\n'+read('outcome.css')+'\n'+read('history.css')+'\n'+read('recovery.css')+'\n'+read('molecule.css')).replace('__JS__',()=>js);
mkdirSync('dist',{recursive:true});
writeFileSync('dist/LuaLab.html',html);
console.log('LuaLab.html',Buffer.byteLength(html),hash);

await import('./src/goal-report.js');
const G=globalThis.LuaGoalReport;
const example=G.render(G.build(G.sample()),true);
writeFileSync('dist/LuaLab-example.html',G.standalone(example,read('goal-report.css')));
