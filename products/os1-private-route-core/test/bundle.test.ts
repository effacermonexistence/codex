import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { loadPolicyBundle, parsePolicyBundle } from "../src/bundle";
import { createHash } from "node:crypto";

const bundle = {
  schema: 4,
  policy_version: "policy-test-v1",
  executor_contracts: [{ version: "executor-test-v1", sha256: "0".repeat(64) }],
  execution_profiles: {
    os1_exact: { provider: "local", model: "local-deterministic", effort: "none" },
    cx_fast: { provider: "codex", model: "gpt-efficient", effort: "low" },
    cx_standard: { provider: "codex", model: "gpt-standard", effort: "medium" },
    cl_standard: { provider: "claude", model: "sonnet", effort: "medium" },
    cl_deep: { provider: "claude", model: "opus", effort: "xhigh" },
  },
  maximum_steps: 4,
  rcc: {
    adapter_version: "os1-rcc-adapter-v1",
    policy_sha256: "1".repeat(64),
    engine_sha256: "2".repeat(64),
    authority_sha256: "3".repeat(64),
  },
};

describe("private policy bundle", () => {
  it("single-flights immutable reads, returns independent clones, retains size/namespace boundaries", async () => {
    const bytes = new TextEncoder().encode(JSON.stringify(bundle));
    const sha = createHash("sha256").update(bytes).digest("hex");
    let gets = 0;
    const binding = { get: async () => { gets++; await new Promise(r => setTimeout(r, 5)); return { size: bytes.length, arrayBuffer: async () => bytes.buffer }; } };
    const env = { POLICY_BUNDLE_KEY: `os1/policies/${sha}.json`, POLICY_BUNDLE_SHA256: sha,
      MAX_POLICY_BUNDLE_BYTES: "65536", POLICY_BUNDLES: binding } as unknown as Env;
    const [a,b] = await Promise.all([loadPolicyBundle(env),loadPolicyBundle(env)]);
    expect(gets).toBe(1); a.policy_version = "mutated-caller";
    expect(b.policy_version).toBe(bundle.policy_version);
    expect((await loadPolicyBundle(env)).policy_version).toBe(bundle.policy_version);
    expect(gets).toBe(1);
    await expect(loadPolicyBundle({...env, MAX_POLICY_BUNDLE_BYTES: "2"} as Env)).rejects.toThrow("unavailable");
    await expect(loadPolicyBundle({...env, POLICY_BUNDLES: {get: async () => null}} as unknown as Env)).rejects.toThrow("unavailable");
  });
  it("failed integrity does not poison a later valid acquisition", async () => {
    const bytes = new TextEncoder().encode(JSON.stringify(bundle));
    const sha = createHash("sha256").update(bytes).digest("hex"); let bad = true, gets = 0;
    const env = { POLICY_BUNDLE_KEY: `os1/policies/${sha}.json`, POLICY_BUNDLE_SHA256: sha,
      MAX_POLICY_BUNDLE_BYTES: "65536", POLICY_BUNDLES: {get: async () => {gets++; return {size: bytes.length,
        arrayBuffer: async () => bad ? new TextEncoder().encode("wrong content").buffer : bytes.buffer};}} } as unknown as Env;
    await expect(loadPolicyBundle(env)).rejects.toThrow("integrity"); bad=false;
    expect((await loadPolicyBundle(env)).policy_version).toBe(bundle.policy_version); expect(gets).toBe(2);
  });
  it("loads the persisted immutable policy during rollover and rejects substitution", async () => {
    const bytes = new TextEncoder().encode(JSON.stringify(bundle));
    const priorSha = createHash("sha256").update(bytes).digest("hex");
    const requested: string[] = [];
    const env = { POLICY_BUNDLE_KEY: `os1/policies/${"f".repeat(64)}.json`,
      POLICY_BUNDLE_SHA256: "f".repeat(64), MAX_POLICY_BUNDLE_BYTES: "65536",
      POLICY_BUNDLES: { get: async (key: string) => { requested.push(key); return {
        size: bytes.length, arrayBuffer: async () => bytes.buffer,
      }; } } } as unknown as Env;
    expect((await loadPolicyBundle(env, priorSha)).policy_version).toBe(bundle.policy_version);
    expect(requested).toEqual([`os1/policies/${priorSha}.json`]);
    await expect(loadPolicyBundle(env)).rejects.toThrow("integrity");
    await expect(loadPolicyBundle(env, "../escape")).rejects.toThrow("configuration");
  });
  const candidatePath = process.env.OS1_POLICY_CANDIDATE;
  if (candidatePath) {
    it("validates the generated private rollout candidate", () => {
      const candidate = parsePolicyBundle(readFileSync(candidatePath, "utf8"));
      expect(candidate.schema).toBe(4);
      expect(candidate.executor_contracts.length).toBeGreaterThanOrEqual(1);
      expect(candidate.executor_contracts.length).toBeLessThanOrEqual(4);
      expect(candidate.execution_profiles.cl_opus_xhigh.effort).toBe("xhigh");
      expect(candidate.execution_profiles.cx_56luna_low.model).toBe("gpt-5.6-luna");
    });
  }
  it("accepts the exact version-pinned policy schema", () => {
    expect(parsePolicyBundle(JSON.stringify(bundle)).policy_version).toBe("policy-test-v1");
    expect(parsePolicyBundle(JSON.stringify(bundle)).executor_contracts).toEqual(bundle.executor_contracts);
  });
  it("supports a bounded contract rollover without accepting arbitrary client contracts", () => {
    const current = {
      ...bundle,
      executor_contracts: [
        bundle.executor_contracts[0],
        { version: "executor-test-v2", sha256: "1".repeat(64) },
      ],
    } as Record<string, unknown>;
    expect(parsePolicyBundle(JSON.stringify(current)).executor_contracts).toHaveLength(2);
    expect(() => parsePolicyBundle(JSON.stringify({
      ...current,
      executor_contracts: Array.from({ length: 5 }, (_, index) => ({
        version: `executor-test-v${index + 1}`,
        sha256: String(index).repeat(64),
      })),
    }))).toThrow();
    expect(() => parsePolicyBundle(JSON.stringify({
      ...current,
      execution_profiles: {
        ...(current.execution_profiles as Record<string, unknown>),
        cx_bad: { provider: "codex", model: "../../escape", effort: "medium" },
      },
    }))).toThrow();
  });
  it("admits the production profile table, including models added after astra", () => {
    const production = JSON.parse(readFileSync(new URL("../../os1-mac-runtime/Config/production.json", import.meta.url), "utf8"));
    const parsed = parsePolicyBundle(JSON.stringify({ ...bundle, execution_profiles: production.execution_profiles }));
    expect(Object.keys(parsed.execution_profiles).length).toBe(Object.keys(production.execution_profiles).length);
    // 2026-10-15: 78 profiles + the Claude medium/high ladder and effortless haiku = 85;
    // owner order 2026-11-16 (R7): + gpt-6.1-terra low..ultra = 91;
    // stage 3a (2026-11-17): + cx_62astra/cx_62sol low..ultra, cl_fable52/cl_haiku55 low..max = 113;
    // stage 6b (2026-11-22): + the Claude legacy models (cl_fable5, cl_opus5, cl_opus48, cl_opus47, cl_opus46,
    // cl_sonnet5, cl_sonnet46) = 146; stage 7a (2026-11-26): + 41 Fast and 24 Ultrafast service-tier profiles = 211;
    // release 8r (2026-12-11): + cx_63astra_low..ultra and their 6 Fast twins = 223.
    expect(Object.keys(parsed.execution_profiles)).toHaveLength(223);
    expect(parsed.execution_profiles.cl_haiku45_none).toEqual({ provider: "claude", model: "claude-haiku-4-5-20251001", effort: "none" });
    expect(parsed.execution_profiles.cl_sonnet55_medium).toEqual({ provider: "claude", model: "claude-sonnet-5-5", effort: "medium" });
    expect(parsed.execution_profiles.cl_opus55_high).toEqual({ provider: "claude", model: "claude-opus-5-5", effort: "high" });
    expect(parsed.execution_profiles.cl_fable51_medium).toEqual({ provider: "claude", model: "claude-fable-5-1", effort: "medium" });
    expect(new Set(Object.values(parsed.execution_profiles).map(p => `${p.provider}/${p.model}/${p.effort}`)).size).toBe(152);
    expect(new Set(Object.values(parsed.execution_profiles)
      .map(p => `${p.provider}/${p.model}/${p.effort}/${p.service_tier ?? ""}`)).size).toBe(223);
    expect(parsed.execution_profiles.cx_6astra_high_fast).toEqual({ provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: "priority" });
    expect(parsed.execution_profiles.cx_62astra_medium_ultrafast).toEqual({ provider: "codex", model: "gpt-6.2-astra", effort: "medium", service_tier: "ultrafast" });
    // A Standard profile keeps exactly three keys after parsing (no service_tier: undefined).
    expect(Object.keys(parsed.execution_profiles.cx_6astra_high!).sort()).toEqual(["effort", "model", "provider"]);
    expect(parsed.execution_profiles.cx_61terra_ultra).toEqual({ provider: "codex", model: "gpt-6.1-terra", effort: "ultra" });
    expect(parsed.execution_profiles.cx_62astra_ultra).toEqual({ provider: "codex", model: "gpt-6.2-astra", effort: "ultra" });
    expect(parsed.execution_profiles.cx_63astra_max).toEqual({ provider: "codex", model: "gpt-6.3-astra", effort: "max" });
    expect(parsed.execution_profiles.cx_63astra_high_fast).toEqual({ provider: "codex", model: "gpt-6.3-astra", effort: "high", service_tier: "priority" });
    expect(parsed.execution_profiles.cx_62sol_low).toEqual({ provider: "codex", model: "gpt-6.2-sol", effort: "low" });
    expect(parsed.execution_profiles.cl_fable52_max).toEqual({ provider: "claude", model: "claude-fable-5-2", effort: "max" });
    expect(parsed.execution_profiles.cl_haiku55_low).toEqual({ provider: "claude", model: "claude-haiku-5-5", effort: "low" });
    expect(parsed.execution_profiles.cx_6sol_medium).toEqual({ provider: "codex", model: "gpt-6-sol", effort: "medium" });
    expect(parsed.execution_profiles.cx_6luna_low).toEqual({ provider: "codex", model: "gpt-6-luna", effort: "low" });
    // Stage 6b: the parser takes 256 profiles at most.
    expect(parsed.execution_profiles.cl_fable5_max).toEqual({ provider: "claude", model: "claude-fable-5", effort: "max" });
    expect(parsed.execution_profiles.cl_opus48_xhigh).toEqual({ provider: "claude", model: "claude-opus-4-8", effort: "xhigh" });
    expect(parsed.execution_profiles.cl_sonnet46_max).toEqual({ provider: "claude", model: "claude-sonnet-4-6", effort: "max" });
    const sized = (length: number) => Object.fromEntries(Array.from({ length }, (_, index) =>
      [`cx_${index}`, { provider: "codex", model: "gpt-test", effort: "low" }]));
    expect(Object.keys(parsePolicyBundle(JSON.stringify({ ...bundle, execution_profiles: sized(256) })).execution_profiles)).toHaveLength(256);
    const oversized = sized(257);
    expect(() => parsePolicyBundle(JSON.stringify({ ...bundle, execution_profiles: oversized }))).toThrow();
  });
  it("binds effort none to local and to effortless Claude models, never to Codex", () => {
    // 2026-10-15: "none" means the model has no reasoning-effort control.
    const withProfile = (profile: Record<string, string>) => JSON.stringify({ ...bundle,
      execution_profiles: { ...bundle.execution_profiles, candidate: profile } });
    expect(parsePolicyBundle(withProfile({ provider: "claude", model: "claude-haiku-4-5-20251001", effort: "none" }))
      .execution_profiles.candidate).toEqual({ provider: "claude", model: "claude-haiku-4-5-20251001", effort: "none" });
    for (const effort of ["low", "medium", "high", "xhigh", "max"]) {
      expect(parsePolicyBundle(withProfile({ provider: "claude", model: "claude-sonnet-5-5", effort })).execution_profiles.candidate.effort).toBe(effort);
    }
    for (const invalid of [{ provider: "codex", model: "gpt-6-luna", effort: "none" },
      { provider: "local", model: "local-deterministic", effort: "low" },
      { provider: "local", model: "gpt-6-luna", effort: "none" },
      { provider: "claude", model: "claude-haiku-4-5-20251001", effort: "unbounded" }]) {
      expect(() => parsePolicyBundle(withProfile(invalid))).toThrow();
    }
  });
  it("admits a Codex service_tier of priority or ultrafast only (stage 7a)", () => {
    const withProfile = (profile: Record<string, string>) => JSON.stringify({ ...bundle,
      execution_profiles: { ...bundle.execution_profiles, candidate: profile } });
    for (const service_tier of ["priority", "ultrafast"]) {
      expect(parsePolicyBundle(withProfile({ provider: "codex", model: "gpt-6-astra", effort: "high", service_tier }))
        .execution_profiles.candidate).toEqual({ provider: "codex", model: "gpt-6-astra", effort: "high", service_tier });
    }
    for (const invalid of [{ provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: "default" },
      { provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: "fast" },
      { provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: "" },
      { provider: "claude", model: "claude-opus-5-5", effort: "high", service_tier: "priority" },
      { provider: "local", model: "local-deterministic", effort: "none", service_tier: "priority" },
      { provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: "priority", speed: "fast" }]) {
      expect(() => parsePolicyBundle(withProfile(invalid))).toThrow();
    }
    expect(() => parsePolicyBundle(JSON.stringify({ ...bundle, execution_profiles: { ...bundle.execution_profiles,
      candidate: { provider: "codex", model: "gpt-6-astra", effort: "high", service_tier: null } } }))).toThrow();
  });
  it("rejects unknown fields and invalid contract hashes", () => {
    expect(() => parsePolicyBundle(JSON.stringify({ ...bundle, rationale: "leak" }))).toThrow();
    expect(() => parsePolicyBundle(JSON.stringify({ ...bundle, schema: 3 }))).toThrow();
    expect(() => parsePolicyBundle(JSON.stringify({
      ...bundle,
      executor_contracts: [{ version: "executor-test-v1", sha256: "bad" }],
    }))).toThrow();
  });
});
