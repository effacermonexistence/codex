import { reject } from "./errors";
import { validExecutionContext, type ExecutionContext } from "./execution-context";
import runtimeConfig from "../../os1-mac-runtime/Config/production.json";

export const PROVIDERS = ["local", "codex", "claude"] as const;
export const BACKEND_PROVIDERS = ["codex", "claude"] as const;
export const ACTIONS = Object.freeze(Object.keys(runtimeConfig.execution_profiles));
const ACTION_PROVIDERS = runtimeConfig.execution_profiles as Record<string, { provider: string }>;
/** Stage 7a (design §2.2, S7-L2): a service tier ("priority" Fast, "ultrafast" Ultrafast) is a Codex request value;
 * Standard is the absent key and "default" never reaches the route core. */
export const SERVICE_TIERS: ReadonlySet<string> = new Set(["priority", "ultrafast"]);
const ACTION_SERVICE_TIERS = runtimeConfig.execution_profiles as Record<string, { service_tier?: unknown }>;
/** The compiled profile's service tier of an action; undefined for Standard and for an unknown action. */
export function actionServiceTier(action: string): string | undefined {
  if (!Object.hasOwn(ACTION_SERVICE_TIERS, action)) return undefined;
  const tier = ACTION_SERVICE_TIERS[action]!.service_tier;
  return typeof tier === "string" ? tier : undefined;
}
export const PERMISSION_PROFILES = [
  "read_only",
  "workspace_write",
] as const;

export type Provider = (typeof PROVIDERS)[number];
export type BackendProvider = (typeof BACKEND_PROVIDERS)[number];
export type Action = string;
export type PermissionProfile = (typeof PERMISSION_PROFILES)[number];
export type ProviderPreference = "auto" | BackendProvider;
export type CapacityPlan = { codex: number; claude: number };
export type CodexModelCapability = {
  slug: string;
  default_effort: string;
  supported_efforts: string[];
  priority: number;
};

export type StartupContract = {
  schema: 1; completion_feedback_schema: 1; model_availability_schema: 1;
  executor_contract_sha256: string; model: string; effort: string; state_storage: "pool_v1";
};

export type TicketUnsigned = {
  execution_id: string;
  sequence: number;
  provider: Provider;
  action: Action;
  permission_profile: PermissionProfile;
  expires_at: string;
  nonce: string;
  startup_contract?: StartupContract;
};

export type Ticket = TicketUnsigned & { signature: string };
export type CompleteResponse = { status: "complete" };
export type FailedResponse = { status: "failed" };
export type RegisteredResponse = { status: "registered" };
export type ArtifactResponse = { artifact_ref: string };
export type PublicResponse =
  | Ticket
  | CompleteResponse
  | FailedResponse
  | RegisteredResponse
  | ArtifactResponse;

export type AuthIdentity = {
  subject: string;
  device_id: string;
};

export type DeviceRecord = {
  subject: string;
  device_id: string;
  p256_public_jwk: JsonWebKey;
};

export type PrivateDecision =
  | { status: "complete" }
  | { status: "failed" }
  | {
      status: "step";
      provider: Provider;
      action: Action;
      permission_profile: PermissionProfile;
      startup_contract?: StartupContract;
    };

export type EvaluatedResult = {
  outcome: "pass" | "fail" | "retry";
  verified_artifact_hash: string;
};

/**
 * Token counts the device measured for this step and signed with its result.
 * Counts only — no content. Route learning charges them to the route that ran.
 * `cache_tokens` counts every cached input token; v3 adds `cache_write_tokens`,
 * the part written to the cache, which providers bill above fresh input.
 */
export type StepUsage = {
  input_tokens: number | null;
  output_tokens: number | null;
  cache_tokens: number | null;
  cache_write_tokens?: number | null;
};

export type ResultRequest = {
  ticket: Ticket;
  result_hash: string;
  artifact_ref: string;
  device_signature: string;
  usage?: StepUsage;
};

const MAX_STEP_TOKENS = 10_000_000_000;

