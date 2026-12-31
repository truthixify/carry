import { useEffect, useState } from 'react';
import { ArrowRight, Check, Copy, RefreshCw } from 'lucide-react';
import { call } from '../carry-client';
import { type Desk } from './use-desk';
import { type Access,type Command,type Invitation,type Scope,type SharePlan,type Sharing,type Role,roleNames,sharingDefaults } from '../../lib/carry/sharing';
import { displayTitle } from '../../lib/carry/contract';
import { projectTitle } from '../../lib/carry/projects';
import { RoomPage,UnsentEdits } from './feedback-room';

export type SharedTarget={space:string;note?:string;access?:Access};
type Tab='Received'|'Sent'|'Invite'|'Feedback';
const short=(t:number)=>new Date(t).toLocaleDateString(undefined,{year:'numeric',month:'short',day:'numeric'});
const roles:Role[]=['viewer','commenter','editor'];
const describe:Record<Role,string>={
  viewer:'Read the selected notes and any included references.',
  commenter:'Read, ask questions, reply and correct their own messages.',
  editor:'Revise paragraphs, discuss changes and resolve questions. Competing edits go to the owner.',
  transfer:'The recipient becomes the sole owner after accepting. Your access and earlier invitations end. Personal settings, connections and jobs stay behind.',
};
const flagText={
  files:'Linked local file previews',downloads:'Download included originals',recordings:'Include linked audio recordings',
  history:'Earlier note revisions',feedback:'Existing feedback, including private questions',
};
const flags=Object.keys(flagText) as (keyof typeof flagText)[];
const addressId=(i:Invitation)=>({invitation:i.invitation,version:i.version});
const more=(error:unknown)=>error instanceof Error?error.message:'Check your connection and try again.';

