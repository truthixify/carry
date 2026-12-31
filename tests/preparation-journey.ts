import { randomUUID as id } from 'node:crypto';
import { type Page,expect } from '@playwright/test';
import { Database } from '../lib/carry/database.ts';
import { runLedger,type Ledger } from '../scripts/worker-ledger.ts';
import { dispatchSession,simulatedPlanner } from '../scripts/dispatch-session.ts';
import { begin,person,click,dialogue,panel } from './sharing-journey.ts';
import { state } from './evidence-journey.ts';
import { send,select } from './navigation-journey.ts';

export const goal='Draft the stream comparison';
export const brief='# Freshwater study\nTask: Compare silt at the two bends of the river.\nReport due 18 March 2037.';
export async function importBrief(p:Page,content=brief) {
  const data=await state(p);
  const owner=data.owner,space=data.notes[0].space;
  const file=id(),bytes=Buffer.from(content);
  await send(p,{action:'importSource',owner,operation:id(),space,file,name:'River survey.md',
    bytes:bytes.length,data:bytes.toString('base64')});
  return {owner,space,file};
}
export async function preparation(p:Page,db:Database,folder:string,user=person()) {
  await begin(p,user);
  const {owner,space,file}=await importBrief(p);
  return {owner,space,file,...await grant(db,folder,owner)};
}
export async function grant(db:Database,folder:string,owner:string) {
  const ledger:Ledger=async command=>runLedger(db,command);
  const limits={slots:1,perWorkerCents:5,totalCents:5,until:Date.now()+3600000};
  const worker=simulatedPlanner(folder);
  await ledger({action:'sessionGrant',owner,mode:'simulation',until:limits.until,ceilingCents:limits.perWorkerCents});
  return {ledger,worker,limits,dispatch:()=>dispatchSession(ledger,owner,limits,worker)};
}
export async function form(p:Page,file:string) {
  await click(p,'New session');
  await select(p,'Brief').selectOption(file+'@1');
  await p.getByLabel('What do you want to finish?').fill(goal);
  await select(p,'Session length').selectOption('25');
}
export async function ready(p:Page) {
  await p.getByRole('button',{name:'Review 1',exact:true}).click();
  await panel(p).getByRole('button',{name:/Draft the stream comparison/}).click();
  await expect(panel(p)).toContainText('Suggested deadline · 2037-03-18');
  await expect(panel(p)).toContainText('Report due 18 March 2037.');
  await expect(panel(p)).toContainText('Compare silt at the two bends');
  await dialogue(p,'Keep plan').click();
  await expect(panel(p)).toContainText('Kept the session plan');
}
