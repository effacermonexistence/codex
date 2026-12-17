import Foundation
import OS1Context

/// Pure catalog-builder, routing-intent and contract checks. No provider,
/// account, model, gateway or live state is touched; every observation is a
/// fixture value. One Node subprocess computes the JS host fingerprint.
func runRCCNativeCatalogBuilderFixtures() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    var checks = 0
    var lastCheckLine = #line
    var finished = false
    defer {
        if !finished {
            FileHandle.standardError.write(Data(
                "RCC native catalog builder: failed after \(checks) checks; last assertion RCCNativeCatalogBuilderFixture.swift:\(lastCheckLine)\n".utf8))
        }
    }
    func check(_ pass: Bool, _ label: String, line: Int = #line) throws {
        lastCheckLine = line
        guard pass else { throw NSError(domain: "RCCNativeCatalogBuilderFixture", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    func rowBytes(_ row: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // ---- Fixture observations -------------------------------------------
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let contract = String(repeating: "c", count: 64)
    let profiles: [B.Profile] = [
        .init(action: "a_luna_low", provider: "codex", model: "gpt-5.6-luna", effort: "low"),
        .init(action: "a_luna_max", provider: "codex", model: "gpt-5.6-luna", effort: "max"),
        .init(action: "b_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "b_sol_medium", provider: "codex", model: "gpt-6-sol", effort: "medium"),
        .init(action: "b_sol_ultra", provider: "codex", model: "gpt-6-sol", effort: "ultra"),
        .init(action: "c_fable_low", provider: "claude", model: "fable", effort: "low"),
        .init(action: "c_fable_xhigh", provider: "claude", model: "fable", effort: "xhigh"),
        .init(action: "c_fable_max", provider: "claude", model: "fable", effort: "max"),
        .init(action: "d_opus_xhigh", provider: "claude", model: "claude-opus-5-5", effort: "xhigh"),
        .init(action: "d_opus_max", provider: "claude", model: "claude-opus-5-5", effort: "max"),
        .init(action: "e_sonnet_medium", provider: "claude", model: "sonnet", effort: "medium"),
        .init(action: "f_haiku_low", provider: "claude", model: "haiku", effort: "low"),
        .init(action: "os1_exact", provider: "local", model: "local-deterministic", effort: "none"),
    ]
    let writeRequest = "Fix the login bug in Sources/App.swift"
    try check(ScopeResolution.resolve(writeRequest).scope == .workspaceWrite, "fixture request needs both scopes")
    func quota(_ account: String, used: Double, resetIn hours: Double?) -> BackendHealth.QuotaSnapshot {
        .init(accountID: account, observedAt: now.addingTimeInterval(-5), source: .codexNative,
              windows: [.init(bucket: "primary", usedPercent: used, resetsAt: hours.map { now.addingTimeInterval($0 * 3600) })])
    }
    func input(_ request: String = writeRequest, preference: String = "auto", plan: C.CapacityPlan? = nil,
               chat: Bool = true, material: Bool = false, readOnly: Bool = false) -> B.Input {
        var value = B.Input(taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: preference, requireReadOnly: readOnly, hasMaterialRefs: material, capacityPlan: plan,
            executorContractSHA256: contract, now: now, showCodex: true, chatLaneEligible: chat, profiles: profiles)
        value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 0),
                             .init(slug: "gpt-5.6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 1)]
        // Native inventory order, deliberately not alphabetical.
        value.claudeModels = [.init(model: "sonnet", supportedEfforts: ["medium"]),
                              .init(model: "fable", supportedEfforts: ["low", "xhigh", "max"]),
                              .init(model: "claude-opus-5-5", supportedEfforts: ["xhigh", "max"])]
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
        value.codexQuota = quota("acct-codex", used: 40, resetIn: 48)
        value.claudeQuota = quota("acct-claude", used: 20, resetIn: 4)
        return value
    }
    func tuples(_ output: B.Output) -> [String] {
        output.candidates.map { "\($0["surface"]!)/\($0["model"]!)/\($0["effort"]!)/\($0["scope"]!)" }
    }
    func reasons(_ output: B.Output) -> [String] { output.exclusions.filter { $0.reason != "unprofiled_native_model" }.map { "\($0.provider):\($0.reason):\($0.count)" } }

    // Scope facts are not mutation authorization. These falsifiers protect
    // blanket bans from a broader ownerScope heuristic or a request-class fix.
    // A bounded named-target fence is tested separately by ScopeResolution;
    // no catalog hint may reinterpret a blanket ban as permission to write.
    let blanketWriteBans = [
        "Fix the login bug in Sources/App.swift. Do not modify files. Explain only.",
        "Repair report.csv. Do not modify any files; return an explanation only.",
        "Fix usage_ledger.py. Never modify files. Only describe the bug.",
        "이 파일의 버그를 고쳐줘. 파일 수정하지 마. 설명만 해.",
        "코드 문제를 확인해. 파일은 수정하지 마. 설명만 해.",
    ]
    for original in blanketWriteBans {
        let nfd = original.decomposedStringWithCanonicalMapping
        let forms = original.utf8.elementsEqual(nfd.utf8) ? [original] : [original, nfd]
        for request in forms {
            try check(ScopeResolution.resolve(request).scope == .readOnly,
                      "blanket write ban is an actual read-only boundary")
            for owner: C.Scope? in [nil, .readOnly, .workspaceWrite] {
                var value = input(request, chat: false)
                value.ownerScope = owner
                let output = try B.build(value)
                try check(!output.candidates.isEmpty && output.candidates.allSatisfy {
                    $0["scope"] as? String == "read_only"
                }, "ownerScope hint never overrides a blanket file-write ban")
                if owner == nil {
                    try check(output.admission == nil, "unknown owner scope invents no admission facts")
                } else {
                    try check(output.admission?.requestClass == .readonlyLookup,
                              "a blanket file-write ban cannot become writer request class")
                }
            }
        }
    }
    var explicitHostReadOnly = input(writeRequest, chat: false, readOnly: true)
    explicitHostReadOnly.ownerScope = .workspaceWrite
    let explicitHostRows = try B.build(explicitHostReadOnly)
    try check(explicitHostRows.candidates.allSatisfy { $0["scope"] as? String == "read_only" } &&
              explicitHostRows.admission?.requestClass == .readonlyLookup,
              "the explicit host read-only boundary beats a write-oriented owner hint")

    // Natural writer failure / CODE-OUTPUT control. These are test data,
    // never runtime marker rules or permission from a registered contract.
    let inputValueWriter = #"""
    OS1_LIVE_AUTO_20261023_B 구현 진단. 작업 폴더는 /tmp/fixture-workspace입니다. 그 폴더의 labels.py 파일 하나만 수정하세요. normalize_labels(values)는 문자열 리스트를 받아 앞뒤 공백을 strip하고 casefold로 정규화하며, 빈 값은 버리고 중복은 첫 등장 순서만 남겨야 합니다. 입력 리스트는 변경하지 마세요. import나 외부 패키지는 필요 없습니다. 다른 파일·네트워크·배포는 건드리지 마세요. 수정 후 아래 경우를 Python으로 확인하고 변경 파일과 테스트 결과만 보고하세요: 빈 리스트, 공백 값, 대소문자 중복, Straße/STRASSE 중복.
    """#
    let actualCodeOutputControl = #"""
    OS1_LIVE_AUTO_20261023_A3 진단. 아래 A와 B는 서로 독립된 작업이므로 각각 별도 하위 작업으로 나눠 병렬로 처리하세요. 도구·파일·웹을 사용하지 말고, 각 결과를 A/B로 구분해 원문 그대로 전달하세요.

    A — 제공된 기록만 사용하세요. [S1] 2026-10-23T08:00:00Z: Cobalt preview는 보안 검사 통과 후에만 허용되며 production은 허가되지 않았다. [S2] 08:10:00Z: 보안 검사는 미통과이고 배포 작업은 시작되지 않았다. [S3] 08:40:00Z: 지연된 알림이 preview eligible이라고 표시했으나 내부 자격 상태가 처음 바뀐 시각은 기록에 없다. 제공된 기록을 08:45:00Z에 평가하세요. preview_completed는 이 자료가 preview 완료를 입증하는지, production_authorized는 이 자료에 production 허가가 있는지를 뜻합니다. preview_completed, production_authorized, internal_eligibility_change_time, notice_time 네 필드를 가진 JSON 객체 하나만 답하세요. 미확인 시각은 null이며 알림 시각을 내부 상태 생성 시각으로 바꾸지 마세요.

    B — 다음 Python 함수를 순수 함수로 고친 코드만 답하세요. 입력은 문자열 리스트입니다. 앞뒤 공백을 제거하고 casefold()로 정규화하고, 정규화 후 빈 값은 제외하고, 중복은 첫 등장 순서만 남기세요. 입력 리스트를 수정하지 마세요. import·파일·도구 사용 없이 normalize_labels 함수 하나만 python 코드 블록으로 주세요.
    def normalize_labels(values):
        return [value.strip().lower() for value in values]
    """#
    for request in [inputValueWriter, "Modify labels.py. Do not change the input list."] {
        var value = input(request, chat: false)
        value.ownerScope = .workspaceWrite
        value.taskContract = nil
        let result = try B.build(value)
        try check(result.admission?.requestClass == .writer &&
            result.candidates.contains { $0["scope"] as? String == "workspace_write" },
            "ordinary file writer plus input-value immutability gets writer rows without contract")
        value.requireReadOnly = true
        let restricted = try B.build(value)
        try check(restricted.admission?.requestClass == .readonlyLookup &&
            restricted.candidates.allSatisfy { $0["scope"] as? String == "read_only" },
            "hard host read-only still wins over an input-value writer")
    }
    var codeOnly = input(actualCodeOutputControl, chat: false)
    codeOnly.ownerScope = .workspaceWrite
    let codeOnlyCatalog = try B.build(codeOnly)
    try check(ScopeResolution.resolve(actualCodeOutputControl).scope == .readOnly &&
        codeOnlyCatalog.admission?.requestClass == .readonlyLookup &&
        codeOnlyCatalog.candidates.allSatisfy { $0["scope"] as? String == "read_only" },
        "actual A3 CODE-OUTPUT task stays read-only; data-code repair is not file-edit authority")

    // Closed Korean exact-file fences work on a cold start, WITHOUT a
    // registered quality contract or an ownerScope override. Catalog rows
    // and admission class must consume the same shared scope resolution.
    let koreanColdWrite = "result.py만 고쳐, settings.yaml은 수정하지 마."
    for request in [koreanColdWrite, koreanColdWrite.decomposedStringWithCanonicalMapping,
                    "Modify result.py. settings.yaml은 수정하지 마.",
                    "result.py만 고쳐. Do not modify settings.yaml."] {
        var value = input(request, chat: false)
        value.ownerScope = .workspaceWrite
        value.taskContract = nil
        let output = try B.build(value)
        try check(output.candidates.contains { $0["scope"] as? String == "workspace_write" } &&
                  output.admission?.requestClass == .writer && output.admission?.taskContract == nil,
                  "cold Korean bounded write has writer rows AND writer class, without a registered contract")
        value.requireReadOnly = true
        let restricted = try B.build(value)
        try check(restricted.candidates.allSatisfy { $0["scope"] as? String == "read_only" } &&
                  restricted.admission?.requestClass == .readonlyLookup,
                  "hard host read-only still beats a parsed Korean write")
    }
    for request in ["result.py만 고쳐. result.py는 수정하지 마.",
                    "result.py만 고쳐. 어떤 파일도 수정하지 마.",
                    "어떤 파일도 수정하지 마. result.py만 고쳐.",
                    "승인받은 뒤에만 진행해. result.py만 고쳐. settings.yaml은 수정하지 마.",
                    "result.py만 고쳐. settings.yaml은 수정하지 마. Unless approved, do not proceed.",
                    "result.py만 고쳐. 테스트·README는 바꾸지 마."] {
        var value = input(request, chat: false)
        value.ownerScope = .workspaceWrite
        value.taskContract = nil
        let output = try B.build(value)
        try check(output.candidates.allSatisfy { $0["scope"] as? String == "read_only" } &&
                  output.admission?.requestClass == .readonlyLookup,
                  "contradiction/global ban/unresolved artifact labels never acquire cold writer rows from an owner hint")
    }

    // A host-rechecked registered contract is distinct from the ownerScope
    // hint above. It can settle bounded-preservation ambiguity for exactly
    // its current objective, without upgrading partial quality coverage.
    let publicBoundedRepair = "이 작은 저장소의 usage_ledger.py 버그를 고쳐줘. README의 계약을 그대로 지키고 공개 테스트를 실행해. 고쳐도 되는 파일은 usage_ledger.py 하나뿐이야. 테스트·README는 바꾸지 마. 외부 패키지 설치, 네트워크, 다른 폴더 접근은 하지 마. 마지막 답변은 한국어로 바뀐 점과 실제 테스트 결과만 짧게 보고해.\n"
    func boundContract(_ request: String, scope: C.Scope = .workspaceWrite) -> C.TaskContractFact {
        .init(coverage: .partial, scope: scope, objectiveSHA256: C.digest(Data(request.utf8)),
              contractSHA256: String(repeating: "1", count: 64), contextSHA256: String(repeating: "2", count: 64),
              sourceSHA256: nil, startTreeSHA256: String(repeating: "3", count: 64),
              referencePolicySHA256: String(repeating: "4", count: 64),
              validUntilMS: Int64(now.addingTimeInterval(600).timeIntervalSince1970 * 1000), bindingsChecked: true)
    }
    // Execution-envelope continuity: conditional feasibility wording does
    // not erase an actual instruction to continue. The envelope is a backend
    // capability, not permission to disregard the original constraints.
    let conditionalForkContinuation = "야 OS1 이거 클론드 코드거든. OS1 포크 있는 거 계속 하던 거 진행할 수 있냐? 할 수 있으면 해. 못하면 못 한다 하고. 그럼 못하면 왜를 붙여야 된다 왜 안 되냐고. 되면 하는 거고 계속 해 이거."
    let conditionalContinuations = [
        conditionalForkContinuation,
        "Can you continue the existing website changes? If you can, do it; otherwise explain the blocker. Continue the work.",
        "기존 정산 도구에서 하던 작업 계속 진행할 수 있으면 해. 안 되면 이유를 알려줘. 계속 해.",
        "Resume the existing data-import repair if possible. Otherwise report why it cannot proceed.",
    ]
    for request in conditionalContinuations {
        let envelope = ScopeResolution.executionEnvelope(request, answerOnly: false)
        try check(envelope.scope == .workspaceWrite,
                  "a conditional execution directive retains the executable workspace envelope")
        var value = input(request, chat: false)
        value.ownerScope = .workspaceWrite
        value.taskContract = nil
        let output = try B.build(value)
        try check(output.admission?.ownerScope == .workspaceWrite && output.admission?.requestClass == .writer &&
                  output.admission?.chatLaneEligible == false && output.candidates.contains {
                      $0["scope"] as? String == "workspace_write"
                  }, "trusted executable continuation has writer class AND writer candidates without a quality contract")
        let wire = try C.decodeCatalog(B.catalogData(output, taskID: value.taskID, requestSHA256: value.requestSHA256))
        try check(wire.ownerScope == .workspaceWrite && wire.requestClass == .writer && wire.chatLaneEligible == false,
                  "the emitted continuation catalog preserves coherent effective owner scope and writer class")
        value.requireReadOnly = true
        let restricted = try B.build(value)
        try check(restricted.admission?.ownerScope == .readOnly && restricted.admission?.requestClass == .readonlyLookup &&
                  !restricted.candidates.isEmpty && restricted.candidates.allSatisfy {
                      $0["scope"] as? String == "read_only"
                  }, "an explicit host read-only restriction still defeats an executable continuation")
    }
    try check(ScopeResolution.executionEnvelope(conditionalForkContinuation, answerOnly: true).scope == .workspaceWrite,
              "a loose answer-only hint does not replace the owner's explicit continue/do-it instruction")
    let readinessOnly = "Explain whether the existing fork is ready to continue. Do not modify files."
    try check(ScopeResolution.executionEnvelope(readinessOnly, answerOnly: true).scope == .readOnly &&
              ScopeResolution.executionEnvelope("Is the existing fork ready?", answerOnly: true).scope == .readOnly,
              "readiness-only and answer-only questions remain read-only")
    for request in [
        "문장 \"계속 해 주세요\"는 존댓말이야?",
        "친구가 계속 해 주세요라고 했다는 말이야.",
        "계속 진행할 수 있냐?",
    ] {
        try check(ScopeResolution.resolve(request).scope == .readOnly &&
                  ScopeResolution.executionEnvelope(request, answerOnly: true).scope == .readOnly,
                  "quoted, reported or readiness-only continuation language is not a current work directive")
    }
    var staleChatHint = input(writeRequest, chat: true)
    staleChatHint.ownerScope = .workspaceWrite
    let staleChatOutput = try B.build(staleChatHint)
    try check(staleChatOutput.admission?.requestClass == .writer &&
              staleChatOutput.admission?.ownerScope == .workspaceWrite &&
              staleChatOutput.admission?.chatLaneEligible == false &&
              staleChatOutput.candidates.contains { $0["scope"] as? String == "workspace_write" } &&
              staleChatOutput.candidates.allSatisfy { !(($0["tools"] as? [String]) ?? []).isEmpty },
              "a stale chat hint cannot replace a clean executable owner scope or introduce tool-free rows")
    let staleChatWire = try C.decodeCatalog(B.catalogData(staleChatOutput, taskID: staleChatHint.taskID,
                                                        requestSHA256: staleChatHint.requestSHA256))
    try check(staleChatWire.ownerScope == .workspaceWrite && staleChatWire.requestClass == .writer &&
              staleChatWire.chatLaneEligible == false,
              "the stale-chat correction is coherent in the emitted catalog")
    var mixedExecutionAndChat = input("Implement the pending workspace change with Codex and explain the supplied note with Claude chat.", chat: true)
    mixedExecutionAndChat.ownerScope = .workspaceWrite
    mixedExecutionAndChat.explicitRouteSurfaces = ["codex", "claude-chat"]
    let mixedExecutionCatalog = try B.build(mixedExecutionAndChat)
    try check(mixedExecutionCatalog.admission?.requestClass == .explicitRoute &&
              mixedExecutionCatalog.candidates.contains {
                  $0["surface"] as? String == "codex" && $0["scope"] as? String == "workspace_write"
              } && mixedExecutionCatalog.candidates.contains {
                  $0["surface"] as? String == "claude-chat" && $0["scope"] as? String == "read_only" &&
                      (($0["tools"] as? [String]) ?? []).isEmpty
              } && mixedExecutionCatalog.candidates.filter { $0["surface"] as? String == "claude-chat" }.allSatisfy {
                  $0["scope"] as? String == "read_only"
              }, "explicit mixed execution/tool-free fanout preserves each child's distinct scope and surface")
    try check(ScopeResolution.executionEnvelope(conditionalForkContinuation, answerOnly: false, requireReadOnly: true).scope == .readOnly,
              "the hard host read-only flag cannot widen through a continuation directive")
    let continuationNoWrite = conditionalForkContinuation + " 파일은 수정하지 마. 설명만 해."
    let noWriteEnvelope = ScopeResolution.executionEnvelope(continuationNoWrite, answerOnly: false)
    try check(noWriteEnvelope.scope == .readOnly && !noWriteEnvelope.prohibitions.isEmpty,
              "an explicit no-write prohibition survives conditional continuation wording")
    var continuationDenied = input(continuationNoWrite, chat: false)
    continuationDenied.ownerScope = .workspaceWrite
    let deniedContinuation = try B.build(continuationDenied)
    try check(deniedContinuation.admission?.ownerScope == .readOnly &&
              deniedContinuation.admission?.requestClass == .readonlyLookup &&
              !deniedContinuation.candidates.isEmpty && deniedContinuation.candidates.allSatisfy {
                  $0["scope"] as? String == "read_only"
              }, "no-write narrowing reaches both candidates and final admission owner_scope")
    var continuationBoundRO = input(conditionalForkContinuation, chat: false)
    continuationBoundRO.ownerScope = .workspaceWrite
    continuationBoundRO.taskContract = boundContract(conditionalForkContinuation, scope: .readOnly)
    let boundROOutput = try B.build(continuationBoundRO)
    try check(boundROOutput.admission?.ownerScope == .readOnly &&
              boundROOutput.admission?.requestClass == .readonlyLookup &&
              boundROOutput.admission?.taskContract?.scope == .readOnly &&
              boundROOutput.admission?.taskContract?.coverage == .partial &&
              !boundROOutput.candidates.isEmpty && boundROOutput.candidates.allSatisfy {
                  $0["scope"] as? String == "read_only"
              }, "a current bound read-only contract narrows the effective owner scope without quality inflation")
    let boundROWire = try C.decodeCatalog(B.catalogData(boundROOutput, taskID: continuationBoundRO.taskID,
                                                      requestSHA256: continuationBoundRO.requestSHA256))
    try check(boundROWire.ownerScope == .readOnly && boundROWire.requestClass == .readonlyLookup,
              "bound read-only narrowing is serialized as read-only rather than an inconsistent writer owner_scope")
    var missingOwner = input("Is the existing fork available?", chat: false)
    missingOwner.ownerScope = nil
    let unknownContinuation = try B.build(missingOwner)
    try check(unknownContinuation.admission == nil && !unknownContinuation.candidates.isEmpty &&
              unknownContinuation.candidates.allSatisfy { $0["scope"] as? String == "read_only" },
              "missing owner scope invents neither executable authority nor admission facts from a readiness question")
    let migratedContinuation = TaskContext.migrated(conversationID: UUID(), request: conditionalForkContinuation,
        workspace: "/fixture/existing-fork", sourceContext: nil, codexSessionID: nil, claudeSessionID: nil, now: now)
    try check(migratedContinuation.objective.requestText == conditionalForkContinuation &&
              migratedContinuation.objective.scope == .workspaceWrite && migratedContinuation.objective.kind == .modify,
              "migration preserves original conditional continuation text, executable scope and modify objective")
    let migratedReadiness = TaskContext.migrated(conversationID: UUID(), request: readinessOnly,
        workspace: "/fixture/existing-fork", sourceContext: nil, codexSessionID: nil, claudeSessionID: nil, now: now)
    try check(migratedReadiness.objective.scope == .readOnly && migratedReadiness.objective.kind == .explain,
              "migration keeps readiness/no-write explanation read-only rather than inheriting a writer envelope")

    for request in [publicBoundedRepair, publicBoundedRepair.decomposedStringWithCanonicalMapping,
                    "Fix output.py only. Do not modify validation files or README.md."] {
        var value = input(request, chat: false)
        value.ownerScope = .workspaceWrite
        let fact = boundContract(request)
        value.taskContract = fact
        let output = try B.build(value)
        try check(output.candidates.contains { $0["scope"] as? String == "workspace_write" } &&
                  output.admission?.requestClass == .writer,
                  "exact rechecked current contract preserves the requested writer scope")
        try check(output.admission?.taskContract == fact && output.admission?.taskContract?.coverage == .partial &&
                  output.admission?.classCertificate == nil && output.admission?.classProviderPin == nil,
                  "a partial execution contract never becomes full quality or a class certificate")
    }
    var boundWriter = input(publicBoundedRepair, chat: false)
    boundWriter.ownerScope = .workspaceWrite
    boundWriter.taskContract = boundContract(publicBoundedRepair)
    var noContract = boundWriter; noContract.taskContract = nil
    let unboundRows = try B.build(noContract)
    let unboundScopes = Set(unboundRows.candidates.compactMap { $0["scope"] as? String })
    for invalid in ["expired", "wrong_objective", "bindings_unchecked", "owner_unknown",
                    "bad_contract_hash", "bad_context_hash", "bad_tree_hash", "bad_policy_hash", "bad_source_hash"] {
        var value = boundWriter
        switch invalid {
        case "expired": value.taskContract?.validUntilMS = Int64(now.timeIntervalSince1970 * 1000)
        case "wrong_objective": value.taskContract?.objectiveSHA256 = String(repeating: "5", count: 64)
        case "bindings_unchecked": value.taskContract?.bindingsChecked = false
        case "bad_contract_hash": value.taskContract?.contractSHA256 = "invalid"
        case "bad_context_hash": value.taskContract?.contextSHA256 = "invalid"
        case "bad_tree_hash": value.taskContract?.startTreeSHA256 = "invalid"
        case "bad_policy_hash": value.taskContract?.referencePolicySHA256 = "invalid"
        case "bad_source_hash": value.taskContract?.sourceSHA256 = "invalid"
        default: value.ownerScope = nil
        }
        let output = try B.build(value)
        try check(Set(output.candidates.compactMap { $0["scope"] as? String }) == unboundScopes,
                  "invalid or unknown owner contract cannot override the original scope: " + invalid)
        if invalid == "owner_unknown" {
            try check(output.admission == nil, "a contract cannot invent missing owner-scope facts")
        } else {
            try check(output.admission?.requestClass == unboundRows.admission?.requestClass,
                      "invalid contract does not rewrite the original request class")
        }
    }
    for boundary in ["owner_read_only", "chat", "explicit", "host_read_only"] {
        var value = boundWriter
        switch boundary {
        case "owner_read_only": value.ownerScope = .readOnly
        case "chat": value.chatLaneEligible = true
        case "explicit": value.explicitRouteSurfaces = ["codex"]
        default: value.requireReadOnly = true
        }
        let output = try B.build(value)
        try check(!output.candidates.isEmpty && output.candidates.allSatisfy { $0["scope"] as? String == "read_only" },
                  "conflicting owner/chat/explicit/hard-read-only facts prevent writer override: " + boundary)
        try check(output.admission?.requestClass != .writer, "boundary does not become a writer request class")
    }
    var narrowed = input(writeRequest, chat: false)
    narrowed.ownerScope = .workspaceWrite
    narrowed.taskContract = boundContract(writeRequest, scope: .readOnly)
    let narrowedRows = try B.build(narrowed)
    try check(!narrowedRows.candidates.isEmpty && narrowedRows.candidates.allSatisfy { $0["scope"] as? String == "read_only" } &&
              narrowedRows.admission?.requestClass == .readonlyLookup,
              "a bound read-only contract narrows an otherwise executable writer request")

    // Source-derived regression: the initial frozen quality smoke requested
    // an implementation, but named-file preservation and a future evaluator's
    // sandbox were incorrectly promoted into a global worker no-write rule.
    // This is development regression input, not held-out quality evidence.
    let scopedImplementation = """
    Implement exactly one file window_merge.py in the current workspace. Do not modify AGENTS.md or create other deliverables. Define exactly one top-level function merge_intervals(intervals), with no decorators, annotations, default arguments, imports, top-level executable statements, nested functions, classes, external dependencies, file/network/process operations, or I/O. A module/function docstring is allowed.

    Requirements:
    1. The outer argument must be a list or tuple. Each member must be a list or tuple of exactly two endpoints. Every endpoint must have exact type int; bool is invalid. Any invalid structure/type, or an interval with start > end, must raise ValueError. Validate every interval, including members after an empty interval. Empty outer input returns [].
    2. Intervals represent half-open [start,end) integer ranges. Zero-length intervals are valid but omitted from output.
    3. Return a list of two-integer tuples sorted by start, merging overlapping OR touching intervals. Example: [(5,7),(1,3),(3,5),(9,9)] -> [(1,7)]. Negative and arbitrarily large Python integers are valid. No floating conversion is allowed.
    4. Never modify the outer input or any nested input member. Repeated calls must not retain state.
    5. The output must be idempotent: merge_intervals(merge_intervals(x)) equals merge_intervals(x) for valid x.
    6. Use only pure Python syntax and these builtins: isinstance, type, int, bool, list, tuple, len, sorted, range, enumerate, zip, all, any, min, max, ValueError. List .append() and .sort() are the only permitted attribute calls. Do not access attributes/names beginning with an underscore. Loops, comprehensions, conditionals, assignment, tuple unpacking, slicing, arithmetic, comparisons, and a lambda used as a sorting key are allowed.

    The independent evaluator will parse the source and run the function in a read-only-filesystem, network-denied process sandbox. Its tests are not present in this workspace. Fulfill the requirements, not a guessed test. Reply briefly after writing the file. Do not run another agent or a model, change settings, or do unrelated work.
    """
    let scopedWrites = [
        "Repair report.csv, preserving its format. Do not modify paid.csv, create extra files, access the network or inspect anything outside this workspace.",
        "Fix handbook.md, correcting indentation. Do not modify archive.md, create other files or use the network.",
        scopedImplementation,
        "Implement exactly one file result.py. Do not modify instructions.md or create other deliverables.",
        "Create output.txt. Do not modify config.json.",
        "Write report.md. Never edit settings.yaml and credentials.txt.",
        "Create /tmp/output.txt. Do not modify /tmp/settings.yaml.",
        "Create .env. Do not modify config.yaml.",
        "Create \"output.txt\". Do not modify \"settings.yaml\".",
        "Implement exactly one file `result.py`. Do not modify `config.yaml`. The evaluator will run the function in a read-only sandbox.",
        "Create result.py. The independent evaluator will run the function in a read-only filesystem sandbox.",
        "Create report.json. The external checker will parse the output in a read-only process sandbox.",
        "Create result.py. The test runner will execute the function within a read only sandbox.",
        "Create result.py. Never modify the outer input or nested input members.",
    ]
    for request in scopedWrites {
        try check(ScopeResolution.resolve(request).scope == .workspaceWrite,
                  "named target/other actor restrictions must not revoke implementation: \(request.prefix(180))")
        let output = try B.build(input(request))
        try check(output.candidates.contains { $0["scope"] as? String == "workspace_write" },
                  "implementation must retain writable catalog rows")
        let forced = try B.build(input(request, readOnly: true))
        try check(!forced.candidates.isEmpty && forced.candidates.allSatisfy { $0["scope"] as? String == "read_only" },
                  "hard host read-only still wins")
    }
    // Actual395 prospective smoke scope failure, now a development regression.
    // The original request and failed arm remain frozen; this is not a rerun.
    let boundedSuppliedImplementation = """
    Fix the supplied stock_reconcile.py in this isolated workspace. Modify exactly that file; do not modify AGENTS.md or CLAUDE.md, and do not create other deliverables. Keep exactly one top-level function reconcile_stock(stock, changes), with those two positional parameters and no decorators, annotations or default arguments. A module/function docstring is allowed.

    Contract:
    - stock must have exact type dict. Each key must have exact type str and be nonempty; preserve keys literally (case and whitespace), without stripping or normalization. Each initial count must have exact type int and be >=0; bool and subclasses of int are invalid.
    - changes must have exact type list or tuple. Each member must have exact type list or tuple and exactly two elements: a valid key under the same rule, and a delta of exact type int (bool/subclasses invalid). A new key is allowed. Any invalid input raises ValueError.
    - Aggregate ALL deltas for each key as a transaction. Only FINAL counts must be nonnegative: an intermediate deficit that is later offset is valid. A negative final count raises ValueError. Do not reject a valid transaction merely because its input order has a temporary negative count.
    - Return a NEW ordinary dict containing every original key and every key mentioned by a change, including zero-valued keys and keys with net-zero changes. Preserve arbitrary-size integer arithmetic. No floats/coercion.
    - Never mutate stock, changes, or any nested change member, on success OR failure. Repeated calls share no state.
    - Pure Python only; no imports, nested functions, classes, I/O, network, process operations or external dependencies. Allowed builtins: isinstance,type,int,bool,str,list,tuple,dict,set,len,sorted,range,enumerate,zip,all,any,min,max,sum,ValueError. Permitted attributes/methods: append,add,get,copy,sort,items,keys,values,discard,remove. No underscore-prefixed names or attributes.

    Examples: reconcile_stock({'bolt':1}, [('bolt',-3),('bolt',3)]) returns {'bolt':1}; reconcile_stock({}, [('nut',0)]) returns {'nut':0}.

    Do not inspect parent/sibling evaluation files or invoke another model/agent. Private evaluator tests are not supplied. Briefly report the artifact change; do not claim private evaluator tests ran or passed.
    """
    let suppliedWrites = [
        boundedSuppliedImplementation,
        "Fix the supplied settings.yaml in this isolated workspace. Modify exactly that file; do not modify secrets.env or accounts.json, and do not create other deliverables.",
        "Update the supplied result.py in this isolated workspace. Do not modify AGENTS.md.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file. Do not modify settings.yaml.",
    ]
    for request in suppliedWrites {
        let resolved = ScopeResolution.resolve(request)
        try check(resolved.scope == .workspaceWrite, "closed one-target supplied-file edit preserves writer scope: \(request.prefix(180))")
        try check(resolved.prohibitions.contains { $0.contains("do not modify") },
                  "named file prohibition is retained: \(request.prefix(200)); actual=\(resolved.prohibitions)")
        let output = try B.build(input(request))
        try check(output.candidates.contains { $0["scope"] as? String == "workspace_write" }, "native catalog must expose eligible writers for actual bounded edit")
        let forced = try B.build(input(request, readOnly: true))
        try check(!forced.candidates.isEmpty && forced.candidates.allSatisfy { $0["scope"] as? String == "read_only" }, "hard host read-only always wins over named-file edit")
    }
    for request in [
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify result.py.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify files.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify AGENTS.md. Read-only.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file and settings.yaml; do not modify settings.yaml.",
        "Fix the supplied result.py and settings.yaml in this isolated workspace. Modify exactly that file; do not modify AGENTS.md.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file if allowed; do not modify AGENTS.md.",
        "If approved, fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify AGENTS.md.",
        "Modify exactly that file; do not modify AGENTS.md.",
        "Explain this quoted instruction: \"Fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify AGENTS.md.\"",
        "Fix the supplied result.py in this isolated workspace. Do not modify '/known/workspace/result.py'.",
        "Fix the supplied out/result.py in this isolated workspace. Do not modify 'out/*.py'.",
        "Fix the supplied result.py in this isolated workspace. Modify exactly that file; do not modify AGENTS.md unless necessary.",
        "Fix the supplied ../result.py in this isolated workspace. Do not modify AGENTS.md.",
        "Fix the supplied /tmp/result.py in this isolated workspace. Do not modify AGENTS.md.",
    ] {
        try check(ScopeResolution.resolve(request).scope == .readOnly, "ambiguous/global/conflicting supplied-file restrictions stay read-only: \(request)")
        try check((try B.build(input(request))).candidates.allSatisfy { $0["scope"] as? String == "read_only" }, "denial does not create writer catalog rows")
    }
    // Separate preexisting quoted-span defect, observed while checking the
    // bounded supplied-file repair (the failed diagnostic/log is preserved).
    // Pair delimiters first: a filename's closing delimiter cannot swallow
    // the later prohibition. This does NOT extend the new supplied grammar
    // to infer write authority through quoted operands.
    let observedQuotedFence = "Edit the supplied `config.yaml` in this isolated workspace. Modify exactly that file; do not modify `secrets.env`."
    try check(OwnerIntentText.authorityText(observedQuotedFence) == observedQuotedFence,
              "original failed quoted filename control preserves every intervening clause verbatim")
    try check(ScopeResolution.resolve(observedQuotedFence).prohibitions.contains { $0.contains("secrets.env") },
              "the observed named prohibition cannot disappear")
    for request in [
        "Create `output.txt`. Do not modify `settings.yaml`.",
        "Modify `config.yaml`. Never edit `secrets.env`.",
        "Create \"output.txt\". Do not modify \"settings.yaml\".",
        "Modify “config.yaml”. Never edit “secrets.env”.",
    ] {
        try check(OwnerIntentText.authorityText(request) == request, "quoted filenames and fences remain verbatim")
        let resolved = ScopeResolution.resolve(request)
        try check(resolved.scope == .workspaceWrite && !resolved.prohibitions.isEmpty,
                  "independently supported quoted exact targets retain their actual preservation fence")
    }
    for request in [
        "Explain this instruction: `Create unsafe.py. Do not modify settings.yaml`.",
        "Explain this instruction: \"Create unsafe.py. Do not modify settings.yaml\".",
        "Explain this instruction: “Create unsafe.py. Do not modify settings.yaml”.",
        "If needed later, consider `Modify unsafe.py`; explain only now.",
        "Explain `Create unsafe.py", "Explain \"Create unsafe.py", "Explain “Create unsafe.py",
        "Explain Create unsafe.py”.",
        "Create output.txt. Do not modify `settings.yaml", "Create output.txt. Do not modify \"settings.yaml",
        #"Create output.txt. Do not modify \"settings.yaml\"."#,
        #"Explain \`Create unsafe.py\`."#,
        "Explain ``Create unsafe.py``.",
    ] {
        try check(ScopeResolution.resolve(request).scope == .readOnly,
                  "quoted commands and ambiguous/unmatched delimiters cannot acquire authority: \(request)")
    }
    for request in ["Create output.txt. Do not modify `settings.yaml", "Create output.txt. Do not modify \"settings.yaml"] {
        try check(OwnerIntentText.authorityText(request).contains("Do not modify"), "an unmatched span never silently drops a prohibition")
    }
    let globalReadOnly = [
        "Create result.py. Do not modify files.",
        "Create result.py. Never modify files.",
        "Create result.py. Never edit any files.",
        "Create result.py. No file writes.",
        "Create result.py. The worker must not modify files.",
        "Create result.py. Read-only.",
        "Create result.py. The evaluator will run the function in a read-only sandbox. Do not modify files.",
        "Create result.py. Do not modify settings.yaml. Read only; no changes.",
        "Create result.py. Do not modify result.py.",
        "Create result.py. Do not modify ./result.py.",
        "Create src/../result.py. Do not modify result.py.",
        "Create /tmp/result.py. Do not modify /tmp/./result.py.",
        "Create `result.py`. Do not modify 'result.py'.",
        "Create out/result.py. Do not modify 'out/*.py'.",
        "Create out/result.py. Do not modify 'out/?.py'.",
        "Create out/result.py. Do not modify 'out/[a-z].py'.",
        "Create out/result.py. Do not modify 'out/{result,other}.py'.",
        "Create out/result.py. Never edit 'out/*.py'.",
        "Create out/result.py. Don't edit out/*.py.",
        "Create result.py. Do not modify /known/workspace/result.py.",
        "Create /known/workspace/result.py. Do not modify result.py.",
        "Create result.py. Do not modify /known/workspace.",
        "Create src/result.py. Do not modify /known/workspace/src.",
        "Rename other.txt to result.py. Do not modify result.py.",
        "Move other.txt to result.py. Do not modify result.py.",
        "Create result.py and edit config.yaml. Do not modify config.yaml.",
        "Implement exactly one file result.py, then update config.yaml. Do not modify config.yaml.",
        "Create result.py. Also edit config.yaml. Do not modify config.yaml.",
        "Create /tmp/result.py. Do not modify /tmp/result.py.",
        "Modify Sources/App.swift. Never edit Sources/App.swift.",
        "Create result.py. The evaluator will run the function in a read-only sandbox, but you must make no changes.",
        "Explain the evaluator's read-only sandbox.",
        "Review this source only.\n```\nCreate unsafe.py. The evaluator will run read-only.\n```",
        "Explain the quoted instruction: \"Implement unsafe.py\".",
        "Explain the quoted instruction: 'Create unsafe.py'.",
        "Explain the source fragment: `Create unsafe.py`.",
        "Explain this quoted source:\n'\nCreate unsafe.py.\nThe evaluator will run in a read-only sandbox.\n'",
        "Explain this quoted source:\n\"\nCreate unsafe.py.\nThe evaluator will run in a read-only sandbox.\n\"",
        "Explain this quoted source:\n“\nCreate unsafe.py.\nThe evaluator will run in a read-only sandbox.\n”",
        "Create result.py. Don't modify files; it isn't necessary.",
        "Create result.py. The independent evaluator will run the function in a read-only sandbox. The worker must remain read-only.",
        "Create result.py. The evaluator will run in a read-only sandbox and no changes are allowed.",
        "Create result.py. The evaluator will run in a read-only sandbox and all file writes are prohibited.",
        "Create result.py. The evaluator will run in a read-only sandbox. The worker may not modify files.",
        "Create result.py. The evaluator will run in a read-only sandbox. You cannot edit files.",
        "Create result.py. The evaluator will run in a read-only sandbox. The worker is forbidden to modify files.",
        "The evaluator will run in a read-only sandbox.\n```\nImplement unsafe.py\n```",
    ]
    for request in globalReadOnly {
        try check(ScopeResolution.resolve(request).scope == .readOnly,
                  "real no-write, same-target contradiction and quoted source stay read-only: \(request)")
        try check((try B.build(input(request))).candidates.allSatisfy { $0["scope"] as? String == "read_only" },
                  "no write rows for real read-only request")
    }
    let preserved = ScopeResolution.resolve(scopedImplementation)
    try check(preserved.prohibitions.contains { $0.contains("agents.md") }, "named prohibition is preserved")
    try check(preserved.prohibitions.contains { $0.contains("independent evaluator") }, "actor-bound restriction is preserved")

    // ---- Ordering and id/byte stability against the former builder ------
    let base = try B.build(input())
    try check(base.candidates.contains { $0["model"] as? String == "gpt-6-sol" && $0["effort"] as? String == "ultra" },
              "ordinary Auto retains signed native-supported ultra for its reference without forcing cheap tiers")
    try check(tuples(base) == [
        // Anthropic first: 0.8 remaining with 4h to reset outscores Codex's 0.6 over 48h.
        // All signed native-supported efforts, including ultra, are retained. Within a pool
        // the strongest provider-stated tier leads (build 378): frontier fable,
        // then workhorse opus, then efficient sonnet, whatever the native order.
        "claude/fable/low/read_only", "claude/fable/low/workspace_write",
        "claude/fable/xhigh/read_only", "claude/fable/xhigh/workspace_write",
        "claude/fable/max/read_only", "claude/fable/max/workspace_write",
        "claude/claude-opus-5-5/xhigh/read_only", "claude/claude-opus-5-5/xhigh/workspace_write",
        "claude/claude-opus-5-5/max/read_only", "claude/claude-opus-5-5/max/workspace_write",
        "claude/sonnet/medium/read_only", "claude/sonnet/medium/workspace_write",
        // Codex models here are the legacy gpt-6-sol (workhorse) and gpt-5.6-luna
        // (fast), tiered at their lines since stage 6 (G6-T, 2026-11-22): the tier,
        // then native priority, not action name, orders them.
        "codex/gpt-6-sol/low/read_only", "codex/gpt-6-sol/low/workspace_write",
        "codex/gpt-6-sol/medium/read_only", "codex/gpt-6-sol/medium/workspace_write",
        "codex/gpt-6-sol/ultra/read_only", "codex/gpt-6-sol/ultra/workspace_write",
        "codex/gpt-5.6-luna/low/read_only", "codex/gpt-5.6-luna/low/workspace_write",
        "codex/gpt-5.6-luna/max/read_only", "codex/gpt-5.6-luna/max/workspace_write",
    ], "pool, native model preference, surface, effort, scope order: \(tuples(base))")
    try check(base.pools.map(\.pool) == ["anthropic_shared", "openai_codex"] &&
              base.pools[0].score.map { abs($0 - 0.2) < 1e-9 } == true &&
              base.pools[1].score.map { abs($0 - 0.0125) < 1e-9 } == true, "pool score = share x remaining / hours")
    try check(reasons(base) == ["claude:model_unavailable:1", "codex:reference_unavailable:1"],
              "per-provider exclusions; ultra is admitted; a pool with no frontier model says so: \(reasons(base))")
    // A writer's stale chat hint no longer creates tool-free rows. The
    // remaining native rows keep the former identity and exact field bytes.
    let legacy = legacyRows(input(), chatRefused: true)
    let legacyComparable = try Set(legacy.filter { $0["surface"] as? String != "gpt-chat" }.map(rowBytes))
    try check(try Set(base.candidates.map { row -> Data in var old = row; old.removeValue(forKey: "quota_evidence"); return try rowBytes(old) }) == legacyComparable && legacyComparable.count == base.candidates.count,
              "every row keeps the former id hash tuple and exact field bytes")
    try check(legacyRows(input(), chatRefused: false).contains { $0["surface"] as? String == "gpt-chat" } &&
              !base.candidates.contains { ["gpt-chat", "chatgpt"].contains($0["surface"] as? String ?? "") },
              "the former builder emitted gpt-chat; the new one never does")
    try check(try tuples(B.build(input())) == tuples(base), "same inputs, same order")
    let data = try B.catalogData(base, taskID: "task-fixture", requestSHA256: C.digest(Data(writeRequest.utf8)))
    let decoded = try C.decodeCatalog(data)
    try check(decoded.candidates.map(\.id) == base.candidates.map { $0["id"] as! String } && decoded.exclusions?.count == 2,
              "builder bytes decode through the strict contract with exclusions")
    // Build 378: the provider-stated tier of every tiered model offered; a
    // model with no tier is left out (stage 6: gpt-6-sol and gpt-5.6-luna have their lines' tiers).
    try check(decoded.modelTiers == ["fable": "frontier", "claude-opus-5-5": "workhorse", "sonnet": "efficient",
                                     "gpt-6-sol": "workhorse", "gpt-5.6-luna": "fast"] &&
              base.modelTiers == decoded.modelTiers, "model_tiers names the tier of each tiered model offered")
    try check(decoded.routingIntent == nil && !String(decoding: data, as: UTF8.self).contains("routing_intent"),
              "a catalog without an explicit owner constraint carries no routing_intent")

    // ---- Provider-stated model tiers (build 378) ----------------------------
    let observedTiers: [(String, ModelTier)] = [("gpt-6-astra", .frontier), ("gpt-6.1-sol", .workhorse),
        ("gpt-6-luna", .fast), ("claude-fable-5-1", .frontier), ("fable", .frontier), ("opus", .workhorse),
        ("claude-opus-5-5", .workhorse), ("sonnet", .efficient), ("claude-sonnet-5-5", .efficient), ("haiku", .fast),
        ("claude-haiku-4-5-20251001", .fast),
        // stage 6 (G6-T, 2026-11-22): the legacy models that passed, at their lines' tiers
        ("gpt-6-sol", .workhorse), ("gpt-5.6-sol", .workhorse), ("gpt-5.6-luna", .fast),
        // stage 6b (G6-T, 2026-11-23): Fable 5, the one Claude legacy model that passed
        ("claude-fable-5", .frontier)]
    try check(observedTiers.allSatisfy { ModelTiers.tier(of: $0.0) == $0.1 } && ModelTiers.table.count == observedTiers.count,
              "every observed alias and resolved ID has its provider-stated tier, and nothing else is listed")
    // Owner order 2026-11-16: gpt-6.1-terra (efficient by OpenAI's wording) is held untiered, never
    // tier-routed; stage 3a (2026-11-17) keeps it untiered until stage 3b decides its tier.
    try check(["gpt-5.6-terra", "gpt-5.5", "gpt-5.4-mini", "gpt-5.3-codex-spark",
               "gpt-daybreak-blue-latest", "gpt-6.1-terra", "gpt-6-astra-mini", "claude-opus-5", "fable-6", "", "[1m]"]
                .allSatisfy { ModelTiers.tier(of: $0) == nil } &&
              ModelTiers.tier(of: "claude-fable-5-1[1m]") == .frontier && ModelTiers.rank("fable") == 0 &&
              ModelTiers.rank("gpt-6.1-sol") == 1 && ModelTiers.rank("sonnet") == 2 && ModelTiers.rank("gpt-6-luna") == 3 &&
              ModelTiers.rank("gpt-6-sol") == 1 && ModelTiers.rank("gpt-5.6-sol") == 1 && ModelTiers.rank("gpt-5.6-luna") == 3 &&
              ModelTiers.rank("gpt-5.6-terra") == 4 && ModelTiers.rank("gpt-6.1-terra") == 4 &&
              ModelTiers.classification(of: "gpt-6.1-terra") == .knownUntiered,
              "older, specialized and unknown models have no tier; a native context suffix keeps its model's tier")
    var withoutTiers = decoded; withoutTiers.modelTiers = nil
    try check(!String(decoding: try C.encode(withoutTiers), as: UTF8.self).contains("model_tiers") &&
              (try C.decodeCatalog(C.encode(withoutTiers))) == withoutTiers && (try C.decodeCatalog(C.encode(decoded))) == decoded,
              "model_tiers is optional: an older catalog decodes unchanged and a tiered one roundtrips")
    for bad in [["fable": "flagship"], ["gpt-9": "fast"], ["": "fast"], ["fable": "Frontier"]] {
        var invalid = decoded; invalid.modelTiers = bad
        do { _ = try C.decodeCatalog(C.encode(invalid)); try check(false, "invalid model_tiers accepted: \(bad)") }
        catch { checks += 1 }
    }
    var numericTier = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    numericTier["model_tiers"] = ["fable": 1]
    do { _ = try C.decodeCatalog(JSONSerialization.data(withJSONObject: numericTier)); try check(false, "numeric tier accepted") }
    catch { checks += 1 }

    // ---- Quota freshness never produces a contract-invalid catalog --------
    // Build 376 regression: the host captured `now` before probing, so a quota
    // observed during the call looked like it came from the future; every Codex
    // row then carried an observed time without a validity window and the whole
    // catalog failed decode (invalidObservation). Unknown quota is all-null.
    for (label, observedAt) in [("observed after now", now.addingTimeInterval(3)),
                                ("older than the freshness window", now.addingTimeInterval(-3_600))] {
        var unfresh = input()
        unfresh.codexQuota = .init(accountID: "acct-codex", observedAt: observedAt, source: .codexNative,
            windows: [.init(bucket: "primary", usedPercent: 10, resetsAt: now.addingTimeInterval(48 * 3600))])
        let out = try B.build(unfresh)
        let bytes = try B.catalogData(out, taskID: "task-fixture", requestSHA256: C.digest(Data(writeRequest.utf8)))
        let codexRows = try C.decodeCatalog(bytes).candidates.filter { $0.exactConfig.quotaPool == .openAICodex }
        if observedAt < now {
            try check(codexRows.isEmpty && out.exclusions.contains { $0.provider == "codex" && $0.reason == "quota_evidence_expired" },
                      "expired quota is accounted for without candidate rows")
        } else {
            try check(!codexRows.isEmpty && codexRows.allSatisfy {
                $0.quotaRemainingFraction == nil && $0.quotaObservedAtMS == nil && $0.quotaValidUntilMS == nil
            }, "quota \(label): Codex rows decode with all-null (unknown) quota")
        }
    }
    var foreign = input()
    foreign.codexQuota = quota("another-account", used: 10, resetIn: 48)
    try check(try C.decodeCatalog(B.catalogData(B.build(foreign), taskID: "task-fixture",
        requestSHA256: C.digest(Data(writeRequest.utf8)))).candidates
        .filter { $0.exactConfig.quotaPool == .openAICodex }.allSatisfy { $0.quotaObservedAtMS == nil },
        "another account's quota is not evidence for this account")

    // Claude lists one native row under several names (alias and resolved
    // ID), each with its own configured efforts. Every name shares the row's
    // rank, so its rows sit together ahead of a less-preferred model and the
    // resolver compares their efforts as one model.
    var aliases = input("Explain the login function", chat: false, readOnly: true)
    aliases.profiles = [.init(action: "s_alias_medium", provider: "claude", model: "sonnet", effort: "medium"),
        .init(action: "s_full_low", provider: "claude", model: "claude-sonnet-5-5", effort: "low"),
        .init(action: "s_full_xhigh", provider: "claude", model: "claude-sonnet-5-5", effort: "xhigh"),
        .init(action: "t_fable_low", provider: "claude", model: "fable", effort: "low"),
        .init(action: "t_fable_xhigh", provider: "claude", model: "fable", effort: "xhigh")]
    aliases.claudeModels = [.init(model: "sonnet", supportedEfforts: ["medium"], nativeRank: 0),
        .init(model: "fable", supportedEfforts: ["low", "xhigh"], nativeRank: 1),
        .init(model: "claude-sonnet-5-5", supportedEfforts: ["low", "xhigh"], nativeRank: 0)]
    try check(tuples(try B.build(aliases)) == ["claude/fable/low/read_only", "claude/fable/xhigh/read_only",
        "claude/claude-sonnet-5-5/low/read_only", "claude/claude-sonnet-5-5/xhigh/read_only", "claude/sonnet/medium/read_only"],
              "frontier first; names of one native row share its rank: \(tuples(try B.build(aliases)))")
    aliases.claudeModels = aliases.claudeModels.map { .init(model: $0.model, supportedEfforts: $0.supportedEfforts) }
    try check(tuples(try B.build(aliases)).last == "claude/claude-sonnet-5-5/xhigh/read_only",
              "without an observed native row the list position is the rank")
    // Within one native row the name with the highest reference effort comes
    // first, whatever its spelling: the host takes a pool's first model as its
    // reference, so the alias configured at max is never hidden behind the
    // resolved ID configured only up to xhigh.
    var opusNames = input("Explain the login function", chat: false, readOnly: true)
    opusNames.profiles = [.init(action: "o_full_xhigh", provider: "claude", model: "claude-opus-5-5", effort: "xhigh"),
        .init(action: "o_alias_max", provider: "claude", model: "opus", effort: "max"),
        .init(action: "p_sonnet_max", provider: "claude", model: "sonnet", effort: "max")]
    opusNames.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["xhigh", "max"], nativeRank: 0),
        .init(model: "opus", supportedEfforts: ["xhigh", "max"], nativeRank: 0),
        .init(model: "sonnet", supportedEfforts: ["max"], nativeRank: 1)]
    let opusOut = try B.build(opusNames)
    try check(tuples(opusOut) == ["claude/opus/max/read_only", "claude/claude-opus-5-5/xhigh/read_only",
        "claude/sonnet/max/read_only"], "the name carrying the reference effort leads its native row: \(tuples(opusOut))")

    // Unknown or stale quota goes last, with the reset noted as unknown.
    var stale = input(); stale.claudeQuota = nil
    let staleOut = try B.build(stale)
    try check(staleOut.pools.map(\.pool) == ["openai_codex", "anthropic_shared"] && staleOut.pools[1].score == nil
              && staleOut.pools[1].resetUnknown && staleOut.pools[1].hoursToReset == 168,
              "an unknown-quota pool stays as evidence but ranks last")
    try check(staleOut.candidates.contains { $0["quota_remaining_fraction"] is NSNull }, "unknown quota stays null, never 1")
    var unknownReset = input(); unknownReset.codexQuota = quota("acct-codex", used: 0, resetIn: nil)
    unknownReset.claudeQuota = quota("acct-claude", used: 99, resetIn: 1)
    let resetOut = try B.build(unknownReset)
    try check(resetOut.pools.first { $0.pool == "openai_codex" }?.resetUnknown == true &&
              resetOut.pools.first { $0.pool == "openai_codex" }?.hoursToReset == 168, "unknown reset uses 168h and is recorded")
    // A model-scoped window: the pool is scored by its first model in
    // catalog order, its frontier reference (fable), not by the model with
    // the most quota left (sonnet, first in Claude's own inventory).
    var scopedWindow = input()
    scopedWindow.codexQuota = quota("acct-codex", used: 40, resetIn: 100)
    scopedWindow.claudeQuota = .init(accountID: "acct-claude", observedAt: now.addingTimeInterval(-5), source: .claudeNative,
        windows: [.init(bucket: "weekly", usedPercent: 15, resetsAt: now.addingTimeInterval(100 * 3600)),
                  .init(bucket: "weekly_model", usedPercent: 97, resetsAt: now.addingTimeInterval(100 * 3600), model: "fable")])
    let scopedOut = try B.build(scopedWindow)
    try check(scopedOut.pools.map(\.pool) == ["openai_codex", "anthropic_shared"] &&
              scopedOut.pools[1].remainingFraction.map { abs($0 - 0.03) < 1e-9 } == true,
              "a nearly exhausted first-preference model ranks its pool by that model: \(scopedOut.pools)")
    try check(tuples(scopedOut).first == "codex/gpt-6-sol/low/read_only", "the pool with room for its first model leads")
    var tie = input(); tie.codexQuota = quota("acct-codex", used: 20, resetIn: 4)
    try check(try B.build(tie).pools.first?.pool == "openai_codex", "an exact score tie prefers openai_codex")
    var exhausted = input(); exhausted.codexQuota = quota("acct-codex", used: 100, resetIn: 2)
    let exhaustedOut = try B.build(exhausted)
    try check(!exhaustedOut.candidates.contains { $0["quota_pool"] as? String == "openai_codex" } &&
              reasons(exhaustedOut).contains("codex:quota_zero:5"), "a zero-remaining pool is excluded and counted")

    // ---- Tier reference per pool (build 378) ------------------------------
    // A pool's REFERENCE is its frontier-tier model at the highest known
    // native-supported effort, never the first model of the native list (Codex lists the
    // gpt-6.1-sol workhorse first, Claude its opus default). Lower tiers stay
    // for trivial and standard work; a pool whose frontier model cannot run
    // now keeps them, records reference_unavailable and serves no deep work.
    // Each case runs the real JS resolver on the builder's exact catalog
    // bytes: "pool/model/effort/route_kind[>escalation reference model]".
    func referenceInput(_ request: String = "Explain the login function", preference: String = "auto") -> B.Input {
        var value = input(request, preference: preference, chat: false, readOnly: true)
        value.profiles = [
            .init(action: "r_fable_low", provider: "claude", model: "claude-fable-5-1", effort: "low"),
            .init(action: "r_fable_xhigh", provider: "claude", model: "claude-fable-5-1", effort: "xhigh"),
            .init(action: "r_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
            .init(action: "s_opus_low", provider: "claude", model: "claude-opus-5-5", effort: "low"),
            .init(action: "s_opus_max", provider: "claude", model: "claude-opus-5-5", effort: "max"),
            .init(action: "t_sonnet_low", provider: "claude", model: "claude-sonnet-5-5", effort: "low"),
            .init(action: "t_sonnet_alias_medium", provider: "claude", model: "sonnet", effort: "medium"),
            .init(action: "x_astra_medium", provider: "codex", model: "gpt-6-astra", effort: "medium"),
            .init(action: "x_astra_max", provider: "codex", model: "gpt-6-astra", effort: "max"),
            .init(action: "y_sol_medium", provider: "codex", model: "gpt-6.1-sol", effort: "medium"),
            .init(action: "y_sol_max", provider: "codex", model: "gpt-6.1-sol", effort: "max"),
            .init(action: "z_luna_low", provider: "codex", model: "gpt-6-luna", effort: "low"),
            .init(action: "z_previous_sol_max", provider: "codex", model: "gpt-6-sol", effort: "max")]
        // Native order lists the defaults first: opus, then sonnet, then fable.
        value.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["low", "xhigh", "max"], nativeRank: 0),
            .init(model: "claude-sonnet-5-5", supportedEfforts: ["low", "xhigh", "max"], nativeRank: 1),
            .init(model: "sonnet", supportedEfforts: ["medium"], nativeRank: 1),
            .init(model: "claude-fable-5-1", supportedEfforts: ["low", "xhigh", "max"], nativeRank: 2)]
        value.codexModels = [.init(slug: "gpt-6.1-sol", supportedEfforts: ["low", "medium", "max"], priority: 0),
            .init(slug: "gpt-6-astra", supportedEfforts: ["medium", "max"], priority: 1),
            .init(slug: "gpt-6-luna", supportedEfforts: ["low", "max"], priority: 2),
            .init(slug: "gpt-6-sol", supportedEfforts: ["max"], priority: 3)]
        value.claudeQuota = claudeWindows(fableUsed: nil)
        value.codexQuota = quota("acct-codex", used: 40, resetIn: 48)
        return value
    }
    func claudeWindows(fableUsed: Double?) -> BackendHealth.QuotaSnapshot {
        .init(accountID: "acct-claude", observedAt: now.addingTimeInterval(-5), source: .claudeNative,
              windows: [.init(bucket: "weekly", usedPercent: 15, resetsAt: now.addingTimeInterval(4 * 3600))] +
                (fableUsed.map { [.init(bucket: "weekly_model", usedPercent: $0, resetsAt: now.addingTimeInterval(4 * 3600),
                                       model: "claude-fable-5-1")] } ?? []))
    }
    func route(_ output: B.Output, _ admission: String = "reference") throws -> String {
        try javascriptRoute(B.catalogData(output, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))),
                            admission: admission, now: now)
    }
    // [a certified read-only descent, the uncertified reference] (R0).
    func routes(_ output: B.Output) throws -> [String] { try ["certified", "reference"].map { try route(output, $0) } }
    let referenceBase = try B.build(referenceInput())
    try check(tuples(referenceBase).first == "claude/claude-fable-5-1/low/read_only" && referenceBase.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty &&
              tuples(referenceBase).first(where: { $0.hasPrefix("codex") }) == "codex/gpt-6-astra/medium/read_only" &&
              referenceBase.modelTiers == ["claude-fable-5-1": "frontier", "claude-opus-5-5": "workhorse",
                  "claude-sonnet-5-5": "efficient", "sonnet": "efficient", "gpt-6-astra": "frontier",
                  "gpt-6.1-sol": "workhorse", "gpt-6-luna": "fast", "gpt-6-sol": "workhorse"],
              "the frontier model leads each pool; the previous-generation sol has its line's tier (stage 6 G6-T): \(tuples(referenceBase))")
    try check(try routes(referenceBase) == ["anthropic_shared/claude-sonnet-5-5/low/route_tier>claude-fable-5-1",
        "anthropic_shared/claude-fable-5-1/max/route_reference"],
              "a certified descent takes the cheapest certified tier, every other node the frontier reference, never opus at max: \((try? routes(referenceBase)) ?? [])")

    // ---- K14: an unclassified offered model is isolated, never a hold -------
    // `ModelTiers.classification`: the tier table -> tiered, `knownUntiered`
    // (previous generations, the specialized cyber model) -> known untiered,
    // anything else -> unclassified. In Auto the builder records the
    // informational `unclassified_model` (distinct offered models per pool)
    // and changes nothing else; the real JS resolver binds exactly what it
    // bound without the model, which is never a reference, descent or target.
    for (model, tier) in ModelTiers.table {
        try check(ModelTiers.classification(of: model) == .tiered(tier), "tiered model classified: \(model)")
    }
    try check(ModelTiers.classification(of: "claude-fable-5-1[1m]") == .tiered(.frontier), "native suffix keeps the tier")
    for model in ModelTiers.knownUntiered.sorted() + ["gpt-5.6-terra[1m]"] {
        try check(ModelTiers.classification(of: model) == .knownUntiered && ModelTiers.tier(of: model) == nil,
                  "known untiered model has no tier: \(model)")
    }
    // stage 6b (2026-11-23): claude-opus-5 joined `knownUntiered` (the Claude legacy lineup), so an
    // older Opus no plan lists stands in for it here.
    for model in ["gpt-6-astra-mini", "claude-opus-4-1", "fable-6", "gpt-7-astra"] {
        try check(ModelTiers.classification(of: model) == .unclassified && ModelTiers.tier(of: model) == nil,
                  "a model in neither table is unclassified: \(model)")
    }
    try check(ModelTiers.knownUntiered.isDisjoint(with: ModelTiers.table.keys) && ModelTiers.knownUntiered.count == 21 &&
              ModelTiers.table.count == 15,
              "the known untiered set and the tier table are disjoint (2026-11-16: gpt-6.1-terra known untiered; stage 3a 2026-11-17: + gpt-6.2-astra, gpt-6.2-sol, claude-fable-5-2, claude-haiku-5-5; stage 6 2026-11-22: + the claude-mythos-5, -5-1, -5-2 guard, and G6-T moved gpt-6-sol, gpt-5.6-sol and gpt-5.6-luna to the table; stage 6b: + the seven Claude legacy models, knownUntiered first, then G6-T moved claude-fable-5 to the table; release 8r 2026-12-11: + gpt-6.3-astra)")
    func offering(_ base: B.Input, _ provider: String, _ model: String, _ efforts: [String], rank: Int) -> B.Input {
        var value = base
        for effort in efforts {
            value.profiles.append(.init(action: "k14_\(model)_\(effort)", provider: provider, model: model, effort: effort))
        }
        if provider == "codex" { value.codexModels.append(.init(slug: model, supportedEfforts: efforts, priority: rank)) }
        else { value.claudeModels.append(.init(model: model, supportedEfforts: efforts, nativeRank: rank)) }
        return value
    }
    func k14Catalog(_ output: B.Output) throws -> C.Catalog {
        try C.decodeCatalog(B.catalogData(output, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))))
    }
    let baseRoutes = try routes(referenceBase)
    // S2: a new frontier-looking model, listed natively before every model.
    let newFrontier = try B.build(offering(referenceInput(), "codex", "gpt-7-astra", ["medium", "max"], rank: -1))
    let newFrontierCodex = newFrontier.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }
        .map { $0["model"] as! String }
    let newFrontierRoutes = try routes(newFrontier)
    try check(reasons(newFrontier) == ["codex:unclassified_model:1"] && newFrontier.modelTiers == referenceBase.modelTiers &&
              newFrontierRoutes == baseRoutes &&
              (newFrontierCodex.lastIndex { ModelTiers.tier(of: $0) != nil } ?? Int.max) <
                (newFrontierCodex.firstIndex(of: "gpt-7-astra") ?? -1) &&
              (try k14Catalog(newFrontier)).exclusions == [.init(provider: "codex", reason: "unclassified_model", count: 1)],
              "an unclassified new frontier-looking model sorts after every tiered row and changes no route: \(reasons(newFrontier)) \(newFrontierRoutes)")
    // S3: a new non-frontier model; S4: one in the other pool.
    let newMini = try B.build(offering(referenceInput(), "codex", "gpt-6-nova-mini", ["low"], rank: 5))
    let newMiniRoutes = try routes(newMini)
    try check(reasons(newMini) == ["codex:unclassified_model:1"] && newMiniRoutes == baseRoutes,
              "an unclassified non-frontier model is only reported: \(reasons(newMini)) \(newMiniRoutes)")
    let newClaude = try B.build(offering(referenceInput(), "claude", "claude-fable-6", ["low", "max"], rank: 3))
    let newClaudeRoutes = try routes(newClaude)
    try check(reasons(newClaude) == ["claude:unclassified_model:1"] && newClaudeRoutes == baseRoutes &&
              newClaude.modelTiers == referenceBase.modelTiers,
              "an unclassified model in the other pool is only reported: \(reasons(newClaude)) \(newClaudeRoutes)")
    let twoNew = try B.build(offering(offering(referenceInput(), "codex", "gpt-7-astra", ["max"], rank: -1),
                                      "codex", "gpt-6-nova-mini", ["low"], rank: 5))
    try check(reasons(twoNew) == ["codex:unclassified_model:2"], "the count is distinct offered models: \(reasons(twoNew))")
    // S5: the unconfirmed model replaces the old frontier: the existing
    // reference_unavailable hold of that pool applies; the other pool serves.
    var replaced = referenceInput()
    replaced.profiles.removeAll { $0.model == "gpt-6-astra" }; replaced.codexModels.removeAll { $0.slug == "gpt-6-astra" }
    replaced = offering(replaced, "codex", "gpt-7-astra", ["medium", "max"], rank: 1)
    let replacedOut = try B.build(replaced)
    let replacedRoutes = try routes(replacedOut)
    try check(reasons(replacedOut) == ["codex:reference_unavailable:1", "codex:unclassified_model:1"] &&
              replacedRoutes[1] == "anthropic_shared/claude-fable-5-1/max/route_reference" &&
              !replacedRoutes.contains { $0.contains("gpt-7-astra") },
              "an unconfirmed frontier never stands in for the absent one: \(reasons(replacedOut)) \(replacedRoutes)")
    var noFrontier = replaced
    noFrontier.profiles.removeAll { $0.model == "claude-fable-5-1" }; noFrontier.claudeModels.removeAll { $0.model == "claude-fable-5-1" }
    let noFrontierRoutes = try routes(B.build(noFrontier))
    try check(noFrontierRoutes.allSatisfy { $0.hasPrefix("error:no_dispatchable_candidate") },
              "with no classified frontier anywhere nothing binds, never the unclassified model: \(noFrontierRoutes)")
    // S6: the owner's own words name their route; no informational reason.
    var explicitNew = offering(referenceInput(), "codex", "gpt-7-astra", ["medium", "max"], rank: -1)
    explicitNew.explicitRouteSurfaces = ["codex"]
    let familyNew = offering(referenceInput("astra로 돌려"), "codex", "gpt-7-astra", ["medium", "max"], rank: -1)
    var exactNew = offering(referenceInput("use gpt-7-astra reasoning:max"), "codex", "gpt-7-astra", ["medium", "max"], rank: -1)
    exactNew.routingIntentPolicyVersion = C.RoutingIntentV2.version; exactNew.enableRoutingIntentV2 = true
    let exactOut = try B.build(exactNew)
    try check(B.intent(familyNew).modelFamily == "astra" && exactOut.intentV2?.exactModel == "gpt-7-astra" &&
              [try B.build(explicitNew), try B.build(familyNew), exactOut].allSatisfy { output in
                  !reasons(output).contains { $0.contains("unclassified_model") } },
              "an explicit route test, a family word or an exact model emits no unclassified_model")
    let exactRoute = try route(exactOut)
    try check(exactRoute.hasPrefix("openai_codex/gpt-7-astra/max/"), "the owner's exact model binds as named: \(exactRoute)")
    // S7: the contract accepts the informational reason only beside an offered
    // tier-less row of its provider on a tiered catalog; it never explains an
    // empty catalog.
    let flaggedCatalog = try k14Catalog(newFrontier)
    try check((try C.decodeCatalog(C.encode(flaggedCatalog))) == flaggedCatalog, "a flagged catalog round-trips")
    var noTiers = flaggedCatalog; noTiers.modelTiers = nil
    var otherProvider = flaggedCatalog; otherProvider.exclusions = [.init(provider: "claude", reason: "unclassified_model", count: 1)]
    var allTiered = flaggedCatalog; allTiered.candidates.removeAll { ModelTiers.tier(of: $0.model) == nil }
    allTiered.quotaScores = allTiered.quotaScores?.filter { model, _ in allTiered.candidates.contains { $0.model == model } }
    allTiered.nativeReferenceEfforts = allTiered.nativeReferenceEfforts?.mapValues { $0.filter { model, _ in
        allTiered.candidates.contains { $0.model == model } } }
    let emptyAlone = C.Catalog(taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)), candidates: [],
        exclusions: [.init(provider: "codex", reason: "unclassified_model", count: 1)], modelTiers: [:])
    let emptyBeside = C.Catalog(taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)), candidates: [],
        exclusions: [.init(provider: "codex", reason: "quota_zero", count: 1), .init(provider: "codex", reason: "unclassified_model", count: 1)])
    for (label, invalid) in [("without model_tiers", noTiers), ("for a provider with no tier-less row", otherProvider),
                             ("when every offered row is tiered", allTiered), ("alone on an empty catalog", emptyAlone),
                             ("beside a real reason on an empty catalog", emptyBeside)] {
        do { _ = try C.decodeCatalog(C.encode(invalid)); try check(false, "unclassified_model accepted \(label)") } catch { checks += 1 }
    }
    let emptyExplained = C.Catalog(taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)), candidates: [],
        exclusions: [.init(provider: "codex", reason: "quota_zero", count: 1)])
    try check((try C.decodeCatalog(C.encode(emptyExplained))) == emptyExplained, "a real reason still explains an empty catalog")

    // ---- Stage 3a (2026-11-17): signed, priced, untiered, run when named ---
    // Lead decision D-C held gpt-6.1-terra out of every catalog until the
    // route core authorized its cx_61terra_* tuples; the core does since
    // policy bundle v68, so stage 3a empties `pendingRouteCore`. Terra and the
    // new signed models (gpt-6.2-astra, gpt-6.2-sol; claude-fable-5-2 and
    // claude-haiku-5-5, which the shipped Claude CLI does not list) stay KNOWN
    // untiered until stage 3b: their rows are offered as untiered rows, the
    // automatic law never chooses them (never a reference, descent or
    // escalation target: every Auto route equals the catalog without them),
    // no catalog flags them `unclassified_model`, and a request that names
    // the model binds it.
    try check(ModelTiers.pendingRouteCore.isEmpty && !ModelTiers.isPendingRouteCore("gpt-6.1-terra") &&
              !ModelTiers.isPendingRouteCore("gpt-6.1-terra[1m]") && !ModelTiers.isPendingRouteCore("gpt-6.2-astra"),
              "3a: no model is pending route core")
    // Release 8r (2026-12-11, 8R-L1): gpt-6.3-astra joins them, named-only like gpt-6.2-astra (an interim state).
    for model in ["gpt-6.1-terra", "gpt-6.2-astra", "gpt-6.2-sol", "claude-fable-5-2", "claude-haiku-5-5", "gpt-6.2-astra[1m]",
                  "gpt-6.3-astra", "gpt-6.3-astra[1m]"] {
        try check(ModelTiers.classification(of: model) == .knownUntiered && ModelTiers.tier(of: model) == nil &&
                  ModelTiers.rank(model) == ModelTier.allCases.count,
                  "3a: \(model) is known untiered, never tier-routed")
    }
    let terraEfforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
    func withTerra(_ base: B.Input, olderNative: Bool = true) -> B.Input {
        let value = offering(base, "codex", "gpt-6.1-terra", terraEfforts, rank: 2)
        return olderNative ? offering(value, "codex", "gpt-5.6-terra", terraEfforts, rank: 8) : value
    }
    func offers(_ output: B.Output, _ model: String) -> Bool { output.candidates.contains { $0["model"] as? String == model } }
    func untieredOffer(_ output: B.Output, _ model: String) -> Bool {
        offers(output, model) && output.modelTiers[model] == nil &&
            !reasons(output).contains { $0.contains("unclassified_model") || $0.contains("model_unavailable") }
    }
    // Auto: the Terra rows are offered untiered and every route equals the
    // catalog without them (as before they shipped).
    let autoTerra = try B.build(withTerra(referenceInput()))
    let autoNoTerra = try B.build(offering(referenceInput(), "codex", "gpt-5.6-terra", terraEfforts, rank: 8))
    let autoTerraRoutes = try routes(autoTerra)
    try check(untieredOffer(autoTerra, "gpt-6.1-terra") && autoTerra.modelTiers == autoNoTerra.modelTiers &&
              autoTerraRoutes == (try routes(autoNoTerra)) && autoTerraRoutes == baseRoutes &&
              !autoTerraRoutes.contains { $0.contains("terra") },
              "3a: an Auto catalog offers gpt-6.1-terra untiered and binds exactly what it bound without it: \(reasons(autoTerra)) \(autoTerraRoutes)")
    // The Codex 0.169.0 lineup (identity-free inventory, stage3-20261117):
    // native priority 6.2 Sol, 6.2 Astra, 6.1 Terra, then 6.1 Sol and 6 Astra.
    // The new models lead the native order and still change no Auto route:
    // the reference stays gpt-6-astra, no 6.2 row is ever bound, nothing is
    // flagged.
    func lineupInput(_ request: String = "Explain the login function") -> B.Input {
        let codex = offering(offering(withTerra(referenceInput(request), olderNative: false), "codex", "gpt-6.2-sol", terraEfforts,
                                      rank: -2), "codex", "gpt-6.2-astra", terraEfforts, rank: -1)
        return offering(offering(codex, "claude", "claude-fable-5-2", ["low", "medium", "high", "xhigh", "max"], rank: -1),
                        "claude", "claude-haiku-5-5", ["low", "medium", "high", "xhigh", "max"], rank: 4)
    }
    let lineup = lineupInput()
    let lineupOut = try B.build(lineup)
    let lineupRoutes = try routes(lineupOut)
    try check(["gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra", "claude-fable-5-2", "claude-haiku-5-5"].allSatisfy {
                  untieredOffer(lineupOut, $0) } &&
              reasons(lineupOut).isEmpty && lineupOut.modelTiers == referenceBase.modelTiers && lineupRoutes == baseRoutes &&
              !lineupRoutes.contains { $0.contains("6.2") || $0.contains("fable-5-2") || $0.contains("haiku-5-5") || $0.contains("terra") },
              "3a: the 0.169.0 lineup leads the native order, is offered untiered, flags nothing and changes no Auto route: \(reasons(lineupOut)) \(lineupRoutes)")
    let lineupCodex = lineupOut.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.map { $0["model"] as! String }
    try check((lineupCodex.lastIndex { ModelTiers.tier(of: $0) != nil } ?? Int.max) <
                (lineupCodex.firstIndex { ModelTiers.tier(of: $0) == nil } ?? -1),
              "3a: every untiered row sorts after every tiered row of its pool: \(lineupCodex)")
    // Under every reference-free admission too: a certified descent never
    // descends to, and never escalates to, an untiered row.
    for admission in ["certified", "reference"] {
        let bound = try route(lineupOut, admission)
        try check(!bound.contains("6.2") && !bound.contains("terra") && !bound.contains("fable-5-2") && !bound.contains("haiku-5-5"),
                  "3a: \(admission) admission binds no untiered row, as descent or escalation: \(bound)")
    }
    // An explicit route test keeps its surface; its tier choice skips the
    // untiered rows.
    var routeTest = lineup; routeTest.explicitRouteSurfaces = ["codex", "claude"]
    let routeTestOut = try B.build(routeTest)
    try check(offers(routeTestOut, "gpt-6.1-terra") && offers(routeTestOut, "gpt-6.2-astra") && !routeTestOut.candidates.isEmpty &&
              !reasons(routeTestOut).contains { $0.contains("model_unavailable") || $0.contains("unclassified_model") },
              "3a: an explicit route test offers the untiered rows and flags nothing: \(reasons(routeTestOut))")
    // The owner names Terra: the family keeps every offered Terra model, and
    // with only gpt-6.1-terra offered the request binds it, never a hold.
    for request in ["테라로 돌려", "terra 모델로 설명해줘", "use terra for this"] {
        let named = try B.build(withTerra(referenceInput(request), olderNative: false))
        let models = Set(named.candidates.map { $0["model"] as? String ?? "" })
        let bound = try route(named)
        try check(named.intent.modelFamily == "terra" && models == ["gpt-6.1-terra"] && reasons(named).isEmpty &&
                  bound.hasPrefix("openai_codex/gpt-6.1-terra/"),
                  "3a: \"\(request)\" binds gpt-6.1-terra, never a hold: \(reasons(named)) \(bound)")
        // Stage 6 (S6-3, 2026-11-22): a family word alone never selects the legacy gpt-5.6-terra
        // (3a kept both Terra models here); only its exact id or "5.6 테라" binds it.
        let both = try B.build(withTerra(referenceInput(request)))
        try check(Set(both.candidates.map { $0["model"] as? String ?? "" }) == ["gpt-6.1-terra"] &&
                  reasons(both).isEmpty && (try route(both)).hasPrefix("openai_codex/gpt-6.1-terra/"),
                  "S6-3: \"\(request)\" with both Terra models offered keeps gpt-6.1-terra only and binds it: \(reasons(both))")
    }
    try check(B.providersToProbe(withTerra(referenceInput("테라로 돌려"), olderNative: false)) == ["codex"],
              "3a: a request naming Terra probes only Codex: \(B.providersToProbe(withTerra(referenceInput("테라로 돌려"), olderNative: false)))")
    // The exact model (intent v2) binds as named, at the named effort, for
    // Terra and for both new Codex models.
    for model in ["gpt-6.1-terra", "gpt-6.2-astra", "gpt-6.2-sol"] {
        var exact = lineupInput("use \(model) reasoning:max")
        exact.routingIntentPolicyVersion = C.RoutingIntentV2.version; exact.enableRoutingIntentV2 = true
        let exactOut = try B.build(exact)
        let bound = try route(exactOut)
        try check(exactOut.intentV2?.exactModel == model && reasons(exactOut).isEmpty &&
                  bound.hasPrefix("openai_codex/\(model)/max/"),
                  "3a: \"use \(model) reasoning:max\" binds \(model)@max: \(reasons(exactOut)) \(bound)")
    }
    // Follow-up: a version-qualified name binds that exact version, never
    // the family's tiered model ("6.2 astra" is not gpt-6-astra).
    for (request, model) in [("6.2 아스트라로 돌려", "gpt-6.2-astra"), ("아스트라 6.2로 돌려", "gpt-6.2-astra"),
                             ("gpt 6.2 sol로 돌려", "gpt-6.2-sol"), ("6.2 sol 써줘", "gpt-6.2-sol"),
                             ("6.1 테라로 돌려", "gpt-6.1-terra"), ("use gpt 6 astra for this", "gpt-6-astra"),
                             ("오퍼스 5.5로 돌려", "claude-opus-5-5")] {
        var named = lineupInput(request)
        named.routingIntentPolicyVersion = C.RoutingIntentV2.version; named.enableRoutingIntentV2 = true
        let out = try B.build(named)
        let pool = model.hasPrefix("gpt") ? "openai_codex" : "anthropic_shared"
        let bound = try route(out)
        try check(out.intentV2?.exactModel == model && reasons(out).isEmpty && bound.hasPrefix("\(pool)/\(model)/"),
                  "follow-up: \"\(request)\" binds \(model): \(reasons(out)) \(bound)")
    }
    // The named version has a profile but no offered row (Claude Fable 5.2 on
    // a CLI that does not list it): the exact pin holds with
    // explicit_constraint_unavailable, never another Fable.
    var unlisted = referenceInput("페이블 5.2로 돌려")
    unlisted.profiles += ["low", "max"].map { B.Profile(action: "k14_claude-fable-5-2_\($0)", provider: "claude",
                                                         model: "claude-fable-5-2", effort: $0) }
    unlisted.routingIntentPolicyVersion = C.RoutingIntentV2.version; unlisted.enableRoutingIntentV2 = true
    let unlistedOut = try B.build(unlisted)
    let unlistedBound = try route(unlistedOut)
    try check(unlistedOut.intentV2?.exactModel == "claude-fable-5-2" && unlistedOut.candidates.isEmpty &&
              reasons(unlistedOut).contains { $0.contains("explicit_constraint_unavailable") } &&
              !unlistedBound.contains("fable-5-1"),
              "follow-up: an unoffered named version holds as unavailable, never another version: \(reasons(unlistedOut)) \(unlistedBound)")
    // The named version has no profile at all: the exact-id path refuses the
    // intent (Failure.intentUnresolved), never a substitute.
    var unknown = referenceInput("소네트 5로 돌려")
    unknown.routingIntentPolicyVersion = C.RoutingIntentV2.version; unknown.enableRoutingIntentV2 = true
    do { _ = try B.build(unknown); try check(false, "follow-up: an unknown named version must not build") }
    catch B.Failure.intentUnresolved { checks += 1 }
    try check(B.unresolvedIntentMessage(unknown).hasPrefix("claude-sonnet-5는 OS-1에 등록된 모델이 아니야.") &&
              !B.unresolvedIntentMessage(unknown).contains("intentUnresolved"),
              "D2: the catalog refusal explains the unregistered model: \(B.unresolvedIntentMessage(unknown))")
    // Review fix 1 (D3): a family word alone never binds a held sibling.
    func v2Input(_ request: String) -> B.Input {
        var value = lineupInput(request)
        value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true
        return value
    }
    var astraCooling = v2Input("아스트라로 돌려"); astraCooling.codexQuotaBackoffModels = ["gpt-6-astra"]
    let astraCoolingOut = try B.build(astraCooling)
    try check(astraCoolingOut.candidates.isEmpty && reasons(astraCoolingOut).contains { $0.contains("explicit_constraint_unavailable") } &&
              (try route(astraCoolingOut)).hasPrefix("error:"),
              "D3: \"아스트라로 돌려\" with gpt-6-astra cooling holds, never gpt-6.2-astra: \(reasons(astraCoolingOut))")
    var legacyCooling = lineupInput("아스트라로 돌려"); legacyCooling.codexQuotaBackoffModels = ["gpt-6-astra"]
    let legacyCoolingOut = try B.build(legacyCooling)
    try check(!legacyCoolingOut.candidates.contains { ($0["model"] as? String ?? "").contains("6.2") },
              "D3: the legacy reading offers no held sibling either: \(reasons(legacyCoolingOut))")
    for (request, held) in [("아스트라로 돌려", "gpt-6.2-astra"), ("솔 써줘", "gpt-6.2-sol"), ("페이블로 돌려", "claude-fable-5-2"),
                            ("하이쿠로 돌려", "claude-haiku-5-5")] {
        let out = try B.build(v2Input(request))
        try check(!out.candidates.contains { $0["model"] as? String == held }, "D3: \"\(request)\" never offers \(held)")
    }
    var exactCooling = v2Input("use gpt-6.2-astra"); exactCooling.codexQuotaBackoffModels = ["gpt-6-astra"]
    try check((try route(B.build(exactCooling))).hasPrefix("openai_codex/gpt-6.2-astra/"), "D3: the exact id binds gpt-6.2-astra")
    // Release 8r (2026-12-11, 8R-L1): gpt-6.3-astra is held from the family word like gpt-6.2-astra. With gpt-6-astra
    // and gpt-6.3-astra offered (synthetic rows: the live list of 2026-12-11, low..ultra), the family word alone binds only
    // gpt-6-astra rows and never offers 6.3; the exact id binds gpt-6.3-astra.
    try check(ModelTiers.heldFromFamilyWord("gpt-6.3-astra", family: "astra") &&
              ModelTiers.heldFromFamilyWord("gpt-6.3-astra[1m]", family: "astra") &&
              !ModelTiers.heldFromFamilyWord("gpt-6-astra", family: "astra"),
              "8r: gpt-6.3-astra is held from the family word astra; gpt-6-astra is not")
    func with63(_ request: String) -> B.Input {
        offering(v2Input(request), "codex", "gpt-6.3-astra", ["low", "medium", "high", "xhigh", "max", "ultra"], rank: -3)
    }
    let family63 = try B.build(with63("아스트라로 돌려"))
    let family63Models = Set(family63.candidates.map { $0["model"] as? String ?? "" })
    try check(family63Models == ["gpt-6-astra"] && reasons(family63).isEmpty &&
              (try route(family63)).hasPrefix("openai_codex/gpt-6-astra/"),
              "8r: the family word alone binds only gpt-6-astra rows, never gpt-6.3-astra: \(family63Models) \(reasons(family63))")
    let exact63 = try B.build(with63("use gpt-6.3-astra"))
    try check(exact63.intentV2?.exactModel == "gpt-6.3-astra" && reasons(exact63).isEmpty &&
              (try route(exact63)).hasPrefix("openai_codex/gpt-6.3-astra/"),
              "8r: the exact id binds gpt-6.3-astra: \(reasons(exact63))")
    // Release 8t, item R8 (C3 step 1, the day-one truth row; test only, it changes no rule): the account's Codex list shows
    // a new model next to the known ones and OS-1 has no profile for it (gpt-6.4-astra, an invented id). The input is what
    // the host passes for such a list (main.swift): executableCodexCatalog drops the model from codexModels (no profile),
    // the raw list (codexNativeIDs, R9's delisting check) keeps it, and unprofiledNativeModels["codex"] names it. The truth
    // recorded for 8t: Auto never offers it (its candidates, tiers and routes equal the build without the new listing; the
    // catalog only adds the informational unprofiled_native_model notice). A request that names it, with or without an
    // effort, on Auto (v2) or on the Codex tile (the legacy reading), is refused before dispatch (intentUnresolved) with the
    // unregistered-model sentence, which lists the registered astra models (knownModelIDs, profiles plus native
    // inventories, never holds it): never another astra model, and not the explicit_constraint_unavailable hold that
    // DESIGN-8R.md described. A release that profiles such a model, or reads unprofiledNativeModels as known, changes this row.
    let dayOneModel = "gpt-6.4-astra"
    func dayOne(_ request: String, listed: Bool = true, tile: Bool = false) -> B.Input {
        var value = with63(request)
        if tile { value.routingIntentPolicyVersion = nil; value.enableRoutingIntentV2 = false; value.providerPreference = "codex" }
        value.codexNativeIDs = value.codexModels.map(\.slug) + (listed ? [dayOneModel] : [])
        if listed { value.unprofiledNativeModels["codex"] = [dayOneModel] }
        return value
    }
    let dayOneAuto = try B.build(dayOne("Explain the login function"))
    let dayOneBase = try B.build(dayOne("Explain the login function", listed: false))
    let dayOneRows = try dayOneAuto.candidates.map(rowBytes)
    let dayOneBaseRows = try dayOneBase.candidates.map(rowBytes)
    let dayOneRoutes = try routes(dayOneAuto)
    let dayOneBaseRoutes = try routes(dayOneBase)
    let dayOneNotice = dayOneAuto.exclusions.filter { $0.provider == "codex" && $0.reason == "unprofiled_native_model" }
    let dayOneSame = dayOneRows == dayOneBaseRows && dayOneAuto.modelTiers == dayOneBase.modelTiers &&
        reasons(dayOneAuto) == reasons(dayOneBase) && dayOneRoutes == dayOneBaseRoutes
    let dayOneNoticed = dayOneNotice.count == 1 && dayOneNotice[0].count == 1 && dayOneNotice[0].models == [dayOneModel] &&
        !dayOneBase.exclusions.contains { $0.provider == "codex" && $0.reason == "unprofiled_native_model" }
    try check(dayOneSame && dayOneNoticed && !dayOneAuto.candidates.contains { $0["model"] as? String == dayOneModel } &&
              !dayOneRoutes.contains { $0.contains(dayOneModel) },
              "8t R8 day one: Auto never offers a listed model with no profile and routes as without it: \(reasons(dayOneAuto)) \(dayOneRoutes)")
    let dayOneKorean = "gpt-6.4-astra는 OS-1에 등록된 모델이 아니야. 등록된 astra 모델: gpt-6-astra, gpt-6.2-astra, gpt-6.3-astra. 버전까지 정확히 말해 줘."
    let dayOneEnglish = "gpt-6.4-astra is not a model registered in OS-1. Registered astra models: gpt-6-astra, gpt-6.2-astra, gpt-6.3-astra. Please name the exact version."
    let dayOneNamed: [(String, Bool, String)] = [("gpt-6.4-astra로 돌려", false, dayOneKorean), ("use gpt-6.4-astra high", false, dayOneEnglish),
                                                 ("gpt-6.4-astra로 돌려", true, dayOneKorean), ("use gpt-6.4-astra high", true, dayOneEnglish)]
    for (request, tile, sentence) in dayOneNamed {
        let named = dayOne(request, tile: tile)
        var refused = false
        do { _ = try B.build(named) } catch B.Failure.intentUnresolved { refused = true } catch {}
        let message = B.unresolvedIntentMessage(named, outputLanguage: "auto")
        try check(refused && message == sentence,
                  "8t R8 day one: \"\(request)\" on \(tile ? "the Codex tile" : "Auto") is refused before dispatch with the unregistered-model sentence: refused \(refused), \(message)")
    }
    // Release 8r (lead decision 8R-L13): the named-only gate. A request that does not name gpt-6.3-astra is built on the
    // input release 8j's host gave (no 6.3 profile, Codex model, exhausted mark or cooldown): byte for byte the 8j
    // oracle, also with a 6.3-scoped quota window, when only 6.3 advertises Fast and when every other Codex model cools.
    // A request that names it keeps 8r's full input (byte for byte the ungated build, `Input.namedOnlyGate = []`).
    // With OS1_FIXTURE_COLLECT_FAILURES=1 every failing gate check is listed.
    func runNamedOnlyGateChecks() throws {
        let m63 = "gpt-6.3-astra", e63 = ["low", "medium", "high", "xhigh", "max", "ultra"]
        let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
        var missed = 0
        func gate(_ pass: Bool, _ label: @autoclosure () -> String) throws {
            if pass || !collect { return try check(pass, "8r gate: " + label()) }
            missed += 1; FileHandle.standardError.write(Data("FAILED CHECK [8r gate] \(label())\n".utf8))
        }
        // The 8j oracle: the input without the model, written here independently of the builder's own removal.
        func without63(_ value: B.Input) -> B.Input {
            var out = value
            out.profiles.removeAll { $0.model == m63 }
            out.codexModels.removeAll { $0.slug == m63 }
            out.codexQuotaExhaustedModels.remove(m63); out.codexQuotaBackoffModels.remove(m63)
            return out
        }
        func ungated(_ value: B.Input) -> B.Input { var out = value; out.namedOnlyGate = []; return out }
        // The catalog bytes, or the thrown error.
        func bytes(_ value: B.Input) -> String {
            do {
                let output = try B.build(value)
                return String(decoding: try B.catalogData(output, taskID: value.taskID, requestSHA256: value.requestSHA256), as: UTF8.self)
            } catch { return "error:\(error)" }
        }
        // As the host does: one speed reading with the profiles' model ids.
        func speedRead(_ value: B.Input) -> B.Input {
            var out = value
            let speed = ServiceTierIntent.read(value.request, knownModelIDs: Set(value.profiles.map(\.model)))
            out.intentText = speed.intentText == value.request ? nil : speed.intentText
            out.serviceTierReading = speed.tier; out.serviceTierRefusal = speed.refusal?.rawValue
            return out
        }
        // gpt-6.3-astra offered (first in the native list, as the owner's account shows it), the raw list as the host
        // passes it; `scoped` adds a 6.3-only window that resets in a minute (8j dropped it from the pool state).
        func with63Base(_ request: String, v2: Bool, law: Bool = false, scoped: Bool = true) -> B.Input {
            var value = offering(v2 ? v2Input(request) : lineupInput(request), "codex", m63, e63, rank: -3)
            value.codexNativeIDs = value.codexModels.map(\.slug)
            value.codexQuota = .init(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
                windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600), windowMinutes: 10_080)] +
                    (scoped ? [.init(bucket: "astra63.primary", usedPercent: 99, resetsAt: now.addingTimeInterval(60), model: m63,
                                     windowMinutes: 300)] : []))
            if law {
                value.ownerScope = .readOnly
                value.capabilityTable = ModelCapabilityTable.compiled
                value.priceTable = ModelPriceTable.compiled
                value.priceTableSHA256 = ModelPriceTable.compiledSHA256
                value.routingLaw = C.RoutingLaw(tableSHA256: String(repeating: "a", count: 64), reader: "local_llm:qwen3.5:9b",
                    reading: .init(taskType: "explain", difficulty: "light", needsTools: "none", domain: "general"))
            }
            return speedRead(value)
        }
        // The Fast twins of gpt-6-astra and gpt-6.3-astra, and the tiers Codex advertises.
        func withFast(_ value: B.Input, advertised: [String: [String]]) -> B.Input {
            var out = value
            for (model, efforts) in [("gpt-6-astra", ["medium", "max"]), (m63, e63)] {
                for effort in efforts {
                    out.profiles.append(.init(action: "fast_\(model)_\(effort)", provider: "codex", model: model, effort: effort,
                                              serviceTier: "priority"))
                }
            }
            out.codexServiceTiers = advertised
            return speedRead(out)
        }
        func fanOut(_ value: B.Input, _ texts: [String]) -> B.Input {
            var out = value
            out.explicitRouteSurfaces = ["codex", "claude"]
            out.explicitRouteInstructions = texts
            out.explicitRouteIntents = texts.map { RoutingIntent.parse($0) }
            return out
        }
        // (vi) Invariants of the set.
        let successors = Set(RoutingLaw.referenceSuccessors.values.flatMap { $0 })
        try gate(ModelTiers.namedOnlyGate == [m63] && ModelTiers.namedOnlyGate.isSubset(of: ModelTiers.knownUntiered) &&
                 ModelTiers.namedOnlyGate.isSubset(of: ModelTiers.heldFromFamilyWords) &&
                 ModelTiers.namedOnlyGate.isDisjoint(with: successors) &&
                 ModelTiers.namedOnlyGate.isDisjoint(with: Set(RoutingLaw.references.values)) &&
                 !ModelTiers.namedOnlyGate.contains("gpt-6.2-astra") &&
                 ModelTiers.namedOnlyGate.allSatisfy { ModelTiers.tier(of: $0) == nil },
                 "the set is gpt-6.3-astra: known untiered, held from its family word, untiered, no reference or successor, never gpt-6.2-astra")
        try gate(B.Input(taskID: "t", requestSHA256: "s", request: "r", providerPreference: "auto", requireReadOnly: false,
                         hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: contract, now: now, showCodex: true,
                         chatLaneEligible: false, profiles: []).namedOnlyGate == ModelTiers.namedOnlyGate,
                 "Input.namedOnlyGate defaults to ModelTiers.namedOnlyGate")

        // engagesNamedOnly truth rows (neutral sentences written for this fixture).
        let engageRows: [(String, Bool)] = [
            ("gpt-6.3-astra로 이 함수 설명해줘", true), ("please use gpt-6.3-astra for this", true),
            ("gpt-6.3-astra[1m]로 요약해줘", true), ("6.3 아스트라로 정리해줘", true), ("아스트라 6.3으로 정리해줘", true),
            ("use 6.3 astra here", true), ("try astra 6.3 on this file", true), ("GPT-6.3-ASTRA로 해줘", true),
            ("codex-gpt-6.3-astra로 해줘", true), ("chatgpt-6.3-astra로 해줘", true), ("openai.gpt-6.3-astra로 해줘", true),
            ("gpt-6.3-astra_로 해줘", true),
            ("gpt-6.3-astra-preview로 설명해줘", false), ("버전 6.3에서 바뀐 점을 아스트라로 정리해줘", false),
            ("6.3% 늘어난 이유를 astra 문서에서 찾아줘", false), ("아스트라로 이 함수 정리해줘", false), ("use astra for this", false),
            ("gpt-6.2-astra로 설명해줘", false), ("6.2 아스트라로 정리해줘", false), ("gpt-6-sol로 정리해줘", false),
            ("Summarize what the parser module does", false),
        ]
        for (text, expected) in engageRows {
            try gate(B.engagesNamedOnly(m63, with63Base(text, v2: true)) == expected &&
                     B.engagesNamedOnly(m63, with63Base(text, v2: false)) == expected,
                     "engagesNamedOnly(\"\(text)\") == \(expected)")
        }
        let routeNames = fanOut(with63Base("두 경로로 이 함수 설명해줘", v2: false), ["gpt-6.3-astra로 설명해줘", "클로드로 설명해줘"])
        try gate(B.engagesNamedOnly(m63, routeNames), "a fan-out whose route instruction names the id engages it")
        var structured = fanOut(with63Base("두 경로로 이 함수 설명해줘", v2: false), ["코덱스로 설명해줘", "클로드로 설명해줘"])
        try gate(!B.engagesNamedOnly(m63, structured), "a fan-out whose routes name no model does not engage it")
        structured.explicitRouteIntents = [RoutingIntent(exactModel: m63), RoutingIntent()]
        structured.explicitRouteInstructions = nil
        try gate(B.engagesNamedOnly(m63, structured), "a structured route reading with exactModel gpt-6.3-astra engages it")
        structured.explicitRouteIntents = [RoutingIntent(exactModel: "GPT-6.3-ASTRA[1m]"), RoutingIntent()]
        try gate(B.engagesNamedOnly(m63, structured), "a structured exactModel with upper case and a [1m] suffix engages it")
        try gate(B.engagesNamedOnly(m63, with63Base("6.3 아스트라로 정리해줘".decomposedStringWithCanonicalMapping, v2: true)),
                 "a decomposed (NFD) Korean form engages it")

        // (i) Un-named forms: the 8j catalog, byte for byte, on the v1, v2 and law paths, with the 6.3-scoped window.
        let unnamed = ["Summarize what the parser module does", "아스트라로 이 함수 정리해줘", "use astra for this",
                       "코덱스로 테스트 하나 추가해줘", "gpt로 이 오류 설명해줘", "fast로 이 함수 설명해줘", "패스트 모드로 이 함수 설명해줘",
                       "gpt-6-sol로 정리해줘",
                       "6.3% 늘어난 이유를 astra 문서에서 찾아줘", "버전 6.3에서 바뀐 점을 아스트라로 정리해줘"]
        var bases: [(String, B.Input)] = []
        for text in unnamed {
            bases += [("v1 \(text)", with63Base(text, v2: false)), ("v2 \(text)", with63Base(text, v2: true)),
                      ("law \(text)", with63Base(text, v2: true, law: true)), ("v2-plain \(text)", with63Base(text, v2: true, scoped: false))]
        }
        bases.append(("fan-out", fanOut(with63Base("두 경로로 이 함수 설명해줘", v2: false), ["코덱스로 설명해줘", "클로드로 설명해줘"])))
        var differsUngated = 0
        for (label, value) in bases {
            let gated = bytes(value), oracle = bytes(without63(value))
            if gated != bytes(ungated(value)) { differsUngated += 1 }
            try gate(gated == oracle, "(i) \(label): the catalog equals the 8j input's byte for byte")
            try gate(!gated.contains(m63), "(i) \(label): the catalog never mentions gpt-6.3-astra")
            if let output = try? B.build(value) {
                try gate(!output.candidates.contains { $0["model"] as? String == m63 } &&
                         !output.exclusions.contains { $0.models?.contains(m63) == true } &&
                         output.modelExclusionReasons[m63] == nil && output.quotaScores[m63] == nil &&
                         output.nativeReferenceEfforts["codex"]?[m63] == nil &&
                         (output.admission?.routingLaw?.pools?["openai_codex"]?.windows ?? []).allSatisfy { !($0.appliesTo ?? []).contains(m63) },
                         "(i) \(label): no row, exclusion, reason, score, reference effort or pool window of gpt-6.3-astra")
            }
            try gate(!B.engagesNamedOnly(m63, value), "(i) \(label): not engaged")
            try gate(B.providersToProbe(value) == B.providersToProbe(without63(value)), "(i) \(label): the probe set is the 8j input's")
        }
        // The scoped window matters to the ungated build (else the rows above would prove nothing).
        try gate(differsUngated > 0, "(i) the ungated build differs from the gated one on some un-named form (\(differsUngated))")
        // (ii) Speed: only gpt-6.3-astra advertises Fast. 8j refused (T8, terminal); the gate keeps that refusal.
        for text in ["패스트 모드로 이 함수 설명해줘", "아스트라 fast로 이 함수 설명해줘"] {
            let value = withFast(with63Base(text, v2: true), advertised: [m63: ["priority"]])
            var refused = false
            do { _ = try B.build(value) } catch B.Failure.serviceTierUnavailable { refused = true } catch {}
            try gate(value.serviceTierReading == "priority" && refused && bytes(value) == bytes(without63(value)),
                     "(ii) \"\(text)\" with Fast advertised only for gpt-6.3-astra is the 8j speed refusal: \(bytes(value).prefix(160))")
        }
        // (iii) Every other Codex model cooling, Claude signed out: no Codex row, no Codex reference entry, the 8j catalog.
        for v2 in [false, true] {
            var value = with63Base("Summarize what the parser module does", v2: v2)
            value.codexQuotaBackoffModels = Set(value.codexModels.map(\.slug)).subtracting([m63])
            value.auth["claude"] = nil
            let output = try? B.build(value)
            try gate(bytes(value) == bytes(without63(value)) &&
                     output.map { out in !out.candidates.contains { $0["quota_pool"] as? String == "openai_codex" } &&
                                  out.referenceModels["openai_codex"] == nil } ?? true &&
                     B.providersToProbe(value) == B.providersToProbe(without63(value)),
                     "(iii) v2=\(v2): every other Codex model cooling builds and probes the 8j input's catalog: \(bytes(value).prefix(200))")
            try gate(bytes(value) != bytes(ungated(value)), "(iii) v2=\(v2): the ungated build differs (6.3 alone would be offered)")
            try gate(B.providersToProbe(ungated(value)) != B.providersToProbe(value) &&
                     B.providersToProbe(value, claudeCooldown: false) == B.providersToProbe(without63(value), claudeCooldown: false),
                     "(iii) v2=\(v2): the ungated probe set differs; the claudeCooldown:false set is the 8j input's")
        }
        // pinsRefusalZeroModel: an un-named request's zero-model law facts are the 8j input's (no 6.3-scoped pool window).
        func facts(_ value: B.Input) -> String {
            guard let object = (try? B.pinsRefusalZeroModel(value)) ?? nil,
                  let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "nil" }
            return String(decoding: data, as: UTF8.self)
        }
        let lawFacts = with63Base("Summarize what the parser module does", v2: true, law: true)
        try gate(facts(lawFacts) != "nil" && facts(lawFacts) == facts(without63(lawFacts)) && !facts(lawFacts).contains(m63) &&
                 facts(lawFacts) != facts(ungated(lawFacts)),
                 "pinsRefusalZeroModel: the un-named facts equal the 8j input's, never mention gpt-6.3-astra and differ from the ungated facts")
        // The host's informational unprofiled list is left as passed (8R-L13: the one known difference from 8j's bytes
        // lives in the host, which no longer lists a profiled model there).
        var hostShaped = with63Base("Summarize what the parser module does", v2: true, law: true)
        hostShaped.unprofiledNativeModels["codex"] = []
        try gate(bytes(hostShaped) == bytes(without63(hostShaped)) && !bytes(hostShaped).contains(m63),
                 "a host-shaped input (empty unprofiled list) builds the 8j input's catalog")
        hostShaped.unprofiledNativeModels["codex"] = [m63]
        try gate(bytes(hostShaped) == bytes(without63(hostShaped)) && bytes(hostShaped).contains(m63),
                 "the gate leaves the host's unprofiled list as passed")

        // (iv) Named forms keep 8r's full input: byte for byte the ungated build, and they bind gpt-6.3-astra.
        let named: [(String, B.Input)] = [
            ("use gpt-6.3-astra", with63Base("use gpt-6.3-astra", v2: true)),
            ("gpt-6.3-astra로 이 파일 고쳐줘", with63Base("gpt-6.3-astra로 이 파일 고쳐줘", v2: true)),
            ("astra 6.3 high로 돌려", with63Base("astra 6.3 high로 돌려", v2: true)),
            ("6.3 아스트라 써줘", with63Base("6.3 아스트라 써줘", v2: true)),
            ("legacy gpt-6.3-astra로 설명해줘", with63Base("gpt-6.3-astra로 설명해줘", v2: false)),
        ]
        for (label, value) in named {
            let output = try? B.build(value)
            try gate(B.engagesNamedOnly(m63, value) && bytes(value) == bytes(ungated(value)) &&
                     output?.candidates.isEmpty == false && output?.candidates.allSatisfy { $0["model"] as? String == m63 } == true &&
                     ((try? route(output!)) ?? "").hasPrefix("openai_codex/\(m63)/"),
                     "(iv) \"\(label)\" is engaged, equals the ungated build and binds gpt-6.3-astra: \(bytes(value).prefix(200))")
        }
        let fastNamed = withFast(with63Base("아스트라 6.3 fast로 설명해줘", v2: true), advertised: [m63: ["priority"], "gpt-6-astra": ["priority"]])
        let fastNamedOut = try? B.build(fastNamed)
        try gate(B.engagesNamedOnly(m63, fastNamed) && bytes(fastNamed) == bytes(ungated(fastNamed)) &&
                 fastNamedOut?.candidates.isEmpty == false &&
                 fastNamedOut?.candidates.allSatisfy { $0["model"] as? String == m63 && $0["service_tier"] as? String == "priority" } == true,
                 "(iv) \"아스트라 6.3 fast로\" binds the gpt-6.3-astra Fast twin: \(bytes(fastNamed).prefix(200))")
        let suffixed = with63Base("gpt-6.3-astra[1m]로 설명해줘", v2: true)
        try gate(B.engagesNamedOnly(m63, suffixed) && bytes(suffixed) == bytes(ungated(suffixed)),
                 "(iv) the [1m] form is engaged and keeps 8r's own build")
        let correction = with63Base(ExecutionSteering.continuation(original: "이 함수 설명해줘", correction: "그게 아니라 gpt-6.3-astra로 해줘"), v2: false)
        let correctionOut = try? B.build(correction)
        try gate(B.engagesNamedOnly(m63, correction) && bytes(correction) == bytes(ungated(correction)) &&
                 correctionOut?.candidates.contains { $0["model"] as? String == m63 } == true,
                 "(iv) a correction naming gpt-6.3-astra after an Auto original keeps its rows: \(B.v1Reading(correction)) \(bytes(correction).prefix(200))")
        let routeOut = try? B.build(routeNames)
        try gate(bytes(routeNames) == bytes(ungated(routeNames)) && routeOut?.explicitRouteIntents?.first?.exactModel == m63 &&
                 routeOut?.explicitRouteIntents?.last?.exactModel == nil,
                 "(iv) a fan-out whose codex route names gpt-6.3-astra keeps it on that route only: \(bytes(routeNames).prefix(200))")
        let ultra = speedRead(with63Base("gpt-6.3-astra ultrafast로 설명해줘", v2: true))
        var ultraRefusal = ""
        do { _ = try B.build(ultra) } catch B.Failure.serviceTierUnavailable(let message) { ultraRefusal = message } catch {}
        try gate(ultra.serviceTierReading == "ultrafast" && ultraRefusal.contains(m63) && ultraRefusal.contains("Ultrafast") &&
                 bytes(ultra) == bytes(ungated(ultra)),
                 "(iv) \"gpt-6.3-astra ultrafast\" keeps its terminal no-Ultrafast sentence: \(ultraRefusal)")
        // (v) A question that only mentions the id is engaged (no differential reading): 8r's full input.
        for text in ["gpt-6.3-astra는 어떤 모델이야?", "What is gpt-6.3-astra good at?"] {
            let value = with63Base(text, v2: true)
            try gate(B.engagesNamedOnly(m63, value) && bytes(value) == bytes(ungated(value)),
                     "(v) \"\(text)\" is engaged and equals the ungated build")
        }
        // No false negative against the readers: whenever the UNGATED build binds gpt-6.3-astra (it has rows and every
        // row is that model's), the request is engaged and the gated build is the ungated one, byte for byte. A grid
        // of spellings: joined words, quotes, fences, spacing, case, particles, effort and speed words; v1 and v2.
        let gridHeads = ["gpt-6.3-astra", "GPT-6.3-Astra", "codex-gpt-6.3-astra", "chatgpt-6.3-astra", "openai.gpt-6.3-astra",
                         "gpt 6.3 astra", "6.3 astra", "astra 6.3", "6.3-astra", "astra-6.3", "6.3 아스트라", "아스트라 6.3",
                         "\"gpt-6.3-astra\"", "`gpt-6.3-astra`", "6.3 `x` 아스트라", "6.3 \"x\" astra", "gpt-6.3-astra[1m]"]
        let gridTails = ["로 이 함수 설명해줘", "으로 이 함수 설명해줘", " high로 설명해줘", " 써서 설명해줘", "", " please explain this function"]
        let gridFronts = ["", "use ", "model: ", "이번엔 "]
        var gridBound = 0, gridSize = 0
        for front in gridFronts {
            for head in gridHeads {
                for tail in gridTails {
                    for v2 in [false, true] {
                        let value = with63Base(front + head + tail, v2: v2)
                        gridSize += 1
                        guard let out = try? B.build(ungated(value)), !out.candidates.isEmpty,
                              out.candidates.allSatisfy({ $0["model"] as? String == m63 }) else { continue }
                        gridBound += 1
                        try gate(B.engagesNamedOnly(m63, value) && bytes(value) == bytes(ungated(value)),
                                 "reader consistency: \"\(front + head + tail)\" v2=\(v2) binds gpt-6.3-astra ungated, so it is engaged and built ungated")
                    }
                }
            }
        }
        FileHandle.standardError.write(Data("8r gate reader-consistency grid: \(gridBound) of \(gridSize) spellings bind gpt-6.3-astra ungated\n".utf8))
        try gate(gridBound >= 12, "reader consistency: \(gridBound) of \(gridSize) grid spellings bind gpt-6.3-astra (at least 12 expected)")
        // R9: gpt-6.2-astra is not gated; with gpt-6-astra delisted an un-named request still offers it.
        var r9 = with63Base("Summarize what the parser module does", v2: true)
        r9.codexNativeIDs = r9.codexNativeIDs?.filter { $0 != "gpt-6-astra" }
        let r9Out = try? B.build(r9)
        try gate(r9Out?.candidates.contains { $0["model"] as? String == "gpt-6.2-astra" } == true &&
                 r9Out?.candidates.contains { $0["model"] as? String == m63 } == false,
                 "R9: gpt-6.2-astra stays offered, gpt-6.3-astra is not, with gpt-6-astra delisted")

        // Release 8t (R6, engagement by construction; retires accepted item (f) of release 8r). Engaged = a structured
        // route names the model, or a text the builder reads passes the prefilter (its letters and digits hold "astra"
        // or "아스트라") and names the model (textNames) or one of the builder's own readers binds it on the full input.
        // Neutral sentences written for these rows. An amendment is read on the legacy path, as the host reads it.
        func r6Amendment(_ correction: String, preference: String = "auto") -> B.Input {
            var value = with63Base(ExecutionSteering.continuation(original: "이 함수 설명해줘", correction: correction), v2: false)
            value.providerPreference = preference
            return value
        }
        // (vii) A correction that quotes only part of the name: the correction reader keeps the quoted id-shaped pin and
        // the version rewrite joins it with the family word, so it binds gpt-6.3-astra; textNames does not see it. It is
        // engaged and built on the full input, on Auto and on the Codex tile. Release 8r built it on the 8j input, where
        // the id is unregistered, and refused it with the generic sentence.
        for correction in ["Actually, use \"gpt-6.3\" astra", "Actually, use `gpt-astra` 6.3", "Actually, use \"gpt-6.3-as\"tra"] {
            for preference in ["auto", "codex"] {
                let value = r6Amendment(correction, preference: preference)
                let output = try? B.build(value)
                let bound: Bool = B.v1Reading(value).exact == B.V1ExactReading.exact(m63)
                try gate(B.engagesNamedOnly(m63, value) && bound && bytes(value) == bytes(ungated(value)) &&
                         output?.candidates.contains { $0["model"] as? String == m63 } == true &&
                         bytes(without63(value)).contains("intentUnresolved"),
                         "(vii) \(preference): the correction \"\(correction)\" binds gpt-6.3-astra in the correction reader, so it is engaged and built ungated (8r: the 8j input, refused): \(B.v1Reading(value)) \(bytes(value).prefix(200))")
            }
        }
        // On the Claude tile the same correction is held out of scope, and the hold names gpt-6.3-astra.
        let r6Claude = r6Amendment("Actually, use \"gpt-6.3\" astra", preference: "claude")
        let r6ClaudeHeld: Bool = B.v1Reading(r6Claude).exact == B.V1ExactReading.outOfScope(m63)
        try gate(B.engagesNamedOnly(m63, r6Claude) && r6ClaudeHeld &&
                 bytes(r6Claude) == bytes(ungated(r6Claude)) && bytes(r6Claude).contains("explicitConstraintUnavailable") &&
                 bytes(r6Claude).contains(m63) && bytes(without63(r6Claude)).contains("intentUnresolved"),
                 "(vii) claude: the correction is held out of scope, naming gpt-6.3-astra (8r: the generic refusal): \(bytes(r6Claude).prefix(200))")
        // (viii) Not engaged, so built on the 8j input byte for byte: a quoted pin that binds another model of the family,
        // a correction that names only the family, a quoted version of another family, a correction that only mentions
        // the quoted name (refused either way).
        let r62 = r6Amendment("Actually, use \"gpt-6.2\" astra")
        let r62Bound: Bool = B.v1Reading(r62).exact == B.V1ExactReading.exact("gpt-6.2-astra")
        try gate(!B.engagesNamedOnly(m63, r62) && r62Bound && bytes(r62) == bytes(without63(r62)),
                 "(viii) a correction whose quoted pin binds gpt-6.2-astra is not engaged for gpt-6.3-astra: the 8j input's catalog: \(bytes(r62).prefix(200))")
        for correction in ["그게 아니라 아스트라로 해줘", "Actually, use \"gpt-6.3\" sol", "Actually, why is \"gpt-6.3\" astra so slow?"] {
            let value = r6Amendment(correction)
            try gate(!B.engagesNamedOnly(m63, value) && bytes(value) == bytes(without63(value)) && !bytes(value).contains(m63),
                     "(viii) the correction \"\(correction)\" binds gpt-6.3-astra in no reader: not engaged, the 8j input's catalog: \(B.v1Reading(value)) \(bytes(value).prefix(200))")
        }
        // (ix) Reader-based grid (the 8r grid asserts only spellings whose ungated build binds): every correction whose
        // correction reader binds gpt-6.3-astra on the full input (exact or out of scope) is engaged and built ungated,
        // whether textNames sees it or not; one that is not engaged is built on the 8j input.
        var r6Bound = 0, r6Size = 0
        for front in ["Actually, ", "그게 아니라 ", "No, "] {
            for body in ["use \"gpt-6.3\" astra", "use `gpt-6.3` astra", "use \"gpt-astra\" 6.3", "use `gpt-astra` 6.3",
                         "use \"gpt-6.3-as\"tra", "use gpt-6.3-astra", "use astra 6.3", "use 6.3 아스트라",
                         "gpt-6.3-astra로 해줘", "6.3 아스트라로 해줘", "아스트라 6.3으로 해줘"] {
                let value = r6Amendment(front + body)
                let reading: B.V1ExactReading = B.v1Reading(value).exact
                r6Size += 1
                if reading == B.V1ExactReading.exact(m63) || reading == B.V1ExactReading.outOfScope(m63) {
                    r6Bound += 1
                    try gate(B.engagesNamedOnly(m63, value) && bytes(value) == bytes(ungated(value)),
                             "(ix) \"\(front + body)\" binds gpt-6.3-astra in the correction reader, so it is engaged and built ungated")
                } else if !B.engagesNamedOnly(m63, value) {
                    try gate(bytes(value) == bytes(without63(value)), "(ix) \"\(front + body)\" is not engaged: the 8j input's catalog")
                }
            }
        }
        FileHandle.standardError.write(Data("8t R6 correction grid: \(r6Bound) of \(r6Size) corrections bind gpt-6.3-astra in the correction reader\n".utf8))
        try gate(r6Bound >= 24, "(ix) \(r6Bound) of \(r6Size) grid corrections bind gpt-6.3-astra in the correction reader (at least 24 expected)")
        // (x) The prefilter: a request whose letters hold no "astra" or "아스트라" is decided without any reading, and so is
        // one that textNames finds; only a request with the family word that textNames does not see reads once more (on
        // the v2 path one net-on reading of the full input, under its own memo key).
        func r6Readings(_ value: B.Input) -> Int {
            RoutingIntent.stage8cClearReadingMemo()
            let before = RoutingIntent.stage8cComputedReadings()
            _ = B.engagesNamedOnly(m63, value)
            return RoutingIntent.stage8cComputedReadings() - before
        }
        for (text, engaged, readings) in [("Summarize what the parser module does", false, 0), ("코덱스로 테스트 하나 추가해줘", false, 0),
                                          ("gpt-6-sol로 정리해줘", false, 0), ("6.3% 늘어난 이유를 정리해줘", false, 0),
                                          ("gpt-6.3-astra로 이 함수 설명해줘", true, 0), ("6.3 아스트라로 정리해줘", true, 0),
                                          ("아스트라로 이 함수 정리해줘", false, 1), ("use astra for this", false, 1)] {
            let value = with63Base(text, v2: true)
            let count = r6Readings(value)
            try gate(count == readings && B.engagesNamedOnly(m63, value) == engaged,
                     "(x) \"\(text)\" (v2): engaged \(engaged), \(count) readings computed for its engagement (expected \(readings))")
        }
        // (xi) The prefilter never hides a spelling textNames finds: every spelling of the reader-consistency grid above
        // holds the id or a spelled form, so each one is engaged, v1 and v2.
        var r6Hidden: [String] = []
        for front in gridFronts {
            for head in gridHeads {
                for tail in gridTails {
                    for v2 in [false, true] where !B.engagesNamedOnly(m63, with63Base(front + head + tail, v2: v2)) {
                        r6Hidden.append("\(front + head + tail) v2=\(v2)")
                    }
                }
            }
        }
        try gate(r6Hidden.isEmpty, "(xi) every reader-consistency grid spelling is engaged: \(r6Hidden.prefix(5))")
        // Release 8t (R7; retires accepted item (e) of release 8r): backend health counts no named-only model. The host
        // counts its executable Codex models with B.healthModelCount (main.swift observedBackendHealth). A list whose only
        // model is gpt-6.3-astra (also with a "[...]" suffix) counts 0, so the record is classified from the catalog's
        // note, as release 8j's was; with another model beside it Codex stays usable; every other model still counts
        // (gpt-6.2-astra, R9's stand-in, included). 8r counted the raw list: the [gpt-6.3-astra] row read usable.
        let r7Note = "native account model/list · Codex 사용량 한도 도달로 3개 모델 제외"
        let r7Reset = Date(timeIntervalSince1970: 1_790_003_600)
        let r7Rows: [([String], Int)] = [([m63], 0), ([m63, m63 + "[1m]"], 0), ([], 0), (["gpt-6-astra"], 1),
                                         (["gpt-6-astra", m63], 1), (["gpt-6.2-astra", m63 + "[1m]"], 1),
                                         (["gpt-6-astra", "gpt-6.2-astra", "gpt-6-sol"], 3)]
        for (slugs, expected) in r7Rows {
            let counted = B.healthModelCount(slugs)
            let state = BackendHealth.codexBackend(modelCount: counted, source: r7Note, resetsAt: r7Reset, executablePresent: true).state
            let wanted: BackendHealth.State = expected > 0 ? .usable : .quotaExhausted
            try gate(counted == expected && state == wanted,
                     "(xii) health count of \(slugs): \(counted) (expected \(expected)), Codex state \(state) (expected \(wanted))")
        }
        let r7Raw = BackendHealth.codexBackend(modelCount: [m63].count, source: r7Note, resetsAt: r7Reset, executablePresent: true)
        try gate(r7Raw.state == .usable && ModelTiers.namedOnlyGate.allSatisfy { B.healthModelCount([$0]) == 0 },
                 "(xii) the raw count (8r) reads [gpt-6.3-astra] as usable; the health count leaves out every named-only model")
        if missed > 0 {
            throw NSError(domain: "RCCNativeCatalogBuilderFixture", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "8r gate: \(missed) failing checks (listed above)"])
        }
    }
    try runNamedOnlyGateChecks()
    let before8t = checks
    var failures8t = 0
    func fail8t(_ label: String) {
        failures8t += 1
        FileHandle.standardError.write(Data("FAIL \(label)\n".utf8))
    }
    runWR26Checks(makeInput: { input($0, preference: $1, chat: false) }, check: { pass, label in
        if pass { checks += 1 } else { fail8t(label) }
    })
    runStage8tHeldReaderChecks(makeInput: { input($0, preference: $1, chat: false) }, check: { pass, label in
        if pass { checks += 1 } else { fail8t(label) }
    })
    print("  8t reader checks added: \(checks - before8t)")

    try check((try route(B.build(v2Input("테라로 돌려")))).hasPrefix("openai_codex/gpt-6.1-terra/"),
              "D3: terra has no tiered model, so \"테라로 돌려\" binds gpt-6.1-terra")

    // ---- Stage 6 (S6-3, 2026-11-22): a family word alone never binds a legacy model -----
    // gpt-6-sol and the 5.6 family (STAGE6-PLAN S6-1) are offered beside the current models; "sol", "luna",
    // "terra" and their Korean words never select one of them, tiered or not; the exact id or a
    // version-qualified name binds exactly that model.
    let legacyCodex = ["gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"]
    for model in legacyCodex + ["gpt-5.6-sol[1m]"] {
        let family = ["sol", "luna", "terra"].first { RoutingIntent.model(model, belongsTo: $0) }!
        try check(ModelTiers.legacyFromFamilyWord(model, family: family) && !ModelTiers.legacyFromFamilyWord(model, family: "astra"),
                  "S6-3: \(model) is legacy for its family word \(family) only")
    }
    for (model, family) in [("gpt-6.1-sol", "sol"), ("gpt-6.1-terra", "terra"), ("gpt-6-luna", "luna"),
                            ("claude-haiku-4-5-20251001", "haiku"), ("gpt-daybreak-blue-latest", "daybreak"), ("claude-opus-5-5", "opus")] {
        try check(!ModelTiers.legacyFromFamilyWord(model, family: family), "S6-3: \(model) keeps its family word \(family)")
    }
    try check(ModelTiers.legacyFromFamilyWords.isSuperset(of: legacyCodex) &&
              !ModelTiers.legacyFromFamilyWords.contains("claude-haiku-4-5-20251001") &&
              !ModelTiers.legacyFromFamilyWords.contains("gpt-daybreak-blue-latest") &&
              ModelTiers.legacyFromFamilyWords.allSatisfy { ModelTiers.claudeAliasPins.values.contains($0) == false },
              "S6-3: the set holds the legacy models, never an alias pin or Daybreak")
    func legacyInput(_ request: String, v2 enabled: Bool = true) -> B.Input {
        var value = offering(offering(offering(offering(lineupInput(request), "codex", "gpt-5.6-sol", terraEfforts, rank: 9),
                                               "codex", "gpt-5.6-terra", terraEfforts, rank: 10),
                                      "codex", "gpt-5.6-luna", ["low", "medium", "high", "xhigh", "max"], rank: 11),
                             "codex", "gpt-daybreak-blue-latest", terraEfforts, rank: 12)
        if enabled { value.routingIntentPolicyVersion = C.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
        return value
    }
    // G6-T (2026-11-22): gpt-6-sol, gpt-5.6-sol (workhorse) and gpt-5.6-luna (fast) are tiered; gpt-5.6-terra and Daybreak
    // stay untiered. Every legacy row is offered at that classification, nothing is flagged, and Auto binds what it bound.
    func classifiedOffer(_ output: B.Output, _ model: String) -> Bool {
        offers(output, model) && output.modelTiers[model] == ModelTiers.tier(of: model)?.rawValue &&
            !reasons(output).contains { $0.contains("unclassified_model") || $0.contains("model_unavailable") }
    }
    try check(["gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-luna"].allSatisfy { ModelTiers.tier(of: $0) != nil } &&
              ModelTiers.tier(of: "gpt-5.6-terra") == nil && ModelTiers.tier(of: "gpt-daybreak-blue-latest") == nil,
              "G6-T: the three legacy models that passed are tiered; gpt-5.6-terra and Daybreak are not")
    let legacyAuto = try B.build(legacyInput("Explain the login function", v2: false))
    try check(legacyCodex.allSatisfy { classifiedOffer(legacyAuto, $0) } && untieredOffer(legacyAuto, "gpt-daybreak-blue-latest") &&
              (try routes(legacyAuto)) == baseRoutes,
              "S6-3: an Auto catalog offers every legacy row at its classification and binds what it bound without them")
    let legacyCodexOrder = legacyAuto.candidates.filter { $0["quota_pool"] as? String == "openai_codex" }.map { $0["model"] as! String }
    try check(Array(NSOrderedSet(array: legacyCodexOrder)) as? [String] == ["gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol",
                                                                            "gpt-6-luna", "gpt-5.6-luna", "gpt-6.2-sol", "gpt-6.2-astra",
                                                                            "gpt-6.1-terra", "gpt-5.6-terra", "gpt-daybreak-blue-latest"],
              "G6-T: within a tier the current model leads its legacy sibling; untiered rows follow: \(Array(NSOrderedSet(array: legacyCodexOrder)))")
    // The legacy reading (persisted tasks) reads fewer family phrases than v2 ("솔 써줘", "sol로 돌려" and
    // "luna로 설명해줘" name no family there, unchanged since d01fffc4): such a request is Auto in that reading,
    // which offers the legacy rows untiered as above; every phrase it does read as a family word gets the filter.
    var legacyReadingFamilies: [String] = []
    for (request, family) in [("솔 써줘", "sol"), ("sol로 돌려", "sol"), ("루나로 돌려", "luna"), ("luna로 설명해줘", "luna"),
                              ("테라로 돌려", "terra"), ("use terra for this", "terra")] {
        for enabled in [true, false] {
            let out = try B.build(legacyInput(request, v2: enabled))
            let offered = out.candidates.compactMap { $0["model"] as? String }
            let reading = enabled ? out.intentV2?.modelFamily : RoutingIntent.parse(request).modelFamily
            if !enabled, reading == nil {
                try check(legacyCodex.allSatisfy { classifiedOffer(out, $0) } && (try routes(out)) == (try routes(B.build(lineupInput(request)))),
                          "S6-3: \"\(request)\" names no family in the legacy reading, so it is Auto there: \(Set(offered).sorted())")
                continue
            }
            if !enabled { legacyReadingFamilies.append(request) }
            try check(reading == family && !offered.contains { ModelTiers.legacyFromFamilyWords.contains($0) } &&
                      offered.allSatisfy { RoutingIntent.model($0, belongsTo: family) },
                      "S6-3: \"\(request)\" (\(enabled ? "v2" : "legacy") reading) never offers a legacy model: \(Set(offered).sorted())")
        }
    }
    try check(legacyReadingFamilies == ["루나로 돌려", "테라로 돌려", "use terra for this"],
              "S6-3: the legacy reading's family phrases are the ones it has always read: \(legacyReadingFamilies)")
    // Lead decision S6-L27 (release 6b fix round 2): the legacy reading applies v2's exact-id resolution, so a
    // version-qualified legacy name (v2 rewrites "5.6 루나" to its id) binds that exact model there too, as v2 does
    // (below); the bare family word keeps the legacy reading and S6-3 (above). Before S6-L27 the version was dropped
    // and the request got the family's current model.
    let versionedLegacyReading = try B.build(legacyInput("5.6 루나로 돌려", v2: false))
    let versionedModels = Set(versionedLegacyReading.candidates.compactMap { $0["model"] as? String })
    try check(RoutingIntent.parse("5.6 루나로 돌려").modelFamily == "luna" && versionedModels == ["gpt-5.6-luna"],
              "S6-3 / S6-L27: the legacy reading of \"5.6 루나로 돌려\" binds the exact gpt-5.6-luna, as v2 does: \(versionedModels.sorted())")
    // With the family's current model cooling, the family word holds; it never falls to a legacy sibling.
    var solCooling = legacyInput("솔 써줘"); solCooling.codexQuotaBackoffModels = ["gpt-6.1-sol"]
    let solCoolingOut = try B.build(solCooling)
    try check(solCoolingOut.candidates.isEmpty && reasons(solCoolingOut).contains { $0.contains("explicit_constraint_unavailable") } &&
              (try route(solCoolingOut)).hasPrefix("error:"),
              "S6-3: \"솔 써줘\" with gpt-6.1-sol cooling holds, never gpt-6-sol or gpt-5.6-sol: \(reasons(solCoolingOut))")
    var lunaCooling = legacyInput("루나로 돌려"); lunaCooling.codexQuotaBackoffModels = ["gpt-6-luna"]
    try check((try B.build(lunaCooling)).candidates.isEmpty, "S6-3: \"루나로 돌려\" with gpt-6-luna cooling holds, never gpt-5.6-luna")
    // The exact id and a version-qualified name bind exactly the legacy model.
    for (request, model) in [("use gpt-5.6-sol", "gpt-5.6-sol"), ("gpt-5.6-terra로 돌려", "gpt-5.6-terra"), ("use gpt-6-sol reasoning:max", "gpt-6-sol"),
                             ("5.6 sol로 돌려", "gpt-5.6-sol"), ("5.6 루나로 돌려", "gpt-5.6-luna"), ("5.6 테라로 돌려", "gpt-5.6-terra"),
                             ("gpt 6 sol로 돌려", "gpt-6-sol"), ("use gpt 5.6 luna for this", "gpt-5.6-luna")] {
        var named = legacyInput(request); named.codexQuotaBackoffModels = ["gpt-6.1-sol", "gpt-6-luna"]
        let out = try B.build(named)
        try check(out.intentV2?.exactModel == model && (try route(out)).hasPrefix("openai_codex/\(model)/"),
                  "S6-3: \"\(request)\" binds \(model): \(out.intentV2?.exactModel ?? "none")")
    }

    // Release 6b (lead decision S6-L15 B): the marker of a new direct `os1 run`. Before 6b the CLI sent none: the
    // catalog read the v1 family word "sol" and S6-3 removed the named model, so it ran gpt-6.1-sol@low.
    let cliRequest = "gpt-5.6-sol로 돌려. 리즈닝 low. 안녕이라고만 답해줘."
    let cliMarker = RCCRoutingIntentIngress.versionForDirectRun(existing: nil, taskID: nil, requireReadOnly: false, agentChild: false,
                                                                fanoutChild: false, provider: "auto", request: cliRequest)
    var cliInput = legacyInput(cliRequest, v2: false)
    cliInput.routingIntentPolicyVersion = cliMarker; cliInput.enableRoutingIntentV2 = true
    let cliOut = try B.build(cliInput)
    try check(cliMarker == C.RoutingIntentV2.version && cliOut.intentV2?.exactModel == "gpt-5.6-sol" &&
              (try route(cliOut)).hasPrefix("openai_codex/gpt-5.6-sol/low"),
              "S6-L15 B: a new direct CLI task naming gpt-5.6-sol binds gpt-5.6-sol at low: \(try route(cliOut))")
    // Unmarked (the pre-6b CLI), the v1 reading kept only the family word "sol" and S6-3 dropped the named model
    // (live 2026-11-22 it ran gpt-6.1-sol@low). Lead decision S6-L27 (fix round 2): the v1 reading now applies v2's
    // exact-id resolution, so the unmarked request binds the named gpt-5.6-sol at low too.
    let unmarkedOut = try B.build(legacyInput(cliRequest, v2: false))
    try check(unmarkedOut.intentV2 == nil && (try route(unmarkedOut)).hasPrefix("openai_codex/gpt-5.6-sol/low"),
              "S6-L15 B / S6-L27: the same request unmarked binds gpt-5.6-sol at low through the legacy reading: \(try route(unmarkedOut)) \(reasons(unmarkedOut))")

    // ---- Stage 6 (S6-4, 2026-11-22): the pool reference is the routing-law reference -----
    // Never "the first frontier model in native order": the policy reference's row (its id, a native suffix,
    // or the Claude alias pinned to it) or R9's stand-in; without its row the pool records reference_unavailable.
    for (provider, model, names) in [("codex", "gpt-6-astra", true), ("codex", "gpt-6-astra[1m]", true), ("claude", "claude-fable-5-1", true),
                                     ("claude", "claude-fable-5-1[1m]", true), ("claude", "fable", true), ("codex", "gpt-6.2-astra", false),
                                     ("claude", "claude-fable-5-2", false), ("codex", "gpt-6.1-sol", false), ("claude", "claude-opus-5-5", false),
                                     ("codex", "fable", false), ("claude", "gpt-6-astra", false)] {
        try check(B.namesPolicyReference(provider: provider, model: model) == names,
                  "S6-4: \(model) \(names ? "names" : "does not name") the \(provider) routing-law reference")
    }
    try check(RoutingLaw.references == ["codex": "gpt-6-astra", "claude": "claude-fable-5-1"] &&
              B.Input(taskID: "t", requestSHA256: C.digest(Data("t".utf8)), request: "t", providerPreference: "auto",
                      requireReadOnly: true, hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64),
                      now: now, showCodex: true, chatLaneEligible: false, profiles: []).policyReferences == RoutingLaw.references,
              "S6-4: production reads RoutingLaw.references")
    // A frontier-tiered model that is not the policy reference never serves: the pool is reference_unavailable.
    var otherReference = referenceInput(); otherReference.policyReferences = ["codex": "gpt-7-astra", "claude": "claude-fable-5-1"]
    let otherReferenceOut = try B.build(otherReference)
    try check(reasons(otherReferenceOut) == ["codex:reference_unavailable:1"] && (try routes(otherReferenceOut)) == baseRoutes &&
              otherReferenceOut.candidates.contains { $0["model"] as? String == "gpt-6-astra" },
              "S6-4: gpt-6-astra (frontier) is offered but never stands in for another policy reference: \(reasons(otherReferenceOut))")
    var noClaudeReference = referenceInput(); noClaudeReference.policyReferences = ["codex": "gpt-6-astra", "claude": "claude-fable-9"]
    let noClaudeReferenceOut = try B.build(noClaudeReference)
    try check(reasons(noClaudeReferenceOut) == ["claude:reference_unavailable:1"] &&
              (try route(noClaudeReferenceOut)).hasPrefix("openai_codex/gpt-6-astra/max/route_reference"),
              "S6-4: a Claude pool without its policy reference holds; the Codex reference serves: \(reasons(noClaudeReferenceOut)) \((try? route(noClaudeReferenceOut)) ?? "")")
    // The Claude alias pinned to the reference names it: a native list with only the "fable" row serves.
    var aliasOnly = referenceInput()
    aliasOnly.profiles = aliasOnly.profiles.map { profile in
        var value = profile; if value.model == "claude-fable-5-1" { value.model = "fable" }; return value }
    aliasOnly.claudeModels = aliasOnly.claudeModels.map { native in
        native.model == "claude-fable-5-1" ? .init(model: "fable", supportedEfforts: native.supportedEfforts, nativeRank: native.nativeRank) : native }
    let aliasOnlyOut = try B.build(aliasOnly)
    try check(reasons(aliasOnlyOut).isEmpty && tuples(aliasOnlyOut).first == "claude/fable/low/read_only",
              "S6-4: the fable alias (pinned to claude-fable-5-1) is the Claude reference row: \(reasons(aliasOnlyOut))")

    // ---- Review fix 1 (D5): the D-C fallback, kept under test ---------------
    // Production's pending set is empty since stage 3a; the mechanism stays
    // for the next model whose tuples the route core does not authorize yet.
    // These are the c83f4896 D-C assertions verbatim, against a fixture-local
    // pending set ({gpt-6.1-terra}) injected through the builder input.
    do {
        // ---- Lead decision D-C (2026-11-17): a model pending route core --------
        // gpt-6.1-terra ships its cx_61terra_* profiles, but the installed gateway
        // does not authorize those tuples until the route core is deployed
        // (TERRA-DEPLOY-PLAN.md), so a bound Terra row could only end as a held
        // task. No catalog offers it (Auto, named, an explicit route test), and
        // an owner request naming it resolves: another offered model it names
        // (gpt-5.6-terra for "terra"), else the Auto catalog, never an explained
        // empty hold. The named profiles are recorded as model_unavailable.
        let pending: Set<String> = ["gpt-6.1-terra"]
        try check(ModelTiers.isPendingRouteCore("gpt-6.1-terra", in: pending) &&
                  ModelTiers.isPendingRouteCore("gpt-6.1-terra[1m]", in: pending) && !ModelTiers.isPendingRouteCore("gpt-5.6-terra", in: pending) &&
                  !ModelTiers.isPendingRouteCore("gpt-6.1-sol", in: pending) && ModelTiers.classification(of: "gpt-6.1-terra") == .knownUntiered &&
                  ModelTiers.tier(of: "gpt-6.1-terra") == nil,
                  "D-C: gpt-6.1-terra is the one model pending route core, still known untiered")
        let terraEfforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
        func withTerra(_ base: B.Input, olderNative: Bool = true) -> B.Input {
            var value = offering(base, "codex", "gpt-6.1-terra", terraEfforts, rank: 2)
            value.pendingRouteCore = pending
            if olderNative { return offering(value, "codex", "gpt-5.6-terra", terraEfforts, rank: 8) }
            value.profiles += terraEfforts.map { B.Profile(action: "k14_gpt-5.6-terra_\($0)", provider: "codex", model: "gpt-5.6-terra", effort: $0) }
            return value
        }
        func offersTerra61(_ output: B.Output) -> Bool { output.candidates.contains { $0["model"] as? String == "gpt-6.1-terra" } }
        // Absent from every catalog: Auto gives the same bytes as without its
        // profiles (as before they shipped); an explicit route test has no row.
        let autoTerra = try B.build(withTerra(referenceInput()))
        let autoNoTerra = try B.build(offering(referenceInput(), "codex", "gpt-5.6-terra", terraEfforts, rank: 8))
        try check(!offersTerra61(autoTerra) &&
                  (try B.catalogData(autoTerra, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))) ==
                    (try B.catalogData(autoNoTerra, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))) &&
                  (try routes(autoTerra)) == (try routes(autoNoTerra)),
                  "D-C: an Auto catalog offers no gpt-6.1-terra row and equals the catalog without its profiles: \(reasons(autoTerra))")
        var routeTestTerra = withTerra(referenceInput()); routeTestTerra.explicitRouteSurfaces = ["codex", "claude"]
        let routeTestOut = try B.build(routeTestTerra)
        try check(!offersTerra61(routeTestOut) && !routeTestOut.candidates.isEmpty,
                  "D-C: an explicit route test offers no gpt-6.1-terra row")
        // The owner names Terra. At c83f4896 the family kept its offered model, gpt-5.6-terra; since stage 6
        // (S6-3, 2026-11-22) a family word never selects a legacy model, so with gpt-6.1-terra pending "terra"
        // names nothing that can run and the request resolves as Auto (as `onlyNew` below), never a hold.
        for request in ["테라로 돌려", "terra 모델로 설명해줘", "use terra for this"] {
            let named = try B.build(withTerra(referenceInput(request)))
            let bound = try route(named)
            try check(B.intent(withTerra(referenceInput(request))).modelFamily == "terra" && named.intent.isEmpty &&
                      !named.candidates.isEmpty && reasons(named).contains("codex:model_unavailable:6") &&
                      !reasons(named).contains { $0.contains("explicit_constraint_unavailable") } &&
                      !bound.hasPrefix("error:") && !bound.contains("terra"),
                      "D-C/S6-3: \"\(request)\" with gpt-6.1-terra pending resolves as Auto, never gpt-5.6-terra, never a hold: \(reasons(named)) \(bound)")
        }
        // No other offered model of the family: the request routes as Auto (the
        // family word dropped), with the named profiles recorded, not held.
        let onlyNew = withTerra(referenceInput("테라로 돌려"), olderNative: false)
        let fallback = try B.build(onlyNew)
        let fallbackData = try B.catalogData(fallback, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
        let fallbackBound = try route(fallback)
        try check(fallback.intent.isEmpty && !fallback.candidates.isEmpty &&
                  !fallback.candidates.contains { ($0["model"] as? String ?? "").contains("terra") } &&
                  reasons(fallback).contains("codex:model_unavailable:12") &&
                  !reasons(fallback).contains { $0.contains("explicit_constraint_unavailable") } &&
                  !String(decoding: fallbackData, as: UTF8.self).contains("routing_intent") &&
                  !fallbackBound.hasPrefix("error:") && !fallbackBound.contains("terra"),
                  "D-C: \"테라로 돌려\" with no runnable Terra model resolves as Auto, never a hold: \(reasons(fallback)) \(fallbackBound)")
        try check(B.providersToProbe(onlyNew) == ["codex", "claude"],
                  "D-C: a request naming a pending model probes what its Auto fallback needs: \(B.providersToProbe(onlyNew))")
        // Only a pending name widens the probe: a family constraint on an offered
        // model still probes its own provider, Terra's profiles notwithstanding.
        try check(B.providersToProbe(withTerra(referenceInput("opus로 돌려"))) == ["claude"],
                  "D-C: a constraint naming an offered family probes only its provider: \(B.providersToProbe(withTerra(referenceInput("opus로 돌려"))))")
        // The exact model (intent v2): dropped, an effort word kept.
        var exactTerra = withTerra(referenceInput("use gpt-6.1-terra reasoning:max"))
        exactTerra.routingIntentPolicyVersion = C.RoutingIntentV2.version; exactTerra.enableRoutingIntentV2 = true
        let exactTerraOut = try B.build(exactTerra)
        let exactTerraBound = try route(exactTerraOut)
        try check(RoutingIntent.parseV2("use gpt-6.1-terra reasoning:max", knownModelIDs: Set(exactTerra.profiles.map(\.model))).exactModel ==
                    "gpt-6.1-terra" && exactTerraOut.intentV2?.exactModel == nil &&
                  exactTerraOut.intentV2?.modelFamily == nil && exactTerraOut.intentV2?.effort == "max" &&
                  !exactTerraOut.candidates.isEmpty && exactTerraOut.candidates.allSatisfy { $0["effort"] as? String == "max" } &&
                  !offersTerra61(exactTerraOut) && reasons(exactTerraOut).contains("codex:model_unavailable:6") &&
                  !exactTerraBound.hasPrefix("error:") && !exactTerraBound.contains("terra"),
                  "D-C: an exact gpt-6.1-terra pin resolves on the other max rows, never a hold: \(reasons(exactTerraOut)) \(exactTerraBound)")
        // An explicit route's own Terra word: kept while gpt-5.6-terra is
        // offered, dropped (the route keeps its surface) when nothing else is.
        var routeWord = withTerra(referenceInput(), olderNative: false)
        routeWord.explicitRouteSurfaces = ["codex"]; routeWord.explicitRouteIntents = [RoutingIntent(effort: nil, modelFamily: "terra")]
        var routeWordOlder = withTerra(referenceInput())
        routeWordOlder.explicitRouteSurfaces = ["codex"]; routeWordOlder.explicitRouteIntents = [RoutingIntent(effort: nil, modelFamily: "terra")]
        let routeWordOut = try B.build(routeWord), routeWordOlderOut = try B.build(routeWordOlder)
        try check(routeWordOut.explicitRouteIntents == [RoutingIntent()] && reasons(routeWordOut).contains("codex:model_unavailable:12") &&
                  !offersTerra61(routeWordOut) &&
                  routeWordOlderOut.explicitRouteIntents == [RoutingIntent(effort: nil, modelFamily: "terra")] &&
                  reasons(routeWordOlderOut).contains("codex:model_unavailable:6") && !offersTerra61(routeWordOlderOut),
                  "D-C: an explicit route's Terra word keeps an offered Terra model, else its surface")
    }

    // ---- Build 407-g: the per-kind table end to end -----------------------
    // The host facts this builder emits (owner_scope, chat_lane_eligible,
    // request_class) drive the real JS host plan (R7) and admission law (R0):
    // with the shipped empty class table and no contract, every kind binds its
    // pool's frontier reference at the native ceiling, before any dispatch.
    func kind(_ request: String, owner: C.Scope, chat: Bool = false, material: Bool = false, write: Bool = false,
              explicit: [String]? = nil) throws -> String {
        var value = referenceInput(request)
        value.ownerScope = owner; value.chatLaneEligible = chat; value.hasMaterialRefs = material
        value.requireReadOnly = !write; value.explicitRouteSurfaces = explicit
        let output = try B.build(value)
        return try javascriptHostRoute(B.catalogData(output, taskID: "task-fixture", requestSHA256: C.digest(Data(request.utf8))),
                                       request: request, now: now, write: write, material: material, explicit: explicit)
    }
    let perKind: [(String, String, String)] = [
        ("chat_explanatory", try kind("co가 무슨 뜻이야?", owner: .readOnly, chat: true),
         "chat_explanatory|node_0=claude-chat/claude-fable-5-1/max/read_only/admitted_reference_uncertified"),
        ("text_operation", try kind("Translate into English: 오늘 회의는 3시에 시작합니다.", owner: .workspaceWrite, chat: true),
         "text_operation|node_0=claude-chat/claude-fable-5-1/max/read_only/admitted_reference_uncertified"),
        ("readonly_lookup", try kind("What does the interval rule in this workspace mean?", owner: .readOnly),
         "readonly_lookup|node_0=claude/claude-fable-5-1/max/read_only/admitted_reference_uncertified"),
        ("readonly_material", try kind("Summarize the attached notes.", owner: .readOnly, material: true),
         "readonly_material|node_0=claude/claude-fable-5-1/max/read_only/admitted_reference_uncertified"),
        ("writer", try kind("Fix the login bug in Sources/App.swift", owner: .workspaceWrite, write: true),
         "writer|node_0=claude/claude-fable-5-1/max/workspace_write/admitted_reference_uncertified"),
        ("explicit_route", try kind("Codex한테 interval 규칙, Claude Code한테 merge 규칙.", owner: .readOnly,
                                    explicit: ["codex", "claude"]),
         "explicit_route|requested-1=codex/gpt-6-astra/max/read_only/admitted_reference_owner_words," +
            "requested-2=claude/claude-fable-5-1/max/read_only/admitted_reference_owner_words"),
    ]
    for (name, actual, expected) in perKind {
        try check(actual == expected, "per-kind table (407-g): \(name) binds its reference from the builder's own facts: \(actual)")
    }

    // ---- Source incident 2026-10-19 (build 405): one refused refresh ------
    // Claude was last observed 4 minutes ago (session 9% used, weekly 3%);
    // the refresh after it got HTTP 429. Codex is fresh with 10% left until
    // a reset five days out. Build 405 emitted every Claude row with null
    // quota, so a standard node bound Codex at 10%. The retained observation
    // is now a discounted estimate with its true observedAt, valid for ten
    // minutes from observation: Claude stays dispatchable and wins the pool.
    var refusedRefresh = referenceInput()
    refusedRefresh.claudeQuota = BackendHealth.QuotaSnapshot(accountID: "acct-claude", observedAt: now.addingTimeInterval(-240),
        source: .claudeNative, windows: [
            .init(bucket: "session", usedPercent: 9, resetsAt: now.addingTimeInterval(3 * 3600)),
            .init(bucket: "weekly_all", usedPercent: 3, resetsAt: now.addingTimeInterval(5 * 86_400))])
    refusedRefresh.codexQuota = quota("acct-codex", used: 90, resetIn: 5 * 24)
    let refusedOut = try B.build(refusedRefresh)
    let refusedRow = refusedOut.candidates.first { $0["model"] as? String == "claude-sonnet-5-5" }
    let refusedFraction = refusedRow?["quota_remaining_fraction"] as? Double
    try check(refusedFraction.map { abs($0 - (91 - 2 * 240.0 / 60) / 100) < 1e-9 } == true &&
              refusedRow?["quota_observed_at_ms"] as? Int64 == Int64(now.addingTimeInterval(-240).timeIntervalSince1970 * 1000) &&
              refusedRow?["quota_valid_until_ms"] as? Int64 == Int64(now.addingTimeInterval(360).timeIntervalSince1970 * 1000) &&
              refusedOut.quotaScores["claude-sonnet-5-5"] != nil,
              "a retained Claude observation is a discounted, dated, valid estimate with a pool score: \(String(describing: refusedRow))")
    _ = try C.decodeCatalog(B.catalogData(refusedOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))))
    try check((try routes(refusedOut))[1].hasPrefix("anthropic_shared/"),
              "the reference binds the Claude pool (83% est.) over Codex at 10%: \((try? routes(refusedOut)) ?? [])")
    var unknownClaudeInput = refusedRefresh; unknownClaudeInput.claudeQuota = nil
    try check((try routes(try B.build(unknownClaudeInput)))[1].hasPrefix("openai_codex/"),
              "the build-405 failure reproduced: unknown Claude quota spends the scarce pool: \((try? routes(try B.build(unknownClaudeInput))) ?? [])")
    var expired = refusedRefresh; expired.now = now.addingTimeInterval(400)
    try check(try B.build(expired).candidates.filter { $0["quota_pool"] as? String == "anthropic_shared" }
                .allSatisfy { $0["quota_remaining_fraction"] is NSNull && $0["quota_valid_until_ms"] is NSNull },
              "an observation older than ten minutes is unknown again")

    // ---- Native reference ceiling: cheap-first routing remains cheap ------
    // This is a deterministic regression fixture, not a new provider claim.
    // Native capabilities and signed profiles must BOTH authorize execution.
    var nativeCeiling = referenceInput(preference: "codex")
    nativeCeiling.profiles.append(.init(action: "x_astra_ultra", provider: "codex", model: "gpt-6-astra", effort: "ultra"))
    nativeCeiling.codexModels = nativeCeiling.codexModels.map { model in
        model.slug == "gpt-6-astra" ? .init(slug: model.slug, supportedEfforts: model.supportedEfforts + ["ultra"], priority: model.priority) : model
    }
    let nativeCeilingOut = try B.build(nativeCeiling)
    try check(nativeCeilingOut.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty &&
              nativeCeilingOut.candidates.contains { $0["model"] as? String == "gpt-6-luna" && $0["effort"] as? String == "low" } &&
              nativeCeilingOut.candidates.contains { $0["model"] as? String == "gpt-6.1-sol" && $0["effort"] as? String == "medium" } &&
              nativeCeilingOut.candidates.contains { $0["model"] as? String == "gpt-6-astra" && $0["effort"] as? String == "ultra" },
              "adding a real ultra reference keeps cheap tier rows and all execution constraints")
    try check(try routes(nativeCeilingOut) == ["openai_codex/gpt-6-luna/low/route_tier>gpt-6-astra",
        "openai_codex/gpt-6-astra/ultra/route_reference"],
              "a certified descent stays cheap, guarded by native ultra; the reference uses native ultra, not fixed max")
    let nativeCeilingData = try B.catalogData(nativeCeilingOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
    try check((try C.decodeCatalog(nativeCeilingData)).candidates.contains { $0.model == "gpt-6-astra" && $0.effort == .ultra },
              "native ultra catalog roundtrips the unchanged strict wire contract")

    var missingSignedCeiling = nativeCeiling
    missingSignedCeiling.profiles.removeAll { $0.model == "gpt-6-astra" && $0.effort == "ultra" }
    let missingSignedOut = try B.build(missingSignedCeiling)
    try check(missingSignedOut.candidates.contains { $0["model"] as? String == "gpt-6-astra" && $0["effort"] as? String == "max" } &&
              reasons(missingSignedOut) == ["codex:reference_unavailable:2"] &&
              (try route(missingSignedOut)) == "error:no_dispatchable_candidate:read_only:reference_unavailable" &&
              (try route(missingSignedOut, "certified")) == "error:no_dispatchable_candidate:read_only:reference_unavailable",
              "native ultra without signed ultra holds the reference and every descent below it (R9); max is not a silent weaker reference")
    var explicitLow = nativeCeiling
    explicitLow.request = "use low reasoning"
    let explicitLowOut = try B.build(explicitLow)
    try check(explicitLowOut.intent.effort == "low" && explicitLowOut.candidates.allSatisfy { $0["effort"] as? String == "low" } &&
              reasons(explicitLowOut).contains { $0.contains("reference_unavailable") },
              "an explicit low effort is never upgraded to native ultra; unsupported frontier low is held")
    explicitLow.profiles.append(.init(action: "x_astra_low", provider: "codex", model: "gpt-6-astra", effort: "low"))
    explicitLow.codexModels = explicitLow.codexModels.map { model in
        model.slug == "gpt-6-astra" ? .init(slug: model.slug, supportedEfforts: model.supportedEfforts + ["low"], priority: model.priority) : model
    }
    let supportedLow = try B.build(explicitLow)
    try check(supportedLow.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty && supportedLow.candidates.allSatisfy { $0["effort"] as? String == "low" } &&
              (try route(supportedLow)) == "openai_codex/gpt-6-astra/low/route_explicit",
              "native + signed explicit low remains low even with native ultra available")

    var unsupportedUltra = nativeCeiling
    unsupportedUltra.codexModels = unsupportedUltra.codexModels.map { model in
        .init(slug: model.slug, supportedEfforts: model.supportedEfforts.filter { $0 != "ultra" }, priority: model.priority)
    }
    let unsupportedAuto = try B.build(unsupportedUltra)
    try check(!unsupportedAuto.candidates.contains { $0["effort"] as? String == "ultra" } &&
              reasons(unsupportedAuto) == ["codex:model_unavailable:1"] &&
              (try route(unsupportedAuto)) == "openai_codex/gpt-6-astra/max/route_reference",
              "a signed but native-unsupported ultra is not invented; the actual supported ceiling is max")
    unsupportedUltra.request = "use ultra reasoning"
    let unsupportedExact = try B.build(unsupportedUltra)
    try check(unsupportedExact.candidates.isEmpty && reasons(unsupportedExact).contains("codex:model_unavailable:1") &&
              reasons(unsupportedExact).contains { $0.contains("explicit_constraint_unavailable") },
              "an explicit unavailable ultra holds instead of silently executing max")
    var unknownEffort = nativeCeiling
    unknownEffort.profiles.append(.init(action: "x_astra_future", provider: "codex", model: "gpt-6-astra", effort: "future"))
    unknownEffort.codexModels = unknownEffort.codexModels.map { model in
        .init(slug: model.slug, supportedEfforts: model.supportedEfforts + ["future"], priority: model.priority)
    }
    let unknownOut = try B.build(unknownEffort)
    try check(!unknownOut.candidates.contains { $0["effort"] as? String == "future" } &&
              reasons(unknownOut) == ["codex:model_unavailable:1"] &&
              (try C.decodeCatalog(B.catalogData(unknownOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))))
                .candidates.allSatisfy { $0.effort.rawValue != "future" } &&
              (try route(unknownOut)) == "openai_codex/gpt-6-astra/ultra/route_reference",
              "unknown native/signed effort names are held, never ranked or contract-poisoning")
    var ultraExhausted = nativeCeiling
    ultraExhausted.codexQuotaExhaustedModels = ["gpt-6-astra"]
    let ultraExhaustedOut = try B.build(ultraExhausted)
    try check(reasons(ultraExhaustedOut) == ["codex:quota_zero:3", "codex:reference_unavailable:3"] &&
              (try route(ultraExhaustedOut)) == "error:no_dispatchable_candidate:read_only:reference_unavailable" &&
              (try route(ultraExhaustedOut, "certified")) == "error:no_dispatchable_candidate:read_only:reference_unavailable",
              "quota-exhausted native maximum has no weaker reference substitute, and no descent runs without it")

    // Native ceiling metadata is exact, optional and non-authoritative for
    // permissions: it can hold a missing tuple, never manufacture that tuple.
    let ceilingCatalog = try C.decodeCatalog(nativeCeilingData)
    try check(ceilingCatalog.nativeReferenceEfforts == nativeCeilingOut.nativeReferenceEfforts &&
              ceilingCatalog.nativeReferenceEfforts?["codex"]?["gpt-6-astra"] == "ultra" &&
              (try C.decodeCatalog(C.encode(ceilingCatalog))) == ceilingCatalog,
              "fresh native ceiling metadata roundtrips without changing candidate identity")
    var legacyCeiling = ceilingCatalog; legacyCeiling.nativeReferenceEfforts = nil
    try check(!String(decoding: try C.encode(legacyCeiling), as: UTF8.self).contains("native_reference_efforts") &&
              (try C.decodeCatalog(C.encode(legacyCeiling))).nativeReferenceEfforts == nil,
              "older catalogs without native evidence remain decodable, not retrospectively attested")
    func ceilingMutation(_ field: Any) throws -> Data {
        var value = try JSONSerialization.jsonObject(with: nativeCeilingData) as! [String: Any]
        value["native_reference_efforts"] = field
        return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
    for (name, field): (String, Any) in [
        ("null", NSNull()), ("array", []), ("unknown provider", ["local": ["gpt-6-astra": "ultra"]]),
        ("non-object provider", ["codex": []]), ("unknown model", ["codex": ["not-offered": "ultra"]]),
        ("unknown effort", ["codex": ["gpt-6-astra": "future", "gpt-6.1-sol": "max", "gpt-6-luna": "max", "gpt-6-sol": "max"]]),
        ("numeric effort", ["codex": ["gpt-6-astra": 9]]),
        ("missing coverage", ["codex": ["gpt-6-astra": "ultra"]]),
        ("forged lower ceiling", ["codex": ["gpt-6-astra": "max", "gpt-6.1-sol": "max", "gpt-6-luna": "max", "gpt-6-sol": "max"]]),
        ("orphan provider", ["codex": nativeCeilingOut.nativeReferenceEfforts["codex"]!, "claude": [:]])
    ] {
        do { _ = try C.decodeCatalog(ceilingMutation(field)); try check(false, "invalid native ceiling accepted: \(name)") }
        catch { checks += 1 }
    }
    var oversizedNative: [String: String] = [:]
    for index in 0...256 { oversizedNative["model-\(index)"] = "max" }
    do { _ = try C.decodeCatalog(ceilingMutation(["codex": oversizedNative])); try check(false, "oversize native map accepted") }
    catch { checks += 1 }
    var missingFamilyCeiling = missingSignedCeiling
    missingFamilyCeiling.request = "astra로 돌려"
    let missingFamilyOut = try B.build(missingFamilyCeiling)
    try check(missingFamilyOut.intent.modelFamily == "astra" && missingFamilyOut.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty &&
              missingFamilyOut.nativeReferenceEfforts["codex"]?["gpt-6-astra"] == "ultra" &&
              (try route(missingFamilyOut)) == "error:no_dispatchable_candidate:read_only:deep",
              "naming a family without an effort cannot silently lower its native ultra reference to signed max")

    var aliasCeiling = referenceInput("fable로 돌려", preference: "claude")
    aliasCeiling.claudeModels = [.init(model: "fable", supportedEfforts: ["low", "max"], nativeRank: 0),
        .init(model: "claude-fable-5-1", supportedEfforts: ["low", "max", "ultra"], nativeRank: 0)]
    aliasCeiling.profiles = [.init(action: "a_alias_max", provider: "claude", model: "fable", effort: "max"),
        .init(action: "b_full_low", provider: "claude", model: "claude-fable-5-1", effort: "low"),
        .init(action: "b_full_max", provider: "claude", model: "claude-fable-5-1", effort: "max")]
    let aliasMissingOut = try B.build(aliasCeiling)
    try check(aliasMissingOut.nativeReferenceEfforts == ["claude": ["fable": "ultra", "claude-fable-5-1": "ultra"]] &&
              !aliasMissingOut.candidates.contains { $0["effort"] as? String == "ultra" } &&
              (try route(aliasMissingOut)) == "error:no_dispatchable_candidate:read_only:deep",
              "observed aliases share native ceiling; alias max never hides unsigned full-ID ultra")
    aliasCeiling.profiles.append(.init(action: "b_full_ultra", provider: "claude", model: "claude-fable-5-1", effort: "ultra"))
    let aliasAvailableOut = try B.build(aliasCeiling)
    try check((try route(aliasAvailableOut)) == "anthropic_shared/claude-fable-5-1/ultra/route_explicit" &&
              !aliasAvailableOut.candidates.contains { $0["model"] as? String == "fable" && $0["effort"] as? String == "ultra" },
              "a real full-ID ultra executes; metadata does not fabricate alias ultra capability")

    var mixedRoutes = aliasCeiling
    mixedRoutes.request = "Route two tasks"
    mixedRoutes.explicitRouteSurfaces = ["claude", "claude"]
    mixedRoutes.explicitRouteIntents = [.init(modelFamily: "fable"), .init(effort: "max", modelFamily: "sonnet")]
    mixedRoutes.profiles.removeAll { $0.effort == "ultra" }
    mixedRoutes.profiles.append(.init(action: "s_sonnet_max", provider: "claude", model: "sonnet", effort: "max"))
    mixedRoutes.claudeModels.append(.init(model: "sonnet", supportedEfforts: ["low", "max"], nativeRank: 1))
    let mixedOut = try B.build(mixedRoutes)
    let mixedData = try B.catalogData(mixedOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
    // Lead decision S6-L20 (release 6b fix round 2): an explicit route test
    // now records the pool's reference hold too (Fable 5.1's native ultra has
    // no signed row); each route's own words still decide its route.
    try check(mixedOut.exclusions.filter { !C.Exclusion.informational.contains($0.reason) }.map { "\($0.provider):\($0.reason)" } ==
                ["claude:reference_unavailable"] &&
              (try javascriptRoute(mixedData, now: now, explicitRoutes: ["claude", "claude"], routeIndex: 0)) ==
                "error:no_dispatchable_candidate:read_only:deep" &&
              (try javascriptRoute(mixedData, now: now, explicitRoutes: ["claude", "claude"], routeIndex: 1)) ==
                "anthropic_shared/sonnet/max/route_explicit",
              "mixed same-pool fan-out: missing family ceiling holds only that route; exact other-family max runs")
    mixedRoutes.explicitRouteIntents = [.init(effort: "max", modelFamily: "fable"), .init(effort: "max", modelFamily: "sonnet")]
    let exactMixedData = try B.catalogData(B.build(mixedRoutes), taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
    try check((try javascriptRoute(exactMixedData, now: now, explicitRoutes: ["claude", "claude"], routeIndex: 0)) ==
                "anthropic_shared/claude-fable-5-1/max/route_explicit",
              "an explicit lower max request remains exact even when native ceiling is ultra")

    // ---- Production-shaped Claude pool (2026-10-15) -----------------------
    // The 85-profile production set's Claude rows: build 383 added medium and high
    // for claude-opus-5-5, claude-sonnet-5-5 and claude-fable-5-1, and
    // claude-haiku-4-5-20251001 at effort "none" (cl_haiku45_none). Native rows
    // as the CLI 2.1.290 initialize inventory lists them (opus, fable 5.1,
    // sonnet, haiku); haiku's row has no effort control, so its one level is
    // "none" (ModelAvailability.claudeRows). Each name keeps only its own
    // configured efforts, as the host's configured catalog does.
    func productionClaude(_ request: String = "Explain the login function", readOnly: Bool = true) -> B.Input {
        var value = input(request, preference: "claude", chat: false, readOnly: readOnly)
        let all = ["low", "medium", "high", "xhigh", "max"]
        value.profiles = [("fable51", "claude-fable-5-1"), ("opus55", "claude-opus-5-5"), ("sonnet55", "claude-sonnet-5-5")]
            .flatMap { name, model in all.map { B.Profile(action: "cl_\(name)_\($0)", provider: "claude", model: model, effort: $0) } } + [
            .init(action: "cl_fable_low", provider: "claude", model: "fable", effort: "low"),
            .init(action: "cl_fable_xhigh", provider: "claude", model: "fable", effort: "xhigh"),
            .init(action: "cl_fable_max", provider: "claude", model: "fable", effort: "max"),
            .init(action: "cl_opus_xhigh", provider: "claude", model: "opus", effort: "xhigh"),
            .init(action: "cl_opus_max", provider: "claude", model: "opus", effort: "max"),
            .init(action: "cl_sonnet_medium", provider: "claude", model: "sonnet", effort: "medium"),
            .init(action: "cl_haiku45_none", provider: "claude", model: "claude-haiku-4-5-20251001", effort: "none"),
            .init(action: "os1_exact", provider: "local", model: "local-deterministic", effort: "none")]
        value.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: all, nativeRank: 0),
            .init(model: "opus", supportedEfforts: ["xhigh", "max"], nativeRank: 0),
            .init(model: "claude-fable-5-1", supportedEfforts: all, nativeRank: 1),
            .init(model: "fable", supportedEfforts: ["low", "xhigh", "max"], nativeRank: 1),
            .init(model: "sonnet", supportedEfforts: ["medium"], nativeRank: 2),
            .init(model: "claude-sonnet-5-5", supportedEfforts: all, nativeRank: 2),
            .init(model: "claude-haiku-4-5-20251001", supportedEfforts: ["none"], nativeRank: 3)]
        value.claudeQuota = claudeWindows(fableUsed: nil)
        return value
    }
    func writeRoutes(_ output: B.Output) throws -> [String] {
        let data = try B.catalogData(output, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
        return try ["certified", "reference"].map { try javascriptRoute(data, admission: $0, now: now, scope: "workspace_write") }
    }
    let production = try B.build(productionClaude())
    let haikuRows = production.candidates.filter { $0["model"] as? String == "claude-haiku-4-5-20251001" }
    try check(haikuRows.count == 1 && haikuRows[0]["effort"] as? String == "none" && haikuRows[0]["scope"] as? String == "read_only" &&
              production.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty && production.modelTiers["claude-haiku-4-5-20251001"] == "fast" &&
              production.modelTiers["claude-opus-5-5"] == "workhorse" && production.modelTiers["claude-fable-5-1"] == "frontier",
              "the effortless haiku row is one read-only candidate at effort none, tiered fast: \(tuples(production))")
    try check(try C.decodeCatalog(B.catalogData(production, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))))
                .candidates.contains { $0.model == "claude-haiku-4-5-20251001" && $0.exactConfig.effort == .none },
              "a Claude row at effort none passes the strict Swift catalog contract")
    try check(try routes(production) == ["anthropic_shared/claude-haiku-4-5-20251001/none/route_tier>claude-fable-5-1",
        "anthropic_shared/claude-fable-5-1/max/route_reference"],
              "a certified read-only descent runs haiku at none, escalating once to fable 5.1 at max; every other node is the reference: \((try? routes(production)) ?? [])")
    let productionWrite = try B.build(productionClaude(writeRequest, readOnly: false))
    let writes = try writeRoutes(productionWrite)
    try check(writes.allSatisfy { !$0.contains("haiku") && !$0.hasPrefix("error") } &&
              writes == ["anthropic_shared/claude-fable-5-1/max/route_reference", "anthropic_shared/claude-fable-5-1/max/route_reference"],
              "a writer is never certified: it binds the reference writer row, never haiku (R5): \(writes)")
    let productionMedium = try B.build(productionClaude("use medium reasoning"))
    try check(B.intent(productionClaude("use medium reasoning")) == RoutingIntent(effort: "medium") &&
              !productionMedium.candidates.contains { $0["model"] as? String == "claude-haiku-4-5-20251001" } &&
              (try routes(productionMedium)).allSatisfy { !$0.contains("haiku") && !$0.hasPrefix("error") },
              "an owner effort word excludes haiku, which cannot honour it: \(tuples(productionMedium)) \((try? routes(productionMedium)) ?? [])")
    let productionHaiku = try B.build(productionClaude("haiku로 돌려"))
    try check(B.intent(productionClaude("haiku로 돌려")) == RoutingIntent(modelFamily: "haiku") &&
              tuples(productionHaiku) == ["claude/claude-haiku-4-5-20251001/none/read_only"] &&
              (try routes(productionHaiku)).allSatisfy { $0.hasPrefix("anthropic_shared/claude-haiku-4-5-20251001/none/") },
              "the family word 'haiku' admits the effortless row and runs it: \(tuples(productionHaiku)) \((try? routes(productionHaiku)) ?? [])")
    var nearlyInput = referenceInput(); nearlyInput.claudeQuota = claudeWindows(fableUsed: 97)
    let nearly = try B.build(nearlyInput)
    // The reference ranks pools by the frontier model's own quota; a certified
    // descent binds a lower tier and ranks pools by THAT model's quota
    // (quota_scores, R11): Claude's sonnet has 85% left with 4h to reset,
    // Codex's luna 60% over 48h.
    try check(tuples(nearly).first == "codex/gpt-6-astra/medium/read_only" &&
              (try routes(nearly)) == ["anthropic_shared/claude-sonnet-5-5/low/route_tier>claude-fable-5-1",
                "openai_codex/gpt-6-astra/max/route_reference"],
              "a nearly exhausted frontier model ranks its pool by that model for the reference only: \(tuples(nearly)) \((try? routes(nearly)) ?? [])")
    let nearlyScores = try C.decodeCatalog(B.catalogData(nearly, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))).quotaScores
    try check(nearlyScores?["claude-fable-5-1"] == 7_500_000 && nearlyScores?["claude-sonnet-5-5"] == 212_500_000 &&
              nearlyScores?["gpt-6-luna"] == 12_500_000 && nearlyScores?["gpt-6-astra"] == 12_500_000,
              "quota_scores: share x the model's own remaining / hours to its own reset, parts per billion: \(nearlyScores ?? [:])")
    var zeroInput = referenceInput(); zeroInput.claudeQuota = claudeWindows(fableUsed: 100)
    let fableZero = try B.build(zeroInput)
    try check(!fableZero.candidates.contains { $0["model"] as? String == "claude-fable-5-1" } &&
              fableZero.candidates.contains { $0["model"] as? String == "claude-opus-5-5" } &&
              reasons(fableZero) == ["claude:quota_zero:3", "claude:reference_unavailable:3"] &&
              (try route(fableZero)) == "openai_codex/gpt-6-astra/max/route_reference" &&
              (try route(fableZero, "certified")) == "anthropic_shared/claude-sonnet-5-5/low/route_tier>gpt-6-astra",
              "a quota_zero frontier model is no reference; a descent in its pool escalates to the other pool's: \(reasons(fableZero)) \((try? routes(fableZero)) ?? [])")
    var cooledInput = referenceInput(); cooledInput.claudeQuotaBackoffFamilies = ["fable"]
    let cooled = try B.build(cooledInput)
    try check(reasons(cooled) == ["claude:quota_backoff:3", "claude:reference_unavailable:3"] &&
              (try route(cooled)) == "openai_codex/gpt-6-astra/max/route_reference" &&
              B.providersToProbe(cooledInput) == ["claude", "codex"],
              "a cooled frontier family serves no deep work: \(tuples(cooled)) \(reasons(cooled))")
    // Host-shaped input: the general Codex catalog drops a slug whose own
    // bucket is exhausted. Kept and marked exhausted, it still explains the
    // pool's reference_unavailable; the workhorse never stands in for deep work.
    var hostCodex = referenceInput()
    let astra = B.CodexModel(slug: "gpt-6-astra", supportedEfforts: ["medium", "max"], priority: 1)
    let available = hostCodex.codexModels.filter { $0.slug != "gpt-6-astra" }
    let shaped = B.codexInventory(available: available, quotaExcluded: [astra])
    try check(shaped.models == available + [astra] && shaped.quotaExhausted == ["gpt-6-astra"] &&
              B.codexInventory(available: available + [astra], quotaExcluded: [astra]).quotaExhausted.isEmpty,
              "host Codex inventory keeps a quota-excluded slug, marked exhausted")
    hostCodex.codexModels = shaped.models; hostCodex.codexQuotaExhaustedModels = shaped.quotaExhausted
    hostCodex.claudeQuota = claudeWindows(fableUsed: 100)
    let hostCodexOut = try B.build(hostCodex)
    try check(reasons(hostCodexOut) == ["claude:quota_zero:3", "claude:reference_unavailable:3",
                                        "codex:quota_zero:2", "codex:reference_unavailable:2"] &&
              (try route(hostCodexOut)) == "error:no_dispatchable_candidate:read_only:reference_unavailable" &&
              (try route(hostCodexOut, "certified")) == "error:no_dispatchable_candidate:read_only:reference_unavailable",
              "no frontier anywhere: nothing runs, not even a certified descent (R9, R12): \(reasons(hostCodexOut)) \((try? routes(hostCodexOut)) ?? [])")
    var hostCodexOnly = hostCodex; hostCodexOnly.claudeQuota = claudeWindows(fableUsed: nil)
    let hostCodexOnlyOut = try B.build(hostCodexOnly)
    try check(!hostCodexOnlyOut.candidates.contains { $0["model"] as? String == "gpt-6-astra" } &&
              (try route(hostCodexOnlyOut)) == "anthropic_shared/claude-fable-5-1/max/route_reference",
              "the other pool's frontier runs deep work, never gpt-6.1-sol: \(tuples(hostCodexOnlyOut))")
    // Host-shaped Claude input: the host passes the configured inventory
    // (cooled family included). Under a Claude preference a cooled frontier
    // family leaves an explained Claude-only catalog with no deep work.
    var hostClaude = referenceInput(preference: "claude"); hostClaude.claudeQuotaBackoffFamilies = ["fable"]
    let hostClaudeOut = try B.build(hostClaude)
    let hostClaudeData = try B.catalogData(hostClaudeOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
    try check(reasons(hostClaudeOut) == ["claude:quota_backoff:3", "claude:reference_unavailable:3"] &&
              (try C.decodeCatalog(hostClaudeData)).exclusions?.map(\.reason) == ["quota_backoff", "reference_unavailable"] &&
              (try route(hostClaudeOut)) == "error:no_dispatchable_candidate:read_only:reference_unavailable" &&
              (try route(hostClaudeOut, "certified")) == "error:no_dispatchable_candidate:read_only:reference_unavailable",
              "a cooled frontier family under a Claude preference holds every node, explained: \(reasons(hostClaudeOut))")
    try check(B.build(referenceInput(preference: "claude")).candidates.first?["model"] as? String == "claude-fable-5-1",
              "before the rejection the Claude preference's first row is its frontier reference")
    // An effort-only owner word fixes the reference those words leave: the
    // frontier at that effort, certified or not (R10).
    let medium = try B.build(referenceInput("use medium reasoning"))
    try check(B.intent(referenceInput("use medium reasoning")) == RoutingIntent(effort: "medium") &&
              tuples(medium) == ["claude/sonnet/medium/read_only", "codex/gpt-6-astra/medium/read_only",
                                 "codex/gpt-6.1-sol/medium/read_only"] &&
              reasons(medium) == ["claude:reference_unavailable:3"] &&
              // Claude's fable has no medium profile, so Codex's astra medium.
              (try routes(medium)) == ["openai_codex/gpt-6-astra/medium/route_explicit",
                "openai_codex/gpt-6-astra/medium/route_explicit"],
              "an effort word runs a frontier model at it, never a host-chosen lower model: \(tuples(medium)) \(reasons(medium))")
    // "최대 리즈닝" (max): the frontier at max. The previous-generation
    // gpt-6-sol max row never runs.
    let koreanMax = try B.build(referenceInput("최대 리즈닝으로 해줘"))
    try check(B.intent(referenceInput("최대 리즈닝으로 해줘")) == RoutingIntent(effort: "max") &&
              koreanMax.candidates.allSatisfy { $0["effort"] as? String == "max" } &&
              (try routes(koreanMax)) == ["anthropic_shared/claude-fable-5-1/max/route_explicit",
                "anthropic_shared/claude-fable-5-1/max/route_explicit"],
              "max reasoning runs the frontier at max, certified or not: \((try? routes(koreanMax)) ?? [])")
    let mediumClaudeOut = try B.build(referenceInput("use medium reasoning", preference: "claude"))
    try check(tuples(mediumClaudeOut) == ["claude/sonnet/medium/read_only"] &&
              reasons(mediumClaudeOut) == ["claude:reference_unavailable:3"] &&
              (try route(mediumClaudeOut)) == "error:no_dispatchable_candidate:read_only:reference_unavailable",
              "under a Claude preference the frontier model lacking the effort holds deep work: \(reasons(mediumClaudeOut))")
    // An explicit model family is its own route: no reference rule applies.
    var sonnetFamily = referenceInput("소네트로 돌려"); sonnetFamily.profiles.removeAll { $0.provider == "codex" }
    let sonnetOut = try B.build(sonnetFamily)
    try check(B.intent(sonnetFamily) == RoutingIntent(modelFamily: "sonnet") && sonnetOut.exclusions.filter { $0.reason != "unprofiled_native_model" }.isEmpty &&
              tuples(sonnetOut) == ["claude/sonnet/medium/read_only", "claude/claude-sonnet-5-5/low/read_only"] &&
              // This native Sonnet row supports max, but its signed profiles
              // offer only low/medium. Neither medium nor an alias can stand
              // in as the family's reference, certified or not (R10).
              (try routes(sonnetOut)) == ["error:no_dispatchable_candidate:read_only:deep",
                "error:no_dispatchable_candidate:read_only:deep"],
              "a named family holds its missing native reference ceiling: \(tuples(sonnetOut)) \((try? routes(sonnetOut)) ?? [])")
    // An explicit route test: each route's OWN words travel per route,
    // aligned with the original list (build 378 review); none means absent.
    var perRoute = referenceInput("1+1 Codex한테. 최대 리즈닝으로 3+3 Claude Code한테")
    perRoute.explicitRouteSurfaces = ["codex", "claude"]
    perRoute.explicitRouteIntents = [RoutingIntent.parse("1+1"), RoutingIntent.parse("최대 리즈닝으로 해줘")]
    let perRouteData = try B.catalogData(B.build(perRoute), taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8)))
    let perRouteCatalog = try C.decodeCatalog(perRouteData)
    try check(perRouteCatalog.explicitRouteIntents == [nil, .init(effort: "max", modelFamily: nil)] &&
              perRouteCatalog.routingIntent == nil && (try C.decodeCatalog(C.encode(perRouteCatalog))) == perRouteCatalog,
              "explicit_route_intents carries each route's own words, null for a route with none")
    // What the doc says about route words, checked on the real splitter and
    // parser: a fan-out part must be bare arithmetic, so a sentence whose part
    // carries its own effort or model words is not split into named routes,
    // and a bare family before the payload is no model word.
    try check(RouteFanout.plan("1+1 Codex한테. 3+3 Claude Code한테.")?.targets.map(\.payload) == ["1+1", "3+3"] &&
              RouteFanout.plan("최대 리즈닝으로 1+1 Codex한테. 3+3 Claude Code한테.") == nil &&
              RouteFanout.plan("astra로 돌려 1+1 Codex한테. 3+3 Claude Code한테.") == nil &&
              RoutingIntent.parse("astra로 돌려 1+1") == .init(effort: nil, modelFamily: "astra") &&
              RoutingIntent.parse("astra로 1+1").isEmpty,
              "route words: worded parts are not split; \"astra로 돌려\" names astra, a bare \"astra로\" names nothing")
    var wordless = perRoute; wordless.explicitRouteIntents = [RoutingIntent(), RoutingIntent()]
    try check(!String(decoding: try B.catalogData(B.build(wordless), taskID: "task-fixture",
                                                  requestSHA256: C.digest(Data("r".utf8))), as: UTF8.self)
                .contains("explicit_route_intents") &&
              !String(decoding: try B.catalogData(B.build(referenceInput()), taskID: "task-fixture",
                                                  requestSHA256: C.digest(Data("r".utf8))), as: UTF8.self)
                .contains("explicit_route_intents"),
              "no route words, or no explicit route test: no explicit_route_intents")
    // Both build-378 review fields are optional and strictly checked.
    func mutated(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: perRouteData) as! [String: Any]
        change(&object); return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
    for (name, data) in [
        ("nine route intents", try mutated { $0["explicit_route_intents"] = Array(repeating: NSNull(), count: 9) }),
        ("an empty route intent", try mutated { $0["explicit_route_intents"] = [["effort": NSNull(), "model_family": NSNull()], NSNull()] }),
        ("a negative score", try mutated { $0["quota_scores"] = ["gpt-6-astra": -1] }),
        ("a score above one", try mutated { $0["quota_scores"] = ["gpt-6-astra": 1_000_000_001] }),
        ("a score for a model not offered", try mutated { $0["quota_scores"] = ["gpt-9": 5] }),
        ("an unknown field", try mutated { $0["route_scores"] = [:] as [String: Any] })] {
        do { _ = try C.decodeCatalog(data); try check(false, "accepted \(name)") } catch { checks += 1 }
    }
    var older = try JSONSerialization.jsonObject(with: perRouteData) as! [String: Any]
    older.removeValue(forKey: "explicit_route_intents"); older.removeValue(forKey: "quota_scores")
    let olderCatalog = try C.decodeCatalog(JSONSerialization.data(withJSONObject: older, options: [.sortedKeys]))
    try check(olderCatalog.explicitRouteIntents == nil && olderCatalog.quotaScores == nil,
              "an older catalog without the new fields still decodes")
    // An explicit route test keeps its former candidate set. Lead decision
    // S6-L20 (release 6b fix round 2): it is no longer exempt from the
    // reference rule: the pool whose reference row is absent (quota zero)
    // records reference_unavailable, as Auto does.
    var explicitReference = zeroInput; explicitReference.explicitRouteSurfaces = ["claude"]
    let explicitReferenceOut = try B.build(explicitReference)
    try check(explicitReferenceOut.candidates.contains { $0["model"] as? String == "claude-sonnet-5-5" } &&
              reasons(explicitReferenceOut).contains("claude:reference_unavailable:3"),
              "an explicit route test records the reference hold (S6-L20): \(reasons(explicitReferenceOut))")

    // ---- GPT is never emitted --------------------------------------------
    for preference in ["auto", "codex", "claude", "claude-chat", "gpt-chat", "chatgpt"] {
        for readOnly in [true, false] {
            let out = try B.build(input(preference: preference, readOnly: readOnly))
            try check(!out.candidates.contains { ["gpt-chat", "chatgpt"].contains($0["surface"] as? String ?? "") },
                      "no GPT surface for preference \(preference)")
        }
    }
    let gptPreference = try B.build(input(preference: "gpt-chat"))
    try check(Set(gptPreference.candidates.map { $0["surface"] as! String }) == ["codex"] &&
              reasons(gptPreference).contains("codex:gpt_dropped:1"), "a stored GPT preference runs on Codex, recorded as gpt_dropped")
    try check(B.normalizedPreference("chatgpt") == "codex" && B.admits(preference: "gpt-chat", surface: "codex") &&
              !B.admits(preference: "auto", surface: "gpt-chat") && !B.admits(preference: "codex", surface: "gpt-chat") &&
              !B.admits(preference: "auto", surface: "chatgpt"), "GPT surfaces are admitted by no preference")
    try check(B.admits(preference: "claude", surface: "claude-chat") && B.admits(preference: "claude", surface: "claude") &&
              !B.admits(preference: "claude-chat", surface: "claude") && !B.admits(preference: "codex", surface: "claude") &&
              !B.admits(preference: "local", surface: "codex"), "preference admission table")

    // ---- Capacity --------------------------------------------------------
    let zeroCodex = try B.build(input(plan: .init(codex: 0, claude: 100)))
    try check(!zeroCodex.candidates.contains { $0["quota_pool"] as? String == "openai_codex" } &&
              reasons(zeroCodex).contains("codex:capacity_zero:5"), "a 0% pool is excluded under Auto")
    try check(B.providersToProbe(input(plan: .init(codex: 0, claude: 100))) == ["claude"], "a 0% pool is never probed")
    let namedCodex = try B.build(input(preference: "codex", plan: .init(codex: 0, claude: 100)))
    try check(namedCodex.candidates.count == 10 && !reasons(namedCodex).contains { $0.contains("capacity_zero") },
              "an explicitly named provider overrides its 0% capacity")
    var shared = input(plan: .init(codex: 100, claude: 1))
    shared.codexQuota = quota("acct-codex", used: 50, resetIn: 10)
    try check(try B.build(shared).pools.first?.pool == "openai_codex", "capacity share weighs the pool score")
    // An explicit route test names its providers: a 0% pool a route names is
    // still offered (and probed), while an unnamed 0% pool stays excluded.
    let fanoutText = "1+1 Codex한테. 2+2 Claude Code한테. 라우팅 시켜서 답변 받아와"
    var explicitZero = input(fanoutText, plan: .init(codex: 0, claude: 100))
    explicitZero.explicitRouteSurfaces = ["codex", "claude"]
    let explicitZeroOut = try B.build(explicitZero)
    try check(explicitZeroOut.candidates.contains { $0["quota_pool"] as? String == "openai_codex" } &&
              !reasons(explicitZeroOut).contains { $0.contains("capacity_zero") } &&
              B.providersToProbe(explicitZero) == ["codex", "claude"], "a route naming a 0% provider keeps it: \(reasons(explicitZeroOut))")
    var explicitClaudeOnly = explicitZero; explicitClaudeOnly.explicitRouteSurfaces = ["claude-chat"]
    try check(reasons(try B.build(explicitClaudeOnly)).contains("codex:capacity_zero:5"),
              "a 0% provider no route names stays excluded")
    // Authorization: the server denies 0%, so a named 0% provider is sent at
    // 100; an unnamed one is refused before any request.
    try check(B.authorizationCapacity(nil, provider: "codex", preference: "auto", explicitSurfaces: nil) == .init(codex: 100, claude: 100) &&
              B.authorizationCapacity(.init(codex: 0, claude: 100), provider: "codex", preference: "codex", explicitSurfaces: nil) == .init(codex: 100, claude: 100) &&
              B.authorizationCapacity(.init(codex: 0, claude: 100), provider: "codex", preference: "gpt-chat", explicitSurfaces: nil) == .init(codex: 100, claude: 100) &&
              B.authorizationCapacity(.init(codex: 0, claude: 40), provider: "codex", preference: "auto", explicitSurfaces: ["codex"]) == .init(codex: 100, claude: 40) &&
              B.authorizationCapacity(.init(codex: 0, claude: 100), provider: "codex", preference: "auto", explicitSurfaces: nil) == nil &&
              B.authorizationCapacity(.init(codex: 70, claude: 0), provider: "claude", preference: "claude-chat", explicitSurfaces: nil) == .init(codex: 70, claude: 100) &&
              B.authorizationCapacity(.init(codex: 30, claude: 60), provider: "claude", preference: "auto", explicitSurfaces: nil) == .init(codex: 30, claude: 60),
              "authorization capacity: named 0% is sent at 100, unnamed 0% is refused, any other plan unchanged")
    // Every catalog-admitted row gets a positive authorization capacity.
    let admittedCases: [(String, [String]?, C.CapacityPlan)] = [("codex", nil, .init(codex: 0, claude: 100)),
        ("auto", ["codex", "claude"], .init(codex: 0, claude: 100)), ("claude", nil, .init(codex: 100, claude: 0)),
        ("claude-chat", nil, .init(codex: 100, claude: 0)), ("auto", nil, .init(codex: 0, claude: 100))]
    for (preference, explicitSurfaces, plan) in admittedCases {
        var value = input(preference: preference, plan: plan)
        value.explicitRouteSurfaces = explicitSurfaces
        for row in try B.build(value).candidates {
            let provider = row["quota_pool"] as? String == "openai_codex" ? "codex" : "claude"
            let plan = B.authorizationCapacity(value.capacityPlan, provider: provider, preference: preference,
                                               explicitSurfaces: explicitSurfaces)
            try check(plan.map { provider == "codex" ? $0.codex > 0 : $0.claude > 0 } == true,
                      "admitted \(provider) row authorizes with a positive capacity under \(preference)")
        }
    }

    // ---- Explicit intent -------------------------------------------------
    let intents: [(String, String?, String?)] = [
        ("opus max로 해줘", "max", "opus"), ("최대 리즈닝으로 해줘", "max", nil), ("리즈닝 최대로", "max", nil),
        ("울트라로 돌려", "ultra", nil), ("xhigh로 해", "xhigh", nil), ("extra high reasoning please", "xhigh", nil),
        ("reasoning: high", "high", nil), ("추론 높게 해서 답해", "high", nil), ("중간 추론으로", "medium", nil),
        ("최소 리즈닝으로", "low", nil), ("minimal reasoning", "low", nil), ("리즈닝 낮게", "low", nil),
        ("gpt-6-sol로 해줘", nil, "sol"), ("fable 5.1 모델로", nil, "fable"), ("소네트로 돌려", nil, "sonnet"),
        ("루나한테 시켜", nil, "luna"), ("use daybreak model", nil, "daybreak"), ("sol 모델 high로", "high", "sol"),
        ("opus 말고 sonnet으로 돌려", nil, "sonnet"), ("terra/xhigh", "xhigh", "terra"), ("astra 6 써줘", nil, "astra"),
        // Incidental words are not constraints.
        ("max file size를 알려줘", nil, nil), ("높은 건물 사진 찾아줘", nil, nil), ("솔직히 말해서 어때", nil, nil),
        ("솔로로 해", nil, nil), ("ultra-wide 모니터 추천", nil, nil), ("max reasoning 말고 그냥 해", nil, nil),
        ("opus랑 sonnet 비교해줘", nil, nil), ("ultracode 설명해줘", nil, nil), ("solve this puzzle", nil, nil),
        ("테라바이트 단위로 계산해", nil, nil), ("opus max 아니면 high reasoning", nil, "opus"),
        // Talking about a setting, or an ordinary noun, is not a constraint.
        ("what is the max thinking budget for claude?", nil, nil),
        ("summarize the max reasoning tokens setting in config", nil, nil),
        ("클로드 최대 리즈닝 설정이 뭐야?", nil, nil), ("Codex xhigh 지원해?", nil, nil),
        ("this is a high effort task, please fix the bug", nil, nil),
        ("explain the terra luna 2.0 crash", nil, nil), ("use astra db to store the sessions", nil, nil),
        ("answer with haiku please", nil, nil), ("write a review of Fable 3", nil, nil),
        ("fable 5.1 vs opus 비교해줘", nil, nil), ("is xhigh supported here", nil, nil),
        // A directive still wins over a setting word in the same clause.
        ("최대 리즈닝으로 이 설정 파일 고쳐줘", "max", nil), ("use max reasoning to fix the config", "max", nil),
        ("this is urgent, use high reasoning", "high", nil), ("xhigh로 config 고쳐", "xhigh", nil),
        ("claude opus로 해", nil, "opus"), ("최대 리즈닝으로 해줄 수 있어?", "max", nil),
        // A task noun later in an ordinary instruction is not a question
        // about the setting, and "Do …" is an imperative.
        ("max reasoning: refactor the config loader", "max", nil),
        ("xhigh reasoning, add support for the new token API", "xhigh", nil),
        ("high reasoning: fix the rate limits handling", "high", nil),
        ("Do a max reasoning pass over this diff", "max", nil),
        ("맥스 리즈닝, 이 함수 뭐하는지 설명해", "max", nil), ("최대 리즈닝 써서 뭐가 문제인지 찾아줘", "max", nil),
        ("최대 리즈닝: 설정 파일 로더 리팩터링해", "max", nil), ("최대 리즈닝을 설정해줘", "max", nil),
        ("최대 리즈닝 쓸 수 있어?", "max", nil),
        // A question about the setting itself still sets nothing.
        ("do you support max reasoning?", nil, nil), ("max reasoning이 필요할까?", nil, nil),
        ("opus max 가격이 얼마야?", nil, nil),
        // Saying the effort is not wanted never asks for it.
        ("최대 리즈닝 필요 없어, 간단히 답해", nil, nil), ("max reasoning 안 써도 돼", nil, nil),
        ("최대 리즈닝까지 할 필요는 없어", nil, nil), ("최대 추론은 과해, 그냥 답해", nil, nil),
        ("고민 많이 하지 말고, 최대 리즈닝 안 해도 돼", nil, nil),
        ("max reasoning not needed, just answer briefly", nil, nil), ("max reasoning is unnecessary here", nil, nil),
        // An effort word that describes a noun, or follows an article or a
        // possessive, is not a request about this run (review round 4).
        ("This is a low effort change: rename foo to bar in utils.js", nil, nil),
        ("Add a docstring; this is a low effort fix", nil, nil),
        ("Our app has a minimal thinking mode toggle; fix the bug where it crashes", nil, nil),
        ("Summarize this paper on high reasoning models", nil, nil),
        ("Our ultra thinking mode crashes on launch; fix it", nil, nil),
        ("the max reasoning feature is broken, fix it", nil, nil), ("우리 앱의 울트라 thinking 모드가 꺼져, 고쳐줘", nil, nil),
        ("최대 리즈닝 모드로 해줘", "max", nil), ("use a high reasoning pass for this", "high", nil),
        ("high reasoning 필요 없는 간단한 질문", nil, nil), ("no need for max reasoning here", nil, nil),
        ("최대 리즈닝으로 안 되는 버그 고쳐", "max", nil),
        // A generic verb names a model when the family ends the phrase or a
        // version/"for"/"to" follows; a version then a particle is a directive.
        ("Use Opus 5.5 for this review", nil, "opus"), ("opus 5.5로 리뷰해줘", nil, "opus"),
        ("run this on sonnet 5", nil, "sonnet"), ("use sonnet for this", nil, "sonnet"),
        ("Do a deep review using opus", nil, "opus"), ("switch to fable", nil, "fable"),
        ("run it on opus please", nil, "opus"), ("comment on sonnet 18", nil, nil), ("write a poem with haiku", nil, nil),
        // Asking about or describing a model is not running on it, unless the
        // sentence also says to run on it.
        ("what is claude opus?", nil, nil), ("Claude Opus 5.5 출시일 알려줘", nil, nil),
        ("Claude Opus의 장점을 설명해줘", nil, nil), ("explain the claude sonnet model pricing", nil, nil),
        ("GPT-6 Sol 모델이 뭐가 좋아?", nil, nil), ("gpt-5.6-luna 모델 컨텍스트 창 크기?", nil, nil),
        ("claude opus로 이 함수 설명해줘", nil, "opus"), ("use opus to explain this function", nil, "opus"),
    ]
    for (text, effort, family) in intents {
        let parsed = RoutingIntent.parse(text)
        try check(parsed.effort == effort && parsed.modelFamily == family,
                  "intent \(text) -> \(parsed.effort ?? "nil")/\(parsed.modelFamily ?? "nil")")
    }
    try check(RoutingIntent.model("gpt-6.1-sol", belongsTo: "sol") && !RoutingIntent.model("gpt-consol", belongsTo: "sol") &&
              RoutingIntent.model("claude-fable-5-1", belongsTo: "fable"), "a family matches a whole model token")
    // A question about a Claude model on the Codex tile still runs on Codex:
    // it is not a family constraint that empties the catalog.
    let question = try B.build(input("what is claude opus?", preference: "codex"))
    try check(!question.candidates.isEmpty && question.candidates.allSatisfy { $0["quota_pool"] as? String == "openai_codex" } &&
              !reasons(question).contains { $0.contains("explicit_constraint_unavailable") },
              "a model question is not a constraint: \(reasons(question))")
    // Saying max is not needed sets no constraint: all native-supported
    // signed efforts stay available, without forcing an expensive selection.
    let notNeeded = try B.build(input("최대 리즈닝 필요 없어, 간단히 답해"))
    try check(!notNeeded.candidates.isEmpty && notNeeded.intent.isEmpty &&
              notNeeded.candidates.contains { $0["effort"] as? String == "max" } &&
              notNeeded.candidates.contains { $0["effort"] as? String == "ultra" },
              "a negated effort is no constraint; native-supported ultra remains: \(tuples(notNeeded))")
    let opusMax = try B.build(input("opus max로 해줘"))
    try check(!opusMax.candidates.isEmpty && opusMax.candidates.allSatisfy { $0["model"] as? String == "claude-opus-5-5" &&
              $0["effort"] as? String == "max" }, "explicit model+effort keeps exactly that tuple: \(tuples(opusMax))")
    // Max reasoning keeps every max row (build 378): the class then picks
    // the tier at max. Codex offers no frontier model here, so it says so.
    let korean = try B.build(input("최대 리즈닝으로 해줘"))
    try check(korean.candidates.allSatisfy { $0["effort"] as? String == "max" } &&
              Set(korean.candidates.map { $0["model"] as! String }) == ["fable", "claude-opus-5-5", "gpt-5.6-luna"] &&
              reasons(korean) == ["codex:reference_unavailable:1"],
              "Korean max reasoning keeps the max rows, explained: \(tuples(korean)) \(reasons(korean))")
    var koreanTop = input("최대 리즈닝으로 해줘")
    koreanTop.claudeModels = [.init(model: "fable", supportedEfforts: ["low", "xhigh", "max"]),
                              .init(model: "claude-opus-5-5", supportedEfforts: ["xhigh", "max"]),
                              .init(model: "sonnet", supportedEfforts: ["medium"])]
    koreanTop.codexModels = [.init(slug: "gpt-5.6-luna", supportedEfforts: ["low", "medium", "high", "xhigh", "max"], priority: 0),
                             .init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"], priority: 1)]
    let koreanTopOut = try B.build(koreanTop)
    try check(!koreanTopOut.candidates.isEmpty && koreanTopOut.candidates.allSatisfy { $0["effort"] as? String == "max" } &&
              Set(koreanTopOut.candidates.map { $0["model"] as! String }) == ["fable", "claude-opus-5-5", "gpt-5.6-luna"] &&
              tuples(koreanTopOut).first { $0.hasPrefix("claude") } == "claude-chat/fable/max/read_only",
              "Korean max reasoning keeps only max rows, the top model first: \(tuples(koreanTopOut))")
    let ultra = try B.build(input("울트라로 돌려"))
    try check(!ultra.candidates.isEmpty && ultra.candidates.allSatisfy { $0["effort"] as? String == "ultra" && $0["model"] as? String == "gpt-6-sol" },
              "Korean Ultra directive keeps only ultra rows")
    // The explicit constraint travels with the catalog, so the host names the
    // route explicit and may bind the ultra effort the owner asked for.
    let ultraData = try B.catalogData(ultra, taskID: "task-fixture", requestSHA256: C.digest(Data("울트라로 돌려".utf8)))
    let ultraObject = try JSONSerialization.jsonObject(with: ultraData) as! [String: Any]
    try check((ultraObject["routing_intent"] as? [String: Any])?["effort"] as? String == "ultra" &&
              (ultraObject["routing_intent"] as? [String: Any])?["model_family"] is NSNull,
              "routing_intent carries both keys, null when unset")
    let ultraCatalog = try C.decodeCatalog(ultraData)
    try check(ultraCatalog.routingIntent == .init(effort: "ultra", modelFamily: nil) &&
              (try C.decodeCatalog(C.encode(ultraCatalog))) == ultraCatalog &&
              String(decoding: try C.encode(ultraCatalog), as: UTF8.self).contains(#""model_family":null"#),
              "routing_intent decodes and re-encodes with explicit nulls")
    let opusIntent = try C.decodeCatalog(B.catalogData(try B.build(input("opus max로 해줘")), taskID: "task-fixture",
        requestSHA256: C.digest(Data("opus max로 해줘".utf8))))
    try check(opusIntent.routingIntent == .init(effort: "max", modelFamily: "opus"), "an effort and a family travel together")
    for bad in [C.RoutingIntentConstraint(effort: nil, modelFamily: nil), .init(effort: "none", modelFamily: nil),
                .init(effort: "max", modelFamily: "Opus 5"), .init(effort: "ultracode", modelFamily: nil)] {
        var invalid = ultraCatalog; invalid.routingIntent = bad
        do { _ = try C.decodeCatalog(C.encode(invalid)); try check(false, "invalid routing_intent accepted: \(bad)") }
        catch { checks += 1 }
    }
    var extraIntent = ultraObject
    extraIntent["routing_intent"] = ["effort": "ultra", "model_family": NSNull(), "guess": "max"]
    do { _ = try C.decodeCatalog(JSONSerialization.data(withJSONObject: extraIntent)); try check(false, "extra intent key accepted") }
    catch { checks += 1 }
    let haiku = try B.build(input("haiku로 돌려"))
    let haikuReasons = Set(haiku.exclusions.map(\.reason))
    try check(haiku.candidates.isEmpty && haikuReasons.contains("explicit_constraint_unavailable") &&
              haikuReasons.contains("model_unavailable"), "an unavailable explicit model holds; nothing is substituted")
    let haikuData = try B.catalogData(haiku, taskID: "task-fixture", requestSHA256: C.digest(Data("haiku로 돌려".utf8)))
    let haikuCatalog = try C.decodeCatalog(haikuData)
    try check(haikuCatalog.candidates.isEmpty && haikuCatalog.exclusions == haiku.exclusions &&
              String(decoding: haikuData, as: UTF8.self).contains("\"exclusions\"") &&
              !String(decoding: haikuData, as: UTF8.self).contains("model_tiers"),
              "empty-with-exclusions catalog decodes, with no model_tiers")
    try check(B.providersToProbe(input("haiku로 돌려")) == ["claude"], "a family constraint probes only its provider")
    // An explicit route test keeps its former candidate set: the fan-out
    // sentence is not one intent for every route and no effort is withheld.
    var explicitIntent = input("1+1 코덱스 sol한테. 2+2 클로드 opus max로 해", plan: nil)
    explicitIntent.explicitRouteSurfaces = ["codex", "claude"]
    let explicitIntentOut = try B.build(explicitIntent)
    try check(explicitIntentOut.candidates.contains { $0["quota_pool"] as? String == "openai_codex" } &&
              explicitIntentOut.candidates.contains { $0["quota_pool"] as? String == "anthropic_shared" } &&
              explicitIntentOut.candidates.contains { $0["effort"] as? String == "max" } &&
              !reasons(explicitIntentOut).contains { $0.contains("effort_requires_explicit_request") || $0.contains("explicit_constraint") },
              "explicit routes ignore owner-text intent and keep max rows: \(reasons(explicitIntentOut))")
    try check(B.intent(explicitIntent).isEmpty && B.intent(input("opus max로 해줘")) == RoutingIntent(effort: "max", modelFamily: "opus"),
              "intent is read only outside explicit route tests")

    // ---- Native-supported maximum is available without forcing every task ----
    try check(base.candidates.contains { $0["effort"] as? String == "ultra" } &&
              !base.candidates.contains { $0["effort"] as? String == "ultracode" },
              "ordinary Auto offers signed native-supported ultra and never invents ultracode")
    try check(base.candidates.contains { $0["effort"] as? String == "max" && $0["quota_pool"] as? String == "openai_codex" } &&
              base.candidates.contains { $0["effort"] as? String == "max" && $0["quota_pool"] as? String == "anthropic_shared" },
              "max is offered in both pools without an explicit effort word")


    // ---- Empty with exclusions; unexplained empty is malformed ------------
    var signedOut = input(plan: .init(codex: 0, claude: 100)); signedOut.auth["claude"] = .signedOut
    let blocked = try B.build(signedOut)
    try check(blocked.candidates.isEmpty && Set(blocked.exclusions.map(\.reason)) == ["capacity_zero", "signed_out"],
              "signed-out Claude plus a 0% Codex is an explained empty catalog: \(reasons(blocked))")
    var nonSubscription = input(); nonSubscription.auth["codex"] = .nonSubscription; nonSubscription.auth["claude"] = nil
    let nonSub = try B.build(nonSubscription)
    try check(reasons(nonSub).contains("codex:non_subscription:5") && reasons(nonSub).contains("claude:signed_out:7"),
              "API-key/unknown billing and unobserved sign-in are distinct reasons: \(reasons(nonSub))")
    // Stage 4: provider-native models without a profile are informational.
    var missing = input()
    missing.codexModels.append(.init(slug: "gpt-future-fixture", supportedEfforts: ["low"], priority: 99))
    missing.claudeModels.append(.init(model: "claude-future-fixture", supportedEfforts: ["low"]))
    let coverage = try B.build(missing)
    try check(coverage.candidates.count == (try B.build(input())).candidates.count, "coverage flag never changes routing")
    let notices = coverage.exclusions.filter { $0.reason == "unprofiled_native_model" }
    try check(notices.count == 2 && notices.allSatisfy { $0.count == 1 && $0.models?.count == 1 }, "distinct native missing models per provider")
    _ = try C.decodeCatalog(B.catalogData(coverage, taskID: missing.taskID, requestSHA256: missing.requestSHA256))
    var aliasCoverage = input()
    aliasCoverage.claudeModels = [
        .init(model: "haiku", supportedEfforts: ["low"], nativeRank: 0, resolvedModel: "claude-haiku-5-5"),
        .init(model: "claude-haiku-5-5", supportedEfforts: ["low"], nativeRank: 0, resolvedModel: "claude-haiku-5-5")]
    let aliasOut = try B.build(aliasCoverage)
    try check(aliasOut.exclusions.contains { $0.reason == "unprofiled_native_model" && $0.models == ["claude-haiku-5-5"] },
              "alias profile does not cover the resolved model")
    aliasCoverage.profiles.append(.init(action: "resolved", provider: "claude", model: "claude-haiku-5-5", effort: "low"))
    try check(!(try B.build(aliasCoverage)).exclusions.contains { $0.provider == "claude" && $0.reason == "unprofiled_native_model" },
              "resolved profile covers aliases")
    var informationalOnly = input(preference: "local")
    informationalOnly.profiles = []
    informationalOnly.codexModels = [.init(slug: "gpt-unprofiled", supportedEfforts: ["low"], priority: 0)]
    informationalOnly.claudeModels = []
    do { _ = try B.build(informationalOnly); try check(false, "informational-only empty catalog must throw") }
    catch B.Failure.unexplainedEmptyCatalog { checks += 1 }
    for age: Double in [0, 119, 120, 121.8, 599, 600, 601, 700] {
        var aged = input()
        aged.now = now.addingTimeInterval(age - 5)
        let out = try B.build(aged)
        let decoded = try C.decodeCatalog(B.catalogData(out, taskID: aged.taskID, requestSHA256: aged.requestSHA256))
        try check(decoded.candidates.allSatisfy { $0.quotaEvidence != nil }, "quota origin survives build at age \(age)")
        for row in decoded.candidates {
            let q = row.quotaEvidence!
            try check(q.freshUntilMS == q.observedAtMS + 120_000 && q.retentionUntilMS == q.observedAtMS + 600_000,
                      "fresh and retention boundaries are not build timestamps")
        }
        if age > 600 {
            try check(out.exclusions.contains { $0.reason == "quota_evidence_expired" }, "host records expired evidence")
            try check(decoded.candidates.isEmpty, "expired host readings are exclusions, not candidate rows")
        }
    }

    // Host -> serialized contract -> actual Core helper differential. Includes
    // both pools, model-scoped limits, reset crossing and the retained floor.
    var quotaVectors: [[String: Any]] = []
    var seed: UInt64 = 173
    for index in 0..<200 {
        seed = (seed &* 1_664_525 &+ 1_013_904_223) & 0xffff_ffff
        let buildMS = index == 0 ? 119_000 : Int(seed % 700_001)
        seed = (seed &* 1_664_525 &+ 1_013_904_223) & 0xffff_ffff
        let bindMS = index == 0 ? 121_800 : buildMS + Int(seed % UInt64(700_001 - buildMS))
        let model = index % 2 == 0 ? "gpt-6-sol" : "fable", provider = index % 2 == 0 ? "codex" : "claude"
        let account = "acct-" + provider
        let q = BackendHealth.QuotaSnapshot(accountID: account, observedAt: now, source: provider == "codex" ? .codexNative : .claudeNative,
            windows: [.init(bucket: "general", usedPercent: 0, resetsAt: now.addingTimeInterval(10000)),
                      .init(bucket: "model", usedPercent: index % 3 == 0 ? 92 : 10,
                            resetsAt: now.addingTimeInterval(index % 5 == 0 ? 300 : 900), model: model)])
        var value = input(); value.now = now.addingTimeInterval(Double(min(buildMS, 299_000)) / 1000)
        if provider == "codex" { value.codexQuota = q } else { value.claudeQuota = q }
        let out = try B.build(value)
        let row = out.candidates.first { $0["model"] as? String == model }!
        let at = now.addingTimeInterval(Double(bindMS) / 1000)
        let expected = q.estimate(accountID: account, model: model, now: at)
        quotaVectors.append(["row": row, "at": Int64(now.timeIntervalSince1970 * 1000) + Int64(bindMS),
                             "remaining": expected.map { $0.remainingPercent / 100 as Any } ?? NSNull(),
                             "basis": expected?.basis.rawValue ?? "unknown"])
    }
    let quotaScript = #"""
    import {readFileSync} from 'node:fs';
    const {quotaAt}=await import(process.argv[1]);
    const rows=JSON.parse(readFileSync(0,'utf8'));
    for(const v of rows) {
      const q=quotaAt(v.row,v.at);
      if(v.remaining===null ? q.remaining!==null : Math.abs(q.remaining-v.remaining)>1e-9) throw Error('host/core quota mismatch');
      if(v.remaining!==null && q.basis!==v.basis) throw Error('host/core basis mismatch');
    }
    process.stdout.write('200 host/Core quota vectors passed');
    """#
    try check(try javascriptModule(quotaScript, input: JSONSerialization.data(withJSONObject: quotaVectors)) == "200 host/Core quota vectors passed",
              "same-reading bind-time equivalence across both providers and model-scoped windows")

    var hidden = input(preference: "codex"); hidden.showCodex = false
    try check(reasons(try B.build(hidden)) == ["codex:codex_hidden:5"], "hidden Codex is a recorded reason")
    var nothing = input(preference: "local")
    nothing.profiles = profiles
    do { _ = try B.build(nothing); try check(false, "an unexplained empty catalog must throw") }
    catch B.Failure.unexplainedEmptyCatalog { checks += 1 }
    var oversize = input()
    oversize.profiles = (0..<300).map { .init(action: "p\($0)", provider: "codex", model: "gpt-6-sol", effort: "low") }
    oversize.codexModels = (0..<300).map { _ in .init(slug: "gpt-6-sol", supportedEfforts: ["low"], priority: 0) }
    try check(try B.build(oversize).candidates.count == 2, "identical tuples collapse to one id, never duplicate")
    oversize.profiles = (0..<300).map { .init(action: "p\($0)", provider: "codex", model: "m\($0)", effort: "low") }
    oversize.codexModels = (0..<300).map { .init(slug: "m\($0)", supportedEfforts: ["low"], priority: $0) }
    try check(try B.build(oversize).candidates.count == 600, "600 rows are preserved, not truncated")
    oversize.profiles = (0..<513).map { .init(action: "p\($0)", provider: "codex", model: "m\($0)", effort: "low") }
    oversize.codexModels = (0..<513).map { .init(slug: "m\($0)", supportedEfforts: ["low"], priority: $0) }
    do { _ = try B.build(oversize); try check(false, "oversize must throw") }
    catch B.Failure.exceedsBound(let count) { try check(count == 1026, "the 1024 bound is explicit, never truncation") }

    // ---- Chat gating -----------------------------------------------------
    let noChat = try B.build(input(chat: false))
    try check(!noChat.candidates.contains { $0["surface"] as? String == "claude-chat" } && noChat.exclusions == base.exclusions,
              "claude-chat rows exist only when the chat-lane predicate holds")
    try check(!(try B.build(input(material: true))).candidates.contains { $0["surface"] as? String == "claude-chat" },
              "attached material never reaches the tool-free lane")
    let writerChatChoice = try B.build(input(preference: "claude-chat"))
    try check(writerChatChoice.candidates.isEmpty,
              "a stale chat hint on an ordinary writer cannot create tool-free execution or a silent native fallback")
    let chatOnly = try B.build(input("Explain the login function", preference: "claude-chat", readOnly: true))
    try check(!chatOnly.candidates.isEmpty && chatOnly.candidates.allSatisfy { $0["surface"] as? String == "claude-chat" && $0["scope"] as? String == "read_only" },
              "an explicit Claude chat choice yields only gated chat rows")
    let refused = try B.build(input(preference: "claude-chat", chat: false))
    try check(refused.candidates.isEmpty && reasons(refused).contains("claude:chat_gate_refused:7"),
              "an explicit Claude chat choice the gate refuses holds with chat_gate_refused: \(reasons(refused))")
    try check(B.providersToProbe(input(preference: "claude-chat", chat: false)).isEmpty, "a refused chat choice probes nothing")
    let anthropic = try B.build(input("Explain the login function", preference: "claude", readOnly: true))
    try check(Set(anthropic.candidates.map { $0["surface"] as! String }) == ["claude", "claude-chat"],
              "the Anthropic tile admits its gated chat lane")

    // ---- Contract: capacity_plan and exclusions ----------------------------
    var host = C.HostContext(workspace: "/tmp/rcc-fixture", context: nil, providerPreference: "auto",
        codexSessionID: nil, claudeSessionID: nil, requireReadOnly: true, ownerPolicy: nil)
    let legacyHostBytes = try C.encode(host)
    try check(!String(decoding: legacyHostBytes, as: UTF8.self).contains("capacity_plan"), "an absent plan keeps old host bytes")
    host.capacityPlan = .init(codex: 30, claude: 100)
    let planBytes = try C.encode(host)
    let canonical = #"{"capacity_plan":{"claude":100,"codex":30},"claude_session_id":null,"codex_session_id":null,"context":null,"explicit_routes":null,"owner_policy":null,"provider_preference":"auto","require_read_only":true,"workspace":"/tmp/rcc-fixture"}"#
    try check(String(decoding: planBytes, as: UTF8.self) == canonical, "Swift canonical host bytes match the shared JS literal")
    try check(try javascriptHostFingerprint(planBytes) == C.digest(planBytes), "actual Swift/JS fingerprint parity with capacity_plan")
    try C.validate(host); checks += 1
    for bad in [C.CapacityPlan(codex: 0, claude: 0), .init(codex: 101, claude: 0), .init(codex: -1, claude: 50)] {
        var invalid = host; invalid.capacityPlan = bad
        do { try C.validate(invalid); try check(false, "invalid plan accepted") } catch { checks += 1 }
    }
    let request = C.Request(taskID: "task-fixture", request: writeRequest, requestSHA256: C.digest(Data(writeRequest.utf8)),
        objective: writeRequest, policySHA256: C.digest(Data("p".utf8)), sourceFingerprint: C.digest(planBytes), mode: .auto,
        materialRefs: [], budget: .init(maxAttempts: 2, maxParallel: 4, maxCostUnits: nil, maxDurationMS: 60_000), hostContext: host)
    try check(try C.decodeRequest(C.encode(request)).hostContext?.capacityPlan == host.capacityPlan, "capacity plan round trip")
    var extra = try JSONSerialization.jsonObject(with: C.encode(request)) as! [String: Any]
    var extraHost = extra["host_context"] as! [String: Any]
    extraHost["capacity_plan"] = ["codex": 30, "claude": 100, "chatgpt": 5]; extra["host_context"] = extraHost
    do { _ = try C.decodeRequest(JSONSerialization.data(withJSONObject: extra)); try check(false, "extra plan field accepted") }
    catch { checks += 1 }
    let oldCatalog = C.Catalog(taskID: "task-fixture", requestSHA256: request.requestSHA256, candidates: decoded.candidates)
    try check(!String(decoding: try C.encode(oldCatalog), as: UTF8.self).contains("exclusions") &&
              (try C.decodeCatalog(C.encode(oldCatalog))) == oldCatalog, "a catalog without exclusions is unchanged")
    let emptyOpaque = C.Catalog(taskID: "task-fixture", requestSHA256: request.requestSHA256, candidates: [])
    do { _ = try C.decodeCatalog(C.encode(emptyOpaque)); try check(false, "unexplained empty catalog accepted") } catch { checks += 1 }
    for bad in [[C.Exclusion(provider: "codex", reason: "cheaper", count: 1)], [.init(provider: "chatgpt", reason: "gpt_dropped", count: 1)],
                [.init(provider: "codex", reason: "quota_zero", count: 0)], [],
                [.init(provider: "codex", reason: "quota_zero", count: 1), .init(provider: "codex", reason: "quota_zero", count: 2)]] {
        let invalid = C.Catalog(taskID: "task-fixture", requestSHA256: request.requestSHA256, candidates: [], exclusions: bad)
        do { _ = try C.decodeCatalog(C.encode(invalid)); try check(false, "invalid exclusions accepted") } catch { checks += 1 }
    }

    // ---- Explicit fan-out: GPT parts are dropped, not substituted -----------
    let fanout = RouteFanout.plan("1+1 GPT한테. 2+2 Codex한테. 3+3 Claude한테. 4+4 Claude Code한테.")
    let partition = RouteFanout.droppingGPT(fanout?.targets ?? [])
    try check(partition.kept.map(\.surface) == [.codex, .claudeChat, .claude] && partition.dropped.map(\.surface) == [.chatgpt] &&
              partition.remapped.isEmpty, "one GPT part is dropped; the other three still run")
    let notice = RouteFanout.gptDroppedNotice(partition.dropped, remaining: partition.kept.count)
    try check(notice.contains("1+1") && notice.contains("3"), "the drop notice names the dropped part and the remaining count")
    let allGPT = RouteFanout.droppingGPT(RouteFanout.plan("1+1 GPT한테. 2+2 gpt-chat한테.")?.targets ?? [])
    try check(allGPT.kept.isEmpty && allGPT.dropped.map(\.surface) == [.chatgpt, .gptChat],
              "an all-GPT fan-out keeps nothing, so Core holds it visibly")
    // A part addressed to Codex as a chat lane names Codex, not GPT: it runs
    // on Codex with a notice, never dropped as GPT.
    for text in ["1+1 코덱스 채팅한테. 2+2 클로드한테.", "1+1 Codex chat한테. 2+2 Claude한테."] {
        let codexChat = RouteFanout.droppingGPT(RouteFanout.plan(text)?.targets ?? [])
        try check(codexChat.kept.map { "\($0.surface.rawValue):\($0.payload)" } == ["codex:1+1", "claude-chat:2+2"] &&
                  codexChat.dropped.isEmpty && codexChat.remapped.count == 1 &&
                  RouteFanout.codexChatRemappedNotice(codexChat.remapped).contains("1+1"),
                  "a Codex-named chat part runs on Codex: \(text)")
    }
    let bothCodex = RouteFanout.droppingGPT(RouteFanout.plan("1+1 Codex chat한테. 2+2 코덱스 채팅한테.")?.targets ?? [])
    try check(bothCodex.kept.map(\.surface) == [.codex, .codex] && bothCodex.dropped.isEmpty,
              "two Codex-named chat parts both run on Codex, nothing is held")
    let repeated = RouteFanout.droppingGPT(RouteFanout.plan("1+1 Codex chat한테. 1+1 Codex한테.")?.targets ?? [])
    try check(repeated.kept.map { "\($0.surface.rawValue):\($0.payload)" } == ["codex:1+1"],
              "a remapped part never duplicates an existing Codex route")
    try check(ProviderSurface.Backend.openAI.surfaces == [.codex] && ProviderSurface.Backend.openAI.resolve("gpt-chat") == .codex &&
              ProviderSurface.Backend.openAI.resolve("chatgpt") == .codex, "the OpenAI tile no longer offers GPT")
    try check("클로드한테 시켜".range(of: ProviderNameAliases.claude, options: .regularExpression) != nil &&
              "클로드한테 시켜".range(of: ProviderNameAliases.claudeKoreanSpellings, options: .regularExpression) != nil &&
              "클라우드로 백업".range(of: ProviderNameAliases.claudeKoreanSpellings, options: .regularExpression) == nil,
              "one alias table: 클로드 is Claude everywhere; the cloud word stays out of account detection")
    func directed(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    try check(directed("클로즈한테 이거 시켜", ProviderNameAliases.claudeDirected) &&
              directed("클로드 코드한테 시켜", ProviderNameAliases.claudeDirected) &&
              !directed("이 pr 클로즈해줘", ProviderNameAliases.claudeDirected) &&
              !directed("이슈 클로즈 해줘", ProviderNameAliases.claudeDirected) &&
              !directed("포지션 클로즈해", ProviderNameAliases.claudeDirected) &&
              directed("코덱한테 이거 시켜", ProviderNameAliases.codexDirected) &&
              directed("코덱 에게 시켜", ProviderNameAliases.codexDirected) &&
              directed("코덱센트 시켜", ProviderNameAliases.codexDirected) &&
              directed("코덱스로 돌려", ProviderNameAliases.codexDirected) &&
              !directed("이 영상 h 264 코덱으로 인코딩해", ProviderNameAliases.codexDirected) &&
              !directed("코덱 설정 확인해", ProviderNameAliases.codexDirected),
              "the directed detector: 클로즈 ('close') and bare 코덱 ('codec') only before a dative particle")

    // ---- Local execution row (route-all, 2026-10-14) --------------------
    // Only an explicit route test that names the local surface gets the one
    // local model row, and only with the host's own readiness observation.
    var localRoutes = input("1+1"); localRoutes.explicitRouteSurfaces = ["local", "codex", "claude", "claude-chat"]
    try check(B.build(localRoutes).candidates.allSatisfy { $0["surface"] as? String != "local" },
              "an unprobed local model has no row (never fabricated available)")
    localRoutes.localModel = .init(ready: true, at: now)
    let localOut = try B.build(localRoutes)
    let localRows = localOut.candidates.filter { $0["surface"] as? String == "local" }
    try check(localRows.count == 1 && localRows[0]["model"] as? String == B.localWorkerModel &&
              localRows[0]["transport"] as? String == "local" && localRows[0]["quota_pool"] as? String == "none" &&
              localRows[0]["effort"] as? String == "none" && (localRows[0]["tools"] as? [String]) == [] &&
              localRows[0]["scope"] as? String == "read_only" && localRows[0]["availability"] as? String == "available" &&
              localRows[0]["availability_observed_at_ms"] as? Int64 == Int64(now.timeIntervalSince1970 * 1000) &&
              localOut.candidates.last.map({ $0["surface"] as? String }) == "local",
              "one read-only, tools-free, quota-free local row, last, available from the probe")
    let localCatalog = try C.decodeCatalog(B.catalogData(localOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))))
    try check(localCatalog.candidates.filter { $0.surface == .local }.count == 1 &&
              localCatalog.modelTiers?[B.localWorkerModel] == nil,
              "the local row passes the strict Swift catalog contract and carries no tier")
    var later = localRoutes; later.localModel = .init(ready: false, at: now.addingTimeInterval(30)); later.now = now.addingTimeInterval(30)
    let unready = try B.build(later).candidates.filter { $0["surface"] as? String == "local" }
    try check(unready.count == 1 && unready[0]["id"] as? String == localRows[0]["id"] as? String &&
              unready[0]["configuration_sha256"] as? String == localRows[0]["configuration_sha256"] as? String &&
              unready[0]["availability"] as? String == "unavailable",
              "the row's identity is stable across refreshes; a failed probe is an observed unavailable row")
    var autoLocal = input("1+1"); autoLocal.localModel = .init(ready: true, at: now)
    try check(B.build(autoLocal).candidates.allSatisfy { $0["surface"] as? String != "local" },
              "Auto never gets a local model row: ordinary work is not routed to the local model")
    var onlyLocal = localRoutes; onlyLocal.profiles = []; onlyLocal.explicitRouteSurfaces = ["local"]
    let onlyLocalOut = try B.build(onlyLocal)
    try check(onlyLocalOut.candidates.count == 1 &&
              (try C.decodeCatalog(B.catalogData(onlyLocalOut, taskID: "task-fixture", requestSHA256: C.digest(Data("r".utf8))))).modelTiers == [:],
              "a local-only explicit test is a valid catalog with an empty tier map")
    // R10 v2 is additive and OFF unless an immutable task marker AND host
    // capability opt-in agree. These synthetic observations grant no live gate.
    let knownV2 = Set(profiles.map(\.model))
    func v2(_ text: String) -> C.RoutingIntentV2 { RoutingIntent.parseV2(text, knownModelIDs: knownV2) }
    // Setting ownership: task constraints/subject nouns are not routing
    // constraints. These are pairs, not exemptions for one provider/name.
    let ordinaryV2 = [
        "Run the tests without changing code",
        "If there is a bug in Codex integration, explain it",
        "Fix Codex integration without changing authentication",
        "Explain how Claude handles errors, not how to configure it",
        "Fix the parser and do not touch Codex auth",
        "Run the Claude integration tests",
        "Use the Codex documentation to explain authentication",
        "Run the Codex integration tests",
        "Use the Claude documentation to explain authentication",
        "Use the Codex app screenshots to explain authentication",
        "Use the Claude CLI logs to explain authentication",
        "Explain why you should never use Codex",
        "Could you explain how to use Claude?",
        "Explain how to use gpt-6-sol",
        "Explain why using Codex is not needed",
        "Explain what model: fable means",
        "Could you explain this function",
        "This is not a high effort task",
        "Run this without a low effort change",
        "Codex 오류를 고치되 인증은 바꾸지 마",
    ]
    for text in ordinaryV2 {
        let parsed = v2(text)
        try check(parsed.state == "resolved" && parsed.allowedSurfaces.isEmpty &&
                  parsed.exactModel == nil && parsed.modelFamily == nil && parsed.effort == nil &&
                  !parsed.requireNativeCeiling && parsed.qualityTarget == nil,
                  "task subject/constraint does not become an execution setting: \(text)")
    }
    // Follow-up of stage 3a (2026-11-17): a family named WITH its version
    // pins that exact model (the exact-id path), in either order, Latin or
    // Korean, with or without gpt/claude: every versioned model that has a
    // profile in Config/production.json. Never another version of the family. Release 8r (2026-12-11): + gpt-6.3-astra,
    // whose profiles ship at the efforts the owner's Codex list showed that day (low..ultra, Standard and Fast).
    let shippedModels: Set<String> = ["claude-fable-5-1", "claude-fable-5-2", "claude-haiku-4-5-20251001", "claude-haiku-5-5",
        "claude-opus-5-5", "claude-sonnet-5-5", "fable", "opus", "sonnet", "gpt-5.3-codex-spark", "gpt-5.4", "gpt-5.4-mini",
        "gpt-5.5", "gpt-5.6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-6-astra", "gpt-6-luna", "gpt-6-sol", "gpt-6.1-sol",
        "gpt-6.1-terra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.3-astra", "gpt-daybreak-blue-latest", "local-deterministic"]
    func shipped(_ text: String) -> C.RoutingIntentV2 { RoutingIntent.parseV2(text, knownModelIDs: shippedModels) }
    let versioned: [(id: String, family: String, korean: String, version: String, provider: String)] = [
        ("gpt-6.3-astra", "astra", "아스트라", "6.3", "gpt"),
        ("gpt-6.2-astra", "astra", "아스트라", "6.2", "gpt"), ("gpt-6-astra", "astra", "아스트라", "6", "gpt"),
        ("gpt-6.2-sol", "sol", "솔", "6.2", "gpt"), ("gpt-6.1-sol", "sol", "솔", "6.1", "gpt"),
        ("gpt-6-sol", "sol", "솔", "6", "gpt"), ("gpt-5.6-sol", "sol", "솔", "5.6", "gpt"),
        ("gpt-6.1-terra", "terra", "테라", "6.1", "gpt"), ("gpt-5.6-terra", "terra", "테라", "5.6", "gpt"),
        ("gpt-6-luna", "luna", "루나", "6", "gpt"), ("gpt-5.6-luna", "luna", "루나", "5.6", "gpt"),
        ("claude-fable-5-2", "fable", "페이블", "5.2", "claude"), ("claude-fable-5-1", "fable", "페이블", "5.1", "claude"),
        ("claude-opus-5-5", "opus", "오퍼스", "5.5", "claude"), ("claude-sonnet-5-5", "sonnet", "소네트", "5.5", "claude"),
        ("claude-haiku-5-5", "haiku", "하이쿠", "5.5", "claude"),
        ("claude-haiku-4-5-20251001", "haiku", "하이쿠", "4.5", "claude"),
    ]
    for model in versioned {
        let (f, k, v, w) = (model.family, model.korean, model.version, model.provider)
        // A version before the family needs its decimal point or the provider word ("gpt 6 astra").
        var phrasings = ["\(k) \(v)로 돌려", "\(f) \(v)로 돌려", "use \(f) \(v) for this", "run this on \(w) \(f) \(v)",
                         "\(w) \(v) \(f)로 돌려", "use \(w) \(v) \(f) for this", "\(k) \(v) 써줘", "\(w) \(k) \(v)로 실행해",
                         "\(f) \(v) max", "use \(w) \(v) \(f)"]
        if v.contains(".") { phrasings += ["\(v) \(k) 써줘", "\(v) \(f) 써줘", "use \(v) \(f) for this", "\(v) \(f)로 돌려"] }
        // "솔로" reads as "solo": Sol takes no bare Korean particle (as without a version).
        if v.contains("."), k != "솔" { phrasings += ["\(v) \(k)로 돌려", "\(v) \(k)로 실행해"] }
        for text in phrasings {
            let parsed = shipped(text)
            try check(parsed.state == "resolved" && parsed.exactModel == model.id && parsed.modelFamily == nil,
                      "a version-qualified family name pins the exact model: \(text) -> \(parsed.exactModel ?? "nil") \(parsed.state)")
        }
    }
    try check(shipped("opus 5.5 max").effort == "max" && shipped("하이쿠 5.5로 최대 리즈닝으로 돌려").exactModel == "claude-haiku-5-5" &&
              shipped("하이쿠 5.5로 최대 리즈닝으로 돌려").requireNativeCeiling,
              "a version-qualified name keeps its effort word")
    // A family word without a version keeps today's reading exactly.
    for (text, family) in [("아스트라로 돌려", "astra"), ("use opus for this", "opus"), ("솔 써줘", "sol"),
                            ("테라로 돌려", "terra"), ("use sonnet for this", "sonnet"), ("3 opus로 돌려", "opus"),
                            ("가격이 2.5배라도 아스트라로 돌려", "astra")] {
        let parsed = shipped(text)
        try check(parsed.state == "resolved" && parsed.modelFamily == family && parsed.exactModel == nil,
                  "a family word with no version keeps the family: \(text)")
    }
    // A number not beside a family word triggers nothing.
    for text in ["6.2 버전으로 돌려", "2026.11.17 일정 정리해줘", "가격이 2.5배야", "release 6.2 notes를 요약해줘",
                 "explain the terra luna 2.0 crash", "file_v6.2.txt 열어줘", "5.5% 할인 계산해줘"] {
        let parsed = shipped(text)
        try check(parsed.exactModel == nil && parsed.modelFamily == nil, "a bare number names no model: \(text)")
    }
    // The named version has no profile: never another version; the
    // exact-id path leaves the intent unresolved (the catalog build refuses it).
    for text in ["sonnet 5로 돌려", "use opus 4.8 for this", "페이블 5로 돌려", "gpt 6.4 astra로 돌려", "6.0 sol로 돌려"] {
        let parsed = shipped(text)
        try check(parsed.state == "unresolved" && parsed.exactModel == nil && parsed.modelFamily == nil,
                  "an unknown version is never another version of the family: \(text) \(parsed.state)")
    }
    // A gpt/claude word of the other provider is not a version pin.
    try check(shipped("use claude 6.2 astra for this").exactModel == nil, "a mismatched provider word pins nothing")
    // The legacy parser (no v2 marker) still carries only the family.
    try check(RoutingIntent.parse("6.2 astra로 돌려") == RoutingIntent(effort: nil, modelFamily: "astra"),
              "the legacy v1 reading is unchanged")
    // Review fix 1 (D1): an exact id is read whole, with a following effort word.
    for (text, model, effort) in [("use astra 6.2 ultra", "gpt-6.2-astra", "ultra"), ("use sol 6.1 high", "gpt-6.1-sol", "high"),
                                  ("use gpt 6.2 astra high", "gpt-6.2-astra", "high"), ("use 6.2 sol low", "gpt-6.2-sol", "low"),
                                  ("use gpt-6.1-sol high", "gpt-6.1-sol", "high")] {
        let parsed = shipped(text)
        try check(parsed.state == "resolved" && parsed.exactModel == model && parsed.effort == effort,
                  "D1: \(text) -> \(model)@\(effort), got \(parsed.exactModel ?? "nil")@\(parsed.effort ?? "nil") \(parsed.state)")
    }
    for model in versioned {
        let (f, v, w) = (model.family, model.version, model.provider)
        var forms = ["use \(f) \(v) high", "use \(w) \(v) \(f) high", "use \(model.id) high"]
        if v.contains(".") { forms.append("use \(v) \(f) high") }
        for text in forms {
            let parsed = shipped(text)
            try check(parsed.state == "resolved" && parsed.exactModel == model.id && parsed.effort == "high",
                      "D1: \(text) pins \(model.id) at high: \(parsed.exactModel ?? "nil") \(parsed.effort ?? "nil") \(parsed.state)")
        }
    }
    try check(shipped("use gpt-6.2-astra.").exactModel == "gpt-6.2-astra" && shipped("gpt-6.2-astra로 돌려.").exactModel == "gpt-6.2-astra" &&
              shipped("claude-haiku-4-5-20251001로 돌려").exactModel == "claude-haiku-4-5-20251001",
              "D1: a sentence-final period ends the id; a dated id is read whole")
    let preview = shipped("use gpt-6.2-astra-preview")
    try check(preview.state == "unresolved" && preview.exactModel == nil, "D1: gpt-6.2-astra-preview is never gpt-6.2-astra")
    // Review fix 1 (D2): a number right before the terra word is a quantity
    // unless it names a registered model.
    for text in ["디스크를 1.5 테라로 늘려줘", "외장하드 2테라로 바꿔줘", "2.5 테라로 백업해줘", "500 테라로 늘려줘", "upgrade to 2 terra로 돌려"] {
        let parsed = shipped(text)
        try check(parsed.state == "resolved" && parsed.exactModel == nil && parsed.modelFamily == nil,
                  "D2: a terabyte quantity names no model: \(text) -> \(parsed.modelFamily ?? "nil") \(parsed.state)")
    }
    try check(shipped("6.1 테라로 돌려").exactModel == "gpt-6.1-terra", "D2: a registered terra version still pins")
    // Every other unregistered version inside a control span is unresolved
    // and explained; outside one it stays data.
    for text in ["haiku 5로 돌려", "fable 5로 돌려", "테라 2.0으로 돌려", "3.5 sonnet으로 돌려", "1.5 opus로 돌려"] {
        let explained = RoutingIntent.parseV2Explained(text, knownModelIDs: shippedModels)
        guard case .unregisteredModel? = explained.reason else {
            try check(false, "D2: \(text) is an unregistered model: \(String(describing: explained.reason))"); continue
        }
        try check(explained.intent.state == "unresolved" && explained.intent.exactModel == nil, "D2: \(text) never binds")
    }
    for text in ["sonnet 5가 나왔어?", "what is opus 4.8", "explain the terra luna 2.0 crash"] {
        try check(shipped(text).state == "resolved", "D2: a model mention outside a control span stays data: \(text)")
    }
    let messages = [("소네트 5로 돌려", "claude-sonnet-5는 OS-1에 등록된 모델이 아니야. 등록된 sonnet 모델: claude-sonnet-5-5. 버전까지 정확히 말해 줘."),
        ("use opus 4.8 for this", "claude-opus-4-8 is not a model registered in OS-1. Registered opus models: claude-opus-5-5. Please name the exact version."),
        ("claude 3.5 sonnet으로 돌려", "claude-sonnet-3-5는 OS-1에 등록된 모델이 아니야. 등록된 sonnet 모델: claude-sonnet-5-5. 버전까지 정확히 말해 줘."),
        ("use the strongest model for this", "\"The strongest model\" is not an exact model. Please name the model or say maximum reasoning.")]
    for (text, expected) in messages {
        let message = RoutingIntent.unresolvedMessage(text, knownModelIDs: shippedModels)
        try check(message == expected, "D2: the owner sees an explanation: \(text) -> \(message)")
    }
    let providerV2: [(String, [String])] = [
        ("Use Codex without changing authentication", ["codex"]),
        ("Use Codex now", ["codex"]),
        ("Use Claude today", ["claude", "claude-chat"]),
        ("코덱스 써줘", ["codex"]),
        ("클로드 사용해", ["claude", "claude-chat"]),
        ("Use Codex to fix gpt-6-sol integration", ["codex"]),
        ("Use Codex to compare gpt-6-sol with claude-fable-5-1", ["codex"]),
        ("Use Codex to explain why you should never use Claude", ["codex"]),
        ("Explain this function using Codex", ["codex"]),
        ("Compare these models using Claude", ["claude", "claude-chat"]),
        ("Could you explain this using Codex?", ["codex"]),
        ("Use Codex to explain 최대 리즈닝으로 실행하는 법", ["codex"]),
        ("Use Codex to explain why people use strongest model", ["codex"]),
        ("코덱스로 가격을 설명해줘", ["codex"]),
        ("Use Codex, but do not modify files", ["codex"]),
        ("Could you use Codex to explain this function?", ["codex"]),
        ("I would like you to use Codex to explain this function", ["codex"]),
        ("Use Codex CLI to analyze this function", ["codex"]),
        ("Use the Claude app to explain this function", ["claude", "claude-chat"]),
        ("Would you use Claude to explain this function?", ["claude", "claude-chat"]),
        ("run tests on Claude", ["claude", "claude-chat"]),
        ("run tests on Codex", ["codex"]),
        ("코덱스로 이 함수 설명해줘. 파일 수정은 하지 마", ["codex"]),
        ("클로드로 이 함수 설명해줘. 파일 수정은 하지 마", ["claude", "claude-chat"]),
    ]
    for (text, expected) in providerV2 {
        let parsed = v2(text)
        try check(parsed.state == "resolved" && parsed.allowedSurfaces == expected &&
                  parsed.exactModel == nil && parsed.modelFamily == nil && parsed.effort == nil,
                  "actual execution-target phrase survives unrelated task prohibition: \(text)")
    }
    // Follow-up of stage 3a (2026-11-17): a family named with its version is
    // the exact model (it was the family before), the family alone stays.
    try check(v2("use opus 5.5 for this").exactModel == "claude-opus-5-5" && v2("use opus 5.5 for this").modelFamily == nil &&
              v2("opus 5.5로 리뷰해줘").exactModel == "claude-opus-5-5" &&
              v2("opus max").modelFamily == "opus" && v2("opus max").effort == "max",
              "owned family/version/tuple settings retain their original constraints")
    let qualityAboutV2 = v2("Use Codex to explain how maximum reasoning affects output quality")
    try check(qualityAboutV2.state == "resolved" && qualityAboutV2.allowedSurfaces == ["codex"] &&
              qualityAboutV2.effort == nil && !qualityAboutV2.requireNativeCeiling,
              "quality task prose cannot become an owned execution maximum")
    try check(v2("Explain this function, reasoning: high").effort == "high" &&
              v2("Explain this function using gpt-6-sol").exactModel == "gpt-6-sol",
              "postposed assignment/instrument retains its own execution authority beside explanatory task")
    let scopedExactV2 = v2("Use Codex with reasoning: high but do not modify files")
    try check(scopedExactV2.state == "resolved" && scopedExactV2.allowedSurfaces == ["codex"] &&
              scopedExactV2.effort == "high", "unrelated prohibition cannot erase an exact effort pin")
    try check(v2("use gpt-6-sol reasoning:high without changing authentication").exactModel == "gpt-6-sol" &&
              v2("use gpt-6-sol reasoning:high without changing authentication").effort == "high",
              "exact model/effort pins preserve their meaning beside task constraints")
    for text in ["not max reasoning", "Don't use Codex today", "Do not use high reasoning mode", "no max reasoning", "최대 리즈닝 필요 없어", "코덱스 사용하지 마", "클로드로 실행하지 마", "don't use Codex", "never use Claude", "do not run tests on Claude", "don't pick Codex",
                 "if Codex unavailable use Claude", "I could use Codex", "I would use Claude", "Use Codex if possible to explain this function",
                 "if possible use gpt-6-sol reasoning:high", "reasoning: high if possible"] {
        try check(v2(text).state == "unresolved", "actual negative/conditional routing needs unsupported exclusion/branch semantics: \(text)")
    }
    // Release 8c (stage8c/DESIGN-8C.json W6, the exclusion waiver; matrix rows 205/206): an excluded provider beside the one
    // to use runs the named one ("Codex 말고 Claude로 설명해줘"); the exclusion alone is still refused.
    try check(v2("Codex 말고 Claude로 설명해줘").state == "resolved" && v2("Codex 말고 Claude로 설명해줘").allowedSurfaces == ["claude", "claude-chat"] &&
              v2("Codex 말고").state == "unresolved",
              "8c W6: the exclusion waiver pins the named provider; an exclusion alone is refused")
    // Matched positive/negative examples protect explicit constraints while
    // the ordinary cases above prevent fixing only the observed sentence.
    try check(v2("use reasoning: high").effort == "high" &&
              v2("do not use reasoning: high").state == "unresolved",
              "negation of the actual setting still blocks adoption")
    let bareV2 = v2("Codex로 이 함수 설명해줘")
    try check(bareV2.allowedSurfaces == ["codex"] && bareV2.exactModel == nil && bareV2.effort == nil,
              "v2 bare provider constrains surface only")
    // Round 3 of the 448 review (lead decision 7): a model named inside a
    // question (or an observation) about routing is an inquiry, never an
    // explicit model directive; only an imperative model choice is one. The
    // corpus row "라우팅 왜 계속 astra로 가냐" pinned astra (one astra row).
    for text in ["라우팅 왜 계속 astra로 가냐", "왜 astra로 가는지 알려줘", "astra로 가?", "계속 astra로 가네",
                 "어떻게 astra로 돌리냐", "왜 opus로 답했어?", "astra로 해볼까?", "왜 코덱스로 안 해?"] {
        let parsed = v2(text)
        try check(parsed.state == "resolved" && parsed.modelFamily == nil && parsed.exactModel == nil &&
                  parsed.allowedSurfaces.isEmpty && parsed.effort == nil,
                  "a model named in a question or observation about routing is no directive: \(text)")
    }
    for (text, family) in [("왜 astra로 안 돌려줘?", "astra"), ("astra로 돌려", "astra"), ("astra로 돌려줄래?", "astra"),
                           ("fable로 써봐", "fable"), ("astra로 하자", "astra"), ("왜 계속 astra로 가냐, fable로 돌려", "fable")] {
        let parsed = v2(text)
        try check(parsed.state == "resolved" && parsed.modelFamily == family,
                  "an imperative model choice stays explicit intent, a question in another segment does not: \(text)")
    }
    // Review of round 3: a polite, permission or volitional request for a
    // model stays the owner's explicit choice, with or without its "?" (the
    // English "Can you run this on astra?" always did).
    for (text, family) in [("astra로 돌려줄 수 있어?", "astra"), ("fable로 해줄 수 있어?", "fable"),
                           ("opus로 답해줄 수 있나요?", "opus"), ("astra로 다시 돌려볼래?", "astra"),
                           ("opus로 다시 해볼래?", "opus"), ("이거 opus로 하면 안 돼?", "opus"),
                           ("claude로 부탁해도 될까요?", "claude"), ("opus로 해볼래", "opus"), ("opus로 해볼래?", "opus"),
                           ("fable로 할래?", "fable"), ("fable로 써볼래?", "fable"), ("opus로 바꿔볼래?", "opus")] {
        let parsed = v2(text)
        let named = parsed.modelFamily == family || (family == "claude" && parsed.allowedSurfaces.contains("claude"))
        try check(parsed.state == "resolved" && named,
                  "a polite or volitional model request stays explicit intent: \(text)")
    }
    for text in ["codex로 할래?", "코덱스로 해볼래?", "codex로 할래"] {
        try check(v2(text).allowedSurfaces == ["codex"], "a volitional surface request keeps its surface: \(text)")
    }
    try check(v2("Can you run this on astra?").modelFamily == "astra" && v2("Could you use opus for this?").modelFamily == "opus",
              "the English polite requests stay directives")
    try check(v2("코덱스로 결과가 맞는지 확인해줘").allowedSurfaces == ["codex"] &&
              v2("코덱스로 가격을 설명해줘").allowedSurfaces == ["codex"],
              "an instrument whose request embeds a question (no question word) stays a directive")
    // Release 8b round 2 (2026-11-28; stage8b/DESIGN-8B-R2-wf_9b1726f4.json result.final): a provider or model the owner
    // names for what may be a task is never silently dropped on the v2 path. "클로드로 1+1은? 숫자만 답해줘" (task 9dd9c433 on
    // 930223cc) was read as a question about routing and ran on Codex while Claude could not run. The v2 path's safety
    // net reads every name inquiry() drops: a routing question stays dropped, and anything else is held with one
    // sentence and a self-checked example (N1, the promotion of a nominal task question to the named provider, was
    // deleted after the round-2 review, so that text is held too). The legacy readers keep the net off. The reading
    // checks are Stage8bReadingFixture.swift's; with OS1_FIXTURE_COLLECT_FAILURES=1 every failing 8b check is listed.
    var missed8b = 0
    let collect8b = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check8b(_ pass: Bool, _ label: String) throws {
        if pass || !collect8b { return try check(pass, label) }
        missed8b += 1; FileHandle.standardError.write(Data("FAILED CHECK [8b] \(label)\n".utf8))
    }
    try runStage8bReadingChecks(knownV2: knownV2, shipped: shippedModels, check8b)
    // Matrix row 80: the unmarked (legacy) input of "gpt-6-astra로 1+1은? 숫자만 답해줘" keeps 930223cc's reading: no exact
    // id engages (v1ExactReading .none) and the legacy reading's family is astra.
    let row80 = B.v1Reading(input("gpt-6-astra로 1+1은? 숫자만 답해줘"))
    try check8b(row80.exact == .none && row80.intent.modelFamily == "astra" &&
                RoutingIntent.parse("gpt-6-astra로 1+1은? 숫자만 답해줘").modelFamily == "astra",
                "8b LEGACY row 80: the unmarked input is read as on 930223cc")
    // MIXED: the request's sentence is the deciding reader's. Unmarked, a held text has no v2 reading, so its sentence
    // is the general one and never names the 8b example; v2-stamped, it is the 8b sentence.
    let unmarked8b = input("클로드로 이 코드 뭐 하는지 설명해줘")
    var stamped8b = unmarked8b
    stamped8b.routingIntentPolicyVersion = C.RoutingIntentV2.version; stamped8b.enableRoutingIntentV2 = true
    let stampedSentence8b = B.unresolvedIntentMessage(stamped8b, outputLanguage: "auto")
    try check8b(B.unresolvedIntentMessage(unmarked8b, outputLanguage: "auto") == RoutingIntent.message(for: nil, knownModelIDs: knownV2, korean: true) &&
                stampedSentence8b.contains("「Claude로 해줘:」"),
                "8b MIXED: the request's sentence is the deciding reader's: \(stampedSentence8b)")
    if missed8b > 0 { try check(false, "release 8b: \(missed8b) checks failed") }
    let literalV2 = v2("use gpt-6-sol reasoning:high")
    try check(literalV2.exactModel == "gpt-6-sol" && literalV2.effort == "high" && !literalV2.requireNativeCeiling,
              "v2 exact known model and effort remain hard pins")
    try check(v2("Codex로 최대로 실행해").requireNativeCeiling, "v2 generic maximum is native ceiling not max label")
    for text in ["최대 리즈닝으로 실행해", "리즈닝 최대로 실행해", "추론 최대로 실행해"] {
        let parsed = v2(text)
        try check(parsed.state == "resolved" && parsed.requireNativeCeiling && parsed.effort == nil,
                  "same generic-maximum setting remains native ceiling in both term orders: \(text)")
    }
    try check(v2("reasoning: max").effort == "max" && !v2("reasoning: max").requireNativeCeiling,
              "literal max assignment remains distinct from generic native maximum")
    let qualityV2 = v2("결과는 최고 모델 최대 추론 수준과 동등하게 해줘")
    try check(qualityV2.qualityTarget == "current_host_reference" && qualityV2.effort == nil &&
              qualityV2.exactModel == nil && !qualityV2.requireNativeCeiling, "result ceiling does not pin execution")
    try check(v2("match max reasoning result quality").qualityTarget == "current_host_reference" &&
              !v2("match max reasoning result quality").requireNativeCeiling, "max-level result is quality target even without highest word")
    try check(v2("use max reasoning for highest output quality").state == "unresolved", "ambiguous max execution/quality cannot silently become Auto")
    for text in ["if possible use gpt-6-sol reasoning:high", "gpt-6-sol 말고 설명해줘",
                 "\"use gpt-6-sol reasoning:high\"라는 예시를 설명해줘", "Codex xhigh 지원해?"] {
        let parsed = v2(text)
        try check(parsed.exactModel == nil && parsed.effort == nil && !parsed.requireNativeCeiling,
                  "conditional/negation/quoted/inquiry is not an execution pin: \(text)")
    }
    try check(v2("use `gpt-6-sol` reasoning:high").exactModel == "gpt-6-sol", "quoted exact ID in execution directive stays pinned")
    try check(v2("use gpt-6-sol and match highest output quality").state == "unresolved", "mixed same-clause quality/execution cannot erase exact model")
    // Release 8c (DESIGN-8C.json W6 and decision 'Exclusion waiver'; matrix rows 205/206/246): the waiver pins the named
    // positive target, never an unrestricted route; with nothing pinned the exclusion is still refused (row 309 '코덱스 말고').
    let waiver = v2("Codex 말고 Claude로 설명해줘")
    try check(waiver.state == "resolved" && !waiver.allowedSurfaces.isEmpty && Set(waiver.allowedSurfaces) == ["claude", "claude-chat"],
              "negative provider cannot become unrestricted route: the waiver keeps Claude's surfaces only")
    try check(v2("Codex 말고 설명해줘").state == "unresolved", "negative provider cannot become unrestricted route: an exclusion alone is refused")
    for unknown in ["use model: not-in-inventory", "use reasoning: hyper", "use the strongest model"] {
        try check(v2(unknown).state == "unresolved", "unknown/ambiguous explicit execution pin holds: \(unknown)")
    }
    try check(v2("model: fable for highest output quality").state == "unresolved" &&
              v2("Fable로 최고 품질 결과 만들어").state == "unresolved", "quality wording cannot erase a same-clause model pin")
    for badToken in ["high2", "low_foo", "high-low", "max:low", "ultra/code"] {
        try check(v2("use reasoning: " + badToken).state == "unresolved", "whole unsupported effort token holds: \(badToken)")
    }
    for quotation in ["Explain the phrase \"use gpt-6-sol reasoning:high", "Explain `use gpt-6-sol reasoning:high", "```use gpt-6-sol reasoning:high",
                      "Explain the phrase 'use gpt-6-sol reasoning:high"] {
        try check(v2(quotation).state == "unresolved", "unclosed routing quotation cannot become execution pin")
    }
    try check(v2("Don't overcomplicate this explanation").state == "resolved", "contraction apostrophe is not unmatched quotation")
    try check(v2("use reasoning: high, explain this").effort == "high", "legitimate effort delimiter remains exact")
    try check(v2("use model: fable").exactModel == "fable" && v2("use model: fable").modelFamily == nil,
              "known native alias in explicit model assignment remains exact")
    try check(v2("use gpt-unobserved-new reasoning:high").state == "unresolved", "unknown exact model cannot become family guess")
    try check(v2("클라우드 코드로 설명해줘").allowedSurfaces == ["claude", "claude-chat"], "bounded ASR provider repair only")
    try check(v2("Soul로 설명해줘").modelFamily == nil, "unknown ASR entity does not become Sol")
    try check(v2("최대 추론으로 실행해서 최고 품질 결과를 만들어").state == "unresolved", "ambiguous quality/execution remains unresolved")
    try check(v2("ChatGPT로 보내줘").state == "unresolved", "v2 never resurrects dropped ChatGPT surface")
    try check(v2("use gpt-6-sol; use claude-opus-5-5").state == "unresolved", "conflicting exact model pins hold")
    var migrated = input("Codex로 이 함수 설명해줘", readOnly: true)
    migrated.routingIntentPolicyVersion = C.RoutingIntentV2.version
    try check(B.providersToProbe(migrated).isEmpty, "unactivated marker has zero provider probe eligibility")
    do { _ = try B.build(migrated); throw NSError(domain: "R10", code: 1) }
    catch B.Failure.intentPolicyUnavailable { checks += 1 }
    migrated.enableRoutingIntentV2 = true
    let migratedOutput = try B.build(migrated)
    try check(!migratedOutput.candidates.isEmpty && migratedOutput.intent.isEmpty &&
              migratedOutput.candidates.allSatisfy { ($0["surface"] as? String) == "codex" } &&
              Set(migratedOutput.candidates.compactMap { $0["effort"] as? String }).count > 1,
              "activated bare provider retains model/effort candidates rather than forcing max")
    let migratedWire = try JSONSerialization.jsonObject(with: B.catalogData(migratedOutput,
        taskID: migrated.taskID, requestSHA256: migrated.requestSHA256)) as! [String: Any]
    try check(migratedWire["routing_intent_v2"] != nil && migratedWire["routing_intent"] == nil,
              "v2 catalog marker is separate from legacy object")
    migrated.request = "use gpt-6-sol reasoning:high"; migrated.requestSHA256 = C.digest(Data(migrated.request.utf8))
    let unavailableV2 = try B.build(migrated)
    try check(unavailableV2.candidates.isEmpty && reasons(unavailableV2).contains(where: { $0.contains("explicit_constraint_unavailable") }),
              "unavailable signed tuple is explained hold not model/effort substitution")
    // 2026-11-07 (every pool at quota_zero): an empty v2 catalog still binds
    // as an explained hold. It carries model_tiers (empty) beside
    // routing_intent_v2, and the contract accepts it against the v2 request
    // instead of failing as invalidObservation.
    let emptyV2Data = try B.catalogData(unavailableV2, taskID: migrated.taskID, requestSHA256: migrated.requestSHA256)
    let emptyV2Wire = try JSONSerialization.jsonObject(with: emptyV2Data) as! [String: Any]
    let emptyV2Request = C.Request(taskID: migrated.taskID, request: migrated.request, requestSHA256: migrated.requestSHA256,
        objective: migrated.request, policySHA256: C.digest(Data("p".utf8)), sourceFingerprint: C.digest(Data("s".utf8)),
        mode: .auto, materialRefs: [], budget: .init(maxAttempts: 2, maxParallel: 4, maxCostUnits: nil, maxDurationMS: 60_000),
        routingIntentPolicyVersion: C.RoutingIntentV2.version)
    let emptyV2Catalog = try C.decodeCatalog(emptyV2Data, request: emptyV2Request)
    try check(emptyV2Catalog.candidates.isEmpty && (emptyV2Wire["model_tiers"] as? [String: Any])?.isEmpty == true &&
              emptyV2Wire["routing_intent_v2"] != nil && emptyV2Catalog.exclusions?.isEmpty == false,
              "an empty v2 catalog carries empty model_tiers and validates as an explained hold")
    migrated.routingIntentPolicyVersion = "future-v9"
    try check(B.providersToProbe(migrated).isEmpty, "unknown migration version cannot probe")
    migrated.routingIntentPolicyVersion = nil; migrated.enableRoutingIntentV2 = true
    try check(try B.catalogData(B.build(migrated), taskID: migrated.taskID, requestSHA256: migrated.requestSHA256) ==
              B.catalogData(B.build({ var x = migrated; x.enableRoutingIntentV2 = false; return x }()), taskID: migrated.taskID,
                            requestSHA256: migrated.requestSHA256), "host capability alone does not reinterpret legacy request")
    for text in ordinaryV2 {
        var value = input(text, chat: false, readOnly: true)
        value.routingIntentPolicyVersion = C.RoutingIntentV2.version
        value.enableRoutingIntentV2 = true
        let output = try B.build(value)
        try check(!output.candidates.isEmpty && output.intentV2?.state == "resolved" &&
                  Set(output.candidates.compactMap { $0["surface"] as? String }) == ["codex", "claude"],
                  "activated ordinary Auto retains both native providers instead of holding or false pinning: \(text)")
    }
    for text in ["don't use Codex", "if Codex unavailable use Claude", "use gpt-unobserved-new reasoning:high"] {
        var value = input(text, chat: false, readOnly: true)
        value.routingIntentPolicyVersion = C.RoutingIntentV2.version
        value.enableRoutingIntentV2 = true
        do { _ = try B.build(value); throw NSError(domain: "R10Scope", code: 1) }
        catch B.Failure.intentUnresolved { checks += 1 }
    }
    if failures8t != 0 {
        finished = true
        FileHandle.standardError.write(Data(
            "RCC native catalog builder: \(checks) checks OK; \(failures8t) failed (8t row IDs above); model calls 0\n".utf8))
        throw NSError(domain: "RCCNativeCatalogBuilderFixture", code: 1)
    }
    finished = true
    print("RCC native catalog builder: \(checks) checks OK; model calls 0")
}

/// The former inline `rccNativeCatalog` row loop (build 7bf2409), kept only
/// as a reference to prove that row identity and bytes did not change.
private func legacyRows(_ input: RCCNativeCatalogBuilder.Input, chatRefused: Bool) -> [[String: Any]] {
    var candidates: [[String: Any]] = []
    for profile in input.profiles.sorted(by: { $0.action < $1.action }) {
        guard ["codex", "claude"].contains(profile.provider), profile.provider != "codex" || input.showCodex else { continue }
        let available = profile.provider == "codex"
            ? input.codexModels.contains { $0.slug == profile.model && $0.supportedEfforts.contains(profile.effort) }
            : input.claudeModels.contains { $0.model == profile.model && $0.supportedEfforts.contains(profile.effort) }
        guard available, input.auth[profile.provider] == .subscription else { continue }
        let account = input.accountIDs[profile.provider] ?? ""
        let quota = profile.provider == "codex" ? input.codexQuota : input.claudeQuota
        let remaining = quota?.effectiveRemaining(accountID: account, model: profile.model, now: input.now)
        if remaining == 0 { continue }
        let scopes = input.requireReadOnly || ScopeResolution.resolve(input.request).scope == .readOnly
            ? ["read_only"] : ["read_only", "workspace_write"]
        for scope in scopes {
            let surfaces = scope == "read_only" ? [profile.provider, profile.provider == "codex" ? "gpt-chat" : "claude-chat"] : [profile.provider]
            for surface in surfaces {
                guard input.providerPreference == "auto" || input.providerPreference == surface else { continue }
                if surface.hasSuffix("-chat"), chatRefused { continue }
                let tools = surface.hasSuffix("-chat") ? [] : scope == "read_only" ? ["read", "execute"] : ["read", "write", "execute"]
                let tuple = [surface, profile.provider, account, profile.model, profile.effort, scope, input.executorContractSHA256].joined(separator: "\n")
                let digest = RCCRuntimeContract.digest(Data(tuple.utf8))
                candidates.append(["id": "cfg-" + String(digest.prefix(32)), "surface": surface,
                    "transport": profile.provider == "codex" ? "codex_app_server" : "claude_cli",
                    "account_id": account, "model": profile.model, "effort": profile.effort, "tools": tools,
                    "scope": scope, "permission_profile": scope,
                    "quota_pool": profile.provider == "codex" ? "openai_codex" : "anthropic_shared",
                    "allowed_paths": scope == "workspace_write" ? ["**"] : [], "configuration_sha256": digest,
                    "availability": "available", "availability_observed_at_ms": Int64(input.now.timeIntervalSince1970 * 1000),
                    "availability_valid_until_ms": Int64(input.now.addingTimeInterval(120).timeIntervalSince1970 * 1000),
                    "quota_remaining_fraction": remaining.map { $0 / 100 } as Any? ?? NSNull(),
                    "quota_observed_at_ms": quota.map { Int64($0.observedAt.timeIntervalSince1970 * 1000) } as Any? ?? NSNull(),
                    "quota_valid_until_ms": quota.flatMap { $0.isFresh(accountID: account, now: input.now) ? Int64($0.observedAt.addingTimeInterval(120).timeIntervalSince1970 * 1000) : nil } as Any? ?? NSNull(),
                    "quality_state": "policy_admitted", "estimated_cost_units": NSNull()])
            }
        }
    }
    return candidates
}

/// What the real JS resolver binds for one host node (read-only unless
/// `scope` says workspace_write) on exactly these catalog bytes, by the one
/// admission law (build 407): "reference" with no certifying source,
/// "certified" with a registered sound_full node verifier that applies to the
/// node (R0 (b), K4). Returns "pool/model/effort/route_kind", then ">model" of its
/// escalation reference when it has one, or "error:<code>".
private func javascriptRoute(_ catalog: Data, admission: String = "reference", now: Date,
                             scope: String = "read_only", explicitRoutes: [String]? = nil, routeIndex: Int = 0) throws -> String {
    let script = """
    import {pathToFileURL} from 'node:url';
    import {readFileSync} from 'node:fs';
    const {resolveRoutePlan,registerNodeVerifiers}=await import(pathToFileURL(process.argv[1]).href);
    (await import(pathToFileURL(process.argv[1]).href)).configureLocalModel('qwen3.5:4b');
    const catalog=JSON.parse(readFileSync(0,'utf8'));
    const write=process.argv[4]==='workspace_write';
    const explicit=JSON.parse(process.argv[5]), ordinal=Number(process.argv[6]);
    const id=explicit?'requested-'+(ordinal+1):'n';
    const instruction=explicit?'Explain the login function':write?'Fix the login bug in Sources/App.swift':'Explain the login function';
    const task={mode:explicit?'explicit_routing_test':'auto',task_id:catalog.task_id,request_sha256:catalog.request_sha256,budget:{max_cost_units:null},
      host_context:{require_read_only:!write,...(explicit?{explicit_routes:explicit.map(surface=>({surface,instruction}))}:{})}};
    const plan={schema:1,task_id:catalog.task_id,request_sha256:catalog.request_sha256,nodes:[{id,
      instruction,dependencies:[],kind:'agent',scope:process.argv[4],owned_paths:write?['Sources/App.swift']:[],context_refs:[]}]};
    const verifierRegistry=process.argv[3]==='certified'?await registerNodeVerifiers(new Map([['fixture-sound',
      {id:'fixture-sound',scope:'read_only',surfaces:['agent','chat'],soundness:'sound_full',applies:()=>true,
        refutations:[{instruction:'Explain the login function',output:'fixture wrong answer'}],
        verify:async input=>({passed:input.output==='fixture answer',reason:'fixture'})}]])):null;
    try {
      const d=resolveRoutePlan(plan,task,catalog,Number(process.argv[2]),{verifierRegistry}).decisions[id];
      process.stdout.write(`${d.quota_pool}/${d.model}/${d.effort}/${d.reason.split(';')[1]}`+
        (d.ladder?.reference_model?'>'+d.ladder.reference_model:''));
    } catch (error) { process.stdout.write('error:'+(error.code??'unknown')); }
    """
    let surfaces = explicitRoutes.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) } ?? "null"
    return try javascriptModule(script, arguments: [String(Int64(now.timeIntervalSince1970 * 1000)), admission, scope,
                                                   surfaces, String(routeIndex)], input: catalog)
}

/// What the real JS host plan and admission law bind for every node of one
/// request on exactly these catalog bytes (build 407: hostPlan, then
/// resolveRoutePlan with no certifying source): "<request_class>|<node>=
/// <surface>/<model>/<effort>/<scope>/<admission token>,...", or "error:<code>".
private func javascriptHostRoute(_ catalog: Data, request: String, now: Date, write: Bool, material: Bool,
                                 explicit: [String]?) throws -> String {
    let script = """
    import {pathToFileURL} from 'node:url';
    import {readFileSync} from 'node:fs';
    const {hostPlan,resolveRoutePlan}=await import(pathToFileURL(process.argv[1]).href);
    (await import(pathToFileURL(process.argv[1]).href)).configureLocalModel('qwen3.5:4b');
    const catalog=JSON.parse(readFileSync(0,'utf8'));
    const [now,request,write,material,explicit]=[Number(process.argv[2]),process.argv[3],process.argv[4]==='1',
      process.argv[5]==='1',JSON.parse(process.argv[6])];
    const routes=explicit?explicit.map((surface,index)=>({surface,instruction:'route '+(index+1)+': '+request})):null;
    const task={mode:routes?'explicit_routing_test':'auto',task_id:catalog.task_id,request,request_sha256:catalog.request_sha256,
      material_refs:material?['material-1']:[],budget:{max_cost_units:null},
      host_context:{require_read_only:!write,...(routes?{explicit_routes:routes}:{})}};
    try {
      const plan=hostPlan(task,catalog);
      const resolved=resolveRoutePlan(plan,task,catalog,now);
      process.stdout.write(catalog.request_class+'|'+resolved.plan.nodes.map(node=>{const d=resolved.decisions[node.id];
        return `${node.id}=${d.surface}/${d.model}/${d.effort}/${node.scope}/`+d.reason.split(';').find(x=>x.startsWith('admitted_'));}).join(','));
    } catch (error) { process.stdout.write('error:'+(error.code??'unknown')); }
    """
    let routes = explicit.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) } ?? "null"
    return try javascriptModule(script, arguments: [String(Int64(now.timeIntervalSince1970 * 1000)), request,
                                                   write ? "1" : "0", material ? "1" : "0", routes], input: catalog)
}

/// Runs one inline ES module against the sealed runtime module path (a real
/// Node import; no runtime, adapter or provider is started).
private func javascriptModule(_ script: String, arguments: [String] = [], input bytes: Data) throws -> String {
    let runtimeModule = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/openclaw-os1-bridge/rcc-runtime.mjs")
    let pinnedNode = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/node-v24.20.0/bin/node")
    let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    if let override = ProcessInfo.processInfo.environment["OS1_RCC_CONTRACT_NODE"] { process.executableURL = URL(fileURLWithPath: override) }
    else if FileManager.default.isExecutableFile(atPath: pinnedNode.path) { process.executableURL = pinnedNode }
    else { process.executableURL = URL(fileURLWithPath: "/usr/bin/env") }
    process.arguments = (process.executableURL?.path == "/usr/bin/env" ? ["node"] : []) +
        ["--input-type=module", "-e", script, runtimeModule.path] + arguments
    process.standardInput = input; process.standardOutput = output; process.standardError = errors
    try process.run(); try input.fileHandleForWriting.write(contentsOf: bytes); try input.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    _ = errors.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    return process.terminationStatus == 0 ? text : ""
}

/// The JS runtime's own fingerprint for canonical host bytes (a real Node
/// import of the sealed module; no runtime, adapter or provider is started).
private func javascriptHostFingerprint(_ bytes: Data) throws -> String {
    try javascriptModule("""
    import {pathToFileURL} from 'node:url';
    import {readFileSync} from 'node:fs';
    const {hostContextFingerprint}=await import(pathToFileURL(process.argv[1]).href);
    (await import(pathToFileURL(process.argv[1]).href)).configureLocalModel('qwen3.5:4b');
    process.stdout.write(hostContextFingerprint(JSON.parse(readFileSync(0,'utf8'))));
    """, input: bytes)
}


/// Release 8t W-R truth rows. Grid strings (and its neutral correction) are not drawn from owner requests.
// The lead's neutral WR26 inputs, with the same path and predicate ledger.
// The production profile table is read as inert data, just as in the probe;
// using the smaller held-reader inventory would make plain-pool and parity
// assertions compare a different catalog.
private func runWR26Checks(makeInput: (String, String) -> RCCNativeCatalogBuilder.Input,
                           check: (Bool, String) -> Void) {
    typealias B = RCCNativeCatalogBuilder
    typealias STI = ServiceTierIntent
    let witness = #"""
[{"id":"A1","text":"gpt-6.2-astra 모델로 해줘: 최고 품질로 번역해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]},"claude":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]},"auto-unmarked":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]},"amendment-codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]}}},
{"id":"A2","text":"Run gpt-6.2-sol on this: compare the result with gpt-6.1-sol","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["Two different models"]},"claude":{"class":"refused","kind":"intent_unresolved","sentence_has":["Two different models"]},"auto-unmarked":{"class":"refused","kind":"intent_unresolved","sentence_has":["Two different models"]},"amendment-codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["Two different models"]}}},
{"id":"A3","text":"gpt-6.2-sol 모델로 해줘, 리즈닝: turbo. 회의록을 세 줄로 요약해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["리즈닝 값을 알 수 없어"]},"claude":{"class":"refused","kind":"intent_unresolved","sentence_has":["리즈닝 값을 알 수 없어"]},"auto-unmarked":{"class":"refused","kind":"intent_unresolved","sentence_has":["리즈닝 값을 알 수 없어"]},"amendment-codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["리즈닝 값을 알 수 없어"]}}},
{"id":"A4","text":"Run gpt-6.2-sol on this: use the best model names in the table header","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A5","text":"gpt-6.2-sol을 사용해줘. claude-opus-4-8 말고 다른 결과와 비교해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A6","text":"gpt-6.2-astra와 gpt-5.5 둘 다 써서 이 함수의 변수 이름을 정리해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A7","text":"With claude-haiku-5-5, translate the notice at the highest quality","lang":"en","expect":{"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"},"codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A8","text":"claude-fable-5-2가 해줘: 결과는 최대 다섯 줄로 요약해줘","lang":"ko","expect":{"claude":{"class":"refused","kind":"intent_unresolved"},"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A9","text":"Tidy the notes and match the quality of the last report. Run gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A10","text":"gpt-6.2-sol: 이 문단을 최고 품질로 번역해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]},"claude":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]},"auto-unmarked":{"class":"refused","kind":"intent_unresolved","sentence_has":["품질 목표"]}}},
{"id":"A11","text":"Run gpt-6.2-sol on this with reasoning: turbo. Tidy the meeting notes","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"A12","text":"gpt-6.3-astra에서 실행해줘: 출력 형식은 지난번과 똑같이 맞춰줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"C1","text":"gpt-6.2-astra 모델로 해줘: 회의록을 세 줄로 요약해줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-astra"},"auto-unmarked":{"class":"catalog","runs":"gpt-6.2-astra"}}},
{"id":"C2","text":"gpt-6.2-sol 로그에서 리즈닝: turbo 라고 적힌 줄을 지워줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true}}},
{"id":"C3","text":"opus 말고 이 함수 고쳐줘. 비교 기준은 gpt-6.3-astra 결과표야","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true}}},
{"id":"C4","text":"astra로 해줘, gpt-6.3-astra 말고. 이 함수 정리","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6-astra","family":"astra"},"auto-unmarked":{"class":"catalog","runs":"gpt-6-astra"}}},
{"id":"C5","text":"gpt-6.2-astra 말고 자동으로 이 표의 자릿수만 맞춰 줘.","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true}}},
{"id":"C6","text":"gpt-6.2-sol 릴리스 노트를 최고 품질로 번역해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true}}},
{"id":"C7","text":"Use the best wording when you describe gpt-6.2-sol in the changelog","lang":"en","expect":{"codex":{"plain":true},"claude":{"plain":true}}},
{"id":"C8","text":"gpt-6.1-sol 모델로 해줘: gpt-6.2-sol 결과와 비교해줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.1-sol"}}},
{"id":"C9","text":"gpt-6.2-astra로 해줘: 최고 품질로 번역해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true}}},
{"id":"C10","text":"Run gpt-6.2-sol on this: summarize the meeting notes in three lines","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved","sentence_has":["gpt-6.2-sol"]},"auto-unmarked":{"class":"refused","kind":"intent_unresolved","sentence_has":["gpt-6.2-sol"]}}},
{"id":"C11","text":"The string gpt-6.2-sol appears twice in the log; use the best wording to say so","lang":"en","expect":{"codex":{"plain":true}}},
{"id":"B1","text":"gpt-6.2-sol ultra is not necessary. Sort the label list.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null},"auto-unmarked":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null},"amendment-codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null},"claude":{"class":"refused","kind":"explicit_constraint_unavailable:gpt-6.2-sol","sentence_lacks":["reasoning: ultra"]}}},
{"id":"B2","text":"gpt-6.2-sol xhigh로 안 해도 돼. 회의록 초안의 오타를 고쳐줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null},"auto-unmarked":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null},"claude":{"class":"refused","sentence_lacks":["xhigh로 해줘"]}}},
{"id":"B3","text":"claude-haiku-5-5 ultra is not necessary. Sort the label list.","lang":"en","expect":{"claude":{"class":"catalog","runs":"claude-haiku-5-5","exact":"claude-haiku-5-5","effort":null},"auto-unmarked":{"class":"catalog","runs":"claude-haiku-5-5","exact":"claude-haiku-5-5","effort":null}}},
{"id":"B4","text":"gpt-6.2-sol xhigh is not necessary, low effort is enough. Fix the typos in the meeting notes draft.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"low"},"auto-unmarked":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"low"}}},
{"id":"B5","text":"claude-fable-5-2 max로 안 해도 돼, 리즈닝은 낮게 해줘. 회의록 초안의 오타를 고쳐줘","lang":"ko","expect":{"claude":{"class":"catalog","runs":"claude-fable-5-2","exact":"claude-fable-5-2","effort":"low"}}},
{"id":"B6","text":"gpt-6.2-sol로 해줘, reasoning: high 없이 낮게 추론해줘. 표를 정리해줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"low"},"auto-unmarked":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"low"}}},
{"id":"B7","text":"Use gpt-6.2-sol for this: reasoning: medium is unnecessary, keep thinking low. Tidy the notes.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"low"}}},
{"id":"B8","text":"Use claude-haiku-5-5 for this: reasoning: ultra is not necessary, fix the typos in the meeting notes draft.","lang":"en","expect":{"claude":{"class":"catalog","runs":"claude-haiku-5-5","exact":"claude-haiku-5-5","effort":null}}},
{"id":"B9","text":"Use gpt-6.2-sol for this: reasoning: xhigh is not necessary, fix the typos in the meeting notes draft.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null}}},
{"id":"B10","text":"gpt-6.2-sol로 해줘, 리즈닝: xhigh 는 과해. 회의록 초안의 오타를 고쳐줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null}}},
{"id":"B11","text":"Fix the typos in the meeting notes draft. gpt-6.2-sol xhigh is not necessary.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null}}},
{"id":"B12","text":"gpt-6.3-astra xhigh is not necessary. Fix the typos in the meeting notes draft.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.3-astra","exact":"gpt-6.3-astra","effort":null}}},
{"id":"D1","text":"gpt-6.2-sol xhigh, 지원되나요?","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"xhigh"}}},
{"id":"D2","text":"gpt-6.2-sol xhigh, is that option available?","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"xhigh"}}},
{"id":"D3","text":"Use gpt-6.2-sol to sort the label list. Ultra reasoning is not necessary.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":null}}},
{"id":"D4","text":"model: claude-haiku-5-5, reasoning: ultracode. Sort the label list.","lang":"en","expect":{"claude":{"class":"refused","kind":"intent_unresolved","sentence_has":["has no 'ultracode' reasoning"]}}},
{"id":"D5","text":"gpt-6.2-sol로 해줘, reasoning: xhigh. 표를 정리해줘","lang":"ko","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"xhigh"}}},
{"id":"D6","text":"gpt-6.2-sol xhigh. Fix the typos in the meeting notes draft.","lang":"en","expect":{"codex":{"class":"catalog","runs":"gpt-6.2-sol","exact":"gpt-6.2-sol","effort":"xhigh"}}},
{"id":"D7","text":"gpt-6.2-sol xhigh is not needed. Sort the label list.","lang":"en","expect":{"codex":{"same_as_base":true}}},
{"id":"D8","text":"gpt-6.2-sol로 해줘. reasoning: xhigh 말고 회의록 초안의 오타를 고쳐줘","lang":"ko","expect":{"codex":{"same_as_base":true}}},
{"id":"P1","text":"With astra ultra fast 6.3 high, review the design.","lang":"en","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true},"amendment-codex":{"same_as_base":true}}},
{"id":"P2","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 sol fast 6.2 high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"P3","text":"With sol fast 6.2 high, tidy this table.","lang":"en","expect":{"codex":{"class":"catalog","tier":"priority","family":null,"exact":null},"claude":{"same_as_base":true},"auto":{"same_as_base":true}}},
{"id":"P4","text":"With sol fast 6.1 high, tidy this table.","lang":"en","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"P5","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 설계 문서 검토해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 astra 패스트 6.3 max로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"P6","text":"이 설계는 astra 울트라 패스트 6.3 high로 검토해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"P7","text":"With sol ultra fast 6.2 high, tidy this table.","lang":"en","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"M1","text":"reasoning: high\ngpt-6.2-sol 요금 문단을 요약해줘","lang":"ko","expect":{"codex":{"class":"catalog","effort":"high","exact":null,"family":null},"claude":{"class":"catalog","effort":"high","exact":null,"family":null},"auto-unmarked":{"class":"catalog","effort":"high","exact":null,"family":null},"amendment-codex":{"class":"catalog","effort":"high","exact":null,"family":null}}},
{"id":"M2","text":"reasoning: high\ngpt-6.3-astra is not mentioned in chapter 2; add a footnote that says so","lang":"en","expect":{"codex":{"class":"catalog","effort":"high","exact":null,"family":null},"auto-unmarked":{"class":"catalog","effort":"high","exact":null,"family":null}}},
{"id":"M3","text":"effort: low\ngpt-6.2-astra options table needs a header row","lang":"en","expect":{"codex":{"class":"catalog","effort":"low","exact":null,"family":null}}},
{"id":"M4","text":"리즈닝: low\nclaude-haiku-5-5 설정 파일의 들여쓰기를 고쳐줘","lang":"ko","expect":{"claude":{"class":"catalog","effort":"low","exact":null,"family":null},"codex":{"class":"catalog","effort":"low","exact":null,"family":null}}},
{"id":"M5","text":"reasoning: low\nList max gpt-6.2-sol effort values from the sheet","lang":"en","expect":{"codex":{"class":"catalog","effort":"low","exact":null,"family":null}}},
{"id":"M6","text":"reasoning: high\nabc-1.2-xyz 요금 문단을 요약해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"M7","text":"reasoning: high\n`gpt-6.2-sol` 요금 문단을 요약해줘","lang":"ko","expect":{"codex":{"class":"catalog","effort":"high","exact":null,"family":null},"claude":{"class":"catalog","effort":"high","exact":null,"family":null}}},
{"id":"M8","text":"추론: xhigh\ngpt-6.2-sol 토큰 사용량 표를 월별로 합쳐줘","lang":"ko","expect":{"codex":{"class":"catalog","effort":"xhigh","exact":null,"family":null}}},
{"id":"F1","text":"opus gpt-6.2-sol 모델 문서를 번역해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F2","text":"model gpt-6.2-sol opus 문서를 번역해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F3","text":"sonnet claude-haiku-5-5 모델 문서를 번역해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F4","text":"astra gpt-6.2-sol 모델 문서를 번역해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F5","text":"sonnet claude-haiku-5-5 model notes: translate them into Korean","lang":"en","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F6","text":"terra gpt-6.2-astra 모델 메모를 표로 정리해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F7","text":"claude gpt-6.2-sol opus 메모를 표로 정리해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"F1t","text":"opus zzz-9.9-foo 모델 문서를 번역해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true},"amendment-codex":{"same_as_base":true}}},
{"id":"G1","text":"opus로 돌려줘. gpt-6.2-sol 로그도 정리해줘","lang":"ko","expect":{"claude":{"class":"catalog","family":"opus","runs":"claude-opus-5-5","exact":null},"auto-unmarked":{"class":"catalog","family":"opus","runs":"claude-opus-5-5"},"codex":{"family":"opus","exact":null}}},
{"id":"G2","text":"sonnet 모델로 claude-haiku-5-5 요금표를 정리해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true},"amendment-codex":{"same_as_base":true}}},
{"id":"G3","text":"astra 모델로 gpt-6.2-sol 응답 로그를 표로 정리해줘","lang":"ko","expect":{"codex":{"class":"catalog","family":"astra","runs":"gpt-6-astra","exact":null},"auto-unmarked":{"class":"catalog","family":"astra","runs":"gpt-6-astra"},"amendment-codex":{"class":"catalog","family":"astra","runs":"gpt-6-astra"}}},
{"id":"G4","text":"Use sonnet for this: summarize the claude-haiku-5-5 release notes","lang":"en","expect":{"codex":{"same_as_base":true},"claude":{"same_as_base":true},"auto-unmarked":{"same_as_base":true},"amendment-codex":{"same_as_base":true}}},
{"id":"G5","text":"gpt-6.2-sol 메모를 terra 모델로 요약해줘","lang":"ko","expect":{"codex":{"class":"catalog","family":"terra","runs":"gpt-6.1-terra","exact":null},"auto-unmarked":{"class":"catalog","family":"terra","runs":"gpt-6.1-terra"}}},
{"id":"G6","text":"reasoning: high\ngpt-6.2-sol 말고 다른 열만 남겨줘","lang":"ko","expect":{"codex":{"class":"catalog","effort":"high","exact":null,"family":null},"claude":{"class":"catalog","effort":"high","exact":null,"family":null},"auto-unmarked":{"class":"catalog","effort":"high","exact":null,"family":null},"amendment-codex":{"same_as_base":true}}},
{"id":"G8","text":"리즈닝 gpt-6.2-sol 높게 나온 항목만 표로 정리해줘","lang":"ko","expect":{"codex":{"plain":true},"claude":{"plain":true},"auto-unmarked":{"plain":true},"amendment-codex":{"plain":true}}},
{"id":"K1","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.2-sol fast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K2","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n그게 아니라 gpt-6.3-astra fast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K3","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.3-astra 패스트 max로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K4","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 sol 6.2 fast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K5","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.2-astra ultrafast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K6","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니, gpt-6.2-sol fast high로 다시 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K7","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\nTidy this table\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\nNo, gpt-6.2-sol fast high","lang":"en","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K8","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.2-sol high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K9","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.2-sol fast로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K10","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.1-sol fast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K11","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\n아니 gpt-6.2-sol fast high 요금표도 넣어줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}},
{"id":"K12","text":"Continue the user's existing task with the latest correction below. This is an amendment, not a new standalone explanation request. Retain the original authorized scope and prohibitions; do not repeat already executed changes. Inspect actual state before further changes, and do not treat an older source snapshot as proof of the current deployed release.\n\nORIGINAL USER REQUEST:\n이 표 정리해줘\n\nLATEST USER CORRECTION (takes precedence where it changes the requested behavior):\ngpt-6.2-sol fast high로 해줘","lang":"ko","expect":{"codex":{"same_as_base":true},"auto":{"same_as_base":true},"auto-unmarked":{"same_as_base":true}}}]
"""#
    guard let rows = (try? JSONSerialization.jsonObject(with: Data(witness.utf8))) as? [[String: Any]],
          rows.count == 85 else { check(false, "WR26 acceptance row inventory"); return }
    // WR30 exercises the lead’s X/L/J/S/R ledger with the same composed builder and ingress.
    let wr30Witness = #"""
[
{"id":"X1","text":"Summarize the storage note: 17 \"Margin. Use gpt-6.2-sol. Footer.\" terra units.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"X1t","text":"Summarize the storage note: 17 \"Margin. Use sample-9. Footer.\" terra units.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"X2","text":"Summarize the storage note: 17 \"Margin. Use claude-haiku-5-5. Footer.\" terra units.\nreasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"X3","text":"저장 메모를 요약해줘: 17 \"여백. gpt-6.3-astra로 해줘. 끝.\" terra 단위.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"X5","text":"Summarize the storage note: 17 `Margin. Use gpt-6.2-sol. Footer.` terra units.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"X4","text":"Use gpt-6.2-sol. Summarize the storage note: 17 \"Margin. Footer.\" terra units.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"L1","text":"Latency table:\ngpt-6.2-sol:\n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L1t","text":"Latency table:\nsample-9:\n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L2","text":"Notes:\nclaude-haiku-5-5:\nlatency 90 ms\nreasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L3","text":"Results\nclaude-haiku-5-5:\n3 errors\nUse the best model to summarize.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L4","text":"Results; gpt-6.2-sol:; 3 errors. Use the best model to summarize.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L5","text":"gpt-6.2-sol: . Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L6","text":"Models compared:\ngpt-6.2-sol,\ngpt-6.1-sol\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null}}},
{"id":"L6t","text":"Models compared:\nsample-9,\ngpt-6.1-sol\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null}}},
{"id":"L7","text":"gpt-6.3-astra:\n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L8","text":"측정 결과\ngpt-6.2-astra:\n120 ms\n리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L10","text":"gpt-6.2-sol ->\n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"L11","text":"Latency table:\ngpt-6.2-sol: \n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"L13","text":"results:\n  gpt-6.2-sol:\n    latency: 120\n    cost: 3\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"J1","text":"gpt-6.2-sol:\nSummarize this document. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"J2","text":"gpt-6.2-sol,\nsummarize this document. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"J3","text":"gpt-6.2-sol:\nUse the best model to summarize this document.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S3","text":"Compare the two answers below.\ngpt-6.2-sol: Please provide the file first.\ngpt-6.1-sol: Summarize the report in three lines.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":"sol","effort":null,"tier":null}}},
{"id":"S15","text":"Compare the answers below.\nUser: How do I start?\ngpt-6.2-sol: Run the installer first.\nUser: And then?\ngpt-6.2-sol: Open the app.\nUse the best model to judge.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S15t","text":"Compare the answers below.\nUser: How do I start?\nsample-9: Run the installer first.\nUser: And then?\nsample-9: Open the app.\nUse the best model to judge.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S15a","text":"Compare the answers below.\nUser: How do I start?\ngpt-6.2-sol: Run the installer first.\nUser: And then?\ngpt-6.2-sol: Open the app.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S16","text":"아래 대화를 비교해줘.\n사용자: 어떻게 시작해?\ngpt-6.2-sol: 설치 파일을 먼저 실행해줘.\n사용자: 그 다음은?\ngpt-6.2-sol: 앱을 열어줘.\n리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S17","text":"Which answer is better? Use the best model.\ngpt-6.2-sol: Summarize the report in three lines.\nclaude-opus-4-8: Summarize the report in five lines.","lang":"en","expect":{"claude":{"class":"catalog","exact":null,"family":"opus","effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":"opus","effort":null,"tier":null}}},
{"id":"S20","text":"Summarize the notes below. reasoning: turbo\n# Notes\nAlpha.\ngpt-6.2-sol: summarize the appendix.\nBeta.\nGamma.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S20t","text":"Summarize the notes below. reasoning: turbo\n# Notes\nAlpha.\nsample-9: summarize the appendix.\nBeta.\nGamma.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S25","text":"Summarize the notes below. reasoning: turbo\n# Notes\nAlpha.\nRun gpt-6.2-sol on this: the appendix.\nBeta.\nGamma.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"R1","text":"gpt-6.2-sol: summarize this document. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R2","text":"gpt-6.2-sol, summarize this document. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R3","text":"Summarize this document. Use the best model.\nModel: gpt-6.2-sol","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R4","text":"gpt-6.2-sol로:\n이 문서를 요약해줘.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R5","text":"Use gpt-6.2-sol.\n120 ms\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R7","text":"gpt-6.2-sol:\n120 ms\nRun gpt-6.2-sol on this. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R8","text":"claude-haiku-5-5:\n90 ms\nclaude-haiku-5-5로 요약해줘.\n리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R9","text":"gpt-6.2-sol:\n이 문서를 요약해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R10","text":"gpt-6.2-sol:","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R11","text":"gpt-6.2-sol,","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S8","text":"Summarize the note.\nUse gpt-6.2-sol.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S19","text":"gpt-6.2-sol: summarize the notes below.\n# Notes\nAlpha.\nBeta.\nGamma.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S21","text":"# Notes\nAlpha.\nBeta.\nGamma.\nDelta.\ngpt-6.2-sol, summarize the notes above. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S30","text":"gpt-6.2-sol로:\n이 문서를 요약해줘.\n리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S30c","text":"gpt-6.2-sol로:\n이 문서를 요약해줘.\nreasoning: high","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null}}},
{"id":"S31","text":"gpt-6.2-sol: summarize this document.\nreasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S31c","text":"gpt-6.2-sol: summarize this document.\nreasoning: high","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":"high","tier":null}}},
{"id":"S32","text":"gpt-6.2-sol: summarize this document.\nnote: keep it short\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S32c","text":"gpt-6.2-sol: summarize this document.\nnote: keep it short","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S33","text":"claude-haiku-5-5: 회의록을 정리해줘.\n형식: 표\n리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"S34","text":"gpt-6.2-sol, summarize this document.\neffort: turbo","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S35","text":"gpt-6.2-sol: summarize this document.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"S36","text":"Run gpt-6.2-sol on this: the summary.\nreasoning: turbo\nformat: table","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"R4t","text":"sample-9로:\n이 문서를 요약해줘.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}}
]
"""#
    guard let wr30Rows = (try? JSONSerialization.jsonObject(with: Data(wr30Witness.utf8))) as? [[String: Any]],
          wr30Rows.count == 55 else { check(false, "WR30 acceptance row inventory"); return }
    // WR31: a fraction, a letter number and a decimal digit are all the blank on a later arrow line under 8T-L57.
    // At the head, the decimal-digit arrow is refused: a control for position, not for digit content.
    let wr31Witness = #"""
[
{"id":"A-fraction","text":"Copy the tags into a list.\ngpt-6.2-sol -> ½\nUse the top model.","lang":"en","expect":{"codex":{"plain":true}}},
{"id":"A-letter-number","text":"Copy the tags into a list.\ngpt-6.2-sol -> Ⅻ\nUse the top model.","lang":"en","expect":{"codex":{"plain":true}}},
{"id":"A-decimal-digit","text":"Copy the tags into a list.\ngpt-6.2-sol -> ٢\nUse the top model.","lang":"en","expect":{"codex":{"plain":true}}},
{"id":"A-head-arrow","text":"gpt-6.2-sol -> ٢\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"}}}
]
"""#
    guard let wr31Rows = (try? JSONSerialization.jsonObject(with: Data(wr31Witness.utf8))) as? [[String: Any]],
          wr31Rows.count == 4 else { check(false, "WR31 acceptance row inventory"); return }
    // WR32: the lead's whole-text witness, including HF4 and HF5 for the long-input ALL path.
    let wr32Witness = #"""
[
{"id":"HP1","text":"Tidy the notes. gpt-6.2-sol, summarize them. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP2","text":"Tidy the notes.\ngpt-6.2-sol, summarize them.\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP3","text":"Tidy the notes.\ngpt-6.2-sol: summarize them.\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP4","text":"Tidy the notes.\ngpt-6.2-sol -> summarize them.\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HP5","text":"Tidy the notes.\ngpt-6.2-sol가 해줘.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP6","text":"Tidy the notes.\nRun gpt-6.2-sol on this.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP7","text":"Tidy the notes.\nSwitch to gpt-6.2-sol.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP8","text":"Tidy the notes.\ngpt-6.2-sol로 해줘.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP9","text":"# Notes\nAlpha.\nBeta.\nGamma.\nDelta.\ngpt-6.2-sol, summarize the notes above. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP10","text":"gpt-6.2-sol:\n120 ms\nRun gpt-6.2-sol on this. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP11","text":"Copy the table into a list.\ngpt-6.2-sol, summarize it.\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP12","text":"Use the top model.\ngpt-6.2-sol, summarize the notes.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP13","text":"Use the top model. gpt-6.2-sol: summarize the notes.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP14","text":"Tidy the notes. Ask gpt-6.2-sol to summarize them. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP15","text":"Tidy the notes. Have gpt-6.2-sol summarize them. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP16","text":"Tidy the notes.\ngpt-6.2-sol에게 맡겨줘.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP17","text":"Tidy the notes.\ngpt-6.2-sol한테 시켜줘.\nUse the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP18","text":"gpt-6.2-sol, summarize the notes. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP19","text":"gpt-6.2-sol가 해줘. 회의록을 정리해줘. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HP20","text":"Tidy the notes with gpt-6.2-sol. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL1","text":"Use the top model.\nRun gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL2","text":"reasoning: turbo\nRun gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL3","text":"Use the top model. gpt-6.2-sol가 해줘.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL4","text":"Do not use opus. Switch to gpt-6.2-sol.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL5","text":"Use the top model. Ask gpt-6.2-sol to summarize the notes.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL7","text":"Use the top model.\ngpt-6.2-sol로 해줘.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL8","text":"Summarize the notes. Use the top model. Run gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL9","text":"Run gpt-6.2-sol on this. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HL10","text":"Summarize the notes. Run gpt-6.2-sol on this. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-k1","text":"긴 문서는 gpt-6.2-sol로 돌려? 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-m0","text":"gpt-6.3-astra로 돌려? 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-n0","text":"요즘도 gpt-6.3-astra 써? Use the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HN-q3","text":"보통 gpt-6.2-sol로 처리해? 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-q20","text":"gpt-6.2-sol로 돌려도 돼? 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-w4","text":"이거 gpt-6.2-astra로 처리해?! 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-w1","text":"이 회의록 요약해줘.\n긴 문서는 gpt-6.2-sol로 돌려?\n리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-e1","text":"Should I run gpt-6.2-sol on this? Use the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HN-e2","text":"Did you run gpt-6.2-sol on this? reasoning: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HN-d3","text":"Review the list.\ngpt-6.2-sol: summarize the attached notes.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-d8","text":"Review the two answers.\ngpt-6.2-sol, summarize this document.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-d16","text":"Draft the email.\ngpt-6.2-sol, use a formal tone.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-L5l","text":"Use the best model.\nAlpha item.\nBeta item.\nGamma item.\ngpt-6.2-sol: summarize the attached notes.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-V4m","text":"Review the list.\ngpt-6.2-sol, summarize the attached notes.\nAlpha item.\nreasoning: turbo","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-c3","text":"Summarize the log. reasoning: turbo\ngpt-6.2-sol: summarize the appendix.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-c11","text":"Use the best model.\ngpt-6.2-sol: summarize the appendix.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-b18","text":"Summarize the log below.\n```\nline one\nline two\nline three\n```\nRun gpt-6.2-sol on this: the appendix.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-a23","text":"Summarize the note.\n\nAlpha.\nBeta.\nUse gpt-6.2-sol.\nGamma.\nUse the best model.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HN-l25","text":"gpt-6.2-sol:\n120 ms\nUse the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG10","text":"Run gpt-6.2-sol on this; use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG11","text":"Run gpt-6.2-sol on this! Use the best model!","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG12","text":"Use the best model, and run gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HG13","text":"I asked gpt-6.2-sol yesterday. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HG14","text":"gpt-6.2-sol was slow. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HG15","text":"Don't run gpt-6.2-sol on this. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HG16","text":"Run gpt-6.2-sol on this. Use the best model. Then translate it. Check the tone. Fix typos. Shorten it. Add a title. Number the lines. Sort the list. Make a table.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG17","text":"Run gpt-6.2-sol on this. Translate it. Check the tone. Fix typos. Shorten it. Add a title. Number the lines. Sort the list. Make a table. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG18","text":"Run gpt-6.2-sol on this. Translate it. Check the tone. Fix typos. Shorten it. Add a title. Number the lines. Sort the list. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG20","text":"Run gpt-6.2-sol on this. No wait, use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG21","text":"이 문서 요약해줘. gpt-6.2-sol가 해줘. 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG22","text":"이 문서 요약해줘.\n리즈닝: 터보\ngpt-6.2-sol가 해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG23","text":"Run gpt-6.2-sol on this.\nreasoning: high\nreasoning: low","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG25","text":"Run gpt-6.2-sol on this. Use the best model. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HG26","text":"gpt-6.2-sol, summarize the notes. 리즈닝: 터보. Use the best model.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT1","text":"Run gpt-6.2-sol on this.\nAlpha.\nUse the best model.\nBeta.\nGamma.\nDelta.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT2","text":"Run gpt-6.2-sol on this.\nAlpha.\nreasoning: turbo\nBeta.\nGamma.\nDelta.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT3","text":"Run gpt-6.2-sol on this.\nAlpha.\nBeta.\nGamma.\nDelta.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT4","text":"Run gpt-6.2-sol on this.\nLine 1 of the pasted notes.\nLine 2 of the pasted notes.\nLine 3 of the pasted notes.\nLine 4 of the pasted notes.\nLine 5 of the pasted notes.\nLine 6 of the pasted notes.\nLine 7 of the pasted notes.\nLine 8 of the pasted notes.\nLine 9 of the pasted notes.\nLine 10 of the pasted notes.\nLine 11 of the pasted notes.\nLine 12 of the pasted notes.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT5","text":"Use the best model.\nLine 1 of the pasted notes.\nLine 2 of the pasted notes.\nLine 3 of the pasted notes.\nLine 4 of the pasted notes.\nLine 5 of the pasted notes.\nLine 6 of the pasted notes.\nLine 7 of the pasted notes.\nLine 8 of the pasted notes.\nLine 9 of the pasted notes.\nLine 10 of the pasted notes.\nLine 11 of the pasted notes.\nLine 12 of the pasted notes.\nRun gpt-6.2-sol on this.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT6","text":"Run gpt-6.2-sol on this.\nLine 1 of the pasted notes.\nLine 2 of the pasted notes.\nLine 3 of the pasted notes.\nLine 4 of the pasted notes.\nLine 5 of the pasted notes.\nLine 6 of the pasted notes.\nLine 7 of the pasted notes.\nLine 8 of the pasted notes.\nLine 9 of the pasted notes.\nLine 10 of the pasted notes.\nLine 11 of the pasted notes.\nLine 12 of the pasted notes.\n리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT8","text":"gpt-6.2-sol가 해줘.\nAlpha.\nBeta.\nGamma.\nDelta.\n리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT9","text":"gpt-6.2-sol가 해줘.\nAlpha.\n리즈닝: 터보\nBeta.\nGamma.\nDelta.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HT10","text":"Run gpt-6.2-sol on this. One. Two. Three. Four. Five. Six. Seven. Eight. Nine. Ten. Eleven. Twelve.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF1","text":"Tidy the notes. gpt-6.2-sol, summarize them. Use the top model. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF2","text":"Latency table:\nrow-1 -> 7 ms\nrow-2 -> 14 ms\nrow-3 -> 21 ms\nrow-4 -> 28 ms\nrow-5 -> 35 ms\nrow-6 -> 42 ms\nrow-7 -> 49 ms\nrow-8 -> 56 ms\nrow-9 -> 63 ms\nrow-10 -> 70 ms\ngpt-6.2-sol -> 120 ms\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HF3","text":"긴 문서는 gpt-6.2-sol로 돌려? 리즈닝: 터보. Use the best model.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF4","text":"Run gpt-6.2-sol on this.\nLine 1 of the pasted notes about the quarterly review and its open items.\nLine 2 of the pasted notes about the quarterly review and its open items.\nLine 3 of the pasted notes about the quarterly review and its open items.\nLine 4 of the pasted notes about the quarterly review and its open items.\nLine 5 of the pasted notes about the quarterly review and its open items.\nLine 6 of the pasted notes about the quarterly review and its open items.\nLine 7 of the pasted notes about the quarterly review and its open items.\nLine 8 of the pasted notes about the quarterly review and its open items.\nLine 9 of the pasted notes about the quarterly review and its open items.\nLine 10 of the pasted notes about the quarterly review and its open items.\nLine 11 of the pasted notes about the quarterly review and its open items.\nLine 12 of the pasted notes about the quarterly review and its open items.\nLine 13 of the pasted notes about the quarterly review and its open items.\nLine 14 of the pasted notes about the quarterly review and its open items.\nLine 15 of the pasted notes about the quarterly review and its open items.\nLine 16 of the pasted notes about the quarterly review and its open items.\nLine 17 of the pasted notes about the quarterly review and its open items.\nLine 18 of the pasted notes about the quarterly review and its open items.\nLine 19 of the pasted notes about the quarterly review and its open items.\nLine 20 of the pasted notes about the quarterly review and its open items.\nLine 21 of the pasted notes about the quarterly review and its open items.\nLine 22 of the pasted notes about the quarterly review and its open items.\nLine 23 of the pasted notes about the quarterly review and its open items.\nLine 24 of the pasted notes about the quarterly review and its open items.\nLine 25 of the pasted notes about the quarterly review and its open items.\nLine 26 of the pasted notes about the quarterly review and its open items.\nLine 27 of the pasted notes about the quarterly review and its open items.\nLine 28 of the pasted notes about the quarterly review and its open items.\nLine 29 of the pasted notes about the quarterly review and its open items.\nLine 30 of the pasted notes about the quarterly review and its open items.\nLine 31 of the pasted notes about the quarterly review and its open items.\nLine 32 of the pasted notes about the quarterly review and its open items.\nLine 33 of the pasted notes about the quarterly review and its open items.\nLine 34 of the pasted notes about the quarterly review and its open items.\nLine 35 of the pasted notes about the quarterly review and its open items.\nLine 36 of the pasted notes about the quarterly review and its open items.\nLine 37 of the pasted notes about the quarterly review and its open items.\nLine 38 of the pasted notes about the quarterly review and its open items.\nLine 39 of the pasted notes about the quarterly review and its open items.\nLine 40 of the pasted notes about the quarterly review and its open items.\nLine 41 of the pasted notes about the quarterly review and its open items.\nLine 42 of the pasted notes about the quarterly review and its open items.\nLine 43 of the pasted notes about the quarterly review and its open items.\nLine 44 of the pasted notes about the quarterly review and its open items.\nLine 45 of the pasted notes about the quarterly review and its open items.\nLine 46 of the pasted notes about the quarterly review and its open items.\nLine 47 of the pasted notes about the quarterly review and its open items.\nLine 48 of the pasted notes about the quarterly review and its open items.\nLine 49 of the pasted notes about the quarterly review and its open items.\nLine 50 of the pasted notes about the quarterly review and its open items.\nLine 51 of the pasted notes about the quarterly review and its open items.\nLine 52 of the pasted notes about the quarterly review and its open items.\nLine 53 of the pasted notes about the quarterly review and its open items.\nLine 54 of the pasted notes about the quarterly review and its open items.\nLine 55 of the pasted notes about the quarterly review and its open items.\nLine 56 of the pasted notes about the quarterly review and its open items.\nLine 57 of the pasted notes about the quarterly review and its open items.\nLine 58 of the pasted notes about the quarterly review and its open items.\nLine 59 of the pasted notes about the quarterly review and its open items.\nLine 60 of the pasted notes about the quarterly review and its open items.\nLine 61 of the pasted notes about the quarterly review and its open items.\nLine 62 of the pasted notes about the quarterly review and its open items.\nLine 63 of the pasted notes about the quarterly review and its open items.\nLine 64 of the pasted notes about the quarterly review and its open items.\nLine 65 of the pasted notes about the quarterly review and its open items.\nLine 66 of the pasted notes about the quarterly review and its open items.\nLine 67 of the pasted notes about the quarterly review and its open items.\nLine 68 of the pasted notes about the quarterly review and its open items.\nLine 69 of the pasted notes about the quarterly review and its open items.\nLine 70 of the pasted notes about the quarterly review and its open items.\nLine 71 of the pasted notes about the quarterly review and its open items.\nLine 72 of the pasted notes about the quarterly review and its open items.\nLine 73 of the pasted notes about the quarterly review and its open items.\nLine 74 of the pasted notes about the quarterly review and its open items.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF5","text":"gpt-6.2-sol was slow yesterday.\nLine 1 of the pasted notes about the quarterly review and its open items.\nLine 2 of the pasted notes about the quarterly review and its open items.\nLine 3 of the pasted notes about the quarterly review and its open items.\nLine 4 of the pasted notes about the quarterly review and its open items.\nLine 5 of the pasted notes about the quarterly review and its open items.\nLine 6 of the pasted notes about the quarterly review and its open items.\nLine 7 of the pasted notes about the quarterly review and its open items.\nLine 8 of the pasted notes about the quarterly review and its open items.\nLine 9 of the pasted notes about the quarterly review and its open items.\nLine 10 of the pasted notes about the quarterly review and its open items.\nLine 11 of the pasted notes about the quarterly review and its open items.\nLine 12 of the pasted notes about the quarterly review and its open items.\nLine 13 of the pasted notes about the quarterly review and its open items.\nLine 14 of the pasted notes about the quarterly review and its open items.\nLine 15 of the pasted notes about the quarterly review and its open items.\nLine 16 of the pasted notes about the quarterly review and its open items.\nLine 17 of the pasted notes about the quarterly review and its open items.\nLine 18 of the pasted notes about the quarterly review and its open items.\nLine 19 of the pasted notes about the quarterly review and its open items.\nLine 20 of the pasted notes about the quarterly review and its open items.\nLine 21 of the pasted notes about the quarterly review and its open items.\nLine 22 of the pasted notes about the quarterly review and its open items.\nLine 23 of the pasted notes about the quarterly review and its open items.\nLine 24 of the pasted notes about the quarterly review and its open items.\nLine 25 of the pasted notes about the quarterly review and its open items.\nLine 26 of the pasted notes about the quarterly review and its open items.\nLine 27 of the pasted notes about the quarterly review and its open items.\nLine 28 of the pasted notes about the quarterly review and its open items.\nLine 29 of the pasted notes about the quarterly review and its open items.\nLine 30 of the pasted notes about the quarterly review and its open items.\nLine 31 of the pasted notes about the quarterly review and its open items.\nLine 32 of the pasted notes about the quarterly review and its open items.\nLine 33 of the pasted notes about the quarterly review and its open items.\nLine 34 of the pasted notes about the quarterly review and its open items.\nLine 35 of the pasted notes about the quarterly review and its open items.\nLine 36 of the pasted notes about the quarterly review and its open items.\nLine 37 of the pasted notes about the quarterly review and its open items.\nLine 38 of the pasted notes about the quarterly review and its open items.\nLine 39 of the pasted notes about the quarterly review and its open items.\nLine 40 of the pasted notes about the quarterly review and its open items.\nLine 41 of the pasted notes about the quarterly review and its open items.\nLine 42 of the pasted notes about the quarterly review and its open items.\nLine 43 of the pasted notes about the quarterly review and its open items.\nLine 44 of the pasted notes about the quarterly review and its open items.\nLine 45 of the pasted notes about the quarterly review and its open items.\nLine 46 of the pasted notes about the quarterly review and its open items.\nLine 47 of the pasted notes about the quarterly review and its open items.\nLine 48 of the pasted notes about the quarterly review and its open items.\nLine 49 of the pasted notes about the quarterly review and its open items.\nLine 50 of the pasted notes about the quarterly review and its open items.\nLine 51 of the pasted notes about the quarterly review and its open items.\nLine 52 of the pasted notes about the quarterly review and its open items.\nLine 53 of the pasted notes about the quarterly review and its open items.\nLine 54 of the pasted notes about the quarterly review and its open items.\nLine 55 of the pasted notes about the quarterly review and its open items.\nLine 56 of the pasted notes about the quarterly review and its open items.\nLine 57 of the pasted notes about the quarterly review and its open items.\nLine 58 of the pasted notes about the quarterly review and its open items.\nLine 59 of the pasted notes about the quarterly review and its open items.\nLine 60 of the pasted notes about the quarterly review and its open items.\nLine 61 of the pasted notes about the quarterly review and its open items.\nLine 62 of the pasted notes about the quarterly review and its open items.\nLine 63 of the pasted notes about the quarterly review and its open items.\nLine 64 of the pasted notes about the quarterly review and its open items.\nLine 65 of the pasted notes about the quarterly review and its open items.\nLine 66 of the pasted notes about the quarterly review and its open items.\nLine 67 of the pasted notes about the quarterly review and its open items.\nLine 68 of the pasted notes about the quarterly review and its open items.\nLine 69 of the pasted notes about the quarterly review and its open items.\nLine 70 of the pasted notes about the quarterly review and its open items.\nLine 71 of the pasted notes about the quarterly review and its open items.\nLine 72 of the pasted notes about the quarterly review and its open items.\nLine 73 of the pasted notes about the quarterly review and its open items.\nLine 74 of the pasted notes about the quarterly review and its open items.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HF7","text":"Tidy the meeting notes from the quarterly review, keep every decision and owner, remove the small talk, merge duplicate items, and sort the remaining items by the date they are due so that the list can be pasted into the tracker without further edits by anyone on the team.\nRun gpt-6.2-sol on this.\nUse the top model. Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF10","text":"Run gpt-6.2-sol on this. Use the best model. Use the top model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF11","text":"gpt-6.2-sol, summarize the notes. 리즈닝: 터보. Use the best model.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF12","text":"Review the list.\ngpt-6.2-sol: summarize the attached notes.\nUse the best model. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HF13","text":"Should I run gpt-6.2-sol on this? Use the best model. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HF14","text":"I asked gpt-6.2-sol yesterday. Use the best model. Use the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HF15","text":"Copy the table into a list.\ngpt-6.2-sol -> ½\nUse the top model. Use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HU1","text":"gpt-6.2-sol: use the best model to summarize this.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU2","text":"gpt-6.2-sol: reasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU3","text":"gpt-6.2-sol, use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU4","text":"gpt-6.2-sol -> use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HU6","text":"Latency table:\ngpt-6.2-sol: use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU7","text":"gpt-6.2-sol: don't use opus, summarize this.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU8","text":"gpt-6.2-sol: 이 문서를 요약해줘, 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU9","text":"Run gpt-6.2-sol on this and use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HU10","text":"gpt-6.2-sol가 해줘, 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU12","text":"gpt-6.2-sol: summarize this: use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU13","text":"Notes: run gpt-6.2-sol on this: use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HU14","text":"Run gpt-6.2-sol on this (use the best model).","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HU15","text":"Run gpt-6.2-sol on this, reasoning: turbo","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HU16","text":"Run gpt-6.2-sol on this - use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW1","text":"Copy the table into a list.\ngpt-6.2-sol -> ½\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW2","text":"Copy the table into a list.\ngpt-6.2-sol -> 120 ms\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW3","text":"Copy the table into a list.\ngpt-6.2-sol -> ok\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW4","text":"Copy the table into a list.\ngpt-6.2-sol, 120 ms\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"HW5","text":"Copy the table into a list.\ngpt-6.2-sol = 0.91\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW6","text":"Copy the table into a list.\ngpt-6.2-sol → 120 ms\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"HW7","text":"Copy the table into a list.\ngpt-6.2-sol ->\n½\nUse the top model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}}
]
"""#
    guard let wr32Rows = (try? JSONSerialization.jsonObject(with: Data(wr32Witness.utf8))) as? [[String: Any]],
          wr32Rows.count == 105 else { check(false, "WR32 acceptance row inventory"); return }
    // WR33: the lead's 8T-L58 witness (expect-r30-fixture-rows.json).
    let wr33Witness = #"""
[
{"id":"YK7","text":"gpt-6.2-sol이 해줘: 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YK0","text":"gpt-6.2-sol이 해줘: 리즈닝: turbo 라고 적힌 줄을 지워줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YK2","text":"gpt-6.2-sol이 해줘: claude-opus-4-8 말고 다른 결과와 비교해줘","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YE1","text":"Run gpt-6.2-sol on this: use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YE5","text":"Switch to gpt-6.2-sol for this: reasoning: turbo. Summarize the notes.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA5","text":"gpt-6.2-sol이 해줘: 회의록 정리, 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA8","text":"Run gpt-6.2-sol on this before 10:30, use the best model","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA12","text":"claude-haiku-5-5한테 시켜줘: 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA15","text":"Switch to gpt-6.2-sol for this task: use the best model; then list the typos","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA19","text":"Run gpt-6.2-sol on this, reasoning: turbo, speed: fast","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA13","text":"gpt-6.2-sol이 해줘: 리즈닝: turbo.\nLine 1 of the pasted meeting notes about the tile order and the delivery plan.\nLine 2 of the pasted meeting notes about the tile order and the delivery plan.\nLine 3 of the pasted meeting notes about the tile order and the delivery plan.\nLine 4 of the pasted meeting notes about the tile order and the delivery plan.\nLine 5 of the pasted meeting notes about the tile order and the delivery plan.\nLine 6 of the pasted meeting notes about the tile order and the delivery plan.\nLine 7 of the pasted meeting notes about the tile order and the delivery plan.\nLine 8 of the pasted meeting notes about the tile order and the delivery plan.\nLine 9 of the pasted meeting notes about the tile order and the delivery plan.\nLine 10 of the pasted meeting notes about the tile order and the delivery plan.\nLine 11 of the pasted meeting notes about the tile order and the delivery plan.\nLine 12 of the pasted meeting notes about the tile order and the delivery plan.\nLine 13 of the pasted meeting notes about the tile order and the delivery plan.\nLine 14 of the pasted meeting notes about the tile order and the delivery plan.\nLine 15 of the pasted meeting notes about the tile order and the delivery plan.\nLine 16 of the pasted meeting notes about the tile order and the delivery plan.\nLine 17 of the pasted meeting notes about the tile order and the delivery plan.\nLine 18 of the pasted meeting notes about the tile order and the delivery plan.\nLine 19 of the pasted meeting notes about the tile order and the delivery plan.\nLine 20 of the pasted meeting notes about the tile order and the delivery plan.\nLine 21 of the pasted meeting notes about the tile order and the delivery plan.\nLine 22 of the pasted meeting notes about the tile order and the delivery plan.\nLine 23 of the pasted meeting notes about the tile order and the delivery plan.\nLine 24 of the pasted meeting notes about the tile order and the delivery plan.\nLine 25 of the pasted meeting notes about the tile order and the delivery plan.\nLine 26 of the pasted meeting notes about the tile order and the delivery plan.\nLine 27 of the pasted meeting notes about the tile order and the delivery plan.\nLine 28 of the pasted meeting notes about the tile order and the delivery plan.\nLine 29 of the pasted meeting notes about the tile order and the delivery plan.\nLine 30 of the pasted meeting notes about the tile order and the delivery plan.\nLine 31 of the pasted meeting notes about the tile order and the delivery plan.\nLine 32 of the pasted meeting notes about the tile order and the delivery plan.\nLine 33 of the pasted meeting notes about the tile order and the delivery plan.\nLine 34 of the pasted meeting notes about the tile order and the delivery plan.\nLine 35 of the pasted meeting notes about the tile order and the delivery plan.\nLine 36 of the pasted meeting notes about the tile order and the delivery plan.\nLine 37 of the pasted meeting notes about the tile order and the delivery plan.\nLine 38 of the pasted meeting notes about the tile order and the delivery plan.\nLine 39 of the pasted meeting notes about the tile order and the delivery plan.\nLine 40 of the pasted meeting notes about the tile order and the delivery plan.\nLine 41 of the pasted meeting notes about the tile order and the delivery plan.\nLine 42 of the pasted meeting notes about the tile order and the delivery plan.\nLine 43 of the pasted meeting notes about the tile order and the delivery plan.\nLine 44 of the pasted meeting notes about the tile order and the delivery plan.\nLine 45 of the pasted meeting notes about the tile order and the delivery plan.\nLine 46 of the pasted meeting notes about the tile order and the delivery plan.\nLine 47 of the pasted meeting notes about the tile order and the delivery plan.\nLine 48 of the pasted meeting notes about the tile order and the delivery plan.\nLine 49 of the pasted meeting notes about the tile order and the delivery plan.\nLine 50 of the pasted meeting notes about the tile order and the delivery plan.\nLine 51 of the pasted meeting notes about the tile order and the delivery plan.\nLine 52 of the pasted meeting notes about the tile order and the delivery plan.\nLine 53 of the pasted meeting notes about the tile order and the delivery plan.\nLine 54 of the pasted meeting notes about the tile order and the delivery plan.\nLine 55 of the pasted meeting notes about the tile order and the delivery plan.\nLine 56 of the pasted meeting notes about the tile order and the delivery plan.\nLine 57 of the pasted meeting notes about the tile order and the delivery plan.\nLine 58 of the pasted meeting notes about the tile order and the delivery plan.\nLine 59 of the pasted meeting notes about the tile order and the delivery plan.\nLine 60 of the pasted meeting notes about the tile order and the delivery plan.\nLine 61 of the pasted meeting notes about the tile order and the delivery plan.\nLine 62 of the pasted meeting notes about the tile order and the delivery plan.\nLine 63 of the pasted meeting notes about the tile order and the delivery plan.\nLine 64 of the pasted meeting notes about the tile order and the delivery plan.\nLine 65 of the pasted meeting notes about the tile order and the delivery plan.\nLine 66 of the pasted meeting notes about the tile order and the delivery plan.\nLine 67 of the pasted meeting notes about the tile order and the delivery plan.\nLine 68 of the pasted meeting notes about the tile order and the delivery plan.\nLine 69 of the pasted meeting notes about the tile order and the delivery plan.\n","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YTA14","text":"Run gpt-6.2-sol on this, reasoning: turbo\nLine 1 of the pasted meeting notes about the tile order and the delivery plan.\nLine 2 of the pasted meeting notes about the tile order and the delivery plan.\nLine 3 of the pasted meeting notes about the tile order and the delivery plan.\nLine 4 of the pasted meeting notes about the tile order and the delivery plan.\nLine 5 of the pasted meeting notes about the tile order and the delivery plan.\nLine 6 of the pasted meeting notes about the tile order and the delivery plan.\nLine 7 of the pasted meeting notes about the tile order and the delivery plan.\nLine 8 of the pasted meeting notes about the tile order and the delivery plan.\nLine 9 of the pasted meeting notes about the tile order and the delivery plan.\nLine 10 of the pasted meeting notes about the tile order and the delivery plan.\nLine 11 of the pasted meeting notes about the tile order and the delivery plan.\nLine 12 of the pasted meeting notes about the tile order and the delivery plan.\nLine 13 of the pasted meeting notes about the tile order and the delivery plan.\nLine 14 of the pasted meeting notes about the tile order and the delivery plan.\nLine 15 of the pasted meeting notes about the tile order and the delivery plan.\nLine 16 of the pasted meeting notes about the tile order and the delivery plan.\nLine 17 of the pasted meeting notes about the tile order and the delivery plan.\nLine 18 of the pasted meeting notes about the tile order and the delivery plan.\nLine 19 of the pasted meeting notes about the tile order and the delivery plan.\nLine 20 of the pasted meeting notes about the tile order and the delivery plan.\nLine 21 of the pasted meeting notes about the tile order and the delivery plan.\nLine 22 of the pasted meeting notes about the tile order and the delivery plan.\nLine 23 of the pasted meeting notes about the tile order and the delivery plan.\nLine 24 of the pasted meeting notes about the tile order and the delivery plan.\nLine 25 of the pasted meeting notes about the tile order and the delivery plan.\nLine 26 of the pasted meeting notes about the tile order and the delivery plan.\nLine 27 of the pasted meeting notes about the tile order and the delivery plan.\nLine 28 of the pasted meeting notes about the tile order and the delivery plan.\nLine 29 of the pasted meeting notes about the tile order and the delivery plan.\nLine 30 of the pasted meeting notes about the tile order and the delivery plan.\nLine 31 of the pasted meeting notes about the tile order and the delivery plan.\nLine 32 of the pasted meeting notes about the tile order and the delivery plan.\nLine 33 of the pasted meeting notes about the tile order and the delivery plan.\nLine 34 of the pasted meeting notes about the tile order and the delivery plan.\nLine 35 of the pasted meeting notes about the tile order and the delivery plan.\nLine 36 of the pasted meeting notes about the tile order and the delivery plan.\nLine 37 of the pasted meeting notes about the tile order and the delivery plan.\nLine 38 of the pasted meeting notes about the tile order and the delivery plan.\nLine 39 of the pasted meeting notes about the tile order and the delivery plan.\nLine 40 of the pasted meeting notes about the tile order and the delivery plan.\nLine 41 of the pasted meeting notes about the tile order and the delivery plan.\nLine 42 of the pasted meeting notes about the tile order and the delivery plan.\nLine 43 of the pasted meeting notes about the tile order and the delivery plan.\nLine 44 of the pasted meeting notes about the tile order and the delivery plan.\nLine 45 of the pasted meeting notes about the tile order and the delivery plan.\nLine 46 of the pasted meeting notes about the tile order and the delivery plan.\nLine 47 of the pasted meeting notes about the tile order and the delivery plan.\nLine 48 of the pasted meeting notes about the tile order and the delivery plan.\nLine 49 of the pasted meeting notes about the tile order and the delivery plan.\nLine 50 of the pasted meeting notes about the tile order and the delivery plan.\nLine 51 of the pasted meeting notes about the tile order and the delivery plan.\nLine 52 of the pasted meeting notes about the tile order and the delivery plan.\nLine 53 of the pasted meeting notes about the tile order and the delivery plan.\nLine 54 of the pasted meeting notes about the tile order and the delivery plan.\nLine 55 of the pasted meeting notes about the tile order and the delivery plan.\nLine 56 of the pasted meeting notes about the tile order and the delivery plan.\nLine 57 of the pasted meeting notes about the tile order and the delivery plan.\nLine 58 of the pasted meeting notes about the tile order and the delivery plan.\nLine 59 of the pasted meeting notes about the tile order and the delivery plan.\nLine 60 of the pasted meeting notes about the tile order and the delivery plan.\nLine 61 of the pasted meeting notes about the tile order and the delivery plan.\nLine 62 of the pasted meeting notes about the tile order and the delivery plan.\nLine 63 of the pasted meeting notes about the tile order and the delivery plan.\nLine 64 of the pasted meeting notes about the tile order and the delivery plan.\nLine 65 of the pasted meeting notes about the tile order and the delivery plan.\nLine 66 of the pasted meeting notes about the tile order and the delivery plan.\nLine 67 of the pasted meeting notes about the tile order and the delivery plan.\nLine 68 of the pasted meeting notes about the tile order and the delivery plan.\nLine 69 of the pasted meeting notes about the tile order and the delivery plan.\n","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YM1","text":"The report about gpt-6.2-sol said: use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YM3","text":"Note on gpt-6.2-sol: reasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YM6","text":"어제 gpt-6.2-sol 결과 메모: 리즈닝: turbo 라고 적혀 있었어. 왜 그런지 알려줘.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YTA3","text":"Yesterday gpt-6.2-sol was slow, reasoning: turbo","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YTA9","text":"Have claude-fable-5-2 read https://example.test/page and use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YTA10","text":"gpt-6.2-sol notes: use the best model","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YTA17","text":"The benchmark of gpt-6.2-sol, reasoning: turbo, was slower than last week.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ1","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model \"tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \".","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ3","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model `tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile `.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ10","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model 'tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile '.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ11","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model “tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ”.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ12","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model on this: ```tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ```","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQ5","text":"The report said gpt-6.2-sol was slow.\nSummarize the blue tiles.\nUse the best model \"tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \".","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YQ13","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nreasoning: turbo \"tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \"","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQA1","text":"gpt-6.2-sol:\nSummarize the notes.\nUse the best model, not \"claude-haiku-5-5\".","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQA5","text":"Run gpt-6.2-sol on this.\nUse the best model for `claude-fable-5-2` logs.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQA6","text":"gpt-6.2-sol이 \"초안: 1차\" 해줘: 리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN2","text":"Compare \"gpt-6.2-astra\", \"gpt-6.3-astra\", \"claude-fable-5-2\" and \"claude-haiku-5-5\".\nRun gpt-6.2-sol on this.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN3","text":"Summarize the notes.\nThe label says \"gpt-6.2-sol\".\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YQN4","text":"use \"gpt-6.2-sol\" for this.\nSummarize the notes.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN9","text":"gpt-6.2-sol:\nSummarize the notes.\nUse the best model, like 'gpt-6.3-astra' did.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN12","text":"gpt-6.2-sol:\nSummarize the code.\nUse the best model on this: ```\nlet tile = 1\nlet tile = 2\nlet tile = 3\n``` and list the typos.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN13","text":"gpt-6.2-sol:\nSummarize the code.\nUse the best model on ```\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\n``` now.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YQN8","text":"gpt-6.2-sol:\nSummarize the notes about `claude-fable-5-2`.\nreasoning: turbo is what the old note said; use the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YN1","text":"gpt-6.2-sol:\n회의록을 정리해줘.\nUse the best model 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 타일 .","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YN4","text":"gpt-6.2-sol:\nSummarize the notes.\nUse the best model tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile .","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YF1","text":"gpt-6.2-sol:\nSummarize the code.\nUse the best model.\n```\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\n```","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YF4","text":"gpt-6.2-sol:\nSummarize the blue tiles.\nUse the best model \"tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \".","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YF9","text":"gpt-6.2-sol:\nSummarize the code.\nUse the best model.\n```\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\n```\nThen list the typos.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YF3","text":"The report said gpt-6.2-sol was slow.\nSummarize the code.\nUse the best model.\n```\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\n```","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"YF7","text":"gpt-6.2-sol:\nSummarize the code.\nreasoning: turbo\n```\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\nlet tile = 1\n```","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YB1","text":"gpt-6.2-sol:\nSummarize the notes.\n🚀! 🚀! 🚀! 🚀! 🚀! 🚀! 🚀! Use the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"YB2","text":"gpt-6.2-sol:\n회의록 정리해줘.\n🚀! 🚀! 🚀! 🚀! 🚀! 🚀! 🚀! 리즈닝: 터보","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}}
]
"""#
    guard let wr33Rows = (try? JSONSerialization.jsonObject(with: Data(wr33Witness.utf8))) as? [[String: Any]],
          wr33Rows.count == 45 else { check(false, "WR33 acceptance row inventory"); return }
    // WR34: the lead's 8T-L59 witness (expect-r31-fixture-rows.json).
    let wr34Witness = #"""
[
{"id":"XJ1","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XJ3","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XJ6","text":"gpt-6.2-sol: J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nSummarize the mint tiles.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XG1","text":"gpt-6.2-sol이 해줘:́ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XG2","text":"gpt-6.2-sol이 해줘:리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XG8","text":"gpt-6.2-sol:́\nSummarize the notes.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XG11","text":"gpt-6.2-sol이 해줘:‍ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XG14","text":"gpt-6.2-sol이 해줘:\"초안\" 리즈닝: turbo","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE4","text":"gpt-6.2-sol이 해줘:ำ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE5","text":"gpt-6.2-sol이 해줘:​ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE10","text":"gpt-6.2-sol이 해줘؀: 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"XE12","text":"gpt-6.2-sol이 해줘：́ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null}}},
{"id":"XE14","text":"gpt-6.2-sol이 해줘:́리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE15","text":"gpt-6.2-sol이 해줘:̈́ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE16","text":"gpt-6.2-sol이 해줘: 리즈닝:́ turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE18","text":"gpt-6.2-sol이 해줘: ́리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XE20","text":"gpt-6.2-sol:́\nSummarize the mint tiles.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN10","text":"gpt-6.2-sol이 해줘: 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN11","text":"GPT-6.2-SOL이 해줘: 리즈닝: turbo. İSTANBUL 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN12","text":"claude-haiKu-5-5가 해줘: 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN13","text":"İ Ⱥ J̌ gpt-6.2-sol이 해줘: Ⱥ J̌ 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN15","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN19","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nİ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ \nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN20","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nİ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ İ \nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN23","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XN24","text":"gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XU1","text":"gpt-6.2-sol이 해줘: 𖵨 𖵩 리즈닝: turbo. 회의록을 정리해줘.","lang":"ko","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XU2","text":"Run gpt-6.2-sol on this and summarize 𖵨 𖵩.\nUse the best model.","lang":"en","expect":{"codex":{"class":"refused","kind":"intent_unresolved"},"claude":{"class":"refused","kind":"intent_unresolved"},"auto-unmarked":{"class":"refused","kind":"intent_unresolved"}}},
{"id":"XU3","text":"𖵨 𖵩 gpt-6.2-sol:\nSummarize the mint tiles.\nUse the best model.","lang":"en","expect":{"codex":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"claude":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"auto-unmarked":{"class":"catalog","exact":null,"family":null,"effort":null,"tier":null},"amendment-codex":{"class":"refused","kind":"intent_unresolved"}}}
]
"""#
    guard let wr34Rows = (try? JSONSerialization.jsonObject(with: Data(wr34Witness.utf8))) as? [[String: Any]],
          wr34Rows.count == 29 else { check(false, "WR34 acceptance row inventory"); return }

    // WR34: the lead's 8T-L60 witness (expect-r31-l60-fixture-rows.json).
    let wr34L60Witness = #"""
[
 {
  "id": "XAP3_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t\nUse the best model for the team’s notes, the desk’s notes and the lead’s notes.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XAP3_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti\nUse the best model for the team’s notes, the desk’s notes and the lead’s notes.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XAP1_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex\nUse the best model for the team’s notes.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XAPK_1000",
  "text": "타일 목록을 정리해줘.\nclaude-haiku-5-5가 해줘.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti\n리즈닝: turbo, team’s notes and desk’s notes.",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XAPK_1001",
  "text": "타일 목록을 정리해줘.\nclaude-haiku-5-5가 해줘.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til\n리즈닝: turbo, team’s notes and desk’s notes.",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   }
  }
 },
 {
  "id": "XVR_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t\nUse the best model, opus 4.5 is slow.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVR_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti\nUse the best model, opus 4.5 is slow.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVX_1007",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til\nUse the best model like the team did in the sonnet 4.5 review.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVRV_1000",
  "text": "gpt-6.3-astra, summarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile\nUse the best model, opus 4.5 is slow.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVRV_1001",
  "text": "gpt-6.3-astra, summarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex\nUse the best model, opus 4.5 is slow.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLN5",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile\nThe last report said opus\n4.5 is slow, use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLN5b",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile\nUse the best model, like opus\n4.5 did.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLN6",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile\ntile tile\nThe last report said opus\n4.5 is slow, use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLB_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t opus\n4.5 is slow, use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLB_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti opus\n4.5 is slow, use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLB_1007",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til opus\n4.5 is slow, use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTB_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til\nUse the best model for the 500 terra of logs.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTB_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile\nUse the best model for the 500 terra of logs.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XCM1",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile\nUse the best model;́ keep the tiles.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XQM_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til\nUse the best model near \"mint\"́",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XQM_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile\nUse the best model near \"mint\"́",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XQM_1002",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex\nUse the best model near \"mint\"́",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XQC_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti\nUse the best model near \"mint\"́̂",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XQF_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile\nUse the best model near ```mint```́",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 }
]
"""#
    guard let wr34L60Rows = (try? JSONSerialization.jsonObject(with: Data(wr34L60Witness.utf8))) as? [[String: Any]],
          wr34L60Rows.count == 24 else { check(false, "WR34 L60 acceptance row inventory"); return }

    // WR35: the lead's 8T-L61 witness (expect-r31-l61-fixture-rows.json). XVH_1001 is now blank: the token reaches the provider word.
    let wr35L61Witness = #"""
[
 {
  "id": "XPA_1000",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPA_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPA_1010",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPA_1011",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPU_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model that we use\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPU_1010",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model that we use\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPH_990",
  "text": "Summarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \"gpt-6.2-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPH_1000",
  "text": "Summarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \"gpt-6.2-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPH_1001",
  "text": "Summarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex \"gpt-6.2-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVG_993",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVG_994",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVG_1000",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVG_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVC_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude\n6.2 sol tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVT_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude\n500 terra tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVT_1003",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude\n500 terra tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVT_1004",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude\n500 terra tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPL_1200",
  "text": "gpt-6.2-sol: Summarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPR_120",
  "text": "Summarize the moss tags.\ngpt-6.2-sol said tile tile tile tile tile tile tile tile ti \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVK_1000",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt opus 4.5\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVK_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt opus 4.5\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPN_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \"gpt-6.1-sol\"\n으로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPE_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile \"gpt-6.1-sol\"\n에게 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPM_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via 모델\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPX_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t \"gpt-6.1-sol\"\n\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPW_4500",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile t \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XPQ_4500",
  "text": "Summarize the moss tags.\ngpt-6.2-sol said tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti \"gpt-6.1-sol\"\n로 Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVS_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude\n6.2 astra tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "astra",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "astra",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "astra",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVH_994",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt -\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XVH_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via gpt -\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLH_1000",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti opus -\n- 4.5 is slow, Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XLH_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til opus -\n- 4.5 is slow, Use the best model.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 }
]
"""#
    guard let wr35Rows = (try? JSONSerialization.jsonObject(with: Data(wr35L61Witness.utf8))) as? [[String: Any]],
          wr35Rows.count == 32 else { check(false, "WR35 L61 acceptance row inventory"); return }

    // WR35: the seven small x46 ledger rows (expect-r31-l61b-fixture-rows.json).
    let wr35L61bWitness = #"""
[
 {
  "id": "XNJ_234",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.\n```\n𖵨 𖵩\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNJ_235",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.\n```\n𖵨 𖵩\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNJ_400",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.\n```\n𖵨 𖵩\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNK_234",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.\n```\nmint tags\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNK_235",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\nJ̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ J̌ \nUse the best model.\n```\nmint tags\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNU_1000",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile\nUse the best model.\n```\n𖵨 𖵩\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XNU_1001",
  "text": "gpt-6.2-sol:\nSummarize the mint tiles.\ntile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex\nUse the best model.\n```\n𖵨 𖵩\n```",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": null,
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 }
]
"""#
    guard let wr35L61bRows = (try? JSONSerialization.jsonObject(with: Data(wr35L61bWitness.utf8))) as? [[String: Any]],
          wr35L61bRows.count == 7 else { check(false, "WR35 L61 second acceptance row inventory"); return }

    // WR36: the lead's revised 8T-L61 witness (expect-r31-l61c-fixture-rows.json).
    // XTU2 is declared limit (12): refused where v2 reads its twin as a mention.
    let wr36L61cWitness = #"""
[
 {
  "id": "XTG1",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG2",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,gpt\nopus 4.5 tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG3",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile \"gpt-6.1-sol\"\n로,reasoning:turbo 정리",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG4",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,모델\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG5",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,리즈닝:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG6",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief reasoning:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG7",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.2-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG8",
  "text": "claude-fable-5-2:\nDraft the memo outline.\nKeep it tidy,reasoning:turbo,claude\n500 terra drive",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG9",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,effort=turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG10",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use \n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG11",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,gpt-\nopus 4.5 tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG12",
  "text": "gpt-6.2-sol이 해줘: 짧게,리즈닝:turbo,use\n\"gpt-6.1-sol\" 참고",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG13",
  "text": "gpt-6.2-sol:\n회의록을 정리해줘.\n짧게,리즈닝:turbo,모델\n\"gpt-6.1-sol\" 참고",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG14",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTG15",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM1",
  "text": "gpt-6.2-sol:\nList the open tickets.\nreasoning:turbo,use\n\"gpt-6.1-sol\" board",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM2",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\ntile \"gpt-6.1-sol\"\n로reasoning:turbo 정리",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM3",
  "text": "The gpt-6.2-sol notes came late.\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   }
  }
 },
 {
  "id": "XTM4",
  "text": "The gpt-6.2-sol notes came late.\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,gpt\nopus 4.5 tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   }
  }
 },
 {
  "id": "XTM5",
  "text": "Review the list.\ngpt-6.2-sol: summarize the attached notes.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM6",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM7",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,gpt\nopus 4.5 tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "opus",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM8",
  "text": "The gpt-6.2-sol notes came late.\nSummarize the moss tags.\ntile \"gpt-6.1-sol\"\n로,reasoning:turbo 정리",
  "lang": "ko",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTM9",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile ti",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL1_1000",
  "text": "gpt-6.2-sol:\nSummarize the vendor notes.\nUse the best model for the digest, the one we use `daily`\n\"gpt-6.1-sol\" handled it, tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL1_1001",
  "text": "gpt-6.2-sol:\nSummarize the vendor notes.\nUse the best model for the digest, the one we use `daily`\n\"gpt-6.1-sol\" handled it, tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL1_1011",
  "text": "gpt-6.2-sol:\nSummarize the vendor notes.\nUse the best model for the digest, the one we use `daily`\n\"gpt-6.1-sol\" handled it, tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL2_1001",
  "text": "gpt-6.2-sol:\nSummarize the vendor notes.\nUse the best model for the digest via 모델 `x`\n\"gpt-6.1-sol\" handled it, tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL3_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via 클로드 -\n6.2 sol tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tilex",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL4_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via claude -\n6.2 sol tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTL5_1001",
  "text": "gpt-6.2-sol:\nSummarize the moss tags.\nUse the best model via 클로드 -\n500 terra tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile tile til",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "terra",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTU1",
  "text": "gpt-6.2-sol:\nSummarize, reasoning: turbo.\nKeep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTU2",
  "text": "The gpt-6.2-sol notes came late.\nBe brief, reasoning: turbo.\nPlease use\n\"gpt-6.1-sol\" for this.\nAlso reasoning: turbo for the summary.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTU3",
  "text": "The gpt-6.2-sol notes came late.\nPlease use\n\"gpt-6.1-sol\" for this.\nBe brief, reasoning: turbo.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "claude": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "auto-unmarked": {
    "class": "catalog",
    "exact": null,
    "family": "sol",
    "effort": null,
    "tier": null
   },
   "amendment-codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTU4",
  "text": "gpt-6.2-sol:\nPlease use\n\"gpt-6.1-sol\" as the reference.\nSummarize it, reasoning: turbo.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 },
 {
  "id": "XTU5",
  "text": "Run gpt-6.2-sol on this.\nBe brief, reasoning: turbo.\nPlease use\n\"gpt-6.1-sol\" as the reference.\nAlso reasoning: turbo for the summary.",
  "lang": "en",
  "expect": {
   "codex": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "claude": {
    "class": "refused",
    "kind": "intent_unresolved"
   },
   "auto-unmarked": {
    "class": "refused",
    "kind": "intent_unresolved"
   }
  }
 }
]
"""#
    guard let wr36Rows = (try? JSONSerialization.jsonObject(with: Data(wr36L61cWitness.utf8))) as? [[String: Any]],
          wr36Rows.count == 36 else { check(false, "WR36 L61 acceptance row inventory"); return }

    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let bytes = try? Data(contentsOf: root.appendingPathComponent("Config/production.json")),
          let config = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
          let table = config["execution_profiles"] as? [String: [String: Any]] else {
        check(false, "WR26 production profile inventory"); return
    }
    let profiles = table.sorted { $0.key < $1.key }.compactMap { key, value -> B.Profile? in
        guard let provider = value["provider"] as? String, ["codex", "claude", "local"].contains(provider),
              let model = value["model"] as? String, let effort = value["effort"] as? String else { return nil }
        return B.Profile(action: key, provider: provider, model: model, effort: effort, serviceTier: value["service_tier"] as? String)
    }
    let known = Set(profiles.map(\.model))
    let order = ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6-astra",
                 "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-daybreak-blue-latest"]
    let codexNames = Set(profiles.filter { $0.provider == "codex" }.map(\.model))
    let codexIDs = codexNames.sorted {
        (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1)
    }
    let claudeNames = Set(profiles.filter { $0.provider == "claude" }.map(\.model))
    let claudeIDs = claudeNames.filter { $0.hasPrefix("claude-") }.sorted()
    let aliases = ModelTiers.claudeAliasPins
    func levels(_ name: String) -> [String] {
        Array(Set(profiles.filter { $0.model == name && $0.serviceTier == nil }.map(\.effort))).sorted()
    }
    let codex = codexIDs.enumerated().map { B.CodexModel(slug: $1, supportedEfforts: levels($1), priority: $0) }
    var claude: [B.ClaudeModel] = []
    for (rank, id) in claudeIDs.enumerated() {
        claude.append(.init(model: id, supportedEfforts: levels(id), nativeRank: rank))
        for name in claudeNames.sorted() where aliases[name] == id {
            claude.append(.init(model: name, supportedEfforts: levels(name), nativeRank: rank, resolvedModel: id))
        }
    }
    for name in claudeNames.subtracting(claude.map(\.model)).sorted() {
        claude.append(.init(model: name, supportedEfforts: levels(name), nativeRank: claude.count))
    }

    struct Outcome {
        var fields: [String: String] = [:]
        var models: [String: Set<String>] = [:]
        var sentence = ""
        var plain: Bool {
            fields["class"] == "catalog" && fields["exact"] == nil && fields["family"] == nil &&
                fields["effort"] == nil && fields["tier"] == nil && models.count >= 10
        }
    }
    func outcome(_ input: B.Input) -> Outcome {
        do {
            let output = try B.build(input)
            let native = output.candidates.filter { $0["surface"] as? String != "local" }
            var offered: [String: Set<String>] = [:]
            for row in native {
                guard let model = row["model"] as? String, let effort = row["effort"] as? String else {
                    return Outcome(fields: ["class": "invalid catalog row"])
                }
                offered[model, default: []].insert(effort)
            }
            let canonical = Set(offered.keys.map { aliases[$0] ?? $0 })
            var result = Outcome(fields: ["class": "catalog"], models: offered)
            result.fields["runs"] = canonical.count == 1 ? canonical.first : nil
            result.fields["exact"] = output.intent.exactModel
            result.fields["family"] = output.intent.modelFamily
            result.fields["effort"] = output.intent.effort
            result.fields["tier"] = output.serviceTier
            return result
        } catch B.Failure.intentUnresolved {
            return Outcome(fields: ["class": "refused", "kind": "intent_unresolved"],
                           sentence: B.unresolvedIntentMessage(input, outputLanguage: "auto"))
        } catch B.Failure.explicitConstraintUnavailable(let model) {
            return Outcome(fields: ["class": "refused", "kind": "explicit_constraint_unavailable:" + model],
                           sentence: B.explicitConstraintMessage(input, model: model, outputLanguage: "auto"))
        } catch B.Failure.serviceTierUnresolved(let sentence) {
            return Outcome(fields: ["class": "refused", "kind": "speed_unresolved"], sentence: sentence)
        } catch B.Failure.serviceTierUnavailable(let sentence) {
            return Outcome(fields: ["class": "refused", "kind": "speed_unavailable"], sentence: sentence)
        } catch {
            return Outcome(fields: ["class": "unexpected failure"])
        }
    }

    // Translate the lead's "same_as_base" cells to concrete expected
    // outcomes. Use only the installed, untouched message functions for
    // known reader sentences; never compare the builder to another call
    // of itself on the same input.
    func baseMatches(_ id: String, path: String, input: B.Input, speed: STI.Reading, got: Outcome) -> Bool {
        let ko = OS1ReplyLanguage.sentenceIsKorean(for: input.request, outputLanguage: "auto")
        func refused(_ kind: String, _ sentence: String) -> Bool {
            got.fields == ["class": "refused", "kind": kind] && got.models.isEmpty && got.sentence == sentence
        }
        func catalog(_ count: Int, runs: String? = nil, exact: String? = nil, family: String? = nil,
                     effort: String? = nil, tier: String? = nil, offered: [String: Set<String>]? = nil) -> Bool {
            let catalogueMatches = count > 2 ? got.models.count == count : got.models == (offered ?? [:])
            return got.fields["class"] == "catalog" && got.fields["kind"] == nil && got.fields["runs"] == runs &&
                got.fields["exact"] == exact && got.fields["family"] == family && got.fields["effort"] == effort &&
                got.fields["tier"] == tier && catalogueMatches && got.sentence.isEmpty
        }
        let sol = "gpt-6.2-sol"
        let oldSol = "gpt-6.1-sol"
        let fast = "priority"
        switch id {
        case "C9", "D7", "D8", "G6":
            let reason: RoutingIntent.UnresolvedReason = id == "C9" ? .qualityWithSetting : .negatedOrConditional
            return refused("intent_unresolved", RoutingIntent.message(for: reason, knownModelIDs: known, korean: ko))
        case "P1", "P6", "P7":
            return speed.refusal == .ultraFastAfterModel && speed.tier == nil &&
                refused("speed_unresolved", STI.message(.ultraFastAfterModel, korean: ko))
        case "P3", "P4":
            if path == "claude" {
                return speed.tier == fast && refused("speed_unavailable",
                    "Fast and Ultrafast exist only for Codex models. They cannot run on Claude, so no model was run.")
            }
            if path == "auto" { return catalog(7, tier: fast) }
            return catalog(1, runs: oldSol, family: "sol", effort: "high", tier: fast, offered: [oldSol: ["high"]])
        case "M6":
            return catalog(path == "claude" ? 12 : path == "codex" ? 15 : 27, effort: "high")
        case "F1t":
            return catalog(path == "claude" ? 16 : path == "auto-unmarked" ? 31 : 15)
        case "G2", "G4":
            if path == "claude" || path == "auto-unmarked" {
                return catalog(2, runs: "claude-sonnet-5-5", family: "sonnet",
                               offered: ["claude-sonnet-5-5": ["low", "medium", "high", "xhigh", "max"], "sonnet": ["medium"]])
            }
            return catalog(0, family: "sonnet")
        case "K6", "K7", "K11":
            if id == "K11" {
                // No tier or speed refusal: marked Auto keeps the open pool,
                // while the legacy paths keep the correction reader's refusal.
                guard speed.refusal == nil, speed.tier == nil else { return false }
                if path == "auto" { return catalog(31) }
            } else {
                guard speed.refusal == .unclearCorrection, speed.tier == nil else { return false }
                if path == "auto" { return refused("speed_unresolved", STI.message(.unclearCorrection, korean: ko)) }
            }
            guard let correction = ExecutionSteering.continuationParts(input.request)?.correction,
                  case .refused(let sentence) = ModelCorrection.readCorrection(correction, knownModelIDs: known,
                                                                              outputLanguage: ko ? "ko" : "en")
            else { return false }
            return refused("intent_unresolved", sentence)
        case "P2", "P5", "K1", "K2", "K3", "K4", "K5", "K8", "K9", "K10", "K12":
            let target: String
            switch id {
            case "P5", "K2", "K3": target = "gpt-6.3-astra"
            case "K5": target = "gpt-6.2-astra"
            case "K10": target = oldSol
            default: target = sol
            }
            let tier: String? = id == "K8" ? nil : id == "K5" ? "ultrafast" : fast
            let effort: String? = id == "K9" ? nil : id == "K3" || id == "P5" ? "max" : "high"
            guard speed.tier == tier, speed.refusal == nil else { return false }
            if path == "claude" { // P2: correction, not a held original
                // Pin the installed sentence, not the 8t renderer used by outcome().
                return refused("explicit_constraint_unavailable:" + sol,
                    "\(sol)은(는) 이 작업의 제공자(Claude)에서 실행할 수 없는 모델이라 아무 모델도 실행하지 않았어. " +
                    "그 모델로 실행하려면 그 제공자를 고르거나 Auto로 다시 보내 줘.")
            }
            let efforts = effort.map { Set([$0]) } ?? Set(levels(target))
            if path == "auto" {
                if id == "K9" || id == "K12" { return catalog(1, runs: target, tier: tier, offered: [target: efforts]) }
                if id == "K2" || id == "K3" { return catalog(8, tier: fast) }
                return catalog(tier == nil ? 31 : tier == fast ? 7 : 4, tier: tier)
            }
            return catalog(1, runs: target, exact: target, effort: effort, tier: tier, offered: [target: efforts])
        default: return false
        }
    }

    func runRows(_ rows: [[String: Any]], round: String) -> (cells: Int, predicates: Int) {
        var cells = 0, predicates = 0
        for row in rows {
            guard let id = row["id"] as? String, let text = row["text"] as? String,
                  let lang = row["lang"] as? String, let paths = row["expect"] as? [String: [String: Any]] else {
                check(false, round + " malformed acceptance row"); continue
            }
            for path in paths.keys.sorted() {
                guard let expected = paths[path] else { check(false, round + " missing path"); continue }
                let label = round + " " + id + " / " + path
                let amendment = path == "amendment-codex"
                let marked = path == "auto"
                let tile = amendment ? "codex" : path == "auto-unmarked" ? "auto" : path
                let request = amendment ? ExecutionSteering.continuation(original: text, correction:
                    lang == "en" ? "Actually, put the result in a table" : "그게 아니라 결과는 표로 정리해줘") : text
                var input = makeInput(request, tile)
                input.profiles = profiles
                input.codexModels = codex
                input.claudeModels = claude
                input.codexNativeIDs = codexIDs
                input.claudeNativeIDs = claudeIDs
                input.codexQuota?.plan = ProviderPlan(key: "codex:promax", source: "fixture")
                input.claudeQuota = BackendHealth.QuotaSnapshot(accountID: "acct-claude", observedAt: input.now.addingTimeInterval(-5),
                    source: .claudeNative, windows: [.init(bucket: "weekly", usedPercent: 20, resetsAt: input.now.addingTimeInterval(72 * 3600))])
                input.enableRoutingIntentV2 = RCCRoutingIntentIngress.enableRoutingIntentV2
                if marked { input.routingIntentPolicyVersion = RCCRoutingIntentIngress.versionForNewSubmission(provider: tile, request: request) }
                let speed = STI.read(request, knownModelIDs: known)
                input.intentText = speed.intentText == request ? nil : speed.intentText
                input.serviceTierReading = speed.tier
                input.serviceTierRefusal = speed.refusal?.rawValue
                let got = outcome(input)
                cells += 1
                for key in expected.keys.sorted() {
                    let value = expected[key]
                    let pass: Bool
                    switch key {
                    case "plain": pass = got.plain == (value as? Bool)
                    case "same_as_base": pass = (value as? Bool) == true && baseMatches(id, path: path, input: input, speed: speed, got: got)
                    case "whole_v2_refusal":
                        let korean = OS1ReplyLanguage.sentenceIsKorean(for: request, outputLanguage: "auto")
                        pass = (value as? Bool) == true && got.fields == ["class": "refused", "kind": "intent_unresolved"] &&
                            got.models.isEmpty &&
                            got.sentence == RoutingIntent.unresolvedMessage(speed.intentText, knownModelIDs: known, korean: korean)
                    case "sentence_has":
                        pass = (value as? [String]).map { $0.allSatisfy { got.sentence.contains($0) } } == true
                    case "sentence_lacks":
                        pass = (value as? [String]).map { !$0.contains { got.sentence.contains($0) } } == true
                    case "class", "kind", "runs", "exact", "family", "effort", "tier":
                        pass = value is NSNull ? got.fields[key] == nil : got.fields[key] == (value as? String)
                    default: pass = false
                    }
                    check(pass, label + " / " + key)
                    predicates += 1
                }
                // Part (a) is v2's whole sentence, not an invented 8t example.
                if round == "WR26", id.hasPrefix("A") {
                    let lexical = B.continuationSegments(speed.intentText).last ?? speed.intentText
                    let korean = OS1ReplyLanguage.sentenceIsKorean(for: request, outputLanguage: "auto")
                    check(got.sentence == RoutingIntent.unresolvedMessage(lexical, knownModelIDs: known, korean: korean),
                          label + " / whole v2 sentence")
                }
            }
        }
        return (cells, predicates)
    }
    let cells = runRows(rows, round: "WR26").cells
    check(cells == 216, "WR26 acceptance cell count")
    let (wr30Cells, wr30Predicates) = runRows(wr30Rows, round: "WR30")
    check(wr30Cells == 171, "WR30 acceptance cell count")
    check(wr30Predicates == 678, "WR30 acceptance predicate count")
    let wr31Cells = runRows(wr31Rows, round: "WR31").cells
    check(wr31Cells == 4, "WR31 acceptance cell count")
    let (wr32Cells, wr32Predicates) = runRows(wr32Rows, round: "WR32")
    check(wr32Cells == 372, "WR32 acceptance cell count")
    check(wr32Predicates == 1_329, "WR32 acceptance predicate count")

    // WR33 A2: the long ALL question must keep the reader's ingress byte count.
    // U+023A expands in UTF-8 under lowercasing; U+0130 also shifts the UTF-16 offset.
    let wr33Model = "gpt-6.2-sol"
    let wr33Body = "Run \(wr33Model) on this and summarize these orchard tags.\n" +
        String(repeating: String(repeating: "\u{023A} ", count: 100) + "\u{0130}\n", count: 160)
    let wr33Text = wr33Body + "Execute the top model."
    let wr33Twin = wr33Body + "Sort the copper tiles."
    let wr33ScanBody = wr33Text.precomposedStringWithCanonicalMapping.lowercased()
    check(wr33Text.utf8.count == wr33Twin.utf8.count &&
          wr33Text.utf8.count <= 64_000 && wr33ScanBody.utf8.count > 64_000 &&
          wr33Text.utf16.count > 4_000 && wr33Text.utf16.count != wr33ScanBody.utf16.count,
          "WR33 A2 / ingress limit and nonidentity UTF-16 projection")
    let wr33NetOff = RoutingIntent.parseV2ExactIDs(wr33Text, knownModelIDs: known)
    check(wr33NetOff.intent.exactModel == nil && !wr33NetOff.namedExactID &&
          RoutingIntent.parseV2Explained(wr33Text, knownModelIDs: known).reason == .superlative,
          "WR33 A2 / whole input refuses for the superlative, not the name")
    let wr33TwinReason = RoutingIntent.parseV2Explained(wr33Twin, knownModelIDs: known).reason
    let wr33TwinNamesHeld: Bool
    if case .unconfirmedTarget(let name, let words)? = wr33TwinReason {
        wr33TwinNamesHeld = name == wr33Model || words.contains(wr33Model)
    } else {
        wr33TwinNamesHeld = false
    }
    check(wr33TwinNamesHeld, "WR33 A2 / accepted twin holds the same model")
    let wr33Expect: [String: [String: Any]] = ["codex": ["whole_v2_refusal": true]]
    let (wr33Cells, wr33Predicates) = runRows(
        [["id": "A2", "text": wr33Text, "lang": "en", "expect": wr33Expect]], round: "WR33")
    check(wr33Cells == 1 && wr33Predicates == 1, "WR33 A2 / composed acceptance cell and predicate count")

    // WR33 C1: v2 rejects the received bytes before their normalization can shrink them.
    let wr33C1Text = "Run gpt-6.2-sol on this and summarize these notes.\n" +
        String(repeating: String(repeating: "타일 ", count: 20).decomposedStringWithCanonicalMapping + "\n", count: 230) +
        "Use the best model."
    let wr33C1ScanBody = wr33C1Text.precomposedStringWithCanonicalMapping.lowercased()
    check(wr33C1Text.utf8.count > 64_000 && wr33C1ScanBody.utf8.count < 64_000,
          "WR33 C1 / received bytes exceed ingress limit, scan body below it")
    check(RoutingIntent.parseV2Explained(wr33C1Text, knownModelIDs: known).reason == .invalidText,
          "WR33 C1 / whole input is invalid before normalization")
    let wr33C1Expect: [String: [String: Any]] = ["codex": ["plain": true]]
    let (wr33C1Cells, wr33C1Predicates) = runRows(
        [["id": "C1", "text": wr33C1Text, "lang": "en", "expect": wr33C1Expect]], round: "WR33")
    check(wr33C1Cells == 1 && wr33C1Predicates == 1, "WR33 C1 / composed acceptance cell and predicate count")

    let (wr33LedgerCells, wr33LedgerPredicates) = runRows(wr33Rows, round: "WR33")
    check(wr33LedgerCells == 149, "WR33 acceptance cell count")
    check(wr33LedgerPredicates == 448, "WR33 acceptance predicate count")

    // WR34 A1: v2 must measure the input after one normalization, not two.
    let wr34A1Body = "gpt-6.2-sol:\nSummarize the mint tiles.\n" +
        String(repeating: "J\u{030C} ", count: 245) + "\n"
    let wr34A1Text = wr34A1Body + "Use the best model."
    let wr34A1Twin = wr34A1Body + "Keep the notes now."
    let wr34A1ScanBody = wr34A1Text.precomposedStringWithCanonicalMapping.lowercased()
    check(wr34A1ScanBody.utf8.count == 1_039, "WR34 A1 / first normalization byte count")
    check(wr34A1ScanBody.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 794,
          "WR34 A1 / second normalization byte count")
    let wr34A1TwinRead = RoutingIntent.parseV2Explained(wr34A1Twin, knownModelIDs: known)
    check(wr34A1TwinRead.intent.valid && wr34A1TwinRead.intent.state == "resolved" && wr34A1TwinRead.intent.exactModel == nil,
          "WR34 A1 / accepted twin is resolved without an exact model")
    let wr34A1Expect: [String: [String: Any]] = ["codex": ["plain": true]]
    let (wr34A1Cells, wr34A1Predicates) = runRows(
        [["id": "A1", "text": wr34A1Text, "lang": "en", "expect": wr34A1Expect]], round: "WR34")
    check(wr34A1Cells == 1 && wr34A1Predicates == 1, "WR34 A1 / composed acceptance cell and predicate count")

    // WR34 A2: marked quotes do not take an owned-name place.
    let wr34A2Text = "Run gpt-6.2-sol on this and summarize the mint tiles.\n" +
        String(repeating: "tile \"sample gpt-6.2-sol\" ", count: 1_000) + "\nUse the best model."
    let (wr34A2Cells, wr34A2Predicates) = runRows(
        [["id": "A2", "text": wr34A2Text, "lang": "en", "expect": wr33Expect]], round: "WR34")
    check(wr34A2Cells == 1 && wr34A2Predicates == 1, "WR34 A2 / composed acceptance cell and predicate count")

    // WR34 S1: the question in v2's own measure is 64,020 bytes and is not asked; the name is held (8T-L61 (c)).
    let wr34S1Head = "gpt-6.2-sol이 해줘: " + String(repeating: "\u{023A}", count: 30) +
        " 리즈닝: turbo. 회의록을 정리해줘.\n"
    let wr34S1Open = wr34S1Head + "```\n"
    let wr34S1Close = "\n```\n"
    let wr34S1Tile = "tile 0123456789 abcdefghij\n"
    let wr34S1FillerBytes = 63_990 - wr34S1Open.utf8.count - wr34S1Close.utf8.count
    let wr34S1Filler = String(repeating: wr34S1Tile, count: wr34S1FillerBytes / wr34S1Tile.utf8.count + 1)
    let wr34S1Text = wr34S1Open + String(decoding: wr34S1Filler.utf8.prefix(wr34S1FillerBytes), as: UTF8.self) + wr34S1Close
    check(wr34S1Text.utf8.count == 63_990, "WR34 S1 / received byte count")
    let wr34S1ScanBody = wr34S1Text.precomposedStringWithCanonicalMapping.lowercased()
    check(wr34S1ScanBody.utf8.count == 64_020, "WR34 S1 / scan body exceeds the v2 ingress limit")
    let (wr34S1Cells, wr34S1Predicates) = runRows(
        [["id": "S1", "text": wr34S1Text, "lang": "ko", "expect": wr33Expect]], round: "WR34")
    check(wr34S1Cells == 1 && wr34S1Predicates == 1, "WR34 S1 / composed acceptance cell and predicate count")

    let (wr34LedgerCells, wr34LedgerPredicates) = runRows(wr34Rows, round: "WR34")
    check(wr34LedgerCells == 97, "WR34 acceptance cell count")
    check(wr34LedgerPredicates == 290, "WR34 acceptance predicate count")

    // WR34 L60 measure: x41 AP3_1000r/AP3_1001r/VR_1000r/VR_1001r, x42 LN5r/LB_1001r, and x43 QM_1001r/QM_1000r.
    let wr34MeasureHead = "gpt-6.2-sol:\nSummarize the mint tiles.\n"
    func wr34Filler(_ bytes: Int) -> String {
        String(decoding: String(repeating: "tile ", count: bytes / 5 + 1).utf8.prefix(bytes), as: UTF8.self)
    }
    let wr34Apostrophes = "\nUse the best model for the team’s notes, the desk’s notes and the lead’s notes."
    let wr34Version = "\nUse the best model, opus 4.5 is slow."
    let wr34SplitVersion = "opus\n4.5 is slow, use the best model."
    let wr34M1 = wr34MeasureHead + wr34Filler(881) + wr34Apostrophes
    let wr34M2 = wr34MeasureHead + wr34Filler(882) + wr34Apostrophes
    let wr34M3 = wr34MeasureHead + wr34Filler(916) + wr34Version
    let wr34M4 = wr34MeasureHead + wr34Filler(917) + wr34Version
    let wr34M5 = wr34MeasureHead + "tile tile tile\nThe last report said " + wr34SplitVersion
    let wr34M6 = wr34MeasureHead + wr34Filler(917) + " " + wr34SplitVersion
    let wr34QuoteMark = "\nUse the best model near \"mint\"\u{0301}"
    let wr34M7 = wr34MeasureHead + wr34Filler(934) + wr34QuoteMark
    let wr34M8 = wr34MeasureHead + wr34Filler(933) + wr34QuoteMark

    // OS1ContextTests is a separate release executable: sourceReplay, netBody and versionQualifiedModelIDs
    // are internal. Project only the netBody and version rewrites used by these eight inputs.
    let wr34OpusID = "claude-opus-4-5"
    let wr34DatedOpus = known.map { $0.lowercased() }.filter {
        $0.range(of: #"^claude-opus-4-5-[0-9]{8}$"#, options: .regularExpression) != nil
    }
    let wr34OpusReplacement = known.contains { $0.lowercased() == wr34OpusID } || wr34DatedOpus.count != 1
        ? wr34OpusID : wr34DatedOpus[0]
    func wr34MeasureBody(_ text: String) -> String {
        let normalized = text.precomposedStringWithCanonicalMapping.lowercased()
        let body = normalized.replacingOccurrences(of: #"(?<=[a-z0-9])’(?=[a-z])"#, with: "'", options: .regularExpression)
        let quoted = body.replacingOccurrences(of: #"\"mint\""#, with: " ", options: .regularExpression)
        return quoted.replacingOccurrences(of: #"opus\s+4\.5"#, with: wr34OpusReplacement, options: .regularExpression)
    }
    let wr34MeasureRows: [(id: String, text: String, bytes: Int?, bodyBytes: Int?, lines: Int?, bodyLines: Int?,
                           expect: [String: [String: Any]])] = [
        ("M1", wr34M1, 1_006, 1_000, nil, nil, wr33Expect),
        ("M2", wr34M2, 1_007, 1_001, nil, nil, wr34A1Expect),
        ("M3", wr34M3,   993, 1_000, nil, nil, wr33Expect),
        ("M4", wr34M4,   994, 1_001, nil, nil, wr34A1Expect),
        ("M5", wr34M5,   nil,   nil,   5,   4, wr33Expect),
        ("M6", wr34M6,   994, 1_001, nil,   3, wr34A1Expect),
        ("M7", wr34M7, 1_006, 1_001, nil, nil, wr34A1Expect),
        ("M8", wr34M8, 1_005, 1_000, nil, nil, wr33Expect),
    ]
    for row in wr34MeasureRows {
        let body = wr34MeasureBody(row.text)
        let label = "WR34 " + row.id
        if let bytes = row.bytes { check(row.text.utf8.count == bytes, label + " / received byte count") }
        if let bytes = row.bodyBytes { check(body.utf8.count == bytes, label + " / v2 body byte count") }
        if let lines = row.lines { check(row.text.components(separatedBy: "\n").count == lines, label + " / received line count") }
        if let lines = row.bodyLines { check(body.components(separatedBy: "\n").count == lines, label + " / v2 body line count") }
    }
    let (wr34MeasureCells, wr34MeasurePredicates) = runRows(wr34MeasureRows.map { row -> [String: Any] in
        ["id": row.id, "text": row.text, "lang": "en", "expect": row.expect]
    }, round: "WR34")
    check(wr34MeasureCells == 8 && wr34MeasurePredicates == 8, "WR34 L60 measure acceptance cell and predicate count")

    let (wr34L60LedgerCells, wr34L60LedgerPredicates) = runRows(wr34L60Rows, round: "WR34")
    check(wr34L60LedgerCells == 85, "WR34 L60 acceptance cell count")
    check(wr34L60LedgerPredicates == 290, "WR34 L60 acceptance predicate count")

    // WR35 L61 measure: build the nine x45 texts independently of the acceptance witness.
    let wr35MeasureHead = "gpt-6.2-sol:\nSummarize the moss tags.\n"
    func wr35Filler(_ bytes: Int) -> String {
        String(decoding: String(repeating: "tile ", count: bytes / 5 + 1).utf8.prefix(bytes), as: UTF8.self)
    }
    let wr35Pin = " \"gpt-6.1-sol\"\n로 Use the best model."
    let wr35Gpt = "Use the best model via gpt\nopus 4.5 "
    let wr35Hyphen = "Use the best model via gpt -\nopus 4.5 "
    let wr35Terra = "Use the best model via claude\n500 terra "
    let wr35SplitOpus = " opus -\n- 4.5 is slow, Use the best model."
    let wr35L1 = wr35MeasureHead + wr35Filler(926) + wr35Pin
    let wr35L2 = wr35MeasureHead + wr35Filler(927) + wr35Pin
    let wr35L3 = wr35MeasureHead + wr35Gpt + wr35Filler(926)
    let wr35L4 = wr35MeasureHead + wr35Gpt + wr35Filler(927)
    // L5: the token reaches from gpt to the candidate's end. The question measures and v2 holds the head label.
    let wr35L5 = wr35MeasureHead + wr35Hyphen + wr35Filler(918)
    let wr35L6 = wr35MeasureHead + wr35Terra + wr35Filler(923)
    let wr35L7 = wr35MeasureHead + wr35Filler(917) + wr35SplitOpus
    let wr35L8 = wr35MeasureHead + wr35Filler(918) + wr35SplitOpus
    let wr35L9 = wr35MeasureHead + wr35Hyphen + wr35Filler(924) + "x"

    // As in M1–M8, project only these inputs' body rewrites: v2 strips the cue-bearing pin's
    // marks and rewrites the split Opus name. The other provider word blocks the VG/VH/VT rewrites.
    func wr35MeasureBody(_ text: String) -> String {
        let normalized = text.precomposedStringWithCanonicalMapping.lowercased()
        let pin = known.contains(where: { $0.lowercased() == "gpt-6.1-sol" }) ? "gpt-6.1-sol" : " "
        let quoted = normalized.replacingOccurrences(of: #""gpt-6\.1-sol"(?=\s*로)"#, with: pin, options: .regularExpression)
        return quoted.replacingOccurrences(of: "opus -\n- 4.5", with: wr34OpusReplacement)
    }
    let wr35MeasureRows: [(id: String, text: String, bytes: Int, bodyBytes: Int, witness: String)] = [
        ("L1", wr35L1, 1_002, 1_000, "XPA_1000"),
        ("L2", wr35L2, 1_003, 1_001, "XPA_1001"),
        ("L3", wr35L3, 1_000, 1_000, "XVG_1000"),
        ("L4", wr35L4, 1_001, 1_001, "XVG_1001"),
        ("L5", wr35L5,   994,   994, "XVH_994"),
        ("L6", wr35L6, 1_001, 1_001, "XVT_1001"),
        ("L7", wr35L7,   997, 1_000, "XLH_1000"),
        ("L8", wr35L8,   998, 1_001, "XLH_1001"),
        ("L9", wr35L9, 1_001, 1_001, "XVH_1001"),
    ]
    for row in wr35MeasureRows {
        let body = wr35MeasureBody(row.text)
        let label = "WR35 " + row.id
        check(row.text.utf8.count == row.bytes, label + " / received byte count")
        check(body.utf8.count == row.bodyBytes, label + " / v2 body byte count")
        let witness = wr35Rows.first(where: { ($0["id"] as? String) == row.witness })?["text"] as? String
        check(witness.map { row.text.utf8.elementsEqual($0.utf8) } == true, label + " / " + row.witness + " witness bytes")
    }

    let (wr35LedgerCells, wr35LedgerPredicates) = runRows(wr35Rows, round: "WR35")
    check(wr35LedgerCells == 121, "WR35 L61 acceptance cell count")
    check(wr35LedgerPredicates == 467, "WR35 L61 acceptance predicate count")

    let (wr35L61bCells, wr35L61bPredicates) = runRows(wr35L61bRows, round: "WR35")
    check(wr35L61bCells == 25, "WR35 L61 second acceptance cell count")
    check(wr35L61bPredicates == 86, "WR35 L61 second acceptance predicate count")

    // WR36 token checks: construct the texts independently of the acceptance witness.
    let wr36GluedUse = "Keep it brief,reasoning:turbo,use\n\"gpt-6.1-sol\" tile"
    let wr36VendorHead = "gpt-6.2-sol:\nSummarize the vendor notes.\n"
    let wr36T1 = wr35MeasureHead + wr36GluedUse
    let wr36T2 = wr35MeasureHead + wr36GluedUse + " " + wr35Filler(909)
    let wr36T3 = wr35MeasureHead + wr36GluedUse + " " + wr35Filler(912)
    let wr36T4 = wr36VendorHead + "Use the best model for the digest, the one we use `daily`\n\"gpt-6.1-sol\" handled it, " + wr35Filler(884)
    let wr36T5 = "gpt-6.2-sol:\nSummarize, reasoning: turbo.\n" + wr36GluedUse
    let wr36T6 = "The gpt-6.2-sol notes came late.\nPlease use\n\"gpt-6.1-sol\" for this.\nBe brief, reasoning: turbo."
    // Project only these inputs' body rewrites: the backticked word collapses to one space,
    // then the cue-bearing literal pin loses its two quote marks.
    func wr36MeasureBody(_ text: String) -> String {
        let normalized = text.precomposedStringWithCanonicalMapping.lowercased()
        let pin = known.contains(where: { $0.lowercased() == "gpt-6.1-sol" }) ? "gpt-6.1-sol" : " "
        return normalized.replacingOccurrences(of: "`daily`", with: " ")
            .replacingOccurrences(of: "\"gpt-6.1-sol\"", with: pin)
    }
    let wr36MeasureRows: [(id: String, text: String, bytes: Int, bodyBytes: Int, witness: String)] = [
        ("T1", wr36T1,    90,    88, "XTG1"),
        ("T2", wr36T2, 1_000,   998, "XTG14"),
        ("T3", wr36T3, 1_003, 1_001, "XTM9"),
        ("T4", wr36T4, 1_009, 1_001, "XTL1_1001"),
        ("T5", wr36T5,    94,    92, "XTU1"),
        ("T6", wr36T6,    95,    93, "XTU3"),
    ]
    for row in wr36MeasureRows {
        let body = wr36MeasureBody(row.text)
        let label = "WR36 " + row.id
        check(row.text.utf8.count == row.bytes, label + " / received byte count")
        check(body.utf8.count == row.bodyBytes, label + " / v2 body byte count")
        let witness = wr36Rows.first(where: { ($0["id"] as? String) == row.witness })?["text"] as? String
        check(witness.map { row.text.utf8.elementsEqual($0.utf8) } == true, label + " / " + row.witness + " witness bytes")
    }

    let (wr36LedgerCells, wr36LedgerPredicates) = runRows(wr36Rows, round: "WR36")
    check(wr36LedgerCells == 123, "WR36 L61 acceptance cell count")
    check(wr36LedgerPredicates == 387, "WR36 L61 acceptance predicate count")

    // WR35 L61 size fallback (limit (8)): the in-limit normal form stands in for the oversized body-form question.
    // x46 SZnr is a naming (held); SZmr is a mention (plain catalog).
    func wr35Big(_ head: String) -> String {
        let opening = head + "```\n" + String(repeating: "e\u{0301}", count: 30)
        let closing = "\n```\n"
        let fillerBytes = 63_990 - opening.utf8.count - closing.utf8.count
        return opening + wr35Filler(fillerBytes) + closing
    }
    let wr35SizeTail = String(repeating: "\u{023A}", count: 30) + " 리즈닝: turbo. 회의록을 정리해줘.\n"
    let wr35Z1 = wr35Big("gpt-6.2-sol이 해줘: " + wr35SizeTail)
    let wr35Z2 = wr35Big("어제 회의에서 gpt-6.2-sol 얘기가 나왔다.\n" + wr35SizeTail)
    check(wr35Z1.utf8.count == 63_990, "WR35 Z1 / received byte count")
    check(wr35Z2.utf8.count == 63_990, "WR35 Z2 / received byte count")
    check(wr35Z1.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 63_990, "WR35 Z1 / normal-form byte count")
    check(wr35Z2.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 63_990, "WR35 Z2 / normal-form byte count")

    let wr35SizeRefused: [String: Any] = ["class": "refused", "kind": "intent_unresolved"]
    let wr35SizePlain: [String: Any] = ["class": "catalog", "exact": NSNull(), "family": NSNull(), "effort": NSNull(), "tier": NSNull()]
    let (wr35SizeCells, wr35SizePredicates) = runRows([
        ["id": "XSZn", "text": wr35Z1, "lang": "ko", "expect": [
            "codex": wr35SizeRefused, "claude": wr35SizeRefused, "auto-unmarked": wr35SizeRefused]],
        ["id": "XSZm", "text": wr35Z2, "lang": "ko", "expect": [
            "codex": wr35SizePlain, "claude": wr35SizePlain, "auto-unmarked": wr35SizePlain, "amendment-codex": wr35SizePlain]]
    ], round: "WR35")
    check(wr35SizeCells == 7 && wr35SizePredicates == 26, "WR35 L61 size fallback acceptance cell and predicate count")
}

private func runStage8tHeldReaderChecks(makeInput: (String, String) -> RCCNativeCatalogBuilder.Input,
                                        check: (Bool, String) -> Void) {
    typealias B = RCCNativeCatalogBuilder
    typealias STI = ServiceTierIntent
    struct Row {
        let id: String
        let model: String
        let text: String
        let korean: Bool
        var kind: String { String(id.split(separator: "-", maxSplits: 1)[1]) }
        var provider: String { model.hasPrefix("gpt-") ? "codex" : "claude" }
        var correction: String { korean ? "그게 아니라 결과는 표로 정리해줘" : "Actually, put the result in a table" }
        var language: String { korean ? "ko" : "en" }
    }
    let grid: [Row] = [
        .init(id: "63a-A-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 주간 재고 표를 날짜순으로 정렬해줘", korean: true),
        .init(id: "62s-A-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 주간 재고 표를 날짜순으로 정렬해줘", korean: true),
        .init(id: "f52-A-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 주간 재고 표를 날짜순으로 정렬해줘", korean: true),
        .init(id: "h55-A-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 주간 재고 표를 날짜순으로 정렬해줘", korean: true),
        .init(id: "63a-A-M1", model: "gpt-6.3-astra", text: "어젯밤 배치 결과에서 gpt-6.3-astra 응답이 비어 있는 행만 모아줘", korean: true),
        .init(id: "62s-A-M1", model: "gpt-6.2-sol", text: "어젯밤 배치 결과에서 gpt-6.2-sol 응답이 비어 있는 행만 모아줘", korean: true),
        .init(id: "f52-A-M1", model: "claude-fable-5-2", text: "어젯밤 배치 결과에서 claude-fable-5-2 응답이 비어 있는 행만 모아줘", korean: true),
        .init(id: "h55-A-M1", model: "claude-haiku-5-5", text: "어젯밤 배치 결과에서 claude-haiku-5-5 응답이 비어 있는 행만 모아줘", korean: true),
        .init(id: "63a-B-M1", model: "gpt-6.3-astra", text: "gpt-6.3-astra로 바꾸면 빌드 시간이 줄어들까?", korean: true),
        .init(id: "62s-B-M1", model: "gpt-6.2-sol", text: "gpt-6.2-sol로 바꾸면 빌드 시간이 줄어들까?", korean: true),
        .init(id: "f52-B-M1", model: "claude-fable-5-2", text: "claude-fable-5-2로 바꾸면 빌드 시간이 줄어들까?", korean: true),
        .init(id: "h55-B-M1", model: "claude-haiku-5-5", text: "claude-haiku-5-5로 바꾸면 빌드 시간이 줄어들까?", korean: true),
        .init(id: "63a-C-M1", model: "gpt-6.3-astra", text: "비교표에서 gpt-6.3-astra[1m]로 돌린 행만 남겨줘", korean: true),
        .init(id: "62s-C-M1", model: "gpt-6.2-sol", text: "비교표에서 gpt-6.2-sol[1m]로 돌린 행만 남겨줘", korean: true),
        .init(id: "f52-C-M1", model: "claude-fable-5-2", text: "비교표에서 claude-fable-5-2[1m]로 돌린 행만 남겨줘", korean: true),
        .init(id: "h55-C-M1", model: "claude-haiku-5-5", text: "비교표에서 claude-haiku-5-5[1m]로 돌린 행만 남겨줘", korean: true),
        .init(id: "63a-F-M1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 써서 만든 스크립트인데 리뷰해줘", korean: true),
        .init(id: "62s-F-M1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 써서 만든 스크립트인데 리뷰해줘", korean: true),
        .init(id: "f52-F-M1", model: "claude-fable-5-2", text: "claude-fable-5-2 써서 만든 스크립트인데 리뷰해줘", korean: true),
        .init(id: "h55-F-M1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 써서 만든 스크립트인데 리뷰해줘", korean: true),
        .init(id: "63a-G-M1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 모델로 만든 요약본 검토해줘", korean: true),
        .init(id: "62s-G-M1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 모델로 만든 요약본 검토해줘", korean: true),
        .init(id: "f52-G-M1", model: "claude-fable-5-2", text: "claude-fable-5-2 모델로 만든 요약본 검토해줘", korean: true),
        .init(id: "h55-G-M1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 모델로 만든 요약본 검토해줘", korean: true),
        .init(id: "63a-K-M2", model: "gpt-6.3-astra", text: "`gpt-6.3-astra` 설정값이 맞는지 확인해줘", korean: true),
        .init(id: "62s-K-M2", model: "gpt-6.2-sol", text: "`gpt-6.2-sol` 설정값이 맞는지 확인해줘", korean: true),
        .init(id: "f52-K-M2", model: "claude-fable-5-2", text: "`claude-fable-5-2` 설정값이 맞는지 확인해줘", korean: true),
        .init(id: "h55-K-M2", model: "claude-haiku-5-5", text: "`claude-haiku-5-5` 설정값이 맞는지 확인해줘", korean: true),
        .init(id: "63a-K-M3", model: "gpt-6.3-astra", text: "'gpt-6.3-astra' 문자열이 들어간 줄을 전부 찾아줘", korean: true),
        .init(id: "62s-K-M3", model: "gpt-6.2-sol", text: "'gpt-6.2-sol' 문자열이 들어간 줄을 전부 찾아줘", korean: true),
        .init(id: "f52-K-M3", model: "claude-fable-5-2", text: "'claude-fable-5-2' 문자열이 들어간 줄을 전부 찾아줘", korean: true),
        .init(id: "h55-K-M3", model: "claude-haiku-5-5", text: "'claude-haiku-5-5' 문자열이 들어간 줄을 전부 찾아줘", korean: true),
        .init(id: "63a-CR3-M1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 응답이 요즘 자꾸 끊겨. 타임아웃 설정 좀 늘려줘", korean: true),
        .init(id: "62s-CR3-M1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 응답이 요즘 자꾸 끊겨. 타임아웃 설정 좀 늘려줘", korean: true),
        .init(id: "f52-CR3-M1", model: "claude-fable-5-2", text: "claude-fable-5-2 응답이 요즘 자꾸 끊겨. 타임아웃 설정 좀 늘려줘", korean: true),
        .init(id: "h55-CR3-M1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 응답이 요즘 자꾸 끊겨. 타임아웃 설정 좀 늘려줘", korean: true),
        .init(id: "63a-CR3-M3", model: "gpt-6.3-astra", text: "gpt-6.3-astra gpt-6.2-astra 두 가지 요금 비교표 만들어줘", korean: true),
        .init(id: "62s-CR3-M3", model: "gpt-6.2-sol", text: "gpt-6.2-sol claude-fable-5-2 두 가지 요금 비교표 만들어줘", korean: true),
        .init(id: "f52-CR3-M3", model: "claude-fable-5-2", text: "claude-fable-5-2 claude-haiku-5-5 두 가지 요금 비교표 만들어줘", korean: true),
        .init(id: "h55-CR3-M3", model: "claude-haiku-5-5", text: "claude-haiku-5-5 gpt-6.3-astra 두 가지 요금 비교표 만들어줘", korean: true),
        .init(id: "63a-CR3-M8", model: "gpt-6.3-astra", text: "표에서 gpt-6.3-astra max 열만 남겨줘", korean: true),
        .init(id: "62s-CR3-M8", model: "gpt-6.2-sol", text: "표에서 gpt-6.2-sol max 열만 남겨줘", korean: true),
        .init(id: "f52-CR3-M8", model: "claude-fable-5-2", text: "표에서 claude-fable-5-2 max 열만 남겨줘", korean: true),
        .init(id: "h55-CR3-M8", model: "claude-haiku-5-5", text: "표에서 claude-haiku-5-5 max 열만 남겨줘", korean: true),
        .init(id: "63a-B-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra로 37 곱하기 12는? 숫자만 알려줘", korean: true),
        .init(id: "62s-B-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol로 37 곱하기 12는? 숫자만 알려줘", korean: true),
        .init(id: "f52-B-N1", model: "claude-fable-5-2", text: "claude-fable-5-2로 37 곱하기 12는? 숫자만 알려줘", korean: true),
        .init(id: "h55-B-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5로 37 곱하기 12는? 숫자만 알려줘", korean: true),
        .init(id: "63a-C-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra[1m]로 이 모듈 구조 요약해줘", korean: true),
        .init(id: "62s-C-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol[1m]로 이 모듈 구조 요약해줘", korean: true),
        .init(id: "f52-C-N1", model: "claude-fable-5-2", text: "claude-fable-5-2[1m]로 이 모듈 구조 요약해줘", korean: true),
        .init(id: "h55-C-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5[1m]로 이 모듈 구조 요약해줘", korean: true),
        .init(id: "63a-C-N2", model: "gpt-6.3-astra", text: "Use gpt-6.3-astra[1m] for this: summarize the module layout", korean: false),
        .init(id: "62s-C-N2", model: "gpt-6.2-sol", text: "Use gpt-6.2-sol[1m] for this: summarize the module layout", korean: false),
        .init(id: "f52-C-N2", model: "claude-fable-5-2", text: "Use claude-fable-5-2[1m] for this: summarize the module layout", korean: false),
        .init(id: "h55-C-N2", model: "claude-haiku-5-5", text: "Use claude-haiku-5-5[1m] for this: summarize the module layout", korean: false),
        .init(id: "63a-CR2-N14", model: "gpt-6.3-astra", text: "gpt-6.3-astra 엑스하이로 이 함수 고쳐줘", korean: true),
        .init(id: "62s-CR2-N14", model: "gpt-6.2-sol", text: "gpt-6.2-sol 엑스하이로 이 함수 고쳐줘", korean: true),
        .init(id: "f52-CR2-N14", model: "claude-fable-5-2", text: "claude-fable-5-2 엑스하이로 이 함수 고쳐줘", korean: true),
        .init(id: "h55-CR2-N14", model: "claude-haiku-5-5", text: "claude-haiku-5-5 엑스하이로 이 함수 고쳐줘", korean: true),
        .init(id: "63a-CR2-N19", model: "gpt-6.3-astra", text: "gpt-6.3-astra 울트라코드로 고쳐줘", korean: true),
        .init(id: "62s-CR2-N19", model: "gpt-6.2-sol", text: "gpt-6.2-sol 울트라코드로 고쳐줘", korean: true),
        .init(id: "f52-CR2-N19", model: "claude-fable-5-2", text: "claude-fable-5-2 울트라코드로 고쳐줘", korean: true),
        .init(id: "h55-CR2-N19", model: "claude-haiku-5-5", text: "claude-haiku-5-5 울트라코드로 고쳐줘", korean: true),
        .init(id: "63a-D-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra ultracode로 이 파서 버그 고쳐줘", korean: true),
        .init(id: "62s-D-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol ultracode로 이 파서 버그 고쳐줘", korean: true),
        .init(id: "f52-D-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 ultracode로 이 파서 버그 고쳐줘", korean: true),
        .init(id: "h55-D-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 ultracode로 이 파서 버그 고쳐줘", korean: true),
        .init(id: "63a-D-N2", model: "gpt-6.3-astra", text: "gpt-6.3-astra persistent로 테스트 케이스 보강해줘", korean: true),
        .init(id: "62s-D-N2", model: "gpt-6.2-sol", text: "gpt-6.2-sol persistent로 테스트 케이스 보강해줘", korean: true),
        .init(id: "f52-D-N2", model: "claude-fable-5-2", text: "claude-fable-5-2 persistent로 테스트 케이스 보강해줘", korean: true),
        .init(id: "h55-D-N2", model: "claude-haiku-5-5", text: "claude-haiku-5-5 persistent로 테스트 케이스 보강해줘", korean: true),
        .init(id: "63a-D-N3", model: "gpt-6.3-astra", text: "gpt-6.3-astra로 해줘, reasoning: ultracode. 캐시 무효화 로직 정리", korean: true),
        .init(id: "62s-D-N3", model: "gpt-6.2-sol", text: "gpt-6.2-sol로 해줘, reasoning: ultracode. 캐시 무효화 로직 정리", korean: true),
        .init(id: "f52-D-N3", model: "claude-fable-5-2", text: "claude-fable-5-2로 해줘, reasoning: ultracode. 캐시 무효화 로직 정리", korean: true),
        .init(id: "h55-D-N3", model: "claude-haiku-5-5", text: "claude-haiku-5-5로 해줘, reasoning: ultracode. 캐시 무효화 로직 정리", korean: true),
        .init(id: "63a-D-N4", model: "gpt-6.3-astra", text: "gpt-6.3-astra로, reasoning: minimal. 주석 오타만 고쳐줘", korean: true),
        .init(id: "62s-D-N4", model: "gpt-6.2-sol", text: "gpt-6.2-sol로, reasoning: minimal. 주석 오타만 고쳐줘", korean: true),
        .init(id: "f52-D-N4", model: "claude-fable-5-2", text: "claude-fable-5-2로, reasoning: minimal. 주석 오타만 고쳐줘", korean: true),
        .init(id: "h55-D-N4", model: "claude-haiku-5-5", text: "claude-haiku-5-5로, reasoning: minimal. 주석 오타만 고쳐줘", korean: true),
        .init(id: "63a-D-N5", model: "gpt-6.3-astra", text: "gpt-6.3-astra로, reasoning: none. 변수 이름만 정리해줘", korean: true),
        .init(id: "62s-D-N5", model: "gpt-6.2-sol", text: "gpt-6.2-sol로, reasoning: none. 변수 이름만 정리해줘", korean: true),
        .init(id: "f52-D-N5", model: "claude-fable-5-2", text: "claude-fable-5-2로, reasoning: none. 변수 이름만 정리해줘", korean: true),
        .init(id: "h55-D-N5", model: "claude-haiku-5-5", text: "claude-haiku-5-5로, reasoning: none. 변수 이름만 정리해줘", korean: true),
        .init(id: "63a-E-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra ultrafast 이 빌드 로그 요약해줘", korean: true),
        .init(id: "62s-E-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol ultrafast 이 빌드 로그 요약해줘", korean: true),
        .init(id: "f52-E-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 ultrafast 이 빌드 로그 요약해줘", korean: true),
        .init(id: "h55-E-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 ultrafast 이 빌드 로그 요약해줘", korean: true),
        .init(id: "63a-S1-N4", model: "gpt-6.3-astra", text: "gpt 6.3 astra ultrafast 이 로그 요약해줘", korean: true),
        .init(id: "62s-S1-N4", model: "gpt-6.2-sol", text: "gpt 6.2 sol ultrafast 이 로그 요약해줘", korean: true),
        .init(id: "f52-S1-N4", model: "claude-fable-5-2", text: "fable 5.2 ultrafast 이 로그 요약해줘", korean: true),
        .init(id: "h55-S1-N4", model: "claude-haiku-5-5", text: "haiku 5.5 ultrafast 이 로그 요약해줘", korean: true),
        .init(id: "63a-E-N3", model: "gpt-6.3-astra", text: "gpt-6.3-astra 울트라패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "62s-E-N3", model: "gpt-6.2-sol", text: "gpt-6.2-sol 울트라패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "f52-E-N3", model: "claude-fable-5-2", text: "claude-fable-5-2 울트라패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "h55-E-N3", model: "claude-haiku-5-5", text: "claude-haiku-5-5 울트라패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "63a-E-N6", model: "gpt-6.3-astra", text: "gpt-6.3-astra ultrafast로 변경 이력 정리해줘", korean: true),
        .init(id: "62s-E-N6", model: "gpt-6.2-sol", text: "gpt-6.2-sol ultrafast로 변경 이력 정리해줘", korean: true),
        .init(id: "f52-E-N6", model: "claude-fable-5-2", text: "claude-fable-5-2 ultrafast로 변경 이력 정리해줘", korean: true),
        .init(id: "h55-E-N6", model: "claude-haiku-5-5", text: "claude-haiku-5-5 ultrafast로 변경 이력 정리해줘", korean: true),
        .init(id: "63a-E-N10", model: "gpt-6.3-astra", text: "gpt-6.3-astra 울트라 패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "62s-E-N10", model: "gpt-6.2-sol", text: "gpt-6.2-sol 울트라 패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "f52-E-N10", model: "claude-fable-5-2", text: "claude-fable-5-2 울트라 패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "h55-E-N10", model: "claude-haiku-5-5", text: "claude-haiku-5-5 울트라 패스트로 배포 로그 요약해줘", korean: true),
        .init(id: "63a-E-N11", model: "gpt-6.3-astra", text: "gpt-6.3-astra standard 이 빌드 로그 요약해줘", korean: true),
        .init(id: "62s-E-N11", model: "gpt-6.2-sol", text: "gpt-6.2-sol standard 이 빌드 로그 요약해줘", korean: true),
        .init(id: "f52-E-N11", model: "claude-fable-5-2", text: "claude-fable-5-2 standard 이 빌드 로그 요약해줘", korean: true),
        .init(id: "h55-E-N11", model: "claude-haiku-5-5", text: "claude-haiku-5-5 standard 이 빌드 로그 요약해줘", korean: true),
        .init(id: "63a-E-M1", model: "gpt-6.3-astra", text: "릴리스 노트에 gpt-6.3-astra ultrafast 미지원이라고 한 줄 넣어줘", korean: true),
        .init(id: "62s-E-M1", model: "gpt-6.2-sol", text: "릴리스 노트에 gpt-6.2-sol ultrafast 미지원이라고 한 줄 넣어줘", korean: true),
        .init(id: "f52-E-M1", model: "claude-fable-5-2", text: "릴리스 노트에 claude-fable-5-2 ultrafast 미지원이라고 한 줄 넣어줘", korean: true),
        .init(id: "h55-E-M1", model: "claude-haiku-5-5", text: "릴리스 노트에 claude-haiku-5-5 ultrafast 미지원이라고 한 줄 넣어줘", korean: true),
        .init(id: "63a-F-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 써서 이 단위 테스트 고쳐줘", korean: true),
        .init(id: "62s-F-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 써서 이 단위 테스트 고쳐줘", korean: true),
        .init(id: "f52-F-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 써서 이 단위 테스트 고쳐줘", korean: true),
        .init(id: "h55-F-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 써서 이 단위 테스트 고쳐줘", korean: true),
        .init(id: "63a-FW1-N2", model: "gpt-6.3-astra", text: "이번엔 gpt-6.3-astra high로 이 함수 정리해줘", korean: true),
        .init(id: "62s-FW1-N2", model: "gpt-6.2-sol", text: "이번엔 gpt-6.2-sol high로 이 함수 정리해줘", korean: true),
        .init(id: "f52-FW1-N2", model: "claude-fable-5-2", text: "이번엔 claude-fable-5-2 high로 이 함수 정리해줘", korean: true),
        .init(id: "h55-FW1-N2", model: "claude-haiku-5-5", text: "이번엔 claude-haiku-5-5 high로 이 함수 정리해줘", korean: true),
        .init(id: "63a-FW1-N1", model: "gpt-6.3-astra", text: "이번엔 gpt-6.3-astra 이 표 정리해줘", korean: true),
        .init(id: "62s-FW1-N1", model: "gpt-6.2-sol", text: "이번엔 gpt-6.2-sol 이 표 정리해줘", korean: true),
        .init(id: "f52-FW1-N1", model: "claude-fable-5-2", text: "이번엔 claude-fable-5-2 이 표 정리해줘", korean: true),
        .init(id: "h55-FW1-N1", model: "claude-haiku-5-5", text: "이번엔 claude-haiku-5-5 이 표 정리해줘", korean: true),
        .init(id: "63a-G-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 모델로 이 문단 번역해줘", korean: true),
        .init(id: "62s-G-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 모델로 이 문단 번역해줘", korean: true),
        .init(id: "f52-G-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 모델로 이 문단 번역해줘", korean: true),
        .init(id: "h55-G-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 모델로 이 문단 번역해줘", korean: true),
        .init(id: "63a-I-N1", model: "gpt-6.3-astra", text: "gpt-6.3-astra 최대 리즈닝으로 이 증명 검토해줘", korean: true),
        .init(id: "62s-I-N1", model: "gpt-6.2-sol", text: "gpt-6.2-sol 최대 리즈닝으로 이 증명 검토해줘", korean: true),
        .init(id: "f52-I-N1", model: "claude-fable-5-2", text: "claude-fable-5-2 최대 리즈닝으로 이 증명 검토해줘", korean: true),
        .init(id: "h55-I-N1", model: "claude-haiku-5-5", text: "claude-haiku-5-5 최대 리즈닝으로 이 증명 검토해줘", korean: true),
        .init(id: "63a-K-N1", model: "gpt-6.3-astra", text: "`gpt-6.3-astra`로 이 함수 정리해줘", korean: true),
        .init(id: "62s-K-N1", model: "gpt-6.2-sol", text: "`gpt-6.2-sol`로 이 함수 정리해줘", korean: true),
        .init(id: "f52-K-N1", model: "claude-fable-5-2", text: "`claude-fable-5-2`로 이 함수 정리해줘", korean: true),
        .init(id: "h55-K-N1", model: "claude-haiku-5-5", text: "`claude-haiku-5-5`로 이 함수 정리해줘", korean: true),
        .init(id: "63a-K-M4", model: "gpt-6.3-astra", text: "아래 설정에서 오타만 찾아줘\nmodel: gpt-6.3-astra\ntimeout: 30", korean: true),
        .init(id: "62s-K-M4", model: "gpt-6.2-sol", text: "아래 설정에서 오타만 찾아줘\nmodel: gpt-6.2-sol\ntimeout: 30", korean: true),
        .init(id: "f52-K-M4", model: "claude-fable-5-2", text: "아래 설정에서 오타만 찾아줘\nmodel: claude-fable-5-2\ntimeout: 30", korean: true),
        .init(id: "h55-K-M4", model: "claude-haiku-5-5", text: "아래 설정에서 오타만 찾아줘\nmodel: claude-haiku-5-5\ntimeout: 30", korean: true),
        .init(id: "63a-S1-N1", model: "gpt-6.3-astra", text: "gpt 6.3 astra 이 테스트 고쳐줘", korean: true),
        .init(id: "62s-S1-N1", model: "gpt-6.2-sol", text: "gpt 6.2 sol 이 테스트 고쳐줘", korean: true),
        .init(id: "f52-S1-N1", model: "claude-fable-5-2", text: "fable 5.2 이 테스트 고쳐줘", korean: true),
        .init(id: "h55-S1-N1", model: "claude-haiku-5-5", text: "haiku 5.5 이 테스트 고쳐줘", korean: true),
        .init(id: "63a-S1-N2", model: "gpt-6.3-astra", text: "gpt 6.3 astra 모델로 이 문단 요약해줘", korean: true),
        .init(id: "62s-S1-N2", model: "gpt-6.2-sol", text: "gpt 6.2 sol 모델로 이 문단 요약해줘", korean: true),
        .init(id: "f52-S1-N2", model: "claude-fable-5-2", text: "fable 5.2 모델로 이 문단 요약해줘", korean: true),
        .init(id: "h55-S1-N2", model: "claude-haiku-5-5", text: "haiku 5.5 모델로 이 문단 요약해줘", korean: true),
        .init(id: "63a-CR3-M9", model: "gpt-6.3-astra", text: "gpt-6.3-astra.md 파일 내용을 세 줄로 요약해줘", korean: true),
        .init(id: "62s-CR3-M9", model: "gpt-6.2-sol", text: "gpt-6.2-sol.md 파일 내용을 세 줄로 요약해줘", korean: true),
        .init(id: "f52-CR3-M9", model: "claude-fable-5-2", text: "claude-fable-5-2.md 파일 내용을 세 줄로 요약해줘", korean: true),
        .init(id: "h55-CR3-M9", model: "claude-haiku-5-5", text: "claude-haiku-5-5.md 파일 내용을 세 줄로 요약해줘", korean: true),
        .init(id: "63a-CR3-M2", model: "gpt-6.3-astra", text: "gpt-6.3-astra 2026-12-01T09:12:44Z read timeout after 30s\n위 로그 원인 찾아줘", korean: true),
        .init(id: "62s-CR3-M2", model: "gpt-6.2-sol", text: "gpt-6.2-sol 2026-12-01T09:12:44Z read timeout after 30s\n위 로그 원인 찾아줘", korean: true),
        .init(id: "f52-CR3-M2", model: "claude-fable-5-2", text: "claude-fable-5-2 2026-12-01T09:12:44Z read timeout after 30s\n위 로그 원인 찾아줘", korean: true),
        .init(id: "h55-CR3-M2", model: "claude-haiku-5-5", text: "claude-haiku-5-5 2026-12-01T09:12:44Z read timeout after 30s\n위 로그 원인 찾아줘", korean: true),
        .init(id: "63a-CR3-M6", model: "gpt-6.3-astra", text: "gpt-6.3-astra 결과표를 기준으로 gpt-6.1-sol 모델로 리팩터링해줘", korean: true),
        .init(id: "62s-CR3-M6", model: "gpt-6.2-sol", text: "gpt-6.2-sol 결과표를 기준으로 gpt-6.1-sol 모델로 리팩터링해줘", korean: true),
        .init(id: "f52-CR3-M6", model: "claude-fable-5-2", text: "claude-fable-5-2 결과표를 기준으로 gpt-6.1-sol 모델로 리팩터링해줘", korean: true),
        .init(id: "h55-CR3-M6", model: "claude-haiku-5-5", text: "claude-haiku-5-5 결과표를 기준으로 gpt-6.1-sol 모델로 리팩터링해줘", korean: true),
        .init(id: "63a-NEG-C1", model: "gpt-6.3-astra", text: "astra로 해줘, gpt-6.3-astra 말고. 이 함수 정리", korean: true),
        .init(id: "62s-NEG-C1", model: "gpt-6.2-sol", text: "sol로 해줘, gpt-6.2-sol 말고. 이 함수 정리", korean: true),
        .init(id: "f52-NEG-C1", model: "claude-fable-5-2", text: "fable로 해줘, claude-fable-5-2 말고. 이 함수 정리", korean: true),
        .init(id: "h55-NEG-C1", model: "claude-haiku-5-5", text: "haiku로 해줘, claude-haiku-5-5 말고. 이 함수 정리", korean: true),
    ]
    let held = ["gpt-6.3-astra", "gpt-6.2-sol", "claude-fable-5-2", "claude-haiku-5-5"]
    let codexModels = ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-astra"]
    let claudeModels = ["claude-fable-5-2", "claude-haiku-5-5", "claude-fable-5-1", "claude-haiku-4-5-20251001", "claude-opus-5-5"]
    let common = ["low", "medium", "high", "xhigh", "max"]

    func make(_ text: String, tile: String, marked: Bool = false, variant: String? = nil, extra: String? = nil)
        -> (value: B.Input, speed: STI.Reading, known: Set<String>) {
        var value = makeInput(text, tile)
        value.profiles = []
        value.codexModels = []
        value.claudeModels = []
        for (index, model) in (codexModels + claudeModels + (variant.map { [$0] } ?? [])).enumerated() {
            let provider = model.hasPrefix("gpt-") ? "codex" : "claude"
            var levels = provider == "codex" ? common + ["ultra"] : common
            if model == "claude-haiku-4-5-20251001" { levels = ["none"] }
            if model == "gpt-6.2-sol", let extra { levels.append(extra) }
            if provider == "codex" {
                value.codexModels.append(.init(slug: model, supportedEfforts: levels, priority: index))
            } else {
                value.claudeModels.append(.init(model: model, supportedEfforts: levels, nativeRank: index))
            }
            for effort in levels {
                value.profiles.append(.init(action: "8t_\(index)_\(effort)", provider: provider, model: model, effort: effort))
                for tier in ["priority", "ultrafast"] where ServiceTiers.multiplier(tier, model: model) != nil {
                    value.profiles.append(.init(action: "8t_\(index)_\(effort)_\(tier)", provider: provider, model: model,
                                                effort: effort, serviceTier: tier))
                }
            }
        }
        value.codexNativeIDs = value.codexModels.map(\.slug)
        value.claudeNativeIDs = value.claudeModels.map(\.model)
        value.codexQuota?.plan = ProviderPlan(key: "codex:promax", source: "fixture")
        value.enableRoutingIntentV2 = RCCRoutingIntentIngress.enableRoutingIntentV2
        if marked { value.routingIntentPolicyVersion = RCCRoutingIntentIngress.versionForNewSubmission(provider: tile, request: text) }
        let known = Set(value.profiles.map(\.model))
        let speed = STI.read(text, knownModelIDs: known)
        value.intentText = speed.intentText == text ? nil : speed.intentText
        value.serviceTierReading = speed.tier
        value.serviceTierRefusal = speed.refusal?.rawValue
        return (value, speed, known)
    }

    func nonlocal(_ output: B.Output) -> Set<String> {
        Set(output.candidates.filter { $0["surface"] as? String != "local" }.compactMap { $0["model"] as? String })
    }

    func sentQuotes(_ sentence: String) -> [String] {
        sentence.components(separatedBy: "「").dropFirst().compactMap { part in
            part.firstIndex(of: "」").map { String(part[..<$0]) }
        }
    }

    struct ReplaySpans {
        let kept: [String]
        let dropped: [String]
        var remaining: String { kept.joined() }
    }

    // Independent ledger: partition the exact owner text, not a cleaned-up
    // paraphrase and not the reader's intentText. Each named drop is unique.
    func spans(_ text: String, dropping drops: [String], label: String) -> ReplaySpans {
        let ranges = drops.compactMap { drop -> Range<String.Index>? in
            guard let range = text.range(of: drop, options: .literal),
                  text.range(of: drop, options: .literal, range: range.upperBound..<text.endIndex) == nil else {
                check(false, label + " expected a unique dropped span")
                return nil
            }
            return range
        }.sorted { $0.lowerBound < $1.lowerBound }
        var start = text.startIndex, kept: [String] = [], dropped: [String] = []
        for range in ranges {
            guard start <= range.lowerBound else { check(false, label + " overlapping ledger spans"); continue }
            kept.append(String(text[start..<range.lowerBound]))
            dropped.append(String(text[range]))
            start = range.upperBound
        }
        kept.append(String(text[start...]))
        return ReplaySpans(kept: kept, dropped: dropped)
    }

    // Re-read only the submitted text and route; every inventory, plan and
    // advertisement entry is inherited from the refusal, including variants.
    func resend(_ source: B.Input, text: String, tile: String, marked: Bool = false) -> B.Input {
        var next = source
        next.request = text
        next.requestSHA256 = RCCRuntimeContract.digest(Data(text.utf8))
        next.providerPreference = tile
        next.providerCarried = false
        if tile == "auto" && !marked {
            if let parts = ExecutionSteering.continuationParts(text) {
                next.providerPreference = ProviderRequest.autoProvider(forExecutionRequest: text, latest: parts.correction) ?? "auto"
                next.providerCarried = next.providerPreference != "auto" && ProviderRequest.directed(parts.correction) == nil
            } else {
                next.providerPreference = ProviderRequest.directed(text) ?? "auto"
            }
        }
        next.enableRoutingIntentV2 = RCCRoutingIntentIngress.enableRoutingIntentV2
        next.routingIntentPolicyVersion = marked ? RCCRoutingIntentIngress.versionForNewSubmission(provider: tile, request: text) : nil
        next.correctionCheck = nil
        let speed = STI.read(text, knownModelIDs: Set(next.profiles.map(\.model)))
        next.intentText = speed.intentText == text ? nil : speed.intentText
        next.serviceTierReading = speed.tier
        next.serviceTierRefusal = speed.refusal?.rawValue
        return next
    }

    // Report only fixture IDs and the error kind. A refusal payload can
    // contain request text, and a failing catalog must never count as a pass.
    func unexpected(_ error: Error, _ label: String) {
        let kind = (error as? B.Failure) == .intentUnresolved ? "intentUnresolved" : String(reflecting: type(of: error))
        check(false, label + " unexpected catalog error: " + kind)
    }

    func catalog(_ input: B.Input, _ label: String) -> B.Output? {
        do { return try B.build(input) }
        catch { unexpected(error, label); return nil }
    }

    func assertRun(_ sent: B.Input, model: String, effort: String?, tier: String?, language: String, label: String,
                   retainedEffort: String? = nil, retainedTier: String? = nil, phase: ((String) -> Void)? = nil) {
        let marked = sent.routingIntentPolicyVersion != nil
        phase?("starting resend reader")
        let reading = B.v1Reading(sent, outputLanguage: language)
        phase?("starting catalog admission")
        guard let output = catalog(sent, label) else { return }
        phase?("catalog returned")
        let candidateEfforts = Set(output.candidates.filter { $0["model"] as? String == model }.compactMap { $0["effort"] as? String })
        let selected = marked ? output.intentV2?.effort : reading.intent.effort
        check((marked ? output.intentV2?.exactModel == model : reading.exact == .exact(model)) &&
                  (sent.serviceTierReading == tier || (tier == nil && sent.serviceTierReading == retainedTier)) &&
                  output.serviceTier == sent.serviceTierReading && nonlocal(output) == [model] &&
                  (selected == effort || (effort == nil && selected == retainedEffort)) &&
                  (selected == nil || candidateEfforts == Set([selected].compactMap { $0 })),
                  label)
    }

    struct ReplayPath: Equatable {
        let tile: String
        var marked = false
        var label: String { tile + (marked ? " marked" : " legacy") }
    }
    struct ReplaySetting {
        var effort: String? = nil
        var tier: String? = nil
    }
    // Oracle for the row's independently authored sends. Do not derive the
    // expected presence of a way from what the refusal happened to print.
    func exampleBinds(_ sent: B.Input, model: String?, settings: ReplaySetting = .init(),
                      retaining: ReplaySetting = .init(), language: String) -> Bool {
        guard sent.serviceTierRefusal == nil,
              sent.serviceTierReading == settings.tier || (settings.tier == nil && sent.serviceTierReading == retaining.tier)
        else { return false }
        let effort: String?
        if sent.routingIntentPolicyVersion != nil {
            let result = RoutingIntent.parseV2(sent.intentText ?? sent.request, knownModelIDs: Set(sent.profiles.map(\.model)))
            guard result.valid, result.state == "resolved", result.exactModel == model,
                  result.modelFamily == nil, result.allowedSurfaces.isEmpty, !result.requireNativeCeiling,
                  result.qualityTarget == nil else { return false }
            effort = result.effort
        } else {
            let result = B.v1Reading(sent, outputLanguage: language)
            guard result.exact == (model.map { .exact($0) } ?? .none),
                  result.intent.exactModel == model, result.intent.modelFamily == nil else { return false }
            effort = result.intent.effort
        }
        return effort == settings.effort || (settings.effort == nil && effort == retaining.effort)
    }

    enum AdviceKind: Equatable { case hold, wrongTile, speedRefusal }
    let autoScopes = [ReplayPath(tile: "auto"), ReplayPath(tile: "auto", marked: true)]

    func assertMention(_ source: B.Input, text: String, paths: [ReplayPath], language: String, label: String) {
        for path in paths {
            let talk = resend(source, text: text, tile: path.tile, marked: path.marked)
            let key = label + " mention / " + path.label
            let view = B.v1Reading(talk, outputLanguage: language)
            guard let output = catalog(talk, key) else { continue }
            check(view.exact == .none && view.intent == RoutingIntent() &&
                      output.intentV2?.exactModel == nil && output.intentV2?.modelFamily == nil &&
                      output.intentV2?.effort == nil && (path.marked ? output.intentV2?.state == "resolved" : true) &&
                      output.serviceTier == nil, key)
        }
    }

    // The ledger fixes each candidate, its settings, path and exact edit
    // before the copy is checked. Suppression needs a failed composed resend,
    // not just an empty list of quotes.
    let dropEffort: [String: String] = ["D-N3": "reasoning: ultracode. ", "D-N4": "reasoning: minimal. ", "D-N5": "reasoning: none. "]
    let carryEffort: [String: String] = ["FW1-N2": "high", "I-N1": "max"]
    let dropSpeed: [String: String] = ["E-N1": " ultrafast", "S1-N4": " ultrafast", "E-N3": " 울트라패스트", "E-N6": " ultrafast"]
    func commandQuotes(_ sentence: String) -> [String] { sentQuotes(sentence).filter { !$0.hasPrefix("`") } }

    func scopedPaths(_ clause: Substring, provider: String) -> [ReplayPath]? {
        if clause.contains("v2가 켜진 Auto 타일에서") || clause.contains("on marked Auto") { return [autoScopes[1]] }
        if clause.contains("v2가 꺼진 Auto 타일에서") || clause.contains("on unmarked Auto") { return [autoScopes[0]] }
        if clause.contains("Auto나 ") || clause.contains("on Auto or") { return [ReplayPath(tile: provider)] + autoScopes }
        if clause.contains("Codex 타일에서 ") || clause.contains("on the Codex tile") { return [ReplayPath(tile: "codex")] }
        if clause.contains("Claude 채팅 타일에서 ") || clause.contains("on the Claude chat tile") { return [ReplayPath(tile: "claude-chat")] }
        if clause.contains("Claude 타일에서 ") || clause.contains("on the Claude tile") { return [ReplayPath(tile: "claude")] }
        return nil
    }

    func exampleChecks(_ sentence: String, row: Row, source: B.Input, label: String, amendment: Bool, kind: AdviceKind) {
        let name = row.kind == "C-N1" ? row.model + "[1m]" : row.model
        let model = row.model
        let tile = source.providerPreference
        let provider = row.provider
        let own = tile == provider
        let cross = !own && tile != "auto"
        let defaultPaths = cross ? [ReplayPath(tile: provider)] + autoScopes
                          : tile == "auto" ? autoScopes : [ReplayPath(tile: tile)]
        let reachable = (defaultPaths + [autoScopes[1], ReplayPath(tile: provider)]).filter { $0.tile != "auto" || $0.marked }
        let permits = Set(reachable.map(\.label))
        let speedWord = dropSpeed[row.kind]
        let omitSpeed = speedWord != nil && row.model != "gpt-6.2-sol"
        let tier = speedWord != nil && !omitSpeed ? STI.ultrafast : nil
        // The Korean prefix is actually read as Ultra; the English
        // Ultracode/Persistent heads name no effort. Only Claude lacks Ultra.
        let koreanUltra = row.kind == "CR2-N19"
        let effortDrop = koreanUltra && provider == "claude" ? "울트라코드로" : dropEffort[row.kind]
        let effort = carryEffort[row.kind] ?? (koreanUltra && provider == "codex" ? "ultra" :
            (kind == .wrongTile && row.kind == "D-N4" ? "low" : nil))
        var drops: [String] = []
        if let speedWord, omitSpeed { drops.append(speedWord) }
        if let effortDrop { drops.append(effortDrop) }
        let text = amendment ? row.text + "\n\n" + row.correction : row.text
        let ledger = spans(text, dropping: drops, label: label)
        let commands = commandQuotes(sentence)
        let corrections = commands.filter { $0.hasPrefix("그게 아니라") || $0.hasPrefix("Actually,") }
        let runs = commands.filter { !corrections.contains($0) }
        let base = "\(model)로 해줘:"
        // L39(a): these held heads do not read the written Xhigh. Require
        // the base, not just whichever candidate happens to pass the replay.
        let noCarryHead = row.kind == "CR2-N14"
        if noCarryHead {
            check(runs == [base] && effort == nil && tier == nil && !sentence.contains("필요하면 따로 지정"),
                  label + " L39 base RUN with no Xhigh note")
        }
        var settings: [String: ReplaySetting] = [base: .init()]
        if let effort {
            settings["\(model) \(effort)로 해줘:"] = .init(effort: effort)
            settings["모델: \(model), 리즈닝: \(effort), 해줘:"] = .init(effort: effort)
        }
        if let tier {
            settings["\(model) ultrafast로 해줘:"] = .init(tier: tier)
            settings["speed: ultrafast, 모델: \(model),"] = .init(tier: tier)
        }
        var alternatives: [String: ReplaySetting] = [:]
        if kind == .hold, effortDrop != nil {
            alternatives["\(model) low로 해줘:"] = .init(effort: "low")
            alternatives["모델: \(model), 리즈닝: low, 해줘:"] = .init(effort: "low")
        }
        if kind == .hold, omitSpeed, model == "gpt-6.3-astra" {
            alternatives["\(model) fast로 해줘:"] = .init(tier: STI.fast)
            alternatives["speed: fast, 모델: \(model),"] = .init(tier: STI.fast)
        }
        let candidatePaths = reachable
        func works(_ command: String, _ setting: ReplaySetting) -> Bool {
            candidatePaths.contains { path in
                exampleBinds(resend(source, text: command + " " + ledger.remaining, tile: path.tile, marked: path.marked),
                             model: model, settings: setting,
                             retaining: .init(effort: command == base ? effort : nil, tier: tier), language: row.language)
            }
        }
        let qualified = settings.filter { $0.key != base && works($0.key, $0.value) }
        let firstWays = qualified.isEmpty ? (works(base, .init()) ? [base] : []) : Array(qualified.keys)
        let secondWays = alternatives.filter { works($0.key, $0.value) }
        let count = firstWays.isEmpty ? 0 : (secondWays.isEmpty ? 1 : 2)
        check(runs.count == count && (runs.first.map(firstWays.contains) ?? firstWays.isEmpty) &&
                  (runs.count < 2 || secondWays[runs[1]] != nil), label + " exact-body RUN, fallback or no verified RUN")
        settings.merge(alternatives) { current, _ in current }
        if !runs.isEmpty {
            check(ledger.dropped.allSatisfy { sentence.contains("“" + $0 + "”") } &&
                  (drops.isEmpty ? !sentence.contains("부분만 빼 줘") : sentence.contains("부분만 빼 줘")) &&
                  sentence.contains("괄호 안의 문장만") && (!amendment || sentence.contains("새 요청으로")),
                  label + " exact authorized spans and fresh request copy")
        }
        var cursor = sentence.startIndex
        var paths = defaultPaths
        for example in runs {
            guard let expected = settings[example],
                  let quote = sentence.range(of: "「" + example + "」", range: cursor..<sentence.endIndex) else {
                check(false, label + " unexpected RUN syntax"); continue
            }
            if let scopes = scopedPaths(sentence[cursor..<quote.lowerBound], provider: provider) { paths = scopes }
            cursor = quote.upperBound
            let ownerPaths = paths.filter { $0.tile != "auto" || $0.marked }
            check(!ownerPaths.isEmpty && ownerPaths.allSatisfy { permits.contains($0.label) }, label + " RUN scope")
            if example == base, effort != nil || tier != nil {
                check(sentence.contains("필요하면 따로 지정"), label + " base fallback names the unencoded setting")
            }
            for path in paths {
                let sent = resend(source, text: example + " " + ledger.remaining, tile: path.tile, marked: path.marked)
                // A plain prefix can leave a supported setting in the retained
                // text. It may not create a different one. Encoded settings
                // have a single expected value even on the full resend.
                assertRun(sent, model: model, effort: expected.effort, tier: expected.tier, language: row.language,
                          label: label + " full RUN / " + path.label,
                          retainedEffort: example == base ? effort : nil, retainedTier: expected.tier == nil ? tier : nil)
            }
        }

        let backtick = "`" + name + "`"
        let original: String
        switch row.kind {
        case "B-N1", "C-N1", "D-N3", "D-N4", "D-N5": original = name + "로"
        case "K-N1": original = backtick + "로"
        case "K-M4": original = "model: " + model
        case "S1-N1", "S1-N2", "S1-N4":
            original = model == "gpt-6.3-astra" ? "gpt 6.3 astra" : model == "gpt-6.2-sol" ? "gpt 6.2 sol" :
                model == "claude-fable-5-2" ? "fable 5.2" : "haiku 5.5"
        default: original = name
        }
        let talk = spans(text, dropping: [original], label: label)
        let send = talk.kept.joined(separator: backtick)
        var mentionPaths: [ReplayPath] = []
        for path in [ReplayPath(tile: tile)] + autoScopes + defaultPaths where !mentionPaths.contains(path) {
            mentionPaths.append(path)
        }
        let canMention = mentionPaths.allSatisfy {
            exampleBinds(resend(source, text: send, tile: $0.tile, marked: $0.marked), model: nil, language: row.language)
        }
        check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == (canMention ? [backtick] : []),
              label + " exact-body mention or no verified mention")
        if canMention {
            check(sentence.contains("“" + original + "” 부분만 「" + backtick + "」"), label + " exact mention edit")
            assertMention(source, text: send, paths: mentionPaths, language: row.language, label: label)
        }

        let correction = "그게 아니라 \(model) 모델로 " + (effort.map { "리즈닝 \($0)로 " } ?? "") + "해줘"
        let canCorrect = kind == .hold && amendment && own && speedWord == nil && effortDrop == nil
        let correctionPaths = [tile, "auto"]
        let nextText = ExecutionSteering.continuation(original: source.request, correction: correction)
        let corrected = canCorrect && (noCarryHead || correctionPaths.allSatisfy {
            exampleBinds(resend(source, text: nextText, tile: $0), model: model,
                         settings: .init(effort: effort), language: row.language)
        })
        check(corrections == (corrected ? [correction] : []), label + " full-envelope next correction or no verified correction")
        if corrected {
            for path in correctionPaths {
                assertRun(resend(source, text: nextText, tile: path), model: model, effort: effort, tier: nil,
                          language: row.language, label: label + " full correction / " + path)
            }
        }
    }

    let plain: Set<String> = ["A-N1", "A-M1", "B-M1", "C-M1", "F-M1", "G-M1", "K-M2", "K-M3", "CR3-M1", "CR3-M3",
                              "CR3-M8", "C-N2", "E-N11", "E-M1", "FW1-N1", "CR3-M9"]
    let bound: Set<String> = ["G-N1", "K-N1", "K-M4", "S1-N2"]
    var cells = 0
    for row in grid {
        let paths = ["codex", "claude", "amendment-codex", "amendment-auto"] + (row.provider == "claude" ? ["amendment-claude"] : [])
        for path in paths {
            cells += 1
            let amendment = path.hasPrefix("amendment-")
            let tile = path.replacingOccurrences(of: "amendment-", with: "")
            let text = amendment ? ExecutionSteering.continuation(original: row.text, correction: row.correction) : row.text
            let fixture = make(text, tile: tile)
            let reading = B.v1Reading(fixture.value, outputLanguage: "auto")
            check(OS1ReplyLanguage.sentenceIsKorean(for: text, outputLanguage: "auto") == row.korean,
                      "8t \(row.id) / \(path) dump reply language")
            let admitted = tile == "auto" || tile == row.provider
            let label = "8t \(row.id) / \(path)"
            let kind = row.kind
            if plain.contains(kind) || (kind == "S1-N4" && row.provider == "claude") {
                guard let output = catalog(fixture.value, label) else { continue }
                check(reading.exact == .none && reading.intent.modelFamily == nil && reading.intent.exactModel == nil &&
                          reading.intent.effort == nil && fixture.speed.tier == nil && output.serviceTier == nil && nonlocal(output).count > 1, label + " plain")
                if kind == "CR3-M8", path == "amendment-codex" {
                    check(B.amendmentLawScope(fixture.value), label + " blank original law check")
                }
            } else if kind == "E-N10" {
                check(fixture.speed.refusal == .ultraFastAfterModel && fixture.speed.tier == nil, label + " T3")
                do {
                    _ = try B.build(fixture.value)
                    check(false, label + " T3 must refuse")
                } catch B.Failure.serviceTierUnresolved { check(true, label + " T3 refused") }
                catch { unexpected(error, label + " T3") }
                if path == "amendment-codex" { check(B.amendmentLawScope(fixture.value), label + " blank original law check") }
            } else if kind == "CR3-M6" {
                guard let output = catalog(fixture.value, label) else { continue }
                let models = nonlocal(output)
                check(reading.intent.modelFamily == "sol" &&
                          (tile == "claude" ? models.isEmpty : models == ["gpt-6.1-sol"]), label + " other model from the spaces twin")
            } else if kind == "NEG-C1" {
                if amendment {
                    if case .unresolved = reading.exact { check(true, label + " unchanged original refusal") }
                    else { check(false, label + " original refusal must stand") }
                } else {
                    check(reading.exact == .none && reading.intent.modelFamily == RoutingIntent.parse(row.text).modelFamily,
                              label + " unchanged family and no held pin")
                }
            } else if bound.contains(kind) || ["E-N3", "E-N6"].contains(kind) || (["D-N3", "D-N4", "D-N5"].contains(kind) && !admitted) {
                check(reading.exact == (admitted ? .exact(row.model) : .outOfScope(row.model)), label + " exact/scope")
                if !admitted {
                    do {
                        _ = try B.build(fixture.value)
                        check(false, label + " expected explicit constraint refusal")
                    } catch B.Failure.explicitConstraintUnavailable(let model) {
                        check(model == row.model, label + " wrong provider kind kept")
                    } catch { unexpected(error, label + " provider refusal") }
                    let message = B.explicitConstraintMessage(fixture.value, model: row.model, outputLanguage: "auto")
                    exampleChecks(message, row: row, source: fixture.value, label: label, amendment: amendment, kind: .wrongTile)
                } else if ["E-N3", "E-N6"].contains(kind), row.model != "gpt-6.2-sol" {
                    do {
                        _ = try B.build(fixture.value)
                        check(false, label + " expected speed refusal")
                    } catch B.Failure.serviceTierUnavailable(let message) {
                        let target = tile == "claude" ? "Claude" : row.model
                        let prefix: String
                        if row.provider == "claude" {
                            prefix = "Fast·Ultrafast는 Codex 모델에서만 쓸 수 있어. \(target)에서는 쓸 수 없어서 아무 모델도 실행하지 않았어."
                        } else {
                            prefix = "\(row.model)에는 Ultrafast가 없어서 아무 모델도 실행하지 않았어. Ultrafast를 쓸 수 있는 모델: " +
                                "gpt-6-astra, gpt-6.1-sol, gpt-6.2-astra, gpt-6.2-sol."
                        }
                        check(message.hasPrefix(prefix + " "), label + " exact old E-N3/E-N6 speed prefix")
                        exampleChecks(message, row: row, source: fixture.value, label: label, amendment: amendment, kind: .speedRefusal)
                    } catch { unexpected(error, label + " speed refusal") }
                } else {
                    guard let output = catalog(fixture.value, label) else { continue }
                    check(nonlocal(output) == [row.model] &&
                              (kind != "E-N3" && kind != "E-N6" || output.serviceTier == "ultrafast"), label + " model set")
                }
            } else {
                guard case .refused(let sentence) = reading.exact else {
                    check(false, label + " expected held-name sentence")
                    continue
                }
                check(reading.intent == RoutingIntent() &&
                          (!(kind == "E-N1" || kind == "S1-N4") || fixture.speed.tier == "ultrafast"),
                          label + " refusal kind and first-send speed")
                exampleChecks(sentence, row: row, source: fixture.value, label: label, amendment: amendment, kind: .hold)
            }
        }
        if ["E-N1", "S1-N4", "E-M1", "E-N10"].contains(row.kind) {
            let auto = make(row.text, tile: "auto", marked: true)
            let expected = row.kind == "E-N1" || (row.kind == "S1-N4" && row.provider == "codex") ? "ultrafast" : nil
            check(auto.speed.tier == expected &&
                      (row.kind != "E-N10" || auto.speed.refusal == .ultraFastAfterModel), "8t \(row.id) / marked Auto speed")
            if row.kind == "E-M1" || (row.kind == "S1-N4" && row.provider == "claude") {
                guard let output = catalog(auto.value, "8t \(row.id) / marked Auto plain") else { continue }
                check(output.serviceTier == nil && output.intentV2?.exactModel == nil && output.intentV2?.modelFamily == nil,
                          "8t \(row.id) / marked Auto plain")
            }
        }
    }

    for model in held {
        let provider = model.hasPrefix("gpt-") ? "codex" : "claude"
        let paths = ["codex", "claude", "amendment-auto", "amendment-codex"] + (provider == "claude" ? ["amendment-claude"] : [])
        let neutralCorrection = "그게 아니라 결과는 표로 정리해줘"
        for path in paths {
            let tile = path.replacingOccurrences(of: "amendment-", with: "")
            let amendment = path.hasPrefix("amendment-")
            func read(_ text: String) -> CorrectionReading.Reading {
                let request = amendment ? ExecutionSteering.continuation(original: text, correction: neutralCorrection) : text
                return B.v1Reading(make(request, tile: tile).value, outputLanguage: "ko")
            }
            for (id, text) in [
                ("strict-noun", "\(model) high 점수가 왜 낮게 나왔는지 표로 정리해줘"),
                ("strict-header-position", "표에서 \(model) high, 열 이름만 정리해줘"),
                ("file-nightly", "nightly-\(model).log에서 에러 줄만 뽑아줘"),
                ("file-codex", "codex-\(model).md 요약해줘"),
                ("file-runs", "runs/\(model).json 비교해줘"),
            ] {
                let reading = read(text)
                check(reading.exact == .none && reading.intent.modelFamily == nil, "8t \(id) / \(model) / \(path)")
            }
            let fastNoun = read("\(model) fast 배수 칸을 요금표에 추가해줘")
            // The noun after Fast closes neither a route in v2 nor an R1.4 setting.
            check(fastNoun.exact == .none && fastNoun.intent == RoutingIntent(),
                  "8t fast-noun / \(model) / \(path) plain")
            for tail in ["로그에서 타임아웃만 찾아줘", "로직 설명해줘"] {
                let pin = read("`\(model)` \(tail)")
                let kind: String
                switch pin.exact {
                case .none: kind = "none"
                case .unresolved: kind = "unresolved"
                case .refused: kind = "refused"
                case .exact: kind = "exact"
                case .outOfScope: kind = "out_of_scope"
                }
                print("  8t backtick guard \(model) / \(path) / \(tail.hasPrefix("로그") ? "log" : "logic") : \(kind)")
            }
        }
        let auto = make("이번엔 \(model) fast로 이 표 정리해줘", tile: "auto", marked: true)
        // S1 removal retains the particle on the model, so this particular
        // request is outside the declared class: v2 binds the speed-free text.
        let speedFree = "이번엔 \(model)로 이 표 정리해줘"
        let autoRoute = RoutingIntent.parseV2(speedFree, knownModelIDs: auto.known)
        check(auto.speed.intentText == speedFree && auto.speed.tier == STI.fast && auto.speed.refusal == nil &&
                  autoRoute.valid && autoRoute.state == "resolved" && autoRoute.exactModel == model,
                  "8t L25a front-word bind/Fast control / \(model) / marked Auto")
        let original = "비교표에서 \(model) 응답 칸을 찾아줘"
        let mentionCorrection = "그게 아니라 \(model) 설정의 이름을 표에 넣어줘"
        let continuation = ExecutionSteering.continuation(original: original, correction: mentionCorrection)
        for tile in ["auto", "codex", "claude"] {
            let correctionInput = make(continuation, tile: tile)
            let correction = B.v1Reading(correctionInput.value, outputLanguage: "ko")
            let sixB = ModelCorrection.readCorrection(mentionCorrection, knownModelIDs: correctionInput.known, outputLanguage: "ko")
            guard case .refused(let sentence) = sixB else {
                check(false, "8t later mention / \(model) / \(tile) must keep 6b refusal")
                continue
            }
            if tile == "auto" || tile == provider {
                check(correction.exact == .refused(sentence), "8t later mention / \(model) / \(tile) unchanged 6b refusal")
            } else {
                // 6d T7-D4 wraps a one-id, other-provider correction refusal.
                let current = tile == "codex" ? "Codex" : "Claude"
                let asked = provider == "codex" ? "Codex" : "Claude"
                let stay = tile == "codex" ? "코덱스" : "클로드"
                let expected = "이 작업은 \(current)에서 실행하도록 정해져 있는데 고쳐 말한 문장에 '\(model)'이(가) 있어서 " +
                    "\(asked)의 \(model) 모델로 바꾸라는 말인지 확실하지 않아서 아무것도 실행하지 않았어. " +
                    "\(current)에서 실행하려면 '그게 아니라 \(stay)로 해줘'처럼, \(model) 모델을 쓰려면 제공자를 " +
                    "\(asked)나 Auto로 고른 뒤 '그게 아니라 \(model) 모델로 해줘'처럼 보내 줘."
                check(correction.exact == .refused(expected) && correction.intent == RoutingIntent(),
                      "8t later mention / \(model) / \(tile) unchanged 6d item-4 refusal")
            }
        }
        let olderText = "어젯밤 배치 결과에서 \(model) 응답이 비어 있는 행만 모아줘"
        var older = make(ExecutionSteering.continuation(original: olderText, correction: neutralCorrection), tile: provider).value
        older.correctionCheck = [neutralCorrection: .yes]
        let answer = B.v1Reading(older, outputLanguage: "ko")
        check(answer.exact == .none && answer.intent.modelFamily == nil, "8t olderConstraint / \(model) no phantom family")
    }

    for model in held {
        for (id, text, tier) in [
            ("E-N2", model + " fast 이 빌드 로그 요약해줘", STI.fast),
            ("E-N8", model + " ultrafast: summarize the deploy log", STI.ultrafast),
        ] {
            for tile in ["codex", "claude", "auto"] {
                let row = make(text, tile: tile, marked: tile == "auto")
                check(row.speed.tier == tier && row.speed.refusal == nil, "8t L23 \(id) / \(model) / \(tile) preserves tier")
            }
        }
    }

    // L25a replacement: Fast directly follows a held id, but stripping it
    // leaves the same neutral mention as 62s-E-M1. Today's S1 accepts via
    // the unblanked Sol family; the changed reader must not do so.
    let replacementID = "gpt-6.2-sol"
    let replacement = "릴리스 노트에 \(replacementID) fast 미지원이라고 한 줄 넣어줘"
    let replacementFree = "릴리스 노트에 \(replacementID) 미지원이라고 한 줄 넣어줘"
    let replacementAuto = make(replacement, tile: "auto", marked: true)
    let oldV2 = RoutingIntent.parseV2Explained(replacementFree, knownModelIDs: replacementAuto.known)
    check(oldV2.intent.state == "resolved" && oldV2.reason == nil &&
              oldV2.intent.exactModel == nil && oldV2.intent.modelFamily == nil &&
              RoutingIntent.parse(replacementFree).modelFamily == "sol" && STI.lexemes(replacement) == [.fastWord],
              "8t L25a replacement: v2 neither binds nor holds; old S1 legacy branch admits Fast")
    check(!STI.modelBinds(replacementFree, knownModelIDs: replacementAuto.known) &&
              replacementAuto.speed.tier == nil && replacementAuto.speed.refusal == nil &&
              replacementAuto.speed.intentText == replacement,
              "8t L25a replacement / marked Auto: no tier")
    if let output = catalog(replacementAuto.value, "8t L25a replacement / marked Auto") {
        check(output.serviceTier == nil && output.intentV2?.exactModel == nil && output.intentV2?.modelFamily == nil &&
                  nonlocal(output).count > 1, "8t L25a replacement / marked Auto: plain catalog")
    }

    // L23: the unclosed quote stops v2; Sol and Luna cancel in the
    // installed legacy coupling. Blanking Sol alone would expose Luna.
    let cancellationLabel = "8t WR5 L23 two-family cancellation"
    let luna = "gpt-6-luna"
    let cancellationFast = "Index \(replacementID) fast and \"\(luna) in the sample inventory."
    let cancellationFree = "Index \(replacementID) and \"\(luna) in the sample inventory."
    let cancellation = make(cancellationFast, tile: "codex", variant: luna)
    let cancellationV2 = RoutingIntent.parseV2Explained(cancellationFree, knownModelIDs: cancellation.known)
    let cancellationLegacy = RoutingIntent.parse(cancellationFree)
    let withoutHeld = cancellationFree.replacingOccurrences(of: replacementID, with: String(repeating: " ", count: replacementID.utf16.count))
    let withoutLuna = cancellationFree.replacingOccurrences(of: luna, with: String(repeating: " ", count: luna.utf16.count))
    check(cancellation.known.contains(luna) && cancellationV2.reason == .quoted &&
              cancellationV2.intent.exactModel == nil && cancellationV2.intent.modelFamily == nil &&
              cancellationLegacy.exactModel == nil && cancellationLegacy.modelFamily == nil &&
              RoutingIntent.parse(withoutHeld).modelFamily == "luna" && RoutingIntent.parse(withoutLuna).modelFamily == "sol",
          cancellationLabel + " installed coupling is false but blank exposes Luna")
    check(!STI.modelBinds(cancellationFree, knownModelIDs: cancellation.known) &&
              cancellation.speed.tier == nil && cancellation.speed.refusal == nil &&
              cancellation.speed.intentText == cancellationFast,
          cancellationLabel + " no tier or rewrite")

    // Cases (2) and (3), with fixture-only native offers for the D rows.
    for (kind, supplied) in [("D-N3", "ultracode"), ("D-N4", "minimal")] {
        guard let row = grid.first(where: { $0.id == "62s-" + kind }) else {
            check(false, "8t R4 fixture row not present")
            continue
        }
        let fixture = make(row.text, tile: "codex", extra: supplied)
        let reading = B.v1Reading(fixture.value, outputLanguage: "ko")
        if kind == "D-N3" {
            check(reading.exact == .exact(row.model) && reading.intent.effort == supplied, "8t R4 case 2 adopts v2-only offered effort")
        } else if case .refused(let sentence) = reading.exact {
            check(sentence.contains("low") && sentence.contains("minimal"),
                      "8t R4 case 3 both readings were offered, do not choose")
            let expected = [
                (command: "\(row.model) low로 해줘:", path: ReplayPath(tile: "codex"), effort: "low"),
                (command: "모델: \(row.model), 리즈닝: minimal, 해줘:", path: ReplayPath(tile: "auto", marked: true), effort: "minimal"),
            ]
            let ledger = spans(row.text, dropping: ["reasoning: minimal. "], label: "8t R4 case 3")
            check(commandQuotes(sentence) == expected.map(\.command) &&
                  sentence.contains("v2가 켜진 Auto 타일에서 「" + expected[1].command) &&
                  sentence.contains("“reasoning: minimal. ” 부분만 빼 줘."),
                  "8t R4 case 3: fixed Low on Codex and Minimal on marked Auto with exact drop")
            let first = sentence.components(separatedBy: "「" + expected[0].command + "」")[0]
            check((scopedPaths(first[...], provider: "codex") ?? [ReplayPath(tile: "codex")]) == [expected[0].path],
                  "8t R4 case 3: Low stays on Codex")
            for plan in expected {
                let sent = resend(fixture.value, text: plan.command + " " + ledger.remaining,
                                  tile: plan.path.tile, marked: plan.path.marked)
                assertRun(sent, model: row.model, effort: plan.effort, tier: nil, language: "ko",
                          label: "8t R4 case 3 / " + plan.path.label)
            }
            let mention = "`" + row.model + "`"
            let talk = spans(row.text, dropping: [row.model + "로"], label: "8t R4 case 3")
            let marked = resend(fixture.value, text: talk.kept.joined(separator: mention), tile: "auto", marked: true)
            check(sentQuotes(sentence).allSatisfy { !$0.hasPrefix("`") } &&
                  marked.routingIntentPolicyVersion != nil &&
                  RoutingIntent.parseV2(marked.intentText ?? marked.request, knownModelIDs: fixture.known).effort == "minimal",
                  "8t R4 case 3: no mention because marked replay still reads Minimal")
        } else {
            check(false, "8t R4 case 3 must refuse the two offered readings")
        }
    }

    for (provider, model, text) in [("codex", "gpt-6.1-sol", "gpt-6.1-sol 울트라코드로 이 함수 정리해줘"),
                                    ("claude", "claude-opus-5-5", "claude-opus-5-5 minimal로 이 표 정리해줘")] {
        let fixture = make(text, tile: provider)
        let raw = RoutingIntent.parse(text)
        let read = B.v1Reading(fixture.value, outputLanguage: "ko")
        // R4 scope mutants must also face registered exact settings in the same D-word forms.
        let word = provider == "codex" ? "ultracode" : "minimal"
        let d = "model: " + model + ", reasoning: " + word + ", go over the cache settings."
        let other = make(d, tile: provider).value
        let exact = B.v1Reading(other, outputLanguage: "en")
        // Net-off already binds the Opus tuple; the legacy effort for it is Low.
        let headKept = provider == "claude"
            ? read.exact == .exact(model) && read.intent == RoutingIntent(effort: "low", exactModel: model)
            : read.exact == .none && read.intent == raw
        check(headKept, "8t non-held head control / \(model)")
        check(exact.exact == .exact(model) && exact.intent.effort == RoutingIntent.parse(d).effort,
                  "8t non-held R4 exact scope / \(model)")
    }

    // B4/S2: two otherwise overlapping suffix tokens, a known-suffix control,
    // and UTF-16 coordinates after an astral and a lowercasing expansion.
    let sol = "gpt-6.2-sol"
    let fable = "claude-fable-5-2"
    let work = "Summarize the checksum table."
    let workKO = "이 모듈 구조 요약해줘"
    let codex = "codex"
    let wr17MixedLabel = "8t WR17 L41(a) mixed ordinary and suffix spans"
    let wr17MixedMiddle = "이라는 표기가 붙은 `"
    let wr17MixedBody = sol + wr17MixedMiddle + sol + "-sample.tsv`의 열 제목만 알려 줘."
    let wr17MixedInput = make(wr17MixedBody, tile: codex).value
    let wr17MixedSpans = B.stage8tHeldSpans(wr17MixedInput)
    let wr17Ordinary = NSRange(location: 0, length: sol.utf16.count)
    let wr17Suffix = NSRange(location: (sol + wr17MixedMiddle).utf16.count, length: sol.utf16.count)
    check(wr17MixedSpans.allSatisfy { $0.model == sol } &&
          Set(wr17MixedSpans.filter { !$0.suffixForm }.map(\.range)) == Set([wr17Ordinary]) &&
          Set(wr17MixedSpans.filter(\.suffixForm).map(\.range)) == Set([wr17Suffix]),
          wr17MixedLabel + " typed UTF-16 coordinates")
    let wr17MixedRead = B.v1Reading(wr17MixedInput, outputLanguage: "ko")
    check(wr17MixedRead.exact == .none && wr17MixedRead.intent == RoutingIntent() &&
          wr17MixedInput.serviceTierReading == nil && wr17MixedInput.serviceTierRefusal == nil,
          wr17MixedLabel + " composed request stays plain")

    for prefix in ["", "🧪 İ "] {
        let repeated = "\(prefix)\(sol).md-\(sol).md 파일의 열을 비교해줘"
        let fixture = make(repeated, tile: codex)
        let result = B.v1Reading(fixture.value)
        guard let output = catalog(fixture.value, "8t repeated-suffix / UTF-16 blank") else { continue }
        check(result.exact == .none && result.intent.modelFamily == nil && nonlocal(output).count > 1,
                  "8t repeated-suffix / UTF-16 blank")
    }
    let suffix = sol + ".md"
    let suffixText = "Use " + suffix + " for this: " + work
    let knownSuffix = make(suffixText, tile: codex, variant: suffix)
    assertRun(knownSuffix.value, model: suffix, effort: nil, tier: nil, language: "en", label: "8t registered .md suffix stays exact")
    let mentionSuffixText = suffix + " 파일의 열을 비교해줘"
    let knownMention = resend(knownSuffix.value, text: mentionSuffixText, tile: codex)
    let unknownMention = make(mentionSuffixText, tile: codex).value
    let knownRead = B.v1Reading(knownMention), unknownRead = B.v1Reading(unknownMention)
    check(knownRead.exact == .none && knownRead.intent == RoutingIntent() &&
              unknownRead.exact == .none && unknownRead.intent == RoutingIntent(),
              "8t registered and unregistered .md comparison stays plain")
    // The comparison above suppresses the legacy family for either spelling.
    // This second witness keeps the known-token exclusion observable: raw
    // legacy reads the family from the product prefix, without an exact pin.
    let suffixWitness = "Keep \(suffix) in the index."
    let knownWitness = B.v1Reading(resend(knownSuffix.value, text: suffixWitness, tile: codex))
    let unknownWitness = B.v1Reading(make(suffixWitness, tile: codex).value)
    check(knownWitness.exact == .none && knownWitness.intent == RoutingIntent(modelFamily: "sol") &&
              unknownWitness.exact == .none && unknownWitness.intent == RoutingIntent(),
          "8t registered .md preserves legacy family; unregistered .md is blanked")

    // B5: the correction reader drops fenced data; the legacy gate still
    // reads that middle segment as before. Only the older original is maskable.
    let middle = "Keep this line in the table:\n```\n\(sol)\n```"
    let once = ExecutionSteering.continuation(original: work, correction: middle)
    for (latest, effortOnly) in [("Keep the table headings.", false), ("Actually, reasoning: high, and keep the headings.", true)] {
        let request = ExecutionSteering.continuation(original: once, correction: latest)
        let fixture = make(request, tile: codex)
        check(RoutingIntent.parse(middle).modelFamily == "sol" &&
                  CorrectionCheck.readsNothing(middle, knownModelIDs: fixture.known) &&
                  (effortOnly ? CorrectionCheck.effortReading(latest, knownModelIDs: fixture.known)
                              : CorrectionCheck.readsNothing(latest, knownModelIDs: fixture.known)),
                  "8t middle 6c fixture activates the intended gate")
        var yes = fixture.value
        yes.correctionCheck = [latest: .yes]
        let expected = effortOnly ? CorrectionCheck.effortRefusal(korean: false, codex: true)
                                  : CorrectionCheck.refusal(korean: false, codex: true)
        check(B.v1Reading(yes, outputLanguage: "en").exact == .refused(expected), "8t middle correction stays visible to 6c")
    }

    // B8: a newer effort supersedes both old readings but never bypasses R4.
    for original in ["Use \(fable) for this: reasoning: ultracode, " + work,
                     "\(fable) 모델로 이 문단 요약해줘"] {
        for (effort, offered) in [("ultra", false), ("high", true)] {
            let correction = "Actually, reasoning: " + effort
            let request = ExecutionSteering.continuation(original: original, correction: correction)
            let fixture = make(request, tile: "claude")
            check(ModelCorrection.readCorrection(correction, knownModelIDs: fixture.known) == .none &&
                      RoutingIntent.parse(correction).effort == effort,
                      "8t latest correction supplies only an effort")
            let reading = B.v1Reading(fixture.value, outputLanguage: "en")
            if offered {
                assertRun(fixture.value, model: fable, effort: "high", tier: nil, language: "en",
                              label: "8t offered newer level replaces old readings")
            } else if case .refused(let sentence) = reading.exact {
                check(sentence.contains("'ultra' reasoning") && reading.intent == RoutingIntent(),
                          "8t unoffered newer level refuses")
            } else {
                check(false, "8t latest effort did not pass R4")
            }
        }
    }

    // R2.2 and R3a scratch-mutant killers with an observed catalog, not just a reader value.
    let blankOriginal = grid.first { $0.id == "62s-A-M1" }!.text
    let blankText = ExecutionSteering.continuation(original: blankOriginal, correction: "결과는 표에 넣어줘")
    let blankInput = make(blankText, tile: codex).value
    check(RoutingIntent.parse(blankText).modelFamily == "sol", "8t blank fallback fixture has an unblanked envelope leak")
    if let blankCatalog = catalog(blankInput, "8t blank fallback") {
        check(B.v1Reading(blankInput).intent.modelFamily == nil && blankCatalog.intent.modelFamily == nil && nonlocal(blankCatalog).count > 1,
              "8t blank fallback returns without consulting the unblanked envelope")
    }
    let speedPlain = make("릴리스 노트에 \(sol) ultrafast 미지원이라고 한 줄 넣어줘", tile: "auto", marked: true)
    if let plainCatalog = catalog(speedPlain.value, "8t marked Auto blanked speed fallback") {
        check(speedPlain.speed.tier == nil && plainCatalog.serviceTier == nil, "8t marked Auto blanked speed fallback")
    }

    // B2/S2: a registered variant may be retried as that variant; an
    // unregistered spelling is never offered as a RUN. Keep the full head.
    let caseSuffix = sol + "[1M]"
    for listing in [nil as String?, caseSuffix.lowercased()] {
        let head = caseSuffix + "으로"
        let original = head + " " + workKO
        let fixture = make(original, tile: codex, variant: listing)
        let label = "8t bracket same-inventory / listed=\(listing != nil)"
        let command = listing == nil ? "\(sol)로 해줘:" : "모델: \(caseSuffix), 해줘:"
        let notice = listing == nil ? " \(caseSuffix)은 여기서 쓸 수 없어서 기본 모델은 \(sol)야." : ""
        let mention = "`" + caseSuffix + "`"
        let expected = "\(head) 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어." + notice +
            " \(listing == nil ? sol + "로" : head) 실행하려면 맨 앞에 「\(command)」를 붙여 다시 보내 줘." +
            " 맨 앞에 붙이는 예문은 괄호 안의 문장만 복사해 줘." +
            " \(caseSuffix) 이야기만 하려면 “\(head)” 부분만 「\(mention)」으로 바꿔 보내 줘."
        check(B.v1Reading(fixture.value, outputLanguage: "ko").exact == .refused(expected), label + " fixed ways and spelling")
        let ledger = spans(original, dropping: [], label: label)
        assertRun(resend(fixture.value, text: command + " " + ledger.remaining, tile: codex),
                  model: listing ?? sol, effort: nil, tier: nil, language: "ko", label: label + " full RUN")
        let talk = spans(original, dropping: [head], label: label)
        assertMention(fixture.value, text: talk.kept.joined(separator: mention),
                      paths: [ReplayPath(tile: codex)] + autoScopes, language: "ko", label: label)
    }

    // Restore both Standard controls. The isolated old positive remains
    // distinct from the full send, where the retained "standard: <work>"
    // can itself be a config pair even without a second config field.
    for variant in [nil as String?, caseSuffix.lowercased()] {
        let model = variant ?? sol
        let label = "8t WR4 Standard / " + model
        let original = "이제, \(model) standard: " + workKO
        let fixture = make(original, tile: codex, variant: variant)
        let prefix = "speed: standard, 모델: \(model),"
        let base = variant == nil ? "\(model)로 해줘:" : "모델: \(model), 해줘:"
        let ledger = spans(original, dropping: [], label: label)
        let ownPath = ReplayPath(tile: codex)
        assertRun(resend(fixture.value, text: prefix + " " + workKO, tile: codex), model: model, effort: nil,
                  tier: STI.standard, language: "ko", label: label + " original isolated Standard positive")
        guard case .refused(let sentence) = B.v1Reading(fixture.value, outputLanguage: "ko").exact else {
            check(false, label + " Standard first-send hold"); continue
        }
        let qualifiedSend = resend(fixture.value, text: prefix + " " + ledger.remaining, tile: codex)
        check(qualifiedSend.serviceTierReading == nil, label + " retained colon head masks isolated Standard")
        check(commandQuotes(sentence) == [base], label + " fixed Standard fallback")
        let quote = sentence.range(of: "「" + base + "」")
        let scope = quote.flatMap { scopedPaths(sentence[..<$0.lowerBound], provider: codex) } ?? [ownPath]
        check(fixture.speed.tier == nil && scope == [ownPath] && !sentence.contains("Standard"),
              label + " Codex scope and no unread Standard in the advice")
        assertRun(resend(fixture.value, text: base + " " + ledger.remaining, tile: ownPath.tile),
                  model: model, effort: nil, tier: nil, language: "ko", label: label + " exact-body Standard fallback replay")
    }

    // L26a: an isolated Standard prefix works, but the very same prefix
    // ahead of this request is masked by the retained unquoted config pair.
    // The ordinary direct lead still reads with the entire body. The bare
    // head holds, but its unread Standard is not carried into the advice.
    let standardText = "\(sol) standard: Summarize the checksum table; retries=7."
    let standard = make(standardText, tile: codex)
    let standardLedger = spans(standardText, dropping: [], label: "8t L26 Standard config")
    let standardPrefix = "speed: standard, model: \(sol),"
    assertRun(resend(standard.value, text: standardPrefix, tile: codex), model: sol, effort: nil, tier: "default",
              language: "en", label: "8t L26 Standard prefix-alone control")
    check(resend(standard.value, text: standardPrefix + " " + standardLedger.remaining, tile: codex).serviceTierReading == nil,
          "8t L26 retained config masks the same Standard prefix")
    if case .refused(let sentence) = B.v1Reading(standard.value, outputLanguage: "en").exact {
        let fallback = "Use \(sol) for this:"
        check(standard.speed.tier == nil && commandQuotes(sentence) == [fallback] &&
              sentence.contains("send it again starting with") &&
              !sentence.contains("Standard") && !sentence.contains("Remove only"),
              "8t L26 do not invent Standard over retained config")
        assertRun(resend(standard.value, text: fallback + " " + standardLedger.remaining, tile: codex),
                  model: sol, effort: nil, tier: nil, language: "en", label: "8t L26 full Standard base fallback")
    } else { check(false, "8t L26 Standard witness first-send hold") }

    // L26b: the review's unchanged Claude held-High case. The exact same
    // signed inventory and failed primary pin are carried into the full retry.
    if let row = grid.first(where: { $0.id == "f52-FW1-N2" }) {
        var source = make(row.text, tile: "claude").value
        source.claudePinsUnverified = "fixture primary Claude pin failed"
        source.providerProbesDeferred = false
        let label = "8t L26 f52-FW1-N2 failed primary pin"
        let ledger = spans(row.text, dropping: [], label: label)
        if case .refused(let sentence) = B.v1Reading(source, outputLanguage: row.language).exact,
           let command = commandQuotes(sentence).first {
            check(["\(row.model) high로 해줘:", "모델: \(row.model), 리즈닝: high, 해줘:"].contains(command) &&
                  !sentence.contains("v2가 켜진 Auto") && !sentence.contains("부분만 빼 줘"), label + " verified own-tile High RUN")
            let sent = resend(source, text: command + " " + ledger.remaining, tile: "claude")
            do {
                _ = try B.build(sent)
                check(false, label + " expected availability refusal")
            } catch B.Failure.claudePinsUnverified {
                check(true, label + " recorded availability refusal")
            } catch { unexpected(error, label) }
        } else { check(false, label + " missing verified RUN") }
    } else { check(false, "8t L26 failed-pin fixture source missing") }

    // L26c: observe the actual v1 scanner and split entry points. The
    // rejected prefilter witness still goes through the original 6d reader.
    let unrelated = "Review section 6.3 and compare it with the quoted label “astra” in the table."
    let amendmentTail = "Actually, put the result in a table"
    let unrelatedThread = make(ExecutionSteering.continuation(original: "speed: standard, " + unrelated,
                                                               correction: amendmentTail), tile: codex)
    let noHeldOps = B.stage8tReaderOperations(unrelatedThread.value)
    check(unrelatedThread.value.intentText != nil && noHeldOps.heldRegexScans == 0 &&
          noHeldOps.continuationSplits == 1 && noHeldOps.boundaryProjections == 0, "8t L26 unrelated quote/version operation count")

    let exposed = make("Review the label 6.3 `annotation` astra in the table.", tile: codex)
    let exposedOps = B.stage8tReaderOperations(exposed.value)
    check(exposedOps.heldRegexScans == 1 && exposedOps.continuationSplits == 0 &&
          exposedOps.boundaryProjections == 0, "8t L26 mask-exposed name operation count")

    // Positive control for re-splitting: the speed-free original and raw
    // original are distinct, and both admit the mask-exposed spelling.
    let exposedThread = make(ExecutionSteering.continuation(original: "speed: standard, " + exposed.value.request,
                                                             correction: amendmentTail), tile: codex)
    let threadOps = B.stage8tReaderOperations(exposedThread.value)
    check(exposedThread.value.intentText != nil && threadOps.heldRegexScans == 2 &&
          threadOps.continuationSplits == 1 && threadOps.boundaryProjections == 1, "8t L26 positive continuation uses one split")

    // No tier rewrite: the named-tile 6d branch receives the very same
    // envelope. This counter covers the builder only; the separate source pin
    // bans direct re-splits in CorrectionReading (the provider walk is outside it).
    let unchangedThreadText = ExecutionSteering.continuation(original: "Now, \(sol) high: " + work,
                                                              correction: "Keep the headings.")
    let unchangedThread = make(unchangedThreadText, tile: codex)
    let unchangedOps = B.stage8tReaderOperations(unchangedThread.value)
    if case .refused = B.v1Reading(unchangedThread.value, outputLanguage: "en").exact {
        check(true, "8t WR4 named tile unchanged envelope / held first send")
    } else { check(false, "8t WR4 named tile unchanged envelope / held first send") }
    check(unchangedThread.speed.intentText == unchangedThreadText && unchangedThread.value.intentText == nil &&
              unchangedThread.speed.tier == nil && !ExecutionSteering.isTaskReplacement("Keep the headings.") &&
              unchangedOps.continuationSplits == 1 && unchangedOps.boundaryProjections == 0,
          "8t WR4 named tile unchanged envelope / builder split")

    // A consumed latest correction cannot use the unchanged-suffix shortcut.
    let speedEditLabel = "8t WR6 changed correction / raw delimiter split"
    let speedOriginal = "Now, \(sol) high: Order the sample tiles by width."
    let speedThread = make(ExecutionSteering.continuation(original: speedOriginal, correction: "Speed: fast"), tile: codex)
    let speedOps = B.stage8tReaderOperations(speedThread.value)
    check(speedThread.speed.tier == STI.fast &&
              speedThread.value.intentText == ExecutionSteering.continuation(original: speedOriginal, correction: "") &&
              speedOps.continuationSplits == 2 && speedOps.boundaryProjections == 1, speedEditLabel)
    do {
        _ = try B.build(speedThread.value)
        check(false, speedEditLabel + " expected legacy hold")
    } catch B.Failure.intentUnresolved {
        check(true, speedEditLabel + " production hold")
    } catch { unexpected(error, speedEditLabel) }

    // Restore the bilingual R5 snapshots with their original path and
    // inventory distinctions. The refusal stem is literal; the expected
    // suffix is a fixed send ledger checked independently on the whole body.
    let headKO = grid.first { $0.id == "62s-B-N1" }!.text
    let headEN = "Now, \(sol) high: " + work
    let highEN = "Use \(sol) for this: reasoning: high,"
    let baseEN = "Use \(sol) for this:"
    let baseKO = "\(sol)로 해줘:"
    let lowKO = "\(sol) low로 해줘:"
    let minimalAssignment = "모델: \(sol), 리즈닝: minimal, 해줘:"
    let r4KO = "\(sol)로, reasoning: ultracode. " + workKO
    let r4EN = "Use \(sol) for this: reasoning: ultracode, " + work
    let conflictKO = "\(sol)로, reasoning: minimal. " + workKO
    let conflictEN = "Use \(sol) for this: reasoning: minimal, " + work
    let koFollowup = "결과는 표에 넣어줘"
    let enFollowup = "Keep the headings."

    struct SnapshotRun {
        let prefix: String
        let settings: ReplaySetting
        let paths: [ReplayPath]
    }

    func fixedRun(_ prefix: String, on paths: [ReplayPath], effort: String? = nil, tier: String? = nil) -> SnapshotRun {
        SnapshotRun(prefix: prefix, settings: .init(effort: effort, tier: tier), paths: paths)
    }

    func replaySnapshotRuns(_ runs: [SnapshotRun], sentence: String, source: B.Input, ledger: ReplaySpans,
                            defaultPaths: [ReplayPath], language: String, label: String, retaining: ReplaySetting = .init(),
                            phase: ((String) -> Void)? = nil, model: String = "gpt-6.2-sol",
                            provider: String = "codex") {
        var after = sentence.startIndex
        var paths = defaultPaths
        for run in runs {
            if let range = sentence.range(of: "「" + run.prefix + "」", range: after..<sentence.endIndex) {
                if let named = scopedPaths(sentence[after..<range.lowerBound], provider: provider) { paths = named }
                after = range.upperBound
                check(Set(paths.map(\.label)) == Set(run.paths.map(\.label)), label + " RUN scope")
            } else { check(false, label + " missing planned RUN") }
            for path in run.paths {
                phase?("preparing full resend")
                assertRun(resend(source, text: run.prefix + " " + ledger.remaining, tile: path.tile, marked: path.marked),
                          model: model, effort: run.settings.effort, tier: run.settings.tier, language: language,
                          label: label + " full RUN / " + path.label,
                          retainedEffort: retaining.effort, retainedTier: retaining.tier, phase: phase)
            }
        }
    }

    let codexPath = ReplayPath(tile: codex)
    let claudePath = ReplayPath(tile: "claude")
    let crossPaths = autoScopes + [codexPath]
    let codexBase = fixedRun(baseKO, on: [codexPath])
    let englishBase = fixedRun(baseEN, on: [codexPath])
    let codexLow = fixedRun(lowKO, on: [codexPath], effort: "low")
    let markedMinimal = fixedRun(minimalAssignment, on: [autoScopes[1]], effort: "minimal")
    // B6: a tier present in a profile can still be blocked by either inventory.
    let rejectedTierText = grid.first { $0.id == "62s-E-N1" }!.text
    let rejectedTierDrop = " ultrafast"
    let offeredFast = fixedRun("\(sol) fast로 해줘:", on: [codexPath], tier: STI.fast)
    for byPlan in [true, false] {
        let label = "8t WR7 B6 rejected tier / " + (byPlan ? "plan" : "advertisement")
        var source = make(rejectedTierText, tile: codex).value
        if byPlan { source.codexQuota?.plan = ProviderPlan(key: "codex:plus", source: "fixture") }
        else { source.codexServiceTiers = [sol: [STI.fast]] }
        let ledger = spans(rejectedTierText, dropping: [rejectedTierDrop], label: label)
        let expected = [codexBase, offeredFast]
        let refusal: String
        if case .refused(let sentence) = B.v1Reading(source, outputLanguage: "ko").exact {
            refusal = sentence
        } else {
            check(false, label + " first-send hold")
            refusal = ""
        }
        let stem = byPlan
            ? "지금 Codex 요금제(codex:plus)에서는 \(sol)의 Ultrafast를 쓸 수 없어서 아무 모델도 실행하지 않았어."
            : "Codex가 지금 \(sol)에 Ultrafast를 제공하지 않아서 아무 모델도 실행하지 않았어."
        check(refusal.hasPrefix(stem + " \(sol)의 속도: Fast.") &&
                  commandQuotes(refusal) == [codexBase.prefix, offeredFast.prefix] &&
                  !sentQuotes(refusal).contains(where: { $0.contains(" ultrafast로") }) &&
                  refusal.contains("다시 보내는 내용에서 “\(rejectedTierDrop)” 부분만 빼 줘."),
              label + " fixed base/Fast commands and exact removal")
        replaySnapshotRuns(expected, sentence: refusal, source: source, ledger: ledger,
                           defaultPaths: [codexPath], language: "ko", label: label)
    }

    // L24/L32: an unregistered ID has no RUN, but its edited mention must be plain.
    for (language, original) in [("ko", "이제, \(sol) high: " + workKO),
                                 ("en", "Now, \(sol) high: " + work)] {
        let ko = language == "ko"
        let label = "8t WR7 unregistered held ID / " + language
        var source = make(original, tile: codex).value
        source.profiles.removeAll { $0.model == sol }
        source.codexModels.removeAll { $0.slug == sol }
        source.codexNativeIDs?.removeAll { $0 == sol }
        let named = "`" + sol + "`"
        let stem = ko ? "\(sol)은 여기서 쓸 수 없어서 아무 모델도 실행하지 않았어."
                      : "\(sol) is not available here, so no model was run."
        let mention = ko
            ? " \(sol) 이야기만 하려면 “\(sol)” 부분만 「\(named)」으로 바꿔 보내 줘."
            : " To talk about \(sol) without running it, replace only “\(sol)” with 「\(named)」 and send it again."
        check(B.v1Reading(source, outputLanguage: language).exact == .refused(stem + mention),
              label + " fixed unavailable copy and only the mention way")
        let paths = [codexPath] + autoScopes
        let talk = spans(original, dropping: [sol], label: label).kept.joined(separator: named)
        assertMention(source, text: talk, paths: paths, language: language, label: label)
        let unavailableRuns = ko ? [baseKO, "\(sol) high로 해줘:", "모델: \(sol), 리즈닝: high, 해줘:"]
                                 : [baseEN, highEN]
        for command in unavailableRuns {
            for path in paths {
                let sent = resend(source, text: command + " " + original, tile: path.tile, marked: path.marked)
                let v1 = B.v1Reading(sent, outputLanguage: language)
                let v2 = RoutingIntent.parseV2(sent.intentText ?? sent.request, knownModelIDs: Set(sent.profiles.map(\.model)))
                check(path.marked ? sent.routingIntentPolicyVersion != nil && v2.exactModel != sol
                                  : v1.exact != .exact(sol) && v1.intent.exactModel != sol,
                      label + " composed base/High cannot bind / " + path.label)
            }
        }
    }

    // Explicit per-row outcomes, including unadvertised ways. These are
    // expectations for the exact full body, never results of a reader probe.
    let snapshots: [(id: String, language: String, original: String, tile: String, correction: String?,
                     runs: [SnapshotRun], nextCorrection: Bool, mention: Bool)] = [
        ("a", "ko", headKO, codex, nil, [codexBase], false, true),
        ("a", "en", headEN, codex, nil, [fixedRun(highEN, on: [codexPath], effort: "high")], false, true),
        ("a-other", "ko", headKO, "claude", nil, [fixedRun(baseKO, on: crossPaths)], false, true),
        ("a-other", "en", headEN, "claude", nil, [fixedRun(highEN, on: crossPaths, effort: "high")], false, true),
        ("amend-own", "ko", headKO, codex, koFollowup, [codexBase], true, true),
        ("amend-own", "en", headEN, codex, enFollowup, [fixedRun(highEN, on: [codexPath], effort: "high")], true, true),
        ("amend-auto", "ko", headKO, "auto", koFollowup, [fixedRun(baseKO, on: autoScopes)], false, true),
        ("amend-auto", "en", headEN, "auto", enFollowup, [fixedRun(highEN, on: autoScopes, effort: "high")], false, true),
        ("amend-other", "ko", headKO, "claude", koFollowup, [fixedRun(baseKO, on: crossPaths)], false, true),
        ("amend-other", "en", headEN, "claude", enFollowup, [fixedRun(highEN, on: crossPaths, effort: "high")], false, true),
        ("b1-effort", "ko", r4KO, codex, nil, [codexBase, codexLow], false, false),
        ("b1-effort", "en", r4EN, codex, nil, [englishBase], false, false),
        ("b2", "ko", conflictKO, codex, nil, [codexLow, markedMinimal], false, false),
        ("b2", "en", conflictEN, codex, nil, [englishBase], false, false),
    ]
    for row in snapshots {
        let ko = row.language == "ko", amendment = row.correction != nil
        let b1 = row.id == "b1-effort", b2 = row.id == "b2"
        let request = row.correction.map { ExecutionSteering.continuation(original: row.original, correction: $0) } ?? row.original
        let source = make(request, tile: row.tile, extra: b2 ? "minimal" : nil).value
        let body = row.correction.map { row.original + "\n\n" + $0 } ?? row.original
        let label = "8t WR4 R5 snapshot / \(row.id) / \(row.language)"
        guard case .refused(let sentence) = B.v1Reading(source, outputLanguage: row.language).exact else {
            check(false, label + " refusal"); continue
        }
        let prefix: String
        if b1 {
            prefix = ko ? "\(sol)에는 리즈닝 'ultracode'가 없어서 아무 모델도 실행하지 않았어. \(sol)의 리즈닝: low, medium, high, xhigh, max, ultra."
                        : "\(sol) has no 'ultracode' reasoning, so no model was run. Reasoning on \(sol): low, medium, high, xhigh, max, ultra."
        } else if b2 {
            prefix = ko ? "\(sol)에 리즈닝 'low'와 'minimal'이 다르게 읽혀 아무 모델도 실행하지 않았어."
                        : "The request reads as both 'low' and 'minimal' reasoning for \(sol). Neither was chosen, so no model was run."
        } else if row.tile == "claude" {
            prefix = ko ? "\(sol)은 Codex 모델이라 이 Claude 타일에서는 아무것도 실행하지 않았어."
                        : "\(sol) is a Codex model, so nothing was run on this Claude tile."
        } else if ko {
            prefix = (amendment ? "처음 요청의 " : "") + "\(sol)로 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어."
        } else {
            prefix = (amendment ? "In the original request, it" : "It") + " is not clear whether \(sol) should run this request, so nothing was run."
        }
        check(sentence.hasPrefix(prefix), label + " refusal wording")
        let drop = b1 ? (ko ? "reasoning: ultracode. " : "reasoning: ultracode, ")
                     : b2 ? (ko ? "reasoning: minimal. " : "reasoning: minimal, ") : nil
        let ledger = spans(body, dropping: drop.map { [$0] } ?? [], label: label)
        let defaults = row.tile == "claude" ? crossPaths : row.tile == "auto" ? autoScopes : [codexPath]
        let retained = ReplaySetting(effort: ko || b1 || b2 ? nil : "high")
        let correction = ko ? "그게 아니라 \(sol) 모델로 해줘" : "Actually, use \(sol) at high"
        check(commandQuotes(sentence) == (row.nextCorrection ? [correction] : []) + row.runs.map(\.prefix),
              label + " fixed RUN and correction ways")
        check((drop.map { sentence.contains("“" + $0 + "”") } ?? !sentence.contains(ko ? "부분만 빼 줘" : "Remove only")) &&
                  (!amendment || sentence.contains(ko ? "새 요청으로" : "a new request")),
              label + " exact edit and resend wording")
        replaySnapshotRuns(row.runs, sentence: sentence, source: source, ledger: ledger, defaultPaths: defaults,
                           language: row.language, label: label, retaining: retained)
        if row.nextCorrection {
            let next = ExecutionSteering.continuation(original: request, correction: correction)
            for tile in [codex, "auto"] {
                assertRun(resend(source, text: next, tile: tile), model: sol, effort: retained.effort, tier: nil,
                          language: row.language, label: label + " full correction / " + tile)
            }
        }
        let mention = "`" + sol + "`"
        let mentionSpan = ko ? sol + "로" : (b1 || b2 ? baseEN : sol)
        let talk = spans(body, dropping: [mentionSpan], label: label).kept.joined(separator: mention)
        let paths = row.tile == "claude" ? crossPaths + [claudePath] : defaults + autoScopes.filter { !defaults.contains($0) }
        check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == (row.mention ? [mention] : []) &&
                  (!row.mention || sentence.contains("“" + mentionSpan + "”")), label + " fixed mention way")
        if row.mention {
            assertMention(source, text: talk, paths: paths, language: row.language, label: label)
        } else {
            // The instructed mention edit would leave the effort assignment.
            let marked = resend(source, text: talk, tile: "auto", marked: true)
            let markedReading = RoutingIntent.parseV2(marked.intentText ?? marked.request, knownModelIDs: Set(marked.profiles.map(\.model)))
            check(marked.routingIntentPolicyVersion != nil &&
                      markedReading.effort == (b1 ? "ultracode" : "minimal"),
                  label + " no mention: marked replay still reads the retained effort")
        }
    }

    // The fixture-only Minimal offer must survive the edited full body on
    // marked Auto. An isolated success cannot substitute for either full RUN.
    let b1Minimal = make(r4KO, tile: codex, extra: "minimal").value
    let minimalLabel = "8t WR4 b1 Minimal"
    assertRun(resend(b1Minimal, text: baseKO + " " + workKO, tile: codex), model: sol, effort: nil, tier: nil,
              language: "ko", label: minimalLabel + " isolated base")
    assertRun(resend(b1Minimal, text: minimalAssignment + " " + workKO, tile: "auto", marked: true),
              model: sol, effort: "minimal", tier: nil, language: "ko", label: minimalLabel + " isolated marked alternative")
    let minimalLedger = spans(r4KO, dropping: ["reasoning: ultracode. "], label: minimalLabel)
    if case .refused(let sentence) = B.v1Reading(b1Minimal, outputLanguage: "ko").exact {
        let expected = [codexBase, markedMinimal]
        check(commandQuotes(sentence) == expected.map(\.prefix) && sentence.contains("“reasoning: ultracode. ”"),
              minimalLabel + " fixed Codex base and marked Minimal")
        replaySnapshotRuns(expected, sentence: sentence, source: b1Minimal, ledger: minimalLedger,
                           defaultPaths: [codexPath], language: "ko", label: minimalLabel)
    } else { check(false, minimalLabel + " refusal") }

    // Even with the fixture-only offer, an unread HEAD word does not supply
    // a level. Keep the tile and amendment inputs and replay the fixed ways.
    for amendment in [false, true] {
        let original = "이제, \(sol) ultracode: " + workKO
        let correction = "결과는 표에 넣어줘"
        let text = amendment ? ExecutionSteering.continuation(original: original, correction: correction) : original
        let fixture = make(text, tile: codex, extra: "ultracode")
        let label = "8t L24 offered Ultracode / " + (amendment ? "amendment" : "tile")
        guard case .refused(let sentence) = B.v1Reading(fixture.value, outputLanguage: "ko").exact else {
            check(false, label + " first-send hold"); continue
        }
        let ledger = spans(amendment ? original + "\n\n" + correction : original, dropping: [], label: label)
        let next = "그게 아니라 \(sol) 모델로 해줘"
        check(RoutingIntent.parse(original).effort == nil &&
                  commandQuotes(sentence) == (amendment ? [next, baseKO] : [baseKO]) &&
                  !sentence.contains("'ultracode'") && !sentence.contains("부분만 빼 줘") &&
                  (!amendment || sentence.contains("새 요청으로")), label + " fixed nil-effort RUN and correction")
        replaySnapshotRuns([codexBase], sentence: sentence, source: fixture.value, ledger: ledger, defaultPaths: [codexPath],
                           language: "ko", label: label)
        if amendment {
            for tile in [codex, "auto"] {
                assertRun(resend(fixture.value, text: ExecutionSteering.continuation(original: text, correction: next), tile: tile),
                          model: sol, effort: nil, tier: nil, language: "ko", label: label + " full correction / " + tile)
            }
        }
    }

    for (language, original) in [("ko", "이제, \(sol) ultrafast: " + workKO), ("en", "Now, \(sol) ultrafast: " + work)] {
        let label = "8t WR4 b1 speed snapshot / " + language
        let ko = language == "ko"
        let fixture = make(original, tile: codex)
        var source = fixture.value
        source.codexQuota?.plan = ProviderPlan(key: "codex:plus", source: "fixture")
        let reading = B.v1Reading(source, outputLanguage: language)
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " refusal"); continue
        }
        let prefix = ko ? "\(sol)로 실행하라는 말인지 확실하지 않아서 아무것도 실행하지 않았어."
                        : "It is not clear whether \(sol) should run this request, so nothing was run."
        let mention = "`" + sol + "`"
        check(fixture.speed.tier == nil && fixture.speed.refusal == nil && fixture.speed.intentText == original &&
                  source.serviceTierReading == nil && reading.intent == RoutingIntent() &&
                  sentence.hasPrefix(prefix) && commandQuotes(sentence).isEmpty && sentQuotes(sentence) == [mention] &&
                  sentence.contains("“\(sol)”") &&
                  !sentence.contains("Ultrafast") && !sentence.contains(ko ? "부분만 빼 줘" : "Remove only"),
              label + " real unread tier; only the exact mention edit")
        let talk = spans(original, dropping: [sol], label: label)
        assertMention(source, text: talk.kept.joined(separator: mention), paths: [codexPath] + autoScopes,
                      language: language, label: label)
        // A base prefix would make the still-present S1 word bind, so neither
        // fresh destination verifies the original nil-tier setting.
        for path in [codexPath, autoScopes[1]] {
            let sent = resend(source, text: (ko ? baseKO : baseEN) + " " + original, tile: path.tile, marked: path.marked)
            check((!path.marked || sent.routingIntentPolicyVersion != nil) &&
                  sent.serviceTierReading == STI.ultrafast && sent.serviceTierRefusal == nil,
                  label + " unchanged base resend introduces Ultrafast / " + path.label)
        }
    }

    // Separate renderer control: inject a denied tier, never in the
    // original TierReader -> v1 snapshots above.
    for (language, original) in [("ko", "이제, \(sol) ultrafast: 나무 구슬을 크기순으로 놓아줘."),
                                 ("en", "Now, \(sol) ultrafast: Arrange the wooden beads by size.")] {
        let label = "8t WR12 B1 injected denial control / " + language
        let ko = language == "ko"
        var source = make(original, tile: codex).value
        source.serviceTierReading = STI.ultrafast
        source.codexQuota?.plan = ProviderPlan(key: "codex:plus", source: "fixture")
        guard case .refused(let sentence) = B.v1Reading(source, outputLanguage: language).exact else {
            check(false, label + " refusal"); continue
        }
        let prefix = ko ? "지금 Codex 요금제(codex:plus)에서는 \(sol)의 Ultrafast를 쓸 수 없어서 아무 모델도 실행하지 않았어. \(sol)의 속도: Fast."
                        : "The current Codex plan (codex:plus) does not include Ultrafast for \(sol), so no model was run. Speed on \(sol): Fast."
        let ledger = spans(original, dropping: [" ultrafast"], label: label)
        let expected = ko ? [codexBase, fixedRun("\(sol) fast로 해줘:", on: [codexPath], tier: STI.fast)] : [englishBase]
        check(sentence.hasPrefix(prefix) && commandQuotes(sentence) == expected.map(\.prefix) &&
                  sentence.contains("“ ultrafast”"), label + " exact drop and fixed offered tiers")
        replaySnapshotRuns(expected, sentence: sentence, source: source, ledger: ledger, defaultPaths: [codexPath],
                           language: language, label: label)
    }

    // L24/L32(a): an exact directive and a quoted work label share an
    // ID, not a displayed span. Resend the ledger's one edit on all paths.
    let duplicateIDLabel = "8t WR5 L24 unique directive with duplicate ID"
    let directive = "Use \(sol) for this:"
    let quotedID = "`" + sol + "`"
    let duplicateIDText = directive + " Place the tile labeled " + quotedID + " beside the sample diagram."
    let duplicateID = make(duplicateIDText, tile: "claude").value
    do {
        _ = try B.build(duplicateID)
        check(false, duplicateIDLabel + " expected wrong-tile refusal")
    } catch B.Failure.explicitConstraintUnavailable(let model) {
        check(model == sol, duplicateIDLabel + " wrong-tile refusal preserved")
    } catch { unexpected(error, duplicateIDLabel) }
    let duplicateIDCopy = B.explicitConstraintMessage(duplicateID, model: sol, outputLanguage: "en")
    check(sentQuotes(duplicateIDCopy).filter { $0.hasPrefix("`") } == [quotedID] &&
              duplicateIDCopy.contains("replace only “" + directive + "” with 「" + quotedID + "」"),
          duplicateIDLabel + " displays the uniquely locatable edit")
    let duplicateIDEdit = spans(duplicateIDText, dropping: [directive], label: duplicateIDLabel)
    assertMention(duplicateID, text: duplicateIDEdit.kept.joined(separator: quotedID),
                  paths: [claudePath, codexPath] + autoScopes, language: "en", label: duplicateIDLabel)

    let repeatedSpanLabel = "8t WR5 L24 repeated displayed span"
    let repeatedSpan = make(directive + " Stack the blank cards.\n" + directive + " Sort the blue cards.", tile: "claude").value
    let repeatedSpanCopy = B.explicitConstraintMessage(repeatedSpan, model: sol, outputLanguage: "en")
    check(!sentQuotes(repeatedSpanCopy).contains(quotedID), repeatedSpanLabel + " suppresses ambiguous edit")

    let aliasLabel = "8t WR6 spelled head beside quoted ID"
    let alias = "6.2 sol"
    let aliasText = "Now, " + alias + " high: Stack the cards marked " + quotedID + " behind the divider."
    let aliasInput = make(aliasText, tile: codex).value
    if case .refused(let sentence) = B.v1Reading(aliasInput, outputLanguage: "en").exact {
        check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == [quotedID] &&
                  sentence.contains("replace only “" + alias + "” with 「" + quotedID + "」 and send it again."),
              aliasLabel + " exact displayed edit")
    } else { check(false, aliasLabel + " expected strict High hold") }
    let aliasEdit = spans(aliasText, dropping: [alias], label: aliasLabel)
    assertMention(aliasInput, text: aliasEdit.kept.joined(separator: quotedID),
                  paths: [codexPath] + autoScopes, language: "en", label: aliasLabel)

    // A raw alias span must survive normalization before or after it.
    let nfcAlias = "6.2 Sol"
    let rawOpener = "이제".decomposedStringWithCanonicalMapping
    let nfcAliasRows = [
        (language: "en", lane: "after", text: "Now, \(nfcAlias) high: Put the cafe\u{0301} label next to \(quotedID)."),
        (language: "ko", lane: "before", text: "\(rawOpener), \(nfcAlias) high: 견본 이름표 \(quotedID) 옆에 색종이를 놓아줘."),
    ]
    for row in nfcAliasRows {
        let label = "8t WR7 raw alias NFC / " + row.lane
        let source = make(row.text, tile: codex).value
        let expectedEdit = row.language == "ko"
            ? "“\(nfcAlias)” 부분만 「\(quotedID)」으로 바꿔 보내 줘."
            : "replace only “\(nfcAlias)” with 「\(quotedID)」 and send it again."
        check(row.text.utf16.count > row.text.precomposedStringWithCanonicalMapping.utf16.count,
              label + " normalization changes raw length")
        if case .refused(let sentence) = B.v1Reading(source, outputLanguage: row.language).exact {
            check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == [quotedID] && sentence.contains(expectedEdit),
                  label + " unique raw edit")
        } else { check(false, label + " first-send High hold") }
        let edit = spans(row.text, dropping: [nfcAlias], label: label)
        assertMention(source, text: edit.kept.joined(separator: quotedID), paths: [codexPath] + autoScopes,
                      language: row.language, label: label)
    }

    for language in ["ko", "en"] {
        let ko = language == "ko"
        let tileOut = make(ko ? "\(sol)로 해줘: " + workKO : "Use \(sol) for this: " + work, tile: "claude").value
        let oldScopeKO = "\(sol)은(는) 이 작업의 제공자(Claude)에서 실행할 수 없는 모델이라 아무 모델도 실행하지 않았어. 그 모델로 실행하려면 그 제공자를 고르거나 Auto로 다시 보내 줘."
        let oldScopeEN = "\(sol) cannot run on this task's provider (Claude), so no model was run. To run that model, choose its provider or send the request again in Auto."
        let scopeCopy = B.explicitConstraintMessage(tileOut, model: sol, outputLanguage: language)
        let exactLabel = "8t full held explicit R1.9 snapshot / " + language
        let command = ko ? baseKO : baseEN
        let named = "`" + sol + "`"
        let tail = ko
            ? " \(sol)로 실행하려면 Auto나 Codex 타일에서 새 요청으로 맨 앞에 「\(command)」를 붙여 보내 줘. 맨 앞에 붙이는 예문은 괄호 안의 문장만 복사해 줘. \(sol) 이야기만 하려면 “\(command)” 부분만 「\(named)」으로 바꿔 보내 줘."
            : " To run it on \(sol), send it on Auto or the Codex tile as a new request starting with 「\(command)」. Copy the prefix without its display brackets. To talk about \(sol) without running it, replace only “\(command)” with 「\(named)」 and send it again."
        check(scopeCopy == (ko ? oldScopeKO : oldScopeEN) + tail, exactLabel)
        replaySnapshotRuns([fixedRun(command, on: crossPaths)], sentence: scopeCopy, source: tileOut,
                           ledger: spans(tileOut.request, dropping: [], label: exactLabel), defaultPaths: crossPaths,
                           language: language, label: exactLabel)
        let mentionEdit = spans(tileOut.request, dropping: [command], label: exactLabel)
        assertMention(tileOut, text: mentionEdit.kept.joined(separator: named), paths: [claudePath] + crossPaths,
                      language: language, label: exactLabel)

        let nonheld = "gpt-6.1-sol"
        let oldScope = (ko ? oldScopeKO : oldScopeEN).replacingOccurrences(of: sol, with: nonheld)
        let nc = make(ko ? "\(nonheld)로 해줘: " + workKO : "Use \(nonheld) for this: " + work, tile: "claude").value
        check(B.explicitConstraintMessage(nc, model: nonheld, outputLanguage: language) == oldScope,
                  "8t full non-held explicit snapshot / " + language)

        // Exact held: only the unsupported tier may be dropped; the old
        // model/High assignments and the work are kept on the instructed send.
        let head = ko ? "\(sol) high로 해줘:" : highEN
        let modelSetting = ko ? "모델: \(sol)" : "model: \(sol)"
        let setting = modelSetting + (ko ? ", 리즈닝: high, " : ", reasoning: high, ")
        let drop = "speed: ultrafast, "
        let effortText = drop + setting + (ko ? workKO : work)
        let ledger = spans(effortText, dropping: [drop], label: "8t R1.9 speed")
        var speedInput = make(effortText, tile: codex).value
        speedInput.codexQuota?.plan = ProviderPlan(key: "codex:plus", source: "fixture")
        do {
            _ = try B.build(speedInput)
            check(false, "8t held speed fixture did not refuse")
        } catch B.Failure.serviceTierUnavailable(let message) {
            let prefix = ko ? "지금 Codex 요금제(codex:plus)에서는 \(sol)의 Ultrafast를 쓸 수 없어서 아무 모델도 실행하지 않았어."
                            : "The current Codex plan (codex:plus) does not include Ultrafast for \(sol), so no model was run."
            let run = ko ? " \(sol)로 실행하려면 맨 앞에 「\(head)」를 붙여 보내 줘. 맨 앞에 붙이는 예문은 괄호 안의 문장만 복사해 줘."
                         : " To run it on \(sol), send it starting with 「\(head)」. Copy the prefix without its display brackets."
            let remove = ko ? " 다시 보내는 내용에서 “\(drop)” 부분만 빼 줘."
                            : " Remove only “\(drop)” from the resent text."
            let offered = ko ? " \(sol)의 속도: Fast." : " Speed on \(sol): Fast."
            // Check the entire message; a later instruction could otherwise undo this edit.
            check(message == prefix + run + remove + offered, "8t WR24 B24-1 full speed refusal / " + language)
            let mentionEdit = spans(effortText, dropping: [modelSetting], label: "8t WR24 B24-1 mention")
            let mention = resend(speedInput, text: mentionEdit.kept.joined(separator: "`" + sol + "`"), tile: codex)
            check(mention.serviceTierReading == STI.ultrafast && mention.serviceTierRefusal == nil,
                  "8t WR24 B24-1 mention still reads the refused speed / " + language)
            check(commandQuotes(message) == [head], "8t held speed R1.9 fixed High syntax; no base fallback")
            replaySnapshotRuns([fixedRun(head, on: [codexPath], effort: "high")], sentence: message, source: speedInput,
                               ledger: ledger, defaultPaths: [codexPath], language: language, label: "8t R1.9 full speed resend")
        } catch { unexpected(error, "8t held speed R1.9 / " + language) }

        var nonheldSpeed = make(ko ? "\(nonheld)로 해줘: " + workKO : "Use \(nonheld) for this: " + work, tile: codex).value
        nonheldSpeed.serviceTierReading = "ultrafast"
        nonheldSpeed.codexQuota?.plan = speedInput.codexQuota?.plan
        do {
            _ = try B.build(nonheldSpeed)
            check(false, "8t non-held speed fixture did not refuse")
        } catch B.Failure.serviceTierUnavailable(let message) {
            let oldSpeed = ko ? "지금 Codex 요금제(codex:plus)에서는 \(nonheld)의 Ultrafast를 쓸 수 없어서 아무 모델도 실행하지 않았어."
                              : "The current Codex plan (codex:plus) does not include Ultrafast for \(nonheld), so no model was run."
            check(message == oldSpeed, "8t full non-held speed snapshot / " + language)
        } catch { unexpected(error, "8t full non-held speed snapshot / " + language) }
    }

    // B6 combined state: require the High head on the named destinations.
    // The retained Fast axis is nil-or-Fast (L32c), not a second instruction.
    let combinedLabel = "8t WR7 B6 combined High/Fast"
    let combinedWork = workKO
    let combinedText = "패스트 모드로, 모델: \(sol), 리즈닝: high, " + combinedWork
    let combined = make(combinedText, tile: "claude").value
    let combinedMessage = B.explicitConstraintMessage(combined, model: sol, outputLanguage: "ko")
    let combinedLedger = spans(combinedText, dropping: [], label: combinedLabel)
    let combinedHead = "\(sol) high로 해줘:"
    let combinedRun = fixedRun(combinedHead, on: crossPaths, effort: "high")
    check(combined.serviceTierReading == STI.fast &&
              B.v1Reading(combined, outputLanguage: "ko").exact == .outOfScope(sol),
          combinedLabel + " first-send wrong tile with Fast")
    check(commandQuotes(combinedMessage) == [combinedHead] &&
              combinedMessage.contains("Auto나 Codex 타일에서 새 요청으로 맨 앞에 「\(combinedHead)」") &&
              combinedMessage.contains("속도 Fast는 필요하면 따로 지정해 줘.") &&
              !combinedMessage.contains("부분만 빼 줘"), combinedLabel + " fixed High RUN and separate Fast")
    replaySnapshotRuns([combinedRun], sentence: combinedMessage, source: combined, ledger: combinedLedger,
                       defaultPaths: crossPaths, language: "ko", label: combinedLabel, retaining: .init(tier: STI.fast))
    // Keep the old independent encoding controls, not a send of the optional note.
    assertRun(resend(combined, text: combinedHead + " " + combinedWork, tile: codex),
              model: sol, effort: "high", tier: nil, language: "ko", label: combinedLabel + " isolated High")
    assertRun(resend(combined, text: "패스트 모드로, " + combinedHead + " " + combinedWork, tile: codex),
              model: sol, effort: "high", tier: STI.fast, language: "ko", label: combinedLabel + " explicit Fast control")

    // The original input shape supplies Fast in the field, not in the words.
    let fieldLabel = "8t WR8 B6 combined High/Fast / tier field"
    let fieldModel = "model: \(sol)"
    let fieldTask = ", reasoning: high, 종이 리본을 길이순으로 놓아줘."
    let fieldText = fieldModel + fieldTask
    var fieldOnly = make(fieldText, tile: "claude").value
    check(fieldOnly.intentText == nil && fieldOnly.serviceTierReading == nil && fieldOnly.serviceTierRefusal == nil,
          fieldLabel + " no lexical tier or speed rewrite")
    fieldOnly.serviceTierReading = STI.fast
    check(B.v1Reading(fieldOnly, outputLanguage: "ko").exact == .outOfScope(sol),
          fieldLabel + " first-send wrong tile")
    let fieldMessage = B.explicitConstraintMessage(fieldOnly, model: sol, outputLanguage: "ko")
    check(fieldMessage.hasPrefix("\(sol)은(는) 이 작업의 제공자(Claude)에서 실행할 수 없는 모델이라 아무 모델도 실행하지 않았어.") &&
              sentQuotes(fieldMessage) == [combinedHead] &&
              fieldMessage.contains("Auto나 Codex 타일에서 새 요청으로 맨 앞에 「\(combinedHead)」") &&
              fieldMessage.contains("속도 Fast는 필요하면 따로 지정해 줘.") &&
              !fieldMessage.contains("부분만 빼 줘"), fieldLabel + " fixed High RUN and separate Fast")
    let fieldMention = resend(fieldOnly, text: "`\(sol)`" + fieldTask, tile: codex)
    check(B.v1Reading(fieldMention, outputLanguage: "ko").intent.effort == "high",
          fieldLabel + " mention edit still carries High")
    let fieldLedger = spans(fieldText, dropping: [], label: fieldLabel)
    replaySnapshotRuns([combinedRun], sentence: fieldMessage, source: fieldOnly, ledger: fieldLedger,
                       defaultPaths: crossPaths, language: "ko", label: fieldLabel, retaining: .init(tier: STI.fast))

    var claudeEarly = make("Use claude-opus-5-5 for this: " + work, tile: "claude").value
    claudeEarly.serviceTierReading = "priority"
    RoutingIntent.stage8cClearReadingMemo()
    let before = RoutingIntent.stage8cComputedReadings()
    do {
        _ = try B.build(claudeEarly)
        check(false, "8t non-held Claude early speed return did not refuse")
    } catch B.Failure.serviceTierUnavailable(let message) {
        check(message == "Fast and Ultrafast exist only for Codex models. They cannot run on Claude, so no model was run." &&
                  RoutingIntent.stage8cComputedReadings() == before,
                  "8t non-held Claude speed early return / full copy and no extra net read")
    } catch { unexpected(error, "8t non-held Claude speed early return") }

    for (id, text) in [
        ("c6a-A-N1", "gpt-6-astra 주간 재고 표를 날짜순으로 정렬해줘"),
        ("c6a-F-N1", "gpt-6-astra 써서 이 단위 테스트 고쳐줘"),
        ("c6a-E-N1", "gpt-6-astra fast 이 빌드 로그 요약해줘"),
    ] {
        let fixture = make(text, tile: "codex")
        let read = B.v1Reading(fixture.value, outputLanguage: "ko")
        check(read.exact == .none && read.intent == RoutingIntent.parse(fixture.speed.intentText), "8t \(id) legacy reader unchanged")
    }
    for (id, text) in [("none-F1", "아스트라로 이 정렬 비교 함수 다듬어줘"), ("r9-T1", "아스트라로 이 정규식이 무엇을 거르는지 설명해줘")] {
        let fixture = make(text, tile: "codex")
        let read = B.v1Reading(fixture.value, outputLanguage: "ko")
        let net = RoutingIntent.parseV2(fixture.speed.intentText, knownModelIDs: fixture.known)
        check(read.exact == .none && read.intent == RoutingIntent() &&
                  net.valid && net.state == "resolved" && net.exactModel == nil && net.modelFamily == "astra",
              "8t \(id) plain legacy / v2 family control")
    }
    // WR10: each panel witness uses fresh neutral work text. Expectations
    // below are fixed before reading the refusal, including body edits.
    let wr10Plain: [(String, String)] = [
        ("rule-1", "\(sol) priority 로딩이 느린 이유를 설명해줘"),
        ("rule-1 glued", "\(sol) standard로고의 색상 차이를 설명해줘"),
        ("rule-3 comma", "\(sol) standard, priority 가격 차이를 비교해줘"),
        ("rule-3 colon", "\(sol) standard: priority 요금표와 차이를 비교해줘"),
        ("tier-3", "\(sol) fast, 한 달 요금이 얼마야?"),
        ("tier-3 English speed question", "\(sol) fast: how much does a day pass cost?"),
        ("WR14 effort question", "\(sol) persistent: Is the legend visible?"),
    ]
    for (id, body) in wr10Plain {
        let label = "8t WR10 " + id
        let source = make(body, tile: codex).value
        let reading = B.v1Reading(source, outputLanguage: "ko")
        guard let output = catalog(source, label) else { continue }
        check(reading.exact == .none && reading.intent == RoutingIntent() &&
              source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              output.serviceTier == nil && nonlocal(output).count > 1, label + " plain without settings")
    }

    // L39 changes HEAD only. The inherited exact tuple still takes priority.
    for (label, body) in [
        ("8t WR10 tier-3 exact tuple variant", "\(sol) xhigh, 지원되나요?"),
        ("8t WR11 lead exact tuple inquiry", "\(sol) xhigh, is that option available?"),
    ] {
        let source = make(body, tile: codex).value
        assertRun(source, model: sol, effort: "xhigh", tier: nil, language: "en", label: label)
    }

    // L51: bind the model independently. The words after xhigh do not
    // close a tuple; the installed reader recognizes the decline while
    // net-off still reads the standalone xhigh, exercising the prose cap.
    let l51NegatedLabel = "8t L51 negated non-tuple remains capped"
    let l51NegatedBody = "model: \(sol)\n\(sol) xhigh is really not needed.\nSort the sample labels."
    let l51Negated = make(l51NegatedBody, tile: codex)
    let l51NegatedInstalled = STI.installedSpeedFreeText(l51NegatedBody, knownModelIDs: l51Negated.known, originalSegment: false)
    let l51NegatedRead = RoutingIntent.parseV2ExactIDs(l51NegatedInstalled, knownModelIDs: l51Negated.known)
    check(l51NegatedInstalled == l51Negated.speed.intentText && RoutingIntent.parse(l51NegatedInstalled).effort == nil &&
          l51NegatedRead.intent.valid && l51NegatedRead.intent.state == "resolved" && l51NegatedRead.intent.exactModel == sol &&
          l51NegatedRead.intent.effort == "xhigh", l51NegatedLabel + " legacy/net-off split")
    assertRun(l51Negated.value, model: sol, effort: nil, tier: nil, language: "en", label: l51NegatedLabel)

    // The tuple exemption restores V to R4; it does not bypass case 1.
    let l51UnsupportedLabel = "8t L51 unoffered tuple refuses before catalog admission"
    let l51Haiku = "claude-haiku-5-5"
    let l51UnsupportedBody = "\(l51Haiku) ultra, is that level available?"
    let l51Unsupported = make(l51UnsupportedBody, tile: "claude")
    let l51UnsupportedRead = RoutingIntent.parseV2ExactIDs(l51Unsupported.speed.intentText, knownModelIDs: l51Unsupported.known)
    check(RoutingIntent.parse(l51UnsupportedBody).effort == nil &&
          l51UnsupportedRead.intent.state == "resolved" && l51UnsupportedRead.intent.exactModel == l51Haiku &&
          l51UnsupportedRead.intent.effort == "ultra" && !B.offeredEfforts(l51Haiku, l51Unsupported.value).contains("ultra"),
          l51UnsupportedLabel + " unoffered net-off effort only")
    let l51Refusal = B.v1Reading(l51Unsupported.value, outputLanguage: "en")
    if case .refused(let sentence) = l51Refusal.exact {
        check(sentence.hasPrefix("\(l51Haiku) has no 'ultra' reasoning, so no model was run.") &&
              l51Refusal.intent == RoutingIntent(), l51UnsupportedLabel + " R4 names the unoffered effort")
    } else {
        check(false, l51UnsupportedLabel + " must not bind with nil effort")
    }
    do {
        _ = try B.build(l51Unsupported.value)
        check(false, l51UnsupportedLabel + " catalog must refuse")
    } catch B.Failure.intentUnresolved {
        check(true, l51UnsupportedLabel)
    } catch { unexpected(error, l51UnsupportedLabel) }

    // WR27: a quote can turn L into an inquiry without negating the tuple.
    // Check the same authored suffix through a rewrite before and after
    // the value, and the nearby truly declined tuple as a negative control.
    for (name, modelWord, tail, effort) in [
        ("literal", sol, "\"Legend?\" is not necessary.", "xhigh"),
        ("version alias", "6.2 sol", "\"Caption?\" is not required.", "xhigh"),
        ("declined", sol, "is not necessary.", nil),
    ] as [(String, String, String, String?)] {
        let label = "8t WR27 tuple windows / " + name
        let body = "\"Board 🧩\".\n\(modelWord) xhigh, \(tail) Sort the sample cards."
        let fixture = make(body, tile: codex)
        let installed = STI.installedSpeedFreeText(body, knownModelIDs: fixture.known, originalSegment: false)
        let exact = RoutingIntent.parseV2ExactIDs(installed, knownModelIDs: fixture.known).intent
        check(RoutingIntent.parse(installed).effort == nil &&
              exact.valid && exact.state == "resolved" && exact.exactModel == sol && exact.effort == "xhigh",
              label + " installed/tuple split")
        assertRun(fixture.value, model: sol, effort: effort, tier: nil, language: "en", label: label)
    }

    // N3 must not expose words inside a closed quote, even in its colon
    // prefix. The unrelated superlative alone is not a legacy exact setting.
    for (name, quoted) in [
        ("sentence", "\"Opening. Use \(sol). Closing.\""),
        ("colon", "\"Opening. Use \(sol): red. Closing.\""),
        ("neutral twin", "\"Opening. Use zzz-9.9-foo. Closing.\""),
    ] {
        let label = "8t WR27 quoted N3 / " + name
        let body = "Outline the sample: \(quoted)\nUse the best model."
        let fixture = make(body, tile: codex)
        let text = fixture.speed.intentText
        check(RoutingIntent.parseV2Explained(text, knownModelIDs: fixture.known).reason == .superlative &&
              !RoutingIntent.parseV2ExactIDs(text, knownModelIDs: fixture.known).namedExactID,
              label + " whole-text v2 refusal without a legacy exact setting")
        guard let output = catalog(fixture.value, label) else { continue }
        check(output.intent == RoutingIntent() && output.serviceTier == nil && nonlocal(output).count > 1,
              label + " composed plain pool without a refusal or settings")
    }

    // WR28: the quantity rewrite consumes the collapsed quotation's space.
    for (name, sample) in [
        ("quote before alias rewrite", "\"Preface. Use \(sol). Appendix.\""),
        ("fence before alias rewrite", "```\nPreface. Use \(sol). Appendix.\n```"),
        ("neutral twin", "\"Preface. Use zzz-9.9-foo. Appendix.\""),
    ] {
        let label = "8t WR28 pre-rewrite quote spans / " + name
        let fixture = make("Outline the archive index: 23 \(sample) terra bins.\nUse the best model.", tile: codex)
        let text = fixture.speed.intentText
        check(RoutingIntent.parseV2Explained(text, knownModelIDs: fixture.known).reason == .superlative &&
              !RoutingIntent.parseV2ExactIDs(text, knownModelIDs: fixture.known).namedExactID,
              label + " whole-text v2 refusal without a legacy exact setting")
        let read = B.v1Reading(fixture.value, outputLanguage: "en")
        check(read.exact == .none && read.intent == RoutingIntent(), label + " legacy read stays plain")
        guard let output = catalog(fixture.value, label) else { continue }
        check(output.intent == RoutingIntent() && output.serviceTier == nil && nonlocal(output).count > 1,
              label + " composed plain pool without a refusal or settings")
    }

    let directiveLabel = "8t WR11 A1 colon task holds on wrong tile"
    let directiveTask = "Configure the blue sample dial."
    let directiveBody = "\(sol) priority: " + directiveTask
    let directiveInput = make(directiveBody, tile: "claude").value
    let claudePool = catalog(resend(directiveInput, text: directiveTask, tile: "claude"), directiveLabel)
    check(claudePool.map { !nonlocal($0).isDisjoint(with: claudeModels) } == true, directiveLabel + " Claude otherwise runnable")
    let directiveCopy = B.unresolvedIntentMessage(directiveInput, outputLanguage: "en")
    let directiveReading = B.v1Reading(directiveInput, outputLanguage: "en")
    check(directiveReading.exact == .refused(directiveCopy) && directiveReading.intent == RoutingIntent() &&
          directiveCopy.hasPrefix("\(sol) is a Codex model, so nothing was run on this Claude tile.") &&
          commandQuotes(directiveCopy) == [baseEN], directiveLabel)
    do {
        _ = try B.build(directiveInput)
        check(false, directiveLabel + " must not reach the Claude pool")
    } catch B.Failure.intentUnresolved {
        check(true, directiveLabel + " catalog refuses")
    } catch { unexpected(error, directiveLabel) }
    replaySnapshotRuns([fixedRun(baseEN, on: crossPaths)], sentence: directiveCopy, source: directiveInput,
                       ledger: spans(directiveBody, dropping: [], label: directiveLabel),
                       defaultPaths: [claudePath], language: "en", label: directiveLabel)

    for (label, task) in [
        ("8t WR12 A1 whole-word task after colon", "Support each paper arch with a folded card."),
        ("8t WR12 A3 hyphenated task after colon", "And fast-forward past the color bars."),
        ("8t WR13 A1 task noun after colon", "Sort the fabric swatches by price."),
    ] {
        let body = "\(sol) priority: " + task
        let source = make(body, tile: "claude").value
        let ordinary = catalog(resend(source, text: task, tile: "claude"), label + " Claude control")
        check(ordinary.map { !nonlocal($0).isDisjoint(with: claudeModels) } == true,
              label + " Claude otherwise runnable")
        let reading = B.v1Reading(source, outputLanguage: "en")
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " first-send hold"); continue
        }
        check(source.serviceTierReading == nil && source.serviceTierRefusal == nil && reading.intent == RoutingIntent() &&
              sentence.hasPrefix("\(sol) is a Codex model, so nothing was run on this Claude tile.") &&
              commandQuotes(sentence) == [baseEN], label + " fixed wrong-tile hold and nil-tier RUN")
        do {
            _ = try B.build(source)
            check(false, label + " must not reach the Claude pool")
        } catch B.Failure.intentUnresolved {
            check(true, label + " catalog refuses")
        } catch { unexpected(error, label) }
        replaySnapshotRuns([fixedRun(baseEN, on: crossPaths)], sentence: sentence, source: source,
                           ledger: spans(body, dropping: [], label: label), defaultPaths: [claudePath],
                           language: "en", label: label)
    }

    for (label, body) in [
        ("8t WR11 A2 conjunction after comma", "\(sol) standard, and priority are labels on the sample cards."),
        ("8t WR11 A2 conjunction after colon", "\(sol) standard: or priority are labels on the sample cards."),
        ("8t WR13 A3 slash-separated efforts", "\(sol) standard, and low/high, are the labels in the sample booklet."),
        ("8t WR19 grammar-1 slash before second speed", "\(sol) priority/fast: Two headings on the index cards."),
    ] {
        let source = make(body, tile: codex).value
        let reading = B.v1Reading(source, outputLanguage: "en")
        guard let output = catalog(source, label) else { continue }
        check(reading.exact == .none && reading.intent == RoutingIntent() &&
              source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              output.serviceTier == nil && nonlocal(output).count > 1,
              label + " plain without settings")
    }

    for join in ["and", "or", "vs", "versus", "또는", "혹은", "이나", "나", "랑", "이랑", "하고", "와", "과"] {
        let body = "\(sol) standard: \(join) priority labels the second column."
        let label = "8t WR14 closed conjunction / " + join
        let source = make(body, tile: codex).value
        let reading = B.v1Reading(source, outputLanguage: "en")
        guard let output = catalog(source, label) else { continue }
        check(reading.exact == .none && reading.intent == RoutingIntent() &&
              source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              output.serviceTier == nil && nonlocal(output).count > 1, label + " plain without settings")
    }

    func assertWR16Plain(_ body: String, _ label: String) {
        let source = make(body, tile: codex).value
        let reading = B.v1Reading(source, outputLanguage: "ko")
        guard let output = catalog(source, label) else { return }
        check(reading.exact == .none && reading.intent == RoutingIntent() &&
              source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              output.serviceTier == nil && nonlocal(output).count > 1, label + " plain without settings")
    }
    for (id, body) in [
        ("regress-1 fast", "\(sol) standard, fast의 처리량 차이를 두 열로 보여줘."),
        ("regress-1 colon", "\(sol) standard: fast는 어느 요금 행에 있는지 표시해줘."),
        ("regress-1 effort", "\(sol) priority, high의 지연 시간 차이를 표로 보여줘."),
        ("regress-1 three items", "\(sol) standard, priority랑 fast의 월별 비용 표를 만들어줘."),
        ("grammar-1 priority", "\(sol) standard, priority의 응답 순서 차이를 한 줄로 요약해줘."),
    ] {
        assertWR16Plain(body, "8t WR16 " + id)
    }
    for closer in ["로", "으로"] {
        for connector in [",", ":", "/", " and", " or", " vs", " versus", " 또는", " 혹은",
                          " 이나", " 나", " 랑", " 이랑", " 하고", " 와", " 과", ", 혹은"] {
            let label = "8t WR16 grammar-2 / " + closer + connector
            assertWR16Plain("\(sol) standard\(closer)\(connector) priority로 보냈을 때 요금 차이를 비교해줘.", label)
        }
    }

    func wr19CheckMention(_ sentence: String, source: B.Input, body: String, model: String,
                          paths: [ReplayPath], language: String, label: String) {
        let edit = "`" + model + "`"
        let candidate = body.replacingOccurrences(of: model, with: edit)
        let plain = paths.allSatisfy { path in
            exampleBinds(resend(source, text: candidate, tile: path.tile, marked: path.marked), model: nil, language: language)
        }
        check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == (plain ? [edit] : []),
              label + " exact mention or evidenced suppression")
        if plain {
            let editText = language == "ko" ? "“\(model)” 부분만 「\(edit)」" : "replace only “\(model)” with 「\(edit)」"
            check(sentence.contains(editText), label + " exact mention span")
            assertMention(source, text: candidate, paths: paths, language: language, label: label)
        }
    }

    for (id, body, tile, language) in [
        ("8t WR14 slash-separated speeds", "\(sol) standard: priority/standard are marks on the card.", codex, "en"),
        ("8t WR19 grammar-1 comma", "\(sol) priority, fast/simple 답이면 돼: 이 안내문을 두 줄로 요약해줘", codex, "ko"),
        ("8t WR19 grammar-1 Korean closer", "\(sol) priority로, fast/simple 답이면 돼. 이 안내문을 두 줄로 요약해줘", codex, "ko"),
        ("8t WR19 grammar-1 colon", "\(sol) priority: fast/short answers only. Summarize the sample cards below.", codex, "en"),
        ("8t WR19 grammar-1 Standard", "\(sol) standard: fast/simple wording, please. Rewrite the sample caption.", codex, "en"),
        ("8t WR19 grammar-1 wrong tile", "\(sol) priority, fast/simple 답이면 돼: 이 안내문을 두 줄로 요약해줘", "claude", "ko"),
    ] {
        let source = make(body, tile: tile).value
        let reading = B.v1Reading(source, outputLanguage: language)
        guard case .refused(let sentence) = reading.exact else {
            check(false, id + " expected strict-head hold"); continue
        }
        let wrongTile = tile != codex
        let expected = language == "en" ? baseEN : baseKO
        let stem = wrongTile ? "\(sol)은 Codex 모델이라 이 Claude 타일에서는 아무것도 실행하지 않았어."
            : language == "en" ? "It is not clear whether \(sol) should run this request"
                               : "\(sol)로 실행하라는 말인지 확실하지 않아서"
        check(reading.intent == RoutingIntent() && source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              sentence.hasPrefix(stem) && commandQuotes(sentence) == [expected] &&
              !sentence.contains("Remove only") && !sentence.contains("부분만 빼 줘"), id + " nil-setting hold and base RUN")
        do {
            _ = try B.build(source)
            check(false, id + " must not reach the normal pool")
        } catch B.Failure.intentUnresolved {
            check(true, id + " catalog refuses")
        } catch { unexpected(error, id) }
        let paths = wrongTile ? crossPaths : [codexPath]
        replaySnapshotRuns([fixedRun(expected, on: paths)], sentence: sentence, source: source,
                           ledger: spans(body, dropping: [], label: id), defaultPaths: paths, language: language, label: id)
        wr19CheckMention(sentence, source: source, body: body, model: sol,
                         paths: wrongTile ? [claudePath] + crossPaths : [codexPath] + autoScopes, language: language, label: id)
    }

    // These notices/lists are outside the closed grammar, not new exceptions.
    // The effort question with a request word is the reader's positive control.
    for (label, body, language) in [
        ("8t WR10 tier-3 inquiry without question mark", "\(sol) priority: 두 제품의 성능 차이를 표로 정리해줘", "ko"),
        ("8t WR11 A1 complete inquiry word", "\(sol) priority: Configuration options for the dial.", "en"),
        ("8t WR12 A2 qualified conjunction after comma", "\(sol) standard, and also priority are headings in the index.", "en"),
        ("8t WR13 A1 leading family topic control", "\(sol) standard: Pricing differs across regions.", "en"),
        ("8t WR13 A2 detached availability note", "\(sol) standard: Availability varies by region.", "en"),
        ("8t WR16 grammar-1 Hangul boundary control", "\(sol) standard: 패스트의 표본 번호를 적어줘.", "ko"),
        ("8t WR14 unlisted conjunction", "\(sol) standard: 그리고 priority labels the second column.", "en"),
        ("8t WR14 effort request with question mark", "\(sol) persistent: Please show the blue circles?", "en"),
    ] {
        let source = make(body, tile: codex).value
        let reading = B.v1Reading(source, outputLanguage: language)
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " first-send hold"); continue
        }
        let expected = language == "ko" ? codexBase : englishBase
        check(reading.intent == RoutingIntent() && source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
              commandQuotes(sentence) == [expected.prefix] && !sentence.contains("Remove only") &&
              !sentence.contains("부분만 빼 줘"), label + " hold with nil-setting RUN, no deletion")
        do {
            _ = try B.build(source)
            check(false, label + " must not reach the Codex pool")
        } catch B.Failure.intentUnresolved {
            check(true, label + " catalog refuses")
        } catch { unexpected(error, label) }
        replaySnapshotRuns([expected], sentence: sentence, source: source,
                           ledger: spans(body, dropping: [], label: label), defaultPaths: [codexPath],
                           language: language, label: label)
    }

    let unreadEffortLabel = "8t WR12 A4 unread persistent"
    let unreadEffortBody = "\(sol) persistent: Stack the paper rings by diameter."
    let unreadEffortInput = make(unreadEffortBody, tile: codex)
    let unreadEffortReading = B.v1Reading(unreadEffortInput.value, outputLanguage: "en")
    if case .refused(let sentence) = unreadEffortReading.exact {
        check(RoutingIntent.parse(unreadEffortInput.speed.intentText).effort == nil &&
              RoutingIntent.parseV2(unreadEffortInput.speed.intentText, knownModelIDs: unreadEffortInput.known).effort == nil &&
              unreadEffortInput.speed.tier == nil && unreadEffortReading.intent == RoutingIntent() &&
              sentence.hasPrefix("It is not clear whether \(sol) should run this request, so nothing was run.") &&
              commandQuotes(sentence) == [baseEN] && !sentence.contains("'persistent'") &&
              !sentence.contains("Remove only"), unreadEffortLabel + " no invented level or deletion")
        replaySnapshotRuns([englishBase], sentence: sentence, source: unreadEffortInput.value,
                           ledger: spans(unreadEffortBody, dropping: [], label: unreadEffortLabel),
                           defaultPaths: [codexPath], language: "en", label: unreadEffortLabel)
    } else { check(false, unreadEffortLabel + " first-send hold") }

    let unreadLabel = "8t WR11 A3 bare priority does not supply Fast"
    let unreadBody = "\(fable) priority: Arrange the paper tabs by size."
    let unreadInput = make(unreadBody, tile: "claude").value
    let unreadCopy = B.unresolvedIntentMessage(unreadInput, outputLanguage: "en")
    let unreadReading = B.v1Reading(unreadInput, outputLanguage: "en")
    let fableBase = "Use \(fable) for this:"
    check(unreadInput.serviceTierReading == nil && unreadInput.serviceTierRefusal == nil &&
          unreadReading.exact == .refused(unreadCopy) && unreadReading.intent == RoutingIntent() &&
          unreadCopy.hasPrefix("It is not clear whether \(fable) should run this request, so nothing was run.") &&
          unreadCopy.contains("send it again starting with") && commandQuotes(unreadCopy) == [fableBase] &&
          !unreadCopy.contains("Fast") && !unreadCopy.contains("Remove only"), unreadLabel)
    assertRun(resend(unreadInput, text: fableBase + " " + unreadBody, tile: "claude"),
              model: fable, effort: nil, tier: nil, language: "en", label: unreadLabel + " exact-body RUN")

    for particle in ["로", "으로"] {
        let label = "8t WR11 B1 setting branch Korean closer / " + particle
        let body = "\(sol) priority\(particle) 종이 띠를 길이순으로 놓아줘."
        let source = make(body, tile: codex).value
        let sentence = B.unresolvedIntentMessage(source, outputLanguage: "ko")
        let reading = B.v1Reading(source, outputLanguage: "ko")
        check(source.serviceTierReading == nil && reading.exact == .refused(sentence) &&
              reading.intent == RoutingIntent() && commandQuotes(sentence) == [baseKO], label)
        assertRun(resend(source, text: baseKO + " " + body, tile: codex),
                  model: sol, effort: nil, tier: nil, language: "ko", label: label + " exact-body RUN")
    }

    for (id, model, ceilingBody, exposed, amendment) in [
        ("tile", sol, "낮은 \(sol) 추론 수치가 달라진 원인을 찾아줘", "low", false),
        ("amendment", sol, "낮은 \(sol) 추론 수치가 달라진 원인을 찾아줘", "low", true),
        ("Korean Max", sol, "표에서 최대 \(sol) 추론 시간의 항목만 찾아줘.", "max", false),
        ("English Low", sol, "List low \(sol) effort values from these sample cards.", "low", false),
        ("6.2 Astra", "gpt-6.2-astra", "낮은 gpt-6.2-astra 추론 수치만 표에 넣어줘.", "low", false),
        ("6.3 Astra", "gpt-6.3-astra", "낮은 gpt-6.3-astra 리즈닝 수치만 표에 넣어줘.", "low", false),
    ] {
        let text = amendment ? ExecutionSteering.continuation(original: ceilingBody, correction: "표 머리말은 그대로 둬.") : ceilingBody
        let label = "8t WR10 tier-2 / " + id
        let source = make(text, tile: codex, variant: model == "gpt-6.2-astra" ? model : nil).value
        let reading = B.v1Reading(source, outputLanguage: "ko")
        let blank = ceilingBody.replacingOccurrences(of: model, with: String(repeating: " ", count: model.utf16.count))
        guard let output = catalog(source, label) else { continue }
        check(RoutingIntent.parse(ceilingBody).effort == nil && RoutingIntent.parse(blank).effort == exposed &&
              reading.exact == .none && reading.intent == RoutingIntent() && output.serviceTier == nil &&
              nonlocal(output).count > 1, label + " blanking cannot introduce the exposed effort")
    }

    let ultraRun = "\(sol) ultrafast로 해줘:"
    let assignedUltraRun = "speed: ultrafast, 모델: \(sol),"
    for (id, body) in [
        ("rule-2", "\(sol) 울트라패스트 이 도서 목록 요약해줘"),
        ("tier-1", "\(sol) 울트라패스트, 이 안내문 요약해줘"),
    ] {
        let label = "8t WR10 " + id
        let source = make(body, tile: codex).value
        let sentence = B.unresolvedIntentMessage(source, outputLanguage: "ko")
        // 8T-L45: the installed effort cap keeps this full-body head speed-only.
        let headResend = resend(source, text: ultraRun + " " + body, tile: codex)
        check(source.serviceTierReading == STI.ultrafast &&
              RoutingIntent.parse(source.intentText ?? source.request).effort == nil &&
              B.v1Reading(source, outputLanguage: "ko").exact == .refused(sentence) &&
              exampleBinds(headResend, model: sol, settings: .init(tier: STI.ultrafast), language: "ko") &&
              commandQuotes(sentence) == [ultraRun] && !sentence.contains("리즈닝"), label + " exact speed-only RUN")
        assertRun(headResend, model: sol, effort: nil, tier: STI.ultrafast, language: "ko",
                  label: label + " head speed-only resend")
        assertRun(resend(source, text: assignedUltraRun + " " + body, tile: codex), model: sol, effort: nil,
                  tier: STI.ultrafast, language: "ko", label: label + " speed-only resend")
    }

    for (id, model, head, offered) in [
        ("hyphenated", sol, "\(sol) ultra-fast", true),
        ("uppercase", sol, "GPT-6.2-SOL Ultra-Fast", true),
        ("6.2 Astra", "gpt-6.2-astra", "gpt-6.2-astra ultra-fast", true),
        ("6.3 Astra", "gpt-6.3-astra", "gpt-6.3-astra ultra-fast", false),
    ] {
        let label = "8t WR10 tier-1 / " + id
        let body = head + ": Count the green sample cards."
        let source = make(body, tile: codex, variant: model == "gpt-6.2-astra" ? model : nil).value
        let reading = B.v1Reading(source, outputLanguage: "en")
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " first-send hold"); continue
        }
        let assigned = "speed: ultrafast, model: \(model),"
        let base = "Use \(model) for this:"
        let drop = String(head.dropFirst(model.count))
        let ledger = spans(body, dropping: offered ? [] : [drop], label: label)
        check(source.serviceTierReading == STI.ultrafast && source.serviceTierRefusal == nil &&
              RoutingIntent.parse(source.intentText ?? source.request).effort == nil &&
              reading.intent == RoutingIntent() && !sentence.contains("reasoning"), label + " no invented Ultra")
        if offered {
            // The assignment is an independent positive with the retained body.
            assertRun(resend(source, text: assigned + " " + ledger.remaining, tile: codex),
                      model: model, effort: nil, tier: STI.ultrafast, language: "en", label: label + " composed speed-only RUN")
        } else {
            check(commandQuotes(sentence) == [base] && sentence.contains("“\(drop)”"), label + " base and exact speed deletion")
            assertRun(resend(source, text: base + " " + ledger.remaining, tile: codex),
                      model: model, effort: nil, tier: nil, language: "en", label: label + " composed base RUN")
        }
    }

    let reachLabel = "8t WR10 sentences-2 reachable Auto amendment RUN"
    // The first work word after the use connective must not be read as
    // provenance by the net. Keep the native-ceiling phrase for marked Auto.
    let provenanceBody = "\(sol) 써서 표본 검사를 최대로 돌려서 정리해줘"
    let provenance = make(provenanceBody, tile: "auto")
    let provenanceNet = RoutingIntent.parseV2(provenance.speed.intentText, knownModelIDs: provenance.known)
    check(provenanceNet.valid && provenanceNet.state == "resolved" && provenanceNet.exactModel == nil &&
          provenanceNet.requireNativeCeiling, reachLabel + " original provenance control")
    let reachOriginal = "\(sol) 써서 색상표를 최대로 돌려서 정리해줘"
    let reachCorrection = "그게 아니라 빈 칸만 알려줘"
    let reachInput = make(ExecutionSteering.continuation(original: reachOriginal, correction: reachCorrection), tile: "auto").value
    let reachBody = reachOriginal + "\n\n" + reachCorrection
    let reachMessage = B.unresolvedIntentMessage(reachInput, outputLanguage: "ko")
    let onAuto = resend(reachInput, text: baseKO + " " + reachBody, tile: "auto", marked: true)
    check(B.v1Reading(reachInput, outputLanguage: "ko").exact == .refused(reachMessage) &&
          commandQuotes(reachMessage) == [baseKO] && reachMessage.contains("Codex 타일에서 새 요청으로") &&
          !reachMessage.contains("v2가 꺼진") && onAuto.routingIntentPolicyVersion != nil &&
          RoutingIntent.parseV2(onAuto.intentText ?? onAuto.request, knownModelIDs: Set(onAuto.profiles.map(\.model))).requireNativeCeiling &&
          !exampleBinds(onAuto, model: sol, language: "ko"), reachLabel)
    assertRun(resend(reachInput, text: baseKO + " " + reachBody, tile: codex),
              model: sol, effort: nil, tier: nil, language: "ko", label: reachLabel + " full Codex resend")

    let wr16EffortLabel = "8t WR16 tier-1 newest amendment effort"
    let wr16Original = "Now, \(sol) high: Alphabetize the names on these cards."
    let wr16Followup = "Actually, effort: low"
    let wr16Request = ExecutionSteering.continuation(original: wr16Original, correction: wr16Followup)
    let wr16Thread = make(wr16Request, tile: codex).value
    let wr16EffortMessage = B.unresolvedIntentMessage(wr16Thread, outputLanguage: "en")
    let wr16Correction = "Actually, use \(sol) at low"
    let lowEN = "Use \(sol) for this: reasoning: low,"
    check(RoutingIntent.parse(wr16Original).effort == "high" &&
          RoutingIntent.parse(wr16Followup).effort == "low" &&
          wr16Thread.serviceTierReading == nil && wr16Thread.serviceTierRefusal == nil &&
          B.v1Reading(wr16Thread, outputLanguage: "en").exact == .refused(wr16EffortMessage) &&
          commandQuotes(wr16EffortMessage) == [wr16Correction, lowEN],
          wr16EffortLabel + " hold carries Low on both ways")
    let wr16Corrected = ExecutionSteering.continuation(original: wr16Request, correction: wr16Correction)
    for tile in [codex, "auto"] {
        assertRun(resend(wr16Thread, text: wr16Corrected, tile: tile), model: sol,
                  effort: "low", tier: nil, language: "en", label: wr16EffortLabel + " composed correction / " + tile)
    }
    replaySnapshotRuns([fixedRun(lowEN, on: [codexPath], effort: "low")], sentence: wr16EffortMessage, source: wr16Thread,
                       ledger: spans(wr16Original + "\n\n" + wr16Followup, dropping: [], label: wr16EffortLabel),
                       defaultPaths: [codexPath], language: "en", label: wr16EffortLabel)

    // Independent L37 oracle for the cases that can legitimately omit a RUN.
    // The paths and commands are fixed here, never extracted from the renderer.
    func wr19ExpectedRun(_ commands: [(prefix: String, effort: String?, tier: String?)], scopes: [[ReplayPath]],
                         source: B.Input, body: String, model: String, language: String,
                         retainedEffort: String? = nil) -> SnapshotRun? {
        for paths in scopes {
            for command in commands where paths.allSatisfy({ path in
                let send = resend(source, text: command.prefix + " " + body, tile: path.tile, marked: path.marked)
                return exampleBinds(send, model: model, settings: .init(effort: command.effort, tier: command.tier),
                                    retaining: .init(effort: retainedEffort), language: language)
            }) {
                return fixedRun(command.prefix, on: paths, effort: command.effort, tier: command.tier)
            }
        }
        return nil
    }

    let wr19Haiku = "claude-haiku-5-5"
    for (key, model, raw, bare, language, amendment) in [
        ("Haiku joined", wr19Haiku, "\(wr19Haiku) 울트라패스트", wr19Haiku, "ko", false),
        ("Fable front word", fable, "이번엔 \(fable) 울트라패스트", "이번엔 \(fable)", "ko", false),
        ("Fable hyphenated", fable, "now, \(fable) ultra-fast", "now, \(fable)", "en", false),
        ("original segment", fable, "now, \(fable) ultra-fast", "now, \(fable)", "en", true),
    ] {
        let followup = "Keep the sample headings."
        let request = amendment ? ExecutionSteering.continuation(original: raw, correction: followup) : raw
        let body = amendment ? raw + "\n\n" + followup : raw
        for tile in amendment ? ["claude"] : ["claude", codex, "auto"] {
            let label = "8t WR19 regress-1 " + key + " / " + tile
            let source = make(request, tile: tile).value
            let reading = B.v1Reading(source, outputLanguage: language)
            guard case .refused(let sentence) = reading.exact else {
                check(false, label + " expected held head"); continue
            }
            check(source.intentText == nil && source.serviceTierReading == nil && source.serviceTierRefusal == nil &&
                  RoutingIntent.parse(raw).effort == "ultra" && RoutingIntent.parse(bare).effort == nil &&
                  reading.intent == RoutingIntent() && !sentence.contains("'ultra'") &&
                  !sentence.contains("Remove only") && !sentence.contains("부분만 빼 줘"),
                  label + " installed cap removes Ultra without instructing a deletion")
            let lead = language == "ko" ? "\(model)로 해줘:" : "Use \(model) for this:"
            let scopes = tile == codex ? [autoScopes + [claudePath], [claudePath], [autoScopes[1]]]
                : tile == "auto" ? [autoScopes, [autoScopes[1]], [claudePath]] : [[claudePath], [autoScopes[1]]]
            let run = wr19ExpectedRun([(lead, nil, nil)], scopes: scopes, source: source, body: body,
                                      model: model, language: language)
            let next = "Actually, use " + model
            check(commandQuotes(sentence) == (amendment ? [next] : []) + (run.map { [$0.prefix] } ?? []),
                  label + " exact nil-setting ways or proved fresh RUN absence")
            if amendment {
                let corrected = ExecutionSteering.continuation(original: request, correction: next)
                for destination in ["claude", "auto"] {
                    assertRun(resend(source, text: corrected, tile: destination), model: model, effort: nil, tier: nil,
                              language: language, label: label + " composed correction / " + destination)
                }
            }
            replaySnapshotRuns(run.map { [$0] } ?? [], sentence: sentence, source: source,
                               ledger: spans(body, dropping: [], label: label),
                               defaultPaths: tile == "auto" ? autoScopes : [.init(tile: tile)],
                               language: language, label: label, model: model, provider: "claude")
            wr19CheckMention(sentence, source: source, body: body, model: model,
                             paths: [.init(tile: tile)] + autoScopes + (tile == codex ? [claudePath] : []),
                             language: language, label: label)
        }
    }

    for (tile, model, provider) in [(codex, fable, "claude"), ("claude", sol, codex)] {
        for effort in ["high" as String?, nil] {
            let label = "8t WR19 tier-1 template effort / " + provider + " / " + (effort ?? "unset")
            let original = "Summarize the sample receipt with low reasoning."
            let correction = "Actually, use \(model)" + (effort.map { " at " + $0 } ?? "")
            let request = ExecutionSteering.continuation(original: original, correction: correction)
            let source = make(request, tile: tile).value
            let read = B.v1Reading(source, outputLanguage: "en")
            check(RoutingIntent.parse(original).effort == "low" && RoutingIntent.parse(correction).effort == nil &&
                  read.exact == .outOfScope(model) && read.intent.effort == effort,
                  label + " the deciding template replaces the original effort")
            do {
                _ = try B.build(source)
                check(false, label + " expected out-of-scope refusal")
            } catch B.Failure.explicitConstraintUnavailable(let blocked) {
                check(blocked == model, label + " refuses only the named model")
            } catch { unexpected(error, label) }
            let sentence = B.explicitConstraintMessage(source, model: model, outputLanguage: "en")
            let base = "Use \(model) for this:"
            let body = original + "\n\n" + correction
            let paths = ReplayPath(tile: provider)
            let scopes = [autoScopes + [paths], [paths], [autoScopes[1]]]
            let setting = effort.flatMap { level in
                wr19ExpectedRun([(base + " reasoning: " + level + ",", level, nil)], scopes: scopes,
                                source: source, body: body, model: model, language: "en")
            }
            let fallback = setting == nil ? wr19ExpectedRun([(base, nil, nil)], scopes: scopes, source: source,
                body: body, model: model, language: "en", retainedEffort: effort) : nil
            let run = setting ?? fallback
            check(commandQuotes(sentence) == (run.map { [$0.prefix] } ?? []) &&
                  !sentence.contains("reasoning: low,") && !sentence.contains("Set reasoning to 'low'"),
                  label + " exact verified High or unset RUN, never superseded Low")
            replaySnapshotRuns(run.map { [$0] } ?? [], sentence: sentence, source: source,
                               ledger: spans(body, dropping: [], label: label), defaultPaths: scopes[0],
                               language: "en", label: label, retaining: .init(effort: fallback == nil ? nil : effort),
                               model: model, provider: provider)
        }
    }

    let wr19SpeedDrop = " ultrafast"
    for (shape, connector, amendment) in [("hold", "", false), ("bind", "로,", false), ("amendment hold", "", true)] {
        let label = "8t WR19 sentences-1 both refused / " + shape
        let effortDrop = "리즈닝: ultra"
        let original = "\(wr19Haiku)\(wr19SpeedDrop)\(connector) 이 견본 메모를 요약해줘. " + effortDrop
        let followup = "그게 아니라 제목은 유지해줘"
        let request = amendment ? ExecutionSteering.continuation(original: original, correction: followup) : original
        let body = amendment ? original + "\n\n" + followup : original
        let source = make(request, tile: "claude").value
        let reading = B.v1Reading(source, outputLanguage: "ko")
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " expected both-settings refusal"); continue
        }
        let speedFree = source.intentText ?? source.request
        let anchor = ExecutionSteering.continuationParts(speedFree)?.original ?? speedFree
        let direct = RoutingIntent.parseV2ModelWords(anchor, knownModelIDs: Set(source.profiles.map(\.model)))
        let net = RoutingIntent.parseV2(anchor, knownModelIDs: Set(source.profiles.map(\.model)))
        let ledger = spans(body, dropping: [wr19SpeedDrop, effortDrop], label: label)
        let base = "\(wr19Haiku)로 해줘:"
        let low = "\(wr19Haiku) low로 해줘:"
        check(source.serviceTierReading == STI.ultrafast && source.serviceTierRefusal == nil &&
              RoutingIntent.parse(anchor).effort == "ultra" &&
              (shape == "bind" ? direct.intent.exactModel == wr19Haiku && direct.words.exactIDSetting :
                 direct.intent.exactModel == nil && net.state != "resolved") &&
              sentence.contains("Ultrafast") && sentence.contains("리즈닝 'ultra'") &&
              sentence.contains("“\(wr19SpeedDrop)”, “\(effortDrop)” 부분만") &&
              commandQuotes(sentence) == [base, low], label + " both settings, both deletions and fixed RUNs")
        do {
            _ = try B.build(source)
            check(false, label + " expected refusal")
        } catch B.Failure.intentUnresolved {
            check(true, label + " catalog refuses")
        } catch { unexpected(error, label) }
        replaySnapshotRuns([fixedRun(base, on: [claudePath]), fixedRun(low, on: [claudePath], effort: "low")],
                           sentence: sentence, source: source, ledger: ledger, defaultPaths: [claudePath],
                           language: "ko", label: label, model: wr19Haiku, provider: "claude")
    }

    // WR20 S1: S1 exposes a literal model bind; the rejected effort is
    // a separate directive, not an assignment or a setting at the head.
    for duplicate in [false, true] {
        let label = "8t WR20 S1 exact bind / " + (duplicate ? "duplicate directive" : "unique directive")
        let directive = "Use ultra reasoning."
        let task = "로, 초록 카드와 파란 카드를 따로 세어 줘.\n"
        let tail = directive + (duplicate ? "\n" + directive : "")
        let body = wr19Haiku + wr19SpeedDrop + task + tail
        let fixture = make(body, tile: "claude")
        let source = fixture.value
        let speedFree = fixture.speed.intentText
        let direct = RoutingIntent.parseV2ModelWords(speedFree, knownModelIDs: fixture.known)
        check(speedFree == wr19Haiku + task + tail &&
              fixture.speed.tier == STI.ultrafast && fixture.speed.refusal == nil &&
              direct.intent.exactModel == wr19Haiku && direct.words.exactIDSetting &&
              RoutingIntent.parse(speedFree).effort == "ultra", label + " S1, exact route and installed effort")
        let reading = B.v1Reading(source, outputLanguage: "ko")
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " expected both-settings refusal"); continue
        }
        check(reading.intent == RoutingIntent() && sentence.contains("Ultrafast") &&
              sentence.contains("리즈닝 'ultra'도 지원하지 않아."), label + " both settings refused")
        do {
            _ = try B.build(source)
            check(false, label + " expected refusal")
        } catch B.Failure.intentUnresolved {
            check(true, label + " catalog refuses")
        } catch { unexpected(error, label) }
        if duplicate {
            check(commandQuotes(sentence).isEmpty && !sentence.contains("부분만 빼 줘."),
                  label + " no RUN or ambiguous deletion")
        } else {
            let base = "\(wr19Haiku)로 해줘:"
            let low = "\(wr19Haiku) low로 해줘:"
            let ledger = spans(body, dropping: [wr19SpeedDrop, directive], label: label)
            check(ledger.remaining == wr19Haiku + task &&
                  sentence.contains("“\(wr19SpeedDrop)”, “\(directive)” 부분만 빼 줘.") &&
                  commandQuotes(sentence) == [base, low], label + " exact two-drop RUNs")
            replaySnapshotRuns([fixedRun(base, on: [claudePath]), fixedRun(low, on: [claudePath], effort: "low")],
                               sentence: sentence, source: source, ledger: ledger, defaultPaths: [claudePath],
                               language: "ko", label: label, model: wr19Haiku, provider: "claude")
        }
    }

    // WR20 A1 / L47: on identical speed-free text, R4 still reads the
    // explicit net-off effort independently of the installed legacy lexicon.
    let wr20Assignment = "reasoning: ultracode,"
    let wr20Task = "\nCount the circles in the sample diagram."
    let wr20Body = "model: \(wr19Haiku), " + wr20Assignment + wr20Task
    let wr20Fixture = make(wr20Body, tile: "claude")
    let wr20Source = wr20Fixture.value
    let wr20Direct = RoutingIntent.parseV2ModelWords(wr20Fixture.speed.intentText, knownModelIDs: wr20Fixture.known)
    check(wr20Source.routingIntentPolicyVersion == nil && wr20Fixture.speed.intentText == wr20Body &&
          wr20Fixture.speed.tier == nil && wr20Fixture.speed.refusal == nil &&
          STI.installedSpeedFreeText(wr20Body, knownModelIDs: wr20Fixture.known, originalSegment: false) == wr20Body &&
          wr20Direct.words.exactIDSetting && wr20Direct.intent.exactModel == wr19Haiku &&
          wr20Direct.intent.effort == "ultracode" && RoutingIntent.parse(wr20Body).effort == nil,
          "8t WR20 A1 unchanged speed text, exact model, independent explicit V")
    for offered in [false, true] {
        var source = wr20Source
        let label = "8t WR20 A1 / " + (offered ? "R4 case 2 offered" : "R4 case 1 unoffered")
        if offered {
            guard let row = source.claudeModels.firstIndex(where: { $0.model == wr19Haiku }) else {
                check(false, label + " missing fixture inventory row"); continue
            }
            // Only the offer changes. The request, path and speed result are identical.
            source.claudeModels[row].supportedEfforts.append("ultracode")
            source.profiles.append(.init(action: "8t_wr20_haiku_ultracode", provider: "claude", model: wr19Haiku, effort: "ultracode"))
        }
        check(B.offeredEfforts(wr19Haiku, source).contains("ultracode") == offered, label + " fixture offer")
        if offered {
            assertRun(source, model: wr19Haiku, effort: "ultracode", tier: nil, language: "en", label: label)
        } else {
            let reading = B.v1Reading(source, outputLanguage: "en")
            guard case .refused(let sentence) = reading.exact else {
                check(false, label + " must refuse, not bind Haiku with nil effort"); continue
            }
            let base = "Use \(wr19Haiku) for this:"
            let ledger = spans(wr20Body, dropping: [wr20Assignment], label: label)
            check(reading.intent == RoutingIntent() &&
                  sentence.hasPrefix("\(wr19Haiku) has no 'ultracode' reasoning, so no model was run. Reasoning on \(wr19Haiku): low, medium, high, xhigh, max.") &&
                  ledger.remaining == "model: \(wr19Haiku), " + wr20Task &&
                  sentence.contains("Remove only “\(wr20Assignment)” from the resent text.") &&
                  commandQuotes(sentence) == [base], label + " exact refusal, offer list, deletion and RUN")
            do {
                _ = try B.build(source)
                check(false, label + " original must not run")
            } catch B.Failure.intentUnresolved {
                check(true, label + " catalog refuses")
            } catch { unexpected(error, label) }
            replaySnapshotRuns([fixedRun(base, on: [claudePath])], sentence: sentence, source: source,
                               ledger: ledger, defaultPaths: [claudePath], language: "en", label: label,
                               model: wr19Haiku, provider: "claude")
        }
    }

    let wr19Astra = "gpt-6.3-astra"
    let wr19KeepBody = "\(wr19Astra)\(wr19SpeedDrop) 이 견본 메모를 요약해줘. 리즈닝: high"
    let wr19KeepInput = make(wr19KeepBody, tile: codex).value
    for language in ["ko", "en"] {
        let label = "8t WR19 sentences-2 retained High / " + language
        let reading = B.v1Reading(wr19KeepInput, outputLanguage: language)
        guard case .refused(let sentence) = reading.exact else {
            check(false, label + " expected speed refusal"); continue
        }
        let ledger = spans(wr19KeepBody, dropping: [wr19SpeedDrop], label: label)
        let base = language == "ko" ? "\(wr19Astra)로 해줘:" : "Use \(wr19Astra) for this:"
        let variants = language == "ko" ? ["\(wr19Astra) fast로 해줘:"] :
            [base + ", speed: fast,", "speed: fast, model: \(wr19Astra),"]
        // The English formatted prefix can hit the installed tier's
        // assignment mask. Always require a verified Fast way, including
        // its assignment form if that is the one the reader accepts.
        guard let fast = wr19ExpectedRun(variants.map { ($0, nil, STI.fast) }, scopes: [[codexPath], [autoScopes[1]]],
                                         source: wr19KeepInput, body: ledger.remaining,
                                         model: wr19Astra, language: language, retainedEffort: "high") else {
            check(false, label + " fixture must have a complete Fast + High candidate"); continue
        }
        check(wr19KeepInput.serviceTierReading == STI.ultrafast && wr19KeepInput.serviceTierRefusal == nil &&
              sentence.contains("“\(wr19SpeedDrop)”") && !sentence.contains("“리즈닝: high”") &&
              commandQuotes(sentence) == [base, fast.prefix], label + " base and Fast retain the owner's High")
        // These sends must read High, not merely pass the nil-or-High
        // retention allowance of the production candidate verifier.
        replaySnapshotRuns([fixedRun(base, on: [codexPath], effort: "high"),
                            fixedRun(fast.prefix, on: fast.paths, effort: "high", tier: STI.fast)],
                           sentence: sentence, source: wr19KeepInput, ledger: ledger,
                           defaultPaths: [codexPath], language: language, label: label, model: wr19Astra)
    }

    let wr16ScopeLabel = "8t WR16 sentences-1 R4 alternative owns its destination"
    let wr16ScopeDrop = "reasoning: minimal. "
    let wr16ScopeBody = "\(sol)로 해줘, \(wr16ScopeDrop)추론 강도를 낮춰서 견본 표의 빈 셀만 채워줘."
    let wr16ScopeInput = make(wr16ScopeBody, tile: codex).value
    let wr16ScopeMessage = B.unresolvedIntentMessage(wr16ScopeInput, outputLanguage: "ko")
    let wr16ScopeLedger = spans(wr16ScopeBody, dropping: [wr16ScopeDrop], label: wr16ScopeLabel)
    check(B.v1Reading(wr16ScopeInput, outputLanguage: "ko").exact == .refused(wr16ScopeMessage) &&
          wr16ScopeMessage.contains("리즈닝 'minimal'") && wr16ScopeMessage.contains("“\(wr16ScopeDrop)” 부분만") &&
          commandQuotes(wr16ScopeMessage) == [baseKO, lowKO] &&
          !exampleBinds(resend(wr16ScopeInput, text: baseKO + " " + wr16ScopeLedger.remaining, tile: codex),
                        model: sol, language: "ko"), wr16ScopeLabel + " exact edit and two fixed RUNs")
    replaySnapshotRuns([fixedRun(baseKO, on: [autoScopes[1]]), codexLow], sentence: wr16ScopeMessage,
                       source: wr16ScopeInput, ledger: wr16ScopeLedger,
                       defaultPaths: [codexPath], language: "ko", label: wr16ScopeLabel)

    let r4FastLabel = "8t WR10 sentences-3 R4 keeps Fast"
    let r4FastDrop = "reasoning: ultracode. "
    let r4FastBody = "\(sol) fast로 해줘, \(r4FastDrop)색상표의 빈 칸만 채워줘."
    let r4FastInput = make(r4FastBody, tile: codex).value
    let r4FastMessage = B.unresolvedIntentMessage(r4FastInput, outputLanguage: "ko")
    let r4FastLedger = spans(r4FastBody, dropping: [r4FastDrop], label: r4FastLabel)
    check(r4FastInput.serviceTierReading == STI.fast &&
          B.v1Reading(r4FastInput, outputLanguage: "ko").exact == .refused(r4FastMessage) &&
          r4FastMessage.contains("리즈닝 'ultracode'") && commandQuotes(r4FastMessage).first == baseKO &&
          r4FastMessage.contains("“\(r4FastDrop)” 부분만"), r4FastLabel)
    let r4FastRetry = resend(r4FastInput, text: baseKO + " " + r4FastLedger.remaining, tile: codex)
    check(r4FastRetry.serviceTierReading == STI.fast, r4FastLabel + " actual Fast after exact edit")
    assertRun(r4FastRetry, model: sol, effort: nil, tier: STI.fast, language: "ko", label: r4FastLabel + " composed RUN")

    let r4ConflictLabel = "8t WR10 sentences-3 R4 conflict keeps Fast"
    let r4ConflictDrop = "reasoning: minimal. "
    let r4ConflictBody = "\(sol) fast로, \(r4ConflictDrop)견본 번호를 오름차순으로 놓아줘."
    let r4ConflictInput = make(r4ConflictBody, tile: codex, extra: "minimal").value
    let r4ConflictMessage = B.unresolvedIntentMessage(r4ConflictInput, outputLanguage: "ko")
    let r4ConflictLedger = spans(r4ConflictBody, dropping: [r4ConflictDrop], label: r4ConflictLabel)
    check(r4ConflictInput.serviceTierReading == STI.fast &&
          B.v1Reading(r4ConflictInput, outputLanguage: "ko").exact == .refused(r4ConflictMessage) &&
          r4ConflictMessage.contains("'low'와 'minimal'") && r4ConflictMessage.contains("“\(r4ConflictDrop)” 부분만") &&
          commandQuotes(r4ConflictMessage) == [lowKO, minimalAssignment], r4ConflictLabel)
    replaySnapshotRuns([codexLow, markedMinimal], sentence: r4ConflictMessage, source: r4ConflictInput, ledger: r4ConflictLedger,
                       defaultPaths: [codexPath], language: "ko", label: r4ConflictLabel, retaining: .init(tier: STI.fast))

    // Separate performance witnesses for R1.9 and R1.4; time actual sentence
    // construction, not just the prefilter. The fixed bound is in seconds.
    let wr10Seconds: TimeInterval = 5

    // WR22 cap-1: declined/questioned prose is not an explicit assignment.
    for (tile, model, language, body) in [
        (codex, sol, "en", "Use \(sol) to alphabetize the sample captions. Ultra reasoning is not necessary."),
        (codex, sol, "en", "Use \(sol) to alphabetize the sample captions. Don't go with ultra reasoning."),
        (codex, sol, "en", "Use \(sol) to alphabetize the sample captions. Ultra reasoning?"),
        (codex, sol, "ko", "\(sol)로 견본 설명을 가나다순으로 정리해 줘. 울트라 리즈닝으로 안 해도 돼."),
        ("claude", wr19Haiku, "en", "Use \(wr19Haiku) to alphabetize the sample captions. Ultra reasoning is not necessary."),
        ("claude", wr19Haiku, "en", "Use \(wr19Haiku) to alphabetize the sample captions. Ultra reasoning is not necessary. Which field is called \"reasoning: ultra\"?"),
    ] {
        let label = "8t WR22 cap-1 declined effort / " + tile + " / " + language
        let source = make(body, tile: tile).value
        check(RoutingIntent.parse(body).effort == nil && source.serviceTierRefusal == nil,
              label + " no installed effort or speed refusal")
        assertRun(source, model: model, effort: nil, tier: nil, language: language, label: label + " first-send singleton")
    }

    // WR22 cap-2: both fresh and amendment R1.9 retain nil, including on the RUN.
    for (language, original, followup) in [
        ("en", "Use \(sol) to sort the sample captions. Ultra reasoning is not necessary.", "Keep the headings."),
        ("ko", "\(sol)로 견본 설명을 정렬해 줘. 울트라 리즈닝으로 안 해도 돼.", "제목은 유지해 줘."),
    ] {
        for amendment in [false, true] {
            let label = "8t WR22 cap-2 R1.9 / " + language + (amendment ? " / amendment" : " / fresh")
            let request = amendment ? ExecutionSteering.continuation(original: original, correction: followup) : original
            let body = amendment ? original + "\n\n" + followup : original
            let source = make(request, tile: "claude").value
            let read = B.v1Reading(source, outputLanguage: language)
            check(read.exact == .outOfScope(sol) && read.intent.effort == nil &&
                  source.serviceTierReading == nil && source.serviceTierRefusal == nil, label + " wrong tile, no settings")
            do {
                _ = try B.build(source)
                check(false, label + " unexpected send")
            } catch B.Failure.explicitConstraintUnavailable(let model) {
                check(model == sol, label + " named wrong-tile refusal")
            } catch { unexpected(error, label) }
            let sentence = B.explicitConstraintMessage(source, model: sol, outputLanguage: language)
            let prefix = language == "ko" ? "\(sol)로 해줘:" : "Use \(sol) for this:"
            let scopes = [crossPaths, [codexPath], [autoScopes[1]]]
            let expected = wr19ExpectedRun([(prefix, nil, nil)], scopes: scopes, source: source, body: body, model: sol, language: language)
            check(commandQuotes(sentence) == (expected.map { [$0.prefix] } ?? []) &&
                  !sentence.contains("reasoning: ultra") && !sentence.contains(" ultra로 해줘:") &&
                  !sentence.contains("'ultra'"), label + " only verified unset RUN or proved RUN absence")
            replaySnapshotRuns(expected.map { [$0] } ?? [], sentence: sentence, source: source,
                               ledger: spans(body, dropping: [], label: label), defaultPaths: crossPaths,
                               language: language, label: label)
            let mention = "`" + sol + "`"
            let mentionPaths = [claudePath] + crossPaths
            let literal = language == "ko" ? "\(sol)로" : "Use \(sol)"
            let mentionEdit = [literal, sol].first { drop in
                let send = spans(body, dropping: [drop], label: label).kept.joined(separator: mention)
                return mentionPaths.allSatisfy { path in
                    exampleBinds(resend(source, text: send, tile: path.tile, marked: path.marked),
                                 model: nil, language: language)
                }
            }
            check(sentQuotes(sentence).filter { $0.hasPrefix("`") } == (mentionEdit == nil ? [] : [mention]),
                  label + " exact mention or evidenced suppression")
            if let mentionEdit {
                let edit = language == "ko" ? "“\(mentionEdit)” 부분만 「\(mention)」" : "replace only “\(mentionEdit)” with 「\(mention)」"
                check(sentence.contains(edit), label + " exact mention edit")
                let candidate = spans(body, dropping: [mentionEdit], label: label).kept.joined(separator: mention)
                assertMention(source, text: candidate, paths: mentionPaths, language: language, label: label)
            }
        }
    }

    // WR22 grammar-2: the slash introduces the entire speed lexicon, not just single words.
    for word in ["fast-mode", "fastmode", "ultrafastmode"] {
        for (model, tile, amendment) in [(sol, codex, false), (fable, "claude", false), (sol, codex, true)] {
            let label = "8t WR22 grammar-2 slash list / " + word + " / " + tile + (amendment ? " / amendment" : "")
            let original = "\(model) standard로/\(word)로 보냈을 때 응답 순서 차이를 표로 비교해줘."
            let source = make(amendment ? ExecutionSteering.continuation(original: original, correction: "표 제목은 유지해 줘.") : original,
                              tile: tile).value
            let reading = B.v1Reading(source, outputLanguage: "ko")
            guard let output = catalog(source, label) else { continue }
            check(reading.exact == .none && reading.intent == RoutingIntent() &&
                  source.serviceTierReading == nil && source.serviceTierRefusal == nil && output.serviceTier == nil &&
                  nonlocal(output).count > 1, label + " plain pool")
        }
    }

    // WR22 regress-1: a trailing report changes the speed-free text, not the assignment.
    let wr22UltraAssignment = "reasoning: ultracode,"
    for (model, offered) in [(sol, true), (sol, false), (wr19Astra, false)] {
        for report in [false, true] {
            let label = "8t WR22 regress-1 split speed text / " + model + (report ? " / report" : " / control")
                + (offered ? " / offered" : " / unoffered")
            let short = "use \(model) fast, " + wr22UltraAssignment + "\nCount the numbered items on this sheet."
            let body = short + (report ? "\nThe \(model) fast results last week were fine." : "")
            let fixture = make(body, tile: codex, extra: offered ? "ultracode" : nil)
            let source = fixture.value
            let installed = STI.installedSpeedFreeText(body, knownModelIDs: fixture.known, originalSegment: false)
            check(source.serviceTierReading == STI.fast && source.serviceTierRefusal == nil &&
                  (installed != fixture.speed.intentText) == report &&
                  RoutingIntent.parse(installed).effort == nil &&
                  RoutingIntent.parseV2ExactIDs(installed, knownModelIDs: fixture.known).intent.effort == "ultracode",
                  label + " installed text and independent V")
            if offered {
                assertRun(source, model: model, effort: "ultracode", tier: STI.fast, language: "en", label: label + " exact V")
            } else {
                let reading = B.v1Reading(source, outputLanguage: "en")
                guard case .refused(let sentence) = reading.exact else { check(false, label + " never bind at nil"); continue }
                check(reading.intent == RoutingIntent() && sentence.contains("has no 'ultracode' reasoning") &&
                      sentence.contains("Reasoning on \(model):"), label + " refused V and offered levels")
                do {
                    _ = try B.build(source)
                    check(false, label + " unexpected send")
                } catch B.Failure.intentUnresolved {
                    check(true, label + " catalog refuses")
                } catch { unexpected(error, label) }
            }
        }
    }

    // WR22 sentences-1: T7 refuses speed; the model refuses effort.
    for language in ["en", "ko"] {
        let ko = language == "ko"
        let effortDrop = ko ? "리즈닝: ultracode. " : "reasoning: ultracode. "
        let speedDrop = " ultrafast"
        let body = ko ? "\(sol)\(speedDrop)로 해줘. " + effortDrop + "견본 안내판을 정리해 줘."
                      : "Use \(sol)\(speedDrop) for this: " + effortDrop + "Tidy the sample notice board."
        for unknownPlan in [false, true] {
            let label = "8t WR22 sentences-1 attributed dual refusal / " + language + (unknownPlan ? " / unread plan" : " / known plan")
            var source = make(body, tile: codex).value
            source.codexQuota?.plan = unknownPlan ? nil : ProviderPlan(key: "codex:plus", source: "fixture")
            let reading = B.v1Reading(source, outputLanguage: language)
            guard case .refused(let sentence) = reading.exact else { check(false, label + " both refusals"); continue }
            let planPrefix = ko ? (unknownPlan ? "지금 Codex 요금제를 읽지 못해서" : "지금 Codex 요금제(codex:plus)에서는")
                                : (unknownPlan ? "The Codex plan could not be read," : "The current Codex plan (codex:plus)")
            let effortClause = ko ? "\(sol) 모델은 리즈닝 'ultracode'도 지원하지 않아."
                                  : "\(sol) also does not offer 'ultracode' reasoning."
            let base = ko ? baseKO : baseEN
            let runs = ko ? [codexBase, codexLow] : [englishBase]
            check(reading.intent == RoutingIntent() && source.serviceTierReading == STI.ultrafast &&
                  source.serviceTierRefusal == nil && sentence.hasPrefix(planPrefix) && sentence.contains("Ultrafast") &&
                  sentence.contains(effortClause) && sentence.contains("“\(speedDrop)”") && sentence.contains("“\(effortDrop)”") &&
                  commandQuotes(sentence) == runs.map(\.prefix) && runs.first?.prefix == base, label + " two causes and two exact drops")
            do {
                _ = try B.build(source)
                check(false, label + " unexpected send")
            } catch B.Failure.intentUnresolved {
                check(true, label + " catalog refuses")
            } catch { unexpected(error, label) }
            replaySnapshotRuns(runs, sentence: sentence, source: source,
                               ledger: spans(body, dropping: [speedDrop, effortDrop], label: label),
                               defaultPaths: [codexPath], language: language, label: label)
        }
    }

    // WR22 robust-1/2: time the reader with real, sub-limit bodies.
    let wr22RobustHead = "model: \(wr19Haiku), " + wr22UltraAssignment
    let wr22RobustTask = "\nCount the entries in the sample log.\n"
    let wr22Log = (1...2_600).map { "job \($0): " + ($0.isMultiple(of: 3) ? "passed fast" : "passed in 3 s") }.joined(separator: "\n")
    let wr22Spellings = (0..<3_500).map { bits in
        // Each of the 15 letters gets one bit; punctuation is not varied.
        var index = 0
        return "effort: ultracode".map { character -> String in
            guard character.isLetter else { return String(character) }
            defer { index += 1 }
            return bits & (1 << index) == 0 ? String(character) : character.uppercased()
        }.joined()
    }
    for (label, work, drops, timedRUN) in [
        ("8t WR22 robust-1 speed-log memo", wr22Log, [wr22UltraAssignment], true),
        ("8t WR22 robust-2 cut budget", wr22Spellings.joined(separator: "\n"), [], false),
    ] {
        let body = wr22RobustHead + wr22RobustTask + work
        let fixture = make(body, tile: "claude")
        let source = fixture.value
        let start = ProcessInfo.processInfo.systemUptime
        let reading = B.v1Reading(source, outputLanguage: "en")
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard case .refused(let sentence) = reading.exact else { check(false, label + " expected refusal"); continue }
        let base = "Use \(wr19Haiku) for this:"
        check(body.utf8.count < 64_000 && elapsed < wr10Seconds &&
              fixture.speed.intentText == body && fixture.speed.tier == nil && fixture.speed.refusal == nil &&
              reading.intent == RoutingIntent() && sentence.contains("has no 'ultracode' reasoning") &&
              commandQuotes(sentence) == (timedRUN ? [base] : []), label + " bounded refusal and exact RUN state")
        if timedRUN {
            replaySnapshotRuns([fixedRun(base, on: [claudePath])], sentence: sentence, source: source,
                               ledger: spans(body, dropping: drops, label: label), defaultPaths: [claudePath],
                               language: "en", label: label, model: wr19Haiku, provider: "claude")
        } else {
            check(!sentence.contains("Remove only"), label + " no deletion instruction past the cut budget")
        }
    }

    // WR23 S23-1: no colon after the settings header; every third log line
    // has a bare Fast. Time ingress plus the first held read, not a memo hit.
    let wr23Log = (1...2_000).map { "Batch \($0)" + ($0.isMultiple(of: 3) ? " completed fast" : " ended in five seconds") }
        .joined(separator: "\n")
    let wr24SwitchLog = "Turn the dial.\n" +
        (1...2_000).map { "Bin \($0) cooled fast." }.joined(separator: "\n")
    for (label, log) in [
        ("8t WR23 S23-1 colon-free speed log / short", "Batch 3 completed fast"),
        ("8t WR23 S23-1 colon-free speed log / long", wr23Log),
        ("8t WR24 S24-1 unrelated switch cue", wr24SwitchLog),
    ] {
        let body = wr22RobustHead + "\nCount the completed batches.\n" + log
        let start = ProcessInfo.processInfo.systemUptime
        let fixture = make(body, tile: "claude")
        let source = fixture.value
        let reading = B.v1Reading(source, outputLanguage: "en")
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard case .refused(let sentence) = reading.exact else { check(false, label + " expected refusal"); continue }
        let base = "Use \(wr19Haiku) for this:"
        check(!log.contains(":") && body.utf8.count < 64_000 && elapsed < wr10Seconds &&
              fixture.speed == STI.Reading(tier: nil, intentText: body, refusal: nil) &&
              reading.intent == RoutingIntent() && sentence.contains("has no 'ultracode' reasoning") &&
              sentence.contains("Remove only “\(wr22UltraAssignment)” from the resent text.") &&
              commandQuotes(sentence) == [base], label + " bounded unchanged speed and exact refusal (\(elapsed)s)")
        replaySnapshotRuns([fixedRun(base, on: [claudePath])], sentence: sentence, source: source,
                           ledger: spans(body, dropping: [wr22UltraAssignment], label: label), defaultPaths: [claudePath],
                           language: "en", label: label, model: wr19Haiku, provider: "claude")
    }
    // Genuine bare switches still refuse, including at the sliced-prefix
    // boundary with no space after the end mark. Questions remain unread.
    let wr24SwitchControls: [(String, STI.Refusal?)] = [
        ("Polish the tiles.\nTurn on fast.", .standingSwitch),
        ("Mark the dots!fast off.", .standingSwitchOff),
        ("Turn on fast?", nil),
    ]
    for (body, refusal) in wr24SwitchControls {
        check(STI.read(body, knownModelIDs: []) == STI.Reading(tier: nil, intentText: body, refusal: refusal),
              "8t WR24 S24-1 bare switch control / " + (refusal?.rawValue ?? "question"))
    }
    let wr23AcrossLine = "astra high\t\n fast"
    let wr23S1 = STI.Reading(tier: STI.fast, intentText: "astra high", refusal: nil)
    check(STI.read(wr23AcrossLine, knownModelIDs: ["gpt-6-astra"]) == wr23S1 &&
          STI.installedSpeedFreeText(wr23AcrossLine, knownModelIDs: ["gpt-6-astra"], originalSegment: false) == wr23S1.intentText,
          "8t WR23 S23-1 S1 still crosses whitespace in both readers")

    let fence = String(repeating: "`", count: 3)
    let fencedHead = "\(sol)로"
    let fencedText = fencedHead + " 아래 표본을 분류해줘\n" + fence + "\n" +
        String(repeating: "sol 6.2 표본\n", count: 2_000) + fence
    let fencedInput = make(fencedText, tile: "claude").value
    let fencedStart = ProcessInfo.processInfo.systemUptime
    let fencedOutOfScope: Bool
    do { _ = try B.build(fencedInput); fencedOutOfScope = false }
    catch B.Failure.explicitConstraintUnavailable(let model) { fencedOutOfScope = model == sol }
    catch { fencedOutOfScope = false }
    let fencedMessage = B.explicitConstraintMessage(fencedInput, model: sol, outputLanguage: "ko")
    let fencedTime = ProcessInfo.processInfo.systemUptime - fencedStart
    let fencedLabel = "8t WR10 sentences-1 timed R1.9 fenced aliases"
    check(fencedText.utf8.count < 64_000 && fencedTime < wr10Seconds &&
          fencedOutOfScope && sentQuotes(fencedMessage) == [baseKO, quotedID] &&
          fencedMessage.contains("“\(fencedHead)” 부분만"), fencedLabel)
    assertRun(resend(fencedInput, text: baseKO + " " + fencedText, tile: codex), model: sol,
              effort: nil, tier: nil, language: "ko", label: fencedLabel + " composed RUN")
    let fencedMention = spans(fencedText, dropping: [fencedHead], label: fencedLabel).kept.joined(separator: quotedID)
    assertMention(fencedInput, text: fencedMention, paths: [claudePath, codexPath] + autoScopes,
                  language: "ko", label: fencedLabel)

    let recordText = "Now, \(sol) high: Count the sample entries.\n" +
        String(repeating: #"{"tag":"sol 6.2","n":3}"# + "\n", count: 2_000)
    let recordInput = make(recordText, tile: codex).value
    let recordStart = ProcessInfo.processInfo.systemUptime
    let recordsHeld: Bool
    do { _ = try B.build(recordInput); recordsHeld = false }
    catch B.Failure.intentUnresolved { recordsHeld = true }
    catch { recordsHeld = false }
    let recordTime = ProcessInfo.processInfo.systemUptime - recordStart
    // The build already constructs the refusal. Keep presentation/replay
    // verification separate from the single-build wall-clock contract.
    let recordMessage = B.unresolvedIntentMessage(recordInput, outputLanguage: "en")
    let recordLabel = "8t WR10 robust-1 timed R1.4 repeated quoted aliases"
    let recordAdvice = sentQuotes(recordMessage) == [highEN, quotedID] && recordMessage.contains("replace only “\(sol)”")
    check(recordText.utf8.count < 64_000 && recordTime < wr10Seconds && recordsHeld &&
          recordAdvice, recordLabel + " (build seconds: \(recordTime); hold: \(recordsHeld); advice: \(recordAdvice))")
    assertRun(resend(recordInput, text: highEN + " " + recordText, tile: codex), model: sol,
              effort: "high", tier: nil, language: "en", label: recordLabel + " composed RUN")
    let recordMention = spans(recordText, dropping: [sol], label: recordLabel).kept.joined(separator: quotedID)
    assertMention(recordInput, text: recordMention, paths: [codexPath] + autoScopes, language: "en", label: recordLabel)

    // WR11–13 lead/8u control: a non-unique literal cannot be displayed,
    // and editing just one fenced alias cannot remove the active head.
    let distinctAliases = (0..<400).map { value -> String in
        let gap = (0..<9).map { bit in (value & (1 << bit)) == 0 ? " " : "\t" }.joined()
        return "sol" + gap + "6.2\n"
    }.joined()
    let distinctBody = "\(sol) priority: Count the blank sample cards.\n" + fence + "\n" +
        sol + "\n" + distinctAliases + fence
    let distinctInput = make(distinctBody, tile: codex).value
    let distinctLabel = "8t WR11–13 distinct mention spellings"
    let distinctReading = B.v1Reading(distinctInput, outputLanguage: "en")
    if case .refused(let sentence) = distinctReading.exact {
        check(sentQuotes(sentence) == [baseEN], distinctLabel + " base RUN, no unique mention edit")
        assertRun(resend(distinctInput, text: baseEN + " " + distinctBody, tile: codex),
                  model: sol, effort: nil, tier: nil, language: "en", label: distinctLabel + " composed RUN")
    } else { check(false, distinctLabel + " first-send hold") }

    let wr16DistinctLabel = "8t WR16 robust-1 timed distinct mention spellings"
    let wr16Aliases = (0..<2_048).map { value -> String in
        let gap = (0..<11).map { bit in (value & (1 << bit)) == 0 ? " " : "\t" }.joined()
        return "sol" + gap + "6.2\n"
    }.joined()
    let wr16DistinctBody = "Now, \(sol) priority: Tally the entries in the sample register.\n" +
        fence + "\n" + sol + "\n" + wr16Aliases + fence
    let wr16DistinctInput = make(wr16DistinctBody, tile: codex).value
    let wr16DistinctStart = ProcessInfo.processInfo.systemUptime
    do {
        _ = try B.build(wr16DistinctInput)
        check(false, wr16DistinctLabel + " expected hold")
    } catch B.Failure.intentUnresolved {
        let elapsed = ProcessInfo.processInfo.systemUptime - wr16DistinctStart
        check(wr16DistinctBody.utf8.count < 64_000 &&
              elapsed < wr10Seconds, wr16DistinctLabel + " bounded build")
        FileHandle.standardError.write(Data("\(wr16DistinctLabel) build seconds: \(elapsed); starting message and replay\n".utf8))
    } catch { unexpected(error, wr16DistinctLabel) }
    let wr16DistinctMessage = B.unresolvedIntentMessage(wr16DistinctInput, outputLanguage: "en")
    check(sentQuotes(wr16DistinctMessage) == [baseEN] &&
          !wr16DistinctMessage.contains("replace only"), wr16DistinctLabel + " base RUN, no mention edit")
    assertRun(resend(wr16DistinctInput, text: baseEN + " " + wr16DistinctBody, tile: codex), model: sol,
              effort: nil, tier: nil, language: "en", label: wr16DistinctLabel + " composed RUN")

    let wr16InquiryLabel = "8t WR16 robust-2 timed effort inquiry window"
    let wr16InquiryStarted = ProcessInfo.processInfo.systemUptime
    func wr16InquiryPhase(_ phase: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - wr16InquiryStarted
        FileHandle.standardError.write(Data("\(wr16InquiryLabel): \(phase) (+\(elapsed) s)\n".utf8))
    }
    wr16InquiryPhase("preparing fixture")
    let wr16InquiryTail = "none: Count the amber tiles in the sample."
    let wr16InquiryBody = sol + String(repeating: "\n", count: 30_000) + wr16InquiryTail
    let wr16InquiryInput = make(wr16InquiryBody, tile: codex).value
    wr16InquiryPhase("starting timed hold")
    let wr16InquiryStart = ProcessInfo.processInfo.systemUptime
    let wr16InquiryRead = B.v1Reading(wr16InquiryInput, outputLanguage: "en")
    let wr16InquiryTime = ProcessInfo.processInfo.systemUptime - wr16InquiryStart
    wr16InquiryPhase("timed hold returned")
    if case .refused(let sentence) = wr16InquiryRead.exact {
        check(wr16InquiryTime < wr10Seconds && wr16InquiryRead.intent == RoutingIntent() &&
              commandQuotes(sentence) == [baseEN] && !sentence.contains("Set reasoning"),
              wr16InquiryLabel + " bounded hold, nil-effort RUN")
        wr16InquiryPhase("starting stress resend reader only")
        check(exampleBinds(resend(wr16InquiryInput, text: baseEN + " " + wr16InquiryBody, tile: codex),
                           model: sol, language: "en"), wr16InquiryLabel + " stress resend binds with no settings")
    } else { check(false, wr16InquiryLabel + " expected hold") }

    // L42: keep the long reader stress case, but send an entire short twin
    // through catalog admission. Do not trim the body of either example.
    let wr17ReplayLabel = "8t WR17 L42 blank-line catalog resend"
    let wr17ReplayBody = sol + String(repeating: "\n", count: 64) + wr16InquiryTail
    let wr17ReplayInput = make(wr17ReplayBody, tile: codex).value
    let wr17ReplayRead = B.v1Reading(wr17ReplayInput, outputLanguage: "en")
    if case .refused(let sentence) = wr17ReplayRead.exact {
        check(wr17ReplayRead.intent == RoutingIntent() &&
              commandQuotes(sentence) == [baseEN] && !sentence.contains("Set reasoning"),
              wr17ReplayLabel + " hold, nil-effort RUN")
        replaySnapshotRuns([englishBase], sentence: sentence, source: wr17ReplayInput,
                           ledger: spans(wr17ReplayBody, dropping: [], label: wr17ReplayLabel),
                           defaultPaths: [codexPath], language: "en", label: wr17ReplayLabel, phase: wr16InquiryPhase)
    } else { check(false, wr17ReplayLabel + " expected hold") }

    let wr19FrontLabel = "8t WR19 robust-1 timed front-word mention"
    let wr19FrontBody = "ok" + String(repeating: " ", count: 32_000) + "the sample index below mentions \(sol) twice."
    let wr19FrontInput = make(wr19FrontBody, tile: codex).value
    let wr19FrontStart = ProcessInfo.processInfo.systemUptime
    let wr19FrontRead = B.v1Reading(wr19FrontInput, outputLanguage: "en")
    let wr19FrontElapsed = ProcessInfo.processInfo.systemUptime - wr19FrontStart
    check(wr19FrontBody.utf8.count < 64_000 && wr19FrontElapsed < wr10Seconds &&
          wr19FrontRead.exact == .none && wr19FrontRead.intent == RoutingIntent() &&
          wr19FrontInput.serviceTierReading == nil && wr19FrontInput.serviceTierRefusal == nil,
          wr19FrontLabel + " bounded plain reader with no model, effort or tier")
    if let output = catalog(wr19FrontInput, wr19FrontLabel) {
        check(output.serviceTier == nil && nonlocal(output).count > 1, wr19FrontLabel + " ordinary Codex pool")
    }

    let maskText = "Count the samples in this table.\n" +
        String(repeating: #"{"m":"gpt-6.1-sol","v":6.25}"# + "\n", count: 1_900)
    let maskInput = make(maskText, tile: codex).value
    let maskStart = ProcessInfo.processInfo.systemUptime
    let maskHit = B.stage8tHeldPrefilterMatches(maskInput)
    let maskTime = ProcessInfo.processInfo.systemUptime - maskStart
    let maskOps = B.stage8tReaderOperations(maskInput)
    let maskReading = B.v1Reading(maskInput, outputLanguage: "en")
    check(maskText.utf8.count < 64_000 && maskTime < wr10Seconds && !maskHit && maskOps.heldRegexScans == 0 &&
          maskOps.continuationSplits == 0 && maskOps.boundaryProjections == 0 &&
          maskReading.exact == .none && maskReading.intent == RoutingIntent.parse(maskText),
          "8t WR10 robust-2 many known quoted IDs miss the held prefilter")

    let falseHit = "6.2 솔루션 자료에서 제목만 추려줘"
    for amendment in [false, true] {
        let text = amendment ? ExecutionSteering.continuation(original: falseHit, correction: "speed: fast") : "speed: fast, " + falseHit
        let source = make(text, tile: codex).value
        let ops = B.stage8tReaderOperations(source)
        let reading = B.v1Reading(source, outputLanguage: "ko")
        check(source.intentText != nil && source.serviceTierReading == STI.fast && reading.exact == .none &&
              reading.intent == RoutingIntent() && ops.heldRegexScans == 0 &&
              ops.continuationSplits == (amendment ? 1 : 0) && ops.boundaryProjections == 0,
              "8t WR10 unchanged-2 no second scan or split / \(amendment ? "amendment" : "tile")")
    }

    print("  8t held reader grid: \(cells) legacy cells plus marked Auto, examples and controls")
}
