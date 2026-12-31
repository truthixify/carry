import { readFile } from 'node:fs/promises';
import { create } from 'fontkit';
import wawoff2 from 'wawoff2';

// Subset only glyphs actually printed. Decode each bundled WOFF2 to sfnt
// first, so composite glyphs retain their accented components in the PDF.
export async function typography(doc,sample,report) {
  const faces=new Map();
  async function font(id,family,block,weight='400',style='normal') {
    const folder=family==='source-serif-4'?'@fontsource-variable':'@fontsource';
    const name=[family,block,weight,style].join('-')+'.woff2';
    const raw=await readFile(['node_modules',folder,family,'files',name].join('/'));
    const bytes=Buffer.from(await wawoff2.decompress(raw));
    const glyphs=create(bytes);
    faces.set(id,glyphs);
    doc.registerFont(id,bytes);
  }
  await font('body','noto-sans','latin');
  await font('strong','noto-sans','latin','700');
  await font('slant','noto-sans','latin','400','italic');
  await font('title','source-serif-4','latin','wght');
  const candidates=[
    ['latin-ext','noto-sans',/[^\u0000-\u00ff]/u],
    ['vietnamese','noto-sans',/[\u1e00-\u1eff]/u],
    ['greek','noto-sans',/\p{Script=Greek}/u],['greek-ext','noto-sans',/[\u1f00-\u1fff]/u],
    ['cyrillic','noto-sans',/\p{Script=Cyrillic}/u],['cyrillic-ext','noto-sans',/\p{Script=Cyrillic}/u],
    ['devanagari','noto-sans',/\p{Script=Devanagari}/u],
    ['arabic','noto-sans-arabic',/\p{Script=Arabic}/u],
    ['hebrew','noto-sans-hebrew',/\p{Script=Hebrew}/u],
    ['japanese','noto-sans-jp',/[\p{Script=Han}\p{Script=Katakana}\p{Script=Hiragana}\u3000-\u303f]/u],
    ['extra','noto-sans',/[^\u0000-\u00ff]/u],
    ['math','noto-sans-math',/[\p{Math}\u2000-\u2bff]/u],
    ['emoji','noto-emoji',/\p{Extended_Pictographic}/u],
  ];
  const sampleText=sample.normalize('NFC');
  for(const [id,family,match] of candidates) if(match.test(sampleText)) await font(id,family,id);
  const cache=new Map(),unsupported=new Set();
  function select(char,style) {
    const key=style+char;
    if(cache.has(key)) return cache.get(key);
    const point=char.codePointAt(0);
    for(const id of [style,...faces.keys()]) {
      if(faces.get(id)?.hasGlyphForCodePoint(point)) {
        cache.set(key,id);
        return id;
      }
    }
    unsupported.add('U+'+point.toString(16).toUpperCase().padStart(4,'0'));
    cache.set(key,null);
    return null;
  }
  function summary() {
    if(!unsupported.size) return;
    const first=[...unsupported].slice(0,12).join(', ');
    report.warnings.push(unsupported.size+' unsupported character(s) are shown by Unicode number. Check '+first+
      (unsupported.size>12?' and others.':'.'));
  }
  // The Arabic font can split a dotted letter into a glyph and a dot with
  // no Unicode mapping. Use its complete letter forms for searchable text.
  const shaping=id=>id==='arabic'?{features:{ccmp:false}}:{};
  function width(text,style,size) {
    return doc.font(style,size).widthOfString(text,shaping(style));
  }
  function wrap(value,max,size,style='body',marks=[]) {
    const runs=[];
    const original=String(value);
    const stops=[...new Set([0,original.length,...marks.flatMap(m=>[m.start,m.end])])].sort((a,b)=>a-b);
    for(let i=1;i<stops.length;i++) {
      const start=stops[i-1];
      const tags=marks.filter(m=>m.start<=start&&m.end>start).map(m=>m.style);
      const name=tags.includes('bold')?'strong':tags.includes('italic')?'slant':style;
      const text=original.slice(start,stops[i]).normalize('NFC').replace(/\r\n?/g,'\n').replace(/\t/g,'    ')
        .replace(/[\x00-\x09\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069\ufe0f]/gu,'');
      let run;
      for(const char of text) {
        const id=char==='\n'?name:select(char,name);
        if(!run||run.id!==(id??'body')) {
          run={id:id??'body',text:'',tags,rtl:id==='arabic'||id==='hebrew'};
          runs.push(run);
        }
        run.text+=id?char:'[U+'+char.codePointAt(0).toString(16).toUpperCase().padStart(4,'0')+']';
      }
    }
    const lines=[];
    let segments=[],used=0;
    function flush() {
      const last=segments.at(-1);
      if(last) last.text=last.text.trimEnd();
      const rtl=segments[0]?.rtl;
      if(rtl) segments.reverse();
      for(const s of segments) s.width=width(s.text,s.id,size);
      lines.push({segments,rtl,width:segments.reduce((w,s)=>w+s.width,0)});
      segments=[];
      used=0;
    }
    for(const run of runs) {
      let current;
      function add(word) {
        const w=width(word,run.id,size);
        if(used+w>max&&used) {flush();current=undefined;}
        if(!used&&!word.trim()) return;
        if(w>max&&word.length>1) {
          for(const c of word) {
            if(c.length===word.length) break;
            add(c);
          }
          if([...word].length>1) return;
        }
        if(!current) {
          current={...run,text:''};
          segments.push(current);
        }
        current.text+=word;
        used+=w;
      }
      for(const term of run.text.matchAll(/\n|[^\S\n]+|[^\s]+/gu)) {
        if(term[0]==='\n') {flush();current=undefined;}
        else add(term[0]);
      }
    }
    flush();
    return lines;
  }
  function draw(line,x,y,size,ink,max,align) {
    const place=align??(line.rtl?'right':'left');
    if(place==='right') x+=Math.max(0,max-line.width);
    if(place==='center') x+=Math.max(0,(max-line.width)/2);
    for(const s of line.segments) {
      if(!s.text) continue;
      if(s.tags.includes('highlight')||s.tags.includes('code'))
        doc.rect(x,y,s.width,size*1.34).fill(s.tags.includes('highlight')?'#faedb1':'#eef1ef');
      doc.font(s.id,size).fillColor(ink).text(s.text,x,y+size,
        {...shaping(s.id),lineBreak:false,baseline:'alphabetic',underline:s.tags.includes('underline')});
      x+=s.width;
    }
  }
  function label(value,x,y,max,size,style,color,align) {
    const lines=wrap(value,max,size,style);
    if(lines.length===1) return draw(lines[0],x,y,size,color,max,align);
    // Running headers may be abbreviated. The full title is printed in flow.
    const shortened=lines[0].segments.map(s=>s.text).join('');
    const first=wrap(shortened,max-size*1.5,size,style)[0];
    const text=first.segments.map(s=>s.text).join('')+'…';
    draw(wrap(text,max,size,style)[0],x,y,size,color,max,align);
  }
  return {wrap,draw,label,summary};
}
