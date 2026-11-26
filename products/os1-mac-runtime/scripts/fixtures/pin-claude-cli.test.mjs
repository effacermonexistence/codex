// Release 3c fixes F4 and F6 for the operator's pin script: a candidate copy is hashed, then its signature is
// checked against the anchored requirement, and only then run (--version, auto-updater off). Injected runner
// and hasher: no process, no file copied, no pins file written.
import test from 'node:test';
import assert from 'node:assert/strict';
import {dirname, isAbsolute, join} from 'node:path';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync} from 'node:fs';
import {homedir, tmpdir} from 'node:os';
import {fileURLToPath} from 'node:url';
import {verify, parseArgs, REQUIREMENT, TEAM_ID, PINNED_ENV, pinPathInside, resolvePinned} from '../pin-claude-cli.mjs';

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

// ---- Stage 8a K (PIN-N4): repository scripts resolve the pinned Claude CLI. A private temporary pins folder with a
// pins file and empty pinned files, an injected runner and hasher: no process is started, and neither the
// machine's pins nor the owner's own Claude install is read.
const SHA2 = 'b'.repeat(64);
function pinsFolder({primary = '2.1.290', secondary = '2.1.325', write = true, mutate = file => file} = {}) {
  const dest = mkdtempSync(join(tmpdir(), 'os1-pin-resolve-'));
  const pins = [{version: primary, path: join(dest, primary, 'claude'), sha256: SHA, teamID: TEAM_ID, primary: true},
                ...(secondary ? [{version: secondary, path: join(dest, secondary, 'claude'), sha256: SHA2, teamID: TEAM_ID, primary: false}] : [])];
  for (const pin of pins) { mkdirSync(dirname(pin.path), {recursive: true}); writeFileSync(pin.path, ''); }
  const file = mutate({schema: 1, pins});
  if (write) writeFileSync(join(dest, 'pins.json'), typeof file === 'string' ? file : JSON.stringify(file, null, 2) + '\n');
  return {dest, pins, cleanup: () => rmSync(dest, {recursive: true, force: true})};
}
// The fake codesign and `--version` of a pinned copy; `unsigned` and `stuck` name versions whose signature fails or
// whose signature check never finishes.
function pinRunner(log, {unsigned = [], stuck = []} = {}) {
  return (file, args, options) => {
    log.push({file, args, timeout: options?.timeout ?? null, env: options?.env ?? null});
    const version = /\/([0-9]+\.[0-9]+\.[0-9]+)\//.exec(file === '/usr/bin/codesign' ? args.at(-1) : file)?.[1];
    if (file === '/usr/bin/codesign') {
      if (stuck.includes(version)) throw Object.assign(Error('spawnSync /usr/bin/codesign ETIMEDOUT'), {code: 'ETIMEDOUT'});
      if (unsigned.includes(version)) throw Error('code failed to satisfy specified code requirement(s)');
      return '';
    }
    return version + ' (Claude Code)\n';
  };
}
const hashOf = pins => path => pins.find(pin => pin.path === path)?.sha256 ?? 'f'.repeat(64);
const resolveIn = (folder, log, options = {}) => resolvePinned({dest: folder.dest, version: null, baseEnv: {PATH: '/usr/bin', KEEP: 'yes'},
  run: pinRunner(log, options.runner), hash: hashOf(folder.pins), cache: null, ...options.with});

test('K1: the primary is resolved from the pins file, verified in the App order, with the auto-updater off', () => {
  const folder = pinsFolder(), log = [];
  try {
    const got = resolveIn(folder, log);
    assert.deepEqual({path: got.path, version: got.version, sha256: got.sha256, primary: got.primary},
                     {path: join(folder.dest, '2.1.290/claude'), version: '2.1.290', sha256: SHA, primary: true});
    assert.deepEqual(PINNED_ENV, {DISABLE_AUTOUPDATER: '1'});
    assert.deepEqual(got.env, {PATH: '/usr/bin', KEEP: 'yes', DISABLE_AUTOUPDATER: '1'}, 'the base environment is kept, the auto-updater is off');
    assert.ok(Object.isFrozen(got));
    assert.deepEqual(log.map(entry => entry.file), ['/usr/bin/codesign', join(folder.dest, '2.1.290/claude')]);
    assert.deepEqual(log[1].args, ['--version']);
    assert.equal(log[1].env.DISABLE_AUTOUPDATER, '1');
    assert.ok(log.every(entry => entry.file === '/usr/bin/codesign' || entry.file.startsWith(folder.dest + '/')), 'nothing outside the pins folder is run');
  } finally { folder.cleanup(); }
});

