import Foundation

/// Lead decision S6-L62 (release 6b fix round 3b; C3-3, grid list 5f): the one
/// recogniser of a request for a provider. It decides whether a text asks for
/// Codex or Claude, and it knows negation. The App reads it to choose the
/// provider of a request the native v2 parser does not read (a direct
/// correction, `explicitlyRequestedProvider`), and the catalog builder reads
/// it for each correction segment of a continuation
/// (`RCCNativeCatalogBuilder.v1Reading`), so both read the same words the
/// same way.
///
/// - Every positive form the App's recogniser accepted keeps its result (the
///   four patterns per provider below are its own, on its own normalised
///   text, with its "the later directed mention wins" rule).
/// - A negated or excluded provider is never chosen: "클로드 말고 해줘",
///   "don't use claude", "use anything but claude", "클로드한테 시키지 마".
///   It is reported in `excluded` instead.
/// - More positive forms are read: "P(을/를) 써(줘) / 쓰자 / 사용해(줘)",
///   "P에서 해(줘) / 돌려(줘)", "P 코드 써", a closing "P로", "switch to P",
///   "P instead", "do it with P", and a provider set against an excluded one
///   ("claude, not codex", "코덱스 말고 클로드").
///
/// Names come from the one shared spelling table (`ProviderNameAliases`). This
/// recogniser changes which account pays, so it uses the table's stricter
/// directed spellings: no "클라우드" ("cloud"), and "클로즈" ("close") and the
/// bare dictated "코덱" ("codec") only before a dative particle. Only directed
/// requests count; merely discussing a provider reads as nothing.
public enum ProviderRequest {
    public struct Reading: Equatable, Sendable {
        /// "codex" or "claude": the provider the text asks for, or nil.
        public var provider: String?
        /// The providers the text negates or excludes.
        public var excluded: Set<String>
        public init(provider: String? = nil, excluded: Set<String> = []) { self.provider = provider; self.excluded = excluded }
    }

