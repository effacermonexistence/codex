import Foundation
import OS1Context

/// Release 8a item H (the critic's finding under S6-L25, LEAD-DECISIONS-6
/// lines 532-533): status.json has a total size bound. One binary's lineup
/// report adds at most 1 KiB; a stored diagnostic line at most 512 bytes; and
/// `ClaudeCLI.fitted` keeps every written file within 60 KiB (the 6a build
/// reads at most 64 KiB), leaving content out in a fixed order.
func runStage8aStatusSize(_ check: (Bool, String) throws -> Void) throws {
    typealias C = ClaudeCLI
    let ids = C.lineupIDs
    func lineupRow(_ id: String, flag: Any? = nil) -> [String: Any] {
        var row: [String: Any] = ["value": id, "resolvedModel": id]
        if let flag { row["disabled"] = flag }
        return row
    }
    func builtInRow(_ index: Int, flag: Any? = nil) -> [String: Any] {
        var row: [String: Any] = ["value": "builtin-\(index)", "resolvedModel": "claude-builtin-\(index)"]
        if let flag { row["disabled"] = flag }
        return row
    }
    func verbatimCount(_ report: C.LineupReport) -> Int { report.disabled.count + (report.unavailable == nil ? 0 : 1) }
    func stored(_ json: [String: Any]) -> Int {
        ((json["disabled"] as? [String])?.count ?? 0) + (json["unavailable"] == nil ? 0 : 1)
    }

    // ---- H-1: a pathological inventory's report stays within 1 KiB; the id lists never change.
    for (name, filler) in [("quotes", "\""), ("slashes", "/"), ("letters", "x"), ("controls", "\u{1}")] {
        let flag = String(repeating: filler, count: 5_000)
        let plainRows = ids.map { lineupRow($0) } + (0..<8).map { builtInRow($0) }
        let rows = ids.map { lineupRow($0, flag: flag) } + (0..<8).map { builtInRow($0, flag: flag) }
        let plain = C.lineupReport(rows: plainRows, body: [:])
        // With a 9,000-byte unavailable key (17 values) and without it (16 values).
        let bodies: [(Int, [String: Any])] = [(17, ["unavailable": [ids[0]: String(repeating: filler, count: 9_000)]]), (16, [:])]
        for (total, body) in bodies {
            let report = C.lineupReport(rows: rows, body: body)
            let size = stage8aWrittenBytes(report.json)
            try check(size <= C.LineupReport.maximumJSONBytes && C.LineupReport.maximumJSONBytes == 1_024,
                      "H-1 (\(name), \(total) values): one binary's report adds at most 1 KiB to status.json (\(size) bytes)")
            try check(report.lineupRows == plain.lineupRows && report.coveredByBuiltIn == plain.coveredByBuiltIn &&
                      report.missing == plain.missing && report.listed == plain.listed && report.listed == ids &&
                      (report.json["listed"] as? [String]) == ids && (report.json["lineup_rows"] as? [String]) == plain.lineupRows &&
                      (report.json["missing"] as? [String]) == plain.missing &&
                      (report.json["covered_by_builtin"] as? [String]) == plain.coveredByBuiltIn,
                      "H-1 (\(name), \(total) values): the four id lists are the unflagged report's")
            try check(report.omitted == total - verbatimCount(report) && report.omitted > 0 && verbatimCount(report) >= 1 &&
                      (report.json["omitted"] as? Int) == report.omitted && stored(report.json) == verbatimCount(report),
                      "H-1 (\(name), \(total) values): omitted counts every verbatim value left out (\(report.omitted)); one is always kept")
            try check(report.diagnostics(version: "2.1.290").last ==
                      "claude cli: 2.1.290 lineup: disabled/unavailable keys recorded verbatim in status.json (\(report.omitted) left out at its 1 KiB bound)",
                      "H-1 (\(name), \(total) values): the diagnostic says how many values were left out")
            try check(report.disabled.allSatisfy { $0.hasSuffix("…") && stage8aWrittenBytes($0) - 2 <= 256 } &&
                      (report.unavailable.map { $0.hasSuffix("…") && stage8aWrittenBytes($0) - 2 <= 512 } ?? true) &&
                      (total == 17 ? report.unavailable != nil : !report.disabled.isEmpty) && report == report.bounded(),
                      "H-1 (\(name), \(total) values): a kept value is cut at 256 bytes as written (unavailable: 512) with its mark; a bounded report stays as it is")
        }
    }
    // Rows past the sixteenth are counted, not dropped silently.
    let manyRows = (0..<40).map { builtInRow($0, flag: true) }
    let many = C.lineupReport(rows: manyRows, body: [:])
    try check(many.omitted == 40 - many.disabled.count && stage8aWrittenBytes(many.json) <= 1_024 && many.disabled.count <= 16,
              "H-1: flagged rows beyond the sixteenth count as left out (\(many.omitted) of 40)")
    // A hand-built report over the bound is bounded when it is stored.
    let handBuilt = C.LineupReport(lineupRows: ids, coveredByBuiltIn: [], missing: [], disabled: (0..<16).map { _ in String(repeating: "y", count: 2_048) },
                                   unavailable: String(repeating: "z", count: 4_096))
    try check(stage8aWrittenBytes(handBuilt.json) <= 1_024 && (handBuilt.json["omitted"] as? Int) == 17 &&
              (handBuilt.json["lineup_rows"] as? [String]) == ids,
              "H-1: a report built with the earlier limits (2,048 and 4,096 bytes) is stored within the bound")

    // ---- H-2: the lineup rows' values are kept longest.
    let lineupThree = Array(ids.prefix(3))
    let orderFlag = String(repeating: "f", count: 150)
    let ordered = C.lineupReport(rows: (0..<10).map { builtInRow($0, flag: orderFlag) } + lineupThree.map { lineupRow($0, flag: orderFlag) }, body: [:])
    try check(!ordered.disabled.isEmpty && ordered.disabled.count < 13 &&
              ordered.disabled.allSatisfy { entry in lineupThree.contains { entry.contains("\"value\":\"\($0)\"") } } &&
              ordered.omitted == 13 - ordered.disabled.count,
              "H-2: under the bound every kept value is a lineup row's (the built-in rows' go first): kept \(ordered.disabled.count) of 13")
    let unbounded = C.lineupReport(rows: [builtInRow(0, flag: true), lineupRow(ids[1], flag: "a"), builtInRow(1, flag: false), lineupRow(ids[0], flag: "b")], body: [:])
    try check(unbounded.disabled == [#"{"disabled":"a","value":"\#(ids[1])"}"#, #"{"disabled":"b","value":"\#(ids[0])"}"#,
                                     #"{"disabled":true,"value":"builtin-0"}"#, #"{"disabled":false,"value":"builtin-1"}"#] && unbounded.omitted == 0,
              "H-2: lineup rows' values first (in row order), built-in rows' after: \(unbounded.disabled)")

    // ---- H-3: nothing changes for the reports and files of today.
    let live = C.lineupReport(rows: ids.map { lineupRow($0) }, body: [:])
    let flaggedLive = C.lineupReport(rows: ids.dropLast().map { lineupRow($0) } + [lineupRow(ids[7], flag: true)], body: ["unavailable": [ids[4]: "account"]])
    try check(Set(live.json.keys) == ["listed", "lineup_rows", "covered_by_builtin", "missing"] && live.omitted == 0 &&
              live.diagnostics(version: "2.1.290").isEmpty &&
              Set(flaggedLive.json.keys) == ["listed", "lineup_rows", "covered_by_builtin", "missing", "disabled", "unavailable"] &&
              flaggedLive.disabled == [#"{"disabled":true,"value":"\#(ids[7])"}"#] && flaggedLive.unavailable == #"{"\#(ids[4])":"account"}"# &&
              flaggedLive.diagnostics(version: "2.1.290").last == "claude cli: 2.1.290 lineup: disabled/unavailable keys recorded verbatim in status.json",
              "H-3: a live-shaped report keeps its shape (no omitted key, the diagnostic unchanged)")
    let accountX = "0a000000-0000-4000-8000-00000000000a"
    var small = C.lineupStatus(stored: ["schema": 1, "mode": "pinned"], account: accountX, reports: [("2.1.290", flaggedLive), ("2.1.325", live)], at: "t1")
    small = C.inventoryStatus(stored: small, account: accountX, ran: ["2.1.290 pinned primary"], diagnostics: ["claude-cli: note"], at: "t1")
    let smallData = try JSONSerialization.data(withJSONObject: small, options: [.sortedKeys])
    let refitted = try JSONSerialization.data(withJSONObject: C.fitted(small, keeping: accountX), options: [.sortedKeys])
    try check(smallData == refitted && smallData.count < 2_000 && C.maximumStatusBytes == 61_440 && C.maximumNoteBytes == 512,
              "H-3: a status within the limit is returned byte for byte (\(smallData.count) bytes)")

    // ---- H-4: eight accounts, two pathological reports each, sixteen notes each.
    func account(_ index: Int) -> String { String(format: "%08d-0000-4000-8000-000000000000", index) }
    let quoteFlag = String(repeating: "\"", count: 5_000)
    let pathological = C.lineupReport(rows: ids.map { lineupRow($0, flag: quoteFlag) } + (0..<8).map { builtInRow($0, flag: quoteFlag) },
                                      body: ["unavailable": [ids[0]: String(repeating: "/", count: 9_000)]])
    let pinned = C.Resolution(primary: C.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true),
                              secondaries: [], diagnostics: (0..<16).map { "claude pin 2.1.325: note \($0)" }, pinsConfigured: true)
    func filled(noteBytes: Int) -> [String: Any] {
        var status: [String: Any] = [:]
        for index in 0..<8 {
            status = C.lineupStatus(stored: status, account: account(index), reports: [("2.1.290", pathological), ("2.1.325", pathological)], at: "t\(10 + index)")
            status = C.inventoryStatus(stored: status, account: account(index), ran: ["2.1.290 pinned primary", "2.1.325 pinned"],
                diagnostics: (0..<16).map { "claude-cli: account \(index) note \($0) ".padding(toLength: noteBytes, withPad: "n", startingAt: 0) }, at: "t\(10 + index)")
            status = C.measuredStatus(pinned, stored: status, at: "m\(10 + index)")
        }
        return status
    }
    func reports(_ status: [String: Any], _ id: String) -> [[String: Any]] {
        (((status["accounts"] as? [String: Any])?[id] as? [String: Any])?["lineup"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
    }
    func record(_ status: [String: Any], _ id: String) -> [String: Any]? { (status["accounts"] as? [String: Any])?[id] as? [String: Any] }
    let capOnly = filled(noteBytes: 260)
    let capOnlySize = stage8aWrittenBytes(capOnly)
    try check(capOnlySize <= C.maximumStatusBytes && (capOnly["accounts"] as? [String: Any])?.count == 8 &&
              (0..<8).allSatisfy { index in
                  let both = reports(capOnly, account(index))
                  return both.count == 2 && both.allSatisfy { stored($0) >= 1 && ($0["listed"] as? [String]) == ids && stage8aWrittenBytes($0) <= 1_024 }
              },
              "H-4: 8 accounts x 2 pathological reports with 260-byte notes fit by the report bound alone: every report keeps " +
              "its ids and a verbatim value (\(capOnlySize) bytes)")
    let last = account(7)
    try check((record(capOnly, last)?["ran"] as? [String]) == ["2.1.290 pinned primary", "2.1.325 pinned"] &&
              (record(capOnly, last)?["diagnostics"] as? [String])?.count == 16 && record(capOnly, last)?["checked_at"] as? String == "t17" &&
              (capOnly["inventory_diagnostics"] as? [String]).map { $0.count <= 16 } == true &&
              (capOnly["diagnostics"] as? [String])?.count == 16 && capOnly["mode"] as? String == "pinned" && capOnly["primary"] as? String == "2.1.290",
              "H-4: the written account's record, the measurement and the 6a reader's notes are whole")
    let heavy = filled(noteBytes: 400)
    let heavySize = stage8aWrittenBytes(heavy)
    try check(heavySize <= C.maximumStatusBytes && heavySize > 40_000 &&
              (record(heavy, last)?["ran"] as? [String]) == ["2.1.290 pinned primary", "2.1.325 pinned"] &&
              (record(heavy, last)?["diagnostics"] as? [String])?.count == 16 &&
              (record(heavy, last)?["diagnostics"] as? [String])?.allSatisfy { $0.utf8.count == 400 } == true &&
              record(heavy, last)?["checked_at"] as? String == "t17" &&
              (heavy["inventory_diagnostics"] as? [String]).map { $0.count == 16 } == true && (heavy["diagnostics"] as? [String])?.count == 16,
              "H-4: with 400-byte notes the file is fitted to 60 KiB; the written account's record and the measurement stay whole (\(heavySize) bytes)")

    // ---- H-5: what is left out, in order, as the limit shrinks.
    let a = account(1), b = account(2), x = account(3)
    let noted = C.lineupReport(rows: ids.map { lineupRow($0, flag: String(repeating: "v", count: 60)) }, body: ["unavailable": [ids[0]: "account"]])
    var staged: [String: Any] = [:]
    for (index, id) in [a, b, x].enumerated() {
        staged = C.lineupStatus(stored: staged, account: id, reports: [("2.1.290", noted)], at: "t\(index + 1)")
        staged = C.inventoryStatus(stored: staged, account: id, ran: ["2.1.290 pinned primary"], diagnostics: ["claude-cli: note of \(id.prefix(8))"], at: "t\(index + 1)")
    }
    staged = C.measuredStatus(pinned, stored: staged, at: "m1")
    func shape(_ status: [String: Any]) -> String {
        [a, b, x].compactMap { id -> String? in
            guard let entry = record(status, id) else { return nil }
            let lineup = reports(status, id)
            var text = (id == a ? "A" : id == b ? "B" : "X") + ":R"
            if !lineup.isEmpty { text += "L" }
            if lineup.contains(where: { stored($0) > 0 }) { text += "V" }
            if entry["lineup_checked_at"] != nil { text += "t" }
            return text
        }.joined(separator: " ")
    }
    var shapes = [shape(staged)], limit = stage8aWrittenBytes(staged) - 1, intact = true, monotone = true
    for _ in 0..<12 {
        let next = C.fitted(staged, keeping: x, limit: limit)
        let size = stage8aWrittenBytes(next)
        if shape(next) == shapes.last { break }
        shapes.append(shape(next)); monotone = monotone && size <= limit
        for key in ["schema", "checked_at", "mode", "primary", "secondaries", "diagnostics", "repair"] {
            intact = intact && stage8aSame(next[key], staged[key])
        }
        intact = intact && (next["inventory_diagnostics"] as? [String]) != nil && next["inventory_checked_at"] as? String == "t3" &&
            (record(next, x)?["ran"] as? [String]) == ["2.1.290 pinned primary"] && record(next, x)?["checked_at"] as? String == "t3" &&
            (record(next, x)?["diagnostics"] as? [String]) == ["claude-cli: note of \(x.prefix(8))"]
        limit = size - 1
    }
    try check(shapes == ["A:RLVt B:RLVt X:RLVt", "A:RLt B:RLVt X:RLVt", "A:RLt B:RLt X:RLVt", "A:RLt B:RLt X:RLt",
                         "A:R B:RLt X:RLt", "A:R B:R X:RLt", "B:R X:RLt", "X:RLt", "X:Rt"],
              "H-5: left out in order: the other accounts' verbatim values (least recently checked first), the written account's, " +
              "the others' reports, the others' records, the written account's reports: \(shapes)")
    try check(intact && monotone, "H-5: the measurement, the 6a reader's keys and the written account's ran, notes and time are never left out")
    let stripped = C.fitted(staged, keeping: x, limit: stage8aWrittenBytes(staged) - 1)
    let strippedA = reports(stripped, a).first ?? [:]
    try check((strippedA["omitted"] as? Int) == noted.omitted + verbatimCount(noted) && verbatimCount(noted) >= 2 &&
              (strippedA["listed"] as? [String]) == noted.listed &&
              (strippedA["lineup_rows"] as? [String]) == noted.lineupRows && strippedA["disabled"] == nil && strippedA["unavailable"] == nil &&
              (stripped["inventory_diagnostics"] as? [String])?.count == 3,
              "H-5: a report whose verbatim values were left out keeps its ids and counts them in omitted")
    let afterRecords = C.fitted(staged, keeping: x, limit: 10)
    try check((afterRecords["inventory_diagnostics"] as? [String]) == ["claude-cli: note of \(x.prefix(8))"] && shape(afterRecords) == "X:Rt" &&
              (afterRecords["accounts"] as? [String: Any])?.count == 1,
              "H-5: when the others' records are left out the 6a reader's notes are the remaining record's; an impossible limit leaves the same minimum")
    let unkept = C.fitted(staged, keeping: nil, limit: 10)
    try check((unkept["accounts"] as? [String: Any])?.isEmpty == true && (unkept["inventory_diagnostics"] as? [String]) == [] &&
              unkept["mode"] as? String == "pinned" && (unkept["diagnostics"] as? [String])?.count == 16,
              "H-5: a measurement write (no account of its own) leaves out every record before its own keys")

    // ---- H-6: a large file an earlier build wrote is fitted by the next write.
    func earlierReport() -> [String: Any] {
        ["listed": ids, "lineup_rows": ids, "covered_by_builtin": [String](), "missing": [String](),
         "disabled": (0..<16).map { _ in String(repeating: "q", count: 2_048) }, "unavailable": String(repeating: "u", count: 4_096)]
    }
    var earlierAccounts: [String: Any] = [:]
    for index in 0..<3 {
        earlierAccounts[account(index)] = ["ran": ["2.1.290 pinned primary"], "diagnostics": ["claude-cli: earlier note \(index)"], "checked_at": "t\(index)",
                                          "lineup": ["2.1.290": earlierReport(), "2.1.325": earlierReport()], "lineup_checked_at": "t\(index)"] as [String: Any]
    }
    let earlier: [String: Any] = ["schema": 1, "checked_at": "m0", "mode": "pinned", "primary": "2.1.290", "secondaries": ["2.1.325"],
                                  "diagnostics": [String](), "accounts": earlierAccounts, "inventory_diagnostics": ["claude-cli: earlier note 0"],
                                  "inventory_checked_at": "t2"]
    let earlierSize = stage8aWrittenBytes(earlier)
    let rewritten = C.inventoryStatus(stored: earlier, account: account(2), ran: ["2.1.290 pinned primary"], diagnostics: ["claude-cli: new note"], at: "t9")
    let rewrittenSize = stage8aWrittenBytes(rewritten)
    try check(earlierSize > 200_000 && earlierSize < ClaudeStatusFile.readLimit && rewrittenSize <= C.maximumStatusBytes &&
              (record(rewritten, account(2))?["diagnostics"] as? [String]) == ["claude-cli: new note"] && record(rewritten, account(2))?["checked_at"] as? String == "t9" &&
              (0..<3).allSatisfy { index in reports(rewritten, account(index)).count == 2 &&
                  reports(rewritten, account(index)).allSatisfy { ($0["listed"] as? [String]) == ids } } &&
              reports(rewritten, account(0)).allSatisfy { ($0["omitted"] as? Int) == 17 && $0["disabled"] == nil },
              "H-6: a \(earlierSize)-byte file of an earlier build is fitted by the next inventory write (\(rewrittenSize) bytes), every record's ids kept")
    let remeasured = C.measuredStatus(pinned, stored: earlier, at: "m9")
    try check(stage8aWrittenBytes(remeasured) <= C.maximumStatusBytes && (remeasured["accounts"] as? [String: Any])?.count == 3,
              "H-6: and by the next measurement write (\(stage8aWrittenBytes(remeasured)) bytes)")

    // ---- H-7: a stored diagnostic line is at most 512 bytes as written.
    let realLine = "claude-cli: 2.1.290 pinned primary inventory failed: " + String(repeating: "r", count: 200)
    let longNotes = [String(repeating: "N", count: 2_000), String(repeating: "\"", count: 2_000), String(repeating: "\u{1}", count: 2_000),
                     String(repeating: "한", count: 2_000), realLine]
    let notedStatus = C.inventoryStatus(stored: [:], account: accountX, ran: [], diagnostics: longNotes, at: "t1")
    let storedNotes = record(notedStatus, accountX)?["diagnostics"] as? [String] ?? []
    try check(storedNotes.count == 5 && storedNotes[0].utf8.count == 512 && storedNotes[0].hasSuffix("…") && storedNotes[0].hasPrefix("NNNN") &&
              storedNotes.prefix(4).allSatisfy { $0.hasSuffix("…") && stage8aWrittenBytes($0) - 2 <= 512 && stage8aWrittenBytes($0) - 2 > 500 } &&
              storedNotes[4] == realLine && C.boundedNote(realLine) == realLine,
              "H-7: a 2,000-byte note is stored within 512 bytes as written, ending in its mark; a real line is unchanged")
    let longMeasured = C.measuredStatus(C.Resolution(primary: nil, secondaries: [], diagnostics: longNotes, pinsConfigured: true), stored: [:], at: "m1")
    try check((longMeasured["diagnostics"] as? [String]) == storedNotes && (notedStatus["inventory_diagnostics"] as? [String]) == storedNotes,
              "H-7: the measurement's lines and the 6a reader's notes are cut the same way")
    var uncut = earlier
    uncut["diagnostics"] = (0..<16).map { _ in String(repeating: "D", count: 6_000) }
    uncut["accounts"] = [account(0): ["ran": [String](), "checked_at": "t0",
                                      "diagnostics": (0..<16).map { _ in String(repeating: "E", count: 6_000) }] as [String: Any]]
    uncut["inventory_diagnostics"] = (0..<16).map { _ in String(repeating: "E", count: 6_000) }
    let cut = C.lineupStatus(stored: uncut, account: account(0), reports: [("2.1.290", live)], at: "t5")
    try check(stage8aWrittenBytes(uncut) > 200_000 && stage8aWrittenBytes(cut) <= C.maximumStatusBytes &&
              (cut["diagnostics"] as? [String])?.allSatisfy { $0.utf8.count == 512 } == true &&
              (record(cut, account(0))?["diagnostics"] as? [String])?.allSatisfy { $0.utf8.count == 512 } == true &&
              (cut["inventory_diagnostics"] as? [String])?.allSatisfy { $0.utf8.count == 512 } == true,
              "H-7: lines an earlier build stored at any length are cut when the file must be fitted (\(stage8aWrittenBytes(cut)) bytes)")

    // ---- H-8: the 6a build's reader (8563580b: at most 65,536 bytes, inventory_diagnostics as [String]).
    for (name, status) in [("8 accounts, 260-byte notes", capOnly), ("8 accounts, 400-byte notes", heavy), ("an earlier build's file, rewritten", rewritten),
                           ("an earlier build's file, measured", remeasured), ("uncut lines, fitted", cut)] {
        let data = try JSONSerialization.data(withJSONObject: status, options: [.sortedKeys])
        let read = data.count <= 65_536 ? (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] : nil
        try check(read != nil && (read?["inventory_diagnostics"] as? [String]) != nil,
                  "H-8: the 6a reader reads it (\(name): \(data.count) bytes, its notes as strings)")
    }
}
