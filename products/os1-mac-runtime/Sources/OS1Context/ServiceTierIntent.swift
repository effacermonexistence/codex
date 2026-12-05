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
    static func allowedBefore(_ knownModelIDs: Set<String>) -> String {
        let model = modelToken(knownModelIDs)
        return #"^(?:[\s,:;]|"# + "(?:" + [
            #"좀|그냥|이번엔|이번에는|이번에|이거|이걸|이것을|이것|그거|그걸|다시|그게\s*아니라|아니|그럼|그러면"#,
            #"(?<![a-z])(?:please|just|again|actually|then|ok|okay|this|it|the|use|using|with|via|switch\s+to|run(?:\s+(?:it|this))?\s+(?:on|with))(?![a-z])"#,
            #"(?<![a-z])(?:codex|코덱스)(?![a-z])(?:으로|로|를|을)?"#,
            model + #"(?:으로|로|를|을)?"#,
            effortWord + #"(?:으로|로)?"#,
            #"리즈닝|추론|(?<![a-z])(?:reasoning|effort)(?![a-z])"#,
            conditionalWords,
        ].joined(separator: "|") + "))*$"
    }

    // MARK: Reading

    /// The classes of the tier lexemes in `text` outside quotes and code, in order (no assignment value).
    public static func lexemes(_ text: String) -> [LexemeClass] {
        occurrences(text.precomposedStringWithCanonicalMapping).map(\.lexeme)
    }

    public static func read(_ request: String, knownModelIDs: Set<String>) -> Reading {
        let nfc = request.precomposedStringWithCanonicalMapping
        // Identity: no tier lexeme and no assignment anywhere (headers included) is the request byte for byte.
        guard !occurrences(nfc).isEmpty || !assignments(nfc).isEmpty else {
            return Reading(tier: nil, intentText: request, refusal: nil)
        }
        var results: [(Segment, Bool)] = []   // latest first; Bool: a correction segment
        func walk(_ text: String, depth: Int) -> String {
            if depth < 8, let parts = ExecutionSteering.continuationParts(text) {
                let correction = analyze(parts.correction, correction: true, knownModelIDs: knownModelIDs)
                results.append((correction, true))
                let original = walk(parts.original, depth: depth + 1)
                return correction.text == parts.correction && original == parts.original
                    ? text : ExecutionSteering.continuation(original: original, correction: correction.text)
            }
            let segment = analyze(text, correction: false, knownModelIDs: knownModelIDs)
            results.append((segment, false))
            return segment.text
        }
        let rewritten = walk(nfc, depth: 0)
        var tier: String?
        decide: for (segment, correction) in results {
            switch segment.decision {
            case .refuse(let refusal): return Reading(tier: nil, intentText: request, refusal: refusal)
            case .set(let value): tier = value; break decide
            case .clear(let value): tier = value; break decide
            case .unread where correction:
                return Reading(tier: nil, intentText: request, refusal: .unclearCorrection)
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
            return "Fast and Ultrafast cannot be chosen with a condition such as \"if available\", so no model was run. To use one, name it plainly, for example \"in fast mode\"."
        case (.twoTiers, true):
            return "속도를 Fast와 Ultrafast 두 가지로 말해서 어느 쪽인지 정할 수 없었어. 아무 모델도 실행하지 않았어. 하나만 말해 줘."
        case (.twoTiers, false):
            return "Both Fast and Ultrafast were named, so no model was run. Name one."
        case (.ultraFastAfterModel, true):
            return "\"울트라 패스트\"가 Ultrafast인지, 리즈닝 Ultra에 Fast인지 정할 수 없어서 아무 모델도 실행하지 않았어. Ultrafast면 \"울트라패스트\"로 붙여서, 아니면 \"리즈닝 울트라, 패스트 모드\"로 말해 줘."
        case (.ultraFastAfterModel, false):
            return "\"ultra fast\" after a model can mean Ultrafast, or Ultra reasoning with Fast, so no model was run. Say \"ultrafast\" as one word, or \"ultra reasoning, fast mode\"."
        case (.unclearCorrection, true):
            return "이 수정에서 Fast·Ultrafast를 어떻게 하라는 건지 확실하지 않아서 아무 모델도 실행하지 않았어. \"패스트 모드로 다시\"나 \"패스트 모드 빼고 다시\"처럼 말해 줘."
        case (.unclearCorrection, false):
            return "It is not clear what this correction asks about Fast or Ultrafast, so no model was run. Say, for example, \"again in fast mode\" or \"again without fast mode\"."
        case (.standingSwitch, true):
            return "OS-1에는 Fast·Ultrafast를 켜 두는 설정이 따로 없어. 속도를 말하지 않은 Codex 실행은 Codex 기본 설정을 따르고, 요청에서 말한 때만 그 속도로 돌려. 아무 모델도 실행하지 않았어. 이번 요청에 쓰려면 \"패스트 모드로 …\"라고 보내 줘."
        case (.standingSwitch, false):
            return "OS-1 has no standing Fast or Ultrafast switch. A Codex run that names no speed follows the Codex default, and a named speed applies only to the request that names it. No model was run. To use it now, send the request with \"in fast mode\"."
        case (.standingSwitchOff, true):
            return "OS-1에는 Fast·Ultrafast를 켜 두는 설정이 따로 없어. 속도를 말하지 않은 Codex 실행은 Codex 기본 설정을 따르고, 요청에서 말한 때만 그 속도로 돌려. 아무 모델도 실행하지 않았어. 이번 요청에 쓰려면 \"패스트 모드 말고 …\"라고 보내 줘."
        case (.standingSwitchOff, false):
            return "OS-1 has no standing Fast or Ultrafast switch. A Codex run that names no speed follows the Codex default, and a named speed applies only to the request that names it. No model was run. To use it now, send the request with \"not in fast mode\"."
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
    struct Segment { var decision: Decision; var text: String }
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
        let ns = text as NSString
        let assigned = assignments(text)
        let found = occurrences(text).filter { occurrence in !assigned.contains { NSIntersectionRange($0.range, occurrence.range).length > 0 } }
        guard !found.isEmpty || !assigned.isEmpty else { return Segment(decision: .silent, text: text) }
        // T5: a standing switch, whatever shape the tier word has.
        if let refusal = standingSwitch(text, found) { return Segment(decision: .refuse(refusal), text: text) }

        var sets: [String] = [], clears: [String?] = [], removals: [NSRange] = [], unread = 0
        var conditional = false
        for (range, value) in assigned {
            sets.append(assignedTier(value)); removals.append(phraseRange(range, in: ns))
            if matches(ns.substring(to: range.location), conditionalWords) { conditional = true }
        }
        let model = modelToken(knownModelIDs)
        for occurrence in found {
            let prefix = ns.substring(to: occurrence.range.location)
            let suffix = ns.substring(from: NSMaxRange(occurrence.range))
            let isUltra = occurrence.lexeme == .ultrafast || occurrence.lexeme == .ultrafastSpaced
            // A negated tier is consumed (S7-L2): Fast reads "default", Ultrafast clears to none.
            if occurrence.lexeme != .fastWord, let negation = negationRange(occurrence.range, in: ns) {
                clears.append(isUltra ? nil : standard); removals.append(phraseRange(negation, in: ns)); continue
            }
            let afterModel = firstMatch("(?:" + model + #")(?:\s+"# + effortWord + #")?\s+$"#, in: prefix) != nil
            if occurrence.lexeme == .ultrafastSpaced && afterModel {
                return Segment(decision: .refuse(.ultraFastAfterModel), text: text)
            }
            if matches(sentence(of: occurrence.range, in: ns), #"\?"#) { unread += 1; continue }
            let tier = isUltra ? ultrafast : fast
            // S1: directly after a model; selects only where that model binds without the tier word.
            if afterModel && occurrence.lexeme != .ultrafastSpaced {
                let removal = s1Range(occurrence.range, in: ns)
                let without = ns.replacingCharacters(in: removal, with: "")
                if modelBinds(without, knownModelIDs: knownModelIDs) {
                    sets.append(tier); removals.append(removal)
                    if matches(prefix, conditionalWords) { conditional = true }
                } else { unread += 1 }
                continue
            }
            // S2: a mode phrase (UF or FM; never bare Fast, S7-L12) heading its clause.
            // Phrases consumed earlier in the segment ("패스트 모드 말고 …") do not stand before it.
            let effectivePrefix = remove(removals.filter { NSMaxRange($0) <= occurrence.range.location }, from: prefix)
            if occurrence.lexeme != .fastWord, let phrase = s2Range(occurrence.range, prefix: effectivePrefix, suffix: suffix, in: ns, knownModelIDs: knownModelIDs) {
                sets.append(tier); removals.append(phrase)
                if matches(prefix, conditionalWords) { conditional = true }
                continue
            }
            unread += 1
        }
        if Set(sets).count > 1 { return Segment(decision: .refuse(.twoTiers), text: text) }
        if conditional && !sets.isEmpty { return Segment(decision: .refuse(.conditional), text: text) }
        let rewritten = remove(removals, from: text)
        let decision: Decision = sets.first.map { .set($0) } ?? (clears.isEmpty ? .unread : .clear(clears.contains { $0 == standard } ? standard : nil))
        if correction {
            // §3.6: in a correction every tier lexeme must be consumed, and the rest must be a 6b template or only
            // the correction marker and fillers (6c's rule: refuse when a reading is unsure).
            if unread > 0 { return Segment(decision: .refuse(.unclearCorrection), text: text) }
            if case .unread = decision {} else if !correctionRestReadable(rewritten, knownModelIDs: knownModelIDs) {
                return Segment(decision: .refuse(.unclearCorrection), text: text)
            }
        }
        return Segment(decision: decision, text: rewritten)
    }

    static func standingSwitch(_ text: String, _ found: [Occurrence]) -> Refusal? {
        guard !found.isEmpty else { return nil }
        let ns = text as NSString
        let lexeme = found.map { "(?:" + NSRegularExpression.escapedPattern(for: ns.substring(with: $0.range)) + ")" }.joined(separator: "|")
        let switchAfter = "(?:" + lexeme + #")\s*(?:을|를)?\s*(?:켜|꺼|켜줘|꺼줘|켜\s*줘|꺼\s*줘|켜놔|꺼놔|켜\s*놔|꺼\s*놔|켜\s*둬|꺼\s*둬|on|off)(?![a-z])"#
        let switchBefore = #"(?<![a-z])(?:turn|switch|toggle)\s+(?:on|off)\s+(?:the\s+)?(?:"# + lexeme + ")|(?<![a-z])(?:enable|disable)\\s+(?:the\\s+)?(?:" + lexeme + ")"
        // A standing word counts only with a mode phrase, Ultrafast, or Fast with its particle ("항상 패스트로").
        let named = found.contains { $0.lexeme != .fastWord } ||
            found.contains { matches(ns.substring(from: NSMaxRange($0.range)), #"^(?:으로|로)"#) }
        guard matches(text, switchAfter) || matches(text, switchBefore) || (named && matches(text, standingWords)) else { return nil }
        return matches(text, offWords) ? .standingSwitchOff : .standingSwitch
    }

    /// The negation around a FM/UF occurrence: Korean after ("패스트 모드 말고", "패스트 모드는 쓰지 마"), English
    /// before ("not in fast mode", "without fast mode", "no fast mode").
    static func negationRange(_ range: NSRange, in ns: NSString) -> NSRange? {
        let suffix = ns.substring(from: NSMaxRange(range))
        if let after = firstMatch(#"^\s*(?:는|은|를|을)?\s*(?:말고|빼고|없이|쓰지\s*마(?:세요|요|라)?|안\s*써(?:도\s*돼)?)"#, in: suffix) {
            return NSRange(location: range.location, length: range.length + after.range.length)
        }
        let prefix = ns.substring(to: range.location)
        if let before = firstMatch(#"(?<![a-z])(?:not\s+in|not\s+with|without|no)\s+(?:the\s+)?$"#, in: prefix) {
            return NSRange(location: before.range.location, length: range.location + range.length - before.range.location)
        }
        return nil
    }

    /// The sentence that holds `range` (between `.`, `!`, `?` and newlines), with its own end mark.
    static func sentence(of range: NSRange, in ns: NSString) -> String {
        let end = #"[.!?\n](?=\s|$)"#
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
        let space = (prefix.range(of: #"\s+$"#, options: .regularExpression)).map { (String(prefix[$0]) as NSString).length } ?? 0
        return NSRange(location: range.location - space, length: range.length + space)
    }

    /// S2: the phrase with its own particle or preposition, when it heads its clause.
    static func s2Range(_ range: NSRange, prefix: String, suffix: String, in ns: NSString, knownModelIDs: Set<String>) -> NSRange? {
        var start = range.location, end = NSMaxRange(range)
        var clausePrefix = prefix
        if let clause = prefix.range(of: #"[,;:.!?\n][^,;:.!?\n]*$"#, options: .regularExpression) {
            clausePrefix = String(prefix[prefix.index(after: clause.lowerBound)...])
        }
        let korean: NSTextCheckingResult? = firstMatch(#"^(?:으로|로|(?:을|를)?\s*(?:써서|써|사용해서|사용해|이용해서|이용해))"#, in: suffix)
        let colon = firstMatch(#"^\s*:"#, in: suffix)
        let preposition = firstMatch(#"(?<![a-z])(?:use|using|with|in|on|via|switch\s+to)\s+(?:the\s+)?$"#, in: clausePrefix)
        if let korean { end += korean.range.length }
        else if let colon { end += colon.range.length }
        else if let preposition {
            start -= (clausePrefix as NSString).length - preposition.range.location
            clausePrefix = (clausePrefix as NSString).substring(to: preposition.range.location)
        } else { return nil }
        // Only fillers, a pronoun, settings or a conditional word before it in the clause.
        guard matches(clausePrefix, allowedBefore(knownModelIDs)) else { return nil }
        let rest = ns.substring(from: end)
        // Not when the next word is a verb that modifies a noun ("패스트 모드로 동작하는 서버").
        if matches(rest, #"^\s*[가-힣]+(?:하는|되는|하던|된|한|할|는|던|ㄴ)\s+[가-힣a-z0-9]"#) &&
            !matches(rest, #"^\s*(?:이|그|저|이번|다음)\s"#) { return nil }
        // After it: the rest of the request, a directive verb or the end of the clause.
        return phraseRange(NSRange(location: start, length: end - start), in: ns)
    }

    /// A phrase with the whitespace that follows it (or, at the end of the text or before punctuation, the
    /// whitespace before it), and a separating comma when the phrase starts the text.
    static func phraseRange(_ range: NSRange, in ns: NSString) -> NSRange {
        let after = ns.substring(from: NSMaxRange(range))
        if range.location == 0, let separator = firstMatch(#"^\s*[,;:]?\s*"#, in: after) {
            return NSRange(location: range.location, length: range.length + separator.range.length)
        }
        if let trailing = firstMatch(#"^\s+(?=\S)"#, in: after), !matches(after, #"^\s+[,;:.!?]"#) {
            return NSRange(location: range.location, length: range.length + trailing.range.length)
        }
        let before = ns.substring(to: range.location)
        let leading = (before.range(of: #"\s+$"#, options: .regularExpression)).map { (String(before[$0]) as NSString).length } ?? 0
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

    /// S1's binding condition: the existing readers read a model setting in the sentence without the tier word.
    static func modelBinds(_ text: String, knownModelIDs: Set<String>) -> Bool {
        let v2 = RoutingIntent.parseV2(text, knownModelIDs: knownModelIDs)
        if v2.exactModel != nil || v2.modelFamily != nil { return true }
        let legacy = RoutingIntent.parse(text)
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
