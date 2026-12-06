import Foundation
import OS1Context

/// Release 9b commit 2 (stage9b/DESIGN-9B.md sections 2.1, 4, 5; rulings R1, R4, R10): the host's use of the task text.
/// K5 the reading text and its cache key are the task text's only under law_9a, on Auto, on the v2 path, for an in-scope
/// directive (`RCCNativeCatalogBuilder.lawReadingText`, `LocalRequestClassifier.readingKey`); R1 counts, over the grids, the
/// two mismatch kinds between the reading start and the built catalog: (b) the task text read and no owner_scope, (c) the
/// request read and owner_scope "law". K6 a held or unresolved text is read as the request and prints the same bytes under
/// law_9a and law_447. K7 the wire: a catalog stating `routing_law.reading_text: "task"` passes the host's own check
/// (`stage8aHostCheck`, the check `os1 rcc-catalog` ends with) and re-encodes; `RoutingLaw.valid` refuses it without a
/// reading or with another value; law_447's bytes never carry it. K8 (host side): Core binds the same route for a
/// task-text catalog as for the same catalog without the key. Every catalog is built by the host's real path
/// (`stage8aHostBytes`) and decoded by `stage8aHostCheck` (R10). With OS1_STAGE9B_POOL=<json of {text, known}> the R1
/// counts also run over that file (counts and row numbers only). R6b: the execute path's receipt lookup (`lawReadingKeys`). No provider, model or network call.
private typealias NB = RCCNativeCatalogBuilder
private typealias NC = RCCRuntimeContract

