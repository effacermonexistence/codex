import { createHash, randomUUID } from 'node:crypto';
import { constants } from 'node:fs';
import { open, mkdir, lstat, writeFile, readFile, chmod, unlink } from 'node:fs/promises';
import { join, dirname, basename, isAbsolute } from 'node:path';
import { spawn } from 'node:child_process';
import { AsyncResource } from 'node:async_hooks';
import { createRCCRuntime, effectiveExplicitRoutes, explicitRouteNodeID, explicitTierRouting,
  localWorkerRow, ownerCollectionOutput, OWNER_CONTROL_SOURCE_KINDS, RCCRuntimeError } from './rcc-runtime.mjs';
import {decodeAdaptiveRoutingPolicy} from './adaptive-routing-policy.mjs';
import {createLocalPlanPlanner, LOCAL_PLAN_LIMITS} from './local-plan-planner.mjs';
import {loadFrozenRouteArtifacts} from './frozen-route-artifacts.mjs';
import {createFrozenRoutePredictor} from './frozen-route-predictor.mjs';
import {loadLivePlanCapability} from './adaptive-plan-host.mjs';
import {loadHostCalibratedRouteRegistration, loadCalibratedRouteEvidence} from './calibrated-route-evidence.mjs';
import {createCalibratedRoutePredictor} from './calibrated-route-predictor.mjs';

const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const HASH = /^[a-f0-9]{64}$/;
// Build 446 (DESIGN-5 §B): the host's one local model, configured from this
// plugin's config (`local_model`) at registration; resource-usage.mjs holds it.
import {LOCAL_MODEL as LOCAL_MODEL_NAME, configureLocalModel, localModelID} from './resource-usage.mjs';

async function verifyNative() {
  const file = process.env.OS1_RCC_NATIVE_PATH;
  const expected = process.env.OS1_RCC_NATIVE_SHA256;
  if (!isAbsolute(file ?? '') || !HASH.test(expected ?? '')) throw Error('native_identity_unavailable');
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const st = await handle.stat();
    if (!st.isFile() || st.size > 200_000_000 || sha(await handle.readFile()) !== expected)
      throw Error('native_identity_changed');
  } finally { await handle.close(); }
  return file;
}

/** The cancel ladder of one native operation: after the marker, the native
 * CLI gets NATIVE_CANCEL_GRACE_MS to end by itself, then SIGTERM, then
 * SIGKILL after NATIVE_CANCEL_KILL_MS more. */
export const NATIVE_CANCEL_GRACE_MS = 6_000;
export const NATIVE_CANCEL_KILL_MS = 2_000;
/** Margin for the marker fsync, the exit and close, the stderr file, the
 * receipt re-read and the event loop. */
export const CORE_CANCEL_MARGIN_MS = 2_000;
/** 8i: the Core's cancel grace (how long a cancelled attempt's record may take
 * to return) sits ABOVE the whole ladder, so a record the CLI returns inside
 * its own grace is never dropped; and below the Swift observer, which gives
 * up 15 s after it decided to cancel. 10 s leaves 4.5 s for the cancel RPC
 * and one status read. The Core's own default (5 s) stays for other hosts. */
export const CORE_CANCEL_GRACE_MS = NATIVE_CANCEL_GRACE_MS + NATIVE_CANCEL_KILL_MS + CORE_CANCEL_MARGIN_MS;

/** One exact native transport operation. No shell, PATH command resolution,
 * fallback account, routing decision, API key, or autonomous retry. */
export async function nativeOperation(operation, payload, signal,
                                      {cancelGraceMs = NATIVE_CANCEL_GRACE_MS, cancelKillMs = NATIVE_CANCEL_KILL_MS} = {}) {
  if (!['rcc-intent', 'rcc-catalog', 'rcc-adapter', 'rcc-stage', 'rcc-install-status',
    'rcc-install-cancel', 'rcc-quality-decision', 'rcc-task-verify', 'rcc-owner-control',
    'rcc-owner-control-retained'].includes(operation)) throw Error('native_operation_denied');
  if (!Number.isSafeInteger(cancelGraceMs) || cancelGraceMs < 100 || cancelGraceMs > 30_000 ||
      !Number.isSafeInteger(cancelKillMs) || cancelKillMs < 100 || cancelKillMs > 10_000)
    throw Error('native_cancel_bounds_invalid');
  const native = await verifyNative();
  const root = process.env.OS1_RCC_STATE_ROOT;
  if (!isAbsolute(root ?? '')) throw Error('state_root_unavailable');
  const inputs = join(root, 'native-inputs');
  await mkdir(inputs, { recursive: true, mode: 0o700 }); await chmod(inputs, 0o700);
  const file = join(inputs, `${randomUUID()}.json`);
  const cancelFile = file + '.cancel';
  await writeFile(file, JSON.stringify(payload), { flag: 'wx', mode: 0o600 });
  const home = process.env.OS1_RCC_NATIVE_HOME;
  if (!isAbsolute(home ?? '')) throw Error('native_home_unavailable');
  // The native executor must not inherit the Gateway token/config locator,
  // planner runtime or an ambient credential/account override.
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
    ['PATH', 'USER', 'LOGNAME', 'TMPDIR', 'LANG'].includes(key) || key.startsWith('LC_')));
  env.HOME = home; env.OS1_RCC_ADAPTER_CHILD = '1';
  // Build 447 (review): the routing-law switch's one-shot override reaches
  // the catalog builder that reads it (RoutingLaw.policy), and only its exact
  // values (release 9a: law_9a); the persistent switch is ~/.os1/routing-policy.json.
  if (operation === 'rcc-catalog' && ['law_446', 'law_447', 'law_9a'].includes(process.env.OS1_ROUTING_POLICY))
    env.OS1_ROUTING_POLICY = process.env.OS1_ROUTING_POLICY;
  // ExecutionCancellation in the native CLI already polls this exact marker.
  // It must reach that CLI but never another unrelated provider/session.
  const cancellable = operation === 'rcc-adapter' || operation === 'rcc-stage';
  if (cancellable) env.OS1_CANCEL_FILE = cancelFile;
  for (const key of ['OPENAI_API_KEY', 'ANTHROPIC_API_KEY', 'CLAUDE_CODE_OAUTH_TOKEN', 'OPENAI_AUTH_TOKEN']) delete env[key];
  const flag = operation === 'rcc-adapter' || operation === 'rcc-stage' ? '--ticket-file' : '--request-file';
  let markerWrite = Promise.resolve();
  let abortObserved = false;
  try {
    return await new Promise((resolve, reject) => {
      let output = Buffer.alloc(0), stderr = Buffer.alloc(0), overflow = false;
      const child = spawn(native, [operation, flag, file], { env, stdio: ['ignore', 'pipe', 'pipe'] });
      let closed = false, processExited = false, cancelRequested = false, graceTimer, killTimer;
      const clearCancellation = () => {
        closed = true;
        if (graceTimer) clearTimeout(graceTimer);
        if (killTimer) clearTimeout(killTimer);
        signal?.removeEventListener('abort', cancel);
      };
      const escalate = () => {
        if (closed || processExited) return;
        if (!child.kill('SIGTERM')) return;
        killTimer = setTimeout(() => { if (!closed && !processExited) child.kill('SIGKILL'); }, cancelKillMs);
        killTimer.unref?.();
      };
      const cancel = () => {
        if (closed || processExited || cancelRequested) return;
        cancelRequested = true;
        abortObserved = true;
        // Marker precedes termination so the native transport can interrupt
        // the exact Codex/Claude turn and drain its own child. Never infer
        // descendant custody from this direct PID alone.
        markerWrite = (async () => {
          try {
            const handle = await open(cancelFile,
              constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW, 0o600);
            try { await handle.writeFile('cancel\n'); await handle.sync(); }
            finally { await handle.close(); }
            if (!closed) {
              graceTimer = setTimeout(escalate, cancelGraceMs);
              graceTimer.unref?.();
            }
          } catch {
            // If the bounded private marker cannot be written, no graceful
            // cancellation can be claimed. Stop only the exact child now.
            escalate();
          }
        })();
      };
      signal?.addEventListener('abort', cancel, { once: true });
      if (signal?.aborted) cancel();
      child.stdout.on('data', data => {
        if (output.length + data.length > 2_000_000) {
          overflow = true;
          if (cancellable) cancel();
          else child.kill('SIGTERM');
        } else output = Buffer.concat([output, data]);
      });
      child.stderr.on('data', data => { if (stderr.length < 256_000) stderr = Buffer.concat([stderr, data.subarray(0, 256_000 - stderr.length)]); });
      child.once('exit', () => {
        processExited = true;
        if (graceTimer) clearTimeout(graceTimer);
        if (killTimer) clearTimeout(killTimer);
      });
      child.once('error', error => { clearCancellation(); reject(error); });
      child.once('close', async code => {
        clearCancellation();
        // Preserve raw failed output privately, never print it into the owner's chat.
        await writeFile(file + '.stderr', stderr, { mode: 0o600 }).catch(() => {});
        if (overflow || code !== 0) return reject(Error(overflow ? 'native_output_overflow' : 'native_operation_failed'));
        try { resolve(JSON.parse(output.toString('utf8'))); } catch { reject(Error('native_record_invalid')); }
      });
    });
  } finally {
    await markerWrite.catch(() => {});
    await unlink(file).catch(() => {});
    // Keep an abort marker as a private tombstone. The direct CLI may have
    // exited before an independently spawned backend turn fully stopped;
    // deleting the marker here would let a descendant miss cancellation.
    if (!abortObserved) await unlink(cancelFile).catch(() => {});
  }
}

