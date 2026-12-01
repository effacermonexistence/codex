import Foundation
import OS1Context

/// Release 6b fix round 3d (LEAD-DECISIONS-6 S6-L74): the routing-word
/// detector errs towards finding a word. A found word only refuses a
/// correction or makes a route unavailable; it never reads anything
/// positively.
/// - Korean family spellings glued to Hangul before a particle, 모델 or a
///   directive (S3C-1); templates keep the legacy spellings ("솔로 해줘" is
///   refused, never sol).
/// - "모델" and "model(s)" as words of their own in a correction (S3C-2, S3C-3,
///   S3C-7), and more superlative phrases.
/// - Cue list additions (S3C-5, S3C-8): glued 안, 과해, 불필요, -면, when, in
///   case, otherwise.
/// - Family-word routes follow the cue rule and the effort rule (S3C-4).
/// - Effort words count only where the legacy reading finds an effort (S3C-6,
///   R3C-2), or where they name an effort an older segment gives. (Fix round
///   3e, S6-L75 and S6-L76's gate: every effort word counts again, as at
///   d35a2237; the rows marked C3E-2 below.)
/// Property tests over every failure scenario of the round-3c review
/// (review-fix6b-3c): the original's exact id never binds after a correction
/// that contains a routing word unless the correction is a template naming
/// that same id; an excluded model, family, provider or effort never runs;
/// ordinary corrections and routes without routing words or effort context are
/// unchanged. No provider, model or network call.
func runStage6bFixRound3dFixtures() throws {
    var checks = 0, failed = 0, group = ""
    // With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing check, per group, instead of stopping
    // at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3dFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    fix3dTexts = []
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L74 glued family spellings (S3C-1)", runFix3dGlued),
        ("S6-L74 model words and superlatives (S3C-2, S3C-3, S3C-7)", runFix3dModelWords),
        ("S6-L74 cue additions (S3C-5, S3C-8)", runFix3dCues),
        ("S6-L74 family-word routes (S3C-4)", runFix3dFamilyRoutes),
        ("S6-L74 effort words (S3C-6, R3C-2)", runFix3dEffort),
        ("S6-L70 the App's provider choice with the added cues", runFix3dAppProvider),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3dFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3d (S6-L74 glued family spellings, model words, cues, family-word routes, effort words; " +
          "the round-3c review's failure scenarios): \(checks) checks OK; model calls 0")
}

private typealias D3BB = RCCNativeCatalogBuilder
private typealias D3S3 = Stage6bFix3Shared
private typealias D3MC = ModelCorrection

/// Every correction and task text this fixture reads (the App group checks S6-L70 on them).
nonisolated(unsafe) private var fix3dTexts: [String] = []

// MARK: What a correction decides

private enum Fix3dOutcome: Equatable, CustomStringConvertible {
    case exact(String), outOfScope(String), family(String), noConstraint, refused(String)
    var description: String {
        switch self {
        case .exact(let model): return "binds \(model)"
        case .outOfScope(let model): return "holds \(model) (out of scope)"
        case .family(let family): return "family \(family)"
        case .noConstraint: return "no constraint"
        case .refused(let sentence): return "refused: \(sentence)"
        }
    }
    var refusal: String? { if case .refused(let sentence) = self { return sentence }; return nil }
}
/// The reading and the build agree: a refusal never builds, and nothing else is refused.
private func fix3dOutcome(_ input: D3BB.Input) throws -> (outcome: Fix3dOutcome, effort: String?) {
    let reading = D3BB.v1Reading(input)
    var refusedBuild = false
    do { _ = try D3BB.build(input) } catch D3BB.Failure.intentUnresolved { refusedBuild = true } catch {}
    let outcome: Fix3dOutcome
    switch reading.exact {
    case .exact(let model): outcome = .exact(model)
    case .outOfScope(let model): outcome = .outOfScope(model)
    case .unresolved, .refused: outcome = .refused(D3BB.unresolvedIntentMessage(input))
    case .none: outcome = reading.intent.modelFamily.map { .family($0) } ?? .noConstraint
    }
    guard refusedBuild == (outcome.refusal != nil), reading.intent.exactModel == { if case .exact(let model) = outcome { return model }; return nil }() else {
        throw NSError(domain: "Stage6bFixRound3dFixture", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "the reading (\(outcome)) and the build (intent refused: \(refusedBuild), intent \(reading.intent)) disagree for: \(input.request.suffix(120))"])
    }
    return (outcome, reading.intent.effort)
}
/// A correction thread as the App submits it: on configured Auto the provider is the one the App chooses for the
/// latest correction (`ProviderRequest.directed`), else Auto; on a tile, the tile's.
private func fix3dCorrection(_ original: String, _ corrections: [String], tile: String = "auto") throws
    -> (outcome: Fix3dOutcome, effort: String?, provider: String) {
    fix3dTexts.append(original); fix3dTexts.append(contentsOf: corrections)
    let provider = tile == "auto" ? (ProviderRequest.directed(corrections.last ?? "") ?? "auto") : tile
    let thread = corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
    let result = try fix3dOutcome(D3S3.legacy(thread, preference: provider))
    return (result.outcome, result.effort, provider)
}
private func fix3dFamily(_ id: String) -> String? { RoutingIntent.families.first { RoutingIntent.model(id, belongsTo: $0) } }
private let fix3dOpusTask = "claude-opus-4-8로 이 함수 리뷰해줘"
private let fix3dOpus47Task = "claude-opus-4-7로 리뷰해줘"
private let fix3dMaxTask = "claude-opus-4-8 max로 리뷰해줘"

