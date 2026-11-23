import Foundation

/// Owner-visible backend sign-ins (owner order 2026-09-24: "코덱스 로그인,
/// 클로드 로그인 … 여러 계정 로그인 가능하도록").
///
/// Agent execution never reads, stores, copies or forwards a provider credential.
/// Owner-initiated Codex-native dictation is the narrow exception: its lazy
/// CLI IPC receives an authorization token only in memory for the fixed
/// OpenAI dictation endpoints. It never reads/copies an auth cache or persists,
/// logs, exports, or sends a token to another destination. An
/// account here is a label plus the home directory that the provider's own
/// CLI writes its login into — `CODEX_HOME` for Codex, `CLAUDE_CONFIG_DIR`
/// for Claude Code. The secret stays wherever that CLI puts it (file or
/// Keychain); OS-1 only decides which home a run is launched against.
///
/// The first account of each provider is the CLI's own default home, so a
/// Mac that never touches this feature behaves exactly as before.
public struct BackendAccount: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let provider: String
    public var label: String
    /// nil = the provider CLI's own default home (`~/.codex`, `~/.claude`).
    public var homePath: String?
    /// What the provider's own status command printed (an email, a plan name).
    /// Never a token, and never parsed into one.
    public var signedIn: Bool
    public var signedInAs: String?
    public var verifiedAt: Date?

    public init(id: String, provider: String, label: String, homePath: String? = nil,
                signedIn: Bool = false, signedInAs: String? = nil, verifiedAt: Date? = nil) {
        self.id = id
        self.provider = provider
        self.label = label
        self.homePath = homePath
        self.signedIn = signedIn
        self.signedInAs = signedInAs
        self.verifiedAt = verifiedAt
    }

    public var isDefault: Bool { homePath == nil }
}

public struct BackendAccountBook: Codable, Equatable, Sendable {
    public var accounts: [BackendAccount]
    /// provider → account id.
    public var active: [String: String]

    public init(accounts: [BackendAccount] = [], active: [String: String] = [:]) {
        self.accounts = accounts
        self.active = active
    }
}

public enum BackendAccounts {
    public static let providers = ["codex", "claude"]
    public static let labelLimit = 48

    /// Files a provider CLI keeps its credential in. A new account home is
    /// seeded with configuration only; these are never copied, and the seed
    /// refuses to run if one would be. These files are never read or copied by
    /// account seeding. The sole plan-metadata carve-out is ClaudePlanTier.read:
    /// seven non-secret oauthAccount keys in .claude.json, O_NOFOLLOW and <=4 MiB;
    /// never .credentials.json or Keychain access.
    public static let credentialFileNames: Set<String> = [
        "auth.json", ".credentials.json", "credentials.json", ".claude.json", "auth.jsonc",
    ]

    /// Configuration worth carrying into a second account so it behaves like
    /// the first. Nothing here is a secret.
    public static func seedFileNames(provider: String) -> [String] {
        switch provider {
        case "codex": return ["config.toml", "AGENTS.md"]
        case "claude": return ["CLAUDE.md", "settings.json"]
        default: return []
        }
    }

    public static func defaultHome(provider: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(provider == "claude" ? ".claude" : ".codex", isDirectory: true)
    }

    public static func environmentKey(provider: String) -> String? {
        switch provider {
        case "codex": return "CODEX_HOME"
        case "claude": return "CLAUDE_CONFIG_DIR"
        default: return nil
        }
    }

    public static func defaultID(provider: String) -> String { provider + ".default" }

    public static func defaultLabel(provider: String) -> String {
        provider == "claude" ? os1Tr("기본 Claude 로그인", "Default Claude sign-in") : os1Tr("기본 Codex 로그인", "Default Codex sign-in")
    }

    /// The default label as either interface language wrote it. A stored copy
    /// is still the default, so it is shown in the current language.
    static func builtInDefaultLabels(provider: String) -> Set<String> {
        provider == "claude" ? ["기본 Claude 로그인", "Default Claude sign-in"] : ["기본 Codex 로그인", "Default Codex sign-in"]
    }

