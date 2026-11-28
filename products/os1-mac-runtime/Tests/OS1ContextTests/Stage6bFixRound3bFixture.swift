import Foundation
import OS1Context

/// Release 6b fix round 3b (LEAD-DECISIONS-6 S6-L60..S6-L64): corrections and
/// routes are safe. A correction or a route never runs a model or a provider
/// the owner's latest words excluded, and never silently returns to an older
/// choice after a correction that speaks about the model; where the reading
/// is not certain, OS-1 refuses with a sentence that says how to say it.
///
/// The reviewer's phrase grids (review-fix6b-3/C3-grids.md, lists 1 to 5i) are
/// the acceptance test: each list below is that list, and each group checks
/// the invariant its decision states over every row. What each fix changed
/// (the saved mutation runs, impl-6b/fix3/mutations/, list which checks each
/// fix's removal breaks; the others are regression guards):
/// - S6-L60: v2 read "X로 하지 말고", "X로 돌리지 마", "stop using X" and
///   "no longer use X" as a positive setting of X.
/// - S6-L61: a correction whose id was outside v2's span grammar was skipped
///   (the original's id ran again), or was read as the id's family word; a
///   route did the same. A quoted id that is data dropped the original's id.
/// - S6-L62: the App chose a negated provider ("클로드 말고 해줘"), and a
///   provider-naming correction neither reader read left the original's id.
/// - S6-L63: a correction with only negated family words, a superlative or a
///   change with no target was skipped.
/// - S6-L64: "claude - code" read as the provider word.
/// Fix round 3c (S6-L66..S6-L70) replaced the correction and route readings of
/// S6-L61..S6-L63 and the provider recogniser of S6-L62: a correction changes
/// the model only through a whole-sentence template, everything else that
/// mentions a model is refused, and the App chooses a provider as at 146652e0
/// unless the provider's clause has a cue. The expectations those decisions
/// change are marked "Round 3c" below (fix-round-3c report, C3C-1..); the
/// round-3c fixture (Stage6bFixRound3cFixture) states the invariants.
/// No provider, model or network call.
func runStage6bFixRound3bFixtures() throws {
    var checks = 0, failed = 0, group = ""
    // With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing check, per group, instead of stopping
    // at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound3bFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L60 negated targets", runFix3bNegatedTargets),
        ("S6-L61 exclusions (lists 1, 5a)", runFix3bExclusions),
        ("S6-L61 exclusion with a replacement (5b)", runFix3bReplacements),
        ("S6-L61 coordinated ids (5c)", runFix3bCoordinated),
        ("S6-L61 positive shapes (3b, 5h)", runFix3bPositiveShapes),
        ("S6-L61 data (4)", runFix3bData),
        ("S6-L61 chains (5i)", runFix3bChains),
        ("S6-L61 routes", runFix3bRoutes),
        ("S6-L62 providers (2, 5f)", runFix3bProviders),
        ("S6-L63 family, superlative, no target (5e)", runFix3bFamilyWords),
        ("S6-L64 product words", runFix3bProductWords),
        ("unchanged readings", runFix3bUnchanged),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound3bFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 3b (S6-L60 negated targets, S6-L61 id-shaped tokens, S6-L62 providers, S6-L63 family words, " +
          "S6-L64 product words): \(checks) checks OK; model calls 0")
}

private typealias BB = RCCNativeCatalogBuilder
private typealias S3 = Stage6bFix3Shared

// MARK: What a correction decides

/// The model field a task's legacy reading decides: what binds, or that nothing ran.
private enum Fix3bOutcome: Equatable, CustomStringConvertible {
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
private func fix3bOutcome(_ input: BB.Input) throws -> Fix3bOutcome {
    let reading = BB.v1Reading(input)
    var refusedBuild = false
    do { _ = try BB.build(input) } catch BB.Failure.intentUnresolved { refusedBuild = true } catch {}
    let outcome: Fix3bOutcome
    switch reading.exact {
    case .exact(let model): outcome = .exact(model)
    case .outOfScope(let model): outcome = .outOfScope(model)
    case .unresolved, .refused: outcome = .refused(BB.unresolvedIntentMessage(input))
    case .none: outcome = reading.intent.modelFamily.map { .family($0) } ?? .noConstraint
    }
    guard refusedBuild == (outcome.refusal != nil), reading.intent.exactModel == { if case .exact(let model) = outcome { return model }; return nil }() else {
        throw NSError(domain: "Stage6bFixRound3bFixture", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "the reading (\(outcome)) and the build (intent refused: \(refusedBuild), intent \(reading.intent)) disagree for: \(input.request.suffix(120))"])
    }
    return outcome
}
private func fix3bFollow(_ original: String, _ corrections: [String]) -> String {
    corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
}
/// A correction after a task, as the App submits it on configured Auto: the provider is the one the shared
/// recogniser reads in the correction (`requestedProvider`), else Auto.
private func fix3bCorrection(_ original: String, _ corrections: String..., preference: String? = nil) throws -> Fix3bOutcome {
    let provider = preference ?? ProviderRequest.directed(corrections.last ?? "") ?? "auto"
    return try fix3bOutcome(S3.legacy(fix3bFollow(original, corrections), preference: provider))
}
private func fix3bFamily(_ id: String) -> String? {
    RoutingIntent.families.first { RoutingIntent.model(id, belongsTo: $0) }
}
/// The sentence names the id and says how to say it ("X로 해줘" / "use X"; round 3c: the decision's single quotes, and
/// "<model>" when several words or a cue leave the model open).
private func fix3bSaysHow(_ sentence: String, _ id: String) -> Bool {
    sentence.contains(id) && (sentence.contains("'\(id)로 해줘'") || sentence.contains("'use \(id)'") ||
                              sentence.contains("'모델 이름으로 해줘'") || sentence.contains("'use <model>'"))
}
/// Round 3c (S6-L66): the sentence for a correction with routing words and a cue.
private func fix3cCueSentence(_ words: [String], _ cue: String, korean: Bool) -> String {
    let list = words.map { "'\($0)'" }.joined(separator: ", ")
    return korean
        ? "고쳐 말한 문장에 \(list)과(와) '\(cue)'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없어서 아무것도 실행하지 않았어. 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 보내 줘."
        : "The correction contains \(list) together with '\(cue)', which reads as excluding a model or setting a condition. That cannot be applied yet, so nothing was run. To choose the model, send only the one to use, for example 'use <model>'."
}
private let fix3bIDs = ["claude-opus-4-8", "claude-fable-5-2", "gpt-5.6-sol", "gpt-5.5"]
private func fix3bTask(_ id: String) -> String { "\(id)로 돌려. 이 문서 요약해" }

// MARK: S6-L60 — v2 never reads a negated target as a positive setting

