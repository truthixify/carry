import { z } from 'zod';
import type { Block } from './contract.ts';

export const maxFileBytes=8*1024*1024;
export const fileTypes:Record<string,string>={
  txt:'text/plain',md:'text/markdown',markdown:'text/markdown',csv:'text/csv',pdf:'application/pdf',
  png:'image/png',jpg:'image/jpeg',jpeg:'image/jpeg',webp:'image/webp',wav:'audio/wav',m4a:'audio/mp4',
  mp3:'audio/mpeg',ogg:'audio/ogg',aac:'audio/aac',flac:'audio/flac',
};
export const filePicker=Object.keys(fileTypes).map(ext=>'.'+ext).join(',');
export const fileKind=(name:string)=>Object.hasOwn(fileTypes,name.split('.').pop()?.toLowerCase()??'')?
  fileTypes[name.split('.').pop()!.toLowerCase()]:'';
export function sizeLabel(bytes:number) {
  return bytes<1024?bytes+' B':bytes<1024*1024?(bytes/1024).toFixed(1)+' KB':(bytes/1024/1024).toFixed(1)+' MB';
}
const id=z.uuid();
const revision=z.string().regex(/^[0-9]{1,30}$/);
const name=z.string().trim().min(1).max(240).regex(/^[^/\\\x00-\x1f\x7f]+$/);
const scope={owner:id,space:id};
const source={...scope,file:id};
const charset=z.enum(['auto','utf-8','utf-16le','utf-16be','windows-1252']);
export const importSource=z.strictObject({
  action:z.literal('importSource'),...source,operation:id,previous:revision.optional(),
  name,bytes:z.int().nonnegative(),sha256:z.string().regex(/^[a-f0-9]{64}$/).optional(),charset:charset.optional(),data:z.string().max(11_900_000),
});
export const readSource=z.strictObject({
  action:z.literal('readSource'),...source,revision:revision.optional(),
  include:z.enum(['details','original','preview','versions']),
});
export const findSources=z.strictObject({
  action:z.literal('findSources'),...scope,query:z.string().trim().min(1).max(200),
});
export const attachSource=z.strictObject({
  action:z.literal('attachSource'),...source,operation:id,revision,note:id,base:z.int().positive(),block:id,
  page:id.optional(),
});
export type SourceImport=z.infer<typeof importSource>;
export type SourceRead=z.infer<typeof readSource>;
export type SourceKind='text'|'markdown'|'csv'|'photo'|'audio'|'pdf'|'binary';
export type SourceLocation={label:string;text:string;line?:number;page?:number;row?:number;heading?:string};
export type SourceDetails={
  kind:SourceKind;searchable:string;locations:SourceLocation[];headers?:string[];rows?:string[][];
  encoding?:string;pages?:number;scans?:number[];duration?:number;width?:number;height?:number;
};
export type SourceMeta={
  file:string;space:string;name:string;revision:string;mime:string;bytes:number;digest:string;
  capturedAt:number;provider:'local'|'box'|'box-sample';kind:SourceKind;searchable:string;
  preview:boolean;connection?:string;providerItem?:string;importPath?:string;
};
export type SourceView={
  meta:SourceMeta;versions:SourceMeta[];details?:SourceDetails;data?:string;thumbnail?:string;
};
export type SourceMatch={file:string;revision:string;name:string;where:string;excerpt:string};
export type SourceFile=SourceMeta&{versions:number};
export const attachmentMarker='carry-file-1';
export function linkedFile(b:Block):b is Block&{file:string;revision:string;name:string;bytes:number;mime:string;digest:string} {
  return b.kind==='attachment'&&b.format===attachmentMarker&&typeof b.file==='string'&&typeof b.revision==='string'
    &&typeof b.name==='string'&&typeof b.bytes==='number'&&typeof b.mime==='string'&&typeof b.digest==='string';
}
export function fileBlock(m:SourceMeta,block:string,page?:string):Block {
  const {name,file,revision,bytes,digest,mime}=m;
  return {id:block,kind:'attachment',format:attachmentMarker,name,file,revision,bytes,digest,mime,
    ...(page?{page,x:96,y:96,width:300,height:220}:{})};
}
export function fileSearchLabel(meta:SourceMeta) {
  return [meta.name,'Revision '+meta.revision,sizeLabel(meta.bytes)].join(' · ');
}

export type LinkedPhoto=Block&{
  kind:'attachment';file:string;revision:string;name:string;mime:string;digest:string;bytes:number;
  page:string;x:number;y:number;width:number;height:number;
};
export function placedPhoto(b:Block):b is LinkedPhoto {
  return linkedFile(b)&&b.mime.startsWith('image/')&&typeof b.page==='string'&&
    [b.x,b.y,b.width,b.height].every(v=>typeof v==='number'&&Number.isFinite(v));
}

export type CellKey={key:string;row:string;column:string};
export type LocatedCell={found:true;value:string;row:number;column:number}|{found:false;reason:string};
export function locateCell(data:SourceDetails,ref:CellKey):LocatedCell {
  const {headers,rows}=data;
  if(!headers||!rows) return {found:false,reason:'No table in this version.'};
  const key=headers.indexOf(ref.key),value=headers.indexOf(ref.column);
  if(!ref.key||!ref.column||!ref.row.trim()||key===value) return {found:false,reason:'Choose a nonempty key and a different value column.'};
  if(key<0||value<0) return {found:false,reason:'Column heading changed or missing.'};
  if(headers.lastIndexOf(ref.key)!==key||headers.lastIndexOf(ref.column)!==value)
    return {found:false,reason:'A column heading occurs more than once.'};
  const index=rows.findIndex(r=>r[key]===ref.row);
  if(index<0) return {found:false,reason:'Row key missing.'};
  if(rows.some((r,i)=>i!==index&&r[key]===ref.row)) return {found:false,reason:'Row key occurs more than once.'};
  return {found:true,value:rows[index][value],row:index+2,column:value+1};
}
