#!/usr/bin/env node
// Pure comparison with an injected lsregister: no HOME/live installation,
// LaunchServices change, process signalling, credentials or model calls.
import assert from 'node:assert/strict';
import { keepOnlyInstalledRegistration, LSREGISTER } from './install-local-verified.mjs';

let checks = 0;
const check = fn => { fn(); checks++; };
const app = '/Users/owner/Applications/OS-1 CLODEX.app';
const backup = '/Users/owner/.os1/recovery/r1/OS-1 CLODEX.app';
const unadopted = '/Users/owner/.os1/recovery/r1/unadopted-app.app';
const stage = '/Users/owner/Applications/.os1-verified-449-1.app';
const source = '/Users/owner/Library/Caches/OS-1/releases/x/stage/Applications/OS-1 CLODEX.app';

// A successful install: the previous app sits in recovery and the build's
// staged copy remains; the hidden stage was renamed into place. Only the
// installed app keeps its entry; a copy named twice is unregistered once.
check(() => {
  const present = new Set([app, backup, source]), calls = [];
  const result = keepOnlyInstalledRegistration({ app, copies: [backup, unadopted, stage, source, backup, app],
    execute: (exe, args) => { calls.push([exe, ...args]); return 0; }, exists: file => present.has(file) });
  assert.deepEqual(result, { unregistered: [backup, source], notListed: [], registered: true });
  assert.deepEqual(calls, [[LSREGISTER, '-u', backup], [LSREGISTER, '-u', source], [LSREGISTER, '-f', app]]);
});
// A rollback moved the predecessor back and the new build aside: the new
// build loses its entry, the restored app keeps one.
check(() => {
  const present = new Set([app, unadopted, source]), calls = [];
  const result = keepOnlyInstalledRegistration({ app, copies: [backup, unadopted, stage, source],
    execute: (exe, args) => { calls.push(args); return 0; }, exists: file => present.has(file) });
  assert.deepEqual(result.unregistered, [unadopted, source]);
  assert.deepEqual(calls.at(-1), ['-f', app]);
});
// A copy the list does not hold (lsregister -u exits 1) is reported as not
// listed, never thrown, and never touches the installed app's entry.
check(() => {
  const present = new Set([app, backup]);
  const result = keepOnlyInstalledRegistration({ app, copies: [backup],
    execute: (exe, args) => args[0] === '-u' ? 1 : 0, exists: file => present.has(file) });
  assert.deepEqual(result, { unregistered: [], notListed: [backup], registered: true });
});
// The list command is the system's LaunchServices tool, called by path.
check(() => assert.equal(LSREGISTER,
  '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'));
console.log(`PASS: ${checks} installer LaunchServices checks; no live list change`);
