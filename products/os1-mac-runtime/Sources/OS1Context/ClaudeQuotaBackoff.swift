import Foundation

/// A real execution rejection temporarily outranks a metadata-only model list.
/// This is a retry cooldown, NOT a claim about an account's reset or login time.
/// One atomic file per provider avoids read/modify/write races with health probes.
/// A model-scoped limit gets its own file, so it never blocks the other models.
public struct ClaudeQuotaBackoff: Codable, Equatable {
    public let observedAt: Date
    public let retryAfter: Date
    /// Nil for the account-wide receipt (field omitted: legacy files decode unchanged).
    public var model: String? = nil
    /// Release 3c (B6): the reset the CLI's own limit sentence states
    /// ("resets Nov 22 at 4pm (America/Los_Angeles)"), when it states one.
    /// While it lies ahead (at most eight days after the refusal) the
    /// account-wide receipt stays active until it: nothing is re-offered to a
    /// weekly limit every five minutes. Absent: the 300 s cooldown, as before.
    public var resetsAt: Date? = nil
    public static let maximumStatedReset: TimeInterval = 8 * 86_400
    public static let cooldown: TimeInterval = 300
    /// A named-model limit carries no reset time and has lasted days. Probe it at
    /// most hourly instead of every 5 minutes; the run itself re-routes meanwhile.
    public static let modelCooldown: TimeInterval = 3_600
    private static let modelPrefix = "claude-quota-backoff.model-"
    public static var defaultURL: URL {
        BackendHealth.defaultURL.deletingLastPathComponent().appendingPathComponent("claude-quota-backoff.json")
    }
    public static var defaultDirectory: URL { defaultURL.deletingLastPathComponent() }
    public static func record(at url: URL = defaultURL, now: Date = Date(), resetsAt: Date? = nil) throws {
        let stated = resetsAt.flatMap { $0 > now && $0.timeIntervalSince(now) <= maximumStatedReset ? $0 : nil }
        try write(Self(observedAt: now, retryAfter: now.addingTimeInterval(cooldown), resetsAt: stated), to: url)
    }
    public static func active(at url: URL = defaultURL, now: Date = Date()) -> Self? {
        guard let value = read(url), value.model == nil,
              value.observedAt <= now,
              value.retryAfter.timeIntervalSince(value.observedAt) == cooldown else { return nil }
        let statedReset = value.resetsAt.map { $0 > now && $0.timeIntervalSince(value.observedAt) <= maximumStatedReset } ?? false
        return value.retryAfter > now || statedReset ? value : nil
    }
    /// B6: the reset time a Claude limit sentence states, as the CLI prints it:
    /// "resets Nov 22 at 4pm (America/Los_Angeles)", "resets 7pm (…)",
    /// "resets 4:30pm (…)". The next such instant after `now` in that time
    /// zone; nil when the text names none (or an unknown zone).
    public static func statedReset(in text: String, now: Date = Date()) -> Date? {
        let pattern = #"resets (?:([A-Z][a-z]{2}) ([0-9]{1,2}) at )?([0-9]{1,2})(?::([0-9]{2}))? ?(am|pm) \(([A-Za-z_]+(?:/[A-Za-z_+-]+)+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
        guard let zoneName = group(6), let zone = TimeZone(identifier: zoneName),
              var hour = group(3).flatMap(Int.init), (1...12).contains(hour) else { return nil }
        let minute = group(4).flatMap(Int.init) ?? 0
        if group(5) == "pm" && hour != 12 { hour += 12 } else if group(5) == "am" && hour == 12 { hour = 0 }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        if let monthName = group(1), let day = group(2).flatMap(Int.init), let month = months.firstIndex(of: monthName) {
            let year = calendar.component(.year, from: now)
            for candidateYear in [year, year + 1] {
                if let date = calendar.date(from: DateComponents(year: candidateYear, month: month + 1, day: day, hour: hour, minute: minute)),
                   date > now { return date }
            }
            return nil
        }
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let date = calendar.date(from: DateComponents(year: today.year, month: today.month, day: today.day,
                                                           hour: hour, minute: minute)) else { return nil }
        return date > now ? date : calendar.date(byAdding: .day, value: 1, to: date)
    }
    /// When the latest account-wide rejection was recorded, active or not.
    /// The receipt outlives its 300 s cooldown, and a plan-quota observation
    /// made before it is superseded evidence: a retained observation lasts
    /// up to ten minutes, longer than the cooldown, so without this the next
    /// catalog after the cooldown re-offered the pool the run was just
    /// refused from. Nil when absent, malformed, or from the future.
    public static func lastAccountRejection(at url: URL = defaultURL, now: Date = Date()) -> Date? {
        guard let value = read(url), value.model == nil, value.observedAt <= now.addingTimeInterval(5),
              value.retryAfter.timeIntervalSince(value.observedAt) == cooldown else { return nil }
        return value.observedAt
    }
    /// A family that can name its own receipt file: 1–32 of [a-z0-9._-], starting alphanumeric.
    /// Checked per scalar, so no regex anchor can let a trailing newline through.
    public static func validFamily(_ family: String) -> Bool {
        let head = "abcdefghijklmnopqrstuvwxyz0123456789".unicodeScalars, body = "abcdefghijklmnopqrstuvwxyz0123456789._-".unicodeScalars
        guard let first = family.unicodeScalars.first, head.contains(first), family.unicodeScalars.count <= 32 else { return false }
        return family.unicodeScalars.allSatisfy { body.contains($0) }
    }
    public static func modelURL(_ family: String, directory: URL = defaultDirectory) -> URL? {
        guard validFamily(family) else { return nil }
        return directory.appendingPathComponent(modelPrefix + family + ".json")
    }
    public static func record(model family: String, directory: URL = defaultDirectory, now: Date = Date()) throws {
        guard let url = modelURL(family, directory: directory) else { return }
        try write(Self(observedAt: now, retryAfter: now.addingTimeInterval(modelCooldown), model: family), to: url)
    }
    public static func active(model family: String, directory: URL = defaultDirectory, now: Date = Date()) -> Self? {
        guard let url = modelURL(family, directory: directory), let value = read(url), value.model == family,
              value.observedAt <= now, value.retryAfter > now,
              value.retryAfter.timeIntervalSince(value.observedAt) == modelCooldown else { return nil }
        return value
    }
    /// Model families whose own receipt is active now, sorted.
    public static func activeModels(directory: URL = defaultDirectory, now: Date = Date()) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix(modelPrefix) && $0.hasSuffix(".json") }
            .map { String($0.dropFirst(modelPrefix.count).dropLast(5)) }
            .filter { active(model: $0, directory: directory, now: now) != nil }
            .sorted()
    }
    private static func write(_ value: Self, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private static func read(_ url: URL) -> Self? {
        guard let data = try? Data(contentsOf: url), data.count < 1024 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
