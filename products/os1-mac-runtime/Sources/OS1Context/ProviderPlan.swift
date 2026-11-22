import Foundation
import CoreFoundation
import CryptoKit
import Darwin

/// Non-secret, dispatch-account-bound plan identity. No email or raw provider id is retained.
public struct ProviderPlan: Codable, Equatable, Sendable {
    public var key: String
    public var source: String
    public var label: String?
    public var mismatch: String?
    public var providerAccountKey: String?
    public init(key: String, source: String, label: String? = nil, mismatch: String? = nil, providerAccountKey: String? = nil) {
        self.key = key; self.source = source; self.label = label; self.mismatch = mismatch; self.providerAccountKey = providerAccountKey
    }
    public static let codexPlanTypes: Set<String> = ["free", "go", "plus", "pro", "prolite", "promax", "team",
        "self_serve_business_prolite", "self_serve_business_usage_based", "business", "ent26", "enterprise_cbp_automation",
        "enterprise_cbp_usage_based", "enterprise", "edu", "edu_plus", "edu_pro", "sci", "sci_plus", "unknown"]
    public static func accountKey(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty, value.count <= 128 else { return nil }
        return SHA256.hash(data: Data(value.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    /// Both domain-separated hashes survive a failed rate-limit refresh. Never retain raw IDs.
    public static func codexIdentityKeys(rateLimits: [String: Any]?, account: [String: Any]?) -> (acct: String?, user: String?) {
        func key(_ kind: String, _ raw: Any?) -> String? {
            guard let value = raw as? String, !value.isEmpty, value.count <= 128 else { return nil }
            let hash = SHA256.hash(data: Data((kind + ":" + value).utf8)).prefix(8)
                .map { String(format: "%02x", $0) }.joined()
            return kind + ":" + hash
        }
        return (key("acct", rateLimits?["accountId"]), key("user", account?["userId"]))
    }
    /// Preserve the account-first compatibility/display key.
    public static func codexAccountKey(rateLimits: [String: Any]?, account: [String: Any]?) -> String? {
        let keys = codexIdentityKeys(rateLimits: rateLimits, account: account)
        return keys.acct ?? keys.user
    }
    /// Any shared typed kind can prove a switch. Missing/untyped legacy keys cannot.
    public static func codexIdentityConflict(current: (String?, String?), prior: (String?, String?)) -> Bool {
        for kind in ["acct:", "user:"] {
            let currentKeys = [current.0, current.1].compactMap { $0 }.filter { $0.hasPrefix(kind) }
            let priorKeys = [prior.0, prior.1].compactMap { $0 }.filter { $0.hasPrefix(kind) }
            if currentKeys.contains(where: { c in priorKeys.contains(where: { $0 != c }) }) { return true }
        }
        return false
    }
    public static func displayLabel(_ value: String?, limit: Int = 32) -> String? {
        guard let value, !value.isEmpty, value.unicodeScalars.count <= limit, !value.contains("@"),
              value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return nil }
        return value
    }
    public static func codex(rateLimits: [String: Any], account: [String: Any]? = nil) -> Self? {
        func plan(_ raw: Any?) -> String? {
            guard let value = raw as? String, value != "unknown", codexPlanTypes.contains(value) else { return nil }
            return value
        }
        let multi = rateLimits["rateLimitsByLimitId"] as? [String: [String: Any]]
        let single = rateLimits["rateLimits"] as? [String: Any]
        let ratePlan = plan(multi?["codex"]?["planType"]) ??
            (single?["limitId"] as? String == "codex" ? plan(single?["planType"]) : nil)
        let body = account?["account"] as? [String: Any] ?? account
        let accountPlan = body?["type"] as? String == "chatgpt" ? plan(body?["planType"]) : nil
        guard let selected = ratePlan ?? accountPlan else { return nil }
        let labels = ["promax": "Pro 500", "pro": "Pro 200", "prolite": "Pro 100", "plus": "Plus", "free": "Free"]
        return Self(key: "codex:" + selected, source: ratePlan == nil ? "account_read" : "rate_limit_snapshot",
            label: labels[selected], mismatch: ratePlan != nil && accountPlan != nil && ratePlan != accountPlan ? "rate_limit_account_plan_mismatch" : nil,
            providerAccountKey: codexAccountKey(rateLimits: rateLimits, account: account))
    }
    public static func needsClaudeTier(subscriptionType: String?, windows: [BackendHealth.QuotaSnapshot.Window]) -> Bool {
        guard let type = subscriptionType, ["max", "team", "enterprise"].contains(type) else { return false }
        return !(type == "max" && !windows.contains { $0.bucket == "session" } && windows.contains { $0.bucket.hasPrefix("weekly") })
    }
    public static func claude(subscriptionType: String?, tier: ClaudePlanTier? = nil,
                              windows: [BackendHealth.QuotaSnapshot.Window]) -> Self? {
        guard let type = subscriptionType, ["pro", "max", "team", "enterprise"].contains(type) else { return nil }
        if type == "pro" { return Self(key: "claude:pro:*", source: "get_usage", label: "Pro") }
        if !needsClaudeTier(subscriptionType: type, windows: windows) {
            return Self(key: "claude:max:no_session", source: "window_shape", label: "Ultra")
        }
        let raw = tier?.organizationRateLimitTier ?? tier?.userRateLimitTier ?? tier?.seatTier
        let validTier = raw.flatMap { $0.range(of: "^[a-z0-9_]{1,64}\\z", options: .regularExpression) != nil ? $0 : nil }
        let label = tier?.planDisplayName ?? (validTier == "default_claude_max_20x" ? "Ultra" : validTier == "default_claude_max_5x" ? (type == "team" ? "Team Premium" : "Max 5x") : nil)
        return Self(key: "claude:\(type):\(validTier ?? "unknown")", source: validTier == nil ? "get_usage" : "claude_config_tier",
            label: displayLabel(label), mismatch: type == "max" && validTier == "default_claude_max_20x" && windows.contains { $0.bucket == "session" } ? "session_window_present" : nil)
    }
}

/// Narrow metadata carve-out: read only these oauthAccount keys, never retain the parsed object.
public struct ClaudePlanTier: Equatable, Sendable {
    public var organizationRateLimitTier: String?
    public var userRateLimitTier: String?
    public var seatTier: String?
    public var planDisplayName: String?
    public var organizationType: String?
    public var billingType: String?
    public var hasExtraUsageEnabled: Bool?
    /// Stage 5 fix round 1 (S5-D4): a digest of the non-secret `accountUuid`
    /// (the same Anthropic account signed in under two homes dispatches once).
    /// Fix round 2 (S5-D8): keyed on (accountUuid, organizationUuid), so one
    /// person with two subscriptions (a personal plan and a team seat) is two
    /// pools. The identifiers themselves are never kept, shown or written.
    public var accountKey: String? = nil
    public static let allowedKeys = ["organizationRateLimitTier", "userRateLimitTier", "seatTier", "planDisplayName",
                                     "organizationType", "billingType", "hasExtraUsageEnabled", "accountUuid", "organizationUuid"]
    public static func read(configDirectory: String?) -> Self? {
        // Claude's default config is ~/.claude.json; an isolated CLAUDE_CONFIG_DIR uses <dir>/.claude.json.
        let url = configDirectory.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(".claude.json") }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        let cap = 4 * 1024 * 1024
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= cap else { return nil }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n == 0 { break }
            guard n > 0, data.count + n <= cap else { return nil }
            data.append(contentsOf: buffer.prefix(n))
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = object["oauthAccount"] as? [String: Any] else { return nil }
        func text(_ key: String) -> String? { ProviderPlan.displayLabel(account[key] as? String, limit: key == "planDisplayName" ? 32 : 64) }
        let flag = account["hasExtraUsageEnabled"] as? NSNumber
        let uuid = (account["accountUuid"] as? String).flatMap { UUID(uuidString: $0)?.uuidString.lowercased() }
        // An organization that is absent or malformed keys as none (never another one's).
        let organization = (account["organizationUuid"] as? String).flatMap { UUID(uuidString: $0)?.uuidString.lowercased() } ?? ""
        return Self(organizationRateLimitTier: text("organizationRateLimitTier"), userRateLimitTier: text("userRateLimitTier"),
            seatTier: text("seatTier"), planDisplayName: text("planDisplayName"), organizationType: text("organizationType"),
            billingType: text("billingType"), hasExtraUsageEnabled: flag.flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil },
            accountKey: uuid.map { RCCRuntimeContract.digest(Data(("claude-account\u{0}" + $0 + "\u{0}" + organization).utf8)) })
    }
}
