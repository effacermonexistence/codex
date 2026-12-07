import CryptoKit
import CoreFoundation
import Darwin
import Foundation
import OS1Context
import OS1HookSupport

private let fleetProfiles = ["codex", "claude", "os1", "build", "test", "exo"]
let fleetAgentCycleInterval: Duration = .seconds(20)
let fleetJobStatusInterval: Duration = .seconds(5)

/// A job this Mac submits for itself wakes the local agent at once instead of
/// on its next 20 s cycle (submitter and agent are separate processes). The
/// wake is only a hint: the agent still claims through the gateway.
enum FleetLocalWake {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".os1/fleet/wake")
    }

    static func stamp(at url: URL = url) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    static func signal(at url: URL = url) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// Sleeps up to `limit`, returning early once the wake file changes after `seen`.
    static func sleep(upTo limit: Duration, since seen: Date?, at url: URL = url,
                      step: Duration = .milliseconds(250)) async throws {
        let deadline = ContinuousClock.now + limit
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: min(step, deadline - ContinuousClock.now))
            if let now = stamp(at: url), now != seen { return }
        }
    }
}

/// Status polling for a job just submitted: quick at first, then every 5 s.
func fleetStatusInterval(elapsed: Duration) -> Duration {
    elapsed < .seconds(120) ? .seconds(1) : fleetJobStatusInterval
}
let fleetLaunchAgentThrottleIntervalSeconds = 20

private struct FleetNodeHeartbeat: Codable {
    let role: String
    let hostname: String
    let zeroTierIP: String
    let cpuLogicalCount: Int
    let loadAverageMilli: Int
    let memoryTotalMiB: Int
    let memoryAvailableMiB: Int
    let queueDepth: Int
    let hasCodex: Bool
    let hasClaude: Bool
    let exoReady: Bool
    let exoNodes: Int

    enum CodingKeys: String, CodingKey {
        case role, hostname
        case zeroTierIP = "zerotier_ip"
        case cpuLogicalCount = "cpu_logical_count"
        case loadAverageMilli = "load_average_milli"
        case memoryTotalMiB = "memory_total_mib"
        case memoryAvailableMiB = "memory_available_mib"
        case queueDepth = "queue_depth"
        case hasCodex = "has_codex"
        case hasClaude = "has_claude"
        case exoReady = "exo_ready"
        case exoNodes = "exo_nodes"
    }
}

private struct FleetHeartbeatRequest: Codable {
    let sentAtMs: Int64
    let nonce: String
    let node: FleetNodeHeartbeat
    let signature: String

    enum CodingKeys: String, CodingKey {
        case sentAtMs = "sent_at_ms"
        case nonce, node, signature
    }
}

private struct FleetHeartbeatResponse: Decodable {
    let status: String
    let staleAfterMs: Int

    enum CodingKeys: String, CodingKey {
        case status
        case staleAfterMs = "stale_after_ms"
    }
}

private struct FleetRequirements: Codable {
    let minMemoryMiB: Int
    let cpuWeight: Int
    let preferDeviceID: String?

    enum CodingKeys: String, CodingKey {
        case minMemoryMiB = "min_memory_mib"
        case cpuWeight = "cpu_weight"
        case preferDeviceID = "prefer_device_id"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(minMemoryMiB, forKey: .minMemoryMiB)
        try container.encode(cpuWeight, forKey: .cpuWeight)
        if let preferDeviceID {
            try container.encode(preferDeviceID, forKey: .preferDeviceID)
        } else {
            try container.encodeNil(forKey: .preferDeviceID)
        }
    }
}

private struct FleetSubmitRequest: Codable {
    let profile: String
    let task: String
    let workspaceRepository: String
    let workspaceRevision: String
    let workspaceSubpath: String
    let requirements: FleetRequirements
    let submittedAtMs: Int64
    let nonce: String
    let signature: String

    enum CodingKeys: String, CodingKey {
        case profile, task, requirements, nonce, signature
        case workspaceRepository = "workspace_repository"
        case workspaceRevision = "workspace_revision"
        case workspaceSubpath = "workspace_subpath"
        case submittedAtMs = "submitted_at_ms"
    }
}

private struct FleetAssignment: Codable {
    let jobID: String
    let submitterDeviceID: String
    let profile: String
    let task: String
    let workspaceRepository: String
    let workspaceRevision: String
    let workspaceSubpath: String
    let requirements: FleetRequirements
    let createdAtMs: Int64
    let expiresAtMs: Int64
    let objectiveVersion: String
    let executionMode: String
    let executorDeviceID: String
    let score: Double

    enum CodingKeys: String, CodingKey {
        case profile, task, requirements, score
        case jobID = "job_id"
        case submitterDeviceID = "submitter_device_id"
        case workspaceRepository = "workspace_repository"
        case workspaceRevision = "workspace_revision"
        case workspaceSubpath = "workspace_subpath"
        case createdAtMs = "created_at_ms"
        case expiresAtMs = "expires_at_ms"
        case objectiveVersion = "objective_version"
        case executionMode = "execution_mode"
        case executorDeviceID = "executor_device_id"
    }
}

struct FleetEnqueueReceipt: Codable {
    let jobID: String
    let profile: String
    let executionMode: String
    let executorDeviceID: String
    let objectiveVersion: String

    enum CodingKeys: String, CodingKey {
        case profile
        case jobID = "job_id"
        case executionMode = "execution_mode"
        case executorDeviceID = "executor_device_id"
        case objectiveVersion = "objective_version"
    }
}

private struct FleetSubmitResponse: Decodable {
    let status: String
    let assignment: FleetAssignment?
}

private struct FleetClaimRequest: Codable {
    let sentAtMs: Int64
    let nonce: String
    let signature: String

    enum CodingKeys: String, CodingKey {
        case sentAtMs = "sent_at_ms"
        case nonce, signature
    }
}

private struct FleetClaimResponse: Decodable {
    let status: String
    let assignment: FleetAssignment?
}

private struct FleetSnapshotNode: Codable {
    let deviceID: String
    let role: String
    let hostname: String
    let zeroTierIP: String
    let cpuLogicalCount: Int
    let loadAverage1m: Double
    let memoryTotalMiB: Int
    let memoryAvailableMiB: Int
    let queueDepth: Int
    let hasCodex: Bool
    let hasClaude: Bool
    let exoReady: Bool
    let exoNodes: Int
    let lastSeenMs: Int64

    enum CodingKeys: String, CodingKey {
        case role, hostname
        case deviceID = "device_id"
        case zeroTierIP = "zerotier_ip"
        case cpuLogicalCount = "cpu_logical_count"
        case loadAverage1m = "load_average_1m"
        case memoryTotalMiB = "memory_total_mib"
        case memoryAvailableMiB = "memory_available_mib"
        case queueDepth = "queue_depth"
        case hasCodex = "has_codex"
        case hasClaude = "has_claude"
        case exoReady = "exo_ready"
        case exoNodes = "exo_nodes"
        case lastSeenMs = "last_seen_ms"
    }
}

private struct FleetSnapshotResponse: Codable {
    let nodes: [FleetSnapshotNode]
}

private struct FleetCompleteRequest: Codable {
    let jobID: String
    let outcome: String
    let result: String
    let resultHash: String
    let completedAtMs: Int64
    let nonce: String
    let signature: String

    enum CodingKeys: String, CodingKey {
        case outcome, result, nonce, signature
        case jobID = "job_id"
        case resultHash = "result_hash"
        case completedAtMs = "completed_at_ms"
    }
}

private struct FleetStatusRequest: Codable {
    let jobID: String
    let sentAtMs: Int64
    let nonce: String
    let signature: String

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case sentAtMs = "sent_at_ms"
        case nonce, signature
    }
}

private struct FleetJobStatus: Codable {
    let jobID: String
    let state: String
    let profile: String
    let executionMode: String
    let executorDeviceID: String
    let objectiveVersion: String
    let result: String?
    let resultHash: String?

    enum CodingKeys: String, CodingKey {
        case state, profile, result
        case jobID = "job_id"
        case executionMode = "execution_mode"
        case executorDeviceID = "executor_device_id"
        case objectiveVersion = "objective_version"
        case resultHash = "result_hash"
    }
}

private struct FleetExecutionReceipt: Codable {
    let schema = 1
    let jobID: String
    let nodeRole: String
    let deviceID: String
    let profile: String
    let repository: String
    let revision: String
    let resultBranch: String?
    let resultCommit: String?
    let run: RunSummary
    /// "unverified" whenever the run is not a verified completion: the reader
    /// must not take a delivered reference answer for a checked one.
    var verification: String? = nil

    enum CodingKeys: String, CodingKey {
        case schema, profile, repository, revision, run, verification
        case jobID = "job_id"
        case nodeRole = "node_role"
        case deviceID = "device_id"
        case resultBranch = "result_branch"
        case resultCommit = "result_commit"
    }
}

private func fleetNowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1_000)
}

private func requireFleetReceiptProtocol(_ config: RuntimeConfig) async throws {
    guard let base = URL(string: config.apiURL), let url = URL(string: "/v1/capabilities", relativeTo: base) else {
        throw OS1Error.message("Invalid Fleet service URL")
    }
    var request = URLRequest(url: url)
    request.timeoutInterval = 5
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4096,
          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let protocolVersion = object["fleet_receipt_protocol"] as? NSNumber,
          CFGetTypeID(protocolVersion) != CFBooleanGetTypeID(), protocolVersion.doubleValue == 1 else {
        throw OS1Error.message("Fleet service does not support safe submission recovery; no job submitted")
    }
}

private func fleetBytes(_ kind: String, deviceID: String, fields: [CustomStringConvertible?]) -> Data {
    let values = fields.map { item -> String in
        guard let item else { return "" }
        if let boolean = item as? Bool { return boolean ? "true" : "false" }
        return item.description
    }
    return Data(([kind, deviceID] + values).joined(separator: "\n").utf8)
}

private func heartbeatBytes(deviceID: String, sentAtMs: Int64, nonce: String, node: FleetNodeHeartbeat) -> Data {
    fleetBytes("os1-fleet-heartbeat-v1", deviceID: deviceID, fields: [
        sentAtMs, nonce, node.role, node.hostname, node.zeroTierIP, node.cpuLogicalCount,
        node.loadAverageMilli, node.memoryTotalMiB, node.memoryAvailableMiB, node.queueDepth,
        node.hasCodex, node.hasClaude, node.exoReady, node.exoNodes,
    ])
}

private func submitBytes(deviceID: String, request: FleetSubmitRequest) -> Data {
    fleetBytes("os1-fleet-submit-v1", deviceID: deviceID, fields: [
        request.profile, request.task, request.workspaceRepository, request.workspaceRevision,
        request.workspaceSubpath, request.requirements.minMemoryMiB, request.requirements.cpuWeight,
        request.requirements.preferDeviceID, request.submittedAtMs, request.nonce,
    ])
}

private func claimBytes(deviceID: String, sentAtMs: Int64, nonce: String) -> Data {
    fleetBytes("os1-fleet-claim-v1", deviceID: deviceID, fields: [sentAtMs, nonce])
}

private func completeBytes(deviceID: String, request: FleetCompleteRequest) -> Data {
    fleetBytes("os1-fleet-complete-v1", deviceID: deviceID, fields: [
        request.jobID, request.outcome, request.result, request.resultHash,
        request.completedAtMs, request.nonce,
    ])
}

private func statusBytes(deviceID: String, jobID: String, sentAtMs: Int64, nonce: String) -> Data {
    fleetBytes("os1-fleet-status-v1", deviceID: deviceID, fields: [jobID, sentAtMs, nonce])
}

private func fleetZeroTierIP() throws -> String {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else {
        throw OS1Error.message("ZeroTier interface inspection failed")
    }
    defer { freeifaddrs(first) }

    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let interface = cursor?.pointee {
        defer { cursor = interface.ifa_next }
        guard let socketAddress = interface.ifa_addr,
              socketAddress.pointee.sa_family == UInt8(AF_INET) else { continue }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(
            socketAddress,
            socklen_t(socketAddress.pointee.sa_len),
            &buffer,
            socklen_t(buffer.count),
            nil,
            0,
            NI_NUMERICHOST
        ) == 0 else { continue }
        let value = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        if value.hasPrefix("10.215.90."), value.split(separator: ".").count == 4 {
            return value
        }
    }
    throw OS1Error.message("OS-1 ZeroTier address is unavailable")
}

private func fleetAvailableMemoryMiB() -> Int {
    var statistics = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &statistics) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard status == KERN_SUCCESS else { return Int(ProcessInfo.processInfo.physicalMemory / 4 / 1_048_576) }
    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    let pages = UInt64(statistics.free_count + statistics.inactive_count + statistics.speculative_count)
    return Int(pages * UInt64(pageSize) / 1_048_576)
}

private func fleetLoadAverageMilli() -> Int {
    var loads = [Double](repeating: 0, count: 3)
    guard getloadavg(&loads, 3) == 3 else { return 0 }
    return max(0, Int((loads[0] * 1_000).rounded()))
}

private func fleetEXONodes(config: RuntimeConfig) async -> Int {
    guard let base = try? EXOConfiguration(runtimeConfig: config).apiURL else { return 0 }
    var request = URLRequest(url: base.appendingPathComponent("state/topology"))
    request.timeoutInterval = 3
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nodes = body["nodes"] as? [String] else { return 0 }
        return Set(nodes).count
    } catch { return 0 }
}

/// Advertised capacity means "can run a job now", never "binary installed".
/// A logged-out Claude or an exhausted Codex quota is not capacity, and an
/// unknown state (no probe yet) is not capacity either — the gateway must not
/// place work on a node that will fail it at preflight.
func fleetAdvertisedCapabilities(health: BackendHealth?, codexExecutable: Bool, claudeExecutable: Bool) -> (codex: Bool, claude: Bool) {
    guard let health else { return (false, false) }
    return (codexExecutable && health.codex.usable, claudeExecutable && health.claude.usable)
}

/// Single in-process health refresh; the heartbeat never blocks on the probe.
private actor FleetHealthRefresh {
    private var running = false
    func begin() -> Bool { if running { return false }; running = true; return true }
    func end() { running = false }
}
private let fleetHealthRefresh = FleetHealthRefresh()

