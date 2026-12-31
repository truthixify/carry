import type {Database} from './database.ts';
import type {Session} from './identity.ts';
import type {Receipt} from './contract.ts';
import {requireActive} from './library-store.ts';
import {CarryError,missing,stale} from './problem.ts';
import {canonical} from './document.ts';
import {calendarInstant,scheduledStamp,type CalendarEntry} from './calendar.ts';
import {resolveLink} from './memory-source.ts';
import {readLesson} from './lecture-store.ts';
import {teach,checkAnswer} from './teaching.ts';
import {loopCases,checkLoop,type ExamReference,type PracticeRequest,type PracticeSource,type PracticeCard,
        type PracticeAttempt,type Round} from './practice.ts';

type Row={detail:string};
type Saved={item:PracticeCard;paused:boolean};
type Source={title:string;where:string;text:string;question:string;revision:number};
const day=86_400_000;
function stored(db:Database,owner:string,id:string) {
  const row=db.one<Row>('SELECT detail FROM practice_cards WHERE owner=? AND id=?',owner,id);
  return row&&JSON.parse(row.detail) as Saved;
}
function persist(db:Database,owner:string,s:Saved) {
  const v=s.item;
  const data=JSON.stringify(s);
  if(Buffer.byteLength(data)>320_000)throw new CarryError(409,'full','Keep the earlier practice and start another card.');
  db.run(`INSERT INTO practice_cards VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(owner,id) DO UPDATE SET
    version=excluded.version,state=excluded.state,due=excluded.due,detail=excluded.detail`,
    owner,v.id,v.space,v.note,v.version,v.state,v.next,data);
}
function sourceNow(db:Database,owner:string,space:string,note:string,src:PracticeSource):Source|undefined {
  if(src.kind==='lecture'){
    const marker=readLesson(db,owner,space,src.marker,src.edition);
    if(!marker?.lesson||marker.note!==note||src.mistake&&!marker.attempts.some(a=>
      a.operation===src.mistake&&a.edition===src.edition&&a.outcome==='missed'))return;
    return {title:marker.value.title,text:marker.lesson.source.text,where:marker.lesson.source.location,
      question:marker.value.question,revision:marker.value.revision};
  }
  const current=resolveLink(db,owner,{...src,kind:'note',space,note});
  if(!current)return;
  return {title:current.hit.title,where:current.hit.where,text:current.hit.excerpt.match,question:'Explain this step.',revision:src.revision};
}
function examTime(db:Database,owner:string,space:string,exam:ExamReference) {
  const row=db.one<{data:string}>('SELECT data FROM calendar_entries WHERE owner=? AND space=? AND id=? AND version=?',
    owner,space,exam.entry,exam.version);
  if(!row)return;
  const e=JSON.parse(row.data) as CalendarEntry;
  const at=scheduledStamp(e,exam.index);
  const exception=e.exceptions.find(x=>x.index===exam.index)?.value;
  const value=exception??e.segments.findLast(x=>x.index<=exam.index)?.value;
  const outcome=e.history.findLast(x=>x.index===exam.index)?.status;
  if(e.removed||!at||!value||value.kind!=='exam'||value.private||outcome&&outcome!=='open')return;
  const instant=calendarInstant(exception?.start??at,true);
  return Number.isFinite(instant)?instant:undefined;
}
function useExam(db:Database,owner:string,v:PracticeCard,exam?:ExamReference) {
  const time=exam&&examTime(db,owner,v.space,exam);
  if(exam&&!time)stale();
  v.exam=exam;v.deadline=time;
}
function generated(v:PracticeCard,src:Source,number:number):Round {
  const basic={number,edition:v.edition};
  if(v.style==='loop'){
    if(!/\b(for|while|sum|loop|array|list|indices|index|traversal|element)\b/i.test(src.text))
      throw new CarryError(422,'context','Choose a passage about a loop or an array for Second Try.');
    return {...basic,concept:'Include the last element',origin:'controlled',check:'loop',tests:loopCases(number),
      prompt:'Sum every number in the array. Choose the start, stopping boundary and update. Empty arrays should return zero.',
      expected:'Start at index 0. Continue while index < count. Add the current value.',
      explanation:'The last valid index is count − 1. An exclusive upper bound of count visits it once. Starting at zero also covers a single element.'};
  }
  const step=teach([{kind:'passage',text:src.text,location:src.where}],src.question,number,0);
  if(step&&(v.style!=='exercise'||step.check==='numeric')) {
    return {...basic,concept:step.concept,prompt:step.prompt,expected:step.expected,
      explanation:step.explanation,example:step.example,check:step.check,origin:'generated'};
  }
  if(v.style==='exercise')throw new CarryError(422,'context','Choose a passage with a supported worked rule, such as a mean or percentage.');
  const text=src.text.split(/(?<=[.?!])\s+|\n/u).find(x=>x.length>10&&x.length<=800);
  const terms=text?.match(/[\p{L}]{4,}|\d+(?:\.\d+)?/gu)?.filter(w=>!['this','then','that','what','when','their','there','will','from','with'].includes(w.toLowerCase()));
  if(!text||!terms?.length)throw new CarryError(422,'context','Choose a complete passage or add your own question to the lecture.');
  const choices=[...new Set(terms)].sort((a,b)=>b.length-a.length);
  const expected=choices[(number-1)%choices.length];
  return {...basic,concept:'Recall · '+src.title.slice(0,120),origin:'generated',check:'words',expected,
    prompt:'Complete the original sentence. '+text.replaceAll(expected,'____'),
    explanation:'Compare the missing term with the original sentence in '+src.where+'.'};
}
function status(db:Database,owner:string,s:Saved,now:number) {
  const v=s.item,source=sourceNow(db,owner,v.space,v.note,v.source);
  v.problem=undefined;
  if(!source||source.revision!==v.revision||v.excerpt!==source.text){
    v.state='changed';v.problem='The source changed or is unavailable. Check the new passage before practicing.';return;
  }
  if(s.paused){v.state='excluded';return}
  if(v.exam&&v.deadline!==examTime(db,owner,v.space,v.exam)){
    v.state='reviewExam';v.problem='The exam changed. Confirm the new date or unlink the exam.';return;
  }
  if(v.deadline&&now>=v.deadline){v.state='expired';v.problem='The exam has passed. Choose another or unlink it.';return}
  v.state='active';
}
export function cleanPractice(db:Database,owner:string,now=Date.now()) {
  for(const row of db.all<Row>("SELECT detail FROM practice_cards WHERE owner=? AND state!='changed'",owner)){
    const saved=JSON.parse(row.detail) as Saved,old=saved.item.state;
    status(db,owner,saved,now);
    if(old!==saved.item.state){saved.item.version++;saved.item.updated=now;persist(db,owner,saved);db.bump(owner)}
  }
}
export function practiceList(db:Database,owner:string) {
  return db.all<Row>(`SELECT c.detail FROM practice_cards c JOIN notes n ON n.owner=c.owner AND n.space=c.space AND n.id=c.note
    LEFT JOIN project_settings p ON p.owner=c.owner AND p.space=c.space WHERE c.owner=? AND n.deleted=0
    AND coalesce(p.state,'active')='active' ORDER BY c.due,c.rowid`,owner).map(row=>{
      const {item:v}=JSON.parse(row.detail) as Saved;
      if(v.state==='changed') {
        v.title='Check material';v.excerpt=undefined;v.round=undefined;v.where=undefined;
        for(const a of v.attempts){a.expected=undefined;a.prompt=undefined}
        for(const a of v.history){a.expected=undefined;a.prompt=undefined}
      }
      return v;
    });
}
function useSource(db:Database,owner:string,v:PracticeCard,source:PracticeSource) {
  if(source.kind==='lecture'&&db.one(`SELECT id FROM practice_cards WHERE owner=? AND space=? AND note=? AND id!=?
    AND json_extract(detail,'$.item.source.marker')=? AND json_extract(detail,'$.item.source.edition')=?
    AND json_extract(detail,'$.item.style')=?`,owner,v.space,v.note,v.id,source.marker,source.edition,v.style))
    throw new CarryError(409,'exists','This lecture check is already in Practice.');
  const current=sourceNow(db,owner,v.space,v.note,source);
  if(!current)stale();
  v.source=source;v.revision=current.revision;v.excerpt=current.text;v.where=current.where;v.title=current.title;
  v.edition++;v.round=generated(v,current,source.kind==='lecture'?source.edition+1:v.edition);
  v.streak=0;v.mastered=false;
}
function move(v:PracticeCard,now:number,delay:number,reason:string) {
  const cap=v.deadline===undefined?Infinity:Math.max(now,v.deadline-60_000);
  v.next=Math.min(now+delay,cap);
  v.reason=reason+(v.next<now+delay?' Brought forward before your exam.':'');
}
function grade(v:PracticeCard,src:Source,a:PracticeAttempt,now:number) {
  const r=v.round!;
  const ok=a.outcome==='correct',review=a.outcome==='compare';
  const prior=v.attempts.at(-2);
  const distinct=r.origin==='controlled'?prior?.round!==r.number:
    r.origin==='generated'&&prior?.prompt!==r.prompt;
  v.streak=ok?(distinct?v.streak+1:1):0;
  v.mastered=ok&&v.streak>=2&&prior?.edition===a.edition&&!a.judged&&!prior.judged&&
    prior.outcome==='correct'&&distinct;
  a.feedback=review?'Compare with the expected answer and decide. No progress is inferred.':
    ok?(v.mastered?'Two different examples checked correctly.':'Correct. Try a fresh example to check recall.'):
    r.check==='loop'?'Compare the last visited index against the final valid index. Check the one-element case first.':
    'Compare with the source and try a new example.';
  const delay=review?0:!ok?10*60_000:v.mastered?Math.min(21,2**Math.min(v.streak,5))*day:
    (v.difficulty==='stretch'?6:v.difficulty==='standard'?12:24)*3_600_000;
  move(v,now,delay,review?'Check the ambiguous answer first.':!ok?'A missed check returns in ten minutes.':
    v.mastered?'Two distinct examples checked. Review again after a longer interval.':'Check a fresh example after a break.');
  if(!review)v.round=r.origin==='edited'?{...r,number:r.number+1}:generated(v,src,r.number+1);
}
function make(db:Database,owner:string,space:string,note:string,c:Extract<PracticeRequest['command'],{kind:'make'}>,now:number):Saved {
  if(stored(db,owner,c.card)||db.one("SELECT 1 FROM operations WHERE owner=? AND json_extract(receipt,'$.practice')=?",owner,c.card))stale();
  if(db.one<{count:number}>('SELECT count(*) count FROM practice_cards WHERE owner=?',owner)!.count>=200)
    throw new CarryError(409,'limit','Remove an older practice item to make room.');
  const item:PracticeCard={id:c.card,space,note,version:0,created:now,updated:now,source:c.source,style:c.style,
    difficulty:c.difficulty,state:'active',revision:0,title:'',edition:0,attempts:[],streak:0,mastered:false,
    next:now,reason:'Prepared from the selected material.',history:[]};
  useSource(db,owner,item,c.source);
  useExam(db,owner,item,c.exam);
  return {item,paused:false};
}
export function changePractice(db:Database,client:Session,req:PracticeRequest,info:Receipt):Receipt {
  const {owner,space,note,command:c}=req;
  if(client.owner!==owner||client.label==='Web')missing();
  requireActive(db,owner,space);
  const now=info.at,s=c.kind==='make'?make(db,owner,space,note,c,now):stored(db,owner,c.card);
  if(!s||s.item.space!==space||s.item.note!==note)missing();
  const v=s.item;
  if(c.version!==v.version)stale();
  const receipt={...info,space,note,practice:c.card,practiceVersion:v.version+1};
  const r=v.round;
  const active=()=>{if(v.state!=='active'||!r)stale()};
  switch(c.kind) {
    case 'make':break;
    case 'forget':db.run('DELETE FROM practice_cards WHERE owner=? AND id=?',owner,c.card);return receipt;
    case 'refresh':
      if(r&&v.state!=='changed')v.history.push({at:now,action:'Previous question',next:v.next,edition:r.edition,prompt:r.prompt,expected:r.expected});
      if(v.state==='changed'){
        for(const a of v.attempts){a.prompt=undefined;a.expected=undefined}
        for(const h of v.history){h.prompt=undefined;h.expected=undefined}
      }
      useSource(db,owner,v,c.source);move(v,now,0,'New source confirmed. Check it again.');break;
    case 'exam':useExam(db,owner,v,c.exam);move(v,now,Math.max(0,v.next-now),'Your exam selection changed.');break;
    case 'exclude':s.paused=c.excluded;move(v,now,Math.max(0,v.next-now),c.excluded?'Removed from the queue.':'Returned to the queue.');break;
    case 'postpone':case 'skip':
      active();
      if(c.kind==='postpone'&&v.deadline&&now+c.minutes*60_000>=v.deadline)throw new CarryError(409,'late','Choose a time before the exam.');
      move(v,now,c.kind==='skip'?day:c.minutes*60_000,c.kind==='skip'?'Skipped until the next day.':'Postponed by you.');break;
    case 'edit':
      active();
      if(!r||r.check==='loop')stale();
      v.edition++;
      v.history.push({at:now,action:'Previous question',next:v.next,edition:r.edition,prompt:r.prompt,expected:r.expected});
      v.round={concept:c.concept,edition:v.edition,number:1,prompt:c.prompt,expected:c.expected,origin:'edited',check:'words',
        explanation:'Your corrected question. Compare it with the current source.'};
      v.difficulty=c.difficulty;v.mastered=false;v.streak=0;move(v,now,0,'Edited by you. Earlier attempts are preserved.');break;
    case 'answer':{
      active();
      if(!r||r.number!==c.round||v.attempts.length>=100||v.attempts.at(-1)?.outcome==='compare'&&v.attempts.at(-1)?.edition===v.edition)stale();
      const src=sourceNow(db,owner,space,note,v.source);
      if(!src||!r)stale();
      const a:PracticeAttempt={id:info.operation,at:now,seconds:c.seconds,edition:v.edition,round:r.number,choice:c.choice,
        outcome:'compare',prompt:r.prompt,expected:r.expected,feedback:''};
      if(c.choice.kind==='loop'&&r.check==='loop'){
        a.checks=checkLoop(c.choice.program,c.round);
        a.outcome=a.checks.every(v=>v.expected===v.actual)?'correct':'missed';
      }else if(c.choice.kind==='text'&&r.check!=='loop'){
        a.outcome=checkAnswer(c.choice.text,r.expected,r.check);
        if(r.origin==='edited'&&a.outcome==='missed')a.outcome='compare';
      }else stale();
      v.attempts.push(a);grade(v,src,a,now);break;
    }
    case 'judge':{
      active();
      const a=v.attempts.at(-1),src=sourceNow(db,owner,space,note,v.source);
      if(!src||!r||a?.id!==c.attempt||a.outcome!=='compare'||a.edition!==v.edition)stale();
      a.outcome=c.outcome;a.judged=now;grade(v,src,a,now);break;
    }
  }
  v.version++;v.updated=now;
  status(db,owner,s,now);
  v.history.push({at:now,action:v.reason,next:v.next,edition:v.edition});
  v.history=v.history.slice(-80);
  persist(db,owner,s);return receipt;
}