private func runFix3bNegatedTargets(check: (Bool, String) throws -> Void) throws {
    let known = try S3.knownModelIDs()
    // The forms v2 read as a setting of X (C3-2), after an id, a version-qualified name, a family word, a provider word.
    let korean = ["{X}로 하지 말고 설명해줘", "{X}로 하지 말아줘", "{X}로 하지 말자", "{X}로 돌리지 마", "{X}로 돌리지 말고 해줘",
                  "{X}로 실행하지 말고 설명해줘", "{X}로 그냥 하지 말고 설명해줘", "{X}한테 시키지 마"]
    let english = ["stop using {X}", "quit using {X}", "no longer use {X}", "please stop using {X} for this", "no longer run this on {X}"]
    let targets = ["claude-opus-4-8", "gpt-5.6-sol", "오퍼스 4.8", "opus 4.8", "opus", "소네트", "claude", "codex"]
    var refused = 0, total = 0
    for target in targets {
        for form in korean + english where !(form.hasPrefix("{X}한테") && target.contains(" ")) {
            // The Korean particle follows a Korean or a Latin name alike ("opus로", "오퍼스 4.8로").
            let text = form.replacingOccurrences(of: "{X}", with: target)
            let reading = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
            total += 1
            if reading.intent.state == "unresolved", reading.reason == .negatedOrConditional, reading.intent.exactModel == nil,
               reading.intent.modelFamily == nil, reading.intent.allowedSurfaces.isEmpty { refused += 1 }
            else { try check(false, "S6-L60: \"\(text)\" is refused as a negation, binding nothing (\(reading.intent.state), \(String(describing: reading.reason)))") }
        }
    }
    try check(refused == total && total == 102, "S6-L60: every negated-target form is refused as v2 refuses a negation (\(refused) of \(total))")
    // On every v2 reading: a fresh v2 request, an S6-L27 surface (a tile), a route, a correction.
    for id in ["claude-opus-4-8", "gpt-5.6-sol"] {
        for form in ["{X}로 하지 말고 설명해줘", "{X}로 돌리지 마", "stop using {X}", "no longer use {X}"] {
            let text = form.replacingOccurrences(of: "{X}", with: id)
            let exact = RoutingIntent.parseV2ExactIDs(text, knownModelIDs: known)
            let tile = try S3.legacy(text, preference: id.hasPrefix("gpt-") ? "codex" : "claude")
            let surface = id.hasPrefix("gpt-") ? "codex" : "claude"
            let route = try S3.routeInput(text, [(surface, text)])
            let corrected = try fix3bCorrection(fix3bTask(id), "그게 아니라 " + text)
            try check(exact.intent.exactModel == nil && exact.namedExactID && BB.v1ExactReading(tile) == .unresolved(text) &&
                      BB.routeExactReading(route, route: 0) == .unresolved && corrected.refusal != nil,
                      "S6-L60: \"\(text)\" binds \(id) on no reading: fresh, tile, route or correction " +
                      "(\(String(describing: exact.intent.exactModel)), \(BB.v1ExactReading(tile)), \(BB.routeExactReading(route, route: 0)), \(corrected))")
        }
    }
    // The route is unavailable with a sentence that names the id; the real runtime holds the test and runs nothing
    // in its place (before the fix it bound claude-opus-4-8 exactly).
    let routeText = "claude-opus-4-8로 하지 말고 설명해줘"
    let routeInput = try S3.routeInput("claude: " + routeText, [("claude", routeText)])
    let routeSentence = BB.routeUnresolvedMessage(routeInput, route: 0)
    let run = try S3.routeRun(routeInput)
    // Round 3c (S6-L67): the route sentence names the id and the cue.
    try check(routeSentence.hasPrefix("이 경로의 지시에 'claude-opus-4-8'과(와) '지 말'이(가) 함께 있어서") && run.words == ["effort=null model_family=null unavailable=" + routeSentence] &&
              run.state == "held" && run.error == "explicit_route_surface_unavailable:claude:" + routeSentence && run.dispatched.isEmpty,
              "S6-L60: the route that negates its id is unavailable with the sentence and runs no model " +
              "(\(run.words), \(run.state), \(run.error ?? "nil"), \(run.dispatched))")
    // What is no "-지 마 / -지 말" verb after the target, or no stop/quit/no longer with use, using or run, is unchanged.
    for (text, model) in [("claude-opus-4-8로 설명해줘", "claude-opus-4-8"), ("claude-opus-4-8로 먼지 마스크 설명해줘", "claude-opus-4-8"),
                          ("claude-opus-4-8로 가지 말린 요리 설명해줘", "claude-opus-4-8"), ("use gpt-5.6-sol to stop the server", "gpt-5.6-sol"),
                          ("gpt-5.6-sol로 돌려. 코드는 고치지 마", "gpt-5.6-sol"), ("claude-opus-4-8로 리뷰해줘, 길게 쓰지는 말고", "claude-opus-4-8")] {
        let reading = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        try check(reading.intent.state == "resolved" && reading.intent.exactModel == model,
                  "S6-L60: \"\(text)\" still binds \(model) (\(reading.intent.state), \(String(describing: reading.reason)))")
    }
    for text in ["quit codex", "stop the claude process", "no longer needed: the codex log", "stop using this file"] {
        let reading = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        try check(reading.intent.state == "resolved" && reading.intent.allowedSurfaces.isEmpty,
                  "S6-L60: \"\(text)\" is no negated setting (\(reading.intent.state), \(String(describing: reading.reason)))")
    }
    // An effort phrase keeps its own rules (round 3b changes no effort reading).
    let effort = RoutingIntent.parseV2Explained("stop using max reasoning", knownModelIDs: known)
    try check(effort.intent.state == "resolved" && effort.intent.requireNativeCeiling,
              "S6-L60: an effort phrase is not read by the new target forms (\(effort.intent.state), \(String(describing: effort.reason)))")
}

// MARK: S6-L61 — exclusion phrasings (grid lists 1 and 5a): refused; the excluded id never binds, nor its family

