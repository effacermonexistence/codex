import Foundation

/// Release 9b (stage9b/DESIGN-9B.md): the words a resolved v2 reading consumed for its directive, in the clause
/// coordinates of the body `readV2Uncached` reads (`kind`: target, assignment, effort, ceiling, waiver).
struct DirectiveSpan: Equatable {
    let clause: Int
    let range: NSRange
    let kind: String
}

extension RoutingIntent {
    /// Release 9b: a v2 reading with the text ranges (UTF-16, of the text as given) of its directive: the spans the reader
    /// consumed (section 1) and the frames around them (section 2.2). `spans` is nil when the reading reports none (no
    /// constraint, held, unresolved) or when the source map could not replay the body the reading read
    /// (`sourceMapMismatch`, section 2.3: the request is then read as today).
    public struct V2Directive: Equatable, Sendable {
        public let intent: RCCRuntimeContract.RoutingIntentV2
        public let reason: UnresolvedReason?
        public let spans: [Range<Int>]?
        public let sourceMapMismatch: Bool
    }

    /// Release 9b: the v2 reading of `text` (the same reading `parseV2Explained` returns, from the same memo) with its
    /// directive's text ranges.
    public static func parseV2Directive(_ text: String, knownModelIDs: Set<String>) -> V2Directive {
        let reading = readV2Directive(text, knownModelIDs: knownModelIDs)
        guard !reading.spans.isEmpty else {
            return V2Directive(intent: reading.intent, reason: reading.reason, spans: nil, sourceMapMismatch: false)
        }
        guard let replay = sourceReplay(text, knownModelIDs: knownModelIDs) else {
            return V2Directive(intent: reading.intent, reason: reading.reason, spans: nil, sourceMapMismatch: true)
        }
        // The body's clauses, split as readV2Uncached splits them (the "."-to-newline rewrite is 1:1).
        let sentences = rSentenceDot.replace(replay.body, "\n") as NSString
        var starts = [0]
        for unit in 0..<sentences.length where taskTextDelimiters.contains(sentences.character(at: unit)) { starts.append(unit + 1) }
        func clauseRange(_ index: Int) -> NSRange {
            let start = starts[index]
            let end = index + 1 < starts.count ? starts[index + 1] - 1 : sentences.length
            return NSRange(location: start, length: end - start)
        }
        var bodyRanges: [NSRange] = []
        for clause in Set(reading.spans.map(\.clause)).sorted() where clause < starts.count {
            let bounds = clauseRange(clause)
            let own = reading.spans.filter { $0.clause == clause }.map(\.range)
            bodyRanges += own.map { NSRange(location: bounds.location + $0.location, length: $0.length) }
            let clauseText = sentences.substring(with: bounds)
            bodyRanges += frames(clause: clauseText, spans: own).map { NSRange(location: bounds.location + $0.location, length: $0.length) }
        }
        let ranges = bodyRanges.compactMap { range -> Range<Int>? in
            guard range.length > 0, NSMaxRange(range) <= replay.map.count else { return nil }
            let covered = replay.map[range.location..<NSMaxRange(range)]
            guard let lower = covered.map(\.lowerBound).min(), let upper = covered.map(\.upperBound).max() else { return nil }
            return lower..<upper
        }.sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }
        return V2Directive(intent: reading.intent, reason: reading.reason, spans: ranges.isEmpty ? nil : ranges, sourceMapMismatch: false)
    }

    /// Release 9b (a test hook): the directive spans a reading recorded, as "clause:location:length:kind", in recording order.
    public static func stage9bDirectiveSpans(_ text: String, knownModelIDs: Set<String>) -> [String] {
        readV2Directive(text, knownModelIDs: knownModelIDs).spans.map { "\($0.clause):\($0.range.location):\($0.range.length):\($0.kind)" }
    }

    /// Release 9b (section 2.1, conditions 3 to 5, and 2.4): the task text the local reader is given for `text`, or nil when
    /// the request itself is read (no in-scope directive, no reported span, nothing left that is a request, or a residue
    /// that still reads a directive).
    public static func taskText(_ text: String, knownModelIDs: Set<String>) -> String? {
        let directive = parseV2Directive(text, knownModelIDs: knownModelIDs)
        guard directive.intent.lawOwnerScope, let spans = directive.spans, !spans.isEmpty else { return nil }
        let task = taskTextRemoving(text, ranges: spans)
        guard task != text, rLetterOrDigit.test(task) else { return nil }
        let again = parseV2(task, knownModelIDs: knownModelIDs)
        guard again.state == "resolved", again.allowedSurfaces.isEmpty, again.exactModel == nil, again.modelFamily == nil,
              again.effort == nil, !again.requireNativeCeiling, again.qualityTarget == nil else { return nil }
        return task
    }

    // MARK: - Spans (section 1)

    /// 1(c): a route of the "run … on X" form (rRouteV2[1]) consumes the preposition, an optional "the" and the target,
    /// unless the words between its verb and the preposition are exactly a deictic, when it is the whole match.
    static func routeDirectiveRange(_ ns: NSString, _ range: NSRange, valueLocation: Int) -> NSRange {
        guard valueLocation > range.location, valueLocation <= NSMaxRange(range) else { return range }
        let lead = ns.substring(with: NSRange(location: range.location, length: valueLocation - range.location))
        let leadNS = lead as NSString
        guard let verb = rTaskTextRunVerb.regex.firstMatch(in: lead, range: NSRange(location: 0, length: leadNS.length)),
              let preposition = rTaskTextPreposition.regex.firstMatch(in: lead, range: NSRange(location: 0, length: leadNS.length)),
              preposition.range.location >= NSMaxRange(verb.range) else { return range }
        let middle = leadNS.substring(with: NSRange(location: NSMaxRange(verb.range), length: preposition.range.location - NSMaxRange(verb.range)))
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        if middle.isEmpty || taskTextDeictics.contains(middle) { return range }
        return NSRange(location: range.location + preposition.range.location, length: NSMaxRange(range) - range.location - preposition.range.location)
    }
    static let rTaskTextRunVerb = RIPattern(#"^(?:run|execute|route|send)\b"#)
    static let rTaskTextPreposition = RIPattern(#"\b(?:on|with|to|via)\s+(?:the\s+)?$"#)
    static let taskTextDeictics: Set<String> = ["this", "it", "that", "this one", "this task", "this request", "the task", "the request"]

    /// 1(b): a waived target widened by the longest negation match that made it negative (the predicates `negative()`
    /// evaluates; the prohibition form only for an owner target in a clause that does not ask).
    static func waiverRange(_ ns: NSString, _ range: NSRange, valueLocation: Int, ownerTarget: Bool) -> NSRange {
        var best: NSRange?
        func consider(_ match: NSRange?) {
            guard let match, match.location != NSNotFound, match.length > 0 else { return }
            if best == nil || match.length > best!.length { best = match }
        }
        let after = NSRange(location: NSMaxRange(range), length: ns.length - NSMaxRange(range))
        consider(rNegativeBefore.regex.firstMatch(in: ns as String, range: NSRange(location: 0, length: range.location))?.range)
        consider(rNegativeAfter.regex.firstMatch(in: ns as String, range: after)?.range)
        consider(rNegatedVerbAfter.regex.firstMatch(in: ns as String, range: after)?.range)
        consider(rStopUsingBefore.regex.firstMatch(in: ns as String, range: NSRange(location: 0, length: valueLocation))?.range)
        if ownerTarget { consider(rProhibitedAfter.regex.firstMatch(in: ns as String, range: after)?.range) }
        guard let widest = best else { return range }
        return NSUnionRange(range, widest)
    }

    // MARK: - Frames (section 2.2)

    static let rFrameClause = RIPattern(#"^[\s,:：]*(?:(?:(?:좀|한번|다시|그냥|이번엔|이번에는)[\s,:：]*)*(?:해 ?줘|해주세요|해줄래|해요|해봐|해|돌려줘|돌려봐|돌려|실행해줘|실행해|써줘|써|사용해줘|사용해|맡겨줘|맡겨|보내줘|보내|부탁해요|부탁해|답해줘|답해|대답해줘|진행해줘|진행해)(?:요|~|!)*|(?:(?:please|do\s+it|do\s+this|for\s+this\s+one|for\s+this|for\s+me|now|this\s+time|thanks|run\s+it|run\s+this)(?![a-z])[\s,:：]*)*)[\s,:：]*$"#)
    static let rFrameInfinitive = RIPattern(#"^[\s,:：]*to(?=\s)"#)

    /// The frames of one clause (clause coordinates): F1 the whole residue, F2 its leading segment up to the first colon,
    /// F3 an English "to" right after a span. The residue is the clause with its spans blanked (same length).
    static func frames(clause: String, spans: [NSRange]) -> [NSRange] {
        let clauseNS = clause as NSString
        var units = Array(clause.utf16)
        for span in spans where NSMaxRange(span) <= units.count {
            for index in span.location..<NSMaxRange(span) { units[index] = 0x20 }
        }
        let residue = String(utf16CodeUnits: units, count: units.count), residueNS = residue as NSString
        if rFrameClause.test(residue) { return [NSRange(location: 0, length: clauseNS.length)] }
        var out: [NSRange] = []
        let colon = residueNS.rangeOfCharacter(from: CharacterSet(charactersIn: ":："))
        if colon.location != NSNotFound, rFrameClause.test(residueNS.substring(to: NSMaxRange(colon))) {
            out.append(NSRange(location: 0, length: NSMaxRange(colon)))
        }
        for span in spans where NSMaxRange(span) <= residueNS.length {
            let rest = NSRange(location: NSMaxRange(span), length: residueNS.length - NSMaxRange(span))
            if let to = rFrameInfinitive.regex.firstMatch(in: residue, options: .anchored, range: rest) { out.append(to.range) }
        }
        return out
    }

    // MARK: - Source map (section 2.3)

    /// The v2 path's body before the sentence split, replayed with a parallel array: for each body UTF-16 unit, the text
    /// UTF-16 range it came from. nil when the replay's body is not the body the reading read (`netBody` then
    /// `versionQualifiedModelIDs`).
    static func sourceReplay(_ text: String, knownModelIDs: Set<String>) -> (body: String, map: [Range<Int>])? {
        var units: [UInt16] = [], map: [Range<Int>] = []
        var offset = 0
        for character in text {
            let width = String(character).utf16.count
            let piece = String(character).precomposedStringWithCanonicalMapping.lowercased().utf16
            units += piece
            map += Array(repeating: offset..<(offset + width), count: piece.count)
            offset += width
        }
        var mapped = MappedBody(units: units, map: map)
        mapped.replace(rApostrophe.regex.matches(in: mapped.string, range: mapped.whole).map { ($0.range, "'") })
        mapped.replace(rFence.regex.matches(in: mapped.string, range: mapped.whole).map { ($0.range, " ") })
        for pattern in rQuotes {
            let ns = mapped.string as NSString
            let edits = pattern.regex.matches(in: mapped.string, range: mapped.whole).map { match -> (NSRange, String) in
                let content = ns.substring(with: match.range(at: 1))
                let literalPin = knownModelIDs.contains(where: { $0.lowercased() == content }) &&
                    (rLiteralPinBefore.test(ns, NSRange(location: 0, length: match.range.location)) ||
                     rLiteralPinAfter.test(ns, NSRange(location: NSMaxRange(match.range), length: ns.length - NSMaxRange(match.range))))
                return (match.range, literalPin ? content : " ")
            }
            mapped.replace(edits)
        }
        // The version rewrite, form by form as `versionQualifiedModelIDs` applies it (prefiltered as on the v2 path).
        let present = Set(rFamilyLiterals.filter { $0.literals.contains { (mapped.string as NSString).range(of: $0).location != NSNotFound } }.map(\.family))
        for (family, forms) in rVersionForms where present.contains(family) {
            let openAI = openAIFamilies.contains(family)
            for (form, pattern) in forms {
                let ns = mapped.string as NSString
                var edits: [(NSRange, String)] = []
                for match in pattern.regex.matches(in: mapped.string, range: mapped.whole) {
                    let word = match.range(at: 1).location == NSNotFound ? nil : ns.substring(with: match.range(at: 1))
                    let number = ns.substring(with: match.range(at: 2))
                    if let word, (word == "gpt") != openAI { continue }
                    let id = versionedModelID(family: family, version: number, knownModelIDs: knownModelIDs)
                    let known = knownModelIDs.contains { $0.lowercased() == id }
                    if form == 0, word == nil, family == "terra", !known { edits.append((match.range, number + " tb")) }
                    else if form == 0, word == nil, !number.contains(".") { continue }
                    else { edits.append((match.range, id)) }
                }
                mapped.replace(edits)
            }
        }
        let read = versionQualifiedModelIDs(netBody(text, knownModelIDs: knownModelIDs), knownModelIDs: knownModelIDs, prefilter: true)
        guard Array(read.utf16) == mapped.units else { return nil }
        return (mapped.string, mapped.map)
    }

    /// A body under replay: its UTF-16 units and, per unit, the text range it came from.
    struct MappedBody {
        var units: [UInt16]
        var map: [Range<Int>]
        var string: String { units.isEmpty ? "" : String(utf16CodeUnits: units, count: units.count) }
        var whole: NSRange { NSRange(location: 0, length: units.count) }
        /// Replaces non-overlapping ranges (ascending); every unit of a replacement maps to the whole replaced range.
        mutating func replace(_ edits: [(NSRange, String)]) {
            guard !edits.isEmpty else { return }
            var newUnits: [UInt16] = [], newMap: [Range<Int>] = [], cursor = 0
            for (range, replacement) in edits {
                newUnits += units[cursor..<range.location]; newMap += map[cursor..<range.location]
                let replaced = map[range.location..<NSMaxRange(range)]
                let source = replaced.isEmpty ? (cursor < map.count ? map[min(range.location, map.count - 1)] : 0..<0)
                    : replaced.map(\.lowerBound).min()!..<replaced.map(\.upperBound).max()!
                let piece = Array(replacement.utf16)
                newUnits += piece; newMap += Array(repeating: source, count: piece.count)
                cursor = NSMaxRange(range)
            }
            newUnits += units[cursor...]; newMap += map[cursor...]
            units = newUnits; map = newMap
        }
    }

    // MARK: - Removal (section 2.4)

    static let taskTextDelimiters: Set<UInt16> = Set("\n;!?。".utf16)
    static let taskTextHorizontal: Set<UInt16> = [0x20, 0x09, 0xA0, 0x3000]

    /// Section 2.4: `text` without `ranges` (text UTF-16), clause by clause, with the separators left behind rewritten.
    public static func taskTextRemoving(_ text: String, ranges: [Range<Int>]) -> String {
        let units = Array(text.utf16)
        // 1. merge overlapping or touching ranges.
        var merged: [Range<Int>] = []
        let clamped = ranges.map { range -> Range<Int> in
            let lower = min(max(0, range.lowerBound), units.count)
            return lower..<max(lower, min(units.count, range.upperBound))
        }
        for range in clamped.filter({ !$0.isEmpty })
            .sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        guard !merged.isEmpty else { return text }
        // The clauses: content, terminator (one unit; "." only before whitespace or the end), horizontal whitespace after it.
        struct Clause { var content: Range<Int>; var end: Int }
        var clauses: [Clause] = [], start = 0, index = 0
        // A surrogate half is no scalar and no whitespace.
        func whitespace(_ unit: UInt16) -> Bool { Unicode.Scalar(unit).map { Character($0).isWhitespace } ?? false }
        while index < units.count {
            let unit = units[index]
            let terminator = taskTextDelimiters.contains(unit) ||
                (unit == 0x2E && (index + 1 == units.count || (Unicode.Scalar(units[index + 1]).map { Character($0).isWhitespace } ?? false)))
            if terminator {
                var end = index + 1
                while end < units.count, taskTextHorizontal.contains(units[end]) { end += 1 }
                clauses.append(Clause(content: start..<index, end: end))
                start = end; index = end
            } else { index += 1 }
        }
        if start < units.count { clauses.append(Clause(content: start..<units.count, end: units.count)) }
        var out: [UInt16] = []
        for (position, clause) in clauses.enumerated() {
            let removals = merged.compactMap { range -> Range<Int>? in
                let lower = max(range.lowerBound, clause.content.lowerBound), upper = min(range.upperBound, clause.content.upperBound)
                return lower < upper ? lower..<upper : nil
            }
            guard !removals.isEmpty else { out += units[clause.content.lowerBound..<clause.end]; continue }
            // 2. the kept pieces, with the horizontal whitespace at each removal point dropped, joined by one space.
            var pieces: [[UInt16]] = [], cursor = clause.content.lowerBound
            for (number, removal) in removals.enumerated() {
                var piece = Array(units[cursor..<removal.lowerBound])
                while let last = piece.last, taskTextHorizontal.contains(last) { piece.removeLast() }
                if number > 0 { while let first = piece.first, taskTextHorizontal.contains(first) { piece.removeFirst() } }
                pieces.append(piece)
                cursor = removal.upperBound
            }
            var tail = Array(units[cursor..<clause.content.upperBound])
            while let first = tail.first, taskTextHorizontal.contains(first) { tail.removeFirst() }
            pieces.append(tail)
            var content = Array(pieces.filter { !$0.isEmpty }.joined(separator: [0x20]))
            while let first = content.first, [0x20, 0x2C, 0x3A, 0xFF1A].contains(first) { content.removeFirst() }
            while let last = content.last, [0x20, 0x2C, 0xFF0C].contains(last) { content.removeLast() }
            if content.isEmpty {
                // The clause goes with its terminator and the whitespace after it; the last clause also takes the horizontal
                // whitespace before it.
                if position == clauses.count - 1 { while let last = out.last, taskTextHorizontal.contains(last) { out.removeLast() } }
                continue
            }
            out += content + units[clause.content.upperBound..<clause.end]
        }
        // 4. trim where a removal touched the start or the end.
        var result = String(utf16CodeUnits: out, count: out.count)
        let first = units.firstIndex { !whitespace($0) } ?? 0, last = (units.lastIndex { !whitespace($0) } ?? (units.count - 1)) + 1
        if merged.first!.lowerBound <= first { result = String(result.drop(while: \.isWhitespace)) }
        if merged.last!.upperBound >= last {
            while let end = result.last, end.isWhitespace { result.removeLast() }
        }
        return result
    }
}