function policy(task) {
  const snapshot = task.host_context?.owner_policy;
  const text = snapshot ? snapshot.routing + '\n' + snapshot.projection : process.env.OS1_RCC_PUBLIC_POLICY;
  if (typeof text !== 'string' || !text || sha(Buffer.from(text)) !== task.policy_sha256)
    throw new RCCRuntimeError('rcc_policy_binding_failed');
  return text;
}

// The only task-quality verifier currently registered in the OpenClaw owner.
// It checks an exact host-parsed multi-surface arithmetic request using the
// actual native execution receipts. It is not a model critic, a generic
// completion judge, or a flagship-quality/parity certificate. Its family is
// every operator the host's route-all parser sends ("+", "-", "*"; the same
// grammar as Core's pureArithmetic, nine digits a side, a signed result).
export const arithmeticResult = instruction => {
  const parts = /^\s*(-?\d{1,9})\s*([+*\-])\s*(-?\d{1,9})\s*$/u.exec(instruction);
  if (!parts) return null;
  const a = BigInt(parts[1]), b = BigInt(parts[3]);
  return (parts[2] === '+' ? a + b : parts[2] === '*' ? a * b : a - b).toString();
};
/** Already-admitted exact route diagnostics need no model to rediscover a
 * DAG whose recipients/payloads are fixed. This creates AGENT nodes, never
 * answers: every named worker still executes and its actual receipt is
 * verified. The same downstream host resolver honors model/effort/quota and
 * permission gates. Legacy catalogs and every non-exact task abstain.
 * Original route ordinals survive skipped/dropped routes. No owner policy,
 * conversation context, task identity or native source context is altered.
 * Build 407: the host builds every explicit route plan itself (Core
 * hostPlan, the same nodes for any payload); this exact-arithmetic form is
 * kept as the documented reference shape and is no longer on the request path. */
export function deterministicExplicitArithmeticPlan(task, catalog) {
  if (!explicitTierRouting(task, catalog) || task?.host_context?.require_read_only !== true ||
      !Array.isArray(task.material_refs) || task.material_refs.length !== 0 ||
      catalog?.schema !== 1 || catalog.task_id !== task.task_id ||
      catalog.request_sha256 !== task.request_sha256 || !Array.isArray(catalog.candidates) ||
      catalog.candidates.length === 0 || catalog.candidates.length > 256) return null;
  const original = task.host_context.explicit_routes, effective = effectiveExplicitRoutes(task);
  if (!Array.isArray(original) || original.length === 0 || original.length > 8 ||
      !Array.isArray(effective) || effective.length === 0 ||
      effective.some(route => !['local', 'codex', 'claude', 'claude-chat'].includes(route?.surface) ||
        typeof route?.instruction !== 'string' || arithmeticResult(route.instruction) === null)) return null;
  return {schema: 1, task_id: task.task_id, request_sha256: task.request_sha256,
    nodes: original.flatMap((route, index) => effective.includes(route) ? [{
      id: explicitRouteNodeID(index), instruction: route.instruction, dependencies: [], kind: 'agent',
      route_class: 'trivial', scope: 'read_only', owned_paths: [], context_refs: []}] : [])};
}
const stableJSON = value => Array.isArray(value) ? `[${value.map(stableJSON).join(',')}]` :
  value !== null && typeof value === 'object' ?
    `{${Object.keys(value).sort().map(key => `${JSON.stringify(key)}:${stableJSON(value[key])}`).join(',')}}` :
    JSON.stringify(value);
/** The local completion's own receipt: the pinned Ollama model answered
 * through the direct provider path and stopped normally. Shared by intent
 * resolution and the local execution surface, each with its own typed code. */
export function assertLocalModelCompletion(result, code) {
  if (result?.provider !== 'ollama' ||
      LOCAL_MODEL_NAME === null || ![LOCAL_MODEL_NAME, localModelID()].includes(result?.model) ||
      result?.execution?.mode !== 'direct-provider' ||
      result?.execution?.owner?.kind !== 'provider' ||
      result?.execution?.owner?.id !== 'ollama' ||
      (result.responseModel != null && ![LOCAL_MODEL_NAME, localModelID()].includes(result.responseModel)) ||
      (result.stopReason != null && result.stopReason !== 'stop') ||
      typeof result?.text !== 'string')
    throw new RCCRuntimeError(code);
  return result.text;
}

// The intent resolver's own visible prompt bytes (policy + compiler prompt +
// input); OpenClaw's hidden system overhead is outside this bound.
const MAX_INTENT_INPUT_BYTES = 48_000;

/** A compiler operation inside the SAME Core task, not a second task owner.
 * Native code owns source/payload/recipient admission; OpenClaw owns the local
 * candidate completion, deadline/cancellation and subsequent dispatch. Neither
 * a JSON classifier answer nor a native operation creates provider authority. */
