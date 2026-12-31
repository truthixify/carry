import {toolList,changeTool} from './tool-store.ts';
import {paperList,changePaper} from './paper-store.ts';
import {officeAction,sweepOffice} from './office-store.ts';
import {practiceList,cleanPractice,changePractice} from './practice-store.ts';
import {lectureList,cleanLectures,changeLecture} from './lecture-store.ts';
import {memoryCatalog,cleanMemory} from './memory-store.ts';
import {voiceCatalog,cleanVoice} from './voice-store.ts';
import {catalogTag,incremental,limited,offsetFor,type SyncHint} from './apple-sync.ts';
import {acceptUpload,type UploadLock} from './upload-store.ts';
import {filePart,recordPack,packStatus} from './offline-store.ts';
import { applyImport,cleanupTransfers } from './transfer-store.ts';
import { checkDeadline,changePreparation,reconcilePreparations,scheduleView,type ReviewProof } from './preparation-store.ts';
import { searchWorkspace } from './workspace-search.ts';
import { passage } from './passages.ts';
import { mark,checkpoints,resume } from './navigation-store.ts';
import { captureList,clipView,clipMutation } from './capture-store.ts';
import { checkContributor, collaborate } from './share-store.ts';
import { listAccess, planShare, restrictAccess, sharedRoom } from './share-scope.ts';
import { moveThreads } from './feedback.ts';
import { randomUUID } from 'node:crypto';
import { setAlerts,alertBox } from './alert-store.ts';
import { registerPush } from './apple-registration.ts';
import { reconcileInbox } from './alert-inbox.ts';
import { changeFocus,focusList,reconcileFocus } from './focus-store.ts';
import { calendarItems,changeCalendar } from './calendar-store.ts';
import { note as schema, type InkPage, type Account, type Delta, type Device, type Mutation, type Note, type Receipt,
  type Reply, type Request, type Review, type Write } from './contract.ts';
import type { Database } from './database.ts';
import { authorize, digest, revoke, type Identity, type Session } from './identity.ts';
import { cancelCount, queueCount, reconcileCounts, workerSummary } from './text-checks.ts';
import { CarryError, missing, stale } from './problem.ts';
import { guardRetired, library, logActivity, projectReviews, requireActive, trashItem } from './library-store.ts';
import { decide, decisionList, importedSuggestion, reconcileDecisions, stopDecisions } from './decision-store.ts';
import { organize } from './organization.ts';
import { canonical, isText, keepProtected, mergeBlocks, replaceText, trackPassages, validateDocument, verifyPassages } from './document.ts';
import type { Prepared } from './inspect.ts';
import { fileBlock } from './sources.ts';
import { claims, indexClaims, recheckFile, resolveClaim } from './evidence-store.ts';
import { applyBox, boxList, reconcileBoxAccess, type BoxPreparation } from './box-store.ts';
import { boxOptions } from './box-adapter.ts';
import { fileVersion, findFiles, sourceList, sourceView, storeImport, validateLinks } from './source-store.ts';
import { exportProject, inventory, verified } from './project-transfer.ts';

type RecordRow = {content: string};
type Active = Exclude<Request, {action:'inspectBox'|'verifyBoxCopy'|'memory'|'voice'|'watchChanges'|'uploadClip'|'account'|'support'|'serviceStatus'|'portable'|'options'|'signIn'|'register'|'recover'|'exchange'}>;
export type Result = {reply: Reply; signedOut?: boolean; revokeSessions?: string[]};

// A save contains only sheets the writer actually touched. Absence never
// deletes a page. A removal is an editable, recoverable page with a tombstone.
function patchPages(base: InkPage[] = [], updates: InkPage[] = []) {
  const next = new Map(base.map(page=>[page.id,page]));
  for (const page of updates) next.set(page.id,page);
  const sorted = [...next.values()].sort((a,b)=>a.rank-b.rank || a.id.localeCompare(b.id));
  return sorted.length ? {pages:sorted} : {};
}
function overlaps(before: Note, current: Note, updates: InkPage[] = []) {
  return updates.some(page=>{
    const original = before.pages?.find(p=>p.id===page.id);
    const latest = current.pages?.find(p=>p.id===page.id);
    return canonical(original)!==canonical(latest) && canonical(latest)!==canonical(page);
  });
}