test('K2: a requested secondary is returned after the primary has verified (B8)', () => {
  const folder = pinsFolder(), log = [];
  try {
    const got = resolveIn(folder, log, {with: {version: '2.1.325'}});
    assert.deepEqual({path: got.path, version: got.version, sha256: got.sha256, primary: got.primary},
                     {path: join(folder.dest, '2.1.325/claude'), version: '2.1.325', sha256: SHA2, primary: false});
    assert.equal(got.env.DISABLE_AUTOUPDATER, '1');
    assert.deepEqual(log.map(entry => entry.file), ['/usr/bin/codesign', join(folder.dest, '2.1.290/claude'),
                                                    '/usr/bin/codesign', join(folder.dest, '2.1.325/claude')]);
    assert.equal(log[0].args.at(-1), join(folder.dest, '2.1.290/claude'), 'the primary is verified first');
  } finally { folder.cleanup(); }
});

test('K3: a version that is not pinned stops the script; nothing runs and the primary is not used instead', () => {
  const folder = pinsFolder(), log = [];
  try {
    assert.throws(() => resolveIn(folder, log, {with: {version: '2.1.400'}}), /^Error: 2\.1\.400 is not pinned \(pinned: 2\.1\.290, 2\.1\.325\)$/);
    assert.deepEqual(log, []);
  } finally { folder.cleanup(); }
});

test('K4: without a pins file nothing runs and no path is returned (never the owner\'s CLI)', () => {
  const folder = pinsFolder({write: false}), log = [];
  try {
    assert.throws(() => resolveIn(folder, log), /^Error: no pins file at .*pins\.json: pin with scripts\/pin-claude-cli\.mjs/);
    assert.throws(() => resolveIn({...folder, dest: join(folder.dest, 'absent')}, log), /no pins file/);
    assert.throws(() => resolveIn({...folder, dest: join(folder.dest, '2.1.290/claude')}, log), /no pins file/, 'a file where the folder should be');
    assert.deepEqual(log, []);
  } finally { folder.cleanup(); }
});

test('K5: a malformed pins file stops the script; nothing runs', () => {
  const cases = [
    [() => 'not json {', /pins file is not valid JSON: Claude is not run/],
    [file => ({...file, schema: 2}), /pins file schema, count or primary: Claude is not run/],
    [file => ({...file, pins: file.pins.map(pin => ({...pin, primary: true}))}), /pins file schema, count or primary/],
    [file => ({...file, pins: file.pins.map(pin => ({...pin, primary: false}))}), /pins file schema, count or primary/],
    [file => ({...file, pins: [...file.pins, {...file.pins[1], version: '2.1.330'}]}), /pins file schema, count or primary/],
    [file => ({...file, pins: file.pins.map(pin => ({...pin, version: '2.1.290'}))}), /pins file schema, count or primary/],
    [file => ({...file, pins: file.pins.map(pin => ({...pin, teamID: 'ABCDE12345'}))}), /pin 2\.1\.290 is malformed: Claude is not run/],
    [file => ({...file, pins: file.pins.map(pin => ({...pin, sha256: pin.sha256.toUpperCase()}))}), /is malformed/],
    [file => ({...file, pins: [{...file.pins[0], version: '2.1'}]}), /is malformed/],
    [file => JSON.stringify(file) + ' '.repeat(16_384), /pins file too large: Claude is not run/],
  ];
  for (const [mutate, expected] of cases) {
    const folder = pinsFolder({mutate}), log = [];
    try {
      assert.throws(() => resolveIn(folder, log), expected);
      assert.throws(() => resolveIn(folder, log, {with: {version: '2.1.325'}}), expected);
      assert.deepEqual(log, [], String(expected));
    } finally { folder.cleanup(); }
  }
});

