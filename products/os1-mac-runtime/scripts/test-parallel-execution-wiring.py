#!/usr/bin/env python3
"""Source-boundary assertions supplement executed process/window fixtures.
No native model, provider call, live session store, or installer is invoked.
"""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
main = (root / 'Sources/OS1/main.swift').read_text()
app = (root / 'Sources/OS1App/OS1App.swift').read_text()
windows = (root / 'Sources/OS1App/AgentTaskInspectorWindows.swift').read_text()
scope = (root / 'Sources/OS1Context/TaskContext.swift').read_text()
checks = 0
failures = []
def check(condition, label):
    global checks
    if condition:
        checks += 1
    else:
        failures.append(label)
cli = main[main.rindex('            case "run":'):]
check('--parallel-write-grant' in cli and 'validateChildGrant(' in cli, 'writer capability validated at real CLI entry')
check(cli.index('validateChildGrant(') < cli.index('runTask(prompt:'), 'grant before model dispatch')
child_start = cli.index('let summary: RunSummary\n                if parallelAgentChild {')
child_end = cli.index('} else if parallelFanoutChild {', child_start)
check(('summary = try await ParallelAgentRuntime.$managedDelegation.withValue(true) {\n'
       '                    try await ParallelAgentRuntime.$isolatedWriter.withValue(validatedWriteGrant) {') in cli[child_start:child_end]
      and child_end < cli.index('ParallelAgentRuntime.shouldPlan(prompt,'), 'child cannot recursively plan')
# Core cutover (a2e9896d, 2026-10-08, and later): an owner request (neither a parallel-agent child nor a fan-out
# child) is handed to the Core runtime at the owner dispatch boundary and the CLI returns there. The legacy
# scheduler call and its roster guard further down are no longer reachable for an owner request, so the two old
# requirements ("owner explicit fan-out uses the concurrent process scheduler", "an unresolved explicit roster never
# becomes preparation research") are Core matters now and are not asserted on dead code here (lead, 2026-12-11).
# What this file pins instead: the boundary hands off, returns, and sits ABOVE both legacy sites.
boundary = cli.index('                if !parallelAgentChild && !parallelFanoutChild {\n')
boundary_end = cli.index('                if surface == .chatgpt {\n', boundary)
owner_branch = cli[boundary:boundary_end]
check('summary = try await runOpenClawRCCTask(prompt: prompt, workspace: workspace,' in owner_branch and
      owner_branch.rstrip().endswith('return\n                }') and
      'runConcurrentRouteFanout(' not in owner_branch and
      boundary_end < cli.index('runConcurrentRouteFanout(fanout, originalPrompt: prompt') and
      boundary_end < cli.index('blocksUnboundRouteFanout(prompt, agentChild: parallelAgentChild, fanoutChild: parallelFanoutChild)'),
      'an owner request is handed to Core and returns before the legacy fan-out scheduler and its roster guard')
check('ParallelAgentRuntime.isolatedWriter != nil || ConcurrentRouteFanoutRuntime.child' in main, 'child bypasses repair/review/workflow wrapper')
check('canonicalWorkspace == grant.workspace' in main and 'executionWorkspace != grant.workspace' in main, 'exact clone retained through native workspace')
check('ParallelAgentRuntime.isolatedWriter == nil, OS1FullAccessContinuation.sessionID == nil, previewDeploymentTarget == nil, TaskWorkflow.permitsSelfUpdate' in main, 'writer cannot automatically stage/install itself')
check('ticket.permissionProfile == "read_only", RouteFanout.isSafeFanoutPayload(objectivePrompt ?? prompt)' in main, 'fanout verified ticket precedes native execution')
check('ParallelAgentRuntime.isolatedWriter != nil || ConcurrentRouteFanoutRuntime.child || OS1FullAccessContinuation' in main, 'worker side effects never implicitly replayed in retry loop')
check('AgentTaskInspectorWindows.shared.toggle' in app and 'openAgentTaskInspectorSessionIDs.contains' in app, 'real session marker uses keyed windows')
check('try await inspectorWindowSelfTest()' in app, 'real production window fixture wired')
update = windows[windows.index('    func update('):windows.index('    func close(')]
check('makeKeyAndOrderFront' not in update and 'activate(' not in update, 'passive telemetry never steals focus')
envelope = scope[scope.index('    public static func executionEnvelope('):scope.index('    public static func delegationScope(')]
check(('requireReadOnly: internalReadOnly || readOnlyReview || ConcurrentRouteFanoutRuntime.child)\n'
       '    let resolvedScope = executionEnvelope.scope') in main
      and ('if requireReadOnly || resolved.prohibitions.contains("do not modify files") {\n'
           '            return ScopeResolution(scope: .readOnly,') in envelope, 'all fanout surfaces receive read-only scope')
check('ticket.provider == expected.gatewayPreference, executedSurface == expected' in main, 'exact surface checked before paid dispatch')
check('ParallelAgentRuntime.isolatedWriter == nil, !ConcurrentRouteFanoutRuntime.child, OS1FullAccessContinuation.sessionID == nil, quotaLimit' in main, 'quota never expands child retry budget')
check(main.index('var originalProjectLease: ExclusiveHookLease?') < main.index('var os1SourceLease: ExclusiveHookLease?'), 'generic original writer locks before OS-1 source custody')
check('ParallelAgentRuntime.originalProjectLeaseRoot != identity' in main, 'parent primary never reacquires own lease')
stop = app[app.index('private func cancelRun(_ id: UUID)'):app.index('func reconcileSelectedFailure()',app.index('private func cancelRun(_ id: UUID)'))]
stop, cancellation = stop.split('    private func requestGardenSafeCancellation(submissionID: UUID) throws {', 1)
check(('if let original = externallyOwnedParallelSubmissions[id] {\n'
       '            do {\n'
       '                try requestGardenSafeCancellation(submissionID: original.id)') in stop[:stop.index('        guard let active = activeRuns[id]')]
      and 'guard let root = customStorageRoot else { try ExecutionCancellation.request(submissionID: submissionID); return }' in cancellation,
      'restart-held original can be explicitly cancelled without Process reattachment')
for label in failures:
    print(f'FAIL: {label}')
print(f'Parallel execution wiring: {checks + len(failures)} checks run; {checks} PASS; {len(failures)} FAIL; structural checks only, provider calls 0')
if failures:
    raise SystemExit(1)
