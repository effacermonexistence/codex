#!/usr/bin/env node
// Opt-in live check before a client that adds signed execution profiles is
// published or installed (build 383, 2026-10-15: 78 -> 85 profiles). The
// deployed gateway and the private core's pinned policy bundle must authorize
// the newest tuples, or every such tuple is refused before dispatch and the
// client walks to an older profile (native_authorization_refused). Route-only:
// each check asks for one read-only ticket and never dispatches it, so no
// backend turn, tool action or model inference runs. The ticket expires
// unused, as one whose source custody fails before dispatch does.
// Owner order 2026-11-16 (gpt-6.1-terra, 85 -> 91 profiles): the six
// cx_61terra_* tuples are new Codex tuples, so the check also asks for a
// read-only Codex ticket per Terra effort. Release order as for build 383:
// the private core, then the gateway (its ACTIONS are this file's execution
// profiles, compiled at deploy time), then the policy-bundle rollover and
// re-pin, then this smoke, then the client. Optional second argument: a
// comma-separated action list (default: every tuple below).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';

const [outputPath, actionList] = process.argv.slice(2);
const config = JSON.parse(fs.readFileSync(new URL('../../os1-mac-runtime/Config/production.json', import.meta.url)));
const auth = spawnSync('gh', ['auth', 'token', '--hostname', 'github.com'], { encoding: 'utf8' });
assert.equal(auth.status, 0, 'existing authenticated GitHub CLI required');
const headers = { authorization: `Bearer ${auth.stdout.trim()}`, 'content-type': 'application/json',
  'x-os1-device-id': `profile-authorization:${randomUUID()}` };
// Stage 3a (2026-11-17, 91 -> 113 profiles) checked the 22 then-new tuples.
// Stage 6b (2026-11-22, 113 -> 146 profiles, STAGE6-PLAN section 8): every one
// of the 33 Claude legacy tuples (Fable 5, Opus 5, Opus 4.8 and 4.7 low..max;
// Opus 4.6 and Sonnet 4.6 low, medium, high, max; Sonnet 5 low..max), plus one
// existing tuple of each earlier shape: a Claude effort below the reference
// (build 383), Terra (owner order 2026-11-16), the Codex reference at its top
// effort, the current Claude reference, the effortless Haiku 4.5, and the
// stage 6a legacy Codex rows and Daybreak (still authorized).
const efforts = (prefix, list) => list.map(effort => `${prefix}_${effort}`);
const FIVE = ['low', 'medium', 'high', 'xhigh', 'max'], NO_XHIGH = ['low', 'medium', 'high', 'max'];
const actions = actionList ? actionList.split(',').filter(Boolean) : [
  ...efforts('cl_fable5', FIVE), ...efforts('cl_opus5', FIVE), ...efforts('cl_opus48', FIVE),
  ...efforts('cl_opus47', FIVE), ...efforts('cl_opus46', NO_XHIGH), ...efforts('cl_sonnet5', FIVE),
  ...efforts('cl_sonnet46', NO_XHIGH),
  'cl_opus55_medium', 'cx_61terra_max', 'cx_6astra_ultra', 'cl_fable51_max', 'cl_haiku45_none', 'cx_6sol_ultra',
  'cx_56sol_max', 'cx_56terra_max', 'cx_56luna_max', 'cx_daybreak_low',
  // Stage 7a (2026-11-26, 146 -> 211 profiles, design §6.3 step 6): every one of the 65 service-tier tuples, and
  // Standard tuples that now have tier twins (they must keep their old action).
  ...Object.keys(config.execution_profiles).filter(action => config.execution_profiles[action].service_tier),
  'cx_62astra_low', 'cx_62sol_medium', 'cx_61sol_high', 'cx_61terra_xhigh', 'cx_6astra_max', 'cx_6luna_low',
  // Release 8r (2026-12-11, 211 -> 223 profiles): the six gpt-6.3-astra Standard tuples (its Fast twins are in the
  // service-tier line above).
  ...efforts('cx_63astra', [...FIVE, 'ultra'])];
