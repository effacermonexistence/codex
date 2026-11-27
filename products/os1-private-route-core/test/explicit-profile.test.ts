import { createHash } from "node:crypto";
import { describe, expect, it, vi } from "vitest";
vi.mock("cloudflare:workers", () => ({ DurableObject: class {} }));
import service from "../src/index";
import { admitExplicitProfile } from "../src/explicit-profile";

const hex = (value: string) => value.repeat(64);
const executionID = "00000000-0000-4000-8000-000000000001";
const taskText = "Inspect one selected file without changing it.";
const contract = { version: "executor-fixture-v1", sha256: hex("b") };
const profiles = {
  exact: { provider: "local", model: "local-deterministic", effort: "none" },
  cx_low: { provider: "codex", model: "gpt-fixture", effort: "low" },
  cx_high: { provider: "codex", model: "gpt-fixture", effort: "high" },
  cl_low: { provider: "claude", model: "claude-fixture", effort: "low" },
  cl_max: { provider: "claude", model: "claude-fixture", effort: "max" },
  cl_none: { provider: "claude", model: "claude-effortless", effort: "none" },
} as const;
const bundle = { schema: 4, policy_version: "exact-authorization-fixture-v1", maximum_steps: 4,
  executor_contracts: [contract], execution_profiles: profiles,
  rcc: { adapter_version: "fixture-adapter-v1", policy_sha256: hex("c"), engine_sha256: hex("d"), authority_sha256: hex("e") } };
const bytes = new TextEncoder().encode(JSON.stringify(bundle));
const policySHA = createHash("sha256").update(bytes).digest("hex");
function selected(provider = "codex", effort = "low", permission = "read_only") {
  return { provider, model: provider === "codex" ? "gpt-fixture" : "claude-fixture", effort, permission_profile: permission };
}
function input(provider = "codex") {
  return { version: 3, execution_id: executionID,
    principal: { subject: "fixture-owner", device_id: "fixture-device" }, selected: selected(provider),
    task: { content: taskText, trust: "untrusted_user_data", provider_preference: provider,
      capacity_plan: { codex: 100, claude: 100 }, executor_contract_version: contract.version,
      executor_contract_sha256: contract.sha256,
      available_codex_models: provider === "codex" ? [{ slug: "gpt-fixture", default_effort: "low", supported_efforts: ["low"], priority: 0 }] : [],
      execution_context: { input_utf8_bytes: 100, source_utf8_bytes: 0, history_utf8_bytes: 0,
        execution_permission_profile: "read_only", available_claude_models: [{ model: "claude-fixture", supported_efforts: ["low"] }],
        completion_feedback: { schema: 1, objective_sha256: createHash("sha256").update(taskText).digest("hex"), observations: [] } },
    } };
}
const tieredBundle = { ...bundle, execution_profiles: { ...profiles,
  cx_low_fast: { provider: "codex", model: "gpt-fixture", effort: "low", service_tier: "priority" } } };
const tieredBytes = new TextEncoder().encode(JSON.stringify(tieredBundle));
const tieredSHA = createHash("sha256").update(tieredBytes).digest("hex");
function fixture({ budget = true, ready = true, tiered = false }: { budget?: boolean; ready?: boolean; tiered?: boolean } = {}) {
  const [bundleBytes, bundleSHA] = tiered ? [tieredBytes, tieredSHA] : [bytes, policySHA];
  let calls = 0, budgets = 0, begins = 0; let persisted: any;
  const env = { ROUTING_BUDGET_EPOCH: "fixture", MAX_ROUTE_STARTS_PER_HOUR: "10",
    POLICY_BUNDLE_KEY: `os1/policies/${bundleSHA}.json`, POLICY_BUNDLE_SHA256: bundleSHA, MAX_POLICY_BUNDLE_BYTES: "65536",
    POLICY_BUNDLES: { get: async () => ({ size: bundleBytes.length, arrayBuffer: async () => bundleBytes.buffer }) },
    RCC_V26: { fetch: async () => { calls++; throw Error("no routing inference allowed"); } },
    RESULT_EVALUATOR: { fetch: async () => { calls++; throw Error("no judge allowed"); } },
    ROUTES: { getByName: () => { throw Error("no legacy route owner"); } },
    ROUTING_BUDGETS: { getByName: () => ({ consumeStart: async () => { budgets++; return budget; } }) },
    ROUTE_POOLS: { getByName: (name: string) => { expect(name).toBe("startup-v1"); return {
      ready: async () => ready,
      begin: async (id: string, row: any) => { expect(id).toBe(executionID); begins++; persisted = row; return "created"; },
    }; } },
  } as unknown as Env;
  return { env, counts: () => ({ calls, budgets, begins }), persisted: () => persisted };
}
async function call(env: Env, body: unknown) {
  return service.fetch(new Request("https://private/authorize-profile", { method: "POST", body: JSON.stringify(body) }), env);
}

