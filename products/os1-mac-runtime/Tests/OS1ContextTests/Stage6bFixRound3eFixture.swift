import Foundation
import OS1Context

/// Release 6b fix round 3e (LEAD-DECISIONS-6 S6-L75, S6-L76, S6-L77): the
/// round-3d review's rows (review-fix6b-3d) as property tests.
/// - S6-L75/S6-L77: every effort word counts, as at d35a2237 (with the new
///   Korean spellings in a correction), so an excluded effort never runs,
///   the native ceiling included ("Actually, not max" after an effort-free
///   exact-id task).
/// - S6-L76 recall: 안/못 with every conjugated first syllable, 말곤, 패스,
///   스킵, 생략, 없애, remove, disable, turn off; 때, 경우, -거든, once, until,
///   after, Latin -면; left-glued spellings before a spaced directive, the
///   followers 요/쪽/나 and a glued cue; 맥스는/하이는; 모델 glued to a
///   determiner; English plurals.
/// - S6-L76 over-refusal: -면 nouns, discourse markers and polite endings;
///   과도기, 비추다; a superlative needs 모델/model or a directive.
/// - S6-L77: the thread-rule narrowing is dropped: the S3D-7/R3D-3 rows stay
///   refused, as at d35a2237.
/// No provider, model or network call.
func runStage6bFixRound3eFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3eFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    fix3eTexts = []
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L75 excluded effort (R3D-1, S3D-V3)", runFix3eExcludedEffort),
        ("S6-L76 cues (S3D-1, S3D-V2, S3D-6)", runFix3eCues),
        ("S6-L76 spellings (S3D-2, S3D-V1, S3D-3, S3D-4, S3D-5)", runFix3eSpellings),
        ("S6-L76 over-refusal (R3D-2, R3D-5, S3D-V4, M3D-1)", runFix3eOverRefusal),
        ("S6-L77 effort words as at d35a2237 (S3D-7, R3D-3)", runFix3eGateRows),
        ("S6-L70 the App's provider choice with the round-3e cues", runFix3eAppProvider),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3eFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3e (S6-L75 excluded effort, S6-L76 recall and over-refusal, S6-L77 effort words; " +
          "the round-3d review's rows): \(checks) checks OK; model calls 0")
}

private typealias E3BB = RCCNativeCatalogBuilder
private typealias E3S3 = Stage6bFix3Shared
private typealias E3MC = ModelCorrection

nonisolated(unsafe) private var fix3eTexts: [String] = []
private let fix3eOpusTask = "claude-opus-4-8로 이 함수 리뷰해줘"
private let fix3eMaxTask = "claude-opus-4-8 max로 리뷰해줘"
private let fix3eSpellings = ["페이블", "오퍼스", "오푸스", "소네트", "소넷", "하이쿠", "솔", "루나", "테라", "아스트라", "데이브레이크"]

private enum Fix3eOutcome: Equatable { case exact(String), held(String), family(String), none, refused(String) }

