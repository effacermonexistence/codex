import Foundation

/// Diagnostic only (2026-11-14). During a live run the App's main actor took
/// activities 1.5-2.4 s after they arrived, about every 6 s, and saved the
/// answer ~2 s after Core finished. This records where those seconds go:
/// while a run is active, a background timer asks the main queue to answer
/// every 100 ms; an answer later than 400 ms is a stall, recorded with the
/// instrumented sections the main thread was inside when it was seen stuck
/// ("outside" when it was in none: layout, drawing or uninstrumented work).
/// Sections of 100 ms or more are recorded with their own duration. Timings
/// and section names only, never conversation text. Off without a live run.
final class MainStallProbe: @unchecked Sendable {
    static let shared = MainStallProbe()

    struct Token { fileprivate let name: String; fileprivate let started: Date }

    private let lock = NSLock()
    private var stack: [String] = []
    private var active: [UUID] = []
    private var timer: DispatchSourceTimer?
    private var pingSentAt: Date?
    private var stallSeen = false
    private var stallSections: Set<String> = []
    private let queue = DispatchQueue(label: "os1.main-stall-probe", qos: .utility)
    private let writer = DispatchQueue(label: "os1.main-stall-probe.writer", qos: .utility)

    /// A live run started; the probe runs while any is active.
    func begin(_ submission: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard !active.contains(submission) else { return }
        active.append(submission)
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(20))
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }

    func end(_ submission: UUID) {
        lock.lock(); defer { lock.unlock() }
        active.removeAll { $0 == submission }
        guard active.isEmpty, let source = timer else { return }
        timer = nil
        source.cancel()
        pingSentAt = nil; stallSeen = false; stallSections = []
    }

    /// Main thread: the section it is entering. Pass the token to `exit`.
    func enter(_ name: String) -> Token {
        lock.lock(); stack.append(name); lock.unlock()
        return Token(name: name, started: Date())
    }

    func exit(_ token: Token) {
        let elapsed = Date().timeIntervalSince(token.started)
        lock.lock()
        let path = stack.joined(separator: ">")
        if let index = stack.lastIndex(of: token.name) { stack.remove(at: index) }
        let record = !active.isEmpty && elapsed >= 0.1
        let runs = active
        lock.unlock()
        if record {
            write(["event": "section", "name": token.name, "path": path, "ms": Int((elapsed * 1_000).rounded()),
                   "at": token.started.timeIntervalSince1970, "active": runs.map { $0.uuidString.lowercased() }])
        }
    }

    private func tick() {
        let now = Date()
        lock.lock()
        guard timer != nil else { lock.unlock(); return }
        guard let sent = pingSentAt else {
            pingSentAt = now
            lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.pong() }
            return
        }
        if now.timeIntervalSince(sent) >= 0.4 {
            stallSeen = true
            stallSections.insert(stack.isEmpty ? "outside" : stack.joined(separator: ">"))
        }
        lock.unlock()
    }

    private func pong() {
        let now = Date()
        lock.lock()
        let sent = pingSentAt, seen = stallSeen, sections = stallSections, runs = active
        pingSentAt = nil; stallSeen = false; stallSections = []
        lock.unlock()
        guard let sent, seen else { return }
        write(["event": "stall", "at": sent.timeIntervalSince1970, "ms": Int((now.timeIntervalSince(sent) * 1_000).rounded()),
               "sections": sections.sorted(), "active": runs.map { $0.uuidString.lowercased() }])
    }

    private func write(_ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body.merging(["schema": 1]) { current, _ in current },
                                                     options: [.sortedKeys]) else { return }
        writer.async {
            let root = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/OS-1/diagnostics", isDirectory: true)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = root.appendingPathComponent("main-stalls.jsonl")
            // Bounded: one previous generation is kept, never more.
            if ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) >= 2_000_000 {
                let previous = root.appendingPathComponent("main-stalls.previous.jsonl")
                try? FileManager.default.removeItem(at: previous)
                try? FileManager.default.moveItem(at: url, to: previous)
            }
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data + Data([10]))
        }
    }
}
