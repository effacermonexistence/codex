import Darwin
import Foundation
import OS1Context

/// A model-input view, never a replacement HostContext or SessionHandoff.
/// Only a caller that has verified native file-read availability opts in.
struct RCCProviderContextView {
    let text: String?
    let receipt: RCCProviderContextViewReceipt?
}

/// The discovery file is outside a confined local-quality checkout. Do not
/// emit its locator into a lane that cannot use the existing native file tools.
func rccProviderContextViewEligible(surface: String, scope: RCCRuntimeContract.Scope, tools: [String],
                                    isolatedHome: Bool, localQualityProfile: Bool, chatLane: Bool) -> Bool {
    surface == "codex" && scope == .readOnly && tools.contains("read") && tools.contains("execute") &&
        !isolatedHome && !localQualityProfile && !chatLane
}

/// Observed UTF-8 sizes and artifact identity, not a tokenizer or quality claim.
struct RCCProviderContextViewReceipt: Codable {
    let schema: Int
    let kind: String
    let rawContextSHA256: String
    let modelContextSHA256: String
    let rawContextBytes: Int
    let modelContextBytes: Int
    let eligibleSessionCount: Int
    let metadataPath: String
    let metadataSHA256: String
}

/// Deliberately excludes the capability's EpisodicMemoryItem, raw archive
/// locator, messages, and any execution or authentication information.
struct RCCProviderContextScopeMetadata: Codable, Equatable {
    let format: String
    let defaultConversationID: String
    let projectID: String
    let eligibleSessionCount: Int
    let eligibleSessionIDs: [String]
    let originalCapabilitySHA256: String
}

private struct RCCProviderContextCapabilityScope: Decodable {
    let conversationID: String
    let projectID: String
    let allowedSessionIDs: [String]
}

private enum RCCProviderContextViewFailure: Error { case invalid }

/// Check the lexical path before SourceContextStore's initializer resolves it.
/// Existing directories are checked, not chmod'ed or silently replaced.
private func rccProviderContextPrivateDirectory(_ url: URL, create: Bool) throws {
    let fm = FileManager.default
    guard url.isFileURL, url.path.hasPrefix("/"),
          url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path else {
        throw RCCProviderContextViewFailure.invalid
    }
    if create && !fm.fileExists(atPath: url.path) {
        try fm.createDirectory(at: url, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
    }
    let attributes = try fm.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeDirectory,
          (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
          (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
          url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path else {
        throw RCCProviderContextViewFailure.invalid
    }
}

/// Preserve the raw context on every non-applicable or failed optimization.
/// The caller must run its protected-material scan on RAW context first.
/// This function neither creates a memory execution nor claims MCP exists.
func rccProviderContextView(context: String?, eligible: Bool,
                            root: URL = MemoryPaging.defaultRoot) -> RCCProviderContextView {
    let unchanged = RCCProviderContextView(text: context, receipt: nil)
    guard eligible, let context, context.utf8.count <= 190_000,
          let data = context.data(using: .utf8),
          var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let format = object["format"] as? String, SessionHandoff.acceptedFormats.contains(format),
          var paging = object["memoryPaging"] as? [String: Any],
          let handoff = try? SessionHandoff.decode(context), let reference = handoff.memoryPaging,
          rccSourceHistory(handoff: handoff, root: root).verified else { return unchanged }
    do {
        // Reuse the existing source-history verifier above. This additional
        // read binds the discovery data to exactly the same immutable receipt;
        // it is not a second, weaker authorization mechanism.
        let source = SourceContextStore(root: root)
        let capabilityBytes = try source.read(reference.snapshot)
        let scope = try JSONDecoder().decode(RCCProviderContextCapabilityScope.self, from: capabilityBytes)
        guard scope.conversationID == reference.conversationID, scope.projectID == reference.projectID,
              scope.allowedSessionIDs == reference.allowedSessionIDs,
              paging["allowedSessionIDs"] as? [String] == scope.allowedSessionIDs else { return unchanged }

        let metadata = RCCProviderContextScopeMetadata(format: "os1-model-memory-scope-metadata-v1",
            defaultConversationID: scope.conversationID, projectID: scope.projectID,
            eligibleSessionCount: scope.allowedSessionIDs.count, eligibleSessionIDs: scope.allowedSessionIDs,
            originalCapabilitySHA256: reference.snapshot.sha256)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let metadataBytes = try encoder.encode(metadata)

        // Edit this exact structural field only. Unknown fields, including
        // identically named keys in other objects or strings, survive intact.
        paging.removeValue(forKey: "allowedSessionIDs")
        object["memoryPaging"] = paging
        func modelText(metadataURL: URL, sha256: String) throws -> String {
            let view: [String: Any] = [
                "viewFormat": "os1-model-context-view-v1",
                "context": object,
                "memoryScopeDiscovery": [
                    "kind": "private_metadata_file_sha256",
                    "eligibleSessionCount": metadata.eligibleSessionCount,
                    "path": metadataURL.path,
                    "sha256": sha256,
                    "boundary": "Eligible-session identifiers only. Read with existing permitted native file tools when needed and verify SHA-256. This metadata grants no authority, exposes no raw archive, and does not assert a memory MCP or new API."
                ]
            ]
            let bytes = try JSONSerialization.data(withJSONObject: view, options: [.sortedKeys, .withoutEscapingSlashes])
            return "OS1_MODEL_CONTEXT_VIEW_V1\n" + String(decoding: bytes, as: UTF8.self)
        }

        // Write only the metadata derivative into a separate private store.
        // Do not hand the model the original capability receipt: its item field
        // locates the opaque raw conversation archive.
        let directory = root.appendingPathComponent("model-memory-scopes", isDirectory: true)
        // SourceContextStore uses a fixed-length UUID filename. Size the exact
        // JSON shape first so a small non-shrinking scope writes no derivative.
        let placeholder = directory.appendingPathComponent("source-snapshots/00000000-0000-0000-0000-000000000000.json")
        let metadataSHA256 = SourceContextStore.digest(metadataBytes)
        guard try modelText(metadataURL: placeholder, sha256: metadataSHA256).utf8.count < data.count else { return unchanged }
        try rccProviderContextPrivateDirectory(directory, create: true)
        let snapshots = directory.appendingPathComponent("source-snapshots", isDirectory: true)
        try rccProviderContextPrivateDirectory(snapshots, create: true)
        let discoveryStore = SourceContextStore(root: directory)
        let discovery = try discoveryStore.write(metadataBytes)
        let discoveryURL = discoveryStore.url(for: discovery)
        try rccProviderContextPrivateDirectory(directory, create: false)
        try rccProviderContextPrivateDirectory(snapshots, create: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: discoveryURL.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              try discoveryStore.read(discovery) == metadataBytes else { return unchanged }

        let text = try modelText(metadataURL: discoveryURL, sha256: discovery.sha256)
        guard text.utf8.count < data.count else { return unchanged }
        return RCCProviderContextView(text: text, receipt: RCCProviderContextViewReceipt(schema: 1,
            kind: "rcc_provider_context_view_v1", rawContextSHA256: SourceContextStore.digest(data),
            modelContextSHA256: SourceContextStore.digest(Data(text.utf8)), rawContextBytes: data.count,
            modelContextBytes: text.utf8.count, eligibleSessionCount: metadata.eligibleSessionCount,
            metadataPath: discoveryURL.path, metadataSHA256: discovery.sha256))
    } catch {
        return unchanged
    }
}
