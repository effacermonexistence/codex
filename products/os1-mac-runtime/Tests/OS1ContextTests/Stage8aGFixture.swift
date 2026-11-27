import Darwin
import Foundation
import OS1Context

/// Release 8a item G (LEAD-DECISIONS-6 lines 516 and 534; amends S6-L23,
/// S6-L51 and S6-L58): a pin whose runs keep being interrupted is recorded as
/// that pin's own failure after `ClaudePinVerifier.abortBound` consecutive
/// measurements of the same file, with the usual backoff and the repair,
/// instead of staying "verification still running" for ever. A deliberate
/// stop (a cancellation, SIGTERM, SIGINT, SIGHUP, SIGQUIT) never counts.
/// Every run's end goes through the verifier's own verdicts, so the
/// classification and the bound are tested together. Fixed clock; no process.
func runStage8aInterruptions(_ check: (Bool, String) throws -> Void) throws {
    typealias V = ClaudePinVerifier
    let primary = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
    let secondary = ClaudeCLI.Binary(path: "/pins/2.1.325/claude", version: "2.1.325", sha256: String(repeating: "b", count: 64), primary: false)
    func pinsData(_ binaries: [ClaudeCLI.Binary]) throws -> Data {
        try JSONEncoder().encode(ClaudeCLI.PinsFile(pins: binaries.map {
            ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID, primary: $0.primary) }))
    }
    let both = try pinsData([primary, secondary])
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    // Review gap1-1: counted interruptions of one file are at least this far apart (G-6 checks a sooner one).
    let gap = V.interruptionSpacing
    /// The pinned files and how their next runs end (per path, in order; none left: the run exits with its answer).
    final class World {
        var stamps: [String: String], versions: [String: String], shas: [String: String]
        var signatureEnds: [String: [V.RunEnd]] = [:], versionEnds: [String: [V.RunEnd]] = [:]
        var signatureRuns: [String: Int] = [:], versionRuns: [String: Int] = [:]
        init(_ binaries: [ClaudeCLI.Binary]) {
            stamps = Dictionary(uniqueKeysWithValues: binaries.map { ($0.path, "s" + $0.version) })
            versions = Dictionary(uniqueKeysWithValues: binaries.map { ($0.path, $0.version) })
            shas = Dictionary(uniqueKeysWithValues: binaries.map { ($0.path, $0.sha256) })
        }
        private func next(_ ends: inout [String: [V.RunEnd]], _ path: String) -> V.RunEnd {
            guard var queue = ends[path], !queue.isEmpty else { return .exited }
            let end = queue.removeFirst(); ends[path] = queue
            return end
        }
        /// Review gap1-1 (round 2): the os1 process's counted stamps (`IO.counted`); `newProcess` starts a later process.
        var counted = V.CountedInterruptions()
        func newProcess() { counted = V.CountedInterruptions() }
        var io: V.IO {
            var made = V.IO(stamp: { self.stamps[$0] }, pathAllowed: { ClaudeCLI.pinPathInside($0, directory: "/pins") },
                 sha256: { self.shas[$0] },
                 signature: { path in
                     self.signatureRuns[path, default: 0] += 1
                     return V.signatureVerdict(end: self.next(&self.signatureEnds, path), verified: true, timeout: 60)
                 },
                 versionReport: { path in
                     self.versionRuns[path, default: 0] += 1
                     let end = self.next(&self.versionEnds, path)
                     return V.versionVerdict(versionHomeUsable: true, end: end, version: end == .exited ? self.versions[path] : nil, timeout: 20)
                 })
            made.counted = counted
            return made
        }
    }
    // Review gap1-1 (round 2): one os1 process counts an interrupted file at most once, so each measurement made by
    // this helper is a later os1 process (a later build, poll or adapter), a spacing apart unless a check says
    // otherwise. G-6 and G-11 keep callers in one process.
    func measure(_ world: World, _ state: V.State, at now: Date) -> V.Measurement {
        world.newProcess()
        return V.measure(pinsData: both, pinsDirectory: "/pins", state: state, now: now, io: world.io)
    }
    func streak(_ state: V.State, _ binary: ClaudeCLI.Binary = primary) -> V.Interruption? { state.interrupted?[binary.path] }
    let codesignCause = "codesign did not finish within 60 s (stopped by OS-1)"
    func recorded(_ cause: String, _ count: Int = 3) -> String { "\(cause) in \(count) consecutive measurements; counted as a failure" }

    // ---- G-1: the primary's codesign is stopped at OS-1's time bound three times in a row.
    try check(V.abortBound == 3, "G-1: the bound is three consecutive interrupted measurements")
    let world = World([primary, secondary])
    world.signatureEnds[primary.path] = [.stopped, .stopped, .stopped]
    var state = V.State()
    let m1 = measure(world, state, at: t0); state = m1.state
    let m2 = measure(world, state, at: t0.addingTimeInterval(gap)); state = m2.state
    try check(m1.resolution == V.inProgress && m1.partial && m1.aborted && m1.state.failed.isEmpty && m1.validUntil == nil &&
              streak(m1.state) == V.Interruption(stamp: "s2.1.290", count: 1, cause: codesignCause, at: t0) &&
              m2.resolution == V.inProgress && m2.partial && m2.state.failed.isEmpty &&
              streak(m2.state) == V.Interruption(stamp: "s2.1.290", count: 2, cause: codesignCause, at: t0.addingTimeInterval(gap)) &&
              m2.state.verified[secondary.path] != nil && ClaudeCLI.repair(m2.resolution) == nil &&
              ClaudeCLI.unavailableReason(m2.resolution) == ClaudeCLI.verificationPendingReason,
              "G-1: below the bound an interrupted primary is 'verification in progress' as before: nothing failed, no repair, " +
              "the streak counted (\(String(describing: streak(m1.state))), \(String(describing: streak(m2.state))))")
    let t3 = t0.addingTimeInterval(2 * gap)
    let m3 = measure(world, state, at: t3); state = m3.state
    let failure = m3.state.failed[primary.path]
    try check(m3.resolution.primary == nil && !m3.resolution.verificationPending && m3.resolution.unavailable && !m3.aborted && !m3.partial &&
              m3.resolution.diagnostics.first == "claude pin 2.1.290: " + recorded(codesignCause) &&
              failure?.reason == recorded(codesignCause) && failure?.failures == 1 && failure?.stamp == "s2.1.290" &&
              failure?.retryAt == t3.addingTimeInterval(60) && m3.validUntil == t3.addingTimeInterval(60) && streak(m3.state)?.count == 3,
              "G-1: the third is that pin's own failure with the usual backoff, published until its retry time: " +
              "\(m3.resolution.diagnostics) \(String(describing: failure))")
    try check(ClaudeCLI.repair(m3.resolution) == ClaudeCLI.pinRepair &&
              ClaudeCLI.unavailableReason(m3.resolution) != ClaudeCLI.verificationPendingReason &&
              ClaudeCLI.unavailableReason(m3.resolution).contains(recorded(codesignCause)) &&
              ClaudeCLI.inventoryPlan(m3.resolution) == .unavailable(m3.resolution.diagnostics) &&
              ClaudeCLI.inventoryPlan(m2.resolution) == .pending(m2.resolution.diagnostics),
              "G-1: the resolution reads as failed pins (the repair, the inventory plan), no longer as pending")
    let failedBuild = try RCCNativeCatalogBuilder.build(stage8aPinsInput("안녕이라고만 답해줘", pinsReason: ClaudeCLI.unavailableReason(m3.resolution)))
    let pendingBuild = try RCCNativeCatalogBuilder.build(stage8aPinsInput("안녕이라고만 답해줘", pinsReason: ClaudeCLI.unavailableReason(m2.resolution)))
    func claudeReasons(_ output: RCCNativeCatalogBuilder.Output) -> Set<String> { Set(output.exclusions.filter { $0.provider == "claude" }.map(\.reason)) }
    let otherReasons: Set<String> = ["claude_pins_unverified", "claude_pins_verifying", "signed_out", "model_unavailable"]
    try check(claudeReasons(failedBuild).intersection(otherReasons) == ["claude_pins_unverified"] &&
              claudeReasons(pendingBuild).intersection(otherReasons) == ["claude_pins_verifying"] &&
              !failedBuild.candidates.contains { $0["surface"] as? String == "claude" } && !pendingBuild.candidates.contains { $0["surface"] as? String == "claude" },
              "G-1: the catalog excludes Claude as claude_pins_unverified after the bound (claude_pins_verifying below it); no Claude row either way: " +
              "\(claudeReasons(failedBuild)) \(claudeReasons(pendingBuild))")

    // ---- G-2: every counted cause, for both runs.
    let causes: [(String, Bool, V.RunEnd, String)] = [
        ("--version stopped at its bound", false, .stopped, "--version did not finish within 20 s (stopped by OS-1)"),
        ("codesign killed", true, .signaled(SIGKILL), "codesign was killed (SIGKILL)"),
        ("--version killed", false, .signaled(SIGKILL), "--version was killed (SIGKILL)"),
        ("--version: no processes", false, .launchFailed(EAGAIN), "--version could not be started (EAGAIN)"),
        ("codesign missing", true, .launchFailed(ENOENT), "codesign could not be started (ENOENT)"),
        ("--version: no capture files", false, .notStarted(pinnedFile: false), "--version could not be started (no capture files or handles)"),
        ("codesign: no capture files", true, .notStarted(pinnedFile: false), "codesign could not be started (no capture files or handles)"),
    ]
    for (label, signature, end, cause) in causes {
        let w = World([primary, secondary])
        if signature { w.signatureEnds[primary.path] = [end, end, end] } else { w.versionEnds[primary.path] = [end, end, end] }
        var s = V.State(), resolutions: [ClaudeCLI.Resolution] = []
        for index in 0..<3 { let m = measure(w, s, at: t0.addingTimeInterval(Double(index) * gap)); s = m.state; resolutions.append(m.resolution) }
        try check(resolutions[0] == V.inProgress && resolutions[1] == V.inProgress &&
                  resolutions[2].diagnostics.first == "claude pin 2.1.290: " + recorded(cause) && s.failed[primary.path]?.failures == 1 &&
                  s.failed[primary.path]?.retryAt == t0.addingTimeInterval(2 * gap + 60) && ClaudeCLI.repair(resolutions[2]) == ClaudeCLI.pinRepair,
                  "G-2: \(label): pending twice, then recorded with its cause: \(resolutions[2].diagnostics.first ?? "nil")")
    }

    // ---- G-3: a deliberate stop neither adds to the streak nor ends it.
    let deliberate = World([primary, secondary])
    deliberate.signatureEnds[primary.path] = [.stopped, .signaled(SIGTERM), .cancelled, .signaled(SIGINT), .signaled(SIGHUP), .signaled(SIGQUIT), .stopped, .stopped]
    var stopState = V.State(), stopResolutions: [ClaudeCLI.Resolution] = [], stopStreaks: [Int] = []
    for index in 0..<7 {
        let m = measure(deliberate, stopState, at: t0.addingTimeInterval(Double(index) * gap))
        stopState = m.state; stopResolutions.append(m.resolution); stopStreaks.append(streak(m.state)?.count ?? 0)
    }
    try check(stopResolutions.allSatisfy { $0 == V.inProgress } && stopState.failed.isEmpty && stopStreaks == [1, 1, 1, 1, 1, 1, 2],
              "G-3: SIGTERM (OS-1's own deferral), a cancellation, SIGINT, SIGHUP and SIGQUIT are never counted: the streak is \(stopStreaks)")
    let afterStops = measure(deliberate, stopState, at: t0.addingTimeInterval(7 * gap))
    try check(afterStops.resolution.diagnostics.first == "claude pin 2.1.290: " + recorded(codesignCause) && afterStops.state.failed[primary.path]?.failures == 1,
              "G-3: the third counted interruption is recorded, whatever lies between: \(afterStops.resolution.diagnostics.first ?? "nil")")

    // ---- G-4: another file, or a result, ends the streak.
    let replaced = World([primary, secondary])
    replaced.signatureEnds[primary.path] = [.stopped, .stopped, .stopped]
    var replacedState = V.State()
    for index in 0..<2 { replacedState = measure(replaced, replacedState, at: t0.addingTimeInterval(Double(index) * gap)).state }
    replaced.stamps[primary.path] = "s2.1.290-replaced"
    let afterReplace = measure(replaced, replacedState, at: t0.addingTimeInterval(2 * gap))
    try check(afterReplace.resolution == V.inProgress && afterReplace.state.failed.isEmpty &&
              streak(afterReplace.state) == V.Interruption(stamp: "s2.1.290-replaced", count: 1, cause: codesignCause, at: t0.addingTimeInterval(2 * gap)),
              "G-4: a replaced file starts its own streak (pending again): \(String(describing: streak(afterReplace.state)))")
    let answered = World([primary, secondary])
    answered.signatureEnds[primary.path] = [.stopped, .stopped]
    answered.versions[primary.path] = "9.9.9"
    var answeredState = V.State()
    for index in 0..<2 { answeredState = measure(answered, answeredState, at: t0.addingTimeInterval(Double(index) * gap)).state }
    let wrongVersion = measure(answered, answeredState, at: t0.addingTimeInterval(2 * gap)); answeredState = wrongVersion.state
    try check(wrongVersion.state.failed[primary.path]?.reason == "version not verified" && wrongVersion.state.failed[primary.path]?.failures == 1 &&
              wrongVersion.state.interrupted == nil && wrongVersion.resolution.diagnostics.first == "claude pin 2.1.290: version not verified",
              "G-4: a run that answers ends the streak (here a wrong version: that pin's own failure, the streak cleared)")
    answered.signatureEnds[primary.path] = [.stopped, .stopped]
    let afterRetry = t0.addingTimeInterval(2 * gap + 60)
    var againResolutions: [ClaudeCLI.Resolution] = []
    for index in 0..<2 {
        let m = measure(answered, answeredState, at: afterRetry.addingTimeInterval(Double(index) * gap)); answeredState = m.state; againResolutions.append(m.resolution)
    }
    try check(againResolutions.allSatisfy { $0 == V.inProgress } && streak(answeredState)?.count == 2 &&
              answeredState.failed[primary.path]?.reason == "version not verified" && answeredState.failed[primary.path]?.failures == 1,
              "G-4: after that failure's retry time two more interruptions are pending again (a new streak, nothing new recorded)")
    let crashed = World([primary, secondary])
    crashed.versionEnds[primary.path] = [.stopped, .stopped, .signaled(SIGSEGV), .stopped, .stopped]
    var crashState = V.State(), crashStreaks: [Int] = []
    for index in 0..<3 { let m = measure(crashed, crashState, at: t0.addingTimeInterval(Double(index) * gap)); crashState = m.state; crashStreaks.append(streak(m.state)?.count ?? 0) }
    try check(crashStreaks == [1, 2, 0] && crashState.failed[primary.path]?.reason == "version not verified",
              "G-4: a crash signal is a result too: it ends the streak (\(crashStreaks))")

    // ---- G-5: after the bound.
    let runsBefore = world.signatureRuns[primary.path] ?? 0
    let inBackoff = measure(world, state, at: t3.addingTimeInterval(30))
    try check((world.signatureRuns[primary.path] ?? 0) == runsBefore && (world.versionRuns[primary.path] ?? 0) == 0 && inBackoff.state == state &&
              inBackoff.resolution.diagnostics.first == "claude pin 2.1.290: " + recorded(codesignCause) + "; retried after " +
                  ISO8601DateFormatter().string(from: t3.addingTimeInterval(60)) &&
              inBackoff.validUntil == t3.addingTimeInterval(60) && ClaudeCLI.repair(inBackoff.resolution) == ClaudeCLI.pinRepair,
              "G-5: during the backoff nothing is run and the pin stays failed with its retry time: \(inBackoff.resolution.diagnostics.first ?? "nil")")
    world.signatureEnds[primary.path] = [.stopped]
    let t4 = t3.addingTimeInterval(60)
    let fourth = measure(world, state, at: t4); state = fourth.state
    try check(fourth.resolution.diagnostics.first == "claude pin 2.1.290: " + recorded(codesignCause, 4) && state.failed[primary.path]?.failures == 2 &&
              state.failed[primary.path]?.retryAt == t4.addingTimeInterval(120) && streak(state)?.count == 4 && !fourth.partial &&
              (world.signatureRuns[primary.path] ?? 0) == runsBefore + 1,
              "G-5: after the retry time one more interruption is recorded at once, the backoff doubled: \(fourth.resolution.diagnostics.first ?? "nil")")
    let healed = measure(world, state, at: t4.addingTimeInterval(120)); state = healed.state
    try check(healed.resolution.primary == primary && healed.resolution.secondaries == [secondary] && healed.resolution.diagnostics.isEmpty &&
              state.failed.isEmpty && state.interrupted == nil && state.verified[primary.path] != nil && healed.validUntil == nil,
              "G-5: a run that answers verifies the pin and clears its failure and its streak")

    // ---- G-6: a secondary, through the gate (a measurement with an interrupted pin is not published below the bound).
    // Review gap1-1: every caller that resolves the pins measures an interrupted pin again (a catalog build, a health
    // poll and an adapter each have up to three); inside the spacing they count it once and the pin stays pending.
    let gated = World([primary, secondary])
    gated.versionEnds[secondary.path] = [V.RunEnd](repeating: .stopped, count: 5)
    var gate = V.Gate()
    var gateState = V.State(), gateNow = t0
    func resolve() -> ClaudeCLI.Resolution {
        gate.resolution(read: { ("stamp", both) }, clock: { gateNow }, outcome: { data, start in
            let measured = V.measure(pinsData: data, pinsDirectory: "/pins", state: gateState, now: start, io: gated.io)
            gateState = measured.state
            return (measured.resolution, measured.validUntil, !measured.partial)
        })
    }
    // Review gap1-1 (round 2): a later os1 process has its own gate and its own counted stamps; the state is shared.
    func laterProcess() { gated.newProcess(); gate = V.Gate() }
    let pendingLine = "claude pin 2.1.325: " + ClaudeCLI.pinPendingNote
    let versionCause = "--version did not finish within 20 s (stopped by OS-1)"
    let g1 = resolve(), g2 = resolve()
    gateNow = t0.addingTimeInterval(30)
    laterProcess()
    let g3 = resolve()
    try check(g1.primary == primary && g1.secondaries.isEmpty && g1.diagnostics == [pendingLine] && g2 == g1 && g3 == g1 &&
              gated.versionRuns[secondary.path] == 3 && gateState.failed.isEmpty &&
              streak(gateState, secondary) == V.Interruption(stamp: "s2.1.325", count: 1, cause: versionCause, at: t0) &&
              ClaudeCLI.repair(g3) == nil,
              "G-6: three resolving callers of one interrupted file inside the spacing (two of one build, a poll of a later process) count it " +
              "once: pending, nothing recorded, measured again by each (\(gated.versionRuns[secondary.path] ?? 0) runs, streak " +
              "\(streak(gateState, secondary)?.count ?? 0))")
    gateNow = t0.addingTimeInterval(gap)
    laterProcess()
    let g4 = resolve()
    gateNow = t0.addingTimeInterval(2 * gap)
    laterProcess()
    let g5 = resolve()
    gateNow = t0.addingTimeInterval(2 * gap + 30)
    let g6 = resolve()
    try check(g4 == g1 && g5.primary == primary && g5.secondaries.isEmpty && g5.diagnostics == ["claude pin 2.1.325: " + recorded(versionCause)] &&
              g6 == g5 && gated.versionRuns[secondary.path] == 5 && gateState.failed[secondary.path]?.failures == 1 &&
              gateState.failed[secondary.path]?.retryAt == t0.addingTimeInterval(2 * gap + 60) && ClaudeCLI.repair(g5) == ClaudeCLI.pinRepair &&
              gate.published(read: { ("stamp", both) }, now: gateNow) == g5,
              "G-6: a spacing apart each later process counts it; at the bound the secondary is recorded and the measurement published " +
              "(reused, no run); the primary keeps running, with the repair: \(g5.diagnostics)")

    // ---- G-7: the classifier.
    let outside: [Int32] = [SIGTERM, SIGINT, SIGHUP, SIGQUIT], crashes: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP, SIGFPE, SIGSYS]
    for (run, timeout) in [("codesign", 60), ("--version", 20)] {
        try check(V.interruption(.stopped, run: run, timeout: timeout) == "\(run) did not finish within \(timeout) s (stopped by OS-1)" &&
                  V.interruption(.signaled(SIGKILL), run: run, timeout: timeout) == "\(run) was killed (SIGKILL)" &&
                  V.interruption(.notStarted(pinnedFile: false), run: run, timeout: timeout) == "\(run) could not be started (no capture files or handles)" &&
                  V.interruption(.launchFailed(EMFILE), run: run, timeout: timeout) == "\(run) could not be started (EMFILE)" &&
                  V.interruption(.launchFailed(0), run: run, timeout: timeout) == "\(run) could not be started (errno 0)",
                  "G-7: \(run): OS-1's time bound, SIGKILL and a run that could not be started are interruptions, each with its cause")
        try check(V.interruption(.exited, run: run, timeout: timeout) == nil && V.interruption(.cancelled, run: run, timeout: timeout) == nil &&
                  V.interruption(.notStarted(pinnedFile: true), run: run, timeout: timeout) == nil &&
                  (outside + crashes + [SIGUSR1]).allSatisfy { V.interruption(.signaled($0), run: run, timeout: timeout) == nil },
                  "G-7: \(run): an exit, a cancellation, every other signal and a pinned file that cannot be run are not interruptions")
    }
    try check(V.aborted(.cancelled) && V.aborted(.stopped) && outside.allSatisfy { V.aborted(.signaled($0)) } && V.abortSignals == Set(outside + [SIGKILL]),
              "G-7: a cancellation is an abort (S6-L51's table otherwise unchanged)")
    try check(V.signatureVerdict(end: .exited, verified: true, timeout: 60) == .done(true) &&
              V.signatureVerdict(end: .exited, verified: false, timeout: 60) == .done(false) &&
              V.signatureVerdict(end: .signaled(SIGSEGV), verified: false, timeout: 60) == .done(false) &&
              V.signatureVerdict(end: .stopped, verified: false, timeout: 7) == .interrupted("codesign did not finish within 7 s (stopped by OS-1)") &&
              V.signatureVerdict(end: .cancelled, verified: false, timeout: 60) == .aborted &&
              outside.allSatisfy { V.signatureVerdict(end: .signaled($0), verified: false, timeout: 60) == .aborted },
              "G-7: codesign's verdict: an answer, an interruption with its cause, or a deliberate stop")
    func version(_ end: V.RunEnd, home: Bool = true) -> V.Run<String?> { V.versionVerdict(versionHomeUsable: home, end: end, version: "2.1.290", timeout: 20) }
    try check(version(.stopped, home: false) == .failed(V.versionHomeUnusableReason) &&
              version(.launchFailed(ENOEXEC)) == .failed(V.unrunnableFileReason(ENOEXEC)) &&
              version(.notStarted(pinnedFile: true)) == .failed(V.unrunnableFileReason(nil)) &&
              version(.launchFailed(ENOMEM)) == .interrupted("--version could not be started (ENOMEM)") &&
              version(.cancelled) == .aborted && version(.signaled(SIGTERM)) == .aborted && version(.exited) == .done("2.1.290") &&
              V.versionVerdict(versionHomeUsable: true, end: .stopped, version: nil) == .interrupted("--version did not finish within 20 s (stopped by OS-1)"),
              "G-7: --version's verdict: S6-L58's own negative results first, then an interruption, a deliberate stop, or the answer")

    // ---- G-8: verify-state.json. The key exists only while a streak does; earlier builds read and write as before.
    let decoder = JSONDecoder(), encoder = JSONEncoder()
    let earlierJSON = #"{"schema":1,"verified":{"/pins/2.1.290/claude":{"stamp":"s","sha256":"a","version":"2.1.290"}},"failed":{}}"#
    let earlier = try decoder.decode(V.State.self, from: Data(earlierJSON.utf8))
    try check(earlier.interrupted == nil && earlier.verified.count == 1 && earlier.schema == 1,
              "G-8: a state an earlier build wrote (no key) decodes, with no streak")
    let withoutStreak = try JSONSerialization.jsonObject(with: encoder.encode(healed.state)) as? [String: Any] ?? [:]
    let withStreak = try JSONSerialization.jsonObject(with: encoder.encode(m2.state)) as? [String: Any] ?? [:]
    try check(Set(withoutStreak.keys) == ["schema", "verified", "failed"] && Set(withStreak.keys) == ["schema", "verified", "failed", "interrupted"] &&
              (withStreak["schema"] as? Int) == 1,
              "G-8: a state without a streak is encoded exactly as before (no key, schema 1): \(withoutStreak.keys.sorted())")
    struct EarlierState: Codable { var schema: Int; var verified: [String: V.Verified]; var failed: [String: V.Failure] }
    let readByEarlier = try decoder.decode(EarlierState.self, from: encoder.encode(m3.state))
    try check(readByEarlier.failed[primary.path]?.reason == recorded(codesignCause) && readByEarlier.schema == 1 &&
              (try decoder.decode(V.State.self, from: encoder.encode(m3.state))) == m3.state,
              "G-8: an earlier build decodes an 8a state (the key ignored); 8a round-trips it")
    let unpinned = V.measure(pinsData: try pinsData([primary]), pinsDirectory: "/pins", state: gateState, now: t0.addingTimeInterval(200), io: gated.io)
    try check(gateState.interrupted?[secondary.path] != nil && unpinned.state.interrupted == nil && unpinned.state.failed.isEmpty,
              "G-8: a path that is no longer pinned leaves no streak (and no failure) behind")

    // ---- G-9: the host's wiring (each site starts processes: a source check).
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    func source(_ name: String) throws -> String { try String(contentsOf: root.appendingPathComponent("Sources/OS1/" + name), encoding: .utf8) }
    let host = try source("ClaudeCLIHost.swift"), main = try source("main.swift")
    try check(main.contains("runEnd?(ExecutionCancellation.isCancelled ? .cancelled : .stopped)") && !main.contains("runEnd?(.stopped)"),
              "G-9: a cancelled run is told apart from one stopped at its time bound")
    try check(host.contains("return ClaudePinVerifier.signatureVerdict(end: end, verified: output?.0 == 0, timeout: timeout)") &&
              host.contains("static let versionTimeout = 20") &&
              host.contains("commandOutput(executable, arguments, timeout: versionTimeout, environmentOverrides: environment, runEnd: runEnd)") &&
              host.contains("static func versionCheck(_ path: String, versionHome: String?, timeout: Int = versionTimeout,") &&
              host.contains("return ClaudePinVerifier.versionVerdict(versionHomeUsable: versionHome != nil, end: end, version: version, timeout: timeout)"),
              "G-9: codesign and --version are judged by the verifier's verdicts, each with the time bound its run uses")
    try check(main.contains("let awakeCeiling = runEnd == nil ? nil : ProcessInfo.processInfo.systemUptime + TimeInterval(timeout)") &&
              main.contains("while process.isRunning && !(awakeCeiling.map({ ProcessInfo.processInfo.systemUptime >= $0 }) ?? watchdog.expired()) &&") &&
              host.contains("        io.now = { Date() }\n"),
              "G-9: a pin run is bounded on the awake clock, not the wall clock (review gap1-2); the host's measurements read the time " +
              "once their runs ended (review F-G-H-2)")

    // ---- G-10 (review F-G-H-2): a failure recorded at the bound waits from the end of its measurement. Each codesign
    // run here takes its whole bound (61 s on the measurement's clock), so a retry time taken from the measurement's
    // start would already have passed when the failure is published. Each measurement is a later os1 process.
    let slow = World([primary, secondary])
    slow.signatureEnds[primary.path] = [.stopped, .stopped, .stopped]
    var slowClock = t0, slowState = V.State(), slowMeasured: [V.Measurement] = []
    for index in 0..<3 {
        let start = t0.addingTimeInterval(Double(index) * 122)
        slowClock = start
        slow.newProcess()
        var io = slow.io
        let signature = io.signature
        io.signature = { path in
            if path == primary.path { slowClock = slowClock.addingTimeInterval(61) }
            return signature(path)
        }
        io.now = { slowClock }
        let m = V.measure(pinsData: both, pinsDirectory: "/pins", state: slowState, now: start, io: io)
        slowState = m.state; slowMeasured.append(m)
    }
    let slowFailure = slowState.failed[primary.path]
    try check(slowMeasured[0].resolution == V.inProgress && slowMeasured[1].resolution == V.inProgress &&
              slowFailure?.failures == 1 && slowFailure?.reason == recorded(codesignCause) &&
              slowClock == t0.addingTimeInterval(305) && slowFailure?.retryAt == t0.addingTimeInterval(365) &&
              slowMeasured[2].validUntil == t0.addingTimeInterval(365) && slowMeasured[2].validUntil.map { $0 > slowClock } == true &&
              streak(slowState) == V.Interruption(stamp: "s2.1.290", count: 3, cause: codesignCause, at: t0.addingTimeInterval(305)),
              "G-10: a failure recorded at the bound waits from the end of its measurement, so it is still in its backoff when published " +
              "(review F-G-H-2): \(String(describing: slowFailure)) \(String(describing: slowMeasured[2].validUntil))")

    // ---- G-11 (review gap1-1, round 2): one os1 process counts an interrupted file at most once. A build's three
    // resolving callers run back to back, each longer than the spacing: both pins' codesigns are stopped at their
    // bound (61 s each), so each measurement takes 122 s. The spacing alone would count the primary again at every
    // later caller (its last count is 61 s before that caller starts) and record it failed inside the build. The
    // process's counted stamps (`IO.counted`; the host's measurements share the process's set) count each pin once.
    let build = World([primary, secondary])
    build.signatureEnds = [primary.path: [.stopped, .stopped, .stopped], secondary.path: [.stopped, .stopped, .stopped]]
    let buildGate = V.Gate()
    var buildClock = t0, buildState = V.State(), buildResolutions: [ClaudeCLI.Resolution] = []
    var buildIO = build.io
    let buildSignature = buildIO.signature
    buildIO.signature = { path in buildClock = buildClock.addingTimeInterval(61); return buildSignature(path) }
    buildIO.now = { buildClock }
    for _ in 0..<3 {
        buildResolutions.append(buildGate.resolution(read: { ("stamp", both) }, clock: { buildClock }, outcome: { data, start in
            let measured = V.measure(pinsData: data, pinsDirectory: "/pins", state: buildState, now: start, io: buildIO)
            buildState = measured.state
            return (measured.resolution, measured.validUntil, !measured.partial)
        }))
    }
    let firstHostIO = V.IO(stamp: { _ in nil }, pathAllowed: { _ in false }, sha256: { _ in nil }, signatureVerified: { _ in false },
                           version: { _ in nil })
    let secondHostIO = V.IO(stamp: { _ in nil }, pathAllowed: { _ in false }, sha256: { _ in nil }, signatureVerified: { _ in false },
                            version: { _ in nil })
    try check(buildResolutions.allSatisfy { $0 == V.inProgress } && buildClock == t0.addingTimeInterval(6 * 61) &&
              build.signatureRuns[primary.path] == 3 && build.signatureRuns[secondary.path] == 3 && buildState.failed.isEmpty &&
              streak(buildState)?.count == 1 && streak(buildState, secondary)?.count == 1 &&
              firstHostIO.counted === V.processCounted && secondHostIO.counted === V.processCounted,
              "G-11: one os1 process counts an interrupted file at most once (review gap1-1, round 2): three callers of one " +
              "build, each longer than the spacing, leave both pins pending with streak 1 and nothing recorded (streaks " +
              "\(streak(buildState)?.count ?? 0) and \(streak(buildState, secondary)?.count ?? 0), failed " +
              "\(buildState.failed.keys.sorted())); every measurement of a process shares its set")

    // ---- G-12 (review F-G-H-2, round 2): the retry time is taken when the measurement ends and is published, not
    // when the failed pin's own runs end. Both pins' codesigns take their whole bound (61 s each), so the primary's
    // own runs end 61 s before its measurement does. Each measurement is a later os1 process, 244 s after the last.
    let pair = World([primary, secondary])
    pair.signatureEnds = [primary.path: [.stopped, .stopped, .stopped], secondary.path: [.stopped, .stopped, .stopped]]
    var pairClock = t0, pairState = V.State(), pairMeasured: [V.Measurement] = []
    func pairIO() -> V.IO {
        pair.newProcess()
        var io = pair.io
        let signature = io.signature
        io.signature = { path in pairClock = pairClock.addingTimeInterval(61); return signature(path) }
        io.now = { pairClock }
        return io
    }
    for index in 0..<3 {
        let start = t0.addingTimeInterval(Double(index) * 244)
        pairClock = start
        let m = V.measure(pinsData: both, pinsDirectory: "/pins", state: pairState, now: start, io: pairIO())
        pairState = m.state; pairMeasured.append(m)
    }
    let pairEnd = pairClock, pairRuns = pair.signatureRuns[primary.path]
    let pairAfter = V.measure(pinsData: both, pinsDirectory: "/pins", state: pairState, now: pairEnd, io: pairIO())
    try check(pairEnd == t0.addingTimeInterval(610) && pairState.failed[primary.path]?.failures == 1 &&
              pairState.failed[primary.path]?.reason == recorded(codesignCause) &&
              pairState.failed[primary.path]?.retryAt == pairEnd.addingTimeInterval(60) &&
              pairState.failed[secondary.path]?.retryAt == pairEnd.addingTimeInterval(60) &&
              pairMeasured[2].validUntil == pairEnd.addingTimeInterval(60) &&
              pair.signatureRuns[primary.path] == pairRuns && pairAfter.state.failed[primary.path]?.failures == 1,
              "G-12: a failure recorded at the bound waits from when its measurement ends and is published, after the later " +
              "pin's runs (review F-G-H-2, round 2): \(String(describing: pairState.failed[primary.path])) " +
              "\(String(describing: pairMeasured[2].validUntil)); measured at that end the pin is in its backoff (no run)")
}
