import Foundation

/// Release 6d (lead decision S6D-L6): the one parser for corrections. A correction follow-up (a continuation text,
/// `ExecutionSteering.continuationParts`) is read here, segment by segment, latest first (lead decision S6-L45 and
/// what followed it; the rules are documented at `RCCNativeCatalogBuilder.v1Reading`): the 6b reading of every
/// segment (`readSegments`), the 6c answer gate of the latest correction (lead decisions S6-L78 and S6-L79), and,
/// from release 6d on, the follow-up rules of corrections. `RCCNativeCatalogBuilder.v1Reading` calls `read`
/// for every continuation; nothing else reads a correction's routing words for the builder.
public enum CorrectionReading {
    public typealias Reading = (exact: RCCNativeCatalogBuilder.V1ExactReading, intent: RoutingIntent)
    typealias B = RCCNativeCatalogBuilder

    /// S6-L27's exact reading of one text alone, and the model words it names.
    static func exactReading(_ text: String, mentions: Bool, input: B.Input, known: Set<String>)
        -> (exact: B.V1ExactReading, words: RoutingIntent.ModelWords, effort: String?) {
        let reading = RoutingIntent.parseV2ModelWords(text, knownModelIDs: known)
        let named = reading.words.exactIDSetting || (mentions && reading.words.exactIDMention)
        guard reading.intent.valid, reading.intent.state == "resolved" else { return (named ? .unresolved(text) : .none, reading.words, reading.intent.effort) }
        guard let model = reading.intent.exactModel else { return (.none, reading.words, reading.intent.effort) }
        return (admitsModel(model, input) ? .exact(model) : .outOfScope(model), reading.words, reading.intent.effort)
    }

    // MARK: Release 8t held names

    static func admitsModel(_ model: String, _ input: B.Input) -> Bool {
        B.modelProvider(model, input).map { B.providerSurfaces($0).contains(where: { B.admits(preference: input.providerPreference, surface: $0) }) } == true
    }

    static func isHeld(_ model: String) -> Bool {
        B.heldModels.contains((ModelTiers.suffixBase(model) ?? model).lowercased())
    }

    static func cappedEffort(_ blanked: String?, unblanked: String?) -> String? {
        blanked == unblanked ? blanked : nil
    }

    // 8T-L50(a)/L51: both effort readers see the installed speed-free text.
    // Only a structured setting actually read by net-off can exceed L.
    static func heldEfforts(raw: String, speedFree: String, input: B.Input, known: Set<String>,
                            exactModel: String? = nil,
                            originalSegment: Bool = false, legacy: () -> String?) -> (legacy: String?, v2: String?) {
        let profiles = input.heldExampleInventory?.profiles ?? input.profiles
        let ids = Set(profiles.map(\.model))
        let installed = input.heldSpeed.installedText(raw, known: ids, originalSegment: originalSegment)
        let l = hasInstalledEffortWord(installed)
            ? (installed == speedFree ? legacy() : RoutingIntent.parse(installed).effort) : nil
        let read = RoutingIntent.parseV2ExactIDs(installed, knownModelIDs: known)
        let v = read.intent.effort
        if let v, v != l, read.intent.valid, read.intent.state == "resolved" {
            if readsEffortAssignment(v, in: installed, known: known) { return (l, v) }
            if let exactModel, read.intent.exactModel == exactModel,
               readsExactEffortTuple(v, model: exactModel, in: installed, known: known, original: read.intent) { return (l, v) }
        }
        return (l, cappedEffort(v, unblanked: l))
    }

    // 8T-L54(b): check the installed reader's exclusions on the occurrence,
    // not on an isolated assignment/tuple with its context removed.
    private static func declinedEffort(_ range: NSRange, in ns: NSString) -> Bool {
        let end = NSMaxRange(range)
        let before = max(0, range.location - 24)
        let prefix = ns.substring(with: NSRange(location: before, length: range.location - before))
        let suffix = ns.substring(with: NSRange(location: end, length: min(48, ns.length - end)))
        return suffix.range(of: RoutingIntent.negationAfter, options: .regularExpression) != nil ||
            prefix.range(of: RoutingIntent.negationBefore, options: .regularExpression) != nil
    }

    // The exact reader does not expose net-off source spans. Ask the SAME
    // reader whether invalidating candidate assignment values trips its
    // assignment-only error. A lexical hit in quotes or task data isn't proof.
    private static func readsEffortAssignment(_ effort: String, in text: String, known: Set<String>) -> Bool {
        let normalized = text.precomposedStringWithCanonicalMapping.lowercased()
        let ns = normalized as NSString
        // Use the reader's clause cuts: terminal periods end an assignment,
        // and a dangling key must not swallow the key on the next line.
        let clauses = RoutingIntent.rSentenceDot.replace(normalized, "\n")
            .components(separatedBy: CharacterSet(charactersIn: "\n;!?。"))
        var probe = "", cursor = 0, clauseStart = 0
        for clause in clauses {
            let clauseNS = clause as NSString
            for match in RoutingIntent.rAssignEffort.matches(clause) {
                let value = match.range(at: 1)
                guard clauseNS.substring(with: value) == effort else { continue }
                let start = clauseStart + value.location
                guard !declinedEffort(NSRange(location: start, length: value.length), in: ns) else { continue }
                probe += ns.substring(with: NSRange(location: cursor, length: start - cursor))
                probe += "~"  // same width, no clause/quote delimiter; not a valid assignment value
                cursor = start + 1
            }
            clauseStart += clauseNS.length + 1   // every clause separator is one UTF-16 unit
        }
        guard cursor > 0 else { return false }
        probe += ns.substring(from: cursor)
        return RoutingIntent.parseV2ExactIDs(probe, knownModelIDs: known).reason == .invalidEffort
    }