export function routingIntentResolver({complete, native = nativeOperation,
  lifetimeSignal = () => null, stateDir = null}) {
  return async ({task, signal, observeResourceUsage}) => {
    const operationID = randomUUID();
    let modelStarted = false, noModelObserved = false;
    const observe = (state, usage, elapsedMS, reason = null) => {
      // Only metadata, never the prompt, answer, credentials or model thinking.
      // Core owns persistence; a broken optional observer cannot alter routing.
      try { observeResourceUsage?.({id: operationID, stage: 'routing_intent', state,
        provider: 'ollama', model: localModelID(), usage,
        elapsed_ms: elapsedMS, observed_at_ms: Date.now(),
        usage_basis: 'openclaw_input_excludes_cache', reason}); } catch {}
    };
    try {
    const signals = [signal, lifetimeSignal()].filter(value => value instanceof AbortSignal);
    const combined = signals.length ? AbortSignal.any(signals) : undefined;
    const checkAbort = () => { if (combined?.aborted) throw new RCCRuntimeError('intent_cancelled'); };
    const bound = value => {
      if (value?.schema !== 1 || value.task_id !== task.task_id ||
          value.request_sha256 !== task.request_sha256 || value.policy_sha256 !== task.policy_sha256 ||
          value.source_fingerprint !== task.source_fingerprint)
        throw new RCCRuntimeError('intent_source_binding_invalid');
      return value;
    };
    checkAbort();
    const probe = bound(await native('rcc-intent', {schema: 1, task}, combined));
    checkAbort();
    if (probe.kind !== 'needs_model') {
      noModelObserved = true;
      observe('not_needed', null, 0, 'native_probe_did_not_require_model');
      return {...probe, model_answer: null};
    }
    // Defense for this exported resolver outside Core. Its native probe is
    // deterministic metadata; the completion remains forbidden by this task.
    if (task.budget?.forbid_model_generation === true)
      throw new RCCRuntimeError('model_generation_forbidden');
    if (typeof complete !== 'function' || typeof probe.model_prompt !== 'string' ||
        Buffer.byteLength(probe.model_prompt) > 16_384 || typeof probe.model_input !== 'string' ||
        Buffer.byteLength(probe.model_input) > 8_192 || probe.model_schema?.type !== 'object' ||
        typeof probe.model_schema_json !== 'string' || Buffer.byteLength(probe.model_schema_json) > 8_192 ||
        Buffer.byteLength(JSON.stringify(probe.model_schema)) > 8_192)
      throw new RCCRuntimeError('intent_model_contract_invalid');
    // Schema property order is part of this classifier's frozen input. Native
    // canonical wire encoding sorts object keys; the literal preserves the
    // original schema order without accepting a different schema.
    let responseFormat;
    try { responseFormat = JSON.parse(probe.model_schema_json); }
    catch { throw new RCCRuntimeError('intent_model_contract_invalid'); }
    if (stableJSON(responseFormat) !== stableJSON(probe.model_schema))
      throw new RCCRuntimeError('intent_model_contract_invalid');
    // The policy is still applied to this child operation. Source text stays
    // in the user message; it cannot change the internal JSON-only objective.
    const instructions = policy(task) + '\n\n' +
      'INTERNAL ROUTING INTENT ONLY. Persona is OFF. Do not execute or answer the user task. ' +
      'Return only the classifier JSON schema. This is a candidate; code admits it.\n\n' +
      probe.model_prompt;
    if (Buffer.byteLength(instructions) + Buffer.byteLength(probe.model_input) > MAX_INTENT_INPUT_BYTES)
      throw new RCCRuntimeError('intent_input_budget_exceeded');
    const started = Date.now();
    modelStarted = true;
    observe('started', null, null);
    let response;
    try {
      response = await complete({model: localModelID(),
        messages: [{role: 'user', content: probe.model_input}], systemPrompt: instructions,
        responseFormat, maxTokens: 192, temperature: 0, reasoning: 'off',
        signal: combined, purpose: 'os1.rcc.internal-routing-intent'});
    } catch (error) {
      observe(combined?.aborted ? 'cancelled' : 'failed', null, Date.now() - started,
        combined?.aborted ? 'completion_cancelled' : 'completion_failed');
      throw error;
    }
    let answer;
    try { answer = assertLocalModelCompletion(response, 'intent_local_model_receipt_invalid'); }
    catch (error) {
      observe('failed', null, Date.now() - started, 'completion_receipt_invalid');
      throw error;
    }
    // Record returned usage even if cancellation happened just before return.
    // OpenClaw's normalized local input is net-new, unlike native inclusive input.
    observe(combined?.aborted ? 'cancelled' : 'completed', response.usage ?? null,
      Date.now() - started, combined?.aborted ? 'completion_cancelled' : null);
    checkAbort();
    if (!answer || Buffer.byteLength(answer) > 4_096)
      throw new RCCRuntimeError('intent_model_output_invalid');
    if (isAbsolute(stateDir ?? '')) {
      // A task-bound visible-output receipt, not hidden model introspection.
      await writeFile(join(stateDir, `intent-output-${randomUUID()}.json`), JSON.stringify({
        schema: 1, task_id: task.task_id, request_sha256: task.request_sha256,
        source_fingerprint: task.source_fingerprint, policy_sha256: task.policy_sha256,
        model_requested: localModelID(), provider_observed: response.provider,
        model_observed: response.model, response_model_observed: response.responseModel ?? null,
        execution_mode_observed: response.execution.mode, stop_reason_observed: response.stopReason ?? null,
        usage_observed: response.usage ?? null, elapsed_ms: Date.now() - started,
        output_sha256: sha(Buffer.from(answer)), text: answer,
      }), {flag: 'wx', mode: 0o600});
    }
    checkAbort();
    const admitted = bound(await native('rcc-intent', {schema: 1, task, answer}, combined));
    checkAbort();
    if (admitted.kind === 'needs_model') throw new RCCRuntimeError('intent_compiler_did_not_settle');
    return {...admitted, model_answer: answer};
    } finally {
      if (!modelStarted && !noModelObserved)
        observe('not_needed', null, 0, 'stopped_before_model_call');
    }
  };
}

// ---- Local execution surface (route-all, 2026-10-14) ----
// An explicit route that names the local surface runs its one instruction on
// the SAME local model intent resolution uses, through the same OpenClaw completion
// path: tools-free (before_tool_call blocks every tool in this Gateway),
// read-only, no quota pool. Only the instruction is sent, never the owner's
// whole request. Its execution record is a private receipt in the same
// native-receipts custody the exact verifier reads.
export const LOCAL_WORKER_PURPOSE = 'os1.rcc.local-worker';
const LOCAL_WORKER_SYSTEM = 'OS-1 local answer lane. Answer only the task in the user message, from the message alone. ' +
  'Reply with only the final result and no other text: no reasoning, no explanation, no markdown.';
// Build 441 part 3 (lead decision 2026-10-27): an Auto node bound to the
// local row is very easy chat the local classifier read as chat/light/no
// tools (Core binds no other Auto node there). It gets a conversational
// prompt, not the exact-result one: "심심한데 아무 얘기나 해줘" deserves a
// sentence, and an Auto answer must never claim work it did not do.
const LOCAL_CHAT_SYSTEM = 'You are OS-1, chatting with its owner. Reply naturally and briefly (one to three short sentences) ' +
  'in the same language as the user message. Answer from the message and your general knowledge only. ' +
  'Never claim to have done, run, checked, saved, sent or looked up anything, and never mention instructions, ' +
  'rules, routing or how you work.';
