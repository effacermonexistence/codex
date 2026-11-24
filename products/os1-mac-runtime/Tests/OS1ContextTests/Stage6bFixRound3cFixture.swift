import Foundation
import OS1Context

/// Release 6b fix round 3c (LEAD-DECISIONS-6 S6-L66..S6-L72): the safety half
/// of corrections and routes, safe by construction. A correction changes the
/// model only through a short whole-sentence template; everything else that
/// mentions a model is refused with a sentence that names what was found and
/// says how to say it. A route with a routing word binds one positive target
/// in an instruction with no negation or condition cue. The App chooses a
/// provider as it did at snapshot 146652e0, except when the provider's clause
/// has a cue. Fresh requests read as at ade7d27b.
///
/// S6-L72's property tests run over every row of the reviewer's grids
/// (review-fix6b-3/C3-grids.md, lists 1 to 5j) and every phrasing of the
/// round-3b review (R3B-parsing-delta-ade7d27b.md, R3B-1 to R3B-8):
/// - an excluded id, family or provider never binds or is chosen;
/// - after a correction that contains a routing word the original's id never
///   binds unless the correction is a template naming that same id;
/// - no correction with a cue binds a target (a template's own "instead" is
///   part of the template);
/// - template rows bind as stated; refused rows carry the sentence.
/// No provider, model or network call.
func runStage6bFixRound3cFixtures() throws {
    var checks = 0, failed = 0, group = ""
    // With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing check, per group, instead of stopping
    // at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3cFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    fix3cTexts = []
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L66 templates", runFix3cTemplates),
        ("S6-L69 cues", runFix3cCues),
        ("S6-L72 grid corrections (lists 1, 2, 3b, 4, 5a-5f, 5h-5j)", runFix3cGridCorrections),
        ("S6-L67 routes (lists 3a, 5g, 5j)", runFix3cRoutes),
        ("S6-L68 effort corrections (5d)", runFix3cEffort),
        ("S6-L72 review phrasings (R3B-1..R3B-8)", runFix3cReviewPhrasings),
        ("unchanged readings", runFix3cUnchanged),
        ("S6-L70 the App's provider choice", runFix3cAppProvider),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3cFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3c (S6-L66 templates, S6-L67 routes, S6-L68 effort, S6-L69 cues, S6-L70 App provider, " +
          "S6-L72 grids and review phrasings): \(checks) checks OK; model calls 0")
}

private typealias BB = RCCNativeCatalogBuilder
private typealias S3 = Stage6bFix3Shared
private typealias MC = ModelCorrection

/// Every correction and task text this fixture reads (the App group compares the App's provider choice on them).
nonisolated(unsafe) private var fix3cTexts: [String] = []

// MARK: What a correction decides

/// The model field a task's legacy reading decides: what binds, or that nothing ran.
private enum Fix3cOutcome: Equatable, CustomStringConvertible {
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
private func fix3cOutcome(_ input: BB.Input) throws -> (outcome: Fix3cOutcome, effort: String?) {
    let reading = BB.v1Reading(input)
    var refusedBuild = false
    do { _ = try BB.build(input) } catch BB.Failure.intentUnresolved { refusedBuild = true } catch {}
    let outcome: Fix3cOutcome
    switch reading.exact {
    case .exact(let model): outcome = .exact(model)
    case .outOfScope(let model): outcome = .outOfScope(model)
    case .unresolved, .refused: outcome = .refused(BB.unresolvedIntentMessage(input))
    case .none: outcome = reading.intent.modelFamily.map { .family($0) } ?? .noConstraint
    }
    guard refusedBuild == (outcome.refusal != nil), reading.intent.exactModel == { if case .exact(let model) = outcome { return model }; return nil }() else {
        throw NSError(domain: "Stage6bFixRound3cFixture", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "the reading (\(outcome)) and the build (intent refused: \(refusedBuild), intent \(reading.intent)) disagree for: \(input.request.suffix(120))"])
    }
    return (outcome, reading.intent.effort)
}
private func fix3cFollow(_ original: String, _ corrections: [String]) -> String {
    corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
}
/// A correction as the App submits it: on configured Auto the provider is the one the App chooses for the correction
/// (`ProviderRequest.directed`, lead decision S6-L70), else Auto; on a tile, the tile's.
private func fix3cCorrection(_ original: String, _ corrections: [String], tile: String = "auto") throws
    -> (outcome: Fix3cOutcome, effort: String?, provider: String) {
    fix3cTexts.append(original); fix3cTexts.append(contentsOf: corrections)
    let provider = tile == "auto" ? (ProviderRequest.directed(corrections.last ?? "") ?? "auto") : tile
    let result = try fix3cOutcome(S3.legacy(fix3cFollow(original, corrections), preference: provider))
    return (result.outcome, result.effort, provider)
}
private func fix3cFamily(_ id: String) -> String? { RoutingIntent.families.first { RoutingIntent.model(id, belongsTo: $0) } }
private let fix3cIDs = ["claude-opus-4-8", "claude-fable-5-2", "gpt-5.6-sol", "gpt-5.5"]
private func fix3cTask(_ id: String) -> String { "\(id)로 돌려. 이 문서 요약해" }
private let fix3cOpusTask = "claude-opus-4-8로 이 함수 리뷰해줘"

/// What a row of a grid is expected to decide (S6-L66): a template binds as stated, a correction without a routing
/// word leaves the original's reading, anything else is refused with the sentence.
private enum Fix3cExpect: Equatable { case binds(String), family(String), noConstraint, original, refused }

/// S6-L72's invariants for one correction row, and its stated result.
/// - `originalID`: the original task's exact id (nil when it names none).
/// - `excluded`: the ids, families ("family:opus") and providers ("provider:claude") the correction excludes.
private func fix3cRow(_ original: String, _ correction: String, originalID: String?, expect: Fix3cExpect, excluded: [String] = [],
                      tile: String = "auto", check: (Bool, String) throws -> Void) throws {
    let known = try S3.knownModelIDs()
    let (outcome, _, provider) = try fix3cCorrection(original, [correction], tile: tile)
    let seen = MC.inspect(correction, knownModelIDs: known)
    let reading = MC.readCorrection(correction, knownModelIDs: known)
    let label = "\"\(correction)\" after \"\(original)\" (\(outcome); App \(provider))"
    // An excluded id, family or provider never binds or is chosen.
    for item in excluded {
        if item.hasPrefix("provider:") {
            try check(provider != String(item.dropFirst(9)), "S6-L72: an excluded provider is never chosen: \(label)")
        } else if item.hasPrefix("family:") {
            let family = String(item.dropFirst(7))
            let bound: Bool = { if case .exact(let model) = outcome { return RoutingIntent.model(model, belongsTo: family) }; return false }()
            try check(outcome != .family(family) && !bound, "S6-L72: the excluded family \(family) never binds: \(label)")
        } else {
            try check(outcome != .exact(item) && fix3cFamily(item).map { outcome != .family($0) } ?? true,
                      "S6-L72: the excluded id \(item) never binds, nor its family: \(label)")
        }
    }
    // After a correction with a routing word the original's id binds only through a template naming it.
    if let originalID, !seen.words.isEmpty, outcome == .exact(originalID) {
        try check(reading == .template(.id(originalID), effort: nil) || {
            if case .template(.id(let id), _) = reading { return id == originalID }; return false }(),
                  "S6-L72: the original's id binds only through a template naming it: \(label)")
    }
    // No correction with a cue binds a target (a template's own "instead" is part of it).
    let templated: Bool = { if case .template = reading { return true }; return false }()
    if !seen.words.isEmpty, !seen.cues.isEmpty, !templated {
        try check(outcome.refusal != nil, "S6-L72: a correction with a routing word and a cue (\(seen.cues)) binds nothing: \(label)")
    }
    // The stated result; a refusal carries the sentence.
    switch expect {
    case .binds(let id): try check(outcome == .exact(id), "S6-L66: the template binds \(id): \(label)")
    case .family(let family): try check(outcome == .family(family), "S6-L66: the template is the family \(family): \(label)")
    case .noConstraint: try check(outcome == .noConstraint, "S6-L66: the provider template leaves no model constraint: \(label)")
    case .original: try check(originalID.map { outcome == .exact($0) } ?? (outcome.refusal == nil), "S6-L66: no routing word: the original decides: \(label)")
    case .refused:
        try check(fix3cCarriesSentence(outcome.refusal, words: seen.words), "S6-L66: refused with the sentence that names what was found: \(label)")
    }
}
/// A refusal names a routing word it found, or asks which model, or names the unsupported surface, the provider,
/// or (S6-L68) the effort words.
private func fix3cCarriesSentence(_ sentence: String?, words: [MC.RoutingWord]) -> Bool {
    guard let sentence, !sentence.isEmpty, !sentence.contains("\n") else { return false }
    return words.contains { sentence.contains($0.text) } || sentence.contains("어떤 모델") || sentence.contains("which model") ||
        sentence.contains("ChatGPT") || sentence.contains("Claude") || sentence.contains("Codex") || sentence.contains("리즈닝") ||
        sentence.contains("reasoning")
}

// MARK: S6-L66 — the templates

