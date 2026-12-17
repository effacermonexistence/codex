import Foundation

/// Release 7a (design DESIGN-7A §3; lead decisions S7-L2, S7-L5, S7-L11, S7-L12, S7-L15): the zero-model reader of
/// the Codex speed (service tier) a request names. Pure: no model, no I/O, no profile table.
///
/// The reading has four values (S7-L2):
/// - `nil`: no speed was named (or a newer correction cleared it). Nothing is sent; the turn follows the owner's
///   Codex default, byte-identical to the build before 7a (S7-L1).
/// - `"default"`: Standard named on purpose (`speed: standard`, a negated Fast such as "패스트 모드 말고").
/// - `"priority"`: Fast. `"ultrafast"`: Ultrafast.
///
/// A speed is selected only from the explicit shapes of design §3.3: S1 (the tier word directly after a model,
/// optionally with one effort word), S2 (a mode phrase heading its clause), S3 (`speed: fast`). Speed adverbs, bare
/// Fast without a model (S7-L12), near misses (S7-L15), questions, quoted text and tier words after a task object
/// never select, and then the text is returned unchanged. An unsafe reading is a `Refusal` (T1-T5); the builder
/// dispatches nothing then.
///
/// `intentText` is the request with every consumed tier phrase removed, so the existing readers
/// (`RoutingIntent`, `ModelCorrection`, `CorrectionCheck`) never see `울트라` inside `울트라패스트` as effort Ultra.
/// For any text with no tier lexeme, `intentText` is the request byte for byte. Not wired into the builder or the
/// host in phase 1.
public enum ServiceTierIntent {
    public static let standard = "default", fast = "priority", ultrafast = "ultrafast"

    /// Refusals T1-T5 of design §3.7 (all of Core kind `intent_unresolved`).
    public enum Refusal: String, Equatable, Sendable {
        /// T1: "가능하면 패스트 모드로", "if available use ultrafast".
        case conditional
        /// T2: Fast and Ultrafast both named in the deciding segment.
        case twoTiers
        /// T2 (release 7b, S7-L45): the sentence names the speeds that were named: Standard and Fast, Standard and
        /// Ultrafast, or all three.
        case twoTiersStandardFast, twoTiersStandardUltrafast, threeTiers
        /// T3: "astra ultra fast", "아스트라 울트라 패스트로" (Ultrafast, or Ultra reasoning with Fast).
        case ultraFastAfterModel
        /// T4: a correction with a tier word that is no template.
        case unclearCorrection
        /// T5 (S7-L5): a standing switch ("패스트 모드 켜줘", "항상 패스트로", "turn on fast mode").
        case standingSwitch
        /// T5, the "off" form ("패스트 모드 꺼줘", "turn off fast mode", "from now on without fast mode").
        case standingSwitchOff
    }

    public struct Reading: Equatable, Sendable {
        /// nil | "default" | "priority" | "ultrafast".
        public var tier: String?
        /// The request with every consumed tier phrase removed; the request itself when nothing was consumed or
        /// when the reading is a refusal.
        public var intentText: String
        public var refusal: Refusal?
        public init(tier: String?, intentText: String, refusal: Refusal?) {
            self.tier = tier; self.intentText = intentText; self.refusal = refusal
        }
    }

    /// The lexeme classes of design §3.2.
    public enum LexemeClass: String, Equatable, Sendable, CaseIterable {
        /// UF written as one word or with a hyphen ("ultrafast", "ultra-fast", "울트라패스트").
        case ultrafast
        /// UF written with a space ("ultra fast", "울트라 패스트"): ambiguous directly after a model (T3).
        case ultrafastSpaced
        /// FM: Fast with the word mode ("fast mode", "패스트 모드").
        case fastMode
        /// FW: bare Fast ("fast", "패스트"); selects only after a model (S1) or as an assignment value (S3).
        case fastWord
    }

    // MARK: Lexicon

