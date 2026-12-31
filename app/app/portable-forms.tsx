import { useRef,useState } from 'react';
import { FilePlus2,FolderOpen,FileText,FolderArchive } from 'lucide-react';
import { displayTitle } from '../../lib/carry/contract';
import { projectTitle,filingFor } from '../../lib/carry/projects';
import { sizeLabel } from '../../lib/carry/sources';
import { transferTitle,type ExportOptions,type Transfer } from '../../lib/carry/transfer';
import type { Desk } from './use-desk';
import { selection,type Selected } from './portable-io';

type ImportForm={files:Selected[];title:string;conflict:'keep'|'rename'};
export function PickFiles({resume,begin}:{resume?:Transfer;begin:(form:ImportForm)=>void}) {
  const picker=useRef<HTMLInputElement>(null);
  const folder=useRef<HTMLInputElement>(null);
  const [title,rename]=useState(resume?.title??'');
  const [policy,change]=useState<'keep'|'rename'>(resume?.conflict??'rename');
  const [files,choose]=useState<Selected[]>([]);
  const [skipped,skip]=useState(0);
  const ready=resume&&resume.bytes===resume.received;
  function pick(input:HTMLInputElement) {
    if(!input.files?.length) return;
    const {picked,root,skipped}=selection(input.files);
    input.value='';
    skip(skipped);
    choose(picked);
    if(!resume) rename((root||transferTitle(picked[0]?.path??'')).slice(0,100));
  }
  return <>
    <div className="portable-caption">
      <h3>{resume?'Resume '+resume.title:'Bring your work into Carry'}</h3>
      {resume?<p>{ready?'All files arrived. Check them before importing.':'Select the original files or folder. Already uploaded portions will be reused.'}</p>:
        <p>Import Markdown, text, CSV or a Carry ZIP into a new project. Other files stay with the originals. You’ll see how each item maps before you save.</p>}
    </div>
    {!ready&&<>
      <input ref={picker} hidden type="file" multiple aria-label="Import files" onChange={e=>pick(e.currentTarget)}/>
      <input ref={folder} hidden type="file" multiple aria-label="Import folder" {...{webkitdirectory:''}} onChange={e=>pick(e.currentTarget)}/>
      <div className="portable-choice">
        <button onClick={()=>picker.current?.click()}><FilePlus2/><span>Choose files<small>Documents, sources or one ZIP</small></span></button>
        <button onClick={()=>folder.current?.click()}><FolderOpen/><span>Choose folder<small>Keep subfolders and relative links</small></span></button>
      </div>
      <small>Up to 200 files, 8 MB each and 32 MB total. Hidden files and system folders are skipped.</small>
      {!!skipped&&<p role="status">Skipped {skipped} hidden or system {skipped===1?'file':'files'}.</p>}
    </>}
    {!!files.length&&<details>
      <summary>{files.length} {files.length===1?'file':'files'} selected · {sizeLabel(files.reduce((s,f)=>s+f.file.size,0))}</summary>
      <div className="transfer-entries">{files.map((f,i)=><div key={i}><span>{f.path}</span><small>{sizeLabel(f.file.size)}</small></div>)}</div>
    </details>}
    {!resume&&!!files.length&&<div className="portable-fields">
      <label>New project name<input maxLength={100} value={title} onChange={e=>rename(e.target.value)}/></label>
      <label>If the name is already used<select value={policy} onChange={e=>change(e.target.value==='keep'?'keep':'rename')}>
        <option value="rename">Add a number to the name</option>
        <option value="keep">Keep both names identical</option>
      </select></label>
    </div>}
    {(ready||!!files.length)&&<>
      <p>Review sends these files to your account for inspection. Temporary copies expire in 24 hours. Existing projects stay unchanged.</p>
      <div><button className="btn primary" disabled={!title.trim()} onClick={()=>begin({title:title.trim(),files,conflict:policy})}>Review import</button></div>
    </>}
  </>;
}

