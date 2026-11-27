import Darwin
import Foundation
import OS1Context

/// Release 8a item A (LEAD-DECISIONS-6 S6-L44 item 6 and L15-A2-1; owner rule
/// 2026-11-10): OS-1's own words about a task that did not complete (the hold
/// headline, the pins hold text, the receipt note of a refusal, the partial
/// label, the transport sentence) are written in the language of the request,
/// decided by the one existing rule (`OS1ReplyLanguage.forRequest`, then
/// `pick`), never in the interface language. At 6ff1ab71 the App wrote them
/// in its interface language and the transport sentence was English only.
/// Every check runs with the interface pinned to Korean and to English and
/// must give the same result: a text that still followed the interface would
/// differ under one of the two. No process, provider or model call.
/// A-12 (at the rebase onto 72f871b2) applies the rule to the correction refusal sentences, each called with an
/// explicit response language; the harness pins the process's own to auto (FIXES-8A-R.md D4).
private typealias AC = RCCRuntimeContract

/// Runs `body` with the interface pinned to Korean, then to English (the fixture override), and restores the
/// ambient pin.
private func aUnderBothInterfaces(_ body: (String) throws -> Void) rethrows {
    let ambient = ProcessInfo.processInfo.environment["OS1_INTERFACE_LANGUAGE"]
    defer {
        if let ambient { setenv("OS1_INTERFACE_LANGUAGE", ambient, 1) } else { unsetenv("OS1_INTERFACE_LANGUAGE") }
        OS1Localization.invalidate()
    }
    for interface in ["ko", "en"] {
        setenv("OS1_INTERFACE_LANGUAGE", interface, 1); OS1Localization.invalidate()
        try body(interface)
    }
}
private func aSnapshot(_ state: String, _ error: String?, refusal: (kind: String, message: String)? = nil) throws -> AC.Snapshot {
    var object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64),
        "state": state, "revision": 3, "children": [Any](), "result": NSNull(), "error": error.map { $0 as Any } ?? NSNull()]
    if let refusal { object["refusal"] = ["kind": refusal.kind, "message": refusal.message] }
    return try AC.decodeSnapshot(JSONSerialization.data(withJSONObject: object))
}
private func aHasHangul(_ text: String) -> Bool { text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }

