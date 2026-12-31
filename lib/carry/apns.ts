import {connect,type ClientHttp2Session,sensitiveHeaders} from 'node:http2';
import {createPrivateKey,sign} from 'node:crypto';
import {readFileSync} from 'node:fs';
import type {ProviderResponse,Submission} from './apple-delivery.ts';
import type {PushConfig} from './apple-registration.ts';

function encode(value:object){return Buffer.from(JSON.stringify(value)).toString('base64url');}
export function payload(packet:Submission) {
  return JSON.stringify({
    aps:{alert:{title:'Carry',body:packet.grouped?'Open Carry to review updates.':'Open Carry to review an update.'},
      category:packet.grouped?'group':'open',sound:packet.sound?'default':undefined,
      'interruption-level':packet.sound?'active':'passive'},
    event:packet.event,grouped:packet.grouped,expires:packet.expires,
  });
}

// Only the dispatch process needs access to the signing key. Neither the
// origin nor the app topic is taken from device-supplied data.
export function appleProvider(config:PushConfig,env=process.env) {
  const team=env.CARRY_APNS_TEAM,keyID=env.CARRY_APNS_KEY_ID,path=env.CARRY_APNS_KEY_FILE;
  if(!team||!/^[A-Z0-9]{10}$/.test(team)||!keyID||!/^[A-Z0-9]{10}$/.test(keyID)||!path)
    throw Error('Apple provider is unavailable.');
  const key=createPrivateKey(readFileSync(path));
  if(key.asymmetricKeyType!=='ec'||key.asymmetricKeyDetails?.namedCurve!=='prime256v1')throw Error('Invalid APNs key.');
  const sandbox=config.environment==='development';
  const origin=sandbox?'https://api.sandbox.push.apple.com':'https://api.push.apple.com';
  const topic=sandbox?'app.carrynotes.workspace.dev':'app.carrynotes.workspace';
  let session:ClientHttp2Session|undefined;
  let jwt='',issued=0;
  function authorization(){
    const now=Math.floor(Date.now()/1000);
    if(!jwt||now-issued>=45*60) {
      const content=encode({alg:'ES256',kid:keyID})+'.'+encode({iss:team,iat:now});
      const signature=sign('sha256',Buffer.from(content),{key,dsaEncoding:'ieee-p1363'});
      jwt=content+'.'+signature.toString('base64url');issued=now;
    }
    return 'bearer '+jwt;
  }
  async function send(packet:Submission):Promise<ProviderResponse> {
    if(packet.expires<=Date.now()||!/^(?:[0-9a-f]{2}){8,256}$/.test(packet.token))return {status:400};
    if(!session||session.closed||session.destroyed) {
      const current=connect(origin,{minVersion:'TLSv1.2'});
      current.on('error',()=>current.destroy());
      current.on('goaway',()=>current.close());
      session=current;
    }
    const req=session.request({
      ':method':'POST',':path':'/3/device/'+packet.token,
      'apns-topic':topic,'apns-push-type':'alert','apns-priority':packet.sound?'10':'5',
      'apns-id':packet.id,'apns-expiration':String(Math.floor(packet.expires/1000)),
      'apns-collapse-id':packet.event,'content-type':'application/json',
      authorization:authorization(),[sensitiveHeaders]:['authorization',':path'],
    });
    return new Promise<ProviderResponse>(resolve=>{
      let status=0,body='';
      const timer=setTimeout(()=>{req.destroy();resolve({status:0});},10000);
      req.setEncoding('utf8');
      req.on('response',headers=>{status=Number(headers[':status'])||0;});
      req.on('data',chunk=>{if(body.length<2048)body+=chunk;});
      req.on('error',()=>resolve({status:0}));
      req.on('close',()=>{clearTimeout(timer);resolve({status:0});});
      req.on('end',()=>{
        let reason:string|undefined;
        try {if(body)reason=JSON.parse(body).reason;} catch { /* response status still applies */ }
        if(reason==='ExpiredProviderToken')jwt='';
        resolve({status,reason});
      });
      req.end(payload(packet));
    });
  }
  return {send,close(){session?.destroy();}};
}
