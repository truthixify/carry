import { ChevronRight,Download,RefreshCw,Trash2 } from 'lucide-react';
import type { Transfer } from '../../lib/carry/transfer';
import { sizeLabel } from '../../lib/carry/sources';
import { PDFPreview } from './pdf-preview';

const labels={import:'Import',pdf:'Submission PDF',editable:'Editable ZIP'};
const expires=(i:Transfer)=>new Date(i.expires).toLocaleString(undefined,{weekday:'short',hour:'numeric',minute:'2-digit'});
export function Transfers({items,retry,show,drop}:{items?:Transfer[];retry:()=>void;show:(item:Transfer)=>void;drop:(id:string)=>void}) {
  return <>
    <div className="portable-caption"><h3>Temporary copies</h3>
      <p>Resume an upload, retry a download or remove a temporary copy. Imports and exports expire after 24 hours. A change in the workspace can expire an export sooner.</p></div>
    {!items?<p role="status">Checking transfers…</p>:!items.length?<p>No transfers to finish.</p>:items.map(item=>
      <div className="portable-row" key={item.id}>
        <button disabled={!item.proof&&item.kind!=='import'} onClick={()=>show(item)}>
          <span><strong>{item.name??item.title}</strong><small>{labels[item.kind]} · {item.proof?'Ready':item.kind==='import'?
            sizeLabel(item.received)+' of '+sizeLabel(item.bytes):'Preparing'} · Until {expires(item)}</small></span>
          <ChevronRight/>
        </button>
        <button className="icon" aria-label={'Remove transfer '+(item.name??item.title)} onClick={()=>drop(item.id)}><Trash2/></button>
      </div>)}
    <div><button className="btn" onClick={retry}><RefreshCw/>Refresh transfers</button></div>
  </>;
}

export function TransferReview({item,preview,save,drop,bytes,sent,confirm,blocked}:{item:Transfer;preview:()=>void;
  save:()=>void;drop:()=>void;bytes?:ArrayBuffer;sent:boolean;confirm:()=>void;blocked:boolean}) {
  const r=item.report!;
  return <>
    <div className="portable-caption">
      <small>{labels[item.kind]} · {sizeLabel(item.bytes)} · Until {expires(item)}</small>
      <h3>{item.name??item.title}</h3>
      <p>{item.kind==='import'?'Creates a separate project in your account. Internal links point to new copies. Access grants, alarms, invitations and pending actions are excluded.':
        item.kind==='pdf'?r.printPages+(r.printPages===1?' page · ':' pages · ')+(item.options?.annotations?'Annotations included':'Clean submission'):
          'A ZIP with a restore manifest, editable documents, originals and an omissions report.'}</p>
    </div>
    <dl className="portable-totals">
      {Object.entries({Notes:r.notes,Versions:r.versions,Files:r.files,Folders:r.folders,Tables:r.tables,
        Citations:r.citations,Links:r.links,Sheets:r.pages,Annotations:r.annotations,Tasks:r.tasks})
        .map(([name,n])=>n>0&&<div key={name}><dt>{n===1?name.slice(0,-1):name}</dt><dd>{n}</dd></div>)}
    </dl>
    {(r.warnings.length>0||r.omissions.length>0)&&<div className="portable-caution">
      {!!r.omissions.length&&<><h4>Left out</h4><ul>{r.omissions.map(o=><li key={o.reason}>{o.reason} · {o.count}</li>)}</ul></>}
      {r.warnings.map(w=><p key={w}>{w}</p>)}
    </div>}
    <details open={item.kind==='import'||undefined}>
      <summary>{item.kind==='import'?'Preview mapping':'Included items'} ({r.entries.length})</summary>
      <div className="transfer-entries">{r.entries.map((e,i)=><div key={i}><span>{e.path}</span><small>{e.result}</small></div>)}</div>
    </details>
    {bytes&&item.kind==='pdf'&&<PDFPreview bytes={bytes}/>}
    {sent&&<p className="portable-sent" role="status">Download requested. Check your chosen destination. You can retry until you remove this temporary copy.</p>}
    <div className="desk-actions">
      {item.kind==='import'?<button className="btn primary" disabled={blocked} onClick={confirm}>Import as new project</button>:
        <>{item.kind==='pdf'&&!bytes&&<button className="btn" onClick={preview}>Show PDF preview</button>}
          <button className="btn primary" onClick={save}><Download/>{sent?'Retry download':item.kind==='pdf'?'Download PDF':'Download ZIP'}</button></>}
      <button className="btn" onClick={drop}>{item.kind==='import'?'Cancel import':'Remove temporary copy'}</button>
    </div>
  </>;
}
