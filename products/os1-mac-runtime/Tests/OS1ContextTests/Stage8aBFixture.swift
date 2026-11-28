import Foundation
import OS1Context

/// Release 8a item B (P3-3, LEAD-DECISIONS-6 line 649; S6-L33, S6-L52): a
/// bound catalog that offers no provider row at all (only the local worker
/// row, which the law did not let answer alone) is held as an empty catalog
/// is: `no_routable_candidate:<the host's exclusion reasons>`, so the App and
/// the CLI name the pin failure and its repair, the still-running
/// verification, or the used-up usage. At 6ff1ab71 such a hold read
/// `no_dispatchable_candidate:no_candidate_in_scope` and named nothing; the
/// same state without a light reading (no local row) already got the text.
/// The builder's bytes go through the real Core (node); nothing is dispatched.
private typealias BB = RCCNativeCatalogBuilder
private typealias BC = RCCRuntimeContract
private let bAccount = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let bPinReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"

/// Auto with a light, tool-free reading (the local worker row is offered), Codex signed in with its quota used up.
/// `pins`: the host's `claudePinsUnverified` (nil: the primary verified; Claude is then signed in, its listed model's
/// quota used up too).
private func bInput(_ request: String = "이 함수를 리팩터링해 줘", pins: String?, localReady: Bool, intent: String? = nil) -> BB.Input {
    let profiles: [BB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    let now = Date()
    var value = BB.Input(taskID: "task-8a-b", requestSHA256: BC.digest(Data(request.utf8)), request: request,
        providerPreference: "auto", requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.auth = ["codex": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": bAccount]
    value.codexQuota = .init(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
                             windows: [.init(bucket: "primary", usedPercent: 100, resetsAt: now.addingTimeInterval(3600))])
    value.claudePinsUnverified = pins
    if pins == nil {
        value.auth["claude"] = .subscription
        // Every profiled Claude model is listed, so the hold of B-3 is the both-used-up case it names (review B-C-D-1).
        value.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["high"]), .init(model: "claude-opus-4-8", supportedEfforts: ["high"]),
                              .init(model: "claude-fable-5-1", supportedEfforts: ["max"]), .init(model: "claude-haiku-5-5", supportedEfforts: ["low"])]
        value.claudeQuota = .init(accountID: bAccount, observedAt: now.addingTimeInterval(-5), source: .claudeNative,
                                  windows: [.init(bucket: "weekly_all", usedPercent: 100, resetsAt: now.addingTimeInterval(3600))])
    }
    value.ownerScope = .workspaceWrite
    value.routingLaw = BC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
        reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: intent))
    value.localModel = .init(ready: localReady, at: now)
    return value
}

