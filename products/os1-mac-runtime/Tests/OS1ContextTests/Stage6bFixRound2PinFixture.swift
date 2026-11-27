import Foundation
import Darwin
import OS1Context

/// Release 6b fix round 2 (lead decisions S6-L23, S6-L24, S6-L25, S6-L28,
/// S6-L29; LEAD-DECISIONS-6.md): the pinned Claude CLI verification and its
/// status file, and the pre-Core loopback reads. What each fix changed (the
/// saved mutation runs, impl-6b/fix2/mutations/, list which checks each
/// fix's removal breaks; the others are regression guards):
/// - S6-L23: an aborted codesign/--version run recorded a failure and a
///   backoff; the gate published it to every caller; a wait past the limit
///   was worded as unverified pins; a caller that waited measured with the
///   time at which it entered.
/// - S6-L24: any lstat error read as "no pins file" (the owner's CLI then ran).
/// - S6-L25: status.json keyed the active account as "active", kept one
///   diagnostics field for all accounts, and its read-modify-write was not
///   serialized (parallel writers lost each other's records).
/// - S6-L28: each loopback read had its own two 10 s attempts (up to 25 s per
///   read, about 75 s per configuration).
/// - S6-L29: the heartbeat and the usage probe could wait in the gate.
func runStage6bFixRound2PinFixtures() throws {
    var checks = 0, failed = 0, group = ""
    // Release 6b fix round 2 (S6-L40, FX1-R1): with OS1_FIXTURE_COLLECT_FAILURES=1 a mutation run lists every
    // failing check, per group, instead of stopping at the first (the run still fails at its end).
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6bFixRound2PinFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6-L23 aborted", runFix2Aborted),
        ("S6-L23 wait and time", runFix2WaitAndTime),
        ("S6-L24 pins configured", runFix2PinsConfigured),
        ("S6-L25 status file", runFix2StatusFile),
        ("S6-L29 published", runFix2Published),
        ("S6-L28 preflight", runFix2Preflight),
        ("host sources", runFix2HostSources),
        ("S6-L32/S6-L33/S6-L36/S6-L37 refusals", runFix2Refusals),
        ("S6-L35 surfaces", runFix2Surfaces),
        ("S6-L38 quote rule", runFix2QuoteRule),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6bFixRound2PinFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Stage 6b fix round 2 pins, preflight and refusals (S6-L23..S6-L25, S6-L28, S6-L29, S6-L32..S6-L38): \(checks) checks OK")
}

/// A value several threads share under a lock.
private final class Fix2Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    var current: Value { with { $0 } }
}

private let fix2Directory = "/pins"
private let fix2Primary = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
private let fix2Secondary = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                             sha256: String(repeating: "b", count: 64), primary: false)
private let fix2T0 = ISO8601DateFormatter().date(from: "2026-11-22T21:00:00Z")!
/// Synthetic dispatch-account ids (never a real account id in a fixture).
private let fix2AccountA = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let fix2AccountB = "0b2c3d4e-2222-4e0e-9ff5-00000000000b"

private func fix2Pins(_ binaries: [ClaudeCLI.Binary]) -> Data {
    try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: binaries.map {
        ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID, primary: $0.primary)
    }))
}
/// The fake disk: each pinned file's stamp, hash and version.
private let fix2Disk: [String: (stamp: String, sha: String, version: String)] = [
    fix2Primary.path: ("s290-new", fix2Primary.sha256, "2.1.290"), fix2Secondary.path: ("s325", fix2Secondary.sha256, "2.1.325")]
private func fix2IO(signature: @escaping (String) -> ClaudePinVerifier.Run<Bool> = { _ in .done(true) },
                    version: @escaping (String) -> ClaudePinVerifier.Run<String?> = { .done(fix2Disk[$0]?.version) }) -> ClaudePinVerifier.IO {
    ClaudePinVerifier.IO(stamp: { fix2Disk[$0]?.stamp }, pathAllowed: { ClaudeCLI.pinPathInside($0, directory: fix2Directory) },
                         sha256: { fix2Disk[$0]?.sha }, signature: signature, versionReport: version)
}
private let fix2Pinned = ClaudeCLI.Resolution(primary: fix2Primary, secondaries: [fix2Secondary], diagnostics: [], pinsConfigured: true)

// MARK: S6-L23 — an aborted run is not a verification result

private func runFix2Aborted(check: (Bool, String) throws -> Void) throws {
    let pins = fix2Pins([fix2Primary, fix2Secondary])
    // The primary was verified as an earlier copy (its file was touched since: measured again); the secondary is reusable.
    var previous = ClaudePinVerifier.State()
    previous.verified[fix2Primary.path] = .init(stamp: "s290-old", sha256: fix2Primary.sha256, version: "2.1.290")
    previous.verified[fix2Secondary.path] = .init(stamp: "s325", sha256: fix2Secondary.sha256, version: "2.1.325")
    for (label, io) in [("codesign", fix2IO(signature: { _ in .aborted })), ("--version", fix2IO(version: { _ in .aborted }))] {
        let measured = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: fix2Directory, state: previous, now: fix2T0, io: io)
        try check(measured.resolution == ClaudePinVerifier.inProgress && measured.aborted && measured.validUntil == nil &&
                  measured.state.failed.isEmpty && measured.state.verified == previous.verified,
                  "S6-L23: an aborted \(label) run records nothing (no failure, no backoff, every verified entry kept); " +
                  "the caller gets 'verification in progress': \(measured.state.failed)")
    }
    // A negative answer is still a failure with its backoff: an abort is not a pass either.
    let negative = ClaudePinVerifier.measure(pinsData: pins, pinsDirectory: fix2Directory, state: previous, now: fix2T0,
                                             io: fix2IO(signature: { _ in .done(false) }))
    try check(negative.resolution.unavailable && !negative.resolution.verificationPending && !negative.aborted &&
              negative.state.failed[fix2Primary.path]?.reason == "signature or Team ID not verified" &&
              negative.state.verified[fix2Primary.path] == nil,
              "S6-L23: a signature that answered 'not verified' is still the pin's failure, with its backoff")
    // The gate never publishes an aborted measurement: only that caller gets "in progress"; the next one measures again.
    let gate = ClaudePinVerifier.Gate()
    var aborting = true, measures = 0
    func gateMeasure(_ data: Data) -> ClaudePinVerifier.Gate.Measured {
        measures += 1
        let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: fix2Directory, state: previous, now: fix2T0,
                                               io: fix2IO(signature: { _ in aborting ? .aborted : .done(true) }))
        return (result.resolution, result.validUntil)
    }
    let first = gate.resolution(read: { ("stamp", pins) }, now: { fix2T0 }, measure: gateMeasure)
    aborting = false
    let second = gate.resolution(read: { ("stamp", pins) }, now: { fix2T0 }, measure: gateMeasure)
    try check(first == ClaudePinVerifier.inProgress && second.primary == fix2Primary && measures == 2,
              "S6-L23: an aborted measurement is not published: the next caller measures again and gets the pins (\(measures) measurements)")
}