export function isStepUsage(value: unknown): value is StepUsage {
  const count = (item: unknown) =>
    item === null || (Number.isSafeInteger(item) && (item as number) >= 0 && (item as number) <= MAX_STEP_TOKENS);
  if (!isRecord(value)) return false;
  const v3 = "cache_write_tokens" in value;
  return hasExactKeys(value, v3 ? ["input_tokens", "output_tokens", "cache_tokens", "cache_write_tokens"]
      : ["input_tokens", "output_tokens", "cache_tokens"]) &&
    count(value.input_tokens) && count(value.output_tokens) && count(value.cache_tokens) &&
    (value.cache_tokens === null || value.input_tokens === null ||
      (value.cache_tokens as number) <= (value.input_tokens as number)) &&
    (!v3 || (count(value.cache_write_tokens) && (value.cache_write_tokens === null ||
      (value.cache_tokens !== null && (value.cache_write_tokens as number) <= (value.cache_tokens as number)))));
}

export type DeviceRegistration = {
  device_id: string;
  registered_at: number;
  nonce: string;
  p256_public_jwk: JsonWebKey;
  signature: string;
};

export type ArtifactUploadRequest = {
  ticket: Ticket;
  artifact_base64: string;
  result_hash: string;
  device_signature: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const BASE64URL = /^[A-Za-z0-9_-]+$/;
const SHA256 = /^[0-9a-f]{64}$/;
const DEVICE_ID = /^[A-Za-z0-9._:-]{8,128}$/;
const ARTIFACT_REF = /^r2:\/\/os1-private-results\/[A-Za-z0-9._\/-]{1,384}$/;

function isArtifactRef(value: unknown): value is string {
  if (!boundedString(value, 8, 512, ARTIFACT_REF)) return false;
  const key = value.slice("r2://os1-private-results/".length);
  return !key.startsWith("/") && !key.split("/").includes("..");
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function parseDeviceId(value: unknown): string {
  if (!boundedString(value, 8, 128, DEVICE_ID)) reject();
  return value;
}

function hasExactKeys(
  value: Record<string, unknown>,
  keys: readonly string[],
): boolean {
  const actual = Object.keys(value).sort();
  const expected = [...keys].sort();
  return (
    actual.length === expected.length &&
    actual.every((key, index) => key === expected[index])
  );
}

function oneOf<T extends string>(
  value: unknown,
  values: readonly T[],
): value is T {
  return typeof value === "string" && values.includes(value as T);
}

function boundedString(
  value: unknown,
  min: number,
  max: number,
  pattern?: RegExp,
): value is string {
  return (
    typeof value === "string" &&
    value.length >= min &&
    value.length <= max &&
    (pattern === undefined || pattern.test(value))
  );
}

export function parseStartupContract(value: unknown): StartupContract {
  if (!isRecord(value) || !hasExactKeys(value, ["schema", "completion_feedback_schema", "model_availability_schema",
    "executor_contract_sha256", "model", "effort", "state_storage"]) || value.schema !== 1 ||
    value.completion_feedback_schema !== 1 || value.model_availability_schema !== 1 || value.state_storage !== "pool_v1" ||
    !boundedString(value.executor_contract_sha256, 64, 64, SHA256) ||
    !boundedString(value.model, 1, 128, /^[A-Za-z0-9][A-Za-z0-9._:-]*$/) ||
    !oneOf(value.effort, ["none", "low", "medium", "high", "xhigh", "max", "ultra"] as const)) reject();
  return { schema: 1, completion_feedback_schema: 1, model_availability_schema: 1,
    executor_contract_sha256: value.executor_contract_sha256, model: value.model,
    effort: value.effort, state_storage: "pool_v1" };
}

function boundStartup(value: unknown, action: string): StartupContract {
  const startup = parseStartupContract(value);
  const profile = runtimeConfig.execution_profiles[action as keyof typeof runtimeConfig.execution_profiles];
  if (!profile || profile.model !== startup.model || profile.effort !== startup.effort) reject();
  return startup;
}

export function parseStartRequest(value: unknown, options: { allowEmptyCodexCatalog?: boolean } = {}): {
  task: string;
  provider_preference: ProviderPreference;
  capacity_plan: CapacityPlan;
  executor_contract_version: string;
  executor_contract_sha256: string;
  available_codex_models: CodexModelCapability[];
  execution_context?: ExecutionContext;
  required_startup_contract?: 1;
} {
  const capacityAware = isRecord(value) && hasExactKeys(value, [
    "capacity_plan",
    "available_codex_models",
    "executor_contract_sha256",
    "executor_contract_version",
    "provider_preference",
    "task",
    ...(isRecord(value) && value.execution_context !== undefined ? ["execution_context"] : []),
    ...(isRecord(value) && value.required_startup_contract !== undefined ? ["required_startup_contract"] : []),
  ]);
  const capacity = isRecord(value) ? value.capacity_plan : undefined;
  const availableModels = isRecord(value) ? value.available_codex_models : undefined;
  const validCapacity = isRecord(capacity) &&
    hasExactKeys(capacity, ["claude", "codex"]) &&
    Number.isSafeInteger(capacity.codex) &&
    Number.isSafeInteger(capacity.claude) &&
    (capacity.codex as number) >= 0 &&
    (capacity.codex as number) <= 100 &&
    (capacity.claude as number) >= 0 &&
    (capacity.claude as number) <= 100 &&
    (capacity.codex as number) + (capacity.claude as number) > 0;
  const completionAware = isRecord(value) && validExecutionContext(value.execution_context) &&
    value.execution_context.completion_feedback !== undefined;
  // The exact-profile authorization lane can use a real Claude-only catalog.
  // This option never invents a Codex model, grants a tuple, or changes the
  // legacy default parser; the authorizer independently checks selected support.
  const emptyCatalogAllowed = completionAware || options.allowEmptyCodexCatalog === true;
  const validModels = Array.isArray(availableModels) && availableModels.length >= (emptyCatalogAllowed ? 0 : 1) &&
    availableModels.length <= 32 && new Set(availableModels.map((candidate) =>
      isRecord(candidate) ? candidate.slug : undefined)).size === availableModels.length &&
    availableModels.every((candidate) => isRecord(candidate) &&
      hasExactKeys(candidate, ["default_effort", "priority", "slug", "supported_efforts"]) &&
      boundedString(candidate.slug, 1, 128, /^[A-Za-z0-9][A-Za-z0-9._:-]*$/) &&
      boundedString(candidate.default_effort, 3, 8) &&
      ["low", "medium", "high", "xhigh", "max", "ultra"].includes(candidate.default_effort) &&
      Array.isArray(candidate.supported_efforts) && candidate.supported_efforts.length >= 1 &&
      candidate.supported_efforts.length <= 6 &&
      new Set(candidate.supported_efforts).size === candidate.supported_efforts.length &&
      candidate.supported_efforts.every((effort) => typeof effort === "string" &&
        ["low", "medium", "high", "xhigh", "max", "ultra"].includes(effort)) &&
      candidate.supported_efforts.includes(candidate.default_effort) &&
      Number.isSafeInteger(candidate.priority) && (candidate.priority as number) >= 0 &&
      (candidate.priority as number) <= 10_000);
  if (
    !isRecord(value) ||
    !capacityAware ||
    (value.required_startup_contract !== undefined && (value.required_startup_contract !== 1 || !completionAware ||
      !isRecord(value.execution_context) || !Array.isArray(value.execution_context.available_claude_models))) ||
    !boundedString(value.task, 1, 48_000) ||
    !oneOf(value.provider_preference, ["auto", ...BACKEND_PROVIDERS] as const) ||
    !boundedString(value.executor_contract_version, 8, 96, /^[A-Za-z0-9._-]+$/) ||
    !boundedString(value.executor_contract_sha256, 64, 64, SHA256) ||
    !validCapacity || !validModels ||
    (value.execution_context !== undefined && !validExecutionContext(value.execution_context))
  ) {
    reject();
  }
  return {
    ...(value.execution_context !== undefined ? { execution_context: value.execution_context as ExecutionContext } : {}),
    ...(value.required_startup_contract === 1 ? { required_startup_contract: 1 as const } : {}),
    task: value.task,
    provider_preference: value.provider_preference as ProviderPreference,
    capacity_plan: {
      codex: (capacity as Record<string, unknown>).codex as number,
      claude: (capacity as Record<string, unknown>).claude as number,
    },
    executor_contract_version: value.executor_contract_version,
    executor_contract_sha256: value.executor_contract_sha256,
    available_codex_models: availableModels as CodexModelCapability[],
  };
}

export function parseTicket(value: unknown): Ticket {
  const keys = [
    "execution_id",
    "sequence",
    "provider",
    "action",
    "permission_profile",
    "expires_at",
    "nonce",
    "signature",
  ] as const;
  if (
    !isRecord(value) ||
    !hasExactKeys(value, [...keys, ...(value.startup_contract !== undefined ? ["startup_contract"] : [])]) ||
    !boundedString(value.execution_id, 36, 36, UUID) ||
    !Number.isSafeInteger(value.sequence) ||
    (value.sequence as number) < 1 ||
    !oneOf(value.provider, PROVIDERS) ||
    !oneOf(value.action, ACTIONS) || ACTION_PROVIDERS[value.action]?.provider !== value.provider ||
    !oneOf(value.permission_profile, PERMISSION_PROFILES) ||
    !boundedString(value.expires_at, 20, 32) ||
    !Number.isFinite(Date.parse(value.expires_at)) ||
    !boundedString(value.nonce, 32, 128, BASE64URL) ||
    !boundedString(value.signature, 64, 256, BASE64URL)
  ) {
    reject();
  }
  return {
    execution_id: value.execution_id,
    sequence: value.sequence as number,
    provider: value.provider,
    action: value.action,
    permission_profile: value.permission_profile,
    expires_at: value.expires_at,
    nonce: value.nonce,
    signature: value.signature,
    ...(value.startup_contract !== undefined ? { startup_contract: boundStartup(value.startup_contract, value.action) } : {}),
  };
}

export function parseResultRequest(value: unknown): ResultRequest {
  // `usage` is optional so a client from before route learning schema 2 keeps
  // working; when present it is part of the signed result (os1-result-v2, or
  // v3 when it also carries cache_write_tokens).
  if (
    !isRecord(value) ||
    !hasExactKeys(value, value.usage === undefined
      ? ["ticket", "result_hash", "artifact_ref", "device_signature"]
      : ["ticket", "result_hash", "artifact_ref", "device_signature", "usage"]) ||
    !boundedString(value.result_hash, 64, 64, SHA256) ||
    !isArtifactRef(value.artifact_ref) ||
    !boundedString(value.device_signature, 64, 256, BASE64URL) ||
    (value.usage !== undefined && !isStepUsage(value.usage))
  ) {
    reject();
  }
  return {
    ticket: parseTicket(value.ticket),
    result_hash: value.result_hash,
    artifact_ref: value.artifact_ref,
    device_signature: value.device_signature,
    ...(value.usage === undefined ? {} : {
      usage: {
        input_tokens: (value.usage as StepUsage).input_tokens,
        output_tokens: (value.usage as StepUsage).output_tokens,
        cache_tokens: (value.usage as StepUsage).cache_tokens,
        ...("cache_write_tokens" in (value.usage as StepUsage)
          ? { cache_write_tokens: (value.usage as StepUsage).cache_write_tokens ?? null } : {}),
      },
    }),
  };
}

export function parseAuthIdentity(value: unknown): AuthIdentity {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, ["subject", "device_id"]) ||
    !boundedString(value.subject, 1, 256) ||
    !boundedString(value.device_id, 8, 128, DEVICE_ID)
  ) {
    reject();
  }
  return { subject: value.subject, device_id: value.device_id };
}

