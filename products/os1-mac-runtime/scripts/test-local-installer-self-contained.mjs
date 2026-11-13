#!/usr/bin/env node
// Isolated private-copy packaging/call-site proof; no HOME/Core/process discovery.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {pathToFileURL, fileURLToPath} from 'node:url';
const here=path.dirname(fileURLToPath(import.meta.url));
const root=fs.mkdtempSync(path.join(os.tmpdir(),'os1-installer-copy-'));
let checks=0;
try {
 const copied=path.join(root,'install-local-verified.mjs');
 fs.copyFileSync(path.join(here,'install-local-verified.mjs'),copied);
 assert(!fs.existsSync(path.join(root,'retire-dead-rcc-owner.py')));checks++;
 const {deadOwnerRetirementPython,retireDeadRCCOwner}=await import(pathToFileURL(copied));
 assert.equal(deadOwnerRetirementPython,fs.readFileSync(path.join(here,'retire-dead-rcc-owner.py'),'utf8'));checks++;
 const expected={sha256:'a'.repeat(64),dev:'12',ino:'345'};
 const receipt={schema:1,hadGateway:false,retiredDeadOwner:true};
 let calls=0;
 const actual=retireDeadRCCOwner({home:'/private/fixture/home',expected,execute:(exe,args,options)=>{
  calls++;assert.equal(exe,'/usr/bin/python3');checks++;
  assert.deepEqual(args,['-c',deadOwnerRetirementPython,'--home','/private/fixture/home',
   '--expected-sha256',expected.sha256,'--expected-dev',expected.dev,'--expected-ino',expected.ino]);checks++;
  assert.equal(options.timeout,30000);checks++;
  return JSON.stringify(receipt);
 }});
 assert.deepEqual(actual,receipt);checks++;
 assert.equal(calls,1);checks++;
 console.log(`OS1 self-update single-file installer: ${checks} checks PASS; copied artifact imported, exact helper bytes/call verified; execution mocked`);
} finally {fs.rmSync(root,{recursive:true,force:true});}