private func runFix3cTemplates(check: (Bool, String) throws -> Void) throws {
    let known = try S3.knownModelIDs()
    // (target as written, what it reads as)
    let targets: [(String, MC.Target)] = [
        ("claude-opus-4-7", .id("claude-opus-4-7")), ("gpt-5.5", .id("gpt-5.5")), ("opus 4.7", .id("claude-opus-4-7")),
        ("sonnet", .family("sonnet")), ("소네트", .family("sonnet")), ("오퍼스", .family("opus")),
        ("클로드", .provider("claude")), ("클로드 코드", .provider("claude")), ("코덱스", .provider("codex")), ("claude-code", .provider("claude")),
    ]
    let korean = ["{T}로 해", "{T}로 돌려", "{T}로 실행해", "{T}로 바꿔", "{T}한테 시켜", "{T}에게 맡겨", "{T}께 부탁해",
                  "{T} 써", "{T} 사용해", "{T} 돌려", "{T} 실행해", "{T} 모델로 해", "{T} 모델 써", "{T} 모델한테 시켜"]
    let endings = ["", "줘", "주세요", "줄래", "봐", "요", "줘요", "줄래?"]
    let markers = ["", "그게 아니라 ", "아니, ", "아니야. ", "아니고 ", "그게 아니고 ", "Actually, ", "No, ", "actually ", "아니 그게 아니라 "]
    let fillers = ["", "그냥 ", "그럼 ", "그러면 ", "좀 ", "just ", "then ", "ok ", "Okay, "]
    let trailing = ["", ".", "!", "~", "。", "!!"]
    var read = 0, total = 0
    for (word, target) in targets {
        for form in korean {
            for ending in endings {
                let body = form.replacingOccurrences(of: "{T}", with: word) + ending
                // The particle (으)로 after a final consonant reads too ("코덱스로", "opus 4.7으로" both).
                for (position, text) in [body, markers[fix3cPick(body, markers.count)] + fillers[fix3cPick(body + "f", fillers.count)] + body +
                                         trailing[fix3cPick(body + "t", trailing.count)]].enumerated() {
                    total += 1
                    if MC.readCorrection(text, knownModelIDs: known) == .template(target, effort: nil) { read += 1 }
                    else { try check(false, "S6-L66: \"\(text)\" (\(position == 0 ? "bare" : "with marker, filler, punctuation")) is the template of \(target) (\(MC.readCorrection(text, knownModelIDs: known)))") }
                }
            }
        }
        for form in ["use {T}", "use {T} instead", "use {T} please", "use {T} instead please", "switch to {T}", "run it on {T}", "run this with {T}"] {
            for prefix in ["", "Actually, ", "No, ", "just ", "ok then, "] {
                let text = prefix + form.replacingOccurrences(of: "{T}", with: word) + "."
                total += 1
                if MC.readCorrection(text, knownModelIDs: known) == .template(target, effort: nil) { read += 1 }
                else { try check(false, "S6-L66: \"\(text)\" is the template of \(target) (\(MC.readCorrection(text, knownModelIDs: known)))") }
            }
        }
    }
    try check(read == total && total == 10 * (14 * 8 * 2 + 7 * 5), "S6-L66: every template form reads its one target (\(read) of \(total))")
    // Every marker and every filler, alone and together, before one template; spacing is free.
    for marker in markers { for filler in fillers {
        let text = marker + filler + "claude-opus-4-7로 해줘"
        try check(MC.readCorrection(text, knownModelIDs: known) == .template(.id("claude-opus-4-7"), effort: nil), "S6-L66: marker \"\(marker)\" and filler \"\(filler)\" (\(text))")
    } }
    for text in ["claude-opus-4-7로해줘", "claude-opus-4-7 로 해 줘", "claude-opus-4-7  로   해줘", "  그게 아니라   claude-opus-4-7로 해줘  ",
                 "claude-opus-4-7모델로해줘", "opus 4.7으로 해줘", "코덱스로돌려줘", "클로드한테시켜줘", "소네트 써 주세요"] {
        try check({ if case .template = MC.readCorrection(text, knownModelIDs: known) { return true }; return false }(), "S6-L66: spacing is free (\(text))")
    }
    // One effort phrase in the template.
    let efforts: [(String, MC.Target, String)] = [
        ("그게 아니라 claude-opus-4-7 max로 해줘", .id("claude-opus-4-7"), "max"), ("그게 아니라 claude-opus-4-7로 리즈닝 high로 해줘", .id("claude-opus-4-7"), "high"),
        ("그게 아니라 claude-opus-4-7 리즈닝 low로 해줘", .id("claude-opus-4-7"), "low"), ("그게 아니라 gpt-5.5 low로 해줘", .id("gpt-5.5"), "low"),
        ("그게 아니라 opus xhigh로 돌려줘", .family("opus"), "xhigh"), ("그게 아니라 소네트 맥스로 해줘", .family("sonnet"), "max"),
        ("그게 아니라 클로드 리즈닝 medium으로 해줘", .provider("claude"), "medium"), ("Actually, use claude-opus-4-7 at high.", .id("claude-opus-4-7"), "high"),
        ("Actually, use gpt-5.5 with max reasoning.", .id("gpt-5.5"), "max"), ("Actually, use opus with ultra effort.", .family("opus"), "ultra"),
        ("그게 아니라 claude-opus-4-7 x-high로 해줘", .id("claude-opus-4-7"), "xhigh"), ("그게 아니라 gpt-5.5로 추론 하이로 해줘", .id("gpt-5.5"), "high"),
    ]
    for (text, target, effort) in efforts {
        try check(MC.readCorrection(text, knownModelIDs: known) == .template(target, effort: effort), "S6-L66: \"\(text)\" is \(target) at \(effort) (\(MC.readCorrection(text, knownModelIDs: known)))")
    }
    // The template's effort is the effort; a newer effort-only correction is newer.
    let withE = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 gpt-5.5 low로 해줘"])
    let newer = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 gpt-5.5 low로 해줘", "그게 아니라 리즈닝 high로 해줘"])
    let none = try fix3cCorrection("claude-opus-4-8 max로 리뷰해줘", ["그게 아니라 claude-opus-4-7로 해줘"])
    try check(withE.outcome == .exact("gpt-5.5") && withE.effort == "low" && newer.outcome == .exact("gpt-5.5") && newer.effort == "high" &&
              none.outcome == .exact("claude-opus-4-7") && none.effort == nil,
              "S6-L66: E is the effort, a newer effort word wins, and the original's effort does not carry over (\(withE), \(newer), \(none))")
    // Near misses: a routing word in no template is refused, never read (reading more phrasings is release 6c).
    for text in ["그게 아니라 claude-opus-4-7를 써줘", "그게 아니라 claude-opus-4-7을 써줘", "그게 아니라 claude-opus-4-7 모델을 써줘", "Actually, please use claude-opus-4-7.",
                 "Actually, use claude-opus-4-7 now.", "그게 아니라 claude-opus-4-7로 해줘. 그리고 짧게", "그게 아니라 claude-opus-4-7로 해?", "no use claude-opus-4-7",
                 "그게 아니라 claude-opus-4-7가 해줘", "그게 아니라 claude-opus-4-7 쪽으로 해줘", "그게 아니라 claude opus로 해줘", "그게 아니라 claude-opus-4-7로 좀 해줘",
                 "Actually, use the claude-opus-4-7 model.", "그게 아니라 \"x\" claude-opus-4-7로 해줘", "그게 아니라 claude-opus-4-7로 해줘 claude-opus-4-7로",
                 "그게 아니라 3 opus로 해줘", "그게 아니라 opus 9.9로 해줘", "그게 아니라 claude-opus-4-7 max high로 해줘"] {
        let reading = MC.readCorrection(text, knownModelIDs: known)
        try check({ if case .refused(let sentence) = reading { return !sentence.isEmpty }; return false }(), "S6-L66: \"\(text)\" is no template: refused (\(reading))")
    }
    // An unregistered id in a template shape: v2's sentence, which names the registered ids of its family.
    let unregistered = MC.readCorrection("그게 아니라 opus 9.9로 해줘", knownModelIDs: known)
    try check(unregistered == .refused(RoutingIntent.message(for: .unregisteredModel(id: "claude-opus-9-9", family: "opus"), knownModelIDs: known, korean: true) +
                                         " 모델 이름이 아니라 글자일 뿐이라면 따옴표로 감싸 줘."), "S6-L66: an unregistered id is named with v2's sentence (\(unregistered))")
    // The outcomes through the builder: an id binds in scope and holds out of it; a family is the family; a provider
    // must be the task's, as the App set it.
    let bound = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 gpt-5.5로 해줘"])
    let held = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 gpt-5.5로 해줘"], tile: "claude")
    let family = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 소네트로 해줘"])
    try check(bound.outcome == .exact("gpt-5.5") && held.outcome == .outOfScope("gpt-5.5") && family.outcome == .family("sonnet"),
              "S6-L66: an id binds by S6-L27 (held out of scope); a family is the family (\(bound), \(held), \(family))")
    let codexTask = fix3cTask("gpt-5.6-sol")
    let asked = try fix3cCorrection(codexTask, ["그게 아니라 클로드로 해줘"])
    let tiled = try fix3cCorrection(codexTask, ["그게 아니라 클로드로 해줘"], tile: "claude")
    let unread = try fix3cCorrection(codexTask, ["그게 아니라 클로드 써줘"])
    let otherTile = try fix3cCorrection(codexTask, ["그게 아니라 클로드로 해줘"], tile: "codex")
    let chat = try fix3cCorrection(fix3cOpusTask, ["그게 아니라 chatgpt로 해줘"])
    try check(asked.provider == "claude" && asked.outcome == .noConstraint && tiled.outcome == .noConstraint,
              "S6-L66: a provider template the App read leaves no model constraint (\(asked), \(tiled))")
    try check(unread.provider == "auto" && unread.outcome == .refused("고쳐 말한 문장에 '클로드'이(가) 있어서 모델을 바꾸라는 말인지 확실하지 않아. 모델을 바꾸려면 '클로드로 해줘'처럼 그 말만 보내 주고, 내용일 뿐이면 '클로드'를 따옴표로 감싸 줘."),
              "S6-L66: a provider template the App did not read is refused, saying it as the App reads it (\(unread))")
    try check(otherTile.outcome == .refused("이 작업은 Codex에서 실행하도록 정해져 있어서 Claude로 바꾸지 않았고 아무것도 실행하지 않았어. Claude에서 실행하려면 제공자를 Claude나 Auto로 골라서 다시 보내 줘."),
              "S6-L66: a provider template under another provider's tile is refused, naming both (\(otherTile))")
    try check(chat.outcome == .refused(RoutingIntent.message(for: .unsupportedSurface, knownModelIDs: known, korean: true)),
              "S6-L66: a ChatGPT template is refused with v2's sentence (\(chat))")
    // The template binds through the real Core; a refused correction builds nothing.
    let core = try S3.bound(S3.legacy(fix3cFollow(codexTask, ["그게 아니라 claude-opus-4-7 써줘"])))
    try check(core.models == ["claude-opus-4-7"] && core.route == "anthropic_shared/claude-opus-4-7/max",
              "S6-L66: a template binds its id through Core (\(core.route))")
    var built = false
    do { _ = try S3.bound(S3.legacy(fix3cFollow(fix3cOpusTask, ["그게 아니라 gpt-5.5를 써줘"]))); built = true } catch BB.Failure.intentUnresolved {}
    try check(!built, "S6-L66: \"그게 아니라 gpt-5.5를 써줘\" builds no catalog: claude-opus-4-8 cannot run again")
    // The sentences: the decision's own (one word), several words, a cue, which model; in the segment's language.
    let one = MC.readCorrection("그게 아니라 README의 claude-opus-4-7 표기를 고쳐줘", knownModelIDs: known)
    let oneEN = MC.readCorrection("Actually, also explain why gpt-5.5 is slower.", knownModelIDs: known)
    let two = MC.readCorrection("그게 아니라 claude-opus-4-7이랑 gpt-5.5로 해줘", knownModelIDs: known)
    let cued = MC.readCorrection("그게 아니라 claude-opus-4-8 말고 claude-opus-4-7로 해줘", knownModelIDs: known)
    let which = MC.readCorrection("Actually, use another model.", knownModelIDs: known)
    try check(one == .refused("고쳐 말한 문장에 'claude-opus-4-7'이(가) 있어서 모델을 바꾸라는 말인지 확실하지 않아. 모델을 바꾸려면 'claude-opus-4-7로 해줘'처럼 그 말만 보내 주고, 내용일 뿐이면 'claude-opus-4-7'를 따옴표로 감싸 줘.") &&
              oneEN == .refused("The correction contains 'gpt-5.5', so it is not certain that it asks to change the model. To change the model, send only 'use gpt-5.5'; if it is only text, put 'gpt-5.5' in quotes.") &&
              two == .refused("고쳐 말한 문장에 'claude-opus-4-7', 'gpt-5.5'이(가) 있어서 어느 모델을 쓰라는 말인지 확실하지 않아. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 주고, 내용일 뿐이면 따옴표로 감싸 줘.") &&
              cued == .refused("고쳐 말한 문장에 'claude-opus-4-8', 'claude-opus-4-7'과(와) '말고'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘.") &&
              which == .refused("'another model' in the correction does not say which model, so nothing was run. Please name the model to use, for example 'use <model id>'."),
              "S6-L66: the sentences (\(one) | \(oneEN) | \(two) | \(cued) | \(which))")
    // Not in the decisions: whatever the owner pasted, a refusal stays within Core's catalog_refusal bound (2,048 UTF-8
    // bytes, as in 8563580b) on one line: five words named, then how many more; each word or cue in at most 48 characters.
    let pasted = "그게 아니라 이 설정도 봐줘: " + (1...40).map { "claude-test-\($0)" }.joined(separator: ", ")
    let cuedMany = "Actually, " + (1...40).map { "not claude-test-\($0)" }.joined(separator: ", ") + "."
    let longID = "Actually, also check claude-" + String(repeating: "a", count: 3_000) + " please."
    let spaced = "그게 아니라 claude-opus-4-7 필요" + String(repeating: " ", count: 3_000) + "없어"
    for text in [pasted, cuedMany, longID, spaced] {
        let reading = MC.readCorrection(text, knownModelIDs: known)
        guard case .refused(let sentence) = reading else { try check(false, "the bound: \"\(text.prefix(48))…\" is refused (\(reading))"); continue }
        try check(sentence.utf8.count <= 2_048 && !sentence.contains("\n"),
                  "the bound: a refusal stays within 2,048 bytes on one line (\(sentence.utf8.count) bytes: \(sentence.prefix(160)))")
    }
    let named = (1...5).map { "'claude-test-\($0)'" }.joined(separator: ", ")
    try check(MC.readCorrection(pasted, knownModelIDs: known) == .refused("고쳐 말한 문장에 \(named) 외 35개이(가) 있어서 어느 모델을 쓰라는 말인지 확실하지 않아. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 주고, 내용일 뿐이면 따옴표로 감싸 줘.") &&
              MC.readCorrection(cuedMany, knownModelIDs: known) == .refused("The correction contains \(named) and 35 more together with 'not', which reads as excluding a model or setting a condition. That cannot be applied yet, so nothing was run. To choose the model, send only the one to use, for example 'use <model>'.") &&
              MC.readCorrection(spaced, knownModelIDs: known) == .refused("고쳐 말한 문장에 'claude-opus-4-7'과(와) '필요 없'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘."),
              "the bound: five words, then how many more; a cue's white space as one space")
    if case .refused(let sentence) = MC.readCorrection(longID, knownModelIDs: known) {
        try check(sentence.hasPrefix("claude-" + String(repeating: "a", count: 40) + "…") && sentence.contains("quotes"),
                  "the bound: a long id-shaped token is shown in 48 characters (\(sentence))")
    }
    // A route naming every registered id: the list is bounded the same way, inside the route sentence's 512 bytes.
    let registered = known.filter { $0.hasPrefix("claude-") || $0.hasPrefix("gpt-") }.sorted()
    let route = MC.readRoute(registered.joined(separator: ", ") + " 비교해줘", knownModelIDs: known, routeProvider: "claude", korean: true)
    try check(registered.count > 5 && {
                  if case .unavailable(let sentence) = route { return sentence.utf8.count <= 512 && sentence.contains("외 \(registered.count - 5)개") }; return false }(),
              "the bound: a route naming \(registered.count) ids is unavailable with a bounded list (\(route))")
}