func runStage8aLocalOnlyHold(_ check: (Bool, String) throws -> Void) throws {
    let usedUpKorean = "지금 보낼 수 있는 모델이 없어요 · Codex·Claude 사용량이 소진됨 · 사용량이 다시 생기면 같은 요청을 다시 보내 주세요"
    let usedUpEnglish = "No model can take this now · Codex and Claude usage is used up · send the request again once usage resets"
    /// The builder's catalog for `input` (never a refusal here), through the real Core.
    func held(_ id: String, _ input: BB.Input) throws -> (run: Stage8aRun, snapshot: BC.Snapshot?) {
        let output = try BB.build(input)
        let provider = output.candidates.filter { ($0["surface"] as? String) != "local" }
        try check(output.candidates.count == 1 && provider.isEmpty,
                  "\(id): the builder's catalog offers the local worker row and no provider row " +
                  "(\(output.candidates.count) candidates, \(provider.count) provider rows)")
        let host = try stage8aHostBytes(input)
        try check(host.refusal == nil, "\(id): the host prints a catalog, not a refusal (\(host.refusal ?? "catalog"))")
        let run = try stage8aBindRun(input, host.data)
        let snapshot = run.snapshot.flatMap { try? BC.decodeSnapshot($0) }
        try check(snapshot != nil && snapshot?.state == .held && snapshot?.error == run.error, "\(id): Core's final snapshot decodes (\(run.summary))")
        return (run, snapshot)
    }
    // B-1: the pins failed; B-4: the same with the local model ready (the law does not let the local row answer
    // this request alone, so nothing may run either).
    for (id, ready) in [("B-1", false), ("B-4", true)] {
        let failed = try held(id, bInput(pins: bPinReason, localReady: ready))
        try check(failed.run.state == "held" && failed.run.error == "no_routable_candidate:claude_pins_unverified,quota_zero" &&
                  failed.run.executes == 0 && failed.run.refusalKind == nil,
                  "\(id): Core holds the local-only catalog with the host's exclusion reasons (\(failed.run.summary))")
        for (language, repair) in [("ko", ClaudeCLI.pinRepairShortKorean), ("en", ClaudeCLI.pinRepairShort)] {
            let text = failed.snapshot.flatMap { BC.holdHeadline($0, language: language) } ?? ""
            try check(!text.isEmpty && text == ClaudeCLI.pinsHoldText(failed.run.error, language: language) && text.contains(repair) &&
                      text.contains("quota_zero"),
                      "\(id) (\(language)): the headline is the pins hold text with its repair and Codex's own reason: \(text)")
            try check(!text.contains("used up") && !text.contains("소진") && !text.lowercased().contains("sign in") && !text.contains("로그인"),
                      "\(id) (\(language)): never 'usage used up', never a sign-in: \(text)")
            let lines = failed.snapshot.map { BC.runSummaryLines($0, language: language) } ?? []
            try check(lines.contains(text) && lines.last == "Preserved state: no_routable_candidate:claude_pins_unverified,quota_zero",
                      "\(id) (\(language)): os1 run prints the same text before 'Preserved state:': \(lines)")
        }
    }
    // B-2: the verification has no result yet.
    let pending = try held("B-2", bInput(pins: ClaudeCLI.verificationPendingReason, localReady: false))
    try check(pending.run.state == "held" && pending.run.error == "no_routable_candidate:claude_pins_verifying,quota_zero" && pending.run.executes == 0,
              "B-2: a verification still running holds with its own reason (\(pending.run.summary))")
    for (language, words, repair) in [("ko", "아직 검증하는 중", ClaudeCLI.pinRepairShortKorean), ("en", "still being verified", ClaudeCLI.pinRepairShort)] {
        let text = pending.snapshot.flatMap { BC.holdHeadline($0, language: language) } ?? ""
        try check(text.contains(words) && !text.contains(repair) && text.contains("quota_zero") &&
                  text == ClaudeCLI.pinsHoldText(pending.run.error, language: language),
                  "B-2 (\(language)): the still-being-verified text, no repair: \(text)")
    }
    // B-3: no pin problem at all: both providers' usage is used up.
    let usedUp = try held("B-3", bInput(pins: nil, localReady: false))
    let reasons = (usedUp.run.error ?? "").dropFirst("no_routable_candidate:".count).split(separator: ",").map(String.init)
    try check(usedUp.run.state == "held" && (usedUp.run.error ?? "").hasPrefix("no_routable_candidate:") && reasons.contains("quota_zero") &&
              Set(reasons).subtracting(BC.Exclusion.informational) == ["quota_zero"] &&
              !reasons.contains(where: { $0.hasPrefix("claude_pins") }) && usedUp.run.executes == 0,
              "B-3: used-up usage holds as an empty catalog does (\(usedUp.run.summary))")
    try check(usedUp.snapshot.flatMap { BC.holdHeadline($0, language: "ko") } == usedUpKorean &&
              usedUp.snapshot.flatMap { BC.holdHeadline($0, language: "en") } == usedUpEnglish,
              "B-3: the headline is the usage-used-up text in the request's language: " +
              "\(usedUp.snapshot.flatMap { BC.holdHeadline($0, language: "ko") } ?? "nil")")
    // B-7 (review B-C-D-1): the usage-used-up headline only when every reason that explains the hold is used-up usage;
    // a named constraint beside it, or a signed-out account beside it, has its own neutral text (review B-C-n2/n3); any
    // other mix the state line.
    func headline(_ error: String, _ language: String) throws -> String? {
        let object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64), "state": "held",
                                     "revision": 3, "children": [Any](), "result": NSNull(), "error": error]
        return BC.holdHeadline(try BC.decodeSnapshot(JSONSerialization.data(withJSONObject: object)), language: language)
    }
    let namedKorean = "지금 지정한 조건으로는 보낼 수 없어요 · 해당 모델의 사용량이 소진됨 · 사용량이 리셋되면 다시 보내거나 조건을 바꿔 주세요"
    let namedEnglish = "Nothing that matches what you named can take this now · its usage is used up · send it again once usage resets, or change what you named"
    let signedOutKorean = "지금 보낼 수 있는 모델이 없어요 · 사용량이 소진되었거나 로그인이 풀린 계정이 있음 · OS-1의 계정 화면을 확인해 주세요"
    let signedOutEnglish = "No model can take this now · an account is out of usage or signed out · check OS-1's accounts"
    let matrix: [(reasons: String, korean: String?, english: String?)] = [
        ("quota_zero", usedUpKorean, usedUpEnglish), ("quota_evidence_expired,quota_zero", usedUpKorean, usedUpEnglish),
        ("quota_zero,unprofiled_native_model", usedUpKorean, usedUpEnglish),
        ("explicit_constraint_unavailable,quota_zero", namedKorean, namedEnglish),
        ("quota_zero,signed_out", signedOutKorean, signedOutEnglish), ("quota_zero,signed_out,unclassified_model", signedOutKorean, signedOutEnglish),
        ("explicit_constraint_unavailable,quota_zero,signed_out", nil, nil), ("model_unavailable,quota_zero", nil, nil),
        ("quota_evidence_expired", nil, nil), ("quota_backoff,quota_zero", nil, nil)]
    for row in matrix {
        let error = "no_routable_candidate:" + row.reasons
        let korean = try headline(error, "ko"), english = try headline(error, "en")
        try check(korean == (row.korean ?? "OpenClaw 작업 상태: held · " + error) && english == (row.english ?? "OpenClaw task state: held · " + error),
                  "B-7: \(row.reasons): \(korean ?? "nil") / \(english ?? "nil")")
    }
    // B-7 through the real Core (the review's case): Auto, a light reading, Claude signed out, Codex's usage used up.
    var signedOutInput = bInput(pins: nil, localReady: true)
    signedOutInput.auth["claude"] = .signedOut
    let mixed = try held("B-7", signedOutInput)
    try check(mixed.run.error == "no_routable_candidate:quota_zero,signed_out" && mixed.run.executes == 0 &&
              mixed.snapshot.flatMap { BC.holdHeadline($0, language: "ko") } == signedOutKorean &&
              mixed.snapshot.flatMap { BC.holdHeadline($0, language: "en") } == signedOutEnglish,
              "B-7: Claude signed out beside Codex's used-up usage is said as it is, never 'usage used up' for both (\(mixed.run.summary))")
    // B-6 (guard): what Core answers without a model keeps its local answer on the same catalog shape.
    let checkIn = bInput("잘 돼?", pins: bPinReason, localReady: true, intent: "check_in")
    let answered = try stage8aBindRun(checkIn, try stage8aHostBytes(checkIn).data)
    try check(answered.state == "returned_unverified" && answered.output == "응, 지금 OS-1 로컬 요청·응답 경로는 살아 있어." && answered.executes == 0 &&
              answered.error == nil,
              "B-6: a check-in is still answered locally on a local-only catalog (\(answered.summary))")
}