export function SharingCenter({desk:d}:{desk:Desk}) {
  const owner=d.data.owner;
  const [data,setData]=useState<Sharing>();
  const [tab,setTab]=useState<Tab>(d.panel==='feedback'?'Feedback':d.panel==='invite'?'Invite':'Received');
  const [opened,setOpened]=useState<SharedTarget|undefined>(()=>d.panel==='feedback'&&d.current?
    {space:d.current.space,note:d.current.id}:undefined);
  const [looking,look]=useState(!!d.linked.question&&!d.current);
  const [refresh,reload]=useState(0);
  const [failure,setFailure]=useState('');
  const [notice,setNotice]=useState('');
  const [copied,setCopied]=useState(false);
  const [starting,setStarting]=useState<SharedTarget>();
  useEffect(()=>{
    if(opened) return;
    let alive=true,number=0;
    const load=async()=>{
      if(document.hidden) return;
      const n=++number;
      try {
        const res=await call({action:'sharing',owner});
        if(alive&&n===number) {setData(res.sharing);setFailure('');}
      } catch(e) {if(alive&&n===number) {setData(undefined);setFailure(more(e));}}
    };
    void load();
    const check=setInterval(load,8000);
    window.addEventListener('focus',load);
    return ()=>{alive=false;clearInterval(check);window.removeEventListener('focus',load);};
  },[owner,refresh,opened]);
  useEffect(()=>{
    if(!looking||!data) return;
    const access=data.invitations.find(i=>i.state==='joined'&&i.direction==='received'&&i.space===d.linked.project&&(!i.note||i.note===d.linked.note));
    if(access) setOpened({space:access.space,note:d.linked.note,access:addressId(access)});
    else setNotice('This question is unavailable for this account. Check Shared with me.');
    look(false);
  },[looking,data,d.linked]);
  function visit(next:Tab) {
    look(false);
    d.setProblem('');setNotice('');setTab(next);setOpened(undefined);setStarting(undefined);
    reload(v=>v+1);
  }
  async function submit(command:Command,success:string) {
    const response=await d.send({action:'collaborate',...d.mutation(),command});
    if(response?.receipt) {
      setNotice(success);
      if(command.kind==='invite') {setTab('Sent');setStarting(undefined);}
      reload(v=>v+1);
    }
  }
  if(opened) return <RoomPage desk={d} target={opened} back={()=>visit(opened.access?'Received':'Feedback')}
    invite={()=>{visit('Invite');setStarting(opened);}}/>;
  const list=data?.invitations.filter(i=>i.direction===(tab==='Sent'?'sent':'received'))??[];
  return <div className="sharing-center">
    <nav aria-label="Sharing sections" className="share-nav">
      {(['Received','Sent','Feedback','Invite'] as Tab[]).map(name=>
        <button key={name} className="text-btn" aria-current={name===tab?'page':undefined}
          onClick={()=>visit(name)} disabled={d.busy}>{name}</button>)}
    </nav>
    {notice&&<p role="status" className="share-result">{notice}</p>}
    {failure&&<p role="alert">{failure}</p>}
    {tab==='Received'&&<UnsentEdits desk={d} done={()=>reload(v=>v+1)}/>}
    {tab==='Received'&&data&&<section className="share-address">
      <span>My sharing address</span>
      <div><code>{data.address}</code>
        <button type="button" className="icon" aria-label="Copy sharing address" onClick={async()=>{
          try {await navigator.clipboard.writeText(data.address);setCopied(true);}
          catch {setNotice('Select your address above and copy it.');}
        }}>{copied?<Check/>:<Copy/>}</button></div>
      <small>{copied?'Copied. ':''}Give this address to someone you know. An invitation grants access only after you accept.</small>
    </section>}
    {tab==='Invite'?<Invite desk={d} target={starting} submit={submit}/>:
      tab==='Feedback'?<>
        <p>Choose a saved note to paste feedback or follow a discussion.</p>
        {d.data.spaces.filter(s=>d.data.notes.some(n=>n.space===s.id)).map(s=>
        <section key={s.id} className="sharing-list">
          <h3>{projectTitle(d.data.spaces,s)}</h3>
          {d.data.notes.filter(n=>n.space===s.id).map(n=><button className="text-btn share-row" key={n.id}
            onClick={()=>setOpened({space:s.id,note:n.id})}>{displayTitle(n)}<ArrowRight/></button>)}
        </section>)}
        {!d.data.notes.length&&<p>Save a note first to attach a question.</p>}
      </>:<>
        <header className="share-heading">
          <h3>{tab==='Sent'?'Access you manage':'Shared with me'}</h3>
          <button type="button" className="icon" aria-label="Refresh invitations" onClick={()=>reload(v=>v+1)}><RefreshCw/></button>
        </header>
        {!data&&!failure&&<p role="status">Checking access…</p>}
        {data&&!list.length&&<p>{tab==='Sent'?'You haven’t invited anyone.':'No invitations yet.'}</p>}
        {list.map(item=><AccessRow key={item.invitation+item.version+item.state} invitation={item} submit={submit} busy={d.busy}
          read={()=>setOpened({space:item.space,note:item.note,access:addressId(item)})}/>)}
      </>}
  </div>;
}

