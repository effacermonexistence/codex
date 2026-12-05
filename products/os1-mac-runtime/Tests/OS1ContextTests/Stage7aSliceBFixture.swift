import Foundation
import OS1Context

/// Release 7a phase 2, slice B (PLAN-7A-P2 step 5 items 1-3; S7-L18, S7-L21, S7-L25):
/// T-B5 (a tier task's reading receipt is found by the execute path's keys), the reading text without speed words,
/// `reading_text: "task"` only where 9b states it, the builder's routing-word readers on `intentText` (T-N3 property 1
/// through the builder), the un-named identity of all of these, and the S7-L21 agreement between the speed reader's
/// "a newer segment names a model or a provider" rule and 6d's `threadDirected` routing words (coupling by test).
func runStage7aSliceBFixtures() throws {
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
    let ids = Set((config["execution_profiles"] as! [String: [String: Any]]).values.compactMap { $0["model"] as? String })
    let v2Version = C.RoutingIntentV2.version
    func reading(_ text: String, policy: RoutingLaw.Policy = .law9a, preference: String = "auto") -> (text: String, isTask: Bool) {
        B.lawReading(request: text, policy: policy, mode: .auto, forbidsModel: false, providerPreference: preference,
                     routingIntentPolicyVersion: v2Version, enableRoutingIntentV2: true, profileModelIDs: ids)
    }
    func keys(_ text: String, policy: RoutingLaw.Policy = .law9a) -> [String] {
        B.lawReadingKeys(taskID: "task-7a", request: text, requestSHA256: C.digest(Data(text.utf8)), policy: policy,
                         originalMode: .auto, originalProviderPreference: "auto", profileModelIDs: ids)
    }
    func storedKey(_ text: String, _ read: String) -> String {
        LocalRequestClassifier.readingKey(taskID: "task-7a", request: text, requestSHA256: C.digest(Data(text.utf8)), readingText: read)
    }
    // 9b's formulas before 7a, written out: the reference for the un-named identity (M13/M14 guards).
    func reading9b(_ text: String, policy: RoutingLaw.Policy) -> String {
        guard policy == .law9a, B.lawOwnerScopeHolds(RoutingIntent.parseV2(text, knownModelIDs: ids), providerPreference: "auto"),
              let task = RoutingIntent.taskText(text, knownModelIDs: ids) else { return text }
        return task
    }
    func keys9b(_ text: String, policy: RoutingLaw.Policy) -> [String] {
        let requestKey = LocalRequestClassifier.cacheKey(taskID: "task-7a", requestSHA256: C.digest(Data(text.utf8)))
        guard policy == .law9a, let task = RoutingIntent.taskText(text, knownModelIDs: ids) else { return [requestKey] }
        return [storedKey(text, task), requestKey]
    }
    let unnamed = ["1+1은?", "이 함수 설명해줘", "코덱스로 이거 설명해줘", "astra로 1+1", "아스트라 xhigh로 다시 해줘", "Explain the login function",
                   "클로드로 요약해줘", "패스트푸드 추천해줘", "fast food near me", "울트라로 돌려", "코덱스로 테스트", "gpt-6.2-sol로 고쳐줘",
                   "남은 한도 알려줘", "quick question: 2+2?"]
    for text in unnamed { for policy in [RoutingLaw.Policy.law9a, .law447] {
        let now = reading(text, policy: policy)
        try check(B.speedFreeText(text, profileModelIDs: ids) == text, "un-named: \"\(text)\" keeps every byte")
        try check(now.text == reading9b(text, policy: policy) && now.isTask == (now.text != text),
                  "un-named \(policy): the reading text of \"\(text)\" is 9b's")
        try check(keys(text, policy: policy) == keys9b(text, policy: policy), "un-named \(policy): the receipt keys of \"\(text)\" are 9b's")
    } }
    // Named speeds: the reader reads the request without the speed words; T-B5: the key the reading start stores under
    // is the first key the execute path looks up; "task" only where 9b states it.
    let named = ["아스트라 패스트로 1+1", "gpt-6-astra fast로 이거 설명해줘", "패스트 모드로 이 함수 설명해줘", "in fast mode, explain recursion",
                 "코덱스로 아스트라 패스트로 이거 설명해줘", "아스트라 울트라패스트로 1+1 계산해줘"]
    var tierTasks = 0
    for text in named {
        let speed = ServiceTierIntent.read(text, knownModelIDs: ids)
        try check(speed.refusal == nil && speed.tier != nil && speed.intentText != text, "named: \"\(text)\" names a speed")
        try check(B.speedFreeText(text, profileModelIDs: ids) == speed.intentText, "named: speedFreeText is the reader's intentText")
        for policy in [RoutingLaw.Policy.law9a, .law447] {
            let now = reading(text, policy: policy)
            try check(now.text == reading9b(speed.intentText, policy: policy), "named \(policy): \"\(text)\" is read without its speed words")
            try check(now.isTask == (now.text != speed.intentText), "named \(policy): \"task\" only where 9b reads the task text")
            let stored = storedKey(text, now.text)
            try check(keys(text, policy: policy).first == stored, "T-B5 \(policy): the execute path finds the reading of \"\(text)\" first")
            try check(keys(text, policy: policy).last == LocalRequestClassifier.cacheKey(taskID: "task-7a", requestSHA256: C.digest(Data(text.utf8))),
                      "T-B5 \(policy): the request's own key stays last")
            if now.isTask { tierTasks += 1 }
        }
    }
    try check(tierTasks >= 1, "T-B5: at least one named speed is read as a 9b task text (\(tierTasks))")
    // The builder's routing-word readers read intentText (T-N3 property 1 through the builder): the v2 intent and the
    // legacy reading of a request with intentText equal those of the speed-free text itself.
    func input(_ text: String, intentText: String?, v2: Bool) -> B.Input {
        var value = B.Input(taskID: "task-7a", requestSHA256: C.digest(Data(text.utf8)), request: text, providerPreference: "auto",
            requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
            now: Date(timeIntervalSince1970: 1_790_000_000), showCodex: true, chatLaneEligible: false, profiles: [])
        value.intentText = intentText
        if v2 { value.routingIntentPolicyVersion = v2Version; value.enableRoutingIntentV2 = true }
        return value
    }
    for text in named {
        let free = ServiceTierIntent.read(text, knownModelIDs: ids).intentText
        let viaField = B.v1Reading(input(text, intentText: free, v2: false)).intent
        let direct = B.v1Reading(input(free, intentText: nil, v2: false)).intent
        try check(viaField == direct, "T-N3 builder: the legacy reading of \"\(text)\" is the speed-free text's")
        try check(B.unresolvedIntentMessage(input(text, intentText: free, v2: true)) == B.unresolvedIntentMessage(input(free, intentText: nil, v2: true)) ||
                  OS1ReplyLanguage.forRequest(text) != OS1ReplyLanguage.forRequest(free),
                  "T-N3 builder: the unresolved sentence of \"\(text)\" reads the speed-free text")
    }
    // S7-L21: the speed reader keeps its own "a newer segment names a model or a provider" rule; it agrees with 6d's
    // routing words: a correction that clears the named speed always carries routing words for threadDirected, and a
    // correction with neither model nor provider words never clears it.
    let original = "아스트라 패스트로 이 함수 설명해줘"
    let clearing = ["솔 모델로 다시", "gpt-6.2-sol로 다시", "클로드로 다시", "codex로 다시 해줘", "use gpt-6-luna instead", "opus로 바꿔줘", "테라로 해줘"]
    let keeping = ["더 짧게", "한국어로 다시", "make it shorter", "예시 하나 더"]
    for correction in clearing {
        let text = ExecutionSteering.continuation(original: original, correction: correction)
        let cleared = ServiceTierIntent.read(text, knownModelIDs: ids).tier == nil
        let words = !ModelCorrection.routingWords(correction, knownModelIDs: ids).isEmpty
        try check(!cleared || words, "S7-L21: \"\(correction)\" clears the speed only with 6d routing words")
        try check(cleared, "S7-L11: \"\(correction)\" names a model or provider and clears the speed")
    }
    for correction in keeping {
        let text = ExecutionSteering.continuation(original: original, correction: correction)
        try check(ServiceTierIntent.read(text, knownModelIDs: ids).tier == ServiceTierIntent.fast &&
                  ModelCorrection.routingWords(correction, knownModelIDs: ids).isEmpty,
                  "S7-L21: \"\(correction)\" has no routing words and keeps the speed")
    }
    // Lead decision on Q-B1: the reader's "names a model or a provider" equals what 6d's threadDirected reads, on a
    // model-word grid with the Korean family words (an Auto continuation of "클로드로 이거 해줘": threadDirected leaves
    // Claude exactly when the correction speaks about a model or a provider).
    let gridWords = ["아스트라", "솔", "테라", "루나", "오퍼스", "소넷", "하이쿠", "페이블", "데이브레이크", "astra", "sol", "terra", "luna",
                     "opus", "sonnet", "haiku", "fable", "gpt-6.2-astra", "gpt-6.1-sol", "gpt-6-luna", "gpt-5.6-sol", "claude-opus-5-5",
                     "코덱스", "codex", "다른 모델", "제일 좋은 모델", "더 짧게", "한국어", "xhigh", "예시 하나 더", "표"]
    let gridForms = ["%@로 다시", "%@ 모델로 다시", "%@로 바꿔서 다시 해줘", "%@ 써서 다시", "그거 %@로"]
    var gridCount = 0
    for word in gridWords { for form in gridForms {
        let correction = form.replacingOccurrences(of: "%@", with: word)
        let reader = ServiceTierIntent.correctionNamesModelOrProvider(correction, knownModelIDs: ids)
        let thread = ProviderRequest.threadDirected(ExecutionSteering.continuation(original: "클로드로 이거 해줘", correction: correction),
                                                    knownModelIDs: ids) != "claude"
        try check(reader == thread, "Q-B1 coupling: \"\(correction)\": reader \(reader), threadDirected \(thread)")
        let speed = ServiceTierIntent.read(ExecutionSteering.continuation(original: original, correction: correction), knownModelIDs: ids)
        if speed.refusal == nil, ServiceTierIntent.lexemes(correction).isEmpty {
            try check((speed.tier == nil) == reader, "S7-L11 grid: \"\(correction)\" clears the speed exactly when it names a model or provider")
        }
        gridCount += 1
    } }
    try check(gridCount == gridWords.count * gridForms.count, "Q-B1 coupling grid size")
    // S7-L19 (lead, 2026-12-04): 8e's own phrases (stage8bMatrix, group D8E). A row 8e reads as a status question
    // (its v2 expectation "none") never selects a speed, with a speed phrase in the S1 (before the text) or the S2
    // (a trailing clause) position; on a row 8e reads as work the speed phrase may select.
    var statusRows = 0
    for row in stage8bMatrix where row.group.hasPrefix("D8E/") && row.expect == "none" {
        statusRows += 1
        for phrase in ["패스트 모드로", "울트라패스트로", "스탠다드로", "in fast mode"] {
            for text in [phrase + " " + row.text, row.text + ", " + phrase] {
                let speed = ServiceTierIntent.read(text, knownModelIDs: ids)
                try check(speed.tier == nil, "S7-L19 \(row.row): \"\(text)\" is an 8e status question and must not select (read \(speed.tier ?? "nil"))")
            }
        }
    }
    try check(statusRows > 0, "S7-L19: 8e status rows found (\(statusRows))")
    guard failures.isEmpty else { throw NSError(domain: "Stage7aSliceB", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failures.count) checks failed"]) }
    print("Stage 7a slice B (reading text, T-B5, builder intentText, S7-L21 agreement): \(checks) checks OK")
}
