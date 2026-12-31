import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Note, Receipt } from './contract.ts';
import type { Session } from './identity.ts';
import { digest } from './identity.ts';
import type { Claim, EvidenceRef, EvidenceRequest, Reading } from './evidence.ts';
import { readPosition } from './evidence.ts';
import { canonical, isAnnotation, isText, replaceText, trackPassages, type Annotation } from './document.ts';
import { project, projectItems, requireActive } from './library-store.ts';
import { evidencePending, finishEvidence, raiseEvidence } from './decision-store.ts';
import { sourceHead } from './source-store.ts';
import { CarryError, missing, stale } from './problem.ts';
import type { SourceDetails, SourceMeta } from './sources.ts';

// Only positions and comparison fingerprints are durable. Excerpts are
// reconstructed from the permitted source version for the current response.
type Stored=Claim & {fingerprint:string;accepted?:string};
type Row={detail:string};
type Selection={details:SourceDetails;meta:SourceMeta};
function getFile(db:Database,owner:string,space:string,file:string,revision:string):Selection|undefined {
  const row=db.one<{meta:string;details:string}>(`SELECT v.meta,v.details FROM source_versions v JOIN source_files f
    ON v.owner=f.owner AND v.file=f.id WHERE v.owner=? AND f.space=? AND f.access='active' AND v.file=? AND v.revision=?`,
    owner,space,file,revision);
  if(row) return {meta:JSON.parse(row.meta),details:JSON.parse(row.details)};
}
function put(db:Database,owner:string,c:Stored) {
  db.run(`INSERT INTO evidence_claims VALUES(?,?,?,?,?,?) ON CONFLICT(owner,note,claim)
    DO UPDATE SET space=excluded.space,file=excluded.file,detail=excluded.detail`,
    owner,c.space,c.note,c.claim,c.source.file,JSON.stringify(c));
}
function requireLink(c:EvidenceRef,old:Selection|undefined) {
  if(!old) throw new CarryError(409,'source_missing','The cited revision is unavailable. Choose another source or remove the citation.');
  const original=readPosition(old.details,c.position);
  if(!original.found) throw new CarryError(409,'source_position',original.reason+' Check the cited version.');
  if(original.reading.value.length>16000||!original.reading.value.trim())
    throw new CarryError(400,'source_range','Choose a nonempty excerpt of at most 16,000 characters.');
}
function readClaims(db:Database,owner:string,note:string) {
  return db.all<Row>('SELECT detail FROM evidence_claims WHERE owner=? AND note=?',owner,note)
    .map(row=>JSON.parse(row.detail) as Stored);
}
function compare(a:Reading,b:Reading) {
  if(a.unit!==b.unit) return {state:'uncertain' as const,reason:'The units changed. Check the measurement before using this value.'};
  if(a.value!==b.value) return {state:'changed' as const,reason:'The linked content changed. Your text is unchanged.'};
  return {state:'valid' as const,reason:'The linked value still agrees with its cited version.'};
}
function assess(ann:Annotation,ref:EvidenceRef,old?:Selection,current?:Selection) {
  if(!old||!current) return {state:'unavailable' as const,reason:'The source or its saved revision is no longer available.'};
  if(ann.detached) return {state:'detached' as const,reason:'The cited wording was edited. Select a new passage in the note.'};
  const a=readPosition(old.details,ref.position),b=readPosition(current.details,ref.position);
  if(!a.found) return {state:'uncertain' as const,reason:a.reason};
  if(!b.found) return {state:'uncertain' as const,reason:b.reason};
  return {...compare(a.reading,b.reading),value:b.reading.value,unit:b.reading.unit};
}
function closePrevious(db:Database,client:Session,prior:Stored,at:number,reason:string) {
  if(prior.decision&&evidencePending(db,client.owner,prior.decision)) {
    const info:Receipt={device:client.device,at,operation:randomUUID(),action:'evidence'};
    finishEvidence(db,client,prior.decision,info,'Closed earlier evidence warning',reason);
  }
}

