import Foundation
import OS1Context

/// Release 8t, item R8 (C1 of stage8s/design1/result-line1.json; lead decision 8T-L6): the listed-model coverage check.
/// Test only: it changes no rule. It compares the account's Codex model list, recorded below, with what OS-1 knows:
/// - every listed model is classified exactly one way: tiered (`ModelTiers.table`), known untiered
///   (`ModelTiers.knownUntiered`, held from its family word or not) or named-only (`ModelTiers.namedOnlyGate`, which
///   must also be known untiered and held); a listed model OS-1 does not know fails with a sentence that says what to add;
/// - every effort and every speed tier the list shows for a model has a Config/production.json profile (a tier at every
///   effort that has a Standard profile), or an entry of the short allow-list below, each with its reason;
/// - a hidden model has no profile and no speed multiplier (the host asks model/list for no hidden model);
/// - every allow-list entry is used, and its reason still holds in the code.
/// The recorded list holds metadata fields only (slug, visibility, priority, supported_reasoning_levels,
/// default_reasoning_level, service_tiers ids). Source: the Codex table of stage8s/design1/result-line1.json (read-only
/// coverage report of release 8r, 2026-12-12: models_cache fetched_at 2026-12-12T16:52:38Z, client 0.177.1, 12 listed
/// and 2 hidden models). Nobody opened the owner's ~/.codex for it (8T-L6). That table writes the efforts as ranges:
/// "low..ultra" is low, medium, high, xhigh, max, ultra; "low..max" is low to max; gpt-6.3-astra adds "persistent". It
/// records no efforts, tiers or visibility word for the two hidden models (only that they are hidden), so they carry none.
/// The profiled models the list no longer shows (gpt-5.5, gpt-5.4, gpt-5.4-mini, gpt-5.3-codex-spark) are printed as a
/// fact, never a failure (ALL-MODELS-PLAN rule R6 forbids removing their profiles). Claude has no recorded list here.
fileprivate struct R8ListedCodexModel: Sendable {
    let slug: String
    /// visibility "list" (true) or hidden (false).
    let listed: Bool
    let priority: Int
    let efforts: [String]
    let defaultEffort: String?
    let serviceTiers: [String]
}

/// One allowed gap: a listed effort (`effort`) or a listed speed tier (`tier`) of `slug` that has no profile on purpose.
fileprivate struct R8Allowance: Sendable {
    let slug: String
    let effort: String?
    let tier: String?
    let reason: String
}

/// The owner-facing failure sentences of the coverage check (the self-test rows compare them exactly).
fileprivate enum R8Sentence {
    static func unknown(_ slug: String) -> String {
        "listed Codex model \(slug) is unknown to OS-1: add it to ModelTiers.table with its tier, or to " +
            "ModelTiers.knownUntiered (and to ModelTiers.heldFromFamilyWords while its family has a tiered model) so that only " +
            "a request naming it can run it; then give it Config/production.json profiles for every listed effort and speed " +
            "tier, and add it to ListedModelCoverageFixture's recorded list"
    }
    static func twice(_ slug: String) -> String {
        "listed Codex model \(slug) is classified twice: it is in ModelTiers.table and in ModelTiers.knownUntiered"
    }
    static func looseNamedOnly(_ slug: String) -> String {
        "named-only model \(slug) must also be in ModelTiers.knownUntiered and ModelTiers.heldFromFamilyWords"
    }
    static func badDefault(_ slug: String, _ effort: String) -> String {
        "recorded list: the default effort \(effort) of \(slug) is not among its listed efforts"
    }
    static func noProfile(_ slug: String, _ effort: String) -> String {
        "listed Codex model \(slug) shows effort \(effort) but Config/production.json has no Standard profile for it: add " +
            "the profile, or an allow-list entry with its reason"
    }
    static func unknownTier(_ slug: String, _ tier: String) -> String {
        "listed Codex model \(slug) shows speed tier \(tier), which ServiceTiers does not know: mirror it from " +
            "scripts/routing-law-policy.json, or add an allow-list entry with its reason"
    }
    static func noTierProfile(_ slug: String, _ tier: String, _ effort: String) -> String {
        "listed Codex model \(slug) shows speed tier \(tier) but Config/production.json has no \(tier) profile at effort " +
            "\(effort): add the profile, or an allow-list entry with its reason"
    }
    static func hiddenProfiled(_ slug: String) -> String {
        "hidden Codex model \(slug) has a profile or a speed multiplier: OS-1 never lists hidden models, so remove it"
    }
    static func what(_ entry: R8Allowance) -> String {
        entry.effort.map { "effort " + $0 } ?? ("tier " + (entry.tier ?? "none"))
    }
    static func stale(_ entry: R8Allowance) -> String {
        "allow-list entry \(entry.slug) \(what(entry)) is not used by the recorded list: remove it"
    }
    static func supportedEffort(_ entry: R8Allowance) -> String {
        "allow-list entry \(entry.slug) \(what(entry)) names an effort OS-1 supports: give it a profile instead"
    }
    static func pricedTier(_ entry: R8Allowance) -> String {
        "allow-list entry \(entry.slug) \(what(entry)) is no advertised-unpriced tier of ServiceTiers: give it profiles instead"
    }
}