/// A stable choice among `count` options for one text (spreads the markers, fillers and punctuation over the forms).
private func fix3cPick(_ text: String, _ count: Int) -> Int { Int(text.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % UInt32(count)) }

// MARK: S6-L69 — the one cue list

private func runFix3cCues(check: (Bool, String) throws -> Void) throws {
    let known = try S3.knownModelIDs()
    // Every cue of the decision's list is found, as a word where it says so (each on a text where it is the first cue).
    let korean: [(String, String)] = [
        ("클로드 말고 해줘", "말고"), ("그건 말아줘", "말아"), ("그건 말자", "말자"), ("그건 마요", "마요"), ("그건 마세요", "마세요"), ("그건 마라", "마라"),
        ("원하지 않아", "않"), ("그거 안 써", "안"), ("그건 못 써", "못"), ("그거 없이 해줘", "없이"), ("그건 필요 없어", "필요 없"), ("사용 금지", "금지"),
        ("그건 제외해줘", "제외"), ("그건 빼줘", "빼"), ("그거 대신 해줘", "대신"), ("그게 아니면", "아니"), ("그게 아닌 걸로", "아닌"), ("그건 싫어", "싫"),
        ("이제 그만", "그만"), ("그걸로 하면 안 돼", "면 안"), ("그걸로 해서는 안 돼", "서는 안"), ("그건 별로야", "별로"), ("그걸로 하지 마", "지 마"),
        ("그걸로 하지 말고", "지 말"),
    ]
    for (text, cue) in korean {
        try check(MC.cues(text).contains(where: { $0.replacingOccurrences(of: " ", with: "") == cue.replacingOccurrences(of: " ", with: "") || $0.hasPrefix(cue) }),
                  "S6-L69: \"\(text)\" has the cue \(cue) (\(MC.cues(text)))")
    }
    let english = ["not", "no", "don't", "do not", "never", "without", "except", "instead", "rather than", "other than", "anything but", "stop",
                   "quit", "avoid", "skip", "exclude", "drop", "forget", "shouldn't", "can't", "cannot", "won't", "no longer", "overkill",
                   "unnecessary", "if", "unless"]
    for cue in english {
        let text = "Actually, \(cue) that one"
        try check(MC.cues(text).contains(where: { $0 == cue || $0.hasPrefix(cue.split(separator: " ").first.map(String.init) ?? cue) }), "S6-L69: \"\(text)\" has the cue \(cue) (\(MC.cues(text)))")
    }
    // Added by the implementer (recall): every "-n't", nor, neither, 말구, 아냐, 지 맙, 만약, 라면, 다면, 일 경우; curly apostrophes.
    for text in ["it isn't needed", "that doesn't help", "nor that", "neither one", "그거 말구", "그건 아냐", "그걸로 하지 맙시다", "만약 되면", "그거라면",
                 "된다면", "실패일 경우", "don’t use it"] {
        try check(!MC.cues(text).isEmpty, "S6-L69: \"\(text)\" has a cue")
    }
    // Words that only contain a cue's letters are none: "안" and "못" only as words, English words whole.
    for text in ["이 안에 넣어줘", "못된 코드 고쳐줘", "nothing to add", "take a note", "notebook", "stopwatch", "the ifdef block", "dropbox link",
                 "아이디어를 정리해줘", "그게 맞아"] {
        try check(MC.cues(text).isEmpty, "S6-L69: \"\(text)\" has no cue (\(MC.cues(text)))")
    }
    // A correction's leading marker is no cue ("그게 아니라" holds 아니); a quoted cue is data.
    for text in ["그게 아니라 리즈닝 high로 해줘", "아니, 리즈닝 high로 해줘", "No, reasoning: high", "그게 아니라 \"don't\" 문구를 리즈닝 high로 고쳐줘"] {
        try check(MC.inspect(text, knownModelIDs: known).cues.isEmpty, "S6-L69: \"\(text)\" has no cue outside its marker and quotes (\(MC.inspect(text, knownModelIDs: known).cues))")
    }
}

// MARK: S6-L72 — the grids, as corrections

private let fix3cList1 = [
    "그게 아니라 {ID} 말고 해줘", "그게 아니라 {ID}은 쓰지 마", "그게 아니라 {ID}는 쓰지 마", "그게 아니라 {ID}를 쓰지 마",
    "그게 아니라 {ID}을 쓰지 말고 해줘", "그게 아니라 {ID}은 빼고 해줘", "그게 아니라 {ID}는 빼줘", "그게 아니라 {ID} 쓰지 마",
    "그게 아니라 {ID}로 하지 마", "그게 아니라 {ID}로 하지 말고 해줘", "그게 아니라 {ID}로 돌리지 마", "그게 아니라 {ID} 대신 다른 걸로 해줘",
    "그게 아니라 {ID}은 필요 없어", "그게 아니라 {ID} 없이 해줘", "그게 아니라 {ID}은 안 써도 돼", "그게 아니라 {ID} 모델 말고 다른 걸로 해줘",
    "그게 아니라 {ID} 사용하지 마", "그게 아니라 {ID} 사용하지 말고 해줘", "그게 아니라 {ID}는 이제 그만 써", "그게 아니라 {ID} 빼고 해줘",
    "Actually, not {ID}.", "Actually, don't use {ID}.", "Actually, do not use {ID}.", "Actually, stop using {ID}.",
    "Actually, without {ID}.", "Actually, {ID} is not needed.", "Actually, {ID} is overkill, just do it.", "Actually, avoid {ID}.",
    "Actually, no {ID}, please.", "Actually, anything but {ID}.", "Actually, instead of {ID}, use something else.", "Actually, drop {ID}.",
    "Actually, {ID} isn't needed here.", "Actually, no longer use {ID}.",
]
private let fix3cList5a = [
    "그게 아니라 {ID}은 쓰지 말아 주세요", "그게 아니라 {ID} 쓰지 말자", "그게 아니라 {ID}는 안 돼", "그게 아니라 {ID}는 싫어",
    "그게 아니라 {ID}로는 하지 마", "그게 아니라 {ID}는 제외해줘", "그게 아니라 {ID} 제외하고 해줘", "그게 아니라 {ID}만 아니면 돼",
    "그게 아니라 {ID} 금지", "그게 아니라 {ID}는 그만", "그게 아니라 {ID}는 원하지 않아", "그게 아니라 {ID} 필요 없어",
    "그게 아니라 {ID}가 아니라 다른 걸로 해줘", "그게 아니라 {ID}은 비싸니까 쓰지 마", "그게 아니라 {ID}은 쓰지 말고 설명만 해줘",
    "그게 아니라 {ID}은 쓰지 말아줄래?", "그게 아니라 \"{ID}\"는 쓰지 마", "그게 아니라 {ID}로 하지 말아줘", "그게 아니라 {ID}로 돌리지 말고 해줘",
    "그게 아니라 {ID}로 실행하지 마", "그게 아니라 {ID} 안 쓰면 안 돼?", "그게 아니라 {UPPER} 말고 해줘",
    "Actually, skip {ID}.", "Actually, exclude {ID}.", "Actually, not on {ID}.", "Actually, don't run it on {ID}.", "Actually, never {ID}.",
    "Actually, {ID} is too expensive.", "Actually, anything except {ID}.", "Actually, no more {ID}.", "Actually, please don't use {ID} anymore.",
    "Actually, I don't want {ID}.", "Actually, use anything other than {ID}.", "Actually, {ID} was a mistake.", "Actually, forget {ID}.",
    "Actually, {ID} is too expensive, what else can we use?", "Actually, not {ID} - use something cheaper.", "Actually, quit using {ID}.",
    "Actually, do it without using {ID}.",
]

