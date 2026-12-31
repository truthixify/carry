import { z } from 'zod';
import type { Block, Note } from './contract.ts';
import { evidenceRef } from './evidence.ts';
import { linkedFile } from './sources.ts';
import { CarryError } from './problem.ts';

// Offsets use UTF-16 on the web and Foundation. A range always points
// at one stable text block and carries the exact excerpt that was selected.
const id=z.uuid();
const line=z.string().max(16_000);
const offset=z.int().min(0).max(100_000);
const pair={start:offset,end:offset};
const mark=z.strictObject({id,...pair,style:z.enum(['bold','italic','underline','highlight','code'])});
export type Mark=z.infer<typeof mark>;
const frame={page:id,x:z.number().min(0).max(768),y:z.number().min(0).max(1024),
  width:z.number().positive().max(768),height:z.number().positive().max(1024)};
const richText=z.looseObject({id,kind:z.literal('text'),text:z.string().max(100_000),
  style:z.enum(['paragraph','heading','subheading','quote']).optional(),marks:z.array(mark).max(200).optional()});
const annotation=z.looseObject({
  id,kind:z.literal('annotation'),style:z.enum(['question','comment','citation']),text:line.min(1),
  block:id,excerpt:line.min(1),revision:z.int().positive(),...pair,detached:z.boolean().optional(),
  evidence:evidenceRef.optional(),author:z.string().max(120).optional(),resolved:z.boolean().optional(),unverified:z.boolean().optional(),
});
const list=z.looseObject({id,kind:z.literal('list'),ordered:z.boolean(),
  items:z.array(line).min(1).max(300)});
const table=z.looseObject({id,kind:z.literal('table'),
  rows:z.array(z.array(z.string().max(8000)).min(1).max(16)).min(1).max(200)});
const link=z.looseObject({id,kind:z.literal('link'),text:line,target:id.optional(),
  url:z.string().max(2048).optional()});
const tag=z.looseObject({id,kind:z.literal('tag'),text:z.string().min(1).max(64)});
const sticker=z.looseObject({id,kind:z.literal('sticker'),text:line,...frame});
const schemas={text:richText,annotation,list,table,link,tag,sticker};
export type Annotation=z.infer<typeof annotation>;
export type TextBlock=z.infer<typeof richText>;
export type Sticker=z.infer<typeof sticker>;
export type Table=z.infer<typeof table>;
export const documentCommand=z.enum(['insert','split','merge','move','delete','paste','undo','redo','restore',
  'format','annotate','reattach','edit','resize','attach']);
export type DocumentCommand=z.infer<typeof documentCommand>;
export function safeLink(value:unknown) {
  if(typeof value!=='string') return;
  try {
    const url=new URL(value);
    if(['https:','http:'].includes(url.protocol)&&!url.username&&!url.password) return url.href;
  } catch { /* Incomplete links stay as text in the local draft. */ }
}
export function supported(b:Block) {return Object.hasOwn(schemas,b.kind);}
export function isText(b:Block): b is TextBlock {return b.kind==='text'&&typeof b.text==='string';}
export function isAnnotation(b:Block): b is Annotation {return b.kind==='annotation'&&annotation.safeParse(b).success;}
export function textOf(b?:Block) {return b&&typeof b.text==='string'?b.text:'';}
// Removed sheets keep their objects in storage so Restore can recover them.
// Readers, copies and downloads must use the sheets in the requested version.
export function onVisibleSheet(b:Block,sheets:ReadonlySet<string>) {
  if(b.kind==='sticker'||(linkedFile(b)&&b.page!==undefined))
    return typeof b.page==='string'&&sheets.has(b.page);
  return true;
}
export function visibleSheetIDs(pages?:Note['pages'],remembered:readonly string[]=[]) {
  const sheets=new Set(remembered);
  for(const p of pages??[]) {
    if(p.removed) sheets.delete(p.id);
    else sheets.add(p.id);
  }
  return sheets;
}
export function visibleBlocks(note:Pick<Note,'blocks'|'pages'>,remembered?:readonly string[]) {
  const sheets=visibleSheetIDs(note.pages,remembered);
  return note.blocks.filter(b=>onVisibleSheet(b,sheets));
}
export function textSummary(blocks:Block[]) {
  return blocks.map(b=>{
    if(b.kind==='table'&&Array.isArray(b.rows)) return b.rows.map(row=>Array.isArray(row)?row.join('\t'):'').join('\n');
    if(b.kind==='list'&&Array.isArray(b.items)) return b.items.map((item,i)=>(b.ordered?i+1+'. ':'• ')+item).join('\n');
    if(b.kind==='link') return textOf(b)+(safeLink(b.url)?' ('+b.url+')':'');
    if(b.kind==='annotation') return String(b.style)+': '+textOf(b)+' — “'+String(b.excerpt)+'”';
    if(b.kind==='attachment') return String(b.name??'Attachment');
    return textOf(b)||(!supported(b)?'['+b.kind+']':'');
  }).join('\n\n');
}
function invalid(message:string):never {throw new CarryError(400,'document_invalid',message);}
const inRange=(value:string,start:number,end:number)=>start>=0&&end>start&&end<=value.length&&
  !/[\uDC00-\uDFFF]/.test(value.charAt(start))&&!/[\uDC00-\uDFFF]/.test(value.charAt(end));