/// Lead decision S6-L29: the heartbeat never waits in the Claude pin gate.
/// It reads the resolution this process published; while there is none to
/// read (nothing published yet, or a measurement in progress) it skips that
/// round's check and keeps the previous round's answer (none yet: no Claude
/// capacity), and never uses the base lookup.
private final class FleetClaudeExecutableMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Bool? // guarded by lock
    func answer(_ published: ClaudeCLIHost.PublishedExecutable) -> Bool {
        lock.lock(); defer { lock.unlock() }
        switch published {
        case .executable: last = true
        case .none: last = false
        case .skip: break
        }
        return last ?? false
    }
}
private let fleetClaudeExecutableMemory = FleetClaudeExecutableMemory()
/// Lead decisions S6-L29 and S6-L50 (release 6b fix rounds 2 and 3; PV-F1):
/// the Claude executable one heartbeat advertises. The long-lived agent
/// (`once` false) never waits in the pin gate: it reads the published
/// resolution (`published`, which starts one detached resolution when there
/// is none to read and none running) and keeps the previous round's answer
/// while there is none, so a fresh agent advertises Claude within two
/// rounds also while another process keeps the health record fresh. A
/// one-shot run (`fleet-agent --once`: always a fresh process, which has
/// published nothing) resolves the pins first (`resolve`, awaited), so it
/// reports Claude at once. Never the base lookup.
/// Lead decision S6-L57 (fix round 3b; V3-1): the one-shot run answers from
/// the resolution it awaited, not from a second read of the published slot:
/// a measurement in which only a secondary pin was aborted still has its
/// verified primary. (The long-lived agent reads that partial measurement
/// through `published`, `ClaudePinVerifier.Gate`.)
private func fleetHeartbeatClaudeExecutable(once: Bool, memory: FleetClaudeExecutableMemory,
                                            resolve: () -> ClaudeCLI.Resolution = { ClaudeCLIHost.resolution() },
                                            published: () -> ClaudeCLIHost.PublishedExecutable = { ClaudeCLIHost.publishedExecutable() }) -> Bool {
    if once { return memory.answer(ClaudeCLIHost.publishedExecutable(resolve())) }
    return memory.answer(published())
}

private func fleetHeartbeatNode(role: String, config: RuntimeConfig, once: Bool = false) async throws -> FleetNodeHeartbeat {
    guard role == "pro" || role == "air" else { throw OS1Error.message("Fleet role must be pro or air") }
    let exoNodes = await fleetEXONodes(config: config)
    let health = BackendHealth.load(maxAge: 120)
    if health == nil, await fleetHealthRefresh.begin() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        Task.detached(priority: .utility) {
            probeBackendHealth(workspace: home, config: config)
            await fleetHealthRefresh.end()
        }
    }
    // While a refresh runs, a record up to 15 minutes old is still the best
    // evidence; a node with no record at all advertises no backend capacity.
    let capabilities = fleetAdvertisedCapabilities(health: health ?? BackendHealth.load(maxAge: 900),
        // Fix F5: Claude exists when OS-1 can run it (pinned primary, or the base
        // lookup without a pins file: lead decision S6-L14).
        codexExecutable: (try? findExecutable("codex")) != nil,
        claudeExecutable: fleetHeartbeatClaudeExecutable(once: once, memory: fleetClaudeExecutableMemory))
    return FleetNodeHeartbeat(
        role: role,
        hostname: ProcessInfo.processInfo.hostName,
        zeroTierIP: try fleetZeroTierIP(),
        cpuLogicalCount: max(1, ProcessInfo.processInfo.activeProcessorCount),
        loadAverageMilli: fleetLoadAverageMilli(),
        memoryTotalMiB: Int(ProcessInfo.processInfo.physicalMemory / 1_048_576),
        memoryAvailableMiB: fleetAvailableMemoryMiB(),
        queueDepth: 0,
        hasCodex: capabilities.codex,
        hasClaude: capabilities.claude,
        exoReady: exoNodes >= 2,
        exoNodes: exoNodes
    )
}

private func sendFleetHeartbeat(client: APIClient, key: SigningKey, role: String, once: Bool = false) async throws -> FleetNodeHeartbeat {
    let node = try await fleetHeartbeatNode(role: role, config: client.config, once: once)
    let now = fleetNowMs()
    let nonce = try randomNonce()
    let signature = Base64URL.encode(try key.sign(heartbeatBytes(deviceID: client.deviceID, sentAtMs: now, nonce: nonce, node: node)))
    let request = FleetHeartbeatRequest(sentAtMs: now, nonce: nonce, node: node, signature: signature)
    let response: FleetHeartbeatResponse = try await client.post("/v1/fleet/heartbeat", body: request, as: FleetHeartbeatResponse.self)
    guard response.status == "online", response.staleAfterMs == 30_000 else {
        throw OS1Error.message("Fleet heartbeat was not adopted")
    }
    return node
}

private func fleetClaim(client: APIClient, key: SigningKey, nonce: String) async throws -> FleetAssignment? {
    let now = fleetNowMs()
    let signature = Base64URL.encode(try key.sign(claimBytes(deviceID: client.deviceID, sentAtMs: now, nonce: nonce)))
    let response: FleetClaimResponse = try await client.deliver(
        "/v1/fleet/claim",
        body: FleetClaimRequest(sentAtMs: now, nonce: nonce, signature: signature),
        as: FleetClaimResponse.self
    )
    guard (response.status == "idle" && response.assignment == nil) ||
          (response.status == "claimed" && response.assignment?.executorDeviceID == client.deviceID) else {
        throw OS1Error.message("Fleet claim response rejected")
    }
    return response.assignment
}

private func fleetJobDirectory(_ jobID: String) throws -> URL {
    guard UUID(uuidString: jobID) != nil else { throw OS1Error.message("Fleet job identity rejected") }
    let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".os1/fleet/jobs", isDirectory: true)
        .appendingPathComponent(jobID, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return directory
}

/// The repository's bare mirror holding `revision` (created or fetched as
/// needed), or nil. Shared by the mirror clone and the template clone.
func fleetMirror(repository: String, revision: String, mirrors: URL, remote: String?) -> URL? {
    let parts = repository.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, parts.allSatisfy({ $0.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil }),
          revision.wholeMatch(of: /[0-9a-f]{40}/) != nil, let git = try? findExecutable("git") else { return nil }
    let origin = remote ?? "https://github.com/\(repository).git"
    let mirror = mirrors.appendingPathComponent(parts[0], isDirectory: true)
        .appendingPathComponent(parts[1] + ".git", isDirectory: true)
    func run(_ arguments: [String], timeout: Int) -> Bool {
        (try? commandOutput(git, arguments, timeout: timeout))?.0 == 0
    }
    do {
        try FileManager.default.createDirectory(at: mirror.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    } catch { return nil }
    if !FileManager.default.fileExists(atPath: mirror.appendingPathComponent("HEAD").path) {
        try? FileManager.default.removeItem(at: mirror)
        guard run(["clone", "--bare", "--no-tags", "--quiet", origin, mirror.path], timeout: 900) else {
            try? FileManager.default.removeItem(at: mirror)
            return nil
        }
    }
    guard run(["-C", mirror.path, "fetch", "--no-tags", "--quiet", origin, revision], timeout: 600),
          run(["-C", mirror.path, "cat-file", "-e", revision + "^{commit}"], timeout: 20) else { return nil }
    return mirror
}

/// A per-repository bare mirror makes each job's checkout a local, hard-linked
/// clone (≈1 s) instead of a fresh network clone (≈8 s for this repository,
/// 2026-09-24). Any mirror failure falls back to the network clone.
func fleetMirrorClone(repository: String, revision: String, into destination: URL,
                      mirrors: URL = FileManager.default.homeDirectoryForCurrentUser
                          .appendingPathComponent(".os1/fleet/mirrors", isDirectory: true),
                      remote: String? = nil) -> Bool {
    guard let mirror = fleetMirror(repository: repository, revision: revision, mirrors: mirrors, remote: remote),
          let git = try? findExecutable("git") else { return false }
    let origin = remote ?? "https://github.com/\(repository).git"
    func run(_ arguments: [String], timeout: Int) -> Bool {
        (try? commandOutput(git, arguments, timeout: timeout))?.0 == 0
    }
    guard run(["clone", "--local", "--no-checkout", "--quiet", mirror.path, destination.path], timeout: 300),
          run(["-C", destination.path, "remote", "set-url", "origin", origin], timeout: 20),
          run(["-C", destination.path, "cat-file", "-e", revision + "^{commit}"], timeout: 20) else {
        try? FileManager.default.removeItem(at: destination)
        return false
    }
    return true
}

/// Build 446 (DESIGN-5 §C, owner order 2026-10-29: "storage must stop piling
/// up", never by deleting): a job's checkout as an APFS CLONE of a clean
/// per-repository template checkout, so the 400+ job checkouts share their
/// unchanged blocks instead of each writing a full working tree (28 GB on
/// this Air). `cp -c` clones with clonefile(2); where the template and the
/// job do not share one cloning volume (`fleetVolumeClones`) no template is
/// used and the job keeps the mirror clone. The template is OS-1's own clean checkout
/// (~/.os1/fleet/checkout-templates/<owner>/<name>), moved to the revision
/// under an exclusive lock and used only when git reports it clean at
/// exactly that revision; the clone must then hold the same revision, clean,
/// pushing to the real origin. Any miss returns false before or after the
/// copy (only this call's own partial destination is removed, as the mirror
/// clone does) and the job takes the existing mirror-clone path. No
/// existing checkout is touched, converted or deleted.
func fleetTemplateClone(repository: String, revision: String, into destination: URL,
                        templates: URL = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent(".os1/fleet/checkout-templates", isDirectory: true),
                        mirrors: URL = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent(".os1/fleet/mirrors", isDirectory: true),
                        remote: String? = nil, copier: String = "/bin/cp",
                        canClone: (URL, URL) -> Bool = fleetVolumeClones) -> Bool {
    let parts = repository.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, parts.allSatisfy({ $0.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil }),
          revision.wholeMatch(of: /[0-9a-f]{40}/) != nil, !FileManager.default.fileExists(atPath: destination.path),
          let git = try? findExecutable("git") else { return false }
    // Review of 446: `cp -c` byte-copies where it cannot clone (cp(1)), and a
    // byte copy of the template duplicates its whole object store, where the
    // mirror clone hard-links it. Off one cloning volume, no template is made
    // or copied: the job keeps the mirror clone.
    guard canClone(templates, destination.deletingLastPathComponent()) else { return false }
    let origin = remote ?? "https://github.com/\(repository).git"
    let owner = templates.appendingPathComponent(parts[0], isDirectory: true)
    let template = owner.appendingPathComponent(parts[1], isDirectory: true)
    func output(_ arguments: [String], timeout: Int = 60) -> String? {
        guard let result = try? commandOutput(git, arguments, timeout: timeout), result.0 == 0 else { return nil }
        return String(decoding: result.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func cleanAt(_ root: URL) -> Bool {
        output(["-C", root.path, "rev-parse", "HEAD"]) == revision &&
            output(["-C", root.path, "status", "--porcelain", "--ignored", "--untracked-files=all"]) == ""
    }
    guard (try? FileManager.default.createDirectory(at: owner, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])) != nil else { return false }
    // One job at a time moves a template and copies it.
    let lockPath = owner.appendingPathComponent(parts[1] + ".lock").path
    let lock = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { return false }
    defer { close(lock) }
    guard flock(lock, LOCK_EX) == 0 else { return false }
    defer { flock(lock, LOCK_UN) }
    if !FileManager.default.fileExists(atPath: template.appendingPathComponent(".git").path) {
        // A missing template is created by the mirror clone; a partial one
        // (no .git) is never reused.
        guard !FileManager.default.fileExists(atPath: template.path),
              fleetMirrorClone(repository: repository, revision: revision, into: template, mirrors: mirrors, remote: remote)
        else { return false }
    } else if output(["-C", template.path, "cat-file", "-e", revision + "^{commit}"], timeout: 20) == nil {
        // The template fetches the revision from the mirror (which fetches
        // it from the origin once), never the network directly.
        guard let mirror = fleetMirror(repository: repository, revision: revision, mirrors: mirrors, remote: remote),
              output(["-C", template.path, "fetch", "--no-tags", "--quiet", mirror.path, revision], timeout: 600) != nil
        else { return false }
    }
    guard output(["-C", template.path, "checkout", "--quiet", "--detach", revision]) != nil, cleanAt(template) else { return false }
    guard let copied = try? commandOutput(copier, ["-c", "-R", template.path, destination.path], timeout: 600), copied.0 == 0,
          output(["-C", destination.path, "remote", "set-url", "origin", origin], timeout: 20) != nil,
          cleanAt(destination) else {
        try? FileManager.default.removeItem(at: destination)
        return false
    }
    return true
}

/// Whether `a` and `b` (each read at its nearest existing ancestor) lie on ONE
/// volume that supports clonefile(2), so `cp -c` really clones between them.
func fleetVolumeClones(_ a: URL, _ b: URL) -> Bool {
    func volume(_ url: URL) -> (id: NSObject, clones: Bool)? {
        var current = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else { return nil }
            current = parent
        }
        guard let values = try? current.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsFileCloningKey]),
              let id = values.volumeIdentifier as? NSObject else { return nil }
        return (id, values.volumeSupportsFileCloning == true)
    }
    guard let first = volume(a), let second = volume(b) else { return false }
    return first.clones && second.clones && first.id.isEqual(second.id)
}

/// The self-test's existing first mirror-cloned job (a destination that exists).
private func job0Existing(_ directory: URL) -> URL { directory.appendingPathComponent("job0", isDirectory: true) }

