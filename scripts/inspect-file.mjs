// One bounded child per extraction. No credentials, connector addresses or
// user-provided paths are passed to this process. Only its typed result is read.
import { parse } from 'csv-parse/sync';
import { extname } from 'node:path';

const chars=400000;
const lines=16000;

function invalid(code) {throw new Error(code);}
function decode(input,selected) {
  let encoding=selected??'auto';
  if(encoding==='auto') {
    encoding=input[0]===255&&input[1]===254?'utf-16le':input[0]===254&&input[1]===255?'utf-16be':'utf-8';
  }
  let text;
  try {text=new TextDecoder(encoding,{fatal:true}).decode(input);}
  catch {invalid('encoding');}
  if(/[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(text)) invalid('encoding');
  if(!text.trim()) invalid('corrupt');
  return {encoding,text};
}
function typed(input,extension,selection) {
  const {encoding,text}=decode(input,selection);
  const markdown=extension!=='txt';
  let heading;
  const all=text.split(/\r\n?|\n/);
  const locations=[];
  let total=0;
  for(const [i,raw] of all.entries()) {
    if(i>=lines||total>=chars) break;
    const line=i+1,value=raw.slice(0,chars-total);
    total+=raw.length;
    if(markdown&&/^#{1,6}\s+/.test(raw)) heading=raw.replace(/^#{1,6}\s+/,'').trim().slice(0,160);
    locations.push({label:'Line '+line,line,text:value,...heading?{heading}:{}});
  }
  const partial=all.length>lines||total>chars;
  return {kind:markdown?'markdown':'text',encoding,locations,searchable:partial?
    'First '+locations.length+' lines, up to 400,000 characters. The original contains more.':
    'All '+all.length+(all.length===1?' line':' lines')+(markdown?', including Markdown headings.':'.')};
}

function table(input,selection) {
  const {encoding,text}=decode(input,selection);
  if(text.length>chars) invalid('table_limit');
  let records;
  try {
    records=parse(text,{bom:true,skip_empty_lines:true,raw:true,max_record_size:50000,to:2502});
  } catch {invalid('csv');}
  if(records.length<2) invalid('csv');
  const [first,...entries]=records;
  const headers=first.record;
  if(!headers.length||headers.some(h=>!h.trim())) invalid('csv');
  if(headers.length>80||entries.length>2500||entries.length*headers.length>70000) invalid('table_limit');
  // Quoted CRLFs are a single physical newline. Parser record counters can
  // count them twice. Locate the raw records in order in the decoded input.
  let previous=0,cursor=0,line=1;
  function start(raw) {
    const offset=text.indexOf(raw,cursor);
    if(offset<0) invalid('csv');
    line+=text.slice(previous,offset).match(/\r\n?|\n/g)?.length??0;
    previous=offset;
    cursor=offset+raw.length;
  }
  start(first.raw);
  const rows=entries.map(r=>r.record);
  const locations=entries.map(({record,raw},i)=>{
    start(raw);
    return {label:'Row '+(i+2),row:i+2,line,text:record.join(' · ')};
  });
  return {kind:'csv',encoding,rows,headers,locations,searchable:
    'All '+headers.length+(headers.length===1?' column and ':' columns and ')+rows.length+(rows.length===1?' data row.':' data rows.')+' Row 1 contains the headings.'};
}

async function pdf(input) {
  if(!input.subarray(0,1024).includes('%PDF-')||!input.subarray(-4096).includes('%%EOF')) invalid('corrupt');
  const {getDocument}=await import('pdfjs-dist/legacy/build/pdf.mjs');
  const task=getDocument({data:Uint8Array.from(input),isEvalSupported:false,useWorkerFetch:false,disableFontFace:true,
    useSystemFonts:false,maxImageSize:18000000,stopAtErrors:true,verbosity:0});
  try {
    const doc=await task.promise;
    if(doc.numPages>200) invalid('pages');
    const locations=[],scans=[];
    let total=0;
    let thumbnail;
    for(let i=1;i<=doc.numPages;i++) {
      const page=await doc.getPage(i);
      const content=await page.getTextContent();
      let text='';
      for(const item of content.items) if('str' in item) {
        text+=item.str+(item.hasEOL?'\n':' ');
        if(total+text.length>chars) invalid('pages');
      }
      text=text.trim();
      if(!text) scans.push(i);
      total+=text.length;
      locations.push({page:i,label:'Page '+i,text});
      if(i===1) {
        // A preview is optional. Failure to render a thumbnail must not make
        // an otherwise readable original disappear.
        try {
          const {createCanvas}=await import('@napi-rs/canvas');
          const first=page.getViewport({scale:1});
          const viewport=page.getViewport({scale:760/Math.max(first.width,first.height)});
          const canvas=createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));
          await page.render({canvas,canvasContext:canvas.getContext('2d'),viewport}).promise;
          thumbnail=canvas.toBuffer('image/png');
        } catch { /* The original remains available. */ }
      }
      page.cleanup();
    }
    const searchable=scans.length? (doc.numPages-scans.length)+' of '+doc.numPages+
      ' pages have embedded text. No searchable text on '+scans.join(', ')+'. Add a text version for those pages.':
      'Embedded text on all '+doc.numPages+' pages. Images have no text recognition.';
    return {details:{kind:'pdf',pages:doc.numPages,scans,locations,searchable},thumbnail};
  } catch (e) {
    if(e?.name==='PasswordException') invalid('password');
    throw e;
  } finally {await task.destroy();}
}

