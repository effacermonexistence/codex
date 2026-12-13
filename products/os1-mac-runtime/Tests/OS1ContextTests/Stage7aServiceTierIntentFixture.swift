import CryptoKit
import Foundation
import OS1Context

/// Release 7a phase 1 (design DESIGN-7A §3 and §8.1 T-N1..T-N5; lead decisions S7-L2, S7-L5, S7-L11, S7-L12,
/// S7-L15): the zero-model speed reader `ServiceTierIntent`, with only the reader and the existing parsers.
/// - T-N1 the must-select table of §3.3 (tier and the exact `intentText`);
/// - T-N2 the never-select table of §3.4 (no tier, `intentText` is the request) and stage 6a's 95,850-phrase
///   I-4 grid (regenerated here from `stage6-20261122/impl-6a/i4/grid2.py`; its sha is pinned) through the reader:
///   identity for every phrase with no lexeme, the phrases with a lexeme listed with their class;
/// - T-N3 property 1 of §3.1 over a generated grid (models x efforts x tier phrases x particles, both languages):
///   the model and effort reading of `intentText` equals the reading of the sentence written without the tier;
/// - T-N4 refusals T1-T5, negation, the four values of S7-L2, the corrections table of §3.6 and the carry rule;
/// - T-N5 "울트라" inside "울트라패스트" is no longer read as effort Ultra (and is, by the legacy reader, today).
/// Not wired into the builder or the host in phase 1. No provider, model or network call.
func runStage7aServiceTierIntentFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage7aServiceTierIntentFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("T-N1 must select", runFix7aMustSelect),
        ("T-N2 never select and the I-4 grid", runFix7aNeverSelect),
        ("T-N3 property 1 grid", runFix7aPropertyGrid),
        ("T-N4 refusals, negation, four values, corrections, carry", runFix7aRefusalsAndCorrections),
        ("T-N5 ultra inside ultrafast", runFix7aUltra),
        ("S7-L16 S1 follows the model reader", runFix7aS1Coupling),
        ("7b S7-L38 mentions run as if the speed words were not there", runFix7bMentions),
        ("7b S7-L39..S7-L42 setting clauses still decide", runFix7bSettingClauses),
        ("7b S7-L43 every advised wording selects", runFix7bAdvice),
        ("7b S7-L45 T2 names the speeds", runFix7bTwoTiers),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage7aServiceTierIntentFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Release 7a phase 1 (ServiceTierIntent, the zero-model speed reader): \(checks) checks OK; model calls 0")
}

private typealias STI = ServiceTierIntent
/// The Codex and Claude ids of `Config/production.json` at 6ff1ab71 (stage 6a's `known-ids.json` plus the 6b
/// Claude legacy ids); a fixture never reads the installed config.
private let fix7aKnownIDs: Set<String> = [
    "claude-fable-5-1", "claude-fable-5-2", "claude-haiku-4-5-20251001", "claude-haiku-5-5", "claude-opus-5-5",
    "claude-sonnet-5-5", "gpt-5.3-codex-spark", "gpt-5.4", "gpt-5.4-mini", "gpt-5.5", "gpt-5.6-luna", "gpt-5.6-sol",
    "gpt-5.6-terra", "gpt-6-astra", "gpt-6-luna", "gpt-6-sol", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6.2-astra",
    "gpt-6.2-sol", "gpt-daybreak-blue-latest", "claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7",
    "claude-opus-4-6", "claude-sonnet-5", "claude-sonnet-4-6",
]
private func fix7aRead(_ text: String) -> STI.Reading { STI.read(text, knownModelIDs: fix7aKnownIDs) }
private func fix7aShown(_ reading: STI.Reading) -> String {
    "tier=\(reading.tier ?? "nil") refusal=\(reading.refusal?.rawValue ?? "nil") text=\(reading.intentText.debugDescription)"
}
/// The model and effort reading of the existing readers (v2 and legacy), for property 1.
private func fix7aModelReading(_ text: String) -> String {
    let v2 = RoutingIntent.parseV2(text, knownModelIDs: fix7aKnownIDs)
    let v1 = RoutingIntent.parse(text)
    return "v2 \(v2.exactModel ?? "-")/\(v2.modelFamily ?? "-")/\(v2.effort ?? "-")/\(v2.state) v1 \(v1.exactModel ?? "-")/\(v1.modelFamily ?? "-")/\(v1.effort ?? "-")"
}

private func runFix7aMustSelect(_ check: (Bool, String) throws -> Void) throws {
    let cases: [(String, String, String)] = [
        ("gpt-6-astra fast로 돌려. 리즈닝 low.", "priority", "gpt-6-astra로 돌려. 리즈닝 low."),
        ("아스트라 패스트로 이 함수 설명해줘", "priority", "아스트라로 이 함수 설명해줘"),
        ("astra high fast", "priority", "astra high"),
        ("astra fast high", "priority", "astra high"),
        ("패스트 모드로 해줘", "priority", "해줘"),
        ("fast mode로 돌려", "priority", "돌려"),
        ("use fast mode", "priority", ""),
        ("in fast mode, summarize this", "priority", "summarize this"),
        ("패스트 모드로 이 함수 설명해줘", "priority", "이 함수 설명해줘"),
        ("이거 패스트 모드로 해줘", "priority", "이거 해줘"),
        ("speed: fast", "priority", ""),
        ("service_tier=priority", "priority", ""),
        ("아스트라 페스트로", "priority", "아스트라로"),
        ("페스트 모드로 해줘", "priority", "해줘"),
        ("울트라패스트로 해줘", "ultrafast", "해줘"),
        ("use ultrafast", "ultrafast", ""),
        ("아스트라 울트라패스트로", "ultrafast", "아스트라로"),
        ("6.2 sol ultrafast로 돌려", "ultrafast", "6.2 sol로 돌려"),
        ("울트라 패스트 모드로 돌려", "ultrafast", "돌려"),
        ("ultra-fast mode로", "ultrafast", ""),
        ("울트라패스트로, 리즈닝 울트라", "ultrafast", "리즈닝 울트라"),
        // The removal rule of §3.1.
        ("패스트 모드로 아스트라로 돌려", "priority", "아스트라로 돌려"),
        ("use astra in fast mode", "priority", "use astra"),
        ("gpt-6.2-sol ultrafast로 이 버그 고쳐줘", "ultrafast", "gpt-6.2-sol로 이 버그 고쳐줘"),
        ("Fast Mode로 해줘", "priority", "해줘"),
    ]
    for (request, tier, text) in cases {
        let reading = fix7aRead(request)
        try check(reading.tier == tier && reading.refusal == nil && reading.intentText == text,
                  "must select \(request.debugDescription): \(fix7aShown(reading)), expected \(tier) \(text.debugDescription)")
    }
    // §3.1 property 1 on the table: the model reading of intentText is the reading of the sentence without the tier.
    for (request, _, text) in cases {
        try check(fix7aModelReading(fix7aRead(request).intentText) == fix7aModelReading(text), "property 1 \(request.debugDescription)")
    }
}

