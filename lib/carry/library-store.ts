import type { Database } from './database.ts';
import type { Note, Review, Space, Receipt, DeviceLabel } from './contract.ts';
import { emptyOrganization, type Activity, type Closed, type Library, type Organization } from './projects.ts';
import { CarryError, missing, stale } from './problem.ts';

export type Project = {id:string;title:string;position:number;state:Closed['state']|'active';at:number;details:Organization};
export type ProjectItem = {note:Note;deleted:number;at:number;removing:number};
export const windowMs = 30 * 86400_000;

export function availableID(db:Database,owner:string,kind:'space'|'note',id:string) {
  return !db.one('SELECT 1 FROM retired WHERE owner=? AND kind=? AND id=?',owner,kind,id);
}
export function guardRetired(db:Database,owner:string,kind:'space'|'note',id:string) {
  if(!availableID(db,owner,kind,id)) throw new CarryError(409,'retired',
    'This item is no longer in this account. Recover your unsent words as a new private note.');
}
export function requireActive(db:Database,owner:string,id:string) {
  guardRetired(db,owner,'space',id);
  const row=db.one<{state:string}>(`SELECT coalesce(p.state,'active') AS state FROM spaces s
    LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id WHERE s.owner=? AND s.id=?`,owner,id);
  if(!row) missing();
  if(row.state!=='active') throw new CarryError(409,'closed','This project is archived or in Trash. Restore it first or save a separate copy.');
}

type Row = Omit<Project,'details'> & {detail:string|null; sequence:number};
const projectSelect=`SELECT s.id,s.title,s.sequence,coalesce(p.position,s.rowid) AS position,
  coalesce(p.state,'active') AS state,coalesce(p.at,0) AS at,p.detail
  FROM spaces s LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id WHERE s.owner=?`;
function decode(row:Row):Project {
  return {id:row.id,title:row.title,position:row.position,state:row.state,at:row.at,
    details:row.detail ? JSON.parse(row.detail) : emptyOrganization()};
}
export function project(db:Database,owner:string,id:string) {
  const row=db.one<Row>(projectSelect+' AND s.id=?',owner,id);
  if(!row) missing();
  return decode(row);
}
export function activeProjects(db:Database,owner:string,after=-1) {
  return db.all<Row>(projectSelect+" AND coalesce(p.state,'active')='active' AND s.sequence>? ORDER BY position,s.rowid",owner,after)
    .map(decode).sort((a,b)=>Number(b.details.pinned)-Number(a.details.pinned));
}
export function saveProject(db:Database,owner:string,p:Project,seq:number) {
  if(!db.run('UPDATE spaces SET title=?,sequence=? WHERE owner=? AND id=?',p.title,seq,owner,p.id).changes) stale();
  db.run(`INSERT INTO project_settings(owner,space,position,state,at,detail) VALUES(?,?,?,?,?,?)
    ON CONFLICT(owner,space) DO UPDATE SET position=excluded.position, state=excluded.state,
    at=excluded.at,detail=excluded.detail`,owner,p.id,p.position,p.state,p.at,JSON.stringify(p.details));
}
export function asSpace(p:Project):Space {
  return {id:p.id,title:p.title,organization:p.details};
}
export function projectItems(db:Database,owner:string,id:string,note?:string):ProjectItem[] {
  const rows=db.all<{content:string;deleted:number;at:number;removing:number}>(`
    SELECT v.content,n.deleted,coalesce(t.at,0) AS at,coalesce(t.removing,0) AS removing
    FROM notes n JOIN versions v ON v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
    LEFT JOIN item_trash t ON t.owner=n.owner AND t.note=n.id
    WHERE n.owner=? AND n.space=? AND (? IS NULL OR n.id=?) ORDER BY n.sequence DESC,n.rowid`,owner,id,note??null,note??null);
  if(note && !rows.length) missing();
  return rows.map(({content,...row})=>({...row,note:JSON.parse(content)}));
}

