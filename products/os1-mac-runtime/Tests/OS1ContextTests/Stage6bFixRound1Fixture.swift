import Foundation
import OS1Context

/// Release 6b fix round 1, lead decision S6-L17 (LEAD-DECISIONS-6, 2026-11-22):
/// with a pins file present, an unverified primary means Claude is not run
/// (3c's B8 as amended by S6-L14). The conditions, each checked here:
///   1. Auto treats Claude as unavailable, so work goes to Codex.
///   2. A request that names a Claude model gets an explained refusal that
///      names the pin failure (`claude_pins_unverified`), not a generic error
///      or an unexplained empty hold.
///   3. status.json and `os1 doctor` name the repair that exists
///      (`ClaudeCLI.pinRepair`: OS-1 re-measures after its backoff; an
///      operator re-pins with scripts/pin-claude-cli.mjs; reinstalling OS-1
///      does not touch the pins; there is no in-app command).
///   4. The secondary pin never takes over the primary's models: nothing runs
///      without a verified primary, a row a cached inventory listed is never
///      dispatched once the primary stopped verifying, and a model both pins
///      list is the primary's.
/// The S6-L16 table gates and the S6-L19 (b) entry points are checked by the
/// routing-law Node tests and the runtime wiring test.
func runStage6bFixRound1Fixtures() throws {
    var checks = 0, failed = 0, group = ""
    // Release 6b fix round 2 (S6-L40, FX1-R1): with OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every
    // failing check, per group, instead of stopping at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound1Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L17 conditions 1-2: catalog", runPinsUnverifiedCatalogFixtures),
        ("S6-L17 condition 3: repair", runPinRepairFixtures),
        ("S6-L17 condition 4: secondary", runSecondaryNeverTakesOverFixtures),
        ("fix round 1 host sources", runFixRound1HostSourceFixtures),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound1Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 1 (S6-L17): \(checks) checks OK")
}

private typealias B = RCCNativeCatalogBuilder
private typealias C = RCCRuntimeContract
private let p290 = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
private let s325 = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                    sha256: String(repeating: "b", count: 64), primary: false)
private let lookupPath = "/Users/someone/.local/bin/claude"
private let pinReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"

// MARK: 1-2 — the catalog while the pins do not verify