// MARK: S6-L23 — the wait timeout's own diagnostic, and the time after a wait

private func runFix2WaitAndTime(check: (Bool, String) throws -> Void) throws {
    // A wait that outlasts the limit: "still running", never "pins not verified", and no inventory record.
    let slow = ClaudePinVerifier.Gate(waitLimit: 0.05)
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread {
        _ = slow.resolution(read: { ("A", 1) }, now: { fix2T0 }, measure: { _ in started.signal(); release.wait(); return (fix2Pinned, nil) })
        done.signal()
    }.start()
    started.wait()
    let waited = slow.resolution(read: { ("B", 2) }, now: { fix2T0 }, measure: { _ in (fix2Pinned, nil) })
    release.signal(); done.wait()
    let doctor = ClaudeCLI.doctorLine(waited, status: nil)
    try check(waited == ClaudeCLI.verificationStillRunning && waited.verificationPending &&
              waited.diagnostics == ["claude pins: verification still running; retried next build (Claude is not run by this request; never the base lookup)"],
              "S6-L23: a wait past the gate's limit gets its own diagnostic: \(waited.diagnostics)")
    try check(ClaudeCLI.inventoryPlan(waited) == .pending(waited.diagnostics) && ClaudeCLI.repair(waited) == nil &&
              ClaudeCLI.unavailableReason(waited) == ClaudeCLI.verificationPendingReason &&
              !ClaudeCLI.unavailableReason(waited).contains("not verified") && !waited.diagnostics.joined().contains("not verified") &&
              doctor.hasPrefix("Claude CLI: pin verification still running") && !doctor.contains("NOT verified") &&
              ClaudeCLI.unavailableDetail(waited)?.contains("not verified") == false,
              "S6-L23: the inventory plan is 'pending' (no failure, no 'ran nothing' record) and no wording says 'pins not verified'")
    let unverified = ClaudeCLI.resolve(pinsData: fix2Pins([fix2Primary]), pinsDirectory: fix2Directory, measure: ClaudePinVerifier.refusing)
    try check(ClaudeCLI.inventoryPlan(unverified) == .unavailable(unverified.diagnostics) && !unverified.verificationPending &&
              ClaudeCLI.repair(unverified) == ClaudeCLI.pinRepair,
              "S6-L23: a real verification failure keeps 'pins not verified' and its repair")
    // The refusal of a request only Claude could serve says the verification is still running.
    var input = RCCNativeCatalogBuilder.Input(taskID: "task-fix2", requestSHA256: RCCRuntimeContract.digest(Data("x".utf8)),
        request: "Use claude-opus-5-5 to tighten this paragraph", providerPreference: "auto", requireReadOnly: false,
        hasMaterialRefs: false, capacityPlan: nil, executorContractSHA256: String(repeating: "c", count: 64), now: fix2T0,
        showCodex: true, chatLaneEligible: false, profiles: [])
    input.claudePinsUnverified = ClaudeCLI.verificationPendingReason
    let pendingMessage = RCCNativeCatalogBuilder.claudePinsUnverifiedMessage(input, outputLanguage: "auto")
    input.claudePinsUnverified = ClaudeCLI.unavailableReason(unverified)
    let failedMessage = RCCNativeCatalogBuilder.claudePinsUnverifiedMessage(input, outputLanguage: "auto")
    try check(pendingMessage.contains("still being verified") && !pendingMessage.contains("did not verify") &&
              failedMessage.contains("did not verify"),
              "S6-L23: a refusal while the verification is still running never says the pins did not verify: \(pendingMessage)")

    // After a wait the gate decides with the current time and the measurement starts with its own start time:
    // a primary whose backoff ended during the wait is measured (and verifies), not skipped.
    let clock = Fix2Locked(fix2T0)
    let pins = fix2Pins([fix2Primary])
    let backoff: ClaudePinVerifier.State = {
        var state = ClaudePinVerifier.State()
        state.failed[fix2Primary.path] = .init(stamp: "s290-new", failures: 1, retryAt: fix2T0.addingTimeInterval(50),
                                               reason: "signature or Team ID not verified")
        return state
    }()
    let gate = ClaudePinVerifier.Gate()
    let aStarted = DispatchSemaphore(value: 0), aRelease = DispatchSemaphore(value: 0), aDone = DispatchSemaphore(value: 0)
    let measuredAt = Fix2Locked<Date?>(nil), bResult = Fix2Locked<ClaudeCLI.Resolution?>(nil)
    Thread {
        _ = gate.resolution(read: { ("A", pins) }, clock: { clock.current },
                            measure: { _, _ in aStarted.signal(); aRelease.wait(); return (fix2Pinned, nil) })
        aDone.signal()
    }.start()
    aStarted.wait()
    Thread {
        let value = gate.resolution(read: { ("B", pins) }, clock: { clock.current }, measure: { data, start in
            measuredAt.with { $0 = start }
            let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: fix2Directory, state: backoff, now: start, io: fix2IO())
            return (result.resolution, result.validUntil)
        })
        bResult.with { $0 = value }
    }.start()
    Thread.sleep(forTimeInterval: 0.1)
    try check(bResult.current == nil, "S6-L23: the second caller waits for the first caller's measurement of other files")
    clock.with { $0 = fix2T0.addingTimeInterval(100) }
    aRelease.signal(); aDone.wait()
    let deadline = Date().addingTimeInterval(5)
    while bResult.current == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    try check(measuredAt.current == fix2T0.addingTimeInterval(100) && bResult.current?.primary == fix2Primary,
              "S6-L23: after a 100 s wait the measurement uses its own start time: the backoff that ended meanwhile is not applied " +
              "(\(String(describing: measuredAt.current)))")
}

