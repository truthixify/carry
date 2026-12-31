import { randomUUID } from 'node:crypto';
import type { Database } from './database.ts';
import type { Session } from './identity.ts';
import type { Note } from './contract.ts';
import { digest } from './identity.ts';
import { canonical, isAnnotation, isText, visibleBlocks } from './document.ts';
import { type Access, type Invitation, type Room, type Scope, type SharedParagraph, type SharedRead,
  type SharePlan, type Sharing, type State, type Thread } from './sharing.ts';
import { project, projectItems, projectReviews, requireActive } from './library-store.ts';
import { fileVersion, sourceHead, sourceList, sourceView } from './source-store.ts';
import { linkedFile, type SourceMeta } from './sources.ts';
import { pendingDecisions } from './decision-store.ts';
import { noteThreads } from './feedback.ts';
import { CarryError, missing, stale } from './problem.ts';

export type Grant={
  id:string;owner:string;recipient:string;space:string;state:State;expires:number;version:number;
  plan:SharePlan;since:number;existing:string[];
};
type Row=Omit<Grant,'plan'|'since'|'existing'>&{detail:string};

function address(db:Database,owner:string) {
  const row=db.one<{address:string}>('SELECT address FROM share_addresses WHERE owner=?',owner);
  if(row) return row.address;
  const value=randomUUID();
  db.run('INSERT INTO share_addresses VALUES(?,?)',owner,value);
  return value;
}
export function findContact(db:Database,client:Session,code:string) {
  const contact=db.one<{owner:string}>(`SELECT a.owner FROM share_addresses a JOIN owners o ON a.owner=o.id
    WHERE a.address=? AND o.identity=? AND o.id<>?`,code,client.identity,client.owner);
  if(!contact) throw new CarryError(404,'recipient','Check the other person’s Carry sharing address. Use a different account on this service.');
  return contact.owner;
}
function decode({detail,...row}:Row):Grant {
  if(row.expires<=Date.now()&&['invited','joined'].includes(row.state)) row.state='expired';
  return {...row,...JSON.parse(detail)};
}
export function grants(db:Database,owner:string,space?:string) {
  return db.all<Row>(`SELECT * FROM project_shares WHERE (owner=? OR recipient=?) AND (? IS NULL OR space=?) ORDER BY rowid DESC`,
    owner,owner,space??null,space??null).map(decode);
}
export function storeGrant(db:Database,g:Grant) {
  const {id,owner,recipient,space,state,expires,version,plan,since,existing}=g;
  db.run(`INSERT INTO project_shares VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(id)
    DO UPDATE SET state=excluded.state,version=excluded.version,detail=excluded.detail`,
    id,owner,recipient,space,state,expires,version,JSON.stringify({plan,since,existing}));
}
export function unavailable():never {
  throw new CarryError(403,'share_closed','Access ended or changed. Keep your own unsent words in a private draft or discard them. Shared material cannot be reopened.');
}
export function permission():never {
  throw new CarryError(403,'share_role','Your current role does not allow that change. Ask the owner to review access.');
}
export function grant(db:Database,a:Access,actor:string) {
  const row=db.one<Row>('SELECT * FROM project_shares WHERE id=? AND (owner=? OR recipient=?)',a.invitation,actor,actor);
  if(!row) unavailable();
  const value=decode(row);
  if(value.state==='expired')
    throw new CarryError(410,'share_expired','This invitation or membership expired. Ask the owner for a new invitation.');
  if(!['invited','joined'].includes(value.state)||value.version!==a.version) unavailable();
  return value;
}
export function badge(owner:string,space:string,user:string) {
  return (owner===user?'Owner':'Member')+' · '+digest(space+' '+user).slice(0,8);
}
export function listAccess(db:Database,owner:string):Sharing {
  return {address:address(db,owner),invitations:grants(db,owner).map(g=>{
    const sent=g.owner===owner;
    const {role,note,files,history,recordings,downloads,feedback}=g.plan.scope;
    const item:Invitation={
      invitation:g.id,direction:sent?'sent':'received',address:address(db,sent?g.recipient:g.owner),
      version:g.version,state:g.state,role,expires:g.expires,space:g.space,note,
    };
    if(['invited','joined'].includes(g.state)) {
      item.permissions={files,downloads,recordings,history,feedback};
      item.summary=g.plan.title;
      item.counts={notes:g.plan.items.length,files:g.plan.attachments.length,threads:g.plan.threads};
    }
    return item;
  })};
}

