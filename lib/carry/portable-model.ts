import { randomUUID } from 'node:crypto';
import type { Block,Note } from './contract.ts';
import { invalid,sha } from './archive.ts';
import type { Organization } from './projects.ts';
import { inspectFile,validateFileSize,type Prepared } from './inspect.ts';
import { fileKind,type SourceMeta } from './sources.ts';
import type { Report } from './transfer.ts';
import { warning } from './transfer.ts';
import { CarryError } from './problem.ts';

export type Version=Pick<Note,'title'|'revision'|'blocks'|'pages'>;
export type PortableNote={id:string;versions:Version[]};
export type Original={file:string;revision:string;capturedAt:number;value:Prepared};
export type Bundle={title:string;organization:Organization;notes:PortableNote[];originals:Original[]};
export const ref=(file:string,revision:string)=>file+'@'+revision;
export function reference(o:Original):SourceMeta {
  const v=o.value;
  return {name:v.name,revision:o.revision,space:'',file:o.file,capturedAt:o.capturedAt,bytes:v.input.length,
    kind:v.details.kind,searchable:v.details.searchable,mime:v.mime,digest:v.digest,preview:!!v.thumbnail,provider:'local'};
}
export function totals(bundle:Bundle,report:Report) {
  report.notes=bundle.notes.length;
  report.versions=bundle.notes.reduce((n,x)=>n+x.versions.length,0);
  report.files=bundle.originals.length;
  report.tasks=bundle.organization.tasks.length;
  report.folders=bundle.organization.folders.length;
  const heads=bundle.notes.map(n=>n.versions.at(-1)!);
  const blocks=heads.flatMap(n=>n.blocks);
  report.tables=blocks.filter(b=>b.kind==='table').length;
  report.citations=blocks.filter(b=>b.kind==='annotation'&&b.style==='citation').length;
  report.annotations=blocks.filter(b=>b.kind==='annotation'&&b.style!=='citation').length;
  report.links=blocks.filter(b=>b.kind==='link').length;
  report.pages=heads.reduce((n,x)=>n+(x.pages?.length??0),0);
  return report;
}
export function paragraph(text:string,style?:string):Block {
  return {id:randomUUID(),kind:'text',text,...style&&{style}};
}
export async function prepareOriginal(path:string,data:Buffer,report:Report,allowRaw=true) {
  const name=path.split('/').at(-1)!;
  if(data.length) validateFileSize(data.length);
  if(fileKind(name)&&data.length) {
    try {
      const value=await inspectFile(name,data);
      return {...value,importPath:path};
    } catch(e) {
      if(!(e instanceof CarryError)||e.status!==422||!allowRaw) throw e;
    }
  }
  if(!allowRaw) invalid('A supported original is no longer readable. Check the package against the export report.');
  warning(report,path+' was kept as a binary original. No content was indexed or opened.');
  const value:Prepared={name:name.slice(0,236).toWellFormed()+'.bin',input:data,mime:'application/octet-stream',
    details:{kind:'binary',searchable:'Original only. This type has no reader in Carry.',locations:[]},
    digest:sha(data),importPath:path};
  return value;
}