function parseP256Jwk(value: unknown): JsonWebKey {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, ["kty", "crv", "x", "y"]) ||
    value.kty !== "EC" ||
    value.crv !== "P-256" ||
    !boundedString(value.x, 40, 64, BASE64URL) ||
    !boundedString(value.y, 40, 64, BASE64URL)
  ) {
    reject();
  }
  return { kty: "EC", crv: "P-256", x: value.x, y: value.y };
}

export function parseDeviceRegistration(value: unknown): DeviceRegistration {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, [
      "device_id",
      "registered_at",
      "nonce",
      "p256_public_jwk",
      "signature",
    ]) ||
    !Number.isSafeInteger(value.registered_at) ||
    !boundedString(value.nonce, 32, 128, BASE64URL) ||
    !boundedString(value.signature, 64, 256, BASE64URL)
  ) {
    reject();
  }
  return {
    device_id: parseDeviceId(value.device_id),
    registered_at: value.registered_at as number,
    nonce: value.nonce,
    p256_public_jwk: parseP256Jwk(value.p256_public_jwk),
    signature: value.signature,
  };
}

export function parseArtifactUploadRequest(
  value: unknown,
): ArtifactUploadRequest {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, [
      "ticket",
      "artifact_base64",
      "result_hash",
      "device_signature",
    ]) ||
    !boundedString(value.artifact_base64, 4, 1_500_000, BASE64URL) ||
    !boundedString(value.result_hash, 64, 64, SHA256) ||
    !boundedString(value.device_signature, 64, 256, BASE64URL)
  ) {
    reject();
  }
  return {
    ticket: parseTicket(value.ticket),
    artifact_base64: value.artifact_base64,
    result_hash: value.result_hash,
    device_signature: value.device_signature,
  };
}

