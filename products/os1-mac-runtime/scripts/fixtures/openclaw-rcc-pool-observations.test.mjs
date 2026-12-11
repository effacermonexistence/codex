// Audit 2026-12-08: synthetic quota observations only; no owner corpus, provider, network or HOME state.
import './local-model-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash, randomUUID} from 'node:crypto';
import {chmodSync, existsSync, linkSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync,
  rmSync, statSync, symlinkSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint, openPoolObservationLog, ROUTING_LAW_POLICY,
  ROUTING_LAW_TABLE_SHA256, routingLawTable} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const sha = text => createHash('sha256').update(text).digest('hex');
const POOL = 'openai_codex@fixture-pool';
const labels = ['SENTINEL_PLAN_LABEL', 'SENTINEL_ACCOUNT_LABEL', 'SENTINEL_SCOPE_LABEL'];
const observationAt = observed_at_ms => ({observed_at_ms, valid_until_ms: observed_at_ms + 600_000,
  plan: 'codex:promax', plan_source: 'rate_limit_snapshot', ordinary_usage_allowed: true,
  plan_label: labels[0], account_label: labels[1], windows: [{window_minutes: 10080, used_percent: 25,
    resets_at_ms: observed_at_ms + 604_800_000, bucket: 'all', applies_to: ['gpt-6-astra'],
    share_of_weekly: 1, scope_label: labels[2]}]});
const recordAt = (observed_at_ms = 1000) => ({schema: 1, logged_at_ms: 2000, pool: POOL,
  observed_at_ms, valid_until_ms: observed_at_ms + 600_000,
  windows: [{window_minutes: 300, used_percent: 25, resets_at_ms: observed_at_ms + 18_000_000}]});
function directory() {
  const dir = realpathSync(mkdtempSync(join(tmpdir(), 'os1-pool-observations-')));
  chmodSync(dir, 0o700);
  return dir;
}
function temporary(t) {
  const dir = directory();
  t.after(() => rmSync(dir, {recursive: true, force: true}));
  return dir;
}
const records = path => readFileSync(path, 'utf8').trimEnd().split('\n').map(line => JSON.parse(line));
const mode = path => statSync(path).mode & 0o777;

test('append writes exactly one JSON line in field order, with a 0700 directory and 0600 file', t => {
  const log = openPoolObservationLog(temporary(t)), record = recordAt();
  assert.ok(Object.isFrozen(log));
  assert.equal(log.append(record), true);
  assert.equal(readFileSync(log.path, 'utf8'), JSON.stringify(record) + '\n');
  assert.deepEqual(records(log.path), [record]);
  assert.equal(mode(log.directory), 0o700);
  assert.equal(mode(log.path), 0o600);
  assert.equal(existsSync(log.rotatedPath), false);
});

test('rotation keeps exactly one private previous generation and starts a new current file', t => {
  const first = recordAt(), second = recordAt(1001), third = recordAt(1002);
  const maxBytes = Buffer.byteLength(JSON.stringify(first) + '\n');
  const log = openPoolObservationLog(temporary(t), {maxBytes});
  assert.equal(log.append(first), true, 'a line exactly at maxBytes does not rotate');
  assert.equal(existsSync(log.rotatedPath), false);
  assert.equal(log.append(second), true);
  assert.deepEqual(records(log.rotatedPath), [first]);
  assert.deepEqual(records(log.path), [second]);
  assert.equal(log.append(third), true);
  assert.deepEqual(records(log.rotatedPath), [second], 'the oldest generation is replaced');
  assert.deepEqual(records(log.path), [third]);
  assert.deepEqual(readdirSync(log.directory).sort(), ['pool-observations.1.jsonl', 'pool-observations.jsonl']);
  assert.equal(mode(log.directory), 0o700);
  for (const path of [log.path, log.rotatedPath]) {
    assert.equal(mode(path), 0o600);
    assert.ok(statSync(path).size <= maxBytes);
  }
});

test('a symlink at the current file path fails closed without writing through it', t => {
  const dir = temporary(t), log = openPoolObservationLog(dir), target = join(dir, 'decoy');
  mkdirSync(log.directory, {mode: 0o700});
  writeFileSync(target, 'untouched', {mode: 0o600});
  symlinkSync(target, log.path);
  assert.throws(() => log.append(recordAt()));
  assert.equal(readFileSync(target, 'utf8'), 'untouched');
  assert.equal(existsSync(log.rotatedPath), false);
});

test('a directory at the current file path fails closed', t => {
  const log = openPoolObservationLog(temporary(t));
  mkdirSync(log.path, {recursive: true, mode: 0o700});
  assert.throws(() => log.append(recordAt()));
  assert.deepEqual(readdirSync(log.path), []);
});

