import {
  actionServiceTier,
  SERVICE_TIERS,
  parseAuthIdentity,
  parseArtifactUploadRequest,
  parseDeviceId,
  parseDeviceRegistration,
  parseDeviceRecord,
  parsePrivateDecision,
  parsePublicResponse,
  parseResultRequest,
  parseStartRequest,
  resultArtifactKey,
  resultArtifactRef,
  type AuthIdentity,
  type PrivateDecision,
  type PublicResponse,
  type Ticket,
  type TicketUnsigned,
} from "./contracts";
import {
  randomNonce,
  base64UrlDecode,
  sha256Hex,
  sha256HexBytes,
  signTicket,
  timingSafeHexEqual,
  verifyDeviceResult,
  verifyDeviceRegistration,
  verifyTicket,
} from "./crypto";
import { assertTicketDeliveryHygiene, publicJson } from "./egress";
import { reject } from "./errors";
import { bindingJson, readBoundedJson } from "./io";
import { availableModelTuple, backendEffort, completionFeedbackMatchesTask } from "./execution-context";
import { parseAttemptStart, verifyAttemptStart, type AttemptCommand } from "./attempt-contract";
import type { BeginCommand, FinalizeCommand } from "./execution-state";
import type { ClaimCommand } from "./ledger-model";
import type { ExecutionPoolState } from "./execution-pool-state";

export const PRIVATE_CORE_PROTOCOL_VERSION = 3;

function positiveInteger(value: string): number {
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed <= 0) reject();
  return parsed;
}

export async function authenticate(request: Request, env: Env): Promise<AuthIdentity> {
  const authorization = request.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ") || authorization.length > 8_192) {
    reject();
  }
  const deviceId = parseDeviceId(request.headers.get("x-os1-device-id"));
  const value = await bindingJson(
    env.AUTH_SERVICE,
    "/verify",
    { device_id: deviceId },
    positiveInteger(env.SERVICE_RESPONSE_BYTES),
    authorization,
    false,
    true,
  );
  return parseAuthIdentity(value);
}

async function verifyTicketFresh(ticket: Ticket, env: Env): Promise<void> {
  if (
    Date.parse(ticket.expires_at) < Date.now() ||
    !(await verifyTicket(ticket, env.TICKET_VERIFYING_KEY_SPKI))
  ) {
    reject();
  }
}

async function privateDecision(
  env: Env,
  body: unknown,
  resultDelivery = false,
): Promise<PrivateDecision> {
  return parsePrivateDecision(
    await bindingJson(
      env.PRIVATE_ROUTE_CORE,
      "/decide",
      body,
      positiveInteger(env.SERVICE_RESPONSE_BYTES),
      undefined,
      resultDelivery,
    ),
  );
}

/** Signed V2 storage mode selects the fixed pool, never a request-selected name. */
function executionLedger(env: Env, ticket: Ticket, preparedPool?: DurableObjectStub<ExecutionPoolState>) {
  const legacy = ticket.startup_contract ? undefined : env.EXECUTIONS.getByName(ticket.execution_id);
  const pool = ticket.startup_contract ? (preparedPool ?? env.EXECUTION_POOLS.getByName("startup-v1")) : undefined;
  return {
    begin: (command: BeginCommand) => pool ? pool.begin(command) : legacy!.begin(command),
    startAttempt: (command: AttemptCommand) => pool ? pool.startAttempt({ ...command, execution_id: ticket.execution_id }) : legacy!.startAttempt(command),
    permitsArtifact: (command: ClaimCommand) => pool ? pool.permitsArtifact({ ...command, execution_id: ticket.execution_id }) : legacy!.permitsArtifact(command),
    claim: (command: ClaimCommand) => pool ? pool.claim({ ...command, execution_id: ticket.execution_id }) : legacy!.claim(command),
    finalize: (command: FinalizeCommand) => pool ? pool.finalize({ ...command, execution_id: ticket.execution_id }) : legacy!.finalize(command),
  };
}

