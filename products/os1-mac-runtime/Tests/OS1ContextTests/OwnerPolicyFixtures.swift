import Foundation
import OS1Context

func runOwnerPolicyFixtures() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let absent = try OwnerPolicySnapshot.load(root: root)
    precondition(absent == nil)
    let data = Data("authoritative fixture only".utf8)
    let digest = OwnerPolicySnapshot.digest(data)
    let file = root.appendingPathComponent(digest + ".txt")
    try data.write(to: file)
    let now = Date()
    let record: [String: Any] = ["schema": 1, "sourceSHA256": digest, "sourceFile": digest + ".txt",
        "projectionSHA256": OwnerPolicySnapshot.digest(Data("route\nprojection".utf8)),
        "routing": "route", "projection": "projection", "sourceID": "fixture", "sourceModified": "1",
        "checkedAt": now.timeIntervalSince1970]
    func put(_ value: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: root.appendingPathComponent("active.json"))
    }
    func reject(_ value: [String: Any]) throws {
        try put(value)
        do { _ = try OwnerPolicySnapshot.load(root: root, now: now); preconditionFailure("invalid policy accepted") }
        catch { }
    }
    try put(record)
    let loaded = try OwnerPolicySnapshot.load(root: root, now: now)!
    precondition(loaded.instructions.contains("not the entire original"))
    precondition(loaded.instructions.contains(digest))
    // A channel whose session holds the projection as base instructions gets
    // the same text with only the body replaced by the pointer note.
    let note = OwnerPolicySnapshot.projectionInBaseInstructionsNote
    precondition(loaded.instructions == loaded.instructions(projectionDeliveredAsBaseInstructions: false))
    let omitted = loaded.instructions(projectionDeliveredAsBaseInstructions: true)
    precondition(omitted.contains(note) && !loaded.instructions.contains(note))
    precondition(omitted.replacingOccurrences(of: "\n" + note + "\n", with: "\nprojection\n") == loaded.instructions)
    precondition(omitted.components(separatedBy: "\n").count == loaded.instructions.components(separatedBy: "\n").count)
    let baseFile = root.appendingPathComponent("codex-base.md")
    try Data("projection".utf8).write(to: baseFile)
    precondition(LeanBackendInstructions.codexFileHolds("projection", file: baseFile))
    precondition(!LeanBackendInstructions.codexFileHolds("projection ", file: baseFile))
    precondition(!LeanBackendInstructions.codexFileHolds("", file: baseFile))
    precondition(!LeanBackendInstructions.codexFileHolds("projection", file: root))
    let linkedBase = root.appendingPathComponent("codex-linked.md")
    try FileManager.default.createSymbolicLink(at: linkedBase, withDestinationURL: baseFile)
    precondition(!LeanBackendInstructions.codexFileHolds("projection", file: linkedBase))
    precondition(!LeanBackendInstructions.codexFileHolds("projection", file: root.appendingPathComponent("missing.md")))
    // A known-change marker defeats an otherwise valid cached snapshot.
    // Legacy marker absence and transport-only unavailability remain usable.
    let statusURL = root.appendingPathComponent("refresh-status.json")
    func status(_ value: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: statusURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: statusURL.path)
    }
    func rejectStatus() throws {
        do { _ = try OwnerPolicySnapshot.load(root: root, now: now); preconditionFailure("invalid refresh marker accepted") }
        catch { }
    }
    let healthy: [String: Any] = ["schema": 1, "outcome": "unavailable", "cacheBlocked": false,
                                   "observedAt": now.timeIntervalSince1970]
    try status(healthy)
    let transportOnlySnapshot = try OwnerPolicySnapshot.load(root: root, now: now)
    precondition(transportOnlySnapshot == loaded)
    for value in [true, "false", 0, NSNull()] as [Any] {
        var bad = healthy; bad["cacheBlocked"] = value; try status(bad); try rejectStatus()
    }
    for (key, value) in [("schema", 2 as Any), ("outcome", "unknown" as Any),
                         ("observedAt", now.timeIntervalSince1970 + 61 as Any)] {
        var bad = healthy; bad[key] = value; try status(bad); try rejectStatus()
    }
    try Data("corrupt".utf8).write(to: statusURL); try rejectStatus()
    try Data(repeating: 0x20, count: 4_097).write(to: statusURL); try rejectStatus()
    try status(healthy)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: statusURL.path)
    try rejectStatus()
    try FileManager.default.removeItem(at: statusURL)
    let markerTarget = root.appendingPathComponent("marker-target.json")
    try JSONSerialization.data(withJSONObject: healthy).write(to: markerTarget)
    try FileManager.default.createSymbolicLink(at: statusURL, withDestinationURL: markerTarget)
    try rejectStatus()
    try FileManager.default.removeItem(at: statusURL)
    try FileManager.default.createSymbolicLink(at: statusURL, withDestinationURL: root.appendingPathComponent("missing-marker"))
    try rejectStatus()
    try FileManager.default.removeItem(at: statusURL)
    try loaded.verifyOriginal(root: root)
    for key in ["sourceFile", "sourceSHA256", "projection", "routing", "projectionSHA256"] {
        var bad = record; bad[key] = "../changed"; try reject(bad)
    }
    for offset in [-86_401.0, 61.0] {
        var bad = record; bad["checkedAt"] = now.timeIntervalSince1970 + offset; try reject(bad)
    }
    try put(record)
    try Data("tampered".utf8).write(to: file)
    do { try loaded.verifyOriginal(root: root); preconditionFailure("changed source accepted") } catch { }
    try reject(record)
    try FileManager.default.removeItem(at: file)
    let other = root.appendingPathComponent("other.txt"); try data.write(to: other)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    try reject(record)
    OwnerPolicyContext.$snapshot.withValue(loaded) {
        precondition(OwnerPolicyContext.snapshot?.sourceSHA256 == digest)
        precondition(!OwnerPolicyContext.instructions.isEmpty)
    }
    precondition(OwnerPolicyContext.snapshot == nil)
    // A refresh diagnostic keeps the end of a capped stderr line: an
    // osascript error ends with its code, and one that quotes its reference
    // is longer than the cap even after masking (build 327 review: the
    // head-kept cap cut it before the code).
    let noteError = "Owner policy refresh rejected (CalledProcessError: osascript exit 1: 42:107: execution error: "
        + "Notes got an error: Can’t get note id \"x-coredata://8E1C4F2A-1B3C-4D5E-8F90-123456789ABC/ICNote/p1880\" "
        + "of every note whose name contains \"RCC ENGINE v26\". (-1728)); "
        + "retried once after 15 s; existing snapshot retained. --token fixture-credential-not-a-real-value-0123"
    precondition(noteError.count > NativeStepLabel.maximumCharacters)
    precondition(NativeStepLabel.redact(noteError)?.contains("(-1728)") == false, "the fixture must exceed the head-kept cap even after masking: \(NativeStepLabel.redact(noteError) ?? "")")
    let tail = OwnerPolicyRefresh.stderrTail(Data((noteError + "\nshort cause (-1712)\n").utf8))
    precondition(tail.count == 2 && tail[0].hasPrefix("… ") && tail[0].contains("(-1728)")
                 && !tail[0].contains("fixture-credential") && NativeStepLabel.isDisplayable(tail[0]), "capped line lost its end: \(tail)")
    precondition(tail[1] == NativeStepLabel.redact("short cause (-1712)"), "a line within the cap must redact as before")
    precondition(tail.allSatisfy { NativeStepLabel.redact($0) == $0 }, "a kept tail must stay stable under redaction")
    print("Owner policy: absent, integrity, freshness, known-change marker, path, symlink, pre/post mutation and task-local custody passed")
}