    public static func read(_ request: String) -> Reading {
        let (value, breaks, idSpans) = normalized(request)
        let ns = value as NSString
        let whole = NSRange(location: 0, length: ns.length)
        func found(_ pattern: String, in range: NSRange? = nil) -> [NSRange] {
            (try? NSRegularExpression(pattern: pattern))?.matches(in: value, range: range ?? whole).map(\.range) ?? []
        }
        func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        /// The clause around a name: from the break before it to the break after it.
        func before(_ name: NSRange) -> String {
            let start = breaks.last(where: { $0 < name.location }).map { $0 + 1 } ?? 0
            return ns.substring(with: NSRange(location: start, length: name.location - start))
        }
        func after(_ name: NSRange) -> String {
            let end = NSMaxRange(name)
            let stop = breaks.first(where: { $0 >= end }) ?? ns.length
            return ns.substring(with: NSRange(location: end, length: stop - end))
        }
        /// A name is negated or excluded by the words right before it (English) or right after it (Korean and English).
        func negated(_ name: NSRange) -> Bool {
            matches(before(name), negationBefore) || matches(after(name), negationAfter)
        }
        var excluded = Set<String>()
        var latest: [String: Int] = [:]
        // A provider's own name; "claude" as the start of a model id ("claude-opus-4-8") names that model: a
        // negation of the id excludes the model (the catalog builder's reading), never the provider.
        var negatedNames: [(provider: String, range: NSRange)] = [], names: [(provider: String, range: NSRange)] = []
        var negatedIDNames: [NSRange] = []
        for (provider, name) in [("codex", codexName), ("claude", claudeName)] {
            for range in found(name) {
                if let id = idSpans.first(where: { NSIntersectionRange($0, range).length > 0 }) {
                    if negated(id) { negatedIDNames.append(range) }
                    continue
                }
                names.append((provider, range))
                if negated(range) { excluded.insert(provider); negatedNames.append((provider, range)) }
            }
        }
        func isNegated(_ range: NSRange) -> Bool {
            negatedNames.contains { NSIntersectionRange($0.range, range).length > 0 } ||
                negatedIDNames.contains { NSIntersectionRange($0, range).length > 0 }
        }
        for (provider, name, patterns) in [("codex", codexName, codexPatterns), ("claude", claudeName, claudePatterns)] {
            for (pattern, nameLast) in patterns {
                // As the App's recogniser: each form counts once, at its first match (here: the first one whose
                // provider is not negated). The name a match is about: its first, or its last when the verb comes first.
                let first = found(pattern).first { match in
                    let inside = found(name, in: match)
                    return (nameLast ? inside.last : inside.first).map { !isNegated($0) } ?? false
                }
                if let first { latest[provider] = max(latest[provider] ?? -1, first.location) }
            }
            // A provider named bare beside an excluded one is the one asked for: "claude, not codex", "코덱스 말고 클로드".
            for own in names where own.provider == provider && !isNegated(own.range) {
                let nextTo = negatedNames.contains { other in
                    guard other.provider != provider else { return false }
                    let gap: NSRange = other.range.location >= NSMaxRange(own.range)
                        ? NSRange(location: NSMaxRange(own.range), length: other.range.location - NSMaxRange(own.range))
                        : NSRange(location: NSMaxRange(other.range), length: max(0, own.range.location - NSMaxRange(other.range)))
                    return matches(ns.substring(with: gap), contrastGap)
                }
                if nextTo { latest[provider] = max(latest[provider] ?? -1, own.range.location) }
            }
        }
        var provider: String?
        switch (latest["codex"], latest["claude"]) {
        case (.some(let codex), .some(let claude)): provider = codex > claude ? "codex" : "claude"
        case (.some, .none): provider = "codex"
        case (.none, .some): provider = "claude"
        case (.none, .none): provider = nil
        }
        // A provider both asked for and excluded in the same text is not chosen.
        if let chosen = provider, excluded.contains(chosen) { provider = nil }
        return Reading(provider: provider, excluded: excluded)
    }

    // MARK: the text as the App's recogniser reads it