// MARK: S6-L24 — only ENOENT and ENOTDIR mean "no pins file"

private func runFix2PinsConfigured(check: (Bool, String) throws -> Void) throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix2-pins-" + UUID().uuidString)
    let folder = ClaudeCLI.pinsDirectory(home: home)
    defer { chmod(folder.path, 0o700); try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try check(!ClaudeCLI.pinsConfigured(home: home) && ClaudeCLI.pinsCheckProblem(home: home) == nil,
              "S6-L24: no pins file (ENOENT): not configured, nothing to report")
    try Data("{}".utf8).write(to: ClaudeCLI.pinsURL(home: home))
    try check(ClaudeCLI.pinsConfigured(home: home) && ClaudeCLI.pinsCheckProblem(home: home) == nil, "S6-L24: a pins file: configured")
    // The folder loses its search permission: lstat fails with EACCES. Configured (fail closed), and named.
    try check(chmod(folder.path, 0o600) == 0, "S6-L24: the fixture folder is made unsearchable")
    let problem = ClaudeCLI.pinsCheckProblem(home: home)
    try check(ClaudeCLI.pinsConfigured(home: home) && problem?.contains(String(cString: strerror(EACCES))) == true &&
              problem?.contains("counted as configured (Claude is not run; never the base lookup)") == true &&
              ClaudeCLI.unreadablePins(problem: problem).diagnostics.first == problem &&
              ClaudeCLI.unreadablePins(problem: problem).unavailable,
              "S6-L24: an unsearchable cli/claude folder counts as configured, with a diagnostic: \(problem ?? "none")")
    chmod(folder.path, 0o700)
    // A path component that is a file (ENOTDIR) means no pins file.
    let other = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix2-notdir-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: other) }
    let parent = ClaudeCLI.pinsDirectory(home: other).deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Data("not a folder".utf8).write(to: ClaudeCLI.pinsDirectory(home: other))
    try check(!ClaudeCLI.pinsConfigured(home: other) && ClaudeCLI.pinsCheckProblem(home: other) == nil,
              "S6-L24: ENOTDIR (cli/claude is a file): not configured")
}

// MARK: S6-L25 — status.json per account id, serialized