export function parseDeviceRecord(value: unknown): DeviceRecord {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, ["subject", "device_id", "p256_public_jwk"]) ||
    !boundedString(value.subject, 1, 256) ||
    !boundedString(value.device_id, 8, 128, DEVICE_ID)
  ) {
    reject();
  }
  return {
    subject: value.subject,
    device_id: value.device_id,
    p256_public_jwk: parseP256Jwk(value.p256_public_jwk),
  };
}

export function parsePrivateDecision(value: unknown): PrivateDecision {
  if (!isRecord(value) || typeof value.status !== "string") {
    reject();
  }
  if (value.status === "complete") {
    if (!hasExactKeys(value, ["status"])) reject();
    return { status: "complete" };
  }
  if (value.status === "failed") {
    if (!hasExactKeys(value, ["status"])) reject();
    return { status: "failed" };
  }
  if (
    value.status !== "step" ||
    !hasExactKeys(value, [
      "status",
      "provider",
      "action",
      "permission_profile",
      ...(value.startup_contract !== undefined ? ["startup_contract"] : []),
    ]) ||
    !oneOf(value.provider, PROVIDERS) ||
    !oneOf(value.action, ACTIONS) || ACTION_PROVIDERS[value.action]?.provider !== value.provider ||
    !oneOf(value.permission_profile, PERMISSION_PROFILES)
  ) {
    reject();
  }
  return {
    status: "step",
    provider: value.provider,
    action: value.action,
    permission_profile: value.permission_profile,
    ...(value.startup_contract !== undefined ? { startup_contract: boundStartup(value.startup_contract, value.action) } : {}),
  };
}

