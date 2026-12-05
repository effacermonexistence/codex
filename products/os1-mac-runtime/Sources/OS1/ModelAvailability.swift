import Foundation
import CoreFoundation
import OS1Context

/// One metadata reader owns all three reply IDs. Ordinary request() is not
/// concurrent: it may consume and discard another request's response.
struct CodexMetadataReplies {
    static let methods = ["account/read", "model/list", "account/rateLimits/read"]
    let expected: [Int: String]
    private(set) var replies: [String: [String: Any]] = [:]
    private(set) var rateLimitsObservedAt: Date?
    init(firstID: Int) {
        expected = Dictionary(uniqueKeysWithValues: Self.methods.enumerated().map { (firstID + $0.offset, $0.element) })
    }
    var complete: Bool { replies.count == expected.count }
    var requiredReceived: Bool { replies["account/read"] != nil && replies["model/list"] != nil }
    mutating func receive(_ message: [String: Any]) throws -> Bool {
        guard let number = message["id"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue),
              let method = expected[number.intValue] else { return false }
        guard replies[method] == nil else { throw OS1Error.message("Duplicate native metadata response") }
        guard message["result"] != nil || message["error"] != nil else {
            throw OS1Error.message("Invalid native metadata response")
        }
        replies[method] = message
        if method == "account/rateLimits/read", message["error"] == nil, message["result"] is [String: Any] {
            rateLimitsObservedAt = Date()
        }
        return true
    }
    func required(_ method: String) throws -> [String: Any] {
        guard method == "account/read" || method == "model/list",
              let reply = replies[method], reply["error"] == nil,
              let body = reply["result"] as? [String: Any] else {
            throw OS1Error.message("Required native metadata was unavailable")
        }
        return body
    }
    func verifiedAccount() throws -> [String: Any] {
        let body = try required("account/read")
        guard let account = body["account"] as? [String: Any] else {
            throw OS1Error.message("Codex account is unavailable")
        }
        return account
    }
    var optionalRateLimits: [String: Any]? {
        guard let reply = replies["account/rateLimits/read"], reply["error"] == nil else { return nil }
        return reply["result"] as? [String: Any]
    }
}

private final class MetadataCommandResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<(Int32, Data, Data), Error>?
    func store(_ value: Result<(Int32, Data, Data), Error>) { lock.lock(); result = value; lock.unlock() }
    func value() throws -> (Int32, Data, Data) {
        lock.lock(); defer { lock.unlock() }
        guard let result else { throw OS1Error.message("Native metadata command did not finish") }
        return try result.get()
    }
    // Release 3c: one secondary binary's inventory rows.
    private var rowsResult: Result<[ClaudeNativeRow], Error>?
    func storeRows(_ value: Result<[ClaudeNativeRow], Error>) { lock.lock(); rowsResult = value; lock.unlock() }
    func rows() throws -> [ClaudeNativeRow] {
        lock.lock(); defer { lock.unlock() }
        guard let rowsResult else { throw OS1Error.message("Native metadata command did not finish") }
        return try rowsResult.get()
    }
    // Stage 6b (S6-5): the same probe's lineup report (status diagnostics only).
    private var lineupResult: ClaudeCLI.LineupReport?
    func storeLineup(_ value: ClaudeCLI.LineupReport?) { lock.lock(); lineupResult = value; lock.unlock() }
    func lineup() -> ClaudeCLI.LineupReport? { lock.lock(); defer { lock.unlock() }; return lineupResult }
}

/// Fixed native metadata protocol only: initialize, then get_usage. No user
/// message is ever sent. skip_behaviors prevents a seven-day transcript scan;
/// only the provider's public plan windows enter the returned snapshot.
private final class ClaudeQuotaMetadataControl: @unchecked Sendable {
    private let lock = NSLock()
    private let initializeID = UUID().uuidString
    private let usageID = UUID().uuidString
    private var writer: FileHandle?
    private var buffer = Data()
    private var requestedUsage = false
    private var closed = false
    private var initializeRefused = false
    private var usageRefused = false
    private var received: (body: [String: Any], observedAt: Date)?
    private func send(_ id: String, _ request: [String: Any]) {
        guard let writer, let data = try? JSONSerialization.data(withJSONObject:
            ["type": "control_request", "request_id": id, "request": request]) else { closeLocked(); return }
        do { try writer.write(contentsOf: data + Data([10])) } catch { closeLocked() }
    }
    private func closeLocked() {
        closed = true; try? writer?.close(); writer = nil
    }
    func start(_ writer: FileHandle) {
        lock.lock(); defer { lock.unlock() }
        self.writer = writer
        send(initializeID, ["subtype": "initialize"])
    }
    func receive(_ bytes: Data) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, buffer.count + bytes.count <= 512_000 else { closeLocked(); return }
        buffer.append(bytes)
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  message["type"] as? String == "control_response",
                  let response = message["response"] as? [String: Any],
                  let id = response["request_id"] as? String else { continue }
            if id == initializeID, !requestedUsage {
                guard response["subtype"] as? String == "success" else { initializeRefused = true; closeLocked(); return }
                requestedUsage = true
                send(usageID, ["subtype": "get_usage", "skip_behaviors": true])
                // The quota-only wait is bounded independently of startup.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [self] in finish() }
            } else if id == usageID, requestedUsage {
                if response["subtype"] as? String == "success", let body = response["response"] as? [String: Any] {
                    // Observed when the server produced it, not on receipt:
                    // the CLI may answer from its own snapshot (<= 60 s old).
                    received = (body, BackendHealth.QuotaSnapshot.claudeObservedAt(body, receivedAt: Date()))
                } else { usageRefused = true }
                closeLocked(); return
            }
        }
    }
    func finish() { lock.lock(); defer { lock.unlock() }; closeLocked() }
    func snapshot(accountID: String) -> BackendHealth.QuotaSnapshot? { result(accountID: accountID)?.snapshot }
    /// The classified reply, or nil when no get_usage reply arrived (the
    /// caller then names the transport failure).
    func result(accountID: String) -> (outcome: BackendHealth.QuotaProbe.Outcome, snapshot: BackendHealth.QuotaSnapshot?)? {
        lock.lock(); defer { lock.unlock() }
        if initializeRefused || usageRefused { return (.controlUnsupported, nil) }
        guard let received else { return nil }
        return BackendHealth.QuotaSnapshot.claudeUsageOutcome(received.body, accountID: accountID, observedAt: received.observedAt)
    }
    static func fixtureChecks() -> [Bool] {
        var checks: [Bool] = []
        let control = ClaudeQuotaMetadataControl(), pipe = Pipe()
        defer { control.finish(); try? pipe.fileHandleForReading.close() }
        func frame(_ id: String, subtype: String = "success", body: [String: Any] = [:]) -> Data {
            (try? JSONSerialization.data(withJSONObject: ["type": "control_response", "response":
                ["request_id": id, "subtype": subtype, "response": body]]))! + Data([10])
        }
        control.start(pipe.fileHandleForWriting)
        let initialize = (try? JSONSerialization.jsonObject(with: pipe.fileHandleForReading.availableData)) as? [String: Any]
        checks.append(initialize?["type"] as? String == "control_request" &&
            (initialize?["request"] as? [String: Any])?["subtype"] as? String == "initialize")
        control.receive(frame(control.initializeID))
        let usage = (try? JSONSerialization.jsonObject(with: pipe.fileHandleForReading.availableData)) as? [String: Any]
        let request = usage?["request"] as? [String: Any]
        checks.append(request?["subtype"] as? String == "get_usage" && request?["skip_behaviors"] as? Bool == true)
        control.receive(frame("wrong-response-id", body: ["rate_limits_available": true]))
        checks.append(control.snapshot(accountID: "claude.default") == nil)
        let body: [String: Any] = ["rate_limits_available": true, "rate_limits": ["limits": [
            ["kind": "weekly_all", "percent": 99, "resets_at": "2099-01-01T00:00:00Z", "scope": NSNull(),
             "severity": "critical", "is_active": true]]]]
        let result = frame(control.usageID, body: body), middle = result.count / 2
        control.receive(Data(result.prefix(middle)))
        checks.append(control.snapshot(accountID: "claude.default") == nil)
        control.receive(Data(result.dropFirst(middle)))
        checks.append(control.snapshot(accountID: "claude.default")?.effectiveRemaining(accountID: "claude.default") == 1)
        let unsupported = ClaudeQuotaMetadataControl(), other = Pipe()
        unsupported.start(other.fileHandleForWriting)
        _ = other.fileHandleForReading.availableData
        unsupported.receive(frame(unsupported.initializeID, subtype: "error"))
        checks.append(unsupported.snapshot(accountID: "claude.default") == nil)
        checks.append(unsupported.result(accountID: "claude.default")?.outcome == .controlUnsupported)
        unsupported.finish(); try? other.fileHandleForReading.close()
        // The CLI's answer after HTTP 429 (2026-10-19): rate_limits without
        // live rows. Named, never adopted; and a live reply's observation
        // time is the server's as_of, not its receipt.
        func replied(_ body: [String: Any]) -> ClaudeQuotaMetadataControl {
            let probe = ClaudeQuotaMetadataControl(), pipe = Pipe()
            probe.start(pipe.fileHandleForWriting)
            _ = pipe.fileHandleForReading.availableData
            probe.receive(frame(probe.initializeID))
            _ = pipe.fileHandleForReading.availableData
            probe.receive(frame(probe.usageID, body: body))
            probe.finish(); try? pipe.fileHandleForReading.close()
            return probe
        }
        let seeded = replied(["rate_limits_available": true, "rate_limits": ["five_hour": ["utilization": 9]]])
        checks.append(seeded.result(accountID: "claude.default")?.outcome == .usageEndpointFallback &&
                      seeded.snapshot(accountID: "claude.default") == nil)
        let asOf = Date().addingTimeInterval(-30)
        var dated = body
        dated["rate_limits"] = (body["rate_limits"] as! [String: Any]).merging(["seven_day_breakdown":
            ["as_of": ISO8601DateFormatter().string(from: asOf)]]) { _, new in new }
        let live = replied(dated).result(accountID: "claude.default")
        checks.append(live?.outcome == .ok && live.flatMap { $0.snapshot.map { abs($0.observedAt.timeIntervalSince(asOf)) < 1 } } == true)
        return checks
    }
}

