import Foundation

/// Release 7a (DESIGN-7A §4.2, PLAN-7A-P2 step 2 item 6): the Swift mirror of
/// `scripts/routing-law-policy.json` `service_tiers`, the one place that holds the
/// Codex service-tier ids, labels, published multipliers and the Ultrafast plan gate.
/// The builder needs the same data before dispatch (refusals, `estimated_cost_units`).
/// `Stage7aServiceTiersMirrorFixture` reads the policy file and requires this mirror
/// to equal it, so the two cannot drift. Multipliers are provisional (S7-L13).
public enum ServiceTiers {
    public struct Tier: Equatable, Sendable {
        public var id: String
        public var label: String
        /// Published included-usage multiplier per model (R1: priced only where published).
        public var multiplier: [String: Double]
        /// Models that advertise the tier but have no published multiplier (refusal T10, no profile).
        public var advertisedUnpriced: [String]
        /// Plans that may run the tier, per model (Ultrafast only; nil = no plan gate).
        public var plans: [String: [String]]?
    }
    public static let basis = "published_included_usage_multiplier"
    public static let provisional = true
    public static let tiers: [String: Tier] = [
        "priority": Tier(id: "priority", label: "Fast",
                         // Release 8r (2026-12-11): gpt-6.3-astra Fast 2x (Codex pricing page, Speed multipliers).
                         multiplier: ["gpt-6.2-astra": 2, "gpt-6.3-astra": 2, "gpt-6.2-sol": 2, "gpt-6.1-sol": 2.5,
                                      "gpt-6.1-terra": 2.5, "gpt-6-astra": 2.5, "gpt-6-sol": 2.5, "gpt-6-luna": 2.5],
                         advertisedUnpriced: ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"], plans: nil),
        "ultrafast": Tier(id: "ultrafast", label: "Ultrafast",
                          multiplier: ["gpt-6.2-astra": 6, "gpt-6.2-sol": 6, "gpt-6-astra": 8, "gpt-6.1-sol": 8],
                          advertisedUnpriced: [],
                          plans: ["gpt-6.2-sol": ["codex:promax", "codex:pro"], "gpt-6.2-astra": ["codex:promax"],
                                  "gpt-6-astra": ["codex:promax"], "gpt-6.1-sol": ["codex:promax"]]),
    ]
    /// The ids a profile's `service_tier` may carry (`default` is never a profile: S7-L2).
    public static let profileTierIDs: Set<String> = Set(tiers.keys)
    /// The tier's multiplier for a model, nil when the tier is unpriced for it.
    public static func multiplier(_ tier: String, model: String) -> Double? { tiers[tier]?.multiplier[model] }
}
