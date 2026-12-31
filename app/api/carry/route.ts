import {memoryAction} from '../../../lib/carry/memory-store';
import {voiceAction} from '../../../lib/carry/voice-store';
import {syncHint,watchChanges} from '../../../lib/carry/apple-sync';
import {stageUpload} from '../../../lib/carry/upload-store';
import { type NextRequest, NextResponse } from 'next/server';
import { accountAction,receiptKey } from '../../../lib/carry/account-store';
import {finishIdentity,receiptFor} from '../../../lib/carry/removal';
import {removeProviderUser,managesIdentity} from '../../../lib/carry/removal-provider';
import {observe,requestGroup,serviceStatus,type Group} from '../../../lib/carry/health';
import { support } from '../../../lib/carry/support';
import { accounts } from '../../../lib/carry/database';
import { request, type Reply } from '../../../lib/carry/contract';
import { cookieFor, exchangeAccount, existingTestAccess, provider, workos } from '../../../lib/carry/auth';
import { authorize, isTestSession, localLogin } from '../../../lib/carry/identity';
import { prepareBox, transferBox, inspectSelectedBox, checkDeliveredCopy } from '../../../lib/carry/box-store';
import { prepareClip } from '../../../lib/carry/capture-store';
import { armWorkspaceSession } from '../../../lib/carry/preparation-run';
import { prepareSessionReview } from '../../../lib/carry/preparation-review';
import { prepareImport } from '../../../lib/carry/source-store';
import { transfer } from '../../../lib/carry/transfer-store';
import { execute } from '../../../lib/carry/workspace';
import { CarryError } from '../../../lib/carry/problem';

export const runtime = 'nodejs';
const headers = {'Cache-Control':'private, no-store', Vary:'Cookie, Authorization'};
const json = (v: Reply, status=200) => NextResponse.json(v,{headers,status});

async function inputText(req:NextRequest, maxBytes:number) {
  const reader=req.body?.getReader();
  if(!reader) return '';
  const decoder=new TextDecoder();
  let size=0, text='';
  for(;;) {
    const chunk=await reader.read();
    if(chunk.done) return text+decoder.decode();
    size+=chunk.value.byteLength;
    if(size>maxBytes) {
      await reader.cancel();
      throw new CarryError(413,'size','This save is too large. Your local pages are still available.');
    }
    text+=decoder.decode(chunk.value,{stream:true});
  }
}

export async function POST(req: NextRequest) {
  const started=performance.now(),trace:{group?:Group}={};
  const response=await handle(req,trace);
  if(trace.group)observe(trace.group,response.status,performance.now()-started);
  return response;
}

