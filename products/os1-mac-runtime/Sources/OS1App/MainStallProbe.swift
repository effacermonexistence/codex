import Darwin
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
/// 2026-11-14: the first live run showed stalls only "outside" every section,
/// so a stall also records up to three samples of the main thread's call
/// stack (code addresses and symbol names: where the App was, never what it
/// showed), taken by briefly suspending the main thread from the probe's
/// own queue. Nothing that could wait on the main thread (a lock, an
/// allocation, a symbol lookup) runs while it is suspended.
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
    private var stallSamples: [[String]] = []
    private var lastSampleAt: Date?
    private var stallGeneration = 0
    // User-initiated: under memory pressure a utility queue was starved and
    // missed samples of multi-second stalls (2026-11-14 live run).
    private let queue = DispatchQueue(label: "os1.main-stall-probe", qos: .userInitiated)
    /// The main thread and its stack (read on the main thread at the first
    /// `begin`), and a frame buffer allocated once: the sampler allocates
    /// nothing while the main thread is suspended.
    private var mainThread: thread_act_t = 0
    private var stackHigh: UInt = 0
    private var stackSize: UInt = 0
    private static let maximumFrames = 40
    private let frameBuffer = UnsafeMutablePointer<UInt>.allocate(capacity: MainStallProbe.maximumFrames)
    private let writer = DispatchQueue(label: "os1.main-stall-probe.writer", qos: .utility)

    /// A live run started; the probe runs while any is active.
    func begin(_ submission: UUID) {
        lock.lock(); defer { lock.unlock() }
        if mainThread == 0, Thread.isMainThread {
            mainThread = mach_thread_self()
            stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
            stackSize = UInt(pthread_get_stacksize_np(pthread_self()))
        }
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
        pingSentAt = nil; stallSeen = false; stallSections = []; stallSamples = []; lastSampleAt = nil
        stallGeneration += 1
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
        var sample = false
        let generation = stallGeneration, thread = mainThread, high = stackHigh, size = stackSize
        if now.timeIntervalSince(sent) >= 0.4 {
            stallSeen = true
            stallSections.insert(stack.isEmpty ? "outside" : stack.joined(separator: ">"))
            if stallSamples.count < 3, lastSampleAt.map({ now.timeIntervalSince($0) >= 0.2 }) ?? true {
                sample = true; lastSampleAt = now
            }
        }
        lock.unlock()
        // Outside the lock: the main thread may be waiting for it.
        guard sample, thread != 0, size > 0 else { return }
        let count = sampleMainStack(thread: thread, high: high, size: size)
        guard count > 0 else { return }
        let frames = describe(count: count)
        lock.lock()
        if generation == stallGeneration && stallSeen { stallSamples.append(frames) }
        lock.unlock()
    }

    private func pong() {
        let now = Date()
        lock.lock()
        let sent = pingSentAt, seen = stallSeen, sections = stallSections, runs = active, samples = stallSamples
        pingSentAt = nil; stallSeen = false; stallSections = []; stallSamples = []; lastSampleAt = nil
        stallGeneration += 1
        lock.unlock()
        guard let sent, seen else { return }
        var body: [String: Any] = ["event": "stall", "at": sent.timeIntervalSince1970, "ms": Int((now.timeIntervalSince(sent) * 1_000).rounded()),
                                   "sections": sections.sorted(), "active": runs.map { $0.uuidString.lowercased() }]
        if !samples.isEmpty { body["samples"] = samples }
        write(body)
    }

    /// The main thread's return addresses, innermost first, into the
    /// preallocated buffer: suspend, read its registers, walk its frame
    /// records only inside its own stack, resume. Returns how many.
    private func sampleMainStack(thread: thread_act_t, high: UInt, size: UInt) -> Int {
        #if arch(arm64)
        let buffer = frameBuffer, maximum = MainStallProbe.maximumFrames
        let low = high &- size
        // User-space code addresses fit in 47 bits; higher bits can carry a
        // pointer signature.
        let mask: UInt = 0x0000_7FFF_FFFF_FFFF
        guard thread_suspend(thread) == KERN_SUCCESS else { return 0 }
        var state = arm_thread_state64_t()
        var stateCount = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(stateCount)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &stateCount)
            }
        }
        var count = 0
        if read == KERN_SUCCESS {
            buffer[count] = UInt(state.__pc) & mask; count += 1
            buffer[count] = UInt(state.__lr) & mask; count += 1
            var frame = UInt(state.__fp) & mask
            while count < maximum, frame & 0x7 == 0, frame >= low, frame <= high &- 16 {
                guard let record = UnsafePointer<UInt>(bitPattern: frame) else { break }
                let next = record[0] & mask, returnAddress = record[1] & mask
                if returnAddress == 0 { break }
                buffer[count] = returnAddress; count += 1
                if next <= frame { break }
                frame = next
            }
        }
        thread_resume(thread)
        return count
        #else
        // The frame walk reads arm64 frame records; an Intel Mac records its
        // stalls without samples.
        return 0
        #endif
    }

    /// The sampled addresses as "image+0xoffset symbol" (after the resume:
    /// the lookup may take dyld's lock).
    private func describe(count: Int) -> [String] {
        (0..<count).map { index in
            let address = frameBuffer[index]
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0,
                  let base = info.dli_fbase else { return String(format: "0x%lx", address) }
            let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
            var text = image + "+0x" + String(address &- UInt(bitPattern: base), radix: 16)
            if let name = info.dli_sname, let start = info.dli_saddr {
                text += " " + String(String(cString: name).prefix(120)) + "+" + String(address &- UInt(bitPattern: start))
            }
            return text
        }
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