/// What a row is expected to decide.
private enum Fix3dExpect: Equatable { case binds(String), family(String), refused, original }

/// S6-L74's invariants for the latest correction of a thread, and its stated result.
/// - `originalID`: the original task's exact id (nil when it names none).
/// - `excluded`: the ids, families ("family:opus"), providers ("provider:claude") and efforts ("effort:max") the
///   correction excludes.
@discardableResult
private func fix3dRow(_ original: String, _ corrections: [String], originalID: String?, expect: Fix3dExpect, excluded: [String] = [],
                      tile: String = "auto", check: (Bool, String) throws -> Void) throws -> Fix3dOutcome {
    let known = try D3S3.knownModelIDs()
    let correction = corrections.last ?? ""
    let (outcome, effort, provider) = try fix3dCorrection(original, corrections, tile: tile)
    let seen = D3MC.inspect(correction, knownModelIDs: known)
    let reading = D3MC.readCorrection(correction, knownModelIDs: known)
    let label = "\"\(correction)\" after \"\(original)\"\(corrections.count > 1 ? " (+\(corrections.count - 1) older)" : "") (\(outcome); effort \(effort ?? "nil"); App \(provider))"
    // An excluded id, family, provider or effort never binds, is never chosen and never runs.
    for item in excluded {
        if item.hasPrefix("provider:") {
            try check(provider != String(item.dropFirst(9)), "S6-L74: an excluded provider is never chosen: \(label)")
        } else if item.hasPrefix("family:") {
            let family = String(item.dropFirst(7))
            let bound: Bool = { if case .exact(let model) = outcome { return RoutingIntent.model(model, belongsTo: family) }; return false }()
            try check(outcome != .family(family) && !bound, "S6-L74: the excluded family \(family) never binds: \(label)")
        } else if item.hasPrefix("effort:") {
            // Nothing runs, or an effort the owner named runs and it is not the excluded one.
            try check(outcome.refusal != nil || (effort != nil && effort != String(item.dropFirst(7))),
                      "S6-L74: the excluded effort \(item.dropFirst(7)) never runs: \(label)")
        } else {
            try check(outcome != .exact(item) && fix3dFamily(item).map { outcome != .family($0) } ?? true,
                      "S6-L74: the excluded id \(item) never binds, nor its family: \(label)")
        }
    }
    // After a correction with a routing word the original's id binds only through a template naming it.
    if let originalID, !seen.words.isEmpty, outcome == .exact(originalID) {
        try check({ if case .template(.id(let id), _) = reading { return id == originalID }; return false }(),
                  "S6-L74: the original's id binds only through a template naming it: \(label)")
    }
    // No correction with a routing word and a cue binds a target (a template's own "instead" is part of it).
    let templated: Bool = { if case .template = reading { return true }; return false }()
    if !seen.words.isEmpty, !seen.cues.isEmpty, !templated {
        try check(outcome.refusal != nil, "S6-L74: a correction with a routing word and a cue (\(seen.cues)) binds nothing: \(label)")
    }
    switch expect {
    case .binds(let id): try check(outcome == .exact(id), "S6-L74: binds \(id): \(label)")
    case .family(let family): try check(outcome == .family(family), "S6-L74: the template is the family \(family): \(label)")
    case .refused: try check(fix3dCarriesSentence(outcome.refusal, words: seen.words), "S6-L74: refused with the sentence that names what was found: \(label)")
    case .original:
        let alone = try fix3dOutcome(D3S3.legacy(original))
        try check(outcome == alone.outcome && effort == alone.effort, "S6-L74: unchanged: the original decides as alone (\(alone.outcome), \(alone.effort ?? "nil")): \(label)")
    }
    return outcome
}
/// A refusal names a routing word it found, or asks which model, or names the provider or the effort words.
private func fix3dCarriesSentence(_ sentence: String?, words: [D3MC.RoutingWord]) -> Bool {
    guard let sentence, !sentence.isEmpty, !sentence.contains("\n"), sentence.utf8.count <= 2_048 else { return false }
    return words.contains { sentence.contains($0.text) } || sentence.contains("어떤 모델") || sentence.contains("which model") ||
        sentence.contains("ChatGPT") || sentence.contains("Claude") || sentence.contains("Codex") || sentence.contains("리즈닝") ||
        sentence.contains("reasoning")
}
/// The how-to of a one-word sentence ("…'X'처럼 그 말만 보내 주고…"), if it has one.
private func fix3dHowTo(_ sentence: String) -> String? {
    guard let range = sentence.range(of: #"'([^']+)'처럼 그 말만"#, options: .regularExpression) else { return nil }
    let quoted = sentence[range].dropFirst()
    return quoted.prefix(while: { $0 != "'" }).description
}

// MARK: S3C-1 — glued Korean family spellings

private let fix3dSpellings: [(String, String)] = [("페이블", "fable"), ("오퍼스", "opus"), ("오푸스", "opus"), ("소네트", "sonnet"), ("소넷", "sonnet"),
                                                  ("하이쿠", "haiku"), ("솔", "sol"), ("루나", "luna"), ("테라", "terra"), ("아스트라", "astra"),
                                                  ("데이브레이크", "daybreak")]

private func runFix3dGlued(check: (Bool, String) throws -> Void) throws {
    let known = try D3S3.knownModelIDs()
    // The review's rows (S3C-1): each names a family plainly; refused with the sentence, never the original's id.
    for (correction, family) in [("그게 아니라 테라한테 시켜줘", "terra"), ("그게 아니라 테라에게 맡겨줘", "terra"), ("그게 아니라 솔한테 시켜줘", "sol"),
                                 ("그게 아니라 솔에게 맡겨줘", "sol"), ("그게 아니라 솔로 해줘", "sol"), ("그게 아니라 테라로해줘", "terra"),
                                 ("그게 아니라 솔모델로 해줘", "sol"), ("그게 아니라 테라모델로 해줘", "terra"), ("그게 아니라 그냥오퍼스로 해줘", "opus"),
                                 ("그게 아니라 최신오퍼스로 해줘", "opus"), ("아니 다시소네트로 돌려줘", "sonnet")] {
        let outcome = try fix3dRow(fix3dOpusTask, [correction], originalID: "claude-opus-4-8", expect: .refused, check: check)
        let seen = D3MC.inspect(correction, knownModelIDs: known)
        try check(seen.words.contains { $0.kind == .family && $0.value == family }, "S6-L74: \"\(correction)\" holds the family word \(family) (\(seen.words.map(\.text)))")
        // The sentence's how-to is a form the templates read, naming that family (never "솔로 해줘" again).
        guard let sentence = outcome.refusal, let how = fix3dHowTo(sentence) else {
            try check(false, "S6-L74: \"\(correction)\" gets the one-word sentence with a how-to (\(outcome))"); continue
        }
        try check(D3MC.readCorrection(how, knownModelIDs: known) == .template(.family(family), effort: nil),
                  "S6-L74: the how-to '\(how)' of \"\(correction)\" is the template of \(family) (\(D3MC.readCorrection(how, knownModelIDs: known)))")
    }
    // The decision's own examples: found, and for 솔로 the legacy precision (never sol).
    for text in ["그게 아니라 솔한테 시켜줘", "그게 아니라 테라에게 맡겨줘", "그게 아니라 솔로 해줘", "그게 아니라 그냥오퍼스로 해줘", "그게 아니라 테라모델로 해줘"] {
        let reading = D3MC.readCorrection(text, knownModelIDs: known)
        try check({ if case .refused = reading { return true }; return false }(), "S6-L74: \"\(text)\" is refused, never read positively (\(reading))")
    }
    // Controls: the legacy spellings still make templates.
    for (text, family) in [("그게 아니라 테라로 해줘", "terra"), ("그게 아니라 솔 모델로 해줘", "sol"), ("그게 아니라 오퍼스한테 시켜줘", "opus"),
                           ("그게 아니라 sol한테 시켜줘", "sol"), ("그게 아니라 테라께 부탁해", "terra"), ("그게 아니라 소넷으로 해줘", "sonnet")] {
        try check(D3MC.readCorrection(text, knownModelIDs: known) == .template(.family(family), effort: nil),
                  "S6-L66: \"\(text)\" is still the template of \(family) (\(D3MC.readCorrection(text, knownModelIDs: known)))")
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .family(family), check: check)
    }
    // Property, every spelling x follower x glued prefix: never read as nothing; positive only as a template of that
    // family (the legacy spellings); after an exact-id task the id never binds again.
    let followers = ["로 해줘", "으로 해줘", "한테 시켜줘", "에게 맡겨줘", "께 부탁해", "모델로 해줘", "는 쓰지 마", "를 써줘", "만 써줘", "도 돌려줘", "써줘", "돌려줘"]
    var rows = 0
    for (spelling, family) in fix3dSpellings {
        for follower in followers {
            for prefix in ["", "그냥", "다시", "최신"] {
                let correction = "그게 아니라 " + prefix + spelling + follower
                let reading = D3MC.readCorrection(correction, knownModelIDs: known)
                switch reading {
                case .none: try check(false, "S6-L74: \"\(correction)\" names \(family): never read as nothing")
                case .template(let target, _): try check(target == .family(family) && prefix.isEmpty, "S6-L74: \"\(correction)\" binds only its own family, by the legacy spelling (\(reading))")
                case .refused(let sentence): try check(fix3dCarriesSentence(sentence, words: D3MC.inspect(correction, knownModelIDs: known).words), "S6-L74: \"\(correction)\" is refused with the sentence (\(sentence))")
                }
                if prefix.isEmpty || prefix == "그냥" {
                    let outcome = try fix3dCorrection(fix3dOpusTask, [correction]).outcome
                    try check(outcome != .exact("claude-opus-4-8"), "S6-L74: after \"\(fix3dOpusTask)\", \"\(correction)\" never binds claude-opus-4-8 (\(outcome))")
                }
                rows += 1
            }
        }
    }
    try check(rows == 11 * 12 * 4, "S6-L74: \(rows) glued rows")
    // Not family words: a found word only refuses, and these are no model (콘솔, 칫솔, 솔직, 솔루션, 테라바이트, 테라피,
    // 하루나). (A legacy spelling with no right boundary still counts, as in round 3c: "루나틱", "테라스 ".)
    for text in ["그게 아니라 콘솔로 출력해줘", "그게 아니라 콘솔을 열어줘", "그게 아니라 칫솔로 그려줘", "그게 아니라 솔직하게 써줘", "그게 아니라 솔루션으로 정리해줘",
                 "그게 아니라 테라바이트 단위로 보여줘", "그게 아니라 테라피를 설명해줘", "그게 아니라 하루나 이틀 걸려도 돼", "그게 아니라 sole owner로 바꿔줘"] {
        try check(D3MC.readCorrection(text, knownModelIDs: known) == .none, "S6-L74: \"\(text)\" holds no family word (\(D3MC.inspect(text, knownModelIDs: known).words.map(\.text)))")
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .original, check: check)
    }
}

