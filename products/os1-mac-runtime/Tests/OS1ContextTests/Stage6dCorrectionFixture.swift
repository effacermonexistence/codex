import Foundation
import OS1Context

/// Release 6d (lead decisions S6D-L1 to S6D-L13): corrections, the follow-up.
/// - A-OPT (S6D-L8): the latest correction decides the reply language.
/// - S6D-L13: on a thread in which no segment speaks about the model, the newest segment that names one effort decides it.
/// - Item 1 (S6D-L1): an amendment on Auto carries the provider its thread directs (`ProviderRequest.threadDirected`).
/// - Item 4 (S6D-L5): a provider word or a family of the other provider under a tile is refused naming that provider.
/// - Item 2 (S6D-L2, S6D-L3, S6D-L4): an effort refusal is superseded by a newer effort; an older refusal is prefixed.
/// - Item 3 (S6D-L7): a latest correction 6b reads only an effort from is asked the effort question (not a bare effort form).
/// - T5 (at the rebase onto 8a; S6D-L8, S6D-L14): every sentence of a correction thread takes the thread's one language.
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
        ("S6D-L5 item 4: the other provider under a tile", runFix6dOtherProvider),
        ("S6D-L2/L3/L4 item 2: a refused correction and what supersedes it", runFix6dSuperseded),
        ("S6D-L7 item 3: an effort plus model talk the lists miss", runFix6dEffortQuestion),
        ("T5 (S6D-L8, S6D-L14): one language per correction thread", runFix6dThreadLanguage),
        ("T1b (S6D-L1, S6D-L12): a carried provider's mark and the task replacement", runFix6dCarriedMark),
        ("T1b C7, C12 (S6D-L1, S6D-L15): a named provider at 0% and the pin guard's re-plan", runFix6dNamedCapacity),
        ("T4-D2 (S6D-L13 as amended): the newest segment that names any effort decides", runFix6dNewestEffort),
        ("T4-D1 (S6D-L16): the answer gate judges the reading that would run", runFix6dAnswerGate),
        ("T3 (S6D-L4a-e) with T4-D3: the hold, its carry, its order and its sentence", runFix6dHold),
        ("S6D-L16 (EXAMPLE-BINDS, option b): the 6c refusal's leveled model example", runFix6dLeveledExample),
        ("T6 (S6D-L10, T6-1, T6-2): the reader's sentences, their spans and Claude chat", runFix6dSentences),
        ("T6-3 (S6-L80): the effort question's receipts", runFix6dReceipts),
        ("T5-D3 (K8): a fenced code block is not the owner's words", runFix6dFencedBlocks),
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
                // T8 C12b: every neutral latest correction here is Korean (written by hand); the word is opus on Auto and Claude,
                // sol on Codex (S6-L90, S6-L95).
                let expected: D6Outcome = read.effort != nil ? .refused(stage6dRefusalSentence(korean: true, word: tile == "codex" ? "sol" : "opus", chatClosed: false)) : read.outcome
                try check(latest == "그게 아니라 더 짧게 해줘" && yes.outcome == expected,
                          "S6D-L13 on \(tile): T8 C12b: a neutral latest correction asked yes refuses with the 6c sentence exactly when an older effort would run again (\(yes.outcome))")
            } else {
                try check(yes.outcome == read.outcome && yes.effort == read.effort, "S6D-L13 on \(tile): the reader's answer changes nothing (\(yes.outcome))")
            }
        }
    }
    // A thread that speaks about the model keeps its own reading (the model segment's rules).
    let model = try d6Thread(["claude-opus-4-8 max로 리뷰해줘", "그게 아니라 리즈닝 high로 해줘"])
    try check(model.outcome == .exact("claude-opus-4-8") && model.effort == "high", "a model thread: unchanged (\(model.outcome), \(model.effort ?? "none"))")
    // T8 C13, known limit (S6D-L13, open question 3): a quoted id gives the whole text's legacy family; open question 3's fix
    // rewrites these rows. Not counted as the kill of any mutation.
    for tile in ["auto", "claude", "codex"] {
        let quoted = try d6Thread(["이 함수 리뷰해줘", "그게 아니라 \"claude-opus-4-8\" 문자열을 문서에서 지워줘"], provider: tile)
        try check(quoted.outcome == .family("opus") && quoted.effort == nil, "known limit (S6D-L13, open question 3) on \(tile): T8 C13 (\(quoted.outcome), \(quoted.effort ?? "none"))")
        let quotedHigh = try d6Thread(["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 \"claude-opus-4-7\" 문자열만 지워줘", "그게 아니라 리즈닝 high로 해줘"], provider: tile)
        try check(quotedHigh.outcome == .family("opus") && quotedHigh.effort == "high", "known limit (S6D-L13, open question 3) on \(tile): T8 C13 at high (\(quotedHigh.outcome), \(quotedHigh.effort ?? "none"))")
    }
    let effortRefused = try d6Thread(["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 max 말고 high로 해줘"])
    try check(effortRefused.outcome.isRefused, "an effort correction with a cue is still refused (\(effortRefused.outcome))")
}

// MARK: Item 1, provider carry-over (S6D-L1)

/// The App's provider for a thread on the Auto tile (S6D-L1: `ProviderRequest.threadDirected`, the App's known ids: none).
private func d6AppProvider(_ segments: [String]) -> String {
    // Fix design T1b-1 (C10): a task replacement carries nothing; the App submits its own provider.
    // Critic conflict 19: the App's one Auto rule (`ProviderRequest.autoProvider`).
    ProviderRequest.autoProvider(forExecutionRequest: fix6dFollow(segments[0], Array(segments.dropFirst())), latest: segments.last!) ?? "auto"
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
    // Fix design T2-D2/D3 (X1, X2): a provider word that `directed` reads as no direction never carries (S6-L84); each
    // row's premise is a check of its own.
    func unquotedProvider(_ segment: String, _ value: String? = nil) -> Bool {
        ModelCorrection.routingWords(segment, knownModelIDs: []).contains { $0.kind == .provider && !$0.quoted && (value == nil || $0.value == value) }
    }
    for segment in ["코덱스 설정 파일을 정리해줘", "그게 아니라 코덱스가 쓴 코드 말이야", "Review what codex wrote"] {
        try check(ProviderRequest.directed(segment) == nil && unquotedProvider(segment, "codex"),
                  "T2 X1: premise: \(segment) directs nothing and holds an unquoted codex provider word")
    }
    for thread in [["코덱스 설정 파일을 정리해줘", "그게 아니라 더 짧게 해줘"], ["이 함수 리뷰해줘", "그게 아니라 코덱스가 쓴 코드 말이야", "그게 아니라 더 짧게 해줘"],
                   ["Review what codex wrote", "Actually, make it shorter"]] {
        try check(d6AppProvider(thread) == "auto", "T2 X2: an undirected provider word never carries: \(thread) (\(d6AppProvider(thread)))")
    }
    // X3: a mention `directed` reads as a direction carries (the decided reading, until owner question 2, A-55).
    let mention = ["코덱스 로그를 요약해줘", "그게 아니라 더 짧게 해줘"]
    try check(ProviderRequest.directed(mention[0]) == "codex" && d6AppProvider(mention) == "codex",
              "T2 X3: a mention that directed reads as a direction carries codex (\(d6AppProvider(mention)))")
    // X4: a quoted provider never carries: on rows where only the quote rule keeps Auto (premise: `directed` reads the
    // quoted provider; no provider word outside quotes), and on the two quoted rows that direct nothing.
    for (thread, quoted) in [(["'코덱스'로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"], "'코덱스'로 이 함수 리뷰해줘"),
                             (["이 함수 리뷰해줘", "그게 아니라 '코덱스'한테 시켜줘", "그게 아니라 더 짧게 해줘"], "그게 아니라 '코덱스'한테 시켜줘"),
                             (["Use 'codex' to review this function", "Actually, make it shorter"], "Use 'codex' to review this function")] {
        try check(ProviderRequest.directed(quoted) == "codex" && !unquotedProvider(quoted),
                  "T2 X4: premise: \(quoted) directs codex only through its quote")
        try check(d6AppProvider(thread) == "auto", "a quoted provider never carries: \(thread)")
    }
    for thread in [["이 함수 리뷰해줘", "그게 아니라 '코덱스'가 쓴 코드 말이야", "그게 아니라 더 짧게 해줘"], ["Review what \"codex\" wrote", "Actually, make it shorter"]] {
        try check(d6AppProvider(thread) == "auto", "a quoted provider never carries: \(thread)")
    }
    // X5: the latest message directs as the App reads it on its own (lead decision S6-L70, unchanged by 6d), a quoted
    // provider in it included; only an older segment's provider is filtered. Every listed text directs (a premise).
    for latest in ["그게 아니라 '클로드'로 해줘", "그게 아니라 클로드로 해줘", "Actually, use 'codex'", "그게 아니라 코덱스한테 시켜줘",
                   "Actually, use claude", "그게 아니라 '코덱스'로 해줘"] {
        let direct = ProviderRequest.directed(latest)
        try check(direct != nil, "T2 X5: premise: \(latest) directs a provider")
        for original in [codex, "클로드한테 이 함수 리뷰 시켜줘", "이 함수 리뷰해줘"] {
            try check(d6AppProvider([original, latest]) == (direct ?? "none"),
                      "the latest message's own provider decides: \(latest) after \(original.prefix(12)) (\(d6AppProvider([original, latest])))")
        }
    }
    // Fix design T1a (C1-C7): the per-part rule, terra readings and NFC older segments in the walk.
    let perPart = ["1+1 코덱스한테 시켜. 2+2 클로드한테 시켜.", "GPT랑 코덱스랑 클로드랑 클로드 코드한테 1+2 이런거 해봐."]
    let routeAll = "너 라우팅 할 수 있는 쪽으로 최대한 다 라우팅 해봐. 원플러스원 투플러스투"
    var walked: [[String]] = []
    for original in perPart {
        let thread = [original, "그게 아니라 더 짧게 해줘"]; walked.append(thread)
        try check(d6AppProvider(thread) == "auto" && (try d6Thread(thread, provider: "auto")).outcome.runs,
                  "T1a-C1: an amendment of a per-part original keeps Auto and runs (\(d6AppProvider(thread)))")
    }
    walked += [[codex, routeAll], [codex, perPart[0]]]
    try check(d6AppProvider([codex, routeAll]) == "auto" && d6AppProvider([codex, perPart[0]]) == "auto" &&
              ProviderRequest.threadDirected(perPart[0], knownModelIDs: []) == nil,
              "T1a-C2: a per-part latest message reads Auto in OS1Context (\(d6AppProvider([codex, routeAll])), \(d6AppProvider([codex, perPart[0]])))")
    let c3 = [perPart[0], "그게 아니라 코덱스한테 시켜줘", "그게 아니라 더 짧게 해줘"]; walked.append(c3)
    try check(d6AppProvider(c3) == "codex" && (try d6Thread(c3, provider: "codex")).outcome == .noConstraint && (try d6Thread(c3, provider: "auto")).outcome.isRefused,
              "T1a-C3: a newer direction after a per-part original still carries (\(d6AppProvider(c3)))")
    for thread in [["클로드한테 이 함수 리뷰 시켜줘", "그게 아니라 6.1 테라로 해줘"], ["Ask claude to review this function", "Actually, use 6.1 terra"],
                   ["클로드한테 이 함수 리뷰 시켜줘", "그게 아니라 6.1 테라로 해줘", "그게 아니라 더 짧게 해줘"]] {
        walked.append(thread)
        let provider = d6AppProvider(thread)
        try check(provider == "auto" && (try d6Thread(thread, provider: provider)).outcome == .exact("gpt-6.1-terra"),
                  "T1a-C4: a version before terra stops the walk (\(provider), \((try? d6Thread(thread, provider: provider))?.outcome.description ?? "throws"))")
    }
    for (middle, latest, effort) in [("그게 아니라 코덱스한테 시켜줘", "그게 아니라 더 짧게 해줘", nil as String?), ("그게 아니라 코덱스로 해줘", "그게 아니라 리즈닝 high로 해줘", "high")] {
        let thread = ["이 함수 리뷰해줘", middle.decomposedStringWithCanonicalMapping, latest]; walked.append(thread)
        let onCodex = try d6Thread(thread, provider: "codex")
        try check(d6AppProvider(thread) == "codex" && onCodex.outcome == .noConstraint && onCodex.effort == effort && (try d6Thread(thread, provider: "auto")).outcome.isRefused,
                  "T1a-C6: an NFD older provider template carries (\(d6AppProvider(thread)), \(onCodex.outcome))")
    }
    let nfdLatest = "그게 아니라 코덱스로 해줘".decomposedStringWithCanonicalMapping; walked.append(["이 함수 리뷰해줘", nfdLatest])
    // At the 8a head `directed` reads an NFD segment as its NFC form, so the App's own reading of this latest message is
    // codex (T1a's design assumed nil); the property is that the walk keeps that reading (S6-L70).
    try check(d6AppProvider(["이 함수 리뷰해줘", nfdLatest]) == (ProviderRequest.directed(nfdLatest) ?? "auto"),
              "T1a-C7: the latest message keeps the App's own reading (NFD): \(d6AppProvider(["이 함수 리뷰해줘", nfdLatest]))")
    walked += [[codex, "그게 아니라 더 짧게 해줘"], ["이 함수 리뷰해줘", "그게 아니라 코덱스한테 시켜줘", "그게 아니라 더 짧게 해줘"], [codex, "그게 아니라 opus로 해줘"]]
    let hostIDs = try D6S3.knownModelIDs()
    for thread in walked {
        let text = fix6dFollow(thread[0], Array(thread.dropFirst()))
        try check(ProviderRequest.threadDirected(text, knownModelIDs: []) == ProviderRequest.threadDirected(text, knownModelIDs: hostIDs),
                  "T1a-C5: the App's walk does not depend on the host's ids: \(thread.last!)")
    }
    // Not a continuation: `threadDirected` is `directed` of the text.
    for text in [codex, "이 함수 리뷰해줘", "Use codex to review this function"] {
        try check(ProviderRequest.threadDirected(text, knownModelIDs: []) == ProviderRequest.directed(text), "no continuation: threadDirected == directed: \(text)")
    }
}

// MARK: Item 4, a word of the other provider under a tile (S6D-L5)