function unsignedTicket(
  executionId: string,
  sequence: number,
  decision: Extract<PrivateDecision, { status: "step" }>,
  ttlSeconds: number,
  requiredContractSHA?: string,
): TicketUnsigned {
  return {
    execution_id: executionId,
    sequence,
    provider: decision.provider,
    action: decision.action,
    permission_profile: decision.permission_profile,
    expires_at: new Date(Date.now() + ttlSeconds * 1_000).toISOString(),
    nonce: randomNonce(),
    ...(requiredContractSHA ? { startup_contract: decision.startup_contract! } : {}),
  };
}

async function issueTicket(
  env: Env,
  executionId: string,
  sequence: number,
  decision: Extract<PrivateDecision, { status: "step" }>,
  requiredContractSHA?: string,
): Promise<Ticket> {
  if (requiredContractSHA ? (!decision.startup_contract || decision.startup_contract.executor_contract_sha256 !== requiredContractSHA)
    : decision.startup_contract !== undefined) reject();
  const ticket = await signTicket(
    unsignedTicket(
      executionId,
      sequence,
      decision,
      positiveInteger(env.TICKET_TTL_SECONDS),
      requiredContractSHA,
    ),
    env.TICKET_SIGNING_KEY_PKCS8,
  );
  assertTicketDeliveryHygiene(ticket, env.DELIVERY_DENYLIST_JSON);
  return ticket;
}

export async function startExecution(request: Request, env: Env): Promise<Response> {
  const identity = await authenticate(request, env);
  const { task, provider_preference, capacity_plan, executor_contract_version, executor_contract_sha256, available_codex_models, execution_context, required_startup_contract } = parseStartRequest(
    await readBoundedJson(request, positiveInteger(env.MAX_REQUEST_BYTES)),
  );
  if (!(await completionFeedbackMatchesTask(execution_context, task))) reject();
  const executionId = crypto.randomUUID();
  // Start the fixed pool's read-only connection while the private decision runs.
  // Stubs are request-owned, never cached globally or reused across requests.
  const preparedPool = required_startup_contract ? env.EXECUTION_POOLS.getByName("startup-v1") : undefined;
  // Attach both outcomes now, so a denied/malformed decision cannot orphan a rejection.
  // A failed activation is never retried here and can never authorize a begin.
  const poolReady = preparedPool ? Promise.resolve().then(() => preparedPool.ready()).then(
    ready => ({ ok: ready === true as boolean }), () => ({ ok: false }),
  ) : undefined;
  const decision = await privateDecision(env, {
    version: PRIVATE_CORE_PROTOCOL_VERSION,
    execution_id: executionId,
    ...(required_startup_contract ? { required_startup_contract } : {}),
    principal: { subject: identity.subject, device_id: identity.device_id },
    task: {
      trust: "untrusted_user_data",
      content: task,
      provider_preference,
      capacity_plan,
      available_codex_models,
      ...(execution_context ? { execution_context } : {}),
      executor_contract_version,
      executor_contract_sha256,
    },
  });
  if (decision.status === "complete") return publicJson({ status: "complete" });
  if (decision.status === "failed") return publicJson({ status: "failed" });

  if (required_startup_contract) {
    const startup = decision.startup_contract;
    if (!startup || !availableModelTuple(execution_context, available_codex_models, decision.provider, startup.model, startup.effort) ||
      (execution_context?.execution_permission_profile !== undefined && decision.permission_profile !== execution_context.execution_permission_profile)) reject();
  }
  if (poolReady && !(await poolReady).ok) reject();
  const ticket = await issueTicket(env, executionId, 1, decision, required_startup_contract ? executor_contract_sha256 : undefined);
  const state = executionLedger(env, ticket, preparedPool);
  const created = await state.begin({
    execution_id: executionId,
    subject_hash: await sha256Hex(identity.subject),
    device_id: identity.device_id,
    sequence: ticket.sequence,
    nonce: ticket.nonce,
    expires_at: Date.parse(ticket.expires_at),
    phase: "active",
  });
  if (created !== "created") reject();
  return publicJson(ticket);
}

