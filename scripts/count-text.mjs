// Executed in an isolated worker. Names, identity, source text and paths
// are not part of the persisted result or standard output.
import { readFileSync, writeFileSync, mkdirSync, renameSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { randomUUID } from 'node:crypto';

try {
  let raw='';
  for await(const chunk of process.stdin.setEncoding('utf8')) {
    raw+=chunk;
    if(raw.length>601000) throw new Error();
  }
  const job=JSON.parse(raw);
  if(!job || !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(job.ticket) ||
    typeof job.text!=='string' || !job.text.trim() || job.text.length>100000 ||
    !Number.isSafeInteger(job.until) || Date.now()>=job.until) throw new Error();
  const folder=join(homedir(),'.carry-counts');
  mkdirSync(folder,{recursive:true,mode:0o700});
  const path=join(folder,job.ticket+'.json');
  if(!existsSync(path)) {
    const segmenter=new Intl.Segmenter('en',{granularity:'word'});
    let words=0;
    for(const part of segmenter.segment(job.text)) if(part.isWordLike) words++;
    const glyphs=new Intl.Segmenter('en',{granularity:'grapheme'});
    let characters=0;
    for(const part of glyphs.segment(job.text)) characters++;
    if(Date.now()>=job.until) throw new Error();
    const tmp=join(folder,randomUUID()+'.tmp');
    writeFileSync(tmp,JSON.stringify({ticket:job.ticket,words,characters}),{flag:'wx',mode:0o600});
    renameSync(tmp,path);
  }
  const saved=JSON.parse(readFileSync(path,'utf8'));
  if(saved.ticket!==job.ticket || !Number.isSafeInteger(saved.words) || !Number.isSafeInteger(saved.characters)) throw new Error();
  process.stdout.write(JSON.stringify({ticket:job.ticket,words:saved.words,characters:saved.characters})+'\n');
} catch {
  console.error('The text check could not finish.');
  process.exitCode=1;
}