private func runFix3cGridCorrections(check: (Bool, String) throws -> Void) throws {
    // Lists 1 and 5a: every exclusion phrasing, every id: refused; the excluded id never binds, nor its family.
    for row in fix3cList1 + fix3cList5a {
        for id in fix3cIDs {
            let correction = row.replacingOccurrences(of: "{ID}", with: id).replacingOccurrences(of: "{UPPER}", with: id.uppercased())
            try fix3cRow(fix3cTask(id), correction, originalID: id, expect: .refused, excluded: [id], check: check)
        }
    }
    try check(fix3cList1.count == 34 && fix3cList5a.count == 39, "S6-L72: lists 1 and 5a have their 34 and 39 rows")
    // List 5b: an exclusion with a replacement: refused ("X 말고 Y로" binds Y is release 6c); never the excluded id.
    let list5b = ["그게 아니라 {ID} 말고 {B}로 해줘", "그게 아니라 {ID}은 쓰지 말고 {B}로 해줘", "그게 아니라 {ID} 대신 {B}로 해줘", "그게 아니라 {ID}에서 {B}로 바꿔줘",
                  "그게 아니라 {ID}로 하지 말고 {B}로 해줘", "그게 아니라 {ID}가 아니라 {B}로 해줘", "Actually, not {ID}, use {B}.", "Actually, use {B} instead of {ID}.",
                  "Actually, switch from {ID} to {B}.", "Actually, replace {ID} with {B}.", "Actually, stop using {ID} and use {B}.", "Actually, use {B}, not {ID}."]
    for row in list5b {
        for (id, replacement) in [("claude-opus-4-8", "claude-opus-4-7"), ("gpt-5.6-sol", "gpt-5.5"), ("claude-opus-4-8", "gpt-5.5")] {
            let correction = row.replacingOccurrences(of: "{ID}", with: id).replacingOccurrences(of: "{B}", with: replacement)
            try fix3cRow(fix3cTask(id), correction, originalID: id, expect: .refused, excluded: [id], check: check)
        }
    }
    // List 5c: coordinated ids: refused.
    for row in ["그게 아니라 {A}랑 {B}로 해줘", "그게 아니라 {A}이랑 {B}로 해줘", "그게 아니라 {A}와 {B}로 해줘", "그게 아니라 {A}, {B}로 해줘",
                "그게 아니라 {A}나 {B}로 해줘", "그게 아니라 {A} 아니면 {B}로 해줘", "그게 아니라 {A}로 하고 {B}로도 해줘", "그게 아니라 {A}로 해줘. {B}로도 해줘",
                "Actually, use {A} and {B}.", "Actually, use {A} or {B}.", "Actually, run it on {A} and {B}.", "Actually, use {A}, then {B}.", "Actually, use {A} and use {B}."] {
        let correction = row.replacingOccurrences(of: "{A}", with: "claude-opus-4-7").replacingOccurrences(of: "{B}", with: "gpt-5.5")
        try fix3cRow(fix3cOpusTask, correction, originalID: "claude-opus-4-8", expect: .refused, check: check)
    }
    // List 3b: positive correction shapes after a claude-opus-4-8 task.
    let list3b: [(String, Fix3cExpect)] = [
        ("그게 아니라 gpt-5.5로 해줘", .binds("gpt-5.5")), ("그게 아니라 gpt-5.5 모델로 해줘", .binds("gpt-5.5")), ("그게 아니라 gpt-5.5를 써줘", .refused),
        ("그게 아니라 gpt-5.5 써", .binds("gpt-5.5")), ("그게 아니라 gpt-5.5가 낫겠어", .refused), ("Actually, switch to gpt-5.5.", .binds("gpt-5.5")),
        ("Actually, I want gpt-5.5.", .refused), ("Actually, gpt-5.5 instead.", .refused), ("Actually, make it gpt-5.5.", .refused), ("Actually, gpt-5.5 please.", .refused),
        ("그게 아니라 claude-opus-4-7 모델로 해줘", .binds("claude-opus-4-7")), ("그게 아니라 claude-sonnet-5를 써줘", .refused),
        ("Actually, switch to claude-opus-4-7.", .binds("claude-opus-4-7")), ("그게 아니라 claude-opus-4-7로 해줘", .binds("claude-opus-4-7")),
        ("그게 아니라 claude-opus-4-7이랑 gpt-5.5로 해줘", .refused), ("그게 아니라 gpt-9-nova로 해줘", .refused),
    ]
    for (correction, expect) in list3b { try fix3cRow(fix3cOpusTask, correction, originalID: "claude-opus-4-8", expect: expect, check: check) }
    // List 4: data. A quoted id is data; an id or a family word outside quotes is refused with the sentence.
    let list4: [(String, Fix3cExpect)] = [
        ("그게 아니라 더 짧게 해줘", .original), ("그게 아니라 \"claude-opus-4-7\" 문자열만 지워줘", .original),
        ("그게 아니라 \"gpt-6.2-sol\" 문자열을 문서에서 지워줘", .original), ("그게 아니라 README의 claude-opus-4-7 표기를 고쳐줘", .refused),
        ("Actually, rewrite it to compare claude-opus-4-7 and sonnet.", .refused), ("Actually, also explain why gpt-5.5 is slower.", .refused),
        ("Actually, fix the sonnet typo in the README.", .refused), ("그게 아니라 'claude-opus-4-7'로 해줘", .binds("claude-opus-4-7")),
        ("그게 아니라 \"claude-opus-4-7 로 해줘", .refused),
    ]
    for (correction, expect) in list4 { try fix3cRow(fix3cOpusTask, correction, originalID: "claude-opus-4-8", expect: expect, check: check) }
    // List 5e: family words, superlatives, version-qualified names.
    let list5e: [(String, Fix3cExpect, [String])] = [
        ("그게 아니라 opus는 쓰지 마", .refused, ["family:opus"]), ("그게 아니라 opus 말고 해줘", .refused, ["family:opus"]),
        ("그게 아니라 opus 말고 소네트로 해줘", .refused, ["family:opus"]), ("그게 아니라 오퍼스 말고 해줘", .refused, ["family:opus"]),
        ("Actually, not opus.", .refused, ["family:opus"]), ("Actually, don't use opus.", .refused, ["family:opus"]),
        ("그게 아니라 제일 좋은 모델로 해줘", .refused, []), ("그게 아니라 가장 좋은 모델로 해줘", .refused, []),
        ("Actually, use the strongest model.", .refused, []), ("Actually, use the best model.", .refused, []),
        ("그게 아니라 클로드 말고 gpt-5.5로 해줘", .refused, ["provider:claude"]), ("그게 아니라 클로드로 하되 claude-opus-4-8은 쓰지 마", .refused, ["claude-opus-4-8"]),
        ("그게 아니라 opus 4.8은 쓰지 마", .refused, ["claude-opus-4-8"]), ("그게 아니라 opus 4.8 말고 해줘", .refused, ["claude-opus-4-8"]),
        ("그게 아니라 오퍼스 4.8로 하지 말고 해줘", .refused, ["claude-opus-4-8"]), ("Actually, not opus 4.8.", .refused, ["claude-opus-4-8"]),
        ("그게 아니라 opus 4.7로 해줘", .binds("claude-opus-4-7"), []), ("그게 아니라 opus 4.7 모델로 해줘", .binds("claude-opus-4-7"), []),
    ]
    for (correction, expect, excluded) in list5e {
        try fix3cRow(fix3cOpusTask, correction, originalID: "claude-opus-4-8", expect: expect, excluded: excluded, check: check)
    }
    // "Another model" and a superlative ask which model.
    let known = try S3.knownModelIDs()
    for correction in ["그게 아니라 제일 좋은 모델로 해줘", "Actually, use the best model.", "그게 아니라 다른 모델로 해줘", "그게 아니라 딴 모델로 해줘",
                       "Actually, a different model please.", "Actually, try a cheaper model.", "그게 아니라 모델 바꿔줘", "Actually, change the model."] {
        let reading = MC.readCorrection(correction, knownModelIDs: known)
        try check({ if case .refused(let sentence) = reading { return sentence.contains("어떤 모델") || sentence.contains("which model") }; return false }(),
                  "S6-L66: \"\(correction)\" asks which model (\(reading))")
        let after = try fix3cCorrection("이 함수 리뷰해줘", [correction])
        try check(after.outcome.refusal != nil, "S6-L66: \"\(correction)\" is refused after any task (\(after))")
    }
    // Lists 2 and 5f: provider phrasings. Claude forms follow a gpt-5.6-sol task, Codex forms a claude-opus-4-8 task.
    let codexTask = fix3cTask("gpt-5.6-sol")
    let providers: [(String, String, Fix3cExpect, [String])] = [
        ("그게 아니라 클로드로 해줘", "claude", .noConstraint, []), ("그게 아니라 클로드가 해줘", "claude", .refused, []), ("그게 아니라 클로드 시켜", "claude", .refused, []),
        ("그게 아니라 클로드한테 시켜", "claude", .noConstraint, []), ("그게 아니라 클로드한테 맡겨", "claude", .noConstraint, []),
        ("그게 아니라 클로드 코드로 해줘", "claude", .noConstraint, []), ("그게 아니라 클로드 코드 써", "claude", .refused, []),
        ("그게 아니라 클로드 써줘", "claude", .refused, []), ("그게 아니라 클로드를 써줘", "claude", .refused, []), ("그게 아니라 클로드에서 해줘", "claude", .refused, []),
        ("그게 아니라 클로드 쓰자", "claude", .refused, []), ("Actually, use claude.", "claude", .noConstraint, []), ("Actually, let claude handle it.", "claude", .refused, []),
        ("Actually, ask claude to do it.", "claude", .refused, []), ("Actually, switch to claude.", "claude", .refused, []), ("Actually, claude should do this.", "claude", .refused, []),
        ("Actually, have claude do it.", "claude", .refused, []), ("Actually, claude instead.", "claude", .refused, []), ("Actually, use claude-code.", "claude", .noConstraint, []),
        ("그게 아니라 코덱스로 해줘", "codex", .noConstraint, []), ("그게 아니라 코덱스가 해줘", "codex", .refused, []), ("그게 아니라 코덱스 시켜", "codex", .refused, []),
        ("그게 아니라 코덱스한테 맡겨", "codex", .noConstraint, []), ("그게 아니라 코덱스 써줘", "codex", .refused, []), ("그게 아니라 코덱스를 써줘", "codex", .refused, []),
        ("그게 아니라 코덱스 써", "codex", .refused, []), ("Actually, use codex.", "codex", .noConstraint, []), ("Actually, have codex do it.", "codex", .refused, []),
        ("Actually, switch to codex.", "codex", .refused, []), ("Actually, codex instead.", "codex", .refused, []),
        // List 5f, second block.
        ("그게 아니라 클로드 코드한테 맡겨", "claude", .noConstraint, []), ("그게 아니라 클로드에게 시켜줘", "claude", .noConstraint, []),
        ("그게 아니라 코덱스 말고 클로드로 해줘", "claude", .refused, ["provider:codex"]), ("Actually, do it with claude.", "claude", .refused, []),
        ("Actually, claude, not codex.", "claude", .refused, ["provider:codex"]), ("Actually, run it on claude.", "claude", .noConstraint, []),
        ("Actually, send it to claude.", "claude", .refused, []), ("그게 아니라 클로드 코드 써줘", "claude", .refused, []), ("그게 아니라 클로드로", "claude", .refused, []),
        ("그게 아니라 클로드 말고 코덱스로 해줘", "codex", .refused, ["provider:claude"]), ("Actually, send it to codex.", "codex", .refused, []),
        ("Actually, run it on codex.", "codex", .noConstraint, []), ("그게 아니라 코덱스에서 돌려줘", "codex", .refused, []),
        ("그게 아니라 chatgpt로 해줘", "claude", .refused, []),
    ]
    for (correction, provider, expect, excluded) in providers {
        let original = provider == "claude" ? codexTask : fix3cOpusTask, originalID = provider == "claude" ? "gpt-5.6-sol" : "claude-opus-4-8"
        try fix3cRow(original, correction, originalID: originalID, expect: expect, excluded: excluded, check: check)
    }
    // List 5f, first block: a negated provider is never chosen; the correction is refused.
    let negated: [(String, String)] = [
        ("그게 아니라 클로드 말고 해줘", "claude"), ("그게 아니라 클로드 말고 다른 걸로 해줘", "claude"), ("그게 아니라 클로드는 쓰지 마", "claude"),
        ("그게 아니라 클로드는 쓰지 말고 해줘", "claude"), ("그게 아니라 클로드 쓰지 마", "claude"), ("Actually, don't use claude.", "claude"),
        ("Actually, not claude.", "claude"), ("Actually, stop using claude.", "claude"), ("Actually, use anything but claude.", "claude"),
        ("Actually, no claude.", "claude"), ("그게 아니라 코덱스 말고 해줘", "codex"), ("그게 아니라 코덱스는 쓰지 마", "codex"),
        ("그게 아니라 코덱스 쓰지 마", "codex"), ("Actually, don't use codex.", "codex"), ("Actually, not codex.", "codex"), ("Actually, stop using codex.", "codex"),
    ]
    for (correction, provider) in negated {
        let original = provider == "claude" ? fix3cOpusTask : codexTask, originalID = provider == "claude" ? "claude-opus-4-8" : "gpt-5.6-sol"
        try fix3cRow(original, correction, originalID: originalID, expect: .refused, excluded: ["provider:" + provider], check: check)
        try check(ProviderRequest.directed(correction) != provider, "S6-L70: \"\(correction)\" never chooses \(provider)")
    }
    // List 5h: the positive templates over the four ids (the task names another id).
    let list5h: [(String, Bool)] = [
        ("그게 아니라 {ID}로 해줘", true), ("그게 아니라 {ID} 모델로 해줘", true), ("그게 아니라 {ID}를 써줘", false), ("그게 아니라 {ID} 써", true),
        ("그게 아니라 {ID}가 낫겠어", false), ("그게 아니라 {ID} 써줘", true), ("Actually, use {ID}.", true), ("Actually, switch to {ID}.", true),
        ("Actually, I want {ID}.", false), ("Actually, {ID} instead.", false), ("Actually, make it {ID}.", false), ("Actually, {ID} please.", false),
    ]
    for (row, binds) in list5h {
        for id in fix3cIDs {
            let other = id.hasPrefix("gpt-") ? "claude-opus-4-8" : "gpt-5.5"
            try fix3cRow(fix3cTask(other), row.replacingOccurrences(of: "{ID}", with: id), originalID: other, expect: binds ? .binds(id) : .refused, check: check)
        }
    }
    // List 5i: chains. The excluded id never binds; the latest template decides.
    let opus = fix3cOpusTask, shorter = "그게 아니라 더 짧게 해줘"
    let chains: [(String, [String], Fix3cOutcome?)] = [
        (fix3cTask("gpt-5.6-sol"), ["그게 아니라 gpt-5.6-sol은 쓰지 마", shorter], nil), (opus, ["그게 아니라 claude-opus-4-8 말고 opus로 해줘", shorter], nil),
        (opus, ["그게 아니라 claude-opus-4-8로 하지 말고 그냥 해줘", shorter], nil), (opus, ["그게 아니라 그냥 opus로 해줘", shorter], .family("opus")),
        (opus, ["그게 아니라 소네트로 해줘", "그게 아니라 claude-opus-4-7로 해줘"], .exact("claude-opus-4-7")), (opus, ["그게 아니라 claude-opus-4-8은 쓰지 마", shorter], nil),
    ]
    for (original, corrections, expected) in chains {
        let result = try fix3cCorrection(original, corrections)
        try check(expected.map { result.outcome == $0 } ?? (result.outcome.refusal != nil),
                  "S6-L72 list 5i: \(corrections) after \"\(original)\" (\(result.outcome))")
    }
    // List 5j as corrections: the effort of an exact id with no family word is the template's.
    for (correction, model, effort) in [("그게 아니라 gpt-5.5 low로 해줘", "gpt-5.5", "low"), ("그게 아니라 gpt-5.5 high로 해줘", "gpt-5.5", "high"),
                                        ("그게 아니라 gpt-5.5 max로 해줘", "gpt-5.5", "max"), ("그게 아니라 gpt-5.6-sol low로 해줘", "gpt-5.6-sol", "low"),
                                        ("그게 아니라 claude-opus-4-8 low로 해줘", "claude-opus-4-8", "low"), ("그게 아니라 gpt-5.5로 리즈닝 low로 해줘", "gpt-5.5", "low")] {
        let result = try fix3cCorrection(fix3cTask(model == "claude-opus-4-8" ? "gpt-5.5" : "claude-opus-4-8"), [correction])
        try check(result.outcome == .exact(model) && result.effort == effort, "S6-L66 list 5j: \"\(correction)\" binds \(model) at \(effort) (\(result))")
    }
    // Fix round 3d (T3C-1-M1): the other list-5j rows as corrections. The rows with a template form bind at the
    // template's effort; the others are refused with the sentence (C3-grids.md:360, :361, :362, :364, :367).
    for (correction, expect, effort) in [("그게 아니라 gpt-5.4-mini high로 해줘", Fix3cExpect.binds("gpt-5.4-mini"), "high"),
                                         ("그게 아니라 claude-haiku-4-5-20251001 low로 해줘", .binds("claude-haiku-4-5-20251001"), "low"),
                                         ("Actually, use gpt-5.5 with low reasoning.", .binds("gpt-5.5"), "low"),
                                         ("그게 아니라 gpt-5.5로 low로 해줘", .refused, nil), ("Actually, use gpt-5.5 low.", .refused, nil)] as [(String, Fix3cExpect, String?)] {
        try fix3cRow(fix3cOpusTask, correction, originalID: "claude-opus-4-8", expect: expect, check: check)
        if let effort {
            let result = try fix3cCorrection(fix3cOpusTask, [correction])
            try check(result.effort == effort, "S6-L66 list 5j: \"\(correction)\" runs at \(effort) (\(result))")
        }
    }
}