/** The local OpenClaw owner chose a full tuple. Existing auth/signature and
 * ledger gates authorize it unchanged; this path never calls /decide or a judge. */
export async function authorizeExecution(request: Request, env: Env): Promise<Response> {
  const identity = await authenticate(request, env);
  const raw = await readBoundedJson(request, positiveInteger(env.MAX_REQUEST_BYTES));
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) reject();
  const value = raw as Record<string, unknown>;
  if (Object.keys(value).sort().join("|") !== "request|schema|selected" || value.schema !== 1) reject();
  if (!value.selected || typeof value.selected !== "object" || Array.isArray(value.selected)) reject();
  const selected = value.selected as Record<string, unknown>;
  // Stage 7a (design §6.1): the four keys, or the four plus a Codex-only service_tier ("priority" | "ultrafast").
  const selectedKeys = Object.keys(selected).sort().join("|");
  if ((selectedKeys !== "effort|model|permission_profile|provider" &&
       !(selectedKeys === "effort|model|permission_profile|provider|service_tier" && selected.provider === "codex" &&
         typeof selected.service_tier === "string" && SERVICE_TIERS.has(selected.service_tier))) ||
      typeof selected.provider !== "string" || !["codex", "claude"].includes(selected.provider) ||
      typeof selected.model !== "string" || !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/.test(selected.model) ||
      typeof selected.effort !== "string" || !backendEffort(selected.provider, selected.effort) ||
      !["read_only", "workspace_write"].includes(String(selected.permission_profile))) reject();
  const r = parseStartRequest(value.request, { allowEmptyCodexCatalog: selected.provider === "claude" });
  if (r.required_startup_contract !== 1 || !r.execution_context) reject();
  if (selected.permission_profile !== r.execution_context.execution_permission_profile ||
      (r.provider_preference !== "auto" && selected.provider !== r.provider_preference) ||
      r.capacity_plan[selected.provider as "codex" | "claude"] <= 0 ||
      (selected.provider === "claude" && !Array.isArray(r.execution_context.available_claude_models)) ||
      !availableModelTuple(r.execution_context, r.available_codex_models, selected.provider, selected.model, selected.effort) ||
      !(await completionFeedbackMatchesTask(r.execution_context, r.task))) reject();
  const executionId = crypto.randomUUID();
  const response = await bindingJson(env.PRIVATE_ROUTE_CORE, "/authorize-profile", {
    version: PRIVATE_CORE_PROTOCOL_VERSION, execution_id: executionId,
    principal: { subject: identity.subject, device_id: identity.device_id }, selected: value.selected,
    task: { trust: "untrusted_user_data", content: r.task, provider_preference: r.provider_preference,
      capacity_plan: r.capacity_plan, available_codex_models: r.available_codex_models,
      execution_context: r.execution_context, executor_contract_version: r.executor_contract_version,
      executor_contract_sha256: r.executor_contract_sha256 },
  }, positiveInteger(env.SERVICE_RESPONSE_BYTES));
  const decision = parsePrivateDecision(response);
  if (decision.status !== "step" || !decision.startup_contract) reject();
  if (decision.provider !== selected.provider || decision.permission_profile !== selected.permission_profile ||
      decision.startup_contract.model !== selected.model || decision.startup_contract.effort !== selected.effort ||
      decision.startup_contract.executor_contract_sha256 !== r.executor_contract_sha256 ||
      actionServiceTier(decision.action) !== selected.service_tier) reject();
  const pool = env.EXECUTION_POOLS.getByName("startup-v1");
  if (!(await pool.ready())) reject();
  const ticket = await issueTicket(env, executionId, 1, decision, r.executor_contract_sha256);
  if ((await executionLedger(env, ticket, pool).begin({ execution_id: executionId,
    subject_hash: await sha256Hex(identity.subject), device_id: identity.device_id,
    sequence: ticket.sequence, nonce: ticket.nonce, expires_at: Date.parse(ticket.expires_at), phase: "active" })) !== "created") reject();
  return publicJson(ticket);
}