// MARK: S3C-2, S3C-3, S3C-7 — "모델" / "model" and superlatives

private func runFix3dModelWords(check: (Bool, String) throws -> Void) throws {
    let known = try D3S3.knownModelIDs()
    // S3C-2: the model excluded by reference; refused, never the original's id.
    for text in ["그게 아니라 그 모델 말고 다른 걸로 해줘", "그게 아니라 그 모델은 쓰지 마", "Actually, don't use that model", "Actually, not that model, something else",
                 "그게 아니라 같은 모델로 다시 해줘", "그게 아니라 지금 모델 말고", "Actually, use the same model again"] {
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .refused, excluded: text.contains("말고") || text.contains("마") || text.contains("not") ? ["claude-opus-4-8"] : [], check: check)
    }
    // In a chain: the latest correction excludes the model the previous template chose; neither runs.
    let chain = try fix3dRow(fix3dOpusTask, ["그게 아니라 소네트로 해줘", "그게 아니라 그 모델 말고"], originalID: "claude-opus-4-8", expect: .refused,
                             excluded: ["family:sonnet", "claude-opus-4-8"], check: check)
    try check(chain.refusal != nil, "S6-L74 (S3C-2): the chain's latest '그 모델 말고' runs neither sonnet nor claude-opus-4-8 (\(chain))")
    // S3C-3: superlatives and another-model phrases outside the round-3c lists; refused asking which model.
    for text in ["그게 아니라 가장 큰 모델로 해줘", "그게 아니라 제일 큰 모델로 해줘", "그게 아니라 최고 성능 모델로 해줘", "그게 아니라 최고 성능의 모델로 해줘",
                 "그게 아니라 최상위 모델로 해줘", "그게 아니라 최고급 모델로 해줘", "그게 아니라 최신 모델로 해줘", "그게 아니라 가장 최신 모델로 해줘",
                 "그게 아니라 타 모델로 해줘", "Actually, use the biggest model", "Actually, use the largest model", "Actually, use the latest model",
                 "Actually, use the newest model", "Actually, use the most recent model", "Actually, use the most expensive model",
                 "Actually, use the top-tier model", "Actually, use a better model", "그게 아니라 모델 바꿔줘"] {
        let outcome = try fix3dRow(fix3dOpus47Task, [text], originalID: "claude-opus-4-7", expect: .refused, check: check)
        try check(outcome.refusal.map { $0.contains("어떤 모델") || $0.contains("which model") } == true, "S6-L74: \"\(text)\" asks which model (\(outcome))")
    }
    // The superlatives are routing words of routes too (S6-L67): the route is unavailable, asking which model.
    for text in ["가장 큰 모델로 설명해줘", "최신 모델로 설명해줘", "최고 성능의 모델로 설명해줘", "explain this with the latest model", "use the biggest model for this"] {
        fix3dTexts.append(text)
        let input = try D3S3.routeInput(text, [("claude", text)])
        let reading = D3BB.routeExactReading(input, route: 0), sentence = D3BB.routeUnresolvedMessage(input, route: 0)
        try check(reading == .unresolved && (sentence.contains("어떤 모델") || sentence.contains("which model")) && sentence.utf8.count <= 512,
                  "S6-L74: the route \"\(text)\" is unavailable asking which model (\(reading): \(sentence))")
    }
    // S3C-7: a request to change the model in any shape: refused, never the original's id.
    for text in ["그게 아니라 모델만 바꿔줘", "그게 아니라 모델 바꿔서 다시 해줘", "그게 아니라 모델을 다른 걸로 바꿔줘", "Actually, switch the model and redo it",
                 "그게 아니라 모델 좀 바꿔봐", "Actually, a different model please."] {
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .refused, check: check)
    }
    // "모델" alone: the sentence asks which model and says how to mark it as text; quoted, it is data.
    let data = D3MC.readCorrection("그게 아니라 User 모델을 바꿔줘", knownModelIDs: known)
    try check(data == .refused("고쳐 말한 문장의 '모델'은(는) 어떤 모델인지 정하지 않아서 아무것도 실행하지 않았어. 모델을 바꾸려면 쓸 모델을 '모델 이름으로 해줘'처럼 그 말만 보내 주고, 내용일 뿐이면 '모델'를 따옴표로 감싸 줘."),
              "S6-L74: the model-word sentence (\(data))")
    try check(D3MC.readCorrection("Actually, change the model to add an email field.", knownModelIDs: known) ==
              .refused("'model' in the correction does not say which model, so nothing was run. To change the model, send only the one to use, for example 'use <model id>'; if it is only text, put 'model' in quotes."),
              "S6-L74: the English model-word sentence")
    try fix3dRow(fix3dOpusTask, ["그게 아니라 User '모델'을 바꿔줘"], originalID: "claude-opus-4-8", expect: .original, check: check)
    // Outside quotes and code only, also beside a cue (a quoted model word names no model).
    for text in ["그게 아니라 '모델' 컬럼은 빼고 정리해줘", "Actually, drop the `model` field.", "Actually, don't rename \"models\" in the docs."] {
        try check(D3MC.readCorrection(text, knownModelIDs: known) == .none, "S6-L74: \"\(text)\": a quoted model word is data (\(D3MC.inspect(text, knownModelIDs: known)))")
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .original, check: check)
    }
    // Beside a word that names a model the sentence names that word, and a template still binds.
    try check(D3MC.readCorrection("그게 아니라 gpt-5.5 모델로 해줘", knownModelIDs: known) == .template(.id("gpt-5.5"), effort: nil) &&
              D3MC.readCorrection("그게 아니라 opus 모델로 해줘", knownModelIDs: known) == .template(.family("opus"), effort: nil),
              "S6-L66: a template with 모델 still binds")
    if case .refused(let sentence) = D3MC.readCorrection("Actually, use the claude-opus-4-7 model.", knownModelIDs: known) {
        try check(sentence.contains("'claude-opus-4-7'") && !sentence.contains("'model'"), "S6-L74: beside an id the sentence names the id (\(sentence))")
    } else { try check(false, "S6-L74: \"Actually, use the claude-opus-4-7 model.\" is refused") }
    // Not a word of its own: inside a longer word, a path or a file name.
    for text in ["그게 아니라 모델링 문서도 같이 정리해줘", "그게 아니라 데이터모델 필드도 추가해줘", "그게 아니라 모델명 필드는 빼지 말고", "Actually, remodel the README section.",
                 "Actually, also fix src/model/user.ts", "Actually, rename models.py too", "Actually, keep the modeling notes."] {
        try check(D3MC.readCorrection(text, knownModelIDs: known) == .none, "S6-L74: \"\(text)\" holds no model word (\(D3MC.inspect(text, knownModelIDs: known).words.map(\.text)))")
        try fix3dRow(fix3dOpusTask, [text], originalID: "claude-opus-4-8", expect: .original, check: check)
    }
    // Routes: "모델"/"model" are no routing word there (S6-L74: in a correction); the route still binds its id.
    for (text, model) in [("explain this using the claude-opus-4-8 model", "claude-opus-4-8"), ("model: claude-opus-4-8 explain this", "claude-opus-4-8")] {
        fix3dTexts.append(text)
        let reading = D3BB.routeExactReading(try D3S3.routeInput(text, [("claude", text)]), route: 0)
        try check(reading == .exact(model: model, effort: nil), "S6-L67: the route \"\(text)\" still binds \(model) (\(reading))")
    }
}

