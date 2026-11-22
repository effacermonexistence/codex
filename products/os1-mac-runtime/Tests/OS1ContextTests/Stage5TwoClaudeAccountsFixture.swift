import Foundation
import OS1Context

/// Stage 5 (two Claude accounts as separate pools): every signed-in Claude
/// account is its own pool instance. The builder emits one row per (account,
/// profile), prices and holds each instance by its own account, the stores
/// keep each account's numbers apart, and one account is unchanged.
func runStage5TwoClaudeAccountsFixtures() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "Stage5TwoClaudeAccountsFixture", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let lua = "a1b2c3d4-0001-4a4d-8b24-000000000001", two = "b5c6d7e8-0002-4e0e-9ff5-000000000002"
    let luaPool = "anthropic_shared@" + lua, twoPool = "anthropic_shared@" + two
    let request = "Fix the login bug in Sources/App.swift"
    let profiles: [B.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_ultra", provider: "codex", model: "gpt-6-sol", effort: "ultra"),
        .init(action: "c_fable_low", provider: "claude", model: "fable", effort: "low"),
        .init(action: "c_fable_max", provider: "claude", model: "fable", effort: "max"),
        .init(action: "d_opus_xhigh", provider: "claude", model: "claude-opus-5-5", effort: "xhigh"),
        .init(action: "d_opus_max", provider: "claude", model: "claude-opus-5-5", effort: "max"),
        .init(action: "e_sonnet_medium", provider: "claude", model: "sonnet", effort: "medium"),
    ]
    let claudeModels: [B.ClaudeModel] = [.init(model: "fable", supportedEfforts: ["low", "xhigh", "max"]),
                                        .init(model: "claude-opus-5-5", supportedEfforts: ["xhigh", "max"]),
                                        .init(model: "sonnet", supportedEfforts: ["medium"])]
    let ultra = ProviderPlan(key: "claude:max:default_claude_max_20x", source: "claude_config_tier", label: "Ultra")
    func claude(_ account: String, used: Double, fable: Double? = nil) -> BackendHealth.QuotaSnapshot {
        let reset = now.addingTimeInterval(3 * 86_400)
        return .init(accountID: account, observedAt: now.addingTimeInterval(-5), source: .claudeNative,
                     windows: [.init(bucket: "weekly", usedPercent: used, resetsAt: reset)] +
                        (fable.map { [.init(bucket: "weekly_fable", usedPercent: $0, resetsAt: reset, model: "fable")] } ?? []),
                     plan: ultra)
    }
    func input(_ accounts: [B.ClaudeAccount]? = nil) -> B.Input {
        var value = B.Input(taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: "auto", requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
            profiles: profiles)
        value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 0)]
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": lua]
        value.codexQuota = .init(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
                                 windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600), windowMinutes: 10_080)])
        value.claudeModels = claudeModels
        value.claudeQuota = claude(lua, used: 20)
        value.ownerScope = .workspaceWrite
        value.routingLaw = C.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "none", reading: nil)
        if let accounts { value.claudeAccounts = accounts }
        return value
    }
    func account(_ id: String, _ label: String, used: Double, fable: Double? = nil, backoff: Bool = false,
                 families: Set<String> = []) -> B.ClaudeAccount {
        .init(id: id, label: label, auth: .subscription, models: claudeModels, nativeIDs: nil,
              quota: claude(id, used: used, fable: fable), accountQuotaBackoff: backoff, quotaBackoffFamilies: families)
    }
    func rows(_ output: B.Output, pool: String) -> [[String: Any]] { output.candidates.filter { $0["quota_pool"] as? String == pool } }
    func names(_ rows: [[String: Any]]) -> Set<String> { Set(rows.map { "\($0["model"]!)@\($0["effort"]!)" }) }

    // ---- One account: exactly the base build ---------------------------------
    let single = try B.build(input())
    let singleBytes = try B.catalogData(single, taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8)))
    let one = try B.build(input([account(lua, "lua", used: 20)]))
    try check(try B.catalogData(one, taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8))) == singleBytes,
              "one dispatch account builds the base build's bytes")
    try check(single.candidates.allSatisfy { $0["pool_family"] == nil } &&
              Set(single.candidates.compactMap { $0["quota_pool"] as? String }) == ["openai_codex", "anthropic_shared"],
              "one account: family pools, no pool_family")
    var withOwner = input(); withOwner.claudeSessionAccountID = lua
    try check(try B.catalogData(B.build(withOwner), taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8))) == singleBytes,
              "one account never states a session account")

    // ---- Two accounts: one row per (account, profile), each its own instance --
    let both = try B.build(input([account(lua, "lua", used: 20), account(two, "claude-2", used: 60)]))
    let luaRows = rows(both, pool: luaPool), twoRows = rows(both, pool: twoPool)
    try check(!luaRows.isEmpty && names(luaRows) == names(twoRows) && luaRows.count == twoRows.count,
              "each account offers the same profiles as its own rows")
    try check(both.candidates.filter { ($0["quota_pool"] as? String)?.hasPrefix("anthropic_shared") == true }.allSatisfy {
        $0["pool_family"] as? String == "anthropic_shared" && "anthropic_shared@" + ($0["account_id"] as! String) == $0["quota_pool"] as? String
    }, "every Claude row names its own account's instance and the family")
    try check(both.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.allSatisfy { $0["pool_family"] == nil },
              "Codex keeps its family pool")
    try check(Set(both.candidates.map { $0["id"] as! String }).count == both.candidates.count, "row ids stay unique (they hash the account)")
    try check(both.candidates.count == single.candidates.count + luaRows.count, "two accounts add the second account's rows only")
    let codexRows = single.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.count
    try check(both.candidates.count <= B.maximumCandidates && luaRows.count + twoRows.count + codexRows == both.candidates.count,
              "the catalog stays within its bound")
    // Lower scarcity first: lua (20% used) ranks before claude-2 (60% used).
    let order = both.candidates.compactMap { $0["quota_pool"] as? String }
    try check(order.firstIndex(of: luaPool)! < order.firstIndex(of: twoPool)!, "the less scarce instance ranks first")
    try check(both.pools.map(\.pool).filter { $0.hasPrefix("anthropic_shared@") } == [luaPool, twoPool], "one ranking per instance")
    let reversed = try B.build(input([account(lua, "lua", used: 80), account(two, "claude-2", used: 10)]))
    let reversedOrder = reversed.candidates.compactMap { $0["quota_pool"] as? String }
    try check(reversedOrder.firstIndex(of: twoPool)! < reversedOrder.firstIndex(of: luaPool)!, "scarcity, not account order, ranks")
    // The wire: Swift's own contract decodes it; the law has one state per instance.
    let bothBytes = try B.catalogData(both, taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8)))
    let decoded = try C.decodeCatalog(bothBytes)
    try check(decoded.candidates.filter { $0.quotaPoolAccount != nil }.allSatisfy {
        $0.quotaPoolAccount == $0.accountID && $0.poolFamily == .anthropicShared && $0.quotaPool == .anthropicShared
    }, "the contract decodes the instances")
    let law = decoded.routingLaw?.pools ?? [:]
    try check(Set(law.keys) == ["openai_codex", luaPool, twoPool], "routing_law.pools: one state per instance (\(law.keys.sorted()))")
    try check(law[luaPool]?.accountLabel == "lua" && law[twoPool]?.accountLabel == "claude-2" &&
              law[luaPool]?.plan == ultra.key && law[twoPool]?.windows.first?.usedPercent == 60 &&
              law[luaPool]?.windows.first?.usedPercent == 20, "each instance carries its own plan, windows and label")
    try check(decoded.claudeSessionAccountID == nil, "no session account unless one is known")
    var owned = input([account(lua, "lua", used: 20), account(two, "claude-2", used: 60)]); owned.claudeSessionAccountID = two
    try check(try C.decodeCatalog(B.catalogData(B.build(owned), taskID: "task-fixture",
                                                requestSHA256: C.digest(Data(request.utf8)))).claudeSessionAccountID == two,
              "the session's account travels with the catalog")
    print("Stage 5 two-account catalog: \(both.candidates.count) rows (\(luaRows.count) per Claude account, \(codexRows) Codex) for the fixture's \(profiles.count) profiles")

    // ---- A model-scoped window applies only to its own account's rows ---------
    let scoped = try B.build(input([account(lua, "lua", used: 50, fable: 0), account(two, "claude-2", used: 71, fable: 100)]))
    let scopedLua = rows(scoped, pool: luaPool), scopedTwo = rows(scoped, pool: twoPool)
    try check(names(scopedLua).contains("fable@max") && !names(scopedTwo).contains { $0.hasPrefix("fable@") },
              "Fable 100% on claude-2 removes claude-2's Fable rows only")
    try check(names(scopedTwo).contains("claude-opus-5-5@max"), "claude-2's other models stay")
    try check(scoped.exclusions.contains { $0.provider == "claude" && $0.reason == "quota_zero" && $0.count == 2 },
              "the removed rows are recorded (quota_zero)")
    let hold = scoped.exclusions.first { $0.reason == "reference_unavailable" }
    try check(hold?.provider == "claude" && hold?.pools == [twoPool], "only claude-2's reference is held, by instance")
    let scopedWire = try C.decodeCatalog(B.catalogData(scoped, taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8))))
    try check(scopedWire.exclusions?.first { $0.reason == "reference_unavailable" }?.pools == [twoPool],
              "the per-instance hold is on the wire")
    // Both accounts without their reference: the provider-wide hold, as with one account.
    let none = try B.build(input([account(lua, "lua", used: 50, fable: 100), account(two, "claude-2", used: 71, fable: 100)]))
    // Counted per (account, frontier profile): fable low and max on each account.
    try check(none.exclusions.first { $0.reason == "reference_unavailable" }.map { $0.pools == nil && $0.count == 4 } == true,
              "every instance held: one provider hold")
    // Each account's cooldowns apply to its own rows.
    let cooled = try B.build(input([account(lua, "lua", used: 20), account(two, "claude-2", used: 20, backoff: true)]))
    try check(rows(cooled, pool: twoPool).isEmpty && !rows(cooled, pool: luaPool).isEmpty &&
              cooled.exclusions.contains { $0.provider == "claude" && $0.reason == "quota_backoff" },
              "an account-wide refusal on claude-2 holds claude-2 only")
    let cooledFamily = try B.build(input([account(lua, "lua", used: 20, families: ["fable"]), account(two, "claude-2", used: 20)]))
    try check(!names(rows(cooledFamily, pool: luaPool)).contains("fable@max") && names(rows(cooledFamily, pool: twoPool)).contains("fable@max"),
              "a cooled family on lua leaves claude-2's")
    // R9 reads the family: the raw lists unite only when every list is known.
    var family = input([account(lua, "lua", used: 20), account(two, "claude-2", used: 20)])
    family.claudeAccounts[0].nativeIDs = ["a"]; family.claudeAccounts[1].nativeIDs = ["b", "a"]
    try check(B.familyView(family).claudeNativeIDs == ["a", "b"], "the family's raw list is the union")
    family.claudeAccounts[1].nativeIDs = nil
    try check(B.familyView(family).claudeNativeIDs == nil, "an unknown list keeps R9 dormant")
    family.claudeAccounts[0].auth = .signedOut
    try check(B.familyView(family).auth["claude"] == .subscription && B.familyView(input()).claudeModels == claudeModels,
              "the family is signed in while any account is; one account is its own view")

    // ---- Pool states per instance ----------------------------------------------
    let states = RoutingLaw.poolStates([
        .init(pool: luaPool, accountID: lua, snapshot: claude(lua, used: 30, fable: 10), models: ["fable", "sonnet"], label: "lua"),
        .init(pool: twoPool, accountID: two, snapshot: claude(lua, used: 30), models: ["fable"], label: "claude-2"),
    ], now: now)
    try check(states?[luaPool]?.windows.count == 2 && states?[luaPool]?.windows.last?.appliesTo == ["fable"] &&
              states?[twoPool] == nil, "each state is its own account's; another account's snapshot is never used")

    // ---- Dispatch accounts, the dispatcher environment and session owners -------
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("os1-stage5-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    // The book normalizes homes under OS-1's accounts folder (paths only;
    // nothing is created there). Fresh ids, never the owner's accounts.
    let bookLua = "11111111-2222-4333-8444-555555555555", bookTwo = "66666666-7777-4888-9999-aaaaaaaaaaaa"
    let accountsRoot = BackendAccounts.accountsRoot().path
    let book = BackendAccountBook(accounts: [
        BackendAccount(id: "claude.default", provider: "claude", label: "Claude", signedIn: false),
        BackendAccount(id: bookLua, provider: "claude", label: "lua", homePath: accountsRoot + "/claude/" + bookLua, signedIn: true),
        BackendAccount(id: bookTwo, provider: "claude", label: "claude-2", homePath: accountsRoot + "/claude/" + bookTwo, signedIn: true)],
        active: ["claude": bookTwo])
    let dispatch = BackendAccounts.dispatchAccounts(provider: "claude", in: book)
    try check(dispatch.map(\.id) == [bookLua, bookTwo] && BackendAccounts.multipleDispatch(provider: "claude", in: book),
              "every signed-in Claude account dispatches")
    try check(BackendAccounts.dispatchAccount(id: "claude.default", provider: "claude", in: book) == nil &&
              BackendAccounts.dispatchAccount(id: bookLua, provider: "claude", in: book)?.homePath == accountsRoot + "/claude/" + bookLua,
              "a row runs only on a dispatch account")
    try check(BackendAccounts.environment(for: dispatch[0]) == ["CLAUDE_CONFIG_DIR": accountsRoot + "/claude/" + bookLua] &&
              BackendAccounts.environment(for: dispatch[1]) == ["CLAUDE_CONFIG_DIR": accountsRoot + "/claude/" + bookTwo] &&
              BackendAccounts.environment(provider: "claude", in: book) == ["CLAUDE_CONFIG_DIR": accountsRoot + "/claude/" + bookTwo],
              "the dispatcher environment is the bound account's home, not the active one")
    try check(BackendAccounts.environment(for: book.accounts[0]).isEmpty, "claude.default adds nothing (the CLI's own home)")
    let alone = BackendAccountBook(accounts: [book.accounts[0], book.accounts[1],
        BackendAccount(id: bookTwo, provider: "claude", label: "claude-2", homePath: accountsRoot + "/claude/" + bookTwo, signedIn: false)],
        active: ["claude": bookLua])
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: alone).map(\.id) == [bookLua] &&
              !BackendAccounts.multipleDispatch(provider: "claude", in: alone), "one signed-in account: the active account alone")
    try check(BackendAccounts.dispatchAccounts(provider: "codex", in: book).count == 1, "Codex keeps its one account")
    // Session owners: accounts with homes in this fixture's own folder.
    let luaHome = root.appendingPathComponent("homes/lua").path, twoHome = root.appendingPathComponent("homes/two").path
    let homes = [BackendAccount(id: bookLua, provider: "claude", label: "lua", homePath: luaHome, signedIn: true),
                 BackendAccount(id: bookTwo, provider: "claude", label: "claude-2", homePath: twoHome, signedIn: true)]
    let session = "0b9d5c3e-7a51-4a4e-9a51-2f3b8d6c1a77"
    let project = URL(fileURLWithPath: twoHome).appendingPathComponent("projects/-Users-fixture", isDirectory: true)
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("{}\n".utf8).write(to: project.appendingPathComponent(session + ".jsonl"))
    try fm.createDirectory(at: URL(fileURLWithPath: luaHome).appendingPathComponent("projects/-Users-fixture"), withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: luaHome).appendingPathComponent("projects/-Users-fixture/" + session + ".jsonl"))
    try check(BackendAccounts.claudeSessionOwner(sessionID: session, accounts: homes)?.id == bookTwo,
              "a session belongs to the account whose home holds its transcript (an empty file is none)")
    try check(BackendAccounts.claudeSessionOwner(sessionID: "../" + session, accounts: homes) == nil &&
              BackendAccounts.claudeSessionOwner(sessionID: UUID().uuidString.lowercased(), accounts: homes) == nil,
              "no owner for an unknown or malformed id")
    try check(BackendAccounts.claudeProjectsRoot(for: homes[1]).path == twoHome + "/projects", "each account's own projects folder")

    // ---- One quota store per account; older readers see only the active one ----
    let store = root.appendingPathComponent("stores", isDirectory: true)
    try fm.createDirectory(at: store, withIntermediateDirectories: true)
    let legacy = store.appendingPathComponent("claude-quota.json"), lock = store.appendingPathComponent("claude-quota.lock")
    let luaURL = ClaudeQuotaStore.accountURL(accountID: lua, directory: store)
    let twoURL = ClaudeQuotaStore.accountURL(accountID: two, directory: store)
    try check(luaURL != twoURL && luaURL != legacy && twoURL.lastPathComponent.hasPrefix("claude-quota.account-"),
              "each account has its own store file")
    var probes: [String] = []
    func observe(_ account: String, url: URL, active: Bool, at: Date) -> ClaudeQuotaStore.Observation {
        ClaudeQuotaStore.observe(accountID: account, storeURL: url, lockURL: lock, alternateURL: legacy,
                                 mirrorURL: active ? legacy : nil, now: { at }) {
            probes.append(account); return (.ok, claude(account, used: account == lua ? 40 : 70))
        }
    }
    _ = observe(two, url: twoURL, active: true, at: now)
    _ = observe(lua, url: luaURL, active: false, at: now.addingTimeInterval(1))
    try check(probes == [two, lua], "each account is probed for itself (one lock, one after another)")
    try check(ClaudeQuotaStore.load(from: legacy)?.accountID == two && ClaudeQuotaStore.load(from: luaURL)?.accountID == lua,
              "the shared file holds only the active account's store")
    _ = observe(two, url: twoURL, active: true, at: now.addingTimeInterval(60))
    _ = observe(lua, url: luaURL, active: false, at: now.addingTimeInterval(61))
    try check(probes == [two, lua], "125 s spacing holds per account")
    let lateLua = observe(lua, url: luaURL, active: false, at: now.addingTimeInterval(130))
    try check(probes == [two, lua, lua] && lateLua.snapshot?.accountID == lua, "an account probes again after its own 125 s")
    let merged = ClaudeQuotaStore.merged(ClaudeQuotaStore.load(from: twoURL), ClaudeQuotaStore.load(from: legacy), accountID: lua)
    try check(merged?.accountID == two, "another account's stores never become this account's")

    // ---- Refusal receipts per account -------------------------------------------
    let receipts = root.appendingPathComponent("receipts", isDirectory: true)
    try ClaudeQuotaBackoff.record(account: lua, activeID: two, directory: receipts, now: now)
    try check(ClaudeQuotaBackoff.active(account: lua, activeID: two, directory: receipts, now: now.addingTimeInterval(1)) != nil &&
              ClaudeQuotaBackoff.active(account: two, activeID: two, directory: receipts, now: now.addingTimeInterval(1)) == nil,
              "a refusal on lua holds lua only")
    try check(ClaudeQuotaBackoff.active(at: receipts.appendingPathComponent(ClaudeQuotaBackoff.defaultURL.lastPathComponent),
                                        now: now.addingTimeInterval(1)) == nil,
              "an older reader of the shared receipt never sees another account's refusal")
    try ClaudeQuotaBackoff.record(model: "fable", account: lua, activeID: two, directory: receipts, now: now)
    try check(ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: lua, activeID: two, directory: receipts, now: now.addingTimeInterval(1)) == ["fable"] &&
              ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: two, activeID: two, directory: receipts, now: now.addingTimeInterval(1)).isEmpty &&
              ClaudeQuotaBackoff.limitedFamilies(directory: receipts, now: now.addingTimeInterval(1)).isEmpty,
              "a model refusal on lua limits lua's family only, and no older reader")
    try ClaudeQuotaBackoff.record(model: "opus", directory: receipts, now: now)
    try check(ClaudeQuotaBackoff.active(model: "opus", account: two, activeID: two, directory: receipts, now: now.addingTimeInterval(1)) != nil &&
              ClaudeQuotaBackoff.active(model: "opus", account: lua, activeID: two, directory: receipts, now: now.addingTimeInterval(1)) == nil,
              "a receipt without an account belongs to the active account")
    try ClaudeQuotaBackoff.record(account: two, activeID: two, directory: receipts, now: now)
    try check(ClaudeQuotaBackoff.active(at: receipts.appendingPathComponent(ClaudeQuotaBackoff.defaultURL.lastPathComponent),
                                        now: now.addingTimeInterval(1)) != nil, "the active account's refusal stays where older readers look")

    // ---- The account a Claude answer ran on is named (never an email) -----------
    var config = C.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: two, model: "claude-opus-5-5", effort: .max,
        tools: ["read"], scope: .readOnly, permissionProfile: .readOnly, quotaPool: .anthropicShared, quotaPoolAccount: two,
        allowedPaths: [], configurationSHA256: String(repeating: "a", count: 64))
    func snapshot(_ config: C.ExactConfig) -> C.Snapshot {
        C.Snapshot(taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8)), state: .returnedUnverified, revision: 1,
                   children: [.init(id: "n", state: .succeeded, attemptID: "a", candidateID: "c", selectedConfig: config)],
                   result: C.Result(output: "answer", executionVerified: true, taskVerified: false, parityState: .unverified,
                                    nativeReceipt: "/private/fixture/receipt.json"), error: nil)
    }
    try check(C.claudeAccountNotice(snapshot(config), labels: [two: "claude-2"])?.hasSuffix("claude-2") == true,
              "a two-account answer names its account's label")
    // The snapshot wire carries the instance in the bound config and the decision.
    var decided = snapshot(config)
    decided.children[0].routingDecision = .init(routeClass: "standard", resolvedCandidateID: "c", surface: .claude,
        model: config.model, effort: config.effort, quotaPool: .anthropicShared, quotaPoolAccount: two,
        reason: "route_law", quotaRemainingFraction: 0.5)
    var onePool = config; onePool.quotaPoolAccount = nil
    try check((try? C.decodeSnapshot(C.encode(snapshot(onePool)))) != nil, "the fixture snapshot is valid with one account")
    let wire = try C.decodeSnapshot(C.encode(decided))
    try check(wire == decided && String(decoding: try C.encode(decided), as: UTF8.self).contains("\"quota_pool\":\"\(twoPool)\""),
              "a two-account snapshot round-trips with its instance")
    var mismatched = decided; mismatched.children[0].routingDecision?.quotaPoolAccount = lua
    try check((try? C.decodeSnapshot(C.encode(mismatched))) == nil, "a decision on another account's instance is refused")
    var foreign = config; foreign.accountID = lua
    try check((try? C.validate(foreign)) == nil, "an instance names its own row's account")
    try check(C.claudeAccountNotice(snapshot(config), labels: [two: "owner@example.com"])?.hasSuffix(String(two.prefix(8))) == true,
              "an email-like label is never shown")
    config.quotaPoolAccount = nil
    try check(C.claudeAccountNotice(snapshot(config), labels: [two: "claude-2"]) == nil, "one account names no account")
    print("Stage 5 two Claude accounts: \(checks) checks OK; model calls 0")
}
