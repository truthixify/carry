import {createHash} from 'node:crypto';
import {mkdirSync, readFileSync, writeFileSync, existsSync, lstatSync} from 'node:fs';
import {dirname,join,resolve} from 'node:path';

import {sources} from './service-inputs.ts';

const output = process.argv[2];
if (!output || existsSync(output)) throw new Error('Supply a new, empty destination directory.');
const digest=createHash('sha256');
for(const path of sources) {
  if(!lstatSync(path).isFile()) throw new Error('Only regular files are allowed.');
  const bytes=readFileSync(path);
  digest.update(path).update('\0').update(String(bytes.length)).update('\0').update(bytes);
  const target=join(resolve(output),path);
  mkdirSync(dirname(target),{recursive:true,mode:0o700});
  writeFileSync(target,bytes,{flag:'wx',mode:0o600});
}
const manifest={
  version:JSON.parse(readFileSync('package.json','utf8')).version,
  schema:1,sha256:digest.digest('hex'),sources,
};
writeFileSync(join(output,'service-manifest.json'),JSON.stringify(manifest,null,2)+'\n',{flag:'wx',mode:0o600});
console.log('Account service '+manifest.version+' · '+sources.length+' inputs · '+manifest.sha256);
