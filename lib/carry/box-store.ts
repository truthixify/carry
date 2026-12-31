import { boxPolicies,selectedPolicy } from './box-bindings.ts';
import { sha } from './archive.ts';
import { copyBytes,reviewedExport } from './transfer-access.ts';
import { randomUUID } from 'node:crypto';
import type { BoxAccount, BoxCheck, BoxCopy, BoxLink, BoxInspection, BoxRequest, BoxSelection, BoxTransfer, BoxVerification } from './box.ts';
import { boxOptions, boxProvider, BoxUnavailable, checkSize, type BoxProvider, type RemoteItem } from './box-adapter.ts';
import type { Database } from './database.ts';
import type { Receipt } from './contract.ts';
import { authorize, type Identity, type Session } from './identity.ts';
import { requireActive, logActivity, projectItems } from './library-store.ts';
import { inspectFile, type Prepared } from './inspect.ts';
import { fileVersion, saveOriginal } from './source-store.ts';
import { canonical, textSummary } from './document.ts';
import { CarryError, missing, stale } from './problem.ts';
import { allowDelivery, boxDecision, deliver, prepareBoxCopy, stillApproved, updateBoxAuthority } from './decision-store.ts';

type LinkRow={detail:string};
const allowed=(c:BoxLink)=>['active','moved','renamed'].includes(c.status);
export function boxList(db:Database,owner:string,active:Set<string>) {
  return db.all<LinkRow>('SELECT detail FROM box_connections WHERE owner=? ORDER BY rowid DESC',owner)
    .map(row=>JSON.parse(row.detail) as BoxLink).filter(c=>active.has(c.space)&&c.status!=='disconnected');
}
function connection(db:Database,owner:string,space:string,id:string) {
  const row=db.one<LinkRow>('SELECT detail FROM box_connections WHERE owner=? AND space=? AND id=?',owner,space,id);
  if(!row) missing();
  const link=JSON.parse(row.detail) as BoxLink;
  if(link.status==='disconnected') missing();
  return link;
}
function check(db:Database,owner:string,space:string) {
  requireActive(db,owner,space);
  return (id:string)=>connection(db,owner,space,id);
}
function put(db:Database,owner:string,link:BoxLink) {
  db.run('INSERT INTO box_connections VALUES(?,?,?,?) ON CONFLICT(owner,id) DO UPDATE SET detail=excluded.detail',
    owner,link.id,link.space,JSON.stringify(link));
}
function access(db:Database,owner:string,c:BoxLink) {
  const state=allowed(c)?'active':c.status;
  db.run('UPDATE source_files SET access=? WHERE owner=? AND space=? AND connection=?',state,owner,c.space,c.id);
}
function status(reason:BoxUnavailable['reason']) {
  return {
    expired:'Box access expired. Reconnect the same account and refresh.',
    revoked:'Box permission ended. Review access before connecting again.',
    removed:'The selected file was removed or is no longer visible. Verify it before refreshing.',
    unavailable:'Box could not confirm access. The previous version was kept. Refresh to retry.',
  }[reason];
}
export function holdBox(db:Database,client:Pick<Session,'owner'|'label'|'device'>,link:BoxLink,reason:BoxUnavailable['reason']) {
  const {owner}=client;
  const current=connection(db,owner,link.space,link.id);
  if(canonical(current)!==canonical(link)) stale();
  current.status=reason;
  current.statusText=status(reason);
  current.checkedAt=Date.now();
  put(db,owner,current);
  access(db,owner,current);
  updateBoxAuthority(db,client,link.space,link.id,current.statusText);
  db.bump(owner);
}
// A removed server binding must also stop local access to an earlier import.
// An explicit refresh records its own failure against the previously read link.
export function reconcileBoxAccess(db:Database,client:Session,refresh?:string) {
  const rows=db.all<LinkRow>(`SELECT detail FROM box_connections WHERE owner=? AND
    json_extract(detail,'$.sample')=0 AND json_extract(detail,'$.status') NOT IN ('revoked','disconnected')`,client.owner);
  if(!rows.length) return;
  const policies=boxPolicies(client.owner);
  for(const row of rows) {
    const link=JSON.parse(row.detail) as BoxLink;
    if(link.id!==refresh&&!selectedPolicy(policies,link)) holdBox(db,client,link,'revoked');
  }
}
function unique(db:Database,owner:string,c:BoxLink) {
  if(boxList(db,owner,new Set([c.space])).some(other=>other.account===c.account&&other.item===c.item))
    throw new CarryError(409,'box_duplicate','This project already has this source. Refresh its existing connection.');
}
function selectedFile(db:Database,mode:Identity,owner:string,space:string,account:BoxAccount,purpose:string,exportCopies:boolean):BoxLink {
  requireActive(db,owner,space);
  const option=boxOptions(owner).find(o=>o.account===account);
  if(!option||(!option.sample&&mode!=='workos')||(!option.folder&&exportCopies))missing();
  const link:BoxLink={...option,folder:exportCopies?option.folder:undefined,space,id:randomUUID(),file:randomUUID(),
    purpose,status:'active',statusText:'',checkedAt:Date.now(),...(option.sample&&{scenario:'original'})};
  unique(db,owner,link);
  return link;
}
// This is a comparison fingerprint, never an authorization grant. Every
// read independently checks the current owner, project and server binding.
function selectionFor(owner:string,link:BoxLink,item:RemoteItem):BoxSelection {
  if(item.item!==link.item)throw new BoxUnavailable('unavailable');
  checkSize(item);
  const access=link.sample ? boxOptions(owner).find(o=>o.account===link.account):selectedPolicy(boxPolicies(owner),link);
  if(!access)throw new BoxUnavailable('revoked');
  const proof=sha(canonical([owner,link.space,access,item.item,item.revision,item.name,item.size,item.parent]));
  return {account:link.account,item:item.item,name:item.name,revision:item.revision,bytes:item.size,proof};
}