private func runFix6dOtherProvider(_ check: (Bool, String) throws -> Void) throws {
    // Fix design T7 (item 4, S6D-L5 as amended by T7-D1..D6; checks T7-C1..C20). Exact texts are the design's literals.
    let review = "이 함수 리뷰해줘"
    let t2 = "그게 아니라 코덱스가 이거 하게 해줘", t3 = "Actually, have codex do it instead", t7 = "그게 아니라 클로드 말고 코덱스로"
    let known = try D6S3.knownModelIDs()
    func sixB(_ segment: String) -> D6Outcome {
        guard case .refused(let text) = ModelCorrection.readCorrection(segment, knownModelIDs: known, outputLanguage: "auto") else { return .noConstraint }
        return .refused(text)
    }
    let markers = ["정해져 있는데 고쳐 말한 문장에", "and the correction contains", "정해져 있어서 Codex의 ", "정해져 있어서 Claude의 ", ", a Codex model", ", a Claude model"]
    func itemFour(_ outcome: D6Outcome) -> Bool { if case .refused(let s) = outcome { return markers.contains { s.contains($0) } }; return false }
    func chat(_ text: String, _ tile: String) -> String { tile == "claude-chat" ? text + (d6Korean(text) ? d6ChatKO : d6ChatEN) : text }
    // T7-C1, C2, C3: on Auto the App's provider (`d6AppProvider`) is never a tile: 6b's own sentence, as at 8a.
    let autoRows: [[String]] = [
        "Actually, not codex, use claude", "그게 아니라 코덱스가 짠 코드를 클로드한테 리뷰 시켜줘", "그게 아니라 코덱스한테 클로드 코드 결과 리뷰 시켜줘",
        "Actually, have claude do it and compare with the codex output", "Actually, use codex or claude", "그게 아니라 코덱스 말고. 클로드로 해줘",
        "Actually, use claude, not codex", "그게 아니라 코덱스 말고, 클로드로 해줘", "Actually, use claude for the codex review",
    ].map { [review, $0] }
    for thread in autoRows {
        let provider = d6AppProvider(thread)
        let read = try d6Thread(thread, provider: provider)
        try check(provider != "auto" && read.outcome == sixB(thread.last!) && !itemFour(read.outcome),
                  "T7-C1: on Auto (App \(provider)) \(thread.last!) keeps 6b's own sentence (\(read.outcome))")
    }
    for thread in [[review, "그게 아니라 코덱스한테 클로드 코드 결과 리뷰 시켜줘", "그게 아니라 더 짧게 해줘"],
                   ["Review this function", "Actually, have claude do it, not codex", "Actually, make it shorter"],
                   [review, "그게 아니라 코덱스가 이거 하게 해줘", "그게 아니라 '클로드'로 해줘"]] {
        let provider = d6AppProvider(thread)
        let read = try d6Thread(thread, provider: provider), plain = try d6Thread(thread, provider: "auto")
        try check(provider != "auto" && read.outcome == plain.outcome && !itemFour(read.outcome),
                  "T7-C2/C3: on Auto (App \(provider)) the thread's guard keeps 6b's prefixed sentence (\(read.outcome))")
    }
    // T7-C4: the family branch is gated by the owner's tile.
    let c4 = [review, "그게 아니라 sol로 해줘", "그게 아니라 '클로드'로 해줘"]
    let c4read = try d6Thread(c4, provider: d6AppProvider(c4))
    try check(d6AppProvider(c4) == "claude" && c4read.outcome == .family("sol"), "T7-C4: on Auto the family template reads the family (\(c4read.outcome))")
    // T7-C6: a real tile whose own words direct the tile's provider keeps 6b's sentence.
    for correction in ["Actually, use claude, not codex", "그게 아니라 코덱스 말고, 클로드로 해줘"] {
        let read = try d6Thread([review, correction], provider: "claude")
        try check(read.outcome == sixB(correction), "T7-C6: on Claude \(correction) keeps 6b's sentence (\(read.outcome))")
    }
    // T7-C7, C8, C10, C12, C13: exact item-4 sentences, and (T7-C17, C18) every example is a correction and one template
    // that binds as the row says on the tile (claude for claude-chat: the lane the clause names), on the other tile and on Auto.
    let t2KO = "이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '코덱스'이(가) 있어서 Claude와 Codex 중 어디서 실행할지 확실하지 않아서 아무것도 실행하지 않았어. Claude에서 실행하려면 '그게 아니라 클로드로 해줘'처럼, Codex에서 실행하려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 코덱스로 해줘'처럼 보내 줘."
    typealias Row = (thread: [String], tile: String, sentence: String, stay: D6Outcome, stayEffort: String?, move: D6Outcome, moveEffort: String?)
    let opusHigh = "claude-opus-4-8로 리즈닝 high로 이 함수 리뷰해줘"
    let rows: [Row] = [
        ([review, t2], "claude", t2KO, .noConstraint, nil, .noConstraint, nil),
        ([review, t2], "claude-chat", t2KO, .noConstraint, nil, .noConstraint, nil),
        ([review, t3], "claude", "This task is set to run on Claude and the correction contains 'codex' together with 'instead', so it is not certain whether to run on Claude or Codex, and nothing was run. To run on Claude, send 'Actually, use claude'; to run on Codex, choose Codex or Auto and send 'Actually, use codex'.", .noConstraint, nil, .noConstraint, nil),
        ([review, t7], "codex", "이 작업은 Codex에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '클로드', '코덱스'과(와) '말고'이(가) 함께 있어서 Codex와 Claude 중 어디서 실행할지 확실하지 않아서 아무것도 실행하지 않았어. Codex에서 실행하려면 '그게 아니라 코덱스로 해줘'처럼, Claude에서 실행하려면 제공자를 Claude나 Auto로 고른 뒤 '그게 아니라 클로드로 해줘'처럼 보내 줘.", .noConstraint, nil, .noConstraint, nil),
        ([review, "Actually, have claude do it"], "codex", "This task is set to run on Codex and the correction contains 'claude', so it is not certain whether to run on Codex or Claude, and nothing was run. To run on Codex, send 'Actually, use codex'; to run on Claude, choose Claude or Auto and send 'Actually, use claude'.", .noConstraint, nil, .noConstraint, nil),
        ([review, "Actually, don't use codex."], "claude", "This task is set to run on Claude and the correction contains 'codex' together with 'don't', so it is not certain whether to run on Claude or Codex, and nothing was run. To run on Claude, send 'Actually, use claude'; to run on Codex, choose Codex or Auto and send 'Actually, use codex'.", .noConstraint, nil, .noConstraint, nil),
        ([opusHigh, t2], "claude", "이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '코덱스'이(가) 있어서 Claude와 Codex 중 어디서 실행할지 확실하지 않아서 아무것도 실행하지 않았어. Claude에서 실행하려면 '그게 아니라 claude-opus-4-8 모델로 리즈닝 high로 해줘'처럼, Codex에서 실행하려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 코덱스로 리즈닝 high로 해줘'처럼 보내 줘.", .exact("claude-opus-4-8"), "high", .noConstraint, "high"),
        ([opusHigh, "그게 아니라 클로드가 이거 하게 해줘"], "codex", "이 작업은 Codex에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '클로드'이(가) 있어서 Codex와 Claude 중 어디서 실행할지 확실하지 않아서 아무것도 실행하지 않았어. Codex에서 실행하려면 '그게 아니라 코덱스로 리즈닝 high로 해줘'처럼, Claude에서 실행하려면 제공자를 Claude나 Auto로 고른 뒤 '그게 아니라 claude-opus-4-8 모델로 리즈닝 high로 해줘'처럼 보내 줘.", .noConstraint, "high", .exact("claude-opus-4-8"), "high"),
        ([review, "그게 아니라 opus로 해줘", t2], "claude", "이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '코덱스'이(가) 있어서 Claude와 Codex 중 어디서 실행할지 확실하지 않아서 아무것도 실행하지 않았어. Claude에서 실행하려면 '그게 아니라 opus 모델로 해줘'처럼, Codex에서 실행하려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 코덱스로 해줘'처럼 보내 줘.", .family("opus"), nil, .noConstraint, nil),
        ([review, t2, t3], "claude", "This task is set to run on Claude and the correction contains 'codex' together with 'instead', so it is not certain whether to run on Claude or Codex, and nothing was run. To run on Claude, send 'Actually, use claude'; to run on Codex, choose Codex or Auto and send 'Actually, use codex'.", .noConstraint, nil, .noConstraint, nil),
        ([review, "그게 아니라 sol이 나을 것 같아"], "claude", "이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 'sol'이(가) 있어서 Codex의 sol 모델로 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. Claude에서 실행하려면 '그게 아니라 클로드로 해줘'처럼, sol 모델을 쓰려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 sol 모델로 해줘'처럼 보내 줘.", .noConstraint, nil, .family("sol"), nil),
        ([review, "그게 아니라 gpt-5.6-sol이 나을 듯"], "claude", "이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 'gpt-5.6-sol'이(가) 있어서 Codex의 gpt-5.6-sol 모델로 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. Claude에서 실행하려면 '그게 아니라 클로드로 해줘'처럼, gpt-5.6-sol 모델을 쓰려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 gpt-5.6-sol 모델로 해줘'처럼 보내 줘.", .noConstraint, nil, .exact("gpt-5.6-sol"), nil),
        (["Review this function", "Actually, sonnet would be better"], "codex", "This task is set to run on Codex and the correction contains 'sonnet', so it is not certain whether to switch to sonnet, a Claude model, and nothing was run. To run on Codex, send 'Actually, use codex'; to run sonnet, choose Claude or Auto and send 'Actually, use sonnet'.", .noConstraint, nil, .family("sonnet"), nil),
    ]
    for row in rows {
        let read = try d6Thread(row.thread, provider: row.tile)
        try check(read.outcome == .refused(chat(row.sentence, row.tile)), "T7-C7/C10/C12/C13 on \(row.tile): \(row.thread.dropFirst()) (\(read.outcome))")
        // c19: a cue with an apostrophe ("don't") breaks d6Examples' plain quote spans; the examples are read by their markers.
        let examples: [String] = { let ns = row.sentence as NSString
            return (try? NSRegularExpression(pattern: "'((?:그게 아니라 |Actually, use )[^']*)'"))?.matches(in: row.sentence, range: NSRange(location: 0, length: ns.length))
                .map { ns.substring(with: $0.range(at: 1)) } ?? [] }()
        try check(examples.count == 2, "T7-C18: two examples in \(row.sentence)")
        guard examples.count == 2 else { continue }
        let tileProvider = row.tile == "codex" ? "codex" : "claude", other = tileProvider == "codex" ? "claude" : "codex"
        for (example, expected, effort, targets) in [(examples[0], row.stay, row.stayEffort, [tileProvider]),
                                                     (examples[1], row.move, row.moveEffort, [other, d6AppProvider(row.thread + [examples[1]])])] {
            guard case .template = ModelCorrection.readCorrection(example, knownModelIDs: known) else {
                try check(false, "T7-C18: \(example) is one template"); continue
            }
            try check(ExecutionSteering.isDirectCorrection(example), "T7-C18: \(example) is a direct correction")
            for target in targets {
                let sent = try d6Thread(row.thread + [example], provider: target)
                try check(sent.outcome == expected && sent.effort == effort, "T7-C17: \(example) on \(target) reads \(expected) at \(effort ?? "none") (\(sent.outcome), \(sent.effort ?? "none"))")
            }
        }
    }
    // T7-C8: content, codec, the generic 모델 word and exclusions without a comma get the item-4 sentence; no quote advice.
    for correction in ["그게 아니라 코덱스 말고 클로드로 해줘", "그게 아니라 코덱스가 짠 코드를 클로드가 리뷰해줘", "그게 아니라 h.264 코덱으로 인코딩해줘", "그게 아니라 코덱스 모델이 이거 하게 해줘"] {
        let read = try d6Thread([review, correction], provider: "claude")
        guard case .refused(let s) = read.outcome else { try check(false, "T7-C8: \(correction) is refused (\(read.outcome))"); continue }
        try check(itemFour(read.outcome) && s.hasPrefix("이 작업은 Claude에서 실행하도록 정해져 있는데") &&
                  !["따옴표", "in quotes", "send it again", "다시 보내", "'코덱'를"].contains(where: { s.contains($0) }), "T7-C8: \(correction) (\(s))")
    }
    try check({ if case .refused(let s) = (try? d6Thread([review, "그게 아니라 h.264 코덱으로 인코딩해줘"], provider: "claude"))?.outcome { return s.contains("'코덱'이(가)") }; return false }(), "T7-C8: the codec row names '코덱'이(가)")
    try check({ if case .refused(let s) = (try? d6Thread([review, "그게 아니라 코덱스 모델이 이거 하게 해줘"], provider: "claude"))?.outcome { return s.contains("문장에 '코덱스'이(가) 있어서") }; return false }(), "T7-C8: the 모델 row names only '코덱스'")
    // T7-C9: the prefixed provider class (critic conflict 26: '확실하지 않았어').
    let c9 = try d6Thread([review, t2, "그게 아니라 더 짧게 해줘"], provider: "claude")
    try check(c9.outcome == .refused("앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. 이 작업은 Claude에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '코덱스'이(가) 있어서 Claude와 Codex 중 어디서 실행할지 확실하지 않았어. Claude에서 실행하려면 '그게 아니라 클로드로 해줘'처럼, Codex에서 실행하려면 제공자를 Codex나 Auto로 고른 뒤 '그게 아니라 코덱스로 해줘'처럼 보내 줘."), "T7-C9 (\(c9.outcome))")
    // T8 C6, C8: a family of the other provider, and a provider template, behind a later correction on the Claude tile: the
    // prefix and the shortened tile sentence (T8-D1; T7-D6's Korean), one outcome clause; the advice ('choose Codex or Auto
    // and send it again') performed: the same thread on Codex and on Auto binds (T8-D3 (3)).
    for (refused, bound) in [("그게 아니라 sol로 해줘", D6Outcome.family("sol")), ("그게 아니라 코덱스로 해줘", D6Outcome.noConstraint)] {
        let name = bound == .noConstraint ? "C8" : "C6"
        for (latest, korean) in [("그게 아니라 더 짧게 해줘", true), ("Actually, make it shorter", false)] {
            let thread = [review, refused, latest]
            let read = try d6Thread(thread, provider: "claude")
            try check(read.outcome == d6Earlier(refused, korean: korean, tile: "claude") && d6Outcomes(d6Text(read.outcome)) == 1,
                      "T8 \(name) on claude: \(refused) behind \(latest) (\(read.outcome))")
            for target in ["codex", d6AppProvider(thread)] {
                let again = try d6Thread(thread, provider: target)
                try check(again.outcome == bound, "T8 \(name): sent again on \(target), \(thread.dropFirst()) binds (\(again.outcome))")
            }
        }
    }
    // T7-C10 (d): a medium effort takes 으로.
    let c10d = try d6Thread(["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 리즈닝 medium으로 해줘", t2], provider: "claude")
    try check({ if case .refused(let s) = c10d.outcome { return d6Examples(s).filter { $0.hasSuffix("리즈닝 medium으로 해줘") }.count == 2 }; return false }(), "T7-C10 (d): both examples end '리즈닝 medium으로 해줘' (\(c10d.outcome))")
    // T7-C11: an older refusal answers over an item-4 segment; after the effort answer the examples restate it.
    let exclusion = "그게 아니라 max 말고 해줘"
    let held = "앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. 고쳐 말한 문장에 'max'과(와) '말고'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra)."
    for thread in [[review, exclusion, t2], [review, exclusion, "그게 아니라 opus로 해줘", t2]] {
        let read = try d6Thread(thread, provider: "claude")
        try check(read.outcome == .refused(held), "T7-C11: \(thread.dropFirst()) answers with the older effort refusal (\(read.outcome))")
    }
    let answered = [review, exclusion, t2, "그게 아니라 리즈닝 high로 해줘"]
    let c11 = try d6Thread(answered, provider: "claude")
    try check({ if case .refused(let s) = c11.outcome { return s.hasPrefix(ModelCorrection.earlierPrefix(korean: true)) && d6Examples(s).contains("그게 아니라 클로드로 리즈닝 high로 해줘") && d6Examples(s).contains("그게 아니라 코덱스로 리즈닝 high로 해줘") }; return false }(), "T7-C11: after the answer the item-4 sentence restates high (\(c11.outcome))")
    let c11stay = try d6Thread(answered + ["그게 아니라 클로드로 리즈닝 high로 해줘"], provider: "claude")
    try check(c11stay.outcome == .noConstraint && c11stay.effort == "high", "T7-C11: its stay example binds (\(c11stay.outcome), \(c11stay.effort ?? "none"))")
    // T7-C14, C15, C16: a model word beside a cue, another routing word, an effort word, a quoted word beside a cue: 6b.
    for (thread, tile) in [([review, "그게 아니라 sol 말고"], "claude"), ([review, "Actually, don't use opus, just summarize the codex output"], "claude"),
                           ([review, "그게 아니라 코덱스가 리즈닝 high로 해줘"], "claude"), ([review, "그게 아니라 '코덱스'는 쓰지 마"], "claude"),
                           ([review, "Actually, don't use \"claude\" here"], "codex")] {
        let read = try d6Thread(thread, provider: tile)
        try check(read.outcome == sixB(thread.last!) && !itemFour(read.outcome), "T7-C14/C15/C16 on \(tile): \(thread.last!) keeps 6b (\(read.outcome))")
    }
    // T7-C19: the family sentence without a reading-dependent particle; re-sent on the other tile and on Auto it binds.
    let familyRows: [([String], String, String, String)] = [
        ([review, "그게 아니라 sol로 해줘"], "claude", "sol", "이 작업은 Claude에서 실행하도록 정해져 있어서 Codex의 sol 모델로 바꾸지 않았고 아무것도 실행하지 않았어. sol 모델로 실행하려면 제공자를 Codex나 Auto로 골라서 다시 보내 줘."),
        ([review, "그게 아니라 소네트로 해줘"], "codex", "sonnet", "이 작업은 Codex에서 실행하도록 정해져 있어서 Claude의 sonnet 모델로 바꾸지 않았고 아무것도 실행하지 않았어. sonnet 모델로 실행하려면 제공자를 Claude나 Auto로 골라서 다시 보내 줘."),
        (["Review this function", "Actually, use sonnet"], "codex", "sonnet", "This task is set to run on Codex, so it was not moved to sonnet, a Claude model, and nothing was run. To run sonnet, choose Claude or Auto and send it again."),
        (["Review this function", "Actually, use luna"], "claude", "luna", "This task is set to run on Claude, so it was not moved to luna, a Codex model, and nothing was run. To run luna, choose Codex or Auto and send it again."),
    ]
    for (thread, tile, family, sentence) in familyRows {
        let read = try d6Thread(thread, provider: tile)
        try check(read.outcome == .refused(sentence), "T7-C19 on \(tile): \(thread.last!) (\(read.outcome))")
        for target in [ModelCorrection.familyProvider(family), d6AppProvider(thread)] {
            let again = try d6Thread(thread, provider: target)
            try check(again.outcome == .family(family), "T7-C19: sent again on \(target), \(thread.last!) binds family \(family) (\(again.outcome))")
        }
    }
    // Unchanged: a provider template of the other provider (T1), an id of the other provider in a template (T6), a newer
    // template (S1), a family of the tile's own provider.
    let t1 = try d6Thread([review, "그게 아니라 코덱스로 해줘"], provider: "claude")
    try check(t1.outcome == .refused("이 작업은 Claude에서 실행하도록 정해져 있어서 Codex로 바꾸지 않았고 아무것도 실행하지 않았어. Codex에서 실행하려면 제공자를 Codex나 Auto로 골라서 다시 보내 줘."),
              "T1: the provider template keeps its sentence (\(t1.outcome))")
    try check((try d6Thread([review, "그게 아니라 gpt-5.6-sol로 해줘"], provider: "claude")).outcome == .outOfScope("gpt-5.6-sol"), "T6: an id template of the other provider is held, named")
    try check((try d6Thread([review, t2, "그게 아니라 sonnet으로 해줘"], provider: "claude")).outcome == .family("sonnet"), "S1: a newer template supersedes")
    try check((try d6Thread([review, "그게 아니라 opus로 해줘"], provider: "claude")).outcome == .family("opus") &&
              (try d6Thread([review, "그게 아니라 sol로 해줘"], provider: "codex")).outcome == .family("sol"), "a family of the tile's provider binds")
    // T7-C5: no Auto outcome of this group or of item 1's carries an item-4 marker. T7-C20: nothing new runs on a tile.
    var autoThreads = autoRows + rows.map { $0.thread } + familyRows.map { $0.0 }
    autoThreads += [[review, t2], [review, t3], [review, t7], c4, answered]
    for thread in autoThreads {
        let read = try d6Thread(thread, provider: d6AppProvider(thread))
        try check(!itemFour(read.outcome), "T7-C5: on Auto \(thread.dropFirst()) carries no item-4 sentence (\(read.outcome))")
    }
    for correction in [t2, t3, t7, "그게 아니라 sol로 해줘", "Actually, use luna", "그게 아니라 sol이 나을 것 같아", "Actually, don't use codex.",
                       "그게 아니라 코덱스 말고 클로드로 해줘", "그게 아니라 h.264 코덱으로 인코딩해줘", "그게 아니라 sol 말고"] {
        for tile in ["claude", "claude-chat"] {
            try check(!(try d6Thread([review, correction], provider: tile)).outcome.runs, "T7-C20: on \(tile), \(correction) does not run")
        }
    }
}

