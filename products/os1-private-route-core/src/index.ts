import { DurableObject } from "cloudflare:workers";
import { admitExplicitProfile } from "./explicit-profile";
import { appendCompletionObservation, completionFeedbackMatchesTask, validCompletionFeedback, validExecutionContext,
  type CompletionObservation, type ExecutionContext } from "./execution-context";
import { capabilityCacheScope, completionCapabilityState, routeLearningSchema } from "./capabilities";
import { RouteStageTiming } from "./stage-timing";
import type { StartupContract } from "../../os1-route-core/src/contracts";
import {
  exportLearningRows, LEARNING_CLASSES, routeSeed, updateLearning, usageComponents, validLearningObservation, validStepUsage, weightedTokens,
  type LearningObservation, type LearningRow, type StepUsage, type StoredLearning,
} from "./route-learning";
import { availableModelTuple } from "../../os1-route-core/src/execution-context";
import {
  executionProfileFor, loadPolicyBundle, parseExecutionProfiles,
  type ExecutionProfiles, type ExecutionProvider, type PolicyBundle,
} from "./bundle";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROUTE_ID = /^rcc-local-[0-9a-f]{32}$/;
const SHA256 = /^[0-9a-f]{64}$/;
const MODEL = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/;
const ARTIFACT_REF = /^r2:\/\/os1-private-results\/[0-9a-f-]{36}\/[1-9][0-9]{0,5}\/[0-9a-f]{64}\.json$/i;
const EFFORTS = new Set(["none", "low", "medium", "high", "xhigh", "max", "ultra"]);
const VERIFICATION_PROFILES = new Set(["deterministic_exact", "executed_change", "executed_review", "source_review", "native_record"]);

type BackendProvider = "codex" | "claude";
type ProviderPreference = "auto" | BackendProvider;
type PermissionProfile = "read_only" | "workspace_write";
type CapacityPlan = { codex: number; claude: number };
type CodexModel = { slug: string; default_effort: string; supported_efforts: string[]; priority: number };
type RoutedStep = {
  provider: ExecutionProvider;
  action: string;
  permission_profile: PermissionProfile;
  max_steps: number;
  provider_pinned: boolean;
  route_id: string;
  verification_profile: string;
};
type RouteContext = {
  task: string;
  provider_preference: ProviderPreference;
  capacity_plan: CapacityPlan;
  available_codex_models: CodexModel[];
  execution_context?: ExecutionContext;
  current_run_observations?: CompletionObservation[];
  attempt: number;
};
type RouteLearning = { rows: LearningRow[]; seed: string; schema: 1 | 2 | 3 };
type RouteSnapshot = RoutedStep & RouteContext & {
  required_startup_contract?: 1;
  learning_object?: string;
  step_started_ms?: number;
  expected_model: string;
  expected_effort: string;
  policy_version: string;
  policy_sha256: string;
  rcc_policy_sha256: string;
  executor_contract_version: string;
  executor_contract_sha256: string;
  sequence: number;
};
type RouteBegin = RoutedStep & RouteContext & { policy_version: string; policy_sha256: string; rcc_policy_sha256: string;
  executor_contract_version: string; executor_contract_sha256: string; execution_profiles: ExecutionProfiles;
  learning_object?: string };

function startupContract(model: string, effort: string, contract: string): StartupContract {
  return { schema: 1, completion_feedback_schema: 1, model_availability_schema: 1,
    executor_contract_sha256: contract, model, effort, state_storage: "pool_v1" };
}

function exact(value: Record<string, unknown>, keys: readonly string[]): boolean {
  const actual = Object.keys(value).sort();
  const expected = [...keys].sort();
  return actual.length === expected.length && actual.every((key, index) => key === expected[index]);
}
function record(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function validCatalog(value: unknown, allowEmpty = false): value is CodexModel[] {
  return Array.isArray(value) && value.length >= (allowEmpty ? 0 : 1) && value.length <= 32 &&
    new Set(value.map((item) => record(item) ? item.slug : undefined)).size === value.length &&
    value.every((item) => record(item) && exact(item, ["default_effort", "priority", "slug", "supported_efforts"]) &&
      typeof item.slug === "string" && MODEL.test(item.slug) && typeof item.default_effort === "string" &&
      EFFORTS.has(item.default_effort) && item.default_effort !== "none" &&
      Array.isArray(item.supported_efforts) && item.supported_efforts.length >= 1 && item.supported_efforts.length <= 6 &&
      new Set(item.supported_efforts).size === item.supported_efforts.length &&
      item.supported_efforts.every((effort) => typeof effort === "string" && EFFORTS.has(effort) && effort !== "none") &&
      item.supported_efforts.includes(item.default_effort) && Number.isSafeInteger(item.priority) &&
      (item.priority as number) >= 0 && (item.priority as number) <= 10_000);
}

async function boundedBindingJson(binding: Fetcher, path: string, body: unknown): Promise<unknown> {
  const response = await binding.fetch(new Request(`https://internal/${path}`, {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body),
  }));
  const bytes = await response.arrayBuffer();
  if (!response.ok || bytes.byteLength < 2 || bytes.byteLength > 32_768) throw new Error("private service denied");
  return JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(bytes)) as unknown;
}

function profileAction(profiles: ExecutionProfiles, provider: ExecutionProvider, model: string, effort: string): string {
  // Stage 7a (design §6.1): the legacy /decide route never returns a service-tier action.
  const matches = Object.entries(profiles).filter(([, profile]) => profile.service_tier === undefined &&
    profile.provider === provider && profile.model === model && profile.effort === effort);
  if (matches.length !== 1) throw new Error("execution profile unavailable");
  return matches[0]![0];
}