private func runFix2StatusFile(check: (Bool, String) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fix2-status-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("status.json")
    let ran = ["2.1.290 pinned primary", "2.1.325 pinned"]
    // Two writers at once (two processes: each its own process lock, the same file): every write survives.
    let writers = [ClaudeStatusFile(), ClaudeStatusFile()], rounds = 40
    let group = DispatchGroup(), failedWrites = Fix2Locked(0)
    for (index, store) in writers.enumerated() {
        group.enter()
        Thread {
            for round in 0..<rounds {
                let written = store.update(url) { stored in
                    var next = ClaudeCLI.inventoryStatus(stored: stored, account: index == 0 ? fix2AccountA : fix2AccountB, ran: ran,
                                                         diagnostics: ["claude-cli: note \(index)-\(round)"], at: "t\(round)")
                    next["fixture_writes"] = (stored["fixture_writes"] as? [String] ?? []) + ["\(index)-\(round)"]
                    return next
                }
                if !written { failedWrites.with { $0 += 1 } }
            }
            group.leave()
        }.start()
    }
    group.wait()
    try check(failedWrites.current == 0, "S6-L25: every serialized write completes (\(failedWrites.current) failed)")
    let final = ClaudeStatusFile.shared.read(url)
    let accounts = final["accounts"] as? [String: [String: Any]] ?? [:]
    try check(Set(final["fixture_writes"] as? [String] ?? []).count == 2 * rounds &&
              accounts[fix2AccountA]?["diagnostics"] as? [String] == ["claude-cli: note 0-\(rounds - 1)"] &&
              accounts[fix2AccountB]?["diagnostics"] as? [String] == ["claude-cli: note 1-\(rounds - 1)"],
              "S6-L25: two accounts writing at once keep both entries (\((final["fixture_writes"] as? [String])?.count ?? 0) of \(2 * rounds) writes)")
    let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    try check(mode == 0o600 && !((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
                .contains(where: { $0.hasPrefix(".status-") }),
              "S6-L25: the file stays private (0600) and every write is an atomic replace (no temporary left)")

    // A file of the 6b development builds: role-keyed records are dropped; every record is keyed by account id.
    let legacy: [String: Any] = ["schema": 1, "mode": "pinned", "inventory_ran": ["active": ran, fix2AccountB: [String]()],
                                 "lineup": ["active": [String: Any]()], "lineup_checked_at": "t0", "inventory_diagnostics": ["old note"]]
    var status = ClaudeCLI.inventoryStatus(stored: legacy, account: fix2AccountA, ran: ran, diagnostics: [], at: "t1")
    try check(status["inventory_ran"] == nil && status["lineup"] == nil && status["lineup_checked_at"] == nil &&
              (status["accounts"] as? [String: Any]).map { Set($0.keys) } == [fix2AccountA] && status["mode"] as? String == "pinned",
              "S6-L25: the role-keyed 'active' records of the development builds are dropped; the active account is its id")
    // The owner switches the active account from A to B: B's inventory is written under B's id, A's record still describes A.
    status = ClaudeCLI.inventoryStatus(stored: status, account: fix2AccountB, ran: [], diagnostics: ["claude-cli: B note"], at: "t2")
    let switched = status["accounts"] as? [String: [String: Any]] ?? [:]
    let text = String(decoding: try JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]), as: UTF8.self)
    try check(Set(switched.keys) == [fix2AccountA, fix2AccountB] && switched[fix2AccountA]?["ran"] as? [String] == ran &&
              switched[fix2AccountA]?["checked_at"] as? String == "t1" && switched[fix2AccountB]?["ran"] as? [String] == [] &&
              switched[fix2AccountB]?["checked_at"] as? String == "t2" && !text.contains("\"active\""),
              "S6-L25: an active-account switch leaves no stale role-keyed entry; each record keeps its own check time")
    // One account's lineup notes survive the other account's write.
    let report = ClaudeCLI.lineupReport(rows: [], body: [:])
    let lineupNotes = report.diagnostics(version: "2.1.290")
    status = ClaudeCLI.lineupStatus(stored: status, account: fix2AccountA, reports: [("2.1.290", report)], at: "t3")
    status = ClaudeCLI.inventoryStatus(stored: status, account: fix2AccountA, ran: ran, diagnostics: lineupNotes, at: "t3")
    status = ClaudeCLI.inventoryStatus(stored: status, account: fix2AccountB, ran: [], diagnostics: ["claude-cli: B note 2"], at: "t4")
    status = ClaudeCLI.lineupStatus(stored: status, account: fix2AccountB, reports: [("2.1.325", report)], at: "t4")
    let both = status["accounts"] as? [String: [String: Any]] ?? [:]
    try check(!lineupNotes.isEmpty && (both[fix2AccountA]?["lineup"] as? [String: Any])?["2.1.290"] != nil &&
              both[fix2AccountA]?["diagnostics"] as? [String] == lineupNotes &&
              both[fix2AccountA]?["lineup_checked_at"] as? String == "t3" &&
              (status["inventory_diagnostics"] as? [String]).map { Set(lineupNotes).isSubset(of: Set($0)) && $0.contains("claude-cli: B note 2") } == true,
              "S6-L25: one account's lineup notes survive the other account's write")
    // Doctor prints every account, each with its own time; the measurement keeps the records.
    let lines = ClaudeCLI.inventoryAccountLines(ClaudeCLI.measuredStatus(fix2Pinned, stored: status, at: "t5"), labels: [fix2AccountB: "second"])
    try check(lines.count == 2 && lines[0].hasPrefix("account 0a1b2c3d at t3: ran 2.1.290 pinned primary + 2.1.325 pinned — notes: ") &&
              lines[1] == "account second (0b2c3d4e) at t4: ran nothing — notes: claude-cli: B note 2",
              "S6-L25: doctor prints every account with its own check time: \(lines)")
    // Rollback (8563580b reads `inventory_diagnostics` as [String] within 64 KiB): at most 8 accounts, the least recent dropped.
    var many: [String: Any] = [:]
    for index in 0..<9 {
        let id = String(format: "%08d-0000-4000-8000-000000000000", index)
        many = ClaudeCLI.lineupStatus(stored: many, account: id, reports: [("2.1.290", report), ("2.1.325", report)], at: "t\(10 + index)")
        many = ClaudeCLI.inventoryStatus(stored: many, account: id, ran: ran,
            diagnostics: (0..<16).map { "claude-cli: account \(index) diagnostic \($0) " + String(repeating: "x", count: 80) }, at: "t\(10 + index)")
    }
    let manyAccounts = many["accounts"] as? [String: Any] ?? [:]
    let size = (try? JSONSerialization.data(withJSONObject: many, options: [.sortedKeys]).count) ?? .max
    try check(manyAccounts.count == ClaudeCLI.maximumStatusAccounts && manyAccounts["00000000-0000-4000-8000-000000000000"] == nil &&
              (many["inventory_diagnostics"] as? [String])?.count == 16 && size < 65_536,
              "S6-L25: at most 8 account records (the least recently checked dropped); the 6a reader's key keeps its type, within 64 KiB (\(size) bytes)")
}

// MARK: S6-L29 — a read of the published resolution never waits

private func runFix2Published(check: (Bool, String) throws -> Void) throws {
    let gate = ClaudePinVerifier.Gate()
    try check(gate.published(read: { ("A", ()) }, now: fix2T0) == nil, "S6-L29: nothing published: nil (the round is skipped)")
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread {
        _ = gate.resolution(read: { ("A", ()) }, now: { fix2T0 }, measure: { _ in
            started.signal(); release.wait(); return (fix2Pinned, fix2T0.addingTimeInterval(60)) })
        done.signal()
    }.start()
    started.wait()
    let before = Date()
    let during = gate.published(read: { ("A", ()) }, now: fix2T0)
    let waited = Date().timeIntervalSince(before)
    release.signal(); done.wait()
    try check(during == nil && waited < 0.5, "S6-L29: during a measurement the read returns nil at once, never waits (\(waited) s)")
    try check(gate.published(read: { ("A", ()) }, now: fix2T0) == fix2Pinned, "S6-L29: the published resolution of the current files is read")
    try check(gate.published(read: { ("B", ()) }, now: fix2T0) == nil &&
              gate.published(read: { ("A", ()) }, now: fix2T0.addingTimeInterval(61)) == nil,
              "S6-L29: a resolution of other files, or one past a pin's retry time, is not read")
    // A measurement in progress (here of changed files) means "skip the round", even with a published resolution.
    let again = DispatchSemaphore(value: 0), releaseAgain = DispatchSemaphore(value: 0), doneAgain = DispatchSemaphore(value: 0)
    Thread {
        _ = gate.resolution(read: { ("B", ()) }, now: { fix2T0 }, measure: { _ in again.signal(); releaseAgain.wait(); return (fix2Pinned, nil) })
        doneAgain.signal()
    }.start()
    again.wait()
    let whileMeasuring = gate.published(read: { ("A", ()) }, now: fix2T0)
    releaseAgain.signal(); doneAgain.wait()
    try check(whileMeasuring == nil, "S6-L29: while any measurement is in progress the round is skipped, published or not")
}

