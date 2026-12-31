import { z } from 'zod';
const id=z.uuid();

// Lecture and task references use thousandths of a page. An ink
// transcription instead uses PencilKit points in the original canvas.
const part=z.int().min(0).max(1000);
export const sheetRegion=z.strictObject({page:id,stamp:id,x:part,y:part,width:part,height:part})
  .refine(v=>v.width>0&&v.height>0&&v.x+v.width<=1000&&v.y+v.height<=1000);
const coordinate=z.int().min(0).max(1024);
const transcription=z.strictObject({page:id,stamp:id,x:coordinate,y:coordinate,width:coordinate,height:coordinate})
  .refine(v=>v.width>0&&v.height>0&&v.x+v.width<=768&&v.y+v.height<=1024);

export function onCurrentPage(pages:readonly InkPage[]|undefined,ref:{page:string;stamp:string}) {
  return pages?.some(p=>!p.removed&&p.id===ref.page&&p.stamp===ref.stamp)===true;
}

export function currentTranscription(pages:readonly InkPage[]|undefined,source:unknown) {
  if(source==null) return;
  const parsed=transcription.safeParse(source);
  if(parsed.success&&onCurrentPage(pages,parsed.data)) return parsed.data;
}


export function paperAppearance(block:Record<string,unknown>) {
  const {paperTurns,paperSize}=block;
  return {
    ...(typeof paperTurns==='number'&&Number.isInteger(paperTurns)&&paperTurns>=0&&paperTurns<4&&{paperTurns}),
    ...(typeof paperSize==='number'&&Number.isInteger(paperSize)&&paperSize>=8&&paperSize<=96&&{paperSize}),
  };
}
// Paper has a fixed 768 × 1024 coordinate space. The portable image is a
// 1.5× PNG of that sheet. Clients without PencilKit never re-encode its original.
const encoded = z.string().min(4).max(6_000_000).regex(/^[A-Za-z0-9+/]+={0,2}$/)
  .refine(value => value.length % 4 === 0);
export const sheet = z.strictObject({
  id, stamp:id, format:z.literal('pencilkit-1'), rank:z.number().min(-1e9).max(1e9),
  label:z.string().max(100), paper:z.enum(['blank','ruled','grid','dots']), removed:z.boolean(),
  drawing:encoded, preview:encoded.refine(value=>{
    if (value.length<60 || !value.startsWith('iVBORw0KGgoAAAANSUhEUg')) return false;
    try {
      const header = Uint8Array.from(atob(value.slice(0,32)), c=>c.charCodeAt(0));
      const data = new DataView(header.buffer);
      return data.getUint32(16)===1152 && data.getUint32(20)===1536;
    } catch { return false; }
  }),
});
export type InkPage = z.infer<typeof sheet>;