type Submit=(cmd:Command,message:string)=>Promise<void>;
function AccessRow({invitation:i,submit,read,busy}:{invitation:Invitation;submit:Submit;read:()=>void;busy:boolean}) {
  const sent=i.direction==='sent',pending=i.state==='invited',member=i.state==='joined',transfer=i.role==='transfer';
  const [confirm,setConfirm]=useState<{command:Command;label:string;message:string}>();
  const [role,setRole]=useState(i.role);
  const access=addressId(i);
  const action=(command:Command,label:string,message:string,primary=false)=>
    <button className={'btn'+(primary?' primary':'')} disabled={busy} onClick={()=>setConfirm({command,label,message})}>{label}</button>;
  return <article className="share-entry">
    <small>{roleNames[i.role]} · {i.state}{(member||pending)&&' · Expires '+short(i.expires)}</small>
    <h4>{i.summary??(transfer?'Project transfer':'Invitation closed')}</h4>
    <small>{sent?'To ':'From '}<code>{i.address}</code></small>
    {i.counts&&<p>{i.counts.notes} notes · {i.counts.files} linked files · {i.counts.threads} earlier discussions</p>}
    {i.permissions&&<p>{describe[i.role]} {flags.filter(k=>i.permissions?.[k]).map(k=>flagText[k]).join(' · ')}</p>}
    {confirm?<div className="share-confirm">
      <p>{confirm.label} for {i.summary}? {transfer&&confirm.command.kind==='respond'&&confirm.command.choice==='takeOwnership'&&
        'You will own the project and its files. Other people will lose access.'}</p>
      <div className="desk-actions">
        <button className="btn primary" disabled={busy} onClick={()=>submit(confirm.command,confirm.message)}>Confirm {confirm.label.toLowerCase()}</button>
        <button className="btn" disabled={busy} onClick={()=>setConfirm(undefined)}>Cancel</button>
      </div>
    </div>:<div className="desk-actions">
      {!sent&&pending&&<>
        {action({kind:'respond',access,choice:transfer?'takeOwnership':'accept'},transfer?'Take ownership':'Accept',transfer?'Project received.':'Invitation accepted.',true)}
        {action({kind:'respond',access,choice:'decline'},'Decline','Invitation declined.')}
      </>}
      {!sent&&member&&<>
        <button className="btn primary" onClick={read}>Open shared work</button>
        {action({kind:'leave',access},'Leave','You left this project.')}
      </>}
      {sent&&member&&<>
        <label>Role<select value={role} onChange={e=>setRole(e.target.value as Role)}>{roles.map(r=><option key={r} value={r}>{roleNames[r]}</option>)}</select></label>
        {role!==i.role&&action({kind:'role',access,role:role as Exclude<Role,'transfer'>},'Change role','Role changed.')}
      </>}
      {sent&&(pending||member)&&action({kind:'withdraw',access},pending?'Withdraw invitation':'Remove access',pending?'Invitation withdrawn.':'Access removed.')}
    </div>}
  </article>;
}