private let fix3bList1 = [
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
private let fix3bList5a = [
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

private func runFix3bExclusions(check: (Bool, String) throws -> Void) throws {
    var refused = 0, total = 0
    for (list, rows) in [("1", fix3bList1), ("5a", fix3bList5a)] {
        for row in rows {
            for id in fix3bIDs {
                let correction = row.replacingOccurrences(of: "{ID}", with: id).replacingOccurrences(of: "{UPPER}", with: id.uppercased())
                let outcome = try fix3bCorrection(fix3bTask(id), correction)
                total += 1
                // Refused: nothing runs, so neither the excluded id nor its family binds; the sentence names the id.
                if let sentence = outcome.refusal, sentence.contains(id) { refused += 1 }
                else { try check(false, "S6-L61 list \(list): \"\(correction)\" after a \(id) task is refused, naming the id (\(outcome))") }
            }
        }
    }
    try check(fix3bList1.count == 34 && fix3bList5a.count == 39 && total == 292 && refused == total,
              "S6-L61: every exclusion phrasing of lists 1 and 5a is refused for every id (\(refused) of \(total))")
    // The same phrasings after a task of ANOTHER id of that family: the family's current model never binds either.
    for row in fix3bList1 + fix3bList5a {
        let correction = row.replacingOccurrences(of: "{ID}", with: "claude-opus-4-8").replacingOccurrences(of: "{UPPER}", with: "CLAUDE-OPUS-4-8")
        let outcome = try fix3bCorrection("claude-opus-4-7로 이 함수 리뷰해줘", correction)
        try check(outcome.refusal != nil, "S6-L61: \"\(correction)\" after a claude-opus-4-7 task binds nothing: not the original, not opus (\(outcome))")
    }
    // The excluded-only sentence. Round 3c (S6-L66): it names the id and the cue.
    let korean = try fix3bCorrection(fix3bTask("gpt-5.6-sol"), "그게 아니라 gpt-5.6-sol은 쓰지 마")
    let english = try fix3bCorrection(fix3bTask("gpt-5.6-sol"), "Actually, do not use gpt-5.6-sol.")
    try check(korean == .refused(fix3cCueSentence(["gpt-5.6-sol"], "지 마", korean: true)) &&
              english == .refused(fix3cCueSentence(["gpt-5.6-sol"], "do not", korean: false)),
              "S6-L61: an excluded id is named, with the cue (\(korean) / \(english))")
    // Through the real Core: before the fix this correction ran gpt-5.6-sol again; now nothing is built at all.
    var built = false
    do { _ = try S3.bound(S3.legacy(fix3bFollow(fix3bTask("gpt-5.6-sol"), ["그게 아니라 gpt-5.6-sol은 쓰지 마"]))); built = true } catch BB.Failure.intentUnresolved {}
    try check(!built, "S6-L61: \"그게 아니라 gpt-5.6-sol은 쓰지 마\" builds no catalog: gpt-5.6-sol cannot run again")
}

// MARK: S6-L61 — exclusion with a replacement (grid list 5b): binds the replacement or is refused

private func runFix3bReplacements(check: (Bool, String) throws -> Void) throws {
    // (row, whether the replacement binds; else the row is refused)
    let rows: [(String, Bool)] = [
        // Round 3c (S6-L66): no exclusion with a replacement is a template; all are refused ("X 말고 Y로" binds Y is 6c).
        ("그게 아니라 {ID} 말고 {B}로 해줘", false), ("그게 아니라 {ID}은 쓰지 말고 {B}로 해줘", false), ("그게 아니라 {ID} 대신 {B}로 해줘", false),
        ("그게 아니라 {ID}에서 {B}로 바꿔줘", false), ("그게 아니라 {ID}로 하지 말고 {B}로 해줘", false), ("그게 아니라 {ID}가 아니라 {B}로 해줘", false),
        ("Actually, not {ID}, use {B}.", false), ("Actually, use {B} instead of {ID}.", false), ("Actually, switch from {ID} to {B}.", false),
        ("Actually, replace {ID} with {B}.", false), ("Actually, stop using {ID} and use {B}.", false), ("Actually, use {B}, not {ID}.", false),
    ]
    let pairs = [("claude-opus-4-8", "claude-opus-4-7"), ("gpt-5.6-sol", "gpt-5.5"), ("claude-opus-4-8", "gpt-5.5")]
    for (row, binds) in rows {
        for (id, replacement) in pairs {
            let correction = row.replacingOccurrences(of: "{ID}", with: id).replacingOccurrences(of: "{B}", with: replacement)
            let outcome = try fix3bCorrection(fix3bTask(id), correction)
            // The invariant: the replacement binds, or the correction is refused; never the excluded id or its family.
            try check(outcome == .exact(replacement) || outcome.refusal != nil,
                      "S6-L61 list 5b: \"\(correction)\" binds \(replacement) or is refused; never \(id) or its family (\(outcome))")
            try check(binds ? outcome == .exact(replacement) : (outcome.refusal.map { $0.contains(id) || $0.contains(replacement) } ?? false),
                      "S6-L61 list 5b: \"\(correction)\" \(binds ? "binds \(replacement)" : "is refused, naming an id") (\(outcome))")
        }
    }
    // "X 말고 Y로" is refused (binding Y there is release 6c). Round 3c (S6-L66): the sentence names both and the cue.
    let refused = try fix3bCorrection(fix3bTask("claude-opus-4-8"), "그게 아니라 claude-opus-4-8 말고 claude-opus-4-7로 해줘")
    try check(refused == .refused(fix3cCueSentence(["claude-opus-4-8", "claude-opus-4-7"], "말고", korean: true)),
              "S6-L61: \"X 말고 Y로\" is refused, naming both and the cue (\(refused))")
    // Round 3c (S6-L66): the template binds the replacement through the real Core, never the excluded id.
    let bound = try S3.bound(S3.legacy(fix3bFollow(fix3bTask("claude-opus-4-8"), ["그게 아니라 claude-opus-4-7로 해줘"])))
    try check(bound.models == ["claude-opus-4-7"] && bound.route == "anthropic_shared/claude-opus-4-7/max",
              "S6-L61: \"Y로 해줘\" binds Y through Core (\(bound.route))")
    // A replacement that the same words exclude by its provider or its family is refused.
    for correction in ["그게 아니라 opus는 쓰지 말고 claude-opus-4-7로 해줘", "그게 아니라 클로드는 쓰지 말고 claude-opus-4-7로 해줘",
                       "Actually, don't use codex. Use gpt-5.5."] {
        let outcome = try fix3bCorrection(fix3bTask("claude-opus-4-8"), correction, preference: "auto")
        try check(outcome.refusal != nil, "S6-L61: \"\(correction)\" names a model its own words exclude: refused (\(outcome))")
    }
    // Round 3c (S6-L66): excluding one model while naming another is no template: refused, naming both.
    let other = try fix3bCorrection(fix3bTask("claude-opus-4-8"), "그게 아니라 claude-opus-4-8은 빼고 claude-opus-4-7로 해줘")
    try check(other == .refused(fix3cCueSentence(["claude-opus-4-8", "claude-opus-4-7"], "빼", korean: true)),
              "S6-L61: an exclusion with a replacement is refused, naming both (\(other))")
    // An exclusion beside the binding ("X로 해줘. Not Y.") is refused. Round 3c: the sentence names both and the cue.
    let beside = try fix3bCorrection(fix3bTask("claude-opus-4-8"), "그게 아니라 claude-opus-4-7로 해줘. Not claude-opus-4-8.")
    try check(beside == .refused(fix3cCueSentence(["claude-opus-4-7", "claude-opus-4-8"], "not", korean: true)),
              "S6-L61: an exclusion beside the binding is refused, naming both and the cue (\(beside))")
}

// MARK: S6-L61 — coordinated ids (grid list 5c): refused

private func runFix3bCoordinated(check: (Bool, String) throws -> Void) throws {
    let rows = ["그게 아니라 {A}랑 {B}로 해줘", "그게 아니라 {A}이랑 {B}로 해줘", "그게 아니라 {A}와 {B}로 해줘", "그게 아니라 {A}, {B}로 해줘",
                "그게 아니라 {A}나 {B}로 해줘", "그게 아니라 {A} 아니면 {B}로 해줘", "그게 아니라 {A}로 하고 {B}로도 해줘",
                "그게 아니라 {A}로 해줘. {B}로도 해줘", "Actually, use {A} and {B}.", "Actually, use {A} or {B}.", "Actually, run it on {A} and {B}.",
                "Actually, use {A}, then {B}.", "Actually, use {A} and use {B}."]
    let first = "claude-opus-4-7", second = "gpt-5.5"
    for row in rows {
        let correction = row.replacingOccurrences(of: "{A}", with: first).replacingOccurrences(of: "{B}", with: second)
        let outcome = try fix3bCorrection("claude-opus-4-8로 이 함수 리뷰해줘", correction)
        try check(outcome.refusal.map { $0.contains(first) && $0.contains(second) } == true,
                  "S6-L61 list 5c: \"\(correction)\" is refused, naming both ids (\(outcome))")
    }
    let sentence = try fix3bCorrection("claude-opus-4-8로 이 함수 리뷰해줘", "Actually, use claude-opus-4-7 and gpt-5.5.")
    // Round 3c (S6-L66): the sentence for several routing words.
    try check(sentence == .refused("The correction contains 'claude-opus-4-7', 'gpt-5.5', so it is not certain which model it asks for. To choose the model, send only the one to use, for example 'use <model>'; if they are only text, put them in quotes."),
              "S6-L61: two ids are refused with the sentence that says how to name one (\(sentence))")
}

// MARK: S6-L61 — positive correction shapes (grid lists 3b and 5h): the named id binds, or the sentence

private func runFix3bPositiveShapes(check: (Bool, String) throws -> Void) throws {
    let original = "claude-opus-4-8로 이 함수 리뷰해줘"
    // List 3b: (correction, the id it names, whether it binds).
    // Round 3c (S6-L66): "X 모델로 해줘", "X 써" and "switch to X" are templates: they bind.
    let list3b: [(String, String, Bool)] = [
        ("그게 아니라 gpt-5.5로 해줘", "gpt-5.5", true), ("그게 아니라 gpt-5.5 모델로 해줘", "gpt-5.5", true),
        ("그게 아니라 gpt-5.5를 써줘", "gpt-5.5", false), ("그게 아니라 gpt-5.5 써", "gpt-5.5", true),
        ("그게 아니라 gpt-5.5가 낫겠어", "gpt-5.5", false), ("Actually, switch to gpt-5.5.", "gpt-5.5", true),
        ("Actually, I want gpt-5.5.", "gpt-5.5", false), ("Actually, gpt-5.5 instead.", "gpt-5.5", false),
        ("Actually, make it gpt-5.5.", "gpt-5.5", false), ("Actually, gpt-5.5 please.", "gpt-5.5", false),
        ("그게 아니라 claude-opus-4-7 모델로 해줘", "claude-opus-4-7", true), ("그게 아니라 claude-sonnet-5를 써줘", "claude-sonnet-5", false),
        ("Actually, switch to claude-opus-4-7.", "claude-opus-4-7", true), ("그게 아니라 claude-opus-4-7로 해줘", "claude-opus-4-7", true),
    ]
    for (correction, id, binds) in list3b {
        let outcome = try fix3bCorrection(original, correction)
        // The invariant: the named id binds, or the sentence names it and says how to say it. Never the original's
        // id, never the named id's family, never no constraint.
        try check(outcome == .exact(id) || (outcome.refusal.map { fix3bSaysHow($0, id) } ?? false),
                  "S6-L61 list 3b: \"\(correction)\" binds \(id) or is refused with the sentence (\(outcome))")
        try check((outcome == .exact(id)) == binds, "S6-L61 list 3b: \"\(correction)\" \(binds ? "binds" : "does not bind") \(id) (\(outcome))")
    }
    let two = try fix3bCorrection(original, "그게 아니라 claude-opus-4-7이랑 gpt-5.5로 해줘")
    let unregistered = try fix3bCorrection(original, "그게 아니라 gpt-9-nova로 해줘")
    try check(two.refusal.map { $0.contains("claude-opus-4-7") && $0.contains("gpt-5.5") } == true &&
              unregistered.refusal?.hasPrefix("gpt-9-nova는 OS-1에 등록된 모델이 아니야.") == true,
              "S6-L61 list 3b: two ids and an unregistered id are refused, named (\(two) / \(unregistered))")
    // An unregistered id in no directive shape is named too, with the way to mark it as text.
    let shapeless = try fix3bCorrection(original, "그게 아니라 gpt-9-nova 모델로 해줘")
    try check(shapeless.refusal?.hasPrefix("gpt-9-nova는 OS-1에 등록된 모델이 아니야.") == true && shapeless.refusal?.contains("따옴표") == true,
              "S6-L61: an unregistered id in no directive shape is refused, named (\(shapeless))")
    // The sentence for one id in no template. Round 3c (S6-L66): the decision's sentence; the former examples are templates now.
    let korean = try fix3bCorrection(original, "그게 아니라 gpt-5.5를 써줘")
    let english = try fix3bCorrection(original, "Actually, I want gpt-5.5.")
    try check(korean == .refused("고쳐 말한 문장에 'gpt-5.5'이(가) 있어서 모델을 바꾸라는 말인지 확실하지 않아. 모델을 바꾸려면 'gpt-5.5로 해줘'처럼 그 말만 보내 주고, 내용일 뿐이면 'gpt-5.5'를 따옴표로 감싸 줘.") &&
              english == .refused("The correction contains 'gpt-5.5', so it is not certain that it asks to change the model. To change the model, send only 'use gpt-5.5'; if it is only text, put 'gpt-5.5' in quotes."),
              "S6-L61: an id in no directive shape is refused with the sentence that says how to say it (\(korean) / \(english))")

    // List 5h: the templates over the four ids; the task names another id.
    // Round 3c (S6-L66): "{ID} 모델로 해줘", "{ID} 써" and "switch to {ID}" are templates.
    let list5h: [(String, Bool)] = [
        ("그게 아니라 {ID}로 해줘", true), ("그게 아니라 {ID} 모델로 해줘", true), ("그게 아니라 {ID}를 써줘", false), ("그게 아니라 {ID} 써", true),
        ("그게 아니라 {ID}가 낫겠어", false), ("그게 아니라 {ID} 써줘", true), ("Actually, use {ID}.", true), ("Actually, switch to {ID}.", true),
        ("Actually, I want {ID}.", false), ("Actually, {ID} instead.", false), ("Actually, make it {ID}.", false), ("Actually, {ID} please.", false),
    ]
    var bound = 0, sentences = 0
    for (row, binds) in list5h {
        for id in fix3bIDs {
            let task = fix3bTask(id.hasPrefix("gpt-") ? "claude-opus-4-8" : "gpt-5.5")
            let correction = row.replacingOccurrences(of: "{ID}", with: id)
            let outcome = try fix3bCorrection(task, correction)
            if outcome == .exact(id), binds { bound += 1 }
            else if let sentence = outcome.refusal, fix3bSaysHow(sentence, id), !binds { sentences += 1 }
            else { try check(false, "S6-L61 list 5h: \"\(correction)\" \(binds ? "binds \(id)" : "is refused with the sentence") (\(outcome))") }
        }
    }
    try check(bound == 24 && sentences == 24,
              "S6-L61 list 5h: every positive shape binds the named id or is refused with the sentence (\(bound) bind, \(sentences) sentences)")
    // The named id binds through the real Core; a shape v2 does not read runs nothing (never the original's id).
    let core = try S3.bound(S3.legacy(fix3bFollow(fix3bTask("gpt-5.6-sol"), ["그게 아니라 claude-opus-4-7 써줘"])))
    try check(core.models == ["claude-opus-4-7"] && core.route == "anthropic_shared/claude-opus-4-7/max",
              "S6-L61: a positive correction shape binds its id through Core (\(core.route))")
    // Round 3c (S6-L66): "X 모델로 해줘" is a template now; a shape that is none still builds nothing.
    var built = false
    do { _ = try S3.bound(S3.legacy(fix3bFollow(original, ["그게 아니라 gpt-5.5를 써줘"]))); built = true } catch BB.Failure.intentUnresolved {}
    try check(!built, "S6-L61: \"그게 아니라 gpt-5.5를 써줘\" builds no catalog: claude-opus-4-8 cannot run again")
}

// MARK: S6-L61 — data (grid list 4): a quoted id is data; an unquoted id in a correction is refused

private func runFix3bData(check: (Bool, String) throws -> Void) throws {
    let original = "claude-opus-4-8로 이 함수 리뷰해줘", kept = Fix3bOutcome.exact("claude-opus-4-8")
    // The original's exact id stays: no model word, a quoted id, a family word that is only a noun.
    for correction in ["그게 아니라 더 짧게 해줘", "그게 아니라 \"claude-opus-4-7\" 문자열만 지워줘", "그게 아니라 \"gpt-6.2-sol\" 문자열을 문서에서 지워줘",
                       "그게 아니라 `claude-opus-4-7` 표기를 고쳐줘",
                       "그게 아니라 ```\nmodel: claude-opus-4-7\n``` 블록을 지워줘", "그게 아니라 “gpt-5.5” 라는 글자를 지워줘"] {
        let outcome = try fix3bCorrection(original, correction)
        try check(outcome == kept, "S6-L61 list 4: \"\(correction.prefix(60))\" keeps the original's exact id (\(outcome))")
    }
    // An unquoted id in a correction is refused with the sentence (it says to quote an id that is only text). Round 3c
    // (S6-L66): an unquoted family word too ("Actually, fix the sonnet typo in the README." kept the original before).
    for (correction, id) in [("그게 아니라 README의 claude-opus-4-7 표기를 고쳐줘", "claude-opus-4-7"), ("Actually, fix the sonnet typo in the README.", "sonnet"),
                             ("Actually, rewrite it to compare claude-opus-4-7 and sonnet.", "claude-opus-4-7"),
                             ("Actually, also explain why gpt-5.5 is slower.", "gpt-5.5")] {
        let outcome = try fix3bCorrection(original, correction)
        try check(outcome.refusal.map { fix3bSaysHow($0, id) && ($0.contains("따옴표") || $0.contains("in quotes")) } == true,
                  "S6-L61 list 4: \"\(correction)\" is refused with the sentence (\(outcome))")
    }
    // A quoted id in a use directive is still a pin (as v2); an unclosed quote beside an id is refused.
    let pinned = try fix3bCorrection(original, "그게 아니라 'claude-opus-4-7'로 해줘")
    let unclosed = try fix3bCorrection(original, "그게 아니라 \"claude-opus-4-7 로 해줘")
    try check(pinned == .exact("claude-opus-4-7") && unclosed.refusal.map { $0.contains("따옴표") && $0.contains("claude-opus-4-7") } == true,
              "S6-L61 list 4: a quoted pin binds; an unclosed quote is refused (\(pinned) / \(unclosed))")
    // A quoted id that a negation governs is spoken of as excluded (not data).
    for correction in ["그게 아니라 \"claude-opus-4-8\"는 쓰지 마", "Actually, not \"claude-opus-4-8\".", "그게 아니라 'claude-opus-4-8' 말고 해줘"] {
        let outcome = try fix3bCorrection(original, correction)
        try check(outcome.refusal?.contains("claude-opus-4-8") == true, "S6-L61: \"\(correction)\" excludes the quoted id: refused (\(outcome))")
    }
    // Round 3c (S6-L66): an id-shaped token inside a path or a file name and a family word with a version that is a
    // title ("Fable 3", read as the id claude-fable-3 as v2 reads it) are routing words outside quotes: refused with the
    // sentence for an id this host does not have, which says to quote it (all three kept the original before).
    // Release 8b round 3 (R6): the particle follows the id's final sound (claude-fable-3은, the others 는).
    for (correction, word) in [("그게 아니라 notes/claude-opus-4-7.md 파일도 읽어줘", "claude-opus-4-7.md는"), ("그게 아니라 bench-gpt-5.5-results 폴더를 봐줘", "gpt-5.5-results는"),
                               ("그게 아니라 Fable 3 줄거리도 같이 요약해줘", "claude-fable-3은")] {
        let outcome = try fix3bCorrection(original, correction)
        try check(outcome.refusal.map { $0.hasPrefix("\(word) OS-1에 등록된 모델이 아니야.") && $0.contains("따옴표") } == true,
                  "S6-L61: \"\(correction)\" is refused, naming \(word) (\(outcome))")
    }
}

// MARK: S6-L61 — chains (grid list 5i): the excluded id never binds

private func runFix3bChains(check: (Bool, String) throws -> Void) throws {
    let opus = "claude-opus-4-8로 이 함수 리뷰해줘", shorter = "그게 아니라 더 짧게 해줘"
    let first = try fix3bCorrection(fix3bTask("gpt-5.6-sol"), "그게 아니라 gpt-5.6-sol은 쓰지 마", shorter)
    let second = try fix3bCorrection(opus, "그게 아니라 claude-opus-4-8 말고 opus로 해줘", shorter)
    let third = try fix3bCorrection(opus, "그게 아니라 claude-opus-4-8로 하지 말고 그냥 해줘", shorter)
    let fourth = try fix3bCorrection(opus, "그게 아니라 그냥 opus로 해줘", shorter)
    let fifth = try fix3bCorrection(opus, "그게 아니라 소네트로 해줘", "그게 아니라 claude-opus-4-7로 해줘")
    let sixth = try fix3bCorrection(opus, "그게 아니라 claude-opus-4-8은 쓰지 마", shorter)
    try check(first.refusal?.contains("gpt-5.6-sol") == true, "S6-L61 list 5i (1): the excluded gpt-5.6-sol never binds (\(first))")
    try check(second.refusal?.contains("claude-opus-4-8") == true, "S6-L61 list 5i (2): refused (\(second))")
    try check(third.refusal?.contains("claude-opus-4-8") == true, "S6-L61 list 5i (3): \"X로 하지 말고\" no longer binds X (\(third))")
    try check(fourth == .family("opus"), "S6-L61 list 5i (4): a family correction decides (\(fourth))")
    try check(fifth == .exact("claude-opus-4-7"), "S6-L61 list 5i (5): the latest exact id decides (\(fifth))")
    try check(sixth.refusal?.contains("claude-opus-4-8") == true, "S6-L61 list 5i (6): the excluded id never binds, nor its family (\(sixth))")
}

// MARK: S6-L61 — a route accounts for every id-shaped token (grid list 3a as route texts)

private func runFix3bRoutes(check: (Bool, String) throws -> Void) throws {
    func reading(_ surface: String, _ text: String) throws -> (BB.RouteExactReading, String) {
        let input = try S3.routeInput(text, [(surface, text)])
        return (BB.routeExactReading(input, route: 0), BB.routeUnresolvedMessage(input, route: 0))
    }
    // The shapes v2 reads still bind exactly.
    let binds: [(String, String, String, String?)] = [
        ("claude", "claude-opus-4-8로 설명해줘", "claude-opus-4-8", nil), ("claude", "claude-opus-4-8 써줘", "claude-opus-4-8", nil),
        ("claude", "opus 4.8로 설명해줘", "claude-opus-4-8", nil), ("claude", "claude-opus-4-8 max로 설명해줘", "claude-opus-4-8", "max"),
        ("claude", "claude-opus-4-8로 리즈닝 high로 설명해줘", "claude-opus-4-8", "high"), ("claude", "use claude-opus-4-8 to explain this", "claude-opus-4-8", nil),
        ("claude", "explain this using the claude-opus-4-8 model", "claude-opus-4-8", nil), ("codex", "gpt-5.6-sol로 설명해줘", "gpt-5.6-sol", nil),
        ("claude", "model: claude-opus-4-8 설명해줘", "claude-opus-4-8", nil),
    ]
    for (surface, text, model, effort) in binds {
        let route = try reading(surface, text)
        try check(route.0 == .exact(model: model, effort: effort), "S6-L61 routes: \"\(text)\" binds \(model) exactly (\(route.0))")
    }
    // An id in no directive shape, or only negated: the route is unavailable with the sentence, never its family word.
    let unavailable = ["claude-opus-4-8 모델로 설명해줘", "claude-opus-4-8을 써줘", "claude-opus-4-8 모델 써줘", "claude-opus-4-8 써서 설명해줘",
                       "opus 4.8 모델로 설명해줘", "claude-opus-4-8 리즈닝 high로 설명해줘", "explain this with claude-opus-4-8",
                       "모델은 claude-opus-4-8, 설명해줘", "claude-opus-4-8 말고 설명해줘", "claude-opus-4-8은 쓰지 말고 설명해줘",
                       "claude-opus-4-8로 하지 말고 설명해줘", "README의 claude-opus-4-8 표기를 고쳐줘",
                       // Round 3c (S6-L67): two targets and a cue: it bound claude-opus-4-8 before.
                       "claude-opus-4-7은 쓰지 말고 claude-opus-4-8로 설명해줘"]
    for text in unavailable {
        let route = try reading("claude", text)
        try check(route.0 == .unresolved && route.1.contains("claude-opus-4-8") && route.1.utf8.count <= 512 && !route.1.contains("\n"),
                  "S6-L61 routes: \"\(text)\" is unavailable with a sentence naming the id (\(route.0): \(route.1))")
    }
    let unregistered = try reading("claude", "claude-opus-9로 설명해줘"), two = try reading("claude", "claude-opus-4-8이랑 claude-opus-4-7로 설명해줘")
    try check(unregistered.0 == .unresolved && unregistered.1.hasPrefix("claude-opus-9는 OS-1에 등록된 모델이 아니야.") &&
              two.0 == .unresolved && two.1.contains("claude-opus-4-8") && two.1.contains("claude-opus-4-7"),
              "S6-L61 routes: an unregistered id and two ids are unavailable, named (\(unregistered.1) / \(two.1))")
    // A route with no id-shaped token keeps its own v1 words (S6-L26).
    for text in ["claude-code로 설명해줘", "opus로 설명해줘", "1+1", "\"claude-opus-4-8\" 문자열을 설명해줘"] {
        let route = try reading("claude", text)
        try check(route.0 == .none, "S6-L61 routes: \"\(text)\" names no id-shaped token: unchanged (\(route.0))")
    }
    // The sentence is in the catalog's language, and the route is taken out through Core: no model runs in its place.
    let text = "claude-opus-4-8 모델로 설명해줘"
    let korean = try S3.routeInput(text + " 그리고 1+1", [("claude", text), ("codex", "1+1")])
    let english = try S3.routeInput(text + " and 1+1", [("claude", text), ("codex", "1+1")], language: "en")
    // Round 3c (S6-L67): the route sentence.
    let sentence = "이 경로의 지시에 'claude-opus-4-8'이(가) 있어서 그 모델로 실행하라는 말인지 확실하지 않아서 이 경로는 실행하지 않았어. 그 모델로 실행하려면 'claude-opus-4-8로 해줘'처럼 그 말만 적어 주고, 내용일 뿐이면 'claude-opus-4-8'를 따옴표로 감싸 줘."
    let run = try S3.routeRun(korean), best = try S3.routeRun(korean, bestEffort: true)
    try check(BB.routeUnresolvedMessage(korean, route: 0) == sentence &&
              BB.routeUnresolvedMessage(english, route: 0) == "This route's instruction contains 'claude-opus-4-8', so it is not certain that it asks to run on it, and this route was not run. To run on it, write only 'use claude-opus-4-8'; if it is only text, put 'claude-opus-4-8' in quotes." &&
              run.words.first == "effort=null model_family=null unavailable=" + sentence,
              "S6-L61 routes: the unavailable route carries the sentence in the catalog's language (\(run.words.first ?? "nil"))")
    // Before the fix this route read the family word opus and ran Opus 5.5. Now the real runtime holds the test with
    // the sentence; in best effort it skips that route with the sentence and runs the other one. No Claude model runs.
    try check(run.state == "held" && run.error == "explicit_route_surface_unavailable:claude:" + sentence && run.dispatched.isEmpty,
              "S6-L61 routes: the real runtime holds the route test with the sentence (\(run.state), \(run.error ?? "nil"), \(run.dispatched))")
    try check(best.skipped == [["claude", text, sentence]] && !best.dispatched.isEmpty && best.dispatched.allSatisfy { $0.hasPrefix("requested-2:codex:") },
              "S6-L61 routes: in best effort Core skips that route with the sentence and runs the other route only " +
              "(\(best.state), skipped \(best.skipped), dispatched \(best.dispatched))")
}

// MARK: S6-L62 — one provider recogniser, with negation (grid lists 2 and 5f)

/// The App's recogniser as it was at snapshot 146652e0 (OS1App.swift:48-90), kept here to show that every positive
/// form it accepted keeps its result.
private func fix3bFormerAppRecogniser(_ request: String) -> String? {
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

private func runFix3bProviders(check: (Bool, String) throws -> Void) throws {
    let afterCodex = "gpt-5.6-sol로 돌려. 이 문서 요약해", afterClaude = "claude-opus-4-8로 이 함수 리뷰해줘"
    // Lists 2 and 5f: every positive phrasing. (correction, the provider it asks for, whether it leaves the task on that
    // provider with no model constraint). Round 3c (S6-L66, S6-L70): only a provider template the App reads does; every
    // other phrasing is refused with the sentence (round 3b read all 48 as the provider).
    let positive: [(String, String, Bool)] = [
        ("그게 아니라 클로드로 해줘", "claude", true), ("그게 아니라 클로드가 해줘", "claude", false), ("그게 아니라 클로드 시켜", "claude", false),
        ("그게 아니라 클로드한테 시켜", "claude", true), ("그게 아니라 클로드한테 맡겨", "claude", true), ("그게 아니라 클로드 코드로 해줘", "claude", true),
        ("그게 아니라 클로드 코드 써", "claude", false), ("그게 아니라 클로드 써줘", "claude", false), ("그게 아니라 클로드를 써줘", "claude", false),
        ("그게 아니라 클로드에서 해줘", "claude", false), ("그게 아니라 클로드 쓰자", "claude", false), ("Actually, use claude.", "claude", true),
        ("Actually, let claude handle it.", "claude", false), ("Actually, ask claude to do it.", "claude", false), ("Actually, switch to claude.", "claude", false),
        ("Actually, claude should do this.", "claude", false), ("Actually, have claude do it.", "claude", false), ("Actually, claude instead.", "claude", false),
        ("Actually, use claude-code.", "claude", true),
        ("그게 아니라 코덱스로 해줘", "codex", true), ("그게 아니라 코덱스가 해줘", "codex", false), ("그게 아니라 코덱스 시켜", "codex", false),
        ("그게 아니라 코덱스한테 맡겨", "codex", true), ("그게 아니라 코덱스 써줘", "codex", false), ("그게 아니라 코덱스를 써줘", "codex", false),
        ("그게 아니라 코덱스 써", "codex", false), ("Actually, use codex.", "codex", true), ("Actually, have codex do it.", "codex", false),
        ("Actually, switch to codex.", "codex", false), ("Actually, codex instead.", "codex", false),
        // List 5f, second block.
        ("그게 아니라 클로드 코드한테 맡겨", "claude", true), ("그게 아니라 클로드에게 시켜줘", "claude", true), ("그게 아니라 코덱스 말고 클로드로 해줘", "claude", false),
        ("Actually, do it with claude.", "claude", false), ("Actually, claude, not codex.", "claude", false), ("Actually, run it on claude.", "claude", true),
        ("Actually, send it to claude.", "claude", false), ("그게 아니라 클로드 코드 써줘", "claude", false), ("그게 아니라 클로드로", "claude", false),
        ("그게 아니라 클로드 말고 코덱스로 해줘", "codex", false), ("Actually, send it to codex.", "codex", false), ("Actually, run it on codex.", "codex", true),
        ("그게 아니라 코덱스에서 돌려줘", "codex", false),
        // The forms round 3b added: "P(을/를) 써(줘) / 쓰자 / 사용해(줘)", "P에서 해(줘) / 돌려(줘)".
        ("그게 아니라 클로드를 사용해줘", "claude", false), ("그게 아니라 코덱스 사용해", "codex", false), ("그게 아니라 코덱스 쓰자", "codex", false),
        ("그게 아니라 코덱스에서 해줘", "codex", false), ("그게 아니라 클로드에서 돌려", "claude", false),
    ]
    var chosen = 0, refused = 0
    for (correction, provider, binds) in positive {
        // After an exact-id task of the other provider: never the original's id, never a sentence naming it.
        let original = provider == "claude" ? afterCodex : afterClaude, originalID = provider == "claude" ? "gpt-5.6-sol" : "claude-opus-4-8"
        let outcome = try fix3bCorrection(original, correction)
        if binds, ProviderRequest.directed(correction) == provider, outcome == .noConstraint { chosen += 1 }
        else if !binds, let sentence = outcome.refusal, !sentence.contains(originalID), !sentence.isEmpty { refused += 1 }
        else {
            try check(false, "S6-L62/S6-L66: \"\(correction)\" \(binds ? "leaves \(provider) with no model constraint" : "is refused with the sentence"); " +
                             "it never binds \(originalID) (App \(ProviderRequest.directed(correction) ?? "nil"), \(outcome))")
        }
    }
    try check(chosen == 13 && refused == positive.count - 13 && positive.count == 48,
              "S6-L66: of the 48 positive provider phrasings 13 templates the App reads set the provider, the others are refused (\(chosen) / \(refused))")
    // The provider set as the App sets it reaches Core: the Claude rows are offered, and one binds. Round 3c: a template
    // the App reads ("클로드를 써줘" was read in round 3b).
    let claude = try S3.bound(S3.legacy(fix3bFollow(afterCodex, ["그게 아니라 클로드로 해줘"]), preference: ProviderRequest.directed("그게 아니라 클로드로 해줘") ?? "auto"))
    try check(claude.route.hasPrefix("anthropic_shared/") && !claude.models.contains("gpt-5.6-sol"),
              "S6-L62: \"그게 아니라 클로드로 해줘\" after a gpt-5.6-sol task runs on Claude (\(claude.route))")
    // "chatgpt" is no provider OS-1 runs. Round 3c (S6-L66): refused with v2's sentence (round 3b left no constraint).
    let known = try S3.knownModelIDs()
    let chat = try fix3bCorrection(afterClaude, "그게 아니라 chatgpt로 해줘")
    try check(ProviderRequest.directed("그게 아니라 chatgpt로 해줘") == nil && chat == .refused(RoutingIntent.message(for: .unsupportedSurface, knownModelIDs: known, korean: true)),
              "S6-L62: chatgpt is not a provider request (\(chat))")

    // List 5f, first block: a negated provider is never chosen, and the correction is refused. Round 3c: the sentence
    // names the provider word (round 3b gave v2's sentence for a negation).
    let negated: [(String, String)] = [
        ("그게 아니라 클로드 말고 해줘", "claude"), ("그게 아니라 클로드 말고 다른 걸로 해줘", "claude"), ("그게 아니라 클로드는 쓰지 마", "claude"),
        ("그게 아니라 클로드는 쓰지 말고 해줘", "claude"), ("그게 아니라 클로드 쓰지 마", "claude"), ("Actually, don't use claude.", "claude"),
        ("Actually, not claude.", "claude"), ("Actually, stop using claude.", "claude"), ("Actually, use anything but claude.", "claude"),
        ("Actually, no claude.", "claude"), ("그게 아니라 코덱스 말고 해줘", "codex"), ("그게 아니라 코덱스는 쓰지 마", "codex"),
        ("그게 아니라 코덱스 쓰지 마", "codex"), ("Actually, don't use codex.", "codex"), ("Actually, not codex.", "codex"),
        ("Actually, stop using codex.", "codex"),
        ("그게 아니라 클로드한테 시키지 마", "claude"), ("그게 아니라 코덱스로 하지 말아줘", "codex"), ("Actually, claude should not do this.", "claude"),
        ("Actually, never use codex.", "codex"), ("그게 아니라 클로드 코드는 빼줘", "claude"),
    ]
    var excluded = 0
    for (correction, provider) in negated {
        let original = provider == "claude" ? afterClaude : afterCodex
        let outcome = try fix3bCorrection(original, correction)
        let word = provider == "claude" ? (correction.contains("클로드") ? "클로드" : "claude") : (correction.contains("코덱스") ? "코덱스" : "codex")
        // Never left on the excluded provider, never the original's id: nothing runs.
        if ProviderRequest.directed(correction) == nil, outcome.refusal?.contains(word) == true { excluded += 1 }
        else {
            try check(false, "S6-L62: \"\(correction)\" excludes \(provider): it is never chosen and the correction is refused naming it " +
                             "(App \(ProviderRequest.directed(correction) ?? "nil"), \(outcome))")
        }
    }
    try check(excluded == negated.count && negated.count == 21,
              "S6-L62: every negated provider phrasing is refused and never chooses the excluded provider (\(excluded) of \(negated.count))")
    // The three forms the App's own recogniser read as choosing Claude.
    try check(["그게 아니라 클로드 말고 해줘", "Actually, don't use claude.", "Actually, use anything but claude."].allSatisfy {
                  fix3bFormerAppRecogniser($0) == "claude" && ProviderRequest.directed($0) == nil },
              "S6-L62: \"클로드 말고 해줘\", \"don't use claude\" and \"use anything but claude\" no longer select Claude")
    // "No, use Claude." asks for Claude: a cue does not reach across a clause boundary.
    try check(ProviderRequest.directed("No, use Claude.") == "claude" && ProviderRequest.directed("아니, 코덱스로 해줘") == "codex" &&
              ProviderRequest.directed("코덱스 말고. 클로드로 해줘") == "claude",
              "S6-L62: a cue stays inside its clause")
    // A model id that starts with "claude-" is no provider request.
    try check(ProviderRequest.directed("Actually, not claude-opus-4-8.") == nil && ProviderRequest.directed("그게 아니라 claude-opus-4-8 말고 해줘") == nil &&
              ProviderRequest.directed("Actually, don't use claude-opus-4-8.") == nil,
              "S6-L62: a negated model id chooses no provider")

    // Round 3c (S6-L70): every text keeps the App's former result (its own self-test lists, and each template of its four
    // patterns per provider), except where the clause of the matched provider name has a cue: then none is chosen.
    let appAccepted = ["코덱스한테 말시켜봐", "코덱한테 이거 시켜", "코덱세한테 뭐 시켜봐", "1 더하기 1 코덱선트 시켜라니까", "코덱센트 시켜서 확인해",
                       "ask Codex to run the tests", "use Codex for this task", "클로드한테 레드팀 시켜", "클로즈한테 이거 시켜", "이거 클로더 코드로 해",
                       "ask Claude Code to review this", "use Claude for this task"]
    let appNone = ["코덱스 사용량과 클로드 사용량을 비교해줘", "이 PR 클로즈해줘", "이슈 클로즈 해줘", "포지션 클로즈해", "이 영상 h.264 코덱으로 인코딩해",
                   "코덱 설정 확인해", "Codex and Claude are both backends", "이 버그를 고치고 테스트해", "코덱스한테 시키지 말고 클로드한테 시켜"]
    var templates: [String] = []
    for name in ["코덱스", "코덱세", "코덱센트", "클로드", "클로더", "클로드 코드"] {
        for tail in ["한테 시켜", "에게 맡겨줘", "로 돌려", "으로 실행해", "가 해줘", " 뭐 시켜", " 시켜봐", " 부탁해", "한테 이 버그 고치라고 해", "로 이 문서 요약하게 해"] {
            templates.append(name + tail); templates.append("이건 " + name + tail + ". 그리고 테스트도 돌려")
        }
        for head in ["시켜줘 ", "이거 맡겨봐 ", "부탁 좀 할게 "] { templates.append(head + name) }
    }
    for name in ["codex", "claude", "claude code", "Claude-Code"] {
        for form in ["use {N}", "ask {N} to fix it", "route this to {N}", "send the task to {N}", "run it on {N}", "delegate this one to {N}",
                     "{N} should do it", "{N} can handle this", "let {N} run the tests", "have {N} execute it", "please use {N} for this task"] {
            templates.append(form.replacingOccurrences(of: "{N}", with: name))
        }
    }
    var kept = 0, former = 0, cued = 0
    for text in appAccepted + appNone + templates {
        let before = fix3bFormerAppRecogniser(text), after = ProviderRequest.directedExplained(text)
        if before != nil { former += 1 }
        if after.provider == before && after.mapped { kept += 1 }
        else if after.provider == nil, after.cue != nil, after.mapped { cued += 1 }
        else { try check(false, "S6-L70: \"\(text)\" keeps the App's result \(before ?? "nil") (now \(after))") }
    }
    try check(kept + cued == appAccepted.count + appNone.count + templates.count && former >= 150 && cued == 1 &&
              appAccepted.allSatisfy { ProviderRequest.directed($0) == fix3bFormerAppRecogniser($0) } &&
              appNone.allSatisfy { ProviderRequest.directed($0) == nil },
              "S6-L70: every positive form the App's recogniser accepted keeps its result (\(kept) texts kept, \(cued) with a cue, \(former) positive before)")
}

// MARK: S6-L63 — only negated family words, a superlative, a change with no target (grid list 5e)

private func runFix3bFamilyWords(check: (Bool, String) throws -> Void) throws {
    let original = "claude-opus-4-8로 이 함수 리뷰해줘"
    // List 5e, in its order. The original's id never binds. Round 3c (S6-L66): every row but the two templates is
    // refused with the sentence (nil); "opus 말고 소네트로" kept the legacy family and "opus 4.7 모델로" was refused in 3b.
    let expected: [(String, Fix3bOutcome?)] = [
        ("그게 아니라 opus는 쓰지 마", nil), ("그게 아니라 opus 말고 해줘", nil),
        ("그게 아니라 opus 말고 소네트로 해줘", nil), ("그게 아니라 오퍼스 말고 해줘", nil),
        ("Actually, not opus.", nil), ("Actually, don't use opus.", nil),
        ("그게 아니라 제일 좋은 모델로 해줘", nil), ("그게 아니라 가장 좋은 모델로 해줘", nil),
        ("Actually, use the strongest model.", nil), ("Actually, use the best model.", nil),
        ("그게 아니라 클로드 말고 gpt-5.5로 해줘", nil), ("그게 아니라 클로드로 하되 claude-opus-4-8은 쓰지 마", nil),
        ("그게 아니라 opus 4.8은 쓰지 마", nil), ("그게 아니라 opus 4.8 말고 해줘", nil), ("그게 아니라 오퍼스 4.8로 하지 말고 해줘", nil),
        ("Actually, not opus 4.8.", nil), ("그게 아니라 opus 4.7로 해줘", .exact("claude-opus-4-7")), ("그게 아니라 opus 4.7 모델로 해줘", .exact("claude-opus-4-7")),
    ]
    for (correction, outcome) in expected {
        let actual = try fix3bCorrection(original, correction, preference: "auto")
        try check(actual != .exact("claude-opus-4-8") && actual != .noConstraint && (outcome.map { $0 == actual } ?? (actual.refusal != nil)),
                  "S6-L63 list 5e: \"\(correction)\" never binds the original's id (\(actual))")
    }
    // The negated version-qualified names are refused naming the model they exclude and the cue; one that names no
    // registered model names the id it reads as. Round 3c (S6-L66): the cue sentence.
    let named = try fix3bCorrection(original, "그게 아니라 opus 4.8은 쓰지 마")
    let unregistered = try fix3bCorrection(original, "그게 아니라 opus 9.9는 쓰지 마")
    try check(named == .refused(fix3cCueSentence(["claude-opus-4-8"], "지 마", korean: true)) &&
              unregistered == .refused(fix3cCueSentence(["claude-opus-9-9"], "지 마", korean: true)),
              "S6-L63: a negated version-qualified name is refused, naming it and the cue (\(named) / \(unregistered))")
    // Superlatives ask which model. Round 3c (S6-L66): also a question about one ("가장 좋은 모델이 뭔지", kept in 3b).
    for correction in ["그게 아니라 최고 모델로 해줘", "그게 아니라 제일 똑똑한 모델 써줘", "Actually, the best model.", "Actually, use the most capable model.",
                       "그게 아니라 가장 좋은 모델이 뭔지도 알려줘", "그게 아니라 제일 좋은 모델로 해줘", "Actually, use the best model."] {
        let actual = try fix3bCorrection(original, correction)
        try check(actual.refusal.map { $0.contains("어떤 모델") || $0.contains("which model") } == true, "S6-L63: \"\(correction)\" is refused, asking which model (\(actual))")
    }
    // A change with no target: an "another model" phrase asks which model, after any task (round 3c; 3b refused it only
    // after a task that named a model); "다른 걸로", "something else" name no model and leave the original (R3B-6).
    for correction in ["그게 아니라 다른 모델로 해줘", "그게 아니라 모델 바꿔줘", "Actually, use another model.", "Actually, a different model please.",
                       "Actually, try a cheaper model."] {
        for task in [original, "opus로 이 함수 리뷰해줘", "이 함수 리뷰해줘"] {
            let actual = try fix3bCorrection(task, correction)
            try check(actual.refusal.map { $0.contains("어떤 모델") || $0.contains("which model") } == true, "S6-L63: \"\(correction)\" after \"\(task)\" asks which model (\(actual))")
        }
    }
    for correction in ["그게 아니라 다른 걸로 해줘", "Actually, something else.", "Actually, use something else."] {
        let actual = try fix3bCorrection(original, correction)
        try check(actual == .exact("claude-opus-4-8"), "S6-L63: \"\(correction)\" names no model: the original decides (\(actual))")
    }
    // A negated family beside a positive one is no template: refused (round 3b kept the legacy family); a positive family
    // template decides.
    let both = try fix3bCorrection(original, "Actually, not opus, use sonnet.")
    let alone = try fix3bCorrection(original, "그게 아니라 그냥 opus로 해줘")
    try check(both == .refused(fix3cCueSentence(["opus", "sonnet"], "not", korean: false)) && alone == .family("opus"),
              "S6-L63: a family template decides; a negated family beside one is refused (\(both) / \(alone))")
    // A negated family word and a provider asked for: refused, naming both and the cue.
    let mixed = try fix3bCorrection(original, "그게 아니라 opus 말고 클로드로 해줘")
    try check(mixed == .refused(fix3cCueSentence(["opus", "클로드"], "말고", korean: true)), "S6-L63: a negated family word is not skipped beside a provider word (\(mixed))")
}

// MARK: S6-L64 — the product words accept exactly a space or a hyphen

private func runFix3bProductWords(check: (Bool, String) throws -> Void) throws {
    let known = try S3.knownModelIDs()
    func surfaces(_ text: String) -> (state: String, surfaces: [String], reason: RoutingIntent.UnresolvedReason?) {
        let reading = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        return (reading.intent.state, reading.intent.allowedSurfaces, reading.reason)
    }
    for text in ["claude code로 이 버그 고쳐줘", "claude-code로 이 버그 고쳐줘", "use claude code to fix the failing test", "use claude-code to fix the failing test"] {
        let reading = surfaces(text)
        try check(reading.state == "resolved" && reading.surfaces == ["claude", "claude-chat"], "S6-L64: \"\(text)\" names Claude (\(reading))")
    }
    for text in ["gpt chat으로 요약해줘", "gptchat으로 요약해줘", "gpt-chat으로 요약해줘"] {
        let reading = surfaces(text)
        try check(reading.state == "unresolved" && reading.reason == .unsupportedSurface, "S6-L64: \"\(text)\" names the ChatGPT surface (\(reading))")
    }
    // A spaced hyphen holds neither word: read as before S6-L46 ("claude" alone, then other words; "gpt - chat": nothing).
    for (text, base) in [("claude - code로 이 버그 고쳐줘", "claude 다음 code로 이 버그 고쳐줘"), ("use claude - code to fix the failing test", "use claude then code to fix the failing test"),
                         ("claude -code로 고쳐줘", "claude 다음 code로 고쳐줘"), ("claude- code로 고쳐줘", "claude 다음 code로 고쳐줘")] {
        let reading = surfaces(text), plain = surfaces(base)
        try check(reading.state == plain.state && reading.surfaces == plain.surfaces && reading.reason == plain.reason,
                  "S6-L64: \"\(text)\" is not the product word (\(reading); \"\(base)\": \(plain))")
    }
    for text in ["gpt - chat으로 요약해줘", "gpt -chat으로 요약해줘", "gpt- chat으로 요약해줘"] {
        let reading = surfaces(text)
        try check(reading.state == "resolved" && reading.surfaces.isEmpty && reading.reason == nil, "S6-L64: \"\(text)\" is not the product word (\(reading))")
    }
    // The ids beside the product words are unchanged.
    let spark = RoutingIntent.parseV2Explained("gpt-5.3-codex-spark로 돌려", knownModelIDs: known)
    try check(spark.intent.exactModel == "gpt-5.3-codex-spark" && RoutingIntent.parseV2Explained("claude-code-5로 돌려", knownModelIDs: known).reason ==
              .unregisteredModel(id: "claude-code-5", family: nil), "S6-L64: ids that only start like a product word stay ids")
}

// MARK: Unchanged: fresh requests keep S6-L27 and the legacy family reading

private func runFix3bUnchanged(check: (Bool, String) throws -> Void) throws {
    // A fresh request (no correction), on a tile or on Auto: an id outside v2's setting shapes is not accounted for
    // (pasted text often contains ids): the legacy reading, as before round 3b.
    for text in ["claude-opus-4-8 모델로 설명해줘", "claude-opus-4-8은 쓰지 말고 설명해줘", "README의 claude-opus-4-7 표기를 고쳐줘",
                 "explain this with claude-opus-4-8", "compare claude-opus-4-7 and gpt-5.5 pricing", "opus 4.7 모델로 설명해줘", "다른 모델로 해줘",
                 "제일 좋은 모델로 해줘", "opus는 쓰지 마", "클로드는 쓰지 마"] {
        for preference in ["auto", "claude"] {
            let input = try S3.legacy(text, preference: preference)
            let reading = BB.v1Reading(input)
            try check(reading.exact == .none && reading.intent == RoutingIntent.parse(text),
                      "unchanged: the fresh request \"\(text)\" (\(preference)) keeps the legacy reading (\(reading))")
        }
    }
    // The original request of a continuation is read the same way: only correction segments account for their words.
    for (original, family) in [("claude-opus-4-8 모델로 설명해줘", "opus"), ("claude-sonnet-5를 써줘", "sonnet")] {
        let outcome = try fix3bCorrection(original, "그게 아니라 더 짧게 해줘")
        try check(outcome == .family(family), "unchanged: the original \"\(original)\" keeps its legacy family word under a correction (\(outcome))")
    }
    let paste = "이 로그 요약해줘: claude-opus-4-7 latency=3s, gpt-5.5 latency=2s, README의 gpt-9-nova 표기"
    let pasted = try fix3bCorrection(paste, "그게 아니라 더 짧게 해줘"), alone = try fix3bOutcome(S3.legacy(paste))
    try check(pasted == alone && pasted.refusal == nil, "unchanged: ids pasted in the original request refuse nothing (\(pasted); alone: \(alone))")
    // S6-L27 on a fresh request still binds an id in a setting, holds one out of scope and refuses what v2 refuses.
    let tile = try S3.legacy("claude-opus-4-8로 설명해줘", preference: "claude"), outside = try S3.legacy("gpt-5.6-sol로 설명해줘", preference: "claude")
    let negated = try S3.legacy("claude-opus-4-8 말고 opus로 설명해줘", preference: "claude")
    try check(BB.v1ExactReading(tile) == .exact("claude-opus-4-8") && BB.v1ExactReading(outside) == .outOfScope("gpt-5.6-sol") &&
              BB.v1ExactReading(negated) == .none,
              "unchanged: S6-L27 on a fresh request (\(BB.v1ExactReading(tile)), \(BB.v1ExactReading(outside)), \(BB.v1ExactReading(negated)))")
    // Effort corrections are release 6c: a correction that speaks only of an effort is read as before (grid list 5d).
    // Round 3c (S6-L68): unless it has a cue: "max 말고 해줘" is refused (it ran at max before).
    for (correction, effort) in [("그게 아니라 max 말고 해줘", nil), ("그게 아니라 리즈닝 high로 해줘", "high"), ("Actually, reasoning: low", "low"),
                                 ("Actually, lower the reasoning.", "max")] as [(String, String?)] {
        let input = try S3.legacy(fix3bFollow("claude-opus-4-8 max로 리뷰해줘", [correction]))
        let reading = BB.v1Reading(input)
        let refused: Bool = { if case .refused = reading.exact { return true }; return false }()
        try check(effort.map { reading.intent == RoutingIntent(effort: $0, exactModel: "claude-opus-4-8") } ?? refused,
                  "unchanged: the effort correction \"\(correction)\" (\(reading))")
    }
}
