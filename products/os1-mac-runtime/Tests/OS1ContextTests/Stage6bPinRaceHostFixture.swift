import Foundation
import OS1Context

/// Release 6b, lead decisions S6-L14 and S6-L15 (A1, A2).
///
/// S6-L14 (stage5-20261121/LUA-CHECKS-20261122.md): when a catalog build in a
/// new process started its Claude probes in parallel, only the first probe
/// resolved the 3c pins; every other probe got the "verification in progress"
/// resolution (no primary) and ran the owner's own `~/.local/bin/claude`
/// (2.1.290). claude-fable-5-2 and claude-haiku-5-5, which only the 2.1.325
/// pin serves, were never offered, while status.json and doctor said "pinned".
/// Here a fresh `ClaudePinVerifier.Gate` is a fresh process (the published
/// measurement starts empty), and N threads are N parallel probes: all of them
/// get the one pinned resolution, run only the pinned paths (never the base
/// lookup), and list the 2.1.325-only models through the secondary on the
/// F6-C0 signed-in inventories of both accounts. Without the fix N-1 of them
/// got a resolution with no primary and ran the base lookup.
///
/// S6-L15 A1/A2 (DIAG-CONCURRENCY-CLI.md): the task preflight's loopback
/// Ollama read is bounded at 10 s and retried once, and a host step that
/// failed before Core reports its own enum code. Each check fails without the
/// fix (a single attempt, the former 2 s / 3 s bounds, the generic code).
func runStage6bPinRaceHostFixtures() throws {
    var checks = 0
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else { throw NSError(domain: "Stage6bPinRaceHostFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
        checks += 1
    }
    try runPinRaceFixtures(check: check)
    try runPinStatusFixtures(check: check)
    try runPinHostSourceFixtures(check: check)
    try runHostPreflightFixtures(check: check)
    print("Stage 6b pin race and host preflight (S6-L14, S6-L15 A1/A2): \(checks) checks OK")
}

/// A value several threads write under a lock.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    var current: Value { with { $0 } }
}

private let pinsDirectory = "/pins"
private let p290 = ClaudeCLI.Binary(path: "/pins/2.1.290/claude", version: "2.1.290", sha256: String(repeating: "a", count: 64), primary: true)
private let s325 = ClaudeCLI.Binary(path: "/pins/2.1.325/claude.app/Contents/MacOS/claude", version: "2.1.325",
                                    sha256: String(repeating: "b", count: 64), primary: false)
private let lookupPath = "/Users/someone/.local/bin/claude"

private func pinsData(_ binaries: [ClaudeCLI.Binary]) -> Data {
    try! JSONEncoder().encode(ClaudeCLI.PinsFile(pins: binaries.map {
        ClaudeCLI.Pin(version: $0.version, path: $0.path, sha256: $0.sha256, teamID: ClaudeCLI.expectedTeamID, primary: $0.primary)
    }))
}

// MARK: S6-L14 — N parallel probes in a fresh process

/// One probe as `ModelAvailability` runs it since S6-L14: the gate's resolution, then the inventory plan, the
/// login probe's executable, and the united rows of every binary the plan runs.
private struct PinProbe: Sendable {
    let resolution: ClaudeCLI.Resolution
    let plan: ClaudeCLI.InventoryPlan
    let login: String?
    let lookups: Int
    let rows: [String: [ClaudeNativeRow]]
}

/// The fake disk and the probes' bookkeeping, shared by the probe threads (every field under its own lock).
private final class PinRig: @unchecked Sendable {
    let t0 = ISO8601DateFormatter().date(from: "2026-11-22T21:00:00Z")!
    /// Each pinned file's stamp, hash and version. Every `--version` run sleeps, so the parallel probes really
    /// meet the measurement in progress.
    let disk = Locked([p290.path: (stamp: "s290", sha: p290.sha256, version: "2.1.290"),
                       s325.path: (stamp: "s325", sha: s325.sha256, version: "2.1.325")])
    let runs = Locked([String]())
    let measures = Locked(0)
    let reads = Locked(0)
    /// While positive, a measurement holds until this many reads happened (or 3 s passed): every parallel probe
    /// has then started, so each one met the measurement in progress.
    let holdUntilReads = Locked(0)
    let pins = pinsData([p290, s325])
    let inventories: [(account: String, primary: [[String: Any]], secondary: [[String: Any]])]
    init(inventories: [(account: String, primary: [[String: Any]], secondary: [[String: Any]])]) { self.inventories = inventories }

