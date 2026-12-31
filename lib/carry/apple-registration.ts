import {createCipheriv,createDecipheriv,createHmac,randomBytes,randomUUID} from 'node:crypto';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {ApplePushRequest,ApplePushReceipt} from './alerts.ts';
import {CarryError} from './problem.ts';

type Enrollment=Extract<ApplePushRequest['command'],{kind:'enroll'}>;
export type AppleOptions=Omit<Enrollment,'environment'|'token'|'kind'>;
export type PushConfig={environment:Enrollment['environment'];key:Buffer};
export type Endpoint={
  owner:string;device:string;generation:string;environment:string;created:number;refreshed:number;expires:number;
  sealed:string;settings:string;fingerprint:string;
};

export function pushConfig(env=process.env):PushConfig|undefined {
  const environment=env.CARRY_APNS_ENVIRONMENT,key=env.CARRY_APNS_STORAGE_KEY;
  if((environment!=='development'&&environment!=='production')||!key||!/^[a-f0-9]{64}$/i.test(key))return;
  return {environment,key:Buffer.from(key,'hex')};
}
function context(e:Pick<Endpoint,'owner'|'device'|'generation'|'environment'>) {
  return Buffer.from(['carry-apns-v1',e.environment,e.owner,e.device,e.generation].join('/'));
}

export function openToken(config:PushConfig,entry:Endpoint) {
  if(entry.environment!==config.environment)throw Error('Wrong APNs environment.');
  const blob=Buffer.from(entry.sealed,'base64url');
  const cipher=createDecipheriv('aes-256-gcm',config.key,blob.subarray(0,12));
  cipher.setAAD(context(entry));
  cipher.setAuthTag(blob.subarray(12,28));
  return Buffer.concat([cipher.update(blob.subarray(28)),cipher.final()]).toString('hex');
}

// No registration token enters a workspace snapshot, portable archive, activity
// item or replayable operation. Deleting the device also deletes its endpoint.
export function registerPush(db:Database,client:Session,input:ApplePushRequest,
    config=pushConfig(),now=Date.now()):ApplePushReceipt {
  const {device,owner,label}=client;
  const live=db.one<{expires:number}>('SELECT expires FROM devices WHERE id=? AND owner=? AND label=? AND expires>?',device,owner,label,now);
  if(!live||input.owner!==owner||device!==input.device||(label!=='iPhone'&&label!=='iPad'))
    throw new CarryError(403,'device','Use the signed-in Apple device.');
  const c=input.command;
  if(c.kind==='remove'){
    db.run('DELETE FROM apple_endpoints WHERE device=? AND owner=?',device,owner);
    return {owner,device,state:'removed'};
  }
  if(!config||config.environment!==c.environment)return {owner,device,state:'unavailable'};
  const environment=c.environment;
  const fingerprint=createHmac('sha256',config.key).update(environment+'/'+c.token).digest('base64url');
  const previous=db.one<Endpoint>('SELECT * FROM apple_endpoints WHERE device=? AND owner=?',device,owner);
  const generation=previous?.fingerprint===fingerprint ? previous.generation:randomUUID();
  const iv=randomBytes(12);
  const cipher=createCipheriv('aes-256-gcm',config.key,iv);
  cipher.setAAD(context({owner,device,generation,environment}));
  const encrypted=Buffer.concat([cipher.update(Buffer.from(c.token,'hex')),cipher.final()]);
  const sealed=Buffer.concat([iv,cipher.getAuthTag(),encrypted]).toString('base64url');
  const {zone,permission,disabled,sound}=c;
  const until=Math.min(now+30*86400000,live.expires);
  db.run('DELETE FROM apple_endpoints WHERE fingerprint=? AND device<>?',fingerprint,device);
  db.run(`INSERT INTO apple_endpoints(device,owner,environment,fingerprint,sealed,generation,created,refreshed,expires,settings)
      VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(device) DO UPDATE SET environment=excluded.environment,
      fingerprint=excluded.fingerprint,sealed=excluded.sealed,generation=excluded.generation,
      refreshed=excluded.refreshed,expires=excluded.expires,settings=excluded.settings`,
    device,owner,environment,fingerprint,sealed,generation,now,now,until,JSON.stringify({zone,permission,disabled,sound}));
  return {device,owner,state:'registered',until};
}
