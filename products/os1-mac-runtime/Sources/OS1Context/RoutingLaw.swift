import Foundation

/// Build 447 (DESIGN-8, owner-approved direction 2026-10-29): the host side
/// of the routing law.
///
/// The owner's only input is the objective: the result of the newest top
/// model at its highest reasoning, with less quota. Core (rcc-runtime.mjs,
/// routing law) turns the local model's reading into a family, keeps the
/// candidates with evidence that they give the reference's result on that
/// family's benchmark tiers (or a passed paired audit), prices each in real
/// quota at each pool's derived exchange (E[Q] = Q·price + p_fail x
/// Q(repair)·price; lead corrections 2026-10-29: a row with evidence inherits
/// its reference's p_fail, and a pool's price is the share of its remaining
/// allowance until its reset, from the `pools` the host sends) and binds the
/// argmin. Its inputs are one compiled
/// table (`scripts/routing-law-table.mjs`; `Resources/routing-law-table.json`
/// is the reviewable copy, Core embeds the same bytes): `tableSHA256` is the
/// pin both sides check.
///
/// The host only (a) decides the switch, (b) reads the request with the local
/// model for every Auto request (the keyword rails no longer decide the tier:
/// they set the permission scope only) and (c) carries the raw reading, the
/// owner's own reference words (`reference_request`, build 446's capability
/// guard) and the pools' rate-limit windows (`pools`, `poolStates`) in the
/// catalog's `routing_law`. The rollback is `routing_policy=law_446`: the
/// catalog then carries no `routing_law` and Core keeps build 446's routes.
public enum RoutingLaw {
    /// SHA-256 of `Resources/routing-law-table.json` (the compiled table).
    public static let tableSHA256 = "b5e5e7f3ffd288e5a02a533769822dfc8c9620f6e0f305a3e383d2ac335372f6"

    /// R9 (LEAD-DECISION-3B decisions 17, 17a-17c, 18): each pool's reference
    /// id and its ordered successors, as compiled into the table
    /// (`references`, `reference_successors`; OS1ContextTests compares them
    /// with `Resources/routing-law-table.json`). Keyed by provider.
    public static let references: [String: String] = ["codex": "gpt-6-astra", "claude": "claude-fable-5-1"]
    public static let referenceSuccessors: [String: [String]] = ["codex": ["gpt-6.2-astra"], "claude": ["claude-fable-5-2"]]

    /// R9: one pool's reference succession, as the catalog states it.
    public struct Succession: Equatable, Sendable {
        public var provider: String
        public var outgoing: String
        public var successor: String
        /// The successor's native ceiling (its reference effort in Auto).
        public var ceiling: String
        public var pool: String { provider == "codex" ? "openai_codex" : "anthropic_shared" }
        public init(provider: String, outgoing: String, successor: String, ceiling: String) {
            self.provider = provider; self.outgoing = outgoing; self.successor = successor; self.ceiling = ceiling
        }
    }

    /// R9 (17a; fix F13, LEAD-DECISION-3B decision 23): whether `provider`'s
    /// pool reference is delisted, judged ONLY on the provider's raw native
    /// list (`raw`): Codex, every id model/list returned before any parse,
    /// context-budget, rate-bucket, surface, stage, quota or cooldown filter;
    /// Claude, the verified primary pinned binary's listed ids
    /// (`ClaudeCLI.listedIDs`). A `[...]` context suffix names the same id.
    /// Nil = unknown, never delisted: the list was not observed (a failed or
    /// partial probe, no verified primary pin), or it carries a row that could
    /// be the reference under another name (`ClaudeCLI.listedIDs` returns
    /// nil for an alias row without a resolved id). Quota-held and cooled
    /// models stay in a raw list, so quota state never reads as delisting.
    public static func delisted(provider: String, raw: [String]?) -> Bool? {
        guard let reference = references[provider], let raw else { return nil }
        return !raw.contains { (ModelTiers.suffixBase($0) ?? $0) == reference }
    }

    /// R9: the pool's succession when its reference is delisted on the raw
    /// list (`delisted` true, see above) and the first listed successor this
    /// run offers (`offered`: this build's native names, a `[...]`
    /// suffix naming the same id) has a signed row at its native ceiling
    /// (`ceiling`, `signed`). Nil otherwise (R9 dormant). Fix F13: no quota
    /// or cooldown state holds it (the provider-wide hold is removed,
    /// decision 23): a reference that is listed but absent from this run, for
    /// a context budget, a rate bucket or a cooldown, is not delisted.
    public static func succession(provider: String, delisted: Bool?, offered: [String],
                                  ceiling: (String) -> String?, signed: (String, String) -> Bool) -> Succession? {
        guard let reference = references[provider], delisted == true else { return nil }
        let names = Set(offered.map { ModelTiers.suffixBase($0) ?? $0 })
        for successor in referenceSuccessors[provider] ?? [] where names.contains(successor) {
            guard let top = ceiling(successor), signed(successor, top) else { continue }
            return Succession(provider: provider, outgoing: reference, successor: successor, ceiling: top)
        }
        return nil
    }