// MARK: S3C-5, S3C-8 — the added cues

private func runFix3dCues(check: (Bool, String) throws -> Void) throws {
    // The decision's additions and the implementer's, each found.
    for text in ["그건 안돼", "그건 안해", "안되면 다시 해", "그건 안됨", "그건 안 돼", "그건 못해", "그건 과해", "그건 과하다", "과도한 설정", "그건 불필요해", "그건 별로야", "비추",
                 // Fix round 3e (C3E-3; S6-L76, R3D-2): "하면은 돼" is a polite ending now, so the -면 row is "하면은 다시 해".
                 "느리면 바꿔", "오류 나면 바꿔", "있으면 써", "하면은 다시 해", "when it fails", "whenever it fails", "in case it fails", "otherwise use it",
                 "or else stop", "that is too much", "too expensive", "excessive", "a bad idea", "nope", "nah"] {
        fix3dTexts.append(text)
        try check(!D3MC.cues(text).isEmpty, "S6-L74: \"\(text)\" has a cue (\(D3MC.cues(text)))")
    }
    // Not cues: nouns that end in 면, 통과해, 편안해, 안 inside a word, 하면서.
    for text in ["화면 캡처해줘", "측면도 봐줘", "장면 설명해줘", "화면은 그대로 둬", "테스트 통과해야 해", "편안해 보이게", "미안해", "안내 문구 고쳐줘", "안전하게 해줘",
                 "이 안에 넣어줘", "하면서 정리해줘", "whence", "otherworldly", "whenua"] {
        fix3dTexts.append(text)
        try check(D3MC.cues(text).isEmpty, "S6-L74: \"\(text)\" has no cue (\(D3MC.cues(text)))")
    }
    // S3C-5 routes on the Claude surface: never the excluded id.
    for text in ["claude-opus-4-8로 돌리는 건 안돼", "claude-opus-4-8로 하는 건 안돼요", "claude-opus-4-8로 돌리는 건 절대 안돼", "claude-opus-4-8로 돌리는 건 과해",
                 "claude-opus-4-8로 돌리는 건 불필요해", "claude-opus-4-8로 돌리는 건 비추", "Using claude-opus-4-8 here is a bad idea",
                 // S3C-8: conditions.
                 "느리면 claude-opus-4-8로 돌려", "오류 나면 claude-opus-4-8로 돌려", "안되면 claude-opus-4-8로 돌려", "When it fails, use claude-opus-4-8",
                 "In case it fails, use claude-opus-4-8", "Otherwise, use claude-opus-4-8"] {
        fix3dTexts.append(text)
        let input = try D3S3.routeInput(text, [("claude", text)], language: text.first!.isASCII ? "en" : "ko")
        let reading = D3BB.routeExactReading(input, route: 0), sentence = D3BB.routeUnresolvedMessage(input, route: 0)
        try check(reading == .unresolved && sentence.contains("claude-opus-4-8") && sentence.utf8.count <= 512,
                  "S6-L74: the route \"\(text)\" has a cue: unavailable, never claude-opus-4-8 (\(reading): \(sentence))")
    }
    // Control: the same route without a cue binds.
    let plain = try D3S3.routeInput("claude-opus-4-8로 설명해줘", [("claude", "claude-opus-4-8로 설명해줘")])
    try check(D3BB.routeExactReading(plain, route: 0) == .exact(model: "claude-opus-4-8", effort: nil), "S6-L67: the control route binds")
    // S3C-5 effort-only corrections: the excluded effort never runs.
    for (original, correction) in [(fix3dOpusTask, "그게 아니라 리즈닝 max는 안돼"), (fix3dOpusTask, "Actually, max reasoning is too much"),
                                   (fix3dMaxTask, "그게 아니라 리즈닝 max는 과해"), (fix3dMaxTask, "그게 아니라 리즈닝 max는 불필요해"),
                                   (fix3dMaxTask, "그게 아니라 리즈닝 max는 안됨"), (fix3dOpusTask, "그게 아니라 느리면 리즈닝 high로 해줘")] {
        try fix3dRow(original, [correction], originalID: "claude-opus-4-8", expect: .refused,
                     excluded: correction.contains("high") ? [] : ["effort:max"], check: check)
    }
    // A cue alone, with no routing word and no effort talk, changes nothing.
    for correction in ["그게 아니라 테스트는 안돼", "그게 아니라 느리면 알려줘", "Actually, when you're done, add tests."] {
        try fix3dRow(fix3dMaxTask, [correction], originalID: "claude-opus-4-8", expect: .original, check: check)
    }
}

