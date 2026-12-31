import { randomUUID as id } from 'node:crypto';
import { type Page,expect } from '@playwright/test';
import type { Request,Reply } from '../lib/carry/contract.ts';
import { begin,person,click,dialogue,panel } from './sharing-journey.ts';
import { state } from './evidence-journey.ts';

export async function send(p:Page,data:Request):Promise<Reply> {
  const r=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},data});
  const body=await r.json();
  expect(r.status(),body.code).toEqual(200);
  return body;
}
export const select=(p:Page,name:string)=>panel(p).getByRole('combobox',{name,exact:true});
export const para=(p:Page,n:number)=>p.getByRole('textbox',{name:n===1?'Note text':'Paragraph '+n,exact:true});
export async function fieldwork(p:Page,user=person()) {
  await begin(p,user);
  const a=await state(p);
  const owner=a.owner,n=a.notes[0],space=n.space;
  const mutation=()=>({owner,operation:id()});
  const twin=id();
  await send(p,{action:'space',...mutation(),space:twin,title:a.spaces[0].title});
  await send(p,{action:'save',...mutation(),space:twin,title:n.title,note:id(),block:id(),base:0,text:'Different class entirely.'});
  const second={kind:'text',id:id(),style:'heading',text:'§3.2 Samples at sunrise'};
  const third={kind:'text',id:id(),style:'heading',text:'§3.3 Analysis'};
  const ask={kind:'annotation',id:id(),style:'question',text:'Which measurements?',block:second.id,revision:2,start:5,end:12,excerpt:'Samples'};
  await send(p,{action:'save',...mutation(),base:n.revision,block:n.blocks[0].id,space,note:n.id,title:n.title,
    text:'The first reading was clear.',blocks:[...n.blocks,second,third,ask],commands:['insert']});
  await send(p,{action:'box',...mutation(),space,command:{kind:'connect',account:'field',purpose:'Check results',exportCopies:false}});
  const archive=async(active:boolean)=>{
    if(!active) return send(p,{action:'organize',...mutation(),space,cursor:(await state(p)).cursor,change:{kind:'restore'}});
    const overview=await send(p,{action:'inventory',owner,purpose:'archive',space});
    return send(p,{action:'organize',...mutation(),space,cursor:overview.inventory!.cursor,
      change:{kind:'archive',proof:overview.inventory!.proof}});
  };
  await p.reload();
  await expect(para(p,2)).toHaveValue(second.text);
  return {user,owner,space,twin,second,third,ask,n,mutation,archive};
}
export async function find(p:Page,query:string) {
  await click(p,'Search workspace');
  await p.getByRole('searchbox',{name:'Find in workspace'}).fill(query);
}
export async function sourceTask(p:Page,note:string) {
  await find(p,'West');
  await select(p,'Type').selectOption('file');
  await panel(p).locator('.find-result').filter({hasText:'West'}).first().click();
  await expect(panel(p).locator('.find-reference mark')).toHaveText('West');
  await expect(panel(p).locator('.find-reference')).toContainText('v101');
  await p.getByLabel('New task',{exact:true}).fill('Compare two counts');
  await p.getByLabel('Due date').fill('2026-01-01');
  await select(p,'Related note').selectOption(note);
  await click(p,'Link task to passage');
  await expect(panel(p)).toContainText('Task linked');
}
export async function savePlace(p:Page,section:string,question:string,replace=false) {
  await select(p,'Section').selectOption(section);
  await click(p,'Use full paragraph');
  await select(p,'Open question').selectOption(question);
  await select(p,'Task').selectOption({label:'Compare two counts'});
  await expect(panel(p).locator('.find-reference mark')).toHaveText('West');
  await p.getByLabel('What were you working on?').fill('Checking measurements');
  await p.getByLabel('Next action').fill('Read the field sheet');
  await dialogue(p,replace?'Replace saved place':'Save across devices').click();
  await expect(dialogue(p,'Follow on this device')).toBeVisible();
  await expect(panel(p)).toContainText('Which measurements?');
  await expect(panel(p)).toContainText('Checking measurements');
}
