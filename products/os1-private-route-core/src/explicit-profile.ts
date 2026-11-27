import { SERVICE_TIERS, type ExecutionProfiles, type PolicyBundle, type ServiceTier } from "./bundle";
import { backendEffort } from "./execution-context";

export type ExplicitProfile = {
  provider: "codex" | "claude";
  model: string;
  effort: string;
  permission_profile: "read_only" | "workspace_write";
  /** Stage 7a: only "priority" or "ultrafast", only for Codex; absent is Standard ("default" never reaches here). */
  service_tier?: ServiceTier;
};

/** Authorization is not routing: admit this exact configured tuple or deny it.
 * No model invocation, name ranking, quota substitution or fallback exists here. */
export function admitExplicitProfile(value: unknown, profiles: ExecutionProfiles,
  contracts: PolicyBundle["executor_contracts"], contractVersion: string, contractSHA: string,
  permission: unknown): { selected: ExplicitProfile; action: string } {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw Error("denied");
  const v = value as Record<string, unknown>;
  const keys = Object.keys(v).sort().join("|");
  if ((keys !== "effort|model|permission_profile|provider" &&
       !(keys === "effort|model|permission_profile|provider|service_tier" && v.provider === "codex" &&
         typeof v.service_tier === "string" && SERVICE_TIERS.has(v.service_tier))) ||
      typeof v.provider !== "string" || !["codex", "claude"].includes(v.provider) ||
      typeof v.model !== "string" || !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/.test(v.model) ||
      typeof v.effort !== "string" || !backendEffort(v.provider, v.effort) ||
      typeof v.permission_profile !== "string" || !["read_only", "workspace_write"].includes(v.permission_profile) ||
      v.permission_profile !== permission ||
      !/^[A-Za-z0-9._-]{8,96}$/.test(contractVersion) || !/^[a-f0-9]{64}$/.test(contractSHA) ||
      !contracts.some(c => c.version === contractVersion && c.sha256 === contractSHA)) throw Error("denied");
  const matches = Object.entries(profiles).filter(([, p]) =>
    p.provider === v.provider && p.model === v.model && p.effort === v.effort && p.service_tier === v.service_tier);
  if (matches.length !== 1) throw Error("denied");
  return { selected: v as ExplicitProfile, action: matches[0]![0] };
}
