import Foundation
import OS1Context

/// Release 9a (stage9a/DESIGN-9A.md, lead decisions 2026-12-01): the host's side of the owner scope. Under routing
/// policy law_9a (the default) the catalog's `routing_law` carries `owner_scope: "law"` only beside a v2 reading Core runs
/// the law inside (`RoutingIntentV2.lawOwnerScope`); every other catalog keeps release 8c's bytes. law_447's host is
/// release 8c's (its `catalogLaw` states no owner scope, and the builder's 9a edit only clears one), so "equal to
/// law_447's bytes" is "equal to a54e3b22's bytes". The real builder reads the real request text (`stage8bInput`: Codex
/// and Claude signed in), and one scoped catalog goes through the real Core (`stage8aBindRun`). With
/// OS1_FIXTURE_COLLECT_FAILURES=1 every failing check is listed. No provider, model or network call.
private typealias NB = RCCNativeCatalogBuilder
private typealias NC = RCCRuntimeContract

func runStage9aOwnerScopeFixtures() throws {
    var checks = 0, failed = 0
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage9aOwnerScopeFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [9a] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let receipt = LocalRequestClassifier.Receipt(model: "qwen3.5:9b",
        answer: .init(taskType: .chat, difficulty: .light, needsTools: .none, domain: .general), outcome: "adopted", latencyMS: 10)
    /// One input per text (one clock), varied per case: the policy's routing_law, the tile, the v2 stamp, an explicit route test.
    func variant(_ base: NB.Input, _ policy: RoutingLaw.Policy, preference: String = "auto", v2: Bool = true,
                 explicit: [String]? = nil) -> NB.Input {
        var value = base
        value.routingLaw = RoutingLaw.catalogLaw(policy: policy, receipt: receipt)
        value.providerPreference = preference
        if !v2 { value.routingIntentPolicyVersion = nil; value.enableRoutingIntentV2 = false }
        value.explicitRouteSurfaces = explicit
        return value
    }
    /// The builder's v2 reading of an input (`RCCNativeCatalogBuilder.intentV2`: the request read with the host's known ids).
    func reading(_ value: NB.Input) -> NC.RoutingIntentV2? {
        guard value.routingIntentPolicyVersion == NC.RoutingIntentV2.version else { return nil }
        return RoutingIntent.parseV2(value.request, knownModelIDs: Set(value.profiles.map(\.model) + value.codexModels.map(\.slug) +
                                                                      value.claudeModels.map(\.model)))
    }
    /// The bytes `os1 rcc-catalog` prints, or the builder's failure (a hold the host explains), as text.
    func printed(_ value: NB.Input) -> String {
        do { return String(decoding: try stage8aHostBytes(value).data, as: UTF8.self) } catch { return "FAILURE \(error)" }
    }
    func object(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
    func scope(_ text: String) -> Any? { (object(text)?["routing_law"] as? [String: Any])?["owner_scope"] }
    /// The catalog without `routing_law.owner_scope`, key-sorted.
    func withoutScope(_ text: String) -> String {
        guard var root = object(text) else { return text }
        if var law = root["routing_law"] as? [String: Any] { law.removeValue(forKey: "owner_scope"); root["routing_law"] = law }
        return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? text
    }

    // ---- The policy's routing_law: law_9a states the scope, law_447 does not, law_446 has no law.
    let law9a = try stage9aUnwrap(RoutingLaw.catalogLaw(policy: .law9a, receipt: receipt))
    let law447 = try stage9aUnwrap(RoutingLaw.catalogLaw(policy: .law447, receipt: receipt))
    try check(law9a.ownerScope == "law" && law9a.valid && law447.ownerScope == nil && law447.valid &&
              RoutingLaw.catalogLaw(policy: .law446, receipt: receipt) == nil,
              "catalogLaw: law_9a owner_scope law, law_447 none, law_446 no routing_law")
    try check(law9a.policy == "law_447" && law447.policy == "law_447", "the wire policy of the law stays law_447 under both")
    var stripped = law9a; stripped.ownerScope = nil
    try check(stripped == law447, "law_9a's routing_law is law_447's plus the owner scope")
    let none9a = try stage9aUnwrap(RoutingLaw.catalogLaw(policy: .law9a,
        receipt: .init(model: "qwen3.5:9b", answer: nil, outcome: "model_timeout", latencyMS: 12_000)))
    try check(none9a.reader == "none" && none9a.ownerScope == "law" && none9a.valid, "law_9a without a reading: reader none, scope stated")

    // ---- The contract: owner_scope round trip; only "law" is valid; absent when nil (8c's bytes).
    let wire9a = String(decoding: try NC.encode(law9a), as: UTF8.self)
    let wire447 = String(decoding: try NC.encode(law447), as: UTF8.self)
    try check(wire9a.contains(#""owner_scope":"law""#) && !wire447.contains("owner_scope"), "owner_scope on the wire only when stated: \(wire447)")
    let decoded9a = try JSONDecoder().decode(NC.RoutingLaw.self, from: Data(wire9a.utf8))
    let decoded447 = try JSONDecoder().decode(NC.RoutingLaw.self, from: Data(wire447.utf8))
    try check(decoded9a == law9a && decoded447 == law447, "owner_scope decodes")
    for bad in ["yes", "", "LAW"] {
        var invalid = law9a; invalid.ownerScope = bad
        try check(!invalid.valid, "owner_scope \(bad) is invalid")
    }

    // ---- RoutingIntentV2.lawOwnerScope: Core's lawOwnerScope predicate on the host side.
    func v2(_ patch: (inout NC.RoutingIntentV2) -> Void) -> NC.RoutingIntentV2 { var value = NC.RoutingIntentV2(); patch(&value); return value }
    let scoped: [(String, NC.RoutingIntentV2)] = [
        ("surface", v2 { $0.allowedSurfaces = ["codex"] }), ("family", v2 { $0.modelFamily = "sol" }),
        ("exact", v2 { $0.exactModel = "gpt-6.1-sol" }), ("effort", v2 { $0.effort = "low" }),
        ("surface+effort", v2 { $0.allowedSurfaces = ["codex"]; $0.effort = "max" }),
        ("surface+family", v2 { $0.allowedSurfaces = ["codex"]; $0.modelFamily = "sol" })]
    let unscoped: [(String, NC.RoutingIntentV2)] = [
        ("none", NC.RoutingIntentV2()), ("quality", v2 { $0.qualityTarget = "current_host_reference" }),
        ("surface+quality", v2 { $0.allowedSurfaces = ["codex"]; $0.qualityTarget = "current_host_reference" }),
        ("ceiling", v2 { $0.requireNativeCeiling = true }), ("surface+ceiling", v2 { $0.allowedSurfaces = ["codex"]; $0.requireNativeCeiling = true }),
        ("family+effort", v2 { $0.modelFamily = "sol"; $0.effort = "high" }), ("exact+effort", v2 { $0.exactModel = "gpt-6.1-sol"; $0.effort = "low" }),
        ("unresolved surface", v2 { $0.allowedSurfaces = ["codex"]; $0.state = "unresolved" })]
    for (name, intent) in scoped { try check(intent.lawOwnerScope, "the law runs inside: \(name)") }
    for (name, intent) in unscoped { try check(!intent.lawOwnerScope, "no owner scope: \(name)") }

    // ---- The builder on the real readings. Scoped texts: law_9a's catalog is law_447's plus the scope, nothing else.
    let scopedTexts: [(String, String)] = [
        ("클로드 말고 코덱스로 1+1 계산해줘. 숫자만 답해줘", "s=codex"), ("Use Codex: what is 1+1?", "s=codex"),
        ("Use Claude: what is 1+1? Answer with the number only.", "s=claude,claude-chat"),
        ("astra로 돌려", "f=astra"), ("fable로 써봐", "f=fable"), ("Could you use opus for this?", "f=opus"),
        ("코덱스 로그 보고 high 리즈닝으로 정리해줘", "e=high")]
    for (text, expected) in scopedTexts {
        let base = stage8bInput(text, claudeCanRun: true)
        let intent = reading(base)
        try check(intent.map { stage8bCode(($0, nil)) } == expected && intent?.lawOwnerScope == true, "\(text): read \(expected), scoped")
        let a = printed(variant(base, .law9a)), b = printed(variant(base, .law447))
        try check(scope(a) as? String == "law" && scope(b) == nil, "\(text): law_9a states the scope, law_447 does not")
        try check(withoutScope(a) == withoutScope(b), "\(text): the scope is the only difference")
        // Fix 1 (found by the live check of 2026-12-01: every scoped request was held as catalog_failed): the host's own
        // check of the bytes it prints (`os1 rcc-catalog` ends with decodeCatalog) accepts the scoped catalog and reads
        // the scope back, and the decoded catalog re-encodes with it (the local-effects boundary path re-encodes).
        var wireError = ""
        func hostCheck(_ value: NB.Input, _ bytes: String) -> NC.Catalog? {
            do { return try stage8aHostCheck(value, Data(bytes.utf8)) } catch { wireError = "\(error)"; return nil }
        }
        let wireA = hostCheck(variant(base, .law9a), a), wireB = hostCheck(variant(base, .law447), b)
        try check(wireA?.routingLaw?.ownerScope == "law" && wireB != nil && wireB?.routingLaw?.ownerScope == nil,
                  "\(text): the host's own check reads the printed catalog (law_9a: scope law; law_447: none) \(wireError)")
        let reencoded = try wireA.flatMap { hostCheck(variant(base, .law9a), String(decoding: try NC.encode($0), as: UTF8.self)) }
        try check(reencoded?.routingLaw?.ownerScope == "law", "\(text): the decoded catalog re-encodes with its scope \(wireError)")
        for preference in ["codex", "claude"] {   // under a tile: the same check passes, no scope
            let tiled = variant(base, .law9a, preference: preference)
            let wire = hostCheck(tiled, printed(tiled))
            try check(wire != nil && wire?.routingLaw?.ownerScope == nil, "\(text): the \(preference) tile's catalog passes the host's own check, no scope \(wireError)")
        }
        // A tile, a direct correction (no v2 stamp) and an explicit route test of the same text: 8c's bytes.
        for preference in ["codex", "claude"] {
            try check(printed(variant(base, .law9a, preference: preference, v2: false)) == printed(variant(base, .law447, preference: preference, v2: false)),
                      "\(text): the \(preference) tile keeps 8c's bytes")
        }
        try check(printed(variant(base, .law9a, v2: false)) == printed(variant(base, .law447, v2: false)), "\(text): a correction keeps 8c's bytes")
        // Review round 1, F3: a v2-stamped request under a tile keeps 8c's bytes too (no owner scope under a tile).
        for preference in ["codex", "claude"] {
            let tiled = printed(variant(base, .law9a, preference: preference))
            try check(tiled == printed(variant(base, .law447, preference: preference)) && scope(tiled) == nil,
                      "\(text): the v2 reading under the \(preference) tile keeps 8c's bytes")
        }
        try check(printed(variant(base, .law9a, explicit: ["codex"])) == printed(variant(base, .law447, explicit: ["codex"])),
                  "\(text): an explicit route test keeps 8c's bytes")
    }
    // Unchanged shapes: no words, a quality target, the native ceiling, a model with an effort: law_9a's bytes are law_447's.
    let unchangedTexts: [(String, String)] = [
        ("슈뢰딩거 방정식 설명해줘", "none"), ("1+1은? 숫자만 답해줘", "none"),
        ("클로드 최대 리즈닝으로 만든 코드 리뷰해줘", "ceiling"), ("클로드로 최대 리즈닝으로 해줘", "s=claude,claude-chat;ceiling"),
        ("오퍼스 max로 해줘", "f=opus;e=max"), ("결과 품질 최고 수준으로 이 코드 리뷰해줘", "q=current_host_reference"),
        ("클로드로 1+1은? 숫자만 답해줘", "hold:Claude|클로드로")]
    for (text, expected) in unchangedTexts {
        let base = stage8bInput(text, claudeCanRun: true)
        let intent = reading(base)
        let code = intent.map { stage8bCode(($0, nil)) } ?? "nil"
        try check(expected.hasPrefix("hold:") ? intent?.state == "unresolved" : code == expected, "\(text): read \(expected) (\(code))")
        try check(intent?.lawOwnerScope != true, "\(text): no owner scope")
        let a = printed(variant(base, .law9a)), b = printed(variant(base, .law447))
        try check(a == b && scope(a) == nil, "\(text): law_9a's bytes are law_447's")
        if object(a)?["candidates"] != nil {   // a catalog, not a hold the host explains (fix 1)
            var wireError = ""
            let wire: NC.Catalog? = { do { return try stage8aHostCheck(variant(base, .law9a), Data(a.utf8)) } catch { wireError = "\(error)"; return nil } }()
            try check(wire != nil && wire?.routingLaw?.ownerScope == nil,
                      "\(text): the printed catalog passes the host's own check and states no scope \(wireError)")
        } else {
            try check(expected.hasPrefix("hold:"), "\(text): only a held request prints no catalog (\(a.prefix(80)))")
        }
        try check(printed(variant(base, .law9a, preference: "codex", v2: false)) == printed(variant(base, .law447, preference: "codex", v2: false)),
                  "\(text): the codex tile keeps 8c's bytes")
    }

    // ---- The scope follows the reading the catalog states. Lead decision D-C: a family word whose only model is pending
    // route core is relaxed to the Auto catalog (no model word left), so that catalog states no owner scope (8c's bytes).
    var pendingFable = stage8bInput("fable로 써봐", claudeCanRun: true)
    pendingFable.pendingRouteCore = ["claude-fable-5-1"]
    let relaxed9a = printed(variant(pendingFable, .law9a)), relaxed447 = printed(variant(pendingFable, .law447))
    let relaxedIntent = object(relaxed9a)?["routing_intent_v2"] as? [String: Any]
    try check(reading(pendingFable)?.lawOwnerScope == true && relaxedIntent != nil && relaxedIntent?["model_family"] is NSNull &&
              !(object(relaxed9a)?["candidates"] as? [[String: Any]] ?? []).isEmpty,
              "D-C: the pending family is relaxed to the Auto catalog: \(relaxedIntent.map { "\($0)" } ?? "nil")")
    try check(relaxed9a == relaxed447 && scope(relaxed9a) == nil, "D-C: the relaxed catalog states no owner scope (8c's bytes)")

    // Review round 1, F2: a pending model named with an effort or with a provider: the catalog drops the model and keeps
    // the effort or the provider, but the request's own reading named a model, so there is no owner scope (8c's bytes).
    for (text, pending, expected) in [("오퍼스 max로 해줘", "claude-opus-5-5", "f=opus;e=max"),
                                      ("claude로 opus 써줘", "claude-opus-5-5", "s=claude,claude-chat;f=opus")] {
        var value = stage8bInput(text, claudeCanRun: true)
        value.pendingRouteCore = [pending]
        let a = printed(variant(value, .law9a)), b = printed(variant(value, .law447))
        let stated = object(a)?["routing_intent_v2"] as? [String: Any]
        try check(reading(value).map { stage8bCode(($0, nil)) } == expected && stated?["model_family"] is NSNull,
                  "F2 \(text): read \(expected), the catalog drops the pending model: \(stated.map { "\($0)" } ?? a.prefix(120).description)")
        try check(a == b && scope(a) == nil, "F2 \(text): no owner scope (8c's bytes)")
    }

    // ---- The switch off and the rollback: law_446 states no routing_law at all.
    let rollback = printed(variant(stage8bInput("클로드 말고 코덱스로 1+1 계산해줘. 숫자만 답해줘", claudeCanRun: true), .law446))
    try check(object(rollback)?["routing_law"] == nil, "law_446: no routing_law")

    // ---- Core on the host's bytes: law_9a's scoped catalog binds the law inside Codex; law_447's binds the reference.
    let text = "클로드 말고 코덱스로 1+1 계산해줘. 숫자만 답해줘"
    let base = stage8bInput(text, claudeCanRun: true)
    for (policy, token) in [(RoutingLaw.Policy.law9a, "law_owner_scope_surface_codex"), (.law447, "route_explicit")] {
        let value = variant(base, policy)
        let run = try stage8aBindRun(value, try stage8aHostBytes(value).data)
        let snapshot = run.snapshot.map { String(decoding: $0, as: UTF8.self) } ?? ""
        try check(run.executes >= 1 && snapshot.contains(token) && snapshot.contains("gpt-6-astra") && !snapshot.contains("claude-fable"),
                  "\(policy.rawValue): Core binds a Codex row with \(token): \(run.summary)")
        if policy == .law9a { try check(!snapshot.contains("route_explicit"), "law_9a: not the explicit path: \(run.summary)") }
        // Fix 1: the App reads a task's snapshot with the contract's strict decoder; the bound task's snapshot passes it.
        var decodeError = "no snapshot"
        let decoded: NC.Snapshot? = run.snapshot.flatMap { bytes in
            do { return try NC.decodeSnapshot(bytes) } catch { decodeError = "\(error)"; return nil }
        }
        try check(decoded != nil, "\(policy.rawValue): the bound task's snapshot passes the host's snapshot decoder (\(decodeError))")
    }

    if failed > 0 { throw NSError(domain: "Stage9aOwnerScopeFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) failed checks"]) }
    print("Stage 9a owner scope fixtures passed (\(checks) checks)")
}

private func stage9aUnwrap<T>(_ value: T?) throws -> T {
    guard let value else { throw NSError(domain: "Stage9aOwnerScopeFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "unexpected nil"]) }
    return value
}