// Stage 7a: tuples that must be denied (no ticket): a tier the model has no profile for, a Claude model with a
// tier, an unknown tier value, and "default" (S7-L2: never sent to the route core).
const denied = actionList ? [] : [
  { name: 'deny_luna_ultrafast', base: 'cx_6luna_low', service_tier: 'ultrafast' },
  { name: 'deny_claude_priority', base: 'cl_fable51_max', service_tier: 'priority' },
  { name: 'deny_unknown_tier', base: 'cx_6astra_low', service_tier: 'turbo' },
  { name: 'deny_default_tier', base: 'cx_6astra_low', service_tier: 'default' },
  { name: 'deny_56sol_priority', base: 'cx_56sol_low', service_tier: 'priority' },
  // Release 8r: gpt-6.3-astra has no Ultrafast profile.
  { name: 'deny_63astra_ultrafast', base: 'cx_63astra_low', service_tier: 'ultrafast' },
];
const task = 'Reply with exactly PROFILE_AUTHORIZATION_OK. Do not use tools or modify any files.';
const results = [];
async function authorize(profile, serviceTier) {
  const codex = profile.provider === 'codex';
  const selected = { provider: profile.provider, model: profile.model, effort: profile.effort, permission_profile: 'read_only',
    ...(serviceTier !== undefined ? { service_tier: serviceTier } : {}) };
  const response = await fetch(config.api_url + '/v1/execution-authorizations', { method: 'POST', headers,
    signal: AbortSignal.timeout(45_000), body: JSON.stringify({ schema: 1, selected, request: { task,
      provider_preference: profile.provider, capacity_plan: codex ? { codex: 100, claude: 0 } : { codex: 0, claude: 100 },
      executor_contract_version: config.executor_contract.version, executor_contract_sha256: config.executor_contract.sha256,
      available_codex_models: codex ? [{ slug: profile.model, default_effort: profile.effort,
        supported_efforts: [profile.effort], priority: 0 }] : [], required_startup_contract: 1,
      execution_context: { input_utf8_bytes: Buffer.byteLength(task), source_utf8_bytes: 0, history_utf8_bytes: 0,
        execution_permission_profile: 'read_only',
        available_claude_models: codex ? [] : [{ model: profile.model, supported_efforts: [profile.effort] }],
        completion_feedback: { schema: 1, objective_sha256: createHash('sha256').update(task).digest('hex'),
          observations: [] } } } }) });
  return { response, reply: await response.json().catch(() => null) };
}
for (const action of actions) {
  const profile = config.execution_profiles[action];
  assert(profile && ['claude', 'codex'].includes(profile.provider), `${action} is not a signed Claude or Codex profile in this checkout`);
  const started = performance.now();
  const { response, reply } = await authorize(profile, profile.service_tier);
  const pass = response.status === 200 && reply?.action === action && reply?.provider === profile.provider &&
    reply?.startup_contract?.model === profile.model && reply?.startup_contract?.effort === profile.effort;
  results.push({ action, status: pass ? 'PASS' : 'FAIL', httpStatus: response.status,
    milliseconds: Math.round(performance.now() - started) });
}
for (const { name, base, service_tier } of denied) {
  const profile = config.execution_profiles[base];
  assert(profile, `${base} is not a signed profile in this checkout`);
  const started = performance.now();
  const { response, reply } = await authorize(profile, service_tier);
  const pass = response.status !== 200 && !reply?.action;
  results.push({ action: name, expected: 'denied', status: pass ? 'PASS' : 'FAIL', httpStatus: response.status,
    milliseconds: Math.round(performance.now() - started) });
}
const failed = results.filter(result => result.status !== 'PASS');
const report = { at: new Date().toISOString(), modelCalls: 0, routeOnly: true, results,
  ...(failed.length ? { limitation: 'The deployed gateway or its pinned policy bundle does not authorize these ' +
    'profiles yet: deploy the private core, then the gateway, roll over and re-pin the policy bundle, then rerun ' +
    'before publishing or installing the client.' } : {}) };
if (outputPath) fs.writeFileSync(outputPath, JSON.stringify(report, null, 2) + '\n', { mode: 0o600 });
console.log(JSON.stringify(report));
process.exit(failed.length ? 1 : 0);