export async function inspectSelectedBox(db:Database,mode:Identity,token:string,req:BoxInspection,
  provider:BoxProvider=boxProvider):Promise<BoxSelection> {
  const {owner,space,account}=req;
  const read=()=>db.atomic(()=>{
    if(authorize(db,token,mode).owner!==owner)missing();
    return selectedFile(db,mode,owner,space,account,'Check file details',false);
  });
  const link=read();
  const confirm=()=>{
    const checked=read();
    if(checked.label!==link.label||checked.item!==link.item||checked.sample!==link.sample)stale();
  };
  try {
    const adapter=await provider(db,owner,link);
    confirm();
    const item=await adapter.inspect();
    confirm();
    return selectionFor(owner,link,item);
  } catch(error) {
    if(error instanceof CarryError)throw error;
    const reason=error instanceof BoxUnavailable?error.reason:'unavailable';
    throw new CarryError(409,'box_'+reason,reason==='unavailable'?'Box could not check the selected file. Try again.':status(reason));
  }
}

export type BoxPreparation={link:BoxLink;prior?:string;remote?:RemoteItem;value?:Prepared};
export async function prepareBox(db:Database,mode:Identity,token:string,req:BoxRequest,provider:BoxProvider=boxProvider) {
  const {command:c,owner,space}=req;
  if(c.kind!=='connect'&&c.kind!=='refresh') return;
  const setup=db.atomic(():BoxPreparation|undefined=>{
    if(authorize(db,token,mode).owner!==owner) missing();
    if(db.one('SELECT 1 FROM operations WHERE owner=? AND id=?',owner,req.operation)) return;
    const get=check(db,owner,space);
    if(c.kind==='refresh') {
      const link=get(c.connection);
      if(link.status==='revoked') throw new CarryError(403,'box_revoked','Remove this connection before granting new access.');
      return {link,prior:canonical(link)};
    }
    const link=selectedFile(db,mode,owner,space,c.account,c.purpose,c.exportCopies);
    return {link};
  });
  if(!setup) return;
  const {link}=setup;
  try {
    const checkNow=()=>{
      if(authorize(db,token,mode).owner!==owner)missing();
      requireActive(db,owner,space);
      if(setup.prior&&canonical(check(db,owner,space)(link.id))!==setup.prior)stale();
      if(!link.sample&&!selectedPolicy(boxPolicies(owner),link))throw new BoxUnavailable('revoked');
    };
    const source=await provider(db,owner,link);
    checkNow();
    const remote=await source.inspect();
    checkNow();
    const selected=selectionFor(owner,link,remote);
    if(c.kind==='connect'&&c.selection&&c.selection!==selected.proof)
      throw new CarryError(409,'box_changed','The selected file changed. Check its details before importing.');
    if(remote.revision!==link.revision) {
      const bytes=await source.download(remote);
      checkNow();
      checkSize(remote,bytes);
      setup.value=await inspectFile(remote.name,bytes);
    }
    setup.remote=remote;
  } catch(error) {
    if(error instanceof CarryError) throw error;
    const reason=error instanceof BoxUnavailable?error.reason:'unavailable';
    if(!setup.prior) throw new CarryError(409,'box_'+reason,status(reason));
    link.status=reason;
    link.statusText=status(reason);
  }
  return setup;
}