async function photo(input,mime) {
  const sharp=(await import('sharp')).default;
  sharp.concurrency(1);
  const image=sharp(input,{limitInputPixels:40000000,failOn:'error'});
  const {format,width,height,pages}=await image.metadata();
  if(!width||!height||'image/'+format!==mime||(pages??1)!==1) invalid('corrupt');
  const thumbnail=await image.rotate().resize(900,900,{fit:'inside',withoutEnlargement:true}).png().toBuffer();
  return {details:{kind:'photo',width,height,locations:[],searchable:
    'Filename only. This image has no text recognition.'},thumbnail};
}
async function sound(input,mime) {
  const {parseBuffer}=await import('music-metadata');
  const {format}=await parseBuffer(input,{mimeType:mime,size:input.length},{duration:true,skipCovers:true});
  const expected={'audio/wav':/WAVE/i,'audio/mpeg':/MPEG/i,'audio/mp4':/M4A|MP4|isom|mp4a/i,
    'audio/aac':/ADTS|AAC|MPEG/i,'audio/flac':/FLAC/i,'audio/ogg':/Ogg/i};
  if(!expected[mime]?.test(format.container??'')||!Number.isFinite(format.duration)||format.duration<=0||
      !format.sampleRate||!format.numberOfChannels) invalid('corrupt');
  return {details:{kind:'audio',duration:format.duration,locations:[],
    searchable:'Filename only. Play the original recording. No transcript has been created.'}};
}
async function extract({input,name,mime,charset}) {
  if(mime==='application/pdf') return pdf(input);
  if(mime.startsWith('image/')) return photo(input,mime);
  if(mime.startsWith('audio/')) return sound(input,mime);
  return {details:mime==='text/csv'?table(input,charset):typed(input,extname(name).slice(1).toLowerCase(),charset)};
}
process.once('message',async request=>{
  let result;
  try {
    result=await extract(request);
    if(JSON.stringify(result.details).length>4500000) invalid('index_limit');
    if(result.thumbnail?.length>3000000) delete result.thumbnail;
  } catch(e) {
    const allowed=['encoding','csv','table_limit','pages','password','index_limit'];
    result={error:allowed.includes(e?.message)?e.message:'corrupt'};
  }
  process.send(result,()=>process.exit(0));
});
