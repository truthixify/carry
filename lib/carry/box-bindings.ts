import {createHash} from 'node:crypto';
import {z} from 'zod';
import type {BoxLink,BoxOption} from './box.ts';

const digits=z.string().regex(/^\d{1,30}$/);
// Fly's upload gateway supplies the API version. Keep older, explicitly versioned routes.
const upload=z.union([z.literal('/upload/files/content'),z.string().regex(/^\/(?:[A-Za-z0-9_-]+\/){0,3}2\.0\/files\/content$/)]);
const definition=z.strictObject({
  owner:z.uuid(),account:digits,file:digits,connector:z.string().regex(/^[0-9a-f]{64}$/),
  folder:digits.optional(),uploadRoute:upload.optional(),
}).refine(v=>!!v.folder===!!v.uploadRoute);
type Binding=z.infer<typeof definition>;
type Policy={option:BoxOption;account:string;connector?:string;uploadRoute?:string};
const key=(text:string)=>createHash('sha256').update(text).digest('hex');
export function validUploadPath(path?:string):path is string {
  return upload.safeParse(path).success;
}
function describe(v:Omit<Binding,'connector'>&{connector?:string}):Policy {
  // Changing the authorized account, gateway or destination requires a new selection.
  const id=v.connector?'sprite-'+key(JSON.stringify([v.owner,v.account,v.connector,v.file,v.folder,v.uploadRoute])).slice(0,24):'sprite';
  const option:BoxOption={
    account:id,item:v.file,folder:v.folder,sample:false,grant:'root_readwrite',
    label:'Box account ending '+v.account.slice(-4)+' · '+key(v.account).slice(0,12),
  };
  return {option,account:v.account,connector:v.connector,uploadRoute:v.uploadRoute};
}
// The operator can check incomplete or conflicting rows without printing their contents.
export function configuredBoxes(raw:string) {
  const invalid={rows:[] as Binding[],invalid:true};
  if(Buffer.byteLength(raw)>65_536) return invalid;
  let input:unknown;
  try {input=JSON.parse(raw)} catch {return invalid}
  if(!Array.isArray(input)||input.length>100) return invalid;
  const bindings:Binding[]=[];
  for(const item of input) {
    const row=definition.safeParse(item);
    if(row.success) bindings.push(row.data);
  }
  // A duplicate must never let array order decide which person receives access.
  const rows=bindings.filter(row=>bindings.every(other=>row===other||
    (row.account!==other.account&&row.connector!==other.connector)));
  return {rows,invalid:rows.length!==input.length};
}
export function boxPolicies(owner:string,env:Readonly<Record<string,string|undefined>>=process.env):Policy[] {
  const raw=env.CARRY_BOX_BINDINGS;
  if(raw===undefined){
    if(owner!==env.CARRY_BOX_OWNER||!digits.safeParse(env.CARRY_BOX_ACCOUNT).success||
        !digits.safeParse(env.CARRY_BOX_FILE).success) return [];
    const folder=digits.safeParse(env.CARRY_BOX_FOLDER).success&&validUploadPath(env.CARRY_BOX_UPLOAD_ROUTE)
      ?env.CARRY_BOX_FOLDER:undefined;
    return [describe({owner,account:env.CARRY_BOX_ACCOUNT!,file:env.CARRY_BOX_FILE!,folder,
      uploadRoute:folder?env.CARRY_BOX_UPLOAD_ROUTE:undefined})];
  }
  return configuredBoxes(raw).rows.filter(row=>row.owner===owner).map(describe);
}
export function selectedPolicy(policies:Policy[],link:BoxLink) {
  return policies.find(({option})=>!link.sample&&option.account===link.account&&
    option.item===link.item&&option.label===link.label&&(!link.folder||link.folder===option.folder));
}
