import { WorkOS } from '@workos-inc/node';
import { safeDestination, type DeviceLabel } from './contract.ts';
import { digest, opaque, putHandoff, takeHandoff, workOSLogin, type Verified } from './identity.ts';
import type { Database } from './database.ts';
import { CarryError } from './problem.ts';

export function provider(host: string, env: NodeJS.ProcessEnv = process.env) {
  if(env.CARRY_IDENTITY==='invite') {
    const cutoff=Date.parse(env.CARRY_INVITE_UNTIL || '');
    if (env.CARRY_APP_ENV!=='integration' || !env.CARRY_ORIGIN || env.WORKOS_API_KEY ||
        env.WORKOS_CLIENT_ID || env.CARRY_PREVIEW==='1' || !(cutoff>Date.now())) return 'unavailable';
    const origin=URL.parse(env.CARRY_ORIGIN);
    return origin?.origin===env.CARRY_ORIGIN && origin.protocol==='https:' && origin.host===host
      ? 'invite' : 'unavailable';
  }
  if (env.CARRY_ORIGIN && env.WORKOS_API_KEY && env.WORKOS_CLIENT_ID &&
      (!env.CARRY_IDENTITY || env.CARRY_IDENTITY === 'workos')) {
    const origin = URL.parse(env.CARRY_ORIGIN);
    if (!origin || origin.host !== host || (origin.protocol !== 'https:' && !loopback(host)) ||
        origin.origin !== env.CARRY_ORIGIN) return 'unavailable';
    return 'workos';
  }
  // Staging keys in .env.local do not activate provider access on a development port.
  if ((env.CARRY_IDENTITY === 'development' || (!env.CARRY_IDENTITY && env.NODE_ENV === 'development')) &&
      loopback(host) && !env.CARRY_ORIGIN && env.CARRY_APP_ENV!=='release' && env.CARRY_APP_ENV!=='integration')
    return 'development';
  return 'unavailable';
}
// Temporary access to existing invite accounts during an integration cutover.
// Keep every issued token bound to its original owner namespace.
export function existingTestAccess(host: string, env: NodeJS.ProcessEnv = process.env) {
  return env.CARRY_APP_ENV === 'integration' && env.CARRY_KEEP_TEST_LOGINS === '1' &&
    env.CARRY_ORIGIN?.startsWith('https://') === true && env.WORKOS_API_KEY?.startsWith('sk_test_') === true &&
    Date.parse(env.CARRY_INVITE_UNTIL || '') > Date.now() && provider(host,env) === 'workos';
}
function loopback(host: string) {
  return /^(?:localhost|127\.0\.0\.1|\[::1\]|10\.0\.2\.2)(?::[0-9]{1,5})?$/.test(host);
}
export function workos() {
  return new WorkOS(process.env.WORKOS_API_KEY!, {clientId:process.env.WORKOS_CLIENT_ID!}).userManagement;
}
type Intent = {
  state: string; verifier: string; next: string; challenge?: string;
  appState?: string; label: DeviceLabel; expires?:number;
};
type NativeTicket = { verified: Verified; challenge: string; label: DeviceLabel; hint?:string };

export function appReturn(state:string,result:{ticket:string}|{error:string}):string {
  const scheme=process.env.CARRY_APP_ENV==='release'?'carrynotes':'carrynotes-dev';
  return scheme+'://signin?'+new URLSearchParams({...result,state});
}
const keyFormat = /^[\w-]{43}$/;
const nativeFailureKey=(state:string)=>'native-failure:'+state;
export const authCookie = 'carry_login';
export function cookieFor(secure: boolean) {
  return secure ? '__Host-carry_account' : 'carry_account';
}

export async function startLogin(db: Database, params: URLSearchParams, sdk = workos()) {
  const label = params.get('client') ?? 'Web';
  if (label !== 'Web' && label !== 'iPhone' && label !== 'iPad')
    throw new CarryError(400, 'client', 'Open sign-in from the Carry app.');
  const challenge = params.get('challenge') || '';
  const appState = params.get('appState') || '';
  if (label !== 'Web' && (!keyFormat.test(challenge) || !keyFormat.test(appState)))
    throw new CarryError(400, 'client', 'Restart sign-in from the app.');
  // The app starts one hosted flow. Its query cannot override AuthKit,
  // pick an OAuth provider or choose a separate return address.
  if (params.has('method') || params.has('provider') || params.getAll('client').length>1 ||
      (label!=='Web' && (params.getAll('appState').length!==1 || params.getAll('challenge').length!==1)))
    throw new CarryError(400,'method','Start sign-in from Carry.');
  const auth = await sdk.getAuthorizationUrlWithPKCE({
    provider:'authkit', clientId:process.env.WORKOS_CLIENT_ID!,
    redirectUri:process.env.CARRY_ORIGIN + '/auth/callback',
    ...(label==='Web'&&params.get('next')==='/account/removal'&&{maxAge:0}),
    screenHint:label==='Web' && params.get('mode')==='signup' ? 'sign-up':'sign-in',
  });
  const key = opaque();
  const intent: Intent = {
    state:auth.state, verifier:auth.codeVerifier, next:safeDestination(params.get('next')), label,
    ...(label !== 'Web' ? {challenge,appState,expires:Date.now()+600_000} : {}),
  };
  // Keep the native return address a little longer than the login proof.
  // A late return can dismiss the sheet, but can never open a workspace.
  if (intent.appState) {
    db.atomic(()=>{
      putHandoff(db,key,intent,1_800_000);
      // A lost browser cookie may only cancel this attempt. Keep the
      // failure lookup separate from the cookie, PKCE verifier and ticket.
      putHandoff(db,nativeFailureKey(intent.state),{appState,intentDigest:digest(key)},1_800_000);
    });
  } else putHandoff(db,key,intent,600_000);
  return {key,url:auth.url};
}