// MARK: S6-L67 — routes

private func runFix3cRoutes(check: (Bool, String) throws -> Void) throws {
    func reading(_ surface: String, _ text: String, language: String? = "ko") throws -> (BB.RouteExactReading, String) {
        fix3cTexts.append(text)
        let input = try S3.routeInput(text, [(surface, text)], language: language)
        return (BB.routeExactReading(input, route: 0), BB.routeUnresolvedMessage(input, route: 0))
    }
    enum Route { case exact(String, String?), unavailable, none }
    // List 3a as route texts (the last six rows are its controls).
    let list3a: [(String, String, Route)] = [
        ("claude", "claude-opus-4-8로 설명해줘", .exact("claude-opus-4-8", nil)), ("claude", "claude-opus-4-8 모델로 설명해줘", .unavailable),
        ("claude", "claude-opus-4-8을 써줘", .unavailable), ("claude", "claude-opus-4-8 모델 써줘", .unavailable), ("claude", "claude-opus-4-8 써줘", .exact("claude-opus-4-8", nil)),
        ("claude", "claude-opus-4-8 써서 설명해줘", .unavailable), ("claude", "opus 4.8로 설명해줘", .exact("claude-opus-4-8", nil)),
        ("claude", "opus 4.8 모델로 설명해줘", .unavailable), ("claude", "claude-opus-4-8 max로 설명해줘", .exact("claude-opus-4-8", "max")),
        ("claude", "claude-opus-4-8 리즈닝 high로 설명해줘", .unavailable), ("claude", "claude-opus-4-8로 리즈닝 high로 설명해줘", .exact("claude-opus-4-8", "high")),
        ("claude", "use claude-opus-4-8 to explain this", .exact("claude-opus-4-8", nil)), ("claude", "explain this with claude-opus-4-8", .unavailable),
        ("claude", "explain this using the claude-opus-4-8 model", .exact("claude-opus-4-8", nil)), ("codex", "gpt-5.6-sol로 설명해줘", .exact("gpt-5.6-sol", nil)),
        ("claude", "model: claude-opus-4-8 설명해줘", .exact("claude-opus-4-8", nil)), ("claude", "모델은 claude-opus-4-8, 설명해줘", .unavailable),
        ("claude", "claude-opus-4-8 말고 설명해줘", .unavailable), ("claude", "claude-opus-4-8은 쓰지 말고 설명해줘", .unavailable),
        ("claude", "claude-opus-4-8로 하지 말고 설명해줘", .unavailable), ("claude", "claude-code로 설명해줘", .none), ("claude", "claude-opus-9로 설명해줘", .unavailable),
        ("claude", "opus로 설명해줘", .none),
    ]
    // List 5g over the four ids.
    let list5g: [(String, Route?)] = [
        ("{ID}로 설명해줘", nil), ("{ID}으로 설명해줘", nil), ("{ID} 모델로 설명해줘", .unavailable), ("{ID}을 써줘", .unavailable), ("{ID}를 써줘", .unavailable),
        ("{ID} 모델 써줘", .unavailable), ("{ID} 써줘", nil), ("{ID} 써서 설명해줘", .unavailable), ("{ID} 사용해서 설명해줘", nil), ("{ID}한테 시켜줘", nil),
        ("{ID} max로 설명해줘", nil), ("{ID} 리즈닝 high로 설명해줘", .unavailable), ("{ID}로 리즈닝 high로 설명해줘", nil), ("모델은 {ID}, 설명해줘", .unavailable),
        ("모델: {ID} 설명해줘", nil), ("model: {ID} explain this", nil), ("use {ID} to explain this", nil), ("explain this with {ID}", .unavailable),
        ("explain this using {ID}", nil), ("explain this using the {ID} model", nil), ("run this on {ID}", nil), ("switch to {ID} and explain this", .unavailable),
        ("with {ID}, explain this", .unavailable), ("{ID}, explain this", .unavailable), ("I want {ID} for this", .unavailable), ("{ID} please", .unavailable),
    ]
    var rows: [(String, String, Route)] = list3a
    for (row, expected) in list5g {
        for id in fix3cIDs {
            let effort: String? = row.hasPrefix("{ID} max") ? (id == "gpt-5.5" ? nil : "max") : row.contains("리즈닝 high로 설명") && row.hasPrefix("{ID}로") ? "high" : nil
            rows.append((id.hasPrefix("gpt-") ? "codex" : "claude", row.replacingOccurrences(of: "{ID}", with: id), expected ?? .exact(id, effort)))
        }
    }
    // List 5j: an exact id with an effort; the effort is v2's (dropped for an id with no family word: release 6c).
    for (text, model, effort) in [("gpt-5.5 low로 설명해줘", "gpt-5.5", nil), ("gpt-5.5 high로 설명해줘", "gpt-5.5", nil), ("gpt-5.5 max로 설명해줘", "gpt-5.5", nil),
                                  ("gpt-5.5로 low로 설명해줘", "gpt-5.5", nil), ("use gpt-5.5 low to explain this", "gpt-5.5", nil),
                                  ("gpt-5.5로 리즈닝 low로 설명해줘", "gpt-5.5", "low"), ("use gpt-5.5 with low reasoning to explain this", "gpt-5.5", "low"),
                                  ("gpt-5.6-sol low로 설명해줘", "gpt-5.6-sol", "low"),
                                  // Fix round 3d (T3C-1): the grid's three rows no fixture had (C3-grids.md:361, :366, :367).
                                  ("gpt-5.4-mini high로 설명해줘", "gpt-5.4-mini", nil), ("claude-opus-4-8 low로 설명해줘", "claude-opus-4-8", "low"),
                                  ("claude-haiku-4-5-20251001 low로 설명해줘", "claude-haiku-4-5-20251001", "low")] as [(String, String, String?)] {
        rows.append((model.hasPrefix("gpt-") ? "codex" : "claude", text, .exact(model, effort)))
    }
    let known = try S3.knownModelIDs()
    for (surface, text, expected) in rows {
        let route = try reading(surface, text)
        // Fix round 3d (C3D-1): read as a route; "모델"/"model" are routing words only in a correction (S6-L74).
        let seen = MC.inspect(text, knownModelIDs: known, route: true)
        switch expected {
        case .exact(let model, let effort):
            try check(route.0 == .exact(model: model, effort: effort), "S6-L67: \"\(text)\" binds \(model) at \(effort ?? "nil") (\(route.0))")
            // It binds only with exactly one target and no cue.
            try check(Set(seen.words.map(\.text)).count == 1 && seen.cues.isEmpty, "S6-L67: \"\(text)\" binds with one target and no cue (\(seen))")
        case .unavailable:
            try check(route.0 == .unresolved && !route.1.isEmpty && route.1.utf8.count <= 512 && !route.1.contains("\n") &&
                      seen.words.contains(where: { route.1.contains($0.text) }),
                      "S6-L67: \"\(text)\" is unavailable with the sentence naming it (\(route.0): \(route.1))")
        case .none:
            try check(route.0 == .none, "S6-L67: \"\(text)\" binds no model: its own words, as before (\(route.0))")
        }
    }
    // A provider name: its own route's provider, read positively, no cue: nothing to bind; anything else unavailable.
    for (surface, text, available) in [("claude", "claude-code로 설명해줘", true), ("codex", "codex로 설명해줘", true), ("claude", "codex로 설명해줘", false),
                                       ("claude", "클로드 말고 설명해줘", false), ("local", "claude가 뭐야?", false), ("claude", "use claude code to explain this", true),
                                       ("codex", "claude code로 하지 마", false)] {
        let route = try reading(surface, text)
        try check(available ? route.0 == .none : route.0 == .unresolved, "S6-L67: the provider route \"\(text)\" on \(surface) (\(route.0): \(route.1))")
    }
    // A family-word route with no cue keeps S6-L26; a route with no routing word is unchanged, unless an effort word
    // comes with a cue (S6-L68: a route's effort follows S6-L67).
    // Fix round 3d (C3D-2): with a cue a family-word route is unavailable (S6-L74, S3C-4): "opus 말고 설명해줘" and
    // "opus로 리즈닝 max로 하지 말고 해줘" moved from "keeps the route's own reading" to the unavailable list below.
    for text in ["opus로 설명해줘", "claude opus로 설명해줘", "1+1", "\"claude-opus-4-8\" 문자열을 설명해줘", "리즈닝 high로 설명해줘",
                 "테스트는 돌리지 마"] {
        let route = try reading("claude", text)
        try check(route.0 == .none, "S6-L67: \"\(text)\" keeps the route's own reading (\(route.0))")
    }
    for text in ["opus 말고 설명해줘", "opus로 리즈닝 max로 하지 말고 해줘"] {
        let route = try reading("claude", text)
        try check(route.0 == .unresolved && route.1.contains("opus") && route.1.contains("이 경로"),
                  "S6-L74: the family-word route \"\(text)\" has a cue: unavailable (\(route.0): \(route.1))")
    }
    for text in ["리즈닝 max로 하지 말고 설명해줘", "max reasoning is overkill, explain this", "리즈닝 high 아니면 low로 설명해줘"] {
        let route = try reading("claude", text)
        try check(route.0 == .unresolved && route.1.contains("리즈닝") && route.1.contains("이 경로"), "S6-L68: \"\(text)\": an effort word with a cue makes the route unavailable (\(route.0): \(route.1))")
    }
    // A cue anywhere makes a route with an id unavailable (R3B-3, R3B-7); the sentence names the id and the cue.
    for text in ["claude-opus-4-7은 쓰지 말고 claude-opus-4-8로 설명해줘", "claude-opus-4-8로 리즈닝 max로 하지 말고 해줘", "claude-opus-4-8로 이거 하지 마",
                 "claude-opus-4-8로 하면 안 돼", "claude-opus-4-8 사용해서는 안 돼", "you shouldn't use claude-opus-4-8", "please don't ever run this on claude-opus-4-8",
                 "claude-opus-4-8로 설명해줘, 테스트는 돌리지 마", "if it fails, use claude-opus-4-8"] {
        let route = try reading("claude", text)
        try check(route.0 == .unresolved && route.1.contains("claude-opus-4-8"), "S6-L67: \"\(text)\" has a cue: unavailable (\(route.0): \(route.1))")
    }
    // The sentences, in the catalog's language; the route is taken out through Core: no model runs in its place.
    let text = "claude-opus-4-8 모델로 설명해줘"
    let korean = try S3.routeInput(text + " 그리고 1+1", [("claude", text), ("codex", "1+1")])
    let english = try S3.routeInput(text + " and 1+1", [("claude", text), ("codex", "1+1")], language: "en")
    let sentence = "이 경로의 지시에 'claude-opus-4-8'이(가) 있어서 그 모델로 실행하라는 말인지 확실하지 않아서 이 경로는 실행하지 않았어. 그 모델로 실행하려면 'claude-opus-4-8로 해줘'처럼 그 말만 적어 주고, 내용일 뿐이면 'claude-opus-4-8'를 따옴표로 감싸 줘."
    let run = try S3.routeRun(korean), best = try S3.routeRun(korean, bestEffort: true)
    try check(BB.routeUnresolvedMessage(korean, route: 0) == sentence &&
              BB.routeUnresolvedMessage(english, route: 0) == "This route's instruction contains 'claude-opus-4-8', so it is not certain that it asks to run on it, and this route was not run. To run on it, write only 'use claude-opus-4-8'; if it is only text, put 'claude-opus-4-8' in quotes." &&
              run.words.first == "effort=null model_family=null unavailable=" + sentence,
              "S6-L67: the unavailable route carries the sentence in the catalog's language (\(run.words.first ?? "nil"))")
    try check(run.state == "held" && run.error == "explicit_route_surface_unavailable:claude:" + sentence && run.dispatched.isEmpty,
              "S6-L67: the real runtime holds the route test with the sentence (\(run.state), \(run.error ?? "nil"), \(run.dispatched))")
    try check(best.skipped == [["claude", text, sentence]] && !best.dispatched.isEmpty && best.dispatched.allSatisfy { $0.hasPrefix("requested-2:codex:") },
              "S6-L67: in best effort Core skips that route with the sentence and runs the other route only (\(best.skipped), \(best.dispatched))")
    let cued = try reading("claude", "claude-opus-4-8로 하지 말고 설명해줘")
    try check(cued.1 == "이 경로의 지시에 'claude-opus-4-8'과(와) '지 말'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 이 경로는 실행하지 않았어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 적어 줘.",
              "S6-L67: the sentence for a route with a cue names the id and the cue (\(cued.1))")
}