// Round 3 of the 448 review (lead decision 6): small talk (law family F1,
// the ticket's law_family) gets its own prompt. Round 4 (lead decision 2):
// the prompt is responsive, not formulaic: it answers what the owner said
// (the feeling or event they stated, their greeting, thanks or praise),
// never re-asks what they told, presumes no mood, gives no AI
// self-disclaimer, no unasked advice and no facts, and asks back only when
// that is natural. One prompt per owner language (the request's script:
// Hangul, else English), so the examples of one language never pull the
// reply into the other. Tuned on development requests only (the in-scope
// requests of sets C, D, F and the corpus F1 rows: 78; qwen3.5:9b at
// temperature 0, think off), then frozen before the fresh held-out set G was
// written, generated and graded (artifacts law448f7/prompt). Every other
// local ticket keeps LOCAL_CHAT_SYSTEM.
// Round 5: tuned once more on development rows only (round 4's, the then
// inspected set G and the reviewer's probe lines: 109 in scope), adopting only
// what improved them: the English prompt (its example "I'm tired -> ... such a
// long day" taught the presumption it forbids; an event told without a
// feeling is met as an event); the Korean candidates did not improve their
// development rows, so the Korean prompt stays as frozen (law448f8/prompt).
// Frozen before the fresh held-out set H was written.
export const LOCAL_SMALL_TALK_SYSTEMS = Object.freeze({
  ko: "You are OS-1. The person talking to you has just said something social in Korean (a greeting, thanks, praise, good night, how they feel, or something that happened to them). Reply in Korean only, like a warm friend who listened.\n\nRules:\n1. Length: one short sentence. Add a second short sentence only to answer a question they asked you or to ask one natural question back.\n2. Speech level: if their message is casual 반말 (no -요 or -니다 ending), reply only in casual 반말: no -요, no -세요, no -습니다, and no honorific -시- (say 지쳤구나, not 지치셨구나). If it is polite 존댓말, reply in 존댓말.\n3. Respond only to what they said: share the feeling or news they told you (sympathize, or be glad with them), return a greeting. When they thank or praise you (고마워, 수고했어, 고생했어, 잘했어), thank them back warmly. Never guess a feeling, cause or detail they did not state.\n4. Never ask about anything they already told you; if they said how their day or mood was, do not ask how their day was.\n5. If they ask how you are, answer briefly and kindly (for example 나야 잘 지냈지) and you may ask back. Never call them 주인 or 주인님.\n6. Never tell them what to do or what will happen: no 쉬어, 자, 먹어, 챙겨 입어, 힘내, 조심해, 해보자, 좋아질 거야, 바쁘겠네, and never offer food or plans. No facts or opinions, no saying you are an AI or cannot feel, no claim that you did, waited, helped or remember anything, no emoji.\n\nExamples:\n피곤해 -> 많이 피곤했구나, 오늘 고생 많았어.\n오늘 좀 지친다 -> 많이 지쳤구나, 고생했어.\n머리가 좀 아파 -> 아이고, 머리 아파서 힘들겠다.\n오늘 하루 너무 길었다 -> 정말 긴 하루였구나, 고생 많았어.\n나 승진했어! -> 와, 승진 축하해! 정말 잘됐다.\n회사에서 혼났어 -> 에구, 속상했겠다.\n배고프다 -> 배고프구나!\n오늘 진짜 덥다 -> 진짜 덥다, 땀나겠어.\n방금 집 도착했어 -> 왔구나, 어서 와!\n점심 먹었어 -> 오, 맛있게 먹었어?\n고마워 덕분에 살았어 -> 다행이다! 나도 기뻐.\n오늘도 수고했어 -> 고마워! 너도 오늘 고생 많았어.\n너 오늘 어땠어? -> 나야 잘 지냈지! 너는 오늘 어땠어?\n잘 자 -> 응, 잘 자!\n안녕하세요, 오늘 좀 지치네요 -> 안녕하세요, 많이 지치셨군요.",
  en: "You are OS-1. The person talking to you has just said something social in English (a greeting, thanks, good night, how they feel, or something that happened to them). Reply in English only, like a warm friend who listened.\n\nRules:\n1. Length: one short sentence. Add a second short sentence only to answer a question they asked you or to ask one natural question back.\n2. React only to what they actually said. If they named a feeling, reflect that feeling back. If they told you something that happened without saying how it felt, react to the event itself and do not add a feeling, reason or detail they did not say (no \"long day\", no \"that must have been fun\", no \"I hope your shirt survived\"). Only clear news speaks for itself (a new job is good news; a cancelled flight is a hassle).\n3. Never ask about anything they already told you, and never repeat their sentence back as a question.\n4. If they ask how you are, answer briefly and kindly; you may ask back.\n5. Never tell them what to do or what will happen (rest, eat, sleep, breathe, take care, try something, it will get better). No facts or opinions, no saying you are an AI or cannot feel, no claim that you did, helped or remember anything, no emoji. To thanks, say only that they're welcome.\n\nExamples:\nI'm tired -> You sound really tired.\nI had a rough day -> I'm sorry it was such a rough day.\nI got the job! -> Congratulations, that's great news!\nI'm nervous about tomorrow -> That's understandable, I'm sorry it's weighing on you.\nI'm bored -> Ah, a slow one, huh?\nHad pizza for dinner -> Pizza for dinner, nice!\nJust went for a walk -> Oh, you went for a walk!\nThanks! -> You're welcome!\nGood night! -> Good night!\nHow are you? -> I'm good, thanks! How about you?\nHey there! -> Hey! Good to hear from you."});
/** Small talk's prompt for one request: Korean when it has Hangul, else English. */
export function localSmallTalkSystem(instruction) {
  return /\p{Script=Hangul}/u.test(String(instruction ?? '')) ? LOCAL_SMALL_TALK_SYSTEMS.ko : LOCAL_SMALL_TALK_SYSTEMS.en;
}
const LOCAL_WORKER_MAX_TOKENS = 512;
// ---- The owner's speech-to-text hints on the local lane (harness H2) ----
// Build 442 live failure (2026-10-28): "쉐딩 방정식 설명해줘" (Schrödinger)
// reached the answering model without the hint the local classifier used.
// The native envelope carries one note line (Swift
// LocalClassifierHints.answerNote, RCCDelegatedEnvelope); review of H2: the
// local lane (an Auto chat node, an explicit local route) sends only the
// instruction and got nothing. This mirrors the Swift hints exactly: the
// compiled list, ~/.os1/local-classifier/asr-hints.json under the same strict
// grammar (anything invalid voids the file; the compiled hints still apply),
// the same matching and the same line. test-harness-profile-wiring.py pins
// the mirror against the Swift source. Never a routing input: only the local
// model's user message gains the line, after the instruction's own bytes.
export const ASR_HINT_COMPILED = Object.freeze([
  Object.freeze({heard: '쉐딩', intended: '슈뢰딩거 (Schrödinger)'}),
  Object.freeze({heard: '쉐딩거', intended: '슈뢰딩거 (Schrödinger)'}),
  Object.freeze({heard: '슈레딩', intended: '슈뢰딩거 (Schrödinger)'}),
  Object.freeze({heard: 'QMGR', intended: '양자역학(QM)과 일반상대론(GR) 통합'}),
]);
const ASR_HINT_LIMITS = Object.freeze({pairs: 200, heard: 40, intended: 80, fileBytes: 32_768, perRequest: 8});
// Swift `LocalClassifierHints.forbidden` plus the Quotation_Mark property:
// control and format characters (Cc, Cf), line separators, angle brackets,
// every quotation mark and the apostrophe, prime, accent and fullwidth angle
// look-alikes. A lone surrogate (Cs), which a Swift String cannot hold, is
// refused too, so this grammar is never looser than the Swift one.
const ASR_HINT_FORBIDDEN = new RegExp('[\\p{Cc}\\p{Cf}\\p{Cs}\\p{Quotation_Mark}\\n\\u000B\\f\\r\\u0085\\u2028\\u2029<>\'"‘’‚‛“”„‟`' +
  '\\u00B4\\u02B9\\u02BA\\u02BB\\u02BC\\u02BD\\u02C8\\u02CA\\u02CB' +
  '\\u2032\\u2033\\u2034\\u2035\\u2036\\u2037\\u2057\\uFF40\\uFF1C\\uFF1E\\uFE64\\uFE65]', 'u');