private func fleetCheckout(_ assignment: FleetAssignment) throws -> String {
    let directory = try fleetJobDirectory(assignment.jobID)
    let repository = directory.appendingPathComponent("repository", isDirectory: true)
    let git = try findExecutable("git")
    if !FileManager.default.fileExists(atPath: repository.appendingPathComponent(".git").path),
       !FileManager.default.fileExists(atPath: repository.path),
       fleetTemplateClone(repository: assignment.workspaceRepository, revision: assignment.workspaceRevision, into: repository) {
        // Build 446: the clone already holds the revision, clean.
    } else if !FileManager.default.fileExists(atPath: repository.appendingPathComponent(".git").path),
       !fleetMirrorClone(repository: assignment.workspaceRepository, revision: assignment.workspaceRevision, into: repository) {
        let gh = try findExecutable("gh")
        let cloned = try commandOutput(gh, ["repo", "clone", assignment.workspaceRepository, repository.path, "--", "--filter=blob:none"], timeout: 600)
        guard cloned.0 == 0 else { throw OS1Error.message("Fleet repository clone failed") }
    }
    // A mirror-cloned (or resumed) checkout that already holds the revision
    // skips the network fetch.
    let present = try commandOutput(git, ["-C", repository.path, "cat-file", "-e", assignment.workspaceRevision + "^{commit}"], timeout: 20)
    if present.0 != 0 {
        let fetched = try commandOutput(git, ["-C", repository.path, "fetch", "--no-tags", "origin", assignment.workspaceRevision], timeout: 600)
        guard fetched.0 == 0 else { throw OS1Error.message("Fleet revision fetch failed") }
    }
    let checked = try commandOutput(git, ["-C", repository.path, "checkout", "--detach", assignment.workspaceRevision], timeout: 60)
    guard checked.0 == 0 else { throw OS1Error.message("Fleet revision checkout failed") }
    let workspace = assignment.workspaceSubpath.isEmpty
        ? repository
        : repository.appendingPathComponent(assignment.workspaceSubpath, isDirectory: true)
    let root = repository.resolvingSymlinksInPath().path + "/"
    let path = workspace.resolvingSymlinksInPath().path
    guard (path + "/").hasPrefix(root), FileManager.default.fileExists(atPath: path) else {
        throw OS1Error.message("Fleet workspace path rejected")
    }
    return path
}

private func fleetCommitResult(_ assignment: FleetAssignment, workspace: String) throws -> (String?, String?) {
    try fleetPublishResult(jobID: assignment.jobID, workspace: workspace)
}

/// Build products a backend leaves in the checkout are never part of a fleet
/// result. Job ff3819eb (2026-10-01) fixed a Swift package correctly, but
/// `git add -A` also committed its SwiftPM `.build` (2,016 files, 100 MB; the
/// repository ignores only OS-1's own `.build`), the push failed, and the
/// owner was told the job failed.
let fleetResultExcludedPathspecs = [
    ":(exclude,glob)**/.build/**", ":(exclude,glob)**/.swiftpm/**", ":(exclude,glob)**/DerivedData/**",
    ":(exclude,glob)**/__pycache__/**", ":(exclude,glob)**/.pytest_cache/**", ":(exclude,glob)**/node_modules/**",
    ":(exclude,glob)**/*.pyc",
]

