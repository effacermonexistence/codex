import Foundation

/// Builds the OpenClaw candidate catalog from host observations. Pure: every
/// observation (profiles, native inventories, sign-in, quota, account ids,
/// capacity, clock, the chat-lane predicate) is an input, so the same inputs
/// always give the same bytes. `os1 rcc-catalog` only gathers observations.
///
/// Each row's identity and bytes are unchanged from the earlier inline
/// builder: id = "cfg-" + sha256(surface, provider, account, model, effort,
/// scope, executor contract)[0..<32]. What changed is which rows exist and
/// their ORDER, which now expresses a deterministic preference (pool, then
/// native model preference, then surface, effort and scope) instead of the
/// alphabetical order of profile names:
///
/// - GPT is no longer routed: no `gpt-chat`/`chatgpt` row is emitted.
/// - A pool whose owner capacity is 0 is excluded unless the owner named that
///   provider's surface (the host preference, or a route of an explicit
///   route test).
/// - An explicit effort/model-family word in the owner's request (see
///   `RoutingIntent`) restricts rows; if nothing matches the catalog is empty
///   with `explicit_constraint_unavailable`, never a substitute. The catalog
///   then carries that constraint as `routing_intent`, so the host names the
///   route explicit (and may bind an explicitly asked ultra effort).
/// - Every signed, natively supported known effort stays available, including
///   ultra/ultracode. The reference uses the native frontier's highest supported
///   effort, not a fixed max ceiling. Lower efforts and lower-tier models stay:
///   the host still routes each graded node to the cheapest adequate tier.
/// - An explicit route test (`explicitRouteSurfaces` set) keeps its former
///   candidate set: the whole fan-out sentence is not read as one intent, and
///   no effort is withheld; only GPT, capacity and the chat gate apply. Each
///   route's OWN effort/model words travel separately
///   (`explicit_route_intents`): the host binds each named route's model and
///   effort by its grade on that route's surface. An explicit effort word is
///   exact; without one the same native reference ceiling applies. Lead
///   decision S6-L42 (release 6b fix round 3): a route that names an exact
///   model id binds that id exactly (`routeExactReading`), never its family's
///   current model; a route that cannot serve it is unavailable, named. Lead
///   decision S6-L67 (fix round 3c): a route whose text holds a routing word
///   binds only one positive target in an instruction with no negation or
///   condition cue; otherwise it is unavailable with a sentence that names
///   the word (`ModelCorrection.readRoute`).
/// - `claude-chat` rows exist only when the narrow chat-lane predicate holds.
/// - A `local` row (2026-10-14) exists only in an explicit route test that
///   names the local surface: the one tools-free, read-only, quota-free row of
///   the model OpenClaw already runs (`localWorkerModel`), available only when
///   the host's live readiness probe found it (`localModel`), unavailable when
///   it did not. Auto gets one only for very easy chat (build 441 part 2,
///   owner order 2026-10-27: `autoLocalRowEligible`); ordinary work is
///   never routed to the local model.
/// - An active Claude quota cooldown (`ClaudeQuotaBackoff`, left by a real
///   execution rejection) excludes the cooled family, or every Claude profile
///   when it is account-wide, with `quota_backoff`; it is never probed. An
///   active Codex model cooldown (`CodexQuotaBackoff`) excludes that model
///   the same way. Release 8a E (PR2-10): while the Claude CLI pins do not
///   verify, the pin exclusion comes before that cooldown (one account as
///   several): every such profile is `claude_pins_unverified` (or
///   `claude_pins_verifying`), never `quota_backoff`.
/// - Every row's model carries its provider-stated tier (`ModelTiers`) in the
///   catalog's `model_tiers` (build 378). A pool's REFERENCE is its
///   frontier-tier model at its highest known native-supported effort, never
///   the first model in the native list (gpt-6.1-sol and opus are workhorses).
///   Lower tiers are no longer withheld: they carry trivial and standard work.
///   A pool whose frontier model offers no row now (absent, quota_zero,
///   quota_backoff, or no profile at the owner's effort word) keeps its lower
///   rows and records `reference_unavailable`: the host then never binds that
///   pool for deep work or a REVAS escalation, and nothing lower stands in.
///   This also holds when that model has a lower row but its native ceiling
///   has no signed/admitted row. An explicit effort fixes its own ceiling;
///   an explicit model family or route test names its own route instead.
/// - Every excluded profile is counted per provider and reason, so an empty
///   catalog is an explained hold, not an opaque binding error.
/// - K14: in Auto (no route test, model family or exact model) a pool that
///   offers rows of an UNCLASSIFIED model (`ModelTiers.classification`: in
///   neither the tier table nor `knownUntiered`) records the informational
///   exclusion `unclassified_model` (count: distinct such models). Nothing
///   else changes: the model keeps its rows (sorted last, no `model_tiers`
///   entry), is never a reference, a certified descent or an escalation
///   target, and stays usable only through the owner's words. It never
///   explains an empty catalog or a hold; the core marks every model-backed
///   delivery `reference_review_required` instead.
/// - Lead decision D-C (2026-11-17): a model pending route-core deployment
///   (`ModelTiers.pendingRouteCore`, gpt-6.1-terra) has no row in any
///   catalog, Auto, named or an explicit route test: the deployed gateway
///   does not authorize its tuples. An owner request naming it is never an
///   explained empty hold: its profiles are recorded as `model_unavailable`,
///   the constraint keeps another offered model it names (gpt-5.6-terra for
///   "terra"), and with none it is dropped (the request routes as Auto, an
///   effort word kept; an explicit route keeps its surface).
public enum RCCNativeCatalogBuilder {
    public static let maximumCandidates = 1024
    public static let effortOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "ultracode"]
    /// The local model OpenClaw runs (`LocalRouterBridge.model`, the planner's
    /// model) and the one local execution row's fixed identity. Build 446:
    /// the machine's one local model (`LocalModelSelection.active`).
    public static var localWorkerModel: String { LocalModelSelection.active.name }
    public static let localWorkerAccount = "os1-local"

    /// The host's live readiness probe of the local model (the pinned model
    /// at its pinned digest in the loopback inventory), observed at `at`.
    public struct LocalModelObservation: Equatable, Sendable {
        public var ready: Bool
        public var at: Date
        public init(ready: Bool, at: Date) { self.ready = ready; self.at = at }
    }

    public struct Profile: Equatable, Sendable {
        public var action: String
        public var provider: String
        public var model: String
        public var effort: String
        /// Release 7a: the profile's Codex service tier ("priority" | "ultrafast"), nil for Standard.
        public var serviceTier: String? = nil
        public init(action: String, provider: String, model: String, effort: String, serviceTier: String? = nil) {
            self.action = action; self.provider = provider; self.model = model; self.effort = effort
            self.serviceTier = serviceTier
        }
    }
    /// One native Codex model row; `priority` is its index in the native list.
    public struct CodexModel: Equatable, Sendable {
        public var slug: String
        public var supportedEfforts: [String]
        public var priority: Int
        public init(slug: String, supportedEfforts: [String], priority: Int) {
            self.slug = slug; self.supportedEfforts = supportedEfforts; self.priority = priority
        }
    }
    /// One configured Claude model name, given in native inventory order.
    /// Claude lists one native row under several names (its value, resolved
    /// ID and family alias), each mapped to its own configured efforts.
    /// `nativeRank` is that row's ordinal in the native inventory, shared by
    /// every name of the row; nil when unobserved (the list index is used).
    public struct ClaudeModel: Equatable, Sendable {
        public var model: String
        public var supportedEfforts: [String]
        public var nativeRank: Int?
        public var resolvedModel: String?
        public init(model: String, supportedEfforts: [String], nativeRank: Int? = nil, resolvedModel: String? = nil) {
            self.model = model; self.supportedEfforts = supportedEfforts; self.nativeRank = nativeRank
            self.resolvedModel = resolvedModel
        }
    }
    public enum Auth: Equatable, Sendable { case signedOut, nonSubscription, subscription }
    /// Stage 5: one signed-in Claude dispatch account, observed under its own
    /// home: sign-in, inventory, raw listed ids, quota and cooldowns.
    public struct ClaudeAccount: Equatable, Sendable {
        public var id: String
        public var label: String
        public var auth: Auth?
        public var models: [ClaudeModel]
        public var nativeIDs: [String]?
        public var quota: BackendHealth.QuotaSnapshot?
        public var accountQuotaBackoff: Bool
        public var quotaBackoffFamilies: Set<String>
        /// Stage 6b (S6-10): the model names this account's active
        /// `ClaudeModelUnavailable` receipts refuse (every name of each
        /// refused native row): their rows are `model_unavailable` here only.
        public var unavailableModels: Set<String> = []
        public init(id: String, label: String, auth: Auth?, models: [ClaudeModel], nativeIDs: [String]? = nil,
                    quota: BackendHealth.QuotaSnapshot? = nil, accountQuotaBackoff: Bool = false, quotaBackoffFamilies: Set<String> = [],
                    unavailableModels: Set<String> = []) {
            self.id = id; self.label = label; self.auth = auth; self.models = models; self.nativeIDs = nativeIDs
            self.quota = quota; self.accountQuotaBackoff = accountQuotaBackoff; self.quotaBackoffFamilies = quotaBackoffFamilies
            self.unavailableModels = unavailableModels
        }
    }

    public struct Input: Sendable {
        public var taskID: String
        public var requestSHA256: String
        /// The owner's request text: scope, intent and nothing from history.
        public var request: String
        /// Review fix 1 (D5): the models pending route-core deployment
        /// (lead decision D-C). Always `ModelTiers.pendingRouteCore` in
        /// production; fixtures inject a set to keep the fallback under test.
        public var pendingRouteCore: Set<String> = ModelTiers.pendingRouteCore
        /// Stage 6 (S6-4): each pool's routing-law reference id
        /// (`RoutingLaw.references`, keyed by provider). Always that map in
        /// production; fixtures inject one to keep the pin under test.
        public var policyReferences: [String: String] = RoutingLaw.references
        /// Release 8r (8R-L13): the named-only models (`ModelTiers.namedOnlyGate`). Always that set in production (the
        /// host never sets it); a fixture passes [] to build the ungated catalog as its oracle.
        public var namedOnlyGate: Set<String> = ModelTiers.namedOnlyGate
        public var providerPreference: String
        public var requireReadOnly: Bool
        public var hasMaterialRefs: Bool
        public var capacityPlan: RCCRuntimeContract.CapacityPlan?
        public var executorContractSHA256: String
        public var now: Date
        public var showCodex: Bool
        /// The narrow chat-lane predicate for this request, computed by the
        /// host from the same function the executor uses.
        public var chatLaneEligible: Bool
        public var profiles: [Profile]
        /// Release 7a: the service tier the request names (`ServiceTierIntent`; "default" | "priority" |
        /// "ultrafast"), nil when it names none. Phase 2 slice A: always nil (dormant).
        public var serviceTierReading: String? = nil
        /// Release 7a (PLAN-7A-P2 step 5 items 2-3, S7-L18): the request without its speed words
        /// (`ServiceTierIntent.Reading.intentText`), read by the routing-word readers (v2, legacy, the unresolved
        /// sentence); nil = the request itself. `request` stays the owner's text (scope, class, language, hash).
        public var intentText: String? = nil
        /// Release 7a: the speed reader's refusal (`ServiceTierIntent.Refusal` raw value), nil when it did not refuse.
        public var serviceTierRefusal: String? = nil
        /// Refusal example probes keep the reader's decision but do not render recursive advice.
        var heldExampleProbe = false
        var heldSpeedMemo: ServiceTierIntent.HeldSpeedMemo?
        var heldSpeed: ServiceTierIntent.HeldSpeedMemo { heldSpeedMemo ?? ServiceTierIntent.HeldSpeedMemo() }
        var withHeldSpeedMemo: Input {
            if heldSpeedMemo != nil { return self }
            var copy = self
            copy.heldSpeedMemo = ServiceTierIntent.HeldSpeedMemo()
            return copy
        }
        // A held sentence can be built after R6 filtered the triggering request.
        // The fresh resend must begin with the same lexical inventory as the host.
        var heldExampleInventory: (profiles: [Profile], codexModels: [CodexModel])?
        var forNamedOnlyGate: Input {
            var copy = self
            copy.heldExampleInventory = (profiles, codexModels)
            return copy
        }
        /// Release 7a (step 6 item 3, T8): the service tiers Codex advertises per model (`model/list`
        /// `serviceTiers`); nil = not observed (no T8 check, as before the probes).
        public var codexServiceTiers: [String: [String]]? = nil
        /// The input the routing-word readers see: `request` replaced by `intentText` when one is set.
        var routingWordsInput: Input {
            guard let text = intentText, text != request else { return self }
            var copy = self; copy.request = text; copy.intentText = nil; return copy
        }
        /// Host-only opt-in. No ingress/config caller enables it in this patch.
        /// Both this capability and the immutable new-task marker are needed.
        public var enableRoutingIntentV2 = false
        public var routingIntentPolicyVersion: String? = nil
        public var codexModels: [CodexModel] = []
        public var claudeModels: [ClaudeModel] = []
        /// Fix F13 (LEAD-DECISION-3B decision 23): the RAW native ids R9
        /// judges delisting on (`RoutingLaw.delisted`), never the filtered
        /// lists above; nil = unknown, that pool's R9 stays dormant. Codex:
        /// every id model/list returned (`ActiveCodexCatalog.listedModelIDs`).
        /// Claude: the verified primary pin's listed ids
        /// (`ClaudeCLI.listedIDs`); nil without a verified primary pin.
        public var codexNativeIDs: [String]? = nil
        public var claudeNativeIDs: [String]? = nil
        /// Coverage-only inventory after native alias resolution; never used for routing.
        public var unprofiledNativeModels: [String: [String]] = [:]
        /// nil = not observed (treated as signed out).
        public var auth: [String: Auth] = [:]
        public var codexQuota: BackendHealth.QuotaSnapshot? = nil
        public var claudeQuota: BackendHealth.QuotaSnapshot? = nil
        public var accountIDs: [String: String] = [:]
        /// Active Claude quota cooldowns observed by the host. A real
        /// execution rejection outranks the metadata-only inventory: `true`
        /// cools every Claude profile; a family name
        /// (`BackendRecovery.claudeModelFamily`) cools only that family.
        public var claudeAccountQuotaBackoff = false
        public var claudeQuotaBackoffFamilies: Set<String> = []
        /// Stage 6b (S6-10): the single Claude account's refused model names
        /// (`ClaudeModelUnavailable`; per account in `claudeAccounts`).
        public var claudeUnavailableModels: Set<String> = []
        /// Lead decision S6-L17 (release 6b fix round 1): why Claude is not
        /// run while a pins file exists whose primary does not verify
        /// (`ClaudeCLIHost.unavailableReason`); nil otherwise. The host's
        /// Claude inventory is then empty, so Auto routes to Codex; a request
        /// only Claude could serve is refused with this reason
        /// (`Failure.claudePinsUnverified`), never a generic empty hold.
        public var claudePinsUnverified: String? = nil
        /// Lead decision S6-L33 (M-1, release 6b fix round 2): the primary pin
        /// verified but a configured secondary did not (its diagnostics). A
        /// request naming an exact Claude model missing from the catalog is
        /// then refused with both facts, unlinked (`claudeSecondaryPinMessage`).
        public var claudeSecondaryPinsUnverified: String? = nil
        /// Lead decision S6-L51 (fix round 3): every such secondary's own
        /// verification run was only aborted (`ClaudeCLI.pinPendingNote`):
        /// nothing failed, so the refusal is worded as pending
        /// (`claude_pins_verifying`), never as a failed pin.
        public var claudeSecondaryPinsPending = false
        /// Stage 5: every signed-in Claude dispatch account while more than
        /// one is (`BackendAccounts.dispatchAccounts`): each is its own pool
        /// instance and the single-account Claude fields above are unused.
        /// Empty (or one account) = one Claude pool, as before.
        public var claudeAccounts: [ClaudeAccount] = []
        /// Stage 5: the account owning the conversation's Claude session,
        /// when known (catalog `claude_session_account_id`, multi-account only).
        public var claudeSessionAccountID: String? = nil
        /// Codex slugs the native list reported but the host's general
        /// catalog dropped because their quota bucket is exhausted. They are
        /// in `codexModels` too (see `codexInventory`): they still define the
        /// pool's reference model, and every profile on them is quota_zero.
        public var codexQuotaExhaustedModels: Set<String> = []
        /// Codex models with an active cooldown (`CodexQuotaBackoff`), left
        /// by a real rate-limit or usage-limit rejection of that model. Like
        /// a cooled Claude family they are excluded with `quota_backoff`;
        /// they still define the pool's reference, so a cooled frontier
        /// model leaves its pool `reference_unavailable`.
        public var codexQuotaBackoffModels: Set<String> = []
        /// The surfaces an explicit route test names, or nil outside one.
        public var explicitRouteSurfaces: [String]? = nil
        /// Each explicit route's OWN effort/model words
        /// (`RoutingIntent.parse` of that route's payload), aligned with the
        /// host's original explicit route list; nil outside an explicit route
        /// test. One route's words never constrain another route.
        public var explicitRouteIntents: [RoutingIntent]? = nil
        /// Lead decision S6-L42 (release 6b fix round 3): each explicit
        /// route's own text, aligned with `explicitRouteSurfaces` (the host's
        /// original route list); nil outside an explicit route test. With it
        /// a route that names an exact model id gets the exact reading
        /// (`routeExactReading`); without it (a caller that gives only
        /// `explicitRouteIntents`) every route keeps those words.
        public var explicitRouteInstructions: [String]? = nil
        /// S6-L42: the language of OS-1's own sentences in this catalog
        /// ("ko" or "en"): the host passes the request's
        /// (`OS1ReplyLanguage.forRequest`). Nil = the request's own, else
        /// the interface language, read at build.
        public var replyLanguage: String? = nil
        /// The local model's readiness, probed only when an explicit route
        /// names the local surface; nil otherwise (no local row).
        public var localModel: LocalModelObservation? = nil
        /// Owner order 2026-11-05 (the objective function's third priority,
        /// latency, at no cost to the first two): this build did not wait for
        /// its provider probes (`defersProviderProbes`). Every profile the
        /// request admits is then recorded `probes_deferred` (never a sign-in,
        /// model or quota verdict nobody observed) and only the local row is
        /// offered; Core answers the reading locally or binds a full catalog.
        public var providerProbesDeferred: Bool = false
        /// Build 407 (R2): the host's `ownerRequestRunsReadOnly` verdict for
        /// the request. Nil (callers before 407) emits no admission facts.
        public var ownerScope: RCCRuntimeContract.Scope? = nil
        /// Release 8f (A-1): the App carried this submission's provider from its thread (`SessionHandoff.providerCarried`):
        /// the preference then reads as Auto for the law (`SessionHandoff.readsAsAuto`, lead decision S6D-L17).
        public var providerCarried: Bool = false
        /// Build 407 (R0(a)): an owner contract the host re-bound at catalog time.
        public var taskContract: RCCRuntimeContract.TaskContractFact? = nil
        /// Build 407 (R0(c), R11): the signed class table. Build 440 ships one
        /// certificate, `chat_explanatory`, whose basis is the compiled owner
        /// decision (`RCCClassOwnerDecision`), not a D4 measurement.
        public var classTable: RCCClassTable = .frozen
        /// K11: host-read D4 measurement artifacts, keyed by the
        /// `measurement_sha256` a table certificate names. Observations only:
        /// a certificate is emitted only when its artifact verifies
        /// (`RCCClassMeasurement.verified`).
        public var classMeasurements: [String: Data] = [:]
        /// K11: the harness scope this catalog's dispatches run under
        /// (`RCCClassMeasurement.harnessScope`). Nil loads no certificate.
        public var harnessProfile: String? = nil
        /// Build 441: the host's deterministic `RequestProfile` of the request
        /// (`RequestProfile.classify` with the host's shell and material
        /// facts). Emitted beside the admission facts only; nil emits none.
        /// Part 2: the host passes the combined profile
        /// (`RequestProfile.combine`, keyword rails first, then the local
        /// classifier's reading).
        public var requestProfile: RequestProfile? = nil
        /// Build 441 part 2: list prices (`ModelPriceTable.current()`). Each
        /// priced row's `estimated_cost_units` is then the USD of one typical
        /// OS-1 call on its model (`callUSD`, rounded to a millionth), the
        /// local model's row 0; nil (and an unpriced model) keeps null. A
        /// relative cost signal for Core's price-aware choice, never a quota
        /// or quality claim.
        public var priceTable: ModelPriceTable? = nil
        /// Build 442 (owner order 2026-10-27, DESIGN-3): the compiled
        /// capability table. With a profile whose local-classifier domain is
        /// known (and no strongest-model words), the catalog carries that
        /// domain's qualifying rows (`capability_routes`) for Core's deep
        /// nodes; nil emits none.
        public var capabilityTable: ModelCapabilityTable? = nil
        /// Build 447 (DESIGN-8): the routing law's switch and local reading
        /// (`RoutingLaw.catalogLaw`). Present = Core routes this request by
        /// the law (and the catalog carries no capability routes, which the
        /// law replaces); nil = build 446 (routing_policy=law_446).
        public var routingLaw: RCCRuntimeContract.RoutingLaw? = nil
        /// DESIGN-4 §8: the SHA-256 of the active price table's bytes
        /// (`ModelPriceTable.currentWithDigest`), or nil when unknown. The
        /// capability routes carry it beside the table's own price basis.
        public var priceTableSHA256: String? = nil
        /// Lead decisions S6-L78 and S6-L79 (release 6c): the local reader's
        /// answer for the latest correction (the one segment the host may
        /// ask about: `CorrectionCheck.plan`, `CorrectionCheck.run`), keyed
        /// by the segment's text. Computed before the build; nil, or no
        /// answer for the newest segment (the reader unavailable, not ready
        /// or timed out), reads as in 6b; an answer keyed by any other text
        /// (an older correction, the whole request) is never read
        /// (`v1Reading`).
        public var correctionCheck: [String: CorrectionCheck.Answer]? = nil
        public init(taskID: String, requestSHA256: String, request: String, providerPreference: String,
                    requireReadOnly: Bool, hasMaterialRefs: Bool, capacityPlan: RCCRuntimeContract.CapacityPlan?,
                    executorContractSHA256: String, now: Date, showCodex: Bool, chatLaneEligible: Bool,
                    profiles: [Profile]) {
            self.taskID = taskID; self.requestSHA256 = requestSHA256; self.request = request
            self.providerPreference = providerPreference; self.requireReadOnly = requireReadOnly
            self.hasMaterialRefs = hasMaterialRefs; self.capacityPlan = capacityPlan
            self.executorContractSHA256 = executorContractSHA256; self.now = now; self.showCodex = showCodex
            self.chatLaneEligible = chatLaneEligible; self.profiles = profiles
        }
    }
    /// How a pool was ranked. Kept beside the catalog for diagnosis; it is not
    /// part of the catalog wire.
    public struct PoolRanking: Equatable, Sendable {
        public var pool: String
        public var share: Double
        public var remainingFraction: Double?
        public var hoursToReset: Double
        public var resetUnknown: Bool
        public var score: Double?
    }
    public struct Output {
        public var candidates: [[String: Any]]
        public var exclusions: [RCCRuntimeContract.Exclusion]
        public var pools: [PoolRanking]
        public var intent: RoutingIntent
        public var intentV2: RCCRuntimeContract.RoutingIntentV2? = nil
        /// Release 7a: the service tier the catalog is built for (catalog `service_tier`), nil when none is named.
        public var serviceTier: String? = nil
        /// Tier of every tiered model in `candidates` (`ModelTiers`).
        public var modelTiers: [String: String] = [:]
        /// Per offered model with known quota: the same pool score the pool
        /// order uses (capacity share x that model's own remaining quota /
        /// hours to its own reset, at most 1), in integer parts per billion so
        /// both sides compare exact values, so the host can rank pools by the
        /// model a node actually binds (build 378), not by another model's quota.
        public var quotaScores: [String: Int] = [:]
        /// The highest known native effort of each represented model, before
        /// signed-profile/quota filtering. Metadata only, never a new row or
        /// execution permission. Names of an evidenced native Claude alias row
        /// share its ceiling; unrelated models do not.
        public var nativeReferenceEfforts: [String: [String: String]] = [:]
        /// An explicit route test's per-route intents (see Input).
        public var explicitRouteIntents: [RoutingIntent]? = nil
        /// Lead decision S6-L42 (release 6b fix round 3): per explicit route
        /// (aligned with `explicitRouteIntents`), the owner-facing sentence of
        /// a route the host states unavailable: it names an exact model no
        /// row of its surface serves, or its text cannot be read as v2 reads
        /// it (catalog `explicit_route_intents[i].unavailable`). Nil for a
        /// route that may run; nil overall outside an explicit route test.
        public var explicitRouteUnavailable: [String?]? = nil
        /// Build 407 admission facts (see `admissionFacts`); nil before 407.
        public var admission: AdmissionFacts? = nil
        /// R9: each pool's stated reference succession (catalog
        /// `reference_succession`); empty while R9 is dormant.
        public var referenceSuccession: [RoutingLaw.Succession] = []
        /// Stage 5: catalog `claude_session_account_id` (multi-account only).
        public var claudeSessionAccountID: String? = nil
        /// Lead decision S6-L20 (release 6b fix round 2): each offering pool's
        /// reference model names, keyed by quota pool (catalog
        /// `reference_models`; empty list = the pool has no reference row).
        public var referenceModels: [String: [String]] = [:]
        /// Lead decision S6-L26: an explicit route test's offered models that
        /// a route's own family word never binds (catalog
        /// `family_word_excluded_models`; empty elsewhere).
        public var familyWordExcludedModels: [String] = []
        /// Release 8a C (PR2-8): why each model's own profiles were excluded in
        /// this build (the profile loop's reasons, sorted). Host-only: the
        /// catalog never carries it (`catalogData` writes named keys only).
        public var modelExclusionReasons: [String: [String]] = [:]
    }

    /// Stage 5: the Claude family as one inventory, for what is judged per
    /// family (R9): every account's models, the raw lists united only when
    /// every account's is known, signed in when any account is.
    public static func familyView(_ input: Input) -> Input {
        guard input.claudeAccounts.count >= 2 else { return input }
        var view = input, seen = Set<String>()
        view.claudeModels = input.claudeAccounts.flatMap(\.models).filter { seen.insert($0.model).inserted }
        let lists = input.claudeAccounts.map(\.nativeIDs)
        view.claudeNativeIDs = lists.contains { $0 == nil } ? nil : Array(Set(lists.compactMap { $0 }.flatMap { $0 })).sorted()
        view.auth["claude"] = input.claudeAccounts.contains { $0.auth == .subscription } ? .subscription : input.claudeAccounts[0].auth
        return view
    }
    /// R9 (17a; fix F13, decision 23): the active reference successions of
    /// this build, keyed by provider (`RoutingLaw.succession`). Delisting is
    /// judged on the raw native ids only (`codexNativeIDs`,
    /// `claudeNativeIDs`; nil keeps that pool dormant); the successor must be
    /// one of this build's names with a signed row at its native ceiling. No
    /// quota exhaustion, cooldown or zero reading holds R9: quota-held models
    /// stay in the raw lists, so the former provider-wide hold could only
    /// cancel a genuine succession.
    public static func successions(_ input: Input, ceiling: (String, String) -> String?) -> [String: RoutingLaw.Succession] {
        var out: [String: RoutingLaw.Succession] = [:]
        for provider in ["codex", "claude"] {
            let offered = provider == "codex" ? input.codexModels.map(\.slug) : input.claudeModels.map(\.model)
            let raw = provider == "codex" ? input.codexNativeIDs : input.claudeNativeIDs
            out[provider] = RoutingLaw.succession(provider: provider, delisted: RoutingLaw.delisted(provider: provider, raw: raw),
                offered: offered, ceiling: { ceiling(provider, $0) },
                signed: { model, effort in input.auth[provider] == .subscription &&
                    !ModelTiers.isPendingRouteCore(model, in: input.pendingRouteCore) &&
                    input.profiles.contains { $0.provider == provider && $0.model == model && $0.effort == effort } })
        }
        return out
    }
    /// Build 407: what the Core admission law reads besides the rows. Facts
    /// only: no row is added, removed or reordered by them.
    public struct AdmissionFacts: Equatable, Sendable {
        public var ownerScope: RCCRuntimeContract.Scope
        public var chatLaneEligible: Bool
        public var requestClass: RCCRuntimeContract.RequestClass
        public var taskContract: RCCRuntimeContract.TaskContractFact?
        public var classCertificate: RCCRuntimeContract.ClassCertificate?
        public var classProviderPin: String?
        /// K11 diagnostics, never on the wire: why this class's table
        /// certificate was not loaded (nil when loaded or when none exists).
        public var classCertificateRejection: RCCClassMeasurement.Rejection? = nil
        /// Build 441: the host's request profile, a routing fact for Core's
        /// graded admission (never a certificate); nil emits none.
        public var requestProfile: RequestProfile? = nil
        /// Build 442: the profile's domain's capability-qualified rows
        /// (`capabilityRoutes(_:)`), a routing fact for Core's deep nodes,
        /// never a certificate; nil emits none.
        public var capabilityRoutes: RCCRuntimeContract.CapabilityRoutes? = nil
        /// Build 447: the routing law's switch and reading; nil emits none.
        public var routingLaw: RCCRuntimeContract.RoutingLaw? = nil
    }
    public enum Failure: Error, Equatable {
        /// Never truncate: an oversize inventory is an explicit boundary.
        case exceedsBound(Int)
        /// No row and no recorded reason (no configured profile for the
        /// admitted providers): a malformed configuration, not a hold reason.
        case unexplainedEmptyCatalog
        case intentPolicyUnavailable
        case intentUnresolved
        /// Lead decision S6-L17: the catalog is empty, Claude is not run
        /// (`Input.claudePinsUnverified`), and the request admits only Claude
        /// profiles (an exact Claude model or a Claude family word, the
        /// Claude tile, or Codex hidden or at 0 % capacity): an explained
        /// refusal that names the pin failure (`claudePinsUnverifiedMessage`).
        case claudePinsUnverified
        /// Lead decisions S6-L23/S6-L34: the pin verification has no result
        /// yet (still running): `claude_pins_verifying`, which Core retries at
        /// refresh and then holds with the "still running" sentence.
        case claudePinsVerifying
        /// Lead decision S6-L33 (M-1): a named exact Claude model missing from
        /// the catalog while a configured secondary pin does not verify.
        case claudeSecondaryPinUnverified(String)
        /// Lead decision S6-L27: the owner named one exact model the task's
        /// provider scope cannot run (a Codex id on the Claude tile): an
        /// explained `explicit_constraint_unavailable` refusal naming it
        /// (`explicitConstraintMessage`), held like the builder failures.
        case explicitConstraintUnavailable(String)
        /// Release 7a (DESIGN-7A §3.7 T1-T5): the speed reading refused; the sentence, rendered by the builder in the
        /// request's language (S7-L26). Core kind `intent_unresolved`.
        case serviceTierUnresolved(String)
        /// Release 7a (T6, T7, T8, T9, T10): a named speed that cannot run here; the rendered sentence. Core kind
        /// `explicit_constraint_unavailable`.
        case serviceTierUnavailable(String)
    }

    // MARK: Preference

    /// GPT surfaces are no longer routed; a persisted GPT preference spends
    /// the same OpenAI account through Codex.
    public static func normalizedPreference(_ preference: String) -> String {
        ["gpt-chat", "chatgpt"].contains(preference) ? "codex" : preference
    }
    /// Which executed surfaces a host preference admits. Claude names the
    /// Anthropic family: its bounded chat lane runs only when its gate holds.
    public static func admits(preference: String, surface: String) -> Bool {
        switch normalizedPreference(preference) {
        case "auto": return ["codex", "claude", "claude-chat"].contains(surface)
        case "codex": return surface == "codex"
        case "claude": return surface == "claude" || surface == "claude-chat"
        case "claude-chat": return surface == "claude-chat"
        default: return false
        }
    }
    static func providerSurfaces(_ provider: String) -> [String] {
        provider == "codex" ? ["codex"] : ["claude", "claude-chat"]
    }
    static func pool(_ provider: String) -> String { provider == "codex" ? "openai_codex" : "anthropic_shared" }
    static func capacity(_ provider: String, _ plan: RCCRuntimeContract.CapacityPlan?) -> Int {
        guard let plan else { return 100 }
        return provider == "codex" ? plan.codex : plan.claude
    }
    /// The owner named this provider's surface (not Auto), which overrides a
    /// 0% capacity for that provider: the host preference, or one route of an
    /// explicit route test. A GPT route names nothing: it is dropped.
    public static func named(_ provider: String, preference: String, explicitSurfaces: [String]? = nil) -> Bool {
        func names(_ surface: String) -> Bool {
            provider == "codex" ? surface == "codex" : ["claude", "claude-chat"].contains(surface)
        }
        return names(normalizedPreference(preference)) || (explicitSurfaces ?? []).contains(where: names)
    }
    /// The capacity plan the execution authorization receives for a row of
    /// `provider`. The server denies a provider whose capacity is 0, so a
    /// provider the catalog admitted only because the owner named it is sent
    /// at 100 (the former fixed plan); one the owner did not name at 0 is
    /// refused here (nil), exactly as the catalog excluded it. Absent = 100/100.
    public static func authorizationCapacity(_ plan: RCCRuntimeContract.CapacityPlan?, provider: String,
                                             preference: String, explicitSurfaces: [String]?) -> RCCRuntimeContract.CapacityPlan? {
        guard var value = plan else { return .init(codex: 100, claude: 100) }
        guard capacity(provider, value) == 0 else { return value }
        guard named(provider, preference: preference, explicitSurfaces: explicitSurfaces) else { return nil }
        if provider == "codex" { value.codex = 100 } else { value.claude = 100 }
        return value
    }
    /// The owner-text intent the builder applies. An explicit route test has
    /// none: each route's payload is not a routing constraint for every route.
    /// Lead decision S6-L27 (release 6b fix round 2): an exact id the owner
    /// names binds on the legacy reading too (see `v1ExactReading`); family
    /// words keep the legacy parse and S6-3. Lead decision S6-L45 (fix round
    /// 3): a continuation is read field by field, latest words first
    /// (`v1Reading`).
    public static func intent(_ input: Input) -> RoutingIntent {
        if input.routingIntentPolicyVersion != nil { return RoutingIntent() }
        guard input.explicitRouteSurfaces == nil else { return RoutingIntent() }
        return v1Reading(input).intent
    }
    /// The model ids the host knows (execution profiles and native
    /// inventories): v2's exact-id resolution reads only these.
    static func knownModelIDs(_ input: Input) -> Set<String> {
        Set(input.profiles.map(\.model) + input.codexModels.map(\.slug) + input.claudeModels.map(\.model) +
            input.claudeAccounts.flatMap(\.models).map(\.model))
    }
    /// R4: the model's offered levels, using the same Claude units and native row identity as the build.
    package static func offeredEfforts(_ model: String, _ input: Input) -> Set<String> {
        var offered = Set(input.profiles.filter { $0.model == model }.map(\.effort))
        offered.formUnion(input.codexModels.filter { $0.slug == model }.flatMap(\.supportedEfforts))
        let claudeLists = input.claudeAccounts.count >= 2 ? input.claudeAccounts.map { account in
            account.models.filter { !account.unavailableModels.contains($0.model) }
        } : [input.claudeModels.filter { !input.claudeUnavailableModels.contains($0.model) }]
        for rows in claudeLists {
            guard let native = rows.first(where: { $0.model == model }) else { continue }
            if let rank = native.nativeRank {
                offered.formUnion(rows.filter { $0.nativeRank == rank }.flatMap(\.supportedEfforts))
            } else {
                offered.formUnion(native.supportedEfforts)
            }
        }
        return offered.intersection(effortOrder)
    }

    static func intentV2(_ input: Input) -> RCCRuntimeContract.RoutingIntentV2? {
        guard v2PathActive(enable: input.enableRoutingIntentV2, version: input.routingIntentPolicyVersion,
                           explicitRouteSurfaces: input.explicitRouteSurfaces) else { return nil }
        return RoutingIntent.parseV2(input.intentText ?? input.request, knownModelIDs: knownModelIDs(input))
    }
    /// Release 9b (ruling R1, shared with `lawReadingText`): the v2 path is on (the host's capability and the request's marker)
    /// and the request is no explicit route test.
    static func v2PathActive(enable: Bool, version: String?, explicitRouteSurfaces: [String]?) -> Bool {
        enable && version == RCCRuntimeContract.RoutingIntentV2.version && explicitRouteSurfaces == nil
    }
    /// Release 9a's keep rule for `routing_law.owner_scope`, as far as it is known before the provider probes (ruling R1:
    /// the builder and the reading start share it): a reading Core runs the law inside, on the Auto preference.
    public static func lawOwnerScopeHolds(_ intent: RCCRuntimeContract.RoutingIntentV2?, providerPreference: String) -> Bool {
        intent?.lawOwnerScope == true && normalizedPreference(providerPreference) == "auto"
    }
    /// Release 8f (item A; lead decisions S8F-L1, S8F-L2, S8F-L19): whether an amendment's catalog states
    /// `routing_law.owner_scope: "law_v1"`, so that the law routes it as it routes the same envelope on plain Auto,
    /// restricted to the rows of its provider or of the model its thread names (before 8f a carried or tiled amendment
    /// ran at the provider's reference ceiling: Core's `providerChosen` -> owner_words). All of:
    /// 1. the v1 path (no v2 marker, no explicit route test) and a continuation envelope;
    /// 2. no segment states an effort, the native ceiling or a quality target (S8F-L2): the original is read by the
    ///    request readers only (`RoutingIntent.parse`, `parseV2`: "배열의 최대값" is no effort), each correction also by
    ///    6d's correction lexicon (`ModelCorrection.effortWords`, any hit keeps today's path);
    /// 3. the v1 reading is no refusal and binds no effort, and either (a) the preference reads as Auto (`auto`, or
    ///    `codex`/`claude` carried, S6D-L17) and the reading names a family or an exact model the host knows (no rows: as
    ///    9a's `droppedModel`, no scope), or (c) the preference is `codex` or `claude`, carried or a real tile, and the
    ///    reading names nothing (the scope is the provider's surfaces, a pool filter).
    /// Not: a real tile with a named model or family (9a's lead decision 1), `auto` with nothing named (already the law's;
    /// its catalog stays byte-identical). The policy (law_9a, not law_447) is the caller's (`owner_scope` "law").
    public static func amendmentLawScope(_ input: Input) -> Bool {
        guard input.routingIntentPolicyVersion == nil, input.explicitRouteSurfaces == nil else { return false }
        let thread = readContinuation(input.routingWordsInput.request)
        guard thread.originalDepth != 0 else { return false }
        let preference = normalizedPreference(input.providerPreference)
        let provider = ["codex", "claude"].contains(preference)
        guard preference == "auto" || provider else { return false }
        var blankedOriginal: String?
        let reading = v1Reading(input, outputLanguage: OS1Localization.outputLanguage, onBlankOriginal: { blankedOriginal = $0 },
                                continuation: thread)
        switch reading.exact {
        case .none, .exact: break
        default: return false
        }
        let intent = reading.intent
        guard intent.effort == nil else { return false }
        let known = knownModelIDs(input)
        let named = intent.modelFamily != nil || intent.exactModel != nil
        if named {
            // (a): Auto or a carried provider only; the named model or family has rows (9a's droppedModel).
            guard preference == "auto" || input.providerCarried else { return false }
            if let model = intent.exactModel, !known.contains(where: { $0.lowercased() == model.lowercased() }) { return false }
            if let family = intent.modelFamily, !known.contains(where: { RoutingIntent.model($0, belongsTo: family) }) { return false }
        } else if !provider {
            return false   // `auto` with nothing named: the law already routes it (byte-identical catalog)
        }
        let segments = thread.segments
        for (index, segment) in segments.enumerated() {
            let v2 = RoutingIntent.parseV2(segment, knownModelIDs: known)
            // A v2 reading that does not resolve (a superlative such as "가장 똑똑한 모델로", a held name) is unsure: today's path.
            let legacyEffort: String?
            if index == segments.count - 1, let blankedOriginal {
                legacyEffort = CorrectionReading.cappedEffort(RoutingIntent.parse(blankedOriginal).effort,
                                                             unblanked: RoutingIntent.parse(segment).effort)
            }
            else { legacyEffort = RoutingIntent.parse(segment).effort }
            if legacyEffort != nil || v2.effort != nil || v2.requireNativeCeiling || v2.qualityTarget != nil ||
                v2.state != "resolved" {
                return false
            }
            // A correction (every segment but the last, the original): also 6d's correction effort lexicon.
            if index < segments.count - 1, !ModelCorrection.effortWords(segment, correction: true).isEmpty { return false }
        }
        return true
    }
    /// Release 9b (stage9b/DESIGN-9B.md section 2.1): the text the local reader is given for this request, decided before
    /// the reading starts: the task text (`RoutingIntent.taskText`) only under law_9a, on Auto, when the reading is
    /// consulted, on the v2 path, and when the v2 reading (with the execution profiles' model ids, the only ids known before
    /// the probes) is one the law runs inside; else the request itself (every byte as before 9b).
    /// `explicitRouteSurfaces` is passed as nil because `mode == .auto` is checked first: main.swift sets the input's
    /// `explicitRouteSurfaces` only in the explicit route test mode.
    public static func lawReadingText(request: String, policy: RoutingLaw.Policy, mode: RCCRuntimeContract.Mode, forbidsModel: Bool,
                                      providerPreference: String, routingIntentPolicyVersion: String?, enableRoutingIntentV2: Bool,
                                      profileModelIDs: Set<String>) -> String {
        lawReading(request: request, policy: policy, mode: mode, forbidsModel: forbidsModel, providerPreference: providerPreference,
                   routingIntentPolicyVersion: routingIntentPolicyVersion, enableRoutingIntentV2: enableRoutingIntentV2,
                   profileModelIDs: profileModelIDs).text
    }
    /// Release 7a (lead decision S7-L18): the text the local reader reads is decided on the request without its speed
    /// words (`speedFreeText`): 9b's task text of that text when 9b would read the task (`isTask`: the wire's
    /// `reading_text: "task"`), else that text itself. A request with no speed word reads exactly as before 7a.
    public static func lawReading(request: String, policy: RoutingLaw.Policy, mode: RCCRuntimeContract.Mode, forbidsModel: Bool,
                                  providerPreference: String, routingIntentPolicyVersion: String?, enableRoutingIntentV2: Bool,
                                  profileModelIDs: Set<String>) -> (text: String, isTask: Bool) {
        let base = speedFreeText(request, profileModelIDs: profileModelIDs)
        guard policy == .law9a, mode == .auto, !forbidsModel,
              v2PathActive(enable: enableRoutingIntentV2, version: routingIntentPolicyVersion, explicitRouteSurfaces: nil),
              lawOwnerScopeHolds(RoutingIntent.parseV2(base, knownModelIDs: profileModelIDs), providerPreference: providerPreference),
              let task = RoutingIntent.taskText(base, knownModelIDs: profileModelIDs) else { return (base, false) }
        return (task, true)
    }
    /// Release 7a (S7-L18): the request without the speed words the speed reader consumed (`ServiceTierIntent`, with the
    /// execution profiles' model ids, the set known before the probes); the request itself when it names no speed or the
    /// speed reading refuses. One pure function for the reading start and the execute path's receipt keys.
    public static func speedFreeText(_ request: String, profileModelIDs: Set<String>) -> String {
        ServiceTierIntent.read(request, knownModelIDs: profileModelIDs).intentText
    }
    /// Release 9b (ruling R6b): the receipt keys under which this task's catalog may have stored its local reading, in the
    /// order the execute path looks them up. The task text's key first, then the request's, when the current policy is
    /// law_9a, the task was Auto on the Auto preference and the request has a task text (with the execution profiles' ids, the
    /// set the reading start uses); otherwise the request's key alone (the lookup before 9b, byte for byte). A receipt under
    /// the task text's key exists only if a build of this task read the task text (the key holds the task id and the hash of
    /// the text read), so the facts the execute path lacks (the v2 marker, the hard zero) need not be re-decided.
    public static func lawReadingKeys(taskID: String, request: String, requestSHA256: String, policy: RoutingLaw.Policy,
                                      originalMode: RCCRuntimeContract.Mode?, originalProviderPreference: String?,
                                      profileModelIDs: Set<String>) -> [String] {
        let requestKey = LocalRequestClassifier.cacheKey(taskID: taskID, requestSHA256: requestSHA256)
        // Release 7a (S7-L18): a reading of the request without its speed words is stored under that text's key, looked
        // up first; with no speed word `base == request` and the keys are exactly 9b's.
        let base = speedFreeText(request, profileModelIDs: profileModelIDs)
        let baseKeys = base == request ? [requestKey]
            : [LocalRequestClassifier.readingKey(taskID: taskID, request: request, requestSHA256: requestSHA256, readingText: base), requestKey]
        guard policy == .law9a, originalMode == .auto, normalizedPreference(originalProviderPreference ?? "") == "auto",
              let task = RoutingIntent.taskText(base, knownModelIDs: profileModelIDs) else { return baseKeys }
        return [LocalRequestClassifier.readingKey(taskID: taskID, request: request, requestSHA256: requestSHA256, readingText: task)]
            + baseKeys
    }

    /// Lead decision S6-L27 (release 6b fix round 2; REVIEW-6B L15-B-1, M1,
    /// L15-B-2): a named exact model id is never silently dropped on the
    /// legacy (v1) reading: a provider tile, an explicit `--provider` run, a
    /// Fleet profile, a correction follow-up (configured Auto included), a
    /// read-only readback, a stored task. v2's exact-id resolution
    /// (`RoutingIntent.parseV2ExactIDs`, the host's known ids and aliases) is
    /// applied to the owner text:
    /// - one exact model inside the task's provider scope binds, as v2 binds
    ///   it (`exact`: the catalog keeps only its rows, `routing_intent.exact_model`);
    /// - a model outside that scope is held as an explained
    ///   `explicit_constraint_unavailable` refusal naming it (`outOfScope`);
    /// - text v2 would refuse as unresolved is refused the same way
    ///   (`unresolved`, with the text that decided, for the sentence).
    /// Text that names no exact id (family words, effort words, nothing) keeps
    /// the legacy reading and S6-3 unchanged (`none`). Never on the v2 path;
    /// an explicit route test reads each route's own words instead
    /// (`routeExactReading`, lead decision S6-L42).
    /// A correction follow-up (a continuation text) is read field by field,
    /// latest words first (`v1Reading`, lead decision S6-L45): this is the
    /// exact reading of the segment that decides its model. A correction
    /// segment that speaks about the model is read by lead decision S6-L66
    /// (fix round 3c): one whole-sentence template binds its id, its family or
    /// its provider; anything else is refused with its own sentence
    /// (`refused`).
    public enum V1ExactReading: Equatable, Sendable {
        case none
        case exact(String)
        case outOfScope(String)
        case unresolved(String)
        /// Fix round 3c (lead decisions S6-L66 and S6-L68): a correction
        /// segment refused with this sentence (in the segment's language).
        case refused(String)
    }
    public static func v1ExactReading(_ input: Input, outputLanguage: String = OS1Localization.outputLanguage) -> V1ExactReading {
        v1Reading(input, outputLanguage: outputLanguage).exact
    }

    /// The legacy (v1) reading of the owner's text: S6-L27's exact reading
    /// and the intent the builder applies.
    /// Lead decision S6-L45 (release 6b fix round 3; RI-F1, RI-M1, RI-M2;
    /// replaces S6-L27's "Corrections" rule): on a continuation
    /// (`ExecutionSteering.continuationParts`) the owner's latest words
    /// decide, field by field. Its segments are read latest first: the
    /// correction, then the original, recursively.
    /// - Model: the latest segment that speaks about the model decides, by
    ///   that segment alone; older segments' model words are not read.
    ///   - The original request (the oldest segment) keeps S6-L45's reading
    ///     (fresh words: pasted text often contains ids). A model word is an
    ///     id-shaped token in an owner setting or an owner mention, negated
    ///     or not (`RoutingIntent.ModelWords`), a family word (v2's spans or
    ///     the segment's own legacy parse), a provider surface word or a
    ///     superlative. With an id-shaped token: S6-L27's exact reading of
    ///     the segment (one registered id in the task's provider scope binds,
    ///     `exact`; one outside it holds, named, `outOfScope`; what v2
    ///     refuses is refused with v2's sentence, `unresolved`). Without one:
    ///     the segment's own legacy parse gives the family (S6-3 applies).
    ///   - A correction segment (lead decisions S6-L66 to S6-L69, fix round
    ///     3c; `ModelCorrection.readCorrection`). It changes the model only
    ///     by a short whole-sentence template; everything else that mentions
    ///     a model is refused, so nothing depends on recognising every
    ///     negation.
    ///     - No routing word (an id-shaped token, a family word, a provider
    ///       name, "another model", a superlative; outside closed quotes and
    ///       code; S6-L74, fix round 3d: also a Korean family spelling glued
    ///       to Hangul before a particle, and "모델"/"model" as a word;
    ///       S6-L76, fix round 3e: more recall spellings): the next older
    ///       segment is read. An effort word with a negation or condition
    ///       cue is `refused` (S6-L68; every effort word, S6-L75 and S6-L76).
    ///       Lead decisions S6-L78 and S6-L79 (release 6c): the LATEST
    ///       correction only (the newest segment of the continuation), when
    ///       6b reads nothing from it (no effort either) and the local
    ///       reader read it as asking, or perhaps asking, to change, choose,
    ///       avoid or exclude a model, a provider or the effort
    ///       (`correctionCheck`: yes or unsure), is `refused` with
    ///       `CorrectionCheck.refusal` when the older segments carry a
    ///       constraint (an exact id, a family, an effort, or a provider a
    ///       segment directs, S6-L84); "no", no answer or no constraint: the
    ///       older segments, as in 6b. An older correction is always read as
    ///       in 6b, whatever the reader would say about it (a refusal is a
    ///       question to the owner; the next message answers it). The
    ///       sentence's example names a model word of the thread's provider
    ///       (lead decision S6-L90: "sol" or "opus").
    ///     - A template (`T로 해줘`, `T한테 시켜줘`, `T 써줘`, `use T`,
    ///       `switch to T`, `run it on T`, with one effort phrase): a
    ///       registered id binds by S6-L27 (`exact` in the task's provider
    ///       scope, `outOfScope` outside it); a family word is the family
    ///       constraint (S6-3); a provider name must be the task's provider
    ///       as the App set it, else `refused`; the template's effort is the
    ///       effort.
    ///     - Anything else with a routing word: `refused`, with one sentence
    ///       that names the words and says how to say it ("another model"
    ///       and a superlative: which model). Never an older segment.
    /// - Effort: the latest segment whose own legacy parse names an effort
    ///   (a template's own effort phrase for a template), if it is the
    ///   model-deciding segment or newer. A model word newer than every
    ///   effort word leaves the effort unset.
    /// A continuation in which no segment speaks about the model keeps the
    /// legacy reading of the whole text. A text that is no continuation keeps
    /// S6-L27 (an id in a setting; a mention alone does not engage it).
    /// Release 8a (FIXES-8A-R.md D4): `outputLanguage` is the response language its correction sentences take.
    public static func v1Reading(_ input: Input, outputLanguage: String = OS1Localization.outputLanguage)
        -> (exact: V1ExactReading, intent: RoutingIntent) {
        v1Reading(input, outputLanguage: outputLanguage, onBlankOriginal: nil)
    }

    private static func v1Reading(_ originalSource: Input, outputLanguage: String, onBlankOriginal: ((String) -> Void)?,
                                  onOperation: ((ReaderOperation) -> Void)? = nil, continuation: ContinuationReading? = nil,
                                  onOutOfScopeOriginalEffort: ((String?) -> Void)? = nil, onOutOfScopeCorrection: ((Int) -> Void)? = nil)
        -> (exact: V1ExactReading, intent: RoutingIntent) {
        guard originalSource.routingIntentPolicyVersion == nil, originalSource.explicitRouteSurfaces == nil else { return (.none, RoutingIntent()) }
        let source = originalSource.withHeldSpeedMemo
        let rawRequest = source.request
        // Release 7a (S7-L18): the legacy reading reads the request without its speed words.
        let input = source.routingWordsInput
        let known = knownModelIDs(input)
        let thread = continuation ?? readContinuation(input.request, onOperation: onOperation)
        guard thread.originalDepth != 0 else {
            var parsedLegacy: RoutingIntent?
            func legacy() -> RoutingIntent {
                if let parsedLegacy { return parsedLegacy }
                let parsed = RoutingIntent.parse(input.request)
                parsedLegacy = parsed
                return parsed
            }
            var cachedEfforts: (legacy: String?, v2: String?)?
            func heldEfforts(model: String? = nil) -> (legacy: String?, v2: String?) {
                if let cachedEfforts { return cachedEfforts }
                let pair = CorrectionReading.heldEfforts(raw: rawRequest, speedFree: input.request, input: source,
                                                         known: known, exactModel: model, legacy: { legacy().effort })
                cachedEfforts = pair
                return pair
            }
            func heldLegacyEffort() -> String? { heldEfforts().legacy }
            func heldCarry(model: String? = nil) -> String? {
                let pair = heldEfforts(model: model)
                return pair.legacy ?? pair.v2
            }
            let reading = CorrectionReading.exactReading(input.request, mentions: false, input: input, known: known)
            let whole = reading.exact
            func korean() -> Bool {
                OS1ReplyLanguage.sentenceIsKorean(for: rawRequest, outputLanguage: outputLanguage)
            }
            if case .exact(let model) = whole {
                guard CorrectionReading.isHeld(model) else { return (whole, RoutingIntent(effort: legacy().effort, exactModel: model)) }
                let pair = heldEfforts(model: model)
                return CorrectionReading.heldBinding(model: model, legacy: pair.legacy, v2: pair.v2,
                                                     input: source, remaining: rawRequest, korean: korean(), amendment: false)
            }
            if case .outOfScope(let model) = whole, CorrectionReading.isHeld(model) {
                return (whole, RoutingIntent(effort: heldCarry(model: model), modelFamily: legacy().modelFamily))
            }
            if case .none = whole {
                var scanned = false
                let scan = heldNameScan(input.request, known: known) { operation in
                    scanned = true
                    onOperation?(operation)
                }
                // If the regex pass disproved a prefilter hit, do not scan
                // those same words again just because speed was removed.
                if let outcome = CorrectionReading.heldOutcome(text: input.request, raw: scanned && scan == nil ? input.request : rawRequest,
                                                                scan: scan, holdEffort: heldCarry(), input: source,
                                                                remaining: rawRequest, known: known, amendment: false,
                                                                onOperation: onOperation, korean: korean()) {
                    switch outcome {
                    case .bind(let model):
                        guard CorrectionReading.admitsModel(model, input) else {
                            return (.outOfScope(model), RoutingIntent(effort: heldCarry(model: model)))
                        }
                        let pair = heldEfforts(model: model)
                        return CorrectionReading.heldBinding(model: model, legacy: pair.legacy, v2: pair.v2,
                                                             input: source, remaining: rawRequest, korean: korean(), amendment: false)
                    case .hold(let sentence): return (.refused(sentence), RoutingIntent())
                    case .netOnly: return (.none, RoutingIntent(effort: heldLegacyEffort()))
                    case .blank(let scan):
                        let tb = CorrectionReading.exactReading(CorrectionReading.blanked(scan), mentions: false, input: input, known: known).exact
                        var lb = RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))
                        lb.effort = CorrectionReading.cappedEffort(lb.effort, unblanked: heldLegacyEffort())
                        if case .exact(let model) = tb { return (tb, RoutingIntent(effort: lb.effort, exactModel: model)) }
                        if case .unresolved = tb { return (.unresolved(input.request), lb) }
                        return (tb, lb)
                    }
                }
            }
            return (whole, legacy())
        }
        let legacy = RoutingIntent.parse(input.request)
        // Lead decision S6D-L6 (release 6d): every correction rule lives in the one parser, `CorrectionReading`; the
        // response language (8a D4) goes with it (fix design T5-D4).
        let segments = thread.segments
        var rawParts: [String]?
        var projected = false
        func originalParts() -> [String]? {
            if !projected {
                rawParts = rawRequest == input.request ? segments : thread.project(onto: rawRequest)
                projected = true
            }
            return rawParts
        }
        return CorrectionReading.read(input, segments: segments, rawOriginal: {
            guard rawRequest != input.request, mayContainHeldSpelling(rawRequest, known: known) else {
                return segments.last ?? input.request
            }
            return originalParts()?.last ?? segments.last ?? input.request
        }, onBlankOriginal: onBlankOriginal, source: source, remaining: {
            originalParts()?.reversed().joined(separator: "\n\n")
        }, onOperation: onOperation, known: known, legacy: legacy, outputLanguage: outputLanguage,
           onOutOfScopeOriginalEffort: onOutOfScopeOriginalEffort, onOutOfScopeCorrection: onOutOfScopeCorrection)
    }

    // Counts builder-owned splits, including raw correction delimiter searches,
    // on the observed v1 pass. Inherited speed/provider walks are outside it.
    enum ReaderOperation { case heldRegexScan, continuationSplit, boundaryProjection }

    public static func stage8tReaderOperations(_ input: Input) -> (heldRegexScans: Int, continuationSplits: Int, boundaryProjections: Int) {
        var count = (heldRegexScans: 0, continuationSplits: 0, boundaryProjections: 0)
        _ = v1Reading(input, outputLanguage: "auto", onBlankOriginal: nil, onOperation: {
            switch $0 {
            case .heldRegexScan: count.heldRegexScans += 1
            case .continuationSplit: count.continuationSplits += 1
            case .boundaryProjection: count.boundaryProjections += 1
            }
        })
        return count
    }

    /// Fixture probe for the added prefilter alone; inherited readers are
    /// measured separately by the catalog fixtures.
    public static func stage8tHeldPrefilterMatches(_ input: Input) -> Bool {
        mayContainHeldSpelling(input.routingWordsInput.request, known: knownModelIDs(input))
    }

    /// Fixture projection of the typed UTF-16 spans, before blanking.
    package static func stage8tHeldSpans(_ input: Input) -> [(range: NSRange, model: String, suffixForm: Bool)] {
        heldNameScan(input.routingWordsInput.request, known: knownModelIDs(input))?.names.map {
            (range: $0.range, model: $0.model, suffixForm: $0.suffixForm)
        } ?? []
    }

    private struct ContinuationReading {
        let segments: [String]
        let originalDepth: Int
        let onOperation: ((ReaderOperation) -> Void)?

        func freshBody(raw: String, speedFree: String) -> String? {
            guard originalDepth != 0 else { return raw }
            let parts = raw == speedFree ? segments : project(onto: raw)
            return parts?.reversed().joined(separator: "\n\n")
        }

        // Speed removal rewrites leaves, not the ASCII envelope headers. The
        // speed-free walk already decided the nesting. Reuse the suffix
        // boundary when possible and account for a raw delimiter search if not.
        func project(onto raw: String) -> [String]? {
            onOperation?(.boundaryProjection)
            let prefix = ExecutionSteering.continuation(original: "", correction: "")
            guard let firstHeader = prefix.range(of: ExecutionSteering.continuationOriginalHeader) else { return nil }
            let opening = prefix[..<firstHeader.upperBound]
            var start = raw.startIndex, end = raw.endIndex
            var corrections: [String] = []
            for _ in 0..<originalDepth {
                guard raw[start..<end].hasPrefix(opening) else { return nil }
                start = raw.index(start, offsetBy: opening.count)
                let header = ExecutionSteering.continuationCorrectionHeader
                let suffix = header + segments[corrections.count]
                if raw[start..<end].hasSuffix(suffix) {
                    // A retained correction places its raw boundary by length;
                    // no second delimiter search when only the original changed.
                    let boundary = raw.index(end, offsetBy: -suffix.count)
                    let correction = raw.index(boundary, offsetBy: header.count)
                    corrections.append(String(raw[correction..<end]))
                    end = boundary
                } else {
                    // A changed correction hides its raw offset. Finding the
                    // delimiter is a structural split even inside projection.
                    onOperation?(.continuationSplit)
                    guard let boundary = raw.range(of: header, options: .backwards, range: start..<end) else { return nil }
                    corrections.append(String(raw[boundary.upperBound..<end]))
                    end = boundary.lowerBound
                }
            }
            return corrections + [String(raw[start..<end])]
        }
    }

    /// The segments of a continuation text, latest first: each correction,
    /// then the original (S6-L45's order, nested continuations flattened to a
    /// depth of 8); the text alone when it is no continuation.
    private static func readContinuation(_ request: String, onOperation: ((ReaderOperation) -> Void)? = nil) -> ContinuationReading {
        var segments: [String] = []
        var originalDepth = 0
        func flatten(_ text: String, depth: Int, original: Bool) {
            if depth < 8, let parts = ExecutionSteering.continuationParts(text) {
                onOperation?(.continuationSplit)
                flatten(parts.correction, depth: depth + 1, original: false)
                flatten(parts.original, depth: depth + 1, original: original)
            } else {
                if original { originalDepth = depth }
                segments.append(text)
            }
        }
        flatten(request, depth: 0, original: true)
        return ContinuationReading(segments: segments, originalDepth: originalDepth, onOperation: onOperation)
    }

    public static func continuationSegments(_ request: String) -> [String] {
        readContinuation(request).segments
    }
    /// The provider whose rows could run `model`: its execution profile's,
    /// else the native inventory that lists it, else its id prefix.
    static func modelProvider(_ model: String, _ input: Input) -> String? {
        if let profiled = input.profiles.first(where: { $0.model == model && ["codex", "claude"].contains($0.provider) }) {
            return profiled.provider
        }
        if input.codexModels.contains(where: { $0.slug == model }) { return "codex" }
        if (input.claudeModels + input.claudeAccounts.flatMap(\.models)).contains(where: { $0.model == model }) { return "claude" }
        return model.hasPrefix("gpt-") ? "codex" : model.hasPrefix("claude-") ? "claude" : nil
    }

    /// Lead decision S6-L42 (release 6b fix round 3; fix round 2 open issue
    /// 2): a route of an explicit route test that names an exact model id
    /// gets the exact reading S6-L27 gives the v1 surfaces. Before it the v1
    /// route parse read "claude-opus-4-8로 설명해줘" as the family word
    /// `opus`; S6-L26 then excluded the legacy model, so the route bound the
    /// family's current model (Opus 5.5) or held, never the named id. v2's
    /// exact-id resolution (`RoutingIntent.parseV2ExactIDs`, the host's known
    /// ids and aliases) is applied to that route's own text:
    /// - one exact model: the route binds it exactly (`exact`: catalog
    ///   `explicit_route_intents[i].exact_model`), with v2's effort for a
    ///   named exact model (its effort word, exact; none, or the native
    ///   ceiling words: that model's own native ceiling). Whether the route
    ///   can serve it is decided on the rows: a model outside the route's
    ///   provider, or one with no row on the route's surface, makes the route
    ///   unavailable with a sentence naming it
    ///   (`routeModelUnavailableMessage`, catalog `unavailable`) through the
    ///   route's unavailable path in Core, never another model;
    /// - text v2 would refuse as unresolved (an unregistered id, two ids, an
    ///   excluded or conditional id): that route is refused the same way
    ///   (`unresolved`, with v2's sentence for the route's text);
    /// - lead decision S6-L67 (fix round 3c): a route whose text holds a
    ///   routing word (`ModelCorrection.readRoute`) binds only when it has
    ///   exactly one target, v2 reads that target as a positive setting span
    ///   and the text has no negation or condition cue: one registered id
    ///   binds (`exact`), one provider name of the route's own provider binds
    ///   nothing (`none`); anything else is `unresolved`, with the sentence
    ///   that names the words and says how to say it, never a family word;
    /// - a family-word route with no cue and text with no routing word
    ///   (effort words, nothing) keep the route's own v1 words and S6-L26
    ///   (`none`); a family-word route with a cue, or with a family word
    ///   only the recall spellings find, is `unresolved` (S6-L74, S6-L76).
    /// Only for a route that runs (codex, claude, claude-chat, local) of a
    /// caller that gives the routes' texts (`explicitRouteInstructions`).
    public enum RouteExactReading: Equatable, Sendable {
        case none
        case exact(model: String, effort: String?)
        case unresolved
    }
    public static func routeExactReading(_ input: Input, route index: Int) -> RouteExactReading {
        guard let surfaces = input.explicitRouteSurfaces, let texts = input.explicitRouteInstructions,
              surfaces.count == texts.count, surfaces.indices.contains(index),
              ["codex", "claude", "claude-chat", "local"].contains(surfaces[index]) else { return .none }
        // Lead decision S6-L67 (fix round 3c): a route with a routing word binds one positive target in an
        // instruction with no cue, or is unavailable with the sentence (`routeUnresolvedMessage`).
        switch routeReading(input, route: index) {
        case .exact(let model, let effort): return .exact(model: model, effort: effort)
        case .provider: return .none
        case .unavailable: return .unresolved
        case .unchanged: break
        }
        let reading = RoutingIntent.parseV2ExactIDs(texts[index], knownModelIDs: knownModelIDs(input))
        guard reading.intent.valid, reading.intent.state == "resolved" else { return reading.namedExactID ? .unresolved : .none }
        guard let model = reading.intent.exactModel else { return .none }
        return .exact(model: model, effort: reading.intent.effort)
    }
    /// S6-L67: `ModelCorrection.readRoute` for one route of an explicit route test, in the catalog's language.
    static func routeReading(_ input: Input, route index: Int) -> ModelCorrection.RouteReading {
        guard let surfaces = input.explicitRouteSurfaces, let texts = input.explicitRouteInstructions,
              surfaces.count == texts.count, surfaces.indices.contains(index) else { return .unchanged }
        let surface = surfaces[index]
        let provider: String? = surface == "codex" ? "codex" : ["claude", "claude-chat"].contains(surface) ? "claude" : nil
        return ModelCorrection.readRoute(texts[index], knownModelIDs: knownModelIDs(input), routeProvider: provider,
                                         korean: routeReplyKorean(input))
    }
    /// S6-L42: the language of this catalog's own sentences (`Input.replyLanguage`).
    static func routeReplyKorean(_ input: Input) -> Bool {
        (input.replyLanguage ?? OS1ReplyLanguage.forRequest(input.request) ?? OS1Localization.interfaceLanguage) == "ko"
    }
    static func routeLabel(_ surface: String, korean: Bool) -> String {
        switch surface {
        case "codex": return "Codex"
        case "claude": return "Claude Code"
        case "claude-chat": return korean ? "Claude 채팅" : "Claude chat"
        case "local": return korean ? "로컬 모델" : "local model"
        default: return surface
        }
    }
    /// S6-L42: one line of at most `RoutingIntentConstraint.maximumUnavailableBytes`
    /// UTF-8 bytes (the contract's bound for a route sentence).
    static func routeSentence(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let blank: Unicode.Scalar = " "
            scalars.append(CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) ? blank : scalar)
        }
        let flat = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = RCCRuntimeContract.RoutingIntentConstraint.maximumUnavailableBytes
        guard flat.utf8.count > limit else { return flat }
        var cut = ""
        for character in flat {
            guard cut.utf8.count + String(character).utf8.count + 3 <= limit else { break }
            cut.append(character)
        }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    /// S6-L42: the owner-facing sentence for a route whose exact model no row
    /// of its surface serves, in the request's language: the model, the
    /// route, that the route did not run and that no other model ran in its
    /// place. A model of another provider can never run there; a model of
    /// the route's own provider is not offered now (`reasons`: the recorded
    /// exclusion reasons of that model's own profiles, when it has any).
    public static func routeModelUnavailableMessage(_ input: Input, surface: String, model: String,
                                                    reasons: [String] = []) -> String {
        let korean = routeReplyKorean(input), label = routeLabel(surface, korean: korean)
        let provider = modelProvider(model, input)
        let own = surface != "local" && provider != nil && providerSurfaces(provider!).contains(surface)
        let why = own && !reasons.isEmpty ? (korean ? " 사유: " : " Reason: ") + reasons.joined(separator: ", ") : ""
        if korean {
            return routeSentence(own
                ? "\(model)은(는) 지금 \(label) 경로에서 제공되지 않아 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아.\(why)"
                : "\(model)은(는) \(label) 경로에서 실행할 수 없는 모델이라 이 경로는 실행하지 않았어. 다른 모델로 바꿔 실행하지 않아.")
        }
        return routeSentence(own
            ? "\(model) is not offered on the \(label) route right now, so this route was not run. No other model was run in its place.\(why)"
            : "\(model) cannot run on the \(label) route, so this route was not run. No other model was run in its place.")
    }
    /// S6-L42: v2's own sentence for a route text it would refuse
    /// (`RoutingIntent.unresolvedMessage`), in this catalog's language.
    /// S6-L67 (fix round 3c): for a route with a routing word it is
    /// `ModelCorrection.readRoute`'s sentence, which names the words and says
    /// how to say it.
    public static func routeUnresolvedMessage(_ input: Input, route index: Int) -> String {
        let text = input.explicitRouteInstructions.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? ""
        if case .unavailable(let sentence) = routeReading(input, route: index) { return routeSentence(sentence) }
        // Release 8b: a route is read by the net-off reader (`routeReading`), so its sentence is too.
        return routeSentence(RoutingIntent.unresolvedMessage(text, knownModelIDs: knownModelIDs(input), korean: routeReplyKorean(input),
                                                             safetyNet: false))
    }

    /// S6-L27: the owner-facing sentence for an exact model outside the
    /// task's provider scope (`Failure.explicitConstraintUnavailable`), in the
    /// request's language: the model, that nothing ran, and how to run it.
    public static func explicitConstraintMessage(_ source: Input, model: String,
                                                 outputLanguage: String = OS1Localization.outputLanguage) -> String {
        let input = source.withHeldSpeedMemo
        let scope: String
        switch normalizedPreference(input.providerPreference) {
        case "codex": scope = "Codex"
        case "claude", "claude-chat": scope = "Claude"
        default: scope = "auto"
        }
        let sentence = OS1ReplyLanguage.pick(
            "\(model)은(는) 이 작업의 제공자(\(scope))에서 실행할 수 없는 모델이라 아무 모델도 실행하지 않았어. " +
                "그 모델로 실행하려면 그 제공자를 고르거나 Auto로 다시 보내 줘.",
            "\(model) cannot run on this task's provider (\(scope)), so no model was run. " +
                "To run that model, choose its provider or send the request again in Auto.",
            language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage))
        guard input.routingIntentPolicyVersion == nil, CorrectionReading.isHeld(model) else { return sentence }
        let request = input.routingWordsInput.request
        let thread = readContinuation(request)
        let effort: String?, exactEffort: String?
        var projectedBody: String?
        if thread.originalDepth != 0 {
            // Use the same segment walk that returned outOfScope. A template
            // can read an effort the raw legacy text parser misses, or clear
            // the original effort entirely. Never fall back to the original.
            var probe = input
            probe.heldExampleProbe = true
            var originalEditEffort: String?
            var correctionIndex: Int?
            let reading = v1Reading(probe, outputLanguage: outputLanguage, onBlankOriginal: nil, continuation: thread,
                                    onOutOfScopeOriginalEffort: { originalEditEffort = $0 },
                                    onOutOfScopeCorrection: { correctionIndex = $0 })
            // L54(c2): a correction-only spelling exposed by speed removal
            // was decided by the installed reader, not by the held-name rule.
            if reading.exact == .outOfScope(model), input.serviceTierReading != nil, let correctionIndex,
               let rawParts = thread.project(onto: input.request), rawParts.indices.contains(correctionIndex),
               rawParts[correctionIndex] != thread.segments[correctionIndex] {
                let scan = heldNameScan(rawParts[correctionIndex], known: knownModelIDs(input))
                if scan?.names.contains(where: { !$0.suffixForm && $0.model == model }) != true { return sentence }
                projectedBody = rawParts.reversed().joined(separator: "\n\n")
            }
            effort = reading.exact == .outOfScope(model) ? reading.intent.effort : nil
            // Deletion only, and only when the original is the segment that
            // decided the model. Never use this value as the amendment's carry.
            exactEffort = reading.exact == .outOfScope(model) ? originalEditEffort : nil
        } else {
            let pair = CorrectionReading.heldEfforts(raw: input.request, speedFree: request, input: input,
                                                     known: knownModelIDs(input), exactModel: model,
                                                     legacy: { RoutingIntent.parse(request).effort })
            exactEffort = pair.v2
            effort = pair.legacy ?? pair.v2
        }
        let clauses = CorrectionReading.heldClauses(model: model, effort: effort, tier: input.serviceTierReading,
                                                    input: input, korean: serviceTierKorean(input, outputLanguage: outputLanguage),
                                                    sourceExactEffort: exactEffort,
                                                    remaining: projectedBody ?? thread.freshBody(raw: input.request, speedFree: request),
                                                    amendment: thread.originalDepth != 0)
        return clauses.isEmpty ? sentence : sentence + " " + clauses
    }

    // MARK: Admission

    enum Admission: Equatable { case skip, excluded(String), intentFiltered, admitted }

    /// Checks that need no native probe. A provider with no admitted profile
    /// here is never probed. `reference` asks only whether the profile may be
    /// its pool's reference model: the owner's effort word and a quota
    /// cooldown do not change WHICH model is the top one, only whether it can
    /// run now.
    /// Release 8a E (PR2-10): `claudeCooldown` false leaves out one account's
    /// Claude cooldown, the last Claude check (every other one comes before
    /// it): for the profile loop while the pins do not verify (the pin
    /// exclusion decides first), and for what a request admits before any
    /// cooldown (`admitsOnlyClaude`, the host's pin resolution).
    static func staticAdmission(_ profile: Profile, _ input: Input, _ intent: RoutingIntent,
                                reference: Bool = false, v2: RCCRuntimeContract.RoutingIntentV2? = nil,
                                standIns: Set<String> = [], claudeCooldown: Bool = true, codexCooldown: Bool = true,
                                serviceTierGates: Bool = true) -> Admission {
        guard ["codex", "claude"].contains(profile.provider) else { return .skip }
        // Lead decision D-C (2026-11-17): a model pending route-core
        // deployment is offered in no catalog, Auto or named, exactly as if it
        // had no profile (`namedPending` records the ones the owner named).
        if ModelTiers.isPendingRouteCore(profile.model, in: input.pendingRouteCore) { return .skip }
        // Release 7a (DESIGN-7A §2.3 row 3): a tier profile is offered only where its tier is named, and a named
        // tier admits only its own profiles ("default" names the Standard rows: S7-L2).
        if profile.serviceTier != (input.serviceTierReading == "default" ? nil : input.serviceTierReading) { return .skip }
        // Lead decision on Q-C2 (2026-12-04): any named speed, Standard included, is a Codex request.
        if input.serviceTierReading != nil, profile.provider != "codex" { return .skip }
        // Release 7b: the plan and advertised-tier gates read the Codex probe's own results, so the probe set
        // (`providersToProbe`, before any probe) leaves them out; else Ultrafast never probed Codex and read no plan.
        if serviceTierGates, let tier = namedServiceTier(input), !serviceTierRuns(input, tier: tier, model: profile.model) { return .skip }
        guard providerSurfaces(profile.provider).contains(where: { admits(preference: input.providerPreference, surface: $0) }) else { return .skip }
        if profile.provider == "codex", !input.showCodex { return .excluded("codex_hidden") }
        if capacity(profile.provider, input.capacityPlan) == 0,
           !named(profile.provider, preference: input.providerPreference, explicitSurfaces: input.explicitRouteSurfaces) {
            return .excluded("capacity_zero")
        }
        // Unknown effort names have no ordered/executable meaning in the
        // current contract, even if a native inventory happens to echo them.
        // They never become a fabricated higher or lower reference.
        if input.routingIntentPolicyVersion != nil {
            guard let v2, v2.valid, v2.state == "resolved" else { return .skip }
            if !v2.allowedSurfaces.isEmpty && !providerSurfaces(profile.provider).contains(where: v2.allowedSurfaces.contains) {
                return .intentFiltered
            }
            if let model = v2.exactModel, model != profile.model { return .intentFiltered }
            if let family = v2.modelFamily, !RoutingIntent.model(profile.model, belongsTo: family) { return .intentFiltered }
            // Review fix 1 (D3): a family word never selects a model held
            // named-only for stage 3b while the family has a tiered model.
            // R9 (17): while it stands in for its pool reference, the family
            // word alone binds the successor.
            if let family = v2.modelFamily, ModelTiers.heldFromFamilyWord(profile.model, family: family),
               !standIns.contains(profile.model) { return .intentFiltered }
            // Stage 6 (S6-3): a family word alone never selects a legacy model,
            // tiered or not; its exact id or a version-qualified name does.
            if let family = v2.modelFamily, ModelTiers.legacyFromFamilyWord(profile.model, family: family) { return .intentFiltered }
            if !reference, let effort = v2.effort, effort != profile.effort { return .intentFiltered }
        }
        guard effortOrder.contains(profile.effort) else { return .excluded("model_unavailable") }
        let constraint = reference ? RoutingIntent(modelFamily: intent.modelFamily, exactModel: intent.exactModel) : intent
        if !constraint.admits(model: profile.model, effort: profile.effort) { return .intentFiltered }
        if let family = constraint.modelFamily, ModelTiers.heldFromFamilyWord(profile.model, family: family),
           !standIns.contains(profile.model) { return .intentFiltered }
        if let family = constraint.modelFamily, ModelTiers.legacyFromFamilyWord(profile.model, family: family) { return .intentFiltered }
        if normalizedPreference(input.providerPreference) == "claude-chat", !(input.chatLaneEligible && !input.hasMaterialRefs) {
            return .excluded("chat_gate_refused")
        }
        // The provider already rejected this family (or the account) for
        // quota; offering it again only repeats the rejection.
        if claudeCooldown, !reference, profile.provider == "claude", input.claudeAccountQuotaBackoff ||
            input.claudeQuotaBackoffFamilies.contains(BackendRecovery.claudeModelFamily(profile.model)) {
            return .excluded("quota_backoff")
        }
        if codexCooldown, !reference, profile.provider == "codex", input.codexQuotaBackoffModels.contains(profile.model) {
            return .excluded("quota_backoff")
        }
        return .admitted
    }

    /// The builder's Codex inventory from the host's general catalog, which
    /// removes a quota-exhausted slug for every other caller. Removing it here
    /// would hide that the pool's frontier reference exists but cannot run
    /// (its reference_unavailable explanation), so it is kept and marked
    /// exhausted instead; every profile on it is quota_zero.
    public static func codexInventory(available: [CodexModel], quotaExcluded: [CodexModel])
        -> (models: [CodexModel], quotaExhausted: Set<String>) {
        let present = Set(available.map(\.slug))
        let kept = quotaExcluded.filter { !present.contains($0.slug) }
        return (available + kept, Set(kept.map(\.slug)))
    }

    /// Stage 6 (S6-4, STAGE6-PLAN 2026-11-22): whether `model` names the
    /// routing-law reference of `provider`'s pool (`references`, by default
    /// `RoutingLaw.references`): its id, the id with a native `[...]` suffix,
    /// or the Claude family alias pinned to it (`ModelTiers.claudeAliasPins`;
    /// a row resolving elsewhere is known only by its own id), and tiered
    /// frontier. The pool reference is that model's row or R9's stand-in,
    /// never "the first frontier model in native order": the builder's
    /// reference check, its row order and K11 all read this.
    public static func namesPolicyReference(provider: String, model: String,
                                            references: [String: String] = RoutingLaw.references) -> Bool {
        guard let reference = references[provider], ModelTiers.tier(of: model) == .frontier else { return false }
        let base = ModelTiers.suffixBase(model) ?? model
        return base == reference || (provider == "claude" && ModelTiers.claudeAliasPins[base] == reference)
    }

    // MARK: Admission facts (build 407)

    /// Consume the host's resolved execution envelope, not a second lexical
    /// classifier with a different default. Explicit host/text restrictions
    /// and a narrower bound contract still win. With no host envelope, retain
    /// the conservative legacy fallback. This changes scope consistency, not
    /// task-quality coverage, model capability or publication authorization.
    /// Fix design T6-2: whether the build can offer a Claude chat row for the request (read-only or an explicit route
    /// test, the host's chat-lane fact, no material attached); CorrectionReading's sentences name the full lane when not.
    static func chatRowsAllowed(_ input: Input) -> Bool {
        chatRowsAllowed(input, readOnly: catalogReadOnly(input))
    }

    private static func chatRowsAllowed(_ input: Input, readOnly: Bool) -> Bool {
        (readOnly || input.explicitRouteSurfaces != nil) && input.chatLaneEligible && !input.hasMaterialRefs
    }

    private static func catalogReadOnly(_ input: Input) -> Bool {
        if input.requireReadOnly { return true }
        let lexical = ScopeResolution.resolve(input.request)
        if let bound = input.taskContract, bound.bindingsChecked,
           bound.objectiveSHA256 == input.requestSHA256,
           bound.validUntilMS > Int64(input.now.timeIntervalSince1970 * 1000),
           [bound.contractSHA256, bound.contextSHA256, bound.startTreeSHA256,
            bound.referencePolicySHA256].allSatisfy(RCCRuntimeContract.isHash),
           bound.sourceSHA256.map(RCCRuntimeContract.isHash) ?? true {
            if bound.scope == .readOnly { return true }
            // Preserve the pre-existing exact, rechecked owner grant that
            // resolves a bounded-preservation parser ambiguity. An ordinary
            // broad owner hint does not bypass the restriction below.
            if bound.scope == .workspaceWrite, input.ownerScope == .workspaceWrite,
               !input.chatLaneEligible, input.explicitRouteSurfaces == nil { return false }
        }
        if lexical.prohibitions.contains("do not modify files") { return true }
        if let ownerScope = input.ownerScope { return ownerScope != .workspaceWrite }
        return lexical.scope == .readOnly
    }

    /// The deterministic request class (R0/R2), from host predicates only:
    /// an explicit route test first; then the R2 scope (read-only when the
    /// catalog offers no writer row (the host requires read-only, or the
    /// request's own resolved scope is read-only), the owner request runs
    /// read-only, or the chat lane takes it); read-only work splits into a
    /// self-contained text operation, a chat-lane question, work over
    /// attached material, or a lookup. A writer class therefore always has
    /// writer rows to bind. Build 408 narrows `chat_explanatory` to
    /// explanatory interrogatives.
    public static func requestClass(explicitRoute: Bool, catalogReadOnly: Bool, ownerScope: RCCRuntimeContract.Scope,
                                    chatLaneEligible: Bool, textOperation: Bool, hasMaterial: Bool)
        -> RCCRuntimeContract.RequestClass {
        if explicitRoute { return .explicitRoute }
        guard catalogReadOnly || ownerScope == .readOnly || chatLaneEligible else { return .writer }
        if chatLaneEligible { return textOperation ? .textOperation : .chatExplanatory }
        return hasMaterial ? .readonlyMaterial : .readonlyLookup
    }

    /// The admission facts for `input`, or nil when the host gave no owner
    /// scope. A contract or certificate is carried only as found; the table's
    /// entries for other classes never reach the catalog. K11: this class's
    /// table certificate is carried only when `RCCClassMeasurement.verified`
    /// admits it against the pool's current reference (`references`, computed
    /// once in `build`): by its D4 measurement artifact, or, for the build-440
    /// `chat_explanatory` certificate only, by the compiled owner decision
    /// (`RCCClassOwnerDecision`); a caller passing none never gets a certificate.
    /// Release 9a: `catalogIntentV2` is the v2 reading the catalog states (`build` passes it, the D-C relaxation
    /// included); omitted, this input's own reading (`intentV2`).
    public static func admissionFacts(_ input: Input,
                                      references: [String: RCCClassMeasurement.Reference] = [:],
                                      catalogIntentV2: RCCRuntimeContract.RoutingIntentV2?? = nil) -> AdmissionFacts? {
        guard input.ownerScope != nil else { return nil }
        // Emit the same final envelope used to construct candidate rows. A
        // stale broad hint narrowed by a hard fence must not survive as a
        // contradictory owner_scope beside a readonly request class.
        let readOnly = catalogReadOnly(input)
        let ownerScope: RCCRuntimeContract.Scope = readOnly ? .readOnly : .workspaceWrite
        let requestClass = requestClass(explicitRoute: input.explicitRouteSurfaces != nil,
            catalogReadOnly: readOnly,
            ownerScope: ownerScope, chatLaneEligible: readOnly && input.chatLaneEligible,
            textOperation: ClaudeChatLane.selfContainedTextOperation(input.request), hasMaterial: input.hasMaterialRefs)
        var certificate: RCCRuntimeContract.ClassCertificate? = nil
        var rejection: RCCClassMeasurement.Rejection? = nil
        if let signed = input.classTable.certificate(for: requestClass) {
            // The owner decision's own scope inside its class (build 440 lead
            // narrowing): a request that is not a state-only check-in drops
            // the certificate and binds the reference.
            // Build 446 (DESIGN-5 §A.5): nor one the local reading said is
            // about something else (`soft_cleared_status`).
            if signed.measurementSHA256 == RCCClassOwnerDecision.pinnedSHA256,
               !RCCClassOwnerDecision.admits(request: input.request) || input.requestProfile?.cleared("status") == true {
                rejection = .scopeMismatch
            } else {
                switch RCCClassMeasurement.verified(signed, requestClass: requestClass,
                    artifact: input.classMeasurements[signed.measurementSHA256], now: input.now,
                    executorContractSHA256: input.executorContractSHA256, harnessProfile: input.harnessProfile,
                    reference: references[signed.provider]) {
                case .success(let verified): certificate = verified
                case .failure(let reason): rejection = reason
                }
            }
        }
        return AdmissionFacts(ownerScope: ownerScope, chatLaneEligible: readOnly && input.chatLaneEligible, requestClass: requestClass,
                         taskContract: input.taskContract, classCertificate: certificate,
                         classProviderPin: input.classTable.providerPin(for: requestClass), classCertificateRejection: rejection,
                         requestProfile: input.requestProfile,
                         capabilityRoutes: input.routingLaw == nil ? capabilityRoutes(input) : nil,
                         routingLaw: input.explicitRouteSurfaces == nil ? input.routingLaw.map { law in
                             // Build 447 (review): the owner's reference words, in
                             // every form build 446's capability guard read them.
                             var law = law
                             law.referenceRequest = RequestProfile.ownerAsksForReference(input.request,
                                                                                        profile: input.requestProfile)
                             // Release 9a: the owner scope (routing policy law_9a) only beside a v2 reading Core runs
                             // the law inside; every other catalog (no words, a tile, a correction, a quality target,
                             // the ceiling, a model with an effort) keeps release 8c's bytes.
                             // Review round 1: F2, no scope when the catalog dropped a model the request's own
                             // reading names (the D-C relaxation); F3, none under a tile (Core's lawOwnerScope).
                             let own = intentV2(input), stated = catalogIntentV2 ?? own
                             let droppedModel = (own?.modelFamily != nil || own?.exactModel != nil) &&
                                 (stated?.modelFamily != own?.modelFamily || stated?.exactModel != own?.exactModel)
                             // Release 8f (A-1): under law_9a an amendment's legacy reading states "law_v1" (Core's
                             // lawOwnerScope reads the catalog's v1 routing_intent); every other catalog is as before.
                             let amendment = law.ownerScope == "law" && own == nil && stated == nil && amendmentLawScope(input)
                             if !lawOwnerScopeHolds(stated, providerPreference: input.providerPreference) || droppedModel {
                                 law.ownerScope = nil
                             }
                             if amendment { law.ownerScope = "law_v1" }
                             // Lead correction 2: the pools' rate-limit state for
                             // Core's derived exchange.
                             let labels = Dictionary(BackendAccounts.load().accounts
                                 .filter { input.accountIDs[$0.provider] == $0.id }.map { ($0.provider, $0.label) }, uniquingKeysWith: { a, _ in a })
                             law.pools = RoutingLaw.poolStates(codex: input.codexQuota, claude: input.claudeQuota,
                                                               accountIDs: input.accountIDs,
                                                               models: ["codex": input.codexModels.map(\.slug), "claude": input.claudeModels.map(\.model)],
                                                               accountLabels: labels, now: input.now)
                             // Stage 5: one state per Claude pool instance.
                             if input.claudeAccounts.count >= 2 {
                                 law.pools = RoutingLaw.poolStates(
                                     [RoutingLaw.PoolObservation(pool: "openai_codex", accountID: input.accountIDs["codex"], snapshot: input.codexQuota,
                                                                 models: input.codexModels.map(\.slug), label: labels["codex"])] +
                                     input.claudeAccounts.map { RoutingLaw.PoolObservation(pool: "anthropic_shared@" + $0.id, accountID: $0.id,
                                         snapshot: $0.quota, models: $0.models.map(\.model), label: $0.label) }, now: input.now)
                             }
                             return law
                         } : nil)
    }

    /// Build 442 (owner order 2026-10-27, DESIGN-3): the capability-qualified
    /// rows the catalog carries, only for an Auto request (no explicit route
    /// test) with a combined profile that does not ask for the strongest model
    /// or more thinking (those words keep the reference; review of 442: in any
    /// of their common word orders and inflections, `asksForReference`).
    /// DESIGN-4: `CapabilityChoice` picks the misread-robust rows (broad, a
    /// corroborated narrow list, or the writing list for a deliverable) and an
    /// unknown domain's explanation takes the broad rows. Core decides whether
    /// the node is standard or deep capability work.
    public static func capabilityRoutes(_ input: Input) -> RCCRuntimeContract.CapabilityRoutes? {
        guard input.explicitRouteSurfaces == nil, let table = input.capabilityTable, let profile = input.requestProfile,
              profile.classifier != nil, !profile.signals.contains("quality_request"),
              // Build 446: unless the local reading cleared them as the owner's
              // own thinking or a thing's 최고 성능 (`soft_cleared_quality`;
              // the 442 phrasings stay floors, `asksForReferenceFloor`).
              !RequestProfile.ownerAsksForReference(input.request, profile: input.requestProfile) else { return nil }
        let basis = RCCRuntimeContract.CapabilityRoutes.PriceBasis(table: table.priceTableSHA256, active: input.priceTableSHA256,
                                                                   compiled: ModelPriceTable.compiledSHA256)
        return CapabilityChoice.routes(profile: profile, request: input.request, table: table, priceBasis: basis)
    }

    /// Providers worth a native probe under the current preference, capacity,
    /// visibility, intent and chat gate.
    /// Release 8a E (PR2-10): `claudeCooldown` false: the providers whose pins
    /// the build must know, whatever one account's Claude cooldown. The
    /// default is the probe set: a cooled account is still never probed.
    public static func providersToProbe(_ input: Input, claudeCooldown: Bool = true) -> Set<String> {
        providersToProbeUngated(namedOnlyGated(input.forNamedOnlyGate), claudeCooldown: claudeCooldown)
    }
    /// The probe set on an input the named-only gate has already applied (`providersToProbe` only).
    private static func providersToProbeUngated(_ input: Input, claudeCooldown: Bool) -> Set<String> {
        let intent = intent(input), v2 = intentV2(input)
        var probe = Set(input.profiles.filter {
            staticAdmission($0, input, intent, v2: v2, claudeCooldown: claudeCooldown, serviceTierGates: false) == .admitted }.map(\.provider))
        // D-C: a constraint naming a model pending route core may fall back
        // to the Auto catalog (`build`), whose providers must be probed too.
        if !namedPending(input, intent, v2).isEmpty {
            let (relaxed, relaxedV2) = withoutModel(intent, v2)
            probe.formUnion(input.profiles.filter {
                staticAdmission($0, input, relaxed, v2: relaxedV2, claudeCooldown: claudeCooldown, serviceTierGates: false) == .admitted }.map(\.provider))
        }
        return probe
    }

    /// Review fix 1 (D2): the owner-facing sentence when the request's v2
    /// reading is unresolved (`Failure.intentUnresolved`): the request's
    /// language, the unregistered id and the family's registered ids, never
    /// another version and never the error's default text.
    public static func unresolvedIntentMessage(_ input: Input, outputLanguage: String = OS1Localization.outputLanguage) -> String {
        // Release 8a A, review A-2: the sentence's language is the one request-language rule's (`forRequest` on the
        // request), as its receipt note's is, never a second rule on the text's letters.
        let korean = OS1ReplyLanguage.pick("ko", "en", language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage)) == "ko"
        // S6-L27: on the legacy reading, the text that decided (a correction's latest segment, else the original).
        // Release 8a (FIXES-8A-R.md D4): a correction's own sentence takes the response language given here.
        switch v1ExactReading(input, outputLanguage: outputLanguage) {
        // Release 8b: the sentence of the reader that decided: v1's exact-id reading keeps the net off; the v2 path
        // (`intentV2`, only when this input is v2-stamped) has it on.
        case .unresolved(let text): return RoutingIntent.unresolvedMessage(text, knownModelIDs: knownModelIDs(input), korean: korean,
                                                                           safetyNet: false)
        // S6-L66, S6-L68: a correction segment's own sentence.
        case .refused(let sentence): return sentence
        case .none, .exact, .outOfScope:
            return RoutingIntent.unresolvedMessage(input.intentText ?? input.request, knownModelIDs: knownModelIDs(input), korean: korean,
                                                   safetyNet: intentV2(input) != nil)
        }
    }

    /// Lead decision D-C (2026-11-17): the profiles of a model pending
    /// route-core deployment (`ModelTiers.pendingRouteCore`) that the owner's
    /// model constraint names (a family word, or the v2 exact model or family),
    /// per provider. None of them is ever offered (`staticAdmission`).
    static func namedPending(_ input: Input, _ intent: RoutingIntent,
                             _ v2: RCCRuntimeContract.RoutingIntentV2?) -> [String: Int] {
        var named: [String: Int] = [:]
        for profile in input.profiles where ["codex", "claude"].contains(profile.provider) &&
            ModelTiers.isPendingRouteCore(profile.model, in: input.pendingRouteCore) {
            if intent.modelFamily.map({ RoutingIntent.model(profile.model, belongsTo: $0) }) == true ||
                intent.exactModel == profile.model || v2?.exactModel == profile.model ||
                v2?.modelFamily.map({ RoutingIntent.model(profile.model, belongsTo: $0) }) == true {
                named[profile.provider, default: 0] += 1
            }
        }
        return named
    }

    /// The owner's constraint without its model part (the family word or the
    /// exact model); an effort word, a surface and a ceiling request stay.
    static func withoutModel(_ intent: RoutingIntent, _ v2: RCCRuntimeContract.RoutingIntentV2?)
        -> (RoutingIntent, RCCRuntimeContract.RoutingIntentV2?) {
        var relaxed = v2
        relaxed?.exactModel = nil
        relaxed?.modelFamily = nil
        return (RoutingIntent(effort: intent.effort, modelFamily: nil), relaxed)
    }

    // MARK: Named-only gate (release 8r)

    // Lead decision 8R-L13 (route neutrality by construction): a named-only model (`Input.namedOnlyGate`, in production
    // `ModelTiers.namedOnlyGate`) has rows, probes and law facts only for a request whose own words engage it. Every
    // other request is built, probed and given its zero-model facts on the input release 8j's host gave for a listed
    // model without a profile, so the model's offered rows can never change that request's decisions (pool prices and
    // validity, speed checks, hold reasons, probe sets). The gate is the first step of the three entry points the host
    // calls with an input (`build`, `providersToProbe`, `pinsRefusalZeroModel`), and engagement is decided on the full
    // input, never on the gated one. The readers of the owner's words (`intentV2`, `v1Reading`, `lawReadingText`, the
    // host's sentences) keep the full input: they decide what is named, never which rows exist.
    // Release 8t (R6): engagement also asks those readers, on the full input (`readerBindsNamedOnly`), so a reader that
    // binds the model always gets its rows; a cheap prefilter (`mayNameNamedOnly`) comes first.

    /// Whether `text` names `model` in a spelling a reader could bind: its id (a "[...]" suffix after it still counts; a
    /// longer id such as "<id>-preview" does not), or a version-qualified family name in either order, Latin or Korean,
    /// rewritten to the id by the readers' own rewrite (`RoutingIntent.versionQualifiedModelIDs`). Never narrower than
    /// the readers: the id ends where their id token ends (`RoutingIntent.modelIDToken`'s trailing boundary) and may
    /// start anywhere, as their route patterns allow ("codex-<id>로"); and the rewrite is tried on the raw text and on
    /// the v2 reader's body (`RoutingIntent.netBody`: quotes and fences removed, which can bring a version and its
    /// family word together). Wider is safe: an engaged request keeps the full input.
    static func textNames(_ model: String, _ text: String, known: Set<String>, normalBody: String? = nil,
                          maskedBody: (() -> String)? = nil) -> Bool {
        let pattern = NSRegularExpression.escapedPattern(for: model.lowercased()) + heldNameEnd
        func names(_ body: String) -> Bool {
            RoutingIntent.versionQualifiedModelIDs(body, knownModelIDs: known)
                .range(of: pattern, options: .regularExpression) != nil
        }
        // Only the held scanner supplies both views. If a visible name
        // already witnesses this OR, don't rewrite all the aliases in the
        // pasted fence. A masked miss still checks the whole raw body.
        if let normalBody, let maskedBody, normalBody.contains("```") {
            return names(maskedBody()) || names(normalBody)
        }
        return names(normalBody ?? text.precomposedStringWithCanonicalMapping.lowercased()) ||
            names(maskedBody?() ?? RoutingIntent.netBody(text, knownModelIDs: known))
    }
    struct HeldName {
        let range: NSRange
        let model: String
        let suffixForm: Bool
    }

    struct HeldScan {
        let body: String
        let names: [HeldName]
    }

    static let heldModels = ModelTiers.heldFromFamilyWords.filter { ModelTiers.tier(of: $0) == nil }.sorted()

    private static let heldPrefilterWords = heldModels.map { model -> (model: String, version: String, family: [String]) in
        let family = RoutingIntent.rFamilyLiterals.filter { RoutingIntent.model(model, belongsTo: $0.family) }.flatMap(\.literals)
        let version = model.split(separator: "-").filter { $0.first?.isNumber == true }.joined(separator: ".")
        return (model, version, family)
    }

    private static func heldSpace(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar.value == 0x85
    }

    private static func asciiLetter(_ scalar: Unicode.Scalar) -> Bool { (97...122).contains(scalar.value) }
    private static func asciiDigit(_ scalar: Unicode.Scalar) -> Bool { (48...57).contains(scalar.value) }
    private static func hangulSyllable(_ scalar: Unicode.Scalar) -> Bool { (0xAC00...0xD7A3).contains(scalar.value) }

    // Same masking surface as netBody, but no regex. This is used only after
    // literal adjacency has failed and both words and a quote are present.
    private static func heldMaskQuotes(_ body: String, known: Set<String>) -> String {
        var units = Array(body.unicodeScalars)
        if units.count > 2 {
            for i in 1..<(units.count - 1) where units[i] == "’" &&
                (asciiLetter(units[i - 1]) || asciiDigit(units[i - 1])) && asciiLetter(units[i + 1]) {
                units[i] = "'"
            }
        }
        func string(_ values: ArraySlice<Unicode.Scalar>) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: values)
            return String(view)
        }
        let ids = Set(known.map { $0.lowercased() })
        func rewrite(_ open: String, _ close: String, fence: Bool = false, apostrophe: Bool = false) {
            let start = Array(open.unicodeScalars)
            let end = Array(close.unicodeScalars)
            var out: [Unicode.Scalar] = [], i = 0
            while i < units.count {
                let content = i + start.count
                guard units[i...].starts(with: start),
                      !apostrophe || i == 0 || (!asciiLetter(units[i - 1]) &&
                        !(asciiDigit(units[i - 1]) && content < units.count && asciiLetter(units[content]))) else {
                    out.append(units[i]); i += 1; continue
                }
                var j = content
                while j < units.count && (fence || units[j] != "\n") && !units[j...].starts(with: end) { j += 1 }
                let after = j + end.count
                guard j < units.count, units[j...].starts(with: end) else {
                    // Nothing else can close before this line end (EOF for fences).
                    out.append(contentsOf: units[i..<j]); i = j; continue
                }
                if apostrophe && after < units.count && asciiLetter(units[after]) {
                    out.append(units[i]); i += 1; continue
                }
                if !fence && ids.contains(string(units[content..<j])) {
                    let tail = units[after...].drop(while: heldSpace)
                    let before = units[..<i].reversed().drop(while: heldSpace)
                    func endsWord<S: Sequence>(_ reversed: [Unicode.Scalar], in prefix: S) -> Bool where S.Element == Unicode.Scalar {
                        guard prefix.starts(with: reversed) else { return false }
                        var tail = prefix.dropFirst(reversed.count).makeIterator()
                        guard let last = tail.next() else { return true }
                        return !CharacterSet.alphanumerics.contains(last) && last != "_" &&
                            !CharacterSet.nonBaseCharacters.contains(last)
                    }
                    let p = before
                    let modelBefore = p.first == ":" && endsWord(Array("ledom".unicodeScalars), in: p.dropFirst().drop(while: heldSpace))
                    if tail.starts(with: "으로".unicodeScalars) || tail.starts(with: "로".unicodeScalars) ||
                        tail.starts(with: "한테".unicodeScalars) || tail.starts(with: "에게".unicodeScalars) ||
                        p.starts(with: "델모".unicodeScalars) || endsWord(Array("esu".unicodeScalars), in: p) || modelBefore {
                        out.append(contentsOf: units[content..<j]); i = after; continue
                    }
                }
                out.append(" "); i = after
            }
            units = out
        }
        rewrite("```", "```", fence: true)
        rewrite("`", "`")
        rewrite("\"", "\"")
        rewrite("“", "”")
        rewrite("‘", "’")
        rewrite("'", "'", apostrophe: true)
        return string(units[...])
    }

    private static func possibleHeldModels(_ body: String, known: Set<String>, masked: inout String?) -> [String] {
        let units = body.unicodeScalars
        func asciiWord(_ scalar: Unicode.Scalar) -> Bool { asciiLetter(scalar) || asciiDigit(scalar) }
        func literal(_ model: String) -> Bool {
            var from = body.startIndex
            while let hit = body.range(of: model, options: .literal, range: from..<body.endIndex) {
                let tail = units[hit.upperBound...]
                if tail.first.map(asciiWord) != true { return true } // includes suffix-form mentions
                from = hit.upperBound
            }
            return false
        }
        // Search a materialized scalar buffer. A new Foundation search on
        // each succeeding Swift String range can repeatedly bridge the same
        // pasted body. Each occurrence here has bounded literal comparisons;
        // a gap is walked only from the neighbouring version boundary.
        var rawUnits: [Unicode.Scalar]?, maskedUnits: [Unicode.Scalar]?
        func adjacent(_ scalars: [Unicode.Scalar], _ version: String, _ word: String) -> Bool {
            let digits = Array(version.unicodeScalars)
            guard !digits.isEmpty, digits.count <= scalars.count else { return false }
            func gap(_ scalar: Unicode.Scalar) -> Bool { scalar == "-" || heldSpace(scalar) }
            let family = word.unicodeScalars
            let latin = family.first.map(asciiLetter) == true
            let last = scalars.count - digits.count
            var from = 0
            while from <= last {
                guard scalars[from...].starts(with: digits) else { from += 1; continue }
                let start = from
                from += digits.count  // same nonoverlapping hits as the literal search
                if start > 0, asciiDigit(scalars[start - 1]) || scalars[start - 1] == "." { continue }
                let before = scalars[..<start].reversed().drop(while: gap)
                let after = scalars[from...].drop(while: gap)
                if after.starts(with: family) &&
                    after.dropFirst(family.count).first.map({ latin ? asciiLetter($0) : word == "솔" && hangulSyllable($0) }) != true { return true }
                if before.starts(with: family.reversed()) &&
                    before.dropFirst(family.count).first.map({ latin ? asciiWord($0) : hangulSyllable($0) }) != true {
                    let tail = scalars[from...]
                    if tail.first.map(asciiDigit) != true &&
                        !((tail.first == "." || tail.first == "-") && tail.dropFirst().first.map(asciiDigit) == true) { return true }
                }
            }
            return false
        }
        return heldPrefilterWords.compactMap { entry in
            if literal(entry.model) { return entry.model }
            guard !entry.version.isEmpty, body.range(of: entry.version, options: .literal) != nil else { return nil }
            let words = entry.family.filter { body.range(of: $0, options: .literal) != nil }
            guard !words.isEmpty else { return nil }
            let unmasked = rawUnits ?? Array(units)
            rawUnits = unmasked
            if words.contains(where: { adjacent(unmasked, entry.version, $0) }) { return entry.model }
            guard body.contains(where: { #"`"“‘'"#.contains($0) }) else { return nil }
            if masked == nil { masked = heldMaskQuotes(body, known: known) }
            guard let masked else { return nil }
            let visible = maskedUnits ?? Array(masked.unicodeScalars)
            maskedUnits = visible
            return words.contains { adjacent(visible, entry.version, $0) } ? entry.model : nil
        }
    }

    static func mayContainHeldSpelling(_ text: String, known: Set<String>) -> Bool {
        var masked: String?
        return !possibleHeldModels(text.precomposedStringWithCanonicalMapping.lowercased(), known: known, masked: &masked).isEmpty
    }

    private static let heldSuffixTail = RIPattern(#"[a-z0-9.\-]*"#)
    private static let heldNameEnd = #"(?![a-z0-9]|[.\-][a-z0-9])"#
    private static let heldNameEndAtStart = RIPattern("^" + heldNameEnd)

    /// R1: ranges refer to the NFC, lowercased source, not to a rewritten model name.
    static func heldNameScan(_ text: String, known: Set<String>, onOperation: ((ReaderOperation) -> Void)? = nil) -> HeldScan? {
        let body = text.precomposedStringWithCanonicalMapping.lowercased()
        var masked: String?
        let possible = possibleHeldModels(body, known: known, masked: &masked)
        guard !possible.isEmpty else { return nil }
        onOperation?(.heldRegexScan)
        let ns = body as NSString
        func maskedBody() -> String {
            if let masked { return masked }
            let value = heldMaskQuotes(body, known: known)
            masked = value
            return value
        }
        var names: [HeldName] = []
        let knownTokens = Set(known.map { $0.lowercased() })
        let maxTokenLength = knownTokens.lazy.map { $0.utf16.count }.max() ?? 0
        for model in possible {
            guard mayNameNamedOnly(model, [text]) else { continue }
            let escaped = NSRegularExpression.escapedPattern(for: model)
            if textNames(model, text, known: known, normalBody: body, maskedBody: maskedBody) {
                var spans = RIPattern(escaped + heldNameEnd).matches(body).map(\.range)
                for (family, forms) in RoutingIntent.rVersionForms where RoutingIntent.model(model, belongsTo: family) {
                    let openAI = model.hasPrefix("gpt-")
                    var resolvedVersions: [String: String] = [:]
                    for (form, pattern) in forms {
                        for match in pattern.matches(body) {
                            let word = match.range(at: 1)
                            if word.location != NSNotFound, (ns.substring(with: word) == "gpt") != openAI { continue }
                            let number = ns.substring(with: match.range(at: 2))
                            if form == 0, word.location == NSNotFound, !number.contains(".") { continue }
                            let resolved = resolvedVersions[number] ??
                                RoutingIntent.versionedModelID(family: family, version: number, knownModelIDs: known)
                            resolvedVersions[number] = resolved
                            guard resolved == model else { continue }
                            // textNames witnesses the spelling somewhere, not at this occurrence.
                            // The rewrite changes the prefix, not the two units that can extend it.
                            let end = NSMaxRange(match.range)
                            let tail = NSRange(location: end, length: min(2, ns.length - end))
                            guard heldNameEndAtStart.test(ns.substring(with: tail)) else { continue }
                            spans.append(match.range)
                        }
                    }
                }
                if spans.isEmpty { spans.append(NSRange(location: NSNotFound, length: 0)) }
                names += spans.map { HeldName(range: $0, model: model, suffixForm: false) }
            }
            // No leading boundary: an embedded file/token suffix is blanked too.
            for match in RIPattern(escaped + #"(?=[.\-][a-z0-9])"#).matches(body) {
                let range = match.range
                let end = NSMaxRange(range)
                // One code unit beyond the longest known ID suffices to
                // rule out an arbitrarily long filename suffix.
                let limit = max(0, maxTokenLength + 1 - range.length)
                let rest = NSRange(location: end, length: min(ns.length - end, limit))
                let tail = heldSuffixTail.regex.firstMatch(in: body, options: .anchored, range: rest)?.range.length ?? 0
                let token = ns.substring(with: NSRange(location: range.location, length: range.length + tail))
                guard !knownTokens.contains(token) else { continue }
                names.append(HeldName(range: range, model: model, suffixForm: true))
            }
        }
        guard !names.isEmpty else { return nil }
        guard names.contains(where: \.suffixForm) else { return HeldScan(body: body, names: names) }
        var covered = Array(repeating: false, count: ns.length)
        for name in names where !name.suffixForm && name.range.location != NSNotFound {
            for index in name.range.location..<NSMaxRange(name.range) { covered[index] = true }
        }
        return HeldScan(body: body, names: names.filter { name in
            !name.suffixForm || !covered[name.range.location..<NSMaxRange(name.range)].contains(true)
        })
    }

    /// Whether the request engages `model`: a structured route reading names it as its exact model, or some text the
    /// builder reads (the request, the text without its speed words, every explicit route's own text) passes the
    /// prefilter (`mayNameNamedOnly`) and either names it (`textNames`) or one of the builder's own readers binds it on
    /// this input (`readerBindsNamedOnly`). Decided on the full input. No differential reading: a request that names the
    /// model keeps the full input.
    /// Release 8t (R6, engagement by construction; retires accepted item (f) of release 8r): the reader test calls the
    /// functions the ungated build calls, on the input that build reads, so a request one of them binds to the model is
    /// always built with the model's rows (a correction that quotes part of the name, such as `use "gpt-6.3" astra`, binds
    /// it in the correction reader, never in `textNames`). Both tests imply the prefilter, so a request whose texts hold
    /// no word of the model's family is decided without any reading.
    public static func engagesNamedOnly(_ model: String, _ input: Input) -> Bool {
        if (input.explicitRouteIntents ?? []).contains(where: { route in
            route.exactModel.map { (ModelTiers.suffixBase($0) ?? $0).lowercased() == model.lowercased() } == true
        }) { return true }
        let texts = [input.request] + (input.intentText.map { [$0] } ?? []) + (input.explicitRouteInstructions ?? [])
        guard mayNameNamedOnly(model, texts) else { return false }
        let known = knownModelIDs(input)
        return texts.contains(where: { textNames(model, $0, known: known) }) || readerBindsNamedOnly(model, input)
    }
    /// Release 8t (R6): the prefilter. Whether one of `texts` could name `model` at all: after the readers' own NFC and
    /// lowercase, its letters and digits (every other scalar dropped) hold a word of the model's family
    /// (`RoutingIntent.rFamilyLiterals`: "astra" or "아스트라" for gpt-6.3-astra), or, for a model of no family, the
    /// model's own letters and digits. A necessary condition of `textNames` and of every reader binding: a reader finds
    /// an id in a body made from the text by deleting characters (quote marks, a quoted pin's inner spaces, a leading
    /// marker), by putting a space where a quote or fence stood, or by the version rewrite, which writes the family word
    /// only where it already stands; none of these puts a letter or digit between two letters of one word. Plain
    /// containment in the text is not enough (`use "gpt-6.3-as"tra` binds the id in the correction reader). A reader
    /// change that builds an id from other words must change this test too. No regular expression, no reading.
    static func mayNameNamedOnly(_ model: String, _ texts: [String]) -> Bool {
        func letters(_ text: String) -> String {
            var scalars = String.UnicodeScalarView()
            for scalar in text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
                where CharacterSet.alphanumerics.contains(scalar) { scalars.append(scalar) }
            return String(scalars)
        }
        let id = model.lowercased()
        let family = RoutingIntent.rFamilyLiterals.filter { RoutingIntent.model(id, belongsTo: $0.family) }.flatMap(\.literals)
        let words = family.isEmpty ? [letters(id)] : family
        return texts.contains { text in
            let kept = letters(text)
            return words.contains { kept.range(of: $0, options: .literal) != nil }
        }
    }
    /// Release 8t (R6): whether one of the builder's own readers binds `model` on this input: the v2 reading's exact
    /// model (`intentV2`); the legacy reading's exact or out-of-scope id and its exact model (`v1Reading`: a whole text,
    /// or an amendment read segment by segment, its corrections by `ModelCorrection`); an explicit route's exact reading
    /// (`routeExactReading`). The functions the ungated build calls, on the input it reads (the full one); ids are
    /// compared as the structured route check compares them.
    static func readerBindsNamedOnly(_ model: String, _ input: Input) -> Bool {
        func same(_ id: String?) -> Bool { id.map { (ModelTiers.suffixBase($0) ?? $0).lowercased() == model.lowercased() } == true }
        if same(intentV2(input)?.exactModel) { return true }
        let legacy = v1Reading(input)
        switch legacy.exact {
        case .exact(let id), .outOfScope(let id): if same(id) { return true }
        case .none, .unresolved, .refused: break
        }
        if same(legacy.intent.exactModel) { return true }
        for index in (input.explicitRouteSurfaces ?? []).indices {
            if case .exact(let id, _) = routeExactReading(input, route: index), same(id) { return true }
        }
        return false
    }
    /// `input` as release 8j's host gave it for a listed model without a profile (main.swift `executableCodexCatalog`
    /// dropped it): no profile, no executable Codex model, no exhausted mark, no cooldown (a suffixed id is the same
    /// model). The raw list (`codexNativeIDs`, R9's delisting check), the advertised tiers, the quota snapshot and the
    /// informational unprofiled inventory stay as the host passes them.
    static func removingNamedOnly(_ model: String, from input: Input) -> Input {
        func same(_ id: String) -> Bool { (ModelTiers.suffixBase(id) ?? id) == model }
        var out = input
        out.profiles.removeAll { same($0.model) }
        out.codexModels.removeAll { same($0.slug) }
        out.codexQuotaExhaustedModels = out.codexQuotaExhaustedModels.filter { !same($0) }
        out.codexQuotaBackoffModels = out.codexQuotaBackoffModels.filter { !same($0) }
        return out
    }
    /// Apply R6 to a new lexical probe, without entering the catalog or availability gates.
    static func exampleWordInput(_ input: Input) -> Input { namedOnlyGated(input) }

    /// The input without every named-only model the request does not engage (`engagesNamedOnly`, on `input` itself).
    static func namedOnlyGated(_ input: Input) -> Input {
        var out = input
        for model in input.namedOnlyGate.sorted() where !engagesNamedOnly(model, input) {
            out = removingNamedOnly(model, from: out)
        }
        return out
    }
    /// Release 8t (R7; retires accepted item (e) of release 8r): how many of `slugs` are not named-only models
    /// (`ModelTiers.namedOnlyGate`; a "[...]" suffix names the same model, as `removingNamedOnly` compares). The host's
    /// backend health counts its executable Codex models with it (main.swift `observedBackendHealth`), so Codex never
    /// reads as usable when a named-only model is all that is left: a request that names no model cannot run one. Only
    /// that count; the host's other availability tests keep the whole catalog.
    public static func healthModelCount(_ slugs: [String]) -> Int {
        slugs.filter { !ModelTiers.namedOnlyGate.contains(ModelTiers.suffixBase($0) ?? $0) }.count
    }

    // MARK: Build

    /// Lead decision D-C (2026-11-17): an owner request that names a model
    /// pending route-core deployment never leaves an explained empty hold.
    /// The named profiles are not offered and are recorded as
    /// `model_unavailable`; the constraint keeps any other offered model it
    /// names (another model of the family), and when it names nothing else
    /// that can run, the catalog is built without the model part of the
    /// constraint (the request routes as Auto, an effort word kept). The
    /// answer's route line names the model that ran.
    /// Lead decision S6-L17: while Claude is not run (unverified pins), an
    /// empty catalog of a request only Claude could serve is the explained
    /// refusal `Failure.claudePinsUnverified`; Auto, with Codex admitted,
    /// simply has no Claude row and routes to Codex.
    public static func build(_ input: Input) throws -> Output {
        try buildUngated(namedOnlyGated(input.withHeldSpeedMemo.forNamedOnlyGate))
    }
    /// The build on an input the named-only gate has already applied (`build` only).
    private static func buildUngated(_ input: Input) throws -> Output {
        let v2 = intentV2(input)
        if input.routingIntentPolicyVersion != nil {
            guard let v2, v2.valid else { throw Failure.intentPolicyUnavailable }
            guard v2.state == "resolved" else { throw Failure.intentUnresolved }
        }
        // Lead decision S6-L27: the legacy reading refuses what v2 would refuse
        // when the owner names an exact id, and holds one outside its scope.
        let lexical = input.routingWordsInput.request
        let thread = input.routingIntentPolicyVersion == nil && input.explicitRouteSurfaces == nil ? readContinuation(lexical) : nil
        let legacyReading = v1Reading(input, outputLanguage: OS1Localization.outputLanguage, onBlankOriginal: nil, continuation: thread)
        switch legacyReading.exact {
        case .unresolved, .refused: throw Failure.intentUnresolved
        case .outOfScope(let model): throw Failure.explicitConstraintUnavailable(model)
        case .none, .exact: break
        }
        // Release 7a (S7-L17): the speed refusals follow the model readers' holds; T1-T5 from the words, then
        // T9/T10/T6/T7/T8 from the words, the profiles and the observed plan and advertised tiers.
        if let raw = input.serviceTierRefusal, let refusal = ServiceTierIntent.Refusal(rawValue: raw) {
            throw Failure.serviceTierUnresolved(ServiceTierIntent.message(refusal, korean: serviceTierKorean(input)))
        }
        if let tier = input.serviceTierReading {
            if let message = serviceTierUnavailableMessage(input, tier: tier, v2: v2, legacy: legacyReading.intent,
                                                             continuation: thread) { throw Failure.serviceTierUnavailable(message) }
        }
        let intent = legacyReading.intent
        let named = namedPending(input, intent, v2)
        let constrained = try build(input, intent: intent, v2: v2, namedPending: named)
        var output: Output
        if !named.isEmpty, !constrained.candidates.contains(where: { ($0["surface"] as? String) != "local" }) {
            let (relaxed, relaxedV2) = withoutModel(intent, v2)
            output = try build(input, intent: relaxed, v2: relaxedV2, namedPending: named)
        } else {
            output = constrained
        }
        // A build whose probes were deferred (a zero-model first reading) is
        // not refused: Core answers locally or binds the full catalog, which
        // refuses then.
        // Lead decision S6-L32 (release 6b fix round 2): decided on the
        // non-local candidates, as the D-C branch decides: a local worker row,
        // ready or not, never stops the refusal.
        // Lead decision S6-L47 (fix round 3): the builder exempts nothing
        // here. Whether a request keeps a local answer is Core's own
        // zero-model decision, taken on the law facts the host states with
        // the refusal (`pinsRefusalZeroModel`): one predicate, Core's.
        let nonLocal = output.candidates.contains(where: { ($0["surface"] as? String) != "local" })
        if !nonLocal, !input.providerProbesDeferred {
            if let reason = input.claudePinsUnverified, admitsOnlyClaude(input, intent, v2) {
                throw reason == ClaudeCLI.verificationPendingReason ? Failure.claudePinsVerifying : Failure.claudePinsUnverified
            }
            if input.claudePinsUnverified == nil, input.claudeSecondaryPinsUnverified != nil,
               let model = namedExactClaudeModel(input, intent, v2),
               !output.candidates.contains(where: { ($0["model"] as? String) == model }) {
                // Release 8a C (PR2-8): the two unlinked facts of M-1 are stated only when the unverified
                // secondary can be why the model is missing. A model missing for another reason (its quota,
                // a cooldown, a sign-in, a provider refusal receipt) keeps its own hold: re-pinning the
                // secondary would change nothing for it.
                if secondaryPinExplainsAbsence(input, model: model, reasons: output.modelExclusionReasons[model] ?? []) {
                    throw Failure.claudeSecondaryPinUnverified(model)
                }
                // 6ff1ab71 refused every such request before Core decided anything, so nothing may run in its
                // place: the local worker row is not offered, and Core holds the empty catalog with the
                // model's own exclusion reasons (`no_routable_candidate:<reasons>`).
                var held = output
                held.candidates = []
                if held.exclusions.contains(where: { !RCCRuntimeContract.Exclusion.informational.contains($0.reason) }) { return held }
                // No reason of its own to hold with: the refusal of 6ff1ab71 stands (never a catalog that could run).
                throw Failure.claudeSecondaryPinUnverified(model)
            }
        }
        // Release 7a: the catalog's `service_tier` (nil when no speed is named).
        output.serviceTier = input.serviceTierReading
        return output
    }
    /// Release 8a C (PR2-8): whether the unverified secondary pin can explain
    /// that `model` has no row: some signed-in, uncooled Claude account has no
    /// native row for it (`model_unavailable` among the model's own exclusion
    /// reasons), and no verified binary of any dispatch account lists the
    /// model (the raw inventory, before the provider-refusal receipts). Used
    /// up quota, a cooldown, a sign-in or a refusal receipt is that model's
    /// own hold: an account that is signed out or cooled has an empty
    /// inventory too, so "not listed" alone does not tell them apart.
    static func secondaryPinExplainsAbsence(_ input: Input, model: String, reasons: [String]) -> Bool {
        let listed = input.claudeAccounts.count >= 2
            ? input.claudeAccounts.contains { $0.models.contains { $0.model == model } }
            : input.claudeModels.contains { $0.model == model }
        return !listed && reasons.contains("model_unavailable")
    }

    /// Lead decision S6-L47 (release 6b fix round 3; PR2-1, PR2-3): the law
    /// facts the host states with a pins refusal (`claude_pins_unverified`,
    /// `claude_pins_verifying`; catalog_refusal `zero_model`): the
    /// `routing_law` and `request_profile` this request's catalog would have
    /// carried, or nil. Core takes its own zero-model decision on them
    /// (RCCRuntime._answerZeroModel: the first-turn shape; the tiled exact
    /// greeting and exact sum, also under --forbid-model-generation; the law
    /// ask-back and check-in, neither on a reference or quality request) and
    /// applies the refusal only when it answers nothing: the predicate that
    /// answers the request while the pins verify is the one that exempts it
    /// while they do not. Fix round 2's builder-side exemption (a self_test or
    /// check_in reading, on any turn) is gone: it was wider than Core's answer
    /// on a follow-up turn and missed the tiled greeting and sum.
    /// Nil when the request names a model (the refusal stands, whatever the
    /// reading) or the host carries no routing law (Core then has no
    /// zero-model answer under a tile, and no ask-back or check-in).
    public static func pinsRefusalZeroModel(_ input: Input) throws -> [String: Any]? {
        try pinsRefusalZeroModelUngated(namedOnlyGated(input.forNamedOnlyGate))
    }
    /// The zero-model law facts on an input the named-only gate has already applied (`pinsRefusalZeroModel` only).
    private static func pinsRefusalZeroModelUngated(_ input: Input) throws -> [String: Any]? {
        let intent = intent(input), v2 = intentV2(input)
        guard intent.modelFamily == nil, intent.exactModel == nil, v2?.modelFamily == nil, v2?.exactModel == nil,
              let facts = admissionFacts(input), let law = facts.routingLaw else { return nil }
        var object: [String: Any] = ["routing_law": try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(law))]
        if let profile = facts.requestProfile {
            object["request_profile"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(profile))
        }
        return object
    }
    /// Release 3c (Part D): an explained catalog refusal as `os1 rcc-catalog`
    /// prints it: `{"catalog_refusal": {"schema": 1, "kind", "message"}}`
    /// (Core hostCatalogRefusal), with (S6-L47) a pins refusal's law facts as
    /// `zero_model` when the host states them.
    /// Release 8a D (PR2-9): `afterDispatch` is the sentence for the same
    /// refusal met at a catalog refresh after an attempt of the task reached a
    /// model (`message_after_dispatch`; Core picks). The host cannot know
    /// which applies: it is given the task only.
    public static func catalogRefusalData(kind: String, message: String, zeroModel: [String: Any]? = nil,
                                          afterDispatch: String? = nil) throws -> Data {
        var refusal: [String: Any] = ["schema": 1, "kind": kind, "message": message]
        if let zeroModel { refusal["zero_model"] = zeroModel }
        if let afterDispatch { refusal["message_after_dispatch"] = afterDispatch }
        return try JSONSerialization.data(withJSONObject: ["catalog_refusal": refusal], options: [.sortedKeys])
    }
    /// Release 7b: a named speed that cannot run here (T6-T10) is a final refusal of Core kind
    /// `explicit_constraint_unavailable` (DESIGN-7A §3.7): the task ends `failed` with that error and the sentence, like
    /// an unresolved reading, never a held `catalog_failed` task (`terminal`, which Core reads in `_refuseCatalog`). The
    /// host's one mapping of `Failure.serviceTierUnavailable`; release 6b's refusal of the same kind keeps its hold.
    public static func serviceTierRefusalData(message: String) throws -> Data {
        let refusal: [String: Any] = ["schema": 1, "kind": "explicit_constraint_unavailable", "message": message, "terminal": true]
        return try JSONSerialization.data(withJSONObject: ["catalog_refusal": refusal], options: [.sortedKeys])
    }
    /// Release 8a D (PR2-9): Core accepts a refusal sentence of at most 2,048
    /// UTF-8 bytes (hostCatalogRefusal). The refresh-time variant is longer
    /// than the bind-time one; it is cut on a character boundary with "…", so
    /// it can never make a refusal invalid that was valid without it.
    static func boundedRefusalText(_ text: String, limit: Int = 2_048) -> String {
        guard text.utf8.count > limit else { return text }
        var cut = "", bytes = 0
        let room = limit - "…".utf8.count
        for character in text {
            let size = String(character).utf8.count
            if bytes + size > room { break }
            cut.append(character); bytes += size
        }
        return cut + "…"
    }
    /// S6-L33 (M-1): the exact Claude model the owner named (v2 or the v1
    /// reading), if any.
    static func namedExactClaudeModel(_ input: Input, _ intent: RoutingIntent, _ v2: RCCRuntimeContract.RoutingIntentV2?) -> String? {
        guard let model = v2?.exactModel ?? intent.exactModel else { return nil }
        let provider = input.profiles.first(where: { $0.model == model })?.provider ?? (model.hasPrefix("claude-") ? "claude" : nil)
        return provider == "claude" ? model : nil
    }
    /// S6-L33 (M-1): the refusal sentence: the secondary pin (its version and
    /// diagnostic) did not verify, and the named model is not in the current
    /// catalog. Two facts, deliberately not linked.
    /// Release 8a D (PR2-9): `afterDispatch` is the variant for the refusal
    /// met at a catalog refresh after an attempt of the task reached a model:
    /// the same two facts and the same ending, without "no model was run".
    public static func claudeSecondaryPinMessage(_ input: Input, model: String, afterDispatch: Bool = false,
                                                 outputLanguage: String = OS1Localization.outputLanguage) -> String {
        let diagnostic = input.claudeSecondaryPinsUnverified ?? ""
        if afterDispatch {
            let language = OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage)
            if input.claudeSecondaryPinsPending {
                return boundedRefusalText(OS1ReplyLanguage.pick(
                    "Claude CLI 보조 고정본(pin)을 아직 검증하는 중이야 (\(diagnostic)). 요청한 모델 \(model)은(는) 현재 카탈로그에 없어. " +
                        "OS-1이 이 작업의 다음 단계와 그 뒤 단계를 실행하지 않았고, 이미 실행된 단계는 이 작업 기록에 남아 있어. " +
                        "다음 요청에서 다시 확인해.",
                    "A secondary pinned Claude CLI is still being verified (\(diagnostic)). The requested model \(model) is not in the current " +
                        "catalog. OS-1 did not run this task's next step or the steps after it; the steps that already ran stay in this " +
                        "task's record. The next request checks again.",
                    language: language))
            }
            return boundedRefusalText(OS1ReplyLanguage.pick(
                "Claude CLI 보조 고정본(pin)이 검증되지 않았어 (\(diagnostic)). 요청한 모델 \(model)은(는) 현재 카탈로그에 없어. " +
                    "OS-1이 이 작업의 다음 단계와 그 뒤 단계를 실행하지 않았고, 이미 실행된 단계는 이 작업 기록에 남아 있어. " +
                    "복구 방법은 os1 doctor에 있어.",
                "A secondary pinned Claude CLI did not verify (\(diagnostic)). The requested model \(model) is not in the current catalog. " +
                    "OS-1 did not run this task's next step or the steps after it; the steps that already ran stay in this task's record. " +
                    "os1 doctor names the repair.",
                language: language))
        }
        // S6-L51: a secondary whose run was only aborted: still being verified, no repair.
        if input.claudeSecondaryPinsPending {
            return OS1ReplyLanguage.pick(
                "Claude CLI 보조 고정본(pin)을 아직 검증하는 중이야 (\(diagnostic)). 요청한 모델 \(model)은(는) 현재 카탈로그에 없어. " +
                    "아무 모델도 실행하지 않았어. 다음 요청에서 다시 확인해.",
                "A secondary pinned Claude CLI is still being verified (\(diagnostic)). The requested model \(model) is not in the current " +
                    "catalog. No model was run. The next request checks again.",
                language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage))
        }
        return OS1ReplyLanguage.pick(
            "Claude CLI 보조 고정본(pin)이 검증되지 않았어 (\(diagnostic)). 요청한 모델 \(model)은(는) 현재 카탈로그에 없어. " +
                "아무 모델도 실행하지 않았어. 복구 방법은 os1 doctor에 있어.",
            "A secondary pinned Claude CLI did not verify (\(diagnostic)). The requested model \(model) is not in the current catalog. " +
                "No model was run. os1 doctor names the repair.",
            language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage))
    }

    /// Lead decision S6-L17: the request admits Claude profiles and no Codex
    /// profile before any native probe (`staticAdmission`: the owner's exact
    /// model or family word, the Claude tile, Codex hidden or at 0 %
    /// capacity), so the Claude inventory that failed was its only route. An
    /// explicit route test is never refused whole: each of its routes holds
    /// on its own.
    static func admitsOnlyClaude(_ input: Input, _ intent: RoutingIntent, _ v2: RCCRuntimeContract.RoutingIntentV2?) -> Bool {
        guard input.explicitRouteSurfaces == nil else { return false }
        // Release 8a E (PR2-10): what the request admits before any Claude cooldown (asked only while the pins do
        // not verify): a cooled account whose pins fail is refused with the pin sentence, as two cooled accounts are.
        func admitted(claudeCooldown: Bool, codexCooldown: Bool) -> [String] {
            input.profiles.filter { staticAdmission($0, input, intent, v2: v2, claudeCooldown: claudeCooldown,
                                                    codexCooldown: codexCooldown) == .admitted }.map(\.provider)
        }
        let beforeClaudeCooldown = admitted(claudeCooldown: false, codexCooldown: true)
        guard beforeClaudeCooldown.contains("claude"), !beforeClaudeCooldown.contains("codex") else { return false }
        // Review E-1 (design-4 risk 3: outside PR2-10): the Claude cooldown is left out only when Codex is shut out
        // for a reason other than its own cooldown. With Codex only cooling, a cooled account is not refused with the
        // pin sentence: the request holds as at 6ff1ab71, its reasons naming the pins and Codex's cooldown.
        return admitted(claudeCooldown: true, codexCooldown: true).contains("claude") ||
            !admitted(claudeCooldown: false, codexCooldown: false).contains("codex")
    }

    /// Lead decision S6-L17: the owner-facing refusal while Claude is not run
    /// (`Failure.claudePinsUnverified`), in the request's language: the pin
    /// failure, that no model ran, and where the repair is named (os1 doctor,
    /// `ClaudeCLI.pinRepair`).
    /// Release 8a D (PR2-9): `afterDispatch` is the variant for the refusal
    /// met at a catalog refresh after an attempt of the task reached a model:
    /// the same pin facts and repair, and what did not run; it never says
    /// that no model was run (earlier steps ran and stay in the task's record).
    public static func claudePinsUnverifiedMessage(_ input: Input, afterDispatch: Bool = false,
                                                   outputLanguage: String = OS1Localization.outputLanguage) -> String {
        let reason = input.claudePinsUnverified ?? "Claude CLI pins not verified; Claude is not run"
        if afterDispatch {
            let language = OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage)
            if reason == ClaudeCLI.verificationPendingReason {
                return boundedRefusalText(OS1ReplyLanguage.pick(
                    "이 작업의 다음 단계를 실행하려는데 Claude CLI 고정본(pin) 검증이 아직 진행 중이어서, OS-1이 그 단계와 그 뒤 단계를 " +
                        "실행하지 않았어. 이미 실행된 단계는 이 작업 기록에 남아 있어. 다음 요청에서 다시 확인해.",
                    "The pinned Claude CLI was still being verified when this task reached its next step, so OS-1 did not run that step " +
                        "or the steps after it. The steps that already ran stay in this task's record. The next request checks again.",
                    language: language))
            }
            return boundedRefusalText(OS1ReplyLanguage.pick(
                "이 작업의 다음 단계를 실행하려는데 Claude CLI 고정본(pin)이 검증되지 않아서, OS-1이 그 단계와 그 뒤 단계를 실행하지 않았어. " +
                    "이미 실행된 단계는 이 작업 기록에 남아 있어. OS-1이 잠시 뒤 다시 검증하고, 계속 실패하면 고정본을 다시 만들어야 해 " +
                    "(os1 doctor에 방법이 있어). 사유: " + reason,
                "The pinned Claude CLI did not verify when this task reached its next step, so OS-1 did not run that step or the steps " +
                    "after it. The steps that already ran stay in this task's record. OS-1 checks the pins again shortly; if they keep " +
                    "failing they must be re-pinned (os1 doctor names the repair). Reason: " + reason,
                language: language))
        }
        // Lead decision S6-L23: a verification that is only still running is
        // never worded as unverified pins.
        if reason == ClaudeCLI.verificationPendingReason {
            return OS1ReplyLanguage.pick(
                "Claude CLI 고정본(pin) 검증이 아직 진행 중이라 이번 요청은 Claude를 실행하지 않았어. 아무 모델도 실행하지 않았어. " +
                    "다음 요청에서 다시 확인해.",
                "The pinned Claude CLI is still being verified, so this request did not run Claude. No model was run. " +
                    "The next request checks again.",
                language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage))
        }
        return OS1ReplyLanguage.pick(
            "Claude CLI 고정본(pin)이 검증되지 않아 OS-1이 Claude를 실행하지 않았어. 아무 모델도 실행하지 않았어. " +
                "OS-1이 잠시 뒤 다시 검증하고, 계속 실패하면 고정본을 다시 만들어야 해 (os1 doctor에 방법이 있어). 사유: " + reason,
            "The pinned Claude CLI did not verify, so OS-1 did not run Claude. No model was run. OS-1 checks the pins again " +
                "shortly; if they keep failing they must be re-pinned (os1 doctor names the repair). Reason: " + reason,
            language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage))
    }

    private static func build(_ input: Input, intent: RoutingIntent, v2: RCCRuntimeContract.RoutingIntentV2?,
                              namedPending: [String: Int]) throws -> Output {
        var excluded: [String: [String: Int]] = [:]
        var intentFiltered: [String: Int] = [:]
        // Lead decision S6-L42 (release 6b fix round 3): why each model's own
        // profiles were excluded (the profile loop below names the model it
        // is deciding), for the sentence of a route that names that model.
        var modelReasons: [String: Set<String>] = [:]
        var decidingModel: String? = nil
        func exclude(_ provider: String, _ reason: String) {
            excluded[provider, default: [:]][reason, default: 0] += 1
            if let model = decidingModel { modelReasons[model, default: []].insert(reason) }
        }
        let readOnly = catalogReadOnly(input)
        let scopes = readOnly ? ["read_only"] : ["read_only", "workspace_write"]
        // The same immutable input already passed the complete scope resolver.
        let chatAllowed = chatRowsAllowed(input, readOnly: readOnly)
        let nowMS = Int64(input.now.timeIntervalSince1970 * 1000)
        struct Row { var fields: [String: Any]; var provider: String; var model: String; var surface: String; var effort: String; var scope: String; var id: String; var remaining: Double?; var action: String; var pool: String; var unit: Int }
        // Stage 5: the dispatch pools, one per provider, or one Claude
        // instance (`anthropic_shared@<account>`) per dispatch account while
        // more than one is signed in, each with its own inventory, sign-in,
        // quota and cooldowns. Single-account cooldowns stay in staticAdmission
        // (release 8a E: except while the pins do not verify; the pin exclusion then comes first).
        struct Unit { var provider: String; var account: String; var pool: String; var claudeModels: [ClaudeModel]
                      var auth: Auth?; var quota: BackendHealth.QuotaSnapshot?; var backoff: Bool; var backoffFamilies: Set<String>; var instance: Bool }
        let multiClaude = input.claudeAccounts.count >= 2
        let units: [Unit] = [Unit(provider: "codex", account: input.accountIDs["codex"] ?? "", pool: pool("codex"), claudeModels: [],
                                  auth: input.auth["codex"], quota: input.codexQuota, backoff: false, backoffFamilies: [], instance: false)] +
            // Stage 6b (S6-10): a model this account's provider refused before
            // any work has no native row here while its receipt is active
            // (`ClaudeModelUnavailable`): its profiles are model_unavailable.
            (multiClaude ? input.claudeAccounts.map { account in
                Unit(provider: "claude", account: account.id, pool: pool("claude") + "@" + account.id,
                     claudeModels: account.models.filter { !account.unavailableModels.contains($0.model) }, auth: account.auth,
                     quota: account.quota, backoff: account.accountQuotaBackoff, backoffFamilies: account.quotaBackoffFamilies, instance: true)
            } : [Unit(provider: "claude", account: input.accountIDs["claude"] ?? "", pool: pool("claude"),
                      claudeModels: input.claudeModels.filter { !input.claudeUnavailableModels.contains($0.model) },
                      auth: input.auth["claude"], quota: input.claudeQuota, backoff: false, backoffFamilies: [], instance: false)])
        var rows: [Row] = []
        var seen = Set<String>()
        func nativelyAvailable(_ profile: Profile, _ unit: Unit) -> Bool {
            profile.provider == "codex"
                ? input.codexModels.contains { $0.slug == profile.model && $0.supportedEfforts.contains(profile.effort) }
                : unit.claudeModels.contains { $0.model == profile.model && $0.supportedEfforts.contains(profile.effort) }
        }
        // Every name of one native Claude row shares that row's rank; Codex
        // models rank by their native priority.
        func nativeRank(_ unit: Unit, _ model: String) -> Int {
            if unit.provider == "codex" { return input.codexModels.first { $0.slug == model }?.priority ?? Int.max }
            guard let index = unit.claudeModels.firstIndex(where: { $0.model == model }) else { return Int.max }
            return unit.claudeModels[index].nativeRank ?? index
        }
        func nativeEfforts(_ provider: String, _ model: String, _ unit: Unit) -> Set<String> {
            let observed: [String]
            if provider == "codex" {
                observed = input.codexModels.first { $0.slug == model }?.supportedEfforts ?? []
            } else if let native = unit.claudeModels.first(where: { $0.model == model }) {
                // Only an explicitly shared native-row identity proves alias
                // equivalence. Equal ordinal fallback values are not evidence
                // that unrelated model rows share capabilities.
                if let rank = native.nativeRank {
                    observed = unit.claudeModels.filter { $0.nativeRank == rank }.flatMap(\.supportedEfforts)
                } else { observed = native.supportedEfforts }
            } else { observed = [] }
            return Set(observed).intersection(effortOrder)
        }
        func nativeMaximum(_ provider: String, _ model: String, _ unit: Unit) -> String? {
            let supported = nativeEfforts(provider, model, unit)
            return effortOrder.last(where: supported.contains)
        }
        // Stage 5: a family-level ceiling (R9, K11 order, native_reference_efforts):
        // the highest of the family's pools' ceilings (one pool: its own).
        func familyMaximum(_ provider: String, _ model: String) -> String? {
            units.filter { $0.provider == provider }.compactMap { nativeMaximum(provider, model, $0) }
                .max { (effortOrder.firstIndex(of: $0) ?? -1) < (effortOrder.firstIndex(of: $1) ?? -1) }
        }
        // R9 (LEAD-DECISION-3B decisions 17, 17a-17c, 18, 23): a pool whose
        // provider no longer lists the reference id on its raw native list
        // (delisted; never quota exhaustion, a cooldown or a filter) while a
        // declared successor has a native row and a signed row at its native
        // ceiling. Decided from the raw list, this build's names and the
        // signed profiles, before any owner word.
        let successions = Self.successions(Self.familyView(input), ceiling: familyMaximum)
        let standIns = Set(successions.values.map(\.successor))
        // Each pool's reference profiles (see the type comment): its
        // frontier-tier profiles this request may use at all, decided before
        // quota, cooldowns and an effort word.
        var referenceProfiles: [String: Int] = [:] // per pool
        // Stage 6 (S6-4): the routing-law reference's profiles, never another
        // frontier model's.
        for profile in input.profiles where Self.namesPolicyReference(provider: profile.provider, model: profile.model,
                                                                      references: input.policyReferences) &&
            staticAdmission(profile, input, intent, reference: true, v2: v2, standIns: standIns) == .admitted {
            for unit in units where unit.provider == profile.provider && unit.auth == .subscription && nativelyAvailable(profile, unit) {
                referenceProfiles[unit.pool, default: 0] += 1
            }
        }
        for profile in input.profiles.sorted(by: { $0.action < $1.action }) {
            decidingModel = profile.model
            // Release 8a E (PR2-10): while the Claude CLI pins do not verify, the pin exclusion comes before every
            // cooldown, one account's included: the profile passes staticAdmission without that cooldown and the
            // unit loop's first check excludes it with the pin reason, exactly as with several accounts.
            let pinsFirst = profile.provider == "claude" && input.claudePinsUnverified != nil
            switch staticAdmission(profile, input, intent, v2: v2, standIns: standIns, claudeCooldown: !pinsFirst) {
            case .skip: continue
            case .excluded(let reason): exclude(profile.provider, reason); continue
            case .intentFiltered: intentFiltered[profile.provider, default: 0] += 1; continue
            case .admitted: break
            }
            for (unitIndex, unit) in units.enumerated() where unit.provider == profile.provider {
            // Lead decision S6-L33 (release 6b fix round 2): while the Claude CLI
            // pins do not verify, no Claude profile of any account can run. Its
            // own reason, before any cooldown (release 8a E: one account's too)
            // and before the sign-in (which the host cannot observe then): never
            // signed_out, model_unavailable or quota_backoff.
            // Lead decision S6-L52 (fix round 3): a verification with no result
            // yet (in progress, or its wait timed out) is its own reason,
            // never the failed-pin one.
            if profile.provider == "claude", let reason = input.claudePinsUnverified {
                exclude(profile.provider, reason == ClaudeCLI.verificationPendingReason ? "claude_pins_verifying" : "claude_pins_unverified")
                continue
            }
            // Stage 5: an instance's own cooldowns (one account's are in staticAdmission).
            if unit.instance, unit.backoff || unit.backoffFamilies.contains(BackendRecovery.claudeModelFamily(profile.model)) {
                exclude(profile.provider, "quota_backoff"); continue
            }
            // Owner order 2026-11-05: no probe ran for this build, so an
            // admitted profile is neither available nor excluded by sign-in,
            // model or quota; it is deferred to the full catalog.
            if input.providerProbesDeferred { exclude(profile.provider, "probes_deferred"); continue }
            switch unit.auth {
            case .subscription: break
            case .nonSubscription: exclude(profile.provider, "non_subscription"); continue
            case .signedOut, nil: exclude(profile.provider, "signed_out"); continue
            }
            guard nativelyAvailable(profile, unit) else { exclude(profile.provider, "model_unavailable"); continue }
            let account = unit.account
            let quota = unit.quota
            if profile.provider == "codex", input.codexQuotaExhaustedModels.contains(profile.model) {
                exclude(profile.provider, "quota_zero"); continue
            }
            // Quota evidence for this account: a fresh observation as observed
            // (valid 120 s, unchanged), or one retained after a failed refresh
            // as a conservative estimate (`QuotaSnapshot.estimate`: discounted,
            // true observedAt, valid at most ten minutes and never past a
            // reset). Anything else (foreign, future-dated, reset-crossed,
            // older than ten minutes, or estimated at/below the floor) is
            // unknown: all three quota fields stay null (never an observed
            // time without a validity window, which the contract rejects).
            let estimate = quota?.estimate(accountID: account, model: profile.model, now: input.now)
            let remaining = estimate?.remainingPercent
            // Preserve the original (not discounted) model-applicable share.
            // The host invalidates on ANY observed reset, including scoped
            // windows; carry that same boundary rather than extending evidence.
            var evidence: [String: Any]? = nil
            if let quota, let original = quota.observedRemaining(accountID: account, model: profile.model, now: quota.observedAt) {
                let at = Int64(quota.observedAt.timeIntervalSince1970 * 1000)
                let reset = quota.windows.compactMap(\.resetsAt).min()
                evidence = ["observed_at_ms": at, "observed_remaining_fraction": original / 100,
                            "fresh_until_ms": at + 120_000, "retention_until_ms": at + 600_000,
                            "capacity_fraction": Double(capacity(profile.provider, input.capacityPlan)) / 100,
                            "limiting_reset_at_ms": quota.observedLimitingReset(accountID: account, model: profile.model, now: quota.observedAt).map { Int64($0.timeIntervalSince1970 * 1000) as Any } ?? NSNull(),
                            "reset_at_ms": reset.map { Int64($0.timeIntervalSince1970 * 1000) as Any } ?? NSNull()]
                if input.now.timeIntervalSince(quota.observedAt) > BackendHealth.QuotaSnapshot.retainedMaximumAge ||
                    reset.map({ $0 <= input.now }) == true {
                    exclude(profile.provider, "quota_evidence_expired")
                    continue // accounted for above; never offer an expired row
                }
            }
            if remaining == 0 { exclude(profile.provider, "quota_zero"); continue }
            for scope in scopes {
                let surfaces = scope == "read_only" ? providerSurfaces(profile.provider) : [profile.provider]
                for surface in surfaces {
                    guard admits(preference: input.providerPreference, surface: surface) else { continue }
                    if let v2, !v2.allowedSurfaces.isEmpty, !v2.allowedSurfaces.contains(surface) { continue }
                    if surface == "claude-chat", !chatAllowed { continue }
                    // Release 7a: a named Fast/Ultrafast offers no chat surface (no tier there).
                    if input.serviceTierReading != nil, surface.hasSuffix("-chat") { continue }
                    let tools = surface.hasSuffix("-chat") ? [] : scope == "read_only" ? ["read", "execute"] : ["read", "write", "execute"]
                    // Stage 5 fix round 1 (S5-D2): an instance row's id also hashes its
                    // pool, so a row renamed between one and several dispatch accounts
                    // vanishes (Core re-resolves it, candidate_missing) instead of changing
                    // its exact configuration under the same id. One account: as before.
                    // Release 7a (S7-L2): a Fast/Ultrafast row hashes its tier as the last line, so its id is not its
                    // twin's; a `default` row is the Standard row (same id) and only carries the key.
                    let tuple = ([surface, profile.provider, account, profile.model, profile.effort, scope,
                                 input.executorContractSHA256] + (unit.instance ? [unit.pool] : [])
                                 + (profile.serviceTier.map { ["service_tier=" + $0] } ?? [])).joined(separator: "\n")
                    let digest = RCCRuntimeContract.digest(Data(tuple.utf8))
                    let id = "cfg-" + String(digest.prefix(32))
                    guard seen.insert(id).inserted else { continue }
                    var fields: [String: Any] = ["id": id, "surface": surface,
                        "transport": profile.provider == "codex" ? "codex_app_server" : "claude_cli",
                        "account_id": account, "model": profile.model, "effort": profile.effort, "tools": tools,
                        "scope": scope, "permission_profile": scope,
                        "quota_pool": unit.pool,
                        "allowed_paths": scope == "workspace_write" ? ["**"] : [], "configuration_sha256": digest,
                        "availability": "available", "availability_observed_at_ms": nowMS,
                        "availability_valid_until_ms": Int64(input.now.addingTimeInterval(120).timeIntervalSince1970 * 1000),
                        "quota_remaining_fraction": remaining.map { $0 / 100 as Any } ?? NSNull(),
                        "quota_observed_at_ms": estimate.map { Int64($0.observedAt.timeIntervalSince1970 * 1000) as Any } ?? NSNull(),
                        "quota_valid_until_ms": estimate.map { Int64($0.validUntil.timeIntervalSince1970 * 1000) as Any } ?? NSNull(),
                        "quality_state": "policy_admitted",
                        "estimated_cost_units": serviceTierCost(estimatedCost(input, model: profile.model), tier: profile.serviceTier, model: profile.model)]
                    if let evidence { fields["quota_evidence"] = evidence }
                    if profile.provider == "codex", let tier = profile.serviceTier ?? (input.serviceTierReading == "default" ? "default" : nil) {
                        fields["service_tier"] = tier
                    }
                    if unit.instance { fields["pool_family"] = pool(profile.provider) }
                    rows.append(Row(fields: fields, provider: profile.provider, model: profile.model, surface: surface,
                                    effort: profile.effort, scope: scope, id: id, remaining: remaining.map { $0 / 100 },
                                    action: profile.action, pool: unit.pool, unit: unitIndex))
                }
            }
            }
        }
        decidingModel = nil

        // Establish the reference ceiling from native capabilities BEFORE
        // signed-profile, quota and cooldown filtering. A signed max row must
        // not silently stand in when the same native frontier supports ultra
        // but no admitted ultra row exists. Native-rank aliases describe one
        // Claude model, so any observed name can supply that same ceiling.
        // Explicit effort remains exact and is not raised to the Auto ceiling.
        // Stage 6 (S6-4): the pool reference is the routing-law reference
        // (`policyReferences`) or R9's stand-in, never the first frontier
        // model in native order: the pool's first routing-law reference name
        // in native order, with the names of that native row (only aliases
        // with an actual shared native row; equal Codex priority is not alias
        // evidence). Nil without one in this pool's inventory.
        func policyReference(_ index: Int) -> (model: String, names: Set<String>)? {
            let unit = units[index], provider = unit.provider
            let inventory: [(model: String, efforts: [String], rank: Int)] = provider == "codex"
                ? input.codexModels.map { ($0.slug, $0.supportedEfforts, $0.priority) }
                : unit.claudeModels.enumerated().map { ($0.element.model, $0.element.supportedEfforts, $0.element.nativeRank ?? $0.offset) }
            let frontiers = inventory.filter { Self.namesPolicyReference(provider: provider, model: $0.model,
                                                                         references: input.policyReferences) }.sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                let aCeiling = nativeMaximum(provider, a.model, unit).flatMap { effortOrder.firstIndex(of: $0) } ?? -1
                let bCeiling = nativeMaximum(provider, b.model, unit).flatMap { effortOrder.firstIndex(of: $0) } ?? -1
                return aCeiling != bCeiling ? aCeiling > bCeiling : a.model < b.model
            }
            guard let frontier = frontiers.first else { return nil }
            if provider == "claude", let native = unit.claudeModels.first(where: { $0.model == frontier.model }),
               let rank = native.nativeRank {
                return (frontier.model, Set(unit.claudeModels.filter { $0.nativeRank == rank }.map(\.model)))
            }
            return (frontier.model, [frontier.model])
        }
        func referenceAvailable(_ index: Int) -> Bool {
            let unit = units[index], provider = unit.provider
            // R9: the successor's row at its reference effort is the pool's reference row.
            if let succession = successions[provider] {
                guard let ceiling = v2?.effort ?? intent.effort ?? Optional(succession.ceiling),
                      nativeEfforts(provider, succession.successor, unit).contains(ceiling) else { return false }
                return rows.contains { $0.unit == index && $0.model == succession.successor && $0.effort == ceiling }
            }
            // Without its row the pool records reference_unavailable and
            // another frontier model never serves.
            guard let frontier = policyReference(index) else { return false }
            let supported = nativeEfforts(provider, frontier.model, unit)
            guard let ceiling = v2?.effort ?? intent.effort ?? nativeMaximum(provider, frontier.model, unit),
                  supported.contains(ceiling) else { return false }
            return rows.contains { $0.unit == index && frontier.names.contains($0.model) && $0.effort == ceiling }
        }
        // Lead decision S6-L20 (release 6b fix round 2): each offering pool's
        // reference model names, stated for every request mode (Auto, an
        // effort word, a named family, an explicit route test): R9's stand-in
        // while the catalog states the family's succession, else the
        // routing-law reference with the names of its native row
        // (`policyReference`), each only when the pool offers a row of it.
        // Core's reference path takes rows only from these names (catalog
        // `reference_models`), so another frontier model (the tiered legacy
        // Fable 5) never serves as a reference, whatever the intent; a pool
        // without its reference row states none.
        var referenceModels: [String: [String]] = [:]
        for (index, unit) in units.enumerated() {
            let offered = Set(rows.filter { $0.unit == index }.map(\.model))
            guard !offered.isEmpty else { continue }
            let names: Set<String> = successions[unit.provider].map { [$0.successor] } ?? policyReference(index)?.names ?? []
            referenceModels[unit.pool] = names.intersection(offered).sorted()
        }
        // Stage 5: the pools of a provider whose own reference is held while
        // another of its pools has one (`Exclusion.pools`).
        var referencePools: [String: [String]] = [:]
        // Lower tiers remain usable for cheap work. Only automatic deep work
        // and REVAS reference escalation are held by this existing exclusion.
        // No model/effort is fabricated and candidate identities are unchanged.
        // Lead decision S6-L20: an explicit route test holds such a pool too
        // (a route without its own effort or family word binds the pool
        // reference at its native ceiling; a route's own words decide below
        // in Core, on the stated reference names only).
        if intent.modelFamily == nil, intent.exactModel == nil, v2?.exactModel == nil, v2?.modelFamily == nil {
            for provider in ["codex", "claude"] {
                let offering = units.indices.filter { index in units[index].provider == provider && rows.contains { $0.unit == index } }
                let held = offering.filter { !referenceAvailable($0) }
                guard !held.isEmpty else { continue }
                excluded[provider, default: [:]]["reference_unavailable", default: 0] +=
                    held.map { max(1, referenceProfiles[units[$0].pool] ?? 0) }.reduce(0, +)
                if held.count < offering.count { referencePools[provider] = held.map { units[$0].pool } }
            }
        }
        if input.explicitRouteSurfaces == nil, intent.modelFamily == nil, intent.exactModel == nil, v2?.exactModel == nil,
           v2?.modelFamily == nil {
            // K14, informational only: an offered model OS-1 cannot classify.
            // Counted from rows, so it never stands alone in an empty catalog.
            for provider in ["codex", "claude"] {
                let unclassified = Set(rows.filter { $0.provider == provider &&
                    ModelTiers.classification(of: $0.model) == .unclassified }.map(\.model))
                if !unclassified.isEmpty { excluded[provider, default: [:]]["unclassified_model"] = unclassified.count }
            }
        }

        // Within a pool the strongest tier comes first (frontier, workhorse,
        // efficient, fast, then models with no tier), so the pool's first
        // model in catalog order is its reference. Every name of one native
        // Claude row shares that row's rank and tier, so its rows sit
        // together. Within one rank the name with the highest reference
        // effort comes first: an alias with a narrow profile can never hide
        // the max effort configured under another name.
        func modelRank(_ row: Row) -> Int { nativeRank(units[row.unit], row.model) }
        func tierRank(_ row: Row) -> Int { ModelTiers.rank(row.model) }
        func effortRank(_ effort: String) -> Int { effortOrder.firstIndex(of: effort) ?? Int.max }
        // The host's reference effort of one model: its highest offered known
        // effort without a fixed max cap. Same ordered-ceiling rule as
        // `referenceEffort` in rcc-runtime.mjs; a missing native ceiling is
        // separately held by reference_unavailable above.
        var offeredEfforts: [String: [Int]] = [:]
        for row in rows { offeredEfforts[row.pool + "\0" + row.model, default: []].append(effortRank(row.effort)) }
        func referenceRank(_ row: Row) -> Int {
            let offered = offeredEfforts[row.pool + "\0" + row.model] ?? []
            return offered.max() ?? -1
        }
        func modelKeyLess(_ a: Row, _ b: Row) -> Bool {
            // R9: the stand-in sorts first in its pool (it is the pool's reference).
            let aStandIn = successions[a.provider]?.successor == a.model, bStandIn = successions[b.provider]?.successor == b.model
            if aStandIn != bStandIn { return aStandIn }
            if tierRank(a) != tierRank(b) { return tierRank(a) < tierRank(b) }
            // Stage 6 (S6-4): among frontier rows the routing-law reference
            // sorts first (Core takes the pool's first model in catalog order).
            let aReference = Self.namesPolicyReference(provider: a.provider, model: a.model, references: input.policyReferences)
            let bReference = Self.namesPolicyReference(provider: b.provider, model: b.model, references: input.policyReferences)
            if aReference != bReference { return aReference }
            // Stage 6b (LEAD-DECISIONS-6 S6-L13, REVIEW-6A S2): within a tier
            // a legacy model (`ModelTiers.legacyFromFamilyWords`) sorts after
            // the tier's current models, so a provider reorder (a models_cache
            // or CLI list order) never puts a legacy model first in its tier
            // on the catalog-order paths (`TIER_ROUTES`, the unpriced graded
            // fallback). Untiered rows (no tier) keep the provider's order.
            // Nothing moves on today's inventories.
            if ModelTiers.tier(of: a.model) != nil {
                let aLegacy = ModelTiers.legacyFromFamilyWords.contains(ModelTiers.suffixBase(a.model) ?? a.model)
                let bLegacy = ModelTiers.legacyFromFamilyWords.contains(ModelTiers.suffixBase(b.model) ?? b.model)
                if aLegacy != bLegacy { return bLegacy }
            }
            if modelRank(a) != modelRank(b) { return modelRank(a) < modelRank(b) }
            let aCeiling = nativeMaximum(a.provider, a.model, units[a.unit]).flatMap { effortOrder.firstIndex(of: $0) } ?? -1
            let bCeiling = nativeMaximum(b.provider, b.model, units[b.unit]).flatMap { effortOrder.firstIndex(of: $0) } ?? -1
            if aCeiling != bCeiling { return aCeiling > bCeiling }
            if referenceRank(a) != referenceRank(b) { return referenceRank(a) > referenceRank(b) }
            return a.model < b.model
        }
        // Pool order: share x remaining / hours-to-reset, unknown quota last.
        // A pool is scored by its first model in catalog order: its frontier
        // reference when it has one (else its strongest remaining tier), not
        // by the model with the most quota left. With model-scoped windows
        // those differ, and scoring the wrong one would spend a nearly
        // exhausted model while the other pool has room. That order serves
        // deep work and escalations; every offered model's own score is also
        // emitted (`quota_scores`), so trivial and standard work, which bind a
        // lower tier, rank pools by the model they actually spend.
        func scoreParts(_ row: Row) -> (share: Double, hours: Double, resetUnknown: Bool, score: Double?) {
            let share = Double(capacity(row.provider, input.capacityPlan)) / 100
            let unit = units[row.unit]
            let reset = unit.quota?.estimate(accountID: unit.account, model: row.model, now: input.now)?.limitingReset
            let hours = reset.map { max(0, $0.timeIntervalSince(input.now) / 3600) } ?? 168
            return (share, hours, reset == nil, row.remaining.map { share * $0 / max(hours, 1) })
        }
        var rankings: [PoolRanking] = []
        var quotaScores: [String: Int] = [:]
        // Stage 5: a model offered by several pools scores its best pool's.
        for row in rows {
            if let score = scoreParts(row).score, score.isFinite, score >= 0 {
                quotaScores[row.model] = max(quotaScores[row.model] ?? 0, Int((min(score, 1) * 1_000_000_000).rounded()))
            }
        }
        for (index, unit) in units.enumerated() {
            let poolRows = rows.filter { $0.unit == index }
            guard let best = poolRows.min(by: modelKeyLess) else { continue }
            let parts = scoreParts(best)
            rankings.append(PoolRanking(pool: unit.pool, share: parts.share, remainingFraction: best.remaining,
                                        hoursToReset: parts.hours, resetUnknown: parts.resetUnknown, score: parts.score))
        }
        rankings.sort { a, b in
            switch (a.score, b.score) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.pool == "openai_codex" ? b.pool != "openai_codex" : b.pool != "openai_codex" && a.pool < b.pool
            }
        }
        let poolRank = Dictionary(uniqueKeysWithValues: rankings.enumerated().map { ($0.element.pool, $0.offset) })
        rows.sort { a, b in
            let poolA = poolRank[a.pool] ?? Int.max, poolB = poolRank[b.pool] ?? Int.max
            if poolA != poolB { return poolA < poolB }
            if a.model != b.model { return modelKeyLess(a, b) }
            let tailA = [a.surface == "claude" ? 1 : 0, effortRank(a.effort), a.scope == "read_only" ? 0 : 1]
            let tailB = [b.surface == "claude" ? 1 : 0, effortRank(b.effort), b.scope == "read_only" ? 0 : 1]
            if tailA != tailB { return tailA.lexicographicallyPrecedes(tailB) }
            return a.id < b.id
        }

        // K11: each pool's current reference, the one a class measurement
        // must have been taken against: the pool's first frontier model in
        // catalog order at that model's native ceiling, with an offered row
        // (the core's frontier reference); none when the pool records
        // reference_unavailable.
        var references: [String: RCCClassMeasurement.Reference] = [:]
        for provider in ["codex", "claude"] where excluded[provider]?["reference_unavailable"] == nil || referencePools[provider] != nil {
            // Stage 5: a pool whose own reference is held never names the provider's.
            let held = Set(referencePools[provider] ?? [])
            let eligible = rows.filter { $0.provider == provider && !held.contains($0.pool) }
            // R9 (17c): the successor's row at its ceiling is the reference row;
            // a class certificate stays keyed to the OUTGOING model (the bar).
            if let succession = successions[provider] {
                if eligible.contains(where: { $0.model == succession.successor && $0.effort == succession.ceiling }) {
                    references[provider] = .init(provider: provider, model: succession.outgoing, effort: succession.ceiling,
                                                 servedBy: succession.successor)
                }
                continue
            }
            // Stage 6 (S6-4): the routing-law reference's first row in catalog order.
            guard let frontier = eligible.first(where: { Self.namesPolicyReference(provider: provider, model: $0.model,
                                                                                   references: input.policyReferences) }),
                  let ceiling = nativeMaximum(provider, frontier.model, units[frontier.unit]),
                  eligible.contains(where: { $0.pool == frontier.pool && $0.model == frontier.model && $0.effort == ceiling })
            else { continue }
            references[provider] = .init(provider: provider, model: frontier.model, effort: ceiling)
        }

        if ["gpt-chat", "chatgpt"].contains(input.providerPreference) { exclude("codex", "gpt_dropped") }
        // D-C: the owner named these profiles of a model pending route core;
        // none is offered.
        for (provider, count) in namedPending where count > 0 {
            excluded[provider, default: [:]]["model_unavailable", default: 0] += count
        }
        // D-C, an explicit route test: a route's own family word that names a
        // model pending route core, with no offered row of that family, loses
        // its family word (its effort word stays), so the route binds its
        // surface's rows instead of holding the test; the named profiles are
        // recorded as model_unavailable.
        // Lead decision S6-L42 (release 6b fix round 3): a route that names an
        // exact model id states that model (`routeExactReading`), never its
        // v1 family word, so Core binds it exactly and S6-L26 never swaps in
        // the family's current model. A route whose model has no row on its
        // own surface (another provider's model, or one not offered now), or
        // whose text v2 would refuse, is stated unavailable with its sentence
        // (`explicitRouteUnavailable`); Core takes it out through the route
        // test's unavailable path. Every other route keeps its v1 words.
        var routeUnavailable: [String?] = []
        let routeIntents = input.explicitRouteSurfaces == nil ? nil : input.explicitRouteIntents.map { intents in
            intents.enumerated().map { index, routeIntent -> RoutingIntent in
                switch routeExactReading(input, route: index) {
                case .exact(let model, let effort):
                    let surface = input.explicitRouteSurfaces?[index] ?? ""
                    // The local route's one row is the local model's own
                    // (`localRow`); any other id cannot run there.
                    let served = surface == "local" ? model == localWorkerModel :
                        rows.contains(where: { $0.surface == surface && $0.model == model })
                    if served {
                        routeUnavailable.append(nil)
                    } else {
                        // Why that model's own profiles were excluded, when they were.
                        let reasons = (modelReasons[model] ?? []).subtracting(RCCRuntimeContract.Exclusion.informational).sorted()
                        routeUnavailable.append(routeModelUnavailableMessage(input, surface: surface, model: model, reasons: reasons))
                    }
                    return RoutingIntent(effort: effort, exactModel: model)
                case .unresolved:
                    routeUnavailable.append(routeUnresolvedMessage(input, route: index))
                    return RoutingIntent()
                case .none:
                    routeUnavailable.append(nil)
                }
                guard let family = routeIntent.modelFamily else { return routeIntent }
                let pending = input.profiles.filter { ["codex", "claude"].contains($0.provider) &&
                    ModelTiers.isPendingRouteCore($0.model, in: input.pendingRouteCore) && RoutingIntent.model($0.model, belongsTo: family) }
                guard !pending.isEmpty else { return routeIntent }
                for profile in pending { excluded[profile.provider, default: [:]]["model_unavailable", default: 0] += 1 }
                return rows.contains { RoutingIntent.model($0.model, belongsTo: family) } ? routeIntent :
                    RoutingIntent(effort: routeIntent.effort, modelFamily: nil)
            }
        }
        // Lead decision S6-L26 (release 6b fix round 2; REVIEW-6A N5): S6-3
        // governs an explicit route test too. Its catalog is not filtered per
        // route, so the offered models a route's own family word never binds
        // travel with it (catalog `family_word_excluded_models`): every S6-3
        // legacy model of a family a route names, and every model held from
        // family words (`ModelTiers.heldFromFamilyWord`) except R9's
        // stand-in, in either pool. Core's family narrowing skips them.
        var familyWordExcluded = Set<String>()
        for family in Set((routeIntents ?? []).compactMap(\.modelFamily)) {
            for model in Set(rows.map(\.model)) where ModelTiers.legacyFromFamilyWord(model, family: family) ||
                (ModelTiers.heldFromFamilyWord(model, family: family) && !standIns.contains(model)) {
                familyWordExcluded.insert(model)
            }
        }
        if rows.isEmpty, !intent.isEmpty || v2 != nil {
            for (provider, count) in intentFiltered where count > 0 && excluded[provider]?["explicit_constraint_unavailable"] == nil {
                excluded[provider, default: [:]]["explicit_constraint_unavailable", default: 0] += count
            }
        }
        // Native inventory coverage is informational, never a dispatch hold.
        // Only a profile naming the resolved native ID covers that inventory row.
        var missingModels: [String: [String]] = [:]
        for provider in ["codex", "claude"] {
            let profiled = Set(input.profiles.filter { $0.provider == provider }.map(\.model))
            let native = provider == "codex" ? input.codexModels.map(\.slug) :
                units.filter { $0.provider == "claude" }.flatMap(\.claudeModels).map { $0.resolvedModel ?? $0.model }
            let missing = Set(input.unprofiledNativeModels[provider] ?? Array(Set(native).subtracting(profiled))).filter {
                $0.range(of: #"^[a-z0-9][a-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
            }.sorted()
            if !missing.isEmpty {
                excluded[provider, default: [:]]["unprofiled_native_model"] = missing.count
                missingModels[provider] = Array(missing.prefix(32))
            }
        }
        var exclusions: [RCCRuntimeContract.Exclusion] = []
        for provider in excluded.keys.sorted() {
            for (reason, count) in excluded[provider, default: [:]].sorted(by: { $0.key < $1.key }) {
                exclusions.append(.init(provider: provider, reason: reason, count: min(count, 10_000),
                    models: reason == "unprofiled_native_model" ? missingModels[provider] : nil,
                    pools: reason == "reference_unavailable" ? referencePools[provider] : nil))
            }
        }
        let local = localRow(input)
        guard rows.count + local.count <= maximumCandidates else { throw Failure.exceedsBound(rows.count + local.count) }
        guard !rows.isEmpty || !local.isEmpty || exclusions.contains(where: {
            !RCCRuntimeContract.Exclusion.informational.contains($0.reason)
        }) else { throw Failure.unexplainedEmptyCatalog }
        var tiers: [String: String] = [:]
        var nativeReferenceEfforts: [String: [String: String]] = [:]
        for row in rows {
            if let tier = ModelTiers.tier(of: row.model) { tiers[row.model] = tier.rawValue }
            if let ceiling = familyMaximum(row.provider, row.model) {
                nativeReferenceEfforts[row.provider, default: [:]][row.model] = ceiling
            }
        }
        return Output(candidates: rows.map(\.fields) + local, exclusions: exclusions, pools: rankings, intent: intent, intentV2: v2,
                      modelTiers: tiers, quotaScores: quotaScores, nativeReferenceEfforts: nativeReferenceEfforts,
                      explicitRouteIntents: routeIntents,
                      explicitRouteUnavailable: routeIntents == nil ? nil : routeUnavailable,
                      admission: admissionFacts(input, references: references, catalogIntentV2: .some(v2)),
                      referenceSuccession: ["codex", "claude"].compactMap { successions[$0] },
                      claudeSessionAccountID: multiClaude ? input.claudeSessionAccountID : nil,
                      referenceModels: referenceModels, familyWordExcludedModels: familyWordExcluded.sorted(),
                      modelExclusionReasons: modelReasons.mapValues { $0.sorted() })
    }

    /// Build 441 part 2: one row's estimated USD for a typical call, or null.
    // MARK: Release 7a service tiers

    /// The named Fast/Ultrafast tier (nil for none and for `default`).
    static func namedServiceTier(_ input: Input) -> String? {
        guard let tier = input.serviceTierReading, ServiceTiers.profileTierIDs.contains(tier) else { return nil }
        return tier
    }
    /// The reply-language rule of the builder's other sentences (`unresolvedIntentMessage`).
    static func serviceTierKorean(_ input: Input, outputLanguage: String = OS1Localization.outputLanguage) -> Bool {
        OS1ReplyLanguage.pick("ko", "en", language: OS1ReplyLanguage.forRequest(input.request, outputLanguage: outputLanguage)) == "ko"
    }
    /// A tier row's cost estimate: the twin's times the published multiplier (unchanged for Standard and `default`).
    static func serviceTierCost(_ cost: Any, tier: String?, model: String) -> Any {
        guard let tier, let usd = cost as? Double, let m = ServiceTiers.multiplier(tier, model: model) else { return cost }
        return (usd * m * 1_000_000).rounded() / 1_000_000
    }
    /// T7: the Ultrafast plan gate (a plan read without mismatch and listed for the model); T8: Codex advertises the
    /// tier for the model when the advertised tiers were observed.
    static func serviceTierPlanAdmits(_ input: Input, tier: String, model: String) -> Bool {
        guard let plans = ServiceTiers.tiers[tier]?.plans else { return true }
        guard let plan = input.codexQuota?.plan, plan.mismatch == nil else { return false }
        return plans[model]?.contains(plan.key) == true
    }
    static func serviceTierAdvertised(_ input: Input, tier: String, model: String) -> Bool {
        guard let advertised = input.codexServiceTiers else { return true }
        return advertised[model]?.contains(tier) == true
    }
    static func serviceTierRuns(_ input: Input, tier: String, model: String) -> Bool {
        serviceTierPlanAdmits(input, tier: tier, model: model) && serviceTierAdvertised(input, tier: tier, model: model)
    }
    /// T9, T10, T6, T7, T8 (DESIGN-7A §3.7) in that order, nil when the named tier can run on some row of the request's
    /// model constraint. The constraint is the v2 reading's (exact id, else family) or the legacy reading's.
    private static func serviceTierUnavailableMessage(_ input: Input, tier: String, v2: RCCRuntimeContract.RoutingIntentV2?,
                                                      legacy: RoutingIntent, continuation: ContinuationReading?,
                                                      outputLanguage: String = OS1Localization.outputLanguage) -> String? {
        let korean = serviceTierKorean(input, outputLanguage: outputLanguage)
        let label = ServiceTiers.tiers[tier]?.label ?? tier
        func pick(_ ko: String, _ en: String) -> String { korean ? ko : en }
        let preference = normalizedPreference(input.providerPreference)
        // T9 (and Q-C2: a named Standard too): a speed exists only for Codex.
        let speeds = tier == "default" ? pick("속도(Standard·Fast·Ultrafast) 지정은", "A named speed (Standard, Fast or Ultrafast)")
                                       : pick("Fast·Ultrafast는", "Fast and Ultrafast")
        func codexOnly(_ name: String) -> String {
            tier == "default"
                ? pick("\(speeds) Codex 모델에서만 쓸 수 있어. \(name)에서는 쓸 수 없어서 아무 모델도 실행하지 않았어.",
                       "\(speeds) exists only for Codex models. It cannot run on \(name), so no model was run.")
                : pick("\(speeds) Codex 모델에서만 쓸 수 있어. \(name)에서는 쓸 수 없어서 아무 모델도 실행하지 않았어.",
                       "\(speeds) exist only for Codex models. They cannot run on \(name), so no model was run.")
        }
        func heldTail(_ model: String) -> String {
            guard let continuation else { return "" }
            return CorrectionReading.heldClauses(model: model, effort: legacy.effort, tier: tier, input: input, korean: korean,
                remaining: continuation.freshBody(raw: input.request, speedFree: input.routingWordsInput.request),
                amendment: continuation.originalDepth != 0)
        }
        let claudeOnly = ["claude", "claude-chat"].contains(preference)
        if claudeOnly {
            let sentence = codexOnly("Claude")
            guard input.routingIntentPolicyVersion == nil, let model = legacy.exactModel,
                  CorrectionReading.isHeld(model) else { return sentence }
            let clauses = heldTail(model)
            return clauses.isEmpty ? sentence : sentence + " " + clauses
        }
        let exact = v2?.exactModel ?? legacy.exactModel
        func withHeldClauses(_ sentence: String) -> String {
            guard input.routingIntentPolicyVersion == nil, let exact, CorrectionReading.isHeld(exact) else { return sentence }
            let clauses = heldTail(exact)
            return clauses.isEmpty ? sentence : sentence + " " + clauses
        }
        let family = exact == nil ? (v2?.modelFamily ?? legacy.modelFamily) : nil
        guard exact != nil || family != nil else {
            if tier == "default" { return nil }
            // No model named: the tier runs among its own Codex rows; T7/T8 when none of them can.
            let models = Set(input.profiles.filter { $0.serviceTier == tier }.map(\.model))
            if !models.isEmpty, !models.contains(where: { serviceTierRuns(input, tier: tier, model: $0) }) {
                return serviceTierRunMessage(input, tier: tier, model: models.sorted().joined(separator: ", "), korean: korean)
            }
            return nil
        }
        func matches(_ model: String) -> Bool {
            if let exact { return model == exact }
            return family.map { RoutingIntent.model(model, belongsTo: $0) } ?? false
        }
        let named = input.profiles.filter { ["codex", "claude"].contains($0.provider) && $0.serviceTier == nil && matches($0.model) }
        let name = exact ?? family ?? ""
        if !named.isEmpty, named.allSatisfy({ $0.provider == "claude" }) { return withHeldClauses(codexOnly(name)) }
        if tier == "default" { return nil }
        let tiered = input.profiles.filter { $0.serviceTier == tier && matches($0.model) }
        if tiered.isEmpty {
            if let unpriced = ServiceTiers.tiers[tier]?.advertisedUnpriced.first(where: { matches($0) }) {
                return withHeldClauses(pick("\(unpriced)의 \(label)는 OpenAI가 사용량 배수를 공개하지 않아 OS-1이 값을 매길 수 없어서 실행하지 않았어.",
                            "OpenAI publishes no usage multiplier for \(label) on \(unpriced), so OS-1 cannot price it and did not run it."))
            }
            let list = (ServiceTiers.tiers[tier]?.multiplier.keys.sorted() ?? []).joined(separator: ", ")
            return withHeldClauses(pick("\(name)에는 \(label)가 없어서 아무 모델도 실행하지 않았어. \(label)를 쓸 수 있는 모델: \(list).",
                        "\(name) has no \(label), so no model was run. Models with \(label): \(list)."))
        }
        let models = Set(tiered.map(\.model))
        if !models.contains(where: { serviceTierRuns(input, tier: tier, model: $0) }) {
            return withHeldClauses(serviceTierRunMessage(input, tier: tier, model: models.sorted().joined(separator: ", "), korean: korean))
        }
        return nil
    }
    /// T7 (plan) before T8 (advertised).
    static func serviceTierRunMessage(_ input: Input, tier: String, model: String, korean: Bool) -> String {
        let label = ServiceTiers.tiers[tier]?.label ?? tier
        let models = model.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if models.contains(where: { !serviceTierPlanAdmits(input, tier: tier, model: $0) }) {
            // Release 7b: a plan that could not be read (no snapshot, no plan in it, or two readings that disagree) is
            // said as such, never as a plan named "unknown".
            guard let plan = input.codexQuota?.plan.flatMap({ $0.mismatch == nil ? ($0.label ?? $0.key) : nil }) else {
                return korean ? "지금 Codex 요금제를 읽지 못해서 \(model)의 \(label)를 쓸 수 있는지 확인할 수 없어. 아무 모델도 실행하지 않았어."
                              : "The Codex plan could not be read, so it is not known whether it includes \(label) for \(model). No model was run."
            }
            return korean ? "지금 Codex 요금제(\(plan))에서는 \(model)의 \(label)를 쓸 수 없어서 아무 모델도 실행하지 않았어."
                          : "The current Codex plan (\(plan)) does not include \(label) for \(model), so no model was run."
        }
        return korean ? "Codex가 지금 \(model)에 \(label)를 제공하지 않아서 아무 모델도 실행하지 않았어."
                      : "Codex does not offer \(label) for \(model) right now, so no model was run."
    }

    static func estimatedCost(_ input: Input, model: String) -> Any {
        guard let table = input.priceTable, let usd = table.callUSD(model: model), usd.isFinite, usd >= 0 else { return NSNull() }
        return (usd * 1_000_000).rounded() / 1_000_000
    }
    /// Build 441 part 2 (owner order 2026-10-27): Auto offers the local row
    /// only for very easy chat: a combined profile the local classifier read
    /// as chat, light and tool-free (`RequestProfile.answersLocally`), with
    /// no material, under the Auto preference. Core binds it as a graded
    /// route below a runnable reference, never certified.
    public static func autoLocalRowEligible(_ input: Input) -> Bool {
        guard input.explicitRouteSurfaces == nil, !input.hasMaterialRefs else { return false }
        // Release 7a: a named service tier (Standard included) is a Codex request: no local row.
        if input.serviceTierReading != nil { return false }
        if normalizedPreference(input.providerPreference) == "auto" {
            return input.requestProfile?.answersLocally == true || lawMayAnswerLocally(input)
        }
        // Round 4 of the 448 review (lead decision 4, DESIGN-6 D3): under the
        // law a provider tile is a pool filter and the local row draws no
        // pool, so it stays a candidate the law may choose (Core: first turn
        // only, with evidence or as a priced verified start).
        return input.routingLaw != nil && lawMayAnswerLocally(input)
    }
    /// Build 447 (DESIGN-8): the law may choose the local row only for a
    /// tool-free light reading; Core decides, by the node's own scope (a
    /// read-only node only). Build 448: offering the row is a capability floor,
    /// never an admission: Core admits it only by a deterministic verifier or
    /// a passed paired audit, else starts it only as a priced REVAS verified
    /// start (its answer checked by an admissible row). The owner's grant never
    /// decides it (review of 447: a write grant removed the local row and
    /// sent a read-only node to the reference): a permission sets what a row
    /// may do, never which row.
    static func lawMayAnswerLocally(_ input: Input) -> Bool {
        guard let reading = input.routingLaw?.reading else { return false }
        return reading.needsTools == "none" && reading.difficulty == "light"
    }
    /// Owner order 2026-11-05 (the objective function: quality, then quota,
    /// then latency): whether a catalog build binds without waiting for its
    /// provider probes (Codex app-server, Claude inventory, quota and sign-in
    /// reads; 13-23 s on the owner's Air, 2026-11-05, longer than the local
    /// reading itself). Only the build that took the task's first local
    /// reading (`firstReading`: the host stored it, so every later build of
    /// the task reuses it and waits for the probes), only when that reading
    /// names a zero-model family Core answers with no model at all (a
    /// self_test the 447 intent call confirmed: the ask-back; a check_in: the
    /// local check-in; the reading's intent is nothing else), and only when
    /// the local row is offered, so the catalog is never empty. Quality and
    /// quota are unchanged: when Core does not answer such a reading locally
    /// (a later turn, a quality or reference request, material), it binds a
    /// full catalog before anything is planned, the same catalog an
    /// undeferred build gives.
    public static func defersProviderProbes(_ input: Input, firstReading: Bool) -> Bool {
        guard firstReading, input.explicitRouteSurfaces == nil, !input.hasMaterialRefs,
              let intent = input.routingLaw?.reading?.intent, ["self_test", "check_in"].contains(intent) else { return false }
        return autoLocalRowEligible(input)
    }
    /// The local execution row of an explicit route test that names the local
    /// surface, or (build 441 part 2) of an Auto chat request
    /// (`autoLocalRowEligible`); empty otherwise, and when the host did not
    /// probe the model: read-only, no tools, no quota pool, transport
    /// `local`, effort none.
    /// Its identity is fixed by its configuration, so a catalog refresh before
    /// dispatch finds the same row; its availability is the probe's own
    /// result for two minutes from the probe, never assumed.
    static func localRow(_ input: Input) -> [[String: Any]] {
        guard input.explicitRouteSurfaces?.contains("local") == true || autoLocalRowEligible(input),
              let observed = input.localModel else { return [] }
        let tuple = ["local", "local", localWorkerAccount, localWorkerModel, "none", "read_only",
                     input.executorContractSHA256].joined(separator: "\n")
        let digest = RCCRuntimeContract.digest(Data(tuple.utf8))
        let at = Int64(observed.at.timeIntervalSince1970 * 1000)
        return [["id": "cfg-" + String(digest.prefix(32)), "surface": "local", "transport": "local",
                 "account_id": localWorkerAccount, "model": localWorkerModel, "effort": "none", "tools": [String](),
                 "scope": "read_only", "permission_profile": "read_only", "quota_pool": "none",
                 "allowed_paths": [String](), "configuration_sha256": digest,
                 "availability": observed.ready ? "available" : "unavailable",
                 "availability_observed_at_ms": at, "availability_valid_until_ms": at + 120_000,
                 "quota_remaining_fraction": NSNull(), "quota_observed_at_ms": NSNull(), "quota_valid_until_ms": NSNull(),
                 "quality_state": "policy_admitted",
                 "estimated_cost_units": input.priceTable == nil ? NSNull() as Any : 0.0 as Any]]
    }

    /// The exact catalog bytes `os1 rcc-catalog` prints. `exclusions` appears
    /// only when non-empty and `routing_intent` only with an explicit owner
    /// constraint. `model_tiers` (build 378) appears whenever there is a
    /// candidate, possibly empty: an empty map tells the core that no offered
    /// model has a tier, so nothing is routed by tier (a catalog without the
    /// key is an older catalog and keeps the former reference routing).
    public static func catalogData(_ output: Output, taskID: String, requestSHA256: String) throws -> Data {
        var object: [String: Any] = ["schema": 1, "task_id": taskID, "request_sha256": requestSHA256,
                                     "candidates": output.candidates]
        if let tier = output.serviceTier { object["service_tier"] = tier }
        if !output.exclusions.isEmpty {
            object["exclusions"] = try output.exclusions.map { try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode($0)) }
        }
        if let v2 = output.intentV2 {
            object["routing_intent_v2"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(v2))
        }
        if !output.intent.isEmpty {
            var constraint: [String: Any] = ["effort": output.intent.effort.map { $0 as Any } ?? NSNull(),
                                             "model_family": output.intent.modelFamily.map { $0 as Any } ?? NSNull()]
            // Lead decision S6-L27: the legacy reading's exact model, only when
            // it binds one (otherwise the two-key shape, byte for byte).
            if let exact = output.intent.exactModel { constraint["exact_model"] = exact }
            object["routing_intent"] = constraint
        }
        // A routing-intent v2 catalog always carries model_tiers (both
        // validators require it beside routing_intent_v2), even when every
        // pool is excluded. 2026-11-07: with Claude at 100% of its week and
        // Codex at 100% until its weekly reset, "슈뢰딩거 방정식 설명해봐" built
        // an empty catalog, explained by quota_zero. Without the key it failed
        // as invalidObservation (catalog_failed) instead of Core's explained
        // no_routable_candidate:quota_zero hold.
        if !output.candidates.isEmpty || output.intentV2 != nil { object["model_tiers"] = output.modelTiers }
        // Fresh catalogs attest the native ceiling separately from executable
        // rows, including named-family and fan-out routes. Older stored
        // catalogs remain valid without this optional field.
        object["native_reference_efforts"] = output.nativeReferenceEfforts
        // Lead decision S6-L20: each offering pool's reference model names
        // (possibly none), whenever a provider row is offered.
        if !output.referenceModels.isEmpty, !output.candidates.isEmpty { object["reference_models"] = output.referenceModels }
        // Stage 5: the Claude session's owning account (multi-account only).
        if let owner = output.claudeSessionAccountID, !output.candidates.isEmpty { object["claude_session_account_id"] = owner }
        // R9: present only while a pool's reference is delisted and a declared
        // successor stands in (Core keys on this field, never on row absence).
        if !output.referenceSuccession.isEmpty {
            object["reference_succession"] = output.referenceSuccession.map {
                ["pool": $0.pool, "outgoing": $0.outgoing, "successor": $0.successor, "reason": "delisted"]
            }
        }
        // Build 378, both optional: per-model pool scores (known quota only),
        // and an explicit route test's own per-route words (only when some
        // route carries one; aligned with the original route list).
        if !output.candidates.isEmpty, !output.quotaScores.isEmpty { object["quota_scores"] = output.quotaScores }
        // Lead decision S6-L42 (release 6b fix round 3): a route that names an
        // exact model carries it (`exact_model`), and a route the host states
        // unavailable its sentence (`unavailable`); a route with neither keeps
        // the two-key shape (or null), byte for byte. An empty catalog carries
        // none, as before: Core holds it at bind with its exclusion reasons.
        let routeSentences = output.explicitRouteUnavailable ?? []
        func sentenceOf(_ index: Int) -> String? { routeSentences.indices.contains(index) ? routeSentences[index] : nil }
        if !output.candidates.isEmpty, let intents = output.explicitRouteIntents,
           intents.contains(where: { !$0.isEmpty }) || routeSentences.contains(where: { $0 != nil }) {
            object["explicit_route_intents"] = intents.enumerated().map { index, intent -> Any in
                let sentence = sentenceOf(index)
                if intent.isEmpty && sentence == nil { return NSNull() }
                var words: [String: Any] = ["effort": intent.effort.map { $0 as Any } ?? NSNull(),
                                            "model_family": intent.modelFamily.map { $0 as Any } ?? NSNull()]
                if let exact = intent.exactModel { words["exact_model"] = exact }
                if let sentence { words["unavailable"] = sentence }
                return words
            }
            // Lead decision S6-L26: beside the routes' own words only.
            if !output.familyWordExcludedModels.isEmpty { object["family_word_excluded_models"] = output.familyWordExcludedModels }
        }
        // Build 407, all optional: the admission facts always together, a
        // contract/certificate/pin only when one exists for this request.
        if let facts = output.admission {
            object["owner_scope"] = facts.ownerScope.rawValue
            object["chat_lane_eligible"] = facts.chatLaneEligible
            object["request_class"] = facts.requestClass.rawValue
            if let contract = facts.taskContract {
                object["task_contract"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(contract))
            }
            if let certificate = facts.classCertificate {
                object["class_certificates"] = [facts.requestClass.rawValue:
                    try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(certificate))]
            }
            if let pin = facts.classProviderPin { object["class_provider_pins"] = [facts.requestClass.rawValue: pin] }
            // Build 441, optional: the host's request profile, beside the
            // facts only (Core's graded admission reads it; never a certificate).
            if let profile = facts.requestProfile {
                object["request_profile"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(profile))
                // Build 442, optional, beside the profile only.
                if let routes = facts.capabilityRoutes {
                    object["capability_routes"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(routes))
                }
            }
            // Build 447, optional, beside the facts only.
            if let law = facts.routingLaw {
                object["routing_law"] = try JSONSerialization.jsonObject(with: RCCRuntimeContract.encode(law))
            }
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