export function indexClaims(db:Database,client:Session,note:Note,at:number) {
  const {owner}=client;
  const existing=new Map(readClaims(db,owner,note.id).map(c=>[c.claim,c]));
  const linked=note.blocks.filter(isAnnotation).filter(b=>b.evidence);
  if(!linked.length&&!existing.size) return;
  if(linked.length>100) throw new CarryError(400,'citation_limit','Use up to 100 linked claims in one note.');
  const files=new Map<string,Selection|undefined>();
  const read=(file:string,revision:string)=>{
    const id=file+'@'+revision;
    if(!files.has(id)) files.set(id,getFile(db,owner,note.space,file,revision));
    return files.get(id);
  };
  for(const ann of linked) {
    if(ann.style!=='citation') throw new CarryError(400,'citation','Attach a source only to a citation.');
    const ref=ann.evidence!;
    const prior=existing.get(ann.id);
    existing.delete(ann.id);
    const head=sourceHead(db,owner,ref.file);
    const unchanged=prior&&prior.space===note.space&&canonical(prior.source)===canonical(ref);
    if(!head||head.space!==note.space) missing();
    const original=read(ref.file,ref.revision);
    if(!unchanged) requireLink(ref,original);
    const current=read(ref.file,head.revision);
    const evaluation=assess(ann,ref,original,current);
    const fingerprint=digest(canonical({excerpt:ann.excerpt,position:ref.position,source:ref.file,revision:ref.revision,...evaluation}));
    const same=unchanged&&prior.fingerprint===fingerprint;
    const kept=same&&prior.accepted===fingerprint;
    const claim:Stored={
      claim:ann.id,space:note.space,note:note.id,block:ann.block,source:ref,
      savedAt:unchanged?prior.savedAt:at,documentRevision:unchanged?prior.documentRevision:note.revision,
      savedBy:unchanged?prior.savedBy:note.updatedBy,
      // Rereading the same source for an unrelated paragraph edit is not
      // a new source check. Keep the comparison stable for incremental sync.
      atSave:unchanged?prior.atSave:head.revision,
      checkedAt:same&&prior.current===current?.meta.revision?prior.checkedAt:at,current:current?.meta.revision,
      state:kept?'kept':evaluation.state,reason:kept?prior.reason:evaluation.reason,fingerprint,
      ...(kept&&{accepted:fingerprint}),
    };
    if(prior&&!same) closePrevious(db,client,prior,at,evaluation.state==='valid'?
      'The current source agrees with the citation.':'The citation or source changed. The latest check supersedes this warning.');
    if(!kept&&evaluation.state!=='valid') {
      if(same&&prior.decision&&evidencePending(db,owner,prior.decision)) claim.decision=prior.decision;
      else claim.decision=raiseEvidence(db,client,claim,note.revision,{
        claim:ann.id,file:ref.file,seen:ref.revision,current:current?.meta.revision,
      });
    }
    put(db,owner,claim);
  }
  for(const prior of existing.values()) {
    closePrevious(db,client,prior,at,'The citation was removed from the note.');
    db.run('DELETE FROM evidence_claims WHERE owner=? AND note=? AND claim=?',owner,note.id,prior.claim);
  }
}

export function recheckFile(db:Database,client:Session,space:string,file:string,at:number) {
  const rows=db.all<{note:string}>(`SELECT DISTINCT c.note FROM evidence_claims c JOIN notes n
    ON c.owner=n.owner AND c.note=n.id WHERE c.owner=? AND c.space=? AND c.file=? AND n.deleted=0`,client.owner,space,file);
  for(const row of rows) indexClaims(db,client,projectItems(db,client.owner,space,row.note)[0].note,at);
}

