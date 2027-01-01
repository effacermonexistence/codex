# Published-arm transport diagnostic

Goal: Reproduce a **narrow** trial-arm mean FFM model and test its transfer to a distinct trial; determine whether this supplies the requested multi-compound personal optimizer.

Source of truth: The three primary trial reports cited in [arm-means.csv](arm-means.csv). The numerical rows are reported DEXA **paired change** arm means, not patient-level raw measurements. The 2001 report notes that paired changes need not equal the difference of its unpaired visit means.

Target artifact: [validate.mjs](validate.mjs) and its deterministic [RESULT.json](RESULT.json).

Allowed files/surfaces: `products/lualab/research/arm-mean-ffm/` only. The customer-facing app and outcome registry remain unchanged.

Forbidden files/surfaces: Personal health records, credentials, R2 objects, prescriptions, deployed app recommendations.

Current symptom: Existing evidence shows group outcomes but no participant-level linked combination/benefit/harm/recovery records.

Expected output: Fit a fixed two-parameter log-dose linear model using 2001 young + 2005 older **DEXA arm means**. Without refitting, score the separate 2012 placebo-plus-testosterone cohort arm means. Report MAE/RMSE, signed error and constant-mean comparator.

Validation: Confirm all 14 source rows and study split, run `node validate.mjs`, independently recompute arithmetic, check `RESULT.json` exactly matches current script output. No test set tuning.

Stop condition: A source value or study identity is unresolved, an implementation check fails, or a claim would require individual, stack, harm, recovery or PCT data.

Output receipt: `RESULT.json`, source URLs and Git commit.

Proof mode: Diagnostic only. Gold visibility before final lock: **yes**; the external published values were seen during source discovery. Scorer visibility before final lock: **yes**. Baseline fallback rule: do not attach this model to LuaLab's clinical outcome registry. Verifier rule: published arm values and deterministic calculations only. Adoption gate: none for personal recommendations. Public claim allowed: study-arm transfer error under these three trials; no personal clinical validation.