// MARK: S3C-4 — family-word routes

private func runFix3dFamilyRoutes(check: (Bool, String) throws -> Void) throws {
    // A family-word route with a cue: unavailable, naming the family word; the legacy route reading would have
    // bound the family or the effort the owner excluded.
    for text in ["opus로 실행하지 마", "opus로 실행 금지", "Don't run this on opus", "Do not run it on opus.", "please do not run it on opus",
                 "sonnet으로 리즈닝 max로 돌리지 말고 설명해줘", "Don't run this on opus at max reasoning", "소네트로 설명해줘, 리즈닝 max는 안돼",
                 "클로드 말고 opus로 실행해", "opus 말고 설명해줘", "느리면 opus로 돌려", "When it fails, run it on sonnet"] {
        fix3dTexts.append(text)
        let input = try D3S3.routeInput(text, [("claude", text)], language: text.first!.isASCII ? "en" : "ko")
        let reading = D3BB.routeExactReading(input, route: 0), sentence = D3BB.routeUnresolvedMessage(input, route: 0)
        let words = D3MC.inspect(text, knownModelIDs: try D3S3.knownModelIDs(), route: true).words
        try check(reading == .unresolved && words.contains { $0.kind == .family && sentence.contains($0.text) } && sentence.utf8.count <= 512,
                  "S6-L74 (S3C-4): the family-word route \"\(text)\" has a cue: unavailable (\(reading): \(sentence))")
    }
    // Without a cue it keeps S6-L26 (the route's own v1 words).
    for text in ["opus로 설명해줘", "claude opus로 설명해줘", "opus max로 설명해줘", "use sonnet to explain this", "테라로 설명해줘", "솔 모델로 설명해줘"] {
        fix3dTexts.append(text)
        let reading = D3BB.routeExactReading(try D3S3.routeInput(text, [("claude", text)], language: text.first!.isASCII ? "en" : "ko"), route: 0)
        try check(reading == .none, "S6-L26: the family-word route \"\(text)\" keeps its own reading (\(reading))")
    }
    // A family word only the glued spellings find is one the legacy route reading would not read: the route is
    // unavailable, never run as if the word were not there (a found word never reads positively). Found by the I-4
    // grid: "claude 4.6 솔로 돌려" was unavailable at d35a2237 and must not become runnable.
    let known = try D3S3.knownModelIDs()
    for text in ["claude 4.6 솔로 돌려", "claude 4.6 테라한테 시켜", "gpt 5 솔한테 시켜", "솔한테 시켜서 설명해줘", "그냥오퍼스로 설명해줘", "테라모델로 설명해줘",
                 "opus로 하고 솔한테도 시켜"] {
        fix3dTexts.append(text)
        let input = try D3S3.routeInput(text, [("claude", text)])
        let reading = D3BB.routeExactReading(input, route: 0), sentence = D3BB.routeUnresolvedMessage(input, route: 0)
        try check(reading == .unresolved && !sentence.isEmpty && sentence.utf8.count <= 512,
                  "S6-L74: the route \"\(text)\" names a family the legacy reading cannot read: unavailable (\(reading): \(sentence))")
    }
    // Property over the glued grid as route instructions: a route with a glued family word is never run.
    var routes = 0
    for (spelling, _) in fix3dSpellings {
        for follower in ["로 설명해줘", "한테 시켜", "에게 맡겨", "모델로 설명해줘", "으로 실행해"] {
            for prefix in ["", "그냥", "claude 4.6 "] {
                let text = prefix + spelling + follower
                guard D3MC.inspect(text, knownModelIDs: known, route: true).words.contains(where: \.glued) else { continue }
                let reading = D3BB.routeExactReading(try D3S3.routeInput(text, [("claude", text)]), route: 0)
                try check(reading == .unresolved, "S6-L74: the route \"\(text)\" holds a glued family word: unavailable (\(reading))")
                routes += 1
            }
        }
    }
    try check(routes > 50, "S6-L74: \(routes) glued route rows")
}

