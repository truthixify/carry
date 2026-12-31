import { randomUUID as id } from 'node:crypto';
import { TextDecoder } from 'node:util';
import type { Block } from './contract.ts';
import { isAnnotation,isText,validateDocument } from './document.ts';
import { currentTranscription,onCurrentPage,paperAppearance,sheet } from './paper.ts';
import { readPosition } from './evidence.ts';
import { invalid,sha,type Archive } from './archive.ts';
import { prepareOriginal,ref,reference,type Bundle,type Original,type Version } from './portable-model.ts';
import { packageSchema } from './portable-package.ts';
import { visibleBlock } from './portable-export.ts';
import { fileBlock,linkedFile,placedPhoto,maxFileBytes } from './sources.ts';
import { omit,warning,type Report } from './transfer.ts';
import { CarryError } from './problem.ts';

function identities(items:{id:string}[]) {
  const values=new Map(items.map(i=>[i.id,id()]));
  if(values.size!==items.length) invalid('Duplicate identifiers in this package. Restore a fresh export.');
  return values;
}
function mapped(m:Map<string,string>,key:string) {
  const value=m.get(key);
  if(!value) invalid('The package refers to an item outside the selected project. Restore a fresh export.');
  return value;
}
export async function restorePackage(files:Archive,title:string,report:Report,check:()=>void):Promise<Bundle> {
  const data=files.get('manifest.json');
  if(!data||data.length>16_000_000) invalid();
  function parse() {
    try {return packageSchema.parse(JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(data!)));}
    catch {invalid('This manifest is incomplete or from an unsupported format. Choose an unchanged Carry ZIP.');}
  }
  const manifest=parse();
  const seen=new Set(['manifest.json','README.txt']);
  const read=(item:{path:string;digest:string})=>{
    const data=files.get(item.path);
    if(!data||sha(data)!==item.digest) {
      invalid('A file in this ZIP is missing or changed. Restore an unchanged export or import edited documents as a new folder.');
    }
    seen.add(item.path);
    return data;
  };
  const originalReport=read(manifest.report);
  try {
    const info=JSON.parse(originalReport.toString());
    if(!Array.isArray(info.omissions)) invalid();
    const count=info.omissions.reduce((n:number,v:{count:number})=>n+(Number.isSafeInteger(v.count)&&v.count>0?v.count:0),0);
    report.priorOmissions=count;
    if(count) warning(report,'The original export reported '+count+' omissions. Those items cannot be restored.');
  } catch {invalid();}
  const ids=identities(manifest.notes);
  const folders=identities(manifest.organization.folders);
  const org=manifest.organization;
  const bundle:Bundle={title,organization:org,notes:[],originals:[]};
  const revisions=new Map<string,Original>(),last=new Map<string,Original>();
  const source=(file:string,version:string)=>{
    const o=revisions.get(ref(file,version));
    if(!o) invalid('A linked original is missing from this package.');
    return o;
  };
  for(const f of manifest.originals) {
    check();
    const input=read(f);
    if(input.length>maxFileBytes||revisions.has(ref(f.file,f.revision))) invalid();
    const prior=last.get(f.file);
    const value=f.binary?{
      input,name:f.name.endsWith('.bin')?f.name:f.name.slice(0,236)+'.bin',digest:f.digest,
      mime:'application/octet-stream',details:{kind:'binary' as const,searchable:'Original only. This type has no reader in Carry.',locations:[]},
    }:await prepareOriginal(f.name,input,report,false);
    const mappedFile:Original={file:prior?.file??id(),revision:String(Number(prior?.revision??0)+1),capturedAt:f.capturedAt,
      value:{...value,importPath:f.importPath}};
    bundle.originals.push(mappedFile);
    last.set(f.file,mappedFile);
    revisions.set(ref(f.file,f.revision),mappedFile);
    report.entries.push({path:f.path,result:'Original · v'+f.revision+' → v'+mappedFile.revision});
  }
  org.folders=org.folders.map(f=>({...f,id:mapped(folders,f.id)}));
  org.items=Object.fromEntries(Object.entries(org.items).map(([key,v])=>[mapped(ids,key),
    {...v,folder:v.folder?mapped(folders,v.folder):undefined}]));
  org.tasks=org.tasks.map(t=>{
    const task={...t,id:id(),note:t.note?mapped(ids,t.note):undefined};
    if(t.source) {
      const {file,revision,part,start,end}=t.source;
      const o=source(file,revision);
      const line=o.value.details.locations[part]?.text;
      if(!line||start>=end||end>line.length||!line.slice(start,end).isWellFormed()) invalid('A linked task is missing its passage.');
      task.source={...t.source,file:o.file,revision:o.revision};
    }
    return task;
  });
  for(const item of manifest.notes) {
    check();
    const stable=new Map<string,string>();
    const fresh=(old:string)=>{
      if(!stable.has(old)) stable.set(old,id());
      return stable.get(old)!;
    };
    const versions:Version[]=[];
    const local=new Map<number,number>();
    let previous=0;
    for(const v of item.versions) {
      if(v.revision<=previous) invalid('The revision order in this package is inconsistent.');
      previous=v.revision;
      const revision=versions.length+1;
      local.set(v.revision,revision);
      read(v.markdown);
      for(const table of v.tables) read(table);
      const pages=v.pages?.map(p=>sheet.parse({...p,drawing:read(p.drawing).toString('base64'),preview:read(p.preview).toString('base64')}));
      if(pages&&new Set(pages.map(p=>p.id)).size!==pages.length) invalid();
      validateDocument(v.blocks,pages);
      const remap=(block:Block):Block=>{
        const b=visibleBlock(block);
        if(!b) invalid('This package includes a block that cannot be restored. Open its Markdown instead.');
        b.id=fresh(b.id);
        if(isText(block)) {
          const ink=currentTranscription(pages,block.inkSource);
          if(ink) b.inkSource={...ink,page:fresh(ink.page),stamp:fresh(ink.stamp)};
        }
        if(isText(b)&&b.marks) b.marks=b.marks.map(m=>({...m,id:fresh(m.id)}));
        if(b.kind==='link'&&b.target) b.target=mapped(ids,String(b.target));
        if(isAnnotation(b)) {
          b.block=fresh(b.block);
          b.revision=local.get(b.revision)??revision;
          if(b.evidence) {
            const o=source(b.evidence.file,b.evidence.revision);
            if(!readPosition(o.value.details,b.evidence.position).found) invalid('A citation cannot be located in the original file.');
            b.evidence={...b.evidence,file:o.file,revision:o.revision,capturedAt:o.capturedAt};
          }
        }
        if(linkedFile(b)) {
          const o=source(b.file,b.revision);
          if(b.digest!==o.value.digest||b.bytes!==o.value.input.length) invalid();
          return {...fileBlock(reference(o),b.id),...placedPhoto(b)&&{page:fresh(b.page),x:b.x,y:b.y,width:b.width,height:b.height,...paperAppearance(b)}};
        }
        if(b.kind==='sticker') b.page=fresh(String(b.page));
        if(b.kind==='transcript') {
          const o=last.get(String(b.file));
          if(o?.value.details.kind!=='audio') invalid();
          b.file=o.file;
        }
        return b;
      };
      const version={revision,title:v.title,blocks:v.blocks.map(remap),pages:pages?.map(p=>({...p,id:fresh(p.id),stamp:fresh(p.stamp)}))};
      validateDocument(version.blocks,version.pages);
      versions.push(version);
    }
    const note=mapped(ids,item.id);
    for(const task of org.tasks) if(task.note===note&&task.ink) {
      const ref={...task.ink,page:fresh(task.ink.page),stamp:fresh(task.ink.stamp)};
      if(!onCurrentPage(versions.at(-1)?.pages,ref)) invalid('A linked task is missing its handwritten region.');
      task.ink=ref;
    }
    bundle.notes.push({id:note,versions});
    report.entries.push({path:item.versions.at(-1)!.markdown.path,result:versions.length+' saved version(s) · v'+previous+' → v'+versions.length});
  }
  if(seen.has('README.txt')&&!files.has('README.txt')) seen.delete('README.txt');
  omit(report,'Files outside the Carry manifest',[...files.keys()].filter(k=>!seen.has(k)).length);
  return bundle;
}