function head(db: Database, owner: string) {
  const row = db.one<{generation:string;sequence:number}>(
    'SELECT generation,sequence FROM owners WHERE id=?', owner)!;
  return { ...row, cursor: row.generation + '.' + row.sequence };
}
function entries(db: Database, client: Session, after = -1): Delta {
  const {owner}=client;
  const projects=library(db,owner,after);
  if(client.label!=='Web'){
    if(db.mergeHistory)projects.library.mergeHistory=true;
    const profile=db.one<{version:number;detail:string}>('SELECT version,detail FROM profiles WHERE owner=?',owner);
    if(profile)projects.library.profile={version:profile.version,values:JSON.parse(profile.detail)};
    const tools=toolList(db,owner);
    if(tools.length)projects.library.tools=tools;
    const paper=paperList(db,owner);
    if(paper.pages.length||paper.scans.length)projects.library.paper=paper;
    const cards=practiceList(db,owner);
    if(cards.length)projects.library.practice=cards;
    const lectures=lectureList(db,owner);
    if(lectures.length)projects.library.lectures=lectures;
    Object.assign(projects.library,voiceCatalog(db,client));
    if(db.one('SELECT 1 FROM memory_policy WHERE owner=?',owner)||process.env.CARRY_MEMORY_BINDINGS)
      projects.library.memory=memoryCatalog(db,client);
  }
  const notes = db.all<RecordRow>(`SELECT v.content FROM notes n JOIN versions v ON
    v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
    WHERE n.owner=? AND n.deleted=0 AND n.sequence>? ORDER BY n.sequence DESC`,owner,after)
    .map(row => JSON.parse(row.content) as Note);
  const removed = db.all<{id:string}>(`SELECT id FROM notes WHERE owner=? AND deleted!=0 AND sequence>?
    UNION SELECT id FROM retired WHERE owner=? AND kind='note' AND sequence>?`,owner,after,owner,after).map(row=>row.id);
  const schedule=scheduleView(db,owner,new Set(projects.spaces.map(s=>s.id)));
  if(schedule) projects.library.schedule=schedule;
  const places=checkpoints(db,owner);
  if(places.length) projects.library.checkpoints=places;
  reconcileInbox(db,owner);
  const alerts=alertBox(db,owner,client.device);
  if(alerts)projects.library.alerts=alerts;
  const packs=packStatus(db,owner,new Set(projects.spaces.map(s=>s.id)));
  if(packs.length)projects.library.packs=packs;
  const agenda=calendarItems(db,owner);
  if(agenda.length) {
    projects.library.calendar=agenda;
    const sessions=focusList(db,owner);
    if(sessions.length)projects.library.focus=sessions;
  }
  const captures=captureList(db,owner);
  if(captures.length) projects.library.captures=captures;
  const invites=db.one<{count:number}>("SELECT count(*) count FROM project_shares WHERE recipient=? AND state='invited' AND expires>?",owner,Date.now())!;
  if(invites.count) projects.library.pendingInvitations=invites.count;
  const evidence=claims(db,owner);
  if(evidence.length) projects.library.claims=evidence;
  const links=boxList(db,owner,new Set(projects.spaces.map(s=>s.id)));
  if(links.length) projects.library.box=links;
  if(links.some(link=>link.folder))projects.library.boxVerification=true;
  projects.library.boxOptions=boxOptions(owner).filter(o=>o.sample||client.identity==='workos');
  if(projects.library.boxOptions.length)projects.library.boxInspection=true;
  const files=sourceList(db,owner);
  if(files.length) projects.library.files=files;
  const decisions=decisionList(db,owner,new Set(projects.spaces.map(s=>s.id)));
  if(decisions.length) {
    projects.library.decisions=decisions;
    const index=new Map(decisions.flatMap(d=>d.history.map(event=>[event.id,d.id] as const)));
    for(const entry of projects.library.activity) {
      const id=index.get(entry.id);
      if(id) entry.decision=id;
    }
  }
  const reviews=projectReviews(db,owner).filter(r=>projects.spaces.some(s=>s.id===r.write.space));
  const devices = db.all<Device>('SELECT id,label,seen FROM devices WHERE owner=? AND expires>? ORDER BY seen DESC',owner,Date.now());
  const worker=workerSummary(db,owner);
  return {cursor: head(db,owner).cursor, ...projects, notes, removed, reviews, devices, worker};
}
function allowedUntil(db:Database,client:Session) {
  const expires=db.one<{expires:number}>('SELECT expires FROM devices WHERE owner=? AND id=?',client.owner,client.device)?.expires;
  if(!expires) missing();
  return Math.min(expires,Date.now()+86400000);
}
function pull(db:Database,client:Session,hint:SyncHint,offset:number|undefined):Reply {
  if(offset===undefined)return {data:snapshot(db,client)};
  return {sync:incremental(client,hint,entries(db,client,offset),allowedUntil(db,client))};
}
function snapshot(db: Database, client: Session): Account {
  const {owner, device, name, identity} = client;
  const {cursor,spaces,notes,reviews,devices,worker,library} = entries(db,client);
  const offlineUntil=allowedUntil(db,client);
  const syncTag=catalogTag(client,{spaces,worker,reviews,library});
  return {version:1, owner, device, name, identity, cursor, spaces, notes, reviews, devices, worker, library,offlineUntil,syncTag};
}
function lookup(db: Database, owner: string, id: string, revision?: number): Note | undefined {
  const row = revision === undefined ?
    db.one<RecordRow>(`SELECT content FROM versions v JOIN notes n ON
      n.owner=v.owner AND n.id=v.note AND n.revision=v.revision WHERE v.owner=? AND v.note=? AND n.deleted=0`,
      owner,id) :
    db.one<RecordRow>('SELECT content FROM versions WHERE owner=? AND note=? AND revision=?',owner,id,revision);
  return row ? JSON.parse(row.content) : undefined;
}