    var io: ClaudePinVerifier.IO {
        ClaudePinVerifier.IO(stamp: { path in self.disk.with { $0[path]?.stamp } },
                             pathAllowed: { ClaudeCLI.pinPathInside($0, directory: pinsDirectory) },
                             sha256: { path in self.disk.with { $0[path]?.sha } },
                             signatureVerified: { _ in true },
                             version: { path in
                                 Thread.sleep(forTimeInterval: 0.15)
                                 self.runs.with { $0.append(path) }
                                 return self.disk.with { $0[path]?.version } })
    }
    func read() -> (stamp: String, context: Data) {
        reads.with { $0 += 1 }
        return (ClaudePinVerifier.stamp(pinsData: pins, pinsDirectory: pinsDirectory, fileStamp: io.stamp), pins)
    }
    func measure(_ data: Data) -> ClaudePinVerifier.Gate.Measured {
        measures.with { $0 += 1 }
        let hold = holdUntilReads.current, deadline = Date().addingTimeInterval(3)
        while hold > 0, reads.current < hold, Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        let result = ClaudePinVerifier.measure(pinsData: data, pinsDirectory: pinsDirectory, state: ClaudePinVerifier.State(), now: t0, io: io)
        return (result.resolution, result.validUntil)
    }
    func probe(_ gate: ClaudePinVerifier.Gate) -> PinProbe {
        let resolution = gate.resolution(read: read, now: { self.t0 }, measure: measure)
        var lookups = 0
        let login = ClaudeCLI.probeExecutable(resolution, baseLookup: { lookups += 1; return lookupPath })
        let plan = ClaudeCLI.inventoryPlan(resolution)
        var rows: [String: [ClaudeNativeRow]] = [:]
        switch plan {
        case .pinned(let primary, let secondaries):
            for account in inventories {
                rows[account.account] = ClaudeCLI.served(
                    primary: ClaudeCLI.rows(account.primary, binary: primary, isSafe: ModelIdentifier.isSafe),
                    secondaries: secondaries.map { ClaudeCLI.rows(account.secondary, binary: $0, isSafe: ModelIdentifier.isSafe) }).rows
            }
        case .baseLookup: lookups += 1
        case .unavailable, .pending: break
        }
        return PinProbe(resolution: resolution, plan: plan, login: login, lookups: lookups, rows: rows)
    }
    /// `count` probe threads started together; returns once all are done.
    func parallel(_ count: Int, _ gate: ClaudePinVerifier.Gate) -> [PinProbe] {
        let results = Locked([PinProbe]()), group = DispatchGroup()
        for _ in 0..<count {
            group.enter()
            Thread { let result = self.probe(gate); results.with { $0.append(result) }; group.leave() }.start()
        }
        group.wait()
        return results.current
    }
    /// A probe on its own thread; `value` is set when it returns.
    func background(_ gate: ClaudePinVerifier.Gate, measure: @escaping @Sendable (Data) -> ClaudePinVerifier.Gate.Measured)
        -> Locked<ClaudeCLI.Resolution?> {
        let value = Locked<ClaudeCLI.Resolution?>(nil)
        Thread { let resolution = gate.resolution(read: self.read, now: { self.t0 }, measure: measure); value.with { $0 = resolution } }.start()
        return value
    }
}

