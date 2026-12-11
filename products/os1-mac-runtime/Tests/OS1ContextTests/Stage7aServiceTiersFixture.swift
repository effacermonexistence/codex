import Foundation
import OS1Context

/// Release 7a phase 2, slice A: T-P2 (profile census of Config/production.json) and the T-G1 mirror row
/// (`ServiceTiers` equals `scripts/routing-law-policy.json` `service_tiers`; profiles and multipliers one to one).
func runStage7aServiceTiersFixtures() throws {
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "Stage7aServiceTiers", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let table = config["execution_profiles"] as! [String: [String: Any]]
    // T-P2: 223 entries, 152 Standard; 47 Fast, 24 Ultrafast; each tier id is its twin's id plus the suffix.
    // (7a: 211, 146, 41, 24; release 8r, 2026-12-11: + gpt-6.3-astra low..ultra, Standard and Fast.)
    try check(table.count == 223, "T-P2: 223 profiles, found \(table.count)")
    let tiered = table.filter { $0.value["service_tier"] != nil }
    try check(table.count - tiered.count == 152, "T-P2: 152 Standard profiles")
    let fast = tiered.filter { $0.value["service_tier"] as? String == "priority" }
    let ultra = tiered.filter { $0.value["service_tier"] as? String == "ultrafast" }
    try check(fast.count == 47 && ultra.count == 24 && fast.count + ultra.count == tiered.count,
              "T-P2: 47 Fast and 24 Ultrafast, found \(fast.count)/\(ultra.count)/\(tiered.count)")
    for (action, value) in tiered {
        let tier = value["service_tier"] as! String
        let suffix = tier == "priority" ? "_fast" : "_ultrafast"
        try check(action.hasSuffix(suffix), "T-P2: \(action) ends with \(suffix)")
        let twin = table[String(action.dropLast(suffix.count))]
        try check(twin != nil && twin?["service_tier"] == nil && twin?["provider"] as? String == "codex" &&
                  value["provider"] as? String == "codex" && twin?["model"] as? String == value["model"] as? String &&
                  twin?["effort"] as? String == value["effort"] as? String && Set(value.keys) == ["provider", "model", "effort", "service_tier"],
                  "T-P2: \(action) is its Standard twin plus service_tier")
        let model = value["model"] as! String
        try check(!model.hasPrefix("gpt-5.6") && !model.contains("daybreak"), "T-P2: no tier profile for \(model)")
    }
    // T-G1 mirror row: the Swift mirror equals the policy section.
    let policy = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("scripts/routing-law-policy.json"))) as! [String: Any]
    let section = policy["service_tiers"] as! [String: Any]
    try check(section["basis"] as? String == ServiceTiers.basis && section["provisional"] as? Bool == ServiceTiers.provisional,
              "T-G1: basis and provisional mirrored")
    let tiers = section["tiers"] as! [String: [String: Any]]
    try check(Set(tiers.keys) == Set(ServiceTiers.tiers.keys) && ServiceTiers.profileTierIDs == ["priority", "ultrafast"],
              "T-G1: tier ids mirrored")
    for (id, body) in tiers {
        let mirror = ServiceTiers.tiers[id]!
        let multiplier = (body["multiplier"] as! [String: NSNumber]).mapValues(\.doubleValue)
        let plans = (body["plans"] as? [String: [String]])
        try check(mirror.id == id && mirror.label == body["label"] as? String && mirror.multiplier == multiplier &&
                  mirror.advertisedUnpriced == (body["advertised_unpriced"] as? [String] ?? []) && mirror.plans == plans &&
                  Set(body.keys).isSubset(of: ["label", "multiplier", "advertised_unpriced", "plans"]),
                  "T-G1: tier \(id) mirrored")
        // Profiles and multipliers one to one: a model has tier profiles exactly when the tier has its multiplier.
        let profiled = Set(tiered.filter { $0.value["service_tier"] as? String == id }.map { $0.value["model"] as! String })
        try check(profiled == Set(multiplier.keys), "T-G1: \(id) profiles \(profiled.sorted()) = multipliers \(multiplier.keys.sorted())")
        try check(Set(mirror.advertisedUnpriced).isDisjoint(with: profiled), "T-G1: \(id) unpriced models have no profile")
        // Every effort of a tier-capable model has its tier profile (a pool reference effort exists inside a tier catalog).
        for model in profiled {
            let standard = Set(table.values.filter { $0["service_tier"] == nil && $0["provider"] as? String == "codex" && $0["model"] as? String == model }.map { $0["effort"] as! String })
            let tierEfforts = Set(tiered.values.filter { $0["service_tier"] as? String == id && $0["model"] as? String == model }.map { $0["effort"] as! String })
            try check(standard == tierEfforts, "T-G1: \(id) \(model) has every Standard effort")
        }
    }
    print("Stage 7a service tiers (T-P2 census, T-G1 mirror): \(checks) checks OK")
}
