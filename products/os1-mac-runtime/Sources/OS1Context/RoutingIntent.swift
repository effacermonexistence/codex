import Foundation

/// Explicit model-family and reasoning-effort words in the OWNER's own request
/// text, never conversation history or a model-authored plan.
///
/// A word counts only beside a context that makes it a routing constraint:
/// a reasoning/effort word ("최대 리즈닝", "reasoning: high"), a model family
/// ("opus max", "gpt-6-sol", "fable 5.1 모델로") or, for Ultra, a Korean
/// directive particle ("울트라로"). "max file size", "높은 건물", "솔직히" and
/// "solo" are not constraints. Two different efforts or two different
/// families cancel each other instead of being guessed between, and a negated
/// mention ("opus 말고", "not max reasoning") is ignored.
///
/// An effort word that describes a noun ("a low effort change", "our ultra
/// thinking mode", "high reasoning models") or follows an article or
/// possessive is not a request about this run either, unless an imperative
/// verb owns the phrase ("Do a max reasoning pass").
///
/// Talking ABOUT a setting is not asking for it: "what is the max thinking
/// budget?", "클로드 최대 리즈닝 설정이 뭐야?", "Codex xhigh 지원해?" and "a high
/// effort task" set nothing, unless a directive form ("최대 리즈닝으로",
/// "use max reasoning") is also there. Only a question about the setting
/// itself counts: an inquiry word in the same noun phrase ("max reasoning
/// tokens", "리즈닝 설정이"), a wh-question, or a question with no request in
/// it. A task noun later in the sentence ("max reasoning: refactor the config
/// loader", "맥스 리즈닝, 이 함수 뭐하는지 설명해") or an imperative "Do a max
/// reasoning pass" is still a request. Saying the effort is not wanted
/// ("최대 리즈닝 필요 없어", "max reasoning not needed", "최대 추론은 과해")
/// sets nothing.
///
/// A family word needs a product/model word or a directive ("claude opus",
/// "use daybreak model", "소네트로 돌려", "astra 6 써줘", "use opus 5.5 for
/// this", "opus 5.5로 리뷰해줘", "run this on sonnet 5"): "use astra db",
/// "answer with haiku", "Fable 3" and "terra luna 2.0" are ordinary nouns. A
/// question or a description of a model ("what is claude opus?", "Claude
/// Opus의 장점을 설명해줘", "explain the claude sonnet model pricing") is not a
/// constraint unless it also says to run on it ("claude opus로 설명해줘").
public struct RoutingIntent: Equatable, Sendable {
    /// One of low, medium, high, xhigh, max, ultra.
    public var effort: String?
    /// Lowercase family token: fable, opus, sonnet, haiku, sol, luna, terra,
    /// astra or daybreak.
    public var modelFamily: String?
    /// Lead decision S6-L27 (release 6b fix round 2): the exact model id the
    /// legacy (v1) reading binds when v2's exact-id resolution finds one in
    /// the owner's words (`RCCNativeCatalogBuilder.v1ExactReading`). Never
    /// set by `parse`, so the legacy parse is unchanged; with it, the model
    /// family is nil.
    public var exactModel: String?

    public init(effort: String? = nil, modelFamily: String? = nil, exactModel: String? = nil) {
        self.effort = effort; self.modelFamily = modelFamily; self.exactModel = exactModel
    }

    public var isEmpty: Bool { effort == nil && modelFamily == nil && exactModel == nil }

    public static let families = ["fable", "opus", "sonnet", "haiku", "sol", "luna", "terra", "astra", "daybreak"]