/// Availability only. Neither model ranking nor permission authority lives here.
struct ClaudeModelCapability: Codable, Equatable {
    let model: String
    let supportedEfforts: [String]
    enum CodingKeys: String, CodingKey {
        case model
        case supportedEfforts = "supported_efforts"
    }
}

// The per-run Claude inventory cache (`ClaudeInventoryCache`) lives in OS1Context (fix G6).

/// Release 3c: the row type lives in OS1Context (`ClaudeNativeRow`) so the
/// alias guard and the two-binary union are fixture-tested there; a row now
/// also names the pinned binary that listed it (nil: the base lookup).
typealias NativeClaudeModel = ClaudeNativeRow

enum ModelAvailability {
    /// Unpaid, no-prompt plan metadata through the one shared observation
    /// (`ClaudeQuotaStore`): at most one probe per account every 125 s across
    /// all OS-1 processes, one process probing at a time, and a failed probe
    /// keeps the last good observation. Returns the newest retainable
    /// observation (up to ten minutes old, same account, no reset since);
    /// `QuotaSnapshot.estimate` decides whether it is dispatch evidence.
    /// Timeout, absent rows, the CLI's fallback body and account switches
    /// never become 0% or 100% remaining, nor an auth failure.
    static func claudeQuota(workspace: String) -> BackendHealth.QuotaSnapshot? {
        claudeQuotaObservation(workspace: workspace).snapshot
    }
    /// `awaited` (lead decision S6-L57): the pin resolution the caller already
    /// awaited (`os1 backend-health --refresh`); nil: the published one.
    static func claudeQuotaObservation(workspace: String, awaited: ClaudeCLI.Resolution? = nil) -> ClaudeQuotaStore.Observation {
        let book = BackendAccounts.load()
        // Stage 5: with several dispatch accounts the active one reads and
        // writes its own store too (its 125 s spacing survives a switch).
        if BackendAccounts.multipleDispatch(provider: "claude", in: book),
           let active = BackendAccounts.dispatchAccount(id: BackendAccounts.active(provider: "claude", in: book).id,
                                                        provider: "claude", in: book) {
            return claudeQuotaObservation(workspace: workspace, account: active, awaited: awaited)
        }
        let accountID = BackendAccounts.active(provider: "claude", in: book).id
        let environment = BackendAccounts.environment(provider: "claude", in: book)
        // Another writer's observation (an older build's health record) is
        // both an attempt the spacing must respect and a usable observation.
        let other = BackendHealth.load(maxAge: BackendHealth.QuotaSnapshot.retainedMaximumAge + 60,
                                       invalidateReset: false)?.claude.quota
        // Lead decision S6-L29: the usage probe never waits in the pin gate;
        // with nothing published to read it skips this round (no fetch).
        // Lead decision S6-L57 (fix round 3b): a caller that awaited a
        // resolution (the health probe) gives it here, so that resolution
        // decides whether to fetch; what runs is still read again below.
        let executable = awaited.map { ClaudeCLIHost.publishedExecutable($0) } ?? ClaudeCLIHost.publishedExecutable()
        // A real account-wide quota refusal supersedes any earlier observation,
        // including one retained past the refusal's 300 s cooldown.
        // Stage 5 fix round 1 (F12): after a two-account period the remaining
        // account's own store is read beside the shared file, so its 125 s
        // spacing and retained observation carry over.
        return ClaudeQuotaStore.observe(accountID: accountID, alternateURL: ClaudeQuotaStore.accountURL(accountID: accountID),
                                        fetch: executable != .skip, other: other,
                                        rejectedAt: ClaudeQuotaBackoff.lastAccountRejection()) {
            // Lead decision S6-L53 (fix round 3): what runs is read again here, inside the quota fetch lock
            // and right before the launch (the wait for the lock can be 12 s): the published executable
            // with its re-stat, as at a0da27a9. Nothing to read now: no probe, no recorded attempt.
            let current = ClaudeCLIHost.publishedExecutable()
            guard current != .skip else { return nil }
            return probeClaudeQuota(workspace: workspace, accountID: accountID, environment: environment, executable: current)
        }
    }
    /// Stage 5: one dispatch account's observation while more than one
    /// dispatches: its own store (`ClaudeQuotaStore.accountURL`, the active
    /// account's mirrored to the shared file), its own refusals, 125 s per
    /// account. Fix round 1 (F6): its own fetch lock plus the shared stagger
    /// (`ClaudeQuotaStore.lockURL`, `staggerURL`): never two fetches at once,
    /// and never a wait on another account's reading. `fetch` false binds the
    /// stored observation only.
    static func claudeQuotaObservation(workspace: String, account: BackendAccount, fetch: Bool = true,
                                       awaited: ClaudeCLI.Resolution? = nil) -> ClaudeQuotaStore.Observation {
        let activeID = BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id
        let active = account.id == activeID
        let other = active ? BackendHealth.load(maxAge: BackendHealth.QuotaSnapshot.retainedMaximumAge + 60,
                                                invalidateReset: false)?.claude.quota : nil
        let environment = BackendAccounts.environment(for: account)
        // Lead decision S6-L29: never a wait in the pin gate (see above).
        // S6-L57: the resolution the caller awaited, when it gives one.
        let executable = fetch ? (awaited.map { ClaudeCLIHost.publishedExecutable($0) } ?? ClaudeCLIHost.publishedExecutable()) : .skip
        return ClaudeQuotaStore.observe(accountID: account.id, storeURL: ClaudeQuotaStore.accountURL(accountID: account.id),
            lockURL: ClaudeQuotaStore.lockURL(accountID: account.id),
            alternateURL: ClaudeQuotaStore.defaultURL, mirrorURL: active ? ClaudeQuotaStore.defaultURL : nil,
            staggerURL: ClaudeQuotaStore.defaultLockURL, fetch: fetch && executable != .skip, other: other,
            rejectedAt: ClaudeQuotaBackoff.lastAccountRejection(account: account.id, activeID: activeID)) {
            // S6-L53: read again inside the fetch lock, right before the launch (see above).
            let current = ClaudeCLIHost.publishedExecutable()
            guard current != .skip else { return nil }
            return probeClaudeQuota(workspace: workspace, accountID: account.id, environment: environment, executable: current,
                                    dispatchAccount: account)
        }
    }
    /// Stage 5 fix round 1 (F6): every dispatch account's observation for one
    /// catalog, fetching at most one (the stalest due, `ClaudeQuotaStore.stalestDue`);
    /// the others bind their retained observations (fresh up to 120 s,
    /// retained up to 600 s: the builder's and Core's rules).
    static func claudeQuotaObservations(workspace: String, accounts: [BackendAccount]) -> [String: ClaudeQuotaStore.Observation] {
        let stores = accounts.map { account in
            (id: account.id, store: ClaudeQuotaStore.merged(ClaudeQuotaStore.load(from: ClaudeQuotaStore.accountURL(accountID: account.id)),
                ClaudeQuotaStore.load(from: ClaudeQuotaStore.defaultURL), accountID: account.id)) }
        let due = ClaudeQuotaStore.stalestDue(stores, now: Date())
        return Dictionary(accounts.map { account in
            (account.id, claudeQuotaObservation(workspace: workspace, account: account, fetch: account.id == due)) },
            uniquingKeysWith: { first, _ in first })
    }
    /// Stage 5 fix round 1 (F6): the background health refresh, after the
    /// active account, reads the stalest non-active dispatch account (at most
    /// one extra reading per poll), so catalog builds rarely fetch at all.
    static func refreshStalestOtherClaudeAccount(workspace: String, awaited: ClaudeCLI.Resolution? = nil) {
        let book = BackendAccounts.load()
        let activeID = BackendAccounts.active(provider: "claude", in: book).id
        let others = BackendAccounts.dispatchAccounts(provider: "claude", in: book).filter { $0.id != activeID }
        guard others.count >= 1, BackendAccounts.multipleDispatch(provider: "claude", in: book) else { return }
        let stores = others.map { account in
            (id: account.id, store: ClaudeQuotaStore.merged(ClaudeQuotaStore.load(from: ClaudeQuotaStore.accountURL(accountID: account.id)),
                ClaudeQuotaStore.load(from: ClaudeQuotaStore.defaultURL), accountID: account.id)) }
        guard let due = ClaudeQuotaStore.stalestDue(stores, now: Date()), let account = others.first(where: { $0.id == due }) else { return }
        _ = claudeQuotaObservation(workspace: workspace, account: account, awaited: awaited)
    }
    /// One native get_usage round trip, classified. A reply that arrived is
    /// judged on its body even if the CLI's exit was not clean afterwards.
    /// Stage 5: `dispatchAccount` probes that account, which must still be a
    /// dispatch account with the same home afterwards (else the active one).
    /// Lead decision S6-L29: `published` is the binary read from the
    /// published pin resolution (`ClaudeCLIHost.publishedExecutable`), never
    /// waited for; the caller skips the round (no probe) for `.skip`.
    private static func probeClaudeQuota(workspace: String, accountID: String, environment: [String: String],
                                         executable published: ClaudeCLIHost.PublishedExecutable,
                                         dispatchAccount: BackendAccount? = nil)
        -> (outcome: BackendHealth.QuotaProbe.Outcome, snapshot: BackendHealth.QuotaSnapshot?) {
        guard case .executable(let executable) = published else { return (.executableMissing, nil) }
        let control = ClaudeQuotaMetadataControl()
        defer { control.finish() }
        let output = try? commandOutput(executable, ["--safe-mode", "--print", "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose", "--strict-mcp-config", "--mcp-config",
            "{\"mcpServers\":{}}", "--tools", "", "--no-session-persistence"],
            timeout: 8, currentDirectory: workspace, isProvider: true,
            environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, environment),
            onOutput: { control.receive($0) }, interactiveStdin: { control.start($0) })
        if let dispatchAccount {
            guard BackendAccounts.dispatchAccount(id: accountID, provider: "claude", in: BackendAccounts.load())?.homePath ==
                dispatchAccount.homePath else { return (.accountChanged, nil) }
        } else {
            guard BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id == accountID,
                  BackendAccounts.environment(provider: "claude", in: BackendAccounts.load()) == environment else {
                return (.accountChanged, nil)
            }
        }
        if var classified = control.result(accountID: accountID) {
            if classified.outcome == .ok, var snapshot = classified.snapshot,
               let type = snapshot.plan?.key.split(separator: ":").dropFirst().first.map(String.init),
               ProviderPlan.needsClaudeTier(subscriptionType: type, windows: snapshot.windows) {
                let tier = ClaudePlanTier.read(configDirectory: environment["CLAUDE_CONFIG_DIR"])
                snapshot.plan = ProviderPlan.claude(subscriptionType: type, tier: tier, windows: snapshot.windows)
                classified.snapshot = snapshot
            }
            return classified
        }
        guard let output else { return (.timeoutOrNoReply, nil) }
        return (output.0 == 0 ? .timeoutOrNoReply : .exitNonzero, nil)
    }
    static func selfTest() throws {
        let daybreak: [String: Any] = ["model": "gpt-daybreak-blue-latest", "defaultReasoningEffort": "high",
            "supportedReasoningEfforts": [["reasoningEffort": "high"], ["reasoningEffort": "ultra"]]]
        let sol: [String: Any] = ["model": "gpt-5.6-sol", "defaultReasoningEffort": "medium",
            "supportedReasoningEfforts": [["reasoningEffort": "medium"]]]
        let fable: [String: Any] = ["value": "claude-fable-5-1[1m]", "resolvedModel": "claude-fable-5-1",
            "supportsEffort": true, "supportedEffortLevels": ["low", "high"]]
        // Release 3c: `sonnet` names a row only when it resolves to its pin.
        let sonnet: [String: Any] = ["value": "sonnet", "resolvedModel": "claude-sonnet-5-5",
            "supportsEffort": true, "supportedEffortLevels": ["medium"]]
        let defaults: [String: Any] = ["value": "default", "resolvedModel": "claude-opus-5[1m]",
            "supportsEffort": true, "supportedEffortLevels": ["high", "max"]]
        // The 2026-10-15 CLI 2.1.290 inventory row, keys as observed (both
        // effort keys absent), and the equivalent null/false/empty spellings.
        let haiku: [String: Any] = ["value": "haiku", "resolvedModel": "claude-haiku-4-5-20251001",
            "description": "Haiku 4.5 · Fastest for quick answers"]
        let haikuNull = haiku.merging(["supportsEffort": NSNull(), "supportedEffortLevels": NSNull()]) { _, n in n }
        let haikuFalse = haiku.merging(["supportsEffort": false, "supportedEffortLevels": [String]()]) { _, n in n }
        let haikuParsed = (try? JSONSerialization.jsonObject(with: Data(
            #"{"value":"haiku","resolvedModel":"claude-haiku-4-5-20251001","supportsEffort":false,"supportedEffortLevels":[]}"#.utf8)))
            as? [String: Any] ?? [:]
        let effortlessRows = claudeRows([fable, haiku])
        let opusOnly = NativeClaudeModel(model: "claude-opus-5-5", invocation: "opus", efforts: ["low", "max"])
        let haikuNative = NativeClaudeModel(model: "claude-haiku-4-5-20251001", invocation: "haiku", efforts: ["none"])
        let mixed = [ClaudeModelCapability(model: "claude-opus-5-5", supportedEfforts: ["low", "max"]),
                     ClaudeModelCapability(model: "claude-haiku-4-5-20251001", supportedEfforts: ["none"]),
                     ClaudeModelCapability(model: "odd", supportedEfforts: ["none", "low"])]
        let checks = [
            codexRows([daybreak, sol]).count == 2,
            !codexRows([sol]).contains { $0.slug.contains("daybreak") },
            codexRows([sol])[0].supportedEfforts == ["medium"],
            codexRows([]).isEmpty,
            codexRows([daybreak.merging(["hidden": true]) { _, n in n }]).isEmpty,
            codexRows([sol, sol]).count == 1,
            claudeRows([fable, sonnet]).contains { $0.model == "fable" && $0.invocation == "claude-fable-5-1[1m]" },
            !claudeRows([sonnet]).contains { $0.model == "fable" },
            claudeRows([sonnet])[0].efforts == ["medium"],
            claudeRows([]).isEmpty,
            claudeRows([defaults]).isEmpty,
            !claudeRows([defaults, sonnet]).contains { $0.model == "opus" },
            claudeRows([["value": "fable"]]).isEmpty,
            claudeRows([fable.merging(["supportedEffortLevels": ["ultra"]]) { _, n in n }]).isEmpty,
            // One native row with several configured names keeps a fixed
            // order (value, resolved id, family alias) in every process.
            claudeRows([fable, sonnet]).map(\.model) ==
                ["claude-fable-5-1", "fable", "sonnet", "claude-sonnet-5-5"],
            excludingModelLimited(["fable", "opus", "sonnet", "claude-fable-5-1[1m]"].map {
                ClaudeModelCapability(model: $0, supportedEfforts: ["low"]) }, limited: ["fable"]).map(\.model) == ["opus", "sonnet"],
            excludingModelLimited([ClaudeModelCapability(model: "opus", supportedEfforts: ["xhigh"])], limited: []).count == 1,
            // RCC catalog preference follows Claude's own inventory order,
            // not the alphabetical configured order; unknown rows keep theirs.
            inventoryOrdered(["fable", "opus", "sonnet", "zeta"].map { ClaudeModelCapability(model: $0, supportedEfforts: ["low"]) },
                native: ["opus", "sonnet", "fable"]).map(\.model) == ["opus", "sonnet", "fable", "zeta"],
            inventoryOrdered([ClaudeModelCapability(model: "b", supportedEfforts: []), ClaudeModelCapability(model: "a", supportedEfforts: [])],
                native: []).map(\.model) == ["b", "a"],
            // Coverage requires the resolved ID, not the invocation alias.
            unprofiledResolvedModels(claudeRows([["value": "haiku", "resolvedModel": "claude-haiku-5-5"]]),
                profiled: ["haiku"]) == ["claude-haiku-5-5"],
            unprofiledResolvedModels(claudeRows([["value": "haiku", "resolvedModel": "claude-haiku-5-5"]]),
                profiled: ["claude-haiku-5-5"]).isEmpty,
            unprofiledResolvedModels(claudeRows([["value": "fable", "resolvedModel": "claude-fable-5-2",
                "supportsEffort": true, "supportedEffortLevels": ["max"]]]), profiled: ["fable"]) == ["claude-fable-5-2"],
            // Every name of one native row shares that row's rank.
            nativeRowRanks(claudeRows([fable, sonnet])) ==
                ["claude-fable-5-1": 0, "fable": 0, "sonnet": 1, "claude-sonnet-5-5": 1],
            // Effort "none" (2026-10-15): a row with no effort control is one
            // fixed level under every name; anything half-stated is skipped.
            effortlessRows.map(\.model) == ["claude-fable-5-1", "fable", "haiku", "claude-haiku-4-5-20251001"],
            effortlessRows.filter { $0.invocation == "haiku" }.allSatisfy { $0.efforts == ["none"] },
            effortlessRows.filter { $0.invocation != "haiku" }.allSatisfy { !$0.efforts.contains("none") },
            claudeRows([haikuNull]).map(\.efforts) == [["none"], ["none"]],
            claudeRows([haikuFalse]).map(\.efforts) == [["none"], ["none"]],
            claudeRows([haikuParsed]).map(\.efforts) == [["none"], ["none"]],
            claudeRows([haiku.merging(["supportsEffort": false, "supportedEffortLevels": ["low"]]) { _, n in n }]).isEmpty,
            claudeRows([haiku.merging(["supportsEffort": "false"]) { _, n in n }]).isEmpty,
            claudeRows([haiku.merging(["supportsEffort": NSNumber(value: 0)]) { _, n in n }]).isEmpty,
            claudeRows([haiku.merging(["supportsEffort": true]) { _, n in n }]).isEmpty,
            claudeRows([haiku.merging(["resolvedModel": NSNull()]) { _, n in n }]).isEmpty,
            claudeRows([["value": "haiku"]]).isEmpty,
            nativeRowRanks(effortlessRows)["claude-haiku-4-5-20251001"] == 1 && nativeRowRanks(effortlessRows)["haiku"] == 1,
            // "none" runs only a model whose whole row is ["none"].
            nativeClaudeRowAdmits(haikuNative, model: "claude-haiku-4-5-20251001", effort: "none"),
            !nativeClaudeRowAdmits(haikuNative, model: "claude-haiku-4-5-20251001", effort: "low"),
            !nativeClaudeRowAdmits(NativeClaudeModel(model: "odd", invocation: "odd", efforts: ["none", "low"]), model: "odd", effort: "none"),
            !nativeClaudeRowAdmits(opusOnly, model: "claude-opus-5-5", effort: "none"),
            nativeClaudeRowAdmits(opusOnly, model: "claude-opus-5-5", effort: "max"),
            !nativeClaudeRowAdmits(opusOnly, model: "opus", effort: "max"),
            // The legacy router never sees "none"; an authorization carries an
            // effortless row only for its own selected tuple.
            legacyRoutableClaude(mixed) == [mixed[0], ClaudeModelCapability(model: "odd", supportedEfforts: ["low"])],
            authorizationClaudeModels(mixed, provider: "codex", model: "gpt-6-luna", effort: "low") == legacyRoutableClaude(mixed),
            authorizationClaudeModels(mixed, provider: "claude", model: "claude-opus-5-5", effort: "max") == legacyRoutableClaude(mixed),
            authorizationClaudeModels(mixed, provider: "claude", model: "claude-haiku-4-5-20251001", effort: "none") ==
                [mixed[0], mixed[1], ClaudeModelCapability(model: "odd", supportedEfforts: ["low"])],
            authorizationClaudeModels(mixed, provider: "codex", model: "claude-haiku-4-5-20251001", effort: "none") == legacyRoutableClaude(mixed),
            authorizationClaudeModels([mixed[0]], provider: "codex", model: "x", effort: "low") == [mixed[0]],
        ] + inventoryCacheChecks(claudeRows([sonnet])) + [
            deferAlternateInventory(preference: "codex", codexReady: true, workflow: false),
            !deferAlternateInventory(preference: "auto", codexReady: true, workflow: false),
            !deferAlternateInventory(preference: "claude", codexReady: true, workflow: false),
            !deferAlternateInventory(preference: "codex", codexReady: false, workflow: false),
            !deferAlternateInventory(preference: "codex", codexReady: true, workflow: true),
        ] + metadataReplyChecks() + ClaudeQuotaMetadataControl.fixtureChecks()
        guard checks.allSatisfy({ $0 }) else { throw OS1Error.message("Model availability regression failed") }
        print("OS-1 account model metadata: \(checks.count) checks OK")
    }
    static func metadataReplyChecks() -> [Bool] {
        var checks: [Bool] = []
        func response(_ id: Int, _ body: [String: Any]) -> [String: Any] { ["id": id, "result": body] }
        var ordered = CodexMetadataReplies(firstID: 10)
        do {
            _ = try ordered.receive(response(12, ["rateLimits": [:]]))
            checks.append(ordered.rateLimitsObservedAt != nil)
            _ = try ordered.receive(response(11, ["data": []]))
            checks.append(!ordered.requiredReceived && !ordered.complete)
            _ = try ordered.receive(response(10, ["account": ["type": "chatgpt"]]))
            checks.append(ordered.requiredReceived && ordered.complete)
            checks.append((try ordered.required("account/read"))["account"] is [String: Any])
            checks.append(ordered.optionalRateLimits != nil)
            do { _ = try ordered.receive(response(10, [:])); checks.append(false) } catch { checks.append(true) }
        } catch { checks.append(false) }
        var missing = CodexMetadataReplies(firstID: 20)
        do {
            _ = try missing.receive(response(21, ["data": []]))
            checks.append(missing.rateLimitsObservedAt == nil)
            checks.append(!missing.requiredReceived && !missing.complete)
            do { _ = try missing.required("account/read"); checks.append(false) } catch { checks.append(true) }
            checks.append(try !missing.receive(response(99, [:])))
            checks.append(try !missing.receive(["method": "metadata/notice", "params": [:]]))
        } catch { checks.append(false) }
        var denied = CodexMetadataReplies(firstID: 30)
        do {
            _ = try denied.receive(["id": 30, "error": ["code": -1]])
            _ = try denied.receive(response(31, ["data": []]))
            _ = try denied.receive(["id": 32, "error": ["code": -1]])
            checks.append(denied.complete && denied.optionalRateLimits == nil)
            do { _ = try denied.required("account/read"); checks.append(false) } catch { checks.append(true) }
            do { _ = try denied.required("thread/start"); checks.append(false) } catch { checks.append(true) }
        } catch { checks.append(false) }
        var malformed = CodexMetadataReplies(firstID: 1)
        do { checks.append(try !malformed.receive(["id": true, "result": [:]])) } catch { checks.append(false) }
        do { _ = try malformed.receive(["id": 1]); checks.append(false) } catch { checks.append(true) }
        var loggedOut = CodexMetadataReplies(firstID: 40)
        do {
            _ = try loggedOut.receive(response(40, ["account": NSNull()]))
            _ = try loggedOut.receive(response(41, ["data": []]))
            do { _ = try loggedOut.verifiedAccount(); checks.append(false) } catch { checks.append(true) }
            var modelError = CodexMetadataReplies(firstID: 50)
            _ = try modelError.receive(response(50, ["account": ["type": "chatgpt"]]))
            _ = try modelError.receive(["id": 51, "error": ["code": -1]])
            do { _ = try modelError.required("model/list"); checks.append(false) } catch { checks.append(true) }
        } catch { checks.append(false) }
        return checks
    }
    /// A healthy explicitly selected Codex route does not depend on the other
    /// provider's SDK startup. Auto/workflows or an unavailable selection still
    /// require both inventories. Deferred data is unknown, never a health failure.
    static func deferAlternateInventory(preference: String, codexReady: Bool, workflow: Bool) -> Bool {
        preference == "codex" && codexReady && !workflow
    }

    /// The per-run inventory reuse: same workspace and fresh only.
    static func inventoryCacheChecks(_ rows: [NativeClaudeModel]) -> [Bool] {
        let cache = ClaudeInventoryCache()
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        cache.store(rows, workspace: "/w", at: t)
        return [
            cache.models(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(30))?.map(\.model) == rows.map(\.model),
            cache.models(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(61)) == nil,
            cache.models(workspace: "/other", maxAge: 60, now: t.addingTimeInterval(1)) == nil,
            cache.models(workspace: "/w", maxAge: 0, now: t) == nil,
            cache.models(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(-5)) == nil,
            // Fix F13: the verified primary pin's raw listed ids follow the same entry and freshness.
            cache.primaryListed(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(30)) == nil,
            { cache.store(rows, workspace: "/w", at: t, primaryListed: ["claude-fable-5-1"])
              return cache.primaryListed(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(30)) == ["claude-fable-5-1"] &&
                  cache.primaryListed(workspace: "/w", maxAge: 60, now: t.addingTimeInterval(61)) == nil &&
                  cache.primaryListed(workspace: "/other", maxAge: 60, now: t.addingTimeInterval(1)) == nil }(),
            codexListedIDs([["model": "gpt-6-astra", "hidden": true], ["model": "gpt-6.2-astra"], ["model": "gpt-6.2-astra"],
                            ["model": "bad id"], ["slug": "gpt-6-luna"]]) == ["gpt-6-astra", "gpt-6.2-astra"],
            { cache.clear(); return cache.models(workspace: "/w", maxAge: 60, now: t) == nil }(),
        ]
    }
    /// Fix F13 (decision 23): every model id the native model/list returned,
    /// in order, before `codexRows`' parse rules and every later filter.
    static func codexListedIDs(_ rows: [[String: Any]]) -> [String] {
        var seen = Set<String>()
        return rows.compactMap { $0["model"] as? String }.filter { isSafeModelIdentifier($0) && seen.insert($0).inserted }
    }
    /// Release 7a (step 6 item 3, T-H3): each listed model's advertised service tier ids (`serviceTiers[].id`), kept
    /// beside the capability rows (never in `CodexModelCapability`, whose four keys the gateway and core check).
    static func codexServiceTiers(_ rows: [[String: Any]]) -> [String: [String]] {
        var tiers: [String: [String]] = [:]
        for row in rows where row["hidden"] as? Bool != true {
            guard let model = row["model"] as? String, isSafeModelIdentifier(model), tiers[model] == nil else { continue }
            tiers[model] = (row["serviceTiers"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
                .filter { ["default", "priority", "ultrafast", "flex"].contains($0) }
        }
        return tiers
    }
    static func codexRows(_ rows: [[String: Any]]) -> [CodexModelCapability] {
        var seen = Set<String>()
        return rows.enumerated().compactMap { index, row in
            guard row["hidden"] as? Bool != true, let model = row["model"] as? String,
                  isSafeModelIdentifier(model), seen.insert(model).inserted,
                  let values = row["supportedReasoningEfforts"] as? [[String: Any]],
                  let defaultEffort = row["defaultReasoningEffort"] as? String else { return nil }
            let efforts = values.compactMap { $0["reasoningEffort"] as? String }.filter(isSupportedEffort)
            guard !efforts.isEmpty, Set(efforts).count == efforts.count, efforts.contains(defaultEffort) else { return nil }
            return CodexModelCapability(slug: model, defaultEffort: defaultEffort,
                supportedEfforts: efforts, priority: index)
        }
    }

    /// Release 3c: `ClaudeCLI.rows` with the alias guard (decision 14); the
    /// base lookup's rows carry no pinned binary.
    static func claudeRows(_ rows: [[String: Any]], binary: ClaudeCLI.Binary? = nil) -> [NativeClaudeModel] {
        ClaudeCLI.rows(rows, binary: binary, isSafe: isSafeModelIdentifier)
    }

    /// A native row that states no effort control at all: `supportsEffort`
    /// absent, null or the JSON boolean false, `supportedEffortLevels` absent,
    /// null or empty, and a String `resolvedModel` naming the model. Any other
    /// shape (false beside listed levels, a non-boolean flag, no resolved ID)
    /// is malformed and skipped: fail closed, never guessed into "none".
    static func hasNoEffortControl(_ row: [String: Any]) -> Bool { ClaudeCLI.hasNoEffortControl(row) }

    /// The one admission rule for running a native row at an effort: the row
    /// must list it, and "none" only ever runs a model whose whole row is
    /// ["none"] (no effort control). A model with real efforts never runs
    /// without `--effort`: that would silently take the CLI's default level.
    static func nativeClaudeRowAdmits(_ row: NativeClaudeModel, model: String?, effort: String) -> Bool {
        row.model == model && row.efforts.contains(effort) && (effort != "none" || row.efforts == ["none"])
    }

    /// What the legacy router (`runTaskWithOwnerPolicy`, the private legacy
    /// engine behind it) may see: Claude's efforts without "none". Effortless
    /// models are routed only through the RCC catalog (owner decision 2026-10-15); the
    /// legacy engine is not taught them, so a row that offers only "none" is
    /// dropped before it could reach that engine.
    static func legacyRoutableClaude(_ catalog: [ClaudeModelCapability]) -> [ClaudeModelCapability] {
        catalog.compactMap { row in
            let efforts = row.supportedEfforts.filter { $0 != "none" }
            return efforts.isEmpty ? nil : ClaudeModelCapability(model: row.model, supportedEfforts: efforts)
        }
    }

    /// The Claude catalog one RCC authorization sends. An effortless row is
    /// included only when the selected tuple IS that model at "none": a
    /// gateway older than effortless Claude models rejects "none" in
    /// `available_claude_models`, so sending it on every authorization (Codex
    /// included) would break every route under client/server version skew.
    static func authorizationClaudeModels(_ catalog: [ClaudeModelCapability], provider: String,
                                          model: String, effort: String) -> [ClaudeModelCapability] {
        let selectsEffortless = provider == "claude" && effort == "none"
        return catalog.compactMap { row in
            guard row.supportedEfforts.contains("none") else { return row }
            if selectsEffortless && row.model == model { return row }
            let efforts = row.supportedEfforts.filter { $0 != "none" }
            return efforts.isEmpty ? nil : ClaudeModelCapability(model: row.model, supportedEfforts: efforts)
        }
    }

    enum ClaudeAuthProbe: Equatable {
        case loggedIn(String?)
        case loggedOut
        case missing
        case failed(String)
        /// Lead decision S6-L22: a pins file exists and the primary does not
        /// verify: the pin failure and its repair (`ClaudeCLIHost.pinsProblem`).
        case pinsUnverified(String)
    }

    /// Read-only login state of the local Claude Code CLI. Never issues a
    /// login; used to explain an empty catalog and to decide self-repair.
    /// Lead decision S6-L49 (fix round 3): the pins are resolved once, and
    /// that one resolution decides the executable and the problem shown. (Two
    /// resolutions could disagree after an aborted first one: the probe then
    /// said "executable missing" while nothing was missing.)
    static func claudeAuthProbe(workspace: String) -> ClaudeAuthProbe {
        claudeAuthProbe(workspace: workspace, resolution: { ClaudeCLIHost.resolution() })
    }
    static func claudeAuthProbe(workspace: String, resolution read: () -> ClaudeCLI.Resolution) -> ClaudeAuthProbe {
        let resolution = read()
        guard let executable = ClaudeCLIHost.executable(for: resolution) else {
            // The problem is that same resolution's own (never a second look at the pins).
            return ClaudeCLI.unavailableDetail(resolution).map { .pinsUnverified($0) } ?? .missing
        }
        guard let auth = try? commandOutput(executable, ["auth", "status", "--json"], timeout: 8, currentDirectory: workspace,
                                            environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, backendAccountEnvironment("claude"))) else {
            return .failed("auth status probe did not run")
        }
        guard let status = (try? JSONSerialization.jsonObject(with: auth.1)) as? [String: Any] else {
            let text = String(decoding: (auth.1 + auth.2).prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(text.isEmpty ? "auth status exit \(auth.0)" : text)
        }
        return parsedClaudeAuth(status)
    }

    static func parsedClaudeAuth(_ status: [String: Any]) -> ClaudeAuthProbe {
        guard let loggedIn = status["loggedIn"] as? Bool else {
            return .failed("auth status did not include a valid loggedIn field")
        }
        return loggedIn ? .loggedIn(status["email"] as? String) : .loggedOut
    }

    /// A recent inventory from this process (same workspace), else a live probe.
    /// Stage 5: `account` (a non-active dispatch account) probes and caches
    /// that account's own inventory; nil is the active account, as before.
    static func claudeModels(workspace: String, maxAge: TimeInterval, account: BackendAccount? = nil) throws -> [NativeClaudeModel] {
        if let cached = ClaudeInventoryCache.shared.models(workspace: workspace, account: account?.id, maxAge: maxAge) { return cached }
        return try claudeModels(workspace: workspace, account: account)
    }

    /// Always a live probe; a successful one refreshes the process cache
    /// (with the verified primary pin's raw listed ids, fix F13).
    static func claudeModels(workspace: String, account: BackendAccount? = nil) throws -> [NativeClaudeModel] {
        let probed = try probeClaudeModels(workspace: workspace, account: account)
        ClaudeInventoryCache.shared.store(probed.rows, workspace: workspace, account: account?.id, primaryListed: probed.primaryListed)
        return probed.rows
    }
    /// Stage 5: the cache key of a dispatch account (nil for the active one).
    static func inventoryAccount(_ account: BackendAccount?) -> BackendAccount? {
        guard let account, account.id != BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id else { return nil }
        return account
    }

    /// Release 3c (B3): the base lookup's one binary, or the pinned primary
    /// plus a secondary probed in parallel and united (`ClaudeCLI.served`:
    /// B3 plus the minimum CLI version per model, fix F11). The login is
    /// checked once, on the primary. A failed probe of a secondary drops only
    /// its rows; a failed primary probe fails the inventory exactly as the base
    /// build's single probe did. Every dropped or moved row is a diagnostic
    /// (stderr and cli/claude/status.json, which os1 doctor prints).
    /// Fix F13 (decision 23): `primaryListed` is the verified primary pin's
    /// raw listed ids, nil on the base lookup (no verified primary pin: Claude
    /// R9 stays dormant, so a newer owner CLI never fires it).
    /// Stage 6b (S6-5 Path 1): every inventory probe passes the lineup
    /// (`ClaudeCLI.lineupArguments`), so the legacy models are listed as
    /// lineup rows after every built-in row; R9 still reads the built-in rows
    /// only (`ClaudeCLI.listedIDs`). Each binary's lineup report (listed,
    /// missing, any `disabled`/`unavailable` key verbatim) goes to
    /// cli/claude/status.json, and a missing or flagged id to the inventory
    /// diagnostics.
    /// Lead decision S6-L14: the binaries come from the one resolution
    /// (`ClaudeCLI.inventoryPlan`): the pinned primary and secondaries, the
    /// base lookup only without a pins file, and nothing while a pins file
    /// exists whose primary does not verify (the inventory then fails with the
    /// reason; the base lookup is never run). What ran is recorded beside the
    /// measured pins (`ClaudeCLIHost.recordInventory`).
    private static func probeClaudeModels(workspace: String, account: BackendAccount? = nil) throws -> (rows: [NativeClaudeModel], primaryListed: [String]?) {
        // Lead decision S6-L25: status.json records this inventory under the
        // dispatch account's own id; the active account's is resolved here,
        // when the probe starts (never recorded as "active").
        // Lead decision S6-L53 (fix round 3): read after the pin resolution
        // returns (it can measure or wait for minutes), so an account switch
        // during that wait cannot file this inventory under the previous account.
        let resolution = ClaudeCLIHost.resolution()
        let statusAccount = account?.id ?? BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id
        let primary: ClaudeCLI.Binary, secondaryBinaries: [ClaudeCLI.Binary]
        switch ClaudeCLI.inventoryPlan(resolution) {
        case .unavailable(let reasons):
            ClaudeCLIHost.recordInventory(ran: [], diagnostics: reasons.map { "claude-cli: " + $0 }, account: statusAccount)
            throw OS1Error.message(ClaudeCLIHost.unavailableReason(resolution))
        case .pending(let reasons):
            // Lead decision S6-L23: no result yet; nothing ran, nothing failed, no record is written.
            ClaudeCLIHost.noteInventoryPending(reasons, account: statusAccount)
            throw OS1Error.message(ClaudeCLIHost.unavailableReason(resolution))
        case .baseLookup:
            // Fix F11 (no pins): the found binary serves only the models its
            // version may run (its version cached as in F7; unknown: all).
            let probed = try probeClaudeModels(workspace: workspace, executable: try ClaudeCLIHost.baseLookupExecutable(), binary: nil,
                                               checkAuth: true, account: account)
            let version = ClaudeCLIHost.lookupBinary()?.version
            let served = ClaudeCLI.served(lookup: probed.rows, version: version)
            ClaudeCLIHost.recordInventory(ran: [], diagnostics: served.diagnostics + probed.lineup.diagnostics(version: version ?? "lookup"),
                                          account: statusAccount)
            ClaudeCLIHost.recordLineup([(version ?? "lookup", probed.lineup)], account: statusAccount)
            return (served.rows, nil)
        case .pinned(let verified, let secondaries):
            primary = verified; secondaryBinaries = secondaries
        }
        let secondaryRows = secondaryBinaries.map { _ in MetadataCommandResult() }
        let group = DispatchGroup()
        for (index, binary) in secondaryBinaries.enumerated() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                let probed = Result { try probeClaudeModels(workspace: workspace, executable: binary.path,
                                                            binary: binary, checkAuth: false, account: account) }
                secondaryRows[index].storeRows(probed.map(\.rows))
                secondaryRows[index].storeLineup(try? probed.get().lineup)
            }
        }
        let primaryRows = Result { try probeClaudeModels(workspace: workspace, executable: primary.path, binary: primary, checkAuth: true,
                                                         account: account) }
        group.wait()
        var secondaries: [[NativeClaudeModel]?] = [], notes: [String] = []
        var lineups: [(String, ClaudeCLI.LineupReport)] = []
        for (index, binary) in secondaryBinaries.enumerated() {
            do { secondaries.append(try secondaryRows[index].rows()) } catch {
                notes.append("claude cli: \(binary.version) inventory failed; its rows are dropped")
                secondaries.append(nil)
            }
            if let report = secondaryRows[index].lineup() { lineups.append((binary.version, report)) }
        }
        let ran = ClaudeCLI.inventoryRan(primary: primary,
                                         secondaries: zip(secondaryBinaries, secondaries).map { binary, rows in (binary, failed: rows == nil) },
                                         primaryFailed: (try? primaryRows.get()) == nil)
        let probedPrimary: (rows: [NativeClaudeModel], listed: [String]?, lineup: ClaudeCLI.LineupReport)
        do { probedPrimary = try primaryRows.get() } catch {
            ClaudeCLIHost.recordInventory(ran: ran, diagnostics: notes, account: statusAccount)
            throw error
        }
        lineups.insert((primary.version, probedPrimary.lineup), at: 0)
        let served = ClaudeCLI.served(primary: probedPrimary.rows, secondaries: secondaries)
        ClaudeCLIHost.recordInventory(ran: ran, diagnostics: notes + served.diagnostics + lineups.flatMap { $0.1.diagnostics(version: $0.0) },
                                      account: statusAccount)
        ClaudeCLIHost.recordLineup(lineups, account: statusAccount)
        return (served.rows, probedPrimary.listed)
    }

    private static func probeClaudeModels(workspace: String, executable: String, binary: ClaudeCLI.Binary?,
                                          checkAuth: Bool, account: BackendAccount? = nil) throws
        -> (rows: [NativeClaudeModel], listed: [String]?, lineup: ClaudeCLI.LineupReport) {
        let id = UUID().uuidString
        let input = try JSONSerialization.data(withJSONObject: ["type": "control_request", "request_id": id,
            "request": ["subtype": "initialize"]]) + Data([10])
        let accountEnvironment = account.map(BackendAccounts.environment(for:)) ?? backendAccountEnvironment("claude")
        // Native settings/availableModels remain active. No user message, no
        // tool grant, no MCP connection, no transcript and no inference call.
        // Independent unpaid probes share one pinned account environment and
        // workspace. BOTH results are required before any model is returned.
        let authResult = MetadataCommandResult(), modelResult = MetadataCommandResult()
        let finished = DispatchGroup()
        if checkAuth {
            finished.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { finished.leave() }
                authResult.store(Result { try commandOutput(executable, ["auth", "status", "--json"], timeout: 8,
                    currentDirectory: workspace, environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, accountEnvironment)) })
            }
        }
        finished.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { finished.leave() }
            // Stage 6b (S6-5 Path 1): plus the legacy lineup, byte for byte.
            modelResult.store(Result { try commandOutput(executable, ["--print", "--input-format", "stream-json",
                "--output-format", "stream-json", "--verbose", "--strict-mcp-config", "--mcp-config",
                "{\"mcpServers\":{}}", "--tools", "", "--no-session-persistence"] + ClaudeCLI.lineupArguments, input: input,
                timeout: 12, currentDirectory: workspace, isProvider: true,
                environmentOverrides: ClaudeCLIHost.launchEnvironment(executable, accountEnvironment)) })
        }
        finished.wait()
        // Stage 5: a dispatch account must still be one, with the same home.
        guard account.map({ BackendAccounts.dispatchAccount(id: $0.id, provider: "claude", in: BackendAccounts.load())?.homePath == $0.homePath })
            ?? (BackendAccounts.environment(provider: "claude", in: BackendAccounts.load()) == accountEnvironment) else {
            throw OS1Error.message("Claude account selection changed during inventory")
        }
        if checkAuth {
            let auth = try authResult.value()
            guard auth.0 == 0, let status = try JSONSerialization.jsonObject(with: auth.1) as? [String: Any],
                  status["loggedIn"] as? Bool == true else { throw OS1Error.message("Claude account is unavailable") }
        }
        let output = try modelResult.value()
        guard output.0 == 0, output.1.count <= 2_000_000 else { throw OS1Error.message("Claude model metadata unavailable") }
        for line in output.1.split(separator: 10) {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  message["type"] as? String == "control_response",
                  let response = message["response"] as? [String: Any],
                  response["request_id"] as? String == id, response["subtype"] as? String == "success",
                  let body = response["response"] as? [String: Any], let rows = body["models"] as? [[String: Any]],
                  rows.count <= 128 else { continue }
            return (claudeRows(rows, binary: binary), ClaudeCLI.listedIDs(rows), ClaudeCLI.lineupReport(rows: rows, body: body))
        }
        throw OS1Error.message("Claude did not return a model inventory")
    }

    static func claudeCatalog(workspace: String, config: RuntimeConfig) throws -> [ClaudeModelCapability] {
        try claudeCatalogs(workspace: workspace, config: config).routable
    }

    /// `configured`: the native inventory mapped to configured profiles, before
    /// model-scoped limits. `routable` removes families with an active receipt.
    /// Only when `configured` is non-empty and `routable` empty is an empty
    /// catalog caused by model limits rather than a failed inventory probe.
    static func claudeCatalogs(workspace: String, config: RuntimeConfig) throws
        -> (configured: [ClaudeModelCapability], routable: [ClaudeModelCapability]) {
        // Stage 5 fix round 1 (F5): while several accounts dispatch, the active
        // account's catalog reads its own receipts (the account-keyed API),
        // never another account's.
        let book = BackendAccounts.load()
        if BackendAccounts.claudeReceiptActiveID(in: book) != nil,
           let active = BackendAccounts.dispatchAccount(id: BackendAccounts.active(provider: "claude", in: book).id,
                                                        provider: "claude", in: book) {
            return try claudeCatalogs(workspace: workspace, config: config, account: active)
        }
        guard ClaudeQuotaBackoff.active() == nil else { return ([], []) }
        let configured = configuredClaude(try claudeModels(workspace: workspace), config: config)
        // Fix F2: per-model receipts plus the active account's backed-off quota groups.
        return (configured, excludingModelLimited(configured, limited: Set(ClaudeQuotaBackoff.limitedFamilies())))
    }
    /// Stage 5: one dispatch account's catalogs, with its own receipts.
    static func claudeCatalogs(workspace: String, config: RuntimeConfig, account: BackendAccount) throws
        -> (configured: [ClaudeModelCapability], routable: [ClaudeModelCapability]) {
        let activeID = BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id
        guard ClaudeQuotaBackoff.active(account: account.id, activeID: activeID) == nil else { return ([], []) }
        let configured = configuredClaude(try claudeModels(workspace: workspace, account: inventoryAccount(account)), config: config)
        return (configured, excludingModelLimited(configured,
            limited: Set(ClaudeQuotaBackoff.limitedFamilies(dispatchAccount: account.id, activeID: activeID))))
    }
    /// The native inventory mapped to configured Claude profiles.
    private static func configuredClaude(_ native: [NativeClaudeModel], config: RuntimeConfig) -> [ClaudeModelCapability] {
        let profiles = config.executionProfiles ?? [:]
        let configured: [ClaudeModelCapability] = Set(profiles.values.filter { $0.provider == "claude" }.map(\.model)).sorted().compactMap { model in
            guard let row = native.first(where: { $0.model == model }) else { return nil }
            let mapped = Set(profiles.values.filter { $0.provider == "claude" && $0.model == model }.map(\.effort))
            let efforts = row.efforts.filter { mapped.contains($0) }
            return efforts.isEmpty ? nil : ClaudeModelCapability(model: model, supportedEfforts: efforts)
        }
        return configured
    }

    /// Configured capabilities in the native inventory's own order (the order
    /// Claude itself lists its models), not the alphabetical configured order.
    /// Uses this run's fresh inventory probe; without one the order is kept.
    // Extracted coverage accounting; native execution and order are unchanged.
    static func unprofiledResolvedModels(_ native: [NativeClaudeModel], profiled: Set<String>) -> [String] {
        // Coverage never follows the alias's profile. The parser carries the
        // exact resolved identity even when the configured catalog only has aliases.
        return Array(Set(native.map { $0.resolvedModel ?? $0.model }).subtracting(profiled)).sorted()
    }
    static func inventoryOrdered(_ capabilities: [ClaudeModelCapability], workspace: String) -> [ClaudeModelCapability] {
        guard let native = ClaudeInventoryCache.shared.models(workspace: workspace, maxAge: 600) else { return capabilities }
        return inventoryOrdered(capabilities, native: native.map(\.model))
    }
    /// The native row each Claude model name came from, as that row's ordinal
    /// in the native inventory. One row is listed under several names (value,
    /// resolved ID, family alias), all carrying the same invocation; every one
    /// of them gets the same rank, so the RCC catalog treats them as one model.
    static func nativeRowRanks(_ native: [NativeClaudeModel]) -> [String: Int] {
        var rows: [String] = []
        var ranks: [String: Int] = [:]
        // Release 3c: one native row is one (binary, value): `haiku` from the
        // secondary binary (Haiku 5.5) is not an alias of the primary's
        // `haiku` row (Haiku 4.5). Without pins every binary is nil (as before).
        for entry in native {
            let row = (entry.binary.map { $0.version + "|" } ?? "") + entry.invocation
            if !rows.contains(row) { rows.append(row) }
            if ranks[entry.model] == nil { ranks[entry.model] = rows.firstIndex(of: row) }
        }
        return ranks
    }
    static func inventoryOrdered(_ capabilities: [ClaudeModelCapability], native: [String]) -> [ClaudeModelCapability] {
        let rank = Dictionary(native.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return capabilities.enumerated().sorted { a, b in
            let x = rank[a.element.model] ?? Int.max, y = rank[b.element.model] ?? Int.max
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    /// A model-scoped limit removes only that family; the rest stays routable.
    static func excludingModelLimited(_ catalog: [ClaudeModelCapability], limited: Set<String>) -> [ClaudeModelCapability] {
        catalog.filter { !limited.contains(BackendRecovery.claudeModelFamily($0.model)) }
    }

    /// The Codex inventory probe's own bound: the app-server's start, its
    /// initialize, and the account/model/quota batch. A warm probe returns in
    /// about 0.6 s (2026-11-07). The RCC task path passes its stage's bound
    /// instead (owner order 2026-11-07: right after the App's launch loaded
    /// the local reader's model on a 16 GB Mac, 8.4 GB of swap in use, the
    /// same probe passed 12 s and the first Codex task held
    /// native_pre_dispatch_failed; its retry an hour later read it in 1.1 s).
    static let codexInventoryTimeout: TimeInterval = 12

    static func codexCatalog(workspace: String, config: RuntimeConfig,
                             timeout: TimeInterval = codexInventoryTimeout) throws -> ActiveCodexCatalog {
        let accountBook = BackendAccounts.load()
        let accountID = BackendAccounts.active(provider: "codex", in: accountBook).id
        let accountEnvironment = BackendAccounts.environment(provider: "codex", in: accountBook)
        let probe = try CodexAppServerClient(executable: findExecutable("codex"), workspace: workspace)
        defer { probe.close() }
        let deadline = Date().addingTimeInterval(timeout.isFinite && timeout > 0 ? timeout : codexInventoryTimeout)
        try probe.initialize(deadline: deadline)
        let metadata = try probe.catalogMetadata(deadline: deadline)
        guard BackendAccounts.active(provider: "codex", in: BackendAccounts.load()).id == accountID,
              BackendAccounts.environment(provider: "codex", in: BackendAccounts.load()) == accountEnvironment else {
            throw OS1Error.message("Codex account selection changed during inventory")
        }
        var catalog = executableCodexCatalog(ActiveCodexCatalog(models: metadata.models,
            source: "native account model/list"), config: config)
        // Exclusion reasons travel with the catalog so a later preflight can
        // say why no Codex model is available instead of a bare refusal.
        var notes: [String] = []
        var quotaResetsAt: Date?
        var quotaWindow: CodexQuotaWindow?
        var quotaSnapshot: BackendHealth.QuotaSnapshot?
        var quotaExcluded: [CodexModelCapability] = []
        if let limits = metadata.rateLimits {
            if let observedAt = metadata.quotaObservedAt {
                quotaSnapshot = BackendHealth.QuotaSnapshot.codexRateLimits(limits, accountID: accountID,
                    models: Set(metadata.models.map(\.slug)), observedAt: observedAt, account: metadata.account)
            }
            // The longest unreset window: what the burn policy and the health
            // card show as "N% used, resets at".
            quotaWindow = CodexQuota.generalWindow(limits)
            let excluded = CodexQuota.excludedModels(limits, models: catalog.models.map(\.slug))
            if !excluded.isEmpty {
                quotaResetsAt = CodexQuota.exhaustedGeneralResetDate(limits)
                let reset = CodexQuota.exhaustedGeneralResetDescription(limits).map { ", 리셋 \($0)" } ?? ""
                let remaining = catalog.models.map(\.slug).filter { !excluded.contains($0) }
                // BackendHealth.codexBackend classifies this note in either language.
                notes.append(os1Tr("Codex 사용량 한도 도달로 \(excluded.count)개 모델 제외\(reset)",
                                   "Codex usage limit reached: excluded \(excluded.count) model(s)\(CodexQuota.exhaustedGeneralResetDescription(limits).map { ", resets \($0)" } ?? "")"))
                RuntimeActivity.emit(.routing, publicText: os1Tr("Codex 사용량 한도 도달로 \(excluded.count)개 모델을 제외했습니다\(reset). 남은 Codex 모델: \(remaining.isEmpty ? "없음" : remaining.joined(separator: ", "))",
                                                                 "Codex usage limit reached; excluded \(excluded.count) model(s)\(CodexQuota.exhaustedGeneralResetDescription(limits).map { ", resets \($0)" } ?? ""). Remaining Codex models: \(remaining.isEmpty ? "none" : remaining.joined(separator: ", "))"))
            }
            quotaExcluded = catalog.models.filter { excluded.contains($0.slug) }
            catalog = ActiveCodexCatalog(models: catalog.models.filter { !excluded.contains($0.slug) }, source: catalog.source)
        }
        // The account's base instructions are sent with every Codex thread; a
        // model that cannot hold them rejects the turn before reading it.
        if let bytes = CodexContextBudget.configuredBaseInstructionBytes() {
            let windows = CodexContextBudget.cachedContextWindows()
            let oversized = CodexContextBudget.excluded(models: catalog.models.map { ($0.slug, windows[$0.slug]) }, baseInstructionBytes: bytes)
            if !oversized.isEmpty {
                notes.append(os1Tr("계정 기본 지시문(\(bytes / 1024)KB)을 담지 못하는 모델 제외: \(oversized.sorted().joined(separator: ", "))",
                                   "Excluded models that cannot hold the account's base instructions (\(bytes / 1024)KB): \(oversized.sorted().joined(separator: ", "))"))
                RuntimeActivity.emit(.routing, publicText: os1Tr("Codex 모델 \(oversized.sorted().joined(separator: ", "))은(는) 계정 기본 지시문(\(bytes / 1024)KB, 약 \(CodexContextBudget.requiredTokens(baseInstructionBytes: bytes) / 1000)K 토큰 필요)을 담기에 컨텍스트 창이 작아 제외했습니다.",
                                                                 "Excluded Codex model(s) \(oversized.sorted().joined(separator: ", ")): the context window is too small for the account's base instructions (\(bytes / 1024)KB, about \(CodexContextBudget.requiredTokens(baseInstructionBytes: bytes) / 1000)K tokens needed)."))
                catalog = ActiveCodexCatalog(models: catalog.models.filter { !oversized.contains($0.slug) }, source: catalog.source)
            }
            // A model that cannot hold the base instructions never runs, with
            // or without quota: it is not kept for the reference rule either.
            let oversizedExcluded = CodexContextBudget.excluded(models: quotaExcluded.map { ($0.slug, windows[$0.slug]) }, baseInstructionBytes: bytes)
            quotaExcluded.removeAll { oversizedExcluded.contains($0.slug) }
        }
        let source = notes.isEmpty ? catalog.source : catalog.source + " · " + notes.joined(separator: "; ")
        var active = ActiveCodexCatalog(models: catalog.models, source: source, quotaResetsAt: quotaResetsAt,
                                  quotaWindow: quotaWindow, quotaSnapshot: quotaSnapshot, providerAccountKey: ProviderPlan.codexAccountKey(rateLimits: metadata.rateLimits, account: metadata.account),
                                  providerUserKey: ProviderPlan.codexIdentityKeys(rateLimits: metadata.rateLimits, account: metadata.account).user, quotaExcludedModels: quotaExcluded,
                                  nativeModelIDs: metadata.models.map(\.slug), listedModelIDs: metadata.listed)
        // Release 7a (T-H3): the advertised service tiers ride beside the capability rows.
        active.serviceTiers = metadata.serviceTiers
        return active
    }
}
