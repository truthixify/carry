import {z} from 'zod';
import type {Provisioner} from '../lib/carry/personal-worker.ts';

// Operator tooling only. No owner ID, document, job payload or login token
// goes to the provisioning API. Creation leaves the Sprite stopped.
const response = z.object({
  name:z.string(), external_group_id:z.string(), backend:z.literal('sprites_2'),
  organization:z.string(), status:z.string(),
  url_settings:z.object({auth:z.literal('sprite'), private_access:z.string().optional()}),
  config:z.object({ephemeral_disk:z.boolean().optional()}).optional(),
  spend_limit:z.object({
    amount_cents:z.number().int().positive().nullable().optional(),
    reached:z.boolean().optional(),
  }).nullable().optional(),
});
const api='https://api.sprites.dev/v1/sprites';
type Transport=(url:string, init:RequestInit)=>Promise<Response>;
export type SpriteRequest=(method:'GET'|'PUT'|'POST',path:string,payload?:unknown)=>Promise<Response>;

export function spriteProvider(token:string,organization:string,send:Transport=fetch):Provisioner {
  if (!token) return async ()=>'unavailable';
  return managedSprites(organization,(method,path,payload)=>send(api+path,{
    method,headers:{Authorization:'Bearer '+token,'Sprites-Api-Version':'2026-12-01','Content-Type':'application/json'},
    body:payload===undefined?undefined:JSON.stringify(payload),redirect:'error',signal:AbortSignal.timeout(12_000),
  }));
}

export function managedSprites(organization:string,send:SpriteRequest,strict=false):Provisioner {
  return async ({name,binding},ceiling)=>{
    if(!organization || !/^carry-[a-f0-9]{22}$/.test(name) || !z.uuid().safeParse(binding).success ||
       !Number.isSafeInteger(ceiling) || ceiling<1 || ceiling>100_000_000) return 'unavailable';
    const call=(method:'GET'|'PUT'|'POST',payload?:unknown)=>send(method,method==='POST'?'':'/'+name,payload);
    const inspect=async (reply:Response)=>{
      if(!reply.ok) return;
      const body=await reply.json();
      const parsed=response.safeParse(body?.data ?? body);
      if(!parsed.success) return;
      const value=parsed.data;
      if(value.name!==name || value.external_group_id!==binding || value.organization!==organization ||
        value.url_settings.private_access==='org_users' || value.config?.ephemeral_disk===true) return;
      if(strict && (value.url_settings.private_access!=='admins' || value.config?.ephemeral_disk!==false)) return;
      return value;
    };
    let reply=await call('GET');
    if(reply.status===404){
      const created=await call('POST',{
        name,external_group_id:binding,start:false,
        config:{auto_idle:true,idle_timeout_ms:30000,ephemeral_disk:false},url_settings:{auth:'sprite'},
      });
      if(created.status===429) return 'capacity';
      if(!created.ok && created.status!==409) return 'unavailable';
      reply=await call('GET');
    }
    if(reply.status===429) return 'capacity';
    let sprite=await inspect(reply);
    if(!sprite) return 'unavailable';
    // Never raise an existing limit. Confirm a new one on an independent read.
    if(sprite.spend_limit?.amount_cents==null) {
      if(sprite.status!=='cold') return 'unavailable';
      const update=await call('PUT',{spend_limit:{amount_cents:ceiling}});
      if(!update.ok) return update.status===429?'capacity':'unavailable';
      sprite=await inspect(await call('GET'));
    }
    if(!sprite?.spend_limit?.amount_cents || sprite.spend_limit.amount_cents>ceiling) return 'unavailable';
    if(sprite.spend_limit.reached) return 'capacity';
    switch(sprite.status) {
      case 'running': return 'ready';
      case 'cold': case 'warm': case 'suspended': return 'sleeping';
      case 'booting': case 'resuming': case 'warming': return 'waking';
      default: return 'unavailable';
    }
  };
}
