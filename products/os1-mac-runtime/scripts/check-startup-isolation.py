#!/usr/bin/env python3
"""Structural regression gate; runtime first-window timing remains separate."""
from pathlib import Path
import re
import sys
p = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / 'Sources/OS1App/OS1App.swift'
s = p.read_text()
load = s[s.index('    private func load()'):s.index('    private func save()')]
repair = s[s.index('    private func scheduleNativeProvenanceRepair()'):s.index('    nonisolated fileprivate static func readBoundNativeRecords(')]
assert 'readBoundNativeRecords(' not in load, 'Native archive scan blocks startup load'
assert 'scheduleNativeProvenanceRepair()' in s[s.index('        load()'):s.index('        load()')+100]
assert 'Task.detached(priority: .background)' in repair
assert repair.index('Task.detached') < repair.index('Self.readBoundNativeRecords') < repair.index('await MainActor.run')
assert '!self.isSessionRunning(snapshot.id)' in repair
assert '$0.nativeSessionID == outcome.binding.nativeSessionID' in repair
assert 'repairManagedImports(&self.sessions[index]' in repair
assert 'self.sessions[index] = snapshot' not in repair
print('Startup archive isolation: 8 checks PASS (structural; no model calls)')

maintenance = s[s.index('    func runMaintenanceTick()'):s.index('    func releaseRestartHolds(')]
assert maintenance.index('install-maintenance.pid') < maintenance.index('resumeBackendRecoveries()')
assert 'kill(pid, 0) == 0 { return }' in maintenance
# Restart-interrupted work resumes after the install lease and the staged
# build's hold, before any readback would spend a model call on it (build 327).
assert maintenance.index('install-maintenance.pid') < maintenance.index('applyPendingSelfUpdate()') \
    < maintenance.index('resumeInterruptedWork()') < maintenance.index('resumeStaleReconciliations()')
print('Installer maintenance lease: 3 checks PASS')

constructors = list(re.finditer(
    r'^        (?:let liveStore = SessionStore\(\)|_store = StateObject\(wrappedValue: SessionStore\(\)\))$',
    s, re.MULTILINE,
))
assert len(constructors) == 1, 'expected exactly one default live store construction'
live_start = constructors[0].start()
lease_start = s.index('let lease = try OS1LiveStoreLease()')
lease_adopted = s.index('Self.liveStoreLease = lease', lease_start)
assert s.index('guard SelfUpdate.isInstalledApp(Bundle.main.bundleURL) else') < lease_start < lease_adopted < live_start
if constructors[0].group().lstrip().startswith('let liveStore'):
    assert s.index('_store = StateObject(wrappedValue: liveStore)', live_start) > live_start
assert 'var installedBuildNumber: Int { SelfUpdate.installedBuild() }' in s
assert 'guard customStorageRoot == nil, SelfUpdate.isInstalledApp(Bundle.main.bundleURL)' in s
print('Live GUI ownership / actual installed-build gate: 4 checks PASS')
