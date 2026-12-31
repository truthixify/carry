import { lockLocal,requireOnline } from './offline-archive';
import { safeDestination } from '../../lib/carry/contract';
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { type Block, type Account, type Request, type Review, type Reply, type Write, editable, firstText, maxBody } from '../../lib/carry/contract';
import type { Decision, DecisionCommand, DecisionRequest } from '../../lib/carry/decisions';
import type { SourceSpot } from '../../lib/carry/navigation';
import { forgetClip,holdClip,listClips,listenClips,pendingClip,type PendingClip } from './clip-queue';
import { enqueue, forgetWithdrawal, queued, withdrawal } from './withdrawals';
import { CarryError } from '../../lib/carry/problem';
import type { ProjectChange } from '../../lib/carry/projects';
import { isText, replaceText, trackPassages, type DocumentCommand, textSummary, visibleBlocks, visibleSheetIDs } from '../../lib/carry/document';
import { call } from '../carry-client';
import { afterReceipt, recoveredWrite, forget, loadDrafts, persist, readDraft, sameText, savePaused, windowID, type Draft, type Journal, type Selection } from './drafts';

export type Panel='offline'|'portable'|'portableExport'|'sessions'|'find'|'clips'|'savePlace'|'resume'|'reading'|'sharing'|'invite'|'feedback'|'navigation'|'space'|'devices'|'discard'|'review'|'history'|'remove'|'signout'|'pending'|'rename'|'project'|'filing'|'shelf'|'decisions'|'sources';
export type SourcePage={space:string;file?:string;revision?:string;upload?:File;find?:string};
export type ReviewFilter='Review'|'Alerts'|'Archive'|'Results';
const id=()=>crypto.randomUUID();
const path=(doc?:string)=>doc?'/app/'+doc:'/app';
function destination() {
  const url=new URL(safeDestination(location.pathname+location.search),location.origin);
  const note=url.pathname.split('/')[2];
  const question=url.searchParams.get('question')??undefined;
  const revision=Number(url.searchParams.get('revision'))||undefined;
  const project=url.searchParams.get('space')??undefined;
  return {note,question,revision,project};
}
export function returnToLogin() {
  window.location.replace('/login?next='+encodeURIComponent(safeDestination(location.pathname+location.search)));
}