test('K6: a pin outside the pins folder, lexically or through a symlink, stops the script; nothing runs', () => {
  assert.equal(pinPathInside('/pins/2.1.290/claude', '/pins'), true);
  assert.equal(pinPathInside('/pins/2.1.290/claude', '/pins/'), true);
  for (const path of ['/usr/local/bin/claude', '/pins', '/pins/', '/pins/../claude', '/pins/./claude', '/pins//claude', '/pinsx/claude', 'pins/claude'])
    assert.equal(pinPathInside(path, '/pins'), false, path);
  assert.equal(pinPathInside('pins/claude', 'pins'), false, 'a relative folder holds nothing');
  const outside = mkdtempSync(join(tmpdir(), 'os1-pin-outside-'));
  try {
    writeFileSync(join(outside, 'claude'), '');
    const lexical = pinsFolder({mutate: file => ({...file, pins: [{...file.pins[0], path: '/usr/local/bin/claude'}, file.pins[1]]})}), log = [];
    try { assert.throws(() => resolveIn(lexical, log), /pin 2\.1\.290 is malformed: Claude is not run/); } finally { lexical.cleanup(); }
    // The pinned name is a symlink to a file outside: the App runs regular files only.
    const link = pinsFolder();
    try {
      rmSync(link.pins[0].path); symlinkSync(join(outside, 'claude'), link.pins[0].path);
      assert.throws(() => resolveIn(link, log), /pin 2\.1\.290: not a regular file: Claude is not run/);
    } finally { link.cleanup(); }
    // A directory of the pinned path is a symlink out of the folder: the resolved path escapes it.
    const escaped = pinsFolder();
    try {
      rmSync(join(escaped.dest, '2.1.290'), {recursive: true}); symlinkSync(outside, join(escaped.dest, '2.1.290'));
      assert.throws(() => resolveIn(escaped, log), /pin 2\.1\.290 resolves outside .*: Claude is not run/);
      assert.throws(() => resolveIn(escaped, log, {with: {version: '2.1.325'}}), /pin 2\.1\.290 resolves outside/, 'the primary is checked first');
    } finally { escaped.cleanup(); }
    const missing = pinsFolder();
    try {
      rmSync(missing.pins[0].path);
      assert.throws(() => resolveIn(missing, log), /pin 2\.1\.290: file missing: Claude is not run/);
    } finally { missing.cleanup(); }
    assert.deepEqual(log, []);
  } finally { rmSync(outside, {recursive: true, force: true}); }
});

test('K7: a pinned copy whose hash differs or whose signature fails is never executed', () => {
  const folder = pinsFolder(), wrongHash = [], unsigned = [];
  try {
    assert.throws(() => resolveIn(folder, wrongHash, {with: {hash: () => 'c'.repeat(64)}}), /2\.1\.290: sha256 c{64} is not the expected a{64}/);
    assert.deepEqual(wrongHash, []);
    assert.throws(() => resolveIn(folder, unsigned, {runner: {unsigned: ['2.1.290']}}), /2\.1\.290: the code signature does not satisfy/);
    assert.deepEqual(unsigned.map(entry => entry.file), ['/usr/bin/codesign']);
  } finally { folder.cleanup(); }
});

test('K8: a secondary never runs while the primary does not verify (B8)', () => {
  const folder = pinsFolder(), log = [];
  try {
    assert.throws(() => resolveIn(folder, log, {with: {version: '2.1.325'}, runner: {unsigned: ['2.1.290']}}), /2\.1\.290: the code signature does not satisfy/);
    assert.deepEqual(log.map(entry => entry.file), ['/usr/bin/codesign']);
    assert.equal(log[0].args.at(-1), join(folder.dest, '2.1.290/claude'));
    const hashed = [];
    assert.throws(() => resolveIn(folder, hashed, {with: {version: '2.1.325', hash: path => path.includes('2.1.290') ? 'c'.repeat(64) : SHA2}}),
                  /2\.1\.290: sha256/);
    assert.deepEqual(hashed, []);
  } finally { folder.cleanup(); }
});

