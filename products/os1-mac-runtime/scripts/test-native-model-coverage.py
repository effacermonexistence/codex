#!/usr/bin/env python3
"""Run the actual pure native parser/coverage methods, without probes or HOME reads."""
from pathlib import Path
import os, subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
source=(ROOT/'Sources/OS1/ModelAvailability.swift').read_text()
main=(ROOT/'Sources/OS1/main.swift').read_text()
def block(text,start):
    i=text.index(start); brace=text.index('{',i); depth=1; end=brace+1
    while depth:
        if text[end]=='{': depth+=1
        elif text[end]=='}': depth-=1
        end+=1
    return text[i:end]
# Release 3c: the row type and its parser live in OS1Context (ClaudeCLI.swift),
# with the alias pins (ModelTiers) and the family helper (BackendRecovery).
cli=(ROOT/'Sources/OS1Context/ClaudeCLI.swift').read_text().replace('import Foundation\n','')
tiers=(ROOT/'Sources/OS1Context/ModelTiers.swift').read_text()
recovery=(ROOT/'Sources/OS1Context/BackendRecovery.swift').read_text()
start=tiers.index('    public static let claudeAliasPins'); pins=tiers[start:tiers.index(']',tiers.index('= [',start))+1]
identifier=(ROOT/'Sources/OS1Context/ModelIdentifier.swift').read_text().replace('import Foundation\n','')
program='import Foundation\nimport CoreFoundation\n'+cli+identifier+'\nenum ModelTiers {\n'+pins+'\n}\n'
program+='enum BackendRecovery {\n'+block(recovery,'public static func claudeModelFamily(')+'\n}\n'
program+='typealias NativeClaudeModel = ClaudeNativeRow\n'
program+=block(main,'func isSafeModelIdentifier(')+'\nenum ModelAvailability {\n'
for name in ['claudeRows','hasNoEffortControl','nativeRowRanks','unprofiledResolvedModels']:
    program+=block(source,'static func '+name+'(')+'\n'
program+='}\n'+r'''
let alias = ModelAvailability.claudeRows([["value":"haiku", "resolvedModel":"claude-haiku-5-5"]])
func check(_ ok: Bool, _ label: String) { if !ok { print("FAIL: " + label); exit(1) } }
check(ModelAvailability.unprofiledResolvedModels(alias, profiled:["haiku"]) == ["claude-haiku-5-5"], "alias alone cannot cover resolved ID")
check(ModelAvailability.unprofiledResolvedModels(alias, profiled:["claude-haiku-5-5"]).isEmpty, "resolved profile covers aliases")
let fable = ModelAvailability.claudeRows([["value":"fable", "resolvedModel":"claude-fable-5-2", "supportsEffort":true, "supportedEffortLevels":["max"]]])
check(ModelAvailability.unprofiledResolvedModels(fable, profiled:["fable"]) == ["claude-fable-5-2"], "fable resolved version remains visible")
check(ModelAvailability.unprofiledResolvedModels(alias + alias, profiled:[]).count == 1, "distinct resolved IDs only")
print("native resolved-model coverage: 4 checks passed")
'''
with tempfile.TemporaryDirectory(prefix='os1-model-coverage-',dir=os.environ.get('TMPDIR')) as tmp:
    p=Path(tmp);(p/'main.swift').write_text(program)
    subprocess.run(['xcrun','swiftc','-module-cache-path',str(p/'cache'),str(p/'main.swift'),'-o',str(p/'fixture')],check=True)
    subprocess.run([str(p/'fixture')],check=True)
