#!/usr/bin/env python3
"""Compile the exact client profile validator in isolation; no config/HOME/provider reads."""
from pathlib import Path
import hashlib, subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/OS1/main.swift').read_text()
def block(marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        if source[end] == '{': depth += 1
        if source[end] == '}': depth -= 1
        end += 1
    return source[start:end]
names = ['isSafeModelIdentifier', 'isSupportedEffort', 'isSupportedProfileEffort', 'executionProfileEffortAdmitted', 'isSafeActionIdentifier']
validator = block('static func validExecutionProfiles(')
# Release 3c fix F6: isSafeModelIdentifier forwards to OS1Context ModelIdentifier.isSafe.
identifier = (root / 'Sources/OS1Context/ModelIdentifier.swift').read_text().replace('import Foundation\n', '')
program = 'import Foundation\n' + identifier + '\n' + block('struct RoutedExecutionProfile:') + '\n' + '\n'.join(block('func '+n+'(') for n in names)
program += '\nstruct RuntimeConfig {\n' + validator + '\n}\n'
program += '''
var checks = 0
func check(_ ok: Bool) { precondition(ok); checks += 1 }
func rows(_ n: Int) -> [String:RoutedExecutionProfile] {
 Dictionary(uniqueKeysWithValues: (0..<n).map { ("profile_\\($0)", RoutedExecutionProfile(provider:"codex",model:"gpt-6-astra",effort:"max")) })
}
for n in [1,128,129,255,256] { check(RuntimeConfig.validExecutionProfiles(rows(n))) }
for n in [0,257,1024] { check(!RuntimeConfig.validExecutionProfiles(rows(n))) }
check(!RuntimeConfig.validExecutionProfiles(["x": .init(provider:"codex",model:"gpt-6-astra",effort:"none")]))
// Release 7a T-P1: service tiers (DESIGN-7A section 2.2 rules 1-3).
let twin = RoutedExecutionProfile(provider:"codex",model:"gpt-6-astra",effort:"max")
func tier(_ t: String, _ p: String = "codex", _ e: String = "max") -> RoutedExecutionProfile { .init(provider:p,model:"gpt-6-astra",effort:e,serviceTier:t) }
check(RuntimeConfig.validExecutionProfiles(["a": twin, "a_fast": tier("priority"), "a_ultrafast": tier("ultrafast")]))
check(!RuntimeConfig.validExecutionProfiles(["a": twin, "a_flex": tier("flex")]))
check(!RuntimeConfig.validExecutionProfiles(["a": twin, "a_default": tier("default")]))
check(!RuntimeConfig.validExecutionProfiles(["a": .init(provider:"claude",model:"gpt-6-astra",effort:"max"), "a_fast": tier("priority", "claude")]))
check(!RuntimeConfig.validExecutionProfiles(["a": twin, "b_fast": tier("priority", "codex", "high")]))
check(!RuntimeConfig.validExecutionProfiles(["a": twin, "a_fast": tier("priority"), "a_fast2": tier("priority")]))
check(!RuntimeConfig.validExecutionProfiles(["a_fast": tier("priority")]))
print("Profile cap: \\(checks) exact-source checks PASS")
'''
with tempfile.TemporaryDirectory(prefix='os1-profile-cap-') as d:
    p = Path(d); (p/'main.swift').write_text(program)
    subprocess.run(['xcrun','swiftc','-module-cache-path',str(p/'cache'),str(p/'main.swift'),'-o',str(p/'fixture')],check=True)
    subprocess.run([str(p/'fixture')],check=True)
print('validator sha256',hashlib.sha256(validator.encode()).hexdigest())
