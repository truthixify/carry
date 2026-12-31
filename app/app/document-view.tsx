import type { ReactNode } from 'react';
import type { Block } from '../../lib/carry/contract';
import { isAnnotation, isText, safeLink, textOf, type Mark, type TextBlock } from '../../lib/carry/document';
import { File, Link2, MessageSquareText, Unlink } from 'lucide-react';

function styled(text:string,marks:Mark[]) {
  if(!marks.length) return text;
  const edges=Array.from(new Set([0,text.length,...marks.flatMap(m=>[m.start,m.end])])).sort((a,b)=>a-b);
  return edges.slice(1).map((end,i)=>{
    const start=edges[i];
    const names=marks.filter(m=>m.start<=start&&m.end>=end).map(m=>'mark-'+m.style);
    return <span key={start} className={names.join(' ')}>{text.slice(start,end)}</span>;
  });
}
export function RichText({block:b}:{block:TextBlock}) {
  const text=styled(b.text,b.marks??[]);
  if(b.style==='heading') return <h3 className="doc-heading">{text}</h3>;
  if(b.style==='subheading') return <h4 className="doc-subheading">{text}</h4>;
  if(b.style==='quote') return <blockquote>{text}</blockquote>;
  return <p>{text}</p>;
}

export function ReadBlock({block:b,open,children}:{block:Block;open?:(id:string)=>void;children?:ReactNode}) {
  if(isText(b)) return <RichText block={b}/>;
  if(isAnnotation(b)) return <aside className={'passage'+(b.detached?' detached':'')}>
    <strong>{b.detached?<Unlink/>:<MessageSquareText/>}
      {b.style==='question'?'Question':b.style==='citation'?'Citation':'Comment'}{b.author?' · '+b.author:''}
      {b.resolved?' · Resolved':''}
    </strong>
    <blockquote>“{b.excerpt}”</blockquote><p>{b.text}</p>
    {b.detached&&<small>The passage changed. Select a passage to reattach this {b.style}.</small>}
    {children}
  </aside>;
  if(b.kind==='list'&&Array.isArray(b.items)) {
    const List=b.ordered?'ol':'ul';
    return <List>{b.items.map((item,i)=><li key={i}>{String(item)}</li>)}</List>;
  }
  if(b.kind==='table'&&Array.isArray(b.rows)) return <div className="table-scroll">
    <table><tbody>{b.rows.map((row,r)=>{
      const Cell=r===0?'th':'td';
      return Array.isArray(row)?<tr key={r}>{row.map((cell,c)=><Cell key={c}>{String(cell)}</Cell>)}</tr>:null;
    })}</tbody></table>
  </div>;
  if(b.kind==='link') {
    const url=safeLink(b.url);
    return url?<a className="doc-link" href={url} target="_blank" rel="noreferrer noopener"><Link2/>{textOf(b)||url}</a>:
      typeof b.target==='string'&&open?<button className="text-btn" onClick={()=>open(String(b.target))}><Link2/>{textOf(b)||'Related note'}</button>:
      <p className="muted">{textOf(b)||'Related note'} · Link unavailable here</p>;
  }
  if(b.kind==='tag') return <span className="doc-tag">#{textOf(b)}</span>;
  if(b.kind==='sticker') return <p className="muted">On paper · {textOf(b)}</p>;
  if(b.kind==='attachment') return <div className="doc-file"><File/>{String(b.name??'Attachment')}<small>{typeof b.bytes==='number'?b.bytes+' bytes':''}</small>{children}</div>;
  return <p className="protected-block">{textOf(b)||'Preserved '+b.kind+' block'} · Read only</p>;
}

export function ReadDocument({blocks,open}:{blocks:Block[];open?:(id:string)=>void}) {
  return <div className="document-read">{blocks.map(b=><ReadBlock key={b.id} block={b} open={open}/>)}</div>;
}
