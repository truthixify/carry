import { createHash, randomBytes, randomUUID, scrypt, timingSafeEqual } from 'node:crypto';
import type { DeviceLabel, Request } from './contract.ts';
import type { Database } from './database.ts';
import {reusingIdentity} from './removal.ts';
import { CarryError, requireSignIn } from './problem.ts';

export type Identity = 'development' | 'invite' | 'workos';
export type Session = {
  owner: string; device: string; name: string; identity: Identity; label: DeviceLabel;
  provider_session: string | null;
};
type LocalRequest = Extract<Request, { action: 'register' | 'signIn' | 'recover' }>;
type LocalOwner = { id: string; passphrase: string; recovery: string };
export type Verified = { subject: string; name: string; providerSession: string; authenticatedAt?:number };

const day = 86400_000;
export function opaque() {
  return randomBytes(32).toString('base64url');
}
export function digest(value: string) {
  return createHash('sha256').update(value).digest('base64url');
}
let activeHashes = 0;
function derive(password: string, salt: string) {
  if (activeHashes >= 2) throw new CarryError(429,'wait','Sign-in is busy. Please try again shortly.');
  activeHashes++;
  return new Promise<Buffer>((ok, fail) =>
    scrypt(password, salt, 64, { N: 131072, r: 8, p: 1, maxmem: 160 * 1024 * 1024 },
      (err, result) => err ? fail(err) : ok(result))).finally(()=>{activeHashes--;});
}
async function passphrase(password: string) {
  const salt = opaque();
  return salt + '.' + (await derive(password, salt)).toString('base64url');
}
function badLogin(): never {
  throw new CarryError(401, 'login_failed', 'Check your username and passphrase or use your recovery code.');
}
function issue(db: Database, owner: string, label: DeviceLabel, sid: string | null = null, authAt?:number) {
  const token = opaque();
  const now = Date.now();
  db.run('DELETE FROM devices WHERE owner=? AND expires<=?', owner, now);
  const device=randomUUID();
  db.run('INSERT INTO devices (id,owner,label,token,expires,seen,provider_session) VALUES(?,?,?,?,?,?,?)',
    device, owner, label, digest(token), now + 30 * day, now, sid);
  db.run('INSERT INTO device_auth(device,verified_at) VALUES(?,?)',device,sid ? authAt??0:now);
  db.bump(owner);
  return token;
}
function enroll(db: Database, subject: string, name: string, identity: Identity, hash?: string, recovery?: string) {
  const id = randomUUID();
  db.run('INSERT INTO owners (id,identity,subject,name,passphrase,recovery,generation) VALUES(?,?,?,?,?,?,?)',
    id, identity, subject, name, hash ?? null, recovery ? digest(recovery) : null, randomUUID());
  return id;
}
export function workOSLogin(db: Database, verified: Verified, label: DeviceLabel) {
  const {subject, name, providerSession} = verified;
  return db.atomic(() => {
    const current = db.one<{id:string}>("SELECT id FROM owners WHERE subject=? AND identity='workos'", subject);
    if(!current)reusingIdentity(db,subject);
    const owner = current?.id ?? enroll(db, subject, name, 'workos');
    db.run('UPDATE owners SET name=? WHERE id=? AND NOT EXISTS(SELECT 1 FROM profiles WHERE owner=?)', name, owner, owner);
    return issue(db, owner, label, providerSession,verified.authenticatedAt);
  });
}

export function createInvitation(db:Database, cutoff:number) {
  const now = Date.now();
  if(!Number.isFinite(cutoff) || cutoff<=now) throw new Error('This test period is closed.');
  const value=randomBytes(18).toString('base64url');
  const expires=Math.min(now+7*day,cutoff);
  db.run('INSERT INTO invitations (digest,created,expires) VALUES(?,?,?)',digest(value),now,expires);
  return {value,expires};
}

function badInvitation():never {
  throw new CarryError(403,'invitation','Enter an unused invitation code for this test service.');
}
export function checkAttempts(db:Database, key:string, limit:number) {
  const now=Date.now();
  db.run('DELETE FROM login_attempts WHERE until_ms<=?',now);
  const attempts = db.one<{attempts:number}>(`INSERT INTO login_attempts VALUES(?,1,?)
    ON CONFLICT(key) DO UPDATE SET attempts=attempts+1 RETURNING attempts`, key, now + 60_000)!;
  if (attempts.attempts > limit)
    throw new CarryError(429, 'wait', 'Too many attempts. Wait a minute, then try again.');
}

