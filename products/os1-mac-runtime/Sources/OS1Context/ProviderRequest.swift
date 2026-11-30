import Foundation

/// Lead decision S6-L70 (release 6b fix round 3c): the provider a request
/// directs its work to, as the App chooses it (`explicitlyRequestedProvider`).
/// It returns exactly what the App's own recogniser returned at snapshot
/// 146652e0 (the matching below is that function's, unchanged: its
/// normalisation, its four patterns per provider, "the later directed
/// mention wins"), except that it returns nil when the clause that holds the
/// matched provider name has a negation or condition cue
/// (`ModelCorrection.cues`, lead decision S6-L69). The clause runs between
/// the nearest clause breaks of the request (a comma, a semicolon, a colon,
/// "!" or "?", a line break; a full stop or a dash beside a space); a
/// correction's leading marker ("그게 아니라", "아니,", "Actually,") is no cue,
/// as for every other reader. It reads no new positive form. Corrections do not depend on it for safety: the catalog builder
/// reads them by `ModelCorrection.readCorrection` (S6-L66) and requires a
/// provider template to name the provider this function chose.
///
/// Voice dictation frequently turns 코덱스 into 코덱세/코덱센트/코덱선트. Only
/// directed backend requests count; merely discussing a provider keeps the
/// private RCC auto route in control. The names come from the one shared
/// spelling table (`ProviderNameAliases`), in its stricter directed
/// spellings: no "클라우드" ("cloud"), and "클로즈" ("close") and the bare
/// dictated "코덱" ("codec") only before a dative particle.
public enum ProviderRequest {
    /// "codex", "claude" or nil.
    public static func directed(_ request: String) -> String? { directedExplained(request).provider }

    /// What `directed` decided and why: the App's former result, and the cue
    /// that took it back (nil when none did). `mapped`: the clause was found
    /// in the request's own text (false only if the normalisation could not be
    /// mapped back, when the whole request is read as the clause).
    public static func directedExplained(_ request: String) -> (provider: String?, former: String?, cue: String?, mapped: Bool) {
        let lowered = request.lowercased()
        let value = lowered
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
            patterns.compactMap { pattern in
                value.range(of: pattern, options: .regularExpression)?.lowerBound
            }.max()
        }
        let codex = lastMatch(in: codexPatterns)
        let claude = lastMatch(in: claudePatterns)
        let former: String?
        switch (codex, claude) {
        case (.some(let codexIndex), .some(let claudeIndex)): former = codexIndex > claudeIndex ? "codex" : "claude"
        case (.some, .none): former = "codex"
        case (.none, .some): former = "claude"
        case (.none, .none): former = nil
        }
        guard let former else { return (nil, nil, nil, true) }

        // S6-L70: the winning matches (each pattern of the chosen provider whose first match starts where the
        // chosen mention starts), the provider names inside them, and each name's clause in the request.
        let start = (former == "codex" ? codex : claude)!
        let patterns = former == "codex" ? codexPatterns : claudePatterns
        let name = former == "codex" ? codexName + "|codex" : claudeName + "|claude"
        let names = (try? NSRegularExpression(pattern: name))?.matches(in: value, range: NSRange(value.startIndex..., in: value)).map(\.range) ?? []
        let map = sourceOffsets(lowered: lowered, value: value)
        let text = lowered as NSString
        for pattern in patterns {
            guard let match = value.range(of: pattern, options: .regularExpression), match.lowerBound == start else { continue }
            let range = NSRange(match, in: value)
            for found in names where found.location >= range.location && NSMaxRange(found) <= NSMaxRange(range) {
                let clause: String
                if let map, found.length > 0 {
                    clause = text.substring(with: clauseRange(in: text, from: map[found.location], to: map[NSMaxRange(found) - 1] + 1))
                } else { clause = lowered }
                // A correction's leading marker is no cue ("그게 아니라" holds "아니"), as for every other reader.
                if let cue = ModelCorrection.cues(ModelCorrection.strippingMarkers(clause)).first { return (nil, former, cue, map != nil) }
            }
        }
        return (former, former, nil, map != nil)
    }

    /// For each UTF-16 unit of `value` (the request lowercased, every run of punctuation, symbols and spaces as one
    /// space: the App's two replacements give the same string), its offset in `lowered`; nil if the rebuilt string
    /// is not `value`.
    static func sourceOffsets(lowered: String, value: String) -> [Int]? {
        guard let separators = try? NSRegularExpression(pattern: #"[\p{P}\p{S}\s]+"#) else { return nil }
        let source = lowered as NSString
        let rebuilt = NSMutableString()
        var offsets: [Int] = [], cursor = 0
        func copy(upTo end: Int) {
            guard end > cursor else { return }
            rebuilt.append(source.substring(with: NSRange(location: cursor, length: end - cursor)))
            offsets.append(contentsOf: cursor..<end)
        }
        for match in separators.matches(in: lowered, range: NSRange(location: 0, length: source.length)) {
            copy(upTo: match.range.location)
            rebuilt.append(" "); offsets.append(match.range.location)
            cursor = NSMaxRange(match.range)
        }
        copy(upTo: source.length)
        return rebuilt as String == value && offsets.count == (value as NSString).length ? offsets : nil
    }

    /// The clause around [start, end) of `text`: between the nearest clause breaks (a comma, a semicolon, a
    /// colon, "!" or "?", a line break, "。" or "、"; a full stop or a dash beside a space or at an end).
    static func clauseRange(in text: NSString, from start: Int, to end: Int) -> NSRange {
        let hard = CharacterSet(charactersIn: ",;:!?\n\r。，、…！？；：")
        let soft = CharacterSet(charactersIn: ".-–—")
        func isBreak(_ index: Int) -> Bool {
            guard let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            if hard.contains(scalar) { return true }
            guard soft.contains(scalar) else { return false }
            func blank(_ i: Int) -> Bool {
                guard i >= 0, i < text.length, let s = Unicode.Scalar(text.character(at: i)) else { return true }
                return CharacterSet.whitespacesAndNewlines.contains(s)
            }
            return blank(index - 1) || blank(index + 1)
        }
        var lower = start
        while lower > 0, !isBreak(lower - 1) { lower -= 1 }
        var upper = max(end, start)
        while upper < text.length, !isBreak(upper) { upper += 1 }
        return NSRange(location: lower, length: upper - lower)
    }
}

