'use client';

import { useCallback,useEffect,useRef,useState,type FormEvent } from 'react';
import type { AccountChange,AccountInfo,RemovalReceipt } from '../../lib/carry/settings';
import { CarryError } from '../../lib/carry/problem';
import { call } from '../carry-client';
import { pendingLocal,clearLocal,pendingKey,removalAttempt,signalSignOut } from './local';
import { Profile } from './profile';

const login='/login?next=%2Faccount%2F';
const problem=(error:unknown)=>error instanceof Error?error.message:'The request could not be confirmed. Please retry.';
const action=(change:AccountChange)=>call({action:'account',change});

export function Controls({screen}:{screen:'settings'|'removal'}) {
  const [info,show]=useState<AccountInfo>();
  const [error,fail]=useState('');
  const [reset,reload]=useState(0);
  const [notice,announce]=useState('');
  const generation=useRef(0);
  const refresh=useCallback(()=>reload(x=>x+1),[]);
  useEffect(()=>{
    const run=++generation.current;
    const current=()=>generation.current===run;
    show(undefined);fail('');announce('');
    async function check() {
      try {
        const user=(await action({kind:'read'})).accountInfo;
        if(!user) throw new Error('This service needs an update to manage accounts.');
        const pending=screen==='removal'?removalAttempt():undefined;
        if(!current()) return;
        if(pending&&pending.owner===user.owner) {
          const reviewed=(await action({kind:'review',...pending})).accountInfo;
          if(!current()) return;
          if(!reviewed?.fresh) announce('Verification expired or was cancelled. Sign in again to continue.');
          show(reviewed??user);
        } else {
          if(pending) announce('The account changed. The earlier request is separate and has not been confirmed.');
          show(user);
        }
      } catch(e) {
        if(!current()) return;
        if(e instanceof CarryError&&e.status===401) {location.replace(login+screen);return;}
        fail(problem(e));
      }
    }
    void check();
    function hide(){++generation.current;show(undefined);fail('')}
    function restore(e:PageTransitionEvent) {if(e.persisted) refresh()}
    function changed(e:StorageEvent){if(!e.key||e.key==='carry:auth-event') {hide();refresh()}}
    window.addEventListener('pagehide',hide);
    window.addEventListener('pageshow',restore);
    window.addEventListener('storage',changed);
    return ()=>{
      ++generation.current;
      window.removeEventListener('pagehide',hide);
      window.removeEventListener('pageshow',restore);
      window.removeEventListener('storage',changed);
    };
  },[screen,reset,refresh]);
  if(error) return <><p role="alert">{error}</p><button className="btn" onClick={refresh}>Retry</button>
    <p><a href="/contact">Contact support</a> or <a href="/account/status">check a removal reference</a>.</p></>;
  if(!info) return <p role="status">Checking account access…</p>;
  return <>{notice&&<p role="status">{notice}</p>}{screen==='settings'?
    <Profile key={info.owner} info={info} update={show} refresh={refresh}/>:
    <Removal key={info.owner} info={info} refresh={refresh}/>}</>;
}

