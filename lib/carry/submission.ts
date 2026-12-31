import { fork } from 'node:child_process';
import { resolve } from 'node:path';
import { isAnnotation } from './document.ts';
import { readPosition } from './evidence.ts';
import { ref,type Bundle } from './portable-model.ts';
import type { Report } from './transfer.ts';
import { CarryError } from './problem.ts';

type PrintResult={data?:Buffer;report?:Report;error?:'large'|'figure'|'fonts'};
// Run image decoders, font shaping and PDF layout outside the request process.
// The printer receives only the selected snapshot and has no account settings.
export async function submission(bundle:Bundle,report:Report,check:()=>void) {
  check();
  const error=()=>new CarryError(503,'render','The PDF could not be prepared. Retry the document or export a smaller selection.');
  return new Promise<Buffer>((ok,fail)=>{
    const child=fork(resolve(/* turbopackIgnore: true */ 'scripts/print-document.mjs'),[],{
      stdio:['ignore','ignore','ignore','ipc'],serialization:'advanced',execArgv:['--max-old-space-size=320'],
      env:{NODE_ENV:'production',TZ:'UTC',PATH:process.env.PATH},
    });
    const deadline=setTimeout(()=>stop(error()),60000);
    const active=setInterval(()=>{
      try {check();} catch(e){stop(e);}
    },500);
    let ended=false;
    function stop(e?:unknown) {
      if(ended) return;
      ended=true;
      clearInterval(active);
      clearTimeout(deadline);
      if(e) {child.kill('SIGKILL');fail(e);}
    }
    child.once('error',()=>stop(error()));
    child.once('exit',()=>stop(error()));
    child.once('message',(value:PrintResult)=>{
      if(value.error==='large') return stop(new CarryError(413,'render_size','The submission is too long. Export one note or a shorter selection.'));
      if(value.error==='figure') return stop(new CarryError(422,'render_image','An image or drawing is unreadable. Repair it or export a different note.'));
      if(!value.data?.length||!value.report) return stop(error());
      if(ended) return;
      stop();
      Object.assign(report,value.report);
      ok(value.data);
    });
    const sources=new Map(bundle.originals.map(o=>[ref(o.file,o.revision),o.value]));
    const references=new Map<string,string>();
    for(const n of bundle.notes) for(const b of n.versions.at(-1)!.blocks) {
      if(!isAnnotation(b)||!b.evidence) continue;
      const {file,revision,position}=b.evidence;
      const f=sources.get(ref(file,revision));
      if(!f) continue;
      const r=readPosition(f.details,position);
      references.set(n.id+'/'+b.id,f.name+' · v'+revision+' · '+(r.found?r.reading.where:'Passage unavailable'));
    }
    const images=new Map([...sources].filter(([,v])=>v.details.kind==='photo').map(([key,v])=>[key,v.input]));
    child.send({title:bundle.title,notes:bundle.notes.map(n=>({id:n.id,...n.versions.at(-1)!})),images,references,report},
      e=>{if(e) stop(error());});
  });
}