function preview(db:Database,client:Session,link:BoxLink,c:Extract<BoxRequest['command'],{kind:'preview'}>,info:Receipt) {
  const {space,file,revision,folder}=link;
  const {owner}=client;
  if(!folder||!revision||!allowed(link)) missing();
  const source=fileVersion(db,owner,space,file);
  if(source.revision!==revision) stale();
  const row=projectItems(db,owner,space,c.note)[0];
  if(row.deleted||row.note.revision!==c.base) stale();
  const message=[row.note.title,textSummary(row.note.blocks.filter(b=>b.kind==='text'||b.kind==='table'||b.kind==='list'))]
    .filter(Boolean).join('\n\n');
  if(!message.trim()||message.length>2000)
    throw new CarryError(409,'copy_size','Select a saved note with up to 2,000 characters of text, lists and tables for this export.');
  const name=c.name.replace(/\.txt$/i,'')+' · '+randomUUID().slice(0,12)+'.txt';
  const destination=link.label+' · folder '+folder+' · '+name;
  const copy:BoxCopy={connection:link.id,folder,name,label:link.label,sample:link.sample,file,revision,digest:source.digest};
  const effect={kind:'outside' as const,method:'export' as const,destination,recipients:[],message};
  const grant=allowDelivery(db,owner,space,effect,info.at+24*60*60*1000);
  return prepareBoxCopy(db,client,space,info,{source:{note:c.note,revision:c.base},
    summary:link.sample?'Preview sample copy':'Preview Box copy',effect:{...effect,grant}},copy);
}