// MARK: S6-L28 — one deadline for a configuration's loopback reads

/// Runs an async body from this synchronous runner.
private func fix2Blocking<T: Sendable>(_ seconds: TimeInterval = 20, _ body: @escaping @Sendable () async throws -> T) throws -> T {
    let result = Fix2Locked<Result<T, any Error>?>(nil)
    let done = DispatchSemaphore(value: 0)
    let worker = Task.detached {
        do { let value = try await body(); result.with { $0 = .success(value) } } catch { result.with { $0 = .failure(error) } }
        done.signal()
    }
    guard done.wait(timeout: .now() + seconds) == .success, let value = result.current else {
        worker.cancel()
        throw NSError(domain: "Stage6bFixRound2PinFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "async fixture deadline"])
    }
    return try value.get()
}

/// A configuration's reads on a virtual clock with the production constants (30 s, 10 s per attempt, 1 s pause):
/// `answers[read][attempt]` is the seconds after which that attempt answers (nil: silent).
private func fix2Configuration(_ answers: [[TimeInterval?]]) throws -> (failure: RCCHostPreflight.Failure?, elapsed: TimeInterval, attempts: Int) {
    let clock = Fix2Locked(fix2T0), attempts = Fix2Locked(0)
    let deadline = RCCHostPreflight.LoopbackDeadline(clock: { clock.current })
    let outcome = try fix2Blocking { () -> RCCHostPreflight.Failure? in
        for read in answers.indices {
            var tried = 0
            do {
                _ = try await RCCHostPreflight.read(deadline: deadline, pause: { clock.with { $0 = $0.addingTimeInterval(1) } }) { bound in
                    let script = answers[read]
                    let after = tried < script.count ? script[tried] : nil
                    tried += 1
                    attempts.with { $0 += 1 }
                    // A silent server (or one slower than the bound) costs the whole bound, then times out.
                    guard let after, after <= bound else { clock.with { $0 = $0.addingTimeInterval(bound) }; throw URLError(.timedOut) }
                    clock.with { $0 = $0.addingTimeInterval(after) }
                    return (Data("ok".utf8), 200)
                }
            } catch let failure as RCCHostPreflight.Failure { return failure }
        }
        return nil
    }
    return (outcome, clock.current.timeIntervalSince(fix2T0), attempts.current)
}

private func runFix2Preflight(check: (Bool, String) throws -> Void) throws {
    try check(RCCHostPreflight.loopbackDeadlineSeconds == 30 && RCCHostPreflight.loopbackRequestTimeout == 10,
              "S6-L28: one 30 s deadline per configuration; each attempt bounded by min(10 s, the time left)")
    // A silent server: the configuration fails within about 31 s, with the step's own code.
    let silent = try fix2Configuration([[nil, nil], [nil, nil], [nil, nil]])
    try check(silent.failure == .ollamaTimeout && silent.elapsed <= 31 && silent.elapsed >= 21,
              "S6-L28: a silent server fails the configuration within about 31 s as rcc_host_ollama_timeout (\(silent.elapsed) s)")
    // The worst case the shared deadline bounds: a read that answers late, then a silent one. Each read alone would take
    // up to 21 s; under the shared deadline the second read gets only the time left.
    let late = try fix2Configuration([[nil, 9], [nil, nil], [nil, nil]])
    try check(late.failure == .ollamaTimeout && late.elapsed <= 31 && late.attempts == 3,
              "S6-L28: after a late first read the second read gets only the time left; the third never starts (\(late.elapsed) s, \(late.attempts) attempts)")
    // A server that answers on attempt 2 still succeeds.
    let second = try fix2Configuration([[nil, 0.2], [0.1], [0.1]])
    try check(second.failure == nil && second.attempts == 4, "S6-L28: a server that answers on attempt 2 still succeeds")
    // The real attempt bound: a silent request is cancelled at its bound; an answer before it is returned.
    let started = Date()
    let timedOut = try fix2Blocking(5) { () -> Bool in
        do { _ = try await RCCHostPreflight.bounded(0.3) { try await Task.sleep(nanoseconds: 60_000_000_000); return (Data(), 200) }; return false }
        catch let error as URLError { return error.code == .timedOut }
    }
    let boundElapsed = Date().timeIntervalSince(started)
    let answered = try fix2Blocking(5) { try await RCCHostPreflight.bounded(2) { (Data("v".utf8), 200) } }
    try check(timedOut && boundElapsed < 2 && answered.1 == 200, "S6-L28: an attempt is cut at its bound (\(boundElapsed) s); an earlier answer is used")
}

// MARK: host wiring (a source check: these sites run processes or the network)

private func runFix2HostSources(check: (Bool, String) throws -> Void) throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OS1")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let host = try source("ClaudeCLIHost.swift"), main = try source("main.swift"), availability = try source("ModelAvailability.swift")
    let fleet = try source("Fleet.swift"), bridge = try source("LocalRouterBridge.swift")
    // S6-L23: the clock, the start time, and the aborted runs.
    // Fix round 3 (S6-L51): the measurement says whether it may be published (`outcome:`), and each run reports
    // how it ended (`runEnd`: stopped by OS-1, a signal and which, or its own exit) instead of one "aborted" flag.
    // Fix round 3b (S6-L58): the `--version` run passes the callback through its injectable runner.
    try check(host.contains("clock: { Date() },") && host.contains("outcome: { data, start in measure(data, directory: directory, home: home, now: start) })") &&
              !host.contains("now: { now }") && host.components(separatedBy: "runEnd: { end = $0 }").count == 2 &&
              host.contains("run(executable, arguments, environment, { end = $0 })") && host.contains("environmentOverrides: environment, runEnd: runEnd)") &&
              // Release 8a G (edited): a cancellation is told apart from the call's own time bound.
              main.contains("runEnd?(ExecutionCancellation.isCancelled ? .cancelled : .stopped)") &&
              main.contains("runEnd?(process.terminationReason == .uncaughtSignal ? .signaled(process.terminationStatus) : .exited)"),
              "S6-L23: the host decides with the current time, measures with its start time, and reports aborted codesign/--version runs")
    let pending = availability.components(separatedBy: "case .pending(let reasons):").dropFirst().first?
        .components(separatedBy: "case .baseLookup:").first ?? ""
    try check(pending.contains("ClaudeCLIHost.noteInventoryPending(reasons, account: statusAccount)") && !pending.contains("recordInventory"),
              "S6-L23: a pending inventory records nothing (no 'ran nothing' entry)")
    // S6-L25: one id per account, every write serialized.
    try check(availability.contains("let statusAccount = account?.id ?? BackendAccounts.active(provider: \"claude\", in: BackendAccounts.load()).id") &&
              !availability.contains("account: account?.id)") && host.components(separatedBy: "ClaudeStatusFile.shared.update(").count == 4 &&
              !host.contains("writePrivate(try? JSONSerialization.data(withJSONObject: status"),
              "S6-L25: every inventory is recorded under its account id; every status write goes through the serialized file")
    // S6-L29: the heartbeat and the usage probe read the published resolution only.
    let quota = availability.components(separatedBy: "private static func probeClaudeQuota(").dropFirst().first?
        .components(separatedBy: "if let dispatchAccount {").first ?? ""
    // Fix round 3 (S6-L50): through `fleetHeartbeatClaudeExecutable` (a one-shot run resolves first).
    try check(fleet.contains("return memory.answer(published())") &&
              fleet.contains("published: () -> ClaudeCLIHost.PublishedExecutable = { ClaudeCLIHost.publishedExecutable() }) -> Bool {") &&
              !fleet.contains("ClaudeCLIHost.primaryExecutable()") && !quota.contains("primaryExecutable") &&
              availability.contains("fetch: executable != .skip") && availability.contains("fetch: fetch && executable != .skip"),
              "S6-L29: the Fleet heartbeat and the usage probe never wait in the gate; with nothing published they skip the round")
    // S6-L28: one deadline per configuration; the Gateway's version read only when the preflight did not verify it.
    try check(bridge.components(separatedBy: "let loopbackDeadline = RCCHostPreflight.LoopbackDeadline()").count == 3 &&
              bridge.components(separatedBy: "if !checked.ollamaVersionVerified { try await verifyGatewayOllamaVersion(deadline: loopbackDeadline) }").count == 3 &&
              !bridge.contains("loopbackRead(\"/api/tags\")") && !bridge.contains("loopbackRead(\"/api/version\")"),
              "S6-L28: every configuration read shares one deadline; the version is read once")
}

