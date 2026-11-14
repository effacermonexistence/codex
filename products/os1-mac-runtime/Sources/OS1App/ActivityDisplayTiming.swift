import AppKit
import CryptoKit
import OS1Context

/// Local clock/length telemetry only. No prompt, output, commands or credentials.
/// Receipt and actual AppKit draw are distinct events; neither grants adoption.
@MainActor enum ActivityDisplayTiming {
    private struct Receipt {
        let source: Date
        let received: Date
        let fingerprint: String
        let submission: UUID
    }
    private static var receipts: [UUID: Receipt] = [:]
    private static var drawn: [UUID: Date] = [:]
    private static let writer = DispatchQueue(label: "os1.display-timing", qos: .utility)

    /// `delivered` is when the activity reached the App, before it waited for
    /// the main actor: with `observed_time` it tells a busy App from a late event.
    static func receive(session: UUID, submission: UUID, activity: RuntimeActivity, delivered: Date? = nil) {
        guard let text = activity.publicText, !text.isEmpty else { return }
        let now = Date()
        receipts[session] = Receipt(source: activity.timestamp, received: now,
            fingerprint: digest(text), submission: submission)
        write(submission: submission, event: "ui_received", source: activity.timestamp,
              now: now, workMS: nil, delivered: delivered)
    }
    static func applied(session: UUID, text: String?, started: Date) {
        guard let text, let receipt = receipts[session], receipt.fingerprint == digest(text) else { return }
        write(submission: receipt.submission, event: "ui_applied", source: receipt.source,
              now: Date(), workMS: Date().timeIntervalSince(started) * 1_000)
    }
    static func didDraw(session: UUID, text: String?) {
        guard let text, let receipt = receipts[session], receipt.fingerprint == digest(text),
              drawn[session] != receipt.source else { return }
        drawn[session] = receipt.source
        write(submission: receipt.submission, event: "screen_drawn", source: receipt.source, now: Date(), workMS: nil)
    }
    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func write(submission: UUID, event: String, source: Date, now: Date, workMS: Double?,
                              delivered: Date? = nil) {
        let lag = now.timeIntervalSince(source) * 1_000
        guard lag >= 0, lag < 3_600_000 else { return }
        var body: [String: Any] = ["schema": 1, "event": event, "source_time": source.timeIntervalSince1970,
            "observed_time": now.timeIntervalSince1970, "source_to_ui_ms": lag]
        if let workMS { body["render_work_ms"] = workMS }
        if let delivered { body["delivered_time"] = delivered.timeIntervalSince1970 }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        writer.async {
            let root = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/OS-1/diagnostics", isDirectory: true)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = root.appendingPathComponent("display-latency-\(submission.uuidString.lowercased()).jsonl")
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 2_000_000,
                  let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data + Data([10]))
        }
    }
}

/// Where the seconds between the owner's send and the CLI launch go in this
/// App (admission, the preflight handoff capture, native ingestion, the
/// refreshed capture), timed from the send. The CLI's own stages follow in
/// latency-<task>-1.json. Timings and phase names only, written once per
/// attempt: diagnostics/prep-latency-<submission>.json.
struct SubmissionPrepLatency: Sendable {
    private let origin: Date
    private var marks: [(name: String, at: Date)] = []
    init(sentAt: Date?, now: Date = Date()) {
        // A queued or restored submission keeps its original send time; an
        // implausible one (in the future, or over a day old) times from now.
        if let sentAt, now.timeIntervalSince(sentAt) >= 0, now.timeIntervalSince(sentAt) <= 86_400 { origin = sentAt }
        else { origin = now }
    }
    mutating func mark(_ name: String, at now: Date = Date()) {
        guard marks.count < 16 else { return }
        marks.append((name, now))
    }
    func write(submission: UUID) {
        let body: [String: Any] = ["schema": 1, "sent_at": origin.timeIntervalSince1970,
            "marks": marks.map { ["name": $0.name, "ms": Int(($0.at.timeIntervalSince(origin) * 1_000).rounded())] }]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        DispatchQueue.global(qos: .utility).async {
            let root = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/OS-1/diagnostics", isDirectory: true)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = root.appendingPathComponent("prep-latency-\(submission.uuidString.lowercased()).json")
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