test('a group-readable observation directory fails closed rather than repairing its mode', t => {
  const log = openPoolObservationLog(temporary(t));
  mkdirSync(log.directory, {mode: 0o700});
  chmodSync(log.directory, 0o750);
  assert.throws(() => log.append(recordAt()), {code: 'pool_observation_directory_not_private'});
  assert.equal(mode(log.directory), 0o750);
  assert.deepEqual(readdirSync(log.directory), []);
});

test('a hard-linked current file fails closed without changing the shared file', t => {
  const dir = temporary(t), log = openPoolObservationLog(dir), target = join(dir, 'decoy');
  mkdirSync(log.directory, {mode: 0o700});
  writeFileSync(target, 'untouched', {mode: 0o600});
  linkSync(target, log.path);
  assert.throws(() => log.append(recordAt()), {code: 'pool_observation_file_invalid'});
  assert.equal(readFileSync(target, 'utf8'), 'untouched');
});

test('a symlink at the previous generation fails closed without replacing it', t => {
  const dir = temporary(t), log = openPoolObservationLog(dir), target = join(dir, 'decoy');
  mkdirSync(log.directory, {mode: 0o700});
  writeFileSync(target, 'untouched', {mode: 0o600});
  symlinkSync(target, log.rotatedPath);
  assert.throws(() => log.append(recordAt()));
  assert.equal(readFileSync(target, 'utf8'), 'untouched');
  assert.equal(existsSync(log.path), false);
});

test('a previous generation that is not private fails closed and is not replaced', t => {
  const first = recordAt(), maxBytes = Buffer.byteLength(JSON.stringify(first) + '\n');
  const log = openPoolObservationLog(temporary(t), {maxBytes});
  assert.equal(log.append(first), true);
  writeFileSync(log.rotatedPath, 'foreign\n', {mode: 0o600});
  chmodSync(log.rotatedPath, 0o644);
  assert.throws(() => log.append(recordAt(1001)), /pool_observation_file_not_private/);
  assert.equal(readFileSync(log.rotatedPath, 'utf8'), 'foreign\n');
  assert.deepEqual(records(log.path), [first]);
});

test('an oversized record returns false and leaves existing bytes unchanged', t => {
  const log = openPoolObservationLog(temporary(t));
  const record = recordAt();
  assert.equal(log.append(record), true);
  const before = readFileSync(log.path);
  const oversized = {...record, windows: [{...record.windows[0], applies_to: ['x'.repeat(4096)]}]};
  assert.equal(log.append(oversized), false);
  assert.deepEqual(readFileSync(log.path), before);
  assert.equal(existsSync(log.rotatedPath), false);
});

test('a torn write is preserved and the next record starts on a fresh line', t => {
  const log = openPoolObservationLog(temporary(t)), record = recordAt();
  mkdirSync(log.directory, {mode: 0o700});
  writeFileSync(log.path, '{"torn":', {mode: 0o600});
  assert.equal(log.append(record), true);
  assert.equal(readFileSync(log.path, 'utf8'), '{"torn":\n' + JSON.stringify(record) + '\n');
});

