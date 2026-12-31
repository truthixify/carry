import {remoteAllowed} from './resource-limits.ts';
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { BoxLink, BoxOption } from './box.ts';
import { discoverBox, MissingBoxGateway } from './box-gateway.ts';
import { boxPolicies, selectedPolicy, validUploadPath } from './box-bindings.ts';
import type { Database } from './database.ts';
import { CarryError } from './problem.ts';
import { packageLimit } from './transfer.ts';
import { maxFileBytes } from './sources.ts';

const digits=z.string().regex(/^\d{1,30}$/);
const metadata=z.object({
  id:digits,name:z.string().min(1).max(240).regex(/^[^/\\\x00-\x1f\x7f]+$/),
  size:z.int().nonnegative(),file_version:z.object({id:digits}),parent:z.object({id:digits}),
});
export type RemoteItem={item:string;revision:string;name:string;size:number;parent:string};
export type RemoteCopy={item:string;revision:string;bytes:Buffer};
export type BoxAdapter={
  inspect:()=>Promise<RemoteItem>;
  download:(file:RemoteItem)=>Promise<Buffer>;
  lookup:(name:string,beforeRead?:(file:RemoteItem)=>void)=>Promise<RemoteCopy|undefined>;
  create:(name:string,bytes:Buffer,authorize:()=>boolean)=>Promise<string>;
};
export type BoxProvider=(db:Database,owner:string,link:BoxLink)=>Promise<BoxAdapter>;
export const examples:BoxOption[]=[
  {account:'field',label:'Field course · Box sample',item:'41001',folder:'71001',sample:true,grant:'root_readwrite'},
  {account:'lab',label:'Lab group · Box sample',item:'41001',folder:'71001',sample:true,grant:'root_readwrite'},
];
// Example accounts belong to isolated development runs. A hosted service
// with no binding must offer no connection, even to an authenticated owner.
export function boxOptions(owner:string,env:Readonly<Record<string,string|undefined>>=process.env):BoxOption[] {
  const isolated=!env.CARRY_ORIGIN&&env.CARRY_APP_ENV!=='integration'&&env.CARRY_APP_ENV!=='release'&&
    (!env.CARRY_IDENTITY||env.CARRY_IDENTITY==='development');
  return [...(isolated?examples:[]),...boxPolicies(owner,env).map(v=>v.option)];
}

export class BoxUnavailable extends Error {
  readonly reason:'expired'|'revoked'|'removed'|'unavailable';
  constructor(reason:BoxUnavailable['reason']) {super(reason);this.reason=reason;}
}
function tooLarge():never {
  throw new CarryError(413,'box_limit','The selected file exceeds 8 MB. Choose a smaller version and refresh. The previous import was kept.');
}
export function checkSize(file:RemoteItem,bytes?:Buffer) {
  if(file.size>maxFileBytes) tooLarge();
  if(bytes&&bytes.length!==file.size) throw new CarryError(409,'interrupted','The transfer was incomplete. The previous version was kept. Refresh to retry.');
}

export const sampleBox:BoxProvider=async(db,owner,link)=>{
  if(!link.sample || !examples.some(candidate=>candidate.account===link.account&&candidate.item===link.item)) throw new BoxUnavailable('revoked');
  const state=link.scenario??'original';
  const revised=['revised','ambiguous','corrected','moved'].includes(state);
  const value=link.account==='lab'?72:state==='corrected'?36:revised?38:40;
  const original=Buffer.from(state==='ambiguous'?
    'Place,Responses,Voluntary\nWest,38,Yes\nWest,37,Yes':
    revised?'Voluntary,Place,Responses\nYes,North,12\nYes,West,'+value:
    'Place,Responses,Voluntary\nWest,'+value+',Yes\nNorth,12,Yes');
  const revision=state==='corrected'?'104':state==='ambiguous'?'103':revised?'102':'101';
  function check() {
    if(state==='revoked'||state==='expired'||state==='removed') throw new BoxUnavailable(state);
  }
  return {
    async inspect(){
      check();
      return {item:link.item,revision,size:original.length,parent:state==='moved'?'8001':'8000',
        name:state==='original'?'Responses.csv':'Field counts.csv'};
    },
    async download(info){
      check();
      if(info.item!==link.item||info.revision!==revision) throw new BoxUnavailable('unavailable');
      return original;
    },
    async lookup(name,beforeRead){
      check();
      if(!link.folder) throw new BoxUnavailable('revoked');
      if(beforeRead) {
        const row=db.one<{id:string;size:number}>('SELECT id,length(original) size FROM box_sample_items WHERE owner=? AND connection=? AND name=?',
          owner,link.id,name);
        if(!row)return;
        beforeRead({item:row.id,revision:'1',name,size:row.size,parent:link.folder});
      }
      const row=db.one<{id:string;original:Uint8Array}>('SELECT id,original FROM box_sample_items WHERE owner=? AND connection=? AND name=?',
        owner,link.id,name);
      if(row) return {item:row.id,revision:'1',bytes:Buffer.from(row.original)};
    },
    async create(name,bytes,authorize){
      check();
      if(!link.folder) throw new BoxUnavailable('revoked');
      if(!authorize()) throw new BoxUnavailable('revoked');
      const item=randomUUID();
      db.run('INSERT INTO box_sample_items VALUES(?,?,?,?,?)',owner,link.id,item,name,bytes);
      return item;
    },
  };
};

