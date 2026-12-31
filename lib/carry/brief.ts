// This module is also sent as fixed program text to a private worker. It
// deliberately has no imports, network requests, filesystem access or prompts.
export type Brief={lines:string[];outcome:string;minutes:number;today:string;partial:boolean};
export type Reading={
  part:number;start:number;end:number;deadline?:string;caution?:string;reason:string;
  steps:{minutes:number;instruction:string}[];
};

function calendar(year:string,month:number,day:number) {
  if(+year<1900||+year>2199||month<1||month>12||day<1||day>31) return;
  const result=year+'-'+String(month).padStart(2,'0')+'-'+String(day).padStart(2,'0');
  if(new Date(result+'T00:00:00Z').toISOString().slice(0,10)===result) return result;
}
function dates(line:string) {
  const month='jan feb mar apr may jun jul aug sep oct nov dec'.split(' ');
  const result:(string|undefined)[]=[];
  for(const m of line.matchAll(/\b(\d{4})-(\d{2})-(\d{2})\b/g)) result.push(calendar(m[1],+m[2],+m[3]));
  for(const m of line.matchAll(/\b(\d{1,2})(?:st|nd|rd|th)?[\s-]+([a-z]{3,9})\.?,?[\s-]+(\d{4})\b|\b([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})\b/gi)) {
    const name=(m[2]||m[4]).toLowerCase();
    if(!/^(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)$/.test(name)) continue;
    result.push(calendar(m[3]||m[6],month.indexOf(name.slice(0,3))+1,+(m[1]||m[5])));
  }
  if(/\d[\/.]\d{1,2}[\/.]\d|\b\d{1,2}-\d{1,2}-\d{2,4}\b|\b(?:tbd|provisional|tentative|pending|replaced|extended|example|cancelled|canceled|not|no longer|instead|or|until further notice)\b/i.test(line))
    result.push(undefined);
  return result;
}
export function readBrief(input:Brief):Reading {
  const {lines,outcome,minutes,today,partial}=input;
  const terms=new Set(outcome.toLowerCase().match(/[\p{Letter}\p{Number}]{4,}/gu)??[]);
  const candidates:{part:number;start:number;end:number;value?:string}[]=[];
  let best:{part:number;start:number;end:number;score:number}|undefined;
  for(const [part,text] of lines.entries()) {
    // PDF pages can contain several labelled dates. Evaluate each sentence
    // independently and keep UTF-16 offsets into the retained original text.
    for(const segment of text.matchAll(/[^\n!?;]+(?:[!?;]|$)?/gu)) {
      const line=segment[0].trim();
      if(!line) continue;
      const start=segment.index!+segment[0].indexOf(line);
      const score=(line.toLowerCase().match(/[\p{Letter}\p{Number}]{4,}/gu)??[])
        .reduce((n,w)=>n+(terms.has(w)?1:0),0)+(/^(?:#+\s*)?(?:goal|task|deliverable|objective|assignment|purpose|requirements?)\b/i.test(line)?2:0);
      const end=start+Math.min(line.length,220);
      if(!best||score>best.score) best={part,start,end,score};
      const label=/\b(?:deadlines?|due(?:\s+(?:by|date|on))?|(?:submit|hand in|return|deliver|send|upload)(?:\s+\S+){0,4}?\s+by|submission date|closing date)\b/i.exec(line);
      if(!label) continue;
      const hits=dates(line);
      const left=Math.max(0,label.index-85),right=Math.min(line.length,label.index+155);
      const value=hits.length===1&&hits[0]&&dates(line.slice(left,right))[0]===hits[0]?hits[0]:undefined;
      candidates.push({part,start:start+left,end:start+right,value});
    }
  }
  if(!best) throw Error('No readable text');
  const {part,start,end}=candidates[0]??best;
  const quote=lines[part];
  const safeStart=start>0&&/[\udc00-\udfff]/.test(quote[start])?start-1:start;
  const safeEnd=end<quote.length&&/[\udc00-\udfff]/.test(quote[end])?end+1:end;
  const distinct=new Set(candidates.map(candidate=>candidate.value));
  const potential=distinct.size===1?candidates[0].value:undefined;
  const caution=partial?'Only part of the brief is searchable. Check the complete original.':
    !candidates.length?'No labelled deadline found. Check the original with the author.':
    !potential?'The date is ambiguous, incomplete or conflicting. Confirm it with the author.':
    potential<today?'The date in the brief has passed. Confirm a new date before planning around it.':undefined;
  const review=Math.max(2,Math.round(minutes*0.2));
  const close=Math.max(2,Math.round(minutes*0.15));
  const subject=lines[best.part].slice(best.start,best.end).replace(/^[#* \t-]+/,'').trim().toWellFormed();
  return {
    part,start:safeStart,end:safeEnd,
    ...caution?{caution}:{deadline:potential},
    reason:caution?'Start with the selected brief and confirm the deadline separately.':
      'The selected brief names one deadline. Confirm the date and any time or zone in the original.',
    steps:[
      {minutes:review,instruction:'Read the requirement “'+subject+'” and decide what will count as done.'},
      {minutes:minutes-review-close,instruction:'Work on your goal “'+outcome+'”. Keep the brief open for reference.'},
      {minutes:close,instruction:caution?'Check the result against the brief and write down the date question.':
        'Compare your work with the requirement and note the next step before '+potential+'.'},
    ],
  };
}
