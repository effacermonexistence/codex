import Foundation
import OS1Context

/// Synthetic sources only. Exercises discovery and the existing retrieval
/// authority independently; no provider, live store, or app action is used.
func rccProviderContextViewSelfTest() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("os1-provider-context-view-fixture-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: root) }
    var checks = 0
    func check(_ condition: Bool, _ label: String) throws {
        guard condition else { throw OS1Error.message("Provider-context-view fixture: " + label) }
        checks += 1
    }
    func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    func object(_ text: String) throws -> [String: Any] {
        guard let result = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw OS1Error.message("Provider-context-view fixture: expected JSON object")
        }
        return result
    }
    func eligible(_ surface: String = "codex", scope: RCCRuntimeContract.Scope = .readOnly,
                  tools: [String] = ["read", "execute"], isolated: Bool = false,
                  quality: Bool = false, chat: Bool = false) -> Bool {
        rccProviderContextViewEligible(surface: surface, scope: scope, tools: tools,
            isolatedHome: isolated, localQualityProfile: quality, chatLane: chat)
    }
    try check(eligible(), "normal read/execute Codex lane is eligible")
    try check(!eligible("claude"), "Claude lane is excluded")
    try check(!eligible(scope: .workspaceWrite), "write lane is excluded")
    try check(!eligible(tools: ["execute"]), "missing native read is excluded")
    try check(!eligible(tools: ["read"]), "missing native execute is excluded")
    try check(!eligible(isolated: true), "isolated HOME lane is excluded")
    try check(!eligible(quality: true), "confined local-quality profile is excluded")
    try check(!eligible(chat: true), "tool-free chat lane is excluded")
    let conversation = UUID(), id = conversation.uuidString.lowercased(), peer = UUID().uuidString.lowercased()
    let eligibleIDs = [id, peer] + (0..<258).map { _ in UUID().uuidString.lowercased() }
    let workspace = root.appendingPathComponent("synthetic-workspace").path
    let hidden = "RAW_ARCHIVE_AND_HIDDEN_REASONING_SENTINEL"
    let rows: [[String: String]] = [
        ["role": "user", "text": "PRIOR_VISIBLE_SENTINEL"],
        ["role": "assistant", "text": hidden],
        ["role": "user", "text": "CURRENT_REQUEST_SENTINEL"]
    ]
    let archiveBytes = try json(["id": id, "workspace": workspace, "messages": rows, "privateDraft": hidden])
    let reference = try MemoryPaging.archiveConversation(raw: archiveBytes, sessionID: id, workspace: workspace,
        messageCount: rows.count, allowedSessionIDs: eligibleIDs, root: root)
    let store = SourceContextStore(root: root)
    let capabilityBefore = try store.read(reference.snapshot)
    let capabilityPath = store.url(for: reference.snapshot)
    let source = try store.write(Data("VISIBLE_SOURCE_REFERENCE_SENTINEL".utf8))
    let task = TaskContext(conversationID: conversation, objective: .init(requestText: "CURRENT_REQUEST_SENTINEL"))
    var original = try object(SessionHandoff(transcript: "literal allowedSessionIDs must stay", source: source,
        taskContext: task, memoryPaging: reference, priorMessageCount: 2).encoded())
    original["unknownTop"] = ["allowedSessionIDs": ["STRING_KEY_COLLISION_SENTINEL"], "verbatim": "  keep\r\n spaces  "]
    var paging = original["memoryPaging"] as! [String: Any]
    paging["unknownNested"] = ["allowedSessionIDs": ["NESTED_COLLISION_SENTINEL"]]
    original["memoryPaging"] = paging
    let raw = String(decoding: try json(original), as: UTF8.self)
    let scopeDirectory = root.appendingPathComponent("model-memory-scopes", isDirectory: true)

    for (input, eligible) in [(nil as String?, true), ("legacy exact transcript", true), ("{bad JSON", true),
                              (raw, false), (try SessionHandoff(transcript: "no paging", source: nil).encoded(), true)] {
        let result = rccProviderContextView(context: input, eligible: eligible, root: root)
        try check(result.text == input && result.receipt == nil, "non-applicable input returns exact raw context")
    }
    try check(!fm.fileExists(atPath: scopeDirectory.path), "non-applicable path creates no discovery artifact")

    let execution = UUID().uuidString.lowercased()
    let manifest = try MemoryPaging.prepare(reference: reference, executionID: execution, root: root)
    let manifestPath = try MemoryPaging.manifestURL(executionID: execution, root: root)
    let manifestBefore = try Data(contentsOf: manifestPath)
    let peerMessage = "PEER_EXACT_MESSAGE_SENTINEL"
    try MemoryPaging.recordMessage(sessionID: peer, messageID: "peer-message", speaker: "user", text: peerMessage,
        timestamp: Date(), workspace: workspace, root: root)
    let result = rccProviderContextView(context: raw, eligible: true, root: root)
    guard let viewText = result.text, let receipt = result.receipt else {
        throw OS1Error.message("Provider-context-view fixture: eligible 260-session scope was not projected")
    }
    try check(viewText.hasPrefix("OS1_MODEL_CONTEXT_VIEW_V1\n"), "view has distinct non-transport prefix")
    let view = try object(String(viewText.dropFirst("OS1_MODEL_CONTEXT_VIEW_V1\n".count)))
    let projected = view["context"] as! [String: Any]
    var expected = original, expectedPaging = original["memoryPaging"] as! [String: Any]
    expectedPaging.removeValue(forKey: "allowedSessionIDs"); expected["memoryPaging"] = expectedPaging
    try check(try json(projected) == json(expected), "only the structural memoryPaging.allowedSessionIDs field changes")
    try check((projected["memoryPaging"] as? [String: Any])?["allowedSessionIDs"] == nil,
              "model view omits the 260-ID enumeration")
    try check(!viewText.contains(peer) && !viewText.contains(eligibleIDs.last!), "peer and other eligible IDs are absent from initial prompt")
    try check(try store.read(reference.snapshot) == capabilityBefore, "original capability bytes and hash remain unchanged")
    try check(try Data(contentsOf: manifestPath) == manifestBefore && manifest.allowedSessionIDs == eligibleIDs,
              "execution manifest and original authorization set remain unchanged")
    try check(receipt.rawContextBytes == raw.utf8.count && receipt.modelContextBytes == viewText.utf8.count &&
              receipt.rawContextBytes - receipt.modelContextBytes > 8_000, "receipt reports actual UTF-8 byte reduction, not tokens")
    try check(receipt.rawContextSHA256 == SourceContextStore.digest(Data(raw.utf8)) &&
              receipt.modelContextSHA256 == SourceContextStore.digest(Data(viewText.utf8)), "context receipt hashes match actual texts")

    let smallReference = try MemoryPaging.archiveConversation(raw: archiveBytes, sessionID: id, workspace: workspace,
        messageCount: rows.count, allowedSessionIDs: [id], root: root)
    let smallRaw = try SessionHandoff(transcript: "small", source: nil, memoryPaging: smallReference, priorMessageCount: 2).encoded()
    let discoveryFiles = scopeDirectory.appendingPathComponent("source-snapshots", isDirectory: true)
    let filesBeforeSmall = try fm.contentsOfDirectory(atPath: discoveryFiles.path).sorted()
    let small = rccProviderContextView(context: smallRaw, eligible: true, root: root)
    let filesAfterSmall = try fm.contentsOfDirectory(atPath: discoveryFiles.path).sorted()
    try check(small.text == smallRaw && small.receipt == nil && filesBeforeSmall == filesAfterSmall,
              "non-shrinking small scope keeps exact raw context and writes no artifact")

    // Generic permitted file read, not an invented memory-discovery API.
    let discoveryPath = URL(fileURLWithPath: receipt.metadataPath)
    let discoveryBytes = try Data(contentsOf: discoveryPath)
    try check(SourceContextStore.digest(discoveryBytes) == receipt.metadataSHA256, "native-readable discovery artifact verifies by hash")
    let metadata = try JSONDecoder().decode(RCCProviderContextScopeMetadata.self, from: discoveryBytes)
    try check(metadata.eligibleSessionIDs == eligibleIDs && metadata.defaultConversationID == id &&
              metadata.projectID == reference.projectID && metadata.eligibleSessionCount == 260 &&
              metadata.originalCapabilitySHA256 == reference.snapshot.sha256, "metadata preserves the exact original eligible scope")
    let metadataObject = try JSONSerialization.jsonObject(with: discoveryBytes) as! [String: Any]
    try check(Set(metadataObject.keys) == Set(["format", "defaultConversationID", "projectID", "eligibleSessionCount",
                                            "eligibleSessionIDs", "originalCapabilitySHA256"]), "metadata contains scope-only fields")
    let metadataText = String(decoding: discoveryBytes, as: UTF8.self)
    for forbidden in [hidden, "opaqueArchive", "rawSHA256", "item", "messages", capabilityPath.path, reference.snapshot.id.uuidString.lowercased()] {
        try check(!metadataText.contains(forbidden), "discovery does not disclose archive capability internals: " + String(forbidden.prefix(32)))
    }
    let discoveryAttributes = try fm.attributesOfItem(atPath: discoveryPath.path)
    let directoryAttributes = try fm.attributesOfItem(atPath: scopeDirectory.path)
    try check((discoveryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o600 &&
              (directoryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700 &&
              discoveryPath.resolvingSymlinksInPath() == discoveryPath.standardizedFileURL, "metadata is private and not a symlink")
    guard let discoveredPeer = metadata.eligibleSessionIDs.first(where: { $0 != metadata.defaultConversationID }) else {
        throw OS1Error.message("Provider-context-view fixture: peer discovery failed")
    }
    let retrieved = try MemoryPaging.retrieve(manifest, kind: .exactQuote, text: nil,
        sessionID: discoveredPeer, messageID: "peer-message", root: root)
    try check(retrieved.hits.count == 1 && retrieved.hits.first?.text == peerMessage,
              "peer discovered only through metadata remains retrievable by existing capability")
    let budgetPath = manifestPath.appendingPathExtension("budget.json")
    let budgetBefore = try Data(contentsOf: budgetPath)
    var foreignRejected = false
    do { _ = try MemoryPaging.retrieve(manifest, kind: .thread, text: nil, sessionID: UUID().uuidString.lowercased(), root: root) }
    catch { foreignRejected = true }
    let budgetAfterForeign = try Data(contentsOf: budgetPath)
    try check(foreignRejected && budgetAfterForeign == budgetBefore,
              "foreign session is rejected without budget consumption")
    var forged = try JSONSerialization.jsonObject(with: manifestBefore) as! [String: Any]
    forged["retrievalBudgetTokens"] = manifest.retrievalBudgetTokens + 1
    let forgedManifest = try JSONDecoder().decode(MemoryExecutionManifest.self, from: json(forged))
    var forgedRejected = false
    do { _ = try MemoryPaging.retrieve(forgedManifest, kind: .thread, text: nil, root: root) }
    catch { forgedRejected = true }
    let budgetAfterForgery = try Data(contentsOf: budgetPath)
    try check(forgedRejected && budgetAfterForgery == budgetBefore,
              "discovery cannot replace the persisted retrieval budget")

    func rawWith(_ replacement: [String: Any]) throws -> String {
        var copy = original; copy["memoryPaging"] = replacement
        return String(decoding: try json(copy), as: UTF8.self)
    }
    var corrupt = paging, snapshot = paging["snapshot"] as! [String: Any]
    snapshot["sha256"] = String(repeating: "0", count: 64); corrupt["snapshot"] = snapshot
    var widened = paging; widened["allowedSessionIDs"] = eligibleIDs + [UUID().uuidString.lowercased()]
    var malformed = paging; malformed["allowedSessionIDs"] = ["not-a-uuid"]
    for bad in [try rawWith(corrupt), try rawWith(widened), try rawWith(malformed)] {
        let fallback = rccProviderContextView(context: bad, eligible: true, root: root)
        try check(fallback.text == bad && fallback.receipt == nil, "corrupt or invalid scope preserves exact raw context")
    }

    // Raw original, capability receipt, and derivative directory symlinks
    // must all fail closed to the exact original context.
    let originalCapabilityObject = try JSONSerialization.jsonObject(with: capabilityBefore) as! [String: Any]
    let archivedItem = try JSONDecoder().decode(EpisodicMemoryItem.self, from: json(originalCapabilityObject["item"]!))
    let archivePath = MemoryPaging.store(root: root).originalURL(for: archivedItem)
    let savedArchive = root.appendingPathComponent("raw-archive-saved.raw")
    try fm.moveItem(at: archivePath, to: savedArchive)
    try fm.createSymbolicLink(at: archivePath, withDestinationURL: savedArchive)
    let symlinkArchive = rccProviderContextView(context: raw, eligible: true, root: root)
    try check(symlinkArchive.text == raw && symlinkArchive.receipt == nil, "symlink raw archive falls back")
    try fm.removeItem(at: archivePath); try fm.moveItem(at: savedArchive, to: archivePath)
    let savedCapability = root.appendingPathComponent("capability-saved.json")
    try fm.moveItem(at: capabilityPath, to: savedCapability)
    try fm.createSymbolicLink(at: capabilityPath, withDestinationURL: savedCapability)
    let symlinkCapability = rccProviderContextView(context: raw, eligible: true, root: root)
    try check(symlinkCapability.text == raw && symlinkCapability.receipt == nil, "symlink original capability falls back")
    try fm.removeItem(at: capabilityPath); try fm.moveItem(at: savedCapability, to: capabilityPath)
    let savedScopes = root.appendingPathComponent("model-memory-scopes-saved", isDirectory: true)
    try fm.moveItem(at: scopeDirectory, to: savedScopes)
    try fm.createSymbolicLink(at: scopeDirectory, withDestinationURL: savedScopes)
    let symlinkScopes = rccProviderContextView(context: raw, eligible: true, root: root)
    try check(symlinkScopes.text == raw && symlinkScopes.receipt == nil, "symlink derivative directory falls back")
    try fm.removeItem(at: scopeDirectory); try fm.moveItem(at: savedScopes, to: scopeDirectory)
    let capabilityAfter = try store.read(reference.snapshot), manifestAfter = try Data(contentsOf: manifestPath)
    let archiveAfter = try MemoryPaging.store(root: root).read(archivedItem)
    try check(capabilityAfter == capabilityBefore && manifestAfter == manifestBefore && archiveAfter == archiveBytes,
              "all projection and rejection paths preserve original capability and manifest")
    print("OS-1 provider context view: \(checks) checks OK; model calls 0; original memory authority preserved")
}
