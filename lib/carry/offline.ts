import {z} from 'zod';
const id=z.uuid();
export const partLimit=192*1024;
export const getFilePart=z.strictObject({
  action:z.literal('filePart'),owner:id,space:id,file:id,revision:z.string().regex(/^[0-9]{1,30}$/),
  digest:z.string().regex(/^[a-f0-9]{64}$/),offset:z.int().min(0).max(8*1024*1024),
  length:z.int().min(1).max(partLimit),
});
const state=z.enum(['preparing','paused','incomplete','ready','outdated','removed']);
export const reportPack=z.strictObject({
  action:z.literal('reportPack'),owner:id,device:id,space:id,note:id,pack:id,
  revision:z.int().positive(),sequence:z.int().positive(),state,
});
export type PackReport=z.infer<typeof reportPack>;
export type PackStatus=Pick<PackReport,'device'|'space'|'note'|'pack'|'revision'|'sequence'|'state'>&{at:number};
export type FilePartRequest=z.infer<typeof getFilePart>;
export type FilePart={file:string;revision:string;offset:number;total:number;hash:string;data:string};