// MARK: Item 2, a refused correction and what supersedes it (S6D-L2, S6D-L3, S6D-L4)

// Fix design T8 (T8-D1, T8-D4; critic conflicts 2, 11, 28): the lead's literal sentence table (FIXES-6D "Sentence table"),
// copied unchanged here and into gate/sentences.py. Expected sentences, example words and languages are these literals or
// written by hand per row, never the product function that produces them; a literal that differs from the product is
// reported to the lead, never edited to match.
let d6PrefixKO = "앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. "
let d6PrefixEN = "An earlier correction is still unanswered, so nothing was run. "
/// The prefixed inner sentences (outcome clause removed, S6D-L3) of the 6b refusals the item-2 rows use; the effort example
/// carries the correction marker (S6D-L4d, critic conflict 2).
let d6Inner: [String: (ko: String, en: String)] = [
    "그게 아니라 max 말고 high로 해줘": (
        "고쳐 말한 문장에 'max', 'high'과(와) '말고'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra).",
        "The correction mentions 'max', 'high' together with '말고', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet. To change the reasoning, send only the level to use, for example 'Actually, reasoning: high' (low, medium, high, xhigh, max or ultra)."),
    "Actually, not max": (
        "고쳐 말한 문장에 'max'과(와) 'not'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra).",
        "The correction mentions 'max' together with 'not', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet. To change the reasoning, send only the level to use, for example 'Actually, reasoning: high' (low, medium, high, xhigh, max or ultra)."),
    "그게 아니라 다른 모델로 해줘": (
        "고쳐 말한 문장의 '다른 모델'은(는) 어떤 모델인지 정하지 않았어. 쓸 모델을 '모델 이름으로 해줘'처럼 말해 줘.",
        "'다른 모델' in the correction does not say which model. Please name the model to use, for example 'use <model id>'."),
    "그게 아니라 opus 말고 다른 거": (
        "고쳐 말한 문장에 'opus'과(와) '말고'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘.",
        "The correction contains 'opus' together with '말고', which reads as excluding a model or setting a condition. That cannot be applied yet. To choose the model, send only the one to use, for example 'use <model>'."),
    "Actually, use the best model": (
        "고쳐 말한 문장의 'best model'은(는) 어떤 모델인지 정하지 않았어. 쓸 모델을 '모델 이름으로 해줘'처럼 말해 줘.",
        "'best model' in the correction does not say which model. Please name the model to use, for example 'use <model id>'."),
    "Actually, not opus": (
        "고쳐 말한 문장에 'opus'과(와) 'not'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘.",
        "The correction contains 'opus' together with 'not', which reads as excluding a model or setting a condition. That cannot be applied yet. To choose the model, send only the one to use, for example 'use <model>'."),
]
/// The prefixed S6D-L5 family and provider-template sentences on a tile (T7-D6's Korean), keyed tile|segment.
let d6Tile: [String: (ko: String, en: String)] = [
    "claude|그게 아니라 sol로 해줘": (
        "이 작업은 Claude에서 실행하도록 정해져 있어서 Codex의 sol 모델로 바꾸지 않았어. sol 모델로 실행하려면 제공자를 Codex나 Auto로 골라서 다시 보내 줘.",
        "This task is set to run on Claude, so it was not moved to sol, a Codex model. To run sol, choose Codex or Auto and send it again."),
    "claude|그게 아니라 코덱스로 해줘": (
        "이 작업은 Claude에서 실행하도록 정해져 있어서 Codex로 바꾸지 않았어. Codex에서 실행하려면 제공자를 Codex나 Auto로 골라서 다시 보내 줘.",
        "This task is set to run on Claude, so it was not moved to Codex. To run on Codex, choose Codex or Auto and send it again."),
]
func d6Marker(korean: Bool) -> String { korean ? "그게 아니라 " : "Actually, " }
/// T8-D1: the refusal of an earlier correction behind a later one, in the language written for the row.
private func d6Earlier(_ refused: String, korean: Bool, tile: String = "*") -> D6Outcome {
    guard let inner = d6Tile[tile + "|" + refused] ?? d6Inner[refused] else { return .refused("<no literal for \(refused)>") }
    return .refused((korean ? d6PrefixKO : d6PrefixEN) + (korean ? inner.ko : inner.en))
}
/// T8-D3 (1): the whole-correction examples a sentence quotes, by their correction markers.
func d6MarkerExamples(_ sentence: String) -> [String] {
    let ns = sentence as NSString
    return (try? NSRegularExpression(pattern: "'((?:그게 아니라|Actually,)[^']*)'"))?.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        .map { ns.substring(with: $0.range(at: 1)) } ?? []
}
private func d6Text(_ outcome: D6Outcome) -> String { if case .refused(let s) = outcome { return s }; return "" }
private func d6Count(_ text: String, _ part: String) -> Int { text.components(separatedBy: part).count - 1 }
private func d6Outcomes(_ text: String) -> Int {
    ["아무것도 실행하지 않았어", "아무 모델도 실행하지 않았어", "nothing was run", "no model was run"].reduce(0) { $0 + d6Count(text, $1) }
}
private func runFix6dSuperseded(_ check: (Bool, String) throws -> Void) throws {
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘"
    let r1 = "그게 아니라 max 말고 high로 해줘"
    // R2, R7: an effort refusal, then an effort: runs the original id at that effort (refused before 6d).
    for thread in [[opus, r1, "그게 아니라 리즈닝 high로 해줘"], [opus, "Actually, not max", "Actually, reasoning: high"],
                   [opus, r1, "그게 아니라 더 짧게 해줘", "그게 아니라 리즈닝 high로 해줘"]] {
        let read = try d6Thread(thread)
        try check(read.outcome == .exact("claude-opus-4-8") && read.effort == "high", "S6D-L2: \(thread.dropFirst()) binds the id at high (\(read.outcome), \(read.effort ?? "none"))")
    }
    // R3, R4, R6, V6 and T8 C1, C3b, C4, C5, C10: the whole prefixed sentence (T8-D1); the latest correction's language
    // is written by hand (T8-D4).
    let rows: [([String], String, Bool, String)] = [
        ([opus, "그게 아니라 다른 모델로 해줘", "그게 아니라 리즈닝 high로 해줘"], "그게 아니라 다른 모델로 해줘", true, "C5"),
        ([opus, "그게 아니라 다른 모델로 해줘", "그게 아니라 더 짧게 해줘"], "그게 아니라 다른 모델로 해줘", true, "C5"),
        ([opus, "그게 아니라 다른 모델로 해줘", "Actually, make it shorter"], "그게 아니라 다른 모델로 해줘", false, "C5"),
        ([opus, "그게 아니라 opus 말고 다른 거", "그게 아니라 더 짧게 해줘"], "그게 아니라 opus 말고 다른 거", true, "C5"),
        ([opus, "Actually, not opus", "그게 아니라 리즈닝 high로 해줘"], "Actually, not opus", true, "C5"),
        ([opus, "Actually, use the best model", "그게 아니라 더 짧게 해줘"], "Actually, use the best model", true, "C5"),
        ([opus, r1, "그게 아니라 더 짧게 해줘"], r1, true, "V6"),
        ([opus, r1, "Actually, make it shorter"], r1, false, "C1"),
        ([opus, "Actually, not max", "그게 아니라 더 짧게 해줘"], "Actually, not max", true, "C4"),
        ([opus, r1, "Actually, keep the 테스트 as they are"], r1, false, "C10"),
        ([opus, r1, "Actually, not max", "Actually, use opus"], "Actually, not max", false, "C3b"),
        ([opus, "Actually, not max", r1, "그게 아니라 opus로 해줘"], r1, true, "C3b"),
    ]
    for (thread, refused, korean, name) in rows {
        let read = try d6Thread(thread)
        try check(read.outcome == d6Earlier(refused, korean: korean) && d6Outcomes(d6Text(read.outcome)) == 1,
                  "S6D-L2/L3: T8 \(name): \(thread.dropFirst()) stays refused with the prefix, naming \(refused) (\(read.outcome))")
    }
    // The lead's prefix texts.
    try check(ModelCorrection.earlierPrefix(korean: true) == d6PrefixKO && ModelCorrection.earlierPrefix(korean: false) == d6PrefixEN, "S6D-L2: the prefix texts")
    // V6 in full: the inner effort sentence without its outcome clause.
    let v6 = try d6Thread([opus, r1, "그게 아니라 더 짧게 해줘"])
    try check(v6.outcome == .refused("앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. 고쳐 말한 문장에 'max', 'high'과(와) '말고'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra)."),
              "S6D-L3/L4d: V6's sentence (\(v6.outcome))")
    // R5: a newer template supersedes a model refusal (unchanged).
    try check((try d6Thread([opus, "그게 아니라 다른 모델로 해줘", "그게 아니라 sonnet으로 해줘"])).outcome == .family("sonnet"), "R5: a newer template supersedes")
    // R8, R9 (S6D-L4; T8 C2, C3): an older effort refusal, then a model template without an effort: held with the prefixed
    // effort sentence in the language written for the row; the template with its own effort runs; the example taken from
    // the held sentence is a direct correction (S6D-L4d, critic conflict 2) and, sent as written, binds as written here.
    for (refusal, template, own, korean, expected) in [("Actually, not max", "Actually, use opus", "Actually, use opus at high", false, D6Outcome.family("opus")),
                                                       (r1, "그게 아니라 opus로 해줘", "그게 아니라 opus high로 해줘", true, D6Outcome.family("opus")),
                                                       (r1, "그게 아니라 claude-opus-4-8로 해줘", "그게 아니라 claude-opus-4-8 high로 해줘", true, D6Outcome.exact("claude-opus-4-8"))] {
        let held = try d6Thread([opus, refusal, template])
        try check(held.outcome == d6Hold(refusal == r1 ? "'max', 'high'" : "'max'", refusal == r1 ? "말고" : "not", korean: korean) &&
                  held.outcome == d6Earlier(refusal, korean: korean),
                  "S6D-L4: T8 C2/C3: \(refusal) then \(template) holds with the exact hold sentence (S6D-L4d) (\(held.outcome))")
        let ownRead = try d6Thread([opus, refusal, own])
        try check(ownRead.outcome.runs && ownRead.effort == "high", "S6D-L4: \(own) answers the effort and runs (\(ownRead.outcome), \(ownRead.effort ?? "none"))")
        let examples = d6MarkerExamples(d6Text(held.outcome))
        try check(examples == [korean ? "그게 아니라 리즈닝 high로 해줘" : "Actually, reasoning: high"] && examples.allSatisfy(ExecutionSteering.isDirectCorrection),
                  "S6D-L4d: T8 C2/C3: the hold quotes one marked effort example, a direct correction (\(examples))")
        for example in examples {
            let next = try d6Thread([opus, refusal, template, example])
            try check(next.outcome == expected && next.effort == "high", "S6D-L4: T8 C2/C3: the example \(example) sent next binds \(expected) at high (\(next.outcome))")
        }
        // An effort named between them answers the refusal: the template runs as before 6d.
        let answered = try d6Thread([opus, refusal, "그게 아니라 리즈닝 high로 해줘", template]), alone = try d6Thread([opus, template])
        try check(answered.outcome == alone.outcome && answered.effort == "high",
                  "S6D-L4a: an effort named between the refusal and the template answers it, and its level carries (\(answered.outcome), \(answered.effort ?? "none"))")
    }
    // The grid (T8 C9): {effort refusal, model refusal} x {effort-only, neutral, template without / with an effort} on every
    // tile; every cell that stays refused is compared whole, each latest correction with its language written by hand.
    let originals = [opus, "gpt-6.1-sol로 이 함수 리뷰해줘", "이 함수 리뷰해줘", "Review this function"]
    let effortRefusals = [r1, "Actually, not max"], modelRefusals = ["그게 아니라 다른 모델로 해줘", "그게 아니라 opus 말고 다른 거", "Actually, use the best model"]
    let efforts = [("그게 아니라 리즈닝 high로 해줘", "high", true), ("Actually, reasoning: low", "low", false)]
    let neutrals = [("그게 아니라 더 짧게 해줘", true), ("Actually, keep the tests.", false)]
    for tile in ["auto", "claude", "codex"] {
        let family = tile == "codex" ? "sol" : "opus"
        let bare = [("그게 아니라 \(family)로 해줘", true), ("Actually, use \(family)", false)], withEffort = ["그게 아니라 \(family) high로 해줘", "Actually, use \(family) at high"]
        for original in originals {
            for refusal in effortRefusals + modelRefusals {
                let isEffort = effortRefusals.contains(refusal)
                for (effort, value, korean) in efforts {
                    let read = try d6Thread([original, refusal, effort], provider: tile)
                    if isEffort {
                        let alone = try d6Thread([original, effort], provider: tile)
                        try check(read.outcome == alone.outcome && read.effort == value, "grid \(tile): effort refusal then \(effort) reads as [original, \(effort)] (\(read.outcome))")
                    } else {
                        try check(read.outcome == d6Earlier(refusal, korean: korean, tile: tile), "grid \(tile): T8 C9: model refusal then \(effort) stays refused, prefixed (\(read.outcome))")
                    }
                }
                for (neutral, korean) in neutrals {
                    let read = try d6Thread([original, refusal, neutral], provider: tile)
                    try check(read.outcome == d6Earlier(refusal, korean: korean, tile: tile), "grid \(tile): T8 C9: \(refusal) then a neutral correction stays refused, prefixed (\(read.outcome))")
                    // The sentence's example, sent next, binds as it says: the effort example (taken from the produced
                    // sentence, T8-D3) reads as [original, example] (the original's own model, held where it is out of
                    // the tile's scope); after a model refusal the tile's own family template binds the family.
                    let next = isEffort ? (d6MarkerExamples(d6Text(read.outcome)).first ?? "<no example>") : (korean ? bare[0].0 : bare[1].0)
                    let answered = try d6Thread([original, refusal, neutral, next], provider: tile)
                    let expected = try isEffort ? d6Thread([original, next], provider: tile) : (outcome: D6Outcome.family(family), effort: nil as String?)
                    try check(answered.outcome == expected.outcome && (isEffort ? answered.effort == "high" : answered.outcome.runs),
                              "grid \(tile): T8 C9: after \(refusal) and a neutral correction, \(next) binds as it says (\(answered.outcome), \(answered.effort ?? "none"))")
                }
                for (template, korean) in bare {
                    let read = try d6Thread([original, refusal, template], provider: tile)
                    if isEffort {
                        try check(read.outcome == d6Earlier(refusal, korean: korean, tile: tile), "grid \(tile): T8 C9: effort refusal then \(template) holds (S6D-L4) (\(read.outcome))")
                    } else {
                        let alone = try d6Thread([original, template], provider: tile)
                        try check(read.outcome == alone.outcome && read.effort == alone.effort, "grid \(tile): model refusal then \(template) reads as [original, template] (\(read.outcome))")
                    }
                }
                for template in withEffort {
                    let read = try d6Thread([original, refusal, template], provider: tile), alone = try d6Thread([original, template], provider: tile)
                    try check(read.outcome == alone.outcome && read.effort == alone.effort && read.effort == "high",
                              "grid \(tile): \(refusal) then \(template) reads as [original, template] (\(read.outcome))")
                }
            }
        }
    }
}

// MARK: Item 3, an effort plus model talk the lists miss (S6D-L7)

