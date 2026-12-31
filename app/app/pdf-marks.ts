import { z } from 'zod';
import type { SourceMeta } from '../../lib/carry/sources';
const number=z.number().min(0).max(1);
const stroke=z.strictObject({
  id:z.uuid(),page:z.int().min(1).max(200),tool:z.enum(['pen','highlight']),
  points:z.array(z.tuple([number,number])).min(1).max(4096),
  at:z.int().positive(),
});
export type Stroke=z.infer<typeof stroke>;
export const markPrefix=(owner:string)=>'carry:pdf:v1:'+owner+':';
export const markKey=(owner:string,m:SourceMeta)=>[markPrefix(owner)+m.space,m.file,m.revision,m.digest,''].join(':');
export function readMarks(key:string) {
  const marks:Stroke[]=[];
  for(const k of Object.keys(localStorage)) {
    if(!k.startsWith(key)) continue;
    const result=stroke.safeParse(JSON.parse(localStorage.getItem(k)??'null'));
    if(!result.success||key+result.data.id!==k) throw Error('One mark could not be opened.');
    marks.push(result.data);
  }
  return marks.sort((a,b)=>a.at-b.at||a.id.localeCompare(b.id));
}
export function paint(target:HTMLCanvasElement,marks:Stroke[]) {
  const ctx=target.getContext('2d')!;
  const {width:w,height:h}=target;
  ctx.save();
  for(const line of marks) {
    const [x,y]=line.points[0];
    ctx.lineCap='round';ctx.lineJoin='round';
    ctx.lineWidth=w*(line.tool==='highlight'?.028:.0045);
    ctx.strokeStyle=line.tool==='highlight'?'#f5bb1590':'#174788';
    ctx.beginPath();ctx.moveTo(w*x,h*y);
    for(const [a,b] of line.points) ctx.lineTo(w*a,h*b);
    if(line.points.length===1) ctx.lineTo(w*x+.01,h*y);
    ctx.stroke();
  }
  ctx.restore();
}

// Render just the reviewed sheet. Neither the source PDF's scripts, attachments,
// other pages nor hidden private marks are copied into the new document.
export async function pageCopy(canvas:HTMLCanvasElement,marks:Stroke[]) {
  const {PDFDocument}=await import('pdf-lib');
  const flat=document.createElement('canvas');
  flat.width=canvas.width;flat.height=canvas.height;
  flat.getContext('2d')!.drawImage(canvas,0,0);paint(flat,marks);
  const blob=await new Promise<Blob>((resolve,reject)=>flat.toBlob(v=>v?resolve(v):reject(Error('Page could not be rendered.')),'image/png'));
  const file=await PDFDocument.create();
  const image=await file.embedPng(await blob.arrayBuffer());
  const scale=841.89/Math.max(image.width,image.height);
  const width=image.width*scale,height=image.height*scale;
  const page=file.addPage([width,height]);
  page.drawImage(image,{x:0,y:0,width,height});
  return Uint8Array.from(await file.save());
}
