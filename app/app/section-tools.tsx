import { useState } from 'react';
import { EvidencePicker } from './evidence';
import { Check, CornerDownRight, Plus, X } from 'lucide-react';
import type { Block, InkPage } from '../../lib/carry/contract';
import { displayTitle } from '../../lib/carry/contract';
import type { LinkedPhoto } from '../../lib/carry/sources';
import { safeLink, textOf, type Annotation, type Sticker, type Table } from '../../lib/carry/document';
import type { Desk } from './use-desk';
import type { Selection } from './drafts';

export function TableEditor({table:b,change}:{table:Table;change:(block:Block,key?:string)=>void}) {
  const rows=b.rows,columns=rows[0]?.length??1;
  return <div className="table-edit">
    <div className="table-scroll">
      <table><tbody>{rows.map((row,r)=><tr key={r}>{row.map((value,c)=><td key={c}>
        <input aria-label={`Row ${r+1}, column ${c+1}`} value={value} maxLength={8000}
          placeholder={r===0?'Column '+(c+1):''} onChange={e=>{
            const next=rows.map((a,i)=>i===r?a.map((cell,j)=>j===c?e.target.value:cell):a);
            change({...b,rows:next},b.id+'/'+r+'/'+c);
          }}/>
      </td>)}</tr>)}</tbody></table>
    </div>
    <div className="section-buttons">
      <button className="text-btn" disabled={rows.length>=200} onClick={()=>change({...b,rows:[...rows,Array(columns).fill('')]})}><Plus/>Row</button>
      <button className="text-btn" disabled={columns>=16} onClick={()=>change({...b,rows:rows.map(r=>[...r,''])})}><Plus/>Column</button>
      {rows.length>1&&<button className="text-btn muted" onClick={()=>change({...b,rows:rows.slice(0,-1)})}>Remove last row</button>}
      {columns>1&&<button className="text-btn muted" onClick={()=>change({...b,rows:rows.map(r=>r.slice(0,-1))})}>Remove last column</button>}
    </div>
  </div>;
}

export function ListEditor({block:b,change}:{block:Block;change:(block:Block,key?:string)=>void}) {
  const items=b.items as string[];
  return <div className="list-edit">
    {items.map((value,i)=><div key={i}>
      <span>{b.ordered?i+1+'.':'•'}</span>
      <input aria-label={'List item '+(i+1)} value={value} maxLength={16000} onChange={e=>
        change({...b,items:items.map((a,j)=>j===i?e.target.value:a)},b.id+'/'+i)}
        onKeyDown={e=>{
          if(e.key==='Enter'&&!e.nativeEvent.isComposing) {
            e.preventDefault();
            const row=e.currentTarget.parentElement;
            const at=e.currentTarget.selectionStart??value.length;
            const next=[...items];next.splice(i,1,value.slice(0,at),value.slice(at));
            change({...b,items:next});
            requestAnimationFrame(()=>row?.nextElementSibling?.querySelector('input')?.focus());
          }
        }}/>
      <button className="icon" aria-label={'Remove list item '+(i+1)} disabled={items.length===1}
        onClick={()=>change({...b,items:items.filter((_,j)=>j!==i)})}><X/></button>
    </div>)}
    <button className="text-btn" disabled={items.length>=300} onClick={()=>change({...b,items:[...items,'']})}><Plus/>List item</button>
  </div>;
}

export function PageObject({box,change,pages}:{box:Sticker|LinkedPhoto;change:(block:Block,key?:string)=>void;pages:InkPage[]}) {
  return <div className="section-form">
    {box.kind==='sticker'&&<label>Text on paper<input maxLength={16000} value={box.text} onChange={e=>change({...box,text:e.target.value},box.id)}/></label>}
    <label>Sheet<select value={box.page} onChange={e=>change({...box,page:e.target.value})}>
      {pages.map((p,i)=><option key={p.id} value={p.id}>{p.label||'Page '+(i+1)}</option>)}
    </select></label>
    <div className="box-controls">{(['x','y','width','height'] as const).map(field=>{
      const limit={x:768-box.width,y:1024-box.height,width:768-box.x,height:1024-box.y}[field];
      return <label key={field}>{({x:'Left',y:'Top',width:'Width',height:'Height'})[field]}
        <input type="range" min={field==='x'||field==='y'?0:box.kind==='sticker'?1:28} max={limit} value={box[field]}
          onChange={e=>change({...box,[field]:Number(e.target.value)},box.id+field)}/>
      </label>;
    })}</div>
  </div>;
}

