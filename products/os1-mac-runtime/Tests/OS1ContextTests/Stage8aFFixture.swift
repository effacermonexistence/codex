import Foundation
import OS1Context

/// Release 8a item F (PR2-11, LEAD-DECISIONS-6 line 515): while the Claude
/// pins do not verify, the accounts panel's first line names the pins (failed,
/// or still being verified: S6-L52) instead of an unchecked "Installed". The
/// row carries `pinsPending`; no new `BackendSetupState` case (earlier builds
/// decode the snapshot as before).
func runStage8aInstallLine(_ check: (Bool, String) throws -> Void) throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let failed = BackendSetup.pinsUnverified(accountID: "claude.default", checkedAt: now, detail: "claude pin 2.1.290: file missing")
    let pending = BackendSetup.pinsUnverified(accountID: "claude.default", checkedAt: now, detail: "verification in progress", pending: true)

    // ---- F-1: the install line of each kind of row.
    try check(failed.installLine == .pinsUnverified && failed.pinsPending == false && failed.executablePath == nil && failed.state == .unverified &&
              failed.detail == "claude pin 2.1.290: file missing" && failed.provider == "claude",
              "F-1: failed pins are the pins line, in the existing 'unverified' state, with no executable: \(failed.installLine)")
    try check(pending.installLine == .pinsVerifying && pending.pinsPending == true && pending.executablePath == nil && pending.state == .unverified,
              "F-1: a verification with no result yet is 'still running', never the failed-pins line (S6-L52): \(pending.installLine)")
    func parsed(_ provider: String, _ stdout: String, exit: Int32 = 0) -> BackendSetupProvider {
        BackendSetup.parseStatus(provider: provider, executablePath: "/fixture/" + provider, accountID: provider + ".default", exitCode: exit,
                                 stdout: Data(stdout.utf8), stderr: Data(), checkedAt: now)
    }
    let signedIn = parsed("claude", #"{"loggedIn":true,"email":"owner@example.test","authMethod":"claude.ai"}"#)
    let signedOut = parsed("claude", #"{"loggedIn":false}"#, exit: 1)
    let unfinished = parsed("claude", "no json")
    let codex = parsed("codex", "Logged in using ChatGPT")
    let missing = BackendSetupProvider(provider: "claude", executablePath: nil, state: .missing, checkedAt: now, accountID: "claude.default",
                                       detail: "The native executable was not found.")
    try check(signedIn.state == .signedIn && signedOut.state == .signedOut && unfinished.state == .unverified && codex.state == .signedIn &&
              [signedIn, signedOut, unfinished, codex].allSatisfy { $0.installLine == .installed && $0.pinsPending == nil },
              "F-1: a row with an executable is 'Installed' whatever its sign-in state (a check that did not finish too)")
    try check(missing.installLine == .notInstalled && missing.pinsPending == nil,
              "F-1: without pins a missing executable keeps the unchecked 'Installed' and 'Installation needed'")
    let changed = BackendSetupProvider(provider: "claude", executablePath: failed.executablePath, state: .unverified, checkedAt: now,
                                       accountID: "claude.other", detail: "The selected account changed during the check. Refresh to verify it.",
                                       pinsPending: failed.pinsPending)
    try check(changed.installLine == .pinsUnverified, "F-1: the account-changed record of a pins row keeps the pins line (the pins are global)")
    // Review F-G-H-1: each line's own words and icon, which the panel shows (F-3): a verification with no result yet
    // reads as still running with a clock, a recorded failure as not verified with a warning, in both languages.
    let words: [(BackendSetupInstallLine, String, String, String)] = [
        (.installed, "설치", "Installed", "checkmark.circle.fill"), (.notInstalled, "설치", "Installed", "circle"),
        (.pinsVerifying, "Claude CLI 고정본(pin) 검증 진행 중", "Claude CLI pin verification still running", "clock"),
        (.pinsUnverified, "Claude CLI 고정본(pin) 검증되지 않음", "Claude CLI pins not verified", "exclamationmark.triangle")]
    for (line, korean, english, image) in words {
        try check(line.label.korean == korean && line.label.english == english && line.systemImage == image,
                  "F-1: the \(line) line reads '\(english)' / '\(korean)' with \(image): \(line.label), \(line.systemImage)")
    }

    // ---- F-2: the wire. Only a pins row carries the key; earlier builds' rows and readers are unaffected.
    func object(_ row: BackendSetupProvider) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any] ?? [:]
    }
    let decoder = JSONDecoder()
    try check(try decoder.decode(BackendSetupProvider.self, from: JSONEncoder().encode(failed)) == failed &&
              decoder.decode(BackendSetupProvider.self, from: JSONEncoder().encode(pending)) == pending &&
              (object(failed)["pinsPending"] as? Bool) == false && (object(pending)["pinsPending"] as? Bool) == true,
              "F-2: a pins row round-trips with pinsPending")
    try check(try [signedIn, signedOut, unfinished, codex, missing].allSatisfy { try object($0)["pinsPending"] == nil } &&
              Set(object(missing).keys) == ["provider", "state", "checkedAt", "accountID", "detail", "installURL"],
              "F-2: every other row's JSON has no pinsPending key (byte for byte the earlier builds' rows)")
    // A row as 02348dfc writes it (no key): the pins row of that build reads as an unchecked "Installed", as before.
    let earlierJSON = #"{"provider":"claude","state":"unverified","checkedAt":0,"accountID":"claude.default","detail":"earlier detail","installURL":"https://code.claude.com/docs/en/setup"}"#
    let earlier = try decoder.decode(BackendSetupProvider.self, from: Data(earlierJSON.utf8))
    try check(earlier.pinsPending == nil && earlier.installLine == .notInstalled && earlier.state == .unverified && earlier.detail == "earlier detail",
              "F-2: a row an earlier build wrote decodes without the key (its line as before)")
    // The 02348dfc reader's shape: the 8a pins row decodes, the unknown key ignored.
    struct EarlierRow: Codable, Equatable {
        let provider: String, executablePath: String?, state: BackendSetupState, checkedAt: Date, accountID: String
        let signedInAs: String?, authMethod: String?, detail: String?, installURL: String
    }
    let read = try decoder.decode(EarlierRow.self, from: JSONEncoder().encode(pending))
    try check(read.state == .unverified && read.executablePath == nil && read.detail == pending.detail && read.accountID == pending.accountID,
              "F-2: an earlier build decodes the 8a pins row (the new key is ignored; no new state)")
    // Exhaustive on purpose: a new case (whose raw value an earlier build could not decode, losing the whole
    // snapshot) stops this file from compiling.
    func earlierName(_ state: BackendSetupState) -> String {
        switch state { case .missing: return "missing"; case .signedIn: return "signedIn"; case .signedOut: return "signedOut"; case .unverified: return "unverified" }
    }
    try check([failed, pending].allSatisfy { earlierName($0.state) == "unverified" && $0.state.rawValue == "unverified" },
              "F-2: the pins row uses the existing 'unverified' state (no new setup state)")
    // The snapshot as the CLI prints it and the App reads it (ISO 8601 dates).
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let isoDecoder = JSONDecoder(); isoDecoder.dateDecodingStrategy = .iso8601
    let snapshot = BackendSetupSnapshot(book: BackendAccounts.normalized(BackendAccountBook()), providers: [codex, pending], checkedAt: now)
    let decoded = try isoDecoder.decode(BackendSetupSnapshot.self, from: encoder.encode(snapshot))
    try check(decoded.providers.map(\.installLine) == [.installed, .pinsVerifying] && decoded == snapshot,
              "F-2: the discover snapshot carries the pins line to the App")

    // ---- F-3: the panel, the setup probe and the account-changed record (each needs the App or real probes: a source check).
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    func source(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
    let panel = try source("Sources/OS1App/BackendAccountsPanel.swift"), accounts = try source("Sources/OS1/BackendAccountCommands.swift")
    try check(panel.contains("let line = connection?.installLine ?? .notInstalled\n") &&
              panel.contains(#"Label(os1Tr(line.label.korean, line.label.english), systemImage: line.systemImage)"#) &&
              panel.contains(#".accessibilityIdentifier("os1.setup.\(provider).install")"#) &&
              !panel.contains("Claude CLI 고정본(pin)") && !panel.contains("Claude CLI pin") &&
              !panel.contains(#"connection?.executablePath != nil ? "checkmark.circle.fill" : "circle""#),
              "F-3: the panel's first line shows the row's install line with that line's own words and icon (F-1), none of its own")
    try check(panel.contains(#"state == .missing ? os1Tr("설치 필요", "Installation needed") : os1Tr("상태 미확인", "Status unconfirmed"),"#) &&
              panel.contains(#".accessibilityIdentifier("os1.setup.\(provider).detail")"#),
              "F-3: the sign-in line and the orange detail are unchanged")
    let probe = accounts.components(separatedBy: "static func setupProbe(provider: String, home: URL, isDefault: Bool,").dropFirst().first?
        .components(separatedBy: "static func probe(provider: String").first ?? ""
    try check(probe.contains("return BackendSetup.pinsUnverified(accountID: accountID, checkedAt: checkedAt, detail: problem,\n" +
                             "                                                   pending: resolution.verificationPending)") &&
              probe.components(separatedBy: "BackendSetup.pinsUnverified(").count == 2,
              "F-3: the setup probe passes whether the verification is pending, from its one resolution")
    try check(accounts.contains("detail: \"The selected account changed during the check. Refresh to verify it.\",\n" +
                                "                pinsPending: checked.pinsPending)"),
              "F-3: the account-changed record keeps the pins line")
}