private final class D6Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String] = []
    func add(_ system: String) { lock.lock(); value.append(system); lock.unlock() }
    var systems: [String] { lock.lock(); defer { lock.unlock() }; return value }
}
private final class D6Box<T>: @unchecked Sendable { var value: T? }
/// Run an async body to its end from the synchronous fixture.
private func d6Await<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
    let semaphore = DispatchSemaphore(value: 0), box = D6Box<T>()
    Task.detached { box.value = await body(); semaphore.signal() }
    semaphore.wait()
    return box.value!
}
private let d6Active = LocalModelSelection.candidates[LocalModelSelection.candidates.count - 1]
private let d6Installed: LocalRequestClassifier.Inventory = { [d6Active.name] }
private func d6Stub(_ answer: CorrectionCheck.Answer, capture: D6Capture) -> LocalRequestClassifier.AskFor {
    { _ in { system, _ in capture.add(system); return #"{"answer":""# + answer.rawValue + #""}"# } }
}

private func runFix6dEffortQuestion(_ check: (Bool, String) throws -> Void) throws {
    let known = try D6S3.knownModelIDs()
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", sol = "gpt-6.1-sol로 이 함수 리뷰해줘"
    // The compiled question is the measured candidate, byte for byte (stage6d/impl/measure: chosen.json).
    try check(RCCRuntimeContract.digest(Data(CorrectionCheck.effortSystemPrompt.utf8)) == "79b174f52f8b65731e99dc70e4eab232a56ae23419ecb57a3046eea68cffdd99" &&
              CorrectionCheck.effortPromptVersion == "local_corr_v2_e1",
              "the effort question is candidate a as measured, and its version is local_corr_v2_e1")
    // The bare effort forms keep 6b's reading and are never asked (L3, E5, E6, E8, V3).
    for bare in ["Actually, reasoning: high", "그게 아니라 리즈닝 high로 해줘", "Actually, use high reasoning", "그게 아니라 리즈닝 낮춰줘",
                 "그게 아니라 추론 high로 해줘", "Actually, reasoning: low!"] {
        try check(CorrectionCheck.effortOnlyForm(bare) && !CorrectionCheck.effortReading(bare, knownModelIDs: known), "a bare effort form: \(bare)")
        try check(CorrectionCheck.scope(request: fix6dFollow(opus, [bare]), knownModelIDs: known) == .skip(.latestEffort), "a bare effort form is never asked: \(bare)")
        let read = try d6Thread([opus, bare], answers: [bare: .yes])
        try check(read.outcome == .exact("claude-opus-4-8") && read.effort != nil, "a bare effort form reads as 6b whatever an answer says (\(read.outcome))")
    }
    // A bare form the legacy reading takes no effort from ("high" without a reasoning word, the English relative form) is
    // no item 3 correction: 6b reads nothing from it, so 6c's question asks it as in 6c (the 6c sentence on yes, 6b's
    // reading on no); item 3 changes nothing for it.
    for unread in ["Actually, lower the reasoning.", "그게 아니라 high로 해줘"] {
        let korean = d6Stated(unread)
        let scoped = CorrectionCheck.scope(request: fix6dFollow(opus, [unread]), knownModelIDs: known)
        let askedAs6c: Bool = { if case .segment = scoped { return true }; return false }()
        try check(CorrectionCheck.effortOnlyForm(unread) && !CorrectionCheck.effortReading(unread, knownModelIDs: known) && askedAs6c,
                  "6b reads nothing from \(unread): asked as in 6c (\(scoped))")
        let yes = try d6Thread([opus, unread], answers: [unread: .yes]), no = try d6Thread([opus, unread], answers: [unread: .no])
        try check(yes.outcome == .refused(stage6dRefusalSentence(korean: korean, word: "opus", chatClosed: false)) && no.outcome == .exact("claude-opus-4-8"),
                  "T8 C12b: \(unread): the 6c sentence on yes, 6b's reading on no (\(yes.outcome); \(no.outcome))")
    }
    // Asked, with the effort question: an effort plus other words (L1, L2, L4, E9).
    let asked = ["Actually, use a different LLM at high reasoning", "그게 아니라 다른 엔진으로 리즈닝 high로 해줘", "Actually, at high reasoning and keep it short",
                 "그게 아니라 리즈닝은 high로 하고 더 짧게 해줘"]
    for correction in asked {
        try check(CorrectionCheck.effortReading(correction, knownModelIDs: known) && !CorrectionCheck.effortOnlyForm(correction),
                  "6b reads only an effort from: \(correction)")
        try check(CorrectionCheck.scope(request: fix6dFollow(opus, [correction]), knownModelIDs: known) == .segment(correction), "asked: \(correction)")
        let korean = d6Stated(correction)
        for answer in [CorrectionCheck.Answer.yes, .unsure] {
            let read = try d6Thread([opus, correction], answers: [correction: answer])
            try check(read.outcome == .refused(stage6dEffortSentence(korean: korean, word: "opus", chatClosed: false)), "\(answer): refused with the effort sentence (\(read.outcome))")
        }
        for answers in [[correction: CorrectionCheck.Answer.no], nil] as [[String: CorrectionCheck.Answer]?] {
            let read = try d6Thread([opus, correction], answers: answers)
            try check(read.outcome == .exact("claude-opus-4-8") && read.effort == "high", "no or no answer: 6b's reading, the id at high (\(read.outcome))")
        }
        // Only the latest correction's answer counts, as in 6c: an older asked correction is read as 6b.
        let older = try d6Thread([opus, correction, "그게 아니라 3번만 다시 해줘"], answers: [correction: .yes])
        try check(older.outcome == .exact("claude-opus-4-8") && older.effort == "high", "an older correction's answer is not read (\(older.outcome))")
        // No older constraint: not asked, 6b's reading.
        try check(CorrectionCheck.scope(request: fix6dFollow("이 함수 리뷰해줘", [correction]), knownModelIDs: known) == .skip(.noOlderConstraint),
                  "no older constraint: not asked (\(correction))")
    }
    // The call asks the effort question for a segment with an effort and the 6c question otherwise; the receipt line
    // names the question asked.
    let capture = D6Capture()
    func run(_ segment: String) -> CorrectionCheck.Receipt {
        let ask = d6Stub(.yes, capture: capture)
        return d6Await { await CorrectionCheck.check([segment], timeout: 5, inventory: d6Installed, ask: ask, active: d6Active) }
    }
    let effortReceipt = run(asked[2]), neutralReceipt = run("그게 아니라 더 짧게 해줘")
    try check(capture.systems == [CorrectionCheck.effortSystemPrompt, CorrectionCheck.systemPrompt] &&
              effortReceipt.answers == [asked[2]: .yes] && neutralReceipt.answers == ["그게 아니라 더 짧게 해줘": .yes],
              "the effort question for an effort correction, the 6c question for the other (\(capture.systems.count) calls)")
    try check(effortReceipt.publicLine.contains("(local_corr_v2_e1)") && neutralReceipt.publicLine.contains("(" + CorrectionCheck.promptVersion + ")") &&
              !effortReceipt.publicLine.contains("짧게") && !effortReceipt.publicLine.contains("reasoning"),
              "the receipt line names the question, never the text: \(effortReceipt.publicLine)")
    // The sentence's examples bind as they say when sent next, on every tile they can appear on (S6-L83, S6D-L10).
    let threads: [(String, String, String, D6Outcome)] = [(opus, "auto", "opus", .exact("claude-opus-4-8")), (opus, "claude", "opus", .exact("claude-opus-4-8")),
                                                           (sol, "codex", "sol", .exact("gpt-6.1-sol")), ("코덱스로 이 함수 리뷰해줘", "auto", "sol", .noConstraint)]
    for (original, tile, word, kept) in threads {
        for correction in [asked[1], asked[2]] {
            let korean = d6Stated(correction)
            let thread = [original, correction]
            let provider = tile == "auto" ? d6AppProvider(thread) : tile
            let refused = try d6Thread(thread, provider: provider, answers: [correction: .yes])
            try check(refused.outcome == .refused(stage6dEffortSentence(korean: korean, word: word, chatClosed: false)),
                      "T8 C12 on \(tile) (\(original.prefix(10))): refused, the example word \(word) (\(refused.outcome))")
            // T8-D3 (1): the examples are taken from the produced sentence, never rebuilt from the fixture's word.
            var sentence = ""
            if case .refused(let s) = refused.outcome { sentence = s }
            let examples = d6MarkerExamples(sentence)
            try check(examples.count == 2 && examples.allSatisfy(ExecutionSteering.isDirectCorrection), "T8 C12 on \(tile): two direct examples \(examples)")
            // The effort-only example keeps the thread's model (or no constraint) at high; the other binds the family at high.
            for example in examples {
                let expected = example.contains(word) ? D6Outcome.family(word) : kept
                let next = thread + [example]
                let read = try d6Thread(next, provider: tile == "auto" ? d6AppProvider(next) : tile, answers: [example: .yes])
                try check(read.outcome == expected && read.effort == "high",
                          "T8 C12 on \(tile): the example \(example) binds as it says (\(read.outcome), \(read.effort ?? "none"))")
            }
        }
    }
}

// MARK: T5, one language per correction thread (fix design T5-D1, D2, D4; S6D-L8, S6D-L14)

/// The script most words of `text` are in: "ko" when words with a Hangul letter (syllables or jamo) outnumber the words
/// with Latin letters and no Hangul, else "en". It does not use OS1ReplyLanguage (fix design T5).
private func d6Lang(_ text: String) -> String {
    var korean = 0, latin = 0
    for word in text.split(whereSeparator: { $0.isWhitespace }) {
        let values = word.unicodeScalars.map(\.value)
        if values.contains(where: { (0x1100...0x11FF).contains($0) || (0x3130...0x318F).contains($0) || (0xA960...0xA97F).contains($0) ||
                                    (0xAC00...0xD7A3).contains($0) || (0xD7B0...0xD7FF).contains($0) }) { korean += 1 }
        else if values.contains(where: { (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }) { latin += 1 }
    }
    return korean > latin ? "ko" : "en"
}
/// Runs `body` with the interface language ko, then en (OS1_INTERFACE_LANGUAGE), and restores the previous value.
private func d6UnderBothInterfaces(_ body: (String) throws -> Void) throws {
    let previous = ProcessInfo.processInfo.environment["OS1_INTERFACE_LANGUAGE"]
    defer {
        if let previous { setenv("OS1_INTERFACE_LANGUAGE", previous, 1) } else { unsetenv("OS1_INTERFACE_LANGUAGE") }
        OS1Localization.invalidate()
    }
    for interface in ["ko", "en"] {
        setenv("OS1_INTERFACE_LANGUAGE", interface, 1); OS1Localization.invalidate()
        try body(interface)
    }
}
/// Runs `body` with OS1_OUTPUT_LANGUAGE set to `language` (the production default path of the response language), and
/// restores the previous value afterwards.
private func d6WithOutputLanguage<T>(_ language: String, _ body: () throws -> T) rethrows -> T {
    let previous = ProcessInfo.processInfo.environment["OS1_OUTPUT_LANGUAGE"]
    setenv("OS1_OUTPUT_LANGUAGE", language, 1); OS1Localization.invalidate()
    defer {
        if let previous { setenv("OS1_OUTPUT_LANGUAGE", previous, 1) } else { unsetenv("OS1_OUTPUT_LANGUAGE") }
        OS1Localization.invalidate()
    }
    return try body()
}
/// The sentence OS-1 shows for a refused thread under the response language `output` (nil: the default path).
private func d6Message(_ segments: [String], provider: String = "auto", answers: [String: CorrectionCheck.Answer]? = nil,
                       output: String? = "auto") throws -> String {
    let input = try d6Input(segments, provider: provider, answers: answers)
    guard let output else { return D6BB.unresolvedIntentMessage(input) }
    return D6BB.unresolvedIntentMessage(input, outputLanguage: output)
}
/// The thread's own language under the response language `output`: the language its receipt note and the CLI reply take.
private func d6ThreadLanguage(_ segments: [String], output: String = "auto") -> String {
    OS1ReplyLanguage.pick("ko", "en", language: OS1ReplyLanguage.forRequest(fix6dFollow(segments[0], Array(segments.dropFirst())),
                                                                            outputLanguage: output))
}
/// T5: a prefixed refusal in one language: the prefix in it, the rest's words in it, and exactly one outcome clause, in
/// that language, none in the other.
private func d6PrefixedIn(_ text: String, korean: Bool) -> Bool {
    let prefix = ModelCorrection.earlierPrefix(korean: korean)
    guard text.hasPrefix(prefix) else { return false }
    let ko = d6Count(text, "아무것도 실행하지 않았어"), en = d6Count(text, "nothing was run")
    return d6Lang(String(text.dropFirst(prefix.count))) == (korean ? "ko" : "en") && (korean ? ko == 1 && en == 0 : en == 1 && ko == 0)
}
private func d6Sentence(_ reading: ModelCorrection.Reading) -> String? { if case .refused(let sentence) = reading { return sentence }; return nil }

private func runFix6dThreadLanguage(_ check: (Bool, String) throws -> Void) throws {
    let known = try D6S3.knownModelIDs()
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", opusEN = "Review this function with claude-opus-4-8"
    let mixed = "Actually, use another model for the 보고서 summary"
    var refused: [(thread: [String], provider: String, answers: [String: CorrectionCheck.Answer]?)] = []
    try d6UnderBothInterfaces { interface in
        refused = []
        // K1: the latest correction's own refusal follows the one rule on a mixed-script correction, not its Hangul.
        for (thread, provider) in [([opus, mixed], "auto"), (["Review this function", "Actually, have 코덱스 do it"], "claude"),
                                   ([opus, "Actually, not max for 함수 A"], "auto")] {
            let sentence = try d6Message(thread, provider: provider)
            let own = d6Sentence(ModelCorrection.readCorrection(thread[1], knownModelIDs: known, outputLanguage: "auto"))
            try check(try d6Thread(thread, provider: provider).outcome.isRefused && d6Lang(sentence) == "en" && (provider != "auto" || own == sentence),
                      "K1 (\(interface)): '\(thread[1])' is refused in English, the one rule's language: \(sentence)")
            refused.append((thread, provider, nil))
        }
        // K2: an older correction's refusal takes the thread's language, prefix and inner sentence; its example binds.
        let k2: [([String], Bool, String?)] = [
            ([opus, "Actually, not max", "Actually, keep the 테스트 as they are"], false,
             "An earlier correction is still unanswered, so nothing was run. The correction mentions 'max' together with 'not', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet. To change the reasoning, send only the level to use, for example 'Actually, reasoning: high' (low, medium, high, xhigh, max or ultra)."),
            ([opus, mixed, "Actually, also check the 테스트 file"], false, nil),
            ([opus, mixed, "그게 아니라 표로 정리해 줘"], true,
             "앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. 고쳐 말한 문장의 'another model'은(는) 어떤 모델인지 정하지 않았어. 쓸 모델을 '모델 이름으로 해줘'처럼 말해 줘."),
            ([opusEN, "그게 아니라 다른 모델로 해줘", "Actually, make it shorter"], false, nil),
        ]
        for (thread, korean, exact) in k2 {
            let sentence = try d6Message(thread)
            try check(d6PrefixedIn(sentence, korean: korean) && (exact == nil || sentence == exact),
                      "K2 (\(interface)): an older correction's refusal is in the thread's language (\(korean ? "Korean" : "English")): \(sentence)")
            refused.append((thread, "auto", nil))
        }
        let k2a = try d6Thread(k2[0].0 + ["Actually, reasoning: high"]), k2b = try d6Thread(k2[1].0 + ["Actually, use opus"])
        try check(k2a.outcome == .exact("claude-opus-4-8") && k2a.effort == "high" && k2b.outcome == .family("opus"),
                  "K2 (\(interface)): the examples bind as they say (\(k2a.outcome), \(k2a.effort ?? "none"); \(k2b.outcome))")
        // K3: a latest correction with no Korean or Latin words leaves the older parts' language.
        for (thread, korean) in [([opus, "그게 아니라 max 말고 high로 해줘", "123"], true), ([opusEN, "Actually, not max", "123"], false)] {
            let sentence = try d6Message(thread)
            try check(d6PrefixedIn(sentence, korean: korean) && d6ThreadLanguage(thread) == (korean ? "ko" : "en"),
                      "K3 (\(interface)): a correction without words leaves the older parts' language: \(sentence)")
            refused.append((thread, "auto", nil))
        }
        let k3 = try d6Thread([opus, "그게 아니라 max 말고 high로 해줘", "123", "그게 아니라 리즈닝 high로 해줘"])
        try check(k3.outcome == .exact("claude-opus-4-8") && k3.effort == "high", "K3 (\(interface)): its example binds (\(k3.outcome), \(k3.effort ?? "none"))")
        // K4: the 6c and item 3 refusals take the thread's language (8a's cross-release-2, in CorrectionReading).
        let k4: [([String], String, Bool)] = [([opus, "??"], stage6dRefusalSentence(korean: true, word: "opus", chatClosed: false), true),
            ([opusEN, "??"], stage6dRefusalSentence(korean: false, word: "opus", chatClosed: false), true),
            ([opus, "Actually, use something stronger for the 보고서 summary"], stage6dRefusalSentence(korean: false, word: "opus", chatClosed: false), true),
            ([opus, "Actually, use a different LLM for the 보고서 at high reasoning"], stage6dEffortSentence(korean: false, word: "opus", chatClosed: false), false)]
        for (thread, sentence, sixC) in k4 {
            let latest = thread[1], answers: [String: CorrectionCheck.Answer] = [thread[1]: .yes]
            let premise = sixC ? CorrectionCheck.readsNothing(latest, knownModelIDs: known) : CorrectionCheck.effortReading(latest, knownModelIDs: known)
            let read = try d6Thread(thread, answers: answers)
            try check(premise && read.outcome == .refused(sentence), "K4 (\(interface)): '\(latest)' gets the \(sixC ? "6c" : "item 3") sentence in the thread's language (\(read.outcome))")
            refused.append((thread, "auto", answers))
        }
        // K5: a pinned response language reaches every correction sentence, explicitly and on the default path.
        let k5: [([String], String, String, String?)] = [(["이 함수 리뷰해줘", "그게 아니라 sol로 해줘"], "claude", "en-US", "sol"),
            (["Review this function", "Actually, use luna"], "claude", "ko-KR", "luna"), ([opus, "그게 아니라 다른 모델로 해줘"], "auto", "en-US", nil),
            ([opusEN, "Actually, use another model", "Actually, make it shorter"], "auto", "ko-KR", nil)]
        for (thread, provider, output, word) in k5 {
            let sentence = try d6Message(thread, provider: provider, output: output), language = d6ThreadLanguage(thread, output: output)
            let shape = thread.count > 2 ? d6PrefixedIn(sentence, korean: language == "ko") : d6Lang(sentence) == language
            try check(try d6Thread(thread, provider: provider).outcome.isRefused && language == (output == "ko-KR" ? "ko" : "en") && shape &&
                      (word.map { sentence.contains($0) } ?? true),
                      "K5 (\(interface)): under \(output) the sentence is in \(language)\(word.map { " and names \($0)" } ?? ""): \(sentence)")
        }
        let k5e = try d6WithOutputLanguage("en-US") { try d6Message([opus, "그게 아니라 다른 모델로 해줘"], output: nil) }
        try check(d6Lang(k5e) == "en" && OS1Localization.outputLanguage == "auto",
                  "K5 (\(interface)): the default path honours a pinned response language, and the pin is restored (\(OS1Localization.outputLanguage)): \(k5e)")
        // K6: an NFD-encoded Korean correction reads Korean.
        let nfd = "그게 아니라 다른 모델로 해줘".decomposedStringWithCanonicalMapping, nfdShort = "그게 아니라 더 짧게 해줘".decomposedStringWithCanonicalMapping
        let k6a = try d6Message([opus, nfd]), k6b = try d6Message([opus, "그게 아니라 다른 모델로 해줘", nfdShort])
        try check(try d6Thread([opus, nfd]).outcome.isRefused && d6Lang(k6a) == "ko" && d6PrefixedIn(k6b, korean: true),
                  "K6 (\(interface)): NFD Korean reads Korean: \(k6a) | \(k6b)")
        refused.append(([opus, nfd], "auto", nil)); refused.append(([opus, "그게 아니라 다른 모델로 해줘", nfdShort], "auto", nil))
        // K7: the sentence and its receipt note are in one language, under every response language.
        for (thread, provider, answers) in refused {
            for output in ["auto", "ko-KR", "en-US"] {
                let sentence = try d6Message(thread, provider: provider, answers: answers, output: output)
                try check(d6Lang(sentence) == d6ThreadLanguage(thread, output: output),
                          "K7 (\(interface), \(output)): the sentence is in its receipt note's language (\(d6ThreadLanguage(thread, output: output))): \(sentence)")
            }
        }
    }
}

// MARK: T1b, a carried provider's mark (fix design T1b-4) and the task replacement (T1b-1)

private func runFix6dCarriedMark(_ check: (Bool, String) throws -> Void) throws {
    // C10: a task replacement carries nothing.
    for thread in [["코덱스로 이 함수 리뷰해줘", "그거 하지 말고 이 파일 정리해줘"], ["이 함수 리뷰해줘", "그게 아니라 코덱스한테 시켜줘", "그거 하지 말고 이 파일 정리해줘"]] {
        try check(d6AppProvider(thread) == "auto", "T1b C10: a task replacement keeps its own provider (\(d6AppProvider(thread)))")
    }
    // C9: the mark survives the encoding, the shrink loop included, and the host reads it.
    let carried = try SessionHandoff(transcript: "USER:\nreview this", source: nil, providerCarried: true).encoded()
    // The init keeps the last 150,000 bytes; quotes and newlines escape to two bytes each, so this transcript goes
    // through encoded()'s shrink loop (premise: the decoded transcript shrank).
    let big = try SessionHandoff(transcript: String(repeating: "\"\n", count: 75_000), source: nil, providerCarried: true).encoded()
    try check(((try? SessionHandoff.decode(big))?.transcript.utf8.count ?? 150_000) < 150_000,
              "T1b C9: premise: the escaped transcript goes through the shrink loop")
    let plain = try SessionHandoff(transcript: "USER:\nreview this", source: nil).encoded()
    try check(SessionHandoff.providerCarried(carried) && SessionHandoff.providerCarried(big) && big.utf8.count <= 190_000 &&
              !SessionHandoff.providerCarried(plain) && !plain.contains("providerCarried"),
              "T1b C9: the carried mark survives the encoding and the shrink loop; other handoffs omit the key")
    let table: [(String, String?, Bool)] = [("auto", nil, true), ("codex", nil, false), ("codex", carried, true), ("claude", carried, true),
                                            ("codex", plain, false), ("codex", "USER:\nlegacy plain text", false), ("claude", big, true),
                                            ("claude-chat", carried, false), ("auto", carried, true)]
    for (preference, context, expected) in table {
        try check(SessionHandoff.readsAsAuto(preference: preference, context: context) == expected,
                  "T1b C9: readsAsAuto(\(preference), \(context == nil ? "nil" : context == carried || context == big ? "carried" : "unmarked")) == \(expected)")
    }
}

// MARK: T1b C7 (the builder's pins for a named provider at 0%, T1b-3's interim until owner question 1) and C12 (S6D-L15)

private func runFix6dNamedCapacity(_ check: (Bool, String) throws -> Void) throws {
    let p1 = ["코덱스로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"], p3 = ["클로드한테 이 함수 리뷰 시켜줘", "Actually, make it shorter"]
    func input(_ thread: [String], _ preference: String, codex: Int, claude: Int) throws -> D6BB.Input {
        var value = try D6S3.legacy(fix6dFollow(thread[0], Array(thread.dropFirst())), preference: preference)
        value.capacityPlan = .init(codex: codex, claude: claude)
        return value
    }
    func probe(_ value: D6BB.Input) -> [String] { D6BB.providersToProbe(value).sorted() }
    // C7: a provider the thread names (carried) at 0% is probed and authorized at 100; Auto probes the other one.
    for (thread, named, other, codex, claude) in [(p1, "codex", "claude", 0, 100), (p3, "claude", "codex", 100, 0)] {
        let carried = try input(thread, named, codex: codex, claude: claude), auto = try input(thread, "auto", codex: codex, claude: claude)
        let plan = D6BB.authorizationCapacity(carried.capacityPlan, provider: named, preference: named, explicitSurfaces: nil)
        try check(probe(carried) == [named] && (named == "codex" ? plan?.codex : plan?.claude) == 100 && probe(auto) == [other],
                  "T1b C7: \(named) at 0%: the named preference probes [\(named)] at 100, Auto probes [\(other)] (\(probe(carried)), \(probe(auto)))")
    }
    // C7: with Claude unavailable at Codex 0%, Auto holds (quota: nothing to probe; pins: the build refuses); a named
    // Codex runs in both cases.
    var quota = try input(p1, "auto", codex: 0, claude: 100); quota.claudeAccountQuotaBackoff = true
    var quotaCodex = try input(p1, "codex", codex: 0, claude: 100); quotaCodex.claudeAccountQuotaBackoff = true
    try check(probe(quota).isEmpty && probe(quotaCodex) == ["codex"],
              "T1b C7: Claude's quota at Codex 0%: Auto probes nothing, the named Codex runs (\(probe(quota)), \(probe(quotaCodex)))")
    var pins = try input(p1, "auto", codex: 0, claude: 100); pins.claudePinsUnverified = "Claude CLI pins not verified; Claude is not run"
    var pinsCodex = try input(p1, "codex", codex: 0, claude: 100); pinsCodex.claudePinsUnverified = pins.claudePinsUnverified
    var pinsRefused = false
    do { _ = try D6BB.build(pins) } catch D6BB.Failure.claudePinsUnverified { pinsRefused = true } catch {}
    try check(pinsRefused && probe(pinsCodex) == ["codex"],
              "T1b C7: Claude's pins unverified at Codex 0%: Auto's build refuses, the named Codex runs (\(pinsRefused), \(probe(pinsCodex)))")
    // C7: a named provider never lifts "Codex hidden".
    var hidden = try input(p1, "codex", codex: 100, claude: 100); hidden.showCodex = false
    try check(probe(hidden).isEmpty, "T1b C7: a named Codex never lifts Codex hidden (\(probe(hidden)))")
    // C12 (S6D-L15, extended): on the Auto tile an original that directs Claude and a correction that names no provider
    // submit preference claude (on its executing surface, also with Claude chat saved: T1b-2, the App's C6, C4, C5), so
    // the catalog a pin-guard refusal re-resolves against (8a item I) offers only Claude rows, or the build holds; never
    // Codex. Also at Claude 0%.
    try check(d6AppProvider(p3) == "claude", "T1b C12: the thread submits claude (\(d6AppProvider(p3)))")
    for (codex, claude) in [(100, 100), (100, 0)] {
        let value = try input(p3, d6AppProvider(p3), codex: codex, claude: claude)
        let surfaces = ((try? D6BB.build(value))?.candidates ?? []).map { $0["surface"] as? String ?? "" }
        try check(probe(value) == ["claude"] && surfaces.allSatisfy { ["claude", "claude-chat"].contains($0) },
                  "T1b C12: at Claude \(claude)%: every row a pin-guard refusal can re-resolve to is Claude, or the build holds (\(surfaces))")
    }
}

// MARK: Fix design T4-D2 (S6D-L13 as amended): the newest segment that names any effort decides; two or more cancel

private func runFix6dNewestEffort(_ check: (Bool, String) throws -> Void) throws {
    // C15: effortIntents is the set before two efforts cancel; parse keeps an effort only when the set has exactly one.
    for (text, expected) in [("그게 아니라 리즈닝 high나 xhigh로 해줘", ["high", "xhigh"]), ("Actually, high reasoning or xhigh", ["high", "xhigh"]),
                             ("Actually, reasoning: low", ["low"]), ("이 함수 리뷰해줘", [])] {
        try check(RoutingIntent.effortIntents(text) == Set(expected), "T4 C15: effortIntents(\(text)) == \(expected) (\(RoutingIntent.effortIntents(text).sorted()))")
    }
    for text in ["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 리즈닝 high로 해줘", "Actually, reasoning: high", "그게 아니라 리즈닝 low로 해줘",
                 "Actually, use high reasoning", "그게 아니라 리즈닝 낮춰줘", "그게 아니라 더 짧게 해줘", "Review this function at max reasoning",
                 "그게 아니라 리즈닝 high나 xhigh로 해줘", "Actually, high reasoning or xhigh", "리즈닝 low로 이 함수 리뷰해줘", "opus max로 해줘"] {
        let set = RoutingIntent.effortIntents(text)
        try check(RoutingIntent.parse(text).effort == (set.count == 1 ? set.first : nil), "T4 C15: parse keeps the one effort of effortIntents: \(text)")
    }
    // C11 (A-08): two efforts in the newest effort correction cancel; no older effort is taken past them (never low).
    for thread in [["리즈닝 low로 이 함수 리뷰해줘", "그게 아니라 리즈닝 high나 xhigh로 해줘"], ["Review this function at low reasoning", "Actually, high reasoning or xhigh"],
                   ["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 리즈닝 low로 해줘", "그게 아니라 리즈닝 high나 xhigh로 해줘"]] {
        for provider in ["auto", "claude", "codex"] {
            for answers in [nil, [thread.last!: CorrectionCheck.Answer.no]] as [[String: CorrectionCheck.Answer]?] {
                let read = try d6Thread(thread, provider: provider, answers: answers)
                try check(read.outcome == .noConstraint && read.effort == nil,
                          "T4 C11: two efforts in the newest correction cancel, never an older one (\(provider), \(answers == nil ? "no answer" : "no")): \(thread.last!) (\(read.outcome), \(read.effort ?? "none"))")
            }
        }
    }
}

// MARK: Fix design T4-D1 (proposed S6D-L16): the answer gate judges the reading that would run

private func runFix6dAnswerGate(_ check: (Bool, String) throws -> Void) throws {
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", sol = "gpt-6.1-sol로 이 함수 리뷰해줘"
    let l1 = "Actually, use a different LLM at high reasoning", l2 = "그게 아니라 다른 엔진으로 리즈닝 high로 해줘",
        l4 = "Actually, at high reasoning and keep it short", e9 = "그게 아니라 리즈닝은 high로 하고 더 짧게 해줘"
    let asked = [l1, l2, l4, e9]
    let notMax = "Actually, not max", r1 = "그게 아니라 max 말고 high로 해줘"
    func korean(_ thread: [String]) -> Bool { d6ThreadLanguage(thread) == "ko" }
    func provider(_ thread: [String], _ tile: String) -> String { tile == "auto" ? d6AppProvider(thread) : tile }
    func read(_ thread: [String], _ tile: String, _ answers: [String: CorrectionCheck.Answer]?) throws -> (outcome: D6Outcome, effort: String?) {
        try d6Thread(thread, provider: provider(thread, tile), answers: answers)
    }
    func effortRefused(_ thread: [String], codex: Bool) -> D6Outcome { .refused(stage6dEffortSentence(korean: korean(thread), word: codex ? "sol" : "opus", chatClosed: false)) }
    func latest(_ thread: [String], _ answer: CorrectionCheck.Answer) -> [String: CorrectionCheck.Answer] { [thread.last!: answer] }
    let yesUnsure: [CorrectionCheck.Answer] = [.yes, .unsure]
    var refusedThreads: [([String], String, Bool)] = []  // C10: every refused thread, its tile, its example word (sol: true)
    // C1, C2: item 3 over a superseded effort refusal: yes, unsure (and every correction yes) refuse with effortRefusal.
    for (thread, example) in [([opus, notMax, l1], "'Actually, use opus at high'"), ([opus, r1, l2], "'그게 아니라 opus high로 해줘'")] {
        for tile in ["auto", "claude"] {
            var answerSets = yesUnsure.map { latest(thread, $0) }
            answerSets.append(Dictionary(thread.dropFirst().map { ($0, CorrectionCheck.Answer.yes) }, uniquingKeysWith: { a, _ in a }))
            for answers in answerSets {
                let got = try read(thread, tile, answers)
                guard case .refused(let sentence) = got.outcome else {
                    try check(false, "T4 C1/C2 on \(tile): \(thread.last!) is refused (\(got.outcome))"); continue
                }
                try check(got.outcome == effortRefused(thread, codex: false) && sentence.contains(example),
                          "T4 C1/C2 on \(tile): the effort sentence with the example \(example) (\(sentence.prefix(80)))")
            }
            refusedThreads.append((thread, tile, false))
        }
    }
    // C3, C4: the grid. yes and unsure refuse with effortRefusal and the thread's example word; no and no answer read
    // exactly as [original, asked] (S6D-L2).
    // Premise (c16): at the 8b head "opus로 리뷰해줘" binds no family (its reading and its legacy words carry none), so it
    // carries no older constraint and is no C3 row: answered yes it reads as with no answer, as [original, asked] does.
    for correction in asked {
        for thread in [["opus로 리뷰해줘", notMax, correction], ["opus로 리뷰해줘", r1, correction], ["opus로 리뷰해줘", correction]] {
            let yes = try read(thread, "auto", latest(thread, .yes)), plain = try read(thread, "auto", nil)
            try check(yes.outcome == plain.outcome && !yes.outcome.isRefused, "T4 C3 premise: opus로 리뷰해줘 carries no constraint (\(yes.outcome))")
        }
    }
    let originals: [(String, String, Bool)] = [(opus, "auto", false), (sol, "auto", true),
                                               ("코덱스로 이 함수 리뷰해줘", "auto", true), (opus, "claude", false), (sol, "codex", true)]
    let refusals = [r1, notMax, "그게 아니라 리즈닝 max는 빼줘", "Actually, anything but max reasoning"]
    for (original, tile, codex) in originals {
        for refusal in refusals {
            for correction in asked {
                let thread = [original, refusal, correction]
                for answer in yesUnsure {
                    let got = try read(thread, tile, latest(thread, answer))
                    try check(got.outcome == effortRefused(thread, codex: codex),
                              "T4 C3 on \(tile) (\(original.prefix(12)), \(refusal), \(answer)): refused with the effort sentence, example \(codex ? "sol" : "opus") (\(got.outcome))")
                }
                if original == opus && tile == "auto" || original == sol && tile == "codex" { refusedThreads.append((thread, tile, codex)) }
                for answers in [latest(thread, .no), nil] as [[String: CorrectionCheck.Answer]?] {
                    let got = try read(thread, tile, answers), plain = try read([original, correction], tile, answers.map { _ in [correction: .no] })
                    try check(got.outcome == plain.outcome && got.effort == plain.effort && got.effort == "high",
                              "T4 C4 on \(tile) (\(original.prefix(12)), \(refusal), \(answers == nil ? "no answer" : "no")): as [original, asked] at high (\(got.outcome), \(got.effort ?? "none"); \(plain.outcome))")
                }
            }
        }
    }
    // C5: an S6D-L4 hold the asked correction answers: yes, unsure refuse; no, no answer run the family at high.
    for (thread, tiles, codex, family) in [([opus, notMax, "Actually, use opus", l1], ["auto", "claude"], false, "opus"),
                                           ([opus, r1, "그게 아니라 opus로 해줘", l2], ["auto", "claude"], false, "opus"),
                                           ([sol, notMax, "Actually, use sol", l1], ["codex", "auto"], true, "sol")] {
        for tile in tiles {
            for answer in yesUnsure {
                let got = try read(thread, tile, latest(thread, answer))
                try check(got.outcome == effortRefused(thread, codex: codex), "T4 C5 on \(tile) (\(thread[2]), \(answer)): refused, example \(family) (\(got.outcome))")
            }
            for answers in [latest(thread, .no), nil] as [[String: CorrectionCheck.Answer]?] {
                let got = try read(thread, tile, answers)
                try check(got.outcome == .family(family) && got.effort == "high", "T4 C5 on \(tile) (\(thread[2])): family \(family) at high (\(got.outcome), \(got.effort ?? "none"))")
            }
            refusedThreads.append((thread, tile, codex))
        }
    }
    // C6: an effort-only original: yes, unsure refuse (the example word sol only on the Codex tile), as [original, asked];
    // no and no answer: no constraint at high.
    for thread in [["리즈닝 max로 이 함수 리뷰해줘", notMax, l1], ["리즈닝 max로 이 함수 리뷰해줘", r1, l2]] {
        for tile in ["auto", "claude", "codex"] {
            for answer in yesUnsure {
                let got = try read(thread, tile, latest(thread, answer)), plain = try read([thread[0], thread[2]], tile, [thread[2]: answer])
                try check(got.outcome == effortRefused(thread, codex: tile == "codex") && got.outcome == plain.outcome,
                          "T4 C6 on \(tile) (\(thread[1]), \(answer)): refused as [original, asked] (\(got.outcome))")
            }
            for answers in [latest(thread, .no), nil] as [[String: CorrectionCheck.Answer]?] {
                let got = try read(thread, tile, answers)
                try check(got.outcome == .noConstraint && got.effort == "high", "T4 C6 on \(tile) (\(thread[1])): no constraint at high (\(got.outcome), \(got.effort ?? "none"))")
            }
            refusedThreads.append((thread, tile, tile == "codex"))
        }
    }
    // C7: no older constraint: an answer changes nothing, and the host does not ask.
    let known = try D6S3.knownModelIDs()
    for thread in [["이 함수 리뷰해줘", notMax, l1], ["Review this function", r1, l2]] {
        try check(CorrectionCheck.scope(request: fix6dFollow(thread[0], Array(thread.dropFirst())), knownModelIDs: known) == .skip(.noOlderConstraint),
                  "T4 C7: no older constraint, not asked (\(thread[1]))")
        for tile in ["auto", "claude", "codex"] {
            let plain = try read(thread, tile, nil)
            for answer in yesUnsure {
                let got = try read(thread, tile, latest(thread, answer))
                try check(got.outcome == plain.outcome && got.effort == plain.effort && got.outcome == .noConstraint && got.effort == "high",
                          "T4 C7 on \(tile) (\(thread[1]), \(answer)): as with no answer (\(got.outcome))")
            }
        }
    }
    // C8: the correction's own effort is no older constraint: provider-word originals and an id mention 6b reads no model
    // from read as with no answer, with and without an effort refusal between.
    for original in ["Summarize this ChatGPT transcript", "GPT가 쓴 이 글을 요약해줘", "Claude가 짠 이 코드 리뷰해줘", "코덱스 설정 파일을 정리해줘",
                     "Compare the Claude and Codex changelogs", "Summarize the gpt-5.5 release notes"] {
        for correction in asked {
            for thread in [[original, correction], [original, notMax, correction]] {
                for tile in ["auto", "claude", "codex"] {
                    let plain = try read(thread, tile, nil)
                    try check(!plain.outcome.isRefused && plain.effort == "high", "T4 C8 premise on \(tile): \(original) reads no model, at high (\(plain.outcome))")
                    for answer in yesUnsure {
                        let got = try read(thread, tile, latest(thread, answer))
                        try check(got.outcome == plain.outcome && got.effort == plain.effort,
                                  "T4 C8 on \(tile) (\(original), \(thread.count == 3 ? "not max, " : "")\(answer)): as with no answer (\(got.outcome))")
                    }
                }
            }
        }
    }
    // C9: refused either way: an older model refusal stands with 6b's own prefixed sentence, never effortRefusal.
    for thread in [[opus, "그게 아니라 다른 모델로 해줘", l1], [opus, "Actually, use the best model", l4]] {
        let plain = try read(thread, "auto", nil), got = try read(thread, "auto", latest(thread, .yes))
        guard case .refused(let sentence) = got.outcome else { try check(false, "T4 C9: \(thread[1]) is refused (\(got.outcome))"); continue }
        try check(got.outcome == plain.outcome && got.outcome != effortRefused(thread, codex: false) && d6PrefixedIn(sentence, korean: korean(thread)),
                  "T4 C9 (\(thread[1])): 6b's prefixed model refusal, as with no answer (\(sentence.prefix(80)))")
    }
    // C10 (S6D-L10): the sentence's examples bind when sent next: the effort example keeps the thread's binding at high,
    // the model example binds the family at high.
    for (thread, tile, codex) in refusedThreads {
        let kept = try read(thread, tile, nil), word = codex ? "sol" : "opus", ko = korean(thread)
        for (example, expected) in [(ko ? "그게 아니라 리즈닝 high로 해줘" : "Actually, reasoning: high", kept.outcome),
                                    (ko ? "그게 아니라 \(word) high로 해줘" : "Actually, use \(word) at high", D6Outcome.family(word))] {
            let next = thread + [example]
            let got = try read(next, tile, [example: .yes])
            try check(got.outcome == expected && got.effort == "high",
                      "T4 C10 on \(tile) (\(thread[0].prefix(12)), \(thread[1])): \(example) binds as it says (\(got.outcome), \(got.effort ?? "none"))")
        }
    }
    // C12: the A-08 threads under yes and unsure: the older effort is a constraint, so the 6c refusal (sol on Codex).
    for thread in [["리즈닝 low로 이 함수 리뷰해줘", "그게 아니라 리즈닝 high나 xhigh로 해줘"], ["Review this function at low reasoning", "Actually, high reasoning or xhigh"],
                   ["리즈닝 max로 이 함수 리뷰해줘", "그게 아니라 리즈닝 low로 해줘", "그게 아니라 리즈닝 high나 xhigh로 해줘"]] {
        for tile in ["auto", "claude", "codex"] {
            for answer in yesUnsure {
                let got = try read(thread, tile, latest(thread, answer))
                try check(got.outcome == .refused(stage6dRefusalSentence(korean: korean(thread), word: tile == "codex" ? "sol" : "opus", chatClosed: false)),
                          "T4 C12 on \(tile) (\(thread.last!), \(answer)): the 6c refusal (\(got.outcome))")
            }
        }
    }
}

// MARK: Fix design T3 (S6D-L4a-e) with T4-D3 and critic conflict 3: the hold, its carry, its order and its sentence

/// S6D-L4d: the hold's exact text (the earlier-correction prefix and the exclusion's effort sentence without its outcome
/// clause, the example with the correction marker), in the thread's language. `words`: the listed effort words.
private func d6Hold(_ words: String, _ cue: String, korean: Bool) -> D6Outcome {
    .refused(korean
        ? "앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. 고쳐 말한 문장에 \(words)과(와) '\(cue)'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra)."
        : "An earlier correction is still unanswered, so nothing was run. The correction mentions \(words) together with '\(cue)', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet. To change the reasoning, send only the level to use, for example 'Actually, reasoning: high' (low, medium, high, xhigh, max or ultra).")
}
/// The example an effort sentence quotes: EN between "for example '" and "' (low", KO between "리즈닝을 바꾸려면 '" and "'처럼".
private func d6Example(_ sentence: String) -> String? {
    for (start, end) in [("for example '", "' (low"), ("리즈닝을 바꾸려면 '", "'처럼")] {
        guard let a = sentence.range(of: start), let b = sentence.range(of: end, range: a.upperBound..<sentence.endIndex) else { continue }
        return String(sentence[a.upperBound..<b.lowerBound])
    }
    return nil
}

private func runFix6dHold(_ check: (Bool, String) throws -> Void) throws {
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", sol = "gpt-6.1-sol로 이 함수 리뷰해줘"
    let notMax = "Actually, not max", r1 = "그게 아니라 max 말고 high로 해줘"
    let holdNotMaxEN = d6Hold("'max'", "not", korean: false), holdNotMaxKO = d6Hold("'max'", "not", korean: true),
        holdR1KO = d6Hold("'max', 'high'", "말고", korean: true)
    func read(_ thread: [String], _ tile: String = "auto", _ answers: [String: CorrectionCheck.Answer]? = nil) throws -> (outcome: D6Outcome, effort: String?) {
        try d6Thread(thread, provider: tile == "auto" ? d6AppProvider(thread) : tile, answers: answers)
    }
    func expect(_ thread: [String], _ tiles: [String], _ outcome: D6Outcome, _ effort: String?, _ label: String) throws {
        for tile in tiles {
            let got = try read(thread, tile)
            try check(got.outcome == outcome && (got.outcome.isRefused || got.effort == effort),
                      "\(label) on \(tile): \(thread.dropFirst()) -> \(outcome) at \(effort ?? "none") (\(got.outcome), \(got.effort ?? "none"))")
        }
    }
    // 1-4 (S6D-L4a): the newest level named between the exclusion and the template carries.
    try expect([opus, r1, "그게 아니라 리즈닝 high로 해줘", "그게 아니라 claude-opus-4-8로 해줘"], ["auto", "claude"], .exact("claude-opus-4-8"), "high", "T3 check 1")
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, use opus"], ["auto"], .family("opus"), "low", "T3 check 2")
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, reasoning: high", "Actually, use opus"], ["auto"], .family("opus"), "high", "T3 check 2")
    try expect([sol, r1, "그게 아니라 리즈닝 low로 해줘", "그게 아니라 sol로 해줘"], ["auto", "codex"], .family("sol"), "low", "T3 check 3")
    try expect([opus, notMax, "Actually, use sonnet at high", "Actually, use opus"], ["auto"], .family("opus"), "high", "T3 check 4")
    // 5: the 6c sentence's model example after an answered exclusion.
    for (thread, template, korean) in [([opus, notMax, "Actually, reasoning: high", "Actually, keep the tests."], "Actually, use opus", false),
                                       ([opus, r1, "그게 아니라 리즈닝 high로 해줘", "그게 아니라 더 짧게 해줘"], "그게 아니라 opus로 해줘", true)] {
        let asked = try read(thread, "auto", [thread.last!: .yes])
        try check(asked.outcome == .refused(stage6dRefusalSentence(korean: korean, word: "opus", chatClosed: false)), "T3 check 5: the 6c refusal (\(asked.outcome))")
        try expect(thread + [template], ["auto"], .family("opus"), "high", "T3 check 5")
    }
    // 6-9: several levels, an effort word with no legacy level, or a refused model correction with an effort word: hold.
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, high reasoning or xhigh", "Actually, use opus"], ["auto"], holdNotMaxEN, nil, "T3 check 6")
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, use opus", "Actually, high reasoning or xhigh"], ["auto"], holdNotMaxEN, nil, "T3 check 7")
    try expect([opus, notMax, "Actually, reasoning: low", "그게 아니라 high로 해줘", "Actually, use opus"], ["auto"], holdNotMaxEN, nil, "T3 check 8")
    try expect([opus, notMax, "Actually, reasoning: high", "Actually, lower the reasoning", "Actually, use opus"], ["auto"], holdNotMaxEN, nil, "T3 check 8")
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, use opus", "그게 아니라 high로 해줘"], ["auto"], holdNotMaxKO, nil, "T3 check 8")
    try expect([opus, notMax, "그게 아니라 다른 모델로 리즈닝 high로 해줘", "그게 아니라 opus로 해줘"], ["auto"], holdNotMaxKO, nil, "T3 check 9")
    // 10-12 (S6D-L4b): provider templates count.
    try expect([opus, notMax, "Actually, use claude"], ["claude", "auto"], holdNotMaxEN, nil, "T3 check 10")
    try expect([opus, notMax, "Actually, use claude", "Actually, reasoning: high"], ["claude", "auto"], .noConstraint, "high", "T3 check 10")
    try expect([opus, notMax, "Actually, use claude at high"], ["claude", "auto"], .noConstraint, "high", "T3 check 10")
    try expect([sol, r1, "그게 아니라 코덱스로 해줘"], ["codex", "auto"], holdR1KO, nil, "T3 check 11")
    try expect([sol, r1, "그게 아니라 코덱스로 해줘", "그게 아니라 리즈닝 high로 해줘"], ["codex", "auto"], .noConstraint, "high", "T3 check 11")
    let a12 = ["이 함수 리뷰해줘", notMax, "그게 아니라 코덱스로 해줘", "그게 아니라 더 짧게 해줘"]
    try check(d6AppProvider(a12) == "codex" && d6AppProvider(a12 + ["그게 아니라 리즈닝 high로 해줘"]) == "codex", "T3 check 12: the App carries codex")
    try expect(a12, ["auto"], holdNotMaxKO, nil, "T3 check 12")
    try expect(a12 + ["그게 아니라 리즈닝 high로 해줘"], ["auto"], .noConstraint, "high", "T3 check 12")
    try expect(["이 함수 리뷰해줘", notMax, "그게 아니라 리즈닝 high로 해줘", "그게 아니라 코덱스로 해줘", "그게 아니라 더 짧게 해줘"], ["auto"], .noConstraint, "high", "T3 check 12")
    // 13-15 (S6D-L4c): the hold comes before the template's own outcome on a tile; the level carries afterwards.
    for (original, template, step3) in [("이 함수 리뷰해줘", "Actually, use luna", D6Outcome.family("luna")),
                                        ("이 함수 리뷰해줘", "Actually, use codex", D6Outcome.noConstraint),
                                        (opus, "Actually, use gpt-6.1-sol", D6Outcome.exact("gpt-6.1-sol"))] as [(String, String, D6Outcome)] {
        try expect([original, notMax, template], ["claude"], holdNotMaxEN, nil, "T3 check 13-15 step 1")
        let step2 = try read([original, notMax, template, "Actually, reasoning: high"], "claude")
        let step2OK: Bool
        if case .refused(let sentence) = step2.outcome {
            step2OK = sentence.hasPrefix(ModelCorrection.earlierPrefix(korean: false)) && step2.outcome != holdNotMaxEN && step2.effort == "high"
        } else { step2OK = step2.outcome == .outOfScope("gpt-6.1-sol") && step2.effort == "high" }
        try check(step2OK, "T3 check 13-15 step 2 (\(template)): the tile's own sentence or hold, at high (\(step2.outcome), \(step2.effort ?? "none"))")
        try expect([original, notMax, template, "Actually, reasoning: high", template], ["codex", "auto"], step3, "high", "T3 check 13-15 step 3")
    }
    // 16, 17 (S6D-L4d): the hold's exact sentence; its example is a direct correction and binds when sent as written.
    for (thread, hold) in [([opus, notMax, "Actually, use opus"], holdNotMaxEN), ([opus, r1, "그게 아니라 opus로 해줘"], holdR1KO)] {
        let got = try read(thread)
        try check(got.outcome == hold, "T3 check 16: the hold's exact sentence (\(got.outcome))")
        guard case .refused(let sentence) = got.outcome, let example = d6Example(sentence) else { try check(false, "T3 check 16: an example"); continue }
        try check(["Actually, reasoning: high", "그게 아니라 리즈닝 high로 해줘"].contains(example) && ExecutionSteering.isDirectCorrection(example),
                  "T3 check 16: the example \(example) carries the correction marker")
        try expect(thread + [example], ["auto"], .family("opus"), "high", "T3 check 16")
    }
    let latestEN = try read([opus, notMax])
    try check(latestEN.outcome == .refused("The correction mentions 'max' together with 'not', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet, so nothing was run. To change the reasoning, send only the level to use, for example 'Actually, reasoning: high' (low, medium, high, xhigh, max or ultra)."),
              "T3 check 17: the latest effort refusal (\(latestEN.outcome))")
    try expect([opus, r1, "그게 아니라 더 짧게 해줘"], ["auto"], holdR1KO, nil, "T3 check 17 (V6)")
    if case .refused(let sentence) = latestEN.outcome, let example = d6Example(sentence) {
        try check(ExecutionSteering.isDirectCorrection(example), "T3 check 17: the example is a direct correction")
        try expect([opus, notMax, example], ["auto"], .exact("claude-opus-4-8"), "high", "T3 check 17 (R7)")
    } else { try check(false, "T3 check 17: an example") }
    // 18 (S6D-L4e): a refused model correction that excludes a level; 19, 21: no exclusion, no carry (S6-L66).
    try expect([opus, "Actually, not opus at max", "Actually, use sonnet"], ["auto"], holdNotMaxEN, nil, "T3 check 18")
    try expect([opus, "그게 아니라 opus max 말고", "그게 아니라 sonnet으로 해줘"], ["auto"], d6Hold("'max'", "말고", korean: true), nil, "T3 check 18")
    try expect([opus, "Actually, not opus at max", "Actually, use sonnet", "Actually, reasoning: high"], ["auto"], .family("sonnet"), "high", "T3 check 18")
    try expect([opus, "Actually, not opus at max", "Actually, reasoning: low", "Actually, use sonnet"], ["auto"], .family("sonnet"), "low", "T3 check 18")
    try expect([opus, "Actually, use the best model at high", "Actually, use opus"], ["auto"], .family("opus"), nil, "T3 check 19")
    try expect([opus, "Actually, reasoning: high", "Actually, use opus"], ["auto"], .family("opus"), nil, "T3 check 21")
    // 20 (S6D-L11a, with S6D-L16): item 3 over a provider-template hold.
    let c20 = ["이 함수 리뷰해줘", notMax, "그게 아니라 코덱스로 해줘", "그게 아니라 리즈닝은 high로 하고 더 짧게 해줘"]
    for tile in ["codex", "auto"] {
        for answer in [CorrectionCheck.Answer.yes, .unsure] {
            let got = try read(c20, tile, [c20.last!: answer])
            try check(got.outcome == .refused(stage6dEffortSentence(korean: true, word: "sol", chatClosed: false)), "T3 check 20 on \(tile) (\(answer)): effortRefusal, sol (\(got.outcome))")
        }
        for answers in [[c20.last!: CorrectionCheck.Answer.no], nil] as [[String: CorrectionCheck.Answer]?] {
            let got = try read(c20, tile, answers)
            try check(got.outcome == .noConstraint && got.effort == "high", "T3 check 20 on \(tile): no constraint at high (\(got.outcome), \(got.effort ?? "none"))")
        }
    }
    // T4 C13 (T4-D3, critic conflict 3): an unclear newest effort statement never supersedes an effort refusal; C14: a
    // single newest effort still supersedes.
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, high reasoning or xhigh"], ["auto", "claude"], holdNotMaxEN, nil, "T4 C13")
    try expect([opus, r1, "그게 아니라 리즈닝 low로 해줘", "그게 아니라 리즈닝 high나 xhigh로 해줘"], ["auto", "claude"], holdR1KO, nil, "T4 C13")
    try expect([sol, notMax, "Actually, reasoning: low", "Actually, high reasoning or xhigh"], ["codex"], holdNotMaxEN, nil, "T4 C13")
    try expect([opus, notMax, "Actually, reasoning: low", "그게 아니라 high로 해줘"], ["auto"], holdNotMaxKO, nil, "T4 C13 (conflict 3)")
    try expect([opus, notMax, "Actually, reasoning: low", "Actually, lower the reasoning"], ["auto"], holdNotMaxEN, nil, "T4 C13 (conflict 3)")
    try expect([opus, notMax, "Actually, high reasoning or xhigh", "Actually, reasoning: low"], ["auto"], .exact("claude-opus-4-8"), "low", "T4 C14")
    // 22: the grid: provider and family templates, answered rows and the example sent next, on every tile.
    let originals = [opus, sol, "이 함수 리뷰해줘", "Review this function"]
    for tile in ["auto", "claude", "codex"] {
        let families = tile == "codex" ? ["sol"] : tile == "claude" ? ["opus"] : ["opus", "sol"]
        let providers = tile == "codex" ? [("코덱스", "codex")] : tile == "claude" ? [("클로드", "claude")] : [("코덱스", "codex"), ("클로드", "claude")]
        var bare: [String] = [], withLevel: [String] = []
        for f in families { bare += ["그게 아니라 \(f)로 해줘", "Actually, use \(f)"]; withLevel += ["그게 아니라 \(f) high로 해줘", "Actually, use \(f) at high"] }
        for (ko, en) in providers { bare += ["그게 아니라 \(ko)로 해줘", "Actually, use \(en)"]; withLevel += ["Actually, use \(en) at high"]; _ = ko }
        for original in originals {
            for refusal in [r1, notMax] {
                for template in bare {
                    let ko = template.hasPrefix("그게 아니라 ")  // T8-D4: stated by the template's own marker
                    let hold = try read([opus, refusal, ko ? "그게 아니라 더 짧게 해줘" : "Actually, keep the tests."], "auto")  // V6's form: the hold's text
                    let got = try read([original, refusal, template], tile)
                    try check(got.outcome == hold.outcome, "T3 check 22 on \(tile) (\(original.prefix(10)), \(refusal), \(template)): holds (\(got.outcome))")
                    let alone = try read([original, template], tile)
                    for (effort, level) in [("그게 아니라 리즈닝 high로 해줘", "high"), ("Actually, reasoning: low", "low")] {
                        let carried = try read([original, refusal, effort, template], tile)
                        try check(carried.outcome == alone.outcome && (alone.outcome.isRefused || carried.effort == level),
                                  "T3 check 22 on \(tile) (\(original.prefix(10)), \(refusal), \(effort), \(template)): as [original, template] at \(level) (\(carried.outcome), \(carried.effort ?? "none"))")
                    }
                    let example = ko ? "그게 아니라 리즈닝 high로 해줘" : "Actually, reasoning: high"
                    let next = try read([original, refusal, template, example], tile)
                    try check(next.outcome == alone.outcome && (alone.outcome.isRefused || next.effort == "high"),
                              "T3 check 22 on \(tile) (\(original.prefix(10)), \(refusal), \(template)): the example sent next, at high (\(next.outcome), \(next.effort ?? "none"))")
                }
                for template in withLevel {
                    let got = try read([original, refusal, template], tile), alone = try read([original, template], tile)
                    try check(got.outcome == alone.outcome && got.effort == alone.effort && (alone.outcome.isRefused || got.effort == "high"),
                              "T3 check 22 on \(tile) (\(original.prefix(10)), \(refusal), \(template)): as [original, template] at high (\(got.outcome))")
                }
            }
        }
    }
}

// MARK: Fix design T6: item 3's sentence, its tests and its receipts (T6-1 to T6-4)

/// The lead's texts (DESIGN-6D item 3 and S6-L83), opus forms, and the T6-2 clauses: literals, never the function under test.
let d6EffortKO = "고쳐 말한 문장이 리즈닝뿐 아니라 모델이나 제공자도 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. 리즈닝만 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼, 모델도 바꾸려면 '그게 아니라 opus high로 해줘'처럼 보내 주고, 그런 뜻이 아니었다면 다른 말로 다시 보내 줘."
let d6EffortEN = "The correction may ask to change the model or the provider as well as the reasoning effort, so nothing was run. To change only the reasoning, send 'Actually, reasoning: high'; to change the model too, send 'Actually, use opus at high'; if you meant something else, send it again in other words."
let d6RefusalKO = "고쳐 말한 문장이 모델이나 제공자, 리즈닝을 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. 바꾸려면 '그게 아니라 opus로 해줘'나 '그게 아니라 리즈닝 high로 해줘'처럼 보내 주고, 그런 뜻이 아니었다면 다른 말로 다시 보내 줘."
let d6RefusalEN = "The correction may ask to change the model, the provider or the reasoning effort, so nothing was run. To change it, send 'Actually, use opus' or 'Actually, reasoning: high'; if you meant something else, send it again in other words."
/// Lead decision S6D-L16 (option b): the 6c refusal with the leveled model example (L7's '{w} high' form), opus form.
let d6RefusalLeveledKO = "고쳐 말한 문장이 모델이나 제공자, 리즈닝을 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. 바꾸려면 '그게 아니라 opus high로 해줘'나 '그게 아니라 리즈닝 high로 해줘'처럼 보내 주고, 그런 뜻이 아니었다면 다른 말로 다시 보내 줘."
let d6RefusalLeveledEN = "The correction may ask to change the model, the provider or the reasoning effort, so nothing was run. To change it, send 'Actually, use opus at high' or 'Actually, reasoning: high'; if you meant something else, send it again in other words."
let d6ChatKO = " Claude 채팅에서는 이 요청을 실행할 수 없으니, 보내기 전에 Claude 타일을 Claude Code로 바꿔 줘."
let d6ChatEN = " Claude chat cannot run this request, so switch the Claude tile to Claude Code before you send it."
func stage6dEffortSentence(korean: Bool, word: String, chatClosed: Bool) -> String {
    (korean ? d6EffortKO : d6EffortEN).replacingOccurrences(of: "opus", with: word) + (chatClosed ? (korean ? d6ChatKO : d6ChatEN) : "")
}
func stage6dRefusalSentence(korean: Bool, word: String, chatClosed: Bool) -> String {
    (korean ? d6RefusalKO : d6RefusalEN).replacingOccurrences(of: "opus", with: word) + (chatClosed ? (korean ? d6ChatKO : d6ChatEN) : "")
}
func stage6dLeveledRefusalSentence(korean: Bool, word: String, chatClosed: Bool) -> String {
    (korean ? d6RefusalLeveledKO : d6RefusalLeveledEN).replacingOccurrences(of: "opus", with: word) + (chatClosed ? (korean ? d6ChatKO : d6ChatEN) : "")
}
/// The quoted spans of a sentence.
private func d6Examples(_ sentence: String) -> [String] {
    let ns = sentence as NSString
    return (try? NSRegularExpression(pattern: "'([^']+)'"))?.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        .map { ns.substring(with: $0.range(at: 1)) } ?? []
}
private enum D6Offer: Equatable {
    case offered([D6Row]), held(String), refused, failed(String)
}
private struct D6Row: Equatable { var surface: String, model: String, effort: String }
/// T6-1: what the build offers (provider rows only; the local row ignored).
private func d6Offer(_ input: D6BB.Input) -> D6Offer {
    do {
        let output = try D6BB.build(input)
        return .offered(output.candidates.compactMap { c in
            guard let surface = c["surface"] as? String, surface != "local" else { return nil }
            return D6Row(surface: surface, model: c["model"] as? String ?? "", effort: c["effort"] as? String ?? "")
        })
    } catch D6BB.Failure.explicitConstraintUnavailable(let id) { return .held(id) }
    catch D6BB.Failure.intentUnresolved { return .refused }
    catch { return .failed("\(error)") }
}
/// T6-1 (b): at least one provider row, and every one of the family (or the id), at the effort, on the provider.
private func d6Binds(_ offer: D6Offer, family: String? = nil, id: String? = nil, effort: String, provider: String) -> Bool {
    guard case .offered(let rows) = offer, !rows.isEmpty else { return false }
    return rows.allSatisfy { row in
        (row.surface == "codex" ? "codex" : ["claude", "claude-chat"].contains(row.surface) ? "claude" : "?") == provider && row.effort == effort &&
            (family.map { row.model.lowercased().contains($0) } ?? true) && (id.map { row.model == $0 } ?? true)
    }
}
/// T8-D4: each latest correction's language, written by hand (never a Hangul test on the expected side).
private let d6StatedTable: [String: Bool] = [
    "그게 아니라 다른 엔진으로 리즈닝 high로 해줘": true, "Actually, at high reasoning and keep it short": false,
    "그게 아니라 더 똑똑한 애한테 시켜줘": true, "Actually, use something stronger": false,
    "Actually, use a different LLM at high reasoning": false, "그게 아니라 리즈닝은 high로 하고 더 짧게 해줘": true,
    "Actually, lower the reasoning.": false, "그게 아니라 high로 해줘": true]
private func d6Stated(_ text: String) -> Bool {
    guard let korean = d6StatedTable[text] else { preconditionFailure("T8-D4: no language written for \(text)") }
    return korean
}
private func d6Korean(_ text: String) -> Bool { text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }

private func runFix6dSentences(_ check: (Bool, String) throws -> Void) throws {
    let known = try D6S3.knownModelIDs()
    let opusID = "claude-opus-4-8로 이 함수 리뷰해줘", solID = "gpt-6.1-sol로 이 함수 리뷰해줘"
    let asked1 = "그게 아니라 다른 엔진으로 리즈닝 high로 해줘", asked2 = "Actually, at high reasoning and keep it short"
    // T6-K1: effortRefusal is the lead's text with the thread's word; two direct spans; the bare one is read, unasked.
    for korean in [true, false] {
        for codex in [false, true] {
            let text = CorrectionCheck.effortRefusal(korean: korean, codex: codex), word = codex ? "sol" : "opus"
            let spans = d6Examples(text)
            try check(text == stage6dEffortSentence(korean: korean, word: word, chatClosed: false) && !text.contains(codex ? "opus" : "sol") &&
                      !text.contains("\n") && text.utf8.count <= 2048 && d6Korean(text) == korean,
                      "T6-K1 (\(korean ? "ko" : "en"), \(word)): the lead's text, one line")
            try check(spans.count == 2 && spans.allSatisfy(ExecutionSteering.isDirectCorrection), "T6-K1: two direct spans \(spans)")
            if let bare = spans.first(where: { !$0.contains(word) }) {
                try check(CorrectionCheck.effortOnlyForm(bare) && RoutingIntent.parse(bare).effort == "high" &&
                          CorrectionCheck.scope(request: fix6dFollow(opusID, [asked1, bare]), knownModelIDs: known) == .skip(.latestEffort),
                          "T6-K1: the reasoning span \(bare) is a bare form read as high, never asked")
            } else { try check(false, "T6-K1: a span without the model word") }
        }
    }
    // T6-K2, T6-K3: per thread and lane, the word written by hand; the returned sentence's spans bind at build level.
    // (original, tile, word, the thread's provider, the reasoning span's binding id or nil)
    let rows: [(String, String, String, String, String?)] = [
        (opusID, "auto", "opus", "claude", "claude-opus-4-8"), (opusID, "claude", "opus", "claude", "claude-opus-4-8"),
        (solID, "codex", "sol", "codex", "gpt-6.1-sol"), (solID, "auto", "sol", "codex", "gpt-6.1-sol"),
        ("코덱스로 이 함수 리뷰해줘", "auto", "sol", "codex", nil), ("클로드한테 이 함수 리뷰 시켜줘", "auto", "opus", "claude", nil)]
    for (original, tile, word, provider, id) in rows {
        for latest in [asked1, asked2] {
            let thread = [original, latest], korean = d6Stated(latest)
            let pref = tile == "auto" ? d6AppProvider(thread) : tile
            for answer in [CorrectionCheck.Answer.yes, .unsure] {
                let input = try d6Input(thread, provider: pref, answers: [latest: answer])
                let message = D6BB.unresolvedIntentMessage(input, outputLanguage: "auto")
                try check(d6Offer(input) == .refused && message == stage6dEffortSentence(korean: korean, word: word, chatClosed: false),
                          "T6-K2 (\(original.prefix(12)), \(tile), \(answer)): the effort sentence with \(word): \(message.prefix(60))")
                guard answer == .yes else { continue }
                for span in d6Examples(message) {
                    for spanAnswers in [[span: CorrectionCheck.Answer.yes], nil] as [[String: CorrectionCheck.Answer]?] {
                        let next = thread + [span], nextPref = tile == "auto" ? d6AppProvider(next) : tile
                        let nextInput = try d6Input(next, provider: nextPref, answers: spanAnswers), offer = d6Offer(nextInput)
                        if span.contains(word) {
                            let read = try d6Outcome(nextInput)
                            try check(read.outcome == .family(word) && read.effort == "high" &&
                                      d6Binds(offer, family: word, effort: "high", provider: word == "sol" ? "codex" : "claude"),
                                      "T6-K3 (\(original.prefix(12)), \(tile)): \(span) binds family \(word) at high (\(read.outcome), \(offer))")
                        } else {
                            try check(d6Binds(offer, id: id, effort: "high", provider: provider),
                                      "T6-K3 (\(original.prefix(12)), \(tile)): \(span) binds the thread at high on \(provider) (\(offer))")
                        }
                    }
                }
            }
        }
    }
    // T6-K3b, recorded limit (S6-L95, open question 2): a tile thread whose id the tile cannot run holds that id for the
    // reasoning span; the model span binds on the tile; the reasoning span runs the id on Auto and on its own lane.
    for (original, tile, id, word, own) in [(opusID, "codex", "claude-opus-4-8", "sol", "claude"), (solID, "claude", "gpt-6.1-sol", "opus", "codex")] {
        let thread = [original, asked2]
        let message = D6BB.unresolvedIntentMessage(try d6Input(thread, provider: tile, answers: [asked2: .yes]), outputLanguage: "auto")
        try check(message == stage6dEffortSentence(korean: false, word: word, chatClosed: false), "T6-K3b (\(tile)): the effort sentence with \(word)")
        for span in d6Examples(message) {
            let next = thread + [span]
            if span.contains(word) {
                try check(d6Binds(d6Offer(try d6Input(next, provider: tile)), family: word, effort: "high", provider: tile), "T6-K3b (\(tile)): \(span) binds on the tile")
            } else {
                let read = try d6Thread(next, provider: tile)
                try check(read.outcome == .outOfScope(id) && read.effort == "high" && d6Offer(try d6Input(next, provider: tile)) == .held(id),
                          "T6-K3b (\(tile)): limit, \(span) holds \(id) at high (\(read.outcome))")
                for lane in [d6AppProvider(next), own] {
                    try check(d6Binds(d6Offer(try d6Input(next, provider: lane)), id: id, effort: "high", provider: own),
                              "T6-K3b (\(tile)): \(span) runs \(id) at high on \(lane)")
                }
            }
        }
    }
    // T6-K4, T6-K5: on Claude chat with no chat row, both sentences end with the clause naming Claude Code; that label is the
    // full lane as the App resolves it, every span binds there, and the chat lane itself offers no binding row.
    let label = "Claude Code"
    let surfaces = ProviderSurface.allCases.filter { $0.displayName == label }
    let lane = surfaces.first?.backend?.resolve(surfaces.first?.rawValue).rawValue
    try check(surfaces.count == 1 && lane == "claude" && ProviderSurface.Backend.anthropic.resolve("claude-chat").rawValue != lane,
              "T6-K5: 'Claude Code' is one surface and resolves to claude, not the chat lane (\(surfaces), \(lane ?? "nil"))")
    for original in [opusID, "클로드한테 이 함수 리뷰 시켜줘", solID] {
        for (latest, effort) in [(asked1, true), (asked2, true), ("그게 아니라 더 똑똑한 애한테 시켜줘", false), ("Actually, use something stronger", false)] {
            let thread = [original, latest], korean = d6Stated(latest)
            for answer in [CorrectionCheck.Answer.yes, .unsure] {
                let input = try d6Input(thread, provider: "claude-chat", answers: [latest: answer])
                let message = D6BB.unresolvedIntentMessage(input, outputLanguage: "auto")
                let expected = effort ? stage6dEffortSentence(korean: korean, word: "opus", chatClosed: true) : stage6dRefusalSentence(korean: korean, word: "opus", chatClosed: true)
                try check(d6Offer(input) == .refused && message == expected && d6Examples(message).count == 2 && !message.contains("\n"),
                          "T6-K4 (\(original.prefix(12)), \(latest.prefix(14)), \(answer)): the sentence and the clause: \(message.suffix(70))")
                guard answer == .yes, original != solID else { continue }  // the sol thread's reasoning span: T6-K3b's limit
                let named = message.range(of: korean ? "Claude 타일을 (.+?)로 바꿔 줘" : "switch the Claude tile to (.+?) before", options: .regularExpression)
                    .map { String(message[$0]) } ?? ""
                try check(named.contains(label), "T6-K5: the clause names \(label): \(named)")
                for span in d6Examples(message) {
                    let next = thread + [span]
                    // c18 premise fix: a family template with no level of its own runs at the rows' own default effort, so
                    // the effort is compared only when the span names one.
                    let familyOffer = d6Offer(try d6Input(next, provider: "claude", answers: [span: .yes]))
                    let familyRuns: Bool = { if case .offered(let rows) = familyOffer { return !rows.isEmpty && rows.allSatisfy { ["claude", "claude-chat"].contains($0.surface) && $0.model.lowercased().contains("opus") } }; return false }()
                    let binds = span.contains("opus") ? (effort ? d6Binds(familyOffer, family: "opus", effort: "high", provider: "claude") : familyRuns)
                        : d6Binds(d6Offer(try d6Input(next, provider: "claude", answers: [span: .yes])), id: original == opusID ? "claude-opus-4-8" : nil, effort: "high", provider: "claude")
                    let onChat = d6Binds(d6Offer(try d6Input(next, provider: "claude-chat", answers: [span: .yes])), effort: "high", provider: "claude")
                    try check(binds && !onChat, "T6-K5 (\(original.prefix(12))): \(span) binds on claude, not on the chat lane")
                }
            }
        }
    }
    // T6-K6: with chat rows allowed (reachable only in fixtures), the plain sentences, and the spans bind on Claude chat.
    for original in [opusID, "클로드한테 이 함수 리뷰 시켜줘"] {
        let thread = [original, asked2]
        var input = try d6Input(thread, provider: "claude-chat", answers: [asked2: .yes]); input.chatLaneEligible = true
        let message = D6BB.unresolvedIntentMessage(input, outputLanguage: "auto")
        try check(message == stage6dEffortSentence(korean: false, word: "opus", chatClosed: false), "T6-K6 (\(original.prefix(12))): the plain sentence: \(message.suffix(60))")
        for span in d6Examples(message) {
            var next = try d6Input(thread + [span], provider: "claude-chat", answers: [span: .yes]); next.chatLaneEligible = true
            let offer = d6Offer(next)
            let rowsOnChat: Bool = { if case .offered(let rows) = offer { return rows.contains { $0.surface == "claude-chat" } }; return false }()
            try check(d6Binds(offer, family: span.contains("opus") ? "opus" : nil, id: !span.contains("opus") && original == opusID ? "claude-opus-4-8" : nil,
                              effort: "high", provider: "claude") && rowsOnChat, "T6-K6 (\(original.prefix(12))): \(span) binds on claude-chat (\(offer))")
        }
    }
}

private func runFix6dReceipts(_ check: (Bool, String) throws -> Void) throws {
    let known = try D6S3.knownModelIDs()
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", l1 = "Actually, use a different LLM at high reasoning", neutral = "그게 아니라 더 짧게 해줘"
    let e1 = CorrectionCheck.effortPromptVersion, c3 = CorrectionCheck.promptVersion
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("os1-6d-t6-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let directory = CorrectionCheck.storeDirectory(home: home)
    func sha(_ text: String) -> String { RCCRuntimeContract.digest(Data(text.utf8)) }
    for (latest, version) in [(l1, e1), (neutral, c3)] {
        let request = fix6dFollow(opus, [latest]), task = "task-\(version)"
        let key = CorrectionCheck.storeKey(taskID: task, requestSHA256: sha(request))
        // T6-K7: the first build asks the segment's question and keeps its version under 6c's key.
        try check(key == sha(task + "\n" + sha(request) + "\n" + c3), "T6-K7: the key stays 6c's (\(version))")
        let plan = CorrectionCheck.plan(explicitRouteTest: false, hardZero: false, v2Intent: false, request: request, knownModelIDs: known,
                                        lawReading: .taken(outcome: "adopted"), stored: CorrectionCheck.stored(key: key, directory: directory))
        try check(plan == .ask(segment: latest), "T6-K7: asked (\(plan))")
        let capture = D6Capture()
        let ask = d6Stub(.yes, capture: capture)
        let receipt = d6Await { await CorrectionCheck.run(plan, key: key, directory: directory, stage: 5, inventory: d6Installed, ask: ask, active: d6Active) }
        let file = (try? String(contentsOf: directory.appendingPathComponent(key + ".json"), encoding: .utf8)) ?? ""
        try check(capture.systems == [version == e1 ? CorrectionCheck.effortSystemPrompt : CorrectionCheck.systemPrompt] &&
                  receipt?.publicLine.hasPrefix("correction check (\(version)): 1 segment(s): yes") == true &&
                  CorrectionCheck.stored(key: key, directory: directory)?.promptVersion == version && file.contains(version) && !file.contains(latest),
                  "T6-K7 (\(version)): one call with its question; the line and the kept file name \(version) (\(receipt?.publicLine ?? "nil"))")
        // T6-K8: a later build reuses it without a call and names the same version; the builder refuses with the literal.
        let stored = CorrectionCheck.stored(key: key, directory: directory)
        let later = CorrectionCheck.plan(explicitRouteTest: false, hardZero: false, v2Intent: false, request: request, knownModelIDs: known,
                                         lawReading: .storedBefore, stored: stored)
        let counter = D6Capture()
        let counted = d6Stub(.yes, capture: counter)
        let reused = d6Await { await CorrectionCheck.run(later, key: key, directory: directory, stage: 5, inventory: d6Installed, ask: counted, active: d6Active) }
        try check(stored.map { later == .reuse(segment: latest, $0) } == true && counter.systems.isEmpty &&
                  reused?.publicLine == "correction check (\(version)): the task's stored receipt: yes (no call)", "T6-K8 (\(version)): \(reused?.publicLine ?? "nil")")
        if version == e1 {
            let read = try d6Thread([opus, latest], answers: reused?.answers)
            try check(read.outcome == .refused(stage6dEffortSentence(korean: false, word: "opus", chatClosed: false)), "T6-K8: the builder refuses with the literal")
        }
        // T6-K9: no answer is named by the question it was about.
        let absent = d6Await { await CorrectionCheck.check([latest], timeout: 5, inventory: { nil }) }
        let other = d6Await { await CorrectionCheck.check([latest], timeout: 5, inventory: { ["unrelated-model"] }) }
        try check(absent.outcomes == ["ollama_unavailable"] && other.outcomes == ["model_absent"] &&
                  absent.publicLine.hasPrefix("correction check (\(version)): 1 segment(s): ") && other.publicLine.hasPrefix("correction check (\(version)): 1 segment(s): "),
                  "T6-K9 (\(version)): \(absent.publicLine) / \(other.publicLine)")
        let key2 = CorrectionCheck.storeKey(taskID: task + "-2", requestSHA256: sha(request))
        let recorded = d6Await { await CorrectionCheck.run(.unavailable(segment: latest), key: key2, directory: directory, inventory: d6Installed) }
        try check(recorded?.publicLine == "correction check (\(version)): not asked: reader_unavailable (no call; kept for the task)" &&
                  CorrectionCheck.stored(key: key2, directory: directory)?.promptVersion == version, "T6-K9 (\(version)): \(recorded?.publicLine ?? "nil")")
    }
    try check(CorrectionCheck.receiptLine(.nothing(.notFirstBuild), nil) == "correction check (\(c3)): not asked: not_first_build", "T6-K9: the not-asked line names 6c's check")
    // T6-K10: exactly the two current versions are kept and read back.
    for (version, valid) in [(c3, true), (e1, true), ("local_corr_v2_e0", false)] {
        let key = CorrectionCheck.storeKey(taskID: "task-k10-\(version)", requestSHA256: sha(version))
        CorrectionCheck.store(CorrectionCheck.Stored(promptVersion: version, model: nil, segments: [:], latencyMS: 0), key: key, directory: directory)
        let exists = FileManager.default.fileExists(atPath: directory.appendingPathComponent(key + ".json").path)
        try check((CorrectionCheck.stored(key: key, directory: directory) != nil) == valid && exists == valid, "T6-K10: \(version) kept \(valid)")
    }
}

// MARK: Fix design T5-D3 (K8, review A-47): fenced code blocks

private func runFix6dFencedBlocks(_ check: (Bool, String) throws -> Void) throws {
    let original = "claude-opus-4-8로 이 함수 리뷰해줘"
    let code = "let total = items.map(price).reduce(0, +)\nreturn total"
    func lang(_ segments: [String]) -> String? {
        OS1ReplyLanguage.forRequest(segments.count == 1 ? segments[0] : fix6dFollow(segments[0], Array(segments.dropFirst())), outputLanguage: "auto")
    }
    let rows: [(String, [String], String)] = [
        ("a", [original, "이렇게 바꿔줘:\n```swift\n" + code + "\n```"], "ko"),
        ("b", [original, "이렇게 바꿔줘:\n~~~swift\n" + code + "\n~~~"], "ko"),
        ("c", [original, "```swift\n" + code + "\n```"], "ko"),
        ("d", [original, "이렇게 바꿔줘:\n```swift\n" + code], "ko"),
        ("e", ["Review this function with claude-opus-4-8", "Actually, change it like this:\n```swift\n// 합계를 여기서 바로 계산한다\nlet total = 0\n```"], "en"),
        ("f", ["이거 고쳐줘:\n```\n" + code + "\n```"], "ko"),
        ("g", ["Fix this:\n```\n// 합계를 여기서 바로 계산한다\n```"], "en"),
        ("h", ["Review this function with claude-opus-4-8", "그게 아니라 ``` 블록은 지우고 다시 해줘"], "ko"),
        ("i", [original, "그게 아니라 ```\nmodel: claude-opus-4-7\n``` 블록을 지워줘"], "ko"),
    ]
    for (name, segments, expected) in rows {
        let got = lang(segments)
        try check(got == expected, "K8 (\(name)): the owner's words decide \(expected) (\(got ?? "nil"))")
    }
    // (j) the builder on the Codex tile with (a)'s thread: the held id's sentence is Korean.
    let input = try d6Input(rows[0].1, provider: "codex")
    let reading = D6BB.v1Reading(input)
    try check(reading.exact == .outOfScope("claude-opus-4-8") &&
              D6BB.explicitConstraintMessage(input, model: "claude-opus-4-8", outputLanguage: "auto").hasPrefix("claude-opus-4-8은(는) 이 작업의 제공자(Codex)"),
              "K8 (j): on Codex the held id's sentence is in the owner's language (\(reading.exact))")
}

// MARK: Lead decision S6D-L16 (EXAMPLE-BINDS, option b)

/// S6D-L16: when the 6c refusal (C6) is shown and its plain model example, sent as the next correction, would not run (here
/// the S6D-L4 hold over an exclusion whose newest effort statement is unclear, critic conflict 3), the refusal shows the
/// leveled model example; both shown examples bind; wherever the plain example binds, the 6c text stays. The four correction
/// sequences (two exclusions x two unclear latest statements) in Korean and in English, on the Auto and the Claude tiles,
/// under yes and unsure. Expected texts are the literals above (d6RefusalKO/EN, d6RefusalLeveledKO/EN), never the product.
private func runFix6dLeveledExample(_ check: (Bool, String) throws -> Void) throws {
    // (korean, originals, exclusions, the one level between, the template with its own level, unclear latest statements)
    let sets: [(Bool, [String], [String], String, String, [String])] = [
        (true, ["claude-opus-4-8로 이 함수 리뷰해줘", "이 함수 리뷰해줘"], ["그게 아니라 max 말고 high로 해줘", "그게 아니라 opus max 말고"],
         "그게 아니라 리즈닝 low로 해줘", "그게 아니라 opus high로 해줘", ["그게 아니라 리즈닝 high나 xhigh로 해줘", "그게 아니라 high로 해줘"]),
        (false, ["Review this function", "Review this function at max reasoning"], ["Actually, not max", "Actually, not opus at max"],
         "Actually, reasoning: low", "Actually, use opus at high", ["Actually, high reasoning or xhigh", "Actually, lower the reasoning"]),
    ]
    func pref(_ thread: [String], _ tile: String) -> String { tile == "auto" ? d6AppProvider(thread) : tile }
    var leveledRows = 0
    for (korean, originals, exclusions, level, template, latests) in sets {
        let plain = korean ? "그게 아니라 opus로 해줘" : "Actually, use opus"
        let leveled = korean ? "그게 아니라 opus high로 해줘" : "Actually, use opus at high"
        let effortExample = korean ? "그게 아니라 리즈닝 high로 해줘" : "Actually, reasoning: high"
        for original in originals {
            for exclusion in exclusions {
                for latest in latests {
                    let thread = [original, exclusion, level, template, latest]
                    for tile in ["auto", "claude"] {
                        // The condition: the plain model example, sent next, would not run (the S6D-L4 hold, prefixed).
                        let plainNext = try d6Thread(thread + [plain], provider: pref(thread + [plain], tile))
                        try check(plainNext.outcome.isRefused, "S6D-L16 check 0 on \(tile) (\(original.prefix(10)), \(exclusion), \(latest)): the plain example would not run (\(plainNext.outcome))")
                        for answer in [CorrectionCheck.Answer.yes, .unsure] {
                            let got = try d6Thread(thread, provider: pref(thread, tile), answers: [latest: answer])
                            // S6D-L16 check 1 (kills the mutant "the leveled form never used").
                            try check(got.outcome == .refused(stage6dLeveledRefusalSentence(korean: korean, word: "opus", chatClosed: false)),
                                      "S6D-L16 check 1 on \(tile) (\(original.prefix(10)), \(exclusion), \(latest), \(answer)): C6 with the leveled example (\(got.outcome))")
                            guard answer == .yes else { continue }
                            leveledRows += 1
                            // S6D-L16 check 2 (S6D-L10): both examples, taken from the produced sentence, bind when sent next.
                            let examples = d6MarkerExamples(d6Text(got.outcome))
                            try check(examples == [leveled, effortExample], "S6D-L16 check 2: the two marked examples \(examples)")
                            for example in examples {
                                let next = thread + [example]
                                let read = try d6Thread(next, provider: pref(next, tile))
                                let binds = example == leveled ? read.outcome == .family("opus") : read.outcome.runs
                                try check(binds && read.effort == "high",
                                          "S6D-L16 check 2 on \(tile) (\(original.prefix(10)), \(exclusion), \(latest)): \(example) sent next runs at high (\(read.outcome), \(read.effort ?? "none"))")
                            }
                        }
                    }
                }
            }
            // S6D-L16 check 3 (kills the mutant "the leveled form always used"): where the plain example binds (an answered
            // exclusion, T3 check 5's form), the 6c text stays, and the plain example sent next runs.
            let answered = [original, exclusions[0], korean ? "그게 아니라 리즈닝 high로 해줘" : "Actually, reasoning: high",
                            korean ? "그게 아니라 더 짧게 해줘" : "Actually, keep the tests."]
            for tile in ["auto", "claude"] {
                let got = try d6Thread(answered, provider: pref(answered, tile), answers: [answered.last!: .yes])
                try check(got.outcome == .refused(stage6dRefusalSentence(korean: korean, word: "opus", chatClosed: false)),
                          "S6D-L16 check 3 on \(tile) (\(original.prefix(10))): the plain 6c text where the plain example binds (\(got.outcome))")
                let next = answered + [plain]
                let read = try d6Thread(next, provider: pref(next, tile))
                try check(read.outcome == .family("opus") && read.effort == "high", "S6D-L16 check 3 on \(tile): \(plain) sent next runs (\(read.outcome))")
            }
        }
    }
    try check(leveledRows == 32, "S6D-L16: 32 leveled rows under yes (\(leveledRows))")
    // The product's two forms (the 6c pins keep the plain one as the default).
    for korean in [true, false] {
        for codex in [false, true] {
            let word = codex ? "sol" : "opus"
            try check(CorrectionCheck.refusal(korean: korean, codex: codex) == stage6dRefusalSentence(korean: korean, word: word, chatClosed: false) &&
                      CorrectionCheck.refusal(korean: korean, codex: codex, leveled: true) == stage6dLeveledRefusalSentence(korean: korean, word: word, chatClosed: false) &&
                      CorrectionCheck.refusal(korean: korean, codex: codex, chatLaneClosed: true, leveled: true) == stage6dLeveledRefusalSentence(korean: korean, word: word, chatClosed: true),
                      "S6D-L16: the two literal forms (\(korean ? "ko" : "en"), \(word))")
        }
    }
}