type FileSummary=SharePlan['attachments'][number];
function metadata(m:SourceMeta):FileSummary {
  return {file:m.file,revision:m.revision,name:m.name,kind:m.kind,bytes:m.bytes};
}
function linked(db:Database,owner:string,note:Note) {
  const refs=new Map<string,FileSummary>();
  for(const b of visibleBlocks(note)) {
    const ref=linkedFile(b)?b:isAnnotation(b)?b.evidence:undefined;
    if(!ref) continue;
    const record=sourceHead(db,owner,ref.file);
    if(record?.space!==note.space||record.provider!=='local'||record.access!=='active') continue;
    const meta=fileVersion(db,owner,note.space,ref.file,ref.revision);
    refs.set(ref.file+'@'+ref.revision,metadata(meta));
  }
  return Array.from(refs.values());
}
function basic(n:Note) {return {id:n.id,title:n.title,revision:n.revision};}
export function planShare(db:Database,client:Session,scope:Scope) {
  const {owner}=client;
  const {space,note,recipient,role,files,downloads,recordings,history,feedback,expires}=scope;
  requireActive(db,owner,space);
  const now=Date.now(),taking=role==='transfer';
  if(expires<=now||expires>now+366*86400_000)
    throw new CarryError(400,'expiry','Choose a future expiry within one year.');
  if(!files&&(downloads||recordings))
    throw new CarryError(400,'file_scope','Include linked files before allowing downloads or recordings.');
  const contact=findContact(db,client,recipient);
  const p=project(db,owner,space);
  const rows=projectItems(db,owner,space,note);
  const notes=rows.filter(i=>!i.deleted&&!p.details.items[i.note.id]?.private).map(i=>i.note);
  if(!notes.length&&!taking)
    throw new CarryError(409,'empty_scope','Choose a saved, non-private note to share.');
  const discussions=notes.flatMap(n=>noteThreads(db,owner,n.id));
  const unique=new Map<string,FileSummary>();
  if(files) for(const n of notes) for(const m of linked(db,owner,n))
    if(recordings||m.kind!=='audio') unique.set(m.file+'@'+m.revision,m);
  let attachments=Array.from(unique.values());
  let transferDetails:unknown;
  if(taking) {
    if(note||!history||!feedback||!files||!downloads||!recordings)
      throw new CarryError(400,'transfer_scope','Ownership includes the entire project, history, feedback and local files. Review all of them before transferring.');
    if(rows.length!==notes.length||p.details.tasks.some(t=>t.note&&!notes.some(n=>n.id===t.note))||
       projectReviews(db,owner).some(r=>r.write.space===space)||pendingDecisions(db,owner,space).length||
       db.one('SELECT 1 FROM box_connections WHERE owner=? AND space=?',owner,space)||
       db.one(`SELECT 1 FROM versions v JOIN notes n ON n.owner=v.owner AND v.note=n.id
         WHERE n.owner=? AND n.space=? AND json_extract(v.content,'$.space')<>?`,owner,space,space))
      throw new CarryError(409,'transfer_prepare','Resolve reviews and move private or linked work out first. For mixed project histories or connected files, transfer a clean project copy.');
    const originals=sourceList(db,owner,space,true);
    if(originals.some(m=>m.provider!=='local')) unavailable();
    attachments=db.all<{meta:string}>(`SELECT v.meta FROM source_versions v JOIN source_files f
      ON f.owner=v.owner AND f.id=v.file WHERE f.owner=? AND f.space=? ORDER BY v.rowid`,owner,space)
      .map(row=>metadata(JSON.parse(row.meta)));
    transferDetails={settings:p.details,originals};
  }
  const title=note?notes[0].title||'Untitled note':p.title;
  const view={scope,title,items:notes.map(basic),attachments,excluded:rows.length-notes.length,
    threads:feedback?discussions.length:0};
  const proof=digest(canonical({owner,view,transferDetails,feedback:discussions.map(t=>[t.id,t.version])}));
  return {plan:{...view,proof},contact,existing:discussions.map(t=>t.id)};
}