    /// R9: the REVAS reference-escalation target of the host's quality loop:
    /// the pool reference at its effort in this run's inventory, else, only
    /// while the reference is delisted on the provider's RAW list (`raw`,
    /// keyed by provider; fix F13, decision 24: never this run's filtered
    /// lists, and no quota hold), its first successor this run offers at the
    /// same effort. A reference listed but filtered out of this run (a context
    /// overflow, a rate bucket, a stage or surface filter) or an unknown raw
    /// list moves on to the next pool, as before R9.
    public static func escalationReference(codex: [(model: String, efforts: [String])],
                                           claude: [(model: String, efforts: [String])],
                                           raw: [String: [String]?] = [:]) -> (String, String, String)? {
        for (provider, effort, inventory) in [("codex", "ultra", codex), ("claude", "max", claude)] {
            guard let reference = references[provider] else { continue }
            if inventory.contains(where: { $0.model == reference && $0.efforts.contains(effort) }) { return (provider, reference, effort) }
            guard delisted(provider: provider, raw: raw[provider] ?? nil) == true else { continue }
            for successor in referenceSuccessors[provider] ?? []
            where inventory.contains(where: { $0.model == successor && $0.efforts.contains(effort) }) {
                return (provider, successor, effort)
            }
        }
        return nil
    }

    /// Release 9a (lead decision 7): `law_9a`, the default, runs the law and lets it choose inside the owner's
    /// routing words (the catalog's `routing_law.owner_scope`); `law_447` is the law without the owner scope
    /// (release 8c's routing); `law_446` is build 446's routes (no routing law).
    public enum Policy: String, Codable, Sendable, CaseIterable {
        case law446 = "law_446", law447 = "law_447", law9a = "law_9a"
    }
    public static let defaultPolicy: Policy = .law9a
    /// One-shot override for a process (tests, a rollback drill).
    public static let environmentKey = "OS1_ROUTING_POLICY"
    /// The persistent switch: `{"routing_policy":"law_446"}` rolls back to build 446,
    /// `{"routing_policy":"law_447"}` to release 8c's law, `{"routing_policy":"law_9a"}` (or no file) runs the
    /// law with the owner scope.
    public static func policyFile(home: URL) -> URL { home.appendingPathComponent(".os1/routing-policy.json") }

    public struct Selection: Equatable, Sendable {
        public var policy: Policy
        /// `environment`, `file`, `default`, or `default_invalid_file` (an
        /// unreadable or malformed switch file: the default runs, visibly).
        public var source: String
        public init(policy: Policy, source: String) { self.policy = policy; self.source = source }
        public var receiptLine: String { "routing policy \(policy.rawValue) (\(source))" }
    }