    /// A row matches a family only on a whole model-name token, so "sol" never
    /// matches an unrelated substring.
    public static func model(_ model: String, belongsTo family: String) -> Bool {
        model.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == Substring(family) }
    }

    public func admits(model: String, effort: String) -> Bool {
        (self.effort.map { $0 == effort } ?? true) &&
            (modelFamily.map { Self.model(model, belongsTo: $0) } ?? true) &&
            (exactModel.map { $0 == model } ?? true)
    }

    // MARK: Lexicon

    /// Ordered: xhigh before high, so "extra high" is never read as "high".
    static let effortWords: [(effort: String, pattern: String)] = [
        ("xhigh", #"(?<![a-z])(?:x[\s\-]?high|extra[\s\-]?high)(?![a-z])|엑스\s?하이(?![가-힣])"#),
        ("ultra", #"(?<![a-z])ultra(?![a-z])|울트라"#),
        ("max", #"(?<![a-z])max(?:imum)?(?![a-z])|최대|맥스(?![가-힣])"#),
        ("high", #"(?<![a-z])high(?![a-z])|높게|높은|높여|하이(?![가-힣])"#),
        ("medium", #"(?<![a-z])medium(?![a-z])|중간|미디엄(?![가-힣])"#),
        ("low", #"(?<![a-z])(?:low|minimal|minimum)(?![a-z])|낮게|낮은|낮춰|최소|미니멀|로우(?![가-힣])"#),
    ]
    /// Words that make an effort word a reasoning constraint.
    static let reasoningContext = #"(?:리즈닝|추론|reasoning|effort|thinking)"#
    static let familyWords: [(family: String, pattern: String)] = [
        ("fable", #"(?<![a-z0-9])fable(?![a-z])|(?<![가-힣])페이블"#),
        ("opus", #"(?<![a-z0-9])opus(?![a-z])|(?<![가-힣])오[퍼푸]스"#),
        ("sonnet", #"(?<![a-z0-9])sonnet(?![a-z])|(?<![가-힣])소네트|(?<![가-힣])소넷"#),
        ("haiku", #"(?<![a-z0-9])haiku(?![a-z])|(?<![가-힣])하이쿠"#),
        ("sol", #"(?<![a-z0-9])sol(?![a-z])|(?<![가-힣])솔(?![가-힣])"#),
        ("luna", #"(?<![a-z0-9])luna(?![a-z])|(?<![가-힣])루나"#),
        ("terra", #"(?<![a-z0-9])terra(?![a-z])|(?<![가-힣])테라(?![가-힣]{2})"#),
        ("astra", #"(?<![a-z0-9])astra(?![a-z])|(?<![가-힣])아스트라"#),
        ("daybreak", #"(?<![a-z0-9])daybreak(?![a-z])|(?<![가-힣])데이브레이크"#),
    ]
    /// A product or model word immediately before a family ("gpt-6-sol",
    /// "claude opus", "model fable"). A generic verb ("use", "run … on") is
    /// not one: it qualifies only through `genericVerbBefore`/`After`, so
    /// "use astra db" still names a database.
    static let familyLeftContext = #"(?:gpt|claude|클로드|codex|코덱스|model|모델)[\s\-:./]*(?:[0-9]+(?:[.\-][0-9]+)*[\s\-./]*)?$"#
    /// A version is part of a model name only when a model word or a directive
    /// follows it ("fable 5.1 모델로", "astra 6 써줘"); "Fable 3" and
    /// "luna 2.0 crash" are not routing.
    static let versionQualified = #"^[\s\-]*[0-9]+(?:[.\-][0-9]+)*(?![0-9])\s*(?:model|모델|(?:(?:으로|로|한테|에게)\s*)?(?:돌려|해|실행|써|사용|시켜|보내|맡겨|부탁|run))"#
    /// A version or a model word, then a Korean directive particle, whatever
    /// verb follows ("opus 5.5로 리뷰해줘", "fable 5.1 모델로", "opus 모델로
    /// 설명해").
    static let qualifiedParticle = #"^(?:[\s\-]*[0-9]+(?:[.\-][0-9]+)*(?![0-9])\s*(?:(?:model|모델)\s*)?|\s*(?:model|모델)\s*)(?:으로|로|한테|에게)"#
    /// A version, then a directive verb ("astra 6 써줘", "sol 6로 돌려").
    static let versionDirective = #"^[\s\-]*[0-9]+(?:[.\-][0-9]+)*(?![0-9])\s*(?:(?:으로|로|한테|에게)\s*)?(?:돌려|해|실행|써|사용|시켜|보내|맡겨|부탁|run)"#
    /// A generic verb names a model only when the family ends the phrase or a
    /// version, "for"/"to"/"please" or the model word follows: "use opus 5.5 for this",
    /// "using opus", "run this on sonnet 5", never "use astra db".
    static let genericVerbBefore = #"(?:(?<![a-z])(?:use|using|via)|(?<![a-z])run(?:\s+(?:it|this|that|these|them))?\s+(?:on|with)|(?<![a-z])switch(?:\s+(?:it|this|that))?\s+to)\s+(?:the\s+)?$"#
    static let genericVerbAfter = #"^(?:[\s\-]*[0-9]+(?:[.\-][0-9]+)*(?![0-9]))?\s*(?:$|[,!?;:\n]|\.(?:\s|$)|for(?![a-z])|to(?![a-z])|please(?![a-z])|model(?![a-z])|모델)"#
    /// Asking about a setting, not setting it: an inquiry word in the same
    /// noun phrase right after the effort/reasoning words ("max thinking
    /// budget", "리즈닝 설정이 뭐야", "xhigh 지원해?"). A colon or comma ends
    /// that phrase, so a later task noun ("max reasoning: refactor the config
    /// loader") is not an inquiry; "설정해" (set it) is a directive.
    static let inquiryAfter = #"^\s*(?:(?:의|한|인)\s*)?(?:(?:리즈닝|추론|reasoning|effort|thinking)\s*)?(?:(?:level|레벨)\s*)?(?:(?:의|은|는|이|가|을|를)\s*)?(?:budget|tokens?|settings?|config(?:uration)?|options?|limits?|supports?|supported|available|availability|설정(?!\s*(?:해|하|으로|로))|옵션|한도|토큰|지원|뭐|무엇|얼마|어떻게|차이|가격|요금)"#
    /// A wh-question opener starting the same clause ("what is the max…").
    static let inquiryBefore = #"(?:^|[.!?\n,]\s*)(?:what|which|how|whats|what's)(?![a-z])[^.!?\n,]{0,48}$"#
    /// An auxiliary opener asks only when its sentence ends with "?" ("do you
    /// support max reasoning?"); "Do a max reasoning pass" is an imperative.
    static let auxiliaryBefore = #"(?:^|[.!?\n,]\s*)(?:does|do|is|are|can|could|would|will)(?![a-z])[^.!?\n,]{0,48}$"#
    /// A request word anywhere in a "?" sentence makes it a request, not a
    /// question about the setting ("최대 리즈닝 쓸 수 있어?", "can you use…?").
    static let requestWords = #"(?<![a-z])(?:please|use|using|run|do|make|fix|write|add|refactor|implement|review|find|check|solve|answer|debug|give|show|tell|help|set)(?![a-z])|해|줘|줄래|줄\s*수|돌려|써|쓸|쓰|사용|시켜|하자|가자|부탁|봐"#
    /// Talking about a model, not running on it.
    static let familyInquiry = #"설명|차이|출시|뭐|무엇|장점|단점|가격|요금|비교|스펙|성능|벤치마크|컨텍스트|(?<![a-z])(?:what(?:'?s|\s+is|\s+are)|compare|comparison|vs|versus|pricing|price|cost|release|released|benchmark|explain|difference|context\s+window|spec|specs)(?![a-z])"#
    static let whQuestion = #"^\s*(?:what|which|how|whats|what's|why|who|when)(?![a-z])"#
    /// The effort describes a noun, not the answer: "a high effort task", "a
    /// low effort change", "minimal thinking mode toggle", "high reasoning
    /// models". A Korean noun followed by a directive particle ("최대 리즈닝
    /// 모드로 해줘") is still a request.
    static let descriptiveAfter = #"^[\s,:=]*(?:의|한|인)?\s*(?:리즈닝|추론|reasoning|effort|thinking)[\s\-]*(?:(?:tasks?|jobs?|work|problems?|questions?|requests?|changes?|fix(?:es)?|edits?|tweaks?|patch(?:es)?|modes?|toggles?|switch(?:es)?|options?|flags?|features?|models?|regimes?|tiers?|variants?)(?![a-z])|(?:작업|문제|질문|요청|변경|수정|모드|토글|옵션|기능|모델)(?!\s*(?:으로|로)))"#
    /// An article or possessive right before the effort word makes it part of
    /// a noun phrase ("this is a low effort fix", "our ultra thinking mode"),
    /// unless an imperative verb owns the phrase ("Do a max reasoning pass",
    /// "use a high reasoning pass").
    static let determinerBefore = #"(?<![a-z])(?:a|an|the|our|my|your|their|its|his|her|this|that|these|those)\s+$"#
    static let imperativeDeterminerBefore = #"(?<![a-z])(?:do|run|make|give|take|perform|start|try|apply|want|need|use|using|with|at)\s+(?:a|an|the)\s+$"#
    /// A directive form that outranks an inquiry word in the same clause:
    /// "최대 리즈닝으로 …", "리즈닝 최대로", "use/with/at max reasoning".
    static let directiveAfter = #"^[\s,:=]*(?:(?:의|한|인)?\s*(?:리즈닝|추론|reasoning|effort|thinking)\s*)?(?:으로|로)(?=\s|$|[,.!?]|해|돌|실행|써|사용|시켜|답|풀|처리|진행|부탁|가자|하자)"#
    static let directiveBefore = #"(?<![a-z])(?:use|using|with|at|set(?:\s+[a-z]+){0,3}\s+to)\s+(?:a\s+|an\s+|the\s+)?$"#
    /// Directive particles: "오퍼스로 돌려", "luna한테 시켜".
    static let directive = #"^\s*(?:으로|로|한테|에게)\s*(?:돌려|해|실행|써|사용|시켜|보내|맡겨|부탁|run)"#
    /// A negation or "not needed" predicate on the mention, after its
    /// particles and at most two filler words ("최대 리즈닝까지 할 필요는 없어",
    /// "max reasoning is unnecessary", "최대 추론은 과해", "opus 말고").
    static let negationAfter = #"^[\s,:=]*(?:(?:으로|로|의|은|는|을|를|이|가|까지|도)\s*)?(?:(?:리즈닝|추론|reasoning|effort|thinking|모델|model)\s*)?(?:(?:으로|로|은|는|을|를|이|가|까지는|까진|까지|도)\s*)?(?:(?:좀|굳이|꼭|really|is|are|was|to\s+use|할|쓸|돌릴|하는\s*건|쓰는\s*건|할\s*거|쓸\s*거)\s*){0,2}(?:말고|빼고|쓰지\s*마|하지\s*마|없이|금지|아니(?:고|라|야|에요|예요)|필요\s*(?:는|가|도)?\s*(?:없|않)|불필요|안\s*(?:해|써|하|쓰|돌려|돌리)|과해|과하|is\s+not|isn'?t|not\s+(?:needed|necessary|required|wanted)|unnecessary|overkill|no\s+need)"#
    /// Korean "X 말고 Y" negates X (handled after X), never Y.
    static let negationBefore = #"(?<![a-z])(?:no|not|don'?t|without|never|avoid|except)\s+(?:[a-z\-]+\s+){0,2}$"#

    // MARK: Parsing

    public static func parse(_ text: String) -> RoutingIntent {
        let value = text.precomposedStringWithCanonicalMapping.lowercased()
        let ns = value as NSString
        func ranges(_ pattern: String) -> [NSRange] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            return regex.matches(in: value, range: NSRange(location: 0, length: ns.length)).map(\.range)
        }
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
        func negated(_ range: NSRange) -> Bool {
            matches(after(range, 48), negationAfter) || matches(before(range, 24), negationBefore)
        }
        // A sentence ends at "!", "?", a newline or a "." before a space or the
        // end, never at the "." inside a version ("opus 5.5", "h.264").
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

        // Effort words, longest-first; a span already claimed by an earlier
        // (longer) effort word is not read again ("x-high" is not also "high").
        var claimed: [NSRange] = []
        var efforts: [(effort: String, range: NSRange)] = []
        for (effort, pattern) in effortWords {
            for range in ranges(pattern) where !claimed.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                claimed.append(range); efforts.append((effort, range))
            }
        }
        var families: [(family: String, range: NSRange)] = []
        for (family, pattern) in familyWords {
            for range in ranges(pattern) { families.append((family, range)) }
        }

        var effortIntents = Set<String>()
        for (effort, range) in efforts where !negated(range) {
            // Effort then reasoning word: "최대 리즈닝", "max reasoning", "울트라 추론".
            let followedByContext = matches(after(range, 20),
                #"^[\s,:=]*(?:으로|로|의|한|인|level|레벨)?\s*"# + reasoningContext)
            // Reasoning word then effort: "reasoning: high", "리즈닝 최대로", "추론을 높게".
            let precededByContext = matches(before(range, 28), reasoningContext +
                #"\s*(?:effort|강도|레벨|level|수준)?\s*(?:을|를|은|는|이|가|:|=)?\s*(?:좀\s*)?$"#)
            // Family then effort: "opus max", "luna/high", "fable 울트라로".
            let precededByFamily = families.contains { family in
                let end = family.range.location + family.range.length
                guard end <= range.location else { return false }
                let gap = ns.substring(with: NSRange(location: end, length: range.location - end))
                return matches(gap, #"^[\s\-/,]*(?:[0-9]+(?:[.\-][0-9]+)*[\s\-/,]*)?(?:모델\s*)?(?:으로|로)?\s*$"#)
            }
            // A technical token that is never incidental, and the Korean
            // Ultra directive ("울트라로 해").
            let standalone = effort == "xhigh" && matches(ns.substring(with: range), #"^x[\s\-]?high$"#)
                || effort == "ultra" && matches(after(range, 4), #"^\s*(?:으로|로)(?![가-힣])"#)
            guard followedByContext || precededByContext || precededByFamily || standalone else { continue }
            // A question about the setting itself is not a request for the
            // effort, unless the same mention is also phrased as a directive.
            let directive = matches(after(range, 24), directiveAfter) || matches(before(range, 24), directiveBefore)
            let clause = sentence(range)
            let inquiry = matches(after(range, 48), inquiryAfter) ||
                matches(before(range, range.location), inquiryBefore) ||
                clause.question && (matches(before(range, range.location), auxiliaryBefore) ||
                                    !matches(clause.text, requestWords))
            // Describing a noun is not asking for the effort: "a low effort
            // change", "our ultra thinking mode", "high reasoning models".
            let determined = matches(before(range, 24), determinerBefore) &&
                !matches(before(range, 24), imperativeDeterminerBefore)
            if matches(after(range, 40), descriptiveAfter) || determined || (inquiry && !directive) { continue }
            effortIntents.insert(effort)
        }

        var familyIntents = Set<String>()
        for (family, range) in families where !negated(range) {
            let left = matches(before(range, 24), familyLeftContext)
            let next = after(range, 24)
            let version = matches(next, versionQualified)
            let modelWord = matches(next, #"^\s*(?:model|모델)"#)
            let withEffort = efforts.contains { effort in
                let end = range.location + range.length
                guard effort.range.location >= end else { return false }
                let gap = ns.substring(with: NSRange(location: end, length: effort.range.location - end))
                return matches(gap, #"^[\s\-/,]*(?:[0-9]+(?:[.\-][0-9]+)*[\s\-/,]*)?(?:모델\s*)?(?:으로|로)?\s*$"#)
            }
            // "솔로" is also "solo": the bare Korean particle never qualifies Sol.
            let particle = family != "sol" && matches(next, directive)
            // Directive forms: the model is where the work runs.
            let generic = matches(before(range, 32), genericVerbBefore) && matches(next, genericVerbAfter)
            // After a product word the bare particle is the instrument
            // ("claude opus로 이 함수 설명해줘"), whatever verb follows.
            let productParticle = left && matches(next, #"^\s*(?:으로|로|한테|에게)(?![가-힣])"#)
            let runsOn = particle || generic || productParticle || matches(next, qualifiedParticle) ||
                matches(next, versionDirective)
            guard left || version || modelWord || withEffort || runsOn else { continue }
            // Asking about or describing a model is not running on it.
            let clause = sentence(range)
            let about = clause.question || matches(clause.text, familyInquiry) || matches(clause.text, whQuestion)
            if about && !runsOn { continue }
            familyIntents.insert(family)
        }
        return RoutingIntent(effort: effortIntents.count == 1 ? effortIntents.first : nil,
                             modelFamily: familyIntents.count == 1 ? familyIntents.first : nil)
    }
}

extension RoutingIntent {
    /// Opt-in R10 parser. This is deliberately bounded intent extraction, not
    /// an execution policy or quality forecast. Unknown/ambiguous directives
    /// hold instead of choosing a favorable interpretation. Legacy parse stays
    /// byte-for-byte unchanged. Exact model IDs come from this host's inventory.
    public static func parseV2(_ text: String, knownModelIDs: Set<String>) -> RCCRuntimeContract.RoutingIntentV2 {
        parseV2Explained(text, knownModelIDs: knownModelIDs).intent
    }

    /// Review fix 1 (D2): why a v2 reading is unresolved, for the owner-facing
    /// sentence only (`unresolvedMessage`). It never changes WHEN a reading is
    /// unresolved; the first reason found is kept.
    public enum UnresolvedReason: Equatable, Sendable {
        /// An exact id (written, or a family named with a version) that no
        /// execution profile or native model of this host has.
        case unregisteredModel(id: String, family: String?)
        case unsupportedSurface, superlative, qualityWithSetting, negatedOrConditional, quoted,
             conflicting, invalidEffort, invalidText
    }

    public static func parseV2Explained(_ text: String, knownModelIDs: Set<String>)
        -> (intent: RCCRuntimeContract.RoutingIntentV2, reason: UnresolvedReason?) {
        let reading = readV2(text, knownModelIDs: knownModelIDs)
        return (reading.intent, reading.reason)
    }

    /// What `readV2` returns: v2's reading and, for the legacy surfaces that
    /// account for it (S6-L27, S6-L45, S6-L61..S6-L63), what the text says
    /// about model ids and family words.
    private struct V2Reading {
        var intent = RCCRuntimeContract.RoutingIntentV2()
        var reason: UnresolvedReason?
        var namedExactID = false
        var words = ModelWords()
        /// S6-L61: every id-shaped token outside closed quotes and code.
        var idTokens: [IDToken] = []
        /// S6-L61: the text after v2's closed-quote and code stripping (lowercased).
        var stripped = ""
        /// S6-L61: `stripped` without its id-shaped strings (a family word inside one is no family word).
        var familyText = ""
        /// S6-L63: family words, outside every id-shaped token, that the text negates.
        var negatedFamilies = Set<String>()
        /// S6-L63: the text negates a version-qualified name of a model this host does not have.
        var negatedVersionName = false
    }
    /// S6-L61: one id-shaped token and how the text speaks of it.
    struct IDToken: Equatable {
        var id: String
        /// Negated or excluded in its own clause.
        var excluded: Bool
        /// The target of a positive owner setting v2 applied.
        var bound: Bool
    }

    /// Lead decision S6-L61 (release 6b fix round 3b; C3-1, C3-4, C3-5): how
    /// one correction segment or one route text accounts for its id-shaped
    /// tokens. Such a text decides alone.
    public enum IDReading: Equatable, Sendable {
        /// The text has no id-shaped token.
        case none
        /// v2's reading binds this id positively, and every other id-shaped
        /// token in the text is negated or excluded.
        case bound(String)
        /// Anything else (only negated or excluded ids, a condition, two ids,
        /// an unregistered id, an id in no directive shape): refused, with the
        /// sentence that names the id and says how to say it.
        case refused(String)
    }
    /// S6-L61..S6-L63: v2's reading of one correction segment or route text
    /// with its account of the model words.
    /// - `ids`: the id-shaped tokens. They are the gpt-… and claude-… tokens
    ///   and a family word with a version that names a registered model
    ///   ("opus 4.8"), outside closed quotes and code, whatever follows them
    ///   (a particle, "모델", an English predicate), and a quoted id that a
    ///   negation directly governs (`"X"는 쓰지 마`).
    /// - `stripped`: the text after v2's closed-quote and code stripping (a
    ///   quoted id is data); `familyText`: that text without its id-shaped
    ///   strings, which is what a correction's legacy family parse reads (a
    ///   family word that is part of an id, also of one inside a path or a
    ///   file name, is no family word).
    /// - `negatedFamilies`: family words, outside every id-shaped token, that
    ///   the text negates; `negatedVersionName`: it negates a version-qualified
    ///   name of a model this host does not have ("opus 9.9는 쓰지 마").
    public struct AccountedReading: Equatable, Sendable {
        public var ids: IDReading
        public var intent: RCCRuntimeContract.RoutingIntentV2
        public var reason: UnresolvedReason?
        public var namedExactID: Bool
        public var words: ModelWords
        public var stripped: String
        public var familyText: String
        public var negatedFamilies: Set<String>
        public var negatedVersionName: Bool
    }
    /// `korean`: the sentence's language (a route's sentence is in its
    /// catalog's language); nil: the text's own (Korean when it has Hangul).
    public static func parseV2Accounted(_ text: String, knownModelIDs: Set<String>, korean override: Bool? = nil) -> AccountedReading {
        let reading = readV2(text, knownModelIDs: knownModelIDs)
        let korean = override ?? hasHangul(text)
        return AccountedReading(ids: idReading(reading, knownModelIDs: knownModelIDs, korean: korean), intent: reading.intent,
                                reason: reading.reason, namedExactID: reading.namedExactID, words: reading.words,
                                stripped: reading.stripped, familyText: reading.familyText, negatedFamilies: reading.negatedFamilies,
                                negatedVersionName: reading.negatedVersionName)
    }
    /// Lead decision S6-L63 (release 6b fix round 3b; grid list 5e): a
    /// correction that asks for a superlative model ("제일 좋은 모델로 해줘",
    /// "가장 좋은 모델로", "use the best model", "the strongest model") names
    /// no exact model: it is refused as v2 refuses its own superlative.
    /// Read on the stripped text; a question about such a model is none
    /// ("가장 좋은 모델이 뭐야?").
    public static func namesSuperlativeModel(_ stripped: String) -> Bool {
        let value = stripped.precomposedStringWithCanonicalMapping.lowercased()
        func matches(_ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
        let english = #"(?:strongest|best|top|flagship|smartest|most\s+(?:capable|powerful|intelligent|advanced))\s+(?:available\s+)?model(?![a-z])"#
        return matches(#"(?:제일|젤|가장|최고(?:로|의)?|최상(?:의|급)?)\s*(?:[가-힣]+\s+){0,2}모델\s*(?:으로|로|을|를|한테|에게)?\s*(?:$|[,.!?]|해|하|써|쓰|사용|돌려|실행|바꿔|부탁|가자)"#) ||
            matches(#"(?<![a-z])(?:use|using|run|execute|try|pick|choose|select|want|with|on|to)\s+(?:the\s+)?"# + english) ||
            matches(#"^\s*(?:(?:actually|instead|correction|no)[\s,:]+)?(?:the\s+)?"# + english + #"\s*(?:$|[,.!?]|please)"#)
    }
    /// S6-L63: a correction that asks for a change of model and names no
    /// target ("다른 모델로 해줘", "다른 걸로 해줘", "모델 바꿔줘", "another
    /// model", "a different model", "use something else", "a cheaper model").
    /// After a task that named a model it is refused with a sentence asking
    /// which model (`whichModelMessage`). Read on the stripped text.
    public static func changesModelWithoutTarget(_ stripped: String) -> Bool {
        let value = stripped.precomposedStringWithCanonicalMapping.lowercased()
        func matches(_ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
        return matches(#"다른\s*(?:모델|걸|거|것)\s*(?:으로|로|을|를)?\s*(?:$|[,.!?]|해|하|써|쓰|사용|돌려|실행|바꿔|부탁|가자)"#) ||
            matches(#"모델\s*(?:을|를|은|도|좀)?\s*(?:좀\s*)?(?:바꿔|바꾸|교체|변경)"#) ||
            matches(#"(?<![a-z])(?:another|a\s+different|some\s+other|the\s+other|a\s+(?:better|cheaper|faster|smaller|bigger|stronger|weaker|lighter|smarter))\s+(?:model|one)(?![a-z])"#) ||
            matches(#"(?<![a-z])(?:use|try|pick|choose|switch\s+to|run\s+(?:it|this|that)\s+(?:on|with)|with|on)\s+(?:something|anything)\s+(?:else|cheaper|better|faster|smaller|stronger)(?![a-z])"#) ||
            matches(#"^\s*(?:(?:actually|instead|correction|no)[\s,:]+)?(?:something|anything)\s+else\s*(?:$|[,.!?]|please)"#) ||
            matches(#"(?<![a-z])(?:change|switch|swap)\s+(?:the\s+)?models?(?![a-z])"#)
    }
    /// S6-L63: the sentence for a change of model that names no target.
    public static func whichModelMessage(korean: Bool) -> String {
        korean ? "다른 모델로 바꾸라는 말로 읽었는데 어떤 모델인지는 적혀 있지 않아. 쓸 모델을 \"모델 이름으로 해줘\"처럼 말해 줘."
            : "This reads as a change to another model, but it names none. Please name the model to use, for example \"use <model id>\"."
    }
    static func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
    }
    /// S6-L61: the decision on a reading's id-shaped tokens.
    private static func idReading(_ reading: V2Reading, knownModelIDs: Set<String>, korean: Bool) -> IDReading {
        let tokens = reading.idTokens
        guard !tokens.isEmpty else { return .none }
        func distinct(_ ids: [String]) -> [String] { ids.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } }
        let known = Set(knownModelIDs.map { $0.lowercased() })
        // v2 binds one id positively, and every other id-shaped token is negated or excluded.
        if reading.intent.valid, reading.intent.state == "resolved", let model = reading.intent.exactModel {
            let bound = model.lowercased()
            if tokens.contains(where: { $0.id == bound && $0.bound }),
               tokens.allSatisfy({ $0.id == bound ? !$0.excluded : $0.excluded }) { return .bound(model) }
        }
        let wanted = distinct(tokens.filter { !$0.excluded }.map(\.id))
        let excluded = distinct(tokens.filter(\.excluded).map(\.id))
        func say(_ id: String) -> String {
            korean ? " \(id)로 실행하려면 \"\(id)로 해줘\"라고만 말해 줘." : " To run on \(id), say only \"use \(id)\"."
        }
        // An id this host does not have: v2's own sentence names it and the registered ids of its family.
        if case .unregisteredModel? = reading.reason {
            return .refused(message(for: reading.reason, knownModelIDs: knownModelIDs, korean: korean))
        }
        if let unregistered = wanted.first(where: { !known.contains($0) }) {
            return .refused(message(for: .unregisteredModel(id: unregistered, family: familyOf(id: unregistered)),
                                    knownModelIDs: knownModelIDs, korean: korean) +
                            (korean ? " 모델 이름이 아니라 글자일 뿐이라면 따옴표로 감싸 줘." : " If it is only text and not a model name, put it in quotes."))
        }
        // Only negated or excluded ids: nothing names the model to use.
        if wanted.isEmpty {
            let names = excluded.joined(separator: ", ")
            return .refused((korean ? "\(names)은(는) 빼라는 말로 읽었어. " : "\(names) was read as excluded. ") +
                            message(for: .negatedOrConditional, knownModelIDs: knownModelIDs, korean: korean))
        }
        // Two ids: none is chosen.
        if wanted.count > 1 {
            let names = wanted.joined(separator: korean ? ", " : ", ")
            return .refused(korean
                ? "\(names)이(가) 함께 적혀 있어서 하나를 고를 수 없어. 하나만 \"\(wanted[0])로 해줘\"처럼 말해 줘."
                : "\(names) are named together, so none was chosen. Please name one, for example \"use \(wanted[0])\".")
        }
        // One id that v2 refuses for its own reason (an exclusion or a condition beside it, a conflict with
        // another setting, an unclosed quote, ...): v2's sentence, then how to say the id.
        if reading.reason != nil || reading.intent.state != "resolved" {
            return .refused(message(for: reading.reason, knownModelIDs: knownModelIDs, korean: korean) + say(wanted[0]))
        }
        // The id is both wanted and excluded in the same text.
        if excluded.contains(wanted[0]) {
            return .refused(message(for: .negatedOrConditional, knownModelIDs: knownModelIDs, korean: korean) + say(wanted[0]))
        }
        // One id in no directive shape: it is not certain that it is the model to run.
        let id = wanted[0]
        return .refused(korean
            ? "\(id)을(를) 쓰라는 말인지 확실하지 않아. 그 모델로 실행하려면 \"\(id)로 해줘\"라고 말해 줘. 모델 이름이 글자일 뿐이라면 따옴표로 감싸 줘."
            : "It is not certain that \(id) is the model to run. To run on it, say \"use \(id)\". If the name is only text, put it in quotes.")
    }

    /// Lead decision S6-L27 (release 6b fix round 2): v2's reading plus
    /// whether its exact-id resolution engaged: an owner control span (a
    /// target, a tuple or a `model:` assignment) names an exact model id,
    /// registered or not (a version-qualified family name counts once it is
    /// rewritten to its id), or, when an unclosed quote stops the reading, the
    /// text holds an exact id at all. The legacy (v1) reading applies v2's
    /// exact-id result only then (`RCCNativeCatalogBuilder.v1ExactReading`);
    /// `parseV2` and `parseV2Explained` are unchanged.
    public static func parseV2ExactIDs(_ text: String, knownModelIDs: Set<String>)
        -> (intent: RCCRuntimeContract.RoutingIntentV2, reason: UnresolvedReason?, namedExactID: Bool) {
        let reading = readV2(text, knownModelIDs: knownModelIDs)
        return (reading.intent, reading.reason, reading.namedExactID)
    }

    /// Lead decision S6-L45 (release 6b fix round 3): the model words one
    /// text names in the owner's own spans, as v2 reads them (never inside
    /// the task argument or a closed quote), judged before any exclusion or
    /// condition:
    /// - `exactIDSetting`: an id-shaped token (gpt-…, claude-…) in an owner
    ///   setting (`parseV2ExactIDs.namedExactID`: S6-L27's own rule, also an
    ///   unclosed quote beside an id);
    /// - `exactIDMention`: one in an owner mention that is no setting, negated
    ///   or not ("claude-opus-4-8 말고", "not claude-opus-4-8,");
    /// - `family`, `surface`: a family word or a provider surface word in an
    ///   owner setting or mention;
    /// - `superlative`: "use the strongest model".
    /// A continuation's legacy reading decides its model by the latest
    /// segment that speaks about the model
    /// (`RCCNativeCatalogBuilder.v1Reading`): these words for the original
    /// request; a correction segment also accounts for every id-shaped token
    /// and for negated family words (`parseV2Accounted`, lead decisions
    /// S6-L61 and S6-L63, fix round 3b).
    public struct ModelWords: Equatable, Sendable {
        public var exactIDSetting = false, exactIDMention = false, family = false, surface = false, superlative = false
        public init() {}
        public var exactID: Bool { exactIDSetting || exactIDMention }
        public var any: Bool { exactID || family || surface || superlative }
    }
    public static func parseV2ModelWords(_ text: String, knownModelIDs: Set<String>)
        -> (intent: RCCRuntimeContract.RoutingIntentV2, reason: UnresolvedReason?, words: ModelWords) {
        let reading = readV2(text, knownModelIDs: knownModelIDs)
        return (reading.intent, reading.reason, reading.words)
    }

    /// Lead decision S6-L46 (release 6b fix round 3): the hyphenated product
    /// words are provider surface words, like "claude code" and "gpt chat",
    /// never model ids (`modelIDToken` skips them).
    /// Lead decision S6-L64 (fix round 3b): exactly the spaced forms v2 read
    /// before S6-L46 or one hyphen ("claude code", "claude-code"; "gpt chat",
    /// "gptchat", "gpt-chat"), never a spaced hyphen ("claude - code").
    static let claudeProviderWords = #"claude(?:(?:\s+|-)code)?|클로드(?:\s*코드)?|클라우드\s*코드"#
    static let gptChatProviderWords = #"chatgpt|챗\s*지?피티|gpt(?:\s*|-)chat|채찌피티"#

    /// v2's exclusion lexicon around an owner span (unchanged since 8563580b):
    /// the text right before it and the text right after it.
    static let negativeBefore = #"\b(?:no|not|don't|never|avoid|except|without|instead\s+of)\s+(?:(?:use|using|run|execute|route|send|choose|select|pick|the|a|any)\s+){0,3}$"#
    static let negativeAfter = #"^\s*(?:(?:으로|로|은|는|을|를|이|가)\s*)?(?:말고|빼고|쓰지|(?:사용|선택|실행)?하지\s*마|아니라|필요\s*없|원하지|(?:is\s+)?not\s+(?:needed|wanted|required))"#
    /// Lead decision S6-L60 (release 6b fix round 3b; C3-2): a target is
    /// negated when, in its own clause, it is followed by a verb in the
    /// "-지 마 / -지 말" form ("X로 하지 말고", "X로 돌리지 마", "X로 실행하지
    /// 말아줘", "X한테 시키지 말자"): the target, its particle, at most two
    /// adverbs, then the verb. v2 read these as a positive setting of X.
    /// (A word that only ends in 지 before 마/말 is no such verb: "먼지 마스크",
    /// "가지 말린".)
    static let negatedVerbAfter = #"^\s*(?:(?:으로|로|은|는|을|를|이|가|한테|에게)\s*)?(?:(?:그냥|좀|이제|이젠|더는|더\s*이상|절대로?|다시는|굳이|꼭|아예|일단|이번엔|이번에는)\s+){0,2}[가-힣]*지\s*(?:는|도|를|좀)?\s*(?:마(?:라|요|세요|십시오)?(?![가-힣])|말(?:고|아|자|라)|맙시다)"#
    /// S6-L60: or preceded by stop, quit or "no longer" with use, using or
    /// run ("stop using X", "quit using X", "no longer use X", "no longer run
    /// this on X"). Read on the text up to the target itself.
    static let stopUsingBefore = #"\b(?:stop|quit|no\s+longer)\s+(?:use|using|run)\s+(?:(?:it|this|that|these|them)\s+(?:on|with|to|via)\s+)?(?:the\s+)?$"#
    /// S6-L61: an id that another id replaces is excluded ("X 대신 Y로",
    /// "X에서 Y로 바꿔줘"); read on the text right after the id. Only for the
    /// account of id-shaped tokens, never for v2's own reading.
    static let replacedAfter = #"^\s*대신(?:에)?(?![가-힣])|^에서\s+\S+?(?:으로|로)\s*(?:바꿔|변경|교체|전환)"#
    /// S6-L61: an id-shaped token as the account finds it: not part of a
    /// longer word, path or file name on its left.
    static let accountedIDToken = #"(?<![a-z0-9._/\-])"# + modelIDToken

    private static func readV2(_ text: String, knownModelIDs: Set<String>) -> V2Reading {
        var result = RCCRuntimeContract.RoutingIntentV2()
        var reason: UnresolvedReason?
        var namedExactID = false
        var words = ModelWords()
        // S6-L61 / S6-L63: the account of the model words (see `V2Reading`).
        var idTokens: [IDToken] = [], quotedExcluded: [String] = []
        var stripped = "", negatedFamilies = Set<String>(), negatedVersionName = false
        func reading() -> V2Reading {
            V2Reading(intent: result, reason: reason, namedExactID: namedExactID, words: words,
                      idTokens: idTokens + quotedExcluded.map { IDToken(id: $0, excluded: true, bound: false) },
                      stripped: stripped,
                      familyText: stripped.replacingOccurrences(of: modelIDToken, with: " ", options: .regularExpression),
                      negatedFamilies: negatedFamilies, negatedVersionName: negatedVersionName)
        }
        func unresolve(_ why: UnresolvedReason) { result.state = "unresolved"; if reason == nil { reason = why } }
        guard text.utf8.count <= 64_000, !text.contains("\0") else { unresolve(.invalidText); return reading() }
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        var body = text.precomposedStringWithCanonicalMapping.lowercased()
        // Lead decision S6-L38 (release 6b fix round 2): an apostrophe inside a
        // word (an ASCII ' or a curly ’ between a letter or digit and a letter:
        // "os-1's", "gpt-5's", "don’t") is not a quote opener. A curly one is
        // read as the ASCII apostrophe (so "don’t" is "don't" to every rule
        // below, negation included); an ASCII one after a letter never opened
        // a quote, and one between a digit and a letter no longer does (the
        // two quote patterns below). Latin letters only (the text is
        // lowercased): a Korean particle after a closing quote
        // ('gpt-6.2-sol'로) keeps that quote a quote.
        body = body.replacingOccurrences(of: #"(?<=[a-z0-9])’(?=[a-z])"#, with: "'", options: .regularExpression)
        // Quoted/document examples are not owner execution directives. Do not
        // normalize a quoted reference model into an actual execution pin.
        body = body.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
        for pattern in [#"`([^`\n]*)`"#, #"\"([^\"\n]*)\""#, #"“([^”\n]*)”"#, #"‘([^’\n]*)’"#,
                        #"(?<![a-z])(?!(?<=[0-9])'[a-z])'([^'\n]*)'(?![a-z])"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = body as NSString
            for match in regex.matches(in: body, range: NSRange(location: 0, length: ns.length)).reversed() {
                let content = ns.substring(with: match.range(at: 1))
                let prefix = ns.substring(to: match.range.location)
                let suffix = ns.substring(from: NSMaxRange(match.range))
                // A quoted exact ID in an actual use directive is still an
                // exact pin. A quoted command/example remains quoted data.
                let literalPin = knownModelIDs.contains(where: { $0.lowercased() == content }) &&
                    (matches(prefix, #"(?:\buse|\bmodel\s*:|모델)\s*$"#) ||
                     matches(suffix, #"^\s*(?:으로|로|한테|에게)"#))
                // S6-L61: a quoted id that a negation directly governs (`"X"는 쓰지 마`, `not "X"`) is spoken
                // of as excluded. It stays quoted data for v2's own reading (the body below is unchanged).
                let quotedID = content.trimmingCharacters(in: .whitespaces)
                if !literalPin, matches(quotedID, "^" + modelIDToken + "$"),
                   matches(prefix, negativeBefore) || matches(prefix, stopUsingBefore) ||
                    matches(suffix, negativeAfter) || matches(suffix, negatedVerbAfter) { quotedExcluded.append(quotedID) }
                body = (body as NSString).replacingCharacters(in: match.range, with: literalPin ? content : " ")
            }
        }
        stripped = body
        func idMatches(_ text: String) -> [NSRange] {
            (try? NSRegularExpression(pattern: accountedIDToken))?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
                .map(\.range) ?? []
        }
        // Unclosed quoted routing data is ambiguous, never an execution pin.
        // Apostrophes in contractions are intentionally not quote openers.
        if (["\"", "`", "“", "”", "‘", "’"].contains(where: body.contains) || matches(body, #"(?<![a-z])(?!(?<=[0-9])'[a-z])'"#)) &&
            matches(body, #"gpt-|claude-|codex|코덱스|클로드|reasoning|effort|리즈닝|추론|model\s*:"#) {
            unresolve(.quoted)
            words.exactIDSetting = matches(body, modelIDToken)
            namedExactID = words.exactIDSetting
            // S6-L61: the ids the unclosed quote leaves in doubt.
            idTokens = idMatches(body).map { IDToken(id: (body as NSString).substring(with: $0), excluded: false, bound: false) }
            return reading()
        }
        // S6-L61: the gpt-… and claude-… tokens the owner wrote (before a version-qualified name is rewritten).
        let literalIDs = Set(idMatches(body).map { (body as NSString).substring(with: $0) })
        let knownLower = Set(knownModelIDs.map { $0.lowercased() })
        // Follow-up of stage 3a (2026-11-17): a family word named WITH its
        // version ("6.2 아스트라로", "astra 6.2", "gpt 6.2 sol", "fable 5.2",
        // "하이쿠 5.5") names that exact model, never another version of the
        // family. Rewritten to the exact id, it takes the exact-id path below.
        body = versionQualifiedModelIDs(body, knownModelIDs: knownModelIDs)
        // Only control-shaped spans own settings. Provider/model/effort words
        // inside the task argument are data, even when another span says use/run.
        let providerToken = "(?:codex|코덱스|" + claudeProviderWords + "|" + gptChatProviderWords + ")"
        let modelToken = "(?:" + modelIDToken + "|" +
            familyWords.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") + ")"
        let targetToken = "(?:" + modelToken + "|" + providerToken + ")"
        let effortValue = #"(?:max(?:imum)?|highest|high|x[\s-]?high|extra[\s-]?high|medium|low|minimal|minimum|ultra|최대|맥스|높은|높게|중간|낮은|낮게|최소|울트라)"#
        let effortToken = "(?:" + effortValue + #"\s*(?:reasoning|effort|thinking|리즈닝|추론)|(?:reasoning|effort|thinking|리즈닝|추론)\s*"# + effortValue + ")"
        let end = #"(?=$|\s*[,;:.!?]|\s+(?:to|for|please|with|at|and|but|without|if|unless|instead|now|today|tomorrow|first|here)(?![a-z])|\s+(?:reasoning|effort|thinking)\s*[:=]|\s+(?:(?:is|are)\s+)?not\b|\s*(?:으로|로|한테|에게|말고|빼고|쓰지|(?:사용|선택|실행)?하지\s*마|아니라|필요\s*없|원하지))"#
        typealias SettingSpan = (range: NSRange, valueRange: NSRange, value: String, kind: String)
        func spans(_ clause: String, _ pattern: String, kind: String) -> [SettingSpan] {
            let ns = clause as NSString
            return (try? NSRegularExpression(pattern: pattern))?.matches(in: clause,
                range: NSRange(location: 0, length: ns.length)).map {
                    ($0.range, $0.range(at: 1), ns.substring(with: $0.range(at: 1)), kind)
                } ?? []
        }
        func routeSpans(_ clause: String) -> [SettingSpan] {
            // The qualifier is inside the owned target: app screenshots/CLI
            // logs fail the terminal gate, while "Codex CLI to ..." passes.
            let target = "(" + targetToken + ")" + #"(?:\s+[0-9]+(?:\.[0-9]+)*)?(?:\s+(?:cli|app|model))?"#
            return [
                #"\b(?:use|using|via|run|execute)\s+(?:the\s+)?"# + target + end,
                #"\b(?:run|execute|route|send)\b(?:(?!\b(?:and|but|then)\b|[,;.!?\n]).){0,120}?\b(?:on|with|to|via)\s+(?:the\s+)?"# + target + end,
                "(" + targetToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?\s*(?:으로|로|한테|에게)(?=\s|$|[,.!?]|돌려|설명|실행|써|사용|해|보내|맡겨)"#,
                "(" + targetToken + #")\s+(?:써줘|사용해|돌려|실행해|맡겨|보내줘)"#,
            ].flatMap { spans(clause, $0, kind: "target") }
        }
        func negative(_ clause: String, _ span: SettingSpan) -> Bool {
            let ns = clause as NSString
            let prefix = ns.substring(to: span.range.location)
            let suffix = ns.substring(from: NSMaxRange(span.range))
            if matches(prefix, negativeBefore) || matches(suffix, negativeAfter) { return true }
            // Lead decision S6-L60 (fix round 3b): v2 never reads a negated target as a positive setting. A
            // model or provider target is also negated when a verb in the "-지 마 / -지 말" form follows it
            // in its own clause, or stop, quit or "no longer" with use, using or run precedes it.
            guard ["target", "tuple", "model"].contains(span.kind) else { return false }
            return matches(suffix, negatedVerbAfter) || matches(ns.substring(to: span.valueRange.location), stopUsingBefore)
        }
        func conditional(_ clause: String, _ span: SettingSpan) -> Bool {
            let ns = clause as NSString
            let prefix = ns.substring(to: span.range.location)
            let suffix = ns.substring(from: NSMaxRange(span.range))
            return matches(prefix, #"\b(?:if|unless)\b|만약|(?:하면|라면|일\s*경우)|\b(?:would|could)\b(?!\s+(?:you\b|like\s+you\s+to\b))"#) ||
                matches(suffix, #"^\s+(?:if|unless)\b"#)
        }
        /// Whether the clause being read ended in a question mark (the clause
        /// split drops the "?" itself); set per clause by the loop below.
        var clauseAsked = false
        /// Round 3 of the 448 review (lead decision 7): a model or surface
        /// named with a Korean postposition ("astra로") inside a QUESTION is an
        /// inquiry about routing, not a model directive ("라우팅 왜 계속
        /// astra로 가냐"). Read on the name's own comma segment: the segment
        /// asks (a question word, a question ending, or the clause's own "?"
        /// when it is the clause's last segment) and nothing after the name in
        /// that segment asks for the action (a benefactive request: 줘, 주세요,
        /// 줄래, 봐; a propositive: 하자, 가자; an English run/use/switch/please).
        /// Only an imperative model choice is explicit intent ("astra로 돌려",
        /// "왜 astra로 안 돌려줘?"); an observation ending is none either.
        /// English spans keep their own verb-first rules (aboutPrefix below).
        func inquiry(_ clause: String, _ span: SettingSpan) -> Bool {
            let ns = clause as NSString
            let own = ns.substring(with: span.range)
            guard span.kind == "target", matches(own, #"(?:으로|로|한테|에게)$"#) else { return false }
            let commas = CharacterSet(charactersIn: ",，")
            let before = ns.substring(to: span.range.location).components(separatedBy: commas).last ?? ""
            let afterParts = ns.substring(from: NSMaxRange(span.range)).components(separatedBy: commas)
            let after = afterParts.first ?? ""
            let segment = (before + own + after).trimmingCharacters(in: .whitespaces)
            let asksByWord = matches(segment, #"(?<![가-힣])(?:왜|어째서|어떻게|뭐|무엇|무슨|어디|언제|누가|누구|얼마나|몇)(?![가-힣])|(?<![a-z])(?:why|how\s+come|what|which|where|when|who)(?![a-z])"#)
            // An observation is no order either ("계속 astra로 가네", "opus로
            // 답했어"): an exclamative or past-tense report ending.
            let asks = asksByWord || matches(segment, #"(?:냐|니|나요|까|까요|던가|는가)$"#) ||
                (afterParts.count == 1 && clauseAsked) ||
                matches(segment, #"(?:네|네요|구나|구만|군|군요|더라|던데|[었았였했갔]어|[었았였했갔]네|[었았였했갔]다|간다|가고\s*있어)$"#)
            // "왜 astra로 가는지 알려줘": the name's own predicate ends in an
            // embedded question (가는지); the request (알려줘) is to explain it.
            var head = after
            if asksByWord, let embedded = after.range(of: #"(?:는지|은지|인지|던지|냐고)"#, options: .regularExpression) {
                head = String(after[..<embedded.lowerBound])
            }
            // Review of round 3: a polite or volitional request addressed to
            // OS-1 is a request too, with or without the "?" ("astra로 돌려줄
            // 수 있어?", "opus로 해볼래?", "codex로 할래?", "이거 opus로 하면
            // 안 돼?", "claude로 부탁해도 될까요?"): a possibility (줄 수), a
            // permission (해도 돼/될까, 하면 안 돼), a 부탁, or the volitional
            // -ㄹ래 (any syllable closed by ㄹ before 래: 할래, 볼래, 쓸래, 갈래,
            // 돌릴래). A bare propositive question (해볼까?) stays the lead's
            // inquiry.
            let requests = matches(head, #"줘|주세요|주실|줄래|주라|줄\s*수|봐(?!서)|(?:하|가|쓰|돌리|해보|써보)자(?![가-힣])|해도\s*(?:돼|되|될)|(?:하|쓰|돌리)면\s*안\s*(?:돼|되|될)|부탁|(?<![a-z])(?:run|use|switch|please)(?![a-z])"#) ||
                volitional(head)
            return asks && !requests
        }
        /// Whether `text` holds the volitional ending -ㄹ래 (래 after a Hangul
        /// syllable whose final consonant is ㄹ: 할래, 볼래, 돌릴래).
        func volitional(_ text: String) -> Bool {
            let scalars = Array(text.unicodeScalars)
            guard scalars.count >= 2 else { return false }
            for index in 1..<scalars.count where scalars[index] == "래" {
                let value = scalars[index - 1].value
                if value >= 0xAC00 && value <= 0xD7A3 && (value - 0xAC00) % 28 == 8 { return true }
            }
            return false
        }
        func informational(_ clause: String, _ span: SettingSpan) -> Bool {
            let ns = clause as NSString
            let prefix = ns.substring(to: span.range.location)
            let suffix = ns.substring(from: NSMaxRange(span.range))
            let own = ns.substring(with: span.range)
            // An explicit postposed control is a separate owner span.
            if matches(prefix, #"[,;]\s*$|\b(?:and|but|then)\s*$"#) { return false }
            if matches(suffix, #"^\s*(?:지원해|설정이|사용법|쓰는\s*법|실행하는\s*(?:법|방법))"#) { return true }
            if inquiry(clause, span) { return true }
            let aboutPrefix = matches(prefix, #"^\s*(?:please\s+)?(?:(?:can|could|would)\s+you\s+)?(?:explain|describe|compare|summarize|tell\s+me|what|which|why|how|does|supports?)\b"#)
            guard aboutPrefix else { return false }
            // Instrumental execution is not the object being explained:
            // "explain this using X" vs "explain how to use X".
            if span.kind == "target" && matches(own, #"^\s*(?:using|via)\b"#) {
                return matches(prefix, #"\b(?:how|why|what|whether|means?|meaning|is|are|was|were|been)\s*(?:to\s*)?$"#)
            }
            return true
        }
        var surfaces = Set<String>(), models = Set<String>(), families = Set<String>(), efforts = Set<String>()
        var ceiling = false
        let sentences = body.replacingOccurrences(of: #"\.(?=\s|$)"#, with: "\n", options: .regularExpression)
        let delimiters = CharacterSet(charactersIn: "\n;!?。")
        let clauses = sentences.components(separatedBy: delimiters)
        // The delimiter after each clause, in order (components(separatedBy:)
        // yields one clause more than delimiters): whether that clause asked.
        let enders = sentences.unicodeScalars.filter { delimiters.contains($0) }.map { $0 == "?" }
        for (index, clause) in clauses.enumerated() where !clause.trimmingCharacters(in: .whitespaces).isEmpty {
            clauseAsked = index < enders.count && enders[index]
            let ns = clause as NSString
            let routes = routeSpans(clause).filter { !taskArgument($0.range) && !informational(clause, $0) }
            var settings = routes
            let familyToken = "(?:" + familyWords.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") + ")"
            let tuple = "(?:" + familyToken + "|" + modelIDToken + #")(?:\s+[0-9]+(?:\.[0-9]+)*)?\s+"# + effortValue
            settings += spans(clause, #"^\s*("# + tuple + ")" + end, kind: "tuple") +
                spans(clause, #"\b(?:use|using)\s+(?:the\s+)?("# + tuple + ")" + end, kind: "tuple")
            // Assignments have their own syntax, but an assignment mentioned
            // after "to fix/explain ..." is part of that task, not another knob.
            let assignments = spans(clause, #"(?:model|모델)\s*[:=]\s*([^\s,;!?。]*)"#, kind: "model") +
                spans(clause, #"(?:reasoning|effort|리즈닝|추론)\s*[:=]\s*([^\s,;!?。]*)"#, kind: "effort")
            func taskArgument(_ range: NSRange) -> Bool {
                let prefix = ns.substring(to: range.location)
                if matches(prefix, #"\b(?:and|but|then)\s*$"#) { return false }
                return matches(prefix, #"\b(?:to|for)\s+(?:fix|explain|compare|describe|review|debug|analyze|analyse|test|check|implement|write|summarize)\b[^;.!?\n]*$"#)
            }
            settings += assignments.filter { !taskArgument($0.range) && !informational(clause, $0) }
            // Legacy standalone tuple/effort syntax remains supported, but is
            // parsed only in an owned fragment, never across task prose.
            let effortForms = [
                #"\b(?:use|using|with|at|run)\s+(?:the\s+)?("# + effortToken + #")(?:\s+(?:mode|level))?"# + end,
                #"^\s*("# + effortToken + #")(?:\s+(?:mode|level))?"# + end,
                "(" + effortToken + #")\s*(?:으로|로)(?=\s|$|해|실행|돌려)"#,
                #"(?<![a-z])(x[\s-]?high)(?![a-z])"#,
            ].flatMap { spans(clause, $0, kind: "effort_phrase") }.filter { !taskArgument($0.range) && !informational(clause, $0) }
            settings += effortForms
            settings += (spans(clause, #"(최대로)\s*(?:실행|돌려)"#, kind: "ceiling") +
                spans(clause, #"\b(?:use|run|execute)\s+(?:the\s+)?((?:strongest|best|top|flagship)\s+model)\b"#, kind: "superlative"))
                .filter { !taskArgument($0.range) && !informational(clause, $0) }
            settings = settings.filter { !taskArgument($0.range) && !informational(clause, $0) }
            // S6-L27: an owner span names an exact id (before any exclusion or condition is judged).
            if settings.contains(where: { $0.kind == "model" ||
                (["target", "tuple"].contains($0.kind) && matches($0.value, "^" + modelIDToken)) }) { namedExactID = true }
            // Bare exclusions/conditionals are not silently erased: the v2
            // wire has no exclusion/conditional routing representation.
            let mentions = spans(clause, "(" + targetToken + #")(?:\s+[0-9]+(?:\.[0-9]+)*)?(?:\s+(?:cli|app|model))?"# + end, kind: "target") +
                spans(clause, "(" + effortToken + #")(?:\s+(?:mode|level))?"# + end, kind: "effort_phrase")
            // S6-L61: every id-shaped token of this clause, whatever follows it, and whether the clause
            // negates or excludes it. A version-qualified name of a model this host does not have is no
            // id-shaped token; negated, it is noted (S6-L63).
            let idRanges = idMatches(clause)
            let firstToken = idTokens.count
            var tokenRanges: [NSRange] = []
            for range in idRanges {
                let id = ns.substring(with: range)
                let excluded = negative(clause, (range, range, id, "target")) || matches(ns.substring(from: NSMaxRange(range)), replacedAfter)
                if literalIDs.contains(id) || knownLower.contains(id) {
                    idTokens.append(IDToken(id: id, excluded: excluded, bound: false)); tokenRanges.append(range)
                } else if excluded { negatedVersionName = true }
            }
            // S6-L63: a family word outside every id-shaped token that the clause negates.
            for (family, pattern) in familyWords {
                for found in spans(clause, "(" + pattern + ")", kind: "target")
                where !idRanges.contains(where: { NSIntersectionRange($0, found.range).length > 0 }) && negative(clause, found) {
                    negatedFamilies.insert(family)
                }
            }
            /// S6-L61: the id-shaped tokens a positive setting of this clause applied.
            func bind(_ value: NSRange) {
                for (offset, range) in tokenRanges.enumerated() where NSLocationInRange(range.location, value) {
                    idTokens[firstToken + offset].bound = true
                }
            }
            // S6-L45: the model words this clause's owner spans name (settings
            // and mentions, negated or not), judged before the exclusion and
            // condition check below drops the clause.
            if namedExactID { words.exactIDSetting = true }
            for span in settings + mentions.filter({ !taskArgument($0.range) && !informational(clause, $0) }) {
                switch span.kind {
                case "superlative": words.superlative = true
                case "target", "tuple":
                    if matches(span.value, "^" + modelIDToken) {
                        if !settings.contains(where: { $0.range == span.range && $0.kind == span.kind }) { words.exactIDMention = true }
                    } else if matches(span.value, "^(?:" + providerToken + ")$") { words.surface = true }
                    else if matches(span.value, "^" + familyToken) { words.family = true }
                default: break
                }
            }
            // Conditional mentions without a directive do not grant a pin;
            // actual negative setting mentions remain unsupported exclusions.
            if (settings + mentions.filter { !taskArgument($0.range) && !informational(clause, $0) }).contains(where: { candidate in
                negative(clause, candidate) || settings.contains(where: {
                    $0.range == candidate.range && $0.kind == candidate.kind
                }) && conditional(clause, candidate)
            }) { unresolve(.negatedOrConditional); continue }
            for setting in routes {
                let token = setting.value
                if matches(token, #"^(?:codex|코덱스)$"#) { surfaces.insert("codex") }
                else if matches(token, "^(?:" + claudeProviderWords + ")$") {
                    surfaces.insert("claude"); surfaces.insert("claude-chat")
                } else if matches(token, "^(?:" + gptChatProviderWords + ")$") { unresolve(.unsupportedSurface) }
            }
            let quality = matches(clause, #"결과|출력|품질|\b(result|output|quality|parity)\b"#) &&
                matches(clause, #"수준|동등|이상|같거나|똑같|최고|최상|최대|맥스|\b(match|equal|same|equivalent|highest|top|max|maximum|ultra|flagship|quality\s*target)\b"#)
            if quality {
                result.qualityTarget = "current_host_reference"
                // A quality descriptor cannot swallow an independently
                // owned execution setting. Reference words in the task body
                // produced no setting span and therefore create no conflict.
                let executionConstraint = settings.contains { setting in
                    setting.kind != "target" || !matches(setting.value, "^(?:" + providerToken + ")$")
                }
                if executionConstraint { unresolve(.qualityWithSetting) }
                continue
            }
            for setting in settings {
                switch setting.kind {
                case "target":
                    if matches(setting.value, "^(?:" + providerToken + ")$") { continue }
                    if matches(setting.value, #"^(?:gpt|claude)-"#) {
                        if let actual = knownModelIDs.first(where: { $0.lowercased() == setting.value }) { models.insert(actual); bind(setting.valueRange) }
                        else { unresolve(.unregisteredModel(id: setting.value, family: familyOf(id: setting.value))) }
                    } else if let family = familyWords.first(where: { matches(setting.value, "^(?:" + $0.pattern + ")$") })?.family {
                        families.insert(family)
                    }
                case "ceiling": ceiling = true
                case "superlative": unresolve(.superlative)
                case "tuple":
                    let intent = parse(setting.value)
                    // An exact id (a version-qualified name rewritten above)
                    // pins that model; its family word is not read again.
                    if let id = setting.value.range(of: "^" + modelIDToken, options: .regularExpression)
                        .map({ String(setting.value[$0]) }) {
                        if let actual = knownModelIDs.first(where: { $0.lowercased() == id }) { models.insert(actual); bind(setting.valueRange) }
                        else { unresolve(.unregisteredModel(id: id, family: familyOf(id: id))) }
                    } else if let family = intent.modelFamily { families.insert(family) }
                    if let effort = intent.effort { efforts.insert(effort) }
                case "model":
                    if let actual = knownModelIDs.first(where: { $0.lowercased() == setting.value }) { models.insert(actual); bind(setting.valueRange) }
                    else { unresolve(.unregisteredModel(id: setting.value, family: familyOf(id: setting.value))) }
                case "effort":
                    if RCCRuntimeContract.Effort(rawValue: setting.value) != nil { efforts.insert(setting.value) }
                    else { unresolve(.invalidEffort) }
                default:
                    // Generic maximum is the native ceiling in either word
                    // order. A literal `reasoning: max` is handled separately.
                    if matches(setting.value, #"(?:최대|\bmax(?:imum)?|\bhighest)\s*(?:추론|리즈닝|reasoning|effort|thinking)|(?:추론|리즈닝|reasoning|effort|thinking)\s*(?:최대|max(?:imum)?\b|highest\b)"#) { ceiling = true }
                    else if let effort = parse("use " + setting.value).effort { efforts.insert(effort) }
                }
            }
        }
        // A multi-provider instruction is not silently read as an intersection
        // or as a parallel plan. This migration covers ordinary one-route Auto.
        if surfaces.contains("codex") && surfaces.contains("claude") { unresolve(.conflicting) }
        if models.count > 1 || families.count > 1 || efforts.count > 1 ||
            (!models.isEmpty && !families.isEmpty) || (ceiling && !efforts.isEmpty) { unresolve(.conflicting) }
        result.allowedSurfaces = surfaces.sorted()
        result.exactModel = models.count == 1 ? models.first : nil
        result.modelFamily = families.count == 1 ? families.first : nil
        result.effort = efforts.count == 1 ? efforts.first : nil
        result.requireNativeCeiling = ceiling
        return reading()
    }

    /// Review fix 1 (D1): an exact model id is read whole, segments joined by
    /// one "." or "-" and never followed by another segment, so a backtrack
    /// can never cut "gpt-6.2-astra" to "gpt-6" (a sentence-final "." is not
    /// a segment) and "gpt-6.2-astra-preview" is never "gpt-6.2-astra".
    /// Lead decision S6-L46 (release 6b fix round 3): the product words
    /// "claude-code" and "gpt-chat" are provider surface words, never ids.
    static let modelIDToken = #"(?!(?:claude-code|gpt-chat)(?![a-z0-9]|[.\-][a-z0-9]))(?:gpt|claude)-[a-z0-9]+(?:[.\-][a-z0-9]+)*(?![a-z0-9]|[.\-][a-z0-9])"#

    /// The family an exact id names ("gpt-6.2-astra" -> astra,
    /// "claude-sonnet-5" -> sonnet), or nil.
    static func familyOf(id: String) -> String? {
        let parts = id.lowercased().split(separator: "-").map(String.init)
        if parts.first == "claude", parts.count > 1, families.contains(parts[1]) { return parts[1] }
        return parts.reversed().first { families.contains($0) }
    }

    /// Review fix 1 (D2): the owner-facing sentence for an unresolved v2
    /// reading, in the request's language (Korean when it has Hangul). An
    /// unregistered model names the id it read and the registered ids of
    /// that family and asks for the exact version; nothing is guessed.
    /// `korean` (lead decision S6-L42, a route's sentence in its catalog's
    /// language) overrides the text's own language; nil keeps it.
    public static func unresolvedMessage(_ text: String, knownModelIDs: Set<String>, korean override: Bool? = nil) -> String {
        message(for: parseV2Explained(text, knownModelIDs: knownModelIDs).reason, knownModelIDs: knownModelIDs,
                korean: override ?? hasHangul(text))
    }
    /// The sentence of one unresolved reason (nil: the general one).
    public static func message(for reason: UnresolvedReason?, knownModelIDs: Set<String>, korean: Bool) -> String {
        switch reason {
        case .unregisteredModel(let id, let family)?:
            let registered = family.map { family in
                knownModelIDs.filter { $0.hasPrefix("gpt-") || $0.hasPrefix("claude-") }
                    .filter { model($0, belongsTo: family) }.sorted()
            } ?? []
            if korean {
                let list = registered.isEmpty ? "" : " 등록된 \(family ?? "") 모델: " + registered.joined(separator: ", ") + "."
                return "\(id)는 OS-1에 등록된 모델이 아니야.\(list) 버전까지 정확히 말해 줘."
            }
            let list = registered.isEmpty ? "" : " Registered \(family ?? "") models: " + registered.joined(separator: ", ") + "."
            return "\(id) is not a model registered in OS-1.\(list) Please name the exact version."
        case .unsupportedSurface?:
            return korean ? "ChatGPT로는 더 이상 실행하지 않아. Codex나 Claude로 말해 줘." :
                "OS-1 no longer runs requests on ChatGPT. Please name Codex or Claude."
        case .superlative?:
            return korean ? "'가장 강한 모델'은 정확한 모델이 아니야. 모델 이름이나 최대 리즈닝처럼 정확히 말해 줘." :
                "\"The strongest model\" is not an exact model. Please name the model or say maximum reasoning."
        case .qualityWithSetting?:
            return korean ? "품질 목표와 실행 설정을 한 문장에서 같이 정할 수는 없어. 둘 중 하나만 말해 줘." :
                "A quality target and an execution setting in the same sentence cannot both be applied. Please name one."
        case .negatedOrConditional?:
            return korean ? "모델이나 리즈닝을 빼거나 조건부로 정하는 지시는 아직 따를 수 없어. 쓸 것을 직접 말해 줘." :
                "A model or reasoning setting that is excluded or conditional cannot be applied yet. Please name the one to use."
        case .quoted?:
            return korean ? "따옴표가 닫히지 않아서 어떤 모델 설정인지 확정할 수 없어. 다시 말해 줘." :
                "An unclosed quote makes the model setting ambiguous. Please say it again."
        case .conflicting?:
            return korean ? "서로 다른 모델, 제공자 또는 리즈닝이 함께 지정돼서 하나를 고를 수 없어. 하나만 말해 줘." :
                "Two different models, providers or reasoning levels were named, so none was chosen. Please name one."
        case .invalidEffort?:
            return korean ? "리즈닝 값을 알 수 없어. low, medium, high, xhigh, max, ultra 중 하나로 말해 줘." :
                "Unknown reasoning value. Please use low, medium, high, xhigh, max or ultra."
        case .invalidText?, nil:
            return korean ? "요청의 모델 설정을 확정할 수 없어. 모델이나 리즈닝을 다시 말해 줘." :
                "The model setting in this request could not be resolved. Please name the model or reasoning again."
        }
    }

    /// OpenAI families (`gpt-<version>-<family>`); the others are Claude
    /// (`claude-<family>-<version with "-">`).
    static let openAIFamilies: Set<String> = ["sol", "luna", "terra", "astra", "daybreak"]

    /// The exact model id a family word and a version name together: the
    /// known id (an execution profile or a native model) equal to the
    /// canonical id, or that id plus a date suffix ("haiku 4.5" ->
    /// claude-haiku-4-5-20251001) when exactly one exists; otherwise the
    /// canonical id itself, which the exact-id path reports as unresolved
    /// (never another version of the family).
    static func versionedModelID(family: String, version: String, knownModelIDs: Set<String>) -> String {
        let canonical = openAIFamilies.contains(family) ? "gpt-\(version)-\(family)" :
            "claude-\(family)-" + version.replacingOccurrences(of: ".", with: "-")
        let known = knownModelIDs.map { $0.lowercased() }
        if known.contains(canonical) { return canonical }
        let dated = known.filter { $0.hasPrefix(canonical + "-") &&
            $0.dropFirst(canonical.count + 1).range(of: #"^[0-9]{8}$"#, options: .regularExpression) != nil }
        return dated.count == 1 ? dated[0] : canonical
    }

    /// Rewrites every version-qualified family name in `body` (lowercased)
    /// to its exact model id: a version then the family ("6.2 astra",
    /// "gpt 6.2 sol", "6.2 아스트라") or the family then the version ("astra
    /// 6.2", "claude opus 5.5", "하이쿠 5.5"). A version before the family
    /// needs a decimal point or a gpt/claude word ("gpt 6 astra"), so a count
    /// ("3 opus로") is never read as a version. A number not beside a family
    /// word, a version that continues into another number or id ("5-5",
    /// "2.5.1") and a gpt/claude word of the other provider are left alone.
    static func versionQualifiedModelIDs(_ body: String, knownModelIDs: Set<String>) -> String {
        var text = body
        let version = #"([0-9]+(?:\.[0-9]+)?)(?![0-9]|[.\-][0-9])"#
        let provider = #"(?:(gpt|claude|클로드)[\s\-]*)?"#
        for (family, pattern) in familyWords where family != "daybreak" {
            let openAI = openAIFamilies.contains(family)
            for (form, regexText) in [(0, #"(?<![a-z0-9.\-])"# + provider + #"(?<![0-9.])([0-9]+(?:\.[0-9]+)?)[\s\-]*(?:"# + pattern + ")"),
                                      (1, #"(?<![a-z0-9.\-])"# + provider + "(?:" + pattern + #")[\s\-]*"# + version)] {
                guard let regex = try? NSRegularExpression(pattern: regexText) else { continue }
                let ns = text as NSString
                for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                    let word = match.range(at: 1).location == NSNotFound ? nil : ns.substring(with: match.range(at: 1))
                    let number = ns.substring(with: match.range(at: 2))
                    if let word, (word == "gpt") != openAI { continue }
                    let id = versionedModelID(family: family, version: number, knownModelIDs: knownModelIDs)
                    let known = knownModelIDs.contains { $0.lowercased() == id }
                    // Review fix 1 (D2): "1.5 테라", "2테라", "500 terra" is a
                    // quantity (terabytes) unless it names a registered
                    // model: masked, it neither pins a model nor selects
                    // the family ("6.1 테라로 돌려" still pins gpt-6.1-terra).
                    if form == 0, word == nil, family == "terra", !known {
                        text = (text as NSString).replacingCharacters(in: match.range, with: number + " tb")
                        continue
                    }
                    if form == 0, word == nil, !number.contains(".") { continue }
                    text = (text as NSString).replacingCharacters(in: match.range, with: id)
                }
            }
        }
        return text
    }
}
