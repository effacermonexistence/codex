#!/usr/bin/env node
// Release 3c (IMPLEMENT-BRIEF-3C B2): pin Claude CLI copies into OS-1's own
// folder and write the pins file the App verifies. Run by the operator at
// install, never by the App. Reads no credential; touches neither
// ~/.local/bin/claude nor ~/.local/share/claude (sources are only read).
//
//   node scripts/pin-claude-cli.mjs --primary <version>=<source> [--secondary <version>=<source>]
//        [--dest <dir>] [--expect-sha256 <version>=<sha256>]... [--dry-run]
//
// <source> is a single Mach-O file (copied with `cp -p`) or an app bundle
// `claude.app` (copied with `ditto`; the pinned path is Contents/MacOS/claude).
// Each copy is verified in the order the App verifies it (release 3c fix F4):
// sha256 (and the expected one, if given), then the code signature against the
// anchored requirement (Apple anchor, leaf OU = Team ID Q6L2SF6YDW: `codesign
// --verify --strict [--deep] -R=...`, nothing read from text), and only then
// `--version`, run with the auto-updater off (fix F6: DISABLE_AUTOUPDATER=1) and an empty temporary config
// directory of its own (fix G9, decision 31: CLAUDE_CONFIG_DIR, never the owner's ~/.claude), removed afterwards.
// The pins file is written only when every pin verifies; an existing pinned
// copy of the same version is kept when it is byte-identical, else the run
// stops. --dest is resolved to an absolute path; the App only accepts pins
// inside its own cli/claude folder, which is the default.
//
// Stage 8a K (PIN-N4): `resolvePinned` is the one script-side reader of the pins file. A repository script that
// runs Claude for OS-1 work runs what OS-1 runs: the verified pinned copy, with the auto-updater off; never
// ~/.local/bin/claude, a PATH lookup or a hard-coded path or version (the sweep in fixtures/pin-claude-cli.test.mjs).
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, statSync, writeFileSync, chmodSync} from 'node:fs';
import {homedir, tmpdir} from 'node:os';
import {basename, join, resolve} from 'node:path';

export const TEAM_ID = 'Q6L2SF6YDW';
export const REQUIREMENT = `anchor apple generic and certificate leaf[subject.OU] = "${TEAM_ID}"`;
export const defaultDest = () => join(homedir(), 'Library/Application Support/OS-1/cli/claude');

export function parseArgs(argv) {
  const out = {pins: [], expect: {}, dest: defaultDest(), dryRun: false};
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i], value = argv[i + 1];
    if (flag === '--dry-run') { out.dryRun = true; continue; }
    if (!['--primary', '--secondary', '--dest', '--expect-sha256'].includes(flag) || value === undefined) throw Error(`bad argument: ${flag}`);
    i++;
    if (flag === '--dest') { out.dest = resolve(value); continue; }
    const at = value.indexOf('=');
    if (at < 1) throw Error(`expected <version>=<value>: ${value}`);
    const version = value.slice(0, at), rest = value.slice(at + 1);
    if (!/^[0-9]+\.[0-9]+\.[0-9]+$/.test(version)) throw Error(`bad version: ${version}`);
    if (flag === '--expect-sha256') { if (!/^[0-9a-f]{64}$/.test(rest)) throw Error('bad sha256'); out.expect[version] = rest; continue; }
    out.pins.push({version, source: rest, primary: flag === '--primary'});
  }
  if (out.pins.filter(p => p.primary).length !== 1) throw Error('exactly one --primary is required');
  if (new Set(out.pins.map(p => p.version)).size !== out.pins.length) throw Error('duplicate version');
  if (out.pins.length > 2) throw Error('at most one --secondary');
  return out;
}

export const sha256File = path => createHash('sha256').update(readFileSync(path)).digest('hex');
export const binaryOf = (dir, source) => basename(source).endsWith('.app') ? join(dir, 'claude.app/Contents/MacOS/claude') : join(dir, 'claude');