async function routeWithRcc(env: Env, bundle: PolicyBundle, context: RouteContext, retryProvider = "",
  learning?: RouteLearning): Promise<RoutedStep | undefined> {
  // Capability is a typed execution envelope, never a rewrite of the task.
  // Keep the legacy semantic classifier/verifier contract free of this field.
  const { execution_permission_profile, ...semanticContext } = context.execution_context ?? {};
  const value = await boundedBindingJson(env.RCC_V26, "route", {
    prompt: context.task,
    policy_sha256: bundle.rcc.policy_sha256,
    provider_preference: context.provider_preference,
    codex_capacity: context.capacity_plan.codex,
    claude_capacity: context.capacity_plan.claude,
    attempt: context.attempt,
    retry_provider: retryProvider,
    available_codex_models: context.available_codex_models,
    ...(context.execution_context ? { execution_context: semanticContext } : {}),
    ...(context.execution_context?.completion_feedback ? { current_run_observations: context.current_run_observations ?? [] } : {}),
    ...(learning ? { route_learning: { schema: learning.schema, rows: learning.rows }, route_seed: learning.seed } : {}),
  });
  if (context.execution_context?.completion_feedback && record(value) && exact(value, ["status", "policy_sha256"]) &&
    value.status === "no_eligible" && value.policy_sha256 === bundle.rcc.policy_sha256) return undefined;
  if (!record(value) || !exact(value, ["provider", "provider_pinned", "permission_profile", "model", "effort", "verification_profile", "route_id", "policy_sha256"]) ||
    !["local", "codex", "claude"].includes(String(value.provider)) || typeof value.provider_pinned !== "boolean" ||
    !["read_only", "workspace_write"].includes(String(value.permission_profile)) ||
    typeof value.model !== "string" || !MODEL.test(value.model) || typeof value.effort !== "string" || !EFFORTS.has(value.effort) ||
    typeof value.verification_profile !== "string" || !VERIFICATION_PROFILES.has(value.verification_profile) ||
    typeof value.route_id !== "string" || !ROUTE_ID.test(value.route_id) || value.policy_sha256 !== bundle.rcc.policy_sha256) {
    throw new Error("private route denied");
  }
  const provider = value.provider as ExecutionProvider;
  if (!availableModelTuple(context.execution_context, context.available_codex_models, provider, value.model, value.effort)) {
    throw new Error("private route outside current model inventory");
  }
  return {
    provider,
    action: profileAction(bundle.execution_profiles, provider, value.model, value.effort),
    permission_profile: execution_permission_profile ?? value.permission_profile as PermissionProfile,
    max_steps: bundle.maximum_steps,
    provider_pinned: value.provider_pinned,
    route_id: value.route_id,
    verification_profile: value.verification_profile,
  };
}