function Invite({desk:d,target,submit}:{desk:Desk;target?:SharedTarget;submit:Submit}) {
  const [space,setSpace]=useState(target?.space??d.project?.id??d.current?.space??d.data.spaces[0]?.id??'');
  const [note,setNote]=useState(target?.note??'');
  const [recipient,setRecipient]=useState('');
  const [role,setRole]=useState<Role>('viewer');
  const [days,setDays]=useState(7);
  const [rights,setRights]=useState(sharingDefaults);
  const [plan,setPlan]=useState<SharePlan>();
  const [loading,setLoading]=useState(false);
  const [confirmed,check]=useState(false);
  const [error,setError]=useState('');
  const transfer=role==='transfer';
  const current=d.data.spaces.find(s=>s.id===space);
  const notes=d.data.notes.filter(n=>n.space===space&&!current?.organization?.items[n.id]?.private);
  const selected=notes.some(n=>n.id===note);
  if(!current) return <p>Save a project before inviting someone.</p>;
  async function inspect() {
    setLoading(true);setError('');check(false);d.setProblem('');
    try {
      const scope:Scope={space,note:!transfer&&selected?note:undefined,role,recipient:recipient.trim(),
        expires:Date.now()+days*86400_000,...(transfer?{files:true,downloads:true,history:true,recordings:true,feedback:true}:rights)};
      const response=await call({action:'previewShare',owner:d.data.owner,scope});
      setPlan(response.sharePlan);
    } catch(e) {setError(more(e));}
    finally {setLoading(false);}
  }
  if(plan) return <section className="share-plan">
    <small>{transfer?'Offer ownership':'Invitation preview'} · {roleNames[plan.scope.role]} · Expires {short(plan.scope.expires)}</small>
    <h3>{plan.title}</h3>
    <p>To <code>{plan.scope.recipient}</code></p>
    <p>{describe[plan.scope.role]}</p>
    <h4>Included notes</h4>
    <ul>{plan.items.map(n=><li key={n.id}>{n.title||'Untitled note'} · Revision {n.revision}</li>)}</ul>
    <p>{plan.excluded} private or removed notes excluded. {!transfer&&'Later edits to these notes will be visible. New notes and new file links need separate permission.'}</p>
    <h4>Files and earlier work</h4>
    <ul>
      {plan.attachments.map(f=><li key={f.file+f.revision}>{f.name} · Revision {f.revision}</li>)}
      {!plan.attachments.length&&<li>No original files</li>}
      <li>{plan.scope.history?'Includes earlier note versions':'Current versions only'} · {plan.threads} earlier discussions</li>
      <li>{plan.scope.downloads?'Downloads allowed':'Downloads off'} · {plan.scope.recordings?'Recordings included':'Recordings excluded'}</li>
    </ul>
    {!transfer&&<p>New shared discussions on the selected notes will be visible. Connections, inbox and personal memory remain private.</p>}
    {transfer&&<label className="share-flag"><input type="checkbox" checked={confirmed} onChange={e=>check(e.target.checked)}/>I understand I will lose access when the recipient accepts.</label>}
    <div className="desk-actions">
      <button className="btn primary" disabled={d.busy||transfer&&!confirmed} onClick={()=>submit({kind:'invite',scope:plan.scope,proof:plan.proof},
        transfer?'Transfer offered. Ownership stays with you until acceptance.':'Invitation sent inside Carry.')}>{transfer?'Offer ownership':'Send invitation'}</button>
      <button className="btn" disabled={d.busy} onClick={()=>{setPlan(undefined);d.setProblem('');}}>Edit invitation</button>
    </div>
  </section>;
  return <form className="share-invite" onSubmit={e=>{e.preventDefault();void inspect();}}>
    <fieldset disabled={loading}>
      <label>Recipient’s sharing address<input required value={recipient} placeholder="Paste the address from Carry" autoComplete="off"
        onChange={e=>setRecipient(e.target.value.trim())}/></label>
      <div className="share-fields">
        <label>Project<select value={space} onChange={e=>{setSpace(e.target.value);setNote('');}}>
          {d.data.spaces.map(s=><option key={s.id} value={s.id}>{projectTitle(d.data.spaces,s)}</option>)}
        </select></label>
        {!transfer&&<label>Include<select value={selected?note:''} onChange={e=>setNote(e.target.value)}>
          <option value="">Current non-private notes</option>
          {notes.map(n=><option key={n.id} value={n.id}>{displayTitle(n)}</option>)}
        </select></label>}
        <label>Role<select value={role} onChange={e=>setRole(e.target.value as Role)}>
          {[...roles,'transfer' as const].map(r=><option key={r} value={r}>{roleNames[r]}</option>)}
        </select></label>
        <label>{transfer?'Offer expires in':'Access expires in'}<select value={days} onChange={e=>setDays(Number(e.target.value))}>
          {[1,7,14,30,90,365].map(v=><option key={v} value={v}>{v} {v===1?'day':'days'}</option>)}
        </select></label>
      </div>
      <p>{describe[role]}</p>
      {transfer?<p>Review every note, file, recording, thread and earlier revision. Move private work out before requesting a transfer.</p>:
        <fieldset><legend>Optional access</legend>
          {flags.map(k=><label key={k} className="share-flag">
            <input type="checkbox" checked={rights[k]} disabled={['downloads','recordings'].includes(k)&&!rights.files}
              onChange={e=>setRights({...rights,[k]:e.target.checked,...(k==='files'&&!e.target.checked&&{downloads:false,recordings:false})})}/>
            {flagText[k]}
          </label>)}
        </fieldset>}
      {error&&<p role="alert">{error}</p>}
      <button type="submit" className="btn primary" disabled={loading||!recipient||(!notes.length&&!transfer)}>{loading?'Checking…':'Preview access'}</button>
    </fieldset>
  </form>;
}