private func runFix7aNeverSelect(_ check: (Bool, String) throws -> Void) throws {
    let never = [
        "빨리 해줘", "빠르게 설명해줘", "빠른 답 줘", "얼른 해줘", "신속하게 처리해줘", "최대한 빨리", "금방 끝내줘",
        "quickly summarize this", "a quick check", "make it faster", "the fastest way", "asap please", "rapid review",
        "as fast as possible", "make it fast", "do this fast", "패스트하게 해줘", "패스트로 해줘", "fast model",
        "빠른 모델", "fast answer", "fast path", "빠른 모드로", "고속 모드로", "스피드 모드", "패스트푸드 추천해줘",
        "패스트트랙 일정", "패스트볼 연습", "FastAPI 서버 고쳐줘", "fastlane 설정", "fast-forward merge", "breakfast menu",
        "fast.ai course", "`fast mode`라는 문구를 찾아줘", "```\nuse fast mode\n```", "\"패스트 모드로\"라는 말이 들어간 문서",
        "패스트 모드가 뭐야?", "is ultrafast available on my plan?", "울트라패스트 요금 알려줘",
        "explain how codex behaves in fast mode", "Codex의 fast mode 문서 요약해줘", "write a note about ultrafast mode",
        "pytest를 fast mode로 돌려줘", "run the tests in fast mode", "패스트 모드로 동작하는 서버를 고쳐줘",
        "summarize this in fast mode", "/fast", "/ultrafast", "브렉퍼스트 메뉴", "fast mode 설정을 비교해줘",
        // Pinned by this fixture (design §3.3 S1 "selects only where the model binds"; the §3.3 table lists it as
        // selecting): "6.2 sol" alone is read as a setting by neither v2 nor the legacy reader, so the tier is not.
        "6.2 sol ultrafast",
    ]
    for request in never {
        let reading = fix7aRead(request)
        try check(reading.tier == nil && reading.refusal == nil && reading.intentText == request,
                  "never select \(request.debugDescription): \(fix7aShown(reading))")
    }
    // Identity is byte for byte, not up to normalisation: a decomposed (NFD) text with no lexeme is returned as is.
    let nfd = "아스트라로 이 함수 설명해줘".decomposedStringWithCanonicalMapping
    try check(fix7aRead(nfd).intentText.utf8.elementsEqual(nfd.utf8), "NFD identity")
    try check(STI.lexemes("FastAPI fastlane breakfast /fast 패스트푸드").isEmpty, "longer words are no lexemes")
    try check(STI.lexemes("ultra-fast, fast mode, 패스트, 울트라 패스트") == [.ultrafast, .fastMode, .fastWord, .ultrafastSpaced],
              "lexeme classes in order: \(STI.lexemes("ultra-fast, fast mode, 패스트, 울트라 패스트"))")

    // Stage 6a's I-4 grid (95,850 phrases), regenerated exactly; its sha over the UTF-8-sorted list is grid2.json's.
    let grid = fix7aI4Grid().phrases
    let sorted = grid.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
    let digest = SHA256.hash(data: Data(sorted.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    try check(grid.count == 95_850, "I-4 grid has \(grid.count) phrases, expected 95,850")
    try check(digest == "14080f55dd933f157b2fbb86102041a397bee7d48ed56c60b8eda910ed07b750", "I-4 grid sha \(digest)")
    var withLexeme: [String: Int] = [:], identity = 0
    for phrase in sorted {
        let classes = STI.lexemes(phrase)
        if classes.isEmpty {
            let reading = fix7aRead(phrase)
            try check(reading.tier == nil && reading.refusal == nil && reading.intentText.utf8.elementsEqual(phrase.utf8), "grid identity \(phrase.debugDescription)")
            identity += 1
        } else {
            for lexeme in classes { withLexeme[lexeme.rawValue, default: 0] += 1 }
        }
    }
    try check(identity + withLexeme.values.reduce(0, +) >= grid.count, "grid accounted")
    print("  I-4 grid through the reader: \(identity) phrases with no lexeme, all identity; with a lexeme: \(withLexeme.isEmpty ? "none" : withLexeme.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
}

/// `stage6-20261122/impl-6a/i4/grid2.py`, line for line.
private func fix7aI4Grid() -> (phrases: Set<String>, names: Set<String>) {
    let ids = ["claude-fable-5-1", "claude-fable-5-2", "claude-haiku-4-5-20251001", "claude-haiku-5-5", "claude-opus-5-5",
               "claude-sonnet-5-5", "gpt-5.3-codex-spark", "gpt-5.4", "gpt-5.4-mini", "gpt-5.5", "gpt-5.6-luna", "gpt-5.6-sol",
               "gpt-5.6-terra", "gpt-6-astra", "gpt-6-luna", "gpt-6-sol", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6.2-astra",
               "gpt-6.2-sol", "gpt-daybreak-blue-latest"]
    let famEN = ["fable", "opus", "sonnet", "haiku", "sol", "luna", "terra", "astra", "daybreak"]
    let famKO = ["페이블", "오퍼스", "오푸스", "소네트", "소넷", "하이쿠", "솔", "루나", "테라", "아스트라", "데이브레이크"]
    let versions = ["5", "5.1", "5.2", "5.5", "5.6", "6", "6.1", "6.2", "4.5", "4.6", "4.7", "4.8", "7"]
    let prefixes = ["", "gpt ", "gpt-", "claude ", "claude-", "클로드 ", "model ", "모델 "]
    let efforts = ["", " low", " medium", " high", " xhigh", " max", " ultra", " 최대", " 최소", " 맥스", " reasoning:max", " 리즈닝 최대"]
    let punct = ["", ".", "!", "?", ","]
    var names = Set(ids)
    for fam in famEN + famKO {
        names.insert(fam)
        for v in versions { names.formUnion(["\(fam) \(v)", "\(v) \(fam)", "\(fam)-\(v)", "\(fam)\(v)"]) }
    }
    for p in prefixes {
        for fam in famEN + famKO {
            names.insert(p + fam)
            for v in ["5", "5.6", "6", "6.1", "6.2", "5.5", "4.6", "5.1", "5.2"] { names.formUnion(["\(p)\(v) \(fam)", "\(p)\(fam) \(v)"]) }
        }
    }
    let legacy = ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-6-sol", "GPT-5.6 Sol", "GPT-5.6 Terra", "GPT-5.6 Luna", "GPT-6 Sol",
                  "5.6 sol", "5.6 솔", "5.6 terra", "5.6 테라", "5.6 luna", "5.6 루나", "6 sol", "6 솔", "gpt 5.6 sol", "gpt 5.6 솔",
                  "gpt 6 sol", "gpt 6 솔", "sol 5.6", "솔 5.6", "terra 5.6", "테라 5.6", "luna 5.6", "루나 5.6", "sol 6", "솔 6",
                  "gpt-daybreak-blue-latest", "daybreak", "데이브레이크", "daybreak blue", "claude-fable-5", "claude-opus-5", "claude-opus-4-8",
                  "claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-5", "claude-sonnet-4-6", "fable 5", "페이블 5", "opus 5", "오퍼스 5",
                  "opus 4.8", "오퍼스 4.8", "opus 4.7", "opus 4.6", "오퍼스 4.6", "sonnet 5", "소네트 5", "sonnet 4.6", "소네트 4.6", "haiku 4.5",
                  "하이쿠 4.5", "claude opus 4.6", "claude sonnet 5", "클로드 소네트 5", "클로드 오퍼스 4.6"]
    names.formUnion(legacy)
    let shapes = ["{x}", "use {x}", "use {x} for this", "run this on {x}", "run it with {x}", "switch to {x}", "{x}로 돌려", "{x}로 돌려줘",
                  "{x} 써줘", "{x}으로 실행해", "{x}로 설명해줘", "{x}한테 시켜", "please use {x} to answer", "what is {x}?", "{x} 장점이 뭐야?",
                  "explain {x} pricing", "{x} 말고 다른 걸로 해줘", "use {x} please"]
    func fill(_ shape: String, _ x: String) -> String { shape.replacingOccurrences(of: "{x}", with: x) }
    var phrases = Set<String>()
    for x in names { for s in shapes { phrases.insert(fill(s, x)) } }
    var base = Set(ids).union(famEN + famKO)
    for f in famEN + famKO { for v in versions { base.formUnion(["\(f) \(v)", "\(v) \(f)"]) } }
    for x in base.union(legacy) {
        for e in efforts { phrases.formUnion(["use \(x)\(e)", "\(x)\(e)로 돌려"]) }
        for p in punct { phrases.formUnion(["use \(x)\(p)", "\(x)로 돌려\(p)"]) }
    }
    for x in legacy { for s in shapes { for e in efforts { phrases.insert(fill(s, x) + e) } } }
    phrases.formUnion(["소네트 5편 써줘", "opus 3곡 추천해줘", "1.5 테라바이트", "테라 2개 주문해줘", "sol 6시에 알려줘", "2테라 디스크로 바꿔줘",
                       "astra 6월 일정", "10 테라 서버 견적", "아이폰 6.1 인치 화면", "디스크를 1.5 테라로 늘려줘", "외장하드 2테라로 바꿔줘",
                       "500 테라로 돌려", "3 opus로 돌려", "1.5 테라로", "5.6 테라바이트 디스크", "솔 5개 사줘", "루나 5.6 킬로그램", "luna 5.6 kg",
                       "소네트 5편이랑 오퍼스 3곡", "sol 5.6% 할인"])
    return (phrases, names)
}

private func runFix7aPropertyGrid(_ check: (Bool, String) throws -> Void) throws {
    let models = ["gpt-6-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-luna", "astra", "sol", "아스트라", "루나", "테라", "6.2 sol", "sol 6.2", "6.2 아스트라"]
    let efforts = ["", " high", " low", " max"]
    var s1Selected = 0, s1Unbound = 0, s2 = 0
    var changedSpellings = Set<String>()
    // S1: MODEL [EFFORT] TIER [particle] + task, and the English directive.
    for model in models {
        for effort in efforts {
            for (tierWord, tier) in [("fast", "priority"), ("패스트", "priority"), ("fast mode", "priority"), ("패스트 모드", "priority"),
                                     ("ultrafast", "ultrafast"), ("울트라패스트", "ultrafast"), ("ultra-fast", "ultrafast")] {
                for (shape, pair) in [("\(model)\(effort) \(tierWord)로 이거 해줘", "\(model)\(effort)로 이거 해줘"),
                                        ("\(model)\(effort) \(tierWord) 써줘", "\(model)\(effort) 써줘"),
                                        ("use \(model)\(effort) \(tierWord)", "use \(model)\(effort)"),
                                        ("use \(model) \(tierWord)\(effort) for this", "use \(model)\(effort) for this")].enumerated() {
                    let (with, without) = pair
                    let binds = STI.modelBinds(without, knownModelIDs: fix7aKnownIDs)
                    if binds != fix7aPreviousModelBinds(without) {
                        changedSpellings.insert("\((model + effort).debugDescription)/shape\(shape + 1)→\(binds)")
                    }
                    let reading = fix7aRead(with)
                    if reading.tier == tier {
                        s1Selected += 1
                        try check(reading.intentText == without && fix7aModelReading(reading.intentText) == fix7aModelReading(without),
                                  "S1 property 1 \(with.debugDescription): \(fix7aShown(reading))")
                    } else {
                        // S1 selects only where the model binds; otherwise the text is left alone (§3.3).
                        try check(reading.tier == nil && reading.refusal == nil && reading.intentText == with,
                                  "S1 unbound left alone \(with.debugDescription): \(fix7aShown(reading))")
                        try check(!STI.modelBinds(without, knownModelIDs: fix7aKnownIDs),
                                  "S1 left alone only when no reader binds \(without.debugDescription): \(fix7aModelReading(without))")
                        s1Unbound += 1
                    }
                }
            }
        }
    }
    // S2: the mode phrase heading the request, Korean and English.
    for model in models {
        for effort in efforts {
            for (phrase, tier) in [("패스트 모드", "priority"), ("fast mode", "priority"), ("페스트 모드", "priority"),
                                   ("울트라패스트", "ultrafast"), ("ultrafast", "ultrafast"), ("울트라 패스트 모드", "ultrafast")] {
                for (with, without) in [("\(phrase)로 \(model)\(effort)로 돌려", "\(model)\(effort)로 돌려"),
                                        ("in \(phrase), use \(model)\(effort)", "use \(model)\(effort)"),
                                        ("use \(phrase), \(model)\(effort)로 돌려", "\(model)\(effort)로 돌려")] {
                    let reading = fix7aRead(with)
                    try check(reading.tier == tier && reading.intentText == without &&
                              fix7aModelReading(reading.intentText) == fix7aModelReading(without),
                              "S2 property 1 \(with.debugDescription): \(fix7aShown(reading))")
                    s2 += 1
                }
            }
        }
    }
    print("  8t modelBinds delta T-N3: " + changedSpellings.sorted().joined(separator: ", "))
    try check(s1Selected > 0 && s2 > 0, "grid non-empty")
    print("  property 1 grid: S1 \(s1Selected) selected, \(s1Unbound) left alone (model does not bind); S2 \(s2) selected")
}

private func runFix7aRefusalsAndCorrections(_ check: (Bool, String) throws -> Void) throws {
    func expect(_ request: String, tier: String?, refusal: STI.Refusal?, text: String? = nil, _ label: String) throws {
        let reading = fix7aRead(request)
        try check(reading.tier == tier && reading.refusal == refusal && reading.intentText == (text ?? request),
                  "\(label) \(request.debugDescription): \(fix7aShown(reading))")
    }
    // T1-T5 (a refusal keeps the request as is).
    for request in ["가능하면 패스트 모드로 해줘", "if available use ultrafast", "가능하면 아스트라 패스트로 해줘", "if possible, use fast mode"] {
        try expect(request, tier: nil, refusal: .conditional, "T1")
    }
    for request in ["speed: fast, 울트라패스트로 해줘", "패스트 모드로, 울트라패스트로 돌려", "use fast mode, use ultrafast"] {
        try expect(request, tier: nil, refusal: .twoTiers, "T2")
    }
    for request in ["astra ultra fast로 해줘", "아스트라 울트라 패스트로", "gpt-6-astra ultra fast", "astra high ultra fast mode로 해줘"] {
        try expect(request, tier: nil, refusal: .ultraFastAfterModel, "T3")
    }
    for request in ["패스트 모드 켜줘", "항상 패스트로", "turn on fast mode", "from now on use fast mode", "울트라패스트 켜 줘",
                    "앞으로 패스트 모드로 해줘", "enable ultrafast", "always use fast mode"] {
        try expect(request, tier: nil, refusal: .standingSwitch, "T5")
    }
    for request in ["패스트 모드 꺼줘", "turn off fast mode", "from now on without fast mode", "disable fast mode"] {
        try expect(request, tier: nil, refusal: .standingSwitchOff, "T5 off")
    }
    try check(STI.message(.standingSwitch, korean: true).hasPrefix("OS-1에는 Fast·Ultrafast를 켜 두는 설정이 따로 없어."), "T5 KO sentence (S7-L5)")
    // Release 7b (S7-L43): the English examples name forms that select (the old "send the request with "not in fast mode""
    // named a form that reads none when it ends the request).
    try check(STI.message(.standingSwitchOff, korean: false).hasSuffix("start the request with \"Not in fast mode, …\"."), "T5 off EN example")
    for refusal in [STI.Refusal.conditional, .twoTiers, .ultraFastAfterModel, .unclearCorrection, .standingSwitch, .standingSwitchOff] {
        try check(STI.message(refusal, korean: true).contains("아무 모델도 실행하지 않았어") &&
                  STI.message(refusal, korean: false).localizedCaseInsensitiveContains("no model was run"), "T\(refusal) says nothing ran")
    }
    // A standing word does not refuse bare Fast without its particle, or a word that only contains 늘.
    // "오늘" is no standing word (and no filler of S2 either, so the phrase does not head its clause).
    try expect("오늘 패스트 모드로 해줘", tier: nil, refusal: nil, "오늘 is no standing word")
    try expect("always reply fast", tier: nil, refusal: nil, "bare fast with a standing word")

    // S7-L34 (lead, 2026-12-05): a bare Standard never selects, like a bare Fast (S7-L12); the request stays byte for
    // byte as it is (a named Standard is Codex-only, S7-L30, so a false positive would force Codex). Standard is named
    // only in the assignment forms (S3 below).
    for request in ["스탠다드로 이거 해줘", "스탠다드 모드로 이거 해줘", "스탠다드로 해줘", "표준으로 정리해줘", "표준 모드로 해줘",
                    "아스트라 스탠다드로 해줘", "in standard mode, summarize this", "use standard mode", "standard 모드로 해줘",
                    "summarize this in default mode", "use the standard library", "스탠다드 요금제 비교해줘"] {
        try expect(request, tier: nil, refusal: nil, "S7-L34 bare Standard")
    }
    // The four values (S7-L2): "default" from S3 and from a negated Fast; a negated Ultrafast reads none.
    for (request, text) in [("speed: standard", ""), ("speed=default", ""), ("속도: 표준", ""), ("스피드: 스탠다드", ""),
                            ("speed: standard, 이거 해줘", "이거 해줘")] {
        try expect(request, tier: "default", refusal: nil, text: text, "S3 standard")
    }
    for (request, text) in [("패스트 모드 말고 이거 해줘", "이거 해줘"), ("패스트 모드 빼고 해줘", "해줘"),
                            ("패스트 모드는 쓰지 마", ""), ("not in fast mode, summarize this", "summarize this"),
                            ("without fast mode", ""), ("no fast mode please", "please")] {
        try expect(request, tier: "default", refusal: nil, text: text, "negated Fast reads default")
    }
    for (request, text) in [("울트라패스트 말고 이거 해줘", "이거 해줘"), ("울트라패스트 빼고", ""), ("without ultrafast", "")] {
        try expect(request, tier: nil, refusal: nil, text: text, "negated Ultrafast reads none")
    }
    try expect("패스트 모드 말고 울트라패스트로 해줘", tier: "ultrafast", refusal: nil, text: "해줘", "a set beats a negation in one segment")

    // §3.6 corrections and the carry rule (L-5, S7-L11), with continuations as the host builds them.
    func follow(_ original: String, _ corrections: [String]) -> String {
        corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
    }
    let astraFast = "아스트라 패스트로 이거 해줘"
    let rows: [(String, [String], String?, STI.Refusal?)] = [
        (astraFast, ["아니 리즈닝 high로 다시"], "priority", nil),
        (astraFast, ["아니 테라로 해"], nil, nil),
        ("이거 해줘", ["패스트 모드로 다시"], "priority", nil),
        (astraFast, ["패스트 모드 빼고 다시"], "default", nil),
        ("이거 해줘", ["좀 패스트하게 다시"], nil, nil),
        // Release 8f (S8F-L12, S7-L38): this correction sets nothing in a setting clause (the reader cannot read it as
        // one), so it runs as if the speed words were not there; it was T4 before 8f.
        ("이거 해줘", ["패스트 모드 같은 걸로 좀"], nil, nil),
        // Release 8f (S8F-L12, S8F-L20): a correction that only mentions a speed runs without it while the thread stands
        // at no speed or Standard; on a Fast or Ultrafast thread it is refused with T4 as in 7b (unsure never keeps the
        // costly speed). A tier word glued to a particle ("울트라패스트가", "울트라패스트는") is no lexeme (hangulAfter), so
        // the rows use "울트라패스트 모드가" (review B S-5).
        ("이거 해줘", ["패스트 모드가 뭐야? 그것도 같이 설명해줘"], nil, nil),
        ("이거 해줘", ["울트라패스트 모드가 뭐야? 그것도 같이 알려줘"], nil, nil),
        ("이거 해줘", ["Actually, what does fast mode cost? Add that too"], nil, nil),
        (astraFast, ["울트라패스트 모드가 왜 거절돼? 그것도 알려줘"], nil, .unclearCorrection),
        ("use gpt-6-astra fast for this", ["Actually, why was ultrafast refused? Explain that too"], nil, .unclearCorrection),
        (astraFast, ["아니 테라로 해. 패스트 모드가 뭔지도 알려줘?"], nil, .unclearCorrection),
        ("이거 해줘", ["울트라패스트로 다시", "패스트 모드가 뭐야? 그것도 알려줘"], nil, .unclearCorrection),
        // A Standard thread (a read clear) and a mention: runs at Standard.
        (astraFast, ["패스트 모드 빼고 다시", "패스트 모드가 뭐야? 그것도 같이 설명해줘"], "default", nil),
        // A correction that sets a speed beside words it cannot read keeps T4.
        ("이거 해줘", ["패스트 모드로 리즈닝 high로 다시. 울트라패스트는 뭐야?"], nil, .unclearCorrection),
        // A correction that sets a speed in a setting clause and also mentions one in a question: T4 (unsure), never a
        // mention (mutant M12-2).
        ("이거 해줘", ["패스트 모드로 다시. 울트라패스트 모드가 뭐야?"], nil, .unclearCorrection),
        (astraFast, ["그리고 결과는 짧게 써줘"], "priority", nil),
        (astraFast, ["아니 클로드로 해"], nil, nil),
        ("이거 해줘", ["울트라패스트로 다시", "아니 리즈닝 high로"], "ultrafast", nil),
        ("이거 해줘", ["울트라패스트로 다시", "아니 루나로 해"], nil, nil),
        ("이거 해줘", ["울트라패스트로 다시", "울트라패스트 말고 다시"], nil, nil),
        ("이거 해줘", ["again in fast mode"], "priority", nil),
        ("이거 해줘", ["Actually, again without fast mode"], "default", nil),
        ("이거 해줘", ["패스트 모드로 리즈닝 high로 다시"], nil, .unclearCorrection),
        ("이거 해줘", ["패스트 모드 켜줘"], nil, .standingSwitch),
        // Release 8f (R2-5.7, review B SF-4): the standing speed stops at a newer correction naming a model (standing(before:))
        // and an unread correction naming a model clears the speed (the unread branch's model rule).
        ("울트라패스트로 이거 해줘", ["아니 루나로 해", "울트라패스트 모드가 뭐야? 그것도 알려줘"], nil, nil),
        ("울트라패스트로 이거 해줘", ["아니 루나로 해", "울트라패스트는 빼고 다시 해줘"], nil, nil),
        (astraFast, ["패스트 모드 빼고 다시", "아니 테라로 해. 패스트 모드가 뭔지도 알려줘?"], nil, nil),
    ]
    // Release 8f (S8F-L20, review B B-1): "drop the speed" corrections the reader cannot read. On a Fast or Ultrafast
    // thread: T4 or a read clear, never the costly speed; on a thread with no speed: no refusal and no costly speed.
    let dropTexts = ["패스트 모드 끄고 다시 해줘", "패스트 모드는 쓰지 말고 다시 해줘", "패스트 모드 안 쓰고 다시", "다시 해줘, 울트라패스트 빼고",
                     "Actually, redo it without fast mode", "Turn off fast mode and redo it"]
    for drop in dropTexts {
        for original in [astraFast, "울트라패스트로 이거 해줘", "use gpt-6-astra fast for this"] {
            let reading = fix7aRead(follow(original, [drop]))
            // A refusal (T4, or T5 for a switch sentence) runs nothing; a run is at no speed or Standard.
            try check(reading.refusal != nil || [nil, STI.standard].contains(reading.tier),
                      "S8F-L20 \(original.debugDescription) + \(drop.debugDescription): a refusal or a clear, never Fast/Ultrafast: \(fix7aShown(reading))")
        }
        let none = fix7aRead(follow("이거 해줘", [drop]))
        // R2-5.6: and it is not refused.
        try check([nil, STI.standard].contains(none.tier) && none.refusal == nil,
                  "S8F-L20 no speed + \(drop.debugDescription): runs with no costly speed and no refusal: \(fix7aShown(none))")
    }
    // Release 8f (S8F-L28, review B SF-3): a speed stem glued to a particle or quoted is read by no lexeme; in a correction on
    // a Fast or Ultrafast thread it is refused with T4, never the costly speed; on a thread with no speed it runs, no refusal.
    // Release 8f (S8F-L30 R3-2): the locative and comparative particles, a polite 요, and an unread Standard stem (no
    // positive Standard lexeme: "스탠다드로 다시 해줘" ran at Fast on a Fast thread before R3-2).
    let hiddenTexts = ["울트라패스트는 빼고 다시 해줘", "울트라패스트를 끄고 다시 해줘", "패스트는 빼고 다시 해줘", "“패스트 모드” 빼고 다시 해줘",
                       "울트라패스트에서 내려서 다시 해줘", "패스트하고 울트라 다 빼고 다시", "패스트보다 느려도 되니까 다시 해줘",
                       "패스트는요 빼 주세요", "울트라패스트엔 안 맞아, 다시 해줘",
                       "스탠다드로 다시 해줘", "스탠더드로 다시 해줘", "standard로 다시 해줘", "스탠다드 모드로 다시 해줘",
                       // Release 8f (S8F-L31 R4-2, the Codex review): a compound particle, a quoted Standard stem.
                       "패스트만은 쓰지 마", "패스트까지는 필요 없어, 다시 해줘", "울트라패스트조차도 빼고 다시",
                       "\"standard\"로 다시 해줘", "'스탠다드'로 다시 해줘", "`standard`로 다시 해줘", "“스탠다드” 모드로 다시 해줘"]
    for hidden in hiddenTexts {
        for original in [astraFast, "울트라패스트로 이거 해줘"] {
            let reading = fix7aRead(follow(original, [hidden]))
            try check(reading.refusal == .unclearCorrection && reading.tier == nil,
                      "S8F-L28 \(original.debugDescription) + \(hidden.debugDescription): T4: \(fix7aShown(reading))")
        }
        let none = fix7aRead(follow("이거 해줘", [hidden]))
        try check(none.tier == nil && none.refusal == nil,
                  "S8F-L28 no speed + \(hidden.debugDescription): runs, no speed, no refusal: \(fix7aShown(none))")
        // R3-2 (review R2 SF-5a): on a Standard thread (a read clear) it runs at Standard, no refusal.
        let standardThread = fix7aRead(follow(astraFast, ["패스트 모드 빼고 다시", hidden]))
        try check(standardThread.tier == STI.standard && standardThread.refusal == nil,
                  "S8F-L28 Standard thread + \(hidden.debugDescription): runs at Standard: \(fix7aShown(standardThread))")
    }
    // R3-2 (review R2 SF-5e): the model rule of the hidden-speed branch: on a Standard thread a correction naming a model with
    // a hidden speed stem clears the speed (the model's own default), as an unread one does.
    let hiddenModel = fix7aRead(follow(astraFast, ["패스트 모드 빼고 다시", "아니 테라로 해, 패스트는 빼고"]))
    try check(hiddenModel.tier == nil && hiddenModel.refusal == nil, "S8F-L28 Standard thread + a model and a hidden stem: no speed: \(fix7aShown(hiddenModel))")
    // Release 8f (S8F-L32): quoted content beside a speed word is not a speed name: on a Fast thread it runs at Fast, no
    // refusal; quotes holding exactly a speed name stay hidden (T4).
    for content in ["README의 \"standard library\" 표현 고쳐줘", "에러를 \"standard error로 출력\"으로 바꿔줘", "\"fast path\" 주석 지워줘"] {
        let reading = fix7aRead(follow(astraFast, [content]))
        try check(reading.refusal == nil && reading.tier == STI.fast,
                  "S8F-L32 \(content.debugDescription) on Fast: runs at Fast, no refusal: \(fix7aShown(reading))")
    }
    for name in ["\"standard\"로 다시 해줘", "\"standard\" 모드로 돌려", "'패스트'는 빼고", "\"fast\" 빼고 다시", "`패스트 모드` 빼고 다시"] {
        let reading = fix7aRead(follow(astraFast, [name]))
        try check(reading.refusal == .unclearCorrection && reading.tier == nil,
                  "S8F-L32 \(name.debugDescription) on Fast: T4: \(fix7aShown(reading))")
    }
    // Release 8f (S8F-L33): quoted or code CONTENT is content: on a Fast or Ultrafast thread these corrections run at the
    // standing speed with no refusal (as 7b); on a Standard or no-speed thread, no refusal either.
    let fence = "예제 코드 ```\nprint(\"standard\")\n```를 재정렬해줘."
    let contentTexts = ["\"make it fast\"를 번역해줘", "\"ISO standard\"로 표기를 바꿔줘", "\"C++ standard\"를 설명 추가해줘", "\"the standard\"는 빼줘",
                        "\"quick and fast\"를 지워", "\"Go fast\" 이 문구 지워줘", "\"Run fast\" 나 \"Run quick\" 중에 골라줘",
                        "\"패스트는 빠르다\" 문장 번역해줘", "문구를 \"team standard\"로 바꿔줘.", "인용문 \"standard로 기록됨\"의 오탈자만 고쳐줘.",
                        "예제 코드 `print(\"standard\")`를 재정렬해줘.", fence,
                        "\"그는 'standard'로 썼다\" 번역해줘",
                        // R5c: a span is a name only by its own delimiters; nested quote characters are content.
                        "문자열 리터럴 `\"standard\"`를 그대로 출력해줘.", "```\n\"standard\"\n```를 그대로 출력해줘.", "“\"fast\"” 라는 표기를 고쳐줘",
                        // R5d: invisible marks after the opening delimiter stay content; corner quotes; a prose quote over code.
                        "다음 토큰만 풀이해줘: `\u{0301}standard`", "\"\u{200D}fast\" 표기 고쳐", "「ISO standard」로 표기 바꿔줘",
                        "\"코드 `x`는 패스트는 아니다\"라는 문장 지워줘"]
    for content in contentTexts {
        for (original, tier) in [(astraFast, STI.fast), ("울트라패스트로 이거 해줘", STI.ultrafast)] {
            let reading = fix7aRead(follow(original, [content]))
            try check(reading.refusal == nil && reading.tier == tier,
                      "S8F-L33 \(content.debugDescription) on \(tier): runs at the standing speed, no refusal: \(fix7aShown(reading))")
        }
    }
    for content in contentTexts.prefix(3) + [fence] {
        let standardThread = fix7aRead(follow(astraFast, ["패스트 모드 빼고 다시", content]))
        try check(standardThread.refusal == nil && standardThread.tier == STI.standard,
                  "S8F-L33 \(content.debugDescription) on a Standard thread: \(fix7aShown(standardThread))")
        let none = fix7aRead(follow("이거 해줘", [content]))
        try check(none.refusal == nil && none.tier == nil, "S8F-L33 \(content.debugDescription) on a no-speed thread: \(fix7aShown(none))")
    }
    // Pins: refused (T4) exactly as at ce84f5c8 on a Fast and on an Ultrafast thread.
    for name in ["\"standard\"로 다시 해줘", "`standard`로 다시 해줘", "'standard'로 다시 해줘", "\"패스트\"는 빼고 다시 해줘",
                 "패스트는 \"빠른 길\" 말고 다시 해줘", "\"패스트는 빠르다\"는 지우고 패스트는 빼줘", "\"패스트는 빼고 다시 해줘",
                 "standard\"로 다시 해줘",
                 // R5b: an apostrophe pair opens no span (the closing quote is followed by a letter).
                 "'90s 느낌 유지하고 패스트는 빼고 it's ok", "'cause 패스트는 빼고, it's late", "rock 'n' roll 패스트는 빼",
                 // R5c: names by their own delimiters; every closing-quote match; straight single quotes open no span
                 // (the two single-quoted content texts are refused as at ce84f5c8: a known gap against 7b, 8g).
                 "“ 패스트 모드 ” 빼고 다시 해줘", "```\nfast\n``` 빼고 다시 해줘", "\"ISO standard\"는 두고 'standard'로 다시 해줘",
                 "'ISO standard'로 표기를 바꿔줘", "'패스트는 빠르다' 문장 번역해줘", "'90s 스타일로 만들되 패스트는 빼고 designers' notes도 반영해줘.",
                 "'fast'라는 단어 지워줘", "don't make it fast는 it's slow",
                 // R5d: code precedence (a quote character inside code pairs with nothing); a name for the exemption
                 // (lenient: U+0301 removed); an exact name in one quote, content in the other.
                 "머리의 `\"`는 보존하고 패스트는 빼줘. 꼬리에도 `\"`를 붙여줘.", "`\"` 다음에 \"standard\"로 다시 해줘",
                 "\"\u{0301}fast\" 빼고 다시 해줘", "\"fast\" 말고 \"패스트는 빠르다\"로 써줘"] {
        for original in [astraFast, "울트라패스트로 이거 해줘"] {
            let reading = fix7aRead(follow(original, [name]))
            try check(reading.refusal == .unclearCorrection && reading.tier == nil,
                      "S8F-L33 \(name.debugDescription) on \(original.debugDescription): T4 as at ce84f5c8: \(fix7aShown(reading))")
        }
    }
    // R5c: "fast-mode" in quotes (a hyphen: no exact name, no glued form) runs at the standing speed, as at ce84f5c8.
    let fastMode = fix7aRead(follow(astraFast, ["\"fast-mode\" 빼고 다시 해줘"]))
    try check(fastMode.refusal == nil && fastMode.tier == STI.fast, "S8F-L33 \"fast-mode\" on Fast: runs at Fast: \(fix7aShown(fastMode))")
    // R4-2: "패스트만은 쓰지 마" as a NEW request reads as in 7b (the hidden-speed rule is for corrections only; logged).
    FileHandle.standardError.write(Data("R4-2 new request 패스트만은 쓰지 마: \(fix7aShown(fix7aRead("패스트만은 쓰지 마")))\n".utf8))
    // "표준 속도로" is not a Standard stem of this rule (표준 is a common word): it reads as today (logged).
    for text in ["표준 속도로 다시 해줘"] {
        FileHandle.standardError.write(Data("R3-2 \(text) on Fast: \(fix7aShown(fix7aRead(follow(astraFast, [text]))))\n".utf8))
    }
    // The stem inside a longer word is not this rule's: on a Fast thread these run at Fast, as in 7b.
    for inside in ["패스트푸드 얘기는 빼고 다시 해줘", "breakfast 메뉴는 빼고 다시 해줘", "breakfast는 빼고 다시 해줘",
                   "브렉패스트는 빼고 다시 해줘", "패스트도넛은 빼고 다시 해줘"] {
        let reading = fix7aRead(follow(astraFast, [inside]))
        try check(reading.refusal == nil && reading.tier == STI.fast,
                  "S8F-L28 \(inside.debugDescription) on Fast: not refused by the glued-stem rule: \(fix7aShown(reading))")
    }
    for (original, corrections, tier, refusal) in rows {
        let request = follow(original, corrections)
        let reading = fix7aRead(request)
        try check(reading.tier == tier && reading.refusal == refusal,
                  "correction \(original.debugDescription) + \(corrections): tier=\(reading.tier ?? "nil") refusal=\(reading.refusal?.rawValue ?? "nil")")
        if refusal != nil { try check(reading.intentText == request, "a refused correction keeps the text") }
    }
    // A continuation is rewritten segment by segment and rebuilt with the same headers.
    let rewritten = fix7aRead(follow(astraFast, ["아니 리즈닝 high로 다시"])).intentText
    try check(rewritten == follow("아스트라로 이거 해줘", ["아니 리즈닝 high로 다시"]), "continuation rebuilt: \(rewritten.debugDescription)")
    let plain = follow("이거 해줘", ["아니 테라로 해"])
    try check(fix7aRead(plain).intentText == plain, "a continuation with no lexeme is identity")
}

private func runFix7aUltra(_ check: (Bool, String) throws -> Void) throws {
    // Before the change (the legacy lexicon reads 울트라 inside 울트라패스트 as effort Ultra):
    try check(RoutingIntent.parse("아스트라 울트라패스트로").effort == "ultra", "today 울트라패스트 reads effort Ultra (legacy)")
    let ultrafast = fix7aRead("아스트라 울트라패스트로")
    try check(ultrafast.tier == "ultrafast" && RoutingIntent.parse(ultrafast.intentText).effort == nil &&
              RoutingIntent.parseV2(ultrafast.intentText, knownModelIDs: fix7aKnownIDs).effort == nil,
              "아스트라 울트라패스트로 reads Ultrafast and no effort: \(fix7aShown(ultrafast))")
    let ultra = fix7aRead("아스트라 울트라로")
    try check(ultra.tier == nil && ultra.intentText == "아스트라 울트라로" && RoutingIntent.parse(ultra.intentText).effort == "ultra",
              "아스트라 울트라로 still reads effort Ultra")
    let both = fix7aRead("울트라패스트로, 리즈닝 울트라")
    try check(both.tier == "ultrafast" && RoutingIntent.parse(both.intentText).effort == "ultra", "Ultrafast and effort Ultra: \(fix7aShown(both))")
    for spelling in ["ultra fast mode로 돌려", "ultra-fast mode로 돌려", "울트라 패스트 모드로 돌려", "울트라페스트로 돌려", "얼트라패스트로 돌려"] {
        let reading = fix7aRead(spelling)
        try check(reading.tier == "ultrafast" && RoutingIntent.parse(reading.intentText).effort == nil, "no effort from \(spelling.debugDescription): \(fix7aShown(reading))")
    }
}

/// Before 8t, modelBinds was the union of v2 and unmasked legacy.
private func fix7aPreviousModelBinds(_ text: String) -> Bool {
    let v2 = RoutingIntent.parseV2(text, knownModelIDs: fix7aKnownIDs)
    let v1 = RoutingIntent.parse(text)
    return v2.exactModel != nil || v2.modelFamily != nil || v1.exactModel != nil || v1.modelFamily != nil
}

/// S7-L16: every S1 shape selects exactly when the production predicate on the stripped text admits it.
private func runFix7aS1Coupling(_ check: (Bool, String) throws -> Void) throws {
    let spellings = fix7aI4Grid().names.sorted()
    var boundCache: [String: Bool] = [:]
    var changedSpellings = Set<String>()
    func binds(_ text: String) -> Bool {
        if let known = boundCache[text] { return known }
        let bound = STI.modelBinds(text, knownModelIDs: fix7aKnownIDs)
        boundCache[text] = bound
        return bound
    }
    var readings = 0, selected = 0, leftAlone = 0
    var boundSpellings = Set<String>(), mismatches: [String] = []
    for x in spellings {
        for (tierWord, tier) in [("fast", "priority"), ("울트라패스트", "ultrafast")] {
            for (shape, pair) in [("\(x) \(tierWord)", x), ("\(x) \(tierWord)로 돌려", "\(x)로 돌려"),
                                    ("use \(x) \(tierWord)", "use \(x)"), ("\(x) \(tierWord)로 이거 해줘", "\(x)로 이거 해줘")].enumerated() {
                let (with, without) = pair
                let reading = fix7aRead(with)
                let bound = binds(without)
                if bound != fix7aPreviousModelBinds(without) { changedSpellings.insert("\(x.debugDescription)/shape\(shape + 1)→\(bound)") }
                readings += 1
                let ok = bound
                    ? reading.tier == tier && reading.refusal == nil && reading.intentText == without
                    : reading.tier == nil && reading.refusal == nil && reading.intentText == with
                if ok { if bound { selected += 1; boundSpellings.insert(x) } else { leftAlone += 1 } }
                else { mismatches.append("\(with.debugDescription) binds=\(bound) \(fix7aShown(reading))") }
            }
        }
    }
    print("  8t modelBinds delta S7-L16: " + changedSpellings.sorted().joined(separator: ", "))
    try check(mismatches.isEmpty && selected > 0 && leftAlone > 0,
              "S7-L16 coupling: \(mismatches.count) of \(readings) readings break 'S1 selects exactly when the model binds' " +
              "(selected \(selected), left alone \(leftAlone)); first: \(mismatches.prefix(12).joined(separator: " | "))")
    print("  S7-L16 coupling: \(spellings.count) model spellings (\(boundSpellings.count) bind in some shape), \(readings) readings: " +
          "\(selected) selected where the model binds, \(leftAlone) left alone where no reader binds, mismatches \(mismatches.count)")
}


// MARK: Release 7b (lead decisions S7-L38 to S7-L45 on the deep review of 7a)

/// S7-L38: a request that only mentions, describes, asks about or quotes a speed runs exactly as if the speed words were
/// not there: no selection, no refusal, every byte kept. The reviewer's texts (B-1, B-2, S-1, S-2, N-2, N-3) and
/// variations of them, Korean and English. A wrong Ultrafast reading is the costliest case: every Ultrafast mention is
/// here.
private func runFix7bMentions(_ check: (Bool, String) throws -> Void) throws {
    let texts = [
        // B-1: a standing word or a switch verb with a mention (T5 must not fire).
        "Ultrafast가 계속 거절돼. 원인 찾아줘", "왜 패스트 모드가 계속 안 켜져?", "앞으로 패스트 모드 관련 버그는 이 파일에 정리해줘",
        "Add a fast mode to the game that is always unlocked", "The parser should be ultra-fast and always stream results",
        "With fast mode on, the cache is skipped; check the code path", "Turn off fast mode in the build script and run it",
        "Fast mode should always be available in the settings screen; add it", "ultrafast lookup table for the router, by default enabled",
        "계속 울트라패스트가 거절되는 이유를 정리해줘", "항상 패스트 모드 관련 질문이 오면 이 문서를 참고해줘", "패스트 모드 켜는 방법 알려줘",
        "앞으로 계속 울트라패스트 관련 로그를 남겨줘", "Always benchmark the fast mode path before merging", "If fast mode is on, skip the cache",
        "Ultrafast keeps getting refused from now on, find out why", "울트라패스트 모드가 항상 꺼져 있어. 고쳐줘",
        // B-2: a condition or a description.
        "패스트 모드로 돌리면 테스트가 깨져. 원인 찾아줘", "패스트 모드로 돌리면 비용이 얼마나 드는지 정리해줘",
        "패스트 모드를 써서 빌드하면 에러가 나. 고쳐줘", "In fast mode, the renderer drops frames. Find out why.",
        "With fast mode enabled, the app crashes on launch. Fix it.", "Use fast mode for the webpack build",
        "fast mode: explain what Codex charges", "패스트 모드: 요금 설명해줘", "On ultrafast mode the timer drifts; investigate",
        "울트라패스트로 돌리면 비용이 몇 배인지 정리해줘", "울트라패스트로 쓰면 한도가 금방 끝나. 계산해줘", "패스트 모드로 테스트가 깨져. 원인 찾아줘",
        "In ultrafast mode the job queue stalls, see the logs", "ultrafast: what does it cost per turn, list it",
        "switch to fast mode in the benchmark harness and rerun", "울트라패스트 모드로 켜면 화면이 깨져. 고쳐줘",
        // S-1: a negated mention that is no leading setting clause.
        "Make the app work without fast mode", "패스트 모드 없이도 빠르게 동작하게 해줘", "no fast mode toggle in the UI; add one",
        "패스트 모드 말고 다른 방법 찾아줘", "Summarize this not in fast mode", "울트라패스트 없이도 되는지 확인해줘",
        "without ultrafast mode the tests time out; explain why",
        // S-2: an assignment in pasted text or not at the head.
        "Here is my config: speed: fast, retries: 3. Why does it fail", "보고서 표 정리해줘: 속도: 표준, 비용: 낮음",
        "speed=default in the sample config, explain it", "speed: fast와 speed: standard를 비교해줘",
        "config.yaml에 speed: ultrafast, timeout: 30 넣었는데 안 돼", "speed: ultrafast\nretries: 3\ntimeout: 30",
        "아래 설정 봐줘. speed: ultrafast로 되어 있어", "Summarize the doc where it says speed: fast",
        "이 표에서 speed: ultrafast 행만 남겨줘",
    ]
    for request in texts {
        let reading = fix7aRead(request)
        try check(reading.tier == nil && reading.refusal == nil && reading.intentText == request,
                  "S7-L38 mention \(request.debugDescription): \(fix7aShown(reading))")
    }
    // Every Korean/English base text above also with a model setting in front of a different sentence: still nothing.
    for request in texts.prefix(12) {
        let text = "gpt-6-astra로 돌려. " + request
        let reading = fix7aRead(text)
        try check(reading.tier == nil && reading.refusal == nil, "S7-L38 mention after a model sentence \(text.debugDescription): \(fix7aShown(reading))")
    }
}

/// S7-L39 to S7-L42 and N-2/N-3: the setting forms still decide.
private func runFix7bSettingClauses(_ check: (Bool, String) throws -> Void) throws {
    func expect(_ request: String, tier: String?, refusal: STI.Refusal?, text: String? = nil, _ label: String) throws {
        let reading = fix7aRead(request)
        try check(reading.tier == tier && reading.refusal == refusal && (text == nil || reading.intentText == text),
                  "\(label) \(request.debugDescription): \(fix7aShown(reading))")
    }
    // N-3: a condition counts only in the phrase's own sentence.
    try expect("빌드가 안 되면 알려줘. 패스트 모드로 이 함수 설명해줘", tier: "priority", refusal: nil,
               text: "빌드가 안 되면 알려줘. 이 함수 설명해줘", "N-3")
    try expect("가능하면 패스트 모드로 안녕이라고만 답해줘.", tier: nil, refusal: .conditional, "T1 (live N4)")
    // B-2: a setting clause with a directive, a bare verb, setting words or nothing after it.
    try expect("In fast mode, summarize this", tier: "priority", refusal: nil, text: "summarize this", "S2 head, directive")
    try expect("gpt-6-astra ultra reasoning, fast mode: summarize this", tier: "priority", refusal: nil, "S2 colon after a route setting")
    try expect("gpt-6-astra, ultra reasoning, in fast mode, summarize this", tier: "priority", refusal: nil, "S2 after settings")
    try expect("패스트 모드로. 이 함수 설명해줘", tier: "priority", refusal: nil, "S2 alone in its sentence")
    try expect("울트라패스트로 안녕이라고만 답해줘", tier: "ultrafast", refusal: nil, text: "안녕이라고만 답해줘", "S2 Ultrafast")
    // B-1: T5 only in a setting clause addressed to the route.
    for request in ["앞으로 계속 패스트 모드로 해줘", "always use fast mode from now on", "From now on, use fast mode", "앞으로 패스트 모드 켜 둬",
                    "항상 울트라패스트로 돌려줘", "use ultrafast from now on"] {
        try expect(request, tier: nil, refusal: .standingSwitch, "T5 (S7-L39)")
    }
    for request in ["앞으로 패스트 모드 말고 해줘", "앞으로 패스트 모드 꺼 둬", "Turn off fast mode", "from now on, not in fast mode"] {
        try expect(request, tier: nil, refusal: .standingSwitchOff, "T5 off (S7-L39)")
    }
    // A standing word that governs the task, not the route: the speed selects for this request only.
    try expect("패스트 모드로 항상 결과를 짧게 써줘", tier: "priority", refusal: nil, "a standing word on the task")
    // S-1: a negation clears as the leading setting clause, also after settings.
    try expect("패스트 모드 말고 이거 요약해줘", tier: "default", refusal: nil, text: "이거 요약해줘", "S-1 lead")
    try expect("Not in fast mode, summarize this", tier: "default", refusal: nil, text: "summarize this", "S-1 lead EN")
    try expect("아스트라로, 패스트 모드 빼고 이거 요약해줘", tier: "default", refusal: nil, "S-1 after a model setting")
    // S-2: an assignment at the head, with route keys beside it.
    try expect("speed: standard, 이거 요약해줘", tier: "default", refusal: nil, text: "이거 요약해줘", "S-2 head")
    try expect("speed: fast, effort: high, summarize this", tier: "priority", refusal: nil, "S-2 with a route key")
    try expect("아스트라로 speed: ultrafast, 이거 요약해줘", tier: "ultrafast", refusal: nil, "S-2 after a model setting")
    // N-2: T3 only where the model binds without the phrase.
    try expect("astra ultra fast로 해줘", tier: nil, refusal: .ultraFastAfterModel, "T3 bound")
    try expect("use ultrafast to compute 1+1", tier: "ultrafast", refusal: nil, text: "to compute 1+1", "S2 EN with 'to'")
}

/// S7-L43: every wording a refusal sentence tells the owner to send selects when sent (as 6d's example check does). The
/// wording is taken from the sentence itself, so a reworded sentence fails here until its example selects again.
private func runFix7bAdvice(_ check: (Bool, String) throws -> Void) throws {
    func follow(_ correction: String, original: String) -> String { ExecutionSteering.continuation(original: original, correction: correction) }
    // (refusal, Korean, the quoted wording, the request that sends it, the reading it must give)
    let rows: [(STI.Refusal, Bool, String, String, String?)] = [
        (.conditional, true, "패스트 모드로", "패스트 모드로 이 함수 설명해줘", "priority"),
        (.conditional, false, "In fast mode, …", "In fast mode, summarize this", "priority"),
        (.ultraFastAfterModel, true, "울트라패스트", "gpt-6-astra 울트라패스트로 이거 요약해줘", "ultrafast"),
        (.ultraFastAfterModel, true, "리즈닝 울트라, 패스트 모드", "gpt-6-astra 리즈닝 울트라, 패스트 모드로 이거 요약해줘", "priority"),
        (.ultraFastAfterModel, false, "ultrafast", "use gpt-6-astra ultrafast for this", "ultrafast"),
        (.ultraFastAfterModel, false, "ultra reasoning, in fast mode", "gpt-6-astra, ultra reasoning, in fast mode, summarize this", "priority"),
        (.unclearCorrection, true, "패스트 모드로 다시", follow("패스트 모드로 다시", original: "이거 해줘"), "priority"),
        (.unclearCorrection, true, "패스트 모드 빼고 다시", follow("패스트 모드 빼고 다시", original: "아스트라 패스트로 이거 해줘"), "default"),
        (.unclearCorrection, false, "again in fast mode", follow("again in fast mode", original: "이거 해줘"), "priority"),
        (.unclearCorrection, false, "again without fast mode", follow("again without fast mode", original: "use gpt-6-astra fast for this"), "default"),
        (.standingSwitch, true, "패스트 모드로 …", "패스트 모드로 이거 요약해줘", "priority"),
        (.standingSwitch, false, "In fast mode, …", "In fast mode, summarize this", "priority"),
        (.standingSwitchOff, true, "패스트 모드 말고 …", "패스트 모드 말고 이거 요약해줘", "default"),
        (.standingSwitchOff, false, "Not in fast mode, …", "Not in fast mode, summarize this", "default"),
    ]
    for (refusal, korean, wording, request, tier) in rows {
        try check(STI.message(refusal, korean: korean).contains("\"" + wording + "\""),
                  "S7-L43: the \(refusal) sentence (\(korean ? "ko" : "en")) advises \(wording.debugDescription)")
        let reading = fix7aRead(request)
        try check(reading.tier == tier && reading.refusal == nil,
                  "S7-L43: the advised \(wording.debugDescription) selects when sent: \(request.debugDescription) \(fix7aShown(reading))")
    }
    // Every refusal that advises a wording is covered (T2 advises none).
    let covered = Set(rows.map { "\($0.0)/\($0.1)" })
    for refusal in [STI.Refusal.conditional, .ultraFastAfterModel, .unclearCorrection, .standingSwitch, .standingSwitchOff] {
        for korean in [true, false] { try check(covered.contains("\(refusal)/\(korean)"), "S7-L43: \(refusal) \(korean) has a row") }
    }
}

/// S7-L45: the T2 sentence names the speeds that were named.
private func runFix7bTwoTiers(_ check: (Bool, String) throws -> Void) throws {
    let rows: [(String, STI.Refusal, String, String)] = [
        ("speed: fast, 울트라패스트로 해줘", .twoTiers, "Fast와 Ultrafast", "Both Fast and Ultrafast"),
        ("speed: standard, fast mode로 해줘", .twoTiersStandardFast, "Standard와 Fast", "Both Standard and Fast"),
        ("speed: standard, 울트라패스트로 해줘", .twoTiersStandardUltrafast, "Standard와 Ultrafast", "Both Standard and Ultrafast"),
        ("speed: standard, 패스트 모드로, 울트라패스트로 해줘", .threeTiers, "Standard, Fast, Ultrafast", "Standard, Fast and Ultrafast"),
    ]
    for (request, refusal, ko, en) in rows {
        let reading = fix7aRead(request)
        try check(reading.refusal == refusal && reading.tier == nil, "S7-L45 \(request.debugDescription): \(fix7aShown(reading))")
        try check(STI.message(refusal, korean: true).contains(ko) && STI.message(refusal, korean: false).contains(en) &&
                  STI.message(refusal, korean: true).contains("아무 모델도 실행하지 않았어") &&
                  STI.message(refusal, korean: false).contains("no model was run"), "S7-L45 \(refusal) sentences")
    }
}
