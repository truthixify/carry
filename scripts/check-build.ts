import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';

const root=process.cwd();
const files=readdirSync('.next/server',{recursive:true,encoding:'utf8'})
  .filter(name=>name.endsWith('.nft.json'));
if (!files.length) throw new Error('Missing server build traces.');
for (const name of [...files.map(file=>join('.next/server',file)),'.next/next-server.js.nft.json']) {
  const trace: {files:string[]}=JSON.parse(readFileSync(name,'utf8'));
  for(const file of trace.files) {
    const path=relative(root,resolve(dirname(name),file)).replaceAll('\\','/');
    if(/^(?:AGENTS\.md|\.env[^/]*|\.carry|tmp|research|\.git|apple)(?:\/|$)/.test(path)
      || /\.(?:sqlite(?:-shm|-wal)?|keystore|jks|mobileprovision|p12)$/.test(path))
      throw new Error('Private or device-only content in '+name+'. Correct the build trace before distributing.');
  }
}
console.log('Checked '+(files.length+1)+' server traces for local data and signing files.');
