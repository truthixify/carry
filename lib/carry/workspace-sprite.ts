import {z} from 'zod';
import type {Database} from './database.ts';
import {remoteAllowed} from './resource-limits.ts';

const config=z.strictObject({
  owner:z.uuid(),binding:z.uuid(),origin:z.url(),until:z.int().positive(),ceilingCents:z.int().positive(),
});

// An operator may reserve a bounded window on the existing account Sprite.
// This never provisions a personal worker, changes a Fly limit or enables a
// user's scheduling preference. An absent or rotated binding fails closed.
export function configuredWorkspaceGrant(env=process.env) {
  if(env.CARRY_IDENTITY!=='workos'||env.CARRY_APP_ENV!=='integration'||
    !env.CARRY_WORKSPACE_PREPARATION||env.CARRY_WORKSPACE_PREPARATION.length>1024)return;
  try {
    const grant=config.parse(JSON.parse(env.CARRY_WORKSPACE_PREPARATION));
    if(grant.origin===env.CARRY_ORIGIN&&
       /^https:\/\/[a-z0-9-]+\.sprites\.app$/.test(grant.origin)&&grant.until>Date.now())return grant;
  }catch{return;}
}

export function workspaceGrant(owner:string,env=process.env) {
  const grant=configuredWorkspaceGrant(env);
  if(grant?.owner===owner)return grant;
}

export function workspaceDevice(db:Database,owner:string,device:string) {
  return remoteAllowed('worker')&&!!db.one(`SELECT 1 FROM owners o JOIN devices d ON d.owner=o.id
    WHERE o.id=? AND o.identity='workos' AND d.id=? AND d.provider_session IS NOT NULL
    AND d.label IN ('iPhone','iPad') AND d.expires>?`,owner,device,Date.now());
}