describe("exact tuple admission without routing or fallback", () => {
  it("returns only the exact supported signed profile, not the largest effort", () => {
    expect(admitExplicitProfile(selected(), profiles, [contract], contract.version, contract.sha256, "read_only"))
      .toEqual({ selected: selected(), action: "cx_low" });
  });
  it.each([undefined, null, {}, { ...selected(), api_key: "not-real" }, { ...selected(), effort: "ultra" },
    { ...selected(), model: "unlisted" }, { ...selected(), permission_profile: "workspace_write" },
    { ...selected(), provider: "unknown" }])("rejects unsupported/expanded selection without fallback", value => {
    expect(() => admitExplicitProfile(value, profiles, [contract], contract.version, contract.sha256, "read_only")).toThrow();
  });
  it("matches the service tier as a fourth field and never substitutes a twin (stage 7a)", () => {
    const tiered = { ...profiles, cx_low_fast: { provider: "codex", model: "gpt-fixture", effort: "low", service_tier: "priority" },
      cx_low_ultrafast: { provider: "codex", model: "gpt-fixture", effort: "low", service_tier: "ultrafast" } } as const;
    // A Standard tuple keeps its old action although it now has tier twins.
    expect(admitExplicitProfile(selected(), tiered, [contract], contract.version, contract.sha256, "read_only"))
      .toEqual({ selected: selected(), action: "cx_low" });
    expect(admitExplicitProfile({ ...selected(), service_tier: "priority" }, tiered, [contract], contract.version, contract.sha256, "read_only").action)
      .toBe("cx_low_fast");
    expect(admitExplicitProfile({ ...selected(), service_tier: "ultrafast" }, tiered, [contract], contract.version, contract.sha256, "read_only").action)
      .toBe("cx_low_ultrafast");
    // No twin: a tier is denied, never run at Standard; "default" and unknown values are denied; Claude has no tier.
    for (const value of [{ ...selected("codex", "high"), service_tier: "priority" }, { ...selected(), service_tier: "default" },
      { ...selected(), service_tier: "turbo" }, { ...selected(), service_tier: null },
      { ...selected("claude"), service_tier: "priority" }]) {
      expect(() => admitExplicitProfile(value, tiered, [contract], contract.version, contract.sha256, "read_only")).toThrow();
    }
    // Without tier profiles (an older bundle) a tier tuple is denied.
    expect(() => admitExplicitProfile({ ...selected(), service_tier: "priority" }, profiles, [contract], contract.version, contract.sha256, "read_only")).toThrow();
  });
  it("authorizes a Fast tuple end to end with the tier action and an unchanged startup contract (stage 7a)", async () => {
    const f = fixture({ tiered: true }), body: any = input("codex");
    body.selected = { ...body.selected, service_tier: "priority" };
    const response = await call(f.env, body);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ status: "step", provider: "codex", action: "cx_low_fast",
      permission_profile: "read_only", startup_contract: { schema: 1, completion_feedback_schema: 1,
        model_availability_schema: 1, executor_contract_sha256: contract.sha256, model: "gpt-fixture", effort: "low",
        state_storage: "pool_v1" } });
    expect(f.persisted().execution_profiles.cx_low_fast).toEqual(tieredBundle.execution_profiles.cx_low_fast);
    // The same Standard tuple against the tiered bundle keeps its old action.
    const g = fixture({ tiered: true }); const standard = await call(g.env, input("codex"));
    expect((await standard.json() as any).action).toBe("cx_low");
    // Before the v71 pin (no tier profile), the tier tuple is denied and nothing is persisted.
    const h = fixture(); expect((await call(h.env, body)).status).toBe(400); expect(h.counts().begins).toBe(0);
  });
  it("denies ambiguous profile and mismatched executor contract", () => {
    expect(() => admitExplicitProfile(selected(), { ...profiles, duplicate: profiles.cx_low }, [contract], contract.version, contract.sha256, "read_only")).toThrow();
    expect(() => admitExplicitProfile(selected(), profiles, [contract], contract.version, hex("f"), "read_only")).toThrow();
  });
  it.each(["codex", "claude"])("authorizes %s unchanged with one pooled ledger and zero inference/judge calls", async provider => {
    const f = fixture(); const response = await call(f.env, input(provider));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ status: "step", provider, action: provider === "codex" ? "cx_low" : "cl_low",
      permission_profile: "read_only", startup_contract: { schema: 1, completion_feedback_schema: 1,
        model_availability_schema: 1, executor_contract_sha256: contract.sha256,
        model: selected(provider).model, effort: "low", state_storage: "pool_v1" } });
    expect(f.counts()).toEqual({ calls: 0, budgets: 1, begins: 1 });
    expect(f.persisted()).toMatchObject({ provider, max_steps: 1, provider_pinned: true,
      required_startup_contract: 1, permission_profile: "read_only", verification_profile: "native_record",
      route_id: "rcc-local-" + executionID.replaceAll("-", ""), capacity_plan: { codex: 100, claude: 100 } });
  });
  it.each(["scope", "catalog", "missing-catalog", "task-hash", "provider-preference", "capacity", "extra-field", "wrong-contract"])("rejects %s before any authorization state", async defect => {
    const f = fixture(), body: any = input("claude");
    if (defect === "scope") body.selected.permission_profile = "workspace_write";
    if (defect === "catalog") body.task.execution_context.available_claude_models = [];
    if (defect === "missing-catalog") delete body.task.execution_context.available_claude_models;
    if (defect === "task-hash") body.task.content = "different objective";
    if (defect === "provider-preference") body.task.provider_preference = "codex";
    if (defect === "capacity") body.task.capacity_plan.claude = 0;
    if (defect === "extra-field") body.task.fallback = "codex";
    if (defect === "wrong-contract") body.task.executor_contract_sha256 = hex("f");
    expect((await call(f.env, body)).status).toBe(400); expect(f.counts()).toEqual({ calls: 0, budgets: 0, begins: 0 });
  });
  it("admits claude/none as an exact tuple; codex/none is rejected even if a table listed it", () => {
    // 2026-10-15: "none" is a Claude model with no effort control (haiku), never a Codex level.
    const none = { provider: "claude", model: "claude-effortless", effort: "none", permission_profile: "read_only" };
    expect(admitExplicitProfile(none, profiles, [contract], contract.version, contract.sha256, "read_only"))
      .toEqual({ selected: none, action: "cl_none" });
    const withCodexNone = { ...profiles, cx_none: { provider: "codex", model: "gpt-fixture", effort: "none" } } as const;
    expect(() => admitExplicitProfile(selected("codex", "none"), withCodexNone, [contract], contract.version, contract.sha256, "read_only")).toThrow();
    expect(() => admitExplicitProfile({ ...none, model: "claude-fixture" }, profiles, [contract], contract.version, contract.sha256, "read_only")).toThrow();
  });
  it("authorizes the effortless Claude tuple end to end against its none-only inventory row", async () => {
    const f = fixture(), body: any = input("claude");
    body.selected = { provider: "claude", model: "claude-effortless", effort: "none", permission_profile: "read_only" };
    body.task.execution_context.available_claude_models = [{ model: "claude-effortless", supported_efforts: ["none"] },
      { model: "claude-fixture", supported_efforts: ["low"] }];
    const response = await call(f.env, body);
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ status: "step", provider: "claude", action: "cl_none",
      startup_contract: { model: "claude-effortless", effort: "none" } });
    expect(f.counts()).toEqual({ calls: 0, budgets: 1, begins: 1 });
    // A model whose row has effort levels cannot be authorized at "none".
    const g = fixture(), levelled: any = input("claude");
    levelled.selected = { ...body.selected };
    levelled.task.execution_context.available_claude_models = [{ model: "claude-effortless", supported_efforts: ["low"] }];
    expect((await call(g.env, levelled)).status).toBe(400); expect(g.counts().begins).toBe(0);
  });
  it.each([{ budget: false }, { ready: false }])("preserves existing budget/readiness denial", async conditions => {
    const f = fixture(conditions); expect((await call(f.env, input())).status).toBe(400);
    expect(f.counts().calls).toBe(0); expect(f.counts().begins).toBe(0);
  });
});
