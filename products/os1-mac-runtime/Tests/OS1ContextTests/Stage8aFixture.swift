import Foundation
import OS1Context

/// Release 8a (BRIEF-8A, DESIGN-8A): the bounded fixes left over from the
/// stage 6 reviews, one or more groups per item whose change is in Swift.
/// Items J (timing fixtures) and K (repository scripts) have their checks in
/// the fixtures they harden and in scripts/fixtures/pin-claude-cli.test.mjs.
/// With OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every failing
/// check, per group, instead of stopping at the first (the run still fails at
/// its end). OS1_STAGE8A_GROUP=<item letter> runs only that item's groups (a
/// cheap mutation run; the count line then says so).
/// No provider, model or network call; no real HOME.
func runStage8aFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    let only = ProcessInfo.processInfo.environment["OS1_STAGE8A_GROUP"].flatMap { $0.isEmpty ? nil : $0 }
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage8aFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    // Each name begins with its item letter and a space.
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("H status.json size", runStage8aStatusSize),
        ("F PR2-11 install line", runStage8aInstallLine),
        ("G bounded interruptions", runStage8aInterruptions),
        ("C PR2-8 secondary-pin sentence", runStage8aSecondaryPinSentence),
        ("E PR2-10 pins before a single account's cooldown", runStage8aPinsBeforeCooldown),
        ("A hold texts in the request's language", runStage8aHoldLanguage),
        ("B P3-3 local-only catalog hold", runStage8aLocalOnlyHold),
        ("D PR2-9 refusal text at refresh", runStage8aRefusalAtRefresh),
        ("I S6-L37 pin-guard refusal", runStage8aPinGuardRefusal),
    ]
    var ran: [String] = []
    for (name, body) in groups where only == nil || name.hasPrefix(only! + " ") {
        group = name; ran.append(name)
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage8aFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    if let only { print("Release 8a, item \(only) only (\(ran.joined(separator: "; "))): \(checks) checks OK"); return }
    print("Release 8a (\(ran.joined(separator: "; "))): \(checks) checks OK; model calls 0")
}

/// The bytes a value takes in status.json (sorted keys, as `ClaudeStatusFile` writes it).
func stage8aWrittenBytes(_ value: Any) -> Int {
    (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]).count) ?? .max
}
/// Whether two JSON values are the same as written (nil and null alike).
func stage8aSame(_ left: Any?, _ right: Any?) -> Bool {
    let options: JSONSerialization.WritingOptions = [.sortedKeys, .fragmentsAllowed]
    guard let a = try? JSONSerialization.data(withJSONObject: left ?? NSNull(), options: options),
          let b = try? JSONSerialization.data(withJSONObject: right ?? NSNull(), options: options) else { return false }
    return a == b
}

/// The builder's input as the host builds it while the Claude pins do not verify (`pinsReason`:
/// `ClaudeCLI.unavailableReason` of the resolution): Claude's sign-in unobserved, no Claude rows; Codex signed in.
func stage8aPinsInput(_ request: String, pinsReason: String?, preference: String = "auto") -> RCCNativeCatalogBuilder.Input {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    let profiles: [B.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    let now = Date()
    var value = B.Input(taskID: "task-stage8a", requestSHA256: C.digest(Data(request.utf8)), request: request,
        providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
        executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.claudeModels = []
    value.auth = ["codex": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": "0a1b2c3d-1111-4a4d-8b24-00000000000a"]
    value.claudePinsUnverified = pinsReason
    value.ownerScope = .workspaceWrite
    value.routingLaw = C.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
                                    reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: nil))
    value.localModel = .init(ready: true, at: now)
    return value
}
