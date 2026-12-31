import { z } from 'zod';

const id=z.uuid();
const positive=z.int().positive();
const account=z.union([z.enum(['field','lab','sprite']),z.string().regex(/^sprite-[0-9a-f]{24}$/)]);
const scenario=z.enum(['original','renamed','revised','moved','removed','expired','revoked','ambiguous','corrected']);
const link={connection:id};
const purpose=z.string().trim().min(1).max(120);
export const inspectBox=z.strictObject({action:z.literal('inspectBox'),owner:id,space:id,account});
export type BoxInspection=z.infer<typeof inspectBox>;
export type BoxSelection={account:BoxAccount;item:string;name:string;revision:string;bytes:number;proof:string};
export const boxRequest=z.strictObject({
  action:z.literal('box'),operation:id,owner:id,space:id,
  command:z.discriminatedUnion('kind',[
    z.strictObject({kind:z.literal('connect'),account,purpose,exportCopies:z.boolean(),
      selection:z.string().regex(/^[a-f0-9]{64}$/).optional()}),
    z.strictObject({kind:z.literal('refresh'),...link}),
    z.strictObject({kind:z.literal('simulate'),...link,scenario}),
    z.strictObject({kind:z.literal('disconnect'),...link}),
    z.strictObject({kind:z.literal('previewFile'),...link,transfer:id,proof:z.string().regex(/^[a-f0-9]{64}$/)}),
    z.strictObject({kind:z.literal('preview'),...link,note:id,base:positive,
      name:z.string().trim().min(1).max(90).regex(/^[^/\\\x00-\x1f\x7f]+$/)}),
  ]),
});
export const boxTransfer=z.strictObject({action:z.literal('boxTransfer'),owner:id,space:id,decision:id});
export const verifyBoxCopy=boxTransfer.extend({action:z.literal('verifyBoxCopy')});
export type BoxVerification=z.infer<typeof verifyBoxCopy>;
export type BoxCheck={
  decision:string;space:string;item:string;revision:string;sample:boolean;checkedAt:number;
  original:'same'|'changed';copy:'same'|'changed'|'missing';
};
export type BoxRequest=z.infer<typeof boxRequest>;
export type BoxTransfer=z.infer<typeof boxTransfer>;
export type BoxSample=z.infer<typeof scenario>;
export type BoxAccount=z.infer<typeof account>;
export type BoxOption={
  account:BoxAccount;label:string;item:string;folder?:string;grant:'root_readwrite';sample:boolean;
};
export type BoxLink=BoxOption&{
  id:string;space:string;file:string;purpose:string;revision?:string;name?:string;parent?:string;
  status:'active'|'renamed'|'moved'|'removed'|'unavailable'|'expired'|'revoked'|'disconnected';
  statusText:string;checkedAt:number;scenario?:BoxSample;
};
export type PortableCopy={id:string;kind:'pdf'|'editable';digest:string;bytes:number;expires:number};
export type BoxCopy={
  portable?:PortableCopy;
  connection:string;folder:string;name:string;label:string;sample:boolean;
  file:string;revision:string;digest:string;item?:string;resultRevision?:string;
};
export const boxExamples:Record<BoxSample,string>={
  original:'Original · 40 responses',renamed:'Rename without changing the count',revised:'New revision · 38 responses',
  moved:'Move to a different folder',removed:'Remove the source',expired:'Expire access',revoked:'Revoke permission',
  ambiguous:'Duplicate the row key',corrected:'Later correction · 36 responses',
};