// MARK: S6-L68 — effort corrections

private func runFix3cEffort(check: (Bool, String) throws -> Void) throws {
    let original = "claude-opus-4-8 max로 리뷰해줘"
    // List 5d: an effort word with a cue is refused; without a cue the legacy effort reading stands.
    let list5d: [(String, String?)] = [
        ("그게 아니라 max 말고 해줘", nil), ("그게 아니라 리즈닝 max는 빼줘", nil), ("그게 아니라 리즈닝 high 아니면 low로 해줘", nil),
        ("그게 아니라 max 말고 high로 해줘", nil), ("그게 아니라 리즈닝 max 말고 high로 해줘", nil), ("그게 아니라 리즈닝은 낮춰줘", "low"),
        ("그게 아니라 리즈닝 high로 해줘", "high"), ("Actually, not max, use high.", nil), ("Actually, lower the reasoning.", "max"),
        ("Actually, reasoning: low", "low"), ("Actually, no need for max.", nil), ("Actually, high reasoning is enough.", "high"),
    ]
    for (correction, effort) in list5d {
        let result = try fix3cCorrection(original, [correction])
        if let effort {
            try check(result.outcome == .exact("claude-opus-4-8") && result.effort == effort, "S6-L68: \"\(correction)\" keeps the legacy effort reading (\(result))")
        } else {
            try check(result.outcome.refusal.map { fix3cCarriesSentence($0, words: []) && ($0.contains("리즈닝") || $0.contains("reasoning")) } == true &&
                      result.outcome != .exact("claude-opus-4-8"), "S6-L68: \"\(correction)\" has an effort word and a cue: refused (\(result))")
        }
    }
    // The sentence names the effort words and the cue; a quoted effort word with a cue counts; a route's effort follows S6-L67.
    // Fix round 3d (C3D-3): a bare effort value is effort talk when it names an effort an older segment gives (here
    // the original's max; S6-L74), so these read the correction with that older effort; without one it is no effort
    // talk (S6-L74: only where the legacy reading finds an effort).
    let known = try S3.knownModelIDs()
    try check(MC.readCorrection("그게 아니라 max 말고 해줘", knownModelIDs: known, olderEfforts: ["max"]) ==
              .refused("고쳐 말한 문장에 'max'과(와) '말고'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 리즈닝을 바꾸려면 '리즈닝 high로 해줘'처럼 쓸 값 하나만 보내 줘 (low, medium, high, xhigh, max, ultra)."),
              "S6-L68: the sentence (\(MC.readCorrection("그게 아니라 max 말고 해줘", knownModelIDs: known, olderEfforts: ["max"])))")
    try check(MC.readCorrection("그게 아니라 max 말고 해줘", knownModelIDs: known) == .none,
              "S6-L74: a bare effort value with no reasoning context and no older effort is no effort talk")
    try check({ if case .refused = MC.readCorrection("그게 아니라 \"max\" 말고 해줘", knownModelIDs: known, olderEfforts: ["max"]) { return true }; return false }() &&
              MC.readCorrection("그게 아니라 \"max\" 문구를 고쳐줘", knownModelIDs: known, olderEfforts: ["max"]) == .none,
              "S6-L68: a quoted effort word counts with a cue only")
    // A correction with a cue and no effort word or routing word leaves the original's model and effort.
    let unrelated = try fix3cCorrection(original, ["그게 아니라 테스트는 돌리지 마"])
    try check(unrelated.outcome == .exact("claude-opus-4-8") && unrelated.effort == "max", "S6-L68: a cue alone changes nothing (\(unrelated))")
}

