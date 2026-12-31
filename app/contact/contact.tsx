'use client';

import { useRef,useState,type FormEvent } from 'react';
import { call } from '../carry-client';
import type { Request } from '../../lib/carry/contract';
import type { ContactStatus } from '../../lib/carry/contact';

type Message=NonNullable<Extract<Request,{action:'support'}>['message']>;
const topics:Message['topic'][]=['Access','Installation','Accessibility','Account removal','Problem with Carry'];

export function Contact() {
  const [status,setStatus]=useState<ContactStatus>();
  const [checking,setChecking]=useState(false);
  const [topic,choose]=useState<Message['topic']>('Access');
  const [message,edit]=useState('');
  const [reference,save]=useState('');
  const attempt=useRef('');
  const [busy,setBusy]=useState(false);
  const [error,fail]=useState('');
  function change(check:boolean) {
    setChecking(check);
    fail('');
    setStatus(undefined);
    save('');
    attempt.current='';
  }
  async function send(event:FormEvent) {
    event.preventDefault();
    if(busy) return;
    setBusy(true);
    fail('');
    try {
      const code=checking?reference.trim():(attempt.current ||= crypto.randomUUID());
      const result=await call({action:'support',reference:code,...!checking&&{message:{topic,body:message.trim()}}});
      if(!result.support) throw new Error('No receipt arrived. Retry to confirm.');
      save(code);
      setStatus(result.support);
      edit('');
    } catch(e) {fail(e instanceof Error?e.message:'The request couldn’t be confirmed. Please retry.')}
    finally {setBusy(false)}
  }
  return <form className="request-form" onSubmit={send} aria-busy={busy}>
    {status?<>
      <h2 aria-live="polite">{status.response?'Support replied':'Request received'}</h2>
      {status.response?<p>{status.response}</p>:<p>Save this private reference to check for a reply. It expires on {new Date(status.until).toLocaleDateString()}.</p>}
      <output aria-label="Private reference">{reference}</output>
      <div className="site-actions"><button type="button" className="btn" onClick={()=>change(true)}>Check another request</button>
        <button type="button" className="text-btn" onClick={()=>change(false)}>New request</button></div>
    </>:<>
      {checking?<label>Private reference<input required autoComplete="off" spellCheck={false} autoCapitalize="off" maxLength={36} value={reference} onChange={e=>save(e.target.value)}/></label>
      :<>
        <label>Topic<select value={topic} onChange={e=>choose(e.target.value as Message['topic'])}>
          {topics.map(t=><option key={t}>{t}</option>)}</select></label>
        <label>Message<textarea required minLength={8} rows={5} maxLength={2000} value={message} onChange={e=>edit(e.target.value)} aria-describedby="report-hint"/></label>
        <small id="report-hint">Include the device and the step that failed. Keep notes, names, passwords and codes out of the message. Only this topic and message go to support. No files or logs are attached.</small>
      </>}
      {error&&<p role="alert">{error}</p>}
      <div className="site-actions">
        <button className="btn primary" disabled={busy}>{busy?'Checking…':checking?'Check status':'Send request'}</button>
        <button type="button" disabled={busy} className="text-btn" onClick={()=>change(!checking)}>{checking?'Write a message':'I have a reference'}</button>
      </div>
    </>}
  </form>;
}
