import Foundation
import OS1Context

/// Fixtures only: never consult a real Claude home or credential store.
func runProviderPlanFixtures() throws {
    var count = 0
    func check(_ value: @autoclosure () -> Bool, _ message: String) {
        precondition(value(), "Provider plan: " + message); count += 1
    }
    typealias Q = BackendHealth.QuotaSnapshot
    let now = Date(timeIntervalSince1970: 1_794_916_800)
    let reset = now.addingTimeInterval(86_400)
    let window: [String: Any] = ["usedPercent": 13, "resetsAt": reset.timeIntervalSince1970, "windowDurationMins": 10080]
    let account: [String: Any] = ["account": ["type": "chatgpt", "planType": "pro"], "userId": "fixture-user"]
    var body: [String: Any] = ["rateLimitsByLimitId": ["codex": ["planType": "promax", "primary": window]],
        "rateLimits": ["limitId": "codex", "planType": "plus", "primary": window], "accountId": "fixture-account", "ordinaryUsageAllowed": false]
    let q = Q.codexRateLimits(body, accountID: "fixture", models: [], observedAt: now, account: account)!
    check(q.plan?.key == "codex:promax" && q.plan?.source == "rate_limit_snapshot", "rate limit precedence")
    check(q.plan?.mismatch != nil, "mismatch recorded")
    check(q.ordinaryUsageAllowed == false, "ordinary gate parsed")
    check(q.plan?.providerAccountKey?.count == 16 && q.plan?.providerAccountKey == ProviderPlan.accountKey("fixture-account"), "only hashed id")
    body.removeValue(forKey: "rateLimitsByLimitId")
    check(ProviderPlan.codex(rateLimits: body, account: account)?.key == "codex:plus", "single snapshot fallback")
    body.removeValue(forKey: "rateLimits")
    check(ProviderPlan.codex(rateLimits: body, account: account)?.source == "account_read", "account fallback")
    for value in ["unknown", "garbage"] {
        check(ProviderPlan.codex(rateLimits: ["rateLimits": ["limitId": "codex", "planType": value]]) == nil, "unknown and garbage nil")
    }
    check(ProviderPlan.codexPlanTypes.count == 20, "installed enum count")
    let weekly = Q.Window(bucket: "weekly_all", usedPercent: 10, resetsAt: reset)
    let session = Q.Window(bucket: "session", usedPercent: 20, resetsAt: reset)
    check(ProviderPlan.claude(subscriptionType: "max", windows: [weekly])?.key == "claude:max:no_session", "Ultra shape")
    check(ProviderPlan.claude(subscriptionType: "max", windows: [weekly, session])?.key == "claude:max:unknown", "ambiguous max")
    check(!ProviderPlan.needsClaudeTier(subscriptionType: "pro", windows: [session]), "no read for Pro")
    check(!ProviderPlan.needsClaudeTier(subscriptionType: "max", windows: [weekly]), "no read for verified Ultra")
    let iso = ISO8601DateFormatter().string(from: reset)
    var usage: [String: Any] = ["rate_limits_available": true, "subscription_type": "max", "rate_limits": [
        "limits": [["kind":"weekly_all", "percent":10, "severity":"none", "is_active":true, "resets_at":iso],
                   ["kind":"weekly_scoped", "percent":20, "severity":"none", "is_active":true, "resets_at":iso, "scope":["model":["display_name":"Fable"]]]],
        "weekly_scoped_shares": [["limit_index":1,"allowance_percent_of_weekly":50], ["limit_index":0,"allowance_percent_of_weekly":50], ["limit_index":1,"allowance_percent_of_weekly":-1]]]]
    let claude = Q.claudeUsage(usage, accountID: "fixture", observedAt: now)!
    check(claude.windows[1].shareOfWeekly == 0.5 && claude.windows[0].shareOfWeekly == nil, "shares map only to scoped index; malformed ignored")
    usage["subscription_type"] = NSNull()
    check(Q.claudeUsage(usage, accountID: "fixture", observedAt: now)?.plan == nil, "null subscription survives")

    // All reader fixture files are created in the repository, not the real home.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".provider-plan-fixture-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent(".claude.json")
    check(ClaudePlanTier.read(configDirectory: root.path) == nil, "missing config")
    let allowed: [String: Any] = ["organizationRateLimitTier":"default_claude_max_20x", "userRateLimitTier":"default", "seatTier":"premium",
        "planDisplayName":"Ultra", "organizationType":"claude_max", "billingType":"subscription", "hasExtraUsageEnabled":false]
    var decoys = allowed; decoys["emailAddress"] = "fixture@invalid"; decoys["accountUuid"] = "not-an-id"
    try JSONSerialization.data(withJSONObject: ["oauthAccount": decoys, "primaryApiKey":"DECOY-NOT-A-KEY", "projects":["fixture":["history":["DECOY"]]]]).write(to: file)
    let tier = ClaudePlanTier.read(configDirectory: root.path)!
    check(Set(Mirror(reflecting: tier).children.compactMap(\.label)) == Set(ClaudePlanTier.allowedKeys), "exact seven-field projection")
    check(tier.organizationRateLimitTier == "default_claude_max_20x" && tier.hasExtraUsageEnabled == false, "allowlisted values")
    check(ProviderPlan.claude(subscriptionType: "max", tier: tier, windows: [weekly, session])?.mismatch == "session_window_present", "20x with session mismatch")
    try FileManager.default.removeItem(at: file)
    let target = root.appendingPathComponent("fixture.json")
    try Data("{}".utf8).write(to: target)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
    check(ClaudePlanTier.read(configDirectory: root.path) == nil, "no symlink")
    try FileManager.default.removeItem(at: file)
    try Data(repeating: 32, count: 4 * 1024 * 1024 + 1).write(to: file)
    check(ClaudePlanTier.read(configDirectory: root.path) == nil, "4 MiB cap")

    var scoped = q
    scoped.plan = ProviderPlan(key: "codex:promax", source: "rate_limit_snapshot", label: "Pro 500", providerAccountKey: ProviderPlan.accountKey("old"))
    let snap = Q(accountID: "fixture", observedAt: now, source: .codexNative,
        windows: [.init(bucket: "codex.primary", usedPercent: 13, resetsAt: reset, windowMinutes: 10080),
                  .init(bucket: "sol.primary", usedPercent: 40, resetsAt: reset, model: "gpt-6.1-sol", windowMinutes: 300)], plan: scoped.plan)
    let pools = RoutingLaw.poolStates(codex: snap, claude: nil, accountIDs: ["codex":"fixture"], models: ["codex":["gpt-6.1-sol","gpt-6-astra"]], accountLabels: ["codex":"Fixture account"], now: now)!
    check(pools["openai_codex"]?.windows[1].appliesTo == ["gpt-6.1-sol"], "exact slug scope")
    check(pools["openai_codex"]?.plan == "codex:promax" && pools["openai_codex"]?.planSource == "rate_limit_snapshot" && pools["openai_codex"]?.planLabel == "Pro 500" && pools["openai_codex"]?.accountLabel == "Fixture account", "plan/source/label travel")
    let encoded = try JSONEncoder().encode(pools)
    check(!String(decoding: encoded, as: UTF8.self).contains("account_id"), "no account id on wire")
    let many = Q(accountID: "fixture", observedAt: now, source: .codexNative, windows: (0..<30).map { .init(bucket:"b\($0)",usedPercent:10,resetsAt:reset,windowMinutes:10080) })
    check(RoutingLaw.poolStates(codex: many, claude: nil, accountIDs:["codex":"fixture"],now:now)?["openai_codex"]?.windows.count == 16, "16-window cap")
    var prior = BackendHealth.Backend(state: .usable); prior.quota = scoped
    var current = BackendHealth.Backend(state: .usable); current.providerAccountKey = ProviderPlan.accountKey("new")
    let retained = BackendHealth(claude: .init(state:.missing),codex:current,checkedAt:now).retainingQuota(
        from: BackendHealth(claude:.init(state:.missing),codex:prior,checkedAt:now),accountIDs:["codex":"fixture"],now:now)
    check(retained.codex.quota == nil, "changed provider account invalidates retained quota")
    let store = ClaudeQuotaStore(accountID:"fixture",snapshot:claude)
    let storeURL = root.appendingPathComponent("quota.json")
    try store.save(to:storeURL)
    check(ClaudeQuotaStore.load(from:storeURL) == store, "store roundtrip with plan")
    var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(claude)) as! [String: Any]
    old.removeValue(forKey:"plan");old.removeValue(forKey:"ordinaryUsageAllowed")
    old["windows"] = (old["windows"] as! [[String: Any]]).map { window in
        var oldWindow = window; oldWindow.removeValue(forKey: "shareOfWeekly"); return oldWindow
    }
    let oldDecoded = try JSONDecoder().decode(Q.self,from:JSONSerialization.data(withJSONObject:old))
    check(oldDecoded.plan == nil && oldDecoded.ordinaryUsageAllowed == nil, "old snapshot decodes")
    let oldStore = ClaudeQuotaStore(accountID:"fixture",snapshot:oldDecoded)
    try oldStore.save(to:storeURL);check(ClaudeQuotaStore.load(from:storeURL)?.snapshot?.plan == nil,"old store decodes")
    var bad = pools["openai_codex"]!;bad.plan = "bad";check(!bad.valid,"bad plan rejected")
    bad = pools["openai_codex"]!;bad.accountLabel = "bad@label";check(!bad.valid,"bad label rejected")
    print("ProviderPlan fixtures: \(count) passed")
}