async function bounded(response:Response,limit:number) {
  if(response.status===401) throw new BoxUnavailable('expired');
  if(response.status===403) throw new BoxUnavailable('revoked');
  if(response.status===404||response.status===410) throw new BoxUnavailable('removed');
  if(!response.ok||!response.body) throw new BoxUnavailable('unavailable');
  const reader=response.body.getReader();
  const bits:Uint8Array[]=[];
  let length=0;
  for(;;) {
    const part=await reader.read();
    if(part.done) break;
    length+=part.value.length;
    if(length>limit) {await reader.cancel();tooLarge();}
    bits.push(part.value);
  }
  return Buffer.concat(bits);
}

// Only a Sprite-side binding can construct the gateway. No path, header,
// access token or raw provider response is accepted from a Carry client.
export function spriteBox(gateway:string,link:BoxLink,account:string,uploadRoute?:string,request=fetch):BoxAdapter {
  const base=gateway.replace(/\/2\.0$/,'');
  const options=()=>{
    if(!remoteAllowed('box'))throw new BoxUnavailable('unavailable');
    return {signal:AbortSignal.timeout(15000),redirect:'manual' as const};
  };
  const json=async(path:string,extra?:RequestInit)=>{
    const out=await request(base+path,{...options(),...extra});
    return JSON.parse((await bounded(out,2*1024*1024)).toString('utf8')) as unknown;
  };
  async function identity() {
    const me=z.object({id:digits}).parse(await json('/2.0/users/me?fields=id'));
    if(me.id!==account) throw new BoxUnavailable('revoked');
  }
  async function info(item:string) {
    const data=metadata.parse(await json('/2.0/files/'+digits.parse(item)+'?fields=id,name,size,file_version,parent'));
    if(data.id!==item) throw new BoxUnavailable('unavailable');
    return {item,name:data.name,revision:data.file_version.id,size:data.size,parent:data.parent.id};
  }
  async function content(file:RemoteItem,limit=maxFileBytes) {
    if(file.size>limit) tooLarge();
    let response=await request(base+'/2.0/files/'+digits.parse(file.item)+'/content?version='+digits.parse(file.revision),options());
    if(response.status===302) {
      const url=new URL(response.headers.get('location')??'');
      if(url.protocol!=='https:'||!url.hostname.endsWith('.boxcloud.com')||url.port||url.username||url.password)
        throw new BoxUnavailable('unavailable');
      response=await request(url,options());
    }
    const bytes=await bounded(response,limit);
    if(file.size!==bytes.length) throw new CarryError(409,'interrupted','The transfer was incomplete. Check the destination and retry.');
    return bytes;
  }
  const page=z.object({entries:z.array(z.object({type:z.string(),id:digits,name:z.string()})),next_marker:z.string().nullish()});
  return {
    async inspect(){await identity();return info(link.item);},
    async download(file){
      if(file.item!==link.item) throw new BoxUnavailable('revoked');
      await identity();
      return content(file);
    },
    async lookup(name,beforeRead){
      const folder=digits.parse(link.folder);
      await identity();
      let next:string|null|undefined;
      for(let n=0;n<25;n++){
        const query=new URLSearchParams({fields:'type,id,name',limit:'500',usemarker:'true'});
        if(next) query.set('marker',next);
        const result=page.parse(await json('/2.0/folders/'+folder+'/items?'+query));
        const match=result.entries.find(item=>item.name.toLowerCase()===name.toLowerCase());
        if(match) {
          if(match.type!=='file'||match.name!==name) throw new BoxUnavailable('unavailable');
          const file=await info(match.id);
          if(file.parent!==folder||file.name!==name) throw new BoxUnavailable('unavailable');
          beforeRead?.(file);
          return {item:file.item,revision:file.revision,bytes:await content(file,packageLimit)};
        }
        next=result.next_marker;
        if(!next) return;
      }
      throw new BoxUnavailable('unavailable');
    },
    async create(name,bytes,authorize){
      const folder=digits.parse(link.folder);
      if(!validUploadPath(uploadRoute)) throw new BoxUnavailable('revoked');
      await identity();
      const body=new FormData();
      body.set('attributes',JSON.stringify({name,parent:{id:folder}}));
      const type=name.endsWith('.pdf')?'application/pdf':name.endsWith('.zip')?'application/zip':'text/plain';
      body.set('file',new Blob([new Uint8Array(bytes)],{type}),name);
      if(!authorize()) throw new BoxUnavailable('revoked');
      const response=z.object({entries:z.array(z.object({id:digits})).length(1)}).parse(
        await json(uploadRoute,{method:'POST',body}));
      return response.entries[0].id;
    },
  };
}
export function makeBoxProvider(discover=discoverBox,request:typeof fetch=fetch):BoxProvider {
  return async(db,owner,link)=>{
    if(link.sample) return sampleBox(db,owner,link);
    const policy=selectedPolicy(boxPolicies(owner),link);
    if(!policy) throw new BoxUnavailable('revoked');
    try {
      if(!remoteAllowed('box'))throw new BoxUnavailable('unavailable');
      const gateway=await discover(policy.connector);
      return spriteBox(gateway,link,policy.account,policy.uploadRoute,request);
    } catch(error) {
      throw new BoxUnavailable(error instanceof MissingBoxGateway?'revoked':'unavailable');
    }
  };
}
export const boxProvider=makeBoxProvider();
