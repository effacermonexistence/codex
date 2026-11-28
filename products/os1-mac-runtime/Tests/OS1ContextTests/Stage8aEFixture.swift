import Foundation
import OS1Context

/// Release 8a item E (PR2-10; amends LEAD-DECISIONS-6 S6-L17 and S6-L33): while
/// the Claude CLI pins do not verify, the pin exclusion and the pins refusal
/// come before a single account's Claude cooldown, exactly as they already do
/// with several accounts (whose cooldowns are in the unit loop, after the pin
/// exclusion). At 6ff1ab71 one cooled account was excluded as `quota_backoff`
/// in `staticAdmission`, before the pins were looked at: the request was held
/// "cooling down" although no Claude model could run at all, and the host did
/// not even read the pins (Claude was not among the providers to probe).
/// Inputs are built the way the host builds them for a Claude account that is
/// not probed (cooled) or whose pins do not verify: the sign-in unobserved,
/// no Claude rows. Fixed clock; no process, provider, model or network call.
private typealias EB = RCCNativeCatalogBuilder
private typealias EC = RCCRuntimeContract
private let eT0 = ISO8601DateFormatter().date(from: "2026-11-25T21:00:00Z")!
private let eAccountA = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let eAccountB = "0b2c3d4e-2222-4e0e-9ff5-00000000000b"
private let ePinReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"
private let eNamed = "claude-opus-5-5로 이 문단 다듬어 줘"
private let eAuto = "이 함수를 리팩터링해 줘"
private enum ECooldown { case none, account, opus }

