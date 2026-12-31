import {canonical} from './document.ts';
import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {Note,Receipt} from './contract.ts';
import {CarryError,missing,stale} from './problem.ts';
import {requireActive,logActivity} from './library-store.ts';
import {calculate,compute,effective,toolDay,type ToolRequest,type ToolBook,type ToolRow,type ToolReport,
        type ToolEvent,type ToolState,type Switchbook,type ToolDifference} from './switchbook.ts';

type Stored={detail:string};
type Action=ToolRequest['kind'];
const labels:Record<Action,string>={
  preview:'Saved a tool preview',import:'Imported a working copy',retry:'Requested another preview notice',activate:'Activated a tool',
  reject:'Discarded the proposed tool',edit:'Revised a preview',add:'Added a tool record',correct:'Corrected a tool record',
  remove:'Removed a tool record',schema:'Revised tool controls',policy:'Applied a tool rule',remap:'Reviewed changed source notes',
  reverse:'Reversed a tool change',pause:'Paused a tool',resume:'Reopened a tool',detach:'Returned to a plain note',
};
function invalid(message:string):never {throw new CarryError(400,'tool',message);}
function conflict(message:string):never {throw new CarryError(409,'tool_changed',message);}
const same=(a:unknown,b:unknown)=>canonical(a)===canonical(b);
const layout=({rows,...rest}:ToolBook)=>rest;
const exists=`FROM user_tools t JOIN spaces s ON s.owner=t.owner AND s.id=t.space
  LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id
  LEFT JOIN json_each(t.detail,'$.sources') src ON 1
  LEFT JOIN notes n ON n.owner=t.owner AND n.id=json_extract(src.value,'$.note') AND n.space=t.space AND n.deleted=0
  WHERE t.owner=? AND t.state!='rejected' AND coalesce(p.state,'active')='active'
  GROUP BY t.id HAVING count(n.id)=count(*)`;
