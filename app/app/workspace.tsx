'use client';

import { useEffect, useRef, useState } from 'react';
import { ArrowLeft, ArrowRight, BookOpen, Check, ChevronDown, ChevronRight, CircleUserRound, CloudCheck,
 CloudOff, Download, FileText, Folder, FolderPlus, History, Inbox, Menu, MoreHorizontal, PanelLeft, PencilLine,
 Plus, RefreshCw, Search, SquarePen, Trash2, Upload, X } from 'lucide-react';
import { displayTitle, editable, firstText, maxBody, type Account } from '../../lib/carry/contract';
import { CarryError } from '../../lib/carry/problem';
import { OfflineStart,packStatus } from './offline-panel';
import { checkEnrollment,requireOnline,lockLocal,type Unlocked } from './offline-archive';
import { PaneButton,ReadingDesk } from './reading-pane';
import { Places } from './places';
import { ArrowLeftRight, Bookmark, CalendarClock, NotebookPen } from 'lucide-react';
import { Logo, Issue, Modal } from '../components/common';
import { call } from '../carry-client';
import { download, draftStatus, savePaused } from './drafts';
import { returnToLogin, useDesk, type Desk } from './use-desk';
import { DocumentEditor } from './document-editor';
import { LetterText } from 'lucide-react';
import './document.css';
import { DeskDialogs } from './dialogs';
import './sharing.css';
import { Archive, Pin, UsersRound } from 'lucide-react';
import { projectNotes, projectTitle, filingFor } from '../../lib/carry/projects';
import { DecisionLinks, TodayDecision } from './decision-center';
import './decisions.css';
import './sources.css';
import { filePicker } from '../../lib/carry/sources';
import { ProjectPage, Today } from './project-page';
import './projects.css';
import './workspace.css';
import './finder.css';

export function Workspace({initial,offlineEntry=false}:{initial?:string;offlineEntry?:boolean}) {
  const [disconnected,disconnect]=useState(false);
  const [local,read]=useState<Unlocked>();
  const [data,setData]=useState<Account>();
  const [error,setError]=useState('');
  const [retry,setRetry]=useState(0);
  useEffect(()=>{
    let active=true;
    call({action:'read'}).then(r=>{
      if (active && r.data) {checkEnrollment(r.data);setData(r.data);}
    }).catch(e=>{
      if (!active) return;
      if (e instanceof CarryError && e.status===401) {requireOnline();returnToLogin();}
      else if(e instanceof CarryError&&e.status===0) disconnect(true);
      else setError(e.message || 'Carry couldn’t reach this workspace.');
    });
    return ()=>{active=false;};
  },[retry]);
  const selected=offlineEntry&&typeof location!=='undefined'&&location.pathname!=='/app/offline'?location.pathname.split('/')[2]:initial;
  if(disconnected&&!local) return <OfflineStart again={()=>{disconnect(false);setRetry(n=>n+1);}} accept={read}/>;
  if(local) return <Personal start={local.pack.account} initial={selected} local={local}/>;
  if (!data) return <main className="loading">
    <Logo />
    {error ? <div className="retry"><Issue message={error}/><button className="btn primary"
      onClick={()=>{setError('');setRetry(retry+1);}}>Try again</button><a href="/">Return home</a></div>:
      <div role="status"><div className="skeleton" />Opening your notes…</div>}
  </main>;
  return <Personal start={data} initial={selected} />;
}