function previewFile(db:Database,client:Session,link:BoxLink,c:Extract<BoxRequest['command'],{kind:'previewFile'}>,info:Receipt) {
  const {space,file,revision,folder}=link;
  const {owner}=client;
  if(!folder||!revision||!allowed(link)||(!link.sample&&client.identity!=='workos')) missing();
  const item=reviewedExport(db,owner,space,c.transfer);
  if(!item||item.proof!==c.proof) stale();
  if(!item.anchor) throw new CarryError(409,'export_note','Choose a project with a saved note to review a separate Box copy.');
  const original=fileVersion(db,owner,space,file);
  if(original.revision!==revision) stale();
  const row=projectItems(db,owner,space,item.anchor)[0];
  if(row.deleted) stale();
  const ext=item.kind==='pdf'?'.pdf':'.zip';
  const name=item.name.slice(0,-ext.length)+' · '+item.id.slice(0,12)+ext;
  const destination=link.label+' · folder '+folder+' · '+name;
  const r=item.report,o=item.options;
  const description=[o.note?'Selected note'+(o.revision?' · revision '+o.revision:''):'Selected project',
    item.kind==='pdf'?'Submission PDF':'Editable ZIP',item.bytes+' bytes',
    'Notes '+r.notes+' · revisions '+r.versions+' · files '+r.files+' · sheets '+r.pages+' · citations '+r.citations,
    'Omissions '+r.omissions.reduce((sum,v)=>sum+v.count,0),
    'Options enabled — '+([o.annotations&&'annotations',o.history&&'history',o.audio&&'recordings',
      o.transcripts&&'transcripts',o.privateNotes&&'private notes'].filter(Boolean).join(', ')||'none'),
    item.kind==='editable'?'Original files can contain personal information.':'',
    'Transfer '+item.id.slice(0,12)+' · SHA-256 '+item.digest].filter(Boolean).join('\n');
  const portable={id:item.id,kind:item.kind,digest:item.digest,bytes:item.bytes,expires:item.expires};
  const copy:BoxCopy={connection:link.id,folder,name,label:link.label,sample:link.sample,file,revision,digest:original.digest,portable};
  const effect={kind:'outside' as const,method:'export' as const,destination,recipients:[],message:description};
  const grant=allowDelivery(db,owner,space,effect,item.expires);
  return prepareBoxCopy(db,client,space,info,{source:{note:row.note.id,revision:row.note.revision},
    summary:link.sample?'Review sample file copy':'Review separate Box file',effect:{...effect,grant}},copy);
}

// Both an explicit refresh and an approved background revision use this
// commit. Recheck the entire link before changing the head or export rights.
export function applyBoxReading(db:Database,client:Pick<Session,'owner'|'label'|'device'>,space:string,
  c:Extract<BoxRequest['command'],{kind:'connect'|'refresh'}>,info:Receipt,seq:number,prepared?:BoxPreparation) {
  const {owner,label}=client;
  const get=check(db,owner,space);
  let event:string;
  if(!prepared||prepared.link.space!==space) stale();
  const {remote,prior}=prepared;
  const link=prepared.link;
  if(remote&&remote.item!==link.item)stale();
  if(c.kind==='refresh') {
    if(prior!==canonical(get(c.connection))||link.id!==c.connection) stale();
  } else {
    if(prior||c.account!==link.account||c.purpose!==link.purpose||c.exportCopies!==!!link.folder) stale();
    unique(db,owner,link);
  }
  if(remote) {
    if(!link.sample&&!selectedPolicy(boxPolicies(owner),link)) stale();
    const previous=link.revision;
    const renamed=!!previous&&link.name!==remote.name;
    const moved=!!previous&&link.parent!==remote.parent;
    link.status=moved?'moved':renamed?'renamed':'active';
    link.statusText=[...(moved?['Moved to folder '+remote.parent+'.']:[]),...(renamed?['Renamed to '+remote.name+'.']:[]),
      !previous?'Imported revision '+remote.revision+'.':
      previous===remote.revision?'Revision '+previous+' is unchanged.':'Updated from revision '+previous+' to '+remote.revision+'.'].join(' ');
    access(db,owner,link);
    if(previous!==remote.revision) {
      if(!prepared.value) stale();
      const kept=db.one<{meta:string}>('SELECT meta FROM source_versions WHERE owner=? AND file=? AND revision=?',owner,link.file,remote.revision);
      if(kept) {
        if(JSON.parse(kept.meta).digest!==prepared.value.digest) stale();
        db.run('UPDATE source_files SET revision=?,sequence=? WHERE owner=? AND id=?',remote.revision,seq,owner,link.file);
      } else saveOriginal(db,{owner,space,file:link.file},prepared.value,seq,info.at,{
        provider:link.sample?'box-sample':'box',item:link.item,connection:link.id,revision:remote.revision,
      });
    }
    if(previous&&(previous!==remote.revision||moved||renamed))
      updateBoxAuthority(db,client,space,link.id,'The Box source changed. Prepare a fresh preview.');
    link.name=remote.name;
    link.parent=remote.parent;
    link.revision=remote.revision;
    event=(link.sample?'Sample · ':'Box · ')+link.statusText;
  } else {
    updateBoxAuthority(db,client,space,link.id,link.statusText);
    event=(link.sample?'Sample access · ':'Box access · ')+link.status;
  }
  link.checkedAt=info.at;
  access(db,owner,link);
  put(db,owner,link);
  const receipt:Receipt={...info,space,connection:link.id,file:link.file,fileRevision:link.revision};
  logActivity(db,owner,space,receipt,label,event);
  return receipt;
}

