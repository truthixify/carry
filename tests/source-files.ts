import sharp from 'sharp';
import { PDFDocument } from 'pdf-lib';

export function silence(seconds=1) {
  const rate=8000,frames=rate*seconds;
  const wav=Buffer.alloc(44+frames);
  wav.write('RIFF');wav.writeUInt32LE(frames+36,4);wav.write('WAVEfmt ',8);wav.writeUInt32LE(16,16);
  wav.writeUInt16LE(1,20);wav.writeUInt16LE(1,22);wav.writeUInt32LE(rate,24);wav.writeUInt32LE(rate,28);
  wav.writeUInt16LE(1,32);wav.writeUInt16LE(8,34);wav.write('data',36);wav.writeUInt32LE(frames,40);
  wav.fill(128,44);
  return wav;
}
export async function fieldFiles() {
  const pic=await sharp({create:{width:240,height:180,channels:3,background:'#cbded7'}}).png().toBuffer();
  const pdf=await PDFDocument.create();
  pdf.addPage().drawText('North bank');
  pdf.addPage().drawImage(await pdf.embedPng(pic),{x:20,y:240,width:240,height:180});
  pdf.addPage().drawText('West bank');
  return {
    'river.txt':Buffer.from('North bank\nWater was clear.\nLate visit.'),
    'practice.md':Buffer.concat([Buffer.from([255,254]),Buffer.from('# Summary\nReed beds\n## Findings\nClear','utf16le')]),
    'results.csv':Buffer.from('Place,Total,Notes\r\n"South, west",40,"First line\r\nSecond line"\r\nNorth,12,Shallow'),
    'bank.png':pic,'field.wav':silence(),'assignment.pdf':Buffer.from(await pdf.save()),
  };
}
