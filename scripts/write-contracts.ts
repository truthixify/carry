import { writeFileSync, readFileSync } from 'node:fs';
import { z } from 'zod';
import { note, request } from '../lib/carry/contract.ts';

for(const [name,schema] of Object.entries({request,note})) {
  const path='contracts/v1/'+name+'.schema.json';
  const encoded=JSON.stringify(z.toJSONSchema(schema,{io:'input',reused:'ref'}),null,2)+'\n';
  if(process.argv.includes('--write')) writeFileSync(path,encoded);
  else if(readFileSync(path,'utf8')!==encoded) throw new Error('Contract drift in '+path);
}
console.log('The v1 request and note schemas match the service validators.');
