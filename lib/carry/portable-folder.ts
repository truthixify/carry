import { randomUUID as id } from 'node:crypto';
import { posix } from 'node:path';
import { fromMarkdown } from 'mdast-util-from-markdown';
import { gfmTableFromMarkdown } from 'mdast-util-gfm-table';
import { gfmTable } from 'micromark-extension-gfm-table';
import type { Nodes,RootContent } from 'mdast';
import type { Block } from './contract.ts';
import { isText,safeLink,validateDocument } from './document.ts';
import { emptyOrganization } from './projects.ts';
import { fileBlock } from './sources.ts';
import { invalid,type Archive } from './archive.ts';
import { paragraph,prepareOriginal,reference,type Bundle,type Original } from './portable-model.ts';
import { omit,warning,packageItems,transferTitle,type Report } from './transfer.ts';

function text(node:Nodes):string {
  if('value' in node) return node.value;
  if('children' in node) return node.children.map(text).join(node.type==='listItem'?'\n':'');
  return 'alt' in node ? node.alt??'':'';
}
function relative(path:string,href:string) {
  try {
    const value=decodeURIComponent(href.split(/[?#]/,1)[0]);
    if(value.startsWith('/')||value.includes(':')||value.includes('\\')) return;
    const target=posix.normalize(posix.join(posix.dirname(path),value)).normalize('NFC');
    if(!target.startsWith('../')) return target;
  } catch { /* keep the label, and identify the unresolved reference */ }
}
function rowsToBlocks(rows:string[][],path:string,report:Report):Block[] {
  if(!rows.length||!rows[0].length||rows[0].length>16||rows.some(r=>r.length!==rows[0].length||r.some(x=>x.length>8000))) {
    warning(report,path+' has a table with unsupported dimensions. Open the original for those cells.');
    return [];
  }
  const tables:Block[]=[];
  for(let index=1;index<rows.length||index===1;index+=199)
    tables.push({kind:'table',id:id(),rows:[rows[0],...rows.slice(index,index+199)]});
  if(tables.length>1) warning(report,path+' was split into editable tables with repeated column names.');
  return tables;
}
function chunks(value:string) {
  const out:Block[]=[];
  while(value.length) {
    const end=value.length<=90000?value.length:/[\udc00-\udfff]/.test(value[90000])?89999:90000;
    out.push(paragraph(value.slice(0,end)));
    value=value.slice(end);
  }
  return out;
}
function markdown(path:string,input:string,docs:Map<string,string>,assets:Map<string,Original>,report:Report) {
  const tree=fromMarkdown(input,{extensions:[gfmTable()],mdastExtensions:[gfmTableFromMarkdown()]});
  const blocks:Block[]=[];
  const types=new Set<string>();
  const refs=new Map(tree.children.flatMap(node=>node.type==='definition'?[[node.identifier,node.url] as const]:[]));
  function link(href:string,label:string) {
    const url=safeLink(href);
    if(url&&url.length<=2048) {
      blocks.push({kind:'link',id:id(),url,text:(label||url).slice(0,16000)});
      return;
    }
    const to=relative(path,href);
    const target=to&&docs.get(to);
    const file=to&&assets.get(to);
    if(target) blocks.push({kind:'link',id:id(),target,text:(label||to).slice(0,16000)});
    else if(file) blocks.push(fileBlock(reference(file),id()));
    else {
      const plain=(label||'Unresolved reference').slice(0,240);
      blocks.push(paragraph('Unresolved reference · '+plain));
      warning(report,path+' has an unresolved link for “'+plain+'”. The original retains the destination.');
      omit(report,'Unresolved destinations');
    }
  }
  function visit(node:Nodes) {
    if(node.type==='link'||node.type==='image') link(node.url,text(node));
    else if(node.type==='linkReference'||node.type==='imageReference') link(refs.get(node.identifier)??'',text(node));
    else if('children' in node) node.children.forEach(visit);
  }
  function block(node:RootContent) {
    const body=text(node);
    switch(node.type) {
      case 'heading':blocks.push(paragraph(body,node.depth===1?'heading':'subheading'));break;
      case 'paragraph':{
        const content=body.trim();
        if(content&&!(node.children.length===1&&['image','imageReference','link','linkReference'].includes(node.children[0].type))) {
          const group=chunks(body);
          if(group.length===1) {
            const marks=[];
            let cursor=0;
            for(const child of node.children) {
              const length=text(child).length;
              const style=child.type==='strong'?'bold':child.type==='emphasis'?'italic':child.type==='inlineCode'?'code':undefined;
              if(style&&length&&marks.length<200) marks.push({id:id(),style,start:cursor,end:cursor+length});
              cursor+=length;
            }
            if(marks.length) group[0].marks=marks;
          }
          blocks.push(...group);
        }
        break;
      }
      case 'list':{
        const items=node.children.map(text);
        if(items.some(x=>x.length>16000)) {types.add('long list items');blocks.push(...chunks(items.join('\n')));}
        else for(let i=0;i<items.length;i+=300)
          blocks.push({id:id(),kind:'list',ordered:!!node.ordered,items:items.slice(i,i+300)});
        if(node.children.some(c=>c.children.some(n=>n.type==='list'))) types.add('nested list formatting');
        break;
      }
      case 'blockquote':blocks.push(...chunks(body).map(b=>({...b,style:'quote'})));break;
      case 'table':blocks.push(...rowsToBlocks(node.children.map(r=>r.children.map(text)),path,report));break;
      case 'definition':return;
      case 'html':{
        const match=/^<!--\s*(comment|question)\s*:\s*([\s\S]+?)\s*-->$/i.exec(body);
        const base=blocks.findLast(b=>isText(b)&&!!b.text.trim());
        if(match&&match[2].trim()&&match[2].length<=16000&&base&&isText(base)&&base.text.length<=16000) {
          blocks.push({kind:'annotation',style:match[1].toLowerCase(),id:id(),text:match[2].trim(),block:base.id,
            revision:1,start:0,end:base.text.length,excerpt:base.text,unverified:true});
        } else types.add('HTML or unanchored comments');
        return;
      }
      default:
        types.add(node.type);
        if(body) blocks.push(...chunks(body));
    }
    visit(node);
  }
  for(const child of tree.children) block(child);
  if(types.size) warning(report,path+' contains '+[...types].join(', ')+'. Open the original for exact formatting.');
  return blocks;
}

export async function readFolder(files:Archive,title:string,report:Report,check:()=>void) {
  if(files.size>packageItems) invalid('Choose up to 200 files or import smaller folders separately.');
  const bundle:Bundle={title,organization:emptyOrganization(),notes:[],originals:[]};
  const org=bundle.organization;
  const assets=new Map<string,Original>(),docs=new Map<string,string>();
  for(const [path,data] of files) {
    check();
    const value=await prepareOriginal(path,data,report);
    const original={file:id(),revision:'1',capturedAt:Date.now(),value};
    assets.set(path,original);
    bundle.originals.push(original);
    if(['text','markdown','csv'].includes(value.details.kind)) docs.set(path,id());
  }
  const folders=new Map<string,string>();
  for(const [path,asset] of assets) {
    check();
    const note=docs.get(path);
    const {name,details,importPath}=asset.value;
    if(!note) {
      report.entries.push({path,result:details.kind==='binary'?'Original only · unsupported file':'Source · '+details.kind});
      continue;
    }
    const folder=posix.dirname(path);
    const label=transferTitle(name);
    if(folder!=='.') {
      if(!folders.has(folder)) {
        const name=folder.replaceAll('/',' › ');
        let display=name.slice(0,100).toWellFormed();
        for(let n=2;org.folders.some(f=>f.title===display);n++) display=name.slice(0,90).toWellFormed()+' ('+n+')';
        const f={title:display,id:id()};
        folders.set(folder,f.id);
        org.folders.push(f);
        if(display!==name) warning(report,'The original path '+folder+' is shown as '+display+'.');
      }
      org.items[note]={folder:folders.get(folder),pinned:false,tags:[],private:false};
    }
    let blocks:Block[]=[];
    const content=details.locations.map(l=>l.text).join('\n');
    if(details.searchable.startsWith('First ')) warning(report,path+' exceeds the editable text limit. The original contains additional lines.');
    if(details.kind==='csv') blocks=rowsToBlocks([details.headers!,...details.rows!],path,report);
    else if(details.kind==='markdown') blocks=markdown(path,content,docs,assets,report);
    else blocks=chunks(content);
    if(!blocks.some(isText)) blocks.unshift(paragraph(''));
    blocks.push(fileBlock(reference(asset),id()));
    if(blocks.length>500||JSON.stringify(blocks).length>2_000_000) {
      warning(report,path+' exceeds the editable note limit. Open the original to see all content.');
      blocks=[paragraph(label,'heading'),fileBlock(reference(asset),id())];
    }
    validateDocument(blocks);
    bundle.notes.push({id:note,versions:[{revision:1,title:label,blocks}]});
    report.entries.push({path:importPath??path,result:'Note · '+(folder==='.'?'':folders.get(folder)?org.folders.find(f=>f.id===folders.get(folder))!.title+' / ':'')+label});
  }
  return bundle;
}