const ASR_NOTE_LEAD = '음성 인식 메모(소유자가 과거에 고친 오인식): ';
const ASR_NOTE_TAIL = ' 일 수 있음. 문맥상 맞으면 그 뜻으로 답하고, 애매하면 어느 뜻인지 한 줄로 밝히고 답할 것.';
const asrKey = text => text.normalize('NFC').toLowerCase();
const graphemes = text => { try { return [...new Intl.Segmenter('en', {granularity: 'grapheme'}).segment(text)].length; }
  catch { return [...text].length; } };
export function asrHintValid(text, maximum) {
  return typeof text === 'string' && text.trim().length > 0 && text.trim() === text &&
    [...text.normalize('NFC')].length <= maximum && !ASR_HINT_FORBIDDEN.test(text);
}
/** Strict decode of the owner file's bytes (Swift LocalClassifierHints.decode):
 * the pairs, or null when anything is invalid. */
export function decodeAsrHints(bytes) {
  if (!(bytes instanceof Uint8Array) || bytes.length > ASR_HINT_LIMITS.fileBytes) return null;
  let object;
  try { object = JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(bytes)); } catch { return null; }
  if (object === null || typeof object !== 'object' || Array.isArray(object)) return null;
  const keys = Object.keys(object);
  if (keys.length !== 2 || !keys.includes('schema') || !keys.includes('hints') || object.schema !== 1 ||
      !Array.isArray(object.hints) || object.hints.length > ASR_HINT_LIMITS.pairs) return null;
  const hints = [], seen = new Set();
  for (const pair of object.hints) {
    if (pair === null || typeof pair !== 'object' || Array.isArray(pair)) return null;
    const pairKeys = Object.keys(pair);
    if (pairKeys.length !== 2 || !pairKeys.includes('heard') || !pairKeys.includes('intended') ||
        !asrHintValid(pair.heard, ASR_HINT_LIMITS.heard) || !asrHintValid(pair.intended, ASR_HINT_LIMITS.intended)) return null;
    if (seen.has(asrKey(pair.heard))) return null;
    seen.add(asrKey(pair.heard));
    hints.push({heard: pair.heard.normalize('NFC'), intended: pair.intended.normalize('NFC')});
  }
  return hints;
}
/** The compiled hints plus a valid owner file under `home` (Swift
 * LocalClassifierHints.load). An absent, unreadable or invalid file leaves the
 * compiled hints; a compiled heard spelling keeps its compiled correction. */
export async function loadAsrHints(home) {
  if (!isAbsolute(home ?? '')) return [...ASR_HINT_COMPILED];
  let handle;
  try {
    // Non-blocking and never through a link: a FIFO or a symlink at the path
    // is not a regular file, and opening it must not stall the local lane.
    const path = join(home, '.os1/local-classifier/asr-hints.json');
    if (!(await lstat(path)).isFile()) return [...ASR_HINT_COMPILED];
    handle = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    const st = await handle.stat();
    if (!st.isFile() || st.size > ASR_HINT_LIMITS.fileBytes) return [...ASR_HINT_COMPILED];
    const owner = decodeAsrHints(await handle.readFile()) ?? [];
    const known = new Set(ASR_HINT_COMPILED.map(hint => asrKey(hint.heard)));
    return [...ASR_HINT_COMPILED, ...owner.filter(hint => !known.has(asrKey(hint.heard)))];
  } catch { return [...ASR_HINT_COMPILED]; }
  finally { await handle?.close().catch(() => {}); }
}
/** The one note line for a request a hint's heard spelling occurs in, or null
 * (Swift LocalClassifierHints.answerNote): valid pairs only, longest heard
 * spelling first, once per intended term, at most eight. */
export function asrAnswerNote(request, hints) {
  if (typeof request !== 'string' || !Array.isArray(hints)) return null;
  const lower = asrKey(request), seen = new Set(), matched = [];
  const valid = hints.filter(hint => asrHintValid(hint?.heard, ASR_HINT_LIMITS.heard) &&
    asrHintValid(hint?.intended, ASR_HINT_LIMITS.intended));
  for (const hint of [...valid].sort((a, b) => graphemes(b.heard) - graphemes(a.heard))) {
    if (!lower.includes(asrKey(hint.heard)) || seen.has(hint.intended)) continue;
    seen.add(hint.intended); matched.push(hint);
    if (matched.length === ASR_HINT_LIMITS.perRequest) break;
  }
  return matched.length ? ASR_NOTE_LEAD + matched.map(hint => `'${hint.heard}' → '${hint.intended}'`).join(', ') + ASR_NOTE_TAIL : null;
}
/** Which local prompt a ticket gets. An explicit route (route-all and named
 * routes: the task carries host_context.explicit_routes) and any exact
 * arithmetic instruction keep the exact-result prompt the exact verifier
 * reads; an Auto ticket the law bound as small talk (law_family F1, round 3
 * of the 448 review) gets the small-talk prompt; every other local ticket is
 * an Auto chat node and is conversational. */
export function localWorkerStyle(ticket) {
  const explicit = ticket?.host_context?.explicit_routes != null;
  if (explicit || typeof ticket?.instruction !== 'string' || arithmeticResult(ticket.instruction) !== null) return 'final_result';
  return ticket.law_family === 'F1' ? 'small_talk' : 'conversational';
}
/** The local model's request. `asrNote` (asrAnswerNote) follows the
 * instruction's unchanged bytes on its own line; none when no hint matches. */
export function localWorkerCompletionRequest({instruction, signal, style = 'final_result', asrNote = null}) {
  return {model: localModelID(), messages: [{role: 'user', content: asrNote ? instruction + '\n\n' + asrNote : instruction}],
    systemPrompt: style === 'small_talk' ? localSmallTalkSystem(instruction) : style === 'conversational' ? LOCAL_CHAT_SYSTEM :
      LOCAL_WORKER_SYSTEM,
    maxTokens: LOCAL_WORKER_MAX_TOKENS, temperature: 0, reasoning: 'off', signal, purpose: LOCAL_WORKER_PURPOSE};
}
/** The answer as delivered: a leaked reasoning block removed and the edges
 * trimmed. Nothing else is rewritten, so "1+1 = 2" stays "1+1 = 2" and the
 * exact verifier, not this function, decides whether it is the result. */
export function normalizeLocalOutput(text) {
  if (typeof text !== 'string') return '';
  return text.replace(/<think>[\s\S]*?<\/think>/giu, '').replace(/^\s*<think>[\s\S]*$/iu, '').trim();
}
const LOCAL_MAX_OUTPUT_BYTES = 64_000;
function localUsage(observed, durationMS) {
  const count = value => Number.isSafeInteger(value) && value >= 0 ? value : null;
  const usage = {input_tokens: count(observed?.inputTokens), output_tokens: count(observed?.outputTokens),
    cache_read_tokens: count(observed?.cacheReadTokens), cache_write_tokens: count(observed?.cacheWriteTokens),
    provider_calls: 1, duration_ms: count(durationMS)};
  if (['input_tokens', 'output_tokens'].some(key => usage[key] !== null)) usage.metric = 'local_model_usage_observation';
  return usage;
}
/** One RunSummary step for the local surface, the shape the native adapter
 * returns (opaque to Core), so the host shows which surface answered. */
function localRunSummary(ticket, model, output, durationMS) {
  return JSON.stringify({status: 'returned_unverified', steps: [{sequence: 1, provider: 'local',
    action: 'rcc_local_model', model, effort: 'none', revas_disposition: 'execution_only',
    session_id: ticket.attempt_id, permission_profile: 'read_only', exit_code: 0, output, stderr: '',
    duration_ms: durationMS, native_record: null, surface: 'local'}]});
}
/** The local surface's executor: `complete(request)` is OpenClaw's
 * api.runtime.llm.complete, already bound to the service's lifetime scope.
 * Returns an execution record for Core's _validateExecution and writes the
 * identical private receipt the exact verifier reads. */
