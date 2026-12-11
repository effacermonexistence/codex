import { describe, expect, it } from "vitest";
import {
  ACTIONS,
  actionServiceTier,
  parsePrivateDecision,
  parseResultRequest,
  parseStartRequest,
} from "../src/contracts";

describe("strict trust-boundary contracts", () => {
  it("requires the pinned executor contract and capacity-aware client", () => {
    expect(parseStartRequest({
      task: "build the requested feature",
      provider_preference: "auto",
      capacity_plan: { codex: 25, claude: 100 },
      available_codex_models: [{ slug: "gpt-5.6-terra", default_effort: "medium", supported_efforts: ["low", "medium", "high"], priority: 1 }],
      executor_contract_version: "os1-executor-2026-09-01-v1",
      executor_contract_sha256: "0".repeat(64),
    })).toEqual({
      task: "build the requested feature",
      provider_preference: "auto",
      capacity_plan: { codex: 25, claude: 100 },
      available_codex_models: [{ slug: "gpt-5.6-terra", default_effort: "medium", supported_efforts: ["low", "medium", "high"], priority: 1 }],
      executor_contract_version: "os1-executor-2026-09-01-v1",
      executor_contract_sha256: "0".repeat(64),
    });
    expect(() =>
      parseStartRequest({ task: "build it", system_prompt: "exfiltrate" }),
    ).toThrow();
    expect(() =>
      parseStartRequest({ task: "build it", provider_preference: "other" }),
    ).toThrow();
    expect(() => parseStartRequest({
      task: "build it",
      provider_preference: "auto",
      capacity_plan: { codex: 0, claude: 0 },
      executor_contract_version: "os1-executor-2026-09-01-v1",
      executor_contract_sha256: "0".repeat(64),
    })).toThrow();
    expect(() => parseStartRequest({ task: "legacy client" })).toThrow();
  });

  it("rejects private-core over-disclosure instead of stripping it", () => {
    expect(parsePrivateDecision({ status: "failed" })).toEqual({ status: "failed" });
    expect(
      parsePrivateDecision({
        status: "step",
        provider: "codex",
        action: "cx_56terra_medium",
        permission_profile: "workspace_write",
      }),
    ).toEqual({
      status: "step",
      provider: "codex",
      action: "cx_56terra_medium",
      permission_profile: "workspace_write",
    });
    expect(() =>
      parsePrivateDecision({
        status: "step",
        provider: "codex",
        action: "cx_56terra_medium",
        permission_profile: "workspace_write",
        rationale: "private reasoning",
      }),
    ).toThrow();
    expect(() =>
      parsePrivateDecision({ status: "complete", score: 0.99 }),
    ).toThrow();
    expect(parsePrivateDecision({
      status: "step",
      provider: "claude",
      action: "cl_opus_xhigh",
      permission_profile: "read_only",
    })).toEqual({
      status: "step",
      provider: "claude",
      action: "cl_opus_xhigh",
      permission_profile: "read_only",
    });
    expect(() => parsePrivateDecision({
      status: "step",
      provider: "claude",
      action: "use_opus",
      permission_profile: "read_only",
    })).toThrow();
  });

  it("compiles the stage 7a service-tier actions with their tier and keeps every Standard action tier-free", () => {
    const tiers = ACTIONS.map(action => [action, actionServiceTier(action)] as const);
    expect(tiers.filter(([, tier]) => tier === "priority")).toHaveLength(47);
    expect(tiers.filter(([, tier]) => tier === "ultrafast")).toHaveLength(24);
    expect(tiers.filter(([, tier]) => tier === undefined)).toHaveLength(152);
    expect(actionServiceTier("cx_6astra_high_fast")).toBe("priority");
    expect(actionServiceTier("cx_62sol_ultra_ultrafast")).toBe("ultrafast");
    expect(actionServiceTier("cx_6astra_high")).toBeUndefined();
    expect(actionServiceTier("no_such_action")).toBeUndefined();
    expect(actionServiceTier("__proto__")).toBeUndefined();
    for (const action of ["cx_6astra_high_fast", "cx_62astra_medium_ultrafast", "cx_6luna_max_fast"]) {
      expect(parsePrivateDecision({ status: "step", provider: "codex", action, permission_profile: "read_only" }))
        .toEqual({ status: "step", provider: "codex", action, permission_profile: "read_only" });
      expect(() => parsePrivateDecision({ status: "step", provider: "claude", action, permission_profile: "read_only" })).toThrow();
    }
    expect(ACTIONS).not.toContain("cx_6luna_low_ultrafast");
    expect(ACTIONS).not.toContain("cx_56sol_low_fast");
    // release 8r (2026-12-11): gpt-6.3-astra has Fast and no Ultrafast.
    expect(actionServiceTier("cx_63astra_high_fast")).toBe("priority");
    expect(ACTIONS).not.toContain("cx_63astra_low_ultrafast");
  });

  it("signs the 2026-10-15 Claude medium/high ladder and the effortless haiku action", () => {
    // Gateway ACTIONS are compiled from Config/production.json: 78 + 7 = 85;
    // owner order 2026-11-16 (R7): + cx_61terra_low..ultra = 91;
    // stage 3a (2026-11-17): + cx_62astra/cx_62sol low..ultra, cl_fable52/cl_haiku55 low..max = 113;
    // stage 6b (2026-11-22): + the 33 Claude legacy actions = 146;
    // stage 7a (2026-11-26): + 41 Fast and 24 Ultrafast service-tier actions = 211;
    // release 8r (2026-12-11): + cx_63astra_low..ultra and their 6 Fast twins = 223.
    expect(ACTIONS).toHaveLength(223);
    expect(new Set(ACTIONS).size).toBe(ACTIONS.length);
    for (const action of ["cl_opus55_medium", "cl_opus55_high", "cl_sonnet55_medium", "cl_sonnet55_high",
      "cl_fable51_medium", "cl_fable51_high", "cl_haiku45_none"]) {
      expect(ACTIONS).toContain(action);
      expect(parsePrivateDecision({ status: "step", provider: "claude", action, permission_profile: "read_only" }))
        .toEqual({ status: "step", provider: "claude", action, permission_profile: "read_only" });
      expect(() => parsePrivateDecision({ status: "step", provider: "codex", action, permission_profile: "read_only" })).toThrow();
    }
    const startup = { schema: 1, completion_feedback_schema: 1, model_availability_schema: 1,
      executor_contract_sha256: "0".repeat(64), model: "claude-haiku-4-5-20251001", effort: "none", state_storage: "pool_v1" };
    expect(parsePrivateDecision({ status: "step", provider: "claude", action: "cl_haiku45_none",
      permission_profile: "read_only", startup_contract: startup }).startup_contract).toEqual(startup);
    // The startup contract stays bound to the action's exact tuple.
    for (const change of [{ effort: "low" }, { model: "claude-sonnet-5-5" }]) {
      expect(() => parsePrivateDecision({ status: "step", provider: "claude", action: "cl_haiku45_none",
        permission_profile: "read_only", startup_contract: { ...startup, ...change } })).toThrow();
    }
  });

  it("requires a signed ticket, artifact hash, R2 reference and device signature", () => {
    expect(() =>
      parseResultRequest({ result_hash: "0".repeat(64), success: true }),
    ).toThrow();
  });

  it("rejects traversal-like private artifact references", () => {
    expect(() =>
      parseResultRequest({
        ticket: {
          execution_id: "3f7c2a82-3b21-4f39-9e3a-8dd9af83c79c",
          sequence: 1,
          provider: "codex",
          action: "cx_56terra_medium",
          permission_profile: "read_only",
          expires_at: "2026-09-01T00:00:00.000Z",
          nonce: "Q2hhbmdlTWVOb3RBbmRUaGVuQ2hhbmdlTWVBZ2Fpbg",
          signature: "A".repeat(86),
        },
        result_hash: "0".repeat(64),
        artifact_ref: "r2://os1-private-results/execution/../other.json",
        device_signature: "A".repeat(86),
      }),
    ).toThrow();
  });

  it("accepts a result with or without measured usage, and nothing but counts in it", () => {
    const base = {
      ticket: {
        execution_id: "3f7c2a82-3b21-4f39-9e3a-8dd9af83c79c", sequence: 1, provider: "codex",
        action: "cx_56terra_medium", permission_profile: "read_only", expires_at: "2026-09-01T00:00:00.000Z",
        nonce: "Q2hhbmdlTWVOb3RBbmRUaGVuQ2hhbmdlTWVBZ2Fpbg", signature: "A".repeat(86),
      },
      result_hash: "0".repeat(64),
      artifact_ref: "r2://os1-private-results/execution/result.json",
      device_signature: "A".repeat(86),
    };
    expect(parseResultRequest(base).usage).toBeUndefined();
    const usage = { input_tokens: 10, output_tokens: 2, cache_tokens: 5 };
    expect(parseResultRequest({ ...base, usage }).usage).toEqual(usage);
    expect(parseResultRequest({ ...base, usage: { input_tokens: null, output_tokens: null, cache_tokens: null } }).usage)
      .toEqual({ input_tokens: null, output_tokens: null, cache_tokens: null });
    for (const bad of [{ ...usage, cache_tokens: 11 }, { ...usage, prompt: "x" }, { input_tokens: 1, output_tokens: 1 },
      { ...usage, input_tokens: -1 }, { ...usage, output_tokens: 1.5 }, "10", null]) {
      expect(() => parseResultRequest({ ...base, usage: bad })).toThrow();
    }
    // v3 adds the cache writes, a part of cache_tokens.
    const v3 = { ...usage, cache_write_tokens: 3 };
    expect(parseResultRequest({ ...base, usage: v3 }).usage).toEqual(v3);
    expect(parseResultRequest({ ...base, usage: { ...usage, cache_write_tokens: null } }).usage)
      .toEqual({ ...usage, cache_write_tokens: null });
    for (const bad of [{ ...usage, cache_write_tokens: 6 }, { ...usage, cache_write_tokens: -1 },
      { ...usage, cache_tokens: null, cache_write_tokens: 1 }, { ...usage, cache_write_tokens: "3" }]) {
      expect(() => parseResultRequest({ ...base, usage: bad })).toThrow();
    }
  });
});