function Personal({start,initial,local}:{start:Account;initial?:string;local?:Unlocked}) {
  const desk=useDesk(start,initial);
  const {data,current,draft,panel,doc,go,problem,setProblem,open,space,online,durable,expired,refresh}=desk;
  const file=useRef<HTMLInputElement>(null);
  const [wide,setWide]=useState(false);
  const importing=()=>file.current?.click();
  const hasNote=!!(draft||current);
  const status=!durable?'Not saved':draft?draftStatus(draft,data.device):
    data.reviews.some(r=>r.write.note===doc)?'Review needed':!online?'Offline':desk.paused?'Paused':'Synced';
  useEffect(()=>{
    const shortcut=(e:KeyboardEvent)=>{
      if ((!e.metaKey&&!e.ctrlKey)||panel||expired) return;
      const letter=e.key.toLowerCase();
      if(letter==='s'){ e.preventDefault(); if(draft && !desk.busy) void desk.submit(draft); }
      if(letter==='k'){
        e.preventDefault();
        if (matchMedia('(max-width:800px)').matches) open('navigation');
        else {setWide(false);requestAnimationFrame(()=>document.getElementById('note-search')?.focus());}
      }
    };
    window.addEventListener('keydown',shortcut);
    return ()=>window.removeEventListener('keydown',shortcut);
  },[draft,desk,panel,open,expired]);
  if (expired) return <main className="loading"><Logo/><p>This account is no longer open on this device.</p>
    <button type="button" className="btn primary" onClick={returnToLogin}>Sign in again</button></main>;
  return <div className={'desk'+(wide?' desk-wide':'')}>
    <input type="file" hidden ref={file} accept={filePicker} onChange={e=>{
      const picked=e.target.files?.[0];e.target.value='';if (picked) void desk.openFile(picked);
    }}/>
    <aside className="desk-side"><Navigation desk={desk} /></aside>
    <main className="desk-main">
      <header className="desk-top">
        <button aria-label="Open navigation" className="icon desk-mobile" onClick={e=>open('navigation',e.currentTarget)}><Menu /></button>
        <button aria-label={wide?'Show sidebar':'Hide sidebar'} className="icon desk-desktop" onClick={()=>setWide(!wide)}><PanelLeft /></button>
        {doc||desk.focus?<><button className="desk-trail" onClick={()=>go()}><ArrowLeft className="desk-mobile"/>All notes</button><ChevronRight className="desk-desktop"/>
          {space&&doc?<button className="desk-crumb desk-trail" onClick={()=>desk.visit(space.id)}>{projectTitle(data.spaces,space)}</button>:
            <span className="desk-crumb">{space?.title||draft?.write.spaceTitle||(desk.focus?'Project':'Note')}</span>}</> :<span className="desk-crumb">All notes</span>}
        <div className="desk-end">
          <button className={'desk-status'+(status==='Synced'?' good':'')} onClick={e=>open('pending',e.currentTarget)} aria-label={'Sync status, '+status}>
            {!online?<CloudOff />:status==='Synced'?<CloudCheck/>:draft?.pending?<RefreshCw/>:<PencilLine/>}<span aria-live="polite">{status}</span>
          </button>
          {hasNote&&space&&<PaneButton desk={desk}/>}
          {current && <button className="icon" aria-label="Revision history" onClick={e=>open('history',e.currentTarget)}><History /></button>}
          {hasNote && <button className="icon desk-desktop" title="Download text file" aria-label="Download text file"
            onClick={()=>download(desk.localTitle,desk.plainText)}><Download /></button>}
          {hasNote && <button className="icon" aria-label="Note options" onClick={e=>open('remove',e.currentTarget)}><MoreHorizontal /></button>}
        </div>
      </header>
      <ReadingDesk key={(doc??desk.focus??'home')+':'+(space?.id??draft?.write.space??'')} desk={desk}>
        <div className="desk-paper" key={doc??desk.focus??'home'}>
          {local&&data.cursor==='offline'&&<p className="desk-warning" role="status">{packStatus(local)} {local.pack.goal} · {local.pack.minutes} min. Other projects and sharing need a connection. <button className="text-btn" disabled={!durable} onClick={()=>{lockLocal();location.reload();}}>Lock offline copy</button></p>}
          {problem && !panel && <Issue message={problem} clear={()=>setProblem('')}/>}
          {!durable && <Issue message="Browser storage is full or unavailable. Keep this tab open, save to the workspace or download your text."/>}
          {desk.cancellations.length>0&&<p className="desk-warning" role="status">A withdrawal is waiting for service confirmation. <button className="text-btn" onClick={e=>desk.inbox(e.currentTarget)}>Check Review</button></p>}
          {!online && <p className="desk-warning" role="status">You’re offline. Keep writing here. Submitted changes retry when you reconnect. <button className="text-btn" onClick={()=>refresh()}>Check again</button></p>}
          {hasNote ? <Editor desk={desk}/> : doc ? <section className="gone">
            <h1>Note unavailable</h1><p>This note may have been removed or belong to a different account.</p>
            {data.reviews.find(r=>r.write.note===doc) && <button className="btn" onClick={e=>open('review',e.currentTarget)}>Recover your edit</button>}
            <button className="btn primary" onClick={()=>go()}>Back to my notes</button>
          </section>:desk.project?<ProjectPage desk={desk} space={desk.project} importing={importing}/>:
            desk.focus?<section className="gone"><h1>Project unavailable</h1><p>Check Archive &amp; Trash or return to your notes.</p>
              <button className="btn" onClick={()=>open('shelf')}>Archive &amp; Trash</button><button className="btn primary" onClick={()=>go()}>All notes</button>
            </section>:<Home desk={desk} importing={importing}/>}
        </div>
      </ReadingDesk>
    </main>
    {panel==='navigation'?<Modal title="Workspace" close={()=>desk.setPanel(undefined)} opener={desk.opener.current}>
      <Navigation desk={desk} mobile />
    </Modal>:panel && <DeskDialogs desk={desk}/>}
  </div>;
}