/// Git's own reason for a failed publication step, bounded and with any
/// credential in a URL or token form removed, so a failure names its cause.
func fleetPublicationFailure(_ step: String, _ stderr: Data) -> OS1Error {
    var reason = String(decoding: stderr.suffix(600), as: UTF8.self)
        .replacingOccurrences(of: #"(https?://)[^/@\s]+@"#, with: "$1***@", options: .regularExpression)
        .replacingOccurrences(of: #"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"#, with: "***", options: .regularExpression)
        .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        .suffix(4).joined(separator: " | ")
    if reason.count > 400 { reason = String(reason.suffix(400)) }
    return OS1Error.message("Fleet result publication failed (\(step)\(reason.isEmpty ? "" : ": " + reason))")
}

func fleetPublishResult(jobID: String, workspace: String, remote: String = "origin") throws -> (String?, String?) {
    let git = try findExecutable("git")
    let repository = URL(fileURLWithPath: workspace).standardizedFileURL
    let rootResult = try commandOutput(git, ["-C", repository.path, "rev-parse", "--show-toplevel"], timeout: 20)
    guard rootResult.0 == 0 else { throw OS1Error.message("Fleet repository root unavailable") }
    let root = String(decoding: rootResult.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let changed = try commandOutput(git, ["-C", root, "status", "--porcelain=v1"], timeout: 30)
    guard changed.0 == 0 else { throw OS1Error.message("Fleet result inspection failed") }
    guard !changed.1.isEmpty else { return (nil, nil) }
    let staged = try commandOutput(git, ["-C", root, "add", "-A", "--", "."] + fleetResultExcludedPathspecs, timeout: 120)
    guard staged.0 == 0 else { throw fleetPublicationFailure("stage", staged.2) }
    // Only build products changed: nothing to publish.
    let pending = try commandOutput(git, ["-C", root, "diff", "--cached", "--quiet"], timeout: 30)
    if pending.0 == 0 { return (nil, nil) }
    guard pending.0 == 1 else { throw fleetPublicationFailure("inspect", pending.2) }
    let branch = "os1-fleet/\(jobID.lowercased())"
    let switched = try commandOutput(git, ["-C", root, "switch", "-c", branch], timeout: 30)
    guard switched.0 == 0 else { throw fleetPublicationFailure("branch", switched.2) }
    let committed = try commandOutput(git, ["-C", root, "commit", "-m", "OS-1 fleet result \(jobID)"], timeout: 120)
    guard committed.0 == 0 else { throw fleetPublicationFailure("commit", committed.2) }
    let pushed = try commandOutput(git, ["-C", root, "push", remote, "HEAD:refs/heads/\(branch)"], timeout: 600)
    guard pushed.0 == 0 else { throw fleetPublicationFailure("push", pushed.2) }
    let revision = try commandOutput(git, ["-C", root, "rev-parse", "HEAD"], timeout: 20)
    guard revision.0 == 0 else { throw OS1Error.message("Fleet result revision unavailable") }
    return (branch, String(decoding: revision.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}


private func executeFleetAssignment(_ assignment: FleetAssignment, role: String, config: RuntimeConfig) async throws -> String {
    guard fleetProfiles.contains(assignment.profile), assignment.objectiveVersion == "os1-fleet-objective-v1" else {
        throw OS1Error.message("Fleet assignment contract rejected")
    }
    let run: RunSummary
    let published: (String?, String?)
    if assignment.profile == "exo" {
        guard assignment.executionMode == "distributed_exo" else {
            throw OS1Error.message("EXO fleet work was not assigned as distributed inference")
        }
        let inference = try await executeEXO(prompt: assignment.task, config: config)
        run = RunSummary(status: "candidate", steps: [RunStepSummary(
            sequence: 1,
            provider: "local",
            action: "exo_distributed_inference",
            model: config.exoModelID ?? "mlx-community/Qwen3-0.6B-4bit",
            effort: "none",
            revasDisposition: "unverified_candidate",
            sessionID: assignment.jobID,
            permissionProfile: "read_only",
            exitCode: 0,
            output: inference.output,
            stderr: "",
            durationMS: inference.durationMS,
            nativeRecord: nil
        )])
        published = (nil, nil)
    } else {
        let workspace = try fleetCheckout(assignment)
        let prompt: String
        switch assignment.profile {
        case "build": prompt = "Build the repository as requested and verify the build.\n\n\(assignment.task)"
        case "test": prompt = "Run and verify the requested repository tests.\n\n\(assignment.task)"
        default: prompt = assignment.task
        }
        let preference = ["codex", "claude"].contains(assignment.profile) ? assignment.profile : "auto"
        let surface = ProviderSurface(rawValue: preference) ?? .auto
        // Fleet remains delivery/check-out custody, not another task router.
        // Release 6b (lead decision S6-L19 b): an assignment is a new task (its
        // id is the job's), so it reads the owner's words as a new App task
        // does (`versionForNewSubmission` and its exclusions: an explicit
        // codex or claude profile stays unmarked).
        run = try await runOpenClawRCCTask(prompt: prompt, workspace: workspace, context: nil,
            surface: surface, codexSessionID: nil,
            claudeSessionID: nil, requireReadOnly: false, taskID: assignment.jobID,
            routingIntentPolicyVersion: RCCRoutingIntentIngress.versionForNewSubmission(provider: surface.rawValue, request: prompt))
        guard fleetNativeRunIsDeliverable(run) else {
            // Lead decision S6-L35: a refused task carries its refusal into the failure result.
            throw FleetGovernedRunError(refusal: run.rccRuntime?.refusal)
        }
        published = try fleetCommitResult(assignment, workspace: workspace)
    }
    var receipt = FleetExecutionReceipt(
        jobID: assignment.jobID,
        nodeRole: role,
        deviceID: try deviceID(),
        profile: assignment.profile,
        repository: assignment.workspaceRepository,
        revision: assignment.workspaceRevision,
        resultBranch: published.0,
        resultCommit: published.1,
        run: fleetReceiptRun(run)
    )
    receipt.verification = run.status == "complete" ? "verified" : "unverified"
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(receipt)
    guard data.count <= 65_536 else { throw OS1Error.message("Fleet result exceeds the signed result limit") }
    return String(decoding: data, as: UTF8.self)
}

/// Since build 436 (K1/K2) Core settles every reference answer that no
/// registered verifier checked as returned_unverified: a delivered answer,
/// labelled unverified, not a failed job. Until build 438 the fleet accepted
/// only "complete", so all 17 fleet jobs from 2026-10-11 to 10-26 were reported
/// failed, 8 of them after Core had answered (7.93M paid tokens discarded).
func fleetNativeRunIsDeliverable(_ run: RunSummary) -> Bool {
    ["complete", "returned_unverified"].contains(run.status) && !run.steps.isEmpty && run.steps.allSatisfy { $0.exitCode == 0 }
}

/// The fleet hands back the answer, not Core's task record. A Core snapshot is
/// 84-168 KB (median 94 KB for returned_unverified on 2026-10-26), over the
/// 64 KB signed result limit; the record stays on this Mac under monitorTaskID.
func fleetReceiptRun(_ run: RunSummary) -> RunSummary {
    var bounded = RunSummary(status: run.status, steps: run.steps)
    bounded.monitorTaskID = run.monitorTaskID
    bounded.workflowBlocker = run.workflowBlocker
    bounded.routingNotices = run.routingNotices
    return bounded
}

/// An automatic fleet job routes with the same capacity mix as a new app
/// conversation (Codex 30 %, Claude 100 %), so a task handed over from a Claude
/// Code session is routed the way the same task typed into OS-1 would be. A
/// job that names a backend keeps both at 100 %: its backend is already fixed.
func fleetCapacityMix(preference: String) -> (codex: Int, claude: Int) {
    preference == "auto" ? (CapacityMix.defaultCodex, CapacityMix.defaultClaude) : (100, 100)
}

/// A fleet job splits exactly when `os1 run` would: the owner asked for
/// separate stages ("쪼개서", "각각 라우팅", "독립 검증") on a change request.
/// Until build 257 a fleet job always ran one turn, so the same request split
/// in the app and not when a Claude Code session handed it to OS-1.
func fleetRunsStaged(_ prompt: String) -> Bool {
    TaskWorkflow.shouldDecompose(prompt, scope: ScopeResolution.resolve(prompt).scope) &&
        PreparationIntent.detect(prompt)?.preparationOnly != true
}

/// A failed job still returns what its backend produced when only adoption
/// failed (the answer the app shows): the caller must not lose a correct
/// answer to a verifier disagreement. Bounded; never a success claim.
/// A job whose agent process ended while it ran. Never re-executed.
func fleetInterruptedResult(jobID: String) -> [String: String] {
    [
        "error": "Fleet job interrupted: the OS-1 fleet agent ended while it ran (crash, restart or update). It was not re-executed.",
        "job_id": jobID,
        "partial_work": "Inspect this job's native records and checkout (~/.os1/fleet/jobs/\(jobID)/repository) before resuming remaining work.",
    ]
}

/// Lead decision S6-L35 (release 6b fix round 2): a governed run that did not
/// complete; a refused task (the catalog's explained refusal, such as
/// claude_pins_unverified or intent_unresolved) carries the refusal, which the
/// failure result records in fields of its own (`refusal_kind`, `refusal`).
struct FleetGovernedRunError: Error, CustomStringConvertible {
    let refusal: RCCRuntimeContract.Refusal?
    var description: String { "Fleet governed execution has not completed" }
}

func fleetFailureResult(error: Error, jobID: String, notice: BackendFailureNotice?) -> [String: String] {
    var result = [
        "error": String(String(describing: error).prefix(8_000)),
        "job_id": jobID,
        "partial_work": "Inspect this job's native records and checkout before resuming remaining work.",
    ]
    if let refusal = (error as? FleetGovernedRunError)?.refusal {
        result["refusal_kind"] = refusal.kind
        result["refusal"] = String(refusal.message.prefix(2_048))
    }
    if let notice, let answer = notice.publicProgress?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
        result["blocker"] = notice.blocker.rawValue
        result["unadopted_answer"] = String(answer.suffix(8_000))
        result["unadopted_answer_note"] = "Backend answer saved but not adopted (\(notice.blocker.rawValue)); treat as unverified."
    }
    return result
}

/// Release 8f D3: the server's `/v1/fleet/complete` parser (`os1-route-core/src/fleet-contracts.ts`
/// `parseFleetComplete`) refuses a result longer than 65,536 UTF-16 code units (JavaScript `length`). Until 8f an
/// oversized result was re-sent on every agent pass until the job expired (1 h). A result over the limit is delivered as
/// `failed` with a small JSON stating its size and where the full result is kept (`fleet-result.json`, written after
/// delivery exactly as before); every result within the limit is delivered byte for byte as before.
/// Release 8f (S8F-L21, review B S-4): the server also refuses a request BODY over `MAX_REQUEST_BYTES` (65,536 bytes,
/// `fleet-gateway.ts` `readBoundedJson`), so the result's JSON-encoded size is capped too, with 1,024 bytes left for the
/// job id, hash, nonce, signature and keys (a 22,000-character Korean answer is 66,000 bytes: refused before 8f's fix).
let fleetResultLimitUTF16 = 65_536
let fleetBodyLimitBytes = 65_536 - 1_024
func fleetDeliverable(jobID: String, outcome: String, result: String) -> (outcome: String, result: String) {
    let units = result.utf16.count
    let bytes = (try? JSONEncoder().encode(result).count) ?? Int.max
    guard units > fleetResultLimitUTF16 || bytes > fleetBodyLimitBytes else { return (outcome, result) }
    let note: [String: Any] = ["error": "fleet_result_too_large", "original_outcome": outcome, "result_utf16_units": units,
                               "result_json_bytes": bytes, "limit_json_bytes": fleetBodyLimitBytes,
                               "limit_utf16_units": fleetResultLimitUTF16,
                               "result_path": "~/.os1/fleet/jobs/\(jobID)/fleet-result.json"]
    let data = (try? JSONSerialization.data(withJSONObject: note, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return ("failed", String(decoding: data, as: UTF8.self))
}

private func completeFleetJob(
    client: APIClient,
    key: SigningKey,
    assignment: FleetAssignment,
    outcome: String,
    result: String
) async throws {
    let now = fleetNowMs()
    let nonce = try randomNonce()
    let hash = sha256Hex(Data(result.utf8))
    var request = FleetCompleteRequest(
        jobID: assignment.jobID, outcome: outcome, result: result, resultHash: hash,
        completedAtMs: now, nonce: nonce, signature: ""
    )
    request = FleetCompleteRequest(
        jobID: request.jobID, outcome: request.outcome, result: request.result,
        resultHash: request.resultHash, completedAtMs: request.completedAtMs, nonce: request.nonce,
        signature: Base64URL.encode(try key.sign(completeBytes(deviceID: client.deviceID, request: request)))
    )
    let response: [String: String] = try await client.deliver("/v1/fleet/complete", body: request, as: [String: String].self)
    guard response["status"] == "stored" else { throw OS1Error.message("Fleet result was not stored") }
}

func runFleetAgent(role: String, once: Bool) async throws {
    let config = try RuntimeConfig.load()
    try await requireFleetReceiptProtocol(config)
    let key = try SigningKey.loadOrCreate()
    let client = APIClient(config: config, token: try githubToken(), deviceID: try deviceID(), requestTimeoutSeconds: 10)
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".os1/fleet", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard let lease = try ExclusiveHookLease.tryAcquire(at: root.appendingPathComponent("main-agent.lock")) else {
        throw OS1Error.message("Another OS1 Fleet agent already owns execution")
    }
    defer { withExtendedLifetime(lease) {} }
    let activeFile = root.appendingPathComponent("main-agent-active.json")
    let claimFile = root.appendingPathComponent("main-agent-claim.json")
    var registered = false
    var maintenance: Task<Void, Never>?
    defer { maintenance?.cancel() }
    repeat {
        let wakeSeen = FleetLocalWake.stamp()
        do {
            if !registered {
                try await register(client: client, key: key)
                registered = true
            }
            // Lead decision S6-L50 (fix round 3; PV-F1): a one-shot run's heartbeat
            // awaits the Claude pin resolution (`fleetHeartbeatClaudeExecutable`).
            let node = try await sendFleetHeartbeat(client: client, key: key, role: role, once: once)
            if once {
                try? await refreshFleetResultCache(client: client, key: key)
            } else if maintenance == nil {
                // Own maintenance across idle, running and delivery phases.
                // Result latency must never consume the heartbeat's freshness budget.
                maintenance = Task.detached { await runFleetMaintenance(role: role) }
            }
            var active: FleetAgentWork?
            if FileManager.default.fileExists(atPath: activeFile.path) {
                active = try JSONDecoder().decode(FleetAgentWork.self, from: Data(contentsOf: activeFile))
            } else if SelfUpdate.activeHold() == nil {
                // A staged OS-1 build waits only for running work: claim nothing
                // new until it installs (`SelfUpdate.holdsNewWork`). A queued job
                // keeps its start window and runs in the new build.
                let nonce: String
                if FileManager.default.fileExists(atPath: claimFile.path) {
                    nonce = try JSONDecoder().decode(String.self, from: Data(contentsOf: claimFile))
                } else {
                    nonce = try randomNonce()
                    try fleetPersist(nonce, at: claimFile)
                }
                if let assignment = try await fleetClaim(client: client, key: key, nonce: nonce) {
                    active = FleetAgentWork(assignment: assignment)
                    try fleetPersist(active!, at: activeFile)
                }
                try FileManager.default.removeItem(at: claimFile)
            }
            if var work = active {
                guard work.assignment.executorDeviceID == client.deviceID else {
                    throw OS1Error.message("Fleet active job belongs to another device")
                }
                if work.phase == "running" {
                    // This loop runs each job inline, so a "running" record here
                    // was left by an agent process that ended mid-job (crash,
                    // restart, update). A crash is not permission to repeat
                    // external writes: report the job interrupted with its
                    // preserved checkout and free the agent. Until 2026-10-02
                    // this threw on every pass, and job bf14bb2a kept the fleet
                    // from claiming anything — and every staged OS-1 build from
                    // installing, since the fleet stayed busy — for 3.5 hours.
                    work.result = String(decoding: try JSONEncoder().encode(
                        fleetInterruptedResult(jobID: work.assignment.jobID)), as: UTF8.self)
                    work.outcome = "failed"
                    work.phase = "delivery_pending"
                    try fleetPersist(work, at: activeFile)
                    fputs("OS-1 fleet: job \(work.assignment.jobID) was interrupted by an agent restart; reported as failed without re-execution\n", stderr)
                }
                if work.phase == "claimed" {
                    guard work.assignment.expiresAtMs > fleetNowMs() else {
                        throw OS1Error.message("Fleet assignment expired before execution; preserved for reconciliation")
                    }
                    work.phase = "running"
                    try fleetPersist(work, at: activeFile)
                    _ = BackendFailureNotice.takeLastEmitted()
                    do {
                        work.result = try await executeFleetAssignment(work.assignment, role: role, config: config)
                        work.outcome = "complete"
                    } catch {
                        work.result = String(decoding: try JSONEncoder().encode(
                            fleetFailureResult(error: error, jobID: work.assignment.jobID,
                                               notice: BackendFailureNotice.takeLastEmitted())), as: UTF8.self)
                        work.outcome = "failed"
                    }
                    work.phase = "delivery_pending"
                    try fleetPersist(work, at: activeFile)
                }
                guard work.phase == "delivery_pending", let result = work.result, let outcome = work.outcome else {
                    throw OS1Error.message("Fleet result outbox is invalid; preserved without re-execution")
                }
                do {
                    let deliverable = fleetDeliverable(jobID: work.assignment.jobID, outcome: outcome, result: result)
                    try await completeFleetJob(client: client, key: key, assignment: work.assignment,
                                               outcome: deliverable.outcome, result: deliverable.result)
                } catch {
                    // An expired job can never accept this result. Keep the
                    // result locally and free the agent instead of retrying
                    // delivery forever; never re-execute.
                    guard try await fleetJobState(client: client, key: key, jobID: work.assignment.jobID) == "expired" else { throw error }
                    fputs("OS-1 fleet: job \(work.assignment.jobID) expired before delivery; result kept at ~/.os1/fleet/jobs/\(work.assignment.jobID)/fleet-result.json\n", stderr)
                }
                if once { try? await refreshFleetResultCache(client: client, key: key) }
                try fleetPersist(work, at: fleetJobDirectory(work.assignment.jobID).appendingPathComponent("fleet-result.json"))
                try FileManager.default.removeItem(at: activeFile)
            }
            if once {
                print("OS-1 fleet agent: OK (\(role), \(node.zeroTierIP), EXO nodes \(node.exoNodes))")
                return
            }
        } catch {
            if once { throw error }
            fputs("OS-1 fleet agent retry: \(error)\n", stderr)
        }
        try await FleetLocalWake.sleep(upTo: fleetAgentCycleInterval, since: wakeSeen)
    } while true
}

private struct FleetAgentWork: Codable {
    let assignment: FleetAssignment
    var phase = "claimed"
    var outcome: String? = nil
    var result: String? = nil
}

private func runFleetMaintenance(role: String) async {
    await FleetMaintenance.run(
        heartbeat: {
            let client = APIClient(config: try RuntimeConfig.load(), token: try githubToken(), deviceID: try deviceID(), requestTimeoutSeconds: 10)
            _ = try await sendFleetHeartbeat(client: client, key: SigningKey.loadOrCreate(), role: role)
        },
        mirror: {
            let client = APIClient(config: try RuntimeConfig.load(), token: try githubToken(), deviceID: try deviceID(), requestTimeoutSeconds: 10)
            try await refreshFleetResultCache(client: client, key: SigningKey.loadOrCreate())
        },
        onHeartbeatFailure: { fputs("OS-1 Fleet heartbeat temporarily unavailable\n", stderr) },
        onMirrorFailure: { fputs("OS-1 Fleet result mirror temporarily unavailable\n", stderr) }
    )
}

private func fleetWorkspaceIdentity(_ workspace: String) throws -> (String, String, String) {
    let git = try findExecutable("git")
    let rootResult = try commandOutput(git, ["-C", workspace, "rev-parse", "--show-toplevel"], timeout: 20)
    guard rootResult.0 == 0 else { throw OS1Error.message("Fleet work requires a Git workspace") }
    let root = String(decoding: rootResult.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let dirty = try commandOutput(git, ["-C", root, "status", "--porcelain=v1"], timeout: 30)
    guard dirty.0 == 0, dirty.1.isEmpty else {
        throw OS1Error.message("Fleet work requires a committed workspace revision; preserve or commit local changes first")
    }
    let revision = try commandOutput(git, ["-C", root, "rev-parse", "HEAD"], timeout: 20)
    let remote = try commandOutput(git, ["-C", root, "remote", "get-url", "origin"], timeout: 20)
    guard revision.0 == 0, remote.0 == 0 else { throw OS1Error.message("Fleet Git identity is unavailable") }
    let remoteText = String(decoding: remote.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let prefixes = ["git@github.com:", "https://github.com/", "ssh://git@github.com/"]
    guard let prefix = prefixes.first(where: { remoteText.hasPrefix($0) }) else {
        throw OS1Error.message("Fleet requires an authenticated GitHub origin")
    }
    var normalized = String(remoteText.dropFirst(prefix.count))
    if normalized.hasSuffix(".git") {
        normalized.removeLast(4)
    }
    let revisionText = String(decoding: revision.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard normalized.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil,
          !normalized.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
          revisionText.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
        throw OS1Error.message("Fleet GitHub repository or revision is invalid")
    }
    // The executor clones from origin and fetches exactly this revision, so a
    // commit that only exists locally can never run remotely. Local tracking
    // refs may be stale after a force push; read the exact commit at origin.
    // Fast, offline first: a commit that no origin/* tracking ref contains was
    // never pushed from here, so skip the network round trip entirely.
    let tracked = try commandOutput(git, ["-C", root, "for-each-ref", "--contains", revisionText, "refs/remotes/origin/"], timeout: 20)
    guard tracked.0 == 0, !tracked.1.isEmpty else {
        throw OS1Error.message("Fleet requires the workspace revision to exist on origin; push HEAD before Fleet dispatch")
    }
    let gh = try findExecutable("gh")
    let reachable = try commandOutput(gh, ["api", "repos/\(normalized)/commits/\(revisionText)", "--jq", ".sha"], timeout: 20)
    guard reachable.0 == 0 else {
        // Not proof of absence: an offline or TLS-intercepted session cannot
        // confirm publication, and the foreground path remains available.
        throw OS1Error.message("Fleet could not confirm the workspace revision on GitHub; dispatch skipped without a remote job")
    }
    guard String(decoding: reachable.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == revisionText else {
        throw OS1Error.message("Fleet requires the workspace revision to exist on origin; push HEAD before Fleet dispatch")
    }
    let rootURL = URL(fileURLWithPath: root).resolvingSymlinksInPath()
    let workspaceURL = URL(fileURLWithPath: workspace).resolvingSymlinksInPath()
    guard (workspaceURL.path + "/").hasPrefix(rootURL.path + "/") else {
        throw OS1Error.message("Fleet workspace escapes its Git repository")
    }
    let relative = workspaceURL.path == rootURL.path ? "" : String(workspaceURL.path.dropFirst(rootURL.path.count + 1))
    guard relative.range(of: "^(?:[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*)?$", options: .regularExpression) != nil else {
        throw OS1Error.message("Fleet workspace subpath is unsupported")
    }
    return (normalized, revisionText, relative)
}

func enqueueFleetTask(
    workspace: String,
    prompt: String,
    profile: String,
    minMemoryMiB: Int,
    cpuWeight: Int,
    preferDeviceID: String?,
    intentID requestedIntentID: String? = nil
) async throws -> FleetEnqueueReceipt {
    guard fleetProfiles.contains(profile), (0...100).contains(cpuWeight), (0...1_048_576).contains(minMemoryMiB),
          !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prompt.utf8.count <= 48_000 else {
        throw OS1Error.message("Fleet task requirements are invalid")
    }
    let id = try deviceID()
    let identity = try fleetWorkspaceIdentity(workspace)
    let now = fleetNowMs()
    let nonce = try randomNonce()
    let intentID = requestedIntentID ?? sha256Hex(Data(nonce.utf8))
    let file = try fleetIntentURL(intentID)
    if FileManager.default.fileExists(atPath: file.path) {
        let prior = try JSONDecoder().decode(FleetSubmissionIntent.self, from: Data(contentsOf: file))
        guard prior.deviceID == id, prior.request.profile == profile, prior.request.task == prompt,
              prior.request.workspaceRepository == identity.0, prior.request.workspaceRevision == identity.1,
              prior.request.workspaceSubpath == identity.2,
              prior.request.requirements.minMemoryMiB == minMemoryMiB,
              prior.request.requirements.cpuWeight == cpuWeight,
              prior.request.requirements.preferDeviceID == preferDeviceID else {
            throw OS1Error.message("Fleet submission identity conflicts with preserved intent")
        }
        return try await resumeFleetSubmission(intentID)
    }
    // Finish local capability/auth checks before the intent becomes potentially
    // dispatched. Never advertise this submitting process as an agent heartbeat.
    let client = APIClient(config: try RuntimeConfig.load(), token: try githubToken(), deviceID: id, requestTimeoutSeconds: 10)
    try await requireFleetReceiptProtocol(client.config)
    try await register(client: client, key: SigningKey.loadOrCreate())
    let request = FleetSubmitRequest(
        profile: profile, task: prompt, workspaceRepository: identity.0,
        workspaceRevision: identity.1, workspaceSubpath: identity.2,
        requirements: FleetRequirements(minMemoryMiB: minMemoryMiB, cpuWeight: cpuWeight, preferDeviceID: preferDeviceID),
        submittedAtMs: now, nonce: nonce, signature: ""
    )
    try fleetPersist(FleetSubmissionIntent(deviceID: id, request: request), at: file)
    return try await resumeFleetSubmission(intentID)
}

enum FleetSubmissionError: Error, CustomStringConvertible {
    case noCapacity
    case pending(String)
    var description: String {
        switch self {
        case .noCapacity:
            // "No node online" alone sent the owner looking for a network
            // fault when this Mac was online but its Claude was logged out
            // (2026-09-24). Say what this Mac itself cannot run.
            return "No eligible OS-1 fleet node is online; no remote job was created"
                + (fleetLocalBackendNote().map { ". " + $0 } ?? "")
        case .pending(let id): return "Fleet submission delivery is uncertain; recover with fleet-resume-submit --intent \(id). Do not submit duplicate work."
        }
    }
}

/// This Mac's backends that cannot run now, from the last health check.
func fleetLocalBackendNote(health: BackendHealth? = BackendHealth.load(maxAge: 900)) -> String? {
    guard let health else { return nil }
    let blocked = [("Codex", health.codex), ("Claude", health.claude)].compactMap { name, backend -> String? in
        switch backend.state {
        case .usable, .disabled: return nil
        case .loggedOut: return "\(name) is not signed in — sign in from OS-1's \(name.uppercased()) tile"
        case .quotaExhausted: return "\(name) usage limit reached"
            + (backend.recoversAt.map { " until " + ISO8601DateFormatter().string(from: $0) } ?? "")
        default: return "\(name) \(backend.state.rawValue.replacingOccurrences(of: "_", with: " "))"
        }
    }
    guard !blocked.isEmpty else { return nil }
    let checked = ISO8601DateFormatter().string(from: health.checkedAt)
    return "On this Mac: " + blocked.joined(separator: "; ") + " (checked \(checked))"
}

private struct FleetSubmissionIntent: Codable {
    let deviceID: String
    let request: FleetSubmitRequest
    var receipt: FleetEnqueueReceipt? = nil
    var noCapacity = false
}

private func fleetPersist<T: Encodable>(_ value: T, at url: URL) throws {
    try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

private func fleetIntentURL(_ id: String) throws -> URL {
    guard id.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
        throw OS1Error.message("Invalid Fleet submission intent identifier")
    }
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".os1/fleet/submissions", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return root.appendingPathComponent(id + ".json")
}

func resumeFleetSubmission(_ intentID: String) async throws -> FleetEnqueueReceipt {
    let file = try fleetIntentURL(intentID)
    do {
        var intent = try JSONDecoder().decode(FleetSubmissionIntent.self, from: Data(contentsOf: file))
        let id = try deviceID()
        guard intent.deviceID == id else { throw OS1Error.message("Fleet intent belongs to another device") }
        if let receipt = intent.receipt { return receipt }
        if intent.noCapacity { throw FleetSubmissionError.noCapacity }
        let key = try SigningKey.loadOrCreate()
        let original = intent.request
        let unsigned = FleetSubmitRequest(
            profile: original.profile, task: original.task, workspaceRepository: original.workspaceRepository,
            workspaceRevision: original.workspaceRevision, workspaceSubpath: original.workspaceSubpath,
            requirements: original.requirements, submittedAtMs: fleetNowMs(), nonce: original.nonce, signature: ""
        )
        let request = FleetSubmitRequest(
            profile: unsigned.profile, task: unsigned.task, workspaceRepository: unsigned.workspaceRepository,
            workspaceRevision: unsigned.workspaceRevision, workspaceSubpath: unsigned.workspaceSubpath,
            requirements: unsigned.requirements, submittedAtMs: unsigned.submittedAtMs, nonce: unsigned.nonce,
            signature: Base64URL.encode(try key.sign(submitBytes(deviceID: id, request: unsigned)))
        )
        let client = APIClient(config: try RuntimeConfig.load(), token: try githubToken(), deviceID: id, requestTimeoutSeconds: 10)
        try await requireFleetReceiptProtocol(client.config)
        let response: FleetSubmitResponse = try await client.deliver("/v1/fleet/submit", body: request, as: FleetSubmitResponse.self)
        if response.status == "no_capacity", response.assignment == nil {
            intent.noCapacity = true
            try fleetPersist(intent, at: file)
            throw FleetSubmissionError.noCapacity
        }
        guard response.status == "queued", let assignment = response.assignment,
              assignment.submitterDeviceID == id, assignment.profile == original.profile,
              assignment.task == original.task, assignment.workspaceRepository == original.workspaceRepository,
              assignment.workspaceRevision == original.workspaceRevision, assignment.workspaceSubpath == original.workspaceSubpath,
              UUID(uuidString: assignment.jobID) != nil,
              assignment.objectiveVersion == "os1-fleet-objective-v1",
              assignment.executionMode == (original.profile == "exo" ? "distributed_exo" : "single_node") else {
            throw OS1Error.message("Fleet assignment does not match the preserved objective")
        }
        let receipt = FleetEnqueueReceipt(jobID: assignment.jobID, profile: assignment.profile,
            executionMode: assignment.executionMode, executorDeviceID: assignment.executorDeviceID,
            objectiveVersion: assignment.objectiveVersion)
        intent.receipt = receipt
        try fleetPersist(intent, at: file)
        if assignment.executorDeviceID == id { FleetLocalWake.signal() }
        return receipt
    } catch FleetSubmissionError.noCapacity { throw FleetSubmissionError.noCapacity }
    catch { throw FleetSubmissionError.pending(intentID) }
}

func waitForFleetTask(jobID: String, timeoutSeconds: Int = 3_600) async throws -> String {
    guard UUID(uuidString: jobID) != nil, (5...3_600).contains(timeoutSeconds) else {
        throw OS1Error.message("Fleet wait request is invalid")
    }
    let config = try RuntimeConfig.load()
    let key = try SigningKey.loadOrCreate()
    let id = try deviceID()
    let client = APIClient(config: config, token: try githubToken(), deviceID: id)
    let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
    let waitStarted = ContinuousClock.now
    var poll = FleetStatusPoll()
    while Date() < deadline {
        try await Task.sleep(for: fleetStatusInterval(elapsed: ContinuousClock.now - waitStarted))
        let status: FleetJobStatus
        do {
            let statusAt = fleetNowMs()
            let statusNonce = try randomNonce()
            let signature = Base64URL.encode(try key.sign(statusBytes(
                deviceID: id, jobID: jobID, sentAtMs: statusAt, nonce: statusNonce
            )))
            status = try await client.post(
                "/v1/fleet/status",
                body: FleetStatusRequest(jobID: jobID, sentAtMs: statusAt, nonce: statusNonce, signature: signature),
                as: FleetJobStatus.self
            )
            poll.succeeded()
        } catch {
            try poll.failed(error, jobID: jobID)
            continue
        }
        guard status.jobID.lowercased() == jobID.lowercased() else {
            throw OS1Error.message("Fleet result job identity mismatch")
        }
        if let result = try fleetValidatedResult(status, jobID: jobID) { return result }
    }
    throw OS1Error.message("Fleet wait ended; job may still be running. Resume fleet-wait with the same job ID; do not submit duplicate work.")
}

/// A status read is idempotent: one failed poll is not the job's outcome.
/// 2026-10-01: the requester of build-eval job b36a0ffe stopped on a single
/// opaque HTTP 400 from /v1/fleet/status while the job kept running and
/// finished its fix minutes later; the caller was told the request failed.
/// Consecutive failures still end the wait, with the resume instruction.
struct FleetStatusPoll {
    static let maximumConsecutiveFailures = 6
    private(set) var consecutiveFailures = 0

    mutating func succeeded() { consecutiveFailures = 0 }

    mutating func failed(_ error: Error, jobID: String) throws {
        if case OS1Error.backendBlocked(.cancelled) = error { throw error }
        if error is CancellationError { throw error }
        consecutiveFailures += 1
        guard consecutiveFailures >= Self.maximumConsecutiveFailures else { return }
        throw OS1Error.message("Fleet status unavailable \(consecutiveFailures) times in a row (\(error)); job \(jobID) may still be running. Resume fleet-wait with the same job ID; do not submit duplicate work.")
    }
}

/// The executor may read its own job's state (the gateway accepts submitter or executor).
private func fleetJobState(client: APIClient, key: SigningKey, jobID: String) async throws -> String {
    let statusAt = fleetNowMs()
    let statusNonce = try randomNonce()
    let signature = Base64URL.encode(try key.sign(statusBytes(
        deviceID: client.deviceID, jobID: jobID, sentAtMs: statusAt, nonce: statusNonce
    )))
    let status: FleetJobStatus = try await client.post(
        "/v1/fleet/status",
        body: FleetStatusRequest(jobID: jobID, sentAtMs: statusAt, nonce: statusNonce, signature: signature),
        as: FleetJobStatus.self
    )
    guard status.jobID.lowercased() == jobID.lowercased() else {
        throw OS1Error.message("Fleet result job identity mismatch")
    }
    return status.state
}

private func fleetValidatedResult(_ status: FleetJobStatus, jobID: String) throws -> String? {
        guard status.jobID.lowercased() == jobID.lowercased(), status.objectiveVersion == "os1-fleet-objective-v1" else {
            throw OS1Error.message("Fleet result objective identity mismatch")
        }
        if status.state == "complete" {
            guard let result = status.result, let hash = status.resultHash,
                  sha256Hex(Data(result.utf8)) == hash,
                  let receipt = try? JSONDecoder().decode(FleetExecutionReceipt.self, from: Data(result.utf8)),
                  receipt.jobID.lowercased() == jobID.lowercased(), receipt.deviceID == status.executorDeviceID,
                  receipt.profile == status.profile, fleetResultStatusIsValid(receipt.run, profile: receipt.profile) else {
                throw OS1Error.message("Fleet result integrity check failed")
            }
            return result
        }
        if status.state == "failed" || status.state == "expired" {
            throw OS1Error.message("Fleet job \(status.state): \(status.result ?? "no result")")
        }
        return nil
}

private func fleetResultCacheURL(_ jobID: String) throws -> URL {
    guard UUID(uuidString: jobID) != nil else { throw OS1Error.message("Invalid Fleet result ID") }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".os1/fleet/results", isDirectory: true)
        .appendingPathComponent(jobID.lowercased() + ".json")
}

private func fleetMirrorOrder(_ ids: [String], checkedAt: [String: Date]) -> [String] {
    ids.enumerated().sorted {
        let a = checkedAt[$0.element] ?? .distantPast
        let b = checkedAt[$1.element] ?? .distantPast
        return a == b ? $0.offset < $1.offset : a < b
    }.map(\.element)
}

private actor FleetMirrorSchedule {
    static let shared = FleetMirrorSchedule()
    private var checkedAt: [String: Date] = [:]
    func reserve(_ ids: [String]) -> Set<String> {
        let live = Set(ids)
        checkedAt = checkedAt.filter { live.contains($0.key) }
        let selected = Array(fleetMirrorOrder(ids, checkedAt: checkedAt).prefix(4))
        for id in selected { checkedAt[id] = Date() }
        return Set(selected)
    }
}

private func refreshFleetResultCache(client: APIClient, key: SigningKey) async throws {
    let manager = FileManager.default
    let root = manager.homeDirectoryForCurrentUser.appendingPathComponent(".os1/fleet/submissions", isDirectory: true)
    guard let files = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
    // A bounded read-only mirror, not another executor. Existing receipts never
    // trigger more provider calls or include tokens, keys or authentication data.
    var candidates: [(FleetEnqueueReceipt, URL)] = []
    for file in files.filter({ $0.pathExtension == "json" }).sorted(by: {
        ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
        ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
    }).prefix(512) {
        guard let bytes = try? Data(contentsOf: file), bytes.count <= 256_000,
              let intent = try? JSONDecoder().decode(FleetSubmissionIntent.self, from: bytes), intent.deviceID == client.deviceID,
              let receipt = intent.receipt else { continue }
        let target = try fleetResultCacheURL(receipt.jobID)
        if manager.fileExists(atPath: target.path) { continue }
        candidates.append((receipt, target))
    }
    let selected = await FleetMirrorSchedule.shared.reserve(candidates.map { $0.0.jobID })
    for (receipt, target) in candidates where selected.contains(receipt.jobID) {
      do {
        let now = fleetNowMs(), nonce = try randomNonce()
        let signature = Base64URL.encode(try key.sign(statusBytes(deviceID: client.deviceID, jobID: receipt.jobID, sentAtMs: now, nonce: nonce)))
        let status: FleetJobStatus = try await client.post("/v1/fleet/status",
            body: FleetStatusRequest(jobID: receipt.jobID, sentAtMs: now, nonce: nonce, signature: signature), as: FleetJobStatus.self)
        guard status.jobID == receipt.jobID, status.executorDeviceID == receipt.executorDeviceID,
              status.profile == receipt.profile, status.objectiveVersion == receipt.objectiveVersion,
              status.executionMode == receipt.executionMode,
              ["complete", "failed", "expired"].contains(status.state) else { continue }
        // Mirror the immutable terminal response, not an assertion of task
        // success. The reader validates it before returning any result. An old
        // invalid receipt must surface its rejection, not starve newer jobs.
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fleetPersist(status, at: target)
      } catch is CancellationError { throw CancellationError() }
      catch { fputs("OS-1 Fleet result mirror retry: \(receipt.jobID)\n", stderr) }
    }
}

private func readFleetCachedResult(at target: URL, jobID: String) throws -> String? {
    let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
          (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
          (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600,
          (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 4_000_000 else {
        throw OS1Error.message("Fleet result cache ownership or permissions rejected")
    }
    let status = try JSONDecoder().decode(FleetJobStatus.self, from: Data(contentsOf: target))
    return try fleetValidatedResult(status, jobID: jobID)
}

func readFleetResult(jobID: String, timeoutSeconds: Int = 300) async throws -> String {
    guard (5...3_600).contains(timeoutSeconds) else { throw OS1Error.message("Invalid Fleet result wait limit") }
    let target = try fleetResultCacheURL(jobID)
    let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
    repeat {
        if FileManager.default.fileExists(atPath: target.path) {
            if let result = try readFleetCachedResult(at: target, jobID: jobID) { return result }
        }
        try await Task.sleep(for: .seconds(1))
    } while Date() < deadline
    throw OS1Error.message("Fleet result is still pending in OS1. Resume fleet-result with this same job ID; do not duplicate the task.")
}

func fleetSnapshotJSON() async throws -> String {
    let config = try RuntimeConfig.load()
    let key = try SigningKey.loadOrCreate()
    let id = try deviceID()
    let client = APIClient(config: config, token: try githubToken(), deviceID: id)
    let now = fleetNowMs()
    let nonce = try randomNonce()
    let signature = Base64URL.encode(try key.sign(claimBytes(deviceID: id, sentAtMs: now, nonce: nonce)))
    let snapshot: FleetSnapshotResponse = try await client.post(
        "/v1/fleet/snapshot",
        body: FleetClaimRequest(sentAtMs: now, nonce: nonce, signature: signature),
        as: FleetSnapshotResponse.self
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(snapshot), as: UTF8.self)
}

func submitFleetTask(
    workspace: String,
    prompt: String,
    profile: String,
    minMemoryMiB: Int,
    cpuWeight: Int,
    preferDeviceID: String?
) async throws {
    let receipt = try await enqueueFleetTask(
        workspace: workspace,
        prompt: prompt,
        profile: profile,
        minMemoryMiB: minMemoryMiB,
        cpuWeight: cpuWeight,
        preferDeviceID: preferDeviceID
    )
    print("OS-1 fleet job \(receipt.jobID): \(receipt.executionMode) on \(receipt.executorDeviceID)")
    print(try await waitForFleetTask(jobID: receipt.jobID))
}

private func fleetConfiguredRole(_ requestedRole: String) throws -> String {
    if requestedRole == "pro" || requestedRole == "air" { return requestedRole }
    guard requestedRole == "auto" else { throw OS1Error.message("Fleet role must be auto, pro, or air") }
    let hardware = try commandOutput("/usr/sbin/system_profiler", ["SPHardwareDataType", "-json"], timeout: 30)
    guard hardware.0 == 0,
          let document = try JSONSerialization.jsonObject(with: hardware.1) as? [String: Any],
          let records = document["SPHardwareDataType"] as? [[String: Any]],
          let modelName = records.first?["machine_name"] as? String else {
        throw OS1Error.message("Fleet could not identify this Mac model")
    }
    if modelName == "MacBook Air" { return "air" }
    if modelName == "MacBook Pro" { return "pro" }
    throw OS1Error.message("Fleet supports MacBook Air and MacBook Pro roles")
}

func configureFleetAgent(role requestedRole: String) async throws {
    let role = try fleetConfiguredRole(requestedRole)
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser
    let logDirectory = home.appendingPathComponent(".os1/fleet", isDirectory: true)
    try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let label = "com.os1.fleet-agent"
    let plist = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    let object: [String: Any] = [
        "Label": label,
        "ProgramArguments": [executable, "fleet-agent", "--role", role],
        "RunAtLoad": true,
        "KeepAlive": true,
        "ThrottleInterval": fleetLaunchAgentThrottleIntervalSeconds,
        "StandardOutPath": logDirectory.appendingPathComponent("agent.log").path,
        "StandardErrorPath": logDirectory.appendingPathComponent("agent.log").path,
        "ProcessType": "Standard",
        "EnvironmentVariables": [
            "OS1_CONFIG": home.appendingPathComponent(".local/bin/config.json").path,
            "PATH": "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ],
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    if let old = try? Data(contentsOf: plist), old == data,
       let running = try? commandOutput("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], timeout: 10),
       running.0 == 0 {
        print("OS-1 fleet agent already configured (\(role)); service was not restarted")
        return
    }
    let snapshot = try JSONDecoder().decode(FleetSnapshotResponse.self, from: Data(try await fleetSnapshotJSON().utf8))
    let id = try deviceID()
    guard snapshot.nodes.first(where: { $0.deviceID == id })?.queueDepth ?? 0 == 0,
          !FileManager.default.fileExists(atPath: logDirectory.appendingPathComponent("main-agent-active.json").path) else {
        throw OS1Error.message("Fleet is busy; installation preserves the running job. Retry configuration after its terminal result.")
    }
    if let old = try? Data(contentsOf: plist) {
        let backup = logDirectory.appendingPathComponent("agent-before-" + UUID().uuidString + ".plist")
        try old.write(to: backup, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
    }
    try data.write(to: plist, options: .atomic)
    let launchctl = "/bin/launchctl"
    _ = try? commandOutput(launchctl, ["bootout", "gui/\(getuid())/\(label)"], timeout: 20)
    let bootstrapped = try commandOutput(launchctl, ["bootstrap", "gui/\(getuid())", plist.path], timeout: 20)
    guard bootstrapped.0 == 0 else { throw OS1Error.message("Fleet LaunchAgent installation failed") }
    // RunAtLoad already starts the newly bootstrapped agent. An immediate
    // kickstart -k kills that healthy process and waits through launchd's
    // throttle interval, racing our timeout and interrupting claimed work.
    let loaded = try commandOutput(launchctl, ["print", "gui/\(getuid())/\(label)"], timeout: 10)
    guard loaded.0 == 0 else { throw OS1Error.message("Fleet LaunchAgent registration was not verified") }
    print("OS-1 fleet agent installed (\(role))")
}

func fleetResultStatusIsValid(_ run: RunSummary, profile: String) -> Bool {
    guard !run.steps.isEmpty, run.steps.allSatisfy({ $0.exitCode == 0 }) else { return false }
    if profile == "exo" {
        return run.status == "candidate" && run.steps.allSatisfy {
            $0.action == "exo_distributed_inference" && $0.revasDisposition == "unverified_candidate"
        }
    }
    // A reference answer no verifier checked: valid as an unverified delivery,
    // never as an EXO candidate passed off as a native run.
    if run.status == "returned_unverified" {
        return run.steps.allSatisfy { $0.action != "exo_distributed_inference" && $0.revasDisposition != "unverified_candidate" }
    }
    // A reviewed draft (build 289) is an adopted answer that a review replaced:
    // valid only beside the adopted review that names it. Build 289's first
    // fleet-run of a reviewed answer was refused here as an integrity failure.
    let shown = run.steps.filter { $0.revasDisposition == "adopted" || $0.revasDisposition == "control_verified" }
    let drafts = run.steps.filter { $0.revasDisposition == "reviewed_draft" }
    return run.status == "complete" && !shown.isEmpty && shown.count + drafts.count == run.steps.count
        && (drafts.isEmpty || shown.contains { $0.reviewedDraft != nil })
}

func fleetSelfTest() throws {
    var checks = 0
    func check(_ value: Bool, _ message: String) throws {
        if !value { throw OS1Error.message("Fleet self-test: " + message) }
        checks += 1
    }
    let original = try RuntimeConfig.load()
    var config = original
    config.exoMaximumOutputTokens = 123
    config.exoMinimumNodes = 2
    let decoded = try JSONDecoder().decode(RuntimeConfig.self, from: JSONEncoder().encode(config))
    try check(decoded.exoMaximumOutputTokens == 123, "EXO decoder ignored explicit settings")
    try check(try EXOConfiguration(runtimeConfig: decoded).maximumOutputTokens == 123, "EXO limits drifted")
    for address in ["http://example.com:52415", "http://127.0.0.1:80", "http://user:pass@127.0.0.1:52415", "https://127.0.0.1:52415"] {
        var invalid = original
        invalid.exoAPIURL = address
        try check((try? EXOConfiguration(runtimeConfig: invalid)) == nil, "non-loopback or credential URL accepted")
    }
    // An interrupted job is reported with the failure result's own keys, so
    // fleet-result readers parse it, and it names its preserved checkout.
    let interrupted = fleetInterruptedResult(jobID: "job-1")
    try check(Set(interrupted.keys) == ["error", "job_id", "partial_work"] && interrupted["job_id"] == "job-1"
              && interrupted["error"]?.contains("not re-executed") == true
              && interrupted["partial_work"]?.contains("~/.os1/fleet/jobs/job-1/repository") == true,
              "interrupted job result lost its shape")
    // A job refused only adoption returns its backend's answer, labelled.
    let refused = BackendFailureNotice(provider: "claude", sessionID: nil, blocker: .verificationRejected,
        dispatchStage: .dispatched, permissionProfile: "workspace_write", publicProgress: "  응, 가능함.  ")
    refused.emit()
    let carried = fleetFailureResult(error: OS1Error.backendBlocked(.verificationRejected), jobID: "job",
                                     notice: BackendFailureNotice.takeLastEmitted())
    try check(carried["unadopted_answer"] == "응, 가능함." && carried["blocker"] == "verification_rejected"
              && carried["unadopted_answer_note"]?.contains("not adopted") == true, "refused job lost its backend answer")
    try check(BackendFailureNotice.takeLastEmitted() == nil, "an emitted notice is taken once")
    let bare = fleetFailureResult(error: OS1Error.message("x"), jobID: "job", notice: nil)
    try check(bare["unadopted_answer"] == nil && bare["error"] == "x" && bare["job_id"] == "job", "plain failure invented an answer")
    // Lead decision S6-L35: a refused task's sentence reaches the Fleet failure result in fields of its own.
    for (state, error, kind) in [("held", "catalog_failed", "claude_pins_unverified"), ("failed", "intent_unresolved", "intent_unresolved")] {
        let sentence = "fixture refusal sentence (\(kind))"
        let snapshot = try RCCRuntimeContract.decodeSnapshot(JSONSerialization.data(withJSONObject: [
            "schema": 1, "task_id": "t1", "request_sha256": String(repeating: "d", count: 64), "state": state, "revision": 3,
            "children": [Any](), "result": NSNull(), "error": error, "refusal": ["kind": kind, "message": sentence]]))
        let refusedJob = fleetFailureResult(error: FleetGovernedRunError(refusal: snapshot.refusal), jobID: "job", notice: nil)
        try check(refusedJob["refusal_kind"] == kind && refusedJob["refusal"] == sentence &&
                  refusedJob["error"] == "Fleet governed execution has not completed",
                  "S6-L35: a refused Fleet job carries its refusal (\(kind)) in fields of its own")
    }
    try check(fleetFailureResult(error: FleetGovernedRunError(refusal: nil), jobID: "job", notice: nil)["refusal"] == nil,
              "S6-L35: a governed run without a refusal records none")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fleet-self-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    // A job placed on this Mac wakes the local agent at once.
    let wakeFile = directory.appendingPathComponent("wake")
    try check(FleetLocalWake.stamp(at: wakeFile) == nil, "a missing wake file has no stamp")
    FleetLocalWake.signal(at: wakeFile)
    let firstStamp = FleetLocalWake.stamp(at: wakeFile)
    Thread.sleep(forTimeInterval: 0.02)
    FleetLocalWake.signal(at: wakeFile)
    try check(firstStamp != nil && FleetLocalWake.stamp(at: wakeFile) != firstStamp, "each signal changes the wake stamp")
    let woke = DispatchSemaphore(value: 0)
    let seenStamp = FleetLocalWake.stamp(at: wakeFile)
    let wakeStarted = Date()
    Task.detached {
        try? await FleetLocalWake.sleep(upTo: .seconds(10), since: seenStamp, at: wakeFile, step: .milliseconds(20))
        woke.signal()
    }
    Thread.sleep(forTimeInterval: 0.1)
    FleetLocalWake.signal(at: wakeFile)
    try check(woke.wait(timeout: .now() + 5) == .success && Date().timeIntervalSince(wakeStarted) < 3,
              "a wake signal must end the agent's cycle wait early")
    try check(fleetStatusInterval(elapsed: .seconds(10)) == .seconds(1) && fleetStatusInterval(elapsed: .seconds(300)) == .seconds(5),
              "status polling is quick only at first")
    // The job checkout is a local clone of the exact revision from the mirror.
    let git = try findExecutable("git")
    let source = directory.appendingPathComponent("source", isDirectory: true)
    func gitOK(_ arguments: [String]) throws -> String {
        let result = try commandOutput(git, arguments, timeout: 30)
        try check(result.0 == 0, "fixture git failed: \(arguments.prefix(3))")
        return String(decoding: result.1, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    _ = try gitOK(["init", "--quiet", source.path])
    var revisions: [String] = []
    for version in ["one", "two"] {
        try Data(version.utf8).write(to: source.appendingPathComponent("file.txt"))
        _ = try gitOK(["-C", source.path, "add", "file.txt"])
        _ = try gitOK(["-C", source.path, "-c", "user.name=OS-1", "-c", "user.email=os1@example.invalid",
                       "commit", "--quiet", "-m", version])
        revisions.append(try gitOK(["-C", source.path, "rev-parse", "HEAD"]))
    }
    let mirrors = directory.appendingPathComponent("mirrors", isDirectory: true)
    for (index, revision) in [revisions[0], revisions[1]].enumerated() {
        let job = directory.appendingPathComponent("job\(index)", isDirectory: true)
        try check(fleetMirrorClone(repository: "owner/repo", revision: revision, into: job, mirrors: mirrors, remote: source.path),
                  "mirror clone failed for revision \(index)")
        _ = try gitOK(["-C", job.path, "checkout", "--quiet", "--detach", revision])
        try check(try String(contentsOf: job.appendingPathComponent("file.txt"), encoding: .utf8) == ["one", "two"][index]
                  && (try gitOK(["-C", job.path, "remote", "get-url", "origin"])) == source.path,
                  "mirror clone must hold the exact revision and push to the real origin")
    }
    let missing = directory.appendingPathComponent("job-missing", isDirectory: true)
    try check(!fleetMirrorClone(repository: "owner/repo", revision: String(repeating: "0", count: 40), into: missing,
                                mirrors: mirrors, remote: source.path) && !FileManager.default.fileExists(atPath: missing.path),
              "an unknown revision must fall back without leaving a partial checkout")
    try check(!fleetMirrorClone(repository: "../escape", revision: revisions[0], into: missing, mirrors: mirrors, remote: source.path),
              "a repository name outside owner/name is refused")
    // Build 446 (DESIGN-5 §C): a job checkout as an APFS clone of a clean
    // per-repository template (`cp -c`, which byte-copies where it cannot
    // clone); any miss leaves no destination and falls back to the mirror clone.
    let templates = directory.appendingPathComponent("checkout-templates", isDirectory: true)
    let copierLog = directory.appendingPathComponent("copier.log")
    let copier = directory.appendingPathComponent("copier.sh")
    try Data("#!/bin/sh\nprintf '%s\\n' \"$*\" >> '\(copierLog.path)'\nexec /bin/cp \"$@\"\n".utf8).write(to: copier)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: copier.path)
    for (index, revision) in [revisions[1], revisions[0], revisions[1]].enumerated() {
        let job = directory.appendingPathComponent("template-job\(index)", isDirectory: true)
        try check(fleetTemplateClone(repository: "owner/repo", revision: revision, into: job, templates: templates,
                                     mirrors: mirrors, remote: source.path, copier: copier.path, canClone: { _, _ in true }),
                  "template clone failed for revision \(index)")
        try check(try String(contentsOf: job.appendingPathComponent("file.txt"), encoding: .utf8) == (revision == revisions[0] ? "one" : "two")
                  && (try gitOK(["-C", job.path, "rev-parse", "HEAD"])) == revision
                  && (try gitOK(["-C", job.path, "remote", "get-url", "origin"])) == source.path
                  && (try gitOK(["-C", job.path, "status", "--porcelain"])).isEmpty,
                  "a template clone holds the exact revision, clean, pushing to the real origin")
    }
    let copies = (try? String(contentsOf: copierLog, encoding: .utf8))?.split(separator: "\n") ?? []
    try check(copies.count == 3 && copies.allSatisfy { $0.hasPrefix("-c -R ") }, "every template copy is a clone request (cp -c)")
    let refusedClone = directory.appendingPathComponent("template-refused", isDirectory: true)
    try check(!fleetTemplateClone(repository: "owner/repo", revision: revisions[0], into: refusedClone, templates: templates,
                                  mirrors: mirrors, remote: source.path, copier: "/usr/bin/false")
              && !FileManager.default.fileExists(atPath: refusedClone.path),
              "a failed copy leaves no destination; the job falls back to the mirror clone")
    // Review of 446: off a cloning volume `cp -c` would byte-copy the whole
    // template; nothing is copied and the job keeps the mirror clone.
    let noCloneLog = directory.appendingPathComponent("copier.log").path
    let copiesBefore = (try? String(contentsOfFile: noCloneLog, encoding: .utf8))?.split(separator: "\n").count ?? 0
    let unclonable = directory.appendingPathComponent("template-unclonable", isDirectory: true)
    try check(!fleetTemplateClone(repository: "owner/repo", revision: revisions[0], into: unclonable, templates: templates,
                                  mirrors: mirrors, remote: source.path, copier: copier.path, canClone: { _, _ in false })
              && !FileManager.default.fileExists(atPath: unclonable.path) &&
              ((try? String(contentsOfFile: noCloneLog, encoding: .utf8))?.split(separator: "\n").count ?? 0) == copiesBefore,
              "a volume that cannot clone gets no template copy; the job keeps the mirror clone")
    try check(fleetVolumeClones(templates, directory) == fleetVolumeClones(directory, templates),
              "the clone probe is symmetric")
    try check(!fleetTemplateClone(repository: "owner/repo", revision: revisions[0], into: job0Existing(directory),
                                  templates: templates, mirrors: mirrors, remote: source.path, copier: copier.path),
              "an existing checkout is never replaced")
    // A result commit carries the work, never the build products left beside it.
    let job0 = directory.appendingPathComponent("job0", isDirectory: true)
    let job1 = directory.appendingPathComponent("job1", isDirectory: true)
    for job in [job0, job1] {
        _ = try gitOK(["-C", job.path, "config", "user.name", "OS-1"])
        _ = try gitOK(["-C", job.path, "config", "user.email", "os1@example.invalid"])
    }
    func put(_ text: String, _ relative: String, in root: URL) throws {
        let file = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    for product in ["pkg/.build/debug/a.o", "pkg/.swiftpm/state", "pkg/__pycache__/m.cpython-39.pyc", "web/node_modules/x/i.js", "pkg/top.pyc"] {
        try put("product", product, in: job0)
        try put("product", product, in: job1)
    }
    try put("fixed", "pkg/Sources/a.swift", in: job0)
    let published = try fleetPublishResult(jobID: "Fixture-Publish", workspace: job0.path)
    let tree = try gitOK(["-C", source.path, "ls-tree", "-r", "--name-only", "refs/heads/os1-fleet/fixture-publish"])
        .split(separator: "\n").map(String.init)
    try check(published.0 == "os1-fleet/fixture-publish" && published.1 == (try gitOK(["-C", source.path, "rev-parse", "refs/heads/os1-fleet/fixture-publish"])),
              "the published branch must hold the result commit")
    try check(Set(tree) == ["file.txt", "pkg/Sources/a.swift"], "a fleet result committed build products: \(tree)")
    let productsOnly = try fleetPublishResult(jobID: "fixture-products", workspace: job1.path)
    try check(productsOnly.0 == nil && productsOnly.1 == nil
              && (try gitOK(["-C", source.path, "branch", "--list", "os1-fleet/fixture-products"])).isEmpty,
              "build products alone were published as a result")
    try put("fixed", "pkg/Sources/b.swift", in: job1)
    do {
        _ = try fleetPublishResult(jobID: "fixture-unreachable", workspace: job1.path, remote: "missing-remote")
        try check(false, "a failed push reported success")
    } catch let error as OS1Error {
        try check(String(describing: error).contains("Fleet result publication failed (push: ")
                  && String(describing: error).contains("missing-remote"), "a failed push hid git's reason: \(error)")
    }
    // One failed status read never ends a wait; six in a row do, with the resume instruction.
    var poll = FleetStatusPoll()
    for _ in 1..<FleetStatusPoll.maximumConsecutiveFailures {
        try poll.failed(OS1Error.service(status: 400, message: "OS1 서버 요청을 처리하지 못했습니다(HTTP 400).", retryAfterMS: nil), jobID: "job")
    }
    poll.succeeded()
    try check(poll.consecutiveFailures == 0, "a successful status read must reset the failure count")
    for _ in 1..<FleetStatusPoll.maximumConsecutiveFailures {
        try poll.failed(OS1Error.message("transient"), jobID: "job")
    }
    do {
        try poll.failed(OS1Error.message("transient"), jobID: "job")
        try check(false, "endless status failures never ended the wait")
    } catch let error as OS1Error {
        try check(String(describing: error).contains("Resume fleet-wait with the same job ID"), "an ended wait lost the resume instruction")
    }
    var cancelled = FleetStatusPoll()
    do {
        try cancelled.failed(OS1Error.backendBlocked(.cancelled), jobID: "job")
        try check(false, "a cancelled wait kept polling")
    } catch OS1Error.backendBlocked(.cancelled) {
        try check(true, "")
    }
    let redacted = String(describing: fleetPublicationFailure("push", Data(
        "error: RPC failed; HTTP 400\nfatal: unable to access 'https://x-access-token:ghs_\(String(repeating: "A", count: 30))@github.com/o/r.git/': 400\n".utf8)))
    try check(redacted.contains("RPC failed") && redacted.contains("https://***@github.com") && !redacted.contains("ghs_")
              && !redacted.contains("x-access-token"), "a publication failure leaked a credential: \(redacted)")
    let request = FleetSubmitRequest(profile: "codex", task: "fixture", workspaceRepository: "owner/repo",
        workspaceRevision: String(repeating: "a", count: 40), workspaceSubpath: "",
        requirements: FleetRequirements(minMemoryMiB: 2048, cpuWeight: 50, preferDeviceID: nil),
        submittedAtMs: 1000, nonce: String(repeating: "n", count: 32), signature: "")
    let url = directory.appendingPathComponent("intent.json")
    try fleetPersist(FleetSubmissionIntent(deviceID: "fixture", request: request), at: url)
    let restored = try JSONDecoder().decode(FleetSubmissionIntent.self, from: Data(contentsOf: url))
    try check(restored.request.task == request.task && restored.request.nonce == request.nonce && restored.receipt == nil, "intent round trip changed objective")
    try check((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600, "intent is not private")
    let assignment = FleetAssignment(jobID: UUID().uuidString, submitterDeviceID: "fixture", profile: "codex", task: request.task,
        workspaceRepository: request.workspaceRepository, workspaceRevision: request.workspaceRevision, workspaceSubpath: "",
        requirements: request.requirements, createdAtMs: 1000, expiresAtMs: 2000, objectiveVersion: "os1-fleet-objective-v1",
        executionMode: "single_node", executorDeviceID: "air", score: 1)
    var active = FleetAgentWork(assignment: assignment)
    active.phase = "delivery_pending"; active.outcome = "complete"; active.result = "preserved output"
    try fleetPersist(active, at: url)
    let recovered = try JSONDecoder().decode(FleetAgentWork.self, from: Data(contentsOf: url))
    try check(recovered.phase == "delivery_pending" && recovered.result == "preserved output" && recovered.assignment.jobID == assignment.jobID, "result recovery lost identity")
    // Release 8f D3: the client mirrors the server's result limit (65,536 UTF-16 units): within it byte for byte, over
    // it a small `failed` note under the limit that names the size and the kept file.
    // Release 8f (review B S-4): the body limit in bytes. CHANGED: 30,000 x "가" (90,000 bytes) and 65,536 ASCII units were
    // "delivered unchanged" in 6d0d8355; both are over the server's 65,536-byte body and now become the failed note.
    let underBody = String(repeating: "a", count: fleetBodyLimitBytes - 2)   // JSON adds the two quotes
    try check(fleetDeliverable(jobID: assignment.jobID, outcome: "complete", result: underBody) == ("complete", underBody),
              "an ASCII result whose JSON is exactly at the body limit (\(fleetBodyLimitBytes) bytes) is delivered unchanged")
    // R2-5.8 (review B SF-4): the whole completion body around a result at the cap stays within the server's 65,536 bytes
    // (a margin of 0 fails here).
    let fullBody = FleetCompleteRequest(jobID: assignment.jobID, outcome: "complete", result: underBody,
                                        resultHash: String(repeating: "f", count: 64), completedAtMs: fleetNowMs(),
                                        nonce: try randomNonce(), signature: String(repeating: "A", count: 86))
    let fullBytes = try JSONEncoder().encode(fullBody).count
    try check(fullBytes <= 65_536, "a completion body around a result at the cap is \(fullBytes) bytes, within 65,536")
    let korean = String(repeating: "가", count: 21_000)                      // 63,002 bytes of JSON: under
    try check(fleetDeliverable(jobID: assignment.jobID, outcome: "complete", result: korean) == ("complete", korean),
              "a 21,000-character Korean result (63,002 JSON bytes) is delivered unchanged")
    for over in [String(repeating: "a", count: fleetBodyLimitBytes - 1), String(repeating: "가", count: 30_000),
                 String(repeating: "a", count: fleetResultLimitUTF16)] {
        let capped = fleetDeliverable(jobID: assignment.jobID, outcome: "complete", result: over)
        try check(capped.outcome == "failed" && capped.result.utf8.count < 1_024,
                  "a result over the body limit (\(over.utf8.count) bytes) becomes the small failed note")
    }
    for oversized in [String(repeating: "a", count: fleetResultLimitUTF16 + 1), String(repeating: "a", count: 70_000)] {
        let capped = fleetDeliverable(jobID: assignment.jobID, outcome: "complete", result: oversized)
        let note = try JSONSerialization.jsonObject(with: Data(capped.result.utf8)) as? [String: Any]
        try check(capped.outcome == "failed" && capped.result.utf16.count <= fleetResultLimitUTF16 &&
                  note?["error"] as? String == "fleet_result_too_large" && note?["original_outcome"] as? String == "complete" &&
                  note?["result_utf16_units"] as? Int == oversized.utf16.count &&
                  (note?["result_path"] as? String)?.hasSuffix("/\(assignment.jobID)/fleet-result.json") == true,
                  "an oversized result (\(oversized.utf16.count) units) must become a failed note under the limit")
    }
    let candidate = RunStepSummary(sequence: 1, provider: "local", action: "exo_distributed_inference",
        model: "fixture", effort: "none", revasDisposition: "unverified_candidate", sessionID: "fixture",
        permissionProfile: "read_only", exitCode: 0, output: "2", stderr: "", durationMS: 1, nativeRecord: nil)
    try check(fleetResultStatusIsValid(RunSummary(status: "candidate", steps: [candidate]), profile: "exo"), "EXO candidate transport rejected")
    try check(!fleetResultStatusIsValid(RunSummary(status: "complete", steps: [candidate]), profile: "exo"), "unverified EXO called complete")
    try check(!fleetResultStatusIsValid(RunSummary(status: "complete", steps: [candidate]), profile: "codex"), "EXO candidate adopted as native result")
    var draft = RunStepSummary(sequence: 1, provider: "codex", action: "cx_6astra_max", model: "gpt-6-astra", effort: "max",
        revasDisposition: "reviewed_draft", sessionID: "fixture-draft", permissionProfile: "workspace_write", exitCode: 0,
        output: "", stderr: "", durationMS: 1, nativeRecord: nil)
    var review = RunStepSummary(sequence: 1, provider: "claude", action: "cl_opus55_max", model: "claude-opus-5-5", effort: "max",
        revasDisposition: "adopted", sessionID: "fixture-review", permissionProfile: "read_only", exitCode: 0,
        output: "checked", stderr: "", durationMS: 1, nativeRecord: nil)
    review.reviewedDraft = "codex · gpt-6-astra · max"
    try check(fleetResultStatusIsValid(RunSummary(status: "complete", steps: [draft, review]), profile: "os1"), "reviewed answer refused")
    try check(!fleetResultStatusIsValid(RunSummary(status: "complete", steps: [draft]), profile: "os1"), "a lone reviewed draft accepted")
    review.reviewedDraft = nil
    try check(!fleetResultStatusIsValid(RunSummary(status: "complete", steps: [draft, review]), profile: "os1"), "a draft without its review accepted")
    draft.revasDisposition = "retry"
    try check(!fleetResultStatusIsValid(RunSummary(status: "complete", steps: [draft, review]), profile: "os1"), "an unadopted step accepted")
    // Build 438: a reference answer Core returned unverified is delivered,
    // labelled, inside the signed limit; job fa75ee58 (2026-10-26) was discarded.
    let reference = RunStepSummary(sequence: 1, provider: "claude", action: "cl_fable51_max", model: "claude-fable-5-1", effort: "max",
        revasDisposition: "execution_only", sessionID: "fixture-reference", permissionProfile: "read_only", exitCode: 0,
        output: "answer", stderr: "", durationMS: 1, nativeRecord: nil)
    let unverified = RunSummary(status: "returned_unverified", steps: [reference])
    try check(fleetNativeRunIsDeliverable(unverified), "returned_unverified reference answer discarded")
    try check(fleetResultStatusIsValid(unverified, profile: "claude"), "returned_unverified receipt refused")
    try check(!fleetNativeRunIsDeliverable(RunSummary(status: "workflow_blocked", steps: [reference])), "blocked run delivered")
    try check(!fleetNativeRunIsDeliverable(RunSummary(status: "returned_unverified", steps: [])), "empty unverified run delivered")
    try check(!fleetResultStatusIsValid(RunSummary(status: "returned_unverified", steps: [candidate]), profile: "codex"), "EXO candidate passed as unverified native run")
    let failedStep = RunStepSummary(sequence: 1, provider: "claude", action: "cl_fable51_max", model: "claude-fable-5-1", effort: "max",
        revasDisposition: "execution_only", sessionID: "fixture-failed", permissionProfile: "read_only", exitCode: 1,
        output: "", stderr: "failed", durationMS: 1, nativeRecord: nil)
    try check(!fleetNativeRunIsDeliverable(RunSummary(status: "returned_unverified", steps: [failedStep])), "failed step delivered")
    try check(!fleetResultStatusIsValid(RunSummary(status: "returned_unverified", steps: [failedStep]), profile: "claude"), "failed step accepted")
    var heavy = unverified
    heavy.localRouterReceipt = String(repeating: "x", count: 100_000)
    heavy.routingNotices = ["notice"]
    heavy.monitorTaskID = "fixture-task"
    let bounded = fleetReceiptRun(heavy)
    try check(bounded.localRouterReceipt == nil && bounded.rccRuntime == nil && bounded.agentTask == nil && bounded.taskContext == nil
        && bounded.routingNotices == ["notice"] && bounded.monitorTaskID == "fixture-task" && bounded.steps.count == 1
        && bounded.status == "returned_unverified", "fleet receipt kept the Core record or lost the answer")
    var labelled = FleetExecutionReceipt(jobID: assignment.jobID, nodeRole: "air", deviceID: "air", profile: "claude",
        repository: request.workspaceRepository, revision: request.workspaceRevision, resultBranch: nil, resultCommit: nil, run: bounded)
    labelled.verification = "unverified"
    let labelledBytes = try JSONEncoder().encode(labelled)
    try check(labelledBytes.count <= 65_536 && (try JSONDecoder().decode(FleetExecutionReceipt.self, from: labelledBytes)).verification == "unverified",
        "unverified label lost or receipt over the signed limit")
    let receipt = FleetExecutionReceipt(jobID: assignment.jobID, nodeRole: "air", deviceID: "air", profile: "exo",
        repository: request.workspaceRepository, revision: request.workspaceRevision, resultBranch: nil, resultCommit: nil,
        run: RunSummary(status: "candidate", steps: [candidate]))
    let result = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
    func fixture(state: String = "complete", hash: String? = nil) -> FleetJobStatus {
        FleetJobStatus(jobID: assignment.jobID, state: state, profile: "exo", executionMode: "distributed_exo",
            executorDeviceID: "air", objectiveVersion: "os1-fleet-objective-v1", result: result,
            resultHash: hash ?? sha256Hex(Data(result.utf8)))
    }
    try fleetPersist(fixture(), at: url)
    try check(try readFleetCachedResult(at: url, jobID: assignment.jobID) == result, "read-only result lost verified bytes")
    try check((try? readFleetCachedResult(at: url, jobID: UUID().uuidString)) == nil, "cross-job cached result accepted")
    try fleetPersist(fixture(hash: String(repeating: "0", count: 64)), at: url)
    try check((try? readFleetCachedResult(at: url, jobID: assignment.jobID)) == nil, "corrupt cached hash accepted")
    try fleetPersist(fixture(state: "claimed"), at: url)
    try check(try readFleetCachedResult(at: url, jobID: assignment.jobID) == nil, "pending receipt became a result")
    try fleetPersist(fixture(state: "failed"), at: url)
    try check((try? readFleetCachedResult(at: url, jobID: assignment.jobID)) == nil, "terminal failure became success")
    try fleetPersist(fixture(), at: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    try check((try? readFleetCachedResult(at: url, jobID: assignment.jobID)) == nil, "public-readable cache accepted")
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    let link = directory.appendingPathComponent("link.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
    try check((try? readFleetCachedResult(at: link, jobID: assignment.jobID)) == nil, "cache symlink accepted")
    try check(fleetMirrorOrder(["new", "old", "pending"], checkedAt: ["pending": Date()]) == ["new", "old", "pending"], "pending job starves unchecked results")
    try check(fleetMirrorOrder(["new", "old"], checkedAt: ["new": Date(), "old": .distantPast]) == ["old", "new"], "old result starves behind new jobs")
    let dead = BackendHealth(claude: BackendHealth.Backend(state: .loggedOut), codex: BackendHealth.Backend(state: .quotaExhausted))
    let alive = BackendHealth(claude: BackendHealth.Backend(state: .usable), codex: BackendHealth.Backend(state: .usable))
    let deadFlags = fleetAdvertisedCapabilities(health: dead, codexExecutable: true, claudeExecutable: true)
    let aliveFlags = fleetAdvertisedCapabilities(health: alive, codexExecutable: true, claudeExecutable: false)
    let unknownFlags = fleetAdvertisedCapabilities(health: nil, codexExecutable: true, claudeExecutable: true)
    try check(!deadFlags.codex && !deadFlags.claude, "dead backends advertised as fleet capacity")
    try check(aliveFlags.codex && !aliveFlags.claude, "usable backend not advertised, or missing binary advertised")
    try check(!unknownFlags.codex && !unknownFlags.claude, "unprobed node advertised capacity")
    // Lead decision S6-L50 (release 6b fix round 3; PV-F1): a fresh agent process whose health record is fresh
    // (so its heartbeat starts no health probe: nothing else resolves the pins) and whose pins verify advertises
    // Claude within two rounds: the first round reads nothing published, starts one detached resolution and
    // advertises no Claude; the next round reads its result. The heartbeat itself never resolves (never waits).
    // (The real verifier and a private gate over injected runs: `ClaudePinsSelfTestGate`.)
    let agentPins = try ClaudePinsSelfTestGate(home: directory)
    let agentMemory = FleetClaudeExecutableMemory()
    func agentRound() -> Bool {
        fleetAdvertisedCapabilities(health: alive, codexExecutable: true,
            claudeExecutable: fleetHeartbeatClaudeExecutable(once: false, memory: agentMemory, resolve: { agentPins.resolve() },
                                                             published: { agentPins.published() })).claude
    }
    let firstRound = agentRound()
    try check(!firstRound && agentPins.waitReturned(),
              "S6-L50: a fresh agent's first round reads nothing published, advertises no Claude and starts a resolution")
    let secondRound = agentRound()
    try check(secondRound && agentPins.resolutions == 1 && agentRound(),
              "S6-L50: a fresh agent with verified pins advertises Claude within two rounds, from one detached resolution " +
              "(\(agentPins.resolutions) resolutions)")
    // S6-L50: a one-shot run (`fleet-agent --once`) awaits the resolution, so it reports Claude at once.
    let oncePins = try ClaudePinsSelfTestGate(home: directory)
    let onceRound = fleetAdvertisedCapabilities(health: alive, codexExecutable: true,
        claudeExecutable: fleetHeartbeatClaudeExecutable(once: true, memory: FleetClaudeExecutableMemory(),
                                                         resolve: { oncePins.resolve() }, published: { oncePins.published() })).claude
    try check(onceRound && oncePins.resolutions == 1, "S6-L50: a one-shot run awaits the pin resolution and reports Claude at once")
    // A measurement whose PRIMARY run was aborted publishes nothing (S6-L23). A one-shot run then reports no Claude
    // from the resolution it awaited (never the base lookup, no second resolution). In the long-lived agent the next
    // round reads nothing, starts the next resolution and keeps the answer; a later round reads that result.
    let pendingPins = try ClaudePinsSelfTestGate(home: directory, abortFirst: true)
    let pendingMemory = FleetClaudeExecutableMemory()
    func pendingRound(once: Bool) -> Bool {
        fleetHeartbeatClaudeExecutable(once: once, memory: pendingMemory, resolve: { pendingPins.resolve() },
                                       published: { pendingPins.published() })
    }
    let abortedRound = pendingRound(once: true)
    try check(!abortedRound && pendingPins.resolutions == 1 && !pendingRound(once: false) && pendingPins.waitReturned() &&
              pendingPins.waitReturned() && pendingRound(once: false) && pendingPins.resolutions == 2,
              "S6-L50: a run whose pin measurement was aborted advertises no Claude; the next resolution's result is read later " +
              "(\(pendingPins.resolutions) resolutions)")
    // Lead decision S6-L57 (fix round 3b; V3-1): only the SECONDARY pin's run is aborted, in every measurement.
    // The verified primary still counts. A fresh agent advertises Claude within two rounds (the first starts the
    // one detached resolution; the next reads its partial measurement), and starts no further resolution.
    let partialPins = try ClaudePinsSelfTestGate(home: directory, secondaryAborts: .max)
    let partialMemory = FleetClaudeExecutableMemory()
    func partialRound() -> Bool {
        fleetHeartbeatClaudeExecutable(once: false, memory: partialMemory, resolve: { partialPins.resolve() },
                                       published: { partialPins.published() })
    }
    let partialFirst = partialRound()
    try check(!partialFirst && partialPins.waitReturned() && partialRound() && partialRound() && partialPins.resolutions == 1,
              "S6-L57: with only the secondary pin aborted a fresh agent advertises Claude within two rounds " +
              "(\(partialPins.resolutions) resolutions)")
    // S6-L57: a one-shot run answers from the resolution it awaited, so it reports Claude at once; its `published`
    // read is never asked (in the real process a health refresh may be measuring at that moment).
    let partialOnce = try ClaudePinsSelfTestGate(home: directory, secondaryAborts: .max)
    var onceReads = 0
    let partialOnceRound = fleetHeartbeatClaudeExecutable(once: true, memory: FleetClaudeExecutableMemory(),
        resolve: { partialOnce.resolve() }, published: { onceReads += 1; return .skip })
    try check(partialOnceRound && onceReads == 0 && partialOnce.resolutions == 1,
              "S6-L57: a one-shot run whose secondary pin was aborted reports Claude at once, from the resolution it awaited")
    // S6-L57: a later resolving call measures the aborted secondary again, never the verified primary.
    let resolvedAgain = partialPins.resolve()
    try check(resolvedAgain.primary?.path == partialPins.primary && partialPins.secondaryMeasurements == 2 &&
              partialPins.primaryMeasurements == 1,
              "S6-L57: a later resolving call measures the aborted secondary again (\(partialPins.secondaryMeasurements) " +
              "secondary runs, \(partialPins.primaryMeasurements) primary runs)")
    // No capacity names what this Mac cannot run (2026-09-24: a logged-out
    // Claude read as "no node online").
    let loggedOutClaude = BackendHealth(claude: BackendHealth.Backend(state: .loggedOut), codex: BackendHealth.Backend(state: .usable))
    try check(fleetLocalBackendNote(health: loggedOutClaude)?.contains("Claude is not signed in") == true
              && fleetLocalBackendNote(health: loggedOutClaude)?.contains("Codex") == false, "logged-out Claude not named")
    try check(fleetLocalBackendNote(health: alive) == nil && fleetLocalBackendNote(health: nil) == nil, "healthy node gained a note")
    try check(fleetLocalBackendNote(health: dead)?.contains("Codex usage limit reached") == true, "exhausted Codex not named")
    // Account status and sign-out see an account exactly as runs do: the
    // default account injects nothing (naming ~/.claude selects another slot).
    let claudeHome = URL(fileURLWithPath: "/Users/test/.claude", isDirectory: true)
    try check(BackendAccountCommands.accountEnvironment(provider: "claude", home: claudeHome, isDefault: true).isEmpty,
              "default Claude account status injected CLAUDE_CONFIG_DIR")
    try check(BackendAccountCommands.accountEnvironment(provider: "claude", home: claudeHome, isDefault: false)
              == ["CLAUDE_CONFIG_DIR": "/Users/test/.claude"], "second Claude account lost its own home")
    try check(BackendAccountCommands.accountEnvironment(provider: "codex", home: claudeHome, isDefault: true).isEmpty,
              "default Codex account status injected CODEX_HOME")
    // Build 257: a fleet job splits when the owner asks, exactly like `os1 run`.
    try check(fleetRunsStaged("/tmp/os1-split/calc.py 파일에 add(a, b) 함수를 만들고 python3로 실행해서 결과를 확인해. 작업을 쪼개서 각각 라우팅해."),
              "explicit split request ran as one turn")
    try check(!fleetRunsStaged("/tmp/os1-split/calc.py 파일에 add(a, b) 함수를 만들고 python3로 실행해서 결과를 확인해."),
              "unsplit request was staged")
    try check(!fleetRunsStaged("이 코드 구조를 설명해. 작업을 쪼개서 각각 라우팅해."), "read-only question was staged")
    // Build 261: an automatic fleet job uses the app's default capacity mix.
    try check(fleetCapacityMix(preference: "auto") == (CapacityMix.defaultCodex, CapacityMix.defaultClaude)
              && fleetCapacityMix(preference: "auto") == (30, 100), "automatic fleet job ignored the capacity mix")
    try check(fleetCapacityMix(preference: "codex") == (100, 100) && fleetCapacityMix(preference: "claude") == (100, 100),
              "named-backend fleet job changed its capacity")
    print("OS-1 Fleet self-test: \(checks) checks OK; config, EXO candidate, private read-only result validation, fair result polling, truthful capacity flags, local backend note, account environment, staged split and capacity mix")
}
