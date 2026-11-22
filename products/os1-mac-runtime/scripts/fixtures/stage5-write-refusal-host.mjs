#!/usr/bin/env node
/** Stage 5 fix round 3 (S5-D9, H1): the REAL durable Core
 * (Resources/openclaw-os1-bridge/rcc-runtime.mjs) settles a write attempt as
 * the HOST reported it, on a ranked pair of write candidates. The host side
 * (Tests/OS1ContextTests/Stage5FixRound3Fixture.swift) composes that record
 * from a Claude stream-json or a Codex app-server turn exactly as
 * `os1 rcc-execute` does: the decoder's proof (with the owner's session setup
 * hooks), RCCNativeAttemptOutcome.writeRefusal and failure, and the contract's
 * canonical encoding. Core then re-resolves an attested refusal to the next
 * candidate, or keeps an unattested one effects_uncertain (held, never
 * re-dispatched).
 *
 * Offline and zero quota: a temporary state directory and a fake executor (no
 * provider, model, network or real HOME). The first attempt returns the
 * host's record (its ticket identity filled in); the second writes.
 *
 *   node scripts/fixtures/stage5-write-refusal-host.mjs <claude|codex> <the first attempt's record JSON>
 *
 * Prints {state, error, dispatches, pools, first_attempt_state, re_resolved}.
 */
import './local-model-fixture.mjs';
import {createHash, randomUUID} from 'node:crypto';
import {chmod, mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRCCRuntime, hostContextFingerprint} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

const [provider, raw] = process.argv.slice(2);
if (!['claude', 'codex'].includes(provider) || typeof raw !== 'string') {
  process.stderr.write('usage: stage5-write-refusal-host.mjs <claude|codex> <record JSON>\n');
  process.exit(2);
}
const host = JSON.parse(raw);
const A = 'a1b2c3d4-0001-4a4d-8b24-000000000001', B = 'b5c6d7e8-0002-4e0e-9ff5-000000000002';
const CODEX = 'c0dexacc-0003-4c4c-8c8c-000000000003';
const sha = text => createHash('sha256').update(text).digest('hex');
/** A write row as the host's catalog builder lists it (openclaw-rcc-write-fallback.test.mjs). */
function row(account, {codex = false} = {}) {
  const now = Date.now(), family = codex ? 'openai_codex' : 'anthropic_shared', model = codex ? 'gpt-6-astra' : 'claude-fable-5-1';
  const instance = !codex, scope = 'workspace_write';
  const id = 'cfg-' + sha([codex ? 'codex' : 'claude', account, model, 'max', scope, instance ? family + '@' + account : ''].join('\n')).slice(0, 32);
  return {id, surface: codex ? 'codex' : 'claude', transport: codex ? 'codex_app_server' : 'claude_cli', account_id: account,
    model, effort: 'max', tools: ['read', 'write', 'execute'], scope, permission_profile: scope,
    quota_pool: instance ? family + '@' + account : family, ...(instance ? {pool_family: family} : {}),
    allowed_paths: ['**'], configuration_sha256: sha('config:' + id), availability: 'available',
    availability_observed_at_ms: now - 100, availability_valid_until_ms: now + 30_000, quota_remaining_fraction: .7,
    quota_observed_at_ms: now - 100, quota_valid_until_ms: now + 30_000, quality_state: 'policy_admitted', estimated_cost_units: 1};
}
const TIERS = {'claude-fable-5-1': 'frontier', 'gpt-6-astra': 'frontier'};
// Claude: the session account's row, then the other account's. Codex: the Codex writer, then Claude.
const rows = provider === 'claude' ? [row(A), row(B)] : [row(CODEX, {codex: true}), row(A)];
/** The ticket's identity in the record (the host's own fixture ticket is not Core's). */
const identity = ticket => ({schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
  candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256, selected_config: ticket.selected_config,
  // A dispatched native turn acknowledged its configuration (the host reads it from the native session).
  acknowledged_config: host.dispatch_stage === 'dispatched' ? ticket.selected_config : null, observed_config: null,
  native_receipt: '/private/fixture/receipt-' + ticket.attempt_id});
const written = ticket => ({...identity(ticket), acknowledged_config: ticket.selected_config, status: 'succeeded',
  dispatch_stage: 'dispatched', side_effects: 'confirmed', output: 'done', execution_verified: true, task_verified: false,
  task_quality: 'execution_only', parity_state: 'unverified', usage: {input_tokens: 0, output_tokens: 0},
  native_summary: JSON.stringify({node: ticket.node_id})});

const dir = await mkdtemp(join(tmpdir(), 'os1-rcc-s5d9-'));
await chmod(dir, 0o700);
let runtime = null;
try {
  const tickets = [];
  runtime = await createRCCRuntime({stateDir: join(dir, 'state'), maximumWorkers: 4, maximumReadWorkersPerPool: 2,
    hostAutoPlan: true,
    catalog: async value => ({schema: 1, task_id: value.task_id, request_sha256: value.request_sha256, candidates: rows,
      model_tiers: Object.fromEntries(Object.entries(TIERS).filter(([model]) => rows.some(r => r.model === model))),
      owner_scope: 'workspace_write', chat_lane_eligible: false, request_class: 'writer'}),
    execute: async ticket => { tickets.push(ticket); return tickets.length === 1 ? {...host, ...identity(ticket)} : written(ticket); },
    verifyTask: ({task}) => ({schema: 1, task_id: task.task_id, task_verified: false, output: null,
      parity_state: 'unverified', reason: 'fixture_no_parent_checker'})});
  const policyText = 'S5-D9 host fixture policy: candidates do not grant authority.';
  const text = 'Fix the typo in README.md';
  const hostContext = {workspace: dir, context: null, provider_preference: 'auto', codex_session_id: null, claude_session_id: null,
    require_read_only: false, owner_policy: null};
  const value = {schema: 1, task_id: 'task-' + randomUUID(), request: text, request_sha256: sha(text), objective: text,
    policy_sha256: sha(policyText), source_fingerprint: hostContextFingerprint(hostContext), mode: 'auto', material_refs: [],
    budget: {max_attempts: 2, max_parallel: 4, max_cost_units: null, max_duration_ms: 60_000}, host_context: hostContext,
    policy: {source_sha256: sha('fixture source'), projection_sha256: sha(policyText), text: policyText}};
  await runtime.submit(value);
  const done = await runtime.wait({schema: 1, task_id: value.task_id}, {timeoutMs: 20_000});
  const snapshot = runtime._load(value.task_id);
  process.stdout.write(JSON.stringify({state: done.state, error: done.error ?? null, dispatches: tickets.length,
    pools: tickets.map(ticket => ticket.selected_config.quota_pool),
    first_attempt_state: snapshot.children[0]?.attempt_history?.[0]?.state ?? null,
    re_resolved: runtime.events({schema: 1, task_id: value.task_id}).some(event => event.kind === 'candidate_re_resolved')}) + '\n');
} finally {
  if (runtime) await runtime.close();
  await rm(dir, {recursive: true, force: true});
}