export function PickExport({desk:d,begin}:{desk:Desk;begin:(options:ExportOptions)=>void}) {
  const {spaces,notes}=d.data;
  const initial=d.current?.space??d.project?.id??d.space?.id??spaces[0]?.id??'';
  const [space,choose]=useState(initial);
  const [note,select]=useState(d.current?.id??'');
  const [rev,setRev]=useState('');
  const [format,change]=useState<ExportOptions['format']>('pdf');
  const [settings,set]=useState({annotations:false,privateNotes:false,history:false,audio:false,transcripts:false});
  const project=spaces.find(s=>s.id===space);
  const item=notes.find(n=>n.space===space&&n.id===note);
  const editable=format==='editable';
  function check(key:keyof typeof settings,label:string) {
    return <label className="portable-toggle"><input type="checkbox" checked={settings[key]} onChange={e=>{
      set({...settings,[key]:e.target.checked,...key==='audio'&&!e.target.checked&&{transcripts:false}});
      if(key==='history') setRev('');
    }}/>{label}</label>;
  }
  const restricted=item&&filingFor(project,item.id).private;
  const revision=rev.trim()?Number(rev):undefined;
  const invalidRevision=revision!==undefined&&(!Number.isSafeInteger(revision)||revision<1||revision>(item?.revision??0));
  if(!spaces.length) return <p>Create or import a project to export a copy.</p>;
  return <>
    <div className="portable-choice">
      <button aria-pressed={!editable} onClick={()=>{change('pdf');set({...settings,history:false,audio:false,transcripts:false});}}>
        <FileText/><span>Submission PDF<small>Ready to read or hand in</small></span></button>
      <button aria-pressed={editable} onClick={()=>change('editable')}><FolderArchive/><span>Editable ZIP<small>Notes, tables, media and originals</small></span></button>
    </div>
    <div className="portable-fields">
      <label>Project<select value={space} onChange={e=>{choose(e.target.value);select('');setRev('');}}>
        {spaces.map(s=><option key={s.id} value={s.id}>{projectTitle(spaces,s)}</option>)}
      </select></label>
      <label>Contents<select value={note} onChange={e=>{select(e.target.value);setRev('');}}>
        <option value="">Whole project</option>
        {notes.filter(n=>n.space===space).map(n=><option value={n.id} key={n.id}>{displayTitle(n)}</option>)}
      </select></label>
      {item&&!settings.history&&<label>Saved revision<input type="number" min="1" max={item.revision} placeholder={'Latest · '+item.revision}
        value={rev} onChange={e=>setRev(e.target.value)}/></label>}
    </div>
    {invalidRevision&&<p role="alert">Enter a revision from 1 to {item?.revision} or leave it empty for the latest.</p>}
    <div className="portable-options">
      {check('annotations','Include comments and questions')}
      {(!item||restricted)&&check('privateNotes','Include private notes')}
      {editable&&check('history','Include earlier revisions')}
      {editable&&check('audio','Include recordings')}
      {editable&&settings.audio&&check('transcripts','Include linked transcripts')}
    </div>
    {restricted&&!settings.privateNotes&&<strong>This note is private. Include private notes to export it.</strong>}
    <p>{editable?'Restore the unchanged ZIP as a new project. You can open Markdown and CSV separately. Originals may include personal information.':
      'Includes headings, tables, drawings, figures and references. Recordings and guest details stay out.'} Only saved work is included. Local drafts, pending proposals and access permissions stay out.</p>
    <div><button disabled={!project||(!!note&&!item)||invalidRevision||restricted&&!settings.privateNotes}
      className="btn primary" onClick={()=>begin({...settings,privateNotes:(!item||!!restricted)&&settings.privateNotes,
        space,note:note||undefined,format,revision})}>{editable?'Review editable copy':'Preview PDF'}</button></div>
  </>;
}