const drift=`max(n.revision!=json_extract(src.value,'$.revision'))`;
export function toolList(db:Database,owner:string) {
  return db.all<Stored & {changed:number}>(`SELECT t.detail,${drift} changed ${exists} ORDER BY t.updated DESC,t.rowid DESC`,owner)
    .map(row=>{
      const item=JSON.parse(row.detail) as Switchbook;
      if(row.changed)item.changed=true;
      return item;
    });
}
export function toolNotices(db:Database,owner:string) {
  return db.all<{id:string;space:string;version:number;state:string;changed:number;updated:number}>(
    `SELECT t.id,t.space,t.version,t.state,t.updated,${drift} changed ${exists}
      AND (t.state='preview' OR (t.state='active' AND ${drift}=1))`,owner);
}
function blockText(b:Note['blocks'][number]):string[] {
  const items=(v:unknown):string[]=>Array.isArray(v)?v.filter((s):s is string=>typeof s==='string'):[];
  if(b.kind==='text'&&typeof b.text==='string')return [b.text];
  if(b.kind==='list')return items(b.items);
  if(b.kind==='table'&&Array.isArray(b.rows))return b.rows.map(r=>items(r).join(' | '));
  return [];
}
function verifySources(db:Database,owner:string,r:ToolRequest,old?:Switchbook) {
  const notes=new Map<string,Note>();
  const allowingEarlier=['pause','detach','reject'].includes(r.kind);
  for(const s of r.sources){
    const record=db.one<{content:string;current:number}>(`SELECT v.content,n.revision current FROM notes n JOIN versions v
      ON v.owner=n.owner AND v.note=n.id WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0 AND v.revision=?`,
      owner,r.space,s.note,s.revision);
    if(!record)missing();
    if(!allowingEarlier&&record.current!==s.revision)conflict('A source changed. Check the original wording and review the mapping.');
    const note=JSON.parse(record.content) as Note;
    if(note.space!==r.space)missing();
    notes.set(note.id,note);
  }
  const previous=new Map(old?.book.rows.map(v=>[v.id,v.source]));
  for(const row of r.book.rows){
    const s=row.source;
    // Keeping an explicitly reviewed old phrase during remapping does not
    // grant access to other versions of the source.
    if(!s||same(s,previous.get(row.id)))continue;
    const n=notes.get(s.note),b=n?.blocks.find(b=>b.id===s.block);
    if(!b||n?.revision!==s.revision||!blockText(b).some(t=>t.includes(s.phrase)))
      conflict('This source phrase does not match its selected note and revision.');
  }
}
function differences(old:Switchbook|undefined,book:ToolBook,report:ToolReport) {
  const previous=new Map(old?.book.rows.map(r=>[r.id,r])),next=new Map(book.rows.map(r=>[r.id,r]));
  const previousValues=new Map(old?.report.rows.map(r=>[r.id,r])),nextValues=new Map(report.rows.map(r=>[r.id,r]));
  const result:ToolDifference[]=[];
  for(const id of new Set([...previous.keys(),...next.keys()])){
    const before=previous.get(id),after=next.get(id),prior=previousValues.get(id),value=nextValues.get(id);
    if(!same(before,after)||!same(prior,value))result.push({id,before,after,prior,next:value});
  }
  return result;
}
function stateAfter(old:Switchbook|undefined,r:ToolRequest):ToolState {
  if(!old) {
    if(!['preview','import'].includes(r.kind)||r.version||r.rule)stale();
    return 'preview';
  }
  if(old.version!==r.version||old.rule!==r.rule)conflict('Another device updated this tool. Keep your copy and compare it with the latest rule and records.');
  const state=old.state;
  if(r.kind==='activate'&&state==='preview')return 'active';
  if(r.kind==='resume'&&(state==='paused'||state==='detached'))return 'active';
  if(r.kind==='pause'&&state==='active')return 'paused';
  if(r.kind==='detach'&&(state==='paused'||state==='active'))return 'detached';
  if(r.kind==='remap')return state;
  if(['edit','reject','retry'].includes(r.kind)&&state==='preview')return state;
  if(['add','remove','correct','policy','schema','reverse'].includes(r.kind)&&state==='active')return state;
  conflict('That action is unavailable in the current state. Reopen the tool to check it.');
}
function validRow(book:ToolBook,row:ToolRow,previous?:ToolRow) {
  if(row.version!==(previous?.version??0)+1)conflict('Check the current record version.');
  const rule=previous?.day===row.day?previous.rule:effective(book,row.day);
  if(row.rule!==rule)conflict('This date uses a different version of the rule. Review its result.');
}
function validateEdit(old:Switchbook,r:ToolRequest,at:number,diff:ToolDifference[]) {
  const current=old.book,next=r.book,kind=r.kind;
  if(current.kind!==next.kind||current.zone!==next.zone)invalid('Keep this tool’s purpose and time zone. Create a new preview to change them.');
  if(kind==='remap'){
    if(!same(r.sources.map(s=>s.note),old.sources.map(s=>s.note))||!same(layout(current),layout(next)))stale();
    for(const {before,after} of diff){
      if(!after)invalid('Keep existing records when reviewing the source. Remove one separately if needed.');
      if(!same(before,after))validRow(next,after,before);
    }
    return;
  }
  if(!same(old.sources,r.sources))stale();
  switch(kind){
    case 'edit':
      if(next.policies.length!==1||next.rows.some(v=>v.version!==1))invalid('Start new previews at the initial rule and record version.');
      return;
    case 'add':case 'correct':case 'remove':{
      if(!same(layout(current),layout(next)))invalid('Review a rule or control change separately.');
      const edits=diff.filter(d=>!same(d.after,d.before));
      const item=edits[0];
      if(edits.length!==1||!!item.before!==(kind!=='add')||!!item.after!==(kind!=='remove'))
        invalid('Make one record change at a time.');
      const {id,before,after}=item;
      if(!same(current.rows.filter(r=>r.id!==id),next.rows.filter(r=>r.id!==id)))stale();
      if(after){
        if(before&&!same(before.source,after.source))invalid('Review source changes separately.');
        if(!before&&old.history.some(e=>e.rows.some(d=>d.id===id)))conflict('This record ID was already used.');
        validRow(next,after,before);
      }
      return;
    }
    case 'policy':{
      const rule=next.policies.at(-1)!;
      if(!r.retroactive&&rule.from<toolDay(next.zone,at))
        invalid('Confirm the earlier effective date and review every affected record.');
      const planned=compute({op:'revise',book:current,policy:rule,retroactive:!!r.retroactive}).book;
      if(!same(planned,next))conflict('The preview must show the exact rule and its affected records.');
      return;
    }
    case 'schema':
      if(!same(current.rows,next.rows)||!same(current.policies,next.policies))invalid('Keep record and rule edits separate.');
      if(current.fields.some(f=>!next.fields.some(t=>t.id===f.id&&t.type===f.type&&t.unit===f.unit&&t.unitFrom===f.unitFrom&&t.computed===f.computed)))
        invalid('Keep existing field types, formulas and units. Export a working copy before changing their meaning.');
      return;
    case 'reverse':{
      const target=old.history.find(e=>e.version===r.reverseOf);
      if(!target||old.history.some(e=>e.reverseOf===target.version))conflict('This change is unavailable or already reversed.');
      if(target.kind==='schema'&&target.schema!==old.schema)conflict('A later change depends on these controls. Review the latest version.');
      if(target.kind==='policy'&&!r.retroactive)invalid('Review the affected records and confirm the reversal.');
      const restored=compute({op:'reverse',book:current,event:target}).book;
      if(!same(next,restored))conflict('Review the exact reverse change against the latest saved version.');
      return;
    }
    default:if(!same(current,next))conflict('This action must keep the reviewed version intact.');
  }
}

