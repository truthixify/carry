import { randomUUID as id } from 'node:crypto';
import { expect, type Page } from '@playwright/test';
import type { Note, Reply } from '../lib/carry/contract.ts';

export async function citedVersions(web:Page,credentials:{handle:string;password:string}) {
  const button=(name:string)=>web.getByRole('button',{name,exact:true});
  const field=(name:string)=>web.getByLabel(name,{exact:true});
  const paragraph=(n:number)=>web.getByRole('textbox',{name:'Paragraph '+n,exact:true});
  const call=async (body:object)=>{
    const response=await web.request.post('/api/carry',{headers:{'X-Carry':'v1'},data:body});
    expect(response.status()).toBe(200);
    return await response.json() as Reply;
  };
  const head=async ():Promise<Note>=>(await call({action:'read'})).data!.notes[0];
  await web.goto('/signup');
  await field('Username').fill(credentials.handle);
  await field('Passphrase').fill(credentials.password);
  await button('Create account').click();
  await button('Open workspace').click();
  await web.getByRole('button',{name:/Sync status/}).waitFor();
  const owner=(await call({action:'read'})).data!.owner;
  const note=id(),block=id(),target=id(),table=id(),reference=id();
  const text='The first reading was clear. A heron arrived.';
  await call({action:'save',base:0,owner,note,block,text,operation:id(),space:id(),
    spaceTitle:'River seminar',title:'Riverside notes',commands:['insert','annotate'],
    blocks:[{id:block,kind:'text',text},
      {id:target,kind:'text',text:'Counted 40 responses at noon.'},
      {id:table,kind:'table',rows:[['Day','Total'],['Monday','40']]},
      {id:reference,kind:'annotation',style:'citation',block:target,start:8,end:20,excerpt:'40 responses',
        text:'First survey',revision:1,author:'Field tutor'}]});
  const first=await head();
  await web.goto('/app/'+note);
  await button('Document tools').click();
  await paragraph(2).focus();
  await paragraph(2).press('ControlOrMeta+a');
  await paragraph(2).press('ArrowLeft');
  for(let n=0;n<21;n++) await paragraph(2).press('ArrowRight');
  await button('Split paragraph').click();
  await expect(paragraph(3)).toHaveValue('at noon.');
  await button('Move paragraph 3 up').click();
  await expect(paragraph(2)).toHaveValue('at noon.');
  await expect(paragraph(3)).toHaveValue('Counted 40 responses ');
  await paragraph(3).focus();
  await button('Add paragraph').click();
  await paragraph(4).focus();
  await paragraph(4).evaluate(element=>{
    const event=new Event('paste',{bubbles:true,cancelable:true});
    const html='<p>Check <strong>each</strong> entry.</p>';
    Object.defineProperty(event,'clipboardData',{value:{getData:(format:string)=>format==='text/html'?html:''}});
    element.dispatchEvent(event);
  });
  await expect(paragraph(4)).toHaveValue('Check each entry.');
  const cell=field('Row 2, column 2');
  await cell.focus();
  await expect(web.locator('.mark-bold')).toHaveText('each');
  await cell.fill('45');
  await button('Undo local edit').click();
  await expect(cell).toHaveValue('40');
  await expect(web.locator('.mark-bold')).toHaveText('each');
  await cell.fill('38');
  await button('Save to workspace').click();
  await expect(web.getByText('Saved revision 2',{exact:true})).toBeVisible();
  const second=await head();
  expect(second.revision).toBe(2);
  expect(second.blocks.find(s=>s.id===reference)).toEqual(first.blocks.find(s=>s.id===reference));
  expect(second.blocks[2].id).toBe(target);
  expect(second.blocks.find(s=>s.id===table)?.rows).toEqual([['Day','Total'],['Monday','38']]);
  await button('Revision history').click();
  await web.getByText(/Revision 1 · Web/).last().click();
  await expect(web.getByRole('dialog')).toContainText('Counted 40 responses at noon.');
  await button('Restore full revision 1 as a new revision').click();
  await expect(web.getByText('Saved revision 3',{exact:true})).toBeVisible();
  const restored=await head();
  expect(restored.fromRevision).toBe(1);
  expect(restored.blocks).toEqual(first.blocks);
  const history=(await call({action:'history',note})).history!;
  expect(history).toEqual([restored,second,first]);
  return history;
}