async function handle(req:NextRequest,trace:{group?:Group}){
  try {
    const host = req.headers.get('host') || '';
    const origin = req.headers.get('origin');
    const site = req.headers.get('sec-fetch-site');
    const native = req.headers.get('x-carry-client') === 'native';
    const secure = req.nextUrl.protocol === 'https:' || !!process.env.CARRY_ORIGIN?.startsWith('https:');
    const jar = cookieFor(secure);
    if ((site && site!=='same-origin' && site!=='none') ||
        (origin && origin !== (secure ? 'https://' : 'http://') + host) ||
        (native && (origin || site)) ||
        req.headers.get('content-type')?.split(';')[0] !== 'application/json')
      return json({message:'Open Carry on this device to continue.'},403);
    if (req.headers.get('x-carry')!=='v1')
      return json({code:'version',message:'Update Carry to open this workspace. Keep your local drafts.'},426);
    const token = native ? req.headers.get('authorization')?.match(/^Bearer ([\w-]+)$/)?.[1] : req.cookies.get(jar)?.value;
    const parsed = request.safeParse(JSON.parse(await inputText(req,token?.length === 43 ? 12_000_000 : 700_000)));
    if (!parsed.success) return json({code:'invalid',message:'Check the entered details and try again.'},400);
    const input = parsed.data;
    trace.group=requestGroup(input.action);
    const identity = provider(host);
    const testAccounts = existingTestAccess(host);
    if(input.action==='serviceStatus')return json({serviceStatus:serviceStatus(accounts(),identity!=='unavailable')});
    if (input.action==='support') return json({support:support(accounts(),input)});
    if (input.action==='options') return json({identity,testAccounts:testAccounts||undefined});
    if (identity==='unavailable') return json({code:'configuration',message:'Sign-in is unavailable on this server.'},503);
    const db = accounts();
    const sessionIdentity = (token:string) => testAccounts && isTestSession(db,token) ? 'invite' : identity;
    const session = (token:string,recovery?:string,accountHint?:string,sessionExpiresAt?:number) => {
      const {reply} = execute(db,sessionIdentity(token),token,{action:'read'});
      const result = json({...reply,recovery,token:native?token:undefined,accountHint:native?accountHint:undefined,sessionExpiresAt});
      if (!native) result.cookies.set(jar,token,{path:'/',secure,sameSite:'lax',httpOnly:true,maxAge:30*86400});
      return result;
    };
    if (input.action==='signIn'||input.action==='register'||input.action==='recover') {
      if ((identity==='workos' && (!testAccounts || input.action==='register')) || (input.label==='Web') === native)
        return json({message:'Use your account provider to sign in.'},403);
      const login = await localLogin(db,input,identity==='workos'?'invite':identity);
      return session(login.token,login.recovery);
    }
    if (input.action==='exchange') {
      if (!native || identity!=='workos' || input.label==='Web')
        return json({message:'Continue sign-in from your device.'},403);
      const access=exchangeAccount(db,input.ticket,input.verifier,input.label);
      return session(access.token,undefined,access.accountHint,access.sessionExpiresAt);
    }
    if(['inspectBox','verifyBoxCopy','tool','paper','office','practice','lecture','memory','voice','watchChanges','applePush','filePart','reportPack','uploadClip'].includes(input.action)&&!native)return json({message:'Use the signed-in device.'},403);
    if(!native&&input.action==='account'&&['personalCopy','copyBytes','discardCopy','deviceRemoval'].includes(input.change.kind))
      return json({message:'Use the signed-in device.'},403);
    const mode=sessionIdentity(token || '');
    if(input.action==='verifyBoxCopy')return json({boxCheck:await checkDeliveredCopy(db,mode,token||'',input)});
    if(input.action==='inspectBox')return json({boxSelection:await inspectSelectedBox(db,mode,token||'',input)});
    if(input.action==='memory')return json({memory:await memoryAction(db,mode,token||'',input)});
    if(input.action==='voice')return json({voice:await voiceAction(db,mode,token||'',input)});
    if(input.action==='watchChanges')return json(await watchChanges(db,mode,token||'',input,req.signal));
    if(input.action==='uploadClip'){
      const step=stageUpload(db,mode,token||'',input);
      if('status' in step)return json({upload:step.status});
      if('accepted' in step){
        const current=execute(db,mode,token||'',{action:'read'}).reply.data;
        return json({data:current,receipt:step.accepted});
      }
      const inspected=await prepareClip(db,mode,token||'',step.request);
      return json(execute(db,mode,token||'',step.request,inspected,step.lock).reply);
    }
    if(input.action==='portable') return json({portable:await transfer(db,mode,token||'',input)});
    if(input.action==='boxTransfer') await transferBox(db,mode,token||'',input);
    const prepared=input.action==='clip'?await prepareClip(db,mode,token||'',input):
      input.action==='prepareSession'||input.action==='calendar'?await prepareSessionReview(db,mode,token||'',input):
      input.action==='box'?await prepareBox(db,mode,token||'',input):
      input.action==='importSource'?await prepareImport(db,mode,token||'',input):undefined;
    const result = input.action==='account' ? accountAction(db,mode,token||'',input.change) :
      execute(db,mode,token || '',input,prepared,undefined,
        native&&(input.action==='read'||input.action==='save')?syncHint(req.headers.get('x-carry-sync')):undefined);
    if(native&&mode==='workos'&&process.env.CARRY_WORKSPACE_PREPARATION) {
      if(input.action==='prepareSession')armWorkspaceSession(db,input.owner);
      else if(input.action==='read') {
        // Incremental and unchanged replies can be the first sync after the
        // Sprite sleeps. Resolve the owner from server-verified state only.
        const owner=result.reply.data?.owner??result.reply.sync?.owner??
          (result.reply.unchanged ? authorize(db,token||'',mode).owner:undefined);
        if(owner)armWorkspaceSession(db,owner);
      }
    }
    if (result.revokeSessions?.length) {
      const ended = await Promise.allSettled(result.revokeSessions.map(sessionId=>workos().revokeSession({sessionId})));
      if (ended.some(v=>v.status==='rejected'))
        result.reply.message = 'Carry access ended. Your provider could not confirm its sign-out.';
    }
    if(input.action==='account'&&input.change.kind==='remove'&&result.signedOut&&mode==='workos'&&managesIdentity()){
      const proof=receiptKey(input.change.reference);
      await finishIdentity(db,proof,removeProviderUser);
      result.reply.removal=db.atomic(()=>receiptFor(db,proof));
    }
    const response = json(result.reply);
    if (result.signedOut && !native) response.cookies.set(jar,'',{path:'/',httpOnly:true,sameSite:'lax',secure,maxAge:0});
    return response;
  } catch (error) {
    if (error instanceof CarryError) return json({code:error.code,message:error.message},error.status);
    if (error instanceof Error && (('errcode' in error && error.errcode===13)||('code' in error&&error.code==='ENOSPC')))
      return json({code:'storage',message:'Storage is full. Existing work is unchanged. Retry after space is available.'},507);
    if (error instanceof SyntaxError) return json({message:'The request could not be read.'},400);
    return json({message:'Carry could not reach the workspace. Retry when connected.'},503);
  }
}
