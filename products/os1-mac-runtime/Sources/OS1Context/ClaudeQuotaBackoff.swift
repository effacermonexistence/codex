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
    /// Release 3c (B6) and fix F2: the reset the CLI's own limit sentence
    /// states ("resets Nov 22 at 4pm (America/Los_Angeles)"), on a receipt
    /// keyed by ACCOUNT and QUOTA GROUP (`record(group:account:resetsAt:)`):
    /// it backs off only the refused model's group on the refused account,
    /// until that reset at the latest, and a verified successful run of that
    /// group on that account clears it. The account-wide receipt keeps the
    /// pre-3c 300 s and carries no reset.
    public var resetsAt: Date? = nil
    /// Fix F2: the account and quota group of a stated-reset receipt.
    public var account: String? = nil
    public var group: String? = nil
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
    /// The account-wide receipt: the pre-3c 300 s cooldown (fix F2: a stated
    /// reset never extends it; that is the account+group receipt's job).
    public static func record(at url: URL = defaultURL, now: Date = Date()) throws {
        try write(Self(observedAt: now, retryAfter: now.addingTimeInterval(cooldown)), to: url)
    }
    public static func active(at url: URL = defaultURL, now: Date = Date()) -> Self? {
        guard let value = read(url), value.model == nil, value.group == nil,
              value.observedAt <= now, value.retryAfter > now,
              value.retryAfter.timeIntervalSince(value.observedAt) == cooldown else { return nil }
        return value
    }

    // MARK: fix F2 — the stated-reset backoff, keyed by account and quota group

    /// The Claude quota groups (scripts/routing-law-policy.json
    /// model_groups.anthropic_shared): Fable has its own weekly allowance;
    /// Opus, Sonnet and Haiku share the standard one.
    public static let quotaGroups: [String: [String]] = ["fable": ["fable"], "standard": ["haiku", "opus", "sonnet"]]
    public static func quotaGroup(model: String) -> String {
        BackendRecovery.claudeModelFamily(ClaudeCLI.baseID(model)) == "fable" ? "fable" : "standard"
    }
    /// Whether a stated reset can key a receipt: ahead of `now`, at most eight days.
    public static func usableReset(_ resetsAt: Date?, now: Date = Date()) -> Date? {
        resetsAt.flatMap { $0 > now && $0.timeIntervalSince(now) <= maximumStatedReset ? $0 : nil }
    }
    private static let groupPrefix = "claude-quota-backoff.group-"
    public static func groupURL(group: String, account: String, directory: URL = defaultDirectory) -> URL? {
        guard quotaGroups[group] != nil, !account.isEmpty, account.utf8.count <= 256 else { return nil }
        let key = RCCRuntimeContract.digest(Data(account.utf8)).prefix(16)
        return directory.appendingPathComponent(groupPrefix + group + "." + key + ".json")
    }
    /// A refusal that states its reset backs off only (account, group), until
    /// that reset. Nothing is written for an unusable reset or group.
    public static func record(group: String, account: String, resetsAt: Date, directory: URL = defaultDirectory, now: Date = Date()) throws {
        guard let url = groupURL(group: group, account: account, directory: directory),
              let reset = usableReset(resetsAt, now: now) else { return }
        try write(Self(observedAt: now, retryAfter: reset, resetsAt: reset, account: account, group: group), to: url)
    }
    public static func active(group: String, account: String, directory: URL = defaultDirectory, now: Date = Date()) -> Self? {
        guard let url = groupURL(group: group, account: account, directory: directory), let value = read(url),
              value.group == group, value.account == account, value.model == nil, value.observedAt <= now,
              value.retryAfter > now, value.resetsAt == value.retryAfter,
              value.retryAfter.timeIntervalSince(value.observedAt) <= maximumStatedReset else { return nil }
        return value
    }
    /// The groups backed off on `account` now, sorted.
    public static func activeGroups(account: String, directory: URL = defaultDirectory, now: Date = Date()) -> [String] {
        quotaGroups.keys.filter { active(group: $0, account: account, directory: directory, now: now) != nil }.sorted()
    }
    /// A verified successful run of `model`'s group on `account` clears its receipt.
    public static func clear(model: String, account: String, directory: URL = defaultDirectory) {
        guard let url = groupURL(group: quotaGroup(model: model), account: account, directory: directory) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    /// Every Claude family excluded now on `account`: the per-model receipts
    /// (any account, as before) plus the families of the account's backed-off
    /// groups. Nil account: the active Claude account (BackendAccounts).
    public static func limitedFamilies(account: String? = nil, directory: URL = defaultDirectory, now: Date = Date()) -> [String] {
        let account = account ?? BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id
        let grouped = activeGroups(account: account, directory: directory, now: now).flatMap { quotaGroups[$0] ?? [] }
        return Array(Set(activeModels(directory: directory, now: now) + grouped)).sorted()
    }
    /// Fix G10 (REVIEW-FIX1 N7): the health detail, Korean and English, when
    /// model limits alone emptied the Claude catalog. The families of the
    /// account's backed-off groups name the reset the CLI stated for that
    /// group; families limited only by a per-model receipt (which states no
    /// reset) keep the hourly recheck note. Nil when no family is limited.
    /// Stage 5 fix round 1 (F5): `dispatchActiveID` set (several accounts
    /// dispatch) reads that account's own receipts (`activeLimitedFamilies`).
    public static func limitedOnlyDetail(account: String? = nil, directory: URL = defaultDirectory, now: Date = Date(),
                                         timeZone: TimeZone = .current, dispatchActiveID: String? = nil) -> (korean: String, english: String)? {
        let account = dispatchActiveID ?? account ?? BackendAccounts.active(provider: "claude", in: BackendAccounts.load()).id
        let families = dispatchActiveID == nil ? limitedFamilies(account: account, directory: directory, now: now) :
            activeLimitedFamilies(dispatchActiveID: dispatchActiveID, directory: directory, now: now)
        guard !families.isEmpty else { return nil }
        var korean = "모델별 한도(\(families.joined(separator: ", ")))로 실행 가능한 Claude 모델 없음"
        var english = "No runnable Claude model under model limits (\(families.joined(separator: ", ")))"
        var stated: [(korean: String, english: String)] = [], named = Set<String>()
        for group in quotaGroups.keys.sorted() {
            guard let reset = active(group: group, account: account, directory: directory, now: now)?.resetsAt else { continue }
            let names = (quotaGroups[group] ?? []).filter(families.contains).joined(separator: ", ")
            guard !names.isEmpty else { continue }
            named.formUnion(quotaGroups[group] ?? [])
            stated.append(("\(names) \(BackendHealth.describe(reset, korean: true, timeZone: timeZone))",
                           "\(names) \(BackendHealth.describe(reset, korean: false, timeZone: timeZone))"))
        }
        if !stated.isEmpty {
            korean += " · CLI가 알린 복구 시각: " + stated.map(\.korean).joined(separator: "; ")
            english += " · recovery time stated by the CLI: " + stated.map(\.english).joined(separator: "; ")
        }
        let unstated = families.filter { !named.contains($0) }.joined(separator: ", ")
        if !unstated.isEmpty {
            let prefix = stated.isEmpty ? "" : unstated + ": "
            korean += " · \(prefix)1시간 재확인, 실제 복구 시각은 미확인"
            english += " · \(prefix)rechecking in 1 hour; actual recovery time unconfirmed"
        }
        return (korean, english)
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
    // MARK: Stage 5 — receipts keyed by dispatch account

    /// Stage 5 (two Claude accounts, decision 30): the account-wide and the
    /// per-model receipts of one account. The active account keeps the legacy
    /// files (now stating the account), so an older reader that applies them
    /// to the active account is right; every other account has its own files,
    /// which no older reader lists. A legacy file without an account belongs to
    /// the active account. Used only while more than one account dispatches.
    private static func accountKey(_ account: String) -> String? {
        guard !account.isEmpty, account.utf8.count <= 256 else { return nil }
        return String(RCCRuntimeContract.digest(Data(account.utf8)).prefix(16))
    }
    private static func owns(_ value: Self, account: String, activeID: String) -> Bool {
        value.account == account || (value.account == nil && account == activeID)
    }
    public static func accountURL(account: String, activeID: String, directory: URL = defaultDirectory) -> URL? {
        if account == activeID { return directory.appendingPathComponent(defaultURL.lastPathComponent) }
        return accountKey(account).map { directory.appendingPathComponent("claude-quota-backoff.account-" + $0 + ".json") }
    }
    public static func modelURL(_ family: String, account: String, activeID: String, directory: URL = defaultDirectory) -> URL? {
        guard validFamily(family) else { return nil }
        if account == activeID { return modelURL(family, directory: directory) }
        return keyedModelURL(family, account: account, directory: directory)
    }
    /// Stage 5 fix round 1 (F5): an account's own keyed files, computed
    /// without the active shortcut. Writes keep the shortcut (the active
    /// account writes the legacy files, so an older reader finds them); every
    /// read takes the keyed file AND the legacy file, each filtered by `owns`,
    /// so after the owner switches the active account each account still
    /// reads its own receipts and never another account's.
    private static func keyedAccountURL(account: String, directory: URL) -> URL? {
        accountKey(account).map { directory.appendingPathComponent("claude-quota-backoff.account-" + $0 + ".json") }
    }
    private static func keyedModelURL(_ family: String, account: String, directory: URL) -> URL? {
        guard validFamily(family) else { return nil }
        return accountKey(account).map { directory.appendingPathComponent(modelPrefix + family + "." + $0 + ".json") }
    }
    /// The account-wide 300 s receipt of `account`. Fix round 2 (G9): the
    /// active account also writes its own keyed file beside the legacy one, so
    /// after the owner switches the active account and the new one is refused
    /// (overwriting the legacy file) this receipt still reads (reads merge both).
    public static func record(account: String, activeID: String, directory: URL = defaultDirectory, now: Date = Date()) throws {
        let receipt = Self(observedAt: now, retryAfter: now.addingTimeInterval(cooldown), account: account)
        if account == activeID, let keyed = keyedAccountURL(account: account, directory: directory) { try write(receipt, to: keyed) }
        guard let url = accountURL(account: account, activeID: activeID, directory: directory) else { return }
        try write(receipt, to: url)
    }
    private static func accountReceipts(account: String, activeID: String, directory: URL) -> [Self] {
        let urls = [keyedAccountURL(account: account, directory: directory),
                    directory.appendingPathComponent(defaultURL.lastPathComponent)].compactMap { $0 }
        return Array(Set(urls)).compactMap(read).filter { $0.model == nil && $0.group == nil && owns($0, account: account, activeID: activeID) }
    }
    public static func active(account: String, activeID: String, directory: URL = defaultDirectory, now: Date = Date()) -> Self? {
        accountReceipts(account: account, activeID: activeID, directory: directory).first {
            $0.observedAt <= now && $0.retryAfter > now && $0.retryAfter.timeIntervalSince($0.observedAt) == cooldown
        }
    }
    public static func lastAccountRejection(account: String, activeID: String, directory: URL = defaultDirectory, now: Date = Date()) -> Date? {
        accountReceipts(account: account, activeID: activeID, directory: directory).filter {
            $0.observedAt <= now.addingTimeInterval(5) && $0.retryAfter.timeIntervalSince($0.observedAt) == cooldown
        }.map(\.observedAt).max()
    }
    /// The per-model receipt of `family` on `account`.
    public static func record(model family: String, account: String, activeID: String, directory: URL = defaultDirectory,
                              now: Date = Date()) throws {
        let receipt = Self(observedAt: now, retryAfter: now.addingTimeInterval(modelCooldown), model: family, account: account)
        // Fix round 2 (G9): the active account's own keyed file too.
        if account == activeID, let keyed = keyedModelURL(family, account: account, directory: directory) { try write(receipt, to: keyed) }
        guard let url = modelURL(family, account: account, activeID: activeID, directory: directory) else { return }
        try write(receipt, to: url)
    }
    public static func active(model family: String, account: String, activeID: String, directory: URL = defaultDirectory,
                              now: Date = Date()) -> Self? {
        let urls = [keyedModelURL(family, account: account, directory: directory), modelURL(family, directory: directory)]
        return Array(Set(urls.compactMap { $0 })).compactMap(read).first {
            $0.model == family && owns($0, account: account, activeID: activeID) && $0.observedAt <= now &&
                $0.retryAfter > now && $0.retryAfter.timeIntervalSince($0.observedAt) == modelCooldown
        }
    }
    /// Every Claude family excluded now on `account`: its own per-model
    /// receipts plus the families of its backed-off quota groups.
    public static func limitedFamilies(dispatchAccount account: String, activeID: String, directory: URL = defaultDirectory,
                                       now: Date = Date()) -> [String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix(modelPrefix) && $0.hasSuffix(".json") }
            .map { String($0.dropFirst(modelPrefix.count).dropLast(5)) }
            .map { name -> String in
                // A keyed file is `<family>.<16 hex>`; the legacy file is `<family>`.
                let parts = name.split(separator: ".")
                guard parts.count >= 2, let last = parts.last, last.count == 16, last.allSatisfy(\.isHexDigit) else { return name }
                return parts.dropLast().joined(separator: ".")
            }
        let models = Set(names).filter { active(model: $0, account: account, activeID: activeID, directory: directory, now: now) != nil }
        let grouped = activeGroups(account: account, directory: directory, now: now).flatMap { quotaGroups[$0] ?? [] }
        return Array(models.union(grouped)).sorted()
    }

    // MARK: Stage 5 fix round 1 (F5) — the active account's view for readers of "the" Claude account

    /// The health record, the legacy run path and the App read the active
    /// Claude account. While several accounts dispatch (`dispatchActiveID`,
    /// `BackendAccounts.claudeReceiptActiveID`) they read its receipts with the
    /// account-keyed API, so another account's receipts are never applied to
    /// it; with one account (nil) the legacy files exactly as before.
    public static func activeAccountWide(dispatchActiveID: String?, directory: URL = defaultDirectory, now: Date = Date()) -> Self? {
        guard let id = dispatchActiveID else { return active(at: directory.appendingPathComponent(defaultURL.lastPathComponent), now: now) }
        return active(account: id, activeID: id, directory: directory, now: now)
    }
    public static func activeLimitedFamilies(dispatchActiveID: String?, directory: URL = defaultDirectory, now: Date = Date()) -> [String] {
        guard let id = dispatchActiveID else { return limitedFamilies(directory: directory, now: now) }
        return limitedFamilies(dispatchAccount: id, activeID: id, directory: directory, now: now)
    }
    public static func activeLastAccountRejection(dispatchActiveID: String?, directory: URL = defaultDirectory, now: Date = Date()) -> Date? {
        guard let id = dispatchActiveID else {
            return lastAccountRejection(at: directory.appendingPathComponent(defaultURL.lastPathComponent), now: now)
        }
        return lastAccountRejection(account: id, activeID: id, directory: directory, now: now)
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
