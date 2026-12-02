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
        -> (exact: B.V1ExactReading, words: RoutingIntent.ModelWords) {
        let reading = RoutingIntent.parseV2ModelWords(text, knownModelIDs: known)
        let named = reading.words.exactIDSetting || (mentions && reading.words.exactIDMention)
        guard reading.intent.valid, reading.intent.state == "resolved" else { return (named ? .unresolved(text) : .none, reading.words) }
        guard let model = reading.intent.exactModel else { return (.none, reading.words) }
        let scoped = B.modelProvider(model, input).map { B.providerSurfaces($0).contains(where: { B.admits(preference: input.providerPreference, surface: $0) }) }
        return (scoped == true ? .exact(model) : .outOfScope(model), reading.words)
    }

    /// The reading of a continuation's `segments` (latest first, the last one the original): 6b's reading of every
    /// segment, read once, then the latest correction's answer gate on it (S6D-L16); `legacy` (the whole text's legacy
    /// reading) when no segment speaks about the model.
    static func read(_ input: B.Input, segments: [String], known: Set<String>, legacy: RoutingIntent, outputLanguage: String) -> Reading {
        // Fix design T5-D1 (with S6D-L14, FIXES-8A A-2/A-n3, cross-release-2 and D6): one language per correction thread,
        // the one request-language rule's on the whole request (`OS1ReplyLanguage.sentenceIsKorean`); every sentence this
        // reading writes takes it, so it is the language of the receipt note, the CLI reply and explicitConstraintMessage.
        let korean = OS1ReplyLanguage.sentenceIsKorean(for: input.request, outputLanguage: outputLanguage)
        // Fix design T4-D1 (proposed S6D-L16, amends S6-L78, S6-L79 and S6D-L7): 6b's reading of the whole continuation,
        // read once, first; it reads no answer, and the latest correction reads as none in it.
        let reading = readSegments(segments[...], input: input, known: known, korean: korean)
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
                if olderConstraint(older, basis) == true {
                    let codex = exampleNamesCodex(older, basis, input: input)  // the thread's `korean` (T5-D1)
                    // Fix design T6-2: on Claude chat with no chat row, the sentence names the full lane.
                    let chatClosed = B.normalizedPreference(input.providerPreference) == "claude-chat" && !B.chatRowsAllowed(input)
                    // Lead decision S6D-L16 (option b): the 6c refusal's model example takes the leveled form when the plain one,
                    // sent as the next correction, would not run; the check reads that thread by words only.
                    let leveled = nothing && !plainModelExampleRuns(input, codex: codex, korean: korean, outputLanguage: outputLanguage)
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
    static func plainModelExampleRuns(_ input: B.Input, codex: Bool, korean: Bool, outputLanguage: String) -> Bool {
        let example = CorrectionCheck.modelExample(codex ? "sol" : "opus", korean: korean, leveled: false)
        var next = input
        next.request = ExecutionSteering.continuation(original: input.request, correction: example)
        next.correctionCheck = nil
        let task = B.normalizedPreference(input.providerPreference)
        let taskProvider: String? = task == "codex" ? "codex" : ["claude", "claude-chat"].contains(task) ? "claude" : nil
        let latest = B.continuationSegments(input.request).first ?? input.request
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
    static func olderConstraint(_ older: ArraySlice<String>, _ reading: Reading?) -> Bool? {
        if let reading {
            switch reading.exact {
            case .refused, .unresolved: return nil
            case .exact, .outOfScope: return true
            case .none: break
            }
            if reading.intent.exactModel != nil || reading.intent.modelFamily != nil || reading.intent.effort != nil { return true }
        }
        return older.contains { segment in
            let words = RoutingIntent.parse(segment)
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
    static func readSegments(_ segments: ArraySlice<String>, input: B.Input, known: Set<String>, korean: Bool) -> Reading? {
        let task = B.normalizedPreference(input.providerPreference)
        // Lead decision S6D-L5 (release 6d, item 4) as fix design T7-D1 amends it: the owner's tile ("codex", "claude"; nil
        // on Auto). A provider the App derives from the words on the Auto tile is never a tile: the builder recognises the
        // tile by the App's own Auto rule (critic conflict 19, `ProviderRequest.autoProvider` over the whole continuation).
        let taskProvider: String? = task == "codex" ? "codex" : ["claude", "claude-chat"].contains(task) ? "claude" : nil
        let tile: String? = taskProvider.flatMap { ProviderRequest.autoProvider(forExecutionRequest: input.request, latest: B.continuationSegments(input.request).first ?? input.request) == $0 ? nil : $0 }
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
                let effort = segments[segments.startIndex...index].lazy.compactMap { RoutingIntent.parse($0).effort }.first
                let own = exactReading(segment, mentions: true, input: input, known: known), words = RoutingIntent.parse(segment)
                guard own.words.any || words.modelFamily != nil else { continue }
                if own.words.exactID {
                    switch own.exact {
                    case .exact(let model): return (own.exact, RoutingIntent(effort: effort, exactModel: model))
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
                    return scoped == true ? (.exact(model), RoutingIntent(effort: effort, exactModel: model))
                        : (.outOfScope(model), RoutingIntent(effort: effort))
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
