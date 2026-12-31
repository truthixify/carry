import { call } from '../carry-client';
import { chunkBytes,packageItems,packageLimit,type Transfer,type TransferCommand } from '../../lib/carry/transfer';

export type Selected={file:File;path:string};
export type Progress={label:string;total:number;done:number;pause?:boolean};
export type ProgressUpdate=(state:Progress)=>void;
export function selection(input:FileList) {
  const all=[...input];
  const root=all[0]?.webkitRelativePath?.split('/')[0];
  const files=all.map(file=>({
    file,path:(file.webkitRelativePath?file.webkitRelativePath.slice(root.length+1):file.name).normalize('NFC'),
  }));
  const picked=files.filter(f=>!f.path.split('/').some(s=>s.startsWith('.')||s==='__MACOSX'));
  return {root,picked,skipped:files.length-picked.length};
}
async function hash(bytes:ArrayBuffer) {
  const digest=await crypto.subtle.digest('SHA-256',bytes);
  return [...new Uint8Array(digest)].map(v=>v.toString(16).padStart(2,'0')).join('');
}
function encode(data:Uint8Array) {
  let text='';
  for(let i=0;i<data.length;i+=8192) text+=String.fromCharCode(...data.subarray(i,i+8192));
  return btoa(text);
}
export async function command(owner:string,command:TransferCommand) {
  const response=await call({action:'portable',owner,command});
  if(!response.portable) throw Error('Check the transfer and try again.');
  return response.portable;
}
export async function sendFiles(owner:string,id:string,files:Selected[],title:string,conflict:'keep'|'rename',
  update:ProgressUpdate,existing?:Transfer) {
  if(files.length>packageItems||files.reduce((n,f)=>n+f.file.size,0)>packageLimit)
    throw Error('Select up to 200 files and 32 MB at once.');
  const parts=[];
  let item=existing;
  const selected=new Map(files.map(f=>[f.path,f.file]));
  const plan=item?.parts?.filter(p=>p.received<p.bytes).map(p=>{
    const file=selected.get(p.path);
    if(!file||file.size!==p.bytes) throw Error('Choose the same original files or folder as before. Missing or changed file — '+p.path);
    return {file,path:p.path};
  })??files;
  for(const [i,f] of plan.entries()) {
    update({label:'Checking files',total:plan.length,done:i,pause:true});
    const digest=await hash(await f.file.arrayBuffer());
    if(item&&item.parts?.find(p=>p.path===f.path)?.digest!==digest)
      throw Error('The contents of '+f.path+' changed. Use the original or start a new import.');
    parts.push({path:f.path,bytes:f.file.size,digest});
  }
  if(!item) {
    update({label:'Starting import',total:files.length,done:0,pause:true});
    item=(await command(owner,{kind:'start',title,transfer:id,conflict,files:parts})).transfer;
  }
  if(!item?.parts) throw Error('Reopen transfers to check the upload.');
  for(const [part,f] of item.parts.entries()) {
    for(let offset=f.received;offset<f.bytes;offset+=chunkBytes) {
      update({label:'Uploading '+f.path,total:item.bytes,done:item.received,pause:true});
      const chunk=await selected.get(f.path)!.slice(offset,offset+chunkBytes).arrayBuffer();
      update({label:'Uploading '+f.path,total:item.bytes,done:item.received,pause:true});
      const reply=await command(owner,{kind:'upload',transfer:id,part,offset,data:encode(new Uint8Array(chunk))});
      if(!reply.transfer) throw Error('Reopen transfers to check the upload.');
      item=reply.transfer;
    }
  }
  update({label:'Checking structure, links and originals',total:0,done:0});
  return (await command(owner,{kind:'preview',transfer:id})).transfer!;
}
export async function receive(owner:string,item:Transfer,update:ProgressUpdate) {
  const output=new Uint8Array(item.bytes);
  let offset=0;
  while(offset<item.bytes) {
    update({label:'Receiving '+item.name,total:item.bytes,done:offset,pause:true});
    const reply=await command(owner,{kind:'download',transfer:item.id,proof:item.proof!,offset});
    const part=Uint8Array.from(atob(reply.data??''),char=>char.charCodeAt(0));
    if(!part.length||reply.offset!==offset+part.length||!!reply.done!==(item.bytes===reply.offset))
      throw Error('The download was interrupted. Start the download again.');
    output.set(part,offset);
    offset+=part.length;
  }
  if(await hash(output.buffer)!==item.digest) throw Error('The file did not pass its integrity check. Try again.');
  update({label:'File verified',total:item.bytes,done:item.bytes});
  return output.buffer;
}
export function saveDownload(item:Transfer,data:ArrayBuffer) {
  const blob=new Blob([data],{type:item.kind==='pdf'?'application/pdf':'application/zip'});
  const link=document.createElement('a');
  const url=URL.createObjectURL(blob);
  link.href=url;
  link.download=item.name!;
  try {link.click();}
  finally {setTimeout(()=>URL.revokeObjectURL(url),2500);}
}
