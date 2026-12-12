import Foundation
import OS1Context

/// Release 7a phase 2, T-B1 (DESIGN-7A §8.1, PLAN-7A-P2 step 2 item 4, LEAD S7-L27/S7-L28):
/// a request that names no speed builds the same catalog, byte for byte, as the 340ebf60 builder
/// built from the 146 Standard profiles of Config/production.json.
///
/// Modes (`--stage7a-tb1-only`):
/// - `OS1_7A_TB1_DUMP=<file.swift>`: run on the base builder; writes the golden table (one SHA-256 of
///   `catalogData` per case, or the thrown error) built from the 146 Standard profiles, and prints how many
///   cases differ when the 65 tier profiles are passed as plain profiles ("fails before" evidence).
/// - otherwise: every case built with all 211 profiles must equal the golden table and the 146-profile build.
/// These counts are release 7a's set: later releases' models (gpt-6.3-astra, release 8r) are filtered out of
/// these two columns.
/// Release 8r (lead decision 8R-L13), the with-6.3 columns: the same 210 cases built with gpt-6.3-astra PRESENT
/// (first in the native Codex inventory, efforts low..ultra, its 6 Standard profiles in the Standard set and all 12
/// in the full set) must also equal the golden byte for byte. None of the 35 requests names gpt-6.3-astra, so this
/// proves at the builder that the named-only gate (`RCCNativeCatalogBuilder.namedOnlyGated`) makes an un-named
/// request's catalog exactly the one built without the model: its offered rows cannot change Auto, a family word,
/// a provider word, an effort word or another exact model. It is the release's main neutrality proof at the builder.
/// Every input is a fixture value: no provider, account, gateway or live state is read.
func runStage7aCatalogIdentityFixtures() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let table = (config["execution_profiles"] as! [String: [String: Any]]).sorted { $0.key < $1.key }
    func profiles(includingTiers: Bool, with63: Bool = false) -> [B.Profile] {
        table.compactMap { key, value -> B.Profile? in
            guard let provider = value["provider"] as? String, ["codex", "claude", "local"].contains(provider) else { return nil }
            // Release 8r (2026-12-11): a model added after 7a is outside T-B1's first two columns (the golden was
            // dumped from the 340ebf60 base builder on 7a's profile set); the with-6.3 columns keep its profiles.
            if value["model"] as? String == "gpt-6.3-astra" && !with63 { return nil }
            let tier = value["service_tier"] as? String
            if tier != nil && !includingTiers { return nil }
            return stage7aProfile(action: key, provider: provider, model: value["model"] as! String,
                                  effort: value["effort"] as! String, serviceTier: tier)
        }
    }
    let standard = profiles(includingTiers: false), all = profiles(includingTiers: true)
    guard all.count - standard.count == 65 else {
        throw NSError(domain: "Stage7aCatalogIdentity", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "profile census: standard \(standard.count), all \(all.count)"])
    }
    // Release 8r: the same sets with gpt-6.3-astra's 12 profiles (6 Standard, 6 Fast) present.
    let standard63 = profiles(includingTiers: false, with63: true), all63 = profiles(includingTiers: true, with63: true)
    guard standard63.count == standard.count + 6, all63.count - standard63.count == 71 else {
        throw NSError(domain: "Stage7aCatalogIdentity", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: "with-6.3 census: standard \(standard63.count), all \(all63.count)"])
    }

    // Native inventories derived from the Standard profiles (one row per model, profiled efforts, fixed order).
    let order = ["gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna",
                 "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-daybreak-blue-latest"]
    let codexModelIDs = Array(Set(standard.filter { $0.provider == "codex" }.map(\.model)))
        .sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
    let effortOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
    func efforts(_ provider: String, _ model: String) -> [String] {
        Array(Set(standard.filter { $0.provider == provider && $0.model == model }.map(\.effort)))
            .sorted { (effortOrder.firstIndex(of: $0) ?? 99, $0) < (effortOrder.firstIndex(of: $1) ?? 99, $1) }
    }
    let codexModels = codexModelIDs.enumerated().map { B.CodexModel(slug: $1, supportedEfforts: efforts("codex", $1), priority: $0) }
    // Release 8r: the native Codex list as the owner's account shows it, gpt-6.3-astra first (the other priorities
    // do not move; priority never reaches the catalog bytes).
    let efforts63 = Array(Set(standard63.filter { $0.model == "gpt-6.3-astra" }.map(\.effort)))
        .sorted { (effortOrder.firstIndex(of: $0) ?? 99, $0) < (effortOrder.firstIndex(of: $1) ?? 99, $1) }
    guard efforts63 == ["low", "medium", "high", "xhigh", "max", "ultra"] else {
        throw NSError(domain: "Stage7aCatalogIdentity", code: 4,
                      userInfo: [NSLocalizedDescriptionKey: "gpt-6.3-astra efforts \(efforts63)"])
    }
    let codexModels63 = [B.CodexModel(slug: "gpt-6.3-astra", supportedEfforts: efforts63, priority: -1)] + codexModels
    let claudeModelIDs = Array(Set(standard.filter { $0.provider == "claude" }.map(\.model))).sorted()
    let claudeModels = claudeModelIDs.map { B.ClaudeModel(model: $0, supportedEfforts: efforts("claude", $0)) }

    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func quota(_ account: String, used: Double, source: BackendHealth.QuotaSnapshot.Source) -> BackendHealth.QuotaSnapshot {
        .init(accountID: account, observedAt: now.addingTimeInterval(-5), source: source,
              windows: [.init(bucket: "primary", usedPercent: used, resetsAt: now.addingTimeInterval(48 * 3600))])
    }
    // The base's table identity, held fixed so that T-B1 compares builders, not table pins.
    let baseTableSHA = "6164cf2f17aa85ff3ff3fb62c3d64725e7850d5fca7dc3f20b46c25d776da410"
    struct Config { var name: String; var v2: Bool; var law: String?; var scope: C.Scope?; var readOnly: Bool; var chat: Bool }
    let configs = [Config(name: "v1", v2: false, law: nil, scope: nil, readOnly: false, chat: true),
                   Config(name: "v2", v2: true, law: nil, scope: nil, readOnly: false, chat: true),
                   Config(name: "v2-ro", v2: true, law: nil, scope: .readOnly, readOnly: true, chat: false),
                   Config(name: "law-light", v2: true, law: "light", scope: nil, readOnly: false, chat: true),
                   Config(name: "law-std-ro", v2: true, law: "standard", scope: .readOnly, readOnly: true, chat: false),
                   Config(name: "v1-law-std", v2: false, law: "standard", scope: nil, readOnly: false, chat: false)]
    // Requests that name no speed (S7-L1: no tier lexeme, or a look-alike the speed reader must leave alone).
    let requests = [
        "Explain the login function", "Fix the login bug in Sources/App.swift", "1+1은?", "이 함수 설명해줘",
        "아스트라로 돌려", "솔 써줘", "use gpt-6.2-astra", "gpt-6-astra high로 해줘", "코덱스로 이거 고쳐줘",
        "클로드로 요약해줘", "opus max로 리뷰해줘", "테라로 돌려", "xhigh로 분석해줘", "max effort please",
        "gpt-6.1-sol ultra로 돌려", "read README.md and summarize it", "Write a test for Parser.swift",
        "남은 한도 알려줘", "What's my remaining quota?", "데이브레이크로 돌려", "gpt-5.6-sol로 해줘", "haiku로 짧게 답해줘",
        "sonnet medium으로 설명해줘", "Explain recursion in one paragraph", "Refactor main.swift into modules",
        "아스트라 xhigh로 다시 해줘", "패스트푸드 추천해줘", "fast food recommendations near me", "울트라로 돌려",
        "Ultra effort로 아스트라", "quick question: what is 2+2?", "빨리 답해줘 1+1", "코덱스로 테스트",
        "gpt-6.2-sol로 Sources/App.swift 고쳐줘", "Use Codex with gpt-6-luna low to explain this",
    ]
    func input(_ request: String, _ config: Config, _ profiles: [B.Profile], with63: Bool = false) -> B.Input {
        var value = B.Input(taskID: "task-7a-tb1", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: "auto", requireReadOnly: config.readOnly, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: config.chat,
            profiles: profiles)
        let codexModels = with63 ? codexModels63 : codexModels
        value.codexModels = codexModels; value.claudeModels = claudeModels
        value.codexNativeIDs = codexModels.map(\.slug); value.claudeNativeIDs = claudeModelIDs
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
        value.codexQuota = quota("acct-codex", used: 40, source: .codexNative)
        value.claudeQuota = quota("acct-claude", used: 20, source: .codexNative)
        value.ownerScope = config.scope
        if config.v2 { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
        if let law = config.law {
            value.capabilityTable = ModelCapabilityTable.compiled
            value.priceTable = ModelPriceTable.compiled
            value.priceTableSHA256 = ModelPriceTable.compiledSHA256
            value.routingLaw = C.RoutingLaw(tableSHA256: baseTableSHA, reader: "local_llm:qwen3.5:9b",
                reading: .init(taskType: "explain", difficulty: law, needsTools: "none", domain: "general"))
        }
        return value
    }
    func outcome(_ value: B.Input) -> String {
        do {
            let output = try B.build(value)
            return C.digest(try B.catalogData(output, taskID: value.taskID, requestSHA256: value.requestSHA256))
        } catch {
            return "error:" + C.digest(Data(String(describing: error).utf8))
        }
    }
    var cases: [(String, B.Input, B.Input)] = []
    for config in configs { for (index, request) in requests.enumerated() {
        cases.append(("\(config.name)#\(index)", input(request, config, standard), input(request, config, all)))
    } }

    if let path = ProcessInfo.processInfo.environment["OS1_7A_TB1_DUMP"] {
        var lines: [String] = [], differs = 0, errors = 0
        for (id, base, full) in cases {
            let golden = outcome(base)
            if golden.hasPrefix("error:") { errors += 1 }
            if outcome(full) != golden { differs += 1 }
            lines.append("    \"\(id)\": \"\(golden)\",")
        }
        let source = "// Generated by --stage7a-tb1-only with OS1_7A_TB1_DUMP on the base builder (340ebf60 builder,\n" +
            "// branch head 6be02fbf). One entry per T-B1 case: SHA-256 of catalogData, or error:<sha of the error>.\n" +
            "// Do not edit by hand: T-B1 is a byte-identity check against this table.\n" +
            "let stage7aTB1Golden: [String: String] = [\n" + lines.joined(separator: "\n") + "\n]\n"
        try Data(source.utf8).write(to: URL(fileURLWithPath: path))
        print("stage7a T-B1 dump: \(cases.count) cases (\(errors) thrown), standard \(standard.count), all \(all.count); " +
              "with the 65 tier profiles passed as plain profiles \(differs) cases differ")
        return
    }
    try stage7aCheckTB1(cases.map { ($0.0, outcome($0.1), outcome($0.2)) })
    // Release 8r: the with-6.3 columns.
    var cases63: [(String, String, String)] = []
    for config in configs { for (index, request) in requests.enumerated() {
        cases63.append(("\(config.name)#\(index)", outcome(input(request, config, standard63, with63: true)),
                        outcome(input(request, config, all63, with63: true))))
    } }
    try stage7aCheckTB1With63(cases63)
}