/// The builder's input as the host builds it while the pins do not verify:
/// the Claude inventory failed (no Claude row), the reason recorded.
private func pinsInput(_ request: String, preference: String = "auto", plan: C.CapacityPlan? = nil, showCodex: Bool = true,
                       unverified: Bool = true, v2: Bool = false) -> B.Input {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let profiles: [B.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "b_luna_medium", provider: "codex", model: "gpt-5.6-luna", effort: "medium"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus_max", provider: "claude", model: "claude-opus-5-5", effort: "max"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_sonnet_medium", provider: "claude", model: "claude-sonnet-5-5", effort: "medium"),
    ]
    var value = B.Input(taskID: "task-fix1", requestSHA256: C.digest(Data(request.utf8)), request: request,
        providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: plan,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: showCodex, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0),
                         .init(slug: "gpt-5.6-luna", supportedEfforts: ["low", "medium", "high"], priority: 1)]
    value.claudeModels = []
    // Lead decision S6-L33: the host leaves Claude's sign-in unobserved (nil) while the pins do not verify.
    value.auth = unverified ? ["codex": .subscription] : ["codex": .subscription, "claude": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
    if unverified { value.claudePinsUnverified = pinReason }
    if v2 { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
    return value
}

private func runPinsUnverifiedCatalogFixtures(check: (Bool, String) throws -> Void) throws {
    func refused(_ input: B.Input) -> Bool {
        do { _ = try B.build(input); return false } catch B.Failure.claudePinsUnverified { return true } catch { return false }
    }
    func providers(_ output: B.Output) -> Set<String> { Set(output.candidates.compactMap { $0["surface"] as? String }) }

    // 1. Auto: no Claude row, every candidate Codex; never refused.
    for (request, v2) in [("Fix the login bug in Sources/App.swift", false), ("이 문단을 더 짧게 다듬어 줘", true)] {
        let output = try B.build(pinsInput(request, v2: v2))
        try check(!output.candidates.isEmpty && providers(output) == ["codex"] &&
                  output.exclusions.contains { $0.provider == "claude" && $0.reason == "claude_pins_unverified" } &&
                  !output.exclusions.contains { $0.provider == "claude" && ["signed_out", "model_unavailable"].contains($0.reason) },
                  "S6-L17 (1): Auto with unverified pins routes to Codex only (\(request)): \(providers(output))")
    }
    // A request naming a Codex model is unaffected.
    let codexNamed = try B.build(pinsInput("gpt-6-sol로 돌려. 리즈닝 low. 안녕이라고만 답해줘.", v2: true))
    try check(!codexNamed.candidates.isEmpty && providers(codexNamed) == ["codex"], "S6-L17 (1): a named Codex model still runs")

    // 2. A request only Claude could serve is the explained refusal.
    let named = pinsInput("claude-opus-5-5로 이 문단 다듬어 줘", v2: true)
    try check(refused(named), "S6-L17 (2): an exact Claude model id with unverified pins is refused, never held unexplained")
    try check(B.intent(pinsInput("claude opus로 이 버그 고쳐줘")).modelFamily == "opus" && refused(pinsInput("claude opus로 이 버그 고쳐줘")),
              "S6-L17 (2): a Claude family word (v1 reading) is refused the same way")
    try check(refused(pinsInput("Fix the login bug in Sources/App.swift", preference: "claude")),
              "S6-L17 (2): the Claude tile with unverified pins is refused (only Claude could serve it)")
    try check(refused(pinsInput("Fix the login bug in Sources/App.swift", showCodex: false)),
              "S6-L17 (2): with Codex hidden, Auto is Claude-only: refused with the pin failure")
    try check(refused(pinsInput("Fix the login bug in Sources/App.swift", plan: .init(codex: 0, claude: 100))),
              "S6-L17 (2): with Codex at 0 % capacity, Auto is Claude-only: refused with the pin failure")
    // Without the pin failure the same request is the builder's ordinary explained hold, never this refusal.
    let unrefused = try B.build(pinsInput("claude-opus-5-5로 이 문단 다듬어 줘", unverified: false, v2: true))
    try check(unrefused.candidates.isEmpty && !unrefused.exclusions.isEmpty,
              "S6-L17 (2): the same request without a pin failure stays the explained empty hold it was")
    // A build whose probes were deferred (a zero-model first reading) is not refused: Core answers locally or binds
    // the full catalog, which refuses then.
    var deferred = pinsInput("claude-opus-5-5로 이 문단 다듬어 줘", v2: true)
    deferred.providerProbesDeferred = true
    try check(!refused(deferred), "S6-L17 (2): a deferred-probe build is never refused (the full catalog decides)")
    // An explicit route test is never refused whole: each route holds on its own. Lead decision S6-L36: Codex
    // hidden, or at 0 %, so that only the explicitRouteSurfaces guard prevents the refusal; build returns normally.
    for (label, variant) in [("Codex hidden", pinsInput("Claude로 1+1 답해줘", showCodex: false)),
                             ("Codex at 0 %", pinsInput("Claude로 1+1 답해줘", plan: .init(codex: 0, claude: 100)))] {
        var explicit = variant
        explicit.explicitRouteSurfaces = ["claude"]
        let output = try B.build(explicit)
        try check(output.candidates.isEmpty &&
                  output.exclusions.contains { $0.provider == "claude" && $0.reason == "claude_pins_unverified" } &&
                  output.exclusions.contains { $0.provider == "codex" && ["codex_hidden", "capacity_zero"].contains($0.reason) },
                  "S6-L17 (2) / S6-L36: an explicit route test is not refused whole (\(label)): each route holds on its own")
    }

    // The sentence names the pin failure in the request's language; never a generic error.
    // The request's own language (a response language pinned in the owner's settings is not read here).
    let korean = B.claudePinsUnverifiedMessage(named, outputLanguage: "auto")
    let english = B.claudePinsUnverifiedMessage(pinsInput("Use claude-opus-5-5 to tighten this paragraph", v2: true), outputLanguage: "auto")
    try check(korean.contains("Claude CLI 고정본(pin)이 검증되지 않아") && korean.contains("아무 모델도 실행하지 않았어") &&
              korean.contains("os1 doctor") && korean.contains(pinReason),
              "S6-L17 (2): the Korean refusal names the pin failure, that nothing ran and where the repair is: \(korean)")
    try check(english.contains("The pinned Claude CLI did not verify") && english.contains("No model was run") &&
              english.contains("os1 doctor names the repair") && english.contains(pinReason),
              "S6-L17 (2): the English refusal names the pin failure: \(english)")

    // The contract carries it as a held catalog_failed refusal, shown in its own words.
    func snapshot(_ state: C.State, _ error: String?, _ refusal: C.Refusal?) -> Data {
        var object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64),
            "state": state.rawValue, "revision": 3, "children": [Any](), "result": NSNull(), "error": error ?? NSNull()]
        if let refusal { object["refusal"] = ["kind": refusal.kind, "message": refusal.message] }
        return try! JSONSerialization.data(withJSONObject: object)
    }
    try check(C.catalogRefusalKinds.contains("claude_pins_unverified"), "S6-L17 (2): the refusal kind is in the contract")
    let held = try C.decodeSnapshot(snapshot(.held, "catalog_failed", .init(kind: "claude_pins_unverified", message: english)))
    try check(C.ownerRefusalText(held) == english && held.state == .held &&
              (C.refusalReceiptNote(held).contains("task held") || C.refusalReceiptNote(held).contains("작업 보류됨")),
              "S6-L17 (2): the owner reads the pin sentence on a held task; the receipt says nothing ran")
    try check((try? C.decodeSnapshot(snapshot(.failed, "intent_unresolved", .init(kind: "claude_pins_unverified", message: english)))) == nil,
              "S6-L17 (2): the pin refusal is never a terminal intent refusal")
}

