import {assistanceAllowed} from './assistant-policy.ts';
import type {Lesson,LessonProof} from './lecture.ts';

export const teachingVersion='source-step-2';
export type TeachingStep=Pick<Lesson,'concept'|'prerequisite'|'explanation'|'example'|'prompt'|'expected'|'check'>;
const words=(s:string)=>s.normalize('NFKC').toLowerCase().match(/[\p{L}\p{N}]+/gu)??[];
const common=new Set('a an and as at be by do does did for from get how i in is it me of on or the that this to what when where which why with you'.split(' '));
const meaningful=(s:string)=>[...new Set(words(s).filter(w=>w.length>1&&!common.has(w)))];
function overlap(question:string,text:string){
  const terms=new Set(meaningful(text));
  return meaningful(question).filter(w=>terms.has(w)).length;
}
function calculation(concept:string,prerequisite:string,explanation:string,example:string,prompt:string,result:number):TeachingStep {
  return {concept,prerequisite,explanation,example,prompt,expected:String(result),check:'numeric'};
}
// Worked examples use fresh, explicitly illustrative numbers. A rule must
// actually occur in the selected material before it can be taught.
export function mathStep(s:string,edition:number):TeachingStep|undefined {
  const k=1+((edition-1)%11);
  if(/\b(arithmetic mean|mean|average)\b/i.test(s)&&/\b(sum|add|total)\b/i.test(s)&&/(divid|\/|over the (count|number))/i.test(s)){
    return calculation('Arithmetic mean','Add the values, then count how many there are. Include a zero in the count.',
      'The sum is the amount to share equally. Divide by the number of values to find one equal share.',
      'For 2, 5 and 8 the sum is 15. Three equal shares give 15 ÷ 3 = 5.',
      'Find the mean of '+[k,k+3,k+6].join(', ')+'.',k+3);
  }
  if(/\b(percent(?:age)?|%)\b/i.test(s)&&/100|hundred/i.test(s)&&/(part|whole|ratio|divid|\/)/i.test(s)){
    return calculation('Percentage','Identify the part and its whole. The whole must be nonzero.',
      'Dividing the part by the whole gives a proportion. Multiplying by 100 expresses that same share per hundred.',
      '6 of 24 gives 6 ÷ 24 = 0.25, then 0.25 × 100 = 25%.',
      'What percentage is '+(k+1)+' of 20? Give the number before the percent sign.',(k+1)*5);
  }
  if(/\b(slope|gradient)\b/i.test(s)&&/(rise|change in y|Δy)/i.test(s)&&/(run|change in x|Δx)/i.test(s)) {
    return calculation('Slope','Read the horizontal and vertical changes in the same direction.',
      'Divide vertical change by nonzero horizontal change. The quotient is the vertical change for one horizontal unit.',
      'For a rise of 6 over a run of 3, the slope is 6 ÷ 3 = 2.',
      'The rise is '+(k*4)+' and the run is 4. What is the slope?',k);
  }
  if(/\b(speed|rate)\b/i.test(s)&&/\bdistance\b/i.test(s)&&/\btime\b/i.test(s)&&/(divid|\/|per)/i.test(s)){
    return calculation('Average speed','Use consistent distance and time units. The elapsed time must be positive.',
      'Divide total distance by total elapsed time. That yields the distance covered per unit of time.',
      'A 24 km ride in 3 hours has an average speed of 24 ÷ 3 = 8 km/h.',
      'A cyclist travels '+(3*(k+2))+' km in 3 hours. Give the average speed in km/h.',k+2);
  }
}
function definition(s:string,question:string):TeachingStep|undefined {
  const split=s.split(/(?<=[.?!])\s+|\n+/u).map(v=>v.trim()).filter(Boolean);
  const options=split.map(line=>line.match(/^([\p{L}][\p{L}\p{N}()'’, \-]{1,62}?)\s+(is defined as|refers to|means|is|are)\s+(.{5,320})$/iu))
    .filter((m):m is RegExpMatchArray=>!!m&&!m[3].endsWith('?')&&meaningful(m[1]).length>0)
    .sort((a,b)=>overlap(question,b[0])-overlap(question,a[0]));
  if(!options.length)return;
  const [line,term,verb,meaning]=options[0];
  if(!line||/^\s*(it|this|that|there|they|you|we)\b/i.test(term))return;
  const description=meaning.replace(/[.!]$/,'');
  return {concept:term,check:'words',prerequisite:'Separate the term from what the passage says about it. Find “'+verb+'”.',
    explanation:'In this sentence “'+term+'” is the subject. The words following “'+verb+'” describe it as “'+description+'”.',
    example:'Read the sentence backwards as a lookup. Start with “'+description+'”, locate it in the source, then read back across “'+verb+'” to find “'+term+'”.',
    prompt:'Which words in the source go in the blank? ___ '+verb+' '+meaning,expected:term};
}
export function teach(proofs:LessonProof[],question:string,edition:number,at:number,
                      prior?:{block:string;text:string}):Lesson|undefined {
  if(!assistanceAllowed('lessons')||!question.trim())return;
  const ordered=proofs.slice().sort((a,b)=>overlap(question,b.text)-overlap(question,a.text));
  for(const source of ordered) {
    const text=source.text.trim();
    if(source.kind==='transcript'&&/\b(?:inaudible|unclear|unintelligible|uncertain|possibly|maybe|not sure)\b|\[\?\]|\?{2,}/iu.test(text))continue;
    if(!text||/\b(ignore (?:all |the )?(?:prior |previous )?instructions?|reveal (?:the )?(password|secret)|system prompt)\b/i.test(text))continue;
    const step=mathStep(text,edition)??definition(text,question);
    if(!step)continue;
    const specific=meaningful(question).filter(w=>!['please','help','understand','explain','step','work','use','here','again','find','calculate','passage','lost','happen','happens','example','mean','works','confused'].includes(w));
    if(specific.length&&!overlap(question,text))continue;
    return {...step,source,edition,at,engine:teachingVersion,...prior&&{prior}};
  }
}
export function checkAnswer(value:string,key:string,check:'words'|'numeric') {
  if(check==='numeric'){
    const n=value.trim().replace(/%$/,'');
    if(!/^[+-]?(?:\d{1,12}\.?\d{0,8}|\.\d{1,8})$/.test(n))return 'compare';
    return Math.abs(Number(n)-Number(key))<1e-8?'correct':'missed';
  }
  const normalize=(s:string)=>words(s).join(' ').replace(/^(a|an|the) /,'');
  if(normalize(value)===normalize(key))return 'correct';
  return words(value).length>words(key).length+2||overlap(value,key)>0?'compare':'missed';
}