export function applyBox(db:Database,client:Session,req:BoxRequest,info:Receipt,seq:number,prepared?:BoxPreparation) {
  const {owner,label}=client;
  const {space,command:c}=req;
  let event:string;
  if(c.kind==='connect'||c.kind==='refresh')return applyBoxReading(db,client,space,c,info,seq,prepared);
  const link=check(db,owner,space)(c.connection);
  if(c.kind==='previewFile') return previewFile(db,client,link,c,info);
  if(c.kind==='preview') return preview(db,client,link,c,info);
  if(c.kind==='disconnect') {
    link.status='disconnected';
    link.statusText='Connection removed.';
    access(db,owner,link);
    updateBoxAuthority(db,client,space,link.id,'Connection removed. No further transfers are allowed.');
    event=link.sample?'Removed a sample connection':'Removed a Box connection';
  } else {
    if(!link.sample||link.status==='revoked') missing();
    link.scenario=c.scenario;
    event='Changed the simulated Box source';
  }
  put(db,owner,link);
  const receipt:Receipt={...info,space,connection:link.id,file:link.file,fileRevision:link.revision};
  logActivity(db,owner,space,receipt,label,event);
  return receipt;
}

// A new file is created only after an independent preview and approval.
// A lost response, server restart or second device always takes the lookup path.
export async function transferBox(db:Database,mode:Identity,token:string,req:BoxTransfer,provider:BoxProvider=boxProvider) {
  const {space,decision,owner}=req;
  const authorized=()=>{
    const client=authorize(db,token,mode);
    if(client.owner!==owner) missing();
    const value=boxDecision(db,owner,decision,space);
    const link=check(db,owner,space)(value.copy.connection);
    if(!allowed(link)||link.folder!==value.copy.folder||link.sample!==value.copy.sample||
      (!link.sample&&mode!=='workos')) missing();
    return {...value,link};
  };
  const initial=authorized();
  const {link,copy}=initial;
  const text=Buffer.from(initial.text);
  const key=canonical(link);
  async function verify(adapter:Awaited<ReturnType<BoxProvider>>,created?:string) {
    const result=await adapter.lookup(copy.name);
    if(!result||created&&result.item!==created) return {state:'unknown' as const};
    // An accepted upload may be reconciled after its temporary local copy
    // has expired. Compare the response against the approved file identity.
    if(copy.portable?result.bytes.length!==copy.portable.bytes||sha(result.bytes)!==copy.portable.digest:
        !text.equals(result.bytes)) return {state:'unknown' as const};
    return {state:'confirmed' as const,reference:result.item,copy:{item:result.item,revision:result.revision}};
  }
  await deliver(db,owner,decision,{
    async lookup(){
      authorized();
      return verify(await provider(db,owner,link));
    },
    async perform(attempt,_effect,note){
      let adapter:Awaited<ReturnType<BoxProvider>>,bytes:Buffer;
      try {
        adapter=await provider(db,owner,link);
        const remote=await adapter.inspect();
        if(remote.item!==link.item||remote.revision!==copy.revision||remote.name!==link.name||remote.parent!==link.parent||
            await adapter.lookup(copy.name)) return {state:'refused'};
        const now=authorized();
        const head=fileVersion(db,owner,space,link.file);
        if(canonical(now.link)!==key||!stillApproved(db,owner,decision,attempt.key)||
           copy.file!==head.file||copy.digest!==head.digest||copy.revision!==head.revision||
           note.id!==initial.item.proposal.source.note) return {state:'refused'};
        bytes=copy.portable?copyBytes(db,owner,space,copy.portable):text;
      } catch {return {state:'refused'};}
      const id=await adapter.create(copy.name,bytes,()=>canonical(authorized().link)===key&&
        (link.sample||!!selectedPolicy(boxPolicies(owner),link))&&stillApproved(db,owner,decision,attempt.key));
      if(!id) return {state:'unknown'};
      return verify(adapter,id);
    },
  });
}


