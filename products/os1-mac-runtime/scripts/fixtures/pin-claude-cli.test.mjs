// Release 3c fixes F4 and F6 for the operator's pin script: a candidate copy is hashed, then its signature is
// checked against the anchored requirement, and only then run (--version, auto-updater off). Injected runner
// and hasher: no process, no file copied, no pins file written.
import test from 'node:test';
import assert from 'node:assert/strict';
import {dirname, isAbsolute, join} from 'node:path';
import {existsSync, readdirSync, statSync} from 'node:fs';
import {homedir, tmpdir} from 'node:os';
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

// Release 3c fix G9 (decision 31): the --version run uses an empty temporary config directory of its own, never the
// owner's ~/.claude; the directory is removed afterwards, also when the version does not match.
test('fix G9: the version run gets an empty temporary CLAUDE_CONFIG_DIR, removed afterwards', () => {
  const seen = [];
  const run = (file, args, options) => {
    if (file === '/usr/bin/codesign') return '';
    const dir = options?.env?.CLAUDE_CONFIG_DIR;
    seen.push({dir, empty: dir ? readdirSync(dir).length === 0 : null, mode: dir ? statSync(dir).mode & 0o777 : null});
    return '2.1.290 (Claude Code)\n';
  };
  verify('/pins/2.1.290/claude', '2.1.290', SHA, run, () => SHA);
  assert.equal(seen.length, 1);
  assert.ok(seen[0].dir && isAbsolute(seen[0].dir) && dirname(seen[0].dir) === tmpdir(), String(seen[0].dir));
  assert.notEqual(seen[0].dir, join(homedir(), '.claude'));
  assert.equal(seen[0].empty, true);
  assert.equal(seen[0].mode, 0o700);
  assert.equal(existsSync(seen[0].dir), false, 'removed after the run');
  const failed = [];
  assert.throws(() => verify('/pins/2.1.290/claude', '2.1.290', SHA, (file, args, options) => {
    if (file === '/usr/bin/codesign') return '';
    failed.push(options.env.CLAUDE_CONFIG_DIR); return '2.1.999 (Claude Code)\n';
  }, () => SHA), /--version reported/);
  assert.equal(existsSync(failed[0]), false, 'removed after a mismatching run too');
});
