import { useLayoutEffect, useRef, useState, type ClipboardEvent, type ReactNode } from 'react';
import { ArrowDown, ArrowUp, Bold, FileText, Heading1, Highlighter, Italic, Link2, List,
  ListOrdered, MessageCircleQuestion, Plus, Quote, Redo2, Scissors, Table2, Tag, Trash2, Type, Undo2, WrapText } from 'lucide-react';
import { maxBody, type Block, type Note } from '../../lib/carry/contract';
import { isAnnotation, isText, visibleBlocks, replaceText, supported, textOf, type Annotation, type DocumentCommand,
  type Mark, type Sticker, type Table, type TextBlock } from '../../lib/carry/document';
import type { Selection } from './drafts';
import { EvidenceLink } from './evidence';
import { pastedBlocks } from './rich-paste';
import { LinkForm, ListEditor, PageObject, PassageForm, TableEditor } from './section-tools';
import { linkedFile, placedPhoto } from '../../lib/carry/sources';
import { ReadDocument, ReadBlock, RichText } from './document-view';
import { InkPages } from './ink';
import type { Desk } from './use-desk';
import { Modal } from '../components/common';

const id=()=>crypto.randomUUID();
const paragraph=(text=''):Block=>({id:id(),kind:'text',text});
function caret(block:string,start=0,end=start) {return {block,start,end};}

function Tool({label,children,perform,disabled,active}:{label:string;children:ReactNode;perform:()=>void;disabled?:boolean;active?:boolean}) {
  return <button type="button" className="icon" aria-label={label} title={label} aria-pressed={active} disabled={disabled}
    onMouseDown={e=>e.preventDefault()} onClick={perform}>{children}</button>;
}

function Paragraph({block:b,primary,index,desk:d,select,edit,split,paste,locked}:{
  block:TextBlock;primary:boolean;index:number;desk:Desk;select:(s:Selection)=>void;edit:(text:string,range:Selection)=>void;
  split:(s:Selection)=>void;paste:(e:ClipboardEvent<HTMLTextAreaElement>,s:Selection)=>void;locked:boolean;
}) {
  const area=useRef<HTMLTextAreaElement>(null);
  const ref=primary?d.textInput:area;
  const [focused,setFocused]=useState(false);
  useLayoutEffect(()=>{
    const el=ref.current;
    if(!el) return;
    function grow() {if(el){el.style.height='auto';el.style.height=el.scrollHeight+'px';}}
    grow();
    let width=el.clientWidth;
    const observer=new ResizeObserver(()=>{
      if(width!==el.clientWidth){width=el.clientWidth;grow();}
    });
    observer.observe(el);
    return ()=>observer.disconnect();
  },[b.text,b.style,ref]);
  const range=(el:HTMLTextAreaElement)=>caret(b.id,el.selectionStart,el.selectionEnd);
  useLayoutEffect(()=>{
    const field=ref.current;
    if(!field) return;
    // Selecting a range and switching windows need not fire a React key or mouse event.
    function nativeRange() {if(field&&field===document.activeElement) select(range(field));}
    field.addEventListener('select',nativeRange);
    window.addEventListener('pagehide',nativeRange);
    return ()=>{field.removeEventListener('select',nativeRange);window.removeEventListener('pagehide',nativeRange);};
  });
  const formatted=!!b.marks?.length&&!focused;
  return <div className={'paragraph '+(b.style??'paragraph')+(formatted?' show-marks':'')}>
    {formatted&&<div aria-hidden="true" className="marks-display"><RichText block={b}/></div>}
    <textarea ref={ref} id={primary?'note-body':'block-'+b.id} rows={1} data-paragraph={b.id} maxLength={maxBody}
      aria-label={primary?'Note text':'Paragraph '+index} value={b.text} readOnly={locked}
      placeholder={primary?'Start writing…':'Write a paragraph…'}
      onFocus={e=>{setFocused(true);select(range(e.currentTarget));}} onBlur={e=>{select(range(e.currentTarget));setFocused(false);}}
      onSelect={e=>select(range(e.currentTarget))}
      onChange={e=>edit(e.target.value,range(e.target))}
      onPaste={e=>paste(e,range(e.currentTarget))}
      onKeyDown={e=>{
        if(e.key==='Enter'&&(e.metaKey||e.ctrlKey)&&!e.nativeEvent.isComposing) {e.preventDefault();split(range(e.currentTarget));}
      }}/>
  </div>;
}