// MARK: S6-L32 / S6-L33 / S6-L36 — the pin refusal on the non-local candidates, the exclusion reason, two accounts

private typealias FB = RCCNativeCatalogBuilder
private typealias FC = RCCRuntimeContract
private let fix2PinReason = "Claude CLI pins not verified; Claude is not run (claude pin 2.1.290: sha256 mismatch; " +
    "claude pins: primary not verified (Claude is not run; never the base lookup))"

/// The builder's input as the host builds it while the pins do not verify (S6-L33): Claude's sign-in unobserved
/// (auth nil), no Claude rows; `accounts` > 1 builds the stage-5 units the same way (each auth nil, no models, the
/// second in its instance backoff). `light` adds the light routing-law reading (`intent` its intent call), and
/// `local` the local model probe (ready or not).
private func fix2Input(_ request: String, preference: String = "auto", plan: FC.CapacityPlan? = nil, showCodex: Bool = true,
                       unverified: Bool = true, v2: Bool = true, accounts: Int = 1, light: Bool = true, intent: String? = nil,
                       local: Bool? = true) -> FB.Input {
    let profiles: [FB.Profile] = [
        .init(action: "a_sol_low", provider: "codex", model: "gpt-6-sol", effort: "low"),
        .init(action: "a_sol_high", provider: "codex", model: "gpt-6-sol", effort: "high"),
        .init(action: "c_opus_high", provider: "claude", model: "claude-opus-5-5", effort: "high"),
        .init(action: "c_opus48_high", provider: "claude", model: "claude-opus-4-8", effort: "high"),
        .init(action: "d_fable_max", provider: "claude", model: "claude-fable-5-1", effort: "max"),
        .init(action: "e_haiku_low", provider: "claude", model: "claude-haiku-5-5", effort: "low"),
    ]
    var value = FB.Input(taskID: "task-fix2", requestSHA256: FC.digest(Data(request.utf8)), request: request,
        providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: plan,
        executorContractSHA256: String(repeating: "c", count: 64), now: fix2T0, showCodex: showCodex, chatLaneEligible: false,
        profiles: profiles)
    value.codexModels = [.init(slug: "gpt-6-sol", supportedEfforts: ["low", "medium", "high", "xhigh"], priority: 0)]
    value.claudeModels = []
    value.auth = unverified ? ["codex": .subscription] : ["codex": .subscription, "claude": .subscription]
    value.accountIDs = ["codex": "acct-codex", "claude": fix2AccountA]
    if unverified { value.claudePinsUnverified = fix2PinReason }
    if v2 { value.routingIntentPolicyVersion = FC.RoutingIntentV2.version; value.enableRoutingIntentV2 = true }
    if accounts > 1 {
        value.claudeAccounts = [.init(id: fix2AccountA, label: "lua", auth: nil, models: []),
                                .init(id: fix2AccountB, label: "claude-2", auth: nil, models: [], accountQuotaBackoff: true)]
    }
    if light {
        value.routingLaw = FC.RoutingLaw(tableSHA256: RoutingLaw.tableSHA256, reader: "local_llm:qwen3.5:9b",
            reading: .init(taskType: "chat", difficulty: "light", needsTools: "none", domain: "general", intent: intent))
    }
    if let local { value.localModel = .init(ready: local, at: fix2T0) }
    return value
}

