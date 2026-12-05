import Foundation

/// Lead decisions S6-L66 to S6-L69 (release 6b fix round 3c): how a
/// correction and an explicit route's text may change the model.
///
/// Three rounds of adding Korean and English phrasings to regular expressions
/// did not converge: each review found negations read as positive settings,
/// positive forms that misread data, and lost forms. Round 3c makes the safety
/// half safe by construction:
/// - A correction segment changes the model only through a short
///   whole-sentence template (`readCorrection`). Every other correction that
///   mentions a model (a routing word, `routingWords`) is refused with one
///   sentence that names what was found and says how to say it. It never
///   falls back to an older segment.
/// - A route that mentions a model binds only one positive target in an
///   instruction with no negation or condition cue (`readRoute`).
/// - Nothing depends on recognising every negation: the cue list (`cues`) is
///   read only where a reading would otherwise apply (an effort-only
///   correction, a route, the App's provider choice), and it errs towards
///   finding a cue.
/// Lead decision S6-L74 (fix round 3d): the routing-word detector errs towards
/// finding a word. A found word only refuses a correction or makes a route
/// unavailable; it never reads anything positively (the templates keep their
/// own, legacy, spellings).
/// Lead decisions S6-L75 and S6-L76 (fix round 3e): more recall classes (cues,
/// spellings), every effort word counts as at d35a2237 (an excluded effort,
/// the native ceiling included, never runs), and a gate: no text reads toward
/// running against the installed d35a2237.
/// Reading more phrasings is release 6c.
public enum ModelCorrection {

    // MARK: Routing words (S6-L66)

    public enum Kind: String, Sendable {
        /// An id-shaped token (gpt-…, claude-…), or a family word named with its version ("opus 4.8").
        case id
        /// A family word of the legacy list, every spelling ("opus", "오퍼스", "sol").
        case family
        /// A provider name, every spelling the App and v2 know ("클로드", "코덱", "claude-code", "chatgpt").
        case provider
        /// "다른 모델", "another model", "a cheaper model".
        case anotherModel
        /// "제일 좋은 모델", "the best model".
        case superlative
        /// S6-L74: "모델" or "model(s)" as a word of its own, in a correction ("그 모델 말고", "that model").
        case model
    }

    public struct RoutingWord: Equatable, Sendable {
        public var kind: Kind
        /// The word as found: lowercased; a family word named with its version as the id it names.
        public var text: String
        /// What it names: the id, the family ("opus") or the provider ("codex", "claude", "chatgpt"); nil for a phrase.
        public var value: String?
        /// Found only inside closed quotes or code, in a text with a cue (`"X"는 쓰지 마`).
        public var quoted: Bool
        /// S6-L74: a family spelling found only by the glued (recall) spellings, which no legacy reading reads
        /// ("솔한테", "그냥오퍼스로"); S6-L76: also a left-glued spelling before a spaced directive ("그냥소네트 써줘")
        /// and an English plural ("Sonnets", "GPTs"). It only refuses, or makes a route unavailable.
        public var glued = false
    }

    /// The routing words of a correction, outside closed quotes and code, in
    /// order. A quoted routing word counts too when the text has a cue outside
    /// its quotes: `"claude-opus-4-8"는 쓰지 마` speaks of that model, and it
    /// must never let the model run again. A quoted id-shaped token in a pin
    /// shape ("'claude-opus-4-7'로", "use 'X'", "model: 'X'") is no quote (v2
    /// reads a registered one the same way).
    public static func routingWords(_ text: String, knownModelIDs: Set<String>) -> [RoutingWord] {
        analyze(text, knownModelIDs: knownModelIDs).words
    }
    /// What the readers below decide on: the routing words, the cues (outside closed quotes and code, after a
    /// correction's leading marker and fillers) and the effort words (S6-L68; quoted ones only with a cue).
    /// `route`: read as a route instruction (S6-L67: no generic "모델"/"model" word, no glued Korean effort
    /// spelling); else as a correction.
    public static func inspect(_ text: String, knownModelIDs: Set<String>, route: Bool = false)
        -> (words: [RoutingWord], cues: [String], efforts: [String]) {
        let analysis = analyze(text, knownModelIDs: knownModelIDs, correction: !route)
        return (analysis.words, analysis.cues, analysis.efforts)
    }

    // MARK: Cues (S6-L69)

    /// Lead decision S6-L69: the one list of negation and condition cues,
    /// recall over precision (the decision's list; added: 말구, 아냐, 지 맙,
    /// 만약, 라면, 다면, 일 경우, nor, neither and every "-n't" form).
    static let koreanCues = #"말고|말구|말아|말자|마(?:요|세요|라)|않|(?<![가-힣])안(?![가-힣])|(?<![가-힣])못(?![가-힣])|없이|필요\s*없|금지|제외|빼|대신|아니|아닌|아냐|싫|그만|면\s*안|서는\s*안|별로|지\s*마|지\s*말|지\s*맙|만약|라면|다면|일\s*경우"#
    static let englishCues = #"(?<![a-z])(?:not|no|don't|dont|do\s+not|never|without|except|instead|rather\s+than|other\s+than|anything\s+but|stop(?:s|ped|ping)?|quit(?:s|ting)?|avoid(?:s|ed|ing)?|skip(?:s|ped|ping)?|exclud(?:e|es|ed|ing)|drop(?:s|ped|ping)?|forget(?:s|ting)?|forgot(?:ten)?|shouldn't|can't|cannot|won't|no\s+longer|overkill|unnecessary|if|unless|nor|neither)(?![a-z])|[a-z]n't(?![a-z])"#
    /// Lead decision S6-L74 (S3C-5, S3C-8): added to the one list. 안 glued to
    /// its predicate ("안돼", "안해", "안되", "안됨"; "안 돼" is 안 as a word),
    /// and (added: recall) 못 glued the same way ("못해", "못써"); 과해/과하
    /// (as a word: not "통과해"), 과도, 불필요, and (added) 비추, 노노, ㄴㄴ. The
    /// Korean conditional -면/-으면 is `conditional`.
    /// Lead decision S6-L76 (fix round 3e; S3D-1): 안 and 못 glued to every
    /// conjugated first syllable of 하다, 쓰다, 되다, 돌리다, 시키다 and 맡기다
    /// ("안할래", "안함", "안했", "안쓸래", "안씀", "안될", "안됐", "못할"); 과도
    /// never as the noun 과도기 and 비추 never as the verb 비추다 ("결과에 비추어";
    /// M3D-1, R3D-2: a noun or a verb, no cue).
    static let koreanCues3d = #"(?<![가-힣])[안못](?:[돼되됨됩됐됬될된]|[해하할함했합한]|[써쓰쓸씀썼씁쓴]|[돌시맡])|(?<![가-힣])과[해하]|(?<![가-힣])과도(?!기)|불필요|비추(?![어었다는고며지니게기])|노노|ㄴㄴ"#
    /// S6-L74: when, in case, otherwise, and (added: recall) whenever, or else, too much, too expensive, excessive,
    /// bad idea, nope, nah.
    static let englishCues3d = #"(?<![a-z])(?:when|whenever|in\s+case|otherwise|or\s+else|too\s+much|too\s+expensive|excessive|bad\s+idea|nope|nah)(?![a-z])"#
    /// Lead decision S6-L76 (fix round 3e; S3D-1, S3D-V2, S3D-6): 말곤 (말고는), 패스 (never 패스워드, 패스트, 패스타,
    /// 패스포트, 패스키), 스킵, 생략, 없애 (없앤, 없앨, 없앴), and the conditions 때 (a word of its own, or glued to an
    /// ㄹ-final syllable: "오류 날 때", "느릴때는"; never 때문, 그때, 이때), 경우 ("실패할 경우", "오류가 나는 경우") and
    /// -거든 ("오류 나거든").
    static let koreanCues3e = #"말곤|패스(?![워트타포키티])|스킵|생략|없[애앤앨앴]|(?:(?<![가-힣])|(?<=["# + rieulFinal +
        #"]))때(?:는|에는|에|엔|마다|만)?(?![가-힣])|경우|(?<=[가-힣])거든"#
    /// S6-L76: remove, disable, turn or switch (up to three words) off, and the conditions once, until, till, after.
    static let englishCues3e = #"(?<![a-z])(?:remov(?:e|es|ed|ing)|disabl(?:e|es|ed|ing)|(?:turn(?:s|ed|ing)?|switch(?:es|ed|ing)?)\s+(?:[a-z'\-]+\s+){0,3}?off|once|until|till|after)(?![a-z])"#
    /// Every Hangul syllable whose final consonant is ㄹ (할, 날, 될, 느릴 …).
    static let rieulFinal = String((0..<399).map { Character(Unicode.Scalar(0xAC00 + $0 * 28 + 8)!) })
    /// S6-L74 (S3C-8): the Korean conditional -면/-으면 ("느리면", "오류 나면", "있으면", "하면은"), as the word that
    /// holds it, never a noun that ends in 면 (`conditionalNouns`: "화면", "측면", "장면", …). S6-L76 (S3D-6): also
    /// after a Latin letter, a digit or "%" ("error면", "429면", "slow면"; `latinConditional`).
    static let conditional = #"(?<![가-힣])[가-힣]+면(?=(?:은|요)?(?![가-힣]))"#
    static let latinConditional = #"(?<![a-z0-9])[a-z0-9][a-z0-9.\-_%]*면(?=(?:은|요)?(?![가-힣]))"#
    /// S6-L76 (R3D-2): the nouns R3D-2 lists are added (도면, 서면, 대면, 비대면, 벽면, 곡면, 경계면, 내면, 안면; 이면 as a
    /// word of its own, `isCondition`).
    static let conditionalNouns: Set<String> = ["화면", "측면", "전면", "후면", "표면", "지면", "국면", "장면", "방면", "단면", "평면",
                                                "정면", "체면", "냉면", "수면", "반면", "앞면", "뒷면", "옆면", "윗면", "겉면", "양면",
                                                "도면", "서면", "대면", "비대면", "벽면", "곡면", "경계면", "내면", "안면"]
    /// S6-L76 (R3D-2): discourse markers, not conditions (with 예를 들면 and 다시/간단히… 말하면, `isCondition`).
    static let discourseMarkers: Set<String> = ["왜냐하면", "어쩌면", "요약하면", "정리하면", "말하자면"]

