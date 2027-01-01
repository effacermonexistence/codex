import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';

// Reproducible study-arm diagnostic only. No participant-level observations,
// individual predictions, risk model, dose recommendation or PCT estimator.
const path=fileURLToPath(new URL('./arm-means.csv',import.meta.url));
const lines=readFileSync(path,'utf8').trim().split(/\r?\n/);
const header='study_id,role,cohort,measurement,weekly_testosterone_enanthate_mg,week20_ffm_change_kg,source_doi';
if(lines.shift()!==header)throw Error('Unexpected input columns');
const rows=lines.map(line=>{
 const parts=line.split(',');
 if(parts.length!==7)throw Error('Unexpected CSV width');
 const [study,role,cohort,measurement,doseRaw,changeRaw,doi]=parts;
 const dose=Number(doseRaw),change=Number(changeRaw);
 if(!['train','test'].includes(role)||measurement!=='dexa'||!Number.isFinite(dose)||dose<=0||
  !Number.isFinite(change)||!/^10\.[0-9]+\//.test(doi))throw Error('Invalid source row');
 return {study,role,cohort,dose,change,doi};
});
const train=rows.filter(row=>row.role==='train');
const test=rows.filter(row=>row.role==='test');
if(train.length!==10||test.length!==4||
 new Set(train.map(row=>row.study)).size!==2||
 new Set(test.map(row=>row.study)).size!==1||
 train.some(row=>row.study===test[0].study))throw Error('Training/test study split changed');

// Fixed two-parameter least squares on log2 dose, equal weight per reported arm.
// No tuning or re-fitting is performed on the external cohort.
const x=row=>Math.log2(row.dose/100);
const mean=values=>values.reduce((sum,value)=>sum+value,0)/values.length;
const mx=mean(train.map(x)),my=mean(train.map(row=>row.change));
const denominator=train.reduce((sum,row)=>sum+(x(row)-mx)**2,0);
const slope=train.reduce((sum,row)=>sum+(x(row)-mx)*(row.change-my),0)/denominator;
const intercept=my-slope*mx;
const predict=row=>intercept+slope*x(row);
const mae=(set,fn)=>mean(set.map(row=>Math.abs(fn(row)-row.change)));
const rmse=(set,fn)=>Math.sqrt(mean(set.map(row=>(fn(row)-row.change)**2)));
const round=value=>Number(value.toFixed(4));
const result={
 label:'exploratory_study_arm_transport_diagnostic_not_individual_validation',
 dataUnit:'published_study_arm_mean_not_participant_record',
 sourceStudies:[...new Set(rows.map(row=>row.study))],
 trainingArmCount:train.length,externalArmCount:test.length,
 externalStudy:test[0].study,
 model:'intercept + slope * log2(weekly testosterone enanthate mg / 100)',
 coefficients:{intercept:round(intercept),slope:round(slope)},
 training:{maeKg:round(mae(train,predict)),rmseKg:round(rmse(train,predict))},
 external:{maeKg:round(mae(test,predict)),rmseKg:round(rmse(test,predict)),
  meanErrorKg:round(mean(test.map(row=>predict(row)-row.change))),
  constantTrainingMeanMaeKg:round(mae(test,()=>my))},
 limitations:[
  'External outcome values were visible before this diagnostic was specified; this is not gold-blind evaluation.',
  'All 14 observations are study-arm means; participant variability, individual prediction error and uncertainty are unavailable.',
  'All three trials suppressed endogenous testosterone for 20 weeks and studied testosterone alone without resistance training.',
  'The model has no nandrolone/other stack, adverse-event, post-cessation recovery or PCT outcome.',
  'An external arm-level error cannot establish clinical utility, a safe dose, or a personalized optimum.'
 ]
};
process.stdout.write(JSON.stringify(result,null,2)+'\n');
