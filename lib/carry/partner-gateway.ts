import {execFile} from 'node:child_process';
import {createHash} from 'node:crypto';
import {promisify} from 'node:util';
import {z} from 'zod';

export type Partner='deepgram'|'pinecone';
export type FindGateway=(provider:Partner,selector:string)=>Promise<string>;

export function availableGateways(value:unknown,provider:Partner) {
  const parsed=z.object({connections:z.array(z.unknown())}).parse(value);
  const match=z.object({provider:z.literal(provider),gateway_base_url:z.url()});
  const choices=new Map<string,string>();
  const duplicate=new Set<string>();
  for(const row of parsed.connections){
    const found=match.safeParse(row);
    if(!found.success)continue;
    const url=new URL(found.data.gateway_base_url);
    if(!['http:','https:'].includes(url.protocol)||url.username||url.password||url.search||url.hash)continue;
    const root=url.href.replace(/\/+$/,'').replace(/\/v1$/,'');
    const key=createHash('sha256').update(root).digest('hex');
    if(choices.has(key))duplicate.add(key);
    choices.set(key,root);
  }
  for(const key of duplicate)choices.delete(key);
  return choices;
}
export async function listedGateways(provider:Partner) {
  const {stdout}=await promisify(execFile)('sprite-env',['connectors','list'],{timeout:8000,maxBuffer:4_000_000});
  return availableGateways(JSON.parse(stdout),provider);
}
export const findGateway:FindGateway=async(provider,selector)=>{
  const root=(await listedGateways(provider)).get(selector);
  if(!root)throw new Error('The approved connector is unavailable.');
  return root;
};

export async function limitedResponse(response:Response,max:number):Promise<Buffer>{
  if(!response.body||!response.ok||Number(response.headers.get('content-length')??0)>max) {
    await response.body?.cancel();
    throw Error('Partner response unavailable.');
  }
  const parts:Buffer[]=[];
  let n=0;
  const reader=response.body.getReader();
  for(;;) {
    const chunk=await reader.read();
    if(chunk.done)return Buffer.concat(parts);
    n+=chunk.value.length;
    if(n>max){await reader.cancel();throw Error('Partner response exceeded the limit.')}
    parts.push(Buffer.from(chunk.value));
  }
}
