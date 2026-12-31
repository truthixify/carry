import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {AccountInfo} from './settings.ts';
import type {Selection} from './personal-archive.ts';
import {freshReport,omit} from './transfer.ts';
import {sha,invalid,type Archive} from './archive.ts';
import {collectBundle} from './portable-export.ts';
import {textSummary} from './document.ts';
import {calendarItems} from './calendar-store.ts';
import {focusList} from './focus-store.ts';
import {paperList} from './paper-store.ts';
import {toolList} from './tool-store.ts';
import {practiceList} from './practice-store.ts';
import {lectureList} from './lecture-store.ts';
import {memoryCatalog} from './memory-store.ts';
import {captureList,clipView} from './capture-store.ts';
import type {VoiceTurn} from './voice.ts';
import {stale} from './problem.ts';

// Stored file names are data only. Generate every path here to keep arbitrary
// names, extensions and provider locators out of the extraction path.
function extension(name:string) {
  const ext=name.split('.').at(-1)?.toLowerCase()??'';
  return /^(pdf|png|jpg|jpeg|webp|gif|heic|txt|md|csv|docx|pptx|xlsx|wav|aac|m4a|flac|mp3|ogg)$/.test(ext)?ext:'bin';
}
const number=(n:number)=>String(n+1).padStart(3,'0');
const json=(v:unknown)=>JSON.stringify(v,null,2)+'\n';

class Contents {
  files:Archive=new Map();
  bytes=0;
  write(path:string,input:string|Uint8Array){
    const data=typeof input==='string'?Buffer.from(input):Buffer.from(input.buffer,input.byteOffset,input.byteLength);
    if(this.files.has(path))stale();
    this.bytes+=data.length;
    if(this.bytes>46*1024*1024||this.files.size>=1200)
      invalid('This personal copy is too large for one ZIP. Select fewer projects or leave out previous revisions or audio.');
    this.files.set(path,data);
    return {path,bytes:data.length,sha256:sha(data)};
  }
}

