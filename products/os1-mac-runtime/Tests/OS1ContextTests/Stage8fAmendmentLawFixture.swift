import Foundation
import OS1Context

/// Release 8f item A (stage8f/DESIGN-8F.md section 1, A-1; lead decisions S8F-L1, S8F-L2): an amendment of a request that
/// names a model runs inside the routing law (`routing_law.owner_scope: "law_v1"`, Core's `lawOwnerScopeV1`) instead of at
/// the model's native ceiling (6d live C8: `route_explicit`, astra@ultra). Every catalog is built by the host's real path
/// (`stage8aHostBytes`, which ends with the host's own check since 8f D1) and bound by Core (`stage8aBindRun`) where the
/// route matters. The pins: a correction naming an effort, the ceiling, a model with an effort, a thread with an earlier
/// effort statement (6d's Q5 default S6-L66), a tile, law_447, a v2-stamped request and an amendment naming nothing keep
/// today's bytes (no `owner_scope`). No provider, model or network call.
private typealias AB = RCCNativeCatalogBuilder
private typealias AC = RCCRuntimeContract

func runStage8fAmendmentLawFixtures() throws {
    var checks = 0, failed = 0
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage8fAmendmentLawFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [8f A] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let receipt = LocalRequestClassifier.Receipt(model: "qwen3.5:9b",
        answer: .init(taskType: .chat, difficulty: .light, needsTools: .none, domain: .general), outcome: "adopted", latencyMS: 10)
    /// An amendment as the App submits it: the continuation envelope, no v2 marker, the law as `policy` states it.
    func amendment(_ original: String, _ correction: String, policy: RoutingLaw.Policy = .law9a, preference: String = "auto",
                   carried: Bool = false) -> AB.Input {
        var value = stage8bInput(ExecutionSteering.continuation(original: original, correction: correction), claudeCanRun: true, v2: false)
        value.providerPreference = preference
        value.providerCarried = carried
        value.routingLaw = RoutingLaw.catalogLaw(policy: policy, receipt: receipt)
        return value
    }
    func catalog(_ value: AB.Input) -> (law: [String: Any]?, intent: [String: Any]?, text: String) {
        do {
            let host = try stage8bHostBytes(value)
            let object = (try? JSONSerialization.jsonObject(with: host.data)) as? [String: Any]
            return (object?["routing_law"] as? [String: Any], object?["routing_intent"] as? [String: Any], String(decoding: host.data, as: UTF8.self))
        } catch { return (nil, nil, "FAILURE \(error)") }
    }
    let c8Original = "gpt-6-astra로 1+1이 뭔지 한 줄로 알려줘", c8Correction = "그게 아니라 영어로 답해줘"

    // ---- C8 (6d live): the amendment states the law's scope from its v1 reading; the host's own check reads it back.
    let c8 = amendment(c8Original, c8Correction)
    let printed = catalog(c8)
    try check(printed.law?["owner_scope"] as? String == "law_v1", "C8: routing_law.owner_scope is law_v1 (\(printed.law?["owner_scope"] ?? "absent")) \(printed.text.prefix(200))")
    try check(printed.intent?["exact_model"] as? String == "gpt-6-astra" && (printed.intent?["effort"] == nil || printed.intent?["effort"] is NSNull),
              "C8: the v1 routing_intent is the model the original names, no effort (\(printed.intent ?? [:]))")
    try check(AB.amendmentLawScope(c8), "C8: amendmentLawScope holds")
    let bound = try stage8aBindRun(c8, try stage8aHostBytes(c8).data)
    try check(bound.executes >= 1, "C8: the amendment runs (\(bound.summary))")
    // A family word in the original (as 6d C1's kind): the same.
    // Other originals: the scope follows exactly what the legacy (v1) reading binds (a model or a family and no effort);
    // what it does not bind keeps today's catalog. The Claude exact id binds.
    for original in ["claude-opus-5-5로 README 초안 작성해줘", "opus 모델로 README 초안 작성해줘", "opus로 README 초안 작성해줘"] {
        let value = amendment(original, "아니 더 짧게")
        let built = catalog(value), v1 = AB.v1Reading(value).intent
        let binds = v1.effort == nil && (v1.modelFamily != nil || v1.exactModel != nil)
        try check((built.law?["owner_scope"] as? String == "law_v1") == binds && (!original.hasPrefix("claude-opus") || binds),
                  "\(original): law_v1 exactly when the v1 reading binds (\(v1)) \(built.law?["owner_scope"] ?? "absent")")
    }

    // R2-5.3 (review A S-A4): the family original binds the family on the v1 path and takes law_v1; a family the host has
    // no rows for states no scope (9a's droppedModel, the family half).
    // The pinned phrasing: "opus 모델로 …" (a model word after the family) binds family opus on the v1 path today. The bare
    // "opus로 …" binds nothing there (RoutingIntent.parse takes a bare family before 로 only with a directive verb after it),
    // so it keeps today's catalog; "오퍼스 모델로" and "claude opus로" also bind (WORK-NOTES lists why).
    let opus = amendment("opus 모델로 README 초안 작성해줘", "아니 더 짧게")
    try check(AB.v1Reading(opus).intent.modelFamily == "opus" && AB.v1Reading(opus).intent.exactModel == nil,
              "opus 모델로 …: the v1 reading binds family opus (\(AB.v1Reading(opus).intent))")
    try check(catalog(opus).law?["owner_scope"] as? String == "law_v1", "opus 모델로 …: the amendment takes law_v1")
    let bare = amendment("opus로 README 초안 작성해줘", "아니 더 짧게")
    try check(AB.v1Reading(bare).intent.isEmpty && catalog(bare).law?["owner_scope"] == nil,
              "opus로 …: the v1 reading binds nothing, no owner_scope")
    var noOpus = opus
    noOpus.profiles = noOpus.profiles.filter { !$0.model.lowercased().contains("opus") }
    noOpus.claudeModels = noOpus.claudeModels.filter { !$0.model.lowercased().contains("opus") }
    noOpus.claudeAccounts = []
    try check(!AB.amendmentLawScope(noOpus), "a named family without rows: no law_v1")
    // R2-5.2 (mutant M19-6): a new v1 request that is not an amendment (no envelope, no v2 marker) and names a model: no
    // law_v1, no owner_scope.
    var plainV1 = stage8bInput(c8Original, claudeCanRun: true, v2: false)
    plainV1.routingLaw = RoutingLaw.catalogLaw(policy: .law9a, receipt: receipt)
    try check(!AB.amendmentLawScope(plainV1) && catalog(plainV1).law?["owner_scope"] == nil,
              "a new v1 request naming a model: no owner_scope (\(catalog(plainV1).law?["owner_scope"] ?? "absent"))")
    // R2-5.4: a v2 reading that does not resolve in the ORIGINAL keeps today's path under a carried provider (the shape that
    // reaches the segment loop with nothing named).
    // "클로드로 1+1은? 숫자만 답해줘" holds on the v2 reader (state not resolved; the kit's held shape).
    let heldOriginalText = "클로드로 1+1은? 숫자만 답해줘"
    try check(RoutingIntent.parseV2(heldOriginalText, knownModelIDs: []).state != "resolved", "the held original does not resolve on v2")
    let heldOriginal = amendment(heldOriginalText, c8Correction, preference: "codex", carried: true)
    try check(!AB.amendmentLawScope(heldOriginal) && catalog(heldOriginal).law?["owner_scope"] as? String != "law_v1",
              "a held original (carried codex): no law_v1 (\(catalog(heldOriginal).law?["owner_scope"] ?? "absent"))")

    // ---- The pins: each keeps today's catalog (no owner_scope; the explicit path Core runs today).
    let pins: [(String, AB.Input)] = [
        ("a correction naming an effort (high로 다시)", amendment(c8Original, "high로 다시 해줘")),
        ("the ceiling (최대 추론으로 다시)", amendment(c8Original, "최대 추론으로 다시 해줘")),
        ("a model with an effort in the original", amendment("gpt-6-astra high로 1+1이 뭔지 알려줘", c8Correction)),
        // Review A-3: the newest segment is a model template ("gpt-6-astra로 해줘") so the reading itself binds; only the
        // segment loop (S8F-L2) keeps today's path.
        ("an earlier effort correction in the thread (Q5, S6-L66)",
         amendment(ExecutionSteering.continuation(original: c8Original, correction: "high로 해줘"), "gpt-6-astra로 해줘")),
        ("a quality target in the correction", amendment(c8Original, "최고 품질로 답해줘")),
        ("the ceiling in the original", amendment("gpt-6-astra 최대 추론으로 1+1이 뭔지 알려줘", c8Correction)),
        ("an effort word in the original (max 리즈닝)", amendment("gpt-6-astra로 max 리즈닝으로 1+1이 뭔지 알려줘", c8Correction)),
        // An effort statement in an earlier correction the legacy reading does not take (it asks the reader), then a
        // correction that names nothing: S8F-L2 keeps today's path (mutant M5-7: only the latest segment checked).
        ("an earlier effort statement, a later plain correction",
         amendment(ExecutionSteering.continuation(original: c8Original, correction: "high로 해줘"), c8Correction)),
        ("a tile (codex, not carried)", amendment(c8Original, c8Correction, preference: "codex")),
        ("law_447 (the rollback switch)", amendment(c8Original, c8Correction, policy: .law447)),
        ("an amendment that names nothing, on Auto (already the law's)", amendment("1+1이 뭔지 한 줄로 알려줘", c8Correction)),
        ("law_447, carried, nothing named", amendment("1+1이 뭔지 한 줄로 알려줘", c8Correction, policy: .law447, preference: "codex", carried: true)),
    ]
    for (label, value) in pins {
        let built = catalog(value)
        // A refusal (a held reading, today's answer to some threads) states no routing_law at all: also no scope.
        try check(!built.text.hasPrefix("FAILURE") && built.law?["owner_scope"] == nil &&
                  (label.hasPrefix("law_447") || !AB.amendmentLawScope(value)),
                  "pin \(label): no owner_scope (\(built.law?["owner_scope"] ?? "absent")) \(built.text.prefix(160))")
    }
    // A carried provider reads as Auto (S6D-L17): the scope stays.
    let carried = amendment(c8Original, c8Correction, preference: "codex", carried: true)
    try check(catalog(carried).law?["owner_scope"] as? String == "law_v1", "a carried provider (codex) keeps law_v1")
    // S8F-L19 (lead probe P1-P3): nothing named under a carried provider or a real tile: the provider's surfaces.
    for (preference, isCarried) in [("codex", true), ("claude", true), ("codex", false), ("claude", false)] {
        let value = amendment("1+1이 뭔지 한 줄로 알려줘", c8Correction, preference: preference, carried: isCarried)
        let built = catalog(value)
        try check(built.law?["owner_scope"] as? String == "law_v1" && built.intent == nil,
                  "S8F-L19 \(preference) \(isCarried ? "carried" : "tile"), nothing named: law_v1 (\(built.law?["owner_scope"] ?? "absent")) \(built.text.prefix(120))")
        let run = try stage8aBindRun(value, try stage8aHostBytes(value).data)
        try check(run.executes >= 1, "S8F-L19 \(preference) \(isCarried): the amendment runs (\(run.summary))")
    }
    // The kit's A6 shape: a carried Codex thread whose original names the provider ("코덱스로 …"): the legacy reading
    // reads no provider word, so the scope is the carried provider's surfaces.
    let a6 = amendment("코덱스로 1+1이 뭔지 한 줄로 알려줘", c8Correction, preference: "codex", carried: true)
    try check(catalog(a6).law?["owner_scope"] as? String == "law_v1", "A6: carried codex + 코덱스로 in the original: law_v1")
    // The kit's A8 shape: carried, an effort stated in the original: today's path (S8F-L2).
    let a8 = amendment("gpt-6-astra high로 1+1이 뭔지 한 줄로 알려줘", c8Correction, preference: "codex", carried: true)
    try check(catalog(a8).law?["owner_scope"] == nil && !AB.amendmentLawScope(a8), "A8: carried + an effort in the original: no law_v1")
    // Review A-1: an original that only mentions an effort word ("최대값") keeps the scope; 6d's correction lexicon reads
    // the corrections only.
    let mention = amendment("gpt-6-astra로 배열의 최대값 구하는 함수 짜줘", "영어로 답해줘")
    try check(catalog(mention).law?["owner_scope"] as? String == "law_v1", "A-1: '최대값' in the original is no effort statement")
    // A family word in a correction ("opus로 다시 해줘") binds on the v1 path only through the correction reader's answer
    // (6c/6d's question), which this fixture does not give: the reading binds nothing, so on Auto no scope (today's
    // path) and under a carried provider the provider's surfaces. Core's node tests cover the family scopes.
    let family = amendment("1+1이 뭔지 한 줄로 알려줘", "opus로 다시 해줘")
    try check(AB.v1Reading(family).intent.modelFamily != nil || catalog(family).law?["owner_scope"] == nil,
              "a family correction without the reader's answer: no scope on Auto")
    // The droppedModel case (review A note): a named model the host has no rows for states no scope.
    var unknown = amendment(c8Original, c8Correction)
    unknown.codexModels = []; unknown.profiles = unknown.profiles.filter { $0.model != "gpt-6-astra" }
    try check(!AB.amendmentLawScope(unknown), "a named model without rows: no law_v1")
    // A v2-stamped request (a new request, even with the envelope's bytes) never takes the v1 branch: 9a's rule decides.
    var stamped = c8; stamped.routingIntentPolicyVersion = AC.RoutingIntentV2.version; stamped.enableRoutingIntentV2 = true
    try check(catalog(stamped).law?["owner_scope"] as? String != "law_v1" && !AB.amendmentLawScope(stamped), "a v2-stamped request takes no law_v1")
    // A new request that names the same model keeps 9a's bytes (v2 marker, scope "law").
    var fresh = stage8bInput(c8Original, claudeCanRun: true)
    fresh.routingLaw = RoutingLaw.catalogLaw(policy: .law9a, receipt: receipt)
    try check(catalog(fresh).law?["owner_scope"] as? String == "law", "a new request naming the model keeps 9a's owner_scope law")

    // Review A-4: the host sets the carried flag from the handoff where it builds the catalog input (main.swift
    // rccNativeCatalog); a source check, as the wiring script reads main.swift.
    let main = (try? String(contentsOfFile: "Sources/OS1/main.swift", encoding: .utf8)) ?? ""
    try check(main.contains("    input.providerCarried = SessionHandoff.providerCarried(host.context)\n"),
              "main.swift sets input.providerCarried from the handoff")

    // Review B N-3: a held v2 reading never reaches Core's lawWordsOutsideLaw: the host refuses its catalog
    // (intent_unresolved), so Core binds no catalog for it.
    let heldText = stage8bInput("클로드로 1+1은? 숫자만 답해줘", claudeCanRun: true)
    try check(try stage8bHostBytes(heldText).refusal == "intent_unresolved", "a held v2 reading: the host refuses its catalog")

    // ---- The wire: "law_v1" is valid on both sides; other values stay invalid.
    var law = AC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "none", reading: nil, ownerScope: "law_v1")
    try check(law.valid, "RoutingLaw.valid admits law_v1")
    law.ownerScope = "law_v2"
    try check(!law.valid, "RoutingLaw.valid refuses law_v2")

    if failed > 0 { throw NSError(domain: "Stage8fAmendmentLawFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) failed checks"]) }
    print("Stage 8f amendment law fixtures passed (\(checks) checks)")
}