    /// The switch: the environment, else the file, else the default.
    public static func policy(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> Selection {
        if let raw = environment[environmentKey], let value = Policy(rawValue: raw) {
            return Selection(policy: value, source: "environment")
        }
        let url = policyFile(home: home)
        guard FileManager.default.fileExists(atPath: url.path) else { return Selection(policy: defaultPolicy, source: "default") }
        guard let data = try? Data(contentsOf: url), data.count <= 4_096,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["routing_policy"], let raw = object["routing_policy"] as? String,
              let value = Policy(rawValue: raw) else {
            return Selection(policy: defaultPolicy, source: "default_invalid_file")
        }
        return Selection(policy: value, source: "file")
    }

    /// Account-bound general and model-scoped observations. General windows first,
    /// longest first, then scoped windows; surfaces are never priced. Core uses the
    /// binding plan-window rate. Stale observations retain their conservative bound.
    public static func poolStates(codex: BackendHealth.QuotaSnapshot?, claude: BackendHealth.QuotaSnapshot?,
                                  accountIDs: [String: String], models: [String: [String]] = [:],
                                  accountLabels: [String: String] = [:], now: Date) -> [String: RCCRuntimeContract.RoutingLaw.PoolState]? {
        poolStates([("openai_codex", "codex", codex), ("anthropic_shared", "claude", claude)].map { pool, provider, snapshot in
            PoolObservation(pool: pool, accountID: accountIDs[provider], snapshot: snapshot, models: models[provider] ?? [],
                            label: accountLabels[provider])
        }, now: now)
    }
    /// Stage 5: one pool's observation: a family, or one account's instance
    /// (`anthropic_shared@<account>`) with that account's snapshot, models and label.
    public struct PoolObservation: Sendable {
        public var pool: String
        public var accountID: String?
        public var snapshot: BackendHealth.QuotaSnapshot?
        public var models: [String]
        public var label: String?
        public init(pool: String, accountID: String?, snapshot: BackendHealth.QuotaSnapshot?, models: [String], label: String?) {
            self.pool = pool; self.accountID = accountID; self.snapshot = snapshot; self.models = models; self.label = label
        }
    }
    /// One state per observed pool (each instance its own plan, windows and label).
    public static func poolStates(_ observations: [PoolObservation], now: Date) -> [String: RCCRuntimeContract.RoutingLaw.PoolState]? {
        var out: [String: RCCRuntimeContract.RoutingLaw.PoolState] = [:]
        for observation in observations {
            let pool = observation.pool
            guard let snapshot = observation.snapshot, let account = observation.accountID, !account.isEmpty, snapshot.accountID == account,
                  snapshot.observedAt <= now, !snapshot.windows.isEmpty, snapshot.windows.count <= 64,
                  snapshot.windows.allSatisfy({ $0.usedPercent.isFinite && (0...100).contains($0.usedPercent) }) else { continue }
            let windows = snapshot.windows.compactMap { window -> RCCRuntimeContract.RoutingLaw.PoolWindow? in
                guard window.surface == nil, let reset = window.resetsAt, reset > now,
                      let minutes = window.windowMinutes ?? claudeWindowMinutes(window.bucket, source: snapshot.source) else { return nil }
                var applies: [String]? = nil
                if window.model != nil {
                    applies = Array(Set(observation.models.filter { snapshot.applies(window, model: $0, surface: nil) })).sorted()
                    guard let ids = applies, !ids.isEmpty, ids.count <= 32 else { return nil }
                }
                let row = RCCRuntimeContract.RoutingLaw.PoolWindow(usedPercent: window.usedPercent,
                    resetsAtMS: Int64(reset.timeIntervalSince1970 * 1000), windowMinutes: minutes,
                    bucket: window.bucket, appliesTo: applies, scopeLabel: ProviderPlan.displayLabel(window.model), shareOfWeekly: window.shareOfWeekly)
                return row.valid ? row : nil
            }.sorted {
                if ($0.appliesTo == nil) != ($1.appliesTo == nil) { return $0.appliesTo == nil }
                if $0.windowMinutes != $1.windowMinutes { return $0.windowMinutes > $1.windowMinutes }
                return ($0.bucket ?? "") < ($1.bucket ?? "")
            }.prefix(16)
            guard !windows.isEmpty else { continue }
            let observed = Int64(snapshot.observedAt.timeIntervalSince1970 * 1000)
            let retained = Int64(snapshot.observedAt.addingTimeInterval(BackendHealth.QuotaSnapshot.retainedMaximumAge).timeIntervalSince1970 * 1000)
            let state = RCCRuntimeContract.RoutingLaw.PoolState(observedAtMS: observed,
                validUntilMS: ([retained] + windows.map(\.resetsAtMS)).min()!, windows: Array(windows),
                plan: snapshot.plan?.key, planSource: snapshot.plan?.source, planLabel: ProviderPlan.displayLabel(snapshot.plan?.label, limit: 48),
                accountLabel: ProviderPlan.displayLabel(observation.label, limit: 48), ordinaryUsageAllowed: snapshot.ordinaryUsageAllowed)
            if state.valid { out[pool] = state }
        }
        return out.isEmpty ? nil : out
    }
    /// Claude's named windows (`get_usage` kinds): the session window is five
    /// hours, a weekly window seven days; anything else is unknown.
    static func claudeWindowMinutes(_ bucket: String, source: BackendHealth.QuotaSnapshot.Source) -> Double? {
        guard source == .claudeNative else { return nil }
        if bucket == "session" { return 300 }
        if bucket.hasPrefix("weekly") { return 10_080 }
        return nil
    }

    /// The catalog's `routing_law` for one request under `policy`: nil under
    /// law_446 (build 446's routes), else the local reading as read (the
    /// enum call, build 447's intent call and, review of 449, the skills call
    /// that names DESIGN-9's skills; the domain is not read under the law), or
    /// `reader: none` with no reading when the local model gave none (Core's
    /// family U: only evidence across the broad tiers, or the reference).
    /// Release 9a: under law_9a the law also carries `owner_scope: "law"`; the catalog builder keeps it only for a
    /// request whose v2 words Core runs the law inside (`RoutingIntentV2.lawOwnerScope`) and clears it otherwise.
    /// Release 9b: `readingText` ("task" or nil) states that the reading is of the task text; kept only beside a reading.
    public static func catalogLaw(policy: Policy, receipt: LocalRequestClassifier.Receipt?,
                                  readingText: String? = nil) -> RCCRuntimeContract.RoutingLaw? {
        guard policy != .law446 else { return nil }
        let ownerScope = policy == .law9a ? "law" : nil
        guard let adopted = receipt?.adopted, LocalRequestClassifier.validModelName(adopted.model) else {
            return RCCRuntimeContract.RoutingLaw(tableSHA256: tableSHA256, reader: "none", reading: nil, ownerScope: ownerScope)
        }
        let answer = adopted.answer
        return RCCRuntimeContract.RoutingLaw(tableSHA256: tableSHA256, reader: "local_llm:" + adopted.model,
            reading: .init(taskType: answer.taskType.rawValue, difficulty: answer.difficulty.rawValue,
                           needsTools: answer.needsTools.rawValue, domain: answer.domain.rawValue,
                           intent: answer.intent?.rawValue, skills: answer.skills?.map(\.rawValue)), ownerScope: ownerScope,
            readingText: readingText)
    }
}