    public static func accountsRoot(support: URL? = nil) -> URL {
        (support ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OS-1", isDirectory: true))
            .appendingPathComponent("accounts", isDirectory: true)
    }

    public static func storeURL(support: URL? = nil) -> URL {
        (support ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OS-1", isDirectory: true))
            .appendingPathComponent("accounts.json")
    }

    public static func validLabel(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !trimmed.isEmpty, trimmed.count <= labelLimit,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return trimmed
    }

    /// Every read goes through this: it guarantees one default account per
    /// provider, a valid active id, and no duplicate or malformed entries.
    public static func normalized(_ book: BackendAccountBook) -> BackendAccountBook {
        var accounts: [BackendAccount] = []
        var seen = Set<String>()
        for provider in providers {
            let id = defaultID(provider: provider)
            let stored = book.accounts.first { $0.id == id && $0.provider == provider }
            accounts.append(BackendAccount(
                id: id, provider: provider,
                label: stored.flatMap { validLabel($0.label) }.flatMap { builtInDefaultLabels(provider: provider).contains($0) ? nil : $0 }
                    ?? defaultLabel(provider: provider),
                homePath: nil,
                signedIn: stored?.signedIn ?? false,
                signedInAs: stored?.signedInAs,
                verifiedAt: stored?.verifiedAt))
            seen.insert(id)
        }
        for account in book.accounts {
            guard providers.contains(account.provider), !seen.contains(account.id),
                  UUID(uuidString: account.id) != nil,
                  let label = validLabel(account.label),
                  let home = account.homePath, !home.isEmpty,
                  home.hasPrefix(accountsRoot().path + "/") else { continue }
            seen.insert(account.id)
            accounts.append(BackendAccount(id: account.id, provider: account.provider, label: label,
                                           homePath: home, signedIn: account.signedIn,
                                           signedInAs: account.signedInAs, verifiedAt: account.verifiedAt))
        }
        var active: [String: String] = [:]
        for provider in providers {
            let candidate = book.active[provider]
            active[provider] = accounts.contains { $0.id == candidate && $0.provider == provider }
                ? candidate! : defaultID(provider: provider)
        }
        return BackendAccountBook(accounts: accounts, active: active)
    }

    public static func load(from url: URL? = nil) -> BackendAccountBook {
        let target = url ?? storeURL()
        let decoder = JSONDecoder()
        // Must match `save`: with the default strategy an ISO-8601
        // `verifiedAt` fails to decode and every added account is silently
        // dropped back to the provider defaults.
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: target),
              let decoded = try? decoder.decode(BackendAccountBook.self, from: data) else {
            return normalized(BackendAccountBook())
        }
        return normalized(decoded)
    }

    public static func save(_ book: BackendAccountBook, to url: URL? = nil) throws {
        let target = url ?? storeURL()
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(normalized(book))
        try data.write(to: target, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    public static func accounts(provider: String, in book: BackendAccountBook) -> [BackendAccount] {
        normalized(book).accounts.filter { $0.provider == provider }
    }

    public static func active(provider: String, in book: BackendAccountBook) -> BackendAccount {
        let normalizedBook = normalized(book)
        let id = normalizedBook.active[provider] ?? defaultID(provider: provider)
        return normalizedBook.accounts.first { $0.id == id }
            ?? BackendAccount(id: defaultID(provider: provider), provider: provider,
                              label: defaultLabel(provider: provider))
    }

    /// The only thing a run needs: what to add to the child environment so the
    /// provider CLI uses this account's own login.
    public static func environment(provider: String, in book: BackendAccountBook) -> [String: String] {
        environment(for: active(provider: provider, in: book))
    }

    /// The child environment for one account: its home, or nothing for the
    /// provider CLI's own default home.
    public static func environment(for account: BackendAccount) -> [String: String] {
        guard let home = account.homePath, let key = environmentKey(provider: account.provider) else { return [:] }
        return [key: home]
    }

    // MARK: Stage 5 — every signed-in Claude account is its own pool

    /// The accounts OS-1 dispatches for `provider`: every signed-in Claude
    /// account when two or more are signed in (book order: the default
    /// first, then as added); otherwise the active account alone, exactly as
    /// before. Codex keeps its one active account.
    /// Stage 5 fix round 1 (lead decision S5-D4): `claude.default` (the
    /// owner's own `~/.claude`) is dispatched only while it is the active
    /// account, and two dispatch accounts that are one Anthropic account (the
    /// same non-secret `accountUuid`, `identity`) dispatch once: the active
    /// one, else the first in book order. `identity` reads only the homes of
    /// accounts that may dispatch (never the owner's home while
    /// `claude.default` is not active); a home it cannot read is its own.
    public static func dispatchAccounts(provider: String, in book: BackendAccountBook,
                                        identity: (BackendAccount) -> String? = claudeAccountIdentity) -> [BackendAccount] {
        let normalizedBook = normalized(book)
        let activeAccount = active(provider: provider, in: normalizedBook)
        if provider == "claude" {
            let signedIn = normalizedBook.accounts.filter { $0.provider == provider && $0.signedIn &&
                (!$0.isDefault || $0.id == activeAccount.id) }
            if signedIn.count >= 2 {
                var unique: [BackendAccount] = [], position: [String: Int] = [:]
                for account in signedIn {
                    guard let key = identity(account) else { unique.append(account); continue }
                    if let index = position[key] {
                        if account.id == activeAccount.id { unique[index] = account }
                    } else { position[key] = unique.count; unique.append(account) }
                }
                if unique.count >= 2 { return unique }
            }
        }
        return [activeAccount]
    }

    /// S5-D4: one Claude account's non-secret Anthropic identity, a digest of
    /// the `accountUuid` its home's `.claude.json` states (`ClaudePlanTier`,
    /// the plan-tier carve-out; never a credential, never printed), cached per
    /// file size and modification time. Nil when unreadable.
    public static func claudeAccountIdentity(_ account: BackendAccount) -> String? {
        let directory = account.homePath
        let path = directory.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(".claude.json").path }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json").path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        let key = path + "\u{0}\(size)\u{0}\(modified)"
        if let cached = IdentityCache.shared.value(key) { return cached.identity }
        let identity = ClaudePlanTier.read(configDirectory: directory)?.accountKey
        IdentityCache.shared.store(key, identity)
        return identity
    }
    private final class IdentityCache: @unchecked Sendable {
        static let shared = IdentityCache()
        private let lock = NSLock()
        private var values: [String: (identity: String?, at: Date)] = [:]
        func value(_ key: String) -> (identity: String?, at: Date)? { lock.lock(); defer { lock.unlock() }; return values[key] }
        func store(_ key: String, _ identity: String?) {
            lock.lock(); defer { lock.unlock() }
            if values.count >= 32 { values.removeAll() }
            values[key] = (identity, Date())
        }
    }

    /// Stage 5 fix round 1 (lead decision S5-D3): `active` stays on a signed-in
    /// account. When the active Claude account is not signed in (logged out,
    /// re-probed signed out, or forgotten), it moves to the first signed-in
    /// Claude account other than `claude.default`, in book order; unchanged
    /// when there is none. It never moves to `claude.default` on its own.
    public static func keepingActiveClaudeSignedIn(_ book: BackendAccountBook) -> BackendAccountBook {
        let current = book.active["claude"] ?? defaultID(provider: "claude")
        guard !book.accounts.contains(where: { $0.provider == "claude" && $0.id == current && $0.signedIn }),
              let next = normalized(book).accounts.first(where: { $0.provider == "claude" && $0.signedIn &&
                !$0.isDefault && $0.id != current }) else { return book }
        var updated = book
        updated.active["claude"] = next.id
        return updated
    }

    /// Stage 5 fix round 1 (F5): the active Claude account's id while several
    /// Claude accounts dispatch: the readers of "the" Claude account (health,
    /// the legacy run path) then read its receipts with the account-keyed API.
    /// Nil with one dispatch account: the legacy files, as before.
    public static func claudeReceiptActiveID(in book: BackendAccountBook) -> String? {
        multipleDispatch(provider: "claude", in: book) ? active(provider: "claude", in: book).id : nil
    }
    public static func claudeReceiptActiveID() -> String? { claudeReceiptActiveID(in: load()) }

    /// Stage 5 fix round 1 (F8): the child environment of a Claude launch: the
    /// bound dispatch account's own home while several accounts dispatch (an
    /// adapter-bound row), else the active account's (`active`), as before.
    public static func claudeLaunchEnvironment(bound: BackendAccount?, active: () -> [String: String]) -> [String: String] {
        bound.map(environment(for:)) ?? active()
    }
    /// Stage 5 fix round 1 (F8): the account a Claude refusal receipt is keyed
    /// by: while several accounts dispatch (an adapter-bound row, `bound`),
    /// the active account's id (`ClaudeQuotaBackoff` then keys every receipt by
    /// the refused row's account); nil with one account (the legacy files).
    public static func claudeReceiptActiveID(bound: BackendAccount?, in book: @autoclosure () -> BackendAccountBook = load()) -> String? {
        bound == nil ? nil : active(provider: "claude", in: book()).id
    }

    /// Stage 5 (F8 moved here from main.swift): while several Claude accounts
    /// dispatch, the label of a signed-in dispatch account other than the
    /// active one that may run now: no account-wide refusal of its own and no
    /// stored usage reading at zero (local files only, no provider call). Nil
    /// with one account. Never an email (`ProviderPlan.displayLabel`).
    /// Lead decision S6-L22 (release 6b fix round 2): nil while
    /// `pinsUnverified` (a pins file exists and the primary does not verify):
    /// the pins are global, so no Claude account can run.
    public static func claudeOtherRunnableAccount(book: BackendAccountBook, receipts: URL = ClaudeQuotaBackoff.defaultDirectory,
                                                  stores: URL? = nil, now: Date = Date(), pinsUnverified: Bool = false) -> String? {
        guard !pinsUnverified else { return nil }
        let accounts = dispatchAccounts(provider: "claude", in: book)
        guard accounts.count >= 2 else { return nil }
        let activeID = active(provider: "claude", in: book).id
        let shared = stores.map { $0.appendingPathComponent(ClaudeQuotaStore.defaultURL.lastPathComponent) } ?? ClaudeQuotaStore.defaultURL
        let other = accounts.first { account in
            guard account.id != activeID,
                  ClaudeQuotaBackoff.active(account: account.id, activeID: activeID, directory: receipts, now: now) == nil else { return false }
            let store = ClaudeQuotaStore.merged(ClaudeQuotaStore.load(from: ClaudeQuotaStore.accountURL(accountID: account.id, directory: stores)),
                                                ClaudeQuotaStore.load(from: shared), accountID: account.id)
            let estimate = store?.accountID == account.id ? store?.snapshot?.estimate(accountID: account.id, now: now) : nil
            return estimate.map { $0.remainingPercent > 0 } ?? true
        }
        return other.map { ProviderPlan.displayLabel($0.label, limit: 48) ?? "Claude" }
    }

    /// Stage 5 fix round 1 (F3): whether `--resume <sessionID>` may run under
    /// one home: the session's transcript exists, non-empty, under that home's
    /// projects root (`<root>/<project>/<id>.jsonl`). Only that root is read.
    /// Otherwise the turn continues in a fresh session with the memory handoff.
    public static func claudeResumeAllowed(sessionID: String, projectsRoot: URL) -> Bool {
        guard UUID(uuidString: sessionID)?.uuidString.lowercased() == sessionID.lowercased(),
              let projects = try? FileManager.default.contentsOfDirectory(at: projectsRoot, includingPropertiesForKeys: nil,
                                                                          options: [.skipsHiddenFiles]) else { return false }
        return projects.prefix(4_096).contains { project in
            ((try? FileManager.default.attributesOfItem(atPath: project.appendingPathComponent(sessionID + ".jsonl").path))?[.size]
                as? NSNumber).map { $0.intValue > 0 } == true
        }
    }

    /// Whether `provider` dispatches more than one account (pool instances).
    public static func multipleDispatch(provider: String, in book: BackendAccountBook) -> Bool {
        dispatchAccounts(provider: provider, in: book).count >= 2
    }

    /// Stage 5 fix round 2 (G10): the Claude accounts a status view lists, one
    /// row each, while several dispatch; empty with one. It reads each dispatch
    /// home's `.claude.json` (the S5-D4/S5-D8 identity, cached per size and
    /// modification time, at most 4 MiB), so the App runs it off the main actor.
    public static func claudeStatusAccounts(in book: BackendAccountBook,
                                            identity: (BackendAccount) -> String? = claudeAccountIdentity) -> [BackendAccount] {
        let accounts = dispatchAccounts(provider: "claude", in: book, identity: identity)
        return accounts.count >= 2 ? accounts : []
    }

    public static func account(id: String, provider: String, in book: BackendAccountBook) -> BackendAccount? {
        normalized(book).accounts.first { $0.id == id && $0.provider == provider }
    }

    /// The dispatch account a bound row names, or nil when the row's account
    /// is not dispatchable now (signed out, removed, or a single-account set
    /// that does not contain it).
    public static func dispatchAccount(id: String, provider: String, in book: BackendAccountBook) -> BackendAccount? {
        dispatchAccounts(provider: provider, in: book).first { $0.id == id }
    }

    public static func home(provider: String, in book: BackendAccountBook,
                            userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let account = active(provider: provider, in: book)
        guard let path = account.homePath else { return defaultHome(provider: provider, home: userHome) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Claude writes its native transcripts under the active config directory,
    /// so a second account's records must be read from that account's home.
    public static func claudeProjectsRoot(in book: BackendAccountBook,
                                          userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home(provider: "claude", in: book, userHome: userHome)
            .appendingPathComponent("projects", isDirectory: true)
    }

    /// Stage 5: one account's own transcript folder (a session lives in the
    /// home of the account that ran it).
    public static func claudeProjectsRoot(for account: BackendAccount,
                                          userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        homeURL(for: account, userHome: userHome).appendingPathComponent("projects", isDirectory: true)
    }

    /// Stage 5: the dispatch account whose home holds the transcript of
    /// `sessionID` (`<home>/projects/<project>/<id>.jsonl`, non-empty), or nil.
    /// Reads directory entries and file sizes only.
    public static func claudeSessionOwner(sessionID: String, accounts: [BackendAccount],
                                          userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> BackendAccount? {
        guard let id = UUID(uuidString: sessionID)?.uuidString.lowercased(), id == sessionID.lowercased() else { return nil }
        for account in accounts where account.provider == "claude" {
            let root = claudeProjectsRoot(for: account, userHome: userHome)
            guard let projects = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                              options: [.skipsHiddenFiles]) else { continue }
            for project in projects.prefix(4_096) {
                let path = project.appendingPathComponent(sessionID + ".jsonl").path
                if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
                   size.intValue > 0 { return account }
            }
        }
        return nil
    }

    public static func homeURL(for account: BackendAccount,
                               userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        guard let path = account.homePath else { return defaultHome(provider: account.provider, home: userHome) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// A second account is a fresh home: its own login, this Mac's
    /// configuration, and none of the first account's credentials.
    public static func prepareHome(provider: String, id: String, from source: URL,
                                   support: URL? = nil) throws -> URL {
        let target = accountsRoot(support: support)
            .appendingPathComponent(provider, isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        for name in seedFileNames(provider: provider) {
            guard !credentialFileNames.contains(name) else {
                throw BackendAccountError.credentialSeed(name)
            }
            let origin = source.appendingPathComponent(name)
            let destination = target.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: origin.path),
                  !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try? FileManager.default.copyItem(at: origin, to: destination)
        }
        return target
    }
}

public enum BackendAccountError: Error, CustomStringConvertible, Equatable {
    case credentialSeed(String)
    case unknownProvider(String)
    case unknownAccount(String)
    case invalidLabel
    case defaultAccountRemoval

    public var description: String {
        switch self {
        case .credentialSeed(let name):
            return os1Tr("OS-1은 계정 자격 증명을 복사하지 않습니다(\(name)).", "OS-1 does not copy account credentials (\(name)).")
        case .unknownProvider(let value):
            return os1Tr("지원하지 않는 백엔드입니다: \(value)", "Unsupported backend: \(value)")
        case .unknownAccount(let value):
            return os1Tr("그런 계정이 없습니다: \(value)", "No such account: \(value)")
        case .invalidLabel:
            return os1Tr("계정 이름은 1~\(BackendAccounts.labelLimit)자여야 하고 줄바꿈이나 제어문자를 쓸 수 없습니다.",
                         "An account name must be 1–\(BackendAccounts.labelLimit) characters, with no line breaks or control characters.")
        case .defaultAccountRemoval:
            return os1Tr("기본 로그인은 삭제할 수 없습니다. 로그아웃만 가능합니다.", "The default sign-in cannot be removed; it can only be signed out.")
        }
    }
}