private func runFix2Refusals(check: (Bool, String) throws -> Void) throws {
    func outcome(_ input: FB.Input) -> String {
        do { let output = try FB.build(input)
             return output.candidates.contains(where: { ($0["surface"] as? String) != "local" }) ? "routed" :
                (output.candidates.isEmpty ? "empty" : "local_only") }
        catch FB.Failure.claudePinsUnverified { return "refused" }
        catch FB.Failure.claudeSecondaryPinUnverified(let model) { return "secondary:" + model }
        catch { return "error:\(error)" }
    }
    // S6-L32: every case is refused with the pin sentence, light reading with the local model ready or not,
    // one account and two; a local row never stops the refusal. S6-L36 (F-4): the same cases without a light
    // reading (no local row at all), one account and two (coverage: no local row, so these hold without S6-L32 too).
    let cases: [(String, (Int, Bool?, Bool) -> FB.Input)] = [
        ("named claude-opus-5-5", { fix2Input("claude-opus-5-5로 이 문단 다듬어 줘", accounts: $0, light: $2, local: $1) }),
        ("named claude-opus-4-8", { fix2Input("claude-opus-4-8로 돌려. 안녕이라고만 답해줘.", accounts: $0, light: $2, local: $1) }),
        ("named, read as a check-in", { fix2Input("claude-opus-4-8로 돌려. 안녕이라고만 답해줘.", accounts: $0, light: $2,
                                                  intent: "check_in", local: $1) }),
        ("Claude tile", { fix2Input("클로저가 뭐야?", preference: "claude", v2: false, accounts: $0, light: $2, local: $1) }),
        ("Codex hidden", { fix2Input("클로저가 뭐야?", showCodex: false, v2: false, accounts: $0, light: $2, local: $1) })]
    let variants: [(light: Bool, ready: Bool?)] = [(true, true), (true, false), (false, nil)]
    for (label, make) in cases {
        for accounts in [1, 2] {
            for (light, ready) in variants {
                let input = make(accounts, ready, light)
                if light {
                    try check(FB.autoLocalRowEligible(input) || label.hasPrefix("named"),
                              "S6-L32 (\(label)): the fixture's light reading makes the local row eligible")
                }
                let result = outcome(input)
                let local = light ? "local \(ready == true ? "ready" : "not ready")" : "no light reading (no local row)"
                try check(result == "refused", "S6-L32: \(label), \(accounts) account(s), \(local): the pin refusal (\(result))")
            }
        }
    }
    // Fix round 3 (S6-L47) replaces round 2's builder-side exemption (a check_in or self_test reading, on any turn):
    // the builder refuses a check-in under the Claude tile too and states the law facts with the refusal; Core's own
    // zero-model decision keeps the first-turn answer and refuses a follow-up with the pin sentence
    // (Stage6bFixRound3PinFixture runs both through the real Core).
    for accounts in [1, 2] {
        var input = fix2Input("잘 돼?", preference: "claude", v2: false, accounts: accounts, intent: "check_in")
        input.ownerScope = .workspaceWrite
        let result = outcome(input)
        try check(result == "refused" && (try FB.pinsRefusalZeroModel(input)) != nil,
                  "S6-L47: a check-in under the Claude tile is the pins refusal with the law facts (\(accounts) account(s)): \(result)")
    }
    // S6-L33: every Claude profile of every account is excluded as claude_pins_unverified, never signed_out or
    // model_unavailable; Auto with Codex still routes.
    for accounts in [1, 2] {
        let output = try FB.build(fix2Input("이 함수를 리팩터링해 줘", v2: false, accounts: accounts, light: false, local: nil))
        let claude = output.exclusions.filter { $0.provider == "claude" }
        try check(!output.candidates.isEmpty && !claude.isEmpty && claude.allSatisfy { $0.reason == "claude_pins_unverified" },
                  "S6-L33: \(accounts) account(s): every Claude exclusion is claude_pins_unverified: \(Set(claude.map(\.reason)))")
        try check(FC.Exclusion.reasons.contains("claude_pins_unverified"), "S6-L33: the contract admits the reason")
    }
    // S6-L33 (M-1): the primary verified, a secondary did not; a named model missing from the catalog is refused with
    // both facts, unlinked. Without the secondary failure it stays the ordinary hold.
    var secondary = fix2Input("claude-haiku-5-5로 돌려. 안녕이라고만 답해줘.", unverified: false, light: false, local: nil)
    secondary.claudeModels = [.init(model: "claude-opus-5-5", supportedEfforts: ["high"])]
    secondary.claudeSecondaryPinsUnverified = "claude pin 2.1.325: version not verified"
    try check(outcome(secondary) == "secondary:claude-haiku-5-5", "S6-L33 (M-1): a named model only a failed secondary serves is refused")
    let message = FB.claudeSecondaryPinMessage(secondary, model: "claude-haiku-5-5", outputLanguage: "auto")
    try check(message.contains("claude pin 2.1.325: version not verified") && message.contains("claude-haiku-5-5") &&
              !message.contains("because") && !message.contains("때문"),
              "S6-L33 (M-1): the sentence states the two facts without linking them: \(message)")
    var noSecondaryFailure = secondary
    noSecondaryFailure.claudeSecondaryPinsUnverified = nil
    try check(outcome(noSecondaryFailure) == "empty", "S6-L33 (M-1): without a failed secondary it stays the ordinary hold")
    let pinnedWithFailedSecondary = ClaudeCLI.Resolution(primary: fix2Primary, secondaries: [],
        diagnostics: ["claude pin 2.1.325: version not verified"], pinsConfigured: true)
    let doctor = ClaudeCLI.doctorLine(pinnedWithFailedSecondary, status: nil)
    try check(ClaudeCLI.repair(pinnedWithFailedSecondary) == ClaudeCLI.pinRepair && doctor.contains(" — repair: " + ClaudeCLI.pinRepair) &&
              doctor.hasPrefix("Claude CLI: pinned 2.1.290 (primary)") && !doctor.contains("not run") &&
              ClaudeCLI.repair(fix2Pinned) == nil,
              "S6-L33 (M-1): repair() and doctor give the repair for a failed secondary, never 'Claude is not run'")
    // S6-L33: the App and CLI text of a hold that includes the reason.
    let held = ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero,claude_pins_unverified")
    try check(held?.contains(ClaudeCLI.pinRepairShort) == true || held?.contains(ClaudeCLI.pinRepairShortKorean) == true,
              "S6-L33: the hold names the pin failure and its repair")
    try check(held?.contains("quota_zero") == true && held?.contains("used up") == false && held?.contains("소진") == false &&
              held?.lowercased().contains("sign in") == false && held?.contains("로그인") == false &&
              ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero") == nil,
              "S6-L33: Codex's own reason is still stated; never 'usage used up' or a sign-in")
}

