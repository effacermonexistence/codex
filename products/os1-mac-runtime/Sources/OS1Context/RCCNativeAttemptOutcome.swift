import Foundation

/// How `os1 rcc-execute` reports a native attempt that did not return a
/// finished, adopted candidate. Pure: the adapter supplies what it observed.
///
/// One failure is narrower than "dispatched": the Claude CLI started, but its
/// own stream proves the quota rejection came before any model or tool work
/// (`ExecutionStream.claudeQuotaRejectedBeforeExecution`), or a Codex turn
/// failed for a rate or usage limit (HTTP 429 included) with no agent
/// message, reasoning or tool work in its items or stream
/// (`CodexTurnRejection.rejectedBeforeExecution`). For a read-only
/// attempt whose workspace evidence holds (`workspaceEvidenceHolds`) nothing
/// could have happened, so the attempt is reported `not_dispatched` with side
/// effects `none` and the typed reason `provider_quota_rejected_before_execution`.
/// OpenClaw Core then treats it as a pre-dispatch failure and re-resolves the
/// node to the other quota pool. A write attempt (Part W, stage 5 fix round 1)
/// gets the same report only with the host's workspace attestation
/// (`writeRefusal`: its execution workspace's hash unchanged, or its staged
/// copy discarded unapplied); without it, it keeps the existing report
/// (effects uncertain): a write is never re-dispatched on a provider's word alone.
public enum RCCNativeAttemptOutcome {
    public static let providerQuotaRejectedBeforeExecution = RCCRuntimeContract.providerQuotaRejectedBeforeExecution
    /// Stage 6b (S6-10): the provider refused the dispatched model before any
    /// work (`ExecutionStream.claudeModelRefusedBeforeExecution`); reported
    /// exactly like a quota refusal before execution (`failure`).
    public static let nativeModelUnavailable = RCCRuntimeContract.nativeModelUnavailable
    public static let outcomeUncertain = "native_outcome_uncertain_preserved"
    public static let configurationUnavailable = "native_configuration_or_authorization_unavailable"
    /// A successfully observed provider catalog no longer admits the exact
    /// selected tuple. Never apply this label to old combined-error receipts.
    public static let verifiedConfigurationUnavailable = "native_configuration_unavailable"
    /// No backend was dispatched, but the failure does not establish model
    /// incompatibility. Credential, transport, authorization and ticket checks
    /// hold the chosen route rather than sending the task to another model.
    public static let preDispatchFailed = "native_pre_dispatch_failed"
    /// Historical opaque routing-server refusal before dispatch. Its HTTP400
    /// does not prove model incompatibility; current Core holds this legacy
    /// reason without changing candidates. The new adapter uses preDispatchFailed.
    public static let authorizationRefused = RCCRuntimeContract.nativeAuthorizationRefused
    /// Recorded beside a finished read-only attempt whose native stream
    /// reported a tool call of the model's own that broke down and was never
    /// recovered (`ExecutionStream.mainToolBreakdownsUnrecovered`).
    public static let nativeToolFailed = "native_tool_failed"
    /// Release 8a item I (S6-L37, stage 8): OS-1's own pin guard refused the
    /// dispatched Claude CLI row before any launch (`pinGuardRefusal`).
    public static let claudePinRefused = RCCRuntimeContract.nativeClaudePinRefused
    public static let readOnlyWorkspaceChanged = "read_only_workspace_changed_preserved"

    /// Existing bounded fingerprints can positively observe a delta, but
    /// equality is not a complete/global scan or attribution to this attempt.
    public static func workspaceFingerprintObservation(before: String?, after: String?) -> String {
        let empty = RCCRuntimeContract.digest(Data())
        func usable(_ value: String?) -> Bool {
            guard let value, value != empty else { return false }
            return value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
        }
        guard usable(before), usable(after) else { return "unknown_or_unreliable" }
        return before == after ? "bounded_fingerprint_equal_not_complete_proof" : "bounded_fingerprint_changed_attribution_unknown"
    }
    public static func readOnlyWorkspaceChange(scope: RCCRuntimeContract.Scope, before: String?, after: String?) -> Report? {
        guard scope == .readOnly,
              workspaceFingerprintObservation(before: before, after: after) == "bounded_fingerprint_changed_attribution_unknown" else { return nil }
        return .init(status: .effectsUncertain, dispatchStage: .dispatched, sideEffects: .confirmed,
                     error: readOnlyWorkspaceChanged)
    }