private func runPinRaceFixtures(check: (Bool, String) throws -> Void) throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let fixtures = root.appendingPathComponent("Fixtures/claude-cli-lineup")
    /// The F6-C0 signed-in inventory of one account and pinned binary, with the lineup (OS-1's probe since 6b C1).
    func inventory(_ account: String, _ version: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("\(account)-\(version)-lineup.stdout.jsonl"))
        for line in data.split(separator: 10) {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  message["type"] as? String == "control_response", let response = message["response"] as? [String: Any],
                  let body = response["response"] as? [String: Any], let rows = body["models"] as? [[String: Any]] else { continue }
            return rows
        }
        throw NSError(domain: "Stage6bPinRaceHostFixture", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(account) \(version): no inventory"])
    }
    let rig = PinRig(inventories: try ["lua", "claude-2"].map { account in
        (account: account, primary: try inventory(account, "2.1.290"), secondary: try inventory(account, "2.1.325"))
    })

    // A fresh process: nothing published yet; 12 probes start together (the catalog's per-account inventory,
    // sign-in and usage probes, and more), and the measurement holds until every one of them has started.
    let parallel = 12
    rig.holdUntilReads.with { $0 = parallel }
    let all = rig.parallel(parallel, ClaudePinVerifier.Gate())
    rig.holdUntilReads.with { $0 = 0 }
    try check(all.count == parallel && rig.measures.current == 1 && rig.runs.current.sorted() == [p290.path, s325.path].sorted(),
              "S6-L14: \(parallel) parallel probes in a fresh process resolve the pins once (1 measurement, each pin run once): \(rig.measures.current)")
    try check(all.allSatisfy { $0.resolution.primary == p290 && $0.resolution.secondaries == [s325] && $0.resolution.mode == .pinned },
              "S6-L14: every parallel probe gets the pinned resolution, none the in-progress one: " +
              all.map { $0.resolution.mode.rawValue }.joined(separator: ","))
    try check(all.allSatisfy { $0.plan == .pinned(primary: p290, secondaries: [s325]) && $0.login == p290.path && $0.lookups == 0 },
              "S6-L14: every probe runs only the pinned paths (inventory on 2.1.290 + 2.1.325, login on the primary); the base lookup never runs")
    try check(rig.reads.current > parallel,
              "S6-L14: the other probes met the measurement in progress and waited for it (\(rig.reads.current) reads by \(parallel) probes)")
    for account in ["lua", "claude-2"] {
        let rows = all.map { $0.rows[account] ?? [] }
        try check(rows.allSatisfy { $0 == rows[0] } && !rows[0].isEmpty, "S6-L14 \(account): every parallel probe lists the same rows")
        let haiku = rows[0].filter { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) == "claude-haiku-5-5" }
        try check(!haiku.isEmpty && haiku.allSatisfy { $0.binary == s325 } &&
                  !rows[0].contains { $0.binary == nil || !$0.binary!.path.hasPrefix(pinsDirectory + "/") },
                  "S6-L14 \(account): claude-haiku-5-5 (2.1.325 only) is listed through the secondary; every row names a pinned binary")
    }
    let fable52 = (all[0].rows["claude-2"] ?? []).filter { ClaudeCLI.baseID($0.resolvedModel ?? $0.model) == "claude-fable-5-2" }
    try check(!fable52.isEmpty && fable52.allSatisfy { $0.binary == s325 },
              "S6-L14 claude-2: claude-fable-5-2 (needs 2.1.321) is served by the 2.1.325 secondary, never by 2.1.290")

    // What happened before 6b: the probes that met the measurement got this resolution. It now means "Claude is not
    // run" (the pins file exists), never the base lookup.
    var oldLookups = 0
    try check(ClaudePinVerifier.inProgress.unavailable && ClaudeCLI.inventoryPlan(ClaudePinVerifier.inProgress) ==
                .pending(ClaudePinVerifier.inProgress.diagnostics) &&
              ClaudeCLI.probeExecutable(ClaudePinVerifier.inProgress, baseLookup: { oldLookups += 1; return lookupPath }) == nil && oldLookups == 0,
              "S6-L14: the in-progress resolution never runs the base lookup")

    // Resolved once before the parallel probes (the catalog's order since 6b): the probes then only reuse it.
    rig.measures.with { $0 = 0 }; rig.runs.with { $0 = [] }
    let catalogGate = ClaudePinVerifier.Gate()
    let first = rig.probe(catalogGate)
    let reused = rig.parallel(parallel, catalogGate)
    try check(first.resolution.primary == p290 && rig.measures.current == 1 && rig.runs.current.count == 2 &&
              reused.allSatisfy { $0.resolution == first.resolution && $0.lookups == 0 },
              "S6-L14: resolved once before the parallel probes start, every probe reuses that resolution (no second measurement)")

    // A wait that outlasts its limit: that caller gets "still running" (S6-L23; Claude not run by it), never the base lookup.
    let slowGate = ClaudePinVerifier.Gate(waitLimit: 0.05)
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    let slow = rig.background(slowGate) { data in started.signal(); release.wait(); return rig.measure(data) }
    started.wait()
    let waited = rig.probe(slowGate)
    release.signal()
    while slow.current == nil { Thread.sleep(forTimeInterval: 0.01) }
    try check(waited.resolution == ClaudeCLI.verificationStillRunning &&
              waited.plan == .pending(ClaudeCLI.verificationStillRunning.diagnostics) &&
              waited.login == nil && waited.lookups == 0 && slow.current?.primary == p290,
              "S6-L14/S6-L23: a caller whose wait outlasts the limit runs nothing (never the base lookup); the measuring caller gets the pins")
    try check(rig.probe(slowGate).resolution.primary == p290, "S6-L14: once published, the measurement is reused")

    // G4 holds: a pinned file replaced while another caller measures is waited for and then measured itself, never run unhashed.
    let g4Gate = ClaudePinVerifier.Gate()
    rig.measures.with { $0 = 0 }
    let g4Started = DispatchSemaphore(value: 0), g4Release = DispatchSemaphore(value: 0)
    let g4First = rig.background(g4Gate) { data in g4Started.signal(); g4Release.wait(); return rig.measure(data) }
    g4Started.wait()
    rig.disk.with { $0[s325.path] = (stamp: "s325-replaced", sha: String(repeating: "e", count: 64), version: "2.1.325") }
    rig.runs.with { $0 = [] }
    let g4Waiter = rig.background(g4Gate) { rig.measure($0) }
    Thread.sleep(forTimeInterval: 0.1)
    try check(g4Waiter.current == nil, "G4 / S6-L14: a caller that meets a measurement of other files waits for it (no resolution meanwhile)")
    g4Release.signal()
    while g4Waiter.current == nil || g4First.current == nil { Thread.sleep(forTimeInterval: 0.01) }
    let g4 = g4Waiter.current ?? nil
    try check(rig.measures.current == 2 && g4?.primary == p290 && g4?.secondaries == [] &&
              g4?.diagnostics.contains("claude pin 2.1.325: sha256 mismatch") == true && !rig.runs.current.contains(s325.path),
              "G4 / S6-L14: after the wait the replaced file is measured by that caller (hash mismatch: dropped, never run)")
    rig.disk.with { $0[s325.path] = (stamp: "s325", sha: s325.sha256, version: "2.1.325") }

    // Two processes are two gates: each measures on its own.
    rig.measures.with { $0 = 0 }
    _ = rig.probe(ClaudePinVerifier.Gate()); _ = rig.probe(ClaudePinVerifier.Gate())
    try check(rig.measures.current == 2, "S6-L14: a published measurement belongs to one process")

    // B8 narrowed: no pins file is the only base-lookup mode; a configured file that fails is "not run".
    var lookups = 0
    let noPins = ClaudeCLI.resolve(pinsData: nil, pinsDirectory: pinsDirectory, measure: ClaudePinVerifier.refusing)
    try check(noPins.mode == .baseLookup && noPins.fallback && ClaudeCLI.inventoryPlan(noPins) == .baseLookup &&
              ClaudeCLI.probeExecutable(noPins, baseLookup: { lookups += 1; return lookupPath }) == lookupPath && lookups == 1,
              "B8: without a pins file the base lookup runs, as the base build")
    lookups = 0
    let broken = ClaudeCLI.resolve(pinsData: pinsData([p290, s325]), pinsDirectory: pinsDirectory, measure: ClaudePinVerifier.refusing)
    try check(broken.mode == .unavailable && !broken.fallback && broken.pinsConfigured &&
              ClaudeCLI.inventoryPlan(broken) == .unavailable(broken.diagnostics) &&
              ClaudeCLI.probeExecutable(broken, baseLookup: { lookups += 1; return lookupPath }) == nil && lookups == 0 &&
              broken.diagnostics.last == "claude pins: primary not verified (Claude is not run; never the base lookup)",
              "S6-L14: a pins file whose primary does not verify runs nothing, never the base lookup")
    try check(ClaudeCLI.unreadablePins.unavailable &&
              ClaudeCLI.resolve(pinsData: Data("{".utf8), pinsDirectory: pinsDirectory, measure: ClaudePinVerifier.refusing).unavailable,
              "S6-L14: an unreadable or malformed pins file is configured: nothing runs")
    // Dispatch: a row's own pinned binary; a row without one only without a pins file (S6-L17: against the
    // resolution at dispatch, so with the pins verified now).
    lookups = 0
    let verifiedNow = ClaudeCLI.Resolution(primary: p290, secondaries: [s325], diagnostics: [], pinsConfigured: true)
    try check(ClaudeCLI.dispatchExecutable(rowBinary: s325, current: verifiedNow, baseLookup: { lookups += 1; return lookupPath }) == s325.path &&
              ClaudeCLI.dispatchExecutable(rowBinary: nil, current: verifiedNow, baseLookup: { lookups += 1; return lookupPath }) == nil &&
              lookups == 0 &&
              ClaudeCLI.dispatchExecutable(rowBinary: nil, current: noPins, baseLookup: { lookups += 1; return lookupPath }) == lookupPath &&
              lookups == 1,
              "S6-L14: a dispatched row runs its pinned binary; a row without one is refused while pins are configured")

    // `pinsConfigured` is the existence of the file, readable or not (a dangling link counts).
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("os1-6b-pins-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: ClaudeCLI.pinsDirectory(home: home), withIntermediateDirectories: true)
    try check(!ClaudeCLI.pinsConfigured(home: home), "S6-L14: no pins file: not configured")
    try FileManager.default.createSymbolicLink(atPath: ClaudeCLI.pinsURL(home: home).path, withDestinationPath: home.path + "/missing.json")
    try check(ClaudeCLI.pinsConfigured(home: home), "S6-L14: a dangling pins link is configured")
    try FileManager.default.removeItem(at: ClaudeCLI.pinsURL(home: home))
    try Data(repeating: 32, count: 20_000).write(to: ClaudeCLI.pinsURL(home: home))
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: ClaudeCLI.pinsURL(home: home).path)
    try check(ClaudeCLI.pinsConfigured(home: home), "S6-L14: an oversized, unreadable pins file is configured")
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ClaudeCLI.pinsURL(home: home).path)
}

