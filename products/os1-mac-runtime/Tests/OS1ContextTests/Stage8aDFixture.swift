import Foundation
import OS1Context

/// Release 8a item D (PR2-9, LEAD-DECISIONS-6 line 513; S6-L17 and S6-L34
/// kept): a pins refusal met at a catalog refresh after an attempt of the
/// task reached a model is held with a refresh-time sentence, which names the
/// same pin facts and repair and what did not run, and never says that no
/// model was run; its receipt note does not say "no model was called" either.
/// The host cannot know which applies (it is given the task only), so it
/// supplies both sentences and Core picks. At 6ff1ab71 the bind-time sentence
/// ("No model was run") and note were reused after earlier nodes had run, and
/// the continuation refresh held with a bare code. A refusal met before
/// anything reached a model keeps the bind-time sentence: it is true there.
/// No process, provider or model call except node for the real Core (D-5).
private typealias DB = RCCNativeCatalogBuilder
private typealias DC = RCCRuntimeContract
private let dPinReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"
private let dSecondary = "claude pin 2.1.325: version not verified"

/// A Claude-tile request while the pins do not verify (`pins`), or, with `secondary`, one naming a model while
/// the primary verified and a secondary did not (`pending`: its run was only aborted).
private func dInput(_ request: String, pins: String? = dPinReason, secondary: Bool = false, pending: Bool = false) -> DB.Input {
    let profiles: [DB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    var value = DB.Input(taskID: "task-8a-d", requestSHA256: DC.digest(Data(request.utf8)), request: request,
        providerPreference: secondary ? "auto" : "claude", requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: Date(), showCodex: true, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.auth = ["codex": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": "0a1b2c3d-1111-4a4d-8b24-00000000000a"]
    if secondary {
        value.auth["claude"] = .subscription
        value.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["high"])]
        value.claudeSecondaryPinsUnverified = dSecondary
        value.claudeSecondaryPinsPending = pending
    } else {
        value.claudePinsUnverified = pins
    }
    return value
}

func runStage8aRefusalAtRefresh(_ check: (Bool, String) throws -> Void) throws {
    let korean = "이 문단 다듬어 줘", english = "Polish this paragraph"
    /// The four refusals: (label, bind-time sentence, refresh-time sentence, what both must name, their shared
    /// ending) for a request in `language`.
    func variants(_ request: String, _ language: String) -> [(label: String, bind: String, after: String, names: [String], ending: String)] {
        let failed = dInput(request), pending = dInput(request, pins: ClaudeCLI.verificationPendingReason)
        let secondary = dInput(request, secondary: true), secondaryPending = dInput(request, secondary: true, pending: true)
        let again = language == "ko" ? "다음 요청에서 다시 확인해." : "The next request checks again."
        return [
            ("pins failed", DB.claudePinsUnverifiedMessage(failed, outputLanguage: "auto"),
             DB.claudePinsUnverifiedMessage(failed, afterDispatch: true, outputLanguage: "auto"), [dPinReason],
             (language == "ko" ? "(os1 doctor에 방법이 있어). 사유: " : "(os1 doctor names the repair). Reason: ") + dPinReason),
            ("pins still being verified", DB.claudePinsUnverifiedMessage(pending, outputLanguage: "auto"),
             DB.claudePinsUnverifiedMessage(pending, afterDispatch: true, outputLanguage: "auto"), [], again),
            ("secondary failed", DB.claudeSecondaryPinMessage(secondary, model: "claude-haiku-5-5", outputLanguage: "auto"),
             DB.claudeSecondaryPinMessage(secondary, model: "claude-haiku-5-5", afterDispatch: true, outputLanguage: "auto"),
             [dSecondary, "claude-haiku-5-5"], language == "ko" ? "복구 방법은 os1 doctor에 있어." : "os1 doctor names the repair."),
            ("secondary still being verified", DB.claudeSecondaryPinMessage(secondaryPending, model: "claude-haiku-5-5", outputLanguage: "auto"),
             DB.claudeSecondaryPinMessage(secondaryPending, model: "claude-haiku-5-5", afterDispatch: true, outputLanguage: "auto"),
             [dSecondary, "claude-haiku-5-5"], again)]
    }
    // D-1: the refresh-time sentences, in both languages.
    for (request, language) in [(korean, "ko"), (english, "en")] {
        let noModel = language == "ko" ? "아무 모델도 실행하지 않았어" : "No model was run"
        let ranBefore = language == "ko" ? "이미 실행된 단계" : "already ran"
        let other = language == "ko" ? "No model was run" : "아무 모델도 실행하지 않았어"
        for variant in variants(request, language) {
            try check(variant.bind.contains(noModel) && !variant.bind.contains(ranBefore) && variant.bind.hasSuffix(variant.ending),
                      "D-1 (\(language), \(variant.label)): the bind-time sentence still says that no model was run: \(variant.bind)")
            try check(!variant.after.contains(noModel) && !variant.after.contains(other) && variant.after.contains(ranBefore) &&
                      variant.after != variant.bind,
                      "D-1 (\(language), \(variant.label)): the refresh-time sentence never says that no model was run and says what " +
                      "already ran: \(variant.after)")
            try check(variant.names.allSatisfy { variant.after.contains($0) } && variant.after.hasSuffix(variant.ending),
                      "D-1 (\(language), \(variant.label)): it names the same pin facts and ends as the bind-time sentence does: \(variant.after)")
            try check(variant.after.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) == (language == "ko"),
                      "D-1 (\(language), \(variant.label)): it is written in the request's language: \(variant.after)")
            if variant.label.hasPrefix("secondary") {
                try check(!variant.after.contains("because") && !variant.after.contains("때문"),
                          "D-1 (\(language), \(variant.label)): the two facts stay unlinked: \(variant.after)")
            }
        }
    }
    // D-2: the longer sentence can never make a refusal invalid (Core accepts at most 2,048 UTF-8 bytes).
    let longReason = (1...4).map { "claude pin 2.1.\($0): " + String(repeating: "진단 x", count: 150) }.joined(separator: "; ")
    for request in [korean, english] {
        let bounded = DB.claudePinsUnverifiedMessage(dInput(request, pins: longReason), afterDispatch: true, outputLanguage: "auto")
        try check(longReason.utf8.count > 2_048 && bounded.utf8.count <= 2_048 && bounded.hasSuffix("…") &&
                  String(data: Data(bounded.utf8), encoding: .utf8) == bounded,
                  "D-2: a refresh-time sentence with a long reason is cut to at most 2,048 UTF-8 bytes on a character boundary " +
                  "(\(bounded.utf8.count) bytes)")
        var secondary = dInput(request, secondary: true)
        secondary.claudeSecondaryPinsUnverified = longReason
        let boundedSecondary = DB.claudeSecondaryPinMessage(secondary, model: "claude-haiku-5-5", afterDispatch: true, outputLanguage: "auto")
        try check(boundedSecondary.utf8.count <= 2_048 && boundedSecondary.hasSuffix("…"),
                  "D-2: the secondary variant is bounded the same way (\(boundedSecondary.utf8.count) bytes)")
    }
    let short = DB.claudePinsUnverifiedMessage(dInput(english), afterDispatch: true, outputLanguage: "auto")
    try check(short.utf8.count < 2_048 && !short.hasSuffix("…"), "D-2: a sentence within the bound is not cut")
    // D-3: the host's bytes carry the second sentence under its own key, and nothing else changes.
    let plain = try DB.catalogRefusalData(kind: "claude_pins_unverified", message: "BIND")
    let both = try DB.catalogRefusalData(kind: "claude_pins_unverified", message: "BIND", afterDispatch: "AFTER")
    try check(String(decoding: plain, as: UTF8.self) == #"{"catalog_refusal":{"kind":"claude_pins_unverified","message":"BIND","schema":1}}"#,
              "D-3: without a refresh-time sentence the bytes are 6ff1ab71's: \(String(decoding: plain, as: UTF8.self))")
    try check(String(decoding: both, as: UTF8.self) ==
              #"{"catalog_refusal":{"kind":"claude_pins_unverified","message":"BIND","message_after_dispatch":"AFTER","schema":1}}"#,
              "D-3: the refresh-time sentence travels as message_after_dispatch: \(String(decoding: both, as: UTF8.self))")
    // D-4 (host, main.swift): every pins refusal the host prints carries both sentences.
    let main = try String(contentsOf: stage8aRoot.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    func count(_ needle: String) -> Int { main.components(separatedBy: needle).count - 1 }
    try check(count("zeroModel: RCCCatalogRefusal.pinsZeroModel(input))\n" +
                    "            .afterDispatch(RCCNativeCatalogBuilder.claudePinsUnverifiedMessage(input, afterDispatch: true))\n") == 2 &&
              count("message: RCCNativeCatalogBuilder.claudeSecondaryPinMessage(input, model: model))\n" +
                    "            .afterDispatch(RCCNativeCatalogBuilder.claudeSecondaryPinMessage(input, model: model, afterDispatch: true))\n") == 1 &&
              count(".afterDispatch(RCCNativeCatalogBuilder.") == 3,
              "D-4: the three pins refusals of the host carry their refresh-time sentence")
    try check(count("return try RCCNativeCatalogBuilder.catalogRefusalData(kind: kind, message: message, zeroModel: facts,\n" +
                    "                                                              afterDispatch: messageAfterDispatch)") == 1 &&
              count("func afterDispatch(_ message: String) -> RCCCatalogRefusal { var copy = self; copy.messageAfterDispatch = message; return copy }") == 1,
              "D-4: the refusal the host prints passes the refresh-time sentence on")

    // D-5: end to end through the real Core, with the host's bytes for a failed pin under the Claude tile.
    let tile = dInput(korean)
    let bindSentence = DB.claudePinsUnverifiedMessage(tile, outputLanguage: "auto")
    let afterSentence = DB.claudePinsUnverifiedMessage(tile, afterDispatch: true, outputLanguage: "auto")
    let bytes = try DB.catalogRefusalData(kind: "claude_pins_unverified", message: bindSentence, afterDispatch: afterSentence)
    let afterA = try stage8aRefreshRun(request: korean, refusal: bytes, afterExecuted: 1)
    let afterSnapshot = afterA.run.snapshot.flatMap { try? DC.decodeSnapshot($0) }
    try check(afterA.run.state == "held" && afterA.run.error == "catalog_failed" && afterA.executed == ["a"] &&
              afterA.run.refusalKind == "claude_pins_unverified" && afterA.run.refusalMessage == afterSentence && afterA.refusalKeys == "kind,message",
              "D-5: refused after node a ran: held with the refresh-time sentence, the public refusal still {kind, message} " +
              "(\(afterA.run.summary); executed \(afterA.executed); \(afterA.run.refusalMessage ?? "nil"))")
    try check(afterSnapshot?.refusal?.message == afterSentence && afterSnapshot.flatMap { DC.ownerRefusalText($0) } == afterSentence &&
              afterSnapshot.map { DC.refusalReceiptNote($0, language: "en") } == "Remaining steps not run · task held" &&
              afterSnapshot.map { DC.refusalReceiptNote($0, language: "ko") } == "남은 단계는 실행하지 않음 · 작업 보류됨",
              "D-5: the decoded snapshot shows the refresh-time sentence and a note that does not say 'no model was called' " +
              "(\(afterSnapshot.map { DC.refusalReceiptNote($0, language: "en") } ?? "the snapshot did not decode"))")
    let first = try stage8aRefreshRun(request: korean, refusal: bytes, afterExecuted: nil)
    let firstSnapshot = first.run.snapshot.flatMap { try? DC.decodeSnapshot($0) }
    try check(first.run.state == "held" && first.run.error == "catalog_failed" && first.executed.isEmpty &&
              first.run.refusalMessage == bindSentence && first.refusalKeys == "kind,message",
              "D-5: refused at the first refresh (nothing ran): the bind-time sentence (\(first.run.summary); \(first.run.refusalMessage ?? "nil"))")
    try check(firstSnapshot.map { DC.refusalReceiptNote($0, language: "en") } == "No model was called · task held" &&
              firstSnapshot.map { DC.refusalReceiptNote($0, language: "ko") } == "모델 호출 없음 · 작업 보류됨",
              "D-5: with no attempt the note still says that no model was called")
    // An older host (no refresh-time sentence) keeps 6ff1ab71's behaviour after node a.
    let older = try stage8aRefreshRun(request: korean, refusal: try DB.catalogRefusalData(kind: "claude_pins_unverified", message: bindSentence),
                                      afterExecuted: 1)
    try check(older.run.state == "held" && older.run.error == "catalog_failed" && older.run.refusalMessage == bindSentence && older.executed == ["a"],
              "D-5: a refusal without a refresh-time sentence holds with its only sentence (\(older.run.summary))")

    // D-6: the receipt note decides on the task's attempts (built from Core's own snapshot of the task above).
    func withUsage(_ data: Data?, _ edit: (inout [String: Any]) -> Void) -> DC.Snapshot? {
        guard let data, var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        edit(&object)
        return (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? DC.decodeSnapshot($0) }
    }
    func attempts(_ native: Int, _ local: Int) -> (inout [String: Any]) -> Void {
        { object in
            guard var usage = object["resource_usage"] as? [String: Any] else { return }
            usage["native_attempts"] = native; usage["local_worker_attempts"] = local
            object["resource_usage"] = usage
        }
    }
    let oneNative = withUsage(first.run.snapshot, attempts(1, 0)), oneLocal = withUsage(first.run.snapshot, attempts(0, 1))
    let none = withUsage(first.run.snapshot, attempts(0, 0)), noUsage = withUsage(first.run.snapshot) { $0["resource_usage"] = nil }
    try check(firstSnapshot?.resourceUsage != nil && oneNative != nil && oneLocal != nil && none != nil && noUsage != nil && noUsage?.resourceUsage == nil,
              "D-6: Core's snapshot carries its resource usage and the edited copies decode")
    for (language, held, remaining) in [("ko", "모델 호출 없음 · 작업 보류됨", "남은 단계는 실행하지 않음 · 작업 보류됨"),
                                        ("en", "No model was called · task held", "Remaining steps not run · task held")] {
        try check(oneNative.map { DC.refusalReceiptNote($0, language: language) } == remaining &&
                  oneLocal.map { DC.refusalReceiptNote($0, language: language) } == remaining,
                  "D-6 (\(language)): after a native or a local worker attempt the note says what did not run")
        try check(none.map { DC.refusalReceiptNote($0, language: language) } == held &&
                  noUsage.map { DC.refusalReceiptNote($0, language: language) } == held,
                  "D-6 (\(language)): without an attempt, or without recorded usage, the note is the old one")
    }
    let unresolved: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64), "state": "failed",
        "revision": 3, "children": [Any](), "result": NSNull(), "error": "intent_unresolved",
        "refusal": ["kind": "intent_unresolved", "message": "fixture sentence"]]
    let unresolvedSnapshot = try DC.decodeSnapshot(JSONSerialization.data(withJSONObject: unresolved))
    try check(DC.refusalReceiptNote(unresolvedSnapshot, language: "en") == "No model was called · no usage · not retried" &&
              DC.refusalReceiptNote(unresolvedSnapshot, language: "ko") == "모델 호출 없음 · 사용량 없음 · 다시 시도하지 않음",
              "D-6: an unresolved reading keeps its own note")
}
