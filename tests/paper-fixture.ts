import { randomUUID as id } from 'node:crypto';
import { deflateSync, crc32 } from 'node:zlib';
import type { InkPage } from '../lib/carry/contract.ts';

// A monochrome test sheet. Native tests separately exercise real PKDrawing bytes.
export function png() {
  const number = (value:number)=>{ const bytes=Buffer.alloc(4);bytes.writeUInt32BE(value);return bytes; };
  const chunk = (kind:string,bytes:Buffer)=>{
    const body=Buffer.concat([Buffer.from(kind),bytes]);
    return Buffer.concat([number(bytes.length),body,number(crc32(body))]);
  };
  const rows=Buffer.alloc((1152/8+1)*1536,255);
  for(let y=0;y<1536;y++) rows[y*145]=0;
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a','hex'),
    chunk('IHDR',Buffer.concat([number(1152),number(1536),Buffer.from([1,0,0,0,0])])),
    chunk('IDAT',deflateSync(rows)),chunk('IEND',Buffer.alloc(0)),
  ]).toString('base64');
}

export function page(rank:number):InkPage {
  return {id:id(),stamp:id(),rank,format:'pencilkit-1',paper:'ruled',label:'Field notes '+rank,
    drawing:Buffer.from(id()).toString('base64'),preview:png(),removed:false};
}
