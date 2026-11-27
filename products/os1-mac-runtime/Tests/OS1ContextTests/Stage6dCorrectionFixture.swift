import Foundation
import OS1Context

/// Release 6d (lead decisions S6D-L1 to S6D-L13): corrections, the follow-up.
/// - A-OPT (S6D-L8): the latest correction decides the reply language.
/// - S6D-L13: on a thread in which no segment speaks about the model, the newest segment that names one effort decides it.
/// - Item 1 (S6D-L1): an amendment on Auto carries the provider its thread directs (`ProviderRequest.threadDirected`).
/// No provider, model or network call.
func runStage6dCorrectionFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6dCorrectionFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6D-L8 A-OPT: the latest correction decides the language", runFix6dLanguage),
        ("S6D-L13: an effort-only thread, the newest effort decides", runFix6dEffortOnly),
        ("S6D-L1 item 1: the provider of the thread carries", runFix6dProvider),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6dCorrectionFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Release 6d (S6D-L1 to S6D-L13, corrections): \(checks) checks OK; model calls 0")
}

private typealias D6BB = RCCNativeCatalogBuilder
private typealias D6S3 = Stage6bFix3Shared

private func fix6dFollow(_ original: String, _ corrections: [String]) -> String {
    corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
}

// MARK: A-OPT (S6D-L8)

private func runFix6dLanguage(_ check: (Bool, String) throws -> Void) throws {
    let lang = { (text: String) in OS1ReplyLanguage.forRequest(text, outputLanguage: "auto") }
    let longKO = "이 함수의 에러 처리를 전부 다시 리뷰하고 테스트도 같이 돌려줘"
    let longEN = "Please review the whole error handling of this function and run the tests as well"
    // The three examples of stage8a design 2.9, through ExecutionSteering.continuation.
    try check(lang(fix6dFollow(longKO, ["그게 아니라 테스트는 빼줘"])) == "ko", "a Korean correction after a Korean original reads Korean")
    try check(lang(fix6dFollow(longKO, ["Actually, skip the tests"])) == "en", "an English correction after a Korean original reads English")
    try check(lang(fix6dFollow(longEN, ["아니 opus"])) == "ko", "'아니 opus' after a long English original reads Korean")
    try check(lang(fix6dFollow(longEN, ["Actually, skip the tests"])) == "en", "an English correction after an English original reads English")
    // A correction with no Korean or Latin words: the older parts decide, recursively.
    try check(lang(fix6dFollow(longKO, ["123"])) == "ko" && lang(fix6dFollow(longEN, ["123"])) == "en",
              "a correction without words leaves the original's language")
    try check(lang(fix6dFollow(longKO, ["Actually, shorter", "42"])) == "en", "the newest correction with words decides (nested)")
    try check(lang(fix6dFollow(longEN, ["더 짧게 해줘", "Actually, keep the tests"])) == "en", "the newest of two corrections decides")
    // Non-continuation texts are unchanged (the rule of `detect`).
    for text in [longKO, longEN, "OpenClaw gateway 다시 restart 하고 확인해줘", "Fetch it", "123", "Привет мир"] {
        try check(lang(text) == OS1ReplyLanguage.detect(text),
                  "a text that is no continuation keeps detect: \(text.prefix(20))")
    }
    // A pinned response language still wins.
    try check(OS1ReplyLanguage.forRequest(fix6dFollow(longKO, ["Actually, skip the tests"]), outputLanguage: "ko") == "ko",
              "a pinned Korean response language wins over an English correction")
    // explicitConstraintMessage on an out-of-scope correction follows the correction's language.
    let thread = fix6dFollow("claude-opus-4-8로 이 함수 리뷰해줘", ["Actually, use gpt-5.6-sol"])
    var input = try D6S3.legacy(thread, preference: "claude")
    input.replyLanguage = OS1ReplyLanguage.forRequest(thread, outputLanguage: "auto")
    try check(D6BB.v1Reading(input).exact == .outOfScope("gpt-5.6-sol"), "the out-of-scope row holds gpt-5.6-sol on claude")
    let message = D6BB.explicitConstraintMessage(input, model: "gpt-5.6-sol", outputLanguage: "auto")
    try check(message.hasPrefix("gpt-5.6-sol cannot run on this task's provider (Claude)"), "explicitConstraintMessage is English: \(message.prefix(40))")
    try check(input.replyLanguage == "en", "the CLI's reply language for that task is English")
    let back = fix6dFollow("Review this function with claude-opus-4-8", ["그게 아니라 gpt-5.6-sol로 해줘"])
    let koMessage = D6BB.explicitConstraintMessage(try D6S3.legacy(back, preference: "claude"), model: "gpt-5.6-sol", outputLanguage: "auto")
    try check(koMessage.hasPrefix("gpt-5.6-sol은(는) 이 작업의 제공자(Claude)"), "a Korean correction after an English original: Korean message")
}