export function validateDocument(blocks:Block[],pages:Note['pages']=[]) {
  if(blocks.length>500||new Set(blocks.map(b=>b.id)).size!==blocks.length)
    invalid('Each section needs its own identifier. Keep up to 500 sections.');
  if(JSON.stringify(blocks).length>2_000_000) invalid('Split this document into smaller notes before saving.');
  for(const b of blocks) {
    if(!supported(b)) continue;
    const schema=schemas[b.kind as keyof typeof schemas];
    if(!schema.safeParse(b).success) invalid('Check the contents of the '+b.kind+' section.');
    if(isText(b)&&b.marks) {
      if(new Set(b.marks.map(m=>m.id)).size!==b.marks.length||b.marks.some(m=>!inRange(b.text,m.start,m.end)))
        invalid('Select text within the paragraph to format it.');
    } else if(b.kind==='table') {
      const {rows}=b as Table;
      if(rows.some(row=>row.length!==rows[0].length)) invalid('Every table row needs the same number of cells.');
    } else if(b.kind==='link') {
      if(b.target ? b.url!==undefined:!safeLink(b.url)) invalid('Choose a related note or an HTTP or HTTPS link.');
    } else if(b.kind==='sticker') {
      const box=b as Sticker;
      if(!pages.some(p=>p.id===box.page)||box.x+box.width>768||box.y+box.height>1024)
        invalid('Keep the object within its original sheet.');
    } else if(isAnnotation(b)&&!b.detached) {
      const text=textOf(blocks.find(t=>t.id===b.block&&isText(t)));
      if(!inRange(text,b.start,b.end)||text.slice(b.start,b.end)!==b.excerpt)
        invalid('Select the passage again before attaching the comment.');
    }
  }
}

export function canonical(value:unknown):string {
  if(Array.isArray(value)) return '['+value.map(canonical).join(',')+']';
  if(value&&typeof value==='object') return '{'+Object.entries(value).filter(([,v])=>v!==undefined)
    .sort(([a],[b])=>a<b?-1:a>b?1:0).map(([k,v])=>JSON.stringify(k)+':'+canonical(v)).join(',')+'}';
  return JSON.stringify(value);
}
const same=(a:unknown,b:unknown)=>canonical(a)===canonical(b);
export function keepProtected(base:Block[],proposed:Block[]) {
  for(const original of base) {
    const next=proposed.find(b=>b.id===original.id);
    if(!supported(original)&&!linkedFile(original)&&!same(original,next))
      throw new CarryError(409,'unsupported_block','Keep this protected object intact. You can edit the other sections.');
    if(next&&next.kind!==original.kind) invalid('Use a new identifier for a new kind of section.');
  }
}

// Follow only an unchanged prefix or suffix. A matching phrase elsewhere
// could be a different reference and must never silently acquire the question.
export function shifted(before:string,after:string,start:number,end:number) {
  if(!inRange(before,start,end)) return;
  if(before===after) return {start,end};
  let left=0,right=0;
  const limit=Math.min(before.length,after.length);
  while(left<limit&&before[left]===after[left]) ++left;
  while(right<limit-left&&before[before.length-1-right]===after[after.length-1-right]) ++right;
  if(end<=left) return {start,end};
  if(start>=before.length-right) {
    const by=after.length-before.length;
    return {start:start+by,end:end+by};
  }
}

