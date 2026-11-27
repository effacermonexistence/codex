import Foundation
import OS1Context

/// Release 8a item C (PR2-8; amends LEAD-DECISIONS-6 S6-L33, M-1): the
/// secondary-pin sentence ("a secondary pinned Claude CLI did not verify; the
/// requested model is not in the current catalog") is given only when the
/// unverified secondary can be why the named model has no row: some signed-in,
/// uncooled account has no native row for it and no verified binary lists it.
/// A model that is missing for another reason (its quota is used up, the
/// account is signed out or cooling down, a provider refusal receipt) keeps
/// its own hold. At 6ff1ab71 every such request got the secondary-pin
/// sentence, whose repair would change nothing for it. Nothing that was
/// refused may run instead: the own hold offers no local row (LD-5).
/// The primary verified and Claude was probed; no process, provider or model
/// call except node for the real Core (C-8).
private typealias CB = RCCNativeCatalogBuilder
private typealias CC = RCCRuntimeContract
private let cAccountA = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let cAccountB = "0b2c3d4e-2222-4e0e-9ff5-00000000000b"
private let cSecondary = "claude pin 2.1.325: version not verified"
private let cOpusRequest = "claude-opus-5-5로 이 문단 다듬어 줘"
private let cHaikuRequest = "claude-haiku-5-5로 돌려. 안녕이라고만 답해줘."
private let cOpusRow = CB.ClaudeModel(model: "claude-opus-5-5", supportedEfforts: ["high"])

