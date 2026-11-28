import Foundation
import OS1Context

/// Release 8a item I (LEAD-DECISIONS-6 S6-L37, "stage 8"): a pin-guard
/// refusal (OS-1's own pin check refused the dispatched Claude CLI row before
/// any launch) is reported with its own typed reason,
/// `native_claude_pin_refused`, instead of the opaque
/// `native_pre_dispatch_failed`, which Core holds. Core re-resolves the node
/// once against a refreshed catalog, uncharged, never to the refused row; no
/// model receipt and no cooldown is written; the App and the CLI show a pin
/// sentence, when the task ran on the next candidate and when it could not.
/// Everything else that is `native_pre_dispatch_failed` stays held.
/// No process, provider or model call except node for the real Core (I-8).
private typealias IC = RCCRuntimeContract
private typealias IO = RCCNativeAttemptOutcome
private func iHasHangul(_ text: String) -> Bool { text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }

func runStage8aPinGuardRefusal(_ check: (Bool, String) throws -> Void) throws {
    // I-1, I-2: which report of a failed attempt is the pin guard's refusal inside execute().
    let opaque = IO.Report(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: IO.preDispatchFailed)
    func refusal(_ report: IO.Report = opaque, guarded: Bool = true, provider: String = "claude", dispatched: Bool = false,
                 finished: Bool = false, scope: IC.Scope = .readOnly, ordinary: Bool = true) -> Bool {
        IO.pinGuardRefusal(report, pinGuardRefused: guarded, provider: provider, dispatched: dispatched,
                           knownFinishedCandidate: finished, scope: scope, ordinaryAttempt: ordinary)
    }
    try check(refusal(), "I-1: a read-only Claude attempt the guard refused before dispatch is the typed pin refusal")
    try check(!refusal(scope: .workspaceWrite), "I-2: never a write (it has been prepared: source lease, stage)")
    try check(!refusal(dispatched: true) && !refusal(finished: true), "I-2: never a dispatched attempt or a finished candidate")
    try check(!refusal(provider: "codex"), "I-2: never another provider")
    try check(!refusal(ordinary: false), "I-2: never a continuation's or a quality correction's attempt")
    try check(!refusal(guarded: false), "I-2: never without the guard's own refusal")
    for error in [IO.verifiedConfigurationUnavailable, IO.providerQuotaRejectedBeforeExecution, IO.nativeModelUnavailable,
                  IO.authorizationRefused, IO.configurationUnavailable, IO.outcomeUncertain] {
        try check(!refusal(.init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: error)),
                  "I-2: a report typed \(error) keeps its own reason")
    }
    try check(!refusal(.init(status: .effectsUncertain, dispatchStage: .notDispatched, sideEffects: .none, error: IO.preDispatchFailed)) &&
              !refusal(.init(status: .failed, dispatchStage: .dispatched, sideEffects: .none, error: IO.preDispatchFailed)) &&
              !refusal(.init(status: .failed, dispatchStage: .notDispatched, sideEffects: .possible, error: IO.preDispatchFailed)),
              "I-2: only a failed, not-dispatched, no-effect report")
    try check(IO.claudePinRefused == "native_claude_pin_refused" && IC.nativeClaudePinRefused == IO.claudePinRefused &&
              IO.claudePinRefused != IO.nativeModelUnavailable && IO.claudePinRefused != IO.preDispatchFailed &&
              IO.claudePinRefused != IC.nativeAccountUnavailable,
              "I-3: the reason is its own: not the model refusal, not the opaque pre-dispatch failure")

    // I-3: the record's contract.
    let account = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
    let write = IC.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: account, model: "claude-opus-5-5", effort: .max,
        tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite, quotaPool: .anthropicShared,
        quotaPoolAccount: nil, allowedPaths: ["**"], configurationSHA256: String(repeating: "a", count: 64))
    var read = write; read.scope = .readOnly; read.permissionProfile = .readOnly; read.allowedPaths = []; read.tools = ["read", "execute"]
    var chat = read; chat.surface = .claudeChat; chat.tools = []
    var codex = read; codex.surface = .codex; codex.transport = .codexAppServer; codex.quotaPool = .openAICodex; codex.model = "gpt-6-sol"
    func record(_ config: IC.ExactConfig, error: String = IC.nativeClaudePinRefused, stage: IC.DispatchStage = .notDispatched,
                effects: IC.SideEffects = .none, receipt: String? = "/private/fixture/receipt.json",
                status: IC.ExecutionStatus = .failed) -> IC.ExecutionRecord {
        IC.ExecutionRecord(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            configurationSHA256: config.configurationSHA256, selectedConfig: config, acknowledgedConfig: nil, observedConfig: nil,
            status: status, output: nil, executionVerified: false, taskVerified: false, taskQuality: .unverified,
            parityState: .unverified, nativeReceipt: receipt, sideEffects: effects, usage: nil, error: error, dispatchStage: stage)
    }
    func valid(_ value: IC.ExecutionRecord) -> Bool { (try? IC.validate(value)) != nil }
    try check(valid(record(read)) && valid(record(write)) && valid(record(chat)),
              "I-3: a pin refusal is a valid record in both scopes and on the claude-chat surface")
    try check(valid(record(codex, error: IC.nativeAccountUnavailable)) && !valid(record(codex)),
              "I-3: never on a Codex row (the same record is valid there with another typed reason)")
    try check(!valid(record(read, stage: .dispatched)) && !valid(record(read, effects: .possible)) && !valid(record(read, receipt: nil)),
              "I-3: never dispatched, never with possible effects, never without a receipt")
    let wire = String(decoding: try IC.encode(record(read)), as: UTF8.self)
    try check(wire.contains(#""error":"native_claude_pin_refused""#) && wire.contains(#""dispatch_stage":"not_dispatched""#),
              "I-3: the reason is on the wire: \(wire.prefix(160))")

    // I-4: the notice of an answer that ran on the re-resolved candidate.
    func child(_ id: String, _ state: IC.ChildState, reason: String, model: String = "gpt-6-astra", local: Bool = false) -> IC.ChildSnapshot {
        var config = codex; config.model = model; config.effort = .max
        if local { config.surface = .local; config.transport = .local; config.quotaPool = .none }
        return .init(id: id, state: state, attemptID: "attempt-" + id, candidateID: "c", selectedConfig: config,
                     routingDecision: .init(routeClass: "standard", resolvedCandidateID: "c", surface: config.surface, model: model,
                                            effort: .max, quotaPool: config.quotaPool, reason: reason, quotaRemainingFraction: 0.7))
    }
    func snapshot(_ state: IC.State, _ children: [IC.ChildSnapshot], error: String? = nil) -> IC.Snapshot {
        .init(taskID: "t1", requestSHA256: String(repeating: "d", count: 64), state: state, revision: 5, children: children,
              result: nil, error: error)
    }
    let token = "re_resolved_after:native_claude_pin_refused"
    let moved = snapshot(.completed, [child("n", .completed, reason: token + ";route_reference;pool_rank_1;effort_max")])
    let korean = "Claude CLI 고정본(pin) 확인에서 처음 고른 Claude 실행이 거부돼서 다시 고른 후보(gpt-6-astra · max)로 실행했어. " +
        "거부된 실행은 모델을 실행하지 않았어. 고정본 상태는 os1 doctor에서 볼 수 있어."
    let english = "The pinned Claude CLI check refused the first-choice Claude row at dispatch, so this ran on the re-resolved " +
        "candidate (gpt-6-astra · max). The refused dispatch ran no model. os1 doctor shows the pins."
    try check(IC.claudePinReResolvedToken == token && IC.claudePinReResolvedNotice(moved, language: "ko") == korean &&
              IC.claudePinReResolvedNotice(moved, language: "en") == english,
              "I-4: an answer on the re-resolved candidate says so, naming what ran: \(IC.claudePinReResolvedNotice(moved, language: "en") ?? "nil")")
    try check(IC.claudePinReResolvedNotice(snapshot(.completed, [child("n", .completed,
                reason: "reference_review_needed;" + token + ";route_reference")]), language: "en") == english &&
              IC.claudePinReResolvedNotice(snapshot(.returnedUnverified, [child("n", .succeeded, reason: token)]), language: "en") == english,
              "I-4: the token is found behind another token, and on a returned-unverified answer")
    try check(IC.claudePinReResolvedNotice(snapshot(.completed, [child("n", .completed,
                reason: "re_resolved_after:native_model_unavailable;route_reference")]), language: "en") == nil &&
              IC.claudePinReResolvedNotice(snapshot(.completed, [child("n", .completed,
                reason: "route_reference;re_resolved_after:native_claude_pin_refused_x")]), language: "en") == nil,
              "I-4: no notice for another re-resolution reason")
    try check(IC.claudePinReResolvedNotice(snapshot(.completed, [child("n", .failed, reason: token)]), language: "en") == nil &&
              IC.claudePinReResolvedNotice(snapshot(.held, [child("n", .held, reason: token)], error: IC.nativeClaudePinRefused), language: "en") == nil,
              "I-4: no notice when the re-resolved child was not delivered, or the task is held")
    let two = snapshot(.completed, [child("a", .completed, reason: token), child("b", .completed, reason: token, model: "claude-fable-5-1"),
                                    child("c", .completed, reason: token), child("d", .completed, reason: "route_reference")])
    try check(IC.claudePinReResolvedNotice(two, language: "en")?.contains("(gpt-6-astra · max, claude-fable-5-1 · max)") == true,
              "I-4: each model that ran is named once: \(IC.claudePinReResolvedNotice(two, language: "en") ?? "nil")")

    // I-5: the hold text.
    let heldKorean = ClaudeCLI.pinRefusalHoldText(IC.nativeClaudePinRefused, language: "ko") ?? ""
    let heldEnglish = ClaudeCLI.pinRefusalHoldText(IC.nativeClaudePinRefused, language: "en") ?? ""
    try check(heldKorean.hasPrefix("지금 보낼 수 있는 모델이 없어요 · Claude CLI 고정본(pin) 확인에서") && heldKorean.contains("os1 doctor") &&
              heldEnglish.hasPrefix("No model can take this now · the pinned Claude CLI check refused") && heldEnglish.contains("os1 doctor") &&
              !iHasHangul(heldEnglish) && heldKorean != heldEnglish,
              "I-5: the hold text in both languages: \(heldKorean) / \(heldEnglish)")
    try check(ClaudeCLI.pinRefusalHoldText("native_pre_dispatch_failed", language: "en") == nil &&
              ClaudeCLI.pinRefusalHoldText("no_routable_candidate:claude_pins_unverified", language: "en") == nil &&
              ClaudeCLI.pinRefusalHoldText(nil, language: "en") == nil &&
              ClaudeCLI.pinsHoldText(IC.nativeClaudePinRefused, language: "en") == nil,
              "I-5: no other hold gets the text, and the pins hold text does not answer for this reason")
    for text in [heldKorean, heldEnglish, korean, english] {
        try check(!text.contains("No model was run") && !text.contains("아무 모델도 실행하지 않았어"),
                  "I-5: neither sentence says that no model was run (earlier nodes may have run): \(text)")
    }
    let heldObject: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64), "state": "held",
        "revision": 3, "children": [Any](), "result": NSNull(), "error": IC.nativeClaudePinRefused]
    let held = try IC.decodeSnapshot(JSONSerialization.data(withJSONObject: heldObject))
    for (language, text) in [("ko", heldKorean), ("en", heldEnglish)] {
        let lines = IC.runSummaryLines(held, language: language)
        try check(IC.holdHeadline(held, language: language) == text && lines.contains(text) &&
                  lines.last == "Preserved state: native_claude_pin_refused" && lines.firstIndex(of: text).map { $0 < lines.count - 1 } == true,
                  "I-5 (\(language)): the App headline and os1 run show the sentence, before 'Preserved state:': \(lines)")
    }
    var opaqueObject = heldObject; opaqueObject["error"] = "native_pre_dispatch_failed"
    let opaqueHeld = try IC.decodeSnapshot(JSONSerialization.data(withJSONObject: opaqueObject))
    try check(IC.holdHeadline(opaqueHeld, language: "en") == "OpenClaw task state: held · native_pre_dispatch_failed" &&
              IC.runSummaryLines(opaqueHeld, language: "en").count == 2,
              "I-5: every other pre-dispatch hold keeps its state line and no sentence")

    // I-6, I-7 (host wiring, main.swift and ClaudeCLIHost.swift).
    let main = try String(contentsOf: stage8aRoot.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    let hostSource = try String(contentsOf: stage8aRoot.appendingPathComponent("Sources/OS1/ClaudeCLIHost.swift"), encoding: .utf8)
    func count(_ text: String, _ needle: String) -> Int { text.components(separatedBy: needle).count - 1 }
    func before(_ text: String, _ first: String, _ second: String) -> Bool {
        guard let a = text.range(of: first), let b = text.range(of: second) else { return false }
        return a.lowerBound < b.lowerBound
    }
    let helper = main.components(separatedBy: "func claudeDispatchRefusal(_ reason: String,").dropFirst().first?
        .components(separatedBy: "\n}\n").first ?? ""
    try check(before(helper, #"write("os1 claude-cli: " + reason + "\n")"#, "ClaudeCLIHost.noteDispatchRefusal()") &&
              before(helper, "ClaudeCLIHost.noteDispatchRefusal()", "return OS1Error.backendBlocked(.capabilityUnavailable)") &&
              count(main, "ClaudeCLIHost.noteDispatchRefusal()") == 1,
              "I-6: every guard refusal is noted for the adapter after its reason line and before it returns")
    try check(count(hostSource, "static func noteDispatchRefusal() { lock.lock(); dispatchRefused = true; lock.unlock() }") == 1 &&
              count(hostSource, "lock.lock(); defer { dispatchRefused = false; lock.unlock() }") == 1,
              "I-6: the note is set under the lock and cleared when it is read")
    let adapter = main.components(separatedBy: "private func rccNativeAdapter(_ bytes: Data) async throws -> Data {").dropFirst().first?
        .components(separatedBy: "\nprivate func rccPersistNativeRecord(").first ?? ""
    let block = adapter.components(separatedBy: "if provider == \"claude\", t.continuation == nil, t.qualityContinuation == nil {").dropFirst().first?
        .components(separatedBy: "let timing = try RCCNativePreparationTiming(").first ?? ""
    try check(!adapter.isEmpty && count(adapter, "if provider == \"claude\", t.continuation == nil, t.qualityContinuation == nil {") == 1 &&
              before(adapter, "if boundAccount == nil {", "if provider == \"claude\", t.continuation == nil, t.qualityContinuation == nil {") &&
              before(adapter, "if provider == \"claude\", t.continuation == nil, t.qualityContinuation == nil {",
                     "let timing = try RCCNativePreparationTiming(") &&
              before(adapter, "let timing = try RCCNativePreparationTiming(", "RCCNativePreparation.collect("),
              "I-6: the adapter checks the pins after the account and before anything is prepared")
    try check(block.contains("let pins = ClaudeCLIHost.resolution()\n        if pins.unavailable {") &&
              block.contains("_ = claudeDispatchRefusal(ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: pins, rowRead: false))") &&
              block.contains("record.error = RCCRuntimeContract.nativeClaudePinRefused") &&
              block.contains("return try rccPersistNativeRecord(record, to: receipt)"),
              "I-6: with unverified or pending pins it returns the typed record with the guard's reason line, never a thrown error")
    try check(before(adapter, "        record.error = report.error\n", "if RCCNativeAttemptOutcome.pinGuardRefusal(report, pinGuardRefused: ClaudeCLIHost.takeDispatchRefusal(),") &&
              count(adapter, "RCCNativeAttemptOutcome.pinGuardRefusal(") == 1 &&
              adapter.contains("scope: t.selectedConfig.scope, ordinaryAttempt: t.continuation == nil && t.qualityContinuation == nil) {\n" +
                               "            record.error = RCCNativeAttemptOutcome.claudePinRefused"),
              "I-6: a guard refusal inside execute() is typed after the failure boundary, for an ordinary read-only attempt")
    try check(count(main, "if let pin = RCCRuntimeContract.claudePinReResolvedNotice(result, language: OS1ReplyLanguage.forRequest(prompt)) {\n" +
                    "        RuntimeActivity.emit(.routing, publicText: pin)\n        routingNotices.append(pin)") == 1,
              "I-6: the run appends the notice in the request's language")
    // I-7: no model receipt and no cooldown for the refused dispatch.
    try check(count(adapter, "ClaudeModelUnavailable.record(") == 1 &&
              before(adapter, "if let modelRefusal, let model = rejected?.refusedModel {", "ClaudeModelUnavailable.record(") &&
              !block.contains("ClaudeModelUnavailable") && !block.contains("recordClaudeBackoff") && !block.contains("recordCodexBackoff"),
              "I-7: the adapter's pin check writes no model receipt and no cooldown")
    try check(count(main, "throw claudeDispatchRefusal(") == 4,
              "I-6: the four guards of execute() are where they were")

    // I-8: end to end through the real Core.
    let request = "이 워크스페이스의 간격 규칙이 무슨 뜻이야?"
    let rerouted = try stage8aPinRun(request: request, refuse: [1])
    let reroutedSnapshot = rerouted.run.snapshot.flatMap { try? IC.decodeSnapshot($0) }
    try check(rerouted.run.state == "returned_unverified" && rerouted.tickets.count == 2 && reroutedSnapshot != nil,
              "I-8: a refused first ticket re-resolves and the answer is delivered (\(rerouted.run.summary); tickets \(rerouted.tickets))")
    if let reroutedSnapshot, rerouted.tickets.count == 2 {
        let ran = rerouted.tickets[1]
        let language = OS1ReplyLanguage.forRequest(request, outputLanguage: "auto")
        let notice = IC.claudePinReResolvedNotice(reroutedSnapshot, language: language)
        try check(language == "ko" && notice == korean.replacingOccurrences(of: "gpt-6-astra · max", with: ran) &&
                  IC.claudePinReResolvedNotice(reroutedSnapshot, language: "en") == english.replacingOccurrences(of: "gpt-6-astra · max", with: ran),
                  "I-8: Core's own snapshot gives the notice in the request's language, naming what ran (\(ran)): \(notice ?? "nil")")
        try check(IC.holdHeadline(reroutedSnapshot, language: "ko") == nil, "I-8: a delivered answer has no hold headline")
    }
    let stuck = try stage8aPinRun(request: request, refuse: "all", fresh: "only_refused")
    let stuckSnapshot = stuck.run.snapshot.flatMap { try? IC.decodeSnapshot($0) }
    try check(stuck.run.state == "held" && stuck.run.error == IC.nativeClaudePinRefused && stuck.tickets.count == 1 && stuckSnapshot != nil,
              "I-8: with no other row the task is held with the reason (\(stuck.run.summary); tickets \(stuck.tickets))")
    try check(stuckSnapshot.flatMap { IC.holdHeadline($0, language: "ko") } == heldKorean &&
              stuckSnapshot.flatMap { IC.holdHeadline($0, language: "en") } == heldEnglish &&
              stuckSnapshot.flatMap { IC.claudePinReResolvedNotice($0, language: "en") } == nil,
              "I-8: the held task's headline is the pin sentence, and it has no re-resolution notice")
    let twice = try stage8aPinRun(request: request, refuse: "all")
    try check(twice.run.state == "held" && twice.run.error == IC.nativeClaudePinRefused && twice.tickets.count == 2,
              "I-8: a second refusal holds; it is never bounced to a third row (\(twice.run.summary); tickets \(twice.tickets))")
}
