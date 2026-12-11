import CryptoKit
import Foundation

/// The wire boundary of the ONE OpenClaw-owned task loop. These values carry
/// facts and proposals; they do not choose models, grant authority, or certify
/// quality. An adapter cannot silently create another plan/retry/fallback.
public enum RCCRuntimeContract {
    public static let schema = 1
    public static let maximumWireBytes = 8_388_608
    public static let maximumNodes = 64
    /// The one typed execution-record reason that lets Core move a node to
    /// another pool after the backend process started: the provider's own
    /// stream proved a quota rejection before any work, on a read-only attempt
    /// with an unchanged workspace. Valid only on that no-effect report; on a
    /// workspace_write record (Part W, stage 5 fix round 1) only with the
    /// host's workspace attestation (`ExecutionRecord.writeRefusal`).
    public static let providerQuotaRejectedBeforeExecution = "provider_quota_rejected_before_execution"
    /// Stage 5 fix round 1 (F4): before any launch the adapter found the bound
    /// row's account is no longer a dispatch account (signed out, forgotten, or
    /// not among the dispatched accounts). Nothing ran, in either scope. Valid
    /// only on a not-dispatched, no-effect report with a receipt.
    public static let nativeAccountUnavailable = "native_account_unavailable"
    /// Release 8a item I (LEAD-DECISIONS-6 S6-L37, stage 8): OS-1's own pin
    /// guard refused the dispatched Claude CLI row before any launch: no pinned
    /// CLI may run, or the row's binary is not in the current verification
    /// (`claudeDispatchRefusal`; the adapter's own check at its start). Nothing
    /// ran. Valid only on a not-dispatched, no-effect report with a receipt,
    /// nothing staged, on a Claude CLI row. No model receipt and no cooldown is
    /// written for it; Core re-resolves the node once against a refreshed catalog.
    public static let nativeClaudePinRefused = "native_claude_pin_refused"
    /// Stage 6b (STAGE6-PLAN S6-10): the provider refused the dispatched
    /// Claude MODEL before any model or tool work, in its own words (one of
    /// the Claude Code error reference's "Request errors",
    /// `BackendRecovery.claudeModelRefusal`; `ExecutionStream`'s stream proof).
    /// Like a quota refusal before execution: valid only on a not-dispatched,
    /// no-effect report with a receipt, and on a workspace_write record only
    /// with the host's workspace attestation (`ExecutionRecord.writeRefusal`).
    /// The adapter also writes the account-keyed receipt
    /// (`ClaudeModelUnavailable`) that makes the next catalog exclude that row
    /// as `model_unavailable`; Core re-resolves the node.
    public static let nativeModelUnavailable = "native_model_unavailable"
    /// The routing server refused to authorize this exact (provider, model,
    /// effort) before any ticket, lease or backend process existed (its opaque
    /// HTTP 400 from /v1/execution-authorizations). Nothing ran, in either
    /// scope. A client whose signed profiles are newer than the server's
    /// policy meets it for every newly added tuple (review 2026-10-15: build
    /// 383 against the 78-profile bundle). Valid only on a not-dispatched,
    /// no-effect report with a receipt.
    public static let nativeAuthorizationRefused = "native_authorization_refused"
    public enum Rejection: String, Error, Sendable {
        case invalidSchema, invalidIdentity, invalidHash, invalidInput, unsupportedField
        case invalidConfiguration, invalidObservation, invalidPlan, configurationMismatch
        case invalidExecutionRecord, invalidSnapshot, unsupportedBilling, oversized
    }
    public enum Mode: String, Codable, Sendable { case auto, explicitRoutingTest = "explicit_routing_test" }
    public enum Surface: String, Codable, Sendable {
        case chatgpt, codex, claude, local
        case gptChat = "gpt-chat", claudeChat = "claude-chat"
    }
    public enum Transport: String, Codable, Sendable {
        case local, codexAppServer = "codex_app_server", claudeCLI = "claude_cli"
        case chatGPTService = "chatgpt_service", claudeService = "claude_service"
    }
    public enum Effort: String, Codable, Sendable { case none, minimal, low, medium, high, xhigh, max, ultra, ultracode }
    public enum Scope: String, Codable, Sendable { case readOnly = "read_only", workspaceWrite = "workspace_write" }
    public enum QuotaPool: String, Codable, Sendable {
        case none, unknown, openAICodex = "openai_codex", openAIChat = "openai_chat", anthropicShared = "anthropic_shared"
    }
    /// Stage 5 (two Claude accounts as separate pools): a row's `quota_pool`
    /// on the wire. The family alone (one dispatch account), or the instance
    /// `<family>@<account_id>` when more than one account of the family is
    /// dispatchable. Plan, windows, price and leases follow the instance;
    /// law-table data stays keyed by the family (`QuotaPool`).
    public struct PoolField: Codable, Equatable, Sendable {
        public var family: QuotaPool
        public var account: String?
        public init(_ family: QuotaPool, account: String? = nil) { self.family = family; self.account = account }
        public init?(wire: String) {
            guard let at = wire.firstIndex(of: "@") else {
                guard let family = QuotaPool(rawValue: wire) else { return nil }
                self.init(family); return
            }
            let account = String(wire[wire.index(after: at)...])
            guard let family = QuotaPool(rawValue: String(wire[..<at])), RCCRuntimeContract.instanceFamilies.contains(family),
                  RCCRuntimeContract.validPoolAccount(account) else { return nil }
            self.init(family, account: account)
        }
        public var wire: String { account.map { family.rawValue + "@" + $0 } ?? family.rawValue }
        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            guard let value = PoolField(wire: try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid quota pool")
            }
            self = value
        }
        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer(); try container.encode(wire)
        }
    }
    /// The families a pool instance may name (Core `CAPABILITY_POOLS`).
    public static let instanceFamilies: Set<QuotaPool> = [.openAICodex, .anthropicShared]
    /// A pool instance's account: an OS-1 account id (a UUID or `<provider>.default`).
    public static func validPoolAccount(_ account: String) -> Bool {
        account.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\\z", options: .regularExpression) != nil
    }
    public enum Availability: String, Codable, Sendable { case available, unavailable, unknown }
    public enum QualityState: String, Codable, Sendable {
        case unverified, mismatch, policyAdmitted = "policy_admitted", exactDomainVerified = "exact_domain_verified"
        case referenceEquivalent = "reference_equivalent", referenceAbove = "reference_above"
    }
    public enum Kind: String, Codable, Sendable { case agent, deterministic }
    public enum ExecutionStatus: String, Codable, Sendable { case succeeded, failed, effectsUncertain = "effects_uncertain" }
    public enum DispatchStage: String, Codable, Sendable { case notDispatched = "not_dispatched", dispatched, unknown }
    public enum SideEffects: String, Codable, Sendable { case none, possible, confirmed }
    public enum TaskQuality: String, Codable, Sendable { case unverified, executionOnly = "execution_only", taskVerified = "task_verified", failed }
    public enum Parity: String, Codable, Sendable {
        case unverified, mismatch, referenceEquivalent = "reference_equivalent", referenceAbove = "reference_above"
    }
    public enum State: String, Codable, Sendable {
        case queued, planning, running, waiting, cancelling, cancelled, completed, failed, held
        case returnedUnverified = "returned_unverified"
        case effectsUncertain = "effects_uncertain"
        case awaitingInstall = "awaiting_install"
    }
    public enum ChildState: String, Codable, Sendable {
        case pending, ready, queued, running, waiting, succeeded, completed, failed, cancelled, held
        case effectsUncertain = "effects_uncertain"
    }
    public enum EventType: String, Codable, Sendable {
        case accepted, planning, planRecorded = "plan_recorded", nodeStarted = "node_started"
        case nodeProgress = "node_progress", nodeReturned = "node_returned", nodeHeld = "node_held"
        case retryPlanned = "retry_planned", cancelRequested = "cancel_requested", cancelled
        case completed, failed, held, snapshot
    }
    public struct Budget: Codable, Equatable, Sendable {
        public var maxAttempts: Int
        public var maxParallel: Int
        public var maxCostUnits: Double?
        public var maxDurationMS: Int64
        public var maxNativeDispatches: Int?
        public var forbidModelGeneration: Bool?
        public init(maxAttempts: Int, maxParallel: Int, maxCostUnits: Double?, maxDurationMS: Int64, maxNativeDispatches: Int? = nil, forbidModelGeneration: Bool? = nil) {
            self.maxAttempts = maxAttempts; self.maxParallel = maxParallel
            self.maxCostUnits = maxCostUnits; self.maxDurationMS = maxDurationMS; self.maxNativeDispatches = maxNativeDispatches
            self.forbidModelGeneration = forbidModelGeneration
        }
        enum CodingKeys: String, CodingKey {
            case maxAttempts = "max_attempts", maxParallel = "max_parallel"
            case maxCostUnits = "max_cost_units", maxDurationMS = "max_duration_ms", maxNativeDispatches = "max_native_dispatches", forbidModelGeneration = "forbid_model_generation"
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            maxAttempts = try c.decode(Int.self, forKey: .maxAttempts)
            maxParallel = try c.decode(Int.self, forKey: .maxParallel)
            maxCostUnits = try c.decodeIfPresent(Double.self, forKey: .maxCostUnits)
            maxDurationMS = try c.decode(Int64.self, forKey: .maxDurationMS)
            maxNativeDispatches = try c.decodeIfPresent(Int.self, forKey: .maxNativeDispatches)
            // Present null/numbers/strings are not an explicit boolean policy.
            forbidModelGeneration = c.contains(.forbidModelGeneration)
                ? try c.decode(Bool.self, forKey: .forbidModelGeneration) : nil
        }
    }
    public struct Policy: Codable, Equatable, Sendable {
        public var sourceSHA256: String
        public var projectionSHA256: String
        public var text: String
        public init(sourceSHA256: String, projectionSHA256: String, text: String) {
            self.sourceSHA256 = sourceSHA256; self.projectionSHA256 = projectionSHA256; self.text = text
        }
        enum CodingKeys: String, CodingKey { case sourceSHA256 = "source_sha256", projectionSHA256 = "projection_sha256", text }
    }
    /// A host-parsed explicit user target, never a model-authored route alias.
    /// Ordinary ChatGPT is .chatgpt, not the Codex-funded .gptChat lane.
    public struct ExplicitRoute: Codable, Equatable, Sendable {
        public var surface: Surface
        public var instruction: String
        public init(surface: Surface, instruction: String) { self.surface = surface; self.instruction = instruction }
    }
    /// The owner's capacity mix per subscription pool, 0...100 each. It is a
    /// routing input, never quota evidence: 0 removes the pool unless the
    /// owner explicitly named that provider's surface. Absent means 100/100,
    /// and an absent key keeps older host fingerprints byte-identical.
    public struct CapacityPlan: Codable, Equatable, Sendable {
        public var codex: Int
        public var claude: Int
        public init(codex: Int, claude: Int) { self.codex = codex; self.claude = claude }
        public var isValid: Bool { (0...100).contains(codex) && (0...100).contains(claude) && codex + claude > 0 }
    }
    public struct HostContext: Codable, Equatable, Sendable {
        public var workspace: String
        public var context: String?
        public var providerPreference: String
        public var codexSessionID: String?
        public var claudeSessionID: String?
        public var requireReadOnly: Bool
        public var ownerPolicy: OwnerPolicySnapshot?
        public var explicitRoutes: [ExplicitRoute]?
        public var conversationID: String?
        public var submissionID: String?
        public var capacityPlan: CapacityPlan?
        /// Route-all only (true or absent): Core runs every explicit route
        /// with a runnable row and skips the others with their reason, never
        /// holding the set for one surface. Absent: every named route is needed.
        public var explicitRoutesBestEffort: Bool?
        public init(workspace: String, context: String?, providerPreference: String, codexSessionID: String?,
                    claudeSessionID: String?, requireReadOnly: Bool, ownerPolicy: OwnerPolicySnapshot?,
                    explicitRoutes: [ExplicitRoute]? = nil, conversationID: String? = nil, submissionID: String? = nil,
                    capacityPlan: CapacityPlan? = nil, explicitRoutesBestEffort: Bool? = nil) {
            self.workspace = workspace; self.context = context; self.providerPreference = providerPreference
            self.codexSessionID = codexSessionID; self.claudeSessionID = claudeSessionID
            self.requireReadOnly = requireReadOnly; self.ownerPolicy = ownerPolicy
            self.explicitRoutes = explicitRoutes
            self.conversationID = conversationID; self.submissionID = submissionID
            self.capacityPlan = capacityPlan
            self.explicitRoutesBestEffort = explicitRoutesBestEffort
        }
        enum CodingKeys: String, CodingKey {
            case workspace, context, providerPreference = "provider_preference", codexSessionID = "codex_session_id"
            case claudeSessionID = "claude_session_id", requireReadOnly = "require_read_only", ownerPolicy = "owner_policy"
            case explicitRoutes = "explicit_routes"
            case conversationID = "conversation_id", submissionID = "submission_id"
            case capacityPlan = "capacity_plan"
            case explicitRoutesBestEffort = "explicit_routes_best_effort"
        }
    }
    /// A Core-admitted, read-only routing derivation. It preserves the original
    /// host identity, and native readers independently compile the same proposal.
    /// A hash is an integrity binding, never authority to invent recipients.
    public struct CoreRouting: Codable, Equatable, Sendable {
        public var schema: Int = 1
        public var originalSourceFingerprint: String
        public var originalMode: Mode
        public var originalProviderPreference: String
        public var originalRequireReadOnly: Bool
        public var resolutionSHA256: String
        public var modelAnswer: String?
        public init(originalSourceFingerprint: String, originalMode: Mode,
                    originalProviderPreference: String, originalRequireReadOnly: Bool,
                    resolutionSHA256: String, modelAnswer: String? = nil) {
            self.originalSourceFingerprint = originalSourceFingerprint; self.originalMode = originalMode
            self.originalProviderPreference = originalProviderPreference; self.originalRequireReadOnly = originalRequireReadOnly
            self.resolutionSHA256 = resolutionSHA256; self.modelAnswer = modelAnswer
        }
        enum CodingKeys: String, CodingKey {
            case schema, originalSourceFingerprint = "original_source_fingerprint", originalMode = "original_mode"
            case originalProviderPreference = "original_provider_preference", originalRequireReadOnly = "original_require_read_only"
            case resolutionSHA256 = "resolution_sha256", modelAnswer = "model_answer"
        }
    }
    public struct Request: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var request: String
        public var requestSHA256: String
        public var objective: String
        public var policySHA256: String
        public var sourceFingerprint: String
        public var mode: Mode
        public var materialRefs: [String]
        public var budget: Budget
        /// Host-preserved source context, not permission to scan arbitrary HOME.
        public var context: String?
        public var workspace: String?
        public var nativeSessions: [String: String]?
        public var providerPreference: String?
        public var policy: Policy?
        public var hostContext: HostContext?
        public var coreRouting: CoreRouting?
        /// Explicit host migration marker, separate from unchanged original request bytes.
        public var routingIntentPolicyVersion: String?
        /// K12: the result contract this host reads (nil = 1). Only a v2
        /// task's partial outcome is typed (Result.partial). Part of Core's
        /// submit fingerprint: never re-send a task ID under another version.
        public var resultContractVersion: Int?
        public init(schema: Int = 1, taskID: String, request: String, requestSHA256: String, objective: String,
                    policySHA256: String, sourceFingerprint: String, mode: Mode, materialRefs: [String], budget: Budget,
                    context: String? = nil, workspace: String? = nil, nativeSessions: [String: String]? = nil,
                    providerPreference: String? = nil, policy: Policy? = nil, hostContext: HostContext? = nil,
                    coreRouting: CoreRouting? = nil, routingIntentPolicyVersion: String? = nil,
                    resultContractVersion: Int? = nil) {
            self.schema = schema; self.taskID = taskID; self.request = request; self.requestSHA256 = requestSHA256
            self.objective = objective; self.policySHA256 = policySHA256; self.sourceFingerprint = sourceFingerprint
            self.mode = mode; self.materialRefs = materialRefs; self.budget = budget; self.context = context
            self.workspace = workspace; self.nativeSessions = nativeSessions; self.providerPreference = providerPreference; self.policy = policy
            self.hostContext = hostContext; self.coreRouting = coreRouting
            self.routingIntentPolicyVersion = routingIntentPolicyVersion
            self.resultContractVersion = resultContractVersion
        }
        enum CodingKeys: String, CodingKey {
            case schema, request, objective, mode, budget, context, workspace, policy
            case taskID = "task_id", requestSHA256 = "request_sha256", policySHA256 = "policy_sha256"
            case sourceFingerprint = "source_fingerprint", materialRefs = "material_refs", nativeSessions = "native_sessions"
            case providerPreference = "provider_preference"
            case hostContext = "host_context", coreRouting = "core_routing"
            case routingIntentPolicyVersion = "routing_intent_policy_version"
            case resultContractVersion = "result_contract_version"
        }
    }
    public struct ExactConfig: Codable, Equatable, Sendable {
        public var surface: Surface
        public var transport: Transport
        public var accountID: String
        public var model: String
        public var effort: Effort
        public var tools: [String]
        public var scope: Scope
        public var permissionProfile: Scope
        /// Stage 5: the wire value (family, or `family@account`).
        public var quotaPoolField: PoolField
        public var quotaPool: QuotaPool { get { quotaPoolField.family } set { quotaPoolField.family = newValue } }
        /// Stage 5: the account of a pool instance; nil for the family alone.
        public var quotaPoolAccount: String? { get { quotaPoolField.account } set { quotaPoolField.account = newValue } }
        public var allowedPaths: [String]
        public var configurationSHA256: String
        public init(surface: Surface, transport: Transport, accountID: String, model: String, effort: Effort,
                    tools: [String], scope: Scope, permissionProfile: Scope, quotaPool: QuotaPool, quotaPoolAccount: String? = nil,
                    allowedPaths: [String], configurationSHA256: String) {
            self.surface = surface; self.transport = transport; self.accountID = accountID; self.model = model
            self.effort = effort; self.tools = tools; self.scope = scope; self.permissionProfile = permissionProfile
            self.quotaPoolField = PoolField(quotaPool, account: quotaPoolAccount)
            self.allowedPaths = allowedPaths; self.configurationSHA256 = configurationSHA256
        }
        enum CodingKeys: String, CodingKey {
            case surface, transport, model, effort, tools, scope
            case accountID = "account_id", permissionProfile = "permission_profile", quotaPoolField = "quota_pool"
            case allowedPaths = "allowed_paths", configurationSHA256 = "configuration_sha256"
        }
    }
    /// Original model-applicable observation, never the discounted build-time
    /// value. Core re-evaluates the host's exact 120/600-second policy at bind.
    public struct QuotaEvidence: Codable, Equatable, Sendable {
        public var observedAtMS: Int64
        public var observedRemainingFraction: Double
        public var freshUntilMS: Int64
        public var retentionUntilMS: Int64
        public var resetAtMS: Int64?
        public var capacityFraction: Double? = nil
        public var limitingResetAtMS: Int64? = nil
        enum CodingKeys: String, CodingKey {
            case observedAtMS = "observed_at_ms", observedRemainingFraction = "observed_remaining_fraction"
            case freshUntilMS = "fresh_until_ms", retentionUntilMS = "retention_until_ms", resetAtMS = "reset_at_ms"
            case capacityFraction = "capacity_fraction", limitingResetAtMS = "limiting_reset_at_ms"
        }
    }
    /// Flat descriptor mirrors the core catalog. Unknown quota/cost are null;
    /// neither unknown nor a product label implies a free execution resource.
    public struct Candidate: Codable, Equatable, Sendable {
        public var id: String
        public var surface: Surface
        public var transport: Transport
        public var accountID: String
        public var model: String
        public var effort: Effort
        public var tools: [String]
        public var scope: Scope
        public var permissionProfile: Scope
        public var quotaPoolField: PoolField
        public var quotaPool: QuotaPool { get { quotaPoolField.family } set { quotaPoolField.family = newValue } }
        public var quotaPoolAccount: String? { get { quotaPoolField.account } set { quotaPoolField.account = newValue } }
        /// Stage 5: `pool_family`, present on a pool instance's rows only.
        public var poolFamily: QuotaPool? = nil
        public var quotaRemainingFraction: Double?
        public var quotaObservedAtMS: Int64?
        public var quotaEvidence: QuotaEvidence? = nil
        public var quotaValidUntilMS: Int64?
        public var qualityState: QualityState
        public var configurationSHA256: String
        public var allowedPaths: [String]
        public var estimatedCostUnits: Double?
        /// Release 7a: the row's Codex service tier ("default" | "priority" | "ultrafast"); absent when none is named.
        public var serviceTier: String? = nil
        public var availability: Availability
        public var availabilityObservedAtMS: Int64?
        public var availabilityValidUntilMS: Int64?
        public init(id: String, config: ExactConfig, quotaRemainingFraction: Double?, quotaObservedAtMS: Int64?,
                    quotaValidUntilMS: Int64?, qualityState: QualityState, estimatedCostUnits: Double?,
                    availability: Availability, availabilityObservedAtMS: Int64?, availabilityValidUntilMS: Int64?) {
            self.id = id; self.surface = config.surface; self.transport = config.transport; self.accountID = config.accountID
            self.model = config.model; self.effort = config.effort; self.tools = config.tools; self.scope = config.scope
            self.permissionProfile = config.permissionProfile; self.quotaPoolField = config.quotaPoolField
            self.poolFamily = config.quotaPoolAccount == nil ? nil : config.quotaPool
            self.configurationSHA256 = config.configurationSHA256; self.allowedPaths = config.allowedPaths
            self.quotaRemainingFraction = quotaRemainingFraction; self.quotaObservedAtMS = quotaObservedAtMS
            self.quotaValidUntilMS = quotaValidUntilMS; self.qualityState = qualityState; self.estimatedCostUnits = estimatedCostUnits
            self.availability = availability; self.availabilityObservedAtMS = availabilityObservedAtMS
            self.availabilityValidUntilMS = availabilityValidUntilMS
        }
        public var exactConfig: ExactConfig {
            .init(surface: surface, transport: transport, accountID: accountID, model: model, effort: effort,
                  tools: tools, scope: scope, permissionProfile: permissionProfile, quotaPool: quotaPool,
                  quotaPoolAccount: quotaPoolAccount, allowedPaths: allowedPaths, configurationSHA256: configurationSHA256)
        }
        enum CodingKeys: String, CodingKey {
            case id, surface, transport, model, effort, tools, scope, availability
            case accountID = "account_id", permissionProfile = "permission_profile", quotaPoolField = "quota_pool"
            case poolFamily = "pool_family"
            case quotaRemainingFraction = "quota_remaining_fraction", quotaObservedAtMS = "quota_observed_at_ms"
            case quotaEvidence = "quota_evidence"
            case quotaValidUntilMS = "quota_valid_until_ms", qualityState = "quality_state"
            case configurationSHA256 = "configuration_sha256", allowedPaths = "allowed_paths", estimatedCostUnits = "estimated_cost_units"
            case serviceTier = "service_tier"
            case availabilityObservedAtMS = "availability_observed_at_ms", availabilityValidUntilMS = "availability_valid_until_ms"
        }
    }
    /// Why configured profiles produced no candidate, counted per provider.
    /// Evidence for an explicit hold, never a routing proposal or quota claim.
    /// An `informational` reason (K14 `unclassified_model`: the pool offers a
    /// model OS-1 cannot classify) explains no hold: it never stands for an
    /// empty catalog and needs an offered tier-less row of its provider.
    public struct Exclusion: Codable, Equatable, Sendable {
        public static let reasons: Set<String> = ["signed_out", "non_subscription", "model_unavailable", "quota_zero",
            "capacity_zero", "codex_hidden", "effort_requires_explicit_request", "explicit_constraint_unavailable",
            "chat_gate_refused", "gpt_dropped", "quota_backoff", "reference_unavailable", "unclassified_model", "unprofiled_native_model", "quota_evidence_expired",
            // Owner order 2026-11-05: a build that bound without its provider
            // probes (RCCNativeCatalogBuilder.defersProviderProbes); Core binds
            // a full catalog before planning anything but a local answer.
            "probes_deferred",
            // Lead decision S6-L33 (release 6b fix round 2): every Claude profile
            // while the Claude CLI pins do not verify (Claude is not run).
            "claude_pins_unverified",
            // Lead decision S6-L52 (fix round 3): every Claude profile while the
            // pin verification has no result yet (never the failed-pin reason).
            "claude_pins_verifying"]
        public static let informational: Set<String> = ["unclassified_model", "unprofiled_native_model"]
        public static let providers: Set<String> = ["codex", "claude"]
        public var provider: String
        public var reason: String
        public var count: Int
        public var models: [String]? = nil
        /// Stage 5: the pool instances a `reference_unavailable` holds, when
        /// only some of the provider's dispatch accounts lack their reference
        /// (absent = every pool of the provider).
        public var pools: [String]? = nil
        public init(provider: String, reason: String, count: Int, models: [String]? = nil, pools: [String]? = nil) {
            self.provider = provider; self.reason = reason; self.count = count; self.models = models; self.pools = pools
        }
    }
    /// The owner's explicit routing constraint (`RoutingIntent`) the native
    /// builder already applied to the rows. Optional on the catalog: absent
    /// without a constraint and in older catalogs. Both keys are always
    /// written (null when unset), the shape the JS core checks exactly.
    public struct RoutingIntentConstraint: Codable, Equatable, Sendable {
        public static let efforts: Set<String> = ["low", "medium", "high", "xhigh", "max", "ultra"]
        public var effort: String?
        public var modelFamily: String?
        /// Lead decision S6-L27 (release 6b fix round 2): the exact model the
        /// legacy reading binds; written only when set (with a nil family).
        /// Lead decision S6-L42 (fix round 3): also the exact model one route
        /// of an explicit route test names (`explicit_route_intents`).
        public var exactModel: String? = nil
        /// Lead decision S6-L42 (release 6b fix round 3), a route's own words
        /// only (`explicit_route_intents`, never `routing_intent`): the
        /// host's owner-facing sentence for a route it states unavailable:
        /// the route names an exact model no row of its surface serves
        /// (beside `exactModel`), or its text cannot be read as v2 reads it
        /// (alone). Core takes such a route out through the route test's
        /// unavailable path with this sentence. Written only when set.
        public var unavailable: String? = nil
        public init(effort: String?, modelFamily: String?, exactModel: String? = nil, unavailable: String? = nil) {
            self.effort = effort; self.modelFamily = modelFamily; self.exactModel = exactModel
            self.unavailable = unavailable
        }
        enum CodingKeys: String, CodingKey { case effort, modelFamily = "model_family", exactModel = "exact_model", unavailable }
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(effort, forKey: .effort)
            try container.encode(modelFamily, forKey: .modelFamily)
            try container.encodeIfPresent(exactModel, forKey: .exactModel)
            try container.encodeIfPresent(unavailable, forKey: .unavailable)
        }
        /// S6-L42: the largest route sentence (UTF-8 bytes); one line.
        public static let maximumUnavailableBytes = 512
    }
    /// R10 v2 is a host-opted semantic contract, not an admission certificate.
    /// Empty allowedSurfaces means no additional surface constraint.
    public struct RoutingIntentV2: Codable, Equatable, Sendable {
        public static let version = "r10_joint_selection_v2"
        public var version: String = Self.version
        public var allowedSurfaces: [String] = []
        public var exactModel: String? = nil
        public var modelFamily: String? = nil
        public var effort: String? = nil
        public var requireNativeCeiling = false
        public var qualityTarget: String? = nil
        public var state = "resolved"
        public init() {}
        public var valid: Bool {
            version == Self.version && ["resolved", "unresolved"].contains(state) &&
            allowedSurfaces.count <= 3 && Set(allowedSurfaces).count == allowedSurfaces.count &&
            Set(allowedSurfaces).isSubset(of: ["codex", "claude", "claude-chat"]) &&
            (exactModel.map { !$0.isEmpty && $0.utf8.count <= 256 && !$0.contains("\0") } ?? true) &&
            (modelFamily.map { RoutingIntent.families.contains($0) } ?? true) &&
            !(exactModel != nil && modelFamily != nil) &&
            (effort.map { Effort(rawValue: $0) != nil } ?? true) &&
            !(requireNativeCeiling && effort != nil) &&
            (qualityTarget == nil || qualityTarget == "current_host_reference")
        }
        /// Release 9a: the routing law runs inside these words (Core `lawOwnerScope`): a resolved reading that names
        /// a provider, a family or exact model, or an effort, without a quality target, the native ceiling, or a
        /// model together with an effort (those keep the explicit path).
        public var lawOwnerScope: Bool {
            state == "resolved" && qualityTarget == nil && !requireNativeCeiling &&
                (!allowedSurfaces.isEmpty || exactModel != nil || modelFamily != nil || effort != nil) &&
                !((exactModel != nil || modelFamily != nil) && effort != nil)
        }
        enum CodingKeys: String, CodingKey {
            case version, effort, state
            case allowedSurfaces = "allowed_surfaces", exactModel = "exact_model", modelFamily = "model_family"
            case requireNativeCeiling = "require_native_ceiling", qualityTarget = "quality_target"
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard [CodingKeys.version, .allowedSurfaces, .exactModel, .modelFamily, .effort,
                   .requireNativeCeiling, .qualityTarget, .state].allSatisfy(c.contains)
            else { throw Rejection.invalidObservation }
            version = try c.decode(String.self, forKey: .version)
            allowedSurfaces = try c.decode([String].self, forKey: .allowedSurfaces)
            exactModel = try c.decodeIfPresent(String.self, forKey: .exactModel)
            modelFamily = try c.decodeIfPresent(String.self, forKey: .modelFamily)
            effort = try c.decodeIfPresent(String.self, forKey: .effort)
            requireNativeCeiling = try c.decode(Bool.self, forKey: .requireNativeCeiling)
            qualityTarget = try c.decodeIfPresent(String.self, forKey: .qualityTarget)
            state = try c.decode(String.self, forKey: .state)
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(version, forKey: .version); try c.encode(state, forKey: .state)
            try c.encode(allowedSurfaces, forKey: .allowedSurfaces)
            try c.encode(exactModel, forKey: .exactModel); try c.encode(modelFamily, forKey: .modelFamily)
            try c.encode(effort, forKey: .effort); try c.encode(requireNativeCeiling, forKey: .requireNativeCeiling)
            try c.encode(qualityTarget, forKey: .qualityTarget)
        }
    }
    /// Build 407 (R0/R2/R11): the host's deterministic class of a request,
    /// computed from host predicates only (`RCCNativeCatalogBuilder.requestClass`),
    /// never from a model. It keys the signed class table.
    public enum RequestClass: String, Codable, Sendable, CaseIterable {
        case chatExplanatory = "chat_explanatory", textOperation = "text_operation"
        case readonlyLookup = "readonly_lookup", readonlyMaterial = "readonly_material"
        case writer, explicitRoute = "explicit_route"
        /// A class certificate may lower only read-only work (R0(c); writers
        /// never go below the reference in v1, R5). Owner words own explicit routes.
        public var certifiable: Bool { ![.writer, .explicitRoute].contains(self) }
    }
    /// Build 407 (R0(c)): one signed class certificate from a frozen offline
    /// measurement. The tuple is the certified (provider, model, effort);
    /// `format_check` names the per-answer check Core runs before adoption.
    /// Build 442 (owner order 2026-10-27, DESIGN-3): one domain's capability-
    /// qualified (model, effort) rows per quota pool, copied from the compiled
    /// `ModelCapabilityTable` in its order (price, then lower effort). A routing
    /// fact for Core's deep nodes, never a certificate: first-party benchmarks
    /// show each row at or above its pool's reference at tolerance 0, so Core
    /// may bind it in that reference's place; the answer stays unverified. It
    /// travels only beside the admission facts and a request profile whose
    /// local-classifier `domain` is this `category`.
    ///
    /// Schema 2 (DESIGN-4, 2026-10-28): the host's misread-robust choice.
    /// `pools` lists only the rows the choice allows; `broad` the table's rows
    /// that qualify in every non-writing category (safe under any non-writing
    /// misread); `choice` is `broad` (only those), `narrow_corroborated` (the
    /// domain's full list: the deterministic markers or a coding rail agree
    /// with the reading, `marker` names which) or `writing_deliverable` (the
    /// writing list, for a write task or a requested document). `category` is
    /// the profile's domain, or `broad` when the domain is unknown (a keyword
    /// profile, a `general` reading, or a model not qualified to read one) or
    /// a writing reading asks for no deliverable (the broad rows are not
    /// qualified for writing).
    /// `references` (§8) is the table's reference model per pool and
    /// `price_basis` its price table with the active and compiled ones: Core
    /// binds a pool's row only beside that pool's live reference and only on a
    /// table whose price basis is the active or the compiled price table.
    /// Build 447 (DESIGN-8, owner-approved direction 2026-10-29): the routing
    /// law's switch and the LOCAL reading it routes on (the raw enums, never
    /// the keyword profile: keywords set permissions, not the model). Present
    /// only under `routing_policy=law_447` (`RoutingLaw.policy`), beside the
    /// admission facts; absent, Core keeps build 446's routes (the rollback).
    /// `table_sha256` is the compiled law table the host was built against
    /// (`RoutingLaw.tableSHA256`): Core runs the law only on the same pin.
    public struct RoutingLaw: Codable, Equatable, Sendable {
        public struct Reading: Codable, Equatable, Sendable {
            public var taskType: String
            public var difficulty: String
            public var needsTools: String
            public var domain: String
            /// The intent call's reading (`self_test` / `check_in` / `other`;
            /// owner order 2026-11-04: check_in, a bare liveness check, from the
            /// check-in call only), nil when not read.
            public var intent: String?
            /// Review of 449: the skills call's reading (DESIGN-9 section 4.1),
            /// nil when not read (absent from the wire).
            public var skills: [String]?
            public init(taskType: String, difficulty: String, needsTools: String, domain: String, intent: String? = nil,
                        skills: [String]? = nil) {
                self.taskType = taskType; self.difficulty = difficulty; self.needsTools = needsTools
                self.domain = domain; self.intent = intent; self.skills = skills
            }
            enum CodingKeys: String, CodingKey {
                case difficulty, domain, intent, skills, taskType = "task_type", needsTools = "needs_tools"
            }
            static let taskTypes: Set<String> = ["chat", "explain", "design", "write", "action"]
            static let difficulties: Set<String> = ["light", "standard", "deep"]
            static let toolNeeds: Set<String> = ["none", "current_facts", "workspace", "execution"]
            static let domains: Set<String> = ["knowledge", "science", "math", "coding", "writing", "tool_use", "general"]
            static let intents: Set<String> = Set(LocalRequestClassifier.Intent.allCases.map(\.rawValue))
            static let skillNames: Set<String> = Set(LocalRequestClassifier.Skill.allCases.map(\.rawValue))
            public var valid: Bool {
                Self.taskTypes.contains(taskType) && Self.difficulties.contains(difficulty) &&
                    Self.toolNeeds.contains(needsTools) && Self.domains.contains(domain) &&
                    (intent.map { Self.intents.contains($0) } ?? true) &&
                    (skills.map { (1...6).contains($0.count) && Set($0).count == $0.count && $0.allSatisfy(Self.skillNames.contains) } ?? true)
            }
        }
        /// Lead correction 2 (2026-10-29): one quota pool's latest rate-limit
        /// observation of the account OS-1 dispatches through: its general
        /// windows (used share, reset, length). Core derives the pool's price
        /// from it (lawPoolPrice); usage only, never an account id.
        public struct PoolWindow: Codable, Equatable, Sendable {
            public var usedPercent: Double
            public var resetsAtMS: Int64
            public var windowMinutes: Double
            public var bucket: String? = nil
            public var appliesTo: [String]? = nil
            public var scopeLabel: String? = nil
            public var shareOfWeekly: Double? = nil
            public init(usedPercent: Double, resetsAtMS: Int64, windowMinutes: Double,
                        bucket: String? = nil, appliesTo: [String]? = nil, scopeLabel: String? = nil, shareOfWeekly: Double? = nil) {
                self.usedPercent = usedPercent; self.resetsAtMS = resetsAtMS; self.windowMinutes = windowMinutes
                self.bucket = bucket; self.appliesTo = appliesTo; self.scopeLabel = scopeLabel; self.shareOfWeekly = shareOfWeekly
            }
            enum CodingKeys: String, CodingKey {
                case usedPercent = "used_percent", resetsAtMS = "resets_at_ms", windowMinutes = "window_minutes"
                case bucket, appliesTo = "applies_to", scopeLabel = "scope_label", shareOfWeekly = "share_of_weekly"
            }
            public var valid: Bool {
                usedPercent.isFinite && (0...100).contains(usedPercent) && resetsAtMS > 0 &&
                    windowMinutes.isFinite && windowMinutes > 0 && windowMinutes <= 44_640 &&
                    (bucket.map { $0.range(of: "^[A-Za-z0-9_.:-]{1,64}\\z", options: .regularExpression) != nil } ?? true) &&
                    (appliesTo.map { ids in (1...32).contains(ids.count) && Set(ids).count == ids.count && ids.allSatisfy {
                        $0.range(of: "^[a-z0-9][a-z0-9._-]{0,127}\\z", options: .regularExpression) != nil
                    } } ?? true) &&
                    (scopeLabel.map { ProviderPlan.displayLabel($0) != nil } ?? true) &&
                    (shareOfWeekly.map { $0.isFinite && $0 > 0 && $0 <= 1 } ?? true)
            }
        }
        public struct PoolState: Codable, Equatable, Sendable {
            public var observedAtMS: Int64
            public var validUntilMS: Int64
            public var windows: [PoolWindow]
            public var plan: String? = nil
            public var planSource: String? = nil
            public var planLabel: String? = nil
            public var accountLabel: String? = nil
            public var ordinaryUsageAllowed: Bool? = nil
            public init(observedAtMS: Int64, validUntilMS: Int64, windows: [PoolWindow], plan: String? = nil,
                        planSource: String? = nil, planLabel: String? = nil, accountLabel: String? = nil, ordinaryUsageAllowed: Bool? = nil) {
                self.observedAtMS = observedAtMS; self.validUntilMS = validUntilMS; self.windows = windows
                self.plan = plan; self.planSource = planSource; self.planLabel = planLabel
                self.accountLabel = accountLabel; self.ordinaryUsageAllowed = ordinaryUsageAllowed
            }
            enum CodingKeys: String, CodingKey {
                case windows, observedAtMS = "observed_at_ms", validUntilMS = "valid_until_ms"
                case plan, planSource = "plan_source", planLabel = "plan_label", accountLabel = "account_label"
                case ordinaryUsageAllowed = "ordinary_usage_allowed"
            }
            public var valid: Bool {
                observedAtMS > 0 && validUntilMS >= observedAtMS && (1...16).contains(windows.count) && windows.allSatisfy(\.valid) &&
                    (plan.map { $0.range(of: "^(?:codex:[a-z][a-z0-9_]{0,47}|claude:(?:pro|max|team|enterprise):(?:[a-z0-9_]{1,64}|\\*))\\z", options: .regularExpression) != nil } ?? true) &&
                    (planSource.map { ["rate_limit_snapshot", "account_read", "get_usage", "claude_config_tier", "window_shape"].contains($0) } ?? true) &&
                    (planLabel.map { ProviderPlan.displayLabel($0, limit: 48) != nil } ?? true) &&
                    (accountLabel.map { ProviderPlan.displayLabel($0, limit: 48) != nil } ?? true)
            }
        }
        public static let pools: Set<String> = ["anthropic_shared", "openai_codex"]
        public static let currentPolicy = "law_447"
        public var schema: Int
        public var policy: String
        public var tableSHA256: String
        /// `local_llm:<model>` for a reading, `none` when the local model gave none.
        public var reader: String
        public var reading: Reading?
        /// The owner's own words ask for the strongest model or more thinking
        /// (`RequestProfile.ownerAsksForReference`, build 446's capability
        /// guard): Core leaves the pool references only (family P).
        public var referenceRequest: Bool
        /// Each pool's rate-limit observation (`RoutingLaw.poolStates`); a pool
        /// with none is absent (Core then falls back conservatively).
        public var pools: [String: PoolState]?
        /// Release 9a (routing policy law_9a): `"law"` lets Core run the law inside the owner's v2 routing words
        /// (Core `lawOwnerScope`); absent under law_447 and for every request whose words keep 8c's route.
        public var ownerScope: String?
        /// Release 9b: `"task"` when the local reading is of the task text (the request without the owner's routing
        /// directive, `RCCNativeCatalogBuilder.lawReadingText`); absent when the request itself was read (every other
        /// catalog: today's bytes). Only beside a reading.
        public var readingText: String?
        public init(schema: Int = 1, policy: String = RoutingLaw.currentPolicy, tableSHA256: String, reader: String,
                    reading: Reading?, referenceRequest: Bool = false, pools: [String: PoolState]? = nil,
                    ownerScope: String? = nil, readingText: String? = nil) {
            self.schema = schema; self.policy = policy; self.tableSHA256 = tableSHA256; self.reader = reader
            self.reading = reading; self.referenceRequest = referenceRequest; self.pools = pools; self.ownerScope = ownerScope
            self.readingText = readingText
        }
        enum CodingKeys: String, CodingKey {
            case schema, policy, reader, reading, pools, tableSHA256 = "table_sha256", referenceRequest = "reference_request"
            case ownerScope = "owner_scope", readingText = "reading_text"
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(schema, forKey: .schema); try c.encode(policy, forKey: .policy)
            try c.encode(tableSHA256, forKey: .tableSHA256); try c.encode(reader, forKey: .reader)
            // Explicit null: Core reads a missing reading as malformed.
            try c.encode(reading, forKey: .reading)
            try c.encode(referenceRequest, forKey: .referenceRequest)
            try c.encodeIfPresent(pools, forKey: .pools)
            try c.encodeIfPresent(ownerScope, forKey: .ownerScope)
            try c.encodeIfPresent(readingText, forKey: .readingText)
        }
        /// Release 9a "law" (a v2 reading), release 8f "law_v1" (an amendment's legacy reading): the values Core's
        /// `validRoutingLaw` admits.
        public static let ownerScopes: Set<String> = ["law", "law_v1"]
        public var valid: Bool {
            guard schema == 1, policy == Self.currentPolicy, ownerScope.map(Self.ownerScopes.contains) ?? true,
                  readingText == nil || (readingText == "task" && reading != nil),
                  tableSHA256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
                  reader.range(of: #"^(?:none|local_llm:[a-z0-9][a-z0-9._:-]{0,63})$"#, options: .regularExpression) != nil,
                  // Stage 5: a pool is its family or one account's instance of it.
                  pools.map({ $0.allSatisfy { pool, state in
                      guard let field = PoolField(wire: pool), Self.pools.contains(field.family.rawValue) else { return false }
                      return state.valid && (state.plan.map { $0.hasPrefix(field.family == .openAICodex ? "codex:" : "claude:") } ?? true)
                  } }) ?? true
            else { return false }
            if let reading { return reader != "none" && reading.valid }
            return reader == "none"
        }
    }
    public struct CapabilityRoutes: Codable, Equatable, Sendable {
        public struct Entry: Codable, Equatable, Sendable {
            public var model: String
            public var effort: String
            public init(model: String, effort: String) { self.model = model; self.effort = effort }
        }
        public enum Choice: String, Codable, Sendable, CaseIterable {
            case broad, narrowCorroborated = "narrow_corroborated", writingDeliverable = "writing_deliverable"
        }
        public struct PriceBasis: Codable, Equatable, Sendable {
            public var table: String
            public var active: String?
            public var compiled: String
            public init(table: String, active: String?, compiled: String) {
                self.table = table; self.active = active; self.compiled = compiled
            }
            /// Explicit null for an unknown active table (Core reads every key).
            public func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(table, forKey: .table); try c.encode(active, forKey: .active); try c.encode(compiled, forKey: .compiled)
            }
            enum CodingKeys: String, CodingKey { case table, active, compiled }
        }
        public static let currentSchema = 2
        public static let currentPolicy = "capability_delta0_v2"
        public static let broadCategory = "broad"
        public static let pools = ["openai_codex", "anthropic_shared"]
        public static let efforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
        public static let maximumRows = 16
        public var schema: Int
        public var policy: String
        public var tableSHA256: String
        public var category: String
        public var choice: Choice
        public var marker: String?
        public var pools: [String: [Entry]]
        public var broad: [String: [Entry]]
        public var references: [String: String]
        public var priceBasis: PriceBasis
        public init(schema: Int = CapabilityRoutes.currentSchema, policy: String = CapabilityRoutes.currentPolicy,
                    tableSHA256: String, category: String, choice: Choice, marker: String? = nil,
                    pools: [String: [Entry]], broad: [String: [Entry]], references: [String: String], priceBasis: PriceBasis) {
            self.schema = schema; self.policy = policy; self.tableSHA256 = tableSHA256; self.category = category
            self.choice = choice; self.marker = marker; self.pools = pools; self.broad = broad; self.references = references
            self.priceBasis = priceBasis
        }
        enum CodingKeys: String, CodingKey {
            case schema, policy, category, choice, marker, pools, broad, references
            case tableSHA256 = "table_sha256", priceBasis = "price_basis"
        }
        /// Explicit null for no marker (Core reads every key).
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(schema, forKey: .schema); try c.encode(policy, forKey: .policy)
            try c.encode(tableSHA256, forKey: .tableSHA256); try c.encode(category, forKey: .category)
            try c.encode(choice, forKey: .choice); try c.encode(marker, forKey: .marker)
            try c.encode(pools, forKey: .pools); try c.encode(broad, forKey: .broad)
            try c.encode(references, forKey: .references); try c.encode(priceBasis, forKey: .priceBasis)
        }
        /// An exact provider model name (no alias is ever guessed).
        public static func validModel(_ model: String) -> Bool {
            model.range(of: #"^[a-z0-9][a-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
        }
        static func validRows(_ lists: [String: [Entry]]) -> Bool {
            Set(lists.keys) == Set(CapabilityRoutes.pools) && lists.values.allSatisfy { rows in
                rows.count <= CapabilityRoutes.maximumRows &&
                    Set(rows.map { $0.model + "\n" + $0.effort }).count == rows.count &&
                    rows.allSatisfy { CapabilityRoutes.validModel($0.model) && CapabilityRoutes.efforts.contains($0.effort) }
            }
        }
        /// The structural rules both sides enforce on the wire.
        public var valid: Bool {
            let domain = RequestProfile.Domain(rawValue: category)
            let rowsOK = CapabilityRoutes.validRows(pools) && CapabilityRoutes.validRows(broad)
            let markerOK = marker.map { $0.range(of: #"^[a-z][a-z0-9_]{0,63}$"#, options: .regularExpression) != nil } ?? true
            let choiceOK: Bool
            switch choice {
            case .broad: choiceOK = marker == nil && pools == broad && (domain != nil || category == CapabilityRoutes.broadCategory)
            case .narrowCorroborated: choiceOK = marker != nil && domain != nil && domain != .writing
            case .writingDeliverable: choiceOK = marker == nil && domain == .writing
            }
            return schema == CapabilityRoutes.currentSchema && policy == CapabilityRoutes.currentPolicy && isHash(tableSHA256) &&
                rowsOK && markerOK && choiceOK && Set(references.keys) == Set(CapabilityRoutes.pools) &&
                references.values.allSatisfy(CapabilityRoutes.validModel) &&
                isHash(priceBasis.table) && isHash(priceBasis.compiled) && (priceBasis.active.map(isHash) ?? true)
        }
    }
    public struct ClassCertificate: Codable, Equatable, Sendable {
        public var certificateID: String
        public var provider: String
        public var model: String
        public var effort: Effort
        public var formatCheck: String
        public var measurementSHA256: String
        public init(certificateID: String, provider: String, model: String, effort: Effort, formatCheck: String,
                    measurementSHA256: String) {
            self.certificateID = certificateID; self.provider = provider; self.model = model; self.effort = effort
            self.formatCheck = formatCheck; self.measurementSHA256 = measurementSHA256
        }
        enum CodingKeys: String, CodingKey {
            case provider, model, effort, certificateID = "certificate_id", formatCheck = "format_check"
            case measurementSHA256 = "measurement_sha256"
        }
    }
    /// Host-read, exact owner spans and independently FULL checked child contracts.
    /// This is a bounded non-statistical R0 capability, not trained/P7 evidence.
    public struct OwnerCollectionFact: Codable, Equatable, Sendable {
        public var schema: Int = 1
        public var kind: String = "independent_readonly_json_v1"
        public var manifestSHA256: String
        public var obligations: [Obligation]
        public struct Obligation: Codable, Equatable, Sendable {
            public var id: String
            public var instruction: String
            public var requestUTF8Start: Int
            public var requestUTF8End: Int
            public var sourcePaths: [String]
            public var sourceSHA256s: [String]
            public var contractSHA256: String
            public var verifierSHA256: String
            public var requiredCheckIDs: [String]
            public var validUntilMS: Int64
            public init(id: String, instruction: String, requestUTF8Start: Int, requestUTF8End: Int,
                        sourcePaths: [String], sourceSHA256s: [String], contractSHA256: String,
                        verifierSHA256: String, requiredCheckIDs: [String], validUntilMS: Int64) {
                self.id = id; self.instruction = instruction; self.requestUTF8Start = requestUTF8Start
                self.requestUTF8End = requestUTF8End; self.sourcePaths = sourcePaths; self.sourceSHA256s = sourceSHA256s
                self.contractSHA256 = contractSHA256; self.verifierSHA256 = verifierSHA256
                self.requiredCheckIDs = requiredCheckIDs; self.validUntilMS = validUntilMS
            }
            enum CodingKeys: String, CodingKey {
                case id, instruction, requestUTF8Start = "request_utf8_start", requestUTF8End = "request_utf8_end"
                case sourcePaths = "source_paths", sourceSHA256s = "source_sha256s", contractSHA256 = "contract_sha256"
                case verifierSHA256 = "verifier_sha256", requiredCheckIDs = "required_check_ids", validUntilMS = "valid_until_ms"
            }
        }
        public init(manifestSHA256: String, obligations: [Obligation]) {
            self.manifestSHA256 = manifestSHA256; self.obligations = obligations
        }
        enum CodingKeys: String, CodingKey {
            case schema, kind, manifestSHA256 = "manifest_sha256", obligations
        }
    }
    /// Build 407 (R0(a)): an owner task contract the host found for exactly
    /// this request text and re-checked at catalog time with the predicate
    /// `PreparedTaskQuality.prepare` enforces (objective, context, source,
    /// start tree, reference policy) plus validity. Absent = no contract.
    public struct TaskContractFact: Codable, Equatable, Sendable {
        public var coverage: OperationalQuality.Coverage
        public var scope: Scope
        public var objectiveSHA256: String
        public var contractSHA256: String
        public var contextSHA256: String
        public var sourceSHA256: String?
        public var startTreeSHA256: String
        public var referencePolicySHA256: String
        public var validUntilMS: Int64
        public var bindingsChecked: Bool
        /// Host-rechecked local-effects/fresh-session capability; absent preserves exclusive legacy dispatch.
        public var executionIsolation: String?
        public var executionIsolationSHA256: String?
        public var stagedWriterEnvelopeSHA256: String?
        public var stagedWriterBaseSHA256: String?
        public var ownerCollection: OwnerCollectionFact?
        public init(coverage: OperationalQuality.Coverage, scope: Scope, objectiveSHA256: String, contractSHA256: String,
                    contextSHA256: String, sourceSHA256: String?, startTreeSHA256: String, referencePolicySHA256: String,
                    validUntilMS: Int64, bindingsChecked: Bool = true, executionIsolation: String? = nil, executionIsolationSHA256: String? = nil, stagedWriterEnvelopeSHA256: String? = nil, stagedWriterBaseSHA256: String? = nil, ownerCollection: OwnerCollectionFact? = nil) {
            self.ownerCollection = ownerCollection
            self.coverage = coverage; self.scope = scope; self.objectiveSHA256 = objectiveSHA256
            self.contractSHA256 = contractSHA256; self.contextSHA256 = contextSHA256; self.sourceSHA256 = sourceSHA256
            self.startTreeSHA256 = startTreeSHA256; self.referencePolicySHA256 = referencePolicySHA256
            self.validUntilMS = validUntilMS; self.bindingsChecked = bindingsChecked; self.executionIsolation = executionIsolation; self.executionIsolationSHA256 = executionIsolationSHA256
            self.stagedWriterEnvelopeSHA256 = stagedWriterEnvelopeSHA256; self.stagedWriterBaseSHA256 = stagedWriterBaseSHA256
        }
        enum CodingKeys: String, CodingKey {
            case coverage, scope, objectiveSHA256 = "objective_sha256", contractSHA256 = "contract_sha256"
            case contextSHA256 = "context_sha256", sourceSHA256 = "source_sha256", startTreeSHA256 = "start_tree_sha256"
            case referencePolicySHA256 = "reference_policy_sha256", validUntilMS = "valid_until_ms"
            case bindingsChecked = "bindings_checked", executionIsolation = "execution_isolation", executionIsolationSHA256 = "execution_isolation_sha256"
            case stagedWriterEnvelopeSHA256 = "staged_writer_envelope_sha256", stagedWriterBaseSHA256 = "staged_writer_base_sha256"
            case ownerCollection = "owner_collection"
        }
    }
    public struct Catalog: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var requestSHA256: String
        public var candidates: [Candidate]
        /// Optional: absent in older catalogs. Required (non-empty) when no
        /// candidate is routable, so an empty catalog is never opaque.
        public var exclusions: [Exclusion]?
        /// Optional (2026-10-13): present only with an explicit owner constraint.
        public var routingIntentV2: RoutingIntentV2?
        public var routingIntent: RoutingIntentConstraint?
        /// Optional (build 378): the provider-stated tier (`ModelTiers`) of each
        /// tiered model in `candidates`, keyed by exact model name. Absent in
        /// older catalogs, where the core keeps its former reference routing.
        public var modelTiers: [String: String]?
        /// Optional (build 378): an explicit route test's own effort/model
        /// words per route, aligned with the host's original explicit route
        /// list (null where a route has none). Absent elsewhere.
        public var explicitRouteIntents: [RoutingIntentConstraint?]?
        /// Optional (build 378): per offered model with known quota, the
        /// builder's pool score for that model (capacity share x its own
        /// remaining quota / hours to its own reset), in integer parts per
        /// billion (0 ... 1_000_000_000).
        public var quotaScores: [String: Int]?
        /// Optional native capability evidence, separate from signed/executable
        /// candidates. A missing highest profile must not lower a reference.
        /// Exact candidate model names, grouped by codex/claude; never local.
        public var nativeReferenceEfforts: [String: [String: String]]?
        /// Optional (build 407), host facts for the Core admission law. The
        /// first three travel together; the rest exist only beside them.
        /// A catalog without them binds the reference.
        /// `ownerRequestRunsReadOnly` of the request (R2), affirmative only.
        public var ownerScope: Scope?
        /// The narrow chat-lane predicate the host already computes (R2/R3).
        public var chatLaneEligible: Bool?
        public var requestClass: RequestClass?
        /// An owner contract re-bound at catalog time (R0(a)); absent otherwise.
        public var taskContract: TaskContractFact?
        /// The signed class table's certificate for `request_class` only (R0(c)).
        public var classCertificates: [String: ClassCertificate]?
        /// The signed class table's reference-pool pin for `request_class` only (R11).
        public var classProviderPins: [String: String]?
        /// Optional (build 441), beside the admission facts only: the host's
        /// deterministic `RequestProfile` of the request (answer kind, tool
        /// need, difficulty). A routing fact for Core's graded admission,
        /// never a certificate. Absent in older catalogs.
        public var requestProfile: RequestProfile?
        /// Optional (build 442), beside a request profile with a local-
        /// classifier domain only: that domain's capability-qualified rows
        /// (`CapabilityRoutes`). A routing fact for Core's deep nodes, never a
        /// certificate. Absent in older catalogs.
        public var capabilityRoutes: CapabilityRoutes?
        /// Optional (build 447), beside the admission facts only: the routing
        /// law's switch and local reading (`RoutingLaw`). Absent = build 446.
        public var routingLaw: RoutingLaw?
        /// Optional (R9, release 3c): the host builder's statement that a
        /// pool's reference id is delisted and a declared successor stands
        /// in as its reference row (`RoutingLaw.succession`). Absent = dormant.
        public var referenceSuccession: [ReferenceSuccession]? = nil
        /// Optional (stage 5): the dispatch account whose home holds the
        /// conversation's Claude session, stated only while more than one
        /// Claude account is dispatchable. A pool instance resumes that
        /// session only on this account; absent = no instance resumes it.
        public var claudeSessionAccountID: String? = nil
        /// Optional (release 6b fix round 2, lead decision S6-L20): each
        /// offering pool's reference model names, keyed by the wire quota
        /// pool (family or instance): the routing-law reference with the names
        /// of its native row, or R9's stand-in; an empty list states that the
        /// pool has no reference row. Core's reference path takes rows only
        /// from these names. Absent in older catalogs (former routing).
        public var referenceModels: [String: [String]]? = nil
        /// Optional (S6-L26): in an explicit route test, the offered models a
        /// route's own family word never binds (S6-3 legacy models and the
        /// models held from family words, R9's stand-in excepted). Absent
        /// elsewhere.
        public var familyWordExcludedModels: [String]? = nil
        /// Release 7a: the service tier the catalog was built for; absent when the request names none.
        public var serviceTier: String? = nil
        public init(schema: Int = 1, taskID: String, requestSHA256: String, candidates: [Candidate],
                    exclusions: [Exclusion]? = nil, routingIntent: RoutingIntentConstraint? = nil,
                    modelTiers: [String: String]? = nil, explicitRouteIntents: [RoutingIntentConstraint?]? = nil,
                    quotaScores: [String: Int]? = nil, nativeReferenceEfforts: [String: [String: String]]? = nil,
                    ownerScope: Scope? = nil, chatLaneEligible: Bool? = nil, requestClass: RequestClass? = nil,
                    taskContract: TaskContractFact? = nil, classCertificates: [String: ClassCertificate]? = nil,
                    classProviderPins: [String: String]? = nil, routingIntentV2: RoutingIntentV2? = nil,
                    requestProfile: RequestProfile? = nil, capabilityRoutes: CapabilityRoutes? = nil,
                    routingLaw: RoutingLaw? = nil) {
            self.schema = schema; self.taskID = taskID; self.requestSHA256 = requestSHA256; self.candidates = candidates
            self.requestProfile = requestProfile; self.capabilityRoutes = capabilityRoutes; self.routingLaw = routingLaw
            self.routingIntentV2 = routingIntentV2
            self.exclusions = exclusions; self.routingIntent = routingIntent; self.modelTiers = modelTiers
            self.explicitRouteIntents = explicitRouteIntents; self.quotaScores = quotaScores
            self.nativeReferenceEfforts = nativeReferenceEfforts
            self.ownerScope = ownerScope; self.chatLaneEligible = chatLaneEligible; self.requestClass = requestClass
            self.taskContract = taskContract; self.classCertificates = classCertificates
            self.classProviderPins = classProviderPins
        }
        enum CodingKeys: String, CodingKey {
            case schema, candidates, exclusions, taskID = "task_id", requestSHA256 = "request_sha256"
            case routingIntent = "routing_intent", modelTiers = "model_tiers", routingIntentV2 = "routing_intent_v2"
            case explicitRouteIntents = "explicit_route_intents", quotaScores = "quota_scores"
            case nativeReferenceEfforts = "native_reference_efforts"
            case ownerScope = "owner_scope", chatLaneEligible = "chat_lane_eligible", requestClass = "request_class"
            case taskContract = "task_contract", classCertificates = "class_certificates"
            case classProviderPins = "class_provider_pins", requestProfile = "request_profile"
            case capabilityRoutes = "capability_routes", routingLaw = "routing_law"
            case referenceSuccession = "reference_succession"
            case claudeSessionAccountID = "claude_session_account_id"
            case referenceModels = "reference_models", familyWordExcludedModels = "family_word_excluded_models"
            case serviceTier = "service_tier"
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schema = try c.decode(Int.self, forKey: .schema)
            taskID = try c.decode(String.self, forKey: .taskID)
            requestSHA256 = try c.decode(String.self, forKey: .requestSHA256)
            candidates = try c.decode([Candidate].self, forKey: .candidates)
            exclusions = try c.decodeIfPresent([Exclusion].self, forKey: .exclusions)
            routingIntent = try c.decodeIfPresent(RoutingIntentConstraint.self, forKey: .routingIntent)
            routingIntentV2 = c.contains(.routingIntentV2)
                ? try c.decode(RoutingIntentV2.self, forKey: .routingIntentV2) : nil
            modelTiers = try c.decodeIfPresent([String: String].self, forKey: .modelTiers)
            explicitRouteIntents = try c.decodeIfPresent([RoutingIntentConstraint?].self, forKey: .explicitRouteIntents)
            quotaScores = try c.decodeIfPresent([String: Int].self, forKey: .quotaScores)
            // Absence is legacy; explicit null is not a native attestation.
            nativeReferenceEfforts = c.contains(.nativeReferenceEfforts)
                ? try c.decode([String: [String: String]].self, forKey: .nativeReferenceEfforts) : nil
            ownerScope = try c.decodeIfPresent(Scope.self, forKey: .ownerScope)
            chatLaneEligible = try c.decodeIfPresent(Bool.self, forKey: .chatLaneEligible)
            requestClass = try c.decodeIfPresent(RequestClass.self, forKey: .requestClass)
            taskContract = try c.decodeIfPresent(TaskContractFact.self, forKey: .taskContract)
            classCertificates = try c.decodeIfPresent([String: ClassCertificate].self, forKey: .classCertificates)
            classProviderPins = try c.decodeIfPresent([String: String].self, forKey: .classProviderPins)
            requestProfile = try c.decodeIfPresent(RequestProfile.self, forKey: .requestProfile)
            capabilityRoutes = try c.decodeIfPresent(CapabilityRoutes.self, forKey: .capabilityRoutes)
            routingLaw = try c.decodeIfPresent(RoutingLaw.self, forKey: .routingLaw)
            referenceSuccession = try c.decodeIfPresent([ReferenceSuccession].self, forKey: .referenceSuccession)
            claudeSessionAccountID = try c.decodeIfPresent(String.self, forKey: .claudeSessionAccountID)
            referenceModels = try c.decodeIfPresent([String: [String]].self, forKey: .referenceModels)
            familyWordExcludedModels = try c.decodeIfPresent([String].self, forKey: .familyWordExcludedModels)
            serviceTier = try c.decodeIfPresent(String.self, forKey: .serviceTier)
        }
    }
    /// R9: one entry of a catalog's `reference_succession`.
    public struct ReferenceSuccession: Codable, Equatable, Sendable {
        public var pool: String
        public var outgoing: String
        public var successor: String
        public var reason: String
        public init(pool: String, outgoing: String, successor: String, reason: String = "delisted") {
            self.pool = pool; self.outgoing = outgoing; self.successor = successor; self.reason = reason
        }
    }
    public struct PlanNode: Codable, Equatable, Sendable {
        public var id: String
        public var instruction: String
        public var dependencies: [String]
        public var kind: Kind
        public var candidateID: String
        public var scope: Scope
        public var ownedPaths: [String]
        public var contextRefs: [String]
        public init(id: String, instruction: String, dependencies: [String], kind: Kind, candidateID: String,
                    scope: Scope, ownedPaths: [String], contextRefs: [String]) {
            self.id = id; self.instruction = instruction; self.dependencies = dependencies; self.kind = kind
            self.candidateID = candidateID; self.scope = scope; self.ownedPaths = ownedPaths; self.contextRefs = contextRefs
        }
        enum CodingKeys: String, CodingKey {
            case id, instruction, dependencies, kind, scope
            case candidateID = "candidate_id", ownedPaths = "owned_paths", contextRefs = "context_refs"
        }
    }
    /// Wire presence is semantic: omission is a legacy single worker, null
    /// collects independent outputs, and a string names the final owner.
    /// Optional<String> cannot preserve the first two states through Codable.
    public enum PlanFinalNode: Equatable, Sendable {
        case absent
        case collection
        case node(String)
    }
    /// A trusted caller may read a host-bound collection after Core inserted
    /// writer safety ordering. A proposal cannot opt in through JSON.
    public enum PlanValidationContext: Equatable, Sendable {
        case authored
        case hostBound
        /// Caller has already established the original explicit-routing mode.
        /// Existing Core fan-outs omit final_node_id and collect every route.
        case hostBoundExplicitRoutes
    }
    public struct Plan: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var requestSHA256: String
        public var nodes: [PlanNode]
        public var finalNodeID: PlanFinalNode
        public init(schema: Int = 1, taskID: String, requestSHA256: String, nodes: [PlanNode],
                    finalNodeID: PlanFinalNode = .absent) {
            self.schema = schema; self.taskID = taskID; self.requestSHA256 = requestSHA256; self.nodes = nodes
            self.finalNodeID = finalNodeID
        }
        enum CodingKeys: String, CodingKey {
            case schema, nodes, taskID = "task_id", requestSHA256 = "request_sha256", finalNodeID = "final_node_id"
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schema = try c.decode(Int.self, forKey: .schema)
            taskID = try c.decode(String.self, forKey: .taskID)
            requestSHA256 = try c.decode(String.self, forKey: .requestSHA256)
            nodes = try c.decode([PlanNode].self, forKey: .nodes)
            if !c.contains(.finalNodeID) { finalNodeID = .absent }
            else if try c.decodeNil(forKey: .finalNodeID) { finalNodeID = .collection }
            else { finalNodeID = .node(try c.decode(String.self, forKey: .finalNodeID)) }
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(schema, forKey: .schema)
            try c.encode(taskID, forKey: .taskID)
            try c.encode(requestSHA256, forKey: .requestSHA256)
            try c.encode(nodes, forKey: .nodes)
            switch finalNodeID {
            case .absent: break
            case .collection: try c.encodeNil(forKey: .finalNodeID)
            case .node(let id): try c.encode(id, forKey: .finalNodeID)
            }
        }
    }
    /// Native receipt facts, not marker text or a model-authored permission grant.
    public enum HandbackKind: String, Codable, Sendable {
        case fullAccessRequired = "full_access_required", os1ChangeRequired = "os1_change_required", both
    }
    public enum HandbackAdoption: String, Codable, Sendable { case returned, rejected }
    public struct Handback: Codable, Equatable, Sendable {
        public var kind: HandbackKind
        public var nativeSessionID: String
        public var protectedRoot: String
        public var sourceHead: String
        public var protectedSourceSHA256: String
        public var sourceFingerprint: String
        public var requestSHA256: String
        public var parentAttemptID: String
        public var exitCode: Int
        public var cancelled: Bool
        public var adoption: HandbackAdoption
        public init(kind: HandbackKind, nativeSessionID: String, protectedRoot: String, sourceHead: String,
                    protectedSourceSHA256: String, sourceFingerprint: String, requestSHA256: String,
                    parentAttemptID: String, exitCode: Int = 0, cancelled: Bool = false,
                    adoption: HandbackAdoption = .returned) {
            self.kind = kind; self.nativeSessionID = nativeSessionID; self.protectedRoot = protectedRoot
            self.sourceHead = sourceHead; self.protectedSourceSHA256 = protectedSourceSHA256
            self.sourceFingerprint = sourceFingerprint; self.requestSHA256 = requestSHA256
            self.parentAttemptID = parentAttemptID; self.exitCode = exitCode
            self.cancelled = cancelled; self.adoption = adoption
        }
        enum CodingKeys: String, CodingKey {
            case kind, cancelled, adoption
            case nativeSessionID = "native_session_id", protectedRoot = "protected_root", sourceHead = "source_head"
            case protectedSourceSHA256 = "protected_source_sha256", sourceFingerprint = "source_fingerprint"
            case requestSHA256 = "request_sha256", parentAttemptID = "parent_attempt_id", exitCode = "exit_code"
        }
    }
    public struct Continuation: Codable, Equatable, Sendable {
        public var kind: HandbackKind
        public var parentAttemptID: String
        public var parentNativeReceipt: String
        public var parentNativeReceiptSHA256: String
        public var nativeSessionID: String
        public var protectedRoot: String
        public var sourceHead: String
        public var protectedSourceSHA256: String
        public var sourceFingerprint: String
        public var requestSHA256: String
        public init(kind: HandbackKind, parentAttemptID: String, parentNativeReceipt: String,
                    parentNativeReceiptSHA256: String, nativeSessionID: String, protectedRoot: String,
                    sourceHead: String, protectedSourceSHA256: String, sourceFingerprint: String, requestSHA256: String) {
            self.kind = kind; self.parentAttemptID = parentAttemptID; self.parentNativeReceipt = parentNativeReceipt
            self.parentNativeReceiptSHA256 = parentNativeReceiptSHA256; self.nativeSessionID = nativeSessionID
            self.protectedRoot = protectedRoot; self.sourceHead = sourceHead
            self.protectedSourceSHA256 = protectedSourceSHA256; self.sourceFingerprint = sourceFingerprint
            self.requestSHA256 = requestSHA256
        }
        enum CodingKeys: String, CodingKey {
            case kind, parentAttemptID = "parent_attempt_id", parentNativeReceipt = "parent_native_receipt"
            case parentNativeReceiptSHA256 = "parent_native_receipt_sha256", nativeSessionID = "native_session_id"
            case protectedRoot = "protected_root", sourceHead = "source_head", protectedSourceSHA256 = "protected_source_sha256"
            case sourceFingerprint = "source_fingerprint", requestSHA256 = "request_sha256"
        }
    }
    /// Host-produced operational checking evidence, not a reference grade.
    public struct OperationalQuality: Codable, Equatable, Sendable {
        public enum Coverage: String, Codable, Sendable { case partial, full }
        public var schema: Int = 1
        public var coverage: Coverage
        public var assessmentState: TaskQualityEvidence.State
        public var contractSHA256: String
        public var witnessPath: String
        public var witnessSHA256: String
        public var artifactSHA256: String
        public var workspaceAfterSHA256: String
        public var failedCheckIDs: [String]
        public var correctiveAttempts: Int
        public var localOnlyVerified: Bool
        public init(coverage: Coverage, assessmentState: TaskQualityEvidence.State, contractSHA256: String,
                    witnessPath: String, witnessSHA256: String, artifactSHA256: String, workspaceAfterSHA256: String,
                    failedCheckIDs: [String], correctiveAttempts: Int, localOnlyVerified: Bool) {
            self.coverage = coverage; self.assessmentState = assessmentState; self.contractSHA256 = contractSHA256
            self.witnessPath = witnessPath; self.witnessSHA256 = witnessSHA256; self.artifactSHA256 = artifactSHA256
            self.workspaceAfterSHA256 = workspaceAfterSHA256; self.failedCheckIDs = failedCheckIDs
            self.correctiveAttempts = correctiveAttempts; self.localOnlyVerified = localOnlyVerified
        }
        enum CodingKeys: String, CodingKey {
            case schema, coverage
            case assessmentState = "assessment_state", contractSHA256 = "contract_sha256", witnessPath = "witness_path"
            case witnessSHA256 = "witness_sha256", artifactSHA256 = "artifact_sha256", workspaceAfterSHA256 = "workspace_after_sha256"
            case failedCheckIDs = "failed_check_ids", correctiveAttempts = "corrective_attempts", localOnlyVerified = "local_only_verified"
        }
    }
    /// A known completed local writer's correction, separate from permission
    /// handback. It neither changes the original instruction nor grants scope.
    public struct QualityContinuation: Codable, Equatable, Sendable {
        public var schema: Int = 1
        public var parentAttemptID: String
        public var parentNativeReceipt: String
        public var parentNativeReceiptSHA256: String
        public var witnessPath: String
        public var witnessSHA256: String
        public var expectedWorkspaceAfterSHA256: String
        public var originalInstructionSHA256: String
        public var correctiveAttempts: Int
        public init(parentAttemptID: String, parentNativeReceipt: String, parentNativeReceiptSHA256: String,
                    witnessPath: String, witnessSHA256: String, expectedWorkspaceAfterSHA256: String,
                    originalInstructionSHA256: String, correctiveAttempts: Int = 1) {
            self.parentAttemptID = parentAttemptID; self.parentNativeReceipt = parentNativeReceipt
            self.parentNativeReceiptSHA256 = parentNativeReceiptSHA256; self.witnessPath = witnessPath
            self.witnessSHA256 = witnessSHA256; self.expectedWorkspaceAfterSHA256 = expectedWorkspaceAfterSHA256
            self.originalInstructionSHA256 = originalInstructionSHA256; self.correctiveAttempts = correctiveAttempts
        }
        enum CodingKeys: String, CodingKey {
            case schema, parentAttemptID = "parent_attempt_id", parentNativeReceipt = "parent_native_receipt"
            case parentNativeReceiptSHA256 = "parent_native_receipt_sha256", witnessPath = "witness_path", witnessSHA256 = "witness_sha256"
            case expectedWorkspaceAfterSHA256 = "expected_workspace_after_sha256", originalInstructionSHA256 = "original_instruction_sha256"
            case correctiveAttempts = "corrective_attempts"
        }
    }
    public struct ExecutionTicket: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var nodeID: String
        public var attemptID: String
        public var candidateID: String
        public var requestSHA256: String
        public var policySHA256: String
        public var policySourceSHA256: String
        public var sourceFingerprint: String
        public var configurationSHA256: String
        public var selectedConfig: ExactConfig
        public var objective: String
        public var originalRequest: String?
        public var originalObjective: String?
        public var hostContext: HostContext?
        public var coreRouting: CoreRouting?
        /// Optional continuity hint, not an account/ownership inference. The
        /// core may issue it only for a single full-native agent plan; adapters
        /// must independently retain the exact selected account authorization.
        public var nativeResumeSessionID: String?
        public var continuation: Continuation?
        public var qualityContinuation: QualityContinuation?
        public var instruction: String
        public var contextRefs: [String]
        public var ownedPaths: [String]
        /// Reserved (K13). Core never sets it, and native sub-agents are not
        /// parity with the reference. `validate` refuses `true` until a native
        /// adapter enforces a typed delegation {max_children,
        /// child_tuple: parent, cancel: propagate, usage: children_required,
        /// enforced: true} before dispatch; no adapter does. Absent or false
        /// means OS-1 managed delegation (sub-agent tools off). Not
        /// authorization.
        public var allowNativeSubagents: Bool?
        public var executionIsolation: String?
        public var executionIsolationSHA256: String?
        public var stagedWriterEnvelopeSHA256: String?
        public var stagedWriterBaseSHA256: String?
        /// Release 7a (T-K2): the selected row's service tier, copied by Core's `_ticket`; absent for an un-named row.
        public var serviceTier: String? = nil
        public init(schema: Int = 1, taskID: String, nodeID: String, attemptID: String, candidateID: String,
                    requestSHA256: String, policySHA256: String, policySourceSHA256: String, sourceFingerprint: String,
                    configurationSHA256: String, selectedConfig: ExactConfig, objective: String, instruction: String,
                    contextRefs: [String], ownedPaths: [String], originalRequest: String? = nil,
                    originalObjective: String? = nil, hostContext: HostContext? = nil,
                    nativeResumeSessionID: String? = nil, continuation: Continuation? = nil, coreRouting: CoreRouting? = nil, qualityContinuation: QualityContinuation? = nil,
                    allowNativeSubagents: Bool? = nil, executionIsolation: String? = nil, executionIsolationSHA256: String? = nil, stagedWriterEnvelopeSHA256: String? = nil, stagedWriterBaseSHA256: String? = nil) {
            self.schema = schema; self.taskID = taskID; self.nodeID = nodeID; self.attemptID = attemptID
            self.candidateID = candidateID; self.requestSHA256 = requestSHA256; self.policySHA256 = policySHA256
            self.policySourceSHA256 = policySourceSHA256; self.sourceFingerprint = sourceFingerprint
            self.configurationSHA256 = configurationSHA256; self.selectedConfig = selectedConfig
            self.objective = objective; self.instruction = instruction; self.contextRefs = contextRefs; self.ownedPaths = ownedPaths
            self.originalRequest = originalRequest; self.originalObjective = originalObjective; self.hostContext = hostContext
            self.nativeResumeSessionID = nativeResumeSessionID
            self.continuation = continuation; self.coreRouting = coreRouting; self.qualityContinuation = qualityContinuation
            self.allowNativeSubagents = allowNativeSubagents
            self.executionIsolation = executionIsolation; self.executionIsolationSHA256 = executionIsolationSHA256
            self.stagedWriterEnvelopeSHA256 = stagedWriterEnvelopeSHA256; self.stagedWriterBaseSHA256 = stagedWriterBaseSHA256
        }
        enum CodingKeys: String, CodingKey {
            case schema, objective, instruction
            case taskID = "task_id", nodeID = "node_id", attemptID = "attempt_id", candidateID = "candidate_id"
            case requestSHA256 = "request_sha256", policySHA256 = "policy_sha256", policySourceSHA256 = "policy_source_sha256"
            case sourceFingerprint = "source_fingerprint", configurationSHA256 = "configuration_sha256"
            case selectedConfig = "selected_config", contextRefs = "context_refs", ownedPaths = "owned_paths"
            case originalRequest = "original_request", originalObjective = "original_objective", hostContext = "host_context"
            case nativeResumeSessionID = "native_resume_session_id"
            case continuation, coreRouting = "core_routing", qualityContinuation = "quality_continuation"
            case allowNativeSubagents = "allow_native_subagents"
            case executionIsolation = "execution_isolation", executionIsolationSHA256 = "execution_isolation_sha256"
            case stagedWriterEnvelopeSHA256 = "staged_writer_envelope_sha256", stagedWriterBaseSHA256 = "staged_writer_base_sha256"
            case serviceTier = "service_tier"
        }
    }
    public struct Usage: Codable, Equatable, Sendable {
        public var inputTokens: Int64?
        public var outputTokens: Int64?
        public var reasoningTokens: Int64?
        public var cacheReadTokens: Int64?
        public var cacheWriteTokens: Int64?
        public var providerCalls: Int?
        public var durationMS: Int64?
        public var costUnits: Double?
        public var metric: String?
        public init(inputTokens: Int64? = nil, outputTokens: Int64? = nil, reasoningTokens: Int64? = nil,
                    cacheReadTokens: Int64? = nil, cacheWriteTokens: Int64? = nil, providerCalls: Int? = nil,
                    durationMS: Int64? = nil, costUnits: Double? = nil, metric: String? = nil) {
            self.inputTokens = inputTokens; self.outputTokens = outputTokens; self.reasoningTokens = reasoningTokens
            self.cacheReadTokens = cacheReadTokens; self.cacheWriteTokens = cacheWriteTokens; self.providerCalls = providerCalls
            self.durationMS = durationMS; self.costUnits = costUnits; self.metric = metric
        }
        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens", outputTokens = "output_tokens", reasoningTokens = "reasoning_tokens"
            case cacheReadTokens = "cache_read_tokens", cacheWriteTokens = "cache_write_tokens", providerCalls = "provider_calls"
            case durationMS = "duration_ms", costUnits = "cost_units", metric
        }
    }
    public struct RepairSource: Codable, Equatable, Sendable {
        public var sourceRoot: String
        public var sourceHead: String
        public var sourceBeforeHead: String
        public var sourceBeforeSHA256: String
        public var protectedSourceSHA256: String
        public var sourceBeforeClean: Bool
        public var changedPaths: [String]
        public init(sourceRoot: String, sourceHead: String, sourceBeforeHead: String, sourceBeforeSHA256: String,
                    protectedSourceSHA256: String, sourceBeforeClean: Bool, changedPaths: [String]) {
            self.sourceRoot = sourceRoot; self.sourceHead = sourceHead; self.sourceBeforeHead = sourceBeforeHead
            self.sourceBeforeSHA256 = sourceBeforeSHA256; self.protectedSourceSHA256 = protectedSourceSHA256
            self.sourceBeforeClean = sourceBeforeClean; self.changedPaths = changedPaths
        }
        enum CodingKeys: String, CodingKey {
            case sourceRoot = "source_root", sourceHead = "source_head", sourceBeforeHead = "source_before_head"
            case sourceBeforeSHA256 = "source_before_sha256", protectedSourceSHA256 = "protected_source_sha256"
            case sourceBeforeClean = "source_before_clean", changedPaths = "changed_paths"
        }
    }
    public enum InstallState: String, Codable, Sendable { case staged, installed, failed, cancelled, effectsUncertain = "effects_uncertain" }
    public struct InstallHandoff: Codable, Equatable, Sendable {
        public var schema: Int = 1
        public var taskID: String
        public var requestSHA256: String
        public var nodeID: String
        public var parentAttemptID: String
        public var sourceFingerprint: String
        public var sourceRoot: String
        public var sourceHead: String
        public var protectedSourceSHA256: String
        public var stagedIntentID: String
        public var stagedReceiptSHA256: String
        public var state: InstallState
        public var installedReceipt: String?
        public init(taskID: String, requestSHA256: String, nodeID: String, parentAttemptID: String,
                    sourceFingerprint: String, sourceRoot: String, sourceHead: String, protectedSourceSHA256: String,
                    stagedIntentID: String, stagedReceiptSHA256: String, state: InstallState, installedReceipt: String? = nil) {
            self.taskID = taskID; self.requestSHA256 = requestSHA256; self.nodeID = nodeID
            self.parentAttemptID = parentAttemptID; self.sourceFingerprint = sourceFingerprint; self.sourceRoot = sourceRoot
            self.sourceHead = sourceHead; self.protectedSourceSHA256 = protectedSourceSHA256; self.stagedIntentID = stagedIntentID
            self.stagedReceiptSHA256 = stagedReceiptSHA256; self.state = state; self.installedReceipt = installedReceipt
        }
        enum CodingKeys: String, CodingKey {
            case schema, state, taskID = "task_id", requestSHA256 = "request_sha256", nodeID = "node_id"
            case parentAttemptID = "parent_attempt_id", sourceFingerprint = "source_fingerprint", sourceRoot = "source_root"
            case sourceHead = "source_head", protectedSourceSHA256 = "protected_source_sha256"
            case stagedIntentID = "staged_intent_id", stagedReceiptSHA256 = "staged_receipt_sha256", installedReceipt = "installed_receipt"
        }
    }
    /// Host-owned atomic workspace transaction result, never a model-authored grade.
    public struct StagedWriter: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable { case applied, discarded, held }
        public var state: State
        public var receiptPath: String
        public var receiptSHA256: String
        public init(state: State, receiptPath: String, receiptSHA256: String) {
            self.state = state; self.receiptPath = receiptPath; self.receiptSHA256 = receiptSHA256
        }
        enum CodingKeys: String, CodingKey {
            case state, receiptPath = "receipt_path", receiptSHA256 = "receipt_sha256"
        }
    }
    /// Part W (stage 5 fix round 1): the host's attestation that a
    /// workspace_write attempt the provider refused before any work left its
    /// workspace unchanged. `workspaceUnchanged`: the execution workspace's
    /// hash after equals its hash before (Core adds its own check that no
    /// other writer's claim overlapped the attempt). `stagedCopyDiscarded`:
    /// the attempt ran in a staged copy, discarded unapplied (the staged
    /// writer's receipt proves the original unchanged).
    public struct WriteRefusal: Codable, Equatable, Sendable {
        public enum Basis: String, Codable, Sendable {
            case workspaceUnchanged = "workspace_unchanged", stagedCopyDiscarded = "staged_copy_discarded"
        }
        public var schema: Int
        public var basis: Basis
        public var workspaceBeforeSHA256: String
        public var workspaceAfterSHA256: String
        public init(schema: Int = 1, basis: Basis, workspaceBeforeSHA256: String, workspaceAfterSHA256: String) {
            self.schema = schema; self.basis = basis
            self.workspaceBeforeSHA256 = workspaceBeforeSHA256; self.workspaceAfterSHA256 = workspaceAfterSHA256
        }
        enum CodingKeys: String, CodingKey {
            case schema, basis, workspaceBeforeSHA256 = "workspace_before_sha256", workspaceAfterSHA256 = "workspace_after_sha256"
        }
    }
    public struct ExecutionRecord: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var nodeID: String
        public var attemptID: String
        public var candidateID: String
        public var configurationSHA256: String
        public var selectedConfig: ExactConfig
        public var acknowledgedConfig: ExactConfig?
        public var observedConfig: ExactConfig?
        public var status: ExecutionStatus
        public var dispatchStage: DispatchStage
        public var output: String?
        public var executionVerified: Bool
        public var taskVerified: Bool
        public var taskQuality: TaskQuality
        public var parityState: Parity
        public var nativeReceipt: String?
        public var sideEffects: SideEffects
        public var usage: Usage?
        public var error: String?
        /// Opaque native RunSummary serialization; no re-authored result.
        public var nativeSummary: String?
        public var handback: Handback?
        public var repairSource: RepairSource?
        /// The adapter's attestation that the native turn itself ENDED: OS-1
        /// closed the provider process it owned (the Codex app-server writer,
        /// the Claude CLI), a Codex Desktop turn reported a terminal status,
        /// or nothing was dispatched (`RCCNativeAttemptOutcome.turnTerminated`).
        /// false: the record returned but the turn may still run elsewhere
        /// (Codex Desktop). Core releases a settled read-only attempt's pool
        /// lease only on true. Absent on records from older adapters.
        public var nativeTurnTerminated: Bool?
        public var operationalQuality: OperationalQuality?
        public var stagedWriter: StagedWriter?
        /// Actual host-prepared input metadata, never a token/quality/admission certificate.
        public var configuredInputObservation: RCCConfiguredInputObservation?
        /// Release 3c (B5, record-only): the Claude CLI binary an attempt ran
        /// on and the model ids its result reported. Never gates delivery.
        public var cliIdentity: CLIIdentity? = nil
        /// Part W: the host's workspace attestation of a write refused before
        /// any work (provider_quota_rejected_before_execution); nil otherwise.
        public var writeRefusal: WriteRefusal? = nil
        /// 8i H3: true only on the record of a dispatched, interrupted Codex
        /// app-server turn that ran in the adapter's OWN writer, after the
        /// adapter closed that writer and observed its process gone
        /// (`RCCNativeAttemptOutcome.writerOwned`). Never false, never null on
        /// the wire: absent (nil) otherwise, a Codex Desktop turn included.
        /// Core grants an owner-cancelled write's settlement only with it.
        public var nativeWriterOwned: Bool? = nil
        public init(schema: Int = 1, taskID: String, nodeID: String, attemptID: String, candidateID: String,
                    configurationSHA256: String, selectedConfig: ExactConfig, acknowledgedConfig: ExactConfig?,
                    observedConfig: ExactConfig?, status: ExecutionStatus, output: String?, executionVerified: Bool,
                    taskVerified: Bool, taskQuality: TaskQuality, parityState: Parity, nativeReceipt: String?,
                    sideEffects: SideEffects, usage: Usage?, error: String? = nil,
                    dispatchStage: DispatchStage = .unknown, nativeSummary: String? = nil, handback: Handback? = nil,
                    repairSource: RepairSource? = nil, nativeTurnTerminated: Bool? = nil, operationalQuality: OperationalQuality? = nil, stagedWriter: StagedWriter? = nil,
                    configuredInputObservation: RCCConfiguredInputObservation? = nil) {
            self.schema = schema; self.taskID = taskID; self.nodeID = nodeID; self.attemptID = attemptID
            self.candidateID = candidateID; self.configurationSHA256 = configurationSHA256; self.selectedConfig = selectedConfig
            self.acknowledgedConfig = acknowledgedConfig; self.observedConfig = observedConfig; self.status = status
            self.dispatchStage = dispatchStage
            self.output = output; self.executionVerified = executionVerified; self.taskVerified = taskVerified
            self.taskQuality = taskQuality; self.parityState = parityState; self.nativeReceipt = nativeReceipt
            self.sideEffects = sideEffects; self.usage = usage; self.error = error
            self.nativeSummary = nativeSummary
            self.handback = handback
            self.repairSource = repairSource
            self.nativeTurnTerminated = nativeTurnTerminated; self.operationalQuality = operationalQuality; self.stagedWriter = stagedWriter
            self.configuredInputObservation = configuredInputObservation
        }
        enum CodingKeys: String, CodingKey {
            case schema, status, output, usage, error, handback
            case repairSource = "repair_source", nativeTurnTerminated = "native_turn_terminated", operationalQuality = "operational_quality", stagedWriter = "staged_writer"
            case taskID = "task_id", nodeID = "node_id", attemptID = "attempt_id", candidateID = "candidate_id"
            case configurationSHA256 = "configuration_sha256", selectedConfig = "selected_config"
            case acknowledgedConfig = "acknowledged_config", observedConfig = "observed_config"
            case executionVerified = "execution_verified", taskVerified = "task_verified", taskQuality = "task_quality"
            case parityState = "parity_state", nativeReceipt = "native_receipt", sideEffects = "side_effects"
            case dispatchStage = "dispatch_stage", nativeSummary = "native_summary"
            case configuredInputObservation = "configured_input_observation"
            case cliIdentity = "cli_identity"
            case writeRefusal = "write_refusal"
            case nativeWriterOwned = "native_writer_owned"
        }
    }
    /// Why the OpenClaw Core host bound this exact row (2026-10-13). The local
    /// planner grades a node (route_class, a task-family label); the host
    /// binds the pool's reference route (or an explicit owner constraint).
    /// This is a routing receipt, not observed execution or a quality claim.
    /// A nil route class means a row bound by the trusted adapter, not graded.
    public struct RoutingDecision: Codable, Equatable, Sendable {
        public static let routeClasses: Set<String> = ["trivial", "standard", "deep"]
        /// A route below the pool reference with its one REVAS escalation.
        /// Optional, present only on such a route. Without models (the REVAS
        /// effort ladder of 2026-10-13) it is a cheaper effort of the SAME
        /// model. With models (build 378 tier routing) the cheap tuple is a
        /// lower-tier model/effort and the reference is a frontier model at
        /// its reference effort, possibly in the other pool. The decision runs
        /// the cheap tuple, or the reference after a failure signal.
        public struct Ladder: Codable, Equatable, Sendable {
            public var cheapEffort: Effort
            public var referenceEffort: Effort
            public var cheapModel: String?
            public var referenceModel: String?
            public init(cheapEffort: Effort, referenceEffort: Effort, cheapModel: String? = nil, referenceModel: String? = nil) {
                self.cheapEffort = cheapEffort; self.referenceEffort = referenceEffort
                self.cheapModel = cheapModel; self.referenceModel = referenceModel
            }
            enum CodingKeys: String, CodingKey {
                case cheapEffort = "cheap_effort", referenceEffort = "reference_effort"
                case cheapModel = "cheap_model", referenceModel = "reference_model"
            }
        }
        public var routeClass: String?
        public var resolvedCandidateID: String
        public var surface: Surface
        public var model: String
        public var effort: Effort
        public var quotaPoolField: PoolField
        public var quotaPool: QuotaPool { get { quotaPoolField.family } set { quotaPoolField.family = newValue } }
        public var quotaPoolAccount: String? { get { quotaPoolField.account } set { quotaPoolField.account = newValue } }
        public var reason: String
        public var quotaRemainingFraction: Double?
        public var ladder: Ladder?
        /// Optional (build 378): the bound model's provider-stated tier
        /// (`ModelTier`) on a tier-routed catalog; nil for a model with no
        /// tier and absent in older decisions.
        public var tier: String?
        public init(routeClass: String?, resolvedCandidateID: String, surface: Surface, model: String, effort: Effort,
                    quotaPool: QuotaPool, quotaPoolAccount: String? = nil, reason: String, quotaRemainingFraction: Double?,
                    ladder: Ladder? = nil, tier: String? = nil) {
            self.routeClass = routeClass; self.resolvedCandidateID = resolvedCandidateID; self.surface = surface
            self.model = model; self.effort = effort; self.quotaPoolField = PoolField(quotaPool, account: quotaPoolAccount)
            self.reason = reason
            self.quotaRemainingFraction = quotaRemainingFraction; self.ladder = ladder; self.tier = tier
        }
        enum CodingKeys: String, CodingKey {
            case surface, model, effort, reason, ladder, tier
            case routeClass = "route_class", resolvedCandidateID = "resolved_candidate_id"
            case quotaPoolField = "quota_pool", quotaRemainingFraction = "quota_remaining_fraction"
        }
    }
    /// Build 407 (R6): why a delivered child's completed output is not task
    /// verified. A partial operational check that failed (or a checker that
    /// was unavailable, or a registered node verifier that failed:
    /// failedCheckIDs names "node_verifier", with no coverage when no
    /// operational check ran) is disclosed beside the delivered output instead
    /// of holding it. Never a quality claim; the task settles returned_unverified.
    public struct QualityDisclosure: Codable, Equatable, Sendable {
        public enum Checker: String, Codable, Sendable { case unavailable }
        public var coverage: OperationalQuality.Coverage?
        public var failedCheckIDs: [String]
        public var witnessSHA256: String?
        public var checker: Checker?
        public init(coverage: OperationalQuality.Coverage?, failedCheckIDs: [String], witnessSHA256: String? = nil,
                    checker: Checker? = nil) {
            self.coverage = coverage; self.failedCheckIDs = failedCheckIDs; self.witnessSHA256 = witnessSHA256
            self.checker = checker
        }
        enum CodingKeys: String, CodingKey {
            case coverage, checker, failedCheckIDs = "failed_check_ids", witnessSHA256 = "witness_sha256"
        }
    }
    public struct ChildSnapshot: Codable, Equatable, Sendable {
        public var id: String
        public var state: ChildState
        public var attemptID: String?
        public var candidateID: String?
        public var selectedConfig: ExactConfig?
        public var instruction: String?
        public var dependencies: [String]?
        public var startedAtMS: Int64?
        public var finishedAtMS: Int64?
        public var nativeReceipt: String?
        public var outputSummary: String?
        /// Literal user-requested surface. This is not selected or observed execution.
        public var requestedSurface: Surface?
        /// Optional; absent in snapshots written before 2026-10-13.
        public var routingDecision: RoutingDecision?
        /// Optional (build 407); present only on a delivered unverified output.
        public var qualityDisclosure: QualityDisclosure?
        public init(id: String, state: ChildState, attemptID: String?, candidateID: String?, selectedConfig: ExactConfig? = nil,
                    instruction: String? = nil, dependencies: [String]? = nil, startedAtMS: Int64? = nil,
                    finishedAtMS: Int64? = nil, nativeReceipt: String? = nil, outputSummary: String? = nil,
                    requestedSurface: Surface? = nil, routingDecision: RoutingDecision? = nil,
                    qualityDisclosure: QualityDisclosure? = nil) {
            self.id = id; self.state = state; self.attemptID = attemptID; self.candidateID = candidateID
            self.selectedConfig = selectedConfig; self.instruction = instruction; self.dependencies = dependencies
            self.startedAtMS = startedAtMS; self.finishedAtMS = finishedAtMS; self.nativeReceipt = nativeReceipt
            self.outputSummary = outputSummary
            self.requestedSurface = requestedSurface
            self.routingDecision = routingDecision
            self.qualityDisclosure = qualityDisclosure
        }
        enum CodingKeys: String, CodingKey {
            case id, state, dependencies, instruction, attemptID = "attempt_id", candidateID = "candidate_id"
            case selectedConfig = "selected_config", startedAtMS = "started_at_ms", finishedAtMS = "finished_at_ms", nativeReceipt = "native_receipt"
            case outputSummary = "output_summary"
            case requestedSurface = "requested_surface"
            case routingDecision = "routing_decision"
            case qualityDisclosure = "quality_disclosure"
        }
    }
    public struct Result: Codable, Equatable, Sendable {
        public var output: String
        public var executionVerified: Bool
        public var taskVerified: Bool
        public var taskQuality: TaskQuality?
        public var parityState: Parity
        public var nativeReceipt: String?
        public var nativeSummary: String?
        public var nativeSummaries: [String]?
        /// K12: present only for a v2 task whose answer is partial (a failed,
        /// held, cancelled or returned_unverified task). Never a whole answer.
        public var partial: Partial?
        public init(output: String, executionVerified: Bool, taskVerified: Bool, parityState: Parity, nativeReceipt: String?, nativeSummary: String? = nil,
                    nativeSummaries: [String]? = nil, taskQuality: TaskQuality? = nil, partial: Partial? = nil) {
            self.output = output; self.executionVerified = executionVerified; self.taskVerified = taskVerified
            self.parityState = parityState; self.nativeReceipt = nativeReceipt
            self.nativeSummary = nativeSummary
            self.nativeSummaries = nativeSummaries
            self.taskQuality = taskQuality
            self.partial = partial
        }
        enum CodingKeys: String, CodingKey {
            case output, executionVerified = "execution_verified", taskVerified = "task_verified"
            case parityState = "parity_state", nativeReceipt = "native_receipt"
            case nativeSummary = "native_summary"
            case nativeSummaries = "native_summaries"
            case taskQuality = "task_quality"
            case partial
        }
    }
    /// K12 partial result v2 (RT-08): which nodes completed and which did not
    /// (every child, exactly once), the parent task and revision it was
    /// attached at, and one entry per node whose output the result carries.
    /// Core keeps no digest of a child's native receipt, so that is optional.
    /// A completed deterministic node (a host-computed exact local row) runs
    /// no attempt, so its entry has no attempt id; every other entry has one.
    public struct Partial: Codable, Equatable, Sendable {
        public var coverage: PartialCoverage
        public var parent: PartialParent
        public var nodes: [PartialNode]
        public init(coverage: PartialCoverage, parent: PartialParent, nodes: [PartialNode]) {
            self.coverage = coverage; self.parent = parent; self.nodes = nodes
        }
    }
    public struct PartialCoverage: Codable, Equatable, Sendable {
        public var completedNodeIDs: [String]
        public var unresolvedNodeIDs: [String]
        public init(completedNodeIDs: [String], unresolvedNodeIDs: [String]) {
            self.completedNodeIDs = completedNodeIDs; self.unresolvedNodeIDs = unresolvedNodeIDs
        }
        /// K12b: what a partial answer covers, shown beside its output on every
        /// surface (CLI, task graph, App). Counts and node ids only, never a
        /// quality claim; at most `maximumIDs` unresolved ids are named.
        /// Release 8a A: in `language` (the request's; nil: the interface language).
        public func label(maximumIDs: Int = 8, language: String? = nil) -> String {
            let total = completedNodeIDs.count + unresolvedNodeIDs.count
            let named = unresolvedNodeIDs.prefix(maximumIDs).joined(separator: ", ")
                + (unresolvedNodeIDs.count > maximumIDs ? " +\(unresolvedNodeIDs.count - maximumIDs)" : "")
            return OS1ReplyLanguage.pick("부분 결과 · 완료 \(completedNodeIDs.count)/\(total) · 미해결: " + named,
                                         "Partial result · completed \(completedNodeIDs.count)/\(total) · unresolved: " + named,
                                         language: language)
        }
        enum CodingKeys: String, CodingKey {
            case completedNodeIDs = "completed_node_ids", unresolvedNodeIDs = "unresolved_node_ids"
        }
    }
    public struct PartialParent: Codable, Equatable, Sendable {
        public var taskID: String
        public var requestSHA256: String
        public var revision: Int
        public init(taskID: String, requestSHA256: String, revision: Int) {
            self.taskID = taskID; self.requestSHA256 = requestSHA256; self.revision = revision
        }
        enum CodingKeys: String, CodingKey { case taskID = "task_id", requestSHA256 = "request_sha256", revision }
    }
    public struct PartialNode: Codable, Equatable, Sendable {
        public var nodeID: String
        public var attemptID: String?
        public var outputSHA256: String
        public var nativeReceiptSHA256: String?
        public init(nodeID: String, attemptID: String?, outputSHA256: String, nativeReceiptSHA256: String? = nil) {
            self.nodeID = nodeID; self.attemptID = attemptID; self.outputSHA256 = outputSHA256
            self.nativeReceiptSHA256 = nativeReceiptSHA256
        }
        enum CodingKeys: String, CodingKey {
            case nodeID = "node_id", attemptID = "attempt_id", outputSHA256 = "output_sha256"
            case nativeReceiptSHA256 = "native_receipt_sha256"
        }
    }
    /// A route of a best-effort route test (route-all) that Core did not
    /// run because no runnable row offered it at admission, with the reason.
    public struct SkippedRoute: Codable, Equatable, Sendable {
        public var surface: Surface
        public var instruction: String
        public var reason: String
        public init(surface: Surface, instruction: String, reason: String) {
            self.surface = surface; self.instruction = instruction; self.reason = reason
        }
    }
    /// Public Core interpretation status: no raw prompt, model answer,
    /// private context or execution-observation upgrade crosses this boundary.
    public struct RoutingIntentSummary: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable { case resolving, ordinary, routes, held, localResponse = "local_response" }
        public var state: Status
        public var notices: [String]
        public var reason: String?
        public var resolutionSHA256: String?
        public init(state: Status, notices: [String], reason: String? = nil, resolutionSHA256: String? = nil) {
            self.state = state; self.notices = notices; self.reason = reason; self.resolutionSHA256 = resolutionSHA256
        }
        enum CodingKeys: String, CodingKey { case state, notices, reason, resolutionSHA256 = "resolution_sha256" }
    }
    /// Actual resource observations, not a route grade or a subscription bill.
    /// Missing legacy data stays nil; failed/cancelled attempts still count.
    public struct ResourceUsageSummary: Codable, Equatable, Sendable {
        public var schema: Int
        public var accountingComplete: Bool
        public var totalTokensObserved: Int?
        public var localTokensObserved: Int?
        public var nativeTokensObserved: Int?
        public var localCallsStarted: Int
        public var localCallsSettled: Int
        public var localWorkerAttempts: Int
        public var nativeAttempts: Int
        public var planModelCalls: Int?
        public var issues: [String]
        public var quotaSavings: String
        public var cashCost: String
        public var accountingScope: String
        enum CodingKeys: String, CodingKey {
            case schema, issues, accountingComplete = "accounting_complete", totalTokensObserved = "total_tokens_observed"
            case localTokensObserved = "local_tokens_observed", nativeTokensObserved = "native_tokens_observed"
            case localCallsStarted = "local_calls_started", localCallsSettled = "local_calls_settled"
            case localWorkerAttempts = "local_worker_attempts", nativeAttempts = "native_attempts"
            case planModelCalls = "plan_model_calls", quotaSavings = "quota_savings", cashCost = "cash_cost"
            case accountingScope = "accounting_scope"
        }
    }
    public struct Snapshot: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var requestSHA256: String
        public var state: State
        public var revision: Int
        public var children: [ChildSnapshot]
        public var result: Result?
        public var error: String?
        public var installHandoff: InstallHandoff?
        /// Present only when Core skipped a best-effort route; older snapshots have none.
        public var skippedRoutes: [SkippedRoute]?
        public var routingIntent: RoutingIntentSummary?
        public var resourceUsage: ResourceUsageSummary?
        /// Release 3c (Part D): the host's explained catalog refusal (Core
        /// hostCatalogRefusal), present only on such a task.
        public var refusal: Refusal?
        public init(schema: Int = 1, taskID: String, requestSHA256: String, state: State, revision: Int,
                    children: [ChildSnapshot], result: Result?, error: String?, installHandoff: InstallHandoff? = nil,
                    skippedRoutes: [SkippedRoute]? = nil, routingIntent: RoutingIntentSummary? = nil,
                    resourceUsage: ResourceUsageSummary? = nil, refusal: Refusal? = nil) {
            self.schema = schema; self.taskID = taskID; self.requestSHA256 = requestSHA256; self.state = state
            self.revision = revision; self.children = children; self.result = result; self.error = error
            self.installHandoff = installHandoff; self.skippedRoutes = skippedRoutes; self.routingIntent = routingIntent
            self.resourceUsage = resourceUsage; self.refusal = refusal
        }
        enum CodingKeys: String, CodingKey {
            case schema, state, revision, children, result, error, taskID = "task_id", requestSHA256 = "request_sha256"
            case installHandoff = "install_handoff", skippedRoutes = "skipped_routes", routingIntent = "routing_intent"
            case resourceUsage = "resource_usage", refusal
        }
    }
    /// Release 3c (B5): `cli_identity` of a Claude execution record.
    public struct CLIIdentity: Codable, Equatable, Sendable {
        public var cliVersion: String
        public var cliSHA256: String?
        public var requestedModel: String
        /// "known" or "unknown" (empty or missing `modelUsage`).
        public var reported: String
        public var reportedModels: [String]?
        public var modelSubstituted: Bool?
        /// Fix F1: only an identity Core can record is built (a recordable
        /// requested id, a pinned version or "unpinned", a sha256 or none);
        /// reported ids are filtered and bounded before writing. Otherwise nil:
        /// the receipt is written without `cli_identity` (record-only).
        public init?(cliVersion: String, cliSHA256: String?, requestedModel: String, reportedModels: [String]?) {
            let requested = ClaudeCLI.baseID(requestedModel)
            guard ClaudeCLI.isRecordableModelID(requested),
                  cliVersion == "unpinned" || cliVersion.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  cliSHA256.map({ $0.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil }) ?? true else { return nil }
            let reported = reportedModels.map { $0.filter(ClaudeCLI.isRecordableModelID) }
            self.cliVersion = cliVersion; self.cliSHA256 = cliSHA256; self.requestedModel = requested
            self.reportedModels = ClaudeCLI.boundedReported(reported, requested: requested)
            self.reported = reported == nil ? "unknown" : "known"
            self.modelSubstituted = ClaudeCLI.modelSubstituted(requested: requested, reported: reported)
        }
        enum CodingKeys: String, CodingKey {
            case reported, cliVersion = "claude_cli_version", cliSHA256 = "claude_cli_sha256", requestedModel = "requested_model"
            case reportedModels = "reported_models", modelSubstituted = "model_substituted"
        }
    }
    /// Release 3c (Part D): the owner-facing sentence of a catalog refusal.
    public struct Refusal: Codable, Equatable, Sendable {
        public var kind: String
        public var message: String
        public init(kind: String, message: String) { self.kind = kind; self.message = message }
    }
    /// Lead decision S6-L17 (release 6b fix round 1): `claude_pins_unverified`,
    /// a request only Claude could serve while the Claude CLI pins do not
    /// verify, is held like the two builder failures (`catalog_failed`).
    /// Fix round 2 (S6-L27): `explicit_constraint_unavailable`, an exact
    /// model the owner named outside the task's provider scope, held the same
    /// way with a sentence naming the model.
    /// Fix round 2 (S6-L34): `claude_pins_verifying`, the pin verification
    /// still running (Core retries it at refresh, then holds with its sentence).
    public static let catalogRefusalKinds: Set<String> = ["intent_unresolved", "exceeds_bound", "unexplained_empty_catalog",
                                                          "claude_pins_unverified", "explicit_constraint_unavailable",
                                                          "claude_pins_verifying"]
    /// What the owner reads for a validated snapshot that carries a refusal:
    /// the sentence itself (already in the request's language), else nil.
    public static func ownerRefusalText(_ snapshot: Snapshot) -> String? {
        guard let refusal = snapshot.refusal, (try? validate(snapshot)) != nil else { return nil }
        return refusal.message
    }
    /// The receipt line under a refusal: no model ran; an unresolved reading
    /// is final (never retried), a builder failure stays held.
    /// Release 8a A: in `language` (the request's; nil: the interface language).
    public static func refusalReceiptNote(_ snapshot: Snapshot, language: String? = nil) -> String {
        // Release 7b: every final refusal (an unresolved reading, a named speed that cannot run here) says the same.
        if snapshot.refusal?.kind == "intent_unresolved" || (snapshot.refusal != nil && snapshot.state == .failed) {
            return OS1ReplyLanguage.pick("모델 호출 없음 · 사용량 없음 · 다시 시도하지 않음",
                                         "No model was called · no usage · not retried", language: language)
        }
        // Release 8a D (PR2-9): a refusal met at a catalog refresh after an attempt of the task never says that no
        // model was called. The public snapshot counts attempts (verified pre-dispatch failures included), so the
        // claim is kept only for a task without any; a snapshot without resource usage (older stored tasks) keeps it.
        if let usage = snapshot.resourceUsage, usage.nativeAttempts + usage.localWorkerAttempts > 0 {
            return OS1ReplyLanguage.pick("남은 단계는 실행하지 않음 · 작업 보류됨", "Remaining steps not run · task held", language: language)
        }
        return OS1ReplyLanguage.pick("모델 호출 없음 · 작업 보류됨", "No model was called · task held", language: language)
    }
    /// Release 8a A (S6-L44 item 6; owner rule 2026-11-10): the headline of a
    /// Core task that did not complete, in `language` (the request's,
    /// `OS1ReplyLanguage.forRequest`; nil: the interface language). The App
    /// shows it; the texts are those of the App's former
    /// rccCoreBoundaryHeadline, byte for byte. An explained catalog refusal is
    /// shown in its own words (already in the request's language), never as
    /// "held · catalog_failed". S6-L33: a hold that includes
    /// claude_pins_unverified names the pin failure and its repair (never
    /// "usage used up" or a sign-in). 2026-11-07: every provider pool excluded
    /// with quota_zero is said in the owner's words instead of the raw code.
    /// Release 7a (T11): Core's hold code for an Ultrafast catalog the S7-L4 allowance guard emptied.
    public static let serviceTierAllowanceHold = "no_dispatchable_candidate:service_tier_allowance"
    public static func holdHeadline(_ core: Snapshot, language: String? = nil) -> String? {
        guard (try? validate(core)) != nil, ![.completed, .returnedUnverified].contains(core.state) else { return nil }
        if let refusal = ownerRefusalText(core) { return refusal }
        if core.state == .held, core.error == "explicit_route_surface_unavailable:chatgpt" {
            return OS1ReplyLanguage.pick("일반 ChatGPT 경로 연결 불가 · 원래 요청과 작업 분기는 보존됨",
                                         "Ordinary ChatGPT route unavailable · original request and task branches preserved",
                                         language: language)
        }
        if core.state == .held, let pins = ClaudeCLI.pinsHoldText(core.error, language: language) { return pins }
        // Release 8a item I (S6-L37): a task held because the pin check refused its Claude row and nothing else could run it.
        if core.state == .held, let pin = ClaudeCLI.pinRefusalHoldText(core.error, language: language) { return pin }
        // Release 8a B, review B-C-D-1: the usage-used-up text only when every reason that explains the hold is used-up
        // usage; a named constraint beside it, or a signed-out account beside it, is said as it is; any other mix keeps
        // the state line. Review B-C-n2/n3 (round 2): neutral words, since the reasons say no more (the constraint may be
        // an effort word alone; the used-up usage and the sign-out may be two Claude accounts of one provider).
        // Release 7a (lead on Q-C1, sentence T11): Core held an Ultrafast catalog by the S7-L4 allowance guard.
        if core.state == .held, core.error == serviceTierAllowanceHold {
            return OS1ReplyLanguage.pick(
                "남은 Codex 한도로는 이 Ultrafast 실행이 크레딧으로 넘어갈 수 있어서 실행하지 않았어. \"speed: standard, …\"로 시작해서 Standard로 보내거나 한도가 돌아온 뒤 다시 보내 줘.",
                "With the Codex allowance that is left, this Ultrafast run could spill into credits, so it was not run. Send it at Standard by starting it with \"speed: standard, …\", or again after the allowance resets.",
                language: language)
        }
        if core.state == .held, let error = core.error, error.hasPrefix("no_routable_candidate:") {
            let reasons = Set(error.dropFirst("no_routable_candidate:".count).split(separator: ",").map(String.init))
                .subtracting(Exclusion.informational)
            let others = reasons.subtracting(["quota_zero", "quota_evidence_expired"])
            if reasons.contains("quota_zero"), others.isEmpty {
                return OS1ReplyLanguage.pick(
                    "지금 보낼 수 있는 모델이 없어요 · Codex·Claude 사용량이 소진됨 · 사용량이 다시 생기면 같은 요청을 다시 보내 주세요",
                    "No model can take this now · Codex and Claude usage is used up · send the request again once usage resets",
                    language: language)
            }
            if reasons.contains("quota_zero"), others == ["explicit_constraint_unavailable"] {
                return OS1ReplyLanguage.pick(
                    "지금 지정한 조건으로는 보낼 수 없어요 · 해당 모델의 사용량이 소진됨 · 사용량이 리셋되면 다시 보내거나 조건을 바꿔 주세요",
                    "Nothing that matches what you named can take this now · its usage is used up · send it again once usage resets, or change what you named",
                    language: language)
            }
            if reasons.contains("quota_zero"), others == ["signed_out"] {
                return OS1ReplyLanguage.pick(
                    "지금 보낼 수 있는 모델이 없어요 · 사용량이 소진되었거나 로그인이 풀린 계정이 있음 · OS-1의 계정 화면을 확인해 주세요",
                    "No model can take this now · an account is out of usage or signed out · check OS-1's accounts",
                    language: language)
            }
        }
        return OS1ReplyLanguage.pick("OpenClaw 작업 상태: ", "OpenClaw task state: ", language: language) +
            core.state.rawValue + (core.error.map { " · " + $0 } ?? "")
    }
    /// Release 8a A (L15-A2-1): the sentence of a run that never reached Core
    /// (`rcc_transport_preserved`), in `language`. `code` is the closed enum
    /// code of the failure. The English text is 6ff1ab71's, byte for byte.
    public static func transportFailureText(code: String?, language: String? = nil) -> String {
        let code = code ?? "rcc_connection_or_policy_unavailable"
        return OS1ReplyLanguage.pick("OpenClaw 작업 연결 불가 (\(code)) · 요청은 보존됨 · 다른 경로로 보내지 않음",
                                     "OpenClaw task connection unavailable (\(code)); request preserved; no alternate route",
                                     language: language)
    }
    /// Lead decision S6-L35 (release 6b fix round 2): the lines `os1 run`
    /// prints for a Core task (`printRunSummary`, text output): a partial
    /// answer's coverage and the output, the state line, then a refusal's
    /// own sentence (already in the request's language) and its receipt
    /// note, before "Preserved state:". S6-L33: a held no_routable_candidate
    /// that includes claude_pins_unverified names the pin failure and its
    /// repair (`ClaudeCLI.pinsHoldText`).
    /// Release 8a A: OS-1's own words here (the partial label, the receipt
    /// note, the pins text) take `language`, the request's; nil: the
    /// interface language. The fixed status lines stay English.
    public static func runSummaryLines(_ core: Snapshot, language: String? = nil) -> [String] {
        var lines: [String] = []
        if let partial = core.result?.partial { lines.append("[" + partial.coverage.label(language: language) + "]") }
        if let result = core.result, !result.output.isEmpty { lines.append(result.output) }
        lines.append("\n[OpenClaw task \(core.state.rawValue) · execution/quality/reference parity recorded separately]")
        if let refusal = ownerRefusalText(core) {
            lines.append(refusal)
            lines.append(refusalReceiptNote(core, language: language))
        } else if core.state == .held, let pins = ClaudeCLI.pinsHoldText(core.error, language: language) ??
                    ClaudeCLI.pinRefusalHoldText(core.error, language: language) {
            lines.append(pins)
        }
        if let error = core.error { lines.append("Preserved state: " + error) }
        return lines
    }
    public struct Event: Codable, Equatable, Sendable {
        public var schema: Int
        public var taskID: String
        public var revision: Int
        public var type: EventType
        public var nodeID: String?
        public var attemptID: String?
        public var observedAtMS: Int64
        public var snapshot: Snapshot?
        public init(schema: Int = 1, taskID: String, revision: Int, type: EventType, nodeID: String?, attemptID: String?,
                    observedAtMS: Int64, snapshot: Snapshot?) {
            self.schema = schema; self.taskID = taskID; self.revision = revision; self.type = type
            self.nodeID = nodeID; self.attemptID = attemptID; self.observedAtMS = observedAtMS; self.snapshot = snapshot
        }
        enum CodingKeys: String, CodingKey {
            case schema, revision, type, snapshot, taskID = "task_id", nodeID = "node_id", attemptID = "attempt_id", observedAtMS = "observed_at_ms"
        }
    }

    public static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func isHash(_ value: String) -> Bool { value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    private static func id(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }
    private static func text(_ value: String, max: Int = 96_000) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= max && !value.contains("\0") }
    private static func unique(_ values: [String], max: Int = 256) -> Bool { values.count <= max && Set(values).count == values.count && values.allSatisfy { text($0, max: 4_096) } }
    private static func paths(_ values: [String]) -> Bool {
        unique(values, max: 64) && values.allSatisfy { value in
            value == "**" || (!value.hasPrefix("/") && !value.hasPrefix("~") && !value.contains("\\") &&
                value.utf8.count <= 512 && value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." })
        }
    }
    private static func absolutePath(_ value: String) -> Bool {
        text(value, max: 4_096) && value.hasPrefix("/") && !value.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }
    private static func timestamps(_ start: Int64?, _ end: Int64?) -> Bool {
        if start == nil && end == nil { return true }
        guard let start, let end else { return false }
        return start >= 0 && end > start
    }
    public static func validate(_ value: Request) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard value.routingIntentPolicyVersion == nil ||
            (value.routingIntentPolicyVersion == RoutingIntentV2.version && value.mode == .auto)
            else { throw Rejection.invalidConfiguration }
        guard value.resultContractVersion.map(resultContractVersions.contains) ?? true else { throw Rejection.invalidInput }
        guard id(value.taskID) else { throw Rejection.invalidIdentity }
        guard isHash(value.requestSHA256), value.requestSHA256 == digest(Data(value.request.utf8)),
              isHash(value.policySHA256), isHash(value.sourceFingerprint) else { throw Rejection.invalidHash }
        guard text(value.request, max: 64_000), text(value.objective, max: 8_192), unique(value.materialRefs, max: 128),
              value.budget.maxAttempts > 0, value.budget.maxAttempts <= 3,
              value.budget.maxParallel > 0, value.budget.maxParallel <= 8,
              value.budget.maxDurationMS >= 1_000, value.budget.maxDurationMS <= 3_600_000,
              value.budget.maxCostUnits.map({ $0.isFinite && $0 >= 0 }) ?? true,
              value.budget.maxNativeDispatches.map({ (1...64).contains($0) }) ?? true,
              value.context.map({ $0.utf8.count <= 500_000 && !$0.contains("\0") }) ?? true,
              value.workspace.map(absolutePath) ?? true else { throw Rejection.invalidInput }
        if let sessions = value.nativeSessions {
            guard Set(sessions.keys).isSubset(of: ["codex", "claude", "chatgpt", "local"]), sessions.values.allSatisfy(id) else { throw Rejection.invalidIdentity }
        }
        if let preference = value.providerPreference {
            guard ["auto", "codex", "claude", "chatgpt", "local", "gpt-chat", "claude-chat"].contains(preference) else { throw Rejection.invalidConfiguration }
        }
        if let policy = value.policy {
            guard isHash(policy.sourceSHA256), isHash(policy.projectionSHA256), policy.projectionSHA256 == value.policySHA256,
                  digest(Data(policy.text.utf8)) == policy.projectionSHA256, text(policy.text, max: 256_000) else { throw Rejection.invalidHash }
        }
        if let host = value.hostContext {
            try validate(host)
            guard digest(try encode(host)) == value.sourceFingerprint else { throw Rejection.invalidHash }
        }
        if let routing = value.coreRouting {
            guard value.mode == .explicitRoutingTest, let host = value.hostContext else { throw Rejection.invalidInput }
            try validateCoreRouting(routing, host: host, taskID: value.taskID, request: value.request,
                requestSHA256: value.requestSHA256, policySHA256: value.policySHA256)
        }
    }
    /// Native revalidation uses the original text and the SAME compiler. It
    /// neither contacts a model nor grants a new execution capability.
    public static func validateCoreRouting(_ routing: CoreRouting, host: HostContext, taskID: String,
                                          request: String, requestSHA256: String, policySHA256: String) throws {
        guard routing.schema == 1, routing.originalMode == .auto,
              isHash(routing.originalSourceFingerprint), isHash(routing.resolutionSHA256),
              routing.modelAnswer.map({ $0.utf8.count <= 4_096 }) ?? true,
              host.providerPreference == "auto", host.requireReadOnly,
              let routes = host.explicitRoutes, !routes.isEmpty else { throw Rejection.invalidInput }
        var originalHost = host
        originalHost.explicitRoutes = nil; originalHost.explicitRoutesBestEffort = nil
        originalHost.providerPreference = routing.originalProviderPreference
        originalHost.requireReadOnly = routing.originalRequireReadOnly
        try validate(originalHost)
        guard digest(try encode(originalHost)) == routing.originalSourceFingerprint,
              digest(Data(request.utf8)) == requestSHA256 else { throw Rejection.invalidHash }
        let compiled = try RCCCoreRoutingCompiler.compile(taskID: taskID, request: request,
            requestSHA256: requestSHA256, policySHA256: policySHA256,
            sourceFingerprint: routing.originalSourceFingerprint, modelAnswer: routing.modelAnswer)
        guard compiled.kind == .routes, compiled.routes == routes,
              compiled.bestEffort == (host.explicitRoutesBestEffort == true),
              try compiled.resolutionSHA256(modelAnswer: routing.modelAnswer) == routing.resolutionSHA256
        else { throw Rejection.invalidPlan }
    }
    public static func validate(_ value: HostContext) throws {
        guard absolutePath(value.workspace), value.context.map({ $0.utf8.count <= 500_000 && !$0.contains("\0") }) ?? true,
              ["auto", "codex", "claude", "chatgpt", "local", "gpt-chat", "claude-chat"].contains(value.providerPreference),
              value.codexSessionID.map(id) ?? true, value.claudeSessionID.map(id) ?? true,
              value.conversationID.map({ UUID(uuidString: $0) != nil }) ?? true,
              value.submissionID.map({ UUID(uuidString: $0) != nil }) ?? true else { throw Rejection.invalidInput }
        if let plan = value.capacityPlan { guard plan.isValid else { throw Rejection.invalidInput } }
        if let routes = value.explicitRoutes {
            guard routes.count <= 8, routes.allSatisfy({ text($0.instruction, max: 12_000) }),
                  Set(routes.map { $0.surface.rawValue + "\0" + $0.instruction }).count == routes.count else { throw Rejection.invalidInput }
        }
        // Best effort is a property of a route list, and only ever "true".
        if let bestEffort = value.explicitRoutesBestEffort {
            guard bestEffort, value.explicitRoutes != nil else { throw Rejection.invalidInput }
        }
        if let policy = value.ownerPolicy {
            guard policy.schema == 1, isHash(policy.sourceSHA256), isHash(policy.projectionSHA256),
                  policy.sourceFile == policy.sourceSHA256 + ".txt", policy.checkedAt.isFinite,
                  text(policy.projection, max: 24_000), text(policy.routing, max: 3_000),
                  digest(Data((policy.routing + "\n" + policy.projection).utf8)) == policy.projectionSHA256 else { throw Rejection.invalidHash }
        }
    }
    public static func validate(_ value: ExactConfig) throws {
        guard text(value.accountID, max: 256), text(value.model, max: 256), isHash(value.configurationSHA256),
              value.scope == value.permissionProfile, unique(value.tools, max: 128), paths(value.allowedPaths) else { throw Rejection.invalidConfiguration }
        let compatible: Bool
        switch (value.surface, value.transport, value.quotaPool) {
        case (.local, .local, .none): compatible = true
        case (.codex, .codexAppServer, .openAICodex), (.gptChat, .codexAppServer, .openAICodex): compatible = true
        case (.claude, .claudeCLI, .anthropicShared), (.claudeChat, .claudeCLI, .anthropicShared),
             (.claudeChat, .claudeService, .anthropicShared): compatible = true
        case (.chatgpt, .chatGPTService, .openAIChat): compatible = true
        default: compatible = false
        }
        guard compatible else { throw Rejection.unsupportedBilling }
        // Stage 5: a pool instance names the row's own account.
        if let account = value.quotaPoolAccount {
            guard account == value.accountID, instanceFamilies.contains(value.quotaPool) else { throw Rejection.unsupportedBilling }
        }
        if value.surface == .chatgpt || value.surface == .gptChat || value.surface == .claudeChat {
            guard value.scope == .readOnly, value.tools.isEmpty else { throw Rejection.invalidConfiguration }
        }
    }
    public static func validate(_ value: Candidate) throws {
        guard id(value.id) else { throw Rejection.invalidIdentity }
        try validate(value.exactConfig)
        // Stage 5: `pool_family` travels with a pool instance and names its family.
        guard value.quotaPoolAccount == nil ? value.poolFamily == nil : value.poolFamily == value.quotaPool else {
            throw Rejection.unsupportedBilling
        }
        guard timestamps(value.quotaObservedAtMS, value.quotaValidUntilMS),
              timestamps(value.availabilityObservedAtMS, value.availabilityValidUntilMS),
              value.quotaRemainingFraction.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
              value.estimatedCostUnits.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw Rejection.invalidObservation }
        if let q = value.quotaEvidence {
            guard q.observedAtMS > 0, q.observedRemainingFraction.isFinite,
                  (0...1).contains(q.observedRemainingFraction),
                  q.freshUntilMS == q.observedAtMS + 120_000,
                  q.retentionUntilMS == q.observedAtMS + 600_000,
                  q.resetAtMS.map({ $0 > q.observedAtMS }) ?? true,
                  q.capacityFraction.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
                  q.limitingResetAtMS.map({ $0 > q.observedAtMS }) ?? true,
                  value.quotaPool != .none && value.quotaPool != .unknown else { throw Rejection.invalidObservation }
        }
        if value.quotaRemainingFraction != nil && value.quotaObservedAtMS == nil { throw Rejection.invalidObservation }
        if value.availability != .unknown && value.availabilityObservedAtMS == nil { throw Rejection.invalidObservation }
    }
    private static func validExclusionPools(_ e: Exclusion) -> Bool {
        guard let pools = e.pools else { return true }
        return e.reason == "reference_unavailable" && !pools.isEmpty && pools.count <= 32 && Set(pools).count == pools.count &&
            pools.allSatisfy { PoolField(wire: $0).map { $0.account != nil && ($0.family == .openAICodex ? "codex" : "claude") == e.provider } ?? false }
    }
    private static func validExclusionModels(_ e: Exclusion) -> Bool {
        guard let models = e.models else { return e.reason != "unprofiled_native_model" }
        return Exclusion.informational.contains(e.reason) && !models.isEmpty && models.count <= 32 &&
            models.count <= e.count && Set(models).count == models.count && models.allSatisfy {
                $0.range(of: #"^[a-z0-9][a-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
            }
    }
    public static func validate(_ value: Catalog, request: Request? = nil) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard id(value.taskID), isHash(value.requestSHA256), value.candidates.count <= 1024,
              Set(value.candidates.map(\.id)).count == value.candidates.count else { throw Rejection.invalidIdentity }
        if let request { guard value.taskID == request.taskID && value.requestSHA256 == request.requestSHA256 else { throw Rejection.invalidIdentity } }
        // Release 7a: a tier-named catalog is uniform (every Codex row carries its tier, no other row one); an
        // un-named catalog has no tier anywhere.
        guard value.serviceTier.map({ ["default", "priority", "ultrafast"].contains($0) }) ?? true,
              value.candidates.allSatisfy({ $0.serviceTier == ($0.transport == .codexAppServer ? value.serviceTier : nil) }) else {
            throw Rejection.invalidObservation
        }
        if let owner = value.claudeSessionAccountID { guard validPoolAccount(owner) else { throw Rejection.invalidObservation } }
        if let exclusions = value.exclusions {
            guard !exclusions.isEmpty, exclusions.count <= 32,
                  Set(exclusions.map { $0.provider + "\0" + $0.reason }).count == exclusions.count,
                  exclusions.allSatisfy({ Exclusion.providers.contains($0.provider) && Exclusion.reasons.contains($0.reason) &&
                      (1...10_000).contains($0.count) && validExclusionModels($0) && validExclusionPools($0) }) else { throw Rejection.invalidObservation }
        }
        func validIntent(_ intent: RoutingIntentConstraint) -> Bool {
            (intent.effort != nil || intent.modelFamily != nil || intent.exactModel != nil) &&
                (intent.effort.map({ RoutingIntentConstraint.efforts.contains($0) }) ?? true) &&
                (intent.modelFamily.map({ $0.range(of: "^[a-z][a-z0-9]{1,31}$", options: .regularExpression) != nil }) ?? true) &&
                // S6-L27: an exact model is a bounded name and never comes with a family.
                (intent.exactModel.map({ text($0, max: 256) && intent.modelFamily == nil }) ?? true) &&
                // S6-L42: only a route's own words carry an unavailable sentence.
                intent.unavailable == nil
        }
        // Lead decision S6-L42 (release 6b fix round 3): one route's own words.
        // Without an exact model or a sentence: the two legacy keys, as before.
        // With an exact model: never a family word; its effort is v2's reading
        // (any known effort, or none = that model's native ceiling). The
        // sentence of a route the host states unavailable is one bounded
        // line, beside an exact model or alone (no effort, no family).
        func validRouteIntent(_ intent: RoutingIntentConstraint) -> Bool {
            guard intent.exactModel != nil || intent.unavailable != nil else { return validIntent(intent) }
            return intent.modelFamily == nil &&
                (intent.effort.map({ intent.exactModel != nil && Effort(rawValue: $0) != nil }) ?? true) &&
                (intent.exactModel.map({ text($0, max: 256) }) ?? true) &&
                (intent.unavailable.map({ text($0, max: RoutingIntentConstraint.maximumUnavailableBytes) &&
                    $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) })
                }) ?? true)
        }
        if let v2 = value.routingIntentV2 {
            guard v2.valid, v2.state == "resolved", value.routingIntent == nil,
                  value.nativeReferenceEfforts != nil, value.modelTiers != nil,
                  request.map({ $0.mode == .auto && $0.routingIntentPolicyVersion == RoutingIntentV2.version }) ?? false
            else { throw Rejection.invalidObservation }
        } else if request?.routingIntentPolicyVersion != nil { throw Rejection.invalidObservation }
        if let intent = value.routingIntent, !validIntent(intent) { throw Rejection.invalidObservation }
        if let intents = value.explicitRouteIntents {
            // One entry per route of the explicit route test (at most 8).
            // S6-L42: a route's own words carry the exact model it names
            // (fix round 2 read exact ids in the whole request only).
            guard (1...8).contains(intents.count), intents.allSatisfy({ $0.map { validRouteIntent($0) } ?? true }),
                  request.map({ $0.mode == .explicitRoutingTest && $0.hostContext?.explicitRoutes?.count == intents.count }) ?? true
            else { throw Rejection.invalidObservation }
        }
        // Lead decision S6-L20: one entry per offering provider pool (family
        // or instance), each a set of that pool's own offered model names.
        if let named = value.referenceModels {
            var offered: [String: Set<String>] = [:]
            for candidate in value.candidates where [.openAICodex, .anthropicShared].contains(candidate.quotaPool) {
                offered[candidate.quotaPoolField.wire, default: []].insert(candidate.model)
            }
            guard !value.candidates.isEmpty, Set(named.keys) == Set(offered.keys), named.allSatisfy({ pool, names in
                names.count <= 32 && Set(names).count == names.count && names.allSatisfy { offered[pool]?.contains($0) == true }
            }) else { throw Rejection.invalidObservation }
        }
        // S6-L26: only in an explicit route test, offered models only.
        if let excluded = value.familyWordExcludedModels {
            let models = Set(value.candidates.map(\.model))
            guard value.explicitRouteIntents != nil, !excluded.isEmpty, excluded.count <= 64, Set(excluded).count == excluded.count,
                  excluded.allSatisfy({ text($0, max: 256) && models.contains($0) }),
                  request.map({ $0.mode == .explicitRoutingTest }) ?? true else { throw Rejection.invalidObservation }
        }
        if let scores = value.quotaScores {
            let models = Set(value.candidates.map(\.model))
            guard scores.count <= 256, scores.allSatisfy({ text($0.key, max: 256) && models.contains($0.key) &&
                (0...1_000_000_000).contains($0.value) }) else { throw Rejection.invalidObservation }
        }
        func provider(_ candidate: Candidate) -> String? {
            switch candidate.quotaPool {
            case .openAICodex: return "codex"
            case .anthropicShared: return "claude"
            default: return nil
            }
        }
        // K14: an informational exclusion names a provider whose offered rows
        // include a model with no provider-stated tier on a tiered catalog.
        if let exclusions = value.exclusions {
            for exclusion in exclusions where exclusion.reason == "unclassified_model" {
                guard let tiers = value.modelTiers, value.candidates.contains(where: {
                    provider($0) == exclusion.provider && tiers[$0.model] == nil
                }) else { throw Rejection.invalidObservation }
            }
        }
        // R9: reference_succession is never a reason to reject a catalog (fix
        // F14, LEAD-DECISION-3B decision 25): decodeCatalog drops an invalid
        // one with a diagnostic (`validReferenceSuccession`) and Core drops it
        // again on its side; either way the pool takes the dormant path.
        if let native = value.nativeReferenceEfforts {
            let efforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "ultracode"]
            var represented: [String: Set<String>] = [:]
            for candidate in value.candidates {
                if let provider = provider(candidate) { represented[provider, default: []].insert(candidate.model) }
            }
            guard Set(native.keys).isSubset(of: ["codex", "claude"]),
                  native.values.reduce(0, { $0 + $1.count }) <= 256,
                  native.allSatisfy({ provider, models in
                      represented[provider] != nil && models.allSatisfy { model, effort in
                          text(model, max: 256) && represented[provider]?.contains(model) == true && efforts.contains(effort)
                      }
                  }), value.candidates.allSatisfy({ candidate in
                      guard let provider = provider(candidate) else { return true }
                      guard let ceiling = native[provider]?[candidate.model],
                            let ceilingRank = efforts.firstIndex(of: ceiling),
                            let offeredRank = efforts.firstIndex(of: candidate.effort.rawValue) else { return false }
                      return ceilingRank >= offeredRank
                  }) else { throw Rejection.invalidObservation }
        }
        if let tiers = value.modelTiers {
            // Only provider-stated tiers of models this catalog actually offers.
            let models = Set(value.candidates.map(\.model))
            guard tiers.count <= 256, tiers.allSatisfy({ text($0.key, max: 256) && models.contains($0.key) &&
                ModelTier(rawValue: $0.value) != nil }) else { throw Rejection.invalidObservation }
        }
        try validateAdmissionFacts(value, request: request)
        // An empty catalog must say why; otherwise it is a malformed binding.
        // An informational reason explains no hold (K14).
        guard !value.candidates.isEmpty ||
              value.exclusions?.contains(where: { !Exclusion.informational.contains($0.reason) }) == true
        else { throw Rejection.invalidIdentity }
        for candidate in value.candidates { try validate(candidate) }
    }
    /// Build 407: the admission facts travel together (owner_scope,
    /// chat_lane_eligible, request_class) and agree with each other and the
    /// request; a contract, certificate or pin exists only beside them and
    /// keys this request (and its class) only.
    static func validateAdmissionFacts(_ value: Catalog, request: Request?) throws {
        let facts = [value.ownerScope != nil, value.chatLaneEligible != nil, value.requestClass != nil]
        guard facts.allSatisfy({ $0 }) || !facts.contains(true) else { throw Rejection.invalidObservation }
        guard let requestClass = value.requestClass, let ownerScope = value.ownerScope, let chat = value.chatLaneEligible else {
            guard value.taskContract == nil, value.classCertificates == nil, value.classProviderPins == nil,
                  value.requestProfile == nil, value.capabilityRoutes == nil, value.routingLaw == nil else {
                throw Rejection.invalidObservation
            }
            return
        }
        // Build 441: a request profile is structurally valid (enums, schema,
        // policy, sorted unique signals, a difficulty exactly for an answer;
        // part 2: its classifier provenance and task type both or neither).
        if let profile = value.requestProfile, !profile.valid { throw Rejection.invalidObservation }
        // Build 447: the routing law's switch and reading are structurally valid.
        if let law = value.routingLaw, !law.valid { throw Rejection.invalidObservation }
        // Build 442: capability routes are structurally valid and exist only
        // beside a profile whose local-classifier domain is their category.
        // DESIGN-4: or the `broad` category, with no domain read (a keyword
        // profile, a `general` reading, a model not qualified to read one) or
        // a writing reading that asks for no deliverable.
        if let routes = value.capabilityRoutes {
            guard routes.valid, let profile = value.requestProfile, profile.classifier != nil,
                  routes.category == (profile.domain?.rawValue ?? CapabilityRoutes.broadCategory) ||
                    (routes.category == CapabilityRoutes.broadCategory && profile.domain == .writing) else {
                throw Rejection.invalidObservation
            }
        }
        switch requestClass {
        case .writer: guard ownerScope == .workspaceWrite, !chat else { throw Rejection.invalidObservation }
        case .chatExplanatory, .textOperation: guard chat else { throw Rejection.invalidObservation }
        case .readonlyLookup, .readonlyMaterial, .explicitRoute: break
        }
        if let request {
            guard (requestClass == .explicitRoute) == (request.mode == .explicitRoutingTest),
                  requestClass != .writer || request.hostContext?.requireReadOnly != true,
                  requestClass != .readonlyMaterial || !request.materialRefs.isEmpty else { throw Rejection.invalidObservation }
        }
        if let contract = value.taskContract {
            guard contract.bindingsChecked, contract.objectiveSHA256 == value.requestSHA256,
                  [contract.contractSHA256, contract.contextSHA256, contract.startTreeSHA256,
                   contract.referencePolicySHA256].allSatisfy(isHash),
                  contract.sourceSHA256.map(isHash) ?? true, contract.validUntilMS > 0,
                  (contract.executionIsolation == nil) == (contract.executionIsolationSHA256 == nil),
                  contract.executionIsolation == nil || (contract.executionIsolation == "codex_fresh_local_effects_v1" && contract.executionIsolationSHA256.map(isHash) == true),
                  contract.executionIsolation == nil || contract.sourceSHA256 == nil else { throw Rejection.invalidObservation }
            guard (contract.stagedWriterEnvelopeSHA256 == nil) == (contract.stagedWriterBaseSHA256 == nil),
                  contract.stagedWriterEnvelopeSHA256 == nil || (contract.stagedWriterEnvelopeSHA256.map(isHash) == true &&
                    contract.stagedWriterBaseSHA256.map(isHash) == true && contract.coverage == .full &&
                    contract.scope == .workspaceWrite && contract.sourceSHA256 == nil &&
                    contract.executionIsolation == "codex_fresh_local_effects_v1" &&
                    contract.stagedWriterEnvelopeSHA256 == contract.executionIsolationSHA256) else { throw Rejection.invalidObservation }
            if let collection = contract.ownerCollection {
                guard contract.coverage == .full, contract.scope == .readOnly, collection.schema == 1,
                    collection.kind == "independent_readonly_json_v1", isHash(collection.manifestSHA256),
                    (2...8).contains(collection.obligations.count),
                    unique(collection.obligations.map(\.id)), unique(collection.obligations.map(\.instruction)),
                    collection.obligations.allSatisfy({ o in
                        id(o.id) && text(o.instruction, max: 12_000) && o.requestUTF8Start >= 0 &&
                        o.requestUTF8End > o.requestUTF8Start && o.sourcePaths.count == o.sourceSHA256s.count &&
                        !o.sourcePaths.isEmpty && o.sourcePaths.count <= 128 && unique(o.sourcePaths) &&
                        o.sourcePaths.allSatisfy({ text($0, max: 4_096) && !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") && !$0.split(separator: "/").contains(".") }) && o.sourceSHA256s.allSatisfy(isHash) &&
                        isHash(o.contractSHA256) && isHash(o.verifierSHA256) && !o.requiredCheckIDs.isEmpty &&
                        o.requiredCheckIDs.count <= 64 && unique(o.requiredCheckIDs) &&
                        o.requiredCheckIDs.allSatisfy({ text($0, max: 128) }) && o.validUntilMS > 0
                    }) else { throw Rejection.invalidObservation }
                if let request {
                    let bytes = Data(request.request.utf8)
                    var end = 0
                    for o in collection.obligations {
                        guard o.requestUTF8Start >= end, o.requestUTF8End <= bytes.count,
                              Data(bytes[o.requestUTF8Start..<o.requestUTF8End]) == Data(o.instruction.utf8)
                        else { throw Rejection.invalidObservation }
                        end = o.requestUTF8End
                    }
                }
            }
            if let request {
                guard contract.referencePolicySHA256 == request.policySHA256,
                      contract.contextSHA256 == digest(Data((request.hostContext?.context ?? "").utf8)),
                      contract.executionIsolation == nil || (request.hostContext?.codexSessionID == nil &&
                        (request.nativeSessions == nil || request.nativeSessions?.isEmpty == true)) else {
                    throw Rejection.invalidObservation
                }
            }
        }
        if let certificates = value.classCertificates {
            guard certificates.count == 1, requestClass.certifiable,
                  let certificate = certificates[requestClass.rawValue], validClassCertificate(certificate) else {
                throw Rejection.invalidObservation
            }
        }
        if let pins = value.classProviderPins {
            guard pins.count == 1, requestClass != .explicitRoute, let pin = pins[requestClass.rawValue],
                  Exclusion.providers.contains(pin) else { throw Rejection.invalidObservation }
        }
    }
    /// One class certificate's own shape (the signed table and the catalog share it).
    public static func validClassCertificate(_ value: ClassCertificate) -> Bool {
        id(value.certificateID) && Exclusion.providers.contains(value.provider) && text(value.model, max: 256) &&
            value.effort != .none && isHash(value.measurementSHA256) &&
            value.formatCheck.range(of: "^[a-z][a-z0-9_]{0,63}$", options: .regularExpression) != nil
    }
    public static func validate(_ value: Plan, catalog: Catalog? = nil,
                                context: PlanValidationContext = .authored) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard id(value.taskID), isHash(value.requestSHA256), !value.nodes.isEmpty, value.nodes.count <= maximumNodes,
              Set(value.nodes.map(\.id)).count == value.nodes.count else { throw Rejection.invalidPlan }
        let ids = Set(value.nodes.map(\.id))
        for node in value.nodes {
            guard id(node.id), id(node.candidateID), text(node.instruction), unique(node.dependencies, max: maximumNodes),
                  !node.dependencies.contains(node.id), Set(node.dependencies).isSubset(of: ids),
                  paths(node.ownedPaths), unique(node.contextRefs) else { throw Rejection.invalidPlan }
            if node.scope == .readOnly && !node.ownedPaths.isEmpty { throw Rejection.invalidPlan }
            if let catalog {
                guard value.taskID == catalog.taskID, value.requestSHA256 == catalog.requestSHA256,
                      let candidate = catalog.candidates.first(where: { $0.id == node.candidateID }), candidate.scope == node.scope,
                      node.kind != .deterministic || candidate.transport == .local,
                      node.ownedPaths.allSatisfy({ path in candidate.allowedPaths.contains { $0 == "**" || path == $0 || path.hasPrefix($0 + "/") } }) else { throw Rejection.invalidPlan }
            }
        }
        var finished = Set<String>()
        while finished.count < ids.count {
            let ready = value.nodes.filter { !finished.contains($0.id) && Set($0.dependencies).isSubset(of: finished) }
            guard !ready.isEmpty else { throw Rejection.invalidPlan }
            finished.formUnion(ready.map(\.id))
        }
        let byID = Dictionary(uniqueKeysWithValues: value.nodes.map { ($0.id, $0) })
        if context == .hostBoundExplicitRoutes {
            guard value.nodes.allSatisfy({ $0.dependencies.isEmpty && $0.kind == .agent }) else {
                throw Rejection.invalidPlan
            }
            if case .node = value.finalNodeID { throw Rejection.invalidPlan }
        }
        switch value.finalNodeID {
        case .absent:
            // Do not infer a sink, final worker or output order for old graphs.
            guard value.nodes.count == 1 || context == .hostBoundExplicitRoutes else { throw Rejection.invalidPlan }
        case .collection:
            guard context == .hostBound || value.nodes.allSatisfy({ $0.dependencies.isEmpty }) else {
                throw Rejection.invalidPlan
            }
        case .node(let final):
            guard id(final), ids.contains(final) else { throw Rejection.invalidPlan }
            var frontier = [final], covered = Set<String>()
            while let next = frontier.popLast() {
                if covered.insert(next).inserted { frontier += byID[next]?.dependencies ?? [] }
            }
            guard covered == ids else { throw Rejection.invalidPlan }
        }
        func precedes(_ earlier: String, _ later: String) -> Bool {
            var frontier = byID[later]?.dependencies ?? [], visited = Set<String>()
            while let next = frontier.popLast() {
                if next == earlier { return true }
                if visited.insert(next).inserted { frontier += byID[next]?.dependencies ?? [] }
            }
            return false
        }
        func overlaps(_ left: String, _ right: String) -> Bool {
            let a = left.hasSuffix("/") ? String(left.dropLast()) : left
            let b = right.hasSuffix("/") ? String(right.dropLast()) : right
            return a == "**" || b == "**" || a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
        }
        for index in value.nodes.indices {
            for other in value.nodes.indices where other > index {
                let a = value.nodes[index], b = value.nodes[other]
                if a.scope == .workspaceWrite && b.scope == .workspaceWrite &&
                    a.ownedPaths.contains(where: { p in b.ownedPaths.contains(where: { overlaps(p, $0) }) }) {
                    guard precedes(a.id, b.id) || precedes(b.id, a.id) else { throw Rejection.invalidPlan }
                }
            }
        }
    }
    public static func validate(_ value: ExecutionTicket, candidate: Candidate? = nil, request: Request? = nil) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard [value.taskID, value.nodeID, value.attemptID, value.candidateID].allSatisfy(id) else { throw Rejection.invalidIdentity }
        guard [value.requestSHA256, value.policySHA256, value.policySourceSHA256, value.sourceFingerprint, value.configurationSHA256].allSatisfy(isHash) else { throw Rejection.invalidHash }
        try validate(value.selectedConfig)
        guard value.configurationSHA256 == value.selectedConfig.configurationSHA256,
              text(value.objective), text(value.instruction), unique(value.contextRefs), paths(value.ownedPaths) else { throw Rejection.invalidInput }
        if value.selectedConfig.scope == .readOnly && !value.ownedPaths.isEmpty { throw Rejection.invalidConfiguration }
        guard (value.executionIsolation == nil) == (value.executionIsolationSHA256 == nil),
              value.executionIsolation == nil || (value.executionIsolation == "codex_fresh_local_effects_v1" &&
                value.executionIsolationSHA256.map(isHash) == true && value.selectedConfig.surface == .codex &&
                value.selectedConfig.transport == .codexAppServer && value.nativeResumeSessionID == nil && value.continuation == nil) else {
            throw Rejection.invalidConfiguration
        }
        guard (value.stagedWriterEnvelopeSHA256 == nil) == (value.stagedWriterBaseSHA256 == nil),
              value.stagedWriterEnvelopeSHA256 == nil || (value.stagedWriterEnvelopeSHA256.map(isHash) == true &&
                value.stagedWriterBaseSHA256.map(isHash) == true && value.selectedConfig.scope == .workspaceWrite &&
                value.selectedConfig.surface == .codex && value.executionIsolation == "codex_fresh_local_effects_v1" &&
                value.stagedWriterEnvelopeSHA256 == value.executionIsolationSHA256 && value.qualityContinuation == nil) else { throw Rejection.invalidConfiguration }
        // K13: no surface enforces child count, child tuple, cancel or child
        // usage before dispatch, so a ticket that allows native sub-agents is
        // refused on every surface (it fails before dispatch).
        if value.allowNativeSubagents == true { throw Rejection.invalidConfiguration }
        if let host = value.hostContext {
            try validate(host)
            guard digest(try encode(host)) == value.sourceFingerprint,
                  !host.requireReadOnly || value.selectedConfig.scope == .readOnly else { throw Rejection.configurationMismatch }
        }
        if let routing = value.coreRouting {
            guard let host = value.hostContext, let original = value.originalRequest,
                  value.selectedConfig.scope == .readOnly,
                  host.explicitRoutes?.contains(where: { $0.surface == value.selectedConfig.surface && $0.instruction == value.instruction }) == true
            else { throw Rejection.configurationMismatch }
            try validateCoreRouting(routing, host: host, taskID: value.taskID, request: original,
                requestSHA256: value.requestSHA256, policySHA256: value.policySHA256)
        }
        if let q = value.qualityContinuation {
            guard q.schema == 1, q.correctiveAttempts == 1, id(q.parentAttemptID), q.parentAttemptID != value.attemptID,
                  value.originalRequest != nil, value.originalObjective != nil,
                  [q.parentNativeReceiptSHA256, q.witnessSHA256, q.expectedWorkspaceAfterSHA256, q.originalInstructionSHA256].allSatisfy(isHash),
                  q.originalInstructionSHA256 == digest(Data(value.instruction.utf8)),
                  [q.parentNativeReceipt, q.witnessPath].allSatisfy({ text($0, max: 4_096) && $0.hasPrefix("/") }),
                  value.selectedConfig.scope == .workspaceWrite, value.selectedConfig.permissionProfile == .workspaceWrite,
                  value.hostContext?.requireReadOnly == false,
                  value.continuation == nil, value.nativeResumeSessionID == nil else { throw Rejection.invalidIdentity }
        }
        if let sessionID = value.nativeResumeSessionID {
            guard id(sessionID), let host = value.hostContext else { throw Rejection.invalidIdentity }
            if let continuation = value.continuation {
                guard continuation.kind == .fullAccessRequired, continuation.nativeSessionID == sessionID else {
                    throw Rejection.configurationMismatch
                }
            } else {
            let sourceSessionID: String?
            switch value.selectedConfig.surface {
            case .codex: sourceSessionID = host.codexSessionID
            case .claude: sourceSessionID = host.claudeSessionID
            default: throw Rejection.configurationMismatch
            }
            guard sourceSessionID == sessionID else { throw Rejection.configurationMismatch }
            }
        }
        if let continuation = value.continuation {
            guard continuation.kind != .both, id(continuation.parentAttemptID),
                  continuation.parentAttemptID != value.attemptID, id(continuation.nativeSessionID),
                  text(continuation.parentNativeReceipt, max: 4_096), continuation.parentNativeReceipt.hasPrefix("/"),
                  text(continuation.protectedRoot, max: 4_096), continuation.protectedRoot.hasPrefix("/"),
                  continuation.sourceHead.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil,
                  [continuation.parentNativeReceiptSHA256, continuation.protectedSourceSHA256,
                   continuation.sourceFingerprint, continuation.requestSHA256].allSatisfy(isHash),
                  continuation.sourceFingerprint == value.sourceFingerprint, continuation.requestSHA256 == value.requestSHA256,
                  value.selectedConfig.scope == .workspaceWrite, value.selectedConfig.permissionProfile == .workspaceWrite,
                  value.selectedConfig.surface == .claude, value.selectedConfig.transport == .claudeCLI,
                  value.hostContext?.requireReadOnly == false,
                  (continuation.kind == .fullAccessRequired ? value.nativeResumeSessionID == continuation.nativeSessionID : value.nativeResumeSessionID == nil)
            else { throw Rejection.configurationMismatch }
        }
        if let original = value.originalRequest {
            guard digest(Data(original.utf8)) == value.requestSHA256 else { throw Rejection.invalidHash }
        }
        if let objective = value.originalObjective { guard text(objective) else { throw Rejection.invalidInput } }
        if let candidate { guard candidate.id == value.candidateID && candidate.exactConfig == value.selectedConfig else { throw Rejection.configurationMismatch } }
        if let request {
            guard value.taskID == request.taskID, value.requestSHA256 == request.requestSHA256,
                  value.policySHA256 == request.policySHA256, value.sourceFingerprint == request.sourceFingerprint,
                  value.originalObjective.map({ $0 == request.objective }) ?? true,
                  request.policy.map({ $0.sourceSHA256 == value.policySourceSHA256 }) ?? true else { throw Rejection.invalidIdentity }
            guard value.originalRequest.map({ $0 == request.request }) ?? true,
                  value.originalObjective.map({ $0 == request.objective }) ?? true,
                  value.hostContext == request.hostContext, value.coreRouting == request.coreRouting else { throw Rejection.invalidIdentity }
        }
    }
    public static func validate(_ value: ExecutionRecord, ticket: ExecutionTicket? = nil) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard [value.taskID, value.nodeID, value.attemptID, value.candidateID].allSatisfy(id), isHash(value.configurationSHA256) else { throw Rejection.invalidIdentity }
        try validate(value.selectedConfig)
        if let ack = value.acknowledgedConfig { try validate(ack) }
        if let observed = value.observedConfig { try validate(observed) }
        guard value.selectedConfig.configurationSHA256 == value.configurationSHA256,
              value.output.map({ $0.utf8.count <= 256_000 && !$0.contains("\0") }) ?? true,
              value.nativeReceipt.map({ text($0, max: 4_096) }) ?? true,
              value.nativeSummary.map({ $0.utf8.count <= 512_000 && !$0.contains("\0") }) ?? true,
              value.error.map({ text($0, max: 8_192) }) ?? true else { throw Rejection.invalidExecutionRecord }
        try value.configuredInputObservation?.validate(ticket: ticket, record: value)
        // 8i H3: the owned-writer attestation is true or absent, and only on a
        // dispatched Codex app-server turn the adapter attested ended.
        if let owned = value.nativeWriterOwned {
            guard owned, value.selectedConfig.surface == .codex, value.selectedConfig.transport == .codexAppServer,
                  value.nativeTurnTerminated == true, value.dispatchStage == .dispatched
            else { throw Rejection.invalidExecutionRecord }
        }
        if let staged = value.stagedWriter {
            guard value.selectedConfig.surface == .codex, value.selectedConfig.scope == .workspaceWrite,
                  text(staged.receiptPath, max: 4_096), staged.receiptPath.hasPrefix("/"), isHash(staged.receiptSHA256),
                  value.handback == nil, value.repairSource == nil else { throw Rejection.invalidExecutionRecord }
            if staged.state == .applied {
                guard value.executionVerified, value.nativeTurnTerminated == true, value.taskVerified,
                      value.operationalQuality?.coverage == .full else { throw Rejection.invalidExecutionRecord }
            } else if staged.state == .discarded {
                // Part W: a provider refusal before any work may also discard the stage.
                guard value.nativeTurnTerminated == true, value.sideEffects == .none, !value.taskVerified,
                      value.error == "native_staged_writer_discarded" ||
                        ([providerQuotaRejectedBeforeExecution, nativeModelUnavailable].contains(value.error) &&
                         value.writeRefusal?.basis == .stagedCopyDiscarded)
                else { throw Rejection.invalidExecutionRecord }
            }
            if let ticket { guard ticket.stagedWriterEnvelopeSHA256 != nil else { throw Rejection.invalidExecutionRecord } }
        } else if let ticket, ticket.stagedWriterEnvelopeSHA256 != nil, value.dispatchStage == .dispatched {
            throw Rejection.invalidExecutionRecord
        }
        if let q = value.operationalQuality {
            guard q.schema == 1, [q.contractSHA256, q.witnessSHA256, q.artifactSHA256, q.workspaceAfterSHA256].allSatisfy(isHash),
                  text(q.witnessPath, max: 4_096), q.witnessPath.hasPrefix("/"),
                  ![.referenceEquivalent, .referenceAbove].contains(q.assessmentState),
                  (q.assessmentState == .taskContractVerified) == value.taskVerified,
                  (0...1).contains(q.correctiveAttempts), q.failedCheckIDs.count <= 128,
                  Set(q.failedCheckIDs).count == q.failedCheckIDs.count, q.failedCheckIDs.allSatisfy({ text($0, max: 256) && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }),
                  q.assessmentState == .mismatch ? !q.failedCheckIDs.isEmpty : q.failedCheckIDs.isEmpty,
                  q.coverage != .partial || ![.taskContractVerified, .referenceEquivalent, .referenceAbove].contains(q.assessmentState),
                  value.nativeTurnTerminated == true, value.executionVerified, value.parityState == .unverified,
                  q.assessmentState != .mismatch || (value.taskQuality == .failed && !value.taskVerified),
                  value.taskQuality != .taskVerified || q.assessmentState == .taskContractVerified,
                  value.handback == nil, value.repairSource == nil else { throw Rejection.invalidExecutionRecord }
        }
        if let ticket {
            guard value.taskID == ticket.taskID, value.nodeID == ticket.nodeID, value.attemptID == ticket.attemptID,
                  value.candidateID == ticket.candidateID, value.configurationSHA256 == ticket.configurationSHA256,
                  value.selectedConfig == ticket.selectedConfig else { throw Rejection.configurationMismatch }
        }
        if value.executionVerified {
            guard value.status == .succeeded, value.nativeReceipt != nil,
                  value.dispatchStage == .dispatched,
                  value.observedConfig.map({ $0 == value.selectedConfig }) ?? true,
                  value.acknowledgedConfig.map({ $0 == value.selectedConfig }) ?? true,
                  value.observedConfig == value.selectedConfig || value.acknowledgedConfig == value.selectedConfig else { throw Rejection.invalidExecutionRecord }
        }
        guard !value.taskVerified || value.executionVerified,
              (value.taskQuality == .taskVerified) == value.taskVerified,
              value.taskQuality != .executionOnly || value.executionVerified,
              (value.parityState != .referenceEquivalent && value.parityState != .referenceAbove) || value.taskVerified else { throw Rejection.invalidExecutionRecord }
        if value.status != .succeeded {
            guard !value.executionVerified, !value.taskVerified,
                  value.parityState == .unverified || value.parityState == .mismatch else { throw Rejection.invalidExecutionRecord }
        }
        if value.dispatchStage == .notDispatched && value.sideEffects != .none { throw Rejection.invalidExecutionRecord }
        if value.status == .effectsUncertain && value.sideEffects == .none { throw Rejection.invalidExecutionRecord }
        // A write is never re-dispatched on a provider's word alone (Part W):
        // the reason on a workspace_write record needs the host's attestation.
        // Stage 6b (S6-10): a model refusal before any work is held to the same rule.
        if value.error == providerQuotaRejectedBeforeExecution || value.error == nativeModelUnavailable {
            guard value.status == .failed, value.dispatchStage == .notDispatched, value.sideEffects == .none,
                  !value.executionVerified, value.nativeReceipt != nil else { throw Rejection.invalidExecutionRecord }
            switch value.selectedConfig.scope {
            case .readOnly: guard value.writeRefusal == nil else { throw Rejection.invalidExecutionRecord }
            case .workspaceWrite:
                // Fix round 2: never the empty input's digest (G3); a staged ticket
                // attests only its discarded stage (G5); never a quality correction's
                // or a continuation's ticket (G1: an earlier attempt may have written).
                guard let refusal = value.writeRefusal, refusal.schema == 1, isHash(refusal.workspaceBeforeSHA256),
                      refusal.workspaceBeforeSHA256 != digest(Data()),
                      refusal.workspaceAfterSHA256 == refusal.workspaceBeforeSHA256,
                      refusal.basis == .stagedCopyDiscarded ? value.stagedWriter?.state == .discarded : value.stagedWriter == nil,
                      ticket.map({ $0.stagedWriterEnvelopeSHA256 == nil || refusal.basis == .stagedCopyDiscarded }) ?? true,
                      ticket.map({ $0.qualityContinuation == nil && $0.continuation == nil }) ?? true
                else { throw Rejection.invalidExecutionRecord }
            }
        } else if value.writeRefusal != nil { throw Rejection.invalidExecutionRecord }
        if value.error == nativeAccountUnavailable {
            guard value.status == .failed, value.dispatchStage == .notDispatched, value.sideEffects == .none,
                  !value.executionVerified, value.nativeReceipt != nil, value.stagedWriter == nil else { throw Rejection.invalidExecutionRecord }
        }
        // Release 8a item I (S6-L37): a pin-guard refusal ran nothing and staged nothing, on a Claude CLI row only.
        if value.error == nativeClaudePinRefused {
            guard value.status == .failed, value.dispatchStage == .notDispatched, value.sideEffects == .none,
                  !value.executionVerified, value.nativeReceipt != nil, value.stagedWriter == nil,
                  value.selectedConfig.transport == .claudeCLI else { throw Rejection.invalidExecutionRecord }
        }
        if value.error == nativeAuthorizationRefused {
            guard value.status == .failed, value.dispatchStage == .notDispatched, value.sideEffects == .none,
                  !value.executionVerified, value.nativeReceipt != nil else { throw Rejection.invalidExecutionRecord }
        }
        if let handback = value.handback {
            guard value.executionVerified, value.status == .succeeded, !value.taskVerified, value.parityState == .unverified,
                  value.selectedConfig.scope == .workspaceWrite, value.selectedConfig.permissionProfile == .workspaceWrite,
                  value.selectedConfig.surface == .claude, value.selectedConfig.transport == .claudeCLI,
                  id(handback.nativeSessionID), handback.parentAttemptID == value.attemptID,
                  handback.exitCode == 0, !handback.cancelled,
                  text(handback.protectedRoot, max: 4_096), handback.protectedRoot.hasPrefix("/"),
                  handback.sourceHead.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil,
                  [handback.protectedSourceSHA256, handback.sourceFingerprint, handback.requestSHA256].allSatisfy(isHash),
                  value.nativeReceipt != nil, value.nativeSummary != nil,
                  value.output.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) == true,
                  ticket.map({ handback.sourceFingerprint == $0.sourceFingerprint && handback.requestSHA256 == $0.requestSHA256 }) ?? true
            else { throw Rejection.invalidExecutionRecord }
        }
        if let source = value.repairSource {
            guard value.executionVerified, value.status == .succeeded, value.handback == nil,
                  value.taskQuality != .failed, value.selectedConfig.scope == .workspaceWrite,
                  value.selectedConfig.permissionProfile == .workspaceWrite,
                  [.codex, .claude].contains(value.selectedConfig.surface),
                  text(source.sourceRoot, max: 4_096), source.sourceRoot.hasPrefix("/"),
                  [source.sourceHead, source.sourceBeforeHead].allSatisfy({ $0.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil }),
                  [source.sourceBeforeSHA256, source.protectedSourceSHA256].allSatisfy(isHash),
                  !source.changedPaths.isEmpty, unique(source.changedPaths), source.changedPaths.count <= 512,
                  source.changedPaths.allSatisfy({ $0.hasPrefix("products/os1-mac-runtime/") && !$0.contains("..") &&
                      text($0, max: 4_096) && $0 != "products/os1-mac-runtime/release" }),
                  ticket.map({ $0.hostContext.map { $0.workspace == source.sourceRoot || $0.workspace.hasPrefix(source.sourceRoot + "/") } == true }) ?? true
            else { throw Rejection.invalidExecutionRecord }
        }
        if let usage = value.usage {
            guard [usage.inputTokens, usage.outputTokens, usage.reasoningTokens, usage.cacheReadTokens,
                   usage.cacheWriteTokens, usage.durationMS].allSatisfy({ $0.map({ $0 >= 0 }) ?? true }),
                  usage.providerCalls.map({ $0 >= 0 }) ?? true,
                  usage.costUnits.map({ $0.isFinite && $0 >= 0 }) ?? true,
                  usage.costUnits == nil || usage.metric.map({ text($0, max: 64) }) == true else { throw Rejection.invalidObservation }
        }
    }
    /// Same strict observation contract at transport and UI boundaries.
    public static func validate(_ usage: ResourceUsageSummary) throws {
        let counts = [usage.totalTokensObserved, usage.localTokensObserved, usage.nativeTokensObserved,
                      usage.planModelCalls, usage.localCallsStarted, usage.localCallsSettled,
                      usage.localWorkerAttempts, usage.nativeAttempts]
        guard usage.schema == 1, counts.allSatisfy({ $0.map { (0...9_007_199_254_740_991).contains($0) } ?? true }),
              usage.localCallsSettled <= usage.localCallsStarted,
              usage.planModelCalls.map({ $0 <= usage.localCallsStarted }) ?? true,
              usage.issues.count <= 64, usage.issues.allSatisfy({ text($0, max: 256) }),
              usage.quotaSavings == "not_measured", usage.cashCost == "not_measured",
              usage.accountingScope == "observed_attempts_as_of_snapshot_not_future_cost" else { throw Rejection.invalidSnapshot }
        if usage.accountingComplete {
            guard usage.issues.isEmpty, let total = usage.totalTokensObserved,
                  let local = usage.localTokensObserved, let native = usage.nativeTokensObserved,
                  total == local + native, usage.planModelCalls != nil,
                  usage.localCallsSettled == usage.localCallsStarted else { throw Rejection.invalidSnapshot }
        } else if usage.totalTokensObserved != nil { throw Rejection.invalidSnapshot }
    }
    public static func validate(_ value: Snapshot) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard id(value.taskID), isHash(value.requestSHA256), value.revision >= 0, value.children.count <= maximumNodes,
              Set(value.children.map(\.id)).count == value.children.count else { throw Rejection.invalidSnapshot }
        if let intent = value.routingIntent {
            guard intent.notices.count <= 32, intent.notices.allSatisfy({ text($0, max: 4_096) }),
                  intent.reason.map({ text($0, max: 4_096) }) ?? true,
                  intent.resolutionSHA256.map(isHash) ?? true else { throw Rejection.invalidSnapshot }
        }
        if let usage = value.resourceUsage { try validate(usage) }
        for child in value.children {
            guard id(child.id), child.attemptID.map(id) ?? true, child.candidateID.map(id) ?? true,
                  child.state != .running || (child.attemptID != nil && child.candidateID != nil) else { throw Rejection.invalidSnapshot }
            if let config = child.selectedConfig { try validate(config) }
            if let requested = child.requestedSurface, let selected = child.selectedConfig,
               requested != selected.surface { throw Rejection.invalidSnapshot }
            if let decision = child.routingDecision {
                // The receipt names the exact row this child is bound to.
                guard id(decision.resolvedCandidateID), decision.resolvedCandidateID == child.candidateID,
                      decision.routeClass.map({ RoutingDecision.routeClasses.contains($0) }) ?? true,
                      decision.tier.map({ ModelTier(rawValue: $0) != nil }) ?? true,
                      text(decision.model, max: 256), text(decision.reason, max: 1_024),
                      decision.quotaRemainingFraction.map({ $0.isFinite && $0 >= 0 && $0 <= 1 }) ?? true,
                      child.selectedConfig.map({ $0.surface == decision.surface && $0.model == decision.model &&
                          $0.effort == decision.effort && $0.quotaPoolField == decision.quotaPoolField }) ?? true
                else { throw Rejection.invalidSnapshot }
                if let ladder = decision.ladder {
                    // Only a graded node is laddered, below its reference, and
                    // it runs either the cheap route or, once, the reference.
                    let order = RCCNativeCatalogBuilder.effortOrder
                    guard decision.routeClass != nil,
                          let cheap = order.firstIndex(of: ladder.cheapEffort.rawValue),
                          let reference = order.firstIndex(of: ladder.referenceEffort.rawValue) else { throw Rejection.invalidSnapshot }
                    switch (ladder.cheapModel, ladder.referenceModel) {
                    case (nil, nil):
                        // The effort ladder: one model, a strictly cheaper effort.
                        guard cheap < reference,
                              decision.effort == ladder.cheapEffort || decision.effort == ladder.referenceEffort
                        else { throw Rejection.invalidSnapshot }
                    case let (cheapModel?, referenceModel?):
                        // A tier route: two distinct model/effort tuples, and
                        // the decision runs exactly one of them.
                        guard text(cheapModel, max: 256), text(referenceModel, max: 256),
                              cheapModel != referenceModel || cheap < reference,
                              (decision.model == cheapModel && decision.effort == ladder.cheapEffort) ||
                                (decision.model == referenceModel && decision.effort == ladder.referenceEffort)
                        else { throw Rejection.invalidSnapshot }
                    default: throw Rejection.invalidSnapshot
                    }
                }
            }
            if let disclosure = child.qualityDisclosure {
                // Disclosed beside a delivered output, never on a held/failed one,
                // and never on a task-verified (completed) task (R6). It names
                // at least one reason: a coverage, a checker state or a failed
                // check (a node verifier's failure has no coverage).
                guard [.completed, .succeeded].contains(child.state), value.state != .completed,
                      disclosure.coverage != nil || disclosure.checker != nil || !disclosure.failedCheckIDs.isEmpty,
                      unique(disclosure.failedCheckIDs, max: 64), disclosure.failedCheckIDs.allSatisfy({ $0.utf8.count <= 256 }),
                      disclosure.witnessSHA256.map(isHash) ?? true else { throw Rejection.invalidSnapshot }
            }
            guard child.instruction.map({ text($0) }) ?? true, child.dependencies.map({ unique($0, max: maximumNodes) }) ?? true,
                  child.startedAtMS.map({ $0 >= 0 }) ?? true, child.finishedAtMS.map({ $0 >= (child.startedAtMS ?? 0) }) ?? true,
                  child.nativeReceipt.map({ text($0, max: 4_096) }) ?? true,
                  child.outputSummary.map({ $0.utf8.count <= 4_096 && !$0.contains("\0") }) ?? true else { throw Rejection.invalidSnapshot }
        }
        if let result = value.result {
            // K12: a failed, held or cancelled task carries a result only as a
            // v2 partial; a v1 host never sees one there.
            guard value.state == .completed || value.state == .returnedUnverified || value.installHandoff != nil ||
                    (result.partial != nil && [.failed, .held, .cancelled].contains(value.state)),
                  text(result.output, max: 256_000),
                  !result.taskVerified || result.executionVerified,
                  !result.executionVerified || result.nativeReceipt != nil || (result.taskVerified && value.children.allSatisfy { $0.selectedConfig?.transport == .local }),
                  (result.parityState != .referenceAbove && result.parityState != .referenceEquivalent) || result.taskVerified else { throw Rejection.invalidSnapshot }
            if let quality = result.taskQuality { guard (quality == .taskVerified) == result.taskVerified else { throw Rejection.invalidSnapshot } }
            guard result.nativeSummary.map({ $0.utf8.count <= 512_000 && !$0.contains("\0") }) ?? true,
                  result.nativeSummaries.map({ $0.count <= maximumNodes && $0.allSatisfy { $0.utf8.count <= 512_000 && !$0.contains("\0") } }) ?? true else { throw Rejection.invalidSnapshot }
            if let partial = result.partial { try validate(partial, of: result, in: value) }
        }
        if value.state == .completed { guard value.result?.taskVerified == true && value.error == nil else { throw Rejection.invalidSnapshot } }
        if value.state == .returnedUnverified { guard let result = value.result, !result.taskVerified, result.parityState == .unverified else { throw Rejection.invalidSnapshot } }
        if let handoff = value.installHandoff {
            try validate(handoff)
            guard handoff.taskID == value.taskID, handoff.requestSHA256 == value.requestSHA256,
                  value.children.contains(where: { $0.id == handoff.nodeID }),
                  value.result?.taskVerified != true, value.state != .completed else { throw Rejection.invalidSnapshot }
        }
        if value.state == .awaitingInstall {
            guard value.installHandoff?.state == .staged, value.result?.taskVerified != true else { throw Rejection.invalidSnapshot }
        }
        guard value.error.map({ text($0, max: 8_192) }) ?? true else { throw Rejection.invalidSnapshot }
        if let refusal = value.refusal {
            // Release 3c (Part D): an unresolved reading is terminal and ran
            // nothing; a builder failure keeps its held catalog_failed state.
            // Release 7b: a named speed that cannot run here is final too (`explicit_constraint_unavailable`, failed).
            let final = value.state == .failed && value.error == refusal.kind && value.children.isEmpty && value.result == nil
            guard catalogRefusalKinds.contains(refusal.kind), text(refusal.message, max: 2_048),
                  refusal.kind == "intent_unresolved" ? final
                    : (value.state == .held && value.error == "catalog_failed") ||
                      (refusal.kind == "explicit_constraint_unavailable" && final) else { throw Rejection.invalidSnapshot }
        }
        if let skipped = value.skippedRoutes {
            guard !skipped.isEmpty, skipped.count <= 8,
                  skipped.allSatisfy({ text($0.instruction, max: 12_000) && text($0.reason, max: 1_024) }) else { throw Rejection.invalidSnapshot }
        }
    }
    /// The result contract versions a host may request (nil = 1).
    public static let resultContractVersions: Set<Int> = [1, 2]
    /// K14: the reason token Core appends to a model-backed child's PUBLIC
    /// routing decision while its catalog offers an unclassified model
    /// (`unclassified_model`). The stored decision and the ledger are unchanged.
    public static let referenceReviewToken = "reference_review_required"
    /// K14: one routing notice for a delivered answer while an unclassified
    /// new model is offered. Delivered means a whole answer (completed,
    /// returned_unverified or an install handoff: its completed children) or a
    /// typed partial (the children it carries). Only a delivered child that ran
    /// on a model (not a local row) and whose public reason carries the exact
    /// token counts. It discloses that the reference stays the existing
    /// classified model (the escalation reference of a certified descent too);
    /// it never says which row produced the answer and never claims anything
    /// about the new model.
    public static func referenceReviewNotice(_ snapshot: Snapshot) -> String? {
        let delivered: (ChildSnapshot) -> Bool
        if let partial = snapshot.result?.partial {
            let carried = Set(partial.nodes.map(\.nodeID))
            delivered = { carried.contains($0.id) }
        } else if [.completed, .returnedUnverified, .awaitingInstall].contains(snapshot.state) {
            delivered = { $0.state == .completed || $0.state == .succeeded }
        } else { return nil }
        guard snapshot.children.contains(where: { child in
            delivered(child) && child.selectedConfig.map({ $0.transport != .local }) == true &&
                child.routingDecision?.reason.split(separator: ";").contains(Substring(referenceReviewToken)) == true
        }) else { return nil }
        return os1Tr("분류되지 않은 새 모델이 있어 레퍼런스는 기존 분류 모델로 유지됩니다 · 레퍼런스 검토 필요(ModelTiers 갱신 시 해소)",
                     "An unclassified new model is offered; the reference stays the existing classified model · reference review required (cleared by updating ModelTiers)")
    }
    /// R9: the (successor, bar) a routing reason's `reference_served_by_<successor>_bar_<outgoing>`
    /// token names (Core `lawStandInToken`), matched against the declared pairs only.
    public static func referenceSuccession(reason: String) -> (successor: String, bar: String)? {
        let tokens = Set(reason.split(separator: ";").map(String.init))
        func t(_ model: String) -> String { String(model.map { $0.isLetter && $0.isLowercase || $0.isNumber ? $0 : "_" }) }
        for (provider, successors) in OS1Context.RoutingLaw.referenceSuccessors {
            guard let bar = OS1Context.RoutingLaw.references[provider] else { continue }
            for successor in successors where tokens.contains("reference_served_by_" + t(successor) + "_bar_" + t(bar)) {
                return (successor, bar)
            }
        }
        return nil
    }
    /// Release 8a item I (S6-L37, stage 8): one routing notice when a delivered
    /// answer ran on the candidate Core re-resolved after a pin-guard refusal
    /// (its routing reason carries `re_resolved_after:native_claude_pin_refused`):
    /// the pin check refused the first row, what ran instead, and that the
    /// refused dispatch ran no model. In `language` (the request's; nil: the
    /// interface language). It never says "no model was run": other nodes ran.
    public static let claudePinReResolvedToken = "re_resolved_after:" + nativeClaudePinRefused
    public static func claudePinReResolvedNotice(_ snapshot: Snapshot, language: String? = nil) -> String? {
        let delivered: (ChildSnapshot) -> Bool
        if let partial = snapshot.result?.partial {
            let carried = Set(partial.nodes.map(\.nodeID))
            delivered = { carried.contains($0.id) }
        } else if [.completed, .returnedUnverified, .awaitingInstall].contains(snapshot.state) {
            delivered = { $0.state == .completed || $0.state == .succeeded }
        } else { return nil }
        let ran = snapshot.children.compactMap { child -> String? in
            guard delivered(child), let config = child.selectedConfig,
                  child.routingDecision?.reason.split(separator: ";").contains(Substring(claudePinReResolvedToken)) == true
            else { return nil }
            return config.transport == .local ? "local" : "\(config.model) · \(config.effort.rawValue)"
        }
        guard !ran.isEmpty else { return nil }
        let names = Array(NSOrderedSet(array: ran)).compactMap { $0 as? String }.joined(separator: ", ")
        return OS1ReplyLanguage.pick(
            "Claude CLI 고정본(pin) 확인에서 처음 고른 Claude 실행이 거부돼서 다시 고른 후보(\(names))로 실행했어. " +
                "거부된 실행은 모델을 실행하지 않았어. 고정본 상태는 os1 doctor에서 볼 수 있어.",
            "The pinned Claude CLI check refused the first-choice Claude row at dispatch, so this ran on the re-resolved " +
                "candidate (\(names)). The refused dispatch ran no model. os1 doctor shows the pins.",
            language: language)
    }
    /// R9: one routing notice per delivered answer whose model ran as a
    /// stand-in for its delisted pool reference: it names the model that ran,
    /// its reasoning and the bar's model ("claude-fable-5-2 · max (stand-in for
    /// claude-fable-5-1 · bar claude-fable-5-1)"). Nil otherwise.
    public static func referenceSuccessionNotice(_ snapshot: Snapshot) -> String? {
        let delivered: (ChildSnapshot) -> Bool
        if let partial = snapshot.result?.partial {
            let carried = Set(partial.nodes.map(\.nodeID))
            delivered = { carried.contains($0.id) }
        } else if [.completed, .returnedUnverified, .awaitingInstall].contains(snapshot.state) {
            delivered = { $0.state == .completed || $0.state == .succeeded }
        } else { return nil }
        // Fix F12 (decision 27): an escalation that landed on the stand-in (its
        // ladder's reference is a declared successor and it ran) gets the line
        // too, also for a task escalated before its reason carried the token.
        func escalatedStandIn(_ decision: RoutingDecision?) -> (successor: String, bar: String)? {
            guard let decision, let target = decision.ladder?.referenceModel, decision.model == target else { return nil }
            for (provider, successors) in OS1Context.RoutingLaw.referenceSuccessors where successors.contains(target) {
                if let bar = OS1Context.RoutingLaw.references[provider] { return (target, bar) }
            }
            return nil
        }
        let lines = snapshot.children.compactMap { child -> String? in
            guard delivered(child), let config = child.selectedConfig, config.transport != .local,
                  let pair = child.routingDecision.flatMap({ referenceSuccession(reason: $0.reason) }) ??
                    escalatedStandIn(child.routingDecision),
                  config.model == pair.successor else { return nil }
            return os1Tr("\(pair.successor) · \(config.effort.rawValue) (\(pair.bar) 대신 실행 · 기준 \(pair.bar))",
                         "\(pair.successor) · \(config.effort.rawValue) (stand-in for \(pair.bar) · bar \(pair.bar))")
        }
        return lines.isEmpty ? nil : Array(NSOrderedSet(array: lines)).compactMap { $0 as? String }.joined(separator: "\n")
    }
    /// Stage 5: while several Claude accounts dispatch, the account each
    /// delivered Claude answer ran on, by its label ("Claude account: lua");
    /// a label that may be an email is never shown (the id's first 8
    /// characters instead). Nil for one account (its rows name no instance).
    public static func claudeAccountNotice(_ snapshot: Snapshot, labels: [String: String]) -> String? {
        let delivered: (ChildSnapshot) -> Bool
        if let partial = snapshot.result?.partial {
            let carried = Set(partial.nodes.map(\.nodeID))
            delivered = { carried.contains($0.id) }
        } else if [.completed, .returnedUnverified, .awaitingInstall].contains(snapshot.state) {
            delivered = { $0.state == .completed || $0.state == .succeeded }
        } else { return nil }
        let names = snapshot.children.compactMap { child -> String? in
            guard delivered(child), let config = child.selectedConfig, config.quotaPool == .anthropicShared,
                  let account = config.quotaPoolAccount else { return nil }
            return ProviderPlan.displayLabel(labels[account], limit: 48) ?? String(account.prefix(8))
        }
        guard !names.isEmpty else { return nil }
        let list = Array(NSOrderedSet(array: names)).compactMap { $0 as? String }.joined(separator: ", ")
        return os1Tr("Claude 계정: \(list)", "Claude account: \(list)")
    }
    /// K12b negotiation: a typed partial answers only a request that asked for
    /// result contract v2. A host that did not treats one as a contract breach.
    public static func negotiated(_ snapshot: Snapshot, resultContractVersion version: Int?) -> Bool {
        version == 2 || snapshot.result?.partial == nil
    }
    /// K12: a v2 partial is bound to this task (id, request, a revision it has
    /// reached), covers every child exactly once (completed vs unresolved,
    /// at least one unresolved), and carries each completed node: per carried
    /// node the child's current attempt and a digest of its output. Only a
    /// completed deterministic child (no attempt, a local exact row, not the
    /// local worker model) is carried without an attempt id. Never a
    /// task-verified or reference-parity answer, never an install handoff.
    private static func validate(_ partial: Partial, of result: Result, in value: Snapshot) throws {
        let children = Dictionary(uniqueKeysWithValues: value.children.map { ($0.id, $0) })
        let completed = partial.coverage.completedNodeIDs, unresolved = partial.coverage.unresolvedNodeIDs
        let carried = partial.nodes.map(\.nodeID)
        guard [.returnedUnverified, .failed, .held, .cancelled].contains(value.state), value.installHandoff == nil,
              !result.taskVerified, result.parityState == .unverified,
              result.taskQuality.map({ [.executionOnly, .unverified].contains($0) }) ?? true,
              partial.parent.taskID == value.taskID, partial.parent.requestSHA256 == value.requestSHA256,
              partial.parent.revision > 0, partial.parent.revision <= value.revision,
              (completed + unresolved).allSatisfy(id), !unresolved.isEmpty,
              Set(completed + unresolved).count == completed.count + unresolved.count,
              Set(completed + unresolved) == Set(children.keys),
              completed.allSatisfy({ children[$0].map { [.completed, .succeeded].contains($0.state) } ?? false }),
              unresolved.allSatisfy({ children[$0].map { ![.completed, .succeeded].contains($0.state) } ?? false }),
              !partial.nodes.isEmpty, partial.nodes.count <= maximumNodes, Set(carried).count == carried.count,
              Set(completed).isSubset(of: Set(carried)),
              partial.nodes.allSatisfy({ node in
                  guard let child = children[node.nodeID] else { return false }
                  let attempt = node.attemptID.map { child.attemptID == $0 } ?? (child.attemptID == nil &&
                      [.completed, .succeeded].contains(child.state) && child.selectedConfig.map {
                          $0.surface == .local && $0.transport == .local && $0.quotaPool == .none &&
                              $0.model != RCCNativeCatalogBuilder.localWorkerModel } == true)
                  return attempt && isHash(node.outputSHA256) && (node.nativeReceiptSHA256.map(isHash) ?? true) })
        else { throw Rejection.invalidSnapshot }
    }
    public static func validate(_ value: Event) throws {
        guard value.schema == schema else { throw Rejection.invalidSchema }
        guard id(value.taskID), value.revision >= 0, value.observedAtMS >= 0,
              value.nodeID.map(id) ?? true, value.attemptID.map(id) ?? true else { throw Rejection.invalidIdentity }
        if let snapshot = value.snapshot {
            try validate(snapshot)
            guard snapshot.taskID == value.taskID && snapshot.revision == value.revision else { throw Rejection.invalidSnapshot }
        }
    }
    public static func validate(_ value: InstallHandoff) throws {
        guard value.schema == 1, [value.taskID, value.nodeID, value.parentAttemptID, value.stagedIntentID].allSatisfy(id),
              [value.requestSHA256, value.sourceFingerprint, value.protectedSourceSHA256, value.stagedReceiptSHA256].allSatisfy(isHash),
              value.sourceHead.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil,
              text(value.sourceRoot, max: 4_096), value.sourceRoot.hasPrefix("/"),
              value.installedReceipt.map({ text($0, max: 4_096) && $0.hasPrefix("/") }) ?? true,
              (value.state != .installed || value.installedReceipt != nil),
              (value.state != .staged || value.installedReceipt == nil) else { throw Rejection.invalidSnapshot }
    }

    // Decoders reject unknown fields at EVERY typed nesting boundary, before
    // Codable can ignore them. All external wire ingress must use these APIs.
    private struct Shape: Sendable {
        var keys: Set<String>?
        var children: [String: Shape] = [:]
        var element: (@Sendable () -> Shape)? = nil
        /// A map whose keys are data (e.g. a request class) and whose every value has this shape.
        var values: (@Sendable () -> Shape)? = nil
        /// An array's element bound (stage 5: a catalog's candidates take the catalog bound).
        var maximumElements = 256
        static let leaf = Shape(keys: nil)
        static func object(_ keys: [String], _ children: [String: Shape] = [:]) -> Shape { .init(keys: Set(keys), children: children) }
        static func array(_ shape: Shape, maximum: Int = 256) -> Shape { .init(keys: nil, element: { shape }, maximumElements: maximum) }
        static func map(_ shape: Shape) -> Shape { .init(keys: nil, values: { shape }) }
    }
    private static let configKeys = ["surface", "transport", "account_id", "model", "effort", "tools", "scope", "permission_profile", "quota_pool", "allowed_paths", "configuration_sha256"]
    private static let configShape = Shape.object(configKeys)
    private static let candidateShape = Shape.object(["id"] + configKeys + ["pool_family", "quota_remaining_fraction", "quota_observed_at_ms", "quota_valid_until_ms", "quota_evidence", "quality_state", "estimated_cost_units", "availability", "availability_observed_at_ms", "availability_valid_until_ms", "service_tier"], ["quota_evidence": .object(["observed_at_ms", "observed_remaining_fraction", "fresh_until_ms", "retention_until_ms", "reset_at_ms", "capacity_fraction", "limiting_reset_at_ms"])])
    private static let budgetShape = Shape.object(["max_attempts", "max_parallel", "max_cost_units", "max_duration_ms", "max_native_dispatches", "forbid_model_generation"])
    private static let policyShape = Shape.object(["source_sha256", "projection_sha256", "text"])
    private static let ownerPolicyShape = Shape.object(["schema", "sourceSHA256", "sourceFile", "projectionSHA256", "projection", "sourceID", "sourceModified", "checkedAt", "routing"])
    private static let explicitRouteShape = Shape.object(["surface", "instruction"])
    private static let capacityPlanShape = Shape.object(["codex", "claude"])
    private static let hostShape = Shape.object(["workspace", "context", "provider_preference", "codex_session_id", "claude_session_id", "require_read_only", "owner_policy", "explicit_routes", "conversation_id", "submission_id", "capacity_plan", "explicit_routes_best_effort"], ["owner_policy": ownerPolicyShape, "explicit_routes": .array(explicitRouteShape), "capacity_plan": capacityPlanShape])
    private static let coreRoutingShape = Shape.object(["schema", "original_source_fingerprint", "original_mode", "original_provider_preference", "original_require_read_only", "resolution_sha256", "model_answer"])
    private static let requestShape = Shape.object(["schema", "task_id", "request", "request_sha256", "objective", "policy_sha256", "source_fingerprint", "mode", "material_refs", "budget", "context", "workspace", "native_sessions", "provider_preference", "policy", "host_context", "core_routing", "routing_intent_policy_version", "result_contract_version"], ["budget": budgetShape, "policy": policyShape, "host_context": hostShape, "core_routing": coreRoutingShape])
    private static let exclusionShape = Shape.object(["provider", "reason", "count", "models", "pools"])
    private static let referenceSuccessionShape = Shape.object(["pool", "outgoing", "successor", "reason"])
    private static let routingIntentV2Shape = Shape.object(["version", "allowed_surfaces", "exact_model", "model_family", "effort", "require_native_ceiling", "quality_target", "state"])
    private static let routingIntentShape = Shape.object(["effort", "model_family", "exact_model"])
    /// S6-L42: one route's own words (`explicit_route_intents`).
    private static let routeIntentShape = Shape.object(["effort", "model_family", "exact_model", "unavailable"])
    private static let collectionObligationShape = Shape.object(["id", "instruction", "request_utf8_start", "request_utf8_end", "source_paths", "source_sha256s", "contract_sha256", "verifier_sha256", "required_check_ids", "valid_until_ms"])
    private static let collectionShape = Shape.object(["schema", "kind", "manifest_sha256", "obligations"], ["obligations": .array(collectionObligationShape)])
    private static let taskContractShape = Shape.object(["coverage", "scope", "objective_sha256", "contract_sha256", "context_sha256", "source_sha256", "start_tree_sha256", "reference_policy_sha256", "valid_until_ms", "bindings_checked", "execution_isolation", "execution_isolation_sha256", "staged_writer_envelope_sha256", "staged_writer_base_sha256", "owner_collection"], ["owner_collection": collectionShape])
    private static let classCertificateShape = Shape.object(["certificate_id", "provider", "model", "effort", "format_check", "measurement_sha256"])
    private static let requestProfileShape = Shape.object(["schema", "policy", "answer_kind", "tool_need", "difficulty", "signals", "classifier", "task_type", "domain"])
    private static let capabilityRoutesShape = Shape.object(["schema", "policy", "table_sha256", "category", "choice", "marker", "pools", "broad", "references", "price_basis"], ["pools": .map(.array(.object(["model", "effort"]))), "broad": .map(.array(.object(["model", "effort"]))), "references": .map(.leaf), "price_basis": .object(["table", "active", "compiled"])])
    private static let routingLawPoolShape = Shape.object(["observed_at_ms", "valid_until_ms", "windows", "plan", "plan_source", "plan_label", "account_label", "ordinary_usage_allowed"], ["windows": .array(.object(["used_percent", "resets_at_ms", "window_minutes", "bucket", "applies_to", "scope_label", "share_of_weekly"]))])
    // Release 9a fix 1: `owner_scope` is a routing_law key (RoutingLaw.ownerScope). Without it here the host's own
    // check of the catalog it prints (`os1 rcc-catalog`: decodeCatalog) refused every scoped catalog as unsupportedField.
    // Release 9b: `reading_text` is a routing_law key too (RoutingLaw.readingText).
    private static let routingLawShape = Shape.object(["schema", "policy", "table_sha256", "reader", "reading", "reference_request", "pools", "owner_scope", "reading_text"], ["reading": .object(["task_type", "difficulty", "needs_tools", "domain", "intent", "skills"]), "pools": .map(routingLawPoolShape)])
    private static let catalogShape = Shape.object(["schema", "task_id", "request_sha256", "candidates", "exclusions", "routing_intent", "routing_intent_v2", "model_tiers", "explicit_route_intents", "quota_scores", "native_reference_efforts", "owner_scope", "chat_lane_eligible", "request_class", "task_contract", "class_certificates", "class_provider_pins", "request_profile", "capability_routes", "routing_law", "reference_succession", "claude_session_account_id", "reference_models", "family_word_excluded_models", "service_tier"], ["reference_models": .map(.array(.leaf, maximum: 32)), "family_word_excluded_models": .array(.leaf, maximum: 64), "reference_succession": .array(referenceSuccessionShape), "routing_law": routingLawShape, "candidates": .array(candidateShape, maximum: 1024), "exclusions": .array(exclusionShape), "routing_intent": routingIntentShape, "routing_intent_v2": routingIntentV2Shape, "explicit_route_intents": .array(routeIntentShape), "task_contract": taskContractShape, "class_certificates": .map(classCertificateShape), "request_profile": requestProfileShape, "capability_routes": capabilityRoutesShape])
    private static let nodeShape = Shape.object(["id", "instruction", "dependencies", "kind", "candidate_id", "scope", "owned_paths", "context_refs"])
    private static let planShape = Shape.object(["schema", "task_id", "request_sha256", "nodes", "final_node_id"], ["nodes": .array(nodeShape)])
    private static let handbackShape = Shape.object(["kind", "native_session_id", "protected_root", "source_head", "protected_source_sha256", "source_fingerprint", "request_sha256", "parent_attempt_id", "exit_code", "cancelled", "adoption"])
    private static let repairSourceShape = Shape.object(["source_root", "source_head", "source_before_head", "source_before_sha256", "protected_source_sha256", "source_before_clean", "changed_paths"])
    private static let installHandoffShape = Shape.object(["schema", "task_id", "request_sha256", "node_id", "parent_attempt_id", "source_fingerprint", "source_root", "source_head", "protected_source_sha256", "staged_intent_id", "staged_receipt_sha256", "state", "installed_receipt"])
    private static let continuationShape = Shape.object(["kind", "parent_attempt_id", "parent_native_receipt", "parent_native_receipt_sha256", "native_session_id", "protected_root", "source_head", "protected_source_sha256", "source_fingerprint", "request_sha256"])
    private static let qualityContinuationShape = Shape.object(["schema", "parent_attempt_id", "parent_native_receipt", "parent_native_receipt_sha256", "witness_path", "witness_sha256", "expected_workspace_after_sha256", "original_instruction_sha256", "corrective_attempts"])
    private static let operationalQualityShape = Shape.object(["schema", "coverage", "assessment_state", "contract_sha256", "witness_path", "witness_sha256", "artifact_sha256", "workspace_after_sha256", "failed_check_ids", "corrective_attempts", "local_only_verified"])
    private static let ticketShape = Shape.object(["schema", "task_id", "node_id", "attempt_id", "candidate_id", "request_sha256", "policy_sha256", "policy_source_sha256", "source_fingerprint", "configuration_sha256", "selected_config", "objective", "instruction", "context_refs", "owned_paths", "original_request", "original_objective", "host_context", "native_resume_session_id", "continuation", "core_routing", "quality_continuation", "allow_native_subagents", "execution_isolation", "execution_isolation_sha256", "staged_writer_envelope_sha256", "staged_writer_base_sha256", "service_tier"], ["selected_config": configShape, "host_context": hostShape, "continuation": continuationShape, "core_routing": coreRoutingShape, "quality_continuation": qualityContinuationShape])
    private static let usageShape = Shape.object(["input_tokens", "output_tokens", "reasoning_tokens", "cache_read_tokens", "cache_write_tokens", "provider_calls", "duration_ms", "cost_units", "metric"])
    private static let stagedWriterShape = Shape.object(["state", "receipt_path", "receipt_sha256"])
    private static let configuredBytesShape = Shape.object(["sha256", "utf8_bytes"])
    private static let configuredInputShape = Shape.object(["schema", "kind", "task_id", "node_id", "attempt_id", "candidate_id", "request_sha256", "source_fingerprint", "original_source_fingerprint", "policy_sha256", "policy_source_sha256", "configuration_sha256", "selected_config_sha256", "renderer_id", "harness_sha256", "launch_entry_sha256", "native_binary_sha256", "native_binary_basis", "catalog_sha256", "catalog_observed_at_ms", "prepared_at_ms", "catalog_basis", "channel", "session_state", "delegated_input", "provider_input", "instructions", "base_instructions", "execution_configuration_sha256", "execution_configuration_basis", "input_coverage", "capture_state", "backend_inclusion_verified", "quality_certified", "execution_authorized", "tokenizer_id", "input_tokens", "context_window_tokens", "family", "capacity_upper_bound"], ["delegated_input": configuredBytesShape, "provider_input": configuredBytesShape, "instructions": configuredBytesShape, "base_instructions": configuredBytesShape])
    private static let recordShape = Shape.object(["schema", "task_id", "node_id", "attempt_id", "candidate_id", "configuration_sha256", "selected_config", "acknowledged_config", "observed_config", "status", "output", "execution_verified", "task_verified", "task_quality", "parity_state", "native_receipt", "side_effects", "usage", "error", "dispatch_stage", "native_summary", "handback", "repair_source", "native_turn_terminated", "operational_quality", "staged_writer", "configured_input_observation", "cli_identity", "write_refusal", "native_writer_owned"], ["selected_config": configShape, "acknowledged_config": configShape, "observed_config": configShape, "usage": usageShape, "handback": handbackShape, "repair_source": repairSourceShape, "operational_quality": operationalQualityShape, "staged_writer": stagedWriterShape, "configured_input_observation": configuredInputShape, "cli_identity": .object(["claude_cli_version", "claude_cli_sha256", "requested_model", "reported", "reported_models", "model_substituted"]),
        // Fix round 2 (G2): Part W's attestation, decoded as strictly as the rest.
        "write_refusal": .object(["schema", "basis", "workspace_before_sha256", "workspace_after_sha256"])])
    private static let partialShape = Shape.object(["coverage", "parent", "nodes"], ["coverage": .object(["completed_node_ids", "unresolved_node_ids"]), "parent": .object(["task_id", "request_sha256", "revision"]), "nodes": .array(.object(["node_id", "attempt_id", "output_sha256", "native_receipt_sha256"]))])
    private static let resultShape = Shape.object(["output", "execution_verified", "task_verified", "task_quality", "parity_state", "native_receipt", "native_summary", "native_summaries", "partial"], ["partial": partialShape])
    private static let ladderShape = Shape.object(["cheap_effort", "reference_effort", "cheap_model", "reference_model"])
    private static let routingDecisionShape = Shape.object(["route_class", "resolved_candidate_id", "surface", "model", "effort", "quota_pool", "reason", "quota_remaining_fraction", "ladder", "tier"], ["ladder": ladderShape])
    private static let qualityDisclosureShape = Shape.object(["coverage", "failed_check_ids", "witness_sha256", "checker"])
    private static let childShape = Shape.object(["id", "state", "attempt_id", "candidate_id", "selected_config", "instruction", "dependencies", "started_at_ms", "finished_at_ms", "native_receipt", "output_summary", "requested_surface", "routing_decision", "quality_disclosure"], ["selected_config": configShape, "routing_decision": routingDecisionShape, "quality_disclosure": qualityDisclosureShape])
    private static let skippedRouteShape = Shape.object(["surface", "instruction", "reason"])
    private static let routingIntentSummaryShape = Shape.object(["state", "notices", "reason", "resolution_sha256"])
    private static let resourceUsageShape = Shape.object(["schema", "accounting_complete", "total_tokens_observed", "local_tokens_observed", "native_tokens_observed", "local_calls_started", "local_calls_settled", "local_worker_attempts", "native_attempts", "plan_model_calls", "issues", "quota_savings", "cash_cost", "accounting_scope"])
    private static let snapshotShape = Shape.object(["schema", "task_id", "request_sha256", "state", "revision", "children", "result", "error", "install_handoff", "skipped_routes", "routing_intent", "resource_usage", "refusal"], ["children": .array(childShape), "result": resultShape, "install_handoff": installHandoffShape, "skipped_routes": .array(skippedRouteShape), "routing_intent": routingIntentSummaryShape, "resource_usage": resourceUsageShape, "refusal": .object(["kind", "message"])])
    private static let eventShape = Shape.object(["schema", "task_id", "revision", "type", "node_id", "attempt_id", "observed_at_ms", "snapshot"], ["snapshot": snapshotShape])
    private static func checkShape(_ object: Any, _ shape: Shape, depth: Int = 0) throws {
        guard depth <= 32 else { throw Rejection.oversized }
        if object is NSNull { return }
        if let keys = shape.keys {
            guard let value = object as? [String: Any], Set(value.keys).isSubset(of: keys) else { throw Rejection.unsupportedField }
            for (key, nested) in shape.children { if let child = value[key] { try checkShape(child, nested, depth: depth + 1) } }
        } else if let element = shape.element {
            guard let values = object as? [Any], values.count <= shape.maximumElements else { throw Rejection.invalidInput }
            for child in values { try checkShape(child, element(), depth: depth + 1) }
        } else if let valueShape = shape.values {
            guard let map = object as? [String: Any], map.count <= 256 else { throw Rejection.unsupportedField }
            for child in map.values { try checkShape(child, valueShape(), depth: depth + 1) }
        }
    }
    private static func decode<T: Decodable>(_ type: T.Type, data: Data, shape: Shape) throws -> T {
        guard !data.isEmpty && data.count <= maximumWireBytes else { throw Rejection.oversized }
        let object = try JSONSerialization.jsonObject(with: data)
        var scanner = DuplicateKeyScanner(bytes: Array(data))
        try scanner.scan()
        try checkShape(object, shape)
        return try JSONDecoder().decode(type, from: data)
    }
    /// Foundation decoders accept duplicate JSON keys. Reject them before a
    /// local model's first/last-key ambiguity can select a different config.
    private struct DuplicateKeyScanner {
        let bytes: [UInt8]
        var index = 0
        mutating func spaces() { while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 } }
        mutating func string() throws -> String {
            guard index < bytes.count && bytes[index] == 34 else { throw Rejection.invalidInput }
            let start = index; index += 1
            while index < bytes.count {
                let byte = bytes[index]; index += 1
                if byte == 92 { guard index < bytes.count else { throw Rejection.invalidInput }; index += 1 }
                else if byte == 34 { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<index])) }
            }
            throw Rejection.invalidInput
        }
        mutating func value(depth: Int) throws {
            guard depth <= 32 else { throw Rejection.oversized }
            spaces(); guard index < bytes.count else { throw Rejection.invalidInput }
            switch bytes[index] {
            case 123:
                index += 1; spaces(); var keys = Set<String>()
                if index < bytes.count && bytes[index] == 125 { index += 1; return }
                while true {
                    spaces(); let key = try string(); guard keys.insert(key).inserted else { throw Rejection.unsupportedField }
                    spaces(); guard index < bytes.count && bytes[index] == 58 else { throw Rejection.invalidInput }; index += 1
                    try value(depth: depth + 1); spaces(); guard index < bytes.count else { throw Rejection.invalidInput }
                    let delimiter = bytes[index]; index += 1
                    if delimiter == 125 { return }; guard delimiter == 44 else { throw Rejection.invalidInput }
                }
            case 91:
                index += 1; spaces()
                if index < bytes.count && bytes[index] == 93 { index += 1; return }
                while true {
                    try value(depth: depth + 1); spaces(); guard index < bytes.count else { throw Rejection.invalidInput }
                    let delimiter = bytes[index]; index += 1
                    if delimiter == 93 { return }; guard delimiter == 44 else { throw Rejection.invalidInput }
                }
            case 34: _ = try string()
            default:
                let start = index
                while index < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) { index += 1 }
                guard index > start else { throw Rejection.invalidInput }
            }
        }
        mutating func scan() throws { try value(depth: 0); spaces(); guard index == bytes.count else { throw Rejection.invalidInput } }
    }
    public static func decodeRequest(_ data: Data) throws -> Request { let x = try decode(Request.self, data: data, shape: requestShape); try validate(x); return x }
    public static func decodeCatalog(_ data: Data, request: Request? = nil) throws -> Catalog {
        // Fix G7 (REVIEW-FIX1 N5): the size and duplicate-key gates run on the
        // bytes as received; dropping a malformed field re-serializes, which
        // would otherwise collapse a duplicate key elsewhere into one value.
        guard !data.isEmpty && data.count <= maximumWireBytes else { throw Rejection.oversized }
        var scanner = DuplicateKeyScanner(bytes: Array(data)); try scanner.scan()
        var x = try decode(Catalog.self, data: droppingMalformedReferenceSuccession(data), shape: catalogShape)
        // Fix F14 (decision 25): an invalid reference_succession never rejects
        // a catalog: it is dropped with a diagnostic (R9 dormant), as Core does.
        if let successions = x.referenceSuccession, !validReferenceSuccession(successions, candidates: x.candidates) {
            x.referenceSuccession = nil
            FileHandle.standardError.write(Data("os1 rcc-catalog: reference_succession dropped (invalid); R9 dormant\n".utf8))
        }
        try validate(x, request: request); return x
    }
    /// Fix F14: a `reference_succession` whose JSON is not the contract's shape
    /// (an array of objects with exactly pool, outgoing, successor and reason
    /// strings) is removed before decoding, with the same diagnostic, so the
    /// shape check never rejects the catalog for it. Other bytes are unchanged.
    static func droppingMalformedReferenceSuccession(_ data: Data) -> Data {
        guard data.range(of: Data("\"reference_succession\"".utf8)) != nil,
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let field = object["reference_succession"] else { return data }
        let keys: Set<String> = ["pool", "outgoing", "successor", "reason"]
        if let entries = field as? [[String: Any]],
           entries.allSatisfy({ Set($0.keys) == keys && $0.values.allSatisfy { $0 is String } }) { return data }
        object.removeValue(forKey: "reference_succession")
        FileHandle.standardError.write(Data("os1 rcc-catalog: reference_succession dropped (invalid); R9 dormant\n".utf8))
        return (try? JSONSerialization.data(withJSONObject: object)) ?? data
    }
    /// R9: at most one entry per provider pool; the outgoing id is that pool's
    /// reference and offers no row (delisted); the successor is declared for
    /// it; the only reason is `delisted`.
    public static func validReferenceSuccession(_ successions: [ReferenceSuccession], candidates: [Candidate]) -> Bool {
        let providers = ["openai_codex": "codex", "anthropic_shared": "claude"]
        return (1...2).contains(successions.count) && Set(successions.map(\.pool)).count == successions.count &&
            successions.allSatisfy { entry in
                guard let provider = providers[entry.pool] else { return false }
                return entry.reason == "delisted" && OS1Context.RoutingLaw.references[provider] == entry.outgoing &&
                    OS1Context.RoutingLaw.referenceSuccessors[provider]?.contains(entry.successor) == true &&
                    !candidates.contains(where: { $0.quotaPool.rawValue == entry.pool && $0.model == entry.outgoing })
            }
    }
    public static func decodePlan(_ data: Data, catalog: Catalog? = nil,
                                  context: PlanValidationContext = .authored) throws -> Plan {
        let x = try decode(Plan.self, data: data, shape: planShape)
        try validate(x, catalog: catalog, context: context)
        return x
    }
    public static func decodeTicket(_ data: Data, candidate: Candidate? = nil, request: Request? = nil) throws -> ExecutionTicket { let x = try decode(ExecutionTicket.self, data: data, shape: ticketShape); try validate(x, candidate: candidate, request: request); return x }
    public static func decodeRecord(_ data: Data, ticket: ExecutionTicket? = nil) throws -> ExecutionRecord {
        let x = try decode(ExecutionRecord.self, data: data, shape: recordShape)
        // 8i H3: a JSON null decodes to nil; the attestation is true or absent, never null on the wire.
        if x.nativeWriterOwned == nil, data.range(of: Data("\"native_writer_owned\"".utf8)) != nil,
           (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["native_writer_owned"] != nil {
            throw Rejection.invalidExecutionRecord
        }
        try validate(x, ticket: ticket); return x
    }
    public static func decodeResourceUsageSummary(_ data: Data) throws -> ResourceUsageSummary {
        let x = try decode(ResourceUsageSummary.self, data: data, shape: resourceUsageShape)
        try validate(x); return x
    }
    public static func decodeSnapshot(_ data: Data) throws -> Snapshot { let x = try decode(Snapshot.self, data: data, shape: snapshotShape); try validate(x); return x }
    public static func decodeEvent(_ data: Data) throws -> Event { let x = try decode(Event.self, data: data, shape: eventShape); try validate(x); return x }
    /// For mechanical envelopes: apply the same duplicate-key/size gate before
    /// selecting their strictly named nested typed objects.
    public static func checkedObject(_ data: Data) throws -> [String: Any] {
        guard data.count <= maximumWireBytes else { throw Rejection.oversized }
        var scanner = DuplicateKeyScanner(bytes: Array(data)); try scanner.scan()
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Rejection.invalidInput }
        return object
    }
    /// Canonical UTF-8 sorted-key JSON matches the core's stable JSON, and
    /// explicitly preserves unknown optional observations as JSON null.
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let raw = try encoder.encode(value)
        var object = try JSONSerialization.jsonObject(with: raw)
        func normalize(_ item: Any) -> Any {
            if let array = item as? [Any] { return array.map(normalize) }
            guard var dictionary = item as? [String: Any] else { return item }
            var optional: [String] = []
            if dictionary["max_attempts"] != nil { optional += ["max_cost_units"] }
            if dictionary["original_source_fingerprint"] != nil && dictionary["resolution_sha256"] != nil { optional += ["model_answer"] }
            if dictionary["require_read_only"] != nil { optional += ["context", "codex_session_id", "claude_session_id", "owner_policy", "explicit_routes"] }
            if dictionary["quality_state"] != nil { optional += ["quota_remaining_fraction", "quota_observed_at_ms", "quota_valid_until_ms", "estimated_cost_units", "availability_observed_at_ms", "availability_valid_until_ms"] }
            if dictionary["context_refs"] != nil && dictionary["selected_config"] != nil { optional += ["native_resume_session_id", "continuation"] }
            if dictionary["task_quality"] != nil && dictionary["configuration_sha256"] != nil { optional += ["acknowledged_config", "observed_config", "output", "native_receipt", "usage", "error", "native_summary", "handback", "repair_source"] }
            if dictionary["children"] != nil { optional += ["result", "error", "install_handoff"] }
            if dictionary["staged_intent_id"] != nil { optional += ["installed_receipt"] }
            if dictionary["parity_state"] != nil && dictionary["configuration_sha256"] == nil { optional += ["native_receipt", "native_summary", "native_summaries"] }
            if dictionary["state"] != nil && dictionary["id"] != nil { optional += ["attempt_id", "candidate_id", "selected_config", "instruction", "dependencies", "started_at_ms", "finished_at_ms", "native_receipt", "output_summary", "requested_surface"] }
            for key in optional where dictionary[key] == nil { dictionary[key] = NSNull() }
            for (key, child) in dictionary { dictionary[key] = normalize(child) }
            return dictionary
        }
        object = normalize(object)
        let data = try RCCCanonicalJSON.encode(object)
        guard data.count <= maximumWireBytes else { throw Rejection.oversized }; return data
    }
}

