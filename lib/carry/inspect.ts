import { fork } from 'node:child_process';
import { createHash } from 'node:crypto';
import { resolve } from 'node:path';
import { CarryError } from './problem.ts';
import { fileKind, maxFileBytes, type SourceDetails, type SourceImport } from './sources.ts';

export type Extracted={details:SourceDetails;thumbnail?:Buffer};
export type Prepared=Extracted&{name:string;input:Buffer;mime:string;digest:string;importPath?:string};
const failures:Record<string,string>={
  corrupt:'This file is damaged or does not match its type. Choose a readable original.',
  encoding:'This text could not be read. Select its encoding or save a UTF-8 copy.',
  csv:'Use a CSV with one header row, named columns and the same number of values on each row.',
  table_limit:'Choose a smaller CSV. The limit is 2,500 rows, 80 columns, 70,000 cells and 400,000 characters.',
  pages:'Use a PDF with up to 200 pages and 400,000 characters of embedded text.',
  password:'Choose a PDF you can open without a password.',
  index_limit:'This index is too large. Split the document into smaller files.',
};
function issue(code:string) {
  return new CarryError(422,code,failures[code]??failures.corrupt);
}
export function validateFileSize(size:number) {
  if(size>maxFileBytes) throw new CarryError(413,'file_size','Choose a file up to 8 MB. Saved sources are unchanged.');
  if(!size) throw new CarryError(400,'empty_file','This file is empty. Try a different copy.');
}
let inflight=0;
const maximum=2;

export async function inspectFile(name:string,input:Buffer,charset:SourceImport['charset']='auto'):Promise<Prepared> {
  const mime=fileKind(name);
  if(!mime||!name.includes('.')||name.length>240||/[/\\\x00-\x1f\x7f]/.test(name))
    throw new CarryError(400,'unsupported_file','Choose a supported text, Markdown, PDF, CSV, photo or audio file.');
  validateFileSize(input.length);
  if(inflight>=maximum) throw new CarryError(429,'file_busy','Other files are being inspected. Wait a moment and retry.');
  inflight++;
  const interrupted=()=>new CarryError(503,'inspection','Inspection was interrupted. No file was replaced. Retry the same file.');
  try {
    const result=await new Promise<Extracted>((ok,fail)=>{
      // Bound parser time and memory without tying up the sync transaction.
      // The child never inherits WorkOS, Fly or local database settings.
      const child=fork(resolve(/* turbopackIgnore: true */ 'scripts/inspect-file.mjs'),[],{
        stdio:['ignore','ignore','ignore','ipc'],serialization:'advanced',execArgv:['--max-old-space-size=192'],
        env:{NODE_ENV:'production',TZ:'UTC',PATH:process.env.PATH},
      });
      const timer=setTimeout(()=>{child.kill('SIGKILL');fail(interrupted());},20000);
      child.once('error',()=>{clearTimeout(timer);fail(interrupted());});
      child.once('exit',()=>{clearTimeout(timer);fail(interrupted());});
      child.once('message',(value:Extracted&{error?:string})=>{
        clearTimeout(timer);
        if(value.error) fail(issue(value.error));
        else if(!value.details?.locations) fail(interrupted());
        else ok(value);
      });
      child.send({name,input,charset,mime},error=>{if(error) {child.kill();fail(interrupted());}});
    });
    return {...result,name,input,mime,digest:createHash('sha256').update(input).digest('hex')};
  } finally {inflight--;}
}

export function decodeOriginal(data:string) {
  const input=Buffer.from(data,'base64');
  validateFileSize(input.length);
  if(input.toString('base64')!==data) throw new CarryError(400,'interrupted','File transfer was incomplete. Select the original and try again.');
  return input;
}