export class RouteState extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS route (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1), provider TEXT NOT NULL, action TEXT NOT NULL,
        permission_profile TEXT NOT NULL, max_steps INTEGER NOT NULL, provider_pinned INTEGER NOT NULL,
        route_id TEXT NOT NULL, verification_profile TEXT NOT NULL, task TEXT NOT NULL,
        provider_preference TEXT NOT NULL, codex_capacity INTEGER NOT NULL, claude_capacity INTEGER NOT NULL,
        codex_catalog_json TEXT NOT NULL, attempt INTEGER NOT NULL, sequence INTEGER NOT NULL,
        complete INTEGER NOT NULL DEFAULT 0, policy_version TEXT NOT NULL, policy_sha256 TEXT NOT NULL,
        rcc_policy_sha256 TEXT NOT NULL, executor_contract_version TEXT NOT NULL,
        executor_contract_sha256 TEXT NOT NULL, execution_profiles_json TEXT NOT NULL,
        verified_artifact_hash TEXT)`);
      const columns = this.ctx.storage.sql.exec<{ name: string }>("PRAGMA table_info(route)").toArray();
      if (!columns.some(column => column.name === "execution_context_json")) {
        this.ctx.storage.sql.exec("ALTER TABLE route ADD COLUMN execution_context_json TEXT");
      }
      if (!columns.some(column => column.name === "current_run_observations_json")) {
        this.ctx.storage.sql.exec("ALTER TABLE route ADD COLUMN current_run_observations_json TEXT");
      }
      if (!columns.some(column => column.name === "learning_object")) {
        this.ctx.storage.sql.exec("ALTER TABLE route ADD COLUMN learning_object TEXT");
      }
      if (!columns.some(column => column.name === "step_started_ms")) {
        this.ctx.storage.sql.exec("ALTER TABLE route ADD COLUMN step_started_ms INTEGER");
      }
      this.ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS learned (sequence INTEGER PRIMARY KEY)");
      this.ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS decisions (sequence INTEGER PRIMARY KEY, artifact_hash TEXT NOT NULL, response_json TEXT NOT NULL)");
    });
  }

  begin(input: RoutedStep & RouteContext & { policy_version: string; policy_sha256: string; rcc_policy_sha256: string;
    executor_contract_version: string; executor_contract_sha256: string; execution_profiles: ExecutionProfiles;
    learning_object?: string }): "created" | "exists" {
    return this.ctx.storage.transactionSync(() => {
      if (this.ctx.storage.sql.exec<{ present: number }>("SELECT 1 AS present FROM route WHERE singleton=1").toArray()[0]) return "exists";
      this.ctx.storage.sql.exec(
        `INSERT INTO route(singleton,provider,action,permission_profile,max_steps,provider_pinned,route_id,verification_profile,
         task,provider_preference,codex_capacity,claude_capacity,codex_catalog_json,attempt,sequence,complete,
         policy_version,policy_sha256,rcc_policy_sha256,executor_contract_version,executor_contract_sha256,execution_profiles_json)
         VALUES(1,?,?,?,?,?,?,?,?,?,?,?,?,?,1,0,?,?,?,?,?,?)`,
        input.provider, input.action, input.permission_profile, input.max_steps, input.provider_pinned ? 1 : 0,
        input.route_id, input.verification_profile, input.task, input.provider_preference,
        input.capacity_plan.codex, input.capacity_plan.claude, JSON.stringify(input.available_codex_models), input.attempt,
        input.policy_version, input.policy_sha256, input.rcc_policy_sha256,
        input.executor_contract_version, input.executor_contract_sha256, JSON.stringify(input.execution_profiles),
      );
      if (input.execution_context) this.ctx.storage.sql.exec(
        "UPDATE route SET execution_context_json=? WHERE singleton=1", JSON.stringify(input.execution_context));
      this.ctx.storage.sql.exec("UPDATE route SET learning_object=?, step_started_ms=? WHERE singleton=1",
        input.learning_object ?? null, Date.now());
      return "created";
    });
  }

  recordedDecision(sequence: number, hash: string): unknown | null {
    const row = this.ctx.storage.sql.exec<{ artifact_hash: string; response_json: string }>(
      "SELECT * FROM decisions WHERE sequence=?", sequence).toArray()[0];
    if (!row) return null;
    if (row.artifact_hash !== hash) throw new Error("result binding mismatch");
    return JSON.parse(row.response_json);
  }

  snapshot(sequence: number): RouteSnapshot {
    const row = this.ctx.storage.sql.exec<Record<string, string | number>>("SELECT * FROM route WHERE singleton=1").toArray()[0];
    if (!row || row.complete === 1 || row.sequence !== sequence) throw new Error("invalid route state");
    const provider = String(row.provider) as ExecutionProvider;
    const action = String(row.action);
    const profiles = parseExecutionProfiles(JSON.parse(String(row.execution_profiles_json)) as unknown);
    const expected = executionProfileFor(profiles, provider, action);
    const catalog = JSON.parse(String(row.codex_catalog_json)) as unknown;
    const executionContext: unknown = row.execution_context_json ? JSON.parse(String(row.execution_context_json)) : undefined;
    if (executionContext !== undefined && !validExecutionContext(executionContext)) throw new Error("invalid route context");
    if (!validCatalog(catalog, Boolean((executionContext as ExecutionContext | undefined)?.completion_feedback))) throw new Error("invalid route state");
    const currentRun: unknown = row.current_run_observations_json ? JSON.parse(String(row.current_run_observations_json)) : [];
    if (!Array.isArray(currentRun) || currentRun.length > 4 || !validCompletionFeedback({ schema: 1,
      objective_sha256: "0".repeat(64), observations: currentRun })) throw new Error("invalid current run observations");
    return {
      provider, action, permission_profile: String(row.permission_profile) as PermissionProfile,
      max_steps: Number(row.max_steps), provider_pinned: Number(row.provider_pinned) === 1,
      route_id: String(row.route_id), verification_profile: String(row.verification_profile),
      task: String(row.task), provider_preference: String(row.provider_preference) as ProviderPreference,
      capacity_plan: { codex: Number(row.codex_capacity), claude: Number(row.claude_capacity) },
      available_codex_models: catalog, attempt: Number(row.attempt), sequence: Number(row.sequence),
      ...(executionContext ? { execution_context: executionContext as ExecutionContext } : {}),
      current_run_observations: currentRun as CompletionObservation[],
      ...(typeof row.learning_object === "string" ? { learning_object: row.learning_object } : {}),
      ...(typeof row.step_started_ms === "number" ? { step_started_ms: row.step_started_ms } : {}),
      expected_model: expected.model, expected_effort: expected.effort,
      policy_version: String(row.policy_version), policy_sha256: String(row.policy_sha256),
      rcc_policy_sha256: String(row.rcc_policy_sha256),
      executor_contract_version: String(row.executor_contract_version),
      executor_contract_sha256: String(row.executor_contract_sha256),
    };
  }

  advance(sequence: number, outcome: "pass" | "fail" | "retry", verifiedHash: string, next?: RoutedStep,
    executionContext?: ExecutionContext, currentRun?: CompletionObservation[]):
    | { status: "complete" } | { status: "failed" }
    | { status: "step"; provider: ExecutionProvider; action: string; permission_profile: PermissionProfile } {
    return this.ctx.storage.transactionSync(() => {
      const recorded = this.recordedDecision(sequence, verifiedHash);
      if (recorded) return recorded as ReturnType<RouteState["advance"]>;
      const persist = <T>(value: T): T => {
        this.ctx.storage.sql.exec("INSERT INTO decisions VALUES(?,?,?)", sequence, verifiedHash, JSON.stringify(value));
        return value;
      };
      const row = this.ctx.storage.sql.exec<{ max_steps: number; sequence: number; complete: number }>(
        "SELECT max_steps,sequence,complete FROM route WHERE singleton=1",
      ).toArray()[0];
      if (!row || row.complete === 1 || row.sequence !== sequence) throw new Error("invalid route state");
      if (executionContext) this.ctx.storage.sql.exec(
        "UPDATE route SET execution_context_json=? WHERE singleton=1", JSON.stringify(executionContext));
      if (currentRun) this.ctx.storage.sql.exec(
        "UPDATE route SET current_run_observations_json=? WHERE singleton=1", JSON.stringify(currentRun));
      if (outcome === "pass") {
        this.ctx.storage.sql.exec("UPDATE route SET complete=1,verified_artifact_hash=? WHERE singleton=1", verifiedHash);
        return persist({ status: "complete" as const });
      }
      if (outcome === "fail" || sequence >= row.max_steps || !next) {
        this.ctx.storage.sql.exec("UPDATE route SET complete=1,verified_artifact_hash=? WHERE singleton=1", verifiedHash);
        return persist({ status: "failed" as const });
      }
      this.ctx.storage.sql.exec(
        `UPDATE route SET provider=?,action=?,permission_profile=?,provider_pinned=?,route_id=?,verification_profile=?,
         attempt=?,sequence=?,verified_artifact_hash=?,step_started_ms=? WHERE singleton=1`,
        next.provider, next.action, next.permission_profile, next.provider_pinned ? 1 : 0, next.route_id,
        next.verification_profile, sequence + 1, sequence + 1, verifiedHash, Date.now(),
      );
      return persist({ status: "step" as const, provider: next.provider, action: next.action, permission_profile: next.permission_profile });
    });
  }

  /** True exactly once per step, so a re-delivered result is learned once. */
  claimLearning(sequence: number): boolean {
    return this.ctx.storage.transactionSync(() => {
      if (this.ctx.storage.sql.exec("SELECT 1 FROM learned WHERE sequence=?", sequence).toArray()[0]) return false;
      this.ctx.storage.sql.exec("INSERT INTO learned(sequence) VALUES(?)", sequence);
      return true;
    });
  }
}

/** New critical starts share one warm object, but never a route row or result.
 * Legacy objects/tables are untouched. Every RPC names its execution explicitly. */
export class RoutePoolState extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS pool_route (
        execution_id TEXT PRIMARY KEY, required_startup_contract INTEGER NOT NULL CHECK(required_startup_contract=1),
        provider TEXT NOT NULL, action TEXT NOT NULL, permission_profile TEXT NOT NULL, max_steps INTEGER NOT NULL,
        provider_pinned INTEGER NOT NULL, route_id TEXT NOT NULL, verification_profile TEXT NOT NULL, task TEXT NOT NULL,
        provider_preference TEXT NOT NULL, codex_capacity INTEGER NOT NULL, claude_capacity INTEGER NOT NULL,
        codex_catalog_json TEXT NOT NULL, attempt INTEGER NOT NULL, sequence INTEGER NOT NULL,
        complete INTEGER NOT NULL DEFAULT 0, policy_version TEXT NOT NULL, policy_sha256 TEXT NOT NULL,
        rcc_policy_sha256 TEXT NOT NULL, executor_contract_version TEXT NOT NULL,
        executor_contract_sha256 TEXT NOT NULL, execution_profiles_json TEXT NOT NULL,
        verified_artifact_hash TEXT, execution_context_json TEXT, current_run_observations_json TEXT,
        learning_object TEXT, step_started_ms INTEGER)`);
      this.ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS pool_learned (
        execution_id TEXT NOT NULL, sequence INTEGER NOT NULL, PRIMARY KEY(execution_id,sequence))`);
      this.ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS pool_decisions (
        execution_id TEXT NOT NULL, sequence INTEGER NOT NULL, artifact_hash TEXT NOT NULL,
        response_json TEXT NOT NULL, PRIMARY KEY(execution_id,sequence))`);
    });
  }

  /** Same-request activation only. No task row, decision, quota or model work. */
  ready(): boolean {
    return this.ctx.storage.sql.exec<{ ready: number }>("SELECT 1 AS ready").toArray()[0]?.ready === 1;
  }

  begin(executionID: string, input: RouteBegin & { required_startup_contract: 1 }): "created" | "exists" {
    if (!UUID.test(executionID) || input.required_startup_contract !== 1) throw new Error("invalid pool execution");
    return this.ctx.storage.transactionSync(() => {
      if (this.ctx.storage.sql.exec("SELECT 1 FROM pool_route WHERE execution_id=?", executionID).toArray()[0]) return "exists";
      this.ctx.storage.sql.exec(
        `INSERT INTO pool_route(execution_id,required_startup_contract,provider,action,permission_profile,max_steps,
         provider_pinned,route_id,verification_profile,task,provider_preference,codex_capacity,claude_capacity,
         codex_catalog_json,attempt,sequence,complete,policy_version,policy_sha256,rcc_policy_sha256,
         executor_contract_version,executor_contract_sha256,execution_profiles_json,execution_context_json,
         learning_object,step_started_ms) VALUES(?,1,?,?,?,?,?,?,?,?,?,?,?,?,?,1,0,?,?,?,?,?,?,?,?,?)`,
        executionID, input.provider, input.action, input.permission_profile, input.max_steps, input.provider_pinned ? 1 : 0,
        input.route_id, input.verification_profile, input.task, input.provider_preference,
        input.capacity_plan.codex, input.capacity_plan.claude, JSON.stringify(input.available_codex_models), input.attempt,
        input.policy_version, input.policy_sha256, input.rcc_policy_sha256, input.executor_contract_version,
        input.executor_contract_sha256, JSON.stringify(input.execution_profiles),
        input.execution_context ? JSON.stringify(input.execution_context) : null,
        input.learning_object ?? null, Date.now());
      return "created";
    });
  }

  recordedDecision(executionID: string, sequence: number, hash: string): unknown | null {
    if (!UUID.test(executionID)) throw new Error("invalid pool execution");
    const row = this.ctx.storage.sql.exec<{ artifact_hash: string; response_json: string }>(
      "SELECT * FROM pool_decisions WHERE execution_id=? AND sequence=?", executionID, sequence).toArray()[0];
    if (!row) return null;
    if (row.artifact_hash !== hash) throw new Error("result binding mismatch");
    return JSON.parse(row.response_json);
  }

  snapshot(executionID: string, sequence: number): RouteSnapshot {
    if (!UUID.test(executionID)) throw new Error("invalid pool execution");
    const row = this.ctx.storage.sql.exec<Record<string, string | number>>(
      "SELECT * FROM pool_route WHERE execution_id=?", executionID).toArray()[0];
    if (!row || row.required_startup_contract !== 1 || row.complete === 1 || row.sequence !== sequence) throw new Error("invalid route state");
    const provider = String(row.provider) as ExecutionProvider;
    const action = String(row.action);
    const profiles = parseExecutionProfiles(JSON.parse(String(row.execution_profiles_json)) as unknown);
    const expected = executionProfileFor(profiles, provider, action);
    const catalog = JSON.parse(String(row.codex_catalog_json)) as unknown;
    const executionContext: unknown = row.execution_context_json ? JSON.parse(String(row.execution_context_json)) : undefined;
    if (executionContext !== undefined && !validExecutionContext(executionContext)) throw new Error("invalid route context");
    if (!validCatalog(catalog, Boolean((executionContext as ExecutionContext | undefined)?.completion_feedback))) throw new Error("invalid route state");
    const currentRun: unknown = row.current_run_observations_json ? JSON.parse(String(row.current_run_observations_json)) : [];
    if (!Array.isArray(currentRun) || currentRun.length > 4 || !validCompletionFeedback({ schema: 1,
      objective_sha256: "0".repeat(64), observations: currentRun })) throw new Error("invalid current run observations");
    return {
      required_startup_contract: 1, provider, action, permission_profile: String(row.permission_profile) as PermissionProfile,
      max_steps: Number(row.max_steps), provider_pinned: Number(row.provider_pinned) === 1,
      route_id: String(row.route_id), verification_profile: String(row.verification_profile),
      task: String(row.task), provider_preference: String(row.provider_preference) as ProviderPreference,
      capacity_plan: { codex: Number(row.codex_capacity), claude: Number(row.claude_capacity) },
      available_codex_models: catalog, attempt: Number(row.attempt), sequence: Number(row.sequence),
      ...(executionContext ? { execution_context: executionContext as ExecutionContext } : {}),
      current_run_observations: currentRun as CompletionObservation[],
      ...(typeof row.learning_object === "string" ? { learning_object: row.learning_object } : {}),
      ...(typeof row.step_started_ms === "number" ? { step_started_ms: row.step_started_ms } : {}),
      expected_model: expected.model, expected_effort: expected.effort,
      policy_version: String(row.policy_version), policy_sha256: String(row.policy_sha256),
      rcc_policy_sha256: String(row.rcc_policy_sha256), executor_contract_version: String(row.executor_contract_version),
      executor_contract_sha256: String(row.executor_contract_sha256),
    };
  }

  advance(executionID: string, sequence: number, outcome: "pass" | "fail" | "retry", verifiedHash: string,
    next?: RoutedStep, executionContext?: ExecutionContext, currentRun?: CompletionObservation[]):
    | { status: "complete" } | { status: "failed" }
    | { status: "step"; provider: ExecutionProvider; action: string; permission_profile: PermissionProfile; startup_contract: StartupContract } {
    if (!UUID.test(executionID)) throw new Error("invalid pool execution");
    return this.ctx.storage.transactionSync(() => {
      const recorded = this.recordedDecision(executionID, sequence, verifiedHash);
      if (recorded) return recorded as ReturnType<RoutePoolState["advance"]>;
      const persist = <T>(value: T): T => {
        this.ctx.storage.sql.exec("INSERT INTO pool_decisions VALUES(?,?,?,?)", executionID, sequence, verifiedHash, JSON.stringify(value));
        return value;
      };
      const row = this.ctx.storage.sql.exec<{ max_steps: number; sequence: number; complete: number;
        required_startup_contract: number; execution_profiles_json: string; executor_contract_sha256: string }>(
        "SELECT max_steps,sequence,complete,required_startup_contract,execution_profiles_json,executor_contract_sha256 FROM pool_route WHERE execution_id=?",
        executionID).toArray()[0];
      if (!row || row.required_startup_contract !== 1 || row.complete === 1 || row.sequence !== sequence) throw new Error("invalid route state");
      if (executionContext) this.ctx.storage.sql.exec(
        "UPDATE pool_route SET execution_context_json=? WHERE execution_id=?", JSON.stringify(executionContext), executionID);
      if (currentRun) this.ctx.storage.sql.exec(
        "UPDATE pool_route SET current_run_observations_json=? WHERE execution_id=?", JSON.stringify(currentRun), executionID);
      if (outcome === "pass") {
        this.ctx.storage.sql.exec("UPDATE pool_route SET complete=1,verified_artifact_hash=? WHERE execution_id=?", verifiedHash, executionID);
        return persist({ status: "complete" as const });
      }
      if (outcome === "fail" || sequence >= row.max_steps || !next) {
        this.ctx.storage.sql.exec("UPDATE pool_route SET complete=1,verified_artifact_hash=? WHERE execution_id=?", verifiedHash, executionID);
        return persist({ status: "failed" as const });
      }
      const profile = executionProfileFor(parseExecutionProfiles(JSON.parse(row.execution_profiles_json)), next.provider, next.action);
      this.ctx.storage.sql.exec(
        `UPDATE pool_route SET provider=?,action=?,permission_profile=?,provider_pinned=?,route_id=?,verification_profile=?,
         attempt=?,sequence=?,verified_artifact_hash=?,step_started_ms=? WHERE execution_id=?`,
        next.provider, next.action, next.permission_profile, next.provider_pinned ? 1 : 0, next.route_id, next.verification_profile,
        sequence + 1, sequence + 1, verifiedHash, Date.now(), executionID);
      return persist({ status: "step" as const, provider: next.provider, action: next.action, permission_profile: next.permission_profile,
        startup_contract: startupContract(profile.model, profile.effort, row.executor_contract_sha256) });
    });
  }

  claimLearning(executionID: string, sequence: number): boolean {
    if (!UUID.test(executionID)) throw new Error("invalid pool execution");
    return this.ctx.storage.transactionSync(() => {
      if (!this.ctx.storage.sql.exec("SELECT 1 FROM pool_route WHERE execution_id=?", executionID).toArray()[0]) throw new Error("invalid pool execution");
      if (this.ctx.storage.sql.exec("SELECT 1 FROM pool_learned WHERE execution_id=? AND sequence=?", executionID, sequence).toArray()[0]) return false;
      this.ctx.storage.sql.exec("INSERT INTO pool_learned VALUES(?,?)", executionID, sequence);
      return true;
    });
  }
}