export function openScope(db:Database,actor:string,space:string,access?:Access,note?:string) {
  const g=access?grant(db,access,actor):undefined;
  if(g&&(g.recipient!==actor||g.space!==space||g.state!=='joined'||g.plan.scope.role==='transfer')) unavailable();
  const owner=g?.owner??actor;
  requireActive(db,owner,space);
  const p=project(db,owner,space);
  const ids=g&&new Set(g.plan.items.map(i=>i.id));
  const notes=projectItems(db,owner,space).filter(i=>!i.deleted&&
    (!ids||ids.has(i.note.id)&&!p.details.items[i.note.id]?.private)).map(i=>i.note);
  if(note&&!notes.some(n=>n.id===note)) unavailable();
  const role=g?.plan.scope.role??'owner';
  const me=badge(owner,space,actor);
  return {owner,space,notes,role,me,g,title:g?.plan.scope.note?g.plan.title:p.title} as const;
}
export type OpenScope=ReturnType<typeof openScope>;
export function threadsFor(db:Database,s:OpenScope,note:string):Thread[] {
  const {owner,g}=s;
  return noteThreads(db,owner,note).filter(t=>!g||
    (g.existing.includes(t.id)?g.plan.scope.feedback:t.publish));
}
function paragraphs(blocks:Note['blocks']) {
  const result:SharedParagraph[]=[];
  for(const b of blocks) {
    if(isText(b)) {result.push({id:b.id,kind:'text',text:b.text});continue;}
    let text:string|undefined;
    if(b.kind==='table'&&Array.isArray(b.rows)) text=b.rows.map(r=>r.join(' · ')).join('\n');
    if(b.kind==='list'&&Array.isArray(b.items)) text=b.items.map(v=>'• '+v).join('\n');
    if(['tag','sticker','link'].includes(b.kind)&&typeof b.text==='string') text=b.text;
    if(text) result.push({id:b.id,kind:'section',text});
  }
  return result;
}
export function noteRevision(db:Database,s:OpenScope,id:string,revision:number) {
  const current=s.notes.find(n=>n.id===id);
  if(!current) unavailable();
  if(current.revision===revision) return current;
  const row=db.one<{content:string}>('SELECT content FROM versions WHERE owner=? AND note=? AND revision=?',s.owner,id,revision);
  if(!row) missing();
  const note=JSON.parse(row.content) as Note;
  if(note.space!==s.space) unavailable();
  return note;
}
export function sharedRoom(db:Database,input:SharedRead):Room {
  const {note,space,access,revision,file}=input;
  const s=openScope(db,input.owner,space,access,note);
  const {owner,title,notes,role,me,g}=s;
  const room:Room={title,role,me,space,items:notes.map(basic)};
  if(!note) {
    if(file||revision) missing();
    return room;
  }
  const current=notes.find(n=>n.id===note)!;
  const history=!g||g.plan.scope.history,downloads=!g||g.plan.scope.downloads;
  if(!history&&revision!=null&&revision!==current.revision) permission();
  const n=noteRevision(db,s,note,revision??current.revision);
  const attachments=linked(db,owner,n).filter(f=>!g||g.plan.attachments.some(m=>m.file===f.file&&m.revision===f.revision));
  if(file) {
    if(file.download&&!downloads) permission();
    if(!attachments.some(m=>m.file===file.id&&m.revision===file.revision))
      throw new CarryError(403,'share_role','This file is unavailable in the shared version. Return to the note to see the remaining pages.');
    const source=sourceView(db,{action:'readSource',owner,space,file:file.id,revision:file.revision,
      include:file.download?'original':'details'});
    room.source={...source,versions:[source.meta]};
  }
  const versions=history?db.all<{revision:number}>(`SELECT revision FROM versions WHERE owner=? AND note=?
    AND json_extract(content,'$.space')=? ORDER BY revision DESC`,owner,note,space).map(r=>r.revision):[current.revision];
  const visible=visibleBlocks(n);
  const blocks=paragraphs(visible);
  const sheets=(n.pages??[]).filter(page=>!page.removed).map(page=>({label:page.label,preview:page.preview}));
  const count=new Set(visible.flatMap(b=>{
    const ref=linkedFile(b)?b:isAnnotation(b)?b.evidence:undefined;
    return ref?[ref.file+'@'+ref.revision]:b.kind==='attachment'?[b.id]:[];
  })).size;
  const editedBy=db.one<{author:string}>('SELECT author FROM contributions WHERE owner=? AND note=? AND revision=?',
    owner,note,n.revision)?.author;
  room.selected={...basic(n),latest:current.revision,versions,blocks,sheets,attachments,downloads,history,editedBy,
    hidden:Math.max(0,count-attachments.length),threads:n.revision===current.revision?threadsFor(db,s,note):[]};
  return room;
}

// Existing memberships never silently return after an archive, move, new
// privacy designation or later restoration. Project grants keep unaffected notes.
export function restrictAccess(db:Database,owner:string,space:string,note?:string) {
  for(const g of grants(db,owner,space)) {
    if(g.owner!==owner||!['invited','joined'].includes(g.state)||
      note&&!g.plan.items.some(n=>n.id===note)) continue;
    if(note&&g.plan.items.length>1&&g.plan.scope.role!=='transfer'&&g.state==='joined') {
      g.plan.items=g.plan.items.filter(n=>n.id!==note);
      const kept=new Set(g.plan.items.map(n=>n.id));
      const remaining=projectItems(db,owner,space).filter(r=>kept.has(r.note.id));
      const refs=remaining.flatMap(n=>linked(db,owner,n.note));
      g.plan.attachments=g.plan.attachments.filter(f=>refs.some(m=>f.file===m.file&&f.revision===m.revision));
      g.existing=remaining.flatMap(n=>noteThreads(db,owner,n.note.id)).map(t=>t.id).filter(id=>g.existing.includes(id));
      g.plan.threads=g.plan.scope.feedback?g.existing.length:0;
    } else g.state='withdrawn';
    g.version++;
    storeGrant(db,g);
    db.bump(g.recipient);
  }
}