export function logActivity(db:Database,owner:string,space:string,receipt:Receipt,by:DeviceLabel,label:string) {
  db.run(`INSERT INTO activity(owner,space,id,at,label,author,note,revision) VALUES(?,?,?,?,?,?,?,?)`,
    owner,space,receipt.operation,receipt.at,label,by,receipt.note??null,receipt.revision??null);
}
export function activity(db:Database,owner:string,space:string,limit=30):Activity[] {
  return db.all<Activity>(`SELECT a.id,a.space,a.at,a.label,a.author AS 'by',a.note,a.revision,
      json_extract(o.receipt,'$.calendar') calendar,json_extract(o.receipt,'$.calendarVersion') calendarVersion,
      json_extract(o.receipt,'$.calendarIndex') calendarIndex
    FROM activity a LEFT JOIN operations o ON o.owner=a.owner AND o.id=a.id
    WHERE a.owner=? AND a.space=? ORDER BY a.at DESC,a.rowid DESC LIMIT ?`,owner,space,limit)
    .map(a=>({id:a.id,space:a.space,at:a.at,label:a.label,by:a.by,...a.note && {note:a.note},...a.revision && {revision:a.revision},
      ...a.calendar&&a.calendarIndex!=null&&{calendar:a.calendar,calendarVersion:a.calendarVersion,calendarIndex:a.calendarIndex}}));
}
export function library(db:Database,owner:string,after:number) {
  const closed:Closed[]=db.all<Closed>(`SELECT s.id AS space,s.title,p.state,p.at,
    (SELECT count(*) FROM notes n WHERE n.owner=s.owner AND n.space=s.id) AS count
    FROM spaces s JOIN project_settings p ON p.owner=s.owner AND p.space=s.id
    WHERE s.owner=? AND p.state!='active' ORDER BY p.at DESC`,owner).map(c=>({...c,
      ...c.state==='trash'&&{recoverUntil:c.at+windowMs}}));
  const trashed=db.all<Closed>(`SELECT n.space,n.id AS note,json_extract(v.content,'$.title') AS title,
    CASE WHEN t.removing=1 THEN 'removing' ELSE 'trash' END AS state,
    coalesce(t.at,json_extract(v.content,'$.updatedAt')) AS at,1 AS count
    FROM notes n JOIN versions v ON v.owner=n.owner AND v.note=n.id AND v.revision=n.revision
    LEFT JOIN item_trash t ON t.owner=n.owner AND t.note=n.id
    LEFT JOIN project_settings p ON p.owner=n.owner AND p.space=n.space
    WHERE n.owner=? AND n.deleted=1 AND coalesce(p.state,'active')='active' ORDER BY at DESC`,owner);
  closed.push(...trashed.map(c=>({...c,recoverUntil:c.at+windowMs})));
  const active=activeProjects(db,owner);
  const library:Library={inkTasks:true,closed,activity:active.flatMap(s=>activity(db,owner,s.id))};
  const hiddenSpaces=db.all<{id:string}>(`SELECT s.id FROM spaces s JOIN project_settings p ON p.owner=s.owner AND p.space=s.id
    WHERE s.owner=? AND s.sequence>? AND p.state!='active'
    UNION SELECT id FROM retired WHERE owner=? AND sequence>? AND kind='space'`,owner,after,owner,after).map(row=>row.id);
  return {library,hiddenSpaces,spaces:active.map(asSpace)};
}
export function projectReviews(db:Database,owner:string):Review[] {
  return db.all<{detail:string}>('SELECT detail FROM reviews WHERE owner=? ORDER BY rowid DESC',owner)
    .map(r=>JSON.parse(r.detail));
}
export function stopJobs(db:Database,owner:string,note:string) {
  db.run("UPDATE worker_jobs SET state='cancelled',checkpoint=NULL WHERE owner=? AND note=? AND state='waiting'",owner,note);
  db.run(`UPDATE text_checks SET lease=NULL,until_ms=NULL WHERE owner=? AND operation IN
    (SELECT operation FROM worker_jobs WHERE owner=? AND note=?)`,owner,owner,note);
}
export function trashItem(db:Database,owner:string,note:string,base:number,seq:number,at:number) {
  if(!db.run('UPDATE notes SET deleted=1,sequence=? WHERE owner=? AND id=? AND revision=? AND deleted=0',
    seq,owner,note,base).changes) stale();
  db.run('INSERT INTO item_trash(owner,note,at) VALUES(?,?,?)',owner,note,at);
  stopJobs(db,owner,note);
}