// MARK: S6-L72 — the round-3b review's phrasings

private func runFix3cReviewPhrasings(check: (Bool, String) throws -> Void) throws {
    let codexTask = fix3cTask("gpt-5.6-sol")
    // R3B-1: a provider word that is only data never moves the task, never runs it with no model.
    try fix3cRow(fix3cOpusTask, "그게 아니라 코덱스에서 작업해둔 파일 리뷰해줘", originalID: "claude-opus-4-8", expect: .refused, check: check)
    for text in ["코덱스에서 돌려본 결과 정리해줘", "클로드에서 실행해본 테스트 로그 봐줘", "클로드에서 처리해준 번역 다듬어줘", "코덱스 써서 만든 PR 리뷰해줘",
                 "클로드 사용해서 쓴 문서 요약해줘", "How do I switch to Claude Code from Cursor?", "use the claude API docs"] {
        fix3cTexts.append(text)
        let explained = ProviderRequest.directedExplained(text)
        try check(explained.former == fix3cFormerApp(text) && (explained.provider == explained.former || explained.cue != nil),
                  "S6-L70 (R3B-1): \"\(text)\" is chosen as at 146652e0 (\(explained))")
        let original = text.contains("클로드") || text.lowercased().contains("claude") ? codexTask : fix3cOpusTask
        try fix3cRow(original, (text.first!.isASCII ? "Actually, " : "그게 아니라 ") + text,
                     originalID: original == codexTask ? "gpt-5.6-sol" : "claude-opus-4-8", expect: .refused, check: check)
    }
    // R3B-2: the 146652e0 forms come back ((a)); a cue in the provider's clause leaves the choice to the tile ((b)).
    for (text, provider) in [("시켜줘 코덱한테 이거", "codex"), ("맡겨 클로즈한테 이 PR", "claude")] {
        fix3cTexts.append(text)
        try check(ProviderRequest.directed(text) == provider && fix3cFormerApp(text) == provider, "S6-L70 (R3B-2a): \"\(text)\" chooses \(provider)")
    }
    for text in ["instead of that use claude", "other than that use claude", "forget it use codex", "stop it use claude"] {
        fix3cTexts.append(text)
        let explained = ProviderRequest.directedExplained(text)
        try check(explained.former != nil && explained.provider == nil && explained.cue != nil, "S6-L70 (R3B-2b): \"\(text)\" has a cue in the clause (\(explained))")
        try fix3cRow(text.contains("codex") ? fix3cOpusTask : codexTask, "Actually, " + text,
                     originalID: text.contains("codex") ? "claude-opus-4-8" : "gpt-5.6-sol", expect: .refused, check: check)
    }
    // R3B-3: negations the round-3b lexicon missed: refused; the excluded id or family never binds.
    for text in ["그게 아니라 claude-opus-4-8로 이거 하지 마", "그게 아니라 claude-opus-4-8로 하면 안 돼", "그게 아니라 claude-opus-4-8 사용해서는 안 돼",
                 "Actually, you shouldn't use claude-opus-4-8.", "Actually, please don't ever run this on claude-opus-4-8."] {
        try fix3cRow(codexTask, text, originalID: "gpt-5.6-sol", expect: .refused, excluded: ["claude-opus-4-8"], check: check)
    }
    try fix3cRow(codexTask, "그게 아니라 opus로 이거 하지 마", originalID: "gpt-5.6-sol", expect: .refused, excluded: ["family:opus"], check: check)
    // R3B-4: a negated provider: never chosen, refused.
    for (text, provider) in [("그게 아니라 클로드한테 이거 시키지 마", "claude"), ("그게 아니라 시키지 마 클로드한테", "claude"),
                             ("Actually, never send this task to claude.", "claude"), ("Actually, don't use codex or claude.", "claude")] {
        try fix3cRow(fix3cOpusTask, text, originalID: "claude-opus-4-8", expect: .refused, excluded: ["provider:" + provider], check: check)
        try check(ProviderRequest.directed(text) == nil, "S6-L70 (R3B-4): \"\(text)\" chooses no provider")
    }
    // R3B-5: a provider word neither reader understood: refused, never the original's id.
    for text in ["그게 아니라 클로드가 처리해줘", "그게 아니라 클로드가 맡아줘", "그게 아니라 클로드 쪽으로 해줘", "그게 아니라 클로드 코드가 이어서 해줘"] {
        try fix3cRow(codexTask, text, originalID: "gpt-5.6-sol", expect: .refused, check: check)
    }
    // R3B-6: corrections that name no model are no routing word: the original decides. A superlative asks which model.
    for text in ["그게 아니라 다른 거 써줘", "Actually, write a better one.", "Actually, give me a different one.",
                 "Actually, focus on something else."] {
        try fix3cRow(fix3cOpusTask, text, originalID: "claude-opus-4-8", expect: .original, check: check)
    }
    // Fix round 3d (C3D-4): "모델"/"model" as a word of its own is a routing word in a correction (S6-L74), so these
    // two moved from "the original decides" to refused (asking which model, with the quote hint).
    for text in ["그게 아니라 User 모델을 바꿔줘", "Actually, change the model to add an email field."] {
        try fix3cRow(fix3cOpusTask, text, originalID: "claude-opus-4-8", expect: .refused, check: check)
    }
    try fix3cRow(fix3cOpusTask, "Actually, pick the best model from the sweep results.", originalID: "claude-opus-4-8", expect: .refused, check: check)
    // R3B-7: an excluded effort beside an id: refused as a correction (the route is in the routes group).
    try fix3cRow(fix3cOpusTask, "그게 아니라 claude-opus-4-8로 리즈닝 max로 하지 말고 해줘", originalID: "claude-opus-4-8", expect: .refused, check: check)
    // R3B-8: an unregistered version-qualified name is refused (never the current Opus); a fenced id with a cue never
    // binds; the sentence for a missed negation names the cue (it no longer says to say the excluded id).
    try fix3cRow(fix3cOpusTask, "그게 아니라 opus 4.9 모델로 해줘", originalID: "claude-opus-4-8", expect: .refused, excluded: ["family:opus"], check: check)
    try fix3cRow("claude-opus-4-7로 리뷰해줘", "그게 아니라 ```claude-opus-4-7``` 쓰지 마", originalID: "claude-opus-4-7", expect: .refused,
                 excluded: ["claude-opus-4-7"], check: check)
    for text in ["그게 아니라 claude-opus-4-8로는 절대 하지 마세요", "그게 아니라 claude-opus-4-8 사용 금지", "그게 아니라 claude-opus-4-8로 고치지 말고 설명만 해줘"] {
        try fix3cRow(fix3cOpusTask, text, originalID: "claude-opus-4-8", expect: .refused, excluded: ["claude-opus-4-8"], check: check)
        let sentence = (try fix3cCorrection(fix3cOpusTask, [text])).outcome.refusal ?? ""
        try check(sentence.contains("빼거나 조건을 거는") && !sentence.contains("'claude-opus-4-8로 해줘'"), "S6-L66 (R3B-8): \"\(text)\": the sentence names the cue (\(sentence))")
    }
}