    /// Lowercased, with every run of punctuation, symbols and whitespace as one
    /// space (the App's two replacements give the same string). `breaks`: the
    /// UTF-16 offsets in the result of the spaces that stand for a clause
    /// boundary (a comma, a sentence end, a colon, a spaced dash), so a
    /// negation never reaches across one ("No, use Claude.").
    /// `idSpans`: where the result holds an id-shaped model token of the text
    /// ("claude-opus-4-8" reads "claude opus 4 8" here).
    public static func normalized(_ request: String) -> (value: String, breaks: [Int], idSpans: [NSRange]) {
        let lowered = request.lowercased() as NSString
        let all = NSRange(location: 0, length: lowered.length)
        guard let separators = try? NSRegularExpression(pattern: #"[\p{P}\p{S}\s]+"#) else { return (lowered as String, [], []) }
        let value = NSMutableString()
        var breaks: [Int] = [], cursor = 0
        // Each run of other characters: where it starts in the text and in the result.
        var runs: [(source: Int, target: Int, length: Int)] = []
        func copy(upTo end: Int) {
            guard end > cursor else { return }
            runs.append((cursor, value.length, end - cursor))
            value.append(lowered.substring(with: NSRange(location: cursor, length: end - cursor)))
        }
        for match in separators.matches(in: lowered as String, range: all) {
            copy(upTo: match.range.location)
            let run = lowered.substring(with: match.range)
            let spaced = run.rangeOfCharacter(from: .whitespacesAndNewlines) != nil || NSMaxRange(match.range) == lowered.length
            if run.rangeOfCharacter(from: hardBreaks) != nil || (spaced && run.rangeOfCharacter(from: softBreaks) != nil) {
                breaks.append(value.length)
            }
            value.append(" ")
            cursor = NSMaxRange(match.range)
        }
        copy(upTo: lowered.length)
        func target(_ offset: Int) -> Int? {
            runs.first(where: { $0.source <= offset && offset < $0.source + $0.length }).map { $0.target + offset - $0.source }
        }
        let ids = (try? NSRegularExpression(pattern: RoutingIntent.accountedIDToken))?.matches(in: lowered as String, range: all) ?? []
        let idSpans = ids.compactMap { match -> NSRange? in
            guard let start = target(match.range.location), let last = target(NSMaxRange(match.range) - 1) else { return nil }
            return NSRange(location: start, length: last + 1 - start)
        }
        return (value as String, breaks, idSpans)
    }
    private static let hardBreaks = CharacterSet(charactersIn: ",;:!?\n。，、…")
    /// A full stop or a dash ends a clause only beside a space or at the end ("gpt-5.5", "claude-code" do not).
    private static let softBreaks = CharacterSet(charactersIn: ".-–—")

    // MARK: names and directive forms

    static let codexName = "(?:" + ProviderNameAliases.codexDirected + "|codex)"
    static let claudeName = "(?:(?:" + ProviderNameAliases.claudeDirected + #")(?:\s*코드)?|claude(?:\s+code)?)"#
    private static let codexDirected = "(?:" + ProviderNameAliases.codexDirected + ")"
    private static let claudeDirected = "(?:" + ProviderNameAliases.claudeDirected + ")"

    /// (pattern, whether the provider's name ends the match). The first four of
    /// each list are the App's own; the rest are the forms S6-L62 adds.
    static let codexPatterns: [(String, Bool)] = [
        (codexDirected + #"\s*(?:(?:한테|에게|로|으로)(?:\s|\S){0,24}(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁)|(?:가|이)?\s*(?:뭐\s*)?(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁))"#, false),
        (#"(?:시켜|시키|맡겨|보내|돌려|실행|부탁)(?:\s|\S){0,18}"# + codexDirected, true),
        (#"(?:use|ask|route|send|run|delegate)(?:\s+\w+){0,3}\s+codex\b"#, true),
        (#"\bcodex\b(?:\s+\w+){0,3}\s+(?:do|run|handle|execute)\b"#, false),
        (codexDirected + koreanUse, false),
        (codexDirected + koreanAt, false),
        (codexDirected + koreanClosing, false),
        (#"\bswitch(?:\s+(?:it|this|that|over|back))?\s+to\s+codex\b"#, true),
        (#"\bcodex\s+instead\b(?!\s+of\b)"#, false),
        (englishWith + #"codex\b"#, true),
    ]
    static let claudePatterns: [(String, Bool)] = [
        (claudeDirected + #"\s*(?:코드)?\s*(?:(?:한테|에게|로|으로)(?:\s|\S){0,24}(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁)|(?:가|이)?\s*(?:뭐\s*)?(?:시켜|시키|맡겨|보내|돌려|실행|해|하게|말|부탁))"#, false),
        (#"(?:시켜|시키|맡겨|보내|돌려|실행|부탁)(?:\s|\S){0,18}"# + claudeDirected + #"(?:\s*코드)?"#, true),
        (#"(?:use|ask|route|send|run|delegate)(?:\s+\w+){0,3}\s+claude(?:\s+code)?\b"#, true),
        (#"\bclaude(?:\s+code)?\b(?:\s+\w+){0,3}\s+(?:do|run|handle|execute)\b"#, false),
        (claudeDirected + #"(?:\s*코드)?"# + koreanUse, false),
        (claudeDirected + #"(?:\s*코드)?"# + koreanAt, false),
        (claudeDirected + #"(?:\s*코드)?"# + koreanClosing, false),
        (#"\bswitch(?:\s+(?:it|this|that|over|back))?\s+to\s+claude(?:\s+code)?\b"#, true),
        (#"\bclaude(?:\s+code)?\s+instead\b(?!\s+of\b)"#, false),
        (englishWith + #"claude(?:\s+code)?\b"#, true),
    ]
    /// "P(을/를) 써(줘) / 쓰자 / 사용해(줘)": the verb as a request, never a
    /// report ("써봤는데") or a noun ("사용량").
    private static let koreanUse = #"\s*(?:을|를)?\s*(?:써(?:줘요?|라|봐요?|서|야지?|요)?(?![가-힣])|쓰자(?![가-힣])|사용해(?:줘요?|요|라|서)?(?![가-힣])|사용하자(?![가-힣]))"#
    /// "P에서 해(줘) / 돌려(줘)".
    private static let koreanAt = #"\s*에서\s*(?:해(?:줘요?|봐요?|라|요)?(?![가-힣])|돌려|실행해|처리해|진행해|작업해)"#
    /// A closing "P로" / "P한테": the text ends with it.
    private static let koreanClosing = #"\s*(?:으로|로|한테|에게)\s*$"#
    /// "do it with P", "try this on P".
    private static let englishWith = #"\b(?:do|try|redo|handle|finish|continue)\s+(?:it|this|that|them)\s+(?:with|on|in|via|using)\s+"#

    // MARK: negation

    /// Right before the name, in its clause: a negator, then at most four use
    /// words ("don't use", "stop using", "no longer run it on", "anything but").
    static let negationBefore = #"(?:^| )(?:don t|do not|dont|never|not|no|without|avoid|except|excluding|skip|drop|forget|stop|quit|no longer|no more|anything but|anything except|anything other than|something other than|other than|instead of|rather than) (?:(?:to|use|using|run|running|it|this|that|on|with|via|the|a|any|ask|asking|send|sending|route|routing|have|having|let|letting|want) ){0,4}$"#
    /// Right after the name, in its clause. Korean: its particle, adverbs,
    /// then an exclusion word, a verb in the "-지 마 / -지 말" form or a use
    /// verb in the "-지 않" form; "P 대신" (no particle: "P가 대신 해줘" asks
    /// for P). English: a negated auxiliary or "is not needed" ("P not Q"
    /// alone asks for P).
    static let negationAfter = #"^(?:(?:은|는|을|를|이|가|도|만|로는|으로는|로|으로|한테는|에게는|한테|에게|에서는|에서) ?| )?(?:(?:그냥|좀|이제|이젠|더는|더 이상|절대로?|다시는|굳이|꼭|아예|일단|이번엔|이번에는) )*(?:말고|빼고|빼줘|빼자|제외|없이|금지|그만|싫|안 ?(?:써|쓸|쓰|해|할|하|돌려|돌릴|돌리|시켜|맡겨|보내)|필요 ?(?:는|가|도)? ?없|[가-힣]*지 ?(?:는|도|를|좀)? ?(?:마(?:라|요|세요|십시오)?(?![가-힣])|말(?:고|아|자|라)|맙시다)|(?:쓰|하|사용하|돌리|시키|맡기|보내)지 ?(?:는|도)? ?않|아니(?:라|고|야))|^ ?대신(?:에)?(?![가-힣])|^ (?:should|must|can|could|will|would|may|does|do|did) (?:not|never)\b|^ (?:is |was )?not (?:needed|wanted|required|necessary|allowed|an option)\b|^ (?:can t|cannot|won t|wouldn t|shouldn t|mustn t|doesn t|don t|didn t|isn t|wasn t)\b|^ is (?:overkill|unnecessary)\b"#
    /// What may stand between a provider and the excluded provider it is set
    /// against: "claude, not codex" / "not codex, claude" / "not codex but
    /// claude" / "코덱스 말고 클로드" (the gap excludes the two names).
    static let contrastGap = #"^ (?:not|and not|but not|rather than|instead of) $|^ (?:but |use |then |so )?$|^ ?(?:은|는|을|를)? ?(?:말고|빼고|대신(?:에)?|이 아니라|가 아니라|아니라|아니고) $"#
}