// MARK: 3 — status.json and doctor name the repair that exists

private func runPinRepairFixtures(check: (Bool, String) throws -> Void) throws {
    let broken = ClaudeCLI.resolve(pinsData: pinsData([p290, s325]), pinsDirectory: "/pins", measure: ClaudePinVerifier.refusing)
    let pinned = ClaudeCLI.Resolution(primary: p290, secondaries: [s325], diagnostics: [], pinsConfigured: true)
    let noPins = ClaudeCLI.resolve(pinsData: nil, pinsDirectory: "/pins", measure: ClaudePinVerifier.refusing)
    try check(broken.unavailable && ClaudeCLI.repair(broken) == ClaudeCLI.pinRepair &&
              ClaudeCLI.repair(ClaudeCLI.unreadablePins) == ClaudeCLI.pinRepair,
              "S6-L17 (3): a pins file whose primary does not verify (or an unreadable one) names the repair")
    try check(ClaudeCLI.repair(pinned) == nil && ClaudeCLI.repair(noPins) == nil && ClaudeCLI.repair(ClaudePinVerifier.inProgress) == nil,
              "S6-L17 (3): no repair while pinned, without a pins file, or while a measurement is in progress")
    // The repair is the one that exists: OS-1's own retry, the operator's pin script; not a reinstall, not an app command.
    try check(ClaudeCLI.pinRepair.contains("measures a failed pin again by itself after its backoff (1 min, doubling to 1 h)") &&
              ClaudeCLI.pinRepair.contains("re-pins with scripts/pin-claude-cli.mjs from the OS-1 repository") &&
              ClaudeCLI.pinRepair.contains("the script never replaces it") &&
              ClaudeCLI.pinRepair.contains("Reinstalling OS-1 does not touch the pins") &&
              ClaudeCLI.pinRepair.contains("the app has no repair command") &&
              [1, 2, 7].map(ClaudePinVerifier.retryDelay) == [60, 120, 3_600],
              "S6-L17 (3): the repair text matches what exists (retry schedule included)")
    // Lead decision S6-L25 (fix round 2): the inventory records live under `accounts`, keyed by account id.
    let status = ClaudeCLI.measuredStatus(broken, stored: ["accounts": ["0a1b2c3d-1111-4a4d-8b24-00000000000a": ["ran": [String]()]]],
                                          at: "t1")
    try check(status["mode"] as? String == "unavailable" && status["repair"] as? String == ClaudeCLI.pinRepair &&
              (status["accounts"] as? [String: Any]) != nil,
              "S6-L17 (3): status.json carries the repair while Claude is not run (the inventory record kept)")
    try check(ClaudeCLI.measuredStatus(pinned, stored: ["repair": "stale"], at: "t2")["repair"] == nil &&
              ClaudeCLI.measuredStatus(ClaudePinVerifier.inProgress, stored: [:], at: "t3")["repair"] == nil,
              "S6-L17 (3): a verified or in-progress measurement drops the repair")
    let doctor = ClaudeCLI.doctorLine(broken, status: status)
    // S6-L25: one line per account follows the pin line.
    try check(doctor.hasPrefix("Claude CLI: pins NOT verified — Claude is not run (never the base lookup)") &&
              doctor.components(separatedBy: "\n").first?.hasSuffix(" — repair: " + ClaudeCLI.pinRepair) == true,
              "S6-L17 (3): os1 doctor names the repair: \(doctor)")
    try check(!ClaudeCLI.doctorLine(pinned, status: nil).contains("repair") && !ClaudeCLI.doctorLine(noPins, status: nil).contains("repair"),
              "S6-L17 (3): doctor names no repair when nothing failed")
}

