import { createHash } from 'node:crypto';
import { crc32 } from 'node:zlib';
import { zipSync } from 'fflate';
import { fromBufferPromise } from 'yauzl';
import { CarryError } from './problem.ts';
import { packageLimit } from './transfer.ts';

export const sha=(data:Uint8Array|string)=>createHash('sha256').update(data).digest('hex');
export type Archive=Map<string,Buffer>;
const expansion=48*1024*1024;
const records=1200;
export function invalid(message='This package is incomplete or damaged. Select the original ZIP again.'):never {
  throw new CarryError(422,'portable_file',message);
}
export function safePath(input:string) {
  const value=input.normalize('NFC');
  const nodes=value.split('/');
  if(!value||value.length>900||nodes.length>25||/[\x00-\x1f\x7f\\:\u202a-\u202e\u2066-\u2069]/u.test(value)||
      nodes.some(s=>!s.trim()||s==='.'||s==='..'||s.length>240||['__proto__','constructor','prototype'].includes(s)))
    invalid('Use a relative folder path with ordinary file names. Rename the indicated file before importing.');
  return value;
}
export function cleanName(input:string,alternate='Document') {
  const value=input.normalize('NFC').replace(/[<>:"/\\|?*\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g,' ')
    .replace(/^\.+|[. ]+$/g,'').replace(/\s+/g,' ').trim().slice(0,110).toWellFormed();
  return !value||/^(?:con|prn|aux|nul|com\d|lpt\d|__proto__|constructor|prototype)(?:\.|$)/i.test(value)?alternate:value;
}
export function pack(files:Archive) {
  const entries:Record<string,Uint8Array>=Object.create(null);
  let total=0;
  for(const [name,content] of files) {
    total+=content.byteLength;
    entries[safePath(name)]=content;
  }
  if(files.size>records||total>expansion) invalid('The editable package is too large. Export a single document or omit history and recordings.');
  const data=Buffer.from(zipSync(entries,{level:4,mtime:new Date(2000,0,1)}));
  if(data.length>packageLimit) invalid('The editable ZIP exceeds 32 MB. Export fewer files at once.');
  return data;
}
export async function unpack(bytes:Buffer,check=()=>{}) {
  try {
    if(bytes.length>packageLimit) invalid('Select a ZIP up to 32 MB.');
    const zip=await fromBufferPromise(bytes,{lazyEntries:true,strictFileNames:true,validateEntrySizes:true});
    try {
      if(!zip.entryCount||zip.entryCount>records) invalid('Choose a ZIP with 1 to 1,200 entries.');
      const files:Archive=new Map();
      let total=0;
      for await(const item of zip.eachEntry()) {
        check();
        const directory=item.fileName.endsWith('/');
        const path=safePath(directory?item.fileName.slice(0,-1):item.fileName);
        const type=(item.externalFileAttributes>>>16)&0xf000;
        if(item.isEncrypted()||(type!==0&&type!==0x8000&&type!==0x4000))
          invalid('Use a ZIP with ordinary, unencrypted files and folders. Shortcuts must be replaced with their originals.');
        if(directory) continue;
        if(files.has(path)) invalid('This ZIP has two entries at the same path. Rename one before importing.');
        if(!Number.isSafeInteger(item.uncompressedSize)||(total+=item.uncompressedSize)>expansion)
          invalid('Unpacked content exceeds 48 MB. Split the folder before importing.');
        const stream=await zip.openReadStreamPromise(item);
        const output:Buffer[]=[];
        let length=0;
        for await(const part of stream) {
          if((length+=part.length)>item.uncompressedSize) invalid();
          output.push(part);
        }
        const data=Buffer.concat(output,length);
        if(length!==item.uncompressedSize||crc32(data)!==item.crc32) invalid();
        files.set(path,data);
      }
      if(!files.size) invalid('The selected ZIP contains no files.');
      return files;
    } finally {zip.close();}
  } catch(e) {
    if(e instanceof CarryError) throw e;
    invalid();
  }
}
