import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync, readdirSync, renameSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Database } from '../lib/carry/database.ts';
import { localLogin } from '../lib/carry/identity.ts';
import { execute } from '../lib/carry/workspace.ts';
import { firstText } from '../lib/carry/contract.ts';

test('rotating a test store starts two empty accounts without touching neighboring stores',async t=>{
  // The three locations are disposable stand-ins. Never resolve or reset a configured user path.
  const scratch=mkdtempSync(join(tmpdir(),'carry-environments-'));
  t.after(()=>rmSync(scratch,{recursive:true}));
  const file=(name:string)=>join(scratch,name,'accounts.sqlite');
  const contents=(name:string)=>readdirSync(join(scratch,name)).sort().map(path=>({
    path,bytes:readFileSync(join(scratch,name,path)),
  }));
  async function register(db:Database,handle:string) {
    const {token}=await localLogin(db,{action:'register',label:'Web',handle,password:randomUUID()});
    const data=execute(db,'development',token,{action:'read'}).reply.data!;
    assert.deepEqual(data.notes,[]);
    assert.deepEqual(data.spaces,[]);
    assert.deepEqual(data.reviews,[]);
    return {owner:data.owner,token};
  }
  async function create(db:Database,handle:string,text:string) {
    const session=await register(db,handle);
    const saved=execute(db,'development',session.token,{
      action:'save',owner:session.owner,operation:randomUUID(),space:randomUUID(),spaceTitle:'Field notes',
      note:randomUUID(),base:0,block:randomUUID(),title:'Riverside notes',text,
    }).reply;
    assert.equal(saved.receipt?.revision,1);
    return session;
  }

  const sentinels=[];
  for (const name of ['personal','reviewer']) {
    const db=new Database(file(name));
    try {
      const session=await create(db,'riverbank',name+' example');
      sentinels.push({name,session});
    } finally { db.close(); }
  }
  const before=sentinels.map(s=>contents(s.name));
  const handles=['riverbank','tidetable'];
  const original=new Database(file('test'));
  const sessions=[];
  try {
    for (const handle of handles) sessions.push(await create(original,handle,'Test '+handle));
    assert.notEqual(sessions[0].owner,sessions[1].owner);
    for (const [i,s] of sessions.entries()) {
      const data=execute(original,'development',s.token,{action:'read'}).reply.data!;
      assert.equal(data.notes.length,1);
      assert.equal(firstText(data.notes[0]),'Test '+handles[i]);
    }
  } finally { original.close(); }

  renameSync(join(scratch,'test'),join(scratch,'previous-test'));
  const fresh=new Database(file('test'));
  try {
    for (const [i,s] of sessions.entries()) {
      assert.throws(()=>execute(fresh,'development',s.token,{action:'read'}),{code:'signed_out'});
      const next=await register(fresh,handles[i]);
      assert.notEqual(s.owner,next.owner);
    }
  } finally { fresh.close(); }
  for (const [i,{name,session}] of sentinels.entries()) {
    assert.deepEqual(contents(name),before[i]);
    const db=new Database(file(name));
    try {
      const data=execute(db,'development',session.token,{action:'read'}).reply.data!;
      assert.equal(data.owner,session.owner);
      assert.equal(data.notes.length,1);
      assert.equal(firstText(data.notes[0]),name+' example');
    } finally { db.close(); }
  }
});
