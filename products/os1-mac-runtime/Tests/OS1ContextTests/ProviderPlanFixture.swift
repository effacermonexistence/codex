import Foundation
import OS1Context

/// Fixtures only: never consult a real Claude home or credential store.
func runProviderPlanFixtures() throws {
    var count = 0
    struct FixtureFailure: Error { let message: String }
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw FixtureFailure(message: "Provider plan: " + message) }
        count += 1
    }
    func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw FixtureFailure(message: message) }
        return value
    }
    try check(RCCRuntimeContract.CapabilityRoutes.validModel("gpt-6.1-sol"), "valid model")
    try check(!RCCRuntimeContract.CapabilityRoutes.validModel("gpt-6.1-sol\n"), "newline rejected")
    try check(!RCCRuntimeContract.CapabilityRoutes.validModel("Bad"), "uppercase rejected")
    try check(!RCCRuntimeContract.CapabilityRoutes.validModel(String(repeating: "a", count: 129)), "129 characters rejected")
    _ = ModelCapabilityTable.compiled // regression: used to trap via try! decode

    typealias Q = BackendHealth.QuotaSnapshot
    let now = Date(timeIntervalSince1970: 1_794_916_800)
    let reset = now.addingTimeInterval(86_400)
    let window: [String: Any] = ["usedPercent": 13, "resetsAt": reset.timeIntervalSince1970, "windowDurationMins": 10080]
    let account: [String: Any] = ["account": ["type": "chatgpt", "planType": "pro"], "userId": "fixture-user"]
    var body: [String: Any] = ["rateLimitsByLimitId": ["codex": ["planType": "promax", "primary": window]],
        "rateLimits": ["limitId": "codex", "planType": "plus", "primary": window], "accountId": "fixture-account", "ordinaryUsageAllowed": false]
    let q = Q.codexRateLimits(body, accountID: "fixture", models: [], observedAt: now, account: account)!
    try check(q.plan?.key == "codex:promax" && q.plan?.source == "rate_limit_snapshot", "rate limit precedence")
    try check(q.plan?.mismatch != nil, "mismatch recorded")
    try check(q.ordinaryUsageAllowed == false, "ordinary gate parsed")
    try check(q.providerAccountKey?.count == 21 && q.providerAccountKey == q.plan?.providerAccountKey && q.providerAccountKey == ProviderPlan.codexAccountKey(rateLimits: body, account: account), "only typed hashed id")
    body.removeValue(forKey: "rateLimitsByLimitId")
    try check(ProviderPlan.codex(rateLimits: body, account: account)?.key == "codex:plus", "single snapshot fallback")
    body.removeValue(forKey: "rateLimits")
    try check(ProviderPlan.codex(rateLimits: body, account: account)?.source == "account_read", "account fallback")
    for value in ["unknown", "garbage"] {
        try check(ProviderPlan.codex(rateLimits: ["rateLimits": ["limitId": "codex", "planType": value]]) == nil, "unknown and garbage nil")
    }
    try check(ProviderPlan.codexPlanTypes.count == 20, "installed enum count")
    let weekly = Q.Window(bucket: "weekly_all", usedPercent: 10, resetsAt: reset)
    let session = Q.Window(bucket: "session", usedPercent: 20, resetsAt: reset)
    try check(ProviderPlan.claude(subscriptionType: "max", windows: [weekly])?.key == "claude:max:no_session", "Ultra shape")
    try check(ProviderPlan.claude(subscriptionType: "max", windows: [weekly, session])?.key == "claude:max:unknown", "ambiguous max")
    try check(!ProviderPlan.needsClaudeTier(subscriptionType: "pro", windows: [session]), "no read for Pro")
    try check(!ProviderPlan.needsClaudeTier(subscriptionType: "max", windows: [weekly]), "no read for verified Ultra")
    let iso = ISO8601DateFormatter().string(from: reset)
    var usage: [String: Any] = ["rate_limits_available": true, "subscription_type": "max", "rate_limits": [
        "limits": [["kind":"weekly_all", "percent":10, "severity":"none", "is_active":true, "resets_at":iso],
                   ["kind":"weekly_scoped", "percent":20, "severity":"none", "is_active":true, "resets_at":iso, "scope":["model":["display_name":"Fable"]]]],
        "weekly_scoped_shares": [["limit_index":1,"allowance_percent_of_weekly":50], ["limit_index":0,"allowance_percent_of_weekly":50], ["limit_index":1,"allowance_percent_of_weekly":-1]]]]
    let claude = Q.claudeUsage(usage, accountID: "fixture", observedAt: now)!
    try check(claude.windows[1].shareOfWeekly == 0.5 && claude.windows[0].shareOfWeekly == nil, "shares map only to scoped index; malformed ignored")
    usage["subscription_type"] = NSNull()
    try check(Q.claudeUsage(usage, accountID: "fixture", observedAt: now)?.plan == nil, "null subscription survives")

    // Throwing checks unwind defer; fixtures never write into source or a real home.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("os1-provider-plan-fixture-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent(".claude.json")
    try check(ClaudePlanTier.read(configDirectory: root.path) == nil, "missing config")
    let allowed: [String: Any] = ["organizationRateLimitTier":"default_claude_max_20x", "userRateLimitTier":"default", "seatTier":"premium",
        "planDisplayName":"Ultra", "organizationType":"claude_max", "billingType":"subscription", "hasExtraUsageEnabled":false]
    var decoys = allowed; decoys["emailAddress"] = "fixture@invalid"; decoys["accountUuid"] = "not-an-id"
    try JSONSerialization.data(withJSONObject: ["oauthAccount": decoys, "primaryApiKey":"DECOY-NOT-A-KEY", "projects":["fixture":["history":["DECOY"]]]]).write(to: file)
    let tier = try require(ClaudePlanTier.read(configDirectory: root.path), "allowlisted fixture must read")
    // Stage 5 fix rounds 1 and 2 (S5-D4, S5-D8): accountUuid and organizationUuid are read only to keep one
    // digest of both (accountKey); a malformed account id is none.
    try check(Set(Mirror(reflecting: tier).children.compactMap(\.label)) ==
              Set(ClaudePlanTier.allowedKeys.map { ["accountUuid", "organizationUuid"].contains($0) ? "accountKey" : $0 }),
              "exact eight-field projection")
    try check(tier.accountKey == nil, "a malformed accountUuid gives no identity")
    var identified = allowed; identified["accountUuid"] = "6A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
    try JSONSerialization.data(withJSONObject: ["oauthAccount": identified]).write(to: file)
    let key = try require(ClaudePlanTier.read(configDirectory: root.path)?.accountKey, "a valid accountUuid gives its digest")
    try check(RCCRuntimeContract.isHash(key) && !key.contains("6a1b2c3d"), "only a digest of the identifier is kept")
    // S5-D8: one person in two organizations is two identities; the same organization is one.
    var personal = identified; personal["organizationUuid"] = "11111111-2222-4333-8444-555555555555"
    var team = identified; team["organizationUuid"] = "66666666-7777-4888-9999-AAAAAAAAAAAA"
    func identity(_ fields: [String: Any]) throws -> String? {
        try JSONSerialization.data(withJSONObject: ["oauthAccount": fields]).write(to: file)
        return ClaudePlanTier.read(configDirectory: root.path)?.accountKey
    }
    let personalKey = try identity(personal), teamKey = try identity(team)
    try check(personalKey != nil && teamKey != nil && personalKey != teamKey && personalKey != key,
              "S5-D8: two subscriptions of one person are two identities")
    var teamAgain = team; teamAgain["organizationUuid"] = "66666666-7777-4888-9999-aaaaaaaaaaaa"
    let teamAgainKey = try identity(teamAgain)
    try check(teamAgainKey == teamKey, "S5-D8: one organization of one person is one identity (case-insensitive)")
    try JSONSerialization.data(withJSONObject: ["oauthAccount": decoys, "primaryApiKey":"DECOY-NOT-A-KEY", "projects":["fixture":["history":["DECOY"]]]]).write(to: file)
    try check(tier.organizationRateLimitTier == "default_claude_max_20x" && tier.hasExtraUsageEnabled == false, "allowlisted values")
    try check(ProviderPlan.claude(subscriptionType: "max", tier: tier, windows: [weekly, session])?.mismatch == "session_window_present", "20x with session mismatch")
    try FileManager.default.removeItem(at: file)
    let target = root.appendingPathComponent("fixture.json")
    let validTier = Data(#"{"oauthAccount":{"organizationRateLimitTier":"default_claude_max_20x"}}"#.utf8)
    try validTier.write(to: file)
    try check(ClaudePlanTier.read(configDirectory: root.path)?.organizationRateLimitTier == "default_claude_max_20x", "regular-file positive control")
    try FileManager.default.removeItem(at: file)
    try validTier.write(to: target)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
    try check(ClaudePlanTier.read(configDirectory: root.path) == nil, "no symlink")
    try FileManager.default.removeItem(at: file)
    let cap = 4 * 1024 * 1024
    var padded = Data(validTier.dropLast())
    padded.append(Data(repeating: 32, count: cap - validTier.count))
    padded.append(Data("}".utf8))
    try padded.write(to: file)
    try check(ClaudePlanTier.read(configDirectory: root.path)?.organizationRateLimitTier == "default_claude_max_20x", "valid JSON at 4 MiB accepted")
    padded.insert(32, at: padded.count - 1) // legal whitespace inside the object
    _ = try JSONSerialization.jsonObject(with: padded)
    try padded.write(to: file)
    try check(ClaudePlanTier.read(configDirectory: root.path) == nil, "4 MiB cap")

    var scoped = q
    scoped.plan = ProviderPlan(key: "codex:promax", source: "rate_limit_snapshot", label: "Pro 500", providerAccountKey: ProviderPlan.codexAccountKey(rateLimits: ["accountId":"old"], account: nil))
    let snap = Q(accountID: "fixture", observedAt: now, source: .codexNative,
        windows: [.init(bucket: "codex.primary", usedPercent: 13, resetsAt: reset, windowMinutes: 10080),
                  .init(bucket: "sol.primary", usedPercent: 40, resetsAt: reset, model: "gpt-6.1-sol", windowMinutes: 300)], plan: scoped.plan)
    let pools = try require(RoutingLaw.poolStates(codex: snap, claude: nil, accountIDs: ["codex":"fixture"], models: ["codex":["gpt-6.1-sol","gpt-6-astra"]], accountLabels: ["codex":"Fixture account"], now: now), "routing pools")
    try check(pools["openai_codex"]?.windows[1].appliesTo == ["gpt-6.1-sol"], "exact slug scope")
    try check(pools["openai_codex"]?.plan == "codex:promax" && pools["openai_codex"]?.planSource == "rate_limit_snapshot" && pools["openai_codex"]?.planLabel == "Pro 500" && pools["openai_codex"]?.accountLabel == "Fixture account", "plan/source/label travel")
    let encoded = try JSONEncoder().encode(pools)
    try check(!String(decoding: encoded, as: UTF8.self).contains("account_id"), "no account id on wire")
    let many = Q(accountID: "fixture", observedAt: now, source: .codexNative, windows: (0..<30).map { .init(bucket:"b\($0)",usedPercent:10,resetsAt:reset,windowMinutes:10080) })
    try check(RoutingLaw.poolStates(codex: many, claude: nil, accountIDs:["codex":"fixture"],now:now)?["openai_codex"]?.windows.count == 16, "16-window cap")
    scoped.providerAccountKey = scoped.plan?.providerAccountKey
    var prior = BackendHealth.Backend(state: .usable); prior.quota = scoped
    var current = BackendHealth.Backend(state: .usable); current.providerAccountKey = ProviderPlan.codexAccountKey(rateLimits: ["accountId":"new"], account: nil)
    let retained = BackendHealth(claude: .init(state:.missing),codex:current,checkedAt:now).retainingQuota(
        from: BackendHealth(claude:.init(state:.missing),codex:prior,checkedAt:now),accountIDs:["codex":"fixture"],now:now)
    try check(retained.codex.quota == nil, "changed provider account invalidates retained quota")
    func retains(_ snapshot: Q, _ key: String?, userKey: String? = nil, accountID: String = "fixture") -> Bool {
        var p = BackendHealth.Backend(state: .usable); p.quota = snapshot
        var c = BackendHealth.Backend(state: .usable); c.providerAccountKey = key; c.providerUserKey = userKey
        return BackendHealth(claude: .init(state: .missing), codex: c, checkedAt: now).retainingQuota(
            from: BackendHealth(claude: .init(state: .missing), codex: p, checkedAt: now),
            accountIDs: ["codex": accountID], now: now).codex.quota != nil
    }
    try check(retains(q, q.providerAccountKey), "same account-key snapshot retained")
    let failedReadKey = ProviderPlan.codexAccountKey(rateLimits: nil, account: account)
    try check(q.providerUserKey == failedReadKey, "snapshot keeps both account and user hashes")
    try check(retains(q, failedReadKey, userKey: failedReadKey), "dual-key snapshot survives same-user failed refresh")
    let otherUserKey = ProviderPlan.codexIdentityKeys(rateLimits: nil, account: ["userId": "other"]).user
    try check(!retains(q, otherUserKey, userKey: otherUserKey), "dual-key snapshot drops different-user failed refresh in same home")
    var legacyAccountOnly = q; legacyAccountOnly.providerUserKey = nil
    try check(retains(legacyAccountOnly, otherUserKey, userKey: otherUserKey), "legacy account-only snapshot has no shared user evidence")
    let switchedKeys = ProviderPlan.codexIdentityKeys(rateLimits: ["accountId": "new"], account: account)
    try check(!retains(q, switchedKeys.acct, userKey: switchedKeys.user), "changed account drops even with matching user")
    try check(!retains(q, q.providerAccountKey, userKey: otherUserKey), "changed user drops even with matching account")
    let switchedSnapshot = try require(Q.codexRateLimits([
        "accountId": "new", "rateLimits": ["limitId": "codex", "planType": "plus", "primary": window]],
        accountID: "fixture", models: [], observedAt: now, account: ["userId": "other"]), "successful account-switch read")
    try check(!retains(q, switchedSnapshot.providerAccountKey, userKey: switchedSnapshot.providerUserKey), "actual rate-limit read identifies account switch")
    var refreshed = BackendHealth.Backend(state: .usable); refreshed.quota = switchedSnapshot
    refreshed.providerAccountKey = switchedSnapshot.providerAccountKey; refreshed.providerUserKey = switchedSnapshot.providerUserKey
    var previous = BackendHealth.Backend(state: .usable); previous.quota = q
    let refresh = BackendHealth(claude: .init(state: .missing), codex: refreshed, checkedAt: now).retainingQuota(
        from: BackendHealth(claude: .init(state: .missing), codex: previous, checkedAt: now),
        accountIDs: ["codex": "fixture"], now: now)
    try check(refresh.codex.quota == switchedSnapshot && refresh.codex.quota?.plan?.key == "codex:plus", "successful refresh uses new account quota, never retained prior")
    let dualRoundtrip = try JSONDecoder().decode(Q.self, from: JSONEncoder().encode(q))
    try check(dualRoundtrip.providerUserKey == failedReadKey && dualRoundtrip.providerAccountKey == q.providerAccountKey, "both keys survive JSON roundtrip")
    var oldCodexJSON = try require(JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as? [String: Any], "old Codex JSON")
    oldCodexJSON.removeValue(forKey: "providerUserKey")
    let oldCodex = try JSONDecoder().decode(Q.self, from: JSONSerialization.data(withJSONObject: oldCodexJSON))
    try check(oldCodex.providerUserKey == nil && retains(oldCodex, otherUserKey), "old Codex JSON decodes and retains without user evidence")
    var untyped = oldCodex; untyped.providerAccountKey = "legacy-untyped-hash"
    try check(retains(untyped, otherUserKey), "untyped legacy keys remain non-conflicting")
    try check(retains(q, nil), "probe failure without identity evidence retains quota")
    var userBody = body; userBody.removeValue(forKey: "accountId")
    userBody["rateLimits"] = ["limitId": "codex", "primary": window]
    let userSnapshot = try require(Q.codexRateLimits(userBody, accountID: "fixture", models: [], observedAt: now, account: account), "user-key quota")
    try check(retains(userSnapshot, failedReadKey), "user-key snapshot survives failed refresh")
    try check(!retains(userSnapshot, ProviderPlan.codexAccountKey(rateLimits: nil, account: ["userId": "other"])), "different user key drops quota")
    let nilPlan = try require(Q.codexRateLimits(userBody, accountID: "fixture", models: [], observedAt: now,
        account: ["userId": "fixture-user"]), "plan-nil quota")
    try check(nilPlan.plan == nil && nilPlan.providerAccountKey == failedReadKey && retains(nilPlan, failedReadKey), "plan-nil snapshot retains typed key")
    let nilPlanRoundtrip = try JSONDecoder().decode(Q.self, from: JSONEncoder().encode(nilPlan))
    try check(nilPlanRoundtrip.plan == nil && nilPlanRoundtrip.providerAccountKey == failedReadKey, "plan-nil key persists in snapshot JSON")
    var oldSnapshot = nilPlan; oldSnapshot.providerAccountKey = nil; oldSnapshot.providerUserKey = nil
    try check(retains(oldSnapshot, failedReadKey), "old unkeyed snapshot survives failed refresh")
    try check(!retains(q, failedReadKey, accountID: "different-home"), "cross-kind comparison preserves accountID guard")
    let backendRoundtrip = try JSONDecoder().decode(BackendHealth.Backend.self, from: JSONEncoder().encode(refreshed))
    try check(backendRoundtrip.providerUserKey == refreshed.providerUserKey, "backend user hash survives JSON")
    var oldBackendJSON = try require(JSONSerialization.jsonObject(with: JSONEncoder().encode(refreshed)) as? [String: Any], "old backend JSON")
    oldBackendJSON.removeValue(forKey: "providerUserKey")
    let oldBackend = try JSONDecoder().decode(BackendHealth.Backend.self, from: JSONSerialization.data(withJSONObject: oldBackendJSON))
    try check(oldBackend.providerUserKey == nil, "old backend JSON decodes without user key")
    let keyJSON = String(decoding: try JSONEncoder().encode(q), as: UTF8.self)
    try check(!keyJSON.contains("fixture-account") && !keyJSON.contains("fixture-user"), "raw provider identifiers never serialized")
    let store = ClaudeQuotaStore(accountID:"fixture",snapshot:claude)
    let storeURL = root.appendingPathComponent("quota.json")
    try store.save(to:storeURL)
    try check(ClaudeQuotaStore.load(from:storeURL) == store, "store roundtrip with plan")
    var old = try require(JSONSerialization.jsonObject(with: JSONEncoder().encode(claude)) as? [String: Any], "old snapshot object")
    old.removeValue(forKey:"plan");old.removeValue(forKey:"ordinaryUsageAllowed");old.removeValue(forKey:"providerAccountKey");old.removeValue(forKey:"providerUserKey")
    old["windows"] = (try require(old["windows"] as? [[String: Any]], "old snapshot windows")).map { window in
        var oldWindow = window; oldWindow.removeValue(forKey: "shareOfWeekly"); return oldWindow
    }
    let oldDecoded = try JSONDecoder().decode(Q.self,from:JSONSerialization.data(withJSONObject:old))
    try check(oldDecoded.plan == nil && oldDecoded.ordinaryUsageAllowed == nil && oldDecoded.providerAccountKey == nil && oldDecoded.providerUserKey == nil, "old snapshot decodes")
    let oldStore = ClaudeQuotaStore(accountID:"fixture",snapshot:oldDecoded)
    try oldStore.save(to:storeURL);try check(ClaudeQuotaStore.load(from:storeURL)?.snapshot?.plan == nil,"old store decodes")
    var bad = try require(pools["openai_codex"], "Codex pool");bad.plan = "bad";try check(!bad.valid,"bad plan rejected")
    bad = try require(pools["openai_codex"], "Codex pool");bad.accountLabel = "bad@label";try check(!bad.valid,"bad label rejected")
    print("ProviderPlan fixtures: \(count) passed")
}