export function verify(path, version, expected, run = execFileSync, hash = sha256File) {
  const sha = hash(path);
  if (expected && sha !== expected) throw Error(`${version}: sha256 ${sha} is not the expected ${expected}`);
  // Fix F4: the signature is checked against the anchored requirement BEFORE the file is ever executed.
  const bundle = path.includes('.app/Contents/MacOS/') ? path.slice(0, path.indexOf('.app/') + 4) : null;
  // Stage 8a K: the signature check is bounded (60 s), like the version run below (20 s).
  try { run('/usr/bin/codesign', ['--verify', '--strict', ...(bundle ? ['--deep'] : []), '-R=' + REQUIREMENT, bundle ?? path], {encoding: 'utf8', timeout: 60_000}); }
  catch (error) {
    if (error?.code === 'ETIMEDOUT') throw Error(`${version}: the signature check did not finish in 60 s`);
    throw Error(`${version}: the code signature does not satisfy ${REQUIREMENT}`);
  }
  // Fix F6: a pinned copy never updates itself, not even while it is verified. Fix G9: it reads no config but an
  // empty one of its own.
  const configDir = mkdtempSync(join(tmpdir(), 'os1-pin-version-'));
  let reported;
  try {
    chmodSync(configDir, 0o700);
    reported = String(run(path, ['--version'], {encoding: 'utf8', timeout: 20_000,
      env: {PATH: '/usr/bin:/bin', HOME: homedir(), DISABLE_AUTOUPDATER: '1', CLAUDE_CONFIG_DIR: configDir}})).trim();
  } finally { rmSync(configDir, {recursive: true, force: true}); }
  if (!reported.startsWith(version + ' ') && reported !== version) throw Error(`${version}: --version reported ${reported}`);
  return sha;
}

// Stage 8a K (PIN-N4): what a pinned launch adds to its environment (the App: ClaudePinVerifier.launchEnvironment).
export const PINNED_ENV = Object.freeze({DISABLE_AUTOUPDATER: '1'});

// The App's lexical rule (ClaudeCLI.pinPathInside): `dir` is absolute, `path` lies below it, and no component of
// the rest is empty, '.' or '..'.
export function pinPathInside(path, dir) {
  if (typeof path !== 'string' || typeof dir !== 'string') return false;
  const folder = dir.endsWith('/') ? dir.slice(0, -1) : dir;
  if (!folder.startsWith('/') || !path.startsWith(folder + '/')) return false;
  return path.slice(folder.length + 1).split('/').every(part => part !== '' && part !== '.' && part !== '..');
}

const resolved = new Map();