private func cInput(_ request: String, models: [CB.ClaudeModel], pending: Bool, light: Bool = false) -> CB.Input {
    let profiles: [CB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    let now = Date()
    var value = CB.Input(taskID: "task-8a-c", requestSHA256: CC.digest(Data(request.utf8)), request: request,
        providerPreference: "auto", requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.claudeModels = models
    value.auth = ["codex": .subscription, "claude": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": cAccountA]
    value.claudeSecondaryPinsUnverified = cSecondary
    value.claudeSecondaryPinsPending = pending
    value.ownerScope = .workspaceWrite
    value.routingIntentPolicyVersion = CC.RoutingIntentV2.version; value.enableRoutingIntentV2 = true
    if light {
        value.routingLaw = CC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
            reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: nil))
        value.localModel = .init(ready: true, at: now)
    }
    return value
}
private func cOutcome(_ input: CB.Input) -> String {
    do { let output = try CB.build(input)
         return output.candidates.contains(where: { ($0["surface"] as? String) != "local" }) ? "routed" :
            (output.candidates.isEmpty ? "empty" : "local_only") }
    catch CB.Failure.claudePinsUnverified { return "refused" }
    catch CB.Failure.claudeSecondaryPinUnverified(let model) { return "secondary:" + model }
    catch { return "error:\(error)" }
}
private func cExclusions(_ input: CB.Input) -> [String] {
    ((try? CB.build(input))?.exclusions ?? []).map { "\($0.provider):\($0.reason):\($0.count)" }.sorted()
}
private func cClaudeReasons(_ input: CB.Input) -> Set<String> {
    Set(((try? CB.build(input))?.exclusions ?? []).filter { $0.provider == "claude" }.map(\.reason))
}

func runStage8aSecondaryPinSentence(_ check: (Bool, String) throws -> Void) throws {
    /// (pending, light) -> the input.
    typealias Make = (Bool, Bool) -> CB.Input
    // The named model is listed by the verified primary and its account's quota is used up.
    let quotaUsedUp: Make = { pending, light in
        var value = cInput(cOpusRequest, models: [cOpusRow], pending: pending, light: light)
        value.claudeQuota = .init(accountID: cAccountA, observedAt: value.now.addingTimeInterval(-5), source: .claudeNative,
                                  windows: [.init(bucket: "weekly_all", usedPercent: 100, resetsAt: value.now.addingTimeInterval(3600))])
        return value
    }
    let signedOut: Make = { pending, light in
        var value = cInput(cHaikuRequest, models: [], pending: pending, light: light)
        value.auth["claude"] = .signedOut
        return value
    }
    let bothCooled: Make = { pending, light in
        var value = cInput(cHaikuRequest, models: [], pending: pending, light: light)
        value.claudeAccounts = [.init(id: cAccountA, label: "lua", auth: .subscription, models: [], accountQuotaBackoff: true),
                                .init(id: cAccountB, label: "claude-2", auth: .subscription, models: [], accountQuotaBackoff: true)]
        return value
    }
    let refusedByProvider: Make = { pending, light in
        var value = cInput(cOpusRequest, models: [cOpusRow], pending: pending, light: light)
        value.claudeUnavailableModels = ["claude-opus-5-5"]
        return value
    }
    let notListed: Make = { pending, light in cInput(cHaikuRequest, models: [cOpusRow], pending: pending, light: light) }
    let notListedOnOne: Make = { pending, light in
        var value = cInput(cHaikuRequest, models: [], pending: pending, light: light)
        value.claudeAccounts = [.init(id: cAccountA, label: "lua", auth: .subscription, models: [cOpusRow]),
                                .init(id: cAccountB, label: "claude-2", auth: .signedOut, models: [])]
        return value
    }
    /// The cases whose model is missing for a reason of its own: (check, label, input, the reason).
    let ownHolds: [(String, String, Make, String)] = [
        ("C-1", "listed, its quota used up", quotaUsedUp, "quota_zero"),
        ("C-2", "the account signed out", signedOut, "signed_out"),
        ("C-3", "two accounts, both cooling down", bothCooled, "quota_backoff"),
        ("C-4", "listed, refused by the provider (a receipt)", refusedByProvider, "model_unavailable")]
    /// The M-1 cases: a signed-in, uncooled account has no row for the model and no verified binary lists it.
    let secondaryCases: [(String, String, Make)] = [
        ("C-5", "signed in, the model not listed", notListed),
        ("C-6", "two accounts: one signed in without the model, one signed out", notListedOnOne)]
    let failedSentence = "Claude CLI 보조 고정본(pin)이 검증되지 않았어 (claude pin 2.1.325: version not verified). 요청한 모델 " +
        "claude-haiku-5-5은(는) 현재 카탈로그에 없어. 아무 모델도 실행하지 않았어. 복구 방법은 os1 doctor에 있어."
    let pendingSentence = "Claude CLI 보조 고정본(pin)을 아직 검증하는 중이야 (claude pin 2.1.325: version not verified). 요청한 모델 " +
        "claude-haiku-5-5은(는) 현재 카탈로그에 없어. 아무 모델도 실행하지 않았어. 다음 요청에서 다시 확인해."

    // C-1 to C-6, and C-9 (the same while every unverified secondary's run was only aborted: `pending`).
    for pending in [false, true] {
        let tag = pending ? " (C-9: secondary still being verified)" : ""
        for (id, label, make, reason) in ownHolds {
            let input = make(pending, false), outcome = cOutcome(input), reasons = cClaudeReasons(input)
            try check(outcome == "empty", "\(id)\(tag): \(label): the model's own hold, never the secondary-pin refusal (\(outcome))")
            try check(reasons.contains(reason), "\(id)\(tag): \(label): the hold carries \(reason): \(reasons.sorted())")
            // The own hold is the hold of the same build without any pin failure: nothing added, nothing dropped.
            var plain = input
            plain.claudeSecondaryPinsUnverified = nil; plain.claudeSecondaryPinsPending = false
            try check(cOutcome(plain) == "empty" && cExclusions(plain) == cExclusions(input) && !cExclusions(input).isEmpty,
                      "\(id)\(tag): \(label): the same exclusions as without a secondary failure: \(cExclusions(input))")
        }
        for (id, label, make) in secondaryCases {
            let input = make(pending, false), outcome = cOutcome(input)
            try check(outcome == "secondary:claude-haiku-5-5", "\(id)\(tag): \(label): the secondary-pin refusal (\(outcome))")
            let sentence = CB.claudeSecondaryPinMessage(input, model: "claude-haiku-5-5", outputLanguage: "auto")
            try check(sentence == (pending ? pendingSentence : failedSentence), "\(id)\(tag): the sentence is unchanged: \(sentence)")
            let host = try stage8aHostBytes(input)
            try check(host.refusal == (pending ? "claude_pins_verifying" : "claude_pins_unverified"),
                      "\(id)\(tag): the host prints the refusal kind it printed before (\(host.refusal ?? "a catalog"))")
        }
        // C-7: with a light reading and the local model ready the own hold still offers nothing that could run.
        for (id, label, make, reason) in ownHolds {
            let light = make(pending, true), outcome = cOutcome(light)
            try check(outcome == "empty", "C-7\(tag) (\(id): \(label)): no local row in the held catalog (\(outcome))")
            try check(cExclusions(light) == cExclusions(make(pending, false)) && cClaudeReasons(light).contains(reason),
                      "C-7\(tag) (\(id)): the exclusions are those of the build without a light reading: \(cExclusions(light))")
        }
        for (id, label, make) in secondaryCases {
            let outcome = cOutcome(make(pending, true))
            try check(outcome == "secondary:claude-haiku-5-5", "C-7\(tag) (\(id): \(label)): a local row never stops the refusal (\(outcome))")
        }
    }
    // A named model that has a row is routed whatever the secondary: the block is never consulted.
    let available = cInput(cOpusRequest, models: [cOpusRow], pending: false)
    try check(cOutcome(available) == "routed", "C: a named model with a row is routed beside an unverified secondary (\(cOutcome(available)))")

    // C-8: through the real Core. The held catalog is Core's ordinary empty-catalog hold with the model's own
    // reasons; no refusal, and nothing runs (with a light reading and the local model ready too).
    for light in [false, true] {
        let input = quotaUsedUp(false, light)
        let host = try stage8aHostBytes(input)
        let run = try stage8aBindRun(input, host.data)
        try check(host.refusal == nil && run.state == "held" && run.error == "no_routable_candidate:explicit_constraint_unavailable,quota_zero",
                  "C-8 (\(light ? "light reading, local ready" : "no light reading")): Core holds with the model's own reasons (\(run.summary))")
        // Review B-C-D-2: the catalog the host sends offers no row at all, not even the local worker (B's local-only
        // hold carries the same code, so Core's hold alone would not tell them apart).
        let offered = ((try? JSONSerialization.jsonObject(with: host.data)) as? [String: Any])?["candidates"] as? [Any]
        try check(offered?.isEmpty == true,
                  "C-8 (\(light ? "light reading, local ready" : "no light reading")): the held catalog the host sends offers no row " +
                  "(review B-C-D-2): \(offered.map { "\($0.count) row(s)" } ?? "no candidates key")")
        try check(run.refusalKind == nil && run.refusalMessage == nil && run.executes == 0 && run.output == nil,
                  "C-8 (\(light ? "light reading, local ready" : "no light reading")): no refusal sentence, no answer, nothing dispatched (\(run.summary))")
        // The CLI summary of that hold: the state line and the preserved reasons, no pin text (the pins are not why).
        if let data = run.snapshot, let snapshot = try? CC.decodeSnapshot(data) {
            let lines = CC.runSummaryLines(snapshot)
            try check(lines.last == "Preserved state: no_routable_candidate:explicit_constraint_unavailable,quota_zero" &&
                      !lines.contains(where: { $0.contains("pin") || $0.contains("고정본") }),
                      "C-8: os1 run shows the hold without any pin text: \(lines)")
        } else {
            try check(false, "C-8: Core's final snapshot decodes (\(run.summary))")
        }
    }
}
