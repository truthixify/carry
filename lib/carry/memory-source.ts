import type {Database} from './database.ts';
import type {Note} from './contract.ts';
import {canonical,isText} from './document.ts';
import {digest} from './identity.ts';
import {excerpt,type Hit,type SourceSpot} from './navigation.ts';
import {searchWorkspace} from './workspace-search.ts';
import {latestText,type Thread} from './sharing.ts';
import type {EvidenceRef} from './evidence.ts';
import type {SourceDetails,SourceMeta} from './sources.ts';
import type {MemoryFact,MemoryLink,MemoryPolicy,MemoryResult} from './memory.ts';

export function readMemoryPolicy(db:Database,owner:string):MemoryPolicy {
  const v=db.one<{detail:string}>('SELECT detail FROM memory_policy WHERE owner=?',owner);
  return v?JSON.parse(v.detail):{version:0,paused:false,excluded:[],preferences:[],facts:[]};
}

export function allowedSpace(db:Database,owner:string,space:string) {
  return db.one<{title:string}>(`SELECT s.title FROM spaces s LEFT JOIN project_settings p ON p.owner=s.owner AND p.space=s.id
    WHERE s.owner=? AND s.id=? AND coalesce(p.state,'active')='active'`,owner,space);
}
type Fresh={hit:Omit<Hit,'excerpt'>;text:string;original?:{meta:SourceMeta;line:SourceDetails['locations'][number]}};
// Resolve the current original on every use. Even a matching vector never supplies
// a title, an excerpt, an access decision or the location to open.
function current(db:Database,owner:string,link:MemoryLink):Fresh|undefined {
  const space=link.space,scope=allowedSpace(db,owner,space);
  if(!scope)return;
  const common={project:scope.title,archived:false,space};
  if(link.kind==='file'){
    const row=db.one<{meta:string;details:string}>(`SELECT v.meta,v.details FROM source_files f JOIN source_versions v
      ON f.owner=v.owner AND f.id=v.file AND f.revision=v.revision
      WHERE f.owner=? AND f.space=? AND f.access='active' AND f.id=? AND f.revision=?`,
      owner,space,link.file,link.revision);
    if(!row)return;
    const m=JSON.parse(row.meta) as SourceMeta;
    const line=(JSON.parse(row.details) as SourceDetails).locations[link.part];
    if(!line?.text)return;
    const {file,revision,part,start,end}=link;
    return {hit:{...common,kind:'file',file,fileRevision:revision,title:m.name,at:m.capturedAt,
      where:[line.heading,line.label].filter(Boolean).join(' · '),source:{file,revision,part,start,end}},text:line.text,original:{meta:m,line}};
  }
  const row=db.one<{content:string}>(`SELECT v.content FROM notes n JOIN versions v
    ON n.owner=v.owner AND n.id=v.note AND n.revision=v.revision
    WHERE n.owner=? AND n.space=? AND n.id=? AND n.deleted=0 AND n.revision=?`,
    owner,space,link.note,link.revision);
  if(!row)return;
  const note=JSON.parse(row.content) as Note;
  const basic={...common,note:note.id,revision:note.revision,title:note.title||'Untitled note',at:note.updatedAt};
  let block:string;
  if(link.kind==='comment') {
    const saved=db.one<{detail:string}>('SELECT detail FROM feedback_threads WHERE owner=? AND note=? AND id=?',owner,link.note,link.thread);
    const t:Thread|undefined=saved&&JSON.parse(saved.detail);
    if(!t||t.space!==space||t.version!==link.version||t.anchor.detached||t.resolved)return;
    const m=t.messages.find(v=>v.id===link.message);
    if(!m)return;
    block=t.anchor.block;
    if(!validEvidence(db,owner,space,note.id,block))return;
    return {hit:{...basic,at:m.corrections?.at(-1)?.at??m.imported?.when??m.at,kind:'comment',thread:t.id,block,message:m.id,
      threadVersion:t.version,start:t.anchor.start,end:t.anchor.end,where:m.imported?m.imported.label+' · '+m.imported.origin:'Discussion'},text:latestText(m)};
  }
  block=link.block;
  const paragraphs=note.blocks.filter(isText);
  const at=paragraphs.findIndex(b=>b.id===block);
  if(at<0||!validEvidence(db,owner,space,note.id,block))return;
  return {hit:{...basic,kind:'note',block,start:link.start,end:link.end,where:'Paragraph '+(at+1)},text:paragraphs[at].text};
}
function validEvidence(db:Database,owner:string,space:string,note:string,block:string) {
  return !db.one(`SELECT 1 FROM evidence_claims e LEFT JOIN source_files f ON e.owner=f.owner AND f.id=e.file AND f.space=e.space
    WHERE e.owner=? AND e.space=? AND e.note=? AND json_extract(e.detail,'$.block')=? AND
    (f.access IS NOT 'active' OR json_extract(e.detail,'$.current') IS NOT f.revision
    OR json_extract(e.detail,'$.state') NOT IN ('valid','kept'))`,owner,space,note,block);
}
function result(v:Fresh,owner:string,link:MemoryLink,reason:string,limit=1200):MemoryResult|undefined {
  if(link.end>v.text.length||link.start<0||link.end<=link.start||link.end-link.start>limit)return;
  const chosen=v.text.slice(link.start,link.end);
  if(!chosen.trim()||!chosen.isWellFormed())return;
  const proof=digest(canonical({owner,link,text:chosen}));
  return {hit:{...v.hit,excerpt:excerpt(v.text,link.start,link.end,85)},link,proof,reason};
}
export function resolveLink(db:Database,owner:string,link:MemoryLink) {
  const v=current(db,owner,link);
  return v&&result(v,owner,link,'Saved from a current source');
}
// Lecture selections have a different size limit from pinned memories.
// Use the same live permissions, evidence and exact revision checks.
export function lecturePassage(db:Database,owner:string,link:Extract<MemoryLink,{kind:'note'}>) {
  const value=current(db,owner,link);
  return value&&result(value,owner,link,'Lecture passage',4000)?.hit;
}
export function authorizedFact(db:Database,owner:string,p:MemoryPolicy,f:MemoryFact,now=Date.now()) {
  if(p.excluded.includes(f.link.space)||f.expires<=now)return;
  const v=resolveLink(db,owner,f.link);
  return v?.proof===f.proof ? {...v,fact:f.id}:undefined;
}
// The search result contributes a location, never source text. Re-read
// the original at submission, approval and application. A saved result
// must still be allowed while the user is deciding whether to cite it.
export function answerCitation(db:Database,owner:string,space:string,
    support:{source:SourceSpot;proof:string;fact?:string}):EvidenceRef|undefined {
  const policy=readMemoryPolicy(db,owner);
  if(policy.excluded.includes(space))return;
  const {source,proof,fact}=support;
  const link={kind:'file' as const,space,...source};
  if(fact&&!policy.facts.some(f=>f.id===fact&&f.expires>Date.now()&&f.proof===proof&&
    canonical(f.link)===canonical(link)))return;
  const v=current(db,owner,link);
  if(!v?.original||result(v,owner,link,'')?.proof!==proof)return;
  const {meta,line}=v.original;
  if(!['text','markdown','pdf'].includes(meta.kind))return;
  const at=meta.kind==='pdf'?'page':'line';
  const number=line[at];
  if(!number||number<1||(line.heading?.length??0)>2000)return;
  return {file:source.file,revision:source.revision,capturedAt:meta.capturedAt,
    position:{kind:'passage',at,number,start:source.start,end:source.end,...line.heading&&{heading:line.heading}}};
}