    /// The cues a text holds, in order, as written (lowercased). Read the text
    /// a reader decides on: without closed quotes and code, and for a
    /// correction without its leading marker ("그게 아니라" holds "아니").
    public static func cues(_ text: String) -> [String] {
        let value = text.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "’", with: "'")
        let ns = value as NSString
        var found: [(Int, String)] = []
        for pattern in [koreanCues, englishCues, koreanCues3d, englishCues3d, koreanCues3e, englishCues3e] {
            for range in ranges(pattern, in: value) { found.append((range.location, ns.substring(with: range))) }
        }
        for pattern in [conditional, latinConditional] {
            for range in ranges(pattern, in: value) where isCondition(range, in: ns) {
                found.append((range.location, ns.substring(with: range)))
            }
        }
        // By position; at one position, in the order found (the round-3c lists first).
        return found.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
    }
    /// A -면 word is a condition unless it is a noun that ends in 면 (`conditionalNouns`), a discourse marker
    /// (`discourseMarkers`, "예를 들면", "다시 말하면") or a polite request ending ("하면 좋겠어", "해주면 돼",
    /// "돌리면 되지"; S6-L76, R3D-2). 이면 is the noun as a word of its own ("책의 이면") and "if" glued to what it
    /// follows ("0이면", "timeout이면").
    static func isCondition(_ range: NSRange, in text: NSString) -> Bool {
        let word = text.substring(with: range)
        if conditionalNouns.contains(word) || discourseMarkers.contains(word) { return false }
        let before = text.substring(to: range.location), after = text.substring(from: NSMaxRange(range))
        if word == "이면", before.isEmpty || matches(before, #"[\s\p{P}]$"#) { return false }
        if word == "들면", matches(before, #"예를\s*$"#) { return false }
        if word == "말하면", matches(before, #"(?:다시|간단히|쉽게|솔직히|엄밀히|한마디로)\s*$"#) { return false }
        return !matches(after, #"^(?:은|요)?\s*(?:좋겠|좋을|돼|되|됨|될|괜찮|고맙|감사)"#)
    }

    // MARK: Corrections (S6-L66, S6-L68)

    public enum Target: Equatable, Sendable {
        /// A registered model id (its own spelling).
        case id(String)
        /// A family word ("opus").
        case family(String)
        /// A provider ("codex" or "claude").
        case provider(String)
    }

    public enum Reading: Equatable, Sendable {
        /// No routing word, and no effort word with a cue: the next older segment decides the model.
        case none
        /// The whole segment is one template: its one target and its effort (nil: none in the template).
        case template(Target, effort: String?)
        /// Refused, with this sentence in the segment's language.
        case refused(String)
    }

    /// Lead decisions S6-L66 and S6-L68: one correction segment.
    /// - No routing word: `none`; the next older segment is read for the
    ///   model. An effort word with a cue (S6-L69) is refused (S6-L68).
    /// - A routing word: the model changes only when, after a leading
    ///   correction marker and filler words and before trailing punctuation,
    ///   the whole rest is one template (`templates`) with one target: a
    ///   registered id, a family word or a provider name. Anything else is
    ///   `refused` with a sentence that names the routing words and says how
    ///   to say it ("another model", a superlative and "모델" alone: which
    ///   model).
    /// Lead decisions S6-L75 and S6-L76 (fix round 3e): every effort word
    /// counts (`effortWords`), so a correction that excludes the effort the
    /// task would run at (its own, an older segment's, or the model's native
    /// ceiling: "Actually, not max") is refused whenever it has a cue.
    public static func readCorrection(_ segment: String, knownModelIDs: Set<String>,
                                      outputLanguage: String = OS1Localization.outputLanguage) -> Reading {
        // Release 8a, at the rebase (FIXES-8A.md A-2, A-n3; FIXES-8A-R.md D4): the one request-language rule on the
        // segment's words, under the given response language.
        readCorrection(segment, knownModelIDs: knownModelIDs, korean: OS1ReplyLanguage.sentenceIsKorean(for: segment, outputLanguage: outputLanguage),
                       prefixed: false)
    }
    /// Release 6d (lead decision S6D-L3; fix design T5-D1): `korean` (the language the caller chose: the thread's, in
    /// `CorrectionReading`) and `prefixed` (the sentence follows `earlierPrefix`, so it drops its own "nothing was
    /// run" clause) only change a refusal's sentence.
    static func readCorrection(_ segment: String, knownModelIDs: Set<String>, korean: Bool, prefixed: Bool) -> Reading {
        let analysis = analyze(segment, knownModelIDs: knownModelIDs)
        guard !analysis.words.isEmpty else {
            if !analysis.efforts.isEmpty, let cue = analysis.cues.first { return .refused(effortSentence(analysis.efforts, cue: cue, korean: korean, route: false, prefixed: prefixed)) }
            return .none
        }
        if !analysis.removedData, let (target, effort) = template(analysis.rest) {
            switch target {
            case .id(let id):
                if let actual = knownModelIDs.first(where: { $0.lowercased() == id }) { return .template(.id(actual), effort: effort) }
                return .refused(unregisteredSentence(id, knownModelIDs: knownModelIDs, korean: korean))
            case .provider("chatgpt"):
                return .refused(RoutingIntent.message(for: .unsupportedSurface, knownModelIDs: knownModelIDs, korean: korean))
            case .family, .provider:
                return .template(target, effort: effort)
            }
        }
        return .refused(sentence(analysis.words, cues: analysis.cues, knownModelIDs: knownModelIDs, korean: korean, route: false, prefixed: prefixed))
    }

    /// Release 6d (lead decision S6D-L2): what a refused correction segment is about. `effort`: no routing word,
    /// an effort word with a cue (`effortSentence`); `model`: any routing word. Nil when the segment is not refused.
    public enum RefusalField: Equatable, Sendable { case effort, model }
    public static func refusalField(_ segment: String, knownModelIDs: Set<String>) -> RefusalField? {
        guard case .refused = readCorrection(segment, knownModelIDs: knownModelIDs) else { return nil }
        return analyze(segment, knownModelIDs: knownModelIDs).words.isEmpty ? .effort : .model
    }
    /// S6D-L2: the sentence of a refused correction that is not the latest one starts with this, in the latest
    /// correction's language.
    public static func earlierPrefix(korean: Bool) -> String {
        korean ? "앞서 고쳐 말한 문장에 아직 답이 없어서 아무것도 실행하지 않았어. " : "An earlier correction is still unanswered, so nothing was run. "
    }

    /// S6-L66: the sentence for a provider template whose provider is not the
    /// task's, as the App set it (`task`: "auto", "codex", "claude",
    /// "claude-chat"). On Auto the App did not read the provider: the sentence
    /// names the word and says how to say it so that the App reads it.
    public static func providerTemplateRefusal(_ provider: String, task: String, segment: String, knownModelIDs: Set<String>,
                                               outputLanguage: String = OS1Localization.outputLanguage) -> String {
        // Release 8a, at the rebase: the one rule (A-n3, D4) on the segment's words.
        providerTemplateRefusal(provider, task: task, segment: segment, knownModelIDs: knownModelIDs,
                                korean: OS1ReplyLanguage.sentenceIsKorean(for: segment, outputLanguage: outputLanguage), prefixed: false)
    }
    /// Release 6d (S6D-L3, fix design T5-D1): the caller's language and the prefixed form; no fallback detector.
    static func providerTemplateRefusal(_ provider: String, task: String, segment: String, knownModelIDs: Set<String>,
                                        korean: Bool, prefixed: Bool) -> String {
        guard task == "auto" else { return providerMismatchSentence(provider, task: task, korean: korean, prefixed: prefixed) }
        return sentence(analyze(segment, knownModelIDs: knownModelIDs).words, cues: [], knownModelIDs: knownModelIDs, korean: korean, route: false, prefixed: prefixed)
    }
    /// The task runs on another provider (`task`), so it is not moved; nothing runs.
    static func providerMismatchSentence(_ provider: String, task: String, korean: Bool, prefixed: Bool = false) -> String {
        let asked = providerLabel(provider), current = providerLabel(task)
        return korean
            ? "이 작업은 \(current)에서 실행하도록 정해져 있어서 \(asked)\(instrumental(asked)) 바꾸지 않\(prefixed ? "았어" : "았고 아무것도 실행하지 않았어"). \(asked)에서 실행하려면 제공자를 \(asked)나 Auto로 골라서 다시 보내 줘."
            : "This task is set to run on \(current), so it was not moved to \(asked)\(prefixed ? "" : " and nothing was run"). To run on \(asked), choose \(asked) or Auto and send it again."
    }
    /// Fix designs T7-D2 and T7-D4 (lead decision S6D-L5, item 4, as amended): what makes a refused correction segment on the
    /// owner's tile (`tile`) an item-4 segment. W, its routing words without the generic 모델/model (S6-L74), is not empty,
    /// holds no quoted word, and the segment names no effort. `provider`: every word of W is a Codex or Claude provider
    /// word and one names the other provider (a cue allowed: the sentence assumes no direction). `model`: no cue, and W is
    /// one word, a family of the other provider or a registered id of it. Nil otherwise (6b's own sentence stands).
    enum OtherProviderWords: Equatable { case provider([RoutingWord], cue: String?); case model(RoutingWord, Target) }
    static func otherProviderWords(_ segment: String, tile: String, knownModelIDs: Set<String>, modelProvider: (String) -> String?) -> OtherProviderWords? {
        let analysis = analyze(segment, knownModelIDs: knownModelIDs)
        let words = distinct(analysis.words.filter { $0.kind != .model })
        guard !words.isEmpty, !words.contains(where: \.quoted), analysis.efforts.isEmpty, RoutingIntent.parse(segment).effort == nil else { return nil }
        let other = tile == "codex" ? "claude" : "codex"
        if words.allSatisfy({ $0.kind == .provider && ["codex", "claude"].contains($0.value ?? "") }), words.contains(where: { $0.value == other }) {
            return .provider(words, cue: analysis.cues.first)
        }
        guard analysis.cues.isEmpty, words.count == 1, let word = words.first, let value = word.value else { return nil }
        if word.kind == .family, familyProvider(value) == other { return .model(word, .family(value)) }
        if word.kind == .id, let id = knownModelIDs.first(where: { $0.lowercased() == value.lowercased() }), modelProvider(id) == other { return .model(word, .id(id)) }
        return nil
    }
    /// The model a target names (a family word, or an id in its registered spelling); the provider's label for a provider.
    static func name(of target: Target) -> String {
        switch target { case .id(let model), .family(let model): return model; case .provider(let provider): return providerLabel(provider) }
    }
    /// Fix design T7-D3 (S6D-L10, S6-L83): an example that, sent as the next correction, is a direct correction and one
    /// template: the model (`target`, an id or a family) or else the provider, with the effort. Korean: '그게 아니라 코덱스로
    /// 해줘', '그게 아니라 <m> 모델로 해줘', with an effort ' 리즈닝 <E>로 해줘' (으로 only after medium); English: 'Actually,
    /// use codex' or 'Actually, use <m>', with ' at <E>'.
    static func correctionExample(_ target: Target?, provider: String, effort: String?, korean: Bool) -> String {
        let word: String
        switch target {
        case .id(let model)?, .family(let model)?: word = korean ? model + " 모델" : model
        default: word = korean ? (provider == "codex" ? "코덱스" : "클로드") : provider
        }
        guard korean else { return "Actually, use " + word + (effort.map { " at " + $0 } ?? "") }
        guard let effort else { return "그게 아니라 " + word + "로 해줘" }
        return "그게 아니라 " + word + "로 리즈닝 " + effort + (effort == "medium" ? "으로" : "로") + " 해줘"
    }
    /// Fix design T7-D3 (S6D-L5, item 4): on the owner's tile (`task`), a correction whose provider words name the other
    /// provider (`provider`). It assumes no direction, offers the tile's own option first and an example for each
    /// (`stay`, `move`; they restate the thread's model and effort), and carries no quote advice (T7-D5). Korean
    /// particles never follow the owner's word but the neutral 이(가) or 과(와) (T7-D6); after `earlierPrefix` the outcome
    /// clause is dropped in 6b's shortening pattern (critic conflict 26).
    static func providerWordMismatchSentence(_ words: [RoutingWord], cue: String?, provider: String, task: String, stay: String, move: String,
                                             korean: Bool, prefixed: Bool = false) -> String {
        let asked = providerLabel(provider), current = providerLabel(task), list = listed(words.map(\.text), korean: korean)
        return korean
            ? "이 작업은 \(current)에서 실행하도록 정해져 있는데 고쳐 말한 문장에 \(list)\(cue.map { "과(와) '\(shown($0))'이(가) 함께" } ?? "이(가)") 있어서 \(current)와 \(asked) 중 어디서 실행할지 확실하지 않\(prefixed ? "았어" : "아서 아무것도 실행하지 않았어"). \(current)에서 실행하려면 '\(stay)'처럼, \(asked)에서 실행하려면 제공자를 \(asked)나 Auto로 고른 뒤 '\(move)'처럼 보내 줘."
            : "This task is set to run on \(current) and the correction contains \(list)\(cue.map { " together with '\(shown($0))'" } ?? ""), so it is not certain whether to run on \(current) or \(asked)\(prefixed ? "" : ", and nothing was run"). To run on \(current), send '\(stay)'; to run on \(asked), choose \(asked) or Auto and send '\(move)'."
    }
    /// Fix design T7-D4 (A-45): on the owner's tile, a correction whose one word (no cue) is a family or a registered id of
    /// the other provider (`provider`; `model`: that family or id).
    static func modelWordMismatchSentence(_ word: RoutingWord, model: String, provider: String, task: String, stay: String, move: String,
                                          korean: Bool, prefixed: Bool = false) -> String {
        let asked = providerLabel(provider), current = providerLabel(task), text = shown(word.text)
        return korean
            ? "이 작업은 \(current)에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '\(text)'이(가) 있어서 \(asked)의 \(model) 모델로 바꾸라는 말인지 확실하지 않\(prefixed ? "았어" : "아서 아무것도 실행하지 않았어"). \(current)에서 실행하려면 '\(stay)'처럼, \(model) 모델을 쓰려면 제공자를 \(asked)나 Auto로 고른 뒤 '\(move)'처럼 보내 줘."
            : "This task is set to run on \(current) and the correction contains '\(text)', so it is not certain whether to switch to \(model), a \(asked) model\(prefixed ? "" : ", and nothing was run"). To run on \(current), send '\(stay)'; to run \(model), choose \(asked) or Auto and send '\(move)'."
    }
    /// S6D-L5: on the owner's tile (T7-D1), a family template whose family belongs only to the other provider. Its Korean
    /// writes '{provider}의 {family} 모델로', so no particle depends on the family's reading (T7-D6).
    static func familyMismatchSentence(_ family: String, provider: String, task: String, korean: Bool, prefixed: Bool = false) -> String {
        let asked = providerLabel(provider), current = providerLabel(task)
        return korean
            ? "이 작업은 \(current)에서 실행하도록 정해져 있어서 \(asked)의 \(family) 모델로 바꾸지 않\(prefixed ? "았어" : "았고 아무것도 실행하지 않았어"). \(family) 모델로 실행하려면 제공자를 \(asked)나 Auto로 골라서 다시 보내 줘."
            : "This task is set to run on \(current), so it was not moved to \(family), a \(asked) model\(prefixed ? "" : ", and nothing was run"). To run \(family), choose \(asked) or Auto and send it again."
    }
    /// S6D-L5: the provider whose models a family word names: Claude's families (`ClaudeCLI.families`), else Codex.
    public static func familyProvider(_ family: String) -> String { ClaudeCLI.families.contains(family) ? "claude" : "codex" }

    // MARK: Routes (S6-L67)

    public enum RouteReading: Equatable, Sendable {
        /// No routing word, or a family-word route (S6-L26): the route's own reading, unchanged.
        case unchanged
        /// One registered id, read by v2 as a positive setting, in an instruction with no cue.
        case exact(model: String, effort: String?)
        /// One provider name of the route's own provider, read by v2 as a positive setting, no cue: nothing to bind.
        case provider
        /// The route is unavailable with this sentence (in the catalog's language).
        case unavailable(String)
    }

    /// Lead decision S6-L67: a route instruction that contains a routing word
    /// binds only when it has exactly one target, v2 reads that target as a
    /// positive setting span, and the instruction has no negation or
    /// condition cue anywhere (outside its closed quotes and code). Otherwise
    /// the route is unavailable with the sentence. A family-word route (family
    /// words, perhaps with provider names, and no id-shaped token or model
    /// phrase) keeps S6-L26 when it has no cue; with a cue it is unavailable
    /// (S6-L74: family-word routes follow the S6-L67 cue rule and the S6-L68
    /// effort rule). A route without routing words is unchanged, except that
    /// (S6-L68: "a route's effort follows S6-L67") an effort word with a cue
    /// makes it unavailable too (every effort word, S6-L76; "max 말고 설명해줘").
    /// `routeProvider`: "codex" or "claude" for the route's surface (nil for
    /// the local model, which no provider name names).
    public static func readRoute(_ text: String, knownModelIDs: Set<String>, routeProvider: String?, korean: Bool) -> RouteReading {
        // Release 7a (DESIGN-7A §3.7 T12): a route of an explicit route test whose words carry a speed directive (or a
        // speed refusal) is unavailable; a speed is never chosen inside a route test.
        let speed = ServiceTierIntent.read(text, knownModelIDs: knownModelIDs)
        if speed.tier != nil || speed.refusal != nil {
            return .unavailable(korean ? "경로 시험에서는 Fast·Ultrafast를 고를 수 없어." : "Fast and Ultrafast cannot be chosen inside a route test.")
        }
        let analysis = analyze(text, knownModelIDs: knownModelIDs, correction: false)
        let words = analysis.words
        guard !words.isEmpty else {
            if !analysis.efforts.isEmpty, let cue = analysis.cues.first {
                return .unavailable(effortSentence(analysis.efforts, cue: cue, korean: korean, route: true))
            }
            return .unchanged
        }
        let kinds = Set(words.map(\.kind))
        if kinds.isDisjoint(with: [.id, .anotherModel, .superlative]), kinds.contains(.family) {
            // S6-L74 (S3C-4): an excluded or conditional family or effort never runs through the legacy route reading.
            // A family word only the recall spellings found (glued, left-glued, plural) is one the legacy route reading
            // would not read: the route would run as if it were not there, so it is unavailable too (a found word never
            // reads positively).
            guard analysis.cues.isEmpty, !words.contains(where: \.glued) else {
                return .unavailable(sentence(words, cues: analysis.cues, knownModelIDs: knownModelIDs, korean: korean, route: true))
            }
            return .unchanged
        }
        let reading = RoutingIntent.parseV2ExactIDs(text, knownModelIDs: knownModelIDs)
        func unavailable() -> RouteReading {
            // An id this host does not have, as v2 reads it: v2's own sentence (S6-L42), which names the registered ids.
            if case .unregisteredModel(let id, _)? = reading.reason, words.contains(where: { $0.kind == .id && $0.text == id }) {
                return .unavailable(RoutingIntent.message(for: reading.reason, knownModelIDs: knownModelIDs, korean: korean))
            }
            return .unavailable(sentence(words, cues: analysis.cues, knownModelIDs: knownModelIDs, korean: korean, route: true))
        }
        let targets = distinct(words)
        guard targets.count == 1, analysis.cues.isEmpty, let target = targets.first, let value = target.value else { return unavailable() }
        let resolved = reading.intent.valid && reading.intent.state == "resolved"
        switch target.kind {
        case .id:
            guard let model = reading.intent.exactModel, resolved, model.lowercased() == value else { return unavailable() }
            return .exact(model: model, effort: reading.intent.effort)
        case .provider:
            let surfaces = value == "codex" ? ["codex"] : value == "claude" ? ["claude", "claude-chat"] : []
            guard resolved, value == routeProvider, !surfaces.isEmpty, Set(reading.intent.allowedSurfaces) == Set(surfaces) else { return unavailable() }
            return .provider
        case .family, .anotherModel, .superlative, .model:
            return unavailable()
        }
    }

    // MARK: The analysis every reader shares

    struct Analysis {
        /// The text without closed quotes and code (pins kept), version-qualified names as ids, lowercased.
        var scan: String
        /// `scan` after the leading correction marker and filler words.
        var rest: String
        /// Closed quotes or code other than a pin were removed: no template can match the owner's words.
        var removedData: Bool
        var words: [RoutingWord]
        /// The cues of `rest`.
        var cues: [String]
        /// S6-L68: the effort words of `rest` (and, with a cue, of the removed quotes and code).
        var efforts: [String]
    }

    /// `correction`: the text is a correction segment (S6-L74: "모델"/"model" are routing words; S6-L76: the glued
    /// Korean effort spellings count); else a route instruction.
    static func analyze(_ text: String, knownModelIDs: Set<String>, correction: Bool = true) -> Analysis {
        var body = text.precomposedStringWithCanonicalMapping.lowercased()
        // An apostrophe inside a word is no quote opener (v2, lead decision S6-L38).
        body = body.replacingOccurrences(of: #"(?<=[a-z0-9])’(?=[a-z])"#, with: "'", options: .regularExpression)
        var quoted: [String] = [], removedData = false
        // Code blocks, then the closed quotes v2 reads as data (its own patterns, in its order).
        for pattern in [#"```([\s\S]*?)```"#, #"`([^`\n]*)`"#, #"\"([^\"\n]*)\""#, #"“([^”\n]*)”"#, #"‘([^’\n]*)’"#,
                        #"(?<![a-z])(?!(?<=[0-9])'[a-z])'([^'\n]*)'(?![a-z])"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = body as NSString
            for match in regex.matches(in: body, range: NSRange(location: 0, length: ns.length)).reversed() {
                let content = ns.substring(with: match.range(at: 1))
                let prefix = ns.substring(to: match.range.location), suffix = ns.substring(from: NSMaxRange(match.range))
                // A quoted id-shaped token in a pin shape is the owner's own words (registered or not).
                let pin = !pattern.hasPrefix("```") &&
                    matches(content.trimmingCharacters(in: .whitespaces), "^" + RoutingIntent.modelIDToken + "$") &&
                    (matches(prefix, #"(?:\buse|\bmodel\s*:|모델)\s*$"#) || matches(suffix, #"^\s*(?:으로|로|한테|에게)"#))
                if !pin { quoted.append(content); removedData = true }
                body = (body as NSString).replacingCharacters(in: match.range, with: pin ? content.trimmingCharacters(in: .whitespaces) : " ")
            }
        }
        // A family word named with its version names that id ("opus 4.8" -> claude-opus-4-8; v2's own rewrite).
        body = RoutingIntent.versionQualifiedModelIDs(body, knownModelIDs: knownModelIDs)
        let rest = strippingMarkers(body)
        let cues = cues(rest)
        var words = find(in: body, quoted: false, correction: correction), efforts = effortWords(rest, correction: correction)
        // A change of model with no target, as the whole rest ("모델 바꿔줘", "change the model"): which model.
        let whole = rest.replacingOccurrences(of: #"[\s.!~。]+$"#, with: "", options: .regularExpression)
        if matches(whole, changeOnly) { words.append(RoutingWord(kind: .anotherModel, text: whole, value: nil, quoted: false)) }
        if !cues.isEmpty {
            for content in quoted {
                let inner = RoutingIntent.versionQualifiedModelIDs(content, knownModelIDs: knownModelIDs)
                // S6-L74: "모델"/"model" count only outside quotes and code (a quoted one names no model).
                words += find(in: inner, quoted: true, correction: false)
                efforts += effortWords(inner, correction: correction)
            }
        }
        return Analysis(scan: body, rest: rest, removedData: removedData, words: words, cues: cues, efforts: efforts)
    }

    /// Provider names, every spelling the App and v2 know (`ProviderNameAliases`, v2's provider words), longest
    /// first. Bare GPT names consumer ChatGPT, as in the fan-out table.
    static let providerPatterns: [(provider: String, pattern: String)] = [
        ("chatgpt", #"(?<![a-z])(?:chat[\s\-]?gpt|gpt[\s\-]?chat|codex[\s\-]+chat)(?![a-z])|챗\s*(?:gpt|지?피티)|채팅\s*gpt|채찌(?:피티)?|코덱스\s*채팅"#),
        ("claude", #"(?<![a-z])claude(?:[\s\-]?code)?(?![a-z])|(?:클로[드더즈]|클라우드(?!플레어))(?:\s*코드)?"#),
        ("codex", #"(?<![a-z])codex(?![a-z])|코[덱댁][스세]|코덱센트|코덱선트|코덱"#),
        ("chatgpt", #"(?<![a-z])gpt(?![a-z])|지피티|쥐피티"#),
    ]
    /// "다른/딴 모델", "another/a different/other model" (the decision's), a comparative with "모델"/"model", and
    /// (S6-L74, S3C-3) "타 모델".
    static let anotherModelPattern = #"(?:다른|딴)\s*모델|(?<![가-힣])타\s*모델|더\s*(?:좋은|나은|센|강한|싼|저렴한|빠른|큰|작은|가벼운|똑똑한|높은|낮은)\s*모델|(?<![a-z])(?:another|a\s+different|different|other|(?:a\s+)?(?:better|cheaper|faster|smaller|bigger|larger|stronger|weaker|lighter|smarter|newer))\s+models?(?![a-z])"#
    /// A change of model with no target when it is the whole correction ("모델 바꿔줘", "change the model"): it asks
    /// which model. (S6-L74: "모델" and "model" in any other correction are `genericModelPattern`.)
    static let changeOnly = #"^(?:모델\s*(?:을|를)?\s*(?:좀\s*)?(?:바꿔|변경해|교체해)\s*(?:줘요?|주세요|줄래요?\??|봐요?|요)?|(?:change|switch|swap)\s+(?:the\s+)?models?(?:\s+please)?)$"#
    /// "제일/가장/최고 좋은·센·강한 모델", "best/strongest/smartest/most capable model" (the decision's), and their kin:
    /// the round-3c phrases (`superlative3c`), and lead decision S6-L76 (fix round 3e; S3D-V4: a superlative needs
    /// 모델/model or a directive) for S6-L74's recall (S3C-3):
    /// - a head word (제일, 젤, 가장, 최고, 최상, 최신, 최강, 최첨단; glued: 최상위, 최고급), up to two words that describe
    ///   (`superlativeGap`: "가장 큰 모델", "최고 성능의 모델", "가장 최신 모델", "가장 많이 쓰는 모델"), then the word 모델
    ///   (never 모델링, 모델러, 모델명) where a particle, a directive, a cue, punctuation or the end follows it (never a
    ///   noun or 의: "가장 중요한 데이터 모델을", "제일 많이 쓰는 모델 클래스", "최신 모델의 구조" are content);
    /// - best, biggest, largest, latest, newest, strongest, smartest, cheapest, fastest, smallest, greatest, highest,
    ///   "most X", top(-tier), high-end, flagship before model(s), never before a noun of the code or the news ("latest
    ///   model changes", "the largest model file", "latest model architecture");
    /// - with a directive and no 모델: "제일 좋은 걸로 해줘", "최신 걸로 돌려줘", "use the best one", "switch to the
    ///   latest".
    static let superlativePattern = superlative3c + "|" + superlative3eKorean + "|" + superlative3eEnglish + "|" + superlative3eDirective
    /// The round-3c phrases (d35a2237), kept as they were.
    static let superlative3c = #"(?:(?:제일|젤|가장)\s*(?:좋은|센|강한|똑똑한|뛰어난|비싼|성능\s*좋은)|최고(?:로)?\s*(?:좋은|센|강한|똑똑한)?|최강|최상(?:의|급)?)\s*(?:의\s*)?모델|(?<![a-z])(?:best|strongest|smartest|top|flagship|most\s+(?:capable|powerful|intelligent|advanced))\s+(?:available\s+)?models?(?![a-z])"#
    static let superlativeHead = #"(?:제일|젤|가장|최고|최상|최신|최강|최첨단)[가-힣]*"#
    /// A word that describes: an adnominal (an ㄴ-final syllable: 큰, 좋은, 최신, 쓰는), a 의 form, a Latin or digit
    /// token, or a degree adverb.
    static let superlativeGap = #"(?:\s+(?:[가-힣]*["# + nieunFinal + #"]|[가-힣]+의|[a-z0-9.\-]+|많이|잘|자주|빨리|높게|좋게)){0,2}?"#
    static let superlative3eKorean = superlativeHead + superlativeGap + #"\s*(?:의\s*)?모델(?![링러명])(?=\s*(?:으로|로|은|는|이|가|을|를|만|도|한테|에게|께|이랑|랑|와|과|하고|보다|처럼|이나|나|요)(?![가-힣])|\s*(?:으로|로|한테|에게)\s*[가-힣]|\s*(?:써|쓰|사용|돌려|돌리|실행|시켜|시키|맡겨|맡기|바꿔|변경|교체|말고|말구|말곤|빼|제외|대신|아니|싫)|\s*[,.!?~。…]|\s*$)"#
    static let superlative3eEnglish = #"(?<![a-z])(?:best|biggest|largest|latest|newest|strongest|smartest|cheapest|fastest|smallest|greatest|highest|most\s+[a-z]+|top(?:[\s\-]tier)?|high[\s\-]end|flagship)\s+(?:available\s+)?models?(?![a-z])(?!['’]?s?\s+(?:files?|class(?:es)?|changes?|architectures?|weights?|cards?|config(?:s|uration)?|registry|schemas?|fields?|definitions?|layers?|code|paths?|names?|lists?|director(?:y|ies)|folders?|objects?|instances?|data|outputs?|loaders?|param(?:eter)?s?|sizes?|versions?|releases?|launch(?:es)?|updates?|news|trends?|comparisons?|benchmarks?|training|evals?|evaluations?|performance|accuracy|results?|tests?)(?![a-z]))"#
    static let superlative3eDirective = superlativeHead + superlativeGap + #"\s*(?:걸로|거로|것으로|놈으로|녀석으로|애로|버전으로)\s*(?:해|돌려|돌리|실행|바꿔|변경|교체|써|쓰|사용|시켜|맡겨)|(?<![a-z])(?:use|switch\s+to|go\s+with|run\s+(?:it|this)\s+(?:on|with)|try)\s+(?:the\s+)?(?:best|biggest|largest|latest|newest|strongest|smartest|cheapest|fastest|most\s+(?:capable|powerful|intelligent|advanced|expensive|recent))(?:\s+(?:one|version|available\s+one))?(?=\s*(?:$|[,.!?;]|instead(?![a-z])|please(?![a-z])|for\s|to\s|then(?![a-z])))"#
    /// Every Hangul syllable whose final consonant is ㄴ (큰, 좋은, 신, 는 …).
    static let nieunFinal = String((0..<399).map { Character(Unicode.Scalar(0xAC00 + $0 * 28 + 4)!) })
    /// S6-L74 (S3C-1): a Korean family spelling glued to Hangul on either side ("그냥오퍼스로", "다시소네트로") when a
    /// particle, 모델 or a directive follows ("솔한테", "테라에게", "솔로", "테라모델로"). Never "콘솔"/"칫솔". A
    /// found word only refuses: a template reads the legacy spellings (`RoutingIntent.familyWords`), so "솔로 해줘"
    /// never binds sol.
    /// S6-L76 (fix round 3e; S3D-2, S3D-V1): also 요, 쪽 and 나 ("솔요", "테라쪽으로", "솔나 써"), and a cue glued
    /// after the spelling ("테라말고", "솔빼고", "솔말고 해줘"); a spelling glued on its left with the directive, 모델,
    /// a cue or a version and a particle after white space ("그냥소네트 써줘", "다시테라 돌려줘", "그냥오퍼스 4.8로
    /// 해줘") is `leftGluedFamilyWords`.
    static let gluedFollower = #"\s*모델|으로|로|한테|에게|께|은|는|이|가|을|를|만|도|랑|와|과|하고|에서|에|의|보다|처럼|까지|부터|써|쓰|사용|돌려|돌리|실행|시켜|시키|맡겨|맡기|부탁|요|쪽|나|말고|말구|말곤|말아|말자|빼|제외|대신|안|못|아니|싫|그만|별로|패스|스킵|생략|없이|없애|금지"#
    static let koreanFamilySpellings: [(family: String, spelling: String)] = [
        ("fable", "페이블"), ("opus", "오[퍼푸]스"), ("sonnet", "소네트|소넷"), ("haiku", "하이쿠"), ("sol", "(?<![콘칫])솔"),
        ("luna", "루나"), ("terra", "테라"), ("astra", "아스트라"), ("daybreak", "데이브레이크"),
    ]
    static let gluedFamilyWords: [(family: String, pattern: String)] = koreanFamilySpellings.map {
        ($0.family, "(?:" + $0.spelling + ")(?=" + gluedFollower + ")")
    }
    static let spacedFollower = #"\s*v?[0-9]+(?:[.\-][0-9]+)*\s*(?:모델\s*)?(?:으로|로|한테|에게|께)|\s+(?:모델|써|쓰|사용|돌려|돌리|실행|시켜|시키|맡겨|맡기|부탁|말고|말구|말곤|빼|제외|대신)"#
    static let leftGluedFamilyWords: [(family: String, pattern: String)] = koreanFamilySpellings.map {
        ($0.family, "(?<=[가-힣])(?:" + $0.spelling + ")(?=" + spacedFollower + ")")
    }
    /// S6-L76 (S3D-5): English plural family words and GPTs ("the Sonnets", "no haikus", "GPTs"); the singular and the
    /// possessive are the legacy spellings ("Opus's", "the sonnet's").
    static let pluralFamilyWords: [(family: String, pattern: String)] = [
        ("fable", "fables"), ("opus", "opuses"), ("sonnet", "sonnets"), ("haiku", "haikus"), ("sol", "sols"), ("luna", "lunas"),
        ("terra", "terras"), ("astra", "astras"), ("daybreak", "daybreaks"),
    ].map { ($0.0, "(?<![a-z0-9])" + $0.1 + "(?![a-z])") }
    static let pluralProviderWords: [(provider: String, pattern: String)] = [
        ("chatgpt", #"(?<![a-z0-9])gpts(?![a-z])"#), ("claude", #"(?<![a-z0-9])claudes(?![a-z])"#), ("codex", #"(?<![a-z0-9])codexes(?![a-z])"#),
    ]
    /// S6-L74 (S3C-2, S3C-3, S3C-7): "모델" and "model(s)" as words of their own are routing words in a correction
    /// ("그 모델 말고", "that model", "a better model", "최신 모델", "모델 바꿔줘"); never inside a longer word ("모델링",
    /// "데이터모델", "remodel"), a path or a file name ("src/model/user.ts", "model.py").
    static let genericModelPattern = #"(?<![가-힣])모델(?![링러명])|(?<![a-z0-9_\-/.])models?(?![a-z0-9_\-/]|\.[a-z0-9])"#
    /// S6-L76 (S3D-4): 모델 glued to a determiner ("그모델 말고", "이모델 쓰지 마", "기존모델은 빼"), in a correction.
    static let determinerModelPattern = #"(?<![가-힣])(?:그|이|저|요|고|조|지금|현재|기존|원래|이전|아까|방금|같은|이번|다음|새|옛|예전|그런|이런|저런|해당)모델(?![링러명])"#

    /// `correction`: also the generic "모델"/"model" words (S6-L74: in a correction; S6-L76: 모델 glued to a
    /// determiner).
    static func find(in body: String, quoted: Bool, correction: Bool) -> [RoutingWord] {
        let ns = body as NSString
        var found: [(range: NSRange, word: RoutingWord)] = []
        func free(_ range: NSRange) -> Bool { !found.contains { NSIntersectionRange($0.range, range).length > 0 } }
        func add(_ kind: Kind, _ range: NSRange, _ value: String?, glued: Bool = false) {
            let text = ns.substring(with: range)
            var word = RoutingWord(kind: kind, text: text, value: value ?? (kind == .id ? text : nil), quoted: quoted)
            word.glued = glued
            found.append((range, word))
        }
        for range in ranges(RoutingIntent.modelIDToken, in: body) { add(.id, range, nil) }
        for range in ranges(superlativePattern, in: body) where free(range) { add(.superlative, range, nil) }
        for range in ranges(anotherModelPattern, in: body) where free(range) { add(.anotherModel, range, nil) }
        for (provider, pattern) in providerPatterns {
            for range in ranges(pattern, in: body) where free(range) { add(.provider, range, provider) }
        }
        for (family, pattern) in RoutingIntent.familyWords {
            for range in ranges(pattern, in: body) where free(range) { add(.family, range, family) }
        }
        // The recall spellings (S6-L74, S6-L76): no legacy reading reads them, so they only refuse (`glued`).
        for (family, pattern) in gluedFamilyWords + leftGluedFamilyWords + pluralFamilyWords {
            for range in ranges(pattern, in: body) where free(range) { add(.family, range, family, glued: true) }
        }
        for (provider, pattern) in pluralProviderWords {
            for range in ranges(pattern, in: body) where free(range) { add(.provider, range, provider, glued: true) }
        }
        if correction {
            for pattern in [genericModelPattern, determinerModelPattern] {
                for range in ranges(pattern, in: body) where free(range) { add(.model, range, nil) }
            }
        }
        return found.sorted { $0.range.location < $1.range.location }.map(\.word)
    }

    // MARK: Leading marker, effort words

    /// S6-L66: a leading correction marker (그게 아니라, 아니, 아니야, 아니고, 그게 아니고, actually, no) and filler
    /// words (그냥, 그럼, 그러면, 좀, just, then, ok, okay), in any order. "no" only before punctuation ("No, use
    /// X"), never as "no X".
    static let leadingWord = #"^\s*(?:(?:그게\s*아니라|그게\s*아니고|아니야|아니고|아니|그러면|그럼|그냥|좀)(?=[\s,.!~。:;…]|$)|(?:actually|okay|just|then|ok)(?![a-z])|no(?=\s*[,.!~。:;…]))[\s,.!~。:;…]*"#
    static func strippingMarkers(_ text: String) -> String {
        var rest = text
        while let range = rest.range(of: leadingWord, options: .regularExpression), range.lowerBound == rest.startIndex,
              !range.isEmpty { rest = String(rest[range.upperBound...]) }
        return rest
    }

    /// S6-L68: the words a correction or a route speaks of effort with: the legacy effort lexicon (every spelling)
    /// and the reasoning words.
    static let reasoningWords = #"리즈닝|추론|(?<![a-z])(?:reasoning|effort|thinking)(?![a-z])"#
    /// Lead decisions S6-L75 and S6-L76 (fix round 3e): every occurrence of the legacy effort lexicon (every
    /// spelling) and every reasoning word counts, as at d35a2237, so a correction or a route that excludes an
    /// effort is refused (unavailable) whenever it has a cue: the effort its task names, an older segment's, or the
    /// one it would run at without one (the model's native ceiling: "Actually, not max", "max 말고 설명해줘").
    /// S6-L76's gate (no row moves toward running against the installed d35a2237) keeps d35a2237's refusals of
    /// texts such as "최대한 짧게, 표는 빼고" (S6-L74's narrower reading, round 3d, bound them). A correction also
    /// counts the Korean effort spellings glued to a particle (S6-L76, S3D-3: "맥스는 과해", "맥스로 하지 마",
    /// "하이는 과해"; `gluedEffortWords`).
    static func effortWords(_ text: String, correction: Bool) -> [String] {
        let ns = text as NSString
        var found: [(Int, String)] = []
        let patterns = RoutingIntent.effortWords.map(\.pattern) + (correction ? [gluedEffortWords] : []) + [reasoningWords]
        for pattern in patterns {
            for range in ranges(pattern, in: text) where !found.contains(where: { $0.0 == range.location }) {
                found.append((range.location, ns.substring(with: range)))
            }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }
    /// S6-L76 (S3D-3): the Korean effort spellings the legacy lexicon reads only before a non-Hangul character
    /// (엑스하이, 맥스, 하이, 미디엄, 로우), glued to a particle or a cue.
    static let gluedEffortWords = #"(?<![가-힣])(?:엑스\s?하이|맥스|하이|미디엄|로우)(?=으로|로|는|은|를|을|가|이|도|만|랑|하고|까지|면|에|의|보다|처럼|만큼|요|쪽|나|말고|빼|대신|안|못)"#

    // MARK: Templates (S6-L66)

    static let target = "(" + RoutingIntent.modelIDToken + "|" + providerPatterns.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") +
        "|" + RoutingIntent.familyWords.map { "(?:" + $0.pattern + ")" }.joined(separator: "|") + ")"
    /// E: one effort value.
    static let effortValue = #"(x[\s\-]?high|extra[\s\-]?high|xhigh|max(?:imum)?|high|medium|low|ultra|엑스\s*하이|맥스|하이|미디엄|로우|울트라)"#
    static let modelWord = #"(?:\s*모델)?"#
    /// The optional ending: 줘, 주세요, 줄래, 봐, 요 (with 요 after 줘, 줄래 and 봐; "?" after 줄래).
    static let ending = #"\s*(?:줘요?|주세요|줄래요?\??|봐요?|요)?"#
    static let toVerb = #"\s*(?:으로|로)\s*(?:해|돌려|실행해|바꿔)"#
    /// The templates, on the rest after the marker and fillers and before trailing punctuation:
    /// `T( 모델)?(으)로 (해|돌려|실행해|바꿔)`, `T( 모델)?(한테|에게|께) (시켜|맡겨|부탁해)`,
    /// `T( 모델)? (써|사용해|돌려|실행해)` (each with an ending, spacing free), `use T( instead)?( please)?`,
    /// `switch to T`, `run (it|this) (on|with) T`, and with one effort phrase: `T E(으)로 해줘`,
    /// `T로 리즈닝 E로 해줘`, `T 리즈닝 E로 해줘`, `use T (at|with) E( reasoning)?`.
    static let templates: [String] = [
        "^" + target + modelWord + toVerb + ending + "$",
        "^" + target + modelWord + #"\s*(?:한테|에게|께)\s*(?:시켜|맡겨|부탁해)"# + ending + "$",
        "^" + target + modelWord + #"\s*(?:써|사용해|돌려|실행해)"# + ending + "$",
        "^" + target + modelWord + #"\s*"# + effortValue + toVerb + ending + "$",
        "^" + target + modelWord + #"\s*(?:으로|로)\s*(?:리즈닝|추론)\s*"# + effortValue + toVerb + ending + "$",
        "^" + target + modelWord + #"\s*(?:리즈닝|추론)\s*"# + effortValue + toVerb + ending + "$",
        #"^use\s+"# + target + #"(?:\s+instead)?(?:\s+please)?$"#,
        #"^switch\s+to\s+"# + target + "$",
        #"^run\s+(?:it|this)\s+(?:on|with)\s+"# + target + "$",
        #"^use\s+"# + target + #"\s+(?:at|with)\s+"# + effortValue + #"(?:\s+(?:reasoning|effort))?$"#,
    ]
    /// The one template the whole rest is: its target and its effort.
    static func template(_ rest: String) -> (Target, String?)? {
        let text = rest.replacingOccurrences(of: #"[\s.!~。]+$"#, with: "", options: .regularExpression)
        let ns = text as NSString
        for pattern in templates {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { continue }
            let word = ns.substring(with: match.range(at: 1))
            let effort = match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound
                ? canonicalEffort(ns.substring(with: match.range(at: 2))) : nil
            if matches(word, "^" + RoutingIntent.modelIDToken + "$") { return (.id(word), effort) }
            if let provider = providerPatterns.first(where: { matches(word, "^(?:" + $0.pattern + ")$") })?.provider {
                return (.provider(provider), effort)
            }
            if let family = RoutingIntent.familyWords.first(where: { matches(word, "^(?:" + $0.pattern + ")$") })?.family {
                return (.family(family), effort)
            }
        }
        return nil
    }
    static func canonicalEffort(_ word: String) -> String? {
        let value = word.replacingOccurrences(of: #"[\s\-]"#, with: "", options: .regularExpression)
        switch value {
        case "xhigh", "extrahigh", "엑스하이": return "xhigh"
        case "max", "maximum", "맥스": return "max"
        case "high", "하이": return "high"
        case "medium", "미디엄": return "medium"
        case "low", "로우": return "low"
        case "ultra", "울트라": return "ultra"
        default: return nil
        }
    }

    // MARK: Sentences

    /// The sentence of a refused correction (or, `route`, an unavailable route), in the given language. It names
    /// the routing words found and says how to say it; "another model", a superlative and (S6-L74) "모델"/"model"
    /// alone ask which model.
    static func sentence(_ words: [RoutingWord], cues: [String], knownModelIDs: Set<String>, korean: Bool, route: Bool, prefixed: Bool = false) -> String {
        let subjectKO = route ? "이 경로의 지시" : "고쳐 말한 문장", subjectEN = route ? "This route's instruction" : "The correction"
        let outcomeKO = route ? "이 경로는 실행하지 않았어" : "아무것도 실행하지 않았어"
        let outcomeEN = route ? "this route was not run" : "nothing was run"
        // S6D-L3: after `earlierPrefix` the clause that says nothing was run is dropped (never for a route).
        let short = prefixed && !route
        if let phrase = words.first(where: { [.anotherModel, .superlative].contains($0.kind) }) {
            return korean
                ? "\(subjectKO)의 '\(shown(phrase.text))'은(는) 어떤 모델인지 정하지 않\(short ? "았어" : "아서 \(outcomeKO)"). 쓸 모델을 '모델 이름으로 해줘'처럼 말해 줘."
                : "'\(shown(phrase.text))' in \(route ? "this route's instruction" : "the correction") does not say which model\(short ? "" : ", so \(outcomeEN)"). Please name the model to use, for example 'use <model id>'."
        }
        // S6-L74: beside a word that names a model, a generic "모델"/"model" is not named; alone, it asks which model.
        let unique = distinct(words.contains(where: { $0.kind != .model }) ? words.filter { $0.kind != .model } : words)
        let list = listed(unique.map(\.text), korean: korean)
        if let cue = cues.first {
            return korean
                ? "\(subjectKO)에 \(list)과(와) '\(shown(cue))'이(가) 함께 있어서 모델을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없\(short ? "어" : "어서 \(outcomeKO)"). 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 \(route ? "적어" : "보내") 줘."
                : "\(subjectEN) contains \(list) together with '\(shown(cue))', which reads as excluding a model or setting a condition. That cannot be applied yet\(short ? "" : ", so \(outcomeEN)"). To choose the model, \(route ? "write" : "send") only the one to use, for example 'use <model>'."
        }
        if let word = unique.first, unique.allSatisfy({ $0.kind == .model }) {
            let text = shown(word.text)
            return korean
                ? "\(subjectKO)의 '\(text)'은(는) 어떤 모델인지 정하지 않\(short ? "았어" : "아서 \(outcomeKO)"). 모델을 바꾸려면 쓸 모델을 '모델 이름으로 해줘'처럼 그 말만 \(route ? "적어" : "보내") 주고, 내용일 뿐이면 '\(text)'를 따옴표로 감싸 줘."
                : "'\(text)' in \(route ? "this route's instruction" : "the correction") does not say which model\(short ? "" : ", so \(outcomeEN)"). To change the model, \(route ? "write" : "send") only the one to use, for example 'use <model id>'; if it is only text, put '\(text)' in quotes."
        }
        if unique.count == 1, let word = unique.first {
            if word.kind == .id, !knownModelIDs.contains(where: { $0.lowercased() == word.text }) {
                return unregisteredSentence(word.text, knownModelIDs: knownModelIDs, korean: korean)
            }
            if word.kind == .provider, word.value == "chatgpt" {
                return RoutingIntent.message(for: .unsupportedSurface, knownModelIDs: knownModelIDs, korean: korean)
            }
            let how = howTo(word, korean: korean), text = shown(word.text)
            return korean
                ? "\(subjectKO)에 '\(text)'이(가) 있어서 \(route ? "그 모델로 실행하라는" : "모델을 바꾸라는") 말인지 확실하지 않아\(route ? "서 이 경로는 실행하지 않았어" : ""). \(route ? "그 모델로 실행하려면" : "모델을 바꾸려면") '\(how)'처럼 그 말만 \(route ? "적어" : "보내") 주고, 내용일 뿐이면 '\(text)'를 따옴표로 감싸 줘."
                : "\(subjectEN) contains '\(text)', so it is not certain that it asks to \(route ? "run on it, and this route was not run" : "change the model"). To \(route ? "run on it" : "change the model"), \(route ? "write" : "send") only '\(how)'; if it is only text, put '\(text)' in quotes."
        }
        return korean
            ? "\(subjectKO)에 \(list)이(가) 있어서 어느 모델을 쓰라는 말인지 확실하지 않아\(route ? "서 이 경로는 실행하지 않았어" : ""). 모델을 정하려면 쓸 모델 하나만 '모델 이름으로 해줘'처럼 \(route ? "적어" : "보내") 주고, 내용일 뿐이면 따옴표로 감싸 줘."
            : "\(subjectEN) contains \(list), so it is not certain which model it asks for\(route ? ", and this route was not run" : ""). To choose the model, \(route ? "write" : "send") only the one to use, for example 'use <model>'; if they are only text, put them in quotes."
    }

    /// S6-L68: an effort-only correction (or route) with a cue. Lead decision S6D-L4d (fix design T3, S6-L83's marker
    /// rule): a correction's example carries the correction marker, so that sent as written it amends the task
    /// (`ExecutionSteering.isDirectCorrection`); a route's example does not.
    static func effortSentence(_ efforts: [String], cue: String, korean: Bool, route: Bool, prefixed: Bool = false) -> String {
        let short = prefixed && !route
        let exampleKO = route ? "리즈닝 high로 해줘" : "그게 아니라 리즈닝 high로 해줘"
        let exampleEN = route ? "reasoning: high" : "Actually, reasoning: high"
        let list = listed(efforts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, korean: korean)
        return korean
            ? "\(route ? "이 경로의 지시" : "고쳐 말한 문장")에 \(list)과(와) '\(shown(cue))'이(가) 함께 있어서 리즈닝을 빼거나 조건을 거는 말로 보여. 그런 지시는 아직 따를 수 없\(short ? "어" : "어서 " + (route ? "이 경로는 실행하지 않았어" : "아무것도 실행하지 않았어")). 리즈닝을 바꾸려면 '\(exampleKO)'처럼 쓸 값 하나만 \(route ? "적어" : "보내") 줘 (low, medium, high, xhigh, max, ultra)."
            : "\(route ? "This route's instruction" : "The correction") mentions \(list) together with '\(shown(cue))', which reads as excluding a reasoning level or setting a condition. That cannot be applied yet\(short ? "" : ", so " + (route ? "this route was not run" : "nothing was run")). To change the reasoning, \(route ? "write" : "send") only the level to use, for example '\(exampleEN)' (low, medium, high, xhigh, max or ultra)."
    }

    /// An id this host does not have: v2's own sentence (it names the registered ids of its family), and how to
    /// mark it as text.
    static func unregisteredSentence(_ id: String, knownModelIDs: Set<String>, korean: Bool) -> String {
        RoutingIntent.message(for: .unregisteredModel(id: shown(id), family: RoutingIntent.familyOf(id: id)), knownModelIDs: knownModelIDs, korean: korean) +
            (korean ? " 모델 이름이 아니라 글자일 뿐이라면 따옴표로 감싸 줘." : " If it is only text and not a model name, put it in quotes.")
    }

    /// How to say one routing word as a template the App and the builder both read.
    static func howTo(_ word: RoutingWord, korean: Bool) -> String {
        if word.kind == .provider {
            switch word.value {
            case "codex": return korean ? "코덱스로 해줘" : "use codex"
            default: return korean ? "클로드로 해줘" : "use claude"
            }
        }
        let text = shown(word.text)
        // S6-L74: a family spelling the templates do not read before a particle ("솔로" is "solo") is said in a
        // form they read ("솔 모델로 해줘"), never one that is refused again.
        if korean, word.kind == .family, let family = word.value {
            for candidate in [text + instrumental(text) + " 해줘", text + " 모델로 해줘", family + instrumental(family) + " 해줘"] {
                if let (target, _) = template(candidate), target == .family(family) { return candidate }
            }
        }
        return korean ? text + instrumental(text) + " 해줘" : "use " + text
    }

    /// Whatever the owner pasted, a refusal stays within Core's `catalog_refusal` bound (2,048 UTF-8 bytes, as in
    /// 8563580b): at most `maximumListed` words are named, then how many more, and each word or cue is shown in at
    /// most `maximumShown` characters, with every run of white space as one space. (Not in the decisions: a pasted
    /// configuration with many ids, or one very long id-shaped token, would otherwise make Core reject the refusal.)
    static let maximumListed = 5, maximumShown = 48
    static func shown(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return flat.count <= maximumShown ? flat : String(flat.prefix(maximumShown - 1)) + "…"
    }
    static func listed(_ texts: [String], korean: Bool) -> String {
        let named = texts.prefix(maximumListed).map { "'\(shown($0))'" }.joined(separator: ", ")
        let more = texts.count - min(texts.count, maximumListed)
        return more == 0 ? named : named + (korean ? " 외 \(more)개" : " and \(more) more")
    }
    /// The particle (으)로 after a word: 으로 after a final consonant other than ㄹ (and after 0, 3, 6), else 로.
    static func instrumental(_ word: String) -> String {
        guard let last = word.unicodeScalars.last else { return "로" }
        if (0xAC00...0xD7A3).contains(last.value) {
            let final = (last.value - 0xAC00) % 28
            return final == 0 || final == 8 ? "로" : "으로"
        }
        return ["0", "3", "6"].contains(Character(last)) ? "으로" : "로"
    }
    static func providerLabel(_ provider: String) -> String {
        switch provider { case "codex": return "Codex"; case "claude", "claude-chat": return "Claude"; default: return provider }
    }

    // MARK: Helpers

    static func distinct(_ words: [RoutingWord]) -> [RoutingWord] {
        words.reduce(into: [RoutingWord]()) { result, word in
            if !result.contains(where: { $0.kind == word.kind && $0.text == word.text }) { result.append(word) }
        }
    }
    static func ranges(_ pattern: String, in text: String) -> [NSRange] {
        (try? NSRegularExpression(pattern: pattern))?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range) ?? []
    }
    static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
}
