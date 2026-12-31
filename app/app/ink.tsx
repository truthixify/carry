import { useEffect, useState } from 'react';
import { ChevronLeft, ChevronRight, ZoomIn, ZoomOut } from 'lucide-react';
import type { Block, InkPage } from '../../lib/carry/contract';
import { call } from '../carry-client';
import { placedPhoto, type LinkedPhoto } from '../../lib/carry/sources';
import { paperAppearance } from '../../lib/carry/paper';
import type { Sticker } from '../../lib/carry/document';

export function InkPages({pages,review=false,blocks,move,owner,space,files}:{files?:{file:string;space:string}[];owner?:string;space?:string;pages?:InkPage[];review?:boolean;blocks?:Block[];move?:(b:Block)=>void}) {
  const sheets=pages?.filter(p=>review || !p.removed) ?? [];
  const [selected,select]=useState('');
  const [zoom,setZoom]=useState(false);
  const [failed,setFailed]=useState('');
  if(!sheets.length) return null;
  const index=Math.max(0,sheets.findIndex(p=>p.id===selected));
  const page=sheets[index];
  const caption=page.label.trim() || 'Handwritten page';
  function go(offset:number) {
    select(sheets[index+offset].id);
    setZoom(false);
  }
  return <figure className="ink-pages">
    <figcaption>
      <span aria-live="polite">
        <strong>{page.removed?'Removed · ':''}{caption}</strong>
        <span>Page {index+1} of {sheets.length} · {page.paper==='dots'?'Dotted':page.paper[0].toUpperCase()+page.paper.slice(1)}</span>
      </span>
      <span className="ink-controls">
        {sheets.length>1 && <>
          <button type="button" className="icon" aria-label="Previous sheet" disabled={index===0} onClick={()=>go(-1)}><ChevronLeft/></button>
          <button type="button" className="icon" aria-label="Next sheet" disabled={index===sheets.length-1} onClick={()=>go(1)}><ChevronRight/></button>
        </>}
        <button type="button" className="icon" aria-label={zoom?'Fit handwritten page':'Enlarge handwritten page'}
          onClick={()=>setZoom(v=>!v)}>{zoom?<ZoomOut/>:<ZoomIn/>}</button>
      </span>
    </figcaption>
    {failed===page.stamp ?
      <p className="desk-warning">This preview couldn’t open. The original drawing is still in your notebook.</p> :
      <div key={page.stamp} className={'ink-sheet'+(zoom?' enlarged':'')} tabIndex={zoom?0:undefined}
        role="group" aria-label="Paper preview">
        <div className="paper-layer">
        <img alt={caption+' · '+(index+1)} width={1152} height={1536} loading="lazy"
          src={'data:image/png;base64,'+page.preview} onError={()=>setFailed(page.stamp)}/>
        {blocks?.filter((b):b is Sticker|LinkedPhoto=>b.page===page.id&&(b.kind==='sticker'||placedPhoto(b))).map(b=>
          <PaperText key={b.id} box={b} move={move} owner={b.kind==='attachment'&&files?.some(m=>m.space===space&&m.file===b.file)?owner:undefined} space={space}/>)}
        </div>
      </div>}
  </figure>;
}

function Photo({b,owner,space}:{b:LinkedPhoto;owner?:string;space?:string}) {
  const [url,show]=useState('');
  const {file,revision,digest}=b;
  useEffect(()=>{
    let current=true;
    show('');
    if(owner&&space) call({action:'readSource',owner,space,file,revision,include:'preview'}).then(reply=>{
      const asset=reply.sourceFile;
      if(current&&asset?.meta.digest===digest&&asset.thumbnail) show('data:image/png;base64,'+asset.thumbnail);
    }).catch(()=>{});
    return ()=>{current=false;};
  },[file,revision,owner,space,digest]);
  return owner&&space&&url?<img className="paper-photo" draggable={false} alt={b.name} src={url}/>:<small>{b.name} · Preview unavailable</small>;
}

function PaperText({box:b,move,owner,space}:{box:Sticker|LinkedPhoto;move?:(b:Block)=>void;owner?:string;space?:string}) {
  const [drag,setDrag]=useState<{x:number;y:number;left:number;top:number}>();
  const {paperTurns=0,paperSize=20}=paperAppearance(b);
  const w=paperTurns%2?b.height:b.width,h=paperTurns%2?b.width:b.height;
  const style={left:((drag?.x??b.x)+(b.width-w)/2)/7.68+'%',top:((drag?.y??b.y)+(b.height-h)/2)/10.24+'%',
    width:w/7.68+'%',height:h/10.24+'%',transform:'rotate('+paperTurns*90+'deg)',fontSize:paperSize/7.68+'cqw'};
  const content=b.kind==='sticker'?b.text:<Photo b={b} owner={owner} space={space}/>;
  const className=b.kind==='sticker'?'paper-text':'paper-text photo-object';
  if(!move) return <div className={className} style={style}>{content}</div>;
  function clamp(x:number,y:number) {
    return {x:Math.min(768-b.width,Math.max(0,Math.round(x))),y:Math.min(1024-b.height,Math.max(0,Math.round(y)))};
  }
  return <button className={className} aria-label={'Move on paper, '+(b.kind==='sticker'?b.text:b.name)} style={style}
    onKeyDown={e=>{
      if(!['ArrowUp','ArrowDown','ArrowLeft','ArrowRight'].includes(e.key)) return;
      e.preventDefault();
      const by=e.shiftKey?20:4;
      move({...b,...clamp(b.x+(e.key==='ArrowRight'?by:e.key==='ArrowLeft'?-by:0),
        b.y+(e.key==='ArrowDown'?by:e.key==='ArrowUp'?-by:0))});
    }}
    onPointerDown={e=>{
      e.currentTarget.setPointerCapture(e.pointerId);
      setDrag({x:b.x,y:b.y,left:e.clientX,top:e.clientY});
    }}
    onPointerMove={e=>{
      if(!drag||!e.currentTarget.hasPointerCapture(e.pointerId)) return;
      const frame=e.currentTarget.parentElement!.getBoundingClientRect();
      setDrag({...drag,...clamp(b.x+768*(e.clientX-drag.left)/frame.width,b.y+1024*(e.clientY-drag.top)/frame.height)});
    }}
    onPointerCancel={()=>setDrag(undefined)}
    onPointerUp={()=>{if(drag&&(drag.x!==b.x||drag.y!==b.y)) move({...b,x:drag.x,y:drag.y});setDrag(undefined);}}>
    {content}
  </button>;
}