function Navigation({desk,mobile=false}:{desk:Desk;mobile?:boolean}) {
  const {data,doc,drafts,go,create,open}=desk;
  const [query,setQuery]=useState('');
  const clips=(data.library?.captures?.filter(c=>!c.note).length??0)+desk.clips.length;
  const place=data.library?.checkpoints?.[0];
  const [folded,setFolded]=useState<string[]>([]);
  const matches=new Map(data.spaces.map(s=>[s.id,projectNotes(data,s,query)]));
  return <div className={'desk-nav'+(mobile?' modal-nav':'')}>
    {!mobile && <div className="desk-brand"><a href="/" aria-label="Carry home"><Logo /></a>
      <button aria-label="New note" title="New note" className="icon" onClick={()=>create()}><SquarePen /></button></div>}
    <div className="desk-search">
      <Search/><label className="sr-only" htmlFor={mobile?'mobile-search':'note-search'}>Search notes</label>
      <input id={mobile?'mobile-search':'note-search'} type="search" placeholder="Search notes" value={query} onChange={e=>setQuery(e.target.value)} onKeyDown={e=>{if(e.key==='Enter') desk.find(query,e.currentTarget);}}/>
      {!query&&!mobile&&<kbd>⌘ K</kbd>}
    </div>
    <div className="desk-overflow">
    <div className="desk-links">
      <button className="desk-link" onClick={e=>desk.find(query,e.currentTarget)}><Search/>Search workspace</button>
      <button className="desk-link" aria-label="Quick capture" aria-description={clips?clips+' unfiled or waiting':undefined} onClick={e=>open('clips',e.currentTarget)}><NotebookPen/>Quick capture
        {clips>0&&<span className="count">{clips}</span>}</button>
      {place&&<button className="desk-link" onClick={e=>desk.showPlace(place.id,e.currentTarget)}><Bookmark/>Saved place</button>}
      <button className="desk-link" aria-current={!doc&&!desk.focus?'page':undefined} onClick={()=>go()}><BookOpen />All notes</button>
      <DecisionLinks desk={desk}/>
      {data.library?.schedule&&<button className="desk-link" onClick={e=>desk.sessions(e.currentTarget)}><CalendarClock/>Work sessions</button>}
      <button className="desk-link" onClick={e=>open('sharing',e.currentTarget)}><UsersRound/>Sharing
        {!!data.library?.pendingInvitations&&<span className="count">{data.library.pendingInvitations}</span>}</button>
      <button className="desk-link" onClick={e=>desk.sources(e.currentTarget)}><FileText/>Files &amp; sources</button>
      <button className="desk-link" onClick={e=>open('offline',e.currentTarget)}><CloudOff/>Offline project</button>
      <button className="desk-link" onClick={e=>open('portable',e.currentTarget)}><ArrowLeftRight/>Import &amp; export</button>
      <button className="desk-link" onClick={e=>open('shelf',e.currentTarget)}><Archive/>Archive &amp; Trash</button>
      {drafts.length>0&&<button className="desk-link" onClick={e=>open('pending',e.currentTarget)}><PencilLine/>Local drafts <span className="count">{drafts.length}</span></button>}
    </div>
    <div className="desk-space-heading"><h2 className="eyebrow">Spaces</h2>
      <button className="icon" onClick={e=>open('space',e.currentTarget)} aria-label="Create space"><Plus/></button></div>
    <div className="desk-folders">
      {query.trim() && ![...matches.values()].some(n=>n.length) && <p className="muted">No notes match this search.</p>}
      {!data.spaces.length && !query && <button className="desk-link" onClick={e=>open('space',e.currentTarget)}><FolderPlus/>Create a space</button>}
      {data.spaces.map(s=>{
        const notes=matches.get(s.id)!;
        if(!notes.length && query) return null;
        const foldedNow=folded.includes(s.id)&&!query;
        return <section key={s.id}>
          <div className="desk-space-label">
            <button className="icon project-toggle" aria-label={(foldedNow?'Expand ':'Collapse ')+projectTitle(data.spaces,s)}
              aria-expanded={!foldedNow} onClick={()=>setFolded(foldedNow?folded.filter(i=>i!==s.id):[...folded,s.id])}>
              {foldedNow?<ChevronRight/>:<ChevronDown/>}</button>
            <button className="desk-link" aria-current={desk.focus===s.id?'page':undefined}
              onClick={()=>desk.visit(s.id)}>{s.organization?.pinned&&<Pin/>}<span>{projectTitle(data.spaces,s)}</span></button>
            <button aria-label={'New note in '+s.title} className="icon" onClick={()=>create(s.id)}><Plus/></button>
          </div>
          {!foldedNow && <div className="desk-pages">
            {!notes.length && <button className="desk-link" onClick={()=>create(s.id)}>Write a note</button>}
            {notes.map(n=><button className="desk-link" key={n.id} aria-current={doc===n.id?'page':undefined}
              onClick={()=>go(n.id)}>{filingFor(s,n.id).pinned?<Pin/>:<FileText/>}<span>{displayTitle(n)}</span></button>)}
          </div>}
        </section>;
      })}
    </div>
    </div>
    <button className="desk-profile" onClick={e=>open('devices',e.currentTarget)}>
      <CircleUserRound/><span><strong>{data.name}</strong><small>Account &amp; devices</small></span><ChevronRight/>
    </button>
  </div>;
}