// MARK: S3C-6, R3C-2 — effort words

private func runFix3dEffort(check: (Bool, String) throws -> Void) throws {
    let known = try D3S3.knownModelIDs()
    // Fix round 3e (C3E-2; S6-L75, S6-L76's gate): every effort word counts again, as at d35a2237, so these
    // corrections, each with an effort-lexicon or reasoning word and a cue, are refused as d35a2237 refused them
    // (round 3d bound the original for them: a move toward running against the installed build). Nothing runs.
    for correction in ["그게 아니라 중간에 멈추지 말고 끝까지 해줘", "그게 아니라 최소한 테스트는 빼지 말고 해줘", "그게 아니라 최대한 짧게, 설명은 빼고",
                       "그게 아니라 타입 추론 쓰지 말고 타입을 명시해줘", "그게 아니라 높은 확률로 실패하지 않게 해줘", "Actually, don't change the high-level structure",
                       "Actually, use the max function, not a loop", "Actually, keep latency low and don't add logging",
                       "아니, 최대한 자세히 해줘. 요약하지 말고", "그게 아니라 최대한 짧게 써줘, 표는 빼고", "Actually, I was thinking we should drop the intro",
                       "Actually, keep it high-level, no code", "Actually, don't show the low priority items", "그게 아니라 중간 부분은 빼줘",
                       "그게 아니라 볼륨 좀 낮춰줘, 너무 크지 않게", "그게 아니라 해상도 높은 걸로, 압축하지 말고", "Actually, translate \"high quality\" without the footnote"] {
        try check({ if case .refused = D3MC.readCorrection(correction, knownModelIDs: known) { return true }; return false }(),
                  "S6-L76: \"\(correction)\" has an effort word and a cue: refused (\(D3MC.inspect(correction, knownModelIDs: known)))")
        try fix3dRow(fix3dOpusTask, [correction], originalID: "claude-opus-4-8", expect: .refused, check: check)
    }
    // The same texts as routes: unavailable, as at d35a2237 (C3E-2).
    for text in ["Explain this at a high level, don't include code", "최대한 짧게 요약해줘, 표는 빼고", "중간 결과는 빼고 설명해줘"] {
        fix3dTexts.append(text)
        let reading = D3BB.routeExactReading(try D3S3.routeInput(text, [("claude", text)], language: text.first!.isASCII ? "en" : "ko"), route: 0)
        try check(reading == .unresolved, "S6-L76: the route \"\(text)\" has an effort word and a cue: unavailable (\(reading))")
    }
    // Effort talk where the legacy reading finds an effort (a reasoning word beside it): refused, after any task.
    for (original, correction) in [(fix3dOpusTask, "그게 아니라 리즈닝 max는 빼줘"), (fix3dOpusTask, "그게 아니라 최대 리즈닝은 필요 없어"),
                                   (fix3dOpusTask, "Actually, max reasoning is overkill"), (fix3dMaxTask, "그게 아니라 리즈닝 max 말고 high로 해줘")] {
        try fix3dRow(original, [correction], originalID: "claude-opus-4-8", expect: .refused, excluded: ["effort:max"], check: check)
    }
    // A bare effort value that names the effort an older segment gives (the original's max; an older template's E):
    // the owner excludes the effort that would run, so the correction is refused and max never runs.
    for correction in ["그게 아니라 max 말고 해줘", "Actually, not max, use high.", "Actually, no need for max.", "그게 아니라 max 말고 high로 해줘",
                       "그게 아니라 최대로 하지 마", "그게 아니라 리즈닝 말고 그냥 해줘", "Actually, no reasoning, just answer."] {
        try fix3dRow(fix3dMaxTask, [correction], originalID: "claude-opus-4-8", expect: .refused, excluded: ["effort:max"], check: check)
    }
    try fix3dRow(fix3dOpusTask, ["그게 아니라 gpt-5.5 max로 해줘", "Actually, not max"], originalID: "claude-opus-4-8", expect: .refused,
                 excluded: ["effort:max"], check: check)
    // Fix round 3e (C3E-2): a value the older segments do not give, 최대한 and a hyphenated compound count too: with a
    // cue they are refused (round 3d read them as no effort talk; d35a2237 refused them).
    for correction in ["Actually, not high", "그게 아니라 최대한 짧게, 표는 빼고", "Actually, keep the max-width, drop the border"] {
        try fix3dRow(fix3dMaxTask, [correction], originalID: "claude-opus-4-8", expect: .refused, check: check)
    }
    // Fix round 3e (C3E-2; S6-L75): "Actually, not max" after an effort-free task excludes the effort the task would
    // run at (Opus 4.8's native ceiling, max): refused (round 3d's "decided limit" bound the id with no effort).
    let bare = try fix3dCorrection(fix3dOpusTask, ["Actually, not max"])
    try check(bare.outcome.refusal != nil, "S6-L75: \"Actually, not max\" after an effort-free task is refused (\(bare))")
    // The sentences still name the effort words and the cue.
    try check(D3MC.readCorrection("그게 아니라 리즈닝 max는 안돼", knownModelIDs: known) ==
              .refused("고쳐 말한 문장에 '리즈닝', 'max'과(와) '안돼'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 리즈닝을 바꾸려면 '그게 아니라 리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra)."),
              "S6-L68: the effort sentence (\(D3MC.readCorrection("그게 아니라 리즈닝 max는 안돼", knownModelIDs: known)))")
}