extension ProviderRequest {
    /// Release 6d (lead decision S6D-L1, item 1): the provider a correction follow-up (a continuation text) directs
    /// its work to, as the App chooses it for an amendment on the Auto tile. The segments are walked latest first
    /// (`RCCNativeCatalogBuilder.continuationSegments`):
    /// - the latest message directs as the App reads it on its own (`directed`, lead decision S6-L70: unchanged);
    /// - an older segment carries the provider it directs only when that provider's name is a routing word of it,
    ///   outside closed quotes and code (`ModelCorrection.routingWords`): a quoted provider never carries;
    /// - a segment that speaks about the model without directing a provider stops the walk (nil, Auto: the model
    ///   decides the provider); any other segment, an effort-only one included, passes the decision to the next
    ///   older one. "Speaks about the model": a correction segment's routing words; the original's model words or
    ///   family (the S6-L45 test the builder uses).
    /// - fix design T1a: a segment that routes per part (`routesPerPart`), the latest message or an older one, returns
    ///   nil (Auto) before `directed` is read; a newer segment that directs a provider still decides first;
    /// - an older segment is read in NFC, as the builder reads it; the latest message as written (S6-L70);
    /// - a number before "terra" counts as the id it names (`terraReadings`), whatever ids the caller knows.
    /// Nil when no segment decides. A text that is no continuation: nil when it routes per part, else `directed` of it.
    public static func threadDirected(_ request: String, knownModelIDs: Set<String>) -> String? {
        let segments = RCCNativeCatalogBuilder.continuationSegments(request)
        for (index, raw) in segments.enumerated() {
            if routesPerPart(raw) { return nil }  // T1a-D1
            let segment = index == 0 ? raw : raw.precomposedStringWithCanonicalMapping  // T1a-D3
            let original = index == segments.count - 1
            let words = ModelCorrection.routingWords(segment, knownModelIDs: knownModelIDs.union(terraReadings(segment)))  // T1a-D2
            if let provider = directed(segment),
               index == 0 || words.contains(where: { $0.kind == .provider && $0.value == provider && !$0.quoted }) { return provider }
            let speaks = original
                ? (RoutingIntent.parseV2ModelWords(segment, knownModelIDs: knownModelIDs).words.any || RoutingIntent.parse(segment).modelFamily != nil)
                : !words.isEmpty
            if speaks { return nil }
        }
        return nil
    }

    /// Fix round (critic conflict 19; fix designs T1a, T1b-1): the App's provider on the Auto tile, in one place. A
    /// submission whose own text `latest` is a task replacement keeps its own reading (Auto when it routes per part,
    /// else `directed`); any other reads its whole execution request (`threadDirected`, the App's known ids: none).
    /// The App (`applyThreadProvider`), the 6d fixture and the gate's new side read this one function. Nil = Auto.
    public static func autoProvider(forExecutionRequest request: String, latest: String) -> String? {
        if ExecutionSteering.isTaskReplacement(latest) { return routesPerPart(latest) ? nil : directed(latest) }
        return threadDirected(request, knownModelIDs: [])
    }

    /// The request runs as explicit routes: named parts (`RouteFanout`, or with the local model
    /// `RouteAllIntent.namedParts`) or a supported route-all order. Fix design T1a: moved from the App, so that the App,
    /// `threadDirected` and the gate read one predicate.
    public static func routesPerPart(_ request: String) -> Bool {
        RouteFanout.plan(request) != nil || RouteAllIntent.namedParts(request) != nil ||
            RouteAllIntent.plan(request, available: RouteAllIntent.surfaceOrder) != nil
    }

    /// Fix design T1a-D2: `RoutingIntent.versionQualifiedModelIDs` reads a version before "terra" as a quantity unless
    /// the id is registered; counted as registered here, such a mention is a routing word whatever ids the caller knows.
    static func terraReadings(_ segment: String) -> Set<String> {
        let text = segment.precomposedStringWithCanonicalMapping.lowercased() as NSString
        guard let regex = try? NSRegularExpression(pattern: #"[0-9]+(?:\.[0-9]+)?"#) else { return [] }
        return Set(regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
            .map { "gpt-" + text.substring(with: $0.range) + "-terra" })
    }
}
