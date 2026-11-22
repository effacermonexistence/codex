import Foundation
import OS1Context

/// Stage 5 fix round 3 (FIX-BRIEF-5-3, S5-D9): session setup hook runs (Claude
/// SessionStart, Setup and UserPromptSubmit; Codex sessionStart and
/// userPromptSubmit command hooks) leave a write's pre-execution refusal
/// attested, because every new attempt runs them again; any other hook run
/// reported before the refusal still leaves it unattested. Checked in both
/// decoders, through the host's composition (as `os1 rcc-execute` builds the
/// record) and on the real Core, which re-resolves an attested refusal to the
/// next candidate and keeps an unattested one effects_uncertain (held, never
/// re-dispatched). Then the wiring pins (H3).
func runStage5FixRound3Fixtures(check: (Bool, String) throws -> Void, two: String) throws {
    typealias C = RCCRuntimeContract
    typealias O = RCCNativeAttemptOutcome
    let before = C.digest(Data("the execution workspace".utf8)), changed = C.digest(Data("a hook wrote into it".utf8))

    // ---- Claude: the stream-json decoder (ExecutionStream) ---------------------------
    let usage: [String: Any] = ["input_tokens": 0, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]
    let session = "4c2f7b0e-61aa-4f3e-9b1d-8e5a2c7d9f10"
    let refusedMessage: [String: Any] = ["type": "assistant", "session_id": session, "is_api_error_message": true, "error": "rate_limit",
        "message": ["id": "quota", "model": "<synthetic>", "usage": usage, "content": [["type": "text", "text": "You've hit your weekly limit"]]]]
    let refusedResult: [String: Any] = ["type": "result", "session_id": session, "is_error": true, "terminal_reason": "api_error",
        "api_error_status": 429, "num_turns": 1, "permission_denials": [], "usage": usage, "result": "You've hit your weekly limit"]
    let initEvent: [String: Any] = ["type": "system", "subtype": "init", "session_id": session, "model": "claude-fable-5-1"]
    /// A hook message as the pinned CLIs write it (hook_started, hook_progress,
    /// hook_response, each naming its hook_event); `event` nil names none.
    func hook(_ subtype: String, _ event: String?, _ id: String) -> [String: Any] {
        var value: [String: Any] = ["type": "system", "subtype": subtype, "session_id": session, "hook_id": id,
                                    "hook_name": (event ?? "Unnamed") + ":startup", "uuid": UUID().uuidString.lowercased()]
        if let event { value["hook_event"] = event }
        if subtype != "hook_started" { value["output"] = ""; value["stdout"] = ""; value["stderr"] = "" }
        if subtype == "hook_response" { value["exit_code"] = 0; value["outcome"] = "success" }
        return value
    }
    func run(_ event: String, _ id: String) -> [[String: Any]] { [hook("hook_started", event, id), hook("hook_response", event, id)] }
    func stream(_ events: [[String: Any]]) throws -> ExecutionStream {
        let s = ExecutionStream()
        for event in events { s.ingestClaude(try JSONSerialization.data(withJSONObject: event) + Data([10])) }
        s.finishClaude(); return s
    }
    // The owner's normal case (every OS-1 Claude home configures two SessionStart
    // command hooks with no matcher): both reported before init, a Setup run, the 429.
    let ownerClaude = run("SessionStart", "h1") + run("SessionStart", "h2") + run("Setup", "h3") + [initEvent, refusedMessage, refusedResult]
    let owner = try stream(ownerClaude)
    try check(owner.claudeRejectedBeforeAnyWork(sessionID: session) && !owner.claudeTaskHookRunObserved &&
              owner.claudeQuotaRejectedBeforeExecution(sessionID: session),
              "S5-D9: the owner's SessionStart and Setup hook runs before the 429 leave the write's refusal attested")
    // 2.1.325 with CLAUDE_CODE_EMIT_USER_PROMPT_SUBMIT_HOOK_EVENTS also reports UserPromptSubmit: session setup too.
    let prompted = try stream(run("SessionStart", "h1") + [initEvent] + run("UserPromptSubmit", "h4") + [refusedMessage, refusedResult])
    try check(prompted.claudeRejectedBeforeAnyWork(sessionID: session), "S5-D9: a reported UserPromptSubmit run is session setup")
    // Any other event before the refusal (reported only with --include-hook-events), or a run that names
    // no event, leaves it unattested; the read-only proof is unchanged.
    for event in ["PreToolUse", "PostToolUse", "Stop", "SubagentStart", "Notification", nil] as [String?] {
        for subtype in ["hook_started", "hook_progress", "hook_response"] {
            let s = try stream(run("SessionStart", "h1") + [hook(subtype, event, "h9"), initEvent, refusedMessage, refusedResult])
            try check(!s.claudeRejectedBeforeAnyWork(sessionID: session) && s.claudeTaskHookRunObserved &&
                      s.claudeQuotaRejectedBeforeExecution(sessionID: session),
                      "S5-D9: a \(event ?? "nameless") \(subtype) before the refusal leaves the write unattested")
        }
    }
    // A run reported after the refusal (StopFailure, SessionEnd) is not before it.
    let afterwards = try stream(run("SessionStart", "h1") + [initEvent, refusedMessage] + run("StopFailure", "h6") +
                                run("SessionEnd", "h7") + [refusedResult])
    try check(afterwards.claudeRejectedBeforeAnyWork(sessionID: session) && !afterwards.claudeTaskHookRunObserved,
              "S5-D9: a hook run reported after the refusal does not count")

    // ---- Codex: the app-server turn decoder (CodexTurnRejection) ---------------------
    let threadID = "thread-1", turnID = "turn-1"
    func note(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        ["jsonrpc": "2.0", "method": method, "params": params.merging(["threadId": threadID, "turnId": turnID]) { $1 }]
    }
    /// A HookRunSummary as the app-server v2 sends it in hook/started and hook/completed.
    func runSummary(_ id: String, _ event: String, handler: String) -> [String: Any] {
        ["id": id, "eventName": event, "handlerType": handler, "executionMode": "sync", "scope": "turn",
         "sourcePath": "/private/fixture/.codex/config.toml", "source": "user", "displayOrder": 0, "status": "completed",
         "statusMessage": NSNull(), "startedAt": 1_763_800_000, "completedAt": 1_763_800_001, "durationMs": 1000, "entries": [Any]()]
    }
    func hookNotes(_ id: String, _ event: String, handler: String = "command") -> [[String: Any]] {
        ["hook/started", "hook/completed"].map { note($0, ["run": runSummary(id, event, handler: handler)]) }
    }
    let limit = note("error", ["willRetry": true, "error": ["message": "exceeded retry limit, last status: 429 Too Many Requests",
        "codexErrorInfo": ["responseTooManyFailedAttempts": ["httpStatusCode": 429]]]])
    func evidence(_ messages: [[String: Any]]) -> CodexTurnRejection.WorkEvidence {
        var work = CodexTurnRejection.WorkEvidence(baselineTotalTokens: nil)
        for message in messages { work.observe(message, threadID: threadID, turnID: turnID) }
        return work
    }
    let user: [String: Any] = ["type": "userMessage", "id": "u1"]
    func failedTurn(_ items: [[String: Any]] = []) -> [String: Any] {
        ["id": turnID, "status": "failed", "error": ["codexErrorInfo": ["responseTooManyFailedAttempts": ["httpStatusCode": 429]],
         "message": "exceeded retry limit, last status: 429 Too Many Requests"], "items": [user] + items]
    }
    func hookPrompt(_ runs: [String?]) -> [String: Any] {
        ["type": "hookPrompt", "id": "hp1", "fragments": runs.map { id -> [String: Any] in
            var fragment: [String: Any] = ["text": "context a hook added"]
            if let id { fragment["hookRunId"] = id }
            return fragment
        }]
    }
    func codexProof(_ messages: [[String: Any]], _ items: [[String: Any]] = []) -> (readOnly: Bool, write: Bool) {
        let work = evidence([note("turn/started")] + messages), turn = failedTurn(items)
        let readOnly = CodexTurnRejection.rejectedBeforeExecution(turn: turn, evidence: work)
        return (readOnly, readOnly && !CodexTurnRejection.taskHookRan(turn: turn, evidence: work))
    }
    // The owner's ~/.codex: SessionStart and UserPromptSubmit command hooks in every turn.
    let setupNotes = hookNotes("h1", "sessionStart") + hookNotes("h2", "userPromptSubmit")
    try check(codexProof(setupNotes + [limit]) == (true, true),
              "S5-D9: the owner's sessionStart and userPromptSubmit runs before the refusal leave the write attested")
    for (event, handler) in [("preToolUse", "command"), ("preModelRequest", "command"), ("stop", "command"), ("subagentStart", "command"),
                             ("sessionStart", "prompt"), ("sessionStart", "agent"), ("userPromptSubmit", "mcpTool")] {
        try check(codexProof(setupNotes + hookNotes("h3", event, handler: handler) + [limit]) == (true, false),
                  "S5-D9: a Codex \(event) run (\(handler) handler) before the refusal leaves the write unattested")
    }
    try check(codexProof(setupNotes + [note("hook/started"), limit]) == (true, false),
              "S5-D9: a Codex hook run it cannot read counts as task work")
    try check(codexProof(setupNotes + [limit] + hookNotes("h5", "stop")) == (true, true),
              "S5-D9: a Codex Stop run reported after the refusal does not count")
    // With no limit error streamed (the turn's own error only), the whole turn is before the refusal.
    try check(codexProof(setupNotes + hookNotes("h5", "stop")) == (true, false),
              "S5-D9: with no limit error streamed, a non-setup run anywhere in the turn counts")
    // A hook-added prompt item counts unless each fragment names a quiet run (setup, or after the refusal).
    try check(codexProof(setupNotes + [limit], [hookPrompt(["h1", "h2"])]) == (true, true) &&
              codexProof(setupNotes + [limit] + hookNotes("h5", "stop"), [hookPrompt(["h5"])]) == (true, true),
              "S5-D9: a hook prompt from a setup run (or one after the refusal) leaves the write attested")
    try check(codexProof(setupNotes + [limit], [hookPrompt(["h8"])]) == (true, false) &&
              codexProof(setupNotes + [limit], [hookPrompt([nil])]) == (true, false) &&
              codexProof(setupNotes + [limit], [hookPrompt([])]) == (true, false),
              "S5-D9: a hook prompt from an unknown run, or naming none, leaves the write unattested")

    // ---- The host's composition (main.swift) and the real Core ----------------------
    let claudeWrite = C.ExactConfig(surface: .claude, transport: .claudeCLI, accountID: two, model: "claude-fable-5-1", effort: .max,
        tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite, quotaPool: .anthropicShared,
        quotaPoolAccount: two, allowedPaths: ["**"], configurationSHA256: String(repeating: "a", count: 64))
    let codexWrite = C.ExactConfig(surface: .codex, transport: .codexAppServer, accountID: "acct-codex", model: "gpt-6-astra",
        effort: .max, tools: ["read", "write", "execute"], scope: .workspaceWrite, permissionProfile: .workspaceWrite,
        quotaPool: .openAICodex, allowedPaths: ["**"], configurationSHA256: String(repeating: "b", count: 64))
    /// The record `os1 rcc-execute` writes for a quota-refused, dispatched,
    /// unstaged first write attempt: `proof` is the decoder's
    /// providerRejectedBeforeWork, `after` the execution workspace's hash after.
    func hostRecord(_ config: C.ExactConfig, proof: Bool, after: String) throws -> C.ExecutionRecord {
        let refusal = O.writeRefusal(scope: .workspaceWrite, quotaRejectedBeforeExecution: proof, knownFinishedCandidate: false,
                                     staged: false, stagedDiscarded: false, before: before, after: proof ? after : nil)
        let observed = O.failure(knownFinishedCandidate: false, dispatched: true, scope: .workspaceWrite,
                                 quotaRejectedBeforeExecution: refusal != nil, workspaceUnchanged: false, writeRefusal: refusal)
        let report = RCCNativePreparation.preserveFailureBoundary(observed, knownFinishedCandidate: false, dispatched: true,
                                                                  catalogProvedUnavailable: false)
        var record = C.ExecutionRecord(taskID: "task-fixture", nodeID: "n", attemptID: "a", candidateID: "c",
            configurationSHA256: config.configurationSHA256, selectedConfig: config, acknowledgedConfig: nil, observedConfig: nil,
            status: report.status, output: nil, executionVerified: false, taskVerified: false, taskQuality: .unverified,
            parityState: .unverified, nativeReceipt: "/private/fixture/receipt.json", sideEffects: report.sideEffects, usage: nil,
            error: report.error, dispatchStage: report.dispatchStage)
        if report.error == O.providerQuotaRejectedBeforeExecution { record.writeRefusal = refusal }
        record.nativeTurnTerminated = true
        try check((try? C.validate(record)) != nil, "the host's record is a valid contract record")
        return record
    }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    func coreSettles(_ provider: String, _ record: C.ExecutionRecord) throws -> [String: Any] {
        try writeRefusalHostFlow(root: root, provider: provider, record: String(decoding: try C.encode(record), as: UTF8.self))
    }
    let claudePools = ["anthropic_shared@a1b2c3d4-0001-4a4d-8b24-000000000001", "anthropic_shared@b5c6d7e8-0002-4e0e-9ff5-000000000002"]
    let claudeTaskHook = try stream(run("SessionStart", "h1") + [hook("hook_started", "PreToolUse", "h9"), initEvent, refusedMessage, refusedResult])
    for (label, provider, config, proof, after) in [
        ("Claude: the owner's SessionStart and Setup runs, the workspace unchanged", "claude", claudeWrite,
         owner.claudeRejectedBeforeAnyWork(sessionID: session), before),
        ("Codex: the owner's sessionStart and userPromptSubmit runs, the workspace unchanged", "codex", codexWrite,
         codexProof(setupNotes + [limit]).write, before),
    ] as [(String, String, C.ExactConfig, Bool, String)] {
        let record = try hostRecord(config, proof: proof, after: after)
        try check(record.writeRefusal?.basis == .workspaceUnchanged && record.error == O.providerQuotaRejectedBeforeExecution,
                  "S5-D9 (\(label)): the host attests the refusal")
        let settled = try coreSettles(provider, record)
        let pools = settled["pools"] as? [String] ?? []
        try check(settled["state"] as? String == "returned_unverified" && settled["dispatches"] as? Int == 2 &&
                  settled["re_resolved"] as? Bool == true && settled["first_attempt_state"] as? String == "verified_not_dispatched" &&
                  pools.count == 2 && pools[0] != pools[1] &&
                  (provider == "claude" ? pools == claudePools : pools[0] == "openai_codex"),
                  "S5-D9 (\(label)): Core re-resolves to the next candidate (\(settled))")
    }
    for (label, provider, config, proof, after) in [
        ("Claude: a PreToolUse run before the refusal", "claude", claudeWrite, claudeTaskHook.claudeRejectedBeforeAnyWork(sessionID: session), before),
        ("Claude: the owner's setup runs, a workspace a setup hook changed", "claude", claudeWrite,
         owner.claudeRejectedBeforeAnyWork(sessionID: session), changed),
        ("Codex: a preToolUse run before the refusal", "codex", codexWrite,
         codexProof(setupNotes + hookNotes("h3", "preToolUse") + [limit]).write, before),
        ("Codex: the owner's setup runs, a workspace a setup hook changed", "codex", codexWrite,
         codexProof(setupNotes + [limit]).write, changed),
    ] as [(String, String, C.ExactConfig, Bool, String)] {
        let record = try hostRecord(config, proof: proof, after: after)
        try check(record.writeRefusal == nil && record.status == .effectsUncertain && record.sideEffects == .possible,
                  "S5-D9 (\(label)): the host attests nothing (effects uncertain)")
        let settled = try coreSettles(provider, record)
        try check(settled["state"] as? String == "effects_uncertain" && settled["dispatches"] as? Int == 1 &&
                  settled["re_resolved"] as? Bool == false && (settled["pools"] as? [String])?.first ==
                  (provider == "claude" ? claudePools[0] : "openai_codex"),
                  "S5-D9 (\(label)): Core holds it, never re-dispatched (\(settled))")
    }

    // ---- H3 (F8, fix round 3): the wiring sites name these decisions -----------------
    let sources = root.appendingPathComponent("Sources")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let sites: [(file: String, text: String)] = [
        // The Codex turn records whether a task hook ran (Reviewer B's N1), reset per turn.
        ("OS1/main.swift", "lastTurnTaskHookRun = CodexTurnRejection.taskHookRan(turn: turn, evidence: work)"),
        ("OS1/main.swift", "lastTurnFailureDetail = nil; lastTurnQuotaRejectedBeforeExecution = false; lastTurnRetryAfter = nil\n        lastTurnTaskHookRun = false"),
        // Part W reads it for a Codex write, and the Claude stream's proof for a Claude write.
        ("OS1/main.swift", "writerEvidence: appServer.lastTurnQuotaRejectedBeforeExecution && !appServer.lastTurnTaskHookRun)"),
        ("OS1/main.swift", "stream.claudeRejectedBeforeAnyWork(sessionID: activeSessionID)"),
        // The decoders: session setup never counts, any other run only before the refusal.
        ("OS1Context/ExecutionStream.swift", "public static let claudeSessionSetupHookEvents: Set<String> = [\"SessionStart\", \"Setup\", \"UserPromptSubmit\"]"),
        ("OS1Context/ExecutionStream.swift", "if [\"hook_started\", \"hook_progress\", \"hook_response\"].contains(subtype), quotaRejectionSession == nil,\n               !Self.claudeSessionSetupHookEvents.contains(o[\"hook_event\"] as? String ?? \"\") { claudeTaskHookRunObserved = true }"),
        ("OS1Context/ExecutionStream.swift", "!claudeTaskHookRunObserved && claudeQuotaRejectedBeforeExecution(sessionID: sessionID)"),
        ("OS1Context/CodexTurnRejection.swift", "public static let sessionSetupHookEvents: Set<String> = [\"sessionStart\", \"userPromptSubmit\"]"),
        ("OS1Context/CodexTurnRejection.swift", "if setup || refusalObserved {"),
        ("OS1Context/CodexTurnRejection.swift", "else { refusalObserved = true }"),
    ]
    for site in sites {
        let found = try source(site.file).components(separatedBy: site.text).count - 1
        try check(found == 1, "F8 (round 3): \(site.file) names \(site.text) once (\(found) found)")
    }
    print("Stage 5 fix round 3: session setup hooks leave a write refusal attested (Claude and Codex decoders, the host's record, the real Core), any other hook before the refusal does not, and the wiring: model calls 0")
}

/// scripts/fixtures/stage5-write-refusal-host.mjs: the real Core, offline,
/// settles the host's first-attempt record on a ranked pair of write rows.
func writeRefusalHostFlow(root: URL, provider: String, record: String) throws -> [String: Any] {
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) +
        [root.appendingPathComponent("scripts/fixtures/stage5-write-refusal-host.mjs").path, provider, record]
    process.standardOutput = output; process.standardError = errors
    try process.run()
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    let stderr = errors.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    guard process.terminationStatus == 0, let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
        throw NSError(domain: "Stage5FixRound3Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "write refusal host flow (\(provider)) failed: \(String(decoding: stderr, as: UTF8.self))"])
    }
    return object
}