// The pinned copy a repository script runs, verified in the App's order and with the App's refusals (ClaudeCLI
// parsePins, resolve and check; ClaudePinVerifier.pathInside): the pins file's shape; each pin's path inside
// `dest`; then for the primary first (B8: a secondary runs only with a verified primary) and the chosen pin: a
// regular file whose resolved path stays inside the resolved `dest`, its sha256, its code signature, and only then
// `--version`. Any failure throws: nothing is run and there is no fallback to the owner's CLI (S6-L14). `version`
// (default: OS1_CLAUDE_PIN) picks a pinned secondary; without it the primary is returned. It records nothing: no
// receipt, no status file, no backoff. The result is kept per (dest, version) for the process; `cache: null`
// verifies again.
export function resolvePinned({dest = defaultDest(), version = process.env.OS1_CLAUDE_PIN || null, baseEnv = process.env,
                               run = execFileSync, hash = sha256File, realpath = realpathSync, cache = resolved} = {}) {
  const key = dest + '\n' + (version ?? '');
  const answer = pin => Object.freeze({path: pin.path, version: pin.version, sha256: pin.sha256, primary: pin.primary,
                                        env: {...baseEnv, ...PINNED_ENV}});
  if (cache?.has(key)) return answer(cache.get(key));
  const file = join(dest, 'pins.json');
  let bytes;
  try { bytes = readFileSync(file); } catch (error) {
    if (error?.code === 'ENOENT' || error?.code === 'ENOTDIR')
      throw Error(`no pins file at ${file}: pin with scripts/pin-claude-cli.mjs (scripts never run ~/.local/bin/claude or a PATH lookup)`);
    throw Error(`pins file unreadable (${error?.code ?? 'error'}): Claude is not run`);
  }
  if (bytes.length > 16_384) throw Error('pins file too large: Claude is not run');
  let parsed;
  try { parsed = JSON.parse(bytes.toString('utf8')); } catch { throw Error('pins file is not valid JSON: Claude is not run'); }
  const pins = parsed?.pins;
  if (typeof parsed !== 'object' || parsed === null || parsed.schema !== 1 || !Array.isArray(pins) || pins.length < 1 || pins.length > 2 ||
      pins.some(pin => typeof pin !== 'object' || pin === null || typeof pin.primary !== 'boolean') ||
      pins.filter(pin => pin.primary).length !== 1 || new Set(pins.map(pin => pin.version)).size !== pins.length)
    throw Error('pins file schema, count or primary: Claude is not run');
  for (const pin of pins) {
    if (typeof pin.path !== 'string' || !pinPathInside(pin.path, dest) || Buffer.byteLength(pin.path) > 1_024 ||
        typeof pin.version !== 'string' || !/^[0-9]+\.[0-9]+\.[0-9]+$/.test(pin.version) ||
        typeof pin.sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(pin.sha256) || pin.teamID !== TEAM_ID)
      throw Error(`pin ${String(pin.version)} is malformed: Claude is not run`);
  }
  const primary = pins.find(pin => pin.primary);
  const chosen = version ? pins.find(pin => pin.version === version) : primary;
  if (!chosen) throw Error(`${version} is not pinned (pinned: ${pins.map(pin => pin.version).join(', ')})`);
  const check = pin => {
    let kind;
    try { kind = lstatSync(pin.path); } catch { throw Error(`pin ${pin.version}: file missing: Claude is not run`); }
    if (!kind.isFile()) throw Error(`pin ${pin.version}: not a regular file: Claude is not run`);
    let real, folder;
    try { real = realpath(pin.path); folder = realpath(dest); } catch { throw Error(`pin ${pin.version}: file missing: Claude is not run`); }
    if (!pinPathInside(real, folder)) throw Error(`pin ${pin.version} resolves outside ${dest}: Claude is not run`);
    verify(pin.path, pin.version, pin.sha256, run, hash);
  };
  if (chosen !== primary) check(primary);
  check(chosen);
  cache?.set(key, chosen);
  return answer(chosen);
}

export function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  const pins = [];
  for (const pin of args.pins) {
    if (!existsSync(pin.source)) throw Error(`${pin.version}: source missing: ${pin.source}`);
    const dir = join(args.dest, pin.version), target = binaryOf(dir, pin.source);
    if (!args.dryRun) {
      mkdirSync(dir, {recursive: true, mode: 0o700});
      if (existsSync(target)) {
        const source = basename(pin.source).endsWith('.app') ? join(pin.source, 'Contents/MacOS/claude') : pin.source;
        if (sha256File(target) !== sha256File(source)) throw Error(`${pin.version}: a different copy is already pinned at ${target}`);
      } else if (basename(pin.source).endsWith('.app')) execFileSync('/usr/bin/ditto', [pin.source, join(dir, 'claude.app')]);
      else execFileSync('/bin/cp', ['-p', pin.source, target]);
    }
    const path = args.dryRun ? (basename(pin.source).endsWith('.app') ? join(pin.source, 'Contents/MacOS/claude') : pin.source) : target;
    const sha = verify(path, pin.version, args.expect[pin.version]);
    pins.push({version: pin.version, path: target, sha256: sha, teamID: TEAM_ID, primary: pin.primary});
  }
  const file = {schema: 1, pins};
  if (args.dryRun) { process.stdout.write(JSON.stringify(file, null, 2) + '\n'); return file; }
  const out = join(args.dest, 'pins.json'), tmp = out + '.tmp';
  writeFileSync(tmp, JSON.stringify(file, null, 2) + '\n', {mode: 0o600});
  renameSync(tmp, out); chmodSync(out, 0o600);
  process.stdout.write(`pinned ${pins.map(p => p.version + (p.primary ? ' (primary)' : '')).join(', ')} -> ${out}\n`);
  return file;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try { main(); } catch (error) { process.stderr.write(`pin-claude-cli: ${error.message}\n`); process.exit(1); }
}