func runStage9bTaskTextHostFixtures() throws {
    var checks = 0, failed = 0
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage9bTaskTextHostFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [9b host] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let receipt = LocalRequestClassifier.Receipt(model: "qwen3.5:9b",
        answer: .init(taskType: .chat, difficulty: .light, needsTools: .none, domain: .general), outcome: "adopted", latencyMS: 10)
    /// The reading start's decision for an input (the host's facts as `rccNativeCatalog` passes them).
    func readingText(_ value: NB.Input, _ policy: RoutingLaw.Policy, mode: NC.Mode = .auto, forbidsModel: Bool = false) -> String {
        NB.lawReadingText(request: value.request, policy: policy, mode: mode, forbidsModel: forbidsModel,
                          providerPreference: value.providerPreference, routingIntentPolicyVersion: value.routingIntentPolicyVersion,
                          enableRoutingIntentV2: value.enableRoutingIntentV2, profileModelIDs: Set(value.profiles.map(\.model)))
    }
    func variant(_ base: NB.Input, _ policy: RoutingLaw.Policy, preference: String = "auto", v2: Bool = true) -> NB.Input {
        var value = base
        value.providerPreference = preference
        if !v2 { value.routingIntentPolicyVersion = nil; value.enableRoutingIntentV2 = false }
        let text = readingText(value, policy)
        value.routingLaw = RoutingLaw.catalogLaw(policy: policy, receipt: receipt, readingText: text == value.request ? nil : "task")
        return value
    }
    func printed(_ value: NB.Input) -> String {
        do { return String(decoding: try stage8aHostBytes(value).data, as: UTF8.self) } catch { return "FAILURE \(error)" }
    }
    func law(_ text: String) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])?["routing_law"] as? [String: Any]
    }
    var wireError = ""
    func hostCheck(_ value: NB.Input, _ bytes: String) -> NC.Catalog? {
        do { return try stage8aHostCheck(value, Data(bytes.utf8)) } catch { wireError = "\(error)"; return nil }
    }
    let production = stage8bProduction

    // ---- K5 + R1 + K6 on the grids.
    var mismatchB: [String] = [], mismatchC: [String] = [], taskRead = 0
    for row in stage9bGrid where row.form != "rule-output" {
        let base = stage8bInput(row.text, claudeCanRun: true)
        let task = readingText(base, .law9a)
        let reads = task != row.text
        let expected = NB.lawOwnerScopeHolds(RoutingIntent.parseV2(row.text, knownModelIDs: Set(base.profiles.map(\.model))),
                                             providerPreference: "auto") ? RoutingIntent.taskText(row.text, knownModelIDs: Set(base.profiles.map(\.model))) : nil
        try check(task == (expected ?? row.text), "K5 \(row.id): law_9a reads the task text exactly when the directive is in scope")
        // M4: every other policy, a tile, no v2 marker, the hard zero and an explicit route test read the request.
        for policy in [RoutingLaw.Policy.law447, .law446] {
            try check(readingText(base, policy) == row.text, "K5 \(row.id): \(policy.rawValue) reads the request")
        }
        for preference in ["codex", "claude"] {
            var tiled = base; tiled.providerPreference = preference
            try check(readingText(tiled, .law9a) == row.text, "K5 \(row.id): the \(preference) tile reads the request")
        }
        var legacy = base; legacy.routingIntentPolicyVersion = nil
        try check(readingText(legacy, .law9a) == row.text && readingText(base, .law9a, forbidsModel: true) == row.text &&
                  readingText(base, .law9a, mode: .explicitRoutingTest) == row.text,
                  "K5 \(row.id): no v2 marker, the hard zero and an explicit route test read the request")
        // M7: the key follows the text read; a request read whole keeps today's key.
        let key = LocalRequestClassifier.readingKey(taskID: base.taskID, request: row.text, requestSHA256: base.requestSHA256, readingText: task)
        let requestKey = LocalRequestClassifier.cacheKey(taskID: base.taskID, requestSHA256: base.requestSHA256)
        try check(reads ? key != requestKey && key == LocalRequestClassifier.cacheKey(taskID: base.taskID, requestSHA256: NC.digest(Data(task.utf8)))
                        : key == requestKey, "K5 \(row.id): the reading key follows the text read")
        // K6: a held or unresolved text is read as the request and prints law_447's bytes.
        let reading = RoutingIntent.parseV2(row.text, knownModelIDs: production)
        if reading.state != "resolved" {
            try check(!reads && printed(variant(base, .law9a)) == printed(variant(base, .law447)),
                      "K6 \(row.id): held, read as the request, law_447's bytes")
        }
        // R1: the reading start against the built catalog.
        let a = printed(variant(base, .law9a))
        let scope = law(a)?["owner_scope"] as? String
        if reads { taskRead += 1 }
        if reads && scope == nil { mismatchB.append(row.id) }
        if !reads && scope == "law" { mismatchC.append(row.id) }
        if reads {
            // K7 on every task-text catalog: the host's own check reads it back, it re-encodes, law_447 has no key.
            try check(law(a)?["reading_text"] as? String == "task", "K7 \(row.id): the printed catalog states reading_text task")
            let wire = hostCheck(variant(base, .law9a), a)
            try check(wire?.routingLaw?.readingText == "task", "K7 \(row.id): the host's own check reads reading_text \(wireError)")
            let again = try wire.flatMap { hostCheck(variant(base, .law9a), String(decoding: try NC.encode($0), as: UTF8.self)) }
            try check(again?.routingLaw?.readingText == "task", "K7 \(row.id): the decoded catalog re-encodes with it \(wireError)")
            try check(law(printed(variant(base, .law447)))?["reading_text"] == nil, "K7 \(row.id): law_447's catalog has no reading_text")
        }
    }
    try check(taskRead >= 250, "K5: task texts read on the grids (\(taskRead))")
    print("Stage 9b R1 (grids): task text read \(taskRead); (b) task text read and no owner_scope: \(mismatchB.count) \(mismatchB.prefix(40)); " +
          "(c) request read and owner_scope law: \(mismatchC.count) \(mismatchC.prefix(40))")

    // ---- R6b: the execute path's receipt lookup (`lawReadingKeys`) finds the receipt the reading start stored.
    let store = FileManager.default.temporaryDirectory.appendingPathComponent("os1-9b-r6b-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: store) }
    var r6bTask = 0
    for row in stage9bGrid where row.form != "rule-output" {
        let base = stage8bInput(row.text, claudeCanRun: true)
        let ids = Set(base.profiles.map(\.model))
        let requestKey = LocalRequestClassifier.cacheKey(taskID: base.taskID, requestSHA256: base.requestSHA256)
        for policy in [RoutingLaw.Policy.law9a, .law447, .law446] {
            for preference in ["auto", "codex"] {
                var value = base; value.providerPreference = preference
                let directory = store.appendingPathComponent("\(row.id.replacingOccurrences(of: "/", with: "_"))-\(policy.rawValue)-\(preference)")
                let text = readingText(value, policy)
                let stored = LocalRequestClassifier.readingKey(taskID: base.taskID, request: row.text, requestSHA256: base.requestSHA256, readingText: text)
                LocalRequestClassifier.store(receipt, key: stored, directory: directory)
                let keys = NB.lawReadingKeys(taskID: base.taskID, request: row.text, requestSHA256: base.requestSHA256, policy: policy,
                                             originalMode: .auto, originalProviderPreference: preference, profileModelIDs: ids)
                let found = keys.first { LocalRequestClassifier.cachedReceipt(key: $0, directory: directory)?.adopted != nil }
                try check(found == stored, "R6b \(row.id) \(policy.rawValue) \(preference): the lookup finds the stored receipt")
                if policy != .law9a || preference != "auto" {
                    try check(keys == [requestKey], "R6b \(row.id) \(policy.rawValue) \(preference): the request's key alone")
                } else if stored != requestKey {
                    r6bTask += 1
                    try check(keys == [stored, requestKey], "R6b \(row.id): the task text's key, then the request's")
                    LocalRequestClassifier.store(receipt, key: requestKey, directory: directory)
                    let both = keys.first { LocalRequestClassifier.cachedReceipt(key: $0, directory: directory)?.adopted != nil }
                    try check(both == stored, "R6b \(row.id): with both receipts stored, law_9a takes the task text's")
                }
            }
        }
    }
    try check(r6bTask >= 250, "R6b: task-text lookups on the grids (\(r6bTask))")

    // ---- Lead item B: what the reading start pays before the reading begins (this build; numbers only, no check).
    var durations: [Double] = []
    for row in stage9bGrid where row.form != "rule-output" {
        let base = stage8bInput(row.text, claudeCanRun: true)
        RoutingIntent.stage8cClearReadingMemo()
        let start = DispatchTime.now().uptimeNanoseconds
        _ = readingText(base, .law9a)
        durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    durations.sort()
    print(String(format: "Stage 9b lawReadingText wall time over %d grid texts (reading memo cleared before each): median %.2f ms, max %.2f ms",
                 durations.count, durations.isEmpty ? 0 : durations[durations.count / 2], durations.last ?? 0))

    // ---- K7: the contract.
    let law9a = try stage9bUnwrap(RoutingLaw.catalogLaw(policy: .law9a, receipt: receipt, readingText: "task"))
    try check(law9a.readingText == "task" && law9a.valid, "K7: catalogLaw states reading_text task beside a reading")
    let noReading = try stage9bUnwrap(RoutingLaw.catalogLaw(policy: .law9a,
        receipt: .init(model: "qwen3.5:9b", answer: nil, outcome: "model_timeout", latencyMS: 12_000), readingText: "task"))
    try check(noReading.readingText == nil && noReading.valid, "K7: no reading, no reading_text")
    var invalid = law9a; invalid.readingText = "request"
    try check(!invalid.valid, "K7: reading_text request is invalid")
    invalid = law9a; invalid.reading = nil; invalid.reader = "none"
    try check(!invalid.valid, "K7: reading_text without a reading is invalid")
    let wire = String(decoding: try NC.encode(law9a), as: UTF8.self)
    try check(wire.contains(#""reading_text":"task""#) && !String(decoding: try NC.encode(try stage9bUnwrap(RoutingLaw.catalogLaw(policy: .law9a, receipt: receipt))), as: UTF8.self).contains("reading_text"),
              "K7: reading_text on the wire only when stated")
    try check(try JSONDecoder().decode(NC.RoutingLaw.self, from: Data(wire.utf8)) == law9a, "K7: reading_text decodes")

    // ---- K8 (host side): Core binds the same route with and without reading_text (no decision reads the key).
    for text in ["astra로 1+1 계산해줘. 숫자만 답해줘", "클로드 말고 코덱스로 1+1 계산해줘. 숫자만 답해줘", "1+1 계산해줘. 숫자만 답해줘. low 리즈닝으로 해줘"] {
        let base = stage8bInput(text, claudeCanRun: true)
        let task = variant(base, .law9a)
        try check(task.routingLaw?.readingText == "task", "K8 \(text): read as a task text")
        var plain = task; plain.routingLaw?.readingText = nil
        let withKey = try stage8aBindRun(task, try stage8aHostBytes(task).data)
        let without = try stage8aBindRun(plain, try stage8aHostBytes(plain).data)
        try check(withKey.summary == without.summary && withKey.kinds == without.kinds, "K8 \(text): the same route (\(withKey.summary) / \(without.summary))")
        let snapshot: NC.Snapshot? = withKey.snapshot.flatMap { try? NC.decodeSnapshot($0) }
        try check(snapshot != nil, "K8 \(text): the bound task's snapshot passes the host's snapshot decoder")
    }

    // ---- Ruling R8 (lead rulings 2026-12-02, stage9b/LEAD-RULINGS-9B.md): a provenance-shaped pin follows the rule. Two texts
    // of the implementer's wording that the installed reader resolves to an owner scope (probe-08126a11: s=codex,
    // s=claude,claude-chat): their task text is the rule's output and reads no directive. (M1 and M2 kill a wrong output.)
    for (text, expected) in [("코덱스로 짠 정렬 함수 설명해줘", "짠 정렬 함수 설명해줘"), ("Run the tests written with Claude", "Run the tests written")] {
        let intent = RoutingIntent.parseV2(text, knownModelIDs: production)
        let task = RoutingIntent.taskText(text, knownModelIDs: production)
        try check(intent.lawOwnerScope && task == expected, "R8 \(text): the rule's task text \(expected) (\(task ?? "nil"))")
        try check(task.map { stage8bCode((RoutingIntent.parseV2(  $0, knownModelIDs: production), nil)) } == "none", "R8 \(text): the task text reads no directive")
        let base = stage8bInput(text, claudeCanRun: true)
        try check(readingText(base, .law9a) == expected, "R8 \(text): the reading start gives the reader the task text")
    }

    // ---- K8 / ruling R7-E: a task text the reader took as a check-in, inside the owner scope: the bound task is not a local
    // completion (no ask-back or check-in for a task-text reading); the same catalog without reading_text is answered by the
    // local check-in, as today.
    let checkIn = LocalRequestClassifier.Receipt(model: "qwen3.5:9b",
        answer: .init(taskType: .chat, difficulty: .light, needsTools: .none, domain: .general, intent: .checkIn), outcome: "adopted", latencyMS: 10)
    do {
        let text = "코덱스로 1+1 계산해줘. 숫자만 답해줘"
        var task = stage8bInput(text, claudeCanRun: true)
        try check(readingText(task, .law9a) != text, "R7-E \(text): read as a task text")
        task.routingLaw = RoutingLaw.catalogLaw(policy: .law9a, receipt: checkIn, readingText: "task")
        var whole = task; whole.routingLaw = RoutingLaw.catalogLaw(policy: .law9a, receipt: checkIn)
        let taskRun = try stage8aBindRun(task, try stage8aHostBytes(task).data)
        let wholeRun = try stage8aBindRun(whole, try stage8aHostBytes(whole).data)
        try check(taskRun.executes >= 1 && !taskRun.kinds.contains(where: { $0.hasPrefix("local_") }),
                  "R7-E \(text): a task-text check-in reading is not completed locally (\(taskRun.summary) \(taskRun.kinds))")
        try check(wholeRun.executes == 0, "R7-E \(text): without reading_text the local check-in answers, as today (\(wholeRun.summary) \(wholeRun.kinds))")
    }
    // Release 8f (B3, lead decision S8F-L3; 9b live L11): "코덱스로 너 되냐 지금?" is a directive (scope surface codex), read as its
    // task text "너 되냐 지금?"; that check-in reading is set aside (R7-E) and Codex answers, as "코덱스로 테스트" (9b X1) did.
    // Before 8f the v2 safety net held it (no scope, the request read whole).
    do {
        let text = "코덱스로 너 되냐 지금?"
        var task = stage8bInput(text, claudeCanRun: true)
        let read = readingText(task, .law9a)
        try check(read == "너 되냐 지금?", "8f B3 \(text): read as its task text (\(read))")
        let intent = RoutingIntent.parseV2(text, knownModelIDs: Set(task.profiles.map(\.model)))
        try check(intent.state == "resolved" && intent.allowedSurfaces == ["codex"] && intent.modelFamily == nil && intent.exactModel == nil,
                  "8f B3 \(text): the reading is scope surface codex (\(intent))")
        task.routingLaw = RoutingLaw.catalogLaw(policy: .law9a, receipt: checkIn, readingText: "task")
        let bytes = printed(task)
        try check(law(bytes)?["owner_scope"] as? String == "law" && law(bytes)?["reading_text"] as? String == "task" &&
                  hostCheck(task, bytes) != nil, "8f B3 \(text): the catalog states the owner scope and the task text \(wireError)")
        let run = try stage8aBindRun(task, try stage8aHostBytes(task).data)
        try check(run.executes >= 1 && !run.kinds.contains(where: { $0.hasPrefix("local_") }),
                  "8f B3 \(text): the named route answers, not the local check-in (\(run.summary) \(run.kinds))")
    }

    // ---- R1 over a private pool (optional; counts and row numbers only).
    if let path = ProcessInfo.processInfo.environment["OS1_STAGE9B_POOL"], !path.isEmpty,
       let rows = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))) as? [[String: Any]] {
        var b: [Int] = [], c: [Int] = [], read = 0
        for (index, row) in rows.enumerated() {
            guard let text = row["text"] as? String else { continue }
            let base = stage8bInput(text, claudeCanRun: true)
            let reads = readingText(base, .law9a) != text
            let scope = law(printed(variant(base, .law9a)))?["owner_scope"] as? String
            if reads { read += 1 }
            if reads && scope == nil { b.append(index) }
            if !reads && scope == "law" { c.append(index) }
        }
        print("Stage 9b R1 (pool, \(rows.count) rows): task text read \(read); (b) \(b.count) rows \(b.prefix(60)); (c) \(c.count) rows \(c.prefix(60))")
    }

    if failed > 0 { throw NSError(domain: "Stage9bTaskTextHostFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) failed checks"]) }
    print("Stage 9b task text host fixtures passed (\(checks) checks)")
}

private func stage9bUnwrap<T>(_ value: T?) throws -> T {
    guard let value else { throw NSError(domain: "Stage9bTaskTextHostFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "unexpected nil"]) }
    return value
}
