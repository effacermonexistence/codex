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
    /// sentence only (`unresolvedMessage`); the first reason found is kept.
    /// Release 8b: only the v2 path's safety net (`readV2` with `safetyNet`)
    /// makes unresolved a reading that 930223cc resolved: with
    /// `unconfirmedTarget`, with `conflicting`, with `unsupportedSurface` or
    /// `unregisteredModel` for a name it holds, or, when its example would not
    /// bind the name, with the reason the example itself gets (or none: the
    /// general sentence). The legacy readers (`parseV2ExactIDs`,
    /// `parseV2ModelWords`) keep the net off.
    public enum UnresolvedReason: Equatable, Sendable {
        /// An exact id (written, or a family named with a version) that no
        /// execution profile or native model of this host has.
        case unregisteredModel(id: String, family: String?)
        case unsupportedSurface, superlative, qualityWithSetting, negatedOrConditional, quoted,
             conflicting, invalidEffort, invalidText
        /// Release 8b: a provider or model named for what may be a task (a
        /// question whose own predicate is no routing verb, "클로드로 1+1은?"
        /// included, or a name in a form v2 reads as no setting: "Claude, ...",
        /// "ask Claude ...", "클로드로1+1", "클로드 써서", "클로드가 계산해줘").
        /// OS-1 does not guess, and nothing runs.
        /// `name` is the example's display name; `words` are the owner's words
        /// that name it (empty when the text without them would not let OS-1
        /// choose).
        case unconfirmedTarget(name: String, words: [String])
    }

    public static func parseV2Explained(_ text: String, knownModelIDs: Set<String>)
        -> (intent: RCCRuntimeContract.RoutingIntentV2, reason: UnresolvedReason?) {
        // Release 8b: the v2 path (the builder's `intentV2` through `parseV2`) reads with the safety net on.
        let reading = readV2(text, knownModelIDs: knownModelIDs, safetyNet: true)
        return (reading.intent, reading.reason)
    }

    static func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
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
    /// request; a correction segment is read by `ModelCorrection` (lead
    /// decision S6-L66, fix round 3c).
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
    /// Release 8b: `safetyNet` (the v2 path only: `parseV2Explained`, so `parseV2`, and `unresolvedMessage`) adds
    /// the net after every other rule; the net's own re-readings pass `verifyExample: false`.
    /// Round 3 (stage8b/r3/PLAN.json, E1-E11): every pattern is compiled once (`RIPattern`). With the net on it is
    /// evaluated with NSRegularExpression over one NSString per clause; with the net off (the legacy readers) its source
    /// is evaluated with String.range, as at 930223cc. The net reads only the owner's words (`NetScope`), and its
    /// re-readings keep the outer read's scope. `options` are a conflicting reading's resend options (E11d), else empty.
    private static func readV2(_ text: String, knownModelIDs: Set<String>, safetyNet: Bool = false, verifyExample: Bool = true,
                               scope inherited: NetScope? = nil)
        -> (intent: RCCRuntimeContract.RoutingIntentV2, reason: UnresolvedReason?, namedExactID: Bool, words: ModelWords,
            options: [String]) {
        var result = RCCRuntimeContract.RoutingIntentV2()
        var reason: UnresolvedReason?
        var namedExactID = false
        var words = ModelWords()
        var options: [String] = []
        func unresolve(_ why: UnresolvedReason) { result.state = "unresolved"; if reason == nil { reason = why } }
        guard text.utf8.count <= 64_000, !text.contains("\0") else { unresolve(.invalidText); return (result, reason, false, words, []) }
        func matches(_ value: String, _ pattern: RIPattern) -> Bool {
            safetyNet ? pattern.test(value) : value.range(of: pattern.source, options: .regularExpression) != nil
        }
        /// E1a: a prefix (`matchesBefore`) or a suffix (`matchesAfter`) of a clause, as a range of its one NSString on the
        /// v2 path (the default options give the substring's semantics), as the substring on the legacy path.
        func matchesBefore(_ ns: NSString, _ location: Int, _ pattern: RIPattern) -> Bool {
            safetyNet ? pattern.test(ns, NSRange(location: 0, length: location)) : matches(ns.substring(to: location), pattern)
        }
        func matchesAfter(_ ns: NSString, _ location: Int, _ pattern: RIPattern) -> Bool {
            safetyNet ? pattern.test(ns, NSRange(location: location, length: ns.length - location)) :
                matches(ns.substring(from: location), pattern)
        }
        var body = text.precomposedStringWithCanonicalMapping.lowercased()
        // Round 3 (R1): on the v2 path the text is stored as UTF-16 (`netUTF16`), so NSRegularExpression reads it directly.
        if safetyNet { body = netUTF16(body) as String }
        // Lead decision S6-L38 (release 6b fix round 2): an apostrophe inside a
        // word (an ASCII ' or a curly ’ between a letter or digit and a letter:
        // "os-1's", "gpt-5's", "don’t") is not a quote opener. A curly one is
        // read as the ASCII apostrophe (so "don’t" is "don't" to every rule
        // below, negation included); an ASCII one after a letter never opened
        // a quote, and one between a digit and a letter no longer does (the
        // two quote patterns below). Latin letters only (the text is
        // lowercased): a Korean particle after a closing quote
        // ('gpt-6.2-sol'로) keeps that quote a quote.
        // Quoted/document examples are not owner execution directives. Do not
        // normalize a quoted reference model into an actual execution pin.
        if safetyNet {
            body = rApostrophe.replace(body, "'")
            body = rFence.replace(body, " ")
        } else {
            body = body.replacingOccurrences(of: rApostrophe.source, with: "'", options: .regularExpression)
            body = body.replacingOccurrences(of: rFence.source, with: " ", options: .regularExpression)
        }
        for pattern in rQuotes {
            let ns = body as NSString
            let found = pattern.regex.matches(in: body, range: NSRange(location: 0, length: ns.length))
            guard !found.isEmpty else { continue }
            // A quoted exact ID in an actual use directive is still an
            // exact pin. A quoted command/example remains quoted data.
            if safetyNet {
                // E1c: one forward pass; literalPin's prefix and suffix are read only for a known id.
                var out = "", cursor = 0
                for match in found {
                    let content = ns.substring(with: match.range(at: 1))
                    let literalPin = knownModelIDs.contains(where: { $0.lowercased() == content }) &&
                        (matchesBefore(ns, match.range.location, rLiteralPinBefore) || matchesAfter(ns, NSMaxRange(match.range), rLiteralPinAfter))
                    out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)) + (literalPin ? content : " ")
                    cursor = NSMaxRange(match.range)
                }
                body = out + ns.substring(from: cursor)
            } else {
                for match in found.reversed() {
                    let content = ns.substring(with: match.range(at: 1))
                    let prefix = ns.substring(to: match.range.location)
                    let suffix = ns.substring(from: NSMaxRange(match.range))
                    let literalPin = knownModelIDs.contains(where: { $0.lowercased() == content }) &&
                        (matches(prefix, rLiteralPinBefore) || matches(suffix, rLiteralPinAfter))
                    body = (body as NSString).replacingCharacters(in: match.range, with: literalPin ? content : " ")
                }
            }
        }
        // Unclosed quoted routing data is ambiguous, never an execution pin.
        // Apostrophes in contractions are intentionally not quote openers.
        if (["\"", "`", "“", "”", "‘", "’"].contains(where: body.contains) || matches(body, rUnclosedApostrophe)) &&
            matches(body, rQuotedRouting) {
            unresolve(.quoted)
            words.exactIDSetting = matches(body, rModelID)
            return (result, reason, words.exactIDSetting, words, [])
        }
        // Follow-up of stage 3a (2026-11-17): a family word named WITH its
        // version ("6.2 아스트라로", "astra 6.2", "gpt 6.2 sol", "fable 5.2",
        // "하이쿠 5.5") names that exact model, never another version of the
        // family. Rewritten to the exact id, it takes the exact-id path below.
        body = versionQualifiedModelIDs(body, knownModelIDs: knownModelIDs)
        // Only control-shaped spans own settings. Provider/model/effort words
        // inside the task argument are data, even when another span says use/run.
        typealias SettingSpan = (range: NSRange, valueRange: NSRange, value: String, kind: String)
        let sentences = safetyNet ? rSentenceDot.replace(body, "\n") :
            body.replacingOccurrences(of: rSentenceDot.source, with: "\n", options: .regularExpression)
        let delimiters = CharacterSet(charactersIn: "\n;!?。")
        let clauses = sentences.components(separatedBy: delimiters)
        // The delimiter after each clause, in order (components(separatedBy:)
        // yields one clause more than delimiters): whether that clause asked.
        let enders = sentences.unicodeScalars.filter { delimiters.contains($0) }.map { $0 == "?" }
        func clauseAsked(_ index: Int) -> Bool { index < enders.count && enders[index] }
        // Round 3 (E2): the owner's words, and each clause's line of the body (the "."-to-newline rewrite is 1:1).
        let scope = safetyNet ? (inherited ?? NetScope(body: body)) : NetScope(short: true, ownerLines: [])
        var clauseLine = [0]
        if safetyNet {
            var line = 0
            for (sentence, original) in zip(sentences.unicodeScalars, body.unicodeScalars) {
                if original == "\n" { line += 1 }
                if delimiters.contains(sentence) { clauseLine.append(line) }
            }
        }
        func lineOf(_ index: Int) -> Int { index < clauseLine.count ? clauseLine[index] : 0 }
        func owner(_ index: Int) -> Bool { safetyNet && scope.owns(lineOf(index)) }
        // Round 3 (E7a): whether the owner's words name two targets that do not admit each other.
        var multiTarget = false
        if safetyNet {
            var seenTokens = Set<String>(), seen: [NetTarget] = []
            for (line, content) in body.components(separatedBy: "\n").enumerated() where scope.owns(line) {
                let lineNS = netUTF16(content)
                for match in netTargetPattern.regex.matches(in: lineNS as String, range: NSRange(location: 0, length: lineNS.length)) {
                    let token = lineNS.substring(with: match.range)
                    guard seenTokens.insert(token).inserted, let target = NetTarget(token: token), !seen.contains(target) else { continue }
                    seen.append(target)
                }
            }
            multiTarget = seen.indices.contains { first in seen[(first + 1)...].contains { !seen[first].compatible($0) } }
        }
        /// Release 8b (v2 path only): the names inquiry() dropped, the clauses that kept a route, the names in a no-span form,
        /// and (round 3) every route kept on an owner line; only owner-line clauses feed them (E2).
        var netDrops: [(clause: Int, text: String, span: SettingSpan, asked: Bool)] = []
        var keptRouteClauses = Set<Int>()
        var netItems: [NetItem] = []
        var netKept: [(clause: Int, span: SettingSpan)] = []
        var sawClause = false
        // Round 3 (R1): a clause's no-span matches depend only on its text (and whether it is the first clause): a clause
        // repeated in a pasted log is matched once.
        var noSpanMemo: [String: [(rule: NetRule, matches: [NSTextCheckingResult])]] = [:]
        var surfaces = Set<String>(), models = Set<String>(), families = Set<String>(), efforts = Set<String>()
        var ceiling = false
        for (index, clause) in clauses.enumerated() where !clause.trimmingCharacters(in: .whitespaces).isEmpty {
            let asked = clauseAsked(index)
            let ns: NSString = safetyNet ? netUTF16(clause) : clause as NSString
            let subject = ns as String
            let ownerLine = owner(index)
            let first = !sawClause
            sawClause = true
            func spans(_ pattern: RIPattern, kind: String) -> [SettingSpan] {
                pattern.regex.matches(in: subject, range: NSRange(location: 0, length: ns.length)).map {
                    ($0.range, $0.range(at: 1), ns.substring(with: $0.range(at: 1)), kind)
                }
            }
            // The qualifier is inside the owned target: app screenshots/CLI
            // logs fail the terminal gate, while "Codex CLI to ..." passes.
            // Release 8b review fix (v2 path only): a model word before the particle ("terra 모델로 설명해줘", "fable 5.1
            // 모델로") is the same span as the bare particle; round 3 (E7b): only in the owner's words naming one target.
            let rawRoutes = (ownerLine && !multiTarget ? rRouteModelWord : rRoutePlain).flatMap { spans($0, kind: "target") }
            let tupleSpans = (safetyNet ? rTupleV2 : rTupleLegacy).flatMap { spans($0, kind: "tuple") }
            // Assignments have their own syntax, but an assignment mentioned
            // after "to fix/explain ..." is part of that task, not another knob.
            let assignments = spans(rAssignModel, kind: "model") + spans(rAssignEffort, kind: "effort")
            let effortRaw = (safetyNet ? rEffortFormsV2 : rEffortFormsLegacy).flatMap { spans($0, kind: "effort_phrase") }
            let ceilingRaw = spans(rCeiling, kind: "ceiling") + spans(rSuperlative, kind: "superlative")
            // Bare exclusions/conditionals are not silently erased: the v2
            // wire has no exclusion/conditional routing representation.
            let mentions = spans(rMentionTarget, kind: "target") +
                spans(safetyNet ? rMentionEffortV2 : rMentionEffortLegacy, kind: "effort_phrase")
            // Round 3 (E3): more than 64 spans or no-span matches in one clause is pasted material: no setting, mention,
            // refusal or net item comes from it, and it is no kept-route clause.
            var noSpan: [(rule: NetRule, matches: [NSTextCheckingResult])] = []
            if safetyNet {
                var count = rawRoutes.count + tupleSpans.count + assignments.count + effortRaw.count + ceilingRaw.count + mentions.count
                if ownerLine && count <= 64 {
                    if first { noSpan = netNoSpanMatches(subject, first: true) }
                    else if let known = noSpanMemo[subject] { noSpan = known }
                    else { noSpan = netNoSpanMatches(subject, first: false); noSpanMemo[subject] = noSpan }
                    count += noSpan.reduce(0) { $0 + $1.matches.count }
                }
                if count > 64 { continue }
            }
            func taskArgument(_ range: NSRange) -> Bool {
                if matchesBefore(ns, range.location, rAndButThenEnd) { return false }
                return matchesBefore(ns, range.location, rTaskArgument)
            }
            func negative(_ span: SettingSpan) -> Bool {
                if matchesBefore(ns, span.range.location, rNegativeBefore) || matchesAfter(ns, NSMaxRange(span.range), rNegativeAfter) { return true }
                // Lead decision S6-L60 (fix round 3b): v2 never reads a negated target as a positive setting. A
                // model or provider target is also negated when a verb in the "-지 마 / -지 말" form follows it
                // in its own clause, or stop, quit or "no longer" with use, using or run precedes it.
                guard ["target", "tuple", "model"].contains(span.kind) else { return false }
                return matchesAfter(ns, NSMaxRange(span.range), rNegatedVerbAfter) || matchesBefore(ns, span.valueRange.location, rStopUsingBefore)
            }
            func conditional(_ span: SettingSpan) -> Bool {
                matchesBefore(ns, span.range.location, rConditionalBefore) || matchesAfter(ns, NSMaxRange(span.range), rConditionalAfter)
            }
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
            /// Release 8b: this decision is unchanged, but on the v2 path a list
            /// comma inside the name's own words ("1+1, 2+2 보냈어") no longer ends
            /// its segment (round 3, E4: a part with a Latin word is no list item), and every name dropped here is
            /// read again by the net (`netClass`). Round 3 (E1a): on the v2 path the segment comes from the clause's
            /// comma positions and each span's reading is computed once.
            let commas = safetyNet ? netCommaLocations(ns) : []
            var inquiryMemo: [NetSpanKey: Bool] = [:], baseMemo: [NetSpanKey: Bool] = [:], armMemo: [NetSpanKey: Bool] = [:]
            func inquiry(_ span: SettingSpan) -> Bool {
                let key = NetSpanKey(span.range, span.kind)
                if let known = inquiryMemo[key] { return known }
                let own = ns.substring(with: span.range)
                guard span.kind == "target", matches(own, rParticleEnd) else { inquiryMemo[key] = false; return false }
                let before: String, after: String, partCount: Int
                if safetyNet {
                    before = netCommaBefore(ns, commas, span.range.location)
                    // Release 8b (v2 path only): a list comma in the name's own words does not end its segment.
                    (after, partCount) = netJoinedFirst(ns, commas, from: NSMaxRange(span.range))
                } else {
                    let commaSet = CharacterSet(charactersIn: ",，")
                    before = ns.substring(to: span.range.location).components(separatedBy: commaSet).last ?? ""
                    let afterParts = ns.substring(from: NSMaxRange(span.range)).components(separatedBy: commaSet)
                    (after, partCount) = (afterParts.first ?? "", afterParts.count)
                }
                let segment = (before + own + after).trimmingCharacters(in: .whitespaces)
                let asksByWord = matches(segment, inquiryAsksByWord)
                // An observation is no order either ("계속 astra로 가네", "opus로
                // 답했어"): an exclamative or past-tense report ending.
                let asks = asksByWord || matches(segment, inquiryQuestionEnding) ||
                    (partCount == 1 && asked) ||
                    matches(segment, inquiryObservation)
                // "왜 astra로 가는지 알려줘": the name's own predicate ends in an
                // embedded question (가는지); the request (알려줘) is to explain it.
                var head = after
                if asksByWord {
                    if safetyNet {
                        let afterNS = after as NSString
                        if let cut = rEmbeddedCut.regex.firstMatch(in: after, range: NSRange(location: 0, length: afterNS.length)) {
                            head = afterNS.substring(to: cut.range.location)
                        }
                    } else if let embedded = after.range(of: rEmbeddedCut.source, options: .regularExpression) {
                        head = String(after[..<embedded.lowerBound])
                    }
                }
                // Review of round 3: a polite or volitional request addressed to
                // OS-1 is a request too, with or without the "?" ("astra로 돌려줄
                // 수 있어?", "opus로 해볼래?", "codex로 할래?", "이거 opus로 하면
                // 안 돼?", "claude로 부탁해도 될까요?"): a possibility (줄 수), a
                // permission (해도 돼/될까, 하면 안 돼), a 부탁, or the volitional
                // -ㄹ래 (any syllable closed by ㄹ before 래: 할래, 볼래, 쓸래, 갈래,
                // 돌릴래). A bare propositive question (해볼까?) stays the lead's
                // inquiry.
                let requests = matches(head, inquiryRequestWords) ||
                    volitionalEnding(head)
                let value = asks && !requests
                inquiryMemo[key] = value
                return value
            }
            func informationalBase(_ span: SettingSpan) -> Bool {
                let key = NetSpanKey(span.range, span.kind)
                if let known = baseMemo[key] { return known }
                let value: Bool
                // An explicit postposed control is a separate owner span.
                if matchesBefore(ns, span.range.location, controlPostposed) { value = false }
                else if matchesAfter(ns, NSMaxRange(span.range), aboutSuffix) || inquiry(span) { value = true }
                else if !matchesBefore(ns, span.range.location, rAboutPrefix) { value = false }
                // Instrumental execution is not the object being explained:
                // "explain this using X" vs "explain how to use X".
                else if span.kind == "target" && matches(ns.substring(with: span.range), rUsingVia) {
                    value = matchesBefore(ns, span.range.location, rUsingViaAbout)
                } else { value = true }
                baseMemo[key] = value
                return value
            }
            /// Round 3 (E7c), v2 and an owner line only: a target with a particle that names a provenance or a report
            /// ("코덱스로 만든 코드", "opus 모델로 해봤는데 안 돼") in a text naming two targets, or with the model word, is
            /// no route and no drop of the net.
            func notThisRequest(_ span: SettingSpan) -> Bool {
                guard ownerLine, span.kind == "target" else { return false }
                let key = NetSpanKey(span.range, span.kind)
                if let known = armMemo[key] { return known }
                let own = ns.substring(with: span.range)
                // Correction 1: in a text naming two targets an adnominal before a sequence noun is a step of this request
                // ("코덱스로 테스트한 다음 클로드로 리뷰해줘"), and without the model word a present or future adnominal names
                // this request's object ("클로드로 요약할 글: 코덱스 릴리스 노트"); a lone model-word span reads as before.
                let modelWord = matches(own, rModelWordInSpan)
                let value = matches(own, rParticleEnd) && (multiTarget || modelWord) &&
                    netNotThisRequest(ns.substring(from: NSMaxRange(span.range)), stepAware: multiTarget, currentAdnominalIsRequest: !modelWord)
                armMemo[key] = value
                return value
            }
            func informational(_ span: SettingSpan) -> Bool { notThisRequest(span) || informationalBase(span) }
            /// Release 8b: whether informational() drops `span` through inquiry() (the net's candidates).
            func droppedByInquiry(_ span: SettingSpan) -> Bool {
                !notThisRequest(span) && !matchesBefore(ns, span.range.location, controlPostposed) &&
                    !matchesAfter(ns, NSMaxRange(span.range), aboutSuffix) && inquiry(span)
            }
            let candidates = rawRoutes.filter { !taskArgument($0.range) }
            let routes = candidates.filter { !informational($0) }
            // Round 3 (E6d): a clause whose next clause reports it as typed ("클로드로 1+1은? 이라고 보냈는데 …") gives no
            // net drop or item.
            let reported = ownerLine && index + 1 < clauses.count && netHas(clauses[index + 1], netReportedSpeech)
            // Release 8b (v2 path only): the net's inputs, collected before the negated/conditional check below.
            if ownerLine {
                // keptRouteClauses keeps 15e618be's definition: the routes before the E7c arm.
                if candidates.contains(where: { !informationalBase($0) }) { keptRouteClauses.insert(index) }
                netKept += routes.map { (clause: index, span: $0) }
                if !reported {
                    netDrops += candidates.filter { droppedByInquiry($0) }
                        .map { (clause: index, text: clause, span: $0, asked: asked) }
                    let next = index + 1 < clauses.count ? (text: clauses[index + 1], asked: clauseAsked(index + 1)) : nil
                    netItems += netNoSpanKeep(noSpan, clause: subject, index: index, asked: asked, next: next,
                                              candidates: candidates.map(\.range), taskArgument: { taskArgument($0) })
                }
                // Round 3 (F12): a two-word name after a negated or conditional use verb is refused as the one-word name
                // is ("don't use claude opus for this", "if possible, use claude opus"), never held with an example.
                if netNegatedTwoWord(subject) { unresolve(.negatedOrConditional) }
            }
            var settings = routes
            settings += tupleSpans
            settings += assignments.filter { !taskArgument($0.range) && !informational($0) }
            // Legacy standalone tuple/effort syntax remains supported, but is
            // parsed only in an owned fragment, never across task prose.
            let effortForms = effortRaw.filter { !taskArgument($0.range) && !informational($0) }
            settings += effortForms
            let ceilingForms = ceilingRaw.filter { !taskArgument($0.range) && !informational($0) }
            settings += ceilingForms
            // Round 3 (E7e): a name right before a kept effort phrase or ceiling ("클로드 최대 리즈닝으로 해줘") is held, in a
            // clause that does not only ask.
            if ownerLine && !reported && !(asked && !matches(clause, inquiryRequestWords) && !volitionalEnding(clause)) {
                for span in effortForms + ceilingForms.filter({ $0.kind == "ceiling" })
                where !netNotThisRequest(ns.substring(from: NSMaxRange(span.range))) {
                    let start = max(0, span.range.location - 64)
                    let window = ns.substring(with: NSRange(location: start, length: span.range.location - start)), windowNS = window as NSString
                    guard let name = netEffortName.regex.firstMatch(in: window, range: NSRange(location: 0, length: windowNS.length)),
                          let target = NetTarget(token: windowNS.substring(with: name.range(at: 1))) else { continue }
                    netItems.append(NetItem(target: target, word: windowNS.substring(with: name.range(at: 1)), form: .instrument,
                                            clause: index, range: NSRange(location: start + name.range(at: 1).location,
                                                                         length: name.range(at: 1).length), reportLabel: false))
                }
            }
            settings = settings.filter { !taskArgument($0.range) && !informational($0) }
            // S6-L27: an owner span names an exact id (before any exclusion or condition is judged).
            if settings.contains(where: { $0.kind == "model" ||
                (["target", "tuple"].contains($0.kind) && matches($0.value, rModelIDStart)) }) { namedExactID = true }
            // S6-L45: the model words this clause's owner spans name (settings
            // and mentions, negated or not), judged before the exclusion and
            // condition check below drops the clause.
            if namedExactID { words.exactIDSetting = true }
            let ownedMentions = mentions.filter { !taskArgument($0.range) && !informational($0) }
            for span in settings + ownedMentions {
                switch span.kind {
                case "superlative": words.superlative = true
                case "target", "tuple":
                    if matches(span.value, rModelIDStart) {
                        if !settings.contains(where: { $0.range == span.range && $0.kind == span.kind }) { words.exactIDMention = true }
                    } else if matches(span.value, rProviderWhole) { words.surface = true }
                    else if matches(span.value, rFamilyStart) { words.family = true }
                default: break
                }
            }
            // Conditional mentions without a directive do not grant a pin;
            // actual negative setting mentions remain unsupported exclusions.
            if (settings + ownedMentions).contains(where: { candidate in
                negative(candidate) || settings.contains(where: {
                    $0.range == candidate.range && $0.kind == candidate.kind
                }) && conditional(candidate)
            }) { unresolve(.negatedOrConditional); continue }
            for setting in routes {
                let token = setting.value
                if matches(token, rCodexWhole) { surfaces.insert("codex") }
                else if matches(token, rClaudeWhole) {
                    surfaces.insert("claude"); surfaces.insert("claude-chat")
                } else if matches(token, rChatWhole) { unresolve(.unsupportedSurface) }
            }
            let quality = matches(clause, rQualityResult) && matches(clause, rQualityLevel)
            if quality {
                result.qualityTarget = "current_host_reference"
                // A quality descriptor cannot swallow an independently
                // owned execution setting. Reference words in the task body
                // produced no setting span and therefore create no conflict.
                let executionConstraint = settings.contains { setting in
                    setting.kind != "target" || !matches(setting.value, rProviderWhole)
                }
                if executionConstraint { unresolve(.qualityWithSetting) }
                continue
            }
            for setting in settings {
                switch setting.kind {
                case "target":
                    if matches(setting.value, rProviderWhole) { continue }
                    if matches(setting.value, rModelPrefix) {
                        if let actual = knownModelIDs.first(where: { $0.lowercased() == setting.value }) { models.insert(actual) }
                        else { unresolve(.unregisteredModel(id: setting.value, family: familyOf(id: setting.value))) }
                    } else if let family = rFamilyWholes.first(where: { matches(setting.value, $0.pattern) })?.family {
                        families.insert(family)
                    }
                case "ceiling": ceiling = true
                case "superlative": unresolve(.superlative)
                case "tuple":
                    let intent = parse(setting.value)
                    // An exact id (a version-qualified name rewritten above)
                    // pins that model; its family word is not read again.
                    let exact: String?
                    if safetyNet {
                        let valueNS = setting.value as NSString
                        exact = rModelIDStart.regex.firstMatch(in: setting.value, range: NSRange(location: 0, length: valueNS.length))
                            .map { valueNS.substring(with: $0.range) }
                    } else {
                        exact = setting.value.range(of: rModelIDStart.source, options: .regularExpression).map { String(setting.value[$0]) }
                    }
                    if let id = exact {
                        if let actual = knownModelIDs.first(where: { $0.lowercased() == id }) { models.insert(actual) }
                        else { unresolve(.unregisteredModel(id: id, family: familyOf(id: id))) }
                    } else if let family = intent.modelFamily { families.insert(family) }
                    if let effort = intent.effort { efforts.insert(effort) }
                case "model":
                    if let actual = knownModelIDs.first(where: { $0.lowercased() == setting.value }) { models.insert(actual) }
                    else { unresolve(.unregisteredModel(id: setting.value, family: familyOf(id: setting.value))) }
                case "effort":
                    if RCCRuntimeContract.Effort(rawValue: setting.value) != nil { efforts.insert(setting.value) }
                    else { unresolve(.invalidEffort) }
                default:
                    // Generic maximum is the native ceiling in either word
                    // order. A literal `reasoning: max` is handled separately.
                    if matches(setting.value, rGenericMax) { ceiling = true }
                    else if let effort = parse("use " + setting.value).effort { efforts.insert(effort) }
                }
            }
        }
        // A multi-provider instruction is not silently read as an intersection
        // or as a parallel plan. This migration covers ordinary one-route Auto.
        if surfaces.contains("codex") && surfaces.contains("claude") { unresolve(.conflicting) }
        if models.count > 1 || families.count > 1 || efforts.count > 1 ||
            (!models.isEmpty && !families.isEmpty) || (ceiling && !efforts.isEmpty) { unresolve(.conflicting) }
        // Release 8b: the safety net (v2 path only), after every other rule and only on a resolved reading. A name
        // inquiry() dropped stays dropped (a routing question, or an unasked name with no request elsewhere) or is
        // held (unresolved, with one sentence and a self-checked example). The N1 promotion of a nominal task
        // question to the named provider was dropped after the round-2 review (the lead's condition: a wrong pin
        // found), so the net never adds a constraint.
        /// Round 3 (E11d): the resend options of two or three held names refused as conflicting: the held targets no
        /// other held target honours, named in disjoint clauses, each of whose resends (its example with the text
        /// without the other options' words) binds that option alone in both languages; else none.
        func conflictOptions(_ held: [NetItem]) -> [String] {
            let ordered = held.sorted { ($0.clause, $0.range.location) < ($1.clause, $1.range.location) }
            var named: [NetTarget] = []
            for item in ordered where !named.contains(item.target) { named.append(item.target) }
            let chosen = named.filter { target in !named.contains { $0 != target && target.honoured(by: $0) } }
            guard (2...3).contains(chosen.count) else { return [] }
            let clausesOf = chosen.map { target in Set(held.filter { $0.target == target }.map(\.clause)) }
            for first in clausesOf.indices {
                for second in clausesOf.indices where second > first && !clausesOf[first].isDisjoint(with: clausesOf[second]) { return [] }
            }
            let lowered = text.precomposedStringWithCanonicalMapping.lowercased()
            for target in chosen {
                let others = held.filter { $0.target != target && chosen.contains($0.target) }.map(\.word)
                guard !others.contains("") else { return [] }
                let without = others.reduce(lowered) { $0.replacingOccurrences(of: $1, with: " ") }
                for korean in [true, false] {
                    let check = readV2(unconfirmedExample(name: target.displayName(knownModelIDs), korean: korean) + " " + without,
                                       knownModelIDs: knownModelIDs, safetyNet: true, verifyExample: false, scope: scope).intent
                    guard check.state == "resolved", target.bound(by: check), !target.foreign(in: check) else { return [] }
                }
            }
            return chosen.map { $0.displayName(knownModelIDs) }
        }
        /// The net's outcome (DESIGN-8B-R2 rule 4, steps a, b and d to h; step c, the N1 promotion, was dropped after
        /// the round-2 review: nothing is promoted).
        func netOutcome(_ heldItems: [NetItem]) {
            // a. A name the reading already honours drops out.
            let held = heldItems.filter { !$0.target.honours(surfaces: surfaces, families: families, models: models) }
            guard !held.isEmpty else { return }
            let targets = held.map(\.target)
            // b. ChatGPT and an unregistered id keep their own sentences.
            if targets.contains(.surface("chatgpt")) { unresolve(.unsupportedSurface); return }
            for case .model(let id) in targets where !knownModelIDs.contains(where: { $0.lowercased() == id }) {
                unresolve(.unregisteredModel(id: id, family: familyOf(id: id))); return
            }
            // d. What is held names one provider and at most one family or model.
            let specific = Set(targets.filter { if case .surface = $0 { return false } else { return true } })
            guard Set(targets.map(\.provider)).count == 1, specific.count <= 1,
                  let name = targets.max(by: { $0.specificity < $1.specificity }) else {
                if verifyExample && text.utf8.count <= 4000 { options = conflictOptions(held) }
                unresolve(.conflicting); return
            }
            // e. The example names the most specific held target; a held form with no word offers no second branch.
            let display = name.displayName(knownModelIDs)
            var owned: [String] = []
            for item in held where !owned.contains(item.word) && owned.count < 5 { owned.append(item.word) }
            if held.contains(where: { $0.word.isEmpty }) { owned = [] }
            if verifyExample {
                // f. Both examples, sent with the text, bind that name and nothing of another provider. Review fix
                // (round 2): when one would not, the sentence says why it would not. Conflicting only when the text
                // names another provider, or a second family or model, beside the example; otherwise the reason the
                // example itself gets ("opus로 이 출력이 이상한 이유가 뭐야?": the quality rule's), or the general sentence.
                for korean in [true, false] {
                    let check = readV2(unconfirmedExample(name: display, korean: korean) + " " + text,
                                       knownModelIDs: knownModelIDs, safetyNet: true, verifyExample: false, scope: scope)
                    let example = check.intent
                    guard example.state == "resolved", name.bound(by: example), !name.foreign(in: example) else {
                        switch check.reason {
                        case .conflicting?: unresolve(.conflicting)
                        case _ where name.foreign(in: example): unresolve(.conflicting)
                        case .unconfirmedTarget?, nil: result.state = "unresolved"
                        case let other?: unresolve(other)
                        }
                        return
                    }
                }
                // g. The second branch: the text without the owner's words still says something and pins nothing
                // (round 3: no surface, family or model; an effort, a ceiling or a quality target may stay); else it is
                // not offered.
                let without = owned.reduce(text.precomposedStringWithCanonicalMapping.lowercased()) {
                    $0.replacingOccurrences(of: $1, with: " ")
                }
                let reading = readV2(without, knownModelIDs: knownModelIDs, safetyNet: true, verifyExample: false, scope: scope).intent
                if reading.state != "resolved" || !reading.allowedSurfaces.isEmpty || reading.modelFamily != nil ||
                    reading.exactModel != nil || !matches(without, rLetterOrDigit) { owned = [] }
            }
            // h.
            unresolve(.unconfirmedTarget(name: display, words: owned))
        }
        if safetyNet, result.state == "resolved" {
            // E5: whether each owner clause that kept no route asks for something, counted once (short texts only).
            var requestFlags = [Bool](repeating: false, count: clauses.count), requestTotal = 0
            if scope.short {
                for index in clauses.indices where owner(index) && !keptRouteClauses.contains(index) &&
                    !clauses[index].trimmingCharacters(in: .whitespaces).isEmpty &&
                    netRequests(clauses[index], asked: clauseAsked(index)) {
                    requestFlags[index] = true; requestTotal += 1
                }
            }
            /// Whether a request comes elsewhere than the dropped name's own segment: another clause that kept no
            /// route, or, when its own clause kept none, that clause's other comma segments.
            func requestElsewhere(_ drop: (clause: Int, text: String, span: SettingSpan, asked: Bool)) -> Bool {
                if requestTotal - (requestFlags[drop.clause] ? 1 : 0) > 0 { return true }
                guard !keptRouteClauses.contains(drop.clause) else { return false }
                let ns = drop.text as NSString
                let before = ns.substring(to: drop.span.range.location).components(separatedBy: netCommas).dropLast()
                let after = netJoined(ns.substring(from: NSMaxRange(drop.span.range)).components(separatedBy: netCommas)).dropFirst()
                return (before + after).contains { netRequests($0, asked: drop.asked) }
            }
            // E2: in a material text (not short), a line's own request or question.
            var lineRequests: [Int: Bool] = [:], lineQuestions: [Int: Bool] = [:]
            func lineRequest(_ line: Int) -> Bool {
                if let known = lineRequests[line] { return known }
                let value = clauses.indices.contains { lineOf($0) == line && netRequests(clauses[$0], asked: clauseAsked($0)) }
                lineRequests[line] = value
                return value
            }
            func lineAsks(_ line: Int) -> Bool {
                if let known = lineQuestions[line] { return known }
                let value = clauses.indices.contains {
                    lineOf($0) == line && !clauses[$0].trimmingCharacters(in: .whitespaces).isEmpty &&
                        (clauseAsked($0) || netHas(clauses[$0], inquiryAsksByWord))
                }
                lineQuestions[line] = value
                return value
            }
            var items = netItems
            if !scope.short {
                items = items.filter { item in
                    guard [.vocative, .mention, .addressSpace, .greetingSpace].contains(item.form) else { return true }
                    return lineRequest(lineOf(item.clause)) || lineAsks(lineOf(item.clause))
                }
            }
            for drop in netDrops {
                guard let target = NetTarget(token: drop.span.value) else { continue }
                let word = (drop.text as NSString).substring(with: drop.span.range)
                switch netClass(drop.text, drop.span.range, asked: drop.asked) {
                case .routing: continue
                case .unasked:
                    guard scope.short ? requestElsewhere(drop) : lineRequest(lineOf(drop.clause)) else { continue }
                    items.append(NetItem(target: target, word: word, form: .drop, clause: drop.clause, range: drop.span.range, reportLabel: false))
                case .task:
                    items.append(NetItem(target: target, word: word, form: .drop, clause: drop.clause, range: drop.span.range, reportLabel: false))
                }
            }
            // E10 (1): a report label ("Claude: 작업 완료했습니다.") in a text naming one target is no address.
            if !multiTarget { items.removeAll { $0.reportLabel } }
            // E10 (2): an address the reading does not honour yields to a directive route kept for another target, when
            // nothing of its own asks for a task between them (its own clause) or after it (another clause it did not ask).
            // The route's own words before it start after the last comma, and in the address's own clause after the
            // address (`start`): "Claude: use codex for this" is a directive use.
            func directive(_ kept: (clause: Int, span: SettingSpan), from start: Int) -> Bool {
                let keptNS = clauses[kept.clause] as NSString, keptAsked = clauseAsked(kept.clause)
                let own = keptNS.substring(with: kept.span.range)
                let comma = netCommaLocations(keptNS).last(where: { $0 < kept.span.range.location }).map { $0 + 1 } ?? 0
                let cut = min(max(start, comma), kept.span.range.location)
                let before = keptNS.substring(with: NSRange(location: cut, length: kept.span.range.location - cut))
                let suffix = keptNS.substring(from: NSMaxRange(kept.span.range))
                let segment = before + own + (suffix.components(separatedBy: netCommas).first ?? "")
                if keptAsked && !netHas(segment, netPoliteAsk) && !netHas(segment, netKoreanRequestWords) && !volitionalEnding(segment) {
                    return false
                }
                if netHas(own, rParticleEnd) { return netOwnRequest(suffix, asked: keptAsked, .use) }
                if netHas(own, netRouteVerbStart) { return netHas(before, netDirectiveFillers) || netHas(before, netTaskVerbStart) }
                return true
            }
            let yielding: Set<NetForm> = [.vocative, .mention, .addressSpace, .greetingSpace, .with, .subject, .agentAddress]
            items.removeAll { item in
                guard yielding.contains(item.form), !netKept.isEmpty,
                      !item.target.honours(surfaces: surfaces, families: families, models: models) else { return false }
                let itemNS = clauses[item.clause] as NSString, end = NSMaxRange(item.range)
                return netKept.contains { kept in
                    if kept.clause == item.clause {
                        guard kept.span.range.location >= end, directive(kept, from: end) else { return false }
                        return !netOwnTask(itemNS.substring(with: NSRange(location: end, length: kept.span.range.location - end)),
                                           connectives: item.form != .subject)
                    }
                    return directive(kept, from: 0) && !clauseAsked(item.clause) &&
                        !netOwnTask(itemNS.substring(from: end), connectives: false)
                }
            }
            netOutcome(items)
        }
        result.allowedSurfaces = surfaces.sorted()
        result.exactModel = models.count == 1 ? models.first : nil
        result.modelFamily = families.count == 1 ? families.first : nil
        result.effort = efforts.count == 1 ? efforts.first : nil
        result.requireNativeCeiling = ceiling
        return (result, reason, namedExactID, words, options)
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

    // MARK: Round 3 (R1): readV2's patterns, compiled once; the sources are 15e618be's (`source` is what the legacy readers
    // evaluate with String.range).

    static let rApostrophe = RIPattern(#"(?<=[a-z0-9])’(?=[a-z])"#)
    static let rFence = RIPattern(#"```[\s\S]*?```"#)
    static let rQuotes: [RIPattern] = [#"`([^`\n]*)`"#, #"\"([^\"\n]*)\""#, #"“([^”\n]*)”"#, #"‘([^’\n]*)’"#,
                                       #"(?<![a-z])(?!(?<=[0-9])'[a-z])'([^'\n]*)'(?![a-z])"#].map { RIPattern($0) }
    static let rLiteralPinBefore = RIPattern(#"(?:\buse|\bmodel\s*:|모델)\s*$"#)
    static let rLiteralPinAfter = RIPattern(#"^\s*(?:으로|로|한테|에게)"#)
    static let rUnclosedApostrophe = RIPattern(#"(?<![a-z])(?!(?<=[0-9])'[a-z])'"#)
    static let rQuotedRouting = RIPattern(#"gpt-|claude-|codex|코덱스|클로드|reasoning|effort|리즈닝|추론|model\s*:"#)
    static let rModelID = RIPattern(modelIDToken)
    static let rModelIDStart = RIPattern("^" + modelIDToken)
    static let rSentenceDot = RIPattern(#"\.(?=\s|$)"#)
    static let rvProviderToken = "(?:codex|코덱스|" + claudeProviderWords + "|" + gptChatProviderWords + ")"
    static let rvFamilyToken = "(?:" + familyWords.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") + ")"
    static let rvTargetToken = "(?:(?:" + modelIDToken + "|" + familyWords.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") +
        ")|" + rvProviderToken + ")"
    static let rvEffortValue = #"(?:max(?:imum)?|highest|high|x[\s-]?high|extra[\s-]?high|medium|low|minimal|minimum|ultra|최대|맥스|높은|높게|중간|낮은|낮게|최소|울트라)"#
    /// Round 3 (E7d): the v2 path's effort value never starts inside a Latin word ("index high" is no "x high").
    static let rvEffortValueV2 = "(?<![a-z])" + rvEffortValue
    static func rvEffortToken(_ value: String) -> String {
        "(?:" + value + #"\s*(?:reasoning|effort|thinking|리즈닝|추론)|(?:reasoning|effort|thinking|리즈닝|추론)\s*"# + value + ")"
    }
    static let rvEnd = #"(?=$|\s*[,;:.!?]|\s+(?:to|for|please|with|at|and|but|without|if|unless|instead|now|today|tomorrow|first|here)(?![a-z])|\s+(?:reasoning|effort|thinking)\s*[:=]|\s+(?:(?:is|are)\s+)?not\b|\s*(?:으로|로|한테|에게|말고|빼고|쓰지|(?:사용|선택|실행)?하지\s*마|아니라|필요\s*없|원하지))"#
    static func rRoutes(modelWord: String) -> [RIPattern] {
        let target = "(" + rvTargetToken + ")" + #"(?:\s+[0-9]+(?:\.[0-9]+)*)?(?:\s+(?:cli|app|model))?"#
        return [
            #"\b(?:use|using|via|run|execute)\s+(?:the\s+)?"# + target + rvEnd,
            #"\b(?:run|execute|route|send)\b(?:(?!\b(?:and|but|then)\b|[,;.!?\n]).){0,120}?\b(?:on|with|to|via)\s+(?:the\s+)?"# + target + rvEnd,
            "(" + rvTargetToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?"# + modelWord + #"\s*(?:으로|로|한테|에게)(?=\s|$|[,.!?]|돌려|설명|실행|써|사용|해|보내|맡겨)"#,
            "(" + rvTargetToken + #")\s+(?:써줘|사용해|돌려|실행해|맡겨|보내줘)"#,
        ].map { RIPattern($0) }
    }
    static let rRoutePlain = rRoutes(modelWord: "")
    static let rRouteModelWord = rRoutes(modelWord: #"(?:\s*(?:model|모델))?"#)
    static func rTuples(_ value: String) -> [RIPattern] {
        let tuple = "(?:" + rvFamilyToken + "|" + modelIDToken + #")(?:\s+[0-9]+(?:\.[0-9]+)*)?\s+"# + value
        return [RIPattern(#"^\s*("# + tuple + ")" + rvEnd), RIPattern(#"\b(?:use|using)\s+(?:the\s+)?("# + tuple + ")" + rvEnd)]
    }
    static let rTupleLegacy = rTuples(rvEffortValue)
    static let rTupleV2 = rTuples(rvEffortValueV2)
    static let rAssignModel = RIPattern(#"(?:model|모델)\s*[:=]\s*([^\s,;!?。]*)"#)
    static let rAssignEffort = RIPattern(#"(?:reasoning|effort|리즈닝|추론)\s*[:=]\s*([^\s,;!?。]*)"#)
    static let rAndButThenEnd = RIPattern(#"\b(?:and|but|then)\s*$"#)
    static let rTaskArgument = RIPattern(#"\b(?:to|for)\s+(?:fix|explain|compare|describe|review|debug|analyze|analyse|test|check|implement|write|summarize)\b[^;.!?\n]*$"#)
    static func rEffortForms(_ token: String) -> [RIPattern] {
        [#"\b(?:use|using|with|at|run)\s+(?:the\s+)?("# + token + #")(?:\s+(?:mode|level))?"# + rvEnd,
         #"^\s*("# + token + #")(?:\s+(?:mode|level))?"# + rvEnd,
         "(" + token + #")\s*(?:으로|로)(?=\s|$|해|실행|돌려)"#,
         #"(?<![a-z])(x[\s-]?high)(?![a-z])"#].map { RIPattern($0) }
    }
    static let rEffortFormsLegacy = rEffortForms(rvEffortToken(rvEffortValue))
    static let rEffortFormsV2 = rEffortForms(rvEffortToken(rvEffortValueV2))
    static let rCeiling = RIPattern(#"(최대로)\s*(?:실행|돌려)"#)
    static let rSuperlative = RIPattern(#"\b(?:use|run|execute)\s+(?:the\s+)?((?:strongest|best|top|flagship)\s+model)\b"#)
    static let rMentionTarget = RIPattern("(" + rvTargetToken + #")(?:\s+[0-9]+(?:\.[0-9]+)*)?(?:\s+(?:cli|app|model))?"# + rvEnd)
    static let rMentionEffortLegacy = RIPattern("(" + rvEffortToken(rvEffortValue) + #")(?:\s+(?:mode|level))?"# + rvEnd)
    static let rMentionEffortV2 = RIPattern("(" + rvEffortToken(rvEffortValueV2) + #")(?:\s+(?:mode|level))?"# + rvEnd)
    static let rProviderWhole = RIPattern("^(?:" + rvProviderToken + ")$")
    static let rFamilyStart = RIPattern("^" + rvFamilyToken)
    static let rCodexWhole = RIPattern(#"^(?:codex|코덱스)$"#)
    static let rClaudeWhole = RIPattern("^(?:" + claudeProviderWords + ")$")
    static let rChatWhole = RIPattern("^(?:" + gptChatProviderWords + ")$")
    static let rModelPrefix = RIPattern(#"^(?:gpt|claude)-"#)
    static let rFamilyWholes: [(family: String, pattern: RIPattern)] = familyWords.map { ($0.family, RIPattern("^(?:" + $0.pattern + ")$")) }
    static let rQualityResult = RIPattern(#"결과|출력|품질|\b(result|output|quality|parity)\b"#)
    static let rQualityLevel = RIPattern(#"수준|동등|이상|같거나|똑같|최고|최상|최대|맥스|\b(match|equal|same|equivalent|highest|top|max|maximum|ultra|flagship|quality\s*target)\b"#)
    static let rGenericMax = RIPattern(#"(?:최대|\bmax(?:imum)?|\bhighest)\s*(?:추론|리즈닝|reasoning|effort|thinking)|(?:추론|리즈닝|reasoning|effort|thinking)\s*(?:최대|max(?:imum)?\b|highest\b)"#)
    static let rNegativeBefore = RIPattern(negativeBefore)
    static let rNegativeAfter = RIPattern(negativeAfter)
    static let rNegatedVerbAfter = RIPattern(negatedVerbAfter)
    static let rStopUsingBefore = RIPattern(stopUsingBefore)
    static let rConditionalBefore = RIPattern(#"\b(?:if|unless)\b|만약|(?:하면|라면|일\s*경우)|\b(?:would|could)\b(?!\s+(?:you\b|like\s+you\s+to\b))"#)
    static let rConditionalAfter = RIPattern(#"^\s+(?:if|unless)\b"#)
    static let rParticleEnd = RIPattern(#"(?:으로|로|한테|에게)$"#)
    static let rEmbeddedCut = RIPattern(#"(?:는지|은지|인지|던지|냐고)"#)
    static let rAboutPrefix = RIPattern(#"^\s*(?:please\s+)?(?:(?:can|could|would)\s+you\s+)?(?:explain|describe|compare|summarize|tell\s+me|what|which|why|how|does|supports?)\b"#)
    static let rUsingVia = RIPattern(#"^\s*(?:using|via)\b"#)
    static let rUsingViaAbout = RIPattern(#"\b(?:how|why|what|whether|means?|meaning|is|are|was|were|been)\s*(?:to\s*)?$"#)
    static let rLetterOrDigit = RIPattern(#"[\p{L}\p{N}]"#)
    static let rModelWordInSpan = RIPattern("모델|model")

    // MARK: Release 8b: the safety net of the v2 path (DESIGN-8B-R2 result.final; round 3: stage8b/r3/PLAN.json)

    /// Lines 501, 504, 506 and 521 of inquiry() at 930223cc (its question words, question ending, observation
    /// ending and request words) and informational()'s two early patterns, as statics the net reuses; unchanged.
    static let inquiryAsksByWord = RIPattern(#"(?<![가-힣])(?:왜|어째서|어떻게|뭐|무엇|무슨|어디|언제|누가|누구|얼마나|몇)(?![가-힣])|(?<![a-z])(?:why|how\s+come|what|which|where|when|who)(?![a-z])"#)
    static let inquiryQuestionEnding = RIPattern(#"(?:냐|니|나요|까|까요|던가|는가)$"#)
    static let inquiryObservation = RIPattern(#"(?:네|네요|구나|구만|군|군요|더라|던데|[었았였했갔]어|[었았였했갔]네|[었았였했갔]다|간다|가고\s*있어)$"#)
    static let inquiryRequestWords = RIPattern(#"줘|주세요|주실|줄래|주라|줄\s*수|봐(?!서)|(?:하|가|쓰|돌리|해보|써보)자(?![가-힣])|해도\s*(?:돼|되|될)|(?:하|쓰|돌리)면\s*안\s*(?:돼|되|될)|부탁|(?<![a-z])(?:run|use|switch|please)(?![a-z])"#)
    /// Round 3 (E10): inquiry()'s request words without its English words.
    static let netKoreanRequestWords = RIPattern(#"줘|주세요|주실|줄래|주라|줄\s*수|봐(?!서)|(?:하|가|쓰|돌리|해보|써보)자(?![가-힣])|해도\s*(?:돼|되|될)|(?:하|쓰|돌리)면\s*안\s*(?:돼|되|될)|부탁"#)
    static let controlPostposed = RIPattern(#"[,;]\s*$|\b(?:and|but|then)\s*$"#)
    static let aboutSuffix = RIPattern(#"^\s*(?:지원해|설정이|사용법|쓰는\s*법|실행하는\s*(?:법|방법))"#)
    /// Whether `text` holds the volitional ending -ㄹ래 (래 after a Hangul
    /// syllable whose final consonant is ㄹ: 할래, 볼래, 돌릴래).
    static func volitionalEnding(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count >= 2 else { return false }
        for index in 1..<scalars.count where scalars[index] == "래" {
            let value = scalars[index - 1].value
            if value >= 0xAC00 && value <= 0xD7A3 && (value - 0xAC00) % 28 == 8 { return true }
        }
        return false
    }

    /// What the net makes of one name inquiry() dropped: a routing question (it stays dropped, as on 930223cc), an
    /// unasked name (dropped unless a request comes elsewhere, then held), or a possible task (held). The design's
    /// fourth class, N1's nominal task question promoted to the named provider, was dropped after the round-2 review
    /// (the lead's condition: a wrong pin found); such a question is a possible task now.
    enum NetClass: Equatable, Sendable { case routing, unasked, task }
    /// The verb classes: motion (가다, 돌다, 넘어가다, 바뀌다, a stative NOUN+되다: 설정돼, 처리돼, 할당돼),
    /// hand-over or switch (돌리다, 보내다, 맡기다, 시키다, 넘기다, 바꾸다, 묻다, NOUN+하다) and do, use or answer
    /// (하다, 쓰다, 답하다, 사용하다, 되다).
    enum NetVerb: Equatable, Sendable { case motion, handover, doUse }
    /// Round 3: the forms an item of the net comes from (E8, E10).
    enum NetForm: Equatable, Hashable, Sendable {
        case drop, vocative, mention, addressSpace, greetingSpace, ask, with, withEnd, glued, use, variant, subject, useTwo, select,
             agent, agentAddress, instrument
    }
    /// Round 3: one held name: its target, the owner's word (empty: no second branch), its form, clause and match.
    struct NetItem {
        var target: NetTarget, word: String, form: NetForm, clause: Int, range: NSRange, reportLabel: Bool
    }
    struct NetSpanKey: Hashable {
        let location: Int, length: Int, kind: String
        init(_ range: NSRange, _ kind: String) { location = range.location; length = range.length; self.kind = kind }
    }
    /// Round 3 (E2): the owner's own words. A short text (at most 4 non-empty lines and 1,000 bytes, not a transcript) is
    /// all the owner's; otherwise only its first and last non-empty lines are, and a transcript's labelled lines never.
    struct NetScope: Sendable {
        let short: Bool
        let ownerLines: Set<Int>
        init(short: Bool, ownerLines: Set<Int>) { self.short = short; self.ownerLines = ownerLines }
        init(body: String) {
            let lines = body.components(separatedBy: "\n")
            let filled = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
            let labelled = Set(filled.filter { RoutingIntent.netLabel.test(lines[$0]) })
            let transcript = labelled.count >= 2
            short = !transcript && filled.count <= 4 && body.utf8.count <= 1_000
            var owner = Set<Int>()
            if let first = filled.first { owner.insert(first) }
            if let last = filled.last { owner.insert(last) }
            if transcript { owner.subtract(labelled) }
            ownerLines = owner
        }
        func owns(_ line: Int) -> Bool { short || ownerLines.contains(line) }
    }
    /// Round 3 (R1): a copy of `text` stored as UTF-16. NSRegularExpression reads such a string directly; a native Swift
    /// string with non-ASCII text is transcoded on every access. The matches are the same.
    static func netUTF16(_ text: String) -> NSString {
        let units = Array(text.utf16)
        return units.isEmpty ? "" : units.withUnsafeBufferPointer { NSString(characters: $0.baseAddress!, length: $0.count) }
    }
    static let netLabel = RIPattern(#"^\s*[\p{L}][\w.\-]{0,23}\s*[:：](?!//)"#)

    // The net's lexicons (DESIGN-8B-R2 rule 7), exact.
    static let netAdverbs: Set<String> = Set(("안 못 계속 계속해서 또 또다시 다시 자꾸 그냥 지금 이제 이젠 좀 항상 늘 맨날 매번 언제나 " +
        "여전히 자동으로 아직 아직도 요즘 요새 벌써 이미 혹시 왜 어째서 정말 진짜 결국 원래 이번 이번에도 이번엔 이번에는 요번 아까 " +
        "방금 오늘 어제 내일 주로 보통 굳이 꼭 다 전부 일단 먼저 여태 도대체 대체 자주 얼마나 몇 번 번이나 몇번 언제 언제부터 " +
        "언제까지").split(separator: " ").map(String.init))
    static let netQuestionWord = RIPattern(#"^(?:왜|어째서|어떻게|어떤|뭐|뭘|뭔|무엇|무슨|어디|언제|누가|누구|얼마|몇|어느)|^(?:what|which|where|when|who|how|why)$"#)
    static let netBareQuestionWords: Set<String> = ["왜", "어째서", "어떻게", "언제", "어디", "뭐", "무엇", "누가", "누구", "얼마나", "몇",
                                                    "why", "how", "what", "when", "where", "who", "which"]
    static let netWhy = RIPattern(#"(?<![가-힣])(?:왜|어째서)(?![가-힣])|(?<![a-z])(?:why|how\s+come)(?![a-z])"#)
    /// Review fix (round 2): 처리, 할당, 매핑, 분기, 배분 and 이관 join the stative NOUN+되다 nouns ("codex로 처리돼?").
    static let netMotion = RIPattern(#"^(?:가(?=$|[요냐니나네고지죠야는려면])|간(?=$|[다대데지])|갈(?=$|[래까게지])|감$|갑니|갑시|갔|돌(?=[아았고지까면])|도는|돈다|넘어(?:가|간|갈|갔|감)|들어(?:가|간|갈|갔)|바뀌|바뀐|바뀔|바뀜|바뀝|바꼈|바껴|(?:설정|연결|전환|변경|고정|지정|선택|배정|실행|라우팅|지원|처리|할당|매핑|분기|배분|이관)(?:돼|되|된|될|됐|됨|됩))"#)
    static let netHandover = RIPattern(#"^(?:돌리|돌려|돌린|돌릴|돌림|돌립|돌렸|보내|보낸|보낼|보냄|보냅|보냈|맡기|맡겨|맡긴|맡길|맡김|맡깁|맡겼|시키|시켜|시킨|시킬|시킴|시킵|시켰|넘기|넘겨|넘긴|넘길|넘김|넘깁|넘겼|바꾸|바꿔|바꾼|바꿀|바꿈|바꿉|바꿨|물어|물었|묻|여쭤|(?:라우팅|실행|전환|변경|설정|연결|고정|지정|선택|배정)(?:해|하|했|한|할|함|합))"#)
    static let netDo = RIPattern(#"^(?:해(?=$|[요야서도볼봐버놓라])|하(?=[냐니는자지고면네게려요죠]|나(?:$|요))|했|할(?=$|[래까게거지])|한(?=$|[다대데지])|함$|합니|합시|쓰(?=[냐니나는자지고면네게려요죠])|써(?=$|[요야서도볼봐])|썼|쓸(?=$|[래까게거지])|쓴$|씀$|씁니|답(?=[했해하할한함합])|(?:대답|응답|답변|사용)(?=[해하했할한함합])|돼(?=$|[요서도야])|되(?=[냐니나요지죠어었는])|됐|됨$|될(?=$|[까래지])|된$|됩니)"#)
    /// Round 3 (E6b): the going verbs (가다, 넘어가다, 들어가다, 라우팅되다), read after a leading 안 or 못.
    static let netGoing = RIPattern(#"^(?:가(?=$|[요냐니나네고지죠야는려면])|간(?=$|[다대데지])|갈(?=$|[래까게지])|감$|갑니|갑시|갔|넘어(?:가|간|갈|갔|감)|들어(?:가|간|갈|갔)|라우팅(?:돼|되|된|될|됐|됨|됩))"#)
    static let netGeoTail = RIPattern(#"^(?:거|건|것|게|걸)(?:이|은|는|도|을|를|야|예요|에요|여|임|지|죠|냐|니|나|나요|가|가요|까|요|이야|이지|일까|인가|인가요|데|고|든)?$"#)
    static let netTailPatterns: [(flag: String, pattern: RIPattern)] = [
        ("jung", RIPattern(#"^중(?:이야|이니|이냐|이에요|이지|이죠|인가|인가요|임|이었어|이었니)?$"#)), ("mat", RIPattern(#"^맞\S*$"#)),
        ("ani", RIPattern(#"^(?:아니|아냐)\S*$"#)), ("bo", RIPattern(#"^(?:본|봤|보는|보니|볼|봄)\S*$"#)),
        ("grae", RIPattern(#"^(?:그래|그런|그렇|때문)\S*$"#)), ("gat", RIPattern(#"^같\S*$"#)), ("jeok", RIPattern(#"^적(?:이|은|도)?$"#)),
    ]
    static let netEvaluative = RIPattern(#"^(?:나아|나을|낫|좋아|좋을|좋지|좋겠|괜찮|어때|어떨|빨라|빠를|편해|편할)\S*$"#)
    static let netReasonNoun = RIPattern(#"^(?:이유|까닭|원인|때문|작업|요청|태스크|질문|메시지|프롬프트|경우|횟수|비율|빈도)"#)
    static let netRoutingObject = RIPattern(#"^(?:요청|질문|작업|일|메시지|프롬프트|태스크|이거|그거|저거|이것|그것|저것)"#)
    /// Round 3 (E6b): a noun OS-1 routes, and a routed pronoun.
    static let netRoutableNoun = RIPattern(#"^(?:요청|질문|작업|메시지|프롬프트|태스크)(?:들)?(?:을|를|이|가|은|는|도)?$"#)
    static let netRoutedPronoun = RIPattern(#"^(?:이거|그거|저거|이것|그것|저것)(?:도|는|은|이|가|를|을)?$"#)
    static let netNotSubject: Set<String> = ["누가", "같이", "많이", "깊이", "높이", "굳이", "일찍이", "깨끗이", "가까이", "일일이", "틈틈이",
                                             "이게", "그게", "저게"]
    static let netCounter = RIPattern(#"^(?:번째|번|개|시|시간|분|초|퍼센트|프로|원|달러|토큰|회|건|째)"#)
    /// Review fix (round 2): determiners that may stand before a routing noun in the middle of an embedded motion
    /// predicate ("codex로 이 요청 언제 가는지 알려줘").
    static let netDeterminers: Set<String> = ["이", "그", "저", "내", "제", "우리"]
    static let netTaskImperative = RIPattern(#"(?:답|대답|설명|계산|정리|요약|번역|분석|검토|리뷰|작성|확인|비교|구현|수정|추천|검색|조사|해결|처리|진행|변환|생성)해(?:라|요)?\s*$|(?:^|\s)(?:알려|풀어|찾아|고쳐|만들어|말해|보여|구해|읽어)(?:라|요)?\s*$|^\s*(?:please\s+)?(?:answer|explain|tell|calculate|compute|solve|fix|write|summarize|translate|review|check|find|show|give|list|describe|make|create|help)\b"#)
    /// Round 3 (E10): netTaskImperative's two Hangul alternatives.
    static let netTaskImperativeKorean = RIPattern(#"(?:답|대답|설명|계산|정리|요약|번역|분석|검토|리뷰|작성|확인|비교|구현|수정|추천|검색|조사|해결|처리|진행|변환|생성)해(?:라|요)?\s*$|(?:^|\s)(?:알려|풀어|찾아|고쳐|만들어|말해|보여|구해|읽어)(?:라|요)?\s*$"#)
    /// Round 3 (E9, K5): a plain Hangul imperative (머지해, 테스트 돌려, 다시 해) is a request.
    static let netActionImperative = RIPattern(#"(?:^|\s)(?:(?:머지|커밋|푸시|빌드|배포|테스트|실행|설치|삭제|추가|업데이트|리팩터링|리팩토링|디버깅|컴파일|롤백|점검|검증|개선|최적화)(?:해|해라|해요|하세요)|[a-z][a-z\-]*(?:해|해라|해요|하세요)|(?:돌려|보내|맡겨|넘겨|올려|지워)(?:라|요)?)\s*$"#)
    static let netBareDo = RIPattern(#"^\s*(?:(?:다시|이제|그냥|빨리|얼른|일단|먼저|한번|좀|그럼|이거|그거|저거|이것|그것|이것도|이거도)\s+)*(?:해|해라|하세요|해요)\s*$"#)
    static let netEmbeddedTails: Set<String> = ["맞는지", "아닌지", "있는지", "없는지", "건지", "거인지", "것인지", "중인지"]
    static let netU6Predicates: Set<String> = ["돼", "되냐", "되니", "되나", "되나요", "될까", "될까요", "되지", "되죠", "됩니까", "돼요", "되요"]
    static let netNominalEndings: Set<String> = ["", "은", "는", "이야", "야", "이지", "지", "이니", "니", "이냐", "냐", "이에요", "예요", "에요",
                                                 "인가", "인가요", "일까", "일까요"]
    static let netReportFlags: Set<String> = ["geo", "jung", "exist", "mat", "ani", "bo", "grae", "gat", "jeok", "anh", "eval", "embedded"]
    static let netCommas = CharacterSet(charactersIn: ",，")
    static let netHangulSyllable = RIPattern("[가-힣]")
    static let netLatinStart = RIPattern("^[a-z]")
    static let netTwoLatinLetters = RIPattern("[a-z]{2}")
    /// Round 3 (E4): a Latin word of two letters or more (no part of an id, a version or a file name).
    static let netLatinWord = RIPattern(#"(?<![a-z0-9.\-])[a-z]{2,}(?![a-z0-9.\-])"#)
    /// Correction 1: a file-like token (name.ext or .env; the extension starts with a letter, so no id or version) is no
    /// list item ("claude로 build.sh, 왜 안 돌아가?"). Possessive runs keep the match linear.
    static let netFileName = RIPattern(#"(?<![a-z0-9_.\-])(?:[0-9_\-]*+[a-z][a-z0-9_\-]*+)?\.[a-z][a-z0-9]{0,7}(?![a-z0-9_\-])"#)
    static let netExistTail = RIPattern(#"^(?:있|없)\S*$"#)
    static let netCanNoun = RIPattern(#"^수(?:도|가|는)?$"#)
    static let netNegatedTail = RIPattern(#"^(?:않|안|못)\S*$"#)
    static let netRoutingDone = RIPattern(#"^(?:됐|됨|돼|되|된|했|해|한|하|함)"#)
    static let netPastCopula = RIPattern(#"(?:였|이었)[가-힣]*$"#)
    static let netCopulaEnding = RIPattern(#"(?:야|이야|예요|이에요|이지|인가|인가요|이냐|이니)$"#)
    static let netCapabilityObject = RIPattern(#"^(?:이거|그거|저거|이게|그게|저게|이것|그것)도?$"#)
    static let netCapabilityLimit = RIPattern(#"(?:까지|이상|이하|만큼|정도)$"#)
    static let netForwarding = RIPattern(#"^(?:물어|여쭤|보내|맡겨|시켜|넘겨|돌려)"#)
    static let netNominalQuestion = RIPattern(#"^(?:뭐|뭘|뭔|무엇|몇|얼마|누구|어디|언제)\S*(?:야|이야|예요|이에요|지|이지|니|냐|데|인데|인가|인가요|일까)$"#)

    /// v2's target token (`readV2`'s `targetToken`), for the no-span forms.
    static let netTargetToken = rvTargetToken
    static let netTargetPattern = RIPattern(netTargetToken)
    /// A provider name or an exact model id, never a bare family word (review fix, round 2: "Haiku, 5-7-5 형식
    /// 설명해줘" names a poem form).
    static let netNameToken: String = "(?:" + modelIDToken + "|codex|코덱스|" + claudeProviderWords + "|" + gptChatProviderWords + ")"
    /// Review fix (round 2): another AI product (round 3: also 제미니).
    static let netOtherProduct: String = #"(?:gemini|제미나이|제미니|copilot|코파일럿|cursor|커서|llama|라마|mistral|미스트랄|grok|그록|deepseek|딥시크|qwen|큐웬|perplexity|퍼플렉시티|bard|바드|ollama|올라마)(?:\s+(?:cli|code|app|model|chat|pro|flash|[0-9][0-9.]*))?"#
    static let netCompare: String = #"(?<![a-z])(?:vs\.?|versus|compare[ds]?|comparison|difference)(?![a-z])|(?<![가-힣])(?:비교|차이)|(?<![가-힣])(?:둘\s*)?중(?:에서|에)?\s*(?:뭐|뭘|어느|누가|무엇|제일|가장|최고|더)|뭐가\s*(?:더|제일|가장)?\s*(?:나아|낫|좋)"#
    /// Review fix (round 2): a routing or status question after "With X," / "On X,", or another name after it (a list).
    static let netStatusWords = RIPattern(#"(?<![a-z])(?:requests?|quotas?|limits?|usage|resets?|running|ran|available|availability|routed|routes?|routing|latency|queued?)(?![a-z])"#)
    static let netWithList = RIPattern(#"^\s*[,:]\s*(?:"# + netTargetToken + "|" + netOtherProduct + #")(?![a-z가-힣])"#)

    // MARK: Round 3 (E8): the address names and forms (stage8b/r3/scratch/address/edit.py A2-A7, with the plan's changes).

    /// Every family word, and a provider word followed by one of its own families as one name ("claude opus", "클로드
    /// 오퍼스", "codex sol", "gpt luna": that family; NetTarget(token:)).
    static let netFamilyToken: String = rvFamilyToken
    static let netTwoWordName: String = {
        let claude = familyWords.filter { !openAIFamilies.contains($0.family) }.map { "(?:" + $0.pattern + ")" }.joined(separator: "|")
        let openAI = familyWords.filter { openAIFamilies.contains($0.family) }.map { "(?:" + $0.pattern + ")" }.joined(separator: "|")
        return "(?:(?:" + claudeProviderWords + #")\s+(?:"# + claude + #")|(?:codex|코덱스|gpt|지피티)\s+(?:"# + openAI + "))"
    }()
    static let netTwoWordWhole = RIPattern("^(?:" + netTwoWordName + ")$")
    static let netFamilyWhole = RIPattern("^(?:" + netFamilyToken + ")$")
    static let netFamilyPatterns: [(family: String, whole: RIPattern, any: RIPattern, ending: RIPattern)] = familyWords.map {
        ($0.family, RIPattern("^(?:" + $0.pattern + ")$"), RIPattern($0.pattern), RIPattern("(?:" + $0.pattern + ")$"))
    }
    /// The pattern of the family word `name` is, or nil.
    static func netFamilyPattern(of name: String) -> RIPattern? { netFamilyPatterns.first { netHas(name, $0.whole) }?.any }
    /// The name of an address (the vocative, an @mention, English "with <name>" at a task clause's end): a two-word name,
    /// a provider word, an exact id, or a family word alone ("Opus, why does this fail?"), a family word used as a common
    /// noun excepted (`netAddressed`).
    static let netAddressName: String = "(?:" + netTwoWordName + "|" + netNameToken + "|" + netFamilyToken + ")"
    /// A family word the clause uses as a noun: a poem or a form, a word asked about, a codec ("Haiku, 5-7-5 형식
    /// 설명해줘", "Sonnet, 14행 형식 설명해줘"); the family word written again is one too ("Haiku, write a haiku").
    static let netFamilyMaterial = RIPattern(#"(?<![가-힣])(?:형식|운율|음절|정형시|한\s*편|뜻|의미|어원)|(?<![가-힣0-9])시(?:를|가|는|도|로|의|란)?(?![가-힣])|5-7-5|(?<![0-9])[0-9]+\s*행(?![가-힣])|(?<![a-z])(?:poems?|poetry|verses?|syllables?|stanzas?|rhymes?|meaning|codec|bitrate)(?![a-z])"#)
    /// The openers before an address, each a word of its own (English hey/hi/hello/ok/okay/yo/dear; Korean 야, 안녕, 헤이,
    /// 하이, 저기).
    static let netGreeting: String = #"(?:(?:hey|hi|hello|ok|okay|yo|dear)(?![a-z])|(?:야|안녕|헤이|하이|저기)(?![가-힣]))[\s,]*"#
    /// The vocative at the start of the text: groups 2 (a comma), 3 (a colon: before a space, the end or Hangul, or with no
    /// space between Hangul and arithmetic), 4 (" - " or an em/en dash) and 5 (야/아 then a space).
    static let netVocative = RIPattern(#"^\s*(?:"# + netGreeting + #")?("# + netAddressName + #")(?:야|아|님|씨)?(?:(\s*[,，])|(\s*[:：](?=\s|$|[가-힣])|(?<=[가-힣])[:：](?=[0-9]+\s*[+\-*/×÷=]))|(\s+-\s+(?!code(?![a-z]))|\s*[—–]\s*)|(?<=야|아)(\s))"#)
    /// An @mention of a name at the start ("@claude what is 1+1?").
    static let netMention = RIPattern(#"^\s*@("# + netAddressName + #")(?![a-z0-9_\-])"#)
    /// An address with no separator (a provider, a two-word name or an id), in a clause with no route span: the name then a
    /// space and a deictic pronoun (group 3), or the name with 님 or 씨 (group 2), whose own words end in a request
    /// (`netOwnRequest`: "클로드 이거 요약해줘", "codex 이거 고쳐", "코덱스님 빌드 고쳐주세요"), or an arithmetic question (group 4)
    /// that compares nothing and names no other provider ("클로드 1+1은?").
    static let netAddressSpace = RIPattern(#"^\s*(?:"# + netGreeting + #")?((?:"# + netTwoWordName + "|" + netNameToken + #"))(님|씨)?\s+(?:(?=(이거|이것|이걸|이건|그거|그것|그걸|그건|저거|저것|저걸|저건)(?:\s|$))|(?=([0-9]+\s*[+\-*/×÷^=])))?"#)
    /// The shared English task-verb lexicon (E8: ask, the with-end task start, the agent forms and the slots).
    static let netEnglishTaskVerb = #"(?:answer|explain|tell|say|reply|respond|check|look|review|fix|write|run|solve|handle|help|try|summari[sz]e|translate|compute|calculate|refactor|implement|test|debug|deploy|merge|build|commit|push|rebase|lint|format|rename|update|upgrade|add|remove|delete|clean|optimi[sz]e|document|generate|create|draft|convert|migrate|port|rewrite|rerun|re-run|retry|redo|finish|complete|continue|investigate|analy[sz]e|verify|validate|approve|triage|profile|audit|inspect|examine|design|plan|outline|edit|improve|simplify|refine|patch|resolve|address|make|show|find|give|list|describe|compare|polish|proofread|do|take)(?![a-z])"#
    /// An English greeting, the name, a space, then a question word, a request word or a task verb ("Hey Claude what is
    /// 1+1?"; not "Hey Claude Code is broken").
    static let netGreetingSpace = RIPattern(#"^\s*(?:hey|hi|hello|yo|dear)\s+("# + netAddressName + #")\s+(?=(?:what|what's|whats|why|how|when|where|who|which|can|could|would|will|please|pls)(?![a-z])|"# + netEnglishTaskVerb + ")")
    /// (F12) A two-word name after use, using or via, or after run/execute/route/send/switch and on/to/with/via ("use claude
    /// opus for this", "Run this on Claude Opus"); it ends as the primary reader's use span ends.
    static let netUseTwo = RIPattern(#"(?<![a-z])(?:use|using|via|(?:run|execute|route|send|switch)(?![a-z])[^,;.!?\n]{0,60}?(?<![a-z])(?:on|to|with|via))\s+(?:the\s+)?("# + netTwoWordName + #")(?:\s+(?:model|cli|app))?(?=$|\s*[,;:.!?]|\s+(?:to|for|please|with|at|and|but|now|today|here|instead|first)(?![a-z]))"#)
    static let netTwoNegated = RIPattern(#"(?<![a-z])(?:no|not|don't|dont|never|avoid|except|without|instead\s+of|stop|quit|no\s+longer)\s+$"#)
    static let netTwoConditional = RIPattern(#"\b(?:if|unless)\b|만약|\b(?:would|could)\b(?!\s+(?:you\b|like\s+you\s+to\b))"#)
    static let netTwoConditionalAfter = RIPattern(#"^\s+(?:if|unless)\b"#)
    /// (F12) Whether a two-word use form (`netUseTwo`) in `clause` is negated or conditional, as `negative()` and
    /// `conditional()` read a one-word name.
    static func netNegatedTwoWord(_ clause: String) -> Bool {
        let ns = clause as NSString
        return netUseTwo.matches(clause).contains { match in
            let prefix = ns.substring(to: match.range.location), suffix = ns.substring(from: NSMaxRange(match.range))
            return netHas(prefix, netTwoNegated) || netHas(prefix, netTwoConditional) || netHas(suffix, netTwoConditionalAfter)
        }
    }
    /// (F31, F32) The comparison phrases (round 2's `netCompare` and the common ones it missed).
    static let netComparePhrase = RIPattern(netCompare + #"|뭐가\s*(?:더\s*)?(?:달라|다르|다른|다릅)|(?<![가-힣])(?:둘\s*)?중(?:에서|에)?\s*(?:하나|어떤\s*(?:게|거|걸|것)|어느\s*(?:게|거|걸|것|쪽))|(?<![가-힣])어느\s*(?:쪽|게|거|걸|것)|(?<![가-힣])어떤\s*(?:게|거|걸|것)\s*(?:더\s*)?(?:나아|낫|좋|빨라|빠르)|장단점|(?<![a-z])(?:differences|which(?:\s+one)?(?:\s+is|'s)?\s+(?:better|best|faster|cheaper|stronger|smarter)|better\s+than|pros\s+and\s+cons)(?![a-z])"#)
    /// Words that make the items before a comparison no list of names (a determiner, a demonstrative, a possessive).
    static let netItemDeterminers: Set<String> = ["이", "그", "저", "이런", "그런", "저런", "이거", "이것", "그거", "그것", "저거", "저것",
        "이번", "여러", "모든", "다른", "우리", "내", "제", "this", "that", "these", "those", "the", "a", "an", "my", "our", "your"]
    /// Words that may stand among the items (a joiner, a count or a distributive).
    static let netItemFillers: Set<String> = ["and", "or", "vs", "vs.", "versus", "및", "또는", "그리고", "각각", "모두", "다", "전부", "둘",
        "두", "셋", "세", "개", "모델", "모델들", "both", "all", "each", "models"]
    static let netItemSeparators = RIPattern(#"[,，/&+:：]"#)
    static let netItemJoiners = RIPattern(#"(?:이랑|랑|와|과|하고|이나)$"#)
    static let netLatinOrDigit = RIPattern("[a-z0-9]")
    static let netTargetOrProduct = RIPattern("^(?:" + netTargetToken + "|" + netOtherProduct + ")$")
    static let netCompareEnding = RIPattern(#"(?:서|고|면|며|데|니까|지만|다가|려고|도록|는|은|한|된|던|할|될)$"#)
    static let netCompareTask = RIPattern(#"[:;]\s*[a-z]|(?<![a-z])(?:fix|write|review|implement|refactor|debug|test|solve|build|make|create|generate)(?![a-z])"#)
    static let netListedLead = RIPattern(#"^\s*(?:gpt|지피티|로컬|local|and|or)(?![a-z가-힣])"#)
    static let netListedProduct = RIPattern(#"^\s*"# + netOtherProduct + #"\s*[,，]"#)
    static let netListedTarget = RIPattern(#"^\s*(?:"# + netTargetToken + #")(?![a-z가-힣])"#)
    /// (E8 change 4) A CSV field after the vocative's comma ("claude-desktop,1,0.5,…").
    static let netCSVField = RIPattern(#"^[^\s,]*,"#)
    /// Whether a name before a separator addresses the request: not a list of names (`netListed`) or a comparison of the
    /// name with the next item (`netComparesName`), and, for a bare family word, not the word used as a noun.
    static func netAddressed(_ name: String, rest: String) -> Bool {
        if netListed(name, rest) || netComparesName(rest) { return false }
        if netHas(name, netFamilyWhole) {
            if netHas(rest, netFamilyMaterial) { return false }
            if let family = netFamilyPattern(of: name), netHas(rest, family) { return false }
        }
        return true
    }
    /// The vocative's list guard: the next item is gpt, 지피티, 로컬, local, and or or, another product then a comma, or
    /// another name; the vocative's own name again or, after a provider, one of its own families or models is no list.
    static func netListed(_ name: String, _ rest: String) -> Bool {
        if netHas(rest, netListedLead) || netHas(rest, netListedProduct) { return true }
        let ns = rest as NSString
        guard let match = netListedTarget.regex.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) else { return false }
        guard let first = NetTarget(token: name),
              let second = NetTarget(token: ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)) else { return true }
        if first.provider != second.provider { return true }
        return first != second && first.specificity == second.specificity
    }
    /// Whether `text` names a target of another provider than `provider` ("Codex 2+2, Claude Code 1+1").
    static func netNamesOther(_ text: String, provider: String) -> Bool {
        let ns = text as NSString
        return netTargetPattern.matches(text).contains { NetTarget(token: ns.substring(with: $0.range)).map { $0.provider != provider } ?? false }
    }
    /// (F31, F32) Whether the words after an address compare the name with the next item: before the clause's first
    /// comparison phrase stand only names (a Latin or digit word, a target, another product; joiners, counts and
    /// distributives aside), and the comparison is the clause's main predicate.
    static func netComparesName(_ rest: String) -> Bool {
        let ns = rest as NSString
        guard let compare = netComparePhrase.regex.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) else { return false }
        let before = netItemSeparators.replace(ns.substring(to: compare.range.location), " ")
        var named = 0
        for item in netWords(before) {
            let word = netItemJoiners.replace(item, "")
            if word.isEmpty || netItemFillers.contains(word) { continue }
            if netItemDeterminers.contains(word) { return false }
            guard netHas(word, netLatinOrDigit) || netHas(word, netTargetOrProduct) else { return false }
            named += 1
        }
        guard named > 0, named <= 6 else { return false }
        let after = ns.substring(from: NSMaxRange(compare.range))
        let glued = String(after.prefix { !$0.isWhitespace }), words = netWords(String(after.dropFirst(glued.count)))
        if words.count > 3 || (!words.isEmpty && netHas(glued, netCompareEnding)) { return false }
        if words.dropLast().contains(where: { netHas($0, netCompareEnding) }) { return false }
        return !netHas(after, netCompareTask)
    }

    // MARK: Round 3 (E6c, E8): the status recognizer and the status question after an address.

    static let netStatusStems = "요청|작업|태스크|질문|메시지|프롬프트|처리|실행|진행|대기열|대기|라우팅|라우트|전환|폴백|페일오버|리다이렉트|디스패치|스위치|전달|연동|배정|할당|분기|배분|이관|매핑|상태|현황|목록|내역|기록|횟수|비율|빈도|사용량|한도|쿼터|리밋|기준|규칙|조건|방식|정책|방법|법|이유|원인|까닭|설정|기본값|기본|순서|우선순위|실패|응답|속도|비용|요금|가격|토큰|정확도|차이|장점|단점|점|청구액|청구|모델|수"
    static let netStatusJ = #"중(?:$|[이인임입일])\S*"#
    static let netStatusNoun = RIPattern("^(?:" + netStatusStems + #")(?:들)?(?:[은는이가을를도만에의]|이야|야|이에요|예요|에요|이지|지|이냐|냐|이니|니|인가요?|일까요?|인데|이랑|랑|까지|부터|보다|하\S*|해\S*|했\S*|할\S*|한|함|합\S*|되\S*|돼\S*|됐\S*|된|될\S*|됨|"# + netStatusJ + ")?$")
    static let netStatusLatin = RIPattern(#"^(?:requests?|quotas?|limits?|usage|latency|queue[ds]?|routing|route[sd]?|fallback|failover|redirect(?:ed)?|dispatch(?:ed)?|switch(?:ed)?|assign(?:ed)?|pin(?:ned)?|default|running|pending|status)(?:[은는이가을를도만]|이야|야|돼\S*|됐\S*|되\S*|된|하\S*|해\S*|했\S*|"# + netStatusJ + ")?$")
    static let netStatusEvaluative = RIPattern(#"^(?:나아|나을|낫|좋아|좋을|좋지|좋겠|괜찮|어때|어떨|빨라|빠를|빠른|빠르|편해|편할|걸려|걸릴|걸리|걸렸|기다려|기다릴|느려|느릴|느리|비싸|비쌀|싸|쌀|저렴|달라|다르|다를|정확|떨어져|떨어지|생겨|생기|나가|들어|닳아|닳|줄어|늘어|끝나|끝났|남았|남아|남은|많아|적어|별로)\S*$"#)
    static let netStatusTime = RIPattern(#"^(?:지난번|저번|최근|이전|다음|하루|일주일|매일|매주|매달|주|달)(?:에|에는|엔|은|는|도)?$"#)
    static let netStatusCount = RIPattern(#"^(?:[0-9]+)?(?:번째|번|개|건|회|시간|분|초|퍼센트|프로|토큰|째|%)(?:야|이야|예요|이에요|지|이지|냐|니|는|은|가|이|도|만|씩|정도|쯤|나|이나)?$"#)
    static let netStatusAdnominal = RIPattern(#"^(?:하|했|되|됐|돌리|돌렸|보내|보냈|맡기|맡겼|시키|시켰|넘기|넘겼|바꾸|바꿨|쓰|썼|가|갔)던$"#)
    static let netStatusTail = RIPattern(#"^(?:있|없|맞|아니|아냐)\S*$|^"# + netStatusJ + "$")
    static let netStatusCompare = RIPattern(#"^(?:(?:거|것|게|걸)?보다|때(?:랑|하고|와|는|에|엔|가|도)?|아니면|또는|vs)$"#)
    static let netStatusName = RIPattern("^" + netTargetToken + #"(?:으로|로|한테|에게)(?:는|도|만)?$"#)
    static let netStatusQuestionEnding = RIPattern(#"(?:냐|니|나요|까|까요|던가|는가|죠|지요)$"#)
    static let netExistStart = RIPattern(#"^(?:있|없)"#)
    /// Whether `words[index]` is a word of a status question about OS-1 (a routing, count, time, setting or
    /// evaluative word, a verb, a name with its particle).
    static func netStatusWord(_ words: [String], _ index: Int) -> Bool {
        let word = words[index]
        if netAdverbs.contains(word) || netBareQuestionWords.contains(word) { return true }
        if netHas(word, netQuestionWord) && !word.hasPrefix("누구") && !word.hasPrefix("어디") { return true }
        if netHas(word, netStatusCount) || netHas(word, netStatusTime) { return true }
        if netHas(word, netStatusNoun),
           !(netHas(word, netCanNoun) && index + 1 < words.count && netHas(words[index + 1], netExistStart)) { return true }
        if netHas(word, netStatusLatin) || netVerbClass(word) != nil || netHas(word, netStatusAdnominal) || netHas(word, netStatusTail) ||
            netHas(word, netGeoTail) || netHas(word, netStatusEvaluative) || netHas(word, netStatusCompare) ||
            netHas(word, netStatusName) { return true }
        if let last = word.last, netHangul(last), word.hasSuffix("는") || [4, 8].contains(netFinal(last)),
           index + 1 < words.count, netHas(words[index + 1], netGeoTail),
           words[(index + 2)...].contains(where: { netHas($0, netStatusEvaluative) }) { return true }
        return false
    }
    static func netStatusOnly(_ words: [String]) -> Bool { !words.isEmpty && words.indices.allSatisfy { netStatusWord(words, $0) } }
    static let netStatusExcl = RIPattern(#"^\s*[,:：-]?\s*(?:(?:can|could|would|will)\s+you|please)\b|(?<![a-z])(?:why|how\s+come)(?![a-z])|(?<![a-z])(?:this|that|these|those)(?!\s+(?:week|month|year|morning|afternoon|evening|hour|session|time)\b)(?![a-z])"#)
    static let netStatusMod = RIPattern(#"(?<![a-z])(?:requests?|routing|routes?|queue[ds]?|limits?|usage|latency|availability|available|running)\s+(?!(?:count|counts|left|remaining|today|tonight|now|so|this|per|in|on|at|for|to|from|is|are|was|were|has|have|had|did|do|does|ran|run|running|reset|resets|limits?|quota|usage|history|status|yet|still|again|requests?|right|been|be|being|went|go|gone|and|or|but|by|with|since|ago|yesterday|daily|weekly|monthly|pending|queued|waiting|failed|stuck)\b)[a-z]"#)
    static let netStatusWhich = RIPattern(#"(?<![a-z])which\s+(?:model|provider|one|version)s?\s+(?:(?:should|do|can|would|will)\s+(?:i|we)\s+(?:use|pick|choose)|(?:are|is|do|does|did)\s+(?:you|we|it)\s+(?:use|using|run|running|on))(?![a-z])"#)
    static let netStatusAvail = RIPattern(#"^\s*[,:：-]?\s*(?:(?:is|are)\s+(?:it|you|codex|claude)\s+)?(?:still\s+)?(?:down|up|available|unavailable|rate[\s-]?limited|throttled|overloaded|offline|online|busy|working)(?:\s+(?:again|today|now|right\s+now))?\s*$"#)
    /// (status C1) Whether the words after an address are a status question about OS-1 ("Codex, how many requests ran
    /// today?", "코덱스: 오늘 요청 수는?"): it asks, asks no task (can you, please, why, this) and is about requests,
    /// usage, availability or which model.
    static func netStatusQuestion(_ rest: String, asked: Bool) -> Bool {
        guard asked, !netHas(rest, netStatusExcl), !netHas(rest, netStatusMod) else { return false }
        return netHas(rest, netStatusWords) || netHas(rest, netStatusWhich) || netHas(rest, netStatusAvail) ||
            (netHas(rest, netHangulSyllable) && netStatusOnly(netWords(rest)))
    }
    /// (E6d) The next clause reports this one as typed ("… 이라고 보냈는데").
    static let netReportedSpeech = RIPattern(#"^\s*(?:이)?라고\s+\S*(?:보냈|했|물었|썼|쳤|입력했|말했)"#)
    static let netReportSetting = RIPattern(rvEffortValueV2 + "|reasoning|effort|리즈닝|추론|model|모델")
    static let netReportKoreanDone: Set<String> = ["완료", "통과", "실패", "성공", "종료", "오류", "에러"]
    static let netReportEnglishDone: Set<String> = ["done", "gave", "went", "ran", "couldn't", "didn't", "wasn't", "weren't"]
    static let netReportEd = RIPattern(#"^[a-z]{2,}ed$"#)
    /// (E8 change 5) Whether the words after a colon or a dash are a report ("Claude: 작업 완료했습니다.", "Codex: All tests
    /// passed."): no question, request, task verb or setting, and a past or done word.
    static func netReportLabel(_ content: String, asked: Bool) -> Bool {
        guard !asked, !netHas(content, inquiryAsksByWord), !netRequests(content, asked: false), !netHas(content, netTaskVerbStart),
              !netHas(content, netReportSetting) else { return false }
        let words = netWords(content)
        if let last = words.last, netPast(last) || netReportKoreanDone.contains(last) { return true }
        return words.contains { netHas($0, netReportEd) || netReportEnglishDone.contains($0) }
    }

    // MARK: Round 3 (E8): the other no-span forms.

    static let netAsk = RIPattern(#"^\s*(?:(?:hey|hi|ok|okay|please)\b[\s,]*)?(?:(?:can|could|would)\s+you\s+)?(?:(?:let'?s|let\s+us)\s+)?(?:ask|have|let|tell|get|make)\s+(?:the\s+)?("# + netTwoWordName + "|" + netTargetToken + #")(?:\s+(?:cli|app|model))?(?=\s*[,:]|\s+(?:to|why|what|how|whether|if|about)\b|\s+("# + netEnglishTaskVerb + "))")
    static let netAskSettings = RIPattern(#"(?<![a-z])(?:itself|themselves|automatically|by\s+default|without\s+(?:asking|permission|prompting|confirmation)|on\s+(?:startup|login|boot)|in\s+the\s+background|every\s+time|permissions?|settings?|config(?:uration)?)(?![a-z])"#)
    static let netWith = RIPattern(#"^\s*(?:(?:hey|hi|ok|okay|please)\b[\s,]*)?(?:with|on)\s+(?:the\s+)?("# + netTwoWordName + "|" + netTargetToken + #")(?:\s+(?:cli|app|model))?(?=\s*[,:])"#)
    /// A particle glued to a digit, a Latin letter, ":" or a Hangul request verb ("클로드로1+1", "클로드로답해줘"); round 3
    /// (K3b): a glued noun of a past report is none ("클로드로답했어?").
    static let netGlued = RIPattern("(" + netTargetToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?\s*(?:으로|로|한테|에게)(?=[0-9a-z:：+\-*/=(<\[]|풀어|알려|고쳐|찾아|만들어|말해|보여|구해|읽어|(?:답변|답|대답|계산|정리|요약|번역|분석|검토|리뷰|작성|확인)(?!했|한|된|됐))"#)
    static let netUseQualifier = #"(?:\s*[0-9]+(?:\.[0-9]+)*)?(?:\s*(?:cli|app|앱|모델|model|버전))?"#
    /// (K4) The Korean use forms: a request to use a name ("코덱스를 써줘", "클로드 시켜줘", "클로드 쓰자", "opus 모델 사용해줘"), a
    /// name as the means of the clause's own request ("클로드 써서 요약해줘"), and a bare imperative ("코덱스 써").
    static let netUseAsk = RIPattern("(" + netTargetToken + ")" + netUseQualifier + #"\s*(?:을|를)?\s*(?:(?:써|사용해|이용해|활용해|시켜|맡겨|돌려)\s*(?:줘|주세요|주실래|줄래|주라|봐|볼래|보자)(?:요)?|(?:쓰|사용하|이용하|활용하)자|부탁(?:해|할게|합니다|드려요|드립니다|해요)?)(?![가-힣])"#)
    static let netUse = RIPattern("(" + netTargetToken + ")" + netUseQualifier + #"\s*(?:을|를)?\s*(?:써서|이용해서|활용해서|시켜서|사용해서|사용하여|이용하여|활용하여|통해서|통하여|통해(?![가-힣])|(?:사용해|이용해|활용해)(?=\s))(?!\s*\S*(?:한|된|든|친|짠|쓴|푼|던|는)(?:\s|$))"#)
    static let netUseBareVerb = RIPattern("(" + netTargetToken + ")" + netUseQualifier + #"\s*(?:을|를)?\s*(?:써|시켜|사용해|이용해|활용해|맡겨|돌려|실행해)(?:라|요)?(?=\s*$|\s*[,，])"#)
    static let netFirstPerson = RIPattern(#"^(?:나|난|내가|저|전|제가|우리|우린|요즘|요새|평소|주로|보통|자주|맨날|항상|늘|매번|원래)(?:은|는|에|에는|엔)?$"#)
    /// (K3) The Korean variant forms: a delimiter (로만, 로도, 로는, 한테만), a place (에서, 에 + a hand-over verb, 쪽으로) and a
    /// qualifier (CLI로, 앱으로, 버전으로).
    static let netVariantDelimiter = RIPattern("(" + netTargetToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?(?:\s*(?:모델|model))?\s*(?:으로|로|한테|에게)(?:만|도|는)(?![가-힣])"#)
    static let netVariantPlace = RIPattern("(" + netNameToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?(?:\s*(?:cli|app|앱|버전|모델|model))?\s*(?:에서(?:만|도|는)?|에(?=\s+(?:맡겨|맡기|물어|여쭤|보내|넘겨|시켜|부탁))|\s*쪽(?:으로|에서))(?![가-힣])"#)
    static let netVariantQualifier = RIPattern("(" + netNameToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?\s*(?:cli|app|앱|버전)\s*(?:으로|로|한테|에게)(?:만|도|는)?(?![가-힣])"#)
    static let netVariantSource = RIPattern(#"^(?:가져|받아|불러|꺼내|복사|내보내|다운|옮겨|뽑아|따와|긁어|export|import)"#)
    /// (K1) A name as the subject of the clause's own request ("클로드가 1+1 계산해줘"); the particle is glued to the name.
    static let netSubject = RIPattern(#"(?:^|(?<=\s))("# + netTargetToken + #")(?:이|가)(?=\s)"#)
    /// English "with <name>" ending a task clause ("Fix the failing test with Codex.", "Answer with Claude: what is 1+1?").
    static let netWithEnd = RIPattern(#"\bwith\s+(?:the\s+)?("# + netAddressName + #")(?:\s+(?:cli|app|model))?(?=\s*(?:[.!?:;,]|$)|\s+(?:please|pls|plz|now|today|instead|again|first|thanks|thank\s+you)(?![a-z]))"#)
    /// An English task clause's start (round 3: the shared lexicon; not a do-question, help or compare).
    static let netTaskVerbStart = RIPattern(#"^\s*(?:please\s+)?(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?|let'?s\s+|i\s+(?:want|need)\s+you\s+to\s+|i'?d\s+like\s+you\s+to\s+)?(?!do\s+(?:i|you|we|they|he|she)(?![a-z])|help(?![a-z])|compare(?![a-z]))"# + netEnglishTaskVerb)
    static let netWithKoreanRequest = RIPattern(#"(?:줘|주세요|해|해라|해요)\s*$"#)
    static let netWithSub = RIPattern(#"(?<![a-z'])(?:what(?:'s)?|whats|how|if|whether|why|where|when|which|who|whom|whose)(?![a-z])|[a-z]\s+that(?![a-z])"#)
    static let netWithComp = RIPattern(#"(?<![a-z])(?:integrat[a-z]*|interop[a-z]*|compatib[a-z]*|compar[a-z]*|differen[a-z]*|work(?:s|ing|ed)?|talk(?:s|ing|ed)?|chat(?:s|ted|ting)?|conversations?|sessions?|threads?|exchanges?|discussions?|dialog(?:ue)?s?|interactions?|experiences?|wrong|new|happened|changed|available|availability|log\s*in|login|sign[\s\-]?in|signin|set\s*up|setup|connect(?:s|ed|ion|ions|ivity)?|familiar|deal(?:s|ing|t)?|along|together|sync(?:s|ed|ing)?|consistent|parity)\s*$"#)
    static let netWithTrouble = RIPattern(#"(?<![a-z])(?:issues?|problems?|troubles?)\s*$"#)
    static let netWithDeictic = RIPattern(#"^\s*(?:this|that|these|those)(?![a-z])"#)
    /// (en C2) Whether a with-end match ends a task clause the owner asks for: a Korean request before "with", or an English
    /// task start whose own words are no subordinate clause, no complement of with (integration, compatible, works, …)
    /// and no trouble noun (the issue; "this issue" excepted); a family word used as a noun is none.
    static func netWithEndKeeps(_ ns: NSString, _ match: NSTextCheckingResult, taskArgument: (NSRange) -> Bool) -> Bool {
        guard !taskArgument(match.range) else { return false }
        let before = ns.substring(to: match.range.location), beforeNS = before as NSString
        if !netHas(before, netWithKoreanRequest) {
            guard let verb = netTaskVerbStart.regex.firstMatch(in: before, range: NSRange(location: 0, length: beforeNS.length)) else { return false }
            let phrase = beforeNS.substring(from: NSMaxRange(verb.range))
            if netHas(phrase, netWithSub) || netHas(phrase, netWithComp) ||
                (netHas(phrase, netWithTrouble) && !netHas(phrase, netWithDeictic)) { return false }
        }
        let name = ns.substring(with: match.range(at: 1))
        guard netHas(name, netFamilyWhole) else { return true }
        let others = ns.replacingCharacters(in: match.range(at: 1), with: " ")
        return !netHas(ns as String, netFamilyMaterial) && !(netFamilyPattern(of: name).map { netHas(others, $0) } ?? false)
    }
    // (en C4) The English slots, anchored: select (switch to, give to, try, run X on, use X 해줘), the agent forms (X please,
    // X should, X <verb> this, can X <verb> this, I want X to) and the instrument forms (<verb> this on X, in X:).
    static let netSlotPre = #"^\s*(?:(?:hey|hi|ok|okay|please|pls|so|now|then|just)\b[\s,]*)*(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?|let'?s\s+|let\s+us\s+)?"#
    static let netSlotEnd = #"(?:\s+(?:cli|app|model))?(?=\s*(?:[.!?,;:]|$)|\s+(?:for|now|please|pls|instead|then|and|again|today|from)(?![a-z]))"#
    static let netSlotSwitch = RIPattern(netSlotPre + #"switch(?:\s+(?:it|this|that|these|them|everything|this\s+one))?(?:\s+(?:over|back))?\s+to\s+(?:the\s+)?("# + netTargetToken + ")" + netSlotEnd)
    static let netSlotHandTo = RIPattern(netSlotPre + #"(?:move|give|pass|hand|put|assign|forward)(?:\s+(?:it|this|that|these|them|everything|this\s+one|this\s+task|this\s+request))?(?:\s+(?:over|back|off))?\s+(?:to|on|onto)\s+(?:the\s+)?("# + netNameToken + ")" + netSlotEnd)
    static let netSlotChoose = RIPattern(netSlotPre + #"(?:go\s+with|try|pick|choose|select|prefer|stick\s+with)\s+(?:the\s+)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?(?=\s*(?:[.!?,;:]|$)|\s+(?:for|on)\s+(?:this|it|that|these|now)(?![a-z])|\s+(?:now|please|pls|instead|again|today)(?![a-z]))"#)
    static let netSlotRunOn = RIPattern(netSlotPre + #"(?:run|start|launch|fire\s+up|spin\s+up)\s+(?:the\s+)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?(?:\s+(?:on|for|against)\s+(?:this|it|that|these|them)(?![a-z])|(?=\s+and\s+"# + netEnglishTaskVerb + "))")
    static let netSlotUseKorean = RIPattern(#"(?:(?<![a-z])(?:use|using|via)\s+(?:the\s+)?|(?<![a-z])(?:run|execute)(?:\s+(?:it|this|that|these|them))?\s+(?:on|with)\s+(?:the\s+)?)("# + netTargetToken + #")(?:\s+(?:cli|app|model))?(?=\s*(?:해|돌려|실행|부탁|써|하자|가자|ㄱㄱ))"#)
    static let netSlotPlease = RIPattern(#"^\s*(?:(?:hey|hi|ok|okay)\b[\s,]*)?(?:(?:on|with|in|via)\s+(?:the\s+)?)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?(?:\s+only,?)?\s+(?:please|pls|plz)(?![a-z])"#)
    static let netSlotModal = RIPattern(#"^\s*("# + netNameToken + #")(?:\s+(?:cli|app|model))?\s+(?:should|must|needs?\s+to|has\s+to|is\s+going\s+to|gonna|to)\s+(?:please\s+)?"# + netEnglishTaskVerb)
    static let netSlotVerb = RIPattern(#"^\s*("# + netNameToken + #")(?:\s+(?:cli|app|model))?\s+"# + netEnglishTaskVerb + #"(?!\s*:)(?=\s+(?:this|it|that|these|those|them|the|my|our|your|a|an|all|everything|again|now|me|us)(?![a-z])|\s*(?:[.!?]|$))"#)
    static let netSlotCan = RIPattern(#"^\s*(?:can|could|would)\s+("# + netNameToken + #")(?:\s+(?:cli|app|model))?\s+(?:please\s+)?"# + netEnglishTaskVerb + #"\s+(?:this|it|that|these|those|them|the|my|our)(?![a-z])"#)
    static let netSlotWant = RIPattern(#"^\s*((?:i\s+want|i'?d\s+like|i\s+would\s+like|i\s+need|we\s+want|we\s+need)\s+(?:the\s+)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?(?:\s+to(?=\s+"# + netEnglishTaskVerb + #"))?)(?:\s+"# + netEnglishTaskVerb + #"|\s+(?:for|on)\s+(?:this|it|that)(?![a-z])|(?=\s*(?:[.!?]|$)))"#)
    static let netSlotOnEnd = RIPattern(#"^\s*(?:please\s+)?(?:(?:can|could|would)\s+you\s+(?:please\s+)?)?(?:let'?s\s+)?(?!do\s+(?:i|you|we|they|he|she)(?![a-z]))"# + netEnglishTaskVerb + #"(?:\s+(?:this|it|that|these|them|those)(?:\s+one)?)?\s+((?:on|in|through)\s+(?:the\s+)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?)(?=\s*(?:[.!?:;,]|$)|\s+(?:please|pls|plz|now|today|instead|again|first)(?![a-z]))"#)
    static let netSlotInWith = RIPattern(#"^\s*(?:(?:hey|hi|ok|okay|please)\b[\s,]*)?((?:in|through)\s+(?:the\s+)?("# + netNameToken + #")(?:\s+(?:cli|app|model))?)\s*[,:]\s*(?:please\s+)?"# + netEnglishTaskVerb)
    /// (E7e) A name right before a kept effort phrase or ceiling.
    static let netEffortName = RIPattern(#"(?:^|(?<=[\s,(]))("# + netTargetToken + #")(?:\s*[0-9]+(?:\.[0-9]+)*)?(?:\s+(?:cli|app|model|모델))?\s+$"#)

    /// Round 3 (E8): the no-span rules in their order (the address forms on the text's first clause only).
    enum NetRule: CaseIterable {
        case vocative, mention, addressSpace, greetingSpace, useTwo, ask, with, glued, useAsk, use, useBare, variantDelimiter,
             variantPlace, variantQualifier, subject, withEnd, switchTo, handTo, choose, runOn, useKorean, please, modal,
             agentVerb, can, want, onEnd, inWith
        var address: Bool {
            switch self { case .vocative, .mention, .addressSpace, .greetingSpace: return true; default: return false }
        }
        /// A rule that needs an English word of two letters or more besides the name (use, with, switch, please, a verb).
        var english: Bool {
            switch self {
            case .greetingSpace, .useTwo, .ask, .with, .withEnd, .switchTo, .handTo, .choose, .runOn, .useKorean, .please, .modal,
                 .agentVerb, .can, .want, .onEnd, .inWith: return true
            default: return false
            }
        }
        var form: NetForm {
            switch self {
            case .vocative: return .vocative
            case .mention: return .mention
            case .addressSpace: return .addressSpace
            case .greetingSpace: return .greetingSpace
            case .useTwo: return .useTwo
            case .ask: return .ask
            case .with: return .with
            case .glued: return .glued
            case .useAsk, .use, .useBare: return .use
            case .variantDelimiter, .variantPlace, .variantQualifier: return .variant
            case .subject: return .subject
            case .withEnd: return .withEnd
            case .switchTo, .handTo, .choose, .runOn, .useKorean: return .select
            case .please: return .agentAddress
            case .modal, .agentVerb, .can, .want: return .agent
            case .onEnd, .inWith: return .instrument
            }
        }
        var pattern: RIPattern {
            switch self {
            case .vocative: return RoutingIntent.netVocative
            case .mention: return RoutingIntent.netMention
            case .addressSpace: return RoutingIntent.netAddressSpace
            case .greetingSpace: return RoutingIntent.netGreetingSpace
            case .useTwo: return RoutingIntent.netUseTwo
            case .ask: return RoutingIntent.netAsk
            case .with: return RoutingIntent.netWith
            case .glued: return RoutingIntent.netGlued
            case .useAsk: return RoutingIntent.netUseAsk
            case .use: return RoutingIntent.netUse
            case .useBare: return RoutingIntent.netUseBareVerb
            case .variantDelimiter: return RoutingIntent.netVariantDelimiter
            case .variantPlace: return RoutingIntent.netVariantPlace
            case .variantQualifier: return RoutingIntent.netVariantQualifier
            case .subject: return RoutingIntent.netSubject
            case .withEnd: return RoutingIntent.netWithEnd
            case .switchTo: return RoutingIntent.netSlotSwitch
            case .handTo: return RoutingIntent.netSlotHandTo
            case .choose: return RoutingIntent.netSlotChoose
            case .runOn: return RoutingIntent.netSlotRunOn
            case .useKorean: return RoutingIntent.netSlotUseKorean
            case .please: return RoutingIntent.netSlotPlease
            case .modal: return RoutingIntent.netSlotModal
            case .agentVerb: return RoutingIntent.netSlotVerb
            case .can: return RoutingIntent.netSlotCan
            case .want: return RoutingIntent.netSlotWant
            case .onEnd: return RoutingIntent.netSlotOnEnd
            case .inWith: return RoutingIntent.netSlotInWith
            }
        }
        /// The capture group of the owner's word (0: the whole match; nil: no word, the select forms) and of the name.
        var groups: (word: Int?, name: Int) {
            switch self {
            case .switchTo, .handTo, .choose, .runOn, .useKorean: return (nil, 1)
            case .please, .modal, .agentVerb, .can: return (1, 1)
            case .want, .onEnd, .inWith: return (1, 2)
            default: return (0, 1)
            }
        }
    }
    /// Round 3 (E3, E8): every match of the no-span rules in one clause, before any keep rule runs (the flood budget counts
    /// them). A clause with no target token has none.
    static func netNoSpanMatches(_ clause: String, first: Bool) -> [(rule: NetRule, matches: [NSTextCheckingResult])] {
        guard netTargetPattern.test(clause) else { return [] }
        let range = NSRange(location: 0, length: (clause as NSString).length)
        // Only a rule that can match runs (the counts are the same): the English rules need an English word that is no name.
        let english = netHas(netTargetPattern.replace(clause, " "), netTwoLatinLetters)
        return NetRule.allCases.filter { (first || !$0.address) && (english || !$0.english) }
            .map { ($0, $0.pattern.regex.matches(in: clause, range: range)) }
    }
    /// Round 3 (E8): the names held in a no-span form of one clause: a match whose name lies in no route candidate and that
    /// its form's rule keeps; a use, variant, two-word or select match that overlaps an earlier item is listed once.
    static func netNoSpanKeep(_ found: [(rule: NetRule, matches: [NSTextCheckingResult])], clause: String, index: Int, asked: Bool,
                              next: (text: String, asked: Bool)?, candidates: [NSRange],
                              taskArgument: (NSRange) -> Bool) -> [NetItem] {
        let ns = clause as NSString
        // The owner's word, without the comma, colon or dash that ends a vocative ("claude", "hey claude").
        let trim = CharacterSet(charactersIn: ",，:：-—–").union(.whitespacesAndNewlines)
        var items: [NetItem] = []
        func has(_ match: NSTextCheckingResult, _ group: Int) -> Bool { match.range(at: group).location != NSNotFound }
        for (rule, matches) in found {
            for match in matches {
                let nameRange = match.range(at: rule.groups.name)
                guard nameRange.location != NSNotFound,
                      !candidates.contains(where: { NSIntersectionRange($0, nameRange).length > 0 }) else { continue }
                let form = rule.form
                if [.use, .variant, .useTwo, .select].contains(form),
                   items.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }) { continue }
                let name = ns.substring(with: nameRange), rest = ns.substring(from: NSMaxRange(match.range))
                guard let target = NetTarget(token: name) else { continue }
                var report = false
                // A status question after an address drops it, unless its words name another provider's target (R3: then
                // the address keeps its hold, and a route of that target does not run silently).
                func status(_ words: String) -> Bool { netStatusQuestion(words, asked: asked) && !netNamesOther(words, provider: target.provider) }
                let keep: Bool
                switch rule {
                case .vocative:
                    if status(rest) || (has(match, 2) && netHas(rest, netCSVField)) { keep = false; break }
                    keep = has(match, 5) || netAddressed(name, rest: rest)
                    if keep && (has(match, 3) || has(match, 4)) {
                        let blank = rest.trimmingCharacters(in: .whitespaces).isEmpty
                        if let content = blank ? next?.text : rest {
                            report = netReportLabel(content, asked: blank ? (next?.asked ?? false) : asked)
                        }
                    }
                case .mention: keep = !status(rest)
                case .addressSpace:
                    if !candidates.isEmpty || status(rest) { keep = false }
                    else if has(match, 4) { keep = !netComparesName(rest) && !netNamesOther(rest, provider: target.provider) }
                    else { keep = (has(match, 2) || has(match, 3)) && netOwnRequest(rest, asked: asked, .subject) }
                case .greetingSpace: keep = !status(rest) && netAddressed(name, rest: rest)
                case .ask: keep = !(has(match, 2) && netHas(rest, netAskSettings))
                case .with: keep = !status(rest) && !netHas(rest, netWithList)
                case .use: keep = !taskArgument(match.range) && netOwnRequest(rest, asked: asked, .use)
                case .useBare:
                    keep = !asked && !taskArgument(match.range) &&
                        !netWords(ns.substring(to: match.range.location)).contains { netHas($0, netFirstPerson) }
                case .variantDelimiter, .variantPlace, .variantQualifier:
                    let segment = netOwnSegment(rest), own = netWords(segment)
                    keep = !taskArgument(match.range) && netOwnRequest(rest, asked: asked, .variant) &&
                        !(own.last.map { netHas($0, netVariantSource) } ?? false) && !netHas(segment, netTargetPattern)
                case .subject: keep = !taskArgument(match.range) && netOwnRequest(rest, asked: asked, .subject)
                case .withEnd: keep = netWithEndKeeps(ns, match, taskArgument: taskArgument)
                default: keep = !taskArgument(match.range)
                }
                guard keep else { continue }
                let word = rule.groups.word.map { ns.substring(with: match.range(at: $0)).trimmingCharacters(in: trim) } ?? ""
                items.append(NetItem(target: target, word: word, form: form, clause: index, range: match.range, reportLabel: report))
            }
        }
        return items
    }

    // MARK: Round 3 (K2): the request of a name's own words.

    enum NetOwnForm { case subject, use, variant }
    static let netOwnNE: Set<String> = Set(("화면 장면 측면 표면 정면 전면 이면 단면 평면 보고 참고 광고 경고 원고 재고 창고 최고 신고 공고 사고 " +
        "기한 제한 권한 무한 최대한 최소한 가운데").split(separator: " ").map(String.init))
    static let netOwnNotThis = RIPattern(#"^(?:말고|빼고|대신|아니라|아니고|말구|제외하고)"#)
    static let netOwnOther = RIPattern(#"(?:다른|딴)\s*(?:걸로|거로|것으로|모델로|데로|데서)"#)
    static let netOwnConnective = RIPattern(#"(?:면|데|니까|지만|며|다가|든지|거나|던|된|든|친|짠|쓴|푼|말고|빼고|말구)$"#)
    static let netOwnAuxiliary = RIPattern(#"^(?:줘|주세요|주실|줄래|주라|줄|주면|드려|드릴|봐|보세요|볼래|보자|버려|놔|둬)"#)
    static let netOwnNot = RIPattern(#"^(?:아니|아냐)"#)
    static let netOwnComplaint = RIPattern(#"^(?:느려|바빠|틀려|멈춰|늦어)(?:요)?$"#)
    static let netOwnExist = RIPattern(#"^(?:없|있)(?:어|음|다|네|어요|습니다|잖아)$"#)
    static let netOwnHead = RIPattern(#"^(?:거|것|걸|게|건|대로|만큼|채|듯|법|방법|줄|수)(?:을|를|이|가|은|는|도|만|야|이야|예요|이에요|처럼|대로|만큼)?$"#)
    static let netHabit: Set<String> = ["자꾸", "계속", "계속해서", "맨날", "매번", "항상", "늘", "또", "자주"]
    /// The first part of `rest` (commas joined as `netJoined` does), cut before its first colon.
    static func netOwnSegment(_ rest: String) -> String {
        var segment = netJoined(rest.components(separatedBy: netCommas)).first ?? ""
        if let colon = segment.firstIndex(where: { $0 == ":" || $0 == "：" }) { segment = String(segment[..<colon]) }
        return segment
    }
    /// The vowel index of a Hangul syllable, or nil.
    static func netVowel(_ character: Character) -> UInt32? {
        guard netHangul(character) else { return nil }
        return (character.unicodeScalars.first!.value - 0xAC00) / 28 % 21
    }
    /// Whether word `index` of a name's own words ends a clause of its own before the request.
    static func netOwnEnd(_ words: [String], _ index: Int, _ form: NetOwnForm) -> Bool {
        let word = words[index], characters = Array(word)
        if netOwnNE.contains(word) { return false }
        if netPast(word) { return true }
        if form != .use && netEmbedded(netStem(word)) { return true }
        if netHas(word, netOwnConnective) { return true }
        if form == .subject {
            if word.hasSuffix("고") { return true }
            if word.hasSuffix("서"), characters.count >= 2 {
                let before = characters[characters.count - 2]
                if netFinal(before) == 0, !["에", "께", "게", "테"].contains(before),
                   let vowel = netVowel(before), [0, 1, 4, 5, 6, 9, 10, 14, 15].contains(vowel) { return true }
            }
        }
        if characters.count >= 2 && (word.hasSuffix("한") || (word.hasSuffix("는") && netVerbClass(word) != nil)) { return true }
        if word == "안" || word == "못" { return true }
        if characters.count > 1, word.hasPrefix("안") || word.hasPrefix("못"), netVerbClass(String(word.dropFirst())) != nil { return true }
        if netHas(word, netOwnNot) { return true }
        let plain = ["해", "돼", "해요", "돼요"]
        if plain.contains(word) || (characters.count >= 3 && plain.contains(where: { word.hasSuffix($0) })),
           !(index + 1 < words.count && netHas(words[index + 1], netOwnAuxiliary)) { return true }
        if word == "내" && index == words.count - 2 { return true }
        if netHas(word, netOwnComplaint) { return true }
        if word.hasSuffix("이야") { return true }
        if word.hasSuffix("야"), characters.count >= 2, netFinal(characters[characters.count - 2]) == 0 { return true }
        if netHas(word, netOwnExist) { return true }
        if let last = characters.last, netHangul(last), [4, 8].contains(netFinal(last)), !netAdnominalModifiers.contains(word),
           !netAdverbs.contains(word), index + 1 < words.count, netHas(words[index + 1], netOwnHead) { return true }
        if netVerbClass(word) != nil, netFinal(characters.last) == 4 { return true }
        for suffix in ["대로", "것처럼", "거처럼", "만큼"] where word.hasSuffix(suffix) && characters.count > suffix.count {
            if [4, 8].contains(netFinal(characters[characters.count - suffix.count - 1])) { return true }
        }
        return false
    }
    /// (K2) Whether a name's own words (`rest`, its comma segment cut at a colon) end in a request of the name's: no
    /// provenance, exclusion or "another one", no clause end before the last word, and the last word a request (a
    /// volitional for the use and variant forms, a plain imperative when the clause does not ask, a task question when
    /// it asks: for a variant, a request word anywhere, or a task question that is no status question).
    static func netOwnRequest(_ rest: String, asked: Bool, _ form: NetOwnForm) -> Bool {
        let segment = netOwnSegment(rest), words = netWords(segment)
        guard let last = words.last else { return false }
        if netProvenance(words), let first = words.first(where: { !netAdverbs.contains($0) }), !netOwnNE.contains(first) { return false }
        if netHas(words[0], netOwnNotThis) || netHas(segment, netOwnOther) { return false }
        if words.count >= 2 && ["안", "못"].contains(words[words.count - 2]) { return false }
        if words.indices.dropLast().contains(where: { netOwnEnd(words, $0, form) }) { return false }
        if netHas(last, inquiryRequestWords) { return true }
        if form != .subject && volitionalEnding(last) { return true }
        if !asked && netHas(" " + last, netTaskImperative) { return true }
        if !asked && !words.contains(where: { netHabit.contains($0) }) &&
            (netHas(last, netActionImperative) || netHas(words.joined(separator: " "), netBareDo)) { return true }
        guard form != .subject && asked else { return false }
        if form == .variant {
            if netHas(segment, inquiryRequestWords) || volitionalEnding(segment) { return true }
            return netTaskQuestion(segment) && !netStatusOnly(words) && !words.contains(where: { netHas($0, netQuestionWord) })
        }
        return netTaskQuestion(segment)
    }

    // MARK: Round 3 (E7c): a provenance or a report after a target.

    static let netCreationAdnominal = RIPattern(#"^(?:만든|만들어진|짠|쓴|쓰는|고친|뽑은|받은|나온|해본|해준|돌려본|(?:작성|생성|번역|정리|요약|분석|구현|수정|개발|리뷰|검토|테스트|빌드|배포|설계|작업|학습|변환|추출|계산|편집|교정|코딩|커밋|확인|비교|조사|검색|추천|평가|제작|기획|디버깅|리팩터링)(?:한|하는|할|했던|해본|해준)|(?:작성|생성|번역|요약|구현|개발|설계|변환|추출|편집|제작|기획)(?:된|되는|될))$"#)
    static let netNotThisPlain: Set<String> = ["한", "할", "하는", "했던", "된", "될", "되는", "됐던"]
    static let netNotThisRequestWord = RIPattern(#"^(?:해|해라|돌려|써|시켜|맡겨|보내|바꿔|넘겨|(?!(?:이상|불편|답답|애매|부족|복잡|불안|위험|비슷|심각|곤란|지루|어색|피곤)해$)[가-힣]+해)$"#)
    static let netNotThisQuote = RIPattern(#"(?:라고|다고|냐고|자고)$"#)
    /// Correction 1: a time, sequence or occasion noun after an adnominal makes the target a step of this request
    /// ("코덱스로 테스트한 다음 클로드로 리뷰해줘", "클로드로 정리하는 김에 코덱스 로그도 봐줘"), not a provenance.
    static let netSequenceNoun = RIPattern(#"^(?:(?:다음|이후|직후|후|뒤|동안)(?:에|엔|에는|으로|부터)?|김에)$"#)
    /// Correction 1: a condition noun keeps a present or future adnominal a condition ("codex로 돌릴 때만 실패하는 테스트").
    static let netConditionNoun = RIPattern(#"^(?:때|경우|적)(?:에|엔|에는|에도|만|는|도|랑|이랑|은|이|가|마다|부터)?$"#)
    /// (E7c) Whether a target's own words (the first comma part of `after`, at most 64 characters and 6 words, up to the
    /// next target) make it the means of a provenance ("코덱스로 만든 코드", "astra로 돌린 결과") or of a past report with no
    /// request ("코덱스로 해봤는데 안 돼"), not this request's.
    /// Correction 1 (notThisRequest only; the E7e caller keeps the defaults): `stepAware`, an adnominal before a sequence
    /// noun is no provenance; `currentAdnominalIsRequest` (a target without the model word, in a text naming two targets),
    /// a present or future adnominal ("요약할", "리뷰하는") names this request's object unless a condition noun follows.
    static func netNotThisRequest(_ after: String, stepAware: Bool = false, currentAdnominalIsRequest: Bool = false) -> Bool {
        var part = netJoined(after.components(separatedBy: netCommas)).first ?? ""
        if part.count > 64 { part = String(part.prefix(64)) }
        var own: [String] = []
        for word in netWords(part) {
            if own.count == 6 || netHas(word, netTargetPattern) { break }
            own.append(word)
        }
        if let index = own.firstIndex(where: { !netAdverbs.contains($0) }), let last = own[index].last, netHangul(last) {
            let first = own[index], next = index + 1 < own.count ? own[index + 1] : ""
            let step = stepAware && netHas(next, netSequenceNoun)
            let request = currentAdnominalIsRequest && (last == "는" || netFinal(last) == 8) && !netHas(next, netConditionNoun)
            if !step && !request {
                if netHas(first, netCreationAdnominal) { return true }
                if netVerbClass(first) != nil, [4, 8].contains(netFinal(last)), !["면", "만", "든"].contains(last),
                   !netNotThisPlain.contains(first) { return true }
            }
        }
        let report = own.contains { word in
            guard let last = word.last, netHangul(last) else { return false }
            return (netPast(word) && last != "면") || word.hasSuffix("더니")
        }
        guard report else { return false }
        return !own.contains {
            netHas($0, inquiryRequestWords) || netHas(" " + $0, netTaskImperative) || netHas($0, netActionImperative) ||
                netHas($0, netBareDo) || netHas($0, netNotThisRequestWord) || netHas($0, netNotThisQuote)
        }
    }

    // MARK: Round 3 (E10): what yields to a directive route.

    static let netDirectiveFillers = RIPattern(#"^\s*(?:(?:please|pls|now|then|so|just|instead|ok|okay|and|never\s+mind)\b[\s,]*)*(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?)?$"#)
    static let netPoliteAsk = RIPattern(#"(?<![a-z])(?:(?:can|could|would|will)\s+you|please)(?![a-z])"#)
    static let netRouteVerbStart = RIPattern(#"^(?:use|using|via|run|execute|route|send)(?![a-z])"#)
    static let netPleaseWords = RIPattern(#"(?<![a-z])(?:please|pls|plz)(?![a-z])"#)
    static let netEnglishStart = RIPattern(#"^\s*(?:please\s+)?"# + netEnglishTaskVerb + #"(?!\s*:)(?=\s+(?:this|it|that|these|those|them|the|my|our|your|a|an|all|everything|again|now|me|us|why|what|how|where|when|which|who|whether|if)(?![a-z])|\s*$)"#)
    static let netConnectiveWord = RIPattern(#"[가-힣](?:고|고서|서)$"#)
    /// Whether `text` asks for a task of its own: a comma segment (please, pls and plz removed) with a request word, a
    /// volitional, a Hangul task imperative, a plain imperative or an English task start; with `connectives`, a Hangul
    /// connective (-고, -고서, -서; not 에서 or 기서) too.
    static func netOwnTask(_ text: String, connectives: Bool) -> Bool {
        text.components(separatedBy: netCommas).contains { part in
            let segment = netPleaseWords.replace(part, "")
            if netHas(segment, inquiryRequestWords) || volitionalEnding(segment) || netHas(segment, netTaskImperativeKorean) ||
                netHas(segment, netActionImperative) || netHas(segment, netBareDo) || netHas(segment, netEnglishStart) { return true }
            return connectives && netWords(segment).contains { netHas($0, netConnectiveWord) && !$0.hasSuffix("에서") && !$0.hasSuffix("기서") }
        }
    }

    static func netHas(_ text: String, _ pattern: RIPattern) -> Bool { pattern.test(text) }
    static func netHangul(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && (0xAC00...0xD7A3).contains(character.unicodeScalars.first!.value)
    }
    /// The final consonant index of a Hangul syllable ((scalar - 0xAC00) % 28), or nil.
    static func netFinal(_ character: Character?) -> UInt32? {
        guard let character, netHangul(character) else { return nil }
        return (character.unicodeScalars.first!.value - 0xAC00) % 28
    }
    /// A past form: a syllable whose final is ㅆ, other than 있 or 겠.
    static func netPast(_ word: String) -> Bool { word.contains { $0 != "있" && $0 != "겠" && netFinal($0) == 20 } }
    /// `text` split on white space, each word trimmed of leading 「『([" and trailing ?!.,:;~…」』)]".
    static func netWords(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map { piece -> String in
            var word = Substring(piece)
            while let first = word.first, "「『([\"".contains(first) { word.removeFirst() }
            while let last = word.last, "?!.,:;~…」』)]\"".contains(last) { word.removeLast() }
            return String(word)
        }.filter { !$0.isEmpty }
    }
    /// The verb class of a word; a leading 안 or 못 is removed when the rest is a verb form.
    static func netVerbClass(_ word: String) -> NetVerb? {
        func exact(_ form: String) -> NetVerb? {
            if netHas(form, netMotion) { return .motion }
            if netHas(form, netHandover) { return .handover }
            if netHas(form, netDo) { return .doUse }
            return nil
        }
        if let verb = exact(word) { return verb }
        if word.hasPrefix("안") || word.hasPrefix("못") { return exact(String(word.dropFirst())) }
        return nil
    }
    /// (E6b) Whether `predicate` is a going verb (read after a leading 안 or 못).
    static func netGoes(_ predicate: String) -> Bool {
        netHas(predicate, netGoing) || ((predicate.hasPrefix("안") || predicate.hasPrefix("못")) && netHas(String(predicate.dropFirst()), netGoing))
    }
    /// A list comma inside the name's own words does not end its segment (the v2 path's join). Round 3 (E4): one pass, and
    /// a part with Hangul or a Latin word of two letters or more ends the list.
    static func netJoined(_ parts: [String]) -> [String] {
        func stop(_ part: String) -> Bool { netHas(part, netHangulSyllable) || netHas(part, netLatinWord) }
        guard parts.count >= 2, !parts[0].trimmingCharacters(in: .whitespaces).isEmpty, !stop(parts[0]) else { return parts }
        var end = parts.count - 1
        for index in 1..<parts.count where stop(parts[index]) { end = index; break }
        return [parts[0...end].joined(separator: ",")] + parts[(end + 1)...]
    }
    /// Round 3 (E1a): a clause's comma positions, and the comma segments they give (as components(separatedBy:) does).
    static func netCommaLocations(_ ns: NSString) -> [Int] {
        (0..<ns.length).filter { let unit = ns.character(at: $0); return unit == 0x2C || unit == 0xFF0C }
    }
    static func netCommaBefore(_ ns: NSString, _ commas: [Int], _ location: Int) -> String {
        let start = (commas.last(where: { $0 < location }).map { $0 + 1 }) ?? 0
        return ns.substring(with: NSRange(location: start, length: location - start))
    }
    /// (E1a, E4) The first comma part from `location` joined as `netJoined(netCommaParts(…))` joins it, and how many parts
    /// that join leaves: the first part that ends the list is found with one scan, without a copy of every part.
    /// Correction 1: here a file-like token also ends the list (inquiry()'s segment: "claude로 build.sh, 왜 안 돌아가?");
    /// netJoined, the own-words join of K2a and E7c, is unchanged.
    static func netJoinedFirst(_ ns: NSString, _ commas: [Int], from location: Int) -> (first: String, count: Int) {
        let after = commas.filter { $0 >= location }
        let total = after.count + 1, firstEnd = after.first ?? ns.length
        let first = ns.substring(with: NSRange(location: location, length: firstEnd - location))
        guard total >= 2, !first.trimmingCharacters(in: .whitespaces).isEmpty,
              !netHas(first, netHangulSyllable), !netHas(first, netLatinWord), !netHas(first, netFileName) else { return (first, total) }
        let rest = NSRange(location: firstEnd + 1, length: ns.length - firstEnd - 1)
        let hits = [netHangulSyllable, netLatinWord, netFileName].compactMap { $0.regex.firstMatch(in: ns as String, range: rest)?.range.location }
        var end = total - 1
        if let hit = hits.min() { end = 1 + after.dropFirst().prefix(while: { $0 < hit }).count }
        let endLocation = end < after.count ? after[end] : ns.length
        let joined = ns.substring(with: NSRange(location: location, length: endLocation - location)).replacingOccurrences(of: "，", with: ",")
        return (joined, total - end)
    }
    static func netCommaParts(_ ns: NSString, _ commas: [Int], from location: Int) -> [String] {
        var parts: [String] = [], cursor = location
        for comma in commas where comma >= location {
            parts.append(ns.substring(with: NSRange(location: cursor, length: comma - cursor)))
            cursor = comma + 1
        }
        parts.append(ns.substring(from: cursor))
        return parts
    }
    /// A word with one trailing particle removed (when it is longer than 2 characters).
    static func netStem(_ word: String) -> String {
        if word.count > 2, let last = word.last, "를도는가만요을".contains(last) { return String(word.dropLast()) }
        return word
    }
    /// An embedded question: a stem ending in 냐고, or in 지 after a ㄴ- or ㄹ-final syllable.
    static func netEmbedded(_ stem: String) -> Bool {
        if stem.hasSuffix("냐고") { return true }
        let characters = Array(stem)
        guard characters.count >= 2, characters.last == "지" else { return false }
        return [4, 8].contains(netFinal(characters[characters.count - 2]))
    }
    static func netTaskSubject(_ word: String) -> Bool {
        word.count >= 2 && (word.hasSuffix("이") || word.hasSuffix("가")) && !netNotSubject.contains(word) && !netHas(word, netRoutingObject)
    }
    /// Round 3 (E6a): 단지, 편지, 반지 and 전지 are no embedded question.
    static let netWhyEmbeddedExceptions: Set<String> = ["단지", "편지", "반지", "전지"]
    /// Review fix (round 2), C1: whether the name's segment up to the name holds a why word whose question is still
    /// open at the name. An embedded question after the last why word closes it ("이 코드가 왜 느린지 클로드로 분석해": 왜
    /// asks about 느린지), and so does an English clause of the why's own: two English words or more ("why does this
    /// fail 클로드로 분석해", "how come this fails 클로드로 분석해"; "why always 클로드로?" stays open).
    static func netWhyOpen(_ before: String) -> Bool {
        let ns = before as NSString
        guard let why = netWhy.regex.matches(in: before, range: NSRange(location: 0, length: ns.length)).last else { return false }
        let rest = ns.substring(from: NSMaxRange(why.range)), words = netWords(rest)
        if words.contains(where: { let stem = netStem($0); return netEmbedded(stem) && !netWhyEmbeddedExceptions.contains(stem) }) {
            return false
        }
        guard netHas(ns.substring(with: why.range), netLatinStart) else { return true }
        return words.filter({ netHas($0, netLatinStart) }).count < 2
    }
    /// Round 3 (E6b): whether the words before a motion or hand-over predicate leave the name its predicate: adverbs and
    /// question words; a counter after 몇 or a number; with 어떻게 (the predicate no 라우팅), only a routable noun (or a
    /// determiner before one) with a going verb; a reason or routing noun (or a determiner before one); a routed pronoun
    /// with a going or hand-over verb ("astra로 이거 언제 가는지"; "이 테스트 어떻게 돌아가는지" asks how the object works).
    static func netRoutingMiddle(_ middle: [String], predicate: String) -> Bool {
        let how = middle.contains("어떻게") && !predicate.hasPrefix("라우팅")
        let going = netGoes(predicate)
        return middle.indices.allSatisfy { index in
            let word = middle[index]
            if netAdverbs.contains(word) || netHas(word, netQuestionWord) { return true }
            if netHas(word, netCounter), index > 0, middle[index - 1] == "몇" || middle[index - 1].last?.isNumber == true { return true }
            if how {
                let routable = netHas(word, netRoutableNoun) ||
                    (netDeterminers.contains(word) && index + 1 < middle.count && netHas(middle[index + 1], netRoutableNoun))
                return going && routable
            }
            if netHas(word, netReasonNoun) ||
                (netDeterminers.contains(word) && index + 1 < middle.count && netHas(middle[index + 1], netReasonNoun)) { return true }
            if netHas(word, netRoutedPronoun) { return going || netVerbClass(predicate) == .handover }
            return false
        }
    }
    /// Review fix (round 2, second pass): the determiners and common adjectives that modify the request's own object
    /// ("클로드가 다른 방법 찾아줘", "클로드를 써서 좋은 이름 지어줘"), never a provenance.
    static let netAdnominalModifiers: Set<String> = ["다른", "이런", "그런", "저런", "어떤", "모든", "새로운", "좋은", "나은", "같은"]
    /// Review fix (round 2, second pass): whether the words after a subject or use form (`words`, the request last)
    /// start with an adnominal of a relative clause, so the name is that clause's subject or means, a provenance, and
    /// not the request's ("클로드가 올린 PR 머지해줘", "클로드가 찾은 버그 고쳐줘", "클로드를 써서 받은 답 정리해줘"): the
    /// first word past the adverbs is a Hangul word whose last syllable ends in ㄴ (올린, 찾은, 써준, 보낸, 남긴; not a
    /// particle on a digit or Latin word, "1+1은"), and another word stands between it and the request. A ㄴ-final
    /// noun right before the request is the request's object ("클로드가 이 질문 답해줘", "클로드를 써서 질문 답해줘").
    static func netProvenance(_ words: [String]) -> Bool {
        guard let first = words.firstIndex(where: { !netAdverbs.contains($0) }),
              let object = words.dropLast().lastIndex(where: { !netAdverbs.contains($0) }), first < object else { return false }
        let word = words[first], characters = Array(word)
        guard netFinal(characters.last) == 4, !netAdnominalModifiers.contains(word) else { return false }
        return characters.count == 1 || netHangul(characters[characters.count - 2])
    }
    static func netNominal(_ predicate: String) -> Bool {
        if predicate.contains(where: { !netHangul($0) }),
           netNominalEndings.contains(String(predicate.reversed().prefix(while: netHangul).reversed())) { return true }
        if netHas(predicate, netNominalQuestion) { return true }
        return predicate.count >= 2 && (predicate.hasSuffix("은") || predicate.hasSuffix("는")) && netVerbClass(predicate) == nil
    }
    static func netContent(_ predicate: String, _ middle: [String]) -> Bool {
        if predicate.contains(where: { !netHangul($0) }) { return true }
        if (predicate.hasSuffix("은") || predicate.hasSuffix("는")) && !netHas(predicate, netQuestionWord) { return true }
        return middle.contains { !netAdverbs.contains($0) && !netHas($0, netQuestionWord) && !netHas($0, netCounter) }
    }
    /// A task question: no verb, no why word, a nominal last word with content (`netRequests`' question arm).
    static func netTaskQuestion(_ text: String) -> Bool {
        let words = netWords(text)
        guard let last = words.last, !words.contains(where: { netVerbClass($0) != nil }), !netHas(text, netWhy) else { return false }
        return netNominal(last) && netContent(last, Array(words.dropLast()))
    }
    /// A request in another text (rule 4, REQUEST_ELSEWHERE): inquiry()'s request words or -ㄹ래, a task
    /// imperative, a plain imperative when it does not ask (round 3, E9), or a task question (its clause asked).
    static func netRequests(_ text: String, asked: Bool) -> Bool {
        if netHas(text, inquiryRequestWords) || volitionalEnding(text) || netHas(text, netTaskImperative) { return true }
        if !asked && (netHas(text, netActionImperative) || netHas(text, netBareDo)) { return true }
        return asked && netTaskQuestion(text)
    }
    /// Strips the tails (rule 7, TAILS) from the end while 2 or more words remain: the words left, the flags, and
    /// whether a stripped word was past.
    static func netTails(_ input: [String]) -> (rest: [String], flags: Set<String>, past: Bool) {
        var words = input, flags = Set<String>(), past = false
        func strip(_ count: Int, _ flag: String) {
            if words.suffix(count).contains(where: netPast) { past = true }
            words.removeLast(count); flags.insert(flag)
        }
        while words.count >= 2, let last = words.last {
            if netAdverbs.contains(last) || netBareQuestionWords.contains(last) { strip(1, "trailing") }
            else if netHas(last, netExistTail) {
                if words.count >= 3, netHas(words[words.count - 2], netCanNoun) { strip(2, "can") } else { strip(1, "exist") }
            }
            else if netHas(last, netGeoTail) { strip(1, "geo") }
            else if let tail = netTailPatterns.first(where: { netHas(last, $0.pattern) }) { strip(1, tail.flag) }
            else if netHas(last, netNegatedTail), words[words.count - 2].hasSuffix("지") { strip(1, "anh") }
            else if netHas(last, netEvaluative),
                    let anchor = words.indices.dropLast().last(where: { !["더", "훨씬", "제일", "가장", "좀"].contains(words[$0]) }),
                    netHas(words[anchor], netGeoTail) || words[anchor].hasSuffix("면") { strip(words.count - 1 - anchor, "eval") }
            else { break }
        }
        return (words, flags, past)
    }
    /// ROUTE(P, middle, flags) of rule 3 (round 3, E6b: the middle rules of `netRoutingMiddle`).
    static func netRoute(_ predicate: String, _ middle: [String], _ flags: Set<String>, segment: String, strippedPast: Bool) -> NetClass? {
        if middle.contains(where: { $0.hasPrefix("누구") || $0.hasPrefix("어디") || netTaskSubject($0) }) { return nil }
        let verb = netVerbClass(predicate), past = netPast(predicate) || strippedPast
        if verb == .motion || ((predicate == "되어" || predicate == "돼") && flags.contains("exist")) {
            if let last = middle.last, last.hasSuffix("러") || last.hasSuffix("려고") { return nil }
            // An embedded motion predicate owns the name only after the routing middle ("코덱스로 이 테스트 어떻게 돌아가는지
            // 설명해줘" asks how the test works); a motion question about an object is an unasked name, or a task with 어떻게.
            if flags.contains("embedded") {
                if !netRoutingMiddle(middle, predicate: predicate) { return nil }
            } else if verb == .motion, !netRoutingMiddle(middle, predicate: predicate) {
                return middle.contains("어떻게") ? nil : .unasked
            }
            return .routing
        }
        if verb == .handover, !flags.contains("can") {
            if past { return .unasked }
            if flags.contains("embedded"), !netRoutingMiddle(middle, predicate: predicate) { return nil }
            if middle.allSatisfy({ netAdverbs.contains($0) }) || !flags.isDisjoint(with: netReportFlags) ||
                netHas(segment, inquiryObservation) { return .routing }
            return nil
        }
        if verb == .doUse, !flags.contains("can"), middle.allSatisfy({ netAdverbs.contains($0) }) { return past ? .unasked : .routing }
        // Review fix (round 2): an ongoing state reports routing, as a report tail after a routing verb does ("codex로
        // 작업 중이야?", "클로드로 처리하는 중이야?", "codex로 작업 중인지 알려줘").
        if flags.contains("jung") { return .routing }
        return nil
    }
    /// The class of one name inquiry() dropped (rule 3): the first rule that applies decides.
    static func netClass(_ clause: String, _ range: NSRange, asked: Bool) -> NetClass {
        let ns = clause as NSString
        let own = ns.substring(with: range)
        let before = ns.substring(to: range.location).components(separatedBy: netCommas).last ?? ""
        let afterParts = netJoined(ns.substring(from: NSMaxRange(range)).components(separatedBy: netCommas))
        let after = afterParts.first ?? ""
        let segment = (before + own + after).trimmingCharacters(in: .whitespaces)
        let words = netWords(after)
        let questionWord = words.contains { netHas($0, netQuestionWord) }
        // C1: a why word before the name whose question is open at the name (review fix, round 2: `netWhyOpen`).
        // C2: a bare name.
        if netWhyOpen(before) { return .routing }
        guard !words.isEmpty else { return .unasked }
        // C3: the first predicate (F1: a past or connective verb is a report; F2: a routing adnominal before a
        // reason or routing noun is a routing question).
        if let first = words.firstIndex(where: { !netAdverbs.contains($0) }), let verb = netVerbClass(words[first]) {
            let word = words[first], characters = Array(word)
            let connective = word.hasSuffix("는데") || word.hasSuffix("니까") || word.hasSuffix("더니") ||
                (characters.count >= 2 && characters.last == "데" && netFinal(characters[characters.count - 2]) == 4)
            if netPast(word) || connective { return verb == .motion ? .routing : .unasked }
            if verb != .doUse, word.hasSuffix("는") || [4, 8].contains(netFinal(word.last)),
               first + 1 < words.count, netHas(words[first + 1], netReasonNoun) { return .routing }
        }
        // C4: an embedded predicate.
        if let index = words.firstIndex(where: { netEmbedded(netStem($0)) }) {
            let stem = netStem(words[index])
            var predicate = stem, position = index, flags: Set<String> = ["embedded"]
            if netEmbeddedTails.contains(stem) {
                // Review fix (round 2): 중인지 reports an ongoing state, as the jung tail does in C5.
                if stem == "중인지" { flags.insert("jung") }
                var earlier = index - 1
                while earlier >= 0, ["거", "건", "것", "게", "걸", "수", "수도", "수가", "수는"].contains(words[earlier]) {
                    if words[earlier].hasPrefix("수") { flags.insert("can") }
                    earlier -= 1
                }
                if earlier >= 0 { predicate = words[earlier]; position = earlier }
            }
            if index + 1 < words.count, netHas(words[index + 1], netForwarding) { return .task }
            if let route = netRoute(predicate, Array(words[..<position]), flags, segment: segment, strippedPast: false) { return route }
            return netPast(predicate) && !questionWord ? .unasked : .task
        }
        // C5: the last predicate, after the tails.
        let (rest, flags, strippedPast) = netTails(words)
        let predicate = rest[rest.count - 1], middle = Array(rest.dropLast())
        if let last = middle.last, last.hasPrefix("라우팅"), netHas(predicate, netRoutingDone) { return .routing }
        if let route = netRoute(predicate, middle, flags, segment: segment, strippedPast: strippedPast) { return route }
        // U2: a past report (not a past copula).
        if netPast(predicate), !netHas(predicate, netPastCopula), !questionWord { return .unasked }
        // U3: an observation that does not ask.
        if netHas(segment, inquiryObservation), !netHas(segment, inquiryAsksByWord), !netHas(segment, inquiryQuestionEnding),
           !(afterParts.count == 1 && asked) { return .unasked }
        // U4: provenance (만든 거야, 고친 거야, 리뷰한 거 맞아).
        if !flags.isDisjoint(with: ["geo", "mat", "ani"]), let last = predicate.last, last != "는", netFinal(last) == 4,
           !questionWord { return .unasked }
        // U5: 짠 코드야.
        if netHas(predicate, netCopulaEnding), let last = middle.last?.last, last != "은",
           last != "는", netFinal(last) == 4, !questionWord { return .unasked }
        // U6: capability (몇 토큰까지 돼?, 이게 돼?).
        if netU6Predicates.contains(predicate), !middle.isEmpty,
           middle.allSatisfy({ netAdverbs.contains($0) || netHas($0, netCapabilityObject) }) ||
            netHas(middle[middle.count - 1], netCapabilityLimit) { return .unasked }
        // Round 3 (E6c): a status question about OS-1 in the name's own words ("codex로 오늘 요청 수는?", "클로드로 실행
        // 중인 작업 있어?") is an unasked name: dropped unless a request comes elsewhere. N1 (a nominal task question
        // promoted to the named provider) stays deleted: any other such question is held.
        if ((afterParts.count == 1 && asked) || netHas(words[words.count - 1], netStatusQuestionEnding)) && netStatusOnly(words) {
            return .unasked
        }
        return .task
    }

    /// A provider or model the net holds.
    enum NetTarget: Hashable, Sendable {
        case surface(String), family(String), model(String)
        init?(token: String) {
            let token = token.lowercased()
            if RoutingIntent.rCodexWhole.test(token) { self = .surface("codex") }
            else if RoutingIntent.rClaudeWhole.test(token) { self = .surface("claude") }
            else if RoutingIntent.rChatWhole.test(token) { self = .surface("chatgpt") }
            // Round 3 (A7): a two-word name is its family.
            else if RoutingIntent.netTwoWordWhole.test(token),
                    let family = RoutingIntent.netFamilyPatterns.first(where: { $0.ending.test(token) })?.family { self = .family(family) }
            else if RoutingIntent.rModelPrefix.test(token) { self = .model(token) }
            else if let family = RoutingIntent.rFamilyWholes.first(where: { $0.pattern.test(token) })?.family { self = .family(family) }
            else { return nil }
        }
        static func provider(surface: String) -> String { surface == "codex" ? "codex" : surface == "chatgpt" ? "chatgpt" : "claude" }
        static func provider(family: String) -> String { RoutingIntent.openAIFamilies.contains(family) ? "codex" : "claude" }
        static func provider(model: String) -> String { model.lowercased().hasPrefix("gpt-") ? "codex" : "claude" }
        var provider: String {
            switch self {
            case .surface(let surface): return Self.provider(surface: surface)
            case .family(let family): return Self.provider(family: family)
            case .model(let model): return Self.provider(model: model)
            }
        }
        var specificity: Int {
            switch self { case .surface: return 0; case .family: return 1; case .model: return 2 }
        }
        /// Whether a reading with these constraints honours the name.
        func honours(surfaces: Set<String>, families: Set<String>, models: Set<String>) -> Bool {
            switch self {
            case .surface(let surface):
                return surfaces.contains(surface) || families.contains { Self.provider(family: $0) == provider } ||
                    models.contains { Self.provider(model: $0) == provider }
            case .family(let family): return families.contains(family) || models.contains { RoutingIntent.model($0, belongsTo: family) }
            case .model(let model): return models.contains { $0.lowercased() == model }
            }
        }
        /// Whether a reading that names `other` alone honours this name (E11d).
        func honoured(by other: NetTarget) -> Bool {
            switch other {
            case .surface(let surface): return honours(surfaces: [surface], families: [], models: [])
            case .family(let family): return honours(surfaces: [], families: [family], models: [])
            case .model(let model): return honours(surfaces: [], families: [], models: [model])
            }
        }
        /// Round 3 (E12): a surface admits itself and every family and model of its provider; a family admits itself and
        /// its models; a model admits itself. Two targets are compatible when one admits the other.
        func admits(_ other: NetTarget) -> Bool {
            switch (self, other) {
            case (.surface(let surface), .surface(let second)): return surface == second
            case (.surface, .family), (.surface, .model): return other.provider == provider
            case (.family(let family), .family(let second)): return family == second
            case (.family(let family), .model(let model)): return RoutingIntent.model(model, belongsTo: family)
            case (.model(let model), .model(let second)): return model == second
            default: return false
            }
        }
        func compatible(_ other: NetTarget) -> Bool { admits(other) || other.admits(self) }
        func bound(by intent: RCCRuntimeContract.RoutingIntentV2) -> Bool {
            honours(surfaces: Set(intent.allowedSurfaces), families: Set(intent.modelFamily.map { [$0] } ?? []),
                    models: Set(intent.exactModel.map { [$0] } ?? []))
        }
        /// Whether a reading carries a surface, family or model of another provider.
        func foreign(in intent: RCCRuntimeContract.RoutingIntentV2) -> Bool {
            intent.allowedSurfaces.contains { Self.provider(surface: $0) != provider } ||
                (intent.modelFamily.map { Self.provider(family: $0) != provider } ?? false) ||
                (intent.exactModel.map { Self.provider(model: $0) != provider } ?? false)
        }
        /// Claude, Codex, the family token, or the known id as listed.
        func displayName(_ known: Set<String>) -> String {
            switch self {
            case .surface(let surface): return surface == "codex" ? "Codex" : "Claude"
            case .family(let family): return family
            case .model(let model): return known.first { $0.lowercased() == model } ?? model
            }
        }
    }

    // MARK: Round 3 (E13, R6): Korean particles from a word's final sound.

    /// The final sound of `word`'s last letter or digit: a Hangul syllable's final (0, 8 = ㄹ, other = 1); a digit (1, 7, 8
    /// read with ㄹ; 0, 3, 6 with a final; others none); a Latin word (sonnet and app with a final, then m or n with a
    /// final, l as ㄹ, others none).
    static func netCoda(_ word: String) -> Int {
        guard let index = word.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return 0 }
        let character = word[index]
        if netHangul(character), let final = netFinal(character) { return final == 0 ? 0 : final == 8 ? 8 : 1 }
        if character.isASCII, let digit = character.wholeNumberValue { return [1, 7, 8].contains(digit) ? 8 : [0, 3, 6].contains(digit) ? 1 : 0 }
        var run = "", cursor = index
        while word[cursor].isASCII && word[cursor].isLetter {
            run = String(word[cursor]) + run
            guard cursor > word.startIndex else { break }
            cursor = word.index(before: cursor)
        }
        let latin = run.lowercased()
        if latin == "sonnet" || latin == "app" { return 1 }
        if latin.hasSuffix("m") || latin.hasSuffix("n") { return 1 }
        return latin.hasSuffix("l") ? 8 : 0
    }
    /// 로/으로, 을/를 and 은/는 after `word`.
    static func netRo(_ word: String) -> String { netCoda(word) == 1 ? "으로" : "로" }
    static func netEul(_ word: String) -> String { netCoda(word) == 0 ? "를" : "을" }
    static func netEun(_ word: String) -> String { netCoda(word) == 0 ? "는" : "은" }

    /// Release 8b: the example the owner sends to run a held text on `name`; the one source of both sentences'
    /// examples and of the net's self-check. 「」 are no quotes to v2, so a copy with them still binds. Round 3 (R6):
    /// the particle follows the name's final sound ("「sonnet으로 해줘:」").
    public static func unconfirmedExample(name: String, korean: Bool) -> String {
        korean ? "「" + name + netRo(name) + " 해줘:」" : "「Use " + name + " for this:」"
    }

    /// Review fix 1 (D2): the owner-facing sentence for an unresolved v2
    /// reading, in the request's language (Korean when it has Hangul). An
    /// unregistered model names the id it read and the registered ids of
    /// that family and asks for the exact version; nothing is guessed.
    /// `korean` (lead decision S6-L42, a route's sentence in its catalog's
    /// language) overrides the text's own language; nil keeps it.
    /// Release 8b: `safetyNet` reads the text as the v2 path does (true) or as the legacy readers do (false: the
    /// builder passes false where a net-off reader decided the refusal).
    public static func unresolvedMessage(_ text: String, knownModelIDs: Set<String>, korean override: Bool? = nil,
                                         safetyNet: Bool = true) -> String {
        let reading = readV2(text, knownModelIDs: knownModelIDs, safetyNet: safetyNet)
        return message(for: reading.reason, knownModelIDs: knownModelIDs, korean: override ?? hasHangul(text), text: text,
                       options: reading.options)
    }
    /// The sentence of one unresolved reason (nil: the general one). Round 3 (R6): with the request's `text`, a held word
    /// written more than once is to be removed everywhere.
    public static func message(for reason: UnresolvedReason?, knownModelIDs: Set<String>, korean: Bool, text: String? = nil) -> String {
        message(for: reason, knownModelIDs: knownModelIDs, korean: korean, text: text, options: [])
    }
    /// Round 3 (E11d): `options` are the resend options of a conflicting reading.
    static func message(for reason: UnresolvedReason?, knownModelIDs: Set<String>, korean: Bool, text: String?, options: [String]) -> String {
        switch reason {
        case .unregisteredModel(let id, let family)?:
            let registered = family.map { family in
                knownModelIDs.filter { $0.hasPrefix("gpt-") || $0.hasPrefix("claude-") }
                    .filter { model($0, belongsTo: family) }.sorted()
            } ?? []
            if korean {
                let list = registered.isEmpty ? "" : " 등록된 \(family ?? "") 모델: " + registered.joined(separator: ", ") + "."
                return "\(id)\(netEun(id)) OS-1에 등록된 모델이 아니야.\(list) 버전까지 정확히 말해 줘."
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
            let plain = korean ? "서로 다른 모델, 제공자 또는 리즈닝이 함께 지정돼서 하나를 고를 수 없어. 하나만 말해 줘." :
                "Two different models, providers or reasoning levels were named, so none was chosen. Please name one."
            guard options.count >= 2 else { return plain }
            let examples = options.map { unconfirmedExample(name: $0, korean: korean) }
            let head = examples.dropLast().joined(separator: ", ")
            if korean { return plain + " 그중 하나로 실행하려면 다른 이름은 빼고 맨 앞에 " + head + "나 " + examples[examples.count - 1] + "를 붙여 다시 보내 줘." }
            return plain + " To run it on one of them, remove the other names and send it again starting with " + head + " or " +
                examples[examples.count - 1] + "."
        case .invalidEffort?:
            return korean ? "리즈닝 값을 알 수 없어. low, medium, high, xhigh, max, ultra 중 하나로 말해 줘." :
                "Unknown reasoning value. Please use low, medium, high, xhigh, max or ultra."
        case .unconfirmedTarget(let name, let words)?:
            // Release 8b: one sentence, two branches: run it on the name with the self-checked example, or send it
            // again without the owner's words (offered only when that text lets OS-1 choose). Round 3 (R6): the
            // particles follow the words' final sounds, and a word written more than once is removed everywhere.
            let instrumental = name + netRo(name)
            let shown = words.prefix(ModelCorrection.maximumListed).map { ModelCorrection.shown($0) }
            let listed = shown.map { "「" + $0 + "」" }.joined(separator: ", ")
            let lowered = text?.precomposedStringWithCanonicalMapping.lowercased() ?? ""
            let everywhere = words.contains { !$0.isEmpty && lowered.components(separatedBy: $0).count > 2 }
            if korean {
                let head = "\(instrumental) 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어: \(instrumental) 실행하려면 맨 앞에 " +
                    unconfirmedExample(name: name, korean: true) + "를 "
                guard let last = shown.last else { return head + "붙여 다시 보내 줘." }
                return head + "붙이고, 모델을 정하지 않으려면 \(listed)\(netEul(last)) " + (everywhere ? "모두 " : "") + "빼고 다시 보내 줘."
            }
            let head = "It is not clear whether \(name) should run this request, so nothing was run; to run it on \(name), " +
                "send it again starting with " + unconfirmedExample(name: name, korean: false)
            return words.isEmpty ? head + "." :
                head + ", or, to let OS-1 choose the model, send it again without \(listed)" + (everywhere ? ", everywhere in the text." : ".")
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
        let dated = known.filter { $0.hasPrefix(canonical + "-") && rDateSuffix.test(String($0.dropFirst(canonical.count + 1))) }
        return dated.count == 1 ? dated[0] : canonical
    }
    static let rDateSuffix = RIPattern(#"^[0-9]{8}$"#)
    /// Round 3 (R1): the 16 patterns of `versionQualifiedModelIDs`, compiled once (form 0: a version then the family; form 1:
    /// the family then the version).
    static let rVersionForms: [(family: String, forms: [(form: Int, pattern: RIPattern)])] =
        familyWords.filter { $0.family != "daybreak" }.map { word in
            let version = #"([0-9]+(?:\.[0-9]+)?)(?![0-9]|[.\-][0-9])"#
            let provider = #"(?:(gpt|claude|클로드)[\s\-]*)?"#
            return (word.family, [
                (0, RIPattern(#"(?<![a-z0-9.\-])"# + provider + #"(?<![0-9.])([0-9]+(?:\.[0-9]+)?)[\s\-]*(?:"# + word.pattern + ")")),
                (1, RIPattern(#"(?<![a-z0-9.\-])"# + provider + "(?:" + word.pattern + #")[\s\-]*"# + version)),
            ])
        }

    /// Rewrites every version-qualified family name in `body` (lowercased)
    /// to its exact model id: a version then the family ("6.2 astra",
    /// "gpt 6.2 sol", "6.2 아스트라") or the family then the version ("astra
    /// 6.2", "claude opus 5.5", "하이쿠 5.5"). A version before the family
    /// needs a decimal point or a gpt/claude word ("gpt 6 astra"), so a count
    /// ("3 opus로") is never read as a version. A number not beside a family
    /// word, a version that continues into another number or id ("5-5",
    /// "2.5.1") and a gpt/claude word of the other provider are left alone.
    /// Round 3 (R1): each pattern's replacements are made in one forward pass (no copy of the text per match); the
    /// replacements and their order are unchanged.
    static func versionQualifiedModelIDs(_ body: String, knownModelIDs: Set<String>) -> String {
        var text = body
        for (family, forms) in rVersionForms {
            let openAI = openAIFamilies.contains(family)
            for (form, pattern) in forms {
                let ns = text as NSString
                let found = pattern.regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                guard !found.isEmpty else { continue }
                var out = "", cursor = 0
                for match in found {
                    let word = match.range(at: 1).location == NSNotFound ? nil : ns.substring(with: match.range(at: 1))
                    let number = ns.substring(with: match.range(at: 2))
                    if let word, (word == "gpt") != openAI { continue }
                    let id = versionedModelID(family: family, version: number, knownModelIDs: knownModelIDs)
                    let known = knownModelIDs.contains { $0.lowercased() == id }
                    // Review fix 1 (D2): "1.5 테라", "2테라", "500 terra" is a
                    // quantity (terabytes) unless it names a registered
                    // model: masked, it neither pins a model nor selects
                    // the family ("6.1 테라로 돌려" still pins gpt-6.1-terra).
                    let replacement: String
                    if form == 0, word == nil, family == "terra", !known { replacement = number + " tb" }
                    else if form == 0, word == nil, !number.contains(".") { continue }
                    else { replacement = id }
                    out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)) + replacement
                    cursor = NSMaxRange(match.range)
                }
                text = out + ns.substring(from: cursor)
            }
        }
        return text
    }
}

/// Release 8b round 3 (R1, stage8b/r3/PLAN.json E1): a pattern compiled once. `test` and `matches` evaluate it with
/// NSRegularExpression (the v2 path and the net); the legacy readers evaluate `source` with String.range, as 930223cc
/// did.
final class RIPattern: @unchecked Sendable {
    let source: String
    let regex: NSRegularExpression
    init(_ source: String) {
        self.source = source
        regex = try! NSRegularExpression(pattern: source)
    }
    func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
    /// Whether the pattern matches inside `range` of `text` (the default options give the substring's semantics).
    func test(_ text: NSString, _ range: NSRange) -> Bool { regex.firstMatch(in: text as String, range: range) != nil }
    func matches(_ text: String) -> [NSTextCheckingResult] {
        regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
    func replace(_ text: String, _ template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }
}