func runStage8aHoldLanguage(_ check: (Bool, String) throws -> Void) throws {
    let failedPins = "no_routable_candidate:quota_zero,claude_pins_unverified"
    let verifyingPins = "no_routable_candidate:quota_zero,claude_pins_verifying"
    let usedUpKorean = "지금 보낼 수 있는 모델이 없어요 · Codex·Claude 사용량이 소진됨 · 사용량이 다시 생기면 같은 요청을 다시 보내 주세요"
    let usedUpEnglish = "No model can take this now · Codex and Claude usage is used up · send the request again once usage resets"
    let chatGPTKorean = "일반 ChatGPT 경로 연결 불가 · 원래 요청과 작업 분기는 보존됨"
    let chatGPTEnglish = "Ordinary ChatGPT route unavailable · original request and task branches preserved"
    let transportEnglish = "OpenClaw task connection unavailable (fixture_code); request preserved; no alternate route"

    try aUnderBothInterfaces { interface in
        let tag = "interface \(interface)"
        // A-1: the pins hold text of failed pins.
        let failedKorean = ClaudeCLI.pinsHoldText(failedPins, language: "ko") ?? "", failedEnglish = ClaudeCLI.pinsHoldText(failedPins, language: "en") ?? ""
        try check(failedKorean.contains("지금 보낼 수 있는 모델이 없어요") && failedKorean.contains(ClaudeCLI.pinRepairShortKorean) &&
                  !failedKorean.contains("No model can take") && failedKorean.contains("quota_zero"),
                  "A-1 (\(tag)): the failed-pins hold in Korean names the Korean repair: \(failedKorean)")
        try check(failedEnglish.contains("No model can take this now") && failedEnglish.contains(ClaudeCLI.pinRepairShort) &&
                  !aHasHangul(failedEnglish) && failedEnglish.contains("quota_zero"),
                  "A-1 (\(tag)): the failed-pins hold in English has no Korean: \(failedEnglish)")
        // A-2: the same while the verification has no result yet.
        let verifyingKorean = ClaudeCLI.pinsHoldText(verifyingPins, language: "ko") ?? "", verifyingEnglish = ClaudeCLI.pinsHoldText(verifyingPins, language: "en") ?? ""
        try check(verifyingKorean.contains("아직 검증하는 중") && !verifyingKorean.contains(ClaudeCLI.pinRepairShortKorean) &&
                  !verifyingKorean.contains("still being verified") && verifyingKorean.contains("quota_zero"),
                  "A-2 (\(tag)): the still-verifying hold in Korean: \(verifyingKorean)")
        try check(verifyingEnglish.contains("still being verified") && !verifyingEnglish.contains(ClaudeCLI.pinRepairShort) &&
                  !aHasHangul(verifyingEnglish) && verifyingEnglish.contains("quota_zero"),
                  "A-2 (\(tag)): the still-verifying hold in English: \(verifyingEnglish)")
        try check(ClaudeCLI.pinsHoldText(failedPins) == ClaudeCLI.pinsHoldText(failedPins, language: interface) &&
                  ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero", language: "ko") == nil,
                  "A-1 (\(tag)): without a language it is the interface language, as before; other holds keep their own text")
        // A-3: the hold headline of every branch.
        let quota = try aSnapshot("held", "no_routable_candidate:quota_zero")
        let chatGPT = try aSnapshot("held", "explicit_route_surface_unavailable:chatgpt")
        let signedOut = try aSnapshot("held", "no_routable_candidate:signed_out")
        let pins = try aSnapshot("held", failedPins)
        let refused = try aSnapshot("held", "catalog_failed", refusal: ("claude_pins_unverified", "fixture refusal sentence · 문장"))
        try check(AC.holdHeadline(quota, language: "ko") == usedUpKorean && AC.holdHeadline(quota, language: "en") == usedUpEnglish,
                  "A-3 (\(tag)): the usage-used-up headline in the asked language: \(AC.holdHeadline(quota, language: "ko") ?? "nil") / " +
                  "\(AC.holdHeadline(quota, language: "en") ?? "nil")")
        try check(AC.holdHeadline(chatGPT, language: "ko") == chatGPTKorean && AC.holdHeadline(chatGPT, language: "en") == chatGPTEnglish,
                  "A-3 (\(tag)): the ChatGPT-route headline in the asked language")
        try check(AC.holdHeadline(signedOut, language: "ko") == "OpenClaw 작업 상태: held · no_routable_candidate:signed_out" &&
                  AC.holdHeadline(signedOut, language: "en") == "OpenClaw task state: held · no_routable_candidate:signed_out",
                  "A-3 (\(tag)): the state line in the asked language: \(AC.holdHeadline(signedOut, language: "ko") ?? "nil")")
        try check(AC.holdHeadline(pins, language: "ko") == failedKorean && AC.holdHeadline(pins, language: "en") == failedEnglish && !failedKorean.isEmpty,
                  "A-3 (\(tag)): a pins hold's headline is the pins hold text in the asked language")
        try check(AC.holdHeadline(refused, language: "ko") == "fixture refusal sentence · 문장" &&
                  AC.holdHeadline(refused, language: "en") == "fixture refusal sentence · 문장",
                  "A-3 (\(tag)): a refusal's own sentence is returned unchanged")
        try check(AC.holdHeadline(quota) == AC.holdHeadline(quota, language: interface) &&
                  AC.holdHeadline(signedOut) == AC.holdHeadline(signedOut, language: interface),
                  "A-3 (\(tag)): without a language it is the interface language, as before")
        // Item C's own hold (C-8; checked here because the shared headline exists from this item on). Review B-C-D-1:
        // the named constraint's own text (neutral words, review B-C-n2), never "Codex and Claude usage is used up" (Codex
        // was left out by the owner's choice).
        let named = try aSnapshot("held", "no_routable_candidate:explicit_constraint_unavailable,quota_zero")
        try check(AC.holdHeadline(named, language: OS1ReplyLanguage.forRequest("claude-opus-5-5로 이 문단 다듬어 줘", outputLanguage: "auto")) ==
                  "지금 지정한 조건으로는 보낼 수 없어요 · 해당 모델의 사용량이 소진됨 · 사용량이 리셋되면 다시 보내거나 조건을 바꿔 주세요" &&
                  AC.holdHeadline(named, language: "en") ==
                  "Nothing that matches what you named can take this now · its usage is used up · send it again once usage resets, or change what you named",
                  "A-3 / C-8 (\(tag)): a named model whose quota is used up gets the named constraint's own headline (review B-C-D-1, B-C-n2): " +
                  "\(AC.holdHeadline(named, language: "ko") ?? "nil")")
        // A-4: the receipt note under a refusal.
        let unresolved = try aSnapshot("failed", "intent_unresolved", refusal: ("intent_unresolved", "fixture sentence"))
        try check(AC.refusalReceiptNote(unresolved, language: "ko") == "모델 호출 없음 · 사용량 없음 · 다시 시도하지 않음" &&
                  AC.refusalReceiptNote(unresolved, language: "en") == "No model was called · no usage · not retried",
                  "A-4 (\(tag)): the note of an unresolved reading in the asked language")
        try check(AC.refusalReceiptNote(refused, language: "ko") == "모델 호출 없음 · 작업 보류됨" &&
                  AC.refusalReceiptNote(refused, language: "en") == "No model was called · task held" &&
                  AC.refusalReceiptNote(refused) == AC.refusalReceiptNote(refused, language: interface),
                  "A-4 (\(tag)): the note of a held refusal in the asked language")
        // A-5: the CLI summary lines and the partial label.
        for (language, pinsText, note) in [("ko", failedKorean, "모델 호출 없음 · 작업 보류됨"), ("en", failedEnglish, "No model was called · task held")] {
            let held = AC.runSummaryLines(pins, language: language)
            try check(held.contains(pinsText) && held.last == "Preserved state: " + failedPins &&
                      held.firstIndex(of: pinsText).map { $0 < held.count - 1 } == true,
                      "A-5 (\(tag), \(language)): os1 run prints the pins text in the request's language before 'Preserved state:': \(held)")
            let refusal = AC.runSummaryLines(refused, language: language)
            try check(refusal.firstIndex(of: "fixture refusal sentence · 문장").map { refusal[$0 + 1] == note } == true &&
                      refusal.last == "Preserved state: catalog_failed",
                      "A-5 (\(tag), \(language)): a refusal's receipt note is in the request's language: \(refusal)")
            try check(held.contains("\n[OpenClaw task held · execution/quality/reference parity recorded separately]"),
                      "A-5 (\(tag), \(language)): the fixed status line stays as it is")
        }
        let coverage = AC.PartialCoverage(completedNodeIDs: ["n1"], unresolvedNodeIDs: ["n2"])
        try check(coverage.label(language: "ko") == "부분 결과 · 완료 1/2 · 미해결: n2" &&
                  coverage.label(language: "en") == "Partial result · completed 1/2 · unresolved: n2" &&
                  coverage.label() == coverage.label(language: interface),
                  "A-5 (\(tag)): the partial label in the asked language: \(coverage.label(language: "ko")) / \(coverage.label(language: "en"))")
        let requestSHA = String(repeating: "d", count: 64)
        let partial = AC.Snapshot(taskID: "t1", requestSHA256: requestSHA, state: .failed, revision: 9,
            children: [.init(id: "n1", state: .completed, attemptID: "attempt-n1", candidateID: nil, instruction: "Return 2", dependencies: []),
                       .init(id: "n2", state: .failed, attemptID: "attempt-n2", candidateID: nil, instruction: "Return 4", dependencies: ["n1"])],
            result: .init(output: "n1: 2", executionVerified: true, taskVerified: false, parityState: .unverified,
                nativeReceipt: "/private/fixture/partial-receipt.json", taskQuality: .executionOnly,
                partial: .init(coverage: coverage, parent: .init(taskID: "t1", requestSHA256: requestSHA, revision: 8),
                    nodes: [.init(nodeID: "n1", attemptID: "attempt-n1", outputSHA256: AC.digest(Data("2".utf8)))])),
            error: "verified_not_dispatched_retry_exhausted")
        try check((try? AC.validate(partial)) != nil &&
                  AC.runSummaryLines(partial, language: "ko").first == "[부분 결과 · 완료 1/2 · 미해결: n2]" &&
                  AC.runSummaryLines(partial, language: "en").first == "[Partial result · completed 1/2 · unresolved: n2]",
                  "A-5 (\(tag)): os1 run prints the partial label in the request's language: \(AC.runSummaryLines(partial, language: "ko").first ?? "nil")")
        // A-6: the transport sentence.
        let transportKorean = AC.transportFailureText(code: "fixture_code", language: "ko")
        try check(transportKorean == "OpenClaw 작업 연결 불가 (fixture_code) · 요청은 보존됨 · 다른 경로로 보내지 않음" &&
                  AC.transportFailureText(code: "fixture_code", language: "en") == transportEnglish,
                  "A-6 (\(tag)): the transport sentence in Korean, and in English byte for byte as before: \(transportKorean)")
        try check(AC.transportFailureText(code: nil, language: "en").contains("(rcc_connection_or_policy_unavailable)") &&
                  AC.transportFailureText(code: nil, language: "ko").contains("(rcc_connection_or_policy_unavailable)") &&
                  AC.transportFailureText(code: "fixture_code") == AC.transportFailureText(code: "fixture_code", language: interface),
                  "A-6 (\(tag)): without a code it names the closed default code; without a language the interface language")
        // A-7: request -> language (the one existing rule) -> text.
        let rows: [(request: String, output: String, expected: String?)] = [
            ("이 함수를 리팩터링해 줘", "auto", "ko"), ("Refactor this function", "auto", "en"),
            ("OpenClaw gateway 다시 restart 하고 확인해줘", "auto", "ko"), ("이 문서 review with gpt-5.6-sol please", "auto", "en"),
            ("claude-opus-4-8로 돌려", "auto", "ko"), ("1+1?", "auto", nil), ("가져와", "en-US", "en"), ("Fetch it", "ko", "ko")]
        for row in rows {
            let language = OS1ReplyLanguage.forRequest(row.request, outputLanguage: row.output)
            let headline = AC.holdHeadline(quota, language: language), transport = AC.transportFailureText(code: "fixture_code", language: language)
            let expected = row.expected ?? interface
            try check(language == row.expected && headline == (expected == "ko" ? usedUpKorean : usedUpEnglish) &&
                      transport == (expected == "ko" ? transportKorean : transportEnglish) &&
                      AC.holdHeadline(pins, language: language) == (expected == "ko" ? failedKorean : failedEnglish),
                      "A-7 (\(tag)): '\(row.request)' (response language \(row.output)) reads \(language ?? "nil") and gets " +
                      "\(expected == "ko" ? "Korean" : "English") texts: \(headline ?? "nil")")
        }
        // A-10 (review gap3-1, A-1): the rule reads the owner's words only. OS-1's attachment block (its marker line and
        // the JSON-quoted paths, a Korean file name too) and a recovery readback's template never count; every other
        // line does (a continuation's correction after the block).
        let block = "\n\n" + PromptAttachments.marker + "\n" + #""/tmp/report.pdf""# + "\n" + #""/tmp/보고서 초안.pdf""#
        let attached: [(request: String, expected: String?)] = [
            ("Summarize this report" + block, "en"), ("이 보고서 요약해 줘" + block, "ko"),
            ("이 문서 review with gpt-5.6-sol please" + block, "en"), (String(block.dropFirst(2)), nil),
            ("Summarize this report" + block + "\n\n그리고 표로 정리해 줘", "ko")]
        for row in attached {
            let language = OS1ReplyLanguage.forRequest(row.request, outputLanguage: "auto")
            try check(language == row.expected && PromptAttachments.paths(in: row.request).count == 2 &&
                      AC.holdHeadline(quota, language: language) == ((row.expected ?? interface) == "ko" ? usedUpKorean : usedUpEnglish),
                      "A-10 (\(tag)): with files attached '\(row.request.prefix(36))' reads \(language ?? "nil"), not the attachment block's language")
        }
        let readbacks: [(objective: String, expected: String?)] = [("Refactor this function", "en"), ("이 함수를 리팩터링해 줘", "ko"), ("1+1?", nil)]
        for row in readbacks {
            let readback = BackendRecovery.readbackPrompt(objective: row.objective)
            let language = OS1ReplyLanguage.forRequest(readback, outputLanguage: "auto")
            try check(BackendRecovery.isReadbackPrompt(readback) && language == row.expected &&
                      AC.holdHeadline(quota, language: language) == ((row.expected ?? interface) == "ko" ? usedUpKorean : usedUpEnglish),
                      "A-10 (\(tag)): a recovery readback of '\(row.objective)' reads \(language ?? "nil") from its quoted objective, not OS-1's template")
        }
        // Review A-n2: a continuation first (its latest correction's owner words), a readback only when the text itself
        // starts as one. All three texts contain a readback's markers, so only that order decides.
        let duringReadback: [(label: String, request: String, expected: String)] = [
            ("a correction typed during a readback", ExecutionSteering.continuation(
                original: BackendRecovery.readbackPrompt(objective: "Refactor this function"), correction: "그냥 처음부터 다시 해 줘"), "ko"),
            ("a correction typed during a readback", ExecutionSteering.continuation(
                original: BackendRecovery.readbackPrompt(objective: "이 함수를 리팩터링해 줘"), correction: "Just start over from scratch"), "en"),
            ("a request quoting a readback", "아래 복구 프롬프트가 무슨 뜻인지 설명해 줘\n\n" +
                BackendRecovery.readbackPrompt(objective: "Refactor this function"), "ko")]
        for row in duringReadback {
            let language = OS1ReplyLanguage.forRequest(row.request, outputLanguage: "auto")
            try check(BackendRecovery.isReadbackPrompt(row.request) && language == row.expected &&
                      AC.holdHeadline(quota, language: language) == (row.expected == "ko" ? usedUpKorean : usedUpEnglish),
                      "A-10 (\(tag)): \(row.label) reads \(language ?? "nil") (review A-n2)")
        }
        // A-11 (review A-2): an unresolved reading's refusal sentence and its receipt note take the one rule, so they are
        // in one language (the sentence went by Hangul alone before: Korean for the mixed request).
        let unresolvedRefusal = try aSnapshot("failed", "intent_unresolved", refusal: ("intent_unresolved", "fixture sentence"))
        for request in ["이 문서 use the strongest model please", "가장 강한 모델로 이 문단 다듬어 줘", "Polish this paragraph with the strongest model"] {
            let language = OS1ReplyLanguage.forRequest(request, outputLanguage: "auto")
            let sentence = RCCNativeCatalogBuilder.unresolvedIntentMessage(stage8aPinsInput(request, pinsReason: nil), outputLanguage: "auto")
            let note = AC.refusalReceiptNote(unresolvedRefusal, language: language)
            try check(aHasHangul(sentence) == aHasHangul(note) && aHasHangul(note) == ((language ?? interface) == "ko"),
                      "A-11 (\(tag)): '\(request)': the refusal sentence and its receipt note are in one language: \(sentence) / \(note)")
        }
        // A-12 (release 8a at the rebase onto 72f871b2; FIXES-8A.md cross-release-2, A-2, A-n3; FIXES-8A-R.md D4, D6): a
        // correction's refusal sentence takes the one rule on that correction's own words, as the hold texts do:
        // ModelCorrection's readCorrection and providerTemplateRefusal, and the correction check's refusal
        // (CorrectionCheck.refusal) that the builder writes for the latest segment. At 72f871b2 each went by Hangul
        // alone, so one Korean word made an English correction's sentence Korean. Every site is called with an explicit
        // response language: auto (the language detected in the segment), and ko-KR or en-US pinned against text of
        // the other language.
        let strayEN = "Actually, use another model for the 보고서 summary", plainEN = "Actually, use another model"
        let anotherKO = "그게 아니라 다른 모델로 해줘"
        func a12Says(_ text: String, korean: Bool) -> Bool {
            korean ? text.contains("아무것도 실행하지 않았어") && !text.contains("nothing was run")
                   : text.contains("nothing was run") && !text.contains("실행하지 않았어")
        }
        func a12Refusal(_ reading: ModelCorrection.Reading) -> String { if case .refused(let sentence) = reading { return sentence }; return "(\(reading))" }
        func a12Named(_ korean: Bool) -> String { korean ? "Korean" : "English" }
        try check(aHasHangul(strayEN) && !OS1ReplyLanguage.sentenceIsKorean(for: strayEN, outputLanguage: "auto") &&
                  !OS1ReplyLanguage.sentenceIsKorean(for: plainEN, outputLanguage: "auto") &&
                  OS1ReplyLanguage.sentenceIsKorean(for: anotherKO, outputLanguage: "auto") &&
                  OS1ReplyLanguage.sentenceIsKorean(for: "그게 아니라 claude-opus-4-8로 해줘", outputLanguage: "auto") &&
                  OS1ReplyLanguage.sentenceIsKorean(for: plainEN, outputLanguage: "ko-KR") &&
                  !OS1ReplyLanguage.sentenceIsKorean(for: anotherKO, outputLanguage: "en-US") &&
                  OS1ReplyLanguage.sentenceIsKorean(for: "?!", outputLanguage: "auto") == (interface == "ko"),
                  "A-12a (\(tag)): the one rule decides a correction sentence's language: English for an English correction with one Korean word, Korean for a Korean one, a pinned response language wins, no letters leave the interface language")
        let readRows: [(String, String, Bool)] = [(strayEN, "auto", false), (plainEN, "auto", false), (anotherKO, "auto", true),
                                                  (plainEN, "ko-KR", true), (anotherKO, "en-US", false)]
        for (segment, output, korean) in readRows {
            let sentence = a12Refusal(ModelCorrection.readCorrection(segment, knownModelIDs: [], outputLanguage: output))
            try check(a12Says(sentence, korean: korean),
                      "A-12b (\(tag)): readCorrection refuses '\(segment)' under response language \(output) in \(a12Named(korean)): \(sentence)")
        }
        let providerRows: [(String, String, Bool)] = [("Actually, use claude for the 보고서 summary", "auto", false), ("Actually, use claude", "auto", false),
                                                      ("그게 아니라 클로드로 해줘", "auto", true), ("Actually, use claude", "ko-KR", true),
                                                      ("그게 아니라 클로드로 해줘", "en-US", false)]
        for (segment, output, korean) in providerRows {
            let sentence = ModelCorrection.providerTemplateRefusal("claude", task: "codex", segment: segment, knownModelIDs: [], outputLanguage: output)
            try check(a12Says(sentence, korean: korean),
                      "A-12c (\(tag)): providerTemplateRefusal answers '\(segment)' under response language \(output) in \(a12Named(korean)): \(sentence)")
        }
        let original = "claude-opus-4-8로 이 함수 리뷰해줘"
        let checkRows: [(String, String, Bool)] = [("Actually, use something stronger for the 보고서 summary", "auto", false),
                                                   ("Actually, use something stronger", "auto", false), ("그게 아니라 더 똑똑한 애한테 시켜줘", "auto", true),
                                                   ("Actually, use something stronger", "ko-KR", true), ("그게 아니라 더 똑똑한 애한테 시켜줘", "en-US", false)]
        for (latest, output, korean) in checkRows {
            var input = try Stage6bFix3Shared.legacy(ExecutionSteering.continuation(original: original, correction: latest))
            input.correctionCheck = [latest: .yes]
            let sentence = RCCNativeCatalogBuilder.unresolvedIntentMessage(input, outputLanguage: output)
            try check(sentence == CorrectionCheck.refusal(korean: korean, codex: false),
                      "A-12d (\(tag)): the correction check refuses '\(latest)' under response language \(output) in \(a12Named(korean)), the one rule on the latest segment (cross-release-2): \(sentence)")
        }
        // A-12e (FIXES-8A-R.md D6), changed by release 6d as D6 says (S6D-L8, S6D-L14; fix design T5-D1): when the
        // latest correction reads nothing, the refusal comes from an older correction (with the earlier-correction
        // prefix, S6D-L3) and takes the thread's language, the language of its receipt note (the latest correction's).
        let olderThread = ExecutionSteering.continuation(original: ExecutionSteering.continuation(original: original, correction: strayEN),
                                                         correction: "그게 아니라 표로 정리해 줘")
        let olderInput = try Stage6bFix3Shared.legacy(olderThread)
        let olderSentence = RCCNativeCatalogBuilder.unresolvedIntentMessage(olderInput, outputLanguage: "auto")
        let olderNote = OS1ReplyLanguage.forRequest(olderThread, outputLanguage: "auto")
        try check(a12Says(olderSentence, korean: true) && olderSentence.hasPrefix(ModelCorrection.earlierPrefix(korean: true)) &&
                  olderSentence.contains("another model") && olderNote == "ko",
                  "A-12e (\(tag)): S6D-L8/T5: one language, the limit removed: the older correction's refusal is in the thread's language (Korean), as its receipt note (\(olderNote ?? "nil")): \(olderSentence)")
        // A-12f (FIXES-8A-R.md D4): no fixture reads the owner's Response-language setting: the harness pins it to auto
        // (OS1_OUTPUT_LANGUAGE), which OS1Localization reads before settings.json, as OS1_INTERFACE_LANGUAGE.
        let harnessOutput = ProcessInfo.processInfo.environment["OS1_OUTPUT_LANGUAGE"]
        setenv("OS1_OUTPUT_LANGUAGE", "ko-KR", 1); OS1Localization.invalidate()
        let pinnedOutput = OS1Localization.outputLanguage, pinnedKorean = OS1ReplyLanguage.sentenceIsKorean(for: plainEN)
        if let harnessOutput { setenv("OS1_OUTPUT_LANGUAGE", harnessOutput, 1) } else { unsetenv("OS1_OUTPUT_LANGUAGE") }
        OS1Localization.invalidate()
        try check(harnessOutput == "auto" && pinnedOutput == "ko-KR" && pinnedKorean && OS1Localization.outputLanguage == "auto",
                  "A-12f (\(tag)): the harness pins the response language to auto, and OS1_OUTPUT_LANGUAGE wins over settings.json (harness \(harnessOutput ?? "unset"), with ko-KR set: \(pinnedOutput))")
    }

    // A-8 (the App's live site) and A-9 (the CLI's Core path): the wiring passes the request's language.
    let app = try String(contentsOf: stage8aRoot.appendingPathComponent("Sources/OS1App/OS1App.swift"), encoding: .utf8)
    let main = try String(contentsOf: stage8aRoot.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    func count(_ text: String, _ needle: String) -> Int { text.components(separatedBy: needle).count - 1 }
    try check(count(app, "let replyLanguage = OS1ReplyLanguage.forRequest(submission.executionRequest)\n") == 1 &&
              count(app, "if refusal == nil, let boundary = rccCoreBoundaryHeadline(core, language: replyLanguage) {") == 1 &&
              count(app, "let boundary = rccCoreBoundaryHeadline(core) {") == 0,
              "A-8: the App's live headline takes the language of the request Core ran")
    if let start = app.range(of: "private func rccCoreBoundaryHeadline(_ core: RCCRuntimeContract.Snapshot, language: String? = nil) -> String? {"),
       let end = app.range(of: "\n}\n", range: start.upperBound..<app.endIndex) {
        let body = app[start.upperBound..<end.lowerBound]
        try check(body.trimmingCharacters(in: .whitespacesAndNewlines) == "RCCRuntimeContract.holdHeadline(core, language: language)" &&
                  !body.contains("os1Tr("),
                  "A-8: the App's headline is the shared one (no interface-language text of its own): \(body)")
    } else {
        try check(false, "A-8: the App's headline wrapper takes a language")
    }
    try check(count(app, "ChatMessage(role: .system, text: partial.coverage.label(language: replyLanguage))") == 1 &&
              count(app, "partial.coverage.label()") == 0 &&
              count(app, "? RCCRuntimeContract.refusalReceiptNote(core, language: replyLanguage)\n") == 1 &&
              count(app, "refusalReceiptNote(core)") == 0 &&
              count(app, ": OS1ReplyLanguage.pick(\"OpenClaw 작업 보존: \", \"OpenClaw task preserved: \", language: replyLanguage) +") == 1 &&
              count(app, "os1Tr(\"OpenClaw 작업 보존: \"") == 0,
              "A-8: the App's partial label and the two hold notes take the request's language")
    try check(count(app, "let note = summary.workflowBlocker ?? RCCRuntimeContract.transportFailureText(code: summary.rccTransportFailure,\n" +
                    "                        language: OS1ReplyLanguage.forRequest(submission.executionRequest))") == 1 &&
              count(app, "OpenClaw connection unavailable · request preserved") == 0,
              "A-8: the App's transport fallback is the shared sentence in the request's language")
    try check(count(main, "workflowBlocker: RCCRuntimeContract.transportFailureText(code: code, language: OS1ReplyLanguage.forRequest(prompt)),") == 1 &&
              count(main, "OpenClaw task connection unavailable (") == 0 &&
              count(main, "rccTransportFailure: code)") >= 1,
              "A-9: the CLI's transport sentence is the shared one in the request's language")
    try check(count(main, "else { printRunSummary(summary, language: OS1ReplyLanguage.forRequest(prompt)) }") == 1 &&
              count(main, "func printRunSummary(_ summary: RunSummary, language: String? = nil) {") == 1 &&
              count(main, "for line in RCCRuntimeContract.runSummaryLines(core, language: language) { print(line) }") == 1 &&
              count(main, "RCCRuntimeContract.runSummaryLines(core)") == 0,
              "A-9: the CLI's Core summary prints in the request's language")
}
