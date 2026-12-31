import { readdir,readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';

export const dynamic='force-dynamic';
const digest=(content:Buffer)=>createHash('sha256').update(content).digest('hex');
let prepared:Promise<Response>|undefined;
async function manifest() {
  // Only immutable, publicly served browser assets. No server traces, source maps,
  // private routes, page parameters, cookies or session responses.
  const root=resolve(/* turbopackIgnore: true */ '.next/static');
  const paths=(await readdir(root,{recursive:true})).filter(path=>
    /^(chunks|media)\/[a-zA-Z0-9._/-]+\.(?:m?js|css|woff2?)$/.test(path)&&!path.includes('..')).sort();
  if(!paths.length) throw Error();
  const files=await Promise.all(paths.map(async path=>{
    const data=await readFile(resolve(root,path));
    return {url:'/_next/static/'+path,bytes:data.length,sha:digest(data)};
  }));
  const voice=await readFile(resolve(/* turbopackIgnore: true */ 'public/voice-input.js'));
  files.push({url:'/voice-input.js',bytes:voice.length,sha:digest(voice)});
  return Response.json({v:1,build:digest(Buffer.from(JSON.stringify(files))),files},{headers:{'Cache-Control':'no-store'}});
}
export async function GET() {
  try {prepared??=manifest();return (await prepared).clone();}
  catch {prepared=undefined;return Response.json({message:'Build the web app to prepare it offline.'},{status:503});}
}
