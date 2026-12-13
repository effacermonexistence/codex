import Darwin
import Foundation
import OS1Context

/// Injected metadata readers and isolated timing directories only. No live
/// account, native CLI, model, credential, or HOME store is inspected.
func runRCCNativePreparationFixtures() throws {
    var checks = 0
    func check(_ value: Bool, _ label: String) throws {
        guard value else { throw NSError(domain: "RCCNativePreparationFixture", code: 1,
            userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    func rejects(_ label: String, _ operation: () throws -> Void) throws {
        do { try operation() } catch { checks += 1; return }
        throw NSError(domain: "RCCNativePreparationFixture", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "not rejected: " + label])
    }
    enum ProbeFailure: Error { case selectedReaderFailed }
    var codexReads = 0, claudeReads = 0, claudeQuotaReads = 0
    let codex = try RCCNativePreparation.collect(provider: "codex", codex: {
        codexReads += 1; return "fresh-codex-catalog-and-quota"
    }, claude: {
        claudeReads += 1; claudeQuotaReads += 1
        return (models: "fresh-claude-catalog", quota: "fresh-claude-quota")
    })
    try check(codexReads == 1 && claudeReads == 0 && claudeQuotaReads == 0,
              "selected Codex never probes unrelated Claude inventory or quota")
    try check(codex.codex == "fresh-codex-catalog-and-quota" && codex.claude == nil,
              "selected Codex observation retained unchanged; unselected provider remains absent")
    codexReads = 0; claudeReads = 0; claudeQuotaReads = 0
    let claude = try RCCNativePreparation.collect(provider: "claude", codex: {
        codexReads += 1; return "fresh-codex-catalog-and-quota"
    }, claude: {
        claudeReads += 1; claudeQuotaReads += 1
        return (models: "fresh-claude-catalog", quota: "fresh-claude-quota")
    })
    try check(codexReads == 0 && claudeReads == 1 && claudeQuotaReads == 1,
              "selected Claude never probes unrelated Codex inventory or quota")
    try check(claude.codex == nil && claude.claude?.models == "fresh-claude-catalog" &&
              claude.claude?.quota == "fresh-claude-quota", "selected Claude observations retained unchanged")
    for provider in ["auto", "local", "chatgpt", "", "Codex"] {
        var reads = 0
        try rejects("unknown provider has no metadata authority: " + provider) {
            _ = try RCCNativePreparation.collect(provider: provider,
                codex: { reads += 1; return 1 }, claude: { reads += 1; return 2 })
        }
        try check(reads == 0, "invalid provider dispatches no metadata reader")
    }
    for selected in ["codex", "claude"] {
        var otherReads = 0
        do {
            _ = try RCCNativePreparation.collect(provider: selected, codex: { () throws -> Int in
                if selected == "codex" { throw ProbeFailure.selectedReaderFailed }
                otherReads += 1; return 1
            }, claude: { () throws -> Int in
                if selected == "claude" { throw ProbeFailure.selectedReaderFailed }
                otherReads += 1; return 2
            })
            throw NSError(domain: "RCCNativePreparationFixture", code: 3)
        } catch ProbeFailure.selectedReaderFailed {
            try check(otherReads == 0, "selected provider failure is preserved, never substituted")
        }
    }

    // Only new, observed catalog evidence permits configuration repair. An
    // authorization/credential/transport error must hold the selected tuple.
    for finished in [false, true] {
        for dispatched in [false, true] {
            for scope in [RCCRuntimeContract.Scope.readOnly, .workspaceWrite] {
                for quota in [false, true] {
                    for unchanged in [false, true] {
                        let original = RCCNativeAttemptOutcome.failure(knownFinishedCandidate: finished,
                            dispatched: dispatched, scope: scope, quotaRejectedBeforeExecution: quota,
                            workspaceUnchanged: unchanged)
                        for observedNegative in [false, true] {
                            let revised = RCCNativePreparation.preserveFailureBoundary(original,
                                knownFinishedCandidate: finished, dispatched: dispatched,
                                catalogProvedUnavailable: observedNegative)
                            let unchangedReason = finished || dispatched ||
                                original.error == RCCNativeAttemptOutcome.providerQuotaRejectedBeforeExecution
                            let expected = unchangedReason ? original.error : observedNegative ?
                                RCCNativeAttemptOutcome.verifiedConfigurationUnavailable : RCCNativeAttemptOutcome.preDispatchFailed
                            try check(revised.error == expected, "typed predispatch cause respects observed boundary")
                            try check(revised.status == original.status && revised.dispatchStage == original.dispatchStage &&
                                revised.sideEffects == original.sideEffects, "cause repair never upgrades execution or effects")
                        }
                    }
                }
            }
        }
    }
    for legacyReason in [RCCNativeAttemptOutcome.configurationUnavailable, RCCNativeAttemptOutcome.authorizationRefused] {
        let legacy = RCCNativeAttemptOutcome.Report(status: .failed, dispatchStage: .notDispatched,
            sideEffects: .none, error: legacyReason)
        let held = RCCNativePreparation.preserveFailureBoundary(legacy, knownFinishedCandidate: false,
            dispatched: false, catalogProvedUnavailable: false)
        try check(held.error == "native_pre_dispatch_failed" && legacy.error == legacyReason,
            "opaque authorization refusal cannot become catalog evidence; original report immutable")
    }
    try check(RCCNativeAttemptOutcome.verifiedConfigurationUnavailable != RCCNativeAttemptOutcome.configurationUnavailable,
              "new verified catalog label is not the historical mixed authorization/configuration label")

    let base = FileManager.default.temporaryDirectory.appendingPathComponent("os1-native-preparation-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let root = base.resolvingSymlinksInPath().standardizedFileURL
    defer { try? FileManager.default.removeItem(at: root) }
    let taskID = UUID().uuidString.lowercased(), configuration = String(repeating: "a", count: 64)
    func timing(attempt: String = UUID().uuidString.lowercased(), node: String = "worker_1") throws -> RCCNativePreparationTiming {
        try RCCNativePreparationTiming(taskID: taskID, nodeID: node, attemptID: attempt,
            configurationSHA256: configuration, sourceFingerprint: String(repeating: "b", count: 64), provider: "codex")
    }
    func privateDirectory(_ name: String) throws -> URL {
        let target = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return target
    }
    let valid = try timing()
    for phase in [RCCNativePreparationTiming.Phase.inventoryStarted, .inventoryReady, .authorizationStarted,
                  .authorizationReady, .workspaceHashStarted, .workspaceHashReady, .executeStarted,
                  .executeReturned, .receiptPersistStarted, .receiptPersisted] { valid.mark(phase) }
    let file = try valid.persist(root: root, receiptPersisted: true, executionStatus: "succeeded", executionVerified: true)
    let data = try Data(contentsOf: file), json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    let record = try decoder.decode(RCCNativePreparationTiming.Record.self, from: data)
    try check(record.taskID == taskID && record.nodeID == "worker_1" && record.configurationSHA256 == configuration &&
              record.sourceFingerprint == String(repeating: "b", count: 64) && record.provider == "codex",
              "timing record has exact task/node/attempt/config/source/provider binding")
    try check(Set(json.keys) == ["schema", "task_id", "node_id", "attempt_id", "configuration_sha256", "source_fingerprint",
        "provider", "started_at", "receipt_persisted", "execution_status", "execution_verified", "marks"],
        "timing record contains no prompt, output, auth value, or arbitrary field")
    try check(record.receiptPersisted && record.executionStatus == "succeeded" && record.executionVerified &&
              record.marks.count == 11 && zip(record.marks, record.marks.dropFirst()).allSatisfy { $0.elapsedMS <= $1.elapsedMS },
              "phases are bounded monotonic diagnostics, separate from execution authority")
    try check(record.failure == nil, "old schema-one timing without failure remains decodable")
    let fileMode = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber).intValue
    let directoryMode = (try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as! NSNumber).intValue
    try check(fileMode == 0o600 && directoryMode == 0o700, "private timing file and directory modes")
    try rejects("duplicate attempt cannot overwrite earlier timing") {
        _ = try valid.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    }
    try check(try Data(contentsOf: file) == data, "duplicate write preserves original bytes")
    let failed = try timing()
    failed.mark(.inventoryStarted); failed.mark(.attemptFailed); failed.mark(.receiptPersistStarted)
    let failedFile = try failed.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    let failedRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: failedFile))
    try check(!failedRecord.receiptPersisted && failedRecord.executionStatus == "failed" && !failedRecord.executionVerified &&
              failedRecord.marks.contains { $0.phase == .attemptFailed }, "failed native preparation remains failed in timings")
    let uncertainFile = try timing().persist(root: root, receiptPersisted: true,
        executionStatus: "effects_uncertain", executionVerified: false)
    let uncertainRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: uncertainFile))
    try check(uncertainRecord.executionStatus == "effects_uncertain" && !uncertainRecord.executionVerified,
              "uncertain native outcome stays uncertain, not invented failure or success")
    let bounded = try timing()
    for _ in 0..<100 { bounded.mark(.inventoryStarted) }
    let boundedFile = try bounded.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    try check(try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: boundedFile)).marks.count == 32,
              "diagnostic mark count cannot grow unbounded")
    // 8s 8S-L3: the two writer-close phases round-trip under their frozen names, in their order; the 32-mark cap
    // and the 8,192-byte cap are unchanged by them.
    let writer = try timing()
    for phase in [RCCNativePreparationTiming.Phase.executeStarted, .writerCloseStarted, .writerClosed, .executeReturned] {
        writer.mark(phase)
    }
    let writerBytes = try Data(contentsOf: try writer.persist(root: root, receiptPersisted: true,
        executionStatus: "succeeded", executionVerified: true))
    let writerMarks = (try JSONSerialization.jsonObject(with: writerBytes) as! [String: Any])["marks"] as! [[String: Any]]
    let writerRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: writerBytes)
    try check(writerMarks.compactMap { $0["phase"] as? String } ==
              ["adapter_entered", "execute_started", "writer_close_started", "writer_closed", "execute_returned"] &&
              writerRecord.marks.map(\.phase) == [.adapterEntered, .executeStarted, .writerCloseStarted, .writerClosed, .executeReturned],
              "writer_close_started and writer_closed round-trip in order with their frozen names")
    let writerBounded = try timing()
    for _ in 0..<40 { writerBounded.mark(.writerCloseStarted); writerBounded.mark(.writerClosed) }
    let writerBoundedBytes = try Data(contentsOf: try writerBounded.persist(root: root, receiptPersisted: false,
        executionStatus: "failed", executionVerified: false))
    let writerBoundedRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: writerBoundedBytes)
    try check(writerBoundedBytes.count <= 8_192 && writerBoundedRecord.marks.count == 32,
              "writer-close marks stay within the unchanged 32-mark and 8,192-byte caps")
    // 8t H4: round-trip each gate outcome separately, after writer_closed when an owned writer was timed.
    let readerPhases: [(RCCNativePreparationTiming.Phase, String)] = [
        (.persistedReaderSkipped, "persisted_reader_skipped"),
        (.persistedReaderStarted, "persisted_reader_started")
    ]
    for (phase, label) in readerPhases {
        let trace = try timing()
        for mark in [RCCNativePreparationTiming.Phase.executeStarted, .writerCloseStarted, .writerClosed, phase] {
            trace.mark(mark)
        }
        trace.recordFailure(category: .localCheck)
        let bytes = try Data(contentsOf: try trace.persist(root: root, receiptPersisted: true,
            executionStatus: "failed", executionVerified: false))
        let marks = (try JSONSerialization.jsonObject(with: bytes) as! [String: Any])["marks"] as! [[String: Any]]
        let record = try decoder.decode(RCCNativePreparationTiming.Record.self, from: bytes)
        try check(phase.rawValue == label && RCCNativePreparationTiming.Phase(rawValue: label) == phase &&
                  marks.compactMap { $0["phase"] as? String } ==
                    ["adapter_entered", "execute_started", "writer_close_started", "writer_closed", label] &&
                  record.marks.map(\.phase) == [.adapterEntered, .executeStarted, .writerCloseStarted, .writerClosed, phase] &&
                  record.failure?.phase == phase,
                  "\(label) round-trips after writer_closed without its counterpart, including as a failure phase")
    }
    let failureCases: [(RCCNativePreparationTiming.Phase, RCCNativePreparationTiming.ErrorCategory, Int?, Int)] = [
        (.inventoryStarted, .localCheck, nil, 1),
        (.credentialStarted, .localCheck, nil, 2),
        (.deviceIdentityStarted, .localCheck, nil, 3),
        (.authorizationHTTPStarted, .urlTransport, nil, -1001),
        (.authorizationHTTPStarted, .decoding, nil, 4),
        (.authorizationHTTPStarted, .cancelled, nil, -999),
        (.ticketVerificationStarted, .localCheck, nil, 5),
        (.executeStarted, .other, nil, 6)
    ] + [400, 401, 403, 429, 500, 503].map { (.authorizationHTTPStarted, .httpService, $0, 7) }
    for (phase, category, status, code) in failureCases {
        let trace = try timing()
        trace.mark(.authorizationStarted); trace.mark(phase)
        let injected = NSError(domain: "PRIVATE_AUTH_DOMAIN", code: code, userInfo: [
            NSLocalizedDescriptionKey: "PRIVATE_AUTH_MESSAGE", "token": "PRIVATE_TOKEN",
            "url": "https://private.invalid/PRIVATE_URL", "body": "PRIVATE_RESPONSE_BODY"
        ])
        trace.recordFailure(category: category, httpStatus: status, nsErrorCode: injected.code)
        trace.mark(.attemptFailed)
        trace.recordFailure(category: .other, httpStatus: 599, nsErrorCode: 99)
        trace.mark(.receiptPersistStarted)
        let target = try trace.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
        let bytes = try Data(contentsOf: target)
        let decoded = try decoder.decode(RCCNativePreparationTiming.Record.self, from: bytes)
        try check(decoded.failure?.phase == phase && decoded.failure?.category == category &&
            decoded.failure?.httpStatus == status && decoded.failure?.nsErrorCode == code,
            "injected phase/error has first-failure origin, not receipt-persistence phase")
        let object = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        let diagnostic = object["failure"] as! [String: Any]
        let expectedKeys: Set<String> = status == nil ? ["phase", "category", "ns_error_code"] :
            ["phase", "category", "http_status", "ns_error_code"]
        try check(Set(diagnostic.keys) == expectedKeys, "diagnostic accepts only finite enums and bounded numeric codes")
        try check(!String(decoding: bytes, as: UTF8.self).contains("PRIVATE_"),
            "NSError domain, secret, message, body and URL are never serialized")
        try check(decoded.executionStatus == "failed" && !decoded.executionVerified && !decoded.receiptPersisted,
            "diagnostics do not upgrade failed execution")
    }
    for (status, code) in [(99, Int.min), (600, Int.max)] {
        let trace = try timing()
        trace.recordFailure(category: .other, httpStatus: status, nsErrorCode: code)
        let target = try trace.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
        let decoded = try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: target))
        try check(decoded.failure?.phase == .adapterEntered && decoded.failure?.httpStatus == nil &&
            decoded.failure?.nsErrorCode == nil, "out-of-bound codes omitted; unknown phase does not become invented phase")
    }
    try rejects("invalid node path rejected before timing file creation") { _ = try timing(node: "../secret") }
    try rejects("invalid status cannot become arbitrary diagnostic text") {
        _ = try timing().persist(root: root, receiptPersisted: false, executionStatus: "arbitrary-secret", executionVerified: false)
    }
    let openRoot = try privateDirectory("world-readable")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: openRoot.path)
    try rejects("world-readable root rejected rather than silently fixed") {
        _ = try timing().persist(root: openRoot, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    }
    let alias = root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
    try rejects("root alias rejected") {
        _ = try timing().persist(root: alias, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    }
    let diverted = try privateDirectory("diverted"), other = try privateDirectory("other")
    try FileManager.default.createSymbolicLink(at: diverted.appendingPathComponent("native-timings"), withDestinationURL: other)
    try rejects("timing directory alias rejected") {
        _ = try timing().persist(root: diverted, receiptPersisted: false, executionStatus: "failed", executionVerified: false)
    }
    try check(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty, "no write through directory alias")
    let occupiedAttempt = UUID().uuidString.lowercased(), occupied = root.appendingPathComponent("native-timings/" + occupiedAttempt + ".json")
    try FileManager.default.createSymbolicLink(at: occupied, withDestinationURL: file)
    try rejects("existing attempt-file alias rejected") {
        _ = try timing(attempt: occupiedAttempt).persist(root: root, receiptPersisted: true,
            executionStatus: "succeeded", executionVerified: true)
    }
    try check(try Data(contentsOf: file) == data, "file alias target remains unchanged")
    print("RCC selected native preparation/timing: \(checks) checks PASS; native/provider/model calls 0")
}