// MARK: S6-L14 / S6-L25 — status.json and doctor report what actually ran, per account

/// Synthetic dispatch-account ids (S6-L30: never a real account id in a fixture).
private let accountA = "0a1b2c3d-1111-4a4d-8b24-00000000000a"
private let accountB = "0b2c3d4e-2222-4e0e-9ff5-00000000000b"

private func runPinStatusFixtures(check: (Bool, String) throws -> Void) throws {
    let pinned = ClaudeCLI.Resolution(primary: p290, secondaries: [s325], diagnostics: [], pinsConfigured: true)
    let ran = ClaudeCLI.inventoryRan(primary: p290, secondaries: [(s325, failed: false)])
    try check(ran == ["2.1.290 pinned primary", "2.1.325 pinned"] &&
              ClaudeCLI.inventoryRan(primary: p290, secondaries: [(s325, failed: true)], primaryFailed: false) ==
                ["2.1.290 pinned primary", "2.1.325 pinned (inventory failed)"] &&
              ClaudeCLI.inventoryRan(primary: nil, secondaries: []) == [],
              "S6-L14: an inventory records each binary it ran (and one whose probe failed); nothing ran without a primary")
    var status = ClaudeCLI.measuredStatus(pinned, stored: [:], at: "t1")
    try check(status["mode"] as? String == "pinned" && status["primary"] as? String == "2.1.290" &&
              status["secondaries"] as? [String] == ["2.1.325"], "S6-L14: a measurement records mode pinned, the primary and the secondaries")
    status = ClaudeCLI.inventoryStatus(stored: status, account: accountA, ran: ran, diagnostics: [], at: "t2")
    let entryA = (status["accounts"] as? [String: Any])?[accountA] as? [String: Any]
    try check(entryA?["ran"] as? [String] == ran && entryA?["checked_at"] as? String == "t2" &&
              status["inventory_checked_at"] as? String == "t2",
              "S6-L14/S6-L25: an inventory records what it actually ran under its account id, with its own check time")
    let remeasured = ClaudeCLI.measuredStatus(pinned, stored: status, at: "t4")
    try check(((remeasured["accounts"] as? [String: Any])?[accountA] as? [String: Any])?["ran"] as? [String] == ran,
              "S6-L14: a later measurement keeps what the inventories ran")
    try check(ClaudeCLI.doctorLine(pinned, status: status) ==
                "Claude CLI: pinned 2.1.290 (primary) + 2.1.325\n  account 0a1b2c3d at t2: ran 2.1.290 pinned primary + 2.1.325 pinned",
              "S6-L14: doctor names the pins and what the last inventory ran: \(ClaudeCLI.doctorLine(pinned, status: status))")
    // The divergence the live check found (mode "pinned" while an account's inventory ran something else) is visible.
    let diverged = ClaudeCLI.inventoryStatus(stored: status, account: accountB, ran: [], diagnostics: [], at: "t5")
    try check(ClaudeCLI.doctorLine(pinned, status: diverged, labels: [accountB: "claude-2"]).contains(
                "account 0a1b2c3d at t2: ran 2.1.290 pinned primary + 2.1.325 pinned\n  account claude-2 (0b2c3d4e) at t5: ran nothing"),
              "S6-L14/S6-L25: doctor prints every account (an account whose inventory ran nothing too, under its label)")
    let unavailable = ClaudeCLI.resolve(pinsData: pinsData([p290]), pinsDirectory: pinsDirectory, measure: ClaudePinVerifier.refusing)
    try check(ClaudeCLI.measuredStatus(unavailable, stored: [:], at: "t6")["mode"] as? String == "unavailable" &&
              ClaudeCLI.doctorLine(unavailable, status: nil).hasPrefix("Claude CLI: pins NOT verified — Claude is not run (never the base lookup)") &&
              ClaudeCLI.doctorLine(ClaudeCLI.resolve(pinsData: nil, pinsDirectory: pinsDirectory, measure: ClaudePinVerifier.refusing),
                                   status: nil) == "Claude CLI: base lookup (no pins file)",
              "S6-L14: unverified pins are reported as not run; the base lookup only without a pins file")
}

