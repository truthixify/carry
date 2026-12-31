import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {calculate,compute,template,toolDay,type ToolBook,type ToolReport} from '../lib/carry/switchbook.ts';

type Example={kind:ToolBook['kind'];rows:Record<string,string>[];totals:string[];notes:string[];
  control:[number,number];after:string[];expected:string[]};
const examples:Example[]=JSON.parse(readFileSync(new URL('../contracts/v1/tools.json',import.meta.url),'utf8'));
const day='2028-02-29';
function sample(kind:ToolBook['kind']) {
  const b=template(kind,'Africa/Lagos');
  for(const source of examples.find(v=>v.kind===kind)!.rows) {
    const cells={...source};
    if(cells.requires==='@0')cells.requires=b.rows[0].id;
    b.rows.push({id:id(),day,version:1,rule:1,cells});
  }
  return b;
}
function compare(report:ToolReport,notes:string[],totals:string[]) {
  assert.deepEqual(report.totals.map(t=>t.value),totals);
  const actual=[...report.advice,...report.rows.flatMap(row=>row.notes)];
  for(const text of new Set(notes))assert.equal(actual.filter(v=>v===text).length,notes.filter(v=>v===text).length,text);
}
for(const e of examples)test('same bundled calculation, control and independent copy · '+e.kind,()=>{
  const b=sample(e.kind);
  if(e.kind==='tutoring')b.policies.push({from:day,version:2,formulas:{
    credits:'unit(if(eq(event,"Single"),times(-1,quantity),if(eq(event,"Paired"),times(-0.5,quantity),quantity)),"credits")'}});
  const before=calculate(b);
  compare(before,e.notes,e.totals);
  const [row,index]=e.control;
  const next=compute({op:'control',book:b,row:b.rows[row].id,index,id:id(),day});
  compare(next.report!,e.after,e.expected);
  assert.deepEqual(calculate(JSON.parse(JSON.stringify(next.book))),next.report);
  assert.deepEqual(calculate(b),before);
  if(e.kind==='tutoring')assert.deepEqual(next.book?.rows.map(r=>r.rule),[1,1,2]);
  if(e.kind==='applications')assert.equal(next.book?.rows[0].cells.status,'Submitted');
  if(e.kind==='orders')assert.deepEqual(next.book?.rows.slice(0,2),b.rows.slice(0,2));
  if(e.kind==='training')assert.equal(next.book?.rows[0].cells.plan_reps,'10');
});

test('signed half-away rounding, units, group rollups, null, calendar arithmetic and midnight',()=>{
  const b=sample('list');
  b.fields.push({id:'optional',label:'Empty',type:'decimal',computed:false,required:false});
  for(const [key,expr,expected] of Object.entries({
    half:['times(0.0001,0.5)','0.0001'],third:['divide(1,3)','0.3333'],negative:['round(-1.005,2)','-1.01'],
    absent:['fallback(optional,99)','99'],zero:['fallback(quantity,25)','0'],later:['shift(day,1)','2028-03-01'],
    calendar:['days(shift(day,2),day)','2'],members:['count(name)','1'],total:['group(quantity,name)','0']
  }).map(([k,v])=>[k,...v])){
    b.fields.push({id:key,label:key,type:key==='later'?'date':'decimal',computed:true,required:true,
      ...key==='calendar'&&{unit:'days'}});
    b.policies[0].formulas[key]=expr;
    assert.equal(calculate(b).rows[0].cells[key],expected);
  }
  const midnight=Date.parse('2028-03-01T08:00:00Z');
  assert.equal(toolDay('America/Los_Angeles',midnight-1),day);
  assert.equal(toolDay('America/Los_Angeles',midnight),'2028-03-01');
  assert.throws(()=>toolDay('Invalid/Region',midnight));
  assert.throws(()=>calculate({...b,rows:[{...b.rows[0],day:'2027-02-29'}]}),/leap/);
});

test('invalid formulas, values, effects and unsupported formats preserve the last working table',()=>{
  const b=sample('list'),before=calculate(b);
  for(const [bad,pattern] of [
    ['divide(1,0)',/zero/],['plus(unit(1,"USD"),unit(1,"GBP"))',/units/],['plus(1,bad)',/Circular/],
    ['send("outside")',/Unknown/],['sum(otherproject)',/Unknown/],['1; alert(0)',/Unexpected/],
    ['times(999999999999,20)',/twelve/],['plus(1,1)'.repeat(40),/320/]
  ] as const){
    const v=structuredClone(b);
    v.fields.push({id:'bad',label:'Error',type:'decimal',computed:true,required:true});
    v.policies[0].formulas.bad=bad;
    assert.throws(()=>calculate(v),pattern);
    assert.deepEqual(calculate(b),before);
  }
  assert.throws(()=>compute({op:'calculate',book:{...b,format:999}}),/newer/);
  assert.throws(()=>compute({op:'calculate',book:{...b,connection:'outside'}}),/unsupported/);
  assert.throws(()=>compute({op:'calculate',book:{...b,rows:Array(161).fill(b.rows[0])}}),/160/);
  const large=structuredClone(b);
  large.rows=Array.from({length:160},(_,i)=>({...b.rows[0],id:id(),cells:{...b.rows[0].cells,name:String(i)}}));
  const previous=calculate(large);
  large.fields.push({id:'grouped',label:'Subtotal',type:'integer',computed:true,required:true});
  large.policies[0].formulas.grouped='group(quantity,name)';
  large.fields.push({id:'again',label:'Another',type:'integer',computed:true,required:true});
  large.policies[0].formulas.again='group(grouped,name)';
  assert.throws(()=>calculate(large),/limit/);
  assert.equal(previous.rows.length,160);
  assert.equal(previous.totals[0].value,'0');
});