private func pinsData(_ binaries: [ClaudeCLI.Binary]) -> Data {
    try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: binaries.map {
        ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID, primary: $0.primary)
    }))
}

// MARK: 4 — the secondary never takes over the primary's models

private func runSecondaryNeverTakesOverFixtures(check: (Bool, String) throws -> Void) throws {
    let pinned = ClaudeCLI.Resolution(primary: p290, secondaries: [s325], diagnostics: [], pinsConfigured: true)
    let primaryOnly = ClaudeCLI.Resolution(primary: p290, secondaries: [], diagnostics: ["claude pin 2.1.325: sha256 mismatch"],
                                           pinsConfigured: true)
    let unverified = ClaudeCLI.Resolution(primary: nil, secondaries: [], diagnostics: ["claude pins: primary not verified"],
                                          pinsConfigured: true)
    let noPins = ClaudeCLI.Resolution(primary: nil, secondaries: [], diagnostics: [], pinsConfigured: false)
    var lookups = 0
    let lookup: () -> String? = { lookups += 1; return lookupPath }
    // Verified now: each row runs its own pinned binary.
    try check(ClaudeCLI.dispatchExecutable(rowBinary: p290, current: pinned, baseLookup: lookup) == p290.path &&
              ClaudeCLI.dispatchExecutable(rowBinary: s325, current: pinned, baseLookup: lookup) == s325.path && lookups == 0,
              "S6-L17 (4): with both pins verified, a row runs the binary that listed it")
    // The primary stopped verifying: no cached row runs, the secondary's included (never alone in its place).
    try check(ClaudeCLI.dispatchExecutable(rowBinary: s325, current: unverified, baseLookup: lookup) == nil &&
              ClaudeCLI.dispatchExecutable(rowBinary: p290, current: unverified, baseLookup: lookup) == nil &&
              ClaudeCLI.dispatchExecutable(rowBinary: nil, current: unverified, baseLookup: lookup) == nil && lookups == 0,
              "S6-L17 (4): without a verified primary no row runs (cached primary or secondary rows included), never the base lookup")
    // A secondary that stopped verifying never runs; a pinned file that changed since the inventory never runs.
    let replaced = ClaudeCLI.Binary(path: p290.path, version: p290.version, sha256: String(repeating: "e", count: 64), primary: true)
    try check(ClaudeCLI.dispatchExecutable(rowBinary: s325, current: primaryOnly, baseLookup: lookup) == nil &&
              ClaudeCLI.dispatchExecutable(rowBinary: p290, current: primaryOnly, baseLookup: lookup) == p290.path &&
              ClaudeCLI.dispatchExecutable(rowBinary: p290, current: .init(primary: replaced, secondaries: [], diagnostics: [],
                                                                           pinsConfigured: true), baseLookup: lookup) == nil,
              "S6-L17 (4): a dropped secondary's row and a row of a replaced pin are refused")
    // Without a pins file the base build's lookup is unchanged.
    try check(ClaudeCLI.dispatchExecutable(rowBinary: nil, current: noPins, baseLookup: lookup) == lookupPath && lookups == 1,
              "S6-L17 (4): without a pins file a base-lookup row runs the lookup, as before")
    // An unverified primary runs nothing at all: no secondary in the resolution, no inventory probe.
    let pins = [p290, s325].map { ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID,
                                                primary: $0.primary) }
    let measured = ClaudeCLI.assemble(pins: pins, outcomes: [.failed("sha256 mismatch"), .verified(s325)])
    try check(measured.unavailable && measured.secondaries.isEmpty && ClaudeCLI.inventoryPlan(measured) == .unavailable(measured.diagnostics) &&
              ClaudeCLI.probeExecutable(measured, baseLookup: lookup) == nil,
              "S6-L17 (4): a verified secondary is unused while the primary fails: nothing is probed or run")
    // B3: a model both pins list is the primary's; the secondary adds only what the primary does not list.
    let primaryRows = [ClaudeNativeRow(model: "claude-opus-5-5", invocation: "opus", efforts: ["high", "max"], binary: p290)]
    let secondaryRows = [ClaudeNativeRow(model: "claude-opus-5-5", invocation: "opus", efforts: ["low", "high", "max"], binary: s325),
                         ClaudeNativeRow(model: "claude-haiku-5-5", invocation: "haiku", efforts: ["low"], binary: s325)]
    let served = ClaudeCLI.served(primary: primaryRows, secondaries: [secondaryRows]).rows
    try check(served.first { $0.model == "claude-opus-5-5" }?.binary == p290 && served.first { $0.model == "claude-haiku-5-5" }?.binary == s325 &&
              served.filter { $0.model == "claude-opus-5-5" }.count == 1,
              "S6-L17 (4): a model both pins list runs on the primary; the secondary serves only its own")
}