test('K9: the signature check is bounded; one that does not finish stops the script and the copy is not run', () => {
  const folder = pinsFolder(), log = [], stuck = [];
  try {
    resolveIn(folder, log);
    assert.equal(log[0].file, '/usr/bin/codesign');
    assert.equal(log[0].timeout, 60_000);
    assert.equal(log[1].timeout, 20_000);
    assert.throws(() => resolveIn(folder, stuck, {runner: {stuck: ['2.1.290']}}), /^Error: 2\.1\.290: the signature check did not finish in 60 s$/);
    assert.deepEqual(stuck.map(entry => entry.file), ['/usr/bin/codesign']);
  } finally { folder.cleanup(); }
});

test('K11: a resolution is verified once per folder and version in a process; each caller gets its own environment', () => {
  const folder = pinsFolder(), log = [], cache = new Map();
  try {
    const first = resolveIn(folder, log, {with: {cache}});
    const again = resolveIn(folder, log, {with: {cache, baseEnv: {OTHER: '1'}}});
    assert.equal(log.length, 2, 'the second call runs nothing');
    assert.equal(again.path, first.path);
    assert.deepEqual(again.env, {OTHER: '1', DISABLE_AUTOUPDATER: '1'});
    resolveIn(folder, log, {with: {cache, version: '2.1.325'}});
    assert.equal(log.length, 6, 'another version is verified (the primary first)');
  } finally { folder.cleanup(); }
});

// K10: no top-level OS-1 script runs the owner's CLI, a PATH lookup of `claude`, or a hard-coded pinned path or
// version. Comment lines are skipped; the resolver's own refusal sentence is the one allowed mention.
test('K10: repository scripts name no Claude CLI path or version and run no `claude` by name', () => {
  const scripts = join(dirname(fileURLToPath(import.meta.url)), '..');
  const patterns = [
    [/\.local\/bin\/claude/, "the owner's CLI path"],
    [/\b(?:spawn|spawnSync|execFile|execFileSync|run|command)\(\s*['"]claude['"]/, 'a PATH lookup of claude'],
    [/cli\/claude\/[0-9]+\.[0-9]+\.[0-9]+/, 'a hard-coded pinned path'],
    [/share\/claude\/versions\/[0-9]/, "a hard-coded version of the owner's install"],
  ];
  const allowed = line => line.includes('(scripts never run ~/.local/bin/claude or a PATH lookup)');
  const found = [];
  let swept = 0;
  for (const name of readdirSync(scripts).sort()) {
    if (!/\.(mjs|js|py|sh|command)$/.test(name) || !statSync(join(scripts, name)).isFile()) continue;
    swept++;
    readFileSync(join(scripts, name), 'utf8').split('\n').forEach((line, index) => {
      const text = line.trim();
      if (text.startsWith('//') || text.startsWith('#') || text.startsWith('*') || text.startsWith('/*') || allowed(line)) return;
      for (const [pattern, what] of patterns) if (pattern.test(line)) found.push(`${name}:${index + 1}: ${what}`);
    });
  }
  assert.ok(swept > 100, `the sweep read ${swept} scripts`);
  assert.deepEqual(found, []);
  // The two scripts that run Claude for OS-1 work take the path AND the environment from the resolver.
  const audit = readFileSync(join(scripts, 'routing-law-audit-dispatch.mjs'), 'utf8');
  const fleet = readFileSync(join(scripts, 'verify-native-fleet.mjs'), 'utf8');
  assert.match(audit, /const claude = resolvePinned\(\);\n\s+const stdout = await run\(claude\.path, \[/);
  assert.match(audit, /'--output-format', 'json'\], request, 900_000, claude\.env\);/);
  assert.match(audit, /spawn\(command, args, \{stdio: \['pipe', 'pipe', 'pipe'\], \.\.\.\(env \? \{env\} : \{\}\)\}\)/);
  assert.match(fleet, /const pinned = profile === 'claude' \? resolvePinned\(\{baseEnv: env\}\) : null;\n\s+const binary = pinned \? pinned\.path : \[/);
  assert.match(fleet, /spawn\(binary,argv,\{cwd:workspace,env:pinned \? pinned\.env : env,stdio:/);
});