// MARK: S6-L14 — the host wiring (a source check: these sites start processes)

private func runPinHostSourceFixtures(check: (Bool, String) throws -> Void) throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OS1")
    func source(_ name: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8) }
    let main = try source("main.swift"), host = try source("ClaudeCLIHost.swift"), availability = try source("ModelAvailability.swift")
    // The catalog resolves the pins once, before its parallel probes start.
    let catalog = main.components(separatedBy: "private func rccNativeCatalog(").dropFirst().first ?? ""
    // S6-L17: the one resolution also records the pin failure for the builder (`claudePinsUnverified`).
    // Lead decision S6-L29: the resolution is a task only the Claude probes await (the Codex probe never waits).
    let preResolve = "let pinsResolution = probe.contains(\"claude\") ? Task.detached { ClaudeCLIHost.resolution() } : nil"
    guard let resolved = catalog.range(of: preResolve), let codex = catalog.range(of: "let codexProbe = probe.contains(\"codex\")"),
          let claude = catalog.range(of: "let claudeProbe = probe.contains(\"claude\")"),
          let accounts = catalog.range(of: "let accountProbes = probe.contains(\"claude\") && multiClaude"),
          let quota = catalog.range(of: "let accountQuotaProbe = probe.contains(\"claude\") && multiClaude") else {
        throw NSError(domain: "Stage6bPinRaceHostFixture", code: 5, userInfo: [NSLocalizedDescriptionKey: "catalog probe sites not found"])
    }
    let codexBody = String(catalog[codex.lowerBound..<claude.lowerBound])
    let claudeBodies = String(catalog[claude.lowerBound..<quota.upperBound]) +
        (catalog[quota.upperBound...].components(separatedBy: "\n    } : nil").first ?? "")
    try check(main.components(separatedBy: preResolve).count == 2 &&
              resolved.lowerBound < codex.lowerBound && resolved.lowerBound < claude.lowerBound && resolved.lowerBound < accounts.lowerBound &&
              !codexBody.contains("pinsResolution") && !catalog[..<codex.lowerBound].contains("await pinsResolution") &&
              claudeBodies.components(separatedBy: "_ = await pinsResolution?.value").count == 7 &&
              claudeBodies.contains("if provider == \"claude\" { _ = await pinsResolution?.value }"),
              "S6-L14/S6-L29: the catalog resolves the pins once; only the Claude probes await it, never the Codex probe")
    // Every caller goes through the one gate; nothing returns the old in-progress fallback.
    try check(host.contains("private static let gate = ClaudePinVerifier.Gate()") && host.contains("return gate.resolution(read:") &&
              !host.contains(".baseLookup") && !host.contains("nonisolated(unsafe) private static var published") &&
              host.components(separatedBy: "ClaudePinVerifier.inProgress").count == 2,
              "S6-L14: the host resolves through the process gate (callers wait for a measurement, never fall back)")
    // The inventory runs what the plan says, records what ran, and never the base lookup with a pins file.
    try check(availability.contains("switch ClaudeCLI.inventoryPlan(resolution) {") &&
              availability.components(separatedBy: "ClaudeCLIHost.recordInventory(").count == 5 &&
              !availability.contains("guard let primary = resolution.primary else {") &&
              availability.contains("throw OS1Error.message(ClaudeCLIHost.unavailableReason(resolution))"),
              "S6-L14: the inventory follows the plan, records what ran for every outcome, and runs nothing with unverified pins")
    // The 6b lineup probe (Path 1) is the same probe: it passes through the same resolution.
    let probeBody = availability.components(separatedBy: "private static func probeClaudeModels(workspace: String, executable: String,")
        .dropFirst().first ?? ""
    try check(probeBody.contains("+ ClaudeCLI.lineupArguments") &&
              availability.components(separatedBy: "+ ClaudeCLI.lineupArguments").count == 2 &&
              availability.components(separatedBy: "let resolution = ClaudeCLIHost.resolution()").count == 2,
              "S6-L14: the lineup probe (Path 1) is the inventory probe, under the one resolution")
}