// The three editors preview the same combination. Resolution rechecks the
// current revision so a change during review cannot overwrite another edit.
function comparison(db:Database,owner:string,write:Write,current:Note) {
  const original=lookup(db,owner,write.note,write.base);
  if(!original||!write.blocks||current.space!==write.space) stale();
  const proposed=verifyPassages(original,write.blocks,current.revision+1,r=>lookup(db,owner,write.note,r));
  const blocks=mergeBlocks(original.blocks,current.blocks,proposed,true);
  if(!blocks) stale();
  return {revision:current.revision,blocks,title:write.title===original.title?current.title:write.title};
}

function apply(db: Database, client: Session, change: Mutation, seq: number, prepared?:Prepared|BoxPreparation|ReviewProof): Receipt {
  const {owner,device,label} = client;
  const {operation,action} = change;
  const at = Date.now();
  const info = {operation,action,device,at};
  function addSpace(id: string, title: string) {
    guardRetired(db,owner,'space',id);
    if (db.one('SELECT id FROM spaces WHERE owner=? AND id=?',owner,id)) stale();
    db.run('INSERT INTO spaces VALUES(?,?,?,?)',owner,id,title,seq);
  }
  function commit(n: Pick<Note,'id'|'space'|'title'|'blocks'|'pages'>, base: number): Receipt {
    requireActive(db,owner,n.space);
    guardRetired(db,owner,'note',n.id);
    const revision = base + 1;
    validateDocument(n.blocks,n.pages);
    validateLinks(db,owner,n,base);
    const candidate = schema.safeParse({
      id:n.id, space:n.space, title:n.title, blocks:n.blocks, pages:n.pages, revision, device, updatedAt:at, updatedBy:label,
      ...(change.action==='revise'?{commands:[change.command],fromRevision:change.revision}:
        change.action==='save'&&change.commands?{commands:change.commands}:{}),
    });
    if (!candidate.success || new Set(n.blocks.map(b => b.id)).size !== n.blocks.length)
      throw new CarryError(400,'note_invalid','Review the note and its blocks before saving.');
    if (base === 0) {
      if (db.one('SELECT id FROM notes WHERE owner=? AND id=?',owner,n.id)) stale();
      db.run('INSERT INTO notes(owner,id,space,revision,sequence) VALUES(?,?,?,?,?)',owner,n.id,n.space,revision,seq);
    } else {
      const changed = db.run('UPDATE notes SET revision=?, sequence=?, space=? WHERE owner=? AND id=? AND revision=? AND deleted=0',
        revision,seq,n.space,owner,n.id,base);
      if (!changed.changes) stale();
    }
    db.run('INSERT INTO versions VALUES(?,?,?,?)',owner,n.id,revision,JSON.stringify(candidate.data));
    moveThreads(db,owner,base?lookup(db,owner,n.id,base):undefined,candidate.data,at);
    indexClaims(db,client,candidate.data,at);
    return {...info,note:n.id,revision};
  }
  function review(write: Write, reason: Review['reason']): Receipt {
    const item: Review = {id:randomUUID(),write,reason,device,author:label,createdAt:at};
    db.run('INSERT INTO reviews VALUES(?,?,?)', owner,item.id,JSON.stringify(item));
    return {...info,note:write.note,review:item.id,source:write.source};
  }
  switch (change.action) {
    case 'importProject':return applyImport(db,change,seq,info,addSpace,commit);
    case 'tool':return changeTool(db,client,change,info);
    case 'paper':return changePaper(db,client,change,seq,info);
    case 'practice':return changePractice(db,client,change,info);
    case 'lecture':return changeLecture(db,client,change,info);
    case 'alerts':return setAlerts(db,client,change,info);
    case 'focus':return changeFocus(db,client,change,info);
    case 'calendar':
      checkDeadline(db,owner,change,prepared&&'reviewed' in prepared?prepared:undefined);
      return changeCalendar(db,client,change,seq,info);
    case 'prepareSession':return changePreparation(db,client,change,info,
      (space,task)=>organize(db,client,{action:'organize',operation,owner,space,cursor:head(db,owner).cursor,
        change:{kind:'task',task}},seq,info,{commit,addSpace}),
      command=>changeCalendar(db,client,{action:'calendar',operation,owner,command},seq,info),
      prepared&&'reviewed' in prepared?prepared:undefined);
    case 'checkpoint':return mark(db,client,change,seq,info);
    case 'clip':return clipMutation(db,client,change,seq,info,commit,prepared&&'input' in prepared?prepared:undefined);
    case 'collaborate':return collaborate(db,client,change,seq,info,(member,write,sequence)=>apply(db,member,write,sequence));
    case 'evidence':return resolveClaim(db,client,change,info,commit);
    case 'box':return applyBox(db,client,change,info,seq,prepared&&'link' in prepared?prepared:undefined);
    case 'importSource':return storeImport(db,change,prepared&&'input' in prepared?prepared:undefined,seq,info);
    case 'attachSource': {
      const n=lookup(db,owner,change.note);
      if(!n||n.space!==change.space) missing();
      if(n.revision!==change.base) stale();
      const source=fileVersion(db,owner,n.space,change.file,change.revision);
      const block=fileBlock(source,change.block,change.page);
      const receipt=commit({...n,blocks:[...n.blocks,block]},n.revision);
      const decision=importedSuggestion(db,client,source,n.id,receipt.revision!,info.at);
      return {...receipt,file:source.file,fileRevision:source.revision,...(decision&&{decision})};
    }
    case 'decision': return decide(db,client,change,seq,info,commit);
    case 'organize': {
      const c=change.change;
      if(c.kind==='trash'||c.kind==='archive'||c.kind==='move'||(c.kind==='file'&&c.private))
        restrictAccess(db,owner,change.space,'note' in c?c.note:undefined);
      return organize(db,client,change,seq,info,{commit,addSpace});
    }
    case 'countText':
      queueCount(db,client,change);
      return {...info,note:change.note,revision:change.base};
    case 'cancelCount':
      cancelCount(db,owner,change.job);
      return info;
    case 'space':
      addSpace(change.space, change.title);
      return info;
    case 'renameSpace': {
      requireActive(db,owner,change.space);
      const result = db.run('UPDATE spaces SET title=?, sequence=? WHERE owner=? AND id=? AND title=?',
        change.title,seq,owner,change.space,change.previous);
      if (!result.changes) stale();
      return info;
    }
    case 'remove': {
      const current=lookup(db,owner,change.note);
      if(!current) missing();
      stopDecisions(db,client,current.space,change.note);
      restrictAccess(db,owner,current.space,change.note);
      trashItem(db,owner,change.note,change.base,seq,at);
      return {...info,note:change.note,revision:change.base};
    }
    case 'revise': {
      const current=lookup(db,owner,change.note),version=lookup(db,owner,change.note,change.revision);
      if(!current||!version) missing();
      if(current.revision!==change.base||version.revision>current.revision) stale();
      if(change.command==='restore') {
        if(change.revision===current.revision) stale();
        return commit({...version,space:current.space},current.revision);
      }
      if(version.device!==device||version.revision<=1)
        throw new CarryError(409,'undo','Choose an edit made on this device. You can compare other versions in history.');
      const before=lookup(db,owner,current.id,version.revision-1);
      if(!before||before.space!==current.space||version.space!==current.space) stale();
      const blocks=mergeBlocks(version.blocks,current.blocks,before.blocks);
      if(!blocks) stale();
      const titleChanged=before.title!==version.title;
      const inkChanged=canonical(before.pages)!==canonical(version.pages);
      if((titleChanged&&current.title!==version.title)||(inkChanged&&canonical(current.pages)!==canonical(version.pages))) stale();
      return commit({...current,blocks,title:titleChanged?before.title:current.title,pages:inkChanged?before.pages:current.pages},current.revision);
    }
    case 'blocks': {
      const current = lookup(db,owner,change.note);
      if (!current) missing();
      if (current.revision !== change.base) stale();
      // Only text blocks are editable by this client version. Other block types are opaque.
      const untouched = current.blocks.filter(b=>b.kind!=='text');
      if (untouched.some(b=>!change.blocks.some(other => canonical(other) === canonical(b))))
        throw new CarryError(409,'unsupported_block','Use a newer client to change this content.');
      return commit({...current,blocks:trackPassages(current.blocks,change.blocks)},current.revision);
    }
    case 'save': {
      const {note,space,block,base,text,title,source} = change;
      if (change.spaceTitle !== undefined && base === 0) addSpace(space,change.spaceTitle);
      requireActive(db,owner,space);
      guardRetired(db,owner,'note',note);
      if(change.blocks && !change.blocks.some(b=>isText(b)&&b.id===block&&b.text===text))
        throw new CarryError(400,'document_invalid','The selected paragraph does not match the saved edit.');
      if (base === 0) {
        const blocks=change.blocks?verifyPassages(undefined,change.blocks,1,()=>undefined):[{id:block,kind:'text',text}];
        return {...commit({id:note,space,title,blocks,...patchPages([],change.pages)},0),source};
      }
      const before = lookup(db,owner,note,base);
      if (!before || before.space !== space) missing();
      const original = before.blocks.find(b => b.id === block && b.kind==='text');
      if (!original&&!change.blocks) missing();
      const current = lookup(db,owner,note);
      if(current && current.space!==space) throw new CarryError(409,'moved','This note moved to another project. Review it there or recover a private copy.');
      const target = current?.blocks.find(b=>b.id===block && b.kind==='text');
      if(change.blocks) {
        keepProtected(before.blocks,change.blocks);
        const proposed=verifyPassages(before,change.blocks,(current?.revision??base)+1,r=>lookup(db,owner,note,r));
        if(!current) return review(change,'removed');
        const blocks=mergeBlocks(before.blocks,current.blocks,proposed);
        const titleChanged=title!==before.title;
        if(!blocks||(titleChanged&&title!==current.title&&current.title!==before.title)||overlaps(before,current,change.pages))
          return review(change,'overlap');
        const merged={...current,blocks,title:titleChanged?title:current.title,...patchPages(current.pages,change.pages)};
        if(canonical(merged)===canonical(current)) return {...info,note,revision:current.revision,source};
        return {...commit(merged,current.revision),source};
      }
      if (!current || !target || !original) return review(change,'removed');
      // A move or an edit to another block does not invalidate this text.
      const titleChanged = title !== before.title;
      if (overlaps(before,current,change.pages) ||
          (target.text !== original.text && target.text !== text && text !== original.text) ||
          (titleChanged && title !== current.title && current.title !== before.title))
        return review(change,'overlap');
      const nextTitle = titleChanged ? title : current.title;
      const nextText = text !== original.text ? text : target.text;
      const blocks = trackPassages(current.blocks,current.blocks.map(b => b.id===block ? replaceText(b,String(nextText)) : b));
      const updatedPages = patchPages(current.pages,change.pages);
      if (nextTitle===current.title && nextText===target.text &&
          (!change.pages?.length || canonical(updatedPages.pages)===canonical(current.pages)))
        return {...info,note,revision:current.revision,source};
      return {...commit({...current, title:nextTitle,blocks,...updatedPages},current.revision),source};
    }
    case 'resolve': {
      const row = db.one<{detail:string}>('SELECT detail FROM reviews WHERE owner=? AND id=?',owner,change.review);
      if (!row) stale();
      const proposal=JSON.parse(row.detail) as Review;
      if(change.choice!=='theirs') checkContributor(db,owner,proposal);
      const {write}=proposal;
      requireActive(db,owner,write.space);
      const current = lookup(db,owner,write.note);
      if ((current?.revision ?? 0) !== change.base) stale();
      if(change.keepOriginals&&(!db.mergeHistory||client.label==='Web'||change.choice!=='combine'||
        proposal.reason!=='overlap'||proposal.member!==undefined||proposal.invitation!==undefined||
        write.owner!==owner||write.blocks||write.pages?.length||current?.space!==write.space))stale();
      let receipt: Receipt;
      if (change.choice==='copy') {
        if (!change.copy) stale();
        const original = lookup(db,owner,write.note,write.base);
        if (!original) missing();
        const pages=new Map<string,string>();
        const copied=patchPages(original.pages,write.pages).pages?.map(page=>{
          const id=randomUUID();pages.set(page.id,id);
          return {...page,id,stamp:randomUUID()};
        });
        const proposal=write.blocks??[replaceText(original.blocks.find(b=>b.id===write.block)!,write.text),
          ...original.blocks.filter(b=>b.id!==write.block)];
        const blocks=trackPassages(original.blocks,proposal).map(b=>{
          if(typeof b.page==='string'&&pages.has(b.page)) return {...b,page:pages.get(b.page)};
          if(b.kind==='annotation') return {...b,revision:1};
          return b;
        });
        receipt = commit({id:change.copy,space:write.space,title:write.title,blocks,
          ...(copied ? {pages:copied} : {})},0);
      } else if (change.choice==='theirs') {
        receipt = {...info,note:write.note,revision:current?.revision};
      } else if(write.blocks) {
        if(!change.document) throw new CarryError(409,'document_review','Open this edit in a version that can compare all sections.');
        if(!current) stale();
        let {blocks,title}=comparison(db,owner,write,current);
        if(change.choice==='combine') {
          if(write.pages?.length||!change.blocks||change.title===undefined) stale();
          keepProtected(blocks,change.blocks);
          blocks=trackPassages(blocks,change.blocks);
          title=change.title;
        }
        receipt=commit({...current,blocks,title,...patchPages(current.pages,write.pages)},current.revision);
      } else {
        if (!current?.blocks.some(b=>b.id===write.block && b.kind==='text')) stale();
        if (change.choice==='combine' && write.pages?.length)
          throw new CarryError(409,'ink_review','Choose one drawing or keep the proposed note as a copy.');
        const value = change.choice === 'mine' ? write : change;
        if (value.text===undefined || value.title===undefined) stale();
        const original = lookup(db,owner,write.note,write.base);
        const unchanged = change.choice==='mine' &&
          original?.blocks.find(b=>b.id===write.block)?.text===write.text;
        const blocks = trackPassages(current.blocks,current.blocks.map(b=>b.id===write.block&&!unchanged ? replaceText(b,value.text!) : b));
        const title = change.choice==='mine' && original?.title===write.title
          ? current.title : value.title;
        receipt = commit({...current,title,blocks,...patchPages(current.pages,write.pages)},current.revision);
      }
      if(change.keepOriginals){
        if(!receipt.revision||receipt.revision!==change.base+1)stale();
        db.run(`INSERT INTO merge_proposals(owner,note,revision,space,block,title,body,author)
          VALUES(?,?,?,?,?,?,?,?)`,owner,write.note,receipt.revision,write.space,write.block,write.title,write.text,proposal.author);
      }
      db.run('DELETE FROM reviews WHERE owner=? AND id=?',owner,change.review);
      return {...receipt,source: change.choice === 'theirs' ? undefined : write.source};
    }
  }
}