// MARK: S6-L35 / S6-L37 — the refusal on every surface; the dispatch-guard reason

private func runFix2Surfaces(check: (Bool, String) throws -> Void) throws {
    func snapshot(_ state: String, _ error: String, _ refusal: (String, String)?) throws -> FC.Snapshot {
        var object: [String: Any] = ["schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64),
            "state": state, "revision": 3, "children": [Any](), "result": NSNull(), "error": error]
        if let refusal { object["refusal"] = ["kind": refusal.0, "message": refusal.1] }
        return try FC.decodeSnapshot(JSONSerialization.data(withJSONObject: object))
    }
    for (state, error, kind) in [("held", "catalog_failed", "claude_pins_unverified"), ("failed", "intent_unresolved", "intent_unresolved")] {
        let sentence = "fixture refusal sentence (\(kind))"
        let lines = FC.runSummaryLines(try snapshot(state, error, (kind, sentence)))
        let at = lines.firstIndex(of: sentence), preserved = lines.firstIndex(of: "Preserved state: " + error)
        try check(at != nil && preserved != nil && at! < preserved! && lines[at! + 1] == FC.refusalReceiptNote(try snapshot(state, error, (kind, sentence))),
                  "S6-L35: os1 run prints the \(kind) sentence and its receipt note before 'Preserved state:': \(lines)")
    }
    let pinsHold = FC.runSummaryLines(try snapshot("held", "no_routable_candidate:quota_zero,claude_pins_unverified", nil))
    try check(pinsHold.contains(where: { $0 == ClaudeCLI.pinsHoldText("no_routable_candidate:quota_zero,claude_pins_unverified") }),
              "S6-L33: os1 run names the pin failure of a no_routable_candidate hold")
    // S6-L37: every dispatch-guard refusal names the row's binary and the current verified pins.
    try check(ClaudeCLI.dispatchRefusalReason(rowBinary: fix2Secondary, current: ClaudeCLI.Resolution(primary: fix2Primary, secondaries: [],
                diagnostics: [], pinsConfigured: true)) ==
              "dispatch refused: the row's binary 2.1.325 (secondary) is not in the current verification (verified primary 2.1.290, secondaries none)" &&
              ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: ClaudeCLI.unreadablePins).contains("none (a base-lookup row)") &&
              ClaudeCLI.dispatchRefusalReason(rowBinary: nil, current: ClaudeCLI.unreadablePins).contains("Claude CLI pins not verified"),
              "S6-L37: a dispatch-guard refusal names the row's binary and the current verified primary and secondaries")
}

// MARK: S6-L38 — an in-word apostrophe is not a quote opener

private func runFix2QuoteRule(check: (Bool, String) throws -> Void) throws {
    let known: Set<String> = ["gpt-6-sol", "gpt-6.2-sol", "claude-opus-5-5", "claude-opus-4-8"]
    for text in ["Fix OS-1's codex routing for light questions.", "Keep the effort table; don’t touch the codex profile.",
                 "Build the repository as requested and verify the build.\n\nFix GPT-5's codex note.",
                 "Fix the 2.1.290 CLI's inventory parse; keep the effort table."] {
        let read = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        try check(read.intent.state == "resolved", "S6-L38: an in-word apostrophe is no quote: \(text) → \(String(describing: read.reason))")
    }
    // A real quote stays a quote. A closed quote around a model id is data, as before S6-L38 (the a0da27a9 parser
    // reads it the same way: resolved, nothing bound); an unclosed one leaves the reading unresolved.
    for text in ["\"gpt-6.2-sol\" 문자열을 문서에서 지워줘", "‘gpt-6.2-sol’ 문자열을 지워줘"] {
        let read = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        try check(read.intent.exactModel == nil && read.intent.modelFamily == nil && read.intent.state == "resolved",
                  "S6-L38: a quoted model id stays quoted data, never a pin: \(text)")
    }
    for text in ["Use 'codex for this", "Use “codex for this"] {
        let read = RoutingIntent.parseV2Explained(text, knownModelIDs: known)
        guard case .quoted? = read.reason else { try check(false, "S6-L38: an unclosed real quote stays a quote: \(text)"); continue }
        try check(read.intent.state == "unresolved", "S6-L38: an unclosed real quote stays a quote: \(text)")
    }
    try check(RoutingIntent.parseV2("'gpt-6.2-sol'로 돌려", knownModelIDs: known).exactModel == "gpt-6.2-sol",
              "S6-L38: a Korean particle after a closing quote keeps the literal pin")
    // The pair rule too: a digit-letter apostrophe never opens a quote pair that a later possessive ("builders'")
    // closes. The a0da27a9 parser read the words between them as quoted data and dropped the directive inside.
    let codexPair = RoutingIntent.parseV2Explained("Fix OS-1's runners: use codex for the builders' notes.", knownModelIDs: known)
    try check(codexPair.intent.state == "resolved" && codexPair.intent.allowedSurfaces == ["codex"],
              "S6-L38: an in-word apostrophe never opens a quote pair: \(codexPair.intent.allowedSurfaces)")
    try check(RoutingIntent.parseV2("Fix GPT-5's runners: use claude-opus-4-8 for the builders' notes.", knownModelIDs: known)
                .exactModel == "claude-opus-4-8", "S6-L38: a pin after an in-word apostrophe is read, not quoted away")
}