test('independent negative cases for packing, approvals, exam time, attribution and expenses',()=>{
  const p=sample('packing');p.rows[0].cells.state='Removed';p.rows[2].cells.state='Removed';
  assert.match(calculate(p).advice[0],/· 2 · Shirt, Wrap/);
  p.rows[3].cells.state='Removed';assert.match(calculate(p).advice[0],/No available piece covers Dinner/);
  const invoices=sample('invoices');
  invoices.policies[0].formulas.amount='times(rate,units)';
  assert.throws(()=>calculate(invoices),/Unapproved/);
  const shopping=sample('expenses');
  const old=calculate(shopping);
  shopping.rows[0].cells.amount='9';
  assert.deepEqual(calculate(shopping).totals,[{...old.totals[0],value:'9'},...old.totals.slice(1)]);
  const e=sample('exams'),dates=e.rows.map(x=>x.cells.exam);
  e.rows[1].day='2028-03-03';
  assert.deepEqual(calculate(e).totals.map(v=>v.value),['30','20']);
  assert.deepEqual(e.rows.map(x=>x.cells.exam),dates);
  e.rows[0].day='2028-03-02';assert.throws(()=>calculate(e),/exam/);
  const shots=sample('production');shots.rows[3].cells.approved='yes';
  shots.rows.push({...shots.rows[3],id:id()});assert.throws(()=>calculate(shots),/one approved/);
  const course=sample('coursework');
  course.rows[0].cells.requires=course.rows[1].id;assert.throws(()=>calculate(course),/cycle/);
  const orders=sample('orders');orders.rows[0].cells.end='09:00';assert.throws(()=>calculate(orders),/end time/);
  const lifts=sample('training');lifts.rows[0].cells.reps='-1';assert.throws(()=>calculate(lifts),/positive/);
  const register=sample('tutoring');register.rows[1].cells.quantity='0.5';assert.throws(()=>calculate(register),/whole/);
});

test('a doubled request moves only to an uninterrupted slot and a missed review stays before its fixed exam',()=>{
  const orders=sample('orders');
  orders.rows[2].cells.slots='8';
  const action=calculate(orders).moves?.[0];
  assert.deepEqual(action,{id:orders.rows[2].id,day,start:'10:00',end:'11:00'});
  const current=structuredClone(orders);
  current.rows[2].cells.start=action!.start!;
  current.rows[2].cells.end=action!.end!;
  assert.equal(calculate(current).rows[2].notes[0],'4 slots free');
  assert.deepEqual(current.rows.slice(0,2),orders.rows.slice(0,2));
  orders.rows.push({id:id(),version:1,rule:1,day,cells:{name:'Other pickup',start:'10:45',end:'11:00',event:'Pickup',slots:'6'}});
  assert.equal(calculate(orders).moves,undefined);
  const exams=sample('exams');
  assert.equal(calculate(exams).moves,undefined);
  exams.rows.push({id:id(),version:1,rule:1,day:'2028-03-02',
    cells:{name:'Natural history',exam:'2028-03-09',minutes:'5',available:'25',concept:'local species',missed:'yes'}});
  const before=exams.rows.map(r=>r.cells.exam);
  const proposal=calculate(exams).moves![0];
  assert.deepEqual(proposal,{id:exams.rows[1].id,day:'2028-03-02',available:'25'});
  exams.rows[1].day=proposal.day;exams.rows[1].cells.available=proposal.available!;
  assert.deepEqual(calculate(exams).totals.map(t=>t.value),['30','25']);
  assert.deepEqual(exams.rows.map(r=>r.cells.exam),before);
});

test('a new rule with no assigned rows rejects fixed errors and retains the accepted calculation',()=>{
  const book=sample('tutoring'),original=structuredClone(book),balance=calculate(book);
  const policy={version:2,from:'2032-02-29',formulas:{credits:'unit(quantity,"credits")'}};
  for(const [credits,reason] of [
    ['divide(quantity,minus(2,2))',/zero/],
    ['unit(1,"GBP")',/units/],
    ['plus(unit(4,"kg"),unit(3,"days"))',/units/],
    ['times(999999999999,10)',/twelve/],
    ['credits',/Circular/],
  ] as const){
    const bad={...policy,formulas:{credits}};
    assert.throws(()=>compute({op:'revise',book,policy:bad,retroactive:false}),reason);
    // Already stored records must remain readable while a new copy is repaired.
    const older={...book,policies:[...book.policies,bad]};
    if(credits!=='credits')assert.deepEqual(calculate(older).totals,balance.totals);
    assert.throws(()=>calculate(older,'review'),reason);
    assert.deepEqual(book,original);
  }
  const next=compute({op:'revise',book,policy,retroactive:false}).book!;
  assert.deepEqual(compute({op:'references',book:next,index:1}).references?.credits,['event','quantity']);
  assert.deepEqual(compute({op:'references',book:next,index:2}).references?.credits,['quantity']);
  assert.throws(()=>compute({op:'references',book:next,index:3}),/Choose the rule/);
  assert.deepEqual(calculate(next,'review'),calculate(next));
  const guarded={...policy,formulas:{credits:'unit(if(eq(1,1),1,divide(1,0)),"credits")'}};
  assert.doesNotThrow(()=>compute({op:'revise',book,policy:guarded,retroactive:false}));
  assert.deepEqual(calculate(book),balance);
});