/// Pure routing compiler under the OpenClaw task owner. Grammar recognition
/// and admission are functions, not another queue or model owner. This never
/// calls Ollama: a supplied model answer remains a deterministically checked
/// candidate under the existing recipient/payload/negation/scope gates.
public enum RCCCoreRoutingCompiler {
    public enum Kind: String, Sendable { case ordinary, routes, hold, needsModel = "needs_model", localResponse = "local_response" }
    public struct Result: Equatable, Sendable {
        public let taskID: String, requestSHA256: String, policySHA256: String, sourceFingerprint: String
        public let kind: Kind
        public let routes: [RCCRuntimeContract.ExplicitRoute]
        public let bestEffort: Bool
        public let notices: [String]
        public let reason: String?
        public let modelPrompt: String?, modelInput: String?
        public func wireObject() throws -> [String: Any] {
            var object: [String: Any] = ["schema": 1, "task_id": taskID, "request_sha256": requestSHA256,
                "policy_sha256": policySHA256, "source_fingerprint": sourceFingerprint,
                "kind": kind.rawValue, "routes": routes.map { ["surface": $0.surface.rawValue, "instruction": $0.instruction] },
                "best_effort": bestEffort, "notices": notices, "reason": reason as Any? ?? NSNull()]
            if let modelPrompt, let modelInput {
                object["model_prompt"] = modelPrompt; object["model_input"] = modelInput
                // Canonical wire JSON sorts object keys; preserve the original
                // schema property insertion order separately for model output.
                object["model_schema_json"] = RoutingOrderInterpreter.schemaJSON
                object["model_schema"] = try JSONSerialization.jsonObject(with: Data(RoutingOrderInterpreter.schemaJSON.utf8))
            }
            return object
        }
        public func resolutionSHA256(modelAnswer: String?) throws -> String {
            let object: [String: Any] = ["schema": 1, "task_id": taskID, "request_sha256": requestSHA256,
                "policy_sha256": policySHA256, "source_fingerprint": sourceFingerprint,
                "routes": routes.map { ["surface": $0.surface.rawValue, "instruction": $0.instruction] },
                "best_effort": bestEffort, "model_answer": modelAnswer as Any? ?? NSNull()]
            return RCCRuntimeContract.digest(try RCCCanonicalJSON.encode(object))
        }
    }
    public static func compile(_ task: RCCRuntimeContract.Request, modelAnswer: String? = nil) throws -> Result {
        try RCCRuntimeContract.validate(task)
        guard task.coreRouting == nil else { throw RCCRuntimeContract.Rejection.invalidInput }
        // Source-owned response-path recognition runs inside the existing
        // Core compiler, never in a second ingress controller or a model's
        // answer. Explicit providers/materials/actions keep their own route.
        if modelAnswer == nil, task.mode == .auto, task.hostContext?.providerPreference == "auto",
           task.providerPreference == nil || task.providerPreference == "auto",
           task.hostContext?.explicitRoutes == nil, task.materialRefs.isEmpty,
           task.objective == task.request, PromptAttachments.paths(in: task.request).isEmpty,
           !task.request.contains(PromptAttachments.marker), StatusCheckIn.responsePathOnly(task.request) {
            return Result(taskID: task.taskID, requestSHA256: task.requestSHA256,
                policySHA256: task.policySHA256, sourceFingerprint: task.sourceFingerprint,
                kind: .localResponse, routes: [], bestEffort: false, notices: [], reason: nil,
                modelPrompt: nil, modelInput: nil)
        }
        return try compile(taskID: task.taskID, request: task.request, requestSHA256: task.requestSHA256,
            policySHA256: task.policySHA256, sourceFingerprint: task.sourceFingerprint,
            hasAttachments: !task.materialRefs.isEmpty, alreadyExplicit: task.mode == .explicitRoutingTest,
            modelAnswer: modelAnswer)
    }
    public static func compile(taskID: String, request: String, requestSHA256: String,
                               policySHA256: String, sourceFingerprint: String,
                               hasAttachments: Bool = false, alreadyExplicit: Bool = false,
                               modelAnswer: String? = nil) throws -> Result {
        guard RCCRuntimeContract.isHash(requestSHA256), RCCRuntimeContract.isHash(policySHA256),
              RCCRuntimeContract.isHash(sourceFingerprint),
              RCCRuntimeContract.digest(Data(request.utf8)) == requestSHA256,
              modelAnswer.map({ $0.utf8.count <= 4_096 }) ?? true else { throw RCCRuntimeContract.Rejection.invalidHash }
        func result(_ kind: Kind, _ routes: [RCCRuntimeContract.ExplicitRoute] = [],
                    bestEffort: Bool = false, notices: [String] = [], reason: String? = nil,
                    modelInput: String? = nil) -> Result {
            Result(taskID: taskID, requestSHA256: requestSHA256, policySHA256: policySHA256,
                sourceFingerprint: sourceFingerprint, kind: kind, routes: routes, bestEffort: bestEffort,
                notices: notices, reason: reason,
                modelPrompt: kind == .needsModel ? RoutingOrderInterpreter.systemPrompt : nil, modelInput: modelInput)
        }
        if alreadyExplicit { return result(.ordinary, reason: "existing_explicit_contract") }
        if hasAttachments || !PromptAttachments.paths(in: request).isEmpty || request.contains(PromptAttachments.marker) {
            return result(.ordinary, reason: "attachments")
        }
        func named(_ parts: RouteAllIntent.NamedParts) -> Result {
            let notes = parts.gptParts.isEmpty ? [] : ["GPT is no longer routed; dropped: " + parts.gptParts.joined(separator: ", ")]
            return parts.routes.isEmpty ? result(.hold, notices: notes, reason: "no_routes_left") : result(.routes, parts.routes, notices: notes)
        }
        func all(_ order: RouteAllIntent.Order) -> Result {
            var notes: [String] = []
            if !order.gptNames.isEmpty { notes.append("GPT is no longer routed; excluded: " + order.gptNames.joined(separator: ", ")) }
            if !order.excluded.isEmpty { notes.append("Excluded as requested: " + order.excluded.joined(separator: ", ")) }
            if let hold = order.hold { return result(.hold, notices: notes, reason: hold.rawValue) }
            guard let plan = RouteAllIntent.plan(order, available: RouteAllIntent.surfaceOrder), !plan.routes.isEmpty else {
                return result(.hold, notices: notes, reason: "no_routes_left")
            }
            if plan.defaulted { notes.append("No expression was supplied; the established default arithmetic is used.") }
            if !plan.unsent.isEmpty { notes.append("Expressions with no route: " + plan.unsent.joined(separator: ", ")) }
            return result(.routes, plan.routes, bestEffort: true, notices: notes)
        }
        // Same compiler priority as former ingress; no health, quota,
        // configuration, readiness or account is inspected here.
        if !RouteAllIntent.namesLocalRoute(request), let fanout = RouteFanout.plan(request) {
            let partition = RouteFanout.droppingGPT(fanout.targets)
            let routes = partition.kept.compactMap { target -> RCCRuntimeContract.ExplicitRoute? in
                guard let surface = RCCRuntimeContract.Surface(rawValue: target.surface.rawValue) else { return nil }
                return .init(surface: surface, instruction: target.payload)
            }
            var notes: [String] = []
            if !partition.dropped.isEmpty { notes.append("GPT is no longer routed; dropped: " + partition.dropped.map { $0.mention + ": " + $0.payload }.joined(separator: ", ")) }
            if !partition.remapped.isEmpty { notes.append("Codex-named chat parts use Codex, not GPT.") }
            return routes.isEmpty ? result(.hold, notices: notes, reason: "explicit_route_surface_dropped") :
                result(.routes, routes, notices: notes)
        }
        if let parts = RouteAllIntent.namedParts(request) { return named(parts) }
        if let order = RouteAllIntent.order(request) { return all(order) }
        let facts: RoutingOrderInterpreter.Facts
        switch RoutingOrderInterpreter.screen(request, hasAttachments: false) {
        case .skip(let reason): return result(.ordinary, reason: reason)
        case .ask(let value): facts = value
        }
        guard let modelAnswer else { return result(.needsModel, modelInput: facts.text) }
        guard let answer = RoutingOrderInterpreter.decode(modelAnswer) else { return result(.hold, reason: "schema_mismatch") }
        let verdict = RoutingOrderInterpreter.verify(answer, facts: facts)
        guard let decision = verdict.decision else {
            let refused = answer.kind == "other" || answer.otherInstruction || answer.sendsPointedContent
            return result(refused ? .ordinary : .hold, reason: verdict.reason ?? "intent_unconfirmed")
        }
        switch decision {
        case .routeAll(let order): return all(order)
        case .namedRoutes(let parts): return named(parts)
        }
    }
    /// Duplicate/unknown keys and malformed task types fail before a
    /// candidate answer can affect any dispatch.
    public static func compileEnvelope(_ bytes: Data) throws -> Data {
        let object = try RCCRuntimeContract.checkedObject(bytes)
        guard Set(object.keys).isSubset(of: ["schema", "task", "answer"]),
              let schema = object["schema"] as? NSNumber,
              CFGetTypeID(schema) != CFBooleanGetTypeID(), schema.intValue == 1, schema.doubleValue == 1,
              let task = object["task"] as? [String: Any] else { throw RCCRuntimeContract.Rejection.invalidInput }
        let answer: String?
        if let supplied = object["answer"] {
            guard let raw = supplied as? String, raw.utf8.count <= 4_096 else { throw RCCRuntimeContract.Rejection.invalidInput }
            answer = raw
        } else { answer = nil }
        let request = try RCCRuntimeContract.decodeRequest(JSONSerialization.data(withJSONObject: task, options: [.sortedKeys, .withoutEscapingSlashes]))
        return try RCCCanonicalJSON.encode(compile(request, modelAnswer: answer).wireObject())
    }
}