/// The coverage problems of `list` against the execution profiles (`Config/production.json` "execution_profiles"),
/// ModelTiers, ServiceTiers and `allowances`, in list order (per model: classification, default, efforts, tiers), then
/// the hidden models, then the allow-list. Empty when everything is covered.
fileprivate func r8CoverageProblems(_ list: [R8ListedCodexModel], profiles: [String: [String: Any]],
                                    allowances: [R8Allowance]) -> [String] {
    var problems: [String] = []
    var used = Set<Int>()
    let codex = profiles.values.filter { $0["provider"] as? String == "codex" }
    func profiled(_ slug: String, _ effort: String, _ tier: String?) -> Bool {
        codex.contains { $0["model"] as? String == slug && $0["effort"] as? String == effort && $0["service_tier"] as? String == tier }
    }
    func allowance(_ slug: String, effort: String?, tier: String?) -> Int? {
        allowances.firstIndex { $0.slug == slug && $0.effort == effort && $0.tier == tier }
    }
    for model in list where model.listed {
        let slug = model.slug
        if ModelTiers.classification(of: slug) == .unclassified { problems.append(R8Sentence.unknown(slug)) }
        if ModelTiers.table[slug] != nil && ModelTiers.knownUntiered.contains(slug) { problems.append(R8Sentence.twice(slug)) }
        if ModelTiers.namedOnlyGate.contains(slug) &&
            !(ModelTiers.knownUntiered.contains(slug) && ModelTiers.heldFromFamilyWords.contains(slug)) {
            problems.append(R8Sentence.looseNamedOnly(slug))
        }
        if let effort = model.defaultEffort, !model.efforts.contains(effort) { problems.append(R8Sentence.badDefault(slug, effort)) }
        for effort in model.efforts {
            if let index = allowance(slug, effort: effort, tier: nil) { used.insert(index); continue }
            if !profiled(slug, effort, nil) { problems.append(R8Sentence.noProfile(slug, effort)) }
        }
        for tier in model.serviceTiers {
            if let index = allowance(slug, effort: nil, tier: tier) { used.insert(index); continue }
            guard ServiceTiers.tiers[tier] != nil else { problems.append(R8Sentence.unknownTier(slug, tier)); continue }
            for effort in model.efforts where profiled(slug, effort, nil) && !profiled(slug, effort, tier) {
                problems.append(R8Sentence.noTierProfile(slug, tier, effort))
            }
        }
    }
    for model in list where !model.listed {
        let priced = ServiceTiers.tiers.values.contains { $0.multiplier[model.slug] != nil }
        if priced || codex.contains(where: { $0["model"] as? String == model.slug }) {
            problems.append(R8Sentence.hiddenProfiled(model.slug))
        }
    }
    for (index, entry) in allowances.enumerated() {
        if !used.contains(index) { problems.append(R8Sentence.stale(entry)) }
        if let effort = entry.effort, RCCRuntimeContract.Effort(rawValue: effort) != nil {
            problems.append(R8Sentence.supportedEffort(entry))
        }
        if let tier = entry.tier, ServiceTiers.tiers[tier]?.advertisedUnpriced.contains(entry.slug) != true {
            problems.append(R8Sentence.pricedTier(entry))
        }
    }
    return problems
}

/// How OS-1 classifies a listed model (one label each).
fileprivate func r8Class(_ slug: String) -> String {
    if ModelTiers.namedOnlyGate.contains(slug) { return "named-only" }
    switch ModelTiers.classification(of: slug) {
    case .tiered(let tier): return "tiered " + tier.rawValue
    case .knownUntiered: return ModelTiers.heldFromFamilyWords.contains(slug) ? "known untiered, held" : "known untiered"
    case .unclassified: return "unknown"
    }
}