async function runtimeHarness(t, observation, {blocked = false, onExecute = null} = {}) {
  const dir = directory(), stateDir = join(dir, 'state'), workspace = join(dir, 'workspace');
  let runtime;
  t.after(async () => {
    try { await runtime?.close(); } finally { rmSync(dir, {recursive: true, force: true}); }
  });
  mkdirSync(stateDir, {mode: 0o700}); mkdirSync(workspace, {mode: 0o700});
  if (blocked) writeFileSync(join(stateDir, 'quota-observations'), 'not a directory', {mode: 0o600});
  const table = routingLawTable(), model = table.references.openai_codex;
  const effort = table.reference_efforts.openai_codex[0];
  let latest = observation, catalogCalls = 0;
  const tickets = [];
  runtime = await createRCCRuntime({stateDir, maximumWorkers: 2, maximumReadWorkersPerPool: 2, hostAutoPlan: true,
    catalog: async task => {
      const now = Date.now();
      const row = {id: 'fixture-row', surface: 'codex', transport: 'codex_app_server', account_id: 'fixture-pool',
        model, effort, tools: ['read'], scope: 'read_only', permission_profile: 'read_only', quota_pool: POOL,
        pool_family: 'openai_codex', allowed_paths: [], configuration_sha256: sha('fixture configuration'),
        availability: 'available', availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 600_000,
        quota_remaining_fraction: .75, quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 600_000,
        quality_state: 'policy_admitted', estimated_cost_units: 1};
      catalogCalls += 1;
      return {schema: 1, task_id: task.task_id, request_sha256: task.request_sha256,
        candidates: [row], model_tiers: {[model]: 'frontier'}, owner_scope: 'read_only', chat_lane_eligible: false,
        request_class: 'readonly_lookup', routing_law: {schema: 1, policy: ROUTING_LAW_POLICY,
          table_sha256: ROUTING_LAW_TABLE_SHA256, reader: 'none', reading: null, reference_request: true,
          pools: {[POOL]: latest, anthropic_shared: null}}};
    },
    execute: async ticket => {
      tickets.push(ticket);
      if (onExecute) await onExecute(ticket, {runtime, setObservation: value => { latest = value; }});
      return {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
        candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
        selected_config: ticket.selected_config, acknowledged_config: ticket.selected_config, observed_config: null,
        status: 'succeeded', dispatch_stage: 'dispatched', side_effects: 'none', output: 'answer', execution_verified: true,
        task_verified: false, task_quality: 'execution_only', parity_state: 'unverified',
        native_receipt: '/private/fixture/receipt-' + ticket.attempt_id, usage: {input_tokens: 4, output_tokens: 2},
        native_summary: JSON.stringify({node: ticket.node_id})};
    },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  const run = async () => {
    const text = 'Explain the interval rule in the synthetic workspace.', policy = 'Fixture: candidates grant no authority.';
    const host = {workspace, context: null, provider_preference: 'auto', codex_session_id: null,
      claude_session_id: null, require_read_only: true, owner_policy: null};
    const task = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
      policy_sha256: sha(policy), source_fingerprint: hostContextFingerprint(host), mode: 'auto', material_refs: [],
      budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: host,
      policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policy), text: policy}};
    const before = tickets.length;
    await runtime.submit(task);
    const done = await runtime.wait({schema: 1, task_id: task.task_id}, {timeoutMs: 20_000});
    assert.equal(done.state, 'returned_unverified', done.error);
    assert.equal(tickets.length - before, 1, 'one synthetic dispatch per task');
    return done;
  };
  return {runtime, run, tickets, stateDir, path: join(stateDir, 'quota-observations', 'pool-observations.jsonl'),
    setObservation: value => { latest = value; }, catalogCalls: () => catalogCalls};
}

test('runtime logs once per pool/time, omits all labels, skips null and older observations, and accepts a newer one', async t => {
  const first = observationAt(Date.now() - 1000), h = await runtimeHarness(t, first);
  await h.run();
  const [record] = records(h.path);
  assert.equal(records(h.path).length, 1);
  assert.deepEqual(record, {schema: 1, logged_at_ms: record.logged_at_ms, pool: POOL,
    observed_at_ms: first.observed_at_ms, valid_until_ms: first.valid_until_ms,
    plan: first.plan, plan_source: first.plan_source, ordinary_usage_allowed: true,
    windows: [{window_minutes: 10080, used_percent: 25, resets_at_ms: first.windows[0].resets_at_ms,
      bucket: 'all', applies_to: ['gpt-6-astra'], share_of_weekly: 1}]});
  assert.deepEqual(Object.keys(record), ['schema', 'logged_at_ms', 'pool', 'observed_at_ms', 'valid_until_ms',
    'plan', 'plan_source', 'ordinary_usage_allowed', 'windows']);
  assert.deepEqual(Object.keys(record.windows[0]), ['window_minutes', 'used_percent', 'resets_at_ms',
    'bucket', 'applies_to', 'share_of_weekly']);
  assert.ok(Number.isSafeInteger(record.logged_at_ms) && record.logged_at_ms >= first.observed_at_ms);
  for (const label of labels) assert.equal(readFileSync(h.path, 'utf8').includes(label), false);
  assert.ok(h.catalogCalls() >= 1, 'the first bind asked the host for a catalog');
  await h.run();
  assert.equal(records(h.path).length, 1, 'same observation in a second task adds nothing');
  const newer = observationAt(first.observed_at_ms + 1);
  newer.windows[0].used_percent = 30;
  h.setObservation(newer);
  await h.run();
  assert.equal(records(h.path).length, 2);
  const next = records(h.path)[1];
  assert.deepEqual(next, {...record, logged_at_ms: next.logged_at_ms, observed_at_ms: newer.observed_at_ms,
    valid_until_ms: newer.valid_until_ms,
    windows: [{...record.windows[0], used_percent: 30, resets_at_ms: newer.windows[0].resets_at_ms}]});
  h.setObservation(first);
  await h.run();
  assert.equal(records(h.path).length, 2, 'an older observation is not appended');
  assert.ok(records(h.path).every(item => item.pool === POOL), 'the null pool never creates a record');
  await h.runtime.close();
  const before = readFileSync(h.path);
  assert.doesNotThrow(() => h.runtime._recordPoolObservations({routing_law: {pools: {
    [POOL]: observationAt(first.observed_at_ms + 2)}}}));
  assert.deepEqual(readFileSync(h.path), before, 'a closed runtime does not write');
});

