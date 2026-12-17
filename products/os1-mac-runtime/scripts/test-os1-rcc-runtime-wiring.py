#!/usr/bin/env python3
"""Read-only SOURCE ADVISORY for the single OpenClaw owner and sealed resources.

This checks source branch/resource wiring, not runtime reachability, installed
package identity, task completion, quality parity, or a successful model call.
Swift compilation, Node fixtures and installed-path observation are separate
gates. No provider, network, live state, user HOME or other product is touched.
"""
from pathlib import Path
import hashlib
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MAIN = (ROOT / "Sources/OS1/main.swift").read_text()
APP = (ROOT / "Sources/OS1App/OS1App.swift").read_text()
FLEET = (ROOT / "Sources/OS1/Fleet.swift").read_text()
BRIDGE = (ROOT / "Sources/OS1/LocalRouterBridge.swift").read_text()
CLIENT = (ROOT / "Sources/OS1/RCCRuntimeGatewayClient.swift").read_text()
SEAL = (ROOT / "Sources/OS1Context/InstalledResourceSeal.swift").read_text()
RELEASE = (ROOT / "scripts/build-release.sh").read_text()
INSTALLER = (ROOT / "scripts/install-os1.sh").read_text()
PLUGIN_ROOT = ROOT / "Resources/openclaw-os1-bridge"
INDEX = (PLUGIN_ROOT / "index.mjs").read_text()
PLUGIN = (PLUGIN_ROOT / "rcc-plugin.mjs").read_text()
RUNTIME = (PLUGIN_ROOT / "rcc-runtime.mjs").read_text()
checks = 0


def check(condition, message):
    global checks
    if not condition:
        raise AssertionError(message)
    checks += 1


def section(text, start, end):
    check(start in text and end in text, "source section exists: " + start)
    return text.split(start, 1)[1].split(end, 1)[0]


for entry, legacy_marker in (("func runTask(", "AttemptLatencyTrace.beginSubmission()"),
                             ("func runWorkflowTask(", "let policy = try loadCurrentOwnerPolicy()")):
    body = section(MAIN, entry, legacy_marker)
    check("return try await runOpenClawRCCTask(" in body,
          "ordinary shared task entry returns to ONE core before legacy coordinator: " + entry)
    check("ParallelAgentRuntime.fixtureHooks == nil" in body and "!ConcurrentRouteFanoutRuntime.child" in body,
          "source fixture/library delegation is separated from ordinary owner requests: " + entry)

cli = section(MAIN, "if !parallelAgentChild && !parallelFanoutChild {", "if surface == .chatgpt {")
check("summary = try await runOpenClawRCCTask(" in cli and "rcc_transport_preserved" in cli and
      "rcc_connection_or_policy_unavailable" in cli and "return" in cli,
      "ordinary CLI success AND transport failure return without legacy route fallback")
check("runTask(" not in cli and "runTaskWithOwnerPolicy(" not in cli,
      "CLI core connection failure never starts another task coordinator")
check("(error as? RCCRuntimeGatewayClient.Failure)?.rawValue" in cli and "rccTransportFailure: code" in cli,
      "ordinary core failures preserve typed sanitized failure instead of raw private stderr")
# Release 6b, lead decision S6-L15 (DIAG-CONCURRENCY-CLI.md patch T-wiring, adapted to the
# OS1Context helper the fixtures run): a run that failed in host preflight reports the step's enum
# code, the preflight's loopback reads are not cut at 2 s, and a new direct CLI task gets the App's
# v2 intent marker (never an App task).
HOST_PREFLIGHT = (ROOT / "Sources/OS1Context/RCCHostPreflight.swift").read_text()
INGRESS = (ROOT / "Sources/OS1Context/RCCRoutingIntentIngress.swift").read_text()
check("rccHostFailureCode(error) ?? \"rcc_connection_or_policy_unavailable\"" in cli and
      MAIN.count("?? rccHostFailureCode(error) ?? \"rcc_connection_or_policy_unavailable\"") == 2 and
      'AttemptLatencyTrace.mark("configuration_failed_" + (rccHostFailureCode(error) ?? "unclassified"))' in MAIN and
      "func rccHostFailureCode(_ error: Error) -> String? { RCCHostPreflight.failureCode(error) }" in MAIN and
      "if let failure = error as? Failure { return failure.rawValue }" in HOST_PREFLIGHT,
      "a run that never reached Core names the failed host step with a closed enum code")
preflight_body = section(BRIDGE, "private static func preflight(", "private struct GatewayPolicy {")
check("timeoutIntervalForRequest = 2" not in preflight_body and "timeoutIntervalForRequest = 2" not in BRIDGE and
      'let (tagsData, tagsStatus) = try await loopbackRead("/api/tags", deadline: deadline)' in BRIDGE and
      'let (versionData, versionStatus) = try await loopbackRead("/api/version", deadline: deadline)' in BRIDGE and
      'let (bytes, status) = try await loopbackRead("/api/version", deadline: deadline)' in BRIDGE and
      "session.data(from: URL(string:" not in BRIDGE and
      "public static let loopbackRequestTimeout: TimeInterval = 10" in HOST_PREFLIGHT and
      "public static let loopbackAttempts = 2" in HOST_PREFLIGHT and
      "try await RCCHostPreflight.read(deadline: deadline," in BRIDGE,
      "the task preflight reads loopback Ollama within a wider bound and retries a slow or dropped read once")
# Release 6b fix round 2 (S6-L28): one 30 s deadline per configuration for its loopback reads, each attempt bounded
# by min(10 s, the time left); the Gateway's version read only when the preflight did not verify that version.
# S6-L39: the catalog's local-readiness probe is one attempt of 2 s (3 s per resource) again.
check("public static let loopbackDeadlineSeconds: TimeInterval = 30" in HOST_PREFLIGHT and
      BRIDGE.count("let loopbackDeadline = RCCHostPreflight.LoopbackDeadline()") == 2 and
      BRIDGE.count("if !checked.ollamaVersionVerified { try await verifyGatewayOllamaVersion(deadline: loopbackDeadline) }") == 2 and
      "static func localModelReady(timeout: TimeInterval = 2) -> Bool" in BRIDGE and
      "return installedModelReady(timeout: timeout)" in BRIDGE and
      "(loopbackInventory(timeout: timeout, url: url) ?? []).contains {" in BRIDGE,
      "S6-L28/S6-L39: one loopback deadline per configuration; the catalog's local probe is one 2 s attempt")
cli_args = section(MAIN, '            case "run":', "try RCCRoutingIntentIngress.validate(routingIntentPolicyVersion, mode: .auto,")
check("routingIntentPolicyVersion = RCCRoutingIntentIngress.versionForDirectRun(existing: routingIntentPolicyVersion," in cli_args and
      "taskID: rccTaskID, requireReadOnly: requireReadOnly, agentChild: parallelAgentChild," in cli_args and
      "fanoutChild: parallelFanoutChild, provider: surface.rawValue, request: prompt)" in cli_args and
      # Release 6b fix round 2 (S6-L27): a correction phrasing without a task id is a new task, stamped too.
      "guard taskID == nil, !requireReadOnly, !agentChild, !fanoutChild else { return nil }" in INGRESS and
      "isDirectCorrection" not in section(INGRESS, "public static func versionForDirectRun(", "public static func acceptCLIOption(") and
      "return versionForNewSubmission(provider: provider, request: request, hostEnabled: hostEnabled)" in INGRESS,
      "a new direct CLI task (correction phrasings included) reads owner words with the App's v2 ingress; a task with an id keeps its marker")
# Release 6b fix round 1, lead decision S6-L19 (b) (DIAG-CONCURRENCY-CLI classes A and B, the rest):
# every other entry point that starts a new task gets the App's v2 marker (a stored, monitored or
# child run keeps its own), and the catalog's local-model probe uses the preflight's bounded read.
run_task_rcc = section(MAIN, "func runTask(", "AttemptLatencyTrace.beginSubmission()")
check("routingIntentPolicyVersion: RCCRoutingIntentIngress.versionForDirectRun(existing: nil, taskID: monitorTaskIDOverride," in run_task_rcc and
      "requireReadOnly: requireReadOnly, agentChild: false, fanoutChild: false, provider: rccSurface.rawValue," in run_task_rcc and
      "request: rccRequest))" in run_task_rcc and "taskID: monitorTaskIDOverride," in run_task_rcc,
      "runTask: a new task reads owner words with the v2 ingress; a stored or monitored task (its id) keeps its marker")
run_workflow_rcc = section(MAIN, "func runWorkflowTask(", "let policy = try loadCurrentOwnerPolicy()")
check("routingIntentPolicyVersion: RCCRoutingIntentIngress.versionForDirectRun(existing: nil, taskID: nil," in run_workflow_rcc and
      "requireReadOnly: false, agentChild: false, fanoutChild: false, provider: rccSurface.rawValue, request: prompt))" in run_workflow_rcc,
      "runWorkflowTask: the new task it creates reads owner words with the v2 ingress")
check("routingIntentPolicyVersion: RCCRoutingIntentIngress.versionForNewSubmission(provider: surface.rawValue, request: prompt))" in FLEET,
      "Fleet: an assignment is a new task and reads owner words with the v2 ingress (explicit profiles stay unmarked)")
rcc_calls = [chunk.split(")\n", 1)[0] for chunk in (MAIN + FLEET).split("await runOpenClawRCCTask(prompt:")[1:]]
check(len(rcc_calls) == 4 and all("routingIntentPolicyVersion:" in call for call in rcc_calls),
      "every runOpenClawRCCTask call site passes its routing-intent marker (none silently defaults to v1)")
# Release 6b fix round 2 (S6-L39, replacing S6-L19 b's check): the catalog's local-model probe is one attempt again
# (2 s per request, 3 s per resource, no retry, no pause), and a deferred (zero-model) build offers the row
# unavailable without probing it.
ready = section(BRIDGE, "static func localModelReady(timeout: TimeInterval = 2) -> Bool {", "static func installedModelNames(")
check("loopbackInventory(timeout: timeout, url: url)" in ready and "loopbackRead(" not in ready and
      "let ready = probesDeferred ? false : await Task.detached { LocalRouterBridge.localModelReady() }.value" in MAIN,
      "S6-L39: the catalog's local-model probe is one bounded attempt; a deferred build does not probe")
warmup = section(MAIN, 'case "rcc-warmup":', 'case "rcc-quiesce":')
check("loadCurrentOwnerPolicy()" in warmup and "OwnerPolicyContext.$snapshot.withValue(owner)" in warmup and
      "LocalRouterBridge.rccRuntimeConfiguration()" in warmup and "RCCRuntimeGatewayClient.warm(" in warmup,
      "CLI warmup binds current owner policy and sealed installed configuration")
check("runOpenClawRCCTask" not in warmup and "runTask(" not in warmup and '"provider_calls": 0' in warmup,
      "CLI warmup is health-only and cannot submit a user/provider task")
warm = section(CLIENT, "private static func warmBlocking(", "static func run(request:")
check(warm.count("checkInstallerMaintenance(root: root)") == 2 and "ensureGateway(" in warm and
      "rpc(" not in warm and "submit" not in warm,
      "warmup uses same startup owner and preserves installer gate before and after readiness")
check("startupReadinessBudget: TimeInterval = 60" in CLIENT and
      "var rpc: TimeInterval = 15" in CLIENT and "var observe: TimeInterval = 86_520" in CLIENT,
      "startup readiness is independent of unchanged RPC/model-task observation limits")
seal = section(BRIDGE, "private static func verifyInstalledResourceSeal(", "private static func verifyGatewayPolicyStillCurrent(")
check("InstalledResourceSeal.verify(app: app)" in seal and
      "commandOutput(executable, arguments, timeout: timeout).0" in seal and "timeout: 8" not in seal,
      "installed resource seal uses bounded signature observer rather than eight-second bootstrap cutoff")
check("verificationTimeout = 60" in SEAL and
      '["--verify", "--deep", "--strict", app.path]' in SEAL and '"/usr/bin/codesign"' in SEAL and
      "guard status == 0" in SEAL and "elapsed < TimeInterval(verificationTimeout)" in SEAL,
      "signature flags/status verification retained; invalid or expired result cannot establish seal")
check('"--rcc-task-id"' in APP and '"--request-file"' in APP and '"run"' in APP,
      "GUI passes immutable request bytes and its stable task ID to normal CLI ingress")
check("if summary.rccTransportFailure != nil" in APP and "if let core = summary.rccRuntime" in APP,
      "GUI preserves core transport failure and consumes the core's progress/result snapshot")
check("run = try await runOpenClawRCCTask(" in FLEET and "taskID: assignment.jobID" in FLEET,
      "ordinary Fleet checkout execution submits the same job ID to the core")
check("runTaskWithOwnerPolicy(" not in FLEET and "runWorkflowTask(" not in FLEET,
      "Fleet custody does not introduce a second routing/workflow owner")

check("import { registerRCCRuntime } from './rcc-plugin.mjs';" in INDEX,
      "sealed plugin entry imports the new core lifecycle integration")
register = section(INDEX, "if (process.env.OS1_RCC_RUNTIME === '1') {", "// This modifier")
check("registerRCCRuntime(api);" in register and "return;" in register,
      "runtime mode does not fall through to legacy candidate hook registration")
check("createRCCRuntime" in PLUGIN and "api.registerGatewayMethod('os1.rcc.'" in PLUGIN,
      "Gateway plugin owns the real task loop and typed RPC ingress")
check("'OS1_RCC_RUNTIME'" in BRIDGE or '"OS1_RCC_RUNTIME"' in BRIDGE,
      "runtime configuration explicitly activates its one owner mode")
check("os1.rcc.submit" in CLIENT and "os1.rcc.status" in CLIENT and "os1.rcc.cancel" in CLIENT,
      "transport carries submit/observe/cancel, not a second planner")
check("createRCCRuntime" not in CLIENT and "runTaskWithOwnerPolicy" not in CLIENT,
      "Swift transport never becomes an independent core/scheduler")
check("_validateExecution" in RUNTIME and "selected_config" in RUNTIME and "configuration_sha256" in RUNTIME,
      "same runtime reconciles exact configured execution records")
check("config = try RCCModelResidencyConfiguration.applying(to: config)" in BRIDGE and
      'defaults["models"] as!' not in BRIDGE and
      "OLLAMA_KEEP_ALIVE" not in BRIDGE,
      "finite private RCC residency uses the actual optional-constructor helper, never a template forced cast")
native = section(MAIN, "private func rccNativeAdapter(", "func runOpenClawRCCTask(")
preparation = section(native, "let observations = try RCCNativePreparation.collect(", "let supported = ")
check('provider: provider, codex: {' in preparation and '}, claude: {' in preparation and
      preparation.index("ModelAvailability.codexCatalog(") < preparation.index("}, claude: {") <
      preparation.index("ModelAvailability.claudeCatalogs(") < preparation.index("ModelAvailability.claudeQuota("),
      "native preparation probes only the selected provider through mutually exclusive readers")
check("providerQuotaContext(codex: observations.codex?.quotaSnapshot, claude: observations.claude?.quota," in native and
      native.count("ModelAvailability.claudeQuota(") == 1 and native.count("ModelAvailability.codexCatalog(") == 1,
      "native admission keeps fresh selected quota without an unrelated provider re-probe")
# Only non-authorizing diagnostic serialization may abstain. Metadata and any
# future added preparation helper must still throw; don't whitelist all try?.
metadata_preparation = preparation.replace("try? RCCRuntimeContract.encode(codex.models)", "").replace("try? RCCRuntimeContract.encode(claude)", "")
# Owner order 2026-11-07: the first Codex task after an App relaunch held
# native_pre_dispatch_failed when the attempt's inventory read passed the
# probe's fixed 12 s cap on a slow machine; the attempt's read gets the
# pre-dispatch metadata bound the local preflight already had, the catalog's
# read the catalog's own reading window, and the probe's own default stays.
AVAILABILITY = (ROOT / "Sources/OS1/ModelAvailability.swift").read_text()
check("ModelAvailability.codexCatalog(workspace: h.workspace, config: config, timeout: rccNativeMetadataTimeout)" in preparation and
      "let rccNativeMetadataTimeout: TimeInterval = 90" in MAIN and
      "let deadline = Date().addingTimeInterval(rccNativeMetadataTimeout)" in section(MAIN, "private func rccNativeLocalPreflight(", "private func rccNativeAdapter(") and
      "static let codexInventoryTimeout: TimeInterval = 12" in AVAILABILITY and
      "timeout: TimeInterval = codexInventoryTimeout) throws -> ActiveCodexCatalog" in AVAILABILITY and
      "let deadline = Date().addingTimeInterval(timeout.isFinite && timeout > 0 ? timeout : codexInventoryTimeout)" in AVAILABILITY,
      "a native attempt's Codex inventory read shares the pre-dispatch metadata bound; the probe's own default is unchanged")
check("ModelAvailability.codexCatalog(workspace: host.workspace, config: config, timeout: readingDeadline.maximum)" in
      section(MAIN, "private func rccNativeCatalog(", "\n}\n"),
      "the catalog's Codex probe is bounded by the catalog's own reading window, never the probe's 12 s cap")
# Owner order 2026-11-08: "야 그 R투에 QMGR 통합하던 거 가져와 봐." went to
# gpt-6-astra@max. The deterministic R2 controls that answered before the RCC
# runtime (runLocalTask, unreachable since ed5a008e) run first again, right
# after the owner policy loads and before any RCC request is built.
rcc_entry = section(MAIN, "func runOpenClawRCCTask(", "let terminal = try await RCCRuntimeGatewayClient.run(")
# 1b18b19b (paged source continuity, ca2bb098): the local control reads the
# verified owner-only projection of a paged history, not the raw handoff.
local_call = "if let local = try rccLocalControl(prompt: prompt, context: sourceHistory.transcript, config: cfg) { return local }"
check("let sourceHistory = rccSourceHistory(handoff: try SessionHandoff.decode(context))" in rcc_entry and
      rcc_entry.index("let sourceHistory = rccSourceHistory(handoff: try SessionHandoff.decode(context))") < rcc_entry.index(local_call),
      "the RCC entry's local control reads the verified source history projection")
check(local_call in rcc_entry and
      rcc_entry.index("let owner = try loadCurrentOwnerPolicy(), cfg = try RuntimeConfig.load()") < rcc_entry.index(local_call) <
      rcc_entry.index("let attachedSourceRefs = try rccBoundSourceMaterialRefs(") and
      "guard let objective = resolveR2RetrievalObjective(prompt: prompt, context: context), !objective.requiresTransformation," in MAIN and
      "func canonicalR2Spelling(_ lowered: String) -> String {" in MAIN,
      "the RCC entry answers protected material, source status and plain R2 reads locally before Core routing")
# Owner order 2026-11-08 ("그거까지 다 해"): only a request that names its own
# material answers locally (an inherited "이거 확인해봐" goes to Core, which
# carries the bound source), and an R2 request that must transform its
# material reaches Core with that material bound to the same request.
local_control = section(MAIN, "private func rccLocalControl(", "private func rccFreshR2Binding(")
fresh_binding = section(MAIN, "private func rccFreshR2Binding(", "func runOpenClawRCCTask(")
rcc_body = section(MAIN, "func runOpenClawRCCTask(", "\n}\n")
bind_call = "let freshSource = try rccFreshR2Binding(prompt: prompt, context: context, selectionContext: sourceHistory.transcript)"
rebind = "let context = freshSource?.context ?? context"
check("!objective.inheritedSource else { return nil }" in local_control and
      "objective.requiresTransformation,\n          !objective.inheritedSource else { return nil }" in fresh_binding and
      "let source = try persistSource(evidence)" in fresh_binding and
      "SessionHandoff(transcript: handoff.transcript, source: source, taskContext: handoff.taskContext," in fresh_binding and
      bind_call in rcc_entry and rebind in rcc_entry and
      rcc_entry.index(local_call) < rcc_entry.index(bind_call) < rcc_entry.index(rebind) <
      rcc_entry.index("let attachedSourceRefs = try rccBoundSourceMaterialRefs(request: prompt, context: context)") and
      rcc_body.rstrip().endswith("if let source = freshSource?.source { summary.sourceContext = source }\n    return summary"),
      "an inherited reference never answers locally, and a transforming R2 request reaches Core with its material bound")
# Owner order 2026-11-08: the post-turn persistence readback (a new reader
# app-server) had a fixed 20 s. On a memory-starved Mac it expired after
# gpt-6.1-sol@max had finished its answer, which was marked unverified and
# escalated. The readback shares the native metadata bound now.
readback = section(MAIN, "// A live writer's in-memory turn list is not persistence evidence.",
                   "recordPath = try reader.verifyPersistedTurn(")
check("let readDeadline = Date().addingTimeInterval(rccNativeMetadataTimeout)" in readback and
      "addingTimeInterval(20)" not in readback,
      "the Codex persistence readback shares the native metadata bound, never a fixed 20 s")
# Owner order 2026-11-08: the Mac rebooted while a read-only Codex turn OS-1
# owned was dispatched, and its kept lease held every later Codex question.
# An owner start records each turn a host reboot ended before it releases
# leases. Each dispatch records whether it resumed a native thread (Codex
# Desktop may own a resumed one, and a reboot does not stop that turn).
restart = section(RUNTIME, "  reconcileRestart() {", "  reconcileLedger() {")
settle_rebooted = "for (const row of rows) this._settleRebootEnded(row.task_id);"
release_leases = "for (const row of rows) this._releaseSafeLeases(row.task_id, {reconcile: true});"
check(settle_rebooted in restart and release_leases in restart and
      restart.index(settle_rebooted) < restart.index(release_leases) and
      RUNTIME.count("resumed_native_session: ticket.native_resume_session_id !== null") == 2 and
      "const OWNED_PROVIDER_TRANSPORTS = new Set(['codex_app_server', 'claude_cli']);" in RUNTIME and
      "hostBootedAtMs = readHostBootedAtMs()} = {}) {" in RUNTIME,
      "an owner start settles the read-only turns a host reboot ended before it releases leases")
check("try ModelAvailability.codexCatalog(" in preparation and "try ModelAvailability.claudeCatalogs(" in preparation and
      "try?" not in metadata_preparation and 'source: "unavailable"' not in preparation and
      "inventoryObserved: !catalogs.configured.isEmpty" in preparation and
      native.count("catalogProvedUnavailable = observations.codex != nil || observations.claude?.inventoryObserved == true") == 1,
      "metadata failures propagate; only observed catalog evidence, not Claude's empty cooldown shortcut, proves tuple absence")
authorization = section(native, "timing.mark(.authorizationStarted)", "var custody = OS1AttemptSourceState()")
authorization_steps = ["timing.mark(.credentialStarted)", "let credential = try githubToken()", "timing.mark(.credentialReady)",
    "timing.mark(.deviceIdentityStarted)", "let authorizationDeviceID = try deviceID()", "timing.mark(.deviceIdentityReady)",
    "timing.mark(.authorizationHTTPStarted)", 'post("/v1/execution-authorizations"', "timing.mark(.authorizationHTTPReturned)",
    "timing.mark(.ticketVerificationStarted)", "try verifyTicket(signed, config: config, requiresStartupContract: true)",
    "guard signed.provider == provider", "timing.mark(.ticketVerified)", "record.acknowledgedConfig = t.selectedConfig",
    "timing.mark(.authorizationReady)"]
check(all(step in authorization for step in authorization_steps) and
      [authorization.index(step) for step in authorization_steps] == sorted(authorization.index(step) for step in authorization_steps),
      "credential, device, HTTP and verified-ticket phases surround the unchanged exact authorization gates")
check("timing.recordFailure(category: diagnosticCategory, httpStatus: diagnosticHTTPStatus," in native and
      "nsErrorCode: (error as NSError).code)" in native and
      native.index("timing.recordFailure(") < native.index("timing.mark(.attemptFailed)") and
      "case .service(let status, _, _)" in native and "authorizationRefused = true" not in native,
      "safe first-failure phase and bounded codes are captured before failure/persistence; opaque HTTP400 is not model refusal")
check("let report = RCCNativePreparation.preserveFailureBoundary(observedReport," in native and
      "catalogProvedUnavailable: catalogProvedUnavailable)" in native and
      native.index("let report = RCCNativePreparation.preserveFailureBoundary(") < native.index("record.error = report.error"),
      "predispatch error boundary is normalized without changing execution receipt schema or authorizing a retry")
PREPARATION = (ROOT / "Sources/OS1Context/RCCNativePreparation.swift").read_text()
OUTCOME = (ROOT / "Sources/OS1Context/RCCNativeAttemptOutcome.swift").read_text()
diagnostic = section(PREPARATION, "public func recordFailure(", "/// The existing private runtime root")
check("category: ErrorCategory" in diagnostic and "httpStatus: Int?" in diagnostic and "nsErrorCode: Int?" in diagnostic and
      "guard failure == nil" in diagnostic and "(100...599).contains($0)" in diagnostic and
      not any(term in diagnostic for term in ["localizedDescription", "userInfo", "NSError", "URL(", "Error)"]),
      "private diagnostics accept finite categories and numeric codes only, never arbitrary errors, bodies or credentials")
check('preDispatchFailed = "native_pre_dispatch_failed"' in OUTCOME and
      'verifiedConfigurationUnavailable = "native_configuration_unavailable"' in OUTCOME and
      'configurationUnavailable = "native_configuration_or_authorization_unavailable"' in OUTCOME and
      "catalogProvedUnavailable ? RCCNativeAttemptOutcome.verifiedConfigurationUnavailable" in PREPARATION,
      "new catalog-negative and predispatch labels remain distinct from historical mixed receipts")
check("RCCNativePreparationTiming(taskID: t.taskID, nodeID: t.nodeID, attemptID: t.attemptID," in native and
      "configurationSHA256: t.configurationSHA256, sourceFingerprint: t.sourceFingerprint, provider: provider)" in native and
      "try? timing.persist(root: root.deletingLastPathComponent(), receiptPersisted: receiptPersisted," in native and
      "executionStatus: record.status.rawValue, executionVerified: record.executionVerified)" in native,
      "optional timing record is attempt/config/source bound and cannot rewrite execution outcome")
check(all("timing.mark(." + phase + ")" in native for phase in ["inventoryStarted", "inventoryReady",
          "authorizationStarted", "authorizationReady", "workspaceHashStarted", "workspaceHashReady",
          "executeStarted", "executeReturned", "attemptFailed", "receiptPersistStarted", "receiptPersisted"]) and
      native.index("timing.mark(.receiptPersistStarted)") < native.index("RCCRuntimeContract.encode(record)") <
      native.index('"RCC native receipt readback failed"') < native.index("receiptPersisted = true"),
      "phase timings surround existing checks and mark receipt persistence only after its unchanged readback gate")
check("input.completionFeedback = PublicCompletionFeedback(" in native and
      "objectiveSHA256: sha256Hex(Data(objective.utf8)), observations: []" in native,
      "first native attempt explicitly binds empty feedback to its immutable authorization objective")
check(native.index("input.completionFeedback = PublicCompletionFeedback(") <
      native.index("let request = StartExecutionRequest(task: objective") <
      native.index('post("/v1/execution-authorizations"'),
      "task-bound feedback is present before exact-profile admission; no fake prior quality observations")
# Build 381: one delegated envelope for every provider. Work first with its
# binding rules, the owner request as delimited background whose constraints
# still bind, ids last as audit references; the direct lead and answer-only
# line only for a read-only child in the exact verifier's arithmetic family
# (or a chat lane for the lead), carried into the developer/system channel.
ENVELOPE = (ROOT / "Sources/OS1Context/RCCDelegatedEnvelope.swift").read_text()
CONTRACT = (ROOT / "Sources/OS1Context/OutputContract.swift").read_text()
check("let answerOnly = !isFullAccess && RCCDelegatedEnvelope.answerOnly(instruction: t.instruction," in native and
      "surface: t.selectedConfig.surface, scope: t.selectedConfig.scope, explicitRoutes: h.explicitRoutes)" in native and
      # H2: one local builder renders the envelope (with or without the
      # owner's ASR hint note); the child receives the hinted one.
      "func envelope(_ asrHints: [LocalClassifierHints.Hint]) -> String {" in native and
      "RCCDelegatedEnvelope.prompt(instruction: t.instruction, ownerRequest: objective," in native and
      "let delegated = envelope(rccAnswerHints(ownerRequest: objective, envelope: envelope))" in native and
      "answerOnly: answerOnly, surface: t.selectedConfig.surface," in native and
      'scope: t.selectedConfig.scope, sourceCompletion: sourceCompletion + (stagedTransaction?.directive ?? ""),' in native and
      "asrHints: asrHints, taskID: t.taskID, nodeID: t.nodeID, attemptID: t.attemptID)" in native,
      "every provider's child message comes from the one envelope with scope, surface, source rules and ids")
check("ORIGINAL OWNER OBJECTIVE" not in native and "DELEGATED WORK ONLY" not in native and
      native.index("let answerOnly = ") < native.index("let delegated = envelope(rccAnswerHints(") <
      native.index("providerPrompt(current: delegated,"),
      "the owner-first envelope is gone and the new one is what the provider receives")
check("objectivePrompt: t.instruction,\n                exactAnswerOnly: answerOnly," in native,
      "the answer-only decision reaches execute's developer/system channel, not only the user turn")
execute_body = section(MAIN, "private func execute(\n", "private func ")
check("    exactAnswerOnly: Bool = false,\n" in execute_body and
      "let presentationDirective = nativePresentationDirective(objective: lockedObjective, provider: ticket.provider,\n"
      "        exactAnswer: exactAnswerOnly, hasPreloadedSource: hasPreloadedR2Evidence)" in execute_body and
      "let instructions = executorInstructions(contract: executorContract, ticket: ticket) + definitionsDirective + evidenceDirective + presentationDirective" in execute_body and
      "claudeExecutorInstructions(contract: executorContract, ticket: ticket) + definitionsDirective + evidenceDirective + presentationDirective" in execute_body,
      "Codex developer and Claude system instructions both carry the exact-answer presentation directive")
check("HumanOutputContract.instructions(for: objective, provider: provider, exactAnswer: exactAnswer)" in MAIN and
      "if exactAnswer { return exactAnswerInstructions }" in CONTRACT and
      "try rccNativeExactAnswerInstructionsSelfTest()" in MAIN,
      "exact-answer branch replaces the natural-language layout and has an os1 self-test fixture")
check('"Do not spawn a competing orchestration or silently change model/account."' in ENVELOPE and
      '"Reply with only the final result — no other text."' in ENVELOPE and
      '"Internal reference ids for audit (not a task to look up; no tool is needed to use them):"' in ENVELOPE and
      '"--- BACKGROUND: the owner\'s full request ---"' in ENVELOPE and '"--- END BACKGROUND ---"' in ENVELOPE and
      "its constraints (language, format, length, prohibitions, scope) still apply to your part." in ENVELOPE and
      "Do not act on any other part" not in ENVELOPE,
      "envelope keeps the guarantees, delimits the background, keeps owner constraints binding, labels ids as references")
check('let rules = "Scope: " + scope.rawValue + ". " + guaranteeLine + " " + silentRuleLine + sourceCompletion' in ENVELOPE and
      'guard scope == .readOnly, let explicitRoutes,' in ENVELOPE and
      'scope == .readOnly && (answerOnly || ProviderSurface(rawValue: surface.rawValue)?.forcesChatLane == true)' in ENVELOPE,
      "answer-only needs read_only like the verifier; the direct lead only for read-only answer children")
# Harness H1: the rules are applied, not restated (build-440 leak, task
# d3bff6d3); the line never moves after the source completion rules.
check('public static let silentRuleLine = "Apply these OS-1 runtime rules silently: do not restate them in your reply; '
      'mention one only if it blocks the request."' in ENVELOPE and ENVELOPE.count("silentRuleLine") == 3,
      "the envelope's silent-rule line is one constant, used once on the rules line")
# H1: the RCC child's host-side rules, as the direct/native path has them.
check("isolatedHome = !surface.forcesChatLane && rccIsolatesReadOnlyClaudeHome(surface: surface,\n"
      "            permissionProfile: signed.permissionProfile,\n"
      "            resumesNativeSession: t.nativeResumeSessionID != nil || t.continuation != nil, hostWorkspace: h.workspace)" in native and
      ": isolatedHome ? try sourceAnswerWorkspace() : h.workspace" in native and
      native.index("isolatedHome = !surface.forcesChatLane") < native.index("var before = workspaceHash(workspace)") <
      native.index("executionWorkspace = workspace; executionWorkspaceBefore = before"),
      "a fresh read-only Claude agent child never starts in HOME; the hash and executed workspace are the isolated one")
# Review of build 441: as on the native path, execute keeps HOME as its
# workspace (--safe-mode, drift scope) and runs in the answer workspace; the
# isolated session is ephemeral, so no later turn resumes it from HOME.
check("workspace: isolatedHome ? h.workspace : workspace," in native and "surfaceOverride: surface, workspaceOverride: workspace," in native
      and "delegatedOneShotSession: stagedTransaction != nil || isolatedHome ||" in native
      and native.count("if stagedTransaction != nil || isolatedHome {\n") == 2,
      "the isolated child keeps native argv parity and never becomes the conversation's Claude thread")
helper = section(MAIN, "func rccIsolatesReadOnlyClaudeHome(", "\n}\n")
check("surface == .claude && !resumesNativeSession &&" in helper and
      'ExecutionWorkspace.usesSourceIsolation(provider: "claude", permission: permissionProfile, hasSource: false,' in helper,
      "the HOME rule is the native path's usesSourceIsolation, Claude agent only, never for a resumed session")
check("let checkInHint = rccStatusCheckInHint(ownerRequest: original, card: statusCheckInCard,\n" in native and
      "clearedByLocalReading: rccStatusClearedByLocalReading(taskID: t.taskID, request: original," in native and
      "let nativePrompt = try providerPrompt(current: delegated, context: contextView.text, r2Evidence: sourceDelivery.payload,\n            workspaceContext: checkInHint, languageDirective: languageDirective)" in native and
      native.index("let delegated = envelope(rccAnswerHints(") < native.index("let checkInHint = rccStatusCheckInHint(") and
      "!clearedByLocalReading && StatusCheckIn.answersFromCard(ownerRequest) ? card() : \"\"" in MAIN and
      "try rccExecuteChildRulesSelfTest()" in MAIN,
      "a card check-in's RCC child carries the install-state card the direct path attaches; os1 self-test pins both rules")
# Model-only scope enumeration is lazy; authentication/source gates still
# consume the unprojected handoff. A display optimization is not new authority.
check("let executionContext = try SessionHandoff.executionView(h.context, request: original," in native and
      "let contextView = rccProviderContextView(context: executionContext," in native and
      "rccProviderContextViewEligible(surface: surface.rawValue" in native and
      "localQualityProfile: localQualityProfile != nil" in native and
      '!protectedRouteMaterialInEvidence(h.context ?? "")' in native and
      native.count("context: contextView.text") == 2 and
      "rccBoundSourceMaterialRefs(request: original, context: h.context)" in native and
      "RCCNativeSourceDelivery.prepare(context: h.context, contextRefs: t.contextRefs)" in native and
      native.index("let ownerAllowedSources =") < native.index("let contextView =") and
      "try rccProviderContextViewSelfTest()" in MAIN,
      "model context view is shared by answer/check only; raw source authority, protected scan and confined-profile fallback survive")
check("const parts = /^\\s*(-?\\d{1,9})\\s*([+*\\-])\\s*(-?\\d{1,9})\\s*$/u.exec(instruction);" in PLUGIN and
      "arithmeticResult(node.instruction)" in PLUGIN and
      "/^\\s*(-?\\d{1,9})\\s*([+*\\-])\\s*(-?\\d{1,9})\\s*$/u" in ENVELOPE,
      "answer-only predicate mirrors the exact verifier regex, the route-all operators included (OS1ContextTests cross-checks it in Node)")

# Owner order 2026-11-10: a Korean request came back in English. The RCC
# child (and its deliverable post-check input) carries the owner-language line;
# the direct path keeps its pinned-only directive; `os1 run` writes OS-1's own
# words in the request's language; the R2 card follows the request it answers.
check("let languageDirective = OS1Settings.load().delegatedLanguageDirective" in native and
      native.count("languageDirective: languageDirective") == 2 and
      native.index("let languageDirective = OS1Settings.load().delegatedLanguageDirective") < native.index("let nativePrompt = try providerPrompt(") and
      "languageDirective: userSettings.outputLanguageDirective)" in MAIN and
      "OS1Localization.setReplyLanguage(OS1ReplyLanguage.forRequest(prompt))" in MAIN and
      "try rccExecuteChildRulesSelfTest()" in MAIN,
      "RCC children answer in the owner's language; the direct path and the CLI's own words follow the request")
APP = (ROOT / "Sources/OS1App/OS1App.swift").read_text()
CARD = (ROOT / "Sources/OS1Context/RetrievedAnswer.swift").read_text()
# Owner 2026-11-13 ("왜 표시가 없어?"): the card's route line and the
# section headings of its source text take the same request language.
presentation = section(APP, "private struct RetrievalPresentation {", "private func retrievalReplyLanguage(")
card_text = section(APP, "private func assistantDisplayText(", "private func liveProgress(after anchor:")
check("let language = retrievalReplyLanguage(messages: messages, index: index)" in presentation and
      "language: language) else { return nil }" in presentation and
      "fromR2: value[\"operation\"] as? String == \"r2_retrieval\", language: language)" in presentation and
      "OS1ReplyLanguage.pick(" in presentation and "os1Tr(" not in presentation and
      "TranscriptMarkdown.retrievedOriginal(answer.original, sources: presentation.sources, key: \"\\(key)-source\"," in card_text and
      "language: language, expanded: expanded, expandAll: expandAll)" in card_text and
      "OS1ReplyLanguage.pick(\"자료 원문\", \"Source text\", language: language)" in card_text and "os1Tr(" not in card_text and
      "OS1ReplyLanguage.pick(\"출처·검증 정보\", \"Sources and verification\", language: card.language)" in APP and
      "OS1ReplyLanguage.forRequest(messages[..<index].last(where: { $0.role == .user })?.text)" in APP and
      "OS1ReplyLanguage.pick(korean, english, language: language)" in CARD and "os1Tr(" not in CARD,
      "the R2 card and its sections take the language of the request they answer, not the interface language")
# Owner 2026-11-13 ("작업이 다 나온 후에 펼쳐보기 없잖아"): a finished answer
# folds nothing. Its source text is under a heading and its code blocks are
# whole; only the work and the execution record keep a details control, and
# a retrieval's sources and verification are in that record.
def swift_code(text):
    return "\n".join(line.split("//", 1)[0] for line in text.splitlines())
MARKDOWN = swift_code((ROOT / "Sources/OS1App/TranscriptMarkdown.swift").read_text())
card_code = swift_code(card_text)
code_block = section(MARKDOWN, "private static func appendCode(", "static func sectionHeading(")
receipt_case = section(APP, "        case .receipt:", "        case .system:")
check("TranscriptMarkdown.sectionHeading(OS1ReplyLanguage.pick(" in card_code and "detailLink(" not in card_code and
      "technical" not in card_code and
      "retrievalPresentation(messages: messages, index: index - 1, sourceStore: sourceStore)" in receipt_case and
      "TranscriptMarkdown.render(card.answer.technical, key: \"\\(key)-evidence\")" in receipt_case and
      "펼쳐보기" not in card_code and "initiallyOpen" not in card_code and
      "detailLink(" not in code_block and "expanded" not in code_block and "펼쳐보기" not in MARKDOWN,
      "a finished answer folds its sections or code blocks behind 펼쳐보기")

catalog_host = section(MAIN, "private func rccNativeCatalog(", "private func rccContinuationParent(")
check("claudeCatalogs(workspace: host.workspace, config: config))?.configured" in catalog_host and
      ".routable" not in catalog_host,
      "RCC catalog gets the configured Claude inventory: a cooled top family still defines its pool reference")
check("RCCNativeCatalogBuilder.codexInventory(" in catalog_host and "codex.quotaExcludedModels" in catalog_host and
      "input.codexQuotaExhaustedModels = shaped.quotaExhausted" in catalog_host,
      "RCC catalog keeps a quota-exhausted Codex slug marked exhausted, never silently stripped")
# K11: a table certificate's D4 measurement is read only from host custody, by
# the hash the signed table names, through the private input gate; the harness
# scope is the shipped profile's id and version. Nothing else feeds it.
check("RCCClassMeasurement.custodyPath(home: measurementHome, sha256: certificate.measurementSHA256)" in catalog_host and
      "let bytes = try? rccPrivateInput(url.path)" in catalog_host and
      "input.classMeasurements[certificate.measurementSHA256] = bytes" in catalog_host and
      "input.harnessProfile = RCCClassMeasurement.harnessScope(HarnessProfile.current)" in catalog_host and
      catalog_host.count("input.classMeasurements[") == 1 and catalog_host.count("input.classTable") == 1 and
      "input.classTable =" not in catalog_host,
      "RCC catalog reads class measurements only from custody by their pinned hash (K11)")

# Core-owned intent interpretation: compiler functions are pure native code;
# OS1 transport submits raw input only, and the same task owns its lifecycle.
ingress = section(MAIN, "func runOpenClawRCCTask(", "\n}")
check("mode: .auto" in ingress and "explicitRoutes: nil" in ingress and
      "request: prompt" in ingress and "objective: prompt" in ingress,
      "ingress submits original input/settings once, not a precomputed semantic plan")
check(all(name not in ingress for name in ["RouteFanout.plan", "interpretRoutingOrder(",
      "ollamaAsk", "routeAllRouting(", "BackendHealth.load", "localModelReady()"]),
      "ingress has no interpreter, availability selector or pre-Core semantic hold")
check('case "rcc-intent":' in MAIN and 'RCCCoreRoutingCompiler.compileEnvelope(rccPrivateInput(arguments[2]))' in MAIN,
      "native bridge exposes only pure source-bound intent compilation")
check("routingIntentResolver" in PLUGIN and "resolveIntent: routingIntentResolver({stateDir," in PLUGIN and
      "api.runtime.llm.complete(request)" in PLUGIN and "model_schema_json" in PLUGIN,
      "same OpenClaw service performs optional intent completion with original schema order")
check("snapshot.intent_resolution" in RUNTIME and "snapshot.effective_task" in RUNTIME and
      "executionTask(snapshot)" in RUNTIME and "intent_resolution_invalid" in RUNTIME,
      "original task and source-bound derivation stay separate across execution")
check("this.intentControllers" in RUNTIME and "intent_cancelled" in PLUGIN and
      "intent_resolution_timeout" in RUNTIME,
      "intent operation belongs to Core cancellation and bounded lifetime")
plan_activity = section(MAIN, "if plannerActivity.firstEngagement(state)", "if let graph")
check("model: nil, effort: nil" in plan_activity and "OpenClaw execution plan is ready" in plan_activity and
      "RCCNativeCatalogBuilder.localWorkerModel" not in plan_activity,
      "a deterministic DAG does not fabricate planner-model execution in UI activity")
# Execute only extracted local version/resource gates, never the installer,
# pkgutil, signing, network, provider, user state or package installation.
version_gate = INSTALLER.split("  local release_major release_minor release_patch", 1)[1].split(
    '  pkgutil --expand-full "$package_path"', 1)[0]
version_gate = "  local release_major release_minor release_patch" + version_gate
for version, expected in (("0.9.106", "18/21/0/0/0"), ("0.9.107", "19/22/0/0/0"),
                          ("0.9.237", "22/25/0/0/0"), ("0.9.274", "23/26/0/0/0"),
                          ("0.9.293", "24/27/0/0/0"), ("0.9.295", "36/39/0/0/0"),
                          ("0.9.301", "36/39/0/0/0"), ("0.9.302", "38/41/0/0/0"),
                          ("0.9.342", "38/41/0/0/0"), ("0.9.343", "39/42/1/0/0"),
                          ("0.9.349", "39/42/1/0/0"), ("0.9.350", "46/49/1/1/0"),
                          ("0.9.351", "48/51/1/1/1"), ("0.9.355", "48/51/1/1/1"), ("0.9.356", "52/55/1/1/1"), ("0.9.369", "52/55/1/1/1"),
                          ("0.9.370", "59/62/1/1/1"), ("0.9.371", "70/73/1/1/1"), ("0.9.372", "70/73/1/1/1"), ("0.9.373", "70/73/1/1/1"), ("0.9.374", "70/73/1/1/1"), ("0.9.375", "70/73/1/1/1"), ("0.9.376", "70/73/1/1/1"),
                          ("0.9.377", "70/73/1/1/1"), ("0.9.378", "70/73/1/1/1"), ("0.9.379", "70/73/1/1/1"),
                          ("0.9.380", "70/73/1/1/1"), ("0.9.381", "70/73/1/1/1"),
                          ("0.10.0", "70/73/1/1/1"), ("1.0.0", "70/73/1/1/1")):
    fixture = ('set -eu; check_gate() { local app_path=/nonexistent manifest_version="$1";\n' +
               version_gate + '\nprintf "%s/%s/%s/%s/%s" "$expected_payload_files" '
               '"$expected_component_files" "$requires_rcc_resource_usage" "$requires_rcc_adaptive_routing" '
               '"$requires_rcc_frozen_routes"; }; check_gate "$1"')
    result = subprocess.run(["/bin/bash", "-c", fixture, "fixture", version],
                            capture_output=True, text=True, timeout=5)
    check(result.returncode == 0 and result.stdout == expected,
          "exact extracted installer version count fixture: " + version)
usage_gate = "  if (( requires_rcc_resource_usage )); then" + INSTALLER.split(
    "  if (( requires_rcc_resource_usage )); then", 1)[1].split(
    '  # RCC frozen route companion gate:', 1)[0]
with tempfile.TemporaryDirectory(prefix="os1-resource-package-gate-") as temp:
    app = Path(temp) / "Fixture.app"
    helper = app / "Contents/Resources/openclaw-os1-bridge/resource-usage.mjs"
    helper.parent.mkdir(parents=True)
    fixture = ('set -eu; check_gate() { local app_path="$1" requires_rcc_resource_usage="$2";\n' +
               usage_gate + '\n}; check_gate "$1" "$2"')
    def usage_result(required):
        return subprocess.run(["/bin/bash", "-c", fixture, "fixture", str(app), str(required)],
                              capture_output=True, text=True, timeout=5)
    check(usage_result(0).returncode == 0 and usage_result(1).returncode != 0,
          "legacy absence allowed but new usage module absence rejected")
    helper.write_text("export const synthetic = true;\n")
    check(usage_result(1).returncode == 0 and usage_result(0).returncode != 0,
          "new regular helper required but legacy helper injection rejected")
    helper.unlink()
    target = helper.with_name("synthetic-module.mjs")
    target.write_text("export const synthetic = true;\n")
    helper.symlink_to(target.name)
    check(usage_result(1).returncode != 0 and usage_result(0).returncode != 0,
          "usage helper symbolic aliases rejected for both new and legacy releases")

# Execute the exact new gate on synthetic private files. Content tampering is
# checked by compiled source pins/codesign, not falsely claimed by presence tests.
routing_companions = ('adaptive-plan-host.mjs', 'adaptive-routing-policy.mjs', 'joint-route-selector.mjs', 'local-plan-planner.mjs', 'local-plan-proposal.mjs', 'routing-outcome.mjs', 'routing-outcome-capture.mjs')
adaptive_gate = INSTALLER.split("  # RCC adaptive routing companion gate:", 1)[1].split(
    "  if (( requires_rcc_resource_usage )); then", 1)[0]
adaptive_gate = adaptive_gate[adaptive_gate.index("  for bridge_resource in "):]
with tempfile.TemporaryDirectory(prefix="os1-routing-package-gate-") as temp:
    app = Path(temp) / "Fixture.app"
    bridge = app / "Contents/Resources/openclaw-os1-bridge"
    bridge.mkdir(parents=True)
    fixture = ('set -eu; check_gate() { local app_path="$1" requires_rcc_adaptive_routing="$2" bridge_resource;\n' +
               adaptive_gate + '\n}; check_gate "$1" "$2"')
    def adaptive_result(required):
        return subprocess.run(["/bin/bash", "-c", fixture, "fixture", str(app), str(required)],
                              capture_output=True, text=True, timeout=5)
    check(adaptive_result(0).returncode == 0 and adaptive_result(1).returncode != 0,
          "old package has no companions; new package cannot omit them")
    for name in routing_companions:
        (bridge / name).write_text("export const synthetic = true;\n")
    check(adaptive_result(1).returncode == 0 and adaptive_result(0).returncode != 0,
          "new regular13-file bridge accepted; companions cannot enter old recovery")
    for name in routing_companions:
        helper = bridge / name
        moved = helper.with_name("unexpected-" + name)
        helper.rename(moved)
        check(adaptive_result(1).returncode != 0,
              "same-count renamed companion rejected: " + name)
        helper.symlink_to(moved.name)
        check(adaptive_result(1).returncode != 0 and adaptive_result(0).returncode != 0,
              "companion symbolic alias rejected: " + name)
        helper.unlink(); moved.rename(helper)

# The417 additions have a separate absence gate:416 recovery still has exactly
# the previous13 resources. These tests execute extracted shell on synthetic
# files only; signed-byte mutation tests remain the package suite's job.
frozen_companions = ('frozen-route-artifacts.mjs', 'frozen-route-predictor.mjs')
frozen_gate = INSTALLER.split("  # RCC frozen route companion gate:", 1)[1].split(
    "  # RCC calibrated route companion gate:", 1)[0]
frozen_gate = frozen_gate[frozen_gate.index("  for bridge_resource in "):]
with tempfile.TemporaryDirectory(prefix="os1-frozen-route-package-gate-") as temp:
    app = Path(temp) / "Fixture.app"
    bridge = app / "Contents/Resources/openclaw-os1-bridge"
    bridge.mkdir(parents=True)
    fixture = ('set -eu; check_gate() { local app_path="$1" requires_rcc_frozen_routes="$2" bridge_resource;\n' +
               frozen_gate + '\n}; check_gate "$1" "$2"')
    def frozen_result(required):
        return subprocess.run(["/bin/bash", "-c", fixture, "fixture", str(app), str(required)],
                              capture_output=True, text=True, timeout=5)
    check(frozen_result(0).returncode == 0 and frozen_result(1).returncode != 0,
          "416 absence accepted but417 cannot omit frozen-evidence source companions")
    for name in frozen_companions:
        (bridge / name).write_text("export const synthetic = true;\n")
    check(frozen_result(1).returncode == 0 and frozen_result(0).returncode != 0,
          "417 regular frozen companions accepted;416 injection remains rejected")
    for name in frozen_companions:
        helper = bridge / name
        moved = helper.with_name("unexpected-" + name)
        helper.rename(moved)
        check(frozen_result(1).returncode != 0,
              "same-count renamed frozen companion rejected: " + name)
        helper.symlink_to(moved.name)
        check(frozen_result(1).returncode != 0 and frozen_result(0).returncode != 0,
              "frozen companion symbolic alias rejected: " + name)
        helper.unlink(); moved.rename(helper)

# Execute422's four-file presence/absence gate separately; signed bytes are checked below.
calibrated_companions = ('offline-route-calibration.mjs', 'frozen-route-evidence.mjs', 'calibrated-route-evidence.mjs', 'calibrated-route-predictor.mjs')
calibrated_gate = INSTALLER.split("  # RCC calibrated route companion gate:", 1)[1].split(
    '  [[ "$(/usr/bin/xmllint --xpath', 1)[0]
calibrated_gate = calibrated_gate[calibrated_gate.index("  for bridge_resource in "):]
with tempfile.TemporaryDirectory(prefix="os1-calibrated-package-gate-") as temp:
    app = Path(temp) / "Fixture.app"
    bridge = app / "Contents/Resources/openclaw-os1-bridge"
    bridge.mkdir(parents=True)
    fixture = ('set -eu; check_gate() { local app_path="$1" requires_rcc_calibrated_routes="$2" bridge_resource;\n' +
               calibrated_gate + '\n}; check_gate "$1" "$2"')
    def calibrated_result(required):
        return subprocess.run(["/bin/bash", "-c", fixture, "fixture", str(app), str(required)],
                              capture_output=True, text=True, timeout=5)
    check(calibrated_result(0).returncode == 0 and calibrated_result(1).returncode != 0,
          "421 absence accepted;422 cannot omit qualified-calibration code companions")
    for name in calibrated_companions:
        (bridge / name).write_text("export const synthetic = true;\n")
    check(calibrated_result(1).returncode == 0 and calibrated_result(0).returncode != 0,
          "422 regular companions accepted; older recovery injection rejected")
    for name in calibrated_companions:
        helper = bridge / name
        moved = helper.with_name("unexpected-" + name)
        helper.rename(moved)
        check(calibrated_result(1).returncode != 0, "same-count renamed calibrated companion rejected: " + name)
        helper.symlink_to(moved.name)
        check(calibrated_result(1).returncode != 0 and calibrated_result(0).returncode != 0,
              "calibrated companion symbolic alias rejected: " + name)
        helper.unlink(); moved.rename(helper)

pins = {
    "index.mjs": "pinnedPluginIndexSHA256",
    "openclaw.plugin.json": "pinnedPluginManifestSHA256",
    "package.json": "pinnedPluginPackageSHA256",
    "rcc-runtime.mjs": "rccRuntimeModuleSHA256",
    "rcc-plugin.mjs": "rccRuntimePluginSHA256",
    "resource-usage.mjs": "rccResourceUsageSHA256",
    "adaptive-plan-host.mjs": "rccAdaptivePlanHostSHA256",
    "adaptive-routing-policy.mjs": "rccAdaptiveRoutingPolicySHA256",
    "joint-route-selector.mjs": "rccJointRouteSelectorSHA256",
    "local-plan-planner.mjs": "rccLocalPlanPlannerSHA256",
    "local-plan-proposal.mjs": "rccLocalPlanProposalSHA256",
    "routing-outcome.mjs": "rccRoutingOutcomeSHA256",
    "routing-outcome-capture.mjs": "rccRoutingOutcomeCaptureSHA256",
    "frozen-route-artifacts.mjs": "rccFrozenRouteArtifactsSHA256",
    "frozen-route-predictor.mjs": "rccFrozenRoutePredictorSHA256",
    'offline-route-calibration.mjs': 'rccOfflineRouteCalibrationSHA256',
    'frozen-route-evidence.mjs': 'rccFrozenRouteEvidenceSHA256',
    'calibrated-route-evidence.mjs': 'rccCalibratedRouteEvidenceSHA256',
    'calibrated-route-predictor.mjs': 'rccCalibratedRoutePredictorSHA256',
}
for filename, symbol in pins.items():
    file = PLUGIN_ROOT / filename
    check(file.is_file() and not file.is_symlink(), "expected bridge file is regular: " + filename)
    declared = re.search(r"(?:private )?static let " + re.escape(symbol) + r' = "([a-f0-9]{64})"', BRIDGE)
    check(declared is not None and hashlib.sha256(file.read_bytes()).hexdigest() == declared.group(1),
          "sealed source pin matches exact module bytes: " + filename)
    resource = "Contents/Resources/openclaw-os1-bridge/" + filename
    check(RELEASE.count(resource) >= 2 and resource in INSTALLER,
          "exact bridge file appears in staged, expanded and installer allowlists: " + filename)

exact_bridge_list = "index.mjs openclaw.plugin.json package.json rcc-runtime.mjs rcc-plugin.mjs resource-usage.mjs adaptive-plan-host.mjs adaptive-routing-policy.mjs joint-route-selector.mjs local-plan-planner.mjs local-plan-proposal.mjs routing-outcome.mjs routing-outcome-capture.mjs frozen-route-artifacts.mjs frozen-route-predictor.mjs offline-route-calibration.mjs frozen-route-evidence.mjs calibrated-route-evidence.mjs calibrated-route-predictor.mjs"
check("for resource in " + exact_bridge_list in RELEASE and "cmp \"$runtime_root/Resources/openclaw-os1-bridge/$resource\"" in RELEASE,
      "release copies exact nineteen resources and compares source/staged/packaged bytes")
check("expected_payload_files=38" in INSTALLER and "expected_component_files=41" in INSTALLER and
      "release_patch >= 302" in INSTALLER and "expected_payload_files=36" in INSTALLER,
      "new two-module package has exact version-gated counts; older recovery stays exact")
check("requires signed RCC task-runtime module" in INSTALLER and
      "refused an RCC task-runtime module in a legacy release" in INSTALLER,
      "new required modules cannot silently disappear or contaminate a legacy recovery package")
check("expected_payload_files=39" in INSTALLER and "expected_component_files=42" in INSTALLER and
      "release_patch >= 343" in INSTALLER and "requires_rcc_resource_usage=1" in INSTALLER and
      "requires signed RCC resource-usage module" in INSTALLER and
      "refused an RCC resource-usage module in a legacy release" in INSTALLER,
      "pure usage helper is required only for343+, preserving exact302--342 recovery counts")
check(RELEASE.count("for resource in " + exact_bridge_list + "; do") == 3 and
      "resource-usage.test.mjs" not in exact_bridge_list and "*.mjs" not in RELEASE and
      "Contents/Resources/openclaw-os1-bridge/resource-usage.test.mjs" not in RELEASE and
      "rccResourceUsageSHA256" in BRIDGE,
      "release copy and both identity comparisons use the same exact nineteen files; no test/wildcard shipping")
check("expected_payload_files=46" in INSTALLER and "expected_component_files=49" in INSTALLER and
      "release_patch >= 350" in INSTALLER and "requires_rcc_adaptive_routing=1" in INSTALLER,
      "416 adds exactly seven signed companions without changing <=415 recovery counts")
check("Set(identity.pluginFileSHA256.keys) == Set([" in CLIENT and "identity.pluginFileSHA256.count == 19" in CLIENT,
      "Gateway requires the closed19-module identity with exact cardinality")
client_inventory = re.search(r'Set\(identity\.pluginFileSHA256\.keys\)\s*==\s*Set\(\[(.*?)\]\)', CLIENT, re.S)
check(client_inventory is not None and
      len(re.findall(r'"([^\"]+)"', client_inventory.group(1))) == 19 and
      set(re.findall(r'"([^\"]+)"', client_inventory.group(1))) == set(exact_bridge_list.split()),
      "Gateway closed inventory exactly matches19 named packaged resources, without missing/extra names")
check("expected_payload_files=48" in INSTALLER and "expected_component_files=51" in INSTALLER and
      "release_patch >= 351" in INSTALLER and "requires_rcc_frozen_routes=1" in INSTALLER and
      "requires signed RCC frozen route companion" in INSTALLER and
      "refused an RCC frozen route companion in a legacy release" in INSTALLER,
      "417 adds exactly two signed source modules;416 and older recovery counts/gates retained")
check(len(exact_bridge_list.split()) == 19 and len(set(exact_bridge_list.split())) == 19 and
      "frozen-route-artifacts.mjs" in exact_bridge_list and "frozen-route-predictor.mjs" in exact_bridge_list,
      "closed inventory is exactly19 unique named resources, not a private artifact directory")
check("expected_payload_files=52" in INSTALLER and "expected_component_files=55" in INSTALLER and
      "release_patch >= 356" in INSTALLER and "requires_rcc_calibrated_routes=1" in INSTALLER,
      "422 adds exactly four code companions; old recovery inventories stay unchanged")
for fixture in ("local-plan-proposal", "local-plan-planner", "joint-selector", "adaptive-policy",
                "adaptive-plan-host", "routing-outcome", "adaptive-runtime", "adaptive-plugin",
                "adaptive-joint-shadow", "routing-outcome-capture", "adaptive-prompt-views",
                "frozen-route-artifacts", "frozen-route-predictor", "frozen-runtime",
                "calibrated-plugin", "calibrated-route-evidence", "calibrated-route-predictor", "calibrated-admission"):
    check('node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-' + fixture + '.test.mjs"' in RELEASE,
          "release executes exact pure routing fixture: " + fixture)
# Node's default per-test timeout is infinite: a release fixture whose await
# never settles would stall build-release.sh instead of failing it.
NODE_TEST_LINES = re.findall(r"^node --test\b.*$", RELEASE, re.M)
check(len(NODE_TEST_LINES) >= 50 and all(" --test-timeout=180000 " in line for line in NODE_TEST_LINES),
      "every release node --test line carries a per-test timeout")
check('"--append-system-prompt"' in MAIN and '"developerInstructions": instructions' in MAIN,
      "native execution retains real provider-supported governance channels")
DISPLAY = (ROOT / "Sources/OS1Context/RCCNativeDisplayReceipts.swift").read_text()
PROJECTION = (ROOT / "Sources/OS1Context/RCCRuntimeProjection.swift").read_text()
check(MAIN.count("nativeReceipts: RCCNativeDisplayReceipts.load(") == 2 and
      "nativeReceipts: RCCNativeDisplayReceipts.load(snapshot)" in APP,
      "running, terminal and installation-observer graph paths attach the same read-only receipt evidence")
check('".os1", "rcc-runtime", "native-receipts"' in DISPLAY and
      'openat(' in DISPLAY and "O_NOFOLLOW" in DISPLAY and "AT_SYMLINK_NOFOLLOW" in DISPLAY and
      "getuid()" in DISPLAY and "st_nlink == 1" in DISPLAY and "st_mode & 0o077 == 0" in DISPLAY,
      "graph receipt observer only opens exact private no-link custody files")
check("RCCRuntimeContract.decodeRecord(bytes)" in PROJECTION and
      "record.taskID == core.taskID" in PROJECTION and "record.nodeID == child.id" in PROJECTION and
      "record.attemptID == attempt" in PROJECTION and "record.candidateID == candidate" in PROJECTION and
      "record.selectedConfig == selected" in PROJECTION and "record.nativeReceipt == path" in PROJECTION,
      "display witness cannot inherit a neighboring task, child, attempt, configuration or receipt")
check("model: display?.model, effort: display?.effort" in PROJECTION and
      "model: child.selectedConfig?.model" not in PROJECTION and
      "value.attemptID == attempt" in PROJECTION and
      "RCCRuntimeContract.digest(receipt) == receiptSHA" in PROJECTION and
      "record.dispatchStage == .dispatched" in PROJECTION and "record.executionVerified" in PROJECTION,
      "separately bound observed metadata, never selected model/effort or task/reference quality")
# Build 376 regression: catalog freshness is judged after every native probe.
catalog_fn = section(MAIN, "private func rccNativeCatalog(", "\n}\n")
check("input.now = Date()" in catalog_fn and
      catalog_fn.index("ModelAvailability.codexCatalog(") < catalog_fn.index("input.now = Date()") <
      catalog_fn.index("RCCNativeCatalogBuilder.build(input)") and
      catalog_fn.index("observeNativeSurfaceAuth(") < catalog_fn.index("input.now = Date()"),
      "catalog freshness instant is taken after the Codex/Claude/auth probes, before the builder")

# Build 378: provider-stated tiers travel in the catalog. Build 407 (R0): the
# one core binds every node by one admission law, at the reference unless a
# certifying source admits a cheaper read-only tuple.
TIERS = (ROOT / "Sources/OS1Context/ModelTiers.swift").read_text()
BUILDER = (ROOT / "Sources/OS1Context/RCCNativeCatalogBuilder.swift").read_text()
table = section(TIERS, "public static let table: [String: ModelTier] = [", "]")
# Stage 6 (G6-T, 2026-11-22): gpt-6-sol and gpt-5.6-sol (workhorse) and gpt-5.6-luna (fast) passed the gate and carry
# their lines' tiers; gpt-5.6-terra, every older gpt-5.x and the specialized Daybreak still have none.
check('"gpt-6-astra": .frontier' in table and '"gpt-6.1-sol": .workhorse' in table and
      '"gpt-6-luna": .fast' in table and '"claude-fable-5-1": .frontier' in table and
      '"opus": .workhorse' in table and '"sonnet": .efficient' in table and
      '"gpt-6-sol": .workhorse' in table and '"gpt-5.6-sol": .workhorse' in table and '"gpt-5.6-luna": .fast' in table and
      not re.search(r'"gpt-(?:5\.6-terra|5\.[0-5][^"]*|daybreak[^"]*)"\s*:', table),
      "tier table copies provider descriptions; the legacy models tiered by G6-T only; other older and specialized models have no tier")
# Stage 6 (S6-4, 2026-11-22): the pool reference is the routing-law reference (a frontier-tiered row naming
# RoutingLaw.references, never the first frontier model in native order), in the reference count, the
# reference_unavailable check, the catalog order and K11.
check('object["model_tiers"] = output.modelTiers' in BUILDER and
      "guard let reference = references[provider], ModelTiers.tier(of: model) == .frontier else { return false }" in BUILDER and
      "references: [String: String] = RoutingLaw.references" in BUILDER and
      BUILDER.count("Self.namesPolicyReference(provider:") == 5 and "ModelTiers.tier(of: $0.model) == .frontier" not in BUILDER,
      "catalog builder emits model_tiers and the routing-law reference explanation (S6-4)")
# K11: the certificate decision sits in admissionFacts (not the serializer),
# references are computed once in build(), and the wire still emits only the
# verified facts.classCertificate.
admission = section(BUILDER, "public static func admissionFacts(", "public static func providersToProbe(")
MEASUREMENT = (ROOT / "Sources/OS1Context/RCCClassMeasurement.swift").read_text()
check("RCCClassMeasurement.verified(signed, requestClass: requestClass," in admission and
      "artifact: input.classMeasurements[signed.measurementSHA256]" in admission and
      "reference: references[signed.provider]" in admission and
      "classCertificate: certificate," in admission and
      "references: [String: RCCClassMeasurement.Reference] = [:]" in admission and
      "input.classTable.certificate(for: requestClass)" in admission and BUILDER.count("classTable.certificate(for:") == 1,
      "admissionFacts carries a table certificate only after its measurement artifact verifies (K11)")
# Release 3c Part C: the Output call now also carries referenceSuccession (R9),
# and an active succession keys the K11 reference to the OUTGOING model (17c).
check("admission: admissionFacts(input, references: references, catalogIntentV2: .some(v2))," in BUILDER and
      "references[provider] = .init(provider: provider, model: succession.outgoing, effort: succession.ceiling," in BUILDER and
      'excluded[provider]?["reference_unavailable"] == nil' in BUILDER and
      "references[provider] = .init(provider: provider, model: frontier.model, effort: ceiling)" in BUILDER,
      "build computes each pool's current frontier-ceiling reference once and passes it to admissionFacts (K11)")
emission = section(BUILDER, "if let certificate = facts.classCertificate {", "if let pin = facts.classProviderPin")
check('object["class_certificates"] = [facts.requestClass.rawValue:' in emission and
      BUILDER.count('object["class_certificates"]') == 1 and "classCertificateRejection" not in
      section(BUILDER, "public static func catalogData(", "\n}"),
      "the catalog emits only the verified certificate; the rejection reason never reaches the wire (K11)")
check('public static let kind = "os1_rcc_class_measurement_v1"' in MEASUREMENT and
      "public static let minimumCases: Int64 = 60" in MEASUREMENT and
      "guard C.isHash(sha256) else { return nil }" in MEASUREMENT and
      "C.digest(artifact) == certificate.measurementSHA256" in MEASUREMENT and
      "try? C.checkedObject(data), Set(object.keys) == artifactKeys" in MEASUREMENT and
      "r.tierDisagreement <= r.referenceAADisagreement" in MEASUREMENT and
      '"\\(profile.id)@\\(profile.version)"' in MEASUREMENT,
      "the measurement gate checks hash, strict shape, scope, reference, harness, window and the PASS law (K11)")
check("export const TIER_ROUTES" in RUNTIME and "'model_tiers'" in RUNTIME and "function tierRouteCandidate(" in RUNTIME and
      "referenceOnly: escalated" in RUNTIME and "pendingEscalation(" in RUNTIME and
      "export function admittedRoute(" in RUNTIME and "function certifiedAnswer(" in RUNTIME,
      "core binds every node by the admission law and escalates a rejected certified descent once to the reference")
# K4: only a probed sound_full verifier whose applies() holds certifies (probes
# fail closed and get the certifier's own row-free input), and a verifier-admitted
# descent is delivered only with that certifier's pass on THIS attempt;
# production registers none. The node fixtures are the behaviour gate.
check("export async function registerNodeVerifiers(" in RUNTIME and "verifier_registration_unsound" in RUNTIME and
      "if (!plain(verdict) || verdict.passed !== false) throw new RCCRuntimeError('verifier_registration_probe_unanswered');" in RUNTIME and
      "selected_config: certifier ? null : exactConfig(candidate)" in RUNTIME and
      "VERIFIER_REGISTRATION_TIMEOUT_MS" not in RUNTIME and
      "function soundVerifierFor(" in RUNTIME and "function verifiedSurfaceKinds(" not in RUNTIME and
      "case 'verifier': return true" not in RUNTIME and
      "verdict.attempt_id === result.attempt_id" in RUNTIME and
      "const registry = await registerNodeVerifiers(verifierRegistry ?? new Map());" in RUNTIME and
      "if (descent && (result.handback || result.repair_source)) {" in RUNTIME and
      "verifierRegistry" not in PLUGIN and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-verifier-registry.test.mjs"' in RELEASE and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-tier-routing.test.mjs"' in RELEASE and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-runtime.test.mjs"' in RELEASE,
      "K4: applicability-scoped verifier certification, per-attempt acceptance, none registered in production, fixtures release-gated")
# K9: every ledger record this build fixes names its delivery basis and its
# check; the offline delivery_policy_valid audit reads the JSONL only (its one
# bundled import is the pure resource reducer K16's parity check uses; the
# script is never bundled itself) and is release-gated.
REPLAY = (ROOT / "scripts/route-replay.mjs").read_text()
check("export function deliveryBasisOf(" in RUNTIME and "export function checkIdOf(" in RUNTIME and
      "delivery_basis: deliveryBasis, check_id: checkID, stratum," in RUNTIME and
      "...(typeof route.delivery_basis === 'string' ? this._ledgerCheck(route, checkOutcome) : {})," in RUNTIME and
      "score_space: 'check_acceptance_v1'" in RUNTIME and "'certifier_unavailable'" in RUNTIME and
      "entry?.check_outcome ?? null" in RUNTIME and "settled ? entry.check_outcome ?? null : null" in RUNTIME and
      "export function auditDeliveryPolicy(" in REPLAY and
      re.findall(r"openclaw-os1-bridge/[\w.-]+", REPLAY) == ["openclaw-os1-bridge/resource-usage.mjs"] and
      "fetch(" not in REPLAY and "node:child_process" not in REPLAY and
      "const SUBCOMMANDS = Object.freeze({delivery: runDelivery" in REPLAY and
      "route-replay.mjs" not in RELEASE and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-route-replay.test.mjs"' in RELEASE,
      "K9: ledger delivery basis and check per attempt; offline delivery_policy_valid audit, release-gated")
# K16: `route-replay.mjs usage` reports M1 (verified_not_dispatched null usage is
# verified zero, per-pool completeness from snapshots, the runtime reducer as a
# fail-closed parity check); quota-replay.py keeps M2/M3 as labelled estimates
# and judges 15% per pool from M4 alone with the quantization-conservative bound.
# Both are offline scripts, never bundled, and release-gated.
QUOTA = (ROOT / "scripts/quota-replay.py").read_text()
M4_SECTION = section(QUOTA, "# ---- M4: the only verdict. ----", "def build_report(")
check("export function replayUsage(" in REPLAY and "usage: runUsage" in REPLAY and
      "record.attempt_state === 'verified_not_dispatched' ? {state: 'verified_zero'}" in REPLAY and
      "summarizeTaskResources(snapshot)" in REPLAY and "'runtime_reducer_native_incomplete'" in REPLAY and
      "def m4_verdict(m4, task_pools):" in QUOTA and 'VERDICT_BASIS = "M4_quota_window_observation_only"' in QUOTA and
      "THRESHOLD = Fraction(15, 100)" in QUOTA and "lower = 1 - (d_os1 + quantum) / (d_ref - quantum)" in QUOTA and
      not re.search(r"\b(m2_estimate|m3_estimate|_price_proxies|load_price_card|load_cf_card|price|cf)\b", M4_SECTION) and
      not re.search(r"^\s*(import|from)\s+(socket|urllib|http|ssl)\b", QUOTA, re.M) and
      "quota-replay.py" not in RELEASE.replace('python3 -I "$script_dir/quota-replay.py" --self-test', "") and
      'python3 -I "$script_dir/quota-replay.py" --self-test' in RELEASE and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-route-replay-usage.test.mjs"' in RELEASE,
      "K16: offline M1 usage replay and M4-only per-pool quota verdict, never bundled, release-gated")
# K8: only the first dispatch of a fresh single-node HOST plan reuses its
# bind-time catalog. A planner call after bind, an owner collection, a task
# contract, a calibrated pending dispatch, an injected plan or a second node
# keeps the pre-dispatch refresh; admission and calibrated rechecks still run.
REUSE = section(RUNTIME, "  _bindCatalogReusable(snapshot, node) {", "  _readyWaveEligible(snapshot, node, candidate) {")
DAG = section(RUNTIME, "  async _scheduleDAG(taskID, bindReuse = null) {", "  async _executeNode(")
check("!this.hostAutoPlan" in REUSE and "snapshot.adaptive_routing?.planner_invoked === true" in REUSE and
      "snapshot.plan?.nodes.length !== 1" in REUSE and "snapshot.owner_collection" in REUSE and
      "snapshot.catalog?.task_contract != null" in REUSE and
      "snapshot.calibrated_route?.state === 'pending_dispatch'" in REUSE and "child.attempts === 0" in REUSE and
      "const bindReuse = {binding: this._readyWaveBinding(state)};" in RUNTIME and
      RUNTIME.count("this._scheduleDAG(") == 1 and "await this._scheduleDAG(taskID, bindReuse);" in RUNTIME and
      "let bindWave = bindTime; bindTime = null;" in DAG and
      "bindWave.binding === this._readyWaveBinding(current)" in DAG and
      "this._bindCatalogReusable(current, node) &&\n            dispatchable(planned, executionTask(current), Date.now());" in DAG and
      "fresh = reusable || bound ? current.catalog :" in DAG and
      "if (!admissionCurrent(current)) { reResolved = true; break; }\n          if (!this._recheckCalibratedRoute(taskID))" in DAG and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-bind-catalog-reuse.test.mjs"' in RELEASE,
      "K8: a fresh single-node host plan's first dispatch reuses its bind-time catalog; every other dispatch refreshes")
# K7: Core's zero-model closed arithmetic is os1-closed-arithmetic-v1, read
# from shared vectors by Node and Swift. pureArithmetic stays the one-operator
# explicit-route exact family (the plugin verifier and the Swift answer-only
# envelope read only that shape); only the two zero-model sites read a bare
# v3 envelope as a first turn, every other withoutConversation stays strict.
ARITH_TEST = (ROOT / "scripts/fixtures/openclaw-rcc-exact-arithmetic.test.mjs").read_text()
CONTEXT_TESTS = (ROOT / "Tests/OS1ContextTests/SourceContextTests.swift").read_text()
check("const match = /^\\s*(-?\\d{1,15})\\s*([+*\\-])\\s*(-?\\d{1,15})\\s*$/.exec(request);" in RUNTIME and
      "export function zeroModelArithmetic(request) {\n  const bare = pureArithmetic(request);\n"
      "  if (bare !== null) return legacyLeadingZero(request) ? null : bare;\n"
      # Build 446 (DESIGN-5 §A): then the closed range-sum grammar
      # ("1부터 10까지 더하면 얼마야?"), code alone, never a model.
      "  return exactArithmeticQuestion(request) ?? integerRangeSum(request);" in RUNTIME and
      "export function integerRangeSum(request) {" in RUNTIME and
      "return ((n * (n + 1n) - (a - 1n) * a) / 2n).toString();" in RUNTIME and
      # A bare one-operator leading-zero number ('02-123') abstains like
      # every other strength; pureArithmetic itself is unchanged.
      "if (bare !== null) return legacyLeadingZero(text) ? null : bare;" in RUNTIME and
      "const answer = zeroModelArithmetic(task.request);" in RUNTIME and
      # Only '=' or one '-'/'/' under a quantity predicate reads a date- or
      # phone-shaped EXPR as arithmetic; a leading-zero number never is.
      # Build 441 part 2 (owner order 2026-10-27): the Korean what-is wording
      # over ONE '-' between plain integers is a value too ("1-1은 뭐냐?"),
      # never a year span; '/', several operators and English stay held.
      "if (expression === null || expression.leadingZero) return null;" in RUNTIME and
      "if (expression.ambiguous && !(asks === 'equals' || (asks === 'quantity' && expression.operators === 1) ||\n"
      "      (koreanWhat && plainIntegerDifference(read.tokens))))" in RUNTIME and
      "tokens[1].kind === 'op' && tokens[1].symbol === '-' &&" in RUNTIME and
      "!(tokens[0].int.length === 4 && tokens[2].int.length === 4);" in RUNTIME and
      "function withoutConversation(task, {bareEnvelopeIsFirstTurn = false} = {}) {" in RUNTIME and
      # Build 447 (DESIGN-8): the routing law's local ask-back is the third
      # zero-model site (no dispatch, the same first-turn rule). Round 6 of
      # the 448 review: the tiled exact greeting or sum under the hard zero
      # (lawTiledZeroModelRequest) is the fourth, the same R1 shape.
      RUNTIME.count("bareEnvelopeIsFirstTurn: true") == 4 and
      RUNTIME.count("withoutConversation(task, {bareEnvelopeIsFirstTurn: true})") == 4 and
      "withoutConversation(task, {bareEnvelopeIsFirstTurn: true}) && Array.isArray(lawTile(task)) &&" in RUNTIME and
      "const askBack = lawAskBack(task, catalog);" in RUNTIME and
      "rcc-arithmetic-vectors.json" in ARITH_TEST and "zeroModelArithmetic" in ARITH_TEST and
      (ROOT / "scripts/fixtures/rcc-arithmetic-vectors.json").is_file() and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-exact-arithmetic.test.mjs"' in RELEASE and
      "guard RCCExactArithmeticOutput.isCanonical(output) else { return nil }" in MAIN and
      "try runRCCExactArithmeticVectorFixtures()" in CONTEXT_TESTS and
      '"--rcc-exact-arithmetic-only"' in CONTEXT_TESTS,
      "K7: zero-model closed arithmetic over shared vectors; the explicit exact family and strict history checks unchanged")
# Owner 2026-11-13 ("이게 삼백 플러스 삼십이면 뭔데." and "What is 3 million plus
# 200K?" ran Codex gpt-6.1-sol/low): dictated numbers are read as operands of
# the same closed grammar, after the written reading, and the shared vectors
# hold both incidents and the elided-group abstention.
ARITH_VECTORS = json.loads((ROOT / "scripts/fixtures/rcc-arithmetic-vectors.json").read_text())
check("const written = closedArithmeticQuestion(request);\n  if (written !== null) return written;\n"
      "  for (const reading of spokenArithmeticReadings(request)) {" in RUNTIME and
      "const KOREAN_ARITHMETIC_CONDITION = new RegExp(" in RUNTIME and
      "if (strength === null || (opener && strength !== 'strong')) return null;" in RUNTIME and
      all({"input": text, "expected": value}.items() <=
          next((v for v in ARITH_VECTORS["vectors"] if v["input"] == text), {}).items()
          for text, value in (("이게 삼백 플러스 삼십이면 뭔데.", "330"), ("What is 3 million plus 200K?", "3200000"),
                              ("3억5천 더하기 1은?", None))),
      "dictated numbers (Korean, English, scaled) are read by the closed arithmetic grammar; the incidents are shared vectors")
# K10: a frozen check-acceptance cost policy re-ranks a contract or verifier
# descent inside the F Core admitted (the fixed escalation reference plus the
# R11 pool's dispatchable certified rows), on every route call site; the
# plugin registers none, so production stays on TIER_ROUTES.
SELECTOR = (PLUGIN_ROOT / "joint-route-selector.mjs").read_text()
TIER_ROUTE = section(RUNTIME, "function tierRouteCandidate(", "/** Null when something in an allowed scope can run;")
check("export const CHECK_ACCEPTANCE_SCORE_SPACE = 'check_acceptance_probability_v1';" in SELECTOR and
      "export function selectCertifiedDescent(" in SELECTOR and "export function prepareCertifiedDescentPolicy(" in SELECTOR and
      "export const SCORE_SPACE = 'reference_match_probability_v1';" in SELECTOR and
      "isPreparedCertifiedDescentPolicy(descentPolicy) &&\n        (admission.source === 'contract' || admission.source === 'verifier')" in TIER_ROUTE and
      "'certified_descent_not_cost_effective'" in TIER_ROUTE and "'descent_cost_policy_'" in TIER_ROUTE and
      "descents.find(descent => descent.candidate.id === selection.candidate_id) ?? null" in TIER_ROUTE and
      "const served = policyReference ?? serve(pool => [{index: 0, rows: referenceOf(pool)}], 'reference');" in TIER_ROUTE and
      "policyReference = {hit: target, pool: targetPool," in TIER_ROUTE and
      "...poolNotes(tier.pool.pool, chosen, tier.hit.candidate)," in TIER_ROUTE and
      "'pool_scored_by_tier_hit_model'" in TIER_ROUTE and
      "selectRouteCandidate(rest, task, catalog, now, {widenWrites: true, verifierRegistry, descentPolicy,\n"
      "        planNodes: plan.nodes.length, deepPolicy, lawLearned});" in RUNTIME and
      "selectRouteCandidate(checked, task, catalog, now, {widenWrites: finalWriter, verifierRegistry,\n"
      "      descentPolicy, lawLearned: lawLearned instanceof Map ? lawLearned : null});" in
      section(RUNTIME, "export function admitBoundedAutoPlan(", "function livePlannerContext(") and
      "resolveRoutePlan(original, task, catalog, now, {verifierRegistry, descentPolicy, lawLearned: learned});" in
      section(RUNTIME, "function livePlannerContext(", "export function admitLivePlannerPlan(") and
      "livePlannerContext(task, catalog, capability, now, verifierRegistry, descentPolicy, lawLearned);" in
      section(RUNTIME, "export function admitLivePlannerPlan(", "const resolved = resolveRoutePlan(compiled.plan") and
      "const resolved = resolveRoutePlan(compiled.plan, task, catalog, now, {verifierRegistry, descentPolicy,\n"
      "    lawLearned: lawLearned instanceof Map ? lawLearned : null});" in RUNTIME and
      "{verifierRegistry = null,\n                                                                       descentPolicy = null, deepPolicy = DEEP_POLICY,\n"
      "                                                                       lawLearned = null} = {}) {" in RUNTIME and
      RUNTIME.count("descentPolicy: this.descentPolicy") == 4 and RUNTIME.count("this.descentPolicy") == 10 and
      "prepareCertifiedDescentPolicy(certifiedDescentPolicy)" in RUNTIME and
      "certifiedDescentPolicy" not in PLUGIN and "descentPolicy" not in PLUGIN and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-descent-policy.test.mjs"' in RELEASE,
      "K10: frozen descent cost policy ranks only inside F for contract/verifier sources; none registered in production; release-gated")
check("hostAutoPlan: true" in PLUGIN and "export function hostPlan(" in RUNTIME and
      "plan: async" not in section(PLUGIN, "export function registerRCCRuntime(", "api.registerGatewayMethod('os1.rcc.") and
      not re.search(r"GRADED_PLAN|buildBoundedPlannerInput|decodePlannerResponse|route_class picks", PLUGIN) and
      not re.search(r"tierCostGate|cheaperRouteAdmission|LADDER_MIN_VERIFIED_PASSES|costGate", RUNTIME),
      "live plans keep the host admission/floor: no graded planner path, cost gate or ledger ladder")
# The new local completion is an explicitly frozen SHADOW producer inside the
# SAME service. It cannot replace the live host plan or register parity.
registration = section(PLUGIN, "export function registerRCCRuntime(", "api.registerGatewayMethod('os1.rcc.")
check(registration.count("api.runtime.llm.complete(") == 3 and
      re.search(r"localModelExecutor\(\{stateDir,\s*complete: request => plannerScope\.runInAsyncScope\(\(\) => api\.runtime\.llm\.complete\(request\)\)", registration) and
      re.search(r"resolveIntent: routingIntentResolver\(\{stateDir,\s*complete: request => plannerScope\.runInAsyncScope\(\(\) => api\.runtime\.llm\.complete\(request\)\)", registration) and
      "...adaptiveRuntimeOptions({pluginConfig: api.pluginConfig" in registration and
      "purpose: 'os1.rcc.internal-routing-intent'" in PLUGIN,
      "same tool-free local service supplies intent, explicit local route and bounded shadow proposal")
check("proposeLocalPlan: createLocalPlanPlanner" in PLUGIN and "compileFreshPlannerProposal(raw" in RUNTIME and
      "shadow_proposal_validated_not_executed" in RUNTIME and "live_plan_changed: false" in RUNTIME and
      "quality_certificate: false" in RUNTIME and registration.count("api.registerService({") == 1,
      "shadow proposal stays unbound/non-authoritative and retains one runtime owner")
live_options = section(PLUGIN, "if (policy.mode === 'covered_live') {", "// Registration is host configuration")
check("loadLivePlanCapability({stateDir, policy," in live_options and
      "live_plan_capability ?? null" in live_options and "capability === null ? {}" in live_options and
      "max_nodes: 1, max_workers: 1, max_revisions: 0" in live_options,
      "live configuration alone cannot invoke planner without private host capability")
live_context = section(RUNTIME, "function livePlannerContext(", "export function admitLivePlannerPlan(")
check("isLivePlanCapability(capability, now)" in live_context and "activeIntentV2(task, catalog)" in live_context and
      "catalog.owner_scope === 'read_only'" in live_context and "withoutConversation(task)" in live_context and
      "contract.coverage === 'full'" in live_context and "contract.context_sha256" in live_context and
      "live_r0_full_contract_required" in live_context and "live_reference_fallback_unavailable" in live_context,
      "bounded live seam rechecks current custody, fresh Auto scope, original metadata and full native R0 floor")
check('node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-live-plan-adoption.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-live-plan-adoption.test.mjs").is_file(),
      "release executes live-capability revocation, reachability and full-checker fallback fixtures")
for fixture in ("openclaw-rcc-admission", "openclaw-rcc-host-plan", "openclaw-rcc-reference-floor"):
    check(f'node --test --test-timeout=180000 "$script_dir/fixtures/{fixture}.test.mjs"' in RELEASE and
          (ROOT / f"scripts/fixtures/{fixture}.test.mjs").is_file(),
          "release runs the build-407 fixture " + fixture)
# Change 2 (build 441, owner order 2026-10-27): the host-profile graded
# admission is a non-certifying third outcome with its own route kind, basis
# and screen outcome; its fixture is release-gated.
graded_admission = section(RUNTIME, "function hostProfileGrade(", "/** The routing-reason token that names the admission. */")
check("validRequestProfile(profile)" in graded_admission and "['none', 'current_facts'].includes(profile.tool_need)" in graded_admission and
      "!intentConstrains(routingIntent(catalog))" in graded_admission and
      "catalog.owner_scope === 'read_only'" in graded_admission and
      "{class: 'graded', source: GRADED_SOURCE, certificate_id: null, ...graded}" in RUNTIME and
      "graded:(?:light|standard|deep)" in RUNTIME and "'screen_pass'" in RUNTIME and
      "kind: 'graded'" in RUNTIME and "routeClass: GRADED_CLASS" in RUNTIME and
      "const kind = intentConstrains(intent) ? 'explicit' : 'reference';" in RUNTIME and
      "laddered(choice.kind) && choice.ladder ?" in RUNTIME and
      "function laddered(kind) { return kind === 'tier' || kind === 'graded' || kind === 'capability' || kind === 'law'; }" in RUNTIME and
      "'request_profile'" in RUNTIME and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-graded-admission.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-graded-admission.test.mjs").is_file(),
      "change 2: host-profile graded admission is uncertified, gated by owner words and the request profile, release-gated")
# Build 441 part 2 (owner order 2026-10-27, DESIGN-2): the local classifier
# reads the request beside the provider probes, once per task, under the
# keyword rails; Core maps the profile's task type, difficulty and tool need,
# picks the cheapest dispatchable row of the list by host list price, binds the
# local row only for local-read very easy chat on a first turn, and ships
# policy A for deep work. Release-gated.
catalog_profile = section(MAIN, "private func rccNativeCatalog(", "/// A continuation inherits the SAME task's private executed receipt")
check("!RequestProfile.railsDecide(keywordProfile, request: request.request)" in catalog_profile and
      catalog_profile.index("let config = try RuntimeConfig.load()") < catalog_profile.index("let lawReading = RCCNativeCatalogBuilder.lawReading(") <
      catalog_profile.index("let localReading = consultLocal ? Task.detached {") and
      catalog_profile.index("let codexProbe = ") < catalog_profile.index("let reading = await localReading.value") and
      "RequestProfile.combine(keyword: keywordProfile, request: request.request,\n                                                    local: reading.adopted?.answer, model: reading.adopted?.model)" in catalog_profile and
      # Build 447 (DESIGN-8): the law reads every Auto request; the profile
      # adopts the reading only where build 446 did (permissions unchanged).
      "let profileConsults = autoRequest && !RequestProfile.railsDecide(keywordProfile, request: request.request)" in catalog_profile and
      # Round 6 of the 448 review: nothing is read with a model under the
      # task's hard zero (--forbid-model-generation).
      "let consultLocal = (profileConsults || lawReads) && !forbidsModel" in catalog_profile and "if profileConsults {" in catalog_profile and
      "if lawReads { input.routingLaw = RoutingLaw.catalogLaw(policy: lawSelection.policy, receipt: reading, readingText: readsTaskText ? \"task\" : nil) }" in catalog_profile and
      "input.ownerScope = RCCCatalogFacts.ownerScope(request, profile: requestProfile)" in catalog_profile and
      "if request.mode != .explicitRoutingTest && !contractBackedWrite {" in catalog_profile and
      "let activePrices = ModelPriceTable.currentWithDigest()" in catalog_profile and
      "input.priceTable = activePrices.table" in catalog_profile and
      "RCCNativeCatalogBuilder.autoLocalRowEligible(input)" in catalog_profile and
      "func rccLocalClassification(taskID: String, requestSHA256: String, request: String," in MAIN and
      "LocalRequestClassifier.cachedReceipt(key: key, directory: directory)" in MAIN and
      "LocalRequestClassifier.store(receipt, key: key, directory: directory)" in MAIN,
      "part 2: the local reading starts first, runs beside the probes, once per task, combined under the rails")
classifier_source = (ROOT / "Sources/OS1Context/LocalRequestClassifier.swift").read_text()
check("RoutingOrderInterpreter.ollamaAsk(endpoint: endpoint, model: model, timeout: timeout, schema: schemaJSON," in classifier_source and
      # Build 446 (DESIGN-5 §B): the machine's one local model, by RAM and
      # the installed set, from the one selection table (review of 446: the
      # selection itself, never a second choice from the inventory's names).
      "installed.contains(active.name) ? active.name : nil" in classifier_source and
      "active: LocalModelSelection.Candidate = LocalModelSelection.active" in classifier_source and
      "public static let timeout: TimeInterval = 12" in classifier_source and
      'public static let keepAlive = "30m"' in classifier_source and
      "URLSession(" not in classifier_source and "public static let chatEndpoint = RoutingOrderInterpreter.endpoint" in classifier_source and
      "done.resume(returning: LocalRouterBridge.installedModelNames(timeout: bound))" in MAIN,
      "part 2: one Ollama client (the interpreter's), the machine's one model, a 12 s bound, resident 30 minutes")
# Build 449 live check (2026-11-06): the catalog reader's inventory read gets
# the reading's admitted bound (the legacy shared window caps it), not the
# 1.5 s default that read a slow loopback Ollama as absent.
check("let inventoryDeadline = readsIntent ? nil : deadline" in MAIN and
      "let bound = max(0.1, min(stageTimeout, inventoryDeadline?.remaining() ?? stageTimeout))" in MAIN and
      "inventory: { LocalRouterBridge.installedModelNames() }" not in MAIN,
      "catalog reader's inventory read uses the admitted stage bound, off the cooperative pool")
check("let readingDeadline = CatalogReadingDeadline(minimum: lawReads ? 30 : LocalRequestClassifier.timeout," in MAIN and
      "deadline: readingDeadline" in MAIN and
      "if await readingDeadline.waitForCutoff() { reading.cancel() }" in MAIN and
      "readingDeadline.discoveryFinished()" in MAIN and
      "overallDeadline: readsIntent ? nil : deadline" in MAIN and
      "let transportTimeout = timeout + inventoryTimeout" in classifier_source and
      "ollamaReadingAsk(timeout: transportTimeout)" in classifier_source,
      "catalog reader uses one bounded discovery window, cancels at cutoff, and passes the bound into its HTTP transport")
# Owner order 2026-11-09: a law reading cut at 30 s on a busy Mac sent a light
# coding request unread to the reference; each law-reader stage (and the
# Codex probe sharing its window) gets 60 s, the legacy reader keeps 30 s.
check("maximum: lawReads ? 60 : 30)" in MAIN and
      "let stageTimeout = deadline?.maximum ?? LocalRequestClassifier.timeout" in MAIN and
      "timeout: readingDeadline.maximum))" in MAIN,
      "the law reader's stages and the catalog's Codex probe share a 60 s window")
tier_route = section(RUNTIME, "function tierRouteCandidate(", "/** Null when something in an allowed scope can run;")
check("export const DEEP_POLICY = 'reference_first';" in RUNTIME and
      "export const GRADED_LISTS = Object.freeze({" in RUNTIME and
      "chat_light: Object.freeze([['local', 'none'], ['fast', 'low']])," in RUNTIME and
      # DESIGN-4 (2026-10-28): a standard answer is never graded (no explain_standard list).
      "explain_standard" not in section(RUNTIME, "export const GRADED_LISTS = Object.freeze({", "const GRADES = new Set(") and
      "if (answer && profile.difficulty === 'standard') return null;" in RUNTIME and
      "const agentOnly = catalog.request_profile?.tool_need === 'current_facts';" in tier_route and
      "profileAnswersLocally(catalog) && withoutConversation(task)" in tier_route and
      "decision = expected < reference ? 'cheap_first' : 'reference_first';" in tier_route and
      "(task.mode === 'auto' && node.instruction === task.request && profileAnswersLocally(catalog) &&" in RUNTIME and
      RUNTIME.count("deepPolicy = DEEP_POLICY") == 3 and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-classifier.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-local-classifier.test.mjs").is_file(),
      "part 2: profile mapping, price-aware graded choice, local chat row and policy A, release-gated")
# Build 441 part 3 (lead decision 2026-10-27): soft rails yield to an adopted
# local reading (hard rails never do), Auto local chat answers with a
# conversational prompt, and the App's existing idle poll keeps the classifier warm.
profile_source = (ROOT / "Sources/OS1Context/RequestProfile.swift").read_text()
check("hardWorkRail(keyword) || hardWorkspaceRail(keyword) || keyword.signals.contains(\"text_operation\")" in profile_source and
      "let hardWork = workRail && hardWorkRail(k), hardWorkspace = workspaceRail && hardWorkspaceRail(k)" in profile_source and
      'signals.insert("soft_order")' in profile_source and 'signals.insert("soft_material")' in profile_source and
      'signals.insert("soft_deictic")' in profile_source and '"llm_overrules_soft_rail"' in profile_source,
      "part 3: only hard rails decide or stand against the local reading; soft ones stay rails in the keyword fallback")
check("export function localWorkerStyle(ticket)" in PLUGIN and "style: localWorkerStyle(ticket)" in PLUGIN and
      "const LOCAL_CHAT_SYSTEM = " in PLUGIN and "ticket?.host_context?.explicit_routes != null" in PLUGIN and
      "arithmeticResult(ticket.instruction) !== null" in PLUGIN and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-surface.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-local-surface.test.mjs").is_file(),
      "part 3: an Auto local chat ticket is answered conversationally; explicit routes and arithmetic keep the exact prompt (release-gated)")
# Owner order 2026-11-06: OS-1 on means the reader's model on. The App loads
# it first thing at launch and checks it every minute on its own loop (the
# frontier poll no longer carries it); owner activity is no longer a gate.
check("await self?.keepRequestClassifierWarm()" in APP and APP.count("await self?.keepRequestClassifierWarm()") == 1 and
      "classifierWarmTask = Task { [weak self] in" in APP and
      "try? await Task.sleep(for: .seconds(LocalRequestClassifier.warmPollInterval))" in APP and
      "LocalRequestClassifier.keepWarm(idle: idle, memoryPressure: pressure, now: now," in APP and
      "ownerActivityAt" not in APP and "public static func ollamaLoad(model: String, keepAlive: String" in
      (ROOT / "Sources/OS1Context/RoutingOrderInterpreter.swift").read_text(),
      "the App keeps the reader's model resident from launch on its own one-minute loop, through the one Ollama client")
# Owner order 2026-11-07: resident is not in memory. A resident reader model
# is touched every poll by one reading call of its own (its system prompt,
# schema, context and residency) cut at one token, so its weights stay in
# memory (and the runner is never reloaded); the App records a load and a
# failed or slow touch only.
CLASSIFIER = (ROOT / "Sources/OS1Context/LocalRequestClassifier.swift").read_text()
check("guard loaded.contains(where: { $0.name == model }) else { return .load(model: model) }\n        return .touch(model: model)" in CLASSIFIER and
      "func classic() async -> TouchMetrics? { await touch(nil, readingSystemPrompt, userMessage(warmTouchRequest), readingSchemaJSON) }" in CLASSIFIER and
      "await RoutingOrderInterpreter.ollamaTouch(endpoint: endpoint, model: model, rawPrompt: raw, system: system,\n" in CLASSIFIER and
      "user: user, schema: schema, keepAlive: keepAlive, timeout: timeout)" in CLASSIFIER and
      "case .touch(let name): model = name; touching = true" in CLASSIFIER and
      "if touching { ok = await touch(model) } else { ok = await load(model) }" in CLASSIFIER and
      "warmRefreshMargin" not in CLASSIFIER and
      "if receipt.worthRecording {" in APP and "if case .load = receipt.decision {" not in APP,
      "a resident reader model is touched through its own reading call each poll; quick touches are not logged")
# 2026-11-14 (delay work): the prefix touch. A confirmed process touches the
# server's own rendering of the reading call (and every 10 minutes, or after
# a load, the check-in call's) up to its request plus the touch's request,
# raw, so the server's checkpoint falls inside every call's shared prefix; a
# classic touch right after the first one confirms the rendering by the
# server's own reuse count (2026-11-15: time failed a matching rendering on a
# paging Mac four times in a row): the prefix touch's prompt reused is a match,
# less a mismatch (Ollama leaves out a zero count), more is the classic call's
# own cached copy and decides nothing; time decides only without counts. Two
# counted mismatches or ten timed strikes pause the check for 30 minutes or
# until the runner loads, never for good, and the check-in prefix is touched
# while checking too. Every touch carries the reader's context and residency
# (no runner reload).
INTERPRETER = (ROOT / "Sources/OS1Context/RoutingOrderInterpreter.swift").read_text()
check('"<|im_start|>system\\n" + system + "<|im_end|>\\n<|im_start|>user\\n" + requestOpening' in CLASSIFIER and
      'public static let requestOpening = "<request>\\n"' in CLASSIFIER and
      'return "<request>\\n" + defused + "\\n</request>"' in CLASSIFIER and
      "renderedRequestPrefix(system: system) + warmTouchRequest" in CLASSIFIER and
      "if checkInDue, await prefix(checkInSystemPrompt) != nil { state.checkInTouched(at: now) }\n            return await prefix(readingSystemPrompt) != nil" in CLASSIFIER and
      "guard let confirming = await classic() else { return false }\n            state.recordConfirmation(prefix: touched, classic: confirming, now: now)" in CLASSIFIER and
      "case .confirm(let checkInDue):\n            if checkInDue, await prefix(checkInSystemPrompt) != nil { state.checkInTouched(at: now) }\n            guard let touched = await prefix(readingSystemPrompt) else { return false }" in CLASSIFIER and
      "let reused = classic.cachedCount ?? 0" in CLASSIFIER and "if reused > prefixTokens + 1 { return .inconclusive }" in CLASSIFIER and
      "return reused >= prefixTokens - 4 ? .match : .mismatch" in CLASSIFIER and
      "case .inconclusive:\n                // Neither a confirmation nor a strike: the next check decides.\n                return" in CLASSIFIER and
      "if mismatches >= LocalRequestClassifier.prefixMismatchesToPause { pause(now) }" in CLASSIFIER and
      "pausedUntil = now.addingTimeInterval(LocalRequestClassifier.prefixConfirmationPause)" in CLASSIFIER and
      "if !confirmed { pausedUntil = nil; unconfirmed = 0; mismatches = 0 }" in CLASSIFIER and "{ confirmed = false }" not in CLASSIFIER and
      'promptCount: count("prompt_eval_count"), cachedCount: count("prompt_eval_cached_count"))' in INTERPRETER and
      "if !touching && ok { prefixState.runnerLoaded() }" in CLASSIFIER and
      "public static func ollamaTouch(endpoint: URL = endpoint, model: String, rawPrompt: String?," in INTERPRETER and
      '"options": ["temperature": 0, "seed": 7, "num_predict": 1, "num_ctx": contextTokens]]' in INTERPRETER and
      'body["raw"] = true; body["prompt"] = rawPrompt' in INTERPRETER and
      'url = apiURL(endpoint, "generate")' in INTERPRETER,
      "the touch keeps every reading's prompt prefix restorable (raw prefix touch, confirmed once, the reader's context and residency)")
# Build 441 review: both idle jobs use the self-update gate's busy predicate
# (runs, starts, a stop, a Fleet job) at the start and again before they act.
check("func idleJobsBusy() -> Bool {" in APP and
      "!activeRuns.isEmpty || !inFlightSubmissions.isEmpty || isStopping || fleetJobActive()" in APP and
      "let fleetBusy = fleetJobActive()" in APP and
      "guard ModelPriceRefresh.shouldStartScheduled(now: now, busy: idleJobsBusy()," in APP and
      "let idle = !idleJobsBusy()" in APP and APP.count("return !self.idleJobsBusy()") == 2 and
      "mayWrite: { @MainActor [weak self] in" in APP and "stillIdle: { @MainActor [weak self] in" in APP,
      "review: the price refresh and the classifier warm-up re-check the full busy gate before they act")

# Build 442 (owner order 2026-10-27, DESIGN-3, change 3): capability-based
# choice for deep work. The table is compiled offline by a committed script
# from committed evidence (byte-identical resource and Swift copy); the local
# classifier's prompt v3 adds a domain; the host carries that domain's rows as
# capability_routes; Core binds a deep node's cheapest dispatchable row,
# uncertified, with the reference its fallback (and a read-only escalation);
# proof/derivation/rigour markers are a floor; the App labels it. Release-gated.
capability_source = (ROOT / "Sources/OS1Context/ModelCapabilityTable.swift").read_text()
capability_resource = (ROOT / "Resources/model-capability-table.json").read_bytes()
check(capability_source.count('public static let compiledBytes = Data((#"' + capability_resource.decode().rstrip("\n") + '"# + "\\n").utf8)') == 1 and
      'public static let compiledSHA256 = "' + hashlib.sha256(capability_resource).hexdigest() + '"' in capability_source and
      (ROOT / "scripts/capability-table.mjs").is_file() and (ROOT / "scripts/capability-evidence-20261027.json").is_file() and
      '"policy":"capability_delta0_v2"' in capability_resource.decode() and '"tolerance":0' in capability_resource.decode() and
      # DESIGN-4 §7: the bar is the reference's best confirmed score at any effort; §2: the broad rows.
      '"reference_bar":"best_confirmed_any_effort"' in capability_resource.decode() and '"broad":{' in capability_resource.decode(),
      "change 3: the compiled capability table is the resource's bytes, pinned, from the committed script and evidence")
capability_admission = section(RUNTIME, "function capabilityCategory(", "/** Build 441 part 2: whether a catalog's profile asks for the local row")
check("const local = profile.classifier.startsWith('local_llm:');" in capability_admission and
      "validCapabilityRoutes(routes) && capabilityCategoryMatches(routes, profile)" in capability_admission and
      "!profile.signals.includes('quality_request') && !intentConstrains(routingIntent(catalog))" in capability_admission and
      "catalog.task_contract == null" in capability_admission and
      "if (node.scope === 'workspace_write') return local && designOrWrite && routes.category !== CAPABILITY_BROAD ? routes.category : null;" in capability_admission and
      # DESIGN-4 §1: a standard answer 441 graded binds a capability row too.
      "if (profile.difficulty === 'standard' && ['chat', 'explain'].includes(profile.task_type) && gradableNode(node, task, catalog))" in capability_admission and
      "return profile.difficulty === 'deep' || designOrWrite ? routes.category : null;" in capability_admission and
      "{class: 'capability', source: CAPABILITY_SOURCE, certificate_id: null, category}" in RUNTIME and
      "capability:(?:knowledge|science|math|coding|writing|tool_use|broad)" in RUNTIME and
      # Release 6b fix round 2 (S6-L20, S6-L26): two more optional catalog keys follow; release 7a: service_tier.
      "'request_profile', 'capability_routes', 'routing_law', 'reference_succession',\n    'reference_models', 'family_word_excluded_models', 'service_tier'];" in RUNTIME and "kind: 'capability'" in RUNTIME and
      "routeClass: CAPABILITY_CLASS" in RUNTIME and "const cheaper = typeof cheapUSD === 'number' && typeof referenceUSD === 'number' && cheapUSD < referenceUSD;" in RUNTIME and
      "const ladder = writer ? null : {source: 'tier', admitted_by: CAPABILITY_SOURCE, category," in RUNTIME and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-capability-routes.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-capability-routes.test.mjs").is_file(),
      "change 3: a deep node with a local domain binds a capability row uncertified, beside a runnable, dearer reference; release-gated")
check("CAPABILITY_BASIS" in (ROOT / "scripts/route-replay.mjs").read_text() and
      "capability_delivery_without_screen_pass" in (ROOT / "scripts/route-replay.mjs").read_text(),
      "change 3: route-replay audits the capability basis (screened read-only, unchecked writer)")
# Build 449 (DESIGN-9 section 3): v4's approved band definitions; review of 449 (skl1): under the routing law the
# skills call (the reader names DESIGN-9's skills) replaces the domain call; the intent call runs before it.
check('public static let promptVersion = "local_cls_v5_read1_sub2"' in classifier_source and
      # DESIGN-4 §9: the enum call is build 441's v2 schema; the domain is its own call (with the owner's ASR hints, §3).
      'public static let schemaJSON = #"{"type":"object","properties":{"task_type":{"type":"string","enum":["explain","design","write","action","chat"]},"difficulty":{"type":"string","enum":["light","standard","deep"]},"needs_tools":{"type":"string","enum":["none","current_facts","workspace","execution"]}},"required":["task_type","difficulty","needs_tools"]}"#' in classifier_source and
      'public static let domainSchemaJSON = #"{"type":"object","properties":{"domain":{"type":"string","enum":["knowledge","science","math","coding","writing","tool_use","general"]}},"required":["domain"]}"#' in classifier_source and
      "} else if !needsDomain(answer, request: text, readsSkills: readsSkills) {" in classifier_source and
      "let hints = LocalClassifierHints.load(home: home)" in MAIN and "hints: hints.hints, statusHeard: statusHeard," in MAIN and
      # Build 447: the intent call under the routing law only.
      "readsIntent: readsIntent," in MAIN and "readsSkills: readsIntent," in MAIN and "if needsIntent(answer, readsIntent: readsIntent) {" in classifier_source and
      # Ship round of 449: under the law the reading is ONE call (task, band, tools, skills, intent), before
      # the non-law enum path; a read self-test is confirmed by the dedicated intent call.
      classifier_source.index("if readsSkills {") < classifier_source.index("let call = ask(model)") and
      "try await askReading(model)(readingSystemPrompt, domainMessage(text, hints: hints))" in classifier_source and
      "confirming ? try await askIntent(model)(intentSystemPrompt, userMessage(text))" in classifier_source and
      'home.appendingPathComponent(".os1/local-classifier/asr-hints.json")' in (ROOT / "Sources/OS1Context/LocalClassifierHints.swift").read_text() and
      "static let deepFloorPatterns = [" in profile_source and "let difficulty: Difficulty = quality || deepFloor(request) ? .deep : read" in profile_source and
      # Review of 442: the floor reads a proof, derivation or rigour asked for, never 증명사진 or 전자기 유도.
      '#"증명\\s*(?:을|를)?\\s*(?:좀\\s*)?(?:해|하|할|합|과정)"#' in profile_source and
      "input.capabilityTable = ModelCapabilityTable.compiled" in catalog_profile and
      catalog_profile.index("input.capabilityTable = ModelCapabilityTable.compiled") < catalog_profile.index("input.now = Date()") and
      # Build 446 (DESIGN-5 §A.8): unless the local reading cleared a thing's
      # 최고 성능 or the owner's own thinking; the 442 phrasings stay floors.
      "!RequestProfile.ownerAsksForReference(input.request, profile: input.requestProfile) else { return nil }" in BUILDER and
      "asksForReference(request) && (!(profile?.cleared(\"quality\") ?? false) || asksForReferenceFloor(request))" in profile_source and
      # Review of 442: think-hard and strongest-model wording in any common word order keeps the reference.
      "public static func asksForReference(_ request: String) -> Bool {" in profile_source and
      "if asksForStrongest(request) { return true }" in profile_source,
      "change 3: prompt v3 domain, the deep floor, and the host's capability routes (never with strongest-model words)")
# Review of 442: a capability row binds only beside its OWN pool's runnable reference.
check("const homeReference = new Map(pools.map(pool => [pool, best(referenceOf(pool))]));" in RUNTIME and
      "const options = fresh.filter(option => homeReference.get(option.pool) !== null);" in RUNTIME and
      "const target = chosen ? homeReference.get(home) : null;" in RUNTIME and
      "!options.length ? 'requires_runnable_reference' :" in RUNTIME,
      "change 3 review: a capability row binds only beside its own pool's runnable reference (never another pool's)")
# DESIGN-4 (lead decision 2026-10-28): misread-robust choice, the live
# reference check, standard answers, the 4B domain exclusion and ASR hints.
choice_source = (ROOT / "Sources/OS1Context/CapabilityChoice.swift").read_text()
check("public static func routes(profile: RequestProfile, request: String, table: ModelCapabilityTable," in choice_source and
      "return make(domain.rawValue, .narrowCorroborated, id, rows)" in choice_source and
      "return make(domain.rawValue, .writingDeliverable, nil, table.rows(for: .writing))" in choice_source and
      'if domain == .coding && deep && !codeMaterialSignals.isDisjoint(with: profile.signals) { return "coding_code_material" }' in choice_source and
      "return CapabilityChoice.routes(profile: profile, request: input.request, table: table, priceBasis: basis)" in BUILDER and
      "routes.choice === 'narrow_corroborated' && !inBroad ? 'capability_narrow_corroborated:' + routes.marker :" in RUNTIME and
      "const staleTokens = listed.length > fresh.length ? ['capability_table_stale'] : [];" in RUNTIME and
      # Stage 5: the table's references are per family (a pool may be one account's instance).
      "liveReference(pool) !== routes.references[poolFamily(pool.pool)]" in RUNTIME and
      "input.priceTableSHA256 = activePrices.sha256" in MAIN,
      "DESIGN-4: broad/narrow/writing choice in the host, choice tokens and the live-reference/price-basis check in Core")
check("public static func readsDomain(model: String) -> Bool {" in classifier_source and
      "domain = domainRead ? Domain(rawValue: local.domain.rawValue) : nil" in profile_source and
      '(domainRead ? [] : ["llm_domain_unqualified"])' in profile_source,
      "DESIGN-4 §4: only a model qualified to read the domain names one (the 4B domain is ignored, recorded)")
check('case "capability":' in MAIN and "ModelCapabilityTable.compiled.summary()" in MAIN and
      "os1 capability show [--json]" in MAIN and "try ModelCapabilityTable.selfTest()" in MAIN,
      "change 3: `os1 capability show` prints the compiled table; os1 self-test checks it")
check('"공식 벤치마크상 기준 이상 · 이 답의 품질은 미검증"' in APP and '$0.hasPrefix("admitted_capability_")' in APP,
      "change 3: the App labels a capability route benchmark-qualified and unverified")

# Build 380 regression: gateway-spawned os1 lacked USER, so Claude's Keychain
# sign-in looked signed out on every live catalog.
check("LoginIdentityEnvironment.applyToCurrentProcess()" in MAIN.split("static func main() async {", 1)[1][:600],
      "os1 fills USER/LOGNAME before any command or provider probe")
check("LoginIdentityEnvironment.missing(in: env" in CLIENT and "env[\"OS1_RCC_STATE_ROOT\"]" in CLIENT,
      "gateway process environment carries USER/LOGNAME for its native children")
check("'USER', 'LOGNAME'" in PLUGIN, "bridge forwards USER/LOGNAME to native children")

# Build387: existing route-all semantics move into the pure compiler, after
# Core accepted the original request. Availability belongs to the later catalog.
COMPILER = (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text().split("public enum RCCCoreRoutingCompiler {", 1)[1]
check("RouteAllIntent.namesLocalRoute(request)" in COMPILER and "RouteFanout.plan(request)" in COMPILER and
      "RouteAllIntent.namedParts(request)" in COMPILER and "RouteAllIntent.order(request)" in COMPILER and
      "RouteAllIntent.plan(order, available: RouteAllIntent.surfaceOrder)" in COMPILER,
      "Core compiler preserves named/all grammar and all intended surfaces, without prefiltering by health")
check("bestEffort: true" in COMPILER and "explicit_routes_best_effort" in RUNTIME and
      "export function admittedTask(snapshot)" in RUNTIME and "unavailable.length === effective.length" in RUNTIME and
      "routeAllSkippedNotice(result.skippedRoutes)" in MAIN,
      "Core keeps best-effort route-all skipping visible and separate from mandatory named routes")
check("return result(.hold" in COMPILER and "if let hold = order.hold" in COMPILER and
      "snapshot.state = 'held'; snapshot.error = resolution.reason" in RUNTIME,
      "recognised missing/unsafe payload is held within Core before any worker dispatch")
check("LocalRouterBridge.localModelReady()" in catalog_fn and "input.localModel = .init(ready: ready, at: Date())" in catalog_fn and
      catalog_fn.index("LocalRouterBridge.localModelReady()") < catalog_fn.index("input.now = Date()") and
      "$0.surface == .local" in catalog_fn,
      "the local row's availability is a live probe taken only for an explicit local route, before the freshness instant")
check("static func localRow(" in BUILDER and 'input.explicitRouteSurfaces?.contains("local") == true' in BUILDER,
      "the builder emits a local row only for an explicit local route")
check("execute: (ticket, signal) => local(ticket) ? executeLocal(ticket, signal) :" in PLUGIN and
      "localModelExecutor({stateDir," in PLUGIN and
      "complete: request => plannerScope.runInAsyncScope(() => api.runtime.llm.complete(request))" in PLUGIN and
      "purpose: LOCAL_WORKER_PURPOSE" in PLUGIN,
      "a local route runs on the planner's model in the service scope; every other route keeps the native adapter")
check("if (explicitRoute?.surface === 'local')" in RUNTIME and "'local_agent_node_not_explicit'" in RUNTIME and
      # Build 446 (DESIGN-5 §B): the host's one local model, a live binding
      # the plugin configures from its config; Core writes no model name.
      "export { LOCAL_MODEL as LOCAL_WORKER_MODEL, configureLocalModel } from './resource-usage.mjs';" in RUNTIME and
      "'qwen" not in RUNTIME and "'qwen" not in PLUGIN and
      "if (api.pluginConfig?.local_model !== undefined) configureLocalModel(api.pluginConfig.local_model);" in PLUGIN,
      "Core binds the local model only for an explicit local route")
# Existing interpreter semantics remain a deterministic candidate gate. The
# production local completion now belongs to Core, not the legacy test helper.
INTERPRETER = (ROOT / "Sources/OS1Context/RoutingOrderInterpreter.swift").read_text()
check("RoutingOrderInterpreter.screen(request, hasAttachments: false)" in COMPILER and
      "RoutingOrderInterpreter.decode(modelAnswer)" in COMPILER and
      "RoutingOrderInterpreter.verify(answer, facts: facts)" in COMPILER and
      COMPILER.index("if let order = RouteAllIntent.order(request)") <
      COMPILER.index("RoutingOrderInterpreter.screen(") and
      "model_schema_json" in COMPILER and "RoutingOrderInterpreter.schemaJSON" in COMPILER,
      "same strict recipient/payload verifier runs after grammar and preserves exact schema literal")
check("assertLocalModelCompletion(response, 'intent_local_model_receipt_invalid')" in PLUGIN and
      "native('rcc-intent', {schema: 1, task, answer}, combined)" in PLUGIN and
      "function deriveIntentTask(" in RUNTIME and "resolutionSHA256(modelAnswer: String?)" in COMPILER,
      "Core's candidate is independently compiled and bound before native execution")
check("try await routingOrderInterpreterHostSelfTest()" in MAIN and "try RoutingOrderInterpreter.selfTest()" in MAIN,
      "the interpreter's gate and host wiring run in os1 self-test with canned answers")
app_route_selection = section(APP, "private func requestedProvider(", "/// The owner's explicit retry")
# Release 6d fix round (fix design T1a-D1): the App's predicate moved to ProviderRequest.routesPerPart, which the App,
# threadDirected and the gate read; the App's routesPerPart delegates to it.
PROVIDER_REQUEST = (ROOT / "Sources/OS1Context/ProviderRequest.swift").read_text()
check("ProviderRequest.routesPerPart(request)" in app_route_selection and
      "RouteAllIntent.plan(request, available: RouteAllIntent.surfaceOrder) != nil" in
      section(PROVIDER_REQUEST, "public static func routesPerPart(", "static func terraReadings(") and
      "RouteAllIntent.recognizes(request)" not in app_route_selection,
      "the app runs a supported route-all order on Auto; a held one keeps its tile (T1a: one predicate, ProviderRequest.routesPerPart)")
check("if (signals.some(value => value.aborted)) record.error = 'local_model_completion_aborted';" in PLUGIN and
      "'local_model_completion_failed'" in PLUGIN and "'native_outcome_uncertain_preserved'" not in
      section(PLUGIN, "export function localModelExecutor(", "async function readExactNativeReceipt("),
      "a failed or cancelled local completion is a finished no-effect turn, never an uncertain one")


# 413: staging is native execution custody inside the same task, not a second planner.
check(native.index("stagedTransaction = try RCCStagedWriterTransaction.prepare(") <
      native.index("workspace = transaction.stage.path") <
      native.index("localQualityProfile = try RCCNativeLocalQualityProfile(") <
      native.index("let execution = try await"),
      "actual native workspace/profile bind the private stage before any execution")
check("transaction.stageAssessment(artifact: a)" in native and
      "let finalArtifact = try transaction.mapped(execution.artifact)" in native and
      "ticket: t, artifact: finalArtifact," in native and
      "try RCCRuntimeContract.validate(prospective)" in native,
      "immutable stage checker and original-contract witness both precede applied receipt")
check('record.error = descriptor.state == .discarded ? "native_staged_writer_discarded" : "native_staged_writer_held"' in native,
      "only exact host discard can signal clean-reference replay; unknown state stays held")

check("delegatedOneShotSession: stagedTransaction != nil || isolatedHome || rccDelegatedSessionOneShot(" in native and
      "step.nativeSessionEphemeralWorkspace = true" in native and "checkStep.nativeSessionEphemeralWorkspace = true" in native and
      "step.nativeSessionEphemeralWorkspace != true &&" in APP and
      '!nativeSessionRebinds(ephemeralAnswer, bound: nil)' in APP,
      "disposable staged workspaces never seed or replace native conversation continuity, including first session")
# 414: explicit shared /tmp deny is part of the exact native capability.
QUALITY = (ROOT / "Sources/OS1/TaskQualityRuntime.swift").read_text()
local_profile = section(QUALITY, "final class RCCNativeLocalQualityProfile:", "func rccNativeLocalQualityProfileSelfTest()")
fixed = section(local_profile, "var fixedOverrides:", "static func rowsEmpty(")
verify = section(local_profile, "func verifyConfiguration(", "func verifyThread(")
check('\\\":slash_tmp\\\"=\\\"deny\\\"' in fixed and 'filesystem[":slash_tmp"] as? String == "deny"' in verify and
      '[":minimal", ":slash_tmp", workspace, scratch, "glob_scan_max_depth"]' in verify,
      "shared slash-tmp is explicitly denied and actual effective access must be the exact deny string")
check('Self.toml(scratch))=\\\"write\\\"' in fixed and 'filesystem[scratch] as? String == "write"' in verify and
      'ticket.selectedConfig.scope == .readOnly ? "read" : "write"' in fixed,
      "explicit shared-temp deny preserves exact private scratch write and declared workspace scope")
check('"bypass_hook_trust=false"' not in fixed and 'config["bypass_hook_trust"] as? Bool != true' in verify and
      'params["config"] = ["bypass_hook_trust": false]' in MAIN,
      "ignored process override removal keeps owned-thread hook-trust bypass false and rejects an exposed true setting")
check('"missing shared slash-tmp deny cannot pass a local-only profile"' in QUALITY and
      '"slash-tmp deny must be exact native string, not weaker/unknown/structured access"' in QUALITY and
      '"read-only profile keeps shared-temp denied and only exact private scratch writable"' in QUALITY,
      "native profile fixtures cover missing/retyped deny and legitimate writer/read-only scratch controls")
staged = (ROOT / "Sources/OS1/RCCStagedWriterTransaction.swift").read_text()
check("Run file-relative tests from their actual containing directory" in staged and
      "Prefer inline commands for temporary helpers" in staged and
      "Only when the original task permits temporary helper files" in staged and
      "native private $TMPDIR" in staged and
      "A writable scratch capability does not expand the original task scope" in staged,
      "staged directives preserve real cwd and original task permission despite native private scratch access")
# 415: existing typed source handoff must reach actual native input.
source_delivery = section(MAIN, "struct RCCNativeSourceDelivery {", "func providerPrompt(current:")
source_catalog = section(MAIN, "private func rccNativeCatalog(", "private func rccContinuationParent(")
source_ingress = section(MAIN, "func runOpenClawRCCTask(", "let data = try RCCRuntimeContract.encode(request)")
check("RCCBoundSourceInput.materialRefs(context: context)" in MAIN and "rccBoundSourceMaterialRefs(request: prompt, context: context)" in source_ingress,
      "ingress includes only existing typed bound source identities beside images")
check("RCCBoundSourceInput.prefix" in source_catalog and "== Set(bound)" in source_catalog,
      "catalog independently prevents erased/forged bound-source presence before provider probes")
check("RCCBoundSourceInput.selected(context: context, contextRefs: contextRefs)" in source_delivery and "loadSource(ref, store: store)" in source_delivery,
      "source delivery resolves only the same handoff selected references using existing immutable loader")
check("requireComplete: true" in source_delivery and 'payload.contains("Content omitted from this prompt budget.")' not in source_delivery,
      "strict typed renderer budget, never untrusted source text, determines complete supply")
check('leaf: "source-input-receipts"' in source_delivery and '"backend_inclusion_verified": false' in source_delivery and '"semantic_quality_verified": false' in source_delivery,
      "private source receipt reuses native custody and attests prepared binding only")
check("sourceDelivery.byteCount" in native and "sourceUTF8Bytes: sourceDelivery.byteCount" in native and
      "r2Evidence: sourceDelivery.payload" in native and "preloadedR2Evidence: sourceDelivery.evidence" in native,
      "actual source bytes count toward authorization input and reach provider source DATA and instructions")
check("ownerAllowedSources" in native and "isSubset(of: ownerAllowedSources)" in native,
      "native transport independently honors source detachment and narrow check-in authority")
check("rccUsesLegacySourceOutputCheck(preloadedR2Evidence)" in MAIN and "rccUsesLegacySourceOutputCheck($0)" in MAIN and
      "rccSnapshotOnlySource(preloadedR2Evidence) || chatLane" in MAIN,
      "new source mode keeps ordinary readonly tools and avoids unrelated legacy R2 lexical refusal; old mode stays gated")
check("(exactAnswer ? \"\" : SourceTransformationContract.instructions)" in MAIN and
      'case "self-test-source-input":' in MAIN and "try rccBoundSourceDeliverySelfTest()" in MAIN,
      "source transformation policy uses existing native instruction channel, clean exact-answer path, and actual private-store fixtures")

# K13: C3 native sub-agent parity is withdrawn. Every Core-dispatched native
# attempt runs managed, and the contract refuses the reserved flag on every
# surface until a native adapter enforces typed delegation before dispatch.
TICKET_CONTRACT = (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text()
check("ParallelAgentRuntime.$managedDelegation.withValue(true) {" in native and
      "withValue(t.allowNativeSubagents" not in MAIN,
      "the RCC native adapter hard-wires managed delegation; a ticket flag never turns it off")
check("if value.allowNativeSubagents == true { throw Rejection.invalidConfiguration }" in TICKET_CONTRACT,
      "ticket validation refuses allow_native_subagents=true on every surface (K13)")
check("allow_native_subagents" not in RUNTIME and "delegation:" not in RUNTIME,
      "Core never emits the reserved delegation flag or a delegation object")

# K12: result contract v2. The version is a request key on both sides (the
# Swift rcc-intent and rcc-catalog operations decode every Core task through
# requestShape), both sides negotiate the same versions, and the wire result
# gate is the same on both sides: a failed, held or cancelled task carries a
# result only as a typed v2 partial.
check('"routing_intent_policy_version", "result_contract_version"], [' in TICKET_CONTRACT and
      'case resultContractVersion = "result_contract_version"' in TICKET_CONTRACT,
      "Swift Request and requestShape accept result_contract_version (K12)")
check("'result_contract_version', ...(allowCoreRouting ? ['core_routing'] : [])" in RUNTIME and
      "const RESULT_CONTRACT_VERSIONS = new Set([1, 2]);" in RUNTIME and
      "public static let resultContractVersions: Set<Int> = [1, 2]" in TICKET_CONTRACT,
      "JS validateTask and Swift validate(Request) accept the same result contract versions (K12)")
check('"native_summaries", "partial"], ["partial": partialShape])' in TICKET_CONTRACT and
      "result: publicResult(snapshot)," in RUNTIME and
      "const PARTIAL_RESULT_STATES = new Set(['failed', 'held', 'cancelled']);" in RUNTIME and
      "(result.partial != nil && [.failed, .held, .cancelled].contains(value.state))" in TICKET_CONTRACT,
      "the public result gate matches validate(Snapshot): failed/held/cancelled only as a v2 partial (K12)")

# K14: an unclassified offered model is an informational exclusion, never a
# hold. Both allowlists (and their informational subsets) are one set; every
# model the bundled server config signs is classified, so today's catalogs
# emit no unclassified_model; the notice reaches the per-delivery channel.


def string_set(text, start):
    body = section(text, start, "]")
    return set(re.findall(r"['\"]([a-z0-9_.\-]+)['\"]", body))


check("const MAX_LAW_CANDIDATES = 1024" in RUNTIME and "options.slice(0, MAX_LAW_CANDIDATES)" not in RUNTIME and
      "public static let maximumCandidates = 1024" in BUILDER and "value.candidates.count <= 1024" in TICKET_CONTRACT,
      "client catalogs and law evaluator preserve all 1024 rows")
check("quota_evidence" in RUNTIME and "quota_evidence" in TICKET_CONTRACT and "quota_evidence" in BUILDER and
      "input.unprofiledNativeModels[\"claude\"]" in MAIN,
      "bind-time quota origin and coverage-only raw native inventory are wired")
JS_REASONS = string_set(RUNTIME, "const EXCLUSION_REASONS = new Set([")
SWIFT_REASONS = string_set(TICKET_CONTRACT, "public static let reasons: Set<String> = [")
# Owner order 2026-11-05: probes_deferred, a host build bound without its
# provider probes (a zero-model first reading); Core binds the full catalog
# before it plans anything but that local answer.
# Release 6b fix round 2 (S6-L33): claude_pins_unverified, every Claude profile while the pins do not verify.
# Release 6b fix round 3 (S6-L52): claude_pins_verifying, the same while their verification has not finished.
check(JS_REASONS == SWIFT_REASONS and "unclassified_model" in JS_REASONS and "probes_deferred" in JS_REASONS and
      len(JS_REASONS) == 18 and {"unprofiled_native_model", "quota_evidence_expired", "claude_pins_unverified",
                                 "claude_pins_verifying"} <= JS_REASONS,
      "JS EXCLUSION_REASONS and Swift Exclusion.reasons are the same set (K14)")
check(string_set(RUNTIME, "const INFORMATIONAL_EXCLUSIONS = new Set([") ==
      string_set(TICKET_CONTRACT, "public static let informational: Set<String> = [") == {"unclassified_model", "unprofiled_native_model"},
      "the informational reason subset is the same on both sides (K14)")
check("(catalog.exclusions === undefined || validInformationalExclusions(catalog))" in RUNTIME and
      "(catalog.exclusions ?? []).some(item => !INFORMATIONAL_EXCLUSIONS.has(item.reason))" in RUNTIME and
      "value.exclusions?.contains(where: { !Exclusion.informational.contains($0.reason) }) == true" in TICKET_CONTRACT and
      'for exclusion in exclusions where exclusion.reason == "unclassified_model"' in TICKET_CONTRACT,
      "unclassified requires offered tier-less rows; neither coverage flag explains an empty catalog")
tier_names = set(re.findall(r'"([^"]+)"\s*:\s*\.', table))
known_untiered = set(re.findall(r'"([^"]+)"', section(TIERS, "public static let knownUntiered: Set<String> = [", "]")))
# Evidence 20261116 (owner order 2026-11-16): gpt-6.1-terra is signed (six
# cx_61terra_* profiles) and known-untiered, so the law never binds it.
# Stage 3a (2026-11-17): the route core authorizes Terra's tuples (policy v68),
# so it is no longer pending; it stays known-untiered (named-only) until stage
# 3b, as do the new signed models gpt-6.2-astra, gpt-6.2-sol, claude-fable-5-2
# and claude-haiku-5-5.
# Stage 6 (S6-1, 2026-11-22): + the Mythos guard (no consumer plan, no profile; known if a CLI lists it); G6-T moved
# gpt-6-sol, gpt-5.6-sol and gpt-5.6-luna to the tier table (gpt-5.6-terra stays known untiered).
# Stage 6b (S6-1/S6-2, 2026-11-23): + the seven Claude legacy models, known untiered first (C3); G6-T (C6) moved
# claude-fable-5 to the tier table (frontier); the six Opus and Sonnet legacy models stay known untiered.
# Release 8r (2026-12-11): + gpt-6.3-astra, named-only like gpt-6.2-astra (8R-L1, an interim state).
CLAUDE_LEGACY_6B = {"claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
                    "claude-sonnet-5", "claude-sonnet-4-6"}
check(len(known_untiered) == 21 and not (known_untiered & tier_names) and "gpt-5.6-terra" in known_untiered and
      not ({"gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-luna"} & known_untiered) and
      {"gpt-6.1-terra", "gpt-6.2-astra", "gpt-6.2-sol", "claude-fable-5-2", "claude-haiku-5-5", "gpt-6.3-astra"} <= known_untiered and
      {"claude-mythos-5", "claude-mythos-5-1", "claude-mythos-5-2"} <= known_untiered and
      CLAUDE_LEGACY_6B - {"claude-fable-5"} <= known_untiered and "claude-fable-5" in tier_names and
      re.search(r'"claude-fable-5":\s*\.frontier', table) is not None,
      "the known untiered set is explicit data, disjoint from the tier table (K14)")
# Stage 6 (S6-3, 2026-11-22): a family word alone never binds a legacy model, at both family sites (v2 and
# the legacy reading); an exact id or a version-qualified name does.
legacy_from_family = set(re.findall(r'"([^"]+)"', section(TIERS, "public static let legacyFromFamilyWords: Set<String> = [", "]")))
alias_pins = set(re.findall(r'"([^"]+)"', section(TIERS, "public static let claudeAliasPins: [String: String] = [", "]")))
check({"gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"} <= legacy_from_family and
      {"claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-4-5-20251001"} <= alias_pins and
      not (legacy_from_family & alias_pins) and  # tiered or not (a legacy model may enter the tier table)
      "gpt-daybreak-blue-latest" not in legacy_from_family and "claude-haiku-4-5-20251001" not in legacy_from_family and
      "if let family = v2.modelFamily, ModelTiers.legacyFromFamilyWord(profile.model, family: family) { return .intentFiltered }" in BUILDER and
      "if let family = constraint.modelFamily, ModelTiers.legacyFromFamilyWord(profile.model, family: family) { return .intentFiltered }" in BUILDER,
      "a family word alone never selects a legacy model, in the v2 and the legacy reading (S6-3)")
PRODUCTION = json.loads((ROOT / "Config/production.json").read_text())
signed = {profile["model"].split("[", 1)[0] for profile in PRODUCTION["execution_profiles"].values()
          if profile.get("provider") in ("codex", "claude")}
# Lead decision D-C (2026-11-17): a signed model the deployed route core does
# not authorize yet is offered in no catalog, Auto, named or an explicit route
# test, and an owner request naming it falls back instead of holding; enabling
# it is removing it from the set. Stage 3a (2026-11-17): the route core
# authorizes every signed tuple (gpt-6.1-terra since v68, the 22 stage-3a
# tuples with v69), so the set is empty; the mechanism stays for the next model.
pending_route_core = set(re.findall(r'"([^"]+)"', section(TIERS, "public static let pendingRouteCore: Set<String> = [", "]")))
# Review fix 1 (D5): the set is injectable (builder Input, default the
# production set) so the fallback stays under test with a fixture-local set.
FIXTURE = (ROOT / "Tests/OS1ContextTests/RCCNativeCatalogBuilderFixture.swift").read_text()
check(pending_route_core == set() and
      "if ModelTiers.isPendingRouteCore(profile.model, in: input.pendingRouteCore) { return .skip }" in BUILDER and
      "public var pendingRouteCore: Set<String> = ModelTiers.pendingRouteCore" in BUILDER and
      'let pending: Set<String> = ["gpt-6.1-terra"]' in FIXTURE and "value.pendingRouteCore = pending" in FIXTURE and
      "let constrained = try build(input, intent: intent, v2: v2, namedPending: named)" in BUILDER and
      'excluded[provider, default: [:]]["model_unavailable", default: 0] += count' in BUILDER,
      "a signed model pending route-core deployment is in no catalog and never holds a request that names it (D-C)")
check(signed and signed <= tier_names | known_untiered,
      "every model the bundled config signs is classified, so no production catalog emits unclassified_model: " +
      ", ".join(sorted(signed - tier_names - known_untiered)))
check('excluded[provider, default: [:]]["unclassified_model"] = unclassified.count' in BUILDER and
      "ModelTiers.classification(of: $0.model) == .unclassified" in BUILDER,
      "the builder reports unclassified offered models, informational only (K14)")
review = section(MAIN, "if let review = RCCRuntimeContract.referenceReviewNotice(result) {", "}")
check("routingNotices.append(review)" in review and "RuntimeActivity.emit(.routing, publicText: review)" in review and
      "export function referenceReviewReason(" in RUNTIME and "const review = referenceReviewRequired(snapshot.catalog);" in RUNTIME and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-unclassified-model.test.mjs"' in RELEASE,
      "every model-backed delivery while an unclassified model is offered carries the reference review notice (K14)")

# Build 446 (DESIGN-5, owner order 2026-10-29).
SELECTION = (ROOT / "Sources/OS1Context/LocalModelSelection.swift").read_text()
INSTALLER = (ROOT / "scripts/install-local-verified.mjs").read_text()
FLEET = (ROOT / "Sources/OS1/Fleet.swift").read_text()
USAGE = (PLUGIN_ROOT / "resource-usage.mjs").read_text()
check("public static func clearance(_ keyword: RequestProfile, request: String," in profile_source and
      "if let rules = clearance(k, request: request, local: local) {" in profile_source and
      "!s.contains(\"soft_status\") || local.subject == .other else { return nil }" in profile_source and
      "floorWorkRail(keyword) || floorWorkspaceRail(keyword) ||" in profile_source and
      "rccClearedChatLane(objective: objective, hasSource: hasSource, profile: profile)" in MAIN and
      "shellFloor: promptShellFloor(request.request))" in MAIN and
      "input.requestProfile?.cleared(\"status\") == true" in BUILDER,
      "446 A: one clearance in RequestProfile.combine; floors stand; the chat lane, the card and the owner decision read it")
check('.init(name: "qwen3.5:9b", digest: "56671c2ab9385f9cfcb404638e32cd62d88e3501d44822208363c010179a3c90",' in SELECTION and
      "bytes: 6_550_825_550, minimumMemoryBytes: 16 * gibibyte)," in SELECTION and
      "public static let contextTokens = 32_768" in SELECTION and
      "public static var localWorkerModel: String { LocalModelSelection.active.name }" in BUILDER and
      'bridgeEntry["config"] = ["bounded_auto": true, LocalModelSelection.pluginConfigKey: OpenClawAgentController.model]'
          in (ROOT / "Sources/OS1/LocalRouterBridge.swift").read_text() and
      "export let LOCAL_MODEL = null;" in USAGE and "export function configureLocalModel(name) {" in USAGE and
      "'qwen" not in (PLUGIN_ROOT / "local-plan-planner.mjs").read_text() and "'qwen" not in USAGE and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-model-one-name.test.mjs"' in RELEASE,
      "446 B: one local model per machine; the host's name flows to the catalog, the gateway, the plugin, Core and the planner")
check("run('/usr/bin/ditto', ['--clone', source, stageApp]);" in INSTALLER and
      "spawnSync(cp, ['-c', '-n', ...sources, directory + '/']," in INSTALLER and
      "if (cloning) cloning = cloner(chunk.map(file => file.sourceFile), directory);" in INSTALLER and
      "else streamPagingFile(file.sourceFile, file.destination);" in INSTALLER and
      'guard let copied = try? commandOutput(copier, ["-c", "-R", template.path, destination.path], timeout: 600), copied.0 == 0,' in FLEET and
      'case "storage":' in MAIN and "StorageReport.make()" in MAIN,
      "446 C: new recovery and Fleet copies are APFS clones with a byte-copy fallback; os1 storage report is read-only")
# Review of build 446.
check("canClone: (URL, URL) -> Bool = fleetVolumeClones) -> Bool {" in FLEET and
      "guard canClone(templates, destination.deletingLastPathComponent()) else { return false }" in FLEET and
      ".volumeSupportsFileCloningKey" in FLEET,
      "446 review: a Fleet job takes a template copy only on one cloning volume; otherwise the hard-linked mirror clone")
check("var workspace = surface.forcesChatLane ? try sourceAnswerWorkspace()" in MAIN,
      "446 review: a cleared request's tool-free chat lane runs in the answer workspace, never the conversation workspace")
check('"local_model": {' in (PLUGIN_ROOT / "openclaw.plugin.json").read_text() and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-plugin-config-validates.test.mjs"' in RELEASE,
      "446 review: the plugin manifest declares local_model; the pinned OpenClaw validates the gateway config (release-gated)")
check("installed.contains(active.name) ? active.name : nil" in (ROOT / "Sources/OS1Context/LocalRequestClassifier.swift").read_text() and
      "loopbackInventory(timeout: timeout).map(LocalModelSelection.pinnedInventoryNames)"
          in (ROOT / "Sources/OS1/LocalRouterBridge.swift").read_text(),
      "446 review: the classifier and the warm-keeper ask the machine's one selected model at its pinned digest")

# Build 447 (DESIGN-8, owner-approved direction 2026-10-29): one routing law.
# The compiled table's bytes are the resource, Core's embedded literal and the
# pin on both sides; Core's engine prices every admissible candidate in real
# quota and binds the argmin; the host reads every Auto request locally and
# carries the raw reading; routing_policy=law_446 is the rollback. Release-gated.
law_resource = (ROOT / "Resources/routing-law-table.json").read_bytes()
law_sha = hashlib.sha256(law_resource).hexdigest()
law_swift = (ROOT / "Sources/OS1Context/RoutingLaw.swift").read_text()
law_literal = section(RUNTIME, "const ROUTING_LAW_TABLE_TEXT = ", "export const ROUTING_LAW_TABLE_SHA256")
check(f'public static let tableSHA256 = "{law_sha}"' in law_swift and
      f"export const ROUTING_LAW_TABLE_SHA256 = '{law_sha}';" in RUNTIME and
      json.loads(law_literal.rstrip().rstrip(";")) == law_resource.decode().rstrip("\n") and
      (ROOT / "scripts/routing-law-table.mjs").is_file() and (ROOT / "scripts/routing-law-policy.json").is_file() and
      all((ROOT / f"scripts/routing-law-{name}-20261029.json").is_file() for name in ("evidence", "ledger", "audits")) and
      (ROOT / "scripts/routing-law-quota-20261117.json").is_file() and
      (ROOT / "scripts/routing-law-quota-20261117-fix1.json").is_file() and (ROOT / "scripts/routing-law-kappa-20261117.json").is_file() and
      'node "$script_dir/routing-law-table.mjs" check' in RELEASE,
      "447: the routing-law table is the compiler's bytes from committed inputs, pinned in Resources, Core and Swift; release-checked")
check("export const ROUTING_POLICIES = Object.freeze(['law_446', 'law_447']);" in RUNTIME and
      "function lawAdmission(node, task, catalog) {" in RUNTIME and
      "export function lawExpectedQuota({q, price = 1, pFail = 0, escalationQ = 0, escalationPrice = 1}) {" in RUNTIME and
      "export function lawPoolPrice(catalog, pool, now, rowRemaining = null) {" in RUNTIME and
      "lawServiceTierRate(table, candidate, lawRowRate(catalog, table, candidate, now, remainingOf(candidate.quota_pool))," in RUNTIME and
      "return price !== null && Number.isFinite(price) ? q * price : null;" in RUNTIME and
      # Build 449 (DESIGN-9 section 4.1): the tiers are the reading's skills at its band (a long agentic build is C3).
      "export function lawTiers(table, family, reading = null, agentic = false, subjective = false) {" in RUNTIME and
      "export function lawPFail(table, candidate, family, reference = null, learned = null) {" in RUNTIME and
      # Round 3 of the 448 review (decision 2): a read-only row with evidence is
      # priced on the runtime's structural screen, from its own pool reference.
      "let pFail = Math.min(1, lawScreenPFail(table, candidate, inherits, learned, screenPrior));" in RUNTIME and
      "export function lawScreenPriorMean(table, judged, pool, expected, learned = null) {" in RUNTIME and
      "export function lawScreenPFail(table, candidate, reference = null, learned = null, priorMean = null) {" in RUNTIME and
      "writerNextOf" not in RUNTIME and
      "if (gap && audit?.verdict === 'pass' && audit.admits === true) return {form: 'c', tiers: rows, gap: false, residual, audit: audit.id, excess: 0};" in RUNTIME and
      "function lawHostNeedsTools(task, catalog) {" in RUNTIME and "function lawRateNote(why, task, catalog, now) {" in RUNTIME and
      # Round 3 (decision 4), review of round 3: under the law (a valid
      # routing_law) a class certificate decides no node at all.
      "!validRoutingLaw(catalog?.routing_law))\n    return {class: 'certified'" in RUNTIME and
      "certifiedTupleRuns" not in RUNTIME and
      'node "$script_dir/routing-law-replay.mjs" --owner-gate "$script_dir/fixtures/routing-law-owner-questions.json"' in RELEASE and
      # Ship round of 449 (round 5, D1): every hypothesis of the reading is weighed in expectation (lawReadEvidence),
      # a tool-less surface's tool-need hypotheses as total failures. Stage 5 fix round 1 (F11): the ledger
      # correction takes the pool's own listed reference, else its family's (an instance whose reference row its
      # own quota removed); one account: its own listed reference, as before.
      "family === 'P' ? null : family, learned, {toolless: surfaceKind(candidate.surface) !== 'agent'}), candidate,\n            familyListedReferenceOf(option.pool.pool)?.candidate ?? null);" in RUNTIME and
      "const familyListedReferenceOf = pool => listedReferenceOf(pool) ??\n      pools.filter(entry => entry.pool !== pool && poolFamily(entry.pool) === poolFamily(pool))\n        .map(entry => listedReferenceOf(entry.pool)).find(row => row !== null) ?? null;" in RUNTIME and
      "headroom_threshold" not in RUNTIME.replace(section(RUNTIME, "const ROUTING_LAW_TABLE_TEXT = ", "export const ROUTING_LAW_TABLE_SHA256"), "") and
      "|| lawAnswersLocally(node, task, catalog, learned)), 'local_agent_node_not_explicit');" in RUNTIME and
      "law.reference_request === true ||\n    lawOwnerScope(task, catalog)?.reference === true;" in RUNTIME and
      "snapshot.plan_provenance = askBack ? 'local_reading_' + step1 : 'deterministic_no_model';" in RUNTIME and
      # DESIGN-9 section 4.6: a tie goes to the lower effort.
      "const ranked = [...admissible].sort((a, b) => (Math.abs(a.eq - b.eq) > 1e-12 ? a.eq - b.eq : 0) ||\n      (effortRank(a) - effortRank(b)) ||" in RUNTIME and
      "'law_argmin_reference'" in RUNTIME and "law:[A-Za-z0-9-]{1,16}" in RUNTIME and
      "...(routeClass !== null && plain(child.law_receipt) ? {law: child.law_receipt} : {})," in RUNTIME and
      "const askBack = lawAskBack(task, catalog);" in RUNTIME and
      "this._completeLocalExact(taskID, 'local_ask_back', askBack.output, askBack.receipt)" in RUNTIME and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-law.test.mjs"' in RELEASE and
      (ROOT / "scripts/fixtures/openclaw-rcc-routing-law.test.mjs").is_file() and
      (ROOT / "scripts/fixtures/routing-law-owner-questions.json").is_file(),
      "447: Core prices each admissible candidate (E[Q] at the derived exchange, p_fail inherited) and binds the argmin with a receipt; the ask-back is local; release-gated")
# Owner order 2026-11-04 ("야 너 되냐 지금?" is a liveness check, like "hello", answered locally at zero quota): the
# check-in call (its own prompt version and schema, separate from the 447 intent call, which with the reading's prompt is
# byte for byte unchanged) names check_in on an ask-back-shaped law reading that names other, with a bound of its own;
# the 447 call still confirms a reading's self_test; Core answers a first
# turn of the F15 family with the local check-in (lawCheckIn), never a reading naming a fact-domain skill (D7).
check('public static let checkInPromptVersion = "local_chk_v1_c7"' in classifier_source and
      'public static let intentSchemaJSON = #"{"type":"object","properties":{"intent":{"type":"string","enum":["self_test","other"]}},"required":["intent"]}"#' in classifier_source and
      'public static let checkInSchemaJSON = #"{"type":"object","properties":{"intent":{"type":"string","enum":["self_test","check_in","other"]}},"required":["intent"]}"#' in classifier_source and
      "askCheckIn: AskFor? = nil," in classifier_source and
      "let askCheckIn = askCheckIn ?? ollamaCheckInAsk(timeout: transportTimeout)" in classifier_source and
      ": try await askCheckIn(model)(checkInSystemPrompt, userMessage(text)) }" in classifier_source and
      "enumLines[1], enumLines[2], enumLines[3], skillLines[1], skillLines[2], intentLines[1]," in classifier_source and
      '"greetings and small talk; a bare liveness check such as \'are you there?\', \'너 되냐?\' or \'살아있어?\'; " +' in classifier_source and
      'case selfTest = "self_test", checkIn = "check_in", other' in classifier_source and
      ".flatMap { $0 == .checkIn ? nil : $0 }" in classifier_source and
      "answer.intent = confirming ? (called == .selfTest ? .selfTest : .other) : (called == .checkIn ? .checkIn : .other)" in classifier_source and
      "if !confirming { receipt.intentPromptVersion = checkInPromptVersion }" in classifier_source and
      "static let intents: Set<String> = Set(LocalRequestClassifier.Intent.allCases.map(\\.rawValue))" in (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text() and
      "intent: new Set(['self_test', 'check_in', 'other'])});" in RUNTIME and
      "key === 'fact_domain' ? values.includes(lawNamesFactDomain(table, reading)) :" in RUNTIME and
      "if (task?.mode !== 'auto' || lawFamily(law.reading, table) !== 'F15' || lawNamesFactDomain(table, law.reading)) return null;" in RUNTIME and
      "return {output: localResponsePathOutput(task.request)," in RUNTIME and
      "const checkIn = lawCheckIn(task, catalog);" in RUNTIME and
      "this._completeLocalExact(taskID, 'local_check_in', checkIn.output, checkIn.receipt)" in RUNTIME and
      RUNTIME.index("const askBack = lawAskBack(task, catalog);") < RUNTIME.index("const checkIn = lawCheckIn(task, catalog);") and
      '"fact_domain": [false]' in (ROOT / "scripts/routing-law-policy.json").read_text() and
      "async check_in() {" in (ROOT / "scripts/fixtures/routing-law-host-snapshots.mjs").read_text() and
      'try coreFlow("check_in_medicine", root: root)' in (ROOT / "Tests/OS1ContextTests/RoutingLawHostFixture.swift").read_text(),
      "check-in: a separate check-in call names a liveness check (own prompt version and schema, its own bound; the 447 intent call and the reading prompt unchanged) and Core answers F15 locally, never a medicine reading")
# Release 8g G1 / 8G-L11: the frozen deterministic guard gates only an actual check-in call's check_in.
# intent_outcome is a host receipt string, NOT another routing_law.reading.intent value or a new wire key.
g1_guard = (ROOT / "Sources/OS1Context/CheckInSubjectGuard.swift").read_text()
g1_enum = "public enum CheckInSubjectGuard {" + g1_guard.split("public enum CheckInSubjectGuard {", 1)[1].rstrip("\n")
g1_enum = g1_enum.replace("    // 8G-L11: retained for a later round; unused by the production self-test confirmation path.\n", "")
check(hashlib.sha256(g1_enum.encode()).hexdigest() == "7f19faf5847d1aa6199e008c1150d5ba5c846e25fe895cd2d9c2281720fc79d8",
      "g1-wiring01: the complete guard enum is frozen, including its unused self-test function and all constants")
g1_classify = section(classifier_source, "    public static func classify(", "    // MARK: Kept warm")
g1_check_in = section(g1_classify, "case (false, .checkIn?):", "case (false, .selfTest?):")
check('if CheckInSubjectGuard.adopts(text) { receipt.intentOutcome = "check_in" }' in g1_check_in and
      'else { receipt.intentOutcome = "check_in_refused_subject"; called = .other }' in g1_check_in and
      g1_classify.count("CheckInSubjectGuard.") == 1 and
      'case (true, .selfTest?): receipt.intentOutcome = "confirmed"' in g1_classify and
      "CheckInSubjectGuard" not in g1_classify.split("        let call = ask(model)", 1)[1],
      "g1-wiring02: only the law check-in adoption is guarded; 447 confirmation and the legacy path stay unchanged")
g1_projection = section(law_swift, "    public static func catalogLaw(", "\n}")
check("public var intentOutcome: String?" in classifier_source and
      'case intentOutcome = "intent_outcome"' in classifier_source and
      "intentOutcome.map" in classifier_source and
      "intentOutcome" not in g1_projection and "intent_outcome" not in TICKET_CONTRACT and
      "intent_outcome" not in RUNTIME and
      "intent: answer.intent?.rawValue" in g1_projection and
      "intent: new Set(['self_test', 'check_in', 'other'])});" in RUNTIME,
      "g1-wiring03: refused-subject outcome stays in the open host receipt; only the existing other intent crosses the closed wire")
# Build 448 (DESIGN-8 step 5, DESIGN-6 O5, ledger p_fail learning; live q1/q2 on 447).
HOST_FIXTURE = (ROOT / "Tests/OS1ContextTests/RoutingLawHostFixture.swift").read_text()
LAW_FIXTURE = (ROOT / "Tests/OS1ContextTests/RoutingLawFixture.swift").read_text()
check("snapshot.result = {output, execution_verified: !askBack, task_verified: !askBack," in RUNTIME and
      "'owner_order'" not in RUNTIME.replace(section(RUNTIME, "const ROUTING_LAW_TABLE_TEXT = ", "export const ROUTING_LAW_TABLE_SHA256"), "") and
      "export function lawLocalEvidence(table, model, family, task = undefined, catalog = undefined, learned = null) {" in RUNTIME and
      "lawLocalEvidence(table, candidate.model, family, task, catalog, learned) ?? {form: 'v', tiers: []}" in RUNTIME and
      "lawQuota(table, other.candidate, 'verify', catalog)" in RUNTIME and "lawQuota(table, other.candidate, 'repair', catalog)" in RUNTIME and
      "export function revasCheckInstruction(instruction, draft) {" in RUNTIME and
      "export function revasRepairInstruction(instruction, draft, findings) {" in RUNTIME and
      "export function revasVerdict(output) {" in RUNTIME and
      "async _revasQueueCheck(taskID, node, candidate, result) {" in RUNTIME and
      "async _revasCheckReturned(taskID, node, judge, result) {" in RUNTIME and
      "export function lawJudgedOutcome(record) {" in RUNTIME and "export function lawLearnedPFail(" in RUNTIME and
      "lawLearnRecord(this.lawLearned, record, routingLawTable()?.p_fail?.through_ms ?? null);" in RUNTIME and
      "resolveRoutePlan(proposed, admitted, catalog, boundAt,\n        {verifierRegistry: this.verifierRegistry, descentPolicy: this.descentPolicy, lawLearned: this.lawLearned});" in RUNTIME and
      # Round 3 of the 448 review: the snapshot counts the structural screen
      # with Core's own rule too (lawScreenOutcome).
      # Build 449 (DESIGN-9 sections 3 and 4.8): and the anchors' and the owner-judged runs' rules.
      "const {lawJudgedOutcome, lawScreenOutcome, LAW_DETERMINISTIC_VERIFIERS, LAW_DET_FINDINGS, lawDeterministicCheck,\n  revasRepairInstruction, lawSmallTalkText, lawSmallTalkLaterTurn, lawAnchorOutcome, lawOwnerJudgedOutcome,\n  LAW_READ_SKILLS} = await import(" in (ROOT / "scripts/routing-law-table.mjs").read_text() and
      "try runRoutingLawHostFixtures()" in LAW_FIXTURE and "RCCRuntimeContract.decodeSnapshot(bytes)" in HOST_FIXTURE and
      (ROOT / "scripts/fixtures/routing-law-host-snapshots.mjs").is_file() and
      (ROOT / "scripts/routing-law-ledger-20261030.json").is_file() and (ROOT / "scripts/routing-law-ledger-20261101.json").is_file(),
      "448: the ask-back reaches the host; the local row admissible only by (a)/(c), else a priced REVAS verified start; repair mode; ledger p_fail learning; host-path fixture")
# Build 448 (lead order 2026-10-31, DESIGN-8 step 2 (a)): small talk's deterministic verifier.
TABLE_COMPILER = (ROOT / "scripts/routing-law-table.mjs").read_text()
check("export function lawDeterministicCheck(id, request, output, usage = null, draftMaxTokens = 512) {" in RUNTIME and
      "no_claim_reply_v2: Object.freeze({family: 'small_talk', law_families: Object.freeze(['F1']), shape: 'answer',\n    request_scope: 'small_talk_request_v2'})" in RUNTIME and
      # Review of round 3: the verifier is evidence only inside its request
      # scope (text, host profile, turn), at routing, for every row.
      "export function lawSmallTalkScope(task, catalog) {" in RUNTIME and "export function lawSmallTalkLaterTurn(task) {" in RUNTIME and
      # Round 4 (lead decision 1): the local start is first-turn only.
      "withoutConversation(task) && (!scoped || lawSmallTalkScope(task, catalog));" in RUNTIME and
      "no_claim_reply_v1" not in RUNTIME.split("// Review of 448 (fe01246c)")[0] and
      "if (entry && entry.check_outcome !== 'det_fail') entry.check_outcome = 'revas_no_verdict';" in RUNTIME and
      "local ? result.usage ?? null : null, local ? detVerifier.draft_max_tokens : null)" in RUNTIME and
      "spec.law_families.includes(family) && entry.validation?.admits === true" in RUNTIME and
      "return {excluded: 'retired_verifier'};" in RUNTIME and
      # Round 3 of the 448 review (decision 3): no F1 -> F2 re-read; a rejected
      # draft is repaired within the family with the verifier's findings.
      "lawRereadFamily" not in RUNTIME and "lawRereadAs" not in RUNTIME and
      # Review 2 of the ship round of 449: the verifier's scope is a request
      # that IS small talk under the reader's measured uncertainty.
      "const detVerifier = !writer && family !== 'P' && lawSmallTalkRequest(table, task, catalog, learned) ?\n      lawDeterministicVerifier(table, family) : null;" in RUNTIME and
      "export function lawSmallTalkReading(table, reader, reading, learned = null) {" in RUNTIME and
      "export function lawDeterministicFindings(failures) {" in RUNTIME and
      "const detFindings = detFailed ? lawDeterministicFindings(det.failures) : null;" in RUNTIME and
      "const det = detVerifier && deliverable ? lawDeterministicCheck(detVerifier.id, node.instruction, result.output," in RUNTIME and
      "{passed: false, failures: ['verifier_unavailable']} : null;" in RUNTIME and
      "await this._revasQueueCheck(taskID, node, candidate, result);" in RUNTIME and
      "const DET_CHECK_OUTCOMES = new Set(['det_pass', 'det_fail']);" in RUNTIME and
      "export function compileDeterministicVerifiers(policy, validation = null, pFailCells = {}) {" in TABLE_COMPILER and
      "LAW_DETERMINISTIC_VERIFIERS[entry.id].law_families.includes(family)" in TABLE_COMPILER and
      "export function validateDeterministicVerifier(id, validation, draftMaxTokens = 512) {" in TABLE_COMPILER and
      (ROOT / "scripts/routing-law-det-validation-20261031.json").is_file() and
      (ROOT / "scripts/routing-law-det-outcomes-20261031.json").is_file() and
      (ROOT / "scripts/routing-law-det-validation-20261101.json").is_file() and
      (ROOT / "scripts/routing-law-det-outcomes-20261101.json").is_file() and
      "!Object.hasOwn(LAW_DETERMINISTIC_VERIFIERS, entry.id)" in TABLE_COMPILER and
      "law_delivery_after_det_fail" in (ROOT / "scripts/route-replay.mjs").read_text() and
      '"small_talk_later_turn", "small_talk_later_turn_proposal"' in HOST_FIXTURE,
      "448 (a): Core runs small talk's deterministic verifier on the law attempt before adoption; a rejected draft is repaired within F1; only Core's ids compile")
# Round 2 of the 448 review (lead, 2026-10-31): (A) one det prior for every row
# from the verifier's measured rejection rate on reference-quality replies;
# (B) small talk's local start stays admissible (and passes the pre-plan
# gate) with no runnable step, a failure holding the request; (C) E[Q] prices
# the escalation the runtime runs (a reference Q alone) and the gate checks
# the receipt against its own pricing; (D) the length cap binds the local row
# only, det_fail survives a re-resolved check.
check("export function lawDetPFail(table, candidate, family, learned = null) {" in RUNTIME and
      "classes = lawDetClassPFail(table, candidate, family, learned);" in RUNTIME and
      "export function compileDetReferencePrior(family, verifier, validation, pFailCells, references) {" in TABLE_COMPILER and
      "basis: 'heldout_clean_replies_rejected_in_scope'" in TABLE_COMPILER and
      "on_fail: !step ? 'hold_draft_withheld' : step.mode === 'repair' ? 'repair_at_reference' : 'answer_at_reference'};" in RUNTIME and
      "const mode = qr < qa ? 'repair' : 'answer';" in RUNTIME and
      "if (lawLocalDetStartRunnable(task, catalog, now, learned)) return null;" in RUNTIME and
      "let escalationQ = laddered && target ? quotaOf(target.candidate)?.usd ?? null : laddered ? null : 0;" in RUNTIME and
      "check_outcome: draftEntry.check_outcome === 'det_fail' ? 'det_fail' : 'revas_no_verdict'," in RUNTIME and
      "if (Number.isSafeInteger(draftMaxTokens) && ((Number.isSafeInteger(usage?.output_tokens) &&" in RUNTIME and
      "function eqVsDraw(perRow) {" in (ROOT / "scripts/routing-law-replay.mjs").read_text() and
      # Build 449 (DESIGN-9 section 4.8): the owner-judged local row answers with no pool; an unsound draft is held.
      'coreFlow("small_talk_hold", root: root)' in HOST_FIXTURE and 'coreFlow("small_talk_later_turn_hold", root: root)' in HOST_FIXTURE,
      "448 round 2: one det prior (A), small talk admissible with no runnable step (B), one pricing (C), local-only length cap and det_fail kept (D)")
# Round 3 of the 448 review (lead, 2026-11-01): one request population for
# the det prior (decision 1), the runtime's escalation event priced for every
# row with a shadow screen on reference answers (2), repair within the family
# (3), no class certificate in the law path (4), small talk in every lane and
# turn (5), small talk's own local prompt (6).
check("throw new Error('det outcomes: every draft must name the held-out validation set its request belongs to');" in TABLE_COMPILER and
      "export function compileScreen(ledger, policy) {" in TABLE_COMPILER and
      "export function lawScreenOutcome(record) {" in RUNTIME and
      "...(shadowScreen === 'pass' || shadowScreen === 'fail' ? {shadow_screen: shadowScreen} : {})};" in RUNTIME and
      "export function lawDetClassPFail(table, candidate, family, learned = null) {" in RUNTIME and
      "function lawReadOnlySmallTalk(task, catalog, learned = null) {" in RUNTIME and "function lawProfileFloor(profile) {" in RUNTIME and
      "    !lawProfileFloor(catalog.request_profile) &&" in RUNTIME and
      "(task.mode === 'auto' && lawReadOnlySmallTalk(task, catalog, lawLearned))" in RUNTIME and
      # Build 449 (DESIGN-9 section 4.8): the subjective family's local row is scoped too.
      "const scoped = lawDeterministicVerifier(table, admission.family) !== null ||\n    table?.skills?.subjective?.family === admission.family;" in RUNTIME and
      "lawSmallTalkScope(executionTask(snapshot), snapshot.catalog)) ? {law_family: revasChild.law_receipt.family} : {})};" in RUNTIME and
      "return ticket.law_family === 'F1' ? 'small_talk' : 'conversational';" in (PLUGIN_ROOT / "rcc-plugin.mjs").read_text() and
      # Round 4 (lead decision 2): one responsive prompt per owner language.
      "export const LOCAL_SMALL_TALK_SYSTEMS = Object.freeze({" in (PLUGIN_ROOT / "rcc-plugin.mjs").read_text() and
      "systemPrompt: style === 'small_talk' ? localSmallTalkSystem(instruction) :" in (PLUGIN_ROOT / "rcc-plugin.mjs").read_text() and
      '"small_talk_local", "small_talk_no_pool", "small_talk_writer_lane"' in HOST_FIXTURE and
      'async small_talk_later_turn_proposal() {' in (ROOT / "scripts/fixtures/routing-law-host-snapshots.mjs").read_text(),
      "448 round 3: one population (1), the runtime's escalation event priced (2), repair within F1 (3), no certificate in the law path (4), small talk in every lane and turn (5), its own prompt (6)")
# Round 4 of the 448 review (lead, 2026-11-01): the local start (and every
# zero-model path) is first-turn only (decision 1); small talk's prompt answers
# what the owner said (2); F1's evidence only through a checklist parity audit
# graded locally, its tau the reference's own run-to-run spread, step 6's
# horizon the evidence's measured lifetime (3); under the law a tile is a pool
# filter: the law reads under it and the zero-model families stay local (4).
F1_AUDIT = (ROOT / "scripts/routing-law-f1-audit.mjs").read_text()
AUDIT = (ROOT / "scripts/routing-law-audit.mjs").read_text()
check("withoutConversation(task) && (!scoped || lawSmallTalkScope(task, catalog));" in RUNTIME and
      "!lawProfileFloor(catalog.request_profile) && withoutConversation(task) &&" in RUNTIME and
      "lawLocalEvidence(table, LOCAL_WORKER_MODEL, lawFamily(reading, table), task, catalog, learned) !== null &&" in RUNTIME and
      "function lawTileKeepsZeroModel(task, catalog) {" in RUNTIME and
      "const tiled = zeroModelShape && !autoPreference && lawTileKeepsZeroModel(task, catalog);" in RUNTIME and
      "export function lawAuditPFail(table, candidate, family, learned = null) {" in RUNTIME and
      "function compileChecklistAudit(key, cell, context) {" in TABLE_COMPILER and
      "export function checklistVerdict(graded, s, confidence = VOI.confidence) {" in F1_AUDIT and
      "export function planF1Audit({" in F1_AUDIT and "export async function runF1Audit({" in F1_AUDIT and
      "step 6 did not schedule this audit" in F1_AUDIT and
      "export function evidenceLifetime(history, {candidate = null, pool = 'none', references = []} = {}) {" in AUDIT and
      "export function trafficRate(ledgerText) {" in AUDIT and "horizon_days" not in AUDIT and
      '"horizon_days"' not in (ROOT / "scripts/routing-law-policy.json").read_text() and
      (ROOT / "scripts/routing-law-f1-checklist-20261101.json").is_file() and
      (ROOT / "scripts/routing-law-catalog-history-20261101.json").is_file() and
      "let lawReads = request.mode == .auto && lawSelection.policy != .law446" in MAIN and
      "return input.routingLaw != nil && lawMayAnswerLocally(input)" in (ROOT / "Sources/OS1Context/RCCNativeCatalogBuilder.swift").read_text(),
      "448 round 4: first-turn local start (1), F1 form (c) by a checklist parity audit with a measured tau and lifetime (3), a tile is a pool filter (4)")
# Round 5 of the 448 review (2026-11-01): a form (c) checklist audit admits only
# in its request scope and is priced on the runtime's escalation event (its
# structural screen); the host's uncleared status and its floors no local
# reading lowers keep the local row off; a form (c) local row answers when no
# pool can draw; the compiler binds a checklist audit to its pre-registered
# inputs; the audit's PASS must be reachable, accumulates across pool windows,
# draws its population from the checklist's scope minus the tuning sets, grades
# behind Core's deterministic checks with a locked sensitivity, and runs its
# reference arm through OS-1's own harness.
DISPATCH = (ROOT / "scripts/routing-law-audit-dispatch.mjs").read_text()
check("function lawAuditScope(table, audit, task, catalog, learned = null) {" in RUNTIME and
      "&& lawAuditScope(table, audit, task, catalog, learned))" in RUNTIME and
      "function lawReadingFloor(profile) {" in RUNTIME and
      "!lawHostNeedsTools(task, catalog) && !lawReadingFloor(catalog?.request_profile) &&" in RUNTIME and
      "&& !profile.signals.includes('soft_cleared_status'))));" in RUNTIME and
      "status_check_in: ['soft_cleared_status'], status_question: ['soft_cleared_status']," in RUNTIME and
      "const auditPFail = " not in RUNTIME and
      "checklist_p_fail: round6(lawAuditPFail(table, pick.candidate, family, learned)), priced_on: 'structural_screen'}} : {})," in RUNTIME and
      # Build 449 (DESIGN-9 section 4.8): the owner-judged local row (form o) is priced on its screen too, and answers with no pool.
      "...(pick?.evidence.form === 'o' ? {owner: {judge: 'owner', p_owner: round6(pick.evidence.p_owner ?? 0),\n        priced_on: 'structural_screen'}} : {})};" in RUNTIME and
      "const holds = (evidence.form === 'a' && detStep === null) || (option.local && ['c', 'o'].includes(evidence.form) && target === null);" in RUNTIME and
      "!['a', 'c', 'o'].includes(lawLocalEvidence(routingLawTable(), LOCAL_WORKER_MODEL, admission.family, task, catalog, learned)?.form))" in RUNTIME and
      "export function checklistAuditContext({policy, checklistBytes, sensitivities = [], quota = {}, harness}) {" in TABLE_COMPILER and
      "export function harnessPin(text = null) {" in TABLE_COMPILER and
      "f1_sensitivity: 'scripts/routing-law-f1-sensitivity-20261101.json'," in TABLE_COMPILER and
      "export function passReachable(n, s, confidence = VOI.confidence) {" in F1_AUDIT and
      "export function minimalAudit(available, s, confidence = VOI.confidence) {" in F1_AUDIT and
      "export function stratifiedOrder(items, seed) {" in F1_AUDIT and
      "export function deterministicFindings(request, reply) {" in F1_AUDIT and
      "export function nearDuplicate(a, b) {" in F1_AUDIT and
      "throw new Error('the sensitivity is not the one the plan locked');" in F1_AUDIT and
      "via: 'os1'});" in F1_AUDIT and
      "async function dispatchOS1({surface, model, effort, request}) {" in DISPATCH and
      "'--max-native-dispatches', '1'], '');" in DISPATCH and
      "if (c.surface === 'local' && result.ladder?.reference_candidate_id && !result.ladder.verifier) {" in (ROOT / "scripts/routing-law-replay.mjs").read_text() and
      (ROOT / "scripts/routing-law-f1-sensitivity-20261101.json").is_file(),
      "448 round 5: form (c) scoped and screen-priced, uncleared status and reading floors keep the local row off, form (c) answers with no pool, pre-registered audit inputs, a reachable and accumulating audit with a locked grader, OS-1's harness on the reference arm")
# Round 6 of the 448 review (2026-11-02): the shipped policy (and the table
# compiled from it) no longer states round 3 decision 5's withdrawn rule (the
# local start on any turn); the local start is a first-turn path in every family.
SHIPPED_POLICY = json.loads((ROOT / "scripts/routing-law-policy.json").read_text())
SHIPPED_TABLE_TEXT = (ROOT / "Resources/routing-law-table.json").read_text()
check("any turn" not in json.dumps(SHIPPED_POLICY, ensure_ascii=False) and "any turn" not in SHIPPED_TABLE_TEXT and
      "on its FIRST turn only in every family" in SHIPPED_POLICY["local_start"]["candidate_floor"] and
      "the LOCAL start binds on its first turn only" in SHIPPED_POLICY["deterministic_verifiers_rule"] and
      "the LOCAL start binds on its first turn only" in SHIPPED_TABLE_TEXT,
      "448 round 6: the shipped policy and table state the first-turn local start only (round 3 decision 5's any-turn rule withdrawn)")
# Round 6: under forbid_model_generation a zero-model family behaves the same
# with or without a tile: the host reads nothing with a model (the law's switch
# with reader "none"), and Core asks that catalog for a tiled exact greeting or
# sum only, holding it after the catalog under the rollback's pin.
MAIN_SWIFT = (ROOT / "Sources/OS1/main.swift").read_text()
check("let forbidsModel = request.budget.forbidModelGeneration == true" in MAIN_SWIFT and
      "let consultLocal = (profileConsults || lawReads) && !forbidsModel" in MAIN_SWIFT and
      "} else if lawReads && forbidsModel {" in MAIN_SWIFT and
      "input.routingLaw = RoutingLaw.catalogLaw(policy: lawSelection.policy, receipt: nil)" in MAIN_SWIFT and
      "function lawTiledZeroModelRequest(task) {" in RUNTIME and
      "const tiledZeroModel = this._modelGenerationForbidden(taskID) && lawTiledZeroModelRequest(task);" in RUNTIME and
      "if (tiledZeroModel && !this._allowModelGeneration(taskID)) return;" in RUNTIME and
      RUNTIME.index("const tiledZeroModel = this._modelGenerationForbidden(taskID)") <
      RUNTIME.index("catalog = validateCatalog(built, task);") <
      RUNTIME.index("if (this._answerZeroModel(taskID, task, catalog)) return;") <
      RUNTIME.index("if (tiledZeroModel && !this._allowModelGeneration(taskID)) return;") and
      # Release 6b fix round 3 (S6-L47): the tiled greeting and sum, the ask-back and the check-in are one method
      # (_answerZeroModel); a pins refusal's law facts go through it too, before the refusal is applied.
      RUNTIME.index("  _answerZeroModel(taskID, task, catalog) {") < RUNTIME.index("const askBack = lawAskBack(task, catalog);") <
      RUNTIME.index("  _holdExplicitRoutes(taskID, reason) {") and
      RUNTIME.index("if (facts !== null && this._answerZeroModel(taskID, task, facts)) return;") <
      RUNTIME.index("this._refuseCatalog(taskID, refusal, task.mode === 'explicit_routing_test'); return;"),
      "448 round 6: under --forbid-model-generation a tiled exact greeting or sum is answered as under Auto (the law's pool filter) or held after the catalog (the rollback's pin); the host reads with no model")
# Review of round 3 (448): a provider tile filters the pool and the law
# decides inside it, the certificate is retired under the law, a verified
# start prices its structural screen event, the cheaper det step, the
# routed-population validation and a no-drawable-pool regime is N/A.
check("const LAW_TILES = new Map([" in RUNTIME and "(tile == null || tile.includes(row.candidate.surface)) &&\n      (ownerScope === null || intentAdmits(row.candidate, catalog.routing_intent_v2));" in RUNTIME and
      "const pScreen = Math.min(1, lawScreenPFail(table, item.candidate, null, learned));" in RUNTIME and
      "const LAW_STATUS_SIGNALS = ['status_check_in', 'status_question'];" in RUNTIME and
      "reason: answerMode ? 'answer_cheaper' : !fits ? 'draft_too_large' : 'no_finding'})};" in RUNTIME and
      "export function detRequestInScope(id, request, context = null) {" in (ROOT / "scripts/routing-law-table.mjs").read_text() and
      "const held = validation.sets.filter(set => set.role === 'heldout' && set.reference_prior === true);" in (ROOT / "scripts/routing-law-table.mjs").read_text() and
      "'NOT_APPLICABLE_NO_DRAWABLE_POOL'" in (ROOT / "scripts/routing-law-replay.mjs").read_text() and
      "catalog_population: catalogPopulation(perRow, rows)," in (ROOT / "scripts/routing-law-replay.mjs").read_text(),
      "review of round 3: tile as pool filter, certificate retired, screen event priced, cheaper det step, scoped validation, N/A regime")
check("public static func poolStates(codex: BackendHealth.QuotaSnapshot?, claude: BackendHealth.QuotaSnapshot?," in law_swift and
      "law.pools = RoutingLaw.poolStates(codex: input.codexQuota, claude: input.claudeQuota," in BUILDER and
      '"pools": .map(routingLawPoolShape)' in (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text() and
      'let length = ["windowDurationMins", "windowMinutes"]' in (ROOT / "Sources/OS1Context/BackendHealth.swift").read_text() and
      "export function validLawPools(value) {" in RUNTIME and
      'models: [String: [String]]' in law_swift and 'accountLabels: [String: String]' in law_swift and
      all('"' + key + '"' in (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text() for key in
          ["applies_to", "share_of_weekly", "plan_source", "plan_label", "account_label", "ordinary_usage_allowed"]) and
      "ProviderPlan.codex(rateLimits: body, account: account)" in (ROOT / "Sources/OS1Context/BackendHealth.swift").read_text() and
      "let account = try collected.verifiedAccount()" in MAIN and
      "ClaudePlanTier.read(configDirectory:" in (ROOT / "Sources/OS1/ModelAvailability.swift").read_text(),
      "447 lead correction 2: the host carries each pool's rate-limit windows (routing_law.pools); Core validates and prices them")
check((ROOT / "scripts/routing-law-audit.mjs").is_file() and (ROOT / "scripts/routing-law-pools.mjs").is_file() and
      (ROOT / "scripts/routing-law-audit-dispatch.mjs").is_file() and
      "if (dispatcher.paid !== false && !confirmPaid) throw new Error(" in (ROOT / "scripts/routing-law-audit.mjs").read_text() and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-law-audit.test.mjs"' in RELEASE,
      "447 lead correction 3: value of information and the paired-audit harness (paid runs need explicit confirmation); release-gated")
check('public static let environmentKey = "OS1_ROUTING_POLICY"' in law_swift and
      'home.appendingPathComponent(".os1/routing-policy.json")' in law_swift and
      "guard policy != .law446 else { return nil }" in law_swift and
      # Round 4 (lead decision 4): the law reads under a provider tile too. Release 9a: under law_9a and law_447.
      "let lawReads = request.mode == .auto && lawSelection.policy != .law446" in MAIN and
      "let consultLocal = (profileConsults || lawReads) && !forbidsModel" in MAIN and
      "if lawReads { input.routingLaw = RoutingLaw.catalogLaw(policy: lawSelection.policy, receipt: reading, readingText: readsTaskText ? \"task\" : nil) }" in MAIN and
      "capabilityRoutes: input.routingLaw == nil ? capabilityRoutes(input) : nil" in BUILDER and
      "law.referenceRequest = RequestProfile.ownerAsksForReference(input.request," in BUILDER and
      'return reading.needsTools == "none" && reading.difficulty == "light"\n' in BUILDER and
      "LAW_BASIS" in (ROOT / "scripts/route-replay.mjs").read_text(),
      "447: the host reads every Auto request locally under law_447, carries the raw reading and the owner's reference words, and law_446 rolls back")
plugin_text = (ROOT / "Resources/openclaw-os1-bridge/rcc-plugin.mjs").read_text()
check("if (operation === 'rcc-catalog' && ['law_446', 'law_447', 'law_9a'].includes(process.env.OS1_ROUTING_POLICY))" in plugin_text and
      "env.OS1_ROUTING_POLICY = process.env.OS1_ROUTING_POLICY;" in plugin_text and
      "['PATH', 'USER', 'LOGNAME', 'TMPDIR', 'LANG'].includes(key) || key.startsWith('LC_')" in plugin_text,
      "447 review: the OS1_ROUTING_POLICY override reaches the catalog builder (its exact values only; 9a: law_9a)")
# Release 9a (DESIGN-9A, lead decisions 2026-12-01): the owner's routing words fix what they state and the law
# chooses the rest, behind routing_policy law_9a (the default); law_447 is release 8c's routing.
builder_text = (ROOT / "Sources/OS1Context/RCCNativeCatalogBuilder.swift").read_text()
contract_text = (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text()
check('case law446 = "law_446", law447 = "law_447", law9a = "law_9a"' in law_swift and
      "public static let defaultPolicy: Policy = .law9a" in law_swift and
      'let ownerScope = policy == .law9a ? "law" : nil' in law_swift and
      'case ownerScope = "owner_scope"' in contract_text and "public var lawOwnerScope: Bool {" in contract_text and
      # Release 9b (ruling R1): the keep rule's Auto-and-scope part is the predicate the reading start shares.
      "if !lawOwnerScopeHolds(stated, providerPreference: input.providerPreference) || droppedModel {" in builder_text and
      "intent?.lawOwnerScope == true && normalizedPreference(providerPreference) == \"auto\"" in builder_text and
      "if (lawTile(task) !== null) return null;" in RUNTIME and
      "function lawOwnerScope(task, catalog) {" in RUNTIME and
      "(!intentConstrains(routingIntent(catalog)) || lawOwnerScope(task, catalog) !== null)" in RUNTIME and
      "if (admission === null || node.scope !== 'read_only' || lawOwnerScope(task, catalog) !== null) return false;" in RUNTIME and
      "(ownerScope === null || intentAdmits(row.candidate, catalog.routing_intent_v2))" in RUNTIME and
      "if (ownerScope === null) for (const c of catalog.candidates) {" in RUNTIME and
      'node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-owner-scope.test.mjs"' in RELEASE,
      "9a: the law runs inside the owner's v2 routing words under law_9a (default); law_447 is 8c's routing; release-gated")

# Build 449 (DESIGN-9, owner approved 2026-11-02): the objective function and
# the inductive routing law. Skills map to tiers by skill and band (never
# 'always'); one tau per scale from the data (1.2 points, 6 Elo); scores
# inferred only within a skill and marked; the light band saturated at the
# learned anchor p_R(band, skill); the owner judges subjective small talk
# (form o); the argmin ties to the lower effort; the reader asks the approved
# band definitions and reads the skills. Release-gated by the routing-law tests.
LAW_TABLE = json.loads(law_resource)
check("export function lawSkills(spec, reading, {agentic = false, subjective = false} = {}) {" in RUNTIME and
      "export function lawBand(reading) {" in RUNTIME and
      "export function lawAnchor(table, band, skill, learned = null) {" in RUNTIME and
      "export function lawDeficit(table, benchmark, score, pR = null) {" in RUNTIME and
      "export function lawEvidence(table, tiers, pool, model, effort, family = null, {band = null, learned = null} = {}) {" in RUNTIME and
      # Ship round of 449: the anchor reads the reference's own outcome (lawReferenceAnchorOutcome) first.
      "export function lawAnchorOutcome(record, spec = routingLawTable()?.skills ?? null, references = routingLawTable()) {" in RUNTIME and
      "export function lawOwnerJudgedOutcome(record) {" in RUNTIME and
      "export function lawOwnerPFail(table, candidate, family, learned = null) {" in RUNTIME and
      # Round 5 of 449 (D2): form o holds while the owner-judged and misread expectation is within tau.
      "return {form: 'o', judge: 'owner', tiers: [], p_owner: own, p_non: pNon, expected: Math.round(expected / tau * 1000) / 1000};" in RUNTIME and
      # Release 9b (R7-E): the set-aside token sits between the family and the band, only on a set-aside admission.
      "'law_design_9', ...(ownerScope ? [lawOwnerScopeToken(ownerScope)] : []),\n      'law_family_' + family, ...(admission.intent_set_aside === 'owner_scope' ? ['law_intent_set_aside'] : []),\n      'law_band_' + (band ?? 'none')," in RUNTIME and
      "export function compileTau(evidence, policy = null) {" in TABLE_COMPILER and
      "export function compileCapability(evidence, tau, policy, profiles) {" in TABLE_COMPILER and
      "export function compileSkills(policy, evidence, capability) {" in TABLE_COMPILER and
      "export function compileAnchors(ledger, policy) {" in TABLE_COMPILER and
      "export function compileOwnerJudged(ledger, policy) {" in TABLE_COMPILER and
      "conditions" not in SHIPPED_POLICY and "always" not in json.dumps(LAW_TABLE["skills"]["skills"]) and
      "always" not in json.dumps(LAW_TABLE["skills"]["rules"]) and "always" not in json.dumps(LAW_TABLE["families"]) and
      LAW_TABLE["tau"]["pct"]["tau"] == 1.2 and LAW_TABLE["tau"]["pct"]["n"] == 29 and LAW_TABLE["tau"]["elo"]["tau"] == 6 and
      sorted(LAW_TABLE["tau"]) == ["elo", "pct"] and LAW_TABLE["anchors"]["prior"] == {"light": 0.99} and
      LAW_TABLE["skills"]["subjective"]["judge"] == "owner" and LAW_TABLE["skills"]["subjective"]["family"] == "F1" and
      LAW_TABLE["reference_efforts"] == {"anthropic_shared": ["max"], "openai_codex": ["max", "ultra"]} and
      (ROOT / "scripts/routing-law-ledger-20261102.json").is_file() and
      "Guiding question: would the top AI model almost certainly get this right from textbook knowledge?" in classifier_source and
      "public static func needsDomain(_ answer: Answer, request: String, readsSkills: Bool = false) -> Bool {" in classifier_source,
      "449: DESIGN-9's skills x band tiers, one tau per scale, inference within a skill, light saturation at the learned anchor, the owner as judge of small talk, ties to the lower effort, the approved band definitions")
# Review of 449: the anchor learns only through each row's implied failure rate (its capability gap; the local
# model none); an unpublished skill is a gap, never a pass; only a subjective request in scope has no skill and is
# owner-judged; an inferred admission is withdrawn by the ledger; Core's live ledger reaches every small-talk
# decision; the owner's explicit correction (os1 rcc-task-correct -> os1.rcc.correct -> Core ownerCorrection) is a
# failure, learned at once and after a restart; the reader names the skills; the gate checks the constraint.
PLUGIN = (ROOT / "Resources/openclaw-os1-bridge/rcc-plugin.mjs").read_text()
GATEWAY = (ROOT / "Sources/OS1/RCCRuntimeGatewayClient.swift").read_text()
REPLAY = (ROOT / "scripts/routing-law-replay.mjs").read_text()
check("export function lawAnchorGap(table, band, skill, variant, model, effort) {" in RUNTIME and
      "const ok = scoredAny && states.every(state => state === 'pass');" in RUNTIME and
      "export function lawSubjective(table, family, task, catalog, learned = null) {" in RUNTIME and
      "const ownerJudged = family !== 'P' && lawSubjective(table, family, task, catalog, learned);" in RUNTIME and
      "const lawCorrectedEvidence = (evidence, candidate, reference) => {" in RUNTIME and
      "const blocked = noDispatchableReason(task, catalog, boundAt, this.lawLearned);" in RUNTIME and
      "{ownerExplicitParallel: ownerPartitionEnabled, lawLearned: this.lawLearned}" in RUNTIME and
      "  ownerCorrection(value) {" in RUNTIME and "const LEDGER_CORRECTIONS_FILE = 'owner-corrections.jsonl';" in RUNTIME and
      "export function lawOwnerCorrectionDelta(into, record) {" in RUNTIME and
      "ledger.corrections?.() ?? null);" in RUNTIME and
      "'recoverOwnerControl', 'correct']" in PLUGIN and "? runtime.ownerCorrection(params)" in PLUGIN and
      '"os1.rcc.correct"]' in GATEWAY and "static func correct(taskID: String, requestSHA256: String, configuration: Configuration)" in GATEWAY and
      'case "rcc-task-correct":' in MAIN and
      "public static func needsSkills(_ answer: Answer, readsSkills: Bool) -> Bool {" in classifier_source and
      "public static func decodeSkills(_ text: String) -> [Skill]? {" in classifier_source and
      "export function constraintOf(result, labeled, table = routingLawTable()) {" in REPLAY and
      "function withConstraint(gate, constraint) {" in REPLAY and
      (ROOT / "scripts/fixtures/routing-law-owner-labels.json").is_file() and
      (ROOT / "scripts/routing-law-ledger-20261103.json").is_file() and
      LAW_TABLE["families"]["U"]["tier_basis"] == "every_skill" and "tiers" not in LAW_TABLE["families"]["F1"] and
      "domain" not in json.dumps([rule["when"] for rule in LAW_TABLE["skills"]["rules"]]),
      "review of 449: the anchor through implied rates, unpublished skill is a gap, subjective scope, ledger-corrected inference, live ledger everywhere, the owner's correction, the reader's skills, the gate's constraint")
# Ship round of 449 (quality first, then quota, then latency): one reading call; the reading's measured uncertainty
# (held-out confusion, per reader model, pinned to the host's prompt) enters the constraint; a missing skills
# reading is its task type's material set, never knowledge alone; the anchor counts the reference's own outcomes and
# never a cheaper row's failure as the reference's; every small-talk admission and the R0 path read the live ledger;
# the App's "다시" runs the one correction entry.
APP = (ROOT / "Sources/OS1App/OS1App.swift").read_text()
LANES = (ROOT / "Sources/OS1App/RouteLanes.swift").read_text()
reader_models = LAW_TABLE["reader"]["models"]
check("export function lawReaderHypotheses(table, reader, reading, {subjective = false} = {}) {" in RUNTIME and
      "export function lawReadEvidence(table, judged, pool, model, effort, family = null, learned = null, {toolless = false} = {}) {" in RUNTIME and
      # Round 5 of 449 (lead decisions D1-D3): the expectation is the whole constraint; the tool need and small talk
      # by the same expectation; the reference's bar as measured.
      "export function lawToolDeficit(table, judged, learned = null, pool = null) {" in RUNTIME and
      "export function lawReferenceSuccess(table, band, tiers, learned = null, pool = null) {" in RUNTIME and
      "lawToolNeedMaterial" not in RUNTIME and LAW_TABLE["reader"]["form"] == "expected" and "materiality" not in LAW_TABLE["reader"] and
      json.loads((ROOT / "scripts/routing-law-policy.json").read_text())["reference_score_inference"]["rule"] == "measured" and
      "lawCorrectedEvidence(lawReadEvidence(table, judged, option.pool.pool, candidate.model, candidate.effort," in RUNTIME and
      "export function compileReader(reader, policy) {" in TABLE_COMPILER and
      "qwen3.5:9b" in reader_models and "qwen3.5:4b" in reader_models and
      all(model["prompt_version"] == "local_cls_v5_read1_sub2" for model in reader_models.values()) and
      'public static let promptVersion = "local_cls_v5_read1_sub2"' in classifier_source and
      "[null]" not in json.dumps([rule["when"] for rule in LAW_TABLE["skills"]["rules"]]) and
      "if (!lawIsReference(table, model, effort) && !(gap > 0)) continue;" in RUNTIME and
      "export function lawReferenceAnchorOutcome(record, table = routingLawTable()) {" in RUNTIME and
      "const original = hostPlan(task, catalog, {lawLearned: learned});" in RUNTIME and
      "hostScope(task, catalog)" not in RUNTIME and
      "public enum RCCOwnerCorrection {" in (ROOT / "Sources/OS1Context/RCCOwnerCorrection.swift").read_text() and
      "RCCOwnerCorrection.receipt(data, taskID: id, requestSHA256: requestSHA256)" in GATEWAY and
      "process.arguments = arguments" in APP and "static func correctAnswer(_ correction: AnswerCorrection, executablePath: String? = nil)" in APP and
      "onCorrectAnswer: { store.correctAnswer(session.id, correction: $0) }" in APP and
      "try await answerCorrectionSelfTest(); exit(EXIT_SUCCESS) }" in APP and
      "static let os1AnswerCorrection" in LANES,
      "ship of 449: one reading call, misread safety from the measured confusion, the anchor's attribution, the live ledger everywhere, the App's correction control")

# Review 1 of ship 6 of 449 (major): the App's bounded CLI children (the owner's correction, the Codex pin, the
# Gateway warm-up and the Core observation) are awaited by their termination handler and their pipe's end of file,
# raced against the deadline, never by Process.waitUntilExit() on a Swift-concurrency thread (sampled parked in
# mach_msg after the child had exited); stdout is drained as it arrives (64 KiB kept).
# Review 2 of ship 6 (major): the same wait (BoundedChild.run, internal, stderr and a stdin payload beside stdout)
# for the backend accounts runner and the ChatGPT connection client, whose `await` between run() and
# waitUntilExit() hung 4 of 4 probe trials; and no `.waitUntilExit()` anywhere in the App that follows an `await`
# after a `.run()` in the same function.
def runner_body(name):
    start = APP.index("    static func " + name + "(")
    end = APP.index("\n    static func ", start + 10)
    return APP[start:end]
def waits_after_await(text):
    found = []
    for match in re.finditer(r"\.waitUntilExit\(\)", text):
        line_start = text.rfind("\n", 0, match.start()) + 1
        if text[line_start:match.start()].lstrip().startswith("//"):
            continue
        launched = text.rfind(".run()", 0, match.start())
        if launched == -1:
            continue
        between = text[launched:match.start()]
        if re.search(r"\n[ \t]*(?:@\w+[ \t]+)*(?:(?:private|fileprivate|internal|public|static|nonisolated)[ \t]+)*func[ \t]", between):
            continue
        if re.search(r"\bawait\b", between):
            found.append(text.count("\n", 0, match.start()) + 1)
    return found
APP_SOURCES = {path.name: path.read_text() for path in sorted((ROOT / "Sources/OS1App").glob("*.swift"))}
ACCOUNTS = APP_SOURCES["BackendAccountsPanel.swift"]
CHATGPT = APP_SOURCES["ConsumerChatGPTConnectionPanel.swift"]
def body_of(text, signature, end_marker):
    start = text.index(signature)
    return text[start:text.index(end_marker, start + len(signature))]
accounts_run = body_of(ACCOUNTS, "    static func run(_ arguments: [String], timeout: TimeInterval, executablePath: String? = nil)", "\n    }\n")
chatgpt_run = body_of(CHATGPT, "enum ConsumerChatGPTClient {", "\n}\n")
# The scanner itself: the pre-fix shape (an await between run() and waitUntilExit()) is found.
assert waits_after_await("    func f() async throws {\n        try process.run()\n        while process.isRunning { try await Task.sleep(for: .milliseconds(200)) }\n        process.waitUntilExit()\n    }\n") == [4]
assert waits_after_await("    func f() {\n        try process.run(); process.waitUntilExit()\n    }\n    func g() async { await h() }\n") == []
check("enum BoundedChild {" in APP and
      "static func run(_ process: Process, seconds: TimeInterval, captureOutput: Bool, captureErrors: Bool = false," in APP and
      "process.terminationHandler = { _ in" in APP and "pipe.fileHandleForReading.readabilityHandler = { handle in" in APP and
      "static func runBoundedChild(" not in APP and
      all("BoundedChild.run(process, seconds:" in runner_body(n) and ".waitUntilExit()" not in runner_body(n)
          for n in ["correctAnswer", "pinNativeSession", "warmRCCRuntime", "observeRCCInstallation"]) and
      "await withCheckedContinuation { state.wait($0) }" in APP and
      'let flooding = root.appendingPathComponent("os1-flooding"), holding = root.appendingPathComponent("os1-holding")' in APP and
      "BoundedChild.run(process, seconds: timeout, captureOutput: true, captureErrors: true," in accounts_run and
      ".waitUntilExit()" not in accounts_run and "readDataToEndOfFile" not in accounts_run and
      "BoundedChild.run(process, seconds: timeout, captureOutput: true, captureErrors: true," in chatgpt_run and
      "input: input, outputCap: 65_537)" in chatgpt_run and
      ".waitUntilExit()" not in chatgpt_run and "readDataToEndOfFile" not in chatgpt_run and
      "return try await ConsumerChatGPTClient.run(executable: node, arguments: [driver.path] + arguments" in CHATGPT and
      all(waits_after_await(text) == [] for text in APP_SOURCES.values()) and
      "private func accountRunnersSelfTest() async throws {" in APP and
      "try await answerCorrectionSelfTest(); try await accountRunnersSelfTest(); exit(EXIT_SUCCESS) }" in APP and
      'CommandLine.arguments.contains("--self-test-account-runners")' in APP,
      "review 1 and 2 of ship 6: every App CLI child is awaited without waitUntilExit after an await, raced against its deadline, its pipes drained")

# Ship review of 449 (blocker): the host decodes its own catalog against the contract's closed routing_law shape
# before Core reads it (rccNativeCatalog), so the contract's reading keys must be exactly the keys Core accepts.
swift_reading_keys = re.search(r'routingLawShape = Shape\.object\(\[[^\]]*\], \["reading": \.object\(\[([^\]]*)\]\)', TICKET_CONTRACT)
core_reading_keys = re.search(r"^const LAW_READING_KEYS = \[([^\]]*)\];", RUNTIME, re.M)
check(swift_reading_keys is not None and core_reading_keys is not None and
      sorted(re.findall(r'"([a-z_]+)"', swift_reading_keys.group(1))) == sorted(re.findall(r"'([a-z_]+)'", core_reading_keys.group(1))),
      "the Swift contract's routing_law reading keys are Core's LAW_READING_KEYS (a 9B reading names skills)")

# Ship review of 449 (majors 4 and 6): the host's reading takes the shared reading queue (one turn on the local
# model, arrival order; review 2: the wait is inside the reading's one bound), the queue derived from the classifier's own bounds.
QUEUE = (ROOT / "Sources/OS1Context/LocalReadingQueue.swift").read_text()
check("readsSkills: readsIntent,\n                                                        queue: .shared(home: home),\n                                                        floorMS: LocalRequestClassifier.recordedFloorMS(directory: directory," in MAIN and
      "switch await queue.turn(until: started.addingTimeInterval(timeout - floor), holderBound: 2 * timeout + loadTimeout + inventoryTimeout)" in classifier_source and
      "overallDeadline: CatalogReadingDeadline? = nil) async -> Receipt {" in classifier_source and
      "resident: LocalRequestClassifier.ollamaResidency,\n                                                        load: LocalRequestClassifier.ollamaLoader,\n                                                        overallDeadline: readsIntent ? nil : deadline)" in MAIN and
      'outcome: "model_load_timeout"' in classifier_source and "let remaining = min(timeout - Date().timeIntervalSince(clock), overallDeadline?.remaining() ?? timeout)" in classifier_source and
      "timeout - Date().timeIntervalSince(started)" not in classifier_source and
      "try await RoutingOrderInterpreter.bounded(min(timeout, overallDeadline?.remaining() ?? timeout)) {\n                            confirming ? try await askIntent(model)(intentSystemPrompt, userMessage(text))\n                                : try await askCheckIn(model)(checkInSystemPrompt, userMessage(text)) }" in classifier_source and
      'outcome: "budget_below_floor"' in classifier_source and "public static func recordedFloorMS(" in classifier_source and
      'outcome: "queue_timeout"' in classifier_source and "let started = Date()" in classifier_source and
      "started = Date()" not in classifier_source.replace("let started = Date()", "") and
      "flock(descriptor, LOCK_EX | LOCK_NB)" in QUEUE and ".os1/local-router/reading.lock" in QUEUE and
      "anyLiveAhead()" in QUEUE and "case deadline(waitedMS: Int)" in QUEUE,
      "the host's reading waits for its turn on the local model in arrival order, inside its one bound (a reading cut in the queue routes unread)")

# Ship review 3 of 449 (major): the owner's correction end to end offline: the CLI parses through the client's one
# parser, the client has a private-root fixture path, the standalone Gateway client fixture runs it against a fixture
# gateway over the REAL plugin and Core, and the release build runs that fixture on its own objects.
CLIENT_FIXTURE = (ROOT / "scripts/fixtures/RCCRuntimeGatewayClientFixture.swift").read_text()
check("static func correctArguments(_ arguments: [String]) throws -> (taskID: String, requestSHA256: String)" in GATEWAY and
      "static func correctForOfflineFixture(taskID: String, requestSHA256: String," in GATEWAY and
      "RCCRuntimeGatewayClient.correctArguments(arguments)" in MAIN and
      "static func ownerCorrectionFixture(root: URL) throws {" in CLIENT_FIXTURE and
      "RCCRuntimeGatewayClient.correctArguments(argv)" in CLIENT_FIXTURE and
      "RCCRuntimeGatewayClient.correctForOfflineFixture(" in CLIENT_FIXTURE and
      "registerRCCRuntime" in (ROOT / "scripts/fixtures/owner-correction-gateway.mjs").read_text() and
      'python3 "$script_dir/test-rcc-gateway-client-fixture.py"' in RELEASE,
      "the owner's correction runs CLI arguments -> Gateway -> os1.rcc.correct -> Core -> receipt offline, in the release build")

# Owner order 2026-11-05 (the objective function: quality, then quota, then
# latency): the build that takes a task's first reading binds without its
# provider probes when that reading names a zero-model family; the probes it
# no longer needs are stopped; Core answers locally or binds the full catalog
# before planning anything else.
check("let readsFirst = consultLocal && lawReads &&" in MAIN and
      "LocalRequestClassifier.cachedReceipt(key: readingKey, directory: readingDirectory) == nil" in MAIN and
      "RCCNativeCatalogBuilder.defersProviderProbes(trial, firstReading: true)" in MAIN and
      "await rccStopDeferredProbes(probes)" in MAIN and
      "if !probesDeferred, let codexProbe {" in MAIN and "if !probesDeferred, let claudeProbe {" in MAIN and
      "if !probesDeferred, let quotaProbe {" in MAIN and
      "for (provider, authProbe) in authProbes where !probesDeferred {" in MAIN and
      "input.providerProbesDeferred = probesDeferred" in MAIN and
      "proc_listchildpids(getpid(), &pids," in MAIN and
      # Build 449 review (2026-11-06): only discovery still running is deferred.
      "let discovered = readingDeadline.discoveryHasFinished" in MAIN and
      "probesDeferred = zeroModel && !discovered" in MAIN and
      "readingDeadline.discoveryFinished()" in MAIN,
      "the host defers its provider probes only on a task's first zero-model reading while discovery still runs, and stops them")
check('public static func defersProviderProbes(_ input: Input, firstReading: Bool) -> Bool {' in BUILDER and
      'let intent = input.routingLaw?.reading?.intent, ["self_test", "check_in"].contains(intent) else { return false }' in BUILDER and
      'if input.providerProbesDeferred { exclude(profile.provider, "probes_deferred"); continue }' in BUILDER,
      "a deferred build offers only the local row and records every admitted profile probes_deferred")
check("export function catalogProbesDeferred(catalog) {" in RUNTIME and
      "if (catalogProbesDeferred(catalog)) {" in RUNTIME and
      "if (catalogProbesDeferred(full)) { this._hold(taskID, 'catalog_probes_deferred_twice'); return; }" in RUNTIME and
      # Stage 6b fix round 3 (S6-L65): anchored on the CALL of the one zero-model decision (S6-L47 moved the
      # check-in statement into the method, so its position no longer constrained where the call sits).
      RUNTIME.count("if (this._answerZeroModel(taskID, task, catalog)) return;") == 1 and
      RUNTIME.index("if (this._answerZeroModel(taskID, task, catalog)) return;") < RUNTIME.index("if (catalogProbesDeferred(catalog)) {") <
      RUNTIME.index("// The task the plan binds: the submitted one"),
      "Core binds the full catalog after the local answers and before it plans anything else")

check("let readingWatchdog = !lawReads ? localReading.map" in MAIN and "let stageTimeout = deadline?.maximum ?? LocalRequestClassifier.timeout" in MAIN and "askCheckIn: LocalRequestClassifier.ollamaCheckInAsk(timeout: stageTimeout)" in MAIN and "askIntent: LocalRequestClassifier.ollamaIntentAsk(timeout: stageTimeout)" in MAIN, "law confirmation uses its admitted finite stage ceiling, without a hidden shorter HTTP cap or shared watchdog")
# 2026-11-13 latency: a run's health reading (a new Node process) started only
# after the App's handoff capture; the warm-up now starts as the run is
# admitted, beside the capture, and the run reuses its fresh witness.
check(APP.index("        prewarmRCCGatewayForRun()\n") < APP.index("_ = try pagingSessionHandoff(sessions[index]")
      and "gatewayPrewarmTask = Task.detached(priority: .userInitiated)" in APP
      and "let ready = (try? await OS1Runner.warmRCCRuntime()) != nil" in APP
      and "gatewayPrewarmedAt.map({ now.timeIntervalSince($0) >= 40 }) ?? true" in APP,
      "an admitted run warms the Gateway beside the App's capture, at most one at a time")
# The seal check runs beside the runtime checks; its result is read after they pass.
check("let nativeCheck = Task.detached(priority: .userInitiated)" in BRIDGE
      and BRIDGE.index("let checked = try await preflight(deadline: loopbackDeadline)") < BRIDGE.index("guard let nativeIdentity = try await nativeCheck.value")
      and BRIDGE.index("throw OS1Error.message(\"Installed RCC task-runtime modules differ from the sealed source\")")
          < BRIDGE.index("guard let nativeIdentity = try await nativeCheck.value"),
      "the installed seal check overlaps the runtime checks without reordering their errors")
check('AttemptLatencyTrace.beginSubmission()\n    let owner = try loadCurrentOwnerPolicy(), cfg = try RuntimeConfig.load()' in MAIN
      and 'defer { AttemptLatencyTrace.finish(executionID: id, sequence: 1, provider: "rcc_host") }' in MAIN
      and 'AttemptLatencyTrace.mark("gateway_ready")' in CLIENT and 'AttemptLatencyTrace.mark("submitted")' in CLIENT,
      "the host records where the seconds before Core sees the task go (timings only)")
# 2026-11-14 latency, round 2: an observed run keeps one official-SDK client
# for all its calls instead of loading the whole CLI per call. The request and
# token stay out of argv, rejections keep the CLI's shape, a call the worker
# never read goes to the CLI once, and only runBlocking uses a worker.
check("sdk.callGatewayFromCli(call.method, {expectUrl: url, timeout: call.timeout, json: true, expectFinal: false}" in CLIENT
      and "params, {defaultTimeoutMs: 10000, sharedStateMode: 'read-only'})" in CLIENT
      and "sdk.isGatewayClientRequestError(error) ? {ok: false, error: {type: 'gateway_request_error'," in CLIENT
      and 'appendingPathComponent("dist/plugin-sdk/gateway-runtime.js")' in CLIENT
      and "fs.writeFileSync(process.env.OS1_RCC_RPC_READY, 'ready\\n', {flag: 'wx', mode: 0o600});" in CLIENT
      and CLIENT.index("fs.writeFileSync(process.env.OS1_RCC_RPC_READY") < CLIENT.index("for await (const line of readline.createInterface(")
      and "{flag: 'wx', mode: 0o600}" in CLIENT and 'guard line.count <= 512, process.isRunning else { return false }' in CLIENT
      and "fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0" in CLIENT,
      "the run's client calls the CLI's own SDK function, keeps private files and exact rejections, and marks when it can read calls")
check("workers.retire() // stopped before its `ready` is read below\n            guard worker.ready else { workers.disable(); return nil }" in CLIENT
      and "// No worker, or one that certainly never read this call: the CLI below." in CLIENT
      and CLIENT.count("workers: workers") >= 8 and CLIENT.count("RPCWorkers()") == 1
      and "let workers: RPCWorkers? = rpcWorkersEnabled(fixture: fixture) ? RPCWorkers() : nil" in CLIENT
      and "throw unsuccessfulCall(call.appendingPathComponent(\"stdout.json\"))" in CLIENT,
      "a call the worker never read goes to the CLI once; only an observed run uses a worker")
check("if let known = hashedFiles.hash(url.path, identity: identity) { return known }" in CLIENT
      and "if fstat(fd, &after) == 0, fileIdentity(after) == identity {" in CLIENT
      and "Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)]" in CLIENT
      and "var poll: TimeInterval = 0.5" in CLIENT,
      "installed files are re-hashed when their identity changes, and the observer looks twice a second")
check('if method == "os1.rcc.status" || method == "health" { try? FileManager.default.removeItem(at: call) }\n                else { try? FileManager.default.removeItem(at: params) }' in CLIENT
      and 'body["delivered_time"] = delivered.timeIntervalSince1970' in (ROOT / "Sources/OS1App/ActivityDisplayTiming.swift").read_text()
      and "let delivered = Date()\n                        Task { @MainActor in" in APP,
      "a successful read through the worker removes its call folder; the App records when each activity reached it")
# 2026-11-14 diagnosis: the main actor took live activities 1.5-2.4 s late during a run.
# A run-scoped probe records stalls and the instrumented sections they happened in.
PROBE = (ROOT / "Sources/OS1App/MainStallProbe.swift").read_text()
check('if customStorageRoot == nil { MainStallProbe.shared.begin(submission.id) }\n                defer { MainStallProbe.shared.end(submission.id) }' in APP
      and 'let probe = MainStallProbe.shared.enter("activity")' in APP and 'MainStallProbe.shared.enter("agent_task")' in APP
      and 'MainStallProbe.shared.enter("save")' in APP and 'MainStallProbe.shared.enter("save_encode")' in APP
      and 'MainStallProbe.shared.enter("save_write")' in APP and 'MainStallProbe.shared.enter("post_run")' in APP
      and 'if now.timeIntervalSince(sent) >= 0.4 {' in PROBE and '"main-stalls.jsonl"' in PROBE
      and 'Timings\n/// and section names only, never conversation text.' in PROBE,
      "the App records main-actor stalls during a live run with the sections they fell in (timings only)")
# 2026-11-14: a stall also records up to three samples of the main thread's
# stack. The sampler copies everything it needs before suspending the main
# thread, writes only into a buffer allocated once, takes no lock and looks
# no symbol up while it is suspended, and always resumes it.
suspended = PROBE[PROBE.index("guard thread_suspend(thread) == KERN_SUCCESS else { return 0 }"):PROBE.index("        thread_resume(thread)\n        return count")]
check("let count = sampleMainStack(thread: thread, high: high, size: size)" in PROBE and
      "private let frameBuffer = UnsafeMutablePointer<UInt>.allocate(capacity: MainStallProbe.maximumFrames)" in PROBE and
      "if stallSamples.count < 3, lastSampleAt.map({ now.timeIntervalSince($0) >= 0.2 }) ?? true {" in PROBE and
      "// Outside the lock: the main thread may be waiting for it." in PROBE and
      all(token not in suspended for token in ("lock.lock()", "dladdr", "append(", "String(", "write(", "Date()", "print(")) and
      "frame >= low, frame <= high &- 16" in suspended and
      "if generation == stallGeneration && stallSeen { stallSamples.append(frames) }" in PROBE,
      "stall samples: nothing that could wait on the main thread runs while it is suspended, and it is always resumed")
# 2026-11-14 (delay work): the native adapter checks whether the host's
# folder contains OS-1's live tree beside the inventory read and the
# authorization (a signature check of the installed app, ~1.2 s), and reads
# the answer where it computed it before.
MAIN = (ROOT / "Sources/OS1/main.swift").read_text()
check("? Task.detached(priority: .userInitiated) { OS1SourceWatch.containedRoot(workspace: hostWorkspace) } : nil\n        timing.mark(.inventoryStarted)" in MAIN and
      "if let containedRootCheck { sourceRoot = await containedRootCheck.value } else { sourceRoot = nil }" in MAIN and
      MAIN.count("OS1SourceWatch.containedRoot(workspace: h.workspace)") == 1 and
      "sourceBound: (needsSourceRoot ? sourceRoot : OS1SourceWatch.containedRoot(workspace: h.workspace)) != nil," in MAIN,
      "the native adapter's contained-root check runs beside the inventory and authorization")
# 2026-11-15 (delay work): only a writer, a continuation or an owner isolation
# reads whether the host folder holds OS-1's live tree; a read-only attempt
# takes no source snapshot and keeps no watch (seven git reads in a tree iCloud
# evicts), the catalog asks only for an owner boundary, and a folder that
# cannot hold the root the installed app names is answered without a
# signature check or git.
TASK_QUALITY = (ROOT / "Sources/OS1/TaskQualityRuntime.swift").read_text()
check("let needsSourceRoot = t.continuation != nil || t.selectedConfig.scope == .workspaceWrite ||\n            t.selectedConfig.permissionProfile == .workspaceWrite || t.executionIsolation != nil || t.executionIsolationSHA256 != nil" in MAIN and
      "if let protectedRoot, t.selectedConfig.scope == .workspaceWrite {\n            protectedSourceAtDispatch = .init(root: protectedRoot, head: gitHead(protectedRoot)," in MAIN and
      "capture: { OS1SourceWatch(root: $0, head: nil, fingerprint: nil) })" in MAIN and
      "sourceBound: @autoclosure () -> Bool," in TASK_QUALITY and "let bound = sourceBound()" in TASK_QUALITY and
      "case .named(let named): guard LocalProjectWorkspace.executionPath(named).hasPrefix(prefix) else { return nil }" in (ROOT / "Sources/OS1/SelfUpdateCommands.swift").read_text(),
      "the contained-root check runs only where its answer is read, and never for a folder that cannot hold the named root")
# 2026-11-14 (stack samples of live-run stalls): the sidebar poll (every 3 s)
# read the published conversations per element for every native pin and
# republished the native rows twice per pin. Owners are now looked up from
# one pass per snapshot, the rows are published once and only on a change,
# and the sidebar orders the conversations once per update.
check("let all = sessions\n        return all.indices.filter { (provider == .codex ? all[$0].codexSessionID : all[$0].claudeSessionID) == id }" in APP and
      "let ownersByNativeID = nativeOwnerIndexMap(provider)" in APP and "let owners = ownersByNativeID[id] ?? []" in APP and
      "if rowsChanged { nativeSessions = rows }" in APP and "nativeSessions[index].isPinned = pin.pinned" not in APP and
      "let visible = store.filteredSessions" in APP and
      "ForEach(visible) { session in\n                        if session.id == visible.first?.id && session.pinnedAt != nil {" in APP and
      "return all.indices.sorted { left, right in" in APP,
      "the sidebar poll and the sidebar never walk the published conversations per pin or per row")
# 2026-11-15 (delay work): the installed build's source evidence (three git
# reads, 10 s timeouts, in a tree whose git directory iCloud evicts) is kept in
# one private record for every OS-1 process, bound by lstat alone to the
# .git entry, HEAD, commondir, configs (linked ones followed; the system's
# too), packed-refs, grafts, replace refs, shallow, alternates, reftable and
# the branch ref (never ctime or flags), git's environment and binary,
# written only when that state did not move while git ran and, after git's
# reads, the refs are files, the branch ref an object name and no config
# includes another; a process keeps a finished signature verdict for 30 s
# (never a timeout) and asks the source tree every time.
SELF_UPDATE = (ROOT / "Sources/OS1/SelfUpdateCommands.swift").read_text()
check("sourceMatches: { os1SourceRootMatchesRecorded($0, commit: $1) })" in SELF_UPDATE and
      SELF_UPDATE.count("sourceMatches: os1SourceRootMatches)") == 1 and
      'appendingPathComponent(".os1/rcc-runtime/source-root-evidence.json"),' in SELF_UPDATE and
      'home: ProcessInfo.processInfo.environment["HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }' in SELF_UPDATE and
      "static let usableFor: TimeInterval = 7 * 86_400" in SELF_UPDATE and
      'var paths = [gitDirectory + "/HEAD", gitDirectory + "/commondir", gitDirectory + "/config.worktree",' in SELF_UPDATE and
      'if let ref { paths.append(commonDirectory + "/" + ref) }' in SELF_UPDATE and
      "st_ctimespec" not in SELF_UPDATE.split("struct OS1SourceRootEvidenceStore")[1].split("func os1SourceRootMatchesRecorded")[0] and
      "info.st_flags & dataless == 0" in SELF_UPDATE and
      "if let before, let after = OS1SourceRootEvidenceStore.observe(root: root, configs: store.outsideConfigs, verifying: true),\n           after == before {" in SELF_UPDATE and
      'guard name.hasPrefix("refs/heads/"), name != "refs/heads/.invalid", !name.contains(".."),' in SELF_UPDATE and
      'for path in [gitDirectory + "/reftable", commonDirectory + "/reftable"] where lstat(path, &info) == 0 { return nil }' in SELF_UPDATE and
      'value.range(of: "^([0-9a-f]{40}|[0-9a-f]{64})$", options: .regularExpression) != nil else { return nil }' in SELF_UPDATE and
      '!text.lowercased().contains("include") else { return nil }' in SELF_UPDATE and
      '"/Applications/Xcode.app/Contents/Developer/usr/share/git-core/gitconfig",' in SELF_UPDATE and
      '"environment=" + sha256Hex(Data(relevant.utf8))' in SELF_UPDATE and
      "let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)" in SELF_UPDATE and
      "let fd = open(path, O_RDONLY | O_NONBLOCK | (follow ? 0 : O_NOFOLLOW))" in SELF_UPDATE and
      "InstalledOS1SourceMetadataMemo" not in SELF_UPDATE and
      'guard let result = try? commandOutput("/usr/bin/codesign", ["--verify", "--strict", installedAppURL.path], timeout: 20)\n    else { return false }' in SELF_UPDATE and
      "signatureVerified: installedOS1SignatureVerified," in SELF_UPDATE and
      "if marked, store.usable(root: root, commit: commit, now: now) != nil { return true }" in SELF_UPDATE and
      "(info.st_mode & 0o022) == 0" in SELF_UPDATE and "attributes: [.posixPermissions: 0o600]) else { return }" in SELF_UPDATE and
      "case .differs: store.remove(root: root, commit: commit)" in SELF_UPDATE and "case .unknown: break" in SELF_UPDATE and
      "detachNewThread" not in SELF_UPDATE and "static let reuseFor: TimeInterval = 30" in SELF_UPDATE and
      "guard installedOS1SourceEvidenceRecordSelfTest() else" in MAIN and 'case "self-test-source-evidence":' in MAIN,
      "the installed source evidence is shared across processes, exact to git's inputs, and never waits on git while it stands")
# 2026-11-15 (App main actor, idle and in runs): the maintenance tick ran in
# two loops (every ~1.5 s); its one publish per tick (a nil approval over nil)
# stays, since it re-renders what the tick changed unpublished; it read the published conversations per
# element, and every render rebuilt the garden's rows by joining and counting
# every conversation's current answer (the rows never show it); outcome files
# were decoded every tick. The garden keeps publishing hidden or shown: its
# page tracks arrivals from those snapshots.
GARDEN = (ROOT / "Sources/OS1App/SimulationGardenView.swift").read_text()
SELF_UPDATE_CONTEXT = (ROOT / "Sources/OS1Context/SelfUpdate.swift").read_text()
check("if nativeAppApproval == nil { nativeAppApproval = NativeAppApproval.pending(submissions: submissions) }" in APP and
      "let pending = NativeAppApproval.pending(submissions: submissions) { nativeAppApproval = pending }" not in APP and
      "guard !store.nativePresenceAcceptance, !store.maintenanceLoopRunning else { return }\n            while !Task.isCancelled {\n                store.runMaintenanceTick()" in APP and
      "OS1SimulationGarden(snapshot: gardenSnapshot, onAction: gardenAction)" in APP and ".hidden(accentHex:" not in APP and
      "let outcome = simulationOutcomeSummary(session)\n            let latestOwnerAt = outcome.requestAt" in APP and
      "try simulationOutcomeSummarySelfTest()" in APP and
      "guard ready, lastJSON.isEmpty || snapshot != lastPublished, let bytes = try? JSONEncoder().encode(snapshot)," in GARDEN and
      "snapshot.visible, let bytes" not in GARDEN and
      "let all = sessions, running = activeRuns\n        for index in all.indices {" in APP and
      "for session in sessions where session.taskContext?.sourcePreparation != nil && selfUpdateHold == nil {" in APP and
      "return outcomeDecodes.outcomes(directory: directory, names: names.filter { $0.hasSuffix(\".json\") }) { url in" in SELF_UPDATE_CONTEXT and
      "guard stat(url.path, &info) == 0 else {" in SELF_UPDATE_CONTEXT and
      "guard case .read(let outcome) = decode(url) else { return nil }" in SELF_UPDATE_CONTEXT and
      "guard let data = try? Data(contentsOf: url) else { return .unread }" in SELF_UPDATE_CONTEXT,
      "the App's maintenance runs once per 3 s (one publish per tick, as before), and the garden publishes as before without building every answer")
check('if CommandLine.arguments.contains("--rpc-worker") { RCCRuntimeGatewayClient.offlineFixtureUsesRPCWorker = true }' in CLIENT_FIXTURE
      and "sys.argv[1]=='fixture-rpc-worker'" in CLIENT_FIXTURE
      and 'try require(fallbackCounts["worker_load_fails"] == 1 && fallbackCounts["worker_load_hangs"] == 1,' in CLIENT_FIXTURE,
      "the offline client suite runs through the worker too, and a worker that never loaded falls back exactly once")
# Stage 6b (LEAD-DECISIONS-6 S6-L13, REVIEW-6A N2): the two copies of the price alias map agree. Swift's
# `ModelPriceTable.priceAliases` prices the catalog's rows; the policy's `price_aliases` is what the routing-law
# compiler resolves (and the compiled table records). Each was pinned to the same pair by its own test, never compared.
PRICE_TABLE_SWIFT = (ROOT / "Sources/OS1Context/ModelPriceTable.swift").read_text()
alias_line = [line for line in PRICE_TABLE_SWIFT.splitlines() if "public static let priceAliases: [String: String] = [" in line]
check(len(alias_line) == 1 and alias_line[0].rstrip().endswith("]"),
      "stage 6b: ModelPriceTable.priceAliases is one dictionary literal on one line")
swift_aliases = dict(re.findall(r'"([^"]+)"\s*:\s*"([^"]+)"', alias_line[0].split("= [", 1)[1]))
check(swift_aliases and swift_aliases == SHIPPED_POLICY["price_aliases"] and
      json.loads(SHIPPED_TABLE_TEXT)["price_aliases"] == SHIPPED_POLICY["price_aliases"],
      "stage 6b: the Swift price alias map, the policy's price_aliases and the compiled table's agree")
# Release 6c, fix round 2 (lead decisions S6-L79, S6-L80, S6-L81, S6-L84; review finding S6C-T2): the host wiring of
# the local reader's correction check. main.swift only calls the pure plan (`CorrectionCheck.plan`, fixture-tested per
# guard), runs it (`CorrectionCheck.run`) and assigns the answers before the build. Each pin below fails under its
# mutation: the hard-zero argument dropped, the assignment deleted, the answers keyed by the whole request.
# Fix round 6c-2b (lead decisions S6-L86 to S6-L90 and S6-L94): the pins follow the round's edits, and three more pin
# what the first ones let through (review finding T2-5): the plan's facts read before bindCatalog, a second call or a
# hand-built plan in main.swift, the assignment inside a condition or followed by another write to `input`.
CORRECTION = (ROOT / "Sources/OS1Context/CorrectionCheck.swift").read_text()
check(MAIN.count("CorrectionCheck.plan(") == 1 and
      "let (correctionRouteTest, correctionV2, correctionIDs) =\n"
      "        (request.mode == .explicitRoutingTest, input.routingIntentPolicyVersion != nil, Set(input.profiles.map(\\.model)))" in catalog_profile and
      "let plan = CorrectionCheck.plan(explicitRouteTest: correctionRouteTest, hardZero: forbidsModel, v2Intent: correctionV2,\n"
      "            request: correctionText, knownModelIDs: correctionIDs, lawReading: lawReading,\n"
      "            stored: CorrectionCheck.stored(key: correctionKey, directory: CorrectionCheck.storeDirectory()))" in catalog_profile and
      "let forbidsModel = request.budget.forbidModelGeneration == true" in catalog_profile and
      "let readingTaskID = request.taskID" in catalog_profile and
      # Release 7a (PLAN-7A-P2 step 5 item 2): the request without its speed words (the request itself when none).
      "let correctionText = input.intentText ?? request.request" in catalog_profile and
      "let correctionKey = CorrectionCheck.storeKey(taskID: readingTaskID, requestSHA256: request.requestSHA256)" in catalog_profile,
      "6c: the host's plan gets the build's facts: the explicit route test, the hard zero (forbidsModel), the v2 path, "
      "the request, the configured ids, the reading's state and the task's stored receipt")
check("let readingStoredBefore = consultLocal &&\n"
      "        LocalRequestClassifier.cachedReceipt(key: readingKey, directory: readingDirectory) != nil" in catalog_profile and
      catalog_profile.index("let readingStoredBefore = consultLocal &&") < catalog_profile.index("let localReading = consultLocal ? Task.detached {") and
      "let lawReading: CorrectionCheck.LawReading\n"
      "        if let reading = await localReading?.value {\n"
      "            lawReading = readingStoredBefore ? .storedBefore : .taken(outcome: reading.outcome)\n"
      "        } else { lawReading = .notConsulted }" in catalog_profile and
      catalog_profile.index("if let reading = await localReading?.value {") < catalog_profile.index("let plan = CorrectionCheck.plan("),
      "6c: the first-build marker is read before the reading starts, and the plan is made after the task's reading "
      "(its outcome is one of the plan's facts)")
check("return await rccCorrectionCheck(plan, key: correctionKey, deadline: readingDeadline)" in catalog_profile and
      "func rccCorrectionCheck(_ plan: CorrectionCheck.Plan, key: String, deadline: CatalogReadingDeadline?," in MAIN and
      "let stage = deadline?.maximum ?? LocalRequestClassifier.timeout\n    let bound = CorrectionCheck.bound(stage: stage)" in MAIN and
      "let receipt = await CorrectionCheck.run(plan, key: key, directory: CorrectionCheck.storeDirectory(home: home), stage: stage," in MAIN and
      "done.resume(returning: LocalRouterBridge.installedModelNames(timeout: bound))" in MAIN and
      "if let line = CorrectionCheck.receiptLine(plan, receipt) {" in MAIN and
      "CorrectionCheck.check(" not in MAIN and "CorrectionCheck.store(" not in MAIN and "ollamaAsk" not in section(MAIN, "func rccCorrectionCheck(", "/// Build 441 part 2: the local classifier's reading"),
      "6c: the host runs the plan through CorrectionCheck.run (the per-task store, one bounded call within min(stage, 20 s)), "
      "and never calls the reader or the store itself")
check(MAIN.count("input.correctionCheck") == 1 and
      "input.correctionCheck = await correctionCheck.value?.answers" in catalog_profile and
      catalog_profile.index("let correctionCheck = Task.detached { [localReading] () -> CorrectionCheck.Receipt? in") <
      catalog_profile.index("input.correctionCheck = await correctionCheck.value?.answers") <
      catalog_profile.index("do { output = try RCCNativeCatalogBuilder.build(input) }") and
      "defer { correctionCheck.cancel() }" in catalog_profile,
      "6c: the check is awaited and its answers are assigned to input.correctionCheck before the catalog build")
plan_body = section(CORRECTION, "public static func plan(explicitRouteTest: Bool, hardZero: Bool, v2Intent: Bool, request: String,",
                    "/// The check's own bound:")
run_body = section(CORRECTION, "public static func run(_ plan: Plan, key: String, directory: URL,", "/// The private stderr receipt line of a build:")
scope_body = section(CORRECTION, "public static func scope(request: String, knownModelIDs: Set<String>) -> Scope {", "/// Whether an older segment mentions")
check("if explicitRouteTest { return .nothing(.explicitRouteTest) }\n        if hardZero { return .nothing(.hardZero) }\n"
      "        if v2Intent { return .nothing(.v2Intent) }" in plan_body and
      "switch scope(request: request, knownModelIDs: knownModelIDs) {\n        case .skip(let why): return .nothing(why)\n"
      "        case .segment(let latest): segment = latest\n        }" in plan_body and
      "if let stored { return .reuse(segment: segment, stored) }" in plan_body and
      "case .storedBefore: return .nothing(.notFirstBuild)" in plan_body and
      'case .taken(let outcome) where outcome != "adopted": return .unavailable(segment: segment)' in plan_body and
      "case .notConsulted: return .nothing(.noLocalReading)" in plan_body and
      "case .taken: return .ask(segment: segment)" in plan_body and plan_body.count(".ask(segment:") == 1 and
      "let all = RCCNativeCatalogBuilder.continuationSegments(request)" in scope_body and "let latest = all[0]" in scope_body and
      "return .segment(latest)" in scope_body and ".segment(request)" not in CORRECTION and "segment: request" not in CORRECTION,
      "6c: the plan's guards, and its one segment is the latest correction (continuationSegments(request)[0]), never the whole request")
check("case .ask(let segment):" in run_body and "let receipt = await check([segment], timeout: bound(stage: stage)," in run_body and
      'if receipt.outcomes != ["cancelled"], !Task.isCancelled { store(Stored(receipt, asked: [segment]), key: key, directory: directory) }' in run_body and
      "if !Task.isCancelled { store(Stored(receipt, asked: [segment]), key: key, directory: directory) }" in run_body and
      run_body.count("store(") == 2 and
      "public static let maximumStoredBytes = 4_096, maximumStoredFiles = 2_048" in CORRECTION and
      "public static let maximumStoredAge: TimeInterval = 7 * 24 * 3600" in CORRECTION and
      "let entry = stored.segments[segmentKey(segment)]" in run_body and
      "answers: entry?.answer.map { [segment: $0] } ?? [:]" in run_body and
      "if let answer = decode(raw) { answers[segment] = answer; outcomes.append(answer.rawValue) }" in CORRECTION and
      "public static let maximumBound: TimeInterval = 20" in CORRECTION and
      "public static func bound(stage: TimeInterval) -> TimeInterval { min(stage, maximumBound) }" in CORRECTION and
      'home.appendingPathComponent(".os1/rcc-runtime/correction-checks", isDirectory: true)' in CORRECTION,
      "6c: the run asks about, keeps and reuses the plan's segment, and the answers are keyed by that segment")
# Release 6d (lead decision S6D-L6): the correction reading lives in the one parser, CorrectionReading.swift; v1Reading
# calls it for every continuation and reads no answer itself.
READER = (ROOT / "Sources/OS1Context/CorrectionReading.swift").read_text()
reading_body = section(READER, "static func readSegments(_ segments: ArraySlice<String>, rawOriginal: () -> String, originalScan: () -> B.HeldScan?,\n"
                       "                             onBlankOriginal: ((String) -> Void)?, input: B.Input, source: B.Input, remaining: () -> String?,\n"
                       "                             onOperation: ((B.ReaderOperation) -> Void)?, known: Set<String>, korean: Bool,\n"
                       "                             onOutOfScopeOriginalEffort: ((String?) -> Void)? = nil, onOutOfScopeCorrection: ((Int) -> Void)? = nil) -> Reading? {",
                       "\n        return answer(walk())\n    }\n}")  # fix design T7 (critic conflict 25): the walk and answer()
check(BUILDER.count("input.correctionCheck") == 0 and READER.count("input.correctionCheck") == 1 and
      "let segments = thread.segments" in BUILDER and
      "return CorrectionReading.read(input, segments: segments, rawOriginal: {" in BUILDER and
      "        }, onBlankOriginal: onBlankOriginal, source: source, remaining: {" in BUILDER and
      "        }, onOperation: onOperation, known: known, legacy: legacy, outputLanguage: outputLanguage,\n"
      "           onOutOfScopeOriginalEffort: onOutOfScopeOriginalEffort, onOutOfScopeCorrection: onOutOfScopeCorrection)" in BUILDER and
      "let reading = readSegments(segments[...], rawOriginal: rawOriginal, originalScan: originalScan, onBlankOriginal: onBlankOriginal,\n"
      "                                   input: input, source: source, remaining: remaining, onOperation: onOperation, known: known, korean: korean,\n"
      "                                   onOutOfScopeOriginalEffort: onOutOfScopeOriginalEffort, onOutOfScopeCorrection: onOutOfScopeCorrection)\n" in READER and
      "if segments.count > 1, let answer = input.correctionCheck?[segments[0]], answer != .no {\n" in READER and
      "if nothing || CorrectionCheck.effortReading(segments[0], knownModelIDs: known) {\n" in READER and
      "if olderConstraint(older, basis, originalScan: originalScan) == true {" in READER and
      READER.count("readSegments(segments[...], rawOriginal: rawOriginal, originalScan: originalScan, onBlankOriginal: onBlankOriginal,") == 1 and "readSegments(older" not in READER and
      "correctionCheck" not in reading_body and "readSegments(" not in reading_body and
      "        if let reading { return reading }\n" in READER and
      "codex = exampleNamesCodex(older, basis, input: input)" in READER and READER.count("exampleNamesCodex(") == 2 and
      'guard task == "auto" else { return task == "codex" }' in section(READER, "static func exampleNamesCodex(", "static func readSegments("),
      "6c (S6-L79): the builder reads the reader's answer for the newest segment only, under that segment's text; the "
      "whole continuation is read once, by 6b's reading, which consults no answer, and the gate judges that reading (6d "
      "S6D-L6: in CorrectionReading; S6D-L16, fix design T4-D1)")
# Release 6d, at the rebase onto 8a (fix design T5, K9; S6D-L14): one request-language rule and one thread language. No
# second detector: the correction reading and ModelCorrection choose no language from a segment's letters, and the
# reading computes the thread's language once from the whole request under the response language it is given.
MODEL_CORRECTION = (ROOT / "Sources/OS1Context/ModelCorrection.swift").read_text()
SOURCES_TEXT = "\n".join(f.read_text() for f in sorted((ROOT / "Sources").rglob("*.swift")))
check("RoutingIntent.hasHangul(" not in READER and "RoutingIntent.hasHangul(" not in MODEL_CORRECTION and
      "language ??" not in MODEL_CORRECTION and "detectOwnerWords" not in SOURCES_TEXT and
      READER.count("OS1ReplyLanguage.sentenceIsKorean(for: input.request, outputLanguage: outputLanguage)") == 1 and
      READER.count("sentenceIsKorean(") == 1 and "forRequest(" not in READER and
      "legacy: legacy, outputLanguage: outputLanguage,\n" in BUILDER and
      "v1ExactReading(input, outputLanguage: outputLanguage)" in BUILDER and
      "if let parts = ExecutionSteering.continuationParts(request) { return detect(parts.correction) ?? detect(parts.original) }" in
      (ROOT / "Sources/OS1Context/Localization.swift").read_text(),
      "6d T5 (K9, S6D-L14): no second language detector; CorrectionReading computes one thread language from the whole "
      "request under the given response language; A-OPT lives in OS1ReplyLanguage.detect")
# Release 6d fix round (fix design T1b-4): the host reads a carried amendment as the Auto request it is, with one function;
# the fresh R2 binding keeps the mark.
check("let autoRequest = request.mode == .auto && SessionHandoff.readsAsAuto(preference: host.providerPreference, context: host.context)" in catalog_profile and
      catalog_profile.index("let autoRequest = ") < catalog_profile.index("let profileConsults = ") and MAIN.count("SessionHandoff.readsAsAuto(") == 1,
      "6d T1b-4: the host reads a carried amendment as Auto for its profile and local consult")
check("providerCarried: handoff.providerCarried == true" in section(MAIN, "private func rccFreshR2Binding(", "\n}\n"),
      "6d T1b-4: the fresh R2 binding keeps the handoff's carried mark")
check("return words.effort != nil || words.modelFamily != nil || ProviderRequest.directed(segment) != nil" in READER and
      "$0.kind == .provider" not in section(READER, "static func olderConstraint(", "static func exampleNamesCodex("),
      "6c (S6-L84): an older segment's provider is a constraint only when the segment directs a provider")
check(catalog_profile.count("try RCCRoutingIntentIngress.bindCatalog(&input, request: request)") == 1 and
      catalog_profile.index("try RCCRoutingIntentIngress.bindCatalog(&input, request: request)") <
      catalog_profile.index("let (correctionRouteTest, correctionV2, correctionIDs) ="),
      "6c-2b (S6-L94): the plan's facts are read after bindCatalog (which sets the v2 policy version the plan reads)")
check(MAIN.count("rccCorrectionCheck(") == 2 and
      not any(shape in MAIN for shape in (".ask(segment:", ".reuse(segment:", ".unavailable(segment:")),
      "6c-2b (S6-L94): main.swift calls rccCorrectionCheck once (its definition and one call) and builds no plan by hand")
check("\n    input.correctionCheck = await correctionCheck.value?.answers\n    input.now = Date()\n"
      "    input.providerProbesDeferred = probesDeferred\n    let output: RCCNativeCatalogBuilder.Output\n"
      "    do { output = try RCCNativeCatalogBuilder.build(input) }\n" in catalog_profile,
      "6c-2b (S6-L94): the assignment of input.correctionCheck is unconditional and the last write to input before the build "
      "but the build time and the probe flag")
check("!ModelCorrection.inspect(text, knownModelIDs: knownModelIDs).words.isEmpty || idPrefixed(text)" in CORRECTION and
      '.range(of: #"(?:gpt|claude|codex)-[a-z0-9]"#, options: .regularExpression) != nil' in CORRECTION,
      "6c-2b (S6-L88): the host's mention test counts every token that starts with gpt-, claude- or codex-")
check('if CommandLine.arguments.contains("--stage6c-correction-check-only") { try runStage6cCorrectionCheckFixtures(); return }' in CONTEXT_TESTS and
      CONTEXT_TESTS.count("try runStage6cCorrectionCheckFixtures()") == 2,
      "6c: the correction-check fixture runs on its own flag and in the full (release-gated) OS1ContextTests run")
# Release 9b (stage9b/DESIGN-9B.md; lead item 8): main.swift's own wiring of the task text, which no fixture runs (the host
# fixture restates it): the reading text is decided once, before the reading starts, by the pure builder function; the
# reading gets that text and its hash; every cached-receipt lookup of the build uses the reading's key; both routing_law
# sites state reading_text; the correction check keeps the request and its hash; the status card looks the receipt up
# through the candidate-key function (ruling R6b).
catalog_9b = section(MAIN, "private func rccNativeCatalog(", "\nfunc rccLocalClassification(")
# Release 7a (S7-L18): the reading text is decided by `lawReading` on the request without its speed words; the wire's
# "task" stays 9b's (`isTask`), and the hash follows the text read whenever it differs from the request.
check('let lawReading = RCCNativeCatalogBuilder.lawReading(request: request.request, policy: lawSelection.policy, mode: request.mode,' in catalog_9b and
      "let readingText = lawReading.text" in catalog_9b and "let readsTaskText = lawReading.isTask" in catalog_9b and
      "let readingSHA256 = readingText != request.request ? RCCRuntimeContract.digest(Data(readingText.utf8)) : request.requestSHA256" in catalog_9b and
      "await rccLocalClassification(taskID: readingTaskID, requestSHA256: readingSHA256, request: readingText," in catalog_9b and
      catalog_9b.count("rccLocalClassification(") == 1,
      "9b: the local reading is given the reading text (the task text or the request) and the hash of the text read")
check("let readingKey = LocalRequestClassifier.readingKey(taskID: readingTaskID, request: request.request,\n"
      "                                                       requestSHA256: request.requestSHA256, readingText: readingText)" in catalog_9b and
      catalog_9b.count("LocalRequestClassifier.cachedReceipt(key: readingKey, directory: readingDirectory)") == 3 and
      catalog_9b.count("LocalRequestClassifier.cachedReceipt(") == 3 and "LocalRequestClassifier.cacheKey(" not in catalog_9b,
      "9b: the three cached-receipt lookups of a catalog build use the key of the text read")
check(catalog_9b.count("RoutingLaw.catalogLaw(policy: lawSelection.policy, receipt: reading, readingText: readsTaskText ? \"task\" : nil)") == 2 and
      catalog_9b.count("RoutingLaw.catalogLaw(") == 3 and
      "RoutingLaw.catalogLaw(policy: lawSelection.policy, receipt: nil)" in catalog_9b,
      "9b: both routing_law sites with a reading state reading_text when the task text was read (the hard zero's has no reading)")
check("request: correctionText, knownModelIDs: correctionIDs" in catalog_9b and
      "let correctionText = input.intentText ?? request.request" in catalog_9b and
      "let correctionKey = CorrectionCheck.storeKey(taskID: readingTaskID, requestSHA256: request.requestSHA256)" in catalog_9b,
      "9b: the correction check reads the request and keeps its key on the request's hash")
status_lookup = section(MAIN, "func rccStatusClearedByLocalReading(", "\n}\n")
check("RCCNativeCatalogBuilder.lawReadingKeys(taskID: taskID, request: request," in status_lookup and
      "LocalRequestClassifier.cacheKey(" not in status_lookup and
      "hasMaterial: !ownerAllowedSources.isEmpty, coreRouting: t.coreRouting," in MAIN and
      "profileModelIDs: Set((config.executionProfiles ?? [:]).values.map(\\.model))))" in MAIN,
      "9b (R6b): the status card looks the task's receipt up under the candidate keys of the catalog that stored it")
# Fix design T4-D2 (S6D-L13 as amended; the fallback pin of review finding A-50, T8 C14): read()'s fallback takes the
# newest segment that names any effort; two or more cancel.
_FALLBACK = ("        var intent = legacy\n        let newest = newestEffort(segments)\n"
             "        if newest.named { intent.effort = newest.effort }\n        return (.none, intent)\n")
check(_FALLBACK in READER and READER.index("        if let reading { return reading }\n") < READER.index(_FALLBACK) and
      READER.count("return (.none, intent)") == 1 and "compactMap({ RoutingIntent.parse($0).effort }).first" not in READER and
      "public static func effortIntents(_ text: String) -> Set<String>" in (ROOT / "Sources/OS1Context/RoutingIntent.swift").read_text(),
      "6d (S6D-L13, fix design T4-D2): the effort-only fallback reads the newest segment that names any effort; two or more cancel; "
      "when no segment speaks about the model, read() returns the legacy reading v1Reading passes, with the newest effort "
      "(S6D-L13 as A-08 amends it; known limit, open question 3: the legacy family may come from a quoted id; T8 C14)")
# 8i (LEAD-DECISIONS-8I.md 8I-L8, decision 2): the host passes the Core a cancel grace above its own native
# cancel ladder (the CLI's grace, then SIGTERM, then SIGKILL after the kill delay), so a record the CLI returns
# inside the ladder is never dropped; and at or below 10.5 s, under the Swift observer that gives up 15 s after
# it decided to cancel (RCCRuntimeGatewayClient: min(15, limits.rpc + 2)).
_ladder = {name: int(value.replace("_", "")) for name, value in re.findall(
    r"^export const (NATIVE_CANCEL_GRACE_MS|NATIVE_CANCEL_KILL_MS|CORE_CANCEL_MARGIN_MS) = ([0-9_]+);$", PLUGIN, re.M)}
check(sorted(_ladder) == ["CORE_CANCEL_MARGIN_MS", "NATIVE_CANCEL_GRACE_MS", "NATIVE_CANCEL_KILL_MS"] and
      "export const CORE_CANCEL_GRACE_MS = NATIVE_CANCEL_GRACE_MS + NATIVE_CANCEL_KILL_MS + CORE_CANCEL_MARGIN_MS;" in PLUGIN and
      "{cancelGraceMs = NATIVE_CANCEL_GRACE_MS, cancelKillMs = NATIVE_CANCEL_KILL_MS} = {}) {" in PLUGIN and
      PLUGIN.count("cancelGraceMs: CORE_CANCEL_GRACE_MS,") == 1 and
      "cancelGraceMs: CORE_CANCEL_GRACE_MS," in section(PLUGIN, "starting = createRCCRuntime({ stateDir,", "hostAutoPlan: true,"),
      "8i: the host passes the Core its cancel grace, derived from the native cancel ladder's own constants")
_core_grace = _ladder["NATIVE_CANCEL_GRACE_MS"] + _ladder["NATIVE_CANCEL_KILL_MS"] + _ladder["CORE_CANCEL_MARGIN_MS"]
check(_core_grace > _ladder["NATIVE_CANCEL_GRACE_MS"] + _ladder["NATIVE_CANCEL_KILL_MS"] and _core_grace <= 10_500 and
      "Date().addingTimeInterval(min(15, limits.rpc + 2))" in CLIENT,
      f"8i: the Core's cancel grace ({_core_grace} ms) exceeds the native ladder and stays at or below 10.5 s, under the "
      "Swift cancel observer's 15 s")
check("cancelGraceMs = 5_000" in RUNTIME or "cancelGraceMs = 5000" in RUNTIME,
      "8i: the Core's own default cancel grace stays 5 s; the host passes its own")
# 8i H3 (8I-L8, decision 1): one rule for fresh and resumed Codex write cancels: the adapter's owned-writer
# attestation (native_writer_owned, true or absent) is named in all four strict lists, and the Core requires it.
_CONTRACT = (ROOT / "Sources/OS1Context/RCCRuntimeContract.swift").read_text()
_CAPTURE = (PLUGIN_ROOT / "routing-outcome-capture.mjs").read_text()
check("'cli_identity', 'write_refusal', 'native_writer_owned'];" in RUNTIME and
      "(!Object.hasOwn(result, 'native_writer_owned') || result.native_writer_owned === true)" in RUNTIME and
      "'native_writer_owned'];" in _CAPTURE and
      'case nativeWriterOwned = "native_writer_owned"' in _CONTRACT and '"native_writer_owned"' in
      section(_CONTRACT, "static let recordShape", "\n"),
      "8i H3: native_writer_owned is named in the Core, capture, Swift CodingKeys and recordShape lists")
_owned_cancel = section(RUNTIME, "  async _settledOwnedWriteCancel(result, ticket) {", "  _authorizeHandback(")
check("result.native_writer_owned !== true" in _owned_cancel and "native_resume_session_id" not in _owned_cancel and
      "{turn_end_basis: 'cancelled_owned_process_exited', native_writer_owned: true});" in RUNTIME and
      "(last.native_writer_owned === true || last.resumed_native_session === false) &&" in
      section(RUNTIME, "function settledCancelledWrite(child) {", "\n}\n"),
      "8i H3: the write-cancel basis needs the adapter's attestation, fresh or resumed; stored 8h entries keep theirs")
# 8i H3 (lead, after the review of 2026-12-11): the adapter's side of the attestation is pinned too. Only an ORDERLY
# exit of the own app-server counts (seen gone after stdin EOF, before any signal: a writer that had to be signalled
# may leave a tool child of its turn running), and the fact is read only after close(), for an owned writer.
_close = MAIN[MAIN.index("private(set) var processExitObserved = false"):]
_close = _close[_close.index("    func close() {"):_close.index("func stderr() -> Data {")]
# (8t H1, after the review of 2026-12-12: each substring is tested with `in` before `.index`, so a mutant that removes
# one fails this check instead of crashing the script.)
check(_close.count("processExitObserved = !process.isRunning") == 1 and
      "process.terminate()" in _close and "try? input.fileHandleForWriting.close()" in _close and
      _close.index("processExitObserved = !process.isRunning") < _close.index("process.terminate()") and
      _close.index("try? input.fileHandleForWriting.close()") < _close.index("processExitObserved = !process.isRunning") and
      MAIN.count("processExitObserved = !process.isRunning") == 1 and MAIN.count("processExitObserved = true") == 0,
      "8i H3: close() attests only an orderly exit (after stdin EOF, before SIGTERM or SIGKILL)")
_attest = "rejection.nativeWriterOwned = appServer.ownsThreadWriter && appServer.processExitObserved"
# 8j J1: three assignments now (the interrupted rejection, the success-path record, the failure record).
check(MAIN.count(_attest) == 1 and MAIN.count("nativeWriterOwned = ") == 3 and
      "appServer.close()" in MAIN[MAIN.index("if rejection.nativeTurnTerminated == true {"):MAIN.index(_attest)] and
      MAIN.index(_attest) - MAIN.index("if rejection.nativeTurnTerminated == true {") < 400 and
      "RCCNativeAttemptOutcome.writerOwned(" in MAIN,
      "8i H3: the attestation is set once, after appServer.close(), for an owned writer whose orderly exit was seen")
# 8j J1 (LEAD-DECISIONS-8J.md 8J-L1): a stop in the last second of a Codex write turn. The SUCCESS path captures the
# same attestation right after it closed its own app-server writer (between the "turn_completed" and "writer_closed"
# marks, after appServer.close()), carries it on the returned execution (and so on every rejection built from that
# execution), and the record assembly reads a returned execution's attestation for a workspace-write row only.
_capture = "codexWriterOwned = appServer.ownsThreadWriter && appServer.processExitObserved"
_success = section(MAIN, 'AttemptLatencyTrace.mark("turn_completed")', 'AttemptLatencyTrace.mark("writer_closed")')
check(_capture in _success and "appServer.close()" in _success and
      _success.index("appServer.close()") < _success.index(_capture) and
      MAIN.count(_capture) == 1 and MAIN.count("codexWriterOwned = ") == 2 and
      "    var codexWriterOwned = false\n" in MAIN and
      MAIN.count("nativeWriterOwned: codexWriterOwned") == 1 and
      "nativeWriterOwned: codexWriterOwned" in section(MAIN, "    let candidate = ProviderExecution(",
                                                       'AttemptLatencyTrace.mark("candidate_built")') and
      "nativeToolBreakdowns: nativeToolBreakdowns, nativeWriterOwned: nativeWriterOwned)" in
      section(MAIN, "    func appendingOutput(_ note: String) -> ProviderExecution {", "let selfRepairFailurePrefix") and
      "    var nativeWriterOwned: Bool = false\n" in section(MAIN, "struct ProviderExecution {",
                                                           "    func appendingOutput("),
      "8j J1: the Codex success path captures the owned-writer attestation right after its own close() and carries "
      "it on the returned execution (and through appendingOutput)")
# 8j J1: the Desktop-run branch, the Claude branch and interruptedExecution never set it.
_desktop = section(MAIN, "executedDesktopVisibility = codexExecutionDesktopVisibility(ownsThreadWriter: false)",
                   "            // No alternate turn is dispatched after an ambiguous failure.")
_claude = section(MAIN, "        // Release 3c (B4/B8): the run uses the pinned binary that listed the\n",
                  "    let candidate = ProviderExecution(")
_interrupted = section(MAIN, "private func interruptedExecution(ticket: Ticket,", "\n}\n")
check(all("WriterOwned" not in part for part in (_desktop, _claude, _interrupted)) and
      "codexWriterOwned" not in MAIN[MAIN.index("    let candidate = ProviderExecution("):].split(
          "nativeWriterOwned: codexWriterOwned", 1)[1].split("\n}\n", 1)[0],
      "8j J1: the Desktop-run branch, the Claude branch and interruptedExecution do not assign the attestation")
# 8j J1: the pure combination rule, and its two record-assembly calls (the write-scope condition on both).
_OUTCOME = (ROOT / "Sources/OS1Context/RCCNativeAttemptOutcome.swift").read_text()
check("public static func ownedWriterExitObserved(interruptedAttested: Bool, returnedAttested: Bool," in _OUTCOME and
      "interruptedAttested || (returnedAttested && workspaceWrite)" in _OUTCOME and
      MAIN.count("RCCNativeAttemptOutcome.ownedWriterExitObserved(") == 2 and
      "returnedWriterOwned = execution.nativeWriterOwned" in
      section(MAIN, "        record.nativeTurnTerminated = true\n", "        if isFullAccess,") and
      "ownedWriterExitObserved: RCCNativeAttemptOutcome.ownedWriterExitObserved(interruptedAttested: false,\n"
      "                returnedAttested: returnedWriterOwned, workspaceWrite: t.selectedConfig.scope == .workspaceWrite)," in MAIN and
      "                interruptedAttested: rejected?.nativeWriterOwned == true,\n"
      "                returnedAttested: returnedWriterOwned || rejected?.execution.nativeWriterOwned == true,\n"
      "                workspaceWrite: t.selectedConfig.scope == .workspaceWrite)," in MAIN and
      "ownedWriterExitObserved: rejected?.nativeWriterOwned == true, stagedTransaction" not in MAIN,
      "8j J1: the record assembly combines the interrupted attestation (any scope) with a returned execution's "
      "(workspace-write only) through RCCNativeAttemptOutcome.ownedWriterExitObserved")
# 8j J1 (review of 12-11, tests lens): ORDER and uniqueness. The success-path attestation reads record.dispatchStage,
# so it must come after that assignment; the returned flag is assigned exactly once; no other ProviderExecution
# construction passes the field; and the RCC adapter's execute call passes no memoryTurn (the one throw after the
# writer closed that would lose the attestation, MemoryPaging.archiveNative, runs only with a memory turn).
_succ = section(MAIN, "        record.nativeTurnTerminated = true\n", "        record.output = a.output; record.executionVerified = verified")
_adapter = MAIN[MAIN.index("private func rccNativeAdapter(_ bytes: Data) async throws -> Data {"):]
_adapter = _adapter[:_adapter.index("\n}\n")]
check("record.dispatchStage = dispatched ? .dispatched : .unknown" in _succ and
      "RCCNativeAttemptOutcome.ownedWriterExitObserved(interruptedAttested: false" in _succ and
      _succ.index("record.dispatchStage = dispatched ? .dispatched : .unknown") <
      _succ.index("RCCNativeAttemptOutcome.ownedWriterExitObserved(interruptedAttested: false") and
      _succ.index("returnedWriterOwned = execution.nativeWriterOwned") <
      _succ.index("RCCNativeAttemptOutcome.ownedWriterExitObserved(interruptedAttested: false") and
      MAIN.count("returnedWriterOwned = ") == 2 and MAIN.count("    var returnedWriterOwned = false\n") == 1 and
      # two declarations (ProviderExecution, RejectedProviderExecution) and two construction arguments, no more
      MAIN.count("nativeWriterOwned: ") == 4 and MAIN.count("    var nativeWriterOwned: Bool = false\n") == 2 and
      MAIN.count("nativeWriterOwned: nativeWriterOwned)") == 1 and MAIN.count("nativeWriterOwned: codexWriterOwned") == 1 and
      "memoryTurn:" not in _adapter,
      "8j J1: the success-path attestation follows the dispatch-stage assignment, the returned flag is assigned once, "
      "no other construction passes the field, and the RCC adapter passes no memory turn")
# 8j J1 (mutation run of 12-11, survivor W31): both attestation lines are pinned as WHOLE lines, so a condition
# appended to either (which would silently narrow or change the attestation) fails here.
check("\n        " + _capture + "\n" in _success and "\n                " + _attest + "\n" in MAIN,
      "8j J1: the success-path capture and the interrupted-path attestation are whole lines with nothing appended")
# 8j J1 (critic of the mutation run, 12-11): the checks above are substring and count tests, so a term appended to
# an assignment or argument ("|| true"), or another argument of the two statements changed (for example
# stagedTransaction: false), passed them. Each such edit would attest a turn that must not be attested. The two
# record-assembly statements, the carried argument, the returned flag and the pure rule are pinned verbatim here.
_success_statement = (
    "        record.nativeWriterOwned = RCCNativeAttemptOutcome.writerOwned(\n"
    "            dispatched: dispatched && record.dispatchStage == .dispatched,\n"
    "            codexAppServerRow: t.selectedConfig.surface == .codex && t.selectedConfig.transport == .codexAppServer,\n"
    "            turnTerminated: record.nativeTurnTerminated == true,\n"
    "            ownedWriterExitObserved: RCCNativeAttemptOutcome.ownedWriterExitObserved(interruptedAttested: false,\n"
    "                returnedAttested: returnedWriterOwned, workspaceWrite: t.selectedConfig.scope == .workspaceWrite),\n"
    "            stagedTransaction: stagedTransaction != nil)\n")
_failure_statement = (
    "        record.nativeWriterOwned = RCCNativeAttemptOutcome.writerOwned(\n"
    "            dispatched: dispatched && record.dispatchStage == .dispatched,\n"
    "            codexAppServerRow: t.selectedConfig.surface == .codex && t.selectedConfig.transport == .codexAppServer,\n"
    "            turnTerminated: record.nativeTurnTerminated == true,\n"
    "            // 8j J1: the interrupted path's attestation, unchanged in any scope; a returned\n"
    "            // execution's (or a rejection's execution's) for a workspace-write row only.\n"
    "            ownedWriterExitObserved: RCCNativeAttemptOutcome.ownedWriterExitObserved(\n"
    "                interruptedAttested: rejected?.nativeWriterOwned == true,\n"
    "                returnedAttested: returnedWriterOwned || rejected?.execution.nativeWriterOwned == true,\n"
    "                workspaceWrite: t.selectedConfig.scope == .workspaceWrite),\n"
    "            stagedTransaction: stagedTransaction != nil)\n")
check(_success_statement in _succ and MAIN.count(_success_statement) == 1 and MAIN.count(_failure_statement) == 1 and
      MAIN.count("record.nativeWriterOwned = ") == 2 and
      MAIN.count("            stagedTransaction: stagedTransaction != nil)\n") == 2,
      "8j J1: both record-assembly statements are verbatim (every argument, nothing appended)")
check('        nativeWriterOwned: codexWriterOwned\n    )\n    AttemptLatencyTrace.mark("candidate_built")' in MAIN and
      MAIN.count("        returnedWriterOwned = execution.nativeWriterOwned\n") == 1 and
      MAIN.count("returnedWriterOwned = execution.nativeWriterOwned") == 1 and
      "    var codexWriterOwned = false\n" in MAIN and
      "                                               workspaceWrite: Bool) -> Bool {\n"
      "        interruptedAttested || (returnedAttested && workspaceWrite)\n    }\n" in _OUTCOME and
      _OUTCOME.count("interruptedAttested || (returnedAttested && workspaceWrite)") == 1,
      "8j J1: the carried argument, the returned flag and the pure rule are whole lines with nothing appended")
# 8j J1 (Codex reader of d6a6b037, 2026-12-11): the success-path statement must not sit inside a condition. Wrapped
# in `if verified { ... }` it would lose the key on the record that failed after the turn ended (the measured second
# variant), and every check above would still pass. The lines around it are pinned as one block: the status, the
# dispatch stage, the statement, then the output line, with nothing between them.
check("        record.status = verified ? .succeeded : .failed\n"
      "        record.dispatchStage = dispatched ? .dispatched : .unknown\n"
      "        // 8j J1: a finished Codex WRITE turn whose own writer the success path closed carries the\n"
      "        // owned-writer attestation (true or omitted), so an owner's stop that landed in its last\n"
      "        // second still settles in Core. Never on a read-only row or a staged writer.\n"
      + _success_statement +
      "        record.output = a.output; record.executionVerified = verified\n" in MAIN and
      "        // means the record's own stage too: a refusal before work reports not_dispatched.\n" + _failure_statement +
      "        if let transaction = stagedTransaction, dispatched, !stagedDiscarded {\n" in MAIN and
      "        record.nativeTurnTerminated = true\n        returnedWriterOwned = execution.nativeWriterOwned\n" in MAIN,
      "8j J1: neither record-assembly statement is wrapped in a condition, and the returned flag is read right after "
      "the turn is marked ended")
# Release 8r (review note, 2026-12-11): the route gateway accepts at most six efforts per model, and the live Codex
# list offers gpt-6.3-astra seven (low..ultra plus "persistent"). That works only because the App drops every effort
# it does not know before a catalog is built. Pinned here: isSupportedEffort accepts exactly the six efforts, and both
# readers of the native Codex list (the app-server rows and the models_cache reader) filter with it.
check("func isSupportedEffort(_ value: String) -> Bool {\n"
      "    [\"low\", \"medium\", \"high\", \"xhigh\", \"max\", \"ultra\"].contains(value)\n}\n" in MAIN and
      MAIN.count("func isSupportedEffort(") == 1 and
      "            let efforts = values.compactMap { $0[\"reasoningEffort\"] as? String }.filter(isSupportedEffort)\n"
      in AVAILABILITY and
      "                .compactMap { $0 as? String }\n"
      "                .filter { isSupportedEffort($0) && $0 != \"none\" }\n" in MAIN and
      # The filtered list, not the raw one, is what each reader hands on (a reader that kept the filter line but passed
      # the unfiltered efforts would still send "persistent" to the gateway).
      MAIN.count(".filter { isSupportedEffort($0) && $0 != \"none\" }") == 1 and
      "            guard !efforts.isEmpty, efforts.contains(model.defaultReasoningLevel) else { return nil }\n"
      "            seen.insert(model.slug)\n"
      "            return CodexModelCapability(\n"
      "                slug: model.slug,\n"
      "                defaultEffort: model.defaultReasoningLevel,\n"
      "                supportedEfforts: efforts,\n" in MAIN and
      "            let efforts = values.compactMap { $0[\"reasoningEffort\"] as? String }.filter(isSupportedEffort)\n"
      "            guard !efforts.isEmpty, Set(efforts).count == efforts.count, efforts.contains(defaultEffort) else { return nil }\n"
      "            return CodexModelCapability(slug: model, defaultEffort: defaultEffort,\n"
      "                supportedEfforts: efforts, priority: index)\n" in AVAILABILITY and
      # The post-install audit mirrors the same six values by hand.
      "const SUPPORTED_EFFORTS = new Set(['low', 'medium', 'high', 'xhigh', 'max', 'ultra']);\n"
      in (ROOT / "scripts/verify-installed-completion.mjs").read_text() and
      "      if (!SUPPORTED_EFFORTS.has(level.effort)) continue;\n"
      in (ROOT / "scripts/verify-installed-completion.mjs").read_text(),
      "8r: isSupportedEffort accepts exactly low..ultra; ModelAvailability.codexRows and the models_cache reader "
      "filter the native Codex efforts with it and hand on the filtered list; the post-install audit mirrors the set")
# Release 8r (lead decision 8R-L13, route neutrality by construction): the named-only gate is the first step of the
# three builder entry points the host calls with an input; their ungated bodies are private and called once each; the
# host never reaches the gate's parts; the set is exactly gpt-6.3-astra.
for public, private in [
        ("    public static func build(_ input: Input) throws -> Output {\n"
         "        try buildUngated(namedOnlyGated(input.withHeldSpeedMemo.forNamedOnlyGate))\n    }\n", "buildUngated("),
        ("    public static func providersToProbe(_ input: Input, claudeCooldown: Bool = true) -> Set<String> {\n"
         "        providersToProbeUngated(namedOnlyGated(input.forNamedOnlyGate), claudeCooldown: claudeCooldown)\n    }\n",
         "providersToProbeUngated("),
        ("    public static func pinsRefusalZeroModel(_ input: Input) throws -> [String: Any]? {\n"
         "        try pinsRefusalZeroModelUngated(namedOnlyGated(input.forNamedOnlyGate))\n    }\n", "pinsRefusalZeroModelUngated(")]:
    check(BUILDER.count(public) == 1,
          "8r gate: the public entry point calls the named-only gate first: " + public.splitlines()[0].strip())
    check(BUILDER.count("    private static func " + private) == 1 and BUILDER.count(private) == 2,
          "8r gate: the ungated body " + private + " is private and called exactly once (by its public entry point)")
check(BUILDER.count("namedOnlyGated(") == 5 and "    static func namedOnlyGated(_ input: Input) -> Input {\n" in BUILDER and
      "static func exampleWordInput(_ input: Input) -> Input { namedOnlyGated(input) }" in BUILDER and
      "copy.heldExampleInventory = (profiles, codexModels)" in BUILDER and
      "for model in input.namedOnlyGate.sorted() where !engagesNamedOnly(model, input) {" in BUILDER and
      "public var namedOnlyGate: Set<String> = ModelTiers.namedOnlyGate\n" in BUILDER,
      "8r gate: namedOnlyGated is defined once (engagement decided on the full input), used only by the three entry points and the lexical probe; "
      "Input.namedOnlyGate defaults to ModelTiers.namedOnlyGate")
# Every host and reader source (the CLI, the App and the libraries), not only main.swift: the App builds an Input too
# (OS1App.swift), and a host file that set the gate set to [] would switch the gate off where no Swift fixture can see it.
GATE_SOURCES = [p for d in ("Sources/OS1", "Sources/OS1App", "Sources/OS1Context", "Sources/OS1Checkout",
                            "Sources/OS1HookSupport", "Sources/OS1System")
                for p in sorted((ROOT / d).rglob("*.swift")) if p.name not in ("RCCNativeCatalogBuilder.swift", "ModelTiers.swift")]
check(len(GATE_SOURCES) >= 20 and (ROOT / "Sources/OS1/main.swift") in GATE_SOURCES and
      (ROOT / "Sources/OS1App/OS1App.swift") in GATE_SOURCES and
      all(not any(name in p.read_text() for name in ("namedOnlyGate", "buildUngated", "removingNamedOnly", "Ungated("))
          for p in GATE_SOURCES),
      "8r gate: no host or reader source sets the gate set, builds ungated or removes a named-only model itself")
check(re.findall(r"public static let namedOnlyGate: Set<String> = (\[[^\]]*\])\n", TIERS) == ['["gpt-6.3-astra"]'] and
      TIERS.count("namedOnlyGate") == TIERS.count("public static let namedOnlyGate: Set<String> = [") + TIERS.count("`RCCNativeCatalogBuilder.namedOnlyGated`"),
      "8r gate: ModelTiers.namedOnlyGate is exactly [\"gpt-6.3-astra\"] on one line (never gpt-6.2-astra, no union or append)")
# Release 8s part H (DESIGN-8S.md 8S-L1 to 8S-L5, writers W1 and W2; pins W4, 2026-12-12). Frozen strings: the stderr
# line `os1 rcc-catalog: sign-in probe <provider> <outcome> <N> ms`, the phases writer_close_started / writer_closed,
# the Gateway mark rpc_worker_ready. Built killers (self-tests, fixture rows) are pinned here only as present.
# Swift source lines that are code, not comments (a pin on the statements between two anchors).


def _code_lines(text):
    return [line.strip() for line in text.splitlines() if line.strip() and not line.strip().startswith("//")]


# 8s 8S-L1: the sign-in probe's window defaults to 12 s and only its Codex branch reads it, through the seam that one
# deadline of the window bounds; the Claude branch keeps its own timeout 12.
_auth_fn = section(MAIN, "private func observeNativeSurfaceAuth(", "\n}\n")
_auth_codex = section(_auth_fn, '    if provider == "codex" {\n', "    } else {\n")
_auth_claude = section(_auth_fn, "    } else {\n", "    let after = BackendAccounts.load()")
check("                                      account dispatchAccount: BackendAccount? = nil,\n"
      "                                      window: TimeInterval = 12) -> NativeSurfaceAuth? {\n" in MAIN and
      MAIN.count("window: TimeInterval = 12)") == 1 and
      "        defer { client.close() }\n"
      "        guard let observed = observeCodexSurfaceAuth(client, window: window, environment: effective) else { return nil }\n"
      in _auth_codex and "addingTimeInterval" not in _auth_fn and "window" not in _auth_claude and
      'let response = try? commandOutput(executable, ["auth", "status", "--json"], timeout: 12,' in _auth_claude,
      "8s 8S-L1: the sign-in probe's window defaults to 12 s; only the Codex branch reads it (through the seam); "
      "the Claude branch keeps timeout 12")
_auth_seam = section(MAIN, "private func observeCodexSurfaceAuth(_ client: CodexAppServerClient, window: TimeInterval,"
                     " environment: [String: String])", "\n}\n")
check(MAIN.count("func observeCodexSurfaceAuth(") == 1 and _auth_seam.count("addingTimeInterval(") == 1 and
      "    let deadline = Date().addingTimeInterval(window.isFinite && window > 0 ? window : 12)\n"
      "    guard (try? client.initialize(deadline: deadline)) != nil,\n"
      "          let facts = try? client.surfaceAuthenticationMetadata(deadline: deadline) else { return nil }\n"
      in _auth_seam and "close()" not in _auth_seam,
      "8s 8S-L1: one deadline of the window (finite and positive, else 12 s) bounds initialize, account/read and "
      "config/read; the seam leaves the client's close to its caller")
# 8s 8S-L11: the seam's return expression, exactly: the Codex mode, and signed in only when `account` is an object
# (an `"account":null` answer reads signed out; no `account` key gives nil).
check(_code_lines(_auth_seam)[-2:] ==
      ['return (nativeSurfaceAuthMode(provider: "codex", status: facts.account, configuration: facts.configuration, '
       'environment: environment),',
       'facts.account.keys.contains("account") ? facts.account["account"] is [String: Any] : nil)'] and
      _auth_seam.count("    return (") == 1,
      "8s 8S-L11: the seam returns the Codex mode and signed in only when account/read's `account` is an object")
# 8s 8S-L14: a known sign-out (the `account` key holds no object: the seam's own signed-out test) returns right after
# account/read, without asking config/read; `configuration` is optional and nil then. The rest of the read is 8r's.
_auth_meta = section(MAIN, "    func surfaceAuthenticationMetadata(deadline: Date) throws -> (account: [String: Any], "
                     "configuration: [String: Any]?) {\n", "\n    }\n")
check(_code_lines(_auth_meta) ==
      ['let account = try request("account/read", params: ["refreshToken": false], deadline: deadline)',
       'if account.keys.contains("account") && !(account["account"] is [String: Any]) { return (account, nil) }',
       'let configuration = try request("config/read", params: ["includeLayers": false], deadline: deadline)',
       'guard let effective = configuration["config"] as? [String: Any] else { throw OS1Error.message("Effective native '
       'configuration unavailable") }',
       'return (account, effective)'] and
      MAIN.count("func surfaceAuthenticationMetadata(") == 1 and MAIN.count("surfaceAuthenticationMetadata(") == 2,
      "8s 8S-L14: a known sign-out returns right after account/read (the seam's own signed-out test) without asking "
      "config/read; a signed-in account still reads the configuration as on 8r")
# 8s 8S-L1: the RCC catalog host passes the reading window; the legacy caller and the multi-Claude accounts keep 12 s.
_auth_tasks = section(catalog_fn, "    let authProbes = probe.sorted()", "    // Stage 5: each Claude account's inventory")
check("            let auth = observeNativeSurfaceAuth(provider: provider, workspace: host.workspace, book: book,\n"
      "                                                window: readingDeadline.maximum)\n" in _auth_tasks and
      _auth_tasks.count("observeNativeSurfaceAuth(") == 1 and MAIN.count("window: readingDeadline.maximum)") == 1 and
      MAIN.count("observeNativeSurfaceAuth(") == 4 and
      MAIN.count("observeNativeSurfaceAuth(provider: provider, workspace: workspace, book: book)\n") == 1 and
      MAIN.count('return observeNativeSurfaceAuth(provider: "claude", workspace: host.workspace, book: book, account: account)\n')
      == 1,
      "8s 8S-L1: the catalog's sign-in probe tasks pass readingDeadline.maximum; every other caller keeps the default")
# 8s 8S-L1/8S-L15: discovery (whose mark the reading's cutoff and the probe deferral read) waits for the Codex sign-in
# probe no longer than 12 s from that probe's OWN start (its RCCProbeCap); the probe is never cancelled; only the
# binding loop awaits its result.
_discovery = section(catalog_fn, "    let discoveryMonitor = Task.detached {\n", "    defer { discoveryMonitor.cancel() }")
# 8s 8S-L11: the monitor's whole body is pinned as exact code lines (trailing comments ignored), so no second, uncapped
# await of the Codex sign-in probe can come back anywhere in it.
_discovery_code = [re.sub(r"\s+//.*$", "", line) for line in _code_lines(_discovery)]
check("    let codexAuthCap = RCCProbeCap()\n    let authProbes = probe.sorted()" in catalog_fn and
      MAIN.count("codexAuthCap") == 4 and
      _discovery_code == ["_ = await cooledPinsResolution?.value", "_ = await codexProbe?.value",
                          "_ = await claudeProbe?.value", "_ = await quotaProbe?.value",
                          "for (provider, auth) in authProbes {",
                          'if provider == "codex" { await codexAuthCap.wait() } else { _ = await auth.value }',
                          "}",
                          "for probe in accountProbes { _ = await probe.inventory.value; _ = await probe.auth.value }",
                          "_ = await accountQuotaProbe?.value", "readingDeadline.discoveryFinished()", "}"] and
      MAIN.count("readingDeadline.discoveryFinished()") == 1 and MAIN.count("codexAuthCap.wait()") == 1 and
      "for (_, auth) in authProbes" not in MAIN,
      "8s 8S-L15/8S-L11: the discovery monitor waits for the Codex sign-in probe's cap (12 s from that probe's own "
      "start), and the monitor's body is exactly these code lines (no second, uncapped await)")
# 8s 8S-L15: the cap is one file-scope class, defined once: begin starts a one-shot GCD timer once; fire fires once and
# resumes every waiter AFTER it released the lock; wait checks "already fired" and stores its continuation under ONE
# lock hold. Its body is pinned as exact code lines.
_probe_cap = section(MAIN, "\nprivate final class RCCProbeCap: @unchecked Sendable {\n", "\n}\n")
_cap_fire = section(_probe_cap, "    func fire() {\n", "\n    }\n")
check(MAIN.count("class RCCProbeCap") == 1 and MAIN.count("\nprivate final class RCCProbeCap: @unchecked Sendable {\n") == 1 and
      _code_lines(_probe_cap) ==
      # 8t 8S-L26 (S1): the optional manual timer and event hook (nil in production), with the 8s statements in the
      # same order: the schedule line stands right before the GCD timer line, each observe?(...) inside a lock hold.
      ["typealias Schedule = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void",
       "enum Event: Sendable { case stored(Int), alreadyFired, fired(Int) }",
       "private let lock = NSLock()", "private var begun = false, fired = false",
       "private var waiters: [CheckedContinuation<Void, Never>] = []",
       "private let schedule: Schedule?", "private let observe: (@Sendable (Event) -> Void)?",
       "init(schedule: Schedule? = nil, observe: (@Sendable (Event) -> Void)? = nil) {",
       "self.schedule = schedule; self.observe = observe", "}",
       "func begin(cap: TimeInterval) {", "lock.lock(); let start = !begun && !fired; begun = true; lock.unlock()",
       "guard start else { return }", "if let schedule { schedule(cap) { self.fire() }; return }",
       "DispatchQueue.global().asyncAfter(deadline: .now() + cap) { self.fire() }", "}",
       "func fire() {", "lock.lock()", "guard !fired else { lock.unlock(); return }", "fired = true",
       "let resumed = waiters; waiters = []", "observe?(.fired(resumed.count))", "lock.unlock()",
       "for waiter in resumed { waiter.resume() }", "}",
       "private func enqueue(_ waiter: CheckedContinuation<Void, Never>) -> Bool {",
       "lock.lock(); defer { lock.unlock() }", "if fired { observe?(.alreadyFired); return true }",
       "waiters.append(waiter); observe?(.stored(waiters.count)); return false", "}",
       "func wait() async {", "await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in",
       "if enqueue(waiter) { waiter.resume() }", "}", "}"] and
      _cap_fire.rindex("lock.unlock()") < _cap_fire.index("waiter.resume()") and
      _cap_fire.index("observe?(") < _cap_fire.rindex("lock.unlock()") and
      _probe_cap.count(".resume()") == 2 and _probe_cap.count("lock.lock()") == 3 and
      _probe_cap.count("observe?(") == 3 and _probe_cap.count("asyncAfter") == 1 and
      "Task" not in _probe_cap and "sleep" not in _probe_cap and ".cancel()" not in _probe_cap,
      "8s 8S-L15: RCCProbeCap is one file-scope class: begin starts one GCD timer once, fire fires once and resumes "
      "every waiter after releasing the lock, wait checks the fire and stores its waiter under one lock hold; "
      "8t 8S-L26 (S1): the optional schedule and observe hook come with the 8s statements in the same order, and "
      "each observe?(...) runs inside a lock hold")
# 8s 8S-L15: the Codex sign-in probe task begins the cap as its first action and fires it in a `defer` right after;
# nothing of the 8s first round's capped wait is left.
_probe_task = section(_auth_tasks, "        (provider, Task.detached { () async -> (auth: NativeSurfaceAuth?, ms: Int) in\n",
                      "\n        })\n")
check(_code_lines(_probe_task)[:3] ==
      ['if provider == "codex" { codexAuthCap.begin(cap: 12) }',
       'defer { if provider == "codex" { codexAuthCap.fire() } }',
       'if provider == "claude" { _ = await pinsResolution?.value }'] and
      MAIN.count("codexAuthCap.begin(") == 1 and MAIN.count("codexAuthCap.fire()") == 1 and
      MAIN.count(".begin(cap: 12)") == 1 and
      all(name not in MAIN for name in ("rccAwaitProbe", "RCCProbeWaitOnce", "authProbesStarted")),
      "8s 8S-L15: the Codex sign-in probe task begins the 12 s cap as its first action and fires it in a defer right "
      "after; rccAwaitProbe, RCCProbeWaitOnce and authProbesStarted are gone")
_auth_binding = section(catalog_fn, "    for (provider, authProbe) in authProbes where !probesDeferred {\n", "    // Build 441 part 2:")
check("        let probed = await authProbe.value\n" in _auth_binding and "codexAuthCap" not in _auth_binding,
      "8s 8S-L1: the binding loop awaits each sign-in probe's full result")
# 8s 8S-L1 and 8S-L4: their built killers (the shell-peer self-tests) stay in `os1 self-test` and in their command.
# 8t 8S-L26 (8T-L2): the rows and fixtures of the three self-tests are pinned whole in the 8t 8S-L26 block at the end.
_self_test = section(MAIN, "\nfunc selfTest() throws {", "\n}\n")
check(MAIN.count("try codexSignInProbeWindowSelfTest()") == 2 and MAIN.count("try codexStoppedReadbackSelfTest()") == 2 and
      "    try codexSignInProbeWindowSelfTest()\n    try codexStoppedReadbackSelfTest()\n" in _self_test and
      '            case "self-test-codex-probe-close":\n' in MAIN and
      MAIN.count("try await codexSignInProbeCapSelfTest()") == 2 and
      "                try codexStoppedReadbackSelfTest()\n                try await codexSignInProbeCapSelfTest()\n" in MAIN and
      "                try selfTest()\n                try await codexSignInProbeCapSelfTest()" in MAIN and
      MAIN.count("func codexSignInProbeCapSelfTest() async throws {") == 1 and
      MAIN.count("func codexSignInProbeWindowSelfTest() throws {") == 1 and
      MAIN.count("func codexStoppedReadbackSelfTest() throws {") == 1,
      "8s 8S-L1/8S-L4/8S-L14/8S-L15 (8t 8S-L26): the sign-in window, stopped-readback and probe-cap self-tests run in "
      "self-test and self-test-codex-probe-close")
# 8s 8S-L23, 8t 8S-L26(e): the window part's missing-account-key row. Its peer answers account/read without the
# `account` key and, when config/read arrives, writes its marker file and answers it; the row proves that config/read
# by the marker and by the peer's request log (a positive proof; no 1 s window). The window part runs in both commands.
_window_test = section(MAIN, "\nfunc codexSignInProbeWindowSelfTest() throws {\n", "\n}\n")
_probe_close = section(MAIN, '            case "self-test-codex-probe-close":\n', '            case "full-access-handback-self-test":\n')
_missing_order = ['    let out = try rccSignInWindowProbe(peers, "signed-out", window: 30)\n',
                 '    let missingKey = try rccSignInWindowProbe(peers, "missing-key", window: 30)\n',
                 '    for (observed, signedIn, token) in']
check(MAIN.count("missing-key-config-asked") == 1 and
      [line for line in _window_test.splitlines(True) if line.startswith('    try peers.peer("missing-key", ')] ==
      ['    try peers.peer("missing-key", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"requiresOpenaiAuth":true}}\' ;; 4) : > \'\\#(configAsked.path)\'; printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)\n'] and
      all(_window_test.count(part) == 1 for part in ['    let configAsked = peers.root.appendingPathComponent("missing-key-config-asked")\n',
                                                  '    try check(FileManager.default.fileExists(atPath: configAsked.path) && peers.requests("missing-key") == opened + [configRead],\n']) and
      all(_window_test.count(part) == 1 for part in _missing_order) and
      _window_test.index(_missing_order[0]) < _window_test.index(_missing_order[1]) < _window_test.index(_missing_order[2]) and
      "    try codexSignInProbeWindowSelfTest()\n" in _self_test and
      "                try codexSignInProbeWindowSelfTest()\n" in _probe_close and
      "try await codexSignInProbeCapSelfTest()" in _probe_close,
      "8s 8S-L23 (8t 8S-L26(e)): the window self-test has the missing-account-key row: its peer answers account/read "
      "without the `account` key, writes its marker file when config/read arrives and answers it, and the row proves "
      "that config/read by the marker and the request log; the window part runs in self-test and "
      "self-test-codex-probe-close")
# 8s 8S-L23, 8t 8S-L26(b): the cap part proves by the cap's own events, recorded under its lock, and by each row's
# manual timer: a waiter's insertion ("stored n") is acknowledged before the test fires or advances anything; every
# row compares its whole ordered log; the only clock is RCCCapEvents' 20 s watchdog on the monotonic clock (no Date).
_cap_test = section(MAIN, "\nfunc codexSignInProbeCapSelfTest() async throws {\n", "\n}\n")
check(_cap_test.count("try check(") == 8 and "Date(" not in _cap_test and "asyncAfter" not in _cap_test and
      "sleep" not in _cap_test and _cap_test.count("RCCCapEvents()") == 7 and _cap_test.count(".cap()") == 6 and
      _cap_test.count(".timerCap()") == 1 and
      all(_cap_test.count(part) == 1 for part in ['    secondLog.waiter(timed)\n    let secondStored = await secondLog.until { $0.contains("stored 1") }\n    secondLog.advance()\n',
                                                 '    let thirdStoredB = await thirdLog.until { $0.contains("stored 2") }\n    thirdLog.append("fire")\n    early.fire()\n',
                                                 '    let fourthStored = await fourthLog.until { $0.contains("stored 1") }\n    fourthLog.append("fire")\n    unbegun.fire()\n',
                                                 '    let fifthStored = await fifthLog.until { $0.contains("stored 1") }\n    fifthLog.advance()\n',
                                                 '    let fifthReturned = await fifthLog.until { $0.contains("returned") }\n    fifthLog.append("release")\n',
                                                 '    let eighthStored = await eighthLog.until { $0.contains("stored 1") }\n    real.begin(cap: 0.05)\n',
                                                 '    early.begin(cap: 60)\n']) and
      MAIN.count("        let limit = DispatchTime.now().uptimeNanoseconds + 20_000_000_000\n") == 1,
      "8s 8S-L23 (8t 8S-L26(b)): the probe-cap self-test orders every row by the events the cap records under its "
      "lock and by its manual timer (each waiter's insertion acknowledged before any fire or advance); its only clock "
      "is RCCCapEvents' 20 s monotonic watchdog")
# 8s 8S-L2: the frozen stderr line, once, with no account data, written BEFORE the guard that skips a nil
# observation; the milliseconds are the probe's own, measured inside its task. 8s 8S-L16: its outcome comes from
# rccSignInProbeOutcome (four tokens, none a guess); catalog admission is untouched.
_signin_line = r'FileHandle.standardError.write(Data("os1 rcc-catalog: sign-in probe \(provider) \(outcome) \(probed.ms) ms\n".utf8))'
_signin_outcome = "let outcome = rccSignInProbeOutcome(observed: probed.auth != nil, signedIn: probed.auth?.signedIn)"
check(MAIN.count(_signin_line) == 1 and _signin_line in _auth_binding and MAIN.count("os1 rcc-catalog: sign-in probe ") == 1 and
      MAIN.count(_signin_outcome) == 1 and _signin_outcome in _auth_binding,
      "8s 8S-L2: the sign-in probe line has the frozen format, exactly once, and its outcome from rccSignInProbeOutcome")
_outcome_fn = section(MAIN, "\nprivate func rccSignInProbeOutcome(observed: Bool, signedIn: Bool?) -> String {\n", "\n}\n")
check(_code_lines(_outcome_fn) ==
      ['guard observed else { return "probe_returned_nothing" }', "switch signedIn {", 'case true?: return "signed_in"',
       'case false?: return "signed_out"', 'case nil: return "sign_in_not_reported"', "}"] and
      MAIN.count("func rccSignInProbeOutcome(") == 1 and MAIN.count("rccSignInProbeOutcome(") == 3 and
      all(MAIN.count('"' + token + '"') == 2
          for token in ("signed_in", "signed_out", "probe_returned_nothing", "sign_in_not_reported")) and
      '    for (observed, signedIn, token) in [(false, nil, "probe_returned_nothing"), (true, true, "signed_in"),\n'
      '                                        (true, false, "signed_out"), (true, nil, "sign_in_not_reported")]' in MAIN and
      MAIN.count("observed.signedIn == false ? .signedOut") == 2 and
      "        input.auth[provider] = observed.signedIn == false ? .signedOut\n" in _auth_binding,
      "8s 8S-L16: rccSignInProbeOutcome maps no observation, true, false and nil to its four tokens exactly, is used "
      "once by the line (and by its self-test row); the two admission expressions stay")
check(_code_lines(_auth_binding)[:4] == ["let probed = await authProbe.value", _signin_outcome, _signin_line,
                                         "guard let observed = probed.auth else { continue }"] and
      sum("guard " in line for line in _code_lines(_auth_binding)) == 1 and _auth_binding.count("continue") == 1 and
      "guard let observed = await authProbe.value" not in MAIN,
      "8s 8S-L2/8S-L11: the line is written for every probed provider, unconditionally, BEFORE the guard that skips a "
      "nil observation (the loop's first four code lines, exactly)")
check("        (provider, Task.detached { () async -> (auth: NativeSurfaceAuth?, ms: Int) in\n" in _auth_tasks and
      # 8t (pins review): each anchor is present before .index reads it, so a moved line fails this pin, not a crash.
      all(_anchor in _auth_tasks for _anchor in (
          'if provider == "claude" { _ = await pinsResolution?.value }',
          "            let started = ProcessInfo.processInfo.systemUptime\n", "let auth = observeNativeSurfaceAuth(",
          "            return (auth, Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded()))\n"))
      and
      _auth_tasks.index('if provider == "claude" { _ = await pinsResolution?.value }') <
      _auth_tasks.index("            let started = ProcessInfo.processInfo.systemUptime\n") <
      _auth_tasks.index("let auth = observeNativeSurfaceAuth(") <
      _auth_tasks.index("            return (auth, Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded()))\n")
      and "systemUptime" not in _auth_binding,
      "8s 8S-L2: the elapsed milliseconds are measured inside the probe task, around the probe only")
# 8s 8S-L3: the two frozen phases; the mark caps (32 marks, 8,192 bytes) and the contract's lists unchanged.
_timing_phase = section(PREPARATION, "    public enum Phase: String, Codable, Sendable {\n", "\n    }\n")
check('        case writerCloseStarted = "writer_close_started", writerClosed = "writer_closed"\n' in _timing_phase and
      PREPARATION.count('"writer_close_started"') == 1 and PREPARATION.count('"writer_closed"') == 1 and
      "        guard marks.count < 32 else { return }\n" in PREPARATION and
      "        guard data.count <= 8_192 else { throw RCCNativePreparation.Failure.timingWrite }" in PREPARATION and
      "writer_close" not in _CONTRACT and "writerClose" not in _CONTRACT,
      "8s 8S-L3: the Phase enum names writer_close_started and writer_closed; caps and contract lists unchanged")
# 8s 8S-L3: each close of OS-1's own writer (interrupted path, completed-turn path) is surrounded by the two marks, in
# order, with nothing but the attestation between them; no other close() is surrounded.
_mark_start = "if appServer.ownsThreadWriter { RCCNativeWriterTiming.current?.mark(.writerCloseStarted) }"
_mark_end = "if appServer.ownsThreadWriter { RCCNativeWriterTiming.current?.mark(.writerClosed) }"

check(_code_lines(section(MAIN, "            if rejection.nativeTurnTerminated == true {\n", "                if let usage = codexAttemptUsage("))
      == [_mark_start, "appServer.close()", _attest, _mark_end],
      "8s 8S-L3: the interrupted path's own-writer close is surrounded by writer_close_started and writer_closed")
check(_code_lines(section(MAIN, "        let writerStderr = appServer.stderr()\n", '        AttemptLatencyTrace.mark("writer_closed")\n'))
      == [_mark_start, "appServer.close()", _capture, _mark_end] and MAIN.count("let writerStderr = appServer.stderr()") == 1,
      "8s 8S-L3: the completed turn's own-writer close is surrounded by the two marks, before the writer_closed latency mark")
check(MAIN.count(_mark_start) == 2 and MAIN.count(_mark_end) == 2 and
      MAIN.count("RCCNativeWriterTiming.current?.mark(.writer") == 4 and
      MAIN.count(".writerCloseStarted") == 2 and MAIN.count(".writerClosed)") == 2 and
      MAIN.count(_mark_start + "\n                appServer.close()\n") == 1 and
      MAIN.count(_mark_start + "\n        appServer.close()\n") == 1,
      "8s 8S-L3: only the two own-writer closes are surrounded; no other close() is timed")
check("private enum RCCNativeWriterTiming { @TaskLocal static var current: RCCNativePreparationTiming? }\n" in MAIN and
      MAIN.count("RCCNativeWriterTiming.$current") == 3 and native.count("RCCNativeWriterTiming.$current") == 1 and
      "        try await RCCNativeWriterTiming.$current.withValue(timing) {\n" in native and
      native.index("RCCNativeWriterTiming.$current.withValue(timing)") < native.index("try execute(ticket: signed,"),
      "8s 8S-L3 / 8t H4: timing is task-local and nil by default; only the adapter binds it in production, "
      "with two other bindings in the stopped-readback self-test")
_prep_fixture = (ROOT / "Tests/OS1ContextTests/RCCNativePreparationFixture.swift").read_text()
check('["adapter_entered", "execute_started", "writer_close_started", "writer_closed", "execute_returned"]' in _prep_fixture
      and "writerBoundedBytes.count <= 8_192 && writerBoundedRecord.marks.count == 32" in _prep_fixture,
      "8s 8S-L3: the preparation fixture round-trips the two phases in order and keeps the caps (built killer present)")
# 8t H4 (8T-L11/L14): two alternative outcomes on the existing timing path, not ExecutionRecord fields.
_h4_phases = (("persistedReaderSkipped", "persisted_reader_skipped"), ("persistedReaderStarted", "persisted_reader_started"))
_h4_phase_line = "case " + ", ".join(f'{case} = "{label}"' for case, label in _h4_phases)
check(_code_lines(_timing_phase) == [
       'case adapterEntered = "adapter_entered"',
       'case inventoryStarted = "inventory_started", inventoryReady = "inventory_ready"',
       'case authorizationStarted = "authorization_started", authorizationReady = "authorization_ready"',
       'case credentialStarted = "credential_started", credentialReady = "credential_ready"',
       'case deviceIdentityStarted = "device_identity_started", deviceIdentityReady = "device_identity_ready"',
       'case authorizationHTTPStarted = "authorization_http_started", authorizationHTTPReturned = "authorization_http_returned"',
       'case ticketVerificationStarted = "ticket_verification_started", ticketVerified = "ticket_verified"',
       'case workspaceHashStarted = "workspace_hash_started", workspaceHashReady = "workspace_hash_ready"',
       'case executeStarted = "execute_started", executeReturned = "execute_returned"',
       'case writerCloseStarted = "writer_close_started", writerClosed = "writer_closed"',
       'case persistedReaderSkipped = "persisted_reader_skipped", persistedReaderStarted = "persisted_reader_started"',
       'case attemptFailed = "attempt_failed"',
       'case receiptPersistStarted = "receipt_persist_started", receiptPersisted = "receipt_persisted"',
       'case receiptPersistFailed = "receipt_persist_failed"',
      ] and all(PREPARATION.count(f'"{label}"') == 1 and
      all(name not in text for name in (case, label) for text in (_CONTRACT, RUNTIME))
      for case, label in _h4_phases),
      "8t H4: the Phase enum is exactly the frozen code lines and neither gate phase is in the execution contracts")
_reader_signature = "private func codexPersistedTurnReader(_ start: () throws -> CodexAppServerClient) throws -> CodexAppServerClient {\n"
_reader_gate_body = _code_lines(section(MAIN, _reader_signature, "\n}\n"))
_h4_skipped = "RCCNativeWriterTiming.current?.mark(.persistedReaderSkipped)"
_h4_started = "RCCNativeWriterTiming.current?.mark(.persistedReaderStarted)"
check(_reader_gate_body[:4] == ["if ExecutionCancellation.isCancelled {", _h4_skipped,
                              "throw OS1Error.backendBlocked(.cancelled)", "}"] and
      len(re.findall(r"\bmark\s*\(\s*\.persistedReaderSkipped\s*\)", MAIN)) == 1 and
      # lead (H4 review, D1): no other spelling of the phase anywhere in the CLI main file (the helper and the
      # self-test's expected list name the case; the self-test's message holds the raw value once)
      MAIN.count("persistedReaderSkipped") == 2 and MAIN.count("persisted_reader_skipped") == 1,
      "8t H4: persisted_reader_skipped is marked exactly once, inside the cancel branch before its throw")
check(_reader_gate_body[4:] == [_h4_started, "return try start()"] and
      len(re.findall(r"\bmark\s*\(\s*\.persistedReaderStarted\s*\)", MAIN)) == 1 and
      MAIN.count("RCCNativeWriterTiming.current") == 6 and
      MAIN.count("persistedReaderStarted") == 2 and MAIN.count("persisted_reader_started") == 1,
      "8t H4: persisted_reader_started is marked exactly once, immediately before start()")
# 8T-L17: pin from the fixture entry, not just the rows (which a return could bypass).
_h4_fixture_entry = "\nfunc runRCCNativePreparationFixtures() throws {"
_h4_fixture_end = "\n    let failureCases:"
_h4_fixture_prefix, _h4_fixture_boundary, _ = (
    _prep_fixture.partition(_h4_fixture_entry)[2].partition(_h4_fixture_end)
)
check(_prep_fixture.count(_h4_fixture_entry) == 1 and _prep_fixture.count(_h4_fixture_end) == 1 and
      _h4_fixture_boundary == _h4_fixture_end and
      _code_lines(_h4_fixture_entry + _h4_fixture_prefix) == [
       'func runRCCNativePreparationFixtures() throws {',
       'var checks = 0',
       'func check(_ value: Bool, _ label: String) throws {',
       'guard value else { throw NSError(domain: "RCCNativePreparationFixture", code: 1,',
       'userInfo: [NSLocalizedDescriptionKey: label]) }',
       'checks += 1',
       '}',
       'func rejects(_ label: String, _ operation: () throws -> Void) throws {',
       'do { try operation() } catch { checks += 1; return }',
       'throw NSError(domain: "RCCNativePreparationFixture", code: 2,',
       'userInfo: [NSLocalizedDescriptionKey: "not rejected: " + label])',
       '}',
       'enum ProbeFailure: Error { case selectedReaderFailed }',
       'var codexReads = 0, claudeReads = 0, claudeQuotaReads = 0',
       'let codex = try RCCNativePreparation.collect(provider: "codex", codex: {',
       'codexReads += 1; return "fresh-codex-catalog-and-quota"',
       '}, claude: {',
       'claudeReads += 1; claudeQuotaReads += 1',
       'return (models: "fresh-claude-catalog", quota: "fresh-claude-quota")',
       '})',
       'try check(codexReads == 1 && claudeReads == 0 && claudeQuotaReads == 0,',
       '"selected Codex never probes unrelated Claude inventory or quota")',
       'try check(codex.codex == "fresh-codex-catalog-and-quota" && codex.claude == nil,',
       '"selected Codex observation retained unchanged; unselected provider remains absent")',
       'codexReads = 0; claudeReads = 0; claudeQuotaReads = 0',
       'let claude = try RCCNativePreparation.collect(provider: "claude", codex: {',
       'codexReads += 1; return "fresh-codex-catalog-and-quota"',
       '}, claude: {',
       'claudeReads += 1; claudeQuotaReads += 1',
       'return (models: "fresh-claude-catalog", quota: "fresh-claude-quota")',
       '})',
       'try check(codexReads == 0 && claudeReads == 1 && claudeQuotaReads == 1,',
       '"selected Claude never probes unrelated Codex inventory or quota")',
       'try check(claude.codex == nil && claude.claude?.models == "fresh-claude-catalog" &&',
       'claude.claude?.quota == "fresh-claude-quota", "selected Claude observations retained unchanged")',
       'for provider in ["auto", "local", "chatgpt", "", "Codex"] {',
       'var reads = 0',
       'try rejects("unknown provider has no metadata authority: " + provider) {',
       '_ = try RCCNativePreparation.collect(provider: provider,',
       'codex: { reads += 1; return 1 }, claude: { reads += 1; return 2 })',
       '}',
       'try check(reads == 0, "invalid provider dispatches no metadata reader")',
       '}',
       'for selected in ["codex", "claude"] {',
       'var otherReads = 0',
       'do {',
       '_ = try RCCNativePreparation.collect(provider: selected, codex: { () throws -> Int in',
       'if selected == "codex" { throw ProbeFailure.selectedReaderFailed }',
       'otherReads += 1; return 1',
       '}, claude: { () throws -> Int in',
       'if selected == "claude" { throw ProbeFailure.selectedReaderFailed }',
       'otherReads += 1; return 2',
       '})',
       'throw NSError(domain: "RCCNativePreparationFixture", code: 3)',
       '} catch ProbeFailure.selectedReaderFailed {',
       'try check(otherReads == 0, "selected provider failure is preserved, never substituted")',
       '}',
       '}',
       'for finished in [false, true] {',
       'for dispatched in [false, true] {',
       'for scope in [RCCRuntimeContract.Scope.readOnly, .workspaceWrite] {',
       'for quota in [false, true] {',
       'for unchanged in [false, true] {',
       'let original = RCCNativeAttemptOutcome.failure(knownFinishedCandidate: finished,',
       'dispatched: dispatched, scope: scope, quotaRejectedBeforeExecution: quota,',
       'workspaceUnchanged: unchanged)',
       'for observedNegative in [false, true] {',
       'let revised = RCCNativePreparation.preserveFailureBoundary(original,',
       'knownFinishedCandidate: finished, dispatched: dispatched,',
       'catalogProvedUnavailable: observedNegative)',
       'let unchangedReason = finished || dispatched ||',
       'original.error == RCCNativeAttemptOutcome.providerQuotaRejectedBeforeExecution',
       'let expected = unchangedReason ? original.error : observedNegative ?',
       'RCCNativeAttemptOutcome.verifiedConfigurationUnavailable : RCCNativeAttemptOutcome.preDispatchFailed',
       'try check(revised.error == expected, "typed predispatch cause respects observed boundary")',
       'try check(revised.status == original.status && revised.dispatchStage == original.dispatchStage &&',
       'revised.sideEffects == original.sideEffects, "cause repair never upgrades execution or effects")',
       '}',
       '}',
       '}',
       '}',
       '}',
       '}',
       'for legacyReason in [RCCNativeAttemptOutcome.configurationUnavailable, RCCNativeAttemptOutcome.authorizationRefused] {',
       'let legacy = RCCNativeAttemptOutcome.Report(status: .failed, dispatchStage: .notDispatched,',
       'sideEffects: .none, error: legacyReason)',
       'let held = RCCNativePreparation.preserveFailureBoundary(legacy, knownFinishedCandidate: false,',
       'dispatched: false, catalogProvedUnavailable: false)',
       'try check(held.error == "native_pre_dispatch_failed" && legacy.error == legacyReason,',
       '"opaque authorization refusal cannot become catalog evidence; original report immutable")',
       '}',
       'try check(RCCNativeAttemptOutcome.verifiedConfigurationUnavailable != RCCNativeAttemptOutcome.configurationUnavailable,',
       '"new verified catalog label is not the historical mixed authorization/configuration label")',
       'let base = FileManager.default.temporaryDirectory.appendingPathComponent("os1-native-preparation-" + UUID().uuidString)',
       'try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,',
       'attributes: [.posixPermissions: 0o700])',
       'let root = base.resolvingSymlinksInPath().standardizedFileURL',
       'defer { try? FileManager.default.removeItem(at: root) }',
       'let taskID = UUID().uuidString.lowercased(), configuration = String(repeating: "a", count: 64)',
       'func timing(attempt: String = UUID().uuidString.lowercased(), node: String = "worker_1") throws -> RCCNativePreparationTiming {',
       'try RCCNativePreparationTiming(taskID: taskID, nodeID: node, attemptID: attempt,',
       'configurationSHA256: configuration, sourceFingerprint: String(repeating: "b", count: 64), provider: "codex")',
       '}',
       'func privateDirectory(_ name: String) throws -> URL {',
       'let target = root.appendingPathComponent(name)',
       'try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false,',
       'attributes: [.posixPermissions: 0o700])',
       'return target',
       '}',
       'let valid = try timing()',
       'for phase in [RCCNativePreparationTiming.Phase.inventoryStarted, .inventoryReady, .authorizationStarted,',
       '.authorizationReady, .workspaceHashStarted, .workspaceHashReady, .executeStarted,',
       '.executeReturned, .receiptPersistStarted, .receiptPersisted] { valid.mark(phase) }',
       'let file = try valid.persist(root: root, receiptPersisted: true, executionStatus: "succeeded", executionVerified: true)',
       'let data = try Data(contentsOf: file), json = try JSONSerialization.jsonObject(with: data) as! [String: Any]',
       'let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601',
       'let record = try decoder.decode(RCCNativePreparationTiming.Record.self, from: data)',
       'try check(record.taskID == taskID && record.nodeID == "worker_1" && record.configurationSHA256 == configuration &&',
       'record.sourceFingerprint == String(repeating: "b", count: 64) && record.provider == "codex",',
       '"timing record has exact task/node/attempt/config/source/provider binding")',
       'try check(Set(json.keys) == ["schema", "task_id", "node_id", "attempt_id", "configuration_sha256", "source_fingerprint",',
       '"provider", "started_at", "receipt_persisted", "execution_status", "execution_verified", "marks"],',
       '"timing record contains no prompt, output, auth value, or arbitrary field")',
       'try check(record.receiptPersisted && record.executionStatus == "succeeded" && record.executionVerified &&',
       'record.marks.count == 11 && zip(record.marks, record.marks.dropFirst()).allSatisfy { $0.elapsedMS <= $1.elapsedMS },',
       '"phases are bounded monotonic diagnostics, separate from execution authority")',
       'try check(record.failure == nil, "old schema-one timing without failure remains decodable")',
       'let fileMode = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber).intValue',
       'let directoryMode = (try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as! NSNumber).intValue',
       'try check(fileMode == 0o600 && directoryMode == 0o700, "private timing file and directory modes")',
       'try rejects("duplicate attempt cannot overwrite earlier timing") {',
       '_ = try valid.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)',
       '}',
       'try check(try Data(contentsOf: file) == data, "duplicate write preserves original bytes")',
       'let failed = try timing()',
       'failed.mark(.inventoryStarted); failed.mark(.attemptFailed); failed.mark(.receiptPersistStarted)',
       'let failedFile = try failed.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)',
       'let failedRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: failedFile))',
       'try check(!failedRecord.receiptPersisted && failedRecord.executionStatus == "failed" && !failedRecord.executionVerified &&',
       'failedRecord.marks.contains { $0.phase == .attemptFailed }, "failed native preparation remains failed in timings")',
       'let uncertainFile = try timing().persist(root: root, receiptPersisted: true,',
       'executionStatus: "effects_uncertain", executionVerified: false)',
       'let uncertainRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: uncertainFile))',
       'try check(uncertainRecord.executionStatus == "effects_uncertain" && !uncertainRecord.executionVerified,',
       '"uncertain native outcome stays uncertain, not invented failure or success")',
       'let bounded = try timing()',
       'for _ in 0..<100 { bounded.mark(.inventoryStarted) }',
       'let boundedFile = try bounded.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)',
       'try check(try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: boundedFile)).marks.count == 32,',
       '"diagnostic mark count cannot grow unbounded")',
       'let writer = try timing()',
       'for phase in [RCCNativePreparationTiming.Phase.executeStarted, .writerCloseStarted, .writerClosed, .executeReturned] {',
       'writer.mark(phase)',
       '}',
       'let writerBytes = try Data(contentsOf: try writer.persist(root: root, receiptPersisted: true,',
       'executionStatus: "succeeded", executionVerified: true))',
       'let writerMarks = (try JSONSerialization.jsonObject(with: writerBytes) as! [String: Any])["marks"] as! [[String: Any]]',
       'let writerRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: writerBytes)',
       'try check(writerMarks.compactMap { $0["phase"] as? String } ==',
       '["adapter_entered", "execute_started", "writer_close_started", "writer_closed", "execute_returned"] &&',
       'writerRecord.marks.map(\\.phase) == [.adapterEntered, .executeStarted, .writerCloseStarted, .writerClosed, .executeReturned],',
       '"writer_close_started and writer_closed round-trip in order with their frozen names")',
       'let writerBounded = try timing()',
       'for _ in 0..<40 { writerBounded.mark(.writerCloseStarted); writerBounded.mark(.writerClosed) }',
       'let writerBoundedBytes = try Data(contentsOf: try writerBounded.persist(root: root, receiptPersisted: false,',
       'executionStatus: "failed", executionVerified: false))',
       'let writerBoundedRecord = try decoder.decode(RCCNativePreparationTiming.Record.self, from: writerBoundedBytes)',
       'try check(writerBoundedBytes.count <= 8_192 && writerBoundedRecord.marks.count == 32,',
       '"writer-close marks stay within the unchanged 32-mark and 8,192-byte caps")',
       'let readerPhases: [(RCCNativePreparationTiming.Phase, String)] = [',
       '(.persistedReaderSkipped, "persisted_reader_skipped"),',
       '(.persistedReaderStarted, "persisted_reader_started")',
       ']',
       'for (phase, label) in readerPhases {',
       'let trace = try timing()',
       'for mark in [RCCNativePreparationTiming.Phase.executeStarted, .writerCloseStarted, .writerClosed, phase] {',
       'trace.mark(mark)',
       '}',
       'trace.recordFailure(category: .localCheck)',
       'let bytes = try Data(contentsOf: try trace.persist(root: root, receiptPersisted: true,',
       'executionStatus: "failed", executionVerified: false))',
       'let marks = (try JSONSerialization.jsonObject(with: bytes) as! [String: Any])["marks"] as! [[String: Any]]',
       'let record = try decoder.decode(RCCNativePreparationTiming.Record.self, from: bytes)',
       'try check(phase.rawValue == label && RCCNativePreparationTiming.Phase(rawValue: label) == phase &&',
       'marks.compactMap { $0["phase"] as? String } ==',
       '["adapter_entered", "execute_started", "writer_close_started", "writer_closed", label] &&',
       'record.marks.map(\\.phase) == [.adapterEntered, .executeStarted, .writerCloseStarted, .writerClosed, phase] &&',
       'record.failure?.phase == phase,',
       '"\\(label) round-trips after writer_closed without its counterpart, including as a failure phase")',
       '}',
      ],
      "8t H4: the preparation fixture entry through the reader-phase rows is exactly the frozen code lines")
# 8s 8S-L4: once the owner's stop is set after the completed turn's writer was closed, no persisted-turn reader starts:
# the check throws the cancel error before the reader is built, inside the readback's `do`, so the existing catch gives
# the "unverified" persistence; the attestation is captured before it and is unchanged.
_reader_gate = (_reader_signature +
                "    if ExecutionCancellation.isCancelled {\n"
                f"        {_h4_skipped}\n"
                "        throw OS1Error.backendBlocked(.cancelled)\n"
                "    }\n"
                f"    {_h4_started}\n"
                "    return try start()\n}\n")
_reader_line = ("let reader = try codexPersistedTurnReader { try CodexAppServerClient(executable: codex,"
                " workspace: codexWorkspace) }")
_readback = section(MAIN, '        AttemptLatencyTrace.mark("writer_closed")\n', '            persistence = "unverified: \\(error)"\n')
check(MAIN.count(_reader_gate) == 1 and MAIN.count("func codexPersistedTurnReader(") == 1 and MAIN.count(_reader_line) == 1 and
      MAIN.count("CodexAppServerClient(executable: codex, workspace: codexWorkspace)") == 1 and
      MAIN.count("try codexPersistedTurnReader {") == 3,
      "8s 8S-L4: the stop check comes before the reader is built and throws the cancel error; it is the only way the "
      "completed turn's reader is built")
check(_code_lines(_readback.split(_reader_line, 1)[0]) == ["do {"] and
      _readback.index(_reader_line) < _readback.index("            defer { reader.close() }\n") <
      _readback.index("            try reader.initialize(deadline: readDeadline)\n") and
      _code_lines(_readback)[-1] == "} catch {" and _readback.count("} catch {") == 1,
      "8s 8S-L4: the stop check is the readback do's first statement, so its throw takes the existing unverified catch")
_execute_fn = section(MAIN, "private func execute(\n", "\n}\n")
check(_execute_fn.count("codexPersistedTurnReader") == 1 and
      MAIN.index("        " + _capture + "\n") < MAIN.index(_mark_end + '\n        AttemptLatencyTrace.mark("writer_closed")\n') <
      MAIN.index(_reader_line) and
      "codexPersistedTurnReader" not in section(MAIN, "            if rejection.nativeTurnTerminated == true {\n", "            throw rejection\n"),
      "8s 8S-L4: the check stands after the completed turn's writer close and attestation, before the reader; the "
      "interrupted path has none")
# 8s 8S-L5: one timing-only mark when a worker first turns ready inside rpcThroughWorker's wait loop; no deadline change.
_rpc_call = section(CLIENT, "    private static func rpcThroughWorker(", "    private static func readinessWitnessURL(")
_rpc_wait = section(_rpc_call, "        while !finished() && worker.process.isRunning && Date() < deadline {\n", "\n        }\n")
_ready_mark_line = ('if !worker.readyMarked && worker.readyFileExists { worker.readyMarked = true; '
                    'AttemptLatencyTrace.mark("rpc_worker_ready") }')
check(_code_lines(_rpc_wait) ==
      [_ready_mark_line,
       "if cancelled() { workers.retire(); throw CancellationError() }",
       "if fileSize(output) > maximumResponseBytes || worker.errorBytes - errorStart > 1_048_576 {",
       "workers.retire(); throw Failure.rpcFailed", "}", "Thread.sleep(forTimeInterval: 0.02)"] and
      "        let deadline = boundedObserverDeadline ?? Date().addingTimeInterval(timeout + 2)\n" in _rpc_call and
      "readyMarkPending" not in CLIENT,
      "8s 8S-L5/8S-L11/8S-L19: rpcThroughWorker's wait loop marks rpc_worker_ready once per worker, at the first poll "
      "that sees its ready file; the loop's body is otherwise exactly 8r's (no added break, sleep or control flow)")
# 8s 8S-L17: the mark reads only the non-latching sample readyFileExists (an lstat that stores nothing); one more
# sample when the call ends (8S-L22: a defer) marks a worker that turned ready and finished inside one poll; the `ready` latch is read
# in rpcThroughWorker exactly where 8r read it (two reads: the refused-line fallback and the not-finished guard).
_rpc_worker = section(CLIENT, "    private final class RPCWorker {\n", "\n    }\n    private final class RPCWorkers {")
_ready_sample = section(_rpc_worker, "        var readyFileExists: Bool {\n", "\n        }\n")
_mark_lines = [line for line in _code_lines(_rpc_call) if "rpc_worker_ready" in line]
# 8s 8S-L22: everything from the end of the wait loop to the end of the function, exactly as on ad76c4f7.
_rpc_after_loop = _rpc_call.split("            Thread.sleep(forTimeInterval: 0.02)\n        }\n", 1)[1]
_ready_defer_line = "defer { " + _ready_mark_line + " }"
check(_code_lines(_ready_sample) ==
      ["var info = stat()", 'return lstat(directory.appendingPathComponent("ready").path, &info) == 0'] and
      CLIENT.count("var readyFileExists: Bool {") == 1 and
      sum(line.count("readyFileExists") for line in _code_lines(CLIENT)) == 3 and
      _rpc_call.count("worker.readyFileExists") == 2 and
      "readyFileExists" not in _rpc_after_loop and
      len(_mark_lines) == 2 and all("worker.readyFileExists" in line and not re.search(r"\bworker\.ready\b(?!FileExists)", line)
                                    for line in _mark_lines) and
      len(re.findall(r"\bworker\.ready\b(?!FileExists)", _rpc_call)) == 2 and
      "            if !worker.ready { workers.disable() }\n" in _rpc_call and
      "            guard worker.ready else { workers.disable(); return nil }\n" in _rpc_call,
      "8s 8S-L17: the rpc_worker_ready mark reads only readyFileExists (stores nothing), once more in a defer when the "
      "call ends; worker.ready is read in rpcThroughWorker only where 8r read it (2 reads)")
# 8s 8S-L19: the mark is per worker. RPCWorker stores `readyMarked` (timing only); it is read and set only in the two
# mark lines (in the loop and, 8S-L22, in the defer before it), so the file holds exactly five occurrences: the declaration and two in
# each line. No local pending flag is left.
check(_code_lines(_rpc_worker).count("var readyMarked = false") == 1 and
      "\n        var readyMarked = false\n" in _rpc_worker and
      CLIENT.count("readyMarked") == 5 and
      _rpc_call.count("worker.readyMarked") == 4 and
      _rpc_call.count("            " + _ready_mark_line + "\n") == 1 and
      _rpc_call.count("        " + _ready_defer_line + "\n") == 1 and
      [line for line in _code_lines(_rpc_call) if "readyMarked" in line] == [_ready_defer_line, _ready_mark_line] and
      "readyMarkPending" not in CLIENT,
      "8s 8S-L19: RPCWorker stores readyMarked; the two mark lines (in the wait loop and in the defer before it) are "
      "its only reads and writes, so a worker is marked once, at the first sample that sees its ready file")
# 8s 8S-L22: the last sample is a `defer` declared after the guard that hands the line to the worker and right before
# the wait loop, with the same one line as in the loop; after the loop no mark and no readyFileExists, and the code
# from the end of the loop to the end of the function is exactly 8r's (ad76c4f7), so 8r's completion, timeout and
# fallback decisions are evaluated where 8r evaluated them.
_rpc_guard_end = "              worker.take(request + Data(\"\\n\".utf8)) else {\n            workers.retire()\n" \
                 "            if !worker.ready { workers.disable() }\n            return nil\n        }\n"
check(_rpc_call.count(_rpc_guard_end) == 1 and _rpc_call.count("defer {") == 1 and
      _rpc_call.count("        " + _ready_defer_line + "\n        while !finished() && worker.process.isRunning && "
                      "Date() < deadline {\n") == 1 and
      _rpc_call.index(_rpc_guard_end) < _rpc_call.index("        let deadline = boundedObserverDeadline") <
      _rpc_call.index("        " + _ready_defer_line + "\n") and
      "rpc_worker_ready" not in _rpc_after_loop and "readyFileExists" not in _rpc_after_loop and
      "readyMarked" not in _rpc_after_loop and
      _code_lines(_rpc_after_loop) ==
      ["if !finished() {", "let timedOut = worker.process.isRunning", "workers.retire() // stopped before its `ready` is read below",
       "guard worker.ready else { workers.disable(); return nil }", "if timedOut { throw Failure.rpcTimeout }",
       "throw unsuccessfulCall(output)", "}",
       "guard hardDeadline == nil || Date() < deadline else { throw Failure.rpcTimeout }",
       "guard let marker = try? readPrivate(done, maximum: 64),",
       "let object = try? JSONSerialization.jsonObject(with: marker) as? [String: Any], object.count == 1,",
       "let status = object[\"status\"] as? Int, status == 0 || status == 1 else {",
       "workers.retire(); throw Failure.rpcFailed", "}",
       "guard status == 0 else { throw unsuccessfulCall(output) }",
       "return try readPrivate(output, maximum: maximumResponseBytes)", "}"],
      "8s 8S-L22: the last worker-ready sample is a defer after the worker's guard, right before the wait loop, with "
      "the in-loop line; after the loop the code is exactly 8r's (no mark, no readyFileExists)")
check(CLIENT.count("rpc_worker_ready") == 2 and
      all("rpc_worker_ready" not in path.read_text() for path in sorted((ROOT / "Sources").rglob("*.swift"))
          if path.name != "RCCRuntimeGatewayClient.swift") and
      "rpc_worker_ready" not in RUNTIME + PLUGIN + INDEX,
      "8s 8S-L5: the rpc_worker_ready mark is written in rpcThroughWorker's ready branch and nowhere else")
# Release 8t, decision 8S-L27 (DESIGN-8S.md section 16; pins writer, 2026-12-12): whole-region pins on the product
# lines that the pins-and-mutants review of fix round 4 (stage8s/fix4/result-line5.json) showed no 8s pin compared as a
# whole. Each list below is the exact committed text of dd7fde84 as code lines (comments that fill a whole line are
# skipped; a trailing comment stays part of its line). These checks come after every 8s pin, so a mutant an 8s pin
# kills still fails that pin first. The self-test rows themselves (each `try check(`, the check helpers, the peers)
# are not pinned here: decision 8S-L26 rewrote those fixtures in this release (H1), and the 8t 8S-L26 block at the end
# pins them whole.
# 8t 8S-L27 (1): the whole Codex branch of observeNativeSurfaceAuth, with the two hand-off lines after the seam; the
# branch's mode and signedIn are set only there (and the Claude branch's two lines), nowhere else in the function.
check(_code_lines(_auth_codex) ==
      ['guard let executable = try? findExecutable("codex"),',
       'let client = try? CodexAppServerClient(executable: executable, workspace: workspace) else { return nil }',
       'defer { client.close() }',
       'guard let observed = observeCodexSurfaceAuth(client, window: window, environment: effective) else { return nil }',
       'mode = observed.mode',
       'signedIn = observed.signedIn'] and
      _auth_fn.count('    if provider == "codex" {\n') == 1 and
      [line for line in _code_lines(_auth_fn) if re.search(r"\b(mode|signedIn)\s*=(?!=)", line)] ==
      ['mode = observed.mode', 'signedIn = observed.signedIn',
       'mode = nativeSurfaceAuthMode(provider: provider, status: status, configuration: nil, environment: effective)',
       'signedIn = status["loggedIn"] as? Bool'],
      "8t 8S-L27: observeNativeSurfaceAuth's Codex branch is exactly these code lines and hands the seam's mode and "
      "signedIn on unchanged; mode and signedIn are set nowhere else in the function")
# 8t 8S-L27 (1, the seam the branch calls): observeCodexSurfaceAuth's whole body, exactly.
check(_code_lines(_auth_seam) ==
      ['-> (mode: (LocalSurfaceRouting.AuthenticationMode, LocalSurfaceRouting.BillingMode), signedIn: Bool?)? {',
       'let deadline = Date().addingTimeInterval(window.isFinite && window > 0 ? window : 12)',
       'guard (try? client.initialize(deadline: deadline)) != nil,',
       'let facts = try? client.surfaceAuthenticationMetadata(deadline: deadline) else { return nil }',
       'return (nativeSurfaceAuthMode(provider: "codex", status: facts.account, configuration: facts.configuration, '
       'environment: environment),',
       'facts.account.keys.contains("account") ? facts.account["account"] is [String: Any] : nil)'],
      "8t 8S-L27: observeCodexSurfaceAuth (the seam) is exactly these code lines: one deadline, initialize, the "
      "metadata read, the return; no other exit")
# 8t 8S-L27 (3): the sign-in probe task's whole body, exactly (8S-L15 pinned only its first three lines).
check(_code_lines(_probe_task) ==
      ['if provider == "codex" { codexAuthCap.begin(cap: 12) }',
       'defer { if provider == "codex" { codexAuthCap.fire() } }',
       'if provider == "claude" { _ = await pinsResolution?.value }',
       'let started = ProcessInfo.processInfo.systemUptime',
       'let auth = observeNativeSurfaceAuth(provider: provider, workspace: host.workspace, book: book,',
       'window: readingDeadline.maximum)',
       'return (auth, Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded()))'],
      "8t 8S-L27: the sign-in probe task is exactly these code lines (begin, defer fire, the Claude pins wait, "
      "started, the probe, return); no other wait")
# 8t 8S-L27 (2): the catalog host from `let codexAuthCap` to the monitor's `defer`, exactly, so no full await of a
# sign-in probe (or anything else) can stand between the probe tasks and the monitor.
_probe_host = section(catalog_fn, "    let codexAuthCap = RCCProbeCap()\n", "    defer { discoveryMonitor.cancel() }\n")
check(catalog_fn.count("    let codexAuthCap = RCCProbeCap()\n") == 1 and
      catalog_fn.count("    defer { discoveryMonitor.cancel() }\n") == 1 and
      ["let codexAuthCap = RCCProbeCap()"] + _code_lines(_probe_host) + ["defer { discoveryMonitor.cancel() }"] ==
      ['let codexAuthCap = RCCProbeCap()',
       'let authProbes = probe.sorted().filter { !multiClaude || $0 != "claude" }.map { provider in',
       '(provider, Task.detached { () async -> (auth: NativeSurfaceAuth?, ms: Int) in',
       'if provider == "codex" { codexAuthCap.begin(cap: 12) }',
       'defer { if provider == "codex" { codexAuthCap.fire() } }',
       'if provider == "claude" { _ = await pinsResolution?.value }',
       'let started = ProcessInfo.processInfo.systemUptime',
       'let auth = observeNativeSurfaceAuth(provider: provider, workspace: host.workspace, book: book,',
       'window: readingDeadline.maximum)',
       'return (auth, Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded()))',
       '})',
       '}',
       'let accountProbes = probe.contains("claude") && multiClaude ? claudeDispatch.map { account in',
       '(inventory: Task.detached { () async -> [ClaudeModelCapability] in',
       '_ = await pinsResolution?.value',
       'return (try? ModelAvailability.claudeCatalogs(workspace: host.workspace, config: config, account: account))'
       '?.configured ?? []',
       '},',
       'auth: Task.detached { () async -> NativeSurfaceAuth? in',
       '_ = await pinsResolution?.value',
       'return observeNativeSurfaceAuth(provider: "claude", workspace: host.workspace, book: book, account: account)',
       '})',
       '} : []',
       'let accountQuotaProbe = probe.contains("claude") && multiClaude ? Task.detached { () async -> '
       '[ClaudeQuotaStore.Observation] in',
       '_ = await pinsResolution?.value',
       'let observations = ModelAvailability.claudeQuotaObservations(workspace: host.workspace, accounts: claudeDispatch)',
       'return claudeDispatch.map { observations[$0.id] ?? ClaudeQuotaStore.Observation(snapshot: nil, probe: nil, '
       'probed: false) }',
       '} : nil',
       'let discoveryMonitor = Task.detached {',
       '_ = await cooledPinsResolution?.value   // 8a E: discovery also waits for the cooled pins',
       '_ = await codexProbe?.value',
       '_ = await claudeProbe?.value',
       '_ = await quotaProbe?.value',
       'for (provider, auth) in authProbes {',
       'if provider == "codex" { await codexAuthCap.wait() } else { _ = await auth.value }',
       '}',
       'for probe in accountProbes { _ = await probe.inventory.value; _ = await probe.auth.value }',
       '_ = await accountQuotaProbe?.value',
       'readingDeadline.discoveryFinished()',
       '}',
       'defer { discoveryMonitor.cancel() }'],
      "8t 8S-L27: the catalog host from `let codexAuthCap` to the monitor's defer is exactly these code lines (no "
      "await of a sign-in probe before the monitor)")
# 8t 8S-L27 (4): reads of a worker's `ready` latch, counted by regular expression, in any spelling. In
# rpcThroughWorker the word `ready` stands only in 8r's two reads and in the comment of the line between them, and
# `.ready` occurs exactly twice; `finished()` is exactly 8r's line. In RPCWorker the word stands only in the getter's
# declaration and in the two lstat lines of the `ready` file; the getter's body is exact and its private latch
# `readyObserved` has its four uses only there.
_ready_getter = section(_rpc_worker, "        var ready: Bool {\n", "\n        }\n")
check([line for line in _code_lines(_rpc_call) if re.search(r"\bready\b", line)] ==
      ["if !worker.ready { workers.disable() }", "workers.retire() // stopped before its `ready` is read below",
       "guard worker.ready else { workers.disable(); return nil }"] and
      all(len(re.findall(r"\bready\b", line)) == 1 for line in _code_lines(_rpc_call)
          if re.search(r"\bready\b", line)) and
      len(re.findall(r"\.`?ready\b", _rpc_call)) == 2 and
      [line for line in _code_lines(_rpc_call) if "finished()" in line and "func " in line] ==
      ["func finished() -> Bool { var info = stat(); return lstat(done.path, &info) == 0 }"] and
      _rpc_call.count("func finished()") == 1 and
      [line for line in _code_lines(_rpc_worker) if re.search(r"\bready\b", line)] ==
      ["var ready: Bool {", 'readyObserved = lstat(directory.appendingPathComponent("ready").path, &info) == 0',
       'return lstat(directory.appendingPathComponent("ready").path, &info) == 0'] and
      _code_lines(_ready_getter) ==
      ["if !readyObserved {", "var info = stat()",
       'readyObserved = lstat(directory.appendingPathComponent("ready").path, &info) == 0', "}", "return readyObserved"],
      "8t 8S-L27: worker.ready is read in rpcThroughWorker exactly twice (counted by regex in any spelling), "
      "finished() is 8r's line, and RPCWorker's ready getter is exact; `.ready` and .`ready` are counted in "
      "rpcThroughWorker's whole text, comments included")
# 8t 8S-L27, after the confirming review (PINS-8T-NOTES.md, "After the confirming review"): the getter's private latch,
# split out of the check above so that its failure names the count.
check(CLIENT.count("readyObserved") == 4 and _rpc_worker.count("readyObserved") == 4,
      "8t 8S-L27 (confirm): RCCRuntimeGatewayClient.swift names readyObserved exactly 4 times (comments included), "
      "all inside RPCWorker")
# 8t 8S-L27 (5): the call sequence of the three 8s self-tests. Inside selfTest() the window and readback calls stand at
# the function's top level (4 spaces), once each, between steeringProtocolSelfTest and claudeSteeringSelfTest, as
# consecutive code lines; in `os1 self-test` the cap self-test follows selfTest() directly; the
# self-test-codex-probe-close case is exactly the detach and the three calls.
_self_test_calls = ["try steeringProtocolSelfTest()", "try codexSignInProbeWindowSelfTest()",
                    "try codexStoppedReadbackSelfTest()", "try claudeSteeringSelfTest()"]
_self_test_code = _code_lines(_self_test)
check(all(_self_test_code.count(line) == 1 for line in _self_test_calls) and
      _self_test_code[_self_test_code.index(_self_test_calls[0]) - 1].startswith("print(") and
      _self_test_code[_self_test_code.index(_self_test_calls[0]):_self_test_code.index(_self_test_calls[0]) + 4] ==
      _self_test_calls and
      _self_test_code[_self_test_code.index(_self_test_calls[0]) + 4].startswith("for request in [") and
      all("\n    " + line + "\n" in _self_test for line in _self_test_calls),
      "8t 8S-L27: selfTest() calls the window and readback self-tests once each, at its top level, consecutively "
      "between steeringProtocolSelfTest and claudeSteeringSelfTest")
_self_test_case = section(MAIN, '            case "self-test":\n', '                try await routingOrderInterpreterHostSelfTest()\n')
check(MAIN.count('            case "self-test":\n') == 1 and MAIN.count('            case "self-test-codex-probe-close":\n') == 1 and
      _code_lines(_self_test_case) ==
      ["LiveRunEnvironment.detachCurrentProcess()", "LocalModelSelection.activate(LocalModelSelection.baseline)",
       "try selfTest()",
       "try await codexSignInProbeCapSelfTest() // 8s 8S-L15: next to the two 8s self-tests inside selfTest()"] and
      _code_lines(_probe_close) ==
      ["LiveRunEnvironment.detachCurrentProcess()", "try codexSignInProbeWindowSelfTest()",
       "try codexStoppedReadbackSelfTest()", "try await codexSignInProbeCapSelfTest()"],
      "8t 8S-L27: `os1 self-test` runs selfTest() then the cap self-test, and self-test-codex-probe-close is exactly "
      "the detach and the window, readback and cap self-tests")
# 8t 8S-L27, after the pins review (stage8t/pins/PINS-8T-NOTES.md, "After the review"): the edges of the regions above.
# These checks come after the first 8t pins, so every L27-a..i row still fails its first pin.
# (1) observeNativeSurfaceAuth's head (signature, account, overrides, environment, declarations) and its tail (the
# account-change guard and the returned value) are exact, so the branch's mode and signedIn reach the return unchanged.
_auth_after = "    let after = BackendAccounts.load()\n"
check(_auth_fn.count(_auth_after) == 1 and
      _code_lines(_auth_fn.split('    if provider == "codex" {\n', 1)[0]) ==
      ['provider: String, workspace: String, book: BackendAccountBook,',
       'account dispatchAccount: BackendAccount? = nil,',
       'window: TimeInterval = 12) -> NativeSurfaceAuth? {',
       'let account = dispatchAccount ?? BackendAccounts.active(provider: provider, in: book)',
       'let overrides = dispatchAccount.map(BackendAccounts.environment(for:)) ?? '
       'BackendAccounts.environment(provider: provider, in: book)',
       'let effective = ProcessInfo.processInfo.environment.merging(overrides) { _, new in new }',
       'let mode: (LocalSurfaceRouting.AuthenticationMode, LocalSurfaceRouting.BillingMode)',
       'let signedIn: Bool?'] and
      _code_lines(_auth_fn.split(_auth_after, 1)[1]) ==
      ['if let dispatchAccount {',
       'guard BackendAccounts.dispatchAccount(id: dispatchAccount.id, provider: provider, in: after)?.homePath == '
       'dispatchAccount.homePath else { return nil }',
       '} else {',
       'guard BackendAccounts.active(provider: provider, in: after).id == account.id,',
       'BackendAccounts.environment(provider: provider, in: after) == overrides else { return nil }',
       '}',
       'return NativeSurfaceAuth(provider: provider, accountID: account.id, mode: mode.0, billing: mode.1,',
       'observedAt: Date(), source: provider == "codex" ? "native_account_read_and_effective_config" : '
       '"native_claude_auth_status",',
       'signedIn: signedIn)'],
      "8t 8S-L27 (review): observeNativeSurfaceAuth's head and tail are exactly these code lines; the return hands "
      "mode and signedIn on unchanged")
# (2) every `.ready` in the gateway client, in any spelling: the two limits.ready reads, neverLoaded's read and 8r's two
# reads in rpcThroughWorker; RPCWorkers (the worker holder) is exact, so no helper there reads the latch.
_rpc_workers = section(CLIENT, "    private final class RPCWorkers {\n", "\n    }\n")
check(CLIENT.count("    private final class RPCWorkers {\n") == 1 and
      len(re.findall(r"\.`?ready\b", CLIENT)) == 5 and
      [line for line in _code_lines(CLIENT) if re.search(r"\.`?ready\b", line)] ==
      ["let deadline = Date().addingTimeInterval(limits.ready)",
       "let readinessDeadline = Date().addingTimeInterval(limits.ready)",
       "let neverLoaded = !current.process.isRunning && !current.ready",
       "if !worker.ready { workers.disable() }", "guard worker.ready else { workers.disable(); return nil }"] and
      _code_lines(_rpc_workers) ==
      ["var current: RPCWorker?", "private(set) var disabled = false",
       "func retire() { current?.stop(); current = nil }", "func disable() { retire(); disabled = true }",
       "func close() { current?.finish(); current = nil }"],
      "8t 8S-L27 (review): the gateway client reads `.ready` exactly five times (limits twice, neverLoaded, 8r's two "
      "reads) and RPCWorkers is exactly these code lines; `.ready` and the backtick form .`ready` are counted together "
      "in the whole client file, comments included")


def _swift_code_only(text):
    # Swift text with comments and string contents blanked (newlines kept): the braces and words left are code.
    out, n = [], len(text)

    def blank(part):
        return "".join("\n" if c == "\n" else " " for c in part)

    def code(i, in_interpolation):
        depth = 0
        while i < n:
            if text.startswith("//", i):
                j = text.find("\n", i)
                j = n if j < 0 else j
                out.append(blank(text[i:j]))
                i = j
                continue
            if text.startswith("/*", i):
                level, j = 1, i + 2
                while j < n and level:
                    if text.startswith("/*", j):
                        level, j = level + 1, j + 2
                    elif text.startswith("*/", j):
                        level, j = level - 1, j + 2
                    else:
                        j += 1
                out.append(blank(text[i:j]))
                i = j
                continue
            opener = re.match(r'(#*)("""|")', text[i:i + 12])
            if opener:
                i = string(i, len(opener.group(1)), opener.group(2))
                continue
            if in_interpolation and text[i] == "(":
                depth += 1
            elif in_interpolation and text[i] == ")":
                if depth == 0:
                    out.append(")")
                    return i + 1
                depth -= 1
            out.append(text[i])
            i += 1
        return i

    def string(i, hashes, quote):
        close, escape, start = quote + "#" * hashes, "\\" + "#" * hashes, len(quote) + hashes
        out.append(" " * start)
        i += start
        while i < n:
            if text.startswith(close, i):
                out.append(" " * len(close))
                return i + len(close)
            if text.startswith(escape + "(", i):
                out.append(" " * (len(escape) + 1))
                i = code(i + len(escape) + 1, True)
                continue
            if text.startswith(escape, i):
                out.append(blank(text[i:i + len(escape) + 1]))
                i += len(escape) + 1
                continue
            out.append("\n" if text[i] == "\n" else " ")
            i += 1
        return i

    code(0, False)
    return "".join(out)


# (3) selfTest()'s four calls stand at its top level by brace depth (strings and comments skipped), and before the
# first of them there is exactly the committed one `return` and no `exit` or `_exit`: no wrapper, no early exit skips
# them. The `return` count includes closures and nested functions (the committed one is in the credential-command
# closure). The lexer does not read Swift regex literals; the balance terms fail on one in selfTest().
_self_test_bare = _swift_code_only(_self_test)
_self_test_at = ["\n    " + line + "\n" for line in _self_test_calls]
check(len(_self_test_bare) == len(_self_test) and _self_test_bare.count("{") == _self_test_bare.count("}") and
      all(_self_test_bare.count(anchor) == 1 for anchor in _self_test_at) and
      all(_self_test_bare[:_self_test_bare.index(anchor)].count("{") ==
          _self_test_bare[:_self_test_bare.index(anchor)].count("}") for anchor in _self_test_at) and
      len(re.findall(r"\breturn\b", _self_test_bare.split(_self_test_at[0], 1)[0])) == 1 and
      not re.search(r"\b_?exit\b", _self_test_bare.split(_self_test_at[0], 1)[0]),
      "8t 8S-L27 (review): selfTest()'s four calls stand at brace depth 0 of its body, and before them stands only the "
      "committed return and no exit; exactly 1 `return` word stands before the first call, closures and nested "
      "functions included (the committed one is in the credential-command closure; a return added inside a closure "
      "there must raise this count), and no `exit` or `_exit` word; the selfTest lexer does not read regex literals, "
      "so keep them out of selfTest()")
# After the confirming review: no compile-time condition inside selfTest() (a `#if DEBUG` around the body would empty
# it in a release build), and each of the four called names occurs once in its code, so no local declaration shadows
# a call.
check(not re.search(r"(?m)^[ \t]*#(if|elseif|else|endif)\b", _self_test_bare),
      "8t 8S-L27 (confirm): selfTest()'s body holds no `#if`, `#elseif`, `#else` or `#endif` line")
check(all(len(re.findall(r"\b" + re.escape(line[4:-2]) + r"\b", _self_test_bare)) == 1 for line in _self_test_calls),
      "8t 8S-L27 (confirm): selfTest() names each of steeringProtocolSelfTest, codexSignInProbeWindowSelfTest, "
      "codexStoppedReadbackSelfTest and claudeSteeringSelfTest exactly once in its code (strings and comments not "
      "counted): no local declaration shadows a call")
# (4) the catalog host names authProbes exactly four times (the definition, the monitor loop, the stop list, the
# binding loop), so no await of a sign-in probe stands just past the monitor's defer either. After the confirming
# review: accountProbes 5 times and discoveryMonitor twice (its definition and its defer), so no await of the monitor
# or of the Claude account probes stands there either.
check(catalog_fn.count("authProbes") == 4 and catalog_fn.count("accountProbes") == 5 and
      catalog_fn.count("discoveryMonitor") == 2,
      "8t 8S-L27 (review): rccNativeCatalog names authProbes exactly four times, accountProbes exactly 5 times and "
      "discoveryMonitor exactly 2 times (its definition and its defer); comments are counted too")
# (5) every case of the command switch is a plain string-literal case: no earlier `case let ... where` or other
# pattern can catch `self-test` or `self-test-codex-probe-close` before their own cases. After the confirming review:
# every `case` label at brace depth 0 of the switch body (strings and comments skipped, any indentation, a label may
# span lines) is read up to its colon; its pattern must be string literals and commas only.
_command_switch = section(MAIN, "            switch command {\n", "\n            }\n")
_command_switch_bare = _swift_code_only(_command_switch)
_command_cases = []
for _case in re.finditer(r"(?m)(?:^|;)[ \t]*(case)\b", _command_switch_bare):
    _before = _command_switch_bare[:_case.start(1)]
    if _before.count("{") != _before.count("}"):
        continue
    _colon = _command_switch_bare.find(":", _case.end(1))
    _command_cases.append(_command_switch[_case.end(1):_colon] if _colon >= 0 else _command_switch[_case.end(1):])
_command_cases_bad = [pattern for pattern in _command_cases
                      if not re.fullmatch(r'\s*"[^"\\\n]*"(\s*,\s*"[^"\\\n]*")*\s*', pattern)]
check(MAIN.count("            switch command {\n") == 1 and '            case "self-test":\n' in _command_switch and
      '            case "self-test-codex-probe-close":\n' in _command_switch and
      len(_command_switch_bare) == len(_command_switch) and len(_command_cases) >= 2 and not _command_cases_bad,
      "8t 8S-L27 (review): every case of the command switch is a plain string-literal case"
      + ("; offending case pattern: " + repr(_command_cases_bad[0].strip()[:120]) if _command_cases_bad else ""))
# After the confirming review: the code lines between `guard let command` and `switch command {` are exact, so no
# early `if command == ... { return }` skips a case.
check(MAIN.count("            guard let command = arguments.first else { usage(); return }\n") == 1 and
      _code_lines(section(MAIN, "            guard let command = arguments.first else { usage(); return }\n",
                          "            switch command {\n")) ==
      ['if ProcessInfo.processInfo.environment["OS1_RCC_ADAPTER_CHILD"] == "1",',
       '["run", "agent", "fleet-submit", "fleet-resume-submit", "self-repair", "self-update"].contains(command) {',
       'throw OS1Error.message("RCC native executor cannot start a second task coordinator")',
       '}',
       'if try await selfUpdateCommand(arguments) { return }',
       'if try await selfRepairCommand(arguments) { return }',
       'if try await fleetCommand(arguments) { return }',
       'if try await ManagedPreview.command(arguments) { return }'],
      "8t 8S-L27 (confirm): the code lines between `guard let command` and `switch command {` in OS1Main are exactly "
      "these 8")
# Release 8t, decision 8S-L26 as cut by 8T-L2 (H1 writer, 2026-12-12; stage8t/h1/H1-NOTES.md): the seams S1 and S2
# and the stricter fixtures of the three 8s self-tests, pinned whole. Each list below is the exact text of this
# commit's main.swift as code lines (_code_lines: whole-line comments skipped, a trailing comment kept). These checks
# stand after every 8s and 8S-L27 pin, so a mutant that an earlier pin kills still fails that pin first. They cover
# 8S-L27's 13 deferred survivors (R37 to R48, R54) and P27/P28 (an early return at the top of a self-test).
_fixtures = section(MAIN, "\n// 8t 8S-L26 (decision 8T-L2): the fixtures of the three 8s self-tests below.",
                    "\n/// 8s 8S-L1: the Codex sign-in probe's window, on shell peers handed to the\n")
_readback_test = section(MAIN, "\nfunc codexStoppedReadbackSelfTest() throws {\n", "\n}\n")


def _check_rows(text):
    # each `try check(` statement of a self-test, its continuation lines joined with one space
    rows, current = [], None
    for line in _code_lines(text):
        if current is None and line.startswith("try check("):
            current = line
        elif current is not None:
            current += " " + line
        if current is not None and current.count("(") == current.count(")"):
            rows.append(current)
            current = None
    return rows if current is None else rows + [current]


# (S1) the catalog's cap passes no schedule and no observe hook (its one line); only RCCCapEvents passes them.
_cap_events = section(_fixtures, "\nprivate final class RCCCapEvents: @unchecked Sendable {\n", "\n}\n")
check(MAIN.count("RCCProbeCap(") == 3 and catalog_fn.count("    let codexAuthCap = RCCProbeCap()\n") == 1 and
      _cap_events.count("RCCProbeCap(schedule: { after, fire in self.arm(after, fire) }, "
                        "observe: { event in self.record(event) })") == 1 and
      _cap_events.count("RCCProbeCap(observe: { event in self.record(event) })") == 1 and
      MAIN.count("RCCProbeCap(schedule:") == 1 and MAIN.count("RCCProbeCap(observe:") == 1 and
      MAIN.count("class RCCCapEvents") == 1,
      "8t 8S-L26 (S1): production builds RCCProbeCap() with no schedule and no observe hook (the catalog's one line); "
      "only RCCCapEvents passes them")
# (S2) the stderr path accessor: computed (no storage), right after stderr(), read only by RCCFixturePeers.closed.
_fixture_peers = section(_fixtures, "\nprivate final class RCCFixturePeers: @unchecked Sendable {\n", "\n}\n")
check(_code_lines(section(MAIN, "    func stderr() -> Data {\n", "    private func makeVisible(")) ==
      ['try? stderrHandle.synchronize()',
      'return (try? Data(contentsOf: stderrURL)) ?? Data()',
      '}',
      'var fixtureStderrPath: String { stderrURL.path }'] and
      MAIN.count("fixtureStderrPath") == 2 and _fixture_peers.count("stderrPaths.append(client.fixtureStderrPath)") == 1,
      "8t 8S-L26 (S2): fixtureStderrPath is one computed accessor right after stderr(), read only by "
      "RCCFixturePeers.closed")
# (rows) every `try check(` statement of the three self-tests, exactly and in order: a row turned `true` (8S-L27's
# deferred R37 to R40, R45, R46, R54 and their successors) fails here.
check(_check_rows(_window_test) ==
      ['try check(!short.observed && short.seconds >= 2.9 && short.seconds < 10, "a 3 s window observed an account/read that was never answered, or did not end at its window")',
      'try check(peers.requests("silent") == opened, "the silent peer did not receive exactly initialize, initialized and account/read")',
      'try check(long.observed && long.signedIn == true && long.subscription, "a 30 s window did not observe a signed-in subscription account")',
      'try check(peers.requests("signed-in") == opened + [configRead], "the signed-in peer did not receive exactly initialize, initialized, account/read and config/read")',
      'try check(out.observed && out.signedIn == false, "an account/read with no account did not read as signed out")',
      'try check(peers.requests("signed-out") == opened, "a known sign-out asked config/read")',
      'try check(missingKey.observed && missingKey.signedIn == nil && !missingKey.subscription, "an account/read without the account key did not read as not reported")',
      'try check(FileManager.default.fileExists(atPath: configAsked.path) && peers.requests("missing-key") == opened + [configRead], "an account/read without the account key returned without asking config/read")',
      'try check(rccSignInProbeOutcome(observed: observed, signedIn: signedIn) == token, "the sign-in probe outcome is not \\(token)")',
      'try check(cleanup.pids == 4 && cleanup.survivors.isEmpty && cleanup.closes == 4 && cleanup.orderlyExits == 4, "a peer process outlived its row or did not exit after its stdin closed")',
      'try check(cleanup.leftFiles.isEmpty, "the fixture folder or a client\'s stderr capture file was left behind")'] and
      _window_test.count("try check(") == 11,
      "8t 8S-L26: the window self-test's rows are exactly these `try check(` statements, in order")
check(_check_rows(_readback_test) ==
      ['try check(unstopped.launches == 1 && unstopped.started && peers.requests("reader").isEmpty, "without a stop the reader did not start")',
      'try check(try readbackPhases(unstoppedTiming) == [.adapterEntered, .persistedReaderStarted], "without a stop the reader must record only persisted_reader_started at the gate")',
      'try check(writerExit && peers.requests("writer").isEmpty, "the writer\'s orderly exit was not observed under the stop")',
      'try check(stopped.launches == 0 && peers.pids("reader").count == 1 && peers.requests("reader").isEmpty, "a set stop still started the persisted-turn reader")',
      'try check(try readbackPhases(stoppedTiming) == [.adapterEntered, .persistedReaderSkipped], "under a stop the reader must record only persisted_reader_skipped at the gate")',
      'try check(stopped.persistence.hasPrefix("unverified: ") && stopped.persistence == startedReaderPersistence && peers.requests("legacy-reader") == ["initialize#1"], "the skipped readback\'s persistence differs from a started reader\'s under the stop")',
      'try check(cleanup.pids == 3 && cleanup.survivors.isEmpty && cleanup.closes == 3 && cleanup.orderlyExits == 3, "a peer process outlived its row or did not exit after its stdin closed")',
      'try check(cleanup.leftFiles.isEmpty, "the fixture folder or a client\'s stderr capture file was left behind")'] and
      _readback_test.count("try check(") == 8,
      "8t 8S-L26: the stopped-readback self-test's rows are exactly these `try check(` statements, in order")
check(_check_rows(_cap_test) ==
      ['try check(firstReturned && firstLog.all == ["fired 0", "already fired", "returned"], "a wait on a fired cap did not take the already-fired path and return")',
      'try check(secondStored && secondReturned && secondLog.all == ["armed 0.3", "stored 1", "advance", "fired 1", "returned"], "a begun cap\'s wait did not end at its timer, or ended before it")',
      'try check(thirdStoredA && thirdStoredB && thirdReturned && thirdLog.all == ["armed 60.0", "stored 1", "stored 2", "fire", "fired 2", "returned", "returned"], "a fire did not resume every stored waiter, or one returned before the fire")',
      'try check(fourthStored && fourthReturned && fourthLog.all == ["stored 1", "fire", "fired 1", "returned"], "an unbegun cap\'s wait did not wait for the fire")',
      'try check(fifthArmed && fifthStored && fifthReturned && value == 42 && fifthLog.all == ["armed 0.2", "stored 1", "advance", "fired 1", "returned", "release", "ended"], "a task that outlived its cap held the wait, lost its value, or fired its cap a second time")',
      'try check(sixthReturned && firstLog.all == ["fired 0", "already fired", "returned", "already fired", "returned"], "a second fire, a begin or a second wait on a fired cap did something")',
      'try check(seventhLog.all == ["armed 0.5"], "a second begin on a begun cap armed a second timer")',
      'try check(eighthStored && eighthReturned && eighthLog.all == ["stored 1", "fired 1", "returned"], "the production GCD timer of a begun cap did not end its wait")'] and
      _cap_test.count("try check(") == 8,
      "8t 8S-L26: the probe-cap self-test's rows are exactly these `try check(` statements, in order")
# (check helpers and first code lines) each self-test starts with its counter and its exact local check helper, and
# nothing stands before them: a helper that never fails (8S-L27's R42 to R44) or an early return at the top of a
# self-test (P27, P28) fails here.
for _fn_text, _prefix in ((_window_test, "Codex sign-in probe window: "), (_readback_test, "Codex stopped readback: "),
                          (_cap_test, "Codex sign-in probe cap: ")):
    check(_fn_text.startswith("    var checks = 0\n    func check(_ ok: Bool, _ message: String) throws {\n") and
          _code_lines(_fn_text)[:4] == ["var checks = 0", "func check(_ ok: Bool, _ message: String) throws {",
                                        'guard ok else { throw OS1Error.message("' + _prefix + '" + message) }; checks += 1',
                                        "}"] and _fn_text.count("func check(") == 1,
          "8t 8S-L26: each of the three self-tests starts with `var checks = 0` and its exact check helper, and nothing "
          "stands before them (helper prefix " + repr(_prefix) + ")")
# (peers) the PEER TEMPLATE, exactly (it logs the line, its pid, and answers by line number; no sleep, no other
# command), and the seven peers with their answers, exactly (the successor of 8S-L27's R47: a peer that answers what
# it should not, such as config/read for the signed-out peer, fails here).
_peer_template = section(_fixture_peers, "    func peer(_ name: String, answers: String) throws {\n", "\n    }\n")
check(_code_lines(_peer_template) ==
      ['let path = root.appendingPathComponent(name + ".sh")',
      'try Data("""',
      '#!/bin/sh',
      'printf \'%s\\\\n\' "$$" >> \'\\(root.path)/\\(name).pids\'',
      'n=0',
      'while IFS= read -r line; do',
      'n=$((n + 1))',
      'printf \'%s\\\\n\' "$line" >> \'\\(root.path)/\\(name).log\'',
      'case "$n" in \\(answers) esac',
      'done',
      '""".utf8).write(to: path)',
      'try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)',
      'lock.lock(); names.append(name); lock.unlock()'] and
      "sleep" not in _peer_template and
      [line for line in _code_lines(MAIN) if line.startswith("try peers.peer(")] ==
      ['try peers.peer("silent", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;;"#)',
      'try peers.peer("signed-in", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"account":{"type":"chatgpt"},"requiresOpenaiAuth":true}}\' ;; 4) printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'try peers.peer("signed-out", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}\' ;; 4) printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'try peers.peer("missing-key", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"requiresOpenaiAuth":true}}\' ;; 4) : > \'\\#(configAsked.path)\'; printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'try peers.peer("reader", answers: "*) ;;")',
      'try peers.peer("writer", answers: "*) ;;")',
      'try peers.peer("legacy-reader", answers: "*) ;;")'],
      "8t 8S-L26: the shell peers are exactly the PEER TEMPLATE (request log, pid line, answers by line number; no "
      "sleep) and these seven peers with these answers")
# (fixtures) the whole fixture block: the request shape, the cleanup record, the row outcome, RCCFixturePeers with its
# watchdog row and its finish, the window probe with its return line (the successor of 8S-L27's R48), the readback
# row and RCCCapEvents with its manual timer and its watchdog, exactly.
check(_code_lines(_fixtures) ==
      ['A shell peer logs every request line it',
      'private func rccPeerRequestShape(_ line: String) -> String {',
      'guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],',
      'let method = object["method"] as? String else { return "unparsed " + line }',
      'let head = method + ((object["id"] as? NSNumber).map { "#\\($0.intValue)" } ?? "")',
      'guard method != "initialize", let params = object["params"], JSONSerialization.isValidJSONObject(params),',
      'let data = try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]) else { return head }',
      'return head + " " + String(decoding: data, as: UTF8.self)',
      '}',
      'private func rccProcessGone(_ pid: Int32) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }',
      'private struct RCCFixtureCleanup: Sendable {',
      'let pids: Int, survivors: [Int32], orderlyExits: Int, closes: Int, leftFiles: [String]',
      '}',
      'private final class RCCFixtureOutcome<T: Sendable>: @unchecked Sendable {',
      'private let lock = NSLock()',
      'private var value: Result<T, Error>?',
      'func set(_ result: Result<T, Error>) { lock.lock(); value = result; lock.unlock() }',
      'var result: Result<T, Error>? { lock.lock(); defer { lock.unlock() }; return value }',
      '}',
      'private final class RCCFixturePeers: @unchecked Sendable {',
      'let part: String, root: URL',
      'private let lock = NSLock()',
      'private var names: [String] = [], stderrPaths: [String] = []',
      'private var closes = 0, orderlyExits = 0',
      'private var cleanup: RCCFixtureCleanup?',
      'init(part: String) throws {',
      'self.part = part',
      'root = FileManager.default.temporaryDirectory.appendingPathComponent("os1-fixture-peers-" + UUID().uuidString)',
      'try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])',
      '}',
      'func peer(_ name: String, answers: String) throws {',
      'let path = root.appendingPathComponent(name + ".sh")',
      'try Data("""',
      '#!/bin/sh',
      'printf \'%s\\\\n\' "$$" >> \'\\(root.path)/\\(name).pids\'',
      'n=0',
      'while IFS= read -r line; do',
      'n=$((n + 1))',
      'printf \'%s\\\\n\' "$line" >> \'\\(root.path)/\\(name).log\'',
      'case "$n" in \\(answers) esac',
      'done',
      '""".utf8).write(to: path)',
      'try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)',
      'lock.lock(); names.append(name); lock.unlock()',
      '}',
      'func script(_ name: String) -> String { root.appendingPathComponent(name + ".sh").path }',
      'func pidsURL(_ name: String) -> URL { root.appendingPathComponent(name + ".pids") }',
      'func pids(_ name: String) -> [Int32] {',
      '((try? String(contentsOf: pidsURL(name), encoding: .utf8)) ?? "").split(separator: "\\n").compactMap { Int32($0) }',
      '}',
      'func requests(_ name: String) -> [String] {',
      '((try? String(contentsOf: root.appendingPathComponent(name + ".log"), encoding: .utf8)) ?? "")',
      '.split(separator: "\\n").map { rccPeerRequestShape(String($0)) }',
      '}',
      'func waitFor(_ path: URL, within seconds: TimeInterval) -> Bool {',
      'let limit = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)',
      'while !FileManager.default.fileExists(atPath: path.path) {',
      'if DispatchTime.now().uptimeNanoseconds >= limit { return false }',
      'Thread.sleep(forTimeInterval: 0.02)',
      '}',
      'return true',
      '}',
      'func row<T: Sendable>(_ label: String, within seconds: TimeInterval,',
      '_ body: @escaping @Sendable () throws -> T) throws -> T {',
      'let outcome = RCCFixtureOutcome<T>()',
      'let done = DispatchSemaphore(value: 0)',
      'Thread.detachNewThread {',
      'do { let value = try body(); outcome.set(.success(value)) } catch { outcome.set(.failure(error)) }',
      'done.signal()',
      '}',
      'guard done.wait(timeout: .now() + seconds) == .success, let result = outcome.result else {',
      'for pid in allPids() { kill(pid, SIGKILL) }',
      'Thread.sleep(forTimeInterval: 2)',
      'throw OS1Error.message("\\(part): watchdog: row \\(label) did not finish within \\(Int(seconds)) s (spawn, probe and close included)")',
      '}',
      'return try result.get()',
      '}',
      'func closed(_ client: CodexAppServerClient, peer name: String) {',
      '_ = waitFor(pidsURL(name), within: 20)',
      'client.close()',
      'lock.lock(); closes += 1; if client.processExitObserved { orderlyExits += 1 }',
      'stderrPaths.append(client.fixtureStderrPath); lock.unlock()',
      '}',
      'private func allPids() -> [Int32] {',
      'lock.lock(); let all = names; lock.unlock()',
      'return all.flatMap { pids($0) }',
      '}',
      'func finish() -> RCCFixtureCleanup {',
      'lock.lock(); let earlier = cleanup; lock.unlock()',
      'if let earlier { return earlier }',
      'let all = allPids()',
      'var survivors: [Int32] = []',
      'for pid in all {',
      'let limit = DispatchTime.now().uptimeNanoseconds + 5_000_000_000',
      'while !rccProcessGone(pid) && DispatchTime.now().uptimeNanoseconds < limit { Thread.sleep(forTimeInterval: 0.02) }',
      'if !rccProcessGone(pid) { survivors.append(pid); kill(pid, SIGKILL) }',
      '}',
      'try? FileManager.default.removeItem(at: root)',
      'lock.lock(); let paths = stderrPaths, closeCount = closes, orderly = orderlyExits; lock.unlock()',
      'let result = RCCFixtureCleanup(pids: all.count, survivors: survivors, orderlyExits: orderly, closes: closeCount,',
      'leftFiles: ([root.path] + paths).filter { FileManager.default.fileExists(atPath: $0) })',
      'lock.lock(); cleanup = result; lock.unlock()',
      'return result',
      '}',
      '}',
      'private struct RCCSignInWindowRow: Sendable { let observed: Bool, signedIn: Bool?, subscription: Bool, seconds: Double }',
      'private func rccSignInWindowProbe(_ peers: RCCFixturePeers, _ name: String, window: TimeInterval) throws -> RCCSignInWindowRow {',
      'return try peers.row(name, within: 60) { () throws -> RCCSignInWindowRow in',
      'let client = try CodexAppServerClient(executable: peers.script(name), workspace: peers.root.path)',
      'defer { peers.closed(client, peer: name) }',
      '_ = peers.waitFor(peers.pidsURL(name), within: 20)',
      'let began = DispatchTime.now().uptimeNanoseconds',
      'let result = observeCodexSurfaceAuth(client, window: window, environment: [:])',
      'let seconds = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000_000',
      'return RCCSignInWindowRow(observed: result != nil, signedIn: result?.signedIn ?? nil,',
      'subscription: result?.mode.0 == .subscription, seconds: seconds)',
      '}',
      '}',
      'private struct RCCReadbackRow: Sendable { let launches: Int, started: Bool, persistence: String }',
      'private final class RCCCapEvents: @unchecked Sendable {',
      'private let lock = NSLock()',
      'private var log: [String] = []',
      'private var armed: [@Sendable () -> Void] = []',
      'func append(_ text: String) { lock.lock(); log.append(text); lock.unlock() }',
      'var all: [String] { lock.lock(); defer { lock.unlock() }; return log }',
      'func record(_ event: RCCProbeCap.Event) {',
      'switch event {',
      'case .stored(let count): append("stored \\(count)")',
      'case .alreadyFired: append("already fired")',
      'case .fired(let count): append("fired \\(count)")',
      '}',
      '}',
      'func cap() -> RCCProbeCap {',
      'RCCProbeCap(schedule: { after, fire in self.arm(after, fire) }, observe: { event in self.record(event) })',
      '}',
      'func timerCap() -> RCCProbeCap { RCCProbeCap(observe: { event in self.record(event) }) }',
      'private func arm(_ after: TimeInterval, _ fire: @escaping @Sendable () -> Void) {',
      'lock.lock(); log.append("armed \\(after)"); armed.append(fire); lock.unlock()',
      '}',
      'func advance() {',
      'lock.lock(); log.append("advance"); let fires = armed; armed = []; lock.unlock()',
      'for fire in fires { fire() }',
      '}',
      'func waiter(_ cap: RCCProbeCap) { Task.detached { await cap.wait(); self.append("returned") } }',
      'func until(_ done: ([String]) -> Bool) async -> Bool {',
      'let limit = DispatchTime.now().uptimeNanoseconds + 20_000_000_000',
      'while !done(all) {',
      'if DispatchTime.now().uptimeNanoseconds >= limit { return false }',
      'try? await Task.sleep(nanoseconds: 5_000_000)',
      '}',
      'return true',
      '}',
      '}'],
      "8t 8S-L26: the self-test fixture block (request shape, cleanup, RCCFixturePeers with its watchdog and finish, "
      "the window probe, the readback row, RCCCapEvents) is exactly these code lines")
# (whole functions) each self-test's whole body, exactly: no early return anywhere (P27, P28), no skipped, moved or
# added statement.
check(_code_lines(_window_test) ==
      ['var checks = 0',
      'func check(_ ok: Bool, _ message: String) throws {',
      'guard ok else { throw OS1Error.message("Codex sign-in probe window: " + message) }; checks += 1',
      '}',
      'let peers = try RCCFixturePeers(part: "Codex sign-in probe window")',
      'defer { _ = peers.finish() }',
      'let configAsked = peers.root.appendingPathComponent("missing-key-config-asked")',
      'try peers.peer("silent", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;;"#)',
      'try peers.peer("signed-in", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"account":{"type":"chatgpt"},"requiresOpenaiAuth":true}}\' ;; 4) printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'try peers.peer("signed-out", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}\' ;; 4) printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'try peers.peer("missing-key", answers: #"1) printf \'%s\\n\' \'{"id":1,"result":{}}\' ;; 3) printf \'%s\\n\' \'{"id":2,"result":{"requiresOpenaiAuth":true}}\' ;; 4) : > \'\\#(configAsked.path)\'; printf \'%s\\n\' \'{"id":3,"result":{"config":{}}}\' ;;"#)',
      'let opened = ["initialize#1", "initialized {}", #"account/read#2 {"refreshToken":false}"#]',
      'let configRead = #"config/read#3 {"includeLayers":false}"#',
      'let short = try rccSignInWindowProbe(peers, "silent", window: 3)',
      'try check(!short.observed && short.seconds >= 2.9 && short.seconds < 10,',
      '"a 3 s window observed an account/read that was never answered, or did not end at its window")',
      'try check(peers.requests("silent") == opened,',
      '"the silent peer did not receive exactly initialize, initialized and account/read")',
      'let long = try rccSignInWindowProbe(peers, "signed-in", window: 30)',
      'try check(long.observed && long.signedIn == true && long.subscription,',
      '"a 30 s window did not observe a signed-in subscription account")',
      'try check(peers.requests("signed-in") == opened + [configRead],',
      '"the signed-in peer did not receive exactly initialize, initialized, account/read and config/read")',
      'let out = try rccSignInWindowProbe(peers, "signed-out", window: 30)',
      'try check(out.observed && out.signedIn == false, "an account/read with no account did not read as signed out")',
      'try check(peers.requests("signed-out") == opened, "a known sign-out asked config/read")',
      'let missingKey = try rccSignInWindowProbe(peers, "missing-key", window: 30)',
      'try check(missingKey.observed && missingKey.signedIn == nil && !missingKey.subscription,',
      '"an account/read without the account key did not read as not reported")',
      'try check(FileManager.default.fileExists(atPath: configAsked.path) && peers.requests("missing-key") == opened + [configRead],',
      '"an account/read without the account key returned without asking config/read")',
      'for (observed, signedIn, token) in [(false, nil, "probe_returned_nothing"), (true, true, "signed_in"),',
      '(true, false, "signed_out"), (true, nil, "sign_in_not_reported")] as [(Bool, Bool?, String)] {',
      'try check(rccSignInProbeOutcome(observed: observed, signedIn: signedIn) == token,',
      '"the sign-in probe outcome is not \\(token)")',
      '}',
      'let cleanup = peers.finish()',
      'try check(cleanup.pids == 4 && cleanup.survivors.isEmpty && cleanup.closes == 4 && cleanup.orderlyExits == 4,',
      '"a peer process outlived its row or did not exit after its stdin closed")',
      'try check(cleanup.leftFiles.isEmpty, "the fixture folder or a client\'s stderr capture file was left behind")',
      'print("Codex sign-in probe window: \\(checks) checks passed; shell peers only; Codex, account, model and network calls 0")'],
      "8t 8S-L26: codexSignInProbeWindowSelfTest is exactly these code lines (no early return, no skipped, moved or "
      "added statement)")
check(_code_lines(_readback_test) ==
      ['var checks = 0',
      'func check(_ ok: Bool, _ message: String) throws {',
      'guard ok else { throw OS1Error.message("Codex stopped readback: " + message) }; checks += 1',
      '}',
      'let peers = try RCCFixturePeers(part: "Codex stopped readback")',
      'defer { _ = peers.finish() }',
      'try peers.peer("reader", answers: "*) ;;")',
      'try peers.peer("writer", answers: "*) ;;")',
      'try peers.peer("legacy-reader", answers: "*) ;;")',
      'let marker = peers.root.appendingPathComponent("cancel-request")',
      'let old = ProcessInfo.processInfo.environment["OS1_CANCEL_FILE"]',
      'setenv("OS1_CANCEL_FILE", marker.path, 1)',
      'defer { if let old { setenv("OS1_CANCEL_FILE", old, 1) } else { unsetenv("OS1_CANCEL_FILE") } }',
      'func readbackTiming() throws -> RCCNativePreparationTiming {',
      'try RCCNativePreparationTiming(taskID: UUID().uuidString, nodeID: "readback", attemptID: UUID().uuidString,',
      'configurationSHA256: String(repeating: "a", count: 64), sourceFingerprint: String(repeating: "b", count: 64),',
      'provider: "codex")',
      '}',
      'func readbackPhases(_ timing: RCCNativePreparationTiming) throws -> [RCCNativePreparationTiming.Phase] {',
      'let root = peers.root.resolvingSymlinksInPath().standardizedFileURL',
      'let file = try timing.persist(root: root, receiptPersisted: false, executionStatus: "failed", executionVerified: false)',
      'let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601',
      'return try decoder.decode(RCCNativePreparationTiming.Record.self, from: Data(contentsOf: file)).marks.map(\\.phase)',
      '}',
      'let unstoppedTiming = try readbackTiming()',
      'let unstopped = try peers.row("reader without a stop", within: 50) { () throws -> RCCReadbackRow in',
      'var launches = 0, started = false',
      'do {',
      'let reader = try RCCNativeWriterTiming.$current.withValue(unstoppedTiming) {',
      'try codexPersistedTurnReader {',
      'launches += 1; return try CodexAppServerClient(executable: peers.script("reader"), workspace: peers.root.path)',
      '}',
      '}',
      'started = peers.waitFor(peers.pidsURL("reader"), within: 20)',
      'peers.closed(reader, peer: "reader")',
      '} catch { started = false }',
      'return RCCReadbackRow(launches: launches, started: started, persistence: "")',
      '}',
      'try check(unstopped.launches == 1 && unstopped.started && peers.requests("reader").isEmpty,',
      '"without a stop the reader did not start")',
      'try check(try readbackPhases(unstoppedTiming) == [.adapterEntered, .persistedReaderStarted],',
      '"without a stop the reader must record only persisted_reader_started at the gate")',
      'FileManager.default.createFile(atPath: marker.path, contents: nil)',
      'let writerExit = try peers.row("writer close under the stop", within: 50) { () throws -> Bool in',
      'let writer = try CodexAppServerClient(executable: peers.script("writer"), workspace: peers.root.path)',
      'peers.closed(writer, peer: "writer")',
      'return writer.processExitObserved',
      '}',
      'try check(writerExit && peers.requests("writer").isEmpty, "the writer\'s orderly exit was not observed under the stop")',
      'let stoppedTiming = try readbackTiming()',
      'let stopped = try peers.row("readback under the stop", within: 50) { () throws -> RCCReadbackRow in',
      'var launches = 0',
      'var persistence = "verified"',
      'do {',
      'let reader = try RCCNativeWriterTiming.$current.withValue(stoppedTiming) {',
      'try codexPersistedTurnReader {',
      'launches += 1; return try CodexAppServerClient(executable: peers.script("reader"), workspace: peers.root.path)',
      '}',
      '}',
      'defer { peers.closed(reader, peer: "reader") }',
      'try reader.initialize(deadline: Date().addingTimeInterval(5))',
      '} catch { persistence = "unverified: \\(error)" }',
      'return RCCReadbackRow(launches: launches, started: false, persistence: persistence)',
      '}',
      'try check(stopped.launches == 0 && peers.pids("reader").count == 1 && peers.requests("reader").isEmpty,',
      '"a set stop still started the persisted-turn reader")',
      'try check(try readbackPhases(stoppedTiming) == [.adapterEntered, .persistedReaderSkipped],',
      '"under a stop the reader must record only persisted_reader_skipped at the gate")',
      'let startedReaderPersistence = try peers.row("8r reader under the stop", within: 50) { () throws -> String in',
      'var persistence = "verified"',
      'let legacy = try CodexAppServerClient(executable: peers.script("legacy-reader"), workspace: peers.root.path)',
      'do { try legacy.initialize(deadline: Date().addingTimeInterval(5)) } catch { persistence = "unverified: \\(error)" }',
      'peers.closed(legacy, peer: "legacy-reader")',
      'return persistence',
      '}',
      'try check(stopped.persistence.hasPrefix("unverified: ") && stopped.persistence == startedReaderPersistence &&',
      'peers.requests("legacy-reader") == ["initialize#1"],',
      '"the skipped readback\'s persistence differs from a started reader\'s under the stop")',
      'let cleanup = peers.finish()',
      'try check(cleanup.pids == 3 && cleanup.survivors.isEmpty && cleanup.closes == 3 && cleanup.orderlyExits == 3,',
      '"a peer process outlived its row or did not exit after its stdin closed")',
      'try check(cleanup.leftFiles.isEmpty, "the fixture folder or a client\'s stderr capture file was left behind")',
      'print("Codex stopped readback: \\(checks) checks passed; no reader process after a set stop; shell peers only; model calls 0")'],
      "8t 8S-L26: codexStoppedReadbackSelfTest is exactly these code lines (no early return, no skipped, moved or "
      "added statement)")
check(_code_lines(_cap_test) ==
      ['var checks = 0',
      'func check(_ ok: Bool, _ message: String) throws {',
      'guard ok else { throw OS1Error.message("Codex sign-in probe cap: " + message) }; checks += 1',
      '}',
      'let firstLog = RCCCapEvents()',
      'let fired = firstLog.cap()',
      'fired.fire()',
      'firstLog.waiter(fired)',
      'let firstReturned = await firstLog.until { $0.contains("returned") }',
      'try check(firstReturned && firstLog.all == ["fired 0", "already fired", "returned"],',
      '"a wait on a fired cap did not take the already-fired path and return")',
      'let secondLog = RCCCapEvents()',
      'let timed = secondLog.cap()',
      'timed.begin(cap: 0.3)',
      'secondLog.waiter(timed)',
      'let secondStored = await secondLog.until { $0.contains("stored 1") }',
      'secondLog.advance()',
      'let secondReturned = await secondLog.until { $0.contains("returned") }',
      'try check(secondStored && secondReturned && secondLog.all == ["armed 0.3", "stored 1", "advance", "fired 1", "returned"],',
      '"a begun cap\'s wait did not end at its timer, or ended before it")',
      'let thirdLog = RCCCapEvents()',
      'let early = thirdLog.cap()',
      'early.begin(cap: 60)',
      'thirdLog.waiter(early)',
      'let thirdStoredA = await thirdLog.until { $0.contains("stored 1") }',
      'thirdLog.waiter(early)',
      'let thirdStoredB = await thirdLog.until { $0.contains("stored 2") }',
      'thirdLog.append("fire")',
      'early.fire()',
      'let thirdReturned = await thirdLog.until { log in log.filter { $0 == "returned" }.count == 2 }',
      'try check(thirdStoredA && thirdStoredB && thirdReturned &&',
      'thirdLog.all == ["armed 60.0", "stored 1", "stored 2", "fire", "fired 2", "returned", "returned"],',
      '"a fire did not resume every stored waiter, or one returned before the fire")',
      'let fourthLog = RCCCapEvents()',
      'let unbegun = fourthLog.cap()',
      'fourthLog.waiter(unbegun)',
      'let fourthStored = await fourthLog.until { $0.contains("stored 1") }',
      'fourthLog.append("fire")',
      'unbegun.fire()',
      'let fourthReturned = await fourthLog.until { $0.contains("returned") }',
      'try check(fourthStored && fourthReturned && fourthLog.all == ["stored 1", "fire", "fired 1", "returned"],',
      '"an unbegun cap\'s wait did not wait for the fire")',
      'let fifthLog = RCCCapEvents()',
      'let outlived = fifthLog.cap()',
      'let producer = Task.detached { () async -> Int in',
      'outlived.begin(cap: 0.2)',
      'defer { outlived.fire() }',
      '_ = await fifthLog.until { $0.contains("release") }',
      'fifthLog.append("ended")',
      'return 42',
      '}',
      'let fifthArmed = await fifthLog.until { $0.contains("armed 0.2") }',
      'fifthLog.waiter(outlived)',
      'let fifthStored = await fifthLog.until { $0.contains("stored 1") }',
      'fifthLog.advance()',
      'let fifthReturned = await fifthLog.until { $0.contains("returned") }',
      'fifthLog.append("release")',
      'let fifthEnded = await fifthLog.until { $0.contains("ended") }',
      'var value: Int?',
      'if fifthEnded { value = await producer.value }',
      'try check(fifthArmed && fifthStored && fifthReturned && value == 42 &&',
      'fifthLog.all == ["armed 0.2", "stored 1", "advance", "fired 1", "returned", "release", "ended"],',
      '"a task that outlived its cap held the wait, lost its value, or fired its cap a second time")',
      'fired.fire()',
      'fired.begin(cap: 0.01)',
      'firstLog.waiter(fired)',
      'let sixthReturned = await firstLog.until { log in log.filter { $0 == "returned" }.count == 2 }',
      'try check(sixthReturned && firstLog.all == ["fired 0", "already fired", "returned", "already fired", "returned"],',
      '"a second fire, a begin or a second wait on a fired cap did something")',
      'let seventhLog = RCCCapEvents()',
      'let twice = seventhLog.cap()',
      'twice.begin(cap: 0.5)',
      'twice.begin(cap: 0.7)',
      'try check(seventhLog.all == ["armed 0.5"], "a second begin on a begun cap armed a second timer")',
      'let eighthLog = RCCCapEvents()',
      'let real = eighthLog.timerCap()',
      'eighthLog.waiter(real)',
      'let eighthStored = await eighthLog.until { $0.contains("stored 1") }',
      'real.begin(cap: 0.05)',
      'let eighthReturned = await eighthLog.until { $0.contains("returned") }',
      'try check(eighthStored && eighthReturned && eighthLog.all == ["stored 1", "fired 1", "returned"],',
      '"the production GCD timer of a begun cap did not end its wait")',
      'print("Codex sign-in probe cap: \\(checks) checks passed; in process; Codex, account, model and network calls 0")'],
      "8t 8S-L26: codexSignInProbeCapSelfTest is exactly these code lines (no early return, no skipped, moved or "
      "added statement)")
# Release 8t R6 (engagement of the named-only gate by construction, with a cheap prefilter; retires accepted item (f) of
# release 8r): engagesNamedOnly is the structured route check, then the prefilter, then textNames or the builder's own
# readers on the full input. The code lines of the three functions are exact, so a reader dropped, read on the gated
# input, or a weaker or skipped prefilter fails here; the Swift rows are RCCNativeCatalogBuilderFixture (vii)-(xi).
_r6_engage = section(BUILDER, "    public static func engagesNamedOnly(_ model: String, _ input: Input) -> Bool {\n", "\n    }\n")
check(_code_lines(_r6_engage) ==
      ['if (input.explicitRouteIntents ?? []).contains(where: { route in',
       'route.exactModel.map { (ModelTiers.suffixBase($0) ?? $0).lowercased() == model.lowercased() } == true',
       '}) { return true }',
       'let texts = [input.request] + (input.intentText.map { [$0] } ?? []) + (input.explicitRouteInstructions ?? [])',
       'guard mayNameNamedOnly(model, texts) else { return false }',
       'let known = knownModelIDs(input)',
       'return texts.contains(where: { textNames(model, $0, known: known) }) || readerBindsNamedOnly(model, input)'],
      "8t R6: engagesNamedOnly is the structured route check, then the prefilter (mayNameNamedOnly) on every text the "
      "builder reads, then textNames or readerBindsNamedOnly on the full input, exactly these 7 code lines")
_r6_prefilter = section(BUILDER, "    static func mayNameNamedOnly(_ model: String, _ texts: [String]) -> Bool {\n", "\n    }\n")
check(_code_lines(_r6_prefilter) ==
      ['func letters(_ text: String) -> String {',
       'var scalars = String.UnicodeScalarView()',
       'for scalar in text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars',
       'where CharacterSet.alphanumerics.contains(scalar) { scalars.append(scalar) }',
       'return String(scalars)',
       '}',
       'let id = model.lowercased()',
       'let family = RoutingIntent.rFamilyLiterals.filter { RoutingIntent.model(id, belongsTo: $0.family) }.flatMap(\\.literals)',
       'let words = family.isEmpty ? [letters(id)] : family',
       'return texts.contains { text in',
       'let kept = letters(text)',
       'return words.contains { kept.range(of: $0, options: .literal) != nil }',
       '}'],
      "8t R6: the prefilter mayNameNamedOnly reads each text's letters and digits after NFC and lowercase and looks for a "
      "word of the model's family (RoutingIntent.rFamilyLiterals), exactly these 13 code lines")
_r6_readers = section(BUILDER, "    static func readerBindsNamedOnly(_ model: String, _ input: Input) -> Bool {\n", "\n    }\n")
check(_code_lines(_r6_readers) ==
      ['func same(_ id: String?) -> Bool { id.map { (ModelTiers.suffixBase($0) ?? $0).lowercased() == model.lowercased() } == true }',
       'if same(intentV2(input)?.exactModel) { return true }',
       'let legacy = v1Reading(input)',
       'switch legacy.exact {',
       'case .exact(let id), .outOfScope(let id): if same(id) { return true }',
       'case .none, .unresolved, .refused: break',
       '}',
       'if same(legacy.intent.exactModel) { return true }',
       'for index in (input.explicitRouteSurfaces ?? []).indices {',
       'if case .exact(let id, _) = routeExactReading(input, route: index), same(id) { return true }',
       '}',
       'return false'],
      "8t R6: readerBindsNamedOnly asks intentV2, v1Reading (exact, out of scope, intent.exactModel) and every "
      "routeExactReading on the input it is given, exactly these 12 code lines")
_r6_others = [p for p in sorted((ROOT / "Sources").rglob("*.swift")) if p.name != "RCCNativeCatalogBuilder.swift"]
check(BUILDER.count("engagesNamedOnly(") == 2 and BUILDER.count("mayNameNamedOnly(") == 3 and
      BUILDER.count("readerBindsNamedOnly(") == 2 and BUILDER.count("textNames(") == 3 and
      BUILDER.count("static func heldNameScan(") == 1 and
      "for model in input.namedOnlyGate.sorted() where !engagesNamedOnly(model, input) {" in BUILDER and
      len(_r6_others) >= 20 and
      all(not any(name in p.read_text() for name in ("mayNameNamedOnly", "readerBindsNamedOnly")) for p in _r6_others),
      "8t R6: one definition per helper; heldNameScan adds one call each to mayNameNamedOnly and textNames; "
      "the gate still reads the full input and no other source names the two R6 helpers")
# Release 8t reader acceptance: pin the insertion boundaries and the measured strict lexicon.
_8t_v1 = BUILDER.split("public static func v1Reading(", 1)[1].split("public static func continuationSegments(", 1)[0]
_8t_walk = READER.split("func walk() -> Reading?", 1)[1].split("func answer(", 1)[0]
_8t_sti_source = (ROOT / "Sources/OS1Context/ServiceTierIntent.swift").read_text()
_8t_model_binds = _8t_sti_source.split("static func modelBinds(", 1)[1].split("static func correctionRestReadable(", 1)[0]
check(BUILDER.count("CorrectionReading.heldOutcome(") == 1 and
      "return CorrectionReading.heldBinding(" in _8t_v1 and "if case .none = whole {" in _8t_v1 and
      _8t_v1.find("return CorrectionReading.heldBinding(") < _8t_v1.find("CorrectionReading.heldOutcome("),
      "8t reader R1: one tile helper call after the exact return, inside v1Reading")
check(READER.count("CorrectionReading.heldOutcome(") == 1 and "CorrectionReading.heldOutcome(text: segment" in _8t_walk and
      _8t_walk.find("guard index < segments.endIndex - 1 else") < _8t_walk.find("CorrectionReading.heldOutcome(") <
      _8t_walk.find("switch ModelCorrection.readCorrection("),
      "8t reader R2: one walk helper call on the original, before the correction switch")
check("heldNameScan(" in _8t_model_binds, "8t reader R3: the S1/T3 binding predicate consults the held-name scan")
check(BUILDER.count("static func heldNameScan(") == 1 and
      all("static func heldNameScan(" not in p.read_text() for p in _r6_others),
      "8t reader R1: one heldNameScan declaration, in the builder")
check("onBlankOriginal?(filler)" in _8t_walk and
      "let v2 = RoutingIntent.parseV2(segment, knownModelIDs: known)" in BUILDER and
      "if index == segments.count - 1, let blankedOriginal {" in BUILDER and
      "CorrectionReading.cappedEffort(RoutingIntent.parse(blankedOriginal).effort," in BUILDER and
      "unblanked: RoutingIntent.parse(segment).effort)" in BUILDER and
      "else { legacyEffort = RoutingIntent.parse(segment).effort }" in BUILDER,
      "8t reader R2: the amendment-law effort check uses the blank original, but v2 sees the original")
_8t_held_models = BUILDER.split("static let heldModels = ", 1)[1].splitlines()[0]
check("ModelTiers.heldFromFamilyWords" in _8t_held_models and "ModelTiers.tier(of:" in _8t_held_models and
      not re.search(r'"[^"]+"', _8t_held_models),
      "8t reader H: use the untiered ModelTiers set with no literal id list")
check(hashlib.sha256((ROOT / "Sources/OS1Context/RoutingIntent.swift").read_bytes()).hexdigest() ==
      "2d07d60fae2e42d21be04ae647ac6245623b1398af051308e946e27a019bdfea",
      "8t reader: RoutingIntent.swift is byte-identical to a5d2d3a2")
check(r'#"^\s*(?:이번엔|이번에는|그럼|자|음|좋아|오케이|ok|okay|now|please|이제|일단|다시)\s*+,?\s*$"#' in READER,
      "8t reader R1.4: the closed front-word regex and start/end anchors are pinned")
check(r'heldEffort = #"xhigh|high|max|low|medium|ultracode|ultra|minimal|none|persistent|엑스하이|하이|미디엄|로우|울트라코드|울트라(?!\s+패스트)|최대"#' in READER and
      r'heldSpeed = #"ultra-?fast|fast|standard|priority|울트라패스트|패스트|스탠다드"#' in READER and
      (r'static let heldHeadSetting = RIPattern(#"^(\[[^\]]*\])?\s*(("# + heldSpeed + ")|" + heldEffort +' "\n"
       r'        #")\s*(?:("# + heldCloser + #")|[,:]|$)"#)') in READER and
      r'static let heldHeadSuffix = RIPattern(#"^(\[[^\]]*\])"# + heldCloser)' in READER and
      r'heldCloser = #"(?:으로|로)(?![가-힣])"#' in READER,
      "8t R1.4/L36(a)/L39: pin complete strict setting and suffix expressions and the non-Hangul closer")
check(r'heldListJoin = #"(?:and|or|vs|versus|또는|혹은|이나|나|랑|이랑|하고|와|과)"#' in READER and
      ('heldListSpeed = ([heldSpeed, "default|표준"] +' "\n"
       r'        ServiceTierIntent.lexicon.map { $0.1.replacingOccurrences(of: ServiceTierIntent.latinBefore, with: "") }).joined(separator: "|")') in READER and
      r'heldListEffort = ([heldEffort] + RoutingIntent.effortWords.map(\.pattern)).joined(separator: "|")' in READER and
      (r'heldList = RIPattern(#"^\s*(?:[,:/]\s*(?:"# + heldListJoin + #"\s+)?|"# + heldListJoin + #"\s+)(?:"# +' "\n"
       r'        "(?=[a-z])(?:" + heldListSpeed + ")" + ServiceTierIntent.latinAfter + "|" +' "\n"
       r'        #"(?=[a-z])(?:"# + heldListEffort + #")(?![a-z])|"# +' "\n"
       r'        "(?=[가-힣])(?:" + heldListSpeed + "|" + heldListEffort + ")(?:(?=" + heldCloser + ")|(?![가-힣])))")') in READER and
      r'latinAfter = #"(?![a-z0-9_\-/])(?!\.[a-z0-9])"#' in _8t_sti_source,
      "8t L39/L40(a)/L43(b) LIST: slash introduces a second word; only the reader's boundary can end it")
check(all(word not in source for source in (READER, _8t_sti_source) for word in ("namedOnlyGate", "mayNameNamedOnly")),
      "8t reader isolation: CR and STI use the held scan, not the catalog gate or its prefilter")
# Round 1: pin the operations, not just the presence of their regexes/helpers.
_8t_head = READER.split("static func heldHead(", 1)[1].split("enum HeldOutcome", 1)[0]
check("guard prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || heldFront.test(prefix) else { return nil }" in _8t_head,
      "8t round 1 S3: the head guard enforces the start/front-word boundary")
check("let legacy = RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))" in _8t_model_binds,
      "8t round 1 S3/R3a: the legacy S1/T3 fallback parses blanked text")
check("let newest = newestEffort(segments.dropLast())" in _8t_walk and
      "return (.none, RoutingIntent(effort: newest.named ? newest.effort : capped))" in _8t_walk and
      "let capped = cappedEffort(wordsB.effort, unblanked: originalHeldEfforts().legacy)" in _8t_walk,
      "8t round 1 R2c/L36(d): blanked no-model branch returns with the capped original, not the envelope")
_8t_exact_effort = READER.split("static func exactEffort(", 1)[1].split("static func heldBinding(", 1)[0]
check("guard isHeld(model) else { return .success(legacy) }" in _8t_exact_effort,
      "8t round 1 O2d: R4 keeps its held-only boundary")
_8t_constraint = BUILDER.split("public static func explicitConstraintMessage(", 1)[1].split("// MARK: Admission", 1)[0]
_8t_speed_unavailable = BUILDER.split("static func serviceTierUnavailableMessage(", 1)[1].split("static func serviceTierRunMessage(", 1)[0]
check("guard input.routingIntentPolicyVersion == nil, CorrectionReading.isHeld(model) else { return sentence }" in _8t_constraint and
      "CorrectionReading.isHeld(model) else { return sentence }" in _8t_speed_unavailable and
      "CorrectionReading.isHeld(exact) else { return sentence }" in _8t_speed_unavailable,
      "8t round 1 R1.9: both refusal paths append only for a held subject")
check("v1Reading(" not in _8t_speed_unavailable and
      "serviceTierUnavailableMessage(input, tier: tier, v2: v2, legacy: legacyReading.intent,\n"
      "                                                             continuation: thread)" in BUILDER and
      "continuation.freshBody(raw: input.request, speedFree: input.routingWordsInput.request)" in _8t_speed_unavailable,
      "8t round 1 B7: the speed refusal reads no legacy input again")
_8t_older_gate = READER.split("static func olderConstraint(", 1)[1].split("static func exampleNamesCodex(", 1)[0]
check("RoutingIntent.parse(index == older.endIndex - 1 ? legacyBlanked(scan) : segment)" in _8t_older_gate and
      "words.effort = cappedEffort(words.effort, unblanked: RoutingIntent.parse(segment).effort)" in _8t_older_gate,
      "8t round 1 B5: the 6c gate can mask only the original segment")
check(r'RIPattern(escaped + #"(?=[.\-][a-z0-9])"#).matches(body)' in BUILDER and
      "heldSuffixTail.regex.firstMatch(in: body, options: .anchored" in BUILDER,
      "8t round 1 B4: suffix lookahead consumes only the ID; a separate tail probes known")
# L25e/L26c: pin the speed-free origin, the complete handoff, and no
# second structural split for the raw spelling.
_8t_v1_reader = _8t_v1.split("enum ReaderOperation", 1)[0]
check(_8t_v1_reader.index("let input = source.routingWordsInput") <
      _8t_v1_reader.index("readContinuation(input.request, onOperation: onOperation)") <
      _8t_v1_reader.index("let segments = thread.segments") <
      _8t_v1_reader.index("return CorrectionReading.read(input, segments: segments, rawOriginal: {"),
      "8t L25e: 6d receives every segment from the speed-free envelope")
_8t_build_handoff = section(BUILDER, "private static func buildUngated(", "switch legacyReading.exact {")
check([line for line in _code_lines(_8t_build_handoff) if line.startswith(("let lexical =", "let thread =", "let legacyReading ="))] == [
    "let lexical = input.routingWordsInput.request",
    "let thread = input.routingIntentPolicyVersion == nil && input.explicitRouteSurfaces == nil ? readContinuation(lexical) : nil",
    "let legacyReading = v1Reading(input, outputLanguage: OS1Localization.outputLanguage, onBlankOriginal: nil, continuation: thread)",
    ], "8t WR6 L25e: production hands v1 the thread split from routingWordsInput, not the raw request")
check("rawRequest == input.request ? segments : thread.project(onto: rawRequest)" in _8t_v1_reader and
      "mayContainHeldSpelling(rawRequest, known: known)" in _8t_v1_reader and
      "return originalParts()?.last ?? segments.last ?? input.request" in _8t_v1_reader and
      not re.search(r"(?:continuationSegments|readContinuation|continuationParts)\s*\(\s*rawRequest\b", _8t_v1_reader) and
      "guard let scan = originalScan() else {\n            return older.contains { segment in" in _8t_older_gate,
      "8t L26c: the builder projects the raw boundary and retains today's 6c fallback")
_8t_projection = section(BUILDER, "private struct ContinuationReading {", "public static func continuationSegments(")
_8t_fresh = section(_8t_projection, "func freshBody(", "func project(")
_8t_counted_search = ("onOperation?(.continuationSplit)\n"
                      "                    guard let boundary = raw.range(of: header, options: .backwards, range: start..<end) else { return nil }")
check("let onOperation: ((ReaderOperation) -> Void)?" in _8t_projection and
      "project(onto: raw)" in _8t_fresh and
      "project(onto: raw, onOperation: nil)" not in _8t_fresh and
      "ContinuationReading(segments: segments, originalDepth: originalDepth, onOperation: onOperation)" in _8t_projection and
      _8t_projection.count("raw.range(of: header") == _8t_projection.count(_8t_counted_search) == 1 and
      "8t WR6 changed correction / raw delimiter split" in FIXTURE and
      "speedOps.continuationSplits == 2 && speedOps.boundaryProjections == 1" in FIXTURE and
      "_ = try B.build(speedThread.value)" in FIXTURE,
      "8t WR6 L26c: a raw delimiter search counts as a split wherever projection is called, including freshBody")
# The provider implementation owns its existing string API. This pin is
# scoped to CorrectionReading's handoff; it does not attest ProviderRequest
# has stopped splitting that same envelope.
_8t_6c_probe = section(READER, "static func plainModelExampleRuns(", "static func newestEffort")
check("segments: [String]" in _8t_6c_probe and
      "plainModelExampleRuns(input, segments: segments, codex: codex," in READER and
      all("let latest = segments.first ?? input.request" in body and
          "ProviderRequest.autoProvider(forExecutionRequest: input.request, latest: latest)" in body and
          not re.search(r"(?:continuationSegments|readContinuation|continuationParts)\s*\(", body)
          for body in (_8t_6c_probe, reading_body)),
      "8t WR4 L26c: 6d and the 6c existing-envelope lookup use the handed-down latest segment")
_8t_wr4_grid = section(FIXTURE, "func exampleChecks(", "let plain: Set<String>")
_8t_retry_edit = section(READER, "private static func retryEdit(", "private static func freshBodyNote(")
check("speedCuts = speed.removed" in _8t_retry_edit and
      "if speedHead { speedCuts.append(ServiceTierIntent.s1Range(settingRange, in: ns)) }" in _8t_retry_edit and
      "else { effortCuts.append(settingRange) }" in _8t_retry_edit and
      "let allUnique = edit.remove(speedCuts + effortCuts)" in _8t_retry_edit,
      "8t b1: a held tier head's fallback edit shares S1's leading separator; both axes use the same removal gate")
check("runs.count == count" in _8t_wr4_grid and "secondWays[runs[1]]" in _8t_wr4_grid and
      "exampleBinds(resend(source, text: command + \" \" + ledger.remaining" in _8t_wr4_grid and
      "== (canMention ? [backtick] : [])" in _8t_wr4_grid and
      "corrections == (corrected ? [correction] : [])" in _8t_wr4_grid and
      "ExecutionSteering.continuation(original: source.request, correction: correction)" in _8t_wr4_grid,
      "8t WR4 L26d: grid presence and suppression are checked against independent composed sends")
check("original isolated Standard positive" in FIXTURE and "for variant in [nil as String?, caseSuffix.lowercased()]" in FIXTURE and
      "retained colon head masks isolated Standard" in FIXTURE and "exact-body Standard fallback replay" in FIXTURE and
      "8t L26 Standard prefix-alone control" in FIXTURE and "8t L26 full Standard base fallback" in FIXTURE and
      "8t WR4 named tile unchanged envelope / builder split" in FIXTURE,
      "8t WR4: keep both Standard controls, the config witness and the unchanged-envelope control")
check("8t WR4 b1 Minimal" in FIXTURE and
      'let b1Minimal = make(r4KO, tile: codex, extra: "minimal").value' in FIXTURE and
      "label: minimalLabel + \" isolated marked alternative\"" in FIXTURE and
      "fixed Codex base and marked Minimal" in FIXTURE and
      all(f'(\"{case}\", \"{language}\"' in FIXTURE
          for case in ("a", "a-other", "amend-own", "amend-auto", "amend-other", "b1-effort", "b2")
          for language in ("ko", "en")),
      "8t WR4: preserve Minimal inventory and both languages on every prior R5 snapshot path")
_8t_scan = section(BUILDER, "static func heldNameScan(", "/// Whether the request engages")
check("let possible = possibleHeldModels(body, known: known, masked: &masked)" in _8t_scan and
      "guard !possible.isEmpty else { return nil }" in _8t_scan and
      "onOperation?(.heldRegexScan)" in _8t_scan and
      "for model in possible {" in _8t_scan and "for model in heldModels" not in _8t_scan,
      "8t L26c: the nonempty guard and the regex iterator both use the filtered IDs")
_8t_wr17_version_spans = section(_8t_scan, "for match in pattern.matches(body) {", "if spans.isEmpty")
check(r'private static let heldNameEnd = #"(?![a-z0-9]|[.\-][a-z0-9])"#' in BUILDER and
      'private static let heldNameEndAtStart = RIPattern("^" + heldNameEnd)' in BUILDER and
      "RIPattern(escaped + heldNameEnd).matches(body)" in _8t_scan and
      re.search(r"let end = NSMaxRange\(match\.range\)\s+"
                r"let tail = NSRange\(location: end, length: min\(2, ns\.length - end\)\)\s+"
                r"guard heldNameEndAtStart\.test\(ns\.substring\(with: tail\)\) else \{ continue \}\s+"
                r"spans\.append\(match\.range\)", _8t_wr17_version_spans) is not None and
      "guard !knownTokens.contains(token) else { continue }" in _8t_scan,
      "8t WR17 L41(a): version rewrites check each occurrence at the literal trailing boundary before overlap suppression")
_8t_wr17_mixed = section(FIXTURE, "let wr17MixedLabel =", 'for prefix in ["", "🧪 İ "]')
check("heldNameScan(input.routingWordsInput.request, known: knownModelIDs(input))?.names.map" in BUILDER and
      all(token in _8t_wr17_mixed for token in (
          'let wr17MixedSpans = B.stage8tHeldSpans(wr17MixedInput)', 'let wr17Ordinary = NSRange(location: 0, length: sol.utf16.count)',
          '(sol + wr17MixedMiddle).utf16.count', 'wr17MixedSpans.allSatisfy { $0.model == sol }',
          r'Set(wr17MixedSpans.filter { !$0.suffixForm }.map(\.range)) == Set([wr17Ordinary])',
          r'Set(wr17MixedSpans.filter(\.suffixForm).map(\.range)) == Set([wr17Suffix])',
          'wr17MixedRead.exact == .none && wr17MixedRead.intent == RoutingIntent()',
          'wr17MixedInput.serviceTierReading == nil && wr17MixedInput.serviceTierRefusal == nil')),
      "8t WR17 L41(a): mixed ordinary and suffixed occurrence pins both typed UTF-16 ranges and the plain read")
_8t_prefilter = section(BUILDER, "private static func heldMaskQuotes(", "private static let heldSuffixTail")
check("adjacent(unmasked, entry.version, $0)" in _8t_prefilter and "adjacent(visible, entry.version, $0)" in _8t_prefilter and
      "let unmasked = rawUnits ?? Array(units)" in _8t_prefilter and
      "let visible = maskedUnits ?? Array(masked.unicodeScalars)" in _8t_prefilter and
      "scalars[from...].starts(with: digits)" in _8t_prefilter and
      "heldMaskQuotes(body, known: known)" in _8t_prefilter and
      not any(word in _8t_prefilter for word in ("NSRegularExpression", "RIPattern", ".regularExpression", "RoutingIntent.netBody(")),
      "8t L26c: qualify by raw or mask-exposed adjacency, without regex")
_8t_ceiling_steps = (
    "let v2 = RoutingIntent.parseV2(text, knownModelIDs: knownModelIDs)",
    "if v2.exactModel != nil || v2.modelFamily != nil { return true }",
    "let unblanked = RoutingIntent.parse(text)",
    "guard unblanked.exactModel != nil || unblanked.modelFamily != nil else { return false }",
    "guard let scan = RCCNativeCatalogBuilder.heldNameScan(text, known: knownModelIDs) else { return true }",
    "if CorrectionReading.heldCause(explained.reason, scan, known: knownModelIDs) != nil { return true }",
    "let legacy = RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))",
    "return legacy.exactModel != nil || legacy.modelFamily != nil",
)
check(all(step in _8t_model_binds for step in _8t_ceiling_steps) and
      all(_8t_model_binds.find(a) < _8t_model_binds.find(b) for a, b in zip(_8t_ceiling_steps, _8t_ceiling_steps[1:])) and
      _8t_model_binds.count("return true") == 3 and
      "8t WR5 L23 two-family cancellation" in FIXTURE and
      'id: "f52-S1-N4"' in FIXTURE and 'id: "h55-S1-N4"' in FIXTURE,
      "8t WR5 L23: installed coupling is a ceiling before held cause or blanked legacy fallback")
_8t_mention = section(READER, "private static func verifiedMention(", "private static func runScope(")
_8t_raw_offsets = section(READER, "private struct RawOffsets {", "static func heldHead(")
_8t_mention_steps = (
    "let literal = RIPattern(full).matches(remaining).map(\.range)",
    "func tryMention(_ range: NSRange, spelling: String? = nil) -> String?",
    "seen.insert(range).inserted",
    "checkedText.insert(Array(displayed.utf16)).inserted",
    "ns.range(of: displayed, options: .literal) == range",
    "let suffix = NSRange(location: range.location + 1",
    "guard ns.range(of: displayed, options: .literal, range: suffix).location == NSNotFound",
    "let send = ns.replacingCharacters(in: range, with: mention)",
    "ExampleCandidate(text: send, paths: paths, id: nil, effort: nil, tier: nil)",
    'guard verifiedExample([candidate], input: input, remaining: "") != nil else { return nil }',
    "let edit = korean",
    "for range in literal {",
    "if let advice = tryMention(range) { return advice }",
    "if let scan = B.heldNameScan(remaining, known: known)",
    "let offsets = RawOffsets(remaining)",
    "guard literal.isEmpty || spelling != model else { continue }",
    "offsets.span(name.range), let advice = tryMention(range, spelling: spelling)",
)
check(all(step in _8t_mention for step in _8t_mention_steps) and
      all(_8t_mention.find(a) < _8t_mention.find(b) for a, b in zip(_8t_mention_steps, _8t_mention_steps[1:])) and
      "_ = tryMention" not in _8t_mention and
      "8t WR6 spelled head beside quoted ID" in FIXTURE and
      "assertMention(aliasInput, text: aliasEdit.kept.joined(separator: quotedID)," in FIXTURE and
      "8t WR5 L24 unique directive with duplicate ID" in FIXTURE and "8t WR5 L24 repeated displayed span" in FIXTURE,
      "8t WR6/10 L24/L32a: lazy literal and spelled spans still require a unique raw display and verify its composed mention")
check("let spellingLimit = 8" in _8t_mention and
      "guard checkedText.count < spellingLimit, checkedText.insert(Array(displayed.utf16)).inserted," in _8t_mention and
      _8t_mention.count('if checkedText.count == spellingLimit { return "" }') == 2 and
      all(f'{step}\n{indent}if checkedText.count == spellingLimit {{ return "" }}' in _8t_mention
          for step, indent in (
              ("if let advice = tryMention(range) { return advice }", " " * 12),
              ("if let range = offsets.span(name.range), let advice = tryMention(range, spelling: spelling) { return advice }", " " * 16),
          )),
      "8t WR16 robust-1: one eight-distinct-spelling budget across both searches, stopping before further replays")
_8t_nfc_row = section(FIXTURE, "let nfcAlias =", 'for language in ["ko", "en"] {')
check("for character in text" in _8t_raw_offsets and "slice.precomposedStringWithCanonicalMapping.lowercased().utf16.count" in _8t_raw_offsets and
      "displayed.precomposedStringWithCanonicalMapping.lowercased() != spelling" in _8t_mention and
      "let start = offset(range.location), let end = offset(NSMaxRange(range))" in _8t_raw_offsets and
      "substring(to:" not in _8t_raw_offsets and "rawMentionSpan(" not in READER and "rawSuffix(" not in READER and
      "scan.body.utf16.count" not in _8t_mention and
      'lane: "after"' in _8t_nfc_row and 'lane: "before"' in _8t_nfc_row and
      r"cafe\u{0301}" in _8t_nfc_row and '"이제".decomposedStringWithCanonicalMapping' in _8t_nfc_row and
      "sentence.contains(expectedEdit)" in _8t_nfc_row and
      "assertMention(source, text: edit.kept.joined(separator: quotedID)," in _8t_nfc_row,
      "8t WR7/10 L32a: map raw alias and bracket offsets once; keep both NFC fixtures and exact replays")
_8t_wr10_outcome = section(READER, "static func heldOutcome(", "struct HeldRefusal:")
_8t_ri_source = (ROOT / "Sources/OS1Context/RoutingIntent.swift").read_text()
_8t_effort_scope = section(_8t_ri_source, "private static func parseDetailed(", "var familyIntents = Set<String>()")
_8t_effort_adapter = section(READER, "static func heldHeadEffortInquiry(_ range: NSRange, in ns: NSString) -> Bool {\n",
                             "\n    }\n}")
_8t_effort_pieces = [
    "func after(" + section(_8t_effort_scope, "func after(", "func negated("),
    "func terminates(" + section(_8t_effort_scope, "func terminates(", "// Effort words, longest-first;"),
    "let directive = matches(after(range, 24), directiveAfter)" +
    section(_8t_effort_scope, "let directive = matches(after(range, 24), directiveAfter)", "// Describing a noun"),
]
_8t_inquiry_window = section(_8t_effort_adapter, "func inquiryPrefix() -> String {", "let directive")
check(_code_lines(_8t_inquiry_window) == [
      "let end = range.location",
      "var start = end",
      "if start > 0, ns.character(at: start - 1) == 0x0A { start -= 1 }",
      "while start > 0 {",
      "switch ns.character(at: start - 1) {",
      "case 0x2E, 0x21, 0x3F, 0x0A, 0x2C:",
      "return ns.substring(with: NSRange(location: start - 1, length: end - start + 1))",
      "default: start -= 1",
      "}",
      "}",
      "return ns.substring(to: end)",
      "}",
      ],
      "8t WR16 robust-2: scan backwards to the final prefix separator once, retaining the trailing-LF dollar-anchor case")
_8t_installed_inquiry = " ".join(_8t_effort_pieces) + " return inquiry && !directive"
check(_8t_installed_inquiry.count("matches(before(range, range.location),") == 2 and
      " ".join(_code_lines(_8t_effort_adapter.replace("func inquiryPrefix() -> String {" + _8t_inquiry_window, ""))) ==
      " ".join(_8t_installed_inquiry.replace("let inquiry =", "let prefix = inquiryPrefix() let inquiry =")
               .replace("matches(before(range, range.location),", "matches(prefix,").split()) and
      "(inquiry && !directive)" in _8t_effort_scope and
      all(r'[^.!?\n,]{0,48}$"#' in line and r'[.!?\n,]\s*' in line
          for line in (_8t_ri_source.split("static let " + name + " = ", 1)[1].splitlines()[0]
                       for name in ("inquiryBefore", "auxiliaryBefore"))),
      "8t L39/L40(d): installed inquiry predicate, offsets and bounds; both end-anchored prefix probes use its window")
_8t_speed_question = section(_8t_sti_source, "static func speedQuestion(", "static func s1Range(")
check(r'matches(sentence(of: range, in: ns), #"\?"#)' in _8t_speed_question and
      "if speedQuestion(occurrence.range, in: ns) { unread += 1; continue }" in _8t_sti_source,
      "8t L39 INQUIRY/speed: one unchanged question test shared by TierReader and HEAD")
check(all(token in _8t_head for token in (
          "let word = setting.range(at: 2)",
          "let closer = setting.range(at: 4)",
          "let listStart = closer.location == NSNotFound ? NSMaxRange(word) : NSMaxRange(closer)",
          "guard !heldList.test(ns.substring(from: listStart)) else { return nil }",
          "let range = NSRange(location: start + word.location, length: word.length)",
          "let inquiry = setting.range(at: 3).location != NSNotFound",
          "? ServiceTierIntent.speedQuestion(range, in: body)",
          ": RoutingIntent.heldHeadEffortInquiry(range, in: body)",
          "guard !inquiry else { return nil }", "if heldHeadSuffix.test(rest)")) and
      all(token not in READER for token in ("heldWH", "heldFamilyInquiry", "heldDetachedFamilyInquiry", "heldInquiryTopic", "heldListTail")),
      "8t L39 HEAD dispatch: test the actual setting in its original clause; no detached, family or topic heuristics")
check(_8t_wr10_outcome.count("effort: holdEffort()") == 2 and "RoutingIntent.parse(raw)" not in _8t_wr10_outcome and
      "holdEffort: heldCarry()" in _8t_v1 and
      "holdEffort: @autoclosure () -> String?" in _8t_wr10_outcome and
      "segments[segments.startIndex..<index].lazy.compactMap { RoutingIntent.parse($0).effort }.first" in _8t_walk and
      "holdEffort: newerEffort() ?? originalCarry(), input: source" in _8t_walk and
      "blanked == unblanked ? blanked : nil" in READER and
      "lb.effort = CorrectionReading.cappedEffort(lb.effort, unblanked: heldLegacyEffort())" in _8t_v1,
      "8t WR10 L36(d): held advice uses speed-free effort; both blank readers preserve the unblanked ceiling")
_8t_held_sentence = section(READER, "static func heldSentence(", "static func heldClauses(")
check(_8t_wr10_outcome.count("effort: holdEffort(), tier: input.serviceTierReading") == 2 and
      not re.search(r'\b(?:let|var)\s+(?:effort|tier)\b(?=\s*[:=])', _8t_held_sentence) and
      "let level = effort.flatMap { B.offeredEfforts(id, input).contains($0) ? $0 : nil }" in _8t_held_sentence and
      'if let effort, level == nil {' in _8t_held_sentence and
      'notOffered(id, effort: effort, tier: nil' in _8t_held_sentence and
      'notOffered(id, effort: level == nil ? effort : nil, tier: tier' in _8t_held_sentence and
      'runAdvice(commandID, id: id, effort: effort, tier: tier' in _8t_held_sentence and
      'retainedSettings(advice, effort: effort, tier: tier' in _8t_held_sentence,
      "8t WR12 A4/L36(d): held advice uses only reader-supplied effort and tier, never the HEAD lexeme as a setting")
check('8t WR11 A1 colon task holds on wrong tile' in FIXTURE and
      "directiveReading.exact == .refused(directiveCopy)" in FIXTURE and
      "must not reach the Claude pool" in FIXTURE and
      "replaySnapshotRuns([fixedRun(baseEN, on: crossPaths)], sentence: directiveCopy," in FIXTURE and
      all(f'8t WR11 A2 conjunction after {mark}' in FIXTURE for mark in ("comma", "colon")) and
      '8t WR11 B1 setting branch Korean closer' in FIXTURE and 'for particle in ["로", "으로"]' in FIXTURE,
      "8t WR11 A1/A2/B1: hold and replay the directive; retain both joined-list and Korean closer controls")
check('8t WR11 A3 bare priority does not supply Fast' in FIXTURE and
      'unreadInput.serviceTierReading == nil' in FIXTURE and '!unreadCopy.contains("Fast")' in FIXTURE and
      'text: fableBase + " " + unreadBody' in FIXTURE and
      'fixture.speed.tier == nil && scope == [ownPath] && !sentence.contains("Standard")' in FIXTURE and
      'standard.speed.tier == nil && commandQuotes(sentence) == [fallback]' in FIXTURE,
      "8t WR11 A3: unread Fast/Standard stay absent")
_8t_wr14_directives = section(FIXTURE, '"8t WR12 A1 whole-word task after colon"', '"8t WR11 A2 conjunction after comma"')
check(all(token in _8t_wr14_directives for token in (
          "8t WR12 A3 hyphenated task after colon", "8t WR13 A1 task noun after colon", "Claude otherwise runnable",
          "case .refused(let sentence) = reading.exact", "source.serviceTierReading == nil", "catch B.Failure.intentUnresolved",
          "replaySnapshotRuns([fixedRun(baseEN, on: crossPaths)]", "spans(body, dropping: [], label: label)")),
      "8t L39 WR12 A1/A3 and WR13 A1: wrong-tile directives refuse and replay the fixed nil-setting RUN")
_8t_wr14_plain = section(FIXTURE, '("8t WR11 A2 conjunction after comma"', "func assertWR16Plain(")
check(all(token in _8t_wr14_plain for token in (
          '"8t WR11 A2 conjunction after colon"', '"8t WR13 A3 slash-separated efforts"',
          r'\(sol) standard, and low/high,', '"8t WR19 grammar-1 slash before second speed"',
          'for join in ["and", "or", "vs", "versus", "또는", "혹은", "이나", "나", "랑", "이랑", "하고", "와", "과"]')) and
      _8t_wr14_plain.count("guard let output = catalog(source, label)") == 2 and
      _8t_wr14_plain.count("reading.exact == .none && reading.intent == RoutingIntent()") == 2 and
      _8t_wr14_plain.count("output.serviceTier == nil && nonlocal(output).count > 1") == 2,
      "8t L39/L43(b): keep plain composed catalogs for the closed joiners, slash before speed and slash after effort")
_8t_wr16_lists = section(FIXTURE, "func assertWR16Plain(", "// These notices/lists")
check(all(token in _8t_wr16_lists for token in (
          '"regress-1 fast"', '"regress-1 colon"', '"regress-1 effort"', '"regress-1 three items"', '"grammar-1 priority"',
          'for closer in ["로", "으로"]',
          ('for connector in [",", ":", "/", " and", " or", " vs", " versus", " 또는", " 혹은",\n'
           '                          " 이나", " 나", " 랑", " 이랑", " 하고", " 와", " 과", ", 혹은"]'),
          r'assertWR16Plain("\(sol) standard\(closer)\(connector) priority로',
          "guard let output = catalog(source, label)", "reading.exact == .none && reading.intent == RoutingIntent()",
          "source.serviceTierReading == nil && source.serviceTierRefusal == nil",
          "output.serviceTier == nil && nonlocal(output).count > 1")) and
      "8t WR16 grammar-1 Hangul boundary control" in FIXTURE,
      "8t L40(a/b): regress-1 and grammar-1/2 must replay plain on every fixture branch; keep Hangul control")
_8t_wr14_limits = section(FIXTURE, "// These notices/lists", "let unreadEffortLabel = ")
check(all(token in _8t_wr14_limits for token in (
          "8t WR10 tier-3 inquiry without question mark", "8t WR11 A1 complete inquiry word",
          "8t WR12 A2 qualified conjunction after comma", "8t WR13 A1 leading family topic control",
          "8t WR13 A2 detached availability note", "8t WR14 unlisted conjunction", "8t WR14 effort request with question mark",
          "case .refused(let sentence) = reading.exact", "commandQuotes(sentence) == [expected.prefix]",
          "catch B.Failure.intentUnresolved", "replaySnapshotRuns([expected]", "spans(body, dropping: [], label: label)")),
      "8t L39 declared limits and effort-request control: required hold, no setting or deletion, whole-body RUN")
_8t_wr14_inquiry = section(FIXTURE, "let wr10Plain:", "let directiveLabel = ")
check(all(token in _8t_wr14_inquiry for token in (
          '("tier-3",', '("tier-3 English speed question",', '("WR14 effort question",',
          "guard let output = catalog(source, label)", "reading.exact == .none && reading.intent == RoutingIntent()",
          "source.serviceTierReading == nil && source.serviceTierRefusal == nil",
          '"8t WR10 tier-3 exact tuple variant"', '"8t WR11 lead exact tuple inquiry"',
          'assertRun(source, model: sol, effort: "xhigh", tier: nil')),
      "8t L39 inquiry controls: plain on genuine speed/effort questions; preserve inherited exact tuple Xhigh")
_8t_wr14_examples = section(FIXTURE, 'let dropEffort:', "let plain: Set<String> = ")
check('let carryEffort: [String: String] = ["FW1-N2": "high", "I-N1": "max"]' in _8t_wr14_examples and
      all(token in _8t_wr14_examples for token in (
          'let noCarryHead = row.kind == "CR2-N14"', 'runs == [base] && effort == nil && tier == nil',
          '!sentence.contains("필요하면 따로 지정")', 'assertRun(sent, model: model, effort: expected.effort, tier: expected.tier',
          'let corrected = canCorrect && (noCarryHead || correctionPaths.allSatisfy',
          'corrections == (corrected ? [correction] : [])',
          'assertRun(resend(source, text: nextText, tile: path), model: model, effort: effort, tier: nil')) and
      all(f'.init(id: "{row}-CR2-N14"' in FIXTURE for row in ("63a", "62s", "f52", "h55")),
      "8t L39 B1: four CR2-N14 rows require base/no note and nil-effort eligible correction, with full replays")
_8t_wr14_panel_settings = section(FIXTURE, '("Korean Max",', "let reachLabel = ")
check(all(token in _8t_wr14_panel_settings for token in (
          '("English Low",', '("6.2 Astra",', '("6.3 Astra",', '("hyphenated",', '("uppercase",',
          "RoutingIntent.parse(blank).effort == exposed", "reading.exact == .none && reading.intent == RoutingIntent()",
          "label + \" no invented Ultra\"", "label + \" composed speed-only RUN\"", "label + \" composed base RUN\"")),
      "8t L36(d) panel variants: keep the effort ceiling and replay speed without adding Ultra")
_8t_wr14_distinct = section(FIXTURE, "let distinctAliases =", "let wr16DistinctLabel = ")
check(all(token in _8t_wr14_distinct for token in (
          "(0..<400).map", "(0..<9).map", "sentQuotes(sentence) == [baseEN]",
          'text: baseEN + " " + distinctBody', "effort: nil, tier: nil")),
      "8t L24/L32: distinct-spelling control requires a full RUN and no invalid mention edit")
_8t_wr16_effort = section(FIXTURE, 'let wr16EffortLabel =', 'let wr16ScopeLabel =')
check(all(token in _8t_wr16_effort for token in (
          'RoutingIntent.parse(wr16Original).effort == "high"', 'RoutingIntent.parse(wr16Followup).effort == "low"',
          "commandQuotes(wr16EffortMessage) == [wr16Correction, lowEN]",
          "ExecutionSteering.continuation(original: wr16Request, correction: wr16Correction)",
          'for tile in [codex, "auto"]', 'effort: "low", tier: nil',
          'replaySnapshotRuns([fixedRun(lowEN, on: [codexPath], effort: "low")]', 'wr16Original + "\\n\\n" + wr16Followup')),
      "8t L40(c): the amended hold shows only Low ways; replay the full correction and fresh body")
_8t_wr16_r4 = section(READER, "static func notOffered(", "static func heldSentence(")
_8t_wr16_scope = section(FIXTURE, 'let wr16ScopeLabel =', 'let r4FastLabel =')
check(all(token in _8t_wr16_r4 for token in (
          "if base.paths.allSatisfy({ option.paths.contains($0) })",
          'guard let path = option.paths.first(where: { $0.marked || $0.tile != "auto" }) else { return nil }',
          "destinationScope(path, amendment: amendment, korean: korean)",
          'return "붙이거나 " + alternativeScope + option.quoted + "처럼 보내 줘."')) and
      all(token in _8t_wr16_scope for token in (
          'commandQuotes(wr16ScopeMessage) == [baseKO, lowKO]', 'dropping: [wr16ScopeDrop]',
          '!exampleBinds(resend(wr16ScopeInput, text: baseKO + " " + wr16ScopeLedger.remaining, tile: codex)',
          'replaySnapshotRuns([fixedRun(baseKO, on: [autoScopes[1]]), codexLow]')),
      "8t L40(e): alternative inherits only verified paths or names its own; require separate composed RUN scopes")
_8t_wr16_cost = section(FIXTURE, 'let wr16DistinctLabel =', 'let maskText =')
_8t_legacy_effort_gate = section(READER, "private static let installedEffortPatterns", "static func blanked(")
_8t_wr52_effort = section(_8t_v1, "func heldEfforts(model:", "let reading = CorrectionReading.exactReading")
check("RoutingIntent.effortWords.map { RIPattern($0.pattern) }" in _8t_legacy_effort_gate and
      "let value = text.precomposedStringWithCanonicalMapping.lowercased()" in _8t_legacy_effort_gate and
      "return installedEffortPatterns.contains { $0.test(value) }" in _8t_legacy_effort_gate and
      "let parsed = RoutingIntent.parse(input.request)" in _8t_v1 and
      "let l = hasInstalledEffortWord(installed)" in READER and
      "? (installed == speedFree ? legacy() : RoutingIntent.parse(installed).effort) : nil" in READER and
      "CorrectionReading.heldEfforts(raw: rawRequest, speedFree: input.request, input: source," in _8t_wr52_effort and
      "return (whole, legacy())" in _8t_v1 and
      _8t_v1.count("heldBinding(model: model, legacy: pair.legacy, v2: pair.v2") == 2 and
      _8t_wr10_outcome.count('guard !input.heldExampleProbe else { return .hold("") }') == 3,
      "8t WR52: no legacy family walk for a held effort with no installed token; probe holds do not render or read carry")
_8t_text_names = section(BUILDER, "static func textNames(", "struct HeldName")
check('if let normalBody, let maskedBody, normalBody.contains("```") {' in _8t_text_names and
      "return names(maskedBody()) || names(normalBody)" in _8t_text_names and
      "return names(normalBody ?? text.precomposedStringWithCanonicalMapping.lowercased()) ||" in _8t_text_names and
      "names(maskedBody?() ?? RoutingIntent.netBody(text, knownModelIDs: known))" in _8t_text_names,
      "8t WR52: a visible name in the held scan avoids rewriting fenced aliases; a masked miss keeps raw evidence")
check(all(token in _8t_wr16_cost for token in (
          "(0..<2_048).map", "(0..<11).map", "_ = try B.build(wr16DistinctInput)",
          "let elapsed = ProcessInfo.processInfo.systemUptime - wr16DistinctStart",
          'elapsed < wr10Seconds, wr16DistinctLabel + " bounded build"', "sentQuotes(wr16DistinctMessage) == [baseEN]",
          'text: baseEN + " " + wr16DistinctBody')),
      "8t L40(d): keep the timed distinct-alias build and its full base replay")
_8t_wr17_stress = section(_8t_wr16_cost, "let wr16InquiryLabel =", "// L42:")
_8t_wr17_replay = _8t_wr16_cost.split("let wr17ReplayLabel =", 1)[1]
check(all(token in _8t_wr17_stress for token in (
          r'wr16InquiryBody = sol + String(repeating: "\n", count: 30_000) + wr16InquiryTail',
          'B.v1Reading(wr16InquiryInput, outputLanguage: "en")', 'wr16InquiryTime < wr10Seconds',
          'wr16InquiryRead.intent == RoutingIntent()', 'commandQuotes(sentence) == [baseEN] && !sentence.contains("Set reasoning")',
          'exampleBinds(resend(wr16InquiryInput, text: baseEN + " " + wr16InquiryBody, tile: codex)',
          'model: sol, language: "en"')) and
      not any(token in _8t_wr17_stress for token in ("replaySnapshotRuns(", "assertRun(", "B.build(", "catalog(")) and
      all(token in _8t_wr17_replay for token in (
          r'wr17ReplayBody = sol + String(repeating: "\n", count: 64) + wr16InquiryTail',
          'wr17ReplayInput = make(wr17ReplayBody, tile: codex).value',
          'B.v1Reading(wr17ReplayInput, outputLanguage: "en")', 'wr17ReplayRead.intent == RoutingIntent()',
          'commandQuotes(sentence) == [baseEN] && !sentence.contains("Set reasoning")',
          'replaySnapshotRuns([englishBase], sentence: sentence, source: wr17ReplayInput,',
          'ledger: spans(wr17ReplayBody, dropping: [], label: wr17ReplayLabel)',
          'defaultPaths: [codexPath], language: "en"')),
      "8t WR17 L42: preserve the timed long reader and its full readback; catalog the entire short twin only")
_8t_wr19_cap = section(READER, "static func heldEfforts(", "private static let installedEffortPatterns")
_8t_wr19_installed = section(_8t_sti_source, "private static func installedModelBinds(", "/// S1/T3's binding condition")
_8t_wr19_read = section(_8t_sti_source, "public static func read(", "static func analyze(")
_8t_wr19_analyze = section(_8t_sti_source, "private static func analyze(", "/// T5 (S7-L5, S7-L39)")
_8t_wr19_effort_fixture = section(FIXTURE, 'let wr19Haiku =', 'for (tile, model, provider) in')
check(_8t_wr19_installed == (
          "_ text: String, knownModelIDs: Set<String>) -> Bool {\n"
          "        let v2 = RoutingIntent.parseV2(text, knownModelIDs: knownModelIDs)\n"
          "        if v2.exactModel != nil || v2.modelFamily != nil { return true }\n"
          "        let legacy = RoutingIntent.parse(text)\n"
          "        return legacy.exactModel != nil || legacy.modelFamily != nil\n    }\n\n    ") and
      "read(request, knownModelIDs: knownModelIDs, heldCoupling: true)" in _8t_wr19_read and
      "read(request, knownModelIDs: knownModelIDs, heldCoupling: false," in _8t_wr19_read and
      "splitContinuation: !originalSegment" in _8t_wr19_read and
      _8t_wr19_read.count("knownModelIDs: knownModelIDs, heldCoupling: heldCoupling)") == 2 and
      _8t_wr19_analyze.count("bindsModel(without)") == 2 and
      "input.heldSpeed.installedText(raw, known: ids, originalSegment: originalSegment)" in _8t_wr19_cap and
      "return (l, cappedEffort(v, unblanked: l))" in _8t_wr19_cap and
      "heldEfforts(raw: rawOriginal(), speedFree: segment, input: source, known: known," in _8t_walk and
      "exactModel: model, originalSegment: true, legacy: { words.effort })" in _8t_walk and
      _8t_walk.count("heldBinding(model: model, legacy: pair.legacy, v2: pair.v2") == 2 and
      _8t_v1.count("heldBinding(model: model, legacy: pair.legacy, v2: pair.v2") == 2 and
      all(token in _8t_wr19_effort_fixture for token in (
          '"Haiku joined"', '"Fable front word"', '"Fable hyphenated"', '"original segment"', '["claude", codex, "auto"]',
          'RoutingIntent.parse(raw).effort == "ultra"', 'RoutingIntent.parse(bare).effort == nil',
          'source.intentText == nil && source.serviceTierReading == nil', '!sentence.contains("\'ultra\'")',
          'commandQuotes(sentence) == (amendment ? [next] : [])', 'wr19ExpectedRun([(lead, nil, nil)]')),
      "8t WR19 L43(a): exact installed predicate drives only the speed-free effort cap; pin fresh and amendment witnesses")
_8t_wr19_slash = section(FIXTURE, '("8t WR14 slash-separated speeds"', '// These notices/lists')
check(all(token in _8t_wr19_slash for token in (
          'WR19 grammar-1 comma', 'WR19 grammar-1 Korean closer', 'WR19 grammar-1 colon', 'WR19 grammar-1 Standard',
          'WR19 grammar-1 wrong tile', 'case .refused(let sentence) = reading.exact',
          'commandQuotes(sentence) == [expected]', 'catch B.Failure.intentUnresolved', 'wrongTile ? crossPaths : [codexPath]',
          'replaySnapshotRuns([fixedRun(expected, on: paths)]', 'spans(body, dropping: [], label: id)',
          'wr19CheckMention(sentence, source: source, body: body, model: sol')),
      "8t WR19 L43(b): the WR14 slash-tail reversal and all new strict heads require the complete RUN")
_8t_wr19_template = section(FIXTURE, 'for (tile, model, provider) in', 'let wr19SpeedDrop =')
check("v1Reading(probe, outputLanguage: outputLanguage, onBlankOriginal: nil, continuation: thread," in _8t_constraint and
      "onOutOfScopeOriginalEffort: { originalEditEffort = $0 }" in _8t_constraint and
      "exactEffort = reading.exact == .outOfScope(model) ? originalEditEffort : nil" in _8t_constraint and
      _8t_walk.count("if newer == nil { onOutOfScopeOriginalEffort?(originalHeldEfforts(model: model).v2) }") == 2 and
      "onOutOfScopeOriginalEffort" not in _8t_walk.split("switch ModelCorrection.readCorrection(", 1)[1] and
      "effort = reading.exact == .outOfScope(model) ? reading.intent.effort : nil" in _8t_constraint and
      "segments.dropLast()" not in _8t_constraint and
      all(token in _8t_wr19_template for token in (
          '[(codex, fable, "claude"), ("claude", sol, codex)]', '["high" as String?, nil]',
          'read.exact == .outOfScope(model) && read.intent.effort == effort',
          'RoutingIntent.parse(correction).effort == nil', 'catch B.Failure.explicitConstraintUnavailable(let blocked)',
          'commandQuotes(sentence) == (run.map { [$0.prefix] } ?? [])',
          '!sentence.contains("reasoning: low,")', 'replaySnapshotRuns(run.map { [$0] } ?? []')),
      "8t WR19 L43(c): reuse the out-of-scope reading; test High and unset on both tiles without original Low")
_8t_wr19_timed = section(FIXTURE, 'let wr19FrontLabel =', 'let maskText =')
check(r')\s*+,?\s*+)?(?:gpt|claude)-' in _8t_retry_edit and
      r'#"\s*+[:=]\s*+"#' in _8t_retry_edit and
      _8t_sti_source.count(r'#"(?<!\s)\s++$"#') == 2 and
      all(token in _8t_sti_source for token in (r'^\s*+[,;:]?\s*', r'\s*+(?:을|를)?\s*(켜|꺼)', r'^\s*+(?:는|은|를|을)?\s*')) and
      all(token in _8t_wr19_timed for token in (
          'String(repeating: " ", count: 32_000)', 'wr19FrontElapsed < wr10Seconds',
          'B.v1Reading(wr19FrontInput, outputLanguage: "en")', 'wr19FrontRead.exact == .none',
          'wr19FrontRead.intent == RoutingIntent()', 'nonlocal(output).count > 1')),
      "8t WR19 L43(d): possessive retry and speed separators, linear trailing-space lookup, timed plain mention")
_8t_wr19_both = section(FIXTURE, 'let wr19SpeedDrop =', '// WR20 S1:')
_8t_wr19_keep = section(FIXTURE, 'let wr19Astra =', 'let wr16ScopeLabel =')
_8t_wr19_run_advice = section(READER, 'private static func runAdvice(', 'private static func retainedSettings(')
check("notOffered(model, effort: unsupported, tier: refusedTier" in _8t_exact_effort and
      "let refusedTier = keepTier == nil ? input.serviceTierReading : nil" in _8t_exact_effort and
      "effort: level == nil ? effort : nil, tier: tier" in _8t_held_sentence and
      "effort.map { [$0] } ?? [], tier: tier" in _8t_wr16_r4 and
      "edit.complete = edit.complete && !speedCuts.isEmpty && !effortCuts.isEmpty && allUnique" in _8t_retry_edit and
      "guard edit.complete else" in _8t_wr16_r4 and
      "let refusedEffort = effort.flatMap" in _8t_wr16_r4 and
      all(token in _8t_wr19_both for token in (
          '[("hold", "", false), ("bind", "로,", false), ("amendment hold", "", true)]', 'direct.words.exactIDSetting',
          'original + "\\n\\n" + followup',
          'source.serviceTierReading == STI.ultrafast', 'sentence.contains("Ultrafast")',
          'dropping: [wr19SpeedDrop, effortDrop]', 'commandQuotes(sentence) == [base, low]',
          'fixedRun(low, on: [claudePath], effort: "low")')),
      "8t WR19 L43(e): R4 bind and head/hold retain both refusal reasons; the retry must remove both before readback")
_8t_wr20_directive = section(_8t_retry_edit, "if !speedCuts.isEmpty, effortCuts.isEmpty, efforts.count == 1,",
                             "let allUnique = edit.remove(speedCuts + effortCuts)")
check(all(token in _8t_wr20_directive for token in (
          'RoutingIntent.effortWords.first(where: { $0.effort == effort })?.pattern',
          r'(?im)^[ \t]*+(use[ \t]++(?:', r')[ \t]++',
          'RoutingIntent.reasoningContext +', r'\.?)[ \t]*+$',
          'directive.count == 1', 'let range = match.range(at: 1)',
          '!ServiceTierIntent.inside(range, quoted)', 'RoutingIntent.parse(ns.substring(with: range)).effort == effort',
          'effortCuts.append(range)')) and
      "guard edit.complete else" in _8t_wr16_r4 and
      "remaining: edit.remaining" in _8t_wr16_r4,
      "8t WR20 S1: a single unquoted installed effort directive goes through unique two-drop removal and composed verification")
_8t_wr20_fixture = section(FIXTURE, '// WR20 S1:', '// WR20 A1 / L47:')
check(all(token in _8t_wr20_fixture for token in (
          'for duplicate in [false, true]', 'direct.words.exactIDSetting', 'fixture.speed.tier == STI.ultrafast',
          'RoutingIntent.parse(speedFree).effort == "ultra"', 'catch B.Failure.intentUnresolved',
          'spans(body, dropping: [wr19SpeedDrop, directive]', 'ledger.remaining == wr19Haiku + task',
          'commandQuotes(sentence) == [base, low]', 'replaySnapshotRuns([fixedRun(base, on: [claudePath])',
          'fixedRun(low, on: [claudePath], effort: "low")',
          'commandQuotes(sentence).isEmpty && !sentence.contains("부분만 빼 줘.")')),
      "8t WR20 S1: exact bind requires both literal drops and both full Claude resends; duplicates show no RUN")
check("let read = RoutingIntent.parseV2ExactIDs(installed, knownModelIDs: known)" in _8t_wr19_cap and
      "readsEffortAssignment(v, in: installed, known: known) { return (l, v) }" in _8t_wr19_cap and
      _8t_v1.count("heldBinding(model: model, legacy: pair.legacy, v2: pair.v2") == 2 and
      _8t_exact_effort.index("[v2, legacy].compactMap") < _8t_exact_effort.index("if legacy == nil, let v2 { return .success(v2) }"),
      "8t WR20 A1 / L47: preserve explicit net-off effort on identical speed-free input; R4 refusal precedes adoption")
_8t_wr20_assignment = section(FIXTURE, '// WR20 A1 / L47:', 'let wr19Astra =')
check(all(token in _8t_wr20_assignment for token in (
          'wr20Fixture.speed.intentText == wr20Body', 'STI.installedSpeedFreeText(wr20Body,',
          'wr20Direct.words.exactIDSetting', 'wr20Direct.intent.exactModel == wr19Haiku',
          'wr20Direct.intent.effort == "ultracode" && RoutingIntent.parse(wr20Body).effort == nil',
          'for offered in [false, true]', 'source.claudeModels[row].supportedEfforts.append("ultracode")',
          'assertRun(source, model: wr19Haiku, effort: "ultracode", tier: nil',
          'case .refused(let sentence) = reading.exact', 'catch B.Failure.intentUnresolved',
          'Reasoning on \\(wr19Haiku): low, medium, high, xhigh, max.',
          'dropping: [wr20Assignment]', 'commandQuotes(sentence) == [base]',
          'replaySnapshotRuns([fixedRun(base, on: [claudePath])]')),
      "8t WR20 A1 / L47: forbid nil-effort first send, replay exact Claude retry, adopt the same assignment only when offered")
check("retainedEffort: keepEffort, retainedTier: keepTier ?? tier" in _8t_wr19_run_advice and
      "allowBase: false, keepEffort: keepEffort" in _8t_wr16_r4 and
      "remaining: edit.remaining, korean: korean, allowBase: false, keepEffort: keepEffort" in _8t_wr16_r4 and
      all(token in _8t_wr19_keep for token in (
          'for language in ["ko", "en"]', 'commandQuotes(sentence) == [base, fast.prefix]',
          'fixture must have a complete Fast + High candidate',
          'replaySnapshotRuns([fixedRun(base, on: [codexPath], effort: "high")',
          'fixedRun(fast.prefix, on: fast.paths, effort: "high", tier: STI.fast)')),
      "8t WR19 L43(f): both language surfaces keep High on the verified Fast alternative as well as the base")
_8t_chat_scope = section(BUILDER, "static func chatRowsAllowed(", "private static func catalogReadOnly(")
_8t_build_scope = section(BUILDER, "private static func build(_ input: Input, intent:", "let nowMS =")
check("chatRowsAllowed(input, readOnly: catalogReadOnly(input))" in _8t_chat_scope and
      "(readOnly || input.explicitRouteSurfaces != nil) && input.chatLaneEligible && !input.hasMaterialRefs" in _8t_chat_scope and
      _8t_build_scope.count("catalogReadOnly(input)") == 1 and
      "let chatAllowed = chatRowsAllowed(input, readOnly: readOnly)" in _8t_build_scope,
      "8t WR53: catalog row scope and chat admission reuse one complete scope read of the unmodified input")
_8t_wr12_unread = section(FIXTURE, 'let unreadEffortLabel = ', 'let unreadLabel = ')
check(all(token in _8t_wr12_unread for token in (
          "8t WR12 A4 unread persistent", "unreadEffortInput.speed.intentText).effort == nil",
          "knownModelIDs: unreadEffortInput.known).effort == nil", "commandQuotes(sentence) == [baseEN]",
          'replaySnapshotRuns([englishBase]', 'spans(unreadEffortBody, dropping: [], label: unreadEffortLabel)')),
      "8t WR12 A4: unread level keeps the complete original body in a fixed nil-effort RUN")
_8t_wr12_b1 = section(FIXTURE, 'let label = "8t WR4 b1 speed snapshot / "', '// Separate renderer control:')
check(all(token in _8t_wr12_b1 for token in (
          "let fixture = make(original, tile: codex)", "var source = fixture.value",
          'source.codexQuota?.plan = ProviderPlan(key: "codex:plus", source: "fixture")',
          "B.v1Reading(source, outputLanguage: language)", "fixture.speed.tier == nil && fixture.speed.refusal == nil",
          "source.serviceTierReading == nil", "commandQuotes(sentence).isEmpty && sentQuotes(sentence) == [mention]",
          "assertMention(source, text: talk.kept.joined(separator: mention), paths: [codexPath] + autoScopes,",
          "for path in [codexPath, autoScopes[1]]", 'text: (ko ? baseKO : baseEN) + " " + original',
          "sent.serviceTierReading == STI.ultrafast")) and
      not re.search(r'\bsource\.(?:serviceTierReading|serviceTierRefusal|intentText)\s*=(?!=)', _8t_wr12_b1) and
      '8t WR12 B1 injected denial control / ' in FIXTURE,
      "8t WR12 B1: both original inputs reach v1 with the TierReader fields unchanged; prove the fixed no-RUN result")
_8t_wr12_b2 = section(FIXTURE, "// Cases (2) and (3)", "// R4 scope mutants")
check((r'check(commandQuotes(sentence) == expected.map(\.command) &&' "\n"
       '                  sentence.contains("v2가 켜진 Auto 타일에서 「" + expected[1].command) &&' "\n"
       '                  sentence.contains("“reasoning: minimal. ” 부분만 빼 줘."),') in _8t_wr12_b2 and
      all(token in _8t_wr12_b2 for token in (
          "8t R4 case 3: fixed Low on Codex and Minimal on marked Auto with exact drop",
          "for plan in expected {", 'text: plan.command + " " + ledger.remaining', "tile: plan.path.tile, marked: plan.path.marked",
          "model: row.model, effort: plan.effort, tier: nil", "8t R4 case 3: no mention because marked replay still reads Minimal")) and
      "commands.isEmpty" not in _8t_wr12_b2,
      "8t WR12 B2: the R4 case-3 ledger requires both displayed RUNs and replays both independent of the output")
check("let wr10Seconds: TimeInterval = 5" in FIXTURE and
      all(token in FIXTURE for token in ("fencedTime < wr10Seconds", "recordTime < wr10Seconds",
                                         "maskTime < wr10Seconds", "count: 2_000", "try B.build(fencedInput)",
                                         "try B.build(recordInput)")) and
      "checkedText.insert(Array(displayed.utf16)).inserted" in _8t_mention,
      "8t WR10 L36(e): timed composed R1.9 and R1.4 witnesses and no repeated raw uniqueness probe for one spelling")
check(FIXTURE.index("try B.build(recordInput)") < FIXTURE.index("let recordTime =") <
      FIXTURE.index("B.unresolvedIntentMessage(recordInput") and
      FIXTURE.index("B.stage8tHeldPrefilterMatches(maskInput)") < FIXTURE.index("let maskTime =") <
      FIXTURE.index("B.stage8tReaderOperations(maskInput)") and
      "maskTime < wr10Seconds && !maskHit && maskOps.heldRegexScans == 0" in FIXTURE and
      "maskReading.exact == .none && maskReading.intent == RoutingIntent.parse(maskText)" in FIXTURE,
      "8t group repair: time one held build and the no-held prefilter, preserving full-path parity checks")
check("resolvedVersions[number] = resolved" in _8t_scan and
      "let resolved = resolvedVersions[number] ??" in _8t_scan and "guard resolved == model else { continue }" in _8t_scan,
      "8t group repair: repeated aliases share one version resolution without losing any source spans")
_8t_wr10_scopes = section(READER, "private static func freshScopes(", "private static func baseExample(")
check("[[auto, marked], [marked], [ExamplePath(tile: provider)]]" in _8t_wr10_scopes and
      "[auto]" not in _8t_wr10_scopes and "on unmarked Auto" not in READER and
      "namesFreshDestination(advice, input)" in READER and "8t WR10 sentences-2" in FIXTURE,
      "8t WR10 L36(f): marked Auto or a named tile, never a legacy-only fresh Auto resend")
_8t_wr10_conflict = section(READER, "static func twoReadings(", "static func notOffered(")
check("runnableTier($0, model: model, input: input) ? $0 : nil" in _8t_exact_effort and
      _8t_exact_effort.count("keepTier: keepTier") == 2 and _8t_wr10_conflict.count("keepTier: keepTier") == 3 and
      "r4FastRetry.serviceTierReading == STI.fast" in FIXTURE,
      "8t WR10 L36(g): both R4 refusal forms verify with the owner's runnable speed")
check("Array(before)" not in _8t_prefilter and "let before = units[..<i].reversed().drop(while: heldSpace)" in _8t_prefilter and
      "maskedBody: maskedBody" in _8t_scan and "let value = heldMaskQuotes(body, known: known)" in _8t_scan and
      "maxTokenLength + 1 - range.length" in _8t_scan and "covered[name.range.location..<NSMaxRange(name.range)]" in _8t_scan,
      "8t WR10 L36(e,g): bounded quote look-behind, one masked view per scan and linear suffix overlap lookup")
check( 'word == "솔" && hangulSyllable($0)' in _8t_prefilter and "scanned && scan == nil ? input.request : rawRequest" in _8t_v1 and
      _8t_wr10_outcome.index("guard !amendment || supplied != nil") < _8t_wr10_outcome.index("let raw = raw()") and
      "ops.continuationSplits == (amendment ? 1 : 0) && ops.boundaryProjections == 0" in FIXTURE,
      "8t WR10 L36(g): a no-name prefilter hit cannot force the second scan or raw projection")
_8t_rejected_tier = section(FIXTURE, "let rejectedTierText =", "// L24/L32: an unregistered ID")
check(all(token in _8t_rejected_tier for token in (
      'grid.first { $0.id == "62s-E-N1" }!.text',
      "for byPlan in [true, false]", 'source.codexQuota?.plan = ProviderPlan(key: "codex:plus"',
      "source.codexServiceTiers = [sol: [STI.fast]]",
      r'let offeredFast = fixedRun("\(sol) fast로 해줘:", on: [codexPath], tier: STI.fast)',
      'let rejectedTierDrop = " ultrafast"', "spans(rejectedTierText, dropping: [rejectedTierDrop]",
      "let expected = [codexBase, offeredFast]", "commandQuotes(refusal) == [codexBase.prefix, offeredFast.prefix]",
      '!sentQuotes(refusal).contains(where: { $0.contains(" ultrafast로") }) &&',
      r'refusal.contains("다시 보내는 내용에서 “\(rejectedTierDrop)” 부분만 빼 줘.")',
      "replaySnapshotRuns(expected, sentence: refusal, source: source, ledger: ledger,",
      'defaultPaths: [codexPath], language: "ko"')) and
      not re.search(r"\bisEmpty\b|\|\|", _8t_rejected_tier),
      "8t WR8 L28a B6: both denial inventories require the exact edit and base/Fast on Codex, with an all-quote Ultrafast veto")
_8t_unregistered = section(FIXTURE, "// L24/L32: an unregistered ID", "// Explicit per-row outcomes")
check(all(token in _8t_unregistered for token in (
      'for (language, original) in [("ko",', '("en", "Now,',
      "source.profiles.removeAll { $0.model == sol }", "source.codexModels.removeAll { $0.slug == sol }",
      "source.codexNativeIDs?.removeAll { $0 == sol }",
      ".exact == .refused(stem + mention)", "let paths = [codexPath] + autoScopes",
      "spans(original, dropping: [sol], label: label).kept.joined(separator: named)",
      "assertMention(source, text: talk, paths: paths, language: language, label: label)",
      r'let unavailableRuns = ko ? [baseKO, "\(sol) high로 해줘:", "모델: \(sol), 리즈닝: high, 해줘:"]',
      ": [baseEN, highEN]", "for command in unavailableRuns", 'text: command + " " + original',
      "sent.routingIntentPolicyVersion != nil && v2.exactModel != sol",
      "v1.exact != .exact(sol) && v1.intent.exactModel != sol")) and
      not re.search(r"\b(?:if|guard|isEmpty)\b|\|\|", _8t_unregistered),
      "8t WR7 L28a/L32b: bilingual unavailable copy, mandatory composed mention and independent no-RUN replays")
_8t_combined = section(FIXTURE, "let combinedLabel =", "let fieldLabel =")
check(all(token in _8t_combined for token in (
      'let combined = make(combinedText, tile: "claude").value',
      "combined.serviceTierReading == STI.fast", ".exact == .outOfScope(sol)",
      "spans(combinedText, dropping: [], label: combinedLabel)",
      'let combinedRun = fixedRun(combinedHead, on: crossPaths, effort: "high")',
      "commandQuotes(combinedMessage) == [combinedHead]",
      r'combinedMessage.contains("Auto나 Codex 타일에서 새 요청으로 맨 앞에 「\(combinedHead)」")',
      'combinedMessage.contains("속도 Fast는 필요하면 따로 지정해 줘.")',
      '!combinedMessage.contains("부분만 빼 줘")',
      "replaySnapshotRuns([combinedRun], sentence: combinedMessage, source: combined, ledger: combinedLedger,",
      'defaultPaths: crossPaths, language: "ko", label: combinedLabel, retaining: .init(tier: STI.fast)',
      'label: combinedLabel + " isolated High"', 'label: combinedLabel + " explicit Fast control"')) and
      not re.search(r"\b(?:if|guard|isEmpty)\b|\|\|", _8t_combined),
      "8t WR7 L28a/L32c: combined wrong-tile copy requires the composed High RUN without forcing optional Fast")
_8t_field = section(FIXTURE, "let fieldLabel =", "var claudeEarly =")
check(all(token in _8t_field for token in (
      r'let fieldModel = "model: \(sol)"', 'let fieldTask = ", reasoning: high, ',
      "let fieldText = fieldModel + fieldTask",
      'var fieldOnly = make(fieldText, tile: "claude").value',
      "fieldOnly.intentText == nil && fieldOnly.serviceTierReading == nil && fieldOnly.serviceTierRefusal == nil",
      "fieldOnly.serviceTierReading = STI.fast",
      'B.v1Reading(fieldOnly, outputLanguage: "ko").exact == .outOfScope(sol)',
      'B.explicitConstraintMessage(fieldOnly, model: sol, outputLanguage: "ko")',
      "sentQuotes(fieldMessage) == [combinedHead]",
      r'fieldMessage.contains("Auto나 Codex 타일에서 새 요청으로 맨 앞에 「\(combinedHead)」")',
      'fieldMessage.contains("속도 Fast는 필요하면 따로 지정해 줘.")',
      '!fieldMessage.contains("부분만 빼 줘")',
      r'resend(fieldOnly, text: "`\(sol)`" + fieldTask, tile: codex)',
      'B.v1Reading(fieldMention, outputLanguage: "ko").intent.effort == "high"',
      "spans(fieldText, dropping: [], label: fieldLabel)",
      "replaySnapshotRuns([combinedRun], sentence: fieldMessage, source: fieldOnly, ledger: fieldLedger,",
      'defaultPaths: crossPaths, language: "ko", label: fieldLabel, retaining: .init(tier: STI.fast)')) and
      _8t_field.index("fieldOnly.serviceTierReading == nil") < _8t_field.index("fieldOnly.serviceTierReading = STI.fast") <
      _8t_field.index("B.explicitConstraintMessage(fieldOnly,") and
      re.search(r"heldClauses\(model: model, effort: effort, tier: input\.serviceTierReading,\s*input: input,",
                _8t_constraint) is not None and
      not re.search(r"\b(?:if|guard|isEmpty)\b|\|\|", _8t_field),
      "8t WR8 L28a/L32c: pass the tier field without lexical rewriting and replay the required High command on its named paths")
_8t_fixed_replay = section(FIXTURE, "func replaySnapshotRuns(", "let codexPath =")
check(re.search(r"\} else \{ check\(false, label \+ \" missing planned RUN\"\) \}\s+for path in run\.paths \{",
                _8t_fixed_replay) is not None and
      "Set(paths.map(\\.label)) == Set(run.paths.map(\\.label))" in _8t_fixed_replay and
      'assertRun(resend(source, text: run.prefix + " " + ledger.remaining, tile: path.tile, marked: path.marked),' in _8t_fixed_replay and
      "effort: run.settings.effort, tier: run.settings.tier" in _8t_fixed_replay and
      "retainedEffort: retaining.effort, retainedTier: retaining.tier" in _8t_fixed_replay,
      "8t WR7 L25f/L28a: check the printed scope but replay the fixed ledger even when a printed RUN is missing")
_8t_bracket = section(FIXTURE, 'let caseSuffix = sol + "[1M]"', "// Restore both Standard controls.")
_8t_exact_r19 = section(FIXTURE, 'let exactLabel = "8t full held explicit R1.9 snapshot / "', 'let nonheld = "gpt-6.1-sol"')
check("for listing in [nil as String?, caseSuffix.lowercased()] {" in _8t_bracket and
      "B.v1Reading(fixture.value, outputLanguage: \"ko\").exact == .refused(expected)" in _8t_bracket and
      'assertRun(resend(fixture.value, text: command + " " + ledger.remaining, tile: codex),' in _8t_bracket and
      "model: listing ?? sol, effort: nil, tier: nil" in _8t_bracket and
      "assertMention(fixture.value, text: talk.kept.joined(separator: mention)," in _8t_bracket and
      "paths: [ReplayPath(tile: codex)] + autoScopes" in _8t_bracket and
      not re.search(r"\b(?:if|guard)\b|commands\.isEmpty", _8t_bracket),
      "8t WR6 L28a: both B2/S2 inventories pin the full copy and always replay both prescribed ways")
check("check(scopeCopy == (ko ? oldScopeKO : oldScopeEN) + tail, exactLabel)" in _8t_exact_r19 and
      "replaySnapshotRuns([fixedRun(command, on: crossPaths)], sentence: scopeCopy, source: tileOut," in _8t_exact_r19 and
      "assertMention(tileOut, text: mentionEdit.kept.joined(separator: named), paths: [claudePath] + crossPaths," in _8t_exact_r19 and
      not re.search(r"\b(?:if|guard)\b|commandQuotes\(", _8t_exact_r19),
      "8t WR6 L28a: bilingual exact R1.9 freezes the full tail and replays its fixed paths unconditionally")
_8t_fixed_standard = section(FIXTURE, "// Restore both Standard controls.", "// L26a: an isolated Standard prefix")
_8t_fixed_snapshots = section(FIXTURE, "// Restore the bilingual R5 snapshots", "// L24/L32(a): an exact directive")
check("== [base]" in _8t_fixed_standard and "tile: ownPath.tile)" in _8t_fixed_standard and
      "let eligible" not in _8t_fixed_standard and
      "let expected = [codexBase, markedMinimal]" in _8t_fixed_snapshots and
      "row.runs.map(" in _8t_fixed_snapshots and "replaySnapshotRuns(row.runs" in _8t_fixed_snapshots and
      "row.nextCorrection ? [correction] : []" in _8t_fixed_snapshots and
      "row.mention ? [mention] : []" in _8t_fixed_snapshots and
      "snapshotRun(" not in _8t_fixed_snapshots and "exampleBinds(" not in _8t_fixed_snapshots,
      "8t WR5 L28a: restored controls require fixed composed outcomes, not reader-selected expectations")
_8t_verifier = section(READER, "private static func verifiedExample(", "private static func freshScopes(")
check("return candidates.first { candidate in" in _8t_verifier and "candidate.paths.allSatisfy" in _8t_verifier and
      "B.v1Reading(probe)" in _8t_verifier and "B.intentV2(probe)" in _8t_verifier and
      "input.heldSpeed.liveReading(probe.request, known: profileIDs)" in _8t_verifier and
      "speed.tier == candidate.tier" in _8t_verifier and
      "if let qualified = verifiedExample(candidates, input: input, remaining: remaining)" in READER and
      "return verifiedExample(bases, input: input, remaining: remaining)" in READER,
      "8t L24: ordered, path-specific reader probes precede verified fallback")
check('probe.request = candidate.text + (candidate.id == nil || remaining.isEmpty ? "" : " " + remaining)' in _8t_verifier and
      "ExecutionSteering.continuation(original: input.request, correction: candidate.text)" in _8t_verifier and
      "remaining: edit.remaining" in READER and "probe = B.exampleWordInput(probe)" in _8t_verifier and
      "(input.heldExampleInventory?.profiles ?? input.profiles).map" in _8t_verifier and
      "probe.enableRoutingIntentV2 = input.enableRoutingIntentV2" in _8t_verifier and
      "RCCRoutingIntentIngress.versionForNewSubmission(provider: path.tile, request: probe.request," in _8t_verifier and
      "ProviderRequest.directed(probe.request)" in _8t_verifier and
      "ProviderRequest.autoProvider(forExecutionRequest: probe.request, latest: candidate.text)" in _8t_verifier and
      "B.build(" not in _8t_verifier,
      "8t L26a-b: verify the composed resend with fresh path, profile-only speed IDs and lexical R6, not availability")
check("amendment: amendment || !admitsModel(model, input)" in READER,
      "8t round 2 L25b: a speed amendment names a fresh RUN on every scope")
check(FIXTURE.count("try runNamedOnlyGateChecks()") == 1 and
      'for correction in ["Actually, use \\"gpt-6.3\\" astra", "Actually, use `gpt-astra` 6.3", "Actually, use \\"gpt-6.3-as\\"tra"] {' in FIXTURE and
      'let r6Claude = r6Amendment("Actually, use \\"gpt-6.3\\" astra", preference: "claude")' in FIXTURE and
      '8t R6 correction grid: \\(r6Bound) of \\(r6Size) corrections bind gpt-6.3-astra in the correction reader\\n' in FIXTURE and
      'try gate(r6Bound >= 24,' in FIXTURE and
      '_ = B.engagesNamedOnly(m63, value)\n            return RoutingIntent.stage8cComputedReadings() - before\n' in FIXTURE and
      'try gate(r6Hidden.isEmpty,' in FIXTURE and
      FIXTURE.index("try runNamedOnlyGateChecks()") > FIXTURE.index("try gate(r6Hidden.isEmpty,"),
      "8t R6: RCCNativeCatalogBuilderFixture's named-only gate checks hold the R6 rows (partial-quote corrections on "
      "Auto, Codex and Claude, the correction grid line and floor, the reading counts, the grid regression) and run once")
# Release 8t R7 (backend health without named-only models; retires accepted item (e) of release 8r): the host's backend
# health counts its executable Codex models with RCCNativeCatalogBuilder.healthModelCount (a builder helper: the 8r ban
# keeps the gate set's name out of main.swift), which leaves out ModelTiers.namedOnlyGate (a "[...]" suffix is the same
# model). Only that count: the helper has one caller, observedBackendHealth's codexBackend line; the host's other
# availability tests keep the whole catalog (out of 8t). The Swift rows are RCCNativeCatalogBuilderFixture (xii).
_r7_helper = section(BUILDER, "    public static func healthModelCount(_ slugs: [String]) -> Int {\n", "\n    }\n")
check(_code_lines(_r7_helper) ==
      ['slugs.filter { !ModelTiers.namedOnlyGate.contains(ModelTiers.suffixBase($0) ?? $0) }.count'],
      "8t R7: healthModelCount counts the slugs whose suffix base is not in ModelTiers.namedOnlyGate, exactly this 1 code "
      "line")
_r7_health = section(MAIN, "func observedBackendHealth(", "\n}\n")
_r7_call = ("    var codex = BackendHealth.codexBackend(modelCount: RCCNativeCatalogBuilder.healthModelCount("
            "codexCatalog.models.map(\\.slug)), source: codexCatalog.source,\n")
check(MAIN.count(_r7_call) == 1 and _r7_call in _r7_health and _r7_health.count("codexBackend(") == 1 and
      _r7_health.count("modelCount:") == 1 and _r7_health.split(_r7_call, 1)[0].count("codexCatalog") == 1 and
      _code_lines(_r7_health.split(_r7_call, 1)[1]) ==
      ['resetsAt: codexCatalog.quotaResetsAt, executablePresent: (try? findExecutable("codex")) != nil,',
       'window: codexCatalog.quotaWindow)',
       'codex.providerAccountKey = codexCatalog.providerAccountKey',
       'codex.providerUserKey = codexCatalog.providerUserKey',
       'if let quota = codexCatalog.quotaSnapshot, let remaining = quota.effectiveRemaining(accountID: quota.accountID, now: now) {',
       'codex.quota = quota; codex.windowUsedPercent = 100 - remaining',
       'codex.windowResetsAt = quota.limitingReset(accountID: quota.accountID, now: now)',
       '}',
       'return BackendHealth(claude: claude, codex: codex, checkedAt: now)'],
      "8t R7: observedBackendHealth classifies Codex once, with modelCount = healthModelCount of the executable "
      "catalog's slugs (codexCatalog.models), exactly this line; the catalog is not touched before it and the code "
      "lines after it are exactly the committed 9 (no later override of the Codex state)")
_r7_others = [p for p in sorted((ROOT / "Sources").rglob("*.swift"))
              if p.name not in ("RCCNativeCatalogBuilder.swift", "main.swift")]
check(BUILDER.count("healthModelCount(") == 1 and MAIN.count("healthModelCount(") == 1 and len(_r7_others) >= 20 and
      all("healthModelCount" not in p.read_text() for p in _r7_others),
      "8t R7: healthModelCount is defined once and called once (observedBackendHealth); no other host site and no "
      "other source uses it")
check(FIXTURE.count("let counted = B.healthModelCount(slugs)\n") == 1 and
      'let r7Rows: [([String], Int)] = [([m63], 0), ([m63, m63 + "[1m]"], 0), ([], 0), (["gpt-6-astra"], 1),' in FIXTURE and
      "ModelTiers.namedOnlyGate.allSatisfy { B.healthModelCount([$0]) == 0 }" in FIXTURE and
      FIXTURE.index("try runNamedOnlyGateChecks()") > FIXTURE.index("let counted = B.healthModelCount(slugs)\n") >
      FIXTURE.index("try gate(r6Hidden.isEmpty,"),
      "8t R7: RCCNativeCatalogBuilderFixture's named-only gate checks hold the (xii) health-count rows (with and "
      "without gpt-6.3-astra in the list, the raw 8r count, every gate member) and run once")
# 8t R7, after the review (2026-12-13): the two writers around observedBackendHealth never override its Codex state.
# backendHealthRecord touches Codex only in its observedBackendHealth call and when it passes health.codex through (the
# Stage 5 Claude replacement); persistBackendHealth is exactly its committed 12 code lines (retainingQuota is the only
# change before the save). The host self-test row (completionChecks) asserts the count line, the persisted record and the
# fleet flag in Swift.
_r7_record = section(MAIN, "func backendHealthRecord(codex: ActiveCodexCatalog,", "\n}\n")
_r7_persist = section(MAIN, "func persistBackendHealth(_ health: BackendHealth,", "\n}\n")
check(MAIN.count("func backendHealthRecord(") == 1 and MAIN.count("func persistBackendHealth(") == 1 and
      [line for line in _code_lines(_r7_record) if "codex" in line.lower()] ==
      ['var health = observedBackendHealth(claudeCatalog: claude.routable, codexCatalog: codex, workspace: workspace,',
       'health = BackendHealth(claude: usable, codex: health.codex, checkedAt: health.checkedAt)'] and
      [line for line in _code_lines(_r7_record) if "health =" in line] ==
      ['var health = observedBackendHealth(claudeCatalog: claude.routable, codexCatalog: codex, workspace: workspace,',
       'health = BackendHealth(claude: usable, codex: health.codex, checkedAt: health.checkedAt)'] and
      _code_lines(_r7_record)[-1] == 'return health' and
      _code_lines(_r7_persist) ==
      ['url: URL = BackendHealth.defaultURL,',
       'receipts: URL = ClaudeQuotaBackoff.defaultDirectory, now: Date = Date()) -> BackendHealth {',
       'let book = BackendAccounts.load()',
       'let accounts = Dictionary(uniqueKeysWithValues: ["claude", "codex"].map { ($0, BackendAccounts.active(provider: $0, in: book).id) })',
       'let previous = BackendHealth.load(from: url, maxAge: BackendHealth.QuotaSnapshot.retainedMaximumAge + 60, now: now,',
       'invalidateReset: false)',
       'let rejection = ClaudeQuotaBackoff.activeLastAccountRejection(dispatchActiveID: BackendAccounts.claudeReceiptActiveID(in: book),',
       'directory: receipts, now: now)',
       'let merged = health.retainingQuota(from: previous, accountIDs: accounts,',
       'supersededAt: rejection.map { ["claude": $0] } ?? [:], now: now)',
       'try? merged.save(to: url)',
       'return merged'],
      "8t R7: backendHealthRecord and persistBackendHealth never override observedBackendHealth's Codex state "
      "(the record passes health.codex through; persistBackendHealth is exactly its committed 12 code lines)")
_r7_row = '        ("8t R7: backend health counts no named-only model; gpt-6.3-astra alone is no usable Codex", {\n'
_r7_completion = section(MAIN, "    let completionChecks: [(String, Bool)] = [\n", "    let failedCompletionChecks = ")
check(MAIN.count(_r7_row) == 1 and _r7_row in _r7_completion and
      '            let persisted = persistBackendHealth(only, url: receipts.appendingPathComponent("backend-health.json"), receipts: receipts)\n' in _r7_completion and
      '            return !only.codex.usable && !health(["gpt-6.3-astra[1m]"]).codex.usable && !persisted.codex.usable && !flags.codex\n'
      '                && health(["gpt-6-astra", "gpt-6.3-astra"]).codex.usable && health(["gpt-6.2-astra"]).codex.usable\n'
      '        }()),\n' in _r7_completion,
      "8t R7: the host self-test (completionChecks) holds the backend-health row: gpt-6.3-astra alone (also with a "
      "suffix) is no usable Codex in the observed and the persisted record and gets no fleet capacity; other models stay "
      "usable")
# Release 8t R8 (the listed-model coverage fixture, C1, and the day-one truth row, C3 step 1; test only, no rule changes).
# ListedModelCoverageFixture compares the recorded Codex list of 2026-12-12 (stage8s/design1/result-line1.json, decision
# 8T-L6) with ModelTiers, ServiceTiers and Config/production.json; its checker, the recorded list, the allow-list, the
# failure sentences and its 12 checks are exact here, so a weaker check or a silently widened allow-list fails. The
# day-one row of RCCNativeCatalogBuilderFixture records what a request gets when the list shows a model with no profile.
COVERAGE = (ROOT / "Tests/OS1ContextTests/ListedModelCoverageFixture.swift").read_text()
check('        if CommandLine.arguments.contains("--listed-model-coverage-only") { try runListedModelCoverageFixtures(); return }\n' in CONTEXT_TESTS and
      CONTEXT_TESTS.count("try runListedModelCoverageFixtures()") == 2 and
      "        try runStage7aServiceTiersFixtures()\n        try runListedModelCoverageFixtures()\n" in CONTEXT_TESTS and
      COVERAGE.count("func runListedModelCoverageFixtures() throws {") == 1,
      "8t R8: SourceContextTests runs runListedModelCoverageFixtures in the full run (after the 7a tiers group) and under "
      "--listed-model-coverage-only")
_r8_checker = section(COVERAGE, 'fileprivate func r8CoverageProblems(_ list: [R8ListedCodexModel], profiles: [String: [String: Any]],\n                                    allowances: [R8Allowance]) -> [String] {\n', "\n}\n")
check(_code_lines(_r8_checker) ==
      ['var problems: [String] = []',
       'var used = Set<Int>()',
       'let codex = profiles.values.filter { $0["provider"] as? String == "codex" }',
       'func profiled(_ slug: String, _ effort: String, _ tier: String?) -> Bool {',
       'codex.contains { $0["model"] as? String == slug && $0["effort"] as? String == effort && $0["service_tier"] as? String == tier }',
       '}',
       'func allowance(_ slug: String, effort: String?, tier: String?) -> Int? {',
       'allowances.firstIndex { $0.slug == slug && $0.effort == effort && $0.tier == tier }',
       '}',
       'for model in list where model.listed {',
       'let slug = model.slug',
       'if ModelTiers.classification(of: slug) == .unclassified { problems.append(R8Sentence.unknown(slug)) }',
       'if ModelTiers.table[slug] != nil && ModelTiers.knownUntiered.contains(slug) { problems.append(R8Sentence.twice(slug)) }',
       'if ModelTiers.namedOnlyGate.contains(slug) &&',
       '!(ModelTiers.knownUntiered.contains(slug) && ModelTiers.heldFromFamilyWords.contains(slug)) {',
       'problems.append(R8Sentence.looseNamedOnly(slug))',
       '}',
       'if let effort = model.defaultEffort, !model.efforts.contains(effort) { problems.append(R8Sentence.badDefault(slug, effort)) }',
       'for effort in model.efforts {',
       'if let index = allowance(slug, effort: effort, tier: nil) { used.insert(index); continue }',
       'if !profiled(slug, effort, nil) { problems.append(R8Sentence.noProfile(slug, effort)) }',
       '}',
       'for tier in model.serviceTiers {',
       'if let index = allowance(slug, effort: nil, tier: tier) { used.insert(index); continue }',
       'guard ServiceTiers.tiers[tier] != nil else { problems.append(R8Sentence.unknownTier(slug, tier)); continue }',
       'for effort in model.efforts where profiled(slug, effort, nil) && !profiled(slug, effort, tier) {',
       'problems.append(R8Sentence.noTierProfile(slug, tier, effort))',
       '}',
       '}',
       '}',
       'for model in list where !model.listed {',
       'let priced = ServiceTiers.tiers.values.contains { $0.multiplier[model.slug] != nil }',
       'if priced || codex.contains(where: { $0["model"] as? String == model.slug }) {',
       'problems.append(R8Sentence.hiddenProfiled(model.slug))',
       '}',
       '}',
       'for (index, entry) in allowances.enumerated() {',
       'if !used.contains(index) { problems.append(R8Sentence.stale(entry)) }',
       'if let effort = entry.effort, RCCRuntimeContract.Effort(rawValue: effort) != nil {',
       'problems.append(R8Sentence.supportedEffort(entry))',
       '}',
       'if let tier = entry.tier, ServiceTiers.tiers[tier]?.advertisedUnpriced.contains(entry.slug) != true {',
       'problems.append(R8Sentence.pricedTier(entry))',
       '}',
       '}',
       'return problems'],
      "8t R8: r8CoverageProblems classifies every listed model (unknown, twice, loose named-only), checks the default, every "
      "listed effort and every listed speed tier against the profiles or the allow-list, the hidden models and every "
      "allow-list entry (used, reason holds), exactly these 46 code lines")
_r8_sentences = section(COVERAGE, 'fileprivate enum R8Sentence {\n', "\n}\n")
check(_code_lines(_r8_sentences) ==
      ['static func unknown(_ slug: String) -> String {',
       '"listed Codex model \\(slug) is unknown to OS-1: add it to ModelTiers.table with its tier, or to " +',
       '"ModelTiers.knownUntiered (and to ModelTiers.heldFromFamilyWords while its family has a tiered model) so that only " +',
       '"a request naming it can run it; then give it Config/production.json profiles for every listed effort and speed " +',
       '"tier, and add it to ListedModelCoverageFixture\'s recorded list"',
       '}',
       'static func twice(_ slug: String) -> String {',
       '"listed Codex model \\(slug) is classified twice: it is in ModelTiers.table and in ModelTiers.knownUntiered"',
       '}',
       'static func looseNamedOnly(_ slug: String) -> String {',
       '"named-only model \\(slug) must also be in ModelTiers.knownUntiered and ModelTiers.heldFromFamilyWords"',
       '}',
       'static func badDefault(_ slug: String, _ effort: String) -> String {',
       '"recorded list: the default effort \\(effort) of \\(slug) is not among its listed efforts"',
       '}',
       'static func noProfile(_ slug: String, _ effort: String) -> String {',
       '"listed Codex model \\(slug) shows effort \\(effort) but Config/production.json has no Standard profile for it: add " +',
       '"the profile, or an allow-list entry with its reason"',
       '}',
       'static func unknownTier(_ slug: String, _ tier: String) -> String {',
       '"listed Codex model \\(slug) shows speed tier \\(tier), which ServiceTiers does not know: mirror it from " +',
       '"scripts/routing-law-policy.json, or add an allow-list entry with its reason"',
       '}',
       'static func noTierProfile(_ slug: String, _ tier: String, _ effort: String) -> String {',
       '"listed Codex model \\(slug) shows speed tier \\(tier) but Config/production.json has no \\(tier) profile at effort " +',
       '"\\(effort): add the profile, or an allow-list entry with its reason"',
       '}',
       'static func hiddenProfiled(_ slug: String) -> String {',
       '"hidden Codex model \\(slug) has a profile or a speed multiplier: OS-1 never lists hidden models, so remove it"',
       '}',
       'static func what(_ entry: R8Allowance) -> String {',
       'entry.effort.map { "effort " + $0 } ?? ("tier " + (entry.tier ?? "none"))',
       '}',
       'static func stale(_ entry: R8Allowance) -> String {',
       '"allow-list entry \\(entry.slug) \\(what(entry)) is not used by the recorded list: remove it"',
       '}',
       'static func supportedEffort(_ entry: R8Allowance) -> String {',
       '"allow-list entry \\(entry.slug) \\(what(entry)) names an effort OS-1 supports: give it a profile instead"',
       '}',
       'static func pricedTier(_ entry: R8Allowance) -> String {',
       '"allow-list entry \\(entry.slug) \\(what(entry)) is no advertised-unpriced tier of ServiceTiers: give it profiles instead"',
       '}'],
      "8t R8: the coverage failure sentences (R8Sentence) say what to add, exactly these 42 code lines")
check(_code_lines(section(COVERAGE, '    let recorded: [R8ListedCodexModel] = [\n', "\n    ]\n")) ==
      ['.init(slug: "gpt-6.3-astra", listed: true, priority: 1, efforts: upToUltra + ["persistent"], defaultEffort: "medium", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-6.2-sol", listed: true, priority: 2, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),',
       '.init(slug: "gpt-6.2-astra", listed: true, priority: 3, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),',
       '.init(slug: "gpt-reserve", listed: false, priority: 4, efforts: [], defaultEffort: nil, serviceTiers: []),',
       '.init(slug: "gpt-6.1-terra", listed: true, priority: 5, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-6.1-sol", listed: true, priority: 6, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority", "ultrafast"]),',
       '.init(slug: "gpt-6-astra", listed: true, priority: 7, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority", "ultrafast"]),',
       '.init(slug: "gpt-6-sol", listed: true, priority: 8, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-6-luna", listed: true, priority: 9, efforts: upToMax, defaultEffort: "medium", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-5.6-sol", listed: true, priority: 10, efforts: upToUltra, defaultEffort: "low", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-5.6-terra", listed: true, priority: 11, efforts: upToUltra, defaultEffort: "medium", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-5.6-luna", listed: true, priority: 12, efforts: upToMax, defaultEffort: "medium", serviceTiers: ["priority"]),',
       '.init(slug: "gpt-daybreak-blue-latest", listed: true, priority: 13, efforts: upToUltra, defaultEffort: "low", serviceTiers: []),',
       '.init(slug: "codex-auto-review", listed: false, priority: 14, efforts: [], defaultEffort: nil, serviceTiers: []),'] and
      _code_lines(section(COVERAGE, '    let allowances: [R8Allowance] = [\n', "\n    ]\n")) ==
      ['.init(slug: "gpt-6.3-astra", effort: "persistent", tier: nil,',
       'reason: "8R-L6: persistent is a mode, not an effort value; OS-1 sends low..ultra only (main.swift isSupportedEffort)"),',
       '.init(slug: "gpt-5.6-sol", effort: nil, tier: "priority",',
       'reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),',
       '.init(slug: "gpt-5.6-terra", effort: nil, tier: "priority",',
       'reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),',
       '.init(slug: "gpt-5.6-luna", effort: nil, tier: "priority",',
       'reason: "ServiceTiers priority advertisedUnpriced: no published Fast multiplier, so Fast is refused (T10)"),'] and
      '    let upToUltra = ["low", "medium", "high", "xhigh", "max", "ultra"]\n    let upToMax = ["low", "medium", "high", "xhigh", "max"]\n' in COVERAGE,
      "8t R8: the recorded Codex list (14 rows: 12 listed, 2 hidden) and the allow-list (persistent on gpt-6.3-astra; Fast on "
      "the three gpt-5.6 models) are exactly these")
_r8_run = COVERAGE.split("func runListedModelCoverageFixtures() throws {\n", 1)[1]
check(_r8_run.count("    try check(") == 12 and _r8_run.count("try check(") == 12 and
      [line.strip() for line in _r8_run.splitlines() if line.strip().startswith(("try check(", "print("))] ==
      ['try check(recorded.count == 14 && Set(recorded.map(\\.slug)).count == 14 && listedSlugs.count == 12 &&',
       'try check(classes == expectedClasses, "8t R8: each listed model is classified as recorded for 8t: \\(classes.sorted { $0.key < $1.key })")',
       'try check(problems.isEmpty, "8t R8: every listed Codex model is classified and every listed effort and speed tier has a " +',
       'try check(unknownProblems == [R8Sentence.unknown("gpt-9-nova"), R8Sentence.noProfile("gpt-9-nova", "low")],',
       'try check(hadUltrafastLow && cutProblems == [R8Sentence.noTierProfile("gpt-6.2-sol", "ultrafast", "low")],',
       'try check(newEffortProblems == [R8Sentence.noProfile("gpt-6-astra", "ultracode")],',
       'try check(newTierProblems == upToUltra.map { R8Sentence.noTierProfile("gpt-6-sol", "ultrafast", $0) },',
       'try check(hiddenProblems == [R8Sentence.hiddenProfiled("gpt-reserve")], "8t R8: a hidden model with a profile fails: \\(hiddenProblems)")',
       'try check(allowances[0].effort == "persistent" && persistentProblems == [R8Sentence.noProfile("gpt-6.3-astra", "persistent")],',
       'try check(staleProblems == [R8Sentence.stale(staleEntry)], "8t R8: an unused allow-list entry fails: \\(staleProblems)")',
       'try check(pricedProblems == [R8Sentence.pricedTier(pricedEntry)],',
       'try check(supportedProblems == [R8Sentence.supportedEffort(supportedEntry)],',
       'print("Listed model coverage (8t R8): profiled Codex models the recorded list does not show: " +',
       'print("Listed model coverage (8t R8, recorded Codex list of 2026-12-12): \\(checks) checks OK")'],
      "8t R8: runListedModelCoverageFixtures holds its 12 checks (the recording, the classes, no coverage problem on the "
      "recorded list, and 9 checker rows that each give exactly their sentence) and prints the unlisted profiled models and "
      "the count")
_r8_day = section(FIXTURE, '    let dayOneModel = "gpt-6.4-astra"\n', '    // Release 8r (lead decision 8R-L13): the named-only gate. A request that does not name gpt-6.3-astra is built on the\n')
check(FIXTURE.count('    let dayOneModel = "gpt-6.4-astra"\n') == 1 and
      FIXTURE.index('let exact63 = try B.build(with63("use gpt-6.3-astra"))') < FIXTURE.index('    let dayOneModel = "gpt-6.4-astra"\n') <
      FIXTURE.index("    func runNamedOnlyGateChecks() throws {") and
      _code_lines(_r8_day) ==
      ['func dayOne(_ request: String, listed: Bool = true, tile: Bool = false) -> B.Input {',
       'var value = with63(request)',
       'if tile { value.routingIntentPolicyVersion = nil; value.enableRoutingIntentV2 = false; value.providerPreference = "codex" }',
       'value.codexNativeIDs = value.codexModels.map(\\.slug) + (listed ? [dayOneModel] : [])',
       'if listed { value.unprofiledNativeModels["codex"] = [dayOneModel] }',
       'return value',
       '}',
       'let dayOneAuto = try B.build(dayOne("Explain the login function"))',
       'let dayOneBase = try B.build(dayOne("Explain the login function", listed: false))',
       'let dayOneRows = try dayOneAuto.candidates.map(rowBytes)',
       'let dayOneBaseRows = try dayOneBase.candidates.map(rowBytes)',
       'let dayOneRoutes = try routes(dayOneAuto)',
       'let dayOneBaseRoutes = try routes(dayOneBase)',
       'let dayOneNotice = dayOneAuto.exclusions.filter { $0.provider == "codex" && $0.reason == "unprofiled_native_model" }',
       'let dayOneSame = dayOneRows == dayOneBaseRows && dayOneAuto.modelTiers == dayOneBase.modelTiers &&',
       'reasons(dayOneAuto) == reasons(dayOneBase) && dayOneRoutes == dayOneBaseRoutes',
       'let dayOneNoticed = dayOneNotice.count == 1 && dayOneNotice[0].count == 1 && dayOneNotice[0].models == [dayOneModel] &&',
       '!dayOneBase.exclusions.contains { $0.provider == "codex" && $0.reason == "unprofiled_native_model" }',
       'try check(dayOneSame && dayOneNoticed && !dayOneAuto.candidates.contains { $0["model"] as? String == dayOneModel } &&',
       '!dayOneRoutes.contains { $0.contains(dayOneModel) },',
       '"8t R8 day one: Auto never offers a listed model with no profile and routes as without it: \\(reasons(dayOneAuto)) \\(dayOneRoutes)")',
       'let dayOneKorean = "gpt-6.4-astra는 OS-1에 등록된 모델이 아니야. 등록된 astra 모델: gpt-6-astra, gpt-6.2-astra, gpt-6.3-astra. 버전까지 정확히 말해 줘."',
       'let dayOneEnglish = "gpt-6.4-astra is not a model registered in OS-1. Registered astra models: gpt-6-astra, gpt-6.2-astra, gpt-6.3-astra. Please name the exact version."',
       'let dayOneNamed: [(String, Bool, String)] = [("gpt-6.4-astra로 돌려", false, dayOneKorean), ("use gpt-6.4-astra high", false, dayOneEnglish),',
       '("gpt-6.4-astra로 돌려", true, dayOneKorean), ("use gpt-6.4-astra high", true, dayOneEnglish)]',
       'for (request, tile, sentence) in dayOneNamed {',
       'let named = dayOne(request, tile: tile)',
       'var refused = false',
       'do { _ = try B.build(named) } catch B.Failure.intentUnresolved { refused = true } catch {}',
       'let message = B.unresolvedIntentMessage(named, outputLanguage: "auto")',
       'try check(refused && message == sentence,',
       '"8t R8 day one: \\"\\(request)\\" on \\(tile ? "the Codex tile" : "Auto") is refused before dispatch with the unregistered-model sentence: refused \\(refused), \\(message)")',
       '}'],
      "8t R8: RCCNativeCatalogBuilderFixture's day-one truth row (a listed model with no profile: Auto never offers it; a "
      "request naming it, on Auto or the Codex tile, with or without an effort, is refused with the unregistered-model "
      "sentence) is exactly these 33 code lines, after the 8r exact-id row")
# 8T-L17: preserve the ordered arguments AND account for every code-only reference,
# including method values, parentheses and backticks. The mask preserves source offsets.
_h4_cli_code = _swift_code_only(MAIN)
_h4_mark_member = r"\.\s*(?:`mark`|mark)(?![\w`])"
_h4_receiver_patterns = (
    r"\btiming\s*",
    r"\bRCCNativeWriterTiming\s*\.\s*current\s*\?\s*",
)
_h4_mark_args = re.finditer(r"(?:" + "|".join(_h4_receiver_patterns) + r")" +
                           _h4_mark_member + r"\s*\(([^)]*)\)", _h4_cli_code)
check([MAIN[m.start(1):m.end(1)] for m in _h4_mark_args] == [
       ".persistedReaderSkipped", ".persistedReaderStarted", ".writerCloseStarted", ".writerClosed",
       ".writerCloseStarted", ".writerClosed", ".receiptPersistFailed", ".inventoryStarted", ".inventoryReady",
       ".authorizationStarted", ".credentialStarted", ".credentialReady", ".deviceIdentityStarted",
       ".deviceIdentityReady", ".authorizationHTTPStarted", ".authorizationHTTPReturned",
       ".ticketVerificationStarted", ".ticketVerified", ".authorizationReady", ".workspaceHashStarted",
       ".workspaceHashReady", ".executeStarted", ".executeReturned", ".attemptFailed", ".receiptPersistStarted",
       ".receiptPersisted",
      ],
      "8t H4: CLI timing.mark and task-local mark arguments are exactly the frozen ordered list")
_h4_all_mark_refs = {m.span() for m in re.finditer(_h4_mark_member, _h4_cli_code)}
_h4_direct_refs = [
    {m.span(1) for m in re.finditer(receiver + "(" + _h4_mark_member + r")\s*\(", _h4_cli_code)}
    for receiver in _h4_receiver_patterns
]
_h4_latency_refs = {m.span(1) for m in re.finditer(
    r"\bAttemptLatencyTrace\s*(" + _h4_mark_member + ")", _h4_cli_code
)}
check(tuple(map(len, (*_h4_direct_refs, _h4_latency_refs))) == (20, 6, 36) and
      _h4_all_mark_refs == set.union(*_h4_direct_refs, _h4_latency_refs),
      "8t H4: CLI mark member references are exactly 20 timing calls, 6 task-local calls and 36 latency-trace references")

# Pin the contiguous execute region and check the post-execute statements' brace depth
# relative to rccNativeAdapter, so a wrapper around even the whole seam is not accepted.
_h4_seam_start = "\n        timing.mark(.executeStarted)\n"
_h4_seam_end = "\n        observedWorkspaceFingerprints = (a.workspaceBeforeHash, a.workspaceAfterHash)"
_h4_seam_body, _h4_seam_boundary, _ = native.partition(_h4_seam_start)[2].partition(_h4_seam_end)
_h4_adapter_code = _swift_code_only(native)
_h4_seam_depth_lines = (
    "\n        operationalPreparation?.nativeProfileSHA256 = localQualityProfile?.receiptSHA256",
    "\n        timing.mark(.executeReturned)",
    "\n        var a = execution.artifact",
)
def _h4_at_adapter_depth(anchor):
    before, found, _ = _h4_adapter_code.partition(anchor)
    return bool(found) and _h4_adapter_code.count(anchor) == 1 and before.count("{") - before.count("}") == 2

check(native.count(_h4_seam_start) == 1 and native.count(_h4_seam_end) == 1 and
      _h4_seam_boundary == _h4_seam_end and
      all(_h4_at_adapter_depth(anchor) for anchor in _h4_seam_depth_lines) and
      _code_lines(_h4_seam_start + _h4_seam_body + _h4_seam_end) == [
       'timing.mark(.executeStarted)',
       'let display = RCCNativeDisplayStore.Publisher(ticket: t, nativeReceipt: receipt.path, workspace: workspace)',
       'nativeDisplay = display',
       'let execution = try await RuntimeActivity.Observation.$sink.withValue({ display.activity($0) }) {',
       'try await RCCNativeLocalQualityProfile.Context.$current.withValue(localQualityProfile) {',
       'try await OS1FullAccessContinuation.$sessionID.withValue(isFullAccess ? t.nativeResumeSessionID : nil) {',
       'try await OS1FullAccessContinuation.$protectedPaths.withValue(isFullAccess ? protected : []) {',
       'try await OS1ChangeEscalation.$available.withValue(!h.requireReadOnly && t.selectedConfig.scope == .workspaceWrite && sourceRoot != nil) {',
       'try await RCCNativeWriterTiming.$current.withValue(timing) {',
       'try ParallelAgentRuntime.$managedDelegation.withValue(true) {',
       'try OwnerPolicyContext.$snapshot.withValue(policy) {',
       'try execute(ticket: signed, serviceTierForTurn: serviceTierForTurn, prompt: nativePrompt,',
       'workspace: isolatedHome ? h.workspace : workspace, timeout: config.executionTimeoutSeconds,',
       'idleTimeout: config.providerIdleTimeoutSeconds,',
       'trustedCodexModels: codex.models, providerSessionID: t.nativeResumeSessionID, model: t.selectedConfig.model,',
       'effort: t.selectedConfig.effort.rawValue, executorContract: config.executorContract,',
       'desktopReveal: .never, workspaceBeforeHash: before, objectivePrompt: t.instruction,',
       'exactAnswerOnly: answerOnly, deliverableCheckPrompt: deliverableCheckPrompt,',
       'preloadedR2Evidence: sourceDelivery.evidence,',
       'sourceUseRequired: sourceDelivery.evidence != nil,',
       'onUsage: { measuredUsage = $0 }, onDispatch: { session in dispatched = true; display.session(session) },',
       'onConfiguredInput: { prepared in',
       'if let configuredInventory {',
       'record.configuredInputObservation = try? prepared.observation(ticket: t, delegated: delegated,',
       'catalog: configuredInventory, catalogObservedAtMS: configuredInventoryAtMS)',
       '}',
       '}, onReadOnlyProtection: { readOnlyProtection = $0 }, quotaContext: input.providerQuota,',
       'surfaceOverride: surface, workspaceOverride: workspace,',
       'delegatedOneShotSession: stagedTransaction != nil || isolatedHome || rccDelegatedSessionOneShot(resumedSessionID: t.nativeResumeSessionID,',
       'conversationSessionID: provider == "codex" ? h.codexSessionID : h.claudeSessionID,',
       'continuing: t.continuation != nil, chatLane: surface.forcesChatLane) ||',
       'rccFleetReadOnlySessionOneShot(hostWorkspace: h.workspace, scope: t.selectedConfig.scope,',
       'continuing: t.continuation != nil || t.nativeResumeSessionID != nil),',
       'delegatedChild: true, claudeAccount: claudeAccount)',
       '}',
       '}',
       '}',
       '}',
       '}',
       '}',
       '}',
       '}',
       'localQualityProfile?.finishObservation()',
       'operationalPreparation?.localOnlyVerified = localQualityProfile?.localOnlyVerified == true',
       'operationalPreparation?.nativeProfileSHA256 = localQualityProfile?.receiptSHA256',
       'timing.mark(.executeReturned)',
       'var a = execution.artifact',
       'observedWorkspaceFingerprints = (a.workspaceBeforeHash, a.workspaceAfterHash)',
      ],
      "8t H4: the adapter execute timing seam is exactly the contiguous frozen code lines at its original depth")
# 8t WR22 (L50): verify live wiring as well as the independent fixture outcomes.
_wr22_fixture = section(FIXTURE, '// WR22 cap-1:', 'let fence = String(repeating: "`", count: 3)')
_wr22_assignment = section(READER, "private static func readsEffortAssignment(", "private static let exactTupleValue")
check(all(t in _8t_wr19_cap for t in (
          "let l = hasInstalledEffortWord(installed)", "RoutingIntent.parse(installed).effort",
          "RoutingIntent.parseV2ExactIDs(installed, knownModelIDs: known)",
          "read.intent.valid, read.intent.state == \"resolved\"",
          "readsEffortAssignment(v, in: installed, known: known) { return (l, v) }",
          "return (l, cappedEffort(v, unblanked: l))")) and
      all(t in _wr22_assignment for t in (
          'RoutingIntent.rSentenceDot.replace(normalized, "\\n")',
          'CharacterSet(charactersIn: "\\n;!?。")', "RoutingIntent.rAssignEffort.matches(clause)", "match.range(at: 1)",
          "clauseNS.substring(with: value) == effort", 'probe += "~"',
          "RoutingIntent.parseV2ExactIDs(probe, knownModelIDs: known).reason == .invalidEffort")) and
      all(t in _wr22_fixture for t in (
          "WR22 cap-1 declined effort", "Ultra reasoning is not necessary.", "Ultra reasoning?",
          'assertRun(source, model: model, effort: nil, tier: nil',
          "WR22 regress-1 split speed text", "(installed != fixture.speed.intentText) == report",
          'assertRun(source, model: model, effort: "ultracode", tier: STI.fast',
          "let label = \"8t WR22 regress-1", "never bind at nil")),
      "8t WR22 cap-1/regress-1: installed text, independently verified assignment provenance, and R4 outcomes")
_l51_tuple = section(READER, "private static let exactTupleValue", "private static let installedEffortPatterns")
_l51_fixture = section(FIXTURE, '// L39 changes HEAD only.', 'let directiveLabel =')
check("if let exactModel, read.intent.exactModel == exactModel," in _8t_wr19_cap and
      "readsExactEffortTuple(v, model: exactModel, in: installed, known: known, original: read.intent) { return (l, v) }" in _8t_wr19_cap and
      all(t in _l51_tuple for t in (
          "RoutingIntent.rTupleLegacy", 'valueNS.substring(with: parts.range(at: 1)) == id',
          "RoutingIntent.parse(value).effort == effort", "start + word.length",
          "RoutingIntent.parseV2ExactIDs(probe, knownModelIDs: known)", "reread.intent.exactModel == model",
          'reread.intent.effort == alternate', 'reread.reason == .conflicting && reread.intent.effort == nil')),
      "8t L51: the installed reader must corroborate a tuple effort on the same exact bind")
check("known: known, exactModel: model, legacy:" in _8t_wr52_effort and
      "known: knownModelIDs(input), exactModel: model," in _8t_constraint and
      _8t_v1.count("let pair = heldEfforts(model: model)\n                ") == 3 and
      _8t_walk.count("let pair = originalHeldEfforts(model: model)\n                        ") == 2 and
      all(t in _l51_fixture for t in (
          "WR10 tier-3 exact tuple variant", "WR11 lead exact tuple inquiry",
          'assertRun(source, model: sol, effort: "xhigh", tier: nil',
          'xhigh is really not needed.',
          'STI.installedSpeedFreeText(l51NegatedBody, knownModelIDs: l51Negated.known, originalSegment: false)',
          'RoutingIntent.parse(l51NegatedInstalled).effort == nil',
          'RoutingIntent.parseV2ExactIDs(l51NegatedInstalled, knownModelIDs: l51Negated.known)',
          'l51NegatedRead.intent.state == "resolved" && l51NegatedRead.intent.exactModel == sol',
          'l51NegatedRead.intent.effort == "xhigh"',
          'assertRun(l51Negated.value, model: sol, effort: nil, tier: nil',
          'l51UnsupportedRead.intent.effort == "ultra"',
          '!B.offeredEfforts(l51Haiku, l51Unsupported.value).contains("ultra")',
          'case .refused(let sentence) = l51Refusal.exact', 'catch B.Failure.intentUnresolved')),
      "8t L51: fresh and amendment exact binds share the cap; both inquiry rows, prose cap, and R4 refusal stay pinned")
check("effort = pair.legacy ?? pair.v2" in _8t_constraint and
      "sourceExactEffort: exactEffort" in _8t_constraint and
      "effort: newer ?? originalCarry(model: model)" in _8t_walk and
      all(t in _wr22_fixture for t in (
          "WR22 cap-2 R1.9", "read.exact == .outOfScope(sol) && read.intent.effort == nil",
          "wr19ExpectedRun([(prefix, nil, nil)]", 'replaySnapshotRuns(expected.map { [$0] } ?? []',
          '!sentence.contains("reasoning: ultra")', "let mentionPaths = [claudePath] + crossPaths",
          "assertMention(source, text: candidate, paths: mentionPaths")),
      "8t WR22 cap-2: fresh and amendment R1.9 share capped effort and replay only valid unset RUNs")
check(all(t in _wr22_fixture for t in (
          '["fast-mode", "fastmode", "ultrafastmode"]', "WR22 grammar-2 slash list",
          '(sol, codex, true)', "reading.exact == .none && reading.intent == RoutingIntent()",
          "source.serviceTierRefusal == nil && output.serviceTier == nil")),
      "8t WR22 grammar-2: full slash-introduced speed lexicon with composed plain catalogs")
check(all(t in _8t_wr16_r4 for t in (
          "prefix = B.serviceTierRunMessage(input, tier: tier, model: model, korean: korean)",
          r'\(model) 모델은 리즈닝', r"\(model) also does not offer")) and
      all(t in _wr22_fixture for t in (
          "WR22 sentences-1 attributed dual refusal", 'for unknownPlan in [false, true]',
          "sentence.hasPrefix(planPrefix)", "sentence.contains(effortClause)",
          "dropping: [speedDrop, effortDrop]", "replaySnapshotRuns(runs")),
      "8t WR22 sentences-1: bilingual plan/model attribution and two-drop verification")
_wr22_memo = section(_8t_sti_source, "final class HeldSpeedMemo", "// 8T-L43(a): reference text")
check(all(t in _wr22_memo for t in (
          'raw: Data(request.utf8)', 'known: known, originalSegment: originalSegment',
          'if let hit = installed[key] { return hit }', 'installed[key] = value',
          'if let hit = live[key] { return hit }', 'live[key] = value',
          'freshAnalysis: { self.liveSegment($0, known: known) }',
          'if let hit = segments[key] { return hit }', 'segments[key] = value')) and
      'freshAnalysis?(text) ?? analyze(text, correction: false' in _8t_sti_source and
      'input.heldSpeed.liveSegment(text, known:' in _8t_retry_edit and
      'input.heldSpeed.liveReading(probe.request, known: profileIDs)' in _8t_verifier and
      all(t in _8t_sti_source for t in (
          'afterModel = firstMatch(modelBeforeSpeed, in: suffix) != nil',
          'if occurrence.lexeme == .fastWord && !afterModel { unread += 1; continue }',
          "if occurrence.lexeme == .fastWord && !hasSwitchVerb && !hasParticle { continue }")) and
      all(t in _wr22_fixture for t in (
          "WR22 robust-1 speed-log memo", "(1...2_600)", "elapsed < wr10Seconds",
          "fixture.speed.intentText == body", "(timedRUN ? [base] : [])", "replaySnapshotRuns([fixedRun(base, on: [claudePath])]")),
      "8t WR22 robust-1: request-local installed/live memo, cheap unread Fast, timed full refusal and RUN")
_wr22_cuts = section(READER, "private struct RetryEdit {", "private static func retryEdit(")
check(all(t in _wr22_cuts for t in (
          'static let maxDisplayedCuts = 8',
          'guard spans.count < Self.maxDisplayedCuts else { complete = false; return false }',
          'guard first == range else { return false }', 'let next = range.location + 1',
          'options: .literal, range: suffix).location == NSNotFound',
          'remaining = rebuilt + ns.substring(from: cursor)')) and
      _wr22_cuts.index('guard spans.count < Self.maxDisplayedCuts') < _wr22_cuts.index('spans = spans.filter') and
      'ServiceTierIntent.remove' not in _wr22_cuts and
      'if let edit, edit.complete {' in READER and
      'if let edit, edit.complete, let base = runAdvice' in READER and
      'guard edit.complete,' in READER and
      all(t in _wr22_fixture for t in (
          "WR22 robust-2 cut budget", "(0..<3_500)", "elapsed < wr10Seconds",
          '(timedRUN ? [base] : [])', '!sentence.contains("Remove only")')),
      "8t WR22 robust-2: bounded literal uniqueness, one rebuild, timed absence past the cut budget")
_wr24_speed_fixture = section(FIXTURE, "// Exact held: only the unsupported tier may be dropped;", "var nonheldSpeed =")
_wr23_held_clauses = section(READER, "static func heldClauses(", "/// The reading of a continuation's `segments`")
check(all(t in _wr24_speed_fixture for t in (
          '실행하려면 맨 앞에', 'send it starting with',
          r'다시 보내는 내용에서 “\(drop)” 부분만 빼 줘.', r'Remove only “\(drop)” from the resent text.',
          'check(message == prefix + run + remove + offered, "8t WR24 B24-1 full speed refusal / " + language)',
          'commandQuotes(message) == [head]', 'dropping: [modelSetting]',
          'mentionEdit.kept.joined(separator: "`" + sol + "`")',
          'mention.serviceTierReading == STI.ultrafast && mention.serviceTierRefusal == nil',
          'replaySnapshotRuns([fixedRun(head, on: [codexPath], effort: "high")]',
          'ledger: ledger, defaultPaths: [codexPath]')) and
      all(t in _wr22_cuts for t in (r'다시 보내는 내용에서 \(spans) 부분만 빼 줘.', r'Remove only \(spans) from the resent text.')) and
      'remaining: edit.remaining' in _wr23_held_clauses and
      'let replace = edit.instruction(korean: korean)' in _wr23_held_clauses,
      "8t WR24 B24-1: require the whole bilingual refusal, prove mention suppression and replay the High-only resend")
_wr23_s1 = section(_8t_sti_source, "let modelBeforeSpeed =", "if occurrence.lexeme == .fastWord && !afterModel")
_wr23_log_fixture = section(FIXTURE, "// WR23 S23-1:", 'let fence = String(repeating: "`", count: 3)')
check(all(t in _wr23_s1 for t in (
          r'let spaceRuns = regex(#"\s++"#)', 'spaceRuns?.numberOfMatches(in: $0,',
          'let suffixGaps = max(4, idGaps) + 3', 'let gaps = spaceRuns?.matches(in: text,',
          'while gapIndex < gaps.count && gaps[gapIndex].range.location < location { gapIndex += 1 }',
          'if gapIndex > 0 && NSMaxRange(gaps[gapIndex - 1].range) == location',
          'gapIndex > suffixGaps ? gaps[gapIndex - suffixGaps - 1].range.location : 0',
          'ns.substring(with: NSRange(location: start, length: location - start))',
          'afterModel = firstMatch(modelBeforeSpeed, in: suffix) != nil')) and
      _wr23_s1.index('let gaps =') < _wr23_s1.index('for occurrence in found') and
      'ns.substring(to:' not in _wr23_s1 and 'barrier' not in _wr23_s1 and
      all(t in _wr23_log_fixture for t in (
          '(1...2_000)', '$0.isMultiple(of: 3)', '("8t WR23 S23-1 colon-free speed log / long", wr23Log)', 'elapsed < wr10Seconds',
          '!log.contains(":")', 'guard case .refused(let sentence) = reading.exact',
          'fixture.speed == STI.Reading(tier: nil, intentText: body, refusal: nil)', 'commandQuotes(sentence) == [base]',
          'replaySnapshotRuns([fixedRun(base, on: [claudePath])]',
          'STI.read(wr23AcrossLine', 'STI.installedSpeedFreeText(wr23AcrossLine')) and
      _wr23_log_fixture.index('let start =') < _wr23_log_fixture.index('let fixture = make(') < _wr23_log_fixture.index('let reading = B.v1Reading('),
      "8t WR23 S23-1: one whitespace index, bounded S1 suffixes, timed colon-free refusal and full replay")
_wr24_switch = section(_8t_sti_source, "static func standingSwitch(", "static func standingGoverns(")
check(all(t in _wr24_switch for t in (
          'if marks == nil {', 'marks = regex(sentenceEnd)?.matches(in: text,',
          'while beforeMark < ends.count && ends[beforeMark].range.location < location { beforeMark += 1 }',
          'while afterMark < ends.count && ends[afterMark].range.location < after { afterMark += 1 }',
          'case 0x2E, 0x21, 0x3F, 0x0A: start = location',
          'if cached.range != window {', 'cached = (window, sentence, hasSwitchVerb && matches(sentence, switchVerb))',
          'if occurrence.lexeme == .fastWord && !cached.hasSwitchVerb && !hasParticle { continue }',
          'if occurrence.lexeme == .fastWord && !hasParticle { continue }',
          'let own = ns.substring(with: NSRange(location: start, length: location - start))')) and
      r'private static let sentenceEnd = #"[.!?\n](?=\s|$)"#' in _8t_sti_source and
      'self.sentence(of:' not in _wr24_switch and 'sentencePrefix(to: occurrence.range.location' not in _wr24_switch and
      _wr24_switch.index('if occurrence.lexeme == .fastWord && !hasParticle') < _wr24_switch.index('ns.substring(to: location)') and
      all(t in _wr23_log_fixture for t in (
          r'let wr24SwitchLog = "Turn the dial.\n"', r'(1...2_000).map { "Bin \($0) cooled fast." }',
          '("8t WR24 S24-1 unrelated switch cue", wr24SwitchLog)',
          'elapsed < wr10Seconds', r'sentence.contains("Remove only “\(wr22UltraAssignment)” from the resent text.")',
          'ledger: spans(body, dropping: [wr22UltraAssignment]', 'language: "en", label: label, model: wr19Haiku, provider: "claude"',
          'wr24SwitchControls', '.standingSwitch)', '.standingSwitchOff)', '"Turn on fast?", nil',
          'STI.Reading(tier: nil, intentText: body, refusal: refusal)')),
      "8t WR24 S24-1: indexed switch sentences, local bare-Fast cue, timed unrelated-cue refusal and full replay")
# WR26 L54: the executable acceptance rows and their predicate shapes are frozen.
_wr26_fixture = section(FIXTURE, "private func runWR26Checks(", "private func runStage8tHeldReaderChecks(")
_wr26_rows = _wr26_fixture.split('let witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
check(hashlib.sha256(_wr26_rows.encode()).hexdigest() == "b4b5b1040978e96d207ed085e5929b15b3cb203e929c54a78a46745f84aa313f" and
      all(token in _wr26_fixture for token in (
          "let got = outcome(input)", "let output = try B.build(input)", 'case "plain": pass = got.plain',
          'case "same_as_base": pass = (value as? Bool) == true && baseMatches(',
          'case "sentence_has":', 'case "sentence_lacks":', "check(pass, label +", "check(cells == 216")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR26: all 85 lead input rows, 216 paths and their predicates reach the composed builder")

_wr32_n3 = section(READER, "private static func heldInUnresolvedSentence(", "enum HeldOutcome")
_wr26_outcome = section(READER, "static func heldOutcome(", "struct HeldRefusal")
_wr33_n3_call = "if n1 || n2 || (r.reason != .invalidText && heldInUnresolvedSentence(scan, text: text, known: known)) {"
check(all(token in _wr26_outcome for token in (
          "if let head {", "let n1 = r.intent.exactModel.map",
          "let n2 = !n1 && (r.reason == .qualityWithSetting || r.reason == .conflicting)",
          'RoutingIntent.parseV2Explained(blanked(scan), knownModelIDs: known).intent.state == "resolved"',
          _wr33_n3_call,
          "return .hold(RoutingIntent.unresolvedMessage(text, knownModelIDs: known, korean: korean()))")) and
      _wr26_outcome.index("if let head {") < _wr26_outcome.index("let n1 =") < _wr26_outcome.index("let n2 =") <
      _wr26_outcome.index(_wr33_n3_call) <
      _wr26_outcome.index("return .hold(RoutingIntent.unresolvedMessage(") < _wr26_outcome.index("return .blank(scan)") and
      'got.sentence == RoutingIntent.unresolvedMessage(lexical, knownModelIDs: known, korean: korean)' in _wr26_fixture,
      "8t WR26 L54(a) / L58(c1): ordered v2-only N1/N2/N3 after the head and before blank; no N3 for invalid text; whole v2 refusal")

_wr26_negation = section(READER, "private static func declinedEffort(", "private static func readsEffortAssignment(")
check(all(token in _wr26_negation for token in (
          "max(0, range.location - 24)", "min(48, ns.length - end)",
          "suffix.range(of: RoutingIntent.negationAfter", "prefix.range(of: RoutingIntent.negationBefore")) and
      "guard !declinedEffort(NSRange(location: start, length: value.length), in: ns) else { continue }" in _wr22_assignment and
      "!declinedEffort(NSRange(location: lower, length: upper - lower), in: installed) else { continue }" in _l51_tuple,
      "8t WR26 L54(b): the installed 24/48 negation windows gate both structured effort exemptions")

_wr26_segment = section(_8t_wr19_analyze, "func bindsModel(", "// S7-L42 (release 7b)")
check(all(token in _wr26_segment for token in (
          "if heldCoupling && !correction", "heldNameScan(text, known: knownModelIDs)",
          "scan?.names.contains(where: { !$0.suffixForm })",
          "if holdsName == true { return modelBinds(without, knownModelIDs: knownModelIDs) }",
          "return installedModelBinds(without, knownModelIDs: knownModelIDs)")) and
      _8t_wr19_analyze.count("if bindsModel(without)") == 2 and
      "onOutOfScopeCorrection?(index)" in _8t_walk and
      "rawParts[correctionIndex] != thread.segments[correctionIndex]" in _8t_constraint and
      "if scan?.names.contains(where: { !$0.suffixForm && $0.model == model }) != true { return sentence }" in _8t_constraint,
      "8t WR26 L54(c): S1/T3 choose by the raw non-correction segment; keep correction-only refusal parity")

_wr26_blank = section(READER, "static func blanked(", "static func heldCause(")
check(all(token in _wr26_blank for token in (
          "unit: UInt16 = 0x20", "Array(scan.body.utf16)", "name.range.location..<NSMaxRange(name.range)",
          "body[index] = unit", "String(decoding: body, as: UTF16.self)", "blanked(scan, unit: 0xE000)")) and
      all(token in _8t_v1 for token in (
          "let tb = CorrectionReading.exactReading(CorrectionReading.blanked(scan), mentions: false",
          "var lb = RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))")) and
      all(token in _8t_walk for token in (
          "let filler = legacyBlanked(scan)", "onBlankOriginal?(filler)",
          "let ownB = exactReading(blanked(scan), mentions: true", "let wordsB = RoutingIntent.parse(filler)")) and
      "RoutingIntent.parse(index == older.endIndex - 1 ? legacyBlanked(scan) : segment)" in _8t_older_gate and
      "CorrectionReading.cappedEffort(RoutingIntent.parse(blankedOriginal).effort," in BUILDER and
      "RoutingIntent.parse(CorrectionReading.legacyBlanked(scan))" in _8t_model_binds,
      "8t WR26 L54(d): all five legacy blank consumers take opaque UTF-16; v2 keeps spaces and the cap stays")

_wr27_fixture = section(FIXTURE, "// WR27: a quote", "// WR28: the quantity rewrite")
check(all(token in _l51_tuple for token in (
          "let installed = text.precomposedStringWithCanonicalMapping.lowercased() as NSString",
          "RoutingIntent.sourceReplay(installed as String, knownModelIDs: known)",
          "let body = replay.body",
          "let end = start + word.length",
          "let lower = replay.map[start].lowerBound, upper = replay.map[end - 1].upperBound",
          "!declinedEffort(NSRange(location: lower, length: upper - lower), in: installed)",
          "body == text || RoutingIntent.parseV2ExactIDs(body, knownModelIDs: known).intent == original")) and
      all(token in _wr27_fixture for token in (
          "WR27 tuple windows", r'("literal", sol, "\"Legend?\" is not necessary.", "xhigh")',
          r'("version alias", "6.2 sol", "\"Caption?\" is not required.", "xhigh")',
          '("declined", sol, "is not necessary.", nil)',
          "RoutingIntent.parse(installed).effort == nil",
          'exact.exactModel == sol && exact.effort == "xhigh"',
          'assertRun(fixture.value, model: sol, effort: effort, tier: nil')),
      "8t WR27-1: project the tuple value to the installed UTF-16 negation windows before certifying it")

check(all(token in _wr32_n3 for token in (
          r'RoutingIntent.rSentenceDot.replace(scan.body, "\n")',
          "for offset in cutUnits.indices where quoted[offset] { cutUnits[offset] = 0x20 }",
          "isCut(_ unit: UInt16) -> Bool { unit == 0x0A || unit == 0x3B || unit == 0x21 || unit == 0x3F || unit == 0x3002 }",
          "index == cutUnits.count || isCut(cutUnits[index])",
          "if index > open { sentences.append(open..<index) }",
          "open = index + 1")) and
      all(token in _wr27_fixture for token in (
          "WR27 quoted N3", r'("sentence", "\"Opening. Use \(sol). Closing.\"")',
          r'("colon", "\"Opening. Use \(sol): red. Closing.\"")',
          r'("neutral twin", "\"Opening. Use zzz-9.9-foo. Closing.\"")',
          ".reason == .superlative", "!RoutingIntent.parseV2ExactIDs(text, knownModelIDs: fixture.known).namedExactID",
          "let output = catalog(fixture.value, label)",
          "output.intent == RoutingIntent() && output.serviceTier == nil && nonlocal(output).count > 1")),
      "8t WR27-2 / L59(b): N3 cuts outside v2-collapsed quotes/fences in the cut view")

_wr28_quotes = section(READER, "private static func collapsedQuoteRanges(", "// 8T-L57 N3:")
_wr28_fixture = section(FIXTURE, "// WR28: the quantity rewrite", "let directiveLabel =")
check(all(token in _wr28_quotes for token in (
          "RoutingIntent.MappedBody(units: units, map: units.indices.map { $0..<($0 + 1) })",
          "func recordCollapse(_ range: NSRange)",
          "mapped.map[range.location].lowerBound", "mapped.map[NSMaxRange(range) - 1].upperBound",
          "collapsed.append(start..<end)", "RoutingIntent.rApostrophe.matches(mapped.string)",
          "RoutingIntent.rFence.matches(mapped.string)", 'recordCollapse(match.range)\n            return (match.range, " ")',
          "mapped.replace(fences)", "for pattern in RoutingIntent.rQuotes",
          "RoutingIntent.rLiteralPinBefore.test", "RoutingIntent.rLiteralPinAfter.test",
          'if !literalPin { recordCollapse(match.range) }\n                return (match.range, literalPin ? content : " ")',
          "mapped.replace(edits)")) and
      _wr28_quotes.index("RoutingIntent.rApostrophe") < _wr28_quotes.index("RoutingIntent.rFence") < _wr28_quotes.index("RoutingIntent.rQuotes") and
      not any(token in _wr28_quotes for token in ("versionQualifiedModelIDs", "replay.body", "RIPattern(", "NSRegularExpression")) and
      _wr32_n3.count("collapsedQuoteRanges(scan.body, known: known)") == 1 and
      _wr32_n3.index("collapsedQuoteRanges(scan.body, known: known)") < _wr32_n3.index("for name in first") and
      all(token in _wr28_fixture for token in (
          "WR28 pre-rewrite quote spans", r'("quote before alias rewrite", "\"Preface. Use \(sol). Appendix.\"")',
          r'("fence before alias rewrite", "```\nPreface. Use \(sol). Appendix.\n```")',
          r'("neutral twin", "\"Preface. Use zzz-9.9-foo. Appendix.\"")',
          r'23 \(sample) terra bins.\nUse the best model.',
          ".reason == .superlative", "!RoutingIntent.parseV2ExactIDs(text, knownModelIDs: fixture.known).namedExactID",
          "read.exact == .none && read.intent == RoutingIntent()", "let output = catalog(fixture.value, label)",
          "output.intent == RoutingIntent() && output.serviceTier == nil && nonlocal(output).count > 1")),
      "8t WR28: record exact collapsed quote/fence source ranges before version rewrites; pin plain composed rows")

# L57(a) and L59(a,b): mark quotes once before selecting the first four names and placing them in the replay.
_wr34_first = section(_wr32_n3, "-> Bool {", "let source =")
_wr34_replay = section(_wr32_n3, "let source = Array(text.utf16)", "var cutUnits =")
_wr32_names = section(_wr32_n3, "for name in first {", "func isCut(")
check(_code_lines(_wr34_first) == [
          "let body = Array(scan.body.utf16)",
          "var quoted = [Bool](repeating: false, count: body.count)",
          "for range in collapsedQuoteRanges(scan.body, known: known) {",
          "for offset in range { quoted[offset] = true }", "}",
          "var first: [B.HeldName] = []",
          "for name in scan.names where !name.suffixForm && name.range.location != NSNotFound {",
          "if (name.range.location..<NSMaxRange(name.range)).allSatisfy({ quoted[$0] }) { continue }",
          "if first.contains(where: { $0.range == name.range && $0.model == name.model }) { continue }",
          "let index = first.firstIndex(where: { $0.range.location > name.range.location }) ?? first.endIndex",
          "if index < 4 {", "first.insert(name, at: index)", "if first.count > 4 { first.removeLast() }",
          "}", "}", "guard !first.isEmpty else { return false }"] and
      "collapsed.contains(where:" not in _wr32_n3 and
      "private static func heldInUnresolvedSentence(_ scan: B.HeldScan, text: String, known: Set<String>) -> Bool {" in READER and
      _wr32_n3.count("RawOffsets(text)") == 1 and
      _wr32_n3.count("RoutingIntent.sourceReplay(") == 2 and
      _wr32_n3.count("RoutingIntent.NetScope(") == 1 and
      _code_lines(_wr34_replay) == [
          "let offsets = RawOffsets(text)",
          "let received = offsets.offset(body.count) == source.count ? RoutingIntent.sourceReplay(text, knownModelIDs: known) : nil",
          "guard let replay = received ?? RoutingIntent.sourceReplay(scan.body, knownModelIDs: known) else { return false }",
          "let aligned = received != nil",
          "var starts: [Bool] = []",
          "func characterStarts() -> [Bool] {",
          "if starts.isEmpty {",
          "starts = [Bool](repeating: false, count: source.count)",
          "var cursor = 0",
          "for character in text {",
          "starts[cursor] = true",
          "cursor += String(character).utf16.count",
          "}",
          "}",
          "return starts",
          "}",
          "let scope = RoutingIntent.NetScope(body: replay.body)"] and
      _wr32_n3.index("let source = Array(text.utf16)") < _wr32_n3.index("for name in first {") and
      all(token in _wr32_n3 for token in (
          "var replayUnits = replay.body.utf16.makeIterator()", "var replayOffset = 0, line = 0")) and
      _code_lines(_wr32_names) == [
          "guard let start = aligned ? offsets.offset(name.range.location) : name.range.location else { continue }",
          "while replayOffset < replay.map.count && replay.map[replayOffset].upperBound <= start {",
          "if replayUnits.next() == 0x0A { line += 1 }",
          "replayOffset += 1", "}",
          "if replayOffset < replay.map.count, scope.owns(line) { owned.append(name) }", "}",
          "guard !owned.isEmpty else { return false }"],
      "8t L57(a) / L59(a,b) / L60(a1,a2) / L61(j): mark quotes before four-place selection; one replay and scope, mapped lines and lazy character starts")

_wr32_content = section(_wr32_n3, "var contentUnits = cutUnits", "var replayUnits =")
_wr32_candidates = section(_wr32_n3, "var singles:", "func inert(")
# Pin the complete predicate: no unit-wise scalar test or rLetterOrDigit.
check(_code_lines(_wr32_content) == [
          "for name in scan.names where name.range.location != NSNotFound {",
          "for offset in name.range.location..<NSMaxRange(name.range) { contentUnits[offset] = 0x20 }",
          "}",
          "func content(_ range: Range<Int>) -> Bool {",
          "String(decoding: contentUnits[range], as: UTF16.self).unicodeScalars.contains { scalar in",
          "switch scalar.properties.generalCategory {",
          "case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: return true",
          "default: return false", "}", "}", "}"] and
      _code_lines(_wr32_candidates) == [
          "[Range<Int>] = [], afterColon: [Range<Int>] = [], withColon: [Range<Int>] = []",
          "for sentence in sentences {",
          "let inside = owned.filter { $0.range.location < sentence.upperBound && NSMaxRange($0.range) > sentence.lowerBound }",
          "guard let name = inside.first else {",
          "if content(sentence) {",
          "singles.append(sentence); afterColon.append(sentence); withColon.append(sentence)",
          "}", "continue", "}",
          "let end = min(NSMaxRange(name.range), sentence.upperBound)",
          "guard let colon = (end..<sentence.upperBound).first(where: { cutUnits[$0] == 0x3A }),",
          "content(sentence.lowerBound..<colon), content((colon + 1)..<sentence.upperBound) else { continue }",
          "singles.append((colon + 1)..<sentence.upperBound); singles.append(colon..<sentence.upperBound)",
          "afterColon.append((colon + 1)..<sentence.upperBound); withColon.append(colon..<sentence.upperBound)",
          "}", "guard !singles.isEmpty else { return false }"] and
      not any(token in _wr32_n3 for token in ("RIPattern(", "NSRegularExpression")),
      "8t L57(b) / L58(a,e): L/Nd scalars outside located spans, content on both sides of the colon, ordered SINGLE tails and both ALL forms")

_wr35_wanted_start = "let wanted = Array((aligned ? replay.body : RoutingIntent.versionQualifiedModelIDs("
_wr35_measure_gate = section(_wr32_n3, _wr35_wanted_start, "func verdict(")
check(_code_lines(_wr35_wanted_start + _wr35_measure_gate) == [
          _wr35_wanted_start,
          "RoutingIntent.netBody(text, knownModelIDs: known), knownModelIDs: known, prefilter: true)).utf16)",
          "let masked = inert(wanted[...])",
          "func measured(_ question: String) -> Bool {",
          "let read = Array(RoutingIntent.versionQualifiedModelIDs(RoutingIntent.netBody(question, knownModelIDs: known),",
          "knownModelIDs: known, prefilter: true).utf16)",
          "guard read.count == wanted.count else { return false }",
          "for index in read.indices where read[index] != wanted[index] && read[index] != masked[index] { return false }",
          "return true",
          "}",
          "var unsure = false"] and "let wanted = Array(replay.body.utf16)" not in _wr32_n3,
      "8t L61(a), limit (10): measure against the body v2 writes for the text as received, or its same-width inert units, "
      "even when the whole reading falls back to the scan's normal form; no text reaches that fallback on this "
      "toolchain, so this pin is its only guard")

# L61(d) removes the received-width question; keep the remaining L60 writer pins exact.
_wr34_opaque = section(_wr32_n3, "func verdict(_ ranges: [Range<Int>]) -> Bool? {", "let part =")
check(_code_lines(_wr34_opaque) == [
          "var opaque = [Bool](repeating: false, count: body.count)",
          "for range in ranges {",
          "for index in range where !quoted[index] && Unicode.Scalar(UInt32(body[index]))?.properties.isWhitespace != true {",
          "opaque[index] = true", "}", "}",
          "func sized(_ units: [UInt16]) -> String? {",
          "let question = String(decoding: units, as: UTF16.self)",
          "return question.utf8.count <= 64_000 ? question : nil",
          "}",
          "func hiddenUnits() -> [Bool]? {",
          "var hidden = [Bool](repeating: false, count: source.count)",
          "var index = 0",
          "while index < body.count {",
          "var end = index + 1",
          "while end < body.count, opaque[end] == opaque[index] { end += 1 }",
          "if opaque[index] {",
          "guard let from = offsets.offset(index), let to = offsets.offset(end), from <= to, to <= source.count else { return nil }",
          "for unit in from..<to { hidden[unit] = true }",
          "}",
          "index = end",
          "}",
          "return hidden",
          "}",
          "func append(_ lower: Int, _ upper: Int, _ hidden: [Bool], to units: inout [UInt16]) {",
          "var index = lower",
          "while index < upper {",
          "var end = index + 1",
          "while end < upper, hidden[end] == hidden[index] { end += 1 }",
          "units.append(contentsOf: hidden[index] ? inert(source[index..<end]) : Array(source[index..<end]))",
          "index = end",
          "}",
          "}",
          "func inBodyMeasure(_ hidden: [Bool]) -> String? {",
          "var units: [UInt16] = [], pending: [UInt16] = []",
          "units.reserveCapacity(source.count)",
          "var before = [Int](repeating: 0, count: source.count + 1)",
          "for index in source.indices { before[index + 1] = before[index] + (hidden[index] ? 1 : 0) }",
          "var token = 0..<0, whole = false",
          "func stood(_ range: Range<Int>) -> Range<Int>? {",
          "if range != token {",
          "token = range; whole = false",
          "var first = range.lowerBound",
          "while first < range.upperBound, !whole, before[range.upperBound] > before[first] {",
          "var next = first + 1",
          "if next < range.upperBound {",
          "let begins = characterStarts()",
          "while next < range.upperBound, !begins[next] { next += 1 }",
          "}",
          "whole = before[next] - before[first] == next - first",
          "first = next",
          "}",
          "}",
          "return whole ? range : nil",
          "}",
          "var position = 0, place = 0",
          "for unit in replay.body.utf16 {",
          "let from = stood(replay.map[place])",
          "place += 1",
          "guard let from else { continue }",
          "if position < from.lowerBound {",
          "units.append(contentsOf: inert(pending[...]))",
          "pending.removeAll(keepingCapacity: true)",
          "append(position, from.lowerBound, hidden, to: &units)",
          "}",
          "if Unicode.Scalar(UInt32(unit))?.properties.isWhitespace == true {",
          "units.append(contentsOf: inert(pending[...]))",
          "pending.removeAll(keepingCapacity: true)",
          "units.append(unit)",
          "} else {",
          "pending.append(unit)",
          "}",
          "position = max(position, from.upperBound)",
          "}",
          "units.append(contentsOf: inert(pending[...]))",
          "append(position, source.count, hidden, to: &units)",
          "return sized(units)",
          "}",
          "func inNormalForm() -> String? {",
          "var units = body",
          "var index = 0",
          "while index < body.count {",
          "var end = index + 1",
          "while end < body.count, opaque[end] == opaque[index] { end += 1 }",
          "if opaque[index] { units.replaceSubrange(index..<end, with: inert(body[index..<end])) }",
          "index = end",
          "}",
          "return sized(units)",
          "}",
          "func written() -> String? {",
          "if aligned, let hidden = hiddenUnits(), let asked = inBodyMeasure(hidden) { return asked }",
          "return inNormalForm()",
          "}",
          "func white(_ index: Int) -> Bool { Unicode.Scalar(UInt32(body[index]))?.properties.isWhitespace == true }",
          "func lettered(_ index: Int) -> Bool {",
          "guard let scalar = Unicode.Scalar(UInt32(body[index])) else { return true }",
          "switch scalar.properties.generalCategory {",
          "case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,",
          ".nonspacingMark, .spacingMark, .enclosingMark: return true",
          "default: return false",
          "}",
          "}",
          "func edgeToken(_ range: Range<Int>, _ marks: [Bool], trailing: Bool) -> Range<Int>? {",
          "func word(_ index: Int) -> Bool { marks[index] && lettered(index) }",
          "if trailing {",
          "guard range.upperBound < body.count, body[range.upperBound] == 0x0A else { return nil }",
          "var beyond = range.upperBound",
          "while beyond < body.count, white(beyond) { beyond += 1 }",
          "guard beyond < body.count, !marks[beyond] else { return nil }",
          "var start = range.upperBound",
          "while start > range.lowerBound, !word(start - 1) { start -= 1 }",
          "guard start > range.lowerBound else { return nil }",
          "while start > range.lowerBound, word(start - 1) { start -= 1 }",
          "return start..<range.upperBound",
          "}",
          "guard range.lowerBound > 0, body[range.lowerBound - 1] == 0x0A else { return nil }",
          "var beyond = range.lowerBound - 1",
          "while beyond >= 0, white(beyond) { beyond -= 1 }",
          "guard beyond >= 0, !marks[beyond] else { return nil }",
          "var start = range.lowerBound",
          "while start < range.upperBound, !word(start) { start += 1 }",
          "guard start < range.upperBound else { return nil }",
          "var end = start",
          "while end < range.upperBound, word(end) { end += 1 }",
          "return start..<end",
          "}",
          "var question: String?",
          "var edged = false",
          "if let first = written() {",
          "if measured(first) {",
          "question = first",
          "} else {",
          "let marks = opaque",
          "for (last, lead) in [(true, false), (false, true), (true, true)] where question == nil {",
          "opaque = marks",
          "var kept = false",
          "for range in ranges {",
          "for trailing in [true, false] where trailing ? last : lead {",
          "guard let token = edgeToken(range, marks, trailing: trailing) else { continue }",
          "for index in token where opaque[index] { opaque[index] = false; kept = true }",
          "}",
          "}",
          "if kept, let again = written(), measured(again) { question = again; edged = true }",
          "}",
          "}",
          "}",
          "guard let question else { return true }"] and
      not any(token in _wr32_n3 for token in (
          "func inReceivedWidths(",
          "?? inReceivedWidths(hidden)",
          "guard let question = asked ?? inNormalForm() else { return nil }",
          "(first..<next).allSatisfy { hidden[$0] }",
          "var starts = [Bool](repeating: false, count: source.count)",
          "func edgeWord(",
          "guard let word = edgeWord(",
          "while start > range.lowerBound, !white(start - 1) { start -= 1 }",
          "while end < range.upperBound, !white(end) { end += 1 }",
          "if afterColon.count == 1 { return false }",
          "verdict(withColon) ?? false")) and
      "func written(received:" not in _wr32_n3 and
      "range.lowerBound + part" not in _wr32_n3 and
      "range.dropFirst().contains" not in _wr32_n3,
      "8t L60(a–a2) / L61(a–d,j): body measure and normal form, no received-width form; sized questions, ordered token retries, and hold on no measurable question")

_wr32_questions = _wr32_n3.partition("let part =")[2]
check(_wr32_n3.count("RoutingIntent.parseV2Explained(") == 1 and
      _wr32_n3.count("RoutingIntent.parse") == 1 and "substring" not in _wr32_n3 and
      "let models = Set(owned.map(\.model))" in _wr32_n3 and
      _code_lines("let part =" + _wr32_questions) == [
          "let part = RoutingIntent.parseV2Explained(question, knownModelIDs: known)",
          'if part.intent.valid, part.intent.state == "resolved" {',
          "if let model = part.intent.exactModel.map({ (ModelTiers.suffixBase($0) ?? $0).lowercased() }), models.contains(model) { return true }",
          "return false", "}",
          "if heldCause(part.reason, B.HeldScan(body: scan.body, names: owned), known: known) != nil { return true }",
          "if edged { unsure = true }",
          "return nil", "}",
          "if replay.body.utf16.count <= 4_000 {", "for range in singles.prefix(8) {",
          "if let decided = verdict([range]) { return decided }", "}",
          "if unsure || afterColon.count == 1 { return unsure }", "}",
          "if let decided = verdict(afterColon) { return decided }",
          "return afterColon == withColon ? unsure : verdict(withColon) ?? unsure", "}"],
      "8t L57(d) / L58(a,d) / L61(c): whole-text v2 tri-state; up to eight SINGLE questions through 4,000 replay units, "
      "then distinct ALL forms unless a refused token question holds the name; second ALL can still decide")

_wr30_rows = _wr26_fixture.split('let wr30Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr30_ledger = json.loads(_wr30_rows)
_wr30_cells = [cell for row in _wr30_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr30_rows.encode()).hexdigest() == "b89aee621c7a0754d0a1a1636202d907285dbd5471e3b20ed48b85619143e3c6" and
      (len(_wr30_ledger), len(_wr30_cells), sum(map(len, _wr30_cells))) == (55, 171, 678) and
      all(token in _wr26_fixture for token in (
          "wr30Rows.count == 55", 'runRows(wr30Rows, round: "WR30")',
          'check(wr30Cells == 171, "WR30 acceptance cell count")',
          'check(wr30Predicates == 678, "WR30 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR30 L57 correction: all 55 X/L/J/S/R rows, 171 path cells and 678 predicates reach the composed builder")

# WR31 pins composed position outcomes; L57(b) pins the content predicate separately.
_wr31_rows = _wr26_fixture.split('let wr31Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr31_ledger = json.loads(_wr31_rows)
_wr31_cells = [cell for row in _wr31_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr31_rows.encode()).hexdigest() == "64fd92087b2b78b845f92e5564e4733fc4dd149335099abafb639079e71a6b72" and
      (len(_wr31_ledger), len(_wr31_cells), sum(map(len, _wr31_cells))) == (4, 4, 5) and
      all(token in _wr26_fixture for token in (
          "wr31Rows.count == 4", 'runRows(wr31Rows, round: "WR31")',
          'check(wr31Cells == 4, "WR31 acceptance cell count")')),
      "8t WR31: composed outcomes of a later arrow line: a fraction, a letter number and a decimal digit are all the blank under 8T-L57; head arrow refused")

_wr32_rows = _wr26_fixture.split('let wr32Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr32_ledger = json.loads(_wr32_rows)
_wr32_cells = [cell for row in _wr32_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr32_rows.encode()).hexdigest() == "a754fccead89288c61ae0e45bc473632d17e6dc1feeb4a05f0513da132c77f01" and
      (len(_wr32_ledger), len(_wr32_cells), sum(map(len, _wr32_cells))) == (105, 372, 1329) and
      all(token in _wr26_fixture for token in (
          "wr32Rows.count == 105", 'runRows(wr32Rows, round: "WR32")',
          'check(wr32Cells == 372, "WR32 acceptance cell count")',
          'check(wr32Predicates == 1_329, "WR32 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR32 L57: all 105 whole-text witness rows, 372 path cells and 1,329 predicates reach the composed builder")

# L57(c) / L59(a): the inert form preserves each input scalar's UTF-8 width.
_wr34_inert = section(_wr32_n3, "func inert(_ units: ArraySlice<UInt16>) -> [UInt16] {", "let models =")
check(_code_lines(_wr34_inert) == [
          "var result: [UInt16] = []", "result.reserveCapacity(units.count)",
          "var index = units.startIndex", "while index < units.endIndex {", "let unit = units[index]",
          "if unit < 0x80 {", "result.append(0x7F)",
          "} else if unit < 0x800 {", "result.append(0x80)",
          "} else if (0xD800...0xDBFF).contains(unit), index + 1 < units.endIndex, (0xDC00...0xDFFF).contains(units[index + 1]) {",
          "result.append(0xDB80); result.append(0xDC00); index += 1",
          "} else {", "result.append(0xE000)", "}", "index += 1", "}", "return result", "}"],
      "8t L57(c) / L59(a): inert unit widths U+007F, U+0080, U+E000 and U+F0000")

_wr33_fixture = _wr26_fixture.split("// WR33 A2:", 1)[1].split("// WR33 C1:", 1)[0]
_wr33_refusal = section(_wr26_fixture, 'case "whole_v2_refusal":', 'case "sentence_has":')
check(all(token in _wr33_fixture for token in (
          r'String(repeating: "\u{023A} ", count: 100) + "\u{0130}\n", count: 160',
          "wr33Text.utf8.count == wr33Twin.utf8.count",
          "wr33Text.utf8.count <= 64_000 && wr33ScanBody.utf8.count > 64_000",
          "wr33Text.utf16.count > 4_000 && wr33Text.utf16.count != wr33ScanBody.utf16.count",
          "wr33NetOff.intent.exactModel == nil && !wr33NetOff.namedExactID",
          "RoutingIntent.parseV2Explained(wr33Text, knownModelIDs: known).reason == .superlative",
          "let wr33TwinReason = RoutingIntent.parseV2Explained(wr33Twin, knownModelIDs: known).reason",
          "if case .unconfirmedTarget(let name, let words)? = wr33TwinReason",
          "wr33TwinNamesHeld = name == wr33Model || words.contains(wr33Model)",
          'check(wr33TwinNamesHeld, "WR33 A2 / accepted twin holds the same model")',
          '["codex": ["whole_v2_refusal": true]]', "let (wr33Cells, wr33Predicates) = runRows(",
          '[["id": "A2", "text": wr33Text, "lang": "en", "expect": wr33Expect]], round: "WR33")',
          "check(wr33Cells == 1 && wr33Predicates == 1")) and
      all(token in _wr33_refusal for token in (
          '(value as? Bool) == true && got.fields == ["class": "refused", "kind": "intent_unresolved"]',
          "got.models.isEmpty &&",
          "got.sentence == RoutingIntent.unresolvedMessage(speed.intentText, knownModelIDs: known, korean: korean)")) and
      "runWR26Checks(makeInput:" in FIXTURE and "let got = outcome(input)" in _wr26_fixture,
      "8t WR33 A2: byte-limit and UTF-16-shift witness requires legacy Codex to refuse with the whole v2 sentence and no catalog")

# C1 is the inverse ingress boundary from A2: an invalid received text cannot ask N3.
_wr33_c1 = _wr26_fixture.split("// WR33 C1:", 1)[1].split("// WR34 A1:", 1)[0]
check(all(token in _wr33_c1 for token in (
          r'let wr33C1Text = "Run gpt-6.2-sol on this and summarize these notes.\n" +',
          r'String(repeating: String(repeating: "타일 ", count: 20).decomposedStringWithCanonicalMapping + "\n", count: 230) +',
          '"Use the best model."',
          "let wr33C1ScanBody = wr33C1Text.precomposedStringWithCanonicalMapping.lowercased()",
          "check(wr33C1Text.utf8.count > 64_000 && wr33C1ScanBody.utf8.count < 64_000,",
          "check(RoutingIntent.parseV2Explained(wr33C1Text, knownModelIDs: known).reason == .invalidText,",
          'let wr33C1Expect: [String: [String: Any]] = ["codex": ["plain": true]]',
          "let (wr33C1Cells, wr33C1Predicates) = runRows(",
          '[["id": "C1", "text": wr33C1Text, "lang": "en", "expect": wr33C1Expect]], round: "WR33")',
          'check(wr33C1Cells == 1 && wr33C1Predicates == 1, "WR33 C1 / composed acceptance cell and predicate count")')) and
      _wr33_n3_call in _wr26_outcome and
      "runWR26Checks(makeInput:" in FIXTURE and "let got = outcome(input)" in _wr26_fixture and
      'case "plain": pass = got.plain == (value as? Bool)' in _wr26_fixture,
      "8t WR33 C1: invalid received bytes despite a short enough scan body; legacy Codex stays plain")

_wr33_rows = _wr26_fixture.split('let wr33Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr33_ledger = json.loads(_wr33_rows)
_wr33_cells = [cell for row in _wr33_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr33_rows.encode()).hexdigest() == "05576815f08e38133afaa4657f2b226cfd6f3c84eb668859353c628cc4ab1fed" and
      (len(_wr33_ledger), len(_wr33_cells), sum(map(len, _wr33_cells))) == (45, 149, 448) and
      all(token in _wr26_fixture for token in (
          "wr33Rows.count == 45", 'runRows(wr33Rows, round: "WR33")',
          'check(wr33LedgerCells == 149, "WR33 acceptance cell count")',
          'check(wr33LedgerPredicates == 448, "WR33 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR33 L58: all 45 witness rows, 149 path cells and 448 predicates reach the composed builder")

_wr34_a1 = _wr26_fixture.split("// WR34 A1:", 1)[1].split("// WR34 A2:", 1)[0]
check(all(token in _wr34_a1 for token in (
          r'let wr34A1Body = "gpt-6.2-sol:\nSummarize the mint tiles.\n" +',
          r'String(repeating: "J\u{030C} ", count: 245) + "\n"',
          'let wr34A1Text = wr34A1Body + "Use the best model."',
          'let wr34A1Twin = wr34A1Body + "Keep the notes now."',
          "let wr34A1ScanBody = wr34A1Text.precomposedStringWithCanonicalMapping.lowercased()",
          "check(wr34A1ScanBody.utf8.count == 1_039,",
          "check(wr34A1ScanBody.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 794,",
          "let wr34A1TwinRead = RoutingIntent.parseV2Explained(wr34A1Twin, knownModelIDs: known)",
          'check(wr34A1TwinRead.intent.valid && wr34A1TwinRead.intent.state == "resolved" && wr34A1TwinRead.intent.exactModel == nil,',
          'let wr34A1Expect: [String: [String: Any]] = ["codex": ["plain": true]]',
          "let (wr34A1Cells, wr34A1Predicates) = runRows(",
          '[["id": "A1", "text": wr34A1Text, "lang": "en", "expect": wr34A1Expect]], round: "WR34")',
          "check(wr34A1Cells == 1 && wr34A1Predicates == 1,")) and
      "runWR26Checks(makeInput:" in FIXTURE and "let got = outcome(input)" in _wr26_fixture and
      'case "plain": pass = got.plain == (value as? Bool)' in _wr26_fixture,
      "8t WR34 A1: non-idempotent normalization, resolved twin without a model, plain composed Codex cell")

_wr34_a2 = _wr26_fixture.split("// WR34 A2:", 1)[1].split("// WR34 S1:", 1)[0]
check(all(token in _wr34_a2 for token in (
          r'let wr34A2Text = "Run gpt-6.2-sol on this and summarize the mint tiles.\n" +',
          r'String(repeating: "tile \"sample gpt-6.2-sol\" ", count: 1_000) + "\nUse the best model."',
          "let (wr34A2Cells, wr34A2Predicates) = runRows(",
          '[["id": "A2", "text": wr34A2Text, "lang": "en", "expect": wr33Expect]], round: "WR34")',
          "check(wr34A2Cells == 1 && wr34A2Predicates == 1,")) and
      'let wr33Expect: [String: [String: Any]] = ["codex": ["whole_v2_refusal": true]]' in _wr33_fixture,
      "8t WR34 A2: 1,000 collapsed quoted ids; Codex must refuse with the whole v2 sentence and no catalog")

_wr34_s1 = _wr26_fixture.split("// WR34 S1:", 1)[1].split("let (wr34LedgerCells,", 1)[0]
check(all(token in _wr34_s1 for token in (
          r'let wr34S1Head = "gpt-6.2-sol이 해줘: " + String(repeating: "\u{023A}", count: 30) +',
          r'" 리즈닝: turbo. 회의록을 정리해줘.\n"',
          r'let wr34S1Open = wr34S1Head + "```\n"',
          r'let wr34S1Close = "\n```\n"',
          r'let wr34S1Tile = "tile 0123456789 abcdefghij\n"',
          "let wr34S1FillerBytes = 63_990 - wr34S1Open.utf8.count - wr34S1Close.utf8.count",
          "let wr34S1Filler = String(repeating: wr34S1Tile, count: wr34S1FillerBytes / wr34S1Tile.utf8.count + 1)",
          "let wr34S1Text = wr34S1Open + String(decoding: wr34S1Filler.utf8.prefix(wr34S1FillerBytes), as: UTF8.self) + wr34S1Close",
          "check(wr34S1Text.utf8.count == 63_990,",
          "let wr34S1ScanBody = wr34S1Text.precomposedStringWithCanonicalMapping.lowercased()",
          "check(wr34S1ScanBody.utf8.count == 64_020,",
          "let (wr34S1Cells, wr34S1Predicates) = runRows(",
          '[["id": "S1", "text": wr34S1Text, "lang": "ko", "expect": wr33Expect]], round: "WR34")',
          "check(wr34S1Cells == 1 && wr34S1Predicates == 1,")) and
      'let wr33Expect: [String: [String: Any]] = ["codex": ["whole_v2_refusal": true]]' in _wr33_fixture,
      "8t WR34 S1: received byte count fits but the question in v2's own measure exceeds ingress; Codex must refuse with the whole v2 sentence")

_wr34_rows = _wr26_fixture.split('let wr34Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr34_ledger = json.loads(_wr34_rows)
_wr34_cells = [cell for row in _wr34_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr34_rows.encode()).hexdigest() == "90571cd2082d704a21edffa23bab9e3094988f357d0fd8bc6cb2528a4da2d209" and
      (len(_wr34_ledger), len(_wr34_cells), sum(map(len, _wr34_cells))) == (29, 97, 290) and
      all(token in _wr26_fixture for token in (
          "wr34Rows.count == 29", 'runRows(wr34Rows, round: "WR34")',
          'check(wr34LedgerCells == 97, "WR34 acceptance cell count")',
          'check(wr34LedgerPredicates == 290, "WR34 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR34 L59: all 29 witness rows, 97 path cells and 290 predicates reach the composed builder")

_wr34_measure = _wr26_fixture.split("// WR34 L60 measure:", 1)[1].split("\n", 1)[1].split("let (wr34L60LedgerCells,", 1)[0]
check(_code_lines(_wr34_measure) == [
          "let wr34MeasureHead = \"gpt-6.2-sol:\\nSummarize the mint tiles.\\n\"",
          "func wr34Filler(_ bytes: Int) -> String {",
          "String(decoding: String(repeating: \"tile \", count: bytes / 5 + 1).utf8.prefix(bytes), as: UTF8.self)",
          "}",
          "let wr34Apostrophes = \"\\nUse the best model for the team’s notes, the desk’s notes and the lead’s notes.\"",
          "let wr34Version = \"\\nUse the best model, opus 4.5 is slow.\"",
          "let wr34SplitVersion = \"opus\\n4.5 is slow, use the best model.\"",
          "let wr34M1 = wr34MeasureHead + wr34Filler(881) + wr34Apostrophes",
          "let wr34M2 = wr34MeasureHead + wr34Filler(882) + wr34Apostrophes",
          "let wr34M3 = wr34MeasureHead + wr34Filler(916) + wr34Version",
          "let wr34M4 = wr34MeasureHead + wr34Filler(917) + wr34Version",
          "let wr34M5 = wr34MeasureHead + \"tile tile tile\\nThe last report said \" + wr34SplitVersion",
          "let wr34M6 = wr34MeasureHead + wr34Filler(917) + \" \" + wr34SplitVersion",
          "let wr34QuoteMark = \"\\nUse the best model near \\\"mint\\\"\\u{0301}\"",
          "let wr34M7 = wr34MeasureHead + wr34Filler(934) + wr34QuoteMark",
          "let wr34M8 = wr34MeasureHead + wr34Filler(933) + wr34QuoteMark",
          "let wr34OpusID = \"claude-opus-4-5\"",
          "let wr34DatedOpus = known.map { $0.lowercased() }.filter {",
          "$0.range(of: #\"^claude-opus-4-5-[0-9]{8}$\"#, options: .regularExpression) != nil",
          "}",
          "let wr34OpusReplacement = known.contains { $0.lowercased() == wr34OpusID } || wr34DatedOpus.count != 1",
          "? wr34OpusID : wr34DatedOpus[0]",
          "func wr34MeasureBody(_ text: String) -> String {",
          "let normalized = text.precomposedStringWithCanonicalMapping.lowercased()",
          "let body = normalized.replacingOccurrences(of: #\"(?<=[a-z0-9])’(?=[a-z])\"#, with: \"'\", options: .regularExpression)",
          "let quoted = body.replacingOccurrences(of: #\"\\\"mint\\\"\"#, with: \" \", options: .regularExpression)",
          "return quoted.replacingOccurrences(of: #\"opus\\s+4\\.5\"#, with: wr34OpusReplacement, options: .regularExpression)",
          "}",
          "let wr34MeasureRows: [(id: String, text: String, bytes: Int?, bodyBytes: Int?, lines: Int?, bodyLines: Int?,",
          "expect: [String: [String: Any]])] = [",
          "(\"M1\", wr34M1, 1_006, 1_000, nil, nil, wr33Expect),",
          "(\"M2\", wr34M2, 1_007, 1_001, nil, nil, wr34A1Expect),",
          "(\"M3\", wr34M3,   993, 1_000, nil, nil, wr33Expect),",
          "(\"M4\", wr34M4,   994, 1_001, nil, nil, wr34A1Expect),",
          "(\"M5\", wr34M5,   nil,   nil,   5,   4, wr33Expect),",
          "(\"M6\", wr34M6,   994, 1_001, nil,   3, wr34A1Expect),",
          "(\"M7\", wr34M7, 1_006, 1_001, nil, nil, wr34A1Expect),",
          "(\"M8\", wr34M8, 1_005, 1_000, nil, nil, wr33Expect),",
          "]",
          "for row in wr34MeasureRows {",
          "let body = wr34MeasureBody(row.text)",
          "let label = \"WR34 \" + row.id",
          "if let bytes = row.bytes { check(row.text.utf8.count == bytes, label + \" / received byte count\") }",
          "if let bytes = row.bodyBytes { check(body.utf8.count == bytes, label + \" / v2 body byte count\") }",
          "if let lines = row.lines { check(row.text.components(separatedBy: \"\\n\").count == lines, label + \" / received line count\") }",
          "if let lines = row.bodyLines { check(body.components(separatedBy: \"\\n\").count == lines, label + \" / v2 body line count\") }",
          "}",
          "let (wr34MeasureCells, wr34MeasurePredicates) = runRows(wr34MeasureRows.map { row -> [String: Any] in",
          "[\"id\": row.id, \"text\": row.text, \"lang\": \"en\", \"expect\": row.expect]",
          "}, round: \"WR34\")",
          "check(wr34MeasureCells == 8 && wr34MeasurePredicates == 8, \"WR34 L60 measure acceptance cell and predicate count\")"] and
      'let wr33Expect: [String: [String: Any]] = ["codex": ["whole_v2_refusal": true]]' in _wr33_fixture and
      'let wr34A1Expect: [String: [String: Any]] = ["codex": ["plain": true]]' in _wr34_a1 and
      "runWR26Checks(makeInput:" in FIXTURE and "let got = outcome(input)" in _wr26_fixture and
      'case "plain": pass = got.plain == (value as? Bool)' in _wr26_fixture and
      'case "whole_v2_refusal":' in _wr26_fixture,
      "8t WR34 L60 measure: all eight constructed Codex rows pin the ingress/replayed byte and line boundaries and reach the composed builder")

_wr34_l60_rows = _wr26_fixture.split('let wr34L60Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr34_l60_ledger = json.loads(_wr34_l60_rows)
_wr34_l60_cells = [cell for row in _wr34_l60_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr34_l60_rows.encode()).hexdigest() == "fa20bfd263c9f6204f62b88d2ebdc66faea8988865986b3507a5ebd4b3887e07" and
      (len(_wr34_l60_ledger), len(_wr34_l60_cells), sum(map(len, _wr34_l60_cells))) == (24, 85, 290) and
      all(token in _wr26_fixture for token in (
          "wr34L60Rows.count == 24", 'runRows(wr34L60Rows, round: "WR34")',
          'check(wr34L60LedgerCells == 85, "WR34 L60 acceptance cell count")',
          'check(wr34L60LedgerPredicates == 290, "WR34 L60 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR34 L60: all 24 witness rows, 85 path cells and 290 predicates reach the composed builder")

_wr35_measure = _wr26_fixture.split("// WR35 L61 measure:", 1)[1].split("\n", 1)[1].split("let (wr35LedgerCells,", 1)[0]
check(_code_lines(_wr35_measure) == [
          "let wr35MeasureHead = \"gpt-6.2-sol:\\nSummarize the moss tags.\\n\"",
          "func wr35Filler(_ bytes: Int) -> String {",
          "String(decoding: String(repeating: \"tile \", count: bytes / 5 + 1).utf8.prefix(bytes), as: UTF8.self)",
          "}",
          "let wr35Pin = \" \\\"gpt-6.1-sol\\\"\\n로 Use the best model.\"",
          "let wr35Gpt = \"Use the best model via gpt\\nopus 4.5 \"",
          "let wr35Hyphen = \"Use the best model via gpt -\\nopus 4.5 \"",
          "let wr35Terra = \"Use the best model via claude\\n500 terra \"",
          "let wr35SplitOpus = \" opus -\\n- 4.5 is slow, Use the best model.\"",
          "let wr35L1 = wr35MeasureHead + wr35Filler(926) + wr35Pin",
          "let wr35L2 = wr35MeasureHead + wr35Filler(927) + wr35Pin",
          "let wr35L3 = wr35MeasureHead + wr35Gpt + wr35Filler(926)",
          "let wr35L4 = wr35MeasureHead + wr35Gpt + wr35Filler(927)",
          "let wr35L5 = wr35MeasureHead + wr35Hyphen + wr35Filler(918)",
          "let wr35L6 = wr35MeasureHead + wr35Terra + wr35Filler(923)",
          "let wr35L7 = wr35MeasureHead + wr35Filler(917) + wr35SplitOpus",
          "let wr35L8 = wr35MeasureHead + wr35Filler(918) + wr35SplitOpus",
          'let wr35L9 = wr35MeasureHead + wr35Hyphen + wr35Filler(924) + "x"',
          "func wr35MeasureBody(_ text: String) -> String {",
          "let normalized = text.precomposedStringWithCanonicalMapping.lowercased()",
          "let pin = known.contains(where: { $0.lowercased() == \"gpt-6.1-sol\" }) ? \"gpt-6.1-sol\" : \" \"",
          "let quoted = normalized.replacingOccurrences(of: #\"\"gpt-6\\.1-sol\"(?=\\s*로)\"#, with: pin, options: .regularExpression)",
          "return quoted.replacingOccurrences(of: \"opus -\\n- 4.5\", with: wr34OpusReplacement)",
          "}",
          "let wr35MeasureRows: [(id: String, text: String, bytes: Int, bodyBytes: Int, witness: String)] = [",
          "(\"L1\", wr35L1, 1_002, 1_000, \"XPA_1000\"),",
          "(\"L2\", wr35L2, 1_003, 1_001, \"XPA_1001\"),",
          "(\"L3\", wr35L3, 1_000, 1_000, \"XVG_1000\"),",
          "(\"L4\", wr35L4, 1_001, 1_001, \"XVG_1001\"),",
          "(\"L5\", wr35L5,   994,   994, \"XVH_994\"),",
          "(\"L6\", wr35L6, 1_001, 1_001, \"XVT_1001\"),",
          "(\"L7\", wr35L7,   997, 1_000, \"XLH_1000\"),",
          "(\"L8\", wr35L8,   998, 1_001, \"XLH_1001\"),",
          '("L9", wr35L9, 1_001, 1_001, "XVH_1001"),',
          "]",
          "for row in wr35MeasureRows {",
          "let body = wr35MeasureBody(row.text)",
          "let label = \"WR35 \" + row.id",
          "check(row.text.utf8.count == row.bytes, label + \" / received byte count\")",
          "check(body.utf8.count == row.bodyBytes, label + \" / v2 body byte count\")",
          "let witness = wr35Rows.first(where: { ($0[\"id\"] as? String) == row.witness })?[\"text\"] as? String",
          "check(witness.map { row.text.utf8.elementsEqual($0.utf8) } == true, label + \" / \" + row.witness + \" witness bytes\")",
          "}"],
      "8t WR35 L61 measure: nine constructed inputs pin received and v2 body widths and match ledger bytes")

_wr35_l61_rows = _wr26_fixture.split('let wr35L61Witness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr35_l61_ledger = json.loads(_wr35_l61_rows)
_wr35_l61_cells = [cell for row in _wr35_l61_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr35_l61_rows.encode()).hexdigest() == "0f822b62e2f7f542c15b22f253cdd2887e17ee78c0c2f9e7ce2758023a4794a5" and
      (len(_wr35_l61_ledger), len(_wr35_l61_cells), sum(map(len, _wr35_l61_cells))) == (32, 121, 467) and
      all(token in _wr26_fixture for token in (
          "wr35Rows.count == 32", 'runRows(wr35Rows, round: "WR35")',
          'check(wr35LedgerCells == 121, "WR35 L61 acceptance cell count")',
          'check(wr35LedgerPredicates == 467, "WR35 L61 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR35 L61: all 32 witness rows, 121 path cells and 467 predicates reach the composed builder")

_wr35_l61b_rows = _wr26_fixture.split('let wr35L61bWitness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr35_l61b_ledger = json.loads(_wr35_l61b_rows)
_wr35_l61b_cells = [cell for row in _wr35_l61b_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr35_l61b_rows.encode()).hexdigest() == "843813193ed7b3e2116aaa3be454da08126ffffe37cb3944ea068c9979dcb45c" and
      (len(_wr35_l61b_ledger), len(_wr35_l61b_cells), sum(map(len, _wr35_l61b_cells))) == (7, 25, 86) and
      all(token in _wr26_fixture for token in (
          "wr35L61bRows.count == 7", 'runRows(wr35L61bRows, round: "WR35")',
          'check(wr35L61bCells == 25, "WR35 L61 second acceptance cell count")',
          'check(wr35L61bPredicates == 86, "WR35 L61 second acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR35 L61: all seven small x46 witness rows, 25 path cells and 86 predicates reach the composed builder")

_wr36_measure = _wr26_fixture.split("// WR36 token checks:", 1)[1].split("\n", 1)[1].split("let (wr36LedgerCells,", 1)[0]
check(_code_lines(_wr36_measure) == [
          'let wr36GluedUse = "Keep it brief,reasoning:turbo,use\\n\\"gpt-6.1-sol\\" tile"',
          'let wr36VendorHead = "gpt-6.2-sol:\\nSummarize the vendor notes.\\n"',
          'let wr36T1 = wr35MeasureHead + wr36GluedUse',
          'let wr36T2 = wr35MeasureHead + wr36GluedUse + " " + wr35Filler(909)',
          'let wr36T3 = wr35MeasureHead + wr36GluedUse + " " + wr35Filler(912)',
          'let wr36T4 = wr36VendorHead + "Use the best model for the digest, the one we use `daily`\\n\\"gpt-6.1-sol\\" handled it, " + wr35Filler(884)',
          'let wr36T5 = "gpt-6.2-sol:\\nSummarize, reasoning: turbo.\\n" + wr36GluedUse',
          'let wr36T6 = "The gpt-6.2-sol notes came late.\\nPlease use\\n\\"gpt-6.1-sol\\" for this.\\nBe brief, reasoning: turbo."',
          'func wr36MeasureBody(_ text: String) -> String {',
          'let normalized = text.precomposedStringWithCanonicalMapping.lowercased()',
          'let pin = known.contains(where: { $0.lowercased() == "gpt-6.1-sol" }) ? "gpt-6.1-sol" : " "',
          'return normalized.replacingOccurrences(of: "`daily`", with: " ")',
          '.replacingOccurrences(of: "\\"gpt-6.1-sol\\"", with: pin)',
          '}',
          'let wr36MeasureRows: [(id: String, text: String, bytes: Int, bodyBytes: Int, witness: String)] = [',
          '("T1", wr36T1,    90,    88, "XTG1"),',
          '("T2", wr36T2, 1_000,   998, "XTG14"),',
          '("T3", wr36T3, 1_003, 1_001, "XTM9"),',
          '("T4", wr36T4, 1_009, 1_001, "XTL1_1001"),',
          '("T5", wr36T5,    94,    92, "XTU1"),',
          '("T6", wr36T6,    95,    93, "XTU3"),',
          ']',
          'for row in wr36MeasureRows {',
          'let body = wr36MeasureBody(row.text)',
          'let label = "WR36 " + row.id',
          'check(row.text.utf8.count == row.bytes, label + " / received byte count")',
          'check(body.utf8.count == row.bodyBytes, label + " / v2 body byte count")',
          'let witness = wr36Rows.first(where: { ($0["id"] as? String) == row.witness })?["text"] as? String',
          'check(witness.map { row.text.utf8.elementsEqual($0.utf8) } == true, label + " / " + row.witness + " witness bytes")',
          '}'],
      "8t WR36 L61: six constructed token inputs pin received and v2 body widths and match ledger bytes")

_wr36_l61c_rows = _wr26_fixture.split('let wr36L61cWitness = #"""\n', 1)[1].split('\n"""#', 1)[0]
_wr36_l61c_ledger = json.loads(_wr36_l61c_rows)
_wr36_l61c_cells = [cell for row in _wr36_l61c_ledger for cell in row["expect"].values()]
check(hashlib.sha256(_wr36_l61c_rows.encode()).hexdigest() == "b35e07dda8d8fb1ecbdedcb0dd30440bb9eb730c9c542b5ed84b3d69aae79027" and
      (len(_wr36_l61c_ledger), len(_wr36_l61c_cells), sum(map(len, _wr36_l61c_cells))) == (36, 123, 387) and
      all(token in _wr26_fixture for token in (
          "wr36Rows.count == 36", 'runRows(wr36Rows, round: "WR36")',
          'check(wr36LedgerCells == 123, "WR36 L61 acceptance cell count")',
          'check(wr36LedgerPredicates == 387, "WR36 L61 acceptance predicate count")',
          "let got = outcome(input)", "check(pass, label +", "predicates += 1")) and
      "runWR26Checks(makeInput:" in FIXTURE,
      "8t WR36 L61: all 36 witness rows, 123 path cells and 387 predicates reach the composed builder")

_wr35_size = _wr26_fixture.split("// WR35 L61 size fallback", 1)[1].split("\n", 1)[1].rsplit("}", 1)[0]
check(_code_lines(_wr35_size) == [
          "func wr35Big(_ head: String) -> String {",
          r'let opening = head + "```\n" + String(repeating: "e\u{0301}", count: 30)',
          r'let closing = "\n```\n"',
          "let fillerBytes = 63_990 - opening.utf8.count - closing.utf8.count",
          "return opening + wr35Filler(fillerBytes) + closing",
          "}",
          r'let wr35SizeTail = String(repeating: "\u{023A}", count: 30) + " 리즈닝: turbo. 회의록을 정리해줘.\n"',
          'let wr35Z1 = wr35Big("gpt-6.2-sol이 해줘: " + wr35SizeTail)',
          r'let wr35Z2 = wr35Big("어제 회의에서 gpt-6.2-sol 얘기가 나왔다.\n" + wr35SizeTail)',
          'check(wr35Z1.utf8.count == 63_990, "WR35 Z1 / received byte count")',
          'check(wr35Z2.utf8.count == 63_990, "WR35 Z2 / received byte count")',
          'check(wr35Z1.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 63_990, "WR35 Z1 / normal-form byte count")',
          'check(wr35Z2.precomposedStringWithCanonicalMapping.lowercased().utf8.count == 63_990, "WR35 Z2 / normal-form byte count")',
          'let wr35SizeRefused: [String: Any] = ["class": "refused", "kind": "intent_unresolved"]',
          'let wr35SizePlain: [String: Any] = ["class": "catalog", "exact": NSNull(), "family": NSNull(), "effort": NSNull(), "tier": NSNull()]',
          "let (wr35SizeCells, wr35SizePredicates) = runRows([",
          '["id": "XSZn", "text": wr35Z1, "lang": "ko", "expect": [',
          '"codex": wr35SizeRefused, "claude": wr35SizeRefused, "auto-unmarked": wr35SizeRefused]],',
          '["id": "XSZm", "text": wr35Z2, "lang": "ko", "expect": [',
          '"codex": wr35SizePlain, "claude": wr35SizePlain, "auto-unmarked": wr35SizePlain, "amendment-codex": wr35SizePlain]]',
          '], round: "WR35")',
          'check(wr35SizeCells == 7 && wr35SizePredicates == 26, "WR35 L61 size fallback acceptance cell and predicate count")'] and
      "runWR26Checks(makeInput:" in FIXTURE and "let got = outcome(input)" in _wr26_fixture and
      "check(pass, label +" in _wr26_fixture and "predicates += 1" in _wr26_fixture,
      "8t WR35 L61 limit (8): 63,990 received and normalized bytes; XSZn refuses and XSZm is catalog across seven path cells")

print(f"PASS: {checks} RCC Runtime source/resource advisory checks; no runtime/quality proof; model calls 0; network calls 0")