/// What a thread decides (the reading and the build agree, or the check throws).
private enum D6Outcome: Equatable, CustomStringConvertible {
    case exact(String), outOfScope(String), family(String), noConstraint, refused(String)
    var description: String {
        switch self {
        case .exact(let model): return "binds \(model)"
        case .outOfScope(let model): return "holds \(model)"
        case .family(let family): return "family \(family)"
        case .noConstraint: return "no constraint"
        case .refused(let sentence): return "refused: \(sentence)"
        }
    }
    var isRefused: Bool { if case .refused = self { return true }; return false }
    var runs: Bool { if case .refused = self { return false }; if case .outOfScope = self { return false }; return true }
}
/// A thread [original, correction…] as the App submits it on `provider` (the tile, or the App's choice on Auto),
/// with the reader's answers by segment text.
private func d6Input(_ segments: [String], provider: String, answers: [String: CorrectionCheck.Answer]? = nil) throws -> D6BB.Input {
    var input = try D6S3.legacy(fix6dFollow(segments[0], Array(segments.dropFirst())), preference: provider)
    input.correctionCheck = answers
    return input
}
private func d6Outcome(_ input: D6BB.Input) throws -> (outcome: D6Outcome, effort: String?) {
    let reading = D6BB.v1Reading(input)
    let outcome: D6Outcome
    switch reading.exact {
    case .exact(let model): outcome = .exact(model)
    case .outOfScope(let model): outcome = .outOfScope(model)
    case .unresolved, .refused: outcome = .refused(D6BB.unresolvedIntentMessage(input))
    case .none: outcome = reading.intent.modelFamily.map { .family($0) } ?? .noConstraint
    }
    var refusedBuild = false
    do { _ = try D6BB.build(input) } catch D6BB.Failure.intentUnresolved { refusedBuild = true } catch {}
    guard refusedBuild == outcome.isRefused else {
        throw NSError(domain: "Stage6dCorrectionFixture", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "the reading (\(outcome)) and the build (refused: \(refusedBuild)) disagree for: \(input.request.suffix(120))"])
    }
    return (outcome, reading.intent.effort)
}
private func d6Thread(_ segments: [String], provider: String = "auto", answers: [String: CorrectionCheck.Answer]? = nil) throws
    -> (outcome: D6Outcome, effort: String?) {
    try d6Outcome(d6Input(segments, provider: provider, answers: answers))
}

// MARK: S6D-L13, an effort-only thread

