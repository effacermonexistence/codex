import Foundation
import CoreFoundation

/// Observed usability of the local backends: the reason each one cannot run
/// and the earliest known recovery time. Public state only — never
/// credentials, prompts, rankings or raw provider logs. A dead-backend
/// preflight consults this to repair instead of ending the request.
public struct BackendHealth: Codable, Equatable, Sendable {
    /// Public, account-home-bound provider metadata, never configured capacity
    /// or a credential. Missing/stale/reset-crossed observations remain unknown.
    public struct QuotaSnapshot: Codable, Equatable, Sendable {
        public enum Source: String, Codable, Sendable {
            case codexNative = "native_codex_account_rate_limits"
            case claudeNative = "native_claude_get_usage"
        }
        public struct Window: Codable, Equatable, Sendable {
            public let bucket: String
            public let usedPercent: Double
            public let resetsAt: Date?
            public var model: String? = nil
            public var surface: String? = nil
            public var severity: String? = nil
            public var isActive: Bool? = nil
            /// Build 447 (DESIGN-8 lead correction 2): the window's length as
            /// the provider reports it (Codex `windowDurationMins`), nil when
            /// not reported; optional on the record, so older caches decode.
            public var windowMinutes: Double? = nil
            public var shareOfWeekly: Double? = nil
            public init(bucket: String, usedPercent: Double, resetsAt: Date?, model: String? = nil,
                        surface: String? = nil, severity: String? = nil, isActive: Bool? = nil, windowMinutes: Double? = nil, shareOfWeekly: Double? = nil) {
                self.bucket = bucket; self.usedPercent = usedPercent; self.resetsAt = resetsAt
                self.model = model; self.surface = surface; self.severity = severity; self.isActive = isActive
                self.windowMinutes = windowMinutes; self.shareOfWeekly = shareOfWeekly
            }
        }
        public let accountID: String
        public let observedAt: Date
        public let source: Source
        public let windows: [Window]
        public var plan: ProviderPlan? = nil
        public var providerAccountKey: String? = nil
        public var providerUserKey: String? = nil
        public var ordinaryUsageAllowed: Bool? = nil
        public init(accountID: String, observedAt: Date, source: Source, windows: [Window], plan: ProviderPlan? = nil, ordinaryUsageAllowed: Bool? = nil, providerAccountKey: String? = nil, providerUserKey: String? = nil) {
            self.accountID = accountID; self.observedAt = observedAt; self.source = source; self.windows = windows
            self.plan = plan; self.ordinaryUsageAllowed = ordinaryUsageAllowed; self.providerAccountKey = providerAccountKey; self.providerUserKey = providerUserKey
        }
        public static let maximumAge: TimeInterval = 120
        /// An observation kept after a failed refresh (2026-10-19: Anthropic's
        /// usage endpoint answers about once per two minutes per sign-in, so
        /// every other refresh came back without rows and the catalog lost
        /// Claude's quota). Same account, no window reset since, at most ten
        /// minutes old. Plan usage only rises inside a window, so its observed
        /// remaining share is an upper bound; `estimate` discounts it.
        public static let retainedMaximumAge: TimeInterval = 600
        /// The retained estimate's burn allowance: about 7x the fastest
        /// session-window burn observed (0.27 points/minute, 2026-10-19).
        public static let retainedBurnPercentPerMinute: Double = 2
        /// A discounted estimate at or below this is unknown, never dispatched.
        public static let retainedDispatchFloorPercent: Double = 5
        private func valid(accountID: String, now: Date, maxAge: TimeInterval) -> Bool {
            let age = now.timeIntervalSince(observedAt)
            return self.accountID == accountID && !accountID.isEmpty && maxAge > 0 &&
                age >= 0 && age <= maxAge && !windows.isEmpty && windows.count <= 64 && windows.allSatisfy {
                    !$0.bucket.isEmpty && $0.bucket.count <= 64 && $0.usedPercent.isFinite &&
                    (0...100).contains($0.usedPercent) && ($0.resetsAt.map { $0 > now } ?? true)
                }
        }
        public func isFresh(accountID: String, now: Date = Date(), maxAge: TimeInterval = maximumAge) -> Bool {
            maxAge <= Self.maximumAge && valid(accountID: accountID, now: now, maxAge: maxAge)
        }
        /// Fresh or retained: same account, no reset crossed, ten minutes at most.
        public func isRetainable(accountID: String, now: Date = Date()) -> Bool {
            valid(accountID: accountID, now: now, maxAge: Self.retainedMaximumAge)
        }
        /// The observation's own remaining share (no discount) while it is
        /// retainable. What a health record shows; never dispatch evidence.
        public func observedRemaining(accountID: String, model: String? = nil, surface: String? = nil,
                                      now: Date = Date()) -> Double? {
            guard isRetainable(accountID: accountID, now: now) else { return nil }
            return windows.filter { applies($0, model: model, surface: surface) }.map { 100 - $0.usedPercent }.min()
        }
        public func observedLimitingReset(accountID: String, model: String? = nil, surface: String? = nil,
                                          now: Date = Date()) -> Date? {
            guard let remaining = observedRemaining(accountID: accountID, model: model, surface: surface, now: now) else { return nil }
            return windows.filter { applies($0, model: model, surface: surface) && 100 - $0.usedPercent == remaining }
                .compactMap(\.resetsAt).max()
        }
        /// Dispatch evidence for one model: a fresh observation as observed
        /// (valid 120 s from observation, the former rule unchanged), or a
        /// retained one as a conservative estimate valid until ten minutes
        /// after observation or the earliest applicable reset, whichever
        /// comes first. An observed 0% stays 0% until that window resets; an
        /// estimate at or below the floor is unknown.
        public struct Estimate: Equatable, Sendable {
            public enum Basis: String, Sendable { case fresh, retainedEstimate = "retained_estimate" }
            public let basis: Basis
            public let remainingPercent: Double
            public let observedAt: Date
            public let validUntil: Date
            public let limitingReset: Date?
        }
        public func estimate(accountID: String, model: String? = nil, surface: String? = nil,
                             now: Date = Date()) -> Estimate? {
            if isFresh(accountID: accountID, now: now) {
                guard let remaining = effectiveRemaining(accountID: accountID, model: model, surface: surface, now: now) else { return nil }
                return Estimate(basis: .fresh, remainingPercent: remaining, observedAt: observedAt,
                                validUntil: observedAt.addingTimeInterval(Self.maximumAge),
                                limitingReset: limitingReset(accountID: accountID, model: model, surface: surface, now: now))
            }
            guard let observed = observedRemaining(accountID: accountID, model: model, surface: surface, now: now) else { return nil }
            let applicable = windows.filter { applies($0, model: model, surface: surface) }
            let validUntil = ([observedAt.addingTimeInterval(Self.retainedMaximumAge)] + applicable.compactMap(\.resetsAt)).min()!
            let reset = observedLimitingReset(accountID: accountID, model: model, surface: surface, now: now)
            if observed == 0 {
                return Estimate(basis: .retainedEstimate, remainingPercent: 0, observedAt: observedAt,
                                validUntil: validUntil, limitingReset: reset)
            }
            let discounted = observed - Self.retainedBurnPercentPerMinute * now.timeIntervalSince(observedAt) / 60
            guard discounted > Self.retainedDispatchFloorPercent else { return nil }
            return Estimate(basis: .retainedEstimate, remainingPercent: discounted, observedAt: observedAt,
                            validUntil: validUntil, limitingReset: reset)
        }
        func applies(_ window: Window, model: String?, surface: String?) -> Bool {
            if let scopedSurface = window.surface {
                guard let surface, scopedSurface.caseInsensitiveCompare(surface) == .orderedSame else { return false }
            }
            if let scopedModel = window.model {
                guard let model else { return false }
                if source == .claudeNative {
                    return BackendRecovery.claudeModelFamily(scopedModel) == BackendRecovery.claudeModelFamily(model)
                }
                return scopedModel.caseInsensitiveCompare(model) == .orderedSame
            }
            return true
        }
        /// Every applicable general window constrains the model. The server's
        /// isActive flag selects a display headline, not permission to ignore
        /// a non-headline five-hour or weekly limit.
        public func effectiveRemaining(accountID: String, model: String? = nil, surface: String? = nil,
                                       now: Date = Date()) -> Double? {
            guard isFresh(accountID: accountID, now: now) else { return nil }
            return windows.filter { applies($0, model: model, surface: surface) }.map { 100 - $0.usedPercent }.min()
        }
        public func limitingReset(accountID: String, model: String? = nil, surface: String? = nil,
                                  now: Date = Date()) -> Date? {
            guard let remaining = effectiveRemaining(accountID: accountID, model: model, surface: surface, now: now) else { return nil }
            return windows.filter { applies($0, model: model, surface: surface) && 100 - $0.usedPercent == remaining }
                .compactMap(\.resetsAt).max()
        }
        /// The CLI answers get_usage from its own usage snapshot when one
        /// under this age exists, so the reply can be that old on receipt.
        public static let claudeSnapshotReuseWindow: TimeInterval = 60
        /// When a get_usage body was observed: the server's own
        /// `rate_limits.seven_day_breakdown.as_of`, never later than receipt;
        /// without it, receipt minus the CLI's snapshot window. Stamping the
        /// receipt time overstated freshness by up to 60 s.
        public static func claudeObservedAt(_ body: [String: Any], receivedAt: Date) -> Date {
            if let limits = body["rate_limits"] as? [String: Any],
               let breakdown = limits["seven_day_breakdown"] as? [String: Any],
               let text = breakdown["as_of"] as? String, text.count <= 64, let asOf = isoDate(text) {
                return min(asOf, receivedAt)
            }
            return receivedAt.addingTimeInterval(-claudeSnapshotReuseWindow)
        }
        /// RFC 3339 with or without a fraction of any length (the server
        /// writes microseconds, which the fractional formatter rejects).
        static func isoDate(_ text: String) -> Date? {
            let whole = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = whole.date(from: text) ?? fractional.date(from: text) { return date }
            guard let dot = text.firstIndex(of: "."),
                  let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else { return nil }
            let digits = text[text.index(after: dot)..<zone]
            guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
                  let base = whole.date(from: String(text[..<dot]) + String(text[zone...])),
                  let fraction = Double("0." + digits) else { return nil }
            return base.addingTimeInterval(fraction)
        }
        /// Classifies a get_usage body and adopts it only when it carries live
        /// rows. The CLI's answer after HTTP 429 or a failed fetch keeps
        /// `rate_limits` but drops `limits`: that is a usage-endpoint
        /// fallback, never quota evidence.
        public static func claudeUsageOutcome(_ body: [String: Any], accountID: String,
                                              observedAt: Date) -> (outcome: QuotaProbe.Outcome, snapshot: Self?) {
            guard let available = body["rate_limits_available"] as? NSNumber,
                  CFGetTypeID(available) == CFBooleanGetTypeID() else { return (.malformed, nil) }
            guard available.boolValue else { return (.notApplicable, nil) }
            guard let limits = body["rate_limits"] as? [String: Any] else { return (.usageUnavailable, nil) }
            guard let rows = limits["limits"], !(rows is NSNull) else { return (.usageEndpointFallback, nil) }
            guard let snapshot = claudeUsage(body, accountID: accountID, observedAt: observedAt) else { return (.malformed, nil) }
            return (.ok, snapshot)
        }
        /// Adopt only fresh server rows. Legacy utilization bars may be cached
        /// by the CLI on a failed usage fetch and must not masquerade as fresh.
        public static func claudeUsage(_ body: [String: Any], accountID: String, observedAt: Date = Date()) -> Self? {
            guard let available = body["rate_limits_available"] as? NSNumber,
                  CFGetTypeID(available) == CFBooleanGetTypeID(), available.boolValue,
                  let limits = body["rate_limits"] as? [String: Any],
                  let rows = limits["limits"] as? [[String: Any]], !rows.isEmpty, rows.count <= 64 else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let simple = ISO8601DateFormatter()
            var windows: [Window] = []
            func label(_ value: Any?) -> String? {
                guard let value = value as? String, !value.isEmpty, value.count <= 64,
                      value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
                return value
            }
            for row in rows {
                guard let bucket = label(row["kind"]), let percent = row["percent"] as? NSNumber,
                      CFGetTypeID(percent) != CFBooleanGetTypeID(), percent.doubleValue.isFinite,
                      (0...100).contains(percent.doubleValue), let severity = label(row["severity"]),
                      let active = row["is_active"] as? NSNumber, CFGetTypeID(active) == CFBooleanGetTypeID() else { return nil }
                var reset: Date?
                if let raw = row["resets_at"], !(raw is NSNull) {
                    guard let text = raw as? String, let date = formatter.date(from: text) ?? simple.date(from: text),
                          date > observedAt else { return nil }
                    reset = date
                }
                var model: String?, surface: String?
                if let raw = row["scope"], !(raw is NSNull) {
                    guard let scope = raw as? [String: Any], Set(scope.keys).isSubset(of: ["model", "surface"]) else { return nil }
                    for key in ["model", "surface"] {
                        if let raw = scope[key], !(raw is NSNull) {
                            guard let object = raw as? [String: Any], let name = label(object["display_name"]) else { return nil }
                            if key == "model" { model = name } else { surface = name }
                        }
                    }
                }
                windows.append(Window(bucket: bucket, usedPercent: percent.doubleValue, resetsAt: reset,
                                      model: model, surface: surface, severity: severity, isActive: active.boolValue))
            }
            for share in limits["weekly_scoped_shares"] as? [[String: Any]] ?? [] {
                guard let i = share["limit_index"] as? NSNumber, CFGetTypeID(i) != CFBooleanGetTypeID(),
                      i.doubleValue == Double(i.intValue), windows.indices.contains(i.intValue),
                      windows[i.intValue].bucket == "weekly_scoped", windows[i.intValue].model != nil,
                      let n = share["allowance_percent_of_weekly"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      n.doubleValue.isFinite, n.doubleValue > 0, n.doubleValue <= 100 else { continue }
                windows[i.intValue].shareOfWeekly = n.doubleValue / 100
            }
            return Self(accountID: accountID, observedAt: observedAt, source: .claudeNative, windows: windows,
                        plan: ProviderPlan.claude(subscriptionType: body["subscription_type"] as? String, windows: windows))
        }
        /// Reuse the existing unpaid Codex probe. Every still-active general
        /// primary/secondary window applies; a label scopes a model only when
        /// it exactly names a slug in that same native model inventory.
        public static func codexRateLimits(_ body: [String: Any], accountID: String, models: Set<String>,
                                           observedAt: Date, account: [String: Any]? = nil) -> Self? {
            var buckets: [(key: String, value: [String: Any], model: String?)] = []
            if let multi = body["rateLimitsByLimitId"] as? [String: [String: Any]] {
                if let general = multi["codex"] { buckets.append(("codex", general, nil)) }
                for key in multi.keys.sorted() where key != "codex" {
                    guard let value = multi[key], let name = value["limitName"] as? String,
                          models.contains(name) else { continue }
                    buckets.append((key, value, name))
                }
            } else if body["rateLimitsByLimitId"] == nil, let legacy = body["rateLimits"] as? [String: Any],
                      legacy["limitId"] as? String == "codex" {
                buckets.append(("codex", legacy, nil))
            }
            var windows: [Window] = []
            for bucket in buckets {
                guard !bucket.key.isEmpty, bucket.key.count <= 50,
                      bucket.key.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
                for key in ["primary", "secondary"] {
                    guard let raw = bucket.value[key], !(raw is NSNull) else { continue }
                    guard let row = raw as? [String: Any], let used = row["usedPercent"] as? NSNumber,
                          CFGetTypeID(used) != CFBooleanGetTypeID(), used.doubleValue.isFinite,
                          (0...100).contains(used.doubleValue) else { return nil }
                    var reset: Date?
                    if let value = row["resetsAt"], !(value is NSNull) {
                        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                              number.doubleValue.isFinite, number.doubleValue > 0 else { return nil }
                        reset = Date(timeIntervalSince1970: number.doubleValue)
                        if reset! <= observedAt { continue }
                    }
                    // The window's length, when the provider reports it
                    // (DESIGN-8 correction 2's time-to-reset weighting).
                    let length = ["windowDurationMins", "windowMinutes"].lazy.compactMap { row[$0] as? NSNumber }
                        .first { CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue.isFinite && $0.doubleValue > 0 }
                    windows.append(Window(bucket: bucket.key + "." + key, usedPercent: used.doubleValue,
                                          resetsAt: reset, model: bucket.model, windowMinutes: length?.doubleValue))
                }
            }
            guard !windows.isEmpty, windows.count <= 64 else { return nil }
            let allowed = body["ordinaryUsageAllowed"] as? NSNumber
            return Self(accountID: accountID, observedAt: observedAt, source: .codexNative, windows: windows,
                plan: ProviderPlan.codex(rateLimits: body, account: account),
                ordinaryUsageAllowed: allowed.flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil },
                providerAccountKey: ProviderPlan.codexAccountKey(rateLimits: body, account: account),
                providerUserKey: ProviderPlan.codexIdentityKeys(rateLimits: body, account: account).user)
        }
    }
    /// The latest native quota metadata attempt: what happened, when, and
    /// when the next one may run. Public state only, never a body or a
    /// credential. Optional on the record, so older caches still decode; an
    /// outcome spelled by a newer build decodes as `unrecognized`.
    public struct QuotaProbe: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            case ok
            /// HTTP 429 or a failed usage fetch: the CLI answered with its
            /// fallback body (rate_limits without live `limits` rows).
            case usageEndpointFallback = "usage_endpoint_fallback"
            case usageUnavailable = "usage_unavailable"
            /// rate_limits_available false: not a subscription plan lane.
            case notApplicable = "not_applicable"
            case malformed
            case controlUnsupported = "control_unsupported"
            case timeoutOrNoReply = "timeout_or_no_reply"
            case exitNonzero = "exit_nonzero"
            case executableMissing = "executable_missing"
            case accountChanged = "account_changed"
            case unrecognized
            public init(from decoder: Decoder) throws {
                self = Outcome(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unrecognized
            }
        }
        public let outcome: Outcome
        public let attemptedAt: Date
        public let nextEligibleAt: Date
        public init(outcome: Outcome, attemptedAt: Date, nextEligibleAt: Date) {
            self.outcome = outcome; self.attemptedAt = attemptedAt; self.nextEligibleAt = nextEligibleAt
        }
    }
    public enum State: String, Codable, Sendable {
        case usable
        case loggedOut = "logged_out"
        case quotaExhausted = "quota_exhausted"
        case contextBudget = "context_budget"
        case missing
        case probeFailed = "probe_failed"
        /// Turned off by the user in Settings — not a failure, nothing to repair.
        case disabled
    }

    public struct Backend: Codable, Equatable, Sendable {
        public let state: State
        public let detail: String?
        public let recoversAt: Date?
        /// The account's current quota window, when the backend reports one:
        /// used share and reset time. Optional so older caches still decode.
        public var windowUsedPercent: Double? = nil
        public var windowResetsAt: Date? = nil
        public var quota: QuotaSnapshot? = nil
        public var quotaProbe: QuotaProbe? = nil
        public var providerAccountKey: String? = nil
        public var providerUserKey: String? = nil
        public init(state: State, detail: String? = nil, recoversAt: Date? = nil) {
            self.state = state
            self.detail = detail.map { String($0.prefix(600)) }
            self.recoversAt = recoversAt
        }
        public var usable: Bool { state == .usable }
    }

    /// Repairs OS-1 may run by itself, in order. The official login is the
    /// owner's browser approval; OS-1 only opens it and waits.
    public enum RepairStep: String, Codable, Sendable {
        case reconnectClaude = "reconnect_claude"
        case waitCodexQuota = "wait_codex_quota"
        case waitClaudeQuota = "wait_claude_quota"
    }

    public let claude: Backend
    public let codex: Backend
    public let checkedAt: Date

    public init(claude: Backend, codex: Backend, checkedAt: Date = Date()) {
        self.claude = claude; self.codex = codex; self.checkedAt = checkedAt
    }

    public var anyUsable: Bool { claude.usable || codex.usable }
    public var earliestRecovery: Date? { [claude.recoversAt, codex.recoversAt].compactMap { $0 }.min() }

    public var repairSteps: [RepairStep] {
        guard !anyUsable else { return [] }
        var steps: [RepairStep] = []
        if claude.state == .loggedOut { steps.append(.reconnectClaude) }
        if codex.state == .quotaExhausted { steps.append(.waitCodexQuota) }
        if claude.state == .quotaExhausted { steps.append(.waitClaudeQuota) }
        return steps
    }

    // MARK: classification

    /// The Codex catalog carries its exclusion reasons in `source`; an empty
    /// catalog is classified from them, never guessed from the binary alone.
    /// Catalog `source` used whenever the user switched Codex off; the single
    /// spelling both the runtime and the health classifier agree on.
    public static let disabledCatalogSource = "Codex 백엔드가 설정에서 꺼져 있습니다"

    public static func codexBackend(modelCount: Int, source: String, resetsAt: Date?, executablePresent: Bool,
                                    window: CodexQuotaWindow? = nil) -> Backend {
        // The stored source stays the Korean marker; only the shown detail follows the language.
        if source == disabledCatalogSource {
            return Backend(state: .disabled, detail: os1Tr("Codex 백엔드가 설정에서 꺼져 있습니다", "The Codex backend is turned off in Settings"))
        }
        if modelCount > 0 {
            var usable = Backend(state: .usable)
            usable.windowUsedPercent = window?.usedPercent
            usable.windowResetsAt = window?.resetsAt
            return usable
        }
        if !executablePresent { return Backend(state: .missing, detail: os1Tr("codex 실행 파일 없음", "codex executable missing")) }
        // The catalog note is written in the interface language of the probe
        // that made it (ModelAvailability); recognise both.
        if source.contains("사용량 한도") || source.contains("usage limit reached") {
            return Backend(state: .quotaExhausted, detail: source, recoversAt: resetsAt)
        }
        if source.contains("기본 지시문") || source.contains("base instructions") { return Backend(state: .contextBudget, detail: source) }
        return Backend(state: .probeFailed, detail: source)
    }

    /// A writer whose probe returned no quota (a failed usage fetch, or a
    /// path that skipped the probe) never erases the previous record's
    /// observation: it is carried forward unchanged, original observedAt
    /// included, while it is retainable for the same account and the backend
    /// is still signed in and present. An observed exhausted Claude window
    /// stays exhausted until its reset (usage never falls inside a window).
    /// `supersededAt` names, per provider, the latest account-wide quota
    /// rejection: an observation made at or before it is not carried forward.
    public func retainingQuota(from previous: BackendHealth?, accountIDs: [String: String],
                               supersededAt: [String: Date] = [:], now: Date = Date()) -> BackendHealth {
        func retain(_ current: Backend, _ prior: Backend?, provider: String, markExhausted: Bool) -> Backend {
            guard current.quota == nil, let account = accountIDs[provider], let quota = prior?.quota,
                  provider != "codex" || !ProviderPlan.codexIdentityConflict(
                    current: (current.providerAccountKey, current.providerUserKey),
                    prior: (quota.providerAccountKey ?? quota.plan?.providerAccountKey, quota.providerUserKey)),
                  supersededAt[provider].map({ quota.observedAt > $0 }) ?? true,
                  ![.loggedOut, .missing, .disabled].contains(current.state),
                  let remaining = quota.observedRemaining(accountID: account, now: now) else { return current }
            let reset = quota.observedLimitingReset(accountID: account, now: now)
            var kept = remaining == 0 && markExhausted && current.usable
                ? Backend(state: .quotaExhausted, detail: "Native Claude plan quota exhausted", recoversAt: reset) : current
            kept.quota = quota
            kept.quotaProbe = current.quotaProbe ?? prior?.quotaProbe
            kept.windowUsedPercent = 100 - remaining
            kept.windowResetsAt = reset
            return kept
        }
        return BackendHealth(claude: retain(claude, previous?.claude, provider: "claude", markExhausted: true),
                             codex: retain(codex, previous?.codex, provider: "codex", markExhausted: false),
                             checkedAt: checkedAt)
    }

    /// Poll metadata independently of blocked jobs. A reset invalidates evidence;
    /// it never grants availability without a new native probe.
    public func resetCrossed(at now: Date) -> Bool {
        [claude, codex].contains { backend in
            ([backend.recoversAt, backend.windowResetsAt] + (backend.quota?.windows.map(\.resetsAt) ?? [])).compactMap { $0 }
                .contains { $0 > checkedAt && $0 <= now }
        }
    }

    public static func shouldProbe(lastStartedAt: Date?, inFlight: Bool,
                                   health: BackendHealth?, now: Date) -> Bool {
        guard !inFlight else { return false }
        guard let last = lastStartedAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed >= 60 || (elapsed >= 5 && health?.resetCrossed(at: now) == true)
    }

    // MARK: cache

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OS-1/backend-health.json")
    }

    public func save(to url: URL = BackendHealth.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Nil when absent, unreadable, from the future, or older than `maxAge`.
    public static func load(from url: URL = BackendHealth.defaultURL, maxAge: TimeInterval, now: Date = Date(), invalidateReset: Bool = true) -> BackendHealth? {
        guard let data = try? Data(contentsOf: url), data.count <= 16_384 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let health = try? decoder.decode(BackendHealth.self, from: data) else { return nil }
        let age = now.timeIntervalSince(health.checkedAt)
        guard age >= -5, age <= maxAge, (!invalidateReset || !health.resetCrossed(at: now)) else { return nil }
        return health
    }

    // MARK: public wording

    public static func describe(_ date: Date) -> String {
        describe(date, korean: OS1Localization.interfaceLanguage == "ko")
    }
    /// One language's wording of `describe` (fix G10 builds both texts at once).
    public static func describe(_ date: Date, korean: Bool, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: korean ? "ko_KR" : "en_US")
        formatter.timeZone = timeZone
        formatter.dateFormat = korean ? "M월 d일 HH:mm zzz" : "MMM d, HH:mm zzz"
        return formatter.string(from: date)
    }

    private static func line(_ name: String, _ backend: Backend) -> String {
        switch backend.state {
        // A usable backend only appears in these lines when OS-1 is explaining
        // why it cannot run at all, so a quota-window suffix here would be
        // unreachable. The window reaches the owner through `os1
        // backend-health` and through the burn notice on the run itself.
        case .usable: return os1Tr("\(name): 사용 가능", "\(name): available")
        case .loggedOut: return os1Tr("\(name): CLI 로그인 미확인 — 공식 로그인 승인이 필요합니다. 로그인 창을 여는 순간 기존 세션이 지워지므로, 연 창은 끝까지 완료해야 합니다.",
            "\(name): CLI reports no active sign-in — official login approval is required. Opening the login clears the stored session, so a window that was opened has to be finished.")
        case .quotaExhausted:
            let reset = backend.recoversAt.map { os1Tr(" — \(describe($0))에 복구", " — recovers \(describe($0))") }
                ?? os1Tr(" — 복구 시각 미확인", " — recovery time unconfirmed")
            return os1Tr("\(name): 사용량 한도 소진\(reset)", "\(name): usage quota exhausted\(reset)")
        case .contextBudget: return os1Tr("\(name): 남은 모델이 계정 기본 지시문을 담지 못해 제외됨",
                                          "\(name): excluded — the remaining models cannot hold the account's base instructions")
        case .missing: return os1Tr("\(name): 실행 파일 없음", "\(name): executable not found")
        case .probeFailed: return os1Tr("\(name): 상태 확인 실패", "\(name): status check failed")
            + (backend.detail.map { os1Tr("(\($0))", " (\($0))") } ?? "")
        case .disabled: return os1Tr("\(name): 설정에서 꺼짐", "\(name): turned off in Settings")
        }
    }

    public var diagnosisLines: [String] { [Self.line("Claude", claude), Self.line("Codex", codex)] }

    /// One-paragraph activity text while OS-1 repairs.
    public var publicSummary: String {
        os1Tr("사용 가능한 백엔드가 없습니다. ", "No backend is usable. ") + diagnosisLines.joined(separator: " · ") + ". " + repairPlanText
    }

    public var repairPlanText: String {
        var parts: [String] = []
        for step in repairSteps {
            switch step {
            case .reconnectClaude: parts.append(os1Tr("터미널 창에 공식 Claude 로그인을 열어 승인·코드 입력을 기다립니다",
                                                      "opens the official Claude login in a Terminal window and waits for approval and the code"))
            case .waitCodexQuota: parts.append(os1Tr("Codex 한도 복구" + (codex.recoversAt.map { "(\(Self.describe($0)))" } ?? "") + "를 기다립니다",
                                                     "waits for the Codex quota to recover" + (codex.recoversAt.map { " (\(Self.describe($0)))" } ?? "")))
            case .waitClaudeQuota: parts.append(os1Tr("Claude 한도 복구" + (claude.recoversAt.map { "(\(Self.describe($0)))" } ?? "") + "를 기다립니다",
                                                      "waits for the Claude quota to recover" + (claude.recoversAt.map { " (\(Self.describe($0)))" } ?? "")))
            }
        }
        return parts.isEmpty ? os1Tr("OS1이 스스로 고칠 수 있는 항목이 없습니다.", "There is nothing OS1 can fix by itself.")
            : os1Tr("OS1 자가 복구: ", "OS1 self-repair: ") + parts.joined(separator: ", ") + "."
    }

    /// Message preserved with the held request after repair did not finish.
    public func holdMessage(repairNote: String?) -> String {
        var lines = [os1Tr("사용 가능한 백엔드가 없어 모델 호출 없이 사전 검사에서 중단했습니다. 요청은 보존했습니다.",
                           "No backend is usable, so preflight stopped without calling a model. The request is preserved.")]
        lines += diagnosisLines.map { "- " + $0 }
        if let repairNote, !repairNote.isEmpty { lines.append(os1Tr("자가 복구 결과: ", "Self-repair result: ") + repairNote) }
        lines.append(os1Tr("백엔드가 돌아오면 OS1이 이 요청을 자동으로 이어서 실행합니다.",
                           "When a backend is back, OS1 resumes this request automatically.")
            + (earliestRecovery.map { os1Tr(" 가장 이른 복구 예정: \(Self.describe($0)).",
                                            " Earliest expected recovery: \(Self.describe($0)).") } ?? ""))
        return lines.joined(separator: "\n")
    }

    /// Status line the app shows while waiting for a recovery.
    public var waitingStatus: String {
        var reasons: [String] = []
        if claude.state == .loggedOut { reasons.append(os1Tr("Claude 로그인 승인", "Claude sign-in approval")) }
        if codex.state == .quotaExhausted { reasons.append(os1Tr("Codex 한도 복구" + (codex.recoversAt.map { "(\(Self.describe($0)))" } ?? ""),
                                                                 "Codex quota recovery" + (codex.recoversAt.map { " (\(Self.describe($0)))" } ?? ""))) }
        if claude.state == .quotaExhausted { reasons.append(os1Tr("Claude 한도 복구", "Claude quota recovery")) }
        let trigger = reasons.isEmpty ? os1Tr("백엔드 복구", "backend recovery") : reasons.joined(separator: os1Tr(" 또는 ", " or "))
        return os1Tr("백엔드 복구 대기 · \(trigger) 시 자동 재실행", "Waiting for backend recovery · reruns automatically on \(trigger)")
    }
}