export function expiredNativeReturn(db:Database,query:URLSearchParams) {
  const states=query.getAll('state');
  if (states.length!==1 || !keyFormat.test(states[0])) return;
  return db.atomic(()=>{
    const row=db.one<{payload:string}>('DELETE FROM handoffs WHERE key=? AND expires>? RETURNING payload',
      digest(nativeFailureKey(states[0])),Date.now());
    if (!row) return;
    const {appState,intentDigest}=JSON.parse(row.payload);
    db.run('DELETE FROM handoffs WHERE key=?',intentDigest);
    return appReturn(appState,{error:'expired'});
  });
}

export async function finishLogin(db: Database, key: string, query: URLSearchParams, sdk = workos()):Promise<{next:string;token?:string}> {
  if (!keyFormat.test(key)) throw new CarryError(400,'expired','Please restart sign-in.');
  const intent = db.atomic(()=>{
    const saved=takeHandoff<Intent>(db,key);
    if (saved.appState) db.run('DELETE FROM handoffs WHERE key=?',digest(nativeFailureKey(saved.state)));
    return saved;
  });
  const code = query.get('code');
  const failed=(reason:'cancelled'|'verify'|'expired'|'unavailable')=>({next:intent.appState&&intent.challenge
    ?appReturn(intent.appState,{error:reason})
    :'/login?error='+reason+'&next='+encodeURIComponent(intent.next)});
  if (intent.label!=='Web' && (!intent.expires || Date.now()>=intent.expires)) return failed('expired');
  if (!code || !intent.state || intent.state !== query.get('state') || query.has('error') ||
      query.getAll('state').length!==1 || query.getAll('code').length!==1) return failed('cancelled');
  let auth:Awaited<ReturnType<typeof sdk.authenticateWithCode>>;
  try {
    auth = await sdk.authenticateWithCode({
      code,codeVerifier:intent.verifier,clientId:process.env.WORKOS_CLIENT_ID!,
    });
  } catch { return failed('expired'); }
  if (!auth.user.emailVerified || auth.impersonator) return failed('verify');
  if (intent.challenge && auth.authenticationMethod==='AppleOAuth') return failed('unavailable');
  let verified:Verified;
  try {verified=verifiedIdentity(auth);} catch {return failed('expired');}
  if (intent.challenge) {
    const ticket=issueNativeTicket(db,verified,intent.challenge,intent.label,auth.user.email);
    return {next:appReturn(intent.appState!,{ticket})};
  }
  return {next:intent.next,token:workOSLogin(db,verified,'Web')};
}
// Only accept a direct server-to-server WorkOS result. The client never
// supplies a subject, an email verification flag or a provider session ID.
type Authentication=Awaited<ReturnType<ReturnType<typeof workos>['authenticateWithCode']>>;
function verifiedIdentity(auth:Authentication):Verified {
  if (!auth.user.emailVerified || !auth.user.id || auth.impersonator)
    throw new CarryError(403,'verify','Verify your email to continue with Carry.');
  let claims;
  try {claims=JSON.parse(Buffer.from(auth.accessToken.split('.')[1],'base64url').toString());} catch {}
  if(typeof claims?.sid!=='string' || !claims.sid || (claims.sub!==undefined && claims.sub!==auth.user.id))
    throw new CarryError(502,'provider','Carry could not confirm this session. Please try again.');
  return {subject:auth.user.id,name:auth.user.firstName || auth.user.email,providerSession:claims.sid,
    ...(Number.isSafeInteger(claims.auth_time)&&{authenticatedAt:claims.auth_time*1000})};
}

function issueNativeTicket(db:Database,verified:Verified,challenge:string,label:DeviceLabel,hint:string) {
  const ticket=opaque();
  putHandoff(db,ticket,{verified,challenge,label,hint},60_000);
  return ticket;
}
export function exchange(db: Database, ticket: string, verifier: string, label: DeviceLabel) {
  return exchangeAccount(db,ticket,verifier,label).token;
}
export function exchangeAccount(db: Database, ticket: string, verifier: string, label: DeviceLabel) {
  const handoff = takeHandoff<NativeTicket>(db,ticket);
  if (handoff.label !== label || digest(verifier) !== handoff.challenge)
    throw new CarryError(401,'expired','Restart sign-in on this device.');
  // The verified email helps the person confirm the destination once. It is
  // never a lookup key or part of the callback URL or the saved notebook.
  const token=workOSLogin(db,handoff.verified,label);
  const device=db.one<{expires:number}>('SELECT expires FROM devices WHERE token=?',digest(token));
  return {token,accountHint:handoff.hint,sessionExpiresAt:device?.expires};
}
