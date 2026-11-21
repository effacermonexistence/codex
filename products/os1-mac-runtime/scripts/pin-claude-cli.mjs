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
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, writeFileSync, chmodSync} from 'node:fs';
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
  try { run('/usr/bin/codesign', ['--verify', '--strict', ...(bundle ? ['--deep'] : []), '-R=' + REQUIREMENT, bundle ?? path], {encoding: 'utf8'}); }
  catch { throw Error(`${version}: the code signature does not satisfy ${REQUIREMENT}`); }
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
