#!/usr/bin/env python3
"""OS-1 build 449, ship review 3: compile and run the standalone RCC Runtime Gateway client fixture
(scripts/fixtures/RCCRuntimeGatewayClientFixture.swift with Sources/OS1/RCCRuntimeGatewayClient.swift, the
RCC_CLIENT_STANDALONE stubs, and the OS1Context/OS1System objects of a finished build) and run:

  --owner-correction-only    the owner's correction end to end: the CLI's own argument parser, the client's fixture
                             path (private-root owner, health, os1.rcc.correct) to a fixture gateway that runs the REAL
                             bridge plugin over a REAL Core state with a law-routed delivered task; Core's receipt
                             passes the client's receipt check; the private owner-corrections.jsonl carries the task.
  --resource-projection-only the real Core public projection through the client's snapshot validator.

Offline and zero quota: no OpenClaw, provider, model, network (loopback only) or live HOME state.
OS1_CONTEXT_TEST_BUILD_ROOT names the build (default .build/debug; build-release passes the release build);
OS1_RCC_CONTRACT_NODE names a Node with no space in its path (default ~/.local/share/node-v24.20.0/bin/node)."""
import os, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
build = Path(os.environ.get('OS1_CONTEXT_TEST_BUILD_ROOT', str(ROOT / '.build/debug'))).resolve()
objects = sorted((build / 'OS1Context.build').glob('*.o')) + sorted((build / 'OS1System.build').glob('*.o'))
assert objects, 'build OS1Context first; never substitute preinstalled module objects'
node = os.environ.get('OS1_RCC_CONTRACT_NODE', str(Path.home() / '.local/share/node-v24.20.0/bin/node'))
assert ' ' not in node and os.access(node, os.X_OK), 'a Node with no space in its path is required: ' + node
with tempfile.TemporaryDirectory(prefix='os1-rcc-client-fixture-build-') as d:
    binary = Path(d) / 'fixture'
    subprocess.run(['swiftc', '-parse-as-library', '-D', 'RCC_CLIENT_STANDALONE',
                    str(ROOT / 'scripts/fixtures/RCCRuntimeGatewayClientFixture.swift'),
                    str(ROOT / 'Sources/OS1/RCCRuntimeGatewayClient.swift'),
                    '-I', str(build / 'Modules'), '-Xcc', '-fmodule-map-file=' + str(build / 'OS1System.build/module.modulemap'),
                    '-Xcc', '-I' + str(ROOT / 'Sources/OS1System/include'), *[str(o) for o in objects], '-o', str(binary)], check=True)
    env = dict(os.environ, OS1_RCC_CONTRACT_NODE=node)
    for mode in ['--owner-correction-only', '--resource-projection-only']:
        result = subprocess.run([str(binary), mode], env=env, capture_output=True, text=True, timeout=300)
        sys.stdout.write(result.stdout)
        if result.returncode != 0:
            sys.stderr.write(result.stderr[-4000:])
            sys.exit('RCC Runtime Gateway client fixture failed: ' + mode)
print('PASS: RCC Runtime Gateway client fixture (owner correction end to end, resource projection); model/provider calls 0')
