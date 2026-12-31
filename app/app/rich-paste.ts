import type { Block } from '../../lib/carry/contract';
import { isText, safeLink, type Mark } from '../../lib/carry/document';

const styles:Record<string,Mark['style']>={STRONG:'bold',B:'bold',EM:'italic',I:'italic',CODE:'code',MARK:'highlight',U:'underline'};
const id=()=>crypto.randomUUID();

// The template stays detached. Only plain strings, safe URLs and explicit
// formatting enter the document. Never append clipboard nodes to the page.
export function pastedBlocks(html:string) {
  if(!html||html.length>1_000_000) return [];
  const template=document.createElement('template');
  template.innerHTML=html;
  const output:Block[]=[];
  function inline(element:Node,style='paragraph') {
    const marks:Mark[]=[];
    const links:Block[]=[];
    let text='';
    function collect(node:Node,depth:number) {
      if(depth>40) return;
      if(node.nodeType===Node.TEXT_NODE) {text+=node.nodeValue;return;}
      if(node instanceof Element&&['SCRIPT','STYLE','OBJECT','IFRAME','SVG','NOSCRIPT','TEMPLATE'].includes(node.tagName)) return;
      if(node instanceof HTMLBRElement) {text+='\n';return;}
      const start=text.length;
      for(const child of node.childNodes) collect(child,depth+1);
      if(start===text.length||!(node instanceof Element)) return;
      const style=styles[node.tagName];
      if(style) marks.push({id:id(),start,end:text.length,style});
      if(node.tagName==='A') {
        const url=safeLink(node.getAttribute('href'));
        if(url) links.push({id:id(),kind:'link',text:text.slice(start),url});
      }
    }
    collect(element,0);
    if(text.trim()) output.push({id:id(),kind:'text',text,style,...marks.length?{marks}:{}},...links);
  }
  function convert(root:Node,depth=0) {
    if(depth>40) return;
    let span:Node[]=[];
    function flush() {
      if(!span.length) return;
      const fragment=document.createDocumentFragment();
      fragment.append(...span);
      inline(fragment);span=[];
    }
    for(const node of Array.from(root.childNodes)) {
      const tag=node instanceof Element?node.tagName:'';
      if(['SCRIPT','STYLE','META','LINK','NOSCRIPT','OBJECT','SVG','IFRAME','TEMPLATE'].includes(tag)) continue;
      if(node instanceof HTMLTableElement) {
        flush();
        const rows=Array.from(node.rows,row=>Array.from(row.cells,c=>c.textContent??''));
        const width=Math.max(0,...rows.map(r=>r.length));
        if(width) output.push({id:id(),kind:'table',rows:rows.map(row=>[...row,...Array(width-row.length).fill('')])});
      } else if(node instanceof Element&&(tag==='UL'||tag==='OL')) {
        flush();
        const items=Array.from(node.children).filter(c=>c.tagName==='LI').map(c=>c.textContent??'');
        if(items.length) output.push({id:id(),kind:'list',ordered:tag==='OL',items});
      } else if(['P','H1','H2','H3','H4','H5','H6','BLOCKQUOTE','PRE'].includes(tag)) {
        flush();
        inline(node,tag==='H1'?'heading':/^H/.test(tag)?'subheading':tag==='BLOCKQUOTE'?'quote':'paragraph');
      } else if(node instanceof Element&&node.querySelector('p,h1,h2,h3,h4,table,ol,ul,div,blockquote')) {
        flush();convert(node,depth+1);
      } else if(tag==='DIV') {flush();inline(node);}
      else span.push(node);
    }
    flush();
  }
  convert(template.content);
  return output.length>1||output.some(b=>!isText(b)||b.style!=='paragraph'||b.marks?.length)?output:[];
}