export function personalContent(db:Database,client:Session,selection:Selection,info:AccountInfo,created:number){
  const {owner}=client,{history,audio}=selection;
  const selected=new Set(selection.spaces);
  const output=new Contents(),report=freshReport();
  const summary={projects:selected.size,notes:0,versions:0,originals:0,recordings:0,tools:0,pages:0,omissions:report.omissions};
  const projects=[];
  const readme=['Carry · personal copy',new Date(created).toISOString(),info.profile.displayName,'',
    'Open the text files to read notes. Each project.json contains the selected saved versions, their original IDs and attached records.',
    'Use inventory.json to locate each file and compare its SHA-256 digest. Times in the records are Unix milliseconds unless formatted as dates.',
    'This copy can contain private material. Check the contents before sharing. Treat original attachments as untrusted files.',
    'The copy contains no sign-in credentials or permission to run a job. Keep it somewhere private. Carry cannot delete copies saved outside the app.',''];
  let expires=created+600_000;
  const total=info.usage.projects;
  omit(report,'Projects that are archived, in Trash or being removed',total-(info.available?.length??0));
  omit(report,'Unselected projects',(info.available?.length??0)-selected.size);
  const calendars=calendarItems(db,owner);
  const focus=focusList(db,owner);
  const paper=paperList(db,owner);
  const tools=toolList(db,owner);
  const practice=practiceList(db,owner);
  const lectures=lectureList(db,owner);
  const memory=memoryCatalog(db,client);

  for(const [i,space] of selection.spaces.entries()){
    const path='Projects/'+number(i)+'/';
    const scope=freshReport();
    const oldRecordings=summary.recordings,oldPages=summary.pages;
    let latestNote:number|undefined;
    const bundle=collectBundle(db,owner,{space,format:'editable',privateNotes:true,annotations:true,history,audio,transcripts:audio},scope);
    for(const item of scope.omissions)omit(report,item.reason,item.count);
    const {title,organization}=bundle;
    const included=new Set(bundle.notes.map(n=>n.id));
    summary.notes+=bundle.notes.length;
    summary.versions+=scope.versions;
    const notes=bundle.notes.map(({id,versions},j)=>{
      const file=path+'Notes/'+number(j);
      const entries=versions.map(n=>{
        const row=db.one<{updatedAt:number;updatedBy:string}>(`SELECT json_extract(content,'$.updatedAt') updatedAt,
          json_extract(content,'$.updatedBy') updatedBy FROM versions WHERE owner=? AND note=? AND revision=?
          AND json_extract(content,'$.space')=?`,owner,id,n.revision,space);
        if(!row)stale();
        latestNote=Math.max(latestNote??0,row.updatedAt);
        const version=file+'-v'+n.revision;
        const plain=output.write(version+'.txt',[n.title||'Untitled',new Date(row.updatedAt).toISOString(),'',textSummary(n.blocks),''].join('\n'));
        const pages=n.pages?.map(({preview,drawing,...sheet},index)=>{
          summary.pages++;
          const base=version+'-'+number(index);
          return {...sheet,image:output.write(base+'.png',Buffer.from(preview,'base64')),
            ink:output.write(base+'.drawing',Buffer.from(drawing,'base64'))};
        });
        return {...row,revision:n.revision,title:n.title,blocks:n.blocks,pages,plain};
      });
      return {id,versions:entries};
    });
    const originals=bundle.originals.map(({file,revision,capturedAt,value},j)=>{
      const data=output.write(path+'Originals/'+number(j)+'.'+extension(value.name),value.input);
      if(data.sha256!==value.digest)invalid('A saved original did not match the recorded digest. Check its source before exporting.');
      summary.originals++;
      if(value.details.kind==='audio')summary.recordings++;
      return {file,revision,capturedAt,name:value.name,mime:value.mime,...data};
    });
    const voices=[];
    const spoken=db.db.prepare(`SELECT t.detail,t.recording FROM voice_turns t
      JOIN notes n ON n.owner=t.owner AND n.id=t.note AND n.space=t.space AND n.deleted=0
      WHERE t.owner=? AND t.space=? AND t.expires>? ORDER BY t.rowid`);
    for(const row of spoken.iterate(owner,space,created)){
      const t=JSON.parse(String(row.detail)) as VoiceTurn;
      if(!included.has(t.note)||t.space!==space)continue;
      if(!audio){omit(report,'Voice turns and their transcripts');continue;}
      if(t.state==='withdrawn'||t.state==='changed'||!(row.recording instanceof Uint8Array)){
        omit(report,'Unavailable voice answers');continue;
      }
      if(sha(row.recording)!==t.sha256)invalid('A recording did not match its digest. Check the original.');
      expires=Math.min(expires,t.expires);
      const recording=output.write(path+'Voice/'+number(voices.length)+'.'+extension('recording.'+t.format),row.recording);
      summary.recordings++;
      voices.push({id:t.id,note:t.note,block:t.block,revision:t.revision,created:t.created,expires:t.expires,state:t.state,
        language:t.language,seconds:t.seconds,transcripts:t.transcripts,recording});
    }
    const registers=tools.filter(t=>t.space===space&&t.sources.every(s=>included.has(s.note)));
    summary.tools+=registers.length;
    const calendar=calendars.filter(c=>c.space===space&&!c.removed);
    const sessions=focus.filter(f=>f.program.space===space&&calendar.some(e=>e.id===f.program.entry));
    const cards=practice.filter(p=>p.space===space&&included.has(p.note));
    const markers=lectures.filter(l=>l.space===space&&included.has(l.note)&&l.state!=='trash')
      .map(l=>audio?l:{...l,transcripts:undefined,value:{...l.value,transcript:undefined}});
    const sheets=paper.pages.filter(p=>p.space===space),scans=paper.scans.filter(s=>s.space===space);
    const decisions=db.all<{id:string;state:string;expires:number}>(
      'SELECT id,state,expires FROM decisions WHERE owner=? AND space=? ORDER BY rowid',owner,space);
    const project=output.write(path+'project.json',json({id:space,title,organization,notes,originals,voices,
      calendar,focus:sessions,tools:registers,practice:cards,lectures:markers,decisions,paper:{pages:sheets,scans}}));
    const counts={notes:notes.length,versions:scope.versions,annotations:scope.annotations,citations:scope.citations,
      originals:originals.length,calendar:calendar.length,tools:registers.length,voice:voices.length,practice:cards.length,
      lecture:markers.length,decisions:decisions.length,focus:sessions.length,
      sheets:sheets.length,scans:scans.length,pages:summary.pages-oldPages,recordings:summary.recordings-oldRecordings,...(latestNote===undefined?{}:{latestNote})};
    projects.push({id:space,title,...project,counts});
    readme.push(number(i)+' · '+title);
    for(const n of notes)readme.push('  '+(n.versions.at(-1)?.title||'Untitled')+' · '+n.versions.at(-1)?.plain.path);
    for(const f of originals)readme.push('  '+f.name+' · '+f.path);
    for(const t of registers)readme.push('  '+t.book.title+' · '+t.state+' · '+t.history.length+' changes');
    for(const t of voices)readme.push('  '+t.recording.path+' · '+(t.transcripts.at(-1)?.text??t.state));
    readme.push('');
  }
  const filedOriginals=summary.originals,filedRecordings=summary.recordings;
  const inbox=[];
  for(const meta of captureList(db,owner).filter(m=>!m.note&&!m.space)){
    if(!selection.inbox){omit(report,'Unfiled captures');continue;}
    if(!audio&&meta.kind==='audio'){omit(report,'Unfiled recordings');continue;}
    const {body}=clipView(db,owner,meta.id);
    if(body.kind!=='file'){inbox.push({meta,body});continue;}
    const {data,name,sha256}=body.original;
    const content=output.write('Inbox/'+number(inbox.length)+'.'+extension(name),Buffer.from(data,'base64'));
    if(content.sha256!==sha256)invalid('An inbox file did not match its digest.');
    if(meta.kind==='audio')summary.recordings++;
    summary.originals++;
    inbox.push({meta,body:{kind:body.kind,text:body.text,original:{name,...content}}});
  }
  const profile=output.write('Account.json',json({profile:info.profile,devices:info.devices.map(({label,seen})=>({label,seen})),
    memory:{paused:memory.paused,excluded:memory.excluded.filter(id=>selected.has(id)),
      preferences:memory.preferences.filter(p=>selected.has(p.space))},inbox}));
  const limits=[
    'This is an export of accepted work. Device-only drafts, unfinished uploads and unsaved changes stay on those devices.',
    'Only selected, active projects you own are included. Restore archived projects and items from Trash before including them.',
    'Visitor conversations, guest access, collaborator feedback, provider grants, worker state, support cases, push routes and derived indexes are excluded.',
    'Remote originals and provider copies stay with their providers. This copy includes only accessible originals already saved in Carry.',
    'Focus reflects the latest 40 sessions available to the app. Deleted or expired voice turns and generated playback are excluded.',
    ...(audio?[]:['Audio files and attached voice transcripts are excluded. Words saved into notes or study answers remain.']),
    ...(history?['Saved revisions can contain earlier text and drawings.']:['Notes use current revisions. Tool and study histories remain included.'])
  ];
  readme.push('Scope and omissions',...limits,...report.omissions.map(o=>o.count+' · '+o.reason));
  output.write('Read me.txt',readme.join('\n')+'\n');
  const files=[...output.files].map(([path,data])=>({path,bytes:data.length,sha256:sha(data)}));
  const includes={history,audio,inbox:selection.inbox};
  const unfiled={items:inbox.length,originals:summary.originals-filedOriginals,recordings:summary.recordings-filedRecordings};
  output.write('inventory.json',json({format:'carry-personal',version:1,created,revision:info.revision,summary,
    includes,unfiled,profile,projects,limits,files}));
  const inventory={revision:info.revision,includes,unfiled,projects:projects.map(({id,counts})=>({id,counts}))};
  return {files:output.files,summary,expires,inventory};
}
