import { posix } from 'node:path';
import { z } from 'zod';
import { isText,isAnnotation,type Table } from './document.ts';
import { block,type InkPage } from './contract.ts';
import { linkedFile } from './sources.ts';
import { sheet } from './paper.ts';
import { portableOrganization } from './projects.ts';
import { cleanName,pack,safePath,sha,type Archive } from './archive.ts';
import { ref,type Bundle,type Version } from './portable-model.ts';
import { warning,type Report } from './transfer.ts';

const id=z.uuid();
const path=z.string().min(1).max(900).transform(safePath);
const digest=z.string().regex(/^[a-f0-9]{64}$/);
const stored=z.strictObject({path,digest});
const pages=sheet.omit({drawing:true,preview:true}).extend({drawing:stored,preview:stored});
const version=z.strictObject({
  title:z.string().max(200),revision:z.int().positive(),blocks:z.array(block).min(1).max(500),
  pages:z.array(pages).max(100).optional(),markdown:stored,tables:z.array(stored).max(500),
});
const original=stored.extend({file:id,revision:z.string().regex(/^\d{1,30}$/),name:z.string().min(1).max(240).regex(/^[^/\\\x00-\x1f\x7f]+$/),
  capturedAt:z.int().nonnegative(),binary:z.boolean(),importPath:path.optional()});