function fromHit(h:Hit):MemoryLink|undefined {
  const {space,note,revision,block,source,thread,message,threadVersion}=h;
  const span={space,start:h.start ?? 0,end:h.end ?? 1};
  if(h.kind==='note'&&note&&revision&&block)return {...span,kind:'note',note,revision,block};
  if(h.kind==='file'&&source)return {space,kind:'file',...source};
  if(h.kind==='comment'&&note&&revision&&thread&&message&&threadVersion)
    return {...span,kind:'comment',note,revision,thread,message,version:threadVersion};
}
function key(link:MemoryLink) {
  return link.kind==='note'?link.note+link.block:link.kind==='file'?link.file+':'+link.part:link.thread+link.message;
}
export function rankResults(values:MemoryResult[]) {
  const ordered=values.sort((a,b)=>Number(!!b.fact)-Number(!!a.fact)||b.hit.at-a.hit.at||(b.score??0)-(a.score??0));
  const bySource=new Map<string,MemoryResult>();
  for(const v of ordered)if(!bySource.has(key(v.link)))bySource.set(key(v.link),v);
  // Keep a result from every selected project before filling with newer passages.
  const unique=[...bySource.values()],first=new Map<string,MemoryResult>();
  for(const v of unique)if(!first.has(v.link.space))first.set(v.link.space,v);
  const results=[...new Set([...first.values(),...unique])].slice(0,30);
  const clarify=first.size>1?'Several projects match. Choose the project before using an answer.':
    results.length>1?'Compare these dated passages. If the instructions disagree, choose which one applies.':undefined;
  return {results,clarify};
}
export function exactMemory(db:Database,owner:string,p:MemoryPolicy,spaces:string[],query:string) {
  const results:MemoryResult[]=[];
  let more=false;
  const q=query.replace(/^"(.+)"$/u,'$1');
  const expression=new RegExp(q.replace(/[.*+?^\${}()|[\]\\]/g,'\\$&'),'iu');
  const saved=new Map(p.facts.map(f=>[f.proof,f.id]));
  for(const space of spaces) {
    if(p.excluded.includes(space)||!allowedSpace(db,owner,space))continue;
    const page=searchWorkspace(db,{action:'searchWorkspace',owner,kind:'all',scope:'active',spaces:[space],query});
    more||=page.more||page.notices.length>0;
    for(const hit of page.hits) {
      const link=fromHit(hit);
      if(!link)continue;
      const v=current(db,owner,link);
      if(!v)continue;
      const part=expression.exec(v.text);
      if(!part?.[0])continue;
      const left=Math.max(0,part.index-180),right=Math.min(v.text.length,part.index+part[0].length+180);
      link.start=left+(left>0&&/[\uDC00-\uDFFF]/.test(v.text[left])?1:0);
      link.end=right-(right<v.text.length&&/[\uD800-\uDBFF]/.test(v.text[right-1])?1:0);
      const match=result(v,owner,link,'Exact words in a current source');
      if(!match)continue;
      match.fact=saved.get(match.proof);
      if(match.fact)match.reason='Saved passage · exact match';
      results.push(match);
    }
  }
  return {...rankResults(results),notice:!results.length?'No current passage matched. Try different words or a different project.':
    more?'Some files are unavailable or there are more matches. Narrow your search.':undefined};
}