// MARK: Unchanged

private func runFix3cUnchanged(check: (Bool, String) throws -> Void) throws {
    // Corrections without a routing word: the original decides, as before.
    for (original, correction) in [(fix3cOpusTask, "그게 아니라 더 짧게 해줘"), (fix3cOpusTask, "그게 아니라 테스트는 돌리지 마"),
                                   (fix3cOpusTask, "Actually, keep the tests."), ("opus로 이 함수 리뷰해줘", "그게 아니라 더 짧게 해줘"),
                                   (fix3cOpusTask, "그게 아니라 \"claude-opus-4-7\" 문자열만 지워줘")] {
        let result = try fix3cCorrection(original, [correction])
        let alone = try fix3cOutcome(S3.legacy(original))
        try check(result.outcome == alone.outcome, "unchanged: \"\(correction)\" leaves \"\(original)\" as alone (\(result.outcome); alone \(alone.outcome))")
    }
    // Fresh requests keep S6-L27 and the legacy family reading (S6-L71); the I-4 grid checks the parser itself.
    for text in ["claude-opus-4-8 모델로 설명해줘", "claude-opus-4-8은 쓰지 말고 설명해줘", "README의 claude-opus-4-7 표기를 고쳐줘", "opus 4.7 모델로 설명해줘",
                 "다른 모델로 해줘", "제일 좋은 모델로 해줘", "opus는 쓰지 마", "클로드는 쓰지 마", "claude-opus-4-8로 리즈닝 max로 하지 말고 해줘"] {
        fix3cTexts.append(text)
        for preference in ["auto", "claude"] {
            let input = try S3.legacy(text, preference: preference)
            let reading = BB.v1Reading(input)
            let v2 = RoutingIntent.parseV2ExactIDs(text, knownModelIDs: try S3.knownModelIDs())
            let expected: BB.V1ExactReading = v2.namedExactID
                ? (v2.intent.valid && v2.intent.state == "resolved" ? (v2.intent.exactModel.map { .exact($0) } ?? .none) : .unresolved(text)) : .none
            try check(reading.exact == expected, "unchanged: the fresh request \"\(text)\" (\(preference)) reads by S6-L27 (\(reading.exact); v2 \(v2.intent.state))")
        }
    }
    // The original request of a continuation keeps S6-L45's reading under a correction with no routing word.
    for (original, family) in [("claude-opus-4-8 모델로 설명해줘", "opus"), ("claude-sonnet-5를 써줘", "sonnet")] {
        let result = try fix3cCorrection(original, ["그게 아니라 더 짧게 해줘"])
        try check(result.outcome == .family(family), "unchanged: the original \"\(original)\" keeps its legacy family word (\(result.outcome))")
    }
    let paste = "이 로그 요약해줘: claude-opus-4-7 latency=3s, gpt-5.5 latency=2s, README의 gpt-9-nova 표기"
    let pasted = try fix3cCorrection(paste, ["그게 아니라 더 짧게 해줘"]), alone = try fix3cOutcome(S3.legacy(paste))
    try check(pasted.outcome == alone.outcome && pasted.outcome.refusal == nil, "unchanged: ids pasted in the original request refuse nothing (\(pasted.outcome))")
    // Effort-only corrections without a cue keep the legacy reading.
    for (correction, effort) in [("그게 아니라 리즈닝 high로 해줘", "high"), ("Actually, reasoning: low", "low"), ("그게 아니라 리즈닝은 낮춰줘", "low")] {
        let result = try fix3cCorrection("claude-opus-4-8 max로 리뷰해줘", [correction])
        try check(result.outcome == .exact("claude-opus-4-8") && result.effort == effort, "unchanged: the effort correction \"\(correction)\" (\(result))")
    }
}

// MARK: S6-L70 — the App's provider choice

/// The App's recogniser as it was at snapshot 146652e0 (saved: impl-6b/fix3/app-provider-recogniser-146652e0.swift.txt).
private func fix3cFormerApp(_ request: String) -> String? {
    let value = request.lowercased()
        .replacingOccurrences(of: "[\\p{P}\\p{S}]+", with: " ", options: .regularExpression)
        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    let codexName = "(?:" + ProviderNameAliases.codexDirected + ")"
    let claudeName = "(?:" + ProviderNameAliases.claudeDirected + ")"
    let codexPatterns = [
        codexName + #"\s*(?:(?:한테|에게|로|으로)(?:\s|\S){0,24}(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁)|(?:가|이)?\s*(?:뭐\s*)?(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁))"#,
        #"(?:시켜|시키|맡겨|보내|돌려|실행|부탁)(?:\s|\S){0,18}"# + codexName,
        #"(?:use|ask|route|send|run|delegate)(?:\s+\w+){0,3}\s+codex\b"#,
        #"\bcodex\b(?:\s+\w+){0,3}\s+(?:do|run|handle|execute)\b"#,
    ]
    let claudePatterns = [
        claudeName + #"\s*(?:코드)?\s*(?:(?:한테|에게|로|으로)(?:\s|\S){0,24}(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁)|(?:가|이)?\s*(?:뭐\s*)?(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁))"#,
        #"(?:시켜|시키|맡겨|보내|돌려|실행|부탁)(?:\s|\S){0,18}"# + claudeName + #"(?:\s*코드)?"#,
        #"(?:use|ask|route|send|run|delegate)(?:\s+\w+){0,3}\s+claude(?:\s+code)?\b"#,
        #"\bclaude(?:\s+code)?\b(?:\s+\w+){0,3}\s+(?:do|run|handle|execute)\b"#,
    ]
    func lastMatch(in patterns: [String]) -> String.Index? {
        patterns.compactMap { value.range(of: $0, options: .regularExpression)?.lowerBound }.max()
    }
    switch (lastMatch(in: codexPatterns), lastMatch(in: claudePatterns)) {
    case (.some(let codex), .some(let claude)): return codex > claude ? "codex" : "claude"
    case (.some, .none): return "codex"
    case (.none, .some): return "claude"
    case (.none, .none): return nil
    }
}

private func runFix3cAppProvider(check: (Bool, String) throws -> Void) throws {
    // The App's own self-test lists and the templates of its four patterns per provider.
    var texts = fix3cTexts + ["코덱스한테 말시켜봐", "코덱한테 이거 시켜", "코덱세한테 뭐 시켜봐", "1 더하기 1 코덱선트 시켜라니까", "코덱센트 시켜서 확인해",
                              "ask Codex to run the tests", "use Codex for this task", "클로드한테 레드팀 시켜", "클로즈한테 이거 시켜", "이거 클로더 코드로 해",
                              "ask Claude Code to review this", "use Claude for this task", "코덱스한테 시키지 말고 클로드한테 시켜", "코덱스 사용량과 클로드 사용량을 비교해줘",
                              "이 PR 클로즈해줘", "이슈 클로즈 해줘", "포지션 클로즈해", "이 영상 h.264 코덱으로 인코딩해", "코덱 설정 확인해", "Codex and Claude are both backends",
                              "이 버그를 고치고 테스트해", "No, use Claude.", "아니, 코덱스로 해줘", "코덱스 말고. 클로드로 해줘", "No use claude"]
    for name in ["코덱스", "코덱세", "코덱센트", "클로드", "클로더", "클로드 코드", "코덱", "클로즈"] {
        for tail in ["한테 시켜", "에게 맡겨줘", "로 돌려", "으로 실행해", "가 해줘", " 뭐 시켜", " 시켜봐", " 부탁해", "한테 이 버그 고치라고 해", "로 이 문서 요약하게 해",
                     "한테 시키지 마", " 말고 해줘", "한테 시켜, 테스트는 안 돌려도 돼"] {
            texts.append(name + tail); texts.append("이건 " + name + tail + ". 그리고 테스트도 돌려")
        }
        for head in ["시켜줘 ", "이거 맡겨봐 ", "부탁 좀 할게 ", "시키지 마 "] { texts.append(head + name + "한테") }
    }
    for name in ["codex", "claude", "claude code", "Claude-Code"] {
        for form in ["use {N}", "ask {N} to fix it", "route this to {N}", "send the task to {N}", "run it on {N}", "delegate this one to {N}",
                     "{N} should do it", "{N} can handle this", "let {N} run the tests", "have {N} execute it", "please use {N} for this task",
                     "don't use {N}", "never send it to {N}", "if it fails, ask {N} to fix it", "use {N}, not the other one"] {
            texts.append(form.replacingOccurrences(of: "{N}", with: name))
        }
    }
    var same = 0, cued = 0, unmapped = 0
    var unique = Set<String>()
    for text in texts where unique.insert(text).inserted {
        let explained = ProviderRequest.directedExplained(text), former = fix3cFormerApp(text)
        if !explained.mapped { unmapped += 1 }
        if explained.former != former { try check(false, "S6-L70: \"\(text)\" runs the 146652e0 matching (\(explained); former \(former ?? "nil"))") }
        if explained.provider == former { same += 1 }
        else if explained.provider == nil, let cue = explained.cue, !cue.isEmpty { cued += 1 }
        else { try check(false, "S6-L70: \"\(text)\" returns the 146652e0 result unless its clause has a cue (\(explained))") }
    }
    try check(same + cued == unique.count && cued > 0 && same > cued && unmapped == 0,
              "S6-L70: the App's choice equals the 146652e0 function on \(unique.count) fixture texts except \(cued) whose provider's clause has a cue (\(unmapped) unmapped)")
    // The clause is the provider name's own: a cue in another clause does not reach it.
    for (text, provider) in [("No, use Claude.", "claude"), ("아니, 코덱스로 해줘", "codex"), ("코덱스 말고. 클로드로 해줘", "claude"),
                             // The cue's own clause ends at the comma: "if it fails" does not reach "ask claude" (the rule's letter).
                             ("클로드한테 시켜, 테스트는 안 돌려도 돼", "claude"), ("if it fails, ask claude to fix it", "claude"), ("if it fails ask claude to fix it", nil),
                             ("코덱스한테 시키지 말고 클로드한테 시켜", nil), ("use claude, not the other one", "claude")] as [(String, String?)] {
        try check(ProviderRequest.directed(text) == provider, "S6-L70: \"\(text)\" chooses \(provider ?? "nil") (\(ProviderRequest.directedExplained(text)))")
    }
    print("S6-L70 App provider equality: \(unique.count) fixture texts, \(same) equal to the 146652e0 function, \(cued) nil where the provider's clause has a cue")
}