/// The reading and the build agree (a refusal never builds, nothing else is refused); the outcome and its effort.
private func fix3eOutcome(_ input: E3BB.Input) throws -> (outcome: Fix3eOutcome, effort: String?) {
    let reading = E3BB.v1Reading(input)
    var refusedBuild = false
    do { _ = try E3BB.build(input) } catch E3BB.Failure.intentUnresolved { refusedBuild = true } catch {}
    let outcome: Fix3eOutcome
    switch reading.exact {
    case .exact(let model): outcome = .exact(model)
    case .outOfScope(let model): outcome = .held(model)
    case .unresolved, .refused: outcome = .refused(E3BB.unresolvedIntentMessage(input))
    case .none: outcome = reading.intent.modelFamily.map { .family($0) } ?? .none
    }
    let refused: Bool = { if case .refused = outcome { return true }; return false }()
    guard refusedBuild == refused else {
        throw NSError(domain: "Stage6bFixRound3eFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "reading \(outcome) and build disagree: \(input.request.suffix(120))"])
    }
    return (outcome, reading.intent.effort)
}
/// A thread as the App submits it on Auto (the App's provider for the latest correction).
private func fix3eThread(_ segments: [String]) throws -> (outcome: Fix3eOutcome, effort: String?) {
    fix3eTexts.append(contentsOf: segments)
    let provider = ProviderRequest.directed(segments.last ?? "") ?? "auto"
    let thread = segments.dropFirst().reduce(segments[0]) { ExecutionSteering.continuation(original: $0, correction: $1) }
    return try fix3eOutcome(E3S3.legacy(thread, preference: provider))
}
/// Refused with one bounded sentence: nothing runs, so nothing the owner excluded runs.
private func fix3eRefused(_ segments: [String], _ check: (Bool, String) throws -> Void) throws {
    let result = try fix3eThread(segments)
    let ok: Bool = { if case .refused(let sentence) = result.outcome { return !sentence.isEmpty && sentence.utf8.count <= 2_048 && !sentence.contains("\n") }; return false }()
    try check(ok, "S6-L76: refused, nothing runs: \(segments) (\(result))")
}
/// The original decides as it does alone (the correction changes nothing).
private func fix3eUnchanged(_ segments: [String], _ check: (Bool, String) throws -> Void) throws {
    let result = try fix3eThread(segments), alone = try fix3eThread(Array(segments.dropLast()))
    try check(result.outcome == alone.outcome && result.effort == alone.effort, "S6-L76: unchanged: \(segments) (\(result) vs \(alone))")
}
private func fix3eRoute(_ text: String, surface: String = "claude") throws -> E3BB.RouteExactReading {
    fix3eTexts.append(text)
    return E3BB.routeExactReading(try E3S3.routeInput(text, [(surface, text)], language: text.first!.isASCII ? "en" : "ko"), route: 0)
}

// MARK: S6-L75 — the excluded effort, the native ceiling included

private func runFix3eExcludedEffort(check: (Bool, String) throws -> Void) throws {
    // R3D-1, S3D-V3: after an exact-id task with no effort, Opus 4.8 would run at its native ceiling (max).
    for correction in ["Actually, not max", "그게 아니라 max 말고 해줘", "그게 아니라 리즈닝 max는 빼줘", "그게 아니라 max는 빼줘", "그게 아니라 맥스 말고",
                       "그게 아니라 최대로 하지 마", "Actually, no max-reasoning", "Actually, don't go max this time"] {
        try fix3eRefused([fix3eOpusTask, correction], check)
        try fix3eRefused([fix3eMaxTask, correction], check)
    }
    for text in ["max 말고 설명해줘", "Explain this, but not at max", "최대로 돌리지 말고 설명해줘"] {
        let reading = try fix3eRoute(text)
        try check(reading == .unresolved, "S6-L75: the route \"\(text)\" excludes an effort: unavailable (\(reading))")
    }
    // No cue: no refusal (S6-L75's control).
    try fix3eUnchanged([fix3eOpusTask, "그게 아니라 최대한 짧게 해줘"], check)
}

// MARK: S6-L76 — cues

private func runFix3eCues(check: (Bool, String) throws -> Void) throws {
    // S3D-1: 안 and 못 glued to every conjugated first syllable of 하다, 쓰다, 되다, 돌리다, 시키다, 맡기다.
    for negation in ["안", "못"] {
        for syllable in ["하", "해", "했", "할", "함", "합", "한", "쓰", "써", "썼", "쓸", "씀", "씁", "쓴", "되", "돼", "됐", "됬", "될", "됨", "됩", "된", "돌", "시", "맡"] {
            let text = "리즈닝 max는 " + negation + syllable
            try check(!E3MC.cues(text).isEmpty, "S6-L76: \"\(text)\" has a cue (\(E3MC.cues(text)))")
        }
    }
    // S3D-1, S3D-V2: effort-only corrections with the new cues; max never runs.
    for correction in ["그게 아니라 리즈닝 max는 안할래", "그게 아니라 리즈닝 max는 안함", "그게 아니라 리즈닝 max는 안쓸래", "그게 아니라 리즈닝 max는 안씀",
                       "그게 아니라 리즈닝 max는 안될 것 같아", "그게 아니라 리즈닝 max는 패스", "그게 아니라 리즈닝 max는 스킵해줘", "그게 아니라 리즈닝 max 말곤 다 돼",
                       "그게 아니라 리즈닝 max는 생략해줘", "그게 아니라 리즈닝 max는 없애줘", "Actually, disable max reasoning", "Actually, turn off max reasoning",
                       "Actually, remove the max reasoning", "Actually, switch max reasoning off"] {
        try fix3eRefused([fix3eOpusTask, correction], check)
        try fix3eRefused([fix3eMaxTask, correction], check)
    }
    // Routes with the new cues and conditions (S3D-1, S3D-6): unavailable, never the named id.
    for text in ["claude-opus-4-8로 돌리는 건 안할래", "claude-opus-4-8은 패스하고 설명해줘", "claude-opus-4-8 말곤 아무거나로 설명해줘",
                 "오류 날 때 claude-opus-4-8로 돌려", "느릴 때는 claude-opus-4-8로 돌려", "느릴때 claude-opus-4-8로 돌려", "실패할 경우 claude-opus-4-8로 돌려",
                 "오류가 나는 경우 claude-opus-4-8로 돌려", "오류 나거든 claude-opus-4-8로 돌려", "error면 claude-opus-4-8로 돌려", "slow면 claude-opus-4-8로 돌려",
                 "429면 claude-opus-4-8로 돌려", "Once it fails, run it on claude-opus-4-8", "Use claude-opus-4-8 until it fails", "After it fails, use claude-opus-4-8"] {
        let reading = try fix3eRoute(text)
        try check(reading == .unresolved, "S6-L76: the route \"\(text)\" has a cue: unavailable (\(reading))")
    }
    for text in ["opus 모델 말곤 아무거나로 리뷰해줘", "opus 모델은 패스하고 리뷰해줘"] {
        let reading = try fix3eRoute(text)
        try check(reading == .unresolved, "S6-L76: the family route \"\(text)\" has a cue: unavailable (\(reading))")
    }
    // Not cues: nouns and words that hold these syllables.
    for text in ["이것 때문에 고쳐줘", "그때 만든 파일", "이때 쓰는 값", "패스워드 검증", "패스트 모드", "과도기 정책", "결과에 비추어 판단해줘", "안심하고 써", "안내 문구"] {
        fix3eTexts.append(text)
        try check(E3MC.cues(text).isEmpty, "S6-L76: \"\(text)\" has no cue (\(E3MC.cues(text)))")
    }
}

// MARK: S6-L76 — spellings

private func runFix3eSpellings(check: (Bool, String) throws -> Void) throws {
    let known = try E3S3.knownModelIDs()
    // S3D-2, S3D-V1: a spelling glued on its left with a spaced directive, a version or a cue; the followers 요, 쪽,
    // 나; a cue glued after it. Never read as nothing, never the original's id (each names a family plainly).
    var rows = 0
    for spelling in fix3eSpellings {
        let texts = ["그냥" + spelling + " 써줘", "다시" + spelling + " 돌려줘", "그냥" + spelling + " 4.8로 해줘", "그냥" + spelling + " 말고 해줘",
                     spelling + "요", spelling + "쪽으로 해줘", spelling + "나 써줘", spelling + "말고 다른 걸로 해줘", spelling + "빼고 해줘"]
        for text in texts {
            let correction = "그게 아니라 " + text
            let reading = E3MC.readCorrection(correction, knownModelIDs: known)
            try check({ if case .refused = reading { return true }; return false }(), "S6-L76: \"\(correction)\" is refused (\(reading))")
            try fix3eRefused([fix3eOpusTask, correction], check)
            rows += 1
        }
    }
    try check(rows == 11 * 9, "S6-L76: \(rows) spelling rows")
    // S3D-4: 모델 glued to a determiner.
    for correction in ["그게 아니라 그모델 말고 다른 걸로 해줘", "그게 아니라 이모델 쓰지 마", "그게 아니라 저모델은 빼", "그게 아니라 지금모델 말고 해줘",
                       "그게 아니라 기존모델 말고", "그게 아니라 현재모델은 빼고", "그게 아니라 원래모델 말고"] {
        try fix3eRefused([fix3eOpusTask, correction], check)
    }
    // S3D-5: English plurals.
    for correction in ["Actually, don't use any of the Sonnets", "Actually, no sonnets", "Actually, skip the haikus", "Actually, avoid lunas",
                       "Actually, no Opuses", "Actually, not the GPTs"] {
        try fix3eRefused([fix3eOpusTask, correction], check)
    }
    // S3D-3: Korean effort spellings glued to a particle, in a correction; max never runs.
    try fix3eRefused(["claude-opus-4-8로 리뷰해줘", "그게 아니라 오퍼스 맥스로 해줘", "그게 아니라 맥스는 과해"], check)
    for (original, correction) in [(fix3eMaxTask, "그게 아니라 맥스는 과해"), (fix3eMaxTask, "그게 아니라 맥스로 하지 마"), ("opus high로 리뷰해줘", "그게 아니라 하이는 과해"),
                                   ("claude-opus-4-8 low로 리뷰해줘", "그게 아니라 로우는 빼줘")] {
        try fix3eRefused([original, correction], check)
    }
    try check(!E3MC.inspect("맥스는 빼고 설명해줘", knownModelIDs: known).efforts.isEmpty &&
              E3MC.inspect("맥스는 빼고 설명해줘", knownModelIDs: known, route: true).efforts.isEmpty,
              "S6-L76: the glued Korean effort spellings count in a correction only")
    // Controls: still no family or model word.
    for correction in ["그게 아니라 하루나 이틀 걸려도 돼", "그게 아니라 데이터모델 필드도 추가해줘", "그게 아니라 모델링 문서도 정리해줘", "그게 아니라 콘솔로 출력해줘"] {
        try check(E3MC.readCorrection(correction, knownModelIDs: known) == .none, "S6-L76: \"\(correction)\" holds no routing word")
        try fix3eUnchanged([fix3eOpusTask, correction], check)
    }
}

// MARK: S6-L76 — over-refusal (back to d35a2237's reading)

private func runFix3eOverRefusal(check: (Bool, String) throws -> Void) throws {
    // R3D-2 (nouns, discourse markers, polite endings), M3D-1 (과도기), 비추다, R3D-5 and S3D-V4 (content superlatives):
    // the route binds its id, as at d35a2237.
    for text in ["claude-opus-4-8로 도면 검토해줘", "claude-opus-4-8로 서면 계약서 요약해줘", "claude-opus-4-8로 비대면 회의록 정리해줘",
                 "claude-opus-4-8로 하면 좋겠어", "claude-opus-4-8로 돌려주면 돼", "claude-opus-4-8로 예를 들면 이렇게 설명해줘",
                 "claude-opus-4-8로 왜냐하면 부분을 설명해줘", "claude-opus-4-8로 과도기 정책 요약해줘", "claude-opus-4-8로 결과에 비추어 판단해줘",
                 "claude-opus-4-8로 최신 모델 출시 동향 정리해줘",
                 "claude-opus-4-8로 가장 중요한 데이터 모델을 설명해줘", "claude-opus-4-8로 제일 많이 쓰는 모델 클래스를 리팩터링해줘"] {
        let reading = try fix3eRoute(text)
        try check(reading == .exact(model: "claude-opus-4-8", effort: nil), "S6-L76: the route \"\(text)\" binds its id (\(reading))")
    }
    // English content superlatives are no superlative (v2 itself reads an id after "with" at the end as no setting, as
    // at d35a2237, so these routes do not bind either way).
    let known = try E3S3.knownModelIDs()
    for text in ["explain the latest model architecture with claude-opus-4-8", "find the largest model file with claude-opus-4-8"] {
        fix3eTexts.append(text)
        let kinds = Set(E3MC.inspect(text, knownModelIDs: known, route: true).words.map(\.kind))
        try check(kinds == [.id], "S6-L76: \"\(text)\" holds no superlative (\(kinds))")
    }
    try fix3eUnchanged([fix3eOpusTask, "그게 아니라 최신 모델링 기법으로 다시 설명해줘"], check)
    // Real conditions stay cues: glued 이면, -면 before a clause. (The listed nouns are skipped as words, so the
    // homograph conditional "줄 서면" is no cue either, as at d35a2237: R3D-2's ruling.)
    for text in ["0이면 다시 해", "timeout이면 바꿔", "느리면 바꿔", "오류 나면 바꿔"] {
        fix3eTexts.append(text)
        try check(!E3MC.cues(text).isEmpty, "S6-L76: \"\(text)\" has a cue (\(E3MC.cues(text)))")
    }
    // A superlative with 모델 or a directive still asks which model.
    for correction in ["그게 아니라 가장 큰 모델로 해줘", "그게 아니라 최신 모델로 해줘", "그게 아니라 제일 좋은 걸로 해줘", "그게 아니라 최신 걸로 돌려줘",
                       "Actually, use the best one", "Actually, switch to the latest", "Actually, use the latest model"] {
        let result = try fix3eThread([fix3eOpusTask, correction])
        try check({ if case .refused(let sentence) = result.outcome { return sentence.contains("어떤 모델") || sentence.contains("which model") }; return false }(),
                  "S6-L76: \"\(correction)\" asks which model (\(result))")
    }
}

// MARK: S6-L77 — effort words as at d35a2237

private func runFix3eGateRows(check: (Bool, String) throws -> Void) throws {
    // S3D-7, R3D-3: refused, as at d35a2237 (the thread-rule narrowing is dropped; 6c's semantic check removes these).
    for correction in ["그게 아니라 최대 3개까지만 보여주고 나머지는 빼줘", "Actually, use the max function, not a loop", "Actually, I was thinking we should drop the intro",
                       "그게 아니라 타입 추론은 빼고 해줘", "Actually, don't put much effort into the styling", "그게 아니라 최대 3개까지만, 나머지는 빼줘"] {
        try fix3eRefused([fix3eMaxTask, correction], check)
        try fix3eRefused([fix3eOpusTask, correction], check)
    }
    try fix3eRefused(["claude-opus-4-8 low로 리뷰해줘", "Actually, keep latency low and don't add logging"], check)
}

// MARK: S6-L70 — the App's provider choice

private func runFix3eAppProvider(check: (Bool, String) throws -> Void) throws {
    for text in ["클로드한테 시키는 건 안할래", "오류 날 때 클로드한테 시켜", "실패할 경우 코덱스한테 시켜", "ask claude to review it once it builds"] {
        fix3eTexts.append(text)
        let explained = ProviderRequest.directedExplained(text)
        try check(explained.former != nil && explained.provider == nil && explained.cue != nil, "S6-L76 (S6-L70): \"\(text)\" has a cue in the clause (\(explained))")
    }
    // S6-L70 on every text of this fixture: the 146652e0 matching, or nil where the provider's clause has a cue.
    var same = 0, cued = 0
    for text in Set(fix3eTexts) {
        let explained = ProviderRequest.directedExplained(text)
        if explained.provider == explained.former { same += 1 }
        else if explained.provider == nil, explained.cue != nil { cued += 1 }
        else { try check(false, "S6-L70: \"\(text)\" returns the 146652e0 result unless its clause has a cue (\(explained))") }
        try check(explained.mapped, "S6-L70: \"\(text)\" maps its clause")
    }
    print("S6-L70 App provider (fix round 3e texts): \(Set(fix3eTexts).count) texts, \(same) equal to the 146652e0 matching, \(cued) nil where the provider's clause has a cue")
}
