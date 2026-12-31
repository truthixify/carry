import { strict as assert } from 'node:assert';
import { randomUUID } from 'node:crypto';
import { sha,type Archive } from '../lib/carry/archive.ts';
import { chunkBytes,type ExportOptions,type Transfer } from '../lib/carry/transfer.ts';
import { fixture } from './workspace-fixture.ts';

export type Client=ReturnType<ReturnType<typeof fixture>['device']>;
export const selection=(space:string,options:Partial<ExportOptions>={}):ExportOptions=>({
  format:'editable',space,annotations:false,history:false,audio:false,transcripts:false,privateNotes:false,...options,
});
export function inventedFiles():Archive {
  return new Map([
    ['North/Field/Survey.md',Buffer.from('# Lagoon\n\nMeasured **oxygen** at noon.\n\n<!-- comment: Confirm the inlet -->\n\n[Other station](../../South/Survey.md) and [Missing](lost.txt)')],
    ['South/Survey.md',Buffer.from('# South bank\n\nThe second reading was clear.')],
    ['North/Values.csv',Buffer.from('Station,Reading\n"Estuary, north",34\nSouth,36')],
    ['North/Field/Diagram.sketch',Buffer.from([0,255,3,42,128,33])],
  ]);
}
export function start(a:Client,files:Archive,title='River',conflict:'keep'|'rename'='rename',transfer:string=randomUUID()) {
  return a.portable({kind:'start',transfer,title,conflict,
    files:[...files].map(([path,bytes])=>({path,bytes:bytes.length,digest:sha(bytes)}))}).then(r=>r.transfer!);
}
export function uploadPart(a:Client,t:Transfer,files:Archive,part:number,offset=0) {
  const data=files.get(t.parts![part].path)!.subarray(offset,offset+chunkBytes).toString('base64');
  return a.portable({kind:'upload',transfer:t.id,part,offset,data}).then(r=>r.transfer!);
}
export async function review(a:Client,files:Archive,t?:Transfer) {
  const job=t??await start(a,files);
  for(const [i,part] of job.parts!.entries())
    for(let offset=part.received;offset<part.bytes;offset+=chunkBytes) await uploadPart(a,job,files,i,offset);
  const {transfer}=await a.portable({kind:'preview',transfer:job.id});
  assert(transfer?.proof&&transfer.report);
  return transfer;
}
export function apply(a:Client,item:Transfer) {
  return a.send({action:'importProject',owner:a.owner,transfer:item.id,operation:item.id,proof:item.proof!}).receipt!;
}
export async function prepare(a:Client,space:string,options:Partial<ExportOptions>={}) {
  const {transfer}=await a.portable({kind:'export',transfer:randomUUID(),options:selection(space,options)});
  assert(transfer?.proof&&transfer.digest&&transfer.report);
  return transfer;
}
export async function download(a:Client,job:Transfer,offset=0,parts:Buffer[]=[]) {
  while(offset<job.bytes) {
    const r=await a.portable({kind:'download',transfer:job.id,proof:job.proof!,offset});
    const b=Buffer.from(r.data!,'base64');
    assert.equal(r.offset,offset+b.length);
    parts.push(b);
    offset+=b.length;
    assert.equal(r.done,offset===job.bytes);
  }
  const file=Buffer.concat(parts);
  assert.equal(sha(file),job.digest);
  return file;
}
