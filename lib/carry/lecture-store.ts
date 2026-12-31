import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import {isText} from './document.ts';
import type {Note,Receipt} from './contract.ts';
import {requireActive} from './library-store.ts';
import {CarryError,missing,stale} from './problem.ts';
import {lecturePassage,resolveLink} from './memory-source.ts';
import type {SourceDetails,SourceMeta} from './sources.ts';
import {checkAnswer,teach} from './teaching.ts';
import type {LectureRequest,LectureMarker,LessonProof,MarkerValue} from './lecture.ts';

type Frame={value:MarkerValue;other?:{id:string;version:number}};
type Saved={item:LectureMarker;history:Frame[]};
type Material={proofs:LessonProof[];problem?:string;prior?:{block:string;text:string}};
function stored(db:Database,owner:string,id:string):Saved|undefined {
  const row=db.one<{detail:string}>('SELECT detail FROM lecture_markers WHERE owner=? AND id=?',owner,id);
  return row&&JSON.parse(row.detail);
}
function save(db:Database,owner:string,s:Saved) {
  const v=s.item;
  s.history=s.history.slice(-12);
  v.undo=s.history.length>0;
  db.run(`INSERT INTO lecture_markers VALUES(?,?,?,?,?,?,?) ON CONFLICT(owner,id) DO UPDATE SET
    version=excluded.version,state=excluded.state,detail=excluded.detail`,owner,v.id,v.space,v.note,v.version,v.state,JSON.stringify(s));
}
function currentNote(db:Database,owner:string,space:string,note:string):Note|undefined {
  const row=db.one<{content:string}>(`SELECT v.content FROM notes n JOIN versions v ON n.owner=v.owner AND n.id=v.note AND n.revision=v.revision
    WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0`,owner,space,note);
  return row&&JSON.parse(row.content);
}
function attachment(db:Database,owner:string,space:string,ref:{file:string;revision:string}) {
  const row=db.one<{meta:string;details:string}>(`SELECT v.meta,v.details FROM source_files f JOIN source_versions v
    ON f.owner=v.owner AND f.id=v.file AND f.revision=v.revision
    WHERE f.owner=? AND f.space=? AND f.id=? AND f.revision=? AND f.access='active'`,owner,space,ref.file,ref.revision);
  return row&&{meta:JSON.parse(row.meta) as SourceMeta,details:JSON.parse(row.details) as SourceDetails};
}
function material(db:Database,owner:string,v:LectureMarker,current?:Note):Material {
  const {note,space,value:s}=v,n=current??currentNote(db,owner,space,note);
  const {revision,slide,passage,audio,ink}=s;
  const issue=(problem:string)=>({proofs:[],problem});
  if(!n||n.revision!==revision)return issue('The note changed. Compare the current lecture before requesting another explanation.');
  const proofs:LessonProof[]=[];
  let prior:Material['prior'];
  if(ink&&!n.pages?.some(p=>p.id===ink.page&&p.stamp===ink.stamp&&!p.removed))return issue('The handwritten page changed. Select the current region.');
  if(slide) {
    const file=attachment(db,owner,space,slide);
    const line=file?.details.locations[slide.part];
    if(!file||!line)return issue('The slide changed or is unavailable. Choose a current slide.');
    if(line.text.trim())proofs.push({kind:'slide',text:line.text.slice(0,4000).replace(/[\uD800-\uDBFF]$/u,''),location:file.meta.name+' · '+line.label+' · revision '+slide.revision});
  }
  if(audio){
    const file=attachment(db,owner,space,audio);
    if(!file||file.meta.kind!=='audio'||!file.details.duration||file.details.duration*1000+250<s.time)
      return issue('The recording is unavailable or shorter than the marker. Check the file and time.');
  }
  if(s.transcript)proofs.push({kind:'transcript',text:s.transcript,location:'Your transcript at '+Math.floor(s.time/1000)+' seconds'});
  if(passage) {
    const excerpt=lecturePassage(db,owner,{kind:'note',space,note,revision,...passage});
    if(!excerpt)return issue('The passage or a linked source changed. Review it before continuing.');
    proofs.push({kind:'passage',text:excerpt.excerpt.match,location:n.title+' · '+excerpt.where+' · revision '+revision});
    const paragraphs=n.blocks.filter(isText),index=paragraphs.findIndex(b=>b.id===passage.block);
    if(index>0) {
      const b=paragraphs[index-1],end=Math.min(b.text.length,500);
      const linked=end&&resolveLink(db,owner,{kind:'note',space,note,revision,block:b.id,start:0,end});
      if(linked)prior={block:b.id,text:linked.hit.excerpt.match};
    }
  }
  return {proofs,prior};
}
function explain(db:Database,owner:string,v:LectureMarker,at:number) {
  const m=material(db,owner,v);
  if(m.problem){invalidate(v,m.problem);return}
  const value=teach(m.proofs,v.value.question,v.edition+1,at,m.prior);
  if(!value){
    v.state='attention';v.lesson=undefined;
    v.problem=!v.value.question?'What was unclear? Add your question.':
      !m.proofs.length?'Select a readable slide, passage or corrected transcript. A page number or ink alone cannot supply the missing words.':
      'I couldn’t support that step from the selected words. Choose a definition, a worked rule or a clearer passage.';
    return;
  }
  v.edition=value.edition;v.lesson=value;v.state='ready';v.problem=undefined;
}
function invalidate(v:LectureMarker,reason:string) {
  v.problem=reason;v.state='changed';v.lesson=undefined;
}
export function cleanLectures(db:Database,owner:string) {
  const notes=new Map<string,Note>();
  for(const row of db.all<{detail:string}>(`SELECT detail FROM lecture_markers WHERE owner=? AND state NOT IN ('changed','trash')`,owner)) {
    const s=JSON.parse(row.detail) as Saved,v=s.item;
    let n=notes.get(v.note);
    if(!n)n=currentNote(db,owner,v.space,v.note);
    if(n)notes.set(v.note,n);
    const check=material(db,owner,v,n);
    if(check.problem||(v.lesson?.prior&&!check.prior)) {
      invalidate(v,check.problem??'An earlier passage changed. Check it before continuing.');
      v.version++;v.updated=Date.now();save(db,owner,s);db.bump(owner);
    }
  }
}
export function lectureList(db:Database,owner:string) {
  return db.all<{detail:string}>(`SELECT l.detail FROM lecture_markers l JOIN notes n ON l.owner=n.owner AND n.space=l.space AND n.id=l.note
    LEFT JOIN project_settings p ON p.owner=l.owner AND p.space=l.space WHERE l.owner=? AND n.deleted=0 AND coalesce(p.state,'active')='active'
    ORDER BY l.rowid DESC`,owner).map(row=>{
      const {item:v}=JSON.parse(row.detail) as Saved;
      if(v.state==='changed'||v.state==='trash'){v.lesson=undefined;v.transcripts=undefined;v.value.transcript=undefined}
      return v;
    });
}
export function readLesson(db:Database,owner:string,space:string,id:string,edition:number) {
  const v=stored(db,owner,id)?.item;
  if(!v||v.space!==space||!v.lesson||v.edition!==edition||v.state==='trash'||material(db,owner,v).problem)return;
  return v;
}
function rememberTranscript(v:LectureMarker,previous?:MarkerValue) {
  const {transcript,time}=v.value;
  if(transcript&&(transcript!==previous?.transcript||time!==previous.time||
      v.value.before!==previous.before||v.value.after!==previous.after||
      v.value.audio?.file!==previous.audio?.file||v.value.audio?.revision!==previous.audio?.revision)) {
    v.transcripts=[...v.transcripts??[],{at:v.updated,text:transcript,time}].slice(-10);
  }
}
export function changeLecture(db:Database,client:Session,request:LectureRequest,receipt:Receipt):Receipt {
  const {space,note,owner,command:c}=request;
  if(client.owner!==owner||client.label==='Web')missing();
  requireActive(db,owner,space);
  const now=receipt.at;
  const noteNow=currentNote(db,owner,space,note);
  if(!noteNow)missing();
  let s=stored(db,owner,c.marker);
  if(s&&(s.item.space!==space||s.item.note!==note))missing();
  if((s?.item.version??0)!==c.version)stale();
  const done=(version:number)=>({...receipt,space,note,lecture:c.marker,lectureVersion:version});
  if(!s) {
    if(c.kind!=='save'||c.version!==0)missing();
    if(db.one("SELECT 1 FROM operations WHERE owner=? AND json_extract(receipt,'$.lecture')=?",owner,c.marker))stale();
    const count=db.one<{n:number}>('SELECT count(*) n FROM lecture_markers WHERE owner=?',owner)!.n;
    if(count>=200)throw new CarryError(409,'limit','Clear an older lecture marker or keep this one on the device.');
    s={history:[],item:{id:c.marker,space,note,value:c.value,version:0,created:now,updated:now,
      state:'saved',original:c.value.question,attempts:[],edition:0,undo:false}};
  }
  const v=s.item;
  if(v.state==='trash'&&c.kind!=='restore'&&c.kind!=='erase')stale();
  if(v.state!=='trash'&&(c.kind==='restore'||c.kind==='erase'))stale();
  const reset=()=>{v.state='saved';v.lesson=undefined;v.problem=undefined};
  v.updated=now;
  switch(c.kind) {
    case 'save':{
      const previous=v.version?v.value:undefined;
      if(previous)s.history.push({value:previous});
      v.value=c.value;reset();
      if(!v.original)v.original=c.value.question;
      rememberTranscript(v,previous);
      const status=material(db,owner,v,noteNow);
      if(status.problem)throw new CarryError(409,'changed',status.problem);
      if(c.explain)explain(db,owner,v,now);
      break;
    }
    case 'merge':{
      const peer=stored(db,owner,c.other);
      if(!peer||peer.item.id===v.id||peer.item.note!==note||peer.item.space!==space||peer.item.version!==c.otherVersion||
        peer.item.state==='trash'||peer.item.value.revision!==v.value.revision||material(db,owner,v).problem||material(db,owner,peer.item).problem)stale();
      const text=[v.value.question,peer.item.value.question].filter(Boolean).join('\n');
      if(text.length>1000)throw new CarryError(409,'limit','Shorten the two questions before combining them.');
      peer.item.state='trash';peer.item.merged=v.id;peer.item.updated=now;peer.item.version++;
      save(db,owner,peer);
      s.history.push({value:v.value,other:{id:peer.item.id,version:peer.item.version}});
      v.value={...v.value,question:text};reset();break;
    }
    case 'undo':{
      const frame=s.history.pop();if(!frame)stale();
      if(frame.other) {
        const other=stored(db,owner,frame.other.id);
        if(other&&other.item.version===frame.other.version&&other.item.merged===v.id) {
          other.item.state='saved';other.item.merged=undefined;other.item.lesson=undefined;
          other.item.updated=now;other.item.version++;save(db,owner,other);
        }
      }
      v.value=frame.value;reset();break;
    }
    case 'trash':v.state='trash';v.lesson=undefined;break;
    case 'restore':v.merged=undefined;reset();break;
    case 'erase':db.run('DELETE FROM lecture_markers WHERE owner=? AND id=?',owner,v.id);return done(v.version+1);
    case 'explain':explain(db,owner,v,now);break;
    case 'answer':{
      const step=v.lesson;
      if(!step||step.edition!==c.edition||material(db,owner,v).problem)stale();
      if(v.attempts.length>=100)throw new CarryError(409,'limit','Start a fresh marker to keep the earlier attempts.');
      const outcome=checkAnswer(c.answer,step.expected,step.check);
      v.attempts.push({answer:c.answer,edition:c.edition,at:now,operation:receipt.operation,outcome,
        feedback:outcome==='correct'?'This matches the check. Try a different example before moving on.':
          outcome==='compare'?'Compare your answer with the source. It needs a human check.':
          'Revisit the prerequisite and work through the example before trying again.'});
      v.state=outcome==='correct'?'answered':'ready';break;
    }
  }
  v.version++;save(db,owner,s);return done(v.version);
}