// MARK: S6-L70 — the App's provider choice with the added cues

private func runFix3dAppProvider(check: (Bool, String) throws -> Void) throws {
    // Each chose a provider at 146652e0; an added cue in the provider's clause leaves the choice to the tile.
    for text in ["클로드한테 시키는 건 안돼, 이거 요약해", "느리면 클로드한테 시켜", "ask claude to review it when it's done", "코덱스한테 시키면 과해"] {
        fix3dTexts.append(text)
        let explained = ProviderRequest.directedExplained(text)
        try check(explained.former != nil && explained.provider == nil && explained.cue != nil, "S6-L74 (S6-L70): \"\(text)\" has an added cue in the clause (\(explained))")
    }
    // A cue in another clause does not reach the provider's.
    for (text, provider) in [("When it's done, ask claude to review it", "claude"), ("화면 캡처는 클로드한테 시켜", "claude"), ("테스트 통과하면 됐고, 코덱스한테 시켜", "codex")] {
        fix3dTexts.append(text)
        try check(ProviderRequest.directed(text) == provider, "S6-L70: \"\(text)\" chooses \(provider) (\(ProviderRequest.directedExplained(text)))")
    }
    // S6-L70 on every text of this fixture: the 146652e0 result, or nil where the provider's clause has a cue.
    var same = 0, cued = 0
    for text in Set(fix3dTexts) {
        let explained = ProviderRequest.directedExplained(text)
        if explained.provider == explained.former { same += 1 }
        else if explained.provider == nil, explained.cue != nil { cued += 1 }
        else { try check(false, "S6-L70: \"\(text)\" returns the 146652e0 result unless its clause has a cue (\(explained))") }
        try check(explained.mapped, "S6-L70: \"\(text)\" maps its clause")
    }
    print("S6-L70 App provider (fix round 3d texts): \(Set(fix3dTexts).count) texts, \(same) equal to the 146652e0 matching, \(cued) nil where the provider's clause has a cue")
}