private func runFix6dEffortOnly(_ check: (Bool, String) throws -> Void) throws {
    // b1, b2 (stage6c/impl/2b/dev/probe-rows.json): the newest effort decides; before 6d both read no effort.
    let cases: [([String], String?)] = [
        (["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 리즈닝 high로 해줘"], "high"),
        (["Review this function at max reasoning", "Actually, reasoning: high"], "high"),
        (["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘", "그게 아니라 리즈닝 high로 해줘"], "high"),
        (["리즈닝 low로 이 함수 리뷰해줘", "그게 아니라 리즈닝 high로 해줘", "그게 아니라 더 짧게 해줘"], "high"),
        (["리즈닝 max로 이 함수 리뷰해줘", "Actually, reasoning: low", "그게 아니라 리즈닝 max로 해줘"], "max"),
        (["Review this function at max reasoning", "그게 아니라 리즈닝 high로 해줘", "Actually, reasoning: low"], "low"),
        (["Use high reasoning to review this", "Actually, use max reasoning"], "max"),
        // The original's own effort still stands when no correction names one; one effort is unchanged.
        (["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"], "max"),
        (["이 함수 리뷰해줘", "그게 아니라 리즈닝 high로 해줘"], "high"),
        (["이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"], nil),
    ]
    for (thread, effort) in cases {
        for tile in ["auto", "claude", "codex"] {
            let read = try d6Thread(thread, provider: tile)
            try check(read.outcome == .noConstraint && read.effort == effort,
                      "S6D-L13 on \(tile): \(thread.last!) -> effort \(effort ?? "none") (\(read.outcome), \(read.effort ?? "none"))")
            let yes = try d6Thread(thread, provider: tile, answers: Dictionary(thread.dropFirst().map { ($0, CorrectionCheck.Answer.yes) }, uniquingKeysWith: { a, _ in a }))
            let latest = thread.last!
            if CorrectionCheck.readsNothing(latest, knownModelIDs: try D6S3.knownModelIDs()) {
                try check(yes.outcome.isRefused == (read.effort != nil),
                          "S6D-L13 on \(tile): a neutral latest correction asked yes refuses exactly when an older effort would run again (\(yes.outcome))")
            } else {
                try check(yes.outcome == read.outcome && yes.effort == read.effort, "S6D-L13 on \(tile): the reader's answer changes nothing (\(yes.outcome))")
            }
        }
    }
    // A thread that speaks about the model keeps its own reading (the model segment's rules).
    let model = try d6Thread(["claude-opus-4-8 max로 리뷰해줘", "그게 아니라 리즈닝 high로 해줘"])
    try check(model.outcome == .exact("claude-opus-4-8") && model.effort == "high", "a model thread: unchanged (\(model.outcome), \(model.effort ?? "none"))")
    let effortRefused = try d6Thread(["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 max 말고 high로 해줘"])
    try check(effortRefused.outcome.isRefused, "an effort correction with a cue is still refused (\(effortRefused.outcome))")
}

// MARK: Item 1, provider carry-over (S6D-L1)