    static let latinBefore = #"(?<![a-z0-9_\-/.])"#
    static let latinAfter = #"(?![a-z0-9_\-/])(?!\.[a-z0-9])"#
    static let hangulBefore = #"(?<![가-힣])"#
    /// A Korean tier word is followed only by 으로, 로, (a space and) 모드, or a character that is not Hangul.
    static let hangulAfter = #"(?=으로|로|\s?모드|[^가-힣]|$)"#
    static let koFast = #"(?:패스트|페스트|파스트)"#
    static let koUltraJoined = #"(?:울트라패스트|울트라페스트|울트라파스트|얼트라패스트)"#
    static let koUltraSpaced = #"(?:울트라\s+패스트|울트라\s+페스트|울트라\s+파스트|얼트라\s+패스트)"#
    static let enMode = #"(?:\s*mode)"#, koMode = #"(?:\s?모드)"#
    /// Ordered UF, UF spaced, FM, FW (design §3.2: UF before FM, FM before FW).
    static let lexicon: [(LexemeClass, String)] = [
        (.ultrafast, latinBefore + #"ultra-?fast"# + enMode + "?" + latinAfter + "|" +
            hangulBefore + koUltraJoined + hangulAfter + koMode + "?"),
        (.ultrafastSpaced, latinBefore + #"ultra\s+fast"# + enMode + "?" + latinAfter + "|" +
            hangulBefore + koUltraSpaced + hangulAfter + koMode + "?"),
        (.fastMode, latinBefore + #"fast(?:[\s\-]?mode)"# + latinAfter + "|" +
            hangulBefore + koFast + koMode),
        (.fastWord, latinBefore + "fast" + latinAfter + "|" + hangulBefore + koFast + hangulAfter),
    ]
    /// S3: an assignment and its value (design §3.3).
    static let assignment = #"(?<![a-z0-9_])(?:speed|service[\s_]tier|속도|스피드)\s*[:=]\s*("# +
        #"ultra-?fast|priority|fast|standard|default|울트라패스트|패스트|스탠다드|표준"# + #")(?![a-z0-9_\-])"#
    static let familyEN = #"(?:fable|opus|sonnet|haiku|sol|luna|terra|astra|daybreak(?:\s+blue)?)"#
    static let familyKO = #"(?:페이블|오퍼스|오푸스|소네트|소넷|하이쿠|솔|루나|테라|아스트라|데이브레이크)"#
    static let version = #"[0-9]+(?:\.[0-9]+)?"#
    static let effortWord = #"(?:x[\s\-]?high|extra[\s\-]?high|high|medium|low|minimal|max|ultra|엑스\s?하이|하이|미디엄|로우|맥스|울트라|최대|최소)"#
    /// A model token: a known id, or a family word with an optional product word and version.
    /// The family-version separator is a space or a hyphen in both scripts ("sol-6.2", "솔-6.2"): S1 must see every
    /// spelling the existing readers bind (S7-L16; the coupling group of the fixture checks the whole I-4 grid).
    static func modelToken(_ knownModelIDs: Set<String>) -> String {
        let ids = knownModelIDs.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0.lowercased()) }
        let latin = #"(?<![a-z0-9_\-])(?:(?:gpt|claude)[\s\-]?)?(?:"# + version + #"[\s\-]?)?"# + familyEN +
            #"(?:[\s\-]?"# + version + #")?(?![a-z0-9])"#
        let korean = #"(?<![가-힣])(?:(?:gpt|클로드)\s?)?(?:"# + version + #"\s?)?"# + familyKO + #"(?:[\s\-]?"# + version + ")?"
        return "(?:" + (ids.isEmpty ? "" : #"(?<![a-z0-9_\-])(?:"# + ids.joined(separator: "|") + #")(?![a-z0-9])|"#) +
            latin + "|" + korean + ")"
    }
    static let conditionalWords = #"가능하면|가능하다면|가능할\s*때|된다면|되면|(?<![a-z])(?:if\s+(?:available|possible|you\s+can|it'?s\s+available)|when\s+available|where\s+available)(?![a-z])"#
    static let standingWords = #"(?<![가-힣])(?:항상|앞으로|계속|늘(?![가-힣])|기본으로|기본값으로|디폴트로)|(?<![a-z])(?:from\s+now\s+on|always|by\s+default|going\s+forward|every\s+time|permanently)(?![a-z])"#
    static let offWords = #"꺼|끄|off(?![a-z])|disable|말고|빼고|without|없이"#
    /// What may stand before an S2 phrase in its clause (design §3.3): fillers, a pronoun object, settings and the
    /// model-setting verbs, and (T1) a conditional word.
    static func allowedBefore(_ knownModelIDs: Set<String>, standing: Bool = false) -> String {
        #"^(?:[\s,:;]|"# + "(?:" + (settingWords(knownModelIDs) + (standing ? [standingWords] : []) + [conditionalWords])
            .joined(separator: "|") + "))*$"
    }
    /// The words of a setting clause: fillers, a pronoun object, settings and the model-setting verbs.
    static func settingWords(_ knownModelIDs: Set<String>) -> [String] {
        let model = modelToken(knownModelIDs)
        return [
            #"좀|그냥|이번엔|이번에는|이번에|이거|이걸|이것을|이것|그거|그걸|다시|그게\s*아니라|아니|그럼|그러면"#,
            #"(?<![a-z])(?:please|just|again|actually|then|ok|okay|this|it|the|use|using|with|via|switch\s+to|run(?:\s+(?:it|this))?\s+(?:on|with))(?![a-z])"#,
            #"(?<![a-z])(?:codex|코덱스)(?![a-z])(?:으로|로|를|을)?"#,
            model + #"(?:으로|로|를|을)?"#,
            effortWord + #"(?:으로|로)?"#,
            #"리즈닝|추론|(?<![a-z])(?:reasoning|effort)(?![a-z])"#,
        ]
    }
    /// A speed phrase itself as a setting word of the rest of its clause ("use fast mode, use ultrafast": T2).
    static let speedWords = #"(?:(?<![a-z0-9_\-/.])(?:(?:in|on|with|use|using)\s+)?(?:ultra-?fast|ultra\s+fast|fast[\s\-]?mode)(?:\s*mode)?(?![a-z0-9_\-/])|(?<![가-힣])(?:"# +
        koUltraJoined + "|" + koUltraSpaced + "|" + koFast + koMode + #")(?:\s?모드)?(?:으로|로)?)"#

    // MARK: Setting clauses (release 7b, S7-L38 to S7-L42)

    /// Korean words that end a clause as a condition ("돌리면", "쓰면", "빌드하면"), not the nouns that end in 면.
    static let nounsEndingInMyeon: Set<String> = ["화면", "측면", "표면", "이면", "전면", "후면", "라면", "단면", "반면", "정면",
        "장면", "지면", "국면", "방면", "대면", "내면", "외면", "양면", "평면", "곡면", "면", "냉면", "수면", "체면", "당면"]
    static func koreanConditional(_ text: String) -> Bool {
        guard let words = regex(#"[가-힣]+(?=[\s,.!?…~;:]|$)"#) else { return false }
        let ns = text as NSString
        return words.matches(in: text, range: NSRange(location: 0, length: ns.length)).contains {
            let word = ns.substring(with: $0.range)
            return word.hasSuffix("면") && !nounsEndingInMyeon.contains(word)
        }
    }
    static let koreanDirective = #"(?:줘|주세요|줘요|줄래|줄래요|주라|해|해요|해라|하자|하세요|봐|봐요|봐라|돌려|돌려요|돌려라|마|마요|마라)$"#
    static let englishDirective = #"^(?:please\s+|then\s+|and\s+|to\s+)*(?:summari[sz]e|fix|explain|write|run|check|find|make|create|add|answer|reply|respond|translate|review|list|show|tell|give|compute|calculate|generate|refactor|implement|build|test|debug|update|rewrite|draft|describe|analy[sz]e|compare|search|look|read|open|say|do|help|plan|design|convert|format|clean|solve|edit|remove|delete|rename|move|install|prepare|outline|investigate|continue|start|finish|try|code|optimi[sz]e|verify|inspect|audit|recap|rerun|retry|count|sort|extract|parse|propose|suggest|recommend|estimate|evaluate|improve|simplify|shorten|polish|use)(?![a-z])"#
    static let bareVerb = #"^(?:해|해\s*줘|해요|해\s*주세요|돌려|돌려\s*줘|돌려\s*주세요|써|써\s*줘|써\s*주세요|실행해|실행해\s*줘|해\s*둬|해\s*놔|please|do\s+it|use\s+it)$"#
    enum Rest { case empty, bareVerb, directive, other }
    /// S7-L38/S7-L40: what follows a speed phrase in its sentence. A setting clause ends there (`empty`), with a bare
    /// route verb, or with a directive; a condition ("-면") or a description (anything else) is `other`.
    static func restKind(_ rest: String, knownModelIDs: Set<String>, standing: Bool) -> Rest {
        if koreanConditional(rest) { return .other }
        var text = rest
        // The speed phrases first: an effort word ("ultra") must not take the head of "ultrafast".
        let lead = #"^(?:[\s,:;]|"# + "(?:" + ([speedWords] + settingWords(knownModelIDs) + (standing ? [standingWords] : []))
            .joined(separator: "|") + "))+"
        if let match = firstMatch(lead, in: text) { text = (text as NSString).substring(from: NSMaxRange(match.range)) }
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!~。…")))
        if trimmed.isEmpty { return .empty }
        if matches(trimmed, bareVerb) { return .bareVerb }
        if matches(trimmed, englishDirective) || matches(trimmed, koreanDirective) { return .directive }
        return .other
    }
    /// The end of the sentence that starts before `location` (the position of its end mark, or the text's end).
    static func sentenceStop(from location: Int, in ns: NSString) -> Int {
        let suffix = ns.substring(from: location)
        return firstMatch(#"[.!?\n](?=\s|$)"#, in: suffix).map { location + $0.range.location } ?? ns.length
    }
    /// The text from the start of the sentence that holds `location` up to it.
    static func sentencePrefix(to location: Int, in ns: NSString) -> String {
        let prefix = ns.substring(to: location)
        let start = (regex(#"[.!?\n](?=\s|$)"#)?.matches(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)).last)
            .map { NSMaxRange($0.range) } ?? 0
        return (prefix as NSString).substring(from: start)
    }
    static func rest(after end: Int, in ns: NSString) -> String {
        ns.substring(with: NSRange(location: end, length: max(0, sentenceStop(from: end, in: ns) - end)))
    }
    /// S7-L42: other `key: value` pairs outside quotes (a pasted config, table or log), the route keys aside.
    static func pastedConfig(_ text: String, besides speed: [NSRange]) -> Bool {
        let ns = text as NSString, quoted = quotedRanges(text)
        let routeKeys: Set<String> = ["model", "effort", "reasoning", "모델", "리즈닝", "추론", "provider"]
        // ICU reads "[=" as the start of an equivalence class: the separators are written as alternations.
        let pair = #"(?<![a-z0-9_가-힣-])([a-z가-힣_][a-z0-9가-힣_-]{0,30})\s*(?:=|:)\s*(?!\s|/|=|:)\S"#
        return (regex(pair)?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []).contains { match in
            !inside(match.range, quoted) && !speed.contains { NSIntersectionRange($0, match.range).length > 0 } &&
                !routeKeys.contains(ns.substring(with: match.range(at: 1)).lowercased())
        }
    }

    // MARK: Reading

    /// The classes of the tier lexemes in `text` outside quotes and code, in order (no assignment value).
    public static func lexemes(_ text: String) -> [LexemeClass] {
        occurrences(text.precomposedStringWithCanonicalMapping).map(\.lexeme)
    }

    public static func read(_ request: String, knownModelIDs: Set<String>) -> Reading {
        read(request, knownModelIDs: knownModelIDs, heldCoupling: true)
    }

    // 8T-L50(d): one memo for a held read and its composed examples.
    // Byte identity matters for raw substrings and speed cut offsets.
    final class HeldSpeedMemo: @unchecked Sendable {
        private struct Key: Hashable {
            let raw: Data
            let known: Set<String>
            var originalSegment = false
        }
        private let lock = NSRecursiveLock()  // liveReading can share its fresh segment with RetryEdit
        private var installed: [Key: String] = [:]
        private var live: [Key: Reading] = [:]
        private var segments: [Key: Segment] = [:]

        func installedText(_ request: String, known: Set<String>, originalSegment: Bool) -> String {
            lock.lock(); defer { lock.unlock() }
            let key = Key(raw: Data(request.utf8), known: known, originalSegment: originalSegment)
            if let hit = installed[key] { return hit }
            let value = ServiceTierIntent.installedSpeedFreeText(request, knownModelIDs: known, originalSegment: originalSegment)
            installed[key] = value
            return value
        }

        func liveReading(_ request: String, known: Set<String>) -> Reading {
            lock.lock(); defer { lock.unlock() }
            let key = Key(raw: Data(request.utf8), known: known)
            if let hit = live[key] { return hit }
            let value = ServiceTierIntent.read(request, knownModelIDs: known, heldCoupling: true,
                                               freshAnalysis: { self.liveSegment($0, known: known) })
            live[key] = value
            return value
        }

        func liveSegment(_ text: String, known: Set<String>) -> Segment {
            lock.lock(); defer { lock.unlock() }
            let key = Key(raw: Data(text.utf8), known: known)
            if let hit = segments[key] { return hit }
            let value = ServiceTierIntent.analyze(text, correction: false, knownModelIDs: known)
            segments[key] = value
            return value
        }
    }

    // 8T-L43(a): reference text for the effort ceiling only. Do not feed
    // this rewrite back into the 8t speed reader or its 8T-L23 coupling.
    package static func installedSpeedFreeText(_ request: String, knownModelIDs: Set<String>, originalSegment: Bool) -> String {
        read(request, knownModelIDs: knownModelIDs, heldCoupling: false,
             splitContinuation: !originalSegment).intentText
    }

    private static func read(_ request: String, knownModelIDs: Set<String>,
                             heldCoupling: Bool, splitContinuation: Bool = true,
                             freshAnalysis: ((String) -> Segment)? = nil) -> Reading {
        let nfc = request.precomposedStringWithCanonicalMapping
        // Identity: no tier lexeme and no assignment anywhere (headers included) is the request byte for byte.
        guard !occurrences(nfc).isEmpty || !assignments(nfc).isEmpty else {
            return Reading(tier: nil, intentText: request, refusal: nil)
        }
        var results: [(Segment, Bool)] = []   // latest first; Bool: a correction segment
        func walk(_ text: String, depth: Int) -> String {
            if splitContinuation, depth < 8, let parts = ExecutionSteering.continuationParts(text) {
                let correction = analyze(parts.correction, correction: true, knownModelIDs: knownModelIDs, heldCoupling: heldCoupling)
                results.append((correction, true))
                let original = walk(parts.original, depth: depth + 1)
                return correction.text == parts.correction && original == parts.original
                    ? text : ExecutionSteering.continuation(original: original, correction: correction.text)
            }
            let segment = freshAnalysis?(text) ?? analyze(text, correction: false, knownModelIDs: knownModelIDs, heldCoupling: heldCoupling)
            results.append((segment, false))
            return segment.text
        }
        let rewritten = walk(nfc, depth: 0)
        /// Release 8f (S8F-L20): the speed standing in the thread before segment `index` (the segments older than it):
        /// the newest set or clear, nil when a newer one names a model or provider (L-5) or none sets one; "refused" when
        /// an older segment is itself a refusal.
        func standing(before index: Int) -> String? {
            for (segment, correction) in results[(index + 1)...] {
                switch segment.decision {
                case .refuse: return "refused"
                case .set(let value): return value
                case .clear(let value): return value
                case .unread, .silent:
                    if correction && namesModelOrProvider(segment.text, knownModelIDs: knownModelIDs) { return nil }
                }
            }
            return nil
        }
        var tier: String?
        decide: for (index, (segment, correction)) in results.enumerated() {
            switch segment.decision {
            case .refuse(let refusal): return Reading(tier: nil, intentText: request, refusal: refusal)
            case .set(let value): tier = value; break decide
            case .clear(let value): tier = value; break decide
            case .unread where correction:
                // Release 8f (S8F-L12, S8F-L20): a correction whose speed words are all unread is a mention and runs as
                // if they were not there only while the standing speed is none or Standard; on a Fast or Ultrafast thread
                // (or after a refused one) it is refused with T4 as in 7b: unsure must never keep the costly speed on.
                if let before = standing(before: index), before != standard {
                    return Reading(tier: nil, intentText: request, refusal: .unclearCorrection)
                }
                if namesModelOrProvider(segment.text, knownModelIDs: knownModelIDs) { tier = nil; break decide }
            case .silent where correction && hiddenSpeedWord(segment.text):
                // Release 8f (S8F-L28, review B SF-3): a speed stem the reader cannot read (glued to a particle, or quoted) in a
                // correction never leaves Fast or Ultrafast on: refused with T4 as S8F-L20 does for an unread speed word.
                if let before = standing(before: index), before == fast || before == ultrafast {
                    return Reading(tier: nil, intentText: request, refusal: .unclearCorrection)
                }
                if namesModelOrProvider(segment.text, knownModelIDs: knownModelIDs) { tier = nil; break decide }
            case .unread, .silent:
                // L-5 (S7-L11): a newer segment that names a model or a provider and no speed clears it.
                if correction && namesModelOrProvider(segment.text, knownModelIDs: knownModelIDs) { tier = nil; break decide }
            }
        }
        // S7-L19 (lead, 2026-12-04): the reader's own inquiry rule follows 8e. When the request without its speed words
        // names a model or a provider and the v2 reader binds none of them (8e reads a status question there, or the
        // 8b net holds the name), the speed phrase is left alone: a speed never selects on a status question.
        if tier != nil, asksToBeTold(rewritten), !ModelCorrection.routingWords(rewritten, knownModelIDs: knownModelIDs).isEmpty {
            let v2 = RoutingIntent.parseV2(rewritten, knownModelIDs: knownModelIDs)
            if v2.exactModel == nil, v2.modelFamily == nil, v2.allowedSurfaces.isEmpty {
                return Reading(tier: nil, intentText: request, refusal: nil)
            }
        }
        return Reading(tier: tier, intentText: rewritten == nfc ? request : rewritten, refusal: nil)
    }

    /// The T1-T5 sentences (design §3.7; T5 as S7-L5 words it).
    public static func message(_ refusal: Refusal, korean: Bool) -> String {
        switch (refusal, korean) {
        case (.conditional, true):
            return "Fast·Ultrafast는 \"가능하면\"처럼 조건을 붙여서는 고를 수 없어서 아무 모델도 실행하지 않았어. 쓰려면 \"패스트 모드로\"처럼 그대로 말해 줘."
        case (.conditional, false):
            return "Fast and Ultrafast cannot be chosen with a condition such as \"if available\", so no model was run. To use one, name it plainly at the start, for example \"In fast mode, …\"."
        case (.twoTiers, true):
            return "속도를 Fast와 Ultrafast 두 가지로 말해서 어느 쪽인지 정할 수 없었어. 아무 모델도 실행하지 않았어. 하나만 말해 줘."
        case (.twoTiers, false):
            return "Both Fast and Ultrafast were named, so no model was run. Name one."
        case (.twoTiersStandardFast, true):
            return "속도를 Standard와 Fast 두 가지로 말해서 어느 쪽인지 정할 수 없었어. 아무 모델도 실행하지 않았어. 하나만 말해 줘."
        case (.twoTiersStandardFast, false):
            return "Both Standard and Fast were named, so no model was run. Name one."
        case (.twoTiersStandardUltrafast, true):
            return "속도를 Standard와 Ultrafast 두 가지로 말해서 어느 쪽인지 정할 수 없었어. 아무 모델도 실행하지 않았어. 하나만 말해 줘."
        case (.twoTiersStandardUltrafast, false):
            return "Both Standard and Ultrafast were named, so no model was run. Name one."
        case (.threeTiers, true):
            return "속도를 Standard, Fast, Ultrafast 세 가지로 말해서 어느 쪽인지 정할 수 없었어. 아무 모델도 실행하지 않았어. 하나만 말해 줘."
        case (.threeTiers, false):
            return "Standard, Fast and Ultrafast were all named, so no model was run. Name one."
        case (.ultraFastAfterModel, true):
            return "\"울트라 패스트\"가 Ultrafast인지, 리즈닝 Ultra에 Fast인지 정할 수 없어서 아무 모델도 실행하지 않았어. Ultrafast면 \"울트라패스트\"로 붙여서, 아니면 \"리즈닝 울트라, 패스트 모드\"로 말해 줘."
        case (.ultraFastAfterModel, false):
            return "\"ultra fast\" after a model can mean Ultrafast, or Ultra reasoning with Fast, so no model was run. Say \"ultrafast\" as one word, or \"ultra reasoning, in fast mode\"."
        case (.unclearCorrection, true):
            return "이 수정에서 Fast·Ultrafast를 어떻게 하라는 건지 확실하지 않아서 아무 모델도 실행하지 않았어. \"패스트 모드로 다시\"나 \"패스트 모드 빼고 다시\"처럼 말해 줘."
        case (.unclearCorrection, false):
            return "It is not clear what this correction asks about Fast or Ultrafast, so no model was run. Say, for example, \"again in fast mode\" or \"again without fast mode\"."
        case (.standingSwitch, true):
            return "OS-1에는 Fast·Ultrafast를 켜 두는 설정이 따로 없어. 속도를 말하지 않은 Codex 실행은 Codex 기본 설정을 따르고, 요청에서 말한 때만 그 속도로 돌려. 아무 모델도 실행하지 않았어. 이번 요청에 쓰려면 \"패스트 모드로 …\"라고 보내 줘."
        case (.standingSwitch, false):
            return "OS-1 has no standing Fast or Ultrafast switch. A Codex run that names no speed follows the Codex default, and a named speed applies only to the request that names it. No model was run. To use it now, start the request with \"In fast mode, …\"."
        case (.standingSwitchOff, true):
            return "OS-1에는 Fast·Ultrafast를 켜 두는 설정이 따로 없어. 속도를 말하지 않은 Codex 실행은 Codex 기본 설정을 따르고, 요청에서 말한 때만 그 속도로 돌려. 아무 모델도 실행하지 않았어. 이번 요청에 쓰려면 \"패스트 모드 말고 …\"라고 보내 줘."
        case (.standingSwitchOff, false):
            return "OS-1 has no standing Fast or Ultrafast switch. A Codex run that names no speed follows the Codex default, and a named speed applies only to the request that names it. No model was run. To use it now, start the request with \"Not in fast mode, …\"."
        }
    }

    // MARK: Segments

    enum Decision: Equatable {
        /// No tier lexeme and no assignment.
        case silent
        /// A tier lexeme that no shape consumed (the text keeps it).
        case unread
        case set(String)
        /// A negated tier: "default" for Fast, nil for Ultrafast (S7-L2).
        case clear(String?)
        case refuse(Refusal)
    }
    struct Segment { var decision: Decision; var text: String; var removed: [NSRange] = [] }
    struct Occurrence { var lexeme: LexemeClass; var range: NSRange }

    /// Lead decision S7-L25 (P2-Q9): every pattern is compiled once. The model token is part of the pattern text,
    /// so the cache key (the pattern) holds the known model ids; a full cache is emptied, never consulted stale.
    /// NSRegularExpression is immutable and safe to match from several threads.
    static func regex(_ pattern: String) -> NSRegularExpression? {
        regexCacheLock.lock(); defer { regexCacheLock.unlock() }
        if let cached = regexCache[pattern] { return cached }
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        if regexCache.count >= 4096 { regexCache.removeAll(keepingCapacity: true) }
        regexCache[pattern] = compiled
        return compiled
    }
    nonisolated(unsafe) private static var regexCache: [String: NSRegularExpression] = [:]
    private static let regexCacheLock = NSLock()
    static func firstMatch(_ pattern: String, in text: String) -> NSTextCheckingResult? {
        regex(pattern)?.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
    static func matches(_ text: String, _ pattern: String) -> Bool { firstMatch(pattern, in: text) != nil }

    /// Release 8f (S8F-L28): a speed stem the lexicon does not read: a Korean stem glued to a particle ("울트라패스트는",
    /// "패스트를", "fast는"), never inside a longer word ("패스트푸드", "breakfast"), or a quoted speed name (S8F-L32).
    /// Release 8f (S8F-L30 R3-2): also the locative and comparative particles (에서, 에선, 에서는, 에, 엔, 에는, 하고, 보다,
    /// 처럼) and a polite 요 after the particle ("패스트는요").
    static let speedParticleList = #"는|은|를|을|가|이|도|만|말고|빼고|없이|랑|이랑|와|과|의|까지|부터|조차|마저|라도|이나|나|에서는|에서|에선|에는|에|엔|하고|보다|처럼"#
    /// Release 8f (S8F-L31 R4-2): a compound particle (one more after the first: "패스트만은", "패스트까지는").
    static let speedParticle = "(?:" + speedParticleList + ")(?:" + speedParticleList + #")?요?(?![가-힣])"#
    /// Release 8f (R3-2, review R2 N-5): a Standard stem has no positive lexeme (only `speed: standard`), so "스탠다드로 다시 해줘"
    /// ran at Fast on a Fast thread: an unread Standard stem glued to a particle (로 and 으로 included) is hidden too.
    static let standardParticle = "(?:으로|로|" + speedParticleList + ")(?:" + speedParticleList + #")?요?(?![가-힣])"#
    /// Release 8f (R4-2): a Standard stem inside quotes or code, or right before a closing quote and a particle
    /// ("\"standard\"로", "'스탠다드'로", "`standard`").
    static let standardStem = #"(?:(?<![가-힣])(?:스탠다드|스탠더드)|(?<![a-z0-9_\-/.])standard(?![a-z0-9_]))"#
    static let quotedStandard = standardStem + #"(?:\s?모드)?["'”’」』`]+\s*"# + standardParticle + "|" +
        hangulBefore + "(?:" + koUltraJoined + "|" + koUltraSpaced + "|" + koFast + #")(?:\s?모드)?["'”’」』`]+\s*"# + speedParticle + "|" +
        latinBefore + #"(?:ultra[\s\-]?)?fast(?:\s?mode)?["'”’」』`]+\s*"# + speedParticle
    /// Release 8f (S8F-L32): a quoted or code range is a hidden speed word only when, trimmed, it is exactly one speed name
    /// (a speed lexeme or a Standard stem), optionally followed by 모드 / mode / 속도 / speed; quoted content with other
    /// words ("standard library", "fast path") is not.
    static let quotedSpeedName = #"^(?:울트라\s*패스트|울트라\s*페스트|울트라\s*파스트|얼트라\s*패스트|패스트|페스트|파스트|ultra[\s\-]?fast|fast|priority|스탠다드|스탠더드|standard)(?:\s*(?:모드|mode|속도|speed))?$"#
    static let gluedSpeed = hangulBefore + "(?:" + koUltraJoined + "|" + koUltraSpaced + "|" + koFast + ")" + speedParticle + "|" +
        latinBefore + #"(?:ultra[\s\-]?)?fast"# + speedParticle + "|" +
        hangulBefore + #"(?:스탠다드|스탠더드)(?:\s?모드)?"# + standardParticle + "|" + latinBefore + #"standard(?:\s?모드)?"# + standardParticle
    /// Release 8f (S8F-L33, R5c, R5d): hidden iff (1) some OUTERMOST range of `quotedRanges` is a speed name by its own
    /// delimiters (UTF-16 offsets, strict), or (2) some `gluedSpeed` or `quotedStandard` match (every match) touches no
    /// CONTENT span of `contentSpans` (code first; a span that is a name by the lenient test is not content). Straight
    /// single quotes open no span. Subtractive: hidden here implies hidden at ce84f5c8 for every text.
    static func hiddenSpeedWord(_ text: String) -> Bool {
        let ns = text as NSString, whole = NSRange(location: 0, length: ns.length), quoted = quotedRanges(text)
        let outer = quoted.filter { range in !quoted.contains { $0 != range && NSEqualRanges(NSUnionRange($0, range), $0) } }
        if outer.contains(where: { spanIsSpeedName(ns, $0) }) { return true }
        let content = contentSpans(text).filter { !spanIsSpeedName(ns, $0, lenient: true) }
        for pattern in [gluedSpeed, quotedStandard] {
            for match in regex(pattern)?.matches(in: text, range: whole) ?? [] where !inside(match.range, content) { return true }
        }
        return false
    }
    /// Release 8f (R5d-1): the span without its own delimiters, removed by UTF-16 offset (three backticks on each side for a
    /// fence, otherwise one unit on each side), trimmed of whitespace and line breaks, is exactly a speed name; every content
    /// scalar stays. R5d-3 (`lenient`, the exemption only): format characters (Cf) and nonspacing or enclosing marks (Mn, Me)
    /// are removed from the inner text first.
    static func spanIsSpeedName(_ ns: NSString, _ range: NSRange, lenient: Bool = false) -> Bool {
        guard range.length >= 2, NSMaxRange(range) <= ns.length else { return false }
        let tick: unichar = 0x60
        let fence = range.length >= 6 && (0..<3).allSatisfy { ns.character(at: range.location + $0) == tick &&
            ns.character(at: NSMaxRange(range) - 1 - $0) == tick }
        let d = fence ? 3 : 1
        var inner = ns.substring(with: NSRange(location: range.location + d, length: range.length - 2 * d))
        if lenient {
            var scalars = String.UnicodeScalarView()
            for scalar in inner.unicodeScalars where ![.format, .nonspacingMark, .enclosingMark].contains(scalar.properties.generalCategory) {
                scalars.append(scalar)
            }
            inner = String(scalars)
        }
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        return regex(quotedSpeedName)?.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil
    }
    /// Release 8f (R5d-2): the spans of the content exemption with CODE PRECEDENCE: the code ranges (fences, then inline code
    /// not inside a fence), then the prose quotes searched in a copy of the text whose code units (line breaks aside) are
    /// spaces, so a quote character inside code neither opens nor closes a prose quote. `quotedRanges` is unchanged.
    static func contentSpans(_ text: String) -> [NSRange] {
        let ns = text as NSString, whole = NSRange(location: 0, length: ns.length)
        let fences = regex(#"```[\s\S]*?```"#)?.matches(in: text, range: whole).map(\.range) ?? []
        let inline = (regex(#"`[^`\n]*`"#)?.matches(in: text, range: whole).map(\.range) ?? []).filter { !inside($0, fences) }
        let code = fences + inline
        var units = Array(text.utf16)
        for range in code {
            for index in range.location..<NSMaxRange(range) where units[index] != 0x0A { units[index] = 0x20 }
        }
        let blanked = String(decoding: units, as: UTF16.self)
        let prose = [#"\"[^\"\n]*\""#, #"“[^”\n]*”"#, #"‘[^’\n]*’"#, #"「[^」\n]*」"#, #"『[^』\n]*』"#]
            .flatMap { regex($0)?.matches(in: blanked, range: NSRange(location: 0, length: (blanked as NSString).length)).map(\.range) ?? [] }
        return code + prose
    }
    /// Quoted text and code (the quote forms of `RoutingIntent`'s v2 reader, without the single quote).
    static func quotedRanges(_ text: String) -> [NSRange] {
        let ns = text as NSString
        return [#"```[\s\S]*?```"#, #"`[^`\n]*`"#, #"\"[^\"\n]*\""#, #"“[^”\n]*”"#, #"‘[^’\n]*’"#, #"「[^」\n]*」"#, #"『[^』\n]*』"#]
            .flatMap { regex($0)?.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range) ?? [] }
    }
    static func inside(_ range: NSRange, _ spans: [NSRange]) -> Bool {
        spans.contains { NSIntersectionRange($0, range).length > 0 }
    }

    static func occurrences(_ text: String) -> [Occurrence] {
        let ns = text as NSString, quoted = quotedRanges(text)
        var found: [Occurrence] = []
        for (lexeme, pattern) in lexicon {
            for match in regex(pattern)?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
            where !inside(match.range, quoted) && !found.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }) {
                found.append(Occurrence(lexeme: lexeme, range: match.range))
            }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }
    static func assignments(_ text: String) -> [(range: NSRange, value: String)] {
        let ns = text as NSString, quoted = quotedRanges(text)
        return (regex(assignment)?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [])
            .filter { !inside($0.range, quoted) }
            .map { ($0.range, ns.substring(with: $0.range(at: 1)).lowercased()) }
    }

    static func assignedTier(_ value: String) -> String {
        switch value {
        case "ultrafast", "ultra-fast", "울트라패스트": return ultrafast
        case "priority", "fast", "패스트": return fast
        default: return standard
        }
    }

    /// One segment: what it decides and its text with every consumed phrase removed.
    static func analyze(_ text: String, correction: Bool, knownModelIDs: Set<String>) -> Segment {
        analyze(text, correction: correction, knownModelIDs: knownModelIDs, heldCoupling: true)
    }

    private static func analyze(_ text: String, correction: Bool, knownModelIDs: Set<String>,
                                heldCoupling: Bool) -> Segment {
        let ns = text as NSString
        // 8T-L54(c): eligibility belongs to the segment before the tier
        // word is removed. Corrections always use installed S1/T3.
        var holdsName: Bool?
        func bindsModel(_ without: String) -> Bool {
            if heldCoupling && !correction {
                if holdsName == nil {
                    let scan = RCCNativeCatalogBuilder.heldNameScan(text, known: knownModelIDs)
                    holdsName = scan?.names.contains(where: { !$0.suffixForm }) ?? false
                }
                if holdsName == true { return modelBinds(without, knownModelIDs: knownModelIDs) }
            }
            return installedModelBinds(without, knownModelIDs: knownModelIDs)
        }
        // S7-L42 (release 7b): an assignment selects only at the head of the request (only setting words before it, a
        // clause end after it) and never among other `key: value` pairs; any other assignment is masked (its value
        // is no lexeme either).
        let every = assignments(text)
        let pasted = pastedConfig(text, besides: every.map(\.range))
        var assigned: [(range: NSRange, value: String)] = [], masked: [NSRange] = []
        for assignment in every {
            let before = remove(assigned.map { phraseRange($0.range, in: ns) }, from: ns.substring(to: assignment.range.location))
            let after = ns.substring(from: NSMaxRange(assignment.range))
            if !pasted, matches(before, allowedBefore(knownModelIDs)), matches(after, #"^\s*(?:$|[,;\n]|[.!](?=\s|$))"#) {
                assigned.append(assignment)
            } else { masked.append(assignment.range) }
        }
        let skip = assigned.map(\.range) + masked
        let found = occurrences(text).filter { occurrence in !skip.contains { NSIntersectionRange($0, occurrence.range).length > 0 } }
        guard !found.isEmpty || !assigned.isEmpty else { return Segment(decision: .silent, text: text) }
        // T5: a standing switch (S7-L39: only in a setting clause addressed to the route).
        if let refusal = standingSwitch(text, found, knownModelIDs: knownModelIDs) { return Segment(decision: .refuse(refusal), text: text) }

        var sets: [String] = [], clears: [String?] = [], removals: [NSRange] = [], unread = 0
        var conditional = false
        for (range, value) in assigned {
            sets.append(assignedTier(value)); removals.append(phraseRange(range, in: ns))
            if matches(sentencePrefix(to: range.location, in: ns), conditionalWords) { conditional = true }
        }
        let model = modelToken(knownModelIDs)
        let modelBeforeSpeed = "(?:" + model + #")(?:\s+"# + effortWord + #")?\s+$"#
        // Index ICU whitespace runs once. The family grammar has at most four
        // internal gaps (product, version, Daybreak Blue, trailing version);
        // literal IDs can have more. Effort plus the final separator add at
        // most three. Leave one earlier gap for the model's left lookbehind.
        // Do not cap bytes or break on newlines inside a valid S1 suffix.
        let spaceRuns = regex(#"\s++"#)
        let idGaps = knownModelIDs.map {
            spaceRuns?.numberOfMatches(in: $0, range: NSRange(location: 0, length: $0.utf16.count)) ?? 0
        }.max() ?? 0
        let suffixGaps = max(4, idGaps) + 3
        let gaps = spaceRuns?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        var gapIndex = 0
        for occurrence in found {
            let location = occurrence.range.location
            while gapIndex < gaps.count && gaps[gapIndex].range.location < location { gapIndex += 1 }
            let afterModel: Bool
            if gapIndex > 0 && NSMaxRange(gaps[gapIndex - 1].range) == location {
                let start = gapIndex > suffixGaps ? gaps[gapIndex - suffixGaps - 1].range.location : 0
                let suffix = ns.substring(with: NSRange(location: start, length: location - start))
                afterModel = firstMatch(modelBeforeSpeed, in: suffix) != nil
            } else {
                afterModel = false
            }
            // Bare Fast has no negation or S2 route; outside S1 its spelling
            // is unread regardless of its sentence, so do not copy a long log.
            if occurrence.lexeme == .fastWord && !afterModel { unread += 1; continue }
            let isUltra = occurrence.lexeme == .ultrafast || occurrence.lexeme == .ultrafastSpaced
            // N-3 (release 7b): a condition counts only in the phrase's own sentence.
            let ownSentence = sentencePrefix(to: occurrence.range.location, in: ns)
            // A negated tier is consumed (S7-L2): Fast reads "default", Ultrafast clears to none. S7-L41: only as the
            // segment's own leading setting clause; a negated mention elsewhere is left alone.
            if occurrence.lexeme != .fastWord, let negation = negationRange(occurrence.range, in: ns) {
                if negationLeads(negation, in: ns, before: removals, knownModelIDs: knownModelIDs, standing: false) {
                    clears.append(isUltra ? nil : standard); removals.append(phraseRange(negation, in: ns))
                } else { unread += 1 }
                continue
            }
            if occurrence.lexeme == .ultrafastSpaced && afterModel {
                // N-2 (release 7b): T3 only where the model binds without the phrase; else the words are left alone.
                let without = ns.replacingCharacters(in: s1Range(occurrence.range, in: ns), with: "")
                if bindsModel(without) { return Segment(decision: .refuse(.ultraFastAfterModel), text: text) }
                unread += 1; continue
            }
            if speedQuestion(occurrence.range, in: ns) { unread += 1; continue }
            let tier = isUltra ? ultrafast : fast
            // S1: directly after a model; selects only where that model binds without the tier word.
            if afterModel && occurrence.lexeme != .ultrafastSpaced {
                let removal = s1Range(occurrence.range, in: ns)
                let without = ns.replacingCharacters(in: removal, with: "")
                if bindsModel(without) {
                    sets.append(tier); removals.append(removal)
                    if matches(ownSentence, conditionalWords) { conditional = true }
                } else { unread += 1 }
                continue
            }
            // S2: a mode phrase (UF or FM; never bare Fast, S7-L12) heading its clause, in a setting clause (S7-L40).
            // Phrases consumed earlier in the segment ("패스트 모드 말고 …") do not stand before it.
            let prefix = ns.substring(to: occurrence.range.location)
            let suffix = ns.substring(from: NSMaxRange(occurrence.range))
            let effectivePrefix = remove(removals.filter { NSMaxRange($0) <= occurrence.range.location }, from: prefix)
            if occurrence.lexeme != .fastWord, let phrase = s2Range(occurrence.range, prefix: effectivePrefix, suffix: suffix, in: ns, knownModelIDs: knownModelIDs) {
                sets.append(tier); removals.append(phrase)
                if matches(ownSentence, conditionalWords) { conditional = true }
                continue
            }
            unread += 1
        }
        let named = Set(sets)
        if named.count > 1 {
            let refusal: Refusal = named.count == 3 ? .threeTiers : !named.contains(standard) ? .twoTiers
                : named.contains(ultrafast) ? .twoTiersStandardUltrafast : .twoTiersStandardFast
            return Segment(decision: .refuse(refusal), text: text)
        }
        if conditional && !sets.isEmpty { return Segment(decision: .refuse(.conditional), text: text) }
        let rewritten = remove(removals, from: text)
        let decision: Decision = sets.first.map { .set($0) } ?? (clears.isEmpty ? .unread : .clear(clears.contains { $0 == standard } ? standard : nil))
        if correction {
            // §3.6: in a correction every tier lexeme must be consumed, and the rest must be a 6b template or only
            // the correction marker and fillers (6c's rule: refuse when a reading is unsure).
            if unread > 0 {
                // Release 8f (S8F-L12, S7-L38): a correction whose tier words only mention a speed (none sets or clears
                // it) runs as if they were not there: the thread's speed stands (or L-5 clears it). T4 stays for a
                // correction that sets or clears a speed beside words it cannot read.
                if sets.isEmpty && clears.isEmpty { return Segment(decision: .unread, text: text) }
                return Segment(decision: .refuse(.unclearCorrection), text: text)
            }
            if case .unread = decision {} else if !correctionRestReadable(rewritten, knownModelIDs: knownModelIDs) {
                return Segment(decision: .refuse(.unclearCorrection), text: text)
            }
        }
        return Segment(decision: decision, text: rewritten, removed: removals)
    }

    /// T5 (S7-L5, S7-L39): a standing switch addressed to the route. Either the sentence is the switch alone (with
    /// fillers and standing words: "패스트 모드 켜줘", "앞으로 패스트 모드 켜 둬", "turn on fast mode", "enable ultrafast"),
    /// or a standing word stands in the setting clause of a speed phrase that would select ("앞으로 패스트 모드로 해줘",
    /// "always use fast mode", "항상 패스트로", "from now on without fast mode"). A question, a description or a mere
    /// co-occurrence in one request never refuses.
    static func standingSwitch(_ text: String, _ found: [Occurrence], knownModelIDs: Set<String>) -> Refusal? {
        let ns = text as NSString
        let quiet = #"(?:[\s,.!~。…]|좀|그냥|이제|지금|(?<![a-z])(?:please|just|now|ok|okay)(?![a-z])|"# + standingWords + ")*"
        // Necessary cues for a bare Fast standing switch. The full switch
        // and sentence predicates still decide if a cue is actually present.
        let switchVerb = #"켜|꺼|turn|switch|toggle|enable|disable|\s(?:on|off)(?![a-z])"#
        let hasSwitchVerb = matches(text, switchVerb)
        var marks: [NSTextCheckingResult]?
        var beforeMark = 0, afterMark = 0
        var cached = (range: NSRange(location: NSNotFound, length: 0), text: "", hasSwitchVerb: false)
        for occurrence in found {
            let location = occurrence.range.location, after = NSMaxRange(occurrence.range)
            let hasParticle = after < ns.length && (ns.character(at: after) == 0xB85C || ns.character(at: after) == 0xC73C)
            if occurrence.lexeme == .fastWord && !hasSwitchVerb && !hasParticle { continue }
            if marks == nil {
                marks = regex(sentenceEnd)?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
            }
            let ends = marks ?? []
            // Speed occurrences are ordered. The old sliced prefix also
            // treated an end mark touching the lexeme as an end ($), even
            // when no whitespace follows it in the full text.
            while beforeMark < ends.count && ends[beforeMark].range.location < location { beforeMark += 1 }
            while afterMark < ends.count && ends[afterMark].range.location < after { afterMark += 1 }
            var start = beforeMark == 0 ? 0 : NSMaxRange(ends[beforeMark - 1].range)
            if location > 0 {
                switch ns.character(at: location - 1) {
                case 0x2E, 0x21, 0x3F, 0x0A: start = location
                default: break
                }
            }
            let stop = afterMark < ends.count ? NSMaxRange(ends[afterMark].range) : ns.length
            let window = NSRange(location: start, length: stop - start)
            if cached.range != window {
                let sentence = ns.substring(with: window)
                cached = (window, sentence, hasSwitchVerb && matches(sentence, switchVerb))
            }
            if occurrence.lexeme == .fastWord && !cached.hasSwitchVerb && !hasParticle { continue }
            let sentence = cached.text
            if matches(sentence, #"\?"#) { continue }
            let lexeme = "(?:" + NSRegularExpression.escapedPattern(for: ns.substring(with: occurrence.range)) + ")"
            let koSwitch = "^" + quiet + lexeme + #"\s*+(?:을|를)?\s*(켜|꺼)\s*(?:줘|주세요|놔|놔\s*줘|둬|둬\s*줘|두세요)?"# + quiet + "$"
            let enSwitch = "^" + quiet + #"(?:(?<![a-z])(?:turn|switch|toggle)\s+(on|off)\s+(?:the\s+)?"# + lexeme +
                #"|(?<![a-z])(enable|disable)\s+(?:the\s+)?"# + lexeme + "|" + lexeme + #"\s+(on|off))(?![a-z])"# + quiet + "$"
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = firstMatch(koSwitch, in: trimmed) ?? firstMatch(enSwitch, in: trimmed) {
                let words = (1..<match.numberOfRanges).compactMap { index -> String? in
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? nil : (trimmed as NSString).substring(with: range).lowercased()
                }
                return words.contains { ["꺼", "off", "disable"].contains($0) } ? .standingSwitchOff : .standingSwitch
            }
            if occurrence.lexeme == .fastWord && !hasParticle { continue }
            let own = ns.substring(with: NSRange(location: start, length: location - start))
            if occurrence.lexeme != .fastWord, let negation = negationRange(occurrence.range, in: ns) {
                if negationLeads(negation, in: ns, before: [], knownModelIDs: knownModelIDs, standing: true) &&
                    standingGoverns(own: sentencePrefix(to: negation.location, in: ns), rest: rest(after: NSMaxRange(negation), in: ns),
                                    knownModelIDs: knownModelIDs) { return .standingSwitchOff }
                continue
            }
            var end: Int?
            if occurrence.lexeme != .fastWord {
                end = s2Range(occurrence.range, prefix: ns.substring(to: location), suffix: ns.substring(from: after), in: ns,
                              knownModelIDs: knownModelIDs, standing: true).map { NSMaxRange($0) }
            } else if let particle = firstMatch(#"^(?:으로|로)"#, in: ns.substring(from: NSMaxRange(occurrence.range))),
                      matches(own, allowedBefore(knownModelIDs, standing: true)),
                      restKind(rest(after: NSMaxRange(occurrence.range) + particle.range.length, in: ns),
                               knownModelIDs: knownModelIDs, standing: true) != .other {
                end = NSMaxRange(occurrence.range) + particle.range.length   // "항상 패스트로"
            }
            if let end, standingGoverns(own: own, rest: rest(after: end, in: ns), knownModelIDs: knownModelIDs) {
                return .standingSwitch
            }
        }
        return nil
    }
    /// A standing word in the setting words before the phrase, or after it when nothing but setting words and a bare
    /// route verb follow ("use fast mode from now on").
    static func standingGoverns(own: String, rest: String, knownModelIDs: Set<String>) -> Bool {
        if matches(own, standingWords) { return true }
        return matches(rest, standingWords) && [.empty, .bareVerb].contains(restKind(rest, knownModelIDs: knownModelIDs, standing: true))
    }

    /// The negation around a FM/UF occurrence: Korean after ("패스트 모드 말고", "패스트 모드는 쓰지 마"), English
    /// before ("not in fast mode", "without fast mode", "no fast mode"). Release 7b: "없이도" and other words that
    /// go on in Hangul are no negation of the route.
    static func negationRange(_ range: NSRange, in ns: NSString) -> NSRange? {
        let suffix = ns.substring(from: NSMaxRange(range))
        if let after = firstMatch(#"^\s*+(?:는|은|를|을)?\s*(?:말고|빼고|없이|쓰지\s*마(?:세요|요|라)?|안\s*써(?:도\s*돼)?)(?![가-힣])"#, in: suffix) {
            return NSRange(location: range.location, length: range.length + after.range.length)
        }
        let prefix = ns.substring(to: range.location)
        if let before = firstMatch(#"(?<![a-z])(?:not\s+in|not\s+with|without|no)\s+(?:the\s+)?$"#, in: prefix) {
            return NSRange(location: before.range.location, length: range.location + range.length - before.range.location)
        }
        return nil
    }
    /// S7-L41: a negated phrase clears only as the segment's own leading setting clause: only setting words before it
    /// (phrases consumed earlier aside), and a setting or a directive after it that is no alternative object
    /// ("패스트 모드 말고 다른 방법 찾아줘" asks for another method).
    static func negationLeads(_ negation: NSRange, in ns: NSString, before removals: [NSRange], knownModelIDs: Set<String>,
                              standing: Bool) -> Bool {
        let head = remove(removals.filter { NSMaxRange($0) <= negation.location }, from: ns.substring(to: negation.location))
        guard matches(head, allowedBefore(knownModelIDs, standing: standing)) else { return false }
        let after = rest(after: NSMaxRange(negation), in: ns)
        if matches(after, #"^[\s,:;]*(?:다른|딴|(?<![a-z])(?:other|another|alternative|anything|something)(?![a-z]))"#) { return false }
        return restKind(after, knownModelIDs: knownModelIDs, standing: standing) != .other
    }

    private static let sentenceEnd = #"[.!?\n](?=\s|$)"#

    static func speedQuestion(_ range: NSRange, in ns: NSString) -> Bool {
        matches(sentence(of: range, in: ns), #"\?"#)
    }

    /// The sentence that holds `range` (between `.`, `!`, `?` and newlines), with its own end mark.
    static func sentence(of range: NSRange, in ns: NSString) -> String {
        let end = sentenceEnd
        let prefix = ns.substring(to: range.location)
        let start = (regex(end)?.matches(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)).last)
            .map { NSMaxRange($0.range) } ?? 0
        let suffix = ns.substring(from: NSMaxRange(range))
        let stop = firstMatch(end, in: suffix).map { NSMaxRange(range) + NSMaxRange($0.range) } ?? ns.length
        return ns.substring(with: NSRange(location: start, length: stop - start))
    }

    /// S1 removal: the space before the tier word and the tier word itself (its particle then attaches to the model).
    static func s1Range(_ range: NSRange, in ns: NSString) -> NSRange {
        let prefix = ns.substring(to: range.location)
        let space = (prefix.range(of: #"(?<!\s)\s++$"#, options: .regularExpression)).map { (String(prefix[$0]) as NSString).length } ?? 0
        return NSRange(location: range.location - space, length: range.length + space)
    }

    /// S2: the phrase with its own particle or preposition, when it heads its clause and its sentence is a setting
    /// clause (release 7b, S7-L40: what follows is nothing, setting words, a bare route verb or a directive; never a
    /// condition "-면" or a description). The colon form selects only after a route setting in its sentence
    /// ("gpt-6-astra ultra reasoning, fast mode: …"); a heading "fast mode: explain …" is a topic.
    static func s2Range(_ range: NSRange, prefix: String, suffix: String, in ns: NSString, knownModelIDs: Set<String>,
                        standing: Bool = false) -> NSRange? {
        var start = range.location, end = NSMaxRange(range)
        var clausePrefix = prefix
        if let clause = prefix.range(of: #"[,;:.!?\n][^,;:.!?\n]*$"#, options: .regularExpression) {
            clausePrefix = String(prefix[prefix.index(after: clause.lowerBound)...])
        }
        let korean: NSTextCheckingResult? = firstMatch(#"^(?:으로|로|(?:을|를)?\s*(?:써서|써|사용해서|사용해|이용해서|이용해))"#, in: suffix)
        let colon = firstMatch(#"^\s*:"#, in: suffix)
        let preposition = firstMatch(#"(?<![a-z])(?:use|using|with|in|on|via|switch\s+to)\s+(?:the\s+)?$"#, in: clausePrefix)
        if let korean { end += korean.range.length }
        else if let colon {
            let own = sentencePrefix(to: range.location, in: ns)
            guard matches(own, "(?:" + modelToken(knownModelIDs) + "|" + effortWord + #"|리즈닝|추론|(?<![a-z])(?:reasoning|effort|codex)(?![a-z])|코덱스)"#) else { return nil }
            end += colon.range.length
        }
        else if let preposition {
            start -= (clausePrefix as NSString).length - preposition.range.location
            clausePrefix = (clausePrefix as NSString).substring(to: preposition.range.location)
        } else { return nil }
        // Only fillers, a pronoun, settings or a conditional word before it in the clause.
        guard matches(clausePrefix, allowedBefore(knownModelIDs, standing: standing)) else { return nil }
        let rest = ns.substring(from: end)
        // Not when the next word is a verb that modifies a noun ("패스트 모드로 동작하는 서버").
        if matches(rest, #"^\s*[가-힣]+(?:하는|되는|하던|된|한|할|는|던|ㄴ)\s+[가-힣a-z0-9]"#) &&
            !matches(rest, #"^\s*(?:이|그|저|이번|다음)\s"#) { return nil }
        // After it: nothing, setting words, a bare route verb or a directive, to the end of its sentence.
        guard restKind(self.rest(after: end, in: ns), knownModelIDs: knownModelIDs, standing: standing) != .other else { return nil }
        return phraseRange(NSRange(location: start, length: end - start), in: ns)
    }

    /// A phrase with the whitespace that follows it (or, at the end of the text or before punctuation, the
    /// whitespace before it), and a separating comma when the phrase starts the text.
    static func phraseRange(_ range: NSRange, in ns: NSString) -> NSRange {
        let after = ns.substring(from: NSMaxRange(range))
        if range.location == 0, let separator = firstMatch(#"^\s*+[,;:]?\s*"#, in: after) {
            return NSRange(location: range.location, length: range.length + separator.range.length)
        }
        if let trailing = firstMatch(#"^\s+(?=\S)"#, in: after), !matches(after, #"^\s+[,;:.!?]"#) {
            return NSRange(location: range.location, length: range.length + trailing.range.length)
        }
        let before = ns.substring(to: range.location)
        let leading = (before.range(of: #"(?<!\s)\s++$"#, options: .regularExpression)).map { (String(before[$0]) as NSString).length } ?? 0
        return NSRange(location: range.location - leading, length: range.length + leading)
    }

    static func remove(_ ranges: [NSRange], from text: String) -> String {
        var result = text as NSString
        var merged: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, NSMaxRange(last) >= range.location {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else { merged.append(range) }
        }
        for range in merged.reversed() { result = result.replacingCharacters(in: range, with: "") as NSString }
        return result as String
    }

    /// Installed S1/T3 predicate (dd7fde84).
    private static func installedModelBinds(_ text: String, knownModelIDs: Set<String>) -> Bool {
        let v2 = RoutingIntent.parseV2(text, knownModelIDs: knownModelIDs)
        if v2.exactModel != nil || v2.modelFamily != nil { return true }
        let legacy = RoutingIntent.parse(text)
        return legacy.exactModel != nil || legacy.modelFamily != nil
    }

    /// S1/T3's binding condition on the sentence without the tier word.
    public static func modelBinds(_ text: String, knownModelIDs: Set<String>) -> Bool {
        let v2 = RoutingIntent.parseV2(text, knownModelIDs: knownModelIDs)
        if v2.exactModel != nil || v2.modelFamily != nil { return true }
        // 8T-L23: the installed v2-or-unblanked-legacy coupling is a ceiling.
        // Removing a held name can expose a singleton where two families cancelled.
        let unblanked = RoutingIntent.parse(text)
        guard unblanked.exactModel != nil || unblanked.modelFamily != nil else { return false }
        guard let scan = RCCNativeCatalogBuilder.heldNameScan(text, known: knownModelIDs) else { return true }
        let explained = RoutingIntent.parseV2Explained(text, knownModelIDs: knownModelIDs)
        if CorrectionReading.heldCause(explained.reason, scan, known: knownModelIDs) != nil { return true }
        let legacy = RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))
        return legacy.exactModel != nil || legacy.modelFamily != nil
    }

    /// §3.6: the rest of a correction after removal is nothing but the correction marker and fillers (and
    /// "again"), or one 6b template.
    static func correctionRestReadable(_ rest: String, knownModelIDs: Set<String>) -> Bool {
        // ModelCorrection reads lowercased text ("Actually, …").
        var remaining = ModelCorrection.strippingMarkers(rest.precomposedStringWithCanonicalMapping.lowercased())
        let fillers = #"^\s*(?:(?:다시|한\s*번\s*더|again|please|이번엔|그냥|좀)(?![a-z])\s*(?:해\s*줘|해줘|해|돌려\s*줘|돌려줘|돌려|실행해\s*줘|실행해|요)?|(?:해\s*줘|해줘|해|돌려\s*줘|돌려줘|돌려))[\s,.!~。:;…]*"#
        while let range = remaining.range(of: fillers, options: [.regularExpression, .caseInsensitive]), range.lowerBound == remaining.startIndex, !range.isEmpty {
            remaining = String(remaining[range.upperBound...])
        }
        if remaining.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty { return true }
        if case .template = ModelCorrection.readCorrection(rest, knownModelIDs: knownModelIDs) { return true }
        return false
    }

    /// S7-L19: a request that asks to be told or shown something (8e's status verbs); only such a request can be an 8e
    /// status question (a work request with a model word and no v2 binding keeps phase 1's coupling, S7-L16).
    static func asksToBeTold(_ text: String) -> Bool {
        matches(text, #"(알려\s*(줘|주세요|줄래)|보여\s*(줘|주세요|줄래)|말해\s*(줘|주세요)|확인\s*해\s*(줘|주세요)|\btell me\b|\bshow me\b)"#)
    }
    /// L-5: a correction segment that names a model or a provider. Lead decision on Q-B1 (2026-12-04): the same
    /// model-word reading `ProviderRequest.threadDirected` gives a correction segment (`ModelCorrection.routingWords`
    /// with the segment's terra readings), so the Korean family-word forms ("솔 모델로 다시") clear a named speed too.
    /// 6d's file is only called, never edited (S7-L21); a fixture group pins the equality on a model-word grid.
    static func namesModelOrProvider(_ segment: String, knownModelIDs: Set<String>) -> Bool {
        !ModelCorrection.routingWords(segment, knownModelIDs: knownModelIDs.union(ProviderRequest.terraReadings(segment))).isEmpty
    }
    /// The predicate, public for the coupling fixture.
    public static func correctionNamesModelOrProvider(_ segment: String, knownModelIDs: Set<String>) -> Bool {
        namesModelOrProvider(segment, knownModelIDs: knownModelIDs)
    }
}