// MARK: host wiring (source)

private func runFixRound1HostSourceFixtures(check: (Bool, String) throws -> Void) throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let main = try String(contentsOf: root.appendingPathComponent("Sources/OS1/main.swift"), encoding: .utf8)
    let availability = try String(contentsOf: root.appendingPathComponent("Sources/OS1/ModelAvailability.swift"), encoding: .utf8)
    try check(main.contains("if pins.unavailable { input.claudePinsUnverified = ClaudeCLIHost.unavailableReason(pins) }") &&
              main.contains("} catch RCCNativeCatalogBuilder.Failure.claudePinsUnverified {") &&
              // Fix round 3 (S6-L47): the refusal also carries the law facts for Core's zero-model decision.
              main.contains("throw RCCCatalogRefusal(kind: \"claude_pins_unverified\", message: RCCNativeCatalogBuilder.claudePinsUnverifiedMessage(input),\n" +
                            "                                zeroModel: RCCCatalogRefusal.pinsZeroModel(input))"),
              "S6-L17: the catalog records the pin failure from its one resolution and refuses with the pin sentence")
    try check(main.contains("let currentPins = ClaudeCLIHost.resolution()") &&
              main.contains("guard let claude = ClaudeCLI.dispatchExecutable(rowBinary: nativeModel.binary, current: currentPins,") &&
              !main.contains("dispatchExecutable(rowBinary: nativeModel.binary, pinsConfigured:"),
              "S6-L17 (4): Claude dispatch checks the row's binary against the resolution now")
    try check(availability.contains("do { probedPrimary = try primaryRows.get() } catch {") &&
              availability.contains("ClaudeCLIHost.recordInventory(ran: ran, diagnostics: notes, account: statusAccount)\n            throw error"),
              "S6-L17 (4): a failed primary inventory fails the whole inventory: no secondary row is served in its place")
}
