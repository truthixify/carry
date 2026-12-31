import type {CalendarWrite} from '../lib/carry/calendar.ts';
import type { PreparationRequest } from '../lib/carry/preparation.ts';
import { prepareSessionReview } from '../lib/carry/preparation-review.ts';
import assert from 'node:assert/strict';
import type { TestContext } from 'node:test';
import { randomUUID as id } from 'node:crypto';
import { mkdtempSync,rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Database } from '../lib/carry/database.ts';
import { workOSLogin } from '../lib/carry/identity.ts';
import { request, type DeviceLabel, type Write } from '../lib/carry/contract.ts';
import type { Overview, ProjectChange } from '../lib/carry/projects.ts';
import type { BoxRequest, BoxAccount } from '../lib/carry/box.ts';
import type { BoxProvider } from '../lib/carry/box-adapter.ts';
import { prepareBox, transferBox, inspectSelectedBox, checkDeliveredCopy } from '../lib/carry/box-store.ts';
import { prepareClip } from '../lib/carry/capture-store.ts';
import type { ClipRequest } from '../lib/carry/capture.ts';
import { prepareImport } from '../lib/carry/source-store.ts';
import type { SourceImport } from '../lib/carry/sources.ts';
import { transfer as performTransfer } from '../lib/carry/transfer-store.ts';
import type { TransferCommand } from '../lib/carry/transfer.ts';
import { execute } from '../lib/carry/workspace.ts';

export function fixture(t:TestContext) {
  const dir=mkdtempSync(join(tmpdir(),'carry-project-'));
  const path=join(dir,'test.sqlite');
  let db=new Database(path);
  t.after(()=>{if(db.db.isOpen)db.close();rmSync(dir,{recursive:true});});
  const restart=(options?:import('../lib/carry/recovery-log.ts').Protection)=>{
    if(db.db.isOpen)db.close();
    db=new Database(path,options);
  };
  function device(label:DeviceLabel='Web',subject='invented-1') {
    const token=workOSLogin(db,{subject,name:'Reader',providerSession:id()},label);
    const send=(command:Parameters<typeof execute>[3])=>{
      const input=request.parse(JSON.parse(JSON.stringify(command)));
      assert('action' in input);
      return execute(db,'workos',token,input as Parameters<typeof execute>[3]).reply;
    };
    const clip=async(value:ClipRequest)=>{
      const input=request.parse(JSON.parse(JSON.stringify(value)));
      if(input.action!=='clip') throw Error('Expected a clip.');
      const prepared=await prepareClip(db,'workos',token,input);
      return execute(db,'workos',token,input,prepared).reply;
    };
    const upload=async(value:SourceImport)=>{
      const input=request.parse(JSON.parse(JSON.stringify(value)));
      assert(input.action==='importSource');
      const prepared=await prepareImport(db,'workos',token,input);
      return execute(db,'workos',token,input,prepared).reply;
    };
    const box=async(space:string,command:BoxRequest['command'],provider?:BoxProvider,operation:string=id())=>{
      const input=request.parse({action:'box',space,command,owner,operation});
      assert(input.action==='box');
      const prepared=await prepareBox(db,'workos',token,input,provider);
      return execute(db,'workos',token,input,prepared).reply;
    };
    const inspectBox=(space:string,account:BoxAccount,provider?:BoxProvider)=>
      inspectSelectedBox(db,'workos',token,{action:'inspectBox',owner,space,account},provider);
    const reviewPlan=async(value:PreparationRequest|CalendarWrite,provider?:BoxProvider)=>{
      const input=request.parse(value);
      assert(input.action==='prepareSession'||input.action==='calendar');
      const prepared=await prepareSessionReview(db,'workos',token,input,provider);
      return execute(db,'workos',token,input,prepared).reply;
    };
    const verifyCopy=(space:string,decision:string,provider?:BoxProvider)=>
      checkDeliveredCopy(db,'workos',token,{action:'verifyBoxCopy',owner,space,decision},provider);
    const transfer=async(space:string,decision:string,provider?:BoxProvider)=>{
      const input={action:'boxTransfer' as const,owner,space,decision};
      await transferBox(db,'workos',token,input,provider);
      return send(input);
    };
    const read=()=>send({action:'read'}).data!;
    const owner=read().owner;
    const mutation=()=>({operation:id(),owner});
    const create=(space=id(),title='River')=>{
      send({...mutation(),space,action:'space',title});
      return space;
    };
    const write=(space:string,text:string,title='Observations'):Write=>{
      const value:Write={...mutation(),action:'save',note:id(),space,base:0,title,text,block:id()};
      send(value);
      return value;
    };
    const command=(space:string,change:ProjectChange,cursor=read().cursor)=>({
      ...mutation(),action:'organize' as const,space,cursor,change,
    });
    const organize=(space:string,change:ProjectChange,cursor?:string)=>send(command(space,change,cursor));
    const inspect=(space:string,purpose:Overview['purpose'],note?:string,destination?:string)=>
      send({action:'inventory',owner,space,purpose,note,destination}).inventory!;
    const remove=(space:string,note?:string)=>{
      const {proof}=inspect(space,'trash',note);
      return organize(space,{kind:'trash',note,proof});
    };
    const archive=(space:string)=>organize(space,{kind:'archive',proof:inspect(space,'archive').proof});
    const erase=(space:string,note?:string)=>organize(space,{
      kind:'erase',note,proof:inspect(space,'erase',note).proof,confirm:'DELETE',
    });
    const portable=(command:TransferCommand)=>{
      const input=request.parse({owner,action:'portable',command});
      assert(input.action==='portable');
      return performTransfer(db,'workos',token,input);
    };
    return {read,owner,mutation,send,upload,portable,clip,box,inspectBox,reviewPlan,transfer,verifyCopy,create,write,command,organize,inspect,remove,archive,erase};
  }
  return {device,restart,get db(){return db;}};
}
