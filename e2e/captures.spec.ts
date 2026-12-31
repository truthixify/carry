import { test,expect } from '@playwright/test';
import { begin,click,panel,dialogue } from '../tests/sharing-journey';
import { state } from '../tests/evidence-journey';
import { select,send } from '../tests/navigation-journey';
import { fieldFiles } from '../tests/source-files';
import { fileKind } from '../lib/carry/sources';

test('losing a direct capture receipt retries the same operation and creates one note and one original',async({page:p})=>{
  await begin(p);
  const before=await state(p);
  const files=await fieldFiles(),name='results.csv';
  const attempts:string[]=[];
  await p.route('**/api/carry',async r=>{
    const input=r.request().postDataJSON();
    if(input.action==='clip') {
      attempts.push(input.operation);
      if(attempts.length===1) {await r.fetch();await r.abort('failed');return;}
    }
    await r.continue();
  });
  await click(p,'Quick capture');
  await dialogue(p,'File').click();
  await panel(p).locator('input[type=file]').setInputFiles({name,mimeType:fileKind(name),buffer:files[name]});
  await select(p,'Save to').selectOption(before.spaces[0].id);
  await click(p,'Save to project');
  await expect(panel(p)).toContainText('Waiting for sync.');
  await p.reload();
  await click(p,'Quick capture');
  await expect(panel(p)).toContainText('Recently filed');
  await expect.poll(()=>attempts.length,{timeout:14000}).toBe(2);
  expect(new Set(attempts).size).toBe(1);
  const a=await state(p);
  expect(a.notes).toHaveLength(2);
  expect(a.library?.captures).toHaveLength(1);
  expect(a.library?.files).toHaveLength(1);
  expect(a.library?.files?.[0].name).toBe(name);
  expect(a.library?.files?.[0].bytes).toBe(files[name].length);
});

test('photos, audio, a sketch and a link stay outside projects until deliberately filed',async({page:p})=>{
  await begin(p);
  const files=await fieldFiles();
  await click(p,'Quick capture');
  for(const name of ['bank.png','field.wav'] as const) {
    await dialogue(p,'File').click();
    await panel(p).locator('input[type=file]').setInputFiles({name,mimeType:fileKind(name),buffer:files[name]});
    await click(p,'Save unfiled');
    await expect(panel(p).locator('.find-result').filter({hasText:name})).toContainText('Synced');
  }
  await dialogue(p,'Sketch').click();
  const pad=panel(p).locator('canvas');
  await pad.scrollIntoViewIfNeeded();
  const rect=(await pad.boundingBox())!;
  await p.mouse.move(rect.x+30,rect.y+30);await p.mouse.down();
  await p.mouse.move(rect.x+160,rect.y+100,{steps:7});await p.mouse.up();
  await click(p,'Save unfiled');
  await expect(panel(p).locator('.find-result').filter({hasText:'Sketch.png'})).toContainText('Synced');
  await dialogue(p,'Link').click();
  await panel(p).getByRole('textbox',{name:'Link',exact:true}).fill('file:///sample');
  await expect(dialogue(p,'Save unfiled')).toBeDisabled();
  await panel(p).getByRole('textbox',{name:'Link',exact:true}).fill('https://example.org/field');
  await click(p,'Save unfiled');
  await expect(panel(p).locator('.find-result').filter({hasText:'example.org'})).toContainText('Synced');
  const a=await state(p);
  expect(a.notes).toHaveLength(1);
  expect(a.library?.files??[]).toHaveLength(0);
  expect(a.library?.captures?.map(c=>c.kind)).toEqual(['link','photo','audio','photo']);
  for(const name of ['bank.png','field.wav'] as const) {
    const meta=a.library!.captures!.find(c=>c.name===name)!;
    const result=await send(p,{action:'readClip',owner:a.owner,clip:meta.id});
    const b=result.clip!.body;
    expect(b.kind==='file'&&Buffer.from(b.original.data,'base64').equals(files[name])).toBe(true);
  }
  await panel(p).locator('.find-result').filter({hasText:'field.wav'}).click();
  await expect(panel(p).locator('audio')).toHaveCount(1);
  await click(p,'Delete capture');await click(p,'Confirm deletion');
  await expect(panel(p).locator('.find-result')).toHaveCount(3);
  expect((await state(p)).library?.captures?.some(c=>c.name==='field.wav')).toBe(false);
});

test('an answer filed from capture keeps the chosen assignment without moving its source',async({page:p})=>{
  await begin(p);
  const before=await state(p),space=before.spaces[0].id,task=crypto.randomUUID();
  await send(p,{action:'organize',operation:crypto.randomUUID(),owner:before.owner,space,cursor:before.cursor,
    change:{kind:'task',task:{id:task,title:'Count the reeds',done:false,note:before.notes[0].id}}});
  await p.reload();
  await click(p,'Quick capture');
  await panel(p).getByLabel('Capture text').fill('The count was twelve.');
  await select(p,'Save to').selectOption(space);
  await select(p,'Attach to task').selectOption({label:'Count the reeds'});
  await click(p,'Save to project');
  await expect(panel(p)).toContainText('Filed in the project.');
  const saved=await state(p),answer=saved.library!.captures![0];
  expect(answer.task).toBe(task);
  expect(answer.space).toBe(space);
  expect(answer.note).not.toBe(before.notes[0].id);
  expect(saved.spaces[0].organization!.tasks[0].note).toBe(before.notes[0].id);
});