/// The App's provider for a thread on the Auto tile (S6D-L1: `ProviderRequest.threadDirected`, the App's known ids: none).
private func d6AppProvider(_ segments: [String]) -> String {
    ProviderRequest.threadDirected(fix6dFollow(segments[0], Array(segments.dropFirst())), knownModelIDs: []) ?? "auto"
}
private func runFix6dProvider(_ check: (Bool, String) throws -> Void) throws {
    let codex = "코덱스로 이 함수 리뷰해줘"
    // P1, P3, P5, P7: the provider carries; the reading is the same as on Auto.
    for (thread, provider) in [([codex, "그게 아니라 더 짧게 해줘"], "codex"), (["클로드한테 이 함수 리뷰 시켜줘", "Actually, make it shorter"], "claude"),
                               ([codex, "그게 아니라 리즈닝 high로 해줘"], "codex"), ([codex, "그게 아니라 더 짧게 해줘", "그게 아니라 리즈닝 high로 해줘"], "codex"),
                               (["Use codex to review this function", "Actually, reasoning: high"], "codex")] {
        try check(d6AppProvider(thread) == provider, "S6D-L1: \(thread.last!) after a \(provider)-directed task carries \(provider) (\(d6AppProvider(thread)))")
        let carried = try d6Thread(thread, provider: provider), auto = try d6Thread(thread, provider: "auto")
        try check(carried.outcome == auto.outcome && carried.effort == auto.effort && carried.outcome.runs,
                  "S6D-L1: the carried provider reads as on Auto (\(carried.outcome), \(carried.effort ?? "none"))")
    }
    // P9, S6: a provider template in a middle correction carries, and the thread runs (6b's sentence asked for it).
    for (thread, effort) in [(["이 함수 리뷰해줘", "그게 아니라 코덱스한테 시켜줘", "그게 아니라 더 짧게 해줘"], nil as String?),
                             (["이 함수 리뷰해줘", "그게 아니라 코덱스로 해줘", "그게 아니라 리즈닝 high로 해줘"], "high"),
                             (["Review this function", "Actually, use claude", "Actually, make it shorter"], nil)] {
        let provider = d6AppProvider(thread)
        let before = try d6Thread(thread, provider: "auto"), after = try d6Thread(thread, provider: provider)
        try check(provider != "auto" && before.outcome.isRefused && after.outcome == .noConstraint && after.effort == effort,
                  "S6D-L1: \(thread[1]) then \(thread[2]): \(provider), refused on Auto before 6d, runs now (\(after.outcome), \(after.effort ?? "none"))")
    }
    // P4, P6: unchanged (a newer model word stops the walk; the latest provider decides).
    try check(d6AppProvider([codex, "그게 아니라 opus로 해줘"]) == "auto" && (try d6Thread([codex, "그게 아니라 opus로 해줘"])).outcome == .family("opus"),
              "P4: a newer family word stops the walk, Auto, family opus")
    try check(d6AppProvider([codex, "그게 아니라 클로드로 해줘"]) == "claude", "P6: the latest provider decides")
    try check(d6AppProvider(["claude-opus-4-8로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"]) == "auto", "an original with a model id and no provider: Auto")
    try check(d6AppProvider([codex, "그게 아니라 다른 모델로 해줘"]) == "auto", "a newer refused model word stops the walk: Auto")
    // A quoted provider never carries.
    for thread in [["'코덱스'로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"], ["이 함수 리뷰해줘", "그게 아니라 '코덱스'가 쓴 코드 말이야", "그게 아니라 더 짧게 해줘"],
                   ["Review what \"codex\" wrote", "Actually, make it shorter"]] {
        try check(d6AppProvider(thread) == "auto", "a quoted provider never carries: \(thread)")
    }
    // A provider word in the work that directs nothing does not carry (S6-L84's reading of `directed`).
    try check(d6AppProvider(["코덱스 로그를 요약해줘", "그게 아니라 더 짧게 해줘"]) == ProviderRequest.directed("코덱스 로그를 요약해줘") ?? "auto",
              "the original's provider is the App's own reading of it")
    // The latest message directs as the App reads it on its own (lead decision S6-L70, unchanged by 6d), a quoted
    // provider in it included; only an older segment's provider is filtered (it carries only outside quotes).
    for latest in ["그게 아니라 '클로드'로 해줘", "그게 아니라 클로드로 해줘", "Actually, use 'codex'", "그게 아니라 코덱스한테 시켜줘",
                   "Actually, use claude", "그게 아니라 '코덱스'로 해줘", "그게 아니라 더 짧게 해줘", "그게 아니라 opus로 해줘"] {
        for original in [codex, "클로드한테 이 함수 리뷰 시켜줘", "이 함수 리뷰해줘"] {
            guard let direct = ProviderRequest.directed(latest) else { continue }
            try check(d6AppProvider([original, latest]) == direct,
                      "the latest message's own provider decides: \(latest) after \(original.prefix(12)) (\(d6AppProvider([original, latest])))")
        }
    }
    // Not a continuation: `threadDirected` is `directed` of the text.
    for text in [codex, "이 함수 리뷰해줘", "Use codex to review this function"] {
        try check(ProviderRequest.threadDirected(text, knownModelIDs: []) == ProviderRequest.directed(text), "no continuation: threadDirected == directed: \(text)")
    }
}