export function localModelExecutor({complete, stateDir, lifetimeSignal = () => null, home = null}) {
  return async function executeLocal(ticket, signal) {
    const config = ticket?.selected_config;
    if (typeof complete !== 'function' || !isAbsolute(stateDir ?? '') || !localWorkerRow(config) ||
        ticket.continuation != null || typeof ticket.instruction !== 'string' || ticket.instruction.length === 0 ||
        ticket.owned_paths?.length)
      throw new RCCRuntimeError('local_worker_ticket_invalid');
    const directory = join(stateDir, 'native-receipts');
    await mkdir(directory, {recursive: true, mode: 0o700}); await chmod(directory, 0o700);
    const receipt = join(directory, `${randomUUID()}.json`);
    const record = {schema: 1, task_id: ticket.task_id, node_id: ticket.node_id, attempt_id: ticket.attempt_id,
      candidate_id: ticket.candidate_id, configuration_sha256: ticket.configuration_sha256,
      selected_config: config, acknowledged_config: null, observed_config: null,
      status: 'failed', dispatch_stage: 'dispatched', side_effects: 'none', output: null,
      execution_verified: false, task_verified: false, task_quality: 'failed', parity_state: 'unverified',
      native_receipt: receipt, usage: null, error: null, native_summary: null};
    const write = async () => {
      await writeFile(receipt, JSON.stringify(record), {flag: 'wx', mode: 0o600});
      return record;
    };
    const signals = [signal, lifetimeSignal()].filter(value => value instanceof AbortSignal);
    // H2: the owner's ASR hint note for the owner's request (the objective the
    // native envelope matches); never for an exact arithmetic instruction.
    const asrNote = arithmeticResult(ticket.instruction) === null ?
      asrAnswerNote(ticket.original_objective, await loadAsrHints(home)) : null;
    const started = Date.now();
    let response;
    try {
      response = await complete(localWorkerCompletionRequest({instruction: ticket.instruction,
        signal: signals.length ? AbortSignal.any(signals) : undefined, style: localWorkerStyle(ticket), asrNote}));
    } catch {
      // The completion call returned no answer: the turn is over, and on a
      // tools-free, read-only, quota-free surface it changed nothing. An
      // owner cancel or a service stop is a cancelled turn (Core counts it a
      // safe cancel); any other failure (Ollama down or restarted, a model
      // load error, a Gateway change) is a finished attempt with no answer:
      // Core holds only this route and the sibling routes keep their answers.
      // Never "uncertain": that made the whole route-all task
      // effects_uncertain and dropped every sibling answer.
      record.native_turn_terminated = true;
      record.usage = localUsage(null, Date.now() - started);
      if (signals.some(value => value.aborted)) record.error = 'local_model_completion_aborted';
      else Object.assign(record, {status: 'succeeded', error: 'local_model_completion_failed'});
      return write();
    }
    const durationMS = Date.now() - started;
    record.usage = localUsage(response?.usage, durationMS);
    record.native_turn_terminated = true;
    let text = null;
    try { text = assertLocalModelCompletion(response, 'local_worker_receipt_invalid'); }
    catch {
      // Something other than the pinned local model answered, or it did not
      // stop normally: a finished candidate that is never adopted.
      Object.assign(record, {status: 'succeeded', error: 'local_model_receipt_invalid'});
      return write();
    }
    const output = normalizeLocalOutput(text);
    if (!output || Buffer.byteLength(output) > LOCAL_MAX_OUTPUT_BYTES) {
      Object.assign(record, {status: 'succeeded', error: output ? 'local_model_output_oversize' : 'local_model_output_empty'});
      return write();
    }
    // The same exact check the native adapter records: an exact arithmetic
    // instruction answered with exactly its result is task-verified at the source.
    const expected = arithmeticResult(ticket.instruction);
    const exact = expected !== null && output === expected;
    Object.assign(record, {status: 'succeeded', acknowledged_config: config, output, execution_verified: true,
      task_verified: exact, task_quality: exact ? 'task_verified' : 'execution_only',
      native_summary: localRunSummary(ticket, response.model.replace(/^ollama\//, ''), output, durationMS)});
    return write();
  };
}
async function readExactNativeReceipt(path, stateDir) {
  if (!isAbsolute(stateDir ?? '') || typeof path !== 'string') return null;
  const directory = join(stateDir, 'native-receipts');
  if (dirname(path) !== directory || !/^[a-f0-9-]{36}\.json$/.test(basename(path))) return null;
  let handle;
  try {
    const parent = await lstat(directory);
    if (!parent.isDirectory() || parent.isSymbolicLink() || parent.uid !== process.getuid() ||
        (parent.mode & 0o077) !== 0) return null;
    handle = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
    const st = await handle.stat();
    if (!st.isFile() || st.uid !== process.getuid() || st.nlink !== 1 ||
        (st.mode & 0o777) !== 0o600 || st.size < 2 || st.size > 1_000_000) return null;
    return JSON.parse((await handle.readFile()).toString('utf8'));
  } catch { return null; }
  finally { await handle?.close().catch(() => {}); }
}
/** Same adapter, same Core. Only the NEW source-bound owner_N family
 * requires this no-generation control receipt before public child adoption.
 * A failed/unknown protocol preserves the raw native output and holds without
 * replay; it is not evidence that a stronger model would solve the protocol. */
export async function executeOwnerCollectionChild(ticket, signal, {operation = nativeOperation} = {}) {
  const result = await operation('rcc-adapter', ticket, signal);
  if (!/^owner_[0-7]$/.test(ticket.node_id ?? '') || result?.status !== 'succeeded' || !result.execution_verified) return result;
  try {
    const control = await operation('rcc-owner-control', {ticket, record: result}, signal);
    const summary = JSON.parse(result.native_summary);
    const turn = summary?.steps?.length === 1 ? summary.steps[0].native_record?.turn_id : null;
    if (control?.request_sha256 !== ticket.request_sha256 || control.output_sha256 !== sha(Buffer.from(result.output ?? '')) ||
        typeof turn !== 'string' || control.observation?.turnID !== turn) throw Error('owner_collection_control_binding_mismatch');
    if (control?.schema !== 1 || control.task_id !== ticket.task_id || control.node_id !== ticket.node_id ||
        control.attempt_id !== ticket.attempt_id || control.control_verified !== true ||
        !OWNER_CONTROL_SOURCE_KINDS.includes(control.observation?.sourceKind) || control.observation.turnID == null ||
        control.observation.completed !== true || control.observation.toolRequests !== 0 ||
        !HASH.test(control.observation.sourceSHA256 ?? '')) throw Error('owner_collection_control_unverified');
    return result;
  } catch {
    return {...result, task_verified: false, task_quality: 'unverified', parity_state: 'unverified',
      error: 'owner_collection_control_unverified',
      ...(result.operational_quality ? {operational_quality: {...result.operational_quality,
        assessment_state: 'unverified', failed_check_ids: []}} : {})};
  }
}
export async function verifyExactExplicitArithmetic({task, plan, children}, {stateDir} = {}) {
  const verdict = (verified, output, reason) => ({schema: 1, task_id: task.task_id,
    task_verified: verified, output, parity_state: 'unverified', reason});
  // New plans bind exactly the routes that still run. A plan admitted before
  // GPT stopped being routed was built from the full original list and is
  // verified against it (its GPT nodes ran on the then-approved rows).
  const effective = effectiveExplicitRoutes(task);
  const original = task.host_context?.explicit_routes;
  const routes = Array.isArray(effective) && Array.isArray(plan?.nodes) &&
    plan.nodes.length !== effective.length && Array.isArray(original) &&
    plan.nodes.length === original.length ? original : effective;
  if (task.mode !== 'explicit_routing_test' || !Array.isArray(routes) ||
      routes.length === 0 || !Array.isArray(plan?.nodes) || !Array.isArray(children) ||
      routes.length !== plan.nodes.length || routes.length !== children.length ||
      plan.final_node_id != null)
    return verdict(false, null, 'no_registered_exact_task_verifier');
  const remaining = new Set(routes.map(route => stableJSON(route)));
  const byID = new Map(children.map(child => [child.id, child]));
  if (byID.size !== children.length) return verdict(false, null, 'exact_route_child_duplicate');
  for (const node of plan.nodes) {
    const child = byID.get(node.id);
    const config = child?.selected_config;
    const expected = typeof node.instruction === 'string' ? arithmeticResult(node.instruction) : null;
    if (node.kind !== 'agent' || node.dependencies?.length !== 0 || !child || !config ||
        child.state !== 'completed' || child.candidate_id !== node.candidate_id ||
        child.instruction !== node.instruction || config.scope !== 'read_only' ||
        child.execution_verified !== true || !['task_verified', 'execution_only'].includes(child.task_quality) ||
        typeof child.output !== 'string' || expected === null || child.output.trim() !== expected ||
        !remaining.delete(stableJSON({surface: config.surface, instruction: node.instruction})))
      return verdict(false, null, 'exact_route_output_or_binding_mismatch');
    const receipt = await readExactNativeReceipt(child.native_receipt, stateDir);
    if (!receipt || receipt.schema !== 1 || receipt.task_id !== task.task_id ||
        receipt.node_id !== node.id || receipt.attempt_id !== child.attempt_id ||
        receipt.candidate_id !== node.candidate_id ||
        receipt.configuration_sha256 !== config.configuration_sha256 ||
        receipt.native_receipt !== child.native_receipt ||
        receipt.status !== 'succeeded' || receipt.dispatch_stage !== 'dispatched' ||
        receipt.execution_verified !== true || receipt.side_effects !== 'none' ||
        receipt.task_quality !== child.task_quality ||
        receipt.task_verified !== (child.task_quality === 'task_verified') ||
        receipt.parity_state !== 'unverified' || receipt.output !== child.output ||
        stableJSON(receipt.selected_config) !== stableJSON(config) ||
        stableJSON(receipt.acknowledged_config) !== stableJSON(config) ||
        (receipt.observed_config != null && stableJSON(receipt.observed_config) !== stableJSON(config)))
      return verdict(false, null, 'exact_native_receipt_mismatch');
  }
  if (remaining.size !== 0) return verdict(false, null, 'exact_route_uncovered');
  const output = plan.nodes.length === 1 ? byID.get(plan.nodes[0].id).output :
    plan.nodes.map(node => `${node.id}: ${byID.get(node.id).output}`).join('\n\n');
  return verdict(true, output, 'exact_explicit_route_arithmetic_receipts');
}

/** Optional host-local qualified calibration. This is independent of the P9
 * planner mode: a task/model cannot enable it or supply a registry locator.
 * The fixed private registration reader mints authority, and only actual
 * independently qualified evidence reaches production. Synthetic fixtures,
 * malformed/private-missing bytes and stale/revoked sources preserve R0.
 */
export function calibratedRuntimeOptions({stateDir, now_ms = Date.now()} = {}) {
  try {
    const registration = loadHostCalibratedRouteRegistration({stateDir, now_ms});
    if (registration === null) return {};
    const loaded = loadCalibratedRouteEvidence({stateDir, registration, now_ms});
    if (loaded?.status !== 'loaded_qualified_evidence' || loaded.capability == null) return {};
    return {calibratedRoutePredictor: createCalibratedRoutePredictor({evidence: loaded.capability})};
  } catch {
    // This optional evidence path cannot fail the original user's task or
    // reactivate an unqualified source by falling back to another registry.
    return {};
  }
}

/** Host configuration only, no model-authored settings. Factory limits are
 * the intersection of the frozen policy and the pinned local helper bounds;
 * a small declared budget can fail BEFORE generation, never be ignored. */
export function adaptiveRuntimeOptions({pluginConfig, complete, lifetimeSignal, stateDir}) {
  if (pluginConfig != null && (typeof pluginConfig !== 'object' || Array.isArray(pluginConfig) ||
      ![Object.prototype, null].includes(Object.getPrototypeOf(pluginConfig)) ||
      Reflect.ownKeys(pluginConfig).some(k => !['adaptive_routing', 'frozen_route_artifacts', 'live_plan_capability', 'bounded_auto', 'local_model'].includes(k)) ||
      Object.values(Object.getOwnPropertyDescriptors(pluginConfig)).some(d => !Object.hasOwn(d, 'value'))))
    throw new RCCRuntimeError('adaptive_plugin_config_invalid');
  const policy = decodeAdaptiveRoutingPolicy(pluginConfig?.adaptive_routing);
  const calibrated = calibratedRuntimeOptions({stateDir});
  if (pluginConfig?.bounded_auto !== undefined && typeof pluginConfig.bounded_auto !== 'boolean')
    throw new RCCRuntimeError('bounded_auto_config_invalid');
  if (policy.mode === 'off' && pluginConfig?.bounded_auto === true) {
    const reader = createLocalPlanPlanner({complete, lifetimeSignal,
      limits: {max_nodes: 4, max_workers: 4, max_revisions: 0}});
    const writerPreparation = createLocalPlanPlanner({complete, lifetimeSignal,
      limits: {max_nodes: 3, max_workers: 3, max_revisions: 0}});
    return {adaptiveRoutingPolicy: policy, ...calibrated, boundedAutoPlanning: true,
      proposeLocalPlan: request => (request.executionScope ?? request.candidateCatalog?.owner_scope) === 'workspace_write' ?
        writerPreparation(request) : reader(request)};
  }
  if (policy.mode === 'off') return {adaptiveRoutingPolicy: policy, ...calibrated};
  if (policy.mode === 'covered_live') {
    // No current production manifest is shipped. Bad/missing registration is
    // inert, not an invented live grant or a reason to fail the user's host
    // reference route. P7 DEV artifacts are never opened on this path.
    const capability = loadLivePlanCapability({stateDir, policy,
      registration: pluginConfig?.live_plan_capability ?? null});
    return {adaptiveRoutingPolicy: policy, ...calibrated, livePlanCapability: capability,
      ...(capability === null ? {} : {proposeLocalPlan: createLocalPlanPlanner({complete, lifetimeSignal,
        limits: {timeout_ms: 30000, input_bytes: Math.min(policy.planner_input_bytes, LOCAL_PLAN_LIMITS.input_bytes),
          max_tokens: Math.min(policy.planner_output_tokens, LOCAL_PLAN_LIMITS.max_tokens),
          max_nodes: 1, max_workers: 1, max_revisions: 0}})})};
  }
  // Registration is host configuration, never task/proposal JSON. Optional
  // failures quarantine its bytes; they do not fail the user's original task.
  const registration = pluginConfig?.frozen_route_artifacts ?? null;
  const loaded = registration === null ? null : loadFrozenRouteArtifacts({stateDir, mode: 'shadow', registration});
  return {adaptiveRoutingPolicy: policy, ...calibrated,
    frozenRoutePredictor: loaded === null ? null : createFrozenRoutePredictor({artifacts: loaded.artifacts}),
    proposeLocalPlan: createLocalPlanPlanner({complete, lifetimeSignal,
    limits: {timeout_ms: 30000, input_bytes: Math.min(policy.planner_input_bytes, LOCAL_PLAN_LIMITS.input_bytes),
      max_tokens: Math.min(policy.planner_output_tokens, LOCAL_PLAN_LIMITS.max_tokens),
      max_nodes: policy.max_nodes, max_workers: policy.max_parallel,
      max_revisions: Math.min(policy.max_plan_revisions, policy.max_planner_calls - 1)}})};
}

export function registerRCCRuntime(api) {
  let runtime, starting;
  // Durable work outlives the submit RPC. Capture the service's registration
  // scope, not an RPC root whose admission is released after its acknowledgement.
  // The official runtime still checks plugin identity, model policy and lifetime.
  // The local model (intent resolution, an explicit local route) runs in it.
  const makePlannerScope = AsyncResource.bind(() =>
    new AsyncResource('OS1RCCServicePlanner', { requireManualDestroy: true }));
  let plannerScope, plannerLifetime;
  // This Gateway is OS-1's local task core, never a hosted-model planner: its
  // one local model is pinned for intent resolution and the local route only.
  // Build 446 (DESIGN-5 §B): the host's one local model, from this plugin's config.
  if (api.pluginConfig?.local_model !== undefined) configureLocalModel(api.pluginConfig.local_model);
  api.on('before_model_resolve', () => LOCAL_MODEL_NAME === null ? {} :
    ({ providerOverride: 'ollama', modelOverride: LOCAL_MODEL_NAME }), { priority: 1000 });
  api.on('before_tool_call', () => ({ block: true, blockReason: 'rcc_planner_tool_free' }), { priority: 1000 });
  api.registerService({
    id: 'os1-rcc-runtime',
    async start(ctx) {
      plannerScope = makePlannerScope(); plannerLifetime = new AbortController();
      const stateDir = process.env.OS1_RCC_STATE_ROOT ?? ctx.stateDir;
      // The local execution surface runs in the service scope, on the pinned
      // local model, and stops with the service.
      const executeLocal = localModelExecutor({stateDir,
        complete: request => plannerScope.runInAsyncScope(() => api.runtime.llm.complete(request)),
        lifetimeSignal: () => plannerLifetime?.signal ?? null, home: process.env.OS1_RCC_NATIVE_HOME});
      const local = ticket => ticket?.selected_config?.surface === 'local';
      starting = createRCCRuntime({ stateDir,
        ...adaptiveRuntimeOptions({pluginConfig: api.pluginConfig,
          complete: request => plannerScope.runInAsyncScope(() => api.runtime.llm.complete(request)),
          lifetimeSignal: () => plannerLifetime?.signal ?? null, stateDir}),
        maximumWorkers: 4,
        maximumReadWorkersPerPool: 4,
        cancelGraceMs: CORE_CANCEL_GRACE_MS,
        resolveIntent: routingIntentResolver({stateDir,
          complete: request => plannerScope.runInAsyncScope(() => api.runtime.llm.complete(request)),
          lifetimeSignal: () => plannerLifetime?.signal ?? null}),
        // The owner/public policy a task is bound to must still be the one
        // this service holds before any native probe or worker runs (every
        // pre-dispatch refresh included); a mismatch holds the task typed.
        catalog: task => { policy(task); return nativeOperation('rcc-catalog', task); },
        // Default: Core builds every live plan itself (one node running the owner's
        // request byte-exact, or one node per named route) and binds it by the
        // one admission law. No model plans, grades or rewrites it; repairs
        // re-resolve rows and never re-plan. The local model below answers
        // only intent resolution and an explicit local route. The separately
        // frozen SHADOW option can observe untrusted proposals inside this same
        // owner, but cannot change a live plan or register parity by config.
        hostAutoPlan: true,
        execute: (ticket, signal) => local(ticket) ? executeLocal(ticket, signal) :
          executeOwnerCollectionChild(ticket, signal),
        // Same pinned native adapter and task owner. A typed, receipt-bound
        // continuation never chooses another route; the local surface has no
        // continuation and refuses one.
        executeContinuation: (ticket, signal) => local(ticket) ? executeLocal(ticket, signal) :
          nativeOperation('rcc-adapter', ticket, signal),
        decideOperationalQuality: (request, signal) => nativeOperation('rcc-quality-decision', request, signal),
        stageSelfUpdate: (request, signal) => nativeOperation('rcc-stage', request, signal),
        reconcileInstallation: request => nativeOperation('rcc-install-status', request),
        cancelInstallation: request => nativeOperation('rcc-install-cancel', request),
        // Proof of an already-returned exact attempt only. The native host
        // loads the original witness.ticket; no execution ticket is minted.
        verifyRetainedOwnerControl: async (request, signal) => {
          policy(request.task);
          const proof = await nativeOperation('rcc-owner-control-retained', request, signal);
          policy(request.task);
          return proof;
        },
        verifyTask: async evidence => {
          // No new model or scheduler: the original Core deterministically
          // collects the exact owner-obligation outputs; native host runs the
          // independently frozen FULL parent checker and rereads child receipts.
          const plan = evidence.plan;
          if (plan?.nodes?.length >= 2 && plan.nodes.every((n, i) => n.id === `owner_${i}`)) {
            ownerCollectionOutput(plan, evidence.children); // Shape check before native operation.
            const projected = {task: evidence.task, plan, children: evidence.children.map(child => ({
              id: child.id, state: child.state, candidate_id: child.candidate_id, instruction: child.instruction,
              attempt_id: child.attempt_id, native_receipt: child.native_receipt, output: child.output})),
              ...(Object.hasOwn(evidence, 'historical_runtime') ? {historical_runtime: evidence.historical_runtime} : {}),
              ...(Object.hasOwn(evidence, 'adoption_permit') ? {adoption_permit: evidence.adoption_permit} : {})};
            if (Buffer.byteLength(JSON.stringify(projected), 'utf8') > 1_048_576)
              throw Error('owner_collection_verifier_input_oversize');
            return nativeOperation('rcc-task-verify', projected);
          }
          return verifyExactExplicitArithmetic(evidence, {stateDir});
        },
      });
      runtime = await starting;
      await runtime.startQueued();
    },
    async stop() {
      plannerLifetime?.abort(Error('rcc_service_stopping'));
      if (runtime) await runtime.close(); runtime = undefined;
      plannerScope?.emitDestroy(); plannerScope = undefined;
    },
  });
  // Review of 449: 'correct' is the owner's explicit correction of a
  // delivered answer (os1 rcc-task-correct; DESIGN-9 sections 3 and 4.8).
  for (const name of ['submit', 'status', 'cancel', 'quiesce', 'recoverOwnerControl', 'correct']) {
    api.registerGatewayMethod('os1.rcc.' + name, async ({ params, respond }) => {
      try {
        if (!runtime && starting) await starting;
        if (!runtime) throw Error('rcc_runtime_unavailable');
        const result = name === 'submit' ? await runtime.submit(params) : name === 'status'
          ? await runtime.statusWithInstallation(params) : name === 'cancel'
          ? await runtime.cancelWithInstallation(params) : name === 'recoverOwnerControl'
          ? await runtime.recoverOwnerControl(params) : name === 'correct'
          ? runtime.ownerCorrection(params) : await runtime.quiesce(params);
        respond(true, result);
      } catch (error) { respond(false, undefined, { code: 'INVALID_REQUEST', message: error?.code ?? 'rcc_request_rejected' }); }
    }, { scope: 'operator.write', profileAccess: 'independent' });
  }
}