export function replaceText(block:Block,text:string):Block {
  if(!isText(block)||!block.marks?.length) return {...block,text};
  const marks=block.marks.flatMap(m=>{
    const range=shifted(block.text,text,m.start,m.end);
    return range?[{...m,...range}]:[];
  });
  return {...block,text,marks};
}

export function trackPassages(before:Block[],after:Block[]):Block[] {
  return after.map(b=>{
    if(!isAnnotation(b)||b.detached) return b;
    const old=before.find(x=>x.id===b.id);
    const target=after.find(v=>v.id===b.block&&isText(v));
    if(!target) return {...b,detached:true};
    const text=textOf(target);
    if(old&&isAnnotation(old)&&old.block===b.block&&old.revision===b.revision&&
        old.start===b.start&&old.end===b.end&&old.excerpt===b.excerpt&&!old.detached) {
      const range=shifted(textOf(before.find(t=>t.id===b.block)),text,b.start,b.end);
      if(!range) return {...b,detached:true};
      return {...b,...range};
    }
    return inRange(text,b.start,b.end)&&text.slice(b.start,b.end)===b.excerpt?b:{...b,detached:true};
  });
}

export function mergeBlocks(base:Block[],current:Block[],proposed:Block[],preferProposal=false):Block[]|undefined {
  const original=new Map(base.map(b=>[b.id,b]));
  const local=new Map(proposed.map(b=>[b.id,b]));
  const remote=new Map(current.map(b=>[b.id,b]));
  const result=new Map<string,Block>();
  for(const key of new Set([...original.keys(),...local.keys(),...remote.keys()])) {
    const before=original.get(key),a=remote.get(key),b=local.get(key);
    if(same(before,b)) {if(a) result.set(key,a);continue;}
    if(!same(before,a)&&!same(a,b)&&!preferProposal) return;
    if(b) result.set(key,b);
  }
  const order=(blocks:Block[])=>blocks.filter(b=>result.has(b.id)).map(b=>b.id);
  const common=(blocks:Block[])=>order(blocks).filter(key=>remote.has(key)&&local.has(key)&&original.has(key));
  const starting=common(base),left=common(current),right=common(proposed);
  if(!same(starting,left)&&!same(starting,right)&&!same(left,right)&&!preferProposal) return;
  const useProposal=!same(starting,right);
  const keys=order(useProposal?proposed:current);
  const additions=order(useProposal?current:proposed);
  let after:string|undefined;
  for(const key of additions) {
    if(!keys.includes(key)) keys.splice(after?keys.indexOf(after)+1:0,0,key);
    after=key;
  }
  return trackPassages(current,keys.map(key=>result.get(key)!));
}

export function verifyPassages(base:Note|undefined,proposed:Block[],nextRevision:number,lookup:(revision:number)=>Note|undefined) {
  return proposed.map(b=>{
    if(!isAnnotation(b)) return b;
    const old=base?.blocks.find(item=>item.id===b.id);
    if(old&&isAnnotation(old)&&old.block===b.block&&old.excerpt===b.excerpt&&old.revision===b.revision&&
       !(old.detached&&!b.detached)) {
      if(old.unverified) return {...b,unverified:true};
      const verified={...b};delete verified.unverified;return verified;
    }
    const requested=b.revision;
    const source=requested===(base?.revision??0)+1 ? proposed : (requested<= (base?.revision??0)?lookup(requested)?.blocks:undefined);
    const target=source?.find(t=>t.id===b.block&&isText(t));
    // An anchor made and split in the same unsaved draft has no public
    // revision to cite. Keep its local quote without inventing provenance.
    if(b.detached&&source===proposed) return {...b,unverified:true,revision:nextRevision};
    if(!target) invalid('The referenced passage does not match the selected revision.');
    const current=proposed.find(t=>t.id===b.block&&isText(t));
    const here=current&&shifted(textOf(current),textOf(target),b.start,b.end);
    if(textOf(target).slice(b.start,b.end)!==b.excerpt &&
        (!here || textOf(target).slice(here.start,here.end)!==b.excerpt))
      invalid('The referenced passage does not match the selected revision.');
    const verified={...b,revision:source===proposed?nextRevision:b.revision};
    delete verified.unverified;
    return verified;
  });
}
