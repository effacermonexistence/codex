import Foundation
import OS1Context

/// Release 7a phase 2, slice C (PLAN-7A-P2 step 5 items 4-6): T-B2 (tier rows, digest line, ids, catalog key, cost x m,
/// no Claude/chat/local row, `default` rows = Standard ids + key), T-B3 (T1-T10 from the builder, ko/en), every tier
/// catalog through `stage8aHostCheck` (the host's strict shape lists: the rule that bit twice).
func runStage7aSliceCFixtures() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    var checks = 0, failures: [String] = []
    // Every failing check is collected (one lane run shows them all); the run throws at its end.
    func check(_ pass: Bool, _ label: @autoclosure () -> String) throws {
        if pass { checks += 1 } else { failures.append(label()) }
    }
    // stderr: unbuffered, so the list survives the top-level fatal error of a failing run.
    defer { if !failures.isEmpty { FileHandle.standardError.write(Data(("\(failures.count) FAILED:\n" + failures.joined(separator: "\n") + "\n").utf8)) } }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let config = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Config/production.json"))) as! [String: Any]
    let profiles = (config["execution_profiles"] as! [String: [String: Any]]).sorted { $0.key < $1.key }.compactMap { key, value -> B.Profile? in
        guard let provider = value["provider"] as? String else { return nil }
        return .init(action: key, provider: provider, model: value["model"] as! String, effort: value["effort"] as! String,
                     serviceTier: value["service_tier"] as? String)
    }
    let ids = Set(profiles.map(\.model))
    let effortOrder = ["none", "low", "medium", "high", "xhigh", "max", "ultra"]
    func efforts(_ provider: String, _ model: String) -> [String] {
        Array(Set(profiles.filter { $0.provider == provider && $0.model == model && $0.serviceTier == nil }.map(\.effort)))
            .sorted { (effortOrder.firstIndex(of: $0) ?? 99) < (effortOrder.firstIndex(of: $1) ?? 99) }
    }
    let codexIDs = Array(Set(profiles.filter { $0.provider == "codex" }.map(\.model))).sorted()
    let claudeIDs = Array(Set(profiles.filter { $0.provider == "claude" }.map(\.model))).sorted()
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func input(_ text: String, plan: String? = "codex:promax", preference: String = "auto", v2: Bool = true,
               advertised: [String: [String]]? = nil, planMismatch: Bool = false) -> B.Input {
        var value = B.Input(taskID: "task-7a-c", requestSHA256: C.digest(Data(text.utf8)), request: text, providerPreference: preference,
            requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
            now: now, showCodex: true, chatLaneEligible: false, profiles: profiles)
        value.codexModels = codexIDs.enumerated().map { .init(slug: $1, supportedEfforts: efforts("codex", $1), priority: $0) }
        value.claudeModels = claudeIDs.map { .init(model: $0, supportedEfforts: efforts("claude", $0)) }
        value.codexNativeIDs = codexIDs; value.claudeNativeIDs = claudeIDs
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
        var codexQuota = BackendHealth.QuotaSnapshot(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
            windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600))])
        codexQuota.plan = plan.map { ProviderPlan(key: $0, source: "fixture", mismatch: planMismatch ? "fixture mismatch" : nil) }
        value.codexQuota = codexQuota
        value.claudeQuota = .init(accountID: "acct-claude", observedAt: now.addingTimeInterval(-5), source: .codexNative,
            windows: [.init(bucket: "primary", usedPercent: 20, resetsAt: now.addingTimeInterval(4 * 3600))])
        value.ownerScope = .readOnly
        value.codexServiceTiers = advertised
        if v2 { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
        // As the host does (main.swift): one speed reading with the profiles' model ids.
        let speed = ServiceTierIntent.read(text, knownModelIDs: ids)
        value.intentText = speed.intentText == text ? nil : speed.intentText
        value.serviceTierReading = speed.tier; value.serviceTierRefusal = speed.refusal?.rawValue
        return value
    }
    func catalog(_ value: B.Input) throws -> (B.Output, [String: Any], Data) {
        let output = try B.build(value)
        let data = try B.catalogData(output, taskID: value.taskID, requestSHA256: value.requestSHA256)
        return (output, try JSONSerialization.jsonObject(with: data) as! [String: Any], data)
    }
    func failure(_ value: B.Input) -> B.Failure? {
        do { _ = try B.build(value); return nil } catch let error as B.Failure { return error } catch { return nil }
    }
    // T-B2: Fast and Ultrafast catalogs.
    for (text, tier, standardText) in [("아스트라 패스트로 1+1 계산해줘", "priority", "아스트라로 1+1 계산해줘"), ("패스트 모드로 1+1 계산해줘", "priority", "1+1 계산해줘"),
                                       ("울트라패스트로 1+1 계산해줘", "ultrafast", "1+1 계산해줘"), ("in fast mode, explain recursion", "priority", "explain recursion")] {
        let named = input(text)
        let built: (B.Output, [String: Any], Data)
        do { built = try catalog(named) } catch { try check(false, "T-B2 \(text): build threw \(error)"); continue }
        let (output, wire, data) = built
        let rows = output.candidates
        try check(!rows.isEmpty && wire["service_tier"] as? String == tier,
                  "T-B2 \(text): rows and catalog service_tier \(tier): rows \(rows.count), catalog \(wire["service_tier"] ?? "none"), " +
                  "reading \(named.serviceTierReading ?? "nil")/\(named.intentText ?? "nil"), exclusions \(output.exclusions.map { "\($0.provider):\($0.reason)" })")
        try check(rows.allSatisfy { $0["service_tier"] as? String == tier && $0["transport"] as? String == "codex_app_server" },
                  "T-B2 \(text): every row is a Codex \(tier) row (no Claude, chat or local row)")
        let multipliers = ServiceTiers.tiers[tier]!.multiplier
        try check(rows.allSatisfy { multipliers[$0["model"] as! String] != nil }, "T-B2 \(text): every row's model has the tier's multiplier")
        let standard: [[String: Any]]
        do { standard = try catalog(input(standardText)).0.candidates } catch {
            try check(false, "T-B2 \(text): the Standard comparison \"\(standardText)\" threw \(error)"); continue
        }
        let standardIDs = Set(standard.compactMap { $0["id"] as? String })
        try check(rows.allSatisfy { !standardIDs.contains($0["id"] as! String) }, "T-B2 \(text): tier ids are not the twins' ids")
        for row in rows {
            let model = row["model"] as! String, effort = row["effort"] as! String
            if let twin = standard.first(where: { $0["model"] as? String == model && $0["effort"] as? String == effort && $0["surface"] as? String == row["surface"] as? String }),
               let base = twin["estimated_cost_units"] as? Double, let cost = row["estimated_cost_units"] as? Double {
                try check(abs(cost - (base * multipliers[model]! * 1_000_000).rounded() / 1_000_000) < 1e-9, "T-B2 \(text): cost of \(model) = twin x m")
            }
            let tuple = [row["surface"] as! String, "codex", row["account_id"] as! String, model, effort, row["scope"] as! String,
                         String(repeating: "c", count: 64), "service_tier=" + tier].joined(separator: "\n")
            try check(row["configuration_sha256"] as? String == C.digest(Data(tuple.utf8)), "T-B2 \(text): the digest's last line is service_tier=\(tier)")
        }
        do { _ = try stage8aHostCheck(named, data); try check(true, "") }
        catch { try check(false, "T-B2 \(text): stage8aHostCheck refused the tier catalog: \(error)") }
    }
    // `default` (S7-L2): Standard rows, the same ids, the key on every Codex row and the catalog.
    let standardNamed: (B.Output, [String: Any], Data)
    do { standardNamed = try catalog(input("speed: standard, 1+1 계산해줘")) } catch {
        try check(false, "T-B2 default: build threw \(error)"); throw NSError(domain: "Stage7aSliceC", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(error)"])
    }
    let plain: (B.Output, [String: Any], Data)
    do { plain = try catalog(input("1+1 계산해줘")) } catch {
        try check(false, "T-B2 default: the un-named comparison threw \(error)"); throw NSError(domain: "Stage7aSliceC", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(error)"])
    }
    try check(standardNamed.1["service_tier"] as? String == "default" &&
              // Q-C2: a named Standard is Codex-only: every row is a Codex row carrying `default`.
              standardNamed.0.candidates.allSatisfy { $0["service_tier"] as? String == "default" && $0["transport"] as? String == "codex_app_server" } &&
              Set(standardNamed.0.candidates.compactMap { $0["id"] as? String }).isSubset(of: Set(plain.0.candidates.compactMap { $0["id"] as? String })),
              "T-B2 default: Standard ids with service_tier default")
    do { _ = try stage8aHostCheck(input("speed: standard, 1+1 계산해줘"), standardNamed.2) }
    catch { try check(false, "T-B2 default: stage8aHostCheck refused: \(error)") }
    // T-B3: refusals, Korean and English.
    func unavailable(_ value: B.Input) -> String? {
        if case .serviceTierUnavailable(let m)? = failure(value) { return m }
        failures.append("  (diag) \(value.request): \(failure(value).map { "\($0)" } ?? "built")"); return nil
    }
    func unresolved(_ value: B.Input) -> String? {
        if case .serviceTierUnresolved(let m)? = failure(value) { return m }
        failures.append("  (diag) \(value.request): \(failure(value).map { "\($0)" } ?? "built")"); return nil
    }
    try check(unresolved(input("가능하면 패스트 모드로 1+1 계산해줘"))?.contains("가능하면") == true, "T-B3 T1 ko")
    try check(unresolved(input("if available use fast mode and compute 1+1"))?.contains("if available") == true, "T-B3 T1 en")
    try check(unresolved(input("패스트 모드 켜줘"))?.contains("켜 두는 설정") == true, "T-B3 T5 ko (S7-L5 wording)")
    try check(unavailable(input("루나 울트라패스트로 1+1 계산해줘"))?.contains("Ultrafast가 없어서") == true, "T-B3 T6 ko: luna has no Ultrafast")
    try check(unavailable(input("use gpt-6.1-terra ultrafast to compute 1+1"))?.contains("has no Ultrafast") == true, "T-B3 T6 en")
    try check(unavailable(input("울트라패스트로 1+1 계산해줘", plan: "codex:plus"))?.contains("요금제") == true, "T-B3 T7: the plan gate (plus)")
    // Release 7b (brief task 1): a plan that could not be read is said as such (7a said "요금제(확인 안 됨)").
    try check(unavailable(input("울트라패스트로 1+1 계산해줘", plan: nil))?.contains("요금제를 읽지 못해서") == true, "T-B3 T7: the plan could not be read")
    try check(unavailable(input("울트라패스트로 1+1 계산해줘", plan: "codex:promax", planMismatch: true))?.contains("요금제를 읽지 못해서") == true,
              "T-B3 T7: a plan read with a mismatch is not trusted")
    try check(unavailable(input("use ultrafast to compute 1+1", plan: nil))?.contains("could not be read") == true, "T-B3 T7 en: the plan could not be read")
    // Release 7b (brief task 1, live U1): before any probe there is no plan and no advertised tier, so the probe set
    // must not apply those gates (7a skipped every Ultrafast row there, never probed Codex and refused with T7).
    do {
        let u1 = "gpt-6-astra ultrafast로 돌려. 리즈닝 low. 안녕이라고만 답해줘."
        var before = input(u1); before.codexQuota = nil; before.codexServiceTiers = nil; before.codexModels = []
        try check(B.providersToProbe(before).contains("codex"), "7b task 1: an Ultrafast request probes Codex before the plan is known")
        try check(B.providersToProbe(input("이 함수 설명해줘")) == B.providersToProbe({ var v = input("이 함수 설명해줘"); v.codexQuota = nil; return v }()),
                  "7b task 1: an un-named request's probe set does not depend on the plan")
        let built = try catalog(input(u1, advertised: ["gpt-6-astra": ["priority", "ultrafast"]]))
        try check(!built.0.candidates.isEmpty && built.0.candidates.allSatisfy { $0["service_tier"] as? String == "ultrafast" &&
                  $0["model"] as? String == "gpt-6-astra" }, "7b task 1: with the owner's plan (promax) live U1 builds gpt-6-astra Ultrafast rows")
    } catch { try check(false, "7b task 1: U1 build threw \(error)") }
    // Release 7b (brief task 2): the refusal bytes of T6/T7/T9, as the host prints them, equal the golden file that the
    // Core test feeds to rcc-runtime.mjs; the snapshot Core makes of them is accepted by the host and shown as a final
    // refusal (never "held · catalog_failed").
    do {
        let golden = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("scripts/fixtures/stage7b-service-tier-refusals.json"))) as! [String: Any]
        let shape = golden["snapshot"] as! [String: Any]
        for row in golden["refusals"] as! [[String: Any]] {
            let label = row["label"] as! String, message = row["message"] as! String
            let produced = unavailable(input(row["request"] as! String, plan: row["plan"] as? String))
            try check(produced == message, "7b \(label): the builder's sentence \(produced ?? "nil")")
            let bytes = try B.serviceTierRefusalData(message: produced ?? "")
            try check(String(decoding: bytes, as: UTF8.self) == row["bytes"] as! String, "7b \(label): the host's refusal bytes \(String(decoding: bytes, as: UTF8.self))")
            let snapshot = try C.decodeSnapshot(JSONSerialization.data(withJSONObject: [
                "schema": 1, "task_id": "task-7b", "request_sha256": String(repeating: "d", count: 64), "state": shape["state"]!, "revision": 3,
                "children": [Any](), "result": NSNull(), "error": shape["error"]!,
                "refusal": ["kind": "explicit_constraint_unavailable", "message": message]]))
            try check(C.holdHeadline(snapshot, language: "ko") == message, "7b \(label): the owner reads the sentence")
            try check(C.refusalReceiptNote(snapshot, language: "ko") == golden["receipt_note_ko"] as! String, "7b \(label): the final receipt note")
        }
        // Release 6b's refusal of the same kind keeps its hold (S6-L27); a failed snapshot whose error is not the kind is invalid.
        let held = try C.decodeSnapshot(JSONSerialization.data(withJSONObject: ["schema": 1, "task_id": "task-7b",
            "request_sha256": String(repeating: "d", count: 64), "state": "held", "revision": 3, "children": [Any](), "result": NSNull(),
            "error": "catalog_failed", "refusal": ["kind": "explicit_constraint_unavailable", "message": "x"]]))
        try check(C.refusalReceiptNote(held, language: "ko") == "모델 호출 없음 · 작업 보류됨", "7b: S6-L27's held refusal keeps its note")
        let wrong = try? C.decodeSnapshot(JSONSerialization.data(withJSONObject: ["schema": 1, "task_id": "task-7b",
            "request_sha256": String(repeating: "d", count: 64), "state": "failed", "revision": 3, "children": [Any](), "result": NSNull(),
            "error": "intent_unresolved", "refusal": ["kind": "explicit_constraint_unavailable", "message": "x"]]))
        try check(wrong == nil, "7b: a final refusal's error is its kind")
        // S7-L43: T11's advice ("speed: standard, …") selects Standard when sent.
        let t11 = try C.decodeSnapshot(JSONSerialization.data(withJSONObject: ["schema": 1, "task_id": "task-7b",
            "request_sha256": String(repeating: "d", count: 64), "state": "held", "revision": 3, "children": [Any](), "result": NSNull(),
            "error": C.serviceTierAllowanceHold]))
        for language in ["ko", "en"] {
            let text = C.holdHeadline(t11, language: language) ?? ""
            try check(text.contains("\"speed: standard, …\""), "S7-L43 T11 \(language) advises speed: standard")
        }
        try check(ServiceTierIntent.read("speed: standard, 이거 요약해줘", knownModelIDs: ids).tier == "default", "S7-L43 T11's advice selects Standard")
    } catch { try check(false, "7b task 2: \(error)") }
    try check(unavailable(input("아스트라 패스트로 1+1 계산해줘", advertised: ["gpt-6-astra": [], "gpt-6.2-astra": []]))?.contains("제공하지 않아서") == true,
              "T-B3 T8: not advertised")
    try check(unavailable(input("패스트 모드로 1+1 계산해줘", preference: "claude"))?.contains("Codex 모델에서만") == true, "T-B3 T9: the Claude tile")
    try check(unavailable(input("오퍼스 패스트로 1+1 계산해줘"))?.contains("Codex 모델에서만") == true, "T-B3 T9: a Claude model")
    try check(unavailable(input("gpt-5.6-sol fast로 1+1 계산해줘"))?.contains("배수를 공개하지") == true, "T-B3 T10: gpt-5.6-sol")
    try check(unavailable(input("speed: standard, 1+1 계산해줘", preference: "claude"))?.contains("Codex 모델에서만") == true, "T-B3 T9 (Q-C2): Standard on the Claude tile")
    try check(unavailable(input("speed: standard, 오퍼스로 1+1 계산해줘"))?.contains("Codex 모델에서만") == true, "T-B3 T9 (Q-C2): Standard with a Claude model")
    // S7-L17: a v2 hold (an unconfirmed name) wins over the speed refusal.
    if case .intentUnresolved? = failure(input("가능하면 패스트 모드로 gpt-9-foo로 1+1 계산해줘")) { try check(true, "S7-L17") }
    else { try check(false, "S7-L17: the v2 hold's sentence is shown alone") }
    // T-B4: R9's succession inside a tier catalog. With a pool reference delisted from model/list, a Fast catalog states
    // the same reference_succession as the Standard catalog of the same request, and its rows are still Fast rows.
    func delisted(_ value: B.Input) -> B.Input {
        var copy = value; copy.codexNativeIDs = (copy.codexNativeIDs ?? []).filter { $0 != "gpt-6-astra" && $0 != "gpt-6.1-sol" }; return copy
    }
    do {
        let fast = try catalog(delisted(input("패스트 모드로 이 함수 설명해줘")))
        let plainR9 = try catalog(delisted(input("이 함수 설명해줘")))
        let a = try JSONSerialization.data(withJSONObject: fast.1["reference_succession"] ?? NSNull(), options: [.sortedKeys, .fragmentsAllowed])
        let b = try JSONSerialization.data(withJSONObject: plainR9.1["reference_succession"] ?? NSNull(), options: [.sortedKeys, .fragmentsAllowed])
        try check(a == b, "T-B4: the tier catalog states the Standard catalog's reference_succession: \(String(decoding: a, as: UTF8.self)) vs \(String(decoding: b, as: UTF8.self))")
        try check(!fast.0.candidates.isEmpty && fast.0.candidates.allSatisfy { $0["service_tier"] as? String == "priority" },
                  "T-B4: the succession catalog's rows are Fast rows")
    } catch { try check(false, "T-B4: build threw \(error)") }
    guard failures.isEmpty else { throw NSError(domain: "Stage7aSliceC", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failures.count) checks failed"]) }
    print("Stage 7a slice C (T-B2, T-B3, host shape lists): \(checks) checks OK")
}