function Home({desk,importing}:{desk:Desk;importing:()=>void}) {
  const {data,create,open,drafts,go}=desk;
  const empty=!data.notes.length&&!drafts.length;
  return <section className="desk-home">
    <div className="desk-landscape" aria-hidden="true"/>
    <h1>{empty?'A fresh page':'Your notes'}</h1>
    {empty&&<p>Start writing or open a file. Use Files & sources to keep an original with your notes.</p>}
    <div className="desk-actions">
      <button className="btn primary" onClick={()=>create()}><SquarePen/>Write a note</button>
      <button className="btn" onClick={importing}><Upload/>Open a file</button>
      <button className="btn" onClick={e=>open('space',e.currentTarget)}><FolderPlus/>New space</button>
    </div>
    <Places desk={desk}/>
    <TodayDecision desk={desk}/>
    <Today desk={desk}/>
    {data.reviews.length>0&&<button className="review-card" onClick={e=>open('review',e.currentTarget)}>
      <Inbox/>{data.reviews.length===1?'One edit needs your review':data.reviews.length+' edits need your review'}<ArrowRight/>
    </button>}
    {drafts.length>0 && <>
      <h2 className="eyebrow">On this browser</h2>
      {drafts.map(d=><button key={d.write.operation} className="note-row" onClick={()=>go(d.write.note,d)}>
        <PencilLine/><span>{displayTitle(d.write)}</span><small>{draftStatus(d,data.device)}</small><ChevronRight/>
      </button>)}
    </>}
    {data.notes.length>0&&<><h2 className="eyebrow">Recently updated</h2>
      {data.notes.map(n=><button className="note-row" key={n.id} onClick={()=>go(n.id)}>
        <FileText/><span><strong>{displayTitle(n)}</strong><small>{data.spaces.find(s=>s.id===n.space)?.title}</small></span>
        <small>{n.updatedBy} · {new Date(n.updatedAt).toLocaleDateString(undefined,{month:'short',day:'numeric'})}</small><ChevronRight/>
      </button>)}</>}
    {data.spaces.length>0&&<><h2 className="eyebrow">Spaces</h2>
      {data.spaces.map(s=><div className="note-row" key={s.id}>{s.organization?.pinned?<Pin/>:<Folder/>}<button className="project-name" onClick={()=>desk.visit(s.id)}>{projectTitle(data.spaces,s)}</button>
        <button className="icon" aria-label={'Rename '+s.title} onClick={e=>{desk.setSpaceID(s.id);desk.open('rename',e.currentTarget);}}><PencilLine/></button>
        <button className="icon" aria-label={'Write in '+s.title} onClick={()=>create(s.id)}><Plus/></button>
      </div>)}</>}
  </section>;
}

