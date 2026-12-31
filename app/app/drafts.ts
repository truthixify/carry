import {request, type Block, type Note, type Receipt, type SaveBase, type Write} from '../../lib/carry/contract';
import { canonical, isText, mergeBlocks, replaceText, textSummary, trackPassages, visibleBlocks } from '../../lib/carry/document';

export type Selection={block:string;start:number;end:number};
export type Journal={focus?:Selection;undo?:Block[][];redo?:Block[][];typing?:string};

export type Draft = Journal & { visibleSheetIDs?:string[]; write: Write; pending:boolean; queued?: Write; queuedBy?:string; changed:number; window:string; selection?:number };
const prefix = (owner:string) => 'carry:private:v1:'+owner+':';
const key = (d:Draft) => prefix(d.write.owner)+d.write.operation;

// A device ID identifies the enrollment, not the owner or a browser tab.
// A local queue from a previous login waits for its owner to resume or discard it.
export function savePaused(draft:Draft|undefined,device:string) {
  return !!draft?.pending && draft.queuedBy!==device;
}
export function draftStatus(draft:Draft,device:string) {
  return savePaused(draft,device)?'Save paused':draft.pending?'Waiting to sync':'Saved here';
}
export function windowID() {
  try {
    const existing=sessionStorage.getItem('carry:editor');
    if (existing && (performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming)?.type==='reload')
      return existing;
    const id=crypto.randomUUID();
    sessionStorage.setItem('carry:editor',id);
    return id;
  } catch {return crypto.randomUUID();}
}
export function loadDrafts(owner:string) {
  const drafts:Draft[]=[];
  try {
    for (const k of Object.keys(localStorage)) {
      if (!k.startsWith(prefix(owner))) continue;
      try {
        const d:Draft = JSON.parse(localStorage.getItem(k) || '');
        if(!Array.isArray(d.visibleSheetIDs)||!d.visibleSheetIDs.every(id=>typeof id==='string')) delete d.visibleSheetIDs;
        if (d.queued && (d.queued.action !== 'save' || !request.safeParse(d.queued).success ||
            d.queued.owner!==owner || d.queued.operation!==d.write.operation || d.queued.note!==d.write.note)) continue;
        if (d.write.action==='save' && d.write.owner===owner && k===key(d) &&
          request.safeParse(d.write).success && typeof d.pending==='boolean') drafts.push(d);
      } catch { /* Leave unreadable or newer drafts untouched. */ }
    }
  } catch { /* The editor warns before relying on a failed local write. */ }
  return drafts.sort((a,b)=>b.changed-a.changed);
}
export function readDraft(d:Draft) {
  return loadDrafts(d.write.owner).find(other=>other.write.operation===d.write.operation);
}
export function sameText(a:Write,b:Write) {
  return a.text===b.text && a.title===b.title && canonical(a.blocks)===canonical(b.blocks);
}
// A receipt covers only the bytes actually sent. A newer edit is a separate operation.
export function afterReceipt(latest:Draft,sent:Write,receipt:Receipt,accepted?:Note,saveBase?:SaveBase,before?:Note):Draft|undefined {
  if(sameText(latest.write,sent)) return;
  const write={...latest.write,operation:crypto.randomUUID()};
  if(receipt.revision!==undefined){
    write.base=receipt.revision;
    delete write.spaceTitle;
    if(write.blocks&&accepted?.id===sent.note) {
      const result=receipt.revision===accepted.revision ? accepted :
        (saveBase?.note===sent.note && saveBase.block===sent.block && saveBase.revision===receipt.revision &&
         accepted.revision>receipt.revision ? saveBase : undefined);
      const origin=before?.id===sent.note&&before.revision===sent.base ? before.blocks : undefined;
      const sentBlocks=sent.blocks??(origin&&trackPassages(origin,origin.map(b=>b.id===sent.block?replaceText(b,sent.text):b)));
      const rebased=sentBlocks&&result?.blocks&&mergeBlocks(sentBlocks,result.blocks,write.blocks);
      const first=rebased?.find(isText);
      if(first&&result) {
        write.blocks=rebased;write.text=first.text;write.block=first.id;
        if(sent.title===write.title) write.title=result.title;
        else if(sent.title.trim()!==result.title) write.base=sent.base;
      } else if(sent.base>0) write.base=sent.base;
      return {...latest,write,pending:false,queued:undefined,queuedBy:undefined,undo:[],redo:[]};
    }
    if(sent.base>0 && accepted?.id===sent.note){
      // Preserve a simultaneous change to the other field. An overlap still
      // needs review against the base this editor actually saw.
      const replay=saveBase?.note===sent.note && saveBase.block===sent.block &&
        saveBase.revision===receipt.revision && accepted.revision>receipt.revision ? saveBase : undefined;
      const text=replay?.text ?? accepted.blocks.find(b=>b.kind==='text' && b.id===sent.block)?.text;
      const title=replay?.title ?? accepted.title;
      const changedTitle=write.title!==sent.title;
      const changedText=write.text!==sent.text;
      if((replay || accepted.revision===receipt.revision) && typeof text==='string') {
        if((changedTitle && title!==sent.title.trim()) || (changedText && text!==sent.text))
          write.base=sent.base;
        else {
          if(!changedTitle) write.title=title;
          if(!changedText) write.text=text;
        }
      } else if(accepted.revision>receipt.revision) write.base=sent.base;
    }
  }
  return {...latest,write,pending:false,queued:undefined,queuedBy:undefined};
}
// Recreate content from the local draft only. Never fetch or rebind an
// inaccessible file, old note link or paper sheet from another project.
export function recoveredWrite(original:Write,remembered?:string[]):Write {
  const fresh=()=>crypto.randomUUID();
  const copy:Write={action:'save',owner:original.owner,note:fresh(),space:fresh(),spaceTitle:'Recovered notes',
    operation:fresh(),base:0,block:fresh(),title:original.title,text:original.text};
  if(!original.blocks) return copy;
  const shown=visibleBlocks({blocks:original.blocks,pages:original.pages},remembered);
  const keys=new Map(shown.map(b=>[b.id,fresh()]));
  const blocks:Block[]=shown.map(b=>{
    const id=keys.get(b.id)!;
    if(isText(b)) return {id,kind:'text',text:b.text,style:b.style,marks:b.marks};
    if(b.kind==='tag') return {id,kind:b.kind,text:b.text};
    if(b.kind==='list') return {id,kind:b.kind,items:b.items,ordered:b.ordered};
    if(b.kind==='table') return {id,kind:b.kind,rows:b.rows};
    if(b.kind==='annotation'&&typeof b.block==='string'&&keys.has(b.block)&&!b.source)
      return {id,kind:b.kind,style:b.style,text:b.text,block:keys.get(b.block),start:b.start,end:b.end,
        revision:1,excerpt:b.excerpt,resolved:b.resolved,detached:b.detached,author:b.author};
    return {id,kind:'text',text:b.kind==='link'?String(b.text??'Link'):textSummary([b])};
  });
  const primary=blocks.find(isText);
  if(primary) return {...copy,block:primary.id,text:primary.text,commands:['insert'],blocks};
  return copy;
}
export function persist(d:Draft) {
  try {localStorage.setItem(key(d),JSON.stringify(d));return true;} catch {return false;}
}
export function forget(d:Draft) {
  try {localStorage.removeItem(key(d));} catch {return false;}
  return true;
}
export function download(title:string, text:string) {
  const url=URL.createObjectURL(new Blob([text],{type:'text/plain;charset=utf-8'}));
  const link=document.createElement('a');
  link.href=url;
  link.download=(title.replace(/[\\/:*?"<>|]/g,'-') || 'Untitled note')+'.txt';
  link.click();
  setTimeout(()=>URL.revokeObjectURL(url),1500);
}
