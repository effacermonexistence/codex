import Foundation
import OS1Context

/// Release 8b round 2 (stage8b/DESIGN-8B-R2-wf_9b1726f4.json, result.final e2e, with the fixes of its review: N1 is
/// deleted, so L2 and L4 are held with their sentence and run only through their example): the real builder reads the
/// real request text, and its bytes go through the real Core (rcc-runtime.mjs through node, `stage8aBindRun` unchanged: a
/// temp SQLite, a host-auto plan, an executor that counts its calls and throws MUST_NOT_DISPATCH). No reading is
/// injected. Claude's quota is null as in task 9dd9c433 (the anthropic_shared probe got no reply), unless the check
/// lets Claude run. With OS1_FIXTURE_COLLECT_FAILURES=1 every failing check is listed; OS1_STAGE8B_GROUP=<E number>
/// runs that group only. No provider, model or network call.
private typealias EB = RCCNativeCatalogBuilder
private typealias EC = RCCRuntimeContract
private let e8bClaudeAccount = "0a1b2c3d-8b8b-4a4d-8b24-00000000008b"
private let e8bL2 = "클로드로 1+1은? 숫자만 답해줘"
private let e8bL4 = "코덱스로 1+1은? 숫자만 답해줘"
private let e8bL2Korean = "Claude로 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어: Claude로 실행하려면 맨 앞에 「Claude로 해줘:」를 붙이고, " +
    "모델을 정하지 않으려면 「클로드로」를 빼고 다시 보내 줘."
private let e8bL4Korean = "Codex로 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어: Codex로 실행하려면 맨 앞에 「Codex로 해줘:」를 붙이고, " +
    "모델을 정하지 않으려면 「코덱스로」를 빼고 다시 보내 줘."
private let e8bHeld = "클로드로 이 코드 뭐 하는지 설명해줘"
private let e8bKorean = "Claude로 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어: Claude로 실행하려면 맨 앞에 「Claude로 해줘:」를 붙이고, " +
    "모델을 정하지 않으려면 「클로드로」를 빼고 다시 보내 줘."
private let e8bEnglish = "It is not clear whether Claude should run this request, so nothing was run; to run it on Claude, send it again " +
    "starting with 「Use Claude for this:」, or, to let OS-1 choose the model, send it again without 「클로드로」."
private let e8bHold = "no_dispatchable_candidate:anthropic_shared=quota_unknown_or_exhausted"

/// A host with Codex signed in (40% used, reset in 48 h) and Claude signed in with its quota null, or observed at 30%
/// used when `claudeCanRun`. `v2`: the task's v2 stamp (what `RCCRoutingIntentIngress.bindCatalog` sets).
func stage8bInput(_ request: String, claudeCanRun: Bool, v2: Bool = true) -> RCCNativeCatalogBuilder.Input {
    let profiles: [EB.Profile] = [
        .init(action: "a_astra_medium", provider: "codex", model: "gpt-6-astra", effort: "medium"),
        .init(action: "a_astra_ultra", provider: "codex", model: "gpt-6-astra", effort: "ultra"),
        .init(action: "c_opus_medium", provider: "claude", model: "claude-opus-5-5", effort: "medium"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
    ]
    let now = Date()
    var value = EB.Input(taskID: "task-8b", requestSHA256: EC.digest(Data(request.utf8)), request: request,
        providerPreference: "auto", requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-astra", supportedEfforts: ["medium", "ultra"], priority: 0)]
    value.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["medium"]), .init(model: "claude-fable-5-1", supportedEfforts: ["max"])]
    value.auth = ["codex": .subscription, "claude": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": e8bClaudeAccount]
    value.claudePinsUnverified = nil
    value.codexQuota = .init(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
                             windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600))])
    if claudeCanRun {
        value.claudeQuota = .init(accountID: e8bClaudeAccount, observedAt: now.addingTimeInterval(-5), source: .claudeNative,
                                  windows: [.init(bucket: "weekly_all", usedPercent: 30, resetsAt: now.addingTimeInterval(48 * 3600))])
    }
    value.ownerScope = .workspaceWrite
    value.routingLaw = EC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
        reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: nil))
    value.localModel = .init(ready: false, at: now)
    if v2 { value.routingIntentPolicyVersion = EC.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
    return value
}

