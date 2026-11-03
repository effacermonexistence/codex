import Foundation

/// Review of 449 and its ship round (DESIGN-9 sections 3 and 4.8: "owner
/// corrections count as failures"): the owner's explicit correction of a
/// delivered answer. There is ONE entry: `os1 rcc-task-correct --task-id <id>
/// --request-sha256 <hex>` (the CLI), which sends `os1.rcc.correct` to the
/// Core that ran the task; Core `ownerCorrection` marks the task's law
/// records corrected in its append-only private owner-corrections.jsonl, and
/// the routing law learns them at once (lawOwnerCorrectionDelta) and after a
/// restart. The App's answer control runs that same CLI entry. A correction
/// never dispatches, replays or edits a result: it is learning only.
public enum RCCOwnerCorrection {
    public static let command = "rcc-task-correct"

    /// Exactly the CLI arguments of the one entry, or nil for an identity the
    /// CLI would refuse (a task id or request hash out of its shape).
    public static func arguments(taskID: String, requestSHA256: String) -> [String]? {
        guard validTaskID(taskID), validRequestSHA256(requestSHA256) else { return nil }
        return [command, "--task-id", taskID, "--request-sha256", requestSHA256]
    }
    public static func validTaskID(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil
    }
    public static func validRequestSHA256(_ value: String) -> Bool {
        value.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil
    }

    /// Core's correction receipt, exactly: the same task and request, the
    /// count of law records newly marked and the records it covers (at most
    /// 64), and `reason` only as `law_record_absent` (a task the law did not
    /// route has nothing to learn).
    public struct Receipt: Equatable, Sendable {
        public let taskID: String
        public let requestSHA256: String
        public let corrected: Int
        public let attemptIDs: [String]
        public let reason: String?
    }
    public static func receipt(_ data: Data, taskID: String, requestSHA256: String) -> Receipt? {
        guard data.count > 2, data.count <= 65_536, let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(value.keys).isSubset(of: ["schema", "task_id", "request_sha256", "corrected", "attempt_ids", "reason"]),
              value["schema"] as? Int == 1, value["task_id"] as? String == taskID,
              value["request_sha256"] as? String == requestSHA256,
              let corrected = value["corrected"] as? Int, corrected >= 0,
              let ids = value["attempt_ids"] as? [String], ids.count <= 64, corrected <= ids.count,
              value["reason"].map({ $0 as? String == "law_record_absent" }) ?? true else { return nil }
        return Receipt(taskID: taskID, requestSHA256: requestSHA256, corrected: corrected, attemptIDs: ids,
                       reason: value["reason"] as? String)
    }
}
