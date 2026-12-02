import Foundation
import OS1Context

/// Release 9b (stage9b/DESIGN-9B.md, lead rulings R1-R11 of 2026-12-02): the v2 reader reports the words it consumed for a
/// resolved directive, and the task text the local reader is given instead of the request. Commit 1 checks the reader's
/// side only (nothing calls `taskText` yet, so no catalog byte changes; the 8a, 9a and builder goldens prove that):
/// K1 the readings of the grid texts are those of the installed reader (7b914cc5 = cb827305); K2 a text with no directive,
/// a held or an unresolved one reports no span and has no task text; K3 an in-scope reading reports spans and its task
/// text reads no directive (or the request is read: R-a, a residue that still reads a directive, and R-c, nothing left);
/// K4 the grid texts' task texts byte for byte; R2 a task text is the text with deletions and single-space joins only;
/// R3 no source-map mismatch. The 8b reading matrix's 3,014 texts go through K2 and K3 too. With
/// OS1_FIXTURE_COLLECT_FAILURES=1 every failing check is listed. No provider, model or network call.
func runStage9bTaskTextFixtures() throws {
    var checks = 0, failed = 0
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage9bTaskTextFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [9b] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let production = stage8bProduction
    func code(_ text: String) -> String { stage8bCode(RoutingIntent.parseV2Explained(text, knownModelIDs: production)) }
    func constrained(_ code: String) -> Bool {
        !(code == "none" || code.hasPrefix("hold:") || code.hasPrefix("reason:") || code.hasPrefix("unregistered:") || code == "unresolved")
    }
    /// R2, exact: a space of the task text may match a source space or be a join; every other unit comes from the text, in
    /// order. Treating every task space as a join is never worse than matching it (a join consumes no source unit), so the
    /// check is: the task text's non-space units are a subsequence of the text's units.
    func fromText(_ task: String, _ text: String) -> Bool {
        var source = Array(text.utf16)[...]
        for unit in task.utf16 where unit != 0x20 {
            guard let index = source.firstIndex(of: unit) else { return false }
            source = source[(index + 1)...]
        }
        return true
    }
    var residueDirective: [String] = [], nothingLeft: [String] = [], mismatches: [String] = []
    /// K2 and K3 on one text; returns its task text.
    func property(_ label: String, _ text: String, known: Set<String>) throws -> String? {
        let directive = RoutingIntent.parseV2Directive(text, knownModelIDs: known)
        let reading = stage8bCode((directive.intent, directive.reason))
        let recorded = RoutingIntent.stage9bDirectiveSpans(text, knownModelIDs: known)
        try check(Set(recorded).count == recorded.count, "spans \(label): no reading reports two equal spans")
        let task = RoutingIntent.taskText(text, knownModelIDs: known)
        if directive.sourceMapMismatch { mismatches.append(label) }
        guard constrained(reading) else {
            try check(directive.spans == nil && task == nil && !directive.sourceMapMismatch, "K2 \(label): \(reading) reports no span, no task text")
            return nil
        }
        guard directive.intent.lawOwnerScope else {
            try check(task == nil, "K3 \(label): \(reading) is out of the owner scope: no task text")
            return nil
        }
        try check(directive.spans != nil, "K3 \(label): the in-scope reading \(reading) reports spans")
        guard let spans = directive.spans else { return nil }
        guard let task else {
            let removed = RoutingIntent.taskTextRemoving(text, ranges: spans)
            try check(removed != text, "K3 \(label): the spans remove something")
            if removed.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) { residueDirective.append(label) } else { nothingLeft.append(label) }
            return nil
        }
        try check(task != text && stage8bCode(RoutingIntent.parseV2Explained(task, knownModelIDs: known)) == "none",
                  "K3 \(label): the task text differs and reads no directive")
        try check(fromText(task, text), "R2 \(label): the task text is the text with deletions and single-space joins only")
        return task
    }

    // ---- K1, K2, K3, K4 on the grids (the design agent's synthetic texts).
    var compared = 0
    for row in stage9bGrid {
        try check(code(row.text) == row.code, "K1 \(row.id): the reading is the installed reader's (\(row.code))")
        let task = try property(row.id, row.text, known: production)
        if row.form == "rule-output" { try check(row.code == "none", "K4 \(row.id): a rule output reads no directive"); continue }
        if let expected = row.task, constrained(row.code), stage8bCode(RoutingIntent.parseV2Explained(row.text, knownModelIDs: production)) == row.code,
           RoutingIntent.parseV2(row.text, knownModelIDs: production).lawOwnerScope {
            compared += 1
            try check(task == expected, "K4 \(row.id): the task text is the rule's bytes")
        } else {
            try check(row.form != "p0" || task == nil, "K2 \(row.id): a base text has no task text")
            if !constrained(row.code) { try check(task == nil, "K2/K6 \(row.id): \(row.code) has no task text") }
        }
    }
    try check(compared >= 330, "K4: the grids' in-scope worded texts compared (\(compared))")

    // ---- K2 and K3 on the 8b reading matrix (synthetic texts), read with the production ids.
    for entry in stage8bMatrix { _ = try property("8b row \(entry.row)", entry.text, known: production) }
    try check(mismatches.isEmpty, "R3: no source-map mismatch (\(mismatches.prefix(20)))")
    print("Stage 9b R-a (residue still reads a directive: the request is read): \(residueDirective.count) \(residueDirective.prefix(40))")
    print("Stage 9b R-c (nothing left: the request is read): \(nothingLeft.count) \(nothingLeft.prefix(40))")

    // ---- The removal rule (section 2.4) on hand cases; ranges are UTF-16 offsets.
    func removing(_ text: String, _ words: [String]) -> String {
        let ns = text as NSString
        return RoutingIntent.taskTextRemoving(text, ranges: words.map { word in
            let range = ns.range(of: word); return range.location..<NSMaxRange(range)
        })
    }
    let cases: [(String, [String], String)] = [
        ("코덱스로 1+1 계산해줘", ["코덱스로"], "1+1 계산해줘"),
        ("뮤텍스 설명은 코덱스로 해줘", ["코덱스로"], "뮤텍스 설명은 해줘"),
        ("T.  둘째 문장. 코덱스로요", ["코덱스로요"], "T.  둘째 문장."),
        ("T? 코덱스로요", ["코덱스로요"], "T?"),
        ("A. 코덱스로. B", ["코덱스로"], "A. B"),
        ("A  B. 코덱스로 C\n", ["코덱스로"], "A  B. C\n"),
        ("T, 코덱스로", ["코덱스로"], "T"),
        ("x코덱스로y", ["코덱스로"], "x y"),
        ("코덱스로", ["코덱스로"], ""),
        ("Use Codex: what is 1+1?", ["Use Codex:"], "what is 1+1?"),
        ("abc", [], "abc"),
        ("😀 코덱스로 😀 계산해줘", ["코덱스로"], "😀 😀 계산해줘"),
        ("코덱스로 😀", ["코덱스로"], "😀"),
        ("계산해줘 😀 코덱스로", ["코덱스로"], "계산해줘 😀"),
    ]
    for (text, words, expected) in cases {
        try check(removing(text, words) == expected, "2.4 \(text) without \(words) -> \(expected) (\(removing(text, words)))")
    }
    try check(fromText("x y z", "x코덱스로y z") && fromText("x y", "x코덱스로y") && !fromText("x q", "x코덱스로y") &&
              !fromText("yx", "x코덱스로y"), "R2: the check accepts joins and refuses a unit the text lacks or reorders")
    // M3 killer: an informational mention, a status question and a held name report no span.
    for text in ["코덱스가 뭐야?", "Claude: 작업 완료했습니다.", "클로드로 1+1은? 숫자만 답해줘", "왜 계속 astra로 가냐?", "codex 써서 요약해줘"] {
        let directive = RoutingIntent.parseV2Directive(text, knownModelIDs: production)
        try check(directive.spans == nil && RoutingIntent.taskText(text, knownModelIDs: production) == nil,
                  "M3 \(text): no directive span, no task text (\(stage8bCode((directive.intent, directive.reason)))))")
    }
    // D4: nothing left that is a request: the request is read.
    for text in ["코덱스로 해줘", "Use Codex.", "low 리즈닝으로 해줘", "astra로 돌려"] {
        try check(RoutingIntent.taskText(text, knownModelIDs: production) == nil, "D4 \(text): the request is read")
    }
    // M8 killer: a version-qualified family name inside a sentence (rewritten to its id) maps back to the text's words.
    for (text, expected) in [("이 함수가 왜 느린지 6.2 아스트라로 설명해줘", "이 함수가 왜 느린지 설명해줘"),
                             ("이 로그를 gpt 6.2 sol로 요약해줘", "이 로그를 요약해줘")] {
        let reading = code(text)
        try check(reading.hasPrefix("m=") && RoutingIntent.taskText(text, knownModelIDs: production) == expected,
                  "M8 \(text): \(reading), task text \(expected) (\(RoutingIntent.taskText(text, knownModelIDs: production) ?? "nil"))")
    }

    if failed > 0 { throw NSError(domain: "Stage9bTaskTextFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) failed checks"]) }
    print("Stage 9b task text fixtures passed (\(checks) checks)")
}