    public struct Report: Equatable, Sendable {
        public var status: RCCRuntimeContract.ExecutionStatus
        public var dispatchStage: RCCRuntimeContract.DispatchStage
        public var sideEffects: RCCRuntimeContract.SideEffects
        public var error: String
        public init(status: RCCRuntimeContract.ExecutionStatus, dispatchStage: RCCRuntimeContract.DispatchStage,
                    sideEffects: RCCRuntimeContract.SideEffects, error: String) {
            self.status = status; self.dispatchStage = dispatchStage; self.sideEffects = sideEffects; self.error = error
        }
    }

    /// - knownFinishedCandidate: the rejected execution still has a verified,
    ///   finished native answer (a post-check refusal, never relabelled).
    /// - dispatched: the backend's dispatch callback fired.
    /// - quotaRejectedBeforeExecution: a classified quota failure whose stream
    ///   proves no model or tool work ran before the rejection.
    /// - workspaceUnchanged: the workspace part of the no-effect proof holds
    ///   for this attempt (`workspaceEvidenceHolds`; false when not observed).
    /// - authorizationRefused: legacy routing-server rejection before dispatch.
    ///   This preserves the historical wire label, not proof of a model-specific
    ///   cause or authority to choose another candidate. Current adapter/
    ///   Core classification holds opaque authentication/authorization failures.
    /// - writeRefusal: Part W, the workspace attestation of a write
    ///   (`writeRefusal(...)`); nil for a read-only attempt.
    /// - modelRefusedBeforeExecution: stage 6b (S6-10), the provider's own
    ///   stream proved it refused the dispatched model before any work; the
    ///   same evidence rules as the quota refusal (read-only with the
    ///   workspace part of the proof, a write only with `writeRefusal`), and
    ///   the reason `native_model_unavailable`.
    public static func failure(knownFinishedCandidate: Bool, dispatched: Bool, scope: RCCRuntimeContract.Scope,
                               quotaRejectedBeforeExecution: Bool, workspaceUnchanged: Bool,
                               authorizationRefused: Bool = false,
                               writeRefusal: RCCRuntimeContract.WriteRefusal? = nil,
                               modelRefusedBeforeExecution: Bool = false) -> Report {
        if quotaRejectedBeforeExecution, !knownFinishedCandidate, scope == .readOnly, workspaceUnchanged {
            return .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none,
                         error: providerQuotaRejectedBeforeExecution)
        }
        if quotaRejectedBeforeExecution, !knownFinishedCandidate, scope == .workspaceWrite, writeRefusal != nil {
            return .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none,
                         error: providerQuotaRejectedBeforeExecution)
        }
        if modelRefusedBeforeExecution, !knownFinishedCandidate, scope == .readOnly, workspaceUnchanged {
            return .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: nativeModelUnavailable)
        }
        if modelRefusedBeforeExecution, !knownFinishedCandidate, scope == .workspaceWrite, writeRefusal != nil {
            return .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none, error: nativeModelUnavailable)
        }
        if authorizationRefused, !dispatched, !knownFinishedCandidate {
            return .init(status: .failed, dispatchStage: .notDispatched, sideEffects: .none,
                         error: Self.authorizationRefused)
        }
        let uncertainWrite = dispatched && scope == .workspaceWrite
        return .init(status: knownFinishedCandidate ? .succeeded : uncertainWrite ? .effectsUncertain : .failed,
                     dispatchStage: dispatched ? .dispatched : .notDispatched,
                     sideEffects: uncertainWrite ? .possible : .none,
                     error: dispatched ? outcomeUncertain : configurationUnavailable)
    }

    /// Release 8a item I: whether a failed attempt's report is the pin guard's
    /// refusal inside `execute()`: the guard refused (`pinGuardRefused`),
    /// nothing was dispatched, no finished candidate exists, and the report
    /// would otherwise be the opaque `native_pre_dispatch_failed`. Read-only
    /// attempts only: a writer refused there has already been prepared (source
    /// lease, stage) and keeps today's hold. Ordinary attempts only
    /// (`ordinaryAttempt`: no continuation, no quality correction): those keep
    /// today's record and hold.
    public static func pinGuardRefusal(_ report: Report, pinGuardRefused: Bool, provider: String, dispatched: Bool,
                                       knownFinishedCandidate: Bool, scope: RCCRuntimeContract.Scope,
                                       ordinaryAttempt: Bool) -> Bool {
        pinGuardRefused && ordinaryAttempt && provider == "claude" && !dispatched && !knownFinishedCandidate &&
            scope == .readOnly && report.error == preDispatchFailed && report.status == .failed &&
            report.dispatchStage == .notDispatched && report.sideEffects == .none
    }

    /// Whether the adapter may attest that the native turn ENDED
    /// (`ExecutionRecord.nativeTurnTerminated`), which lets OpenClaw Core
    /// release a settled read-only attempt's quota-pool lease: nothing was
    /// dispatched, or the transport itself proved it (OS-1 closed the
    /// provider process it owned, the Codex app-server writer or the Claude
    /// CLI; or Codex Desktop reported a terminal status for the turn). A
    /// returned record alone proves nothing about a turn still running
    /// elsewhere: a Codex Desktop turn whose observation failed, or whose
    /// interrupt was only best effort, keeps its pool (shared pool peak 1).
    public static func turnTerminated(dispatched: Bool, transportAttested: Bool) -> Bool {
        !dispatched || transportAttested
    }

    /// 8i H3: the owned-writer attestation of an interrupted attempt's record
    /// (`ExecutionRecord.nativeWriterOwned`): true only when the attempt was
    /// dispatched on a Codex app-server row, the record attests the turn
    /// ended, the Codex transport itself reported that the turn ran in its
    /// OWN app-server writer and that it observed that process gone after
    /// closing it (`ownedWriterExitObserved`), and no staged-writer
    /// transaction is in play (a held clone is settled by its own stage).
    /// Otherwise nil, so the key is omitted: never false. OpenClaw Core
    /// grants an owner-cancelled write's settlement (pool and folder) only
    /// with it, for a fresh and a resumed thread alike.
    public static func writerOwned(dispatched: Bool, codexAppServerRow: Bool, turnTerminated: Bool,
                                   ownedWriterExitObserved: Bool, stagedTransaction: Bool) -> Bool? {
        dispatched && codexAppServerRow && turnTerminated && ownedWriterExitObserved && !stagedTransaction ? true : nil
    }

    /// 8j J1: the `ownedWriterExitObserved` input of `writerOwned`, from its
    /// two sources. `interruptedAttested`: an interrupted turn's rejection
    /// (`RejectedProviderExecution.nativeWriterOwned`, 8i H3), in any scope,
    /// unchanged. `returnedAttested`: the Codex SUCCESS path's own close of
    /// its app-server writer after the turn COMPLETED
    /// (`ProviderExecution.nativeWriterOwned`), carried by a returned
    /// execution or by a rejection built from one; it counts only for a
    /// workspace-write row (`workspaceWrite`), so a read-only answer's record
    /// never gains the key. A stop pressed in the last second of a write turn
    /// then still settles: the finished (or post-processed failed) record
    /// carries the attestation.
    public static func ownedWriterExitObserved(interruptedAttested: Bool, returnedAttested: Bool,
                                               workspaceWrite: Bool) -> Bool {
        interruptedAttested || (returnedAttested && workspaceWrite)
    }

    /// The typed error a FINISHED attempt carries beside its answer when a
    /// tool call of the model's own broke down and was never recovered
    /// (`ExecutionStream.mainToolBreakdownsUnrecovered`: declined, or a
    /// non-command tool error, with no later successful call):
    /// `native_tool_failed` for a verified read-only attempt, else nil. An
    /// ordinary failed command (`rg` with no match, a test that fails, a
    /// missing file) is exploration, never this error: escalating it would
    /// pay for the cheaper attempt AND the reference. The answer is still
    /// delivered as is on any route; OpenClaw Core reads the error as a REVAS
    /// failure signal only for a read-only node bound below its reference
    /// tier, which then re-runs once at the reference. A write keeps its own
    /// report (writes are never escalated); an attempt that did not finish
    /// already reports its failure.
    public static func toolFailureError(verified: Bool, scope: RCCRuntimeContract.Scope,
                                        unrecoveredBreakdowns: Int) -> String? {
        verified && scope == .readOnly && unrecoveredBreakdowns > 0 ? nativeToolFailed : nil
    }

    /// Whether a finished attempt ran in a fresh native session BESIDE the
    /// conversation's own thread of its provider: Core did not resume that
    /// thread (`native_resume_session_id` null) although the host supplied one.
    /// That is a REVAS-routed cheaper attempt whose answer may still be
    /// discarded (so it never writes into the owner's thread), or one part of
    /// a multi-part plan. Its session must not replace the conversation's
    /// thread: the next turn resumes the thread that holds the whole
    /// conversation, not a one-turn side session. A chat lane is already
    /// never the conversation's agent session.
    public static func nativeSessionDetached(resumedSessionID: String?, conversationSessionID: String?,
                                             chatLane: Bool) -> Bool {
        resumedSessionID == nil && conversationSessionID != nil && !chatLane
    }

    /// Whether the workspace part of the no-effect proof is about THIS
    /// attempt. An isolated workspace (the chat lane's private answer
    /// workspace) belongs to the attempt alone: its hash must be unchanged
    /// (and observed). The shared workspace does not: Core runs a read-only
    /// node beside a writer of the same workspace (another node or another
    /// task), so a whole-workspace hash taken around this attempt also sees
    /// that writer's edits and proves nothing about this attempt. There the
    /// proof is the stream attestation (no model or tool work, zero usage)
    /// under the read-only permission profile, which `failure` requires.
    public static func workspaceEvidenceHolds(isolatedWorkspace: Bool, before: String?, after: String?) -> Bool {
        !isolatedWorkspace || (before != nil && before == after)
    }

    /// Part W (stage 5 fix round 1, the owner's ranked fallback for writes):
    /// the host's attestation that a workspace_write attempt the provider
    /// refused before any model or tool work (its own stream's proof) left
    /// the workspace unchanged, or nil (the attempt keeps the
    /// effects-uncertain report). With a staged writer: only its stage,
    /// discarded unapplied (`stagedDiscarded`: the transaction settled
    /// `discarded`, which proves the original unchanged). Otherwise: the
    /// execution workspace's hash after equals its hash before. That a
    /// concurrent writer could not have changed it is Core's own check (its
    /// write claims), so a refusal with this attestation may still stay
    /// effects uncertain there. A finished candidate is never relabelled.
    public static func writeRefusal(scope: RCCRuntimeContract.Scope, quotaRejectedBeforeExecution: Bool,
                                    knownFinishedCandidate: Bool, staged: Bool, stagedDiscarded: Bool,
                                    before: String?, after: String?) -> RCCRuntimeContract.WriteRefusal? {
        // The empty digest is a failed observation (workspaceHash), never evidence.
        guard scope == .workspaceWrite, quotaRejectedBeforeExecution, !knownFinishedCandidate,
              let before, RCCRuntimeContract.isHash(before), before != RCCRuntimeContract.digest(Data()),
              after == before else { return nil }
        if staged {
            return stagedDiscarded ? .init(basis: .stagedCopyDiscarded, workspaceBeforeSHA256: before, workspaceAfterSHA256: before) : nil
        }
        return .init(basis: .workspaceUnchanged, workspaceBeforeSHA256: before, workspaceAfterSHA256: before)
    }

    /// The Claude cooldown a classified quota failure leaves for the next
    /// catalog, mirroring the legacy runner: a CLI sentence that names the
    /// dispatched family cools only that family; unknown or mixed evidence
    /// cools the account. nil for any other provider or failure.
    public static func claudeBackoffScope(provider: String, quotaExhausted: Bool,
                                          scope: ClaudeQuotaScope?) -> ClaudeQuotaScope? {
        provider == "claude" && quotaExhausted ? (scope ?? .account) : nil
    }

    /// Writes that cooldown receipt. `directory` is injectable for fixtures;
    /// the default is the same directory `ModelAvailability` reads.
    /// Fix F2: an account-wide limit sentence that states its reset (a weekly
    /// limit "· resets Nov 22 at 4pm (America/Los_Angeles)") backs off only the
    /// refused model's quota group on the refused account, until that reset
    /// (cleared earlier by a verified successful run of that group there); the
    /// pool-level decision stays with the live usage reading. Without a usable
    /// stated reset, or without the account or model, the pre-3c 300 s
    /// account-wide receipt.
    /// Stage 5: `activeID` (set while several Claude accounts dispatch)
    /// keys the per-model and account-wide receipts by `account`.
    public static func recordClaudeBackoff(_ scope: ClaudeQuotaScope,
                                           directory: URL = ClaudeQuotaBackoff.defaultDirectory,
                                           now: Date = Date(), resetsAt: Date? = nil,
                                           account: String? = nil, model: String? = nil, activeID: String? = nil) throws {
        switch scope {
        case .model(let family):
            if let activeID, let account {
                try ClaudeQuotaBackoff.record(model: family, account: account, activeID: activeID, directory: directory, now: now)
            } else { try ClaudeQuotaBackoff.record(model: family, directory: directory, now: now) }
        case .account:
            if let reset = ClaudeQuotaBackoff.usableReset(resetsAt, now: now), let account, let model,
               ClaudeQuotaBackoff.groupURL(group: ClaudeQuotaBackoff.quotaGroup(model: model), account: account, directory: directory) != nil {
                try ClaudeQuotaBackoff.record(group: ClaudeQuotaBackoff.quotaGroup(model: model), account: account, resetsAt: reset,
                                              directory: directory, now: now)
            } else if let activeID, let account {
                try ClaudeQuotaBackoff.record(account: account, activeID: activeID, directory: directory, now: now)
            } else {
                try ClaudeQuotaBackoff.record(at: directory.appendingPathComponent(ClaudeQuotaBackoff.defaultURL.lastPathComponent), now: now)
            }
        }
    }

    /// The Codex model a classified rate-limit or usage-limit rejection
    /// (`CodexTurnRejection.limitClass`, reported as `quotaExhausted`) cools
    /// for the next catalog: always the dispatched model, never the account
    /// (the native rate-limit snapshot already covers an exhausted account).
    /// nil for any other provider or failure.
    public static func codexBackoffModel(provider: String, quotaExhausted: Bool, model: String) -> String? {
        provider == "codex" && quotaExhausted && CodexQuotaBackoff.validModel(model) ? model : nil
    }

    /// Writes that Codex cooldown (`CodexQuotaBackoff`, bounded by the
    /// provider's retry hint and ten minutes).
    public static func recordCodexBackoff(model: String, retryAfter: TimeInterval?,
                                          directory: URL = CodexQuotaBackoff.defaultDirectory,
                                          now: Date = Date()) throws {
        try CodexQuotaBackoff.record(model: model, retryAfter: retryAfter, directory: directory, now: now)
    }

    /// The cause of an interrupted native execution, safe to persist in its
    /// receipt's native summary: the error class (letters, digits and
    /// `._()-:` only, at most 96) and a short message with every path
    /// replaced by `<path>` and credentials masked (`NativeStepLabel.redact`,
    /// at most 160 characters). Never the raw error text.
    public static func failureCause(kind: String, message: String) -> String {
        // ASCII ranges, not a spelled-out alphabet literal: the release
        // artifact scanner rejects a 62-character alphabet constant as a
        // high-entropy token (the build 275 and build 379 release gates).
        func allowed(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) ||
                "._()-:".unicodeScalars.contains(scalar)
        }
        var safeKind = String(String.UnicodeScalarView(kind.unicodeScalars.filter(allowed).prefix(96)))
        if safeKind.isEmpty { safeKind = "unknown" }
        guard let text = NativeStepLabel.redact(pathsRemoved(message)), !text.isEmpty else { return safeKind }
        return safeKind + ": " + text
    }

    /// Absolute and home-relative paths (and file URLs) become `<path>`; a
    /// web URL keeps its host (NativeStepLabel drops its credentials, query
    /// and fragment).
    static func pathsRemoved(_ text: String) -> String {
        guard let expression = try? NSRegularExpression(
            pattern: #"file://[^\s'"<>()\[\]{},;]*|(?<![\w:/.~-])(?:~/|/)[^\s'"<>()\[\]{},;]*"#, options: [.caseInsensitive])
        else { return "" }
        return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                   withTemplate: "<path>")
    }
}
