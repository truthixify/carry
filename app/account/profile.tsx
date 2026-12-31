'use client';

import { useEffect,useState,type FormEvent } from 'react';
import { call } from '../carry-client';
import { languages,type AccountInfo,type Preferences } from '../../lib/carry/settings';
import { pendingLocal } from './local';

const labels:Record<Preferences['language'],string>={
  en:'English',fr:'Français',es:'Español',de:'Deutsch',it:'Italiano',pt:'Português',ar:'العربية',ja:'日本語',zh:'中文',hi:'हिन्दी',yo:'Yorùbá',
};
const formatBytes=(value:number)=>new Intl.NumberFormat(undefined,{maximumFractionDigits:1}).format(value/(1024*1024))+' MB';

export function Profile({info,refresh,update}:{info:AccountInfo;refresh:()=>void;update:(info:AccountInfo)=>void}) {
  const {owner,usage:u}=info;
  const [profile,set]=useState(info.profile);
  const [busy,wait]=useState(false);
  const [error,fail]=useState('');
  const [notice,announce]=useState('');
  const [remaining,estimate]=useState<number>();
  const [pending,count]=useState<number>();
  const zones=[...new Set(['UTC',new Intl.DateTimeFormat().resolvedOptions().timeZone,
    info.profile.zone,...(typeof Intl.supportedValuesOf==='function'?Intl.supportedValuesOf('timeZone'):[])])];
  const dates=new Intl.DateTimeFormat(profile.language,{dateStyle:profile.dateFormat,timeStyle:'short',timeZone:profile.zone});
  useEffect(()=>{
    let current=true;
    navigator.storage?.estimate?.().then(v=>{
      if(current&&v.quota!==undefined&&v.usage!==undefined) estimate(Math.max(0,v.quota-v.usage));
    }).catch(()=>{});
    pendingLocal(owner).then(v=>{if(current) count(v)}).catch(()=>{});
    return ()=>{current=false};
  },[owner]);
  function change<K extends keyof Preferences>(key:K,value:Preferences[K]) {
    set({...profile,[key]:value});
    announce('');
  }
  async function run(task:()=>Promise<void>) {
    if(busy) return;
    wait(true);announce('');fail('');
    try {await task()}
    catch(e){fail(e instanceof Error?e.message:'No confirmation arrived. Check your connection and try again.')}
    finally{wait(false)}
  }
  function save(event:FormEvent) {
    event.preventDefault();
    void run(async()=>{
      const reply=await call({action:'account',change:{kind:'save',owner,version:info.version,profile}});
      if(!reply.accountInfo) throw new Error('Profile save was not confirmed.');
      update(reply.accountInfo);set(reply.accountInfo.profile);announce('Profile saved to your account.');
    });
  }
  function revoke(device:string) {
    void run(async()=>{
      await call({action:'revoke',owner,device});
      refresh();
    });
  }
  function download() {
    void run(async()=>{
      const data=(await call({action:'account',change:{kind:'export',owner}})).accountInfo;
      if(!data?.personal||data.owner!==owner) throw new Error('Could not prepare an account export.');
      const copy={profile:data.profile,provider:data.identity,devices:data.devices.map(({label,seen})=>({label,seen})),
        usage:data.usage,...data.personal};
      const a=document.createElement('a');
      a.href=URL.createObjectURL(new Blob([JSON.stringify(copy,null,2)],{type:'application/json'}));
      a.download='Carry account.json';
      a.click();
      setTimeout(()=>URL.revokeObjectURL(a.href),30_000);
      announce('Account download requested. Keep the copy private.');
    });
  }
  const feedback=<>{error&&<div><p role="alert">{error}</p><button type="button" className="btn" onClick={refresh}>Reload account</button></div>}
    {notice&&<p role="status">{notice}</p>}</>;
  return <>
    <a href="/app">Return to workspace</a>
    <section className="account-section">
      <h2>Profile</h2>
      <p className="small-copy">These settings follow your account. Your display name can be visible when you share. The language sets date formats and your preferred language for work. Interface text is currently English.</p>
      <form onSubmit={save} className="request-form">
        <label>Display name<input required autoComplete="off" maxLength={80} value={profile.displayName}
          onChange={e=>change('displayName',e.target.value)}/></label>
        <div className="two-fields">
          <label>Time zone<select value={profile.zone} onChange={e=>change('zone',e.target.value)}>
            {zones.map(zone=><option key={zone} value={zone}>{zone.replaceAll('_',' ')}</option>)}
          </select></label>
          <label>Language<select value={profile.language} onChange={e=>change('language',e.target.value as Preferences['language'])}>
            {languages.map(lang=><option key={lang} value={lang}>{labels[lang]}</option>)}
          </select></label>
          <label>Week starts on<select value={profile.weekStarts} onChange={e=>change('weekStarts',e.target.value as Preferences['weekStarts'])}>
            {['Monday','Sunday','Saturday'].map(day=><option key={day}>{day}</option>)}
          </select></label>
          <label>Date format<select value={profile.dateFormat} onChange={e=>change('dateFormat',e.target.value as Preferences['dateFormat'])}>
            {(['short','medium','long'] as const).map(style=><option key={style} value={style}>
              {new Intl.DateTimeFormat(profile.language,{dateStyle:style,timeZone:profile.zone}).format(new Date())}
            </option>)}
          </select></label>
        </div>
        <p className="small-copy">Current local time · {dates.format(Date.now())}</p>
        <button className="btn primary" disabled={busy||!profile.displayName.trim()}>Save profile</button>
        {feedback}
      </form>
    </section>
    <section className="account-section">
      <h2>Access and recovery</h2>
      <p>{info.identity==='workos'?'WorkOS verifies this account. Use its sign-in screen to recover access.':'Use your saved recovery code to reset your passphrase from the sign-in page.'} <a href="/help">Recovery help</a></p>
      {info.devices.map(device=><div key={device.id} className="account-row">
        <span>{device.label}{device.id===info.device?' · This browser':''}<small>Last active {dates.format(device.seen)}</small></span>
        {device.id!==info.device&&<button type="button" className="btn" disabled={busy} onClick={()=>revoke(device.id)}>Revoke</button>}
      </div>)}
      <p className="small-copy">Revoking access stops the next request. An offline device can retain local drafts. Choose Account &amp; devices in the workspace to sign out everywhere.</p>
    </section>
    <section className="account-section">
      <h2>This browser</h2>
      <p>{remaining!==undefined?'Estimated free site storage · '+formatBytes(remaining):'This browser hasn’t provided a storage estimate.'}
        {pending!==undefined?' · '+pending+' unsent items.':' Local work could not be counted.'}</p>
      <p>Use browser zoom and system contrast settings to read the workspace. <a href="/accessibility">Keyboard and access options</a></p>
    </section>
    <section className="account-section">
      <h2>Workspace access</h2>
      <p>{u.shared} outgoing invitations or grants · {u.guest} guest memberships or invitations · {u.connections} connector records.</p>
      <p>Use Sharing to review people and roles, Files &amp; sources to manage connectors and Review &amp; alerts for pending changes. Recording is always an explicit choice. No personal learning or push service is enabled by these settings.</p>
      <p>{u.notes} notes · {u.versions} saved versions · {formatBytes(u.fileBytes)} in file revisions · {u.clips} stored captures.</p>
    </section>
    <section className="account-section">
      <h2>Take a copy</h2>
      <p>Download profile data, device activity, file names, counts and your project list. For note content and original attachments use Import &amp; export in your workspace.</p>
      <div className="site-actions"><button type="button" className="btn" onClick={download} disabled={busy}>Download account data</button>
        <a href="/app">Open workspace</a></div>
    </section>
    <h2>Remove this account</h2>
    <p>Sign in again to confirm permanent removal. You can cancel before confirming. <a href="/account/removal">Review account deletion</a></p>
  </>;
}
