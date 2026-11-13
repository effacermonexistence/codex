import Foundation
import OS1Context

/// A bounded, source-selection-only view of prior owner turns. Verification
/// authenticates the stored bytes and scope, not their substantive assertions.
/// This projection never prepares a paging execution or writes its manifests.
struct RCCSourceHistory {
    let transcript: String?
    let verified: Bool
}

private struct RCCSourceHistoryCapability: Decodable {
    let conversationID: String
    let projectID: String
    let allowedSessionIDs: [String]
    let item: EpisodicMemoryItem
}

/// Deliberately decode no draft, assistant metadata, receipt payload or task
/// summary. The archive's session identity and workspace remain mandatory.
private struct RCCSourceHistorySession: Decodable {
    struct Message: Decodable {
        let role: String
        let text: String
    }
    let id: UUID
    let workspace: String
    let messages: [Message]
}

func rccSourceHistory(handoff: SessionHandoff, root: URL = MemoryPaging.defaultRoot) -> RCCSourceHistory {
    guard let reference = handoff.memoryPaging else {
        return RCCSourceHistory(transcript: handoff.transcript, verified: true)
    }
    do {
        guard let conversationID = UUID(uuidString: reference.conversationID),
              reference.allowedSessionIDs.contains(reference.conversationID),
              reference.allowedSessionIDs.allSatisfy({ UUID(uuidString: $0) != nil }),
              let priorCount = handoff.priorMessageCount, (0...1_000_000).contains(priorCount),
              (0...1_000_000).contains(reference.archivedMessages),
              handoff.taskContext.map({ $0.conversationID == conversationID }) ?? true else {
            return RCCSourceHistory(transcript: nil, verified: false)
        }
        // Same immutable receipt and exact scope checks as MemoryPaging.prepare,
        // without its execution manifest/configuration/write side effects.
        let receiptBytes = try SourceContextStore(root: root).read(reference.snapshot)
        let receipt = try JSONDecoder().decode(RCCSourceHistoryCapability.self, from: receiptBytes)
        guard receipt.conversationID == reference.conversationID,
              receipt.projectID == reference.projectID,
              receipt.allowedSessionIDs == reference.allowedSessionIDs,
              receipt.item.metadata.scope.threadID == reference.conversationID,
              receipt.item.metadata.scope.projectID == reference.projectID,
              receipt.item.metadata.sourceSessionID == reference.conversationID,
              receipt.item.metadata.kind == .opaqueArchive,
              receipt.item.metadata.exact else {
            return RCCSourceHistory(transcript: nil, verified: false)
        }
        let raw = try MemoryPaging.store(root: root).read(receipt.item)
        let session = try JSONDecoder().decode(RCCSourceHistorySession.self, from: raw)
        guard session.id == conversationID,
              MemoryPaging.projectID(workspace: session.workspace) == reference.projectID,
              session.messages.count == reference.archivedMessages,
              session.messages.count == priorCount ||
                (session.messages.count == priorCount + 1 && session.messages.last?.role == "user") else {
            return RCCSourceHistory(transcript: nil, verified: false)
        }
        // The final archived user may be the request currently being routed.
        // A strict prefix excludes it and prohibits later/future archive turns.
        let owners = session.messages.prefix(priorCount).filter { $0.role == "user" }.suffix(32)
        let maximumBytes = 180_000
        var newestFirst: [String] = [], used = 0
        for owner in owners.reversed() {
            // Text pasted inside one owner turn cannot become a new role
            // boundary in the legacy selector. Preserve raw bytes on disk;
            // ambiguous transport syntax only denies implicit source reuse.
            guard owner.text.range(of: #"\n[\t ]*(?:USER|ASSISTANT):\r?\n"#,
                                   options: [.regularExpression, .caseInsensitive]) == nil else {
                return RCCSourceHistory(transcript: nil, verified: false)
            }
            let block = "USER:\n" + owner.text
            let cost = block.utf8.count + (newestFirst.isEmpty ? 0 : 2)
            if used + cost > maximumBytes {
                // Even an older omitted anchor can change the meaning of a
                // newer bare operation. Partial history must never certify
                // implicit continuity by falling back to an absent antecedent.
                return RCCSourceHistory(transcript: nil, verified: false)
            }
            newestFirst.append(block)
            used += cost
        }
        return RCCSourceHistory(transcript: newestFirst.reversed().joined(separator: "\n\n"), verified: true)
    } catch {
        // Invalid/missing private provenance is not a fabricated empty history.
        return RCCSourceHistory(transcript: nil, verified: false)
    }
}