export async function registerDevice(
  request: Request,
  env: Env,
): Promise<Response> {
  const identity = await authenticate(request, env);
  const registration = parseDeviceRegistration(
    await readBoundedJson(request, positiveInteger(env.MAX_REQUEST_BYTES)),
  );
  if (
    registration.device_id !== identity.device_id ||
    Math.abs(Date.now() - registration.registered_at) > 300_000 ||
    !(await verifyDeviceRegistration(registration))
  ) {
    reject();
  }
  const value = await bindingJson(
    env.DEVICE_REGISTRY,
    "/register",
    {
      subject: identity.subject,
      device_id: identity.device_id,
      p256_public_jwk: registration.p256_public_jwk,
    },
    positiveInteger(env.SERVICE_RESPONSE_BYTES),
  );
  return publicJson(parsePublicResponse(value));
}

export async function verifiedDeviceKey(
  env: Env,
  identity: AuthIdentity,
): Promise<JsonWebKey> {
  const record = parseDeviceRecord(
    await bindingJson(
      env.DEVICE_REGISTRY,
      "/lookup",
      { subject: identity.subject, device_id: identity.device_id },
      positiveInteger(env.SERVICE_RESPONSE_BYTES),
    ),
  );
  if (
    record.subject !== identity.subject ||
    record.device_id !== identity.device_id
  ) {
    reject();
  }
  return record.p256_public_jwk;
}

export async function submitResult(request: Request, env: Env): Promise<Response> {
  const identity = await authenticate(request, env);
  const result = parseResultRequest(
    await readBoundedJson(request, positiveInteger(env.MAX_REQUEST_BYTES)),
  );
  // Signature is immutable. Freshness is enforced by the identity-bound DO:
  // dispatch TTL and an acknowledged execution's delivery lease are different.
  if (!(await verifyTicket(result.ticket, env.TICKET_VERIFYING_KEY_SPKI))) reject();
  const deviceKey = await verifiedDeviceKey(env, identity);
  if (!(await verifyDeviceResult(result, deviceKey))) reject();

  const state = executionLedger(env, result.ticket);
  const claim = await state.claim({
    subject_hash: await sha256Hex(identity.subject),
    device_id: identity.device_id,
    sequence: result.ticket.sequence,
    nonce: result.ticket.nonce,
    result_hash: result.result_hash,
    now: Date.now(),
  });
  if (claim.kind === "rejected") reject();
  if (claim.kind === "pending") return Response.json({ error: "verification_pending", retry_after_ms: claim.retry_after_ms },
    { status: 409, headers: { "cache-control": "no-store" } });
  if (claim.kind === "completed") {
    return publicJson(parsePublicResponse(JSON.parse(claim.response_json)));
  }

  const decision = await privateDecision(env, {
    version: PRIVATE_CORE_PROTOCOL_VERSION,
    execution_id: result.ticket.execution_id,
    ...(result.ticket.startup_contract ? { required_startup_contract: 1 } : {}),
    previous: {
      sequence: result.ticket.sequence,
      artifact_ref: result.artifact_ref,
      expected_artifact_hash: result.result_hash,
      ...(result.usage ? { usage: result.usage } : {}),
    },
  }, true);
  let response: PublicResponse;
  let next: { sequence: number; nonce: string; expires_at: number } | null;
  if (decision.status === "complete") {
    response = { status: "complete" };
    next = null;
  } else if (decision.status === "failed") {
    response = { status: "failed" };
    next = null;
  } else {
    const ticket = await issueTicket(
      env,
      result.ticket.execution_id,
      result.ticket.sequence + 1,
      decision,
      result.ticket.startup_contract?.executor_contract_sha256,
    );
    response = ticket;
    next = {
      sequence: ticket.sequence,
      nonce: ticket.nonce,
      expires_at: Date.parse(ticket.expires_at),
    };
  }

  const responseJson = JSON.stringify(response);
  const finalized = await state.finalize({
    claim_token: claim.claim_token,
    sequence: result.ticket.sequence,
    result_hash: result.result_hash,
    response_json: responseJson,
    next,
  });
  if (finalized.kind === "rejected") reject();
  return publicJson(parsePublicResponse(JSON.parse(finalized.response_json)));
}