function Editor({desk}:{desk:Desk}) {
  const {draft,current,localTitle,localText,stale,data,busy,change,open,submit}=desk;
  const item=data.reviews.find(r=>r.write.note===desk.doc);
  const paused=savePaused(draft,data.device);
  const locked=!!(current && !editable(current) && !draft);
  const body=desk.textInput;
  const [tools,setTools]=useState(false);
  const words=desk.plainText.trim()?desk.plainText.trim().split(/\s+/).length:0;
  return <section className="personal-editor" aria-label="Note editor">
    <h1 className="sr-only">Edit note</h1>
    <div className="editor-info">
      <span>{current?'Revision '+current.revision+' · '+current.updatedBy:'New note'}</span>
      <div className="editor-options">
        {!locked&&<button className="text-btn" aria-expanded={tools} onClick={()=>setTools(!tools)}><LetterText/>{tools?'Hide tools':'Document tools'}</button>}
        {draft && (!draft.pending || paused) && <button disabled={busy} className="text-btn" onClick={e=>open('discard',e.currentTarget)}><X/>Discard draft</button>}
      </div>
    </div>
    {item&&<button className="review-card" onClick={e=>desk.showReview(item,e.currentTarget)}><Inbox/>Compare two versions <ArrowRight/></button>}
    {paused&&<p className="desk-warning">A save from your last sign-in is paused. Resume sends the original edit. Later changes stay here until you save again.</p>}
    {draft&&!draft.pending&&draft.write.base>0&&(!current||current.space!==draft.write.space)?
      <p className="desk-warning">The original moved or is no longer available here. Keep this draft here or copy its saved sections into a new private project. Links, file references and paper labels become text. <button className="text-btn" onClick={desk.recoverCopy}>Recover as a copy</button></p>:
      stale&&!draft?.pending && <p className="desk-warning">Another device changed this note. Your draft is intact. Saving will check for conflicts.</p>}
    <label className="sr-only" htmlFor="note-title">Note title</label>
    <input id="note-title" ref={desk.titleInput} value={localTitle} placeholder="Untitled note" maxLength={200} readOnly={locked}
      onKeyDown={e=>{if(e.key==='Enter') body.current?.focus();}} onChange={e=>change(e.target.value,localText)}/>
    <DocumentEditor desk={desk} tools={tools} setTools={setTools} locked={locked}/>
    <div className="savebar">
      <span className="muted">{words} {words===1?'word':'words'}</span>
      {draft?<button className="btn primary" disabled={busy||(!draft.pending&&!current&&!localTitle.trim()&&!desk.plainText.trim())}
        onClick={()=>submit(draft)}>{busy?'Saving…':paused?'Resume save':draft.pending?'Retry save':'Save to workspace'}<ArrowRight/></button>:
        <span className="saved-note"><Check/>Saved revision {current?.revision}</span>}
    </div>
  </section>;
}
