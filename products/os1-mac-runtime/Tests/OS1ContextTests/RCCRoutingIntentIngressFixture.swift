import Foundation
import OS1Context

/// Pure host ingress checks: no metadata probe, native provider or Core call.
func runRCCRoutingIntentIngressFixtures() throws {
    typealias C = RCCRuntimeContract
    typealias I = RCCRoutingIntentIngress
    var checks = 0
    func check(_ value: Bool, _ reason: String) throws {
        guard value else { throw NSError(domain: "RCCRoutingIntentIngressFixture", code: 1,
                                         userInfo: [NSLocalizedDescriptionKey: reason]) }
        checks += 1
    }
    func rejects(_ expected: I.Failure, _ work: () throws -> Void) throws {
        do { try work(); throw NSError(domain: "RCCRoutingIntentIngressFixture", code: 2) }
        catch let error as I.Failure { try check(error == expected, "wrong refusal: \(error)") }
    }
    let version = C.RoutingIntentV2.version
    try check(try I.acceptCLIOption(version, previous: nil) == version, "typed CLI version is accepted exactly")
    try rejects(.duplicateOption) { _ = try I.acceptCLIOption(version, previous: version) }
    try rejects(.unsupportedVersion) { _ = try I.acceptCLIOption("future-v9", previous: nil) }
    try check(I.enableRoutingIntentV2, "reviewed host adoption is compiled into this source version")
    try check(I.versionForNewSubmission(provider: "auto", request: "Explain this function") == version,
              "new configured-Auto receives the adopted typed version")
    try check(I.versionForNewSubmission(provider: "auto", request: "Explain this function", hostEnabled: false) == nil,
              "disabled host capability still cannot be enabled by request wording")
    try check(I.versionForNewSubmission(provider: "auto", request: "Explain this function", hostEnabled: true) == version,
              "only a reviewed host switch stamps a new Auto")
    try check(I.versionForNewSubmission(provider: "codex", request: "Explain this function", hostEnabled: true) == nil,
              "explicit provider does not receive an Auto marker")
    for request in ["Codex로 이 함수 설명해줘", "Claude로 이 함수 설명해줘"] {
        try check(I.versionForNewSubmission(provider: "auto", request: request, hostEnabled: true) == version,
                  "bare provider stays a typed v2 request on configured Auto")
    }
    // Stage 6 live check: the exact legacy id the CLI substituted is a v2 request.
    try check(I.versionForNewSubmission(provider: "auto", request: "gpt-5.6-sol로 돌려. 리즈닝 low. 안녕이라고만 답해줘.",
                                        hostEnabled: true) == version,
              "an exact legacy model id with an effort word is a typed v2 request on configured Auto")
    for request in ["1+1 Codex한테. 2+2 Claude Code한테.", "다 라우팅 해봐. 1+1", "로컬한테 1+1 시켜봐"] {
        try check(I.versionForNewSubmission(provider: "auto", request: request, hostEnabled: true) == nil,
                  "fanout, route-all and local requests remain unmarked legacy paths: " + request)
    }
    // Release 6b, lead decision S6-L15 B: a NEW direct `os1 run` (no task id) gets the App's marker; before 6b it
    // sent none, and "gpt-5.6-sol로 돌려" ran gpt-6.1-sol. A run with a task id keeps the marker it was created with.
    let cliRequest = "gpt-5.6-sol로 돌려. 리즈닝 low. 안녕이라고만 답해줘."
    func direct(_ request: String = cliRequest, existing: String? = nil, taskID: String? = nil, readOnly: Bool = false,
                agentChild: Bool = false, fanoutChild: Bool = false, provider: String = "auto", host: Bool = true) -> String? {
        I.versionForDirectRun(existing: existing, taskID: taskID, requireReadOnly: readOnly, agentChild: agentChild,
                              fanoutChild: fanoutChild, provider: provider, request: request, hostEnabled: host)
    }
    try check(direct() == version, "S6-L15 B: a new direct CLI task naming an exact legacy id gets the v2 marker")
    try check(direct(taskID: "8b1f4c2e-0000-4000-8000-000000000001") == nil &&
              direct(existing: version, taskID: "8b1f4c2e-0000-4000-8000-000000000001") == version,
              "S6-L15 B: an App run or a replay (a task id) keeps its marker; a persisted legacy nil is never upgraded")
    try check(direct(readOnly: true) == nil && direct(agentChild: true) == nil && direct(fanoutChild: true) == nil,
              "S6-L15 B: readbacks and agent and fan-out children keep the legacy path")
    // Lead decision S6-L27 (release 6b fix round 2, REVIEW-6B M1): with no task id there is no running task a
    // correction could amend, so a correction phrasing is a new task and is stamped too.
    try check(direct("그게 아니라 gpt-5.6-sol로 돌려") == version && direct("Actually, use gpt-5.6-sol for this") == version &&
              direct("그게 아니라 gpt-5.6-sol로 돌려", taskID: "8b1f4c2e-0000-4000-8000-000000000001") == nil,
              "S6-L27: a direct correction phrasing without a task id gets the v2 marker; with a task id it keeps its own")
    try check(direct(provider: "codex") == nil && direct("1+1 Codex한테. 2+2 Claude Code한테.") == nil &&
              direct("다 라우팅 해봐. 1+1") == nil && direct("로컬한테 1+1 시켜봐") == nil && direct(host: false) == nil,
              "S6-L15 B: the App's own exclusions apply (explicit provider, fan-out, route-all, local, host switch off)")
    try I.validate(direct(), mode: .auto, provider: "auto")
    checks += 1
    try I.validate(nil, mode: .auto, hostEnabled: false)
    checks += 1
    try I.validate(nil, mode: .auto, hostEnabled: true)
    checks += 1
    try rejects(.hostCapabilityDisabled) { try I.validate(version, mode: .auto, hostEnabled: false) }
    try rejects(.unsupportedVersion) { try I.validate("future-v9", mode: .auto, hostEnabled: true) }
    try rejects(.nonAutoTask) { try I.validate(version, mode: .explicitRoutingTest, hostEnabled: true) }
    try rejects(.nonAutoTask) { try I.validate(version, mode: .auto, provider: "codex", hostEnabled: true) }
    try rejects(.recoveryOrChildTask) {
        try I.validate(version, mode: .auto, provider: "auto", recoveryOrChild: true, hostEnabled: true)
    }

    let requestText = "Codex로 이 함수 설명해줘"
    let requestHash = C.digest(Data(requestText.utf8))
    var task = C.Request(taskID: "ingress-fixture", request: requestText, requestSHA256: requestHash,
        objective: requestText, policySHA256: String(repeating: "a", count: 64),
        sourceFingerprint: String(repeating: "b", count: 64), mode: .auto, materialRefs: [],
        budget: .init(maxAttempts: 2, maxParallel: 4, maxCostUnits: nil, maxDurationMS: 60_000))
    let legacyBytes = try C.encode(task)
    try check(!(String(decoding: legacyBytes, as: UTF8.self)).contains("routing_intent_policy_version"),
              "legacy wire must retain omitted marker")
    task.routingIntentPolicyVersion = version
    let decoded = try C.decodeRequest(C.encode(task))
    try check(decoded.routingIntentPolicyVersion == version && decoded.taskID == task.taskID &&
              decoded.requestSHA256 == requestHash && decoded.sourceFingerprint == task.sourceFingerprint &&
              decoded.policySHA256 == task.policySHA256, "marker must not mutate immutable task binding")
    var sameV2Retry = decoded
    try I.bindRequest(&sameV2Retry, version: version, provider: "auto", hostEnabled: true)
    try check(try C.encode(sameV2Retry) == C.encode(decoded),
              "same task ID and marker replay byte-identically, including read-only tasks")
    var sameLegacyRetry = task
    sameLegacyRetry.routingIntentPolicyVersion = nil
    try I.bindRequest(&sameLegacyRetry, version: nil, provider: "auto", hostEnabled: true)
    try check(try C.encode(sameLegacyRetry) == legacyBytes,
              "same old task ID cannot be upgraded by a later host capability")

    func input() -> RCCNativeCatalogBuilder.Input {
        .init(taskID: task.taskID, requestSHA256: requestHash, request: requestText,
              providerPreference: "auto", requireReadOnly: false, hasMaterialRefs: false,
              capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
              now: Date(timeIntervalSince1970: 1_790_000_000), showCodex: true,
              chatLaneEligible: false, profiles: [.init(action: "readonly", provider: "codex",
                                                         model: "gpt-6-sol", effort: "low")])
    }
    var legacyInput = input()
    var oldTask = task; oldTask.routingIntentPolicyVersion = nil
    try I.bindCatalog(&legacyInput, request: oldTask, hostEnabled: true)
    try check(legacyInput.routingIntentPolicyVersion == nil && legacyInput.enableRoutingIntentV2,
              "capability alone leaves an old task on legacy intent")
    var blocked = input()
    try rejects(.hostCapabilityDisabled) { try I.bindCatalog(&blocked, request: decoded, hostEnabled: false) }
    try check(blocked.routingIntentPolicyVersion == nil && !blocked.enableRoutingIntentV2,
              "disabled host refuses before catalog mutation or provider probe")
    var adopted = input()
    adopted.requireReadOnly = true // ordinary task permission, not recovery provenance
    try I.bindCatalog(&adopted, request: decoded, hostEnabled: true)
    try check(adopted.routingIntentPolicyVersion == version && adopted.enableRoutingIntentV2 &&
              adopted.taskID == decoded.taskID && adopted.requestSHA256 == decoded.requestSHA256,
              "native catalog receives exact marker and independent host capability")
    try check(adopted.requireReadOnly && adopted.routingIntentPolicyVersion == version,
              "fresh read-only Auto remains eligible for v2 without weakening permission scope")
    try check(RCCNativeCatalogBuilder.providersToProbe(adopted) == ["codex"],
              "fake supported provider is probed only for an accepted v2 task")
    print("RCC routing intent host ingress: \(checks) checks OK (typed and same-task retry); provider/model calls 0")
}