export async function uploadArtifact(
  request: Request,
  env: Env,
): Promise<Response> {
  const identity = await authenticate(request, env);
  const upload = parseArtifactUploadRequest(
    await readBoundedJson(request, positiveInteger(env.MAX_ARTIFACT_REQUEST_BYTES)),
  );
  if (!(await verifyTicket(upload.ticket, env.TICKET_VERIFYING_KEY_SPKI))) reject();
  const artifactRef = resultArtifactRef(upload.ticket, upload.result_hash);
  const result = {
    ticket: upload.ticket,
    result_hash: upload.result_hash,
    artifact_ref: artifactRef,
    device_signature: upload.device_signature,
  };
  const deviceKey = await verifiedDeviceKey(env, identity);
  if (!(await verifyDeviceResult(result, deviceKey))) reject();

  if (!(await executionLedger(env, upload.ticket).permitsArtifact({
    subject_hash: await sha256Hex(identity.subject), device_id: identity.device_id,
    sequence: upload.ticket.sequence, nonce: upload.ticket.nonce,
    result_hash: upload.result_hash, now: Date.now(),
  }))) reject();

  const bytes = base64UrlDecode(upload.artifact_base64);
  if (
    bytes.byteLength === 0 ||
    bytes.byteLength > positiveInteger(env.MAX_ARTIFACT_BYTES) ||
    !(await timingSafeHexEqual(
      await sha256HexBytes(bytes),
      upload.result_hash,
    ))
  ) {
    reject();
  }
  if (upload.ticket.startup_contract) {
    let artifact: Record<string, unknown>;
    try { artifact = JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(bytes)); } catch { reject(); }
    const contract = upload.ticket.startup_contract;
    if (!artifact || typeof artifact !== "object" || Array.isArray(artifact) || artifact.schema !== 4 ||
      artifact.provider !== upload.ticket.provider || artifact.action !== upload.ticket.action ||
      artifact.permission_profile !== upload.ticket.permission_profile || artifact.model !== contract.model ||
      artifact.effort !== contract.effort || artifact.executor_contract_sha256 !== contract.executor_contract_sha256) reject();
  }
  await env.RESULTS.put(resultArtifactKey(artifactRef), bytes, {
    httpMetadata: { contentType: "application/json; charset=utf-8" },
    customMetadata: {
      execution_id: upload.ticket.execution_id,
      sequence: String(upload.ticket.sequence),
      result_hash: upload.result_hash,
      subject_hash: await sha256Hex(identity.subject),
      device_id: identity.device_id,
    },
  });
  return publicJson({ artifact_ref: artifactRef });
}

export async function acknowledgeAttempt(request: Request, env: Env): Promise<Response> {
  const identity = await authenticate(request, env);
  const value = parseAttemptStart(await readBoundedJson(request, positiveInteger(env.MAX_REQUEST_BYTES)));
  if (!(await verifyTicket(value.ticket, env.TICKET_VERIFYING_KEY_SPKI)) ||
      !(await verifyAttemptStart(value, await verifiedDeviceKey(env, identity)))) reject();
  const lease = await executionLedger(env, value.ticket).startAttempt({
    subject_hash: await sha256Hex(identity.subject), device_id: identity.device_id,
    sequence: value.ticket.sequence, nonce: value.ticket.nonce, now: Date.now(),
  });
  if (!lease) reject();
  return Response.json({ execution_id: value.ticket.execution_id, sequence: value.ticket.sequence,
    execution_deadline: new Date(lease.execution_deadline).toISOString(),
    submission_deadline: new Date(lease.submission_deadline).toISOString() }, { headers: { "cache-control": "no-store" } });
}