export const packageSchema=z.strictObject({
  format:z.literal('carry-editable'),version:z.literal(1),title:z.string().min(1).max(200),
  organization:portableOrganization,
  notes:z.array(z.strictObject({id,versions:z.array(version).min(1).max(250)})).max(200),
  originals:z.array(original).max(400),report:stored,
});
export type Manifest=z.infer<typeof packageSchema>;
function csv(rows:string[][],report:Report) {
  const cell=(value:string)=>{
    if(/^[\s\uFEFF]*[=+@-]/u.test(value)&&!/^[-+]?\d+(\.\d+)?$/.test(value)) {
      warning(report,'Spreadsheet formulas were written as literal text. The manifest keeps the original cell values.');
      value="'"+value;
    }
    return '"'+value.replaceAll('"','""')+'"';
  };
  return rows.map(row=>row.map(cell).join(',')).join('\r\n')+'\r\n';
}
const esc=(s:string)=>s.replace(/[\\`*_[\]<>#|~]/g,'\\$&');
function relative(from:string,to:string) {
  return posix.relative(posix.dirname(from),to).split('/').map(v=>encodeURIComponent(v).replaceAll('(','%28').replaceAll(')','%29')).join('/');
}
const pad=(n:number)=>String(n).padStart(3,'0');
export function editablePackage(bundle:Bundle,report:Report) {
  const archive:Archive=new Map();
  const store=(path:string,v:string|Buffer)=>{
    const data=typeof v==='string'?Buffer.from(v):v;
    const old=archive.get(path);
    if(old&&!old.equals(data)) throw Error('Two files have the same archive path.');
    archive.set(path,data);
    return {path,digest:sha(data)};
  };
  const folders=new Map(bundle.organization.folders.map((f,i)=>[f.id,pad(i+1)+' '+cleanName(f.title)]));
  const names=new Map(bundle.notes.map((n,i)=>{
    const folder=folders.get(bundle.organization.items[n.id]?.folder??'');
    const label=pad(i+1)+' '+cleanName(n.versions.at(-1)!.title,'Untitled note')+'.md';
    return [n.id,['Notes',folder,label].filter(Boolean).join('/')];
  }));
  const originals=bundle.originals.map((o,i)=>({
    ...store('Originals/'+pad(i+1)+'/'+cleanName(o.value.name),o.value.input),
    name:o.value.name,file:o.file,revision:o.revision,importPath:o.value.importPath,
    binary:o.value.details.kind==='binary',capturedAt:o.capturedAt,
  }));
  const paths=new Map(originals.map(f=>[ref(f.file,f.revision),f.path]));
  function image(page:InkPage) {
    const {drawing,preview,...meta}=page;
    const keep=(data:string,ext:string)=>{
      const b=Buffer.from(data,'base64');
      return store('Sheets/'+sha(b)+ext,b);
    };
    return {...meta,drawing:keep(drawing,'.drawing'),preview:keep(preview,'.png')};
  }
  function asText(n:Version,number:string,path:string) {
    const tables:z.infer<typeof stored>[]=[];
    const link=(name:string,to?:string)=>to?'['+esc(name)+']('+relative(path,to)+')':esc(name);
    const body=['# '+esc(n.title||'Untitled note')];
    for(const b of n.blocks) {
      if(isText(b)) {
        const prefix=b.style==='heading'?'## ':b.style==='subheading'?'### ':b.style==='quote'?'> ':'';
        body.push(prefix+esc(b.text).replaceAll('\n',b.style==='quote'?'\n> ':'  \n'));
      } else if(b.kind==='list'&&Array.isArray(b.items)) {
        body.push(b.items.map((x,i)=>(b.ordered?(i+1)+'. ':'- ')+esc(x)).join('\n'));
      } else if(b.kind==='table') {
        const rows=(b as Table).rows;
        const data=store('Tables/'+number+'-v'+n.revision+'-'+pad(tables.length+1)+'.csv',csv(rows,report));
        tables.push(data);
        const row=(r:string[])=>'| '+r.map(s=>esc(s).replaceAll('\n','<br>')).join(' | ')+' |';
        body.push([row(rows[0]),row(rows[0].map(()=>'---')),...rows.slice(1).map(row)].join('\n'));
        body.push(link('Table '+tables.length+' (CSV)',data.path));
      } else if(b.kind==='link') {
        const label=String(b.text??'Related note');
        body.push(b.target?link(label,names.get(String(b.target))):'['+esc(label)+'](<'+String(b.url).replaceAll('>','%3E')+'>)');
      } else if(isAnnotation(b)) {
        const source=b.evidence?paths.get(ref(b.evidence.file,b.evidence.revision)):undefined;
        body.push('> '+b.style+' · '+esc(b.text)+' — “'+esc(b.excerpt)+'”'+(source?' · '+link('Source',source):''));
      } else if(linkedFile(b)) {
        const destination=paths.get(ref(b.file,b.revision));
        body.push((b.mime.startsWith('image/')&&destination?'!':'')+link(b.name,destination));
      } else if(b.kind==='tag') body.push('Tag · '+esc(String(b.text)));
      else if(b.kind==='sticker') body.push('Sheet text · '+esc(String(b.text)));
      else if(b.kind==='transcript'&&Array.isArray(b.segments))
        body.push('## Transcript\n\n'+b.segments.map(s=>esc(s.correction??s.text)).join('\n\n'));
    }
    const pages=n.pages?.map(image);
    for(const [i,p] of (pages??[]).entries()) body.push('!'+link(p.label||'Sheet '+(i+1),p.preview.path));
    return {...n,pages,markdown:store(path,body.join('\n\n')+'\n'),tables};
  }
  const notes=bundle.notes.map(({id,versions},i)=>({id,versions:versions.map((n,k)=>
    asText(n,pad(i+1),k===versions.length-1?names.get(id)!:'History/'+pad(i+1)+'/v'+n.revision+'.md'))}));
  const manifest=packageSchema.parse({format:'carry-editable',version:1,title:bundle.title,organization:bundle.organization,notes,originals,
    report:store('report.json',JSON.stringify(report,null,2))});
  store('manifest.json',JSON.stringify(manifest,null,2));
  store('README.txt',[
    'Carry · Editable project',
    'Read and edit the Markdown in Notes. Open Tables in a spreadsheet. Originals contains selected attachments.',
    'For exact recovery in Carry, keep an unchanged ZIP. The manifest preserves formatting, stable references and selected versions.',
    'To bring back edits made elsewhere, import the edited Markdown and CSV as a separate folder. Review unresolved links.',
    'Sheets includes Apple drawing data and a PNG for each saved page. History is present only when requested.',
    'See report.json for omissions. Sign-ins, accounts, permissions, pending actions, timers and alarms are never activated.',
  ].join('\n')+'\n');
  return pack(archive);
}