/// What `os1 rcc-catalog` prints for `input`: `stage8aHostBytes`, and for an unresolved reading the explained
/// refusal main.swift sends (`intent_unresolved` with `unresolvedIntentMessage`).
func stage8bHostBytes(_ input: RCCNativeCatalogBuilder.Input) throws -> (data: Data, refusal: String?) {
    do { return try stage8aHostBytes(input) } catch EB.Failure.intentUnresolved {
        return (try EB.catalogRefusalData(kind: "intent_unresolved", message: EB.unresolvedIntentMessage(input, outputLanguage: "auto")),
                "intent_unresolved")
    }
}

func runStage8bFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    let only = ProcessInfo.processInfo.environment["OS1_STAGE8B_GROUP"].flatMap { $0.isEmpty ? nil : $0 }
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage8bFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    func surfaces(_ output: EB.Output) -> [String] { output.candidates.compactMap { $0["surface"] as? String }.filter { $0 != "local" } }
    func catalogSurfaces(_ data: Data) -> [String]? {
        let catalog = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let intent = catalog?["routing_intent_v2"] as? [String: Any]
        return intent?["allowed_surfaces"] as? [String]
    }
    func childSurfaces(_ run: Stage8aRun) -> [String] {
        let snapshot = run.snapshot.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        return (snapshot?["children"] as? [[String: Any]] ?? []).compactMap { ($0["selected_config"] as? [String: Any])?["surface"] as? String }
    }
    func unresolves(_ input: EB.Input) -> Bool {
        do { _ = try EB.build(input); return false } catch EB.Failure.intentUnresolved { return true } catch { return false }
    }
    /// The example of a sentence as the owner copies it: from the first 「 to the first 」, inclusive.
    func cutExample(_ sentence: String) -> String? {
        guard let open = sentence.range(of: "「"), let close = sentence.range(of: "」") else { return nil }
        return String(sentence[open.lowerBound..<close.upperBound])
    }
    /// `text` refused at bind with `sentence`: the builder probes nothing and Core ends it failed/intent_unresolved with
    /// the sentence, no child and no result.
    func refusedByCore(_ id: String, _ input: EB.Input, _ sentence: String) throws {
        try check(unresolves(input) && EB.providersToProbe(input).isEmpty, "\(id): the builder refuses it and probes nothing")
        let host = try stage8bHostBytes(input)
        let run = try stage8aBindRun(input, host.data)
        let snapshot = run.snapshot.flatMap { try? EC.decodeSnapshot($0) }
        try check(host.refusal == "intent_unresolved" && run.state == "failed" && run.error == "intent_unresolved" &&
                  run.refusalKind == "intent_unresolved" && run.refusalMessage == sentence && run.executes == 0 && run.catalogs == 1 &&
                  snapshot != nil && snapshot?.children.isEmpty == true && snapshot?.result == nil,
                  "\(id): Core ends it failed/intent_unresolved with the sentence, no child, no result (\(run.summary))")
    }
    /// A Claude-only catalog of `text` held by Core while Claude cannot run, as L3 was (task 9c36a27f).
    func heldOnClaude(_ id: String, _ text: String) throws {
        let input = stage8bInput(text, claudeCanRun: false)
        let output = try EB.build(input)
        try check(output.intentV2?.state == "resolved" && output.intentV2?.allowedSurfaces == ["claude", "claude-chat"] &&
                  !surfaces(output).isEmpty && surfaces(output).allSatisfy { $0 == "claude" },
                  "\(id): the catalog is Claude's only: \(text) -> \(output.intentV2?.allowedSurfaces ?? []) \(surfaces(output))")
        let host = try stage8bHostBytes(input)
        try check(host.refusal == nil && catalogSurfaces(host.data) == ["claude", "claude-chat"],
                  "\(id): the host prints a catalog bound to Claude (\(host.refusal ?? "catalog"))")
        let run = try stage8aBindRun(input, host.data)
        let snapshot = run.snapshot.flatMap { try? EC.decodeSnapshot($0) }
        try check(run.state == "held" && run.error == e8bHold && run.executes == 0 && run.catalogs >= 1 &&
                  snapshot?.state == .held && snapshot?.error == run.error,
                  "\(id): Core holds it while Claude cannot run, nothing dispatched (\(run.summary))")
    }
    /// The same text dispatched on Claude only, once Claude can run.
    func ranOnClaude(_ id: String, _ text: String) throws {
        let input = stage8bInput(text, claudeCanRun: true)
        let output = try EB.build(input)
        try check(!surfaces(output).isEmpty && surfaces(output).allSatisfy { $0 == "claude" },
                  "\(id): with Claude able to run the catalog has no Codex row: \(surfaces(output))")
        let run = try stage8aBindRun(input, try stage8bHostBytes(input).data)
        try check(run.executes == 1 && childSurfaces(run) == ["claude"],
                  "\(id): Core reaches the executor once, on a Claude row (\(run.summary); children \(childSurfaces(run)))")
    }
    let groups: [(String, () throws -> Void)] = [
        ("E1 L2 is held with its sentence, whether or not Claude can run", {
            for canRun in [false, true] {
                let input = stage8bInput(e8bL2, claudeCanRun: canRun)
                let sentence = EB.unresolvedIntentMessage(input, outputLanguage: "auto")
                try check(sentence == e8bL2Korean, "E1: L2's sentence, byte for byte (Claude \(canRun ? "can" : "cannot") run): \(sentence)")
                try refusedByCore("E1 (Claude \(canRun ? "can" : "cannot") run)", input, sentence)
            }
        }),
        ("E2 L2's example is held on Claude, then runs on Claude", {
            let sentence = EB.unresolvedIntentMessage(stage8bInput(e8bL2, claudeCanRun: false), outputLanguage: "auto")
            guard let example = cutExample(sentence) else { return try check(false, "E2: L2's sentence has an example: \(sentence)") }
            try heldOnClaude("E2 \(example)", example + " " + e8bL2)
            try ranOnClaude("E2 \(example)", example + " " + e8bL2)
        }),
        ("E3 L4 is held, and its example binds Codex", {
            let input = stage8bInput(e8bL4, claudeCanRun: true)
            let sentence = EB.unresolvedIntentMessage(input, outputLanguage: "auto")
            try check(sentence == e8bL4Korean, "E3: L4's sentence, byte for byte: \(sentence)")
            try refusedByCore("E3", input, sentence)
            guard let example = cutExample(sentence) else { return try check(false, "E3: L4's sentence has an example: \(sentence)") }
            let output = try EB.build(stage8bInput(example + " " + e8bL4, claudeCanRun: true))
            try check(output.intentV2?.allowedSurfaces == ["codex"] && !surfaces(output).isEmpty && surfaces(output).allSatisfy { $0 == "codex" },
                      "E3: \(example) + L4 reads [codex] and offers no Claude row: \(output.intentV2?.allowedSurfaces ?? []) \(surfaces(output))")
        }),
        ("E4 a held text is refused with its sentence", {
            let input = stage8bInput(e8bHeld, claudeCanRun: false)
            let korean = EB.unresolvedIntentMessage(input, outputLanguage: "auto"), english = EB.unresolvedIntentMessage(input, outputLanguage: "en")
            try check(korean == e8bKorean && english == e8bEnglish, "E4: the sentence, byte for byte: \(korean) / \(english)")
            try refusedByCore("E4", input, korean)
        }),
        ("E5 the example cut from the sentence binds Claude", {
            let input = stage8bInput(e8bHeld, claudeCanRun: false)
            for sentence in [EB.unresolvedIntentMessage(input, outputLanguage: "auto"), EB.unresolvedIntentMessage(input, outputLanguage: "en")] {
                guard let example = cutExample(sentence) else {
                    try check(false, "E5: the sentence has an example: \(sentence)"); continue
                }
                try heldOnClaude("E5 \(example)", example + " " + e8bHeld)
                try ranOnClaude("E5 \(example)", example + " " + e8bHeld)
            }
        }),
        ("E6 the second branch lets OS-1 choose", {
            let sentence = EB.unresolvedIntentMessage(stage8bInput(e8bHeld, claudeCanRun: false), outputLanguage: "auto")
            let quoted = sentence.components(separatedBy: "「").dropFirst().map { $0.components(separatedBy: "」")[0] }
            guard quoted.count == 2 else { return try check(false, "E6: the sentence quotes the example and the words: \(quoted)") }
            let output = try EB.build(stage8bInput(e8bHeld.replacingOccurrences(of: quoted[1], with: ""), claudeCanRun: false))
            try check(quoted[1] == "클로드로" && output.intentV2?.state == "resolved" && output.intentV2?.allowedSurfaces == [] &&
                      Set(surfaces(output)) == ["codex", "claude"],
                      "E6: without 「\(quoted[1])」 it routes as Auto with both providers' rows: \(surfaces(output))")
        }),
        ("E7 the examples and L2 are new v2 submissions", {
            for text in [e8bL2, e8bL4, "「Claude로 해줘:」 " + e8bL2, "「Claude로 해줘:」 " + e8bHeld, "「Use Claude for this:」 " + e8bHeld] {
                let version = EC.RoutingIntentV2.version
                try check(RCCRoutingIntentIngress.versionForNewSubmission(provider: "auto", request: text, hostEnabled: true) == version &&
                          RCCRoutingIntentIngress.versionForDirectRun(existing: nil, taskID: nil, requireReadOnly: false, agentChild: false,
                                                                      fanoutChild: false, provider: "auto", request: text, hostEnabled: true) == version &&
                          !ExecutionSteering.isDirectCorrection(text) && RouteFanout.plan(text) == nil,
                          "E7: the App and os1 run read it on the v2 path: \(text)")
            }
        }),
        ("E8 routing questions are answered, never held", {
            // Review fix (round 2): an ongoing state, a status question after "On X," and a comparison after "Claude,".
            // Round 3 (stage8b/r3/PLAN.json E6c): a status-only question after the name or after "Codex:".
            for text in ["codex로 바꾼 거야?", "astra로 바뀐 거야?", "왜 astra로 가는지 알려줘", "지금 codex로? 아니면 클로드로?",
                         "codex로 작업 중이야?", "On Codex, how many requests ran today?", "Claude, Gemini 차이 뭐야?",
                         "codex로 지금 실행 중인 작업 있어?", "Codex: how many requests ran today?"] {
                let output = try EB.build(stage8bInput(text, claudeCanRun: false))
                let intent = output.intentV2
                try check(intent?.state == "resolved" && intent?.allowedSurfaces == [] && intent?.modelFamily == nil &&
                          intent?.exactModel == nil && intent?.effort == nil && Set(surfaces(output)) == ["codex", "claude"],
                          "E8: \(text) routes as Auto with both providers' rows: \(surfaces(output))")
            }
        }),
        ("E9 a vocative is held, and its example binds Claude", {
            let input = stage8bInput("Claude, why does this fail?", claudeCanRun: false)
            try check(unresolves(input) && EB.unresolvedIntentMessage(input, outputLanguage: "auto") ==
                      "It is not clear whether Claude should run this request, so nothing was run; to run it on Claude, send it again " +
                      "starting with 「Use Claude for this:」, or, to let OS-1 choose the model, send it again without 「claude」.",
                      "E9: Claude, why does this fail? is refused with the English sentence")
            try heldOnClaude("E9", "「Use Claude for this:」 Claude, why does this fail?")
        }),
        ("E10 the mixed readers keep their own sentences", {
            let unmarked = stage8bInput(e8bHeld, claudeCanRun: false, v2: false)
            let general = RoutingIntent.message(for: nil, knownModelIDs: [], korean: true)
            let sentence = EB.unresolvedIntentMessage(unmarked, outputLanguage: "auto")
            try check(!unresolves(unmarked) && sentence == general && !sentence.contains("「Claude로 해줘:」"),
                      "E10: unmarked, the held text builds and its sentence is the general one: \(sentence)")
            try check(RoutingIntent.unresolvedMessage(e8bHeld, knownModelIDs: [], korean: true, safetyNet: false) == general,
                      "E10: the net-off sentence of the held text is the general one")
            var routed = unmarked
            routed.explicitRouteSurfaces = ["claude"]; routed.explicitRouteInstructions = [e8bHeld]
            let route = EB.routeUnresolvedMessage(routed, route: 0)
            try check(!route.contains("「Claude로 해줘:」") && !route.contains("「Use Claude for this:」"),
                      "E10: a route's sentence is its net-off reader's: \(route)")
        }),
        // Release 8c (DESIGN-8C.json P1, G7 d): the builder reads one request once: its four intentV2 sites (build and
        // providersToProbe) and both unresolvedIntentMessage languages share one computed v2 reading.
        ("E11 one v2 reading per request (8c)", {
            // Release 8d (R-H, EV-5): a multi-segment request (a continuation: original request and latest correction) is
            // read once too.
            let continued = ExecutionSteering.continuation(original: "클로드로 요약해줘 8d-E11", correction: "표로 정리해줘")
            for (text, canRun) in [(e8bL2, false), ("코덱스로 이 테스트 고쳐줘 8c-E11", true), ("Claude! What is 1+1? 8c-E11", true), (continued, true)] {
                RoutingIntent.stage8cClearReadingMemo()
                let input = stage8bInput(text, claudeCanRun: canRun)
                let before = RoutingIntent.stage8cComputedReadings()
                _ = try? EB.build(input)
                _ = EB.providersToProbe(input)
                _ = EB.unresolvedIntentMessage(input, outputLanguage: "auto")
                _ = EB.unresolvedIntentMessage(input, outputLanguage: "en")
                _ = try? EB.build(input)
                let computed = RoutingIntent.stage8cComputedReadings() - before
                try check(computed == 1, "E11: \(text): \(computed) v2 readings computed for build, providersToProbe and both sentences (expected 1)")
            }
        }),
        // Release 8c (P1a, P1b): the memo's key holds the full text, the known ids and the net flag: one text read with two id
        // sets, and with the net on and off, keeps each reading.
        ("E12 the reading memo keeps ids and the net apart (8c)", {
            RoutingIntent.stage8cClearReadingMemo()
            let text = "gpt-6-sol로 해줘"
            let without = RoutingIntent.parseV2Explained(text, knownModelIDs: ["claude-opus-5-5"])
            let with = RoutingIntent.parseV2Explained(text, knownModelIDs: ["gpt-6-sol"])
            try check(without.intent.exactModel == nil && without.intent.state == "unresolved" && with.intent.exactModel == "gpt-6-sol",
                      "E12: the same text under two id sets: \(without.intent.state) / \(with.intent.exactModel ?? "none")")
            let held = RoutingIntent.unresolvedMessage(e8bHeld, knownModelIDs: [], korean: true)
            let off = RoutingIntent.unresolvedMessage(e8bHeld, knownModelIDs: [], korean: true, safetyNet: false)
            try check(held != off && off == RoutingIntent.message(for: nil, knownModelIDs: [], korean: true),
                      "E12: the net-on and net-off sentences of one text stay apart: \(off)")
        }),
    ]
    var ran: [String] = []
    for (name, body) in groups where only == nil || name.hasPrefix(only! + " ") {
        group = name; ran.append(name)
        let before = checks + failed
        do { try body() } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage8bFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    if let only { print("Release 8b, group \(only) only (\(ran.joined(separator: "; "))): \(checks) checks OK"); return }
    print("Release 8b (\(ran.joined(separator: "; "))): \(checks) checks OK; model calls 0")
}