export function parseEvaluatedResult(value: unknown): EvaluatedResult {
  if (
    !isRecord(value) ||
    !hasExactKeys(value, ["outcome", "verified_artifact_hash"]) ||
    !oneOf(value.outcome, ["pass", "fail", "retry"] as const) ||
    !boundedString(value.verified_artifact_hash, 64, 64, SHA256)
  ) {
    reject();
  }
  return {
    outcome: value.outcome,
    verified_artifact_hash: value.verified_artifact_hash,
  };
}

export function parsePublicResponse(value: unknown): PublicResponse {
  if (isRecord(value) && value.status === "complete") {
    if (!hasExactKeys(value, ["status"])) reject();
    return { status: "complete" };
  }
  if (isRecord(value) && value.status === "failed") {
    if (!hasExactKeys(value, ["status"])) reject();
    return { status: "failed" };
  }
  if (isRecord(value) && value.status === "registered") {
    if (!hasExactKeys(value, ["status"])) reject();
    return { status: "registered" };
  }
  if (
    isRecord(value) &&
    hasExactKeys(value, ["artifact_ref"]) &&
    isArtifactRef(value.artifact_ref)
  ) {
    return { artifact_ref: value.artifact_ref };
  }
  return parseTicket(value);
}

export function resultArtifactRef(ticket: Ticket, resultHash: string): string {
  if (!SHA256.test(resultHash)) reject();
  return `r2://os1-private-results/${ticket.execution_id}/${ticket.sequence}/${resultHash}.json`;
}

export function resultArtifactKey(artifactRef: string): string {
  if (!isArtifactRef(artifactRef)) reject();
  return artifactRef.slice("r2://os1-private-results/".length);
}
