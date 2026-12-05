// Release 7a phase 2, slice C2 (PLAN-7A-P2 step 5 item 7; DESIGN-7A §2.3 rows 6-7, §4.3, §8.1 T-K1..T-K4).
// Core accepts a uniform service-tier catalog and nothing else (T-K1); prices a tier row at its twin's rate times the
// published multiplier, provisional, basis suffixed, unpriced without a multiplier (T-K3); the S7-L4 Ultrafast
// allowance guard (T-K4); a Standard row and an un-named catalog are untouched. Pure functions on the recorded owner
// catalogs (routing-law-replay); no provider, model, network or HOME state. T-K2 (the ticket copy) is covered by the
// host's ExecutionTicket decode in the Swift slice-C fixture and the live check; `_ticket` needs a full runtime.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {lawCatalog} from '../routing-law-replay.mjs';
import {hostContextFingerprint, lawRowRate, lawServiceTierRate, routingLawTable, validateCatalog}
  from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const TABLE = routingLawTable();
const OWNER = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'routing-law-owner-questions.json'), 'utf8'));
const q1 = OWNER.questions[0];
const base = lawCatalog(q1, q1.intent);
function taskOf(catalog) {
  const policyText = 'fixture policy';
  const host = {workspace: '/tmp/rcc-7a', context: null, provider_preference: 'auto', codex_session_id: null,
    claude_session_id: null, require_read_only: false, owner_policy: null};
  return {schema: 1, task_id: catalog.task_id, request: q1.request, request_sha256: catalog.request_sha256, objective: q1.request,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60000, max_native_dispatches: 16},
    host_context: host, policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText},
    ...(catalog.routing_intent_v2 ? {routing_intent_policy_version: catalog.routing_intent_v2.version} : {})};
}
const codexRows = base.candidates.filter(c => c.transport === 'codex_app_server');
// Every row kept (the catalog's model facts name them all); Codex rows carry the tier, the others none.
const tiered = tier => ({...base, service_tier: tier,
  candidates: base.candidates.map(c => c.transport === 'codex_app_server' ? {...c, service_tier: tier} : c)});

test('T-K0: the recorded catalog has Codex rows and validates un-named', () => {
  assert.ok(codexRows.length > 0);
  assert.doesNotThrow(() => validateCatalog(base, taskOf(base)));
});

test('T-K1: a uniform tier catalog passes; a mixed catalog, a tier row without the catalog key, a tier on a non-Codex row and an unknown id are rejected', () => {
  for (const tier of ['priority', 'ultrafast', 'default']) assert.doesNotThrow(() => validateCatalog(tiered(tier), taskOf(base)), tier);
  const mixed = {...tiered('priority'), candidates: tiered('priority').candidates.map(c => c.id === codexRows[0].id ? codexRows[0] : c)};
  assert.throws(() => validateCatalog(mixed, taskOf(base)), 'a Standard row in a Fast catalog');
  const unmarked = {...base, candidates: [{...codexRows[0], service_tier: 'priority'}, ...base.candidates.slice(1)]};
  assert.throws(() => validateCatalog(unmarked, taskOf(base)), 'a tier row in an un-named catalog');
  const other = base.candidates.find(c => c.transport !== 'codex_app_server');
  if (other) assert.throws(() => validateCatalog({...tiered('priority'),
    candidates: tiered('priority').candidates.map(c => c.id === other.id ? {...c, service_tier: 'priority'} : c)}, taskOf(base)), 'a tier on a non-Codex row');
  assert.throws(() => validateCatalog(tiered('flex'), taskOf(base)), 'an unknown tier id');
});

test('T-K3: a tier row is its twin x m, provisional, basis suffixed; unpriced without a multiplier; Standard untouched', () => {
  const now = q1.now_ms ?? Date.now();
  const row = codexRows.find(c => TABLE.service_tiers.tiers.priority.multiplier[c.model] !== undefined) ?? codexRows[0];
  const twin = lawRowRate(base, TABLE, row, now);
  assert.deepEqual(lawServiceTierRate(TABLE, row, twin), twin, 'a Standard row is unchanged');
  assert.deepEqual(lawServiceTierRate(TABLE, {...row, service_tier: 'default'}, twin), twin, 'a default row is unchanged');
  const m = TABLE.service_tiers.tiers.priority.multiplier[row.model];
  const fast = lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, twin);
  if (m !== undefined && twin.rate !== null && Number.isFinite(twin.rate)) {
    assert.equal(fast.rate, twin.rate * m);
    assert.equal(fast.provisional, true);
    assert.equal(fast.basis, twin.basis + '_service_tier_priority');
  }
  const unpriced = lawServiceTierRate(TABLE, {...row, model: 'gpt-5.6-sol', service_tier: 'priority'}, {...twin, rate: 1});
  assert.equal(unpriced.rate, null); assert.equal(unpriced.basis, 'service_tier_unpriced');
});

test('T-K4: the Ultrafast allowance guard (S7-L4); Fast has none', () => {
  const rate = {rate: 2, basis: 'observed_window', provisional: false, binding: {kappa: 1, remaining: 0.1}};
  const row = {model: 'gpt-6.2-astra', service_tier: 'ultrafast'};
  assert.equal(lawServiceTierRate(TABLE, row, rate, 0.01).rate, Infinity, '2 x 0.01 x 1 x 6 > 0.1');
  assert.equal(lawServiceTierRate(TABLE, row, rate, 0.001).rate, 2 * 6, '2 x 0.001 x 6 < 0.1');
  assert.equal(lawServiceTierRate(TABLE, {...row, service_tier: 'priority'}, rate, 1).rate, 2 * 2, 'Fast has no guard');
});
