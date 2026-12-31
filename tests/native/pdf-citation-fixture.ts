import {createHash,randomUUID as id} from 'node:crypto';
import {PDFDocument} from 'pdf-lib';

export async function document(titles:string[]){
  const pdf=await PDFDocument.create();
  pdf.setCreationDate(new Date(0));
  pdf.setModificationDate(new Date(0));
  for(const text of titles){
    const page=pdf.addPage([460,620]);
    page.drawText(text,{x:96,y:380,size:28});
  }
  return Buffer.from(await pdf.save());
}
const bytes=await document(['Shoreline','Estuary']);
export const digest=createHash('sha256').update(bytes).digest('hex');
const name='Field guide.pdf';
export function initialNotes(owner:string){
  const space=id();
  return [
    {action:'space',owner,space,operation:id(),title:'Fieldwork'},
    {action:'importSource',owner,space,operation:id(),file:id(),name,bytes:bytes.length,data:bytes.toString('base64'),sha256:digest},
    {action:'save',owner,space,operation:id(),note:id(),block:id(),base:0,title:'River channel',text:'The first reading was clear.'},
  ];
}
