import Foundation
import OS1Context

/// Stage 5 fix round 2 (FIX-BRIEF-5-2): Part W never attests a continuation's
/// write (G1), the strict decoder reads the attestation (G2), a failed or
/// malformed hash never attests (G3), a staged ticket attests only its stage
/// (G5), a hook run the Claude stream reports leaves the write unattested (G6),
/// discovery keeps `active` on a signed-in account (G8), the previous active
/// account's receipts survive a switch (G9), one person's two subscriptions
/// are two pools (S5-D8), the status view's dispatch set (G10), and the host
/// wiring sites (F8 pins for G1, G7, G8 and G10).
func runStage5FixRound2Fixtures(check: (Bool, String) throws -> Void, now: Date, root: URL, lua: String, two: String) throws {
    typealias C = RCCRuntimeContract
    typealias O = RCCNativeAttemptOutcome
    let fm = FileManager.default
    let before = C.digest(Data("the execution workspace".utf8)), empty = C.digest(Data())

    // ---- G1, G2, G3, G5: the record contract --------------------------------------
    let claudeWrite = C.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: two, model: "claude-opus-5-5", effort: .max,
        tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite, quotaPool: .anthropicShared,
        quotaPoolAccount: two, allowedPaths: ["**"], configurationSHA256: String(repeating: "a", count: 64))
    let codexWrite = C.ExactConfig(surface: .codex, transport: .codexAppServer, accountID: "acct-codex", model: "gpt-6-sol",
        effort: .high, tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite,
        quotaPool: .openAICodex, allowedPaths: ["**"], configurationSHA256: String(repeating: "b", count: 64))
    var claudeRead = claudeWrite; claudeRead.scope = .readOnly; claudeRead.permissionProfile = .readOnly
    claudeRead.allowedPaths = []; claudeRead.tools = ["read", "execute"]
    func record(_ config: C.ExactConfig, refusal: C.WriteRefusal?, staged: C.StagedWriter? = nil,
                error: String = O.providerQuotaRejectedBeforeExecution) -> C.ExecutionRecord {
        var value = C.ExecutionRecord(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            configurationSHA256: config.configurationSHA256, selectedConfig: config, acknowledgedConfig: nil, observedConfig: nil,
            status: .failed, output: nil, executionVerified: false, taskVerified: false, taskQuality: .unverified,
            parityState: .unverified, nativeReceipt: "/private/fixture/receipt.json", sideEffects: .none, usage: nil,
            error: error, dispatchStage: .notDispatched)
        value.writeRefusal = refusal
        if let staged { value.stagedWriter = staged; value.nativeTurnTerminated = true }
        return value
    }
    let h = C.digest(Data("fixture ticket".utf8))
    func ticket(_ config: C.ExactConfig, staged: Bool = false, quality: Bool = false, continuation: Bool = false) -> C.ExecutionTicket {
        C.ExecutionTicket(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            requestSHA256: h, policySHA256: h, policySourceSHA256: h, sourceFingerprint: h,
            configurationSHA256: config.configurationSHA256, selectedConfig: config, objective: "fixture", instruction: "fixture",
            contextRefs: [], ownedPaths: [],
            continuation: continuation ? C.Continuation(kind: .fullAccessRequired, parentAttemptID: "parent",
                parentNativeReceipt: "/private/fixture/parent.json", parentNativeReceiptSHA256: h, nativeSessionID: "session",
                protectedRoot: "/private/fixture", sourceHead: String(repeating: "0", count: 40), protectedSourceSHA256: h,
                sourceFingerprint: h, requestSHA256: h) : nil,
            qualityContinuation: quality ? C.QualityContinuation(parentAttemptID: "parent",
                parentNativeReceipt: "/private/fixture/parent.json", parentNativeReceiptSHA256: h,
                witnessPath: "/private/fixture/witness.json", witnessSHA256: h, expectedWorkspaceAfterSHA256: before,
                originalInstructionSHA256: h) : nil,
            stagedWriterEnvelopeSHA256: staged ? h : nil, stagedWriterBaseSHA256: staged ? h : nil)
    }
    func valid(_ value: C.ExecutionRecord, _ ticket: C.ExecutionTicket? = nil) -> Bool { (try? C.validate(value, ticket: ticket)) != nil }
    let unchanged = C.WriteRefusal(basis: .workspaceUnchanged, workspaceBeforeSHA256: before, workspaceAfterSHA256: before)
    let attested = record(claudeWrite, refusal: unchanged)

    // G1: never a quality correction's or a continuation's ticket.
    try check(valid(attested, ticket(claudeWrite)), "G1: a first attempt's write refusal is accepted")
    try check(!valid(attested, ticket(claudeWrite, quality: true)) && !valid(attested, ticket(claudeWrite, continuation: true)),
              "G1: a quality correction's or a continuation's write refusal is refused")
    try check((try? C.decodeRecord(C.encode(attested), ticket: ticket(claudeWrite, quality: true))) == nil,
              "G1: the strict decoder refuses it on a quality correction's ticket too")

    // G2: the strict decoder reads the attestation; forged and read-only records stay refused.
    try check((try? C.decodeRecord(C.encode(attested))) == attested && (try? C.decodeRecord(C.encode(attested), ticket: ticket(claudeWrite))) == attested,
              "G2: an attested write refusal round-trips through the strict decoder")
    func wire(_ value: C.ExecutionRecord, _ edit: (inout [String: Any]) -> Void) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: C.encode(value)) as! [String: Any]
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }
    let movedHash = try wire(attested) { object in
        var refusal = object["write_refusal"] as! [String: Any]
        refusal["workspace_after_sha256"] = C.digest(Data("moved".utf8)); object["write_refusal"] = refusal
    }
    let extraField = try wire(attested) { object in
        var refusal = object["write_refusal"] as! [String: Any]; refusal["note"] = "x"; object["write_refusal"] = refusal
    }
    let stagedBasisNoStage = try wire(attested) { object in
        var refusal = object["write_refusal"] as! [String: Any]; refusal["basis"] = "staged_copy_discarded"; object["write_refusal"] = refusal
    }
    let noAttestation = try wire(attested) { object in object.removeValue(forKey: "write_refusal") }
    let refusalObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(unchanged))
    let readOnlyAttested = try wire(record(claudeRead, refusal: nil)) { object in object["write_refusal"] = refusalObject }
    try check([movedHash, extraField, stagedBasisNoStage, noAttestation].allSatisfy { (try? C.decodeRecord($0)) == nil },
              "G2: a forged write reason (a moved hash, an unknown field, a staged basis with no stage, no attestation) is refused by decodeRecord")
    try check((try? C.decodeRecord(readOnlyAttested)) == nil && (try? C.decodeRecord(C.encode(record(claudeRead, refusal: nil)))) != nil,
              "G2: a read-only record never carries one; read-only refusals still decode")

    // G3: the empty input's digest and malformed hashes never attest.
    for hash in [empty, "xyz", String(before.dropLast()), before.uppercased(), before + "0"] {
        try check(!valid(record(claudeWrite, refusal: C.WriteRefusal(basis: .workspaceUnchanged, workspaceBeforeSHA256: hash,
                                                                     workspaceAfterSHA256: hash))),
                  "G3: \(hash == empty ? "the empty digest" : "a malformed hash") is never an attestation hash")
    }

    // G5: a staged ticket attests only its stage, discarded unapplied.
    let discarded = C.StagedWriter(state: .discarded, receiptPath: "/private/fixture/staged.json", receiptSHA256: h)
    let stagedRefusal = C.WriteRefusal(basis: .stagedCopyDiscarded, workspaceBeforeSHA256: before, workspaceAfterSHA256: before)
    try check(valid(record(codexWrite, refusal: stagedRefusal, staged: discarded), ticket(codexWrite, staged: true)),
              "G5: a staged ticket's discarded stage attests")
    try check(!valid(record(codexWrite, refusal: unchanged), ticket(codexWrite, staged: true)) &&
              valid(record(codexWrite, refusal: unchanged), ticket(codexWrite)),
              "G5: a staged ticket never attests an unchanged shared workspace (an unstaged ticket may)")

    // ---- G6: a hook run the Claude stream reports leaves a write unattested ---------
    // (Round 3, S5-D9: session setup runs, SessionStart among them, no longer do;
    // Stage5FixRound3Fixture checks them. G6 stands for every other hook run.)
    let usage: [String: Any] = ["input_tokens": 0, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]
    let session = "4c2f7b0e-61aa-4f3e-9b1d-8e5a2c7d9f10"
    let refusedMessage: [String: Any] = ["type": "assistant", "session_id": session, "is_api_error_message": true, "error": "rate_limit",
        "message": ["id": "quota", "model": "<synthetic>", "usage": usage, "content": [["type": "text", "text": "You've hit your weekly limit"]]]]
    let refusedResult: [String: Any] = ["type": "result", "session_id": session, "is_error": true, "terminal_reason": "api_error",
        "api_error_status": 429, "num_turns": 1, "permission_denials": [], "usage": usage, "result": "You've hit your weekly limit"]
    let initEvent: [String: Any] = ["type": "system", "subtype": "init", "session_id": session, "model": "claude-opus-5-5"]
    func hookEvent(_ subtype: String) -> [String: Any] {
        ["type": "system", "subtype": subtype, "session_id": session, "hook_id": "hook-1", "hook_name": "PreToolUse:Bash",
         "hook_event": "PreToolUse", "uuid": "c0ffee00-0000-4000-8000-000000000001"]
    }
    func stream(_ events: [[String: Any]]) throws -> ExecutionStream {
        let s = ExecutionStream()
        for event in events { s.ingestClaude(try JSONSerialization.data(withJSONObject: event) + Data([10])) }
        s.finishClaude(); return s
    }
    let plain = try stream([initEvent, refusedMessage, refusedResult])
    try check(plain.claudeQuotaRejectedBeforeExecution(sessionID: session) && plain.claudeRejectedBeforeAnyWork(sessionID: session) &&
              !plain.claudeTaskHookRunObserved, "G6: a refusal with no reported hook run is before any work")
    for subtype in ["hook_started", "hook_progress", "hook_response"] {
        let hooked = try stream([hookEvent(subtype), initEvent, refusedMessage, refusedResult])
        try check(hooked.claudeTaskHookRunObserved && !hooked.claudeRejectedBeforeAnyWork(sessionID: session) &&
                  hooked.claudeQuotaRejectedBeforeExecution(sessionID: session),
                  "G6: a reported \(subtype) of a task hook (PreToolUse) leaves the write's proof unproven (the read-only proof is unchanged)")
    }
    try check(O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: false, knownFinishedCandidate: false,
                             staged: false, stagedDiscarded: false, before: before, after: before) == nil,
              "G6: without that proof the host attests nothing (effects uncertain)")
    // Codex: the turn's own hook notifications (here with no readable run) and a
    // hook-added prompt item naming no run: task work (round 3 reads the run).
    let codexTurn = "turn-1", codexThread = "thread-1"
    func codexEvidence(_ methods: [String]) -> CodexTurnRejection.WorkEvidence {
        var work = CodexTurnRejection.WorkEvidence(baselineTotalTokens: nil)
        for method in methods {
            work.observe(["jsonrpc": "2.0", "method": method, "params": ["threadId": codexThread, "turnId": codexTurn]],
                         threadID: codexThread, turnID: codexTurn)
        }
        return work
    }
    let failedTurn: [String: Any] = ["id": codexTurn, "status": "failed", "error": ["codexErrorInfo": "usageLimitExceeded", "message": "limit"],
                                     "items": [["type": "userMessage", "id": "u1"]]]
    var hookPromptTurn = failedTurn; hookPromptTurn["items"] = [["type": "userMessage", "id": "u1"], ["type": "hookPrompt", "id": "h1"]]
    let quiet = codexEvidence(["turn/started"]), hooked = codexEvidence(["turn/started", "hook/started", "hook/completed"])
    try check(CodexTurnRejection.rejectedBeforeExecution(turn: failedTurn, evidence: quiet) &&
              !CodexTurnRejection.taskHookRan(turn: failedTurn, evidence: quiet),
              "G6: a Codex limit refusal with no hook run is before any work")
    try check(CodexTurnRejection.rejectedBeforeExecution(turn: failedTurn, evidence: hooked) &&
              CodexTurnRejection.taskHookRan(turn: failedTurn, evidence: hooked) &&
              CodexTurnRejection.rejectedBeforeExecution(turn: hookPromptTurn, evidence: quiet) &&
              CodexTurnRejection.taskHookRan(turn: hookPromptTurn, evidence: quiet),
              "G6: a Codex turn's hook notifications or hook prompt mark a hook run (the read-only proof is unchanged)")

    // ---- G8: discovery saves `active` on a signed-in account (S5-D3) ----------------
    let a1 = "11111111-2222-4333-8444-555555555555", a2 = "66666666-7777-4888-9999-aaaaaaaaaaaa"
    let accountsRoot = BackendAccounts.accountsRoot().path
    let discovered = BackendAccountBook(accounts: [
        BackendAccount(id: "claude.default", provider: "claude", label: "Claude", signedIn: false),
        BackendAccount(id: a1, provider: "claude", label: "lua", homePath: accountsRoot + "/claude/" + a1, signedIn: true),
        BackendAccount(id: a2, provider: "claude", label: "claude-2", homePath: accountsRoot + "/claude/" + a2, signedIn: true)],
        active: ["claude": a2])
    func probe(_ state: BackendSetupState) -> BackendSetupProvider {
        BackendSetupProvider(provider: "claude", executablePath: "/private/fixture/claude", state: state, checkedAt: now, accountID: a2)
    }
    let saved = BackendSetup.applyingDiscovery([probe(.signedOut)], to: discovered)
    try check(saved.active["claude"] == a1 && saved.accounts.first(where: { $0.id == a2 })?.signedIn == false,
              "G8: discovery that finds the active account signed out saves the signed-in one as active")
    try check(BackendSetup.applying([probe(.signedOut)], to: discovered).active["claude"] == a2,
              "G8: (the probe update alone keeps the signed-out account active; discovery saves through S5-D3)")
    try check(BackendSetup.applyingDiscovery([probe(.signedIn)], to: discovered).active["claude"] == a2 &&
              BackendSetup.applyingDiscovery([probe(.unverified)], to: discovered).active["claude"] == a2,
              "G8: a signed-in or unverified active account stays")

    // ---- G9: the previous active account's receipts survive a switch ----------------
    let switched = root.appendingPathComponent("fix2-receipts", isDirectory: true)
    // claude-2 is active and refused (account-wide and for Fable) ...
    try ClaudeQuotaBackoff.record(account: two, activeID: two, directory: switched, now: now)
    try ClaudeQuotaBackoff.record(model: "fable", account: two, activeID: two, directory: switched, now: now)
    // ... then the owner makes lua active, and lua, now active, is refused too (the legacy files are now lua's).
    let afterSwitch = now.addingTimeInterval(1), readAt = now.addingTimeInterval(2)
    try ClaudeQuotaBackoff.record(account: lua, activeID: lua, directory: switched, now: afterSwitch)
    try ClaudeQuotaBackoff.record(model: "fable", account: lua, activeID: lua, directory: switched, now: afterSwitch)
    try check(ClaudeQuotaBackoff.active(account: two, activeID: lua, directory: switched, now: readAt) != nil &&
              ClaudeQuotaBackoff.lastAccountRejection(account: two, activeID: lua, directory: switched, now: readAt) == now &&
              ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: two, activeID: lua, directory: switched, now: readAt) == ["fable"],
              "G9: claude-2's receipts survive after lua, now active, is refused")
    try check(ClaudeQuotaBackoff.active(account: lua, activeID: lua, directory: switched, now: readAt) != nil &&
              ClaudeQuotaBackoff.lastAccountRejection(account: lua, activeID: lua, directory: switched, now: readAt) == afterSwitch &&
              ClaudeQuotaBackoff.activeAccountWide(dispatchActiveID: lua, directory: switched, now: readAt)?.account == lua,
              "G9: lua reads its own receipts, never claude-2's")

    // ---- S5-D8: one person's two subscriptions are two pools ------------------------
    let homes = root.appendingPathComponent("fix2-homes", isDirectory: true)
    let person = "6a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
    func home(_ name: String, organization: String?) throws -> BackendAccount {
        let directory = homes.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var fields: [String: Any] = ["accountUuid": person]
        if let organization { fields["organizationUuid"] = organization }
        try JSONSerialization.data(withJSONObject: ["oauthAccount": fields]).write(to: directory.appendingPathComponent(".claude.json"))
        return BackendAccount(id: UUID().uuidString.lowercased(), provider: "claude", label: name, homePath: directory.path, signedIn: true)
    }
    let personal = try home("personal", organization: "11111111-2222-4333-8444-555555555555")
    let team = try home("team", organization: "66666666-7777-4888-9999-aaaaaaaaaaaa")
    let teamAgain = try home("team-again", organization: "66666666-7777-4888-9999-AAAAAAAAAAAA")
    let identities = [personal, team, teamAgain].map(BackendAccounts.claudeAccountIdentity)
    try check(identities.allSatisfy { $0 != nil } && identities[0] != identities[1] && identities[1] == identities[2],
              "S5-D8: one person's two organizations are two identities; one organization signed in twice is one")
    let twoHomes = BackendAccountBook(accounts: discovered.accounts.map { var a = $0; a.signedIn = $0.id != "claude.default"; return a },
                                      active: ["claude": a2])
    func dispatched(_ homes: [String: BackendAccount]) -> [String] {
        BackendAccounts.dispatchAccounts(provider: "claude", in: twoHomes,
                                         identity: { homes[$0.id].flatMap(BackendAccounts.claudeAccountIdentity) }).map(\.id)
    }
    try check(dispatched([a1: personal, a2: team]) == [a1, a2] && dispatched([a1: team, a2: teamAgain]) == [a2],
              "S5-D8: a personal plan and a team seat of one person dispatch as two pools; one seat twice dispatches once")

    // ---- G10: the status view's dispatch set (read off the main actor) --------------
    try check(BackendAccounts.claudeStatusAccounts(in: twoHomes, identity: { _ in nil }).map(\.id) == [a1, a2] &&
              BackendAccounts.claudeStatusAccounts(in: twoHomes, identity: { _ in "one" }).isEmpty,
              "G10: one row per dispatch account while several dispatch; none with one")

    // ---- F8 (fix round 2): the host wiring sites name these decisions ----------------
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let sites: [(file: String, text: String)] = [
        // G1: never a continuation's write refusal.
        ("OS1/main.swift", "let writeRefused = writeRejectedBeforeWork && t.selectedConfig.scope == .workspaceWrite && !knownFinishedCandidate &&\n            t.qualityContinuation == nil && t.continuation == nil"),
        // G6: the Claude stream proof also rules out a reported task hook run.
        ("OS1/main.swift", "stream.claudeRejectedBeforeAnyWork(sessionID: activeSessionID)"),
        // G7: the adapter's dispatch-time reading binds the stored observation (no fetch on the request path).
        ("OS1/main.swift", "quota: claudeAccount.map { ModelAvailability.claudeQuotaObservation(workspace: h.workspace, account: $0, fetch: false).snapshot }"),
        // G8: discovery saves through S5-D3.
        ("OS1/BackendAccountCommands.swift", "let book = BackendSetup.applyingDiscovery(stillActive, to: latest)"),
        // G10: the App reads the dispatch set in a detached task.
        ("OS1App/OS1App.swift", "let loaded = await Task.detached(priority: .userInitiated) {\n                let rows = BackendAccounts.claudeStatusAccounts(in: accounts)"),
    ]
    for site in sites {
        let found = try source(site.file).components(separatedBy: site.text).count - 1
        try check(found == 1, "F8 (round 2): \(site.file) names \(site.text) once (\(found) found)")
    }
    // G10: nothing else in the App reads the dispatch identity (so nothing on its main actor).
    let app = sources.appendingPathComponent("OS1App", isDirectory: true)
    let appSources = try fm.contentsOfDirectory(atPath: app.path).filter { $0.hasSuffix(".swift") }
    try check(!appSources.isEmpty, "G10: the App sources are read")
    for name in appSources {
        let text = try String(contentsOf: app.appendingPathComponent(name), encoding: .utf8)
        for call in ["BackendAccounts.dispatchAccounts(", "BackendAccounts.multipleDispatch(", "claudeAccountIdentity",
                     "BackendAccounts.claudeReceiptActiveID(", "BackendAccounts.claudeOtherRunnableAccount(", "ClaudePlanTier.read("] {
            try check(!text.contains(call), "G10: OS1App/\(name) never calls \(call)")
        }
    }
    print("Stage 5 fix round 2: continuations never attest, the strict attestation decoder, hashes, staged tickets, reported hooks, discovery, receipts across a switch, two subscriptions, the status view and the wiring: model calls 0")
}