// Independent read-only verification. No transition can make a completed
// delivery eligible to run again, even when the remote copy is now missing.
export async function checkDeliveredCopy(db:Database,mode:Identity,token:string,req:BoxVerification,
  provider:BoxProvider=boxProvider):Promise<BoxCheck> {
  const {owner,space,decision}=req;
  const observe=()=>db.atomic(()=>{
    const client=authorize(db,token,mode);
    if(client.owner!==owner||!['iPhone','iPad'].includes(client.label))missing();
    const {item,copy,text}=boxDecision(db,owner,decision,space);
    if(item.state!=='completed'||!copy.item||!copy.resultRevision)missing();
    const link=check(db,owner,space)(copy.connection);
    if(!allowed(link)||link.folder!==copy.folder||link.sample!==copy.sample||link.file!==copy.file||
        link.item===copy.item||projectItems(db,owner,space,item.proposal.source.note)[0].deleted) missing();
    const policy=link.sample?boxOptions(owner).find(o=>o.sample&&o.account===link.account&&o.item===link.item&&o.folder===link.folder)
      :client.identity==='workos'?selectedPolicy(boxPolicies(owner),link):undefined;
    if(!policy)missing();
    const stored=fileVersion(db,owner,space,link.file,copy.revision);
    if(stored.digest!==copy.digest)stale();
    return {link,copy,stored,text,item:copy.item,revision:copy.resultRevision,
      binding:canonical([policy,link,copy,item.version,sha(Buffer.from(text))])};
  });
  const current=observe(),{link,copy,stored,item,revision}=current;
  const ensure=()=>{if(observe().binding!==current.binding)stale()};
  const expected=copy.portable??{bytes:Buffer.byteLength(current.text),digest:sha(Buffer.from(current.text))};
  const mismatch=new Error('Different copy');
  const checkIdentity=(remote:RemoteItem)=>{
    ensure();
    if(remote.item!==item||remote.revision!==revision||remote.size!==expected.bytes||
        remote.parent!==copy.folder||remote.name!==copy.name)throw mismatch;
  };
  try {
    const adapter=await provider(db,owner,link);
    ensure();
    const source=await adapter.inspect();
    ensure();
    let original:BoxCheck['original']='changed';
    if(source.item===link.item&&source.revision===copy.revision&&source.size===stored.bytes) {
      const bytes=await adapter.download(source);
      ensure();
      if(bytes.length===stored.bytes&&sha(bytes)===copy.digest)original='same';
    }
    let state:BoxCheck['copy']='changed';
    try {
      const remote=await adapter.lookup(copy.name,checkIdentity);
      if(!remote)state='missing';
      else if(remote.item===item&&remote.revision===revision&&remote.bytes.length===expected.bytes&&
          sha(remote.bytes)===expected.digest)state='same';
    } catch(error){if(error!==mismatch)throw error}
    ensure();
    return {decision,space,item,revision,sample:copy.sample,checkedAt:Date.now(),original,copy:state};
  } catch(error) {
    if(error instanceof CarryError)throw error;
    const reason=error instanceof BoxUnavailable?error.reason:'unavailable';
    throw new CarryError(409,'box_'+reason,'Could not verify both files. Check Box access and try again. No file was written.');
  }
}
