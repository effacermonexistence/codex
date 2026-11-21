// Release 3c fixes F4 and F6 for the operator's pin script: a candidate copy is hashed, then its signature is
// checked against the anchored requirement, and only then run (--version, auto-updater off). Injected runner
// and hasher: no process, no file copied, no pins file written.
import test from 'node:test';
import assert from 'node:assert/strict';
import {isAbsolute} from 'node:path';
import {verify, parseArgs, REQUIREMENT} from '../pin-claude-cli.mjs';

const SHA = 'a'.repeat(64);
function runner(log, {signed = true, version = '2.1.290 (Claude Code)'} = {}) {
  return (file, args, options) => {
    log.push({file, args, env: options?.env ?? null});
    if (file === '/usr/bin/codesign') { if (!signed) throw Error('code failed to satisfy specified code requirement(s)'); return ''; }
    return version + '\n';
  };
}

test('fix F4: hash, then the anchored signature requirement, then the version run with the auto-updater off', () => {
  const log = [];
  assert.equal(verify('/pins/2.1.290/claude', '2.1.290', SHA, runner(log), () => SHA), SHA);
  assert.deepEqual(log.map(entry => entry.file), ['/usr/bin/codesign', '/pins/2.1.290/claude']);
  assert.deepEqual(log[0].args, ['--verify', '--strict', '-R=' + REQUIREMENT, '/pins/2.1.290/claude']);
  assert.equal(REQUIREMENT, 'anchor apple generic and certificate leaf[subject.OU] = "Q6L2SF6YDW"');
  assert.equal(log[1].env.DISABLE_AUTOUPDATER, '1');
  // A bundle is verified deep, at its .app root.
  const bundle = [];
  verify('/pins/2.1.325/claude.app/Contents/MacOS/claude', '2.1.325', null, runner(bundle, {version: '2.1.325 (Claude Code)'}), () => SHA);
  assert.deepEqual(bundle[0].args, ['--verify', '--strict', '--deep', '-R=' + REQUIREMENT, '/pins/2.1.325/claude.app']);
});

test('fix F4: a copy whose hash differs, or whose signature fails the requirement, is never executed', () => {
  const wrongHash = [];
  assert.throws(() => verify('/pins/2.1.290/claude', '2.1.290', SHA, runner(wrongHash), () => 'b'.repeat(64)), /is not the expected/);
  assert.deepEqual(wrongHash, []);
  const unsigned = [];
  assert.throws(() => verify('/pins/2.1.290/claude', '2.1.290', SHA, runner(unsigned, {signed: false}), () => SHA), /does not satisfy/);
  assert.deepEqual(unsigned.map(entry => entry.file), ['/usr/bin/codesign']);
});

test('--dest is resolved to an absolute path (the App rejects relative pin paths)', () => {
  const parsed = parseArgs(['--primary', '2.1.290=/tmp/source', '--dest', 'relative/pins']);
  assert.ok(isAbsolute(parsed.dest), parsed.dest);
});