/** Bind once in trusted request handling; all actual pool RPCs still carry ID. */
function pooledRouteState(env: Env, executionID: string) {
  const pool = env.ROUTE_POOLS.getByName("startup-v1");
  return {
    ready: () => pool.ready(),
    begin: (input: RouteBegin) => pool.begin(executionID, { ...input, required_startup_contract: 1 }),
    recordedDecision: (sequence: number, hash: string) => pool.recordedDecision(executionID, sequence, hash),
    snapshot: (sequence: number) => pool.snapshot(executionID, sequence),
    advance: (sequence: number, outcome: "pass" | "fail" | "retry", hash: string, next?: RoutedStep,
      context?: ExecutionContext, current?: CompletionObservation[]) => pool.advance(executionID, sequence, outcome, hash, next, context, current),
    claimLearning: (sequence: number) => pool.claimLearning(executionID, sequence),
  };
}

export class RoutingBudgetState extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS start_budget (window INTEGER PRIMARY KEY, starts INTEGER NOT NULL)");
      this.ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS usage (singleton INTEGER PRIMARY KEY CHECK(singleton=1), week INTEGER NOT NULL, codex INTEGER NOT NULL, claude INTEGER NOT NULL)");
      this.ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS learning (provider TEXT NOT NULL, model TEXT NOT NULL,
        effort TEXT NOT NULL, task_class TEXT NOT NULL, n REAL NOT NULL, s REAL NOT NULL, dlog REAL NOT NULL,
        dn REAL NOT NULL, at_ms INTEGER NOT NULL, PRIMARY KEY(provider, model, effort, task_class))`);
      // Token cost per route (schema 2). Rows from before read as unmeasured.
      const columns = this.ctx.storage.sql.exec<{ name: string }>("PRAGMA table_info(learning)").toArray().map((row) => row.name);
      if (!columns.includes("klog")) this.ctx.storage.sql.exec("ALTER TABLE learning ADD COLUMN klog REAL");
      if (!columns.includes("kn")) this.ctx.storage.sql.exec("ALTER TABLE learning ADD COLUMN kn REAL");
      // Billed token components per route (schema 3); older rows read as unmeasured.
      for (const column of ["ci", "cr", "cw", "co", "cn"]) {
        if (!columns.includes(column)) this.ctx.storage.sql.exec(`ALTER TABLE learning ADD COLUMN ${column} REAL`);
      }
    });
  }
  /** Adds one verified step outcome to this owner's decayed route ledger. */
  observe(observation: LearningObservation): void {
    if (!validLearningObservation(observation)) throw new Error("invalid learning observation");
    this.ctx.storage.transactionSync(() => {
      const previous = this.ctx.storage.sql.exec<StoredLearning>(
        "SELECT * FROM learning WHERE provider=? AND model=? AND effort=? AND task_class=?",
        observation.provider, observation.model, observation.effort, observation.task_class).toArray()[0];
      const next = updateLearning(previous, observation, Date.now());
      this.ctx.storage.sql.exec(
        "INSERT OR REPLACE INTO learning(provider,model,effort,task_class,n,s,dlog,dn,at_ms,klog,kn,ci,cr,cw,co,cn) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        next.provider, next.model, next.effort, next.task_class, next.n, next.s, next.dlog, next.dn, next.at_ms,
        next.klog ?? 0, next.kn ?? 0, next.ci ?? 0, next.cr ?? 0, next.cw ?? 0, next.co ?? 0, next.cn ?? 0);
    });
  }
  learningRows(schema: 1 | 2 | 3 = 1): LearningRow[] {
    return exportLearningRows(this.ctx.storage.sql.exec<StoredLearning>("SELECT * FROM learning").toArray(), Date.now(), schema);
  }
  consumeStart(limit: number): boolean {
    return this.ctx.storage.transactionSync(() => {
      const window = Math.floor(Date.now() / 3_600_000);
      this.ctx.storage.sql.exec("DELETE FROM start_budget WHERE window < ?", window - 1);
      const row = this.ctx.storage.sql.exec<{ starts: number }>("SELECT starts FROM start_budget WHERE window=?", window).toArray()[0];
      if ((row?.starts ?? 0) >= limit) return false;
      this.ctx.storage.sql.exec("INSERT INTO start_budget(window,starts) VALUES(?,1) ON CONFLICT(window) DO UPDATE SET starts=starts+1", window);
      return true;
    });
  }
  record(provider: BackendProvider): void {
    this.ctx.storage.transactionSync(() => {
      const week = Math.floor(Date.now() / 604_800_000);
      const row = this.ctx.storage.sql.exec<{ week: number }>("SELECT week FROM usage WHERE singleton=1").toArray()[0];
      if (!row || row.week !== week) this.ctx.storage.sql.exec("INSERT OR REPLACE INTO usage(singleton,week,codex,claude) VALUES(1,?,0,0)", week);
      this.ctx.storage.sql.exec(`UPDATE usage SET ${provider}=${provider}+1 WHERE singleton=1`);
    });
  }
}

async function subjectKey(subject: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(subject));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}
async function budgetObjectName(env: Env, subject: string): Promise<string> {
  if (!/^[A-Za-z0-9._-]{1,64}$/.test(env.ROUTING_BUDGET_EPOCH)) {
    throw new Error("invalid private configuration");
  }
  return `${env.ROUTING_BUDGET_EPOCH}:${await subjectKey(subject)}`;
}
function positiveInteger(value: string): number {
  const parsed = Number(value);
  if (!Number.isSafeInteger(parsed) || parsed <= 0) throw new Error("invalid private configuration");
  return parsed;
}
function stepResponse(step: Pick<RoutedStep, "provider" | "action" | "permission_profile"> & { startup_contract?: StartupContract }): Response {
  return Response.json({ status: "step", provider: step.provider, action: step.action, permission_profile: step.permission_profile,
    ...(step.startup_contract ? { startup_contract: step.startup_contract } : {}) });
}
async function evaluate(env: Env, body: unknown): Promise<{ outcome: "pass" | "fail" | "retry"; verified_artifact_hash: string; next_provider: ExecutionProvider }> {
  const value = await boundedBindingJson(env.RESULT_EVALUATOR, "evaluate", body);
  if (!record(value) || !exact(value, ["outcome", "verified_artifact_hash", "next_provider"]) ||
    !["pass", "fail", "retry"].includes(String(value.outcome)) || typeof value.verified_artifact_hash !== "string" ||
    !SHA256.test(value.verified_artifact_hash) || !["local", "codex", "claude"].includes(String(value.next_provider))) {
    throw new Error("evaluation denied");
  }
  return value as { outcome: "pass" | "fail" | "retry"; verified_artifact_hash: string; next_provider: ExecutionProvider };
}

/** Learning helps ranking; an unreadable ledger never blocks a route. */
async function learnedRoutes(budget: { learningRows(schema?: 1 | 2 | 3): LearningRow[] | Promise<LearningRow[]> }, executionId: string,
  attempt: number, schema: 1 | 2 | 3): Promise<RouteLearning | undefined> {
  try {
    return { rows: await budget.learningRows(schema), seed: await routeSeed(executionId, attempt), schema };
  } catch {
    console.error(JSON.stringify({ event: "route_learning_unavailable" }));
    return undefined;
  }
}

/** One outcome per verified step, recorded after the decision persisted. */
async function recordLearning(env: Env, state: { claimLearning(sequence: number): boolean | Promise<boolean> },
  snapshot: RouteSnapshot, sequence: number, observation: LearningObservation): Promise<void> {
  try {
    if (!snapshot.learning_object || !(await state.claimLearning(sequence))) return;
    await env.ROUTING_BUDGETS.getByName(snapshot.learning_object).observe(observation);
    // Audit trail of what the router learned; tuple and outcome only.
    console.log(JSON.stringify({ event: "route_learning_recorded", provider: observation.provider, model: observation.model,
      effort: observation.effort, task_class: observation.task_class, adopted: observation.adopted,
      duration_ms: observation.duration_ms, tokens: observation.tokens === null ? null : Math.round(observation.tokens),
      components: observation.components ?? null }));
  } catch {
    console.error(JSON.stringify({ event: "route_learning_unrecorded" }));
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const path = new URL(request.url).pathname;
    const stage = new RouteStageTiming(request.method === "GET" && path === "/capabilities" ? "capabilities" :
      request.method === "POST" && path === "/decide" ? "decide" : "other");
    try {
      if (request.method === "GET" && path === "/capabilities") {
        stage.current = "policy";
        const bundle = await loadPolicyBundle(env);
        stage.current = "capabilities_probe";
        const supported = await completionCapabilityState(env.RCC_V26, bundle.rcc.policy_sha256, Date.now(), false,
          capabilityCacheScope(env, bundle.rcc.policy_sha256));
        return Response.json({ completion_feedback_schema: supported.feedback ? 1 : null,
          ...(supported.modelAvailability ? { model_availability_schema: 1 } : {}) }, {
          headers: { "cache-control": "no-store" },
        });
      }
      if (request.method === "POST" && path === "/authorize-profile") {
        const body = await request.json<unknown>();
        if (!record(body) || !exact(body, ["execution_id", "principal", "selected", "task", "version"]) ||
            body.version !== 3 || typeof body.execution_id !== "string" || !UUID.test(body.execution_id) ||
            !record(body.principal) || !exact(body.principal, ["device_id", "subject"]) ||
            typeof body.principal.subject !== "string" || !body.principal.subject || body.principal.subject.length > 512 ||
            typeof body.principal.device_id !== "string" || !/^[A-Za-z0-9._:-]{8,128}$/.test(body.principal.device_id) ||
            !record(body.task)) throw Error("denied");
        const task = body.task;
        if (!exact(task, ["content", "trust", "provider_preference", "capacity_plan", "available_codex_models", "execution_context", "executor_contract_version", "executor_contract_sha256"]) ||
            typeof task.content !== "string" || !task.content || task.content.length > 48_000 || task.trust !== "untrusted_user_data" ||
            !["auto", "codex", "claude"].includes(String(task.provider_preference)) ||
            !validCatalog(task.available_codex_models, true) || !validExecutionContext(task.execution_context) ||
            typeof task.executor_contract_version !== "string" || typeof task.executor_contract_sha256 !== "string" ||
            !record(task.capacity_plan) || !exact(task.capacity_plan, ["codex", "claude"]) ||
            !Number.isSafeInteger(task.capacity_plan.codex) || !Number.isSafeInteger(task.capacity_plan.claude) ||
            (task.capacity_plan.codex as number) < 0 || (task.capacity_plan.codex as number) > 100 ||
            (task.capacity_plan.claude as number) < 0 || (task.capacity_plan.claude as number) > 100 ||
            !(await completionFeedbackMatchesTask(task.execution_context, task.content))) throw Error("denied");
        const bundle = await loadPolicyBundle(env);
        const { selected, action } = admitExplicitProfile(body.selected, bundle.execution_profiles,
          bundle.executor_contracts, task.executor_contract_version, task.executor_contract_sha256,
          task.execution_context.execution_permission_profile);
        if ((task.provider_preference !== "auto" && task.provider_preference !== selected.provider) ||
            (task.capacity_plan[selected.provider] as number) <= 0 ||
            (selected.provider === "claude" && !Array.isArray(task.execution_context.available_claude_models)) ||
            !availableModelTuple(task.execution_context as ExecutionContext, task.available_codex_models,
            selected.provider, selected.model, selected.effort)) throw Error("denied");
        const budget = env.ROUTING_BUDGETS.getByName(await budgetObjectName(env, body.principal.subject));
        if (!(await budget.consumeStart(positiveInteger(env.MAX_ROUTE_STARTS_PER_HOUR)))) throw Error("denied");
        const context: RouteContext = { task: task.content, provider_preference: selected.provider,
          capacity_plan: task.capacity_plan as CapacityPlan, available_codex_models: task.available_codex_models,
          execution_context: task.execution_context as ExecutionContext, attempt: 1 };
        const state = pooledRouteState(env, body.execution_id);
        if (!(await state.ready())) throw Error("denied");
        const step: RoutedStep = { provider: selected.provider, action,
          permission_profile: selected.permission_profile, max_steps: 1, provider_pinned: true,
          route_id: "rcc-local-" + body.execution_id.toLowerCase().replaceAll("-", ""), verification_profile: "native_record" };
        if ((await state.begin({ ...context, ...step, policy_version: bundle.policy_version,
          policy_sha256: env.POLICY_BUNDLE_SHA256, rcc_policy_sha256: bundle.rcc.policy_sha256,
          executor_contract_version: task.executor_contract_version, executor_contract_sha256: task.executor_contract_sha256,
          execution_profiles: bundle.execution_profiles })) !== "created") throw Error("denied");
        return stepResponse({ ...step, startup_contract: startupContract(selected.model, selected.effort, task.executor_contract_sha256) });
      }
      if (request.method !== "POST" || path !== "/decide") throw new Error("denied");
      stage.current = "parse";
      const body = await request.json<unknown>();
      const critical = record(body) && body.required_startup_contract !== undefined;
      if (!record(body) || !exact(body, [...(body.task === undefined ? ["execution_id", "previous", "version"] : ["execution_id", "principal", "task", "version"]),
        ...(critical ? ["required_startup_contract"] : [])]) || (critical && body.required_startup_contract !== 1) ||
        body.version !== 3 || typeof body.execution_id !== "string" || !UUID.test(body.execution_id)) throw new Error("denied");
      const pooled = critical ? pooledRouteState(env, body.execution_id) : undefined;
      const state = pooled ?? env.ROUTES.getByName(body.execution_id);
      if (record(body.task)) {
        stage.operation = "route";
        stage.current = "validate_start";
        const task = body.task;
        if (!exact(task, ["available_codex_models", "capacity_plan", "content", "executor_contract_sha256", "executor_contract_version", "provider_preference", "trust",
          ...(task.execution_context !== undefined ? ["execution_context"] : [])]) ||
          task.trust !== "untrusted_user_data" || typeof task.content !== "string" || task.content.length < 1 || task.content.length > 48_000 ||
          !["auto", "codex", "claude"].includes(String(task.provider_preference)) || typeof task.executor_contract_version !== "string" ||
          typeof task.executor_contract_sha256 !== "string" || !SHA256.test(task.executor_contract_sha256) ||
          !record(task.capacity_plan) || !exact(task.capacity_plan, ["claude", "codex"]) ||
          !Number.isSafeInteger(task.capacity_plan.codex) || !Number.isSafeInteger(task.capacity_plan.claude) ||
          !validCatalog(task.available_codex_models, validExecutionContext(task.execution_context) && Boolean(task.execution_context.completion_feedback)) ||
          (task.execution_context !== undefined && !validExecutionContext(task.execution_context))) throw new Error("denied");
        const plan = task.capacity_plan as CapacityPlan;
        if (plan.codex < 0 || plan.codex > 100 || plan.claude < 0 || plan.claude > 100 || plan.codex + plan.claude === 0) throw new Error("denied");
        if (!record(body.principal) || !exact(body.principal, ["device_id", "subject"]) ||
          typeof body.principal.subject !== "string" || body.principal.subject.length < 1 || typeof body.principal.device_id !== "string") throw new Error("denied");
        if (critical && (!validExecutionContext(task.execution_context) || !task.execution_context.completion_feedback ||
          !Array.isArray(task.execution_context.available_claude_models))) throw new Error("denied");
        if (!(await completionFeedbackMatchesTask(task.execution_context as ExecutionContext | undefined, task.content))) throw new Error("denied");
        stage.current = "budget";
        const budget = env.ROUTING_BUDGETS.getByName(await budgetObjectName(env, body.principal.subject));
        let bundle: PolicyBundle;
        let executorContract: PolicyBundle["executor_contracts"][number];
        if (critical) {
          stage.current = "startup_parallel";
          // These three operations are independent. All settle before route or
          // commit. Admission mutates its authoritative ledger exactly once;
          // failed other reads do not retry or pretend to roll it back.
          const gates = await Promise.allSettled([
            stage.measureParallel("budget", () => budget.consumeStart(positiveInteger(env.MAX_ROUTE_STARTS_PER_HOUR))),
            (async () => {
              const policy = await stage.measureParallel("policy", () => loadPolicyBundle(env));
              const contract = policy.executor_contracts.find(candidate => candidate.version === task.executor_contract_version && candidate.sha256 === task.executor_contract_sha256);
              if (!contract) throw new Error("denied");
              const supported = await stage.measureParallel("capabilities_probe", () =>
                completionCapabilityState(env.RCC_V26, policy.rcc.policy_sha256, Date.now(), true,
                  capabilityCacheScope(env, policy.rcc.policy_sha256)));
              if (!supported.feedback || !supported.modelAvailability) throw new Error("denied");
              return { policy, contract };
            })(),
            stage.measureParallel("pool_ready", () => pooled!.ready()),
          ]);
          if (gates[0].status !== "fulfilled" || gates[0].value !== true || gates[1].status !== "fulfilled" ||
            gates[2].status !== "fulfilled" || gates[2].value !== true) throw new Error("denied");
          bundle = gates[1].value.policy;
          executorContract = gates[1].value.contract;
        } else {
          // Original clients keep their original ordering and state namespace.
          if (!(await budget.consumeStart(positiveInteger(env.MAX_ROUTE_STARTS_PER_HOUR)))) throw new Error("denied");
          stage.current = "policy";
          bundle = await loadPolicyBundle(env);
          const contract = bundle.executor_contracts.find(candidate => candidate.version === task.executor_contract_version && candidate.sha256 === task.executor_contract_sha256);
          if (!contract) throw new Error("denied");
          executorContract = contract;
        }
        const context: RouteContext = {
          task: task.content, provider_preference: task.provider_preference as ProviderPreference,
          capacity_plan: plan, available_codex_models: task.available_codex_models, attempt: 1,
          ...(task.execution_context ? { execution_context: task.execution_context as ExecutionContext } : {}),
        };
        stage.current = "learning_schema";
        const learningSchema = await routeLearningSchema(env.RCC_V26, bundle.rcc.policy_sha256);
        const learningObject = learningSchema > 0 ? await budgetObjectName(env, body.principal.subject) : undefined;
        stage.current = "learning_rows";
        const learning = learningObject && learningSchema > 0 ?
          await learnedRoutes(budget, body.execution_id, 1, learningSchema as 1 | 2 | 3) : undefined;
        if (learning) console.log(JSON.stringify({ event: "route_learning_used", rows: learning.rows.length }));
        stage.current = "route";
        const selected = await routeWithRcc(env, bundle, context, "", learning);
        if (!selected) return Response.json({ status: "failed" });
        stage.current = "usage";
        if (selected.provider !== "local") await budget.record(selected.provider);
        stage.current = "persist";
        if ((await state.begin({ ...selected, ...context, policy_version: bundle.policy_version,
          policy_sha256: env.POLICY_BUNDLE_SHA256, rcc_policy_sha256: bundle.rcc.policy_sha256,
          executor_contract_version: executorContract.version, executor_contract_sha256: executorContract.sha256,
          execution_profiles: bundle.execution_profiles, ...(learningObject ? { learning_object: learningObject } : {}) })) !== "created") throw new Error("denied");
        const profile = executionProfileFor(bundle.execution_profiles, selected.provider, selected.action);
        return stepResponse({ ...selected, ...(critical ? { startup_contract:
          startupContract(profile.model, profile.effort, executorContract.sha256) } : {}) });
      }
      stage.operation = "result";
      stage.current = "validate_result";
      // Usage is optional: a client or gateway from before schema 2 sends none.
      if (!record(body.previous) || !exact(body.previous, body.previous.usage === undefined ?
        ["artifact_ref", "expected_artifact_hash", "sequence"] : ["artifact_ref", "expected_artifact_hash", "sequence", "usage"]) ||
        (body.previous.usage !== undefined && !validStepUsage(body.previous.usage)) ||
        !Number.isSafeInteger(body.previous.sequence) || typeof body.previous.artifact_ref !== "string" || !ARTIFACT_REF.test(body.previous.artifact_ref) ||
        typeof body.previous.expected_artifact_hash !== "string" || !SHA256.test(body.previous.expected_artifact_hash)) throw new Error("denied");
      const sequence = body.previous.sequence as number;
      stage.current = "result_lookup";
      const recorded = await state.recordedDecision(sequence, body.previous.expected_artifact_hash);
      if (recorded) return Response.json(recorded);
      stage.current = "result_snapshot";
      const snapshot = await state.snapshot(sequence);
      if (critical && snapshot.required_startup_contract !== 1) throw new Error("denied");
      stage.current = "result_evaluate";
      const evaluated = await evaluate(env, {
        execution_id: body.execution_id, sequence, task: snapshot.task,
        expected_provider: snapshot.provider, expected_action: snapshot.action,
        expected_permission_profile: snapshot.permission_profile,
        expected_model: snapshot.expected_model, expected_effort: snapshot.expected_effort,
        policy_version: snapshot.policy_version, policy_sha256: snapshot.policy_sha256,
        rcc_policy_sha256: snapshot.rcc_policy_sha256, route_id: snapshot.route_id,
        verification_profile: snapshot.verification_profile, provider_pinned: snapshot.provider_pinned,
        executor_contract_version: snapshot.executor_contract_version,
        executor_contract_sha256: snapshot.executor_contract_sha256,
        artifact_ref: body.previous.artifact_ref, expected_artifact_hash: body.previous.expected_artifact_hash,
      });
      if (evaluated.verified_artifact_hash !== body.previous.expected_artifact_hash) throw new Error("denied");
      const usage = body.previous.usage as StepUsage | undefined;
      const observation: CompletionObservation | undefined = snapshot.provider === "local" ? undefined : {
          provider: snapshot.provider, model: snapshot.expected_model, effort: snapshot.expected_effort,
          outcome: evaluated.outcome === "pass" ? "adopted" : "quality_failure",
          input_tokens: usage?.input_tokens ?? null, output_tokens: usage?.output_tokens ?? null, duration_ms: null,
        };
      const executionContext = observation ? appendCompletionObservation(snapshot.execution_context, observation) : snapshot.execution_context;
      // This separate server-owned list avoids confusing historical provider
      // failures with current-run steps after a local deterministic execution.
      const currentRun = executionContext?.completion_feedback && observation ?
        [...(snapshot.current_run_observations ?? []), observation].slice(-4) : snapshot.current_run_observations;
      let next: RoutedStep | undefined;
      if (evaluated.outcome === "retry" && sequence < snapshot.max_steps) {
        // Continue the policy already locked in trusted persisted state, not a
        // newer deployment's policy. The immutable bundle loader rechecks SHA.
        stage.current = "retry_policy";
        const bundle = await loadPolicyBundle(env, snapshot.policy_sha256);
        if (bundle.rcc.policy_sha256 !== snapshot.rcc_policy_sha256) throw new Error("policy changed during execution");
        if (critical) {
          stage.current = "capabilities_probe";
          const supported = await completionCapabilityState(env.RCC_V26, bundle.rcc.policy_sha256, Date.now(), true,
            capabilityCacheScope(env, bundle.rcc.policy_sha256));
          if (!supported.feedback || !supported.modelAvailability) throw new Error("denied");
        }
        const context: RouteContext = { task: snapshot.task, provider_preference: snapshot.provider_preference,
          capacity_plan: snapshot.capacity_plan, available_codex_models: snapshot.available_codex_models,
          execution_context: executionContext, current_run_observations: currentRun, attempt: sequence + 1 };
        const retryProvider = evaluated.next_provider === "local" ? "" : evaluated.next_provider;
        stage.current = "retry_learning";
        const retrySchema = snapshot.learning_object ? await routeLearningSchema(env.RCC_V26, bundle.rcc.policy_sha256) : 0;
        const learning = snapshot.learning_object && retrySchema > 0 ?
          await learnedRoutes(env.ROUTING_BUDGETS.getByName(snapshot.learning_object), body.execution_id, sequence + 1,
            retrySchema as 1 | 2 | 3) : undefined;
        stage.current = "retry_route";
        next = await routeWithRcc(env, bundle, context, retryProvider, learning);
      }
      stage.current = "result_persist";
      const decision = await state.advance(sequence, evaluated.outcome, evaluated.verified_artifact_hash, next, executionContext, currentRun);
      if (observation && snapshot.learning_object && LEARNING_CLASSES.has(snapshot.verification_profile)) {
        stage.current = "learning_record";
        await recordLearning(env, state, snapshot, sequence, {
          provider: observation.provider as "codex" | "claude", model: observation.model, effort: observation.effort,
          task_class: snapshot.verification_profile, adopted: evaluated.outcome === "pass",
          duration_ms: snapshot.step_started_ms === undefined ? null :
            Math.min(86_400_000, Math.max(0, Date.now() - snapshot.step_started_ms)),
          tokens: weightedTokens(usage),
          components: usageComponents(usage),
        });
      }
      return decision.status === "step" ? stepResponse(decision) : Response.json(decision);
    } catch {
      console.error(JSON.stringify({ event: "private_route_denied", stage: stage.current }));
      return Response.json({ error: "denied" }, { status: 400 });
    } finally {
      console.log(JSON.stringify(stage.finish()));
    }
  },
} satisfies ExportedHandler<Env>;
