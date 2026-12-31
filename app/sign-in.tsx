'use client';

import { useEffect, useState, type FormEvent } from 'react';
import { ArrowLeft, ArrowRight, Check, Copy, Eye, EyeOff } from 'lucide-react';
import { call } from './carry-client';
import { Logo, Issue } from './components/common';
import type { Reply } from '../lib/carry/contract';
import './site.css';

const errors: Record<string,string> = {
  expired:'This sign-in has expired. Start again to continue.',
  cancelled:'Sign-in was cancelled. You can try again.',
  verify:'Verify your email before continuing.',
  configuration:'This server isn’t ready for sign-in yet.',
  unavailable:'The sign-in service is unavailable. Try again shortly.',
  logout:'You’re signed out of Carry. Your account provider couldn’t confirm sign-out.',
};

export function SignIn({signup=false,next,error}:{signup?:boolean;next:string;error?:string}) {
  const [mode, setMode]=useState<'signIn'|'register'|'recover'>(signup?'register':'signIn');
  const [identity,setIdentity]=useState<Reply['identity']>();
  const [existingTest,setExistingTest]=useState(false);
  const [working,setWorking]=useState(false);
  const [issue,setIssue]=useState(error ? errors[error] || errors.expired : '');
  const [retry,setRetry]=useState(0);
  const [shown,setShown]=useState(false);
  const [recovery,setRecovery]=useState<string>();
  const [copied,setCopied]=useState(false);
  const [handle,setHandle]=useState('');
  const [password,setPassword]=useState('');
  const [key,setKey]=useState('');
  const [invitation,setInvitation]=useState('');
  const newUser=mode==='register';
  const invited=identity==='invite';
  const minLength=invited?15:10;
  const recover=mode==='recover';
  useEffect(()=>{
    let active=true;
    call({action:'options'}).then(value=>{if(active) { setIdentity(value.identity); setExistingTest(!!value.testAccounts); }})
      .catch(()=>{if(active) setIdentity('unavailable');});
    return ()=>{active=false;};
  },[retry]);

  function leave() {
    localStorageSafeSignal();
    window.location.replace(next);
  }
  function change(action:typeof mode) {
    setIssue(''); setPassword(''); setKey(''); setShown(false); setMode(action);
  }
  async function submit(e:FormEvent) {
    e.preventDefault();
    if (working) return;
    setWorking(true); setIssue('');
    try {
      const fields={handle:handle.trim(),password,label:'Web' as const};
      const response=await call(mode==='recover'?{action:mode,...fields,recovery:key.trim()}:
        mode==='register'?{action:mode,...fields,invitation:invited?invitation.trim():undefined}:{action:mode,...fields});
      setPassword(''); setKey(''); setInvitation('');
      if (response.recovery) {setRecovery(response.recovery);localStorageSafeSignal();}
      else leave();
    } catch (e) {
      setIssue(e instanceof Error ? e.message : 'Sign-in failed. Please try again.');
    } finally { setWorking(false); }
  }
  const query='?next='+encodeURIComponent(next);
  const title=newUser?'Create your account':recover?'Restore access':'Welcome back';
  return <main className="access">
    <header><a href="/" aria-label="Carry home"><Logo /></a><a href="/help">Help</a></header>
    <section className="access-main">
      {recovery ? <>
        <h1>Keep your recovery code</h1>
        <p>Save this code somewhere private. You’ll need it if you forget your passphrase. It’s shown only once.</p>
        <div className="recovery"><code>{recovery}</code>
          <button type="button" className="btn" onClick={async()=>{
            try {await navigator.clipboard.writeText(recovery);setCopied(true);}
            catch {setIssue('Select and copy the code by hand.');}
          }}>{copied?<Check />:<Copy />}{copied?'Copied':'Copy code'}</button>
        </div>
        {issue && <Issue message={issue}/>}
        <button className="btn primary" onClick={leave}>Open workspace <ArrowRight /></button>
      </> : <>
        <h1>{title}</h1>
        {!!issue && <Issue message={issue} />}
        {!identity ? <div aria-label="Opening sign-in" role="status" className="access-loader"><div /><div /><div /></div>
        : identity==='unavailable' ? <>
          <p>Account access is unavailable on this server. Reconnect or contact the person running Carry.</p>
          <button className="btn" onClick={()=>{setIdentity(undefined);setRetry(retry+1);}}>Try again</button>
        </> : identity==='workos' ? <>
          <p>Use WorkOS to {newUser?'create your private workspace':'sign in or recover your account'}.</p>
          <a href={'/auth/start'+query+'&mode='+(newUser?'signup':'signin')} className="btn primary">Continue with WorkOS <ArrowRight /></a>
          {existingTest && !newUser && <button className="text-btn" type="button"
            onClick={()=>{change('signIn');setIdentity('invite');}}>Use an existing test account</button>}
        </> :
          <form onSubmit={submit} aria-busy={working}>
            <p className="access-hint">{invited?
              newUser?'Use your one-time invitation to join the private test. Use fictional notes only.':
              'Private test workspace. Use the account you created with your invitation.':
              'Development account on this server. Use a test username and passphrase.'}</p>
            {invited && newUser && <>
              <label htmlFor="invitation">Invitation code</label>
              <input id="invitation" type="password" spellCheck={false} autoCapitalize="none" autoComplete="off"
                required maxLength={128} value={invitation} onChange={e=>setInvitation(e.target.value)}/>
            </>}
            <label htmlFor="handle">Username</label>
            <input id="handle" autoComplete="username" spellCheck={false} autoCapitalize="none"
              required pattern="[a-zA-Z0-9_.\-]{3,40}" title="Use 3–40 letters, numbers, periods, hyphens or underscores."
              aria-describedby={newUser?'handle-hint':undefined} value={handle} onChange={e=>setHandle(e.target.value)} />
            {newUser && <small id="handle-hint">3–40 letters, numbers, periods, hyphens or underscores.</small>}
            {recover && <>
              <label htmlFor="recovery">Recovery code</label>
              <input id="recovery" required autoComplete="off" spellCheck={false} autoCapitalize="none" value={key} onChange={e=>setKey(e.target.value)}/>
            </>}
            <label htmlFor="passphrase">{recover?'New passphrase':'Passphrase'}</label>
            <div className="password">
              <input id="passphrase" required type={shown?'text':'password'} autoComplete={newUser||recover?'new-password':'current-password'}
                minLength={minLength} maxLength={256} aria-describedby={mode!=='signIn'?'password-hint':undefined}
                value={password} onChange={e=>setPassword(e.target.value)}/>
              <button type="button" aria-label={shown?'Hide passphrase':'Show passphrase'} onClick={()=>setShown(!shown)}>{shown?<EyeOff/>:<Eye/>}</button>
            </div>
            {mode!=='signIn' && <small id="password-hint">At least {minLength} characters.{recover?' This signs out other devices.':''}</small>}
            <button className="btn primary" type="submit" disabled={working}>
              {working?'Please wait…':newUser?'Create account':recover?'Reset passphrase':'Sign in'} {!working && <ArrowRight/>}
            </button>
            {mode==='signIn' && <button className="text-btn" type="button" onClick={()=>change('recover')}>Forgot your passphrase?</button>}
          </form>}
        <div className="access-bottom">
          {existingTest && invited && !recover ? <button type="button" className="text-btn" onClick={()=>{change('signIn');setIdentity('workos');}}>Back to WorkOS</button> :
          recover?<button type="button" className="text-btn" onClick={()=>change('signIn')}><ArrowLeft /> Back to sign in</button> :
            <>{newUser?'Already have an account?':'New to Carry?'} <a href={(newUser?'/login':'/signup')+query}>{newUser?'Sign in':'Create account'}</a></>}
        </div>
      </>}
    </section>
    <footer><a href="/privacy">Privacy</a></footer>
  </main>;
}

export function localStorageSafeSignal() {
  try { localStorage.removeItem('carry:prepared:v1'); } catch {}
  try { localStorage.setItem('carry:auth-event',crypto.randomUUID()); } catch {}
}