function mutate(db: Database, client: Session, change: Mutation,prepared?:Prepared|BoxPreparation|ReviewProof) {
  const {owner,operation} = change;
  const fingerprint = digest(canonical(change));
  const previous = db.one<{fingerprint:string;receipt:string}>(
    'SELECT fingerprint,receipt FROM operations WHERE owner=? AND id=?',owner,operation);
  if (previous) {
    if (fingerprint !== previous.fingerprint)
      throw new CarryError(409,'id_reused','This action already has a different saved result. Reopen the draft.');
    return JSON.parse(previous.receipt) as Receipt;
  }
  if(change.action==='paper'&&change.command.kind==='issue'&&change.command.cursor!==head(db,owner).cursor)stale();
  if(change.action==='organize' && change.cursor!==head(db,owner).cursor) stale();
  if(change.action==='prepareSession'&&(change.command.kind==='reviseTask'||change.command.kind==='linkTask'||change.command.kind==='reviseDeadline')&&
     change.command.cursor!==head(db,owner).cursor)stale();
  const receipt = apply(db,client,change,db.bump(owner),prepared);
  if((change.action==='box'||change.action==='importSource')&&receipt.file)
    recheckFile(db,client,change.space,receipt.file,receipt.at);
  if(change.action==='organize'&&change.change.kind==='restore') {
    const scope=change.change.note;
    const notes=db.all<RecordRow>(`SELECT v.content FROM versions v JOIN notes n ON n.owner=v.owner AND n.id=v.note AND n.revision=v.revision
      WHERE n.owner=? AND n.space=? AND n.deleted=0 AND (? IS NULL OR n.id=?)`,owner,change.space,scope??null,scope??null);
    for(const row of notes) indexClaims(db,client,JSON.parse(row.content),receipt.at);
  }
  if(change.action!=='tool'&&change.action!=='paper'&&change.action!=='practice'&&change.action!=='lecture'&&change.action!=='alerts'&&change.action!=='focus'&&change.action!=='calendar'&&change.action!=='prepareSession'&&change.action!=='checkpoint'&&change.action!=='clip'&&change.action!=='collaborate'&&change.action!=='organize'&&change.action!=='decision'&&change.action!=='box'&&change.action!=='evidence') {
    const space='space' in change?change.space:receipt.space??(receipt.note?
      db.one<{space:string}>('SELECT space FROM notes WHERE owner=? AND id=?',owner,receipt.note)?.space:undefined);
    const labels={
      importProject:'Imported a new project',space:'Created project',renameSpace:'Renamed project',save:receipt.review?'Kept a competing edit for review':
        change.action==='save' && change.base===0?'Created note':'Saved note',
      revise:change.action==='revise'?(change.command==='restore'?'Restored revision ':'Undid edit in revision ')+change.revision:'Edited note',
      resolve:'Resolved an edit',remove:'Moved note to Trash',blocks:'Edited document',
      importSource:change.action==='importSource'&&change.previous?'Added a source revision':'Imported a source file',
      attachSource:'Attached a saved source',countText:'Requested a text count',cancelCount:'Cancelled text count',
    };
    if(space) logActivity(db,owner,space,receipt,client.label,labels[change.action]);
  }
  const stored = JSON.stringify(receipt);
  db.run('INSERT INTO operations VALUES(?,?,?,?)',owner,operation,fingerprint,stored);
  return JSON.parse(stored) as Receipt;
}

