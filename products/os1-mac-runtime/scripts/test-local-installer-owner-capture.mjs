#!/usr/bin/env node
import assert from 'node:assert/strict';
import fs from 'node:fs';import os from 'node:os';import path from 'node:path';import {createHash} from 'node:crypto';
import {captureRCCOwner} from './install-local-verified.mjs';
const temp=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'os1-owner-capture-')));
const home=path.join(temp,'home'), parent=path.join(home,'.os1'), root=path.join(parent,'rcc-runtime');
fs.mkdirSync(root,{recursive:true,mode:0o700});fs.chmodSync(parent,0o700);fs.chmodSync(root,0o700);
const owner=path.join(root,'transport-owner.json');let checks=0;
const check=fn=>{fn();checks++;};
const write=bytes=>{fs.writeFileSync(owner,bytes,{mode:0o600});fs.chmodSync(owner,0o600);};
try {
 write('{"schema":1,"pid":42}');const bytes=fs.readFileSync(owner),info=fs.statSync(owner,{bigint:true});
 check(()=>assert.deepEqual(captureRCCOwner(owner),{sha256:createHash('sha256').update(bytes).digest('hex'),dev:String(info.dev),ino:String(info.ino)}));
 fs.chmodSync(owner,0o644);check(()=>assert.throws(()=>captureRCCOwner(owner),/custody/));fs.chmodSync(owner,0o600);
 fs.linkSync(owner,path.join(root,'alias'));check(()=>assert.throws(()=>captureRCCOwner(owner),/custody/));fs.unlinkSync(path.join(root,'alias'));
 fs.renameSync(owner,path.join(root,'saved'));fs.symlinkSync(path.join(root,'saved'),owner);check(()=>assert.throws(()=>captureRCCOwner(owner)));fs.unlinkSync(owner);
 write('x'.repeat(16385));check(()=>assert.throws(()=>captureRCCOwner(owner),/custody/));
 write('');check(()=>assert.throws(()=>captureRCCOwner(owner),/custody/));write('small');
 fs.chmodSync(root,0o755);check(()=>assert.throws(()=>captureRCCOwner(owner),/root custody/));fs.chmodSync(root,0o700);
 fs.chmodSync(parent,0o755);check(()=>assert.throws(()=>captureRCCOwner(owner),/root custody/));fs.chmodSync(parent,0o700);
 const alias=path.join(parent,'alias-root');fs.symlinkSync(root,alias);check(()=>assert.throws(()=>captureRCCOwner(path.join(alias,'transport-owner.json')),/aliases/));
 console.log(`OS1 RCC owner capture: ${checks} checks PASS; temporary files only`);
} finally {fs.rmSync(temp,{recursive:true,force:true});}
