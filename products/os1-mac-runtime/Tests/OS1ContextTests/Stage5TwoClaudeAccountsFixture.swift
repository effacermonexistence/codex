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
    try runStage5FixRound1Fixtures(check: check, now: now, root: root, claude: claude, input: input, account: account,
                                   request: request, lua: lua, two: two)
    try runStage5FixRound2Fixtures(check: check, now: now, root: root, lua: lua, two: two)
    try runStage5FixRound3Fixtures(check: check, two: two)
    print("Stage 5 two Claude accounts: \(checks) checks OK; model calls 0")
}

/// Stage 5 fix round 1 (FIX-BRIEF-5-1): instance ids (S5-D2), resume only under
/// the bound home (F3), `active` kept on a signed-in account (S5-D3), receipts
/// per account across a switch (F5), readings off the request path (F6), the
/// owner's home and duplicate accounts (S5-D4), the dispatch wiring (F8), the
/// one-account store carry-over (F12) and the write refusal attestation (Part W).
func runStage5FixRound1Fixtures(check: (Bool, String) throws -> Void, now: Date, root: URL,
                                claude: (String, Double, Double?) -> BackendHealth.QuotaSnapshot,
                                input: ([RCCNativeCatalogBuilder.ClaudeAccount]?) -> RCCNativeCatalogBuilder.Input,
                                account: (String, String, Double, Double?, Bool, Set<String>) -> RCCNativeCatalogBuilder.ClaudeAccount,
                                request: String, lua: String, two: String) throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    let fm = FileManager.default
    let luaPool = "anthropic_shared@" + lua

    // ---- S5-D2: an instance row's id hashes its pool ------------------------------
    let contract = String(repeating: "c", count: 64)
    func builderID(_ row: [String: Any], pool: String?) -> String {
        let provider = (row["surface"] as! String).hasPrefix("codex") ? "codex" : "claude"
        let parts = [row["surface"] as! String, provider, row["account_id"] as! String, row["model"] as! String,
                     row["effort"] as! String, row["scope"] as! String, contract] + (pool.map { [$0] } ?? [])
        return "cfg-" + String(C.digest(Data(parts.joined(separator: "\n").utf8)).prefix(32))
    }
    let single = try B.build(input(nil))
    let both = try B.build(input([account(lua, "lua", 20, nil, false, []), account(two, "claude-2", 60, nil, false, [])]))
    try check(single.candidates.allSatisfy { $0["id"] as? String == builderID($0, pool: nil) }, "S5-D2: one account: the base id")
    try check(both.candidates.allSatisfy { row in
        let pool = row["quota_pool"] as! String
        return row["id"] as? String == builderID(row, pool: pool.contains("@") ? pool : nil) &&
            row["configuration_sha256"] as? String == C.digest(Data(([row["surface"] as! String,
                (row["surface"] as! String).hasPrefix("codex") ? "codex" : "claude", row["account_id"] as! String,
                row["model"] as! String, row["effort"] as! String, row["scope"] as! String, contract] +
                (pool.contains("@") ? [pool] : [])).joined(separator: "\n").utf8))
    }, "S5-D2: an instance row's id and configuration hash also its pool")
    let singleClaude = Set(single.candidates.filter { $0["quota_pool"] as? String == "anthropic_shared" }.map { $0["id"] as! String })
    let bothLua = Set(both.candidates.filter { $0["quota_pool"] as? String == luaPool }.map { $0["id"] as! String })
    try check(!singleClaude.isEmpty && singleClaude.isDisjoint(with: bothLua),
              "S5-D2: the active account's row renamed between one and two accounts vanishes (a new id)")
    try check(Set(single.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.map { $0["id"] as! String }) ==
              Set(both.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.map { $0["id"] as! String }),
              "S5-D2: Codex ids unchanged")
    // The cross-language vector (openclaw-rcc-two-claude-accounts.test.mjs builderID).
    let vectorContract = C.digest(Data("stage 5 fixture executor contract".utf8))
    try check(vectorContract == "3d841830e24c8ad0a5bd7cabb66bb35671a408e92c61cf9d65436357ce2acae4" &&
              "cfg-" + String(C.digest(Data(["claude", "claude", lua, "claude-fable-5-1", "max", "read_only", vectorContract,
                                             luaPool].joined(separator: "\n").utf8)).prefix(32)) == "cfg-5f5fc4429dbd46996c68400e4c72bd0a",
              "S5-D2: Swift and the Node fixtures derive the same id")

    // ---- F3: resume only when the transcript is under the bound home -------------
    let homes = root.appendingPathComponent("fix1-homes", isDirectory: true)
    let session = "0b9d5c3e-7a51-4a4e-9a51-2f3b8d6c1a77"
    let boundRoot = homes.appendingPathComponent("bound/projects", isDirectory: true)
    let otherRoot = homes.appendingPathComponent("other/projects", isDirectory: true)
    try fm.createDirectory(at: boundRoot.appendingPathComponent("-p"), withIntermediateDirectories: true)
    try fm.createDirectory(at: otherRoot.appendingPathComponent("-p"), withIntermediateDirectories: true)
    try Data("{}\n".utf8).write(to: otherRoot.appendingPathComponent("-p/" + session + ".jsonl"))
    try check(!BackendAccounts.claudeResumeAllowed(sessionID: session, projectsRoot: boundRoot),
              "F3: a session held by another home is never resumed (only the bound home is read)")
    try Data().write(to: boundRoot.appendingPathComponent("-p/" + session + ".jsonl"))
    try check(!BackendAccounts.claudeResumeAllowed(sessionID: session, projectsRoot: boundRoot), "F3: an empty transcript is none")
    try Data("{}\n".utf8).write(to: boundRoot.appendingPathComponent("-p/" + session + ".jsonl"))
    try check(BackendAccounts.claudeResumeAllowed(sessionID: session, projectsRoot: boundRoot) &&
              !BackendAccounts.claudeResumeAllowed(sessionID: "../-p/" + session, projectsRoot: boundRoot) &&
              !BackendAccounts.claudeResumeAllowed(sessionID: session, projectsRoot: homes.appendingPathComponent("absent")),
              "F3: the bound home's own transcript resumes; a malformed id or a missing root never does")

    // ---- S5-D3: active stays on a signed-in account ----------------------------
    let a1 = "11111111-2222-4333-8444-555555555555", a2 = "66666666-7777-4888-9999-aaaaaaaaaaaa"
    let accountsRoot = BackendAccounts.accountsRoot().path
    func book(default signedInDefault: Bool, _ first: Bool, _ second: Bool, active: String?) -> BackendAccountBook {
        BackendAccountBook(accounts: [
            BackendAccount(id: "claude.default", provider: "claude", label: "Claude", signedIn: signedInDefault),
            BackendAccount(id: a1, provider: "claude", label: "lua", homePath: accountsRoot + "/claude/" + a1, signedIn: first),
            BackendAccount(id: a2, provider: "claude", label: "claude-2", homePath: accountsRoot + "/claude/" + a2, signedIn: second)],
            active: active.map { ["claude": $0] } ?? [:])
    }
    try check(BackendAccounts.keepingActiveClaudeSignedIn(book(default: false, true, false, active: a2)).active["claude"] == a1,
              "S5-D3: a signed-out active account moves to the first signed-in account")
    try check(BackendAccounts.keepingActiveClaudeSignedIn(book(default: true, false, true, active: "claude.default")).active["claude"] == "claude.default",
              "S5-D3: a signed-in active account stays")
    try check(BackendAccounts.keepingActiveClaudeSignedIn(book(default: true, false, false, active: a2)).active["claude"] == a2,
              "S5-D3: never moved to claude.default on its own (unchanged with no other)")
    var forgotten = book(default: false, false, true, active: a1); forgotten.accounts.removeAll { $0.id == a1 }
    try check(BackendAccounts.keepingActiveClaudeSignedIn(forgotten).active["claude"] == a2,
              "S5-D3: a forgotten active account moves to the signed-in one")
    try check(BackendAccounts.keepingActiveClaudeSignedIn(book(default: false, true, true, active: nil)).active["claude"] == a1,
              "S5-D3: an unset active (claude.default, signed out) moves too")

    // ---- S5-D4: the owner's home only while active; one Anthropic account once -----
    var asked: [String] = []
    func identity(_ map: [String: String]) -> (BackendAccount) -> String? {
        { asked.append($0.id); return map[$0.id] }
    }
    let defaultIn = book(default: true, true, true, active: a2)
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: defaultIn, identity: identity([:])).map(\.id) == [a1, a2] &&
              !asked.contains("claude.default"),
              "S5-D4: claude.default signed in but not active is not dispatched, and its home is not read")
    asked = []
    let defaultActive = book(default: true, true, false, active: "claude.default")
    let same = identity(["claude.default": "same-account", a1: "same-account"])
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: defaultActive, identity: same).map(\.id) == ["claude.default"],
              "S5-D4: claude.default active plus lua as the same Anthropic account: one pool, the active one")
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: defaultActive, identity: identity([:])).map(\.id) ==
              ["claude.default", a1], "S5-D4: claude.default active and another account: both dispatch")
    let three = BackendAccountBook(accounts: book(default: false, true, true, active: a2).accounts +
        [BackendAccount(id: "77777777-8888-4999-aaaa-bbbbbbbbbbbb", provider: "claude", label: "third",
                        homePath: accountsRoot + "/claude/77777777-8888-4999-aaaa-bbbbbbbbbbbb", signedIn: true)], active: ["claude": a2])
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: three,
                identity: identity([a1: "x", a2: "x", "77777777-8888-4999-aaaa-bbbbbbbbbbbb": "y"])).map(\.id) ==
              [a2, "77777777-8888-4999-aaaa-bbbbbbbbbbbb"],
              "S5-D4: of two homes of one account the active one dispatches, in the first one's place")
    try check(BackendAccounts.dispatchAccounts(provider: "claude", in: book(default: false, true, true, active: a2),
                identity: identity([a1: "x", a2: "x"])).map(\.id) == [a2],
              "S5-D4: one account signed in twice is one dispatch account")

    // ---- F5: receipts per account across an owner switch of the active account ----
    let receipts = root.appendingPathComponent("fix1-receipts", isDirectory: true)
    try ClaudeQuotaBackoff.record(account: lua, activeID: two, directory: receipts, now: now)
    try ClaudeQuotaBackoff.record(model: "fable", account: lua, activeID: two, directory: receipts, now: now)
    try ClaudeQuotaBackoff.record(model: "opus", account: two, activeID: two, directory: receipts, now: now)
    let later = now.addingTimeInterval(1)
    // The owner makes lua active.
    try check(ClaudeQuotaBackoff.active(account: lua, activeID: lua, directory: receipts, now: later) != nil &&
              ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: lua, activeID: lua, directory: receipts, now: later) == ["fable"],
              "F5: lua keeps its own receipts after it becomes active")
    try check(ClaudeQuotaBackoff.active(account: two, activeID: lua, directory: receipts, now: later) == nil &&
              ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: two, activeID: lua, directory: receipts, now: later) == ["opus"],
              "F5: claude-2 keeps its own receipts after it stops being active")
    try check(ClaudeQuotaBackoff.activeLimitedFamilies(dispatchActiveID: lua, directory: receipts, now: later) == ["fable"] &&
              ClaudeQuotaBackoff.activeAccountWide(dispatchActiveID: lua, directory: receipts, now: later) != nil &&
              ClaudeQuotaBackoff.activeLastAccountRejection(dispatchActiveID: lua, directory: receipts, now: later) == now,
              "F5: health reads the active account's own receipts")
    try check(ClaudeQuotaBackoff.activeLimitedFamilies(dispatchActiveID: two, directory: receipts, now: later) == ["opus"] &&
              ClaudeQuotaBackoff.activeAccountWide(dispatchActiveID: two, directory: receipts, now: later) == nil &&
              ClaudeQuotaBackoff.activeLastAccountRejection(dispatchActiveID: two, directory: receipts, now: later) == nil,
              "F5: health never applies one account's receipts to the other")
    try check(ClaudeQuotaBackoff.limitedOnlyDetail(directory: receipts, now: later, dispatchActiveID: lua)?.english.contains("fable") == true &&
              ClaudeQuotaBackoff.limitedOnlyDetail(directory: receipts, now: later, dispatchActiveID: two)?.english.contains("fable") == false,
              "F5: the limited-only detail names the active account's own families")

    // ---- F6: readings off the request path ------------------------------------
    let stores = root.appendingPathComponent("fix1-stores", isDirectory: true)
    try fm.createDirectory(at: stores, withIntermediateDirectories: true)
    let stagger = stores.appendingPathComponent("claude-quota.lock")
    let luaLock = ClaudeQuotaStore.lockURL(accountID: lua, directory: stores), twoLock = ClaudeQuotaStore.lockURL(accountID: two, directory: stores)
    try check(luaLock != twoLock && luaLock != stagger, "F6: each account has its own fetch lock")
    let luaStore = ClaudeQuotaStore.accountURL(accountID: lua, directory: stores), twoStore = ClaudeQuotaStore.accountURL(accountID: two, directory: stores)
    var fetches: [String] = [], nested: ClaudeQuotaStore.Observation?, nestedElapsed: TimeInterval = 0
    func read(_ id: String, at: Date, fetch: Bool = true, during: () -> Void = {}) -> ClaudeQuotaStore.Observation {
        ClaudeQuotaStore.observe(accountID: id, storeURL: id == lua ? luaStore : twoStore, lockURL: id == lua ? luaLock : twoLock,
                                 staggerURL: stagger, fetch: fetch, now: { at }) {
            fetches.append(id); during(); return (.ok, claude(id, id == lua ? 30 : 50, nil))
        }
    }
    // While lua's reading runs (it holds the stagger), a request needing claude-2's binds the retained one at once.
    // Stage 8a J: one sample of that wait measured 0.2527 s under load (2026-11-25; exit 133 in the full
    // run). The wait cannot end before the stagger wait has passed, whatever the load, so the FASTEST of
    // several samples bounds the stagger wait exactly as one sample did: a 0.3 s stagger never shows a
    // sample under 0.3 s (the 0.25 s ceiling is unchanged), while load would have to delay every one of up
    // to 40 samples (12 s) to fail the correct 0.1 s. No sample may fetch. The constant is pinned as well.
    try check(ClaudeQuotaStore.staggerWait == 0.1, "F6: the stagger wait is 0.1 s (just over a request's tolerance)")
    var nestedSamples = 0
    _ = read(lua, at: now) {
        let budget = ProcessInfo.processInfo.systemUptime + 12
        repeat {
            let started = ProcessInfo.processInfo.systemUptime
            let observed = read(two, at: now)
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            nestedSamples += 1
            if nested == nil || observed.probed || elapsed < nestedElapsed { nested = observed; nestedElapsed = elapsed }
            if observed.probed { break }
        } while nestedElapsed >= 0.25 && nestedSamples < 40 && ProcessInfo.processInfo.systemUptime < budget
    }
    // Fix round 2 (G11): 0.25 s catches a stagger wait of 0.3 s.
    try check(fetches == [lua] && nested?.probed == false && nestedElapsed < 0.25,
              "F6: two fetches never run at once; another account's reading costs a request under ~100 ms (\(nestedElapsed) s, the fastest of \(nestedSamples))")
    _ = read(two, at: now.addingTimeInterval(1))
    try check(fetches == [lua, two], "F6: claude-2 fetches on its own turn")
    _ = read(lua, at: now.addingTimeInterval(60)); _ = read(two, at: now.addingTimeInterval(61))
    try check(fetches == [lua, two], "F6: 125 s spacing per account")
    let noFetch = read(lua, at: now.addingTimeInterval(200), fetch: false)
    try check(fetches == [lua, two] && noFetch.probed == false && noFetch.snapshot?.accountID == lua,
              "F6: a bound (not fetched) account keeps its retained observation")
    let due = ClaudeQuotaStore.stalestDue([(id: lua, store: ClaudeQuotaStore.load(from: luaStore)),
                                           (id: two, store: ClaudeQuotaStore.load(from: twoStore))], now: now.addingTimeInterval(200))
    try check(due == lua, "F6: a catalog fetches only the stalest due account (lua, read first)")
    try check(ClaudeQuotaStore.stalestDue([(id: lua, store: ClaudeQuotaStore.load(from: luaStore)),
                                           (id: two, store: ClaudeQuotaStore.load(from: twoStore))], now: now.addingTimeInterval(30)) == nil &&
              ClaudeQuotaStore.stalestDue([(id: lua, store: ClaudeQuotaStore.load(from: luaStore)), (id: "new", store: nil)],
                                          now: now.addingTimeInterval(30)) == "new",
              "F6: nothing due fetches nothing; an account never read is due first")
    // A same-account caller still waits for its own account's reading and reads its result.
    var waited: ClaudeQuotaStore.Observation?
    _ = read(two, at: now.addingTimeInterval(400)) {
        waited = ClaudeQuotaStore.observe(accountID: two, storeURL: twoStore, lockURL: twoLock, staggerURL: stagger,
                                          lockWait: 0.2, now: { now.addingTimeInterval(400) }) { fetches.append("dup"); return (.ok, nil) }
    }
    try check(!fetches.contains("dup") && waited?.probed == false, "F6: a caller never fetches beside its own account's reading")

    // ---- F12: one account after a two-account period carries its own store -------
    let shared = stores.appendingPathComponent("claude-quota.json")
    var single12: [String] = []
    let carried = ClaudeQuotaStore.observe(accountID: lua, storeURL: shared, lockURL: stagger, alternateURL: luaStore,
                                           now: { now.addingTimeInterval(100) }) { single12.append(lua); return (.ok, nil) }
    try check(single12.isEmpty && carried.snapshot?.accountID == lua,
              "F12: the remaining account's own store keeps its spacing and retained observation")

    // ---- F8: the dispatch decisions, in OS1Context ------------------------------
    let boundAccount = BackendAccount(id: a1, provider: "claude", label: "lua", homePath: accountsRoot + "/claude/" + a1, signedIn: true)
    try check(BackendAccounts.claudeLaunchEnvironment(bound: boundAccount, active: { ["CLAUDE_CONFIG_DIR": "/active"] }) ==
              ["CLAUDE_CONFIG_DIR": accountsRoot + "/claude/" + a1] &&
              BackendAccounts.claudeLaunchEnvironment(bound: nil, active: { ["CLAUDE_CONFIG_DIR": "/active"] }) == ["CLAUDE_CONFIG_DIR": "/active"],
              "F8: the bound account's environment; one account: the active one")
    let twoBook = book(default: false, true, true, active: a2)
    try check(BackendAccounts.claudeReceiptActiveID(bound: boundAccount, in: twoBook) == a2 &&
              BackendAccounts.claudeReceiptActiveID(bound: nil, in: twoBook) == nil &&
              BackendAccounts.claudeReceiptActiveID(in: twoBook) == a2 &&
              BackendAccounts.claudeReceiptActiveID(in: book(default: false, true, false, active: a1)) == nil,
              "F8: receipts are keyed by account only while several accounts dispatch")
    let healthReceipts = root.appendingPathComponent("fix1-health", isDirectory: true)
    try check(BackendAccounts.claudeOtherRunnableAccount(book: twoBook, receipts: healthReceipts, stores: stores, now: now) == "lua",
              "F8: health: another signed-in account can run")
    // Lead decision S6-L22 (release 6b fix round 2): the pins are global; while they do not verify no account runs Claude.
    try check(BackendAccounts.claudeOtherRunnableAccount(book: twoBook, receipts: healthReceipts, stores: stores, now: now,
                                                         pinsUnverified: true) == nil,
              "S6-L22: no other Claude account is runnable while the pins do not verify")
    try ClaudeQuotaBackoff.record(account: a1, activeID: a2, directory: healthReceipts, now: now)
    try check(BackendAccounts.claudeOtherRunnableAccount(book: twoBook, receipts: healthReceipts, stores: stores,
                                                         now: now.addingTimeInterval(1)) == nil &&
              BackendAccounts.claudeOtherRunnableAccount(book: book(default: false, true, false, active: a1),
                                                         receipts: healthReceipts, stores: stores, now: now) == nil,
              "F8: none while the other account is refused, nor with one account")

    // ---- Part W: the write refusal attestation ---------------------------------
    typealias O = RCCNativeAttemptOutcome
    let before = C.digest(Data("the execution workspace".utf8)), empty = C.digest(Data())
    let attested = O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false,
                                  staged: false, stagedDiscarded: false, before: before, after: before)
    try check(attested == C.WriteRefusal(basis: .workspaceUnchanged, workspaceBeforeSHA256: before, workspaceAfterSHA256: before),
              "W: an unchanged workspace attests the write refusal")
    try check(O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false, staged: false,
                             stagedDiscarded: false, before: before, after: C.digest(Data("changed".utf8))) == nil &&
              O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: false, knownFinishedCandidate: false, staged: false,
                             stagedDiscarded: false, before: before, after: before) == nil &&
              O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: true, staged: false,
                             stagedDiscarded: false, before: before, after: before) == nil &&
              O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false, staged: false,
                             stagedDiscarded: false, before: empty, after: empty) == nil &&
              O.writeRefusal(scope: .readOnly, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false, staged: false,
                             stagedDiscarded: false, before: before, after: before) == nil,
              "W: a changed workspace, work before the refusal, a finished candidate or a failed hash attest nothing")
    try check(O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false, staged: true,
                             stagedDiscarded: true, before: before, after: before)?.basis == .stagedCopyDiscarded &&
              O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: true, knownFinishedCandidate: false, staged: true,
                             stagedDiscarded: false, before: before, after: before) == nil,
              "W: a staged writer attests only a discarded stage")
    let moved = O.failure(knownFinishedCandidate: false, dispatched: true, scope: .workspaceWrite, quotaRejectedBeforeExecution: true,
                          workspaceUnchanged: false, writeRefusal: attested)
    let held = O.failure(knownFinishedCandidate: false, dispatched: true, scope: .workspaceWrite, quotaRejectedBeforeExecution: true,
                         workspaceUnchanged: false, writeRefusal: nil)
    try check(moved == O.Report(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: O.providerQuotaRejectedBeforeExecution) &&
              held.status == .effectsUncertain && held.sideEffects == .possible,
              "W: the attested write refusal is a verified no-effect attempt; without it effects stay uncertain")
    try check(O.failure(knownFinishedCandidate: false, dispatched: true, scope: .readOnly, quotaRejectedBeforeExecution: true,
                        workspaceUnchanged: true).error == O.providerQuotaRejectedBeforeExecution,
              "W: read-only behaviour is unchanged")
    // The record's contract: the reason on a write needs the attestation; nothing else carries one.
    let writeConfig = C.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: two, model: "claude-opus-5-5", effort: .max,
        tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite, quotaPool: .anthropicShared,
        quotaPoolAccount: two, allowedPaths: ["**"], configurationSHA256: String(repeating: "a", count: 64))
    func record(_ config: C.ExactConfig, error: String?, refusal: C.WriteRefusal?, stage: C.DispatchStage = .notDispatched) -> C.ExecutionRecord {
        var value = C.ExecutionRecord(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            configurationSHA256: config.configurationSHA256, selectedConfig: config, acknowledgedConfig: nil, observedConfig: nil,
            status: .failed, output: nil, executionVerified: false, taskVerified: false, taskQuality: .unverified,
            parityState: .unverified, nativeReceipt: "/private/fixture/receipt.json", sideEffects: .none, usage: nil,
            error: error, dispatchStage: stage)
        value.writeRefusal = refusal
        return value
    }
    var readConfig = writeConfig; readConfig.scope = .readOnly; readConfig.permissionProfile = .readOnly; readConfig.allowedPaths = []
    readConfig.tools = ["read", "execute"]
    try check((try? C.validate(record(writeConfig, error: O.providerQuotaRejectedBeforeExecution, refusal: attested))) != nil,
              "W: an attested write refusal is a valid record")
    try check((try? C.validate(record(writeConfig, error: O.providerQuotaRejectedBeforeExecution, refusal: nil))) == nil &&
              (try? C.validate(record(writeConfig, error: O.providerQuotaRejectedBeforeExecution,
                                      refusal: C.WriteRefusal(basis: .workspaceUnchanged, workspaceBeforeSHA256: before,
                                                     workspaceAfterSHA256: C.digest(Data("x".utf8)))))) == nil &&
              (try? C.validate(record(writeConfig, error: O.providerQuotaRejectedBeforeExecution,
                                      refusal: C.WriteRefusal(basis: .stagedCopyDiscarded, workspaceBeforeSHA256: before, workspaceAfterSHA256: before)))) == nil,
              "W: a forged write reason (no attestation, a moved hash, a staged basis with no stage) is refused")
    try check((try? C.validate(record(readConfig, error: O.providerQuotaRejectedBeforeExecution, refusal: attested))) == nil &&
              (try? C.validate(record(writeConfig, error: "native_outcome_uncertain_preserved", refusal: attested))) == nil &&
              (try? C.validate(record(readConfig, error: O.providerQuotaRejectedBeforeExecution, refusal: nil))) != nil,
              "W: no other record carries an attestation; read-only unchanged")
    let wire = String(decoding: try C.encode(record(writeConfig, error: O.providerQuotaRejectedBeforeExecution, refusal: attested)), as: UTF8.self)
    try check(wire.contains("\"write_refusal\":{") && wire.contains("\"basis\":\"workspace_unchanged\""), "W: the attestation is on the wire")
    // F4: the typed account refusal, either scope, only as a no-effect record.
    try check((try? C.validate(record(writeConfig, error: C.nativeAccountUnavailable, refusal: nil))) != nil &&
              (try? C.validate(record(readConfig, error: C.nativeAccountUnavailable, refusal: nil))) != nil &&
              (try? C.validate(record(readConfig, error: C.nativeAccountUnavailable, refusal: nil, stage: .dispatched))) == nil,
              "F4: native_account_unavailable is a not-dispatched, no-effect record in either scope")
    // The F2 group receipt of a write refusal is its refused group's only.
    let groupReceipts = root.appendingPathComponent("fix1-group", isDirectory: true)
    let stated = now.addingTimeInterval(2 * 86_400)
    try O.recordClaudeBackoff(.account, directory: groupReceipts, now: now, resetsAt: stated, account: two, model: "claude-fable-5-1",
                              activeID: two)
    let written = Set((try? fm.contentsOfDirectory(atPath: groupReceipts.path)) ?? [])
    try check(written.count == 1 && written.first?.hasPrefix("claude-quota-backoff.group-fable.") == true &&
              ClaudeQuotaBackoff.active(account: two, activeID: two, directory: groupReceipts, now: now.addingTimeInterval(1)) == nil,
              "W: a stated-reset refusal writes its refused group's receipt only (\(written.sorted()))")

    // ---- F8: the host wiring sites name these decisions (a revert fails here) -----
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OS1")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let sites: [(file: String, text: String)] = [
        ("main.swift", #"environmentOverrides: BackendAccounts.claudeLaunchEnvironment(bound: claudeAccount, active: { backendAccountEnvironment("claude") })"#),
        ("main.swift", "previousSessionID.map { !BackendAccounts.claudeResumeAllowed(sessionID: $0, projectsRoot: claudeProjects ?? claudeProjectsRoot()) } == true"),
        ("main.swift", "let boundAccount = BackendAccounts.dispatchAccount(id: t.selectedConfig.accountID, provider: provider, in: dispatchBook)"),
        ("main.swift", #"let claudeAccount = provider == "claude" && BackendAccounts.multipleDispatch(provider: "claude", in: dispatchBook) ? boundAccount : nil"#),
        ("main.swift", "if boundAccount == nil {\n        record.error = RCCRuntimeContract.nativeAccountUnavailable"),
        ("main.swift", "delegatedChild: true, claudeAccount: claudeAccount)"),
        ("main.swift", "activeID: BackendAccounts.claudeReceiptActiveID(bound: claudeAccount))"),
        // Release 6b fix round 3 (S6-L49): on the health probe's one pin resolution.
        // Fix round 3b (S6-L59): the one read after the observations, through `backendHealthRecord`'s injected check.
        ("main.swift", "if !health.claude.usable, health.claude.state != .disabled,\n       let other = otherAccount(ClaudeCLI.unavailableDetail(pins)) {"),
        ("main.swift", "    BackendAccounts.claudeOtherRunnableAccount(book: book, receipts: receipts, now: now, pinsUnverified: pinsProblem() != nil)"),
        ("main.swift", "if let account = RCCRuntimeContract.claudeAccountNotice(result, labels:"),
        ("main.swift", "let observations = ModelAvailability.claudeQuotaObservations(workspace: host.workspace, accounts: claudeDispatch)"),
        // Release 6b fix round 3 (S6-L50): one of the health probe's ordered Claude observations (`ClaudeHealthProbes.live`).
        // Fix round 3b (S6-L57): given the pin resolution the probe awaited.
        ("main.swift", "refreshOther: { ModelAvailability.refreshStalestOtherClaudeAccount(workspace: workspace, awaited: $0) })"),
        ("main.swift", "let modelLimited = ClaudeQuotaBackoff.activeLimitedFamilies(dispatchActiveID: claudeReceiptActiveID, directory: receipts,"),
        ("main.swift", "if ClaudeQuotaBackoff.activeAccountWide(dispatchActiveID: claudeReceiptActiveID, directory: receipts, now: now) != nil {"),
        ("main.swift", "let rejection = ClaudeQuotaBackoff.activeLastAccountRejection(dispatchActiveID: BackendAccounts.claudeReceiptActiveID(in: book),"),
        ("main.swift", "let limited = ClaudeQuotaBackoff.activeLimitedFamilies(dispatchActiveID: BackendAccounts.claudeReceiptActiveID()).joined(separator: \", \")"),
        ("main.swift", "t.selectedConfig.scope == .workspaceWrite { record.writeRefusal = writeRefusal }"),
        // Stage 6b (S6-10): a model refusal reports native_model_unavailable, never the quota error; for a
        // quota failure modelRefusal is nil (the Claude dispatch records a refusal only when the blocker is not
        // a quota), so the quota flag is exactly the stage 5 expression.
        ("main.swift", "quotaRejectedBeforeExecution: modelRefusal == nil && (beforeExecution || writeRefusal != nil), workspaceUnchanged: unchanged,"),
        // Part W, W1: the provider's own pre-work proof reaches a write in either scope (Codex's writer evidence too);
        // the legacy runner's read-only field is unchanged.
        // Fix round 2 (G6), round 3 (S5-D9): and no hook of the owner's other than session setup ran in the Codex turn.
        ("main.swift", "rejection.providerRejectedBeforeWork = codexProviderRejectedBeforeWork(blocker: backendBlocker(error),\n                writerEvidence: appServer.lastTurnQuotaRejectedBeforeExecution && !appServer.lastTurnTaskHookRun)"),
        // Fix round 2 (G6), round 3 (S5-D9): the Claude stream proof also rules out a reported task hook run.
        ("main.swift", "rejection.providerRejectedBeforeWork = backendBlocker(error) == .quotaExhausted &&\n                stream.claudeRejectedBeforeAnyWork(sessionID: activeSessionID)"),
        ("main.swift", "let writeRejectedBeforeWork = quotaExhausted && rejected?.providerRejectedBeforeWork == true"),
        ("main.swift", "let writeRefused = writeRejectedBeforeWork && t.selectedConfig.scope == .workspaceWrite && !knownFinishedCandidate"),
        ("main.swift", "quotaRejectedBeforeExecution: writeRejectedBeforeWork, knownFinishedCandidate: knownFinishedCandidate,"),
        ("ModelAvailability.swift", "let environment = BackendAccounts.environment(for: account)"),
        ("ModelAvailability.swift", #"let accountEnvironment = account.map(BackendAccounts.environment(for:)) ?? backendAccountEnvironment("claude")"#),
        ("main.swift", #"return observeNativeSurfaceAuth(provider: "claude", workspace: host.workspace, book: book, account: account)"#),
        // Release 6b fix round 3 (S6-L53): with the executable read again inside the fetch lock (`current`).
        ("ModelAvailability.swift", "probeClaudeQuota(workspace: workspace, accountID: account.id, environment: environment, executable: current,"),
        ("ModelAvailability.swift", "staggerURL: ClaudeQuotaStore.defaultLockURL, fetch: fetch && executable != .skip, other: other,"),
        ("ModelAvailability.swift", "lockURL: ClaudeQuotaStore.lockURL(accountID: account.id),"),
        ("ModelAvailability.swift", "alternateURL: ClaudeQuotaStore.accountURL(accountID: accountID),"),
        ("ModelAvailability.swift", "let configured = configuredClaude(try claudeModels(workspace: workspace, account: inventoryAccount(account)), config: config)"),
        ("ModelAvailability.swift", "return try claudeCatalogs(workspace: workspace, config: config, account: active)"),
        ("BackendAccountCommands.swift", "let book = BackendAccounts.keepingActiveClaudeSignedIn(refreshed(BackendAccounts.load()))"),
        ("BackendAccountCommands.swift", #"book = provider == "claude" ? BackendAccounts.keepingActiveClaudeSignedIn(book) : book"#),
        ("BackendAccountCommands.swift", "let refreshedBook = BackendAccounts.keepingActiveClaudeSignedIn(refreshed(BackendAccounts.load()))"),
    ]
    for site in sites {
        let found = try source(site.file).components(separatedBy: site.text).count - 1
        try check(found == 1, "F8: \(site.file) names \(site.text) once (\(found) found)")
    }
    print("Stage 5 fix round 1: instance ids, resume under the bound home, active kept signed in, receipts per account, readings off the request path, the owner's home, the dispatch wiring and the write refusal attestation: model calls 0")
}