export function execute(db: Database, identity: Identity, token: string, req: Active,prepared?:Prepared|BoxPreparation|ReviewProof,upload?:UploadLock,hint?:SyncHint): Result {
  return db.atomic(() => {
    const client = authorize(db,token,identity);
    const {owner} = client;
    if ('owner' in req && req.owner !== owner)
      throw new CarryError(403,'wrong_owner','Return to the account where this draft was created.');
    if(hint && (req.action!=='read' && req.action!=='save'||req.action==='read'&&req.cursor!==hint.cursor))missing();
    const offset=hint&&offsetFor(client,hint,head(db,owner));
    cleanupTransfers(db);
    cleanVoice(db,owner);
    db.run('DELETE FROM capture_uploads WHERE expires<=?',Date.now());
    reconcileBoxAccess(db,client,req.action==='box'&&req.command.kind==='refresh'?req.command.connection:undefined);
    cleanMemory(db,client);
    cleanLectures(db,owner);cleanPractice(db,owner);
    reconcileCounts(db,owner);
    reconcilePreparations(db,owner);
    reconcileDecisions(db,client);
    reconcileFocus(db,owner);
    sweepOffice(db);
    // A preview and its following read must see the same pending alerts.
    if(req.action==='read'||req.action==='changes'||req.action==='alerts'||req.action==='inventory')reconcileInbox(db,owner);
    switch (req.action) {
      case 'office':return {reply:{office:officeAction(db,client,req)}};
      case 'filePart':return {reply:{filePart:filePart(db,client,req)}};
      case 'reportPack':return {reply:{packStatus:recordPack(db,client,req)}};
      case 'applePush':return {reply:{applePush:registerPush(db,client,req)}};
      case 'searchWorkspace':return {reply:{results:searchWorkspace(db,req)}};
      case 'passage':return {reply:{passage:passage(db,owner,req.space,req.source)}};
      case 'resume':return {reply:{resume:resume(db,req)}};
      case 'readClip':return {reply:{clip:clipView(db,owner,req.clip)}};
      case 'sharing':return {reply:{sharing:listAccess(db,owner)}};
      case 'previewShare':return {reply:{sharePlan:planShare(db,client,req.scope).plan}};
      case 'sharedContent':return {reply:{room:sharedRoom(db,req)}};
      case 'boxTransfer':return {reply:{data:snapshot(db,client)}};
      case 'readSource':return {reply:{sourceFile:sourceView(db,req)}};
      case 'findSources':return {reply:{matches:findFiles(db,owner,req.space,req.query)}};
      case 'signOut': {
        const revoked=revoke(db,client,req.everywhere ? undefined : client.device);
        cleanMemory(db,client);
        reconcileCounts(db,owner);
        return {reply:{},signedOut:true,revokeSessions:revoked};
      }
      case 'revoke': {
        const revoked = revoke(db,client,req.device);
        cleanMemory(db,client);
        reconcileCounts(db,owner);
        return {reply: req.device===client.device ? {} : {data:snapshot(db,client)},
          signedOut:req.device===client.device,revokeSessions:revoked};
      }
      case 'read':
        if(hint) {
          // A service upgrade or an operator's connection change can
          // update the library without editing a single project or note.
          const reply=pull(db,client,hint,offset);
          if(!hint.renew&&reply.sync?.cursor===hint.cursor&&reply.sync.tag===hint.tag)
            return {reply:{unchanged:true}};
          return {reply:limited(hint,reply)};
        }
        return {reply: req.cursor === head(db,owner).cursor ? {unchanged:true} : {data:snapshot(db,client)}};
      case 'changes': {
        const {generation,sequence} = head(db,owner);
        const [scope,offset,...other] = req.cursor.split('.');
        if (scope!==generation || !/^\d+$/.test(offset) || Number(offset)>sequence || other.length)
          throw new CarryError(410,'refresh','Reopen the workspace to reconcile saved changes.');
        return {reply: {changes:entries(db,client,Number(offset))}};
      }
      case 'inventory': return {reply:{inventory:inventory(db,req,head(db,owner).cursor)}};
      case 'exportProject': {
        if(req.cursor!==head(db,owner).cursor) stale();
        verified({owner,space:req.space,note:req.note,purpose:'export'},req.cursor,req.proof);
        return {reply:{project:exportProject(db,owner,req.space,req.note)}};
      }
      case 'comparison': {
        const row=db.one<{detail:string}>('SELECT detail FROM reviews WHERE owner=? AND id=?',owner,req.review);
        if(!row) stale();
        const {write}=JSON.parse(row.detail) as Review;
        const current=lookup(db,owner,write.note);
        if(!current||current.revision!==req.base) stale();
        return {reply:{comparison:comparison(db,owner,write,current)}};
      }
      case 'revision': {
        const current=lookup(db,owner,req.note);
        if(!current) missing();
        const versionNote=lookup(db,owner,req.note,req.revision);
        if(!versionNote) throw new CarryError(404,'version_missing','This revision is not retained. Check the note history.');
        if(req.originals){
          if(!db.mergeHistory||client.label==='Web'||current.space!==versionNote.space)missing();
          requireActive(db,owner,current.space);
          const input=db.one<{block:string;title:string;body:string;author:Review['author']}>(
            'SELECT block,title,body,author FROM merge_proposals WHERE owner=? AND space=? AND note=? AND revision=?',
            owner,current.space,req.note,req.revision);
          const prior=lookup(db,owner,req.note,req.revision-1);
          if(!input||!prior||prior.space!==current.space)missing();
          const paragraph=prior.blocks.find(b=>b.id===input.block&&b.kind==='text');
          if(typeof paragraph?.text!=='string')missing();
          return {reply:{originals:{note:current.id,space:current.space,revision:req.revision,block:input.block,
            accepted:{title:prior.title,text:paragraph.text,author:prior.updatedBy},
            proposed:{title:input.title,text:input.body,author:input.author}}}};
        }
        return {reply:{versionNote}};
      }
      case 'history': {
        const current=lookup(db,owner,req.note);
        if(!current)missing();
        const before=req.before ?? Number.MAX_SAFE_INTEGER;
        const rows=db.all<RecordRow>(
          'SELECT content FROM versions WHERE owner=? AND note=? AND revision<? ORDER BY revision DESC LIMIT 25',
          owner,req.note,before);
        // The private wording requires an explicit read from History.
        const saved=new Set(db.mergeHistory&&client.label!=='Web'?db.all<{revision:number}>(
          `SELECT revision FROM merge_proposals WHERE owner=? AND note=? AND space=? AND revision<?
            ORDER BY revision DESC LIMIT 25`,owner,req.note,current.space,before).map(r=>r.revision):[]);
        return {reply:{history:rows.map(v=>{
          const item=JSON.parse(v.content) as Note;
          return saved.has(item.revision)?{...item,hasOriginals:true as const}:item;
        })}};
      }
      case 'receipt': {
        const row = db.one<{receipt:string}>('SELECT receipt FROM operations WHERE owner=? AND id=?',owner,req.operation);
        const receipt:Receipt|undefined=row && JSON.parse(row.receipt);
        // Keep the replay ledger even when a direct receipt is too old for incremental recovery.
        if (!receipt || receipt.at + 7 * 86400_000 <= Date.now())
          throw new CarryError(404,'unconfirmed','No receipt is available. Reconcile with the current workspace first.');
        return {reply:{receipt}};
      }
      default: {
        const receipt = mutate(db,client,req,prepared);
        if(upload)acceptUpload(db,client,upload,receipt);
        cleanLectures(db,owner);cleanPractice(db,owner);
        cleanMemory(db,client);
        reconcileCounts(db,owner);
        reconcilePreparations(db,owner);
        const reply:Reply=hint?pull(db,client,hint,offset):{data:snapshot(db,client)};
        reply.receipt=receipt;
        if (req.action==='save' && receipt.revision && req.base>0) {
          const latest=reply.data?.notes.find(n=>n.id===req.note)??lookup(db,owner,req.note);
          if (latest && latest.revision>receipt.revision) {
            // An in-flight edit may deliberately undo the sent text. Compare against
            // the accepted revision, even if another device has since edited the note.
            const accepted=lookup(db,owner,req.note,receipt.revision);
            const text=accepted?.blocks.find(b=>b.kind==='text' && b.id===req.block)?.text;
            if (accepted && typeof text==='string') reply.saveBase={
              note:req.note,block:req.block,revision:receipt.revision,title:accepted.title,text,...(req.blocks?{blocks:accepted.blocks}:{}),
            };
          }
        }
        return {reply:hint?limited(hint,reply):reply};
      }
    }
  });
}