export function changeTool(db:Database,client:Session,r:ToolRequest,info:Receipt):Receipt {
  const {owner,space,tool:id,kind,book}=r;
  if(client.label==='Web'||client.owner!==owner||r.device!==client.device)missing();
  requireActive(db,owner,space);
  const found=db.one<Stored & {state:string;space:string}>('SELECT space,state,detail FROM user_tools WHERE owner=? AND id=?',owner,id);
  if(found&&(space!==found.space||found.state==='rejected'))missing();
  const old=found?JSON.parse(found.detail) as Switchbook:undefined;
  if(old?.book&&old.book.format!==1)conflict('This version requires a newer Carry. Keep your working copy.');
  const state=stateAfter(old,r);
  if(!!r.reverseOf!==(kind==='reverse')||r.retroactive&&!['reverse','policy'].includes(kind))invalid('Check the selected action.');
  if(!old&&kind==='import'&&book.rows.some(row=>row.source))invalid('Reconnect imported records to this project from a clean copy.');
  if(!old&&((kind!=='import'&&book.policies.length!==1)||book.rows.some(row=>row.version!==1)))invalid('Start with new records and a reviewed rule.');
  verifySources(db,owner,r,old);
  const report=calculate(book,['preview','import','edit','activate','policy','schema'].includes(kind)?'review':'calculate');
  if(!same(report,r.expected))conflict('These calculations differ from your preview. Check the formulas before approving.');
  const rows=differences(old,book,report);
  if(old)validateEdit(old,r,info.at,rows);
  if(book.kind==='coursework') for(const change of rows) {
    if(change.after?.cells.done==='yes'&&change.before?.cells.done!=='yes'&&change.next?.notes.some(n=>n.startsWith('Blocked by ')))
      invalid('Complete the prerequisites before submitting this assignment.');
  }
  const version=r.version+1,rule=book.policies.length;
  const schema=(old?.schema??0)+Number(!old||!same({...layout(old.book),policies:[]},{...layout(book),policies:[]}));
  const previous=old&&!same(layout(old.book),layout(book))?layout(old.book):undefined;
  const event:ToolEvent={version,kind,author:owner,device:client.device,label:client.label,operation:info.operation,at:info.at,
    reason:r.reason,schema,rule,zone:book.zone,effective:book.policies.at(-1)!.from,
    state,retroactive:!!r.retroactive,reverseOf:r.reverseOf,rows,previous,
    oldSources:old&&!same(old.sources,r.sources)?old.sources:undefined,before:old?.report.totals??[],after:report.totals};
  const updated:Switchbook={id,space,version,state,schema,rule,book,sources:r.sources,report,history:[...old?.history??[],event]};
  const detail=kind==='reject'?'{}':JSON.stringify(updated);
  if(Buffer.byteLength(detail)>3_200_000)throw new CarryError(409,'full','Export this ledger and continue in a new register. The accepted history is still available.');
  const saved=kind==='reject'?'rejected':state;
  if(!old)db.run('INSERT INTO user_tools VALUES(?,?,?,?,?,?,?)',owner,id,space,version,saved,info.at,detail);
  else if(!db.run('UPDATE user_tools SET version=?,state=?,updated=?,detail=? WHERE owner=? AND id=? AND version=?',
    version,saved,info.at,detail,owner,id,r.version).changes)stale();
  const receipt={...info,space,tool:id,toolVersion:version};
  logActivity(db,owner,space,receipt,client.label,labels[kind]);
  return receipt;
}
