import PDFDocument from 'pdfkit';
import sharp from 'sharp';
import { typography } from './print-type.mjs';

const left=53,width=489,top=74,bottom=776,ink='#1b302b',muted='#465b54',accent='#24634f',rule='#c8d6d0';
const emptyTitle='Untitled note';
const step=size=>size*1.5;
function tooLarge() {throw new Error('large');}

async function print({title,notes,images,references,report}) {
  const doc=new PDFDocument({autoFirstPage:false,size:'A4',margin:0,pdfVersion:'1.3',bufferPages:true,
    info:{CreationDate:new Date(0),Producer:'',Creator:''}});
  // PDFKit reads these defaults internally. Exclude them from the saved
  // information dictionary and omit author, account and creation metadata.
  for(const k of Object.keys(doc.info)) Object.defineProperty(doc.info,k,{enumerable:false});
  const parts=[];
  const file=new Promise((resolve,reject)=>{
    doc.on('data',chunk=>parts.push(chunk));
    doc.on('end',()=>resolve(Buffer.concat(parts)));
    doc.on('error',reject);
  });
  const sample=[title,...references.values()];
  for(const n of notes) {
    sample.push(n.title,...(n.pages??[]).map(p=>p.label));
    for(const b of n.blocks) sample.push(b.name??'',b.text??'',b.url??'',...(b.items??[]),...(b.rows??[]).flat());
  }
  const {wrap,label,draw,summary}=await typography(doc,sample.join(' '),report);
  const sources=new Map(),index=new Map(notes.map((n,i)=>[n.id,{name:n.title||emptyTitle,index:i+1}]));
  let page=0,y=top,section='',figure=0,table=0;
  function line(x,y,w,color=rule,thickness=0.6) {
    doc.moveTo(x,y).lineTo(x+w,y).lineWidth(thickness).strokeColor(color).stroke();
  }
  function next() {
    if(++page>300) tooLarge();
    doc.addPage();
    label(title,left,32,width-135,9,'strong',accent);
    label(section,left+width-130,32,130,9,'body',muted,'right');
    line(left,54,width);
    y=top;
  }
  function need(amount) {if(y+amount>bottom) next();}
  function paragraph(text,{size=11,style='body',color=ink,inset=0,after=9,hold=0,marks=[],quote=false}={}) {
    if(!text?.trim()) return;
    const max=width-inset;
    const lines=wrap(text,max,size,style,marks);
    const leading=step(size);
    need(Math.min(lines.length,2)*leading+hold);
    for(const [i,row] of lines.entries()) {
      if(i===lines.length-2) need(2*leading+hold);
      else need(leading+(i===lines.length-1?hold:0));
      if(quote) doc.rect(left+2,y,1.6,leading).fill('#a6bfb2');
      draw(row,left+inset,y,size,color,max);
      y+=leading;
    }
    y+=after;
  }
  function textBlock(b,extra) {
    const text=b.text+extra;
    if(b.style==='heading'||b.style==='subheading') {
      y+=6;
      paragraph(text,{size:b.style==='heading'?18:13,style:b.style==='heading'?'title':'strong',
        color:b.style==='heading'?ink:accent,hold:33,after:7,marks:b.marks});
    } else if(b.style==='quote') {
      paragraph(text,{style:'slant',color:muted,quote:true,inset:16,marks:b.marks});
    } else paragraph(text,{marks:b.marks});
  }
  function tableBlock(rows) {
    table++;
    const columns=rows[0].length,groups=[];
    // Split wide data into legible panels, repeating its first column as a key.
    for(let start=1;start<columns||start===1;start+=5)
      groups.push([0,...Array.from({length:Math.min(5,columns-start)},(_,i)=>start+i)]);
    for(const [i,cols] of groups.entries()) {
      const gutter=6,size=9,leading=13.6;
      const weights=cols.map(j=>Math.sqrt(Math.min(44,Math.max(8,...rows.map(r=>r[j].length)))));
      const total=weights.reduce((a,b)=>a+b,0);
      const widths=weights.map(v=>Math.floor(50+(width-50*cols.length)*v/total));
      widths[0]+=width-widths.reduce((a,b)=>a+b,0);
      const title='Table '+table+(groups.length>1?'   /   Part '+(i+1)+' of '+groups.length:'');
      const prepare=(row,header=false)=>cols.map((j,k)=>wrap(row[j],widths[k]-gutter*2,size,header?'strong':'body'));
      const header=prepare(rows[0],true);
      const height=cells=>Math.max(...cells.map(lines=>lines.length));
      const labelRow=height(header)>6?prepare(rows[0].map((_,j)=>'Column '+(j+1)),true):header;
      function drawRow(cells,offset,count,heading,shade) {
        const h=count*leading+10;
        if(heading||shade) doc.rect(left,y,width,h).fill(heading?'#dcebe3':'#f3f7f4');
        let x=left;
        for(const [col,lines] of cells.entries()) {
          for(const [ix,row] of lines.slice(offset,offset+count).entries())
            draw(row,x+gutter,y+5+ix*leading,size,ink,widths[col]-gutter*2);
          x+=widths[col];
        }
        y+=h;
        line(left,y,width,heading?'#8eac9d':rule,heading?0.75:0.35);
      }
      function start(continued) {
        if(continued) next();
        label(title+(continued?'   /   Continued':''),left,y,width,9,'strong',accent);
        y+=21;
        drawRow(labelRow,0,height(labelRow),true,false);
      }
      need(21+height(labelRow)*leading+10+leading*2+10);
      start(false);
      for(const [ix,row] of rows.entries()) {
        if(ix===0&&labelRow===header) continue;
        const cells=ix===0?header:prepare(row);
        const length=height(cells);
        let offset=0;
        const full=Math.floor((bottom-top-21-20-height(labelRow)*leading)/leading);
        if(length<=full&&length*leading+10>bottom-y) start(true);
        while(offset<length) {
          const fit=Math.floor((bottom-y-10)/leading);
          if(fit<1) {start(true);continue;}
          const count=Math.min(fit,length-offset);
          drawRow(cells,offset,count,!ix,ix%2===0);
          offset+=count;
          if(offset<length) start(true);
        }
      }
      y+=16;
    }
  }
  async function photo(key) {
    if(!sources.has(key)) {
      try {
        const raw=images.get(key);
        if(!raw?.length) throw Error();
        const {data,info}=await sharp(raw,{limitInputPixels:40_000_000,failOn:'error'})
          .rotate().resize({width:1820,height:2150,fit:'inside',withoutEnlargement:true})
          .flatten({background:'#ffffff'}).png().toBuffer({resolveWithObject:true});
        sources.set(key,{data,w:info.width,h:info.height});
      } catch {throw new Error('figure');}
    }
    return sources.get(key);
  }
  const imageKey=b=>b.file+'@'+b.revision;
  async function figureBlock(b) {
    const image=await photo(imageKey(b));
    const scale=Math.min(width/image.w,333/image.h,1);
    const w=image.w*scale,h=image.h*scale;
    const name='Figure '+(++figure)+'   /   '+b.name;
    const caption=wrap(name,width,9,'body');
    need(h+caption.length*14+21);
    doc.image(image.data,left+(width-w)/2,y+4,{width:w,height:h});
    y+=h+11;
    for(const row of caption) {draw(row,left,y,9,muted,width,'center');y+=14;}
    y+=12;
  }
  async function sheetBlock(note,sheet,sheetIndex) {
    const caption=sheet.label.trim()||'Sheet '+(sheetIndex+1);
    const ratio=width/768,h=1024*ratio;
    need(h+33);
    label(caption,left,y,width,10,'strong',accent);
    y+=21;
    try {
      const raw=await sharp(Buffer.from(sheet.preview,'base64'),{limitInputPixels:1152*1536,failOn:'error'})
        .flatten({background:'#fff'}).png().toBuffer();
      doc.image(raw,left,y,{width,height:h});
    } catch {throw new Error('figure');}
    const objects=note.blocks.filter(b=>b.page===sheet.id);
    const overflow=[];
    for(const b of objects) {
      if(b.kind!=='sticker'&&b.kind!=='attachment') continue;
      const turns=Number.isInteger(b.paperTurns)&&b.paperTurns>=0&&b.paperTurns<4?b.paperTurns:0;
      const w=(turns%2?b.height:b.width)*ratio,boxHeight=(turns%2?b.width:b.height)*ratio;
      doc.save().translate(left+(b.x+b.width/2)*ratio,y+(b.y+b.height/2)*ratio).rotate(90*turns)
        .translate(-w/2,-boxHeight/2);
      if(b.kind==='attachment') {
        const image=await photo(imageKey(b));
        const scale=Math.min(w/image.w,boxHeight/image.h);
        doc.image(image.data,(w-image.w*scale)/2,(boxHeight-image.h*scale)/2,
          {width:image.w*scale,height:image.h*scale});
      } else {
        const size=(b.paperSize??20.74)*ratio;
        const rows=wrap(b.text,w,size,'title');
        const count=Math.max(0,Math.floor(boxHeight/(size*1.3)));
        for(const [i,r] of rows.slice(0,count).entries()) {
          if(r.width>w) break;
          draw(r,0,i*size*1.3,size,ink,w);
        }
        if(rows.length>count||rows.some(l=>l.width>w)) overflow.push(b.text);
      }
      doc.restore();
    }
    doc.rect(left,y,width,h).lineWidth(0.7).strokeColor(rule).stroke();
    y+=h+11;
    if(overflow.length) {
      report.warnings.push('Text that exceeded a box on '+caption+' is also printed below the sheet.');
      for(const value of overflow) paragraph(value,{size:10,inset:12,color:muted,quote:true});
    }
  }
  const citations=[];
  for(const [i,n] of notes.entries()) {
    section=notes.length>1?'Document '+(i+1)+' of '+notes.length:'';
    next();
    if(i===0&&title!==n.title) paragraph(title,{size:27,style:'title',color:accent,after:12,hold:42});
    const hasBody=n.blocks.some(b=>b.kind==='text'&&b.text.trim()||['table','list','link'].includes(b.kind)||
      b.kind==='attachment'&&!b.page);
    paragraph(n.title||emptyTitle,{size:hasBody?24:19,style:'title',hold:28,after:hasBody?17:8});
    const annotations=n.blocks.filter(b=>b.kind==='annotation');
    for(const b of n.blocks) {
      if(b.kind==='text') {
        const linked=annotations.filter(a=>a.block===b.id);
        const suffix=linked.filter(a=>a.style==='citation').map(a=>{
          citations.push({note:n.id,claim:a});
          return ' ['+citations.length+']';
        }).join('');
        textBlock(b,suffix);
        for(const a of linked.filter(a=>a.style!=='citation')) {
          paragraph((a.style==='question'?'Question':'Comment')+'   /   '+a.text,
            {size:10,color:accent,quote:true,inset:16});
        }
      } else if(b.kind==='list') {
        for(const [j,v] of b.items.entries()) paragraph((b.ordered?(j+1)+'.  ':'•  ')+v,{inset:12,after:4});
        y+=5;
      } else if(b.kind==='link') {
        const target=index.get(b.target);
        const display=target?target.name+' (document '+target.index+')':b.url;
        paragraph([b.text,display].filter(Boolean).join('   /   '),{size:10,color:accent});
      } else if(b.kind==='table') tableBlock(b.rows);
      else if(b.kind==='tag') paragraph('#'+b.text,{size:10,color:muted});
      else if(b.kind==='attachment'&&!b.page) await figureBlock(b);
    }
    for(const [i,sheet] of (n.pages??[]).entries()) await sheetBlock(n,sheet,i);
  }
  if(citations.length) {
    section='References';
    y+=15;
    need(95);
    paragraph('References',{size:19,style:'title',hold:30});
    for(const [i,{note,claim}] of citations.entries()) {
      const source=references.get(note+'/'+claim.id);
      paragraph('['+(i+1)+']  '+claim.text,{size:10,style:'strong',after:source?3:10,hold:source?20:0});
      if(source) paragraph(source,{size:9.5,inset:17,color:muted,after:11});
    }
  }
  report.printPages=page;
  for(let i=0;i<page;i++) {
    doc.switchToPage(i);
    line(left,793,width);
    if(report.annotations) label('Annotated copy',left,805,200,9,'body',muted);
    label((i+1)+'   /   '+page,left+width-110,805,110,9,'strong',muted,'right');
  }
  summary();
  doc.end();
  return {data:await file,report};
}

process.once('message',async input=>{
  let result;
  try {result=await print(input);}
  catch(e) {result={error:['large','figure'].includes(e.message)?e.message:'fonts'};}
  process.send(result,()=>process.disconnect());
});