// MARK: S6-L15 A1/A2 — the task preflight's loopback reads

/// Runs an async fixture body from this synchronous runner.
private func blocking<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
    let result = Locked<Result<T, any Error>?>(nil)
    let done = DispatchSemaphore(value: 0)
    let worker = Task.detached {
        do { let value = try await body(); result.with { $0 = .success(value) } } catch { result.with { $0 = .failure(error) } }
        done.signal()
    }
    guard done.wait(timeout: .now() + 20) == .success, let value = result.current else {
        worker.cancel()
        throw NSError(domain: "Stage6bPinRaceHostFixture", code: 6, userInfo: [NSLocalizedDescriptionKey: "async fixture deadline"])
    }
    return try value.get()
}

private enum ScriptStep: Sendable { case status(Int), failure(URLError.Code) }
/// One scripted loopback read: what each attempt answers, and what was asked.
private func scripted(_ steps: [ScriptStep], attempts: Int = RCCHostPreflight.loopbackAttempts) throws
    -> (result: Result<(data: Data, status: Int), any Error>, fetches: Int, pauses: Int) {
    let log = Locked((fetches: 0, pauses: 0))
    let result = try blocking { () -> Result<(data: Data, status: Int), any Error> in
        do {
            return .success(try await RCCHostPreflight.read(attempts: attempts, pause: { log.with { $0.pauses += 1 } }) {
                let index = log.with { value -> Int in value.fetches += 1; return value.fetches - 1 }
                switch steps[min(index, steps.count - 1)] {
                case .status(let code): return (Data("body-\(code)".utf8), code)
                case .failure(let code): throw URLError(code)
                }
            })
        } catch { return .failure(error) }
    }
    let counts = log.current
    return (result, counts.fetches, counts.pauses)
}