func runListedModelCoverageFixtures() throws {
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "ListedModelCoverage", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let table = config["execution_profiles"] as! [String: [String: Any]]
    let upToUltra = ["low", "medium", "high", "xhigh", "max", "ultra"]
    let upToMax = ["low", "medium", "high", "xhigh", "max"]
    // The recorded Codex list (2026-12-12), in list order.
    let recorded: [R8ListedCodexModel] = [
        .init(slug: "gpt-6.3-astra", listed: true, priority: 1, efforts: upToUltra + ["persistent"], defaultEffort: "medium", serviceTiers: ["priority"]),
        .init(slug: "gpt-6.2-sol", listed: true, priority: 2, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),
        .init(slug: "gpt-6.2-astra", listed: true, priority: 3, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),
        .init(slug: "gpt-reserve", listed: false, priority: 4, efforts: [], defaultEffort: nil, serviceTiers: []),
        .init(slug: "gpt-6.1-terra", listed: true, priority: 5, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority"]),
        .init(slug: "gpt-6.1-sol", listed: true, priority: 6, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),
        .init(slug: "gpt-6-astra", listed: true, priority: 7, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority", "ultrafast"]),
        .init(slug: "gpt-6-sol", listed: true, priority: 8, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority"]),
        .init(slug: "gpt-6-luna", listed: true, priority: 9, efforts: upToMax, defaultEffort: "medium", serviceTiers: ["priority"]),
        .init(slug: "gpt-5.6-sol", listed: true, priority: 10, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority"]),
        .init(slug: "gpt-5.6-terra", listed: true, priority: 11, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority"]),
        .init(slug: "gpt-5.6-luna", listed: true, priority: 12, efforts: upToMax, defaultEffort: "medium", serviceTiers: ["priority"]),
        .init(slug: "gpt-daybreak-blue-latest", listed: true, priority: 13, efforts: upToUltra, defaultEffort: "low", serviceTiers: []),
        .init(slug: "codex-auto-review", listed: false, priority: 14, efforts: [], defaultEffort: nil, serviceTiers: []),
    ]
    // The allow-list: each gap with its reason.
    let allowances: [R8Allowance] = [
        .init(slug: "gpt-6.3-astra", effort: "persistent", tier: nil,
              reason: "8R-L6: persistent is a mode, not an effort value; OS-1 sends low..ultra only (main.swift isSupportedEffort)"),
        .init(slug: "gpt-5.6-sol", effort: nil, tier: "priority",
              reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),
        .init(slug: "gpt-5.6-terra", effort: nil, tier: "priority",
              reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),
        .init(slug: "gpt-5.6-luna", effort: nil, tier: "priority",
              reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),
    ]
    // 1. The recording: 14 rows in priority order, 12 listed, the 2 hidden ones as the report names them.
    let listedSlugs = recorded.filter(\.listed).map(\.slug)
    try check(recorded.count == 14 && Set(recorded.map(\.slug)).count == 14 && listedSlugs.count == 12 &&
              recorded.map(\.priority) == Array(1...14) &&
              recorded.filter { !$0.listed }.map(\.slug) == ["gpt-reserve", "codex-auto-review"] &&
              allowances.allSatisfy { !$0.reason.isEmpty && ($0.effort == nil) != ($0.tier == nil) },
              "8t R8: the recorded Codex list holds 14 rows in priority order (12 listed, gpt-reserve and codex-auto-review " +
              "hidden), and every allow-list entry names one effort or one tier and its reason")
    // 2. Each listed model's class, as of release 8t.
    let classes = Dictionary(uniqueKeysWithValues: listedSlugs.map { ($0, r8Class($0)) })
    let expectedClasses: [String: String] = [
        "gpt-6.3-astra": "named-only", "gpt-6.2-sol": "known untiered, held", "gpt-6.2-astra": "known untiered, held",
        "gpt-6.1-terra": "known untiered", "gpt-6.1-sol": "tiered workhorse", "gpt-6-astra": "tiered frontier",
        "gpt-6-sol": "tiered workhorse", "gpt-6-luna": "tiered fast", "gpt-5.6-sol": "tiered workhorse",
        "gpt-5.6-terra": "known untiered", "gpt-5.6-luna": "tiered fast", "gpt-daybreak-blue-latest": "known untiered"]
    try check(classes == expectedClasses, "8t R8: each listed model is classified as recorded for 8t: \(classes.sorted { $0.key < $1.key })")
    // 3. The coverage check on the recorded list: no problem.
    let problems = r8CoverageProblems(recorded, profiles: table, allowances: allowances)
    try check(problems.isEmpty, "8t R8: every listed Codex model is classified and every listed effort and speed tier has a " +
              "profile or an allow-list entry:\n" + problems.joined(separator: "\n"))
    // The checker itself (rows 4-12): each kind of gap gives exactly its sentence.
    // 4. A listed model OS-1 does not know (an invented id).
    let unknown = R8ListedCodexModel(slug: "gpt-9-nova", listed: true, priority: 15, efforts: ["low"], defaultEffort: "low",
                                     serviceTiers: [])
    let unknownProblems = r8CoverageProblems(recorded + [unknown], profiles: table, allowances: allowances)
    try check(unknownProblems == [R8Sentence.unknown("gpt-9-nova"), R8Sentence.noProfile("gpt-9-nova", "low")],
              "8t R8: a listed model OS-1 does not know fails with the sentence that says what to add: \(unknownProblems)")
    // 5. A missing speed-tier profile (gpt-6.2-sol Ultrafast at low).
    var cut = table
    let hadUltrafastLow = cut.removeValue(forKey: "cx_62sol_low_ultrafast") != nil
    let cutProblems = r8CoverageProblems(recorded, profiles: cut, allowances: allowances)
    try check(hadUltrafastLow && cutProblems == [R8Sentence.noTierProfile("gpt-6.2-sol", "ultrafast", "low")],
              "8t R8: a listed speed tier without its profile at an effort fails: \(cutProblems)")
    // 6. A known model shows an effort with no profile.
    let newEffort = recorded.map { model in
        model.slug == "gpt-6-astra" ? R8ListedCodexModel(slug: model.slug, listed: true, priority: model.priority,
                                                         efforts: model.efforts + ["ultracode"], defaultEffort: model.defaultEffort,
                                                         serviceTiers: model.serviceTiers) : model
    }
    let newEffortProblems = r8CoverageProblems(newEffort, profiles: table, allowances: allowances)
    try check(newEffortProblems == [R8Sentence.noProfile("gpt-6-astra", "ultracode")],
              "8t R8: a listed effort without a Standard profile fails: \(newEffortProblems)")
    // 7. A known model shows a speed tier it has no profile of (Ultrafast on gpt-6-sol): one sentence per effort.
    let newTier = recorded.map { model in
        model.slug == "gpt-6-sol" ? R8ListedCodexModel(slug: model.slug, listed: true, priority: model.priority, efforts: model.efforts,
                                                       defaultEffort: model.defaultEffort, serviceTiers: ["priority", "ultrafast"]) : model
    }
    let newTierProblems = r8CoverageProblems(newTier, profiles: table, allowances: allowances)
    try check(newTierProblems == upToUltra.map { R8Sentence.noTierProfile("gpt-6-sol", "ultrafast", $0) },
              "8t R8: a newly listed speed tier without profiles fails at every effort: \(newTierProblems)")
    // 8. A hidden model with a profile.
    var hidden = table
    hidden["r8_reserve_low"] = ["provider": "codex", "model": "gpt-reserve", "effort": "low"]
    let hiddenProblems = r8CoverageProblems(recorded, profiles: hidden, allowances: allowances)
    try check(hiddenProblems == [R8Sentence.hiddenProfiled("gpt-reserve")], "8t R8: a hidden model with a profile fails: \(hiddenProblems)")
    // 9. Without its allow-list entry, gpt-6.3-astra's persistent fails.
    let withoutPersistent = Array(allowances.dropFirst())
    let persistentProblems = r8CoverageProblems(recorded, profiles: table, allowances: withoutPersistent)
    try check(allowances[0].effort == "persistent" && persistentProblems == [R8Sentence.noProfile("gpt-6.3-astra", "persistent")],
              "8t R8: the persistent gap of gpt-6.3-astra is covered only by its allow-list entry: \(persistentProblems)")
    // 10. An allow-list entry the list does not use.
    let staleEntry = R8Allowance(slug: "gpt-6-astra", effort: "persistent", tier: nil, reason: "fixture")
    let staleProblems = r8CoverageProblems(recorded, profiles: table, allowances: allowances + [staleEntry])
    try check(staleProblems == [R8Sentence.stale(staleEntry)], "8t R8: an unused allow-list entry fails: \(staleProblems)")
    // 11. An allow-list entry whose reason does not hold (a priced tier).
    let pricedEntry = R8Allowance(slug: "gpt-6-astra", effort: nil, tier: "priority", reason: "fixture")
    let pricedProblems = r8CoverageProblems(recorded, profiles: table, allowances: allowances + [pricedEntry])
    try check(pricedProblems == [R8Sentence.pricedTier(pricedEntry)],
              "8t R8: an allow-list entry for a priced tier fails: \(pricedProblems)")
    // 12. An allow-list entry for an effort OS-1 supports.
    let supportedEntry = R8Allowance(slug: "gpt-6-astra", effort: "high", tier: nil, reason: "fixture")
    let supportedProblems = r8CoverageProblems(recorded, profiles: table, allowances: allowances + [supportedEntry])
    try check(supportedProblems == [R8Sentence.supportedEffort(supportedEntry)],
              "8t R8: an allow-list entry for a supported effort fails: \(supportedProblems)")
    // A fact, never a failure: profiled Codex models the list does not show.
    let profiledCodex = Set(table.values.filter { $0["provider"] as? String == "codex" }.compactMap { $0["model"] as? String })
    let unlisted = profiledCodex.subtracting(listedSlugs).sorted()
    print("Listed model coverage (8t R8): profiled Codex models the recorded list does not show: " +
          (unlisted.isEmpty ? "none" : unlisted.joined(separator: ", ")))
    print("Listed model coverage (8t R8, recorded Codex list of 2026-12-12): \(checks) checks OK")
}