test('the memory of written observations is bounded: past 64 pool identities it starts again', async t => {
  const h = await runtimeHarness(t, observationAt(Date.now() - 1000));
  const pools = Object.fromEntries(Array.from({length: 70}, (_, i) => ['openai_codex@fixture-' + i, observationAt(1_000_000 + i)]));
  h.runtime._recordPoolObservations({routing_law: {pools}});
  assert.equal(records(h.path).length, 70, 'every new pool observation is written');
  assert.ok(h.runtime.poolObservationTimes.size <= 64, 'the map never holds more than 64 pools');
  h.runtime._recordPoolObservations({routing_law: {pools}});
  assert.ok(records(h.path).length > 70 && records(h.path).length <= 140, 'a forgotten pool is written again, never more than once a call');
});

test('a catalog refresh on the real runtime records the newer observation it binds', async t => {
  const first = observationAt(Date.now() - 1000), second = observationAt(first.observed_at_ms + 1);
  second.windows[0].used_percent = 26;
  let refreshed = 0;
  // Core's own callers reach _refreshCatalog before a dispatch whose bound catalog is no longer reusable and before
  // an escalation; here it runs once while the task is active, with a newer observation from the host.
  const h = await runtimeHarness(t, first, {onExecute: async (ticket, {runtime, setObservation}) => {
    setObservation(second);
    await runtime._refreshCatalog(ticket.task_id, [ticket.candidate_id]);
    refreshed += 1;
  }});
  await h.run();
  assert.equal(refreshed, 1);
  assert.ok(h.catalogCalls() >= 2, 'the bind and the refresh both asked the host');
  assert.deepEqual(records(h.path).map(record => [record.observed_at_ms, record.windows[0].used_percent]),
    [[first.observed_at_ms, 25], [second.observed_at_ms, 26]]);
});

// The three places where a host catalog passes validateCatalog: the first bind, the full catalog after deferred probes
// and the refresh. The first and the third are exercised above on the real runtime; a deferred build needs the host's
// recorded catalogs, so all three are also pinned at source: each hook is the statement right after its validation.
test('each of the three catalog hooks directly follows its validateCatalog (source pin)', () => {
  const source = readFileSync(new URL('../../Resources/openclaw-os1-bridge/rcc-runtime.mjs', import.meta.url), 'utf8');
  for (const [name, text] of [
    ['first bind', '      catalog = validateCatalog(built, task);\n      this._recordPoolObservations(catalog);\n'],
    ['full catalog after deferred probes', '        full = validateCatalog(built, task);\n        this._recordPoolObservations(full);\n'],
    ['refresh', '      fresh = validateCatalog(built, executionTask(prior));\n      this._recordPoolObservations(fresh);\n']])
    assert.ok(source.includes(text), name);
  assert.equal(source.split('this._recordPoolObservations(').length - 1, 3, 'exactly three call sites');
  assert.equal(source.split('validateCatalog(built, ').length - 1, 3, 'and exactly three validated host catalogs');
});

test('a file blocking the observation directory cannot change runtime completion or dispatch', async t => {
  const observation = observationAt(Date.now() - 1000);
  const normal = await runtimeHarness(t, observation), blocked = await runtimeHarness(t, observation, {blocked: true});
  const normalDone = await normal.run(), blockedDone = await blocked.run();
  // Aggregate receipt paths contain task/attempt identities; compare the actual outcome and exact dispatch config.
  const outcome = (done, h) => ({state: done.state, error: done.error,
    result: {output: done.result.output, execution_verified: done.result.execution_verified,
      task_verified: done.result.task_verified, task_quality: done.result.task_quality, parity_state: done.result.parity_state},
    dispatches: h.tickets.map(ticket => ({candidate_id: ticket.candidate_id, selected_config: ticket.selected_config}))});
  assert.deepEqual(outcome(blockedDone, blocked), outcome(normalDone, normal));
  assert.equal(readFileSync(join(blocked.stateDir, 'quota-observations'), 'utf8'), 'not a directory');
  assert.equal(existsSync(blocked.path), false);
});
