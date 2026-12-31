import { useEffect,useRef,useState } from 'react';
import type { ExportOptions,Transfer } from '../../lib/carry/transfer';
import { command,receive,saveDownload,sendFiles,type Progress,type ProgressUpdate } from './portable-io';
import { PickExport,PickFiles } from './portable-forms';
import { TransferReview,Transfers } from './portable-review';
import { useChecked } from './checked-read';
import type { Desk } from './use-desk';
import './portable.css';

type Tab='import'|'export'|'transfers';
type Action={id:string;cancelled:boolean};
export function PortablePanel({desk:d}:{desk:Desk}) {
  const {owner,cursor}=d.data;
  const [tab,show]=useState<Tab>(d.panel==='portableExport'?'export':'import');
  const [item,select]=useState<Transfer>();
  const [pdf,preview]=useState<ArrayBuffer>();
  const [sent,mark]=useState(false);
  const [progress,update]=useState<Progress>();
  const task=useRef<Action|undefined>(undefined);
  const panel=useRef<HTMLDivElement>(null);
  const queue=useChecked(d,tab==='transfers'&&!progress&&!item?{action:'portable',owner,command:{kind:'list'}}:undefined);
  const binding=useRef(cursor);
  useEffect(()=>()=>{if(task.current) task.current.cancelled=true;},[]);
  useEffect(()=>{
    if(binding.current===cursor) return;
    binding.current=cursor;
    if(item?.space) {
      if(task.current) task.current.cancelled=true;
      select(undefined);preview(undefined);mark(false);update(undefined);show('transfers');
    }
  },[cursor,item]);
  useEffect(()=>{
    const hide=()=>{if(document.hidden) preview(undefined);};
    document.addEventListener('visibilitychange',hide);
    return ()=>document.removeEventListener('visibilitychange',hide);
  },[]);
  useEffect(()=>{
    const modal=panel.current?.closest('.modal');
    if(modal) modal.scrollTop=0;
  },[tab,item?.id,item?.proof,!!progress]);
  function switchTo(next:Tab) {
    d.setProblem('');show(next);select(undefined);preview(undefined);mark(false);
    if(next==='transfers') queue.retry();
  }
  function inspect(value:Transfer) {
    select(value);preview(undefined);mark(false);
  }
  async function run(id:string,fn:(progress:ProgressUpdate,check:()=>void)=>Promise<void>) {
    if(task.current&&!task.current.cancelled) return;
    const action={id,cancelled:false};
    task.current=action;
    d.setProblem('');
    function check() {if(action.cancelled) throw Error('Transfer paused.');}
    try {await fn(state=>{check();update(state);},check);}
    catch(e) {if(!action.cancelled) d.setProblem(e instanceof Error?e.message:'Couldn’t finish the transfer. Check Transfers and try again.');}
    finally {
      if(task.current===action) {
        task.current=undefined;
        if(!action.cancelled) update(undefined);
      }
    }
  }
  function pause() {
    if(task.current) task.current.cancelled=true;
    update(undefined);
    switchTo('transfers');
  }
  function discard(id:string) {
    if(task.current) task.current.cancelled=true;
    void run(id,async(change,check)=>{
      change({label:'Removing temporary copy',done:0,total:0});
      await command(owner,{kind:'discard',transfer:id});
      check();switchTo('transfers');
    });
  }
  function prepare(options:ExportOptions) {
    const transfer=crypto.randomUUID();
    void run(transfer,async(change,check)=>{
      change({label:options.format==='pdf'?'Laying out the PDF':'Preparing documents and originals',done:0,total:0});
      const result=await command(owner,{kind:'export',transfer,options});
      check();
      if(!result.transfer?.proof) throw Error('Reopen Transfers to check your copy.');
      inspect(result.transfer);
      if(options.format==='pdf') {
        const bytes=await receive(owner,result.transfer,change);
        check();preview(bytes);
      }
    });
  }
  function fetchFile(value:Transfer,save:boolean) {
    void run(value.id,async(change,check)=>{
      const bytes=await receive(owner,value,change);
      check();
      if(save) {saveDownload(value,bytes);mark(true);}
      else preview(bytes);
    });
  }
  async function confirm(value:Transfer) {
    const reply=await d.send({action:'importProject',transfer:value.id,owner,operation:value.id,proof:value.proof!});
    if(reply?.receipt?.space) d.visit(reply.receipt.space);
  }
  const selected=item?.report?item:undefined;
  return <div className="portable" ref={panel}>
    <div className="portable-tabs" role="group" aria-label="Transfer options">
      {(['import','export','transfers'] as const).map(key=><button key={key} disabled={!!progress||d.busy}
        aria-pressed={tab===key} onClick={()=>switchTo(key)}>{{import:'Import',export:'Export',transfers:'Transfers'}[key]}</button>)}
    </div>
    {progress?<div className="portable-status">
      <div role="status">{progress.label}{progress.total?' · '+Math.round(100*progress.done/progress.total)+'%':''}</div>
      <progress aria-label="Transfer progress" value={progress.total?progress.done:undefined} max={progress.total||1}/>
      <div className="desk-actions">
        {progress.pause&&<button className="btn" onClick={pause}>Pause</button>}
        {task.current&&<button className="btn" disabled={progress.label.startsWith('Removing')} onClick={()=>discard(task.current!.id)}>Cancel &amp; remove</button>}
      </div>
    </div>:!d.online?<p>Reconnect to review or finish a transfer.</p>:selected?
      <><TransferReview item={selected} preview={()=>fetchFile(selected,false)} bytes={pdf} save={()=>fetchFile(selected,true)}
        sent={sent} drop={()=>discard(selected.id)} blocked={d.busy} confirm={()=>void confirm(selected)}/>
        {selected.space&&selected.anchor&&selected.proof&&d.data.library?.box?.filter(link=>
          link.space===selected.space&&link.folder&&['active','renamed','moved'].includes(link.status)).map(link=>
          <div className="portable-destination" key={link.id}>
            <small>{link.label} · Folder {link.folder}. {link.sample?'This simulation stays in Carry.':'A new file may be visible to everyone with access to this folder.'} Review and approve separately.</small>
            <button className="btn" disabled={d.busy} onClick={async()=>{
              const result=await d.send({action:'box',...d.mutation(),space:selected.space!,command:{
                kind:'previewFile',transfer:selected.id,proof:selected.proof!,connection:link.id,
              }});
              if(result?.receipt?.decision) d.inbox(undefined,result.receipt.decision);
            }}>{link.sample?'Review sample file copy':'Review separate Box file'}</button>
          </div>)}</>:
      tab==='import'||item?.kind==='import'?<PickFiles resume={item} begin={form=>{
        const id=item?.id??crypto.randomUUID();
        void run(id,async(change,check)=>{
          const result=await sendFiles(owner,id,form.files,form.title,form.conflict,change,item);
          check();
          if(!result?.report) throw Error('Review the import again in Transfers.');
          inspect(result);
        });
      }}/>:
      tab==='export'?<PickExport desk={d} begin={prepare}/>:
        <>{queue.error&&<p role="alert">{queue.error}</p>}
          <Transfers items={queue.value?.portable?.transfers} retry={queue.retry} show={inspect} drop={discard}/></>}
  </div>;
}