export function useDesk(start:Account, initial?:string) {
  const [data,setData]=useState(start);
  const [clips,setClips]=useState<PendingClip[]>([]);
  const [storageUnavailable,setStorageUnavailable]=useState(false);
  const clipIndex=useRef<PendingClip[]>([]);
  const [findQuery,setFindQuery]=useState('');
  const [reading,setReading]=useState<{space:string;source:SourceSpot}>();
  const [marker,setMarker]=useState<string>();
  const [follow,setFollow]=useState<{note:string;revision:number;range:Selection}>();
  const cursor=useRef<{note:string;revision:number;range:Selection}|undefined>(undefined);
  const [doc,setDoc]=useState(initial);
  const [linked,setLinked]=useState(destination);
  const [sessionPage,setSessionPage]=useState<{job?:string;file?:string}>({});
  const [sourcePage,setSourcePage]=useState<SourcePage>();
  const [focus,setFocus]=useState(()=>!initial?linked.project:undefined);
  const project=data.spaces.find(s=>s.id===focus);
  const [windowId]=useState(windowID);
  const [drafts,setDrafts]=useState(()=>loadDrafts(start.owner));
  const localFor=useCallback((items:Draft[],note?:string)=>{
    const matches=items.filter(d=>d.write.note===note);
    return matches.find(d=>d.window===windowId) ??
      (matches.length===1 && savePaused(matches[0],start.device) ? matches[0] : undefined);
  },[windowId,start.device]);
  const [draft,setDraft]=useState<Draft|undefined>(()=>localFor(drafts,initial));
  const [panel,setPanel]=useState<Panel|undefined>(()=>linked.question?'feedback':
    linked.revision&&start.notes.some(n=>n.id===initial)?'history':undefined);
  useEffect(()=>{
    if(!linked.question&&!linked.revision) return;
    if(linked.question&&panel==='feedback'||linked.revision&&panel==='history') return;
    if(location.pathname===path(linked.note)) history.replaceState(null,'',path(linked.note));
    setLinked(destination());
  },[linked,panel]);
  const [problem,setProblem]=useState('');
  const [online,setOnline]=useState(start.cursor!=='offline'&&navigator.onLine);
  const [paused,setPaused]=useState(false);
  const [checkedAt,setCheckedAt]=useState(()=>Date.now());
  const [durable,setDurable]=useState(true);
  const [busy,setBusy]=useState(false);
  const [expired,setExpired]=useState(false);
  const [reviewID,setReviewID]=useState<string>();
  const [decisionID,selectDecision]=useState<string>();
  const [filter,setFilter]=useState<ReviewFilter>('Review');
  const [cancellations,setCancellations]=useState(()=>queued(start));
  const [spaceID,setSpaceID]=useState(start.spaces[0]?.id);
  const opener=useRef<HTMLElement|null>(null);
  const showReader=useRef<((source?:{file:string;revision:string})=>void)|undefined>(undefined);
  const reader=useRef(false);
  const sending=useRef(false);
  const generation=useRef(0);
  const suspended=useRef(false);
  const latest=useRef(data);
  const latestDraft=useRef(draft);
  latestDraft.current=draft;
  const titleInput=useRef<HTMLInputElement>(null);
  const textInput=useRef<HTMLTextAreaElement>(null);
  const opening=useRef<{note:string;selection?:number}|undefined>(undefined);
  // Place the cursor when the editor mounts. A later frame can steal it back after the user starts typing.
  useLayoutEffect(()=>{
    const target=opening.current;
    if(!target || target.note!==doc) return;
    opening.current=undefined;
    if(target.selection===undefined) titleInput.current?.focus();
    else textInput.current?.setSelectionRange(target.selection,target.selection);
  });
  const current=data.notes.find(n=>n.id===doc);
  const space=data.spaces.find(s=>s.id===(draft?.write.space ?? current?.space ?? focus ?? spaceID));
  const selectedSpace=data.spaces.find(s=>s.id===spaceID);
  const review=data.reviews.find(r=>r.id===reviewID) ?? data.reviews.find(r=>r.write.note===doc) ?? data.reviews[0];
  const stale=!!draft && draft.write.base>0 && draft.write.base!==current?.revision;
  const localTitle=draft?.write.title??current?.title??'';
  const localText=draft?.write.text??(current ? firstText(current):'');
  const primary=draft?.write.block??(current&&editable(current)?.id);
  const blocks=draft?.write.blocks??current?.blocks.map(b=>b.id===primary?replaceText(b,localText):b)??
    (primary?[{id:primary,kind:'text',text:localText}]:[]);
  const baseSheets=current&&(!draft||current.space===draft.write.space)
    ?current.pages?.filter(p=>!p.removed).map(p=>p.id):draft?.visibleSheetIDs;
  const shown=visibleBlocks({blocks,pages:draft?.write.pages},baseSheets);
  const plainText=textSummary(shown);
  const open=useCallback((name:Panel,from?:HTMLElement)=>{
    if(!panel) opener.current=from ?? document.activeElement as HTMLElement;
    setProblem('');setPanel(name);
  },[panel]);

  const expire=useCallback(()=>{
    lockLocal();generation.current++;suspended.current=true;setExpired(true);
  },[]);
  useEffect(()=>{
    if(data.cursor!=='offline'||!data.offlineUntil) return;
    const timeout=setTimeout(expire,Math.max(0,data.offlineUntil-Date.now()));
    return ()=>clearTimeout(timeout);
  },[data.cursor,data.offlineUntil,expire]);
  function update(value:Account) {
    if (value.owner!==start.owner || value.device!==start.device) { expire();return; }
    latest.current=value;
    setData(value);
  }
  function failure(e:unknown,quiet=false) {
    if (e instanceof CarryError && (e.status===401||e.code==='wrong_owner')) {requireOnline();expire();return;}
    if (e instanceof CarryError && (e.status===0||e.status>=500)) setOnline(false);
    if (!quiet) setProblem(e instanceof Error ? e.message:'Couldn’t save your changes. Please retry.');
  }
  const refresh=useCallback(async()=>{
    if (reader.current || sending.current || suspended.current || document.hidden) return;
    reader.current=true;
    const stamp=generation.current;
    try {
      const r=await call({action:'read',cursor:latest.current.cursor});
      if (stamp!==generation.current) return;
      if (r.data) update(r.data);
      setCheckedAt(Date.now());
      setOnline(true);
    } catch (e) {if (stamp===generation.current) failure(e,true);}
    finally {reader.current=false;}
  },[start,expire]);
  function list() {setDrafts(loadDrafts(start.owner));}

  const send=useCallback(async(input:Request,quiet=false,onRefusal?:(error:CarryError)=>void):Promise<Reply|undefined>=>{
    if (sending.current || suspended.current) return;
    sending.current=true;
    ++generation.current;
    setBusy(true);
    if (!quiet) setProblem('');
    try {
      const r=await call(input);
      if (suspended.current) return;
      if (r.data) {
        if (r.data.owner!==start.owner || r.data.device!==start.device) {expire();return;}
        update(r.data);
      }
      if (('operation' in input && (r.receipt?.operation!==input.operation || !r.data)) ||
          (input.action==='clip'&&r.receipt?.clip!==input.clip) ||
          (input.action==='save' && (r.receipt?.note!==input.note ||
            !(r.receipt?.review || (r.receipt?.revision??0)>0)))) {
        throw new CarryError(502,'unconfirmed','The service hasn’t confirmed this save. Retry when connected.');
      }
      setCheckedAt(Date.now());
      setOnline(true);
      return r;
    } catch (e) {
      if(e instanceof CarryError && [400,404,409,413,426].includes(e.status)) onRefusal?.(e);
      failure(e,quiet);
    }
    finally { sending.current=false;setBusy(false); }
  },[start,expire]);

  const deliver=useCallback(async(item:PendingClip,manual=false)=>{
    if(item.owner!==start.owner||(!manual&&(item.device!==start.device||item.problem))) return;
    if(suspended.current||sending.current||!navigator.onLine) return;
    try {
      const req=await pendingClip(start,item);
      if(!req) return;
      let refusal='';
      const r=await send(req,!manual,e=>{refusal=e.message;});
      if(r?.receipt) await forgetClip(item);
      else if(refusal) await holdClip(item,refusal);
      return r;
    } catch {
      setStorageUnavailable(true);
      setProblem('Your browser could not read or update this capture. Keep a copy before leaving.');
    }
  },[send,start]);
  useEffect(()=>{
    let check=0;
    const list=async()=>{
      const stamp=++check;
      try {
        const items=await listClips(start);
        if(stamp!==check) return;
        setClips(items);clipIndex.current=items;setStorageUnavailable(false);
      } catch {if(stamp===check) setStorageUnavailable(true);}
    };
    void list();
    const stop=listenClips(list);
    return ()=>{check++;stop();};
  },[start]);

  const submitWithdrawal=useCallback(async(req:DecisionRequest)=>{
    const reply=await send(req,true,()=>{
      forgetWithdrawal(start,req);
      setProblem('This cancellation was not accepted. Open Review to check the latest result.');
    });
    if(reply?.receipt) forgetWithdrawal(start,req);
    setCancellations(queued(start));
    if(!reply) await refresh();
    return !!reply;
  },[send,start,refresh]);
  async function withdraw(item:Decision) {
    const req=withdrawal(start,item);
    const stored=enqueue(start,req);
    setCancellations(queued(start));
    if(!await submitWithdrawal(req)&&!stored)
      setProblem('Your withdrawal could not be saved or confirmed. Stay here and retry with a connection.');
  }
  const submit=useCallback(async(d:Draft,quiet=false)=>{
    if (sending.current || suspended.current) return;
    const existing=readDraft(d);
    if(quiet && (!existing || savePaused(existing,start.device))) return;
    if((!existing && savePaused(d,start.device)) || (existing &&
        (existing.queuedBy!==d.queuedBy || (!sameText(existing.write,d.write) && existing.window!==d.window)))){
      setProblem('This draft changed in a different tab. Reopen it from Local drafts before saving.');
      return;
    }
    const queued=existing?.queued??d.queued??d.write;
    const before=latest.current.notes.find(n=>n.id===queued.note&&n.revision===queued.base);
    const pending={...d,pending:true,queued,queuedBy:start.device};
    const stored=persist(pending);
    setDraft(old=>old?.write.operation===d.write.operation ? pending : old);
    if(!stored) setDurable(false);
    list();
    const newest=()=>{
      const active=latestDraft.current;
      const saved=readDraft(d);
      if(active?.write.operation===d.write.operation && (!saved || active.changed>saved.changed)) return active;
      return saved;
    };
    const replace=(next?:Draft)=>{
      const ok=(!next || persist(next)) && forget(d);
      if(latestDraft.current?.write.operation===d.write.operation){
        setDraft(next);setDurable(ok);
      }
      list();
      if(!ok) setProblem('Keep this page open and download a copy. Browser storage is unavailable.');
    };
    const reply=await send(queued,quiet,error=>{
      const value=newest();
      if(value) replace({...value,pending:false,queued:undefined,queuedBy:undefined,write:{...value.write,operation:id()}});
      setProblem(error.message);
    });
    if (!reply?.receipt) return;
    const value=newest();
    setProblem('');
    const accepted=reply.data?.notes.find(n=>n.id===queued.note);
    replace(value && afterReceipt(value,queued,reply.receipt,accepted,reply.saveBase,before));
    if (reply.receipt.review && reply.data?.reviews.some(v=>v.id===reply.receipt!.review)) {
      setReviewID(reply.receipt.review);
      if (!quiet) setPanel('review');
    }
  },[send,start]);

  useEffect(()=>{
    const tick=async()=>{
      if (suspended.current||document.hidden||sending.current) return;
      if (!navigator.onLine) {setOnline(false);return;}
      if(latest.current.cursor==='offline') {await refresh();if(latest.current.cursor==='offline') return;}
      const next=queued(start)[0];
      if(next) {await submitWithdrawal(next);return;}
      const pending=loadDrafts(start.owner).find(d=>d.pending && !savePaused(d,start.device));
      if(pending) await submit(pending,true);
      else {
        const capture=clipIndex.current.find(i=>i.device===start.device&&!i.problem);
        if(capture) await deliver(capture);
        await refresh();
      }
    };
    let lastActivity=Date.now();
    let idle=false;
    const interval=window.setInterval(()=>{
      if (Date.now()-lastActivity>=300_000) {
        if(!idle){ idle=true;setPaused(true); }
        return;
      }
      void tick();
    },4500);
    function resume() {
      if (document.hidden) return;
      lastActivity=Date.now();
      idle=false;setPaused(false);
      void tick();
    }
    const active=()=>{
      if(idle) resume();
      else lastActivity=Date.now();
    };
    const signals=['keydown','pointerdown','wheel','touchstart'];
    for(const event of signals) window.addEventListener(event,active,{passive:true});
    const pause=()=>setOnline(false);
    const auth=(e:StorageEvent)=>{
      if (e.key==='carry:auth-event'||!e.key) {expire();return;}
      if(e.key.startsWith('carry:withdraw:v1:')) setCancellations(queued(start));
      if (e.key.startsWith('carry:private:v1:'+start.owner+':')) {
        list();
        if(e.oldValue && !e.newValue){
          setDraft(old=>old?.pending && e.key!.endsWith(':'+old.write.operation) ? undefined:old);
          void refresh();
        }
      }
    };
    function show(e:PageTransitionEvent) {
      if (e.persisted) {window.location.reload();return;}
      void tick();
    }
    window.addEventListener('storage',auth);
    window.addEventListener('online',resume);
    window.addEventListener('offline',pause);
    window.addEventListener('focus',resume);
    window.addEventListener('pageshow',show);
    document.addEventListener('visibilitychange',resume);
    if(start.cursor==='offline'||queued(start).length||loadDrafts(start.owner).some(d=>d.pending)) void tick();
    return ()=>{
      clearInterval(interval);
      window.removeEventListener('storage',auth);
      window.removeEventListener('online',resume);
      for(const event of signals) window.removeEventListener(event,active);
      window.removeEventListener('offline',pause);
      window.removeEventListener('focus',resume);
      window.removeEventListener('pageshow',show);
      document.removeEventListener('visibilitychange',resume);
    };
  },[start,refresh,submit,submitWithdrawal,deliver,expire]);

  const go=useCallback((note?:string,local?:Draft,back=false,projectID?:string)=>{
    if (!durable && draft && draft.write.note!==note) {setProblem('Keep this page open until you can save your draft.');return;}
    const url=projectID?'/app?space='+encodeURIComponent(projectID):path(note);
    if(!back && url!==location.pathname+location.search) history.pushState(null,'',url);
    setFollow(undefined);
    setFocus(projectID);
    if(projectID) setSpaceID(projectID);
    const stored=local??localFor(loadDrafts(start.owner),note);
    opening.current=note && !stored?.focus && stored?.selection!==undefined ? {note,selection:stored.selection}:undefined;
    setDoc(note);
    setDraft(stored);
    const next=destination();
    setLinked(next);
    setPanel(next.question?'feedback':next.revision&&latest.current.notes.some(n=>n.id===note)?'history':undefined);
    setProblem('');setDurable(true);
  },[draft,durable,start.owner,localFor]);
  useEffect(()=>{
    const back=()=>{
      if(!durable && draft) {history.replaceState(null,'',path(draft.write.note));return;}
      const next=destination();
      go(next.note,undefined,true,next.note?undefined:next.project);
    };
    const warn=(e:BeforeUnloadEvent)=>{if(!durable&&draft){e.preventDefault();e.returnValue=true;}};
    window.addEventListener('popstate',back);
    window.addEventListener('beforeunload',warn);
    return ()=>{window.removeEventListener('popstate',back);window.removeEventListener('beforeunload',warn);};
  },[go,draft,durable]);

  function write(input:Write,selection?:number,queued?:Write,queuedBy?:string,journal?:Journal) {
    // A local text edit does not send the whole page. Remember which sheets
    // were visible so a stale draft can recover its words without a fetch.
    const visible=input.blocks?[...visibleSheetIDs(input.pages,input.note===doc?baseSheets:undefined)]:undefined;
    const local={...journal,visibleSheetIDs:visible,write:input,window:windowId,changed:Date.now(),pending:!!queued,queued,queuedBy,selection};
    latestDraft.current=local;
    const ok=persist(local);
    setDraft(local);setDurable(ok);list();setProblem('');
    return local;
  }
  function create(spaceId?:string,title='',text='') {
    if (!durable && draft) {setProblem('Save your current draft before creating another note.');return;}
    const chosen=spaceId??space?.id??data.spaces[0]?.id;
    const input:Write={action:'save',owner:start.owner,operation:id(),note:id(),block:id(),
      space:chosen??id(),spaceTitle:chosen?undefined:'My notes',base:0,text,title};
    history.pushState(null,'',path(input.note));
    opening.current={note:input.note};
    setPanel(undefined);setFocus(undefined);setDoc(input.note);
    write(input);
  }
  function sources(from?:HTMLElement,page?:SourcePage) {
    setSourcePage(page??{space:space?.id??data.spaces[0]?.id??id()});
    open('sources',from);
  }
  async function openFile(file:File) {
    if(!/\.(md|txt|markdown)$/i.test(file.name) || file.size>maxBody*4){
      sources(undefined,{space:space?.id??data.spaces[0]?.id??id(),upload:file});return;
    }
    try {
      const text=new TextDecoder('utf-8',{fatal:true}).decode(await file.arrayBuffer());
      if(text.length>maxBody || text.includes('\0')) throw new Error();
      create(undefined,file.name.replace(/\.[^.]+$/,'').slice(0,200),text);
    } catch {sources(undefined,{space:space?.id??data.spaces[0]?.id??id(),upload:file});}
  }
  function editBlocks(proposed:Block[],command:DocumentCommand,focus?:Selection,typing?:string) {
    if(!primary||!doc||(!draft&&!current)) return;
    const next=trackPassages(blocks,proposed);
    const first=next.find(isText);
    if(!first) {setProblem('Keep one paragraph for this note.');return;}
    const remote=draft&&readDraft(draft);
    if(draft&&remote&&remote.window!==windowId&&!sameText(draft.write,remote.write)) {
      setProblem('Another tab changed this draft. Reopen it from Local drafts to continue.');return;
    }
    const source=remote?.pending?remote:draft;
    const input=draft?.write??{action:'save' as const,owner:start.owner,operation:id(),space:current!.space,
      note:doc,base:current!.revision,title:localTitle,block:first.id,text:first.text};
    // Bound the journal independently of the accepted revision history.
    function pushed(stack:Block[][]=[]) {
      const result=[...stack.slice(-19),blocks];
      while(result.length&&JSON.stringify(result).length>650_000) result.shift();
      return result;
    }
    const batch=typing&&typing===draft?.typing&&Date.now()-draft.changed<1000;
    const undo=command==='undo'?draft?.undo?.slice(0,-1):batch?draft?.undo:pushed(draft?.undo);
    const redo=command==='redo'?draft?.redo?.slice(0,-1):command==='undo'?pushed(draft?.redo):[];
    const commands=[...draft?.write.commands??[],command].slice(-100);
    write({...input,text:first.text,block:first.id,blocks:next,commands},focus?.start,
      source?.pending?source.queued??source.write:undefined,source?.queuedBy,{undo,redo,focus,typing});
  }
  function rememberRange(focus:Selection) {
    const active=latestDraft.current;
    if(current&&!draft) {
      cursor.current={note:current.id,revision:current.revision,range:focus};
      try {sessionStorage.setItem(['carry:range',start.owner,windowId,current.id].join(':'),JSON.stringify(cursor.current));} catch {}
    }
    if(!active||active.write.note!==doc||(!active.write.blocks&&active.write.block!==focus.block)) return;
    const saved=readDraft(active);
    if(!saved||saved.window!==windowId||!sameText(saved.write,active.write)) return;
    if(!persist({...saved,focus,selection:focus.start})) setDurable(false);
  }
  function change(title:string,text:string,selection?:number) {
    const block=current&&editable(current);
    if (!draft&&(!block||!current)) return;
    const input=draft?.write??{action:'save' as const, operation:id(),owner:start.owner,
      space:current!.space,note:current!.id,block:block!.id,base:current!.revision};
    const other=draft && readDraft(draft);
    if (draft && other && other.window!==windowId && !sameText(other.write,draft.write)){
      if (input.base===0) create(draft.write.spaceTitle ? undefined : input.space,title,text);
      else write({...input,operation:id(),title,text},selection);
      setProblem('This draft also changed in another tab. Both drafts are in Local drafts.');
      return;
    }
    const source=other?.pending ? other : draft;
    const previous=other?.window===windowId?other:draft;
    const focus=selection!==undefined?{block:input.block,start:selection,end:selection}:previous?.focus;
    const journal=draft&&{undo:draft.undo,redo:draft.redo,focus};
    write({...input,title,text},selection,source?.pending ? source.queued??source.write:undefined,source?.queuedBy,journal);
  }
  function discard() {
    if (!draft || busy || (draft.pending && !savePaused(draft,start.device))) return;
    const stored=readDraft(draft);
    if (stored && (stored.queuedBy!==draft.queuedBy || !sameText(stored.write,draft.write))) {
      setProblem('The draft changed in another tab. Reopen it before discarding.');return;
    }
    if (!forget(draft)) {setProblem('The browser could not remove this copy.');return;}
    list();setDraft(undefined);setDurable(true);setPanel(undefined);
    if (!current) {history.replaceState(null,'','/app');setDoc(undefined);}
  }
  function showReview(r:Review,from?:HTMLElement) {
    setReviewID(r.id);open('review',from);
  }
  function recoverCopy() {
    if(!draft || draft.pending || busy) return;
    const recovered=recoveredWrite(draft.write,draft.visibleSheetIDs);
    const saved={write:recovered,changed:Date.now(),pending:false,window:windowId,selection:draft.selection};
    if(!persist(saved)) {setProblem('Free up space in this browser before making a copy.');return;}
    list();go(recovered.note,saved);
  }
  const mutation=()=>({owner:start.owner,operation:id()});
  function organize(space:string,change:ProjectChange,cursor=data.cursor) {
    return send({action:'organize',...mutation(),space,change,cursor});
  }
  const decisions=data.library?.decisions??[];
  function inbox(from:HTMLElement|undefined,decision?:string,next:ReviewFilter='Review') {
    selectDecision(decision);
    setFilter(next);
    open('decisions',from);
  }
  function decide(space:string,command:DecisionCommand) {
    return send({action:'decision',...mutation(),space,command});
  }
  function visit(space:string) {go(undefined,undefined,false,space);}
  function jump(note:string,revision?:number,range?:Selection) {
    if(draft&&!durable) {setProblem('Save your current draft before leaving it.');return;}
    const local=localFor(loadDrafts(start.owner),note);
    const saved=data.notes.find(n=>n.id===note);
    if(!saved||revision&&saved.revision!==revision) {setProblem('This note changed. Refresh to check the latest version.');void refresh();return;}
    if(local&&range) {
      setProblem('A draft is open here. Open Sync & drafts to save or review it before following a saved passage.');
      return;
    }
    go(note,local);
    if(!local&&range) setFollow({note,revision:saved.revision,range});
  }
  function sessions(from?:HTMLElement,page:{job?:string;file?:string}={}) {setSessionPage(page);open('sessions',from);}
  function showPlace(id:string,from?:HTMLElement) {setMarker(id);open('resume',from);}
  function readPassage(space:string,source:SourceSpot,from?:HTMLElement) {setReading({space,source});open('reading',from);}
  function find(value:string,from?:HTMLElement) {setFindQuery(value);open('find',from);}
  return {linked,showReader,sessions,sessionPage,setSessionPage,clips,storageUnavailable,deliver,findQuery,find,reading,setReading,readPassage,marker,showPlace,follow,setFollow,jump,cursor,
    data,doc,draft,drafts,online,paused,checkedAt,send,refresh,submit,create,change,discard,go,panel,setPanel,
    showReview,review,open,problem,setProblem,durable,busy,expired,localTitle,localText,space,setSpaceID,
    current,stale,opener,titleInput,textInput,mutation,openFile,windowId,project,focus,selectedSpace,visit,organize,recoverCopy,
    sources,sourcePage,setSourcePage,decisions,inbox,decide,decisionID,selectDecision,filter,setFilter,cancellations,withdraw,
    blocks,shown,plainText,editBlocks,rememberRange};
}
export type Desk=ReturnType<typeof useDesk>;
