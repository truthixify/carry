import { z } from 'zod';
import { locateCell, type SourceDetails } from './sources.ts';

const id=z.uuid();
const revision=z.string().regex(/^[0-9]{1,30}$/);
const name=z.string().min(1).max(2000);
const cell=z.strictObject({kind:z.literal('cell'),key:name,row:name,column:name,unitColumn:name.optional()});
const span=z.strictObject({
  kind:z.literal('passage'),at:z.enum(['line','page']),number:z.int().positive(),
  start:z.int().nonnegative(),end:z.int().positive(),heading:z.string().max(2000).optional(),whole:z.boolean().optional(),
});
export const evidenceRef=z.strictObject({
  file:id,revision,capturedAt:z.int().nonnegative(),position:z.discriminatedUnion('kind',[cell,span]),
});
export type EvidenceRef=z.infer<typeof evidenceRef>;
export type EvidencePosition=EvidenceRef['position'];
const where={decision:id,note:id,base:z.int().positive(),version:z.int().positive(),claim:id,comparedRevision:revision.optional()};
export const evidenceRequest=z.strictObject({
  action:z.literal('evidence'),operation:id,owner:id,space:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('keep'),...where,reason:z.string().trim().min(1).max(1000)}),
    z.strictObject({kind:z.literal('remove'),...where}),
    z.strictObject({kind:z.literal('edit'),...where,text:z.string().trim().min(1).max(16000),evidence:evidenceRef}),
    z.strictObject({kind:z.literal('reattach'),...where,evidence:evidenceRef}),
  ]),
});
export type EvidenceRequest=z.infer<typeof evidenceRequest>;
export type Reading={where:string;value:string;unit?:string};
export type ClaimVersion={claim:string;file:string;revision:string};
export type EvidenceAlert={claim:string;file:string;seen:string;current?:string};
export type Claim={
  claim:string;note:string;space:string;block:string;source:EvidenceRef;
  savedAt:number;documentRevision:number;atSave:string;checkedAt:number;current?:string;
  savedBy?:string;beforeDigest?:string;afterDigest?:string;
  state:'valid'|'changed'|'uncertain'|'unavailable'|'kept'|'detached';reason:string;
  decision?:string;task?:string;before?:Reading;after?:Reading;fileName?:string;
};
export type ReadingResult={found:true;reading:Reading}|{found:false;reason:string};
function failed(reason:string):ReadingResult {return {found:false,reason};}
export function readPosition(data:SourceDetails,position:EvidencePosition):ReadingResult {
  if(position.kind==='cell') {
    const value=locateCell(data,position);
    if(!value.found) return value;
    let unit:string|undefined;
    if(position.unitColumn) {
      const measure=locateCell(data,{...position,column:position.unitColumn});
      if(!measure.found) return failed('Unit column missing or ambiguous.');
      unit=measure.value;
    }
    return {found:true,reading:{value:value.value,unit,where:position.key+' = '+position.row+
      ' · '+position.column+' · Row '+value.row+', column '+value.column}};
  }
  const {at,number,start,end,heading}=position;
  if((at==='page')!==(data.kind==='pdf')||!['text','markdown','pdf'].includes(data.kind))
    return failed('The source format changed.');
  const row=data.locations.find(r=>r[at]===number);
  if(!row) return failed(at==='page'?'The referenced page was removed.':'The referenced line was removed.');
  if((heading??'')!==(row.heading??'')) return failed('The heading changed. Choose the passage again.');
  if(!row.text.trim()) return failed('There is no readable text at this location.');
  const last=position.whole?row.text.length:end;
  if(start>=last||last>row.text.length||position.whole&&start!==0||
    /[\uDC00-\uDFFF]/.test(row.text.charAt(start))||/[\uDC00-\uDFFF]/.test(row.text.charAt(last)))
    return failed('The selected range is no longer available.');
  return {found:true,reading:{value:row.text.slice(start,last),
    where:[heading,row.label,'Characters '+(start+1)+'–'+last].filter(Boolean).join(' · ')}};
}