export function DocumentEditor({desk:d,tools,setTools,locked}:{desk:Desk;tools:boolean;setTools:(show:boolean)=>void;locked:boolean}) {
  const {blocks,shown,draft,current}=d;
  const first=blocks.find(isText);
  const [restored]=useState<Selection|undefined>(()=>{
    if(!current&&!draft) return;
    try {
      const value=draft?{note:draft.write.note,revision:draft.write.base,range:draft.focus}:
        JSON.parse(sessionStorage.getItem(['carry:range',d.data.owner,d.windowId,current!.id].join(':'))??'null');
      if(value?.note!==d.doc||value.revision!==(draft?.write.base??current?.revision)||!value.range) return;
      const {block,start,end}=value.range;
      const paragraph=shown.find(b=>isText(b)&&b.id===block);
      if(paragraph&&isText(paragraph)&&Number.isInteger(start)&&Number.isInteger(end)&&start>=0&&start<=end&&end<=paragraph.text.length) {
        return {block,start,end};
      }
    } catch {}
  });
  const [range,setRange]=useState<Selection>(()=>restored??caret(first?.id??'',draft?.selection??0));
  const [form,setForm]=useState<'link'|'passage'>();
  const [reattach,setReattach]=useState<Annotation>();
  const [version,setVersion]=useState<Note>();
  const [active,setActive]=useState(range.block);
  const root=useRef<HTMLDivElement>(null);
  const focusAfter=useRef<Selection|undefined>(restored);
  const pages=(draft?.write.pages??current?.pages)?.filter(p=>!p.removed)??[];
  const selected=blocks.find(b=>b.id===range.block&&isText(b));
  const hasRange=!!selected&&range.start<range.end&&range.end<=textOf(selected).length;
  const primary=first?.id;
  const mixed=blocks.length>1||!!first?.style||tools;
  const refRevision=current?.revision??0;
  useLayoutEffect(()=>{
    const selection=focusAfter.current;
    if(!selection) return;
    const el=root.current?.querySelector<HTMLTextAreaElement>('[data-paragraph="'+selection.block+'"]');
    // WebKit resets a newly mounted field during focus. Don't journal that transient caret.
    if(el) {if(!d.panel) el.focus({preventScroll:true});el.setSelectionRange(selection.start,selection.end);}
    focusAfter.current=undefined;
  });
  useLayoutEffect(()=>{
    const jump=d.follow;
    if(!jump||d.panel||!current||d.draft||jump.note!==current.id||jump.revision!==current.revision) return;
    const {block,start,end}=jump.range;
    const field=root.current?.querySelector<HTMLTextAreaElement>('[data-paragraph="'+block+'"]');
    if(!field) return;
    // Let the closing dialog restore focus before following a deliberate jump.
    const after=window.setTimeout(()=>{
      field.focus({preventScroll:true});field.setSelectionRange(start,end);
      field.scrollIntoView({block:'center'});
      d.cursor.current=jump;d.setFollow(undefined);
    },30);
    return ()=>clearTimeout(after);
  },[d.follow,d.panel,current,d.draft,d.setFollow,d.cursor]);
  function select(s:Selection) {
    if(focusAfter.current?.block===s.block) return;
    if(active!==s.block) setActive(s.block);
    if(range.start!==s.start||range.end!==s.end||range.block!==s.block) {
      setRange(s);d.rememberRange(s);
    }
  }
  function put(next:Block[],command:DocumentCommand,selection?:Selection,typing?:string) {
    if(locked) return;
    if(next.length>500) {d.setProblem('Split this note before adding more than 500 sections.');return;}
    if(selection) {setRange(selection);setActive(selection.block);}
    d.editBlocks(next,command,selection??range,typing);
  }
  function replace(value:Block,command:DocumentCommand='edit',typing?:string,s?:Selection) {
    put(blocks.map(b=>b.id===value.id?value:b),command,s,typing);
  }
  function focus(s:Selection) {
    focusAfter.current=s;setActive(s.block);setRange(s);
  }
  function insert(value:Block) {
    const next=[...blocks];
    const index=blocks.findIndex(b=>b.id===active);
    next.splice(index===-1?next.length:index+1,0,value);
    setForm(undefined);
    setActive(value.id);
    if(isText(value)) {
      const start=caret(value.id);
      focus(start);put(next,'insert',start);
    } else put(next,'insert');
  }
  function split(s:Selection) {
    const index=blocks.findIndex(b=>b.id===s.block);
    const block=blocks[index];
    if(!block||!isText(block)) return;
    const left=replaceText(block,block.text.slice(0,s.start));
    const right=paragraph(block.text.slice(s.start));
    if(block.marks) right.marks=block.marks.filter(m=>m.start>=s.start)
      .map(m=>({...m,start:m.start-s.start,end:m.end-s.start}));
    const next=[...blocks];
    next.splice(index,1,left,right);
    const start=caret(right.id);focus(start);put(next,'split',start);
  }
  function join(index:number) {
    const left=shown[index-1],right=shown[index];
    if(!left||!right||!isText(left)||!isText(right)) return;
    const text=left.text+right.text;
    if(text.length>maxBody){d.setProblem('These paragraphs are too long to combine.');return;}
    const marks=[...left.marks??[],...right.marks?.map(m=>({...m,start:m.start+left.text.length,end:m.end+left.text.length}))??[]];
    const merged={...left,text,...marks.length?{marks}:{}};
    const next=blocks.filter(b=>b.id!==right.id).map(b=>b.id===left.id?merged:b);
    const start=caret(left.id,left.text.length);focus(start);put(next,'merge',start);
  }
  function move(index:number,offset:number) {
    const next=[...blocks];
    const source=blocks.indexOf(shown[index]),target=blocks.indexOf(shown[index+offset]);
    [next[source],next[target]]=[next[target],next[source]];
    setActive(next[target].id);put(next,'move');
  }
  function style(value:TextBlock['style']) {
    if(selected&&isText(selected)) replace({...selected,style:selected.style===value?'paragraph':value},'format');
  }
  function mark(style:Mark['style']) {
    if(!selected||!isText(selected)||!hasRange) return;
    const {start,end}=range;
    const marks=selected.marks??[];
    const index=marks.findIndex(m=>m.style===style&&m.start===start&&m.end===end);
    replace({...selected,marks:index===-1?[...marks,{id:id(),style,start,end}]:marks.filter((_,i)=>i!==index)},'format');
    root.current?.querySelector<HTMLTextAreaElement>('[data-paragraph="'+selected.id+'"]')?.blur();
  }
  function annotate(existing?:Annotation) {
    setReattach(existing);setForm('passage');
  }
  function paste(e:ClipboardEvent<HTMLTextAreaElement>,s:Selection) {
    if(locked) return;
    const formatted=pastedBlocks(e.clipboardData.getData('text/html'));
    if(!formatted.length) return;
    const index=blocks.findIndex(b=>b.id===s.block);
    const original=blocks[index];
    if(!isText(original)) return;
    e.preventDefault();
    const next=[...blocks];
    const left=replaceText(original,original.text.slice(0,s.start));
    const tail=original.text.slice(s.end);
    if(!s.start&&isText(formatted[0])) {
      formatted[0]={...formatted[0],id:original.id};
    } else formatted.unshift(left);
    if(tail) formatted.push(paragraph(tail));
    next.splice(index,1,...formatted);
    put(next,'paste');setTools(true);
  }
  function undo(redo=false) {
    const value=(redo?draft?.redo:draft?.undo)?.at(-1);
    if(value) put(value,redo?'redo':'undo');
  }
  async function source(b:Annotation) {
    if(!d.doc||d.busy) return;
    if(b.revision>refRevision) {
      d.setProblem('Save this passage before opening its source revision.');return;
    }
    const reply=await d.send({action:'revision',owner:d.data.owner,note:d.doc,revision:b.revision});
    if(reply?.versionNote) setVersion(reply.versionNote);
  }
  let position=0;
  return <div ref={root} className={'document-editor'+(mixed?' mixed':'')+(tools?' has-tools':'')}
    onKeyDown={e=>{
      if(tools&&(e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='z'&&!e.nativeEvent.isComposing&&!form){
        e.preventDefault();undo(e.shiftKey);
      }
    }}>
    {tools&&!locked&&<>
      <div className="doc-tools" role="group" aria-label="Document tools">
        <Tool label="Undo local edit" disabled={!draft?.undo?.length} perform={()=>undo()}><Undo2/></Tool>
        <Tool label="Redo local edit" disabled={!draft?.redo?.length} perform={()=>undo(true)}><Redo2/></Tool>
        <span/>
        <Tool label="Heading" active={selected?.style==='heading'} disabled={!selected} perform={()=>style('heading')}><Heading1/></Tool>
        <Tool label="Quote" active={selected?.style==='quote'} disabled={!selected} perform={()=>style('quote')}><Quote/></Tool>
        <Tool label="Bold" disabled={!hasRange} perform={()=>mark('bold')}><Bold/></Tool>
        <Tool label="Italic" disabled={!hasRange} perform={()=>mark('italic')}><Italic/></Tool>
        <Tool label="Highlight" disabled={!hasRange} perform={()=>mark('highlight')}><Highlighter/></Tool>
        <Tool label="Attach question or comment" disabled={!hasRange} perform={()=>annotate()}><MessageCircleQuestion/></Tool>
        <span/>
        <Tool label="Add paragraph" perform={()=>insert(paragraph())}><Plus/></Tool>
        <Tool label="Split paragraph" disabled={!selected} perform={()=>split(range)}><Scissors/></Tool>
        <Tool label="Add bulleted list" perform={()=>insert({id:id(),kind:'list',ordered:false,items:['']})}><List/></Tool>
        <Tool label="Add numbered list" perform={()=>insert({id:id(),kind:'list',ordered:true,items:['']})}><ListOrdered/></Tool>
        <Tool label="Add table" perform={()=>insert({id:id(),kind:'table',rows:[['',''],['','']]})}><Table2/></Tool>
        <Tool label="Insert link" perform={()=>setForm('link')}><Link2/></Tool>
        <Tool label="Add tag" perform={()=>insert({id:id(),kind:'tag',text:'Tag'})}><Tag/></Tool>
        {!!pages.length&&<Tool label="Add text to paper" perform={()=>insert({id:id(),kind:'sticker',page:pages[0].id,
          x:80,y:90,width:320,height:70,text:'Text on paper'})}><Type/></Tool>}
      </div>
      {!hasRange&&!form&&<p className="section-hint">Select a passage to format it or attach a question.</p>}
    </>}
    {form==='link'&&<LinkForm desk={d} commit={insert} close={()=>setForm(undefined)}/>}
    {form==='passage'&&<PassageForm desk={d} selection={range} style={reattach?.style??'question'} existing={reattach}
      close={()=>setForm(undefined)} commit={value=>{
        const next=reattach?blocks.map(b=>b.id===value.id?value:b):[...blocks,value];
        put(next,reattach?'reattach':'annotate');setForm(undefined);
      }}/>}
    {shown.map((b,index)=>{
      const text=isText(b);
      if(text) position++;
      const canRemove=(supported(b)||linkedFile(b))&&(!text||blocks.filter(isText).length>1);
      const name=text?'paragraph '+position:b.kind+' '+(index+1);
      const change=(value:Block,key?:string)=>replace(value,b.kind==='sticker'||placedPhoto(b)?'resize':'edit',key);
      return <div key={b.id} className={'doc-section'+(active===b.id?' active-section':'')}
        onFocus={()=>{if(!isAnnotation(b)) setActive(b.id);}}>
        {tools&&<div className="section-tools">
          <span>{name}</span>
          <Tool label={'Move '+name+' up'} disabled={index===0} perform={()=>move(index,-1)}><ArrowUp/></Tool>
          <Tool label={'Move '+name+' down'} disabled={index===shown.length-1} perform={()=>move(index,1)}><ArrowDown/></Tool>
          {text&&index>0&&isText(shown[index-1])&&<Tool label={'Merge '+name+' with previous'} perform={()=>join(index)}><WrapText/></Tool>}
          <Tool label={'Delete '+name} disabled={!canRemove} perform={()=>put(blocks.filter(x=>x.id!==b.id),'delete')}><Trash2/></Tool>
        </div>}
        {text?<Paragraph block={b} primary={primary===b.id} index={position} desk={d} locked={locked}
          select={select} split={split} paste={paste} edit={(value,s)=>{
            if(tools||mixed||draft?.write.blocks||b.marks?.length) replace(replaceText(b,value),'edit',b.id,s);
            else d.change(d.localTitle,value,s.start);
          }}/>:
          tools&&b.kind==='table'?<TableEditor table={b as Table} change={change}/>:
          tools&&b.kind==='list'?<ListEditor block={b} change={change}/>:
          tools&&b.kind==='tag'?<input aria-label="Tag name" value={textOf(b)} maxLength={64}
            onChange={e=>change({...b,text:e.target.value},b.id)}/>:
          tools&&b.kind==='sticker'?<PageObject box={b as Sticker} change={change} pages={pages}/>:
          <ReadBlock block={b} open={d.go}>
            {tools&&placedPhoto(b)&&<PageObject box={b} change={change} pages={pages}/>}
            {linkedFile(b)&&d.current&&<button className="text-btn" onClick={event=>d.sources(event.currentTarget,
              {space:d.current!.space,file:b.file,revision:b.revision})}>Open revision {b.revision}</button>}
            {isAnnotation(b)&&<EvidenceLink desk={d} item={b}/>}
            {isAnnotation(b)&&<div className="section-buttons">
              {b.unverified?<small>Local excerpt · No saved source</small>:<button className="text-btn" disabled={d.busy||b.revision>refRevision} onClick={()=>source(b)}>
                <FileText/>Revision {b.revision}</button>}
              {!b.detached&&<button className="text-btn" onClick={()=>focus(caret(b.block,b.start,b.end))}>Show passage</button>}
              {b.detached&&<button className="text-btn" disabled={!hasRange} onClick={()=>annotate(b)}>Reattach selection</button>}
              {!b.evidence&&<button className="text-btn" onClick={()=>replace({...b,resolved:!b.resolved},'annotate')}>{b.resolved?'Reopen':'Resolve'}</button>}
            </div>}
          </ReadBlock>}
      </div>;
    })}
    <InkPages files={d.data.library?.files} owner={d.data.owner} space={current?.space} pages={current?.pages} blocks={blocks} move={tools?(b)=>replace(b,'move'):undefined}/>
    {version&&<Modal title={'Revision '+version.revision} close={()=>setVersion(undefined)} className="desk-dialog wide-review">
      <h3>{version.title}</h3><ReadDocument blocks={visibleBlocks(version)}/><InkPages files={d.data.library?.files} owner={d.data.owner} space={version.space} pages={version.pages} blocks={version.blocks}/>
    </Modal>}
  </div>;
}
