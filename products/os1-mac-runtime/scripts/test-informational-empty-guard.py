#!/usr/bin/env python3
"""Execute the actual constrained-catalog empty guard on isolated state.
The complete admission fixture separately covers real catalog decode/filtering.
"""
from pathlib import Path
import os, subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
def source(path):
    if os.environ.get('OS1_FIXTURE_SOURCE_REVISION'):
        rel=(ROOT/path).relative_to(ROOT.parents[1])
        return subprocess.check_output(['git','show',os.environ['OS1_FIXTURE_SOURCE_REVISION']+':'+str(rel)],cwd=ROOT,text=True)
    return (ROOT/path).read_text()
s=source(Path('Sources/OS1/TaskQualityRuntime.swift'))
start=s.index('        if catalog.candidates.isEmpty && removed.isEmpty')
end=s.index('            // An unsupported non-native row',start)
condition=s[start:end].strip()[3:].rstrip().removesuffix('{').strip()
program='''import Foundation
struct Exclusion { let reason:String }
struct Catalog { let candidates:[Int] }
enum C { enum Exclusion { static let informational:Set<String> = ["unclassified_model","unprofiled_native_model"] } }
func held(_ candidates:[Int],_ exclusions:[Exclusion]) -> Bool {
 let catalog=Catalog(candidates:candidates), removed:[String:Int]=[:]
 if CONDITION { return true }
 return false
}
func check(_ ok:Bool,_ label:String) { if !ok { print("FAIL: "+label);exit(1) } }
check(held([], [.init(reason:"unprofiled_native_model")]), "inventory diagnostic cannot explain empty catalog")
check(held([], []), "unexplained empty remains a typed failure")
check(!held([], [.init(reason:"quota_evidence_expired")]), "real exclusion still explains empty")
check(!held([1], [.init(reason:"unprofiled_native_model")]), "informational exclusion does not hold a candidate")
print("constrained empty guard: 4 checks PASS")
'''.replace('CONDITION',condition)
with tempfile.TemporaryDirectory(prefix='os1-empty-guard-',dir=os.environ.get('TMPDIR')) as tmp:
    p=Path(tmp);(p/'main.swift').write_text(program)
    subprocess.run(['xcrun','swiftc','-module-cache-path',str(p/'cache'),str(p/'main.swift'),'-o',str(p/'fixture')],check=True)
    subprocess.run([str(p/'fixture')],check=True)