private func runHostPreflightFixtures(check: (Bool, String) throws -> Void) throws {
    // A1: the bound. Before 6b: 2 s per request, 3 s per resource.
    let configuration = RCCHostPreflight.loopbackConfiguration()
    try check(configuration.timeoutIntervalForRequest == 10 && configuration.timeoutIntervalForResource == 12 &&
              RCCHostPreflight.loopbackAttempts == 2 && RCCHostPreflight.loopbackPauseNanoseconds == 1_000_000_000,
              "S6-L15 A1: each loopback read is bounded at 10 s per request (12 s per resource), with 2 attempts 1 s apart")
    // A1: a slow or dropped read is retried once; the first attempt's timeout no longer fails the task.
    let slowThenOK = try scripted([.failure(.timedOut), .status(200)])
    try check((try? slowThenOK.result.get())?.status == 200 && slowThenOK.fetches == 2 && slowThenOK.pauses == 1,
              "S6-L15 A1: a timed-out read is retried once and the answer is used")
    let singleAttempt = try scripted([.failure(.timedOut), .status(200)], attempts: 1)
    try check((try? singleAttempt.result.get()) == nil && singleAttempt.fetches == 1,
              "S6-L15 A1: with one attempt (the pre-6b read) the same stall fails the task")
    let serverThenOK = try scripted([.status(500), .status(200)])
    try check((try? serverThenOK.result.get())?.status == 200 && serverThenOK.fetches == 2,
              "S6-L15 A1: a 5xx (Ollama logs a client that hung up as a 500) is retried once")
    let refusedThenOK = try scripted([.failure(.cannotConnectToHost), .status(200)])
    try check((try? refusedThenOK.result.get())?.status == 200, "S6-L15 A1: a refused connection (Ollama restarting) is retried once")
    // A definite answer returns at once, with its body: the caller judges it exactly as before (fails closed).
    let notFound = try scripted([.status(404)])
    try check((try? notFound.result.get())?.status == 404 && (try? notFound.result.get())?.data == Data("body-404".utf8) &&
              notFound.fetches == 1 && notFound.pauses == 0, "S6-L15 A1: a definite non-5xx answer returns at once, with its body")
    // After the retry: a typed failure naming the step.
    let twoTimeouts = try scripted([.failure(.timedOut), .failure(.timedOut)])
    if case .failure(let error) = twoTimeouts.result {
        try check(error as? RCCHostPreflight.Failure == .ollamaTimeout && twoTimeouts.fetches == 2 && twoTimeouts.pauses == 1,
                  "S6-L15 A1: two timeouts end as rcc_host_ollama_timeout")
    } else { try check(false, "S6-L15 A1: two timeouts must fail") }
    for steps in [[ScriptStep.failure(.cannotConnectToHost), .failure(.networkConnectionLost)], [.status(503), .status(502)],
                  [.failure(.timedOut), .status(500)]] {
        let failed = try scripted(steps)
        if case .failure(let error) = failed.result {
            try check(error as? RCCHostPreflight.Failure == .ollamaUnavailable && failed.fetches == 2,
                      "S6-L15 A1: an unavailable loopback after the retry is rcc_host_ollama_unavailable")
        } else { try check(false, "S6-L15 A1: an unavailable loopback must fail") }
    }
    // Any other error propagates at once, as before.
    let badURL = try scripted([.failure(.badURL), .status(200)])
    if case .failure(let error) = badURL.result {
        try check((error as? URLError)?.code == .badURL && badURL.fetches == 1, "S6-L15 A1: any other error is not retried")
    } else { try check(false, "S6-L15 A1: a bad URL must fail") }

    // A2: the step's own closed enum code; anything else keeps the generic code (nil here).
    try check(RCCHostPreflight.failureCode(RCCHostPreflight.Failure.ollamaTimeout) == "rcc_host_ollama_timeout" &&
              RCCHostPreflight.failureCode(RCCHostPreflight.Failure.ollamaUnavailable) == "rcc_host_ollama_unavailable" &&
              RCCHostPreflight.failureCode(URLError(.timedOut)) == "rcc_host_loopback_timeout" &&
              RCCHostPreflight.failureCode(URLError(.cannotConnectToHost)) == "rcc_host_loopback_unavailable" &&
              RCCHostPreflight.failureCode(NSError(domain: "x", code: 1)) == nil,
              "S6-L15 A2: a host step that failed before Core names itself with a closed enum code")
    let codes = [RCCHostPreflight.Failure.ollamaTimeout.rawValue, RCCHostPreflight.Failure.ollamaUnavailable.rawValue,
                 "rcc_host_loopback_timeout", "rcc_host_loopback_unavailable"]
    try check(codes.allSatisfy { $0.range(of: "^[a-z0-9_]+$", options: .regularExpression) != nil && $0 != "rcc_connection_or_policy_unavailable" },
              "S6-L15 A2: only enum strings cross the GUI boundary, never the generic code")
}