    private static let exactTupleValue = RIPattern("^(" + RoutingIntent.modelIDToken + #")\s+("# + RoutingIntent.rvEffortValue + ")$")

    // Use the exact reader's tuple grammar (including its right boundary) to
    // find candidates, then ask net-off if substituting only their effort
    // changes the reading. A match in a quote, task argument, or negated
    // phrase is not a kept tuple. A conflicting probe is also evidence when
    // it retains the same model and only the effort became non-singleton.
    private static func readsExactEffortTuple(_ effort: String, model: String, in text: String, known: Set<String>,
                                              original: RCCRuntimeContract.RoutingIntentV2) -> Bool {
        let installed = text.precomposedStringWithCanonicalMapping.lowercased() as NSString
        // Locate in the rewritten body, but project each value back to the
        // installed normal form before applying its negation windows.
        guard let replay = RoutingIntent.sourceReplay(installed as String, knownModelIDs: known) else { return false }
        let body = replay.body
        let clauses = RoutingIntent.rSentenceDot.replace(body, "\n")
            .components(separatedBy: CharacterSet(charactersIn: "\n;!?。"))
        let ns = body as NSString
        let id = model.lowercased()
        // Neither bare word is the net-off standalone xhigh form.
        let alternate = effort == "low" ? "medium" : "low"
        var parsed: [String: Bool] = [:]
        var probe = "", cursor = 0, clauseStart = 0
        for clause in clauses {
            let clauseNS = clause as NSString
            // The anchored form comes first, then the use/using matches in order.
            for pattern in RoutingIntent.rTupleLegacy {
                for match in pattern.matches(clause) {
                    let tuple = match.range(at: 1)
                    let value = clauseNS.substring(with: tuple)
                    let valueNS = value as NSString
                    guard let parts = exactTupleValue.matches(value).first,
                          valueNS.substring(with: parts.range(at: 1)) == id else { continue }
                    let contributes = parsed[value] ?? (RoutingIntent.parse(value).effort == effort)
                    parsed[value] = contributes
                    guard contributes else { continue }
                    let word = parts.range(at: 2)
                    let start = clauseStart + tuple.location + word.location
                    let end = start + word.length
                    guard start >= cursor else { continue }
                    let lower = replay.map[start].lowerBound, upper = replay.map[end - 1].upperBound
                    guard !declinedEffort(NSRange(location: lower, length: upper - lower), in: installed) else { continue }
                    probe += ns.substring(with: NSRange(location: cursor, length: start - cursor)) + alternate
                    cursor = end
                }
            }
            clauseStart += clauseNS.length + 1
        }
        guard cursor > 0 else { return false }
        // Masking and alias rewrites are for locating candidates, not a new
        // source of settings. The same net-off reader must agree on the view.
        guard body == text || RoutingIntent.parseV2ExactIDs(body, knownModelIDs: known).intent == original else { return false }
        probe += ns.substring(from: cursor)
        let reread = RoutingIntent.parseV2ExactIDs(probe, knownModelIDs: known)
        guard reread.intent.valid, reread.intent.exactModel == model, reread.intent.modelFamily == nil,
              reread.intent.allowedSurfaces == original.allowedSurfaces, reread.intent.qualityTarget == original.qualityTarget,
              !reread.intent.requireNativeCeiling else { return false }
        return (reread.intent.state == "resolved" && reread.intent.effort == alternate) ||
            (reread.reason == .conflicting && reread.intent.effort == nil)
    }

    private static let installedEffortPatterns = RoutingIntent.effortWords.map { RIPattern($0.pattern) }

    /// The installed parser can only set an effort from a hit in this exact
    /// lexicon on this exact normal form. A hit still needs the installed parse.
    static func hasInstalledEffortWord(_ text: String) -> Bool {
        let value = text.precomposedStringWithCanonicalMapping.lowercased()
        return installedEffortPatterns.contains { $0.test(value) }
    }

    static func blanked(_ scan: B.HeldScan, unit: UInt16 = 0x20) -> String {
        // Replace in place in UTF-16 coordinates; overlapping spans are harmless.
        var body = Array(scan.body.utf16)
        for name in scan.names where name.range.location != NSNotFound {
            for index in name.range.location..<NSMaxRange(name.range) { body[index] = unit }
        }
        return String(decoding: body, as: UTF16.self)
    }

    /// 8T-L54(d): a blank is one inert unit per source UTF-16 unit for legacy.
    static func legacyBlanked(_ scan: B.HeldScan) -> String {
        blanked(scan, unit: 0xE000)
    }

    static func heldCause(_ reason: RoutingIntent.UnresolvedReason?, _ scan: B.HeldScan, known: Set<String>) -> String? {
        let models = Set(scan.names.filter { !$0.suffixForm }.map(\.model)).sorted()
        switch reason {
        case .unconfirmedTarget(let name, let words)?:
            return models.first { model in
                B.textNames(model, name, known: known) || words.contains { B.textNames(model, $0, known: known) }
            }
        case .unregisteredModel(let id, _)?:
            return models.first { $0 == id.lowercased() }
        default: return nil
        }
    }

    static let heldFront = RIPattern(#"^\s*(?:이번엔|이번에는|그럼|자|음|좋아|오케이|ok|okay|now|please|이제|일단|다시)\s*+,?\s*$"#)
    private static let heldEffort = #"xhigh|high|max|low|medium|ultracode|ultra|minimal|none|persistent|엑스하이|하이|미디엄|로우|울트라코드|울트라(?!\s+패스트)|최대"#
    private static let heldSpeed = #"ultra-?fast|fast|standard|priority|울트라패스트|패스트|스탠다드"#
    private static let heldCloser = #"(?:으로|로)(?![가-힣])"#
    private static let heldListJoin = #"(?:and|or|vs|versus|또는|혹은|이나|나|랑|이랑|하고|와|과)"#
    private static let heldListSpeed = ([heldSpeed, "default|표준"] +
        ServiceTierIntent.lexicon.map { $0.1.replacingOccurrences(of: ServiceTierIntent.latinBefore, with: "") }).joined(separator: "|")
    private static let heldListEffort = ([heldEffort] + RoutingIntent.effortWords.map(\.pattern)).joined(separator: "|")
    // L39/L40: use each reader's Latin boundary; only Korean words
    // need the Hangul guard. Slash can introduce, but not end, a Latin speed word.
    private static let heldList = RIPattern(#"^\s*(?:[,:/]\s*(?:"# + heldListJoin + #"\s+)?|"# + heldListJoin + #"\s+)(?:"# +
        "(?=[a-z])(?:" + heldListSpeed + ")" + ServiceTierIntent.latinAfter + "|" +
        #"(?=[a-z])(?:"# + heldListEffort + #")(?![a-z])|"# +
        "(?=[가-힣])(?:" + heldListSpeed + "|" + heldListEffort + ")(?:(?=" + heldCloser + ")|(?![가-힣])))")
    static let heldHeadSetting = RIPattern(#"^(\[[^\]]*\])?\s*(("# + heldSpeed + ")|" + heldEffort +
        #")\s*(?:("# + heldCloser + #")|[,:]|$)"#)
    static let heldHeadSuffix = RIPattern(#"^(\[[^\]]*\])"# + heldCloser)

    /// One raw UTF-16 offset map, with no normalization of growing prefixes.
    private struct RawOffsets {
        let raw: NSString
        let boundaries: [Int]?

        init(_ text: String) {
            raw = text as NSString
            if text.utf8.allSatisfy({ $0 < 0x80 }) {
                boundaries = nil   // ASCII lowercasing preserves every offset.
                return
            }
            var offsets = [0], cursor = 0
            for character in text {
                let slice = String(character)
                let width = slice.utf16.count
                let normalized = slice.precomposedStringWithCanonicalMapping.lowercased().utf16.count
                if normalized > 1 {
                    for i in 1..<normalized { offsets.append(width == normalized ? cursor + i : -1) }
                }
                cursor += width
                offsets.append(cursor)
            }
            boundaries = offsets
        }

        func offset(_ index: Int) -> Int? {
            guard let boundaries else { return index <= raw.length ? index : nil }
            guard index < boundaries.count, boundaries[index] >= 0 else { return nil }
            return boundaries[index]
        }

        func span(_ range: NSRange) -> NSRange? {
            guard let start = offset(range.location), let end = offset(NSMaxRange(range)), start < end else { return nil }
            return NSRange(location: start, length: end - start)
        }

        func suffix(at index: Int) -> String? {
            guard let start = offset(index), start < raw.length, raw.character(at: start) == 0x5B else { return nil }
            let close = raw.range(of: "]", options: .literal, range: NSRange(location: start + 1, length: raw.length - start - 1))
            guard close.location != NSNotFound else { return nil }
            return raw.substring(with: NSRange(location: start, length: NSMaxRange(close) - start))
        }
    }

    static func heldHead(_ scan: B.HeldScan, raw: String) -> (model: String, lexeme: String?, suffix: String?)? {
        guard let first = scan.names.filter({ !$0.suffixForm && $0.range.location != NSNotFound }).min(by: {
            $0.range.location == $1.range.location ? $0.range.length > $1.range.length : $0.range.location < $1.range.location
        }) else { return nil }
        let body = scan.body as NSString
        let prefix = body.substring(to: first.range.location)
        guard prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || heldFront.test(prefix) else { return nil }
        let start = NSMaxRange(first.range)
        let rest = body.substring(from: start)
        let ns = rest as NSString
        if let setting = heldHeadSetting.matches(rest).first {
            let word = setting.range(at: 2)
            // Punctuation can itself be the list connector; a Korean closer
            // is consumed before looking for the connector.
            let closer = setting.range(at: 4)
            let listStart = closer.location == NSNotFound ? NSMaxRange(word) : NSMaxRange(closer)
            guard !heldList.test(ns.substring(from: listStart)) else { return nil }
            let range = NSRange(location: start + word.location, length: word.length)
            let inquiry = setting.range(at: 3).location != NSNotFound
                ? ServiceTierIntent.speedQuestion(range, in: body)
                : RoutingIntent.heldHeadEffortInquiry(range, in: body)
            guard !inquiry else { return nil }
            let suffix = setting.range(at: 1)
            return (first.model, ns.substring(with: word),
                    suffix.location == NSNotFound ? nil : RawOffsets(raw).suffix(at: start + suffix.location))
        }
        if heldHeadSuffix.test(rest) {
            return (first.model, nil, RawOffsets(raw).suffix(at: start))
        }
        return nil
    }

    // 8T-L55(b): record the quote pass's exact source ranges before a
    // later version rewrite can consume their replacement spaces.
    private static func collapsedQuoteRanges(_ body: String, known: Set<String>) -> [Range<Int>] {
        let units = Array(body.utf16) // already in the scan's normalized coordinates
        var mapped = RoutingIntent.MappedBody(units: units, map: units.indices.map { $0..<($0 + 1) })
        var collapsed: [Range<Int>] = []
        func recordCollapse(_ range: NSRange) {
            let start = mapped.map[range.location].lowerBound
            let end = mapped.map[NSMaxRange(range) - 1].upperBound
            collapsed.append(start..<end)
        }
        // Replay only the quote stage, in netBody's order and with its
        // literal-pin predicate. Neither literal pins nor alias ranges shield cuts.
        mapped.replace(RoutingIntent.rApostrophe.matches(mapped.string).map { ($0.range, "'") })
        let fences = RoutingIntent.rFence.matches(mapped.string).map { match -> (NSRange, String) in
            recordCollapse(match.range)
            return (match.range, " ")
        }
        mapped.replace(fences)
        for pattern in RoutingIntent.rQuotes {
            let text = mapped.string
            let ns = text as NSString
            let edits = pattern.matches(text).map { match -> (NSRange, String) in
                let content = ns.substring(with: match.range(at: 1))
                let literalPin = known.contains(where: { $0.lowercased() == content }) &&
                    (RoutingIntent.rLiteralPinBefore.test(ns, NSRange(location: 0, length: match.range.location)) ||
                     RoutingIntent.rLiteralPinAfter.test(ns, NSRange(location: NSMaxRange(match.range), length: ns.length - NSMaxRange(match.range))))
                if !literalPin { recordCollapse(match.range) }
                return (match.range, literalPin ? content : " ")
            }
            mapped.replace(edits)
        }
        return collapsed
    }

    // 8T-L57 N3: keep the first four distinct located occurrences in source order.
    // Ask v2 about the whole text with candidate ranges made opaque in place.
    private static func heldInUnresolvedSentence(_ scan: B.HeldScan, text: String, known: Set<String>) -> Bool {
        // 8T-L58 (b): v2 does not read collapsed quoted material. It is never cut, never opaque, and a name inside
        // it is no name for N3. 8T-L59 (b): one mark for every unit of that material, so each test is one look-up.
        let body = Array(scan.body.utf16)
        var quoted = [Bool](repeating: false, count: body.count)
        for range in collapsedQuoteRanges(scan.body, known: known) {
            for offset in range { quoted[offset] = true }
        }
        var first: [B.HeldName] = []
        for name in scan.names where !name.suffixForm && name.range.location != NSNotFound {
            if (name.range.location..<NSMaxRange(name.range)).allSatisfy({ quoted[$0] }) { continue }
            if first.contains(where: { $0.range == name.range && $0.model == name.model }) { continue }
            let index = first.firstIndex(where: { $0.range.location > name.range.location }) ?? first.endIndex
            if index < 4 {
                first.insert(name, at: index)
                if first.count > 4 { first.removeLast() }
            }
        }
        guard !first.isEmpty else { return false }
        // 8T-L59 (a): v2 normalizes what it is given, so the parts of the question it reads, its body, its scope and
        // its lines come from the text as received; the scan's offsets are placed in that text. `aligned` is false
        // when they have no place there: the scan's normal form then stands in for the received text (8T-L58 (c)).
        let source = Array(text.utf16)
        let offsets = RawOffsets(text)
        let received = offsets.offset(body.count) == source.count ? RoutingIntent.sourceReplay(text, knownModelIDs: known) : nil
        guard let replay = received ?? RoutingIntent.sourceReplay(scan.body, knownModelIDs: known) else { return false }
        let aligned = received != nil
        // 8T-L60: the first unit of every character of the received text. v2 writes its body character by character;
        // a unit of the body that comes from several characters is a rewrite of v2. 8T-L61 (j): written at the first
        // look at a piece of several units that hides something; a text whose candidates hold none never needs it.
        var starts: [Bool] = []
        func characterStarts() -> [Bool] {
            if starts.isEmpty {
                starts = [Bool](repeating: false, count: source.count)
                var cursor = 0
                for character in text {
                    starts[cursor] = true
                    cursor += String(character).utf16.count
                }
            }
            return starts
        }
        let scope = RoutingIntent.NetScope(body: replay.body)
        var cutUnits = Array(RoutingIntent.rSentenceDot.replace(scan.body, "\n").utf16)
        // Collapsed quoted material is never cut in this view (8T-L55 (b)).
        for offset in cutUnits.indices where quoted[offset] { cutUnits[offset] = 0x20 }
        // Blank every located name in a separate cut-view copy for the content test.
        var contentUnits = cutUnits
        for name in scan.names where name.range.location != NSNotFound {
            for offset in name.range.location..<NSMaxRange(name.range) { contentUnits[offset] = 0x20 }
        }
        // 8T-L57 (b)–(d): v2 reads the WHOLE text with one candidate (another sentence, or the
        // colon tail of an owned name's sentence) made opaque; when no single candidate decides, with ALL candidates
        // opaque. Over 4,000 units only the ALL question is asked.
        func content(_ range: Range<Int>) -> Bool {
            // Scalars, not units: a letter or a decimal digit beyond the BMP counts, a symbol there does not.
            String(decoding: contentUnits[range], as: UTF16.self).unicodeScalars.contains { scalar in
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: return true
                default: return false
                }
            }
        }
        // (a) only names on lines the whole text's scope owns. Names are in source order.
        var replayUnits = replay.body.utf16.makeIterator()
        var replayOffset = 0, line = 0
        var owned: [B.HeldName] = []
        for name in first {
            guard let start = aligned ? offsets.offset(name.range.location) : name.range.location else { continue }
            while replayOffset < replay.map.count && replay.map[replayOffset].upperBound <= start {
                if replayUnits.next() == 0x0A { line += 1 }
                replayOffset += 1
            }
            if replayOffset < replay.map.count, scope.owns(line) { owned.append(name) }
        }
        guard !owned.isEmpty else { return false }
        func isCut(_ unit: UInt16) -> Bool { unit == 0x0A || unit == 0x3B || unit == 0x21 || unit == 0x3F || unit == 0x3002 }
        var sentences: [Range<Int>] = []
        var open = 0
        for index in 0...cutUnits.count where index == cutUnits.count || isCut(cutUnits[index]) {
            if index > open { sentences.append(open..<index) }
            open = index + 1
        }
        // (b) Candidates in source order. A sentence without an owned name is one candidate. The colon tail of an
        // owned name's sentence is asked twice: from after its colon (the label colon of `X이 해줘: …` is a cue v2
        // reads and stays), then together with its colon (the colon of a setting such as `…, reasoning: turbo`
        // belongs to the refused words). `singles` is the order of the SINGLE questions (8T-L58 (a)).
        var singles: [Range<Int>] = [], afterColon: [Range<Int>] = [], withColon: [Range<Int>] = []
        for sentence in sentences {
            let inside = owned.filter { $0.range.location < sentence.upperBound && NSMaxRange($0.range) > sentence.lowerBound }
            guard let name = inside.first else {
                if content(sentence) {
                    singles.append(sentence); afterColon.append(sentence); withColon.append(sentence)
                }
                continue
            }
            // Both sides of the colon must have content outside held names.
            let end = min(NSMaxRange(name.range), sentence.upperBound)
            guard let colon = (end..<sentence.upperBound).first(where: { cutUnits[$0] == 0x3A }),
                  content(sentence.lowerBound..<colon), content((colon + 1)..<sentence.upperBound) else { continue }
            singles.append((colon + 1)..<sentence.upperBound); singles.append(colon..<sentence.upperBound)
            afterColon.append((colon + 1)..<sentence.upperBound); withColon.append(colon..<sentence.upperBound)
        }
        guard !singles.isEmpty else { return false }
        // An inert unit of the same UTF-8 width for every unit (U+007F, U+0080, U+E000, U+F0000).
        func inert(_ units: ArraySlice<UInt16>) -> [UInt16] {
            var result: [UInt16] = []
            result.reserveCapacity(units.count)
            var index = units.startIndex
            while index < units.endIndex {
                let unit = units[index]
                if unit < 0x80 {
                    result.append(0x7F)
                } else if unit < 0x800 {
                    result.append(0x80)
                } else if (0xD800...0xDBFF).contains(unit), index + 1 < units.endIndex, (0xDC00...0xDFFF).contains(units[index + 1]) {
                    result.append(0xDB80); result.append(0xDC00); index += 1
                } else {
                    result.append(0xE000)
                }
                index += 1
            }
            return result
        }
        let models = Set(owned.map(\.model))
        // 8T-L61 (a): every question is measured before it is asked. `wanted` is the body v2 writes for the text AS
        // RECEIVED, `masked` the same body with every unit inert. The body v2 writes for a question (its own two steps:
        // the net body, then the version rewrite) must be `wanted` unit for unit, each unit itself or its inert unit;
        // then v2 reads the question in the measure, the lines and the words outside the candidates that it reads in
        // the text. Where the scan's normal form stands in, the replay is that of the normal form, which v2 normalizes
        // a second time: the measure is still taken against the text's own body, so a question v2 would read in the
        // measure of the second normalization is not asked (limit (10)).
        let wanted = Array((aligned ? replay.body : RoutingIntent.versionQualifiedModelIDs(
            RoutingIntent.netBody(text, knownModelIDs: known), knownModelIDs: known, prefilter: true)).utf16)
        let masked = inert(wanted[...])
        func measured(_ question: String) -> Bool {
            let read = Array(RoutingIntent.versionQualifiedModelIDs(RoutingIntent.netBody(question, knownModelIDs: known),
                                                                    knownModelIDs: known, prefilter: true).utf16)
            guard read.count == wanted.count else { return false }
            for index in read.indices where read[index] != wanted[index] && read[index] != masked[index] { return false }
            return true
        }
        // v2 reads the whole text with the given candidates opaque: every unit of a candidate that is no white space
        // and no collapsed quoted material becomes an inert unit, so lines, words, the byte count and v2's own collapse
        // of quoted material stay. nil: v2 still refuses for another reason. true also when the question cannot be
        // asked (8T-L61 (c)): the name is held.
        // 8T-L61 (c), second part: `unsure` is set when v2 refuses, for another reason, a question that leaves a
        // token of a candidate as received. The token may belong to the refused words, so that question says nothing
        // about its candidate, and the ALL question would hide the line beside the token, the line v2 reads with it.
        // When no SINGLE question decides, the name is held and the ALL question is not asked.
        var unsure = false
        func verdict(_ ranges: [Range<Int>]) -> Bool? {
            var opaque = [Bool](repeating: false, count: body.count)
            for range in ranges {
                for index in range where !quoted[index] && Unicode.Scalar(UInt32(body[index]))?.properties.isWhitespace != true {
                    opaque[index] = true
                }
            }
            // The question, in one of two forms. (1) In v2's own measure (8T-L60): the units v2 reads are the units
            // of the text as received (v2 normalizes and rewrites them itself), and what the candidates hide is written
            // as v2's body has it: one inert unit for each unit of the source replay's body that comes from a hidden
            // received unit (an apostrophe, a version-qualified family name and a literal pin have the body's widths
            // and lines); the white space of the body stays. (2) When the scan has no place in the received text, or
            // an edge of an opaque stretch has none: the scan's normal form (8T-L58 (c)). Either form is asked only
            // when v2 writes for it the body it writes for the text (`measured`, 8T-L61).
            func sized(_ units: [UInt16]) -> String? {
                let question = String(decoding: units, as: UTF16.self)
                return question.utf8.count <= 64_000 ? question : nil
            }
            // The received units the candidates hide; nil when an edge of an opaque stretch has no place in the text.
            func hiddenUnits() -> [Bool]? {
                var hidden = [Bool](repeating: false, count: source.count)
                var index = 0
                while index < body.count {
                    var end = index + 1
                    while end < body.count, opaque[end] == opaque[index] { end += 1 }
                    if opaque[index] {
                        guard let from = offsets.offset(index), let to = offsets.offset(end), from <= to, to <= source.count else { return nil }
                        for unit in from..<to { hidden[unit] = true }
                    }
                    index = end
                }
                return hidden
            }
            // The received units of a stretch; a hidden unit among them becomes an inert unit of its own width.
            func append(_ lower: Int, _ upper: Int, _ hidden: [Bool], to units: inout [UInt16]) {
                var index = lower
                while index < upper {
                    var end = index + 1
                    while end < upper, hidden[end] == hidden[index] { end += 1 }
                    units.append(contentsOf: hidden[index] ? inert(source[index..<end]) : Array(source[index..<end]))
                    index = end
                }
            }
            func inBodyMeasure(_ hidden: [Bool]) -> String? {
                var units: [UInt16] = [], pending: [UInt16] = []
                units.reserveCapacity(source.count)
                // The received units a unit of the body stands for when the candidates hide it: all it comes from,
                // when one of the characters it comes from is hidden entirely. So what v2 writes from several characters
                // (a version-qualified family name, also one written across a line break, a literal pin) is hidden as a
                // whole. A character with an edge of a candidate inside it (a mark joined to a colon, to a cut or to the
                // closing mark of a quotation) hides nothing here: `append` writes it from the received text, its hidden
                // units inert in their own width, and collapsed quoted material beside it stays as received.
                // `before`: how many hidden units stand before each received unit, so a piece that hides nothing (a
                // collapsed paste of any length) is passed with one look-up.
                var before = [Int](repeating: 0, count: source.count + 1)
                for index in source.indices { before[index + 1] = before[index] + (hidden[index] ? 1 : 0) }
                var token = 0..<0, whole = false
                func stood(_ range: Range<Int>) -> Range<Int>? {
                    if range != token {
                        token = range; whole = false
                        var first = range.lowerBound
                        while first < range.upperBound, !whole, before[range.upperBound] > before[first] {
                            var next = first + 1
                            if next < range.upperBound {
                                let begins = characterStarts()
                                while next < range.upperBound, !begins[next] { next += 1 }
                            }
                            whole = before[next] - before[first] == next - first
                            first = next
                        }
                    }
                    return whole ? range : nil
                }
                var position = 0, place = 0
                for unit in replay.body.utf16 {
                    let from = stood(replay.map[place])
                    place += 1
                    guard let from else { continue }
                    if position < from.lowerBound {
                        units.append(contentsOf: inert(pending[...]))
                        pending.removeAll(keepingCapacity: true)
                        append(position, from.lowerBound, hidden, to: &units)
                    }
                    if Unicode.Scalar(UInt32(unit))?.properties.isWhitespace == true {
                        units.append(contentsOf: inert(pending[...]))
                        pending.removeAll(keepingCapacity: true)
                        units.append(unit)
                    } else {
                        pending.append(unit)
                    }
                    position = max(position, from.upperBound)
                }
                units.append(contentsOf: inert(pending[...]))
                append(position, source.count, hidden, to: &units)
                return sized(units)
            }
            func inNormalForm() -> String? {
                var units = body
                var index = 0
                while index < body.count {
                    var end = index + 1
                    while end < body.count, opaque[end] == opaque[index] { end += 1 }
                    if opaque[index] { units.replaceSubrange(index..<end, with: inert(body[index..<end])) }
                    index = end
                }
                return sized(units)
            }
            // The question for the marks as they stand.
            func written() -> String? {
                if aligned, let hidden = hiddenUnits(), let asked = inBodyMeasure(hidden) { return asked }
                return inNormalForm()
            }
            func white(_ index: Int) -> Bool { Unicode.Scalar(UInt32(body[index]))?.properties.isWhitespace == true }
            // A unit of a letter, a mark or a decimal digit; half of a character beyond the BMP counts as one.
            func lettered(_ index: Int) -> Bool {
                guard let scalar = Unicode.Scalar(UInt32(body[index])) else { return true }
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
                     .nonspacingMark, .spacingMark, .enclosingMark: return true
                default: return false
                }
            }
            // 8T-L61 (b): the token of a candidate that v2 can read together with the line after it or the line before
            // it, at a line break beside text that stays. `trailing`: the candidate ends at a line break and the text
            // after the break is not hidden: from the start of its last run of hidden letters, marks and digits to its
            // end (the colon of `model:`, the hyphen after a provider word, collapsed quoted material after the cue).
            // Otherwise: the candidate starts a line and the text before the break is not hidden: its first such run.
            // Never a run between white space: `brief,reasoning:turbo,use` holds the refused setting itself.
            func edgeToken(_ range: Range<Int>, _ marks: [Bool], trailing: Bool) -> Range<Int>? {
                func word(_ index: Int) -> Bool { marks[index] && lettered(index) }
                if trailing {
                    guard range.upperBound < body.count, body[range.upperBound] == 0x0A else { return nil }
                    var beyond = range.upperBound
                    while beyond < body.count, white(beyond) { beyond += 1 }
                    guard beyond < body.count, !marks[beyond] else { return nil }
                    var start = range.upperBound
                    while start > range.lowerBound, !word(start - 1) { start -= 1 }
                    guard start > range.lowerBound else { return nil }
                    while start > range.lowerBound, word(start - 1) { start -= 1 }
                    return start..<range.upperBound
                }
                guard range.lowerBound > 0, body[range.lowerBound - 1] == 0x0A else { return nil }
                var beyond = range.lowerBound - 1
                while beyond >= 0, white(beyond) { beyond -= 1 }
                guard beyond >= 0, !marks[beyond] else { return nil }
                var start = range.lowerBound
                while start < range.upperBound, !word(start) { start += 1 }
                guard start < range.upperBound else { return nil }
                var end = start
                while end < range.upperBound, word(end) { end += 1 }
                return start..<end
            }
            // 8T-L61 (a): a question that cannot be written (it would be larger than v2's size limit) or that v2 would
            // read in another measure than the text is not asked. (b): v2 reads the cue of a literal pin and the
            // provider word before a family name across a line break; a question that does not measure is written
            // again with the edge tokens left as received (the last ones, then the first ones, then both), and the
            // first of these that measures is asked. (c): when none does, the name is held.
            var question: String?
            var edged = false
            if let first = written() {
                if measured(first) {
                    question = first
                } else {
                    let marks = opaque
                    for (last, lead) in [(true, false), (false, true), (true, true)] where question == nil {
                        opaque = marks
                        var kept = false
                        for range in ranges {
                            for trailing in [true, false] where trailing ? last : lead {
                                guard let token = edgeToken(range, marks, trailing: trailing) else { continue }
                                for index in token where opaque[index] { opaque[index] = false; kept = true }
                            }
                        }
                        if kept, let again = written(), measured(again) { question = again; edged = true }
                    }
                }
            }
            guard let question else { return true }
            let part = RoutingIntent.parseV2Explained(question, knownModelIDs: known)
            if part.intent.valid, part.intent.state == "resolved" {
                if let model = part.intent.exactModel.map({ (ModelTiers.suffixBase($0) ?? $0).lowercased() }), models.contains(model) { return true }
                return false
            }
            if heldCause(part.reason, B.HeldScan(body: scan.body, names: owned), known: known) != nil { return true }
            if edged { unsure = true }
            return nil
        }
        // (d) SINGLE: the first eight questions one at a time, when the body v2 reads has at most 4,000 units
        // (collapsed quoted material is no part of that body). ALL: every candidate at once, the tails first from
        // after their colons, then with them.
        if replay.body.utf16.count <= 4_000 {
            for range in singles.prefix(8) {
                if let decided = verdict([range]) { return decided }
            }
            if unsure || afterColon.count == 1 { return unsure }
        }
        if let decided = verdict(afterColon) { return decided }
        return afterColon == withColon ? unsure : verdict(withColon) ?? unsure
    }

    enum HeldOutcome { case bind(model: String), hold(String), blank(B.HeldScan), netOnly }

    static func heldOutcome(text: String, raw: @autoclosure () -> String, scan supplied: B.HeldScan?, holdEffort: @autoclosure () -> String?,
                            input: B.Input, remaining: @autoclosure () -> String?, known: Set<String>, amendment: Bool,
                            onOperation: ((B.ReaderOperation) -> Void)? = nil, korean: @autoclosure () -> Bool) -> HeldOutcome? {
        // A negative original scan never needs the second (raw) envelope split.
        guard !amendment || supplied != nil else { return nil }
        let raw = raw()
        func scanRaw() -> B.HeldScan? { raw == text ? supplied : B.heldNameScan(raw, known: known, onOperation: onOperation) }
        let rawOnly = supplied == nil ? scanRaw() : nil
        guard supplied != nil || rawOnly != nil else { return nil }
        let scan = supplied ?? B.HeldScan(body: text.precomposedStringWithCanonicalMapping.lowercased(), names: [])
        let r = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        if r.intent.valid, r.intent.state == "resolved", let model = r.intent.exactModel,
           scan.names.contains(where: { !$0.suffixForm && $0.model == (ModelTiers.suffixBase(model) ?? model).lowercased() }) {
            return .bind(model: model)
        }
        let rawScan = (supplied == nil ? rawOnly : scanRaw()) ?? scan
        let head = heldHead(rawScan, raw: raw)
        if r.intent.state != "resolved", let model = heldCause(r.reason, scan, known: known) {
            // A verification replay consumes only the refusal decision.
            guard !input.heldExampleProbe else { return .hold("") }
            let body = rawScan.body as NSString
            let suffixHead = rawScan.names.first { name in
                guard !name.suffixForm, name.model == model, name.range.location != NSNotFound else { return false }
                let end = NSMaxRange(name.range)
                return end < body.length && body.character(at: end) == 0x5B
            }
            let suffix = head?.model == model && head?.suffix != nil
                ? head?.suffix : suffixHead.flatMap { RawOffsets(raw).suffix(at: NSMaxRange($0.range)) }
            return .hold(heldSentence(model: model, suffix: suffix, lexeme: head?.model == model ? head?.lexeme : nil,
                                      effort: holdEffort(), tier: input.serviceTierReading,
                                      input: input, remaining: remaining(), known: known, amendment: amendment, korean: korean()))
        }
        if let head {
            guard !input.heldExampleProbe else { return .hold("") }
            return .hold(heldSentence(model: head.model, suffix: head.suffix, lexeme: head.lexeme,
                                      effort: holdEffort(), tier: input.serviceTierReading,
                                      input: input, remaining: remaining(), known: known, amendment: amendment, korean: korean()))
        }
        if r.intent.state != "resolved", scan.names.contains(where: { !$0.suffixForm }) {
            let n1 = r.intent.exactModel.map { model in
                scan.names.contains { !$0.suffixForm && $0.model == (ModelTiers.suffixBase(model) ?? model).lowercased() }
            } ?? false
            let n2 = !n1 && (r.reason == .qualityWithSetting || r.reason == .conflicting) &&
                RoutingIntent.parseV2Explained(blanked(scan), knownModelIDs: known).intent.state == "resolved"
            // v2 did not read a text it refuses as invalid (over its size limit as received, or a NUL): no N3 question.
            if n1 || n2 || (r.reason != .invalidText && heldInUnresolvedSentence(scan, text: text, known: known)) {
                guard !input.heldExampleProbe else { return .hold("") }
                return .hold(RoutingIntent.unresolvedMessage(text, knownModelIDs: known, korean: korean()))
            }
        }
        if !scan.names.isEmpty, scan.names.allSatisfy({ $0.range.location == NSNotFound }) { return .netOnly }
        return .blank(scan)
    }

    struct HeldRefusal: Error { let sentence: String }

    static func exactEffort(model: String, legacy: String?, v2: String?, input: B.Input, remaining: @autoclosure () -> String?, korean: @autoclosure () -> Bool,
                            amendment: Bool) -> Result<String?, HeldRefusal> {
        guard isHeld(model) else { return .success(legacy) }
        let offered = B.offeredEfforts(model, input)
        let keepTier = input.serviceTierReading.flatMap { runnableTier($0, model: model, input: input) ? $0 : nil }
        if let unsupported = [v2, legacy].compactMap({ $0 }).first(where: { !offered.contains($0) }) {
            let refusedTier = keepTier == nil ? input.serviceTierReading : nil
            return .failure(HeldRefusal(sentence: notOffered(model, effort: unsupported, tier: refusedTier, input: input,
                                                              remaining: remaining(), korean: korean(),
                                                              amendment: amendment, keepTier: keepTier)))
        }
        if legacy == nil, let v2 { return .success(v2) }
        if let legacy, let v2, legacy != v2 {
            return .failure(HeldRefusal(sentence: twoReadings(model, legacy, v2, input: input, remaining: remaining(),
                                                                amendment: amendment, korean: korean(), keepTier: keepTier)))
        }
        return .success(legacy)
    }

    static func heldBinding(model: String, legacy: String?, v2: String?, newer: String? = nil, input: B.Input,
                            remaining: @autoclosure () -> String?, korean: @autoclosure () -> Bool, amendment: Bool) -> Reading {
        // A newer effort replaces both readings of the older request, but must still be offered.
        switch exactEffort(model: model, legacy: newer ?? legacy, v2: newer == nil ? v2 : nil,
                           input: input, remaining: remaining(), korean: korean(), amendment: amendment) {
        case .success(let effort): return (.exact(model), RoutingIntent(effort: effort, exactModel: model))
        case .failure(let refusal): return (.refused(refusal.sentence), RoutingIntent())
        }
    }

    static func offeredTier(_ tier: String, model: String, input: B.Input) -> Bool {
        if tier == "default" {
            return input.profiles.contains { $0.provider == "codex" && $0.model == model && $0.serviceTier == nil }
        }
        return input.profiles.contains { $0.provider == "codex" && $0.model == model && $0.serviceTier == tier }
    }

    static func runnableTier(_ tier: String, model: String, input: B.Input) -> Bool {
        offeredTier(tier, model: model, input: input) && (tier == "default" || B.serviceTierRuns(input, tier: tier, model: model))
    }

    static func offeredTiers(_ model: String, _ input: B.Input) -> [String] {
        ["priority", "ultrafast"].filter { runnableTier($0, model: model, input: input) }
    }

    static func tierLabel(_ tier: String) -> String { tier == "default" ? "Standard" : ServiceTiers.tiers[tier]?.label ?? tier }

    private struct ExamplePath: Equatable {
        let tile: String
        var marked = false
        var correction = false
    }

    private struct ExampleCandidate {
        let text: String
        let paths: [ExamplePath]
        let id: String?  // nil is MENTION: no naming, setting or refusal
        let effort: String?
        let tier: String?
        var retainedEffort: String? = nil
        var retainedTier: String? = nil
        var quoted: String { "「" + text + "」" }
    }

    /// 8T-L24/L26: check the instructed resend, not the display prefix alone.
    /// Availability (including auth, pins and quota) is outside this verifier.
    /// A rejected probe cannot render another held sentence or dispatch work.
    private static func verifiedExample(_ candidates: [ExampleCandidate], input: B.Input, remaining: String) -> ExampleCandidate? {
        let profileIDs = Set((input.heldExampleInventory?.profiles ?? input.profiles).map(\.model))
        return candidates.first { candidate in
            candidate.paths.allSatisfy { path in
                var probe = input
                probe.heldExampleProbe = true
                if let inventory = input.heldExampleInventory {
                    probe.profiles = inventory.profiles
                    probe.codexModels = inventory.codexModels
                }
                if path.correction {
                    guard !ExecutionSteering.isTaskReplacement(candidate.text) else { return false }
                    probe.request = ExecutionSteering.continuation(original: input.request, correction: candidate.text)
                    probe.providerPreference = path.tile == "auto"
                        ? ProviderRequest.autoProvider(forExecutionRequest: probe.request, latest: candidate.text) ?? "auto"
                        : path.tile
                    probe.providerCarried = path.tile == "auto" && probe.providerPreference != "auto" &&
                        ProviderRequest.directed(candidate.text) == nil
                } else {
                    probe.request = candidate.text + (candidate.id == nil || remaining.isEmpty ? "" : " " + remaining)
                    probe.providerCarried = false
                    // Fanout would leave the single-route entry entirely, even on a named tile.
                    guard !ProviderRequest.routesPerPart(probe.request), !RouteFanout.requestsProviderFanout(probe.request),
                          !RouteAllIntent.recognizes(probe.request), !RouteAllIntent.namesLocalRoute(probe.request)
                    else { return false }
                    probe.providerPreference = path.tile == "auto" && !path.marked
                        ? ProviderRequest.directed(probe.request) ?? "auto" : path.tile
                }
                probe.explicitRouteSurfaces = nil
                probe.explicitRouteIntents = nil
                probe.explicitRouteInstructions = nil
                probe.enableRoutingIntentV2 = input.enableRoutingIntentV2
                probe.routingIntentPolicyVersion = nil
                if path.marked {
                    guard !ExecutionSteering.isDirectCorrection(probe.request),
                          let version = RCCRoutingIntentIngress.versionForNewSubmission(provider: path.tile, request: probe.request,
                                                                                      hostEnabled: probe.enableRoutingIntentV2)
                    else { return false }
                    probe.routingIntentPolicyVersion = version
                }
                probe.correctionCheck = nil
                let speed = input.heldSpeed.liveReading(probe.request, known: profileIDs)
                guard speed.refusal == nil,
                      speed.tier == candidate.tier || (candidate.tier == nil && speed.tier == candidate.retainedTier) else { return false }
                probe.intentText = speed.intentText == probe.request ? nil : speed.intentText
                probe.serviceTierReading = speed.tier
                probe.serviceTierRefusal = speed.refusal?.rawValue
                probe = B.exampleWordInput(probe)
                if let id = candidate.id {
                    guard admitsModel(id, probe),
                          candidate.effort.map({ B.offeredEfforts(id, probe).contains($0) }) ?? true,
                          candidate.tier.map({ runnableTier($0, model: id, input: probe) }) ?? true else { return false }
                }
                func matchesEffort(_ effort: String?) -> Bool {
                    effort == candidate.effort || (candidate.effort == nil && effort == candidate.retainedEffort)
                }
                if path.marked {
                    guard let reading = B.intentV2(probe), reading.valid, reading.state == "resolved",
                          reading.modelFamily == nil, reading.allowedSurfaces.isEmpty,
                          !reading.requireNativeCeiling, reading.qualityTarget == nil else { return false }
                    return reading.exactModel == candidate.id && matchesEffort(reading.effort)
                }
                let reading = B.v1Reading(probe)
                let expected = candidate.id.map { B.V1ExactReading.exact($0) } ?? .none
                return reading.exact == expected &&
                    reading.intent.exactModel == candidate.id && reading.intent.modelFamily == nil &&
                    matchesEffort(reading.intent.effort)
            }
        }
    }

    private static func freshScopes(_ model: String, _ input: B.Input) -> [[ExamplePath]] {
        let tile = input.providerCarried ? "auto" : B.normalizedPreference(input.providerPreference)
        let auto = ExamplePath(tile: "auto")
        let marked = ExamplePath(tile: "auto", marked: true)
        if !admitsModel(model, input) {
            let provider = ExamplePath(tile: B.modelProvider(model, input) ?? tile)
            return [[auto, marked, provider], [provider], [marked]]
        }
        // Unmarked Auto can be a compatibility check, not a fresh destination.
        if tile == "auto" {
            if let provider = B.modelProvider(model, input) {
                return [[auto, marked], [marked], [ExamplePath(tile: provider)]]
            }
            return [[auto, marked], [marked]]
        }
        return [[ExamplePath(tile: tile)], [marked]]
    }

    private static func baseExample(_ model: String, korean: Bool) -> String {
        if ModelTiers.suffixBase(model) != nil {
            return korean ? "모델: \(model), 해줘:" : "model: \(model), do this:"
        }
        return String(RoutingIntent.unconfirmedExample(name: model, korean: korean).dropFirst().dropLast())
    }

    private static func settingExamples(_ model: String, effort: String?, tier: String?, korean: Bool) -> [String] {
        let modelKey = korean ? "모델" : "model"
        let effortKey = korean ? "리즈닝" : "reasoning"
        let assignment = "\(modelKey): \(model),"
        let ending = korean ? "해줘:" : "do this:"
        if let tier {
            let word = tier == "default" ? "standard" : tier == "priority" ? "fast" : tier
            let assigned = "speed: \(word), \(assignment)"
            if tier == "default" || ModelTiers.suffixBase(model) != nil { return [assigned] }
            return korean ? ["\(model) \(word)\(RoutingIntent.netRo(word)) 해줘:", assigned]
                          : [baseExample(model, korean: false) + ", speed: \(word),", assigned]
        }
        guard let effort else { return [] }
        let assigned = "\(assignment) \(effortKey): \(effort), \(ending)"
        if ModelTiers.suffixBase(model) != nil { return [assigned] }
        return korean ? ["\(model) \(effort)\(RoutingIntent.netRo(effort)) 해줘:", assigned]
                      : [baseExample(model, korean: false) + " reasoning: \(effort),"]
    }

    private static func runAdvice(_ spelling: String, id: String, effort: String?, tier: String?, input: B.Input,
                                  remaining: String, korean: Bool, allowBase: Bool = true, keepEffort: String? = nil,
                                  keepTier: String? = nil) -> ExampleCandidate? {
        let scopes = freshScopes(id, input)
        // Settings first: a composed base need not work in a scope where
        // the explicit setting form itself does. Never show an unverified base.
        let encodedTier = effort == nil ? tier : nil
        let texts = settingExamples(spelling, effort: effort, tier: encodedTier, korean: korean)
        let candidates = scopes.flatMap { paths in
            texts.map { ExampleCandidate(text: $0, paths: paths, id: id, effort: effort, tier: encodedTier,
                                         retainedEffort: keepEffort, retainedTier: keepTier ?? tier) }
        }
        if let qualified = verifiedExample(candidates, input: input, remaining: remaining) { return qualified }
        guard allowBase else { return nil }
        let bases = scopes.map {
            ExampleCandidate(text: baseExample(spelling, korean: korean), paths: $0, id: id, effort: nil, tier: nil,
                             retainedEffort: keepEffort ?? effort, retainedTier: keepTier ?? tier)
        }
        return verifiedExample(bases, input: input, remaining: remaining)
    }

    private static func retainedSettings(_ advice: ExampleCandidate?, effort: String?, tier: String?, korean: Bool) -> String {
        guard let advice else { return "" }
        var note = ""
        if let effort, advice.effort != effort {
            note += korean ? " 리즈닝 '\(effort)'은 필요하면 따로 지정해 줘." : " Set reasoning to '\(effort)' separately if needed."
        }
        if let tier, advice.tier != tier {
            note += korean ? " 속도 \(tierLabel(tier))는 필요하면 따로 지정해 줘." : " Set speed to '\(tierLabel(tier))' separately if needed."
        }
        return note
    }

    // STI masks speed inside display brackets; a bracket can also displace
    // an anchored reasoning head. Make the copied span explicit for settings.
    private static func settingCopyNote(_ advice: ExampleCandidate?, korean: Bool) -> String {
        guard advice != nil else { return "" }
        return korean ? " 맨 앞에 붙이는 예문은 괄호 안의 문장만 복사해 줘." : " Copy the prefix without its display brackets."
    }

    private struct RetryEdit {
        static let maxDisplayedCuts = 8
        var remaining: String
        var drops: [String] = []
        var complete = true

        mutating func remove(_ ranges: [NSRange]) -> Bool {
            let ns = remaining as NSString
            var spans: [NSRange] = []
            for range in ranges.sorted(by: { $0.location < $1.location }) {
                if let last = spans.last, NSMaxRange(last) >= range.location {
                    spans[spans.count - 1] = NSUnionRange(last, range)
                } else {
                    // L50(d): beyond this many distinct cuts, no displayed RUN.
                    guard spans.count < Self.maxDisplayedCuts else { complete = false; return false }
                    spans.append(range)
                }
            }
            // An exact quoted instruction must locate one occurrence, not
            // leave the owner guessing which identical text to remove.
            let count = spans.count
            spans = spans.filter { range in
                let fragment = ns.substring(with: range)
                let first = ns.range(of: fragment, options: .literal)
                guard first == range else { return false }
                let next = range.location + 1
                let suffix = NSRange(location: next, length: ns.length - next)
                return ns.range(of: fragment, options: .literal, range: suffix).location == NSNotFound
            }
            drops += spans.map { ns.substring(with: $0) }
            if !spans.isEmpty {
                var rebuilt = "", cursor = 0
                for span in spans {
                    rebuilt += ns.substring(with: NSRange(location: cursor, length: span.location - cursor))
                    cursor = NSMaxRange(span)
                }
                remaining = rebuilt + ns.substring(from: cursor)
            }
            return spans.count == count
        }

        func instruction(korean: Bool) -> String {
            guard !drops.isEmpty else { return "" }
            let spans = drops.map { "“" + $0 + "”" }.joined(separator: korean ? ", " : " and ")
            return korean ? " 다시 보내는 내용에서 \(spans) 부분만 빼 줘." : " Remove only \(spans) from the resent text."
        }
    }

    // A retry only removes ranges this sentence explicitly names. In particular,
    // no model heading, pasted work, or supported setting is stripped for RUN.
    private static func retryEdit(_ text: String, efforts: [String] = [], tier: String? = nil, headWord: String? = nil,
                                  input: B.Input) -> RetryEdit {
        var edit = RetryEdit(remaining: text)
        var speedCuts: [NSRange] = []
        if let tier {
            let speed = input.heldSpeed.liveSegment(text, known: Set(input.profiles.map(\.model)))
            if case .set(let value) = speed.decision, value == tier { speedCuts = speed.removed }
        }
        let ns = text as NSString
        let quoted = ServiceTierIntent.quotedRanges(text)
        var effortCuts: [NSRange] = []
        for effort in Set(efforts) {
            let spelling = NSRegularExpression.escapedPattern(for: effort)
            // The re-send body joins amendment segments by blank lines.
            // End a setting at that boundary without deleting the line break.
            let setting = RoutingIntent.reasoningContext + #"\s*+[:=]\s*+"# + spelling + #"(?![a-z0-9-])[,.]?(?:[ \t]++|(?=[\r\n]|$))"#
            effortCuts += RIPattern("(?i)" + setting).matches(text).map(\.range).filter { !ServiceTierIntent.inside($0, quoted) }
        }
        if let headWord {
            let speedHead = RIPattern("^(?:" + heldSpeed + ")$").test(headWord)
            let spelling = NSRegularExpression.escapedPattern(for: headWord)
            // Only the already-identified setting at a literal model head,
            // never a second occurrence in the work body.
            let literalHead = #"^\s*(?:(?:이번엔|이번에는|그럼|자|음|좋아|오케이|ok|okay|now|please|이제|일단|다시)\s*+,?\s*+)?(?:gpt|claude)-[a-z0-9.\-]+(?:\[[^\]]*\])?\s+("#
            let pattern = "(?i)" + literalHead + spelling + #"\s*(?:으로|로|(?=[,:]|$)))"#
            if (speedHead ? tier != nil && speedCuts.isEmpty : !efforts.isEmpty),
               let head = RIPattern(pattern).matches(text).first, !ServiceTierIntent.inside(head.range(at: 1), quoted) {
                let settingRange = head.range(at: 1)
                // A carried tier may have no locally consumed phrase in this body.
                // Its retry removes the same leading separator as an S1 edit,
                // not a dangling space before the retained head delimiter.
                if speedHead { speedCuts.append(ServiceTierIntent.s1Range(settingRange, in: ns)) }
                else { effortCuts.append(settingRange) }
            }
        }
        if !speedCuts.isEmpty, effortCuts.isEmpty, efforts.count == 1, let effort = efforts.first,
           let pattern = RoutingIntent.effortWords.first(where: { $0.effort == effort })?.pattern {
            // Exact binds have no head hint. A standalone directive can be
            // the rejected effort's edit, but only if it names one raw span.
            let directive = RIPattern(#"(?im)^[ \t]*+(use[ \t]++(?:"# + pattern + #")[ \t]++"# +
                                      RoutingIntent.reasoningContext + #"\.?)[ \t]*+$"#).matches(text)
            if directive.count == 1, let match = directive.first {
                let range = match.range(at: 1)
                if !ServiceTierIntent.inside(range, quoted), RoutingIntent.parse(ns.substring(with: range)).effort == effort {
                    effortCuts.append(range)
                }
            }
        }
        let allUnique = edit.remove(speedCuts + effortCuts)
        if tier != nil, !efforts.isEmpty {
            // A combined retry must actually remove both settings, not
            // merely pass readback after one ambiguous edit was omitted.
            edit.complete = edit.complete && !speedCuts.isEmpty && !effortCuts.isEmpty && allUnique
        }
        return edit
    }

    private static func freshBodyNote(amendment: Bool, korean: Bool) -> String {
        guard amendment else { return "" }
        return korean ? " 원래 요청과 수정 내용을 순서대로 이어서 넣고, 시스템 구분 문구는 빼 줘."
                      : " Include the original request followed by each correction in order, without the system headers."
    }

    private static func verifiedMention(_ model: String, input: B.Input, remaining: String,
                                        amendment: Bool, korean: Bool) -> String {
        let tile = B.normalizedPreference(input.providerPreference)
        var paths = [ExamplePath(tile: tile)]
        for path in [ExamplePath(tile: "auto"), ExamplePath(tile: "auto", marked: true)] +
            (freshScopes(model, input).first ?? []) where !paths.contains(path) {
            paths.append(path)
        }
        let known = B.knownModelIDs(input)
        let ns = remaining as NSString
        let name = NSRegularExpression.escapedPattern(for: model)
        let full = "(?i)" + #"(?:\buse\s+|(?:\bmodel|모델)\s*[:=]\s*)?`?"# + name +
            #"`?(?![a-z0-9.\-])(?:[ \t]+for[ \t]+this:|(?:으로|로|한테|에게)(?:[ \t]+해줘:)?|(?=[ \t,]|$))?"#
        let literal = RIPattern(full).matches(remaining).map(\.range)
        // L24/L32(a): uniqueness includes overlapping raw hits and text
        // outside the held scan. Check each exact displayed spelling once.
        let mention = "`" + model + "`"
        var seen = Set<NSRange>()
        var checkedText = Set<[UInt16]>()
        let spellingLimit = 8  // L40(d): only the first eight distinct candidate spellings.
        func tryMention(_ range: NSRange, spelling: String? = nil) -> String? {
            guard range.length > 0, seen.insert(range).inserted else { return nil }
            let displayed = ns.substring(with: range)
            guard checkedText.count < spellingLimit, checkedText.insert(Array(displayed.utf16)).inserted,
                  ns.range(of: displayed, options: .literal) == range else { return nil }
            let suffix = NSRange(location: range.location + 1, length: ns.length - range.location - 1)
            guard ns.range(of: displayed, options: .literal, range: suffix).location == NSNotFound else { return nil }
            if let spelling, displayed.precomposedStringWithCanonicalMapping.lowercased() != spelling { return nil }
            let send = ns.replacingCharacters(in: range, with: mention)
            let candidate = ExampleCandidate(text: send, paths: paths, id: nil, effort: nil, tier: nil)
            guard verifiedExample([candidate], input: input, remaining: "") != nil else { return nil }
            let edit = korean
                ? "“\(displayed)” 부분만 「\(mention)」으로 바꿔 \(amendment ? "새 요청으로 " : "")보내 줘."
                : "replace only “\(displayed)” with 「\(mention)」 and send \(amendment ? "a new request." : "it again.")"
            return (korean ? "\(model) 이야기만 하려면 " : "To talk about \(model) without running it, ") +
                edit + freshBodyNote(amendment: amendment, korean: korean)
        }
        // A successful literal directive needs no scan of the pasted work.
        for range in literal {
            if let advice = tryMention(range) { return advice }
            if checkedText.count == spellingLimit { return "" }
        }
        if let scan = B.heldNameScan(remaining, known: known) {
            let normalized = scan.body as NSString
            let offsets = RawOffsets(remaining)
            for name in scan.names where name.model == model && !name.suffixForm && name.range.location != NSNotFound {
                let spelling = normalized.substring(with: name.range)
                // A literal reference elsewhere must not hide a spelled head.
                guard literal.isEmpty || spelling != model else { continue }
                if let range = offsets.span(name.range), let advice = tryMention(range, spelling: spelling) { return advice }
                if checkedText.count == spellingLimit { return "" }
            }
        }
        return ""
    }

    private static func namesFreshDestination(_ advice: ExampleCandidate, _ input: B.Input) -> Bool {
        guard advice.paths.count == 1, let path = advice.paths.first else { return false }
        let tile = input.providerCarried ? "auto" : B.normalizedPreference(input.providerPreference)
        return path.marked || path.tile != tile
    }

    private static func destinationScope(_ path: ExamplePath, amendment: Bool, korean: Bool) -> String {
        let destination: (String, String)
        switch (path.tile, path.marked) {
        case (_, true): destination = ("v2가 켜진 Auto 타일에서 ", "on marked Auto ")
        case ("codex", false): destination = ("Codex 타일에서 ", "on the Codex tile ")
        case ("claude-chat", false): destination = ("Claude 채팅 타일에서 ", "on the Claude chat tile ")
        default: destination = ("Claude 타일에서 ", "on the Claude tile ")
        }
        return korean ? destination.0 + (amendment ? "새 요청으로 " : "")
                      : destination.1 + (amendment ? "as a new request " : "")
    }

    private static func runScope(_ model: String, _ input: B.Input, advice: ExampleCandidate? = nil,
                                 amendment: Bool, korean: Bool) -> String {
        if let advice, namesFreshDestination(advice, input), let path = advice.paths.first {
            return destinationScope(path, amendment: amendment, korean: korean)
        }
        let label = B.modelProvider(model, input) == "codex" ? "Codex" : "Claude"
        if !admitsModel(model, input) {
            return korean ? "Auto나 \(label) 타일에서 " + (amendment ? "새 요청으로 " : "")
                          : "on Auto or the \(label) tile " + (amendment ? "as a new request " : "")
        }
        return amendment ? (korean ? "새 요청으로 " : "as a new request ") : ""
    }

    static func speedsNote(_ model: String, _ input: B.Input, korean: Bool) -> String {
        let speeds = offeredTiers(model, input).map(tierLabel)
        let list = speeds.isEmpty ? (korean ? "없음" : "none") : speeds.joined(separator: ", ")
        return korean ? "\(model)의 속도: \(list)." : "Speed on \(model): \(list)."
    }

    static func registeredID(_ model: String, known: Set<String>) -> String? {
        known.first { $0.lowercased() == model.lowercased() }
    }

    static func unavailableModel(_ model: String, input: B.Input, remaining: String?, amendment: Bool, korean: Bool) -> String {
        let sentence = korean ? "\(model)\(RoutingIntent.netEun(model)) 여기서 쓸 수 없어서 아무 모델도 실행하지 않았어."
                              : "\(model) is not available here, so no model was run."
        return withMention(sentence, model, input: input, remaining: remaining, amendment: amendment, korean: korean)
    }

    private static func withMention(_ sentence: String, _ model: String, input: B.Input, remaining: String?, amendment: Bool, korean: Bool) -> String {
        guard let remaining else { return sentence }
        let mention = verifiedMention(model, input: input, remaining: remaining, amendment: amendment, korean: korean)
        return [sentence, mention].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func twoReadings(_ model: String, _ legacy: String, _ v2: String, input: B.Input, remaining: String?, amendment: Bool, korean: Bool, keepTier: String?) -> String {
        guard !input.heldExampleProbe else { return "" }
        let prefix: String
        var advice = ""
        let edit = remaining.map { retryEdit($0, efforts: [legacy, v2], input: input) }
        if korean {
            let particle = RoutingIntent.netEun(v2) == "은" ? "이" : "가"
            prefix = "\(model)에 리즈닝 '\(legacy)'와 '\(v2)'\(particle) 다르게 읽혀 아무 모델도 실행하지 않았어."
            if let edit, edit.complete {
                let choices = [legacy, v2].compactMap {
                    runAdvice(model, id: model, effort: $0, tier: nil, input: input, remaining: edit.remaining, korean: true, allowBase: false, keepTier: keepTier)
                }
                if choices.count == 2 {
                    let examples = choices.map { runScope(model, input, advice: $0, amendment: false, korean: true) + $0.quoted }
                    advice = " 하나를 골라 새 요청 맨 앞에 \(examples.joined(separator: " 또는 "))처럼 보내 줘." +
                        settingCopyNote(choices.first, korean: true)
                } else if let base = runAdvice(model, id: model, effort: nil, tier: nil, input: input, remaining: edit.remaining, korean: true, keepTier: keepTier) {
                    advice = " " + runScope(model, input, advice: base, amendment: true, korean: true) +
                        "맨 앞에 \(base.quoted)를 붙여 보내 줘. 리즈닝 '\(legacy)'와 '\(v2)' 중 하나만 직접 지정해 줘." +
                        settingCopyNote(base, korean: true)
                }
            }
        } else {
            prefix = "The request reads as both '\(legacy)' and '\(v2)' reasoning for \(model). Neither was chosen, so no model was run."
            if let edit, edit.complete, let base = runAdvice(model, id: model, effort: nil, tier: nil, input: input, remaining: edit.remaining, korean: false, keepTier: keepTier) {
                advice = " To run without selecting either level, send it " +
                    runScope(model, input, advice: base, amendment: amendment, korean: false) + "starting with \(base.quoted)." +
                    settingCopyNote(base, korean: false)
            }
        }
        return withMention(prefix + advice + (advice.isEmpty ? "" : (edit?.instruction(korean: korean) ?? "") +
            freshBodyNote(amendment: amendment, korean: korean)), model, input: input, remaining: remaining, amendment: amendment, korean: korean)
    }

    static func notOffered(_ model: String, effort: String?, tier: String?, input: B.Input, remaining: String?, korean: Bool,
                           amendment: Bool, mentionID: String? = nil, phrase: String? = nil, keepEffort: String? = nil,
                           keepTier: String? = nil, variantNote: String = "", exampleID: String? = nil) -> String {
        guard !input.heldExampleProbe else { return "" }
        let levels = B.offeredEfforts(model, input)
        let efforts = B.effortOrder.filter { levels.contains($0) }
        let word = tier.map(tierLabel) ?? effort ?? ""
        let edit = remaining.map { retryEdit($0, efforts: effort.map { [$0] } ?? [], tier: tier, headWord: phrase, input: input) }
        let label = tier != nil ? word : (korean ? "리즈닝 '\(word)'" : "'\(word)' reasoning")
        let list = efforts.isEmpty ? (korean ? "없음" : "none") : efforts.joined(separator: ", ")
        let reasoning = korean ? "\(model)의 리즈닝: \(list)." : "Reasoning on \(model): \(list)."
        var offered = effort == nil ? "" : reasoning
        if tier != nil {
            if !offered.isEmpty { offered += " " }
            offered += speedsNote(model, input, korean: korean)
        }
        let commandID = exampleID ?? model
        let base = edit.flatMap { edit in
            guard edit.complete else { return nil as ExampleCandidate? }
            return runAdvice(commandID, id: model, effort: nil, tier: nil, input: input, remaining: edit.remaining,
                             korean: korean, keepEffort: keepEffort, keepTier: keepTier)
        }
        let alternative: ExampleCandidate? = edit.flatMap { edit in
            // The offered-effort alternative keeps its existing Korean form.
            // For a refused tier with retained effort, give the tier alternative in either language.
            guard base != nil, korean || (effort == nil && tier != nil && keepEffort != nil) else { return nil }
            return effort != nil
                ? efforts.lazy.compactMap { runAdvice(commandID, id: model, effort: $0, tier: nil, input: input,
                    remaining: edit.remaining, korean: true, allowBase: false, keepTier: keepTier) }.first
                : offeredTiers(model, input).lazy.compactMap { runAdvice(commandID, id: model, effort: nil, tier: $0, input: input,
                    remaining: edit.remaining, korean: korean, allowBase: false, keepEffort: keepEffort) }.first
        }
        let prefix: String
        if let tier, offeredTier(tier, model: model, input: input), !runnableTier(tier, model: model, input: input) {
            prefix = B.serviceTierRunMessage(input, tier: tier, model: model, korean: korean)
        } else if tier != nil, B.modelProvider(model, input) == "claude" {
            prefix = korean ? "\(model)\(RoutingIntent.netEun(model)) Claude 모델이라 \(label)\(RoutingIntent.netEul(label)) 쓸 수 없어서 아무 모델도 실행하지 않았어."
                            : "\(model) is a Claude model and cannot use \(label), so no model was run."
        } else {
            let particle = RoutingIntent.netEun(word) == "은" ? "이" : "가"
            prefix = korean ? "\(model)에는 \(label)\(particle) 없어서 아무 모델도 실행하지 않았어."
                            : "\(model) has no \(label), so no model was run."
        }
        let refusedEffort = effort.flatMap { level -> String? in
            guard tier != nil else { return nil }
            return korean ? " \(model) 모델은 리즈닝 '\(level)'도 지원하지 않아."
                          : " \(model) also does not offer '\(level)' reasoning."
        } ?? ""
        var advice = ""
        if let base {
            let scope = runScope(model, input, advice: base, amendment: amendment, korean: korean)
            let other = alternative.flatMap { option -> String? in
                // Korean inherits the preceding destination unless we name
                // another one. Share it only if the alternate verified there.
                if base.paths.allSatisfy({ option.paths.contains($0) }) {
                    return korean ? "붙이거나 " + option.quoted + "처럼 보내 줘."
                                  : " or starting with " + option.quoted + "."
                }
                guard let path = option.paths.first(where: { $0.marked || $0.tile != "auto" }) else { return nil }
                let alternativeScope = destinationScope(path, amendment: amendment, korean: korean)
                if korean { return "붙이거나 " + alternativeScope + option.quoted + "처럼 보내 줘." }
                return ", or send it " + alternativeScope + "starting with " + option.quoted + "."
            } ?? (korean ? "붙여 보내 줘." : ".")
            advice = korean
                ? " \(scope)맨 앞에 \(base.quoted)\(RoutingIntent.netEul(base.quoted)) " + other
                : " Send it \(scope)starting with \(base.quoted)" + other
        }
        let note = retainedSettings(base, effort: keepEffort, tier: keepTier, korean: korean) + settingCopyNote(base, korean: korean)
        return withMention(prefix + refusedEffort + variantNote + " " + offered + advice + note + (advice.isEmpty ? "" :
            (edit?.instruction(korean: korean) ?? "") + freshBodyNote(amendment: amendment, korean: korean)), mentionID ?? model,
                           input: input, remaining: remaining, amendment: amendment, korean: korean)
    }

    static func heldSentence(model: String, suffix: String?, lexeme: String?, effort: String?, tier: String?, input: B.Input, remaining: String?,
                             known: Set<String>, amendment: Bool, korean: Bool) -> String {
        guard !input.heldExampleProbe else { return "" }
        let named = model + (suffix ?? "")
        let variant = registeredID(named, known: known)
        guard let id = variant ?? registeredID(model, known: known) else {
            return unavailableModel(named, input: input, remaining: remaining, amendment: amendment, korean: korean)
        }
        let variantNote = variant == nil
            ? (korean ? " \(named)\(RoutingIntent.netEun(named)) 여기서 쓸 수 없어서 기본 모델은 \(id)야."
                      : " \(named) is not available here, so the base model is \(id).")
            : ""
        let commandID = variant == nil ? id : named
        // L36(d): HEAD can hold a name and locate its spelling for an edit;
        // only the supplied carry from the installed readers can set effort or tier.
        let level = effort.flatMap { B.offeredEfforts(id, input).contains($0) ? $0 : nil }
        if let tier, !runnableTier(tier, model: id, input: input) {
            return notOffered(id, effort: level == nil ? effort : nil, tier: tier, input: input, remaining: remaining, korean: korean, amendment: amendment,
                              mentionID: named, phrase: lexeme, keepEffort: level, variantNote: variantNote, exampleID: commandID)
        }
        if let effort, level == nil {
            return notOffered(id, effort: effort, tier: nil, input: input, remaining: remaining, korean: korean, amendment: amendment,
                              mentionID: named, phrase: lexeme, keepTier: tier, variantNote: variantNote, exampleID: commandID)
        }
        let ro = RoutingIntent.netRo(commandID)
        let namedRo = RoutingIntent.netRo(named)
        let provider = B.modelProvider(id, input) == "codex" ? "Codex" : "Claude"
        let first = amendment ? (korean ? "처음 요청의 " : "In the original request, ") : ""
        let admitted = admitsModel(id, input)
        let prefix: String
        if admitted {
            prefix = korean
                ? "\(first)\(named)\(namedRo) 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어."
                : "\(first)\(amendment ? "it" : "It") is not clear whether \(named) should run this request, so nothing was run."
        } else {
            let tile = provider == "Codex" ? "Claude" : "Codex"
            prefix = korean
                ? "\(named)\(RoutingIntent.netEun(named)) \(provider) 모델이라 이 \(tile) 타일에서는 아무것도 실행하지 않았어."
                : "\(named) is a \(provider) model, so nothing was run on this \(tile) tile."
        }
        guard let remaining else { return prefix + variantNote }
        let advice = runAdvice(commandID, id: id, effort: effort, tier: tier, input: input, remaining: remaining, korean: korean)
        let tile = B.normalizedPreference(input.providerPreference)
        let correction: ExampleCandidate?
        if amendment, admitted, tier == nil, tile != "auto", !input.providerCarried, let provider = B.modelProvider(id, input) {
            correction = verifiedExample([
                ExampleCandidate(text: ModelCorrection.correctionExample(.id(id), provider: provider, effort: effort, korean: korean),
                                 paths: [ExamplePath(tile: tile, correction: true), ExamplePath(tile: "auto", correction: true)],
                                 id: id, effort: effort, tier: nil),
            ], input: input, remaining: remaining)
        } else { correction = nil }
        guard let advice else {
            if let correction {
                let edit = korean ? " 다음 수정으로 \(correction.quoted) 안의 문장을 보내 줘."
                                  : " Send the text inside \(correction.quoted) as the next correction."
                return withMention(prefix + variantNote + edit, named, input: input, remaining: remaining, amendment: amendment, korean: korean)
            }
            return withMention(prefix + variantNote, named, input: input, remaining: remaining, amendment: amendment, korean: korean)
        }
        let scope = runScope(id, input, advice: advice, amendment: amendment, korean: korean)
        let command = advice.quoted
        let particle = RoutingIntent.netEul(command)
        let notes = retainedSettings(advice, effort: effort, tier: tier, korean: korean) + settingCopyNote(advice, korean: korean)
        let head: String
        if let correction {
            head = korean
                ? "\(correction.quoted) 안의 문장을 다음 수정으로 보내거나 \(scope)맨 앞에 \(command)\(particle) 붙여 보내 줘."
                : "send the text inside \(correction.quoted) as the next correction, or " +
                    (namesFreshDestination(advice, input) ? "send it \(scope)starting with \(command)." : "send a new request starting with \(command).")
        } else {
            head = korean
                ? "\(scope)맨 앞에 \(command)\(particle) 붙여 \(admitted && !amendment ? "다시 " : "")보내 줘."
                : (admitted && !namesFreshDestination(advice, input)
                   ? (amendment ? "send a new request starting with \(command)." : "send it again starting with \(command).")
                   : "send it \(scope)starting with \(command).")
        }
        let run = korean ? " \(commandID)\(ro) 실행하려면 \(head)" : " To run it on \(commandID), \(head)"
        return withMention(prefix + variantNote + run + notes + freshBodyNote(amendment: amendment, korean: korean), named, input: input, remaining: remaining, amendment: amendment, korean: korean)
    }

    static func heldClauses(model: String, effort: String?, tier: String?, input: B.Input, korean: Bool,
                            sourceExactEffort: String? = nil, remaining: @autoclosure () -> String?, amendment: Bool) -> String {
        guard !input.heldExampleProbe, let remaining = remaining() else { return "" }
        guard let id = registeredID(model, known: B.knownModelIDs(input)) else {
            return unavailableModel(model, input: input, remaining: remaining, amendment: amendment, korean: korean)
        }
        let speed = tier.flatMap { runnableTier($0, model: model, input: input) ? $0 : nil }
        let offered = B.offeredEfforts(model, input)
        let level = effort.flatMap { offered.contains($0) ? $0 : nil }
        let omitted = [effort, sourceExactEffort].compactMap { $0 }.filter { !offered.contains($0) }
        let edit = retryEdit(remaining, efforts: omitted, tier: speed == nil ? tier : nil, input: input)
        guard edit.complete,
              let advice = runAdvice(model, id: id, effort: level, tier: speed, input: input, remaining: edit.remaining, korean: korean) else {
            return verifiedMention(model, input: input, remaining: remaining, amendment: amendment, korean: korean)
        }
        let scope = runScope(model, input, advice: advice, amendment: amendment || !admitsModel(model, input), korean: korean)
        let notes = retainedSettings(advice, effort: level, tier: speed, korean: korean) + settingCopyNote(advice, korean: korean)
        let replace = edit.instruction(korean: korean) + (tier != nil && speed == nil ? " " + speedsNote(model, input, korean: korean) : "")
        let run = korean
            ? "\(model)\(RoutingIntent.netRo(model)) 실행하려면 \(scope)맨 앞에 \(advice.quoted)\(RoutingIntent.netEul(advice.quoted)) 붙여 보내 줘.\(notes)\(replace)"
            : "To run it on \(model), send it \(scope)starting with \(advice.quoted).\(notes)\(replace)"
        return withMention(run + freshBodyNote(amendment: amendment, korean: korean), model, input: input,
                           remaining: remaining, amendment: amendment, korean: korean)
    }

    /// The reading of a continuation's `segments` (latest first, the last one the original): 6b's reading of every
    /// segment, read once, then the latest correction's answer gate on it (S6D-L16); `legacy` (the whole text's legacy
    /// reading) when no segment speaks about the model.
    static func read(_ input: B.Input, segments: [String], rawOriginal: () -> String, onBlankOriginal: ((String) -> Void)?,
                     source: B.Input, remaining: () -> String?, onOperation: ((B.ReaderOperation) -> Void)?,
                     known: Set<String>, legacy: RoutingIntent, outputLanguage: String,
                     onOutOfScopeOriginalEffort: ((String?) -> Void)? = nil, onOutOfScopeCorrection: ((Int) -> Void)? = nil) -> Reading {
        // Fix design T5-D1 (with S6D-L14, FIXES-8A A-2/A-n3, cross-release-2 and D6): one language per correction thread,
        // the one request-language rule's on the whole request (`OS1ReplyLanguage.sentenceIsKorean`); every sentence this
        // reading writes takes it, so it is the language of the receipt note, the CLI reply and explicitConstraintMessage.
        let korean = OS1ReplyLanguage.sentenceIsKorean(for: input.request, outputLanguage: outputLanguage)
        // Fix design T4-D1 (proposed S6D-L16, amends S6-L78, S6-L79 and S6D-L7): 6b's reading of the whole continuation,
        // read once, first; it reads no answer, and the latest correction reads as none in it.
        var cachedOriginal: B.HeldScan?
        var scannedOriginal = false
        func originalScan() -> B.HeldScan? {
            if !scannedOriginal {
                cachedOriginal = B.heldNameScan(segments.last ?? input.request, known: known, onOperation: onOperation)
                scannedOriginal = true
            }
            return cachedOriginal
        }
        let reading = readSegments(segments[...], rawOriginal: rawOriginal, originalScan: originalScan, onBlankOriginal: onBlankOriginal,
                                   input: input, source: source, remaining: remaining, onOperation: onOperation, known: known, korean: korean,
                                   onOutOfScopeOriginalEffort: onOutOfScopeOriginalEffort, onOutOfScopeCorrection: onOutOfScopeCorrection)
        // Lead decisions S6-L78 and S6-L79 (release 6c) and S6D-L7 (release 6d, item 3), as S6D-L16 amends them: the local
        // reader's answer counts for the newest segment of the whole continuation only, when 6b reads nothing from it
        // (`CorrectionCheck.readsNothing`) or only an effort (`CorrectionCheck.effortReading`; the host asked it the effort
        // question). Read as asking (yes) or perhaps asking (unsure) to change, choose, avoid or exclude a model, a provider
        // or the effort (an effort correction: the model or the provider as well), it is refused with the sentence that
        // says how to say it (`refusal`, `effortRefusal`), in the thread's language (T5-D1), when the older segments carry
        // a constraint on the reading that would run (`olderConstraint`): it binds an exact id (in or out of scope) or a
        // family, or, for a correction 6b reads nothing from, an effort (an effort correction's reading carries that
        // correction's own effort, never an older constraint); or an older segment names an effort or a family or directs a
        // provider. The sentence's example word follows that reading (S6-L90). No answer, "no", no constraint: that reading.
        // A reading 6b itself refuses stands with 6b's own sentence (refused either way).
        if segments.count > 1, let answer = input.correctionCheck?[segments[0]], answer != .no {
            let nothing = CorrectionCheck.readsNothing(segments[0], knownModelIDs: known)
            if nothing || CorrectionCheck.effortReading(segments[0], knownModelIDs: known) {
                let older = segments[1...]
                let basis: Reading? = nothing ? reading : reading.map { (exact: $0.exact, intent: RoutingIntent(modelFamily: $0.intent.modelFamily, exactModel: $0.intent.exactModel)) }
                if olderConstraint(older, basis, originalScan: originalScan) == true {
                    let codex = exampleNamesCodex(older, basis, input: input)  // the thread's `korean` (T5-D1)
                    // Fix design T6-2: on Claude chat with no chat row, the sentence names the full lane.
                    let chatClosed = B.normalizedPreference(input.providerPreference) == "claude-chat" && !B.chatRowsAllowed(input)
                    // Lead decision S6D-L16 (option b): the 6c refusal's model example takes the leveled form when the plain one,
                    // sent as the next correction, would not run; the check reads that thread by words only.
                    let leveled = nothing && !plainModelExampleRuns(input, segments: segments, codex: codex,
                                                                          korean: korean, outputLanguage: outputLanguage)
                    return (.refused(nothing ? CorrectionCheck.refusal(korean: korean, codex: codex, chatLaneClosed: chatClosed, leveled: leveled)
                                             : CorrectionCheck.effortRefusal(korean: korean, codex: codex, chatLaneClosed: chatClosed)), RoutingIntent())
                }
            }
        }
        if let reading { return reading }
        // Lead decision S6D-L13 (release 6d): no segment speaks about the model, so the whole text's legacy reading
        // stands, except the effort: the newest segment that names any effort decides it, with its one effort, or
        // none when it names two or more (fix design T4-D2); an older segment's effort is superseded, never merged
        // with it and never taken past that segment.
        var intent = legacy
        let newest = newestEffort(segments)
        if newest.named { intent.effort = newest.effort }
        return (.none, intent)
    }

    /// Lead decision S6D-L16 (EXAMPLE-BINDS, option b): whether the 6c refusal's plain model example
    /// (`CorrectionCheck.modelExample`, the thread's word and language), sent as the next correction, would run: the
    /// hypothetical continuation `[example] + segments` is read by words only (the reader's answers are dropped, so no
    /// answer is read and no question is asked; the example is a template 6b reads, so the answer gate never sees it). On
    /// the Auto tile the provider is the one the App's Auto rule reads from that thread (`ProviderRequest.autoProvider`),
    /// as when the owner sends it; a tile keeps its preference. Refused, unresolved or held out of scope: it would not run.
    static func plainModelExampleRuns(_ input: B.Input, segments: [String], codex: Bool, korean: Bool, outputLanguage: String) -> Bool {
        let example = CorrectionCheck.modelExample(codex ? "sol" : "opus", korean: korean, leveled: false)
        var next = input
        next.request = ExecutionSteering.continuation(original: input.request, correction: example)
        next.correctionCheck = nil
        let task = B.normalizedPreference(input.providerPreference)
        let taskProvider: String? = task == "codex" ? "codex" : ["claude", "claude-chat"].contains(task) ? "claude" : nil
        let latest = segments.first ?? input.request
        if taskProvider == nil || ProviderRequest.autoProvider(forExecutionRequest: input.request, latest: latest) == taskProvider {
            next.providerPreference = ProviderRequest.autoProvider(forExecutionRequest: next.request, latest: example) ?? "auto"
        }
        switch B.v1Reading(next, outputLanguage: outputLanguage).exact {
        case .refused, .unresolved, .outOfScope: return false
        case .none, .exact: return true
        }
    }

    /// Fix design T4-D2 (S6D-L13 as amended, with S6D-L2): the effort of the newest segment (latest first) that names any
    /// effort: exactly one decides; two or more different ones cancel (no effort, as 72f871b2 read the thread); an older
    /// effort is never taken past that segment. `named`: some segment names an effort.
    static func newestEffort<S: Sequence>(_ segments: S) -> (named: Bool, effort: String?) where S.Element == String {
        for segment in segments {
            let efforts = RoutingIntent.effortIntents(segment)
            if !efforts.isEmpty { return (true, efforts.count == 1 ? efforts.first : nil) }
        }
        return (false, nil)
    }

    /// Lead decision S6-L78 (release 6c), as S6D-L16 amends it: whether the older segments (`older`) carry a constraint
    /// on the reading that would run (`reading`: 6b's reading of the whole continuation, in which the latest correction
    /// reads as none; for an effort correction without that correction's effort): their reading binds an exact id (in or out of scope), a
    /// family or an effort, or one of them names a family or an effort, or directs a provider (lead decision
    /// S6-L84: `ProviderRequest.directed` is not nil; a provider word alone, such as a transcript or a product
    /// the work mentions, is no constraint). Nil when that reading is refused or unresolved (the correction is
    /// refused either way, with 6b's own sentence).
    static func olderConstraint(_ older: ArraySlice<String>, _ reading: Reading?,
                                originalScan: () -> B.HeldScan?) -> Bool? {
        if let reading {
            switch reading.exact {
            case .refused, .unresolved: return nil
            case .exact, .outOfScope: return true
            case .none: break
            }
            if reading.intent.exactModel != nil || reading.intent.modelFamily != nil || reading.intent.effort != nil { return true }
        }
        guard let scan = originalScan() else {
            return older.contains { segment in
                let words = RoutingIntent.parse(segment)
                return words.effort != nil || words.modelFamily != nil || ProviderRequest.directed(segment) != nil
            }
        }
        return older.indices.contains { index in
            let segment = older[index]
            var words = RoutingIntent.parse(index == older.endIndex - 1 ? legacyBlanked(scan) : segment)
            if index == older.endIndex - 1 {
                words.effort = cappedEffort(words.effort, unblanked: RoutingIntent.parse(segment).effort)
            }
            return words.effort != nil || words.modelFamily != nil || ProviderRequest.directed(segment) != nil
        }
    }

    /// Lead decision S6-L90 (fix round 6c-2b): which model word the sentence's example shows, so that the
    /// example, sent as the next correction, binds and the thread stays on its provider: "sol" (true) or
    /// "opus". On a Codex or a Claude tile the tile is the thread's provider (a model of the other provider is
    /// held there, never bound, and a provider the words direct does not move the task), so the tile decides.
    /// On the Auto tile the thread decides: the provider of the model the reading that would run binds (S6D-L16)
    /// (an exact id's, a family word's), else the provider the newest older segment that directs one names;
    /// with neither, "opus".
    static func exampleNamesCodex(_ older: ArraySlice<String>, _ reading: Reading?, input: B.Input) -> Bool {
        let task = B.normalizedPreference(input.providerPreference)
        guard task == "auto" else { return task == "codex" }
        if let reading {
            if case .exact(let model) = reading.exact, let provider = B.modelProvider(model, input) { return provider == "codex" }
            if let model = reading.intent.exactModel, let provider = B.modelProvider(model, input) { return provider == "codex" }
            if let family = reading.intent.modelFamily { return RoutingIntent.openAIFamilies.contains(family) }
        }
        if let provider = older.lazy.compactMap({ ProviderRequest.directed($0) }).first { return provider == "codex" }
        return false
    }

    /// Fix design T7-D3 (with critic conflict 4): what an item-4 sentence's examples restate, from the reading of the rest
    /// of the thread (`reading`, the walk past the item-4 segments): the model (an id of the tile's provider, an id of the
    /// `other` provider held out of scope on the tile, a family) with its provider, and the effort (`newestEffort`'s when
    /// no other segment speaks about the model). Nil for a refused or unresolved rest, or an id out of scope on the tile's
    /// own provider (6b's sentence then stands).
    static func kept(_ reading: Reading?, segments: ArraySlice<String>, other: String, input: B.Input)
        -> (model: ModelCorrection.Target?, provider: String?, effort: String?)? {
        guard let reading else { return (nil, nil, newestEffort(segments).effort) }
        switch reading.exact {
        case .refused, .unresolved: return nil
        case .exact(let model): return (.id(model), B.modelProvider(model, input), reading.intent.effort)
        case .outOfScope(let model):
            guard B.modelProvider(model, input) == other else { return nil }
            return (.id(model), other, reading.intent.effort)
        case .none:
            guard let family = reading.intent.modelFamily else { return (nil, nil, reading.intent.effort) }
            return (.family(family), ModelCorrection.familyProvider(family), reading.intent.effort)
        }
    }

    /// The segments, latest first (the last one the original), as S6-L45 reads them (6b's reading: no answer of
    /// the local reader is read here); nil when no segment speaks about the model (the whole text's legacy
    /// reading then stands). The answer gate (S6D-L16) judges this reading of the whole continuation.
    static func readSegments(_ segments: ArraySlice<String>, rawOriginal: () -> String, originalScan: () -> B.HeldScan?,
                             onBlankOriginal: ((String) -> Void)?, input: B.Input, source: B.Input, remaining: () -> String?,
                             onOperation: ((B.ReaderOperation) -> Void)?, known: Set<String>, korean: Bool,
                             onOutOfScopeOriginalEffort: ((String?) -> Void)? = nil, onOutOfScopeCorrection: ((Int) -> Void)? = nil) -> Reading? {
        let task = B.normalizedPreference(input.providerPreference)
        // Lead decision S6D-L5 (release 6d, item 4) as fix design T7-D1 amends it: the owner's tile ("codex", "claude"; nil
        // on Auto). A provider the App derives from the words on the Auto tile is never a tile: the builder recognises the
        // tile by the App's own Auto rule (critic conflict 19, `ProviderRequest.autoProvider` over the whole continuation).
        let taskProvider: String? = task == "codex" ? "codex" : ["claude", "claude-chat"].contains(task) ? "claude" : nil
        let tile: String? = taskProvider.flatMap { provider in
            let latest = segments.first ?? input.request
            return ProviderRequest.autoProvider(forExecutionRequest: input.request, latest: latest) == provider ? nil : provider
        }
        // Fix design T6-2, lead decision 3 (T6 OQ4, critic conflict 16): on Claude chat with no chat row, every correction
        // sentence 6d shows ends with the full lane's label.
        let chatClosed = task == "claude-chat" && !B.chatRowsAllowed(input)
        // Lead decisions S6D-L2 and S6D-L3 (release 6d, item 2): a refusal that is not the latest segment's says so first
        // (`ModelCorrection.earlierPrefix`) and is rendered in the thread's language (fix design T5-D1), without its own "nothing
        // was run" clause. `sentence(korean, prefixed)` renders the refusal.
        func say(_ index: Int, _ segment: String, _ sentence: (_ korean: Bool, _ prefixed: Bool) -> String) -> String {
            let advice = CorrectionCheck.chatLaneAdvice(korean: korean, closed: chatClosed)
            guard index != segments.startIndex else { return sentence(korean, false) + advice }
            return ModelCorrection.earlierPrefix(korean: korean) + sentence(korean, true) + advice
        }
        func sixB(_ segment: String, korean: Bool, prefixed: Bool) -> String {
            guard case .refused(let text) = ModelCorrection.readCorrection(segment, knownModelIDs: known, korean: korean, prefixed: prefixed) else { return "" }
            return text
        }
        // Fix design T7-D2: the newest item-4 segment the walk went past (a correction on the owner's tile that 6b refuses
        // for words that name the other provider or one of its models), and the effort of the segments newer than it.
        var pending: (index: Int, segment: String, words: ModelCorrection.OtherProviderWords, newer: String?, tile: String)? = nil
        /// Fix design T3 (S6D-L4a) with critic conflict 3: what a correction says about the effort, the one classifier of
        /// S6D-L2's supersede and S6D-L4's answer. It speaks about the effort when the legacy reading finds an effort
        /// intent in it or it holds one of ModelCorrection's effort words (S6-L77's count: 'reasoning', '리즈닝', '최대');
        /// it names exactly one level when 6b reads it as none and the legacy reading has exactly one effort intent, or it
        /// is a template with its own level; any other effort talk is unclear (several levels, an effort word with no
        /// legacy level, a refused correction with an effort word). The reading here only classifies (a fixed language).
        enum Said: Equatable { case nothing, unclear, named(String) }
        func look(_ segment: String) -> (reading: ModelCorrection.Reading, analysis: ModelCorrection.Analysis) {
            (ModelCorrection.readCorrection(segment, knownModelIDs: known, korean: false, prefixed: false), ModelCorrection.analyze(segment, knownModelIDs: known))
        }
        func said(_ segment: String) -> Said {
            let (reading, analysis) = look(segment), intents = RoutingIntent.effortIntents(segment)
            switch reading {
            case .template(_, let own): if let level = own ?? RoutingIntent.parse(segment).effort { return .named(level) }
            case .none: if intents.count == 1, let level = intents.first { return .named(level) }
            case .refused: break
            }
            return !intents.isEmpty || !analysis.efforts.isEmpty ? .unclear : .nothing
        }
        /// T4-D3 with critic conflict 3: what the newest segment of `range` (latest first) that speaks about the effort says.
        func newestSaid(_ range: Range<Int>) -> Said {
            for index in range { let s = said(segments[index]); if s != .nothing { return s } }
            return .nothing
        }
        /// S6D-L4a and S6D-L4e: for a template (at `index`) without a level of its own and no newer level, the newest effort
        /// exclusion older than it (a refused correction with an effort word and a cue, routing words allowed) and whether
        /// it is answered: the newest correction between them that speaks about the effort names exactly one level, and
        /// nothing newer than the template speaks about the effort. Nil when no exclusion is older (S6-L66).
        enum EffortAnswer { case answered(String), unanswered(index: Int, efforts: [String], cue: String) }
        func effortAnswer(template index: Int) -> EffortAnswer? {
            var newest: Said = segments[segments.startIndex..<index].contains(where: { said($0) != .nothing }) ? .unclear : .nothing
            for older in segments.indices where older > index && older < segments.endIndex - 1 {
                let segment = segments[older], (reading, analysis) = look(segment)
                if case .refused = reading, !analysis.efforts.isEmpty, let cue = analysis.cues.first {
                    if case .named(let level) = newest { return .answered(level) }
                    return .unanswered(index: older, efforts: analysis.efforts, cue: cue)
                }
                if newest == .nothing { newest = said(segment) }
            }
            return nil  // no effort exclusion older than the template: S6-L66
        }
        func walk() -> Reading? {
        for index in segments.indices {
            let segment = segments[index]
            // The original request (the oldest segment): S6-L45's reading. Fresh words keep S6-L27 and the
            // legacy family reading (pasted text often contains ids), also when a correction follows them.
            guard index < segments.endIndex - 1 else {
                let own = exactReading(segment, mentions: true, input: input, known: known), words = RoutingIntent.parse(segment)
                func newerEffort() -> String? {
                    segments[segments.startIndex..<index].lazy.compactMap { RoutingIntent.parse($0).effort }.first
                }
                var cachedEfforts: (legacy: String?, v2: String?)?
                func originalHeldEfforts(model: String? = nil) -> (legacy: String?, v2: String?) {
                    if let cachedEfforts { return cachedEfforts }
                    let pair = heldEfforts(raw: rawOriginal(), speedFree: segment, input: source, known: known,
                                           exactModel: model, originalSegment: true, legacy: { words.effort })
                    cachedEfforts = pair
                    return pair
                }
                func originalCarry(model: String? = nil) -> String? {
                    let pair = originalHeldEfforts(model: model)
                    return pair.legacy ?? pair.v2
                }
                if case .none = own.exact,
                   let outcome = CorrectionReading.heldOutcome(text: segment, raw: rawOriginal(), scan: originalScan(),
                                                               holdEffort: newerEffort() ?? originalCarry(), input: source, remaining: remaining(), known: known, amendment: true,
                                                               onOperation: onOperation, korean: korean) {
                    switch outcome {
                    case .bind(let model):
                        let newer = newerEffort()
                        guard admitsModel(model, input) else {
                            if newer == nil { onOutOfScopeOriginalEffort?(originalHeldEfforts(model: model).v2) }
                            return (.outOfScope(model), RoutingIntent(effort: newer ?? originalCarry(model: model)))
                        }
                        let pair = originalHeldEfforts(model: model)
                        return heldBinding(model: model, legacy: pair.legacy, v2: pair.v2, newer: newer,
                                           input: source, remaining: remaining(), korean: korean, amendment: true)
                    case .hold(let sentence): return (.refused(sentence), RoutingIntent())
                    case .netOnly:
                        let newest = newestEffort(segments.dropLast())
                        return (.none, RoutingIntent(effort: newest.named ? newest.effort : originalHeldEfforts().legacy))
                    case .blank(let scan):
                        // The law gate still checks v2 on the original, but must not resurrect its removed legacy effort.
                        let filler = legacyBlanked(scan)
                        onBlankOriginal?(filler)
                        let ownB = exactReading(blanked(scan), mentions: true, input: input, known: known)
                        let wordsB = RoutingIntent.parse(filler)
                        let capped = cappedEffort(wordsB.effort, unblanked: originalHeldEfforts().legacy)
                        let effortB = newerEffort() ?? capped
                        guard ownB.words.any || wordsB.modelFamily != nil else {
                            let newest = newestEffort(segments.dropLast())
                            return (.none, RoutingIntent(effort: newest.named ? newest.effort : capped))
                        }
                        if ownB.words.exactID {
                            switch ownB.exact {
                            case .exact(let model): return (ownB.exact, RoutingIntent(effort: effortB, exactModel: model))
                            case .unresolved: return (.unresolved(segment), RoutingIntent(effort: effortB, modelFamily: wordsB.modelFamily))
                            case .outOfScope, .refused: return (ownB.exact, RoutingIntent(effort: effortB, modelFamily: wordsB.modelFamily))
                            case .none: break
                            }
                        }
                        return (.none, RoutingIntent(effort: effortB, modelFamily: wordsB.modelFamily))
                    }
                }
                let effort = segments[segments.startIndex...index].lazy.compactMap { RoutingIntent.parse($0).effort }.first
                guard own.words.any || words.modelFamily != nil else { continue }
                if own.words.exactID {
                    switch own.exact {
                    case .exact(let model):
                        guard isHeld(model) else { return (own.exact, RoutingIntent(effort: effort, exactModel: model)) }
                        let pair = originalHeldEfforts(model: model)
                        return heldBinding(model: model, legacy: pair.legacy, v2: pair.v2, newer: newerEffort(),
                                           input: source, remaining: remaining(), korean: korean, amendment: true)
                    case .outOfScope(let model) where isHeld(model):
                        let newer = newerEffort()
                        if newer == nil { onOutOfScopeOriginalEffort?(originalHeldEfforts(model: model).v2) }
                        return (own.exact, RoutingIntent(effort: newer ?? originalCarry(model: model), modelFamily: words.modelFamily))
                    case .outOfScope, .unresolved, .refused: return (own.exact, RoutingIntent(effort: effort, modelFamily: words.modelFamily))
                    // An id only mentioned, in a text v2 resolves with no model: this segment's own legacy words.
                    case .none: break
                    }
                }
                return (.none, RoutingIntent(effort: effort, modelFamily: words.modelFamily))
            }
            // A correction segment (lead decisions S6-L66 and S6-L68, fix round 3c). The effort of the newer
            // segments (none of them names a routing word, or it would have decided) comes first.
            let newer = segments[segments.startIndex..<index].lazy.compactMap { RoutingIntent.parse($0).effort }.first
            // S6-L75/S6-L76 (fix round 3e): every effort word of a correction counts (`ModelCorrection.effortWords`),
            // so an effort the owner excluded (the task's, an older segment's, or the native ceiling) never runs.
            switch ModelCorrection.readCorrection(segment, knownModelIDs: known, korean: korean, prefixed: false) {
            case .none: continue
            case .refused:
                // S6D-L2 as amended (T4-D3, critic conflict 3): an effort refusal is superseded when the newest newer segment
                // that speaks about the effort names exactly one level (`said`): the older segments decide the model, and the
                // effort is the newer one. An unclear newest effort statement (several levels, an effort word with no legacy
                // level) does not supersede it: the refusal stands, prefixed. A model refusal is superseded only by a newer
                // template (which decides before this segment is read).
                if case .named = newestSaid(segments.startIndex..<index), ModelCorrection.refusalField(segment, knownModelIDs: known) == .effort { continue }
                // Fix design T7-D2: an item-4 segment never answers by itself; the walk goes on past it (and past every older
                // one) as if it read nothing, and `answer` decides from the rest.
                if let tile, let words = ModelCorrection.otherProviderWords(segment, tile: tile, knownModelIDs: known, modelProvider: { B.modelProvider($0, input) }) {
                    if pending == nil { pending = (index, segment, words, newer, tile) }
                    continue
                }
                return (.refused(say(index, segment) { sixB(segment, korean: $0, prefixed: $1) }), RoutingIntent(effort: newer))
            case .template(let target, let own):
                var effort = newer ?? own ?? RoutingIntent.parse(segment).effort
                // S6D-L4 as amended (S6D-L4a, L4b, L4c, L4e): every target alike, before its own outcome. A template without a
                // level of its own and no newer level, over an older effort exclusion, runs at the level that answered it, else
                // holds with that exclusion's effort sentence, prefixed (S6D-L4d: its example carries the correction marker).
                if effort == nil, let answer = effortAnswer(template: index) {
                    switch answer {
                    case .answered(let level): effort = level
                    case .unanswered(let at, let efforts, let cue):
                        return (.refused(say(at, segments[at]) { ModelCorrection.effortSentence(efforts, cue: cue, korean: $0, route: false, prefixed: $1) }), RoutingIntent())
                    }
                }
                switch target {
                case .id(let model):
                    let scoped = B.modelProvider(model, input).map { B.providerSurfaces($0).contains(where: { B.admits(preference: input.providerPreference, surface: $0) }) }
                    if scoped == true {
                        return (.exact(model), RoutingIntent(effort: effort, exactModel: model))
                    }
                    onOutOfScopeCorrection?(index)
                    return (.outOfScope(model), RoutingIntent(effort: effort))
                case .family(let family):
                    // S6D-L5: on a tile, a family of the other provider is refused, naming the provider (before 6d the
                    // catalog was filtered empty and held without naming it).
                    if let tile, ModelCorrection.familyProvider(family) != tile {
                        return (.refused(say(index, segment) {
                            ModelCorrection.familyMismatchSentence(family, provider: ModelCorrection.familyProvider(family), task: task, korean: $0, prefixed: $1)
                        }), RoutingIntent(effort: effort))
                    }
                    return (.none, RoutingIntent(effort: effort, modelFamily: family))
                case .provider(let provider):
                    // The provider is the task's, as the App set it (`ProviderRequest.directed`); the builder never
                    // moves a task to another provider.
                    if provider == task || (provider == "claude" && task == "claude-chat") { return (.none, RoutingIntent(effort: effort)) }
                    return (.refused(say(index, segment) {
                        ModelCorrection.providerTemplateRefusal(provider, task: task, segment: segment, knownModelIDs: known, korean: $0, prefixed: $1)
                    }), RoutingIntent(effort: effort))
                }
            }
        }
        return nil
        }
        /// Fix design T7-D2 and T7-D3 (T7-D4 for the model class): with an item-4 segment, a refused or unresolved rest answers
        /// with its own sentence (no example is offered over a pending refusal); a rest that binds refuses the newest item-4
        /// segment with the item-4 sentence, whose two examples restate the rest's model and effort (`kept`).
        func answer(_ rest: Reading?) -> Reading? {
            guard let pending else { return rest }
            if let rest { switch rest.exact { case .refused, .unresolved: return rest; default: break } }
            let other = pending.tile == "codex" ? "claude" : "codex"
            guard let keep = CorrectionReading.kept(rest, segments: segments, other: other, input: input) else {
                return (.refused(say(pending.index, pending.segment) { sixB(pending.segment, korean: $0, prefixed: $1) }), RoutingIntent(effort: pending.newer))
            }
            return (.refused(say(pending.index, pending.segment) { korean, prefixed in
                let stay = ModelCorrection.correctionExample(keep.provider == pending.tile ? keep.model : nil, provider: pending.tile, effort: keep.effort, korean: korean)
                switch pending.words {
                case .provider(let words, let cue):
                    let move = ModelCorrection.correctionExample(keep.provider == other ? keep.model : nil, provider: other, effort: keep.effort, korean: korean)
                    return ModelCorrection.providerWordMismatchSentence(words, cue: cue, provider: other, task: task, stay: stay, move: move, korean: korean, prefixed: prefixed)
                case .model(let word, let target):
                    let move = ModelCorrection.correctionExample(target, provider: other, effort: keep.effort, korean: korean)
                    return ModelCorrection.modelWordMismatchSentence(word, model: ModelCorrection.name(of: target), provider: other, task: task,
                                                                     stay: stay, move: move, korean: korean, prefixed: prefixed)
                }
            }), RoutingIntent(effort: pending.newer))
        }
        return answer(walk())
    }
}

// L39: RoutingIntent.parseDetailed's question test is local to that function
// and RoutingIntent.swift is immutable in 8t. Invoke the same test at the
// identified word; the wiring check compares this adapter to the source.
fileprivate extension RoutingIntent {
    static func heldHeadEffortInquiry(_ range: NSRange, in ns: NSString) -> Bool {
        func after(_ range: NSRange, _ length: Int = 24) -> String {
            let start = range.location + range.length
            return ns.substring(with: NSRange(location: start, length: min(length, ns.length - start)))
        }
        func before(_ range: NSRange, _ length: Int = 24) -> String {
            let start = max(0, range.location - length)
            return ns.substring(with: NSRange(location: start, length: range.location - start))
        }
        func matches(_ text: String, _ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        func terminates(_ index: Int) -> Bool {
            let c = ns.character(at: index)
            if c == 0x21 || c == 0x3F || c == 0x0A || c == 0xFF1F { return true }
            guard c == 0x2E else { return false }
            guard index + 1 < ns.length else { return true }
            return [0x20, 0x09, 0x0A].contains(ns.character(at: index + 1))
        }
        func sentence(_ range: NSRange) -> (text: String, question: Bool) {
            var start = range.location
            while start > 0, !terminates(start - 1) { start -= 1 }
            var end = range.location + range.length
            while end < ns.length, !terminates(end) { end += 1 }
            let question = end < ns.length && [0x3F, 0xFF1F].contains(ns.character(at: end))
            return (ns.substring(with: NSRange(location: start, length: end - start)), question)
        }
        // Both installed prefix patterns exclude these separators from their
        // bounded tail. Keep the separator (not an artificial start after it).
        // ICU $ can also match before a final LF or CRLF, so do not cut there.
        func inquiryPrefix() -> String {
            let end = range.location
            var start = end
            if start > 0, ns.character(at: start - 1) == 0x0A { start -= 1 }
            while start > 0 {
                switch ns.character(at: start - 1) {
                case 0x2E, 0x21, 0x3F, 0x0A, 0x2C:
                    return ns.substring(with: NSRange(location: start - 1, length: end - start + 1))
                default: start -= 1
                }
            }
            return ns.substring(to: end)
        }
        let directive = matches(after(range, 24), directiveAfter) || matches(before(range, 24), directiveBefore)
        let clause = sentence(range)
        let prefix = inquiryPrefix()
        let inquiry = matches(after(range, 48), inquiryAfter) ||
            matches(prefix, inquiryBefore) ||
            clause.question && (matches(prefix, auxiliaryBefore) ||
                                !matches(clause.text, requestWords))
        return inquiry && !directive
    }
}
