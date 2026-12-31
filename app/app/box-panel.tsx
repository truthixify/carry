import { useState } from 'react';
import { ArrowLeft, Cloud, RefreshCw } from 'lucide-react';
import { boxExamples, type BoxAccount, type BoxLink, type BoxRequest, type BoxSample } from '../../lib/carry/box';
import type { Desk } from './use-desk';

type Props={desk:Desk;space:string};
function command(d:Desk,space:string,c:BoxRequest['command']) {
  return d.send({action:'box',...d.mutation(),space,command:c});
}

export function Connections({desk:d,space}:Props) {
  const choices=d.data.library?.boxOptions??[];
  const links=d.data.library?.box?.filter(item=>item.space===space)??[];
  const [choose,setChoose]=useState(false);
  const [option,setOption]=useState<BoxAccount>();
  const [purpose,setPurpose]=useState('');
  const [allow,setAllow]=useState(false);
  if(!choices.length&&!links.length) return null;
  const active=choices.find(o=>o.account===option);
  const linked=links.some(o=>o.account===option);
  const busy=d.busy||!d.online;
  async function connect() {
    if(!active||linked||!purpose.trim()) return;
    const result=await command(d,space,{kind:'connect',account:active.account,purpose,exportCopies:!!active.folder&&allow});
    if(result?.receipt) {setOption(undefined);setPurpose('');setAllow(false);setChoose(false);}
  }
  return <details className="box-sources">
    <summary><Cloud aria-hidden="true"/>Box sources{links.length?' · '+links.length:''}</summary>
    {!choices.some(o=>!o.sample)&&<p className="muted">Sample accounts only. No live Box account is connected.</p>}
    {links.map(item=><Connection key={item.id} desk={d} space={space} link={item}/>)}
    {choose?<div className="box-config">
      <label>Box account<select value={option??''} onChange={e=>{setOption(e.target.value as BoxAccount);setAllow(false);}}>
        <option value="">Select account</option>
        {choices.map(o=><option key={o.account} value={o.account}>{o.label}</option>)}
      </select></label>
      {active&&(linked?<p>This source is already in this project. Refresh the existing connection.</p>:<>
        <p>{active.sample?'Simulated grant':'Provider grant'} · <code>{active.grant}</code> can read and write across the account.
          Carry will read only file {active.item} for this project.</p>
        <label>Intended use<input placeholder="For example, check survey totals" value={purpose} maxLength={120}
          onChange={e=>setPurpose(e.target.value)}/></label>
        {active.folder&&<label className="box-check"><input type="checkbox" checked={allow} onChange={e=>setAllow(e.target.checked)}/>
          <span>Allow separate copies in folder {active.folder}. Each copy requires review and approval.</span></label>}
      </>)}
      <div className="desk-actions">
        <button className="btn primary" disabled={busy||!active||linked||!purpose.trim()} onClick={connect}>
          {active?.sample?'Import sample file':'Connect selected file'}</button>
        <button className="btn" disabled={d.busy} onClick={()=>{setChoose(false);setAllow(false);}}>Cancel</button>
      </div>
    </div>:choices.some(o=>!links.some(l=>l.account===o.account))&&<button className="text-btn" onClick={()=>setChoose(true)}>Choose Box source</button>}
  </details>;
}

function Connection({desk:d,space,link:l}:Props&{link:BoxLink}) {
  const [example,setExample]=useState(l.scenario);
  const [removing,remove]=useState(false);
  const [preparing,prepare]=useState(false);
  const [note,pick]=useState(d.current?.space===space?d.current.id:'');
  const [name,rename]=useState('Study notes');
  const notes=d.data.notes.filter(n=>n.space===space);
  const selected=notes.find(n=>n.id===note);
  const okay=['active','moved','renamed'].includes(l.status);
  const busy=d.busy||!d.online;
  const connection=l.id;
  return <section aria-label={l.label} className="box-connection">
    <h4>{l.label}</h4>
    <p>{l.name} · Revision {l.revision}<br/>{l.purpose}</p>
    <p className="muted">{l.grant} · Read file {l.item}{l.folder?' · Approved copies to folder '+l.folder:' · No exports'}</p>
    <p role="status">{l.statusText}</p>
    {l.sample&&l.status!=='revoked'&&<details className="box-example">
      <summary>Simulate a provider change</summary>
      <label>Sample change<select value={example} onChange={e=>setExample(e.target.value as BoxSample)}>
        {Object.entries(boxExamples).map(([key,value])=><option value={key} key={key}>{value}</option>)}
      </select></label>
      <button className="text-btn" disabled={busy||!example||example===l.scenario}
        onClick={()=>example&&command(d,space,{kind:'simulate',connection,scenario:example})}>Change sample</button>
      <small>Refresh to see the new result in Carry.</small>
    </details>}
    <div className="desk-actions">
      {l.status!=='revoked'&&<button className="btn" disabled={busy} onClick={()=>command(d,space,{kind:'refresh',connection})}>
        <RefreshCw/>Refresh file</button>}
      {okay&&l.folder&&!!notes.length&&!preparing&&<button className="btn" onClick={()=>prepare(true)}>Export a copy</button>}
      {!removing&&<button className="text-btn" onClick={()=>remove(true)}>Remove connection</button>}
    </div>
    {removing&&<div>
      <p>Stop access to this file and cancel pending exports. Copies already delivered stay at their destination.</p>
      <div className="desk-actions"><button className="btn" disabled={busy} onClick={()=>command(d,space,{kind:'disconnect',connection})}>Confirm removal</button>
        <button className="text-btn" onClick={()=>remove(false)}>Keep connection</button></div>
    </div>}
    {preparing&&okay&&l.folder&&<div className="box-config">
      <p>Copy the saved title, paragraphs, lists and tables as plain text. Up to 2,000 characters. Review the full copy before approval.</p>
      <label>Saved note<select value={note} onChange={e=>pick(e.target.value)}>
        <option value="">Select a note</option>
        {notes.map(n=><option value={n.id} key={n.id}>{n.title||'Untitled note'} · Revision {n.revision}</option>)}
      </select></label>
      <label>Copy name<input value={name} maxLength={90} onChange={e=>rename(e.target.value)}/></label>
      <small>A unique suffix protects existing files.</small>
      <div className="desk-actions">
        <button className="btn primary" disabled={busy||!selected||!name.trim()} onClick={async e=>{
          if(!selected) return;
          const from=e.currentTarget;
          const result=await command(d,space,{kind:'preview',connection,note:selected.id,base:selected.revision,name});
          if(result?.receipt?.decision) d.inbox(from,result.receipt.decision);
        }}>Preview copy</button>
        <button className="text-btn" onClick={()=>prepare(false)}><ArrowLeft/>Cancel export</button>
      </div>
    </div>}
  </section>;
}