export function PassageForm({desk:d,selection,style,close,commit,existing}:{
  desk:Desk;selection:Selection;style:Annotation['style'];close:()=>void;commit:(block:Block)=>void;existing?:Annotation;
}) {
  const [text,setText]=useState(existing?.text??'');
  const [author,setAuthor]=useState(existing?.author??'');
  const [kind,setKind]=useState(style);
  const [evidence,link]=useState(existing?.evidence);
  const [valid,check]=useState(true);
  const space=d.current?.space??d.draft?.write.space;
  const linking=kind==='citation'&&!!space;
  const target=d.blocks.find(b=>b.id===selection.block);
  const excerpt=textOf(target).slice(selection.start,selection.end);
  const saved=d.current?.blocks.find(b=>b.id===selection.block);
  const base=d.draft?.write.base??d.current?.revision??0;
  const revision=saved&&textOf(saved)===textOf(target)&&base===d.current?.revision?base:base+1;
  return <form className="section-form passage-form" onSubmit={e=>{
    e.preventDefault();
    if(!text.trim()||!excerpt||linking&&!valid) return;
    commit({...existing,...selection,kind:'annotation',id:existing?.id??crypto.randomUUID(),style:kind,revision,
      evidence:linking?evidence:undefined,excerpt,text:text.trim(),...(author.trim()?{author:author.trim()}:{}),detached:false,unverified:undefined});
  }}>
    <blockquote>“{excerpt}”</blockquote>
    <label>Attach as<select value={kind} onChange={e=>setKind(e.target.value as Annotation['style'])}>
      <option value="question">Question</option><option value="comment">Comment</option><option value="citation">Citation</option>
    </select></label>
    <label>{kind==='question'?'Question':kind==='comment'?'Comment':'Citation details'}
      <textarea autoFocus value={text} rows={2} onChange={e=>setText(e.target.value)} maxLength={16000} required/>
    </label>
    {linking&&<EvidencePicker desk={d} space={space} value={evidence} set={link} valid={check}/>}
    <label>Attribution (optional)<input type="text" placeholder="Who gave this feedback?" maxLength={120} value={author} onChange={e=>setAuthor(e.target.value)}/></label>
    <div className="section-buttons">
      <button type="submit" disabled={!text.trim()||!excerpt||linking&&!valid} className="btn primary"><CornerDownRight/>{existing?'Reattach':'Attach to passage'}</button>
      <button type="button" className="btn" onClick={close}>Cancel</button>
    </div>
  </form>;
}

export function LinkForm({desk:d,commit,close}:{desk:Desk;commit:(block:Block)=>void;close:()=>void}) {
  const [label,setLabel]=useState('');
  const [target,setTarget]=useState('');
  const [url,setURL]=useState('');
  const notes=d.data.notes.filter(n=>n.space===d.space?.id&&n.id!==d.doc);
  return <form className="section-form" onSubmit={e=>{
    e.preventDefault();
    if(!label.trim()||(!target&&!safeLink(url))) return;
    commit({id:crypto.randomUUID(),kind:'link',text:label.trim(),...(target?{target}:{url:safeLink(url)})});
  }}>
    <label>Link text<input autoFocus value={label} onChange={e=>setLabel(e.target.value)} maxLength={16000} required/></label>
    {notes.length>0&&<label>Link to<select value={target} onChange={e=>setTarget(e.target.value)}>
      <option value="">Website</option>
      {notes.map(n=><option key={n.id} value={n.id}>{displayTitle(n)}</option>)}
    </select></label>}
    {!target&&<label>Web address<input value={url} type="url" placeholder="https://example.org" required onChange={e=>setURL(e.target.value)}/></label>}
    <div className="section-buttons"><button type="submit" className="btn primary" disabled={!label.trim()||!target&&!safeLink(url)}><Check/>Add link</button>
      <button type="button" className="btn" onClick={close}>Cancel</button></div>
  </form>;
}
