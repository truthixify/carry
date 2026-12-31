import { randomUUID as id } from 'node:crypto';
import { expect,type Page } from '@playwright/test';
import { fileBlock } from '../lib/carry/sources.ts';
import { state } from './evidence-journey.ts';
import { send } from './navigation-journey.ts';
import { page as paper,png } from './paper-fixture.ts';
import { feedback,dialogue,openAddress,invite,accept,panel } from './sharing-journey.ts';

// Both accounts are isolated. The owner starts with the Riverside note.
export async function sharedSheet(ownerPage:Page,viewer:Page) {
  const {owner,notes:[n]}=await state(ownerPage);
  const space=n.space,file=id(),name='Tide chart.png',data=png();
  const sheet={...paper(0),label:'Northern plot'},other={...paper(1),label:'Southern plot'};
  const label='Chart from the northern plot';
  await send(ownerPage,{action:'importSource',owner,operation:id(),space,file,name,
    bytes:Buffer.byteLength(data,'base64'),data});
  const meta=(await state(ownerPage)).library!.files!.find(f=>f.file===file)!;
  const blocks=[...n.blocks,fileBlock(meta,id(),sheet.id),
    {id:id(),kind:'sticker',text:label,page:sheet.id,x:72,y:400,width:350,height:70}];
  const change=async(base:number,removed:boolean)=>{
    const result=await send(ownerPage,{action:'save',owner,operation:id(),space,note:n.id,base,blocks,
      title:n.title,text:String(n.blocks[0].text),block:n.blocks[0].id,pages:[{...sheet,stamp:id(),removed},other]});
    expect(result.receipt?.revision).toBe(base+1);
  };
  const address=await openAddress(viewer);
  await change(1,false);
  await ownerPage.reload();
  await feedback(ownerPage);
  await dialogue(ownerPage,'Share this note').click();
  await ownerPage.getByLabel('Recipient’s sharing address').fill(address);
  await ownerPage.getByRole('combobox',{name:'Role',exact:true}).selectOption('viewer');
  await ownerPage.getByLabel('Linked local file previews').check();
  await ownerPage.getByLabel('Download included originals').check();
  await dialogue(ownerPage,'Preview access').click();
  await expect(panel(ownerPage)).toContainText(name);
  await expect(panel(ownerPage)).toContainText('Current versions only');
  await invite(ownerPage);
  await accept(viewer);
  const chart=dialogue(viewer,name+' · Revision 1');
  const northern=panel(viewer).getByRole('img',{name:sheet.label});
  const preview=panel(viewer).getByRole('img',{name:'File preview'});
  await expect(panel(viewer)).toContainText(label);
  await expect(northern).toBeVisible();
  await chart.click();
  await expect(preview).toBeVisible();
  await expect(dialogue(viewer,'Download original')).toBeVisible();
  await change(2,true);
  // The open preview is rechecked, even without a click or tab switch.
  await expect(dialogue(viewer,'Return to note')).toBeVisible({timeout:15000});
  await expect(panel(viewer)).toContainText('This file is unavailable in the shared version.');
  await expect(preview).toHaveCount(0);
  await expect(dialogue(viewer,'Download original')).toHaveCount(0);
  await dialogue(viewer,'Return to note').click();
  await expect(panel(viewer).getByRole('img',{name:other.label})).toBeVisible();
  await expect(northern).toHaveCount(0);
  await expect(chart).toHaveCount(0);
  await expect(panel(viewer)).not.toContainText(label);
  await change(3,false);
  await dialogue(viewer,'Refresh shared work').click();
  await expect(chart).toBeVisible();
  await expect(northern).toBeVisible();
  await expect(panel(viewer)).toContainText(label);
}