// Each type of sign-in has its own owner namespace.
export async function localLogin(db: Database, input: LocalRequest, identity:'development'|'invite'='development'): Promise<{token:string;recovery?:string}> {
  const {action, handle, password, label} = input;
  const key = digest(identity+'\0'+handle);
  let invite: string | undefined;
  if(identity==='invite') {
    checkAttempts(db,'invite_global',50);
    if(action==='register') {
      invite=digest(input.invitation || '');
      if(!db.one('SELECT 1 FROM invitations WHERE digest=? AND claimed IS NULL AND expires>?',invite,Date.now())) badInvitation();
    }
    if(action!=='signIn' && password.length<15)
      throw new CarryError(400,'passphrase','Use at least 15 characters for your test passphrase.');
  }
  checkAttempts(db,key,10);
  const find = () => db.one<LocalOwner>(
    'SELECT id,passphrase,recovery FROM owners WHERE subject=? AND identity=?', handle,identity);
  const previous = find();
  if (action === 'signIn') {
    const [salt, expected] = previous?.passphrase.split('.') ?? [opaque(), Buffer.alloc(64).toString('base64url')];
    const supplied = await derive(password, salt);
    if (!timingSafeEqual(supplied, Buffer.from(expected, 'base64url')) || !previous) badLogin();
    return db.atomic(() => {
      if (find()?.passphrase !== previous.passphrase) badLogin();
      db.run('DELETE FROM login_attempts WHERE key=?', key);
      return {token: issue(db, previous.id, label)};
    });
  }
  const hash = await passphrase(password);
  const recovery = randomBytes(18).toString('base64url');
  return db.atomic(() => {
    const current = find();
    let owner: string;
    if (action === 'register') {
      if (current) throw new CarryError(409, 'name_taken', 'Choose another username or sign in.');
      if (invite && !db.run('UPDATE invitations SET claimed=? WHERE digest=? AND expires>? AND claimed IS NULL',
          Date.now(),invite,Date.now()).changes) badInvitation();
      owner = enroll(db, handle, handle, identity, hash, recovery);
    } else {
      if (!current || digest(input.recovery) !== current.recovery)
        throw new CarryError(401, 'recovery_failed', 'Check your username and recovery code.');
      owner = current.id;
      db.run('UPDATE owners SET passphrase=?, recovery=? WHERE id=?', hash, digest(recovery), owner);
      db.run('DELETE FROM devices WHERE owner=?', owner);
    }
    db.run('DELETE FROM login_attempts WHERE key=?', key);
    return {token: issue(db, owner, label), recovery};
  });
}

export function isTestSession(db: Database, token: string) {
  return token.length === 43 && !!db.one(`SELECT 1 FROM devices d JOIN owners o ON d.owner=o.id
     WHERE d.token=? AND d.expires>? AND o.identity='invite'`,digest(token),Date.now());
}

export function authorize(db: Database, token: string, identity: Identity) {
  if (!token || token.length !== 43) requireSignIn();
  const now = Date.now();
  const session = db.one<Session>(`SELECT d.owner,d.id AS device,o.name,o.identity,d.label,d.provider_session
    FROM devices d JOIN owners o ON d.owner=o.id
    WHERE d.token=? AND d.expires>? AND o.identity=?`, digest(token), now, identity);
  if (!session) requireSignIn();
  db.run('UPDATE devices SET seen=? WHERE id=? AND seen<?', now, session.device, now-30_000);
  return session;
}

export function revoke(db: Database, client: Session, device?: string) {
  const query = device ? 'owner=? AND id=?' : 'owner=?';
  const params = device ? [client.owner, device] : [client.owner];
  const removed = db.all<{provider_session: string|null}>(
    'DELETE FROM devices WHERE ' + query + ' RETURNING provider_session', ...params);
  if (removed.length) db.bump(client.owner);
  return removed.flatMap(row => row.provider_session ? [row.provider_session] : []);
}

// Both the browser return and the app handoff are short-lived and consumed once.
export function putHandoff(db: Database, key: string, data: object, ttl: number) {
  db.run('DELETE FROM handoffs WHERE expires<=?', Date.now());
  db.run('INSERT INTO handoffs VALUES(?,?,?)', digest(key), Date.now()+ttl, JSON.stringify(data));
}
export function takeHandoff<T>(db: Database, key: string): T {
  const row = db.one<{payload: string}>('DELETE FROM handoffs WHERE key=? AND expires>? RETURNING payload',
    digest(key), Date.now());
  if (!row) throw new CarryError(400,'expired','This sign-in has expired. Please start again.');
  return JSON.parse(row.payload);
}