/// `cooldown`: one account's own (the single-account fields), or, with two accounts, the same cooldown on both
/// units. `pins`: the host's `claudePinsUnverified` (nil: the primary verified).
private func eInput(_ request: String, preference: String = "auto", plan: EC.CapacityPlan? = nil, showCodex: Bool = true,
                    pins: String? = ePinReason, v2: Bool = true, accounts: Int = 1, cooldown: ECooldown = .account,
                    light: Bool = true, local: Bool? = true, codexExhausted: Bool = false) -> EB.Input {
    let profiles: [EB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    var value = EB.Input(taskID: "task-8a-e", requestSHA256: EC.digest(Data(request.utf8)), request: request,
        providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: plan,
        executorContractSHA256: String(repeating: "c", count: 64), now: eT0, showCodex: showCodex, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    if codexExhausted { value.codexQuotaExhaustedModels = ["gpt-6-sol"] }
    value.claudeModels = []
    value.auth = ["codex": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": eAccountA]
    value.claudePinsUnverified = pins
    if v2 { value.routingIntentPolicyVersion = EC.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
    if accounts > 1 {
        value.claudeAccounts = [(eAccountA, "lua"), (eAccountB, "claude-2")].map {
            .init(id: $0.0, label: $0.1, auth: nil, models: [], accountQuotaBackoff: cooldown == .account,
                  quotaBackoffFamilies: cooldown == .opus ? ["opus"] : [])
        }
    } else {
        value.claudeAccountQuotaBackoff = cooldown == .account
        value.claudeQuotaBackoffFamilies = cooldown == .opus ? ["opus"] : []
    }
    if light {
        value.routingLaw = EC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
            reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: nil))
    }
    if let local { value.localModel = .init(ready: local, at: eT0) }
    return value
}

private func eOutcome(_ input: EB.Input) -> String {
    do { let output = try EB.build(input)
         return output.candidates.contains(where: { ($0["surface"] as? String) != "local" }) ? "routed" :
            (output.candidates.isEmpty ? "empty" : "local_only") }
    catch EB.Failure.claudePinsUnverified { return "refused" }
    catch EB.Failure.claudePinsVerifying { return "verifying" }
    catch EB.Failure.claudeSecondaryPinUnverified(let model) { return "secondary:" + model }
    catch { return "error:\(error)" }
}
private func eClaude(_ input: EB.Input) -> [EC.Exclusion] {
    ((try? EB.build(input))?.exclusions ?? []).filter { $0.provider == "claude" }
}
private func eReasons(_ exclusions: [EC.Exclusion]) -> [String] { Set(exclusions.map(\.reason)).sorted() }

func runStage8aPinsBeforeCooldown(_ check: (Bool, String) throws -> Void) throws {
    try check(BackendRecovery.claudeModelFamily("claude-opus-5-5") == "opus", "E: the fixture's cooled family is claude-opus-5-5's")
    /// The requests only Claude could serve (S6-L17), by how they exclude Codex; (accounts, cooldown, pins, light, local).
    typealias Make = (Int, ECooldown, String?, Bool, Bool?) -> EB.Input
    let onlyClaude: [(String, Make)] = [
        ("named claude-opus-5-5", { eInput(eNamed, pins: $2, accounts: $0, cooldown: $1, light: $3, local: $4) }),
        ("Claude tile", { eInput("클로저가 뭐야?", preference: "claude", pins: $2, v2: false, accounts: $0, cooldown: $1, light: $3, local: $4) }),
        ("Codex hidden", { eInput("클로저가 뭐야?", showCodex: false, pins: $2, v2: false, accounts: $0, cooldown: $1, light: $3, local: $4) }),
        ("plan codex 0 / claude 100", { eInput("클로저가 뭐야?", plan: .init(codex: 0, claude: 100), pins: $2, v2: false, accounts: $0,
                                                cooldown: $1, light: $3, local: $4) })]
    let variants: [(light: Bool, ready: Bool?, label: String)] = [
        (true, true, "light reading, local ready"), (true, false, "light reading, local not ready"), (false, nil, "no light reading")]

    // E-1 (the review's scenario): one account, its opus family cooled, the pins failed, the cooled model named.
    let reviewed = eInput(eNamed, cooldown: .opus)
    let reviewedOutcome = eOutcome(reviewed)
    try check(reviewedOutcome == "refused", "E-1: one account, the opus family cooled, pins failed, claude-opus-5-5 named: the pin refusal, " +
              "never the cooldown hold (\(reviewedOutcome))")
    let sentence = EB.claudePinsUnverifiedMessage(reviewed, outputLanguage: "auto")
    try check(sentence.contains("고정본") && sentence.contains("아무 모델도 실행하지 않았어") && sentence.contains(ePinReason) &&
              !sentence.contains("No model was run"),
              "E-1: the refusal is the pin sentence in the request's language, with the reason: \(sentence)")
    for variant in variants {
        let outcome = eOutcome(eInput(eNamed, cooldown: .opus, light: variant.light, local: variant.ready))
        try check(outcome == "refused", "E-1: the same, \(variant.label): \(outcome)")
    }
    // E-2 (grid): an account-wide cooldown, every way a request admits only Claude, with and without a local row.
    for (label, make) in onlyClaude {
        for variant in variants {
            let outcome = eOutcome(make(1, .account, ePinReason, variant.light, variant.ready))
            try check(outcome == "refused", "E-2: \(label), the account cooled, pins failed, \(variant.label): the pin refusal (\(outcome))")
        }
    }
    // E-3: the same while the verification has no result yet: the pending refusal, never the failed-pin one.
    for (label, make) in onlyClaude {
        for cooldown in [ECooldown.account, .opus] where cooldown == .account || label.hasPrefix("named") {
            for variant in variants {
                let outcome = eOutcome(make(1, cooldown, ClaudeCLI.verificationPendingReason, variant.light, variant.ready))
                try check(outcome == "verifying", "E-3: \(label), \(cooldown), verification still running, \(variant.label): " +
                          "claudePinsVerifying (\(outcome))")
            }
        }
    }
    // E-4: Auto with Codex admitted routes to Codex; every Claude profile is excluded for the pins, as many as
    // without the cooldown, and none as quota_backoff.
    for cooldown in [ECooldown.account, .opus] {
        let cooled = eInput(eAuto, v2: false, cooldown: cooldown, light: false, local: nil)
        let plain = eInput(eAuto, v2: false, cooldown: .none, light: false, local: nil)
        let claude = eClaude(cooled), reference = eClaude(plain)
        try check(eOutcome(cooled) == "routed", "E-4: Auto, \(cooldown) cooled, pins failed: routed to Codex (\(eOutcome(cooled)))")
        try check(!claude.isEmpty && eReasons(claude) == ["claude_pins_unverified"],
                  "E-4: \(cooldown): every Claude exclusion is claude_pins_unverified: \(eReasons(claude))")
        try check(claude.map(\.count).reduce(0, +) == reference.map(\.count).reduce(0, +) && !reference.isEmpty,
                  "E-4: \(cooldown): as many Claude profiles are excluded as without the cooldown " +
                  "(\(claude.map(\.count).reduce(0, +)) / \(reference.map(\.count).reduce(0, +)))")
    }
    // E-5: nothing can run (Codex used up): the hold Core derives names the pins and Codex's own reason, never a
    // Claude cooldown that changes nothing while Claude is not run at all.
    let nothing = eInput(eAuto, v2: false, cooldown: .opus, light: false, local: nil, codexExhausted: true)
    let nothingOutput = try EB.build(nothing)
    let nothingReasons = Set(nothingOutput.exclusions.map(\.reason)).subtracting(EC.Exclusion.informational).sorted()
    try check(nothingOutput.candidates.isEmpty, "E-5: Auto, the opus family cooled, Codex at quota_zero, pins failed: an empty catalog")
    try check(nothingReasons.contains("claude_pins_unverified") && nothingReasons.contains("quota_zero") &&
              !nothingReasons.contains("quota_backoff"),
              "E-5: the exclusions name the pins and quota_zero, never quota_backoff: \(nothingReasons)")
    let hold = ClaudeCLI.pinsHoldText("no_routable_candidate:" + nothingReasons.joined(separator: ","))
    try check(hold != nil && (hold!.contains(ClaudeCLI.pinRepairShort) || hold!.contains(ClaudeCLI.pinRepairShortKorean)) &&
              hold!.contains("quota_zero") && !hold!.contains("quota_backoff"),
              "E-5: the hold text names the repair and Codex's own reason, no cooldown: \(hold ?? "nil")")
    // E-6 (parity): two accounts, both cooled the same way, give the same outcome and the same Claude reasons.
    for (label, make) in onlyClaude {
        for cooldown in [ECooldown.account, .opus] where cooldown == .account || label.hasPrefix("named") {
            for variant in variants {
                let one = eOutcome(make(1, cooldown, ePinReason, variant.light, variant.ready))
                let two = eOutcome(make(2, cooldown, ePinReason, variant.light, variant.ready))
                try check(one == two && two == "refused", "E-6: \(label), \(cooldown), \(variant.label): one account \(one), two accounts \(two)")
            }
        }
    }
    for cooldown in [ECooldown.account, .opus] {
        for exhausted in [false, true] {
            let one = eInput(eAuto, v2: false, accounts: 1, cooldown: cooldown, light: false, local: nil, codexExhausted: exhausted)
            let two = eInput(eAuto, v2: false, accounts: 2, cooldown: cooldown, light: false, local: nil, codexExhausted: exhausted)
            try check(eOutcome(one) == eOutcome(two) && eReasons(eClaude(one)) == eReasons(eClaude(two)) &&
                      eReasons(eClaude(two)) == ["claude_pins_unverified"],
                      "E-6: Auto, \(cooldown), Codex \(exhausted ? "used up" : "available"): one account \(eOutcome(one)) " +
                      "\(eReasons(eClaude(one))), two accounts \(eOutcome(two)) \(eReasons(eClaude(two)))")
        }
    }
    // E-11 (review E-1; design-4 risk 3, outside PR2-10): one cooled account while Codex is shut out only by its own
    // cooldown (every profiled Codex model in its backoff) is not refused with the pin sentence: the request holds as
    // at 6ff1ab71, naming the pins and Codex's cooldown. Codex shut out for another reason is still refused (E-2).
    var codexCooling = eInput(eAuto, v2: false, cooldown: .account, light: false, local: nil)
    codexCooling.codexQuotaBackoffModels = ["gpt-6-sol"]
    let coolingExclusions = (try? EB.build(codexCooling))?.exclusions ?? []
    let coolingReasons = Set(coolingExclusions.map(\.reason)).subtracting(EC.Exclusion.informational).sorted()
    try check(eOutcome(codexCooling) == "empty" && coolingReasons == ["claude_pins_unverified", "quota_backoff"] &&
              eReasons(eClaude(codexCooling)) == ["claude_pins_unverified"] &&
              Set(coolingExclusions.filter { $0.provider == "codex" }.map(\.reason)) == ["quota_backoff"],
              "E-11: one cooled account, Codex only cooling, pins failed: a hold naming the pins and Codex's cooldown, never the " +
              "pin refusal (review E-1): \(eOutcome(codexCooling)) \(coolingReasons)")
    let coolingHold = ClaudeCLI.pinsHoldText("no_routable_candidate:" + coolingReasons.joined(separator: ","))
    try check(coolingHold.map { ($0.contains(ClaudeCLI.pinRepairShort) || $0.contains(ClaudeCLI.pinRepairShortKorean)) &&
                                $0.contains("quota_backoff") } == true,
              "E-11: the hold text names the repair and Codex's own reason: \(coolingHold ?? "nil")")
    // Review E-K-n1: the other half of the rule. With Codex only cooling, a request for which Claude is still admitted
    // with its cooldowns is refused with the pin sentence, as at 6ff1ab71: one uncooled account, two cooled accounts
    // (their cooldowns are per unit, after the pin exclusion) and the opus family cooled under Auto, with and without
    // a light reading and a ready local model.
    for (label, accounts, cooldown) in [("one uncooled account", 1, ECooldown.none), ("two cooled accounts", 2, .account),
                                        ("the opus family cooled", 1, .opus)] {
        for (light, ready, reading) in [(true, Bool?(true), "a light reading and a ready local model"), (false, nil, "no light reading")] {
            var input = eInput(eAuto, v2: false, accounts: accounts, cooldown: cooldown, light: light, local: ready)
            input.codexQuotaBackoffModels = ["gpt-6-sol"]
            try check(eOutcome(input) == "refused",
                      "E-11: Auto, Codex only cooling, \(label), \(reading): Claude is still admitted with its cooldowns, so the pin " +
                      "refusal as at 6ff1ab71 (review E-K-n1): \(eOutcome(input))")
        }
    }
    // E-12 (review E-2; S6-L52): the same rules while the verification has no result yet: claude_pins_verifying, never
    // quota_backoff, one account as two, and the pending hold text without the cooldown.
    let pendingPins = ClaudeCLI.verificationPendingReason
    for cooldown in [ECooldown.account, .opus] {
        let cooled = eInput(eAuto, pins: pendingPins, v2: false, cooldown: cooldown, light: false, local: nil)
        try check(eOutcome(cooled) == "routed" && eReasons(eClaude(cooled)) == ["claude_pins_verifying"],
                  "E-12: Auto, \(cooldown) cooled, verification still running: routed to Codex, every Claude exclusion " +
                  "claude_pins_verifying (\(eOutcome(cooled)) \(eReasons(eClaude(cooled))))")
        for exhausted in [false, true] {
            let one = eInput(eAuto, pins: pendingPins, v2: false, accounts: 1, cooldown: cooldown, light: false, local: nil, codexExhausted: exhausted)
            let two = eInput(eAuto, pins: pendingPins, v2: false, accounts: 2, cooldown: cooldown, light: false, local: nil, codexExhausted: exhausted)
            try check(eOutcome(one) == eOutcome(two) && eReasons(eClaude(one)) == ["claude_pins_verifying"] &&
                      eReasons(eClaude(two)) == ["claude_pins_verifying"],
                      "E-12: Auto, \(cooldown), Codex \(exhausted ? "used up" : "available"), verification still running: one account " +
                      "\(eOutcome(one)) \(eReasons(eClaude(one))), two accounts \(eOutcome(two)) \(eReasons(eClaude(two)))")
        }
    }
    let pendingNothing = eInput(eAuto, pins: pendingPins, v2: false, cooldown: .opus, light: false, local: nil, codexExhausted: true)
    let pendingReasons = Set(((try? EB.build(pendingNothing))?.exclusions ?? []).map(\.reason)).subtracting(EC.Exclusion.informational).sorted()
    let pendingHold = ClaudeCLI.pinsHoldText("no_routable_candidate:" + pendingReasons.joined(separator: ","))
    try check(eOutcome(pendingNothing) == "empty" && pendingReasons.contains("claude_pins_verifying") && pendingReasons.contains("quota_zero") &&
              !pendingReasons.contains("quota_backoff") && pendingHold.map { $0.contains("quota_zero") && !$0.contains("quota_backoff") } == true,
              "E-12: nothing can run, verification still running: the exclusions and the pending hold text name the pins and " +
              "quota_zero, never quota_backoff: \(pendingReasons) \(pendingHold ?? "nil")")
    // E-7 (nothing moves while the pins verify): the cooldown is applied where it was, and a cooled account is
    // still not probed.
    /// The cooldown's own reason, and none that a profile gets only once it is past `staticAdmission`.
    func cooledOnly(_ input: EB.Input) -> Bool {
        let reasons = eReasons(eClaude(input))
        return reasons.contains("quota_backoff") && !reasons.contains("signed_out") && !reasons.contains("model_unavailable") &&
            !reasons.contains("claude_pins_unverified") && !reasons.contains("claude_pins_verifying")
    }
    let cooledNamed = eInput(eNamed, pins: nil, cooldown: .opus, light: false, local: nil)
    try check(eOutcome(cooledNamed) == "empty" && cooledOnly(cooledNamed),
              "E-7: pins verified, the named model's family cooled: the cooldown hold (\(eOutcome(cooledNamed)) \(eReasons(eClaude(cooledNamed))))")
    let cooledAuto = eInput(eAuto, pins: nil, v2: false, cooldown: .account, light: false, local: nil)
    try check(eOutcome(cooledAuto) == "routed" && eReasons(eClaude(cooledAuto)) == ["quota_backoff"] && cooledOnly(cooledAuto),
              "E-7: pins verified, the account cooled, Auto: routed to Codex with quota_backoff (\(eOutcome(cooledAuto)) \(eReasons(eClaude(cooledAuto))))")
    try check(EB.providersToProbe(cooledAuto) == ["codex"] && EB.providersToProbe(cooledNamed).isEmpty,
              "E-7: a cooled account is still not probed: \(EB.providersToProbe(cooledAuto).sorted()) \(EB.providersToProbe(cooledNamed).sorted())")
    // The same with the sign-in and the cooled row observed (a build that was probed before the cooldown began):
    // the cooled row is never offered.
    var cooledListed = cooledNamed
    cooledListed.auth["claude"] = .subscription
    cooledListed.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["high"])]
    let listedOutput = try EB.build(cooledListed)
    try check(!listedOutput.candidates.contains(where: { ($0["model"] as? String) == "claude-opus-5-5" }) && cooledOnly(cooledListed),
              "E-7: pins verified: a cooled row is never among the candidates (\(eReasons(eClaude(cooledListed))))")
    // E-8 (what the host resolves): the providers whose pins the build must know leave one account's cooldown out.
    try check(EB.providersToProbe(cooledAuto, claudeCooldown: false) == ["codex", "claude"] &&
              EB.providersToProbe(cooledNamed, claudeCooldown: false) == ["claude"],
              "E-8: the pins are resolved for a cooled account under Auto and for a named cooled model: " +
              "\(EB.providersToProbe(cooledAuto, claudeCooldown: false).sorted()) \(EB.providersToProbe(cooledNamed, claudeCooldown: false).sorted())")
    let codexNamed = eInput("gpt-6-sol로 이 문단 다듬어 줘", pins: nil, cooldown: .account, light: false, local: nil)
    let claudeZero = eInput("클로저가 뭐야?", plan: .init(codex: 100, claude: 0), pins: nil, v2: false, cooldown: .account)
    let chatGate = eInput("클로저가 뭐야?", preference: "claude-chat", pins: nil, v2: false, cooldown: .account)
    try check(EB.providersToProbe(codexNamed, claudeCooldown: false) == ["codex"] &&
              EB.providersToProbe(claudeZero, claudeCooldown: false) == ["codex"] &&
              EB.providersToProbe(chatGate, claudeCooldown: false).isEmpty,
              "E-8: never for a Codex-named request, Claude at 0 % capacity, or a refused chat gate: " +
              "\(EB.providersToProbe(codexNamed, claudeCooldown: false).sorted()) \(EB.providersToProbe(claudeZero, claudeCooldown: false).sorted()) " +
              "\(EB.providersToProbe(chatGate, claudeCooldown: false).sorted())")
    for (label, make) in onlyClaude {
        let input = make(1, .none, nil, true, true)
        try check(EB.providersToProbe(input, claudeCooldown: false) == EB.providersToProbe(input) && EB.providersToProbe(input).contains("claude"),
                  "E-8: without a cooldown both sets are the same (\(label)): \(EB.providersToProbe(input).sorted())")
    }
    let plainAuto = eInput(eAuto, pins: nil, v2: false, cooldown: .none)
    try check(EB.providersToProbe(plainAuto, claudeCooldown: false) == EB.providersToProbe(plainAuto) &&
              EB.providersToProbe(plainAuto) == ["codex", "claude"], "E-8: without a cooldown both sets are the same (Auto)")
    // E-10 (the secondary path is unchanged): an unprobed, cooled account says nothing about a secondary's models;
    // the host leaves the secondary fields nil for it, and the named cooled model keeps its cooldown hold.
    try check(cooledNamed.claudeSecondaryPinsUnverified == nil && !cooledNamed.claudeSecondaryPinsPending &&
              eOutcome(cooledNamed) == "empty" && !eOutcome(cooledNamed).hasPrefix("secondary:"),
              "E-10: one account, the opus family cooled, primary verified, claude-opus-5-5 named: the cooldown hold, " +
              "never the secondary-pin refusal (\(eOutcome(cooledNamed)))")

    // E-9 (host wiring, main.swift): the pins are resolved for a cooled single account too, the build waits for
    // that resolution, M-1 reads only a probed inventory, and no Claude probe runs for the cooled account.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let main = try String(contentsOf: root.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    func count(_ needle: String) -> Int { main.components(separatedBy: needle).count - 1 }
    try check(count("let pinsResolution = probe.contains(\"claude\") ? Task.detached { ClaudeCLIHost.resolution() } : nil\n") == 1 &&
              count("let cooledPinsResolution = pinsResolution == nil &&\n") == 1 &&
              count("RCCNativeCatalogBuilder.providersToProbe(input, claudeCooldown: false).contains(\"claude\")\n" +
                    "        ? Task.detached { ClaudeCLIHost.resolution() } : nil\n") == 1,
              "E-9: the host resolves the pins for a cooled single account (a second task; the probe set is unchanged)")
    try check(count("if !probesDeferred, let resolution = pinsResolution ?? cooledPinsResolution {\n" +
                    "        let pins = await resolution.value\n" +
                    "        if pins.unavailable { input.claudePinsUnverified = ClaudeCLIHost.unavailableReason(pins) }\n") == 1 &&
              count("if !probesDeferred, let pinsResolution {") == 0,
              "E-9: the build reads whichever resolution ran")
    if let monitor = main.range(of: "let discoveryMonitor = Task.detached {"),
       let finished = main.range(of: "readingDeadline.discoveryFinished()", range: monitor.upperBound..<main.endIndex) {
        try check(main[monitor.upperBound..<finished.lowerBound].contains("_ = await cooledPinsResolution?.value"),
                  "E-9: discovery is finished only after the cooled account's pin resolution")
    } else {
        try check(false, "E-9: the discovery monitor is where it was")
    }
    try check(count("if pinsResolution != nil, pins.primary != nil, !pins.diagnostics.isEmpty {") == 1 &&
              count("if pins.primary != nil, !pins.diagnostics.isEmpty {") == 0,
              "E-9: the secondary-pin fields are set only for a probed Claude inventory")
    try check(count("let claudeProbe = probe.contains(\"claude\") && !multiClaude ? Task.detached {") == 1 &&
              count("let quotaProbe = probe.contains(\"claude\") && !multiClaude ? Task.detached {") == 1 &&
              count("let accountProbes = probe.contains(\"claude\") && multiClaude ? claudeDispatch.map {") == 1 &&
              count("let accountQuotaProbe = probe.contains(\"claude\") && multiClaude ? Task.detached {") == 1 &&
              count("cooledPinsResolution") == 3,
              "E-9: every Claude probe is still created under the probe set; a cooled account is not probed")
}
