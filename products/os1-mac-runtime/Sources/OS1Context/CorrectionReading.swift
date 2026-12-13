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

    static func blanked(_ scan: B.HeldScan) -> String {
        // Replace in place in UTF-16 coordinates; overlapping spans are harmless.
        let body = NSMutableString(string: scan.body)
        for name in scan.names where name.range.location != NSNotFound {
            body.replaceCharacters(in: name.range, with: String(repeating: " ", count: name.range.length))
        }
        return body as String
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

    static let heldFront = RIPattern(#"^\s*(?:이번엔|이번에는|그럼|자|음|좋아|오케이|ok|okay|now|please|이제|일단|다시)\s*,?\s*$"#)
    static let heldHeadSetting = RIPattern(#"^(\[[^\]]*\])?\s*(xhigh|high|max|low|medium|ultracode|ultrafast|ultra|minimal|none|persistent|fast|standard|priority|엑스하이|하이|미디엄|로우|울트라코드|울트라패스트|울트라(?!\s+패스트)|최대|패스트|스탠다드)\s*(?:으로|로|[,:]|$)"#)
    static let heldHeadSuffix = RIPattern(#"^(\[[^\]]*\])(?:으로|로)"#)
    static let heldSuffix = RIPattern(#"^\[[^\]]*\]"#)

    /// Only the normalized scan owns the ranges. Locate the corresponding
    /// bracket in the raw spelling by comparing normalized prefix lengths.
    private static func rawSuffix(_ raw: String, at normalizedOffset: Int) -> String? {
        let source = raw as NSString
        var remaining = NSRange(location: 0, length: source.length)
        while remaining.length > 0 {
            let open = source.range(of: "[", options: .literal, range: remaining)
            guard open.location != NSNotFound else { return nil }
            let prefix = source.substring(to: open.location).precomposedStringWithCanonicalMapping.lowercased()
            let offset = (prefix as NSString).length
            if offset > normalizedOffset { return nil }
            remaining = NSRange(location: NSMaxRange(open), length: source.length - NSMaxRange(open))
            if offset == normalizedOffset {
                let close = source.range(of: "]", options: .literal, range: remaining)
                guard close.location != NSNotFound else { return nil }
                return source.substring(with: NSRange(location: open.location, length: NSMaxRange(close) - open.location))
            }
        }
        return nil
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
            let suffix = setting.range(at: 1)
            return (first.model, ns.substring(with: setting.range(at: 2)), suffix.location == NSNotFound ? nil : rawSuffix(raw, at: start + suffix.location))
        }
        if heldHeadSuffix.test(rest) { return (first.model, nil, rawSuffix(raw, at: start)) }
        return nil
    }

    enum HeldOutcome { case bind(model: String, v2Effort: String?), hold(String), blank(String), netOnly }

    static func heldOutcome(text: String, raw: String, scan supplied: B.HeldScan?, input: B.Input, known: Set<String>,
                            amendment: Bool, korean: @autoclosure () -> Bool) -> HeldOutcome? {
        func scanRaw() -> B.HeldScan? { raw == text ? supplied : B.heldNameScan(raw, known: known) }
        let rawOnly = supplied == nil ? scanRaw() : nil
        guard supplied != nil || rawOnly != nil else { return nil }
        let scan = supplied ?? B.HeldScan(body: text.precomposedStringWithCanonicalMapping.lowercased(), names: [])
        let r = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        if r.intent.valid, r.intent.state == "resolved", let model = r.intent.exactModel,
           scan.names.contains(where: { !$0.suffixForm && $0.model == (ModelTiers.suffixBase(model) ?? model).lowercased() }) {
            return .bind(model: model, v2Effort: r.intent.effort)
        }
        let rawScan = rawOnly ?? scanRaw() ?? scan
        let head = heldHead(rawScan, raw: raw)
        if r.intent.state != "resolved", let model = heldCause(r.reason, scan, known: known) {
            let body = rawScan.body as NSString
            let suffix = rawScan.names.lazy.filter { !$0.suffixForm && $0.model == model && $0.range.location != NSNotFound }
                .compactMap { name -> String? in
                    let rest = body.substring(from: NSMaxRange(name.range))
                    return heldSuffix.test(rest) ? rawSuffix(raw, at: NSMaxRange(name.range)) : nil
                }.first
            return .hold(heldSentence(model: model, suffix: suffix, lexeme: head?.model == model ? head?.lexeme : nil,
                                      effort: RoutingIntent.parse(raw).effort, tier: input.serviceTierReading,
                                      input: input, known: known, amendment: amendment, korean: korean()))
        }
        if let head {
            return .hold(heldSentence(model: head.model, suffix: head.suffix, lexeme: head.lexeme,
                                      effort: RoutingIntent.parse(raw).effort, tier: input.serviceTierReading,
                                      input: input, known: known, amendment: amendment, korean: korean()))
        }
        if !scan.names.isEmpty, scan.names.allSatisfy({ $0.range.location == NSNotFound }) { return .netOnly }
        return .blank(blanked(scan))
    }

    struct HeldRefusal: Error { let sentence: String }

    static func exactEffort(model: String, legacy: String?, v2: String?, input: B.Input, korean: @autoclosure () -> Bool,
                            amendment: Bool) -> Result<String?, HeldRefusal> {
        guard isHeld(model) else { return .success(legacy) }
        let offered = B.offeredEfforts(model, input)
        if let unsupported = [v2, legacy].compactMap({ $0 }).first(where: { !offered.contains($0) }) {
            return .failure(HeldRefusal(sentence: notOffered(model, effort: unsupported, tier: nil, input: input, korean: korean(), amendment: amendment)))
        }
        if legacy == nil, let v2 { return .success(v2) }
        if let legacy, let v2, legacy != v2 {
            return .failure(HeldRefusal(sentence: twoReadings(model, legacy, v2, input: input, amendment: amendment, korean: korean())))
        }
        return .success(legacy)
    }

    static func heldBinding(model: String, legacy: String?, v2: String?, newer: String? = nil, input: B.Input,
                            korean: @autoclosure () -> Bool, amendment: Bool) -> Reading {
        // A newer effort replaces both readings of the older request, but must still be offered.
        switch exactEffort(model: model, legacy: newer ?? legacy, v2: newer == nil ? v2 : nil,
                           input: input, korean: korean(), amendment: amendment) {
        case .success(let effort): return (.exact(model), RoutingIntent(effort: effort, exactModel: model))
        case .failure(let refusal): return (.refused(refusal.sentence), RoutingIntent())
        }
    }

    static let heldEffortAliases = ["엑스하이": "xhigh", "하이": "high", "미디엄": "medium", "로우": "low",
                                    "울트라코드": "ultracode", "울트라": "ultra", "최대": "max"]
    static let heldTierAliases = ["fast": "priority", "패스트": "priority", "priority": "priority",
                                  "ultrafast": "ultrafast", "울트라패스트": "ultrafast", "standard": "default", "스탠다드": "default"]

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
        var quoted: String { "「" + text + "」" }
        var explicitAutoScope: Bool { paths.count == 1 && paths[0].tile == "auto" }
    }

    /// 8T-L24: one ordered gate for RUN, amendment correction and MENTION.
    /// This is a reader probe, not a dispatch. Rejected probes keep their
    /// refusal but do not render another sentence (and cannot recurse here).
    private static func verifiedExample(_ candidates: [ExampleCandidate], input: B.Input) -> ExampleCandidate? {
        let known = B.knownModelIDs(input)
        return candidates.first { candidate in
            candidate.paths.allSatisfy { path in
                var probe = input
                probe.heldExampleProbe = true
                probe.request = path.correction
                    ? ExecutionSteering.continuation(original: input.request, correction: candidate.text)
                    : candidate.text
                probe.providerPreference = path.tile
                if !path.correction { probe.providerCarried = false }
                probe.explicitRouteSurfaces = nil
                probe.explicitRouteIntents = nil
                probe.enableRoutingIntentV2 = path.marked
                probe.routingIntentPolicyVersion = path.marked ? RCCRuntimeContract.RoutingIntentV2.version : nil
                probe.correctionCheck = nil
                let speed = ServiceTierIntent.read(probe.request, knownModelIDs: known)
                guard speed.refusal == nil, speed.tier == candidate.tier else { return false }
                probe.intentText = speed.intentText == probe.request ? nil : speed.intentText
                probe.serviceTierReading = speed.tier
                probe.serviceTierRefusal = nil
                if let id = candidate.id {
                    guard admitsModel(id, probe),
                          candidate.effort.map({ B.offeredEfforts(id, probe).contains($0) }) ?? true,
                          candidate.tier.map({ runnableTier($0, model: id, input: probe) }) ?? true else { return false }
                }
                if path.marked {
                    guard let reading = B.intentV2(probe), reading.valid, reading.state == "resolved",
                          reading.modelFamily == nil, reading.allowedSurfaces.isEmpty,
                          !reading.requireNativeCeiling, reading.qualityTarget == nil else { return false }
                    return reading.exactModel == candidate.id && reading.effort == candidate.effort
                }
                let reading = B.v1Reading(probe)
                let expected = candidate.id.map { B.V1ExactReading.exact($0) } ?? .none
                return reading.exact == expected &&
                    reading.intent.exactModel == candidate.id && reading.intent.modelFamily == nil &&
                    reading.intent.effort == candidate.effort
            }
        }
    }

    private static func freshScopes(_ model: String, _ input: B.Input) -> [[ExamplePath]] {
        let tile = B.normalizedPreference(input.providerPreference)
        let auto = ExamplePath(tile: "auto")
        let marked = ExamplePath(tile: "auto", marked: true)
        if !admitsModel(model, input) {
            let provider = ExamplePath(tile: B.modelProvider(model, input) ?? tile)
            return [[auto, marked, provider], [provider], [marked], [auto]]
        }
        return tile == "auto" ? [[auto, marked], [auto], [marked]] : [[ExamplePath(tile: tile)], [marked]]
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
                                  korean: Bool, allowBase: Bool = true) -> ExampleCandidate? {
        let scopes = freshScopes(id, input)
        let bases = scopes.map { ExampleCandidate(text: baseExample(spelling, korean: korean), paths: $0, id: id, effort: nil, tier: nil) }
        guard let verifiedBase = verifiedExample(bases, input: input) else { return nil }
        guard effort != nil || tier != nil else { return allowBase ? verifiedBase : nil }
        // R5 heads carry one setting; the sentence tells the owner to retain
        // the other. Try the head before assignment and the named scope before
        // marked Auto. No effort-name exception selects a path.
        let encodedTier = effort == nil ? tier : nil
        let texts = settingExamples(spelling, effort: effort, tier: encodedTier, korean: korean)
        var candidates: [ExampleCandidate] = []
        for base in bases where verifiedExample([base], input: input) != nil {
            candidates += texts.map { ExampleCandidate(text: $0, paths: base.paths, id: id, effort: effort, tier: encodedTier) }
        }
        return verifiedExample(candidates, input: input) ?? (allowBase ? verifiedBase : nil)
    }

    private static func retainedSettings(_ advice: ExampleCandidate?, effort: String?, tier: String?, korean: Bool) -> String {
        guard let advice else { return "" }
        var note = ""
        if let effort, advice.effort != effort {
            note += korean ? " 리즈닝 '\(effort)' 지정은 그대로 두고 보내 줘." : " Keep the reasoning setting '\(effort)'."
        }
        if let tier, advice.tier != tier {
            note += korean ? " 속도 \(tierLabel(tier)) 지정은 그대로 두고 보내 줘." : " Keep the speed setting '\(tierLabel(tier))'."
        }
        return note
    }

    // STI masks speed inside display brackets; a bracket can also displace
    // an anchored reasoning head. Make the copied span explicit for settings.
    private static func settingCopyNote(_ advice: ExampleCandidate?, korean: Bool) -> String {
        guard let advice, advice.effort != nil || advice.tier != nil else { return "" }
        return korean ? " 예문의 괄호는 빼고 안의 문장만 보내 줘." : " Send only the text inside the example brackets."
    }

    private static func verifiedMention(_ model: String, input: B.Input, amendment: Bool, korean: Bool) -> String {
        let tile = B.normalizedPreference(input.providerPreference)
        var paths = [ExamplePath(tile: tile)]
        for path in [ExamplePath(tile: "auto"), ExamplePath(tile: "auto", marked: true)] +
            (freshScopes(model, input).first ?? []) where !paths.contains(path) {
            paths.append(path)
        }
        let mention = ExampleCandidate(text: "`\(model)`", paths: paths, id: nil, effort: nil, tier: nil)
        guard verifiedExample([mention], input: input) != nil else { return "" }
        return mentionClause(model, amendment: amendment, korean: korean)
    }

    static func mentionClause(_ model: String, amendment: Bool, korean: Bool) -> String {
        if amendment {
            return korean
                ? "\(model) 이야기만 한 거라면 새 요청으로 이름을 「`\(model)`」처럼 백틱으로 감싸 보내 줘."
                : "If you only meant to talk about \(model), send a new request with the name in backticks as 「`\(model)`」."
        }
        return korean
            ? "실행하지 않고 \(model) 이야기만 하려면 이름을 「`\(model)`」처럼 백틱으로 감싸고, 닫는 백틱 바로 뒤에는 띄어 쓰더라도 '로·으로·한테·에게'로 시작하는 말을 두지 말고 보내 줘."
            : "To talk about \(model) without running it, write the name in backticks as 「`\(model)`」, with no 'use … for this' around it."
    }

    private static func runScope(_ model: String, _ input: B.Input, advice: ExampleCandidate? = nil,
                                 amendment: Bool, korean: Bool) -> String {
        if let advice, advice.paths.count == 1, let path = advice.paths.first {
            let destination: (String, String)?
            if path.marked {
                destination = ("v2가 켜진 Auto 타일에서 ", "on marked Auto ")
            } else if path.tile == "auto" {
                destination = ("v2가 꺼진 Auto 타일에서 ", "on unmarked Auto ")
            } else if !admitsModel(model, input) {
                let label = path.tile == "codex" ? "Codex" : "Claude"
                destination = ("\(label) 타일에서 ", "on the \(label) tile ")
            } else {
                destination = nil
            }
            if let destination {
                return korean ? destination.0 + (amendment ? "새 요청으로 " : "")
                              : destination.1 + (amendment ? "as a new request " : "")
            }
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

    static func unavailableModel(_ model: String, input: B.Input, amendment: Bool, korean: Bool) -> String {
        let sentence = korean ? "\(model)\(RoutingIntent.netEun(model)) 여기서 쓸 수 없어서 아무 모델도 실행하지 않았어."
                              : "\(model) is not available here, so no model was run."
        return withMention(sentence, model, input: input, amendment: amendment, korean: korean)
    }

    private static func withMention(_ sentence: String, _ model: String, input: B.Input, amendment: Bool, korean: Bool) -> String {
        let mention = verifiedMention(model, input: input, amendment: amendment, korean: korean)
        return [sentence, mention].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func twoReadings(_ model: String, _ legacy: String, _ v2: String, input: B.Input, amendment: Bool, korean: Bool) -> String {
        guard !input.heldExampleProbe else { return "" }
        let prefix: String
        var advice = ""
        if korean {
            let particle = RoutingIntent.netEun(v2) == "은" ? "이" : "가"
            prefix = "\(model)에 리즈닝 '\(legacy)'와 '\(v2)'\(particle) 다르게 읽혀 아무 모델도 실행하지 않았어."
            if let base = runAdvice(model, id: model, effort: nil, tier: nil, input: input, korean: true) {
                let choices = [legacy, v2].compactMap {
                    runAdvice(model, id: model, effort: $0, tier: nil, input: input, korean: true, allowBase: false)
                }
                if choices.count == 2 {
                    let examples = choices.map { runScope(model, input, advice: $0, amendment: false, korean: true) + $0.quoted }
                    advice = " 원래 리즈닝 지정은 빼고 하나를 골라 새 요청 맨 앞에 \(examples.joined(separator: " 또는 "))처럼 보내 줘." +
                        settingCopyNote(choices.first, korean: true)
                } else {
                    advice = " 원래 리즈닝 지정은 빼고 " + runScope(model, input, advice: base, amendment: true, korean: true) +
                        "맨 앞에 \(base.quoted)를 붙여 보내 줘. 리즈닝 '\(legacy)'와 '\(v2)' 중 하나만 직접 지정해 줘."
                }
            }
        } else {
            prefix = "The request reads as both '\(legacy)' and '\(v2)' reasoning for \(model). Neither was chosen, so no model was run."
            if let base = runAdvice(model, id: model, effort: nil, tier: nil, input: input, korean: false) {
                advice = " To run without selecting either level, remove the original reasoning setting and send it " +
                    runScope(model, input, advice: base, amendment: amendment, korean: false) + "starting with \(base.quoted)."
            }
        }
        return withMention(prefix + advice, model, input: input, amendment: amendment, korean: korean)
    }

    static func notOffered(_ model: String, effort: String?, tier: String?, input: B.Input, korean: Bool,
                           amendment: Bool, mentionID: String? = nil, phrase: String? = nil, keepEffort: String? = nil,
                           keepTier: String? = nil, variantNote: String = "", exampleID: String? = nil) -> String {
        guard !input.heldExampleProbe else { return "" }
        let levels = B.offeredEfforts(model, input)
        let efforts = B.effortOrder.filter { levels.contains($0) }
        let word = tier.map(tierLabel) ?? effort ?? ""
        let omitted = phrase ?? word
        let label = tier != nil ? word : (korean ? "리즈닝 '\(word)'" : "'\(word)' reasoning")
        let list = efforts.isEmpty ? (korean ? "없음" : "none") : efforts.joined(separator: ", ")
        let offered = tier == nil ? (korean ? "\(model)의 리즈닝: \(list)." : "Reasoning on \(model): \(list).")
                                  : speedsNote(model, input, korean: korean)
        let commandID = exampleID ?? model
        let base = runAdvice(commandID, id: model, effort: nil, tier: nil, input: input, korean: korean)
        let alternative = korean && base != nil
            ? (tier == nil
                ? efforts.lazy.compactMap { runAdvice(commandID, id: model, effort: $0, tier: nil, input: input, korean: true, allowBase: false) }.first
                : offeredTiers(model, input).lazy.compactMap { runAdvice(commandID, id: model, effort: nil, tier: $0, input: input, korean: true, allowBase: false) }.first)
            : nil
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
        var advice = ""
        if let base {
            let scope = runScope(model, input, advice: base, amendment: amendment, korean: korean)
            let other = alternative.map { option in
                let chosenScope = runScope(model, input, advice: option, amendment: amendment, korean: true)
                let alternativeScope = chosenScope == scope ? "" : chosenScope
                return "붙이거나 " + alternativeScope + option.quoted + "처럼 보내 줘."
            } ?? "붙여 보내 줘."
            advice = korean
                ? " 「\(omitted)」\(RoutingIntent.netEul(omitted)) 빼고 \(scope)맨 앞에 \(base.quoted)\(RoutingIntent.netEul(base.quoted)) " + other
                : " Remove '\(omitted)' and send it \(scope)starting with \(base.quoted)."
        }
        let note = retainedSettings(base, effort: keepEffort, tier: keepTier, korean: korean) + settingCopyNote(alternative, korean: korean)
        return withMention(prefix + variantNote + " " + offered + advice + note, mentionID ?? model,
                           input: input, amendment: amendment, korean: korean)
    }

    static func heldSentence(model: String, suffix: String?, lexeme: String?, effort: String?, tier: String?, input: B.Input,
                             known: Set<String>, amendment: Bool, korean: Bool) -> String {
        guard !input.heldExampleProbe else { return "" }
        let named = model + (suffix ?? "")
        let variant = registeredID(named, known: known)
        guard let id = variant ?? registeredID(model, known: known) else {
            return unavailableModel(named, input: input, amendment: amendment, korean: korean)
        }
        let variantNote = variant == nil
            ? (korean ? " \(named)\(RoutingIntent.netEun(named)) 여기서 쓸 수 없어서 기본 모델 \(id) 예문을 안내할게."
                      : " \(named) is not available here, so the run example uses the base model \(id).")
            : ""
        let commandID = variant == nil ? id : named
        let tier = tier ?? lexeme.flatMap { heldTierAliases[$0] }
        let effort = lexeme.flatMap { heldTierAliases[$0] == nil ? heldEffortAliases[$0] ?? $0 : nil } ?? effort
        let level = effort.flatMap { B.offeredEfforts(id, input).contains($0) ? $0 : nil }
        if let tier, !runnableTier(tier, model: id, input: input) {
            return notOffered(id, effort: nil, tier: tier, input: input, korean: korean, amendment: amendment,
                              mentionID: named, phrase: lexeme, keepEffort: level, variantNote: variantNote, exampleID: commandID)
        }
        if let effort, level == nil {
            return notOffered(id, effort: effort, tier: nil, input: input, korean: korean, amendment: amendment,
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
        guard let advice = runAdvice(commandID, id: id, effort: effort, tier: tier, input: input, korean: korean) else {
            return withMention(prefix + variantNote, named, input: input, amendment: amendment, korean: korean)
        }
        let scope = runScope(id, input, advice: advice, amendment: amendment, korean: korean)
        let command = advice.quoted
        let particle = RoutingIntent.netEul(command)
        let notes = retainedSettings(advice, effort: effort, tier: tier, korean: korean) + settingCopyNote(advice, korean: korean)
        let head: String
        let tile = B.normalizedPreference(input.providerPreference)
        if amendment, admitted, tier == nil, tile != "auto", let provider = B.modelProvider(id, input),
           let correction = verifiedExample([
               ExampleCandidate(text: ModelCorrection.correctionExample(.id(id), provider: provider, effort: effort, korean: korean),
                                paths: [ExamplePath(tile: tile, correction: true)], id: id, effort: effort, tier: nil),
           ], input: input) {
            head = korean
                ? "\(correction.quoted) 안의 문장을 다음 수정으로 보내거나 \(scope)맨 앞에 \(command)\(particle) 붙여 보내 줘."
                : "send the text inside \(correction.quoted) as the next correction, or " +
                    (advice.explicitAutoScope ? "send it \(scope)starting with \(command)." : "send a new request starting with \(command).")
        } else {
            head = korean
                ? "\(scope)맨 앞에 \(command)\(particle) 붙여 \(admitted && !amendment ? "다시 " : "")보내 줘."
                : (admitted && !advice.explicitAutoScope
                   ? (amendment ? "send a new request starting with \(command)." : "send it again starting with \(command).")
                   : "send it \(scope)starting with \(command).")
        }
        let run = korean ? " \(commandID)\(ro) 실행하려면 \(head)" : " To run it on \(commandID), \(head)"
        return withMention(prefix + variantNote + run + notes, named, input: input, amendment: amendment, korean: korean)
    }

    static func heldClauses(model: String, effort: String?, tier: String?, input: B.Input, korean: Bool,
                            sourceExactEffort: String? = nil) -> String {
        let amendment = ExecutionSteering.continuationParts(input.request) != nil
        guard let id = registeredID(model, known: B.knownModelIDs(input)) else {
            return unavailableModel(model, input: input, amendment: amendment, korean: korean)
        }
        let speed = tier.flatMap { runnableTier($0, model: model, input: input) ? $0 : nil }
        let offered = B.offeredEfforts(model, input)
        let level = effort.flatMap { offered.contains($0) ? $0 : nil }
        guard let advice = runAdvice(model, id: id, effort: level, tier: speed, input: input, korean: korean) else {
            return verifiedMention(model, input: input, amendment: amendment, korean: korean)
        }
        let scope = runScope(model, input, advice: advice, amendment: amendment || !admitsModel(model, input), korean: korean)
        let notes = retainedSettings(advice, effort: level, tier: speed, korean: korean) + settingCopyNote(advice, korean: korean)
        let omitEffort = [effort, sourceExactEffort].compactMap { $0 }.contains { !offered.contains($0) }
        let koReplace = (tier != nil && speed == nil ? " 원래 속도 지정은 빼고 보내 줘. " + speedsNote(model, input, korean: true) : "") +
            (omitEffort ? " 지원하지 않는 리즈닝 지정은 빼고 보내 줘." : "")
        let enReplace = (tier != nil && speed == nil ? " Omit the original speed setting when resending. " + speedsNote(model, input, korean: false) : "") +
            (omitEffort ? " Omit the unsupported reasoning setting." : "")
        let run = korean
            ? "\(model)\(RoutingIntent.netRo(model)) 실행하려면 \(scope)맨 앞에 \(advice.quoted)\(RoutingIntent.netEul(advice.quoted)) 붙여 보내 줘.\(notes)\(koReplace)"
            : "To run it on \(model), send it \(scope)starting with \(advice.quoted).\(notes)\(enReplace)"
        return withMention(run, model, input: input, amendment: amendment, korean: korean)
    }

    /// The reading of a continuation's `segments` (latest first, the last one the original): 6b's reading of every
    /// segment, read once, then the latest correction's answer gate on it (S6D-L16); `legacy` (the whole text's legacy
    /// reading) when no segment speaks about the model.
    static func read(_ input: B.Input, segments: [String], rawOriginal: () -> String, onBlankOriginal: ((String) -> Void)?,
                     known: Set<String>, legacy: RoutingIntent, outputLanguage: String) -> Reading {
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
                cachedOriginal = B.heldNameScan(segments.last ?? input.request, known: known)
                scannedOriginal = true
            }
            return cachedOriginal
        }
        let reading = readSegments(segments[...], rawOriginal: rawOriginal, originalScan: originalScan, onBlankOriginal: onBlankOriginal,
                                   input: input, known: known, korean: korean)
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
            let words = RoutingIntent.parse({
                guard index == older.endIndex - 1 else { return segment }
                return blanked(scan)
            }())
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
                             onBlankOriginal: ((String) -> Void)?, input: B.Input, known: Set<String>, korean: Bool) -> Reading? {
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
                let own = exactReading(segment, mentions: true, input: input, known: known), words = RoutingIntent.parse(segment)
                func newerEffort() -> String? {
                    segments[segments.startIndex..<index].lazy.compactMap { RoutingIntent.parse($0).effort }.first
                }
                if case .none = own.exact,
                   let outcome = CorrectionReading.heldOutcome(text: segment, raw: rawOriginal(), scan: originalScan(),
                                                               input: input, known: known, amendment: true, korean: korean) {
                    let newer = newerEffort()
                    switch outcome {
                    case .bind(let model, let v2Effort):
                        guard admitsModel(model, input) else { return (.outOfScope(model), RoutingIntent(effort: newer ?? words.effort)) }
                        return heldBinding(model: model, legacy: words.effort, v2: v2Effort, newer: newer,
                                           input: input, korean: korean, amendment: true)
                    case .hold(let sentence): return (.refused(sentence), RoutingIntent())
                    case .netOnly:
                        let newest = newestEffort(segments)
                        return (.none, RoutingIntent(effort: newest.named ? newest.effort : nil))
                    case .blank(let text):
                        // The law gate still checks v2 on the original, but must not resurrect its removed legacy effort.
                        onBlankOriginal?(text)
                        let ownB = exactReading(text, mentions: true, input: input, known: known)
                        let wordsB = RoutingIntent.parse(text)
                        let effortB = newer ?? wordsB.effort
                        guard ownB.words.any || wordsB.modelFamily != nil else {
                            let blankedSegments = Array(segments.dropLast()) + [text]
                            let newest = newestEffort(blankedSegments)
                            return (.none, RoutingIntent(effort: newest.named ? newest.effort : nil))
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
                        return heldBinding(model: model, legacy: words.effort, v2: own.effort, newer: newerEffort(),
                                           input: input, korean: korean, amendment: true)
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