function Removal({info,refresh}:{info:AccountInfo;refresh:()=>void}) {
  const {owner,profile,usage:u}=info;
  const [busy,wait]=useState(false);
  const [count,local]=useState<number>();
  const [error,fail]=useState('');
  const [agreed,agree]=useState(false);
  const [confirm,type]=useState('');
  const [receipt,finish]=useState<{ref:string;status:RemovalReceipt}>();
  const [warning,warn]=useState('');
  const attempt=removalAttempt();
  const fresh=info.fresh&&attempt?.owner===owner;
  useEffect(()=>{
    let active=true;
    pendingLocal(owner).then(n=>{if(active) local(n)}).catch(()=>{if(active) local(-1)});
    return ()=>{active=false};
  },[owner]);
  async function prepare() {
    if(busy) return;
    fail('');wait(true);
    try {
      const reference=crypto.randomUUID();
      sessionStorage.setItem(pendingKey,JSON.stringify({owner,reference}));
      await action({kind:'prepare',owner,reference});
      location.assign(login+'removal');
    } catch(e){fail(problem(e));wait(false)}
  }
  async function cancel() {
    if(busy) return;
    wait(true);fail('');
    try {
      if(attempt?.owner===owner) await action({kind:'cancel',owner,reference:attempt.reference});
      sessionStorage.removeItem(pendingKey);
      location.replace('/account/settings');
    } catch(e) {fail(problem(e));wait(false)}
  }
  async function remove(event:FormEvent) {
    event.preventDefault();
    if(!fresh||!attempt||!agreed||confirm!=='DELETE'||busy) return;
    wait(true);fail('');
    const reference=attempt.reference;
    try {
      const {removal}=await action({kind:'remove',owner,revision:info.revision,reference,
        removeOwnedProjects:true,confirmation:'DELETE'});
      if(!removal) throw new Error('No receipt arrived. Keep the reference and check its status.');
      finish({ref:reference,status:removal});
      signalSignOut();
      try {
        sessionStorage.removeItem(pendingKey);
        await clearLocal(owner);
      } catch {warn('The account was removed but this browser could not clear every local copy. Clear site data on this browser after saving any unrelated drafts.')}
    } catch(e){fail(problem(e))}
    finally {wait(false)}
  }
  if(receipt) return <><Receipt status={receipt.status} code={receipt.ref}/>{warning&&<p role="alert">{warning}</p>}</>;
  return <form className="request-form" onSubmit={remove}>
    <h2>{profile.displayName}</h2>
    <p>Removing this account signs out {info.devices.length} connected sessions and permanently removes your saved workspace from the active service. You cannot undo it. <a href="/account/settings">Review or export your data</a> first.</p>
    <dl className="account-totals">
      <div className="account-row"><dt>Spaces and notes</dt><dd>{u.projects} spaces · {u.notes} notes · {u.versions} versions</dd></div>
      <div className="account-row"><dt>Files and captures</dt><dd>{u.files} files · {u.clips} clips · {u.transfers} transfers</dd></div>
      <div className="account-row"><dt>Waiting for review or processing</dt><dd>{u.reviews} edits · {u.pending} jobs</dd></div>
      <div className="account-row"><dt>Guest access</dt><dd>{u.shared} outgoing · {u.guest} incoming</dd></div>
    </dl>
    <p className="warning">{count===undefined?'Checking local drafts…':count<0?'Local storage could not be checked.':count===0?
      'No queued drafts or clips found here.':count+' local changes or uploads may be lost.'} Save unsent work on all devices before continuing. Removal also clears this browser’s account drafts.</p>
    {(u.shared>0||u.offers>0)&&<p>You have {u.offers} pending ownership offers. To keep a shared project available, stop here and finish the transfer in <a href="/app">Sharing</a>. Otherwise those projects will be removed for guests too.</p>}
    <p className="small-copy">After confirmation, workspace removal happens immediately. Access through Carry ends. Other people’s independent copies, downloaded files and offline devices may retain data. Backup, provider and worker cleanup need separate verification. A private receipt is available for 90 days. No completion date is confirmed for external copies.</p>
    {fresh&&attempt?<><h2>Last check</h2>
      <p>Save this private reference before confirming. You can <a href="/account/status">check its status</a> if confirmation is interrupted.</p>
      <code aria-label="Removal reference">{attempt.reference}</code>
      <label className="check-account"><input required type="checkbox" checked={agreed} onChange={e=>agree(e.target.checked)}/>
        Delete my owned projects, end guest access and clear unsent drafts here.</label>
      <label>Type DELETE to confirm<input required autoComplete="off" autoCapitalize="characters" spellCheck={false}
        value={confirm} onChange={e=>type(e.target.value)}/></label>
    </>:<p>Sign in to the same account again to review the final request. You can still cancel after signing in.</p>}
    {error&&<div><p role="alert">{error}</p><button type="button" onClick={refresh} className="btn">Refresh review</button></div>}
    <div className="site-actions">
      {fresh?<button type="submit" className="btn remove-now" disabled={busy||!agreed||confirm!=='DELETE'||count===undefined}>Delete my account</button>:
        <button type="button" className="btn primary" disabled={busy} onClick={prepare}>Verify my identity</button>}
      <button type="button" disabled={busy} className="btn" onClick={cancel}>Cancel removal</button>
    </div>
  </form>;
}

function Receipt({code,status}:{code:string;status:RemovalReceipt}) {
  return <section>
    <h2 aria-live="polite">Workspace removed</h2>
    <p>Access ended on {new Date(status.removedAt).toLocaleString()}. Keep this private reference to check progress until {new Date(status.expires).toLocaleDateString()}.</p>
    <code aria-label="Removal reference">{code}</code>
    {status.workerReview&&<p>Worker cleanup is awaiting verification.</p>}
    {status.providerReview&&<p>Identity provider cleanup is awaiting verification.</p>}
    {status.backupReview&&<p>Backup expiry is awaiting verification. This receipt confirms removal from the active workspace only.</p>}
    <p><a href="/contact">Ask support about a delay</a> or <a href="/">return home</a>.</p>
  </section>;
}

export function Track() {
  const [reference,set]=useState('');
  const [error,fail]=useState('');
  const [status,show]=useState<RemovalReceipt>();
  const [loading,wait]=useState(false);
  async function lookup(event:FormEvent) {
    event.preventDefault();
    fail('');wait(true);
    try {
      const result=await action({kind:'status',reference:reference.trim()});
      show(result.removal);
    } catch(e){fail(problem(e))}
    finally{wait(false)}
  }
  if(status) return <Receipt code={reference.trim()} status={status}/>;
  return <form className="request-form" onSubmit={lookup}>
    <label>Removal reference<input required value={reference} disabled={loading} spellCheck={false}
      autoComplete="off" autoCapitalize="off" onChange={e=>set(e.target.value)}/></label>
    {error&&<p role="alert">{error}</p>}
    <button className="btn primary" disabled={loading}>Check status</button>
    <p>Use the private reference from your confirmation. If you no longer have it, <a href="/contact">contact support</a>.</p>
  </form>;
}