export function claims(db:Database,owner:string) {
  const rows=db.all<Row>(`SELECT c.detail FROM evidence_claims c JOIN notes n
    ON c.owner=n.owner AND c.note=n.id AND c.space=n.space
    LEFT JOIN project_settings p ON p.owner=c.owner AND p.space=c.space
    WHERE c.owner=? AND n.deleted=0 AND coalesce(p.state,'active')='active'`,owner);
  const tasks=new Map<string,Map<string,string>>();
  const files=new Map<string,Selection|undefined>();
  function read(c:Claim,revision:string) {
    const id=c.source.file+'@'+revision;
    if(!files.has(id)) files.set(id,getFile(db,owner,c.space,c.source.file,revision));
    return files.get(id);
  }
  return rows.map(row=>{
    const {fingerprint,accepted,...view}=JSON.parse(row.detail) as Stored;
    if(!tasks.has(view.space)) tasks.set(view.space,new Map(project(db,owner,view.space).details.tasks
      .filter(t=>t.note).map(t=>[t.note!,t.id])));
    view.task=tasks.get(view.space)?.get(view.note);
    const old=read(view,view.source.revision);
    const current=view.current&&read(view,view.current);
    if(old&&current) {
      const before=readPosition(old.details,view.source.position),after=readPosition(current.details,view.source.position);
      view.fileName=old.meta.name;
      view.beforeDigest=old.meta.digest;view.afterDigest=current.meta.digest;
      if(before.found) view.before=before.reading;
      if(after.found) view.after=after.reading;
    }
    return view;
  });
}

export function resolveClaim(db:Database,client:Session,input:EvidenceRequest,info:Receipt,commit:(note:Note,base:number)=>Receipt) {
  const {owner,space,command:c}=input;
  requireActive(db,owner,space);
  const row=projectItems(db,owner,space,c.note)[0];
  if(row.deleted||row.note.revision!==c.base) stale();
  const note=row.note;
  const claim=readClaims(db,owner,note.id).find(item=>item.claim===c.claim&&item.space===space);
  const annotation=note.blocks.find(b=>b.id===c.claim);
  if(!claim||!annotation||!isAnnotation(annotation)||claim.decision!==c.decision) stale();
  const head=sourceHead(db,owner,claim.source.file);
  if(c.comparedRevision!==undefined&&(c.comparedRevision!==claim.current||head?.space!==space||
    head?.access!=='active'||head.revision!==c.comparedRevision))stale();
  const finish=(title:string,reason:string,revision?:number)=>finishEvidence(db,client,c.decision,
    {...info,note:c.note,revision},title,reason,c.version);
  if(c.kind==='keep') {
    const receipt=finish('Kept wording with explanation',c.reason);
    delete claim.decision;
    claim.state='kept';claim.reason=c.reason;claim.accepted=claim.fingerprint;
    put(db,owner,claim);
    return receipt;
  }
  let blocks=note.blocks.filter(b=>b.id!==c.claim);
  if(c.kind!=='remove') {
    const ref=c.evidence;
    const head=sourceHead(db,owner,ref.file);
    if(!head||head.access!=='active'||head.space!==space||head.revision!==ref.revision) stale();
    requireLink(ref,getFile(db,owner,space,ref.file,ref.revision));
    const paragraph=blocks.find(b=>b.id===annotation.block);
    if(!paragraph||!isText(paragraph)||annotation.detached||
      paragraph.text.slice(annotation.start,annotation.end)!==annotation.excerpt) stale();
    const text=c.kind==='edit'?c.text:annotation.excerpt;
    const value=paragraph.text.slice(0,annotation.start)+text+paragraph.text.slice(annotation.end);
    blocks=trackPassages(note.blocks,blocks.map(b=>b===paragraph?replaceText(paragraph,value):b));
    const next={...annotation,excerpt:text,end:annotation.start+text.length,evidence:ref,revision:note.revision+1};
    blocks.splice(note.blocks.indexOf(annotation),0,next);
  }
  const title=c.kind==='remove'?'Removed citation':c.kind==='edit'?'Edited and re-cited passage':'Reattached source';
  const explanation=c.kind==='remove'?'The text is unchanged.':title+' · Source revision '+c.evidence.revision;
  const receipt=finish(title,explanation,note.revision+1);
  db.run('DELETE FROM evidence_claims WHERE owner=? AND note=? AND claim=?',owner,note.id,c.claim);
  commit({...note,blocks},note.revision);
  return receipt;
}
